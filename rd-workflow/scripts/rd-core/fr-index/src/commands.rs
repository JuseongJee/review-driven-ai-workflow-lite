//! 명령별 출력(spec D3·D6). 판정 함수는 `Source` 만 받고 파일을 열지 않습니다.

use crate::index::{parse_index, Index};
use crate::items::{parse_items, B};
use crate::load::{index_path, Source};
use crate::relations::{compute, Rel};

pub struct Output {
    pub stdout: Vec<u8>,
    pub stderr: Vec<u8>,
    pub code: i32,
}

pub struct CandRow {
    pub stem: String,
    pub status: Vec<u8>,
    pub priority: Vec<u8>,
    pub verdict: Vec<u8>,
}

const ERR_ACTION: &str = "fr_relations.sh validate --root . 로 원인 확인";
const SLUG_ACTION: &str = "--slugs 값을 확인하십시오";
const CODE_UNAVAILABLE: i32 = 3;

fn cat(parts: &[&[u8]]) -> B {
    parts.concat()
}

/// 이관 전 `echo "fr_relations.sh: <사유>" >&2` 한 줄.
fn err_line(reason: &[u8]) -> B {
    cat(&[b"fr_relations.sh: ", reason, b"\n"])
}

fn unavailable_block(reason: &[u8], action: &str) -> B {
    cat(&[b"unavailable\n-\t", reason, b"\t", action.as_bytes(), b"\n"])
}

fn compute_relations(src: &Source) -> Result<Rel, B> {
    match &src.items {
        Err(reason) => Err(reason.as_bytes().to_vec()),
        Ok(items) => Ok(compute(parse_items(items))),
    }
}

fn read_index(src: &Source) -> Result<Index, B> {
    let path = index_path(&src.root);
    match &src.index {
        None => Err(format!("인덱스 파일 없음: {path}").into_bytes()),
        Some(content) => parse_index(content, &path),
    }
}

fn words(s: &[u8]) -> Vec<&[u8]> {
    s.split(|c| matches!(c, b' ' | b'\t' | b'\n')).filter(|w| !w.is_empty()).collect()
}

fn contains(hay: &[u8], needle: &[u8]) -> bool {
    needle.is_empty() || hay.windows(needle.len()).any(|w| w == needle)
}

/// `--slugs` 낱말을 stem 으로 풉니다. 같은 short-title 이 여러 날짜면 인덱스 행이 있는 가장 늦은 날짜,
/// 없으면 가장 늦은 날짜입니다. `Err` 는 사유 문구.
fn resolve_slugs(rel: &Rel, idx: &Index, slugs: &[u8]) -> Result<Vec<usize>, B> {
    let mut out = Vec::new();
    for slug in words(slugs) {
        if !slug.iter().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'-') {
            return Err(cat(&["slug 형식 오류 — '".as_bytes(), slug, "' (허용: [a-z0-9-])".as_bytes()]));
        }
        let mut found = false;
        let mut pick_any: Option<usize> = None;
        let mut pick_idx: Option<usize> = None;
        for (i, it) in rel.items.iter().enumerate() {
            if it.stem.len() != 11 + slug.len() || &it.stem[11..] != slug {
                continue;
            }
            found = true;
            if pick_any.map_or(true, |p| it.stem > rel.items[p].stem) {
                pick_any = Some(i);
            }
            if idx.contains_key(&it.stem) && pick_idx.map_or(true, |p| it.stem > rel.items[p].stem) {
                pick_idx = Some(i);
            }
        }
        if !found {
            return Err(cat(&["--slugs 에 없는 FR: ".as_bytes(), slug]));
        }
        out.push(pick_idx.or(pick_any).unwrap());
    }
    Ok(out)
}

/// 우선순위 비교 키. `P<숫자>` 는 숫자 값 순(앞의 0 은 무시, 자릿수 제한 없음), 그 밖(`-`)은 모든 숫자 뒤입니다.
/// 결과 순서: `P0` < `P01`=`P1` < `P2` < `P10` < `-`.
type Rank = (u8, usize, B);

