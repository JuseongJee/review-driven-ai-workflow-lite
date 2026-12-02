//! 실행 위치의 git commit 호출을 판정합니다. baseline `_commit_scan.awk` 를 함수 단위로 그대로 옮겼습니다.
//!
//! 입력: 명령 문자열 전체(바이트열), 시작 위치 절대 경로, 내보낸 CDPATH 가 비어 있지 않은지(`cdpath_set`).
//! 출력: `Scan { gate, uncertain, candidates }`. `None` 은 판정 불가(awk 의 `exit 2`).
//!   gate=false      -> 커밋이 없거나 발견된 모든 커밋에 유효 bypass 가 붙음 -> 통과
//!   uncertain=true  -> 차단 후보 중 실행 위치를 확정할 수 없는 것이 있음 -> 무조건 판정
//!   candidates      -> 위치가 확정된 차단 후보들. 호출측이 각각 프로젝트 밖인지 검사해
//!                      **전부 밖일 때만** 판정을 생략한다 (하나라도 안이면 판정)
//! 명령 하나에 커밋이 여러 개일 수 있으므로 첫 커밋에서 멈추지 않고 끝까지 집계한다.
//! 첫 커밋만 보면 `git -C <밖> commit; git commit` 의 두 번째 커밋이 통과해버린다.
//!
//! 전략: 데이터 구간을 **길이를 보존한** 플레이스홀더(0x04)로 치환해 판정용 문자열(masked)을 만든다.
//! 길이가 같으므로 값이 필요한 워드(cd 인자, git -C 인자)는 같은 위치의 원본(raw)에서 되찾는다.
//!
//! 구간 분류 (기준: 셸이 그 구간에서 명령 치환을 실제로 수행하는가)
//!   LITERAL   '...'  <<'EOF' 본문  <<<'word'  # 주석      -> 전체 데이터
//!   EXPANDING "..."  <<EOF 본문    <<<word              -> 데이터이나 $( ) 와 ` ` 는 실행 위치

use crate::lex::*;

/// 경로 풀기. awk 가 `cd` 에 넘기던 경로(`joined`: 절대 경로면 그대로, 상대 경로면 `<기준>/<경로>`)를
/// 물리 경로로 바꿉니다. 실재하는 디렉터리가 아니면 `None` 이고, 그때는 awk 처럼 문자열 정규화로 둡니다.
pub trait Resolver {
    fn physical_dir(&self, joined: &[u8]) -> Option<Vec<u8>>;
}

/// 실제 파일 시스템으로 푸는 구현. CDPATH 를 쓰지 않습니다(awk 는 `unset CDPATH` 로 같은 효과를 냈습니다).
pub struct OsResolver;

impl Resolver for OsResolver {
    fn physical_dir(&self, joined: &[u8]) -> Option<Vec<u8>> {
        use std::os::unix::ffi::{OsStrExt, OsStringExt};
        let real = std::fs::canonicalize(std::ffi::OsStr::from_bytes(joined)).ok()?;
        if real.is_dir() {
            Some(real.into_os_string().into_vec())
        } else {
            None
        }
    }
}

pub struct Scan {
    pub gate: bool,
    pub uncertain: bool,
    pub candidates: Vec<Vec<u8>>,
}

/// 차단 후보 커밋 하나. awk 의 `CB`·`CT`·`CX`.
struct Cand {
    bypass: bool,
    /// None = 위치 불확정(awk 의 `"?"`)
    target: Option<Vec<u8>>,
    /// 가능한 위치(alt). 비어 있으면 없음.
    extra: Vec<u8>,
}

/// subshell 경계에서 저장·복원하는 판정 상태. awk 의 `saved*` 배열.
struct Saved {
    cwd: Vec<u8>,
    uncertain: bool,
    repo_unc: bool,
    cdp_set: bool,
    alt: Vec<u8>,
}

/// 판정 상태. awk 의 전역 `cwd`·`uncertain`·`repo_unc`·`cdp_set`·`alt` 와 후보 목록.
struct State<'a> {
    resolver: &'a dyn Resolver,
    cdpath_env: bool,
    cwd: Vec<u8>,
    uncertain: bool,
    repo_unc: bool,
    cdp_set: bool,
    alt: Vec<u8>,
    cands: Vec<Cand>,
    /// `judge` 가 리다이렉션을 걷어 낸 원문 단어를 `words` 에 남길지(`form` 용).
    keep_words: bool,
    words: Vec<Vec<u8>>,
}

/// 서브커맨드 종류(spec D4). `judge` 가 돌려줍니다.
#[derive(Clone, Debug, PartialEq)]
pub enum Kind {
    /// 리다이렉션만 있음·예약어만 있음·주석
    None,
    Cd,
    /// git commit. `words` 는 commit 뒤 원문 단어(리다이렉션 제거).
    Commit { words: Vec<Vec<u8>> },
    /// `env -S` 를 분해하지 못했고 git 일 수 있어 커밋 후보로 남긴 것
    CommitUnsure,
    Git,
    Other,
}

/// 분해 루프가 서브커맨드마다 넘기는 정보. `form` 모드에서만 모읍니다.
pub struct Sub {
    pub kind: Kind,
    /// 치환(`$(`·백틱) 안인지
    pub in_subst: bool,
    /// 리다이렉션을 걷어 낸 원문 단어를 공백 하나로 이은 것
    pub sentence: Vec<u8>,
}

/// 경로를 풀지 않는 resolver(`form` 용).
struct NoPath;
impl Resolver for NoPath {
    fn physical_dir(&self, _joined: &[u8]) -> Option<Vec<u8>> {
        None
    }
}

pub fn scan(command: &[u8], start_dir: &[u8], cdpath_set: bool, resolver: &dyn Resolver) -> Option<Scan> {
    let raw = command;
    let masked = mask(raw)?;

    // ---- 서브커맨드 분해 + 판정 ----
    let mut st = State {
        resolver,
        cdpath_env: cdpath_set,
        cwd: start_dir.to_vec(),
        uncertain: false,
        repo_unc: false,
        cdp_set: false,
        alt: Vec::new(),
        cands: Vec::new(),
        keep_words: false,
        words: Vec::new(),
    };
    decompose(&mut st, &masked, raw, false);

    // 집계: 유효 bypass 가 붙은 커밋은 면제되고, 나머지가 차단 후보다.
    let mut gate = false;
    let mut unc = false;
    let mut candidates: Vec<Vec<u8>> = Vec::new();
    for c in &st.cands {
        if c.bypass {
            continue;
        }
        gate = true;
        match &c.target {
            None => unc = true,
            Some(t) => candidates.push(t.clone()),
        }
        if !c.extra.is_empty() {
            candidates.push(c.extra.clone());
        }
    }
    Some(Scan { gate, uncertain: unc, candidates })
}

/// 따로 선 토큰을 가르는 구분 글자(bash 메타문자). `form` 의 중괄호 경계에 씁니다.
fn is_meta(c: u8) -> bool {
    b" \t\n;&|()<>".contains(&c)
}

