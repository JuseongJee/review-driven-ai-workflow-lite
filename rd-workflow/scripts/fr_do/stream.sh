#!/usr/bin/env bash
# 호출 세션이 줄기와 주고받는 명령. 줄기를 띄운 백엔드(터미널 herdr / herdr app)에 맞는 명령으로 바꿔 실행합니다. bash 3.2 호환.
#   stream.sh backend             이 세션에서 줄기를 띄울 백엔드: herdr | hc | orca | none (promote 가 쓰는 판정과 같음)
#   stream.sh read <slug>         줄기의 보이는 화면
#   stream.sh send <slug> <글>    줄기 입력창에 글을 넣고 보냄. 승인·질문 창이 떠 있으면 부르지 않습니다(do.md 「하지 않는 것」)
# 종료 코드: 0 성공 / 1 실패(사유는 stderr) / 2 사용법
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/_state.sh"
source "$HERE/_backend.sh"
usage() { echo '사용법: stream.sh backend | read <slug> | send <slug> "<글>"' >&2; exit 2; }
cmd="${1:-}"
if [[ "$cmd" == backend && $# -eq 1 ]]; then source "$HERE/../lifecycle/session_launch.sh"; session_launch_backend; exit 0; fi
case "$cmd:$#" in read:2|send:3) ;; *) usage ;; esac
ROOT="$(fr_do_main_root)" || exit 1
cd "$ROOT" || exit 1
be="$(frb_of "$2")"; name="$(fr_do_agent_name "$2")"
if [[ "$cmd" == send ]]; then
  frb_send "$be" "$name" "$3" || { echo "보내지 못함: $2 — $FRB_WHY" >&2; exit 1; }
  echo "보냄: $2"
elif [[ "$be" == hc ]]; then
  # 앱 화면은 길어 빈 줄이 많습니다. 이어진 빈 줄은 하나로 줄입니다.
  scr="$(frb_screen hc "$name")" || { echo "화면을 읽지 못함: $2 — hc read $name" >&2; exit 1; }
  printf '%s\n' "$scr" | cat -s
else
  herdr agent read "$name" --source visible </dev/null
fi
