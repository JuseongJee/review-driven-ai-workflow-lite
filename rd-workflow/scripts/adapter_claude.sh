#!/usr/bin/env bash
# adapter_claude.sh — Claude Code CLI 어댑터 (background 실행 + watchdog+wait)
# 환경변수: SESSION_PATH, PROMPT_FILE, EXPECTED_TURN_FILE,
#           TOOL_BIN, PROJECT_ROOT,
#           TOOL_MODEL  (선택 — 빈 값이면 --model 을 붙이지 않음 = CLI 기본값)
#           TOOL_EFFORT (선택 — 빈 값이면 --effort 를 붙이지 않음 = CLI 기본값)
#           TOOL_ANSWER_ONLY (선택 — 1 이면 「답만 받기」: claude 에 읽기 도구(Read·Glob·Grep)만 주고 MCP 서버는
#                             싣지 않으며, claude 의 마지막 답을 이 어댑터가 EXPECTED_TURN_FILE 에 쓴다. 판정 턴이 쓴다)
#
# codex 와 같은 대기 계약(review_wait.sh 공유)을 쓴다. codex 와 다른 것은 호출 형태
# (stream-json 활동 신호)·표시 포맷터(claude_format_line)·last-message 부재 뿐이다.
# 자기 리뷰 경고와 턴 파일의 Self-Review Notice 는 넣지 않는다 — run_review_turn.sh 가 도구와 상관없이 넣는다.
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${script_dir}/review_common.sh"
source "${script_dir}/review_wait.sh"

RW_TOOL_LABEL=claude

# 최종 상태 파일에 남길 **종료 사유**. 엔진은 이 값이 비어 있지 않을 때만 `outcome:` 필드를
# 렌더링하므로 codex 의 상태 파일은 영향을 받지 않는다.
# 기본값이 `unknown` 인 이유: 진행 중 snapshot 은 정상·타임아웃·중단 어느 경로에서나 같은
# 모습이라, 사유를 적지 않으면 터미널 출력을 놓친 사용자가 **디스크만으로는 무슨 일이
# 있었는지 알 수 없다.** 사유를 확정하지 못한 채 발행되는 경우까지 정직하게 드러낸다.
RW_OUTCOME="unknown"
# 사유의 **종류**. RW_OUTCOME 은 사람이 읽을 문장이고 이 변수는 기계 판정용이다 —
# 문자열 비교로 분기하면 문구를 다듬는 순간 조용히 깨진다.
outcome_kind="unknown"


claude_bin="${TOOL_BIN:-claude}"

if ! command -v "$claude_bin" &>/dev/null; then
  echo "Claude CLI를 찾을 수 없습니다: $claude_bin" >&2
  exit 1
fi

# --- 설정 ---
# 절대 상한은 codex 와 동일(7200). 유휴 임계는 900 — 2026-09-22 실측에서 claude 의
# 최대 무출력 구간은 71.67초였고, 그 침묵은 hang 이 아니라 **마지막 메시지를 생성하는
# 구간**이었다(stream-json 은 메시지 단위로 이벤트를 낸다). 침묵 길이가 생성물 길이에
# 비례해 커지므로 관측값이 상한의 추정치가 되지 못한다. 그래서 codex(123초 → 600, 4.9배)
# 보다 배수를 크게 잡았다(71.67초 → 900, 12.6배).
# **이것은 확률적 완화이지 증명이 아니다** — 긴 Write 도구 호출 하나가 900초를 넘으면
# 일하는 리뷰어를 죽인다. 회수 수단은 WAIT_TIMEOUT 과 RD_REVIEW_IDLE_TIMEOUT=0 이다.
DEFAULT_ABS_CAP=7200
DEFAULT_IDLE=900
RW_TICK=1

RW_ABS_CAP="$(rw_resolve_abs_cap "$DEFAULT_ABS_CAP")"
RW_IDLE="$(rw_resolve_idle "$DEFAULT_IDLE")"
RW_FALLBACK_CAP="$(rw_resolve_tunable RD_REVIEW_OBSERVER_FALLBACK_CAP 600)"
RW_HEARTBEAT="$(rw_resolve_tunable RD_REVIEW_HEARTBEAT 60)"
RW_LINE_FORMATTER=claude_format_line
RW_KILL_ESCALATE=1          # TERM 을 무시하는 리더도 유한 시간에 회수한다
RW_KILL_GRACE=3

if [ "$RW_IDLE" -gt 0 ] && [ "$RW_IDLE" -gt "$RW_ABS_CAP" ]; then
  echo "경고: 유휴 임계(${RW_IDLE}초)가 절대 상한(${RW_ABS_CAP}초)보다 큽니다 — 유휴 판별이 발동하지 않습니다." >&2
fi
echo "wait config: cap=${RW_ABS_CAP}s idle=${RW_IDLE}s" >&2

