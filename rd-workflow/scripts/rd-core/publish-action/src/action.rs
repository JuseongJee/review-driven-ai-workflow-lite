//! 다음 행동 문구 판정. 입출력이 없는 순수 함수입니다(spec D4).

use rd_core_common::shell_quote as q;

#[derive(Debug, Clone, Default)]
pub struct Facts {
    pub slug: String,
    pub state: String,
    pub worktree: Option<String>,
    pub fr_branch: Option<String>,
    pub wt_gone: Option<bool>,
    pub wt_title: Option<String>,
    pub wt_branch: Option<String>,
    pub main_checkout: Option<String>,
    pub blocking_registration: Option<String>,
    pub path_blocked: Option<bool>,
}

fn s(v: &Option<String>) -> &str {
    v.as_deref().unwrap_or("")
}

/// 있는 worktree 의 불일치 이유. 일치하면 None 입니다.
fn mismatch(f: &Facts, frb: &str) -> Option<String> {
    if s(&f.wt_title) != f.slug {
        return Some(format!(
            "의 task-state 가 이 작업({})이 아니라 거기서 rd publish run 이 slug 를 정하지 못함",
            f.slug
        ));
    }
    if frb.is_empty() {
        return None;
    }
    let cur = s(&f.wt_branch);
    if cur == frb {
        return None;
    }
    let shown = match cur {
        "HEAD" => "detached HEAD",
        "" => "판정 불가",
        other => other,
    };
    Some(format!("의 체크아웃({shown})이 요청한 fr 브랜치({frb})가 아님"))
}

pub fn next_action(f: &Facts) -> String {
    let slug = &f.slug;
    let wt = s(&f.worktree);
    let frb = s(&f.fr_branch);
    match f.state.as_str() {
        "requested" => "호출 세션이 rd publish next 로 허가".to_string(),
        "user-approval" => format!("사용자 승인 뒤 rd publish approve {slug}"),
        "running" => format!("프로세스가 없으면 rd publish recover {slug}"),
        "done" => "없음".to_string(),
        "failed" => "원인 해소 뒤 rd publish request".to_string(),
        "cancelled" => "필요하면 rd publish request".to_string(),
        "granted" | "partial" => {
            let granted = f.state == "granted";
            let gone = f.wt_gone.unwrap_or(true);
            if gone {
                if !granted {
                    return format!("worktree 없음 — rd publish recover {slug} 로 판정");
                }
                let main = s(&f.main_checkout);
                let reg = s(&f.blocking_registration);
                if !reg.is_empty() {
                    return format!(
                        "worktree 가 없고 그 경로나 fr 브랜치({frb})를 쓰는 git 등록({reg})이 남아 지금은 다시 만들 수 없음 — 버리려면 rd publish cancel {slug}, 발행을 마치려면 git -C {} worktree list 로 그 등록을 확인해 정리(다음 실행이 다시 만드는 명령을 안내)",
                        q(main)
                    );
                }
                if f.path_blocked == Some(true) {
                    return format!(
                        "worktree 경로({wt})에 git 이 worktree 로 알지 못하는 파일이 남아 지금은 다시 만들 수 없음 — 버리려면 rd publish cancel {slug}, 발행을 마치려면 그 경로의 파일을 확인해 다른 곳으로 옮겨 경로를 비움(다음 실행이 다시 만드는 명령을 안내)"
                    );
                }
                return format!(
                    "worktree 없음 — 버리려면 rd publish cancel {slug}, 발행을 마치려면 git -C {} worktree add {} {} 로 다시 만든 뒤 그 worktree 에서 rd publish run",
                    q(main),
                    q(wt),
                    q(frb)
                );
            }
            match (mismatch(f, frb), granted) {
                (None, true) => format!("작업 worktree({wt})에서 rd publish run"),
                (None, false) => format!("작업 worktree({wt})에서 rd publish run 으로 복구"),
                (Some(why), true) => format!(
                    "작업 worktree({wt}){why} — 버리려면 rd publish cancel {slug}, 발행을 마치려면 git -C {} status 로 그 worktree 의 체크아웃을 확인해 fr 브랜치({frb})로 되돌린 뒤 그 worktree 에서 rd publish run",
                    q(wt)
                ),
                (Some(why), false) => format!(
                    "작업 worktree({wt}){why} — git -C {} status 로 그 worktree 의 체크아웃을 확인해 fr 브랜치({frb})로 되돌린 뒤 그 worktree 에서 rd publish run 으로 복구",
                    q(wt)
                ),
            }
        }
        _ => String::new(),
    }
}
