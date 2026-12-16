#!/usr/bin/env bash
# 세션 백엔드 — Orca (`orca`). 동작 표와 백엔드를 더하는 법: docs/guides/session-backends.md
#   lifecycle/session_launch.sh 가 끝에서 source 합니다. 그 파일의 공통 도우미(_session_launch_run_with_timeout·_session_launch_hc_read·
#   session_handoff_text 등)를 부르므로 단독으로 source 하지 않습니다.
#   옮긴 기존 동작만 있습니다. 상태·화면·보내기·기다리기·탭 닫기 판정 같은 새 동작은 정의하지 않습니다(FR fr-do-orca-stream-watch 의 몫).

# 이 셸에서 orca 로 세션을 띄울 수 있는지 (rc 0/1) — Orca 터미널·채팅 안이고 orca 명령이 있을 때입니다.
sb_orca_usable() {
  [[ -n "${ORCA_AGENT_SESSION_ID:-}${ORCA_TERMINAL_HANDLE:-}" ]] && command -v orca >/dev/null 2>&1
}

# ---- Orca 갈래 (change spec D3·D4·D5) -----------------------------------------------
# 내부 헬퍼: 색인에서 launch-tab·launch-pane 을 읽습니다 (stdout: 두 줄). 색인 함수가 없는 호출 환경이면 빈 줄입니다.
_session_launch_orca_index_ids() {  # <slug>
  local t="" p=""
  if declare -F tasks_index_get >/dev/null 2>&1; then
    t="$(tasks_index_get "$1" launch-tab 2>/dev/null)" || t=""
    p="$(tasks_index_get "$1" launch-pane 2>/dev/null)" || p=""
  fi
  printf '%s\n%s\n' "$t" "$p"
}

# 내부 헬퍼: 처리 시작 여부를 읽습니다 (stdout 한 줄: `<found>\t<state>\t<has-assistant>`, state 가 비면 `-`).
#   chat: `agent read` 응답 — entries 의 role=assistant 유무와 state.
#   terminal: `agent list` 응답 — paneKey 가 <pane> 인 항목의 state 와 lastAssistantMessage 유무.
_session_launch_orca_turn() {  # <chat|terminal> <json-file> [<pane>]
  command -v python3 >/dev/null 2>&1 || { printf '0\t-\t0\n'; return 0; }
  python3 -I - "$@" <<'PYEOF5'
import json, sys
mode, path = sys.argv[1], sys.argv[2]
pane = sys.argv[3] if len(sys.argv) > 3 else ""
found, state, has = 0, "-", 0
try:
    with open(path, encoding="utf-8") as f:
        d = json.load(f)
    if d.get("ok") is True:
        r = d["result"]
        if mode == "chat":
            found = 1
            s = r.get("state")
            state = s if isinstance(s, str) and s else "-"
            es = r.get("entries")
            if isinstance(es, list):
                has = 1 if any(isinstance(e, dict) and e.get("role") == "assistant" for e in es) else 0
        else:
            for a in r.get("agents") or []:
                if isinstance(a, dict) and pane and a.get("paneKey") == pane:
                    found = 1
                    s = a.get("state")
                    state = s if isinstance(s, str) and s else "-"
                    m = a.get("lastAssistantMessage")
                    has = 1 if isinstance(m, str) and m else 0
                    break
except Exception:
    found, state, has = 0, "-", 0
print("%d\t%s\t%d" % (found, state.replace("\t", " ").replace("\n", " "), has))
PYEOF5
}

