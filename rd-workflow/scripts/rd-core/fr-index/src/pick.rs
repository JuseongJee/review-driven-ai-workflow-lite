//! 고르기(spec D7). 이관 전 `fr_do/pick.py` 의 판정을 옮긴 것입니다. 파일을 열지 않고 `Source` 와 `PickInput` 만 봅니다.

use crate::commands::{candidate_rows, CandRow, Output};
use crate::items::{item_related_files, lines_universal, py_strip};
use crate::load::Source;
use serde_json::Value;
use std::collections::{HashMap, HashSet};

const CHAIN_CAP: usize = 3;
const DEFAULT_MAX_STREAMS: u64 = 4;
const INTERACTIVE_STATUSES: [&[u8]; 3] = [b"idea", b"validated", b"ready-for-request"];
const HEADLESS_STATUSES: [&[u8]; 2] = [b"validated", b"ready-for-request"];
const BRANCH_PREFIX: &[u8] = b"refs/heads/fr/";
const CODE_UNAVAILABLE: i32 = 3;

/// 상태 폴더의 `active.tsv`. `Unknown` 은 상태 폴더를 찾지 못함, `Rows` 는 파일 내용(없거나 못 읽으면 빈 내용).
pub enum ActiveRows {
    Unknown,
    Rows(Vec<u8>),
}

pub struct PickInput {
    pub interactive: bool,
    pub slugs: String,
    pub max_streams: Option<u64>,
    pub exclude: String,
    pub active: ActiveRows,
    /// `git for-each-ref refs/heads/fr` 의 줄(`refs/heads/fr/<slug>`). None 이면 모든 감시 줄을 실행 중으로 봅니다.
    pub fr_branches: Option<Vec<Vec<u8>>>,
    /// `<root>/rd-workflow/config/workflow.json` 내용. None 이면 파일 없음.
    pub workflow_json: Option<Vec<u8>>,
}

struct ActiveRow {
    slug: Vec<u8>,
    paths: Vec<String>,
    stems: Vec<String>,
}

fn normalize(p: &str) -> &str {
    p.strip_prefix("_ROOT_FILES/").unwrap_or(p)
}

fn py_words(s: &str) -> Vec<&str> {
    s.split(|c: char| c.is_whitespace() || ('\u{1c}'..='\u{1f}').contains(&c)).filter(|w| !w.is_empty()).collect()
}

/// 칸을 `;` 로 나눠 앞뒤 공백을 지우고 빈 조각을 버립니다(이관 전 `pick.py` 의 `read_active`).
fn pieces(col: Option<&[u8]>) -> Vec<String> {
    let text = String::from_utf8_lossy(col.unwrap_or(b""));
    text.split(';').map(py_strip).filter(|x| !x.is_empty()).map(str::to_string).collect()
}

/// 줄 형식 `<slug>\t<경로;…>\t<stem;…>`. UTF-8 이 아닌 바이트는 바이트로 읽습니다(spec D9 I4).
fn parse_active(content: &[u8]) -> Vec<ActiveRow> {
    let mut out = Vec::new();
    for ln in lines_universal(content) {
        if ln.is_empty() {
            continue;
        }
        let cols: Vec<&[u8]> = ln.split(|&c| c == b'\t').collect();
        out.push(ActiveRow {
            slug: cols[0].to_vec(),
            paths: pieces(cols.get(1).copied()).iter().map(|p| normalize(p).to_string()).collect(),
            stems: pieces(cols.get(2).copied()),
        });
    }
    out
}

fn branch_gone(branches: &Option<Vec<Vec<u8>>>, slug: &[u8]) -> bool {
    match branches {
        None => false,
        Some(list) => !list.iter().any(|l| l.strip_prefix(BRANCH_PREFIX) == Some(slug)),
    }
}

fn max_streams_default(workflow_json: &Option<Vec<u8>>) -> u64 {
    let Some(bytes) = workflow_json else { return DEFAULT_MAX_STREAMS };
    let Ok(Value::Object(m)) = serde_json::from_slice::<Value>(bytes) else { return DEFAULT_MAX_STREAMS };
    match m.get("fr_do_max_streams") {
        Some(Value::Number(n)) => n.as_u64().filter(|&u| u > 0).unwrap_or(DEFAULT_MAX_STREAMS),
        _ => DEFAULT_MAX_STREAMS,
    }
}

