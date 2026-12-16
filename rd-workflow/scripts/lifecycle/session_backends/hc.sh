#!/usr/bin/env bash
# 세션 백엔드 — herdr app (`hc`). 동작 표와 백엔드를 더하는 법: docs/guides/session-backends.md
#   lifecycle/session_launch.sh 가 끝에서 source 합니다. 그 파일의 공통 도우미(_session_launch_hc_call·_session_launch_hc_read·
#   _session_launch_agent_name·session_handoff_text 등)를 부르므로 단독으로 source 하지 않습니다.

# 이 셸에서 hc 로 세션을 띄울 수 있는지 (rc 0/1) — herdr app 터미널 안이고 hc 명령이 있을 때입니다.
sb_hc_usable() {
  [[ -n "${HC_TERMINAL_ID:-}" ]] && command -v hc >/dev/null 2>&1
}

# hc 갈래의 인계 판정 — 인계문은 기동 인자로 이미 들어갔으므로(M2) **보내지 않고** 처리 여부만
#   `hc get` 으로 확인합니다. `hc send` 는 쓰지 않습니다(같은 지시가 두 번 들어가는 것을 막기 위함).
#   return 0 처리 시작(`turn` ≥ 1 또는 `status.state` 가 working·blocked)
#          2 처리되지 않았거나 확인하지 못함 — 호출부가 `unknown` 으로 두고 resolve-launch 로 다시 확인합니다.
sb_hc_handoff_deliver() {  # <slug> <worktree-path> <request-path> <mode> <agent> — slug 와 agent 만 씁니다
  local slug="$1" agent="${5:-claude}" outfile rc state turn status name
  name="$(_session_launch_agent_name "$slug")"
  outfile="$(mktemp)" || return 2
  _session_launch_hc_get "$name" "$outfile"
  rc=$?
  _session_launch_hc_read "$outfile" state turn status.state -- state turn status
  rm -f "$outfile"
  if [[ "$rc" -ne 0 || -z "$state" ]]; then
    printf '처리 여부를 확인하지 못했습니다 — 확인: hc get %s / 화면: hc attach %s\n' "$name" "$name" >&2
    return 2
  fi
  if [[ "$status" == blocked ]]; then
    # tab 이름 붙이기가 실패했을 수 있으므로 tab 이름과 함께 언제나 찾을 수 있는 hc attach 를 안내합니다.
    printf '세션이 확인을 기다립니다 — 앱 화면의 %s tab(보이지 않으면 hc attach %s)에서 승인해 주십시오.\n' "$slug" "$name" >&2
    return 0
  fi
  if [[ "$status" == working ]] || { [[ "$turn" =~ ^[0-9]+$ ]] && (( 10#$turn >= 1 )); }; then
    return 0
  fi
  printf '첫 메시지가 아직 처리되지 않았습니다. 앱 화면의 %s tab(보이지 않으면 hc attach %s)에서 신뢰 확인 등을 승인하면 %s 가 인계문을 스스로 처리합니다. 문구를 붙여 넣지 마십시오. 승인 뒤 다시 resolve-launch 를 실행하십시오.\n' "$slug" "$name" "$agent" >&2
  return 2
}

# 내부 헬퍼: `herdr-app ls`(인자 없이 JSON 출력) 에서 터미널 주소가 <address> 인 tab id 를 읽습니다 (stdout, 없으면 빈 값).
_session_launch_hc_tab_of() {  # <json-file> <address>
  command -v python3 >/dev/null 2>&1 || return 0
  python3 -I - "$1" "$2" <<'PYEOF4'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        d = json.load(f)
    for sp in d.get("spaces", []):
        for tab in sp.get("tabs", []):
            for t in tab.get("terminals", []):
                if t.get("terminal") == sys.argv[2]:
                    print(tab["id"])
                    sys.exit(0)
except Exception:
    pass
PYEOF4
}

# 내부 헬퍼: 기동한 터미널의 앱 tab 에 slug 이름을 붙입니다 (spec D3-5). 실패해도 기동 결과는 바꾸지 않습니다.
#   return 0 이름을 붙임 / 1 못 붙임 — 사유는 stdout 한 줄입니다.
_session_launch_hc_expose() {  # <address> <space> <slug>
  local address="$1" space="$2" slug="$3" lsout tab_id="" i rc
  [[ -n "$space" ]] || { printf 'space 를 읽지 못함\n'; return 1; }
  command -v herdr-app >/dev/null 2>&1 || { printf 'herdr-app 없음\n'; return 1; }
  lsout="$(mktemp)" || { printf '임시 파일 생성 실패\n'; return 1; }
  for i in 1 2; do
    _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$lsout" herdr-app ls
    tab_id="$(_session_launch_hc_tab_of "$lsout" "$address")"
    [[ -n "$tab_id" ]] && break
    [[ "$i" -eq 1 ]] && sleep 1
  done
  rm -f "$lsout"
  [[ -n "$tab_id" ]] || { printf 'tab 을 찾지 못함\n'; return 1; }
  lsout="$(mktemp)" || { printf '임시 파일 생성 실패\n'; return 1; }
  _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$lsout" \
    herdr-app do tab.rename --id "$tab_id" --name "$slug"
  rc=$?
  rm -f "$lsout"
  [[ "$rc" -eq 0 ]] || { printf 'tab.rename 실패(rc=%s)\n' "$rc"; return 1; }
  return 0
}

# hc 갈래의 기동 (spec D3) — 결과는 stdout 한 줄(ok|failed|unknown)입니다.
sb_hc_launch() {  # <worktree-path> <slug> <request-path> <model> [<effort> [<agent>]]
  local wt="$1" slug="$2" req="$3" model="${4-}" effort="${5-}" agent="${6:-claude}"
  local agent_name outfile rc space address kind reason hfile handoff
  agent_name="$(_session_launch_agent_name "$slug")"
  outfile="$(mktemp)" || {
    printf '자동 기동에 실패했습니다(%s). 아래 명령으로 시작하십시오.\n' "임시 파일 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2
    printf '%s\n' "$(session_launch_command "$wt" "$slug" "$model" "$effort" "$agent")" >&2
    printf 'failed\n'; return 0
  }
  # 1) tab 을 만들 space — 현재 세션의 라벨(M11). 못 읽으면 라벨 없이 기동합니다.
  _session_launch_hc_get "$HC_TERMINAL_ID" "$outfile"
  _session_launch_hc_read "$outfile" labels.herdr.space -- space
  # 2) 기동 — 인계문은 claude 의 첫 인자로 넣습니다(M2). env 접두로 깊이 제한 변수를 넘깁니다(M10).
  hfile="$(session_handoff_file_path "$wt")" || hfile=""
  [[ -n "$hfile" && -f "$hfile" ]] || hfile=""
  handoff="$(session_handoff_text "$slug" "$req" "$wt" "$hfile" "$(session_handoff_autopilot "$wt")")"
  local -a run_args=(run --bg --json --no-notify --name "$agent_name" --cwd "$wt" --outlive-parent)
  [[ -n "$space" ]] && run_args+=(--label "herdr.space=$space")
  run_args+=(env RD_CHILD_SESSION=1)
  [[ "$agent" == claude ]] || run_args+=("RD_AGENT=$agent")
  sl_agent_argv "$agent" "$model" "$effort" "$wt"
  run_args+=("$_SL_BIN")
  run_args+=(${_SL_ARGS[@]+"${_SL_ARGS[@]}"})
  run_args+=("$handoff")
  _session_launch_hc_call "${RD_LAUNCH_TIMEOUT:-5}" "$outfile" "${run_args[@]}"
  rc=$?
  _session_launch_hc_read "$outfile" address error.kind -- address kind
  rm -f "$outfile"
  if [[ -z "$kind" && ( "$rc" -ne 0 || -z "$address" ) ]]; then
    # 터미널이 만들어졌을 수 있습니다(시간 초과·rc≠0 인데 address 가 있음·해석 불가) — 실패로 단정하지 않습니다.
    printf '세션 기동 응답을 확인하지 못했습니다(hc run, rc=%s) — 세션이 떠 있을 수 있습니다. 확인: hc attach %s\n' "$rc" "$agent_name" >&2
    printf '확인·인계: bash rd-workflow/scripts/rd task resolve-launch %s\n' "$slug" >&2
    printf 'unknown\n'; return 0
  fi
  if [[ "$kind" == name_taken ]]; then
    # 같은 이름의 live 터미널이 이미 있습니다 — 이 작업의 세션일 수 있으므로 실패로 단정하지 않습니다.
    printf "같은 이름의 세션이 이미 떠 있습니다 — hc attach %s 로 확인하십시오. 새 세션을 열기 전에 확인이 필요합니다.\n" "$agent_name" >&2
    printf '확인·인계: bash rd-workflow/scripts/rd task resolve-launch %s\n' "$slug" >&2
    printf 'unknown\n'; return 0
  fi
  if [[ -n "$kind" ]]; then
    # 터미널이 만들어지지 않았음이 확실한 구조화된 오류뿐입니다.
    printf '자동 기동에 실패했습니다(hc run: %s). 아래 명령으로 시작하십시오.\n' "$kind" >&2
    printf '%s\n' "$(session_launch_command "$wt" "$slug" "$model" "$effort" "$agent")" >&2
    printf 'failed\n'; return 0
  fi
  # 3) tab 이름 — 신뢰 다이얼로그처럼 사람이 승인해야 하는 경우에도 slug tab 을 바로 찾게 대기보다 먼저 합니다.
  local tab_ref="$slug tab"
  if reason="$(_session_launch_hc_expose "$address" "$space" "$slug")"; then :; else
    tab_ref="hc attach $agent_name"
    printf "세션은 떴지만 앱 tab 이름을 붙이지 못했습니다(%s) — hc ls 의 '%s' 로 찾거나 hc attach %s 으로 여십시오.\n" "$reason" "$agent_name" "$agent_name" >&2
  fi
  # 4) 처리 확인 대기 — 1초 간격, 상한 RD_LAUNCH_START_TIMEOUT.
  #    안내한 상한을 지키도록 마감 시각을 두고, 조회 한 번의 상한과 sleep 도 남은 시간으로 자릅니다.
  local ssecs state turn status deadline left per
  ssecs="$(_session_launch_timeout_secs RD_LAUNCH_START_TIMEOUT 60)"
  deadline=$(( SECONDS + ssecs ))
  printf '세션 기동 대기: %s — 첫 메시지 처리를 최대 %s초 기다립니다.\n' "$slug" "$ssecs" >&2
  while :; do
    left=$(( deadline - SECONDS ))
    (( left > 0 )) || break
    per="${RD_LAUNCH_TIMEOUT:-5}"
    [[ "$per" =~ ^[0-9]+$ ]] || per=5
    (( per > left )) && per="$left"
    outfile="$(mktemp)" || break
    _session_launch_hc_call "$per" "$outfile" get "$agent_name" --json
    rc=$?
    _session_launch_hc_read "$outfile" state turn status.state -- state turn status
    rm -f "$outfile"
    if [[ "$rc" -eq 0 && "$state" == finished ]]; then
      printf '세션이 바로 종료됐습니다 — 마지막 출력: hc read %s. 아래 명령으로 시작하십시오.\n' "$agent_name" >&2
      printf '%s\n' "$(session_launch_command "$wt" "$slug" "$model" "$effort" "$agent")" >&2
      printf 'failed\n'; return 0
    fi
    if [[ "$rc" -eq 0 && "$state" == live ]]; then
      if [[ "$status" == blocked ]]; then
        printf '세션이 확인을 기다립니다 — 앱 화면의 %s 에서 승인해 주십시오.\n' "$tab_ref" >&2
        printf 'ok\n'; return 0
      fi
      if [[ "$status" == working ]] || { [[ "$turn" =~ ^[0-9]+$ ]] && (( 10#$turn >= 1 )); }; then
        printf 'ok\n'; return 0
      fi
    fi
    (( deadline - SECONDS > 1 )) || break
    sleep 1
  done
  printf '첫 메시지 처리를 %s초 안에 확인하지 못했습니다 — 신뢰 확인 다이얼로그가 떠 있을 수 있습니다.\n' "$ssecs" >&2
  printf '앱 화면의 %s 에서 승인하면 %s 가 인계문을 스스로 처리합니다. 승인 뒤: bash rd-workflow/scripts/rd task resolve-launch %s\n' "$tab_ref" "$agent" "$slug" >&2
  printf 'unknown\n'; return 0
}

# hc 갈래의 생존 조회 (spec D4). 생존·종료는 `state` 로만 가르고 `status.state` 는 쓰지 않습니다.
sb_hc_probe() {  # <slug> <worktree-path>
  local slug="$1" wt="${2:-}" outfile rc state kind cwd
  outfile="$(mktemp)" || { printf 'unknown\n'; return 0; }
  _session_launch_hc_get "$(_session_launch_agent_name "$slug")" "$outfile"
  rc=$?
  _session_launch_hc_read "$outfile" state error.kind cwd -- state kind cwd
  rm -f "$outfile"
  # dead 는 구조화된 not_found 이거나 끝난·다른 작업의 터미널일 때뿐입니다. 시간 초과·해석 실패는 unknown 입니다.
  if [[ "$kind" == not_found ]]; then printf 'dead\n'; return 0; fi
  if [[ "$rc" -ne 0 || -z "$state" ]]; then printf 'unknown\n'; return 0; fi
  if [[ -n "$wt" ]]; then
    [[ -n "$cwd" ]] || { printf 'unknown\n'; return 0; }
    [[ "$cwd" == "$wt" ]] || { printf 'dead\n'; return 0; }
  fi
  case "$state" in
    live)     printf 'alive\n' ;;
    finished) printf 'dead\n' ;;
    *)        printf 'unknown\n' ;;
  esac
  return 0
}

# hc(herdr app) 갈래의 이름 조회 관측 (spec C6-4). stdout 계약은 session_observe_name 과 같습니다.
#   부재는 구조화된 not_found 와 끝난 터미널(state=finished)뿐입니다. live 인데 cwd 가 worktree 밖이거나
#   비어 있으면 성공한 이름 조회이므로 부재로 약화하지 않고 판정 불가로 둡니다(F1).
sb_hc_observe_name() {  # <slug> <wt> <wt-physical>
  local slug="$1" wt="$2" wtp="$3" name tmp rc=0 state kind cwd
  if ! session_backend_usable hc; then printf 'unknown\thc 사용 불가\n'; return 0; fi
  name="$(session_agent_name "$slug")"
  tmp="$(mktemp)" || { printf 'unknown\thc get 실패\n'; return 0; }
  _session_launch_hc_get "$name" "$tmp" || rc=$?
  _session_launch_hc_read "$tmp" error.kind state cwd -- kind state cwd
  rm -f "$tmp"
  if [[ $rc -eq 124 ]]; then printf 'unknown\thc get 시간 초과\n'; return 0; fi
  if [[ $rc -ne 0 ]]; then
    if [[ "$kind" == not_found ]]; then printf 'absent\n'; else printf 'unknown\thc get 실패\n'; fi
    return 0
  fi
  case "$state" in
    finished) printf 'absent\n' ;;
    live)
      if [[ -n "$cwd" ]] && _session_path_in_worktree "$cwd" "$wt" "$wtp"; then
        printf 'alive\thc 세션 %s 생존\n' "$name"
      else
        printf 'unknown\t이름 조회 성공 — worktree 밖 cwd\n'
      fi ;;
    *) printf 'unknown\thc get 응답 형식 이상\n' ;;
  esac
  return 0
}

