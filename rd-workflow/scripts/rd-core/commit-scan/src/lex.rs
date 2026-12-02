//! 셸 워드 처리 함수 모음. baseline `_commit_scan.awk` 의 함수를 같은 이름·같은 순서로 옮겼습니다.
//! 모든 입력과 결과는 바이트열입니다. 인덱스는 awk 처럼 1 부터 셉니다(`at`). 범위 밖은 0 을 돌려주며
//! awk 의 빈 문자열(`substr` 가 범위를 벗어난 경우)에 해당합니다.

/// 마스킹 자리표시 문자(0x04). awk 의 `PH`.
pub const PH: u8 = 4;

/// awk `substr(s, i, 1)` 의 바이트판. 1 기준이며 범위 밖이면 0(= awk 의 빈 문자열).
#[inline]
pub fn at(s: &[u8], i: usize) -> u8 {
    if i >= 1 && i <= s.len() {
        s[i - 1]
    } else {
        0
    }
}

/// awk 의 `fill(k)`. 자리표시 k 개.
pub fn fill(k: usize) -> Vec<u8> {
    vec![PH; k]
}

/// awk 의 `normpath`. BWK awk 의 `split(s, a, "/")` 는 개행에서도 끊으므로 같이 끊는다(결함을 그대로 옮김).
pub fn normpath(p: &[u8]) -> Vec<u8> {
    let mut out: Vec<&[u8]> = Vec::new();
    for seg in p.split(|&b| b == b'/' || b == b'\n') {
        if seg.is_empty() || seg == b"." {
            continue;
        }
        if seg == b".." {
            out.pop();
            continue;
        }
        out.push(seg);
    }
    if out.is_empty() {
        return b"/".to_vec();
    }
    let mut r = Vec::new();
    for seg in out {
        r.push(b'/');
        r.extend_from_slice(seg);
    }
    r
}

/// awk 의 `p ~ /(^|\/)\.\.(\/|$)/` — `..` 세그먼트가 있는가.
pub fn has_dotdot(p: &[u8]) -> bool {
    p.split(|&b| b == b'/').any(|seg| seg == b"..")
}

/// awk 의 `sub(/^.*\//, "", s)` — 마지막 `/` 까지 지웁니다.
pub fn basename(s: &[u8]) -> Vec<u8> {
    match s.iter().rposition(|&b| b == b'/') {
        Some(p) => s[p + 1..].to_vec(),
        None => s.to_vec(),
    }
}

/// heredoc 델리미터의 quote removal. **인용이 하나라도 있으면 body 는 LITERAL** 이다. 결과 `(값, 인용 여부)`.
/// 홑따옴표 안의 백슬래시는 리터럴이고(`<<'E\OF'` 의 델리미터는 `E\OF`), 인용 밖 백슬래시는
/// 제거되며(`<<\EOF` -> `EOF`), `$'…'` 는 ANSI-C 로 해석된다(`<<$'EOF'` -> `EOF`).
/// 문맥 구분 없이 백슬래시를 지우면 종료 줄과 어긋나 판정 불가로 떨어지고, 폴백의 legacy 글롭이
/// body 를 실제 커밋으로 오탐해 **오탐 해소가 깨진다**(awk 시절 실측 재현).
pub fn hd_unquote(w: &[u8]) -> (Vec<u8>, bool) {
    let n = w.len();
    let mut out = Vec::new();
    let mut lit = false;
    let mut i = 1;
    while i <= n {
        let c = at(w, i);
        if c == b'\'' {
            lit = true;
            i += 1;
            while i <= n {
                let c = at(w, i);
                if c == b'\'' {
                    break;
                }
                out.push(c);
                i += 1;
            }
            i += 1;
            continue;
        }
        if c == b'"' {
            lit = true;
            i += 1;
            while i <= n {
                let c = at(w, i);
                if c == b'"' {
                    break;
                }
                if c == b'\\' {
                    let nx = at(w, i + 1);
                    if nx == b'$' || nx == b'`' || nx == b'"' || nx == b'\\' {
                        i += 1;
                        out.push(nx);
                        i += 1;
                        continue;
                    }
                }
                out.push(c);
                i += 1;
            }
            i += 1;
            continue;
        }
        if c == b'$' && at(w, i + 1) == b'\'' {
            lit = true;
            i += 2;
            let mut seg = Vec::new();
            while i <= n {
                let c = at(w, i);
                if c == b'\'' {
                    break;
                }
                if c == b'\\' {
                    seg.push(c);
                    i += 1;
                    if i <= n {
                        seg.push(at(w, i));
                        i += 1;
                    }
                    continue;
                }
                seg.push(c);
                i += 1;
            }
            out.extend(ansi_c(&seg));
            i += 1;
            continue;
        }
        if c == b'\\' {
            lit = true;
            i += 1;
            if i <= n {
                out.push(at(w, i));
            }
            i += 1;
            continue;
        }
        out.push(c);
        i += 1;
    }
    (out, lit)
}

