//! 명령 `form`: git commit 의 대상이 지금 index 와 달라질 수 있는 형태인지 판정합니다(spec D2·D3·D6).
//! `scan` 의 마스킹·분해 루프·`State::judge` 를 `form` 모드로 재사용하고, 커밋 인자를 D6 의 표로 봅니다.

use crate::lex::ansi_c;
use crate::scan::{analyze_form, Kind, Sub};

pub struct Form {
    /// 커밋 대상이 지금 index 와 달라질 수 있음
    pub alter: bool,
    /// 근거 코드(spec D2 표). 형태 0 이면 빈 값.
    pub why: &'static str,
    /// 근거가 된 단어·문장(80바이트 안에서 UTF-8 글자 경계로 자름). 없으면 빈 값.
    pub tok: Vec<u8>,
}

const TOK_MAX: usize = 80;

/// 80바이트를 넘으면 80바이트 안의 마지막 UTF-8 글자 경계에서 자르고 `…` 를 붙입니다.
fn clip(tok: &[u8]) -> Vec<u8> {
    if tok.len() <= TOK_MAX {
        return tok.to_vec();
    }
    let mut cut = TOK_MAX;
    while cut > 0 && (tok[cut] & 0xC0) == 0x80 {
        cut -= 1;
    }
    let mut out = tok[..cut].to_vec();
    out.extend_from_slice("…".as_bytes());
    out
}

fn alter(why: &'static str, tok: &[u8]) -> Option<Form> {
    Some(Form { alter: true, why, tok: clip(tok) })
}

/// 단어 하나의 정보(spec D6). 표 판정은 이것만 씁니다.
struct WordInfo {
    /// 확장(`$`·백틱, `$'…'` 제외)이 있어 값이 실행 때 정해지는지
    unknown: bool,
    /// 확장 앞까지 아는 값(`unknown` 일 때)
    prefix: Vec<u8>,
    /// 갈라짐(분리 단어): 단어 하나로 쓰였을 때 실행 때 인자 수가 1 이 아닐 수 있는지
    split_word: bool,
    /// 갈라짐(붙인 값): 붙은 값이 다른 인자를 만들 수 있는지(인용하지 않은 확장, 겹따옴표 안 `$@`·`[@]`)
    split_attached: bool,
    /// 확장이 없을 때 인용을 걷어 낸 값
    value: Vec<u8>,
}

/// 단어를 훑은 조각. `Lit(바이트, 인용 안인지)`, 확장, 또는 인용 시작 자리.
enum Item {
    Lit(u8, bool),
    /// 인용(`'…'`·`"…"`·`$'…'`)이 시작한 자리. 글자가 없어도(`""`) 남겨, 중괄호 범위 표기가 인용을 품는지 셀 수 있게 한다.
    Quote,
    /// 확장. 인용 안의 확장이 `$@`·`[@]` 를 쓰는지 담음.
    Exp { quoted: bool, at_all: bool },
}

/// `$` 바로 뒤 글자가 확장을 시작하는지(`{`·`(`·`[`, 이름 글자, 숫자, 특수 매개변수 `@*#?-$!`).
/// 아니면(단어 끝, `/`·`.`·`%` 같은 기호, 따옴표) bash 는 `$` 를 글자 그대로 둡니다.
fn starts_expansion(nx: u8) -> bool {
    nx.is_ascii_alphanumeric() || b"_{([@*#?-$!".contains(&nx)
}

/// `$` 뒤의 확장 이름 끝(`$name`·`${…}`·`$(…)`·`$((…))`·특수 매개변수)까지 건너뜁니다. 반환은 확장이 끝난 다음 위치와
/// `$@`·`[@]` 사용 여부입니다. `i` 는 `$` 의 위치입니다.
fn skip_expansion(w: &[u8], i: usize) -> (usize, bool) {
    let n = w.len();
    let nx = if i + 1 < n { w[i + 1] } else { 0 };
    let span_end = |open: u8, close: u8, from: usize| -> usize {
        let mut depth = 0usize;
        let mut j = from;
        while j < n {
            let c = w[j];
            if c == b'\\' {
                j += 2;
                continue;
            }
            if c == b'\'' || c == b'"' {
                // 안의 같은 따옴표 끝까지 건너뜀(홑따옴표는 이스케이프 없음)
                let q = c;
                j += 1;
                while j < n && w[j] != q {
                    if q == b'"' && w[j] == b'\\' {
                        j += 1;
                    }
                    j += 1;
                }
                j += 1;
                continue;
            }
            if c == open {
                depth += 1;
            } else if c == close {
                depth -= 1;
                if depth == 0 {
                    return j + 1;
                }
            }
            j += 1;
        }
        n
    };
    match nx {
        b'(' => {
            let e = span_end(b'(', b')', i + 1);
            (e, false)
        }
        b'{' => {
            let e = span_end(b'{', b'}', i + 1);
            let body = &w[i + 2..e.saturating_sub(1).max(i + 2)];
            let at_all = body == b"@" || body.windows(3).any(|x| x == b"[@]");
            (e, at_all)
        }
        b'@' => (i + 2, true),
        c if c.is_ascii_alphabetic() || c == b'_' => {
            let mut j = i + 1;
            while j < n && (w[j].is_ascii_alphanumeric() || w[j] == b'_') {
                j += 1;
            }
            (j, false)
        }
        _ => (i + 2.min(n - i), false),
    }
}

