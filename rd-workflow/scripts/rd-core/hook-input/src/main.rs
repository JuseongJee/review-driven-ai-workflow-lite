//! rd-hook-input: hook 입력 JSON 을 읽어 셸용 변수 줄이나 값 하나로 돌려줍니다.

use rd_core_common::{get_keys, get_path, parse_json, shell_quote, EXIT_DATAERR, EXIT_FALSE, EXIT_OK, EXIT_USAGE};
use serde_json::Value;
use std::io::{Read, Write};

const ABI: u32 = 2;

fn str_at<'a>(root: &'a Value, path: &str) -> &'a str {
    get_path(root, path).and_then(Value::as_str).unwrap_or("")
}

/// JSON 을 읽고 최상위가 객체인지 확인합니다. 아니면 입력 오류(65)입니다. load·get·bool 이 같이 씁니다.
fn parse_object(input: &[u8]) -> Result<Value, String> {
    let root = parse_json(input)?;
    if !root.is_object() {
        return Err("최상위 값이 객체가 아닙니다".to_string());
    }
    Ok(root)
}

/// Codex 의 apply_patch 원문에서 대상 경로를 순서대로 모읍니다(Add·Update·Delete·Move to).
fn patch_paths(patch: &str) -> Vec<&str> {
    const MARKS: [&str; 4] = ["*** Add File: ", "*** Update File: ", "*** Delete File: ", "*** Move to: "];
    patch
        .lines()
        .filter_map(|line| MARKS.iter().find_map(|m| line.strip_prefix(m)))
        .map(str::trim_end)
        .filter(|p| !p.is_empty())
        .collect()
}

fn load_lines(input: &[u8]) -> Result<String, String> {
    let root = parse_object(input)?;
    let agent = ["agent_type", "agent_id"]
        .iter()
        .map(|k| str_at(&root, k))
        .find(|s| !s.is_empty())
        .unwrap_or("");
    // Codex 의 apply_patch 는 Claude 의 Edit 로 맞추고, 패치의 모든 경로를 file_paths(줄바꿈 목록)로 냅니다.
    let raw_tool = str_at(&root, "tool_name");
    let command = str_at(&root, "tool_input.command");
    let mut file_path = str_at(&root, "tool_input.file_path");
    let (tool_name, file_paths) = if raw_tool == "apply_patch" {
        let paths = patch_paths(command);
        if file_path.is_empty() {
            file_path = paths.first().copied().unwrap_or("");
        }
        ("Edit", paths.join("\n"))
    } else {
        (raw_tool, file_path.to_string())
    };
    let fields: [(&str, &str); 10] = [
        ("agent", agent),
        ("cwd", str_at(&root, "cwd")),
        ("tool_name", tool_name),
        ("session_id", str_at(&root, "session_id")),
        ("command", command),
        ("file_path", file_path),
        ("file_paths", &file_paths),
        ("model", str_at(&root, "tool_input.model")),
        ("effort", str_at(&root, "tool_input.effort")),
        (
            "run_in_background",
            if get_path(&root, "tool_input.run_in_background") == Some(&Value::Bool(true)) {
                "1"
            } else {
                "0"
            },
        ),
    ];
    let mut out = String::new();
    for (name, value) in fields {
        if value.contains('\0') {
            return Err(format!("{name} 값에 NUL 문자가 있습니다"));
        }
        out.push_str(&format!("_hi_{name}={}\n", shell_quote(value)));
    }
    Ok(out)
}

/// get·bool 의 경로 인자: 하나면 점 경로, 둘 이상이면 인자 하나가 키 하나(키 안의 점은 나누지 않음).
fn lookup<'a>(root: &'a Value, path: &[&str]) -> Option<&'a Value> {
    match path {
        [one] => get_path(root, one),
        keys => get_keys(root, keys),
    }
}

/// get 이 내는 값: 문자열은 그대로, 숫자는 JSON 표기, `true` 는 `true`. false·null·객체·배열은 값 없음(1).
/// 이관 전 셸의 jq `-r '... // empty'` 가 스칼라에 낸 값과 맞춥니다(소수·큰 수의 표기는 다를 수 있습니다).
fn scalar_text(v: &Value) -> Result<Option<String>, String> {
    match v {
        Value::String(s) if s.contains('\0') => Err("값에 NUL 문자가 있습니다".to_string()),
        Value::String(s) => Ok(Some(s.clone())),
        Value::Number(n) => Ok(Some(n.to_string())),
        Value::Bool(true) => Ok(Some("true".to_string())),
        _ => Ok(None),
    }
}

