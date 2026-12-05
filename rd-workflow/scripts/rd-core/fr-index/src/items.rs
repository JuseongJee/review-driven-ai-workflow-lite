//! 상세 파일 파서(spec D4). 이관 전 awk 와 같게 바이트로 읽습니다.

use crate::load::Source;

pub type B = Vec<u8>;

pub const ACTIVE: [&str; 4] = ["idea", "validated", "ready-for-request", "blocked"];
pub const INACTIVE: [&str; 4] = ["done", "dropped", "parked", "handed-off"];

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Class {
    Active,
    Inactive,
    Nonstandard,
}

/// status 판정 규칙의 정본은 `_fr_status.sh` 입니다. 이 함수와 `parse_item` 의 status 줄 규칙은
/// 그 규칙의 Rust 사본이므로, 규칙을 바꾸면 두 곳을 함께 고칩니다.
pub fn class_of(v: &[u8]) -> Class {
    if ACTIVE.iter().any(|w| w.as_bytes() == v) {
        Class::Active
    } else if INACTIVE.iter().any(|w| w.as_bytes() == v) {
        Class::Inactive
    } else {
        Class::Nonstandard
    }
}

#[derive(Debug, Clone)]
pub struct Item {
    pub stem: B,
    /// 값이 비면 `-`.
    pub st: B,
    pub pri: B,
    pub dep: B,
    pub ser: B,
    pub rel: B,
}

pub struct Parsed {
    pub all: Vec<Item>,
    /// 형식을 벗어난 파일 이름(`.md` 뗀 값). 파일 순서.
    pub bad_names: Vec<B>,
}

fn is_ws(c: u8) -> bool {
    c == b' ' || c == b'\t' || c == b'\r'
}

fn trim(s: &[u8]) -> &[u8] {
    let mut a = 0;
    let mut b = s.len();
    while a < b && is_ws(s[a]) {
        a += 1;
    }
    while b > a && is_ws(s[b - 1]) {
        b -= 1;
    }
    &s[a..b]
}

fn nosp(s: &[u8]) -> B {
    s.iter().copied().filter(|c| !is_ws(*c)).collect()
}

/// 첫 `:` 뒤.
fn after_colon(line: &[u8]) -> &[u8] {
    match line.iter().position(|c| *c == b':') {
        Some(p) => &line[p + 1..],
        None => &[],
    }
}

fn dash_if_empty(v: B) -> B {
    if v.is_empty() {
        b"-".to_vec()
    } else {
        v
    }
}

/// `YYYY-MM-DD-<slug>`: 앞 10바이트가 날짜 모양, 11번째가 `-`, 나머지가 비어 있지 않은 `[a-z0-9-]`.
pub fn valid_stem(s: &[u8]) -> bool {
    if s.len() < 12 {
        return false;
    }
    for (i, c) in s[..10].iter().enumerate() {
        let ok = if i == 4 || i == 7 { *c == b'-' } else { c.is_ascii_digit() };
        if !ok {
            return false;
        }
    }
    s[10] == b'-' && s[11..].iter().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'-')
}

/// `\n` 으로 줄을 나눕니다. 끝 개행은 빈 줄을 만들지 않습니다.
pub fn lines_lf(content: &[u8]) -> Vec<&[u8]> {
    let mut v: Vec<&[u8]> = content.split(|c| *c == b'\n').collect();
    if content.last() == Some(&b'\n') {
        v.pop();
    }
    v
}

fn parse_item(stem: &[u8], content: &[u8]) -> Item {
    let mut sv: &[u8] = b"";
    let mut lv: &[u8] = b"";
    let (mut pri, mut dep, mut ser, mut rel) = (B::new(), B::new(), B::new(), B::new());
    for line in lines_lf(content) {
        if line.starts_with(b"- status:") {
            if sv.is_empty() {
                sv = trim(after_colon(line));
            }
        } else if line.starts_with("- 상태:".as_bytes()) {
            if lv.is_empty() {
                lv = trim(after_colon(line));
            }
        } else if line.starts_with(b"- priority:") {
            if pri.is_empty() {
                pri = nosp(after_colon(line));
            }
        } else if line.starts_with(b"- depends-on:") {
            if dep.is_empty() {
                dep = nosp(after_colon(line));
            }
        } else if line.starts_with(b"- series:") {
            if ser.is_empty() {
                ser = nosp(after_colon(line));
            }
        } else if line.starts_with(b"- relates:") {
            if rel.is_empty() {
                rel = nosp(after_colon(line));
            }
        }
    }
    let raw = if !sv.is_empty() { sv } else { lv };
    let tok = trim(raw);
    let tok = match tok.iter().position(|c| *c == b' ' || *c == b'\t') {
        Some(p) => &tok[..p],
        None => tok,
    };
    Item {
        stem: stem.to_vec(),
        st: dash_if_empty(tok.to_vec()),
        pri: dash_if_empty(pri),
        dep: dash_if_empty(dep),
        ser: dash_if_empty(ser),
        rel: dash_if_empty(rel),
    }
}

