#!/usr/bin/env bash
# 호출 세션(AI)이 줄기 세션을 읽고 말 거는 명령입니다(claude_skills/fr/do.md 「감시 이벤트 처리」 가 부릅니다). bash 3.2 호환.
#   줄기는 slug 로 가리킵니다. 줄기의 백엔드(작업 색인의 launch-backend, 빈 값은 herdr)와 에이전트 이름(32자 초과 slug 는 잘린 이름)은
#   이 스크립트가 정하고, 세션은 그 백엔드의 동작(상태·화면·보내기 — docs/guides/session-backends.md)으로 다룹니다.
# 사용: bash rd-workflow/scripts/fr_do/stream.sh <명령> [인자]
#   backend              이 세션의 백엔드를 한 줄로 냅니다(herdr|hc|orca|none). herdr·hc 면 rc 0(대화형 병렬을 쓸 수 있음), 그 밖은 rc 1.
#   status <slug>        줄기 세션의 상태 낱말(idle|working|done|blocked|error|gone). 판정하지 못하면 rc 1.
#   read <slug> [줄 수]  줄기의 보이는 화면(색 없는 글자). 줄 수를 주면 마지막 그 줄만. 세션이 없거나 읽지 못하면 rc 1.
#   send <slug> "<글>"   줄기 입력창에 글을 넣고 보냅니다. rc 0 보냄 / 9 세션이 승인·질문 창(blocked)이라 보내지 않음 /
#                        1 세션이 없음(gone)·상태 판정 불가·보내기 실패. 승인·질문 창에는 어느 백엔드에서도 글을 넣지 않습니다.
#   상태를 읽는 동작이 없는 백엔드(orca)의 줄기는 status·read·send 가 rc 3 입니다. 사용 오류는 rc 2.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
use='사용법: stream.sh backend | status <slug> | read <slug> [줄 수] | send <slug> "<글>"'
cmd="${1:-}"
case "$cmd" in
  backend)
    source "$HERE/../lifecycle/session_launch.sh"
    be="$(session_launch_backend)"
    printf '%s\n' "$be"
    [[ "$be" == herdr || "$be" == hc ]]
    exit $? ;;
  status|read|send) ;;
  *) printf '%s\n' "$use" >&2; exit 2 ;;
esac
slug="${2:-}"
[[ -n "$slug" ]] || { printf '%s\n' "$use" >&2; exit 2; }
source "$HERE/_state.sh"
ROOT="$(fr_do_main_root)" || exit 1
cd "$ROOT" || exit 1
project_root="$ROOT"
source "$HERE/../lifecycle/_lifecycle_common.sh"
source "$HERE/../lifecycle/_tasks_index.sh"
source "$HERE/../lifecycle/session_launch.sh"
be="$(tasks_index_get "$slug" launch-backend 2>/dev/null)" || be=""
[[ -n "$be" ]] || be=herdr
name="$(fr_do_agent_name "$slug")"
# 한 줄 <상태>⇥<변화 표지>⇥<화면 ID>. 동작이 없는 백엔드는 rc 3(안내는 디스패치가 stderr 로 냄), 판정 불가는 rc 1.
line="$(session_backend_call "$be" status "$name" </dev/null)"; src=$?
if [[ "$src" -eq 3 ]]; then exit 3; fi
if [[ "$src" -ne 0 || -z "$line" ]]; then
  printf '%s 세션의 상태를 판정하지 못했습니다(%s)\n' "$slug" "$be" >&2; exit 1
fi
st="${line%%$'\t'*}"; rest="${line#*$'\t'}"; screen_id="${rest#*$'\t'}"
case "$cmd" in
  status)
    printf '%s\n' "$st" ;;
  read)
    lines="${3:-1000}"
    case "$lines" in ''|*[!0-9]*) printf '%s\n' "$use" >&2; exit 2 ;; esac
    if [[ "$st" == gone || -z "$screen_id" ]]; then printf '%s 세션이 없어 화면을 읽지 못했습니다\n' "$slug" >&2; exit 1; fi
    scr="$(session_backend_call "$be" screen "$screen_id" "$lines" </dev/null)" || { printf '%s 세션의 화면을 읽지 못했습니다\n' "$slug" >&2; exit 1; }
    # 앱 화면은 길어 빈 줄이 많습니다. 이어진 빈 줄은 하나로 줄입니다.
    printf '%s\n' "$scr" | cat -s ;;
  send)
    [[ $# -ge 3 ]] || { printf '%s\n' "$use" >&2; exit 2; }
    if [[ "$st" == blocked ]]; then printf '%s 세션이 승인·질문 창을 띄워 보내지 않았습니다\n' "$slug" >&2; exit 9; fi
    if [[ "$st" == gone ]]; then printf '%s 세션이 없어 보내지 않았습니다\n' "$slug" >&2; exit 1; fi
    rc=0; session_backend_call "$be" send "$name" "$3" </dev/null || rc=$?
    # 상태를 본 뒤 창이 뜬 경우 — 백엔드가 스스로 거절하면(hc 의 종료 코드 9) 같은 뜻으로 알립니다.
    if [[ "$rc" -eq 9 ]]; then printf '%s 세션이 승인·질문 창을 띄워 보내지 않았습니다\n' "$slug" >&2; exit 9; fi
    if [[ "$rc" -ne 0 ]]; then printf '%s 세션에 보내지 못했습니다(%s)\n' "$slug" "$be" >&2; exit 1; fi ;;
esac
exit 0