# 인계 처리 판정 (spec D4) — 인계문은 기동 호출에 이미 실렸으므로 **보내지 않고** 처리 여부만 조회합니다.
#   <tab> <pane> 을 주면 색인을 읽지 않습니다(기동 직후에는 색인에 아직 없음). 없으면 색인의 launch-tab·launch-pane 을 씁니다.
#   return 0 처리 시작 / 2 시간 안에 확인하지 못함(안내는 stderr)
_session_handoff_deliver_orca() {  # <slug> <worktree-path> [<launch-tab> [<launch-pane> [<agent>]]]
  local slug="$1" tab="${3-}" pane="${4-}" agent="${5:-claude}" outfile rc psecs deadline left per mode id found state has
  if [[ -z "$tab" ]]; then
    { IFS= read -r tab; IFS= read -r pane; } < <(_session_launch_orca_index_ids "$slug")
  fi
  psecs="$(_session_launch_timeout_secs RD_LAUNCH_PROMPT_TIMEOUT 15)"
  printf '시작 프롬프트 처리 확인: %s — 첫 턴 시작을 최대 %s초 기다립니다.\n' "$slug" "$psecs" >&2
  case "$tab" in
    structured-agent-session-?*) mode=chat; id="${tab#structured-agent-session-}" ;;
    term_?*)                     mode=terminal; id="" ;;
    *)                           mode="" ;;
  esac
  deadline=$(( SECONDS + psecs ))
  while [[ -n "$mode" ]]; do
    left=$(( deadline - SECONDS ))
    (( left > 0 )) || break
    per="${RD_LAUNCH_TIMEOUT:-5}"
    [[ "$per" =~ ^[0-9]+$ ]] || per=5
    (( per > left )) && per="$left"
    outfile="$(mktemp)" || break
    if [[ "$mode" == chat ]]; then
      _session_launch_run_with_timeout "$per" "$outfile" orca agent read "$id" --json
    else
      _session_launch_run_with_timeout "$per" "$outfile" orca agent list --json
    fi
    rc=$?
    if [[ "$rc" -eq 0 ]]; then
      IFS=$'\t' read -r found state has < <(_session_launch_orca_turn "$mode" "$outfile" "$pane")
      if [[ "$found" == 1 ]] && { [[ "$state" == working || "$state" == done ]] || [[ "$has" == 1 ]]; }; then
        rm -f "$outfile"; return 0
      fi
    fi
    rm -f "$outfile"
    (( deadline - SECONDS > 1 )) || break
    sleep 1
  done
  printf '첫 메시지가 아직 처리되지 않았습니다. Orca 사이드바의 %s 아래 에이전트에서 확인 창을 승인하면 %s 가 인계문을 스스로 처리합니다. 문구를 붙여 넣지 마십시오. 승인 뒤 bash rd-workflow/scripts/rd task resolve-launch %s 를 실행하십시오.\n' "$(_session_branch_label "$slug")" "$agent" "$slug" >&2
  return 2
}

# handoff_deliver 동작 — 공통 인자(<slug> <worktree-path> <request-path> <mode> <agent>)를 받아 위 함수로 넘깁니다.
#   launch-tab·launch-pane 은 비워 넘겨 색인에서 읽게 합니다(resolve-launch 경로).
sb_orca_handoff_deliver() {  # <slug> <worktree-path> <request-path> <mode> <agent>
  _session_handoff_deliver_orca "$1" "$2" "" "" "${5-}"
}

# 내부 헬퍼: `agent launch` 응답을 읽어 변수에 담습니다. 못 읽은 값은 빈 값입니다.
#   사용: `_session_launch_orca_parse <json-file> -- ok handle pane prompt opid code msg`
_session_launch_orca_parse() {  # <json-file> -- <var>...
  local _f="$1"; shift 2
  # operationId 는 성공 응답은 result 아래에 있다(M5). 실패 응답의 위치는 실측하지 못해 최상위·error 아래도 읽는다.
  local _op1 _op2 _op3 _ok _h _p _po _c _m
  _session_launch_hc_read "$_f" ok result.outcome.handle result.outcome.paneKey result.prompt.outcome \
    result.operationId operationId error.operationId error.code error.message -- _ok _h _p _po _op1 _op2 _op3 _c _m
  printf -v "$1" '%s' "$_ok"; printf -v "$2" '%s' "$_h"; printf -v "$3" '%s' "$_p"; printf -v "$4" '%s' "$_po"
  printf -v "$5" '%s' "${_op1:-${_op2:-$_op3}}"; printf -v "$6" '%s' "$_c"; printf -v "$7" '%s' "$_m"
}

