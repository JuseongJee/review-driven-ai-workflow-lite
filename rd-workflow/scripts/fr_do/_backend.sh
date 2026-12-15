#!/usr/bin/env bash
# /fr do 의 세션 백엔드 층. source 전용입니다. bash 3.2 호환.
# 세션을 조회하고 말을 거는 명령은 백엔드마다 다릅니다. 그 차이를 이 파일에만 두고 watch.sh·close.sh·self_compact.sh·stream.sh 는 frb_* 함수만 부릅니다.
#   hc     herdr app. herdr   터미널 herdr.
#   줄기의 백엔드는 promote 가 작업 색인에 남긴 launch-backend 입니다. hc 가 아니면(빈 값·orca·none 포함) 터미널 herdr 로 다룹니다.
#   백엔드를 더하려면 frb_of 가 그 값을 내게 하고 아래 함수마다 case 갈래를 하나씩 더합니다.
# 호출부는 기준 체크아웃(fr_do_main_root)으로 cd 해 둡니다. 색인을 그 저장소에서 읽습니다.
# hc 갈래만 lifecycle/session_launch.sh 의 hc 조회 함수(시간 상한·JSON 읽기)를 씁니다. 터미널 herdr 만 쓰는 실행은 그 파일을 읽지 않습니다.
_FRB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

_frb_hc_load() { declare -F _session_launch_hc_read >/dev/null 2>&1 || source "$_FRB_DIR/../lifecycle/session_launch.sh"; }

# 줄기를 띄운 백엔드. stdout: hc | herdr
frb_of() {  # <slug>
  local b
  declare -F tasks_index_get >/dev/null 2>&1 || source "$_FRB_DIR/../lifecycle/_tasks_index.sh"
  b="$(project_root="$PWD"; tasks_index_get "$1" launch-backend 2>/dev/null)" || b=""
  if [[ "$b" == hc ]]; then echo hc; else echo herdr; fi
}

# 이 셸이 도는 세션 자신. FRB_BE(백엔드)와 FRB_PANE(말을 걸 주소)을 채웁니다. 찾지 못하면 rc 1.
#   herdr 가 먼저입니다 — 둘 다 있으면 herdr app 터미널 안에서 터미널 herdr 를 띄운 경우입니다(session_launch_backend 와 같은 순서).
frb_self() {
  if [[ -n "${HERDR_PANE_ID:-}" ]]; then FRB_BE=herdr; FRB_PANE="$HERDR_PANE_ID"; return 0; fi
  if [[ -n "${HC_TERMINAL_ID:-}" ]] && command -v hc >/dev/null 2>&1; then FRB_BE=hc; FRB_PANE="$HC_TERMINAL_ID"; return 0; fi
  return 1
}

# 세션 상태를 읽어 FRB_ST·FRB_SEQ·FRB_PANE 을 채웁니다.
#   FRB_ST   herdr 는 agent_status 그대로(읽지 못하면 빈 값). hc 는 status.state(idle·working·done·blocked·error),
#            아직 상태를 알리지 않았으면(신뢰 확인 창 등) unknown, 세션이 끝났거나 없으면 gone.
#   FRB_SEQ  상태가 바뀔 때마다 달라지는 값. herdr 는 state_change_seq, hc 는 status_ms(그 상태가 된 시각).
#   FRB_PANE 화면을 읽고 글을 보낼 주소.
#   rc 1 은 hc 조회 실패(시간 초과·응답 이상)입니다. 세션이 없다는 증거가 아니므로 호출부는 이번 상태를 모르는 것으로 봅니다.
frb_get() {  # <백엔드> <에이전트 이름 또는 주소>
  local info f rc=0 state kind
  FRB_ST=""; FRB_SEQ=""; FRB_PANE=""
  case "$1" in
    hc)
      command -v hc >/dev/null 2>&1 || return 0
      _frb_hc_load; f="$(mktemp)" || return 1
      _session_launch_hc_get "$2" "$f" || rc=$?
      _session_launch_hc_read "$f" state status.state status_ms address error.kind -- state FRB_ST FRB_SEQ FRB_PANE kind
      rm -f "$f"
      if [[ "$kind" == not_found || "$state" == finished ]]; then FRB_ST=gone; return 0; fi
      [[ "$rc" -eq 0 && "$state" == live ]] || { FRB_ST=""; return 1; }
      [[ -n "$FRB_ST" ]] || FRB_ST=unknown ;;
    *)
      info="$(herdr agent get "$2" </dev/null 2>/dev/null)"
      FRB_ST="$(printf '%s' "$info" | grep -o '"agent_status":"[a-z]*"' | head -1 | cut -d'"' -f4)"
      FRB_SEQ="$(printf '%s' "$info" | grep -o '"state_change_seq":[0-9]*' | head -1 | cut -d: -f2)"
      FRB_PANE="$(printf '%s' "$info" | grep -o '"pane_id":"[^"]*"' | cut -d'"' -f4)" ;;
  esac
  return 0
}