# stream-json 한 줄을 사람이 읽을 표시로 줄인다. 원본 로그는 그대로 남고 활동 관측도
# 영향받지 않는다 — 이것은 heartbeat 표시 전용이다.
# 이 변환이 없으면 긴 text/Write 입력 한 줄이 수십 KB JSON 덩어리로 화면에 쏟아져
# 경과·로그 경로 안내를 가린다(--include-partial-messages 를 기각한 근거가 무너진다).
claude_format_line() {
  local l="$1" out
  case "$l" in
    *'"type":"result"'*)                         out='result' ;;
    *'"type":"system"'*'"subtype":"init"'*)      out='system: init' ;;
    *'"type":"system"'*)                         out='system' ;;
    *'"type":"user"'*)                           out='user: tool_result' ;;
    *'"type":"assistant"'*'"type":"tool_use"'*)
      local n="${l##*'"name":"'}"; n="${n%%'"'*}"
      out="assistant: tool_use ${n}" ;;
    *'"type":"assistant"'*'"type":"thinking"'*)  out='assistant: thinking' ;;
    *'"type":"assistant"'*'"type":"text"'*)      out='assistant: text' ;;
    *) out="$l" ;;   # 미분류 — 아래에서 자기가 절단한다
  esac
  # **빈 문자열을 돌려주지 않는다.** 엔진은 빈 값을 받으면 원본으로 떨어지므로 절단이
  # 무효가 된다. 생략 부호를 포함해 200자 이하로 맞춘다(199 + `…`).
  local probe='…'
  if [ "${#probe}" -eq 1 ]; then
    # UTF-8 로캘: 길이와 절단이 글자 단위다.
    if [ "${#out}" -gt 200 ]; then
      printf '%s…' "${out:0:199}"
    else
      printf '%s' "$out"
    fi
    return 0
  fi
  # 그 밖의 로캘(LANG 이 없는 C 등)은 길이와 절단이 바이트 단위라 한글을 글자 중간에서
  # 자른다. 바이트로 고정해 생략 부호(3바이트)를 포함해 200바이트 이하로 맞추고,
  # 끝에 남은 미완성 UTF-8 글자를 버린다.
  local LC_ALL=C
  if [ "${#out}" -le 200 ]; then
    printf '%s' "$out"
    return 0
  fi
  local cut="${out:0:197}" n=0 need=1
  while [ "$n" -lt 3 ]; do               # 끝의 이어지는 바이트(10xxxxxx)를 센다
    case "${cut: -1}" in
      [$'\x80'-$'\xbf']) cut="${cut%?}"; n=$((n+1)) ;;
      *) break ;;
    esac
  done
  case "${cut: -1}" in                   # 그 앞 선두 바이트가 요구하는 글자 길이
    [$'\xc0'-$'\xdf']) need=2 ;;
    [$'\xe0'-$'\xef']) need=3 ;;
    [$'\xf0'-$'\xf7']) need=4 ;;
  esac
  if [ "$need" -gt $((n+1)) ]; then
    cut="${cut%?}"                       # 미완성 글자는 선두 바이트까지 버린다
  else
    cut="${out:0:197}"                   # 마지막 글자가 완성돼 있으면 그대로 둔다
  fi
  printf '%s…' "$cut"
}

session_dir="${SESSION_PATH}"

RW_SESSION_DIR="$session_dir"
RW_LOG_STABLE="${RW_SESSION_DIR}/.claude_output.log"
RW_STATUS_FILE="${RW_SESSION_DIR}/.review_wait_status"
SNAP_DELIM='=== rd-review-wait-snapshot ==='
RW_SNAP_DELIM="$SNAP_DELIM"

# 안정 이름의 존재가 곧 「이번 실행이 끝났다」를 뜻하게 하는 계약. 이전 턴이 발행한
# 파일이 남아 있으면 실행 중에도 그것이 현재 상태처럼 보인다.
rm -f "$EXPECTED_TURN_FILE"
if [ ! -d "$RW_LOG_STABLE" ] || [ -L "$RW_LOG_STABLE" ]; then
  rm -f "$RW_LOG_STABLE" 2>/dev/null || true
fi
if [ ! -d "$RW_STATUS_FILE" ] || [ -L "$RW_STATUS_FILE" ]; then
  rm -f "$RW_STATUS_FILE" 2>/dev/null || true
fi

# --- cleanup·trap 은 첫 임시 자원을 만들기 전에 설치한다(adapter_codex.sh 와 같은 순서) ---
# cleanup 이 참조하는 전역은 trap 설치 전에 모두 초기화한다 — 부분 초기화 상태에서 set -u 로
# cleanup 이 죽지 않게 하고, 시작 실패(exit 1)에서도 이미 만든 임시 자원을 cleanup 이 지운다.
RW_LOG_PATH=""
status_stream=""
status_stream_fd_open=0
status_ready=0
timeout_marker=""
marker_write_fd_open=0
marker_read_fd_open=0
watchdog_dir=""
watchdog_fd_open=0
log_read_fd_open=0
log_watch_fd_open=0
claude_pid=""
claude_pgid=""
# cleanup 의 writer 종료 증거 조회(rw_group_state)가 spawn 전에도 set -u 에서 죽지 않도록 미리 정의한다.
RW_TARGET_PID=""
watchdog_pid=""
cleanup_state=0       # 0=미실행 1=진행 중 2=완료
pending_signal_rc=""  # 첫 신호의 종료 코드(129/130/143)
# 발행 게이트의 그룹 판정 — dead | alive | unknown. cleanup 이 local 없이 쓰고 ④ 가 읽는다.
group_state=dead
log_final=""

