#!/usr/bin/env bash
# 격리 워크스페이스로 에이전트 세션을 인계한다.
#   공통 계약은 "worktree 생성 + 기동 명령 제시" 이고, herdr 에서만 실제 기동까지 한다.
#   자식 세션이 또 세션을 띄우지 않도록 RD_CHILD_SESSION 으로 깊이를 1 로 제한한다.

# 모델·effort 선택은 model_select.sh 의 ms_resolve_session 이 칸을 읽는다(spec 2026-12-03-2042 model-select-to-config D7).
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/model_select.sh"

# 기동 인자 배열 _SL_ARGS 를 채운다: 모델이 있으면 --model, effort 가 있으면 --effort (순서 고정).
# 호출자는 늘 ${_SL_ARGS[@]+"${_SL_ARGS[@]}"} 로 펼친다 — bash 3.2 set -u 에서 빈 배열 방어(review F8).
_session_launch_build_args() {  # <model> <effort>
  _SL_ARGS=()
  if [[ -n "${1-}" ]]; then _SL_ARGS+=(--model "$1"); fi
  if [[ -n "${2-}" ]]; then _SL_ARGS+=(--effort "$2"); fi
  return 0
}

# 실행 AI 별 기동 파일과 인자를 정합니다(spec D1): _SL_BIN(claude|codex|agy)과 _SL_ARGS 를 채웁니다.
#   claude·agy 는 --model/--effort, codex 는 -m <모델> 과 -c model_reasoning_effort=<값> 입니다(칸이 비면 넘기지 않음).
#   agy 는 쓰기 허용 경로(--add-dir)를 더하지 않습니다 — worktree 에서 커밋을 막는지 실측하지 않았습니다(compete spec 2026-12-15-2005 D7).
#   codex 는 늘 -c check_for_update_on_startup=false 를 붙입니다. npm·bun·brew 로 설치한 Codex 는 업데이트 확인이 켜져 있으면
#   기동 때 업데이트 창을 띄워 입력을 막습니다(codex-cli 0.177.4 tui/src/update_prompt.rs). 사용자의 config.toml 은 바꾸지 않습니다.
#   <worktree> 를 주면 codex 에 _session_launch_codex_add_dirs 의 쓰기 허용 경로를 더합니다.
#   호출자는 `_session_launch_build_args` 와 같이 ${_SL_ARGS[@]+"${_SL_ARGS[@]}"} 로 펼칩니다.
sl_agent_argv() {  # <agent> <model> <effort> [<worktree>]
  if [[ "${1:-claude}" == codex ]]; then
    _SL_BIN=codex; _SL_ARGS=()
    if [[ -n "${2-}" ]]; then _SL_ARGS+=(-m "$2"); fi
    if [[ -n "${3-}" ]]; then _SL_ARGS+=(-c "model_reasoning_effort=$3"); fi
    _SL_ARGS+=(-c check_for_update_on_startup=false)
    if [[ -n "${4-}" ]]; then _session_launch_codex_add_dirs "$4"; fi
  elif [[ "${1:-claude}" == agy ]]; then
    _SL_BIN=agy; _session_launch_build_args "${2-}" "${3-}"
  else
    _SL_BIN=claude; _session_launch_build_args "${2-}" "${3-}"
  fi
  return 0
}

# codex 줄기에 쓰기 허용 경로를 더합니다(2026-12-14 실측, codex-cli 0.177.4 의 workspace-write 샌드박스).
#   Codex 는 작업 폴더의 .git 과 linked worktree 의 git 폴더(<기본 체크아웃>/.git/worktrees/<이름>)를 읽기 전용으로 둡니다.
#   그래서 커밋이 index.lock 에서 막히고, 기본 체크아웃(마감 보고·archive 의 병합)에도 쓰지 못합니다. 공통 git 폴더만 넘기면
#   worktree 의 git 폴더는 다시 막히므로 셋을 함께 넘깁니다. 그 줄기에서는 Codex 의 .git 보호가 꺼집니다(사용자 결정).
#   RD_CODEX_ADD_DIRS=0 이면 넘기지 않습니다. git 저장소가 아니면 아무것도 더하지 않습니다.
#   기본 체크아웃은 공통 git 폴더의 부모가 같은 저장소의 작업 폴더일 때(<체크아웃>/.git 배치)만 넘깁니다. --separate-git-dir·submodule 처럼
#   git 폴더가 체크아웃 밖에 있으면 git 도 기본 체크아웃을 모르므로 넘기지 않습니다 — 그 부모는 저장소와 무관한 폴더일 수 있습니다.
_session_launch_codex_add_dirs() {  # <worktree> — _SL_ARGS 에 --add-dir 를 더합니다
  [[ "${RD_CODEX_ADD_DIRS:-1}" != 0 ]] || return 0
  local gdir cdir top main mainp mtop mcdir
  gdir="$(git -C "$1" rev-parse --path-format=absolute --git-dir 2>/dev/null)" || return 0
  cdir="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
  top="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" || return 0
  main="$(dirname "$cdir")"
  mainp="$(cd "$main" 2>/dev/null && pwd -P)" || mainp=""
  mcdir="$(git -C "$main" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || mcdir=""
  mtop="$(git -C "$main" rev-parse --show-toplevel 2>/dev/null)" || mtop=""
  if [[ -n "$mainp" && -n "$mtop" && "$mcdir" == "$cdir" ]] \
     && [[ "$(cd "$mtop" 2>/dev/null && pwd -P)" == "$mainp" && "$mainp" != "$(cd "$top" 2>/dev/null && pwd -P)" ]]; then
    _SL_ARGS+=(--add-dir "$main")
  fi
  _SL_ARGS+=(--add-dir "$cdir")
  [[ "$gdir" == "$cdir" ]] || _SL_ARGS+=(--add-dir "$gdir")
  return 0
}