/// 서브커맨드 [ss, i) 의 마지막 위치가 명령 위치인지(spec D3 중괄호 경계). 명령 위치에서 읽은
/// 예약어(`then`·`do` 등) 뒤는 다시 명령 위치이고, 그 밖의 단어를 읽으면 끝납니다.
fn command_position(masked: &[u8], ss: usize, i: usize) -> bool {
    const RES: [&[u8]; 8] = [b"then", b"do", b"else", b"elif", b"if", b"while", b"until", b"!"];
    if i <= ss {
        return true;
    }
    for w in masked[ss - 1..i - 1].split(|&c| c == b' ' || c == b'\t').filter(|w| !w.is_empty()) {
        if !RES.contains(&w) {
            return false;
        }
    }
    true
}

/// 서브커맨드 분해 루프. `scan` 과 `form` 이 함께 씁니다. `form` 이 거짓이면 baseline 그대로이고 아무것도 모으지
/// 않습니다. `form` 이면 (1) 여는 괄호마다 종류(원문 같은 자리가 `$` 또는 백틱이면 치환)를 쌓아 `in_subst` 를 정하고
/// (2) 중괄호는 따로 선 토큰이면서 명령 위치일 때만 경계로 봅니다(spec D3).
fn decompose(st: &mut State, masked: &[u8], raw: &[u8], form: bool) -> Vec<Sub> {
    let n = raw.len();
    let mut subs: Vec<Sub> = Vec::new();
    let mut kinds: Vec<bool> = Vec::new();
    let mut nsub = 0usize;
    st.keep_words = form;
    let mut saved: Vec<Saved> = Vec::new();
    let mut ss = 1usize;
    let mut i = 1usize;
    while i <= n + 1 {
        let c = if i <= n { at(masked, i) } else { b';' };
        if !b";&|(){}\n".contains(&c) {
            i += 1;
            continue;
        }
        if form && (c == b'{' || c == b'}') {
            let alone = (i == 1 || is_meta(at(masked, i - 1))) && (i == n || is_meta(at(masked, i + 1)));
            if !(alone && command_position(masked, ss, i)) {
                i += 1;
                continue;
            }
        }
        // `>&`·`<&`(fd 복제)와 `&>`·`&>>`(두 출력 리다이렉션)의 & 는 경계가 아니다. 경계로 읽으면
        // `cd x 2>&1 && git commit` 의 cd 연결 연산자를 & 로 보아 위치를 잃는다. `|&` 는 파이프라 경계다.
        if c == b'&' && (matches!(at(masked, i - 1), b'<' | b'>') || at(masked, i + 1) == b'>') {
            i += 1;
            continue;
        }
        // `>|`(noclobber 무시 리다이렉션)의 | 도 파이프가 아니다.
        if c == b'|' && at(masked, i - 1) == b'>' {
            i += 1;
            continue;
        }

        // 경계 종류 판별 (cd 신뢰 규칙: && 만 신뢰)
        let mut op = vec![c];
        if (c == b'&' || c == b'|') && at(masked, i + 1) == c {
            op.push(c);
        }

        if i > ss {
            let kind = st.judge(masked, raw, ss, i - 1, &op);
            if form {
                subs.push(Sub { kind, in_subst: nsub > 0, sentence: st.words.join(&b' ') });
            }
        }

        if form {
            if c == b'(' {
                let sub = is_subst_paren(masked, raw, i);
                kinds.push(sub);
                if sub {
                    nsub += 1;
                }
            } else if c == b')' {
                if kinds.pop() == Some(true) {
                    nsub -= 1;
                }
            }
        }

        // subshell 은 cwd 뿐 아니라 환경 대입도 격리한다 — `( export GIT_DIR=… )` 는 바깥
        // 커밋의 실행 repo 를 바꾸지 못하므로 repo_unc 도 함께 저장·복원한다.
        if c == b'(' {
            saved.push(Saved {
                cwd: st.cwd.clone(),
                uncertain: st.uncertain,
                repo_unc: st.repo_unc,
                cdp_set: st.cdp_set,
                alt: st.alt.clone(),
            });
        } else if c == b')' {
            if let Some(s) = saved.pop() {
                st.cwd = s.cwd;
                st.uncertain = s.uncertain;
                st.repo_unc = s.repo_unc;
                st.cdp_set = s.cdp_set;
                st.alt = s.alt;
            }
        }

        ss = i + op.len();
        i = ss;
    }
    subs
}

/// 마스킹 결과의 `(`(1 기준 위치 `i`)가 치환을 여는지: 원문 같은 자리가 `$`·백틱(`$(`·백틱 치환)이거나, 원문이 `(` 이고
/// 바로 앞 마스킹 글자가 인용 밖의 `<`·`>`(프로세스 치환 `<(…)`·`>(…)`)입니다. `form` 의 두 곳(`decompose`·
/// `fold_substitutions`)이 같은 판정을 씁니다.
fn is_subst_paren(masked: &[u8], raw: &[u8], i: usize) -> bool {
    match at(raw, i) {
        b'$' | b'`' => true,
        b'(' => matches!(at(masked, i - 1), b'<' | b'>'),
        _ => false,
    }
}

/// 마스킹 결과의 가장 바깥 치환 구간(여는 괄호부터 짝 닫는 괄호까지)을 자리표시로 덮습니다. 길이가 같습니다.
fn fold_substitutions(masked: &[u8], raw: &[u8]) -> Vec<u8> {
    let mut out = masked.to_vec();
    let mut stack: Vec<bool> = Vec::new();
    let mut nsub = 0usize;
    let mut start = 0usize;
    for (idx, &c) in masked.iter().enumerate() {
        if c == b'(' {
            let sub = is_subst_paren(masked, raw, idx + 1);
            if sub && nsub == 0 {
                start = idx;
            }
            stack.push(sub);
            if sub {
                nsub += 1;
            }
        } else if c == b')' {
            if let Some(sub) = stack.pop() {
                if sub {
                    nsub -= 1;
                    if nsub == 0 {
                        out[start..=idx].fill(PH);
                    }
                }
            }
        }
    }
    out
}

/// `form` 의 분석: 마스킹(`form` 모드) 뒤 (A) 치환 안까지 나눈 결과와 (B) 치환 구간을 접어 나눈 결과를 돌려줍니다.
/// 마스킹 실패(판정 불가)면 `None`.
pub fn analyze_form(command: &[u8]) -> Option<(Vec<Sub>, Vec<Sub>)> {
    let masked = mask_with(command, true)?;
    let new_state = || State {
        resolver: &NoPath,
        cdpath_env: false,
        cwd: b"/".to_vec(),
        uncertain: false,
        repo_unc: false,
        cdp_set: false,
        alt: Vec::new(),
        cands: Vec::new(),
        keep_words: true,
        words: Vec::new(),
    };
    let a = decompose(&mut new_state(), &masked, command, true);
    let folded = fold_substitutions(&masked, command);
    let b = decompose(&mut new_state(), &folded, command, true);
    Some((a, b))
}

/// 마스킹 단계. 판정 불가면 `None`.
/// 상태: N 실행 위치 / S 홑따옴표 / D 겹따옴표 / H EXPANDING heredoc 본문 / L LITERAL heredoc 본문.
fn mask(raw: &[u8]) -> Option<Vec<u8>> {
    mask_with(raw, false)
}