/// 단어를 조각으로 나눕니다.
fn items(w: &[u8]) -> Vec<Item> {
    let n = w.len();
    let mut out = Vec::new();
    let mut q: u8 = 0;
    let mut i = 0;
    while i < n {
        let c = w[i];
        if q == b'\'' {
            if c == b'\'' {
                q = 0;
            } else {
                out.push(Item::Lit(c, true));
            }
            i += 1;
            continue;
        }
        if c == b'\\' {
            // `\<개행>` 은 줄 이음이라 둘 다 사라진다.
            if i + 1 < n && w[i + 1] == b'\n' {
                i += 2;
                continue;
            }
            if q == 0 {
                if i + 1 < n {
                    out.push(Item::Lit(w[i + 1], true));
                }
                i += 2;
                continue;
            }
            // 겹따옴표 안: `$` 백틱 `"` `\` 앞에서만 이스케이프
            if i + 1 < n && b"$`\"\\".contains(&w[i + 1]) {
                out.push(Item::Lit(w[i + 1], true));
                i += 2;
                continue;
            }
            out.push(Item::Lit(c, true));
            i += 1;
            continue;
        }
        if q == b'"' {
            if c == b'"' {
                q = 0;
                i += 1;
                continue;
            }
        } else if c == b'\'' || c == b'"' {
            q = c;
            out.push(Item::Quote);
            i += 1;
            continue;
        } else if c == b'$' && i + 1 < n && w[i + 1] == b'\'' {
            // `$'…'`(ANSI-C)는 확장이 아니다.
            out.push(Item::Quote);
            let mut j = i + 2;
            let mut seg = Vec::new();
            while j < n && w[j] != b'\'' {
                if w[j] == b'\\' && j + 1 < n {
                    seg.push(w[j]);
                    j += 1;
                }
                seg.push(w[j]);
                j += 1;
            }
            for b in ansi_c(&seg) {
                out.push(Item::Lit(b, true));
            }
            i = j + 1;
            continue;
        }
        // `$` 바로 뒤의 줄 이음(`\<개행>`)은 bash 가 먼저 지우므로 그 뒤 글자로 판별한다(`$\⏎name` 은 확장).
        let mut k = i + 1;
        while c == b'$' && k + 1 < n && w[k] == b'\\' && w[k + 1] == b'\n' {
            k += 2;
        }
        if c == b'$' && !(k < n && starts_expansion(w[k])) {
            // 인용 밖 `$"…"`(로캘 번역 문자열)는 `$` 가 사라지고 겹따옴표 문자열이 된다.
            if q == 0 && k < n && w[k] == b'"' {
                i = k;
                continue;
            }
            // 확장을 시작하지 않는 `$` 는 글자 그대로다(`cost$`, `a$/b`, `"cost$"`).
            out.push(Item::Lit(c, q != 0));
            i += 1;
            continue;
        }
        if c == b'$' {
            let (e, at) = skip_expansion(w, i);
            out.push(Item::Exp { quoted: q != 0, at_all: q != 0 && at });
            i = e.max(i + 1);
            continue;
        }
        if c == b'`' {
            let mut j = i + 1;
            while j < n && w[j] != b'`' {
                if w[j] == b'\\' {
                    j += 1;
                }
                j += 1;
            }
            out.push(Item::Exp { quoted: q != 0, at_all: false });
            i = j + 1;
            continue;
        }
        out.push(Item::Lit(c, q != 0));
        i += 1;
    }
    out
}

fn is_int(b: &[u8]) -> bool {
    let d = if matches!(b.first(), Some(b'+') | Some(b'-')) { &b[1..] } else { b };
    !d.is_empty() && d.iter().all(|c| c.is_ascii_digit())
}

