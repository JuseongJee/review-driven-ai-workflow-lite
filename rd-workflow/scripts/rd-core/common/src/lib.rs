//! rd-core 바이너리 공용 라이브러리: 인자 해석, 버전 줄, 셸 인용, JSON 읽기.

pub const EXIT_OK: i32 = 0;
pub const EXIT_FALSE: i32 = 1;
pub const EXIT_USAGE: i32 = 64;
pub const EXIT_DATAERR: i32 = 65;
pub const EXIT_ABI: i32 = 78;

#[derive(Debug, PartialEq, Eq)]
pub enum Invocation {
    Version,
    Check,
    Command { name: String, args: Vec<String> },
}

fn usage(bin: &str) -> (i32, String) {
    (
        EXIT_USAGE,
        format!("사용법: {bin} --version | {bin} --abi <번호> <명령> [인자...]"),
    )
}

/// `args` 는 프로그램 이름을 뺀 인자입니다.
pub fn parse_args(bin: &str, abi: u32, args: &[String]) -> Result<Invocation, (i32, String)> {
    if args.len() == 1 && args[0] == "--version" {
        return Ok(Invocation::Version);
    }
    if args.len() < 3 || args[0] != "--abi" {
        return Err(usage(bin));
    }
    let given: u32 = match args[1].parse() {
        Ok(n) => n,
        Err(_) => return Err(usage(bin)),
    };
    if given != abi {
        return Err((
            EXIT_ABI,
            format!(
                "{bin} 규약 번호가 맞지 않습니다 (바이너리 {abi}, 스크립트 {given}). 템플릿 sync 를 다시 하십시오."
            ),
        ));
    }
    if args[2] == "check" {
        return Ok(Invocation::Check);
    }
    Ok(Invocation::Command {
        name: args[2].clone(),
        args: args[3..].to_vec(),
    })
}

pub fn version_line(bin: &str, abi: u32, src_hash: Option<&str>) -> String {
    format!("{bin} abi={abi} src={}", src_hash.unwrap_or("unbuilt"))
}

pub fn shell_quote(value: &str) -> String {
    format!("'{}'", value.replace('\'', "'\\''"))
}

pub fn parse_json(bytes: &[u8]) -> Result<serde_json::Value, String> {
    serde_json::from_slice(bytes).map_err(|e| format!("JSON 을 읽지 못했습니다: {e}"))
}

/// 점 경로(`tool_input.file_path`)로 객체 키를 따라갑니다.
pub fn get_path<'a>(root: &'a serde_json::Value, dotted: &str) -> Option<&'a serde_json::Value> {
    if dotted.is_empty() {
        return None;
    }
    let keys: Vec<&str> = dotted.split('.').collect();
    get_keys(root, &keys)
}

/// 키를 하나씩 따라갑니다. 키 안의 점은 나누지 않습니다(`["tool_input", "a.b"]` 는 `tool_input` 아래의 `a.b` 키).
pub fn get_keys<'a>(root: &'a serde_json::Value, keys: &[&str]) -> Option<&'a serde_json::Value> {
    if keys.is_empty() {
        return None;
    }
    let mut cur = root;
    for key in keys {
        cur = cur.as_object()?.get(*key)?;
    }
    Some(cur)
}

pub fn run(
    bin: &str,
    abi: u32,
    src_hash: Option<&str>,
    handler: fn(&str, &[String]) -> i32,
) -> i32 {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match parse_args(bin, abi, &args) {
        Ok(Invocation::Version) => {
            println!("{}", version_line(bin, abi, src_hash));
            EXIT_OK
        }
        Ok(Invocation::Check) => EXIT_OK,
        Ok(Invocation::Command { name, args }) => handler(&name, &args),
        Err((code, msg)) => {
            eprintln!("{msg}");
            code
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn v(a: &[&str]) -> Vec<String> {
        a.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn parse_args_version() {
        assert_eq!(parse_args("rd-hook-input", 1, &v(&["--version"])), Ok(Invocation::Version));
    }

    #[test]
    fn parse_args_command() {
        assert_eq!(
            parse_args("rd-hook-input", 1, &v(&["--abi", "1", "load"])),
            Ok(Invocation::Command { name: "load".into(), args: vec![] })
        );
        assert_eq!(
            parse_args("rd-hook-input", 1, &v(&["--abi", "1", "get", "a.b"])),
            Ok(Invocation::Command { name: "get".into(), args: v(&["a.b"]) })
        );
    }

    #[test]
    fn parse_args_check() {
        assert_eq!(parse_args("rd-hook-input", 1, &v(&["--abi", "1", "check"])), Ok(Invocation::Check));
    }

    #[test]
    fn parse_args_usage() {
        for a in [v(&[]), v(&["load"]), v(&["--abi", "x", "load"]), v(&["--abi", "1"])] {
            let r = parse_args("rd-hook-input", 1, &a);
            assert_eq!(r.unwrap_err().0, 64, "{a:?}");
        }
    }

    #[test]
    fn parse_args_abi_mismatch() {
        assert_eq!(
            parse_args("rd-hook-input", 1, &v(&["--abi", "2", "load"])),
            Err((
                78,
                "rd-hook-input 규약 번호가 맞지 않습니다 (바이너리 1, 스크립트 2). 템플릿 sync 를 다시 하십시오.".to_string()
            ))
        );
    }

    #[test]
    fn version_line_format() {
        assert_eq!(version_line("rd-hook-input", 1, Some("ab12")), "rd-hook-input abi=1 src=ab12");
        assert_eq!(version_line("rd-hook-input", 1, None), "rd-hook-input abi=1 src=unbuilt");
    }

    #[test]
    fn shell_quote_cases() {
        assert_eq!(shell_quote(""), "''");
        assert_eq!(shell_quote("a'b"), "'a'\\''b'");
        assert_eq!(shell_quote("$(x)\n`y`\\"), "'$(x)\n`y`\\'");
    }

    #[test]
    fn get_path_cases() {
        let root = json!({"a": {"b": "c"}});
        assert_eq!(get_path(&root, "a.b"), Some(&json!("c")));
        assert_eq!(get_path(&root, "a.x"), None);
        assert_eq!(get_path(&root, "a.b.c"), None);
        assert_eq!(get_path(&root, ""), None);
    }

    #[test]
    fn get_keys_literal_dots() {
        let root = json!({"t": {"a.b": true, "a": {"b": false}}});
        assert_eq!(get_keys(&root, &["t", "a.b"]), Some(&json!(true)));
        assert_eq!(get_keys(&root, &["t", "a", "b"]), Some(&json!(false)));
        assert_eq!(get_path(&root, "t.a.b"), Some(&json!(false)));
        assert_eq!(get_keys(&root, &[]), None);
    }
}