fn get_string(input: &[u8], path: &[&str]) -> Result<Option<String>, String> {
    let root = parse_object(input)?;
    match lookup(&root, path) {
        Some(v) => scalar_text(v),
        None => Ok(None),
    }
}

fn is_true(input: &[u8], path: &[&str]) -> Result<bool, String> {
    let root = parse_object(input)?;
    match lookup(&root, path) {
        Some(Value::String(s)) if s.contains('\0') => Err("값에 NUL 문자가 있습니다".to_string()),
        v => Ok(v == Some(&Value::Bool(true))),
    }
}

fn read_stdin() -> Vec<u8> {
    let mut buf = Vec::new();
    let _ = std::io::stdin().read_to_end(&mut buf);
    buf
}

fn emit(text: &str) -> i32 {
    match std::io::stdout().write_all(text.as_bytes()) {
        Ok(()) => EXIT_OK,
        Err(e) => {
            eprintln!("출력하지 못했습니다: {e}");
            EXIT_FALSE
        }
    }
}

fn dispatch(name: &str, args: &[String]) -> i32 {
    match name {
        "load" => match load_lines(&read_stdin()) {
            Ok(text) => emit(&text),
            Err(msg) => {
                eprintln!("{msg}");
                EXIT_DATAERR
            }
        },
        "get" | "bool" => {
            if args.is_empty() {
                eprintln!("사용법: rd-hook-input --abi {ABI} {name} <점 경로> | <키> <키>...");
                return EXIT_USAGE;
            }
            let path: Vec<&str> = args.iter().map(String::as_str).collect();
            let input = read_stdin();
            if name == "get" {
                match get_string(&input, &path) {
                    Ok(Some(s)) => emit(&s),
                    Ok(None) => EXIT_FALSE,
                    Err(msg) => {
                        eprintln!("{msg}");
                        EXIT_DATAERR
                    }
                }
            } else {
                match is_true(&input, &path) {
                    Ok(true) => EXIT_OK,
                    Ok(false) => EXIT_FALSE,
                    Err(msg) => {
                        eprintln!("{msg}");
                        EXIT_DATAERR
                    }
                }
            }
        }
        _ => {
            eprintln!("모르는 명령입니다: {name}");
            EXIT_USAGE
        }
    }
}

