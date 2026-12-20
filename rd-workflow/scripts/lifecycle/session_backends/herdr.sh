#!/usr/bin/env bash
# 세션 백엔드 — 터미널 herdr (`herdr`). 동작 표와 백엔드를 더하는 법: docs/guides/session-backends.md
#   lifecycle/session_launch.sh 가 끝에서 source 합니다. 그 파일의 공통 도우미(_session_launch_run_with_timeout·_session_launch_timeout_secs·
#   _session_launch_agent_name·session_handoff_text·_session_launch_meta_put 등)를 부르므로 단독으로 source 하지 않습니다.

# 이 셸에서 herdr 로 세션을 띄울 수 있는지 (rc 0/1) — herdr pane 안이고 herdr 명령이 있을 때입니다.
sb_herdr_usable() {
  [[ -n "${HERDR_ENV:-}" ]] && command -v herdr >/dev/null 2>&1
}

# 내부 헬퍼: `agent prompt` 성공 응답에서 `result.agent.agent_status` 문자열을 읽는다 (stdout).
#   읽지 못하면(빈 출력·잘린 JSON·다른 위치·타입 이상·python3 부재) 빈 값이다.
_session_launch_agent_status() {  # <json-file>
  command -v python3 >/dev/null 2>&1 || return 0
  python3 -I - "$1" <<'PYEOF2'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        d = json.load(f)
    s = d["result"]["agent"]["agent_status"]
    if isinstance(s, str):
        print(s)
except Exception:
    pass
PYEOF2
}

# 내부 헬퍼: herdr JSON 응답에서 pane id 를 파싱한다(추측하지 않는다).
#   실측 스키마(orchestrator 가 이 머신에서 확인): `.result.pane.pane_id`.
_session_launch_parse_pane_id() {  # <json-file>
  grep -o '"pane_id":"[^"]*"' "$1" 2>/dev/null | head -1 | sed -E 's/.*"pane_id":"([^"]*)".*/\1/'
}

# 내부 헬퍼: herdr JSON 응답에서 tab id 를 파싱한다(추측하지 않는다).
#   실측 스키마: `.result.tab.tab_id`. root_pane 쪽에도 같은 값이 실리지만, tab 의
#   정체는 tab 객체에서 읽는다.
_session_launch_parse_tab_id() {  # <json-file>
  grep -o '"tab_id":"[^"]*"' "$1" 2>/dev/null | head -1 | sed -E 's/.*"tab_id":"([^"]*)".*/\1/'
}

# 내부 헬퍼: herdr JSON 응답 파일을 **완전한 JSON 파싱**으로 분류한다 (stdout 한 줄).
#   error<TAB><code>   최상위 `error` 객체의 비어 있지 않은 문자열 `code`
#   agent<TAB><cwd>    `result.agent` 객체와 문자열 `cwd` (`cwd` 키가 없으면 cwd 는 빈 값)
#   invalid            그 밖 전부 — 빈 파일·잘린 JSON·잘못된 위치/타입·error 와 result 동시 존재
#                      그리고 python3 부재. 호출부는 invalid 를 **확정 근거로 쓰지 않는다**.
#   문자열 패턴 검사는 잘린 JSON 이나 다른 위치의 키를 정상으로 읽는다(spec D2).
_session_launch_json_classify() {  # <file>
  if ! command -v python3 >/dev/null 2>&1; then
    printf 'invalid\n'; return 0
  fi
  python3 -I - "$1" <<'PYEOF'
import json, sys
def out(s):
    print(s)
    sys.exit(0)
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        d = json.load(f)
except Exception:
    out("invalid")
if not isinstance(d, dict) or ("error" in d and "result" in d):
    out("invalid")
e = d.get("error")
if isinstance(e, dict):
    c = e.get("code")
    out("error\t" + c if isinstance(c, str) and c else "invalid")
r = d.get("result")
if isinstance(r, dict) and isinstance(r.get("agent"), dict):
    a = r["agent"]
    if "cwd" not in a:
        out("agent\t")
    c = a["cwd"]
    out("agent\t" + c if isinstance(c, str) and c else "invalid")
out("invalid")
PYEOF
}

# 내부 헬퍼: agent start 시도 전에 만들어진 tab 을 최선을 다해 정리한다(결과는 보지 않는다).
#   agent 가 아직 붙지 않은 tab 이므로 남겨두면 빈 셸 tab 하나가 목록에 남는다.
_session_launch_close_tab_best_effort() {  # <tab-id>
  local of; of="$(mktemp)" || return 0
  _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$of" herdr tab close "$1" || true
  rm -f "$of"
}