/// `form` 이 참이면 spec D3 1 의 세 가지가 다릅니다. (1) 치환 안 heredoc 을 허용, (2) 겹따옴표 안 개행을 자리표시로,
/// (3) 치환 틀: 어느 상태에서 연 `$(`·백틱이든 돌아갈 상태와 묶음 깊이를 한 틀로 쌓고 닫을 때 꺼냄.
/// 거짓이면 baseline 그대로입니다.
pub fn mask_with(raw: &[u8], form: bool) -> Option<Vec<u8>> {
    let n = raw.len();
    // from 이후 첫 개행 위치(1 기준), 없으면 0.
    let next_nl = |from: usize| -> usize {
        match raw[from - 1..].iter().position(|&b| b == b'\n') {
            Some(p) => from + p,
            None => 0,
        }
    };
    let mut masked: Vec<u8> = Vec::with_capacity(n);
    let mut st = b'N';
    let mut stack: Vec<u8> = Vec::new();
    let (mut cs, mut bt) = (0usize, 0usize);
    // form 모드의 치환 틀: 닫을 때 돌아갈 상태, 묶음 깊이, 백틱 여부.
    let mut frames: Vec<(u8, usize, bool)> = Vec::new();
    let mut pend: Vec<u8> = Vec::new();
    let (mut pend_on, mut pend_lit, mut pend_dash) = (false, false, false);
    let mut hd_d: Vec<u8> = Vec::new();
    let mut hd_dash = false;
    let mut bol = true; // 줄 시작 여부

    let mut i = 1usize;
    while i <= n {
        'body: {
            let c = at(raw, i);

            // ---- heredoc 본문: 줄 시작에서 델리미터 판정 ----
            if (st == b'H' || st == b'L') && bol {
                let mut j = next_nl(i);
                if j > 0 {
                    j = j - i + 1;
                }
                let (seg, nl): (&[u8], bool) = if j == 0 { (&raw[i - 1..], false) } else { (&raw[i - 1..i - 1 + j - 1], true) };
                // bash 의미: <<EOF 는 줄 전문 정확 일치, <<-EOF 는 **선행 탭만** 제거 후 일치.
                // 앞뒤 공백을 모두 걷어내면 quoted heredoc 안의 " EOF" 를 종료로 오인해
                // 이후 데이터의 커밋 문자열이 실행 위치로 보인다 (오탐 재발).
                let w: &[u8] = if hd_dash {
                    let t = seg.iter().take_while(|&&b| b == b'\t').count();
                    &seg[t..]
                } else {
                    seg
                };
                if w == hd_d.as_slice() {
                    // 델리미터 줄 -> heredoc 종료
                    masked.extend(fill(seg.len()));
                    if nl {
                        masked.push(b'\n');
                        i = i + j - 1;
                    } else {
                        i = n;
                    }
                    st = b'N';
                    bol = true;
                    break 'body;
                }
                if st == b'L' {
                    // LITERAL 본문 -> 줄 전체 데이터
                    masked.extend(fill(seg.len()));
                    if nl {
                        masked.push(b'\n');
                        i = i + j - 1;
                    } else {
                        i = n;
                    }
                    bol = true;
                    break 'body;
                }
                // EXPANDING 본문이라도 그 줄에 명령 치환이 없으면 줄 전체가 데이터다 -> 청크 처리.
                // (문자마다 처리하면 20KB 입력에서 100ms 를 넘는다)
                if !contains(seg, b"$(") && !seg.contains(&b'`') {
                    masked.extend(fill(seg.len()));
                    if nl {
                        masked.push(b'\n');
                        i = i + j - 1;
                    } else {
                        i = n;
                    }
                    bol = true;
                    break 'body;
                }
                bol = false; // 치환이 있는 줄만 문자 단위로 계속
            }

            if st == b'S' {
                // '...' — 전부 데이터
                if c == b'\'' {
                    st = stack.pop().unwrap_or(b'N');
                }
                masked.push(PH);
                bol = false;
                break 'body;
            }

            if c == b'\\' {
                // 이스케이프 — 두 글자 중성화
                masked.push(PH);
                if i < n {
                    masked.push(PH);
                    i += 1;
                }
                bol = false;
                break 'body;
            }

            if st == b'D' || st == b'H' {
                // EXPANDING — 데이터이나 $( 와 ` 는 실행 위치
                if st == b'D' && c == b'"' {
                    st = stack.pop().unwrap_or(b'N');
                    masked.push(PH);
                    bol = false;
                    break 'body;
                }
                if c == b'$' && at(raw, i + 1) == b'(' {
                    if form {
                        frames.push((st, 0, false));
                    } else {
                        stack.push(st);
                        cs += 1;
                    }
                    st = b'N';
                    masked.extend_from_slice(b"(;");
                    i += 1;
                    bol = false;
                    break 'body;
                }
                if c == b'`' {
                    if form {
                        frames.push((st, 0, true));
                    } else {
                        stack.push(st);
                        bt += 1;
                    }
                    st = b'N';
                    masked.push(b'(');
                    bol = false;
                    break 'body;
                }
                if c == b'\n' && form && st == b'D' {
                    // form: 겹따옴표 안 개행은 데이터다. 개행으로 두면 분해 루프가 서브커맨드를 끊는다.
                    masked.push(PH);
                    bol = false;
                    break 'body;
                }
                if c == b'\n' {
                    // pend 는 남겨 둔다 -> 미해소 시 판정 불가 폴백
                    masked.push(b'\n');
                    bol = true;
                    break 'body;
                }
                masked.push(PH);
                bol = false;
                break 'body;
            }

            // ---- st == N : 실행 위치 ----
            // N 상태의 여는 백틱과 `$(` 는 스택에 넣지 않고, D·H 상태의 것은 넣는다(awk 와 같은 비대칭).
            if c == b'\'' {
                stack.push(b'N');
                st = b'S';
                masked.push(PH);
                bol = false;
                break 'body;
            }
            if c == b'"' {
                stack.push(b'N');
                st = b'D';
                masked.push(PH);
                bol = false;
                break 'body;
            }
            if form {
                if c == b'`' {
                    if frames.last().map_or(false, |f| f.2) {
                        let f = frames.pop().unwrap();
                        st = f.0;
                        masked.push(b')');
                    } else {
                        frames.push((b'N', 0, true));
                        masked.push(b'(');
                    }
                    bol = false;
                    break 'body;
                }
                if c == b'$' && at(raw, i + 1) == b'(' {
                    frames.push((b'N', 0, false));
                    masked.extend_from_slice(b"(;");
                    i += 1;
                    bol = false;
                    break 'body;
                }
                if c == b'(' || c == b')' {
                    if let Some(f) = frames.last_mut() {
                        if !f.2 {
                            if c == b'(' {
                                f.1 += 1;
                                masked.push(b'(');
                                bol = false;
                                break 'body;
                            }
                            if f.1 > 0 {
                                f.1 -= 1;
                                masked.push(b')');
                            } else {
                                st = f.0;
                                frames.pop();
                                masked.push(b')');
                            }
                            bol = false;
                            break 'body;
                        }
                    }
                }
            }
            if c == b'`' {
                if bt > 0 {
                    bt -= 1;
                    if let Some(s) = stack.pop() {
                        st = s;
                    }
                    masked.push(b')');
                } else {
                    bt += 1;
                    masked.push(b'(');
                }
                bol = false;
                break 'body;
            }
            if c == b'$' && at(raw, i + 1) == b'(' {
                cs += 1;
                masked.extend_from_slice(b"(;");
                i += 1;
                bol = false;
                break 'body;
            }
            if c == b')' && cs > 0 {
                cs -= 1;
                if let Some(s) = stack.pop() {
                    st = s;
                }
                masked.push(b')');
                bol = false;
                break 'body;
            }

            if c == b'#' && bol_word(&masked) {
                // 워드 시작 위치의 # 만 주석
                let mut j = next_nl(i);
                if j > 0 {
                    j = j - i + 1;
                }
                if j == 0 {
                    masked.extend(fill(n - i + 1));
                    i = n;
                } else {
                    masked.extend(fill(j - 1));
                    masked.push(b'\n');
                    i = i + j - 1;
                    bol = true;
                }
                break 'body;
            }

            if c == b'<' && at(raw, i + 1) == b'<' {
                if cs > 0 && !form {
                    return None; // 명령 치환 안의 heredoc — 규칙 밖
                }
                if at(raw, i + 2) == b'<' {
                    // <<< here-string
                    // 연산자 3글자는 그대로 두고(judge 의 리다이렉션 정규화가 걷어 낸다) 피연산자는 일반 인용 규칙에 맡긴다.
                    //   <<<'…'  -> 홑따옴표 규칙이 LITERAL 로 처리
                    //   <<<"…"  -> 겹따옴표 규칙이 EXPANDING 으로 처리
                    //   <<<word -> unquoted 이므로 내부 $( ) 가 실행 위치로 처리
                    // 피연산자는 항상 명령 뒤에 오므로 서브커맨드의 첫 워드가 되지 않는다.
                    masked.extend_from_slice(b"<<<");
                    i += 2;
                    bol = false;
                    break 'body;
                }
                // heredoc 델리미터 파싱 — 연산자 2글자는 그대로 둔다. 델리미터는 자리표시로 바뀌어
                // `<<…` 한 워드가 되고, judge 의 리다이렉션 정규화가 그 워드를 걷어 낸다.
                let mut j = i + 2;
                masked.extend_from_slice(b"<<");
                let mut dash = false;
                if at(raw, j) == b'-' {
                    masked.push(PH);
                    j += 1;
                    dash = true;
                }
                while j <= n && matches!(at(raw, j), b' ' | b'\t') {
                    masked.push(PH);
                    j += 1;
                }
                // 복수 heredoc(`cat <<EOF <<'Q'`)은 pending 을 단일 변수로 보관하면 뒤 것이 앞 것을
                // 덮어써, 실제로 확장되는 첫 body 를 LITERAL 로 오판한다. queue 대신 폴백으로 보낸다.
                if pend_on {
                    return None;
                }
                // 델리미터 워드 추출 — **인용 안에서는 공백·연산자도 델리미터의 일부**다(`<<'A B'`).
                // 인용 상태를 추적하며 워드 끝을 찾고, 값 복원은 hd_unquote 가 문맥별로 처리한다.
                let ds = j;
                let mut dq: u8 = 0;
                while j <= n {
                    let c2 = at(raw, j);
                    if dq == b'\'' {
                        if c2 == b'\'' {
                            dq = 0;
                        }
                    } else if dq == b'"' {
                        if c2 == b'\\' {
                            masked.push(PH);
                            j += 1;
                            if j <= n {
                                masked.push(PH);
                                j += 1;
                            }
                            continue;
                        }
                        if c2 == b'"' {
                            dq = 0;
                        }
                    } else {
                        if b" \t\n;&|<>()".contains(&c2) {
                            break;
                        }
                        if c2 == b'\'' || c2 == b'"' {
                            dq = c2;
                        } else if c2 == b'\\' {
                            masked.push(PH);
                            j += 1;
                            if j <= n {
                                masked.push(PH);
                                j += 1;
                            }
                            continue;
                        }
                    }
                    masked.push(PH);
                    j += 1;
                }
                if dq != 0 {
                    return None; // 닫히지 않은 델리미터
                }
                let (hd_tmp, lit) = hd_unquote(&raw[ds - 1..j - 1]);
                // 빈 델리미터(`<<''`)는 "pending 없음"과 구분해야 한다. 같은 빈 문자열로 표현하면
                // heredoc 이 시작되지 않은 것으로 보여 **body 가 실행 구간으로 판정된다**(awk 시절 실측 오탐).
                i = j - 1;
                pend = hd_tmp;
                pend_on = true;
                pend_lit = lit;
                pend_dash = dash;
                bol = false;
                break 'body;
            }

            if c == b'\n' {
                masked.push(b'\n');
                bol = true;
                if pend_on {
                    hd_d = std::mem::take(&mut pend);
                    hd_dash = pend_dash;
                    pend_on = false;
                    st = if pend_lit { b'L' } else { b'H' };
                }
                break 'body;
            }

            masked.push(c);
            bol = if c == b' ' || c == b'\t' { bol } else { false };
        }
        i += 1;
    }

    // 닫히지 않은 인용·치환, 길이 불변식 위반 -> 판정 불가.
    // **heredoc 이 종료 델리미터 없이 EOF 로 끝나는 것은 bash 에서 정상**이다(실측: exit 0,
    // body 는 그대로 데이터). 이를 판정 불가로 보내면 폴백의 legacy 글롭이 body 의 커밋 문자열을
    // 오탐해 오탐 해소가 깨진다. 따라서 st/pend_on 은 판정 불가 조건에서 제외한다 —
    // 그 시점까지의 body 는 이미 데이터로 마스킹돼 있다.
    if !stack.is_empty() || cs > 0 || bt > 0 || !frames.is_empty() || masked.len() != n {
        return None;
    }
    Some(masked)
}