fn p_overlap(p: &str, q: &str) -> bool {
    p == q || (p.ends_with('/') && q.starts_with(p)) || (q.ends_with('/') && p.starts_with(q))
}

fn overlap(a: &[String], b: &[String]) -> bool {
    a.iter().any(|p| b.iter().any(|q| p_overlap(p, q)))
}

fn line(parts: &[&[u8]]) -> Vec<u8> {
    parts.concat()
}

fn join_lines(lines: Vec<Vec<u8>>) -> Vec<u8> {
    let mut out = Vec::new();
    for l in lines {
        out.extend_from_slice(&l);
        out.push(b'\n');
    }
    out
}

fn fail(stderr: Vec<u8>) -> Output {
    Output { stdout: Vec::new(), stderr, code: CODE_UNAVAILABLE }
}

fn short(stem: &str) -> &str {
    &stem[11..]
}

pub fn pick(src: &Source, inp: &PickInput) -> Output {
    let slugs = if py_strip(&inp.slugs).is_empty() { None } else { Some(inp.slugs.as_str()) };
    let cands: Vec<CandRow> = match candidate_rows(src, slugs) {
        Ok(c) => c,
        Err(mut e) => {
            e.extend_from_slice("pick.sh: candidates 실행 불가 (rc 2)\n".as_bytes());
            return fail(e);
        }
    };
    let interactive = inp.interactive;
    let statuses: &[&[u8]] = if interactive { &INTERACTIVE_STATUSES } else { &HEADLESS_STATUSES };
    let mut active: Vec<ActiveRow> = Vec::new();
    if interactive {
        match &inp.active {
            ActiveRows::Unknown => {
                return fail(
                    "pick.sh: 상태 폴더를 찾지 못했습니다 — git worktree list 실패. --active 로 지정하십시오\n"
                        .as_bytes()
                        .to_vec(),
                )
            }
            ActiveRows::Rows(content) => {
                for row in parse_active(content) {
                    active.push(row);
                }
            }
        }
    }
    let mut stale: Vec<Vec<u8>> = Vec::new();
    let mut live: Vec<ActiveRow> = Vec::new();
    for row in active {
        if branch_gone(&inp.fr_branches, &row.slug) {
            if !stale.contains(&row.slug) {
                stale.push(row.slug);
            }
        } else {
            live.push(row);
        }
    }
    let active = live;
    let excluded: HashSet<&str> = py_words(&inp.exclude).into_iter().collect();
    let mut running: HashMap<&str, &[u8]> = HashMap::new();
    for row in &active {
        for st in &row.stems {
            running.entry(st.as_str()).or_insert(row.slug.as_slice());
        }
    }

    let mut holds: HashMap<String, Vec<u8>> = HashMap::new();
    let mut order: Vec<Vec<u8>> = Vec::new();
    let mut skips: Vec<Vec<u8>> = Vec::new();
    let mut eligible: Vec<&str> = Vec::new();
    for c in &cands {
        let stem = c.stem.as_str();
        if excluded.contains(stem) {
            // 호출 세션이 이번 회차에서 뺀 FR 은 다른 판정보다 먼저 이 사유로 냅니다.
            skips.push(line(&[b"skip\t", stem.as_bytes(), "\t이번 회차 중복 착수".as_bytes()]));
        } else if let Some(slug) = running.get(stem) {
            // 이미 실행 중인 줄기가 맡은 FR 은 상태·경로와 상관없이 다시 띄우지 않습니다.
            holds.insert(stem.to_string(), line(&["실행 중 줄기 ".as_bytes(), slug, " 의 FR".as_bytes()]));
        } else if !statuses.contains(&c.status.as_slice()) {
            skips.push(line(&[b"skip\t", stem.as_bytes(), "\t상태 ".as_bytes(), &c.status]));
        } else if interactive {
            if c.verdict == b"ready" {
                eligible.push(stem);
            } else {
                skips.push(line(&[b"skip\t", stem.as_bytes(), b"\t", &c.verdict]));
            }
        } else if c.verdict.starts_with(b"error:") {
            skips.push(line(&[b"skip\t", stem.as_bytes(), b"\t", &c.verdict]));
        } else {
            order.push(line(&[b"order\t", stem.as_bytes(), b"\t", &c.verdict]));
        }
    }

    if !interactive {
        order.extend(skips);
        return Output { stdout: join_lines(order), stderr: Vec::new(), code: 0 };
    }

    let mut unread: Vec<Vec<u8>> = Vec::new();
    let mut own: Vec<Vec<String>> = Vec::new();
    for s in &eligible {
        let rel = item_related_files(src, s);
        if rel.unread {
            unread.push(format!("unread\t{s}\trelated files 에 값이 있지만 경로를 읽지 못해 겹침을 판정하지 못함").into_bytes());
        }
        own.push(rel.paths);
    }
    let limit = inp.max_streams.unwrap_or_else(|| max_streams_default(&inp.workflow_json));

    let mut free: Vec<usize> = Vec::new();
    for s in 0..eligible.len() {
        match active.iter().find(|row| overlap(&own[s], &row.paths)) {
            Some(row) => {
                holds.insert(
                    eligible[s].to_string(),
                    line(&["실행 중 줄기 ".as_bytes(), &row.slug, " 와 겹침".as_bytes()]),
                );
            }
            None => free.push(s),
        }
    }

    // 우선순위 순으로 하나씩 겹치는 묶음에 합칩니다. 합친 크기가 상한을 넘는 FR 은 보류하고
    // 묶음 연결에 쓰지 않습니다 — 보류된 FR 이 서로 겹치지 않는 FR 을 한 줄기로 잇지 않게 합니다.
    let mut streams: Vec<Vec<usize>> = Vec::new();
    for &s in &free {
        let hit: Vec<usize> = streams
            .iter()
            .enumerate()
            .filter(|(_, g)| g.iter().any(|&t| overlap(&own[s], &own[t])))
            .map(|(i, _)| i)
            .collect();
        let hit_size: usize = hit.iter().map(|&i| streams[i].len()).sum();
        if hit_size + 1 > CHAIN_CAP {
            let first = streams[hit[0]][0];
            let why = format!("겹침 보류 — {} 와 같은 파일, 줄기당 {CHAIN_CAP}건 상한", short(eligible[first]));
            holds.insert(eligible[s].to_string(), why.into_bytes());
            continue;
        }
        if hit.is_empty() {
            streams.push(vec![s]);
            continue;
        }
        let mut merged: Vec<usize> = hit.iter().flat_map(|&i| streams[i].iter().copied()).collect();
        merged.push(s);
        merged.sort_by_key(|m| free.iter().position(|f| f == m));
        let at = hit[0];
        let hit_set: HashSet<usize> = hit.into_iter().collect();
        let mut next: Vec<Vec<usize>> =
            streams.into_iter().enumerate().filter(|(i, _)| !hit_set.contains(i)).map(|(_, g)| g).collect();
        next.insert(at, merged);
        streams = next;
    }
    let in_use: HashSet<&[u8]> = active.iter().map(|row| row.slug.as_slice()).collect();
    let room = (limit.saturating_sub(in_use.len() as u64)).min(streams.len() as u64) as usize;
    let cap_why = format!("동시 줄기 상한 {limit}");
    for kept in &streams[room..] {
        for &s in kept {
            holds.insert(eligible[s].to_string(), cap_why.clone().into_bytes());
        }
    }

    let mut lines: Vec<Vec<u8>> = Vec::new();
    for (n, kept) in streams[..room].iter().enumerate() {
        let mut paths: Vec<&str> = Vec::new();
        for &s in kept {
            for p in &own[s] {
                if !paths.contains(&p.as_str()) {
                    paths.push(p);
                }
            }
        }
        let stems: Vec<&str> = kept.iter().map(|&s| eligible[s]).collect();
        lines.push(format!("stream\t{}\t{}\t{}", n + 1, stems.join(","), paths.join(";")).into_bytes());
    }
    for c in &cands {
        if let Some(why) = holds.get(&c.stem) {
            lines.push(line(&[b"hold\t", c.stem.as_bytes(), b"\t", why]));
        }
    }
    lines.extend(unread);
    lines.extend(skips);
    for slug in &stale {
        lines.push(line(&[b"stale\t", slug, "\t로컬 브랜치 fr/".as_bytes(), slug, " 없음".as_bytes()]));
    }
    Output { stdout: join_lines(lines), stderr: Vec::new(), code: 0 }
}