# 내부 헬퍼: 화면 파일에서 claude 입력창(마지막 두 가로줄 사이)에 인계 문구가 남아 있는지 판정합니다.
#   return 0 남아 있음 / 1 입력창은 찾았고 인계 문구가 없음 / 3 입력창을 찾지 못함(판정 불가).
#   표식은 둘입니다. claude 는 여러 줄 붙여넣기를 `[Pasted text #1 +3 lines]` 로 접어 보이고
#   (2026-12-03 실측, Claude Code 2.1.335 — 인계 문구는 붙여넣기로 들어갑니다), 접지 않으면 첫 줄
#   `작업(FR): <slug>` 가 보입니다. 빈 입력창도 회색 추천 문구(`❯ Try "..."`)가 글자로 읽히므로
#   「비어 있지 않음」 만으로는 판정하지 않습니다.
_session_handoff_input_pending() {  # <screen-file> <slug>
  local f="$1" slug="$2" line i=0
  local sep_re='^[[:space:]]*(─)+[[:space:]]*$' prompt_re='^[[:space:]]*❯'
  local -a lines=() seps=()
  while IFS= read -r line || [[ -n "$line" ]]; do
    lines+=("$line")
    [[ "$line" =~ $sep_re ]] && seps+=("$i")
    i=$((i + 1))
  done < "$f"
  (( ${#seps[@]} >= 2 )) || return 3
  local a="${seps[${#seps[@]}-2]}" b="${seps[${#seps[@]}-1]}"
  (( b - a >= 2 )) || return 3
  [[ "${lines[a+1]}" =~ $prompt_re ]] || return 3
  local j region=""
  for (( j = a + 1; j < b; j++ )); do region+="${lines[j]}"$'\n'; done
  [[ "$region" == *"[Pasted text #"* || "$region" == *"작업(FR): ${slug}"* ]] && return 0
  return 1
}

# 내부 헬퍼: 입력창에 인계 문구가 남은 채 세션이 idle 이면 **Enter 만 한 번** 보내고 처리 시작을 기다립니다.
#   문구는 다시 보내지 않으므로 지시가 두 번 들어가지 않습니다. 이 키는 세션을 띄운 lifecycle 자신이
#   보내는 것이고, 승인 창(blocked)에는 보내지 않습니다 — idle 이 아니면 아무것도 보내지 않습니다.
#   결과는 SL_HANDOFF_RECOVER_NOTE(사유 기록용 한 구절)와 SL_HANDOFF_LAST_STATUS(마지막으로 읽은 agent_status)에 남깁니다.
#   return 0 Enter 를 보냈고 처리 시작을 확인함(working·blocked 관측, 또는 입력창이 비워짐)
#          1 입력창에 인계 문구가 없음 — 아무것도 보내지 않음
#          2 Enter 를 보냈지만 처리 시작을 확인하지 못함(또는 Enter 전송 결과를 모름)
#          3 판정 불가(idle 아님·상태나 화면 읽기 실패·입력창을 찾지 못함) — 아무것도 보내지 않음
_session_handoff_enter_recover() {  # <agent-name> <slug> <wait-secs>
  local name="$1" slug="$2" wsecs="$3" f rc st prc
  local short="${RD_LAUNCH_TIMEOUT:-5}"
  SL_HANDOFF_RECOVER_NOTE=""; SL_HANDOFF_LAST_STATUS=""
  f="$(mktemp)" || { SL_HANDOFF_RECOVER_NOTE="임시 파일 생성 실패"; return 3; }
  _session_launch_run_with_timeout "$short" "$f" herdr agent get "$name"
  rc=$?
  st=""; [[ "$rc" -eq 0 ]] && st="$(_session_launch_agent_status "$f")"
  SL_HANDOFF_LAST_STATUS="$st"
  if [[ "$st" != idle ]]; then
    rm -f "$f"
    if [[ -n "$st" ]]; then SL_HANDOFF_RECOVER_NOTE="세션이 idle 이 아님(${st})"
    else SL_HANDOFF_RECOVER_NOTE="상태 읽기 실패(agent get rc=${rc})"; fi
    return 3
  fi
  _session_launch_run_with_timeout "$short" "$f" herdr agent read "$name" --source visible
  rc=$?
  if [[ "$rc" -ne 0 ]]; then
    rm -f "$f"; SL_HANDOFF_RECOVER_NOTE="화면 읽기 실패(agent read rc=${rc})"; return 3
  fi
  prc=0; _session_handoff_input_pending "$f" "$slug" || prc=$?
  if [[ "$prc" -ne 0 ]]; then
    rm -f "$f"
    if [[ "$prc" -eq 1 ]]; then SL_HANDOFF_RECOVER_NOTE="입력창에 인계 문구 없음"; return 1; fi
    SL_HANDOFF_RECOVER_NOTE="화면에서 입력창을 찾지 못함"; return 3
  fi
  _session_launch_run_with_timeout "$short" "$f" herdr agent send-keys "$name" Enter
  rc=$?
  if [[ "$rc" -ne 0 ]]; then
    rm -f "$f"; SL_HANDOFF_RECOVER_NOTE="Enter 전송 결과를 모름(send-keys rc=${rc})"; return 2
  fi
  printf '입력창에 인계 문구가 남아 있어 Enter 를 한 번 보냈습니다(문구는 다시 보내지 않습니다) — 처리 시작을 최대 %s초 기다립니다.\n' "$((wsecs + 5))" >&2
  _session_launch_run_with_timeout "$((wsecs + 5))" "$f" \
    herdr agent wait "$name" --until working --until blocked --timeout "$((wsecs * 1000))"
  rc=$?
  if [[ "$rc" -eq 0 ]]; then
    st="$(_session_launch_agent_status "$f")"
    rm -f "$f"
    SL_HANDOFF_LAST_STATUS="${st:-$SL_HANDOFF_LAST_STATUS}"
    SL_HANDOFF_RECOVER_NOTE="Enter 로 제출함(처리 시작 관측${st:+: ${st}})"
    return 0
  fi
  # 짧은 턴은 wait 를 걸기 전에 working 을 지나 idle 로 돌아올 수 있다 — 입력창이 비워졌으면 제출된 것이다.
  _session_launch_run_with_timeout "$short" "$f" herdr agent read "$name" --source visible
  rc=$?
  prc=3; [[ "$rc" -eq 0 ]] && { prc=0; _session_handoff_input_pending "$f" "$slug" || prc=$?; }
  rm -f "$f"
  if [[ "$prc" -eq 1 ]]; then
    SL_HANDOFF_RECOVER_NOTE="Enter 로 제출함(입력창이 비워짐)"
    return 0
  fi
  SL_HANDOFF_RECOVER_NOTE="Enter 를 보냈지만 처리 시작을 확인하지 못함"
  return 2
}

# 내부 헬퍼: 화면 기록에 인계 문구가 이미 제출된 흔적(`작업(FR): <slug>`)이 있는지 봅니다. 0 있음 / 1 없거나 읽지 못함.
#   제출된 메시지는 기록에 `❯ 작업(FR): <slug>` 와 다음 줄들로 펼쳐져 남습니다(2026-12-03 실측). herdr 의 기록은
#   약 1,000줄이라 긴 세션에서는 흔적이 밀려나 있을 수 있습니다 — 그때는 1(확인 못 함)이고 호출부가 사람에게 넘깁니다.
#   이 함수는 입력창에 문구가 없다고(D1 rc 1) 판정한 뒤에만 부르므로, 찾은 흔적은 입력창이 아니라 기록에 있습니다.
_session_handoff_submitted_in_history() {  # <agent-name> <slug>
  local f rc
  f="$(mktemp)" || return 1
  _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$f" herdr agent read "$1" --source recent --lines 1000
  rc=$?
  if [[ "$rc" -eq 0 ]] && grep -qF -- "작업(FR): $2" "$f"; then rm -f "$f"; return 0; fi
  rm -f "$f"; return 1
}

# 인계 전달 — session_handoff_deliver 의 herdr 갈래입니다. 계약(반환값·mode·SL_DELIVER_REASON·SL_DELIVER_HANDOFF)은 그 함수의 주석을 따릅니다.
sb_herdr_handoff_deliver() {  # <slug> <worktree-path> <request-path> <mode: first|send|recheck> <agent>
  local slug="$1" wt="$2" req="$3" mode="${4:-send}" agent="${5:-claude}"
  local agent_name handoff outfile errfile rc psecs
  agent_name="$(_session_launch_agent_name "$slug")"
  psecs="$(_session_launch_timeout_secs RD_LAUNCH_PROMPT_TIMEOUT 15)"
  SL_HANDOFF_LAST_STATUS=""
  # claude 화면 전용 판정(입력창 잔존·Enter 복구·기록 흔적)은 claude 에만 씁니다 — codex·agy 는 화면으로 판정하지 않습니다.
  if [[ "$agent" != claude && "$mode" == recheck ]]; then
    _session_handoff_deliver_unknown "${agent} 세션은 화면으로 제출 여부를 판정하지 않음 — 인계를 다시 보내지 않음"
    printf '%s 세션은 인계가 제출됐는지 화면으로 판정하지 않습니다 — %s 탭 화면을 직접 확인하십시오(인계는 다시 보내지 않았습니다).\n' "$agent" "$slug" >&2
    return 2
  fi
  if [[ "$mode" != first && "$agent" == claude ]]; then
    local pre=0
    _session_handoff_enter_recover "$agent_name" "$slug" "$psecs" || pre=$?
    if [[ "$pre" -eq 0 ]]; then
      _session_handoff_deliver_ok "입력창에 남아 있던 인계 문구를 ${SL_HANDOFF_RECOVER_NOTE}"
      printf '입력창에 남아 있던 인계 문구를 Enter 로 제출했습니다 — 인계를 다시 보내지 않았습니다.\n' >&2
      _session_handoff_blocked_notice
      return 0
    fi
    if [[ "$pre" -eq 2 ]]; then
      _session_handoff_deliver_unknown "입력창에 남아 있던 인계 문구에 Enter 를 보냈지만 처리 시작을 확인하지 못함(마지막 상태 ${SL_HANDOFF_LAST_STATUS:-모름})"
      printf '입력창에 남아 있던 인계 문구에 Enter 를 보냈지만 처리 시작을 확인하지 못했습니다(인계는 다시 보내지 않았습니다).\n' >&2
      _session_handoff_manual_notice "$slug"
      return 2
    fi
    # 이미 작업 중인 세션에 보내면 처리 중인 인계 뒤에 같은 지시가 한 번 더 쌓인다 — 보내지 않는다.
    if [[ "$SL_HANDOFF_LAST_STATUS" == working ]]; then
      _session_handoff_deliver_ok "세션이 이미 작업 중(working)이라 인계를 다시 보내지 않음"
      printf '세션이 이미 작업 중이라 인계를 다시 보내지 않았습니다 — 인계가 처리되고 있는지 herdr 화면에서 확인하십시오.\n' >&2
      return 0
    fi
    if [[ "$mode" == recheck ]]; then
      if [[ "$SL_HANDOFF_LAST_STATUS" == blocked ]]; then
        _session_handoff_deliver_unknown "세션이 확인을 기다림(blocked) — 인계를 다시 보내지 않음"
        printf '세션이 확인을 기다립니다 — %s 탭에서 승인한 뒤 화면을 확인하십시오(인계는 다시 보내지 않았습니다).\n' "$slug" >&2
        return 2
      fi
      if [[ "$pre" -eq 1 ]] && _session_handoff_submitted_in_history "$agent_name" "$slug"; then
        _session_handoff_deliver_ok "인계는 이미 제출됨(화면 기록에 인계 문구) — 다시 보내지 않음"
        printf '인계는 이미 제출됐습니다(화면 기록에 인계 문구가 있음) — 다시 보내지 않았습니다.\n' >&2
        return 0
      fi
      _session_handoff_deliver_unknown "제출 여부를 확인하지 못함(${SL_HANDOFF_RECOVER_NOTE:-이유 모름}) — 인계를 다시 보내지 않음"
      printf '인계가 제출됐는지 확인하지 못했습니다(%s) — 기동 때 제출 여부를 몰랐으므로 인계를 다시 보내지 않았습니다.\n' "${SL_HANDOFF_RECOVER_NOTE:-이유 모름}" >&2
      _session_handoff_manual_notice "$slug"
      return 2
    fi
  fi
  local hfile=""
  hfile="$(session_handoff_file_path "$wt")" || hfile=""
  [[ -n "$hfile" && -f "$hfile" ]] || hfile=""
  handoff="$(session_handoff_text "$slug" "$req" "$wt" "$hfile" "$(session_handoff_autopilot "$wt")")"
  outfile="$(mktemp)" || return 1
  errfile="$(mktemp)" || { rm -f "$outfile"; return 1; }
  printf '시작 프롬프트 처리 확인: %s — 작업 시작을 최대 %s초 기다립니다.\n' "$slug" "$((psecs + 5))" >&2
  RD_SL_ERRFILE="$errfile" _session_launch_run_with_timeout "$((psecs + 5))" "$outfile" \
    herdr agent prompt "$agent_name" "$handoff" \
      --wait --until working --until blocked --timeout "$((psecs * 1000))"
  rc=$?
  if [[ "$rc" -eq 0 ]]; then
    local status
    status="$(_session_launch_agent_status "$outfile")"
    rm -f "$outfile" "$errfile"
    SL_DELIVER_HANDOFF="sent"
    case "$status" in
      working) ;;
      blocked)
        printf '시작 프롬프트는 제출됐고 세션이 확인을 기다립니다 — herdr 화면에서 승인해 주십시오.\n' >&2 ;;
      *)
        printf '시작 프롬프트는 제출됐지만 처리 상태를 읽지 못했습니다 — 세션 화면에서 승인 대기 여부를 확인해 주십시오.\n' >&2 ;;
    esac
    return 0
  fi
  local cls code="" reason
  cls="$(_session_launch_json_classify "$errfile")"
  rm -f "$outfile" "$errfile"
  [[ "$cls" == error$'\t'* ]] && code="${cls#error$'\t'}"
  if [[ "$code" == "agent_blocked" ]]; then
    SL_DELIVER_REASON="agent prompt 거부(agent_blocked) — 세션이 확인을 기다려 인계를 보내지 않음"
    SL_DELIVER_HANDOFF="unsent"
    if [[ "$mode" == first ]]; then
      printf '세션이 확인을 기다리고 있어 시작 프롬프트를 보내지 않았습니다 — 승인한 뒤 전달: %s\n' "$(_session_launch_resume_cmd "$slug")" >&2
    else
      # resolve-launch 는 이미 ok 로 확정했으므로 재실행을 권하지 않는다 — 인계 문구는 resolve-launch 가 이어서 출력한다.
      printf '세션이 확인을 기다리고 있어 인계를 보내지 않았습니다 — %s 탭에서 승인한 뒤 아래 인계 문구를 붙여 넣으십시오.\n' "$slug" >&2
    fi
    return 1
  fi
  if [[ "$rc" -eq 124 ]]; then reason="응답 시간 초과"
  elif [[ -n "$code" ]]; then reason="$code"
  else reason="응답 형식 이상"
  fi
  printf '시작 프롬프트가 처리됐는지 확인하지 못했습니다(%s) — 입력창을 확인합니다.\n' "$reason" >&2
  # 확인 실패 뒤 복구 — 문구가 Enter 없이 입력창에 남았으면 Enter 만 보낸다.
  local rec=0
  if [[ "$agent" != claude ]]; then
    rec=3; SL_HANDOFF_RECOVER_NOTE="${agent} 세션은 화면 판정을 하지 않음"
  else
    _session_handoff_enter_recover "$agent_name" "$slug" "$psecs" || rec=$?
  fi
  local why="agent prompt 확인 실패(${reason}, rc=${rc}) / 마지막 상태 ${SL_HANDOFF_LAST_STATUS:-모름} / 복구: ${SL_HANDOFF_RECOVER_NOTE:-시도 안 함}"
  if [[ "$rec" -eq 0 ]]; then
    _session_handoff_deliver_ok "$why"
    printf '입력창에 남아 있던 인계 문구를 Enter 로 제출해 복구했습니다.\n' >&2
    _session_handoff_blocked_notice
    return 0
  fi
  _session_handoff_deliver_unknown "$why"
  case "$rec" in
    1) printf '세션이 idle 이고 입력창에 인계 문구가 없습니다 — 인계가 입력되지 않았을 수 있습니다.\n' >&2 ;;
    2) printf 'Enter 를 보냈지만 처리 시작을 확인하지 못했습니다.\n' >&2 ;;
    *)
      if [[ "$agent" != claude ]]; then printf '%s 탭 화면을 직접 확인하십시오(%s 세션은 화면으로 판정하지 않습니다).\n' "$slug" "$agent" >&2
      else printf '화면으로 판정하지 못했습니다(%s).\n' "${SL_HANDOFF_RECOVER_NOTE:-이유 모름}" >&2; fi ;;
  esac
  if [[ "$mode" == first ]]; then
    # 이 시점의 launch 는 unknown 이라 resolve-launch 를 실행할 수 있다(호출 세션 AI 도 실행 가능).
    printf '다시 확인: %s — 입력창에 인계 문구가 남아 있으면 Enter 만 보내고, 이미 제출됐으면 그대로 둡니다(문구를 다시 보내지 않습니다).\n' "$(_session_launch_resume_cmd "$slug")" >&2
  else
    _session_handoff_manual_notice "$slug"
  fi
  return 2
}