/// `$'…'` 안의 ANSI-C escape 를 bash 3.2 규칙으로 복원한다. 토큰화 단계의 **정적 변환**이므로
/// 런타임 결정이 아니다.
/// **NUL 은 "표현 불가" 가 아니라 truncation 이다** — bash 3.2 는 ANSI-C 세그먼트를 NUL 앞에서
/// 자르고 같은 워드의 바깥 suffix 는 계속 결합한다(실측: `$'commit\0ignored'` → `commit`,
/// `$'com\0x'mit` → `commit`, `\x00`·`\c@` 동일). 값을 버리면 실제 커밋을 놓치고,
/// 값 안에 표식을 실으면 같은 byte 의 정상 문자와 구분되지 않는다(둘 다 실측으로 확인된 결함).
/// 따라서 NUL 을 만나면 **그 앞까지 반환**한다.
pub fn ansi_c(s: &[u8]) -> Vec<u8> {
    let n = s.len();
    let mut out = Vec::new();
    let mut i = 1;
    while i <= n {
        let c = at(s, i);
        if c != b'\\' {
            out.push(c);
            i += 1;
            continue;
        }
        i += 1;
        let nx = at(s, i);
        match nx {
            b'n' => out.push(b'\n'),
            b't' => out.push(b'\t'),
            b'r' => out.push(b'\r'),
            b'a' => out.push(7),
            b'b' => out.push(8),
            b'f' => out.push(12),
            b'v' => out.push(11),
            b'e' | b'E' => out.push(27),
            b'\\' | b'\'' | b'"' | b'?' => out.push(nx),
            b'c' => {
                // \cX — control 문자. bash 3.2 규칙은 **하위 5비트**(c & 0x1F)다. 영문만 처리하면
                // `$'\c['`(=27)·`$'\c?'`(=31) 같은 값을 문자 그대로 남겨 heredoc 델리미터를 다르게
                // 기억한다(실측: `[`→27, `?`→31, `A`→1, `_`→31 — 전부 c & 0x1F 와 일치).
                // awk 의 ORD 표는 0x01..0x7f 만 있어, 0x80 이상 바이트는 표에 없어 0 이 되고 NUL 로 잘린다.
                i += 1;
                if i > n {
                    out.extend_from_slice(b"\\c");
                    continue;
                }
                let c = at(s, i);
                let v = if (1..128).contains(&c) { c % 32 } else { 0 };
                if v == 0 {
                    return out; // \c@ = NUL -> 세그먼트를 여기서 자른다
                }
                out.push(v);
            }
            b'x' => {
                // \xHH — 최대 2자리. baseline awk 는 `index("0123456789abcdef", "")` 가 1 이라
                // 세그먼트 끝(빈 문자열)을 16진 숫자 `0` 으로 읽는다(awk 20200816 실측: `$'commit\x'` 는
                // `commit` 으로 잘린다). bash 의 뜻과 다르지만 판정은 awk 와 같아야 하므로 그대로 옮긴다.
                let mut v: u32 = 0;
                let mut cnt = 0;
                while cnt < 2 {
                    let d = if i + 1 > n {
                        0
                    } else {
                        match (at(s, i + 1) as char).to_ascii_lowercase().to_digit(16) {
                            Some(d) => d,
                            None => break,
                        }
                    };
                    v = v * 16 + d;
                    i += 1;
                    cnt += 1;
                }
                if cnt == 0 {
                    out.push(b'x');
                    i += 1;
                    continue;
                }
                if v == 0 {
                    return out; // NUL -> 세그먼트를 여기서 자른다
                }
                out.push(v as u8);
            }
            b'0'..=b'7' => {
                // \nnn / \0nnn — 최대 3자리 8진
                let mut v: u32 = 0;
                let mut cnt = 0;
                while cnt < 3 {
                    let d = at(s, i);
                    if !(b'0'..=b'7').contains(&d) {
                        break;
                    }
                    v = v * 8 + (d - b'0') as u32;
                    i += 1;
                    cnt += 1;
                }
                i -= 1;
                // **8-bit 로 정규화한 뒤 NUL 을 판정한다** — `\400` 은 256 이지만 byte 로는 NUL 이므로
                // bash 는 세그먼트를 여기서 자른다(실측: `$'commit\400ignored'` 의 argv 는 `commit`).
                // 정수 그대로 `v == 0` 만 보면 이 형태를 놓친다.
                let v = (v % 256) as u8;
                if v == 0 {
                    return out; // NUL -> 세그먼트를 여기서 자른다
                }
                out.push(v);
            }
            _ => {
                // **알려지지 않은 escape 는 백슬래시를 보존한다** — bash 3.2 실측: $'com\mit' 의 argv 는
                // `com\mit` 이지 `commit` 이 아니다. 백슬래시를 지우면 실행되지도 않는 명령을 차단하는
                // 오탐이 된다.
                out.push(b'\\');
                if nx != 0 || i <= n {
                    out.push(nx);
                }
            }
        }
        i += 1;
    }
    out
}

