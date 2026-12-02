//! `form` 판정 표 테스트(spec D9). 행의 기대값은 spec D3·D4·D6·D7 에서 정한 것이며 구현을 보고 바꾸지 않습니다.
//! `D<번호>` 행은 drift gate 통합 테스트의 명령, `X<번호>` 행은 D7 의 예, `F<번호>` 행은 D3·D4·D6 의 갈래입니다.
//! `/M` `/OUT` `/OTHER` 는 가짜 경로 이름입니다. 행 주석의 `(D7 …)` 은 옛 셸과 달라지는 분류입니다.

use crate::form::form;
use std::time::Instant;

enum Want {
    Judged { form: u8, why: &'static str, tok: &'static str },
    Unparsable,
}

/// 형태 0
const Z: Want = Want::Judged { form: 0, why: "", tok: "" };

fn one(why: &'static str, tok: &'static str) -> Want {
    Want::Judged { form: 1, why, tok }
}

fn describe(w: &Want) -> String {
    match w {
        Want::Unparsable => "해석 불가".to_string(),
        Want::Judged { form, why, tok } => format!("form={form} why={why:?} tok={tok:?}"),
    }
}

fn rows() -> Vec<(&'static str, &'static str, Want)> {
    vec![
        ("D1", "git commit -m x", Z),
        ("D5", "git commit -am x", one("option", "-am")),
        ("D6", "git commit x.txt -m x", one("path", "x.txt")),
        ("D10", "git add rd-workflow/a.txt && git commit -m x", one("before-commit", "git add rd-workflow/a.txt")),
        ("D11", "git commit -m \"feat: x y\"", Z),
        (
            "D12",
            "git commit --allow-empty -m first && git add rd-workflow/a.txt && git commit -m second",
            one("multi-commit", "git commit -m second"),
        ),
        ("D13", "git commit -m x && git push", Z),
        (
            "D14",
            "git commit --allow-empty -m \"$(git add rd-workflow/a.txt; git commit -m inner)\"",
            one("subst-git", "git add rd-workflow/a.txt"),
        ),
        ("D15", "git commit -m \"$(cat <<'EOF'\nfeat: x\nEOF\n)\"", Z),
        ("D16", "git commit -m \"$(cat <<'EOF'\nfix: git commit 안내 문구 개선\nEOF\n)\"", Z),
        ("D17", "git commit -m 'docs: describe $(git status)'", Z),
        ("D18", "git commit -m \"$(cat <<'EOF'\nfix: 안내\nEOF\n)\" && git push", Z),
        ("D19", "git commit -m x 2>&1 | tail -3", Z),
        ("D20", "git commit -m x > out", Z),
        ("D21", "git commit -m x > out x.txt", one("path", "x.txt")),
        ("D22", "git commit -m x >| out -a", one("option", "-a")),
        ("D23", "git commit -m x >|out rd-workflow/a.txt", one("path", "rd-workflow/a.txt")),
        ("D24", "git commit -m x >| out", Z),
        ("D29", "cd /OUT && git add -A && git commit -m x", one("before-commit", "git add -A")),
        ("D30", "mkdir /OUT/new && cd /OUT/new && git add -A && git commit -m x", one("before-commit", "mkdir /OUT/new")),
        ("D31", "git -C source/.. commit -m x", Z),
        ("D43", "cd out && git commit -m x", Z), // D7 cd
        ("D43b", "cd '/M' x && git commit -m x", Z), // D7 cd
        ("D49", "export GIT_DIR=/M/.git; git commit -m x", one("before-commit", "export GIT_DIR=/M/.git")),
        ("D50", "cd '/OUT' x && cd sub && git commit -m x", Z), // D7 cd
        (
            "D52",
            "export GIT_DIR=/M/.git/worktrees/rel; git commit -m x",
            one("before-commit", "export GIT_DIR=/M/.git/worktrees/rel"),
        ),
        ("D53", "cd '/OTHER' x && cd rd-workflow && git commit -m x", Z), // D7 cd
        ("DA7", "cd /M && git commit -m x", Z), // D7 cd
        ("DA8", "cd /M && git commit -m $message", one("split-value", "$message")), // D7 (가)
        ("DU", "git commit -m \"x", Want::Unparsable),
        ("X1", "cd /M\ngit commit -m x", Z), // D7 cd
        ("X2", "(cd /M && git commit -m x)", Z), // D7 cd
        ("X3", "cd /M && cd sub && git commit -m x", Z), // D7 cd
        ("X4", "git commit -m x && git log | grep commit", Z), // D7 커밋 뒤 낱말 commit
        ("X5", "git commit -m \"$(echo git)\"", Z), // D7 치환 안 낱말 git
        ("X6", "# note\ngit commit -m x", Z), // D7 주석
        ("X6b", "> /tmp/log; git commit -m x", Z), // D7 리다이렉션만
        ("X6c", "if cd /M; then git commit -m x; fi", Z), // D7 예약어
        ("X7", "git commit -m x &", Z), // D7 백그라운드
        ("X8", "git commit -m $message", one("split-value", "$message")), // D7 (가)
        ("X9", "git commit -m fix*", one("split-value", "fix*")), // D7 (가)
        ("X10", "git commit -m {a,b}", one("split-value", "{a,b}")), // D7 (가)
        ("X11", "git commit -m x; cat <<A <<B\nA\nB", Want::Unparsable), // D7 heredoc 둘
        ("X12", "env -S 'git commit -a'", one("option", "-a")),
        ("X13", "git commit -m x \"\"", one("path", "\"\"")),
        ("F1", "git commit -m \"$(cat m)\" -a", one("option", "-a")),
        ("F2", "git commit -m \"$(cat <<'EOF'\nx)\ngit commit -a\nEOF\n)\"", Z),
        ("F3", "git commit -m \"$(cat <<EOF\nx $(git log)\nEOF\n)\"", one("subst-git", "git log")),
        ("F4", "git commit -m \"`git rev-parse HEAD`\"", one("subst-git", "git rev-parse HEAD")),
        ("F5", "git commit -m \"$( (git status) )\"", one("subst-git", "git status")),
        ("F6", "git commit -m \"$message\"", Z),
        ("F7", "git commit -m\"$x\"", Z),
        ("F8", "git commit -m$x", one("split-value", "-m$x")),
        ("F9", "git commit --message=\"$(cat m)\"", Z),
        ("F10", "git commit --message=$(cat m)", one("split-value", "--message=$(cat m)")),
        ("F11", "git commit --message=fi*", Z),
        ("F12", "git commit -m \"$@\"", one("split-value", "\"$@\"")),
        ("F13", "git commit -v$x -m m", one("dynamic-arg", "-v$x")),
        ("F14", "git commit -a$x", one("option", "-a$x")),
        ("F15", "git commit --$x -m m", one("dynamic-arg", "--$x")),
        ("F16", "git commit -m m \"$f\"", one("dynamic-arg", "\"$f\"")),
        ("F17", "git commit -m m -- a.txt", one("after-dashdash", "a.txt")),
        ("F18", "git commit --author me x.txt", one("path", "x.txt")),
        ("F18b", "git commit --author x.txt", Z),
        ("F19", "git commit -mv x.txt", one("path", "x.txt")),
        ("F19b", "git commit -vm x", Z),
        ("F20", "git commit -m m -i", one("option", "-i")),
        ("F20b", "git commit --only -m m", one("option", "--only")),
        ("F21", "X=1; git commit -m x", one("before-commit", "X=1")),
        ("F22", "echo hi", one("no-commit", "")),
        (
            "F23",
            "RD_LIFECYCLE_BYPASS_REASON=lifecycle git commit -m a && git commit -m b",
            one("multi-commit", "git commit -m b"),
        ),
        ("F24", "env -S 'git ${X} commit'", one("env-split", "")),
        ("F25", "git commit -m x && echo \"$(git log -1)\"", one("subst-git", "git log -1")),
        (
            "F26",
            "cd \"$(git rev-parse --show-toplevel)\" && git commit -m x",
            one("subst-git", "git rev-parse --show-toplevel"),
        ),
        ("F28", "git commit -m \"feat: title\nDetails\" -a", one("option", "-a")),
        ("F28b", "git commit -m \"feat: title\nDetails\"", Z),
        ("F29", "git commit -m \"$( (printf x) )\" -a", one("option", "-a")),
        ("F29b", "git commit -m \"$( (printf x) )\"", Z),
        ("F30", "git commit -m ${message}", one("split-value", "${message}")),
        ("F31", "git commit -m x }", one("path", "}")),
        ("F32", "{ cd /M; git commit -m x; }", Z), // D7 cd
        ("F33", "{ git add x; git commit -m y; }", one("before-commit", "git add x")),
        ("R1", "git commit -m \"$(echo $(echo title))\"", Z),
        ("R1b", "git commit -m \"$(echo $(echo title))\" -a", one("option", "-a")),
        ("R2", "{(cd /M; git commit -m x);}", Z), // D7 cd
        ("R3", "git commit -m then { ;", one("path", "{")),
        ("R4", "git commit -m x -$y", one("dynamic-arg", "-$y")), // D7 (나)
        ("R5", "git commit -m fix{api}", Z),
        ("R5b", "git commit --message=fix{api}", Z),
        ("R6", "git commit -m fix{api..client}", Z),
        ("R7", "git commit -m fix{a..c}", one("split-value", "fix{a..c}")),
        ("R8", "git commit -m fix{가..다}", Z),
        // 프로세스 치환 `<(…)`·`>(…)` 는 `$(…)` 와 같은 치환이다(최종 리뷰 지적).
        ("P1", "git commit -F <(git add x; echo msg)", one("subst-git", "git add x")),
        ("P2", "git commit -m x <(git add .)", one("subst-git", "git add .")),
        ("P3", "git commit -m x > >(git add .)", one("subst-git", "git add .")),
        ("P4", "git commit -F <(echo m)", Z),
        ("P5", "git commit -m \"<(git add x)\"", Z),
        // 확장을 시작하지 않는 `$` 는 글자 그대로(final diff review 턴 002 F1). bash 3.2 에서 모두 인자 하나.
        ("L1", "git commit -m cost$", Z),
        ("L2", "git commit -m a$/b", Z),
        ("L3", "git commit -m $\"msg\"", Z),
        ("L4", "git commit -m$", Z),
        ("L5", "git commit cost$", one("path", "cost$")),
        ("L6", "git commit -m $1", one("split-value", "$1")),
        ("L7", "git commit -m $?", one("split-value", "$?")),
        // `$` 뒤 줄 이음은 bash 가 먼저 지운다(턴 004 메모): `$\⏎message` 는 확장, `a$\⏎/b` 는 글자 그대로.
        ("L8", "git commit -m $\\\nmessage", one("split-value", "$\\\nmessage")),
        ("L9", "git commit -m a$\\\n/b", Z),
        // 중괄호 범위 안의 빈 인용은 범위 표기를 깬다(턴 004 F5). 쉼표 꼴은 빈 인용이 있어도 확장.
        ("L10", "git commit -m fix{1..2\"\"}", Z),
        ("L11", "git commit -m fix{1..2$''}", Z),
        ("L12", "git commit -m fix{1..2}", one("split-value", "fix{1..2}")),
        ("L13", "git commit -m fix{a,b\"\"}", one("split-value", "fix{a,b\"\"}")),
    ]
}

#[test]
fn form_table_matches_spec() {
    let table = rows();
    let mut bad: Vec<String> = Vec::new();
    for (id, cmd, want) in &table {
        let got = form(cmd.as_bytes());
        let ok = match (&got, want) {
            (None, Want::Unparsable) => true,
            (Some(g), Want::Judged { form, why, tok }) => {
                g.alter == (*form == 1) && g.why == *why && g.tok.as_slice() == tok.as_bytes()
            }
            _ => false,
        };
        if !ok {
            let actual = match &got {
                None => "해석 불가".to_string(),
                Some(g) => format!(
                    "form={} why={:?} tok={:?}",
                    g.alter as u8,
                    g.why,
                    String::from_utf8_lossy(&g.tok)
                ),
            };
            bad.push(format!("  {id} cmd={cmd:?}\n    기대: {}\n    실제: {actual}", describe(want)));
        }
    }
    if !bad.is_empty() {
        panic!(
            "{}/{} 행이 어긋났습니다. 어긋난 id: {}\n{}",
            bad.len(),
            table.len(),
            bad.iter().map(|b| b.trim_start().split(' ').next().unwrap().to_string()).collect::<Vec<_>>().join(" "),
            bad.join("\n")
        );
    }
}

/// F27: 한국어 30글자(90바이트) 경로 단어는 앞 78바이트(UTF-8 경계)에서 자르고 `…` 를 붙인다.
#[test]
fn form_tok_clip() {
    let word = "가".repeat(30);
    assert_eq!(word.len(), 90);
    let cmd = format!("git commit -m m {word}");
    let g = form(cmd.as_bytes()).expect("판정");
    assert!(g.alter);
    assert_eq!(g.why, "path");
    let mut want = word.as_bytes()[..78].to_vec();
    want.extend_from_slice("…".as_bytes());
    assert_eq!(g.tok, want);
}

/// 200KB 한국어 본문의 치환 안 heredoc 메시지 뒤 `-a` 가 `option` 으로 판정되고 1초 안에 끝난다.
#[test]
fn form_long_input() {
    let body = "한국어 본문 줄입니다 git commit -a $x\n".repeat(7000);
    assert!(body.len() > 200_000);
    let cmd = format!("git commit -m \"$(cat <<'EOF'\n{body}EOF\n)\" -a");
    let t = Instant::now();
    let g = form(cmd.as_bytes()).expect("판정");
    let el = t.elapsed();
    assert!(g.alter && g.why == "option" && g.tok == b"-a", "why={} tok={:?}", g.why, String::from_utf8_lossy(&g.tok));
    assert!(el.as_secs_f64() < 1.0, "걸린 시간 {el:?}");
}

/// 메시지 인자 하나에 중괄호가 많아도(짝 없는 `{`, 겹친 `{…}`) 1초 안에 끝납니다(final diff review 턴 002 F2).
#[test]
fn form_brace_long_input() {
    let args = ["label".to_string() + &"{".repeat(200_000), "{".repeat(100_000) + &"}".repeat(100_000)];
    for arg in args {
        let cmd = format!("git commit -m {arg}");
        let t = Instant::now();
        let g = form(cmd.as_bytes()).expect("판정");
        let el = t.elapsed();
        assert!(!g.alter, "why={} tok={:?}", g.why, String::from_utf8_lossy(&g.tok));
        assert!(el.as_secs_f64() < 1.0, "걸린 시간 {el:?}");
    }
}