# session_handoff_deliver 의 결과 기록 헬퍼 — 성공(sent)·제출 여부 모름(uncertain).
_session_handoff_deliver_ok() { SL_DELIVER_REASON="$1"; SL_DELIVER_HANDOFF="sent"; }
_session_handoff_deliver_unknown() { SL_DELIVER_REASON="$1"; SL_DELIVER_HANDOFF="uncertain"; }

# Enter 복구가 처리 시작을 blocked 로 확인했으면 정상 전달과 같은 승인 안내를 냅니다.
_session_handoff_blocked_notice() {
  [[ "$SL_HANDOFF_LAST_STATUS" == blocked ]] || return 0
  printf '시작 프롬프트는 제출됐고 세션이 확인을 기다립니다 — herdr 화면에서 승인해 주십시오.\n' >&2
}

# resolve-launch 안(이미 ok 로 확정)에서 자동 복구가 끝났을 때의 사람 안내. resolve-launch 재실행은 권하지 않습니다.
_session_handoff_manual_notice() {  # <slug>
  printf '자동 복구로 확인하지 못했습니다 — %s 탭 화면에서 입력창에 문구가 남아 있으면 Enter 를 눌러 주십시오.\n' "$1" >&2
}

# 기동 — session_launch 의 herdr 갈래입니다. 결과는 stdout 한 줄(ok|failed|unknown)입니다.
sb_herdr_launch() {  # <worktree-path> <slug> <request-path> <model> <effort> <agent>
  local wt="$1" slug="$2" req="$3" model="${4-}" effort="${5-}" agent="${6:-claude}"
  local timeout="${RD_LAUNCH_TIMEOUT:-5}"
  # herdr 경로: tab create(cwd·env·label 을 인자로 직접 전달) → agent start → agent prompt.
  #   id 는 반드시 JSON 응답에서 파싱한다(추측 금지). --no-focus 로 사용자 focus 를 뺏지 않는다.
  #   어느 단계든 실패하면 failed, 판정 불가하면 unknown 을 낸다. worktree 는 지우지 않는다.
  #
  # **pane 분할이 아니라 tab 을 만든다** (2026-09-16 사용자 확인). 두 가지 이유다.
  #   ① 화면: pane 분할은 동시 진행 작업이 늘수록 한 화면을 N 등분한다. FR 작업은 각자
  #      길게 독립적으로 도는 것이라 나란히 볼 이유가 적다.
  #   ② **식별**: herdr 의 agents 패널은 행마다 그 에이전트가 있는 **tab 의 label** 을
  #      보여준다(실측). pane 분할은 새 tab 을 만들지 않으므로 여러 작업이 전부 같은
  #      label 한 줄에 겹쳐 어느 행이 어느 작업인지 읽을 수 없다. tab 을 만들면 작업마다
  #      별도 행이 생기고 `--label` 에 실은 slug 가 그 자리에 그대로 보인다.
  # workspace 는 현재 세션의 것을 명시한다(`HERDR_WORKSPACE_ID`) — 같은 프로젝트의 작업을
  # 그 프로젝트 workspace 안에 모아 두기 위해서다(workspace 는 프로젝트 단위로 쓰인다).
  #
  # cwd·환경 전달: 새 셸에 `send-text` 로 타이핑해 넣는 방식은 그 셸이 입력을 받을 준비가
  # 됐다는 보장이 없어 경합이 생긴다(agent start 가 곧바로 이어지면 cd·export 가 씹힐 수
  # 있다). `tab create` 가 `--cwd`·`--env` 를 직접 받으므로 인자로 넘겨 경합을 없앤다.
  local outfile rc pane_id tab_id agent_name agy_trusted=1
  agent_name="$(_session_launch_agent_name "$slug")"
  if [[ "$agent" == agy ]] && ! _session_launch_agy_trusted "$wt"; then agy_trusted=0; fi
  # mktemp 실패는 4상태 계약(ok/failed/none/unknown) 안에서 끝낸다 — 함수 계약이
  # stdout 한 줄이므로 exit 로 프로세스를 죽이면 호출부가 빈 값을 색인에 기록한다.
  outfile="$(mktemp)" || {
    printf '자동 기동에 실패했습니다(%s). 아래 명령으로 시작하십시오.\n' "임시 파일 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2
    printf '%s\n' "$(session_launch_command "$wt" "$slug" "$model" "$effort" "$agent")" >&2
    printf 'failed\n'; return 0
  }
  local -a _envargs=(--env "RD_CHILD_SESSION=1")
  [[ "$agent" == claude ]] || _envargs+=(--env "RD_AGENT=$agent")
  _session_launch_run_with_timeout "$timeout" "$outfile" \
    herdr tab create --workspace "${HERDR_WORKSPACE_ID:-}" --no-focus \
      --cwd "$wt" --label "$slug" "${_envargs[@]}"
  rc=$?
  if [[ $rc -ne 0 ]]; then
    rm -f "$outfile"
    printf '자동 기동에 실패했습니다(tab create, rc=%s). 아래 명령으로 시작하십시오.\n' "$rc" >&2
    printf '%s\n' "$(session_launch_command "$wt" "$slug" "$model" "$effort" "$agent")" >&2
    printf 'failed\n'; return 0
  fi
  pane_id="$(_session_launch_parse_pane_id "$outfile")"
  tab_id="$(_session_launch_parse_tab_id "$outfile")"
  rm -f "$outfile"
  # 호출부(promote)가 탭 id 를 색인에 남기도록 메타 파일에 쓴다. stdout 계약은 그대로다.
  if [[ -n "${RD_LAUNCH_META_FILE:-}" && -n "$tab_id" ]]; then
    printf 'launch-tab=%s\n' "$tab_id" > "$RD_LAUNCH_META_FILE" 2>/dev/null || true
  fi
  if [[ -z "$pane_id" ]]; then
    # tab create 는 성공(rc=0)했지만 pane_id 를 응답에서 찾지 못한 경우다. agent 를 붙일
    # 대상을 알 수 없다. tab_id 를 건졌으면 그 tab 은 닫아 빈 tab 을 남기지 않는다.
    [[ -n "$tab_id" ]] && _session_launch_close_tab_best_effort "$tab_id"
    printf '자동 기동에 실패했습니다(pane id 를 응답에서 찾지 못했습니다). 아래 명령으로 시작하십시오.\n' >&2
    printf '%s\n' "$(session_launch_command "$wt" "$slug" "$model" "$effort" "$agent")" >&2
    printf 'failed\n'; return 0
  fi

  # agent start 는 에이전트가 입력을 받을 준비가 될 때까지 herdr 가 막았다가 응답한다. 그 대기를
  # herdr `--timeout` 에 맡기고 스크립트 상한은 5초 더 길게 둔다(짧은 호출 상한 RD_LAUNCH_TIMEOUT
  # 에 묶으면 claude 준비가 늦을 때 클라이언트를 응답 전에 죽인다). `--timeout` 은 `--` 앞이다.
  local ssecs
  ssecs="$(_session_launch_timeout_secs RD_LAUNCH_START_TIMEOUT 60)"
  printf '세션 기동 대기: %s — 세션이 입력을 받을 준비가 될 때까지 최대 %s초 기다립니다.\n' "$slug" "$((ssecs + 5))" >&2
  # **`agent_pane_busy` 는 짧게 다시 부른다** (2026-11-06 실측). 새 tab 의 셸이 시작 스크립트의
  # 자식 프로세스(path_helper·fnm·ls 등)를 포그라운드로 돌리는 순간에 부르면 herdr 가 이 코드로
  # 거부한다. 거부는 아무것도 입력하지 않고 이름도 점유하지 않으므로 같은 pane·이름으로 다시 부른다.
  #   창(bsecs)은 「새 시도를 시작해도 되는 시간」 이다. 0.5초 쉬기 전과 뒤에 검사한다. 이미 시작한
  #   시도는 창과 관계없이 기존 상한까지 기다리고, 그 결과는 아래 기존 분기가 처리한다(결과 우선).
  #   rc=124 는 busy 본문이 있어도 「결과를 모름」 이라 재시도하지 않는다.
  local bsecs bstart bdeadline nretry=0 bnotice=""
  bsecs="$(_session_launch_timeout_secs RD_LAUNCH_BUSY_RETRY_SECS 30 0 120)"
  bstart=$SECONDS; bdeadline=$((SECONDS + bsecs))
  local errfile="" start_body="" _cls_out="" _cls_err=""
  while :; do
    outfile="$(mktemp)" || {
      # tab 은 이미 만들어졌고 agent 는 아직 안 붙었다 — 위 갈래와 같은 정리를 한다.
      _session_launch_close_tab_best_effort "$tab_id"
      printf '자동 기동에 실패했습니다(%s). 아래 명령으로 시작하십시오.\n' "임시 파일 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2
      printf '%s\n' "$(session_launch_command "$wt" "$slug" "$model" "$effort" "$agent")" >&2
      printf 'failed\n'; return 0
    }
    errfile="$(mktemp)" || errfile=""
    sl_agent_argv "$agent" "$model" "$effort" "$wt"
    if [[ ${#_SL_ARGS[@]} -gt 0 ]]; then
      RD_SL_ERRFILE="${errfile:-/dev/null}" _session_launch_run_with_timeout "$((ssecs + 5))" "$outfile" \
        herdr agent start "$agent_name" --kind "$agent" --pane "$pane_id" --timeout "$((ssecs * 1000))" -- ${_SL_ARGS[@]+"${_SL_ARGS[@]}"}
    else
      RD_SL_ERRFILE="${errfile:-/dev/null}" _session_launch_run_with_timeout "$((ssecs + 5))" "$outfile" \
        herdr agent start "$agent_name" --kind "$agent" --pane "$pane_id" --timeout "$((ssecs * 1000))"
    fi
    rc=$?
    # 오류 JSON 은 stderr 로 나온다(2026-10-29 실측) — stdout 파일만 읽으면 start_body 가 늘 비어
    # `agent_not_ready` 분기가 타지 않는다. 판정은 두 파일을 각각 분류해 하고, start_body 는
    # 진단 출력용으로 둘을 이어 붙인다.
    _cls_out="$(_session_launch_json_classify "$outfile")"
    _cls_err=""
    [[ -n "$errfile" ]] && _cls_err="$(_session_launch_json_classify "$errfile")"
    start_body="$(cat "$outfile" ${errfile:+"$errfile"} 2>/dev/null)"
    rm -f "$outfile" ${errfile:+"$errfile"}
    [[ $rc -ne 0 && $rc -ne 124 ]] || break
    [[ "$_cls_out" == $'error\tagent_pane_busy' || "$_cls_err" == $'error\tagent_pane_busy' ]] || break
    (( SECONDS < bdeadline )) || break
    if [[ -z "$bnotice" ]]; then
      printf 'agent start: 새 탭의 셸이 아직 준비 중입니다(agent_pane_busy) — 최대 %s초 동안 다시 시도합니다.\n' "$bsecs" >&2
      bnotice=1
    fi
    sleep 0.5
    (( SECONDS < bdeadline )) || break
    nretry=$((nretry + 1))
  done
  if [[ -n "$bnotice" ]]; then
    printf 'agent start: 셸이 아직 준비 중이라(agent_pane_busy) %s회 다시 시도했습니다(%s초).\n' "$nretry" "$((SECONDS - bstart))" >&2
  fi
  if [[ $rc -ne 0 ]]; then
    # 원인 확인용 계측 — 연속 기동 때 관측된 rc=1 은 응답이 버려져 원인을 알 수 없었다.
    printf 'agent start 응답(rc=%s): %s\n' "$rc" "$(printf '%s' "$start_body" | tr '\n' ' ' | cut -c1-500)" >&2
    # **`agent_not_ready` 는 실패가 아니다** (2026-09-16 실측). 새 worktree 는 늘 처음 여는
    # 경로라 claude 가 기동 직후 신뢰 확인 같은 다이얼로그를 띄우고 `blocked` 로 들어가는데,
    # 그때 `agent start` 가 이 코드로 rc≠0 을 낸다. **에이전트는 멀쩡히 떠 있다.** 이것을
    # failed 로 보고 tab 을 닫으면 사람이 승인하기도 전에 방금 뜬 세션을 죽인다 — 그리고
    # 이 다이얼로그는 예외가 아니라 정상 착수의 거의 매번이다. 승인은 사람이 하는 것이므로
    # 여기서는 손대지 않고 unknown 으로 넘겨 확인 방법만 알린다.
    if [[ "$_cls_out" == $'error\tagent_not_ready' || "$_cls_err" == $'error\tagent_not_ready' ]]; then
      printf '세션이 떴지만 시작 단계에서 확인을 기다리고 있습니다(blocked) — herdr 화면에서 승인해 주십시오.\n' >&2
      printf '승인 뒤 인계 전달: %s\n' "$(_session_launch_resume_cmd "$slug")" >&2
      _session_launch_meta_put launch-reason "agent start 거부(agent_not_ready) — 시작 단계에서 확인 대기, 인계 보내지 않음"
      _session_launch_meta_put launch-handoff unsent
      printf 'unknown\n'; return 0
    fi
    # **타임아웃(rc=124)은 실패의 증거가 아니다** (F3). 시작 요청은 이미 보냈고, 서버가
    # 에이전트를 만든 뒤 응답만 늦어도 같은 값이 나옵니다. 여기서 tab 을 닫으면 방금 뜬
    # 세션을 죽입니다 — 정리는 **시작되지 않았음이 확인된 오류**에만 합니다.
    if [[ $rc -eq 124 ]]; then
      printf '시작 요청 뒤 응답이 시간 안에 오지 않았습니다(agent start 타임아웃) — 세션이 살아 있을 수 있어 tab 을 닫지 않습니다.\n' >&2
      printf '확인·인계: %s\n' "$(_session_launch_resume_cmd "$slug")" >&2
      _session_launch_meta_put launch-reason "agent start 응답 시간 초과(rc=124) — 인계 보내지 않음"
      _session_launch_meta_put launch-handoff unsent
      printf 'unknown\n'; return 0
    fi
    # agent 가 붙지 못한 tab 은 빈 셸만 남으므로 최선을 다해 닫는다(worktree 는 건드리지 않는다).
    _session_launch_close_tab_best_effort "$tab_id"
    printf '자동 기동에 실패했습니다(agent start, rc=%s). 아래 명령으로 시작하십시오.\n' "$rc" >&2
    printf '%s\n' "$(session_launch_command "$wt" "$slug" "$model" "$effort" "$agent")" >&2
    printf 'failed\n'; return 0
  fi

  # agy 신뢰 기록이 없으면 인계를 보내지 않습니다(compete spec D7). 신뢰 창이 떠 있으면 인계 문구가 그 창에 입력됩니다.
  #   rd 는 agy 신뢰 설정을 고치지 않고(--settings 로 세션 한정 신뢰를 넣지도 않음), 사람이 승인한 뒤 재전달합니다.
  if [[ "$agent" == agy && "$agy_trusted" -eq 0 ]]; then
    printf 'agy 세션이 이 폴더(%s)를 처음 열어 신뢰 창을 띄울 수 있습니다 — %s 탭에서 승인하십시오(창이 없으면 그대로 두십시오). 신뢰 창에 인계 문구가 입력되지 않도록 인계는 아직 보내지 않았습니다. rd 는 agy 신뢰 설정을 고치지 않습니다.\n' "$wt" "$slug" >&2
    printf '승인 뒤 인계 전달: %s\n' "$(_session_launch_resume_cmd "$slug")" >&2
    _session_launch_meta_put launch-reason "agy 신뢰 기록 없음 — 인계 보내지 않음"
    _session_launch_meta_put launch-handoff unsent
    printf 'unknown\n'; return 0
  fi

  # 인계 전달 — 문구·호출 모두 재사용 헬퍼가 담당합니다(F4). 승인 뒤 재개 경로
  # (`task_resolve_launch`)가 같은 헬퍼를 씁니다.
  # 사유(SL_DELIVER_REASON)와 인계 전달 상태(launch-handoff)를 기동 메타 파일에 남긴다 — promote 가 색인으로 옮기고,
  # resolve-launch 가 그 상태로 재전달 모드를 고른다(unsent 만 다시 보낼 수 있다).
  if ! session_handoff_deliver "$slug" "$wt" "$req" herdr first "$agent"; then
    # agent start 는 이미 성공했다 — 세션이 살아 있을 수 있으므로 tab 을 닫지 않는다.
    printf '세션은 시작됐지만 인계 전달을 확인하지 못했습니다(agent prompt) — 세션이 살아 있을 수 있습니다.\n' >&2
    _session_launch_meta_put launch-reason "${SL_DELIVER_REASON:-agent prompt 실패}"
    _session_launch_meta_put launch-handoff "${SL_DELIVER_HANDOFF:-uncertain}"
    printf 'unknown\n'; return 0
  fi
  [[ -n "${SL_DELIVER_REASON:-}" ]] && _session_launch_meta_put launch-reason "$SL_DELIVER_REASON"
  _session_launch_meta_put launch-handoff sent

  printf 'ok\n'; return 0
}

# 생존 조회 — session_probe 의 herdr 갈래입니다. stdout: alive|dead|unknown.
sb_herdr_probe() {  # <slug> <worktree-path>
  local slug="$1" wt="${2:-}"
  local timeout="${RD_LAUNCH_TIMEOUT:-5}"
  local outfile errfile rc cls cwd
  # 조회 자체를 시도하지 못했으므로 dead 가 아니라 unknown 이다 — dead 로 오판하면
  # 호출부(resolve-launch)가 살아 있는 세션을 failed 로 확정해 버린다.
  outfile="$(mktemp)" || { printf 'unknown\n'; return 0; }
  errfile="$(mktemp)" || { rm -f "$outfile"; printf 'unknown\n'; return 0; }
  RD_SL_ERRFILE="$errfile" _session_launch_run_with_timeout "$timeout" "$outfile" \
    herdr agent get "$(_session_launch_agent_name "$slug")"
  rc=$?
  if [[ $rc -ne 0 ]]; then
    # dead 는 herdr 가 구조화된 `agent_not_found` 를 낸 경우뿐이다. 그 밖의 실패(다른 코드·
    # 타임아웃·응답 이상)는 세션이 없다는 증거가 아니다.
    cls="$(_session_launch_json_classify "$errfile")"
    rm -f "$outfile" "$errfile"
    [[ "$cls" == $'error\tagent_not_found' ]] && printf 'dead\n' || printf 'unknown\n'
    return 0
  fi
  cls="$(_session_launch_json_classify "$outfile")"
  rm -f "$outfile" "$errfile"

  # 실제 응답은 단수 `result.agent` 객체다(배열 `agents` 는 `agent list` 의 스키마).
  case "$cls" in
    agent$'\t'*) cwd="${cls#agent$'\t'}" ;;
    *) printf 'unknown\n'; return 0 ;;
  esac

  if [[ -n "$wt" ]]; then
    [[ -n "$cwd" ]] || { printf 'unknown\n'; return 0; }
    # 다른 작업을 맡은(cwd 가 다른) 세션을 alive 로 보지 않는다.
    [[ "$cwd" == "$wt" ]] && printf 'alive\n' || printf 'dead\n'
    return 0
  fi

  printf 'alive\n'; return 0
}

# herdr agent list 관측. stdout: `ok` | `unknown<TAB><원인>`. outfile: 비어 있지 않은 cwd·foreground_cwd 한 줄씩.
session_observe_agents() {  # <outfile>
  local out="$1" tmp rc=0 st
  : > "$out"
  if ! session_backend_usable herdr; then
    printf 'unknown\therdr 사용 불가\n'; return 0
  fi
  tmp="$(mktemp)" || { printf 'unknown\tagent list 실패\n'; return 0; }
  _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$tmp" herdr agent list || rc=$?
  if [[ $rc -eq 124 ]]; then rm -f "$tmp"; printf 'unknown\tagent list 시간 초과\n'; return 0; fi
  if [[ $rc -ne 0 ]]; then rm -f "$tmp"; printf 'unknown\tagent list 실패\n'; return 0; fi
  if ! command -v python3 >/dev/null 2>&1; then
    rm -f "$tmp"; printf 'unknown\tagent list 응답 형식 이상\n'; return 0
  fi
  # 첫 줄: ok | invalid | nocwd, 이후 줄: 경로
  python3 -I - "$tmp" > "$tmp.parsed" <<'PYEOF3' || true
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        d = json.load(f)
    agents = d["result"]["agents"]
    if not isinstance(agents, list):
        raise ValueError
except Exception:
    print("invalid")
    sys.exit(0)
paths = []
nocwd = False
for a in agents:
    got = False
    if isinstance(a, dict):
        for k in ("cwd", "foreground_cwd"):
            v = a.get(k)
            if isinstance(v, str) and v and "\n" not in v:
                paths.append(v)
                got = True
    if not got:
        nocwd = True
print("nocwd" if nocwd else "ok")
for p in paths:
    print(p)
PYEOF3
  st="$(head -1 "$tmp.parsed" 2>/dev/null)"
  tail -n +2 "$tmp.parsed" > "$out" 2>/dev/null || true
  rm -f "$tmp" "$tmp.parsed"
  case "$st" in
    ok)     printf 'ok\n' ;;
    nocwd)  printf 'unknown\tagent list 항목의 cwd 부재\n' ;;
    *)      : > "$out"; printf 'unknown\tagent list 응답 형식 이상\n' ;;
  esac
  return 0
}

