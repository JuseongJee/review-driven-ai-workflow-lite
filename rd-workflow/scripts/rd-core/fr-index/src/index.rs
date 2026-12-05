//! 인덱스 표 파서(spec D5). 이관 전 `read_index` 의 awk 와 같게 바이트로 읽습니다.

use crate::items::{lines_lf, valid_stem, B};
use std::collections::HashMap;

pub struct Row {
    pub pri: B,
    pub rel: B,
    pub sum: B,
}

/// stem → 행. 같은 stem 이 두 번이면 뒤 행이 이깁니다.
pub type Index = HashMap<B, Row>;

/// `\|` 를 가리키는 표시 바이트(이관 전 awk 의 SEN).
const SEN: u8 = 0x02;

fn is_ws(c: u8) -> bool {
    c == b' ' || c == b'\t' || c == b'\r'
}

fn trim(s: &[u8]) -> B {
    let mut a = 0;
    let mut b = s.len();
    while a < b && is_ws(s[a]) {
        a += 1;
    }
    while b > a && is_ws(s[b - 1]) {
        b -= 1;
    }
    s[a..b].to_vec()
}

fn nosp(s: &[u8]) -> B {
    s.iter().copied().filter(|c| !is_ws(*c)).collect()
}

fn unesc(s: &[u8]) -> B {
    let mut r = B::new();
    for &c in s {
        if c == SEN {
            r.extend_from_slice(b"\\|");
        } else {
            r.push(c);
        }
    }
    r
}

/// 줄을 칸으로 나눕니다. `\|` 를 왼쪽부터 겹치지 않게 표시 바이트로 바꾼 뒤 `|` 로 나누고
/// 첫 조각과 마지막 조각을 버립니다. 칸 수는 조각 수 - 2 (음수일 수 있음).
/// 줄 끝 공백을 뺀 마지막 바이트가 `|` 가 아니면(행 끝 `|` 생략, GitHub 표 문법이 허용) 닫는 `|` 가 있는 것으로 봅니다.
fn cells(line: &[u8]) -> (i64, Vec<B>) {
    let mut t = B::with_capacity(line.len());
    let mut i = 0;
    while i < line.len() {
        if line[i] == b'\\' && line.get(i + 1) == Some(&b'|') {
            t.push(SEN);
            i += 2;
        } else {
            t.push(line[i]);
            i += 1;
        }
    }
    let mut end = t.len();
    while end > 0 && is_ws(t[end - 1]) {
        end -= 1;
    }
    if end == 0 || t[end - 1] != b'|' {
        t.push(b'|');
    }
    let parts: Vec<&[u8]> = t.split(|c| *c == b'|').collect();
    let n = parts.len() as i64 - 2;
    let mut c = Vec::new();
    for p in parts.iter().skip(1).take(n.max(0) as usize) {
        c.push(p.to_vec());
    }
    (n, c)
}

fn is_date_row(line: &[u8]) -> bool {
    // ^\|[ \t]*DDDD-DD-DD[ \t]*\|
    if line.first() != Some(&b'|') {
        return false;
    }
    let mut i = 1;
    while i < line.len() && (line[i] == b' ' || line[i] == b'\t') {
        i += 1;
    }
    if line.len() < i + 10 {
        return false;
    }
    for (k, c) in line[i..i + 10].iter().enumerate() {
        let ok = if k == 4 || k == 7 { *c == b'-' } else { c.is_ascii_digit() };
        if !ok {
            return false;
        }
    }
    i += 10;
    while i < line.len() && (line[i] == b' ' || line[i] == b'\t') {
        i += 1;
    }
    line.get(i) == Some(&b'|')
}

/// `items/[A-Za-z0-9_.-]+\.md` 의 가장 왼쪽·가장 긴 일치에서 `items/` 와 `.md` 를 뗀 값.
fn stem_from_detail(d: &[u8]) -> Option<B> {
    let key = b"items/";
    let cls = |c: u8| c.is_ascii_alphanumeric() || matches!(c, b'_' | b'.' | b'-');
    let mut from = 0;
    while from + key.len() <= d.len() {
        if &d[from..from + key.len()] == key {
            let s = from + key.len();
            let mut e = s;
            while e < d.len() && cls(d[e]) {
                e += 1;
            }
            let run = &d[s..e];
            // run 안의 마지막 `.md` (앞에 한 글자 이상)
            let mut best = None;
            let mut p = 1;
            while p + 3 <= run.len() {
                if &run[p..p + 3] == b".md" {
                    best = Some(p);
                }
                p += 1;
            }
            if let Some(p) = best {
                return Some(run[..p].to_vec());
            }
        }
        from += 1;
    }
    None
}