fn contains(hay: &[u8], needle: &[u8]) -> bool {
    hay.windows(needle.len()).any(|w| w == needle)
}

/// 직전 마스킹 문자가 워드 경계인지 (주석 판정용)
fn bol_word(masked: &[u8]) -> bool {
    match masked.last() {
        None => true,
        Some(&p) => p == b' ' || p == b'\t' || p == b'\n' || p == b';',
    }
}

/// `^([0-9]*|&)(>>?\|?|<<?|<>|>&|<&)` 의 앞부분 일치 — 숫자열 또는 `&` 뒤에 `<`·`>` 가 온다.
fn redirect_prefix(w: &[u8]) -> bool {
    let d = w.iter().take_while(|b| b.is_ascii_digit()).count();
    if matches!(w.get(d), Some(b'<') | Some(b'>')) {
        return true;
    }
    w.first() == Some(&b'&') && matches!(w.get(1), Some(b'<') | Some(b'>'))
}

/// 같은 정규식에 `$` 를 붙인 전체 일치 — 연산자만 있는 워드.
fn redirect_only(w: &[u8]) -> bool {
    const OPS: [&[u8]; 9] = [b">", b">>", b">|", b">>|", b"<", b"<<", b"<>", b">&", b"<&"];
    let d = w.iter().take_while(|b| b.is_ascii_digit()).count();
    if OPS.contains(&&w[d..]) {
        return true;
    }
    w.first() == Some(&b'&') && OPS.contains(&&w[1..])
}

/// `(<<<|>>?\|?|<<?|<>|>&|<&)$` — 연산자로 끝나는 워드. 마지막 글자가 `<`·`>` 이거나 끝 두 글자가 `>|`·`>&`·`<&`.
fn ends_with_redirect(w: &[u8]) -> bool {
    let l = w.len();
    if l == 0 {
        return false;
    }
    if matches!(w[l - 1], b'<' | b'>') {
        return true;
    }
    l >= 2 && matches!(&w[l - 2..], b">|" | b">&" | b"<&")
}