# 이름 조회 관측. stdout: `absent` | `alive<TAB>herdr 에이전트 <이름> 생존` | `unknown<TAB><원인>`.
sb_herdr_observe_name() {  # <slug> <wt> <wt-physical>
  local slug="$1" wt="$2" wtp="$3" name tmp errf rc=0 cls
  if ! session_backend_usable herdr; then printf 'unknown\therdr 사용 불가\n'; return 0; fi
  name="$(session_agent_name "$slug")"
  tmp="$(mktemp)" || { printf 'unknown\tagent get 실패\n'; return 0; }
  errf="$(mktemp)" || { rm -f "$tmp"; printf 'unknown\tagent get 실패\n'; return 0; }
  RD_SL_ERRFILE="$errf" _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$tmp" herdr agent get "$name" || rc=$?
  if [[ $rc -eq 124 ]]; then rm -f "$tmp" "$errf"; printf 'unknown\tagent get 시간 초과\n'; return 0; fi
  if [[ $rc -ne 0 ]]; then
    cls="$(_session_launch_json_classify "$errf")"
    rm -f "$tmp" "$errf"
    if [[ "$cls" == $'error\tagent_not_found' ]]; then printf 'absent\n'; else printf 'unknown\tagent get 실패\n'; fi
    return 0
  fi
  rm -f "$errf"
  if ! command -v python3 >/dev/null 2>&1; then
    rm -f "$tmp"; printf 'unknown\tagent get 응답 형식 이상\n'; return 0
  fi
  python3 -I - "$tmp" > "$tmp.parsed" <<'PYEOF4' || true
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        a = json.load(f)["result"]["agent"]
    if not isinstance(a, dict):
        raise ValueError
except Exception:
    print("invalid")
    sys.exit(0)
paths = [a.get(k) for k in ("cwd", "foreground_cwd")]
paths = [p for p in paths if isinstance(p, str) and p and "\n" not in p]
if not paths:
    print("invalid")
    sys.exit(0)
print("ok")
for p in paths:
    print(p)
PYEOF4
  if [[ "$(head -1 "$tmp.parsed" 2>/dev/null)" != "ok" ]]; then
    rm -f "$tmp" "$tmp.parsed"; printf 'unknown\tagent get 응답 형식 이상\n'; return 0
  fi
  tail -n +2 "$tmp.parsed" > "$tmp.paths"
  if _session_file_has_path_in_worktree "$tmp.paths" "$wt" "$wtp"; then
    rm -f "$tmp" "$tmp.parsed" "$tmp.paths"; printf 'alive\therdr 에이전트 %s 생존\n' "$name"; return 0
  fi
  rm -f "$tmp" "$tmp.parsed" "$tmp.paths"
  printf 'unknown\t이름 조회 성공 — worktree 밖 cwd\n'
}