fn with_path(msg: &[u8], path: &str) -> B {
    let mut v = msg.to_vec();
    v.extend_from_slice(format!(" ({path})").as_bytes());
    v
}

/// 인덱스를 읽습니다. `Err` 는 판정 불가 사유(이관 전 `ERR_REASON` 과 같은 바이트).
pub fn parse_index(content: &[u8], path: &str) -> Result<Index, B> {
    const REQ: [&str; 7] = ["날짜", "제목", "요약", "종류", "상태", "우선순위", "상세"];
    let mut idx = Index::new();
    let mut inidx = false;
    let mut n: i64 = 0; // 머리행 칸 수. 0 이면 아직 머리행 없음
    let mut pos: HashMap<B, usize> = HashMap::new();
    for (ln0, line) in lines_lf(content).into_iter().enumerate() {
        let lineno = ln0 + 1;
        if line.starts_with(b"## ") {
            inidx = line.starts_with("## 인덱스".as_bytes());
            continue;
        }
        if !(inidx && line.first() == Some(&b'|')) {
            continue;
        }
        if n == 0 {
            let (cnt, c) = cells(line);
            n = cnt;
            if n < 4 {
                let m = format!("인덱스 표 헤더 컬럼 수 부족 ({n}개, 최소 4개)");
                return Err(with_path(m.as_bytes(), path));
            }
            for (i, cell) in c.iter().enumerate() {
                pos.insert(trim(&unesc(cell)), i + 1);
            }
            let miss: Vec<&str> = REQ.iter().copied().filter(|r| !pos.contains_key(r.as_bytes())).collect();
            if !miss.is_empty() {
                let m = format!("인덱스 표 필수 헤더 없음: {}", miss.join(", "));
                return Err(with_path(m.as_bytes(), path));
            }
            let sp = pos["요약".as_bytes()];
            if sp != 3 {
                let m = format!("인덱스 표의 요약 컬럼이 3번째가 아님 ({sp}번째)");
                return Err(with_path(m.as_bytes(), path));
            }
            continue;
        }
        if !is_date_row(line) {
            continue;
        }
        let (k, c) = cells(line);
        if k < n {
            let m = format!("{lineno}행: 인덱스 데이터 행의 셀 수 부족 (헤더 {n}개, 행 {k}개)");
            return Err(with_path(m.as_bytes(), path));
        }
        // 요약: 3번째부터 K-N+3 번째 칸. 이관 전 awk 는 누적값이 빈 문자열이면 다음 칸에 `|` 를 붙이지 않습니다.
        let mut sum = B::new();
        for cell in c.iter().take((k - n + 3) as usize).skip(2) {
            let u = unesc(cell);
            if sum.is_empty() {
                sum = u;
            } else {
                sum.push(b'|');
                sum.extend_from_slice(&u);
            }
        }
        let colv = |name: &str| -> B {
            let Some(&p) = pos.get(name.as_bytes()) else { return B::new() };
            if p <= 2 {
                trim(&unesc(&c[p - 1]))
            } else if p == 3 {
                trim(&sum)
            } else {
                trim(&unesc(&c[(k - n) as usize + p - 1]))
            }
        };
        let mut pv = nosp(&colv("우선순위"));
        if pv.is_empty() {
            pv = b"-".to_vec();
        }
        let pri_ok = pv == b"-"
            || (pv.len() >= 2 && pv[0] == b'P' && pv[1..].iter().all(|c| c.is_ascii_digit()));
        if !pri_ok {
            let mut m = format!("{lineno}행: 우선순위 셀 형식 오류 (기대: P<숫자> 또는 -, 실제: ").into_bytes();
            m.extend_from_slice(&pv);
            m.extend_from_slice(") — 셀 수 또는 컬럼 정렬 확인 필요".as_bytes());
            return Err(with_path(&m, path));
        }
        let d = colv("상세");
        let mut stem = stem_from_detail(&d).unwrap_or_default();
        if stem.is_empty() {
            stem = colv("날짜");
            stem.push(b'-');
            stem.extend_from_slice(&colv("제목"));
        }
        let mut r = nosp(&colv("관계"));
        if r.is_empty() {
            r = b"-".to_vec();
        }
        if !valid_stem(&stem) {
            let mut m = "인덱스 행의 stem 형식 오류 (기대: YYYY-MM-DD-<slug>): ".as_bytes().to_vec();
            m.extend_from_slice(&stem);
            return Err(m);
        }
        idx.insert(stem, Row { pri: pv, rel: r, sum: trim(&sum) });
    }
    if n == 0 {
        return Err(with_path("인덱스 표 헤더를 찾을 수 없음".as_bytes(), path));
    }
    Ok(idx)
}