fn is_assign(w: &[u8]) -> bool {
    // /^[A-Za-z_][A-Za-z0-9_]*=/
    match w.first() {
        Some(b) if b.is_ascii_alphabetic() || *b == b'_' => {}
        _ => return false,
    }
    let rest = &w[1..];
    let k = rest.iter().take_while(|b| b.is_ascii_alphanumeric() || **b == b'_').count();
    rest.get(k) == Some(&b'=')
}

/// `^(GIT_DIR|GIT_WORK_TREE|GIT_COMMON_DIR|GIT_OBJECT_DIRECTORY)` 뒤에 `=`(eq_only) 또는 `=`·끝이 온다.
fn is_repo_var(w: &[u8], eq_or_end: bool) -> bool {
    for name in [&b"GIT_DIR"[..], b"GIT_WORK_TREE", b"GIT_COMMON_DIR", b"GIT_OBJECT_DIRECTORY"] {
        if let Some(rest) = w.strip_prefix(name) {
            if rest.first() == Some(&b'=') || (eq_or_end && rest.is_empty()) {
                return true;
            }
        }
    }
    false
}

fn is_cdpath_var(w: &[u8], eq_or_end: bool) -> bool {
    match w.strip_prefix(b"CDPATH") {
        Some(rest) => rest.first() == Some(&b'=') || (eq_or_end && rest.is_empty()),
        None => false,
    }
}

fn is_bypass(w: &[u8]) -> bool {
    // /^RD_LIFECYCLE_BYPASS_REASON=(bootstrap|lifecycle|small-task|legacy)$/
    match w.strip_prefix(b"RD_LIFECYCLE_BYPASS_REASON=") {
        Some(v) => [&b"bootstrap"[..], b"lifecycle", b"small-task", b"legacy"].contains(&v),
        None => false,
    }
}

impl<'a> State<'a> {
    /// git -C·env -C 는 chdir 로 위치를 옮기므로 심링크 뒤의 `..` 를 물리 경로에서 푼다. 문자열로 지우면
    /// git 이 실제로 커밋하는 체크아웃과 다른 곳을 고른다. `cd -P` 도 같다. 옵션 없는 cd 와 `cd -L`(셸의 논리
    /// 모드)은 `..` 를 문자열로 지우므로 normpath 를 그대로 쓴다. `..` 가 없으면 두 규칙의 결과가 같아 풀지 않는다.
    /// 디렉터리가 없어 풀 수 없으면 문자열 정규화로 둔다.
    /// phys 를 주면 `..` 가 없어도 물리 경로로 푼다. `cd -P` 는 셸의 위치(PWD)를 물리 경로로 바꾸므로,
    /// 뒤따르는 논리 `cd ..` 는 심링크 표기가 아니라 그 물리 경로의 부모로 간다.
    /// 풀이는 CDPATH 를 쓰지 않는다 — awk 는 내보낸 CDPATH 를 지워 상대 경로를 CDPATH 쪽으로 풀지 않게 했다
    /// (git 은 CDPATH 를 쓰지 않는다). 결과에 개행이 있어도 그대로 쓴다(D9 3).
    fn chdir_path(&self, base: &[u8], p: &[u8], phys: bool) -> Vec<u8> {
        let abs = p.first() == Some(&b'/');
        let mut joined = Vec::new();
        if !abs {
            joined.extend_from_slice(base);
            joined.push(b'/');
        }
        joined.extend_from_slice(p);
        let lex = normpath(&joined);
        if !phys && !has_dotdot(p) {
            return lex;
        }
        match self.resolver.physical_dir(&joined) {
            Some(r) if r.first() == Some(&b'/') => r,
            _ => lex,
        }
    }