# <Codex 홈>/config.toml 에서 경로 표(<표 이름>."<경로>…")가 <열쇠> = <값으로 시작하는 문자열> 을 갖는지 봅니다. 읽기만 합니다.
#   <모드> trust: [projects."<경로>"] 의 trust_level = "trusted" 또는 [projects] 아래 "<경로>" = { trust_level = "trusted" }.
#   <모드> hooks: [hooks.state."<경로>/.codex/hooks.json:…"] 의 trusted_hash.
_session_launch_codex_toml_has() {  # <config.toml> <trust|hooks> <경로>...
  local toml="$1" mode="$2"; shift 2
  [[ -f "$toml" ]] || return 1
  _SL_TOML_PATHS="$(printf '%s\n' "$@")" awk -v mode="$mode" '
    BEGIN { n = split(ENVIRON["_SL_TOML_PATHS"], P, "\n") }
    function want(key,   i, q) {
      for (i = 1; i <= n; i++) {
        if (P[i] == "") continue
        q = "\"" P[i]
        if (mode == "trust" && key == q "\"") return 1
        if (mode == "hooks" && index(key, q "/.codex/hooks.json:") == 1) return 1
      }
      return 0
    }
    /^[[:space:]]*\[/ {
      h = $0; sub(/^[[:space:]]*\[[[:space:]]*/, "", h); sub(/[[:space:]]*\][[:space:]]*(#.*)?$/, "", h)
      cur = 0; bare = (h == "projects")
      if (mode == "trust" && substr(h, 1, 9) == "projects.") cur = want(substr(h, 10))
      if (mode == "hooks" && substr(h, 1, 12) == "hooks.state.") cur = want(substr(h, 13))
      next
    }
    cur && mode == "trust" && /^[[:space:]]*trust_level[[:space:]]*=[[:space:]]*["\047]trusted["\047]/ { found = 1 }
    cur && mode == "hooks" && /^[[:space:]]*trusted_hash[[:space:]]*=/ { found = 1 }
    bare && mode == "trust" && /trust_level[[:space:]]*=[[:space:]]*["\047]trusted["\047]/ {
      k = $0; sub(/^[[:space:]]*/, "", k); sub(/[[:space:]]*=.*$/, "", k)
      if (want(k)) found = 1
    }
    END { exit !found }' "$toml"
}

# codex 줄기가 기동 직후 띄울 확인 창을 알립니다(2026-12-14 실측, codex-cli 0.177.4). config.toml 은 읽기만 하고 신뢰를 대신 등록하지 않습니다.
#   - 폴더 신뢰 창: linked worktree 는 기본 체크아웃의 신뢰 항목을 그대로 씁니다. 항목이 없을 때만 뜨고, worktree 에서 승인해도
#     저장소 루트(기본 체크아웃)에 저장되므로 저장소마다 한 번입니다.
#   - hook 검토 창(Hooks need review): 프로젝트 .codex/hooks.json 의 hook 신뢰는 기본 체크아웃 경로 키로 저장되고 worktree 도
#     그 기록을 씁니다. 기록이 없을 때 뜹니다. hooks.json 내용이 바뀌어도 다시 뜨지만 여기서는 기록 유무만 봅니다.
#   둘 다 신뢰돼 있으면 아무것도 내지 않습니다.
_session_launch_codex_trust_notice() {  # <worktree>
  local wt="$1" toml cdir main mainp wtp
  toml="$(ms_codex_home)/config.toml"
  if cdir="$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"; then main="$(dirname "$cdir")"; else main="$wt"; fi
  mainp="$(cd "$main" 2>/dev/null && pwd -P)" || mainp="$main"
  wtp="$(cd "$wt" 2>/dev/null && pwd -P)" || wtp="$wt"
  if ! _session_launch_codex_toml_has "$toml" trust "$main" "$mainp" "$wt" "$wtp"; then
    printf 'codex 세션은 이 저장소를 처음 열어 폴더 신뢰 창(Trust this folder?)을 띄웁니다 — 앱 화면에서 「Trust and continue」 를 승인하십시오. 승인은 저장소 루트(%s)에 저장돼 다음 줄기부터는 뜨지 않습니다. rd 는 Codex 신뢰 설정을 고치지 않습니다.\n' "$main" >&2
  fi
  if [[ -f "$wt/.codex/hooks.json" ]] && ! _session_launch_codex_toml_has "$toml" hooks "$main" "$mainp"; then
    printf 'codex 세션은 프로젝트 hook 검토 창(Hooks need review)을 띄웁니다 — 「Trust all and continue」 로 승인해야 rd hook 이 켜집니다. 승인은 기본 체크아웃 경로로 저장돼 다음 줄기부터는 뜨지 않고, .codex/hooks.json 이 바뀌면 다시 뜹니다.\n' >&2
  fi
  return 0
}

# 재전달 안내 명령 — herdr 경로의 「승인 뒤 인계 전달·확인·인계·다시 확인」 문구가 보이는 명령입니다(compete spec D8).
#   RD_LAUNCH_RESUME_CMD 가 있으면 그 문자열, 없으면 rd task resolve-launch 입니다. 경쟁 줄기(scripts/compete/compete.sh)는
#   작업 색인에 행이 없어 resolve-launch 가 찾지 못하므로 자기 재전달 명령을 넘깁니다.
_session_launch_resume_cmd() {  # <slug>
  if [[ -n "${RD_LAUNCH_RESUME_CMD:-}" ]]; then printf '%s' "$RD_LAUNCH_RESUME_CMD"
  else printf 'bash rd-workflow/scripts/rd task resolve-launch %s' "$1"; fi
}

# agy 신뢰 기록에 이 worktree 가 있는지 (rc 0 있음 / 1 없음·판정 불가). 읽기만 합니다(compete spec D7).
#   <agy 홈>/settings.json 의 trustedWorkspaces 에 worktree 의 논리·물리 경로가 정확히 있을 때만 0 입니다.
#   상위 폴더 기록은 신뢰로 보지 않습니다 — 하위에 적용되는지 실측하지 않았고, 틀리면 신뢰 창에 인계 문구가 입력됩니다.
#   agy 홈은 RD_AGY_HOME, 없으면 ~/.gemini/antigravity-cli 입니다. 파일 없음·읽기 실패·python3 부재는 1 입니다.
_session_launch_agy_trusted() {  # <worktree>
  local f="${RD_AGY_HOME:-$HOME/.gemini/antigravity-cli}/settings.json" wp=""
  [[ -f "$f" ]] || return 1
  command -v python3 >/dev/null 2>&1 || return 1
  wp="$(cd "$1" 2>/dev/null && pwd -P)" || wp=""
  python3 -I - "$f" "$1" "$wp" <<'PYEOF_AGY'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as fh:
        d = json.load(fh)
    lst = d.get("trustedWorkspaces") if isinstance(d, dict) else None
    if not isinstance(lst, list):
        sys.exit(1)
    want = {p.rstrip("/") for p in sys.argv[2:] if p}
    sys.exit(0 if any(isinstance(x, str) and x.rstrip("/") in want for x in lst) else 1)
except Exception:
    sys.exit(1)
PYEOF_AGY
}

session_launch_command() {  # <worktree-path> <slug> [<model> [<effort> [<agent>]]]
  local model="${3-}" effort="${4-}" agent="${5:-claude}" _a
  if [[ $# -lt 3 ]]; then
    session_launch_selection
    model="$SL_MODEL"; effort="$SL_EFFORT"
  fi
  sl_agent_argv "$agent" "$model" "$effort" "$1"
  if [[ "$agent" != claude ]]; then printf 'cd %q && RD_AGENT=%s %s' "$1" "$agent" "$_SL_BIN"; else printf 'cd %q && %s' "$1" "$_SL_BIN"; fi
  for _a in ${_SL_ARGS[@]+"${_SL_ARGS[@]}"}; do printf ' %q' "$_a"; done
  printf '\n'
}

session_launch_status_hint() {  # <launch> [<slug>]
  case "$1" in
    ok)      printf '이 세션은 여기서 멈춥니다 — 이후 단계는 기동된 작업 세션(%s)이 진행합니다.\n' "${2:-<slug>}" ;;
    failed)  printf '자식 세션이 없습니다 — 이 세션이 이어서 진행하거나 위 명령으로 세션을 여십시오. 손으로 띄웠다면 띄운 뒤 bash rd-workflow/scripts/rd task resolve-launch %s 로 기록하십시오.\n' "${2:-<slug>}" ;;
    unknown) printf '호출 세션도 이어받지 않습니다 — 확인: bash rd-workflow/scripts/rd task resolve-launch %s\n' "${2:-<slug>}" ;;
    *)       printf '자식 세션이 없습니다 — 이 세션이 이어서 진행하거나 위 명령으로 세션을 여십시오.\n' ;;
  esac
}

# 색인의 `launch` 값을 사람이 읽는 한 줄로 바꿉니다 — **표시 계약의 단일 출처**입니다
# (final diff review F8). `rd task list` 와 세션 시작 요약이 각자 같은 case 문을 들고
# 있었고, 그 복제 때문에 `unknown` 을 한쪽은 「확인 필요」, 다른 쪽은 「자동 기동 미수행」
# 으로 표시했습니다. 두 화면이 같은 색인 값을 두고 서로 다른 말을 하면 사용자는 살아
# 있을 수 있는 세션을 없다고 믿습니다. 문구를 고칠 일이 생기면 여기만 고칩니다.
#   unknown·빈 값은 **모두 「확인 필요」** 입니다 — "확인되지 않았다" 는 "없다" 가
#   아닙니다(spec D7).
task_launch_label() {  # <launch-raw>
  case "${1-}" in
    ok)        printf '기동 성공\n' ;;
    failed)    printf '기동 실패\n' ;;
    none)      printf '자동 기동 미수행\n' ;;
    launching) printf '확인 필요\n' ;;
    *)         printf '확인 필요\n' ;;
  esac
}


# 세션을 기동·조회할 백엔드를 정합니다 (stdout: herdr | hc | orca | none).
#   터미널 herdr 가 먼저입니다 — `HERDR_ENV` 와 `HC_TERMINAL_ID` 가 함께 있으면 herdr app 터미널
#   안에서 터미널 herdr 를 띄운 경우이고, 사용자가 보는 화면은 안쪽 herdr 이기 때문입니다.
#   환경 변수만으로 정하지 않고 명령 존재도 함께 봅니다(없는 명령을 권하지 않기 위함, F1).
#   herdr 와 Orca 변수가 함께 있으면 변수만으로 가리지 않고 조상 프로세스를 봅니다. Orca 데몬을
#   herdr pane 에서 띄우면 `HERDR_*` 가 모든 Orca 터미널에 새어(2026-11-24 실측: terminal-host 의
#   env 에 HERDR_ENV=1·HERDR_PANE_ID 가 있음) herdr 밖인데도 herdr 로 판정됩니다. 그러면 세션이
#   사용자가 보지 않는 herdr 에 뜹니다. 조상으로 가릴 수 없으면 아래 변수 순서를 따릅니다.
session_launch_backend() {
  if session_backend_usable herdr && session_backend_usable orca \
     && [[ "$(_session_launch_host_by_ancestry)" == orca ]]; then
    printf 'orca\n'; return 0
  fi
  if session_backend_usable herdr; then printf 'herdr\n'
  elif session_backend_usable hc; then printf 'hc\n'
  elif session_backend_usable orca; then printf 'orca\n'
  else printf 'none\n'
  fi
}

# 이 셸을 실제로 감싸는 멀티플렉서를 조상 프로세스에서 찾습니다 (stdout: herdr | orca | 빈 값).
#   부모를 따라 올라가 먼저 만나는 쪽이 안쪽입니다. herdr pane 의 셸은 `herdr server` 의 자식이고,
#   Orca 터미널의 셸은 `…/orca/daemon-host/…/terminal-host…` 의 자식입니다(2026-11-24 실측).
#   채팅 에이전트는 `Orca.app/Contents/MacOS/orca-provider-exec` 의 자식입니다(M8).
#   ps 가 실패하거나 둘 다 없으면 빈 값입니다. 깊이 상한 40 은 무한 루프 방어입니다.
_session_launch_host_by_ancestry() {
  local p=$$ i cmd
  for ((i = 0; i < 40; i++)); do
    cmd="$(ps -o command= -p "$p" 2>/dev/null)" || return 0
    case "$cmd" in
      *"herdr server"*) printf 'herdr\n'; return 0 ;;
      *"/orca/daemon-host/"*|*"Orca.app/Contents/"*) printf 'orca\n'; return 0 ;;
    esac
    p="$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')"
    [[ "$p" =~ ^[0-9]+$ ]] && (( p > 1 )) || return 0
  done
  return 0
}

# 내가 rd 가 Orca 로 띄운 자식 세션인지 판정한다(rc 0 자식 / 1 아님). Orca 는 기동 세션에 env 를 못 넘기므로
# 내 정체 값(터미널 handle, 채팅 structured-agent-session-<id>)이 색인 행의 launch-tab 과 같고 그 행의
# launch-backend 가 orca 인지 본다. 색인은 git common dir 공유라 같은 저장소의 모든 worktree 가 본다.
# 호출 전에 _tasks_index.sh 를 source 해 두어야 합니다(tasks_index_get·tasks_index_all_slugs).
# promote.sh 와 watchd/session_env.sh 가 함께 씁니다.
session_is_orca_child() {
  local ids="" slug tab be
  [[ -n "${ORCA_TERMINAL_HANDLE:-}" ]] && ids="${ORCA_TERMINAL_HANDLE}"
  [[ -n "${ORCA_AGENT_SESSION_ID:-}" ]] && ids="${ids} structured-agent-session-${ORCA_AGENT_SESSION_ID}"
  [[ -n "$ids" ]] || return 1
  while IFS= read -r slug; do
    [[ -n "$slug" ]] || continue
    be="$(tasks_index_get "$slug" launch-backend)" || continue
    [[ "$be" == "orca" ]] || continue
    tab="$(tasks_index_get "$slug" launch-tab)" || continue
    [[ -n "$tab" ]] || continue
    case " $ids " in *" $tab "*) return 0 ;; esac
  done < <(tasks_index_all_slugs)
  return 1
}

