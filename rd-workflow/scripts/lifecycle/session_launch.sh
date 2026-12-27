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
  # LC_ALL=C: macOS awk 는 en_US.UTF-8 에서 한글만 다른 경로를 == 로 같다고 해 다른 프로젝트의 신뢰 기록을 이 프로젝트 것으로 본다.
  _SL_TOML_PATHS="$(printf '%s\n' "$@")" LC_ALL=C awk -v mode="$mode" '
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

# 내가 rd 가 Orca 로 띄운 자식 세션인지 판정한다(rc 0 자식 / 1 아님). 본문은 session_backends/orca.sh 의 sb_orca_is_child 입니다.
# 호출부(promote.sh·light_stream.sh·watchd/session_env.sh)는 _tasks_index.sh 를 source 해 둡니다.
session_is_orca_child() {
  session_backend_has orca is_child && session_backend_call orca is_child
}

# 그 백엔드를 이 셸에서 실제로 호출할 수 있는지 (rc 0/1). herdr·hc·orca 외의 값은 쓸 수 없음입니다.
session_backend_usable() {  # <backend>
  session_backend_has "${1-}" usable && session_backend_call "$1" usable
}

# 백엔드별 동작 디스패치 (docs/guides/session-backends.md). 백엔드 하나의 동작은 `session_backends/<백엔드>.sh` 의
#   `sb_<백엔드>_<동작>` 함수입니다. 이 파일 끝에서 그 파일들을 source 합니다.
#   session_backend_has: 그 백엔드가 그 동작을 가졌으면 rc 0. herdr·hc·orca 외의 값은 1 입니다.
session_backend_has() {  # <backend> <동작>
  case "${1-}" in herdr|hc|orca) ;; *) return 1 ;; esac
  declare -F "sb_${1}_${2-}" >/dev/null 2>&1
}

#   session_backend_call: 그 함수를 부르고 stdout·stderr·종료 코드를 그대로 돌려줍니다.
#   동작이 없거나 모르는 백엔드면 stderr 한 줄과 rc 3 입니다.
session_backend_call() {  # <backend> <동작> [인자…]
  local _sb_b="${1-}" _sb_op="${2-}"
  if ! session_backend_has "$_sb_b" "$_sb_op"; then
    printf '%s 백엔드는 %s 을 지원하지 않습니다\n' "$_sb_b" "$_sb_op" >&2
    return 3
  fi
  shift 2
  "sb_${_sb_b}_${_sb_op}" "$@"
}