fn rank_of(pri: &[u8]) -> Rank {
    match pri.strip_prefix(b"P") {
        Some(d) if !d.is_empty() && d.iter().all(|c| c.is_ascii_digit()) => {
            let mut a = 0;
            while a < d.len() && d[a] == b'0' {
                a += 1;
            }
            (0, d.len() - a, d[a..].to_vec())
        }
        _ => (1, 0, B::new()),
    }
}

fn norm_slugs(slugs: Option<&str>) -> Option<&str> {
    slugs.filter(|s| !s.is_empty())
}

enum Failure {
    /// 상세·인덱스 읽기 실패.
    Read(B),
    /// `--slugs` 해석 실패.
    Slugs(B),
}

fn candidates_inner(src: &Source, slugs: Option<&str>) -> Result<(Rel, Index, Vec<usize>), Failure> {
    // 공백만인 `--slugs` 는 셸이 빈 값에 내는 사유와 같게, 상세·인덱스의 읽기 결과보다 먼저 보고합니다.
    if let Some(s) = norm_slugs(slugs) {
        if words(s.as_bytes()).is_empty() {
            return Err(Failure::Slugs("--slugs 에 값이 없습니다.".as_bytes().to_vec()));
        }
    }
    let rel = compute_relations(src).map_err(Failure::Read)?;
    let idx = read_index(src).map_err(Failure::Read)?;
    let pool = match norm_slugs(slugs) {
        Some(s) => resolve_slugs(&rel, &idx, s.as_bytes()).map_err(Failure::Slugs)?,
        None => rel.active.clone(),
    };
    Ok((rel, idx, pool))
}

/// `candidates` 의 행. `Err` 는 이관 전 stderr 줄 그대로(`fr_relations.sh: …\n`).
pub fn candidate_rows(src: &Source, slugs: Option<&str>) -> Result<Vec<CandRow>, Vec<u8>> {
    let (rel, idx, pool) = candidates_inner(src, slugs).map_err(|f| match f {
        Failure::Read(r) | Failure::Slugs(r) => err_line(&r),
    })?;
    let mut is_active = vec![false; rel.items.len()];
    for &a in &rel.active {
        is_active[a] = true;
    }
    let mut seen = vec![false; rel.items.len()];
    let mut rows: Vec<(Rank, B, B, CandRow)> = Vec::new();
    for i in pool {
        if seen[i] {
            continue;
        }
        seen[i] = true;
        let it = &rel.items[i];
        let pri = idx.get(&it.stem).map(|r| r.pri.clone()).unwrap_or_else(|| b"-".to_vec());
        let verdict = if is_active[i] { rel.verdict[i].clone() } else { b"-".to_vec() };
        rows.push((
            rank_of(&pri),
            it.stem[..10].to_vec(),
            it.stem.clone(),
            CandRow {
                stem: String::from_utf8_lossy(&it.stem).into_owned(),
                status: it.st.clone(),
                priority: pri,
                verdict,
            },
        ));
    }
    rows.sort_by(|a, b| (&a.0, &a.1, &a.2).cmp(&(&b.0, &b.1, &b.2)));
    Ok(rows.into_iter().map(|r| r.3).collect())
}

fn out_ok(stdout: B) -> Output {
    Output { stdout, stderr: B::new(), code: 0 }
}

fn out_read_fail(reason: &[u8]) -> Output {
    Output { stdout: B::new(), stderr: err_line(reason), code: CODE_UNAVAILABLE }
}

fn cmd_readiness(src: &Source) -> Output {
    let rel = match compute_relations(src) {
        Ok(r) => r,
        Err(e) => return out_read_fail(&e),
    };
    let mut buf = B::new();
    for &i in &rel.active {
        buf.extend_from_slice(&cat(&[&rel.items[i].stem, b"\t", &rel.verdict[i], b"\n"]));
    }
    out_ok(buf)
}