# Orca 갈래의 기동 (spec D3). 기동과 인계가 `agent launch --prompt` 한 번이므로 인계문을 따로 보내지 않습니다.
sb_orca_launch() {  # <worktree-path> <slug> <request-path> <model> [<effort> [<agent>]] → stdout: launch 상태
  local wt="$1" slug="$2" req="$3" model="${4-}" effort="${5-}" agent="${6:-claude}"
  local outfile rc hfile handoff ssecs
  local ok handle pane prompt opid code msg
  if [[ -n "$effort" && -z "$model" ]]; then
    printf '모델이 정해지지 않아 effort(%s)를 넘기지 않습니다 — Orca 의 --effort 는 --model 과 함께만 받습니다.\n' "$effort" >&2
    effort=""
  fi
  hfile="$(session_handoff_file_path "$wt")" || hfile=""
  [[ -n "$hfile" && -f "$hfile" ]] || hfile=""
  handoff="$(session_handoff_text "$slug" "$req" "$wt" "$hfile" "$(session_handoff_autopilot "$wt")")"
  local -a largs=(agent launch --agent "$agent" --worktree "path:$wt" --prompt "$handoff")
  _session_launch_build_args "$model" "$effort"
  largs+=(${_SL_ARGS[@]+"${_SL_ARGS[@]}"})
  largs+=(--json)
  ssecs="$(_session_launch_timeout_secs RD_LAUNCH_START_TIMEOUT 60)"
  printf 'Orca 세션 기동: %s — 기동 응답을 최대 %s초 기다립니다.\n' "$slug" "$((ssecs + 5))" >&2
  outfile="$(mktemp)" || {
    printf '자동 기동에 실패했습니다(%s). 아래 명령으로 시작하십시오.\n' "임시 파일 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2
    printf '%s\n' "$(session_launch_command "$wt" "$slug" "$model" "$effort" "$agent")" >&2
    printf 'failed\n'; return 0
  }
  _session_launch_run_with_timeout "$((ssecs + 5))" "$outfile" orca "${largs[@]}"
  rc=$?
  _session_launch_orca_parse "$outfile" -- ok handle pane prompt opid code msg
  local replayed=0
  if [[ "$rc" -ne 124 && ( "$rc" -ne 0 || "$ok" != true ) && -n "$opid" ]]; then
    # 응답이 실패인데 operationId 가 있으면 세션이 만들어졌을 수 있다 — 같은 명령을 한 번만 재생한다.
    printf 'Orca 기동 응답이 실패(rc=%s)였지만 operationId 가 있어 같은 기동을 한 번 재생합니다.\n' "$rc" >&2
    replayed=1
    _session_launch_run_with_timeout "$((ssecs + 5))" "$outfile" orca "${largs[@]}" --retry-launch "$opid"
    rc=$?
    _session_launch_orca_parse "$outfile" -- ok handle pane prompt opid code msg
  fi
  rm -f "$outfile"
  local unknown_note=0
  if [[ "$rc" -eq 124 ]]; then
    printf '기동 응답이 시간 안에 오지 않았습니다 — 세션이 떴을 수 있습니다. Orca 사이드바를 먼저 확인하십시오.\n' >&2
    unknown_note=1
  elif [[ "$rc" -eq 0 && "$ok" == true && -n "$handle" ]]; then
    :
  elif [[ "$replayed" -eq 1 ]]; then
    printf '재생한 기동도 성공하지 못했습니다(rc=%s) — 세션이 떴을 수 있습니다. Orca 사이드바를 먼저 확인하십시오.\n' "$rc" >&2
    unknown_note=1
  elif [[ "$ok" == false ]]; then
    printf '자동 기동에 실패했습니다(orca agent launch: %s %s). 아래 명령으로 시작하십시오.\n' "${code:-오류}" "$msg" >&2
    printf '%s\n' "$(session_launch_command "$wt" "$slug" "$model" "$effort" "$agent")" >&2
    printf 'failed\n'; return 0
  else
    printf '기동 응답을 해석하지 못했습니다(rc=%s) — 세션이 떴을 수 있습니다. Orca 사이드바를 먼저 확인하십시오.\n' "$rc" >&2
    unknown_note=1
  fi
  if [[ "$unknown_note" -eq 1 ]]; then
    printf '확인·인계: bash rd-workflow/scripts/rd task resolve-launch %s\n' "$slug" >&2
    printf 'unknown\n'; return 0
  fi
  # 세션이 떴다 — 호출부(promote)가 색인에 남기도록 메타 파일에 화면 식별자를 쓴다.
  if [[ -n "${RD_LAUNCH_META_FILE:-}" ]]; then
    { printf 'launch-tab=%s\n' "$handle"; [[ -n "$pane" ]] && printf 'launch-pane=%s\n' "$pane"; } > "$RD_LAUNCH_META_FILE" 2>/dev/null || true
  fi
  if [[ "$prompt" != journaled && "$prompt" != handed-to-terminal ]]; then
    printf '세션은 떴지만 인계 도착을 확인하지 못했습니다 — Orca 사이드바의 %s 아래 에이전트에 인계 문구가 있는지 먼저 확인하고, 없을 때만 아래 문구를 붙여 넣으십시오.\n' "$(_session_branch_label "$slug")" >&2
    printf '%s\n' "$handoff" >&2
    printf '확인·인계: bash rd-workflow/scripts/rd task resolve-launch %s\n' "$slug" >&2
    printf 'unknown\n'; return 0
  fi
  if _session_handoff_deliver_orca "$slug" "$wt" "$handle" "$pane" "$agent"; then
    printf 'ok\n'; return 0
  fi
  printf 'unknown\n'; return 0
}

