//! 절대 경로 토큰 분해. baseline `_abs_path_tokens`(awk)를 바이트열로 옮겼습니다.
//! 명령 원문에서 `/` 로 시작하거나 `NAME=/…` 꼴인 단어를 나타난 순서대로, 중복 없이 모읍니다.
//! 파일 시스템을 읽지 않습니다. awk 와 달리 `\001` 을 보통 바이트로 다룹니다(spec D9 1).

use crate::lex::at;

/// 단어 하나를 마무리합니다. 절대 경로(또는 `NAME=/…`의 값)이면 중복 없이 목록에 더합니다.
fn flush(word: &mut Vec<u8>, in_word: &mut bool, out: &mut Vec<Vec<u8>>) {
    if !*in_word {
        return;
    }
    let mut v = std::mem::take(word);
    *in_word = false;
    if v.first() != Some(&b'/') {
        // `^[-A-Za-z0-9_]*=\/` 꼴이면 `=` 앞을 뗍니다.
        let name_len = v
            .iter()
            .take_while(|&&b| b == b'-' || b == b'_' || b.is_ascii_alphanumeric())
            .count();
        if v.get(name_len) == Some(&b'=') && v.get(name_len + 1) == Some(&b'/') {
            v.drain(..=name_len);
        } else {
            return;
        }
    }
    if !out.contains(&v) {
        out.push(v);
    }
}

pub fn abs_path_tokens(command: &[u8]) -> Vec<Vec<u8>> {
    let s = command;
    let len = s.len();
    let mut out: Vec<Vec<u8>> = Vec::new();
    let mut q: u8 = 0;
    let mut w: Vec<u8> = Vec::new();
    let mut in_word = false;
    let mut i = 1;
    while i <= len {
        let c = at(s, i);
        if q == b'\'' {
            if c == b'\'' {
                q = 0;
            } else {
                w.push(c);
            }
        } else if q == b'"' {
            if c == b'"' {
                q = 0;
            } else if c == b'\\' && i < len && b"\"\\$`".contains(&at(s, i + 1)) {
                i += 1;
                w.push(at(s, i));
            } else {
                w.push(c);
            }
        } else if c == b'\\' {
            if i < len {
                i += 1;
                if at(s, i) != b'\n' {
                    w.push(at(s, i));
                    in_word = true;
                }
            }
        } else if c == b'\'' || c == b'"' {
            q = c;
            in_word = true;
        } else if c == b'#' && !in_word {
            while i < len && at(s, i + 1) != b'\n' {
                i += 1;
            }
        } else if b" \t\n;|&()<>`".contains(&c) {
            flush(&mut w, &mut in_word, &mut out);
        } else {
            w.push(c);
            in_word = true;
        }
        i += 1;
    }
    flush(&mut w, &mut in_word, &mut out);
    out
}