fn main() {
    std::process::exit(rd_core_common::run(
        "rd-hook-input",
        ABI,
        option_env!("RD_CORE_SRC_HASH"),
        dispatch,
    ));
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ok(s: &str) -> String {
        load_lines(s.as_bytes()).unwrap()
    }

    #[test]
    fn load_all_fields() {
        let s = r#"{"agent_type":"t","cwd":"/w","tool_name":"Edit","session_id":"s","tool_input":{"command":"c","file_path":"/f","model":"m","effort":"e","run_in_background":true}}"#;
        assert_eq!(
            ok(s),
            "_hi_agent='t'\n_hi_cwd='/w'\n_hi_tool_name='Edit'\n_hi_session_id='s'\n_hi_command='c'\n_hi_file_path='/f'\n_hi_file_paths='/f'\n_hi_model='m'\n_hi_effort='e'\n_hi_run_in_background='1'\n"
        );
    }

    #[test]
    fn load_codex_shell_unchanged() {
        let out = ok(r#"{"tool_name":"Bash","tool_input":{"command":"git status"}}"#);
        assert!(out.contains("_hi_tool_name='Bash'\n"));
        assert!(out.contains("_hi_command='git status'\n"));
        assert!(out.contains("_hi_file_paths=''\n"));
    }

    #[test]
    fn load_codex_apply_patch() {
        let patch = "*** Begin Patch\n*** Add File: a.txt\n+hi\n*** Update File: b/c.rs\n*** Move to: d.rs\n*** Delete File: e.txt\n*** End Patch";
        let input = format!(r#"{{"tool_name":"apply_patch","tool_input":{{"command":{}}}}}"#, serde_json::to_string(patch).unwrap());
        let out = ok(&input);
        assert!(out.contains("_hi_tool_name='Edit'\n"));
        assert!(out.contains("_hi_file_path='a.txt'\n"));
        assert!(out.contains("_hi_file_paths='a.txt\nb/c.rs\nd.rs\ne.txt'\n"));
    }

    #[test]
    fn load_agent_first_non_empty() {
        assert!(ok(r#"{"agent_type":"","agent_id":"a1"}"#).contains("_hi_agent='a1'\n"));
    }

    #[test]
    fn load_agent_top_level_only() {
        assert!(ok(r#"{"tool_input":{"agent_type":"t"}}"#).contains("_hi_agent=''\n"));
    }

    #[test]
    fn load_non_string_empty() {
        let out = ok(r#"{"cwd":5,"tool_input":{"command":null,"model":true,"run_in_background":"true"}}"#);
        assert!(out.contains("_hi_cwd=''\n"));
        assert!(out.contains("_hi_command=''\n"));
        assert!(out.contains("_hi_model=''\n"));
        assert!(out.contains("_hi_run_in_background='0'\n"));
    }

    #[test]
    fn load_escapes() {
        let out = ok(r#"{"tool_input":{"file_path":"a\"b\\c_\nd"}}"#);
        assert!(out.contains("_hi_file_path='a\"b\\c_\nd'\n"));
    }

    #[test]
    fn load_surrogate_pair() {
        let out = ok(r#"{"cwd":"😀"}"#);
        assert!(out.contains("_hi_cwd='😀'\n"));
    }

    #[test]
    fn load_lone_surrogates() {
        assert!(load_lines(br#"{"content":"\udc00"}"#).is_err());
        assert!(load_lines(br#"{"content":"\ud800x"}"#).is_err());
    }

    #[test]
    fn load_nul() {
        assert!(load_lines(br#"{"tool_input":{"command":"a\u0000b"}}"#).is_err());
        assert!(load_lines(br#"{"tool_input":{"content":"a\u0000b"}}"#).is_ok());
    }

    #[test]
    fn load_invalid_json() {
        for bad in [&b"{"[..], &b"{\"a\":1}garbage"[..], &b"[1]"[..], &b""[..]] {
            assert!(load_lines(bad).is_err(), "{:?}", String::from_utf8_lossy(bad));
        }
    }

    #[test]
    fn load_duplicate_key_last_wins() {
        let out = ok(r#"{"tool_input":{"run_in_background":true,"run_in_background":false}}"#);
        assert!(out.contains("_hi_run_in_background='0'\n"));
    }

    #[test]
    fn get_and_bool() {
        let s = br#"{"tool_input":{"file_path":"/f","n":3,"run_in_background":true}}"#;
        assert_eq!(get_string(s, &["tool_input.file_path"]), Ok(Some("/f".to_string())));
        assert_eq!(get_string(s, &["tool_input.none"]), Ok(None));
        assert_eq!(get_string(s, &["tool_input.n"]), Ok(Some("3".to_string())));
        assert_eq!(is_true(s, &["tool_input.run_in_background"]), Ok(true));
        assert_eq!(
            is_true(br#"{"tool_input":{"run_in_background":"true"}}"#, &["tool_input.run_in_background"]),
            Ok(false)
        );
    }

    #[test]
    fn get_and_bool_input_errors() {
        for bad in [&b"[]"[..], &b"\"s\""[..], &b"{"[..]] {
            let shown = String::from_utf8_lossy(bad);
            assert!(get_string(bad, &["x"]).is_err(), "get {shown}");
            assert!(is_true(bad, &["x"]).is_err(), "bool {shown}");
        }
        let nul = br#"{"x":"a\u0000b"}"#;
        assert!(get_string(nul, &["x"]).is_err());
        assert!(is_true(nul, &["x"]).is_err());
    }

    #[test]
    fn get_scalars() {
        let s = br#"{"t":{"i":10,"neg":-3,"f":1.5,"yes":true,"no":false,"nil":null,"obj":{"k":1},"arr":[1]}}"#;
        for (k, want) in [("t.i", "10"), ("t.neg", "-3"), ("t.f", "1.5"), ("t.yes", "true")] {
            assert_eq!(get_string(s, &[k]), Ok(Some(want.to_string())), "{k}");
        }
        for k in ["t.no", "t.nil", "t.obj", "t.arr"] {
            assert_eq!(get_string(s, &[k]), Ok(None), "{k}");
        }
    }

    #[test]
    fn get_and_bool_literal_keys() {
        let s = br#"{"tool_input":{"checks.enabled":true,"checks":{"enabled":false},"a.b":"direct","a":{"b":"nested"}}}"#;
        assert_eq!(is_true(s, &["tool_input", "checks.enabled"]), Ok(true));
        assert_eq!(is_true(s, &["tool_input.checks.enabled"]), Ok(false));
        assert_eq!(get_string(s, &["tool_input", "a.b"]), Ok(Some("direct".to_string())));
        assert_eq!(get_string(s, &["tool_input.a.b"]), Ok(Some("nested".to_string())));
    }
}