fn expected_relation(rel: &Rel, i: usize) -> Option<B> {
    if rel.badref[i].is_some() || rel.badfmt[i] {
        return None;
    }
    let mut e = B::new();
    if let Some((name, n, m)) = &rel.series[i] {
        e = cat(&[b"series:", name, b"#", n, b"/", m]);
    }
    // `-`·빈 토큰은 판정에서 무시하므로 비교에서도 뺍니다. 순서와 중복은 원문 그대로입니다.
    let deps: Vec<&[u8]> = rel.items[i].dep.split(|c| *c == b',').filter(|t| !t.is_empty() && *t != b"-").collect();
    if !deps.is_empty() {
        if !e.is_empty() {
            e.push(b';');
        }
        e.extend_from_slice(b"dep:");
        e.extend_from_slice(&deps.join(&b','));
    }
    if e.is_empty() {
        e = b"-".to_vec();
    }
    Some(e)
}

fn cmd_validate(src: &Source) -> Output {
    let rel = match compute_relations(src) {
        Ok(r) => r,
        Err(e) => return out_read_fail(&e),
    };
    let idx = match read_index(src) {
        Ok(i) => i,
        Err(e) => return out_read_fail(&e),
    };
    let mut buf = B::new();
    let mut viol = false;
    for name in &rel.bad_names {
        buf.extend_from_slice(&cat(&[
            b"item-filename\t",
            name,
            "\titems/ 파일명 형식 오류 (기대: YYYY-MM-DD-<slug>.md) — 판정에서 제외됨\n".as_bytes(),
        ]));
        viol = true;
    }
    for (i, it) in rel.items.iter().enumerate() {
        let stem = &it.stem;
        let v = rel.verdict[i].as_slice();
        if v == b"error:parse:depends-on" || v == b"error:parse:relates" {
            buf.extend_from_slice(&cat(&[
                b"parse\t",
                stem,
                "\t관계 필드 값 형식 오류 (".as_bytes(),
                &v[b"error:parse:".len()..],
                ") — stem 형식 YYYY-MM-DD-<slug> 이 아닌 토큰\n".as_bytes(),
            ]));
            viol = true;
        }
        if v == b"error:parse:series" {
            buf.extend_from_slice(&cat(&[
                b"series\t",
                stem,
                "\t- series: 필드 형식 오류 (기대: <name> #N/M): ".as_bytes(),
                &it.ser,
                b"\n",
            ]));
            viol = true;
        } else if let Some(d) = v.strip_prefix(b"error:dangling:") {
            buf.extend_from_slice(&cat(&[b"dangling\t", stem, "\t존재하지 않는 stem 참조: ".as_bytes(), d, b"\n"]));
            viol = true;
        } else if let Some(n) = v.strip_prefix(b"error:series:") {
            buf.extend_from_slice(&cat(&[
                b"series\t",
                stem,
                "\t시리즈 무결성 위반 (name=".as_bytes(),
                n,
                "): 구성원 번호가 1..M 과 일치하지 않음\n".as_bytes(),
            ]));
            viol = true;
        } else if v == b"error:cycle" {
            buf.extend_from_slice(&cat(&[
                b"cycle\t",
                stem,
                "\t순환 의존 (depends-on + series 선행 합산 그래프)\n".as_bytes(),
            ]));
            viol = true;
        }

        if rel.badst[i] {
            let sht: &[u8] = if it.st == b"-" { "없음".as_bytes() } else { &it.st };
            buf.extend_from_slice(&cat(&[
                b"parse\t",
                stem,
                "\tstatus 값 오류 (값: ".as_bytes(),
                sht,
                ") — 허용값: idea validated ready-for-request blocked awaiting-merge done dropped parked handed-off\n".as_bytes(),
            ]));
            viol = true;
        }

        let Some(row) = idx.get(stem) else { continue };
        if let Some(exp) = expected_relation(&rel, i) {
            if exp != row.rel {
                buf.extend_from_slice(&cat(&[
                    b"index-column\t",
                    stem,
                    "\t인덱스 관계 칸 불일치 (상세=".as_bytes(),
                    &exp,
                    ", 인덱스=".as_bytes(),
                    &row.rel,
                    ")\n".as_bytes(),
                ]));
                viol = true;
            }
            if exp != b"-" {
                if let Some(rest) = row.sum.strip_prefix(b"**[") {
                    let pfx = match rest.iter().position(|c| *c == b']') {
                        Some(p) => &rest[..p],
                        None => rest,
                    };
                    for tok in it.dep.split(|c| *c == b',').filter(|t| !t.is_empty() && *t != b"-") {
                        let sht = &tok[11.min(tok.len())..];
                        if !contains(pfx, sht) {
                            buf.extend_from_slice(&cat(&[
                                b"summary-prefix\t",
                                stem,
                                "\t요약 앞머리에 선행 short-title 없음: ".as_bytes(),
                                sht,
                                b"\n",
                            ]));
                            viol = true;
                        }
                    }
                    if let Some((_, sn, sm)) = &rel.series[i] {
                        let want = cat(&[sn, b"/", sm]);
                        if !contains(pfx, &want) {
                            buf.extend_from_slice(&cat(&[
                                b"summary-prefix\t",
                                stem,
                                "\t요약 앞머리에 시리즈 번호 없음: ".as_bytes(),
                                &want,
                                b"\n",
                            ]));
                            viol = true;
                        }
                    }
                } else {
                    buf.extend_from_slice(&cat(&[
                        b"summary-prefix\t",
                        stem,
                        "\t관계가 있는데 요약 앞머리(**[...]**)가 없음\n".as_bytes(),
                    ]));
                    viol = true;
                }
            }
        }

        if it.pri != b"-" && it.pri != row.pri {
            buf.extend_from_slice(&cat(&[
                b"priority-drift\t",
                stem,
                "\t상세=".as_bytes(),
                &it.pri,
                ", 인덱스=".as_bytes(),
                &row.pri,
                " (권위는 인덱스 — 경고)\n".as_bytes(),
            ]));
        }
    }
    Output { stdout: buf, stderr: B::new(), code: if viol { 1 } else { 0 } }
}

