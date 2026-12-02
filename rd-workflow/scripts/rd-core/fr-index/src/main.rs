//! rd-fr-index: FR 상세·인덱스를 읽어 관계를 판정하고 `/fr do` 의 줄기를 고릅니다.
//! 명령 `readiness`·`validate`·`candidates`·`auto-pick` 은 stdin 의 JSON 하나(`root`, `slugs`), `pick` 은 JSON 하나(spec D2)를 읽고
//! 계산이 끝난 뒤 stdout·stderr 를 한 번에 씁니다(spec D2·D3).
//! 종료 코드: 0 결과, 1 validate 위반, 3 판정 불가(이관 전 rc 2 의 출력과 같음), 64 사용법, 65 입력 JSON, 74 쓰기 실패, 78 규약 번호.

mod commands;
mod index;
mod items;
mod load;
mod pick;
mod relations;

#[cfg(test)]
mod io_tests;
#[cfg(test)]
mod pick_table;
#[cfg(test)]
mod relations_table;

use commands::{run_relations, Output, Relation};
use load::load_source;
use pick::{pick, ActiveRows, PickInput};
use rd_core_common::{parse_json, EXIT_DATAERR, EXIT_OK, EXIT_USAGE};
use serde_json::{Map, Value};
use std::io::{Read, Write};

const ABI: u32 = 1;
const EXIT_IOERR: i32 = 74;

enum Cmd {
    Relation(Relation),
    Pick,
}

/// 명령 이름 검사는 여기 한 곳에서 합니다.
fn parse_cmd(name: &str) -> Option<Cmd> {
    if name == "pick" {
        return Some(Cmd::Pick);
    }
    Relation::parse(name).map(Cmd::Relation)
}

fn opt_str(obj: &Map<String, Value>, key: &str) -> Result<Option<String>, String> {
    match obj.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) if s.contains('\0') => Err(format!("{key} 에 NUL 문자가 있습니다")),
        Some(Value::String(s)) => Ok(Some(s.clone())),
        Some(_) => Err(format!("{key} 가 문자열이나 null 이 아닙니다")),
    }
}

fn req_str(obj: &Map<String, Value>, key: &str) -> Result<String, String> {
    opt_str(obj, key)?.ok_or_else(|| format!("{key} 가 문자열이 아닙니다"))
}

fn parse_object(buf: &[u8]) -> Result<Map<String, Value>, String> {
    match parse_json(buf)? {
        Value::Object(m) => Ok(m),
        _ => Err("최상위 값이 객체가 아닙니다".to_string()),
    }
}

struct Input {
    root: String,
    slugs: Option<String>,
}

fn parse_input(buf: &[u8]) -> Result<Input, String> {
    let obj = parse_object(buf)?;
    Ok(Input { root: req_str(&obj, "root")?, slugs: opt_str(&obj, "slugs")? })
}

/// `pick` 입력(spec D2). 파일을 읽는 일(`active.tsv`, `workflow.json`)은 `run_pick` 이 합니다.
struct PickArgs {
    root: String,
    interactive: bool,
    slugs: String,
    max_streams: Option<u64>,
    exclude: String,
    active: Option<String>,
    main_checkout: Option<String>,
    fr_branches: Option<Vec<Vec<u8>>>,
}