    /// 서브커맨드 [a,b](1 기준, 닫힌 구간) 판정. op = 이 서브커맨드 뒤에 오는 제어 연산자.
    /// 반환은 서브커맨드의 종류입니다(spec D4). `scan` 은 버리고 `form` 이 씁니다.
    fn judge(&mut self, masked: &[u8], raw: &[u8], a: usize, b: usize, op: &[u8]) -> Kind {
        self.words.clear();
        // 1 기준 워드 목록. 인덱스 0 은 자리 채움.
        let mut mw: Vec<Vec<u8>> = vec![Vec::new()];
        let mut rw: Vec<Vec<u8>> = vec![Vec::new()];
        let mut i = a;
        while i <= b {
            let c = at(masked, i);
            if c == b' ' || c == b'\t' {
                i += 1;
                continue;
            }
            let ws = i;
            while i <= b {
                let c = at(masked, i);
                if c == b' ' || c == b'\t' {
                    break;
                }
                i += 1;
            }
            let we = i - 1;
            mw.push(masked[ws - 1..we].to_vec());
            rw.push(raw[ws - 1..we].to_vec());
        }
        let nw0 = mw.len() - 1;

        // 리다이렉션은 명령의 인자가 아니고 명령의 어느 자리에도 올 수 있다(`cd>/dev/null -P x`·
        // `git -C >/dev/null . commit`·`git commit&>/dev/null`). 명령별 판정 전에 여기서 한 번 걷어 낸다.
        // 워드 중간에 붙은 리다이렉션은 그 앞까지가 워드다(`&>` 면 & 앞까지). 맨 앞 숫자(`2>`)는 fd 번호다.
        // 연산자만 남은 리다이렉션(`>`·`dir>`·`2>`)은 다음 워드가 그 대상이다. 인용 안의 < > 는 마스킹돼 남는다.
        let mut m2: Vec<Vec<u8>> = vec![Vec::new()];
        let mut r2: Vec<Vec<u8>> = vec![Vec::new()];
        let mut i = 1;
        while i <= nw0 {
            let ri = mw[i].iter().position(|&x| x == b'<' || x == b'>');
            let Some(ri0) = ri else {
                m2.push(mw[i].clone());
                r2.push(rw[i].clone());
                i += 1;
                continue;
            };
            let ri = ri0 + 1;
            let mut rs = if ri > 1 && at(&mw[i], ri - 1) == b'&' { ri - 1 } else { ri };
            let mut pre = mw[i][..rs - 1].to_vec();
            if !pre.is_empty() && pre.iter().all(|x| x.is_ascii_digit()) {
                pre.clear();
                rs = 1;
            }
            // 꼬리는 워드를 덮기 전에 읽는다.
            let mut tail = mw[i][rs - 1..].to_vec();
            if !pre.is_empty() {
                r2.push(rw[i][..rs - 1].to_vec());
                m2.push(pre);
            }
            // 꼬리에 리다이렉션이 여럿이면(`>/dev/null<`) 마지막 연산자가 다음 워드를 대상으로 쓴다.
            // 대상 워드도 연산자로 끝나면(`> /dev/null< x`) 그다음 워드가 다시 대상이다.
            while i < nw0 && ends_with_redirect(&tail) {
                i += 1;
                tail = mw[i].clone();
            }
            i += 1;
        }
        let mut mw = m2;
        let mut rw = r2;
        let mut nw = mw.len() - 1;
        if self.keep_words {
            self.words = rw[1..].to_vec();
        }
        if nw == 0 {
            return Kind::None; // 리다이렉션만 있는 서브커맨드
        }
        // 첫 단어가 `#` 로 시작하면 주석이다(마스킹이 주석을 한 단어로 가린다). `form` 의 종류 표에만 있는 조건이라
        // `scan` 에는 적용하지 않는다(baseline 은 `#a/cd` 의 마지막 `/` 뒤를 명령 이름으로 읽는다).
        if self.keep_words && rw[1].first() == Some(&b'#') {
            return Kind::None;
        }
        // 예약어·리다이렉션만 소비했는지(`if`·`then`·`!`). 대입·wrapper 를 읽으면 거짓이 된다.
        let mut only_reserved = true;

        // 워드 값 복원(unquote)은 **필요한 워드에만** 수행한다. 전 워드를 미리 복원하면
        // 20KB 입력에서 호출이 폭증한다 (대부분의 서브커맨드는 git 이 아니므로 첫 워드로 끝난다).

        // 명령명 앞에 올 수 있는 것들을 순서 무관하게 걷어낸다. 모두 **정적 lexical** 이므로
        // 미탐 범위(런타임 결정·간접 호출)가 아니다 — `command git commit`·`exec git commit`·
        // `env -i git commit`·`if git commit; then`·`>/tmp/log git commit` 은 전부 실제 커밋이다.
        // judge 의 지역 상태(edir·eunc·genv·lb·ext_wrap·split_unsure)는 호출마다 새로 둔다.
        let mut k = 1usize;
        let mut lb = false;
        let mut genv = false;
        let mut edir: Vec<u8> = Vec::new();
        let mut eunc = false;
        let mut ext_wrap = false;
        let mut split_unsure = false;
        let mut cmd0: Vec<u8> = Vec::new();
        while k <= nw {
            // (a) 선행 redirection — 명령명이 아니다. 연산자만 있는 워드면 대상 워드도 함께 건너뛴다.
            if redirect_prefix(&mw[k]) {
                if redirect_only(&mw[k]) {
                    k += 1;
                }
                k += 1;
                continue;
            }
            // (b) env 와 그 옵션. 뒤따르는 VAR=val 은 (c) 가 처리한다.
            //     식별·옵션 판정 모두 **quote removal 기준**이다 (셸은 옵션의 따옴표도 제거한다).
            //     short option cluster·미지원 옵션 판정은 parse_cluster 가 담당한다.
            let ew = basename(&unquote(&rw[k]));
            if ew == b"env" {
                only_reserved = false;
                ext_wrap = true; // env 뒤의 명령은 PATH 에서 찾은 외부 utility 다 (예약어가 아니다)
                k += 1;
                while k <= nw {
                    let ov = unquote(&rw[k]);
                    if ov.is_empty() || ov[0] != b'-' || ov == b"-" {
                        break;
                    }
                    if ov == b"--" {
                        k += 1;
                        break;
                    }
                    // 이번 옵션이 만든 값. None = 미설정, Some("") = 값 확정 불가.
                    let mut ep: Option<Vec<u8>> = None;
                    let mut sv: Option<Vec<u8>> = None;
                    if ov.starts_with(b"--") {
                        // long option 은 이름이 정확해야 한다. 미지원이면 env 가 오류로 끝나 utility 를
                        // 실행하지 않으므로 커밋으로 세지 않는다.
                        if ov.starts_with(b"--chdir=") {
                            let eq = ov.iter().position(|&x| x == b'=').unwrap();
                            ep = Some(literal_path_val(&ov[eq + 1..]));
                            k += 1;
                        } else if ov == b"--chdir" {
                            ep = Some(if k + 1 <= nw { literal_path(&rw[k + 1]) } else { Vec::new() });
                            k += 2;
                        } else if ov.starts_with(b"--split-string=") {
                            let eq = ov.iter().position(|&x| x == b'=').unwrap();
                            sv = Some(ov[eq + 1..].to_vec());
                            k += 1;
                        } else if ov == b"--split-string" {
                            sv = Some(if k + 1 <= nw { unquote(&rw[k + 1]) } else { Vec::new() });
                            k += 2;
                        } else if ov == b"--unset" {
                            k += 2;
                        } else if ov.starts_with(b"--unset=") || ov == b"--ignore-environment" || ov == b"--null" {
                            k += 1;
                        } else {
                            return Kind::Other;
                        }
                    } else {
                        let cl = parse_cluster(&ov, b"env");
                        if cl.rc != 0 {
                            return Kind::Other; // 조회이거나 미지원 옵션 -> 실행되지 않는다
                        }
                        if cl.opt_arg == b'C' {
                            ep = Some(if cl.opt_eat {
                                if k + 1 <= nw { literal_path(&rw[k + 1]) } else { Vec::new() }
                            } else {
                                literal_path_val(&cl.opt_val)
                            });
                            k += if cl.opt_eat { 2 } else { 1 };
                        } else if cl.opt_arg == b'S' {
                            sv = Some(if cl.opt_eat {
                                if k + 1 <= nw { unquote(&rw[k + 1]) } else { Vec::new() }
                            } else {
                                cl.opt_val.clone()
                            });
                            k += if cl.opt_eat { 2 } else { 1 };
                        } else {
                            k += if cl.opt_arg != 0 && cl.opt_eat { 2 } else { 1 };
                        }
                    }
                    // -C / --chdir 로 정해진 위치를 누적한다 (cd 와 같은 규칙).
                    if let Some(ep) = ep {
                        if ep.is_empty() {
                            eunc = true;
                        } else {
                            let base = if !edir.is_empty() { edir.clone() } else { self.cwd.clone() };
                            edir = self.chdir_path(&base, &ep, false);
                        }
                        continue;
                    }
                    // -S / --split-string 문자열을 분해해 **워드 목록에 삽입**한다. macOS env 는 split
                    // 결과 뒤에 원래 argv 를 이어 붙이므로, 삽입하면 일반 판정 흐름이 그대로 적용된다
                    // (별도 합성 규칙이 필요 없다). `\_` 는 인자 구분 공백이다
                    // (실측: `env -S 'git\_--version'` 이 실제 실행됨).
                    // 그 밖의 escape·`${…}`·인용이 남으면 정확히 분해할 수 없으므로 **보수 판정**한다
                    // — 아래에서 커밋 후보로 남긴다. 판정 불가 폴백은 legacy 글롭이 이 spelling 을 놓쳐
                    // 해소가 되지 않는다.
                    if let Some(sv) = sv {
                        if sv.is_empty() {
                            eunc = true;
                            continue;
                        }
                        let es = env_s_lex(&sv);
                        if es.bad {
                            return Kind::Other; // 잘못된 escape -> 실행되지 않는다
                        }
                        if es.unsure {
                            // 확장이 섞였어도 **그 앞에서 명령명이 확정되면 그것으로 판정**한다 —
                            // `env -S 'printf "${HOME} git commit"'` 은 printf 가 문자열을 출력할 뿐이다.
                            // 전체를 보수 판정하면 실행되지 않는 커밋으로 사용자를 막는다.
                            if !es.words.is_empty() && basename(&es.words[0]) != b"git" {
                                return Kind::Other;
                            }
                            split_unsure = true;
                            continue;
                        }
                        if es.words.is_empty() {
                            eunc = true;
                            continue;
                        }
                        let esn = es.words.len();
                        mw.splice(k..k, es.words.iter().cloned());
                        rw.splice(k..k, es.words.iter().cloned());
                        nw += esn;
                        continue;
                    }
                }
                continue;
            }

            // (c) 환경 대입 — 인식은 **마스킹 기준**을 유지한다. 셸은 'VAR=val' cmd 를 대입이 아니라
            //     명령명으로 취급하므로, 인용이 섞인 워드를 대입으로 인식하면 안 된다.
            if is_assign(&mw[k]) {
                only_reserved = false;
                if is_bypass(&rw[k]) {
                    lb = true;
                }
                // repo 대상을 바꾸는 환경 대입은 추적하지 않고 **불확실로 떨어뜨린다**(fail-closed).
                // cd/-C 로 계산한 위치가 실제 커밋 repo 와 달라져 외부 생략이 우회되기 때문이다.
                if is_repo_var(&mw[k], false) {
                    genv = true;
                }
                // CDPATH 대입은 cd 의 상대 경로 검색을 바꾼다. 셸 변수만으로도 cd 가 쓰므로
                // 명령 앞 대입과 단독 대입을 가리지 않고 이후의 cd 를 불확실로 둔다(fail-closed).
                if mw[k].starts_with(b"CDPATH=") {
                    self.cdp_set = true;
                }
                k += 1;
                continue;
            }
            // (d) 셸 예약어와 실행 prefix. 값이 필요하므로 여기서 복원한다.
            let uwk = unquote(&rw[k]);
            if uwk.is_empty() {
                return Kind::Other; // 명령명이 런타임 결정 -> 현행과 동일하게 미탐
            }
            cmd0 = basename(&uwk);
            if [&b"if"[..], b"then", b"else", b"elif", b"do", b"while", b"until", b"!"].contains(&cmd0.as_slice()) {
                k += 1;
                continue;
            }
            // `builtin` 은 여기 넣지 않는다 — 셸 내장만 실행하므로 `builtin git commit` 은
            // 실행 자체가 실패한다. prefix 로 취급하면 실행되지 않는 명령을 차단하는 오탐이 된다.
            // 실행 prefix — 옵션 소비·조회·미지원 판정은 parse_cluster 가 wrapper 별로 처리한다.
            // **옵션 표만으로는 부족하고 실행 주체를 구분해야 한다**(실측):
            //   * `nohup` 은 옵션이 없다. `nohup -x git commit` 의 `-x` 는 **utility 이름**이므로
            //     nohup 이 그것을 실행하려다 실패하고 git 은 실행되지 않는다 -> 커밋 아님.
            //   * 슬래시 없는 `time` 은 **셸 예약어**로 `-p` 만 받는다. `time -a git commit` 은 `-a` 를
            //     utility 로 찾다 실패한다(`bash: -a: command not found`) -> 커밋 아님.
            //     `/usr/bin/time` 처럼 경로가 있거나 `command time` 을 지난 경우만 외부 utility 표를 쓴다.
            if [&b"command"[..], b"exec", b"time", b"nohup"].contains(&cmd0.as_slice()) {
                only_reserved = false;
                let tname: Vec<u8> = if cmd0 == b"time" && !uwk.contains(&b'/') && !ext_wrap {
                    b"shtime".to_vec()
                } else {
                    cmd0.clone()
                };
                // **셸이 직접 파싱하는 위치를 떠나면 이후 `time` 은 외부 utility 다.** `command` 뿐 아니라
                // `env`·`exec`·`nohup`·외부 `time` 뒤도 같다(실측: `env time -a git commit` 은 외부
                // time 이 `-a` 를 소비하고 git 을 실행한다).
                ext_wrap = true;
                k += 1;
                while k <= nw {
                    let ov = unquote(&rw[k]);
                    if ov.is_empty() || ov[0] != b'-' || ov == b"-" {
                        break;
                    }
                    if ov == b"--" {
                        k += 1;
                        break;
                    }
                    if tname == b"nohup" {
                        return Kind::Other; // 옵션이 없으므로 -x 는 utility 이름이다
                    }
                    if ov.starts_with(b"--") {
                        return Kind::Other; // 네 wrapper 는 long option 이 없다
                    }
                    let cl = parse_cluster(&ov, &tname);
                    if cl.rc != 0 {
                        return Kind::Other; // 조회·미지원 옵션 -> 실행되지 않는다
                    }
                    k += if cl.opt_arg != 0 && cl.opt_eat { 2 } else { 1 };
                }
                continue;
            }
            break;
        }
        // `-S` 문자열을 정확히 분해할 수 없었으면 커밋 여부를 확정할 수 없다 -> 보수적으로
        // 커밋 후보로 남긴다(위치는 확정된 것을 쓴다). 이 wrapper 자체가 드물어 과탐 비용이 낮다.
        if split_unsure {
            let target = if genv || self.repo_unc || eunc {
                None
            } else if !edir.is_empty() {
                Some(edir.clone())
            } else if self.uncertain {
                None
            } else {
                Some(self.cwd.clone())
            };
            let extra = if self.uncertain && !self.alt.is_empty() && edir.is_empty() { self.alt.clone() } else { Vec::new() };
            self.cands.push(Cand { bypass: lb, target, extra });
            return Kind::CommitUnsure;
        }
        // 명령 없이 대입만 있는 서브커맨드(`GIT_DIR=…;`)는 **셸 변수를 설정**한다. 그 변수가
        // export 되어 있으면 이후 커밋의 실행 repo 가 바뀌므로 지속되는 불확실로 남긴다.
        // 커밋 prefix 의 대입(`GIT_DIR=… git commit`)은 그 명령에만 적용되므로 genv(지역)로 남는다.
        if k > nw {
            if genv {
                self.repo_unc = true;
            }
            return if only_reserved { Kind::None } else { Kind::Other };
        }
        // 선행 서브커맨드가 repo 대상 환경을 export 하면 이후 커밋의 실행 repo 를 증명할 수 없다.
        // **cwd 불확실(uncertain)과 다른 변수에 담는다.** 절대 `-C` 는 cwd 불확실만 해소할 수 있고
        // repo override 는 해소하지 못한다. 같은 변수에 담으면 `export GIT_DIR=<프로젝트>/.git;
        // git -C /tmp commit` 이 `/tmp` 로 확정되어 외부 생략으로 빠진다(awk 시절 실측 재현 — 실제 커밋
        // repo 는 프로젝트다).
        // 값 없는 bare export(`export GIT_DIR`)도 이후의 같은 이름 대입을 환경으로 올린다.
        // 따라서 `=` 유무를 가리지 않고 이름만 일치해도 불확실로 남긴다
        // (`export GIT_DIR; GIT_DIR=<프로젝트>/.git; git -C /tmp commit` 실측 우회).
        if [&b"export"[..], b"set", b"declare", b"typeset"].contains(&cmd0.as_slice()) {
            for i in k + 1..=nw {
                if is_cdpath_var(&mw[i], true) {
                    self.cdp_set = true;
                }
                if is_repo_var(&mw[i], true) {
                    self.repo_unc = true;
                }
            }
            return Kind::Other;
        }
        if cmd0 != b"cd" && cmd0 != b"git" {
            return Kind::Other; // 여기서 끝나면 워드 1개만 복원한 셈이다
        }

        if cmd0 == b"cd" {
            // 가능한 위치(alt)는 직전 cd 의 것만 쓴다.
            self.alt.clear();
            if op != b"&&" {
                self.uncertain = true; // 성공 보장 없음
                return Kind::Cd;
            }
            // 리다이렉션은 판정 앞에서 걷어 냈으므로 k 뒤의 워드가 그대로 cd 의 인자다.
            let mut ca: Vec<&Vec<u8>> = vec![&rw[0]];
            for i in k + 1..=nw {
                ca.push(&rw[i]);
            }
            let na = ca.len() - 1;
            // cd 의 옵션은 경로가 아니다. -L 은 논리 모드, -P 는 물리 모드이고 -- 는 옵션의 끝이다.
            // 둘을 섞으면 셸마다 결과가 다르다(실측: bash 는 마지막 옵션, zsh 는 -P 가 이긴다).
            // 그 밖의 옵션은 셸마다 뜻이 다르거나(zsh -q·-s, bash -e·-@) 디렉터리 스택(-2)을 가리킨다.
            // 이 두 경우는 위치를 확정하지 않는다.
            let mut phys = false;
            let mut lgc = false;
            let mut j = 1usize;
            while j <= na {
                let ov = unquote(ca[j]);
                if ov == b"--" {
                    j += 1;
                    break;
                }
                if !(ov.len() >= 2 && ov[0] == b'-') {
                    break;
                }
                if !ov[1..].iter().all(|&x| x == b'L' || x == b'P') {
                    self.uncertain = true;
                    return Kind::Cd;
                }
                if ov.contains(&b'P') {
                    phys = true;
                }
                if ov.contains(&b'L') {
                    lgc = true;
                }
                j += 1;
            }
            if phys && lgc {
                self.uncertain = true;
                return Kind::Cd;
            }
            if j > na {
                self.uncertain = true;
                return Kind::Cd;
            }
            // 경로 뒤에 인자가 더 있으면 셸마다 뜻이 다르다
            // (실측: zsh 는 `cd old new` 를 현재 경로의 문자열 치환으로, macOS bash 3.2 는 둘째 인자를 무시한다).
            // 그래서 위치를 확정하지 않되, bash 가 가는 첫 경로를 가능한 위치(alt)로 남긴다.
            let two = j < na;
            if unquote(ca[j]) == b"-" {
                self.uncertain = true;
                return Kind::Cd;
            }
            let p = literal_path(ca[j]);
            if p.is_empty() {
                self.uncertain = true;
                return Kind::Cd;
            }
            // 셸의 CDPATH 검색은 셸마다 순서가 다르다(실측: bash 는 CDPATH 쪽, zsh 는 현재 위치를 먼저 고른다).
            // 그래서 CDPATH 가 있고 경로가 검색 대상(/·./·../ 로 시작하지 않는 상대 경로)이면 위치를 확정하지 않는다.
            // hook 이 물려받은 환경과 명령 안의 대입(cdp_set)을 함께 본다.
            let searched = !(p[0] == b'/' || p == b"." || p == b".." || p.starts_with(b"./") || p.starts_with(b"../"));
            if (self.cdpath_env || self.cdp_set) && searched {
                self.uncertain = true;
                return Kind::Cd;
            }
            // -P 는 위치를 물리 경로로 푼다. 논리 모드는 문자열로 지운다.
            let abs = p[0] == b'/';
            let nc = if phys {
                let base: &[u8] = if abs { b"/" } else { &self.cwd };
                self.chdir_path(base, &p, true)
            } else if abs {
                normpath(&p)
            } else {
                let mut t = self.cwd.clone();
                t.push(b'/');
                t.extend_from_slice(&p);
                normpath(&t)
            };
            // 앞에서 이미 위치를 잃었으면 상대 경로의 가능한 위치도 알 수 없다.
            if two {
                if !self.uncertain || abs {
                    self.alt = nc;
                }
                self.uncertain = true;
                return Kind::Cd;
            }
            self.cwd = nc;
            return Kind::Cd;
        }

        // git -C 는 argv 순서로 누적된다 (git 문서: -C a -C b 는 b 가 상대면 a/b, 절대면 b 로 대체).
        // 따라서 각 -C 를 직전 유효 위치 기준으로 순차 합성한다. 하나라도 리터럴이 아니면 불확실.
        // base 는 `env -C` 가 정한 위치(edir)가 있으면 그것, 없으면 cwd 다.
        let mut gdir: Vec<u8> = Vec::new();
        let mut gunc = false;
        let mut gabs = false;
        k += 1;
        let mut uk: Vec<u8> = Vec::new();
        while k <= nw {
            uk = unquote(&rw[k]);
            if uk == b"-C" {
                if k + 1 > nw {
                    break;
                }
                let p = literal_path(&rw[k + 1]);
                if p.is_empty() {
                    gunc = true;
                } else if p[0] == b'/' {
                    gdir = self.chdir_path(b"/", &p, false);
                    gabs = true;
                } else {
                    let base = if !gdir.is_empty() {
                        gdir.clone()
                    } else if !edir.is_empty() {
                        edir.clone()
                    } else {
                        self.cwd.clone()
                    };
                    gdir = self.chdir_path(&base, &p, false);
                }
                k += 2;
                continue;
            }
            if uk == b"-c" {
                k += 2;
                continue;
            }
            // repo 대상을 바꾸는 옵션은 fail-closed. `--git-dir=X` 와 `--git-dir X` 두 형태 모두.
            if uk.starts_with(b"--git-dir=") || uk.starts_with(b"--work-tree=") || uk.starts_with(b"--common-dir=") {
                genv = true;
                k += 1;
                continue;
            }
            if uk == b"--git-dir" || uk == b"--work-tree" || uk == b"--common-dir" {
                genv = true;
                k += 2;
                continue;
            }
            if uk.starts_with(b"--exec-path=") || uk.starts_with(b"--namespace=") {
                k += 1;
                continue;
            }
            if uk.first() == Some(&b'-') {
                k += 1;
                continue;
            }
            break;
        }
        if k > nw || uk != b"commit" {
            return Kind::Git;
        }

        // 커밋 하나를 후보로 기록한다. bypass 는 **이 커밋의 환경 prefix** 에 붙은 것만 인정한다
        // (다른 서브커맨드의 bypass 가 이 커밋을 면제시키면 안 된다).
        // 절대 -C 가 기준을 세우면 **cwd 불확실**과 무관하게 실행 위치가 확정된다.
        // 상대 -C 만으로 구성되면 cwd 에 의존하므로 불확실이 전파된다.
        // 다만 repo override 불확실(repo_unc)은 -C 로 해소되지 않으므로 항상 우선한다.
        let target = if gunc || genv || self.repo_unc || eunc {
            None
        } else if !gdir.is_empty() && gabs {
            Some(gdir.clone())
        } else if !gdir.is_empty() {
            if self.uncertain { None } else { Some(gdir.clone()) }
        } else if !edir.is_empty() {
            Some(edir.clone()) // env -C 는 cwd 불확실과 무관하게 위치를 정한다
        } else if self.uncertain {
            None
        } else {
            Some(self.cwd.clone())
        };
        // 위치를 확정하지 못했어도 가능한 위치(alt)가 있으면 그곳도 후보로 낸다. 후보가 늘면 검사만 늘어난다.
        let extra = if self.uncertain && !self.alt.is_empty() && gdir.is_empty() && edir.is_empty() {
            self.alt.clone()
        } else {
            Vec::new()
        };
        self.cands.push(Cand { bypass: lb, target, extra });
        Kind::Commit { words: rw[k + 1..=nw].to_vec() }
    }
}
