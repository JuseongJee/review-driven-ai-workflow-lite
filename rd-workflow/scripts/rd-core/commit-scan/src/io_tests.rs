//! `scan` 명령 입출력 테스트. 처리부 `run_scan` 은 바이트열을 받아 `(종료 코드, stdout 바이트)` 를 돌려줍니다.
//! 입력 표기 `J⏎C` 는 첫 줄 사실 JSON `J`, 개행, 명령 원문 `C` 입니다(spec D2).

use crate::scan::Resolver;
use crate::{dispatch_with, run_form, run_scan};

/// 판정 대상 경로를 풀지 못하는 resolver: 문자열 정규화만 쓰게 합니다.
struct NoFs;
impl Resolver for NoFs {
    fn physical_dir(&self, _joined: &[u8]) -> Option<Vec<u8>> {
        None
    }
}

fn scan_in(input: &[u8]) -> (i32, Vec<u8>) {
    run_scan(input, &NoFs)
}

fn s(out: &[u8]) -> String {
    String::from_utf8_lossy(out).into_owned()
}

#[test]
fn output_order() {
    let (rc, out) = scan_in(b"{\"start_dir\":\"/P\",\"cdpath\":null}\ngit -C /x commit; cd $V && git commit");
    assert_eq!(rc, 0);
    assert_eq!(
        s(&out),
        "_cs_gate='1'\n_cs_uncertain='1'\n_cs_ncand='1'\n_cs_cand_1='/x'\n_cs_npath='1'\n_cs_path_1='/x'\n"
    );
}

#[test]
fn no_paths_when_certain() {
    let (rc, out) = scan_in(b"{\"start_dir\":\"/P\"}\ngit -C /x commit -m m");
    assert_eq!(rc, 0);
    let t = s(&out);
    assert!(t.contains("_cs_uncertain='0'\n"), "{t}");
    assert!(t.contains("_cs_npath='0'\n"), "{t}");
    assert!(!t.contains("_cs_path_"), "{t}");
}

/// 출력을 bash 로 되돌려 `_cs_cand_1` 의 바이트를 읽습니다.
fn bash_cand_1(out: &[u8]) -> Vec<u8> {
    use std::os::unix::ffi::OsStrExt;
    std::process::Command::new("/bin/bash")
        .arg("-c")
        .arg("eval \"$1\"; printf %s \"$_cs_cand_1\"")
        .arg("_")
        .arg(std::ffi::OsStr::from_bytes(out))
        .output()
        .expect("bash 실행")
        .stdout
}

#[test]
fn quote_bytes() {
    // 시작 위치(JSON 의 \n 이스케이프)에 홑따옴표·`$(`·개행이 든 경우.
    let (rc, out) = scan_in(b"{\"start_dir\":\"/a'b$(x)\\nc\"}\ngit commit");
    assert_eq!(rc, 0);
    assert_eq!(bash_cand_1(&out), b"/a'b$(x)\nc", "출력 {:?}", s(&out));
    // 명령 원문의 경로에 UTF-8 이 아닌 0xff 바이트와 홑따옴표가 든 경우.
    let (rc, out) = scan_in(b"{\"start_dir\":\"/P\"}\ngit -C \"/a'b\xff\" commit");
    assert_eq!(rc, 0);
    assert_eq!(bash_cand_1(&out), b"/a'b\xff", "출력 {:?}", s(&out));
}

#[test]
fn unparsable_exit_1() {
    assert_eq!(scan_in(b"{\"start_dir\":\"/P\"}\necho \"a"), (1, Vec::new()));
}

#[test]
fn input_errors_65() {
    let cases: &[(&str, &[u8])] = &[
        ("개행 없음", b"{\"start_dir\":\"/P\"}"),
        ("JSON 아님", b"not json\ngit commit"),
        ("배열", b"[\"/P\"]\ngit commit"),
        ("start_dir 숫자", b"{\"start_dir\":1}\ngit commit"),
        ("start_dir 없음", b"{\"cdpath\":null}\ngit commit"),
        ("cdpath 숫자", b"{\"start_dir\":\"/P\",\"cdpath\":1}\ngit commit"),
        ("start_dir NUL", b"{\"start_dir\":\"/P\\u0000\"}\ngit commit"),
        ("명령 NUL", b"{\"start_dir\":\"/P\"}\ngit commit\0 -m x"),
        ("cdpath 잘못된 UTF-8", b"{\"start_dir\":\"/P\",\"cdpath\":\"/c\xff\"}\ngit commit"),
    ];
    for (name, input) in cases {
        assert_eq!(scan_in(input), (65, Vec::new()), "{name}");
    }
}