# 임시 파일 정리 — 세션 명령의 응답을 기다리다 끊겨도 임시 파일이 남지 않게 합니다.
#   임시 파일을 만드는 함수는 몸통을 하위 셸 `( … )` 로 쓰고 첫 줄에서 _sl_tmp_guard 를 부릅니다. 그 셸의 EXIT trap 이 지우므로
#   부른 셸의 trap 은 그대로이고, 돌아오는 갈래마다 지우지 않아도 됩니다. 부른 셸에 변수를 남겨야 하는 함수는 값을 stdout 으로
#   받아 옮깁니다(sb_herdr_handoff_deliver).
#   목록은 local 이 아닌 _SL_TMPS 에 둡니다 — 신호 trap 의 exit 때는 local 이 먼저 풀려 EXIT trap 이 읽지 못합니다.
#   INT 는 정리한 뒤 이 하위 셸에 다시 보내 INT 로 끝냅니다. bash 3.2 는 자식이 INT 로 끝나야 자기도 INT 로 끝나므로, 하위 셸이
#   exit 로 끝나면 부른 셸이 Ctrl-C 를 받고도 다음 줄로 넘어갈 수 있습니다. bash 3.2 에는 $BASHPID 가 없어 하위 셸의 pid 는
#   자식 sh 의 부모로 구합니다.
#   bash 3.2 는 앞에서 돌린 명령(sleep 등)이 막 끝난 순간에 온 INT 를 trap 이 있어도 버립니다(2026-12-27 실측: 기다림 고리에서 520회 중 6회).
#   그래서 기다릴 때는 sleep 을 바로 부르지 않고 _sl_nap 을 씁니다 — wait 로 기다리면 버리지 않습니다(520회 중 0회).
#   응답을 기다리는 함수는 _sl_tmp_orphan_exit 로 본 스크립트($$)가 살아 있는지도 봅니다. 본 스크립트가 끝났는데 하위 셸만 남아 다음
#   명령(Enter 전송 등)을 보내지 않게 합니다.
#   뒤에서 띄운 명령은 INT 를 무시하므로(job control 이 없는 셸의 `&`) 저절로 끝나지 않습니다. 띄운 뒤 pid 를 _SL_BG 에 두면 끊길 때 정리가 함께
#   끝냅니다. 남겨 두면 hc send 처럼 기다렸다가 글을 넣는 명령이 끊은 뒤에 글을 넣습니다.
#   _SL_GUARDED 는 정리를 건 하위 셸의 깊이($BASH_SUBSHELL)입니다. 그 안에서 다시 연 하위 셸은 trap 을 물려받지 않으므로 깊이가 다르면 정리가 없는 셸입니다.
#   trap 이 없는 셸의 wait 는 INT 를 받아도 129 로 돌아와 다음 줄로 갑니다(bash 3.2). _sl_nap 은 정리를 건 셸에서만 부릅니다.
_SL_TMPS=(); _SL_GUARDED=""; _SL_BG=""
_sl_nap() { sleep "$1" >/dev/null 2>&1 & wait "$!" 2>/dev/null; }  # <초>
# _SL_BG 의 명령이 아직 돌면 신호(기본 TERM)를 보냅니다. 이미 끝난 pid 는 남의 것일 수 있어 이 셸의 작업표에 있을 때만 보냅니다.
_sl_bg_stop() {  # [<신호>]
  local _p
  [[ -n "$_SL_BG" ]] || return 0
  for _p in $(jobs -pr); do
    if [[ "$_p" == "$_SL_BG" ]]; then kill "${1:--TERM}" "$_p" 2>/dev/null || true; fi
  done
  _SL_BG=""
}
_sl_tmp_orphan_exit() { [[ -z "$_SL_GUARDED" ]] || kill -0 "$$" 2>/dev/null || exit 130; }
_sl_tmp_guard() { _SL_TMPS=(); _SL_GUARDED="$BASH_SUBSHELL"; _SL_BG=""; trap '_sl_tmp_clean' EXIT; trap '_sl_tmp_on_int' INT; trap 'exit 143' TERM; trap 'exit 129' HUP; }
_sl_tmp_on_int() { _sl_tmp_clean; trap - EXIT INT; kill -INT "$(exec /bin/sh -c 'echo $PPID')"; }
_sl_tmp_clean() { _sl_bg_stop; [[ "${#_SL_TMPS[@]}" -eq 0 ]] || rm -rf "${_SL_TMPS[@]}" || true; }
# 임시 파일(-d 면 디렉터리)을 만들어 변수에 경로를 담고 정리 목록에 더합니다. 실패하면 rc 1.
_sl_tmp() {  # <변수> [-d]
  local _t
  _t="$(mktemp ${2:+"$2"})" || return 1
  _SL_TMPS+=("$_t"); printf -v "$1" '%s' "$_t"
}
# 되풀이하는 자리에서 방금 만든 임시 파일들(목록의 마지막 것들)을 바로 지웁니다.
_sl_tmp_drop() {  # <경로>...
  rm -f "$@"
  while [[ $# -gt 0 ]]; do unset "_SL_TMPS[$((${#_SL_TMPS[@]} - 1))]"; shift; done
}

# 내부 헬퍼: 이 머신에 `timeout` 명령이 없으므로 백그라운드 + 폴링으로 유한 시간을
# 강제한다. stdout 은 $2 파일에 남기고, 리턴 값은 명령의 종료 코드(타임아웃이면 124).
#   stderr 는 기본으로 버린다. herdr 는 오류 JSON(`{"error":{"code":..}}`)을 **stderr** 로
#   내므로(2026-10-29 실측), 코드가 필요한 호출부는 `RD_SL_ERRFILE=<파일>` 을 앞에 붙여 받는다.
#   정리(_sl_tmp_guard)를 걸지 않은 셸에서 부르면(예: compete send) 정리를 건 하위 셸에서 돌립니다 — 끊기면 명령을 끝내고 부른 셸도 멈추게 합니다.
_session_launch_run_with_timeout() {  # <timeout-secs> <outfile> <cmd...>
  if [[ "$_SL_GUARDED" != "$BASH_SUBSHELL" ]]; then
    ( _sl_tmp_guard; _session_launch_run_with_timeout "$@" ); return $?
  fi
  local timeout_secs="$1" outfile="$2"; shift 2
  _sl_tmp_orphan_exit
  : > "$outfile"
  ( "$@" >"$outfile" 2>"${RD_SL_ERRFILE:-/dev/null}" ) &
  _SL_BG=$!
  local pid="$_SL_BG" rc=0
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
    _sl_tmp_orphan_exit
    if (( i >= max_checks || SECONDS - start > timeout_secs )); then
      _sl_bg_stop -9
      wait "$pid" 2>/dev/null || true
      return 124
    fi
    if (( i < 20 )); then _sl_nap 0.05; else _sl_nap 0.2; fi
    i=$((i+1))
  done
  wait "$pid" || rc=$?
  _SL_BG=""
  return "$rc"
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

# 내부 헬퍼: hc 명령을 상한 안에서 부르고 응답 JSON 을 $2 파일에 둡니다.
#   hc 는 성공 응답을 stdout, 구조화 오류(`{"error":{"kind":..}}`)를 stderr 로 냅니다(2026-11-03 실측).
#   stdout 이 비었으면 stderr 를 응답으로 옮겨, 호출부가 한 파일에서 `error.kind` 를 읽게 합니다.
_session_launch_hc_call() (  # <timeout-secs> <outfile> <hc args...>
  _sl_tmp_guard
  local timeout_secs="$1" outfile="$2" errfile rc; shift 2
  _sl_tmp errfile || errfile=""
  RD_SL_ERRFILE="${errfile:-/dev/null}" _session_launch_run_with_timeout "$timeout_secs" "$outfile" hc "$@"
  rc=$?
  if [[ -n "$errfile" ]]; then
    [[ -s "$outfile" ]] || cat "$errfile" > "$outfile"
  fi
  return "$rc"
)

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
#   worktree 의 작업 상태가 `구현 대기` 면 `Worktree:` 줄 다음에 구현 세션 줄(spec·plan 경로)을 둡니다(`_session_handoff_impl`).
session_handoff_text() {  # <slug> <req> <worktree-path> [<handoff-file>] [<autopilot>]
  local _decision="" _autopilot="" _overview="" _impl=""
  _overview="$(_session_handoff_overview "$3" "${4:-}")"
  [[ -z "$_overview" ]] || _overview+=$'\n'
  if [[ -n "${4:-}" ]]; then
    printf -v _decision '확정 결정: %s — 먼저 읽고 시작하십시오. 그 파일의 %s 밖의 행동은 하지 않습니다.\n' "$4" "'해도 되는 행동'"
  fi
  if [[ "${5:-}" == "autopilot" ]]; then
    _autopilot="autopilot: 이 작업은 autopilot 으로 진행합니다. 작업 선택(§1)은 호출 세션이 마쳤습니다. rd-workflow/claude_skills/autopilot/SKILL.md 의 '## Autonomy Override' 와 '## Execution Rules' §2 이후를 읽고 따르십시오. 멈출 때(blocked·awaiting-user·사용자 인계)와 archive.sh 호출 직전에 bash rd-workflow/scripts/autopilot_driver.sh end 를 실행하십시오."$'\n'
  fi
  # light 줄기(브랜치 light/<slug>)에는 REQUEST 가 없다. 절차와 마감 명령을 대신 알린다. 기동과 재전달이 같은 문구를 얻도록 브랜치로 가린다.
  # standard 줄기(rd light start --tier standard)는 기록 한 장의 「Risk Tier」 로 가린다. 팀 저장소 작업의 바깥 worktree 에는 브랜치가 없다.
  local _br; _br="$(git -C "$3" symbolic-ref -q --short HEAD 2>/dev/null)" || _br=""
  if [[ ( -z "$_br" || "$_br" == light/* ) && -n "${4:-}" ]] && _session_handoff_in_wt "$3" "$4" && grep -qx -- '- 최종 등급: standard' "$4"; then
    printf '작업: %s\n개요: %s\n작업(FR): %s\nWorktree: %s\n기록: %s — 목표·완료 기준·결정이 들어 있습니다. 먼저 읽고 시작하십시오.\n이 작업은 standard 줄기입니다. 여기서 할지 새 줄기에서 할지 다시 묻지 마십시오. rd-workflow/docs/flows/LIGHT.md 의 「standard 줄기 체크리스트」 를 따라 이 worktree 에서 구현해 커밋하고 bash rd-workflow/scripts/rd light verify → review → finish 로 마감해 주십시오. REQUEST·CURRENT_TASK·발행 요청은 쓰지 않습니다.' \
      "$(sed -n '1s/^# *//p' "$4")" "$(LC_ALL=C awk '$0 == "## 목표" { f = 1; next } f && /^## / { exit } f && NF { sub(/^- */, ""); print; exit }' "$4")" "$1" "$3" "$4"
    return 0
  fi
  if [[ "$_br" == light/* ]]; then
    printf '%s작업(FR): %s\nWorktree: %s\n%s이 작업은 light 줄기입니다. 여기서 할지 새 줄기에서 할지 다시 묻지 마십시오. rd-workflow/docs/flows/LIGHT.md 의 「light 줄기 체크리스트」 를 따라 이 worktree 에서 진행하고 bash rd-workflow/scripts/rd light finish 로 마감해 주십시오.' "$_overview" "$1" "$3" "$_decision"
    return 0
  fi
  _impl="$(_session_handoff_impl "$3")"
  [[ -z "$_impl" ]] || _impl+=$'\n'
  printf '%s작업(FR): %s\nREQUEST: %s\nWorktree: %s\n%s%s%s이 작업을 이어서 진행해 주십시오.' "$_overview" "$1" "$2" "$3" "$_impl" "$_decision" "$_autopilot"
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

# 구현 세션 줄 — worktree 의 작업 상태가 `구현 대기`(spec/plan 리뷰 종결 뒤 구현 전)일 때만 냅니다.
#   /fr do 재기동(fr_do/relaunch.sh)으로 뜬 구현 세션의 첫 입력과 그 resolve-launch 재전달이 같은 줄을 얻습니다.
#   spec·plan 경로는 worktree CURRENT_TASK.md 의 `## Spec`·`## Plan` 절에서 HTML 주석을 걷은 첫 값이고, worktree 안 일반 파일일 때만 싣습니다.
#   읽는 파일은 모두 `_session_handoff_in_wt` 를 통과해야 합니다. 읽지 못해도 실패하지 않습니다(개요 줄과 같은 원칙).
_session_handoff_impl() {  # <worktree-path>
  local wt="${1:-}" ts st ct kind v f
  [[ -n "$wt" && -d "$wt" ]] || return 0
  ts="$wt/rd-workflow-workspace/.lifecycle/task-state"
  _session_handoff_in_wt "$wt" "$ts" || return 0
  st="$(awk -F'=' '$1=="status"{sub(/^[^=]+=/,""); print; exit}' "$ts" 2>/dev/null || true)"
  [[ "$st" == "구현 대기" ]] || return 0
  printf '구현 세션: spec/plan 리뷰를 마친 작업입니다(상태 구현 대기). spec·plan 을 다시 쓰거나 리뷰하지 말고 CURRENT_TASK.md 와 아래 spec·plan 을 읽고 구현부터 이어 가십시오.\n'
  ct="$wt/CURRENT_TASK.md"
  _session_handoff_in_wt "$wt" "$ct" || return 0
  for kind in Spec Plan; do
    # 주석을 먼저 걷은 뒤 절 제목을 판정합니다(_session_handoff_overview 의 REQUEST 목표와 같은 방법). 감싼 백틱과 목록 표시는 뗍니다.
    v="$(awk -v h="## $kind" '
      {
        s = $0; keep = ""
        while (1) {
          if (in_c) { p = index(s, "-->"); if (p == 0) break; s = substr(s, p + 3); in_c = 0 }
          p = index(s, "<!--"); if (p == 0) { keep = keep s; break }
          keep = keep substr(s, 1, p - 1); s = substr(s, p + 4); in_c = 1
        }
        if (keep ~ /^## /) { if (in_s) exit; sub(/[[:space:]]+$/, "", keep); in_s = (keep == h); next }
        if (!in_s) next
        sub(/^[[:space:]]+/, "", keep); sub(/^-[[:space:]]+/, "", keep); sub(/[[:space:]]+$/, "", keep)
        gsub(/`/, "", keep)
        if (keep != "") { print keep; exit }
      }' "$ct" 2>/dev/null || true)"
    [[ -n "$v" && "$v" != "-" ]] || continue
    case "$v" in /*) f="$v" ;; *) f="$wt/$v" ;; esac
    _session_handoff_in_wt "$wt" "$f" || continue
    printf '%s: %s\n' "$kind" "$v"
  done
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

# 내부 헬퍼: 기동 결과의 한 키(launch-reason·launch-handoff)를 기동 메타 파일에 한 줄로 덧붙입니다.
#   호출부 promote 가 마지막 줄을 읽어 색인 행의 같은 키로 옮깁니다. 색인 값에는 탭·개행을 넣을 수 없으므로 공백으로 바꿉니다.
_session_launch_meta_put() {  # <key> <value>
  [[ -n "${RD_LAUNCH_META_FILE:-}" ]] || return 0
  local t="${2//$'\t'/ }"; t="${t//$'\n'/ }"
  printf '%s=%s\n' "$1" "$t" >> "$RD_LAUNCH_META_FILE" 2>/dev/null || true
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
  session_backend_call "$backend" handoff_deliver "$slug" "$wt" "$req" "$mode" "$agent"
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
  session_backend_call "$backend" launch "$wt" "$slug" "$req" "$model" "$effort" "$agent"
  return 0
}

session_probe() {  # <slug> [worktree-path] [backend] → stdout: alive|dead|unknown
  local slug="$1" wt="${2:-}" backend="${3:-herdr}"

  if ! session_backend_usable "$backend"; then
    printf 'unknown\n'; return 0
  fi
  session_backend_call "$backend" probe "$slug" "$wt"
  return 0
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
session_observe_procs() (  # <outfile>
  _sl_tmp_guard
  local out="$1" d rc=0 line cur="" seen=" " pid cause="" pids
  : > "$out"
  _sl_tmp d -d || { printf 'unknown\tps 실행 실패\n'; return 0; }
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
  if [[ -n "$cause" ]]; then printf 'unknown\t%s\n' "$cause"; else printf 'ok\n'; fi
  return 0
)

# 이름 조회 관측 (터미널 herdr). stdout: `absent` | `alive<TAB>herdr 에이전트 <이름> 생존` | `unknown<TAB><원인>`.
#   본문은 session_backends/herdr.sh 의 sb_herdr_observe_name 입니다. session_ended_judge 는 이 이름으로 부릅니다.
session_observe_name() {  # <slug> <wt> <wt-physical>
  session_backend_call herdr observe_name "$@"
}

# Orca 갈래의 이름 조회 관측 — 옛 공개 이름입니다. 본문은 session_backends/orca.sh 의 sb_orca_observe_name 입니다.
session_observe_name_orca() {  # <slug> <wt> <wt-physical>
  session_backend_call orca observe_name "$@"
}

# hc 갈래의 이름 조회 관측 — 옛 공개 이름입니다. 본문은 session_backends/hc.sh 의 sb_hc_observe_name 입니다.
session_observe_name_hc() {  # <slug> <wt> <wt-physical>
  session_backend_call hc observe_name "$@"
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
    printf 'alive\tclaude·codex 프로세스 cwd 일치\n'; return 0
  fi
  case "$backend" in
    herdr) obs="$(session_observe_name "$slug" "$wt" "$wtp")" ;;
    hc|orca) obs="$(session_backend_call "$backend" observe_name "$slug" "$wt" "$wtp")"; ast="ok" ;;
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

# ---- 탭 닫기 판정 도우미 (터미널 herdr·herdr app 이 함께 씀) ----------------------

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
#   경계: 맨 앞과 끝이 `─` 인 줄 가운데, `─` 만 있는 가장 아래 줄(아래 경계)과 앞 표지(첫 `─` 앞 이스케이프)·
#     표시 너비(넓은 글자는 2칸)가 같은 줄. 위 경계에는 세션 제목(`claude -n`)이 `──── <제목> ─` 처럼 들 수 있다.
#     아래 경계의 앞 표지에 색 지정(ESC[38;)이 없으면 unknown. 경계가 정확히 둘이 아니거나 아래 경계가 둘째가 아니면
#     unknown (하나면 위 경계가 판독 범위 밖, 셋 이상이면 경계가 모호함).
#   입력줄: 첫 경계 바로 아랫줄이고 보이는 글이 `❯` + U+00A0 로 시작해야 한다. 아니면 unknown.
#   입력 영역(입력줄~둘째 경계 위)에서 흐린 글씨(ESC[2m … ESC[0m·ESC[22m, Claude Code 추천 입력어)·이스케이프·
#   앞뒤 공백(U+00A0 포함)을 뺀 글이 하나라도 남으면 typing, 없으면 empty.
#   근거: 2026-12-05 대기 세션 화면 실측 — 경계는 `ESC[0mESC[38;2;136;136;136m` + `─`×pane 너비 + `ESC[0m`,
#   입력줄은 `❯` 바로 뒤가 U+00A0, 추천 입력어는 `ESC[2m` 구간이다. 그 밖의 화면은 판정하지 않고 보류한다.
_session_launch_input_state() {  # <ansi-file>
  command -v python3 >/dev/null 2>&1 || { printf 'unknown\n'; return 0; }
  python3 -I - "$1" <<'PYEOF7'
import re, sys, unicodedata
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
def cells(t):
    return sum(2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in t)
cands = []
for i, v in enumerate(vis):
    t = v.rstrip()
    if t and t[0] == "\u2500" and t[-1] == "\u2500":
        raw = rows[i]
        cands.append((i, raw[:raw.find("\u2500")], cells(t), set(t) == {"\u2500"}))
pure = [c for c in cands if c[3]]
if not pure:
    out("unknown")
last, mark, width, _ = pure[-1]
if "\x1b[38;" not in mark:
    out("unknown")
borders = [i for i, m, w, _ in cands if m == mark and w == width]
if len(borders) != 2 or borders[1] != last:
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

# 내부 헬퍼: 같은 화면(`herdr pane read … --format ansi`)에 Claude Code 의 선택·승인 창이 떠 있는지 본다. rc 0 떠 있음 / 1 아님.
#   입력 상자 판독(_session_launch_input_state)이 unknown 일 때만 부른다 — 입력 상자가 보이면 창은 닫혀 있고, 대화 글에 같은
#   문구가 있어도 창으로 읽지 않기 위해서다. 표지: 하단 안내의 `Esc to cancel`(대소문자 무시, 좁은 탭에서는 낱말 사이 줄바꿈).
#   근거: herdr 의 claude 판정 규칙(~/.local/state/herdr/agent-detection/remote/claude.toml)이 질문 창(AskUserQuestion,
#   live_blocked_form)·승인 창(generic_permission_prompt)을 모두 이 안내로 가른다. herdr 가 그 창을 놓쳐 세션을 idle·done 으로
#   보고해도 탭 정리가 입력 대기로 오인하지 않게 한다(publish-tidy-retry-on-question-dialog).
_session_launch_dialog_shown() {  # <ansi-file>
  command -v python3 >/dev/null 2>&1 || return 1
  python3 -I - "$1" <<'PYEOF8'
import re, sys
CSI = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
try:
    with open(sys.argv[1], encoding="utf-8", errors="replace") as f:
        text = CSI.sub("", f.read())
except Exception:
    sys.exit(1)
sys.exit(0 if re.search(r"(?i)\besc\s+to\s+cancel\b", text) else 1)
PYEOF8
}

# 작업 탭을 닫아도 되는지 판정하고, 되면 닫는다 (change spec D7, task-list-close-idle-published-tab).
#   정리 규칙: 발행을 마친 작업의 탭은 pane 이 하나이고, 탭 안의 세션이 모두 입력 대기(herdr idle·done)이며,
#   입력창에 보내지 않은 글이 없을 때 닫는다. 그 밖(pane 여럿, 작업 중 working, 승인·질문 창 blocked,
#   보내지 않은 글, 판정 불가)에는 닫지 않는다. 판정은 닫기 직전에 한 번 더 하고, 닫기 바로 앞에서 탭 이름·pane 수와
#   입력 상자를 다시 본다.
#   전제: 「발행을 마친」 은 호출부가 확인한다 — tasks_list.sh 지연 정리가 색인 state=cleanup-pending 과
#   발행 증거(_tl_evidence_ok)를 확인한 뒤에만 부른다. 입력 대기 세션도 닫으므로 발행 전 작업에는 부르지 않는다.
#   예외는 /fr do 재기동(fr_do/relaunch.sh)이다 — 줄기의 전환 요청 보고와 작업 상태 `구현 대기` 를 확인한 뒤 설계 탭을 닫으려고 부른다.
#   return 0 닫음 / 1 닫지 않음(사유 stdout 한 줄) / 2 이미 없음
#   색인의 `launch-backend`·`launch-tab` 을 읽는다. 호출부는 `tasks_index_get` 을 source 해 둔다.
session_tab_close_if_ended() {  # <slug>
  local slug="$1" backend
  if ! declare -F tasks_index_get >/dev/null 2>&1; then
    printf '색인 함수(tasks_index_get)를 불러오지 않음 — 탭을 닫지 않음\n'; return 1
  fi
  backend="$(tasks_index_get "$slug" launch-backend 2>/dev/null || true)"
  # tab_close 동작이 없는 백엔드(빈 값·none 포함)는 닫지 않습니다. 문구는 herdr 만 닫던 때의 것을 그대로 둡니다.
  if ! session_backend_has "$backend" tab_close; then
    printf '백엔드가 herdr 가 아님 — 탭을 닫지 않음\n'; return 1
  fi
  session_backend_call "$backend" tab_close "$slug"
}

# 호출 세션이 살아 있는지 판정한다 (change spec D13).
#   return 0 생존 / 1 소실 / 2 판정 불가 (판정 불가는 소실로 보지 않는다)
session_caller_alive() {  # <backend> <id>
  local backend="$1" id="$2"
  [[ -n "$id" ]] || return 2
  session_backend_has "$backend" caller_alive || return 2
  session_backend_call "$backend" caller_alive "$id"
}

# 백엔드별 동작 파일을 읽습니다(있는 파일만). 그 파일들은 위의 공통 도우미를 부르기만 하므로 맨 끝에서 읽습니다.
_sl_backends_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/session_backends"
for _sl_backend in herdr hc orca; do
  if [[ -f "$_sl_backends_dir/$_sl_backend.sh" ]]; then source "$_sl_backends_dir/$_sl_backend.sh"; fi
done
unset _sl_backends_dir _sl_backend