# 그 백엔드를 이 셸에서 실제로 호출할 수 있는지 (rc 0/1). herdr·hc·orca 외의 값은 쓸 수 없음입니다.
session_backend_usable() {  # <backend>
  case "${1-}" in
    herdr) [[ -n "${HERDR_ENV:-}" ]] && command -v herdr >/dev/null 2>&1 ;;
    hc)    [[ -n "${HC_TERMINAL_ID:-}" ]] && command -v hc >/dev/null 2>&1 ;;
    orca)  [[ -n "${ORCA_AGENT_SESSION_ID:-}${ORCA_TERMINAL_HANDLE:-}" ]] && command -v orca >/dev/null 2>&1 ;;
    *)     return 1 ;;
  esac
}

# 내부 헬퍼: 이 머신에 `timeout` 명령이 없으므로 백그라운드 + 폴링으로 유한 시간을
# 강제한다. stdout 은 $2 파일에 남기고, 리턴 값은 명령의 종료 코드(타임아웃이면 124).
#   stderr 는 기본으로 버린다. herdr 는 오류 JSON(`{"error":{"code":..}}`)을 **stderr** 로
#   내므로(2026-10-29 실측), 코드가 필요한 호출부는 `RD_SL_ERRFILE=<파일>` 을 앞에 붙여 받는다.
_session_launch_run_with_timeout() {  # <timeout-secs> <outfile> <cmd...>
  local timeout_secs="$1" outfile="$2"; shift 2
  : > "$outfile"
  ( "$@" >"$outfile" 2>"${RD_SL_ERRFILE:-/dev/null}" ) &
  local pid=$!
  # 혼합 폴링: 처음 20회(약 1초)는 0.05초 간격, 이후는 0.2초 간격. 짧은 명령은 빨리 끝나고
  #   긴 대기는 sleep 프로세스를 초당 5개만 띄운다. 상한(초) 의미는 그대로다.
  #   부하가 높으면 sleep 을 띄우는 비용이 쌓여 횟수만으로는 상한이 몇 배로 늘어난다. 그래서
  #   벽시계(SECONDS, 1초 단위)가 상한을 넘으면 횟수와 무관하게 끝낸다 — 최대 상한+1초 남짓.
  local max_checks start="$SECONDS"
  if (( timeout_secs <= 1 )); then max_checks=$(( timeout_secs * 20 ))
  else max_checks=$(( 20 + (timeout_secs - 1) * 5 )); fi
  [[ "$max_checks" -lt 1 ]] && max_checks=1
  local i=0
  while kill -0 "$pid" 2>/dev/null; do
    if (( i >= max_checks || SECONDS - start > timeout_secs )); then
      kill -9 "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      return 124
    fi
    if (( i < 20 )); then sleep 0.05; else sleep 0.2; fi
    i=$((i+1))
  done
  wait "$pid"
}