# 내부 헬퍼: `herdr agent list` 응답에서 각 에이전트의 <field> 값을 읽는다 (stdout).
#   첫 줄은 `ok` 또는 `bad`. `ok` 다음 줄부터 값이 한 줄씩 나온다.
#   result.agents 가 배열이 아니거나, 항목 하나라도 객체가 아니거나 <field> 가 빈 값·문자열이 아니면
#   `bad` 다 — 판정할 수 없는 항목을 빼고 「없음」 으로 읽으면 살아 있는 세션을 끝난 것으로 오판한다.
_session_launch_agents_values() {  # <json-file> <field>
  command -v python3 >/dev/null 2>&1 || { printf 'bad\n'; return 0; }
  python3 -I - "$1" "$2" <<'PYEOF4'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        d = json.load(f)
    a = d["result"]["agents"]
    if not isinstance(a, list):
        raise ValueError
    vals = []
    for x in a:
        v = x.get(sys.argv[2]) if isinstance(x, dict) else None
        if not isinstance(v, str) or not v or "\n" in v:
            raise ValueError
        vals.append(v)
except Exception:
    print("bad")
    sys.exit(0)
print("ok")
for v in vals:
    print(v)
PYEOF4
}

# 내부 헬퍼: `herdr agent list` 를 불러 필드 값을 outvar 파일에 둔다.
#   return 0 정상(첫 줄 ok) / 1 조회 실패·응답 형식 이상(판정 불가)
_session_launch_agents_query() {  # <field> <outfile>
  local field="$1" out="$2" raw rc head
  raw="$(mktemp)" || return 1
  _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$raw" herdr agent list
  rc=$?
  if [[ $rc -ne 0 ]]; then rm -f "$raw"; return 1; fi
  _session_launch_agents_values "$raw" "$field" > "$out"
  rm -f "$raw"
  head="$(head -1 "$out")"
  [[ "$head" == ok ]]
}