# 호출 세션(hc 터미널) 생존 판정 — session_caller_alive 의 hc 갈래입니다. return 0 생존 / 1 소실 / 2 판정 불가.
sb_hc_caller_alive() {  # <id>
  local id="$1" out rc state kind
  out="$(mktemp)" || return 2
  command -v hc >/dev/null 2>&1 || { rm -f "$out"; return 2; }
  _session_launch_hc_get "$id" "$out"
  rc=$?
  _session_launch_hc_read "$out" state error.kind -- state kind
  rm -f "$out"
  [[ "$kind" == not_found ]] && return 1
  if [[ "$rc" -ne 0 || -z "$state" ]]; then return 2; fi
  case "$state" in
    live)     return 0 ;;
    finished) return 1 ;;
    *)        return 2 ;;
  esac
}

# ---- 줄기를 읽고 다루는 동작 --------------------------------------------------------
#   /fr do 감시·마감(fr_do/watch.sh·close.sh·stream.sh), 호출 세션 자기 압축(fr_do/self_compact.sh), 감시 데몬 알림, 발행 큐의
#   탭 정리(lifecycle/publish_queue.sh)가 부릅니다. 세션 밖(감시 데몬)에서도 부르므로 HC_TERMINAL_ID 를 요구하지 않고 hc 명령만 씁니다
#   (hc 는 herdr app 터미널 밖에서도 ls·get·read·send·wait·kill 이 동작합니다 — 2026-12-15 실측, hc 0.1.21).
#   <대상> 은 터미널 이름(session_agent_name <slug>)·주소(t7)·터미널 ID 입니다. hc 호출은 모두 시간 상한을 둡니다.

