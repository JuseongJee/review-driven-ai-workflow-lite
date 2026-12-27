#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# project_root 를 source 이전에 확정한다 — _lifecycle_common.sh → _state_common.sh 가
# TASK_STATE_PATH 를 source 시점에 굳히므로, 순서를 바꾸면 상태가 엉뚱한 파일에 기록된다.
# 주입값 우선(테스트), 없으면 스크립트 위치 기준. readlink -f 를 쓰지 않는다.
if [[ -z "${project_root:-}" ]]; then
  project_root="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
fi
if [[ ! -d "${project_root}/rd-workflow-workspace" ]]; then
  echo "promote: 프로젝트 루트를 확정할 수 없습니다: '${project_root}' 에 rd-workflow-workspace/ 가 없습니다." >&2
  echo "  확인: ls -d '${project_root}/rd-workflow-workspace'" >&2
  exit 3
fi
export project_root
source "$SCRIPT_DIR/slug.sh"
source "$SCRIPT_DIR/_lifecycle_common.sh"
source "$SCRIPT_DIR/_tasks_index.sh"
source "$SCRIPT_DIR/session_launch.sh"
source "$SCRIPT_DIR/../_task_common.sh"
source "$SCRIPT_DIR/../_submodule_common.sh"
source "$SCRIPT_DIR/_dup_guard.sh"
source "$SCRIPT_DIR/_team_publish_common.sh"
# Ctrl-C 를 받으면 다음 단계로 가지 않고 INT 로 끝낸다(이유와 싣기 뒤에 거는 까닭은 archive.sh 의 같은 trap).
trap 'trap - INT; kill -INT $$' INT
# 락을 잡기 직전부터 _promote_on_exit 를 걸기 전까지, 그리고 착수 표시만 다시 올리는 동안 끊기면 자기 락을 풀고 알린다.
_promote_lock_on_exit() {
  local ec=$?
  tasks_lock_release || true
  if [[ "$ec" -eq 0 || "$ec" -eq 130 ]]; then echo "promote: 명령이 중간에 멈췄습니다. 끝나지 않은 것으로 보고 같은 명령을 다시 실행하십시오." >&2; fi
  if [[ "$ec" -eq 0 ]]; then exit 1; fi   # 130(Ctrl-C)은 INT 로 끝난 상태를 그대로 둔다
  return 0
}

# ===========================================================================
# promote.sh — 재설계 (task-4-brief). 이제 이 스크립트는 **기본 브랜치에 어떤 커밋도
# 만들지 않는다.** 작업 상태는 그 작업의 fr 브랜치 위 task-state 에만 있고, "어떤
# 작업들이 있는가" 만 로컬 색인(_tasks_index.sh, untracked)에 둔다. 그래서 한
# 프로젝트에서 여러 FR 작업을 worktree 로 격리해 동시에 진행할 수 있다 — 두 번째
# 작업의 착수가 첫 번째의 기본 브랜치 커밋 때문에 막히지 않는다.
# ===========================================================================

DRY_RUN=0; SHORT_TITLE=""; WORKTREE_PATH=""; NO_WORKTREE=0; STATUS_VAL=""; SIZE_VAL=""; SOURCE_FR_ARGS=""; SOURCE_FR_ARG_FAIL=0; HANDOFF_SRC=""; AUTOPILOT=0; AGENT_FLAG=""; GOAL_TARGET=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --short-title) SHORT_TITLE="$2"; shift 2 ;;
    --worktree-path) WORKTREE_PATH="$2"; shift 2 ;;
    --no-worktree) NO_WORKTREE=1; shift ;;
    --status)
      [[ $# -ge 2 ]] || { echo "promote: --status 에 값이 없습니다 — canonical 상태 문자열을 지정하세요." >&2; exit 1; }
      STATUS_VAL="$2"; shift 2 ;;
    --size)
      [[ $# -ge 2 ]] || { echo "promote: --size 에 값이 없습니다 — large 또는 small 을 지정하세요." >&2; exit 1; }
      SIZE_VAL="$2"; shift 2 ;;
    --source-fr)
      [[ $# -ge 2 ]] || { echo "promote: --source-fr 에 값이 없습니다." >&2; exit 1; }
      source_fr_check_direct_arg "$2" "$project_root" || SOURCE_FR_ARG_FAIL=1
      SOURCE_FR_ARGS="${SOURCE_FR_ARGS:+${SOURCE_FR_ARGS}$'\n'}$2"; shift 2 ;;
    --handoff)
      # 빈 값을 "인계 없음" 으로 받지 않는다 — `--handoff "$F"` 에서 F 가 비면 결정이
      # 조용히 사라지고, D9 가 기존 인계 파일까지 지운다.
      [[ $# -ge 2 && -n "$2" ]] || { echo "promote: --handoff 에 값이 없습니다 — 확정 결정을 적은 인계 파일 경로를 지정하세요." >&2; exit 1; }
      HANDOFF_SRC="$2"; shift 2 ;;
    --autopilot) AUTOPILOT=1; shift ;;
    --target-branch)
      # 목표 루프의 대상 브랜치(goal-loop spec D2). 빈 값을 「지정 없음」 으로 받지 않는다.
      [[ $# -ge 2 && -n "$2" ]] || { echo "promote: --target-branch 에 값이 없습니다 — 루프 브랜치(goal/<이름>)를 지정하세요." >&2; exit 1; }
      GOAL_TARGET="$2"; shift 2 ;;
    --agent)
      [[ $# -ge 2 ]] || { echo "promote: --agent 에 값이 없습니다 — claude 또는 codex 를 지정하세요." >&2; exit 1; }
      AGENT_FLAG="$2"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) echo "usage: promote.sh --short-title <slug> (--size large|small | --status <canonical>) [--worktree-path <path>] [--no-worktree] [--source-fr <path|-> (반복 지정 가능)] [--handoff <file>] [--autopilot] [--agent claude|codex] [--target-branch <goal/이름>] [--dry-run]"; exit 0 ;;
    *) echo "promote: unknown arg: $1" >&2; exit 1 ;;
  esac
done

# --- 줄기 실행 AI (spec D1) — 플래그 > RD_SESSION_AGENT > models.json session.agent > claude. 잘못된 값은 worktree 를 만들기 전에 거부한다.
ms_resolve_session_agent "$AGENT_FLAG" "${project_root:-$_MS_PROJECT_ROOT}" || exit 1
SESSION_AGENT="$MS_SAG_AGENT"

# --- 시작 상태 결정 (change spec D1·D2, 불변) ---
if [[ -n "$SIZE_VAL" && -n "$STATUS_VAL" ]]; then
  echo "promote: --size 와 --status 는 함께 쓸 수 없습니다 (둘 다 시작 상태를 정합니다)." >&2
  exit 1
fi
if [[ -n "$SIZE_VAL" ]]; then
  case "$SIZE_VAL" in
    large) STATUS_VAL="대기 중" ;;
    small) STATUS_VAL="구현 중" ;;
    *) echo "promote: --size 값이 올바르지 않습니다: '$SIZE_VAL' — large 또는 small 만 허용합니다." >&2
       echo "  large = 큰 작업(REQUEST 작성 전 승격), small = 작은 작업(바로 구현)" >&2
       exit 1 ;;
  esac
elif [[ -n "$STATUS_VAL" ]]; then
  if ! _state_status_canonical "$STATUS_VAL"; then
    echo "promote: --status 값이 canonical 10종이 아닙니다: '$STATUS_VAL'" >&2
    echo "  허용: ${STATE_CANONICAL_STATUSES//|/, }" >&2
    exit 1
  fi
else
  echo "promote: 시작 상태를 지정하세요 — --size large (큰 작업) 또는 --size small (작은 작업)." >&2
  echo "  복구·마이그레이션 목적으로 특정 단계로 진입하려면 --status <canonical> 를 쓰세요." >&2
  exit 1
fi

# --handoff 입력 검증 (change spec D5) — 브랜치·worktree 를 만들기 전에 끝낸다. 기록
# 단계(10단계)에서 처음 실패하면 이미 만든 브랜치·worktree 가 남는다. 원인마다 문구를
# 나눠 사람이 무엇을 고칠지 바로 알게 한다. 통과하면 절대 경로로 바꿔 둔다 — 아래에서
# `cd "$project_root"` 하므로 상대 경로는 다른 파일을 가리키게 된다.
HANDOFF_MAX_BYTES=65536
if [[ -n "$HANDOFF_SRC" ]]; then
  if [[ -d "$HANDOFF_SRC" ]]; then
    echo "promote: --handoff 값이 디렉터리입니다: '${HANDOFF_SRC}' — 인계 파일 하나를 지정하세요." >&2; exit 1
  elif [[ ! -e "$HANDOFF_SRC" ]]; then
    echo "promote: --handoff 파일이 없습니다: '${HANDOFF_SRC}'" >&2; exit 1
  elif [[ ! -f "$HANDOFF_SRC" ]]; then
    echo "promote: --handoff 값이 일반 파일이 아닙니다: '${HANDOFF_SRC}'" >&2; exit 1
  elif [[ ! -r "$HANDOFF_SRC" ]]; then
    echo "promote: --handoff 파일을 읽을 수 없습니다: '${HANDOFF_SRC}' — 권한을 확인하세요." >&2; exit 1
  elif [[ ! -s "$HANDOFF_SRC" ]]; then
    echo "promote: --handoff 파일이 비어 있습니다: '${HANDOFF_SRC}' — 확정 결정을 적은 뒤 다시 실행하세요." >&2; exit 1
  fi
  _handoff_bytes="$(wc -c < "$HANDOFF_SRC" | tr -d '[:space:]')"
  if [[ "$_handoff_bytes" -gt "$HANDOFF_MAX_BYTES" ]]; then
    echo "promote: --handoff 파일이 너무 큽니다: ${_handoff_bytes} 바이트 (상한 ${HANDOFF_MAX_BYTES}) — 결정 목록만 남기고 줄이세요." >&2; exit 1
  fi
  HANDOFF_SRC="$(cd "$(dirname "$HANDOFF_SRC")" && pwd -P)/$(basename "$HANDOFF_SRC")"
fi

# --source-fr 명시 인자 검증·해석 (사용자 명시 오류는 hard error). 부작용 없음.
SOURCE_FR_RESOLVED_LIST=""; SOURCE_FR_JOINED=""
if [[ "$SOURCE_FR_ARG_FAIL" -eq 1 ]]; then
  echo "promote: --source-fr 항목 검증에 실패해 아무것도 쓰지 않았습니다 (위 항목을 전부 고치세요)." >&2
  exit 1
fi
if [[ -n "$SOURCE_FR_ARGS" ]]; then
  _sfr_dash=0; _sfr_n=0
  while IFS= read -r _sv; do
    [[ -z "$_sv" ]] && continue
    _sfr_n=$((_sfr_n + 1)); [[ "$_sv" == "-" ]] && _sfr_dash=$((_sfr_dash + 1))
  done <<< "$SOURCE_FR_ARGS"
  if [[ "$_sfr_dash" -gt 0 && "$_sfr_n" -gt 1 ]]; then
    echo "promote: --source-fr 의 '-' (값 없음) 은 다른 항목과 함께 지정할 수 없습니다." >&2
    exit 1
  fi
  if ! SOURCE_FR_RESOLVED_LIST="$(source_fr_resolve_list "$SOURCE_FR_ARGS" "$project_root")"; then
    echo "promote: --source-fr 값 계약 위반 — 위 항목을 확인하세요 ('-' 또는 rd-workflow-workspace/backlog/items/<파일>.md 형식·실존 여부)." >&2
    exit 1
  fi
  if ! SOURCE_FR_JOINED="$(source_fr_join "$SOURCE_FR_RESOLVED_LIST")"; then
    echo "promote: --source-fr 목록을 저장 형식으로 합칠 수 없습니다 (2개 이상 지정 시 파일명에 '|' 를 포함할 수 없습니다)." >&2
    exit 1
  fi
fi

# I2 — --no-worktree + --worktree-path 충돌 검출
if [[ "$NO_WORKTREE" -eq 1 && -n "$WORKTREE_PATH" ]]; then
  echo "promote: --no-worktree와 --worktree-path는 함께 사용할 수 없습니다." >&2; exit 1
fi

# Short title 자동 추출 (trim-only — 내부 공백 보존). project_root 는 "그 작업의 자기
# 자신의 worktree" 일 수도 있다(재기동·복구 목적 재호출) — 그래서 여전히
# project_root/CURRENT_TASK.md 를 본다.
if [[ -z "$SHORT_TITLE" && -f "$project_root/CURRENT_TASK.md" ]]; then
  SHORT_TITLE="$(awk '/^## Short Title/{flag=1; next} flag && /^[^#]/{sub(/^[ \t]+/,""); sub(/[ \t]+$/,""); print; exit}' "$project_root/CURRENT_TASK.md")"
fi
[[ -z "$SHORT_TITLE" || "$SHORT_TITLE" == "-" ]] && { echo "promote: --short-title 필수" >&2; exit 1; }
SLUG="$(normalize_slug "$SHORT_TITLE")"
# 잘린 이름 경고는 실제로 기동할 백엔드의 명령을 짚는다(spec C6-6). 자식 세션은 기동하지 않으므로 내지 않는다.
if [[ "${#SLUG}" -gt 32 && -z "${RD_CHILD_SESSION:-}" ]]; then
  case "$(session_launch_backend)" in
    herdr) echo "promote: slug 가 32자를 넘어 herdr 에이전트 이름은 $(session_agent_name "$SLUG") 로 잘립니다 — herdr agent prompt·get 에는 이 이름을 씁니다." ;;
    hc)    echo "promote: slug 가 32자를 넘어 hc 세션 이름은 $(session_agent_name "$SLUG") 로 잘립니다 — hc get·attach 에는 이 이름을 씁니다." ;;
  esac
fi
TARGET_BRANCH="fr/$SLUG"

# source-fr 값 결정: 인자 > REQUEST.md 해석 > '-'
resolve_source_fr() {
  if [[ -n "$SOURCE_FR_ARGS" ]]; then printf '%s\n' "$SOURCE_FR_JOINED"; return 0; fi
  if source_fr_request_missing "$project_root/REQUEST.md"; then
    echo "promote: REQUEST.md 가 없습니다 — ${project_root}/REQUEST.md" >&2
    echo "  정상 흐름에서는 이 파일이 항상 존재합니다(템플릿에 포함되고 archive 가 되돌립니다)." >&2
    echo "  다음 중 하나로 진행하세요:" >&2
    echo "    1) REQUEST.md 를 복원합니다 (템플릿: _ROOT_FILES/REQUEST.md)" >&2
    echo "    2) --source-fr rd-workflow-workspace/backlog/items/<파일>.md 를 지정합니다 (반복 지정 가능: --source-fr a.md --source-fr b.md)" >&2
    echo "    3) FR 없이 시작하는 작업이면 --source-fr - 를 지정합니다" >&2
    return 1
  fi
  local raw_list resolved_list
  raw_list="$(source_fr_from_request_list "$project_root/REQUEST.md")"
  if ! resolved_list="$(source_fr_resolve_list "$raw_list" "$project_root")"; then return 1; fi
  source_fr_join "$resolved_list"
}