/// `env -S <string>` 전용 lexer 의 결과. awk 의 `ESW[1..ESN]`, `ES_UNSURE`, `ES_BAD`.
#[derive(Default)]
pub struct EnvS {
    pub words: Vec<Vec<u8>>,
    pub unsure: bool,
    pub bad: bool,
}

/// `env -S <string>` 전용 lexer. 확장이 섞이면 `unsure`.
/// 단순 whitespace split 에 예외를 덧붙이면 규칙이 계속 어긋나므로(선행 구분자가 빈 워드를
/// 만들어 미탐, 인용을 못 읽어 과탐 — 둘 다 실측) 문법을 직접 읽는다.
/// 지원 플랫폼(macOS/FreeBSD env) 규칙 — 실측으로 확인한 것:
///   * 공백·탭과 `\_` 는 인자 구분자. **선행·후행·연속 구분자는 빈 인자를 만들지 않는다**
///     (`env -S ' git --version'`·`'\_git --version'`·`'git  --version'` 모두 git 을 실행).
///   * `'…'` 는 리터럴, `"…"` 는 escape 를 해석. 인용 안에서는 구분자가 아니다
///     (`env -S 'printf "git commit\n"'` 은 문자열을 출력할 뿐 git 을 실행하지 않는다).
///   * escape: `\_`(구분) `\t \n \v \f \r`(제어) `\\ \' \" \# \$`(리터럴) `\c`(이후 전부 버림)
///   * `$…` 확장은 값이 런타임 결정이므로 unsure 로 올린다.
pub fn env_s_lex(s: &[u8]) -> EnvS {
    let mut r = EnvS::default();
    let mut w: Vec<u8> = Vec::new();
    let mut open = false;
    let mut q: u8 = 0;
    let n = s.len();
    let mut i = 1;
    while i <= n {
        let c = at(s, i);
        if q == b'\'' {
            if c == b'\'' {
                q = 0;
                i += 1;
                continue;
            }
            w.push(c);
            open = true;
            i += 1;
            continue;
        }
        if q == b'"' {
            if c == b'"' {
                q = 0;
                i += 1;
                continue;
            }
            if c == b'\\' {
                let nx = at(s, i + 1);
                if nx == b'"' || nx == b'\\' || nx == b'$' || nx == b'`' {
                    i += 1;
                    w.push(nx);
                    open = true;
                    i += 1;
                    continue;
                }
                w.push(c);
                open = true;
                i += 1;
                continue;
            }
            if c == b'$' {
                r.unsure = true; // 겹따옴표 안 확장
                return r;
            }
            w.push(c);
            open = true;
            i += 1;
            continue;
        }
        if c == b'\'' || c == b'"' {
            q = c;
            open = true;
            i += 1;
            continue;
        }
        if c == b' ' || c == b'\t' {
            if open {
                r.words.push(std::mem::take(&mut w));
                open = false;
            }
            i += 1;
            continue;
        }
        if c == b'\\' {
            let nx = at(s, i + 1);
            if nx == b'_' {
                i += 1;
                if open {
                    r.words.push(std::mem::take(&mut w));
                    open = false;
                }
                i += 1;
                continue;
            }
            // `\c` 는 이후를 버리지만 **조립 중인 워드는 보존**한다
            // (실측: `env -S 'printf ok\cignored'` 가 `ok` 를 출력한다).
            if nx == b'c' {
                if open {
                    r.words.push(w);
                }
                return r;
            }
            let ctl = match nx {
                b't' => Some(b'\t'),
                b'n' => Some(b'\n'),
                b'v' => Some(11),
                b'f' => Some(12),
                b'r' => Some(b'\r'),
                _ => None,
            };
            if let Some(b) = ctl {
                i += 1;
                w.push(b);
                open = true;
                i += 1;
                continue;
            }
            if i + 1 > n {
                // awk 의 `nx == ""` — 끝의 백슬래시
                open = true;
                i += 1;
                continue;
            }
            // macOS env 가 인정하는 escape 만 처리한다. 그 밖은 `Invalid sequence '\X' in -S` 로
            // **utility 실행 전에 종료**되므로 커밋이 아니다(실측: `env -S 'git com\mit'` → exit 1).
            if nx != b'\\' && nx != b'\'' && nx != b'"' && nx != b'#' && nx != b'$' {
                r.bad = true;
                return r;
            }
            i += 1;
            w.push(nx);
            open = true;
            i += 1;
            continue;
        }
        if c == b'$' {
            r.unsure = true;
            return r;
        }
        // man page 규칙은 "새 인자가 # 로 시작하면" 이므로 **첫 워드에 한정되지 않는다**
        // (실측: `env -S 'printf # ignored' ok` 가 `ok` 를 출력한다 — # 뒤 split 문자열만 버려지고
        // 원래 argv 는 그대로 이어진다).
        if c == b'#' && !open {
            return r; // 새 워드 위치의 # 는 주석
        }
        w.push(c);
        open = true;
        i += 1;
    }
    if q != 0 {
        r.unsure = true; // 닫히지 않은 인용
        return r;
    }
    if open {
        r.words.push(w);
    }
    r
}

