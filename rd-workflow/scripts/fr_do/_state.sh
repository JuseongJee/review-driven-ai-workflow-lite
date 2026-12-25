#!/usr/bin/env bash
# fr_do 스크립트 공용 함수. source 전용입니다. bash 3.2 호환.
# 상태 폴더: <기준 체크아웃>/rd-workflow-workspace/.lifecycle/fr-do/ (active.tsv, reports/, waves/<wave>/, log.md)
# active.tsv 한 줄: <slug><TAB><소유 경로;…><TAB><FR stem;…> (3번째 칸이 없는 옛 줄도 읽습니다)

# 기준 체크아웃 절대 경로. 평소에는 기본 체크아웃이라 어느 worktree 에서 불러도 같습니다(git worktree list 의 첫 항목).
# 이 스크립트가 목표 루프의 루프 체크아웃(또는 루프 작업 worktree)에 놓인 사본이면 그 루프 체크아웃입니다(goal-loop spec D6).
# 루프 문맥 판정이 실패하면 rc 1 입니다 — 기본 체크아웃으로 넘어가지 않습니다.
fr_do_main_root() {
  local here top
  here="$(dirname "${BASH_SOURCE[0]}")"
  top="$(git -C "$here" rev-parse --show-toplevel 2>/dev/null)" || top=""
  if [[ -n "$top" ]]; then
    (
      declare -F rd_base_checkout >/dev/null 2>&1 || source "$here/../lifecycle/_lifecycle_common.sh" >/dev/null 2>&1 || exit 9
      rd_goal_ctx_fill "$top" || exit 1
      [[ -n "$RD_GOAL_BRANCH" ]] || exit 9
      rd_base_checkout "$top"
    )
    case "$?" in
      0) return 0 ;;
      9) ;;
      *) return 1 ;;
    esac
  fi
  git -C "$here" worktree list --porcelain | sed -n '1s/^worktree //p'
}

# 상태 폴더 절대 경로. 없으면 만듭니다.
fr_do_state_dir() {
  local root dir
  root="$(fr_do_main_root)" || return 1
  [[ -n "$root" ]] || return 1
  dir="$root/rd-workflow-workspace/.lifecycle/fr-do"
  mkdir -p "$dir" || return 1
  printf '%s\n' "$dir"
}

# 브랜치 refs/heads/fr/<slug> 가 체크아웃된 worktree 경로. 없으면 rc 1.
fr_do_worktree_of() {
  local slug="$1" root
  root="$(fr_do_main_root)" || return 1
  git -C "$root" worktree list --porcelain | LC_ALL=C awk -v b="branch refs/heads/fr/$slug" '
    /^worktree /{p=substr($0,10)}
    $0==b{print p; found=1; exit}
    END{exit found?0:1}'
}

# promote 가 띄운 줄기의 에이전트 이름(터미널 herdr·herdr app 공통). slug 가 32자 이하면 그대로, 길면 앞 32자에서 끝의 `-` 를 뗍니다.
# lifecycle/session_launch.sh 의 session_agent_name 과 같은 규칙 — 바꾸면 함께 바꿉니다.
# (이 파일은 session_launch.sh 를 source 하지 않습니다. pick.sh 처럼 세션을 다루지 않는 스크립트도 이 파일을 쓰기 때문입니다.
#  세션을 읽고 다루는 watch.sh·close.sh·stream.sh 는 session_launch.sh 를 직접 source 합니다.)
fr_do_agent_name() {
  local s="$1"
  if [[ "${#s}" -le 32 ]]; then printf '%s\n' "$s"; return 0; fi
  s="${s:0:32}"
  printf '%s\n' "${s%-}"
}

# fr_do_index_streams [<목표 루프 브랜치>] — /fr do 를 거치지 않고 띄운 줄기까지 감시하려고 색인 두 곳에서 진행 중 줄기를 읽습니다.
#   tasks.local(promote)·light.local(rd light start)의 행 중 launch=ok 이고 caller-id 가 있는 것. 형식은 lifecycle/_tasks_index.sh 에 있습니다.
#   빼는 행: 정리 대기(state=cleanup-pending), 반영과 push 를 마친 light 줄기(state=landed, push 가 pending·held 가 아님),
#     target-branch 가 인자와 다른 작업(목표 루프의 작업은 그 루프 체크아웃의 감시만 봅니다. light 줄기는 기본 체크아웃만 봅니다).
#   한 줄 <slug>⇥<브랜치>⇥<브랜치가 있는 submodule|->⇥<백엔드>. 읽기만 하고 색인 폴더를 만들지 않습니다.
fr_do_index_streams() {
  local d f fs=()
  d="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/rd-workflow"
  for f in "$d/tasks.local" "$d/light.local"; do [[ -f "$f" ]] && fs+=("$f"); done
  [[ ${#fs[@]} -gt 0 ]] || return 0
  awk -F'\t' -v goal="${1:-}" '
    !/^slug=/ { next }
    {
      split("", v)
      for (i = 1; i <= NF; i++) { p = index($i, "="); if (p) v[substr($i, 1, p - 1)] = substr($i, p + 1) }
      if (v["slug"] == "" || v["launch"] != "ok" || v["caller-id"] == "") next
      if (FILENAME ~ /\/light\.local$/) {
        if (goal != "" || (v["state"] == "landed" && v["push"] != "pending" && v["push"] != "held")) next
      } else if (v["state"] == "cleanup-pending" || v["target-branch"] != goal) next
      print v["slug"] "\t" (v["fr-branch"] == "" ? "fr/" v["slug"] : v["fr-branch"]) "\t" (v["repo"] == "" ? "-" : v["repo"]) "\t" (v["launch-backend"] == "" ? "herdr" : v["launch-backend"])
    }' "${fs[@]}"
}

# fr_do_stream_backend <slug> — 줄기를 띄운 백엔드. 작업 색인, light 줄기 기록 순서로 보고 없으면 herdr 입니다.
#   부르는 쪽이 lifecycle/_tasks_index.sh 를 먼저 source 해 둡니다.
fr_do_stream_backend() {
  local be
  be="$(tasks_index_get "$1" launch-backend 2>/dev/null)" || be=""
  [[ -n "$be" ]] || be="$(TASKS_INDEX_NAME=light.local; tasks_index_get "$1" launch-backend 2>/dev/null)" || be=""
  printf '%s\n' "${be:-herdr}"
}