# 내부 헬퍼: `agent show` 의 places 가 <wt> 를 가리키는지 읽습니다 (stdout: match|other|empty, 못 읽으면 빈 출력).
#   worktreeId 는 `<repoId>::<경로>` 이므로 `::` 뒤 경로를 비교합니다.
_session_launch_orca_places_match() {  # <json-file> <wt>
  command -v python3 >/dev/null 2>&1 || return 0
  python3 -I - "$1" "$2" <<'PYEOF6'
import json, os, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        d = json.load(f)
    p = d["result"]["places"]
    if not isinstance(p, list):
        raise ValueError
    wt = sys.argv[2]
    rp = os.path.realpath(wt)
    if not p:
        print("empty")
    else:
        hit = False
        for x in p:
            w = x.get("worktreeId") if isinstance(x, dict) else None
            if isinstance(w, str):
                path = w.split("::", 1)[-1]
                if path == wt or os.path.realpath(path) == rp:
                    hit = True
        print("match" if hit else "other")
except Exception:
    pass
PYEOF6
}

# Orca 갈래의 생존 조회 (spec D5). `launch-tab` 접두로 화면 종류를 가립니다. 조회만 하고 보내지 않습니다.
sb_orca_probe() {  # <slug> <worktree-path>
  local slug="$1" wt="${2:-}" tab pane outfile rc ok conn tpath code m
  { IFS= read -r tab; IFS= read -r pane; } < <(_session_launch_orca_index_ids "$slug")
  # worktree 경로가 비어도(Orca 에서 workspace 를 지워 worktree 가 사라진 경우 — 2026-11-24 실측) 세션이 없다는
  #   응답(places 없음·agent_unknown·connected:false)은 경로와 무관하게 dead 입니다. 세션이 있는데 경로를 모르면 unknown 입니다.
  [[ -n "$tab" ]] || { printf 'unknown\n'; return 0; }
  outfile="$(mktemp)" || { printf 'unknown\n'; return 0; }
  case "$tab" in
    structured-agent-session-?*)
      _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$outfile" orca agent show "${tab#structured-agent-session-}" --json
      rc=$?
      _session_launch_hc_read "$outfile" error.code -- code
      m="$(_session_launch_orca_places_match "$outfile" "$wt")"
      rm -f "$outfile"
      if [[ "$code" == agent_unknown ]]; then printf 'dead\n'; return 0; fi
      if [[ "$rc" -ne 0 ]]; then printf 'unknown\n'; return 0; fi
      case "$m" in
        match)       printf 'alive\n' ;;
        empty)       printf 'dead\n' ;;
        other)       if [[ -n "$wt" ]]; then printf 'dead\n'; else printf 'unknown\n'; fi ;;
        *)           printf 'unknown\n' ;;
      esac ;;
    term_?*)
      _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$outfile" orca terminal show --terminal "$tab" --json
      rc=$?
      _session_launch_hc_read "$outfile" ok result.terminal.connected result.terminal.worktreePath -- ok conn tpath
      rm -f "$outfile"
      if [[ "$rc" -ne 0 || "$ok" != true ]]; then printf 'unknown\n'; return 0; fi
      if [[ "$conn" == false ]]; then printf 'dead\n'; return 0; fi
      if [[ "$conn" == true && -n "$tpath" && -n "$wt" ]]; then
        # 채팅 갈래(places_match)와 같이 물리 경로로도 비교한다 — symlink 로 가리킨 같은 worktree 를 다른 것으로 보지 않는다.
        local tp wp
        tp="$(cd "$tpath" 2>/dev/null && pwd -P)" || tp=""
        wp="$(cd "$wt" 2>/dev/null && pwd -P)" || wp=""
        if [[ "$tpath" == "$wt" || ( -n "$tp" && "$tp" == "$wp" ) ]]; then printf 'alive\n'; else printf 'dead\n'; fi
        return 0
      fi
      printf 'unknown\n' ;;
    *) rm -f "$outfile"; printf 'unknown\n' ;;
  esac
  return 0
}

# Orca 갈래의 이름 조회 관측 (spec D5). 생존 판정은 `sb_orca_probe` 와 같습니다 — dead 는 absent, alive 는 alive, 그 밖은 unknown.
#   stdout 계약은 session_observe_name 과 같습니다. 세 번째 인자(물리 경로)는 probe 가 스스로 구하므로 쓰지 않습니다.
sb_orca_observe_name() {  # <slug> <wt> <wt-physical>
  local slug="$1" wt="$2" p
  if ! session_backend_usable orca; then printf 'unknown\tOrca 사용 불가\n'; return 0; fi
  p="$(sb_orca_probe "$slug" "$wt")"
  case "$p" in
    dead)  printf 'absent\n' ;;
    alive) printf 'alive\tOrca 세션 %s 생존\n' "$slug" ;;
    *)     printf 'unknown\tOrca 세션 조회 판정 불가\n' ;;
  esac
  return 0
}