# 내부 헬퍼: `agent list` 응답에서 <tab-id> 탭 에이전트의 상태와 pane id 를 읽는다 (stdout).
#   첫 줄 `ok` 또는 `bad`. `ok` 다음 줄부터 그 탭 항목마다 `<agent_status><TAB><pane_id>` 한 줄.
#   칸 값이 문자열이 아니거나 비었거나 줄바꿈·탭을 품으면 그 칸은 빈 값이다(상태가 비면 판정 불가로 닫지 않는다).
#   result.agents 가 배열이 아니거나, 항목 하나라도 객체가 아니거나 tab_id 가 비어 있지 않은 문자열이 아니면 `bad` 다 —
#   판정할 수 없는 항목을 빼고 읽으면 그 탭의 세션을 놓쳐 닫을 수 있다. python3 가 없어도 `bad` 다.
_session_launch_tab_agent_states() {  # <json-file> <tab-id>
  command -v python3 >/dev/null 2>&1 || { printf 'bad\n'; return 0; }
  python3 -I - "$1" "$2" <<'PYEOF6'
import json, sys
def cell(v):
    if isinstance(v, str) and v and not any(c in v for c in "\t\r\n"):
        return v
    return ""
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        d = json.load(f)
    agents = d["result"]["agents"]
    if not isinstance(agents, list):
        raise ValueError
    rows = []
    for x in agents:
        t = x.get("tab_id") if isinstance(x, dict) else None
        if not isinstance(t, str) or not t or "\n" in t:
            raise ValueError
        if t == sys.argv[2]:
            rows.append(cell(x.get("agent_status")) + "\t" + cell(x.get("pane_id")))
except Exception:
    print("bad")
    sys.exit(0)
print("ok")
for r in rows:
    print(r)
PYEOF6
}