# --worktree-path canonicalize (relative→absolute / parent missing hard error).
# 경로 결정·검증은 branch 생성보다 반드시 앞에 온다 — 잘못된 경로 하나로 잔여 브랜치를
# 남기지 않기 위함이다.
if [[ -n "$WORKTREE_PATH" ]]; then
  if [[ "$WORKTREE_PATH" != /* ]]; then
    PARENT="$(dirname "$WORKTREE_PATH")"
    [[ -d "$PARENT" ]] || { echo "promote: --worktree-path parent 미존재: $PARENT" >&2; exit 1; }
    WORKTREE_PATH="$(cd "$PARENT" && pwd)/$(basename "$WORKTREE_PATH")"
  else
    PARENT="$(dirname "$WORKTREE_PATH")"
    [[ -d "$PARENT" ]] || { echo "promote: --worktree-path parent 미존재: $PARENT" >&2; exit 1; }
  fi
  echo "promote: canonical worktree-path=$WORKTREE_PATH"
fi

cd "$project_root"

# 1. clean 검증 — project_root 자체의 클린 여부는 여기서 일괄 요구하지 않는다.
#    project_root 는 이 작업과 무관한 다른 worktree·디렉터리를 담을 수 있고(예: 다른
#    작업의 worktree 가 그 밑에 있다), 이 실행이 --no-worktree 로 project_root 자체를
#    switch 하는 경우는 git switch 자체가 dirty 를 거부한다. "워킹트리가 committed
#    와 다름(증명 불가)" 검사는 대상 fr worktree 에 한정해 D11 판정 a(아래)가 담당한다.
DEFAULT_BRANCH="$(get_default_branch)" || exit 1
REMOTE_MODE="$(detect_remote_mode 2>/dev/null)" || REMOTE_MODE="local-only"

# 목표 루프 — 대상 브랜치는 명시적으로 받는다(goal-loop spec D2). 빠지거나 어긋나면 브랜치·worktree·색인을 만들기 전에
# 여기서 멈춘다. 저장소 기본 브랜치로 넘어가지 않는다. 루프 문맥이면 위 DEFAULT_BRANCH 가 이미 루프 브랜치다.
rd_goal_ctx_fill "$project_root" || exit 1
if [[ -n "$RD_GOAL_BRANCH" ]]; then
  if [[ -z "$GOAL_TARGET" ]]; then
    echo "promote: 루프 체크아웃에서는 --target-branch ${RD_GOAL_BRANCH} 가 필요합니다 — 대상 브랜치를 명시하지 않으면 착수하지 않습니다." >&2
    exit 1
  fi
  if [[ "$GOAL_TARGET" != "$RD_GOAL_BRANCH" ]]; then
    echo "promote: --target-branch(${GOAL_TARGET})가 이 체크아웃의 기준 브랜치(${RD_GOAL_BRANCH})와 다릅니다 — 중단합니다." >&2
    exit 1
  fi
  if [[ "$NO_WORKTREE" -eq 1 ]]; then
    echo "promote: --target-branch 는 --no-worktree 와 함께 쓸 수 없습니다." >&2
    exit 1
  fi
elif [[ -n "$GOAL_TARGET" ]]; then
  echo "promote: --target-branch 는 그 브랜치의 루프 체크아웃에서만 씁니다 — 이 체크아웃(${project_root})은 목표 루프 문맥이 아닙니다." >&2
  exit 1
fi

# I4 — main worktree 는 "project_root" 가 아니라 "--git-common-dir 의 부모" 로 확정한다.
# project_root 는 이 실행이 **어느 worktree 안에서 불렸는지**일 뿐이라, project_root 를
# 그대로 기준 삼으면 작업 A 의 worktree 안에서 다른 작업 B 를 착수할 때 A 의 worktree
# 아래 중첩 worktree(`<A>/.worktrees/B`)가 생긴다 — A 를 archive 하면 B 까지 함께
# 사라진다. `--git-common-dir` 는 어느 worktree 에서 불러도 항상 같은 공유 .git 을
# 가리키므로, 그 부모가 유일한 "main worktree" 후보다.
MAIN_WT_PATH="$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")"

# spec D6 — worktree 기본 경로는 `<repo-root>/.worktrees/<slug>` 이고, workflow.json 의
# `worktree_root` 로 override 할 수 있다. 파싱은 이 저장소의 기존 관례(get_default_branch·
# _tl_stale_threshold 와 같은 `sed` 한 줄 — python3 의존을 새로 들이지 않는다)를 그대로
# 쓴다. 기준 디렉터리는 project_root 가 아니라 MAIN_WT_PATH 다 — 어느 worktree 에서
# 불러도 항상 같은 저장소 설정을 읽어야 한다.
_WORKTREE_ROOT_CFG="${MAIN_WT_PATH}/rd-workflow/config/workflow.json"
_WORKTREE_ROOT_OVERRIDE=""
if [[ -f "$_WORKTREE_ROOT_CFG" ]]; then
  _WORKTREE_ROOT_OVERRIDE="$(sed -n 's/.*"worktree_root"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$_WORKTREE_ROOT_CFG" | head -1)"
fi
# `~` 확장 — "~/worktrees" 는 흔한 작성 형태인데, 확장하지 않으면 `/*` 패턴에 걸리지
# 않아 상대경로로 취급돼 저장소 안에 리터럴 `~` 디렉터리(`${MAIN_WT_PATH}/~/worktrees`)
# 가 조용히 생긴다(2026-09 final diff review ②) — 에러 없이 "성공" 해 발견이 늦어진다.
case "$_WORKTREE_ROOT_OVERRIDE" in
  "~") _WORKTREE_ROOT_OVERRIDE="$HOME" ;;
  "~/"*) _WORKTREE_ROOT_OVERRIDE="${HOME}/${_WORKTREE_ROOT_OVERRIDE#"~/"}" ;;
esac
if [[ -n "$_WORKTREE_ROOT_OVERRIDE" ]]; then
  if [[ "$_WORKTREE_ROOT_OVERRIDE" == /* ]]; then
    WORKTREE_ROOT_BASE="$_WORKTREE_ROOT_OVERRIDE"
  else
    WORKTREE_ROOT_BASE="${MAIN_WT_PATH}/${_WORKTREE_ROOT_OVERRIDE}"
  fi
else
  WORKTREE_ROOT_BASE="${MAIN_WT_PATH}/.worktrees"
fi

# --no-worktree 는 현재 체크아웃이 기본 브랜치일 때만 허용한다. 다른 작업의 worktree
# 안에서 --no-worktree 를 부르면 그 worktree 의 체크아웃이 통째로 다른 fr 브랜치로
# 넘어가 버린다 — 그 worktree 를 관리 진입점으로 쓰던 작업이 사라진다.
if [[ "$NO_WORKTREE" -eq 1 ]]; then
  _cur_branch="$(git symbolic-ref --quiet --short HEAD 2>/dev/null)" || _cur_branch=""
  # 이 작업 자신의 fr 브랜치는 통과시킨다 — `--no-worktree` 이관이 중간에 실패한 뒤 같은
  # 명령 재실행(문서 이관 복구)이 이 가드에 막히지 않게 한다. 다른 작업의 체크아웃 보호는 그대로다.
  if [[ "$_cur_branch" != "$DEFAULT_BRANCH" && "$_cur_branch" != "$TARGET_BRANCH" ]]; then
    echo "promote: --no-worktree 는 기본 브랜치(${DEFAULT_BRANCH}) 체크아웃에서만 허용합니다 (현재: ${_cur_branch:-detached})." >&2
    echo "  다른 작업의 worktree 안에서 --no-worktree 를 쓰면 그 worktree 의 체크아웃이 통째로 넘어갑니다." >&2
    exit 1
  fi
fi

# --no-worktree 는 동시에 하나만 허용한다 — 기본 체크아웃(공유 관리 진입점)을 그 작업이
# 통째로 가져가므로, 두 작업이 동시에 요구하면 어느 한쪽도 checkout 을 못 가진다.
if [[ "$NO_WORKTREE" -eq 1 ]]; then
  while IFS= read -r _nw_s; do
    [[ -z "$_nw_s" || "$_nw_s" == "$SLUG" ]] && continue
    _nw_v="$(tasks_index_get "$_nw_s" no-worktree 2>/dev/null)" || _nw_v=""
    if [[ "$_nw_v" == "yes" ]]; then
      echo "promote: 이미 --no-worktree 로 진행 중인 작업이 있습니다 (${_nw_s}) — 동시에 하나만 허용합니다." >&2
      exit 1
    fi
  done < <(tasks_index_slugs 2>/dev/null || true)
fi

# 세션 이름은 slug 앞 32자에서 잘린다(session_agent_name). 색인의 다른 작업과 세션 이름이 같으면
# 기동·생존 조회·인계가 그 작업의 세션을 가리키므로 착수를 거부한다. 새 slug 가 짧아도 검사한다 —
# 먼저 착수한 긴 slug 의 잘린 이름과 같을 수 있다. 정리 대기 행도 센다(발행 뒤에도 그 세션이 살아
# 있을 수 있다). 이름 규칙은 바꾸지 않는다(기존 세션 이름이 그대로 맞도록).
# 락 밖에서 한 번(빠른 안내), 락 안에서 색인을 쓰기 전에 다시 한 번 부른다(동시 착수).
_promote_name_collision_check() {
  local self other
  self="$(session_agent_name "$SLUG")"
  while IFS= read -r other; do
    [[ -z "$other" || "$other" == "$SLUG" ]] && continue
    if [[ "$(session_agent_name "$other")" == "$self" ]]; then
      echo "promote: '${SLUG}' 의 세션 이름(${self})이 진행 중인 작업 '${other}' 와 같습니다 — 세션 이름은 slug 앞 32자에서 잘립니다 (상태 변경 없음)." >&2
      echo "  앞 32자가 다른 --short-title 로 다시 실행하십시오." >&2
      return 1
    fi
  done < <(tasks_index_all_slugs 2>/dev/null || true)
  return 0
}
_promote_name_collision_check || exit 1

# ---------------------------------------------------------------------------
# 문서 이관 (change spec D1~D12) — 호출 체크아웃(P)에 미커밋으로 있는 이 작업의
# REQUEST·spec·plan·raw-capture·spec/plan review 세션을 fr worktree(T)에 커밋한다.
# _promote_carry_scan 은 읽기 전용 분류이고 _promote_carry_docs 가 복사·커밋·정리를 한다.
# 판정 순서는 spec D5 를 따른다. bash 3.2 호환(연관 배열·mapfile 없음, 빈 배열은 ${a[@]+...}).
# ---------------------------------------------------------------------------
_CARRY_ROWS=""   # 한 행 = 분류<TAB>상대경로<TAB>사유 (분류: carry1|carry2|done3|skip)
_CARRY_STAGED=()
_CARRY_TMP=""
_CARRY_T=""

_carry_row() {  # <분류> <rel> <사유>
  _CARRY_ROWS="${_CARRY_ROWS}${1}"$'\t'"${2}"$'\t'"${3}"$'\n'
  return 0
}

# D2 — 날짜·시각 접두가 고정 폭이라 slug 가 다른 작업의 이름과 부분 일치하지 않는다.
_carry_name_ok() {  # <rel>
  local rel="$1" rest base re="" ws="rd-workflow-workspace"
  case "$rel" in
    "$ws"/specs/base/*|"$ws"/specs/changes/*)
      rest="${rel#"$ws"/specs/*/}"; [[ "$rest" != */* ]] || return 1
      re="^[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{4}-${SLUG}-(spec|change-spec)\.md$"; base="$rest" ;;
    "$ws"/plans/*)
      rest="${rel#"$ws"/plans/}"; [[ "$rest" != */* ]] || return 1
      re="^[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{4}-${SLUG}-plan\.md$"; base="$rest" ;;
    "$ws"/raw-captures/*)
      rest="${rel#"$ws"/raw-captures/}"; [[ "$rest" != */* ]] || return 1
      re="^[0-9]{4}-[0-9]{2}-[0-9]{2}-(request|spec|plan)-${SLUG}\.md$"; base="$rest" ;;
    "$ws"/handoffs/review_pipeline/*/*)
      rest="${rel#"$ws"/handoffs/review_pipeline/}"; base="${rest%%/*}"
      # fr 브랜치에서 다른 작업의 plan 을 검토한 세션은 시각 뒤에 그 브랜치의 작업 slug 가 붙는다
      # (init_review_pipeline.sh). 귀속은 여전히 끝부분 `_<HHMM>-<slug>-spec-plan-review` 의 정확한 일치로 정한다.
      re="^[0-9]{8}_[0-9]{6}_([a-z0-9._-]+_)?[0-9]{4}-${SLUG}-spec-plan-review$" ;;
    *) return 1 ;;
  esac
  [[ "$base" =~ $re ]]
}

# D3 — REQUEST.md 는 이름으로 귀속할 수 없어 Source FR 집합이 작업의 것과 같을 때만 후보다.
# 작업 쪽 값은 항상 T 의 task-state 에서 읽는다(duplicate 분기 시점에는 NEED_CONTENT·
# SOURCE_FR_VAL 이 미초기화다). 둘 다 값 없음이면 빈 목록끼리라 같다고 판정된다.
_carry_request_matches() {  # <P> <T>
  local P="$1" T="$2" s_list w_raw w_list
  s_list="$(source_fr_resolve_list "$(source_fr_from_request_list "$P/REQUEST.md")" "$P" 2>/dev/null)" || return 1
  w_raw="$(awk -F'=' '$1=="source-fr"{sub(/^[^=]+=/,""); print; exit}' \
    "$T/rd-workflow-workspace/.lifecycle/task-state" 2>/dev/null || true)"
  w_list="$(source_fr_split "${w_raw:--}" "$P")"
  source_fr_mirror_set_equal "$s_list" "$w_list"
}

_promote_carry_scan() {  # <T>
  _CARRY_ROWS=""
  local P T mode="worktree" rel ws="rd-workflow-workspace" cands="" c blocked_why="" _p_branch=""
  P="$(cd "$project_root" && pwd -P)"
  T="$(cd "$1" && pwd -P)"
  if [[ "$NO_WORKTREE" -eq 1 ]]; then
    # inplace 는 T 가 곧 P 이고 P 의 실제 HEAD 가 이 작업의 fr 브랜치일 때만 뜻이 있다. T==P 만으로는
    # 부족하다 — 미초기화 fr worktree 가 따로 살아 있는 reinit_noattach 에서는 TARGET_DIR 이 P(기본
    # 브랜치)로 잡혀 P 의 파일을 기본 브랜치에 커밋하게 된다. 쓰기 전에 브랜치를 확인한다.
    _p_branch="$(git -C "$P" symbolic-ref --quiet --short HEAD 2>/dev/null)" || _p_branch=""
    if [[ "$T" == "$P" && "$_p_branch" == "$TARGET_BRANCH" ]]; then
      mode="inplace"
    else
      # 조용히 돌아가면 사용자는 문서가 왜 fr 에 없는지 알 수 없다 — 후보마다 사유와 복구 경로를 보인다.
      mode="blocked"
      blocked_why="--no-worktree 인데 이 체크아웃이 이 작업의 브랜치(${TARGET_BRANCH})가 아님(현재: ${_p_branch:-detached}) — 기본 브랜치에 커밋하지 않고 보류합니다. 그 작업의 worktree(${T}) 안에서 문서를 옮기거나 --no-worktree 없이 다시 실행하십시오"
    fi
  elif [[ "$T" == "$P" ]]; then
    return 0   # D8 — 작업 worktree 안에서의 재호출
  fi

  local -a roots=("$ws/specs" "$ws/plans" "$ws/raw-captures" "$ws/handoffs/review_pipeline")
  while IFS= read -r -d '' rel; do
    if _carry_name_ok "$rel"; then cands="${cands}${rel}"$'\n'; fi
  done < <(git -C "$P" ls-files -z --others --exclude-standard -- "${roots[@]}")
  while IFS= read -r -d '' rel; do
    if _carry_name_ok "$rel"; then _carry_row skip "$rel" "tracked 수정 — 지원하지 않는 상태"; fi
  done < <(git -C "$P" diff --name-only -z HEAD -- "${roots[@]}")

  if ! git -C "$P" diff --quiet HEAD -- REQUEST.md 2>/dev/null; then
    if git -C "$P" diff --cached --quiet -- REQUEST.md && ! git -C "$P" diff --quiet -- REQUEST.md && [[ -f "$P/REQUEST.md" ]]; then
      if _carry_request_matches "$P" "$T"; then
        cands="${cands}REQUEST.md"$'\n'
      else
        _carry_row skip REQUEST.md "REQUEST.md 의 Source FR 이 이 작업과 일치하지 않거나 해석할 수 없음 — 귀속 불확실"
      fi
    else
      _carry_row skip REQUEST.md "REQUEST.md 가 staged 상태"
    fi
  fi

  while IFS= read -r c; do
    [[ -n "$c" ]] || continue
    if [[ "$mode" == "blocked" ]]; then _carry_row skip "$c" "$blocked_why"; continue; fi
    if _carry_session_busy "$P" "$c"; then
      _carry_row skip "$c" "리뷰 턴이 실행 중이거나 Reviewer 차례(awaiting-reviewer)인 세션 — 턴이 끝난 뒤 같은 promote 명령을 다시 실행하십시오"
      continue
    fi
    if [[ "$mode" == "inplace" ]]; then _carry_row carry2 "$c" ""; continue; fi
    _carry_classify "$P" "$T" "$c"
  done <<< "$cands"
  _carry_keep_sessions_whole
  return 0
}

# 리뷰 턴이 돌고 있는 세션은 옮기지 않는다 — 리뷰어가 원본 경로에 턴을 쓰는 중이라 옮기면 그 턴이
# 저장되지 못한다. 상태 전환 잠금(.state.lock)이 있거나 Status 가 awaiting-reviewer 이면 실행 중으로 본다.
# 실행이 실패해 awaiting-reviewer 로 남은 세션도 보존 쪽으로 판정한다(재실행으로 이어 갈 수 있다).
_carry_session_busy() {  # <P> <rel>
  local pfx="rd-workflow-workspace/handoffs/review_pipeline/" s
  [[ "$2" == "$pfx"*/* ]] || return 1
  s="${2#"$pfx"}"; s="$1/$pfx${s%%/*}"
  [[ -e "$s/.state.lock" ]] && return 0
  [[ -f "$s/SESSION.md" ]] || return 1
  awk '/^## /{ in_st = ($0 == "## Status"); next }
       in_st && NF && $0 !~ /^<!--/ { found = ($1 == "awaiting-reviewer"); exit }
       END { exit !found }' "$s/SESSION.md"
}

# 리뷰 세션은 폴더 하나가 한 단위다 — 일부 파일만 옮기면 양쪽 모두 필수 파일이 빠진 세션이 되고,
# SESSION.md 를 옮겨 지우면 재실행 때 귀속 근거도 사라진다. 세션 안에 건너뛰는 파일이 하나라도
# 있으면 그 세션의 나머지 파일도 건너뛰어 원본에 통째로 남긴다.
_carry_keep_sessions_whole() {
  local pfx="rd-workflow-workspace/handoffs/review_pipeline/"
  [[ -n "$_CARRY_ROWS" ]] || return 0
  _CARRY_ROWS="$(printf '%s' "$_CARRY_ROWS" | awk -F'\t' -v OFS='\t' -v pfx="$pfx" '
    function sess(rel,   r) {
      if (index(rel, pfx) != 1) return ""
      r = substr(rel, length(pfx) + 1)
      if (index(r, "/") == 0) return ""
      return substr(r, 1, index(r, "/") - 1)
    }
    { cls[NR] = $1; rel[NR] = $2; why[NR] = $3; s = sess($2); if ($1 == "skip" && s != "") bad[s] = 1 }
    END {
      for (i = 1; i <= NR; i++) {
        s = sess(rel[i])
        if (cls[i] != "skip" && s != "" && (s in bad)) {
          cls[i] = "skip"; why[i] = "같은 리뷰 세션의 다른 파일을 건너뜀 — 세션을 나누지 않고 원본에 그대로 둠"
        }
        print cls[i], rel[i], why[i]
      }
    }')"$'\n'
}