# 이 세션의 <대상>(터미널 ID). herdr app 터미널 밖이면 빈 값입니다.
sb_hc_self_id() {
  printf '%s\n' "${HC_TERMINAL_ID:-}"
}

# 세션 상태 한 줄: <상태>⇥<변화 표지>⇥<화면 ID>. 상태는 idle|working|done|blocked|error|gone 입니다.
#   없는 이름(not_found)과 끝난 터미널(state=finished)은 gone, 살아 있으면 status.state(아직 보고하지 않았으면 working)입니다.
#   변화 표지는 status_ms(마지막 상태 보고 시각), 화면 ID 는 address 입니다(같은 이름으로 다시 띄우면 달라짐).
#   rc 0. 판정할 수 없으면(시간 초과·읽지 못한 응답·모르는 모양의 상태 값) 아무것도 내지 않고 rc 1 — 부르는 쪽은 gone 으로 보지 않습니다.
sb_hc_status() {  # <대상>
  local out rc kind state st ms addr
  out="$(mktemp)" || return 1
  _session_launch_hc_get "$1" "$out"
  rc=$?
  _session_launch_hc_read "$out" error.kind state status.state status_ms address -- kind state st ms addr
  rm -f "$out"
  if [[ "$kind" == not_found ]]; then printf 'gone\t\t\n'; return 0; fi
  [[ "$rc" -eq 0 ]] || return 1
  case "$state" in
    finished) st=gone ;;
    live)
      [[ -n "$st" ]] || st=working
      [[ "$st" =~ ^[a-z_-]+$ ]] || return 1 ;;
    *) return 1 ;;
  esac
  printf '%s\t%s\t%s\n' "$st" "$ms" "$addr"
}