# 내부 헬퍼: `herdr agent list` 를 불러 <tab-id> 탭 에이전트의 상태·pane id 를 outfile 에 둔다.
#   return 0 정상(첫 줄 ok) / 1 조회 실패·응답 형식 이상(판정 불가)
_session_launch_tab_states_query() {  # <tab-id> <outfile>
  local raw rc
  raw="$(mktemp)" || return 1
  _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$raw" herdr agent list
  rc=$?
  if [[ $rc -ne 0 ]]; then rm -f "$raw"; return 1; fi
  _session_launch_tab_agent_states "$raw" "$1" > "$2"
  rm -f "$raw"
  [[ "$(head -1 "$2")" == ok ]]
}

# 내부 헬퍼: pane 화면(보이는 20줄)의 입력 상자 상태 한 줄 — empty | typing | dialog(입력 상자 대신 선택·승인 창이 떠 있음) | unknown.
#   pane 이 비었거나 화면을 읽지 못하면 unknown 이다. dialog 는 입력 상자를 판독하지 못한 화면에서만 본다(_session_launch_dialog_shown).
_session_tab_pane_input_state() {  # <pane-id>
  local f st
  [[ -n "$1" ]] || { printf 'unknown\n'; return 0; }
  f="$(mktemp)" || { printf 'unknown\n'; return 0; }
  if ! sb_herdr_paint "$1" 20 > "$f"; then rm -f "$f"; printf 'unknown\n'; return 0; fi
  st="$(_session_launch_input_state "$f")"
  [[ "$st" == unknown ]] && _session_launch_dialog_shown "$f" && st=dialog
  rm -f "$f"
  printf '%s\n' "$st"
}

# 내부 헬퍼: pane 의 입력 상자에 보내지 않은 글이 없는지 본다. return 0 빈 입력 / 1 닫지 않음(사유 stdout 한 줄).
#   herdr 가 idle·done 으로 보고해도 화면에 선택·승인 창이 떠 있으면 그 창을 사유로 낸다(상태가 blocked 일 때와 같은 문구).
_session_tab_input_check() {  # <pane-id>
  case "$(_session_tab_pane_input_state "$1")" in
    empty)  return 0 ;;
    typing) printf '입력창에 보내지 않은 글이 있음 — 탭을 닫지 않음\n'; return 1 ;;
    dialog) printf '세션이 승인·질문 창을 띄움 — 탭을 닫지 않음\n'; return 1 ;;
    *)      printf '입력줄을 확인하지 못함 — 탭을 닫지 않음\n'; return 1 ;;
  esac
}

# 내부 헬퍼: tab get 으로 탭 이름이 작업과 같고 pane 이 하나인지 본다.
#   return 0 맞음 / 1 닫지 않음(사유 stdout 한 줄) / 2 탭이 이미 없음
_session_tab_shape_check() {  # <slug> <tab-id>
  local slug="$1" tab="$2" tg errf rc cls fields label pc
  tg="$(mktemp)" || { printf '임시 파일 생성 실패 — 탭을 닫지 않음\n'; return 1; }
  errf="$(mktemp)" || { rm -f "$tg"; printf '임시 파일 생성 실패 — 탭을 닫지 않음\n'; return 1; }
  RD_SL_ERRFILE="$errf" _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$tg" herdr tab get "$tab"
  rc=$?
  if [[ $rc -ne 0 ]]; then
    cls="$(_session_launch_json_classify "$errf")"
    rm -f "$tg" "$errf"
    [[ "$cls" == $'error\ttab_not_found' ]] && return 2
    printf '탭 조회 실패 — 탭을 닫지 않음\n'; return 1
  fi
  # 첫 줄 label, 둘째 줄 pane_count(불리언이 아닌 정수일 때만, 아니면 빈 값). 못 읽으면 둘 다 빈 값.
  fields="$(python3 -I - "$tg" 2>/dev/null <<'PYEOF5'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        t = json.load(f)["result"]["tab"]
except Exception:
    t = {}
l = t.get("label") if isinstance(t, dict) else None
p = t.get("pane_count") if isinstance(t, dict) else None
print(l if isinstance(l, str) and "\n" not in l else "")
print(p if isinstance(p, int) and not isinstance(p, bool) else "")
PYEOF5
)"
  rm -f "$tg" "$errf"
  label="${fields%%$'\n'*}"
  pc=""; [[ "$fields" == *$'\n'* ]] && pc="${fields#*$'\n'}"
  # 번호 접두(`[12] `)는 herdr 가 붙인다. 떼고 slug 와 정확히 같아야 한다 (접두 일치 금지).
  if [[ "$label" =~ ^\[[0-9]+\]\  ]]; then label="${label#*\] }"; fi
  if [[ "$label" != "$slug" ]]; then
    printf '탭 이름이 작업과 다름 — 탭을 닫지 않음\n'; return 1
  fi
  # pane 이 여럿이면 닫지 않는다 — 에이전트 목록에 나오지 않는 pane(사용자가 연 편집기·셸)의 작업을 끝내지 않기 위해서다.
  if [[ -z "$pc" ]]; then printf '탭의 pane 수를 확인하지 못함 — 탭을 닫지 않음\n'; return 1; fi
  if [[ "$pc" != 1 ]]; then printf '탭에 pane 이 %s개 있음 — 탭을 닫지 않음\n' "$pc"; return 1; fi
  return 0
}

# 내부 헬퍼: 작업 탭을 지금 닫아도 되는지 한 번 판정한다.
#   return 0 닫아도 됨 / 1 닫지 않음(사유 stdout 한 줄) / 2 탭이 이미 없음
#   순서: tab get(탭 이름·pane 수) → 에이전트 상태 → 그 탭 에이전트 pane 의 입력 상자.
#   셋째 인자를 주면 통과했을 때 입력 상자를 본 pane 목록을 그 파일에 한 줄씩 쓴다(닫기 바로 앞의 마지막 확인용).
_session_tab_close_check() {  # <slug> <tab-id> [pane 목록 파일]
  local slug="$1" tab="$2" rc vals line
  rc=0; _session_tab_shape_check "$slug" "$tab" || rc=$?
  [[ $rc -eq 0 ]] || return $rc

  vals="$(mktemp)" || { printf '임시 파일 생성 실패 — 탭을 닫지 않음\n'; return 1; }
  if ! _session_launch_tab_states_query "$tab" "$vals"; then
    rm -f "$vals"; printf '에이전트 목록을 확인하지 못함 — 탭을 닫지 않음\n'; return 1
  fi
  if ! _session_tab_states_verdict "$vals"; then rm -f "$vals"; return 1; fi
  # 입력 대기 세션이라도 입력창에 보내지 않은 글이 있으면 닫지 않는다(사용자가 쓰다 다른 탭으로 옮긴 초안).
  while IFS= read -r line || [[ -n "$line" ]]; do
    if ! _session_tab_input_check "${line#*$'\t'}"; then rm -f "$vals"; return 1; fi
  done < <(tail -n +2 "$vals")
  if [[ -n "${3:-}" ]]; then
    tail -n +2 "$vals" | while IFS= read -r line || [[ -n "$line" ]]; do printf '%s\n' "${line#*$'\t'}"; done > "$3"
  fi
  rm -f "$vals"
  return 0
}