# 신호 trap 은 EXIT 와 분리하고 종료 코드를 명시한다. `trap cleanup EXIT HUP INT TERM`
# 한 줄이면 cleanup 뒤 **실행이 계속되어** 129/130/143 계약이 깨진다(bash 3.2.57 실측).
# background job 에서는 SIGINT 가 무시 disposition 을 상속해 trap 이 무효다(POSIX).
# TERM·HUP 은 background 에서도 정상 전달된다. SIGKILL 은 트랩 불가다.
cleanup() {
  [ "$cleanup_state" -ne 0 ] && return 0
  cleanup_state=1

  if [ -n "$watchdog_pid" ]; then
    if _rc_child_running "$watchdog_pid"; then kill "$watchdog_pid" 2>/dev/null || true; fi
    wait "$watchdog_pid" 2>/dev/null || true
    watchdog_pid=""
  fi
  if [ "$watchdog_fd_open" -eq 1 ]; then
    { exec 9<&-; } 2>/dev/null || true
    watchdog_fd_open=0
  fi
  if [ -n "$watchdog_dir" ]; then
    rm -f "${watchdog_dir}/timer" 2>/dev/null || true
    rmdir "${watchdog_dir}/timer" 2>/dev/null || true
    rmdir "$watchdog_dir" 2>/dev/null || true
    watchdog_dir=""
  fi

  # process group 종료 — 리더 생존과 독립. TERM → (그룹이 사라질 때까지 최대 KILL_GRACE 폴링) → KILL.
  # 판정이 「없음」(1)이 아니면 신호를 보낸다 — ps 가 실패해 판정 불가(2)여도 보낸다.
  # 판정 불가의 대표 원인인 권한 거부는 kill 도 같은 EPERM 으로 실패하므로 남의 그룹에 닿지 않는다.
  local gs=0
  if [ -n "$claude_pgid" ]; then
    gs=0; rw_group_alive "$claude_pgid" || gs=$?
    if [ "$gs" -ne 1 ] && ! rw_pgid_reused "$claude_pgid"; then
      kill -- -"$claude_pgid" 2>/dev/null || true
      # TERM 뒤 최대 grace 까지만 기다린다 — 그룹이 먼저 사라지면 바로 다음 단계로 간다.
      gs=0; rw_group_wait_gone "$claude_pgid" "${RW_KILL_GRACE:-3}" || gs=$?
      if [ "$gs" -ne 1 ] && ! rw_pgid_reused "$claude_pgid"; then
        kill -9 -- -"$claude_pgid" 2>/dev/null || true
        # KILL 이 반영되기까지 몇 ms 걸린다 — 최대 2초 기다려 뒤의 발행 판정과 경쟁하지 않게 한다.
        rw_group_wait_gone "$claude_pgid" 2 || true
      fi
    fi
  elif [ -z "$claude_pgid" ] && [ -n "$claude_pid" ] && _rc_child_running "$claude_pid"; then
    kill "$claude_pid" 2>/dev/null || true
    _w=0; _lim=$(( ${RW_KILL_GRACE:-3} * 10 ))
    while _rc_child_running "$claude_pid" && [ "$_w" -lt "$_lim" ]; do sleep 0.1 || true; _w=$(( _w + 1 )); done
    if _rc_child_running "$claude_pid"; then
      kill -9 "$claude_pid" 2>/dev/null || true
      _w=0
      while _rc_child_running "$claude_pid" && [ "$_w" -lt 20 ]; do sleep 0.1 || true; _w=$(( _w + 1 )); done
    fi
  fi
  if [ -n "$claude_pid" ]; then
    wait "$claude_pid" 2>/dev/null || true
  fi

  # --- 산출물 발행 (안정 이름) — process group 종료 확인 후 1회 ---
  # 종료를 확인(「없음」)했을 때만 dead 다. 판정 불가(2)는 unknown 이며 발행하지 않는다.
  group_state=dead
  local log_ok=no log_reason="" log_recovery="" rw_gs=""
  if [ -n "$claude_pgid" ]; then
    gs=0; rw_group_alive "$claude_pgid" || gs=$?
    case "$gs" in
      1) ;;
      0) group_state=alive ;;
      *) group_state=unknown ;;
    esac
  fi

  if [ "$status_ready" -ne 1 ]; then
    # spawn 전 시작 실패 — 발행할 실행 결과가 없다. 만든 임시 파일만 지운다(안정 경로로 발행하지 않는다).
    rm -f "${RW_LOG_PATH:-}" "${status_stream:-}" 2>/dev/null || true
  elif [ "$group_state" = alive ]; then
    echo "알림: claude process group(${claude_pgid})이 아직 살아 있어 산출물을 안정 경로로 발행하지 않았습니다." >&2
    echo "      claude 출력 로그(임시 경로): ${RW_LOG_PATH}" >&2
    echo "      대기 상태 스트림: ${status_stream}" >&2
    log_reason="claude-group-alive"
    log_final="$RW_LOG_PATH"
  elif [ "$group_state" = unknown ]; then
    echo "알림: claude process group(${claude_pgid})의 종료를 확인하지 못해(ps 실패, kill -0: ${RW_GROUP_PROBE_ERR}) 산출물을 안정 경로로 발행하지 않았습니다." >&2
    echo "      claude 출력 로그(임시 경로): ${RW_LOG_PATH}" >&2
    echo "      대기 상태 스트림: ${status_stream}" >&2
    log_reason="claude-group-unknown"
    log_final="$RW_LOG_PATH"
  elif [ -n "${RW_LOG_PATH:-}" ]; then
    if [ -L "$RW_LOG_PATH" ]; then
      rm -f "$RW_LOG_PATH" 2>/dev/null || true
      echo "알림: claude 출력 로그 경로가 symlink 로 대체되어 보존하지 못했습니다 (${RW_LOG_PATH})." >&2
      echo "      원본을 회수할 수 없으므로 회수 경로를 보고하지 않습니다." >&2
      log_reason="log-source-replaced"
      log_final="log-source-replaced"
    elif [ -f "$RW_LOG_PATH" ]; then
      if rw_mv_target_prepare "$RW_LOG_STABLE" \
         && mv -f "$RW_LOG_PATH" "$RW_LOG_STABLE" 2>/dev/null \
         && [ ! -L "$RW_LOG_STABLE" ] && [ -f "$RW_LOG_STABLE" ] \
         && [ ! -e "$RW_LOG_PATH" ]; then
        log_ok=yes
        log_final="$RW_LOG_STABLE"
      else
        if [ -L "$RW_LOG_STABLE" ]; then rm -f "$RW_LOG_STABLE" 2>/dev/null || true; fi
        echo "알림: claude 출력 로그를 안정 경로로 옮기지 못했습니다 — 안정 경로: ${RW_LOG_STABLE}" >&2
        if [ -f "$RW_LOG_PATH" ] && [ ! -L "$RW_LOG_PATH" ]; then
          echo "      로그는 임시 경로에 남아 있습니다(회수 가능): ${RW_LOG_PATH}" >&2
          log_reason="log-move-failed"
          log_recovery="$RW_LOG_PATH"
          log_final="$RW_LOG_PATH"
        else
          echo "      임시 경로의 원본도 남아 있지 않아 회수할 수 없습니다 (${RW_LOG_PATH})." >&2
          log_reason="log-move-failed-source-lost"
          log_final="(없음)"
        fi
      fi
    else
      echo "알림: claude 출력 로그가 실행 중 사라져 보존하지 못했습니다 (${RW_LOG_PATH})." >&2
      log_reason="log-vanished-during-run"
      log_final="(없음)"
    fi
  fi

  # --- 사유 확정 (발행 직전) ---
  # 여기는 **그룹 종료를 확인한 뒤**이므로 턴 파일을 쓸 주체가 더 없다 — 즉 턴 파일의
  # 존재 여부가 이 시점에 확정된다. 존재 확인은 읽기일 뿐이라 「후처리는 writer 정리
  # 뒤에」 계약을 어기지 않는다(헤더 삽입 같은 쓰기는 그대로 cleanup 뒤에 남는다).
  if [ "$outcome_kind" = "ok-pending" ]; then
    if [ "$group_state" = dead ] && [ -f "$EXPECTED_TURN_FILE" ]; then
      outcome_kind=ok
      RW_OUTCOME="ok: claude exit 0, 턴 파일 확인됨"
    elif [ "$group_state" = alive ]; then
      outcome_kind=group-alive
      RW_OUTCOME="group-alive: claude exit 0 이었으나 process group 이 남아 후처리를 하지 않음 (어댑터 exit 1)"
    elif [ "$group_state" = unknown ]; then
      outcome_kind=group-unknown
      RW_OUTCOME="group-unknown: claude exit 0 이었으나 process group 의 종료를 확인하지 못해 후처리를 하지 않음 (어댑터 exit 1)"
    else
      outcome_kind=turn-missing
      RW_OUTCOME="turn-missing: claude 는 exit 0 이었으나 턴 파일을 만들지 않음 (어댑터 exit 1)"
    fi
  fi

  if [ "$status_ready" -ne 1 ]; then
    # 상태 스냅샷을 시작하기 전(spawn 전 시작 실패)이라 발행할 상태가 없다 — 종전의 시작 실패와 같다.
    :
  elif [ "$group_state" = dead ]; then
    # 종료를 증명했는지만 상태 파일에 남긴다(발행 조건은 위 group_state 게이트 그대로).
    # pgid 확보에 실패했어도(리더가 즉시 종료) 리더 pid 가 곧 pgid(set -m)이므로 그 그룹의 구성원 유무를 ps 로 확인한다.
    # verified 가 아니면(ps 실패·alive 경합) unverified 로 쓴다.
    rw_gs="$(rw_group_state "${claude_pgid:-$RW_TARGET_PID}")"
    [ "$rw_gs" = verified ] || rw_gs=unverified
    if RW_GROUP_STATE="$rw_gs" rw_publish_final_status "$log_ok" "$log_reason" "$log_recovery"; then
      rm -f "$status_stream" 2>/dev/null || true
    else
      echo "알림: 대기 상태를 안정 경로(${RW_STATUS_FILE})로 발행하지 못했습니다." >&2
      echo "      진행 중 상태는 스트림에 남아 있습니다: ${status_stream}" >&2
    fi
  else
    # 발행하지 않았다 — 사유를 상태 스트림의 마지막 snapshot 으로 남긴다(outcome 확정 뒤라 사유도 실린다).
    # 스트림 파일은 지우지 않는다. 화면을 놓친 사용자의 사후 단서다.
    rw_status_append_final no "$log_reason" "$RW_LOG_PATH" \
      || echo "      대기 상태 스트림에 최종 사유를 덧붙이지 못했습니다: ${status_stream}" >&2
  fi

  if [ "$log_read_fd_open" -eq 1 ]; then
    { exec 4<&-; } 2>/dev/null || true
    log_read_fd_open=0
  fi
  if [ "$log_watch_fd_open" -eq 1 ]; then
    { exec 5<&-; } 2>/dev/null || true
    log_watch_fd_open=0
  fi
  if [ "$status_stream_fd_open" -eq 1 ]; then
    { exec 8>&-; } 2>/dev/null || true
    status_stream_fd_open=0
  fi
  if [ "$marker_write_fd_open" -eq 1 ]; then
    { exec 7>&-; } 2>/dev/null || true
    marker_write_fd_open=0
  fi
  if [ "$marker_read_fd_open" -eq 1 ]; then
    { exec 6<&-; } 2>/dev/null || true
    marker_read_fd_open=0
  fi
  if [ -n "$timeout_marker" ]; then
    rm -f "$timeout_marker" 2>/dev/null || true
  fi

  cleanup_state=2
  # 진행 중에 받은 신호는 on_signal 이 기록만 했다 — 정리를 모두 마친 뒤 그 종료 코드로 끝낸다.
  if [ -n "$pending_signal_rc" ]; then exit "$pending_signal_rc"; fi
}
# 신호 trap 공통 함수. 사유(outcome)를 먼저 남긴다 — 진행 중 snapshot 이 최종 결과로 오인되지 않게 한다.
# cleanup 진행 중(grace sleep 등)에 신호가 오면 종료 코드만 기록하고 돌아온다. bash 는 전경 외부
# 명령(grace `sleep`) 종료까지 trap 을 미루고, trap 이 돌아오면 중단된 명령 다음부터 이어 가므로
# 원래 cleanup 이 KILL 단계와 산출물 발행까지 마친다. 두 번째 신호는 아무것도 바꾸지 않는다.
# 종료 코드와 사유는 첫 신호의 것이다 — cleanup 을 시작한 신호도 먼저 기록해 뒤 신호가 덮어쓰지 않게 한다.
on_signal() {  # $1=종료 코드 $2=사유 문구
  if [ -z "$pending_signal_rc" ]; then
    pending_signal_rc="$1"
    outcome_kind=signal
    RW_OUTCOME="$2"
  fi
  if [ "$cleanup_state" -eq 1 ]; then
    return 0
  fi
  cleanup
  exit "$pending_signal_rc"
}
# macOS 기본 bash 3.2 는 set -e 와 EXIT trap 이 함께 있으면 미정의 변수로 죽을 때 종료 코드를 0 으로 둔다(trap 이 없으면 1).
#   그래서 끝까지 갔다는 표시(_DONE) 없이 0 으로 끝나면 실패로 바꾼다. trap 을 건 뒤 0 으로 끝내는 자리는 먼저 이 표시를 세운다.
#   신호로 끝날 때도 trap 의 $? 가 0 일 수 있어 같은 안내가 나온다(신호의 종료 상태는 그대로다). 그래서 안내는 원인을 하나로 단정하지 않는다.
_DONE=0
exit_cleanup() {
  local rc=$?
  cleanup
  if [[ "$rc" -eq 0 && "$_DONE" -eq 0 ]]; then echo "adapter_claude: 중간에 멈췄습니다(위에 오류가 있으면 그 오류, 없으면 종료 신호 때문입니다). 리뷰 턴이 끝나지 않은 것으로 보십시오." >&2; exit 1; fi
  return 0
}
trap exit_cleanup EXIT
trap 'on_signal 129 "signal: SIGHUP (exit 129) — 외부 중단"' HUP
trap 'on_signal 130 "signal: SIGINT (exit 130) — 외부 중단"' INT
trap 'on_signal 143 "signal: SIGTERM (exit 143) — 외부 중단"' TERM


