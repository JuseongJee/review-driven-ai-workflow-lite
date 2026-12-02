//! 파일 읽기: 상세 폴더와 인덱스 파일을 메모리 값(`Source`)으로 만듭니다.
//! 판정 함수는 `Source` 만 받고 파일을 열지 않습니다(spec D2).

use std::os::unix::ffi::OsStrExt;
use std::path::PathBuf;

pub struct Source {
    pub root: String,
    /// (파일 이름, 내용)을 이름 바이트 순으로. `Err` 는 판정 불가 사유.
    pub items: Result<Vec<(Vec<u8>, Vec<u8>)>, String>,
    /// None 이면 파일 없음(또는 읽지 않음).
    pub index: Option<Vec<u8>>,
}

pub fn items_dir(root: &str) -> String {
    format!("{root}/rd-workflow-workspace/backlog/items")
}

pub fn index_path(root: &str) -> String {
    format!("{root}/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md")
}

/// 판정 대상 이름인지: `.md` 로 끝나고 `.` 로 시작하지 않으며 `README.md` 가 아님.
pub fn is_item_name(name: &[u8]) -> bool {
    name.ends_with(b".md") && !name.starts_with(b".") && name != b"README.md"
}

fn load_items(root: &str) -> Result<Vec<(Vec<u8>, Vec<u8>)>, String> {
    let dir = items_dir(root);
    let rd = match std::fs::read_dir(&dir) {
        Ok(rd) if std::fs::metadata(&dir).map(|m| m.is_dir()).unwrap_or(false) => rd,
        _ => return Err(format!("items 디렉터리 없음: {dir}")),
    };
    let mut names: Vec<Vec<u8>> = Vec::new();
    for ent in rd {
        let ent = ent.map_err(|e| format!("items 파싱 실행 오류: {dir}: {e}"))?;
        let name = ent.file_name().as_bytes().to_vec();
        if !is_item_name(&name) {
            continue;
        }
        // 깨진 심볼릭 링크처럼 존재하지 않는 항목은 건너뜁니다(이관 전 `[ -e ]`).
        if std::fs::metadata(ent.path()).is_err() {
            continue;
        }
        names.push(name);
    }
    names.sort();
    let mut out = Vec::with_capacity(names.len());
    for name in names {
        let mut path = PathBuf::from(&dir);
        path.push(std::ffi::OsStr::from_bytes(&name));
        match std::fs::read(&path) {
            Ok(content) => out.push((name, content)),
            Err(e) => {
                return Err(format!("items 파싱 실행 오류: {}: {e}", path.display()));
            }
        }
    }
    Ok(out)
}

pub fn load_source(root: &str, with_index: bool) -> Source {
    let items = load_items(root);
    let index = if with_index {
        let p = index_path(root);
        match std::fs::metadata(&p) {
            Ok(m) if m.is_file() => std::fs::read(&p).ok(),
            _ => None,
        }
    } else {
        None
    };
    Source { root: root.to_string(), items, index }
}