# 보이는 화면을 글자로 냅니다. 읽지 못하면 rc≠0.
frb_screen() {  # <백엔드> <주소>
  local f rc=0
  case "$1" in
    hc)
      _frb_hc_load; f="$(mktemp)" || return 1
      _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$f" hc read "$2" || rc=$?
      [[ "$rc" -eq 0 ]] && cat "$f"
      rm -f "$f"; return "$rc" ;;
    *) herdr pane read "$2" --source visible --lines 8 </dev/null 2>/dev/null ;;
  esac
}

# 세션이 작업을 멈출 때까지 최대 <초> 기다립니다. rc 0 멈춤 / 1 더 기다리지 않음(FRB_WHY 에 이유).
#   hc wait 는 시간이 지나도 종료 코드가 0 이고 ended:false 로 알립니다. HC_TERMINAL_ID 를 지워, 호출 세션에 온 글이 기다림을 끝내지 않게 합니다.
frb_wait() {  # <백엔드> <에이전트 이름> <초>
  local f rc=0 ended reason
  FRB_WHY=""
  case "$1" in
    hc)
      _frb_hc_load; f="$(mktemp)" || { FRB_WHY="임시 파일을 만들지 못함"; return 1; }
      _session_launch_run_with_timeout "$(($3 + 5))" "$f" env -u HC_TERMINAL_ID hc wait "$2" --json --timeout "$3" || rc=$?
      _session_launch_hc_read "$f" ended reason -- ended reason
      rm -f "$f"
      [[ "$ended" == true ]] && return 0
      FRB_WHY="hc wait 종료 코드 $rc${reason:+, $reason}" ;;
    *)
      # herdr 가 상태를 지켜보다 idle·done·blocked 가 되면 rc 0, 상한이 지나면 rc 1(오류 코드 timeout)로 끝납니다.
      herdr agent wait "$2" --until idle --until done --until blocked --timeout "$(($3 * 1000))" </dev/null >/dev/null 2>&1 || rc=$?
      [[ "$rc" -eq 0 ]] && return 0
      FRB_WHY="herdr agent wait 종료 코드 $rc" ;;
  esac
  return 1
}

# 세션 입력창에 글을 넣고 보냅니다. rc 0 보냄 / 1 보내지 못함(FRB_WHY 에 이유).
#   hc send 는 승인·질문 창(blocked)이면 거부하고, 사람이 치던 글이 있으면 마지막 키에서 최대 60초 기다립니다. 기다리는 중에 끊으면 그 글은 나중에도
#   들어가지 않으므로(2026-12-15 실측) 상한으로 끊어도 두 번 전달되지 않습니다.
#   HC_TERMINAL_ID 를 지우고 보냅니다. 부모 세션이 자식에게 보내면 hc 가 글을 <hc from="…">…</hc> 로 감싸 /compact 같은 명령이 먹지 않습니다.
frb_send() {  # <백엔드> <주소 또는 에이전트 이름> <글>
  local rc=0 f kind
  FRB_WHY=""
  case "$1" in
    hc)
      _frb_hc_load; f="$(mktemp)" || { FRB_WHY="임시 파일을 만들지 못함"; return 1; }
      ( unset HC_TERMINAL_ID; _session_launch_hc_call 75 "$f" send --json -- "$2" "$3" ) || rc=$?
      _session_launch_hc_read "$f" error.kind -- kind
      rm -f "$f"
      [[ "$rc" -eq 0 ]] && return 0
      case "$kind" in
        blocked) FRB_WHY="승인·질문 창이 떠 있음" ;;
        *) FRB_WHY="hc send 종료 코드 $rc${kind:+, $kind}" ;;
      esac ;;
    *)
      herdr agent prompt "$2" "$3" </dev/null >/dev/null 2>&1 && return 0
      rc=$?; FRB_WHY="herdr agent prompt 종료 코드 $rc" ;;
  esac
  return 1
}