# 내부 헬퍼: Orca 응답 JSON 의 `places` 배열 길이를 읽습니다 (stdout: 정수, 못 읽으면 빈 출력).
_session_launch_orca_places_count() {  # <json-file>
  command -v python3 >/dev/null 2>&1 || return 0
  python3 -I - "$1" <<'PYEOF4'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        d = json.load(f)
    p = d["result"]["places"]
    if isinstance(p, list):
        print(len(p))
except Exception:
    pass
PYEOF4
}

# 호출 세션(Orca 터미널·채팅) 생존 판정 — session_caller_alive 의 orca 갈래입니다. return 0 생존 / 1 소실 / 2 판정 불가.
sb_orca_caller_alive() {  # <id>
  local id="$1" out rc
  out="$(mktemp)" || return 2
  command -v orca >/dev/null 2>&1 || { rm -f "$out"; return 2; }
  local ok conn code n
  if [[ "$id" == term_* ]]; then
    # 터미널 handle — 닫힌 터미널은 connected:false 로 응답하고(M10), 모르는 handle 은 terminal_handle_stale(M13)이다.
    _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$out" orca terminal show --terminal "$id" --json
    _session_launch_hc_read "$out" ok result.terminal.connected error.code -- ok conn code
    rm -f "$out"
    [[ "$ok" == true ]] || return 2
    case "$conn" in
      true)  return 0 ;;
      false) return 1 ;;
      *)     return 2 ;;
    esac
  fi
  _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$out" orca agent show "$id" --json
  rc=$?
  _session_launch_hc_read "$out" error.code -- code
  n="$(_session_launch_orca_places_count "$out")"
  rm -f "$out"
  [[ "$code" == agent_unknown ]] && return 1
  [[ "$rc" -eq 0 && -n "$n" ]] || return 2
  if [[ "$n" -gt 0 ]]; then return 0; fi
  return 1
}

# 탭 닫기 — Orca 는 닫지 않고 안내만 냅니다. return 1(닫지 않음, 사유 stdout 한 줄).
sb_orca_tab_close() {  # <slug>
  local slug="$1"
  # 채팅은 CLI 로 닫을 수 없고 터미널만 닫으면 화면 종류에 따라 동작이 갈린다(spec D7). " — " 앞까지만 목록에 보인다.
  printf 'Orca 사이드바의 %s 아래 에이전트는 직접 닫아 주십시오(채팅은 CLI 로 닫을 수 없습니다)\n' "$(_session_branch_label "$slug")"; return 1
}

# 내가 rd 가 Orca 로 띄운 자식 세션인지 판정한다(rc 0 자식 / 1 아님). Orca 는 기동 세션에 env 를 못 넘기므로
# 내 정체 값(터미널 handle, 채팅 structured-agent-session-<id>)이 색인 행의 launch-tab 과 같고 그 행의
# launch-backend 가 orca 인지 본다. 색인은 git common dir 공유라 같은 저장소의 모든 worktree 가 본다.
# 작업 색인과 light 줄기 기록을 모두 본다. 호출부(promote.sh·light_stream.sh)는 _tasks_index.sh 를 source 해 둔다.
sb_orca_is_child() {
  local ids="" slug tab be TASKS_INDEX_NAME
  [[ -n "${ORCA_TERMINAL_HANDLE:-}" ]] && ids="${ORCA_TERMINAL_HANDLE}"
  [[ -n "${ORCA_AGENT_SESSION_ID:-}" ]] && ids="${ids} structured-agent-session-${ORCA_AGENT_SESSION_ID}"
  [[ -n "$ids" ]] || return 1
  for TASKS_INDEX_NAME in tasks.local light.local; do
    while IFS= read -r slug; do
      [[ -n "$slug" ]] || continue
      be="$(tasks_index_get "$slug" launch-backend)" || continue
      [[ "$be" == "orca" ]] || continue
      tab="$(tasks_index_get "$slug" launch-tab)" || continue
      [[ -n "$tab" ]] || continue
      case " $ids " in *" $tab "*) return 0 ;; esac
    done < <(tasks_index_all_slugs)
  done
  return 1
}