fn cmd_candidates(src: &Source, slugs: Option<&str>) -> Output {
    match candidate_rows(src, slugs) {
        Err(line) => Output { stdout: B::new(), stderr: line, code: CODE_UNAVAILABLE },
        Ok(rows) => {
            let mut buf = B::new();
            for r in rows {
                buf.extend_from_slice(&cat(&[r.stem.as_bytes(), b"\t", &r.status, b"\t", &r.priority, b"\t", &r.verdict, b"\n"]));
            }
            out_ok(buf)
        }
    }
}

fn short_titles(csv: &[u8]) -> B {
    let toks: Vec<B> = csv
        .split(|c| *c == b',')
        .filter(|t| !t.is_empty() && *t != b"-")
        .map(|t| t[11.min(t.len())..].to_vec())
        .collect();
    toks.join(&b", "[..])
}

fn next_action_for(v: &[u8]) -> B {
    if let Some(w) = v.strip_prefix(b"waiting:") {
        cat(&["선행 ".as_bytes(), &short_titles(w), " 완료 필요".as_bytes()])
    } else if v.starts_with(b"check:") {
        "선행 상태와 depends-on·series 관계를 확인·수정한 뒤 재판정".as_bytes().to_vec()
    } else {
        "fr_relations.sh validate 로 관계 데이터 수정".as_bytes().to_vec()
    }
}