# 보이는 화면의 마지막 줄들(색 없는 글자). 실패하면 rc 1. hc read 는 색·굵기 정보를 주지 않습니다.
sb_hc_screen() {  # <화면 ID> <줄 수>
  local out rc
  out="$(mktemp)" || return 1
  _session_launch_hc_call "${RD_LAUNCH_TIMEOUT:-5}" "$out" read "$1" --lines 0
  rc=$?
  if [[ "$rc" -ne 0 ]]; then rm -f "$out"; return 1; fi
  tail -n "$2" "$out"
  rm -f "$out"
}

# 보이는 화면의 마지막 줄들(색이 든 글자 — ESC 순서 포함). 탭 닫기와 같은 _session_hc_paint(hc attach --observe, 최대 3초)로 얻습니다.
#   화면을 얻지 못하면(빈 출력) rc 1.
sb_hc_paint() {  # <화면 ID> <줄 수>
  local f
  f="$(mktemp)" || return 1
  _session_hc_paint "$1" "$f"
  if [[ ! -s "$f" ]]; then rm -f "$f"; return 1; fi
  tail -n "$2" "$f"
  rm -f "$f"
}

# 입력창에 글을 넣고 보냅니다. rc 0 보냄 / 1 실패 / 9 대상이 승인·질문 창(blocked)이라 hc 가 거절함.
#   --force 와 --if 는 쓰지 않습니다(blocked 창에 글을 넣지 않음, --if 는 done 을 받지 못함). 사람이 치던 초안이 있으면 hc 가
#   마지막 키 입력 뒤 최대 60초 기다리므로 상한은 90초입니다. 기다리는 중에 끊으면 그 글은 나중에도 들어가지 않으므로 상한으로 끊어도
#   두 번 전달되지 않습니다(2026-12-15 실측). 슬래시 명령(/compact)도 명령으로 처리됩니다(같은 날 실측).
#   HC_TERMINAL_ID 를 지우고 보냅니다. herdr app 터미널 안에서 보내면 hc 가 글을 <hc from="…">…</hc> 로 감싸 /compact 같은 명령이
#   먹지 않습니다(2026-12-15 실측).
sb_hc_send() {  # <대상> <글>
  local out rc=0 kind
  out="$(mktemp)" || return 1
  ( unset HC_TERMINAL_ID; _session_launch_hc_call 90 "$out" send --json -- "$1" "$2" ) || rc=$?
  _session_launch_hc_read "$out" error.kind -- kind
  rm -f "$out"
  [[ "$rc" -eq 0 ]] && return 0
  if [[ "$rc" -eq 9 || "$kind" == blocked ]]; then return 9; fi
  return 1
}

