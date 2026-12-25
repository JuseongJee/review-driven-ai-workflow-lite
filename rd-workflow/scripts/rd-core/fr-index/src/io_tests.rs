//! 입출력 테스트. 임시 폴더는 테스트마다 새로 만들고 끝에 지웁니다.

use crate::dispatch_with;
use crate::items::{item_related_files, related_from_value, Related};
use crate::load::{load_source, Source};
use std::path::{Path, PathBuf};

struct Tmp(PathBuf);

impl Tmp {
    fn new(tag: &str) -> Tmp {
        let p = std::env::temp_dir().join(format!("rd-fr-index-{}-{tag}", std::process::id()));
        let _ = std::fs::remove_dir_all(&p);
        std::fs::create_dir_all(&p).unwrap();
        Tmp(p)
    }
    fn root(&self) -> &str {
        self.0.to_str().unwrap()
    }
    fn items_dir(&self) -> PathBuf {
        self.0.join("rd-workflow-workspace/backlog/items")
    }
    fn mk_items(&self) -> PathBuf {
        let d = self.items_dir();
        std::fs::create_dir_all(&d).unwrap();
        d
    }
}

impl Drop for Tmp {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn put(dir: &Path, name: &str, body: &str) {
    std::fs::write(dir.join(name), body).unwrap();
}

fn names(src: &Source) -> Vec<String> {
    src.items.as_ref().unwrap().iter().map(|(n, _)| String::from_utf8_lossy(n).into_owned()).collect()
}

const BODY: &str = "# t\n- status: validated\n";

fn seed(d: &Path) {
    for n in ["2026-01-01-a.md", "2026-01-01-a-b.md", "README.md", ".x.md", "n.txt"] {
        put(d, n, BODY);
    }
}

#[test]
fn io_items_order() {
    let t = Tmp::new("order");
    let d = t.mk_items();
    seed(&d);
    let src = load_source(t.root(), false);
    assert_eq!(names(&src), ["2026-01-01-a-b.md", "2026-01-01-a.md"]);
}

#[test]
fn io_item_dir_entry() {
    let t = Tmp::new("direntry");
    let d = t.mk_items();
    seed(&d);
    std::fs::create_dir(d.join("2026-01-01-d.md")).unwrap();
    let src = load_source(t.root(), false);
    let e = src.items.err().expect("디렉터리 항목은 판정 불가여야 합니다");
    assert!(e.starts_with("items 파싱 실행 오류: "), "{e}");
}

#[test]
fn io_missing() {
    let t = Tmp::new("missing");
    let src = load_source(t.root(), true);
    let want = format!("items 디렉터리 없음: {}/rd-workflow-workspace/backlog/items", t.root());
    assert_eq!(src.items.err().as_deref(), Some(want.as_str()));
    assert!(src.index.is_none());
    t.mk_items();
    let src = load_source(t.root(), true);
    assert!(src.items.unwrap().is_empty());
    assert!(src.index.is_none());
    let idx = t.0.join("rd-workflow-workspace/backlog/FUTURE_REQUESTS.md");
    std::fs::write(&idx, "x").unwrap();
    assert_eq!(load_source(t.root(), true).index.as_deref(), Some(&b"x"[..]));
    assert!(load_source(t.root(), false).index.is_none());
}

fn run(name: &str, args: &[&str], input: &[u8]) -> (i32, Vec<u8>, Vec<u8>) {
    let args: Vec<String> = args.iter().map(|s| s.to_string()).collect();
    let mut inp = input;
    let (mut out, mut err) = (Vec::new(), Vec::new());
    let rc = dispatch_with(name, &args, &mut inp, &mut out, &mut err);
    (rc, out, err)
}

#[test]
fn io_input_errors_65() {
    let cases: [&[u8]; 8] = [
        b"{",
        b"[]",
        br#"{"root":5,"slugs":null}"#,
        br#"{"slugs":null}"#,
        br#"{"root":"/r","slugs":5}"#,
        br#"{"root":"/r\u0000x","slugs":null}"#,
        br#"{"root":"/r","slugs":"a\u0000"}"#,
        b"",
    ];
    for c in cases {
        let (rc, out, _) = run("readiness", &[], c);
        assert_eq!(rc, 65, "{}", String::from_utf8_lossy(c));
        assert!(out.is_empty());
    }
}

#[test]
fn io_args_64() {
    let t = Tmp::new("args");
    t.mk_items();
    let ok = format!(r#"{{"root":"{}","slugs":null}}"#, t.root());
    let (rc, out, _) = run("readiness", &[], ok.as_bytes());
    assert_eq!((rc, out.len()), (0, 0));
    let (rc, out, _) = run("readiness", &["x"], ok.as_bytes());
    assert_eq!((rc, out.len()), (64, 0));
    let (rc, out, _) = run("nope", &[], ok.as_bytes());
    assert_eq!((rc, out.len()), (64, 0));
    let (rc, out, _) = run("nope", &["x"], ok.as_bytes());
    assert_eq!((rc, out.len()), (64, 0));
}

#[test]
fn io_relations_exit_code_3() {
    let t = Tmp::new("exit3");
    let ok = format!(r#"{{"root":"{}","slugs":null}}"#, t.root());
    let (rc, out, err) = run("readiness", &[], ok.as_bytes());
    assert_eq!(rc, 3);
    assert!(out.is_empty());
    assert!(String::from_utf8(err).unwrap().starts_with("fr_relations.sh: items 디렉터리 없음: "));
}

#[test]
fn io_related_files() {
    let t = Tmp::new("related");
    let d = t.mk_items();
    put(
        &d,
        "2026-01-01-a.md",
        "# t\n- related files: `_ROOT_FILES/x/y.sh`, `rd-workflow/scripts/self_test.sh`, ` a.md `, `-z`, `x y`, `x/y.sh`, `..`, `rd-workflow/scripts/self_test.sh.bak`\n- related files: `later`\n",
    );
    let src = load_source(t.root(), false);
    assert_eq!(
        item_related_files(&src, "2026-01-01-a").paths,
        ["x/y.sh", "a.md", "rd-workflow/scripts/self_test.sh.bak"]
    );
    assert_eq!(item_related_files(&src, "2026-01-01-none"), Related::default());
}

/// 셸 정본(`_fr_related_files.sh`)과 같은 규칙인지는 test_fr_related_files_existence.sh 가 같은 표로 봅니다.
#[test]
fn related_value_rule() {
    let table: [(&str, Option<&[&str]>); 14] = [
        ("", None),
        (" - ", None),
        ("src/A.swift, src/B.swift", Some(&["src/A.swift", "src/B.swift"])),
        ("`a/b.sh` 와 c/d.sh", Some(&["a/b.sh"])),
        ("a/(b)/[[c]]/[d]/+page@.svelte (e/f.ts:12-3).", Some(&["a/(b)/[[c]]/[d]/+page@.svelte", "e/f.ts"])),
        ("(a)/(b)/c.ts ./d/e.sh(fn), CLAUDE.md", Some(&["(a)/(b)/c.ts", "d/e.sh", "CLAUDE.md"])),
        ("/fr ../x/y.sh -z/w a/**/b.md 로그인 화면", Some(&[])),
        ("`_probe`, v1.2", Some(&[])),
        ("a/b.sh` c/d.sh", Some(&["a/b.sh", "c/d.sh"])),
        ("a/b.sh(`fn`), c/d.sh (`x y`) e/f.md(첫 g/h.md(REQ i", Some(&["a/b.sh", "c/d.sh", "e/f.md", "g/h.md"])),
        ("`App/My File.swift`, `Docs/a b/c - d (1).md:3`", Some(&["App/My File.swift", "Docs/a b/c - d (1).md"])),
        ("`a/b.sh c/d.sh` `x/y.sh --opt z` `docs/ e/f.md`", Some(&["a/b.sh", "c/d.sh", "x/y.sh", "docs/", "e/f.md"])),
        ("`My App/x.swift, b/c.sh` App/My File.swift", Some(&["My App/x.swift", "b/c.sh"])),
        ("App/My File.swift", Some(&["App/My", "File.swift"])),
    ];
    for (v, want) in table {
        assert_eq!(related_from_value(v).as_deref(), want, "{v}");
    }
}

const IDX: &str = "## 인덱스\n\n| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 관계 | 상세 |\n|---|---|---|---|---|---|---|---|\n| 2026-02-01 | a | 요약 | feature | validated | P1 | - | [상세](items/2026-02-01-a.md) |\n| 2026-02-01 | b | 요약 | feature | validated | P2 | - | [상세](items/2026-02-01-b.md) |\n";

fn seed_pick(t: &Tmp) {
    let d = t.mk_items();
    put(&d, "2026-02-01-a.md", "# a\n- status: validated\n- related files: `a/1`\n");
    put(&d, "2026-02-01-b.md", "# b\n- status: validated\n- related files: `b/1`\n");
    std::fs::write(t.0.join("rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"), IDX).unwrap();
}

struct CwdGuard(PathBuf);

impl Drop for CwdGuard {
    fn drop(&mut self) {
        let _ = std::env::set_current_dir(&self.0);
    }
}

#[test]
fn io_pick_root_default() {
    let t = Tmp::new("rootdef");
    let real = std::fs::canonicalize(&t.0).unwrap();
    let link = t.0.join("link");
    std::os::unix::fs::symlink(&real, &link).unwrap();
    let _g = CwdGuard(std::env::current_dir().unwrap());
    std::env::set_current_dir(&link).unwrap();
    let (rc, out, err) = run("pick", &[], br#"{"mode":"headless","root":null}"#);
    let want = format!(
        "fr_relations.sh: items 디렉터리 없음: {}/rd-workflow-workspace/backlog/items\npick.sh: candidates 실행 불가 (rc 2)\n",
        real.display()
    );
    assert_eq!((rc, out.len()), (3, 0));
    assert_eq!(String::from_utf8(err).unwrap(), want);
}

#[test]
fn io_pick_input_65() {
    let t = Tmp::new("pick65");
    seed_pick(&t);
    let r = t.root();
    let bad = [
        format!(r#"{{"mode":"both","root":"{r}"}}"#),
        format!(r#"{{"root":"{r}"}}"#),
        format!(r#"{{"mode":5,"root":"{r}"}}"#),
        format!(r#"{{"mode":"headless","root":"{r}","max_streams":"3"}}"#),
        format!(r#"{{"mode":"headless","root":"{r}","max_streams":1.5}}"#),
        format!(r#"{{"mode":"headless","root":"{r}","max_streams":-1}}"#),
        format!(r#"{{"mode":"headless","root":"{r}","fr_branches":["refs/heads/fr/a"]}}"#),
        format!(r#"{{"mode":"headless","root":"{r}","active":5}}"#),
        format!(r#"{{"mode":"headless","root":"{r}","slugs":5}}"#),
        format!(r#"{{"mode":"headless","root":"{r}","exclude":"a\u0000"}}"#),
        format!(r#"{{"mode":"headless","root":5}}"#),
    ];
    for c in &bad {
        let (rc, out, _) = run("pick", &[], c.as_bytes());
        assert_eq!(rc, 65, "{c}");
        assert!(out.is_empty());
    }
    let ok = format!(r#"{{"mode":"headless","root":"{r}","max_streams":0,"fr_branches":"refs/heads/fr/a\n","exclude":null}}"#);
    let (rc, out, _) = run("pick", &[], ok.as_bytes());
    assert_eq!(rc, 0);
    assert_eq!(String::from_utf8(out).unwrap(), "order\t2026-02-01-a\tready\norder\t2026-02-01-b\tready\n");
}

#[test]
fn io_pick_wiring() {
    let t = Tmp::new("pickwire");
    seed_pick(&t);
    let r = t.root();
    // active 경로가 main_checkout 보다 먼저, 둘 다 없으면 상태 폴더 오류.
    let none = format!(r#"{{"mode":"interactive","root":"{r}"}}"#);
    let (rc, out, err) = run("pick", &[], none.as_bytes());
    assert_eq!((rc, out.len()), (3, 0));
    assert_eq!(
        String::from_utf8(err).unwrap(),
        "pick.sh: 상태 폴더를 찾지 못했습니다 — git worktree list 실패. --active 로 지정하십시오\n"
    );
    // main_checkout 아래 active.tsv, 파일이 없으면 빈 감시 목록.
    let mc = Tmp::new("pickmc");
    let via_mc = format!(r#"{{"mode":"interactive","root":"{r}","main_checkout":"{}"}}"#, mc.root());
    let (rc, out, _) = run("pick", &[], via_mc.as_bytes());
    assert_eq!(rc, 0);
    assert_eq!(String::from_utf8(out).unwrap(), "stream\t1\t2026-02-01-a\ta/1\nstream\t2\t2026-02-01-b\tb/1\n");
    let fr = mc.0.join("rd-workflow-workspace/.lifecycle/fr-do");
    std::fs::create_dir_all(&fr).unwrap();
    std::fs::write(fr.join("active.tsv"), "s1\tz/1\t2026-02-01-a\n").unwrap();
    let br = r#","fr_branches":"refs/heads/fr/s1\n""#;
    let with_row = format!(r#"{{"mode":"interactive","root":"{r}","main_checkout":"{}"{br}}}"#, mc.root());
    let (rc, out, _) = run("pick", &[], with_row.as_bytes());
    assert_eq!(rc, 0);
    assert_eq!(String::from_utf8(out).unwrap(), "stream\t1\t2026-02-01-b\tb/1\nhold\t2026-02-01-a\t실행 중 줄기 s1 의 FR\n");
    // workflow.json 의 상한이 max_streams 가 null 일 때 쓰임: 줄기 하나가 이미 실행 중이라 남는 자리 없음.
    let wf = t.0.join("rd-workflow/config");
    std::fs::create_dir_all(&wf).unwrap();
    std::fs::write(wf.join("workflow.json"), "{\"fr_do_max_streams\": 1}\n").unwrap();
    let (rc, out, _) = run("pick", &[], with_row.as_bytes());
    assert_eq!(rc, 0);
    assert_eq!(
        String::from_utf8(out).unwrap(),
        "hold\t2026-02-01-a\t실행 중 줄기 s1 의 FR\nhold\t2026-02-01-b\t동시 줄기 상한 1\n"
    );
    // active 와 main_checkout 이 둘 다 있으면 active 경로가 먼저 쓰임(main_checkout 쪽 줄은 무시).
    let own_active = t.0.join("own-active.tsv");
    std::fs::write(&own_active, "s2\tz/2\t2026-02-01-b\n").unwrap();
    let br2 = r#","fr_branches":"refs/heads/fr/s1\nrefs/heads/fr/s2\n""#;
    let both = format!(
        r#"{{"mode":"interactive","root":"{r}","max_streams":4,"active":"{}","main_checkout":"{}"{br2}}}"#,
        own_active.display(),
        mc.root()
    );
    let (rc, out, _) = run("pick", &[], both.as_bytes());
    assert_eq!(rc, 0);
    assert_eq!(String::from_utf8(out).unwrap(), "stream\t1\t2026-02-01-a\ta/1\nhold\t2026-02-01-b\t실행 중 줄기 s2 의 FR\n");
    // 대화형이 아니면 active 는 읽지 않음: 같은 파일을 줘도 b 가 실행 중으로 빠지지 않고 order 로 나옴.
    let head = format!(r#"{{"mode":"headless","root":"{r}","active":"{}"{br2}}}"#, own_active.display());
    let (rc, out, _) = run("pick", &[], head.as_bytes());
    assert_eq!(rc, 0);
    assert_eq!(String::from_utf8(out).unwrap(), "order\t2026-02-01-a\tready\norder\t2026-02-01-b\tready\n");
}
