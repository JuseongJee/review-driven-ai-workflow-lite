#!/usr/bin/env bash
# herdr app(hc) 작업 탭 닫기. source 전용입니다. bash 3.2 호환.
#   lifecycle/session_launch.sh 의 session_tab_close_if_ended 가 백엔드 hc 일 때 부르는 갈래입니다. 전제와 반환값은 그 함수와 같습니다:
#   발행을 마친 작업에만 부르고, 0 닫음 / 1 닫지 않음(사유 stdout 한 줄) / 2 이미 없음.
#   호출부는 session_launch.sh 와 _tasks_index.sh 를 source 해 둡니다.
# 터미널이 끝나면 앱이 그 터미널의 탭을 없앱니다(2026-11-03 실측 M9). 그래서 닫기는 그 작업 세션의 터미널만 hc kill 로 끝내는 것입니다.
#   같은 탭에 사용자가 나눠 둔 다른 pane 은 다른 터미널이라 남습니다.

# 지금 닫아도 되는지 한 번 판정합니다. return 0 닫아도 됨(stdout 터미널 주소) / 1 닫지 않음(사유 stdout) / 2 이미 없음
_fr_do_tab_check_hc() {  # <slug> <worktree>
  local slug="$1" wt="$2" f rc=0 state st cwd addr kind why
  f="$(mktemp)" || { printf '임시 파일 생성 실패 — 탭을 닫지 않음\n'; return 1; }
  _session_launch_hc_get "$(session_agent_name "$slug")" "$f" || rc=$?
  _session_launch_hc_read "$f" state status.state cwd address error.kind -- state st cwd addr kind
  rm -f "$f"
  if [[ "$kind" == not_found || "$state" == finished ]]; then return 2; fi
  if [[ "$rc" -ne 0 || "$state" != live || -z "$addr" ]]; then printf '세션을 조회하지 못함(hc get) — 탭을 닫지 않음\n'; return 1; fi
  # 이름은 앱 전체에서 하나라 다른 저장소가 같은 이름을 쓰고 있을 수 있습니다. 시작 폴더가 이 작업의 worktree 일 때만 내가 띄운 세션입니다.
  if [[ "$cwd" != "$wt" && "$cwd" != "$(cd "$wt" 2>/dev/null && pwd -P)" ]]; then
    printf '같은 이름의 다른 작업 세션임 — 탭을 닫지 않음\n'; return 1
  fi
  f="$(mktemp)" || { printf '임시 파일 생성 실패 — 탭을 닫지 않음\n'; return 1; }
  printf 'ok\n%s\t%s\n' "$st" "$addr" > "$f"
  rc=0; why="$(_session_tab_states_verdict "$f")" || rc=$?
  if [[ "$rc" -ne 0 ]]; then rm -f "$f"; printf '%s\n' "$why"; return 1; fi
  _fr_do_hc_paint "$addr" "$f"
  st="$(_session_launch_input_state "$f")"
  rm -f "$f"
  case "$st" in
    empty)  printf '%s\n' "$addr"; return 0 ;;
    typing) printf '입력창에 보내지 않은 글이 있음 — 탭을 닫지 않음\n'; return 1 ;;
    *)      printf '입력줄을 확인하지 못함 — 탭을 닫지 않음\n'; return 1 ;;
  esac
}

# 색이 든 화면 한 장을 <파일> 에 담습니다. hc read 는 글자만 주어 추천 입력어(흐린 글씨)와 치던 글을 가르지 못합니다.
#   hc attach --observe 는 보기만 하고(입력·크기 변경 없음) 첫 그림을 줄 단위로 낸 뒤 계속 이어지므로, 출력이 멎으면 끊습니다(최대 3초).
_fr_do_hc_paint() {  # <주소> <파일>
  local pid i=0 size=0 prev=-1
  : > "$2"
  env -u HC_TERMINAL_ID hc attach --observe "$1" </dev/null >"$2" 2>/dev/null &
  pid=$!
  while (( i < 15 )); do
    sleep 0.2; i=$((i + 1))
    size="$(wc -c < "$2")"
    (( size > 0 && size == prev )) && break
    prev="$size"
    kill -0 "$pid" 2>/dev/null || break
  done
  kill "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  return 0
}

fr_do_tab_close_hc() {  # <slug>
  local slug="$1" wt addr="" got rc i f state
  command -v hc >/dev/null 2>&1 || { printf 'hc 명령 없음 — 탭을 닫지 않음\n'; return 1; }
  wt="$(tasks_index_get "$slug" worktree-path 2>/dev/null || true)"
  [[ -n "$wt" ]] || { printf '작업 폴더 기록 없음 — 탭을 닫지 않음\n'; return 1; }
  # 첫 판정과 닫기 직전 재판정: 그 사이 세션이 일하기 시작했거나 글을 쓰기 시작했을 수 있습니다.
  for i in 1 2; do
    rc=0; got="$(_fr_do_tab_check_hc "$slug" "$wt")" || rc=$?
    [[ "$rc" -eq 2 ]] && return 2
    if [[ "$rc" -ne 0 ]]; then printf '%s\n' "$got"; return 1; fi
    if [[ -n "$addr" && "$got" != "$addr" ]]; then printf '확인하는 사이 세션이 바뀜 — 탭을 닫지 않음\n'; return 1; fi
    addr="$got"
  done
  f="$(mktemp)" || { printf '임시 파일 생성 실패 — 탭을 닫지 않음\n'; return 1; }
  _session_launch_hc_call 15 "$f" kill "$addr" --json || :
  _session_launch_hc_read "$f" state -- state
  rm -f "$f"
  [[ "$state" == finished ]] || { printf '탭 닫기 실패(hc kill)\n'; return 1; }
  return 0
}
