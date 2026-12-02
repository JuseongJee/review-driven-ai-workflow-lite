//! rd-commit-scan: 셸 명령 문자열에서 git commit 호출의 대상 위치를 판정합니다.
//! 명령 `scan` 은 stdin 에서 사실 JSON 한 줄과 명령 원문을 읽어 셸 대입문으로 답합니다(spec D2·D3).
//! 명령 `form` 은 같은 입력으로 커밋 대상이 index 와 달라질 수 있는 형태인지 답합니다(hook-gate-speed spec D2).

mod form;
mod lex;
mod scan;
mod tokens;

#[cfg(test)]
mod form_table;
#[cfg(test)]
mod io_tests;
#[cfg(test)]
mod scan_table;
#[cfg(test)]
mod tokens_table;

use rd_core_common::{parse_json, EXIT_DATAERR, EXIT_FALSE, EXIT_OK, EXIT_USAGE};
use scan::{scan, OsResolver, Resolver};
use serde_json::Value;
use std::io::{Read, Write};

const ABI: u32 = 1;

/// 값을 셸 홑따옴표로 인용합니다. 값 안의 `'` 는 `'\''` 로 씁니다. 바이트열이라 UTF-8 이 아니어도 됩니다.
fn shell_quote_bytes(v: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(v.len() + 2);
    out.push(b'\'');
    for &b in v {
        if b == b'\'' {
            out.extend_from_slice(b"'\\''");
        } else {
            out.push(b);
        }
    }
    out.push(b'\'');
    out
}

fn assign(out: &mut Vec<u8>, name: &str, value: &[u8]) {
    out.extend_from_slice(name.as_bytes());
    out.push(b'=');
    out.extend_from_slice(&shell_quote_bytes(value));
    out.push(b'\n');
}

/// 입력(첫 줄 사실 JSON, 개행, 명령 원문)을 나눕니다. 반환은 `(start_dir, cdpath 가 있는지, 명령 원문)` 입니다.
fn parse_input(input: &[u8]) -> Result<(Vec<u8>, bool, &[u8]), String> {
    let nl = input
        .iter()
        .position(|&b| b == b'\n')
        .ok_or("입력에 개행이 없습니다(첫 줄 사실 JSON 뒤에 개행이 필요합니다)")?;
    let (head, command) = (&input[..nl], &input[nl + 1..]);
    let root = parse_json(head)?;
    let obj = root.as_object().ok_or("첫 줄 JSON 의 최상위 값이 객체가 아닙니다")?;
    let start_dir = match obj.get("start_dir") {
        Some(Value::String(s)) => s.as_bytes().to_vec(),
        _ => return Err("start_dir 가 문자열이 아닙니다".to_string()),
    };
    let cdpath = match obj.get("cdpath") {
        None | Some(Value::Null) => Vec::new(),
        Some(Value::String(s)) => s.as_bytes().to_vec(),
        Some(_) => return Err("cdpath 가 문자열이나 null 이 아닙니다".to_string()),
    };
    if start_dir.contains(&0) || cdpath.contains(&0) || command.contains(&0) {
        return Err("start_dir·cdpath·명령 원문에 NUL 문자가 있습니다".to_string());
    }
    Ok((start_dir, !cdpath.is_empty(), command))
}

/// `scan` 처리부. 입력 바이트열을 받아 `(종료 코드, stdout 바이트)` 를 돌려줍니다. 오류는 stderr 에 한 줄 씁니다.
fn run_scan(input: &[u8], resolver: &dyn Resolver) -> (i32, Vec<u8>) {
    let (start_dir, cdpath_set, command) = match parse_input(input) {
        Ok(v) => v,
        Err(msg) => {
            eprintln!("{msg}");
            return (EXIT_DATAERR, Vec::new());
        }
    };
    let Some(result) = scan(command, &start_dir, cdpath_set, resolver) else {
        return (EXIT_FALSE, Vec::new());
    };
    let mut out = Vec::new();
    assign(&mut out, "_cs_gate", if result.gate { b"1" } else { b"0" });
    assign(&mut out, "_cs_uncertain", if result.uncertain { b"1" } else { b"0" });
    assign(&mut out, "_cs_ncand", result.candidates.len().to_string().as_bytes());
    for (i, c) in result.candidates.iter().enumerate() {
        assign(&mut out, &format!("_cs_cand_{}", i + 1), c);
    }
    let paths = if result.gate && result.uncertain { tokens::abs_path_tokens(command) } else { Vec::new() };
    assign(&mut out, "_cs_npath", paths.len().to_string().as_bytes());
    for (i, p) in paths.iter().enumerate() {
        assign(&mut out, &format!("_cs_path_{}", i + 1), p);
    }
    (EXIT_OK, out)
}

/// `form` 처리부. `scan` 과 같은 입력을 받고 `start_dir`·`cdpath` 는 판정에 쓰지 않습니다.
fn run_form(input: &[u8]) -> (i32, Vec<u8>) {
    let (_, _, command) = match parse_input(input) {
        Ok(v) => v,
        Err(msg) => {
            eprintln!("{msg}");
            return (EXIT_DATAERR, Vec::new());
        }
    };
    let Some(f) = form::form(command) else {
        return (EXIT_FALSE, Vec::new());
    };
    let mut out = Vec::new();
    assign(&mut out, "_cs_form", if f.alter { b"1" } else { b"0" });
    assign(&mut out, "_cs_form_why", f.why.as_bytes());
    assign(&mut out, "_cs_form_tok", &f.tok);
    (EXIT_OK, out)
}

/// 명령 처리부. 사용법 검사를 입력을 읽기 전에 해서, 잘못된 호출이 stdin 을 기다리지 않게 합니다.
fn dispatch_with(name: &str, args: &[String], input: &mut dyn Read) -> i32 {
    if name != "scan" && name != "form" {
        eprintln!("모르는 명령입니다: {name}");
        return EXIT_USAGE;
    }
    if !args.is_empty() {
        eprintln!("사용법: rd-commit-scan --abi {ABI} {name} (인자 없음, stdin 으로 입력)");
        return EXIT_USAGE;
    }
    let mut buf = Vec::new();
    let _ = input.read_to_end(&mut buf);
    let (code, out) = if name == "form" { run_form(&buf) } else { run_scan(&buf, &OsResolver) };
    if code == EXIT_OK {
        if let Err(e) = std::io::stdout().write_all(&out) {
            eprintln!("출력하지 못했습니다: {e}");
            return EXIT_FALSE;
        }
    }
    code
}

fn dispatch(name: &str, args: &[String]) -> i32 {
    dispatch_with(name, args, &mut std::io::stdin())
}

fn main() {
    std::process::exit(rd_core_common::run("rd-commit-scan", ABI, option_env!("RD_CORE_SRC_HASH"), dispatch));
}