# D5 — 분류 순서: ③ 정리만 → (index 보호) → ② 커밋만 → ① 복사 후 커밋 → ④ 건너뜀.
_carry_classify() {  # <P> <T> <rel>
  local P="$1" T="$2" rel="$3" hex=0 wex=0 h_eq_s=0 w_eq_s=0 h_tpl=0 w_tpl=0 is_req=0
  [[ "$rel" == "REQUEST.md" ]] && is_req=1
  # 일반 파일이 아닌 기존 경로(디렉터리·링크)는 부재가 아니다 — 복사하면 mv 가 그 안으로 들어가
  # 경로 한정 add·commit 이 안의 사용자 파일까지 담는다.
  if [[ ( -e "$T/$rel" || -L "$T/$rel" ) && ( ! -f "$T/$rel" || -L "$T/$rel" ) ]]; then
    _carry_row skip "$rel" "대상 경로가 일반 파일이 아님(디렉터리·링크)"; return 0
  fi
  if git -C "$T" cat-file -e "HEAD:$rel" 2>/dev/null; then hex=1; fi
  if [[ -f "$T/$rel" ]]; then wex=1; fi
  if [[ "$hex" -eq 1 ]] && git -C "$T" show "HEAD:$rel" 2>/dev/null | cmp -s - "$P/$rel"; then h_eq_s=1; fi
  if [[ "$h_eq_s" -eq 1 ]]; then _carry_row done3 "$rel" ""; return 0; fi
  # 대상 index 보호 — index 에 staged 내용이 있으면 S 와 같아도 쓰지 않는다(실패 시 reset 이
  # 사용자 staged 를 지우지 않게 index==HEAD 인 경로만 쓰기 대상으로 삼는다).
  if ! git -C "$T" diff --cached --quiet -- "$rel" 2>/dev/null; then
    _carry_row skip "$rel" "대상 index 에 staged 내용 있음"; return 0
  fi
  if [[ "$wex" -eq 1 ]] && cmp -s "$T/$rel" "$P/$rel"; then w_eq_s=1; fi
  if [[ "$is_req" -eq 1 ]]; then
    if [[ "$hex" -eq 1 ]] && cmp -s <(git -C "$T" show "HEAD:$rel" 2>/dev/null) <(git -C "$P" show "${DEFAULT_BRANCH}:REQUEST.md" 2>/dev/null); then h_tpl=1; fi
    if [[ "$wex" -eq 1 ]] && cmp -s "$T/$rel" <(git -C "$P" show "${DEFAULT_BRANCH}:REQUEST.md" 2>/dev/null); then w_tpl=1; fi
  fi
  if [[ "$w_eq_s" -eq 1 ]] && { [[ "$hex" -eq 0 ]] || [[ "$h_tpl" -eq 1 ]]; }; then
    _carry_row carry2 "$rel" ""; return 0
  fi
  if { [[ "$hex" -eq 0 && "$wex" -eq 0 ]]; } || { [[ "$h_tpl" -eq 1 ]] && { [[ "$wex" -eq 0 ]] || [[ "$w_tpl" -eq 1 ]]; }; }; then
    _carry_row carry1 "$rel" ""; return 0
  fi
  _carry_row skip "$rel" "대상에 다른 내용"
  return 0
}

# 이관한 리뷰 세션의 원본 폴더 마무리(worktree 모드). git 대상 파일이 원본에 하나도 남지 않은
# 세션만 다룬다 — 남았으면 정리 단계가 보존한 것이라 세션을 나누지 않는다.
#  - git 이 무시하는 리뷰 런타임 기록(.codex_output.log·.review_wait_status 등)은 커밋하지 않고
#    대상 세션 폴더로 옮긴다. 대상에 같은 경로가 있으면 덮어쓰지 않고 원본에 남긴다.
#  - 빈 turns/ 와 빈 세션 폴더를 지운다. 리뷰 실행의 잠금(.state.lock 빈 폴더)은 건드리지 않는다.
# 결과는 clean_out(호출자의 지역 변수)에 줄로 더한다.
_carry_finish_sessions() {  # <P> <T>
  local P="$1" T="$2" pfx="rd-workflow-workspace/handoffs/review_pipeline/" seen="" cls rel why s f
  while IFS=$'\t' read -r cls rel why; do
    case "$cls" in carry1|carry2|done3) ;; *) continue ;; esac
    [[ "$rel" == "$pfx"*/* ]] || continue
    s="${rel#"$pfx"}"; s="${s%%/*}"
    case $'\n'"$seen" in *$'\n'"$s"$'\n'*) continue ;; esac
    seen="${seen}${s}"$'\n'
    [[ -d "$P/$pfx$s" ]] || continue
    if [[ -n "$(git -C "$P" ls-files --others --exclude-standard -- "$pfx$s" 2>/dev/null)" ]]; then
      continue
    fi
    while IFS= read -r -d '' f; do
      if [[ -e "$T/$f" || -L "$T/$f" ]]; then
        clean_out="${clean_out}  원본 정리: 보존(대상에 같은 경로 있음, git 제외 파일): ${f}"$'\n'
      elif mkdir -p "$(dirname "$T/$f")" 2>/dev/null && mv "$P/$f" "$T/$f" 2>/dev/null; then
        clean_out="${clean_out}  원본 정리: 로컬 파일 이동(git 제외, 커밋 안 함): ${f}"$'\n'
      else
        clean_out="${clean_out}  원본 정리: 보존(이동 실패, git 제외 파일): ${f}"$'\n'
      fi
    done < <(git -C "$P" ls-files -z --others --ignored --exclude-standard -- "$pfx$s" 2>/dev/null)
    rmdir "$P/$pfx$s/turns" 2>/dev/null || true
    rmdir "$P/$pfx$s" 2>/dev/null || true
  done <<< "$_CARRY_ROWS"
  return 0
}

_carry_actionable() {
  case "$_CARRY_ROWS" in
    carry1$'\t'*|carry2$'\t'*|done3$'\t'*|*$'\n'carry1$'\t'*|*$'\n'carry2$'\t'*|*$'\n'done3$'\t'*) return 0 ;;
  esac
  return 1
}

# D11 — 이번 호출이 git add 한 경로만 index 에서 되돌린다(경로 없는 reset 은 사용자 staged 를 지운다).
_carry_fail() {  # <원인>
  [[ -n "$_CARRY_TMP" ]] && rm -f "$_CARRY_TMP"
  if [[ "${#_CARRY_STAGED[@]}" -gt 0 ]]; then
    git -C "$_CARRY_T" reset -q -- "${_CARRY_STAGED[@]}" 2>/dev/null || true
  fi
  echo "promote: 착수 성공 · 문서 이관 실패 — $1" >&2
  echo "  복구: 같은 명령을 다시 실행하십시오(원본은 그대로입니다)." >&2
  exit 4
}

_promote_carry_docs() {  # <T>
  _promote_carry_scan "$1"
  if [[ -z "$_CARRY_ROWS" ]]; then
    echo "promote: 문서 이관 — 대상 없음"
    return 0
  fi
  local P T mode="worktree" cls rel why n=0 tmp hash="커밋 없음" files_out="" clean_out="" d sess
  local -a adds=()
  P="$(cd "$project_root" && pwd -P)"
  T="$(cd "$1" && pwd -P)"
  _CARRY_T="$T"; _CARRY_STAGED=(); _CARRY_TMP=""
  [[ "$NO_WORKTREE" -eq 1 ]] && mode="inplace"

  # ① 복사 (D9 — 같은 디렉터리 임시 파일 경유 cp → cmp → mv)
  while IFS=$'\t' read -r cls rel why; do
    [[ "$cls" == "carry1" ]] || continue
    mkdir -p "$(dirname "$T/$rel")" 2>/dev/null || _carry_fail "디렉터리를 만들지 못했습니다: $(dirname "$rel")"
    tmp="$(mktemp "$T/$rel.carry.XXXXXX" 2>/dev/null)" || _carry_fail "임시 파일을 만들지 못했습니다: $rel"
    _CARRY_TMP="$tmp"
    cp "$P/$rel" "$tmp" 2>/dev/null || _carry_fail "복사 실패: $rel"
    cmp -s "$P/$rel" "$tmp" || _carry_fail "복사본이 원본과 다릅니다: $rel"
    # 분류 뒤에 그 자리가 디렉터리가 됐으면 mv 가 안쪽으로 들어가므로 이동하지 않는다.
    [[ ! -d "$T/$rel" ]] || _carry_fail "대상 경로가 디렉터리입니다: $rel"
    mv "$tmp" "$T/$rel" 2>/dev/null || _carry_fail "이동 실패: $rel"
    _CARRY_TMP=""
  done <<< "$_CARRY_ROWS"

  # 옮긴 리뷰 세션에 turns/ 를 만든다 — 빈 폴더는 git 이 옮기지 못하고, 없으면 대상에서
  # 첫 턴을 쓰거나 run_review_turn.sh 로 이어 갈 수 없다.
  while IFS=$'\t' read -r cls rel why; do
    case "$cls" in carry1|carry2|done3) ;; *) continue ;; esac
    case "$rel" in rd-workflow-workspace/handoffs/review_pipeline/*/*) ;; *) continue ;; esac
    sess="${rel#rd-workflow-workspace/handoffs/review_pipeline/}"
    mkdir -p "$T/rd-workflow-workspace/handoffs/review_pipeline/${sess%%/*}/turns" 2>/dev/null \
      || _carry_fail "turns 디렉터리를 만들지 못했습니다: ${sess%%/*}"
  done <<< "$_CARRY_ROWS"

  # 커밋 (경로 한정 — 사용자의 무관한 staged 변경을 건드리지 않는다)
  while IFS=$'\t' read -r cls rel why; do
    case "$cls" in carry1|carry2) adds+=("$rel") ;; esac
  done <<< "$_CARRY_ROWS"
  if [[ "${#adds[@]}" -gt 0 ]]; then
    git -C "$T" add -- "${adds[@]}" >/dev/null 2>&1 || _carry_fail "git add 실패"
    _CARRY_STAGED=("${adds[@]}")
    git -C "$T" commit -q -m "chore(lifecycle): ${SLUG} 기획 문서 이관 — REQUEST·spec·plan" -- "${adds[@]}" >/dev/null 2>&1 \
      || _carry_fail "git commit 실패"
    hash="$(git -C "$T" rev-parse --short HEAD)"
  fi

  # 원본 정리 (D10 — worktree 모드, 정리 직전 HEAD blob 과 원본이 같을 때만)
  # 리뷰 세션의 SESSION.md 는 맨 뒤에 지운다 — 정리가 도중에 끊겨도 귀속 근거가 원본에 남아
  # 같은 명령의 재실행이 나머지 정리를 이어받는다(SESSION.md 가 없으면 세션을 후보로 못 찾는다).
  local rows_ordered
  rows_ordered="$(printf '%s' "$_CARRY_ROWS" | awk -F'\t' '
    $2 ~ /^rd-workflow-workspace\/handoffs\/review_pipeline\/[^\/]+\/SESSION\.md$/ { last = last $0 "\n"; next }
    { print }
    END { printf "%s", last }')"
  while IFS=$'\t' read -r cls rel why; do
    case "$cls" in
      carry1|carry2|done3) n=$((n + 1)); files_out="${files_out}  이관 완료: ${rel}"$'\n' ;;
      skip)
        files_out="${files_out}  건너뜀: ${rel} — ${why}"$'\n'
        echo "promote: 경고 — 건너뜀 ${rel}: ${why}" >&2
        continue ;;
      *) continue ;;
    esac
    [[ "$mode" == "worktree" ]] || continue
    if ! git -C "$T" show "HEAD:$rel" 2>/dev/null | cmp -s - "$P/$rel"; then
      clean_out="${clean_out}  원본 정리: 보존(정리 직전 원본이 바뀜): ${rel}"$'\n'; continue
    fi
    if [[ "$rel" == "REQUEST.md" ]]; then
      if git -C "$P" checkout -- REQUEST.md 2>/dev/null; then
        clean_out="${clean_out}  원본 정리: 완료: ${rel}"$'\n'
      else
        clean_out="${clean_out}  원본 정리: 보존(정리 실패): ${rel}"$'\n'
      fi
    elif rm -f "$P/$rel" 2>/dev/null && [[ ! -e "$P/$rel" ]]; then
      d="$(dirname "$P/$rel")"
      while [[ "$d" == "$P/rd-workflow-workspace/handoffs/review_pipeline/"* ]] && rmdir "$d" 2>/dev/null; do
        d="$(dirname "$d")"
      done
      clean_out="${clean_out}  원본 정리: 완료: ${rel}"$'\n'
    else
      clean_out="${clean_out}  원본 정리: 보존(정리 실패): ${rel}"$'\n'
    fi
  done <<< "$rows_ordered"
  if [[ "$mode" == "worktree" ]]; then _carry_finish_sessions "$P" "$T"; fi

  echo "promote: 문서 이관 — ${n}건 → ${TARGET_BRANCH} (${hash})"
  printf '%s' "$files_out"
  printf '%s' "$clean_out"
  return 0
}


# ---------------------------------------------------------------------------
# 중복 착수 확인 보조 — 이어 가기(resume·handoff_retry·carry_retry)와 duplicate 갈래가 쓴다.
#   _promote_task_stems  : 이 작업 task-state 의 source-fr 에서 FR stem 목록(살아 있는 worktree 의 파일, 없으면 fr tip blob)
#   _promote_dup_scan_run: dup_scan 을 돌려 _dup_lines·_dup_rc·_dup_why 를 채운다
#   _promote_dup_has_claimed: 발견 가운데 같은 slug 의 다른 이력(claimed)이 있으면 0
# ---------------------------------------------------------------------------
_promote_task_stems() {
  local rel="rd-workflow-workspace/.lifecycle/task-state" v=""
  if [[ -n "$WT_ALIVE_PATH" ]]; then
    v="$(awk -F'=' '$1=="source-fr"{sub(/^[^=]+=/,""); print; exit}' "$WT_ALIVE_PATH/$rel" 2>/dev/null || true)"
  else
    v="$(git show "${TARGET_BRANCH}:${rel}" 2>/dev/null \
      | awk -F'=' '$1=="source-fr"{sub(/^[^=]+=/,""); print; exit}' || true)"
  fi
  dup_stems_from_source_fr "${v:--}"
}
_promote_dup_scan_run() {  # <stems>
  local _t _e
  _dup_lines=""; _dup_rc=0; _dup_why=""
  _t="$(mktemp "${TMPDIR:-/tmp}/rd-dup-out.XXXXXX")" || { echo "promote: 임시 파일 생성 실패" >&2; exit 1; }
  _e="$(mktemp "${TMPDIR:-/tmp}/rd-dup-err.XXXXXX")" || { rm -f "$_t"; echo "promote: 임시 파일 생성 실패" >&2; exit 1; }
  # 임시 파일은 열자마자 지우고 fd 로만 쓴다 — 원격 조회 도중 신호로 끝나도 남지 않는다(이 자리는 종료 trap 을 걸기 전이다).
  {
    rm -f "$_t" "$_e"
    dup_scan "$project_root" "$SLUG" "$1" start >&6 2>&8 || _dup_rc=$?
    _dup_lines="$(cat <&7)"
    _dup_why="$(head -1 <&9)"
  } 6>"$_t" 7<"$_t" 8>"$_e" 9<"$_e"
  return 0
}
_promote_dup_local_run() {  # <stems> — dup_local_inprogress 를 돌려 _dup_lines·_dup_rc·_dup_why 를 채운다
  local _e
  _dup_lines=""; _dup_rc=0; _dup_why=""
  _e="$(mktemp "${TMPDIR:-/tmp}/rd-dup-lerr.XXXXXX")" || { echo "promote: 임시 파일 생성 실패" >&2; exit 1; }
  # 진행 확인의 기준 폴더: 평소에는 기본 체크아웃, 목표 루프 작업이면 루프 체크아웃(그 루프의 감시 목록이 거기 있다).
  local _dup_root="$MAIN_WT_PATH"
  [[ -z "$GOAL_TARGET" ]] || _dup_root="$(rd_base_checkout "$project_root" 2>/dev/null)" || _dup_root="$MAIN_WT_PATH"
  {
    rm -f "$_e"
    _dup_lines="$(dup_local_inprogress "$_dup_root" "$1" 2>&8)" || _dup_rc=$?
    _dup_why="$(head -1 <&9)"
  } 8>"$_e" 9<"$_e"
  return 0
}
_promote_dup_has_claimed() {  # <발견 줄들>
  printf '%s\n' "$1" | awk -F'\t' '$1=="claimed"{f=1} END{exit !f}'
}
_promote_dup_trace_warn() {  # <발견 줄들>
  local _l
  echo "promote: 중복 확인 경고 — 같은 작업의 다른 흔적이 있습니다(이어 가기라 계속합니다):" >&2
  while IFS= read -r _l; do
    [[ -n "$_l" ]] || continue
    printf '  - %s\n' "${_l#*$'\t'}" >&2
  done <<EOF_DUPW
$1
EOF_DUPW
}
_promote_dup_own_line() {
  [[ "$DUP_REMOTE_SLUG_OWN" == 1 ]] || return 0
  if [[ -n "$DUP_REMOTE_SLUG_REBASED" ]]; then
    # rebase 한 작업 — promote 는 원격을 바꾸지 않고 발행 요청이 교체한다(spec D4).
    echo "promote: 착수 표시 — origin 의 fr/${SLUG} 에 이미 이 작업의 착수 표시가 있습니다(${DUP_REMOTE_SLUG_OID:0:7}). rebase 전 커밋이라 발행 요청(rd publish request)이 rebase 된 커밋(${DUP_REMOTE_SLUG_REBASED:0:7})으로 바꿉니다."
  else
    echo "promote: 착수 표시 — origin 의 fr/${SLUG} 에 이미 이 작업의 착수 표시가 있습니다(${DUP_REMOTE_SLUG_OID:0:7})."
  fi
}
# 착수 표시를 올리는 하위 셸이 Ctrl-C 를 받았을 때 — 자기 그룹에서 도는 push 와 시간 상한 감시를 끝내고 130 으로 끝난다.
#   push 를 두면 promote 가 락을 풀고 끝난 뒤에 올라간다. 그사이 되돌린 작업의 원격 표시가 다시 생겨 같은 이름으로 착수할 수 없다.
_promote_claim_int() {
  local p i=0
  for p in $(jobs -pr); do kill -TERM -- "-$p" 2>/dev/null || true; done
  while [[ "$i" -lt 20 && -n "$(jobs -pr)" ]]; do sleep 0.1; i=$((i + 1)); done
  for p in $(jobs -pr); do kill -KILL -- "-$p" 2>/dev/null || true; done   # TERM 을 무시하는 실행
  exit 130
}
# _promote_claim_push — 착수 커밋을 원격 fr/<slug> 에 올리고 결과를 낸다. 반환 1 이면 호출부가 exit 1 한다.
_promote_claim_push() {
  local _start _repl="" _ahead="" _rc=0 _why="" _e
  _start="$(dup_start_commit "$project_root" "$SLUG")" || {
    echo "promote: 중복 확인 경고 — 착수 표시를 원격에 올리지 못했습니다(착수 커밋을 찾지 못했습니다). 다른 clone 은 이 착수를 모릅니다. 같은 promote 명령을 다시 실행하면 다시 시도합니다." >&2
    return 0
  }
  [[ "$DUP_REMOTE_SLUG_LEFTOVER" == 1 ]] && _repl="$DUP_REMOTE_SLUG_OID"
  if [[ -n "$DUP_DEF_OID" ]] && git -C "$project_root" cat-file -e "${DUP_DEF_OID}^{commit}" 2>/dev/null; then
    _ahead="$(git -C "$project_root" rev-list --count "${_start}^" "^${DUP_DEF_OID}" 2>/dev/null)" || _ahead=""
  else
    _ahead="all"
  fi
  # 사유는 명령 치환이 아니라 임시 파일로 받는다. 끊긴 원격 조회의 시간 상한 감시는 상한까지 남아 치환의 파이프를 쥐므로, Ctrl-C 를 눌러도 그때까지 멈추지 않는다.
  _e="$(mktemp "${TMPDIR:-/tmp}/rd-claim-err.XXXXXX")" || { _e=""; _rc=3; _why="임시 파일 생성 실패"; }
  if [[ -n "$_e" ]]; then
    {
      rm -f "$_e"
      ( trap _promote_claim_int INT; dup_claim_push "$project_root" "$SLUG" "$_start" "$_repl" ) >/dev/null 2>&8 || rd_int_rc $? || _rc=$?
      _why="$(cat <&9)"
    } 8>"$_e" 9<"$_e"
  fi
  dup_claim_report "$_rc" "$SLUG" "$_start" "$_why" "$_repl" "$_ahead"
}