# 작업 중이 끝날 때까지 기다립니다. 끝나면 rc 0, 상한 도달·실패는 1.
#   hc wait 는 상한에 닿아도 종료 코드 0 이고 응답의 ended 가 false(reason: timeout)입니다(2026-12-15 실측) — ended 로 가릅니다.
#   HC_TERMINAL_ID 를 지우고 기다립니다. 남아 있으면 이 세션(부모)에 온 글이 기다림을 끝냅니다(hc wait 의 「a message to you also ends it」).
sb_hc_wait() {  # <대상> <초>
  local out rc=0 ended
  out="$(mktemp)" || return 1
  ( unset HC_TERMINAL_ID; _session_launch_hc_call "$(( $2 + 5 ))" "$out" wait "$1" --timeout "$2" --json ) || rc=$?
  _session_launch_hc_read "$out" ended -- ended
  rm -f "$out"
  [[ "$rc" -eq 0 && "$ended" == true ]]
}

# 발행을 마친 작업이 탭 정리 대상인지 색인만 보고 답합니다(rc 0 대상 / 1 아님). 세션을 조회하지 않습니다.
#   hc 로 띄운 작업은 모두 대상입니다. 탭을 기록하지 않고 에이전트 이름으로 세션을 찾습니다.
sb_hc_tidy_target() {  # <slug>
  return 0
}

