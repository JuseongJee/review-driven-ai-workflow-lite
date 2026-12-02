//! rd-publish-action: 발행 큐 요청의 「다음 행동」 문구를 사실에서 정합니다.
//! 명령 `next` 는 stdin 에서 사실 JSON 하나를 읽어 문구를 개행 없이 stdout 에 씁니다(spec D2·D3).

mod action;

#[cfg(test)]
mod action_table;
#[cfg(test)]
mod io_tests;

use action::{next_action, Facts};
use rd_core_common::{parse_json, EXIT_DATAERR, EXIT_OK, EXIT_USAGE};
use serde_json::{Map, Value};
use std::io::{Read, Write};

const ABI: u32 = 1;
const EXIT_IOERR: i32 = 74;

fn opt_str(obj: &Map<String, Value>, key: &str) -> Result<Option<String>, String> {
    match obj.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) if s.contains('\0') => Err(format!("{key} 에 NUL 문자가 있습니다")),
        Some(Value::String(s)) => Ok(Some(s.clone())),
        Some(_) => Err(format!("{key} 가 문자열이나 null 이 아닙니다")),
    }
}

fn opt_bool(obj: &Map<String, Value>, key: &str) -> Result<Option<bool>, String> {
    match obj.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::Bool(b)) => Ok(Some(*b)),
        Some(_) => Err(format!("{key} 가 불이나 null 이 아닙니다")),
    }
}

fn req_str(obj: &Map<String, Value>, key: &str) -> Result<String, String> {
    match opt_str(obj, key)? {
        Some(s) => Ok(s),
        None => Err(format!("{key} 가 문자열이 아닙니다")),
    }
}

fn parse_facts(input: &[u8]) -> Result<Facts, String> {
    let root = parse_json(input)?;
    let obj = root.as_object().ok_or("최상위 값이 객체가 아닙니다")?;
    Ok(Facts {
        slug: req_str(obj, "slug")?,
        state: req_str(obj, "state")?,
        worktree: opt_str(obj, "worktree")?,
        fr_branch: opt_str(obj, "fr_branch")?,
        wt_gone: opt_bool(obj, "wt_gone")?,
        wt_title: opt_str(obj, "wt_title")?,
        wt_branch: opt_str(obj, "wt_branch")?,
        main_checkout: opt_str(obj, "main_checkout")?,
        blocking_registration: opt_str(obj, "blocking_registration")?,
        path_blocked: opt_bool(obj, "path_blocked")?,
    })
}

/// 사용법 검사를 입력을 읽기 전에 해서, 잘못된 호출이 stdin 을 기다리지 않게 합니다.
fn dispatch_with(name: &str, args: &[String], input: &mut dyn Read, out: &mut dyn Write) -> i32 {
    if name != "next" {
        eprintln!("모르는 명령입니다: {name}");
        return EXIT_USAGE;
    }
    if !args.is_empty() {
        eprintln!("사용법: rd-publish-action --abi {ABI} next (인자 없음, stdin 으로 입력)");
        return EXIT_USAGE;
    }
    let mut buf = Vec::new();
    let _ = input.read_to_end(&mut buf);
    let facts = match parse_facts(&buf) {
        Ok(f) => f,
        Err(msg) => {
            eprintln!("{msg}");
            return EXIT_DATAERR;
        }
    };
    let text = next_action(&facts);
    if let Err(e) = out.write_all(text.as_bytes()).and_then(|_| out.flush()) {
        eprintln!("출력하지 못했습니다: {e}");
        return EXIT_IOERR;
    }
    EXIT_OK
}

fn dispatch(name: &str, args: &[String]) -> i32 {
    dispatch_with(name, args, &mut std::io::stdin(), &mut std::io::stdout())
}

fn main() {
    std::process::exit(rd_core_common::run("rd-publish-action", ABI, option_env!("RD_CORE_SRC_HASH"), dispatch));
}