# 내부 헬퍼: herdr 자체 대기(`--timeout`)에 쓰는 초 값을 환경 변수에서 읽는다 (stdout: 정수).
#   허용 범위는 정수 6~300 이다. 하한 6: herdr 는 `--timeout` 이 5초 이하이면
#   `agent_prompt_stalled` 대신 `timeout` 을 낸다. 상한 300: herdr 의 최대값이다.
#   범위 밖·정수 아님이면 stderr 에 한 줄 경고를 내고 기본값을 쓴다. 변수 미설정은 경고 없이 기본값이다.
#   <min> <max> 를 주면 그 범위로 판정한다(예: busy 재시도 창은 0~120 — 0 은 재시도 안 함).
_session_launch_timeout_secs() {  # <env-name> <default> [<min> <max>]
  local name="$1" def="$2" lo="${3:-6}" hi="${4:-300}" val
  val="${!name-}"
  if [[ -z "${!name+x}" ]]; then
    printf '%s\n' "$def"; return 0
  fi
  if [[ "$val" =~ ^[0-9]+$ ]] && (( 10#$val >= lo && 10#$val <= hi )); then
    printf '%s\n' "$((10#$val))"; return 0
  fi
  printf '대기 설정(%s=%s)이 허용 범위(%s~%s초)를 벗어나 기본값 %s초를 씁니다.\n' "$name" "$val" "$lo" "$hi" "$def" >&2
  printf '%s\n' "$def"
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

# 내부 헬퍼: hc 명령을 상한 안에서 부르고 응답 JSON 을 $2 파일에 둡니다.
#   hc 는 성공 응답을 stdout, 구조화 오류(`{"error":{"kind":..}}`)를 stderr 로 냅니다(2026-11-03 실측).
#   stdout 이 비었으면 stderr 를 응답으로 옮겨, 호출부가 한 파일에서 `error.kind` 를 읽게 합니다.
_session_launch_hc_call() {  # <timeout-secs> <outfile> <hc args...>
  local timeout_secs="$1" outfile="$2" errfile rc; shift 2
  errfile="$(mktemp)" || errfile=""
  RD_SL_ERRFILE="${errfile:-/dev/null}" _session_launch_run_with_timeout "$timeout_secs" "$outfile" hc "$@"
  rc=$?
  if [[ -n "$errfile" ]]; then
    [[ -s "$outfile" ]] || cat "$errfile" > "$outfile"
    rm -f "$errfile"
  fi
  return "$rc"
}

# 내부 헬퍼: `hc get <name> --json` 을 RD_LAUNCH_TIMEOUT 상한으로 부릅니다 (응답 → $2 파일).
#   rc 는 `hc get` 의 종료 코드이고 시간 초과는 124 입니다. 없는 이름은 rc=3 에 `error.kind=not_found` 입니다.
_session_launch_hc_get() {  # <name> <outfile>
  _session_launch_hc_call "${RD_LAUNCH_TIMEOUT:-5}" "$2" get "$1" --json
}

# 내부 헬퍼: hc 응답 JSON 에서 점 경로 값 여러 개를 python3 한 번으로 읽습니다 (stdout, 경로마다 한 줄).
#   예: `state`, `status.state`, `turn`, `error.kind`. python3 기동이 부하 시 1회 0.7초라 응답 하나에 한 번만 띄웁니다.
#   `labels.<키>` 는 키에 점이 있으므로(`herdr.space`) `labels` 아래 나머지 전체를 한 키로 읽습니다.
#   null·객체·읽기 실패(빈 출력·깨진 JSON)·줄바꿈이 든 값은 빈 줄입니다. 줄 위치는 경로 순서 그대로입니다.
#   python3 가 없으면 아무것도 내지 않습니다. 호출부는 `_session_launch_hc_read` 로 받아 모든 변수를 빈 값으로 둡니다.
_session_launch_hc_fields() {  # <json-file> <path>...
  command -v python3 >/dev/null 2>&1 || return 0
  python3 -I - "$@" <<'PYEOF3'
import json, sys
paths = sys.argv[2:]
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        root = json.load(f)
except Exception:
    root = None
for p in paths:
    v = ""
    try:
        d = root
        keys = ["labels", p[len("labels."):]] if p.startswith("labels.") else p.split(".")
        for k in keys:
            d = d[k]
        if isinstance(d, bool):
            v = "true" if d else "false"
        elif isinstance(d, (str, int)):
            v = str(d)
    except Exception:
        pass
    if "\n" in v or "\r" in v:
        v = ""
    print(v)
PYEOF3
}

# 내부 헬퍼: 경로 하나만 읽습니다 (stdout). 이 파일의 호출부는 쓰지 않습니다 — 동시에 진행하는 다른 작업이
#   옛 이름으로 부르는 코드를 병합해도 깨지지 않게 남깁니다. 값을 둘 이상 읽으면 `_session_launch_hc_read` 를 씁니다.
_session_launch_hc_field() {  # <json-file> <path>
  _session_launch_hc_fields "$1" "$2"
}

# 내부 헬퍼: `_session_launch_hc_fields` 결과를 변수들에 차례로 담습니다. 못 읽은 변수는 빈 값입니다.
#   사용: `_session_launch_hc_read <json-file> state turn status.state -- st tu ss`
_session_launch_hc_read() {  # <json-file> <path>... -- <var>...
  local _f="$1"; shift
  local -a _paths=() _vals=()
  while [[ $# -gt 0 && "$1" != "--" ]]; do _paths+=("$1"); shift; done
  shift || true
  local _line
  while IFS= read -r _line; do _vals+=("$_line"); done < <(_session_launch_hc_fields "$_f" "${_paths[@]}")
  local _i=0 _v
  for _v in "$@"; do
    printf -v "$_v" '%s' "${_vals[$_i]-}"
    _i=$((_i + 1))
  done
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

# 내부 헬퍼: herdr 에이전트 이름으로 쓸 수 있게 slug 를 줄인다.
#   herdr 제약(실측): 소문자로 시작, `[a-z0-9-_]`, **1~32자**. 그런데 `normalize_slug`
#   는 최대 **60자**를 허용하므로 33자 이상 slug 는 `agent start` 가 거부한다 — 그대로
#   두면 정상 착수가 기동 실패로 떨어진다. 이름만 줄이고 **tab label 에는 전체 slug 를
#   싣는다**(label 에는 길이·문자 제약이 없다) — 목록에서의 식별성은 label 이 지킨다.
_session_launch_agent_name() {  # <slug>
  local s="$1"
  if [[ "${#s}" -le 32 ]]; then printf '%s\n' "$s"; return 0; fi
  s="${s:0:32}"
  printf '%s\n' "${s%-}"   # 절단면이 `-` 로 끝나면 떼어 낸다(보기 좋게)
}

# 공개 이름 함수: 다른 스크립트(재개 후보·promote 출력)가 herdr 에이전트 이름을 같은 규칙으로 계산한다.
#   이름은 저장하지 않고 slug 에서 결정적으로 계산한다.
session_agent_name() {  # <slug> → stdout: herdr 에이전트 이름
  _session_launch_agent_name "$1"
}

# 인계 문구 (F4) — 세션에 넘길 작업 지시입니다. **기동 시점과 승인 이후 재개 시점이
# 같은 문구를 쓰도록** 별도 함수로 둡니다. 여기서만 문구를 만들고, 두 경로가 이 함수를
# 부릅니다 (문구가 갈리면 "같은 작업을 이어받는다" 는 계약이 경로마다 달라집니다).
#   4번째 인자(인계 파일 경로)가 있으면 끝 줄 앞에 확정 결정 줄을 더합니다. 없으면 현행 출력입니다.
#   첫머리에는 탭을 처음 보는 사람이 무슨 작업인지 알도록 작업 개요를 둡니다(`_session_handoff_overview`).
#   개요는 worktree 의 파일에서 읽으므로 호출부는 인자를 더 넘기지 않고, 기동과 재전달이 같은 개요를 얻습니다.
#   `작업(FR): <slug>` 는 한 줄로 남깁니다 — 화면 기록의 제출 흔적·입력창 잔존 판정이 이 줄을 찾습니다.
session_handoff_text() {  # <slug> <req> <worktree-path> [<handoff-file>] [<autopilot>]
  local _decision="" _autopilot="" _overview=""
  _overview="$(_session_handoff_overview "$3" "${4:-}")"
  [[ -z "$_overview" ]] || _overview+=$'\n'
  if [[ -n "${4:-}" ]]; then
    printf -v _decision '확정 결정: %s — 먼저 읽고 시작하십시오. 그 파일의 %s 밖의 행동은 하지 않습니다.\n' "$4" "'해도 되는 행동'"
  fi
  if [[ "${5:-}" == "autopilot" ]]; then
    _autopilot="autopilot: 이 작업은 autopilot 으로 진행합니다. 작업 선택(§1)은 호출 세션이 마쳤습니다. rd-workflow/claude_skills/autopilot/SKILL.md 의 '## Autonomy Override' 와 '## Execution Rules' §2 이후를 읽고 따르십시오. 멈출 때(blocked·awaiting-user·사용자 인계)와 archive.sh 호출 직전에 bash rd-workflow/scripts/autopilot_driver.sh end 를 실행하십시오."$'\n'
  fi
  # light 줄기(브랜치 light/<slug>)에는 REQUEST 가 없다. 절차와 마감 명령을 대신 알린다. 기동과 재전달이 같은 문구를 얻도록 브랜치로 가린다.
  if [[ "$(git -C "$3" symbolic-ref -q --short HEAD 2>/dev/null)" == light/* ]]; then
    printf '%s작업(FR): %s\nWorktree: %s\n%s이 작업은 light 줄기입니다. 여기서 할지 새 줄기에서 할지 다시 묻지 마십시오. rd-workflow/docs/flows/LIGHT.md 의 「light 줄기 체크리스트」 를 따라 이 worktree 에서 진행하고 bash rd-workflow/scripts/rd light finish 로 마감해 주십시오.' "$_overview" "$1" "$3" "$_decision"
    return 0
  fi
  printf '%s작업(FR): %s\nREQUEST: %s\nWorktree: %s\n%s%s이 작업을 이어서 진행해 주십시오.' "$_overview" "$1" "$2" "$3" "$_decision" "$_autopilot"
}

# 개요가 읽을 수 있는 파일인지 — 일반 파일이고, 링크가 아니며, 실제 경로(`pwd -P`)가 worktree 안이어야 합니다.
_session_handoff_in_wt() {  # <worktree-path> <file>
  local f="$2" pwt="" pdir=""
  [[ -f "$f" && ! -L "$f" ]] || return 1
  pwt="$(cd "$1" 2>/dev/null && pwd -P)" || return 1
  pdir="$(cd "$(dirname "$f")" 2>/dev/null && pwd -P)" || return 1
  [[ -n "$pwt" && ( "$pdir" == "$pwt" || "$pdir" == "$pwt"/* ) ]]
}

# 인계 파일 첫 줄의 작업 제목. `/fr do` 의 handoff.py 가 `# 인계 — 줄기 `<slug>` (<제목>)` 로 씁니다.
#   그 모양이 아니면(사람이 쓴 인계 파일 등) 아무것도 내지 않습니다.
_session_handoff_title() {  # <handoff-file>
  local f="${1:-}" line="" pre='# 인계 — 줄기 `'
  [[ -n "$f" && -f "$f" ]] || return 0
  IFS= read -r line < "$f" || [[ -n "$line" ]] || return 0
  [[ "$line" == "$pre"*'` ('*')' ]] || return 0
  line="${line#"$pre"*'` ('}"
  printf '%s\n' "${line%)}"
}

# 작업 개요 줄 — 사용자 결정(2026-12-04 설계 문답):
#   1) 인계 파일 제목이 있으면 `작업: <제목>` 한 줄.
#   2) task-state 의 Source FR 마다 상세 파일의 `- summary:` 전문. Source FR 이 한 건이면 `개요: <요약>`,
#      여러 건이면 `개요:` 아래 FR 마다 `- <요약>` 한 줄. 형식은 지정된 FR 수로 정하고, 읽지 못한 상세는 건너뜁니다.
#      상세는 Source FR 경로 계약(`rd-workflow-workspace/backlog/items/<파일>.md`)에 맞을 때만 읽습니다.
#   3) Source FR 이 없을 때(`-`)만 worktree REQUEST.md 의 `## User Goal` 이 채워져 있으면 `개요: <목표>`.
#      비어 있으면(`-`) 개요 줄을 내지 않습니다.
#   읽는 파일(인계 파일·task-state·FR 상세·REQUEST)은 모두 `_session_handoff_in_wt` 를 통과해야 합니다 —
#   링크나 상위 폴더 링크로 다른 작업·worktree 밖의 내용이 새 세션의 첫 입력에 실리지 않게 합니다.
#   개요를 만들지 못해도 실패하지 않습니다 — 문구는 개요 없이 현행 모양으로 나갑니다.
_session_handoff_overview() {  # <worktree-path> [<handoff-file>]
  local wt="${1:-}" title="" sfr="" part line goal="" items='rd-workflow-workspace/backlog/items/'
  local -a sums=() parts=()
  [[ -n "$wt" && -d "$wt" ]] || return 0
  if [[ -n "${2:-}" ]] && _session_handoff_in_wt "$wt" "$2"; then title="$(_session_handoff_title "$2")"; fi
  [[ -z "$title" ]] || printf '작업: %s\n' "$title"
  local ts="$wt/rd-workflow-workspace/.lifecycle/task-state"
  if _session_handoff_in_wt "$wt" "$ts"; then
    sfr="$(awk -F'=' '$1=="source-fr"{sub(/^[^=]+=/,""); print; exit}' "$ts" 2>/dev/null || true)"
  fi
  if [[ -n "$sfr" && "$sfr" != "-" ]]; then
    # 저장 형식은 _state_common.sh 의 source_fr_join 입니다(여러 건은 `|` 로 잇습니다).
    if [[ -f "$wt/$sfr" ]]; then parts=("$sfr"); else IFS='|' read -r -a parts <<< "$sfr"; fi
    for part in ${parts[@]+"${parts[@]}"}; do
      # _state_common.sh 의 _sfr_validate_one 과 같은 계약입니다(items 바로 아래의 .md — 상위 경로로 나갈 수 없습니다).
      [[ "$part" == "$items"*.md && "${part#"$items"}" != */* ]] || continue
      _session_handoff_in_wt "$wt" "$wt/$part" || continue
      line="$(grep -m1 '^- summary:' "$wt/$part" 2>/dev/null || true)"
      line="${line#- summary:}"; line="${line#"${line%%[![:space:]]*}"}"
      [[ -n "$line" && "$line" != "-" ]] && sums+=("$line")
    done
    if [[ ${#parts[@]} -eq 1 && ${#sums[@]} -eq 1 ]]; then
      printf '개요: %s\n' "${sums[0]}"
    elif [[ ${#sums[@]} -gt 0 ]]; then
      printf '개요:\n'
      for line in "${sums[@]}"; do printf -- '- %s\n' "$line"; done
    fi
  elif _session_handoff_in_wt "$wt" "$wt/REQUEST.md"; then
    # HTML 주석을 먼저 걷어 낸 뒤 절 제목을 판정합니다 — 주석 안의 `## …` 는 절이 아니고,
    # `<!-- 초안 --> 목표` 의 목표는 남고, 주석만 있는 항목은 빈 목표입니다.
    goal="$(awk '
      {
        s = $0; keep = ""
        while (1) {
          if (in_c) { p = index(s, "-->"); if (p == 0) break; s = substr(s, p + 3); in_c = 0 }
          p = index(s, "<!--"); if (p == 0) { keep = keep s; break }
          keep = keep substr(s, 1, p - 1); s = substr(s, p + 4); in_c = 1
        }
        if (keep ~ /^## /) { if (in_g) exit; in_g = (keep ~ /^## User Goal[[:space:]]*$/); next }
        if (!in_g) next
        sub(/^[[:space:]]+/, "", keep); sub(/^-[[:space:]]*/, "", keep); sub(/[[:space:]]+$/, "", keep)
        if (keep != "") out = out (out == "" ? "" : " ") keep
      }
      END { print out }' "$wt/REQUEST.md" 2>/dev/null || true)"
    [[ -n "$goal" ]] && printf '개요: %s\n' "$goal"
  fi
  return 0
}

# autopilot 표식 확인 — autopilot_driver.sh check 가 0 이면 `autopilot`, 아니면 빈 값.
#   promote --autopilot 이 기동 전에 둔 표식을 근거로 하므로 resolve-launch 재전달도 같은 결과를 얻는다.
session_handoff_autopilot() {  # <worktree-path>
  local drv="${1:-}/rd-workflow/scripts/autopilot_driver.sh"
  [[ -f "$drv" ]] || return 0
  if bash "$drv" check >/dev/null 2>&1; then printf 'autopilot\n'; fi
  return 0
}

# 작업의 브랜치 이름 — 색인 fr-branch, 없으면 fr/<slug>. light 줄기는 light/<slug> 다.
_session_branch_label() {  # <slug>
  local b=""
  if declare -F tasks_index_get >/dev/null 2>&1; then b="$(tasks_index_get "$1" fr-branch 2>/dev/null)" || b=""; fi
  printf '%s\n' "${b:-fr/$1}"
}

# 인계 파일(확정 결정 기록)의 경로 — 유도 로직은 여기 한 곳에만 둡니다.
session_handoff_file_path() {  # <worktree-path>
  [[ -n "${1:-}" ]] || return 1
  printf '%s/rd-workflow-workspace/.lifecycle/handoff.md\n' "$1"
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

# 내부 헬퍼: 기동 결과의 한 키(launch-reason·launch-handoff)를 기동 메타 파일에 한 줄로 덧붙입니다.
#   호출부 promote 가 마지막 줄을 읽어 색인 행의 같은 키로 옮깁니다. 색인 값에는 탭·개행을 넣을 수 없으므로 공백으로 바꿉니다.
_session_launch_meta_put() {  # <key> <value>
  [[ -n "${RD_LAUNCH_META_FILE:-}" ]] || return 0
  local t="${2//$'\t'/ }"; t="${t//$'\n'/ }"
  printf '%s=%s\n' "$1" "$t" >> "$RD_LAUNCH_META_FILE" 2>/dev/null || true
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

# 인계 전달 (F4) — `herdr agent prompt` 로 위 문구를 세션에 밀어 넣고 **처리 시작을 판정**합니다.
#   `--wait --until working --until blocked` 로 입력 뒤 작업 시작(또는 확인 대기)을 herdr 가
#   관측하게 합니다. `--until` 을 빼면 턴이 끝날 때까지 기다리므로 두 상태를 적습니다.
#   return 0 전달 성공(작업 시작 또는 확인 대기 관측, 또는 이미 제출·처리 중임을 확인)
#          1 보내지 않았음이 확실함(herdr 사용 불가·임시 파일 실패·`agent_blocked`)
#          2 제출 여부를 모름(stalled·timeout·그 밖의 오류) — 문구가 이미 입력됐을 수 있다.
#   호출부는 1 과 2 를 구분해 안내한다. 2 에서 「직접 지시하라」고 하면 같은 지시가 두 번 들어간다.
#   **생존 확인과 전달 성공은 다른 사실입니다** — 호출부가 둘을 구분해 보고하도록
#   이 함수는 launch 상태를 만들지 않고 전달 여부만 돌려줍니다. 결과별 안내(stderr)는
#   이 함수가 냅니다(기동 경로와 resolve-launch 경로가 같은 안내를 얻도록).
#   탭을 닫지 않고, `agent prompt` 는 한 번만 부릅니다(재제출은 문구를 두 번 넣을 수 있다).
#
#   **입력창에 남은 인계 문구의 복구** (herdr 0.9.5 결함 보고) — `agent prompt` 는 제출 뒤 5초 안에
#   working·blocked 를 못 보면 stalled 로 끝나는데, 그때 문구가 Enter 없이 입력창에 남아 있을 수 있다.
#   화면을 읽어 문구가 남은 채 idle 이면 Enter 만 보낸다(`_session_handoff_enter_recover`).
#   <mode> (herdr 갈래만):
#     first   — 기동 직후 첫 전달. 보내기 전 확인을 하지 않는다 — 새 입력창은 비어 있고, claude 시작 처리 중
#               잠깐 보이는 working 으로 인계를 건너뛰면 안 된다. 확인 실패 뒤에만 복구한다.
#     send    — (기본값) resolve-launch 가, 이번 기동이 인계를 보내지 않았음이 기록된 행(`launch-handoff=unsent`)에
#               쓴다(신뢰 확인 승인 뒤 정상 전달). 보내기 전에 확인하고, 허락될 때만 보낸다.
#     recheck — resolve-launch 가 그 밖의 행(제출 여부 모름·이미 보냄·기록 없음·기록 미완료)에 쓴다.
#               확인만 하고 `agent prompt` 는 부르지 않는다.
#   결과: SL_DELIVER_REASON(사유 한 줄 — 성공이면 복구·건너뜀 때만 값), SL_DELIVER_HANDOFF(sent·unsent·uncertain).
#   <agent> 를 생략하면 색인의 agent 칸을 읽고, 없으면 claude 입니다. codex 세션은 claude 화면 전용 판정(입력창 잔존·붙여넣기 재전달)을
#   쓰지 않습니다 — 보낼 때는 `agent prompt` 한 번뿐이고, 제출 여부를 모르면 「화면을 직접 확인하십시오」로 끝납니다.
session_handoff_deliver() {  # <slug> <worktree-path> <request-path> [<backend>] [<mode: first|send|recheck>] [<agent>]
  local slug="$1" wt="$2" req="$3" backend="${4:-herdr}" mode="${5:-send}" agent="${6-}"
  SL_DELIVER_REASON=""; SL_DELIVER_HANDOFF="unsent"
  if [[ -z "$agent" ]] && declare -F tasks_index_get >/dev/null 2>&1; then
    agent="$(tasks_index_get "$slug" agent 2>/dev/null)" || agent=""
  fi
  case "$agent" in codex|agy) ;; *) agent=claude ;; esac
  if ! session_backend_usable "$backend"; then
    return 1
  fi
  # agy 는 herdr 에서만 인계를 보냅니다(compete spec D7).
  if [[ "$agent" == agy && "$backend" != herdr ]]; then
    SL_DELIVER_REASON="agy 세션은 터미널 herdr 에서만 인계를 보냄"
    return 1
  fi
  if [[ "$backend" == hc ]]; then
    _session_handoff_deliver_hc "$slug" "$agent"
    return $?
  fi
  if [[ "$backend" == orca ]]; then
    _session_handoff_deliver_orca "$slug" "$wt" "" "" "$agent"
    return $?
  fi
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

# hc 갈래의 인계 판정 — 인계문은 기동 인자로 이미 들어갔으므로(M2) **보내지 않고** 처리 여부만
#   `hc get` 으로 확인합니다. `hc send` 는 쓰지 않습니다(같은 지시가 두 번 들어가는 것을 막기 위함).
#   return 0 처리 시작(`turn` ≥ 1 또는 `status.state` 가 working·blocked)
#          2 처리되지 않았거나 확인하지 못함 — 호출부가 `unknown` 으로 두고 resolve-launch 로 다시 확인합니다.
_session_handoff_deliver_hc() {  # <slug> [<agent>]
  local slug="$1" agent="${2:-claude}" outfile rc state turn status name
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

# 인계에 쓸 REQUEST 경로를 정한다 (F4). 색인에는 `req` 를 따로 두지 않으므로,
# worktree 경로에서 규칙적으로 유도합니다: `<worktree-path>/REQUEST.md`.
#   근거 — promote.sh 가 기동 시 넘기는 값이 정확히 이 경로이고(`REQUEST_HANDOFF_PATH`),
#   worktree 안의 REQUEST.md 는 baseline 이든 작성된 것이든 항상 그 자리에 있습니다.
#   worktree 경로를 모르면 인계 문구를 만들 수 없으므로 빈 값을 돌려줍니다.
session_handoff_request_path() {  # <worktree-path>
  [[ -n "${1:-}" ]] || return 1
  printf '%s/REQUEST.md\n' "$1"
}

session_launch() {  # <worktree-path> <slug> <request-path> [<model>] [<backend>] [<effort>] [<agent>] → stdout: launch 상태
  local wt="$1" slug="$2" req="$3" agent="${7:-claude}"
  local timeout="${RD_LAUNCH_TIMEOUT:-5}"
  local model="${4-}" effort="${6-}"
  if [[ $# -lt 4 ]]; then
    session_launch_selection
    model="$SL_MODEL"; effort="$SL_EFFORT"
  fi

  # 테스트 seam — 예약(launch-token)·완료-기록 로직을 실제 herdr 없이 태우기 위함이다.
  # 프로덕션 경로에는 영향이 없다(변수가 없으면 이 블록은 그냥 지나간다). 실행 파일
  # 하나만 받고, 그 stdout 을 그대로 이 함수의 반환값으로 쓴다 — 호출 계약(<wt> <slug>
  # <req> 인자, stdout 한 줄)은 실제 경로와 동일하다.
  #
  # **무신호로 대역을 타지 않는다** (2026-09 final diff review D1). 이 변수가 상속된
  # 환경(한 번 export 하고 같은 셸에서 계속 작업·CI·자식 세션 env 전파)에서는 기동이
  # 조용히 대역으로 바뀌는데, promote 는 그 사실을 모른 채 "세션 기동 결과 — ok" 까지
  # 낸다 — 사용자에게 실제 피해가 갔던 herdr 사고와 같은 종류(조용히 다른 일이
  # 일어남)다. stderr 에 한 줄 낸다.
  #
  # **스텁의 종료 코드도 버리지 않는다.** `"$RD_LAUNCH_STUB" ...; return 0` 형태로
  # 곧장 반환하면 스텁이 실패해 stdout 이 비어도 `LAUNCH_RESULT=""` 가 되어
  # 4상태(ok/failed/none/unknown) 계약 밖의 빈 값이 색인에 그대로 기록된다. 스텁
  # 실패·빈 출력은 `failed` 로 귀결시킨다.
  if [[ -n "${RD_LAUNCH_STUB:-}" ]]; then
    printf '기동 대역(RD_LAUNCH_STUB)을 사용합니다: %s\n' "$RD_LAUNCH_STUB" >&2
    local _stub_out="" _stub_rc=0
    if _stub_out="$("$RD_LAUNCH_STUB" "$wt" "$slug" "$req")"; then
      _stub_rc=0
    else
      _stub_rc=$?
    fi
    if [[ "$_stub_rc" -ne 0 || -z "$_stub_out" ]]; then
      printf '기동 대역이 실패했거나 빈 값을 반환했습니다(rc=%s) — failed 로 처리합니다.\n' "$_stub_rc" >&2
      printf 'failed\n'; return 0
    fi
    printf '%s\n' "$_stub_out"
    return 0
  fi

  if [[ -n "${RD_CHILD_SESSION:-}" || -n "${RD_CHILD_DETECTED:-}" ]]; then
    printf '세션 기동을 건너뜁니다 — 이미 자식 세션입니다(깊이 1 제한).\n' >&2
    printf '%s\n' "$(session_launch_command "$wt" "$slug" "$model" "$effort" "$agent")" >&2
    printf 'none\n'; return 0
  fi
  # 5번째 인자가 있으면 판정을 다시 하지 않고 그 백엔드를 씁니다(spec D2) — promote 가 색인에
  # 기록한 값과 실제 기동 대상이 어긋나지 않게 하기 위함입니다.
  local backend="${5-}"
  [[ -n "$backend" ]] || backend="$(session_launch_backend)"
  if ! session_backend_usable "$backend"; then
    printf '자동 기동을 하지 않았습니다. 아래 명령으로 시작하십시오.\n' >&2
    printf '%s\n' "$(session_launch_command "$wt" "$slug" "$model" "$effort" "$agent")" >&2
    printf 'none\n'; return 0
  fi
  # agy 는 터미널 herdr 에서만 자동으로 띄웁니다(compete spec D7) — hc·orca 의 첫 입력 전달 방식은 agy 에서 확인하지 않았습니다.
  if [[ "$agent" == agy && "$backend" != herdr ]]; then
    printf 'agy 세션은 터미널 herdr 에서만 자동으로 띄웁니다. 아래 명령으로 시작하십시오.\n' >&2
    printf '%s\n' "$(session_launch_command "$wt" "$slug" "$model" "$effort" "$agent")" >&2
    printf 'none\n'; return 0
  fi
  [[ "$agent" != codex ]] || _session_launch_codex_trust_notice "$wt"
  if [[ "$backend" == hc ]]; then
    _session_launch_hc "$wt" "$slug" "$req" "$model" "$effort" "$agent"
    return 0
  fi
  if [[ "$backend" == orca ]]; then
    _session_launch_orca "$wt" "$slug" "$req" "$model" "$effort" "$agent"
    return 0
  fi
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
_session_launch_hc() {  # <worktree-path> <slug> <request-path> <model> [<effort> [<agent>]]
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
_session_launch_orca() {  # <worktree-path> <slug> <request-path> <model> [<effort> [<agent>]] → stdout: launch 상태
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
_session_probe_orca() {  # <slug> <worktree-path>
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

# hc 갈래의 생존 조회 (spec D4). 생존·종료는 `state` 로만 가르고 `status.state` 는 쓰지 않습니다.
_session_probe_hc() {  # <slug> <worktree-path>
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

session_probe() {  # <slug> [worktree-path] [backend] → stdout: alive|dead|unknown
  local slug="$1" wt="${2:-}" backend="${3:-herdr}"
  local timeout="${RD_LAUNCH_TIMEOUT:-5}"

  if ! session_backend_usable "$backend"; then
    printf 'unknown\n'; return 0
  fi
  if [[ "$backend" == hc ]]; then
    _session_probe_hc "$slug" "$wt"
    return 0
  fi
  if [[ "$backend" == orca ]]; then
    _session_probe_orca "$slug" "$wt"
    return 0
  fi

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

# ---- 세션 종료 판정 (읽기 전용) -------------------------------------------------
#   herdr 에 입력을 보내지 않는다. 관측 함수는 완전성 상태(stdout)와 읽은 경로(outfile)를
#   따로 낸다 — 상태가 unknown 이어도 읽은 경로는 outfile 에 남고, 판정은 경로를 먼저 본다.

# 내부 헬퍼: <path> 가 <wt>·<wt-physical> 중 하나와 같거나 그 하위이면 0, 아니면 1. 빈 path 는 1.
_session_path_in_worktree() {  # <path> <wt> <wt-physical>
  local p="$1" b
  [[ -n "$p" ]] || return 1
  for b in "${2-}" "${3-}"; do
    b="${b%/}"
    [[ -n "$b" ]] || continue
    if [[ "$p" == "$b" || "$p" == "$b"/* ]]; then return 0; fi
  done
  return 1
}

# 내부 헬퍼: <file> 의 어느 줄이든 worktree 안 경로이면 0.
_session_file_has_path_in_worktree() {  # <file> <wt> <wt-physical>
  local line
  [[ -f "$1" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    _session_path_in_worktree "$line" "$2" "$3" && return 0
  done < "$1"
  return 1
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

# 내부 헬퍼: 서브셸(타임아웃 래퍼) 안에서 ps·lsof 를 돌려 결과를 <dir> 파일로 남긴다.
#   ps.rc / ps.out / pids / lsof.out / lsof.missing. 파싱·kill -0 검사는 바깥이 한다.
_session_observe_procs_raw() {  # <dir>
  local d="$1" rc=0 pid comm pids=""
  ps -U "$(id -u)" -o pid=,comm= > "$d/ps.out" 2>/dev/null || rc=$?
  printf '%s\n' "$rc" > "$d/ps.rc"
  [[ $rc -eq 0 ]] || return 0
  while read -r pid comm; do
    [[ "$pid" =~ ^[0-9]+$ && ( "${comm##*/}" == "claude" || "${comm##*/}" == "codex" ) ]] || continue
    pids="${pids:+$pids,}$pid"
  done < "$d/ps.out"
  printf '%s\n' "$pids" > "$d/pids"
  [[ -n "$pids" ]] || return 0
  if ! command -v lsof >/dev/null 2>&1; then
    : > "$d/lsof.missing"; return 0
  fi
  # lsof rc 는 쓰지 않는다 — 고른 pid 중 끝난 것이 있으면 rc 1 이다.
  lsof -a -d cwd -p "$pids" -Fpn > "$d/lsof.out" 2>/dev/null || true
  return 0
}

# claude 프로세스 cwd 관측. stdout: `ok` | `unknown<TAB><원인>`. outfile: 읽은 cwd 한 줄씩(상태 무관).
session_observe_procs() {  # <outfile>
  local out="$1" d rc=0 line cur="" seen=" " pid cause="" pids
  : > "$out"
  d="$(mktemp -d)" || { printf 'unknown\tps 실행 실패\n'; return 0; }  # mktemp-scan: custom-handler
  _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$d/raw.out" _session_observe_procs_raw "$d" || rc=$?
  # lsof 가 읽은 cwd 는 시간 초과여도 남긴다.
  if [[ -f "$d/lsof.out" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      case "$line" in
        p*) cur="${line#p}" ;;
        n*) if [[ -n "$cur" ]]; then
              printf '%s\n' "${line#n}" >> "$out"
              seen="$seen$cur "
            fi ;;
      esac
    done < "$d/lsof.out"
  fi
  if [[ $rc -eq 124 ]]; then
    cause='프로세스 관측 시간 초과'
  elif [[ "$(cat "$d/ps.rc" 2>/dev/null)" != "0" ]]; then
    cause='ps 실행 실패'
  elif [[ -f "$d/lsof.missing" ]]; then
    cause='lsof 없음'
  else
    pids="$(cat "$d/pids" 2>/dev/null)"
    local IFS=','
    for pid in $pids; do
      [[ "$seen" == *" $pid "* ]] && continue
      if kill -0 "$pid" 2>/dev/null; then cause="cwd 미관측(pid=$pid)"; break; fi
    done
  fi
  rm -rf "$d"
  if [[ -n "$cause" ]]; then printf 'unknown\t%s\n' "$cause"; else printf 'ok\n'; fi
  return 0
}

# 이름 조회 관측. stdout: `absent` | `alive<TAB>herdr 에이전트 <이름> 생존` | `unknown<TAB><원인>`.
session_observe_name() {  # <slug> <wt> <wt-physical>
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

# Orca 갈래의 이름 조회 관측 (spec D5). 생존 판정은 `_session_probe_orca` 와 같습니다 — dead 는 absent, alive 는 alive, 그 밖은 unknown.
#   stdout 계약은 session_observe_name 과 같습니다. 세 번째 인자(물리 경로)는 probe 가 스스로 구하므로 쓰지 않습니다.
session_observe_name_orca() {  # <slug> <wt> <wt-physical>
  local slug="$1" wt="$2" p
  if ! session_backend_usable orca; then printf 'unknown\tOrca 사용 불가\n'; return 0; fi
  p="$(_session_probe_orca "$slug" "$wt")"
  case "$p" in
    dead)  printf 'absent\n' ;;
    alive) printf 'alive\tOrca 세션 %s 생존\n' "$slug" ;;
    *)     printf 'unknown\tOrca 세션 조회 판정 불가\n' ;;
  esac
  return 0
}

# hc(herdr app) 갈래의 이름 조회 관측 (spec C6-4). stdout 계약은 session_observe_name 과 같습니다.
#   부재는 구조화된 not_found 와 끝난 터미널(state=finished)뿐입니다. live 인데 cwd 가 worktree 밖이거나
#   비어 있으면 성공한 이름 조회이므로 부재로 약화하지 않고 판정 불가로 둡니다(F1).
session_observe_name_hc() {  # <slug> <wt> <wt-physical>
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

# 종료 판정. stdout: `alive<TAB><근거>` | `ended` | `unknown<TAB><원인>`. 생존 근거가 하나라도 있으면 생존.
#   7번째 인자는 색인의 launch-backend 입니다(빈 값 = herdr, spec C6-2·3). hc 작업은 이름 조회를 hc 로 하고,
#   hc 세션은 herdr 에이전트 목록에 나타나지 않으므로 목록 관측의 불완전을 판정 불가 근거로 쓰지 않습니다.
session_ended_judge() {  # <slug> <wt> <agents-status> <agents-file> <procs-status> <procs-file> [<backend>]
  local slug="$1" wt="$2" ast="$3" af="$4" pst="$5" pf="$6" backend="${7:-herdr}" wtp obs
  wtp="$(cd "$wt" 2>/dev/null && pwd -P)" || wtp=""
  if _session_file_has_path_in_worktree "$af" "$wt" "$wtp"; then
    printf 'alive\therdr 에이전트 cwd 일치\n'; return 0
  fi
  if _session_file_has_path_in_worktree "$pf" "$wt" "$wtp"; then
    printf 'alive\tclaude 프로세스 cwd 일치\n'; return 0
  fi
  case "$backend" in
    herdr) obs="$(session_observe_name "$slug" "$wt" "$wtp")" ;;
    hc)    obs="$(session_observe_name_hc "$slug" "$wt" "$wtp")"; ast="ok" ;;
    orca)  obs="$(session_observe_name_orca "$slug" "$wt" "$wtp")"; ast="ok" ;;
    *)     printf 'unknown\t기동 백엔드 기록 이상(%s)\n' "$backend"; return 0 ;;
  esac
  case "$obs" in
    absent) ;;
    alive$'\t'*|unknown$'\t'*) printf '%s\n' "$obs"; return 0 ;;
    *) printf 'unknown\t관측 상태 이상\n'; return 0 ;;
  esac
  case "$ast" in
    ok) ;;
    unknown$'\t'*) printf '%s\n' "$ast"; return 0 ;;
    *) printf 'unknown\t관측 상태 이상\n'; return 0 ;;
  esac
  case "$pst" in
    ok) ;;
    unknown$'\t'*) printf '%s\n' "$pst"; return 0 ;;
    *) printf 'unknown\t관측 상태 이상\n'; return 0 ;;
  esac
  printf 'ended\n'
}

# transcript 에서 현재 세션이 **실제로 응답한** 모델을 읽는다 (stdout: 모델 문자열).
#
# 왜 이 경로가 필요한가: `model-strategy.json` 은 사람이 만들어야 하는 파일인데 그
# 사실이 SKILL.md 안에만 적혀 있어 실제로는 만들어지지 않는다(이 저장소에도 존재한 적이
# 없다). 설정에만 의존하면 소비 프로젝트마다 같은 누락이 반복되고, 작업 탭이 부모와
# 다른 모델로 조용히 뜬다.
#
# 2026-09-17 에는 "셸에서 현재 세션의 실제 모델을 알 수 없다"는 이유로 상속을 배제했으나,
# 2026-09-21 실측으로 그 전제가 반증되었다 — transcript 의 `message.model` 은 전역 설정
# 같은 **기본값이 아니라 실제 응답 모델의 기록**이고, subagent 응답은 부모 transcript 에
# 기록되지 않아(조사한 세션 60건 모두 단일 모델, `isSidechain` 0건) 모델 오염이 없다.
#
# 파싱 백엔드는 python3 를 먼저 쓴다(의도적이다).
# 대상이 JSONL 이라 마지막 줄이 쓰이는 중이면 잘려 있을 수 있는데, python3 은 줄 단위로
# 건너뛰고 jq 는 스트림 전체를 중단한다.
_session_launch_transcript_values() {  # <transcript> <model|effort> → stdout: 파일 순서의 값들
  local file="$1" kind="$2"
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$file" "$kind" <<'PYEOF'
import json, sys
try:
    f = open(sys.argv[1], encoding="utf-8", errors="replace")
except OSError:
    sys.exit(1)
kind = sys.argv[2]
with f:
    for line in f:
        line = line.strip()
        if not line:
            continue
        try:
            rec = json.loads(line)
        except Exception:
            continue  # 쓰이는 중인 마지막 줄 등 — 건너뛴다
        if not isinstance(rec, dict) or rec.get("isSidechain"):
            continue
        if kind == "effort":
            # effort 는 assistant 기록의 최상위 필드만 본다(2026-11-22 실측). 다른 종류의 기록·perTurnEffort 는 쓰지 않는다.
            if rec.get("type") != "assistant":
                continue
            val = rec.get("effort")
        else:
            msg = rec.get("message")
            if not isinstance(msg, dict):
                continue
            val = msg.get("model")
        if isinstance(val, str) and val:
            print(val)
PYEOF
    return 0
  fi
  if command -v jq >/dev/null 2>&1; then
    if [[ "$kind" == "effort" ]]; then
      jq -r 'select(.isSidechain | not) | select(.type? == "assistant") | .effort? | strings' \
        "$file" 2>/dev/null || true
    else
      jq -r 'select(.isSidechain | not) | (.message? | objects | .model?) | strings' \
        "$file" 2>/dev/null || true
    fi
    return 0
  fi
  return 1
}

# 현재 세션의 모델·effort (stdout). 찾지 못하면 비어 있는 상태로 1 을 반환한다. 칸마다 따로 한다(spec D5).
_session_launch_inherited() {  # <model|effort>
  local kind="$1"
  local sid="${CLAUDE_CODE_SESSION_ID:-}"
  [[ -n "$sid" ]] || return 1
  # 세션 ID 는 UUID 다. 경로 구분자·상위 참조가 섞였으면 글롭 밖을 가리키므로 거부한다.
  case "$sid" in
    */*|*'..'*) return 1 ;;
  esac

  # 프로젝트 슬러그를 cwd 에서 도출하지 않는다 — worktree 세션은 자체 프로젝트
  # 디렉터리(`…--worktrees-<slug>`)를 가져 cwd 기반 도출이 어긋난다. 세션 ID 가 UUID 라
  # 유일하므로 글롭으로 찾고, 유일하지 않으면(0건·2건 이상) 판정을 포기한다.
  local base="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"
  [[ -d "$base" ]] || return 1
  local f matches=()
  for f in "$base"/*/"$sid".jsonl; do
    [[ -f "$f" ]] && matches+=("$f")
  done
  [[ "${#matches[@]}" -eq 1 ]] || return 1

  local vals=() line
  while IFS= read -r line; do
    [[ -n "$line" ]] && vals+=("$line")
  done < <(_session_launch_transcript_values "${matches[0]}" "$kind")
  [[ "${#vals[@]}" -gt 0 ]] || return 1

  # 뒤에서부터 첫 번째 **유효한** 값. 모델은 별칭·고정 이름만(모든 세션에 1건씩 섞인 `<synthetic>` 탈락),
  # effort 는 Claude 고정 단계 5개만 받는다.
  local i v cls
  for (( i = ${#vals[@]} - 1; i >= 0; i-- )); do
    v="${vals[$i]}"
    if [[ "$kind" == "effort" ]]; then
      case "$v" in
        low|medium|high|xhigh|max) printf '%s\n' "$v"; return 0 ;;
      esac
    else
      cls="$(ms_classify claude model "$v")"
      case "$cls" in
        alias|pinned) printf '%s\n' "$v"; return 0 ;;
      esac
    fi
  done
  return 1
}

# 작업 세션의 모델·effort 선택 (spec D4·D8, model-select-to-config D7). 호출 셸에서 직접 부른다(명령 치환 안에서 부르면 전역이 사라진다).
#   채우는 전역: SL_MODEL·SL_EFFORT(넘길 값, 없으면 빈 값), SL_MODEL_LABEL·SL_EFFORT_LABEL(출처 표기),
#   SL_LINE(`다음 기동에 사용할 모델 — … · effort — … (출처: …)`, `promote: ` 접두 없음). 경고는 stderr, 항상 rc 0.
#   칸마다 순서: RD_SESSION_* > models.json session.claude > 부모 세션 상속 > 미지정.
#   `default`·무효 값·읽지 못한 파일 칸은 상속하지 않는다. 설정 루트는 호출 체크아웃(`project_root`) 이고 대상 worktree 가 아니다(D6).
#   `--agent <플래그 값>` 을 주면 실행 AI 도 정합니다(spec D1, ms_resolve_session_agent): SL_AGENT(claude|codex)와 SL_AGENT_LINE
#   (기본값 claude 면 빈 값)을 채우고, codex 면 모델·effort 는 session.codex 칸에서 옵니다. 값이 올바르지 않으면 rc 1 입니다.
#   인자 없이 부르면 지금과 같이 claude 만 다룹니다(SL_AGENT=claude).
session_launch_selection() {
  local root="${project_root:-$_MS_PROJECT_ROOT}" kind up st arg src val label
  SL_MODEL=""; SL_EFFORT=""; SL_MODEL_LABEL=""; SL_EFFORT_LABEL=""; SL_LINE=""; SL_AGENT="claude"; SL_AGENT_LINE=""
  if [[ "${1-}" == --agent ]]; then
    ms_resolve_session_agent "${2-}" "$root" || return 1
    SL_AGENT="$MS_SAG_AGENT"
    [[ "$MS_SAG_SRC" == default ]] || SL_AGENT_LINE="다음 기동에 사용할 실행 AI — $SL_AGENT (출처: $MS_SAG_SRC)"
    if [[ "$SL_AGENT" == codex ]]; then
      SL_MODEL="$MS_SAG_MODEL_ARG"; SL_EFFORT="$MS_SAG_EFFORT_ARG"
      SL_MODEL_LABEL="models.json"; SL_EFFORT_LABEL="models.json"
      [[ -n "$SL_MODEL" ]] || SL_MODEL_LABEL="미지정 — CLI 기본값"
      [[ -n "$SL_EFFORT" ]] || SL_EFFORT_LABEL="미지정 — CLI 기본값"
      SL_LINE="다음 기동에 사용할 모델 — ${SL_MODEL:-미지정} (출처: ${SL_MODEL_LABEL}) · effort — ${SL_EFFORT:-미지정} (출처: ${SL_EFFORT_LABEL})"
      return 0
    fi
  fi
  ms_resolve_session "$root"
  for kind in model effort; do
    if [[ "$kind" == "model" ]]; then up=MODEL; else up=EFFORT; fi
    eval "st=\$MS_SS_${up}_STATE; arg=\$MS_SS_${up}_ARG; src=\$MS_SS_${up}_SRC"
    val=""; label=""
    case "$st" in
      value)
        val="$arg"
        if [[ "$src" == env ]]; then label="RD_SESSION_${up}"; else label="models.json"; fi ;;
      default) label="default 지정 — CLI 기본값" ;;
      unset)
        # 상속 — 고정 ID 에도 경고를 내지 않는다.
        if val="$(_session_launch_inherited "$kind")" && [[ -n "$val" ]]; then label="현재 세션 상속"
        else val=""; label="미지정 — CLI 기본값"; fi ;;
      *) label="미지정 — CLI 기본값" ;;
    esac
    if [[ "$kind" == "model" ]]; then SL_MODEL="$val"; SL_MODEL_LABEL="$label"
    else SL_EFFORT="$val"; SL_EFFORT_LABEL="$label"; fi
  done

  # ---- 표시 한 줄 (D8)
  local mpart epart
  mpart="${SL_MODEL:-미지정} (출처: ${SL_MODEL_LABEL})"
  epart="${SL_EFFORT:-미지정} (출처: ${SL_EFFORT_LABEL})"
  SL_LINE="다음 기동에 사용할 모델 — ${mpart} · effort — ${epart}"
  return 0
}

# ---- 탭 닫기 판정·호출 세션 생존 (읽기 + 조건부 tab close) -----------------------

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

# 내부 헬퍼: 탭 에이전트 상태(`_session_launch_tab_agent_states` 의 ok 다음 줄들)로 닫아도 되는지 판정한다.
#   return 0 닫아도 됨(그 탭 에이전트 없음 포함) / 1 닫지 않음(사유 stdout 한 줄). 위에서부터 처음 맞는 사유를 낸다.
#   herdr 문서: idle·done 은 입력 대기, blocked 는 승인·질문 창, unknown 은 완료의 증거가 아니다.
_session_tab_states_verdict() {  # <states-file>
  local line st first=1 blocked=0 working=0 other=""
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ $first -eq 1 ]]; then first=0; continue; fi
    st="${line%%$'\t'*}"
    case "$st" in
      idle|done) ;;
      blocked) blocked=1 ;;
      working) working=1 ;;
      *) [[ -n "$other" ]] || other="${st:-상태값 없음}" ;;
    esac
  done < "$1"
  if [[ $blocked -eq 1 ]]; then printf '세션이 승인·질문 창을 띄움 — 탭을 닫지 않음\n'; return 1; fi
  if [[ $working -eq 1 ]]; then printf '세션이 작업 중 — 탭을 닫지 않음\n'; return 1; fi
  if [[ -n "$other" ]]; then printf '세션 상태를 판정하지 못함(%s) — 탭을 닫지 않음\n' "$other"; return 1; fi
  return 0
}

# 내부 헬퍼: `herdr pane read … --format ansi` 결과에서 Claude Code 입력 상자를 읽는다 (stdout: empty | typing | unknown).
#   경계: 맨 앞부터 `─` 만 있는 줄 가운데 가장 아래 줄(아래 경계)과 앞 표지(첫 `─` 앞 이스케이프)·길이가 같은 줄.
#     아래 경계의 앞 표지에 색 지정(ESC[38;)이 없으면 unknown. 경계가 정확히 둘이 아니면 unknown
#     (하나면 위 경계가 판독 범위 밖, 셋 이상이면 경계가 모호함).
#   입력줄: 첫 경계 바로 아랫줄이고 보이는 글이 `❯` + U+00A0 로 시작해야 한다. 아니면 unknown.
#   입력 영역(입력줄~둘째 경계 위)에서 흐린 글씨(ESC[2m … ESC[0m·ESC[22m, Claude Code 추천 입력어)·이스케이프·
#   앞뒤 공백(U+00A0 포함)을 뺀 글이 하나라도 남으면 typing, 없으면 empty.
#   근거: 2026-12-05 대기 세션 화면 실측 — 경계는 `ESC[0mESC[38;2;136;136;136m` + `─`×pane 너비 + `ESC[0m`,
#   입력줄은 `❯` 바로 뒤가 U+00A0, 추천 입력어는 `ESC[2m` 구간이다. 그 밖의 화면은 판정하지 않고 보류한다.
_session_launch_input_state() {  # <ansi-file>
  command -v python3 >/dev/null 2>&1 || { printf 'unknown\n'; return 0; }
  python3 -I - "$1" <<'PYEOF7'
import re, sys
CSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
DIM = re.compile(r"\x1b\[2m.*?(?:\x1b\[(?:0|22)m|$)")
def out(s):
    print(s)
    sys.exit(0)
try:
    with open(sys.argv[1], encoding="utf-8", errors="replace") as f:
        rows = [r.rstrip("\r") for r in f.read().split("\n")]
except Exception:
    out("unknown")
vis = [CSI.sub("", r) for r in rows]
cands = []
for i, v in enumerate(vis):
    t = v.rstrip()
    if t and t[0] == "\u2500" and set(t) == {"\u2500"}:
        raw = rows[i]
        cands.append((i, raw[:raw.find("\u2500")], len(t)))
if not cands:
    out("unknown")
_, mark, width = cands[-1]
if "\x1b[38;" not in mark:
    out("unknown")
borders = [i for i, m, w in cands if m == mark and w == width]
if len(borders) != 2:
    out("unknown")
top, bottom = borders
if top + 1 >= bottom or not vis[top + 1].startswith("\u276f\u00a0"):
    out("unknown")
for j in range(top + 1, bottom):
    raw = rows[j]
    if j == top + 1:
        raw = raw.split("\u276f", 1)[1]
    text = CSI.sub("", DIM.sub("", raw)).strip()
    if text:
        out("typing")
out("empty")
PYEOF7
}

# 내부 헬퍼: pane 의 입력 상자에 보내지 않은 글이 없는지 본다. return 0 빈 입력 / 1 닫지 않음(사유 stdout 한 줄).
_session_tab_input_check() {  # <pane-id>
  local pane="$1" f st
  if [[ -z "$pane" ]]; then printf '입력줄을 확인하지 못함 — 탭을 닫지 않음\n'; return 1; fi
  f="$(mktemp)" || { printf '입력줄을 확인하지 못함 — 탭을 닫지 않음\n'; return 1; }
  if ! _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$f" herdr pane read "$pane" --source visible --lines 20 --format ansi; then
    rm -f "$f"; printf '입력줄을 확인하지 못함 — 탭을 닫지 않음\n'; return 1
  fi
  st="$(_session_launch_input_state "$f")"
  rm -f "$f"
  case "$st" in
    empty)  return 0 ;;
    typing) printf '입력창에 보내지 않은 글이 있음 — 탭을 닫지 않음\n'; return 1 ;;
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

# 작업 탭을 닫아도 되는지 판정하고, 되면 닫는다 (change spec D7, task-list-close-idle-published-tab).
#   정리 규칙: 발행을 마친 작업의 탭은 pane 이 하나이고, 탭 안의 세션이 모두 입력 대기(herdr idle·done)이며,
#   입력창에 보내지 않은 글이 없을 때 닫는다. 그 밖(pane 여럿, 작업 중 working, 승인·질문 창 blocked,
#   보내지 않은 글, 판정 불가)에는 닫지 않는다. 판정은 닫기 직전에 한 번 더 하고, 닫기 바로 앞에서 탭 이름·pane 수와
#   입력 상자를 다시 본다.
#   전제: 「발행을 마친」 은 호출부가 확인한다 — tasks_list.sh 지연 정리가 색인 state=cleanup-pending 과
#   발행 증거(_tl_evidence_ok)를 확인한 뒤에만 부른다. 입력 대기 세션도 닫으므로 발행 전 작업에는 부르지 않는다.
#   return 0 닫음 / 1 닫지 않음(사유 stdout 한 줄) / 2 이미 없음
#   색인의 `launch-backend`·`launch-tab` 을 읽는다. 호출부는 `tasks_index_get` 을 source 해 둔다.
session_tab_close_if_ended() {  # <slug>
  local slug="$1" backend tab tg rc why panes pane
  if ! declare -F tasks_index_get >/dev/null 2>&1; then
    printf '색인 함수(tasks_index_get)를 불러오지 않음 — 탭을 닫지 않음\n'; return 1
  fi
  backend="$(tasks_index_get "$slug" launch-backend 2>/dev/null || true)"
  tab="$(tasks_index_get "$slug" launch-tab 2>/dev/null || true)"
  if [[ "$backend" == orca ]]; then
    # 채팅은 CLI 로 닫을 수 없고 터미널만 닫으면 화면 종류에 따라 동작이 갈린다(spec D7). " — " 앞까지만 목록에 보인다.
    printf 'Orca 사이드바의 %s 아래 에이전트는 직접 닫아 주십시오(채팅은 CLI 로 닫을 수 없습니다)\n' "$(_session_branch_label "$slug")"; return 1
  fi
  if [[ "$backend" == hc ]]; then source "$(dirname "${BASH_SOURCE[0]}")/../fr_do/_tab_close_hc.sh"; fr_do_tab_close_hc "$slug"; return $?; fi
  if [[ "$backend" != herdr ]]; then
    printf '백엔드가 herdr 가 아님 — 탭을 닫지 않음\n'; return 1
  fi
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

# 호출 세션이 살아 있는지 판정한다 (change spec D13).
#   return 0 생존 / 1 소실 / 2 판정 불가 (판정 불가는 소실로 보지 않는다)
session_caller_alive() {  # <backend> <id>
  local backend="$1" id="$2" out rc state kind
  [[ -n "$id" ]] || return 2
  out="$(mktemp)" || return 2
  case "$backend" in
    herdr)
      command -v herdr >/dev/null 2>&1 || { rm -f "$out"; return 2; }
      if ! _session_launch_agents_query pane_id "$out"; then rm -f "$out"; return 2; fi
      if grep -qxF -- "$id" "$out"; then rm -f "$out"; return 0; fi
      rm -f "$out"; return 1 ;;
    hc)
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
      esac ;;
    orca)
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
      return 1 ;;
    *) rm -f "$out"; return 2 ;;
  esac
}

# 내가 rd 가 Orca 로 띄운 자식 세션인지 판정한다(rc 0 자식 / 1 아님). Orca 는 기동 세션에 env 를 못 넘기므로
# 내 정체 값(터미널 handle, 채팅 structured-agent-session-<id>)이 색인 행의 launch-tab 과 같고 그 행의
# launch-backend 가 orca 인지 본다. 색인은 git common dir 공유라 같은 저장소의 모든 worktree 가 본다.
# 작업 색인과 light 줄기 기록을 모두 본다. 호출부(promote.sh·light_stream.sh)는 _tasks_index.sh 를 source 해 둔다.
session_is_orca_child() {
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