/// 중괄호 범위 표기(`<정수>..<정수>` 또는 `<ASCII 영문자 하나>..<ASCII 영문자 하나>`).
fn is_range(b: &[u8]) -> bool {
    let Some(p) = b.windows(2).position(|x| x == b"..") else { return false };
    let (l, r) = (&b[..p], &b[p + 2..]);
    (is_int(l) && is_int(r)) || (l.len() == 1 && r.len() == 1 && l[0].is_ascii_alphabetic() && r[0].is_ascii_alphabetic())
}

/// 인용하지 않은 중괄호 확장이 있는지: 인용하지 않은 `{`(바로 앞이 `$` 가 아님)와 짝 `}` 사이가 쉼표를 품거나 범위 표기.
/// 짝은 스택으로 한 번에 맞추고, 사이의 쉼표·중괄호·인용 조각 수는 누적 개수로 셉니다. 짝 없는 `{` 나 겹친 중괄호가
/// 많아도 단어 길이에 비례하는 시간에 끝납니다.
fn has_brace_expansion(it: &[Item]) -> bool {
    let lit = |x: &Item, b: u8| matches!(x, Item::Lit(c, false) if *c == b);
    let n = it.len();
    // k 앞까지의 개수: 인용하지 않은 `,` / 인용하지 않은 `{`·`}` / 인용하지 않은 글자가 아닌 조각(인용 글자·확장)
    let mut commas = vec![0usize; n + 1];
    let mut braces = vec![0usize; n + 1];
    let mut other = vec![0usize; n + 1];
    for (k, x) in it.iter().enumerate() {
        commas[k + 1] = commas[k] + usize::from(lit(x, b','));
        braces[k + 1] = braces[k] + usize::from(lit(x, b'{') || lit(x, b'}'));
        other[k + 1] = other[k] + usize::from(!matches!(x, Item::Lit(_, false)));
    }
    let mut open = Vec::new();
    for (e, y) in it.iter().enumerate() {
        if lit(y, b'{') {
            open.push(e);
            continue;
        }
        if !lit(y, b'}') {
            continue;
        }
        let Some(s) = open.pop() else { continue };
        if s > 0 && matches!(it[s - 1], Item::Lit(b'$', _)) {
            continue;
        }
        if commas[e] > commas[s + 1] {
            return true;
        }
        // 범위 표기는 끝점이 정수나 영문자 하나라 안에 중괄호가 있으면 성립하지 않는다.
        // 중괄호 없는 짝은 서로 겹치지 않으므로 아래 복사는 모두 합쳐도 단어 길이를 넘지 않는다.
        if braces[e] == braces[s + 1] && other[e] == other[s + 1] {
            let bytes: Vec<u8> = it[s + 1..e]
                .iter()
                .map(|y| match y {
                    Item::Lit(c, _) => *c,
                    Item::Exp { .. } | Item::Quote => 0,
                })
                .collect();
            if is_range(&bytes) {
                return true;
            }
        }
    }
    false
}

fn word_info(w: &[u8]) -> WordInfo {
    let it = items(w);
    let mut unknown = false;
    let mut prefix = Vec::new();
    let mut split_word = false;
    let mut split_attached = false;
    for x in &it {
        match x {
            Item::Lit(c, quoted) => {
                if !unknown {
                    prefix.push(*c);
                }
                if !quoted && matches!(c, b'*' | b'?' | b'[') {
                    split_word = true;
                }
            }
            Item::Exp { quoted, at_all } => {
                unknown = true;
                if !quoted || *at_all {
                    split_word = true;
                    split_attached = true;
                }
            }
            Item::Quote => {}
        }
    }
    if has_brace_expansion(&it) {
        split_word = true;
    }
    // 값은 인용을 걷어 낸 조각에서 모은다. `lex::unquote` 는 글자 그대로인 `$` 도 값 미정으로 보므로 쓰지 않는다.
    let value = if unknown {
        Vec::new()
    } else {
        it.iter()
            .filter_map(|x| match x {
                Item::Lit(c, _) => Some(*c),
                Item::Exp { .. } | Item::Quote => None,
            })
            .collect()
    };
    WordInfo { unknown, prefix, split_word, split_attached, value }
}

const VALUE_LONG: [&[u8]; 12] = [
    b"--message",
    b"--file",
    b"--author",
    b"--date",
    b"--reuse-message",
    b"--reedit-message",
    b"--fixup",
    b"--squash",
    b"--template",
    b"--cleanup",
    b"--trailer",
    b"--gpg-sign",
];
const TARGET_LONG: [&[u8]; 3] = [b"--all", b"--include", b"--only"];