fn state_label_for(v: &[u8]) -> B {
    if v == b"ready" {
        "착수 가능".as_bytes().to_vec()
    } else if let Some(w) = v.strip_prefix(b"waiting:") {
        cat(&["대기(선행: ".as_bytes(), &short_titles(w), ")".as_bytes()])
    } else if let Some(w) = v.strip_prefix(b"check:") {
        cat(&["확인 필요(선행 dropped·handed-off: ".as_bytes(), &short_titles(w), ")".as_bytes()])
    } else if let Some(e) = v.strip_prefix(b"error:") {
        cat(&["오류(".as_bytes(), e, ")".as_bytes()])
    } else {
        v.to_vec()
    }
}

fn cmd_auto_pick(src: &Source, slugs: Option<&str>) -> Output {
    let (rel, idx, pool) = match candidates_inner(src, slugs) {
        Ok(t) => t,
        Err(Failure::Read(r)) => {
            return Output {
                stdout: unavailable_block(&r, ERR_ACTION),
                stderr: B::new(),
                code: CODE_UNAVAILABLE,
            }
        }
        Err(Failure::Slugs(r)) => {
            return Output {
                stdout: unavailable_block(&r, SLUG_ACTION),
                stderr: err_line(&r),
                code: CODE_UNAVAILABLE,
            }
        }
    };
    let filter = norm_slugs(slugs).is_some();
    let mut in_pool = vec![false; rel.items.len()];
    for &p in &pool {
        in_pool[p] = true;
    }
    let mut eligible: Vec<usize> = Vec::new();
    let mut selectable: Vec<usize> = Vec::new();
    for &i in &rel.active {
        if filter && !in_pool[i] {
            continue;
        }
        if !matches!(rel.items[i].st.as_slice(), b"validated" | b"ready-for-request") {
            continue;
        }
        eligible.push(i);
        if rel.verdict[i] == b"ready" {
            selectable.push(i);
        }
    }
    let mut buf = B::new();
    if !selectable.is_empty() {
        let mut best: Option<usize> = None;
        let mut best_rank: Rank = (u8::MAX, 0, B::new());
        let mut best_date: &[u8] = b"";
        for &i in &selectable {
            let pri = idx.get(&rel.items[i].stem).map(|r| r.pri.as_slice()).unwrap_or(b"-");
            let rank = rank_of(pri);
            let date = &rel.items[i].stem[..10];
            if best.is_none() || rank < best_rank || (rank == best_rank && date < best_date) {
                best = Some(i);
                best_rank = rank;
                best_date = date;
            }
        }
        buf = cat(&[b"select\t", &rel.items[best.unwrap()].stem, b"\n"]);
    } else if eligible.is_empty() {
        buf.extend_from_slice(b"queue-empty\n");
    } else {
        buf.extend_from_slice(b"queue-blocked\n");
        for &i in &eligible {
            let v = &rel.verdict[i];
            buf.extend_from_slice(&cat(&[
                &rel.items[i].stem[11..],
                b"\t",
                &state_label_for(v),
                b"\t",
                &next_action_for(v),
                b"\n",
            ]));
        }
    }
    out_ok(buf)
}

/// 관계 명령. 명령 이름 검사는 `Relation::parse` 한 곳에서 합니다.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Relation {
    Readiness,
    Validate,
    Candidates,
    AutoPick,
}

impl Relation {
    pub fn parse(name: &str) -> Option<Relation> {
        match name {
            "readiness" => Some(Relation::Readiness),
            "validate" => Some(Relation::Validate),
            "candidates" => Some(Relation::Candidates),
            "auto-pick" => Some(Relation::AutoPick),
            _ => None,
        }
    }
}

pub fn run_relations(cmd: Relation, src: &Source, slugs: Option<&str>) -> Output {
    match cmd {
        Relation::Readiness => cmd_readiness(src),
        Relation::Validate => cmd_validate(src),
        Relation::Candidates => cmd_candidates(src, slugs),
        Relation::AutoPick => cmd_auto_pick(src, slugs),
    }
}