#[test]
fn command_bytes_kept() {
    let (rc, out) = scan_in(b"{\"start_dir\":\"/P\"}\ngit -C /a commit\ngit -C /b commit");
    assert_eq!(rc, 0);
    let t = s(&out);
    assert!(t.contains("_cs_ncand='2'\n_cs_cand_1='/a'\n_cs_cand_2='/b'\n"), "{t}");

    let (rc, out) = scan_in(b"{\"start_dir\":\"/P\"}\ngit -C /x\xff commit");
    assert_eq!(rc, 0);
    assert_eq!(out, b"_cs_gate='1'\n_cs_uncertain='0'\n_cs_ncand='1'\n_cs_cand_1='/x\xff'\n_cs_npath='0'\n");
}

#[test]
fn cdpath_empty_is_unset() {
    let a = scan_in(b"{\"start_dir\":\"/M\",\"cdpath\":\"\"}\ncd out && git commit");
    let b = scan_in(b"{\"start_dir\":\"/M\",\"cdpath\":null}\ncd out && git commit");
    assert_eq!(a, b);
    assert_eq!(a.0, 0);
    assert!(s(&a.1).contains("_cs_uncertain='0'\n"), "{}", s(&a.1));
}

#[test]
fn start_dir_spaces() {
    let (rc, out) = scan_in(b"{\"start_dir\":\"/P q\"}\ngit commit");
    assert_eq!(rc, 0);
    assert!(s(&out).contains("_cs_cand_1='/P q'\n"), "{}", s(&out));
}

#[test]
fn dispatch_usage_64() {
    let ok: &[u8] = b"{\"start_dir\":\"/P\"}\ngit commit -m x";
    assert_eq!(dispatch_with("nope", &[], &mut &ok[..]), 64);
    assert_eq!(dispatch_with("scan", &["x".to_string()], &mut &ok[..]), 64);
}

#[test]
fn empty_command() {
    let (rc, out) = scan_in(b"{\"start_dir\":\"/P\"}\n");
    assert_eq!(rc, 0);
    assert_eq!(s(&out), "_cs_gate='0'\n_cs_uncertain='0'\n_cs_ncand='0'\n_cs_npath='0'\n");
}

fn form_in(input: &[u8]) -> (i32, Vec<u8>) {
    run_form(input)
}

#[test]
fn form_output_order() {
    let (rc, out) = form_in(b"{\"start_dir\":\"/P\"}\ngit commit -am x");
    assert_eq!(rc, 0);
    assert_eq!(s(&out), "_cs_form='1'\n_cs_form_why='option'\n_cs_form_tok='-am'\n");
}

#[test]
fn form_plain_empty_fields() {
    let (rc, out) = form_in(b"{\"start_dir\":\"/P\"}\ngit commit -m x");
    assert_eq!(rc, 0);
    assert_eq!(s(&out), "_cs_form='0'\n_cs_form_why=''\n_cs_form_tok=''\n");
}

#[test]
fn form_tok_quote() {
    use std::os::unix::ffi::OsStrExt;
    let (rc, out) = form_in(b"{\"start_dir\":\"/P\"}\ngit commit -m m \"it's\"");
    assert_eq!(rc, 0);
    let got = std::process::Command::new("/bin/bash")
        .arg("-c")
        .arg("eval \"$1\"; printf %s \"$_cs_form_tok\"")
        .arg("_")
        .arg(std::ffi::OsStr::from_bytes(&out))
        .output()
        .expect("bash 실행")
        .stdout;
    assert_eq!(got, b"\"it's\"", "출력 {:?}", s(&out));
}

#[test]
fn form_unparsable() {
    assert_eq!(form_in(b"{\"start_dir\":\"/P\"}\ngit commit -m \"x"), (1, Vec::new()));
}

/// 읽으면 표시를 남기는 reader.
struct Spy<'a>(&'a mut bool);
impl std::io::Read for Spy<'_> {
    fn read(&mut self, _buf: &mut [u8]) -> std::io::Result<usize> {
        *self.0 = true;
        Ok(0)
    }
}

#[test]
fn form_args_usage() {
    let mut read = false;
    assert_eq!(dispatch_with("form", &["x".to_string()], &mut Spy(&mut read)), 64);
    assert!(!read, "인자 검사 전에 stdin 을 읽었습니다");
}

#[test]
fn form_bad_input() {
    assert_eq!(form_in(b"{\"start_dir\":\"/P\"}"), (65, Vec::new()));
}

/// 첫 단어가 `#` 로 시작해도 `scan` 은 baseline 대로 마지막 `/` 뒤(`cd`)를 명령 이름으로 읽는다(baseline 바이너리 실측).
#[test]
fn scan_comment_first_word_unchanged() {
    let (rc, out) = scan_in(b"{\"start_dir\":\"/P\",\"cdpath\":null}\n#a/cd\ngit commit -m x");
    assert_eq!(rc, 0);
    assert_eq!(s(&out), "_cs_gate='1'\n_cs_uncertain='1'\n_cs_ncand='0'\n_cs_npath='0'\n");
}