# 착수 표시를 올리다 끊긴 작업 — 세션을 띄운 적이 없다는 것을 아는 유일한 순간이라 색인 행에 적어 둔다.
#   행이 없는 것만으로는 세션이 없다고 볼 수 없다(색인 유실).
_promote_row_unlaunched() {  # [<사유>] — 세션을 띄우지 않은 작업의 색인 행을 남긴다. 키는 정상 착수의 색인 쓰기와 같다.
  # 행이 이미 있으면 건드리지 않는다 — 기존 launch=unknown·launching 이 rollback 의 기동 상태 보호에 쓰인다.
  local nw="" ag=""
  if tasks_index_get "$SLUG" fr-branch >/dev/null 2>&1; then return 0; fi
  if [[ "$NO_WORKTREE" -eq 1 ]]; then nw="yes"; fi
  if [[ "$SESSION_AGENT" != claude ]]; then ag="$SESSION_AGENT"; fi
  tasks_index_upsert "$SLUG" fr-branch="$TARGET_BRANCH" worktree-path="$TARGET_DIR" checkout=yes \
    ${nw:+no-worktree="$nw"} ${ag:+agent="$ag"} launch=none ${1:+launch-reason="$1"} ${GOAL_TARGET:+target-branch="$GOAL_TARGET"} || true
}
_promote_sub_empty_notice() {  # <worktree> — 이어 가는 worktree 에 비어 있는 submodule 이 있으면 받는 명령을 알린다.
  # 세션이 쓰고 있을 수 있는 worktree 라 스스로 받지 않는다.
  # 받기(rd_submodule_fill)와 같이 중첩 submodule 과, 복제만 되고 체크아웃한 적 없는 것(index 없음)도 센다.
  local e="" l s idx
  [[ -f "$1/.gitmodules" ]] || return 0
  while IFS= read -r l; do
    s="${l#??* }"; s="${s% (*)}"
    if [[ "$l" != -* ]]; then
      idx="$(git -C "$1/$s" rev-parse --path-format=absolute --git-path index 2>/dev/null)" || continue
      [[ ! -e "$idx" ]] || continue
    fi
    e="${e:+$e, }$s"
  done < <(git -C "$1" submodule status --recursive 2>/dev/null)
  if [[ -n "$e" ]]; then
    echo "promote: 비어 있는 submodule 이 있습니다: ${e}" >&2
    echo "  필요하면: cd $(printf '%q' "$1") && bash rd-workflow/scripts/rd submodule init" >&2
  fi
}

# ---------------------------------------------------------------------------
# 4. D11 판정표 — 현재 상태를 확정한다 (읽기 전용, 색인을 쓰지 않는다).
#
# 단순화된 결정 공간 (task-4-brief D11 표를 다음 8갈래로 접었다 — 결과는 표와
# 동치이고, 판정 순서(a → b/c 배타(b 먼저) → d~g)가 표의 우선순위를 그대로 지킨다):
#
#   fresh           ref 부재                                          → 판정 1
#   divergent       ref 존재 + worktree 살아있음 + 그 파일이 dirty      → 판정 2·3·4 서브 a
#   reinit          ref 존재 + worktree 죽음 + 물려받음(b)·초기화 이전(d) → 판정 2 (or 3 전이)
#   reinit_noattach ref 존재 + worktree 살아있음 + 물려받음(b)·초기화
#                   이전(d)                                            → 판정 3
#   published       ref 존재 + merge 로 들어옴(c, first-parent 밖)       → 판정 2·3·4 서브 c → D8
#   resume          ref 존재 + worktree 죽음 + committed short-title ==
#                   대상 (착수됐거나 진행됨 — 보존)                    → 판정 2/4 조합
#   duplicate       ref 존재 + worktree 살아있음 + committed short-title
#                   == 대상 (이미 다 살아있음)                        → 판정 6 "진행 중"
#   ambiguous       committed short-title 이 대상도 '-' 도 아님          → 판정 7
#
# **b(물려받음)는 identity 를 묻지 않는다** — first-parent 이력에 있다는 것은 그
# ref 의 tip 이 고유 커밋 없이 기본 브랜치 자체의 커밋이라는 뜻이므로, committed
# short-title 이 무엇이든(다른 구형 작업의 잔재일 수도 있다) 그 값을 읽지 않고
# 무조건 신규 초기화한다(2026-09 final diff review I1). 이 판정이 d~g 보다 먼저다.
# ---------------------------------------------------------------------------
FR_REF="refs/heads/${TARGET_BRANCH}"
REF_OID="$(git rev-parse --verify --quiet "$FR_REF" 2>/dev/null || true)"

DECISION=""
WT_ALIVE_PATH=""
DIVERGENT_KIND=""
PUBLISH_EVIDENCE=""

if [[ -z "$REF_OID" ]]; then
  DECISION=fresh
else
  # worktree 등록·생존 여부
  WT_ALIVE_PATH="$(git worktree list --porcelain | LC_ALL=C awk -v b="$TARGET_BRANCH" '
    /^worktree /{p=$0; sub(/^worktree /,"",p); next}
    $0=="branch refs/heads/"b{print p; exit}')"
  [[ -n "$WT_ALIVE_PATH" && -d "$WT_ALIVE_PATH" ]] || WT_ALIVE_PATH=""

  # 판정 a — 워킹트리가 committed 와 다름(증명 불가). worktree 가 살아있을 때만 뜻이 있다.
  # 삭제(D)와 수정(M)을 구분해 둔다 — 삭제를 그대로 커밋하면 기록이 영구히 사라지므로
  # 복구 명령이 달라야 한다(2026-09 final diff review C4).
  if [[ -n "$WT_ALIVE_PATH" ]]; then
    _rel="rd-workflow-workspace/.lifecycle/task-state"
    _st="$(git -C "$WT_ALIVE_PATH" status --porcelain -- "$_rel" 2>/dev/null)"
    if [[ -n "$_st" ]]; then
      DECISION=divergent
      case "$_st" in
        'D '*|' D'*) DIVERGENT_KIND=deleted ;;
        *)           DIVERGENT_KIND=modified ;;
      esac
    fi
  fi

  if [[ -z "$DECISION" ]]; then
    # 판정 b — 물려받음: first-parent 이력에 있으면 identity 를 묻지 않고 신규 초기화.
    _inherited=0
    # 출력을 변수에 모은 뒤 판정한다 — grep -q 가 먼저 끝나면 rev-list 가 SIGPIPE 로 죽고
    # pipefail 이 판정을 뒤집는다. merge-base --is-ancestor 는 first-parent 의미가 아니라 쓰지 않는다.
    _fp_list="$(git rev-list --first-parent "refs/heads/${DEFAULT_BRANCH}" 2>/dev/null || true)"
    if grep -qxF -- "$REF_OID" <<<"$_fp_list"; then
      _inherited=1
    fi
    if [[ "$_inherited" -eq 1 ]]; then
      if [[ -n "$WT_ALIVE_PATH" ]]; then DECISION=reinit_noattach; else DECISION=reinit; fi
    else
      # 판정 c — merge 로 들어옴(ancestor 이지만 first-parent 에는 없음). 발행 증거
      # 판정은 단일 출처(tasks_publish_evidence, _tasks_index.sh)를 쓴다 — 여기서
      # 다시 계산하지 않는다(2026-09 final diff review I2).
      PUBLISH_EVIDENCE="$(tasks_publish_evidence "$SLUG" "$REF_OID" "$DEFAULT_BRANCH" "$REMOTE_MODE")"
      if [[ "$PUBLISH_EVIDENCE" != "in-progress" ]]; then
        DECISION=published
      fi
    fi
  fi

  if [[ -z "$DECISION" ]]; then
    # 판정 d/e/f/g — committed short-title 을 읽는다. worktree 가 살아있으면 그 파일이
    # 권위(진행 중 갱신분이 blob 보다 최신일 수 있다), 죽었으면 fr tip blob 을 읽는다.
    _rel="rd-workflow-workspace/.lifecycle/task-state"
    if [[ -n "$WT_ALIVE_PATH" ]]; then
      _committed_short="$(awk -F'=' '$1=="short-title"{sub(/^[^=]+=/,""); print; exit}' "$WT_ALIVE_PATH/$_rel" 2>/dev/null || true)"
    else
      _committed_short="$(git show "${TARGET_BRANCH}:${_rel}" 2>/dev/null \
        | awk -F'=' '$1=="short-title"{sub(/^[^=]+=/,""); print; exit}' || true)"
    fi
    if [[ "$_committed_short" == "$SLUG" ]]; then
      if [[ -n "$WT_ALIVE_PATH" ]]; then DECISION=duplicate; else DECISION=resume; fi
    elif [[ -z "$_committed_short" || "$_committed_short" == "-" ]]; then
      if [[ -n "$WT_ALIVE_PATH" ]]; then DECISION=reinit_noattach; else DECISION=reinit; fi
    else
      DECISION=ambiguous
    fi
  fi
fi

# ---------------------------------------------------------------------------
# resume(e·f) 의 source-fr 권위 검증 — 구 promote 의 idempotent-rerun 방어를 복원한다
# (2026-09 final diff review C2, brief 「구현 규약」 201행: e·f·g 분기에도 브랜치 blob
# 권위·미러 검증을 적용한다). 읽기 전용이라 DRY_RUN·락보다 앞에서 해도 안전하다.
# ---------------------------------------------------------------------------
if [[ "$DECISION" == "resume" ]]; then
  _rel="rd-workflow-workspace/.lifecycle/task-state"
  _committed_sfr="$(git show "${TARGET_BRANCH}:${_rel}" 2>/dev/null \
    | awk -F'=' '$1=="source-fr"{sub(/^[^=]+=/,""); print; exit}' || true)"
  _committed_sfr_list="$(source_fr_split "${_committed_sfr:--}" "$project_root")"

  if [[ -n "$SOURCE_FR_ARGS" ]]; then
    if ! source_fr_mirror_set_equal "$SOURCE_FR_RESOLVED_LIST" "$_committed_sfr_list"; then
      echo "promote: '${SLUG}' 는 이미 초기화된 작업이라 --source-fr 로 값을 바꾸지 않습니다 (상태 변경 없음)." >&2
      echo "  committed=${_committed_sfr:--}, 인자=${SOURCE_FR_JOINED:--}" >&2
      # `set-source-fr` 는 cwd 의 task-state 를 고친다. promote 를 부른 체크아웃에서 그대로
      # 실행하면 대상이 아닌 쪽이 바뀌므로, 안내는 부착 경로로 cd 하는 한 줄 명령으로 준다.
      # 부착 경로는 재실행(NEED_ATTACH=1)의 대상 결정(아래 TARGET_DIR)과 같은 우선순위로
      # 구한다 — 색인 경로가 있으면 다른 --worktree-path 는 재실행이 거부하므로 색인이 먼저다.
      _att_idx="$(tasks_index_get "$SLUG" worktree-path 2>/dev/null)" || _att_idx=""
      [[ "$_att_idx" == "null" ]] && _att_idx=""
      if [[ "$NO_WORKTREE" -eq 1 ]]; then _att="$project_root"
      elif [[ -n "$_att_idx" ]]; then _att="$_att_idx"
      elif [[ -n "$WORKTREE_PATH" ]]; then _att="$WORKTREE_PATH"
      else _att="${WORKTREE_ROOT_BASE}/${SLUG}"
      fi
      # 그대로 실행되는 명령이어야 하므로 경로·값은 %q 로 인코딩한다 (공백·특수문자 대비).
      _sfr_args=""
      while IFS= read -r _v; do
        [[ -n "$_v" ]] && _sfr_args+="$(printf '%q ' "$_v")"
      done <<< "$SOURCE_FR_RESOLVED_LIST"
      _step1_note=""
      if [[ "$NO_WORKTREE" -ne 1 && -n "$_att_idx" && -n "$WORKTREE_PATH" && "$WORKTREE_PATH" != "$_att_idx" ]]; then
        _step1_note=" (색인 경로와 다른 --worktree-path 는 뺍니다 — 등록된 작업의 경로 이동은 지원하지 않습니다)"
      fi
      echo "  정정하려면 (순서대로):" >&2
      echo "    1) --source-fr 를 뺀 같은 명령으로 promote 를 다시 실행합니다 — 그 작업의 worktree 를 ${_att} 에 다시 붙입니다.${_step1_note}" >&2
      echo "    2) (cd $(printf '%q' "$_att") && bash rd-workflow/scripts/rd task set-source-fr ${_sfr_args% })" >&2
      echo "    3) 그 worktree 에서 변경을 커밋합니다." >&2
      # 부착 경로가 이미 있으면 재실행이 거기에 붙일 수 없다. 다른 경로를 권하지 않는다 —
      # 2) 가 _att 에 고정돼 있어 점유 폴더(다른 작업의 체크아웃일 수 있음)를 고치게 된다.
      if [[ "$NO_WORKTREE" -ne 1 && -e "$_att" ]]; then
        if [[ -n "$_att_idx" ]]; then
          echo "  ※ ${_att} 가 이미 있습니다 — 이 작업에 등록된 경로라 다른 경로로 옮길 수 없습니다. 그 폴더가 남은 폴더인지 확인해 정리한 뒤 1) 을 실행하십시오." >&2
        else
          echo "  ※ ${_att} 가 이미 있습니다 — 남은 폴더이거나 다른 작업이 쓰는 폴더일 수 있습니다. 확인해 정리한 뒤 1) 을 실행하십시오." >&2
        fi
      fi
      exit 1
    fi
  fi

  _mirror_blob="$(git show "${TARGET_BRANCH}:CURRENT_TASK.md" 2>/dev/null)" || _mirror_blob=""
  if printf '%s\n' "$_mirror_blob" | grep -qx -- '## Source FR'; then
    _mirror_tmp="$(mktemp)" || { echo "promote: 임시 파일 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
    {
      rm -f "$_mirror_tmp"
      printf '%s\n' "$_mirror_blob" >&6
      _mirror_sfr_list="$(source_fr_mirror_read /dev/fd/7)"
    } 6>"$_mirror_tmp" 7<"$_mirror_tmp"
    if ! source_fr_mirror_set_equal "$_committed_sfr_list" "$_mirror_sfr_list"; then
      echo "promote: '${SLUG}' 의 source-fr 가 권위(task-state)와 미러(CURRENT_TASK.md)에서 다릅니다 — 판정할 수 없어 중단합니다 (상태 변경 없음)." >&2
      echo "  확인: git show ${TARGET_BRANCH}:rd-workflow-workspace/.lifecycle/task-state" >&2
      echo "        git show ${TARGET_BRANCH}:CURRENT_TASK.md" >&2
      exit 1
    fi
  fi
fi

# ---------------------------------------------------------------------------
# 비-변경 결정 — 메시지만 내고 종료. 아무 락도 필요 없다(읽기 전용이었다).
# ---------------------------------------------------------------------------
case "$DECISION" in
  divergent)
    if [[ "$DIVERGENT_KIND" == "deleted" ]]; then
      echo "promote: '${SLUG}' 의 작업 기록 파일이 삭제된 채 커밋되지 않았습니다 — 그대로 커밋하면 기록이 영구히 사라집니다 (상태 변경 없음)." >&2
      echo "  복구: (cd $(printf '%q' "$WT_ALIVE_PATH") && git checkout -- rd-workflow-workspace/.lifecycle/task-state) 후 재실행하십시오." >&2
    else
      echo "promote: '${SLUG}' 의 작업 기록이 커밋되지 않았습니다 — 그 worktree(${WT_ALIVE_PATH})에서 커밋한 뒤 재실행하십시오 (상태 변경 없음)." >&2
    fi
    exit 1
    ;;
  published)
    case "$PUBLISH_EVIDENCE" in
      needs-verify)
        echo "promote: '${SLUG}' 는 기본 브랜치(${DEFAULT_BRANCH})에 merge 되어 있지만 발행 확인이 끝나지 않았습니다 — 발행 확인 필요 (상태 변경 없음)." >&2
        echo "  확인: bash rd-workflow/scripts/rd task list" >&2
        ;;
      cleanup-pending)
        echo "promote: '${SLUG}' 는 이미 발행되었습니다 — 정리 대기 상태입니다 (worktree·branch 정리 대상, 재기동하지 않습니다)." >&2
        ;;
      *)
        echo "promote: '${SLUG}' 는 기본 브랜치에 merge 되어 있습니다 — 발행 확인 필요 (상태 변경 없음)." >&2
        ;;
    esac
    exit 1
    ;;
  duplicate)
    # D12 — 인계 재시도 경로. 이 분기는 위 판정 뒤에 오므로 divergent·ambiguous·
    # published 는 이미 걸러졌다. `--handoff` 가 없으면 아래 기존 종료를 그대로 탄다.
    # `--no-worktree` 는 이 경로를 약속하지 않는다(D12) — TARGET_DIR 가 project_root 로
    # 정해져 다른 곳에 살아 있는 worktree 대신 기본 체크아웃에 기록·기동하게 된다.
    # 그 복구 수단은 D4 의 수동 cp 안내다.
    if [[ -n "$WT_ALIVE_PATH" ]]; then _promote_sub_empty_notice "$WT_ALIVE_PATH"; fi
    # 착수 표시를 올리다 끊긴 작업에 그사이 손으로 연 세션이 보이면 어느 갈래로도 띄우지 않고 아래에서 알리기만 한다.
    # --no-worktree 는 부른 세션과 작업 세션의 폴더가 같아 가릴 수 없으므로 늘 여는 명령만 알린다.
    _cut=0; _cut_hold=0; _cut_alive=""
    if tasks_row_is_cut "$SLUG"; then
      _cut=1
      if [[ "$NO_WORKTREE" -eq 1 ]]; then _cut_hold=1
      elif _cut_alive="$(_task_session_cwd_alive "$SLUG" "$WT_ALIVE_PATH")"; then _cut_hold=1
      else _cut_alive=""; fi
    fi
    if [[ "$_cut_hold" -eq 0 && -n "$HANDOFF_SRC" && "$NO_WORKTREE" -eq 0 ]]; then
      DECISION=handoff_retry
    elif [[ "$_cut_hold" -eq 0 && -n "$WT_ALIVE_PATH" ]] && _promote_carry_scan "$WT_ALIVE_PATH" && _carry_actionable; then
      # 이관 중단 뒤 같은 명령 재실행(AC8) — 이관 가능한 문서가 남아 있으면 이어받는다.
      DECISION=carry_retry
    elif [[ "$_cut" -eq 1 && "$_cut_hold" -eq 0 ]]; then
      # 착수 표시를 올리다 끊긴 작업 — 같은 명령으로 세션을 띄운다.
      DECISION=launch_retry
    else
      # 오프라인 착수 뒤 같은 명령으로 착수 표시를 복구하는 경로(spec D4 duplicate). 원격 모드에서만 한다.
      _dup_recovered=0
      if [[ "$REMOTE_MODE" == "remote" ]]; then
        _promote_dup_scan_run "$(_promote_task_stems)"
        _dup_need=0
        if [[ "$_dup_rc" -eq 1 ]]; then
          _promote_dup_trace_warn "$_dup_lines"
          if _promote_dup_has_claimed "$_dup_lines"; then
            echo "  같은 이름의 다른 이력이 원격에 있어 이 작업은 발행 요청이 거절됩니다." >&2
          fi
        elif [[ "$_dup_rc" -eq 3 ]]; then
          echo "promote: 중복 확인 경고 — 원격 중복 확인을 하지 못했습니다(${_dup_why}). 확인 없이 진행합니다 — 발행 요청 때 다시 확인합니다." >&2
          dup_timeout_hint "$_dup_why" >&2
        fi
        if [[ "$_dup_rc" -ne 3 ]] && ! { [[ "$_dup_rc" -eq 1 ]] && _promote_dup_has_claimed "$_dup_lines"; } \
           && { [[ -z "$DUP_REMOTE_SLUG_OID" ]] || [[ "$DUP_REMOTE_SLUG_LEFTOVER" == 1 ]]; }; then
          _dup_need=1
        fi
        if [[ "$_dup_need" -eq 1 ]]; then
          if [[ "$DRY_RUN" -eq 1 ]]; then
            echo "promote: (dry-run) 착수 표시를 다시 올릴 예정입니다: fr/${SLUG}"
          elif trap '_promote_lock_on_exit' EXIT; tasks_lock_acquire promote "$SLUG"; then
            # 락 안에서 로컬 ref 를 다시 읽는다 — rollback 이 그새 브랜치를 지웠으면 올리지 않는다.
            _dup_crc=0
            if git rev-parse --verify -q "$FR_REF" >/dev/null 2>&1; then
              _promote_claim_push || _dup_crc=$?
              [[ "$_dup_crc" -eq 0 ]] && _dup_recovered=1
            fi
            tasks_lock_release
            trap - EXIT
            [[ "$_dup_crc" -eq 0 ]] || exit 1
          else
            echo "promote: 중복 확인 경고 — 다른 작업이 색인을 쓰는 중이라 착수 표시를 다시 시도하지 않았습니다. 잠시 뒤 같은 명령을 다시 실행하십시오." >&2
          fi
        else
          _promote_dup_own_line
        fi
      fi
      # 이관할 것이 없거나 skip 뿐이면 현행 거부를 유지하되, 보류 사유를 먼저 보여 준다.
      while IFS=$'\t' read -r _cls _crel _cwhy; do
        [[ "$_cls" == "skip" ]] || continue
        echo "promote: 문서 이관 보류 — ${_crel}: ${_cwhy}" >&2
      done <<< "$_CARRY_ROWS"
      if [[ "$_dup_recovered" -eq 1 ]]; then
        echo "promote: '${SLUG}' 는 이미 진행 중입니다 (fr-branch=${TARGET_BRANCH}) — 로컬 작업은 바꾸지 않습니다." >&2
      else
        echo "promote: '${SLUG}' 는 이미 진행 중입니다 (fr-branch=${TARGET_BRANCH}) — 아무것도 바꾸지 않습니다." >&2
      fi
      if [[ "$_cut" -eq 1 ]]; then
        echo "  착수 표시를 올리다 멈춰 이 작업의 세션을 띄우지 않았습니다${_cut_alive:+ (지금은 그 worktree 에 세션이 보입니다: ${_cut_alive})}. 열린 세션이 없으면 여십시오: $(_task_manual_launch_command "$SLUG" "$WT_ALIVE_PATH")" >&2
        if [[ -n "$HANDOFF_SRC" ]]; then
          echo "  이번 인계 파일은 전달하지 않았습니다. 세션을 열기 전에 복사하십시오(이미 열었으면 복사한 뒤 그 세션에 읽으라고 알리십시오): cp $(printf '%q' "$HANDOFF_SRC") $(printf '%q' "$(session_handoff_file_path "$WT_ALIVE_PATH")")" >&2
        fi
      elif ! tasks_index_get "$SLUG" fr-branch >/dev/null 2>&1; then
        echo "  작업 목록에 이 작업의 기록이 없습니다. 아래 명령보다 먼저 목록을 다시 만드십시오: bash rd-workflow/scripts/rd task list --rebuild" >&2
      fi
      echo "  다음 중 하나를 선택하세요:" >&2
      echo "    1) 그 작업을 계속 진행합니다: bash rd-workflow/scripts/rd task list" >&2
      # resolve-launch 는 세션을 띄운 적 없는 행(launch=none)을 받지 않는다.
      if [[ "$_cut" -eq 0 ]]; then
        echo "    2) 세션 기동을 다시 확인합니다: bash rd-workflow/scripts/rd task resolve-launch ${SLUG}" >&2
        echo "    3) 그 작업을 archive 한 뒤 다시 시작합니다." >&2
      else
        echo "    2) 그 작업을 archive 한 뒤 다시 시작합니다." >&2
      fi
      exit 1
    fi
    ;;
  ambiguous)
    echo "promote: '${SLUG}' 의 소유권을 확인할 수 없습니다(fr 브랜치의 task-state 가 다른 작업을 가리킵니다) — 아무것도 바꾸지 않습니다." >&2
    echo "  확인: git show ${TARGET_BRANCH}:rd-workflow-workspace/.lifecycle/task-state" >&2
    exit 1
    ;;
esac

# reinit_noattach(worktree 는 이미 살아 있고 내용만 미초기화)에서 --no-worktree 는 거부한다.
# --no-worktree 는 현재 체크아웃을 작업 자리로 쓰는 옵션이라 TARGET_DIR 이 project_root(기본
# 브랜치)가 되고, 착수 기록 커밋이 기본 브랜치에 생긴다. 상태를 바꾸기 전에 막는다
# (--dry-run 도 같은 신호로 거부한다).
if [[ "$NO_WORKTREE" -eq 1 && "$DECISION" == "reinit_noattach" ]]; then
  echo "promote: '${SLUG}' 의 worktree 가 이미 $(printf '%q' "$WT_ALIVE_PATH") 에 있어 --no-worktree 를 쓸 수 없습니다 (상태 변경 없음)." >&2
  echo "  --no-worktree 는 현재 체크아웃을 이 작업 자리로 쓰는 옵션인데, 이 작업은 위 worktree 에서 진행 중입니다. 기록이 기본 브랜치에 만들어지는 것을 막기 위해 거부합니다." >&2
  echo "  --no-worktree 를 빼고 다시 실행하십시오 — 착수 기록이 그 worktree 의 fr 브랜치에 만들어집니다." >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# 여기부터는 mutating 결정(fresh · reinit · reinit_noattach · resume) 과, 아무것도 만들지
# 않고 10단계로만 가는 handoff_retry(D12) 다.
# ---------------------------------------------------------------------------
NEED_BRANCH=0; NEED_ATTACH=0; NEED_CONTENT=0
case "$DECISION" in
  fresh)           NEED_BRANCH=1; NEED_ATTACH=1; NEED_CONTENT=1 ;;
  reinit)          NEED_BRANCH=0; NEED_ATTACH=1; NEED_CONTENT=1 ;;
  reinit_noattach) NEED_BRANCH=0; NEED_ATTACH=0; NEED_CONTENT=1 ;;
  resume)          NEED_BRANCH=0; NEED_ATTACH=1; NEED_CONTENT=0 ;;
  # D12 — 브랜치·worktree·task-state 를 건드리지 않고 10단계(보호·기록·기동)로 간다.
  handoff_retry)   NEED_BRANCH=0; NEED_ATTACH=0; NEED_CONTENT=0 ;;
  carry_retry|launch_retry) NEED_BRANCH=0; NEED_ATTACH=0; NEED_CONTENT=0 ;;
esac

# I3 — 색인에 이미 등록된 worktree-path 를 우선한다. 인자 없이 재실행했는데 등록이
# 사라진 것뿐이라면(worktree 유실) 그 경로에 그대로 재생성한다 — 기본 경로로
# 조용히 "이사" 시키지 않는다. 인자로 다른 경로를 명시했는데 등록된 경로와 다르면
# 어느 쪽이 맞는지 사람이 정하게 한다(덮어쓰지 않는다).
IDX_WT_PATH="$(tasks_index_get "$SLUG" worktree-path 2>/dev/null)" || IDX_WT_PATH=""
if [[ "$NO_WORKTREE" -eq 1 ]]; then
  TARGET_DIR="$project_root"
elif [[ "$NEED_ATTACH" -eq 0 && -n "$WT_ALIVE_PATH" ]]; then
  # D2 (2026-09 final diff review) — reinit_noattach(worktree 는 이미 살아 있고
  # 내용만 미초기화)에서는 부착을 하지 않으므로 --worktree-path 인자나 기본 경로
  # 추정이 끼어들 자리가 없다. 실제로 등록된 위치(WT_ALIVE_PATH, git worktree list
  # 로 이미 확인됨)가 유일하게 옳은 대상이다 — 이걸 쓰지 않으면 명시 경로로 만든
  # 작업의 9단계가 존재하지 않는 기본 경로에서 죽고, I6 트랩이 그 잘못된 경로를
  # "보존 대상" 이라며 재개를 안내해 재시도 루프가 된다.
  TARGET_DIR="$WT_ALIVE_PATH"
elif [[ -n "$WORKTREE_PATH" ]]; then
  TARGET_DIR="$WORKTREE_PATH"
  if [[ -n "$IDX_WT_PATH" && "$IDX_WT_PATH" != "$TARGET_DIR" && "$NEED_ATTACH" -eq 1 ]]; then
    echo "promote: 색인에 등록된 경로(${IDX_WT_PATH})와 인자로 준 경로(${TARGET_DIR})가 다릅니다 (상태 변경 없음)." >&2
    echo "  등록된 경로를 쓰려면 --worktree-path 를 생략하세요." >&2
    echo "  정말 옮기려면 먼저 등록된 경로를 정리하세요(리뷰 턴 파일을 기본 체크아웃으로 복사한 뒤 지웁니다): $(rd_worktree_remove_cmd "$project_root" "$IDX_WT_PATH")" >&2
    exit 1
  fi
elif [[ -n "$IDX_WT_PATH" && "$NEED_ATTACH" -eq 1 ]]; then
  TARGET_DIR="$IDX_WT_PATH"
else
  TARGET_DIR="${WORKTREE_ROOT_BASE}/${SLUG}"
fi

# source-fr 값 (content 를 쓸 때만 필요). **dry-run exit 보다 앞에 둔다** — 읽기 전용
# 판정이라 dry-run 에서 실행해도 아무것도 바꾸지 않는 반면, 뒤에 두면 REQUEST.md 의
# `## Source FR` 을 해석할 수 없는 상태에서 `--dry-run` 이 exit 0 으로 "된다" 고 보고하고
# 실제 실행만 exit 1 로 실패한다 — 사전 점검이 실제와 정반대 신호를 내는 것이라, 점검을
# 믿고 착수한 사람이 그때 가서야 막힌다. `--source-fr` 명시 인자 경로는 인자 파싱 단계에서
# 이미 검증되므로 이 회귀는 REQUEST 추론 경로에만 있었다.
SOURCE_FR_VAL="-"
if [[ "$NEED_CONTENT" -eq 1 ]]; then
  if ! SOURCE_FR_VAL="$(resolve_source_fr)"; then
    if ! source_fr_request_missing "$project_root/REQUEST.md"; then
      echo "promote: REQUEST.md 의 Source FR 을 해석할 수 없어 중단합니다 (상태 변경 없음)." >&2
      echo "  REQUEST.md 를 고친 뒤 같은 명령을 다시 실행하세요." >&2
    fi
    exit 1
  fi
fi

# 중복 착수 확인 위치 ① (락 밖, 빠른 판정) — 새 착수에서 같은 FR·slug 의 다른 착수·발행·로컬 진행을 찾으면
# 아무것도 만들지 않고 멈춘다. --dry-run 도 같은 판정을 낸다(원격 조사는 공유 ref 를 바꾸지 않는다).
# 원격 조사 실패(rc 3)는 경고 뒤 계속한다 — 착수 표시를 건너뛰도록 CLAIM_SKIP 을 세운다.
CLAIM_SKIP=""
DUP_STEMS=""
case "$DECISION" in
  fresh|reinit|reinit_noattach)
    DUP_STEMS="$(dup_stems_from_source_fr "$SOURCE_FR_VAL")"
    _promote_dup_local_run "$DUP_STEMS"
    if [[ "$_dup_rc" -eq 1 ]]; then
      dup_stop_report "$SLUG" "$_dup_lines"
      exit 1
    elif [[ "$_dup_rc" -eq 3 ]]; then
      echo "promote: 중복 확인 경고 — 로컬 진행 확인을 하지 못했습니다. 확인 없이 진행합니다." >&2
      [[ -n "$_dup_why" ]] && echo "  사유: ${_dup_why}" >&2
    fi
    if [[ "$REMOTE_MODE" == "remote" ]]; then
      _promote_dup_scan_run "$DUP_STEMS"
      if [[ "$_dup_rc" -eq 1 ]]; then
        dup_stop_report "$SLUG" "$_dup_lines"
        exit 1
      elif [[ "$_dup_rc" -eq 3 ]]; then
        echo "promote: 중복 확인 경고 — 원격 중복 확인을 하지 못했습니다(${_dup_why}). 확인 없이 진행합니다 — 발행 요청 때 다시 확인합니다." >&2
        dup_timeout_hint "$_dup_why" >&2
        CLAIM_SKIP=1
      fi
    fi
    ;;
  resume|handoff_retry|carry_retry|launch_retry)
    # 이어 가기 — 같은 slug 의 다른 이력(claimed)이면 멈추고, 그 밖의 흔적은 경고만 낸다. 로컬 진행 확인은 하지 않는다
    # (이 작업 자신이 진행 중으로 나온다). 표시가 없거나 발행 뒤 남은 브랜치면 푸시 지점에서 올린다(CLAIM_CONT).
    CLAIM_CONT=""
    if [[ "$REMOTE_MODE" == "remote" ]]; then
      DUP_STEMS="$(_promote_task_stems)"
      _promote_dup_scan_run "$DUP_STEMS"
      if [[ "$_dup_rc" -eq 1 ]]; then
        if _promote_dup_has_claimed "$_dup_lines"; then
          dup_stop_report "$SLUG" "$_dup_lines"
          exit 1
        fi
        _promote_dup_trace_warn "$_dup_lines"
      elif [[ "$_dup_rc" -eq 3 ]]; then
        echo "promote: 중복 확인 경고 — 원격 중복 확인을 하지 못했습니다(${_dup_why}). 확인 없이 진행합니다 — 발행 요청 때 다시 확인합니다." >&2
        dup_timeout_hint "$_dup_why" >&2
        CLAIM_SKIP=1
      fi
      if [[ "$_dup_rc" -ne 3 ]]; then
        if [[ -z "$DUP_REMOTE_SLUG_OID" || "$DUP_REMOTE_SLUG_LEFTOVER" == 1 ]]; then
          CLAIM_CONT=1
        else
          _promote_dup_own_line
        fi
      fi
    fi
    ;;
esac

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "would ${DECISION}: fr-branch=${TARGET_BRANCH} worktree=${TARGET_DIR} (branch=${NEED_BRANCH} attach=${NEED_ATTACH} content=${NEED_CONTENT})"
  [[ "$AUTOPILOT" -eq 1 ]] && echo "promote: (dry-run) autopilot 표식을 기동 전에 둘 예정입니다."
  exit 0
fi

# 2. 공유 색인 락 — 실패하면 무변경 종료. rc 1(정상 점유 중)과 rc 2(owner 불확실 —
#    회수해야 풀린다)는 기다림으로 풀리는지가 다르므로 안내를 구분한다(2026-09 final
#    diff review I8). `tasks_lock_acquire` 자체가 rc 2 일 때 회수 명령을 stderr 로
#    이미 냈으므로 여기서는 그것을 참고하라고만 안내한다.
trap '_promote_lock_on_exit' EXIT
if tasks_lock_acquire promote "$SLUG"; then
  :
else
  _lock_rc=$?
  if [[ "$_lock_rc" -eq 2 ]]; then
    echo "promote: 락 상태가 불확실합니다 — 위 stderr 의 회수 안내대로 다른 프로세스가 없음을 확인한 뒤 회수하고 재시도하십시오." >&2
  else
    echo "promote: 다른 작업이 색인을 쓰는 중입니다 — 잠시 후 다시 시도하세요." >&2
  fi
  exit 1
fi
LOCK_HELD=1
# I6 — 이 트랩은 두 가지를 한다: ① 어떤 경로로 끝나든 락을 반드시 푼다 ② 착수 도중
# (branch 생성 ~ content 커밋) 실패하면 "무엇이 보존됐고 다음에 뭘 하면 되는지" 를
# 낸다(AC 15 밴드 2 — brief 208행). `_STEP789_DONE` 이 비어 있는데 rc≠0 이면 이 구간
# 안에서 죽은 것이다.
_STEP789_DONE=""
# macOS 기본 bash 3.2 는 set -e 와 EXIT trap 이 함께 있으면 미정의 변수로 죽을 때 종료 코드를 0 으로 둔다(trap 이 없으면 1).
#   그래서 끝까지 갔다는 표시(_DONE) 없이 0 으로 끝나면 실패로 바꾼다. trap 을 건 뒤의 정상 종료는 exit 0 대신 leave 로 한다.
#   TERM 같은 신호로 끝날 때도 trap 의 $? 가 0 일 수 있어 같은 안내가 나온다(TERM 의 종료 상태는 그대로다). 그래서 안내는 원인을 하나로 단정하지 않는다.
_DONE=0
leave() { _DONE=1; exit 0; }
_promote_on_exit() {
  local ec=$? died=0 rcs _exit_tmp
  rcs="(rc=${ec})"
  if [[ "$ec" -eq 0 && "$_DONE" -eq 0 ]]; then echo "promote: 명령이 중간에 멈췄습니다(위에 오류가 있으면 그 오류, 없으면 종료 신호 때문입니다). 끝나지 않은 것으로 보십시오." >&2; ec=1; died=1; rcs=""; fi
  if [[ "$ec" -ne 0 && -z "$_STEP789_DONE" ]]; then
    echo "promote: 착수 중 실패했습니다${rcs} — 이미 만든 branch·worktree 는 보존됩니다(지우지 않습니다)." >&2
    echo "  대상: fr-branch=${TARGET_BRANCH}, worktree=${TARGET_DIR}" >&2
    echo "  재개: 같은 명령을 다시 실행하십시오(다음 실행은 D11 판정 2·3 번으로 재개합니다)." >&2
  fi
  if [[ "$ec" -ne 0 && -n "${_CLAIM_PUSHING:-}" ]]; then
    _promote_row_unlaunched "$TASKS_CUT_REASON"
    # 행이 이미 있던 이어 가기는 세션이 있을 수 있으므로 멈춘 사실만 알린다.
    if tasks_row_is_cut "$SLUG"; then
      echo "promote: 착수 표시를 올리다 멈췄습니다. 세션은 아직 띄우지 않았습니다. 이어 가려면 같은 명령을 다시 실행하십시오." >&2
    else
      echo "promote: 착수 표시를 올리다 멈췄습니다." >&2
    fi
  fi
  # **`[[ cond ]] && { ... }` 를 함수의 마지막 문장으로 두지 않는다.** cond 가 거짓이면
  # 이 짧은-회로 표현 전체의 종료 상태가 nonzero 가 되고, EXIT 트랩 함수의 마지막
  # 문장이 nonzero 로 끝나면 **원래 스크립트의 실제 종료 코드(ec, 이미 위에서 잡아
  # 둔 값)를 밀어내고 그 nonzero 로 덮어쓴다** — 실측: `echo 완료` 로 정상 종료(rc=0)
  # 했는데도 이 트랩 때문에 최종 rc 가 1 이 됐다. `if` 로 감싸고 마지막에 `return 0`
  # 을 명시해 트랩 자신의 종료 상태가 실제 rc 에 영향을 주지 않게 한다.
  # 인계 파일 기록(10단계)·CURRENT_TASK.md 갱신·문서 이관·세션 기동 도중 끊기면 임시 파일이 남는다 — 지운다.
  for _exit_tmp in "${_HANDOFF_TMP:-}" "${_TASK_TMP:-}" "${_CARRY_TMP:-}" "${_LAUNCH_META:-}"; do
    if [[ -n "$_exit_tmp" ]]; then rm -f "$_exit_tmp"; fi
  done
  # LOCK_HELD 를 보지 않는다 — 명령 치환 안에서 락을 잡은 직후 끊기면 아직 0 이다. 남의 락은 tasks_lock_release 가 건드리지 않는다.
  tasks_lock_release || true
  LOCK_HELD=0
  if [[ "$died" -eq 1 ]]; then exit 1; fi
  # 시간 상한을 둔 원격 조회(_tp_run_bounded)는 Ctrl-C 를 받으면 130 으로 끝낸다 — 부른 셸도 멈추게 INT 로 끝낸다.
  if [[ "$ec" -eq 130 ]]; then
    echo "promote: Ctrl-C 로 명령이 중간에 멈췄습니다." >&2
    trap - INT; kill -INT $$
  fi
  return 0
}
_HANDOFF_TMP=""; _TASK_TMP=""; _LAUNCH_META=""; _CLAIM_PUSHING=""
trap '_promote_on_exit' EXIT