/// 묶음 글자를 왼쪽부터 본 결과. `Option` = 대상을 바꾸는 옵션 글자, `Attached` = 값을 받는 글자라 나머지는 붙인 값, `Undecided` = 끝까지 정해지지 않음.
enum Letter {
    Option,
    Attached,
    Undecided,
}

fn letters(l: &[u8]) -> Letter {
    for &c in l {
        match c {
            b'a' | b'i' | b'o' => return Letter::Option,
            b'm' | b'F' | b'C' | b'c' | b't' => return Letter::Attached,
            _ => {}
        }
    }
    Letter::Undecided
}

/// D6 의 표. `None` = 단어를 다 봄(형태 0).
fn judge_args(words: &[Vec<u8>]) -> Option<Form> {
    let mut skip = false;
    let mut dashdash = false;
    for w in words {
        let info = word_info(w);
        if skip {
            if info.split_word {
                return alter("split-value", w);
            }
            skip = false;
            continue;
        }
        if dashdash {
            return alter("after-dashdash", w);
        }
        if info.unknown {
            let p = &info.prefix;
            if p.starts_with(b"--") && p.contains(&b'=') {
                let name = &p[..p.iter().position(|&c| c == b'=').unwrap()];
                if TARGET_LONG.contains(&name) {
                    return alter("option", w);
                }
                if info.split_attached {
                    return alter("split-value", w);
                }
                continue;
            }
            if p.len() >= 2 && p[0] == b'-' && p[1] != b'-' {
                match letters(&p[1..]) {
                    Letter::Option => return alter("option", w),
                    Letter::Attached => {
                        if info.split_attached {
                            return alter("split-value", w);
                        }
                        continue;
                    }
                    Letter::Undecided => return alter("dynamic-arg", w),
                }
            }
            return alter("dynamic-arg", w);
        }
        let v = &info.value;
        if v == b"--" {
            dashdash = true;
            continue;
        }
        if TARGET_LONG.contains(&v.as_slice()) {
            return alter("option", w);
        }
        if VALUE_LONG.contains(&v.as_slice()) {
            skip = true;
            continue;
        }
        // 여기부터는 값이 확정된 단어다. 갈라짐(붙인 값)은 확장이 있을 때만 참이라(그러면 값 미정) 여기서는 보지 않는다.
        if v.starts_with(b"--") {
            continue;
        }
        if v.len() >= 2 && v[0] == b'-' {
            let l = &v[1..];
            for (idx, &c) in l.iter().enumerate() {
                match c {
                    b'a' | b'i' | b'o' => return alter("option", w),
                    b'm' | b'F' | b'C' | b'c' | b't' => {
                        if idx + 1 == l.len() {
                            skip = true;
                        }
                        break;
                    }
                    _ => {}
                }
            }
            continue;
        }
        return alter("path", w);
    }
    None
}

fn first_where<'a>(subs: &'a [Sub], f: impl Fn(&Sub) -> bool) -> Option<&'a Sub> {
    subs.iter().find(|s| f(s))
}

/// 명령 원문 → 형태 판정. `None` 은 해석 불가(마스킹 실패)입니다.
pub fn form(command: &[u8]) -> Option<Form> {
    let (a, b) = analyze_form(command)?;
    // 치환 안 git(커밋 포함)
    if let Some(s) = first_where(&a, |s| s.in_subst && matches!(s.kind, Kind::Git | Kind::Commit { .. } | Kind::CommitUnsure)) {
        return alter("subst-git", &s.sentence);
    }
    // 커밋 수
    let commits: Vec<usize> = b
        .iter()
        .enumerate()
        .filter(|(_, s)| matches!(s.kind, Kind::Commit { .. } | Kind::CommitUnsure))
        .map(|(i, _)| i)
        .collect();
    if commits.is_empty() {
        return alter("no-commit", b"");
    }
    if commits.len() >= 2 {
        return alter("multi-commit", &b[commits[1]].sentence);
    }
    let ci = commits[0];
    let words = match &b[ci].kind {
        Kind::CommitUnsure => return alter("env-split", b""),
        Kind::Commit { words } => words,
        _ => unreachable!(),
    };
    // 커밋보다 먼저 실행되는 명령은 cd 만 허용
    if let Some(s) = b[..ci].iter().find(|s| !matches!(s.kind, Kind::Cd | Kind::None)) {
        return alter("before-commit", &s.sentence);
    }
    Some(judge_args(words).unwrap_or(Form { alter: false, why: "", tok: Vec::new() }))
}