# 탭 정리 판정 한 줄: none(대상 아님) | busy(아직 입력 대기가 아님 — 다음 주기에 다시) | ready(정리를 불러도 됨).
#   입력 대기(idle·done)이거나 세션이 이미 없으면(gone) ready, 그 밖(working·blocked·error)과 판정 불가는 busy 입니다.
#   hc 명령이 없으면 기다려도 달라지지 않으므로 ready 입니다.
sb_hc_tidy_state() {  # <slug>
  local line
  sb_hc_tidy_target "$1" || { printf 'none\n'; return 0; }
  command -v hc >/dev/null 2>&1 || { printf 'ready\n'; return 0; }
  line="$(sb_hc_status "$(_session_launch_agent_name "$1")")" || { printf 'busy\n'; return 0; }
  case "${line%%$'\t'*}" in
    idle|done|gone) printf 'ready\n' ;;
    *) printf 'busy\n' ;;
  esac
}

# ---- 탭 닫기 ------------------------------------------------------------------------
# session_tab_close_if_ended 의 hc 갈래입니다. 전제와 반환값은 그 함수와 같습니다: 발행을 마친 작업에만 부르고(호출부 tasks_list.sh 지연 정리가
#   확인), 0 닫음 / 1 닫지 않음(사유 stdout 한 줄) / 2 이미 없음.
#   정리 규칙은 터미널 herdr 와 같습니다: 세션의 기동 폴더가 이 작업의 worktree 이고, 세션이 입력 대기(idle·done)이며, 입력창에 보내지 않은 글이
#   없을 때 그 세션의 터미널을 hc kill 로 끝냅니다. 판정은 닫기 직전에 한 번 더 합니다.
#   터미널이 끝나면 앱이 그 터미널의 탭을 없앱니다(2026-11-03 실측). 같은 탭에 사용자가 나눠 둔 다른 pane 은 다른 터미널이라 남습니다.
#   상태 판정(_session_tab_states_verdict)과 입력 상자 판독(_session_launch_input_state)은 터미널 herdr 와 같은 함수(session_launch.sh)를 씁니다.

# 지금 닫아도 되는지 한 번 판정합니다. return 0 닫아도 됨(stdout 터미널 주소) / 1 닫지 않음(사유 stdout) / 2 이미 없음
_session_hc_tab_check() {  # <slug> <worktree>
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
  _session_hc_paint "$addr" "$f"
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
_session_hc_paint() {  # <주소> <파일>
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

sb_hc_tab_close() {  # <slug>
  local slug="$1" wt addr="" got rc i f state
  command -v hc >/dev/null 2>&1 || { printf 'hc 명령 없음 — 탭을 닫지 않음\n'; return 1; }
  wt="$(tasks_index_get "$slug" worktree-path 2>/dev/null || true)"
  [[ -n "$wt" ]] || { printf '작업 폴더 기록 없음 — 탭을 닫지 않음\n'; return 1; }
  # 첫 판정과 닫기 직전 재판정: 그 사이 세션이 일하기 시작했거나 글을 쓰기 시작했을 수 있습니다.
  for i in 1 2; do
    rc=0; got="$(_session_hc_tab_check "$slug" "$wt")" || rc=$?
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