#!/usr/bin/env bash
# 이 세션의 감시 등록 판정을 stdout 두 줄로 냅니다(인자 없음, stream-watch-shared-daemon D8).
#   stream=0|1        1 이면 줄기 세션이라 공유 데몬에 등록하지 않습니다.
#   herdr_pane=<ID>   이 세션이 실제로 herdr pane 안에서 돌 때만 pane ID, 아니면 빈 값.
# 판정은 작업 폴더(cwd)의 저장소 기준입니다. 부수 효과가 없습니다.
set -uo pipefail

_se_scripts="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${_se_scripts}/lifecycle/_lifecycle_common.sh"
source "${_se_scripts}/lifecycle/_tasks_index.sh"
source "${_se_scripts}/lifecycle/session_launch.sh"

# 작업 폴더가 기본 체크아웃(첫 worktree)이 아닌지: 연결된 worktree 는 git dir 과 common dir 이 다릅니다.
_se_not_default_checkout() {
  local gd cd_
  gd="$(git rev-parse --absolute-git-dir 2>/dev/null)" || return 1
  cd_="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  gd="$(cd "$gd" 2>/dev/null && pwd -P)" || return 1
  cd_="$(cd "$cd_" 2>/dev/null && pwd -P)" || return 1
  [[ "$gd" != "$cd_" ]]
}

stream=0
if [[ -n "${RD_CHILD_SESSION:-}" ]]; then stream=1
elif _se_not_default_checkout; then stream=1
elif session_is_orca_child; then stream=1
fi

herdr_pane=""
# session_launch_backend 는 orca 명령 설치 여부에 따라 달라지므로 쓰지 않고 조상 프로세스만 봅니다.
if [[ -n "${HERDR_PANE_ID:-}" && "$(_session_launch_host_by_ancestry)" == herdr ]]; then
  herdr_pane="$HERDR_PANE_ID"
fi

printf 'stream=%s\n' "$stream"
printf 'herdr_pane=%s\n' "$herdr_pane"