/// wrapper 별 short option 스펙. awk 의 `WF`(인자 없는 플래그)·`WA`(인자 소비)·`WQ`(조회, 실행 아님).
fn wrapper_spec(name: &[u8]) -> (&'static [u8], &'static [u8], &'static [u8]) {
    match name {
        b"env" => (b"0iv", b"CPSu", b""),
        b"exec" => (b"cl", b"a", b""),
        b"time" => (b"alhp", b"o", b""), // /usr/bin/time
        b"shtime" => (b"p", b"", b""),   // 셸 예약어 time
        b"command" => (b"p", b"", b"vV"),
        _ => (b"", b"", b""),
    }
}

/// `parse_cluster` 의 결과. awk 의 반환값과 `OPT_ARG`·`OPT_VAL`·`OPT_EAT`.
pub struct Cluster {
    /// 0 정상 / 1 조회(실행 아님) / 2 미지원 옵션(실행 아님)
    pub rc: u8,
    /// 인자 소비 옵션 문자, 0 = 없음
    pub opt_arg: u8,
    /// 붙임 값
    pub opt_val: Vec<u8>,
    /// 다음 워드를 소비하는가
    pub opt_eat: bool,
}

/// wrapper 별 short option 스펙과 cluster 파서.
/// 지원 플랫폼(macOS) usage 기준:
///   env     [-0iv] [-C workdir] [-P utilpath] [-S string] [-u name]
///   exec    [-cl] [-a name]
///   time    [-al] [-h|-p] [-o file]
///   command [-pVv]
/// short option 은 **묶어 쓸 수 있다** (`env -iC <dir>`·`exec -ca label`·`time -ao <file>` —
/// 셋 다 실측으로 utility 를 실행한다). 독립 spelling 만 처리하면 그 형태가 통째로 미탐이 된다.
/// 또한 **미지원 옵션은 wrapper 가 오류로 끝나 utility 를 실행하지 않는다**(`command -x git commit`
/// 은 invalid option 으로 exit 2) — 이를 소비하고 커밋으로 세면 실행되지 않은 커밋을 차단하는
/// 오탐이 된다.
pub fn parse_cluster(w: &[u8], name: &[u8]) -> Cluster {
    let (wf, wa, wq) = wrapper_spec(name);
    let n = w.len();
    let mut r = Cluster { rc: 0, opt_arg: 0, opt_val: Vec::new(), opt_eat: false };
    for i in 2..=n {
        let c = at(w, i);
        if wq.contains(&c) {
            r.rc = 1;
            return r;
        }
        if wa.contains(&c) {
            r.opt_arg = c;
            if i < n {
                r.opt_val = w[i..].to_vec();
            } else {
                r.opt_eat = true;
            }
            return r;
        }
        if wf.contains(&c) {
            continue;
        }
        r.rc = 2;
        return r;
    }
    r
}

