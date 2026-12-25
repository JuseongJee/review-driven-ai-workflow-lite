//! 상세 파일 파서(spec D4). 이관 전 awk 와 같게 바이트로 읽습니다.

use crate::load::Source;

pub type B = Vec<u8>;

pub const ACTIVE: [&str; 5] = ["idea", "validated", "ready-for-request", "blocked", "awaiting-merge"];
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

// 경로를 읽는 규칙의 정본은 셸의 _fr_related_files.sh 입니다. 아래 related_from_value 까지의 함수는 그 규칙의 Rust 사본이므로
// 규칙을 바꾸면 두 곳을 함께 고칩니다.

/// `.<영문으로 시작하는 확장자>` 로 끝나는지.
fn has_ext(t: &str) -> bool {
    t.rsplit_once('.').is_some_and(|(_, e)| {
        e.starts_with(|c: char| c.is_ascii_alphabetic()) && e.bytes().all(|c| c.is_ascii_alphanumeric())
    })
}

/// 단어(또는 공백이 든 조각)에서 문장 부호·줄 번호·설명 괄호를 뗀 뒤 저장소 상대 경로면 돌려줍니다.
pub(crate) fn related_token(word: &str) -> Option<&str> {
    let mut t = word;
    loop {
        let prev = t;
        t = t.strip_prefix(' ').unwrap_or(t);
        t = t.strip_suffix(' ').unwrap_or(t);
        t = t.strip_suffix([',', ';', ':', '.']).unwrap_or(t);
        if let Some(p) = t.rfind(':') {
            let digits = |s: &str| !s.is_empty() && s.bytes().all(|c| c.is_ascii_digit());
            let tail = &t[p + 1..];
            if digits(tail) || tail.split_once('-').is_some_and(|(a, b)| digits(a) && digits(b)) {
                t = &t[..p];
            }
        }
        t = t.strip_prefix("./").unwrap_or(t);
        let open = t.matches('(').count();
        let close = t.matches(')').count();
        if t.ends_with(')') && close > open {
            t = &t[..t.len() - 1];
        } else if t.starts_with('(') && open > close {
            t = &t[1..];
        } else if t.len() > 1 && t.starts_with('(') && t.ends_with(')') {
            let inner = &t[1..t.len() - 1];
            if inner.chars().find(|c| matches!(c, '(' | ')')) != Some(')') {
                t = inner;
            }
        } else if t.ends_with(')') || open > close {
            // 이름 뒤에 붙은 설명: x.sh(함수), x.sh(첫단어. 폴더 이름의 시작인 괄호((lnb), (.)photo)는 두고 넘어갑니다.
            let dir = t.rfind('/').map_or(0, |p| p + 1);
            let cut = t[dir..].rmatch_indices('(').map(|(i, _)| dir + i).find(|&i| i > dir && t.as_bytes()[i - 1] != b'(');
            if let Some(i) = cut {
                t = &t[..i];
            }
        }
        if t == prev {
            break;
        }
    }
    let chars_ok = t
        .bytes()
        .all(|c| c.is_ascii_alphanumeric() || matches!(c, b'_' | b'.' | b'@' | b'+' | b'(' | b')' | b'[' | b']' | b'/' | b'-' | b' '));
    if !chars_ok || t.starts_with(['/', '-']) || !t.bytes().any(|c| c.is_ascii_alphanumeric()) || t.split('/').any(|d| d == "..") {
        return None;
    }
    (t.contains('/') || has_ext(t)).then_some(t)
}

fn related_tokens(text: &str) -> Vec<&str> {
    let mut out: Vec<&str> = Vec::new();
    for t in text.split([' ', '\t', '\r', ',', '`']).filter_map(related_token) {
        if !out.contains(&t) {
            out.push(t);
        }
    }
    out
}

/// 백틱 안의 조각을 공백째 한 경로로 읽습니다. 목록·명령으로 보여 공백에서 나눠야 하면 None.
fn related_one(piece: &str) -> Option<&str> {
    let words: Vec<&str> = piece.split(' ').filter(|w| !w.is_empty()).collect();
    for (i, w) in words.iter().enumerate() {
        if i > 0 && (["/", "./", "../"].iter().any(|p| w.starts_with(p)) || (w.starts_with('-') && w.len() > 1)) {
            return None;
        }
        if i + 1 < words.len() && related_token(w).is_some_and(|t| t.ends_with('/') || has_ext(t)) {
            return None;
        }
    }
    related_token(piece)
}

/// 백틱 안의 글을 쉼표로 나눠 조각마다 경로를 모읍니다.
fn related_span(span: &str) -> Vec<&str> {
    span.split(',')
        .flat_map(|piece| match related_one(piece) {
            Some(t) => vec![t],
            None => related_tokens(piece),
        })
        .collect()
}

/// 백틱 쌍 안의 경로를 모읍니다. 쌍이 없거나 그 안에 경로가 없으면 값 전체에서 모읍니다. None 은 값이 없거나 - 인 것입니다.
pub(crate) fn related_from_value(value: &str) -> Option<Vec<&str>> {
    let bare: String = value.chars().filter(|c| !matches!(c, ' ' | '\t' | '\r' | '`')).collect();
    if bare.is_empty() || bare == "-" {
        return None;
    }
    // 홀수 번째 조각이 백틱 쌍 안입니다. 닫히지 않은 마지막 조각은 뺍니다.
    let parts: Vec<&str> = value.split('`').collect();
    let mut out: Vec<&str> = Vec::new();
    for t in parts[..parts.len() - 1].iter().skip(1).step_by(2).flat_map(|s| related_span(s)) {
        if !out.contains(&t) {
            out.push(t);
        }
    }
    Some(if out.is_empty() { related_tokens(value) } else { out })
}

fn is_shared(p: &str) -> bool {
    p == "rd-workflow/scripts/self_test.sh" || p.starts_with(".claude/rules/rd-workflow/")
}

/// 겹침 판정에 쓰는 소유 경로. unread 는 값이 있는데 경로를 하나도 읽지 못한 것입니다.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Related {
    pub paths: Vec<String>,
    pub unread: bool,
}

pub(crate) fn related_from_content(content: &[u8]) -> Related {
    let mut out = Related::default();
    let Some(line) = lines_universal(content).into_iter().find(|l| l.starts_with(b"- related files:")) else {
        return out;
    };
    let text = String::from_utf8_lossy(&line[b"- related files:".len()..]).replace('\t', " ");
    let Some(tokens) = related_from_value(&text) else { return out };
    out.unread = tokens.is_empty();
    for tok in tokens {
        let p = tok.strip_prefix("_ROOT_FILES/").unwrap_or(tok);
        if !p.is_empty() && !is_shared(p) && !out.paths.iter().any(|x| x == p) {
            out.paths.push(p.to_string());
        }
    }
    out
}

/// 상세 `<stem>.md` 의 `related files` 줄에서 경로를 모읍니다.
pub fn item_related_files(src: &Source, stem: &str) -> Related {
    let want = format!("{stem}.md");
    let Ok(items) = &src.items else { return Related::default() };
    match items.iter().find(|(n, _)| n.as_slice() == want.as_bytes()) {
        Some((_, content)) => related_from_content(content),
        None => Related::default(),
    }
}