/// 0바이트 파일은 통째로 뺍니다(이관 전 awk 는 첫 줄이 없어 그 파일을 기록하지 않았음).
pub fn parse_items(items: &[(B, B)]) -> Parsed {
    let mut all = Vec::new();
    let mut bad_names = Vec::new();
    for (name, content) in items {
        if content.is_empty() {
            continue;
        }
        let stem = name.strip_suffix(b".md").unwrap_or(name);
        if !valid_stem(stem) {
            bad_names.push(stem.to_vec());
            continue;
        }
        all.push(parse_item(stem, content));
    }
    Parsed { all, bad_names }
}

// ---- related files (고르기용, 이관 전 `pick.py` 와 같게) ----

/// Python 텍스트 모드(universal newline)처럼 `\r\n`·`\r`·`\n` 모두를 줄 끝으로 보고 나눕니다.
pub fn lines_universal(content: &[u8]) -> Vec<&[u8]> {
    let mut out = Vec::new();
    let mut start = 0;
    let mut i = 0;
    while i < content.len() {
        match content[i] {
            b'\n' => {
                out.push(&content[start..i]);
                i += 1;
                start = i;
            }
            b'\r' => {
                out.push(&content[start..i]);
                i += if content.get(i + 1) == Some(&b'\n') { 2 } else { 1 };
                start = i;
            }
            _ => i += 1,
        }
    }
    if start < content.len() {
        out.push(&content[start..]);
    }
    out
}

/// Python `str.strip()` 의 공백 집합(유니코드 공백 + `\x1c`~`\x1f`).
pub(crate) fn py_strip(s: &str) -> &str {
    s.trim_matches(|c: char| c.is_whitespace() || ('\u{1c}'..='\u{1f}').contains(&c))
}

fn is_path_token(t: &str) -> bool {
    !t.is_empty()
        && t.bytes().all(|c| c.is_ascii_alphanumeric() || matches!(c, b'_' | b'.' | b'/' | b'-'))
        && !t.starts_with('-')
        && t != "."
        && t != ".."
}

fn is_shared(p: &str) -> bool {
    p == "rd-workflow/scripts/self_test.sh" || p.starts_with(".claude/rules/rd-workflow/")
}

pub(crate) fn related_from_content(content: &[u8]) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for line in lines_universal(content) {
        if !line.starts_with(b"- related files:") {
            continue;
        }
        let text = String::from_utf8_lossy(line);
        let mut rest: &str = &text;
        while let Some(a) = rest.find('`') {
            let after = &rest[a + 1..];
            let Some(b) = after.find('`') else { break };
            let tok = py_strip(&after[..b]);
            rest = &after[b + 1..];
            // 경로는 `/` 나 `.` 를 담은 토큰만입니다. 함수·명령 이름(`_probe`)은 버립니다.
            if is_path_token(tok) && tok.contains(['/', '.']) {
                let p = tok.strip_prefix("_ROOT_FILES/").unwrap_or(tok);
                if !p.is_empty() && !is_shared(p) && !out.iter().any(|x| x == p) {
                    out.push(p.to_string());
                }
            }
        }
        return out;
    }
    out
}

/// 상세 `<stem>.md` 의 `related files` 줄에서 백틱 안 경로를 모읍니다(spec D4).
pub fn item_related_files(src: &Source, stem: &str) -> Vec<String> {
    let want = format!("{stem}.md");
    let Ok(items) = &src.items else { return Vec::new() };
    match items.iter().find(|(n, _)| n.as_slice() == want.as_bytes()) {
        Some((_, content)) => related_from_content(content),
        None => Vec::new(),
    }
}