/// 이미 복원된 값에 대한 경로 검사 — 확장 메타문자가 있으면 리터럴이 아니다. 실패는 빈 값.
pub fn literal_path_val(v: &[u8]) -> Vec<u8> {
    if v.is_empty() || v.iter().any(|b| b"$`*?[~".contains(b)) {
        return Vec::new();
    }
    v.to_vec()
}

/// 원본 워드에서 인용·이스케이프를 제거해 **셸이 실제로 보는 워드 값**을 만든다.
/// 'git' commit / g"it" commit / git com'mit' / g\it commit 은 quote removal 후 직접 호출이다.
/// 확장($ 또는 backtick)이 섞이면 값이 런타임에 결정되므로 빈 값(불확정)을 반환한다.
pub fn unquote(w: &[u8]) -> Vec<u8> {
    let n = w.len();
    let mut out = Vec::new();
    let mut q: u8 = 0;
    let mut i = 1;
    while i <= n {
        let mut c = at(w, i);
        if q == b'\'' {
            // 홑따옴표 안 — 백슬래시도 리터럴
            if c == b'\'' {
                q = 0;
                i += 1;
                continue;
            }
            out.push(c);
            i += 1;
            continue;
        }
        if c == b'\\' {
            let nx = at(w, i + 1);
            // `\<개행>` 은 line continuation — bash 가 토큰화 전에 **둘 다 제거**한다(워드가 이어진다).
            // 홑따옴표 안은 위에서 이미 리터럴로 처리되므로 여기 도달하지 않는다.
            if nx == b'\n' {
                i += 2;
                continue;
            }
            if q == 0 {
                // 인용 밖 — 다음 문자 리터럴화
                i += 1;
                if i <= n {
                    out.push(nx);
                }
                i += 1;
                continue;
            }
            // 겹따옴표 안 — $ ` " \ 앞에서만 이스케이프, 그 외는 백슬래시 유지
            if nx == b'$' || nx == b'`' || nx == b'"' || nx == b'\\' {
                i += 1;
                out.push(nx);
                i += 1;
                continue;
            }
            out.push(c);
            i += 1;
            continue;
        }
        if q == 0 {
            if c == b'\'' || c == b'"' {
                q = c;
                i += 1;
                continue;
            }
            // $'...' 는 ANSI-C 인용이다. `git $'commit'` 은 quote removal 후 직접 호출이며
            // 런타임 결정이 아니라 **정적 lexical rule** 이므로 AC3b 의 차단 대상이다.
            // escape 도 정적 변환이므로 ansi_c() 로 복원한다. 판정 불가 폴백으로 보내면 hook 종단에서
            // 1단 필터(백슬래시 단순 제거)와 legacy 글롭이 모두 통과시켜 **차단이 뚫린다**
            // (`git $'com\x6dit'` 실측 — bash argv 는 [commit]).
            if c == b'$' && at(w, i + 1) == b'\'' {
                i += 2;
                let mut seg = Vec::new();
                while i <= n {
                    c = at(w, i);
                    if c == b'\'' {
                        break;
                    }
                    if c == b'\\' {
                        seg.push(c);
                        i += 1;
                        if i <= n {
                            seg.push(at(w, i));
                            i += 1;
                        }
                        continue;
                    }
                    seg.push(c);
                    i += 1;
                }
                if i > n {
                    return Vec::new(); // 닫히지 않음 -> 값 확정 불가
                }
                out.extend(ansi_c(&seg)); // NUL 이 있으면 그 앞까지만 값에 들어간다
                i += 1; // 닫는 ' 다음
                continue;
            }
            if c == b'$' || c == b'`' {
                return Vec::new();
            }
            out.push(c);
            i += 1;
            continue;
        }
        if c == q {
            q = 0; // q == "\""
            i += 1;
            continue;
        }
        if c == b'$' || c == b'`' {
            return Vec::new();
        }
        out.push(c);
        i += 1;
    }
    if q != 0 {
        return Vec::new();
    }
    out
}

