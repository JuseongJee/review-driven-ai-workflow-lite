//! `next` 명령 입출력 테스트. `dispatch_with` 를 바이트열 입출력으로 시험합니다.

use crate::dispatch_with;

fn run(name: &str, args: &[&str], input: &[u8]) -> (i32, String) {
    let args: Vec<String> = args.iter().map(|s| s.to_string()).collect();
    let mut inp = input;
    let mut out: Vec<u8> = Vec::new();
    let rc = dispatch_with(name, &args, &mut inp, &mut out);
    (rc, String::from_utf8(out).unwrap())
}

#[test]
fn next_ok() {
    let (rc, out) = run("next", &[], br#"{"slug":"s1","state":"running"}"#);
    assert_eq!(rc, 0);
    assert_eq!(out, "프로세스가 없으면 rd publish recover s1");
}

#[test]
fn missing_fields_are_null() {
    let (rc, out) = run(
        "next",
        &[],
        br#"{"slug":"s1","state":"granted","worktree":"/w","fr_branch":"fr/s1","wt_gone":true}"#,
    );
    assert_eq!(rc, 0);
    assert_eq!(
        out,
        "worktree 없음 — 버리려면 rd publish cancel s1, 발행을 마치려면 git -C '' worktree add '/w' 'fr/s1' 로 다시 만든 뒤 그 worktree 에서 rd publish run"
    );
}

#[test]
fn unknown_state_empty() {
    let (rc, out) = run("next", &[], br#"{"slug":"s1","state":"zz"}"#);
    assert_eq!((rc, out.as_str()), (0, ""));
}

#[test]
fn input_errors_65() {
    let cases: [&[u8]; 8] = [
        b"{",
        b"[]",
        br#"{"slug":1,"state":"done"}"#,
        br#"{"slug":"s1"}"#,
        br#"{"slug":"s1","state":"granted","wt_gone":"true"}"#,
        br#"{"slug":"s1","state":"granted","worktree":5}"#,
        br#"{"slug":"s1","state":"granted","path_blocked":1}"#,
        br#"{"slug":"s\u0000","state":"done"}"#,
    ];
    for c in cases {
        let (rc, out) = run("next", &[], c);
        assert_eq!(rc, 65, "{}", String::from_utf8_lossy(c));
        assert_eq!(out, "");
    }
}

#[test]
fn args_64() {
    let ok = br#"{"slug":"s1","state":"done"}"#;
    assert_eq!(run("next", &["x"], ok), (64, String::new()));
    assert_eq!(run("nope", &[], ok), (64, String::new()));
}
