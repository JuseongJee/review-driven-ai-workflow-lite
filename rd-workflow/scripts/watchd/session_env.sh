#!/usr/bin/env bash
# 이 세션의 감시 등록 판정을 stdout 세 줄로 냅니다(인자 없음, stream-watch-shared-daemon D8).
#   stream=0|1        1 이면 줄기 세션이라 공유 데몬에 등록하지 않습니다.
#   herdr_pane=<ID>   이 세션이 실제로 herdr pane 안에서 돌 때만 pane ID, 아니면 빈 값.
#                     조상 프로세스로 판정하고, ps 를 실행할 수 없는 세션은 환경 변수로 판정합니다(아래).
#   hc_terminal=<주소>  herdr pane 이 아니고 herdr app 터미널일 때만 그 주소(HC_TERMINAL_ID), 아니면 빈 값.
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
if [[ -n "${HERDR_PANE_ID:-}" ]]; then
  if [[ "$(_session_launch_host_by_ancestry)" == herdr ]]; then
    herdr_pane="$HERDR_PANE_ID"
  # 명령을 샌드박스 안에서 실행하는 세션(Codex workspace-write 등)은 ps 실행이 거부되어 조상을 볼 수 없습니다
  # (2026-12-13 실측: /bin/ps: Operation not permitted). 이때는 HERDR 변수를 물려줄 수 있는 다른 멀티플렉서(Orca·hc)의
  # 식별 변수가 없을 때만 HERDR 변수를 믿습니다. ps 가 되는 환경은 위 조상 판정만 씁니다.
  elif [[ -n "${HERDR_ENV:-}" && -z "${ORCA_TERMINAL_HANDLE:-}${ORCA_AGENT_SESSION_ID:-}${HC_TERMINAL_ID:-}" ]] \
       && ! ps -o pid= -p $$ >/dev/null 2>&1; then
    herdr_pane="$HERDR_PANE_ID"
  fi
fi

# herdr app 터미널이 물려준 변수가 Orca 터미널에 샐 수 있으므로, Orca 안이면 쓰지 않습니다.
hc_terminal=""
if [[ -z "$herdr_pane" && -n "${HC_TERMINAL_ID:-}" && -z "${ORCA_TERMINAL_HANDLE:-}${ORCA_AGENT_SESSION_ID:-}" ]] && command -v hc >/dev/null 2>&1; then
  hc_terminal="$HC_TERMINAL_ID"
fi

printf 'stream=%s\n' "$stream"
printf 'herdr_pane=%s\n' "$herdr_pane"
printf 'hc_terminal=%s\n' "$hc_terminal"