/// 원본 워드에서 리터럴 경로를 복원한다. 확장이 섞이면 빈 값.
pub fn literal_path(w: &[u8]) -> Vec<u8> {
    let n = w.len();
    let mut out = Vec::new();
    let mut q: u8 = 0;
    let mut i = 1;
    while i <= n {
        let c = at(w, i);
        if q == b'\'' {
            if c == b'\'' {
                q = 0;
                i += 1;
                continue;
            }
            out.push(c);
            i += 1;
            continue;
        }
        if c == b'\\' {
            let nx = at(w, i + 1);
            if nx == b'\n' {
                i += 2; // line continuation — 둘 다 제거
                continue;
            }
            if q == 0 {
                i += 1;
                if i <= n {
                    out.push(nx);
                }
                i += 1;
                continue;
            }
            if nx == b'$' || nx == b'`' || nx == b'"' || nx == b'\\' {
                i += 1;
                out.push(nx);
                i += 1;
                continue;
            }
            out.push(c);
            i += 1;
            continue;
        }
        if q == 0 {
            if c == b'\'' || c == b'"' {
                q = c;
                i += 1;
                continue;
            }
            if b"$`*?[~".contains(&c) {
                return Vec::new();
            }
            out.push(c);
            i += 1;
            continue;
        }
        if c == q {
            q = 0;
            i += 1;
            continue;
        }
        if c == b'$' || c == b'`' {
            return Vec::new();
        }
        out.push(c);
        i += 1;
    }
    if q != 0 {
        return Vec::new();
    }
    out
}