fn parse_pick_args(buf: &[u8]) -> Result<PickArgs, String> {
    let obj = parse_object(buf)?;
    let interactive = match req_str(&obj, "mode")?.as_str() {
        "interactive" => true,
        "headless" => false,
        other => return Err(format!("mode 가 interactive·headless 가 아닙니다: {other}")),
    };
    let max_streams = match obj.get("max_streams") {
        None | Some(Value::Null) => None,
        Some(Value::Number(n)) => Some(n.as_u64().ok_or("max_streams 가 0 이상 정수가 아닙니다")?),
        Some(_) => return Err("max_streams 가 수나 null 이 아닙니다".to_string()),
    };
    let root = match opt_str(&obj, "root")? {
        Some(r) => r,
        None => std::env::current_dir()
            .map_err(|e| format!("현재 폴더를 알 수 없습니다: {e}"))?
            .to_str()
            .ok_or("현재 폴더 경로가 UTF-8 이 아닙니다")?
            .to_string(),
    };
    let fr_branches = opt_str(&obj, "fr_branches")?
        .map(|s| s.split('\n').filter(|l| !l.is_empty()).map(|l| l.as_bytes().to_vec()).collect());
    Ok(PickArgs {
        root,
        interactive,
        slugs: opt_str(&obj, "slugs")?.unwrap_or_default(),
        max_streams,
        exclude: opt_str(&obj, "exclude")?.unwrap_or_default(),
        active: opt_str(&obj, "active")?,
        main_checkout: opt_str(&obj, "main_checkout")?,
        fr_branches,
    })
}

/// 파일이 없거나 못 읽으면 None 입니다.
fn read_opt(path: &str) -> Option<Vec<u8>> {
    std::fs::read(path).ok()
}

fn run_pick(a: PickArgs) -> Output {
    let src = load_source(&a.root, true);
    let active = if !a.interactive {
        ActiveRows::Rows(Vec::new())
    } else {
        let path = match (&a.active, &a.main_checkout) {
            (Some(p), _) => Some(p.clone()),
            (None, Some(m)) => Some(format!("{m}/rd-workflow-workspace/.lifecycle/fr-do/active.tsv")),
            (None, None) => None,
        };
        match path {
            Some(p) => ActiveRows::Rows(read_opt(&p).unwrap_or_default()),
            None => ActiveRows::Unknown,
        }
    };
    let workflow_json = match a.max_streams {
        None => read_opt(&format!("{}/rd-workflow/config/workflow.json", a.root)),
        Some(_) => None,
    };
    let inp = PickInput {
        interactive: a.interactive,
        slugs: a.slugs,
        max_streams: a.max_streams,
        exclude: a.exclude,
        active,
        fr_branches: a.fr_branches,
        workflow_json,
    };
    pick(&src, &inp)
}

/// 사용법 검사를 입력을 읽기 전에 해서, 잘못된 호출이 stdin 을 기다리지 않게 합니다.
fn dispatch_with(name: &str, args: &[String], input: &mut dyn Read, out: &mut dyn Write, err: &mut dyn Write) -> i32 {
    let Some(cmd) = parse_cmd(name) else {
        let _ = writeln!(err, "모르는 명령입니다: {name}");
        return EXIT_USAGE;
    };
    if !args.is_empty() {
        let _ = writeln!(err, "사용법: rd-fr-index --abi {ABI} {name} (인자 없음, stdin 으로 입력)");
        return EXIT_USAGE;
    }
    let mut buf = Vec::new();
    let _ = input.read_to_end(&mut buf);
    let parsed = match &cmd {
        Cmd::Relation(rel) => parse_input(&buf).map(|inp| {
            let src = load_source(&inp.root, *rel != Relation::Readiness);
            run_relations(*rel, &src, inp.slugs.as_deref())
        }),
        Cmd::Pick => parse_pick_args(&buf).map(run_pick),
    };
    let o = match parsed {
        Ok(o) => o,
        Err(msg) => {
            let _ = writeln!(err, "{msg}");
            return EXIT_DATAERR;
        }
    };
    if let Err(e) = out.write_all(&o.stdout).and_then(|_| out.flush()) {
        let _ = writeln!(err, "출력하지 못했습니다: {e}");
        return EXIT_IOERR;
    }
    let _ = err.write_all(&o.stderr);
    if o.code == 0 {
        EXIT_OK
    } else {
        o.code
    }
}

fn dispatch(name: &str, args: &[String]) -> i32 {
    dispatch_with(name, args, &mut std::io::stdin(), &mut std::io::stdout(), &mut std::io::stderr())
}

fn main() {
    std::process::exit(rd_core_common::run("rd-fr-index", ABI, option_env!("RD_CORE_SRC_HASH"), dispatch));
}