# --- 쓰기 채널 확보 (claude spawn 전) — 실패는 시작 실패 ---
RW_LOG_PATH="$(mktemp "${RW_SESSION_DIR}/.claude_output.XXXXXX")" || {
  echo "claude 출력 로그를 만들 수 없습니다: ${RW_SESSION_DIR}" >&2; exit 1; }
chmod 600 "$RW_LOG_PATH"
echo "claude 출력 로그: ${RW_LOG_PATH}  (진행 중 확인: tail -f '${RW_LOG_PATH}')" >&2

status_stream="$(mktemp "${RW_SESSION_DIR}/.review_wait_status.XXXXXX")" || {
  echo "대기 상태 스트림 파일을 만들 수 없습니다: ${RW_SESSION_DIR}" >&2
  exit 1
}
chmod 600 "$status_stream" 2>/dev/null || true
RW_STATUS_STREAM_PATH="$status_stream"
if ! exec 8>> "$status_stream"; then
  echo "대기 상태 스트림 fd open 실패: ${status_stream}" >&2
  exit 1
fi
status_stream_fd_open=1
RW_STATUS_FD_OPEN="$status_stream_fd_open"
RW_STATUS_FD=8
echo "대기 상태 스트림: ${status_stream}  (안정 경로 ${RW_STATUS_FILE} 는 종료 후에 발행됩니다)" >&2