# 탭 닫기 — session_tab_close_if_ended 의 herdr 갈래입니다. 정리 규칙과 전제는 그 함수의 주석을 따릅니다.
#   return 0 닫음 / 1 닫지 않음(사유 stdout 한 줄) / 2 이미 없음. 색인의 `launch-tab` 을 읽습니다.
sb_herdr_tab_close() {  # <slug>
  local slug="$1" tab tg rc why panes pane
  tab="$(tasks_index_get "$slug" launch-tab 2>/dev/null || true)"
  if [[ -z "$tab" ]]; then
    printf '탭 식별자 없음 — 직접 닫으십시오\n'; return 1
  fi
  command -v herdr >/dev/null 2>&1 || { printf 'herdr 명령 없음 — 탭을 닫지 않음\n'; return 1; }

  # 첫 판정과 닫기 직전 재판정: 그 사이 에이전트가 일하기 시작했거나, pane 이 생겼거나, 글을 쓰기 시작했을 수 있다.
  rc=0; why="$(_session_tab_close_check "$slug" "$tab")" || rc=$?
  [[ $rc -eq 2 ]] && return 2
  if [[ $rc -ne 0 ]]; then printf '%s\n' "$why"; return 1; fi
  panes="$(mktemp)" || { printf '임시 파일 생성 실패 — 탭을 닫지 않음\n'; return 1; }
  rc=0; why="$(_session_tab_close_check "$slug" "$tab" "$panes")" || rc=$?
  [[ $rc -eq 2 ]] && { rm -f "$panes"; return 2; }
  if [[ $rc -ne 0 ]]; then rm -f "$panes"; printf '%s\n' "$why"; return 1; fi
  # 재판정의 tab get 뒤에도 에이전트 목록·화면 조회가 이어진다. 그 사이 사용자가 탭을 나눴거나 글을 붙여넣었을 수
  #   있으므로 닫기 바로 앞에서 탭 이름·pane 수를 다시 보고, 이어서 재판정이 본 pane 의 입력 상자를 다시 읽는다.
  #   herdr 에 조건부 닫기가 없어 마지막 화면 읽기와 tab close 사이의 틈(herdr 호출 한 번)은 남는다.
  rc=0; why="$(_session_tab_shape_check "$slug" "$tab")" || rc=$?
  [[ $rc -eq 2 ]] && { rm -f "$panes"; return 2; }
  if [[ $rc -ne 0 ]]; then rm -f "$panes"; printf '%s\n' "$why"; return 1; fi
  while IFS= read -r pane || [[ -n "$pane" ]]; do
    if ! why="$(_session_tab_input_check "$pane")"; then rm -f "$panes"; printf '%s\n' "$why"; return 1; fi
  done < "$panes"
  rm -f "$panes"

  tg="$(mktemp)" || { printf '임시 파일 생성 실패 — 탭을 닫지 않음\n'; return 1; }
  _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$tg" herdr tab close "$tab"
  rc=$?
  rm -f "$tg"
  if [[ $rc -ne 0 ]]; then printf '탭 닫기 실패\n'; return 1; fi
  return 0
}

# 호출 세션(herdr pane) 생존 판정 — session_caller_alive 의 herdr 갈래입니다. return 0 생존 / 1 소실 / 2 판정 불가.
sb_herdr_caller_alive() {  # <id>
  local id="$1" out
  out="$(mktemp)" || return 2
  command -v herdr >/dev/null 2>&1 || { rm -f "$out"; return 2; }
  if ! _session_launch_agents_query pane_id "$out"; then rm -f "$out"; return 2; fi
  if grep -qxF -- "$id" "$out"; then rm -f "$out"; return 0; fi
  rm -f "$out"; return 1
}

# ---- 줄기를 읽고 다루는 동작 --------------------------------------------------------
#   /fr do 감시·마감(fr_do/watch.sh·close.sh·stream.sh), 호출 세션 자기 압축(fr_do/self_compact.sh), 발행 큐의 탭 정리
#   (lifecycle/publish_queue.sh)가 부릅니다. 세션 밖(감시 데몬)에서도 부르므로 HERDR_ENV 를 요구하지 않고 herdr 명령만 씁니다.
#   <대상> 은 에이전트 이름(session_agent_name <slug>)이나 pane ID 입니다 — herdr agent 명령은 둘 다 받습니다.
#   herdr 는 표준 입력을 읽으므로 부르는 쪽의 while read 입력을 먹지 않게 </dev/null 로 부릅니다.

# 이 세션의 <대상>(pane ID). herdr pane 밖이면 빈 값입니다.
sb_herdr_self_id() {
  printf '%s\n' "${HERDR_PANE_ID:-}"
}

# 세션 상태 한 줄: <상태>⇥<변화 표지>⇥<화면 ID>. 상태는 idle|working|done|blocked|gone 등 herdr 의 agent_status 입니다.
#   변화 표지는 state_change_seq(주지 않는 herdr 는 빈 값), 화면 ID 는 pane_id 입니다.
#   조회 실패·빈 상태는 gone 입니다(rc 0). 판정 불가(rc 1)는 내지 않습니다.
sb_herdr_status() {  # <대상>
  local info st sq pn
  info="$(herdr agent get "$1" </dev/null 2>/dev/null)"
  st="$(printf '%s' "$info" | grep -o '"agent_status":"[a-z]*"' | head -1 | cut -d'"' -f4)"
  [[ -z "$st" ]] && st=gone
  sq="$(printf '%s' "$info" | grep -o '"state_change_seq":[0-9]*' | head -1 | cut -d: -f2)"
  pn="$(printf '%s' "$info" | grep -o '"pane_id":"[^"]*"' | head -1 | cut -d'"' -f4)"
  printf '%s\t%s\t%s\n' "$st" "$sq" "$pn"
}

# 보이는 화면의 마지막 줄들(색 없는 글자). 실패하면 herdr 의 종료 코드(0 이 아닌 값)입니다.
sb_herdr_screen() {  # <화면 ID> <줄 수>
  herdr pane read "$1" --source visible --lines "$2" </dev/null 2>/dev/null
}

# 보이는 화면의 마지막 줄들(색이 든 글자 — ESC 순서 포함). 입력 상자의 흐린 추천 입력어와 쓰던 글을 가를 때 씁니다
#   (_session_launch_input_state). 실패·시간 초과(RD_LAUNCH_TIMEOUT, 기본 5초)는 0 이 아닌 종료 코드입니다.
sb_herdr_paint() {  # <화면 ID> <줄 수>
  local f rc=0
  f="$(mktemp)" || return 1
  _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$f" herdr pane read "$1" --source visible --lines "$2" --format ansi || rc=$?
  [[ "$rc" -eq 0 ]] && cat "$f"
  rm -f "$f"
  return "$rc"
}

# 입력창에 글을 넣고 보냅니다. rc 0 보냄 / 1 실패. 대상의 상태는 미리 보지 않습니다(부르는 쪽이 봅니다).
sb_herdr_send() {  # <대상> <글>
  herdr agent prompt "$1" "$2" </dev/null >/dev/null 2>&1 || return 1
}

# 작업 중이 끝날 때까지(idle·done·blocked) 기다립니다. 끝나면 rc 0, 상한 도달·실패는 herdr agent wait 의 종료 코드입니다.
sb_herdr_wait() {  # <대상> <초>
  herdr agent wait "$1" --until idle --until done --until blocked --timeout "$(( $2 * 1000 ))" </dev/null >/dev/null 2>&1
}

# 발행을 마친 작업이 탭 정리 대상인지 색인만 보고 답합니다(rc 0 대상 / 1 아님). 세션을 조회하지 않습니다 —
#   발행 큐가 큐 락을 쥐기 직전에 부릅니다. herdr 는 색인에 탭(launch-tab)이 기록된 작업이 대상입니다.
sb_herdr_tidy_target() {  # <slug>
  [[ -n "$(tasks_index_get "$1" launch-tab 2>/dev/null)" ]]
}

# 탭 정리 판정 한 줄: none(대상 아님) | busy(아직 입력 대기가 아님 — 다음 주기에 다시) | ready(정리를 불러도 됨).
#   busy: 작업 탭에 입력 대기(idle·done)가 아닌 에이전트(작업 중 working, 승인·질문 창 blocked, 판정할 수 없는 unknown·빈 상태)가
#   하나라도 있거나 에이전트 목록을 읽지 못함. idle·done 이어도 화면에 선택·승인 창이 떠 있으면 busy 입니다 — herdr 가 그 창을
#   놓쳐 입력 대기로 보고하는 때가 있고, 창에 답하면 다시 작업하므로 다음 주기에 다시 봅니다(publish-tidy-retry-on-question-dialog).
#   ready: 모두 입력 대기이거나 그 탭에 에이전트가 없음 — 닫을지는 tab_close 가 정합니다.
#   herdr 명령이 없으면 기다려도 달라지지 않으므로 ready 입니다.
sb_herdr_tidy_state() {  # <slug>
  local tab f line busy=""
  tab="$(tasks_index_get "$1" launch-tab 2>/dev/null)"
  [[ -n "$tab" ]] || { printf 'none\n'; return 0; }
  command -v herdr >/dev/null 2>&1 || { printf 'ready\n'; return 0; }
  f="$(mktemp)" || { printf 'busy\n'; return 0; }
  if ! _session_launch_tab_states_query "$tab" "$f"; then rm -f "$f"; printf 'busy\n'; return 0; fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "${line%%$'\t'*}" in
      idle|done) [[ "$(_session_tab_pane_input_state "${line#*$'\t'}")" == dialog ]] && busy=1 ;;
      *) busy=1 ;;
    esac
    [[ -n "$busy" ]] && break
  done < <(tail -n +2 "$f")
  rm -f "$f"
  if [[ -n "$busy" ]]; then printf 'busy\n'; else printf 'ready\n'; fi
}