# I7 — 구형 단일 작업 흡수(spec D12)는 메인 락 안쪽, 판정 이후(= mutating 경로에서만)
# 실행한다. 판정 전에 실행하면 duplicate/published/ambiguous/divergent 로 끝나는
# "아무것도 바꾸지 않습니다" 호출에서도 색인이 이미 바뀔 수 있다(2026-09 final diff
# review I7). 이미 메인 락을 쥐고 있으므로 자체 락을 다시 잡지 않는다 — 흡수 실패는
# 삼키지 않고 stderr 로 알린다(단, 흡수 자체는 부가 기능이라 실패해도 착수를 막지
# 않는다).
# 흡수한 행의 `launch` 는 **`unknown`(확인 필요)** 입니다 — change spec 159행이 정한
# 원칙 「**기동 기록의 부재를 세션 부재로 해석하지 않는다**」의 한 사례입니다(review R5).
#
# 한때 이 값을 `none` 으로 바꾸려 했으나 **틀렸습니다.** 흡수의 발동 조건은 「기본
# worktree 의 task-state 가 `fr/*` 를 가리킴 + 그 slug 의 색인 행 없음」뿐이고, 이 조건은
# 두 가지 서로 다른 상황에서 참이 됩니다.
#   ① 색인·자동 기동이 생기기 전의 구형 배치 — 실제로 기동한 적이 없습니다.
#   ② **색인 파일 유실** — `--no-worktree` 로 착수한 작업은 기본 worktree 가 `fr/<slug>` 에
#      체크아웃돼 있고 그 task-state 가 `fr-branch=fr/<slug>` 이므로 앞 절반이 참이며,
#      `.git/rd-workflow/tasks.local` 이 사라지면 뒤 절반도 참이 됩니다. 그 작업은
#      `--no-worktree` 여도 `session_launch` 를 그대로 타므로(12 단계는 `NO_WORKTREE` 로
#      갈라지지 않습니다) **살아 있는 세션을 가질 수 있습니다.**
# 저장소 안에는 ①과 ②를 가를 증거가 없습니다(기동 사실은 herdr·herdr app 쪽에만 있고, 그 유일한
# 조회 수단인 `session_probe` 는 기동한 백엔드를 쓸 수 없는 셸에서 unknown 만 냅니다). 그래서 `none` 으로
# 단언하면 ②에서 **살아 있는 세션 위에 두 번째 세션을 띄웁니다** — 재착수 3경로에서
# `none` 은 「예약 후 기동 시도」이기 때문입니다(10 단계 ③).
#
# 틀렸을 때의 비용이 비대칭이므로 안전한 쪽으로 기웁니다: 확인 1회(`resolve-launch`,
# 세션을 조회할 수 없는 환경이면 `--assume-ended`) vs 살아 있는 작업 위 중복 기동.
_promote_absorb_legacy() {
  metadata_exists || return 0
  local legacy_branch legacy_slug have legacy_wt
  legacy_branch="$(metadata_read_field fr-branch)"
  case "$legacy_branch" in fr/*) ;; *) return 0 ;; esac
  legacy_slug="${legacy_branch#fr/}"
  git rev-parse --verify --quiet "refs/heads/${legacy_branch}" >/dev/null 2>&1 || return 0
  have="$(tasks_index_get "$legacy_slug" fr-branch 2>/dev/null)" || have=""
  [[ -n "$have" ]] && return 0
  legacy_wt="$(git worktree list --porcelain | LC_ALL=C awk -v b="$legacy_branch" '
    /^worktree /{p=$0; sub(/^worktree /,"",p); next}
    $0=="branch refs/heads/"b{print p; exit}')"
  if [[ -n "$legacy_wt" ]]; then
    tasks_index_upsert "$legacy_slug" fr-branch="$legacy_branch" worktree-path="$legacy_wt" checkout=yes launch=unknown \
      || echo "promote: 구형 작업(${legacy_slug}) 색인 흡수 실패 — 착수는 계속합니다." >&2
  else
    tasks_index_upsert "$legacy_slug" fr-branch="$legacy_branch" launch=unknown \
      || echo "promote: 구형 작업(${legacy_slug}) 색인 흡수 실패 — 착수는 계속합니다." >&2
  fi
}
_promote_absorb_legacy

# 이름 충돌 재검사 — 락 밖 검사 뒤 이 락을 얻기 전에 다른 promote 가 같은 이름의 작업을 등록했을 수 있다.
# 아직 branch·worktree 를 만들지 않았으므로 트랩의 「착수 중 실패」 안내를 내지 않게 표시한다.
if ! _promote_name_collision_check; then
  _STEP789_DONE=1
  exit 1
fi

# 중복 착수 확인 위치 ② (락 안, 최종 로컬 판정) — 같은 clone 의 두 promote 가 다른 slug 로 같은 FR 을
# 동시에 착수하면, 락을 먼저 쥔 쪽의 착수 기록이 락 해제 전에 끝나므로 뒤쪽이 여기서 멈춘다.
case "$DECISION" in
  fresh|reinit|reinit_noattach)
    _promote_dup_local_run "$DUP_STEMS"
    if [[ "$_dup_rc" -eq 1 ]]; then
      dup_stop_report "$SLUG" "$_dup_lines"
      _STEP789_DONE=1
      exit 1
    elif [[ "$_dup_rc" -eq 3 ]]; then
      echo "promote: 중복 확인 경고 — 로컬 진행 확인을 하지 못했습니다. 확인 없이 진행합니다." >&2
      [[ -n "$_dup_why" ]] && echo "  사유: ${_dup_why}" >&2
    fi
    ;;
esac

# 5. base-commit — 기본 브랜치 tip OID (branch 생성 시에만 실제로 쓰이지만, resolve 는
#    항상 해 둔다 — 새 브랜치의 시작점 판단에 쓰인다).
BASE_TIP="$(git rev-parse --verify "refs/heads/${DEFAULT_BRANCH}")" || {
  echo "promote: 기본 브랜치(${DEFAULT_BRANCH}) tip 을 확인할 수 없습니다." >&2
  exit 1
}

# 6. worktree 부모 디렉터리 준비. override 유무와 무관하게 없으면 만든다(2026-09
#    final diff review ①) — `mkdir -p` 는 비파괴적이라 `--worktree-path` 처럼 그
#    실행 1회에 한정된 명시 인자와 위험이 같지 않고, `worktree_root` 는 **이후 모든
#    착수의 기본값**이라 override 만 써도 매번 별도 mkdir 을 선행해야 하는 마찰이
#    생긴다(.gitignore 기본값 사용자에게는 없는 비대칭) — 이 프로젝트는 기술적
#    편의보다 최종 사용자의 편의를 우선한다. 오타 경로를 놓치지 않도록 새로 만들 때는
#    안내 한 줄을 낸다(순정 기본 경로는 항상 있던 동작이라 조용히 지나간다).
if [[ "$NO_WORKTREE" -ne 1 && "$TARGET_DIR" == "${WORKTREE_ROOT_BASE}/${SLUG}" && ! -d "$WORKTREE_ROOT_BASE" ]]; then
  mkdir -p "$WORKTREE_ROOT_BASE"
  [[ -n "$_WORKTREE_ROOT_OVERRIDE" ]] && echo "promote: worktree 기본 경로를 생성했습니다: ${WORKTREE_ROOT_BASE}" >&2
fi

# 7. branch 생성 (판정 1 에서만). 락을 기다리는 동안 다른 프로세스가 먼저 만들었을
#    수 있으므로(동시 착수 경합) 재확인한다 — raw git 오류로 죽는 대신 재시도 안내로
#    끝낸다(2026-09 final diff review 「동시 경합」 결정).
if [[ "$NEED_BRANCH" -eq 1 ]]; then
  if git rev-parse --verify --quiet "refs/heads/${TARGET_BRANCH}" >/dev/null 2>&1; then
    echo "promote: '${SLUG}' 는 락을 기다리는 동안 다른 프로세스가 이미 착수했습니다 — 다시 실행하십시오 (재판정)." >&2
    exit 1
  fi
  git branch "$TARGET_BRANCH" "$BASE_TIP"
  echo "promote: branch $TARGET_BRANCH 생성 (base=${BASE_TIP})"
fi

# _promote_manual_lag_notice <worktree> — 반영 방식 manual 인 submodule 의 gitlink 가 팀 원격 기본 브랜치 끝과 다르면 알린다
#   (FR archive-gitlink-team-default-branch). manual 방식은 팀 반영을 사용자가 하므로 gitlink 가 지난 작업 커밋에 남을 수 있고,
#   새 worktree 의 submodule 은 그 gitlink 로 시작한다. gitlink 는 옮기지 않는다 — 옮기면 작업 diff 에 gitlink 변경이 섞이고
#   리뷰 기준점이 바뀐다. 알림과 명령 전문만 낸다. 판정하지 못하면 한 줄로 알리고 착수는 계속한다. 항상 rc 0.
_PROMOTE_LAG_WT=""
_promote_manual_lag_notice() {
  local wt="$1" raw rec path gl mode base bp rc st br tip cnt dir qd wb
  # 이 저장소의 gitlink 만 본다(submodule 안의 중첩 submodule 은 대상이 아니다). -z 출력이라 경로를 그대로 읽는다.
  raw="$(mktemp "${TMPDIR:-/tmp}/rd-promote-lag.XXXXXX")" || return 0
  # 목록은 열자마자 지우고 fd 로만 쓴다 — 원격을 비교하는 도중 신호로 끝나도 남지 않는다.
  {
    rm -f "$raw"
    git -C "$wt" ls-tree -r -z HEAD >&6 2>/dev/null || return 0
    while IFS= read -r -d '' rec; do
      [[ "$rec" == "160000 commit "* && "$rec" == *$'\t'* ]] || continue
      path="${rec#*$'\t'}"; gl="${rec%%$'\t'*}"; gl="${gl##* }"
      rc=0; mode="$(tp_config "$wt" "$path" mode 2>/dev/null)" || rc=$?
      [[ "$rc" -eq 0 && "$mode" == manual ]] || continue
      rc=0; base="$(tp_config "$wt" "$path" base 2>/dev/null)" || rc=$?
      [[ "$rc" -eq 0 ]] || base=""
      dir="$wt/$path"
      _rd_is_repo_root "$dir" || continue
      echo "promote: submodule ${path} 의 gitlink 를 팀 기본 브랜치와 비교합니다 (git ls-remote, 최대 ${RD_TP_LAG_TIMEOUT:-20}초)" >&2
      # 명령 치환 없이 부른다 — 하위 셸이면 실패 원인(_TP_LAG_CAUSE)이 돌아오지 않는다.
      rc=0; tp_manual_lag "$dir" "$gl" "$base" >/dev/null || rc=$?
      if [[ "$rc" -ne 0 ]]; then
        echo "promote: submodule ${path} 를 팀 기본 브랜치와 비교하지 못해 알림을 건너뜁니다 — ${_TP_LAG_CAUSE}" >&2
        continue
      fi
      IFS=$'\t' read -r st br tip cnt <<<"$_TP_LAG_RESULT"
      [[ "$st" != same ]] || continue
      rc=0; bp="$(tp_config "$wt" "$path" branch_prefix 2>/dev/null)" || rc=$?
      [[ "$rc" -eq 0 ]] || bp=""
      qd="$(printf '%q' "$dir")"; wb="$(printf '%q' "${bp}${SLUG}")"
      {
        if [[ "$st" == behind ]]; then
          echo "promote: 주의 — submodule ${path} 의 gitlink ${gl:0:7} 가 팀 기본 브랜치 origin/${br} 끝(${tip:0:7})보다 ${cnt} 커밋 뒤입니다 (반영 방식 manual)."
        else
          echo "promote: 주의 — submodule ${path} 의 gitlink ${gl:0:7} 는 팀 기본 브랜치 origin/${br} 에 없는 커밋입니다 (반영 방식 manual, 기본 브랜치 끝 ${tip:0:7})."
        fi
        echo "promote:   이 worktree 의 submodule 은 그 커밋에서 시작합니다. promote 는 gitlink 를 옮기지 않습니다."
        # FETCH_HEAD 로 딴다 — 단일 브랜치 복제는 fetch origin <브랜치> 뒤에도 origin/<브랜치> 가 생기지 않는다.
        echo "promote:   팀 기본 브랜치 끝에서 작업 브랜치를 따려면: git -C ${qd} fetch origin $(printf '%q' "refs/heads/$br") && git -C ${qd} switch --no-overwrite-ignore -c ${wb} FETCH_HEAD"
      } >&2
    done <&7
  } 6>"$raw" 7<"$raw"
  return 0
}

# 8. worktree 부착
if [[ "$NEED_ATTACH" -eq 1 ]]; then
  if [[ "$NO_WORKTREE" -eq 1 ]]; then
    git switch -q "$TARGET_BRANCH"
    echo "promote: 현재 체크아웃을 $TARGET_BRANCH 로 전환 (--no-worktree)"
  else
    git worktree add "$TARGET_DIR" "$TARGET_BRANCH"
    echo "promote: worktree $TARGET_DIR 생성 ($TARGET_BRANCH)"
  fi
fi

# 8b. submodule 받기 — 받다가 끊긴 착수를 이어 갈 때(reinit_noattach)도 한다. 이미 받은 것은 건너뛴다.
# 새 worktree 의 submodule 은 메인 체크아웃에서 초기화된 것만 메인을 원천으로 받는다. 나머지는 비워 둔다.
# 실패해도 착수는 계속한다 — submodule 없이 작업하는 사용자도 있고, 받기 실패가 작업 착수를 막을 이유는 아니다.
if [[ "$NO_WORKTREE" -ne 1 && ( "$NEED_ATTACH" -eq 1 || "$NEED_CONTENT" -eq 1 ) && -f "${TARGET_DIR}/.gitmodules" ]]; then
  echo "promote: submodule 을 메인 체크아웃에서 받습니다" >&2
  _sub_rc=0
  _sub_empty="$(trap 'exit 130' INT; RD_SUBMODULE_REMOTE_BUDGET="${RD_SUBMODULE_REMOTE_TIMEOUT:-120}" rd_submodule_fill "$TARGET_DIR" "$MAIN_WT_PATH" main-only)" || rd_int_rc $? || _sub_rc=$?
  if [[ "$_sub_rc" == 0 ]]; then
    echo "promote: submodule 준비 완료"
  else
    {
      echo "promote: submodule 준비 실패 — 착수는 계속합니다"
      echo "  복구: cd $(printf '%q' "$TARGET_DIR") && bash rd-workflow/scripts/rd submodule init"
    } >&2
  fi
  # 일부 경로가 실패해도 나머지 경로는 처리하므로, 비워 둔 경로는 성공 여부와 상관없이 알린다.
  if [[ -n "$_sub_empty" ]]; then
    {
      echo "promote: 메인 체크아웃에서 초기화하지 않은 submodule 은 비워 두었습니다: $(printf '%s\n' "$_sub_empty" | awk 'NR>1{printf ", "}{printf "%s",$0}')"
      echo "  필요하면 worktree 에서: bash rd-workflow/scripts/rd submodule init [<경로>...]"
    } >&2
  fi
  # 팀 원격 비교는 작업 락을 푼 뒤에 한다(11단계 뒤) — 느린 원격이 다른 작업의 착수·발행을 막지 않게 한다.
  _PROMOTE_LAG_WT="$TARGET_DIR"
fi

# 9. 그 worktree 안에서 task-state + CURRENT_TASK.md 작성 → 커밋 (판정 1·2·3 에서만.
#    resume 은 이미 committed 된 값을 그대로 보존한다 — 다시 쓰지 않는다.)
if [[ "$NEED_CONTENT" -eq 1 ]]; then
  TASK_FILE="${TARGET_DIR}/CURRENT_TASK.md"
  [[ -f "$TASK_FILE" ]] || { echo "promote: ${TASK_FILE} 없음 — 중단" >&2; exit 1; }

  # 이 worktree 는 방금 새로 만들었거나(fresh) 물려받은/미초기화 상태(reinit·
  # reinit_noattach) 이므로 항상 baseline 에서 다시 쓴다 — "이전 작업 잔여 보존" 을
  # 걱정할 필요가 없다(그런 경우는 이미 resume/duplicate 로 걸러졌다).
  emit_current_task_baseline > "$TASK_FILE"
  _TASK_TMP="${TASK_FILE}.promote.tmp"
  if ! awk -v bw="$TARGET_BRANCH" -v st="$STATUS_VAL" -v slug="$SLUG" '
    BEGIN { sec="" }
    /^## Branch \/ Worktree/ { print; sec="bw"; next }
    /^## Status/             { print; sec="st"; next }
    /^## Short Title/        { print; sec="slug"; next }
    /^## /                   { sec=""; print; next }
    sec=="bw" && /^[^#]/      { print bw; sec=""; next }
    sec=="st" && /^[^#]/      { print st; sec=""; next }
    sec=="slug" && /^[^#]/    { print slug; sec=""; next }
    { print }
  ' "$TASK_FILE" > "$_TASK_TMP"; then
    rm -f "$_TASK_TMP"
    echo "promote: CURRENT_TASK.md 갱신본 생성 실패 — 중단" >&2; exit 1
  fi
  mv "$_TASK_TMP" "$TASK_FILE"
  _TASK_TMP=""

  SFR_LIST="$(source_fr_split "${SOURCE_FR_VAL:--}" "$TARGET_DIR")"
  SFR_BODY="$(source_fr_mirror_body "$SFR_LIST")"
  if ! _task_section_write_list "Source FR" "$SFR_BODY" "$TASK_FILE"; then
    echo "promote: CURRENT_TASK.md Source FR 갱신본 생성 실패 — 중단" >&2; exit 1
  fi

  # task-state — TASK_STATE_PATH 를 이 worktree 로 잠시 돌려서 기존 helper 를 그대로 쓴다.
  _SAVED_TSP="$TASK_STATE_PATH"
  TASK_STATE_PATH="${TARGET_DIR}/rd-workflow-workspace/.lifecycle/task-state"
  _PROMOTE_FROM_STATUS="$(state_read_field "status")"
  state_write_fields \
    "short-title=${SLUG}" "status=${STATUS_VAL}" "fr-branch=${TARGET_BRANCH}" \
    "worktree-path=${TARGET_DIR}" "source-fr=${SOURCE_FR_VAL:--}" \
    "created-at=$(date +%Y-%m-%d-%H%M)" ${GOAL_TARGET:+"target-branch=${GOAL_TARGET}"}
  # 일반 작업의 task-state 에는 target-branch 줄을 두지 않는다(남아 있으면 이 worktree 가 루프 작업으로 판정된다).
  if [[ -z "$GOAL_TARGET" ]] && grep -q '^target-branch=' "$TASK_STATE_PATH" 2>/dev/null; then
    awk -F'=' '$1!="target-branch"' "$TASK_STATE_PATH" > "${TASK_STATE_PATH}.tb.$$" && mv "${TASK_STATE_PATH}.tb.$$" "$TASK_STATE_PATH"
  fi
  # 새 회차의 첫 전이는 이 worktree(TARGET_DIR)의 short-title(SLUG)에 귀속시킨다
  # (change-spec D4-2) — TASK_STATE_PATH 가 아직 TARGET_DIR 을 가리키는 이 구간
  # 안에서(복원 이전에) 호출한다. 복원 후 호출하면 promote.sh 를 부른 worktree 에
  # 잘못 기록된다(spec/plan review 준비 Review Focus).
  state_log_stage_transition "$SLUG" "$_PROMOTE_FROM_STATUS" "$STATUS_VAL"
  state_write_base_commit "$BASE_TIP" || {
    echo "promote: base-commit 을 기록하지 못했습니다 — diff review 의 base 자동 판정이 fr-branch 에만 의존합니다." >&2
  }
  TASK_STATE_PATH="$_SAVED_TSP"

  # stage_metrics.tsv 는 best-effort 로 기록되므로(로그 실패해도 promote 자체는
  # 계속돼야 한다) 존재할 때만 pathspec 목록에 추가한다 — 존재하지 않는 pathspec 을
  # `git add` 에 넘기면 nonzero 로 실패해 `&&` 체인이 깨진다(change-spec D6-1).
  _PROMOTE_COMMIT_PATHS=(CURRENT_TASK.md rd-workflow-workspace/.lifecycle/task-state)
  [[ -f "${TARGET_DIR}/rd-workflow-workspace/.lifecycle/stage_metrics.tsv" ]] \
    && _PROMOTE_COMMIT_PATHS+=(rd-workflow-workspace/.lifecycle/stage_metrics.tsv)

  ( cd "$TARGET_DIR" \
    && git add "${_PROMOTE_COMMIT_PATHS[@]}" \
    && if ! git diff --cached --quiet -- "${_PROMOTE_COMMIT_PATHS[@]}"; then
         # pathspec 을 반드시 붙인다. `--no-worktree` 착수는 사용자의 기존 체크아웃과
         # **index 를 공유**하므로, 경로 한정이 없으면 사용자가 미리 staged 해 둔 무관한
         # 파일이 lifecycle 착수 커밋에 딸려 들어가고 그의 index 에서도 사라진다.
         git commit -q -m "chore(lifecycle): ${SLUG} 작업 착수 — task-state·CURRENT_TASK 기록" \
           -- "${_PROMOTE_COMMIT_PATHS[@]}"
       fi )
fi

# D9 — 낡은 인계 파일 정리. 새로 작업 내용을 쓴 호출인데 --handoff 가 없으면, 같은
# 체크아웃에 남은 이전 작업의 handoff.md 를 지운다(--no-worktree 는 기본 체크아웃을
# 재사용한다). 그대로 두면 새 세션이 이전 작업의 결정을 읽는다. 지우지 못하면 기동
# 전에 중단한다.
if [[ "$NEED_CONTENT" -eq 1 && -z "$HANDOFF_SRC" ]]; then
  _stale_handoff="$(session_handoff_file_path "$TARGET_DIR")"
  if [[ -e "$_stale_handoff" ]] && ! rm -f "$_stale_handoff"; then
    echo "promote: 이전 작업의 인계 파일을 지우지 못했습니다: ${_stale_handoff} — 직접 지운 뒤 같은 명령을 다시 실행하세요." >&2
    exit 1
  fi
fi

_STEP789_DONE=1

# 목표 루프 작업은 대상 기록을 루프 기록에도 남기고(goal-loop spec D2 — archive 가 task-state·색인·루프 기록 셋을 대조한다),
# 원격에는 착수 표시를 올리지 않는다(원격에는 루프 브랜치와 발행 태그만 올린다).
if [[ -n "$GOAL_TARGET" ]]; then
  if [[ "$NEED_CONTENT" -eq 1 ]]; then
    bash "$SCRIPT_DIR/../goal_loop.sh" _event "$GOAL_TARGET" "$SLUG" promoted "$TARGET_BRANCH" || true
  fi
  if [[ "$REMOTE_MODE" == "remote" ]]; then
    CLAIM_SKIP=1
    echo "promote: 착수 표시 — 목표 루프 작업은 원격에 착수 표시(fr/${SLUG})를 올리지 않습니다."
  fi
fi

# 착수 표시 — 착수 커밋 하나를 원격 fr/<slug> 에 올린다(spec D3·D4). 2단계 공유 락 안이다.
#   새 착수는 항상, 이어 가기는 표시가 없거나 발행 뒤 남은 브랜치일 때(CLAIM_CONT). 반환 1(동시 착수)이면 세션 없이 멈춘다.
if [[ "$REMOTE_MODE" == "remote" && -z "$CLAIM_SKIP" ]] \
   && { [[ "$NEED_CONTENT" -eq 1 ]] || [[ "${CLAIM_CONT:-}" == 1 ]]; }; then
  _CLAIM_PUSHING=1
  _promote_claim_push || {
    # 동시 착수로 밀렸다 — 안내하는 promote_rollback.sh --task 가 이 작업을 찾도록 색인 행을 남긴다.
    _CLAIM_PUSHING=""
    _promote_row_unlaunched
    exit 1
  }
  _CLAIM_PUSHING=""
fi

# 9.5 문서 이관 — 착수 커밋 직후, 색인·기동 판정 전. 실패하면 exit 4 로 기동 없이 멈춘다.
_promote_carry_docs "$TARGET_DIR"

# 10. 색인에 행 추가 + 기동 판정 (AC 7 — 이미 진행 중일 수 있는 기존 launch 값을 먼저
#     본다. 그러지 않으면 worktree 등록만 잃은 살아 있는 세션 위에 새 세션이 덧붙는다
#     — 2026-09 final diff review C1):
#       ① launch=ok 이고 session_probe 가 alive → 재사용 안내만 하고 기동하지 않는다
#       ② launch 가 launching·unknown(확인 필요), 또는 launch=ok 인데 probe 가
#          unknown(조회 불가 — alive 도 dead 도 아님) → 확인 전에는 기동하지 않는다
#       ③ 그 밖(none·failed·빈 값, 또는 launch=ok 인데 probe=dead) → 예약 후 기동을 시도한다
#
# **probe 의 unknown 을 dead 로 취급하지 않는다** (2026-09 final diff review D3) —
# 그러면 색인의 launch=unknown 은 막으면서 probe 의 unknown 은 통과시키는 비일관이
# 되고, C1 이 막으려던 "살아 있는 세션 위에 두 번째 세션" 이 probe 경로로 재발한다.
_NW_FLAG=""
[[ "$NO_WORKTREE" -eq 1 ]] && _NW_FLAG="yes"

_EXISTING_LAUNCH="$(tasks_index_get "$SLUG" launch 2>/dev/null)" || _EXISTING_LAUNCH=""
_SKIP_LAUNCH_REASON=""
case "$_EXISTING_LAUNCH" in
  launching|unknown)
    _SKIP_LAUNCH_REASON="이전 기동 결과가 아직 확인되지 않았습니다(launch=${_EXISTING_LAUNCH})"
    ;;
  ok)
    _probe="$(session_probe "$SLUG" "$TARGET_DIR" "$(tasks_index_get "$SLUG" launch-backend 2>/dev/null || true)")"
    case "$_probe" in
      alive)   _SKIP_LAUNCH_REASON="이미 살아 있는 세션이 있습니다" ;;
      unknown) _SKIP_LAUNCH_REASON="세션 생존 여부를 확인할 수 없습니다(probe=unknown)" ;;
    esac
    ;;
esac

# 인계 파일 기록 (change spec D2~D4) — 기동 판정 **직후, 색인 upsert 직전**, 락 안에서
# 한다. 기동 뒤에 쓰면 새 세션이 결정 없이 출발한다(FR 본질). 색인 upsert 뒤에 쓰면
# 기록 실패가 launch=launching 을 남겨 재시도를 막는다. 그래서 여기서 실패하면 색인을
# 건드리지 않은 채 exit 1 한다(락은 EXIT 트랩이 푼다).
#   D3 — 기동을 건너뛸 사유가 있으면(살아 있거나 미확정인 세션) 그 세션이 읽고 있을
#   파일을 바꾸지 않는다. 판정을 복제하지 않고 위 _SKIP_LAUNCH_REASON 을 그대로 쓴다.
#   D4 — 같은 디렉터리의 임시 파일에 cp → cmp -s 로 원본 대조 → mv. cp 만으로는 부분
#   기록을 성공으로 칠 수 있다.
_HANDOFF_TMP=""
_promote_handoff_fail() {  # <원인>
  if [[ -n "$_HANDOFF_TMP" ]]; then
    rm -f "$_HANDOFF_TMP"
    _HANDOFF_TMP=""
  fi
  # 수동 명령을 만들면 선택·CLI 확인(claude --help)이 돈다 — 작업 색인 락을 쥔 채 기다리지 않게 먼저 푼다.
  # EXIT 정리는 LOCK_HELD=0 이라 다시 풀지 않는다.
  [[ "${LOCK_HELD:-0}" -eq 1 ]] && { tasks_lock_release; LOCK_HELD=0; }
  echo "promote: 인계 파일을 기록하지 못했습니다 — ${1} (색인·기동은 건드리지 않았습니다)." >&2
  echo "  작업 디렉터리: ${TARGET_DIR}" >&2
  echo "  복구 방법 중 하나를 고르세요:" >&2
  echo "    1) worktree 방식이면 같은 명령을 다시 실행합니다(살아 있는 worktree 에 인계만 다시 기록합니다)." >&2
  echo "    2) 직접 복사한 뒤 아래 명령으로 세션을 엽니다:" >&2
  echo "       cp $(printf '%q' "$HANDOFF_SRC") $(printf '%q' "$_handoff_dst")" >&2
  if [[ "$SESSION_AGENT" == claude ]]; then echo "       $(session_launch_command "$TARGET_DIR" "$SLUG")" >&2
  else echo "       $(session_launch_command "$TARGET_DIR" "$SLUG" "$MS_SAG_MODEL_ARG" "$MS_SAG_EFFORT_ARG" "$SESSION_AGENT")" >&2; fi
  exit 1
}
_promote_write_handoff() {
  _handoff_dst="$(session_handoff_file_path "$TARGET_DIR")"
  if [[ -n "$_SKIP_LAUNCH_REASON" ]]; then
    echo "promote: ${_SKIP_LAUNCH_REASON} — 인계 파일을 바꾸지 않습니다 (상태 변경 없음)." >&2
    echo "  기존 기록: ${_handoff_dst}" >&2
    echo "  확인: bash rd-workflow/scripts/rd task resolve-launch ${SLUG}" >&2
    exit 1
  fi
  local dir
  dir="$(dirname "$_handoff_dst")"
  _HANDOFF_TMP="$(mktemp "${dir}/handoff.md.XXXXXX")" || {
    _HANDOFF_TMP=""
    _promote_handoff_fail "임시 파일을 만들 수 없습니다(mktemp rc≠0, 대상 ${dir})"
  }
  cp "$HANDOFF_SRC" "$_HANDOFF_TMP" || _promote_handoff_fail "원본을 임시 파일로 복사하지 못했습니다(${HANDOFF_SRC})"
  cmp -s "$HANDOFF_SRC" "$_HANDOFF_TMP" || _promote_handoff_fail "복사본이 원본과 다릅니다(부분 기록)"
  # 대상이 디렉터리(또는 디렉터리를 가리키는 링크)면 mv 가 임시 파일을 그 **안으로**
  # 옮기고 성공한다. 그러면 고정 경로에는 인계 파일이 없는데 "ok" 를 내고 기동하고,
  # 전달 단계가 경로 줄을 조용히 뺀다 — FR 본질 그대로다. 일반 파일이 아닌 대상은
  # mv 전에 거부한다(`mv -T` 는 GNU 전용이라 쓰지 않는다).
  if [[ -d "$_handoff_dst" ]] || { [[ -e "$_handoff_dst" || -L "$_handoff_dst" ]] && [[ ! -f "$_handoff_dst" ]]; }; then
    _promote_handoff_fail "인계 파일 자리가 일반 파일이 아닙니다(디렉터리·깨진 링크 등: ${_handoff_dst}) — 그 항목을 치운 뒤 복구하십시오"
  fi
  mv "$_HANDOFF_TMP" "$_handoff_dst" || _promote_handoff_fail "임시 파일을 인계 파일 자리로 옮기지 못했습니다"
  _HANDOFF_TMP=""
  # 성공은 실제 자리에 원본과 같은 일반 파일이 놓인 뒤에만 낸다.
  if [[ ! -f "$_handoff_dst" ]] || ! cmp -s "$HANDOFF_SRC" "$_handoff_dst"; then
    _promote_handoff_fail "옮긴 뒤 인계 파일 자리의 내용이 원본과 다릅니다(${_handoff_dst})"
  fi
  echo "promote: 인계 기록 — ok (${_handoff_dst})"
}
if [[ -n "$HANDOFF_SRC" ]]; then
  _promote_write_handoff
fi

LAUNCH_TOKEN=""
if [[ -n "$_SKIP_LAUNCH_REASON" ]]; then
  echo "promote: ${_SKIP_LAUNCH_REASON} — 새로 기동하지 않습니다." >&2
  echo "  확인: bash rd-workflow/scripts/rd task resolve-launch ${SLUG}" >&2
  echo "promote: 기존 세션의 모델은 확인하지 않습니다 — 새 기동이 없습니다(${_SKIP_LAUNCH_REASON})."
  tasks_index_upsert "$SLUG" fr-branch="$TARGET_BRANCH" worktree-path="$TARGET_DIR" checkout=yes \
    ${_NW_FLAG:+no-worktree="$_NW_FLAG"} ${GOAL_TARGET:+target-branch="$GOAL_TARGET"}
else
  LAUNCH_TOKEN="$(date -u '+%Y-%m-%d-%H%M')-$$"
  # 기동 대상 백엔드는 예약과 같은 upsert 에 남긴다(spec D2). 기동 도중 끝나거나 결과를 기록하지
  # 못해도 resolve-launch 가 올바른 대상을 조회한다. `none` 도 써서 이전 기동의 값을 덮어쓴다.
  # 깊이 1 제한: herdr·hc 는 RD_CHILD_SESSION 으로, Orca 는 세션 정체로 자식을 가린다(change spec D6).
  _CHILD_DETECTED=""
  if [[ -n "${RD_CHILD_SESSION:-}" ]]; then _LAUNCH_BACKEND="none"
  else
    _LAUNCH_BACKEND="$(session_launch_backend)"
    if [[ "$_LAUNCH_BACKEND" == "orca" ]] && session_is_orca_child; then _LAUNCH_BACKEND="none"; _CHILD_DETECTED=1; fi
  fi
  # 호출 세션 식별(D2) — 백엔드가 herdr·hc·orca 일 때만 남긴다. 값이 비면 쓰지 않는다.
  #   자식 세션은 위에서 백엔드가 `none` 이 되므로 여기서 따로 거르지 않는다.
  _CALLER_KV=()
  _caller_id=""
  case "$_LAUNCH_BACKEND" in
    herdr) _caller_id="${HERDR_PANE_ID:-}" ;;
    hc)    _caller_id="${HC_TERMINAL_ID:-}" ;;
    orca)  _caller_id="${ORCA_TERMINAL_HANDLE:-${ORCA_AGENT_SESSION_ID:-}}" ;;
  esac
  if [[ -n "$_caller_id" ]]; then
    _CALLER_KV=(caller-backend="$_LAUNCH_BACKEND" caller-id="$_caller_id")
  fi
  # 실행 AI — claude 가 아니면 남기고, claude 인데 옛 행에 값이 남아 있으면 덮어쓴다(기본값이면 색인 모양이 그대로다).
  _AGENT_KV=()
  if [[ "$SESSION_AGENT" != claude || -n "$(tasks_index_get "$SLUG" agent 2>/dev/null || true)" ]]; then _AGENT_KV=(agent="$SESSION_AGENT"); fi
  # 끊긴 표식은 기동을 예약할 때 지운다 — 남으면 기동 도중 끊긴 작업에 resolve-launch 가 「세션을 띄우지 않음」 으로 알린다.
  if tasks_row_is_cut "$SLUG"; then _AGENT_KV+=(launch-reason=); fi
  tasks_index_upsert "$SLUG" fr-branch="$TARGET_BRANCH" worktree-path="$TARGET_DIR" checkout=yes \
    ${_NW_FLAG:+no-worktree="$_NW_FLAG"} launch=launching launch-token="$LAUNCH_TOKEN" launch-backend="$_LAUNCH_BACKEND" \
    ${_CALLER_KV[@]+"${_CALLER_KV[@]}"} ${_AGENT_KV[@]+"${_AGENT_KV[@]}"} ${GOAL_TARGET:+target-branch="$GOAL_TARGET"}
fi

# 11. 락 해제 — 세션 기동보다 앞선다(예약은 이미 기록됐다). 기동은 락 밖에서 돈다 —
#     기동 무응답이 다른 작업의 착수·마감을 막지 않게 한다.
[[ "${LOCK_HELD:-0}" -eq 1 ]] && { tasks_lock_release; LOCK_HELD=0; }

# 11b. 반영 방식 manual 인 submodule 의 gitlink 를 팀 기본 브랜치와 비교해 알린다(락 밖, 8단계에서 새 worktree 를 만들었을 때만).
[[ -z "${_PROMOTE_LAG_WT:-}" ]] || _promote_manual_lag_notice "$_PROMOTE_LAG_WT"

# 12. 세션 기동 (락 밖). **판정을 복제하지 않고 항상 session_launch 를 부른다** —
#     자동 기동을 지원하지 않는 환경이거나 이미 자식 세션이면 그 함수 자신이 그것을 판단해
#     수동 기동 명령을 stderr 로 내고 none 을 반환한다. promote 가 그 판단을 앞에서 복제해
#     조건이 거짓일 때 아예 부르지 않으면, 이 템플릿을 쓰는 대다수(자동 기동을 지원하지 않는 환경)가
#     수동 기동 명령을 못 본 채 worktree 만 남는다(2026-09 final diff review I5).
#     결과 기록은 락을 다시 잡아 **token 이 같을 때만** 반영한다.
# autopilot 표식 — 세션 기동 전에 둔다(인계 문구가 기동 시점에 표식을 본다). 실패해도 계속한다.
if [[ "$AUTOPILOT" -eq 1 ]]; then
  _ap_err=""
  if _ap_err="$(bash "${TARGET_DIR}/rd-workflow/scripts/autopilot_driver.sh" begin 2>&1 >/dev/null)"; then
    echo "promote: autopilot 표식 — ok"
  else
    echo "promote: autopilot 표식 — 실패(${_ap_err%%$'\n'*}) — 인계 문구에 autopilot 지시가 빠집니다"
  fi
fi

if [[ -n "$LAUNCH_TOKEN" ]]; then
  REQUEST_HANDOFF_PATH="${TARGET_DIR}/REQUEST.md"
  # 모델·effort 선택과 출처 줄 — 락 밖에서 한다(선택이 claude --help 를 부른다, spec D8). 새 기동이 없는 경로는 여기 오지 않는다.
  session_launch_selection --agent "$AGENT_FLAG" || session_launch_selection
  [[ -z "$SL_AGENT_LINE" ]] || echo "promote: ${SL_AGENT_LINE}"
  echo "promote: ${SL_LINE}"
  # session_launch 가 만든 탭 식별자를 임시 파일로 받는다(stdout 은 결과 한 줄 계약이라 쓰지 않는다).
  _LAUNCH_META="$(mktemp "${TMPDIR:-/tmp}/rd-launch-meta.XXXXXX" 2>/dev/null)" || _LAUNCH_META=""
  LAUNCH_RESULT="$(RD_LAUNCH_META_FILE="$_LAUNCH_META" RD_CHILD_DETECTED="$_CHILD_DETECTED" session_launch "$TARGET_DIR" "$SLUG" "$REQUEST_HANDOFF_PATH" "$SL_MODEL" "$_LAUNCH_BACKEND" "$SL_EFFORT" "$SL_AGENT")"
  _LAUNCH_TAB=""; _LAUNCH_PANE=""; _LAUNCH_REASON=""; _LAUNCH_HANDOFF=""
  if [[ -n "$_LAUNCH_META" && -f "$_LAUNCH_META" ]]; then
    _LAUNCH_TAB="$(sed -n 's/^launch-tab=//p' "$_LAUNCH_META" | head -n 1)"
    _LAUNCH_PANE="$(sed -n 's/^launch-pane=//p' "$_LAUNCH_META" | head -n 1)"
    # 기동·인계 사유(확인 실패, Enter 복구) — 호출 세션이 출력 끝만 봐도 남도록 색인 행과 결과 줄에 싣는다.
    _LAUNCH_REASON="$(sed -n 's/^launch-reason=//p' "$_LAUNCH_META" | tail -n 1)"
    # 인계 전달 상태(unsent·uncertain·sent) — resolve-launch 가 재전달 모드를 고르는 근거다.
    _LAUNCH_HANDOFF="$(sed -n 's/^launch-handoff=//p' "$_LAUNCH_META" | tail -n 1)"
    rm -f "$_LAUNCH_META"
    _LAUNCH_META=""
  fi
  # 락은 유한 재시도한다 — rc=1(다른 명령이 잠깐 점유)만 0.25초 간격 최대 20회(약 5초).
  # rc=2(점유자 불확실)는 기다려도 풀리지 않으므로 즉시 중단한다. 재시도 중 stderr 는
  # 모아 두었다가 끝내 실패했을 때만 낸다(일시 경합 때 점유 안내가 20번 찍히지 않게).
  _rec_ok=0
  _lock_rc=1
  _lock_err=""
  for _try in $(seq 1 20); do
    _lock_rc=0
    _lock_err="$(tasks_lock_acquire promote "$SLUG" 2>&1 >/dev/null)" || _lock_rc=$?
    [[ "$_lock_rc" -eq 1 ]] || break
    sleep 0.25
  done
  if [[ "$_lock_rc" -eq 0 ]]; then
    LOCK_HELD=1   # 기록 중에 죽으면 EXIT trap 이 이 락도 푼다
    _cur_token="$(tasks_index_get "$SLUG" launch-token 2>/dev/null)" || _cur_token=""
    if [[ "$_cur_token" == "$LAUNCH_TOKEN" ]]; then
      # 새 기동이므로 launch-tab 은 항상 덮어쓴다 — 값이 없으면 빈 값으로 옛 탭을 가리키지 않게 한다.
      # launch-reason·launch-handoff 도 새 기동마다 덮어쓴다 — 값이 없으면 빈 값으로 앞선 기동의 값을 지운다.
      tasks_index_upsert "$SLUG" launch="$LAUNCH_RESULT" launch-tab="$_LAUNCH_TAB" launch-pane="$_LAUNCH_PANE" \
        launch-reason="$_LAUNCH_REASON" launch-handoff="$_LAUNCH_HANDOFF"
    fi
    tasks_lock_release
    LOCK_HELD=0
    _rec_ok=1
  else
    [[ -n "$_lock_err" ]] && printf '%s\n' "$_lock_err" >&2
    echo "promote: 기동 결과를 기록할 락을 얻지 못했습니다 — launching 상태로 남습니다." >&2
    echo "  확인: bash rd-workflow/scripts/rd task resolve-launch ${SLUG}" >&2
  fi
  if [[ "$_rec_ok" -eq 1 ]]; then
    echo "promote: 세션 기동 결과 — ${LAUNCH_RESULT} ($(session_launch_status_hint "$LAUNCH_RESULT" "$SLUG"))"
  elif [[ "$LAUNCH_RESULT" == "ok" ]]; then
    # 기록하지 못했으면 ok 를 단정하지 않는다 — 색인은 launching 이다.
    echo "promote: 세션 기동 성공 / 상태 기록 미완료 — launch 는 launching 으로 남았습니다. 복구: bash rd-workflow/scripts/rd task resolve-launch ${SLUG}"
  else
    echo "promote: 세션 기동 결과 — ${LAUNCH_RESULT} ($(session_launch_status_hint "$LAUNCH_RESULT" "$SLUG")) / 상태 기록 미완료 — launch 는 launching 으로 남았습니다. 복구: bash rd-workflow/scripts/rd task resolve-launch ${SLUG}"
  fi
  [[ -z "$_LAUNCH_REASON" ]] || echo "promote: 기동 사유 — ${_LAUNCH_REASON}"
  if [[ "$LAUNCH_RESULT" == "ok" || "$LAUNCH_RESULT" == "unknown" ]]; then
    _agent_name="$(session_agent_name "$SLUG")"
    if [[ "${_LAUNCH_BACKEND:-}" == "orca" ]]; then
      # Orca 는 이름을 쓰지 않는다 — 확인·조회에 쓰는 handle 을 보인다(spec D8).
      [[ -z "${_LAUNCH_TAB:-}" ]] || echo "promote: Orca 세션: ${_LAUNCH_TAB}"
    elif [[ "$_agent_name" != "$SLUG" ]]; then
      if [[ "${_LAUNCH_BACKEND:-}" == "hc" ]]; then
        echo "promote: hc 세션 이름 — ${_agent_name}"
      else
        echo "promote: herdr 에이전트 이름 — ${_agent_name}"
      fi
    fi
  fi
  # D9 — caller 승인 모드에서 호출 세션 식별을 기록했으면 watch 안내를 낸다.
  #      판독은 하위 셸에서 source 해 promote 의 환경에 함수·변수가 새지 않게 한다.
  if [[ "$_rec_ok" -eq 1 && "$LAUNCH_RESULT" == "ok" && ${#_CALLER_KV[@]} -gt 0 ]]; then
    # 안내 문구만 고르는 호출이라 --approval 없이 작업 쪽 값만 본다(publish-auto-defect-record spec D1).
    _pa_mode="$(rd_publish_approval_mode "${project_root:-$PWD}" 2>/dev/null)" || _pa_mode=""
    if [[ "$_pa_mode" == "caller" || "$_pa_mode" == "auto" ]]; then
      # 공유 데몬 등록을 먼저 시도한다(stream-watch-shared-daemon D8). 0 이면 register 가 낸 줄만 내고
      # 옛 안내는 내지 않는다. 0 이 아니면 register 가 낸 줄(있으면)과 옛 안내를 그대로 낸다.
      # RD_WATCHD_DISABLE=1 이거나 이 저장소에 데몬 파일이 없으면 시도하지 않고 지금과 같은 출력을 낸다.
      _wd_rc=1; _wd_out=""
      if [[ "${RD_WATCHD_DISABLE:-}" != 1 && -f "$SCRIPT_DIR/../watchd/watchd.py" && -f "$SCRIPT_DIR/../rd" ]]; then
        _wd_rc=0
        _wd_out="$(cd "${project_root:-$PWD}" && bash "$SCRIPT_DIR/../rd" watch register --launcher 2>&1)" || _wd_rc=$?
        [[ -z "$_wd_out" ]] || printf '%s\n' "$_wd_out"
      fi
      if [[ "$_wd_rc" -ne 0 ]]; then
        echo "promote: 호출 세션은 발행 요청을 받으려면 bash rd-workflow/scripts/rd publish watch 를 백그라운드로 실행해 두십시오 (작업의 멈춤·답 대기·대화 길이는 알리지 않습니다)"
      elif [[ "$_LAUNCH_BACKEND" == orca ]]; then
        echo "promote: Orca 로 띄운 작업은 발행 요청·결과만 알립니다 — 멈춤·답 대기·대화 길이는 Orca 화면에서 확인하십시오"
      fi
    fi
  fi
  # D8 — 자동 기동이 없었으면(자동 기동을 지원하지 않는 환경·자식 세션) 사람이 세션을 손으로 연다.
  # 인계 파일이 없어도 그 세션에 붙여 넣을 인계 문구(작업 개요 포함)를 보인다. 인계 파일이 있을 때만
  # 그 경로를 함께 보이고 문구에 확정 결정 줄을 더한다(resolve-launch 의 인계 문구와 같은 처리).
  if [[ "$LAUNCH_RESULT" == "none" ]]; then
    _handoff_dst="$(session_handoff_file_path "$TARGET_DIR")" || _handoff_dst=""
    [[ -n "$_handoff_dst" && -f "$_handoff_dst" ]] || _handoff_dst=""
    [[ -z "$_handoff_dst" ]] || echo "promote: 인계 파일 — ${_handoff_dst}"
    echo "promote: 새 세션에 붙여 넣을 인계 문구:"
    session_handoff_text "$SLUG" "$REQUEST_HANDOFF_PATH" "$TARGET_DIR" "$_handoff_dst" "$(session_handoff_autopilot "$TARGET_DIR")"
    echo
  fi
fi

echo "promote: 완료 (${DECISION}). fr-branch=${TARGET_BRANCH}, worktree=${TARGET_DIR}"
leave