# 타임아웃 마커 — **안정 이름을 쓰지 않는다.** claude spawn 전에 mktemp 로 배타 생성하고
# 쓰기 fd 7·읽기 fd 6 을 그 자리에서 연다(codex 와 동일 계약 — adapter_codex.sh:451-475).
timeout_marker="$(mktemp "${RW_SESSION_DIR}/.wait_timeout.XXXXXX")" || {
  echo "타임아웃 마커를 만들 수 없습니다: ${RW_SESSION_DIR}" >&2
  exit 1
}
chmod 600 "$timeout_marker" 2>/dev/null || true
if ! exec 7>> "$timeout_marker"; then
  echo "타임아웃 마커 쓰기 fd open 실패: $timeout_marker" >&2
  exit 1
fi
marker_write_fd_open=1
if ! exec 6< "$timeout_marker"; then
  echo "타임아웃 마커 읽기 fd open 실패: $timeout_marker" >&2
  exit 1
fi
marker_read_fd_open=1
RW_MARKER_FD=7

# 타이머 — watchdog 이 sleep 자식 없이 fd + read -t 로 tick 을 만든다.
watchdog_dir="$(mktemp -d "${TMPDIR:-/tmp}/rd-watchdog.XXXXXX")" || { echo "adapter_claude: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$watchdog_dir" && -d "$watchdog_dir" ]] || { echo "adapter_claude: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
watchdog_fifo="${watchdog_dir}/timer"
if ! mkfifo "$watchdog_fifo" 2>/dev/null; then
  echo "watchdog 타이머 fifo 생성 실패: $watchdog_fifo" >&2
  exit 1
fi
if ! exec 9<> "$watchdog_fifo"; then
  echo "watchdog 타이머 fifo open 실패: $watchdog_fifo" >&2
  exit 1
fi
watchdog_fd_open=1
RW_TIMER_FD=9

rw_status_init_snapshot "$RW_STATUS_FD" "$RW_ABS_CAP" "$RW_IDLE"
status_ready=1

# --- 읽기 채널 확보 (기능 저하만, 시작 실패 아님) ---
log_read_fd_open=0
if exec 4< "$RW_LOG_PATH"; then log_read_fd_open=1
else echo "경고: claude 로그 읽기 fd(부모)를 열 수 없습니다 — 종료 후 최근 출력을 보고하지 않습니다." >&2; fi

log_watch_fd_open=0
if exec 5< "$RW_LOG_PATH"; then log_watch_fd_open=1
else echo "경고: claude 로그 관측 fd 를 열 수 없습니다 — 활동 관측기를 고장으로 간주합니다." >&2; fi
RW_OBSERVER_OK="$log_watch_fd_open"
RW_LOG_FD=5


# --- spawn — background + 독립 pgid + 내부 fd 닫아 전달 ---
model_args=()
[[ -n "${TOOL_MODEL:-}" ]] && model_args=(--model "$TOOL_MODEL")
[[ -n "${TOOL_EFFORT:-}" ]] && model_args+=(--effort "$TOOL_EFFORT")

# stream-json 으로 바꾸는 이유는 활동 신호다 — 현행 `-p` 는 종료 직전까지 아무 출력도
# 내지 않아(실측: 29.83초 전 구간 무출력) 유휴 판별이 불가능하다.
# `--include-partial-messages` 는 쓰지 않는다: 침묵은 3.90초로 줄지만 이벤트가 46배,
# 로그가 19배(580KB/80초)로 늘고 heartbeat 의 마지막 줄이 토큰 델타 조각이 된다.
# 미지원 CLI 를 만나도 **조용히 옛 형태로 되돌리지 않는다** — 진단이 숨는다.
# 답만 받기(TOOL_ANSWER_ONLY=1): 쓰는 도구(Edit·Write·Bash)를 주지 않는다. 판정 턴이 끝난 리뷰어 턴·
# SESSION·CHECKPOINT·작업 트리를 바꿀 수 없게 하기 위함이다. 턴 파일은 아래 ①-c 에서 이 어댑터가 만든다.
# `--strict-mcp-config` 는 `--mcp-config` 없이 주므로 MCP 서버를 하나도 띄우지 않는다. 판정은 MCP 도구를 쓰지
# 않는데, 사용자 설정의 MCP 서버 도구 정의가 첫 요청 입력(캐시 쓰기)을 키운다 — 2026-12-11 실측(Haiku, 빈 폴더,
# MCP 서버 24개): 첫 요청 입력 86,466 → 20,704 토큰. 리뷰어 턴에는 붙이지 않는다.
answer_only=0
tool_args=(--allowedTools "Edit,Write,Read,Glob,Grep,Bash")
if [ "${TOOL_ANSWER_ONLY:-}" = "1" ]; then
  answer_only=1
  tool_args=(--tools "Read,Glob,Grep" --allowedTools "Read,Glob,Grep" --strict-mcp-config)
fi
# 허용 밖 도구는 사람에게 묻지 않고 거부한다(dontAsk). 다른 모드의 -p 는 거부하기 전에 사용자의 PermissionRequest hook 을
# 불러 그 답을 기다린다 — `--permission-prompts none` 을 줘도 같다(claude 2.1.355 실측).
# 사용자 기본 모드가 auto 면 그대로 둔다. auto 는 위 Bash 허용을 무시하고 명령마다 안전 검사를 하는데, dontAsk 로 바꾸면
# 그 검사가 빠져 허용 범위가 넓어진다. auto 에서 hook 이 불리는 것은 사용자가 ask 규칙을 둔 도구다.
# auto 는 사용자·관리 설정에서만 효력이 있다(프로젝트 .claude/ 의 auto 는 claude 가 무시하고 default 로 돈다 — 실측·공식 문서).
perm_args=(--permission-mode dontAsk)
mode_settings="$({
  cat "${CLAUDE_CONFIG_DIR:-${HOME:-}/.claude}"/{settings,remote-settings}.json \
    "/Library/Application Support/ClaudeCode/managed-settings.json" "/Library/Application Support/ClaudeCode/managed-settings.d"/*.json \
    /etc/claude-code/managed-settings.json /etc/claude-code/managed-settings.d/*.json
  for _plist in "/Library/Managed Preferences"/{,"${USER:-}/"}com.anthropic.claudecode.plist; do plutil -convert json -o - "$_plist"; done
} 2>/dev/null | LC_ALL=C tr -d '[:space:]')" || true
case "$mode_settings" in *'"defaultMode":"auto"'*) perm_args=() ;; esac
# WSL·Windows 는 레지스트리로도 정책을 받는데 여기서 읽지 않으므로 모드를 바꾸지 않는다.
case "$(uname -s)${WSL_DISTRO_NAME:+ WSL}" in Darwin | Linux) ;; *) perm_args=() ;; esac
set -m
"$claude_bin" -p ${model_args[@]+"${model_args[@]}"} ${perm_args[@]+"${perm_args[@]}"} \
  --output-format stream-json --verbose \
  "${tool_args[@]}" \
  < "$PROMPT_FILE" > "$RW_LOG_PATH" 2>&1 4<&- 5<&- 6<&- 7>&- 8>&- 9>&- &
claude_pid=$!
set +m
RW_TARGET_PID="$claude_pid"
claude_pgid="$(rw_acquire_pgid "$claude_pid")"
RW_TARGET_PGID="$claude_pgid"

( rw_watchdog_loop ) &
watchdog_pid=$!

claude_rc=0
wait "$claude_pid" || claude_rc=$?

# watchdog 을 **진단 읽기보다 먼저** 죽이고 reap 한다 (cleanup 도 멱등하게 같은 일을 한다) —
# 그러지 않으면 claude 가 스스로 종료한 뒤에 watchdog 이 cap/idle 에 도달해 마커를 써서,
# 조기 실패가 타임아웃으로 오분류된다. 진짜 타임아웃이면 마커는 kill 이전에 이미 쓰였으므로
# 훼손되지 않는다.
# 타임아웃을 집행한 watchdog 은 스스로 끝나므로 신호 없이 기다린다. 마커도 여기서 읽는다.
rw_watchdog_reap "$watchdog_pid"
watchdog_pid=""
# 리더는 위 `wait "$claude_pid"` 로 이미 reap 됐다. cleanup() 은 EXIT trap 경로에서도
# 호출되므로(멱등 가드로 중복 실행은 막힘), 여기서 pid 를 비워 codex 와 같은 계약을
# 지킨다 — cleanup 의 PID fallback 분기(`_rc_child_running "$claude_pid"`)가 이미 죽은 pid 를
# 다시 건드리지 않게 한다. 그룹 종료는 claude_pgid 로 하므로 이 값을 몰라도 무방하다.
claude_pid=""

# --- ① 마커·로그 tail 을 열린 fd 에서 변수로 확보 (cleanup 이 fd 를 닫기 전에) ---
marker="$RW_MARKER_LINE"
log_tail=""
if [ "$log_read_fd_open" -eq 1 ]; then
  log_tail="$( { tail -n 20 <&4 2>/dev/null || true; } )"
fi

# --- ①-b 종료 사유 확정 — cleanup 이 발행하기 **전에** 정한다 ---
# 마커와 rc 는 위에서 이미 확보했으므로 여기서 사유가 결정된다. 이 값이 상태 파일의
# `outcome:` 으로 남아, 화면을 놓친 사용자도 디스크만으로 idle/cap/정상/실패를 구별한다.
if [ -n "$marker" ]; then
  _oc_reason="${marker%% *}"; _oc_rest="${marker#* }"
  _oc_cap="${_oc_rest%% *}"; _oc_obs="${_oc_rest##* }"
  outcome_kind=timeout
  RW_OUTCOME="timeout: ${_oc_reason} (유효 상한 ${_oc_cap}s, 관측기 ${_oc_obs}, exit 124)"
elif [ "$claude_rc" -ne 0 ]; then
  outcome_kind=cli-failed
  RW_OUTCOME="cli-failed: claude 종료 코드 ${claude_rc} (어댑터 exit 1)"
else
  # **잠정값이다.** CLI 가 0 으로 끝나도 턴 파일을 만들지 않았으면 어댑터는 실패이며,
  # 그 사실은 writer 가 모두 정리된 뒤에야 확정할 수 있다. cleanup 이 발행 직전에
  # 확정한다 — 여기서 `ok` 로 못박으면 턴 생성 실패가 성공으로 기록된다.
  outcome_kind=ok-pending
  RW_OUTCOME="ok: claude 정상 종료 (exit 0)"
fi

# --- ①-c 답만 받기: 마지막 답을 EXPECTED_TURN_FILE 에 쓴다 ---
# stream-json 의 마지막 `result` 이벤트가 최종 답이다. 위에서 읽어 둔 로그 끝(log_tail)에서 꺼낸다
# (경로를 다시 열지 않는다). cleanup 이 결과를 확정할 때 이 파일의 존재를 보므로 cleanup 앞에서 쓴다.
# jq 가 없거나 답을 꺼내지 못하면 파일을 만들지 않아 아래의 기존 「턴 파일 없음」 실패 경로를 탄다.
if [ "$answer_only" -eq 1 ] && [ "$outcome_kind" = ok-pending ] && [ -n "$log_tail" ] && command -v jq >/dev/null 2>&1; then
  answer_text="$( { printf '%s\n' "$log_tail" | jq -Rrn '[inputs | fromjson? | select(type == "object" and .type == "result" and .is_error != true) | .result | strings] | last // empty' 2>/dev/null || true; } )"
  if [ -n "$answer_text" ]; then
    printf '%s\n' "$answer_text" > "$EXPECTED_TURN_FILE" || true
  fi
fi

# --- ② cleanup 명시 호출 — 최종화는 이 한 자리가 소유 ---
# **명령 치환 안에서 부르지 않는다** — 서브셸에서 실행되면 부모의 cleanup_state 와
# 결과 변수(log_final·group_state)가 갱신되지 않아 멱등성이 깨져 중복 발행이 난다.
cleanup

# --- ③ 판정 — 마커 우선, 그 다음 rc ---
if [ -n "$marker" ]; then
  reason="${marker%% *}"; rest="${marker#* }"
  eff_cap="${rest%% *}"; observer_state="${rest##* }"
  case "$reason" in
    idle) echo "리뷰 턴이 유휴 임계(${RW_IDLE}초)를 넘겨 종료되었습니다." >&2 ;;
    cap)  echo "리뷰 턴이 유효 상한(${eff_cap}초)에 도달해 종료되었습니다." >&2 ;;
    *)    echo "리뷰 턴 대기 타임아웃 (사유 불명 — 마커 내용: '${marker}')" >&2 ;;
  esac
  # 관측기가 고장나면 유효 상한이 절대 상한보다 조여진다. 사유는 `cap` 이지만
  # **절대 상한 도달이라고 말하지 않는다** — codex 가 겪은 거짓 진단을 되풀이하지 않는다.
  [ "$observer_state" = failed ] && \
    echo "    활동 관측기가 고장나 유효 상한이 절대 상한(${RW_ABS_CAP}초)보다 조여졌습니다." >&2
  echo "    claude 출력 로그: ${log_final}" >&2
  [ -n "$log_tail" ] && { echo "    최근 출력:" >&2; printf '%s\n' "$log_tail" | sed 's/^/          /' >&2; }
  exit 124
fi

if [ "$claude_rc" -ne 0 ]; then
  echo "Claude CLI가 비정상 종료했습니다 (exit ${claude_rc})" >&2
  echo "    최근 출력:" >&2
  printf '%s\n' "$log_tail" >&2
  echo "    claude 출력 로그: ${log_final}" >&2
  exit 1
fi

# --- ④ 성공 후처리 — 그룹이 정리됐을 때만 ---
if [ "$group_state" = alive ]; then
  echo "claude process group(${claude_pgid})이 아직 살아 있어 턴 후처리를 하지 않았습니다." >&2
  echo "    claude 출력 로그: ${log_final}" >&2
  exit 1
elif [ "$group_state" != dead ]; then
  echo "claude process group(${claude_pgid})의 종료를 확인하지 못해 턴 후처리를 하지 않았습니다." >&2
  echo "    claude 출력 로그: ${log_final}" >&2
  exit 1
fi

if [[ ! -f "$EXPECTED_TURN_FILE" ]]; then
  echo "Claude did not create the expected turn file: $EXPECTED_TURN_FILE" >&2
  echo "    claude 출력 로그: ${log_final}" >&2
  exit 1
fi

_DONE=1
exit 0
