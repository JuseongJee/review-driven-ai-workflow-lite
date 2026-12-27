#!/usr/bin/env bash
# 워크플로 인프라(rd-workflow) self-test entrypoint.
# 본 프로젝트와 generated project 공통으로 rd-workflow 인프라가 정상인지 검증한다.
# 제품 코드 테스트(test.sh/lint.sh/typecheck.sh)와는 책임이 다르다.
#
# 사용법: bash rd-workflow/scripts/self_test.sh [그룹...|<테스트 파일>...|all|consumer]
#   인자 없음 / all — 모든 스텝 (동시 8 로 약 11분, 2026-12-20 이 맥 실측. 발행·lifecycle 시험이 가장 길다)
#   <그룹>...       — 그 그룹의 스텝만. 그룹: hooks review lifecycle publish skills build
#                     (publish 는 archive.sh·팀 PR·직접 PR 발행 경로 시험이다. lifecycle 에서 나눴다)
#                     (예: 리뷰 어댑터를 고쳤으면 `self_test.sh review`, 두 영역이면 나열)
#   <테스트 파일>... — 그 스텝만 (선택자). 테스트 파일 이름(`test_tasks_list.sh`)이나 검사 함수
#                     이름(`fr_relations_validate_check`). `.sh`·경로 앞부분은 있어도 없어도 된다.
#                     반복 검증(리뷰 턴 사이, FAIL 재확인)에 쓴다. 실행기(`bash`)·위치 인자와는 맞추지 않는다.
#                     맞지 않거나 consumer 모드로 모두 빠진 선택자가 있으면 FAIL 로 끝낸다. 그룹과 함께 주면 합집합이다.
#   consumer        — 소비 프로젝트에서 뜻이 있는 스텝만 (dev-only 정본 위생 검사 제외)
#   RD_SELFTEST_DRYRUN=1 — 실행하지 않고 실행 예정 스텝만 출력
#   RD_SELFTEST_VERBOSE=1 — 스텝 출력 전문을 화면에 낸다 (기본은 압축 출력)
#   RD_SELFTEST_JOBS=<수> — 동시에 돌릴 스텝 수 (1 = 직렬). 결과는 끝난 순서가 아니라 정의 순서로 낸다.
#                     실행 끝에 dry-run 예정 목록과 실제 실행 목록을 대조해 빠지거나 두 번 돈 스텝이 있으면 FAIL 이다.
#
# 출력 압축(기본): 화면에는 스텝 머리줄과 PASS·FAIL 줄만 낸다. 스텝의 stdout·stderr 전문은
#   실행마다 `<git-dir>/rd-selftest/run-<시각>-<pid>.log` 에 쓰고(하루 지나면 다음 실행이 지운다),
#   경로를 실행 첫머리와 끝에 낸다. FAIL 스텝은 실패 줄·마지막 20줄·로그 경로를 함께 낸다.
#   신호 전용 검사(_SELFTEST_SIGNAL_STEPS)는 PASS 여도 경고 건수와 첫 3줄을 낸다. AI 가 검증마다 수천 줄을 읽지 않게 하려는 것이다(2026-11-04 전수 출력 4,290줄).
#   git 디렉터리를 찾지 못하면 전문 출력으로 돌아간다.
#
# 환경 제약 건너뜀 표식: 테스트가 환경 제약(예: 샌드박스에서 ps 불가)으로 사례를 실행하지 않으면
#   stderr 에 `env-skip: <사례> — <사유>` 한 줄을 낸다. 줄 머리는 정확히 `env-skip: ` 이며 들여쓰기·접두를 붙이지 않는다.
#   건너뜀은 FAIL 이 아니다. run_step 이 PASS·FAIL 줄과 최종 요약에 건수·항목을 집계한다.
#
# 2026-09-03: 변경 파일과 스텝의 참조 관계를 추적해 자동 감축하던 smoke 엔진과, 아카이브
# 시점에 검증 통과 증명을 대조·강제하던 게이트를 걷어냈다. 엔진은 판정이 틀려 매번 전수로
# 떨어졌고, 엔진 자신을 검사하는 테스트가 4분을 더 먹었다. 어느 스텝을 돌릴지는 사람이 그룹으로
# 고른다 — 판정 로직이 없으니 틀릴 것도 없다.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 차단 가드의 테스트는 **실제 hook** 을 부르고 hook 은 자기 위치에서 project_root 를 도출하므로,
# 그냥 두면 검증이 저장소의 차단 감사 로그에 쓴다 (실측: hooks 한 번에 28줄). 그러면 로그가
# 테스트 잡음으로 채워져 「이 가드가 무엇을 막았나」를 볼 수 없다. 실행 동안 임시 경로로 돌린다.
# 자신이 만든 임시 파일만 종료 때 지웁니다 — 호출자가 넘긴 값과 /dev/null 폴백은 지우지 않습니다.
_SELFTEST_OWN_GBL=""
if [ -z "${RD_GUARD_BLOCK_LOG:-}" ]; then
  RD_GUARD_BLOCK_LOG="$(mktemp -t rd-guard-block-log.XXXXXX 2>/dev/null)" \
    && _SELFTEST_OWN_GBL=1 \
    || RD_GUARD_BLOCK_LOG="/dev/null"
  export RD_GUARD_BLOCK_LOG
fi
# 세션을 만드는 테스트는 init_review_pipeline.sh 의 낡은 Codex 모델 알림 경로로 Codex 홈(models_cache.json·config.toml)과
# 기록 파일(XDG_STATE_HOME)을 읽는다. 사용자 셸의 실제 값이 결과를 바꾸지 않게 빈 임시 폴더로 덮는다(호출자 값도 덮음).
# 만들지 못하면 읽을 수 없는 경로로 둔다. 자신이 만든 폴더만 종료 때 지운다.
_SELFTEST_OWN_CXD="$(mktemp -d -t rd-codex-iso.XXXXXX 2>/dev/null)" || _SELFTEST_OWN_CXD=""  # mktemp-scan: custom-handler
if [ -n "$_SELFTEST_OWN_CXD" ] && [ -d "$_SELFTEST_OWN_CXD" ]; then
  export CODEX_HOME="${_SELFTEST_OWN_CXD}/codex" XDG_STATE_HOME="${_SELFTEST_OWN_CXD}/state"
  export RD_WATCHD_HOME="${_SELFTEST_OWN_CXD}/watchd"
else
  _SELFTEST_OWN_CXD=""
  export CODEX_HOME="/dev/null/codex" XDG_STATE_HOME="/dev/null/state"
  export RD_WATCHD_HOME="/dev/null/watchd"
fi
# 임시 저장소의 git 자동 유지보수를 끈다. commit·push 뒤 백그라운드로 남는 git maintenance 의 repack 이 저장소 복사·삭제와
# 겹치면 시험이 거짓으로 실패한다(test_integration.sh 에서 재현). git init·clone 이 복사하는 저장소 틀에 설정을 넣어
# 저장소마다 자기 config 로 갖게 한다. GIT_CONFIG_GLOBAL 은 스스로 /dev/null 로 바꾸는 시험이 많고, GIT_CONFIG_COUNT 는
# 로컬 push 를 받는 bare 저장소에 전달되지 않는다. 틀의 나머지(hooks·info·description)는 git 기본 틀 그대로다.
# gc.auto=0 은 gc --auto 를 직접 부르는 옛 git 용이다.
_selftest_git_template() {
  local base="${_SELFTEST_OWN_CXD}/git-template" x
  [ -n "$_SELFTEST_OWN_CXD" ] && mkdir -p "$base/tpl" || return 1
  # 호출자가 저장소를 지정하는 환경 변수(GIT_DIR·GIT_COMMON_DIR 등)를 두었으면 git init 이 그 저장소의 config 를 고쳐 쓰므로 모두 푼다.
  ( vars="$(git rev-parse --local-env-vars)" && [ -n "$vars" ] || exit 1
    unset $vars GIT_TEMPLATE_DIR
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null git init -q --bare "$base/probe.git" ) 2>/dev/null || return 1
  for x in hooks info description; do
    [ ! -e "$base/probe.git/$x" ] || mv "$base/probe.git/$x" "$base/tpl/$x" || return 1
  done
  printf '[maintenance]\n\tauto = false\n[gc]\n\tauto = 0\n[receive]\n\tautogc = false\n' > "$base/tpl/config" || return 1
  export GIT_TEMPLATE_DIR="$base/tpl"
}
_selftest_git_template || echo "[self_test] 경고: 임시 저장소의 git 자동 유지보수를 끄지 못했습니다. 시험이 가끔 거짓으로 실패할 수 있습니다." >&2
# 감시 공유 데몬: 시험이 실제 사용자 데몬을 띄우거나 찌르지 않게 끈다. 데몬을 시험하는 watchd/test_watchd.sh 만
# 자기 안에서 이 값을 풀고 자기 임시 홈을 쓴다.
export RD_WATCHD_DISABLE=1
# run_step 의 stderr 감시 디렉터리 — 첫 실제 실행 스텝에서 한 번만 만들고 종료 때 지웁니다.
# 검사 함수의 임시 폴더(check.*)도 이 안에 만듭니다. 도중에 끊겨 함수 끝의 삭제에 닿지 못해도 종료 때 함께 지워집니다.
# `set -u` 하에서 trap 이 참조하므로 등록 전에 정의합니다.
_SELFTEST_WDIR=""
# 압축 출력의 실행 로그 경로. 비어 있으면 전문 출력이다. 값은 배너 직전에 정한다.
_SELFTEST_LOG=""
# FAIL 발췌·신호 경고가 가리키는 실행 로그. 병렬 실행의 스텝 하위 셸은 _SELFTEST_LOG 를 스텝별 파일로 바꾸므로
# 사람이 열 전체 로그 경로를 따로 둔다. 비어 있으면 _SELFTEST_LOG 다.
_SELFTEST_LOG_SHOWN=""
# 실행 상태 디렉터리(<git-dir>/rd-selftest). 병렬 실행의 시작 순서에 쓰는 스텝별 소요 시간 기록이 있다.
_SELFTEST_STATE_DIR=""
# 실행 시작 시각 — 끝에 전체 벽시계 시간을 낸다.
_SELFTEST_T0=$SECONDS
# 신호 전용 검사(경고를 stderr 로 내고 exit 0). 압축 출력에서도 경고 건수와 첫 3줄을 화면에 낸다.
_SELFTEST_SIGNAL_STEPS="skill_reference_existence_check fr_related_files_existence_check fr_index_detail_consistency_check root_settings_hook_registration_check"
# 진행 중 스텝의 stderr 수집 프로세스(tee) PID. 스텝 도중 self_test 가 끝나면 종료 때 회수합니다.
_SELFTEST_RPID=""
# 병렬 실행 중인 스텝 하위 셸(<큐 위치>:<PID>, 공백 구분).
_SELFTEST_PAR_LIVE=""
# macOS 기본 bash 3.2 는 set -e 와 EXIT trap 이 함께 있으면 미정의 변수로 죽을 때 종료 코드를 0 으로 둔다(trap 이 없으면 1).
#   그래서 끝까지 갔다는 표시(_SELFTEST_DONE) 없이 0 으로 끝나면 실패로 바꾼다. trap 을 건 뒤 0 으로 끝내는 자리는 먼저 이 표시를 세운다.
#   신호로 끝날 때도 trap 의 $? 가 0 일 수 있어 같은 안내가 나온다(신호의 종료 상태는 그대로다). 그래서 안내는 원인을 하나로 단정하지 않는다.
#   스텝을 돌리는 하위 셸은 이 trap 을 물려받지 않는다. 결과를 남기지 않고 죽은 하위 셸은 _selftest_par_emit 이 FAIL 로 센다.
_SELFTEST_DONE=0
# INT 로 멈추면 1. 정리를 마친 뒤 INT 로 죽어 부른 셸이 Ctrl-C 를 알게 한다.
_SELFTEST_GOT_INT=0
# 멈춤 신호를 받은 시험이 자기 정리(임시 폴더, 자식 프로세스)를 마치기를 기다리는 시한(초). 시험 가운데 자손을 10초까지 기다리는 것이 있다.
_SELFTEST_STOP_WAIT=20

# 프로세스 목록을 읽을 수 없으면(macOS 샌드박스는 ps 를 막는다) 1. 자손을 찾을 수 없으므로 스텝과 검사 함수가
#   부르는 bash 를 아래 함수로 감싸, 시험이 자기 PID 를 파일에 적고 시작하게 한다. 끝나면 비운다 — 끝난 PID 에 신호를 보내지 않는다.
if ! ps -o pid= -p $$ >/dev/null 2>&1; then
  bash() {
    local f rc=0
    [[ -n "$_SELFTEST_WDIR" ]] || { command bash "$@"; return $?; }
    f="${_SELFTEST_WDIR}/${STEP_INDEX}.${BASH_SUBSHELL}.${RANDOM}.pid"
    command bash -c 'echo $$ > "$1"; shift; exec bash "$@"' _ "$f" "$@" || rc=$?
    : > "$f"
    return "$rc"
  }
fi

# ps 스냅샷($1)에서 프로세스 $2(공백 구분)의 자손을 부모부터 한 줄에 하나씩 `<PID>|<시작 시각>|<명령>` 으로 낸다. 좀비는 뺀다.
_selftest_descendants() {
  printf '%s\n' "$1" | awk -v roots="$2" '
    { pid = $1; if ($3 ~ /^Z/) next
      id[pid] = pid "|" $4 "_" $5 "_" $6 "_" $7 "_" $8 "|" $9; kids[$2] = kids[$2] " " pid }
    END { n = split(roots, q, " ")
      for (i = 1; i <= n; i++) { m = split(kids[q[i]], c, " "); for (j = 1; j <= m; j++) { q[++n] = c[j]; print id[c[j]] } } }'
}
_selftest_ps() { LC_ALL=C ps -A -o pid=,ppid=,stat=,lstart=,comm= 2>/dev/null || true; }

# 스텝을 돌리던 중에 끝날 때 시험 본체와 그 자손까지 끝낸다. 하위 셸만 끝내면 시험이 고아로 남아 끝까지 돈다.
# 자기 프로세스에서 부모 관계로 찾은 PID 만 다룬다. 프로세스 그룹은 부른 쪽과 같아 그룹째 끝내지 않는다.
# TERM 을 먼저 보내 시험이 자기 정리를 하게 하고, 시한 뒤에도 남은 것만 KILL 한다. 기다리는 동안 PID 가 재사용될 수
# 있으므로 시작 시각까지 같은 것만 같은 프로세스로 본다.
_selftest_stop_steps() {
  local snap ids x left pids t0=$SECONDS
  snap="$(_selftest_ps)"
  ids="$(_selftest_descendants "$snap" "$$")" || ids=""
  if [[ -z "$ids" ]]; then
    _selftest_stop_steps_no_ps
    return 0
  fi
  echo "[self_test] 멈춥니다. 돌던 시험이 정리를 마치기를 최대 ${_SELFTEST_STOP_WAIT}초 기다립니다." >&2 2>/dev/null || true
  _SELFTEST_RPID=""  # 수집기도 아래에서 함께 끝낸다. 기다린 뒤에는 PID 가 재사용됐을 수 있어 다시 신호를 보내지 않는다.
  disown -a 2>/dev/null || true  # 하위 셸마다 bash 가 내는 「Terminated」 줄을 막는다
  # 부모부터 보낸다 — 자식이 먼저 죽으면 부모 시험이 다음 사례를 시작한다. 수집기(tee)는 시험이 끝나면 스스로 끝난다.
  # 먼저 끝내면 정리 중인 시험이 stderr 에 쓰다가 죽는다.
  while IFS= read -r x; do
    case "$x" in *"|tee"|*"/tee") ;; *) kill -TERM "${x%%|*}" 2>/dev/null || true ;; esac
  done <<< "$ids"
  while :; do
    snap="$(_selftest_ps)"
    # 처음 본 것 가운데 아직 살아 있는 것. 부모가 먼저 끝나면 부모 관계가 끊기므로 PID 와 시작 시각으로 찾는다.
    left="$(printf '%s\n--\n%s\n' "$ids" "$snap" | awk '
      !body { if ($0 == "--") body = 1; else { split($0, f, "|"); want[f[1] "|" f[2]] = 1 }; next }
      $3 !~ /^Z/ && (($1 "|" $4 "_" $5 "_" $6 "_" $7 "_" $8) in want) { print $1 }')" || left=""
    [[ -n "$left" ]] || return 0
    (( SECONDS - t0 < _SELFTEST_STOP_WAIT )) || break
    sleep 0.2
  done
  pids="$left $(_selftest_descendants "$snap" "${left//$'\n'/ }" | cut -d'|' -f1)"
  echo "[self_test] ${_SELFTEST_STOP_WAIT}초 안에 끝나지 않은 프로세스를 강제로 끝냅니다(임시 폴더가 남을 수 있습니다): ${pids//$'\n'/ }" >&2 2>/dev/null || true
  for x in $pids; do kill -KILL "$x" 2>/dev/null || true; done
  return 0
}

# ps 를 쓸 수 없을 때: 적어 둔 시험 본체에만 신호를 보낸다. 시험이 띄운 자식은 찾을 수 없어 그 사실을 알린다.
_selftest_stop_steps_no_ps() {
  local x pids="" left t0=$SECONDS
  for x in ${_SELFTEST_PAR_LIVE:-}; do kill "${x#*:}" 2>/dev/null || true; done
  _SELFTEST_RPID=""  # 수집기는 시험이 끝나면 스스로 끝난다
  disown -a 2>/dev/null || true
  if [[ -n "$_SELFTEST_WDIR" ]]; then
    for x in "$_SELFTEST_WDIR"/*.pid; do [[ ! -s "$x" ]] || pids="$pids $(< "$x")"; done
  fi
  echo "[self_test] 멈춥니다. 돌던 시험이 정리를 마치기를 최대 ${_SELFTEST_STOP_WAIT}초 기다립니다. 프로세스 목록을 읽을 수 없는 환경이라 시험이 띄운 자식 프로세스는 남을 수 있습니다." >&2 2>/dev/null || true
  for x in $pids; do kill -TERM "$x" 2>/dev/null || true; done
  while :; do
    left=""
    for x in $pids; do ! kill -0 "$x" 2>/dev/null || left="$left $x"; done
    pids="$left"
    [[ -n "$pids" ]] || return 0
    (( SECONDS - t0 < _SELFTEST_STOP_WAIT )) || break
    sleep 0.2
  done
  echo "[self_test] ${_SELFTEST_STOP_WAIT}초 안에 끝나지 않은 프로세스를 강제로 끝냅니다(임시 폴더가 남을 수 있습니다):${pids}" >&2 2>/dev/null || true
  for x in $pids; do kill -KILL "$x" 2>/dev/null || true; done
}

_selftest_on_exit() {
  local rc=$?
  # 스텝 도중에 끝나면 두 값 가운데 하나가 남아 있다(정상 종료 때는 모두 회수돼 비어 있다).
  if [[ -n "${_SELFTEST_PAR_LIVE:-}${_SELFTEST_RPID:-}" ]]; then
    # 정리 도중의 두 번째 신호나 닫힌 화면(PIPE) 때문에 시험을 남기고 죽지 않게 한다.
    trap '' INT TERM HUP PIPE
    exec 8>&- 9>&-  # 이 셸이 쥔 stderr 파이프의 쓰기 끝. 닫아야 수집기가 끝난다.
    _selftest_stop_steps
  fi
  [[ "${_SELFTEST_OWN_GBL:-}" == 1 ]] && rm -f "$RD_GUARD_BLOCK_LOG"
  [[ -n "${_SELFTEST_OWN_CXD:-}" ]] && rm -rf "$_SELFTEST_OWN_CXD"
  if [[ -n "${_SELFTEST_RPID:-}" ]]; then
    kill "$_SELFTEST_RPID" 2>/dev/null || true
    wait "$_SELFTEST_RPID" 2>/dev/null || true
  fi
  [[ -n "${_SELFTEST_WDIR:-}" ]] && { rm -rf "$_SELFTEST_WDIR" || true; }  # 남은 프로세스가 쓰는 중이라 실패해도 아래 종료 처리를 한다
  if [[ "$_SELFTEST_GOT_INT" -eq 1 ]]; then trap - EXIT INT; kill -INT $$; fi
  if [[ "$rc" -eq 0 && "$_SELFTEST_DONE" -eq 0 ]]; then echo "[self_test] 중간에 멈췄습니다(위에 오류가 있으면 그 오류, 없으면 종료 신호 때문입니다). 시험을 통과한 것이 아닙니다." >&2; exit 1; fi
  return 0
}
trap _selftest_on_exit EXIT
# bash 는 기다리던 자식이 INT 로 죽지 않으면 자기가 받은 INT 를 버린다. 그래서 INT 만 따로 받는다(직렬 실행은 돌던 스텝이 끝난 뒤 멈춘다).
# TERM·HUP 에는 trap 을 걸지 않는다 — 걸면 직렬 실행에서 돌던 스텝이 끝날 때까지 신호가 미뤄진다. EXIT trap 만으로 바로 정리한다.
trap '_SELFTEST_GOT_INT=1; exit 130' INT
SELFTEST_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

SELFTEST_GROUPS_ALL="hooks review lifecycle publish skills build"
SELFTEST_MODE="all"          # all | consumer
SELFTEST_GROUPS=""           # 빈 값 = 모든 그룹
# 선택자 — 정규화한 이름(경로 앞부분·`.sh` 제거)을 공백으로 잇는다. 맞은 선택자는 SELFTEST_SEL_MATCHED 에 모은다.
SELFTEST_SELECTORS=""
SELFTEST_SEL_MATCHED=""
# 청중 필터를 지나 실제로 실행(또는 dry-run 예정)된 스텝에 맞은 선택자. MATCHED 에만 있고 여기 없으면
# 고른 스텝이 모두 청중(consumer 모드)으로 빠진 것이다.
SELFTEST_SEL_RAN=""
_SEL_HIT=""
# 실행 중인 스텝이 선택적 검사를 건너뛴 사유. run_step 이 스텝마다 비운다.
_SELFTEST_OPT_SKIP=""
# 실행 중인 스텝을 선택자가 골랐으면 1. 선택적 검사의 건너뜀(_selftest_skip_optional)이 이 값을 본다.
_SELFTEST_STEP_PICKED=0

# 선택적 검사(dev repo 전용)가 대상 파일이 없을 때 부른다. 그룹 실행에서는 종전처럼
# 건너뜀을 알리고 성공으로 끝낸다. 선택자로 명시한 스텝이면 사용자가 그 검사를 요청한 것이므로
# 이름과 사유를 알리고 실패로 끝낸다 — 실행하지 않은 검사를 PASS 로 보이지 않게 한다.
# 사용법: _selftest_skip_optional "<사유>"
_selftest_skip_optional() {
  echo "  (skip: $1)"
  # 압축 출력은 위 줄을 로그로 보내므로 run_step 이 결과 줄에 사유를 붙이도록 남긴다.
  _SELFTEST_OPT_SKIP="$1"
  if [[ "${_SELFTEST_STEP_PICKED:-0}" == 1 ]]; then
    echo "  선택한 스텝을 이 설치본에서 실행할 수 없습니다: $1" >&2
    return 1
  fi
  return 0
}
selftest_usage_exit() {
  echo "  사용법: bash rd-workflow/scripts/self_test.sh [그룹...|<테스트 파일>...|all|consumer]" >&2
  echo "    그룹: ${SELFTEST_GROUPS_ALL}" >&2
  echo "    테스트 파일 — 그 스텝만 (예: test_tasks_list.sh, fr_relations_validate_check)" >&2
  echo "    consumer — 소비 프로젝트에서 뜻이 있는 스텝만 (dev-only 제외)" >&2
  echo "  dry-run: RD_SELFTEST_DRYRUN=1   동시 실행 수: RD_SELFTEST_JOBS=<수> (1 = 직렬)" >&2
  exit 1
}
for _arg in "$@"; do
  case "$_arg" in
    all|full) ;;
    consumer) SELFTEST_MODE="consumer" ;;
    hooks|review|lifecycle|publish|skills|build) SELFTEST_GROUPS="${SELFTEST_GROUPS} ${_arg}" ;;
    -*|'') echo "[self_test] 알 수 없는 인자입니다: $_arg" >&2; selftest_usage_exit ;;
    *)
      _sel="${_arg##*/}"; _sel="${_sel%.sh}"
      case "$_sel" in
        ''|*[!A-Za-z0-9_.-]*) echo "[self_test] 선택자로 쓸 수 없는 인자입니다: $_arg" >&2; selftest_usage_exit ;;
      esac
      SELFTEST_SELECTORS="${SELFTEST_SELECTORS} ${_sel}" ;;
  esac
done

# 동시 실행 수 — RD_SELFTEST_JOBS(1 이면 직렬, 지금까지의 실행 방식). 기본값은 이 맥에서 잰 값과 코어 수 중
# 작은 쪽이다(docs/dev/self-test-selectors.md 「병렬 실행」).
_SELFTEST_JOBS_DEFAULT=8
_selftest_ncpu="$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 1)"
case "$_selftest_ncpu" in ''|*[!0-9]*) _selftest_ncpu=1 ;; esac
(( _selftest_ncpu < _SELFTEST_JOBS_DEFAULT )) && _SELFTEST_JOBS_DEFAULT="$_selftest_ncpu"
_SELFTEST_JOBS="${RD_SELFTEST_JOBS:-$_SELFTEST_JOBS_DEFAULT}"
case "$_SELFTEST_JOBS" in
  ''|*[!0-9]*|0) echo "[self_test] RD_SELFTEST_JOBS 는 1 이상의 정수여야 합니다: '${RD_SELFTEST_JOBS:-}'" >&2; selftest_usage_exit ;;
esac
# 실행 끝의 대조가 같은 인자로 dry-run 예정 목록을 다시 구한다.
_SELFTEST_SELF="${BASH_SOURCE[0]}"
_SELFTEST_ARGS=("$@")

# 스텝이 선택자에 맞는지 본다. 맞으면 0 을 돌려주고, 맞은 선택자를 SELFTEST_SEL_MATCHED 와 _SEL_HIT 에 더한다.
# 판정은 정확한 이름 일치뿐이다 — 명령 인자 중 `.sh` 파일의 이름, 첫 명령 단어가 `bash` 가 아니면 그
# 단어(검사 함수), 설명의 괄호 안 이름. 실행기(`bash`)·위치 인자(`_`) 같은 그 밖의 명령 토큰과는
# 맞추지 않는다. 변경 파일로 스텝을 추론하지 않는다(2026-09-03 에 걷어낸 smoke 엔진과 다른 점).
# 사용법: _selftest_step_selected "<설명>" <명령...>
_selftest_step_selected() {
  local desc="$1" sel a b hit=1
  shift
  _SEL_HIT=""
  for sel in $SELFTEST_SELECTORS; do
    case "$desc" in
      *"(${sel}.sh)"*|*"(${sel}.sh "*|*"(${sel})"*) ;;
      *)
        b=""
        if [[ "${1-}" != bash && "${1-}" == "$sel" ]]; then
          b="$sel"
        else
          for a in "$@"; do
            [[ "${a##*/}" == "${sel}.sh" ]] && { b="$sel"; break; }
          done
        fi
        [[ -n "$b" ]] || continue
        ;;
    esac
    hit=0
    _SEL_HIT="${_SEL_HIT} ${sel}"
    case " ${SELFTEST_SEL_MATCHED} " in
      *" ${sel} "*) ;;
      *) SELFTEST_SEL_MATCHED="${SELFTEST_SEL_MATCHED} ${sel}" ;;
    esac
  done
  return "$hit"
}

FAIL=0
STEP_INDEX=0
STEP_NAMES=()
STEP_DURATIONS=()
# 환경 제약으로 건너뛴 사례(`[스텝 설명] 사례 — 사유`). 최종 판정 직전에 출력한다.
ENV_SKIPPED=()
AUDIENCE_EXCLUDED=()
GROUP_EXCLUDED=()

# 사용법: run_step <그룹> <consumer|dev-only> "<설명>" <명령...>
#
# 그룹은 사람이 실행 범위를 고르는 단위다 (hooks review lifecycle publish skills build).
# 예약 그룹 `always` 는 어느 그룹을 골라도 도는 스텝이다 (mktemp 가드 대조 — 2026-10-22
# selftest-false-fail-cleanup: 테스트 파일을 고친 작업이 자기 그룹만 돌려 자기가 넣은
# 위반을 못 보던 재발 경로를 막는다).
# 청중은 필수 인자다. 기본값을 두지 않는 이유 — `consumer` 기본값은 현상 유지라
# 다음에 추가되는 정본 위생 검사가 또 소비처의 아카이브를 막고, `dev-only` 기본값은 새
# 검사가 조용히 소비처 검증에서 빠진다. 필수 인자는 두 실패를 동시에 피한다.
run_step() {
  local group="${1-}" audience="${2-}" desc
  case " ${SELFTEST_GROUPS_ALL} always " in
    *" ${group} "*) shift ;;
    *)
      STEP_INDEX=$((STEP_INDEX + 1))
      echo ""
      echo "== 스텝 ${STEP_INDEX}: 그룹 선언 오류 =="
      echo "  -> FAIL: 그룹이 없거나 허용값이 아닙니다: '${group}' (${SELFTEST_GROUPS_ALL} always 중 하나여야 합니다)" >&2
      FAIL=1
      return 0
      ;;
  esac
  case "$audience" in
    consumer|dev-only) shift ;;
    *)
      # 조용한 skip 이 아니라 FAIL 이다. skip 하면 청중을 빠뜨린 스텝이 검증에서
      # 사라지면서 rc 는 0 이 되어, 필수화 자체가 무력해진다.
      STEP_INDEX=$((STEP_INDEX + 1))
      echo ""
      echo "== 스텝 ${STEP_INDEX}: 청중 선언 오류 =="
      echo "  -> FAIL: 청중이 없거나 허용값이 아닙니다: '${audience}' (consumer|dev-only 중 하나여야 합니다)" >&2
      FAIL=1
      return 0
      ;;
  esac
  desc="${1-}"; shift
  STEP_INDEX=$((STEP_INDEX + 1))
  # 선택자 판정은 청중 필터보다 먼저 한다 — consumer 모드가 뺀 스텝을 고른 선택자를
  # 「맞지 않음」 으로 오보하지 않게 한다(뺀 사실은 청중 제외 요약이 알린다).
  local _picked=1
  if [[ -n "$SELFTEST_SELECTORS" ]] && _selftest_step_selected "$desc" "$@"; then _picked=0; fi
  # 청중 필터 — `consumer` 모드는 정본 위생 검사(dev-only)를 실행하지 않는다.
  if [[ "$SELFTEST_MODE" == "consumer" && "$audience" == "dev-only" ]]; then
    AUDIENCE_EXCLUDED+=("${STEP_INDEX}. ${desc}")
    return 0
  fi
  if [[ "$_picked" -eq 0 ]]; then
    local _s
    for _s in $_SEL_HIT; do
      case " ${SELFTEST_SEL_RAN} " in *" ${_s} "*) ;; *) SELFTEST_SEL_RAN="${SELFTEST_SEL_RAN} ${_s}" ;; esac
    done
  fi
  # 그룹·선택자 필터 — 지정된 그룹이나 선택자가 있으면 어느 쪽에도 들지 않는 스텝은 건너뛰고 기록한다.
  # `always` 는 예약 그룹이다 — 사용자 인자로 받지 않고(인자 파서에 없음), 어느 그룹·선택자를
  # 골라도 통과한다. 청중 필터는 위에서 이미 적용했으므로 `consumer` 모드의 dev-only 는 그대로 빠진다.
  if [[ ( -n "$SELFTEST_GROUPS" || -n "$SELFTEST_SELECTORS" ) && "$group" != always && "$_picked" -ne 0 ]]; then
    case " ${SELFTEST_GROUPS} " in
      *" ${group} "*) ;;
      *) GROUP_EXCLUDED+=("${STEP_INDEX}. [${group}] ${desc}"); return 0 ;;
    esac
  fi
  # dry-run 은 실행하지 않고 실행 예정으로만 기록합니다.
  if [[ -n "${RD_SELFTEST_DRYRUN:-}" ]]; then
    STEP_NAMES+=("$desc")
    STEP_DURATIONS+=(0)
    return 0
  fi
  # 병렬 실행(RD_SELFTEST_JOBS > 1)은 여기서 실행하지 않고 큐에 넣는다. 모든 스텝을 등록한 뒤
  # _selftest_par_run_all 이 실행하고, 결과는 정의 순서로 화면에 낸다.
  if [[ "$_SELFTEST_JOBS" -gt 1 ]]; then
    _selftest_par_enqueue "$desc" "$_picked" "$@"
    return 0
  fi
  _selftest_run_now "$desc" "$_picked" "$@"
}

# 스텝 하나를 현재 셸에서 실행하고 PASS·FAIL 줄을 낸다. 직렬 실행은 run_step 이, 병렬 실행은 스텝별
# 하위 셸(_selftest_par_child)이 부른다. 사용법: _selftest_run_now "<설명>" <선택자로 골랐으면 0> <명령...>
_selftest_run_now() {
  local desc="$1" _picked="$2"
  shift 2
  local _t0=$SECONDS elapsed rc _errf _w _hit _fifo _openf _rpid _trc _nskip _line _skipnote _off=0 _sigwarn
  echo ""
  echo "== ${desc} =="
  if [[ -n "$_SELFTEST_LOG" ]]; then
    _off="$(wc -c < "$_SELFTEST_LOG" 2>/dev/null || echo 0)"; _off="${_off//[!0-9]/}"; _off="${_off:-0}"
    printf '\n== %s ==\n' "$desc" >> "$_SELFTEST_LOG"
  fi
  # 미정의 헬퍼를 호출한 테스트 스크립트는 FAIL 변수 누적으로 판정해 rc 0 으로 끝날 수 있다.
  # 그때도 bash 는 stderr 에 `...: command not found` 를 남기므로, stderr 를 원래 채널로 흘리면서
  # 사본을 받아 종료 후 그 줄을 찾는다. 대상은 전역 변수를 바꾸는 함수일 수 있어 파이프 좌변(서브셸)
  # 이 아니라 현재 셸에서 실행한다. 사본 수집은 이름 있는 파이프(FIFO)와 tee 로 한다 — 출력 쪽
  # 프로세스 치환 `2> >(…)` 은 리뷰어 샌드박스가 막는다(입력 쪽 치환은 동작). 수집기 PID 는 곧
  # tee 의 PID 이고(exec), 스텝 끝에 kill -0 으로 종료를 확인한 뒤 wait 로 회수한다. rc 는 기존
  # if 문맥 그대로 받는다. 감시 디렉터리는 실행당 1회 만들고(스텝마다 mktemp·rm 하지 않음),
  # 스텝 파일은 STEP_INDEX 로 구분한다.
  if [[ -z "$_SELFTEST_WDIR" ]]; then
    _SELFTEST_WDIR="$(mktemp -d)" || { _SELFTEST_WDIR=""; echo "  -> FAIL: 스텝 stderr 감시용 임시 디렉터리를 만들 수 없습니다: ${desc}" >&2; FAIL=1; return; }
  fi
  # 실제 실행 기록 — 실행 끝의 대조(_selftest_manifest_check)가 dry-run 예정 목록과 맞춘다.
  printf '%s\t%s\n' "$STEP_INDEX" "$desc" >> "${_SELFTEST_WDIR}/ran.list"
  _errf="${_SELFTEST_WDIR}/${STEP_INDEX}.stderr"
  _fifo="${_SELFTEST_WDIR}/${STEP_INDEX}.fifo"
  _openf="${_SELFTEST_WDIR}/${STEP_INDEX}.open"
  : > "$_errf"
  # 1. 준비 — 부모가 읽기·쓰기 겸용(fd 9)으로 먼저 열어 두면 열기가 막히지 않는다.
  if ! { mkfifo "$_fifo" && exec 9<>"$_fifo"; } 2>/dev/null; then
    echo "  -> FAIL: 스텝 stderr 감시용 파이프를 준비할 수 없습니다: ${desc}" >&2
    exec 9>&-
    rm -f "$_fifo"
    FAIL=1
    STEP_NAMES+=("$desc")
    STEP_DURATIONS+=($((SECONDS - _t0)))
    return 0
  fi
  # 2. 수집기 — 파이프를 연 뒤 표식을 남기고 tee 로 자신을 바꾼다.
  if [[ -n "$_SELFTEST_LOG" ]]; then
    { exec 9>&- 0<"$_fifo"; : > "$_openf"; exec tee -a "$_errf" >> "$_SELFTEST_LOG"; } &
  else
    { exec 9>&- 0<"$_fifo"; : > "$_openf"; exec tee -a "$_errf" >&2; } &
  fi
  _rpid=$!
  _SELFTEST_RPID=$_rpid
  # 3. 연결 확인 — 최대 2초.
  _w=0
  while [[ ! -e "$_openf" && $_w -lt 40 ]] && kill -0 "$_rpid" 2>/dev/null; do
    sleep 0.05
    _w=$((_w + 1))
  done
  if [[ ! -e "$_openf" ]]; then
    exec 9>&-
    kill "$_rpid" 2>/dev/null || true
    wait "$_rpid" 2>/dev/null || true
    _SELFTEST_RPID=""
    rm -f "$_fifo" "$_openf"
    echo "  -> FAIL: 스텝 stderr 수집 프로세스가 시작·연결되지 않았습니다(스텝 미실행): ${desc}" >&2
    FAIL=1
    STEP_NAMES+=("$desc")
    STEP_DURATIONS+=($((SECONDS - _t0)))
    return 0
  fi
  # 4. 쓰기 끝(fd 8)을 부모가 열고 겸용 끝(fd 9)을 닫는다 — 읽는 쪽은 tee 하나만 남는다.
  exec 8>"$_fifo"
  exec 9>&-
  # 5. 실행 — 스텝 동안만 PIPE 처리기를 건다(tee 가 죽은 뒤 함수 스텝의 쓰기가 self_test 를 끝내지 않게).
  trap ':' PIPE
  [[ "$_picked" -eq 0 ]] && _SELFTEST_STEP_PICKED=1 || _SELFTEST_STEP_PICKED=0
  _SELFTEST_OPT_SKIP=""
  if [[ -n "$_SELFTEST_LOG" ]]; then
    if "$@" >> "$_SELFTEST_LOG" 2>&8 8>&-; then rc=0; else rc=$?; fi
  else
    if "$@" 2>&8 8>&-; then rc=0; else rc=$?; fi
  fi
  _SELFTEST_STEP_PICKED=0
  trap - PIPE
  exec 8>&-
  # 6. 완료 확인 — 최대 5초.
  _w=0
  while kill -0 "$_rpid" 2>/dev/null && [[ $_w -lt 100 ]]; do
    sleep 0.05
    _w=$((_w + 1))
  done
  _trc=0
  if kill -0 "$_rpid" 2>/dev/null; then
    kill "$_rpid" 2>/dev/null || true
    wait "$_rpid" 2>/dev/null || true
    echo "  경고: stderr 사본 기록 완료를 5초 안에 확인하지 못했습니다 — 미정의 명령 검사와 환경 제약 건너뜀 집계가 불완전할 수 있습니다: ${desc}" >&2
  else
    wait "$_rpid" 2>/dev/null || _trc=$?
  fi
  _SELFTEST_RPID=""
  rm -f "$_fifo" "$_openf"
  if [[ "$_trc" -ne 0 ]]; then
    echo "  -> 스텝 stderr 수집 프로세스가 비정상 종료했습니다(rc=${_trc}) — 사본이 불완전합니다" >&2
    rc=1
  fi
  _hit="$(grep -m1 ': command not found$' "$_errf" || true)"
  # 환경 제약 건너뜀 표식: 줄 머리 정확히 `env-skip: ` 인 줄만 센다.
  _nskip=0
  while IFS= read -r _line; do
    [[ -n "$_line" ]] || continue
    _nskip=$((_nskip + 1))
    ENV_SKIPPED+=("[${desc}] ${_line#env-skip: }")
  done < <(grep '^env-skip: ' "$_errf" || true)
  # 압축 출력에서 신호 전용 검사의 경고는 검사 결과 자체이므로 PASS 여도 건수와 첫 3줄을 화면에 낸다.
  _sigwarn=""
  if [[ -n "$_SELFTEST_LOG" ]]; then
    case " ${_SELFTEST_SIGNAL_STEPS} " in
      *" ${1-} "*) _sigwarn="$(grep -v '^env-skip: ' "$_errf" || true)" ;;
    esac
  fi
  : > "$_errf"
  elapsed=$((SECONDS - _t0))
  _skipnote=""
  [[ "$_nskip" -eq 0 ]] || _skipnote=", 환경 제약으로 건너뜀 ${_nskip}건"
  [[ -z "$_SELFTEST_LOG" || -z "$_SELFTEST_OPT_SKIP" ]] || _skipnote="${_skipnote}, 건너뜀: ${_SELFTEST_OPT_SKIP}"
  [[ -z "$_hit" ]] || echo "  -> 미정의 명령 호출 검출: ${_hit}" >&2
  if [[ "$rc" -eq 0 && -z "$_hit" ]]; then
    echo "  -> PASS: ${desc} (${elapsed}s${_skipnote})"
    if [[ -n "$_sigwarn" ]]; then
      echo "     경고 $(printf '%s\n' "$_sigwarn" | grep -c .)줄 — 첫 3줄 (전체: ${_SELFTEST_LOG_SHOWN:-$_SELFTEST_LOG}):"
      printf '%s\n' "$_sigwarn" | head -n 3 | sed 's/^/     | /' || true
    fi
  else
    echo "  -> FAIL: ${desc} (${elapsed}s${_skipnote})" >&2
    [[ -z "$_SELFTEST_LOG" ]] || _selftest_fail_excerpt "$_off"
    FAIL=1
  fi
  STEP_NAMES+=("$desc")
  STEP_DURATIONS+=("$elapsed")
}

# 압축 출력에서 FAIL 스텝의 출력 발췌를 stderr 로 낸다. $1 = 스텝 시작 때의 로그 바이트 수.
_selftest_fail_excerpt() {
  local seg
  seg="$(tail -c +"$(( $1 + 1 ))" "$_SELFTEST_LOG" 2>/dev/null || true)"
  {
    echo "     실패 줄 (최대 40줄):"
    printf '%s\n' "$seg" | grep -E 'FAIL|not ok|오류|Error' | head -n 40 | sed 's/^/     | /' || true
    echo "     마지막 20줄:"
    printf '%s\n' "$seg" | tail -n 20 | sed 's/^/     | /' || true
    echo "     전체 출력: ${_SELFTEST_LOG_SHOWN:-$_SELFTEST_LOG}"
  } >&2
  return 0
}

# ── 병렬 실행 (RD_SELFTEST_JOBS > 1) ──
# run_step 은 거르기(그룹·선택자·청중·dry-run)만 하고 실행할 스텝을 큐에 넣는다. 등록이 끝나면
# _selftest_par_run_all 이 스텝마다 하위 셸을 띄워 동시에 돌린다. 각 하위 셸은 직렬과 같은
# _selftest_run_now 를 쓰되 화면 출력·stderr 사본·실행 로그를 스텝별 파일로 받는다. 결과는 끝난 순서가 아니라
# 정의 순서로 화면과 실행 로그에 옮긴다 — 압축 출력 계약(머리줄·PASS·FAIL 줄·FAIL 발췌·신호 경고·env-skip 집계)은 같다.
# 큐: 정의 순서대로 STEP_INDEX·설명·선택 여부·명령(printf %q 로 이은 문자열).
_PQ_IDX=()
_PQ_DESC=()
_PQ_PICK=()
_PQ_CMD=()
_selftest_par_enqueue() {
  local desc="$1" pick="$2" cmd="" a
  shift 2
  for a in "$@"; do cmd="${cmd} $(printf '%q' "$a")"; done
  _PQ_IDX+=("$STEP_INDEX")
  _PQ_DESC+=("$desc")
  _PQ_PICK+=("$pick")
  _PQ_CMD+=("$cmd")
}

# 하위 셸 본체. 결과(실패 여부·소요 초·env-skip 항목)를 <번호>.res 에 쓰고, 다 쓴 뒤 이름을 바꿔 완료를 알린다.
_selftest_par_child() {
  local pos="$1" d="$2" res
  STEP_INDEX="${_PQ_IDX[pos]}"
  FAIL=0
  STEP_NAMES=()
  STEP_DURATIONS=()
  ENV_SKIPPED=()
  if [[ -n "$_SELFTEST_LOG" ]]; then
    _SELFTEST_LOG="${d}/${STEP_INDEX}.log"
    : > "$_SELFTEST_LOG"
  fi
  eval "set -- ${_PQ_CMD[pos]}"
  _selftest_run_now "${_PQ_DESC[pos]}" "${_PQ_PICK[pos]}" "$@" || FAIL=1
  res="${d}/${STEP_INDEX}.res"
  {
    printf '%s\n%s\n' "$FAIL" "${STEP_DURATIONS[0]:-0}"
    (( ${#ENV_SKIPPED[@]} == 0 )) || printf '%s\n' "${ENV_SKIPPED[@]}"
  } > "${res}.tmp" && mv "${res}.tmp" "$res"
}

# 끝난 스텝 하나의 화면 출력·로그·결과를 부모에 옮긴다. 결과 파일이 없으면(하위 셸이 비정상 종료) FAIL 이다.
_selftest_par_emit() {
  local pos="$1" i d="$_SELFTEST_WDIR" desc res line k=0 f="" e=0
  i="${_PQ_IDX[pos]}"
  desc="${_PQ_DESC[pos]}"
  cat "${d}/${i}.scr" 2>/dev/null || true
  cat "${d}/${i}.screrr" >&2 2>/dev/null || true
  [[ -z "$_SELFTEST_LOG" ]] || cat "${d}/${i}.log" >> "$_SELFTEST_LOG" 2>/dev/null || true
  res="${d}/${i}.res"
  if [[ -f "$res" ]]; then
    while IFS= read -r line; do
      k=$((k + 1))
      case "$k" in
        1) f="$line" ;;
        2) e="$line" ;;
        *) ENV_SKIPPED+=("$line") ;;
      esac
    done < "$res"
    [[ "$f" == 0 ]] || FAIL=1
  else
    echo "  -> FAIL: ${desc} — 스텝을 실행한 하위 셸이 결과를 남기지 않고 끝났습니다" >&2
    FAIL=1
  fi
  case "$e" in ''|*[!0-9]*) e=0 ;; esac
  STEP_NAMES+=("$desc")
  STEP_DURATIONS+=("$e")
  rm -f "${d}/${i}.scr" "${d}/${i}.screrr" "${d}/${i}.log" "$res"
}

# 큐의 스텝을 동시 실행 수만큼 돌린다. 시작 순서는 지난 실행에서 오래 걸린 스텝부터다(기록이 없는 스텝은
# 맨 앞) — 긴 스텝이 늦게 시작해 전체가 늘어지지 않게 한다. 결과 판정·출력 순서와는 무관하다.
_selftest_par_run_all() {
  local n="${#_PQ_IDX[@]}" pos launched=0 printed=0 running=0 changed rp still _x
  local -a order=() pid_of=() done_of=()
  (( n > 0 )) || return 0
  if [[ -z "$_SELFTEST_WDIR" ]]; then
    _SELFTEST_WDIR="$(mktemp -d)" || { _SELFTEST_WDIR=""; echo "  -> FAIL: 병렬 실행용 임시 디렉터리를 만들 수 없습니다" >&2; FAIL=1; return; }
  fi
  _SELFTEST_LOG_SHOWN="$_SELFTEST_LOG"
  while IFS=$'\t' read -r _x pos; do order+=("$pos"); done < <(
    for ((pos = 0; pos < n; pos++)); do printf '%s\t%s\n' "$pos" "${_PQ_DESC[pos]}"; done \
      | awk -F'\t' -v cache="${_SELFTEST_STATE_DIR:+${_SELFTEST_STATE_DIR}/durations.tsv}" '
          BEGIN { if (cache != "") while ((getline l < cache) > 0) { split(l, f, "\t"); if (f[1] ~ /^[0-9]+$/) d[f[2]] = f[1] } }
          { print (($2 in d) ? d[$2] : 999999) "\t" $1 }' \
      | sort -t$'\t' -k1,1nr -k2,2n)
  if (( ${#order[@]} != n )); then
    echo "  -> FAIL: 병렬 실행 순서를 정하지 못했습니다(${#order[@]}/${n})" >&2
    FAIL=1
    return 0
  fi
  echo "  (동시 실행 ${_SELFTEST_JOBS} — 결과는 스텝 정의 순서로 냅니다)"
  while (( printed < n )); do
    changed=0
    while (( launched < n && running < _SELFTEST_JOBS )); do
      pos="${order[launched]}"
      ( _selftest_par_child "$pos" "$_SELFTEST_WDIR" ) < /dev/null \
        > "${_SELFTEST_WDIR}/${_PQ_IDX[pos]}.scr" 2> "${_SELFTEST_WDIR}/${_PQ_IDX[pos]}.screrr" &
      pid_of[pos]=$!
      _SELFTEST_PAR_LIVE="${_SELFTEST_PAR_LIVE} ${pos}:$!"
      launched=$((launched + 1))
      running=$((running + 1))
      changed=1
    done
    still=""
    for rp in $_SELFTEST_PAR_LIVE; do
      pos="${rp%%:*}"
      if [[ -e "${_SELFTEST_WDIR}/${_PQ_IDX[pos]}.res" ]] || ! kill -0 "${pid_of[pos]}" 2>/dev/null; then
        wait "${pid_of[pos]}" 2>/dev/null || true
        done_of[pos]=1
        running=$((running - 1))
        changed=1
      else
        still="${still} ${rp}"
      fi
    done
    _SELFTEST_PAR_LIVE="$still"
    while (( printed < n )) && [[ "${done_of[printed]:-0}" == 1 ]]; do
      _selftest_par_emit "$printed"
      printed=$((printed + 1))
      changed=1
    done
    (( changed )) || sleep 0.2
  done
  return 0
}

print_step_summary() {
  local i
  # self_test.sh 최상단 `set -euo pipefail`을 상속하지만, sort 등 중간 단계 실패가
  # 마지막 명령(while read)의 종료 코드에 가려지지 않도록 이 함수 안에서 명시적으로
  # 재확인한다. 전역에 이미 켜진 옵션을 다시 켜는 것이라 부작용은 없다.
  set -o pipefail
  for ((i = 0; i < ${#STEP_NAMES[@]}; i++)); do
    printf '%s\t%s\n' "${STEP_DURATIONS[i]}" "${STEP_NAMES[i]}"
  done | sort -t$'\t' -k1 -rn | while IFS=$'\t' read -r dur name; do
    printf '  %ss  %s\n' "$dur" "$name"
  done
}

print_env_skip_summary() {
  local item
  [[ ${#ENV_SKIPPED[@]} -gt 0 ]] || return 0
  echo ""
  echo "== 환경 제약으로 건너뛴 사례 (${#ENV_SKIPPED[@]}건) — FAIL 이 아니며, 제약이 없는 환경에서 다시 확인해야 합니다 =="
  for item in "${ENV_SKIPPED[@]}"; do
    printf '  - %s\n' "$item"
  done
}

syntax_check() {
  local rc=0 f
  while IFS= read -r f; do
    if ! bash -n "$f" 2>/dev/null; then
      echo "  구문 오류: $f" >&2
      rc=1
    fi
  done < <(find "${SCRIPT_DIR}" -type f -name "*.sh")
  return $rc
}

SCAN_AWK="${SCRIPT_DIR}/_mktemp_scan.awk"
# 2026-10-22 selftest-false-fail-cleanup: 배포 셸·파일·개발 셸·개발 파일 스텝의 「기대 후보 수」
# 상수(MKTEMP_SCAN_EXPECT_SHELL/DEV_SHELL/FILE/DEV_FILE)와 그 갱신 이력을 걷어냈습니다.
# 상수는 사람이 손으로 갱신해야 해서, 테스트 파일에 가드 사이트를 하나 더하는 정상 변경도
# build 그룹을 FAIL 시켰고, 갱신을 놓친 채 작업이 이어지면 숫자가 조용히 어긋나 새 위반이
# 들어와도 원래 빨간불과 구분되지 않았습니다. 지금은 「후보 0 이면 FAIL」(검사가 비어 있음)과
# 「스캔한 파일 수 = 독립 열거한 *.sh 수」(파일군 대조)만 봅니다. 후보 수는 계약이 아닙니다.
# snippet 은 고정 문서 2개의 구조 단언이라 사이트 수가 곧 계약이므로 정확 일치를 유지합니다.
MKTEMP_SCAN_EXPECT_SNIPPET=2

# `set -u` 하에서 참조가 중단되지 않도록 파일 스코프에서 먼저 정의합니다.
_SCAN_SITES=""
_SCAN_VIOLATIONS=""
_SCAN_DETAIL=""
# 파일군 대조 기대값. 호출부가 `_mktemp_scan_run` 직전에 세웁니다(빈 값 = 대조 안 함).
_SCAN_FILES_EXPECTED=""
# 스캐너 원출력. `_mktemp_scan_raw` 가 남기고, 판정 표본이 SUMMARY 마지막 줄 확인과 VIOLATION 추출에 씁니다.
_SCAN_OUT=""
# 디렉터리별 `*.sh` 정렬 목록·독립 기준 개수 캐시(`_mktemp_scan_listing`). bash 3.2 에는 연관 배열이 없어
# 평행 배열을 씁니다. 같은 디렉터리를 보는 스텝(배포 셸·파일, 개발 셸·개발 파일)이 find·sort 를 한 번만 합니다.
_MKL_DIRS=()
_MKL_RAW=()
_MKL_EXP=()
_LIST_RAW=""
_LIST_EXPECTED=""

# 표식 한 줄. 성공·실패·skip 모든 경로에서 반환 직전에 호출합니다.
# $1=step $2=result $3=reason $4=files $5=sites $6=violations $7=ex_files $8=ex_sites
_mktemp_scan_marker() {
  printf 'mktemp-guard-scan: step=%s result=%s reason=%s files=%s sites=%s violations=%s excluded_test_files=%s excluded_test_sites=%s\n' \
    "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8"
}

# 스캐너를 돌려 결과를 **전역 3개**에 담습니다. rc 0 = 성공, 1 = scanner-error.
# $1=mode(dir|file) — awk 의 mode 분기 그대로. "dir"이면 기존과 동일하게 -v mode 를
# 넘기지 않습니다(디렉터리 모드가 awk 의 기본 동작이라 그대로 두어야 변경이 없습니다).
#
# **명령 치환으로 호출하지 않습니다.** 명령 치환은 서브셸이라 전역 변경이 부모에 남지
# 않습니다 (실측: `s="$(raw)"` 뒤 부모 값이 그대로였음).
# 호출부는 이 함수를 직접 부르고 `_SCAN_SITES`·`_SCAN_VIOLATIONS`·`_SCAN_DETAIL` 을 읽습니다.
_mktemp_scan_raw() {
  local mode="$1"; shift
  local out summary
  _SCAN_SITES=""; _SCAN_VIOLATIONS=""; _SCAN_DETAIL=""; _SCAN_OUT=""
  # 인자가 없으면 awk 가 stdin 을 읽으므로 실행 전에 막습니다.
  (( $# > 0 )) || return 1
  # 빈 배열 `"${arr[@]}"` 는 bash 3.2(macOS 기본)의 `set -u` 하에서 "unbound variable"을
  # 냅니다 — 배열로 옵션을 만들지 않고 분기로 피합니다.
  # 스캐너는 LC_ALL=C 로 부릅니다. macOS awk 는 substr 를 바이트 단위로 자르고 UTF-8 로캘의 정규식은 문자 단위로
  # 비교합니다. 그래서 한글로 시작하는 후보 줄이 있으면 첫 바이트만 정규식에 들어가 awk 가 rc=2(towc: multibyte
  # conversion failure)로 죽습니다. C 로캘에서는 둘 다 바이트 단위이고, 스캐너가 보는 구분 문자는 모두 ASCII 이며
  # 한글 메시지 대조도 양쪽 바이트 비교라 판정이 같습니다(삭제 가드 hooks/self_worktree_delete_gate.sh 와 같은 처리).
  if [[ "$mode" == "dir" ]]; then
    out="$(LC_ALL=C awk -f "$SCAN_AWK" "$@" 2>&1)" || return 1
  else
    out="$(LC_ALL=C awk -v "mode=$mode" -f "$SCAN_AWK" "$@" 2>&1)" || return 1
  fi
  # SUMMARY 는 정확히 한 줄이고 필드가 3개이며 두 값이 십진 숫자여야 합니다.
  # (이전 case 검사는 `1`·`1 `·`1 2 3` 을 모두 통과시켰습니다.)
  summary="$(printf '%s\n' "$out" | awk -F'\t' '
    $1=="SUMMARY" { c++; if (NF==3 && $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/) { s=$2; v=$3; ok=1 } else ok=0 }
    END { if (c==1 && ok==1) print s"\t"v }')"
  [[ -n "$summary" ]] || return 1
  _SCAN_OUT="$out"
  _SCAN_SITES="${summary%%$'\t'*}"
  _SCAN_VIOLATIONS="${summary##*$'\t'}"
  _SCAN_DETAIL="$(printf '%s\n' "$out" | awk -F'\t' '$1=="VIOLATION"{printf "  위반 %s:%s (%s) %s\n", $2, $3, $4, $5}')"
  return 0
}

# 스캔 루트 아래 `*.sh` 파일 수를 stdout 에 냅니다. rc≠0 = 열거 실패.
# 스텝의 `find` 와 **별도 호출**이어야 합니다 — 스텝 쪽 열거나 걸러내기에 제외 규칙이 생겨도
# 이 기준이 같이 바뀌지 않아야 `coverage-mismatch` 로 잡힙니다.
_mktemp_scan_expected_files() {
  local raw
  raw="$(find "$1" -type f -name '*.sh')" || return 1
  printf '%s\n' "$raw" | awk 'NF { c++ } END { print c + 0 }'
}

# $1 디렉터리 아래 `*.sh` 의 정렬 목록(`_LIST_RAW`)과 독립 기준 개수(`_LIST_EXPECTED`)를 구합니다.
# 같은 디렉터리는 한 번만 열거합니다(메모이즈). 성공한 결과만 저장하므로 실패는 호출한 스텝 $2 의
# 표식·문구로 매번 새로 보고합니다. 기준 개수는 여전히 별도 `find`(`_mktemp_scan_expected_files`)로
# 구합니다 — coverage-mismatch 검출 설계가 유지됩니다.
# 명령 치환으로 부르지 않습니다(전역 대입이 서브셸에 갇힘).
_mktemp_scan_listing() {
  local dir="$1" step="$2" i=0 raw exp
  while (( i < ${#_MKL_DIRS[@]} )); do
    if [[ "${_MKL_DIRS[$i]}" == "$dir" ]]; then
      _LIST_RAW="${_MKL_RAW[$i]}"; _LIST_EXPECTED="${_MKL_EXP[$i]}"
      return 0
    fi
    i=$((i + 1))
  done
  # 열거 실패를 성공으로 보지 않습니다. 프로세스 치환(`done < <(find ...)`)의 rc 는 부모에
  # 전달되지 않으므로(pipefail 도 전달하지 않습니다), find 가 하위 디렉터리 권한 오류로 일부만
  # 출력한 뒤 실패해도 그 부분 목록만 검사하고 후보 총계가 우연히 맞으면 pass 가 납니다 —
  # 검사 범위가 불완전한데 검증 완료로 안내하는 것이 이 스텝이 막으려는 결함과 같은 부류입니다.
  # 선언과 대입을 분리합니다: `local raw="$(...)"` 의 rc 는 선언 builtin 의 것이라 항상 0 입니다.
  raw="$(find "$dir" -type f -name "*.sh")" || {
    _mktemp_scan_marker "$step" fail scanner-error 0 0 0 0 0
    echo "  검사 대상 파일 열거 실패 (find rc≠0) — 부분 목록으로 판정하지 않습니다" >&2
    return 1
  }
  # 정렬 대입의 rc 도 같은 방식으로 확인합니다. 명령 치환 대입의 실패는 `if "$@"` 호출 문맥에서
  # errexit 가 유예되어 함수를 멈추지 않으므로, sort 가 부분 출력 후 실패하면 줄어든 목록을
  # 그대로 검사하고 후보 없는 파일만 빠진 경우 sites 가 유지되어 pass 가 납니다.
  # `pipefail` 에 의존하지 않고 단계마다 명시적으로 판정합니다 (옵션이 바뀌어도 조용히 깨지지 않게).
  raw="$(printf '%s\n' "$raw" | LC_ALL=C sort)" || {
    _mktemp_scan_marker "$step" fail scanner-error 0 0 0 0 0
    echo "  검사 대상 목록 정렬 실패 (sort rc≠0) — 부분 목록으로 판정하지 않습니다" >&2
    return 1
  }
  exp="$(_mktemp_scan_expected_files "$dir")" || {
    _mktemp_scan_marker "$step" fail scanner-error 0 0 0 0 0
    echo "  파일군 기준 열거 실패 (find rc≠0)" >&2
    return 1
  }
  _MKL_DIRS+=("$dir"); _MKL_RAW+=("$raw"); _MKL_EXP+=("$exp")
  _LIST_RAW="$raw"; _LIST_EXPECTED="$exp"
  return 0
}

# 위반 보고 때 허용 형태를 안내합니다. 안내는 위반을 본 그 자리에 있어야 읽힙니다.
# 문구 줄에 `mktemp -d` 가 들어 있어 스캐너가 후보로 세지 않도록 literal 마커를 답니다.
_mktemp_scan_guide() {
  if [[ "$1" == "file" ]]; then
    printf '%s\n' "  허용 형태: 같은 줄 또는 다음 줄에 '|| <핸들러>' / 템플릿으로 표현할 수 없으면 줄 끝에 '# mktemp-scan: custom-handler'" >&2
  else
    printf '%s\n' '  허용 형태: ① x="$(mktemp -d)" || { …; exit N; }  (또는 return [N], N=1~255)' >&2   # mktemp-scan: literal
    printf '%s\n' '            ② 2줄 템플릿 (_mktemp_scan.awk 머리 주석)' >&2
    printf '%s\n' "            ③ 템플릿으로 표현할 수 없으면 줄 끝에 '# mktemp-scan: custom-handler'" >&2
  fi
  printf '%s\n' "  실행되지 않는 문구는 줄 끝에 '# mktemp-scan: literal' 을 붙이고, heredoc 안 문구는 마커를 붙인 변수 줄로 분리합니다(_mktemp_scan.awk 머리 주석)." >&2   # mktemp-scan: literal
}

# 공통 판정. $1=step $2=mode(dir|file) $3=기대 후보 수(숫자 = 정확 일치, `nonzero` = 0 만 아니면 통과)
# $4=ex_files $5=ex_sites, 나머지는 검사할 파일들.
_mktemp_scan_run() {
  local step="$1" mode="$2" expect="$3" exf="$4" exs="$5"; shift 5
  local nfiles=$#
  if ! _mktemp_scan_raw "$mode" "$@"; then
    _mktemp_scan_marker "$step" fail scanner-error "$nfiles" 0 0 "$exf" "$exs"
    echo "  스캐너 실행 실패 또는 출력이 계약에 맞지 않습니다" >&2
    return 1
  fi

  # reason 우선순위: scanner-error > coverage-mismatch > template-violation > empty-scope > count-mismatch(snippet 전용)
  # (missing-dir·missing-file 은 호출부가 먼저 처리합니다)
  if [[ -n "$_SCAN_FILES_EXPECTED" && "$nfiles" != "$_SCAN_FILES_EXPECTED" ]]; then
    printf '  검사 파일 수 %s / 열거 %s — 제외 규칙이 생겼으면 의도인지 확인하십시오\n' "$nfiles" "$_SCAN_FILES_EXPECTED" >&2
    _mktemp_scan_marker "$step" fail coverage-mismatch "$nfiles" "$_SCAN_SITES" "$_SCAN_VIOLATIONS" "$exf" "$exs"
    return 1
  fi
  if [[ "$_SCAN_VIOLATIONS" -gt 0 ]]; then
    [[ -n "$_SCAN_DETAIL" ]] && printf '%s\n' "$_SCAN_DETAIL" >&2
    _mktemp_scan_guide "$mode"
    _mktemp_scan_marker "$step" fail template-violation "$nfiles" "$_SCAN_SITES" "$_SCAN_VIOLATIONS" "$exf" "$exs"
    return 1
  fi
  if [[ "$expect" == "nonzero" ]]; then
    if [[ "$_SCAN_SITES" -eq 0 ]]; then
      echo "  검사 대상 후보가 0 입니다 — 열거 경로를 확인하십시오" >&2
      _mktemp_scan_marker "$step" fail empty-scope "$nfiles" "$_SCAN_SITES" "$_SCAN_VIOLATIONS" "$exf" "$exs"
      return 1
    fi
  elif [[ "$_SCAN_SITES" != "$expect" ]]; then
    printf '  기대 후보 수 %s / 실제 %s — 의도적 변경이면 기대값을 갱신하십시오\n' "$expect" "$_SCAN_SITES" >&2
    _mktemp_scan_marker "$step" fail count-mismatch "$nfiles" "$_SCAN_SITES" "$_SCAN_VIOLATIONS" "$exf" "$exs"
    return 1
  fi
  _mktemp_scan_marker "$step" pass none "$nfiles" "$_SCAN_SITES" "$_SCAN_VIOLATIONS" "$exf" "$exs"
  return 0
}

# 소비 프로젝트의 검사 범위 — 템플릿이 배포한 스크립트만 템플릿 규칙으로 검사합니다.
# 배포 파일 목록(`<SCRIPT_DIR>/../TEMPLATE_FILES`, 발행 빌드가 만듦)이 있으면 목록에 없는 파일과 `TEMPLATE_STUB` 가 없는
# `{build,test,lint,typecheck}.sh`(프로젝트가 자기 명령으로 바꾼 미전파 파일)를 뺍니다. 목록이 없으면(개발 저장소 루트 미러,
# 목록 도입 전 설치본) 지금처럼 전부 검사합니다 — 개발 저장소에는 배포하지 않는 루트 전용 스크립트도 있어 범위를 줄이지 않습니다.
# 뺀 파일은 스캐너에 넘기지 않습니다(읽을 수 없는 프로젝트 파일이 검사 결과를 바꾸지 않게). 그래서 뺀 파일 안의 후보는 세지 않고
# `_TPL_EXS` 는 0 입니다. 입력은 `_LIST_RAW`, 결과는 `_TPL_KEEP`(배열)·`_TPL_EXF`·`_TPL_EXS` 입니다. 명령 치환으로 부르지 않습니다.
_mktemp_scan_template_owned() {
  local list="${SCRIPT_DIR}/../TEMPLATE_FILES" f rel base listed=""
  _TPL_KEEP=(); _TPL_EXF=0; _TPL_EXS=0
  if [[ -f "$list" && ! -L "$list" ]]; then
    listed="$(grep -v '^#' "$list")" || listed=""
    listed=$'\n'"${listed}"$'\n'
  fi
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    [[ "$f" == "$SCAN_AWK" ]] && continue
    if [[ -n "$listed" ]]; then
      rel="rd-workflow/scripts/${f#"${SCRIPT_DIR}/"}"
      if [[ "$listed" != *$'\n'"${rel}"$'\n'* ]]; then
        _TPL_EXF=$((_TPL_EXF + 1)); continue
      fi
      base="${f#"${SCRIPT_DIR}/"}"
      case "$base" in
        build.sh|test.sh|lint.sh|typecheck.sh)
          if ! grep -q 'TEMPLATE_STUB' "$f" 2>/dev/null; then
            _TPL_EXF=$((_TPL_EXF + 1)); continue
          fi ;;
      esac
    fi
    _TPL_KEEP+=("$f")
  done <<< "$_LIST_RAW"
  if (( _TPL_EXF > 0 )); then
    printf '  배포 목록 기준 프로젝트 소유로 제외: %s개\n' "$_TPL_EXF" >&2
  fi
  return 0
}

# 스텝 1 — 배포 셸 스크립트. 스캐너 자신을 제외한 *.sh 를 봅니다(소비 프로젝트는 위 범위 규칙).
# (2026-09-10: basename 이 test_ 로 시작하는 파일을 빼던 제외 규칙을 걷어냈습니다 — 테스트
# 스크립트도 무방비 mktemp -d 를 낼 수 있어 감시 사각지대였습니다. 표식의 excluded_test_files 는 형식
# 계약이라 이름을 남기고, 지금은 배포 목록 기준으로 뺀 프로젝트 소유 파일 수를 담습니다. excluded_test_sites 는 0 입니다.)
mktemp_guard_scan_shell() {
  _mktemp_scan_listing "${SCRIPT_DIR}" shell || return 1
  _mktemp_scan_template_owned
  # 독립 열거 개수에서 뺀 파일 수만 덜어 냅니다 — 다른 경로로 파일이 빠지면 지금처럼 coverage-mismatch 입니다.
  _SCAN_FILES_EXPECTED=$((_LIST_EXPECTED - _TPL_EXF))
  _mktemp_scan_run shell dir nonzero "$_TPL_EXF" "$_TPL_EXS" ${_TPL_KEEP[@]+"${_TPL_KEEP[@]}"}
}

# 스텝 — 개발 트리 저장소 루트의 `scripts/`. 배포 스캐너(`shell`)는 `${SCRIPT_DIR}` 하위만
# 보므로 저장소 루트 `scripts/` (계열 A·D)를 보지 못한다. 같은 강한 템플릿 판정을 그대로
# 재사용해 별도로 스캔한다 (`_mktemp_scan_run` 재사용 — 표식 형식·reason 어휘가 자동 일치).
# 청중 `dev-only` 는 `consumer` 모드에서만 빠지고, 인자 없는 전수 실행은 소비 프로젝트에서도 이 스텝을
# 돌린다(Issue 64). 그래서 개발 저장소가 아니면(`_selftest_is_dev_repo`) 다른 dev 전용 스텝처럼 건너뛰고,
# 개발 저장소인데 디렉터리가 없을 때만 fail 이다 (`mktemp_guard_scan_canon_snippet` 과 같은 판단).
mktemp_guard_scan_dev_shell() {
  local root dir f
  local -a keep=()
  root="$(_hook_repo_root)" || {
    _mktemp_scan_marker dev-shell fail missing-dir 0 0 0 0 0
    echo "  정본 저장소 루트를 찾지 못했습니다" >&2; return 1
  }
  _selftest_is_dev_repo "$root" || { _selftest_skip_optional "dev repo 아님"; return $?; }
  dir="${root}/scripts"
  if [[ ! -d "$dir" ]]; then
    _mktemp_scan_marker dev-shell fail missing-dir 0 0 0 0 0
    echo "  개발 트리 scripts/ 가 없습니다: $dir" >&2; return 1
  fi
  _mktemp_scan_listing "$dir" dev-shell || return 1
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    keep+=("$f")
  done <<< "$_LIST_RAW"

  _SCAN_FILES_EXPECTED="$_LIST_EXPECTED"
  _mktemp_scan_run dev-shell dir nonzero 0 0 "${keep[@]}"
}

# 스텝 — 파일 `mktemp` 약한 검사(배포 셸). 디렉터리 모드(`shell`)와 같은 범위를 보되
# 판정은 다릅니다 — 강한 템플릿 대조가 아니라 「인접 두 논리 줄에 || 가 있는가」만 봅니다.
# 이 검사는 인접한 두 논리 줄 어디에도 `||` 가 전혀 없는 후보만 탐지합니다. `||` 가
# 있으나 빈 값 검사가 빠진 경우, `|| true` 같은 무력한 핸들러, 그 `||` 가 `mktemp` 와
# 무관한 다른 명령에 붙은 경우, 주석·문자열 안의 `||`, 그리고 실행으로 인정하지 않는 위치
# (`if ... then mktemp ...` 한 줄 실행, 서브셸 `( mktemp ... )`) 는 잡지 못합니다.
mktemp_guard_scan_file() {
  _mktemp_scan_listing "${SCRIPT_DIR}" file || return 1
  _mktemp_scan_template_owned
  _SCAN_FILES_EXPECTED=$((_LIST_EXPECTED - _TPL_EXF))
  _mktemp_scan_run file file nonzero "$_TPL_EXF" "$_TPL_EXS" ${_TPL_KEEP[@]+"${_TPL_KEEP[@]}"}
}

# 스텝 — 파일 `mktemp` 약한 검사(개발 트리). 배포 스캐너(`file`)는 `${SCRIPT_DIR}` 하위만
# 보므로 저장소 루트 `scripts/` (계열 A·D)를 같은 판정으로 별도로 본다.
mktemp_guard_scan_dev_file() {
  local root dir f
  local -a keep=()
  root="$(_hook_repo_root)" || {
    _mktemp_scan_marker dev-file fail missing-dir 0 0 0 0 0
    echo "  정본 저장소 루트를 찾지 못했습니다" >&2; return 1
  }
  _selftest_is_dev_repo "$root" || { _selftest_skip_optional "dev repo 아님"; return $?; }
  dir="${root}/scripts"
  if [[ ! -d "$dir" ]]; then
    _mktemp_scan_marker dev-file fail missing-dir 0 0 0 0 0
    echo "  개발 트리 scripts/ 가 없습니다: $dir" >&2; return 1
  fi
  _mktemp_scan_listing "$dir" dev-file || return 1
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    keep+=("$f")
  done <<< "$_LIST_RAW"

  _SCAN_FILES_EXPECTED="$_LIST_EXPECTED"
  _mktemp_scan_run dev-file file nonzero 0 0 "${keep[@]}"
}

# snippet 공통 — 부재 파일이 있어도 존재하는 파일은 실제로 스캔합니다.
# $1=step $2=디렉터리 $3=디렉터리 부재 시 result(skip|fail)
_mktemp_scan_snippet() {
  local step="$1" dir="$2" on_missing_dir="$3" f
  local -a present=() absent=()
  if [[ ! -d "$dir" ]]; then
    _mktemp_scan_marker "$step" "$on_missing_dir" missing-dir 0 0 0 0 0
    if [[ "$on_missing_dir" == "skip" ]]; then
      _selftest_skip_optional "미배포 트리 — ${dir} 부재"; return $?
    fi
    echo "  snippet 디렉터리가 없습니다: $dir" >&2; return 1
  fi
  for f in status.md diff.md; do
    if [[ -f "${dir}/${f}" ]]; then present+=("${dir}/${f}"); else absent+=("$f"); fi
  done

  if (( ${#absent[@]} > 0 )); then
    local sites=0 violations=0
    if (( ${#present[@]} > 0 )); then
      # 존재 파일 스캔이 실패하면 scanner-error 가 missing-file 보다 우선입니다
      # (이전 안은 오류를 버리고 missing-file 을 냈습니다).
      if ! _mktemp_scan_raw dir "${present[@]}"; then
        _mktemp_scan_marker "$step" fail scanner-error "${#present[@]}" 0 0 0 0
        printf '  없는 파일: %s\n' "${absent[*]}" >&2
        echo "  존재 파일 스캔 중 스캐너 실행 실패" >&2
        return 1
      fi
      sites="$_SCAN_SITES"; violations="$_SCAN_VIOLATIONS"
      [[ -n "$_SCAN_DETAIL" ]] && printf '%s\n' "$_SCAN_DETAIL" >&2
    fi
    _mktemp_scan_marker "$step" fail missing-file "${#present[@]}" "$sites" "$violations" 0 0
    printf '  없는 파일: %s\n' "${absent[*]}" >&2
    return 1
  fi
  _SCAN_FILES_EXPECTED=""
  _mktemp_scan_run "$step" dir "$MKTEMP_SCAN_EXPECT_SNIPPET" 0 0 "${present[@]}"
}

mktemp_guard_scan_installed_snippet() {
  _mktemp_scan_snippet installed-snippet "${SCRIPT_DIR}/../claude_skills/tpl" skip
}

mktemp_guard_scan_canon_snippet() {
  local root
  root="$(_hook_repo_root)" || {
    _mktemp_scan_marker canon-snippet fail missing-dir 0 0 0 0 0
    echo "  정본 저장소 루트를 찾지 못했습니다" >&2; return 1
  }
  _selftest_is_dev_repo "$root" || { _selftest_skip_optional "dev repo 아님"; return $?; }
  _mktemp_scan_snippet canon-snippet "${root}/_ROOT_FILES/rd-workflow/claude_skills/tpl" fail
}

# 스캐너 판정 표본 — SUMMARY 계약 + 블록별 대조.
mktemp_scan_sample_check() {
  local fx="${SCRIPT_DIR}/fixtures/mktemp_scan_samples.txt" rc=0
  local exp got noviol both l
  [[ -f "$fx" ]] || { echo "  표본 파일이 없습니다: $fx" >&2; return 1; }

  # (a) SUMMARY 계약 + 총계. 단일성·3필드·숫자 검증은 `_mktemp_scan_raw` 가 단일 권위로
  #     수행하므로 여기서 다시 세지 않습니다. 대신 SUMMARY 가
  #     **마지막 줄**이라는 계약을 함께 확인합니다.
  if ! _mktemp_scan_raw dir "$fx"; then
    echo "  표본 스캔이 SUMMARY 계약(단일 · 3필드 · 숫자)에 맞지 않습니다" >&2; return 1
  fi
  l="${_SCAN_OUT##*$'\n'}"
  if [[ "${l%%$'\t'*}" != SUMMARY ]]; then
    echo "  SUMMARY 가 마지막 줄이 아닙니다" >&2; rc=1
  fi
  if [[ "$_SCAN_SITES" != "22" || "$_SCAN_VIOLATIONS" != "16" ]]; then
    echo "  표본 총계 불일치 — 기대 sites=22 violations=16, 실제 sites=${_SCAN_SITES} violations=${_SCAN_VIOLATIONS}" >&2
    rc=1
  fi

  # (b) 기대 위반 줄번호 집합 = `#EXPECT: violation` 마커 바로 다음 줄
  # `comm` 은 **같은 로케일의 사전순** 입력을 요구합니다. `sort -n` 을 넘기면 두 자리 줄번호가
  # 한 자리 뒤에 와 전제가 깨지고, 공통 줄까지 차집합으로 보고하거나 교집합을 놓칩니다
  # (실측: `LC_ALL=C comm -23 <(printf '5\n8\n11\n14\n') <(printf '11\n14\n')` → `5 8 11 14`).
  # 집합 연산은 `LC_ALL=C sort` 로 통일하고, 사람이 읽는 진단만 마지막에 숫자순으로 되돌립니다.
  exp="$(awk '/^#EXPECT: violation/{print NR+1}' "$fx" | LC_ALL=C sort)"
  got="$(printf '%s\n' "$_SCAN_OUT" | awk -F'\t' '$1=="VIOLATION"{print $3}' | LC_ALL=C sort)"
  if [[ "$exp" != "$got" ]]; then
    echo "  블록별 판정 불일치 — 기대에만 있음:" >&2
    LC_ALL=C comm -23 <(printf '%s\n' "$exp") <(printf '%s\n' "$got") | sort -n >&2
    echo "  실제에만 있음:" >&2
    LC_ALL=C comm -13 <(printf '%s\n' "$exp") <(printf '%s\n' "$got") | sort -n >&2
    rc=1
  fi

  # (c) ok·non-candidate 블록의 줄번호는 위반 집합에 없어야 합니다
  noviol="$(awk '/^#EXPECT: (ok|non-candidate)/{print NR+1}' "$fx" | LC_ALL=C sort)"
  both="$(LC_ALL=C comm -12 <(printf '%s\n' "$noviol") <(printf '%s\n' "$got") | sort -n)"
  if [[ -n "$both" ]]; then
    echo "  위반이 아니어야 하는 줄이 위반으로 보고됐습니다:" >&2
    printf '%s\n' "$both" >&2
    rc=1
  fi

  # ── 파일 모드(mode=file) 표본 — 디렉터리 모드와 같은 구조를 별도 표본 파일로 확인합니다.
  # 기존 표본(`mktemp_scan_samples.txt`)의 디렉터리 모드 총계와 섞지 않습니다 — 그 계약은
  # 디렉터리 모드 전용이라 파일 모드 후보를 더하면 깨집니다.
  local ffx="${SCRIPT_DIR}/fixtures/mktemp_scan_file_samples.txt"
  local fexp fgot
  [[ -f "$ffx" ]] || { echo "  파일 모드 표본 파일이 없습니다: $ffx" >&2; return 1; }

  # (a') SUMMARY 계약 + 총계.
  if ! _mktemp_scan_raw file "$ffx"; then
    echo "  파일 모드 표본 스캔이 SUMMARY 계약에 맞지 않습니다" >&2; return 1
  fi
  l="${_SCAN_OUT##*$'\n'}"
  if [[ "${l%%$'\t'*}" != SUMMARY ]]; then
    echo "  파일 모드 SUMMARY 가 마지막 줄이 아닙니다" >&2; rc=1
  fi
  if [[ "$_SCAN_SITES" != "12" || "$_SCAN_VIOLATIONS" != "5" ]]; then
    echo "  파일 모드 표본 총계 불일치 — 기대 sites=12 violations=5, 실제 sites=${_SCAN_SITES} violations=${_SCAN_VIOLATIONS}" >&2
    rc=1
  fi

  # (b') 기대 위반 줄번호 집합 = `#EXPECT: violation` 마커 바로 다음 줄. 이 대조가 통과하면
  #      나머지 통과 표본(주석에만 「통과 N」이라고 적혀 있고 마커가 없는 줄)이 위반으로
  #      잘못 잡히지 않았다는 것도 함께 확인됩니다 (got 이 exp 와 정확히 같아야 하므로).
  fexp="$(awk '/^#EXPECT: violation/{print NR+1}' "$ffx" | LC_ALL=C sort)"
  fgot="$(printf '%s\n' "$_SCAN_OUT" | awk -F'\t' '$1=="VIOLATION"{print $3}' | LC_ALL=C sort)"
  if [[ "$fexp" != "$fgot" ]]; then
    echo "  파일 모드 블록별 판정 불일치 — 기대에만 있음:" >&2
    LC_ALL=C comm -23 <(printf '%s\n' "$fexp") <(printf '%s\n' "$fgot") | sort -n >&2
    echo "  실제에만 있음:" >&2
    LC_ALL=C comm -13 <(printf '%s\n' "$fexp") <(printf '%s\n' "$fgot") | sort -n >&2
    rc=1
  fi

  return $rc
}

# task-state-guide.md 「canonical 10종 Status」 절의 첫 코드 블록 줄(상태값 한 줄에 하나)을 출력한다. 없으면 빈 출력.
# 상태값 대조는 이 블록의 줄 단위로만 한다 — 파일 전체를 찾으면 설명 문단의 언급만으로 통과한다.
_status_list_block() { # <task-state-guide.md>
  awk '/^### canonical 10종 Status/{s=1; next} s==1 && /^```/{s=2; next} s==2 && /^```/{exit} s==2{print}' "$1"
}

# LC-19 3자 일치 검증:
#   TASK_CANONICAL_STATUSES (_task_common.sh 배열)
#   STATE_CANONICAL_STATUSES (_state_common.sh 파이프 문자열)
#   task-state-guide.md 「canonical 10종 Status」 코드 블록 (양방향으로 같은 집합이어야 함)
canonical_status_triple_drift_check() {
  local rc=0
  local root_dir
  root_dir="$(_hook_repo_root)"

  # TASK_CANONICAL_STATUSES 추출 (_task_common.sh에서 배열 선언 파싱 — 따옴표 구분 항목)
  # 형식: TASK_CANONICAL_STATUSES=("항목1" "항목2" ...)
  # awk로 "..." 따옴표 그룹을 순서대로 추출 (BSD awk/Bash 3.2 호환)
  local task_statuses
  task_statuses="$(grep '^TASK_CANONICAL_STATUSES=' "${SCRIPT_DIR}/_task_common.sh" \
    | awk '{
        while (match($0, /"[^"]*"/)) {
          s = substr($0, RSTART+1, RLENGTH-2)
          print s
          $0 = substr($0, RSTART + RLENGTH)
        }
      }')"

  # STATE_CANONICAL_STATUSES 추출 (_state_common.sh에서 파이프 문자열 파싱)
  local state_statuses
  state_statuses="$(grep '^STATE_CANONICAL_STATUSES=' "${SCRIPT_DIR}/_state_common.sh" \
    | sed 's/STATE_CANONICAL_STATUSES="//' | sed 's/"$//' \
    | tr '|' '\n' | grep -v '^$')"

  # 집합 비교: TASK vs STATE. 줄바꿈으로 감싼 집합 문자열에 bash 패턴 매칭을 쓴다(상태마다 grep 을 띄우지 않음).
  # "$s" 를 따옴표로 감싸 glob 문자를 글자 그대로 비교한다.
  local s task_nl=$'\n'"$task_statuses"$'\n' state_nl=$'\n'"$state_statuses"$'\n'
  while IFS= read -r s; do
    [[ -z "$s" ]] && continue
    if [[ "$state_nl" != *$'\n'"$s"$'\n'* ]]; then
      echo "  LC-19 drift: '${s}' 가 STATE_CANONICAL_STATUSES 에 없음" >&2
      rc=1
    fi
  done <<EOF
$task_statuses
EOF

  while IFS= read -r s; do
    [[ -z "$s" ]] && continue
    if [[ "$task_nl" != *$'\n'"$s"$'\n'* ]]; then
      echo "  LC-19 drift: '${s}' 가 TASK_CANONICAL_STATUSES 에 없음" >&2
      rc=1
    fi
  done <<EOF
$state_statuses
EOF

  # task-state-guide.md 허용 상태값 목록 확인 (모든 대상 문서에서).
  # 루트 문서는 필수, _ROOT_FILES 정본은 설치본에 없는 것이 정상이라 선택이다.
  # 둘 다 선택으로 두면 루트 문서가 통째로 사라져도 0건 검사로 통과한다.
  local targets=() root_cm="${root_dir}/rd-workflow/docs/guides/task-state-guide.md"
  [[ -f "$root_cm" ]] || { echo "  $root_cm: 필수 파일 부재" >&2; rc=1; }
  targets+=("$root_cm")
  [[ -f "${root_dir}/_ROOT_FILES/rd-workflow/docs/guides/task-state-guide.md" ]] && targets+=("${root_dir}/_ROOT_FILES/rd-workflow/docs/guides/task-state-guide.md")

  local cm
  for cm in "${targets[@]}"; do
    [[ -f "$cm" ]] || continue
    local list_block list_nl
    list_block="$(_status_list_block "$cm")"
    if [[ -z "$list_block" ]]; then
      echo "  LC-19 drift: ${cm} 에 「canonical 10종 Status」 목록 코드 블록이 없음" >&2
      rc=1
      continue
    fi
    list_nl=$'\n'"$list_block"$'\n'
    while IFS= read -r s; do
      [[ -z "$s" ]] && continue
      if [[ "$list_nl" != *$'\n'"$s"$'\n'* ]]; then
        echo "  LC-19 drift: '${s}' 가 ${cm} 의 허용값 목록에 없음" >&2
        rc=1
      fi
    done <<EOF
$task_statuses
EOF
    while IFS= read -r s; do
      [[ -z "$s" ]] && continue
      if [[ "$task_nl" != *$'\n'"$s"$'\n'* ]]; then
        echo "  LC-19 drift: ${cm} 의 허용값 '${s}' 가 TASK_CANONICAL_STATUSES 에 없음" >&2
        rc=1
      fi
    done <<EOF
$list_block
EOF
  done

  return $rc
}


# 데몬 경로의 발행 결과 중복 판정은 PUBLISH.md 「호출 세션의 몫」 한 곳이 정본이고, /fr do·autopilot 절차는 그곳을 가리킨다.
#   판정이 slug·번호·상태로 되돌아가면 같은 요청을 재시도해 다른 이유로 다시 멈춘 결과를 호출 세션이 버린다.
publish_result_dedupe_rule_check() {
  local rc=0 base f
  for base in "${SCRIPT_DIR}/.." "${SCRIPT_DIR}/../../_ROOT_FILES/rd-workflow"; do
    [[ -f "$base/docs/flows/PUBLISH.md" ]] || continue
    f="$base/docs/flows/PUBLISH.md"
    grep -q 'slug·요청 번호·상태·사유가 모두 같은 줄은 처음 한 번만' "$f" || { echo "  $f: 사유를 포함한 중복 판정 없음" >&2; rc=1; }
    grep -q '나중 줄이 지금 결과' "$f" || { echo "  $f: 같은 번호·상태의 여러 줄 처리 없음" >&2; rc=1; }
    for f in "$base/claude_skills/fr/do.md" "$base/claude_skills/autopilot/SKILL.md"; do
      [[ -f "$f" ]] || continue
      grep -q '「호출 세션의 몫」 의 중복 판정' "$f" || { echo "  $f: PUBLISH.md 중복 판정 참조 없음" >&2; rc=1; }
      ! grep -q '요청 번호·상태가 모두 같' "$f" || { echo "  $f: 사유를 뺀 옛 중복 판정이 남음" >&2; rc=1; }
    done
  done
  return $rc
}

autopilot_skill_lifecycle_check() {
  # 배포 사본은 필수, _ROOT_FILES 정본은 설치본에 없는 것이 정상이라 선택이다.
  # 둘 다 선택으로 두면 배포 사본이 통째로 사라져도 0건 검사로 통과한다
  # (autopilot_headless_entry_check 의 skill_root 패턴과 동일).
  local rc=0 skill skill_root="${SCRIPT_DIR}/../claude_skills/autopilot/SKILL.md"
  [[ -f "$skill_root" ]] || { echo "  $skill_root: 필수 파일 부재" >&2; rc=1; }
  for skill in \
    "$skill_root" \
    "${SCRIPT_DIR}/../../_ROOT_FILES/rd-workflow/claude_skills/autopilot/SKILL.md"; do
    [[ -f "$skill" ]] || continue
    grep -q 'promote.sh --short-title' "$skill" || { echo "  $skill: promote.sh --short-title 미참조" >&2; rc=1; }
    grep -q 'promote_rollback.sh' "$skill" || { echo "  $skill: promote_rollback.sh 미참조" >&2; rc=1; }
    # 발행 짝: 자동 기동한 호출 세션은 감시를 띄우고(§3), 작업 세션은 큐에 요청한다(§6).
    # 한쪽이 빠지면 요청이 큐에 남은 채 아무도 허가하지 않는다.
    grep -q 'rd publish watch` 를 백그라운드로 실행한다' "$skill" || { echo "  $skill: §3 호출 세션 발행 감시 지시 없음" >&2; rc=1; }
    # 데몬 등록 성공 때는 옛 감시를 걸지 않는다는 지시가 같은 항목(한 줄) 안에 함께 있어야 한다.
    grep '감시: 공유 데몬에 등록했습니다' "$skill" | grep -q '감시를 따로 걸지 않는다' || { echo "  $skill: 데몬 등록 성공 때 옛 감시를 걸지 않는 지시 없음" >&2; rc=1; }
    grep -q 'rd publish request` 를 실행한다' "$skill" || { echo "  $skill: §6 발행 요청 지시 없음" >&2; rc=1; }

    # 승격 명령 계약은 별도 스크립트가 판정한다 — 인라인이면 테스트가 그 로직을
    # 재사용할 수 없어 "검사가 실제로 오용을 잡는가" 를 자동으로 확인할 수 없다
    # fixture 회귀는 test_task_cli.sh 에 있다.
    if ! bash "${SCRIPT_DIR}/check_autopilot_promote_contract.sh" "$skill"; then
      echo "  $skill: 승격 명령 계약 위반 (위 사유 참조)" >&2
      rc=1
    fi
  done
  return $rc
}

# 무인 진입 계약 정합: SKILL.md 무인 섹션 마커 + wrapper 존재.
autopilot_headless_entry_check() {
  # 배포 사본은 필수, _ROOT_FILES 정본은 설치본에 없는 것이 정상이라 선택이다.
  local rc=0 skill skill_root="${SCRIPT_DIR}/../claude_skills/autopilot/SKILL.md"
  [[ -f "$skill_root" ]] || { echo "  $skill_root: 필수 파일 부재" >&2; rc=1; }
  for skill in \
    "$skill_root" \
    "${SCRIPT_DIR}/../../_ROOT_FILES/rd-workflow/claude_skills/autopilot/SKILL.md"; do
    [[ -f "$skill" ]] || continue
    grep -q 'RD_AUTOPILOT_FR' "$skill"           || { echo "  $skill: RD_AUTOPILOT_FR 미참조" >&2; rc=1; }
    grep -q 'RD_AUTOPILOT_OUTCOME_FILE' "$skill"  || { echo "  $skill: RD_AUTOPILOT_OUTCOME_FILE 미참조" >&2; rc=1; }
    grep -q 'queue-empty' "$skill"                || { echo "  $skill: queue-empty 미참조" >&2; rc=1; }
    grep -q 'queue-blocked' "$skill"              || { echo "  $skill: queue-blocked 미참조" >&2; rc=1; }
    grep -q 'blocked:' "$skill"                   || { echo "  $skill: blocked:<reason> 미참조" >&2; rc=1; }
    grep -q '결과 대기 규율' "$skill"             || { echo "  $skill: 결과 대기 규율 절 미존재" >&2; rc=1; }
    grep -q 'run_in_background' "$skill"          || { echo "  $skill: run_in_background 금지 규율 미참조" >&2; rc=1; }
    grep -q 'resume' "$skill"                     || { echo "  $skill: resume 토큰 미참조" >&2; rc=1; }
    grep -q 'BASH_DEFAULT_TIMEOUT_MS' "$skill"    || { echo "  $skill: wrapper timeout 상향(BASH_DEFAULT_TIMEOUT_MS) 미참조" >&2; rc=1; }
    grep -q 'WAIT_TIMEOUT' "$skill"                || { echo "  $skill: 어댑터 watchdog(WAIT_TIMEOUT) 중첩 타이머 규율 미참조" >&2; rc=1; }
    grep -q '진행 신호' "$skill"                   || { echo "  $skill: 긴 대기 진행 신호 규율 미참조" >&2; rc=1; }
    # promote 직후 launch 결과 처리 — 무인 실행은 항상 none 이므로 이 세션이 worktree 로
    # 이동해 이어가야 한다. 이 지시가 빠지면 기본 브랜치 체크아웃에 구현이 쌓인다
    # (2026-09-24 batch-headless-promote-session-launch). 사람만 읽는 지시라 런타임
    # 테스트로는 잡히지 않아 앵커로 고정한다.
    grep -q '세션 기동 결과' "$skill"              || { echo "  $skill: promote 직후 launch 결과 처리 절 미존재" >&2; rc=1; }
    grep -q 'resolve-launch' "$skill"              || { echo "  $skill: launch unknown 확정(resolve-launch) 지시 미존재" >&2; rc=1; }
  done
  local wrapper="${SCRIPT_DIR}/autopilot_headless.sh"
  [[ -f "$wrapper" ]] || { echo "  autopilot_headless.sh 부재" >&2; rc=1; }
  return $rc
}

# SKILL.md frontmatter 무결성 — 의존성 없이 검사한다 (PyYAML 부재 환경).
# 규약: 1행이 `---`, 닫는 `---` 존재, 블록 내 각 행은 `키: 값` 또는 2칸 이상 들여쓴 연속행,
# `name`·`description` 키 필수.
_skill_frontmatter_ok() {  # $1=SKILL.md 경로
  awk '
    NR==1 { if ($0 != "---") { print "  1행이 --- 가 아님" > "/dev/stderr"; exit 1 } ; next }
    $0 == "---" { closed=1; exit 0 }
    /^[a-z][a-z0-9-]*:( |$)/ { key=$0; sub(/:.*/,"",key); seen[key]=1; next }
    /^  +[^ ]/ { next }
    /^[[:space:]]*$/ { next }
    { printf "  frontmatter 규약 밖 행: %s\n", $0 > "/dev/stderr"; exit 1 }
    END {
      if (!closed) { print "  닫는 --- 부재" > "/dev/stderr"; exit 1 }
      if (!seen["name"]) { print "  name 키 부재" > "/dev/stderr"; exit 1 }
      if (!seen["description"]) { print "  description 키 부재" > "/dev/stderr"; exit 1 }
    }
  ' "$1"
}

# 한 트리의 판정표 정합. 토폴로지 판정을 하지 않는다 — 불변 대상만 무조건 검사하고,
# 배치가 갈리는 tpl·publish·fr-do-all 은 "있으면 플래그가 있어야 한다" 로 조건부 검사한다.
# 미러 일치는 build_template.sh verify 소유이므로 여기서 비교하지 않는다.
_skill_flag_scan() {  # $1=SKILL.md → "<frontmatter 안 키 개수>\t<값들을 | 로 이은 문자열>" (frontmatter 없으면 -1)
  # 값 하나만 보면 "빈 키 + true 중복" 처럼 키가 여러 개인 위반을 통과시킨다. 개수도 함께 돌려준다.
  awk '
    NR==1 { if ($0 != "---") { bad=1; exit } ; next }
    !closed && $0 == "---" { closed=1; exit }
    !closed && /^disable-model-invocation:/ {
      n++
      v=$0; sub(/^disable-model-invocation:[[:space:]]*/, "", v); sub(/[[:space:]]+$/, "", v)
      acc = (n==1 ? v : acc "|" v)
    }
    END { if (bad) print "-1\t"; else printf "%d\t%s\n", n+0, acc }
  ' "$1"
}

_skill_manual_guard_tree() {  # $1=트리 경로 — 단계 전환 skill(full 6개·lite 3개)이 각각 정확히 1개, 그리고 모두 문자 단위로 동일한지
  local tree="$1" name f rc=0 c uniq
  local -a guarded=(request-to-reviewed-plan final-diff-review small-task-implement)
  # lite 빌드에 없는 skill 은 full 에서만 요구한다 (rules.conf [lite-exclude]).
  local -a files=()
  for name in "${guarded[@]}"; do
    f="$tree/$name/SKILL.md"
    [[ -f "$f" ]] || { echo "  $f: 필수 파일 부재" >&2; return 1; }
    files+=("$f")
    # 합계만 보면 "한 파일에 2개 + 다른 파일에 0개" 가 통과한다. 파일별로 센다.
    c=$(grep -c '^`manual` 모드에서는' "$f" || true)
    if [[ "$c" != "1" ]]; then
      echo "  $f: manual 자기 점검 문장이 ${c}개 — 정확히 1개여야 한다 (AUTONOMY.md 「실행 모드와 skill 호출 권한」)" >&2
      rc=1
    fi
  done
  uniq=$(grep -h '^`manual` 모드에서는' "${files[@]}" | LC_ALL=C sort -u | wc -l | tr -d ' ')
  if [[ "$uniq" != "1" ]]; then
    echo "  manual 자기 점검 문장이 ${uniq}종 — ${#guarded[@]}곳이 문자 단위로 동일해야 한다" >&2
    rc=1
  fi
  return $rc
}

_skill_authority_tree() {  # $1=트리 경로
  local tree="$1" rc=0 name f scan cnt val
  # 호출 가능으로 고정할 12개 — 제거 8 + 판정표의 "변경 없음" 3 + fr-groom (플래그가 다시 붙는 회귀도 잡는다)
  # lite 빌드에 없는 skill(rules.conf [lite-exclude])은 full 에서만 요구한다 — lite 는 7개, 유지 대상 없음.
  local -a must_absent=(request-to-reviewed-plan final-diff-review small-task-implement fr fr-groom \
                        autopilot workflow-router brainstorming)
  local -a keep_always=()
  local -a keep_if_present=(tpl publish fr-do-all)
  [[ -d "$tree" ]] || { echo "  $tree: 필수 디렉터리 부재" >&2; return 1; }
  for name in "${must_absent[@]}"; do
    f="$tree/$name/SKILL.md"
    [[ -f "$f" ]] || { echo "  $f: 필수 파일 부재" >&2; rc=1; continue; }
    scan=$(_skill_flag_scan "$f"); cnt=${scan%%$'\t'*}
    if [[ "$cnt" != "0" && "$cnt" != "-1" ]]; then
      echo "  $f: 호출 가능이어야 하는데 frontmatter 에 disable-model-invocation 키 ${cnt}개 잔존 (AUTONOMY.md 「실행 모드와 skill 호출 권한」)" >&2
      rc=1
    fi
    _skill_frontmatter_ok "$f" || { echo "  $f: frontmatter 무결성 위반" >&2; rc=1; }
  done
  for name in ${keep_always[@]+"${keep_always[@]}"}; do
    f="$tree/$name/SKILL.md"
    [[ -f "$f" ]] || { echo "  $f: 유지 대상 필수 파일 부재" >&2; rc=1; continue; }
    scan=$(_skill_flag_scan "$f"); cnt=${scan%%$'\t'*}; val=${scan#*$'\t'}
    if [[ "$cnt" != "1" || "$val" != "true" ]]; then
      echo "  $f: 유지 대상인데 frontmatter 의 disable-model-invocation 이 「키 1개 · 값 true」 가 아님 (키 ${cnt}개, 값 '${val}')" >&2
      rc=1
    fi
    _skill_frontmatter_ok "$f" || { echo "  $f: frontmatter 무결성 위반" >&2; rc=1; }
  done
  for name in "${keep_if_present[@]}"; do
    f="$tree/$name/SKILL.md"
    [[ -f "$f" ]] || continue   # ROOT_SKIP·ROOT_ONLY 로 토폴로지마다 유무가 갈린다 (부재는 정상)
    scan=$(_skill_flag_scan "$f"); cnt=${scan%%$'\t'*}; val=${scan#*$'\t'}
    if [[ "$cnt" != "1" || "$val" != "true" ]]; then
      echo "  $f: 유지 대상인데 frontmatter 의 disable-model-invocation 이 「키 1개 · 값 true」 가 아님 (키 ${cnt}개, 값 '${val}')" >&2
      rc=1
    fi
    _skill_frontmatter_ok "$f" || { echo "  $f: frontmatter 무결성 위반" >&2; rc=1; }
  done
  _skill_manual_guard_tree "$tree" || rc=1
  return $rc
}

# 설치본(루트) 판정 — 모든 설치본에서 실행된다 (청중 consumer).
skill_invocation_authority_check() {
  _skill_authority_tree "${SCRIPT_DIR}/../claude_skills"
}

# 정본 판정 — 개발 저장소 전용 (청중 dev-only). 청중은 사람이 넘기는 모드이므로
# `all` 모드의 소비 프로젝트에서도 실행된다 — 정본 부재는 실패가 아니라 통과로 넘긴다
# (autopilot_skill_lifecycle_check 의 "정본은 설치본에 없는 것이 정상" 처리와 같다).
skill_invocation_canon_check() {
  local canon="${SCRIPT_DIR}/../../_ROOT_FILES/rd-workflow/claude_skills"
  [[ -d "$canon" ]] || { _selftest_skip_optional "정본 트리 없음 — 설치본"; return $?; }
  _skill_authority_tree "$canon"
}


# ---- hook 경로 표기 검사 3종 ----
# 파싱 규약: rd-workflow-workspace/specs/changes/2026-08-07-0825-guard-hook-path-resolution-change-spec.md §2.4
# 같은 규약의 다른 구현: scripts/build_template.sh extract_hook_paths() — 규약 변경 시 양쪽을 함께 고친다.

# 설치본과 정본 양쪽에서 같은 저장소 root 를 얻는다.
#   설치본: <repo>/rd-workflow/scripts   → ../.. = <repo>
#   정본:   <repo>/_ROOT_FILES/rd-workflow/scripts → ../.. = <repo>/_ROOT_FILES → 한 단계 더
# 정본(`<repo>/_ROOT_FILES/rd-workflow/scripts`)과 설치본(`<repo>/rd-workflow/scripts`)에서
# 같은 저장소 root 를 반환한다.
#
# 이름만 보고 판정하면 저장소 디렉터리 자체가 `_ROOT_FILES` 인 설치본을 정본으로 오인한다
# (두 경우의 경로 모양이 완전히 같아 경로만으로는 구분되지 않는다). 부모가 실제 dev repo 인지를
# 빌더 존재로 확인한다 — `scripts/build_template.sh` 는 dev repo 전용이라 배포본에 없다.
_hook_repo_root() {
  local two_up; two_up="$(cd "${SCRIPT_DIR}/../.." && pwd)"
  if [[ "$(basename "$two_up")" == "_ROOT_FILES" ]] \
     && [[ -f "$(dirname "$two_up")/scripts/build_template.sh" ]]; then
    dirname "$two_up"
  else
    printf '%s\n' "$two_up"
  fi
}

# 개발 저장소(템플릿 정본 저장소)인지 — 빌더 `scripts/build_template.sh` 나 정본 트리 `_ROOT_FILES/rd-workflow/` 가
# 있으면 개발 저장소다. 배포본에는 둘 다 없다. 판정을 검사 대상(`scripts/`·`_ROOT_FILES/`) 하나에만 걸면 그 디렉터리가
# 빠진 개발 트리가 배포본으로 보여 FAIL 대신 건너뛴다. 사용: _selftest_is_dev_repo "<저장소 루트>"
_selftest_is_dev_repo() { [[ -f "${1}/scripts/build_template.sh" || -d "${1}/_ROOT_FILES/rd-workflow" ]]; }

# `_hook_repo_root()` 가 정본·설치본 양쪽 레이아웃에서 프로젝트 루트를 맞히는지 검사한다.
# 검사 함수(canonical)를 직접 부르지 않는 이유: 그 함수는 TASK·STATE·문서를 함께 읽어
# 실패 원인이 섞인다. 경로 계산의 정확성만 고립해 본다.
root_dir_layout_check() {
  local rc=0 tmp got want
  tmp="$(mktemp -d "${_SELFTEST_WDIR}/check.XXXXXX")" || { echo "root_dir_layout_check: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  [[ -n "$tmp" && -d "$tmp" ]] || { echo "root_dir_layout_check: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; return 1; }

  # (a) 정본 레이아웃: <repo>/_ROOT_FILES/rd-workflow/scripts + <repo>/scripts/build_template.sh
  mkdir -p "${tmp}/repo/_ROOT_FILES/rd-workflow/scripts" "${tmp}/repo/scripts"
  : > "${tmp}/repo/scripts/build_template.sh"
  # (b) 설치본 레이아웃: <proj>/rd-workflow/scripts
  mkdir -p "${tmp}/proj/rd-workflow/scripts"
  # (c) 함정: 저장소 디렉터리 이름 자체가 _ROOT_FILES (build_template.sh 없음)
  mkdir -p "${tmp}/_ROOT_FILES/rd-workflow/scripts"

  got="$( SCRIPT_DIR="${tmp}/repo/_ROOT_FILES/rd-workflow/scripts"; _hook_repo_root )"
  want="$(cd "${tmp}/repo" && pwd)"
  if [[ "$got" != "$want" ]]; then
    echo "  정본 레이아웃 불일치: got='${got}' want='${want}'" >&2; rc=1
  fi

  got="$( SCRIPT_DIR="${tmp}/proj/rd-workflow/scripts"; _hook_repo_root )"
  want="$(cd "${tmp}/proj" && pwd)"
  if [[ "$got" != "$want" ]]; then
    echo "  설치본 레이아웃 불일치: got='${got}' want='${want}'" >&2; rc=1
  fi

  got="$( SCRIPT_DIR="${tmp}/_ROOT_FILES/rd-workflow/scripts"; _hook_repo_root )"
  want="$(cd "${tmp}/_ROOT_FILES" && pwd)"
  if [[ "$got" != "$want" ]]; then
    echo "  이름만 _ROOT_FILES 인 경우 불일치: got='${got}' want='${want}'" >&2; rc=1
  fi

  [[ -n "$tmp" ]] && rm -rf "$tmp"
  return "$rc"
}

# dev-only mktemp 가드 스텝 셋이 배포본 레이아웃(<proj>/rd-workflow/scripts, 빌더 없음)에서 실패하지 않고
# 건너뛰는지 본다(Issue 64). 개발 저장소에서는 이 스텝들이 실제 스캔으로 돌아 소비 프로젝트 경로를 지나지 않으므로,
# 이 검사가 없으면 소비 프로젝트에서만 나는 고정 FAIL 이 다시 들어와도 개발 저장소의 self_test 는 모른다.
# 소비 프로젝트 배치에서 배포 mktemp 스텝 둘(shell·file)의 검사 범위를 본다(Issue 69). 배포 파일 목록이 있으면 목록 밖
# 파일과 TEMPLATE_STUB 없는 build.sh 는 검사하지 않고, 목록 안 파일·stub 의 위반은 template-violation 으로 잡아야 한다.
# 목록이 없으면 지금처럼 전부 검사한다. 개발 저장소에는 목록이 없어 이 경로를 지나지 않으므로 여기서 본다.
# 실패 사례는 사유와 위반 경로까지 확인해 다른 사유(scanner-error 등)의 실패를 검출로 오인하지 않는다.
_mktemp_consumer_scope_check() {  # $1=임시 루트
  local root="$1" rc=0 c f out
  local good='t="$(mktemp -d)" || { echo fail >&2; exit 1; }'$'\n''u="$(mktemp)" || exit 1'   # mktemp-scan: literal
  local bad='v="$(mktemp -d)"'$'\n''w="$(mktemp)"'                                         # mktemp-scan: literal
  for c in list tplbad stub nolist; do
    mkdir -p "${root}/cons_${c}/rd-workflow/scripts"
    f="${root}/cons_${c}/rd-workflow/scripts"
    printf '#!/usr/bin/env bash\n%s\n' "$good" > "${f}/tpl.sh"
    printf '#!/usr/bin/env bash\n%s\n' "$bad" > "${f}/e2e.sh"
    printf '#!/usr/bin/env bash\n%s\n' "$bad" > "${f}/build.sh"
    [[ "$c" == "tplbad" ]] && printf '%s\n' "$bad" >> "${f}/tpl.sh"
    [[ "$c" == "stub" ]] && printf '#!/usr/bin/env bash\n# TEMPLATE_STUB\n%s\n' "$bad" > "${f}/build.sh"
    [[ "$c" == "nolist" ]] || printf '%s\n' '# rd-workflow template files v1' rd-workflow/scripts/build.sh rd-workflow/scripts/tpl.sh \
      > "${root}/cons_${c}/rd-workflow/TEMPLATE_FILES"
  done
  for f in mktemp_guard_scan_shell mktemp_guard_scan_file; do
    for c in list tplbad stub nolist; do
      out="$( SCRIPT_DIR="${root}/cons_${c}/rd-workflow/scripts"; "$f" 2>&1 )"
      case "$c" in
        list)
          [[ "$out" == *"result=pass"*"excluded_test_files=2 "* ]] \
            || { echo "  [${c}] ${f}: 목록 밖·stub 아닌 파일을 빼고 통과해야 합니다: ${out}" >&2; rc=1; } ;;
        tplbad|stub|nolist)
          local want="tpl.sh"
          [[ "$c" == "stub" ]] && want="build.sh"
          [[ "$c" == "nolist" ]] && want="e2e.sh"
          if [[ "$out" != *"reason=template-violation"* || "$out" != *"/${want}:"* ]]; then
            echo "  [${c}] ${f}: template-violation 과 ${want} 위반이어야 합니다: ${out}" >&2; rc=1
          elif [[ "$c" != "nolist" && ( "$out" == *"/e2e.sh:"* || ( "$c" == "tplbad" && "$out" == *"/build.sh:"* ) ) ]]; then
            echo "  [${c}] ${f}: 목록 밖·stub 아닌 파일의 위반을 보고했습니다: ${out}" >&2; rc=1
          fi ;;
      esac
    done
  done
  return "$rc"
}

mktemp_dev_steps_installed_layout_check() {
  local rc=0 tmp f out
  tmp="$(mktemp -d "${_SELFTEST_WDIR}/check.XXXXXX")" || { echo "mktemp_dev_steps_installed_layout_check: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  [[ -n "$tmp" && -d "$tmp" ]] || { echo "mktemp_dev_steps_installed_layout_check: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  mkdir -p "${tmp}/proj/rd-workflow/scripts"
  for f in mktemp_guard_scan_dev_shell mktemp_guard_scan_dev_file mktemp_guard_scan_canon_snippet; do
    if ! out="$( SCRIPT_DIR="${tmp}/proj/rd-workflow/scripts"; _SELFTEST_STEP_PICKED=0; "$f" 2>&1 )"; then
      echo "  배포본 레이아웃에서 ${f} 가 실패했습니다 (건너뛰어야 합니다):" >&2
      printf '%s\n' "$out" | sed -n '1,3s/^/    /p' >&2
      rc=1
    elif [[ "$out" != *"skip: dev repo 아님"* ]]; then
      echo "  배포본 레이아웃에서 ${f} 가 건너뜀을 알리지 않았습니다: ${out}" >&2
      rc=1
    fi
  done
  # 개발 트리에서 검사 대상 디렉터리가 빠지면 건너뛰지 않고 FAIL 이어야 합니다 — 정본 트리는 있고 루트 scripts/ 가 없는 배치.
  mkdir -p "${tmp}/dev/_ROOT_FILES/rd-workflow/scripts" "${tmp}/dev/rd-workflow/scripts"
  for f in mktemp_guard_scan_dev_shell mktemp_guard_scan_dev_file; do
    if out="$( SCRIPT_DIR="${tmp}/dev/rd-workflow/scripts"; _SELFTEST_STEP_PICKED=0; "$f" 2>&1 )"; then
      echo "  scripts/ 가 빠진 개발 트리에서 ${f} 가 통과했습니다 (FAIL 이어야 합니다): ${out}" >&2
      rc=1
    fi
  done
  _mktemp_consumer_scope_check "$tmp" || rc=1
  rm -rf "$tmp"
  return "$rc"
}

# archive·발행 테스트가 시험용 저장소에 넣을 .gitignore 를 고르는 경로(`_template_gitignore.sh`)를 소비 프로젝트 배치에서
# 확인한다(Issue 62). 막는 실수: 호스트 프로젝트 루트의 .gitignore(프로젝트가 고친 것)를 고르는 것 — 사본이 있으면 사본,
# 사본이 없으면 호스트로 돌아가지 않고 실패, 빌드 전 정본 트리에서만 정본 .gitignore.
template_gitignore_layout_check() {
  local rc=0 tmp out
  tmp="$(mktemp -d "${_SELFTEST_WDIR}/check.XXXXXX")" || { echo "template_gitignore_layout_check: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  [[ -n "$tmp" && -d "$tmp" ]] || { echo "template_gitignore_layout_check: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  tmp="$(cd "$tmp" && pwd)"
  mkdir -p "${tmp}/proj/rd-workflow/scripts/fixtures" "${tmp}/dev/_ROOT_FILES/rd-workflow/scripts"
  printf 'rd-workflow-workspace/handoffs/\n' > "${tmp}/proj/.gitignore"
  printf '.worktrees/\n' > "${tmp}/proj/rd-workflow/scripts/fixtures/template.gitignore"
  printf '.worktrees/\n' > "${tmp}/dev/_ROOT_FILES/.gitignore"
  # shellcheck source=/dev/null
  source "${SCRIPT_DIR}/_template_gitignore.sh" || { rm -rf "$tmp"; return 1; }
  out="$(rd_template_gitignore "${tmp}/proj/rd-workflow/scripts" 2>/dev/null)"
  if [[ "$out" != "${tmp}/proj/rd-workflow/scripts/fixtures/template.gitignore" ]]; then
    echo "  소비 프로젝트 배치: 템플릿 사본이 아니라 [${out}] 를 골랐습니다" >&2; rc=1
  fi
  rm -f "${tmp}/proj/rd-workflow/scripts/fixtures/template.gitignore"
  if out="$(rd_template_gitignore "${tmp}/proj/rd-workflow/scripts" 2>/dev/null)"; then
    echo "  사본이 없는 소비 프로젝트 배치: 실패하지 않고 [${out}] 를 골랐습니다(호스트 .gitignore 금지)" >&2; rc=1
  fi
  out="$(rd_template_gitignore "${tmp}/dev/_ROOT_FILES/rd-workflow/scripts" 2>/dev/null)"
  if [[ "$out" != "${tmp}/dev/_ROOT_FILES/.gitignore" ]]; then
    echo "  빌드 전 정본 트리: 정본 .gitignore 가 아니라 [${out}] 를 골랐습니다" >&2; rc=1
  fi
  rm -rf "$tmp"
  return "$rc"
}

# 테스트를 소비 프로젝트 모양 배치에서 돌린다 — 호스트 프로젝트 루트 .gitignore 가 rd-workflow-workspace/handoffs/ 를
# 무시하는 배치(Issue 62). 개발 저장소에서는 rd-workflow/ 를 임시 호스트로 복사해 그 안에서 돌리고, 소비 프로젝트에서는
# 이미 그 배치이므로 제자리에서 돌린다. archive fixture 가 호스트 .gitignore 를 복사하면 개발 저장소에서도 FAIL 한다.
# 실행 횟수는 그대로이고 복사(rd-workflow/ 전체)만 더한다. 사용: _selftest_run_in_consumer_layout <scripts 아래 상대 경로>
_selftest_run_in_consumer_layout() {
  local root tmp tg rc=0
  root="$(_hook_repo_root)" || { echo "  저장소 루트를 찾지 못했습니다" >&2; return 1; }
  if ! _selftest_is_dev_repo "$root"; then
    bash "${SCRIPT_DIR}/$1" "${@:2}"; return $?
  fi
  # 템플릿 .gitignore 는 헬퍼로 고른다. 빌드한 루트에서는 빌드 사본이고, 정본 트리(_ROOT_FILES/rd-workflow/scripts)에서
  # 직접 부르면 사본이 없으므로 정본 .gitignore 다.
  # shellcheck source=/dev/null
  source "${SCRIPT_DIR}/_template_gitignore.sh" || return 1
  tg="$(rd_template_gitignore "$SCRIPT_DIR")" || return 1
  tmp="$(mktemp -d "${_SELFTEST_WDIR}/check.XXXXXX")" || { echo "_selftest_run_in_consumer_layout: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  [[ -n "$tmp" && -d "$tmp" ]] || { echo "_selftest_run_in_consumer_layout: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  mkdir -p "${tmp}/proj" || { rm -rf "$tmp"; return 1; }
  cp -R "${SCRIPT_DIR}/.." "${tmp}/proj/rd-workflow" || { echo "  rd-workflow/ 를 임시 호스트로 복사하지 못했습니다" >&2; rm -rf "$tmp"; return 1; }
  # 임시 호스트 안의 테스트도 rd_template_gitignore 로 사본을 찾는다. 정본에서 복사하면 사본이 없으므로 빌드와 같은 자리에 넣는다.
  mkdir -p "${tmp}/proj/rd-workflow/scripts/fixtures" && cp "$tg" "${tmp}/proj/rd-workflow/scripts/fixtures/template.gitignore" \
    || { echo "  임시 호스트에 템플릿 .gitignore 사본을 넣지 못했습니다(원본: ${tg})" >&2; rm -rf "$tmp"; return 1; }
  { cat "$tg" && printf 'rd-workflow-workspace/handoffs/\n'; } > "${tmp}/proj/.gitignore" \
    || { echo "  임시 호스트 .gitignore 를 만들지 못했습니다(템플릿: ${tg})" >&2; rm -rf "$tmp"; return 1; }
  git init -q "${tmp}/proj" 2>/dev/null || { rm -rf "$tmp"; return 1; }
  bash "${tmp}/proj/rd-workflow/scripts/$1" "${@:2}" || rc=$?
  rm -rf "$tmp"
  return "$rc"
}

# settings.json → repo 상대 경로 (규약 P2). registry 계약 밖 값은 제외한다.
_hook_extract_paths() {  # $1=settings.json
  sed -n 's/.*"command"[[:space:]]*:[[:space:]]*"bash \(.*\)".*/\1/p' "$1" \
    | sed -e 's|^\\"\${CLAUDE_PROJECT_DIR:-\.}\\"/||' \
    | grep -E '^rd-workflow/scripts/hooks/[A-Za-z0-9_.-]+\.sh$'
}

# settings.json → 실행 가능한 command 원문 (JSON 이스케이프 해제)
_hook_extract_commands() {  # $1=settings.json
  sed -n 's/.*"command"[[:space:]]*:[[:space:]]*"bash \(.*\)".*/bash \1/p' "$1" \
    | sed 's/\\"/"/g'
}

# bash hook command 항목 수 (규약 P4 — 행 수가 아니라 항목 수).
# no-match(0건)는 정상이다. grep status 1 이 set -o pipefail 하에서 대입문을 실패시키므로 흡수한다.
_hook_count_commands() {  # $1=settings.json
  { grep -o '"command"[[:space:]]*:[[:space:]]*"bash ' "$1" || true; } | wc -l | tr -d '[:space:]'
}

# 규약 P6 — 값이 키와 같은 행에서 시작해야 한다. 다음 행으로 넘어간 항목은 계수·추출 양쪽에서
# 함께 누락되어 P4 대조를 통과하므로, `"command"` 키 총수와 대조해 별도로 잡는다.
# 키 총수는 개행을 공백으로 정규화한 뒤 센다 — 키와 콜론 사이 개행도 command 1건이므로,
# 행 단위로 세면 그 변형이 키 계수에서도 함께 사라져 대조를 통과한다.
_hook_count_command_keys() {  # $1=settings.json
  { tr '\n' ' ' < "$1" | grep -o '"command"[[:space:]]*:' || true; } | wc -l | tr -d '[:space:]'
}
_hook_count_inline_values() {  # $1=settings.json
  { grep -o '"command"[[:space:]]*:[[:space:]]*"' "$1" || true; } | wc -l | tr -d '[:space:]'
}

# 검사 대상 목록. 배포본에는 _ROOT_FILES/ 와 scripts/ 가 없다.
# 루트 설정만 필수로 두고 나머지는 선택으로 둔다 — 전부 선택이면 대상이 모두 사라져도 0건 검사로 거짓 통과한다.
_hook_settings_targets() {  # 출력: "<REQUIRED|OPTIONAL> <path>"
  local root; root="$(_hook_repo_root)"
  echo "REQUIRED ${root}/.claude/settings.json"
  echo "OPTIONAL ${root}/_ROOT_FILES/.claude/settings.json"
  echo "OPTIONAL ${root}/scripts/build-rules/lite-overrides/.claude/settings.json"
}

# hook command 를 원문 그대로 실행해 대상 도달을 양성 증명한다 (§2.5.2).
# 검증 대상은 "경로 해석"이며 hook 판정 로직이 아니다 (후자는 hooks/test_*.sh 담당).
# 명령을 수정하지 않고 파일시스템을 대역으로 세우므로 prefix·따옴표를 우회할 수 없다.
hook_path_reachability_check() {
  local rc=0 kind settings probe_base
  probe_base="$(mktemp -d "${_SELFTEST_WDIR}/check.XXXXXX")" || { echo "hook_path_reachability_check: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  [[ -n "$probe_base" && -d "$probe_base" ]] || { echo "hook_path_reachability_check: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  while read -r kind settings; do
    if [[ ! -f "$settings" ]]; then
      [[ "$kind" == "REQUIRED" ]] && { echo "  $settings: 필수 파일 부재" >&2; rc=1; }
      continue
    fi
    _hook_probe_settings "$settings" "$probe_base" || rc=1
  done < <(_hook_settings_targets)
  [[ -n "$probe_base" ]] && rm -rf "$probe_base"
  return $rc
}

# 배포된 hook(rd-workflow/scripts/hooks/*.sh, `_`/`test_` 접두 제외)이 루트
# .claude/settings.json 에 등록됐는지 역방향으로 대조한다(§2.5.2 도달 증명의 반대 방향).
# 미등록은 신호 전용(exit 0), 검사 자체 실행 오류만 exit 2.
root_settings_hook_registration_check() {
  local root
  root="$(cd "${SCRIPT_DIR}/../.." && pwd)"
  bash "${SCRIPT_DIR}/check_root_settings_hook_registration.sh" --root "$root"
  local rc=$?
  [[ "$rc" -ne 0 ]] && echo "  check_root_settings_hook_registration.sh: 검사 실행 오류 (rc=${rc})" >&2
  return $rc
}

# $1=settings.json $2=probe base dir
_hook_probe_settings() {
  local settings="$1" probe_base="$2"
  local rc=0 idx=0 n_paths=0 n_cmds=0 rel cmd
  local probe_root="${probe_base}/rd probe root"   # 공백 포함 — 따옴표 처리까지 증명한다
  local marker_dir="${probe_base}/markers"
  mkdir -p "$probe_root" "$marker_dir"

  # bash 3.2 — mapfile 없음. 임시 파일로 인덱스 접근을 만든다.
  local paths_f="${probe_base}/p.$$" cmds_f="${probe_base}/c.$$"
  _hook_extract_paths "$settings" > "$paths_f"
  _hook_extract_commands "$settings" > "$cmds_f"
  n_paths="$(wc -l < "$paths_f" | tr -d '[:space:]')"
  n_cmds="$(wc -l < "$cmds_f" | tr -d '[:space:]')"

  if [[ "$n_paths" -eq 0 ]]; then
    echo "  $settings: hook 경로 추출 0건 (파싱 규약 확인 필요)" >&2
    return 1
  fi
  # 규약 P4 — 항목 수와 추출 수가 다르면 규약 밖 command 가 있다.
  local n_items; n_items="$(_hook_count_commands "$settings")"
  if [[ "$n_items" -ne "$n_paths" ]]; then
    echo "  $settings: bash command 항목 ${n_items}건 / 추출 ${n_paths}건 — 규약 밖 command 존재" >&2
    rc=1
  fi
  # 규약 P6 — 값이 다음 행으로 넘어간 항목은 계수·추출 양쪽에서 함께 누락되어 위 대조를 통과한다.
  # `"command"` 키 총수와 같은 행에서 값이 시작하는 수를 대조해 별도로 잡는다.
  local n_keys n_inline
  n_keys="$(_hook_count_command_keys "$settings")"
  n_inline="$(_hook_count_inline_values "$settings")"
  if [[ "$n_keys" -ne "$n_inline" ]]; then
    echo "  $settings: \"command\" 키 ${n_keys}건 / 같은 행에서 값 시작 ${n_inline}건 — 줄바꿈된 command 존재 (규약 P6)" >&2
    rc=1
  fi
  if [[ "$n_cmds" -ne "$n_paths" ]]; then
    echo "  $settings: command ${n_cmds}건 / 경로 ${n_paths}건 불일치" >&2
    return 1
  fi

  while [[ "$idx" -lt "$n_paths" ]]; do
    rel="$(sed -n "$((idx+1))p" "$paths_f")"
    cmd="$(sed -n "$((idx+1))p" "$cmds_f")"
    mkdir -p "${probe_root}/$(dirname "$rel")"
    printf '%s\n' '#!/usr/bin/env bash' \
      ': > "${RD_HOOK_PROBE_MARKER:?marker path required}"' 'exit 0' \
      > "${probe_root}/${rel}"

    _hook_probe_run "$settings" "$idx" inject   "$probe_root" "$marker_dir" "$cmd" || rc=1
    _hook_probe_run "$settings" "$idx" fallback "$probe_root" "$marker_dir" "$cmd" || rc=1
    idx=$((idx+1))
  done
  rm -f "$paths_f" "$cmds_f"
  return $rc
}

# 실행 전 marker 부재 확인 → 실행 → 그 실행이 marker 를 새로 만들었는지 확인.
# (설정 파일 × command × 케이스)마다 고유 marker 를 쓰므로 앞선 실행의 흔적을 성공으로 오판하지 않는다.
# $1=settings $2=idx $3=case $4=probe_root $5=marker_dir $6=cmd
_hook_probe_run() {
  local settings="$1" idx="$2" case_name="$3" probe_root="$4" marker_dir="$5" cmd="$6"
  local tag marker
  tag="$(printf '%s' "${settings}|${idx}|${case_name}" | tr -c 'A-Za-z0-9' '_')"
  marker="${marker_dir}/${tag}"

  if [[ -e "$marker" ]]; then
    echo "  $settings [#$idx/$case_name]: marker 사전 존재 — 검사 오염" >&2
    return 1
  fi

  # 중첩 전달 없이 subshell 에서 직접 실행한다 (§2.5.2-6).
  if [[ "$case_name" == "inject" ]]; then
    # 주입 케이스 — cwd 는 저장소 밖, CLAUDE_PROJECT_DIR 은 공백 포함 probe root
    ( cd / && CLAUDE_PROJECT_DIR="$probe_root" RD_HOOK_PROBE_MARKER="$marker" \
        sh -c "$cmd" ) </dev/null >/dev/null 2>&1
  else
    # 미주입 케이스 — 변수를 실제로 unset, cwd 는 probe root (현행 fallback 동등성)
    ( cd "$probe_root" && env -u CLAUDE_PROJECT_DIR RD_HOOK_PROBE_MARKER="$marker" \
        sh -c "$cmd" ) </dev/null >/dev/null 2>&1
  fi

  if [[ ! -f "$marker" ]]; then
    echo "  $settings [#$idx/$case_name]: 대상 미도달 — $cmd" >&2
    return 1
  fi
  return 0
}

# 추출한 상대 경로가 기준 root 아래 실재하는지 확인한다 (§2.5.3).
# lite override 는 대상이 아니다 — 설치 트리가 없어 기준 root 를 정할 수 없고,
# lite 산출물 기준 dangling 검사는 build_template.sh check_hook_registry 가 이미 수행한다.
# 차단은 반드시 `guard_deny` 를 거쳐야 합니다 — 계측이 새 가드에서 빠지지 않게 하는 장치.
#
# **왜 이 검사가 필요한가.** 원래는 `_guard_common.sh` 에 EXIT trap 을 달아 자동으로 덮으려
# 했으나 폐기했습니다 — 그 파일을 source 하는 `lifecycle/test_lifecycle.sh` 가 조용한 중단
# 센티넬 EXIT trap 을 쓰고, bash 는 EXIT trap 을 하나만 가지므로 서로 지웁니다. 자동 적용을
# 포기한 대가로 「빠뜨릴 수 있음」이 생겼고, 이 구조 검사가 그것을 막습니다.
#
# 과거 패턴의 잔존 grep 이 아니라 **현재 유효한 규약의 강제**입니다 — 새로 만드는 가드가
# 규약을 어기면 그 순간 실패해야 하고, 어긴 사실은 코드를 읽어서는 드러나지 않습니다.

# _gd_consume_shell_word <텍스트> — 선두의 "한 단어"를 삼키고 나머지를 stdout 으로
# 낸다. 셸의 인접 결합(따옴표 조각·맨 텍스트 조각이 공백 없이 붙으면 한 단어로
# 이어진다 — `"/dev/""null"` 은 `/dev/null` 한 단어)을 그대로 따라 한다. 공백·명령
# 구분자(`;`·`\|`·`&`·`)`)·리다이렉션 연산자(`>`·`<`)·따옴표 시작에서 멈춘다(turn 014
# 에서 두 사례로 재현 — 인접 따옴표 조각을 한 조각만 삼켜 나머지가 reason 으로
# 오인되거나, 리다이렉션 대상이 다음 리다이렉션 연산자까지 삼켜 그 뒤 정상 reason 을
# 놓쳤다).
_gd_consume_shell_word() {
  local s="$1"
  while true; do
    if [[ "$s" == \"* ]]; then
      if [[ "$s" =~ ^\"[^\"]*\" ]]; then s="${s:${#BASH_REMATCH[0]}}"; else s=""; break; fi
    elif [[ "$s" == \'* ]]; then
      if [[ "$s" =~ ^\'[^\']*\' ]]; then s="${s:${#BASH_REMATCH[0]}}"; else s=""; break; fi
    elif [[ "$s" =~ ^[^[:space:]\;\|\&\)\>\<\"\']+ ]]; then
      s="${s:${#BASH_REMATCH[0]}}"
    else
      break
    fi
  done
  printf '%s' "$s"
}

# _gd_segment_has_reason_arg <guard_deny 호출 하나의 직후 텍스트(다음 guard_deny 전까지)>
# — 선행 리다이렉션(선택 fd 숫자 + 연산자 + 대상 — 대상은 `_gd_consume_shell_word` 로
# 인접 조각까지 통째로 건너뜀)을 반복해서 건너뛴 뒤, 남는 **첫 토큰**이 비어있지 않은
# 따옴표(큰따옴표·작은따옴표) 문자열이면 0(인자 있음), 아니면 1(무인자)을 돌려준다.
# bash 3.2 의 `[[ =~ ]]`·`BASH_REMATCH` 로 위치 기반 파싱을 한다(간이 토크나이저 —
# 정규식 나열이 아니다).
#
# _gd_line_has_reason_arg_all <한 줄> — 그 줄에 있는 **모든** `guard_deny` 호출 각각을
# (다음 호출 전까지로 구간을 끊어) 독립적으로 판정한다. 전부 인자가 있으면 0, 하나라도
# 없으면 1.
#
# **왜 이런 형태인가 (guard-block-reason-identifier spec/plan review turn 002~014
# 이력).** 처음엔 "guard_deny 다음이 종결자·리다이렉션·빈 문자열이면 무인자"라는 부정
# 판정으로 시작했다. 리다이렉션 형태가 하나씩 발견될 때마다 종결자 목록에 예외를 끼워
# 넣었는데, 그때마다 위치·자릿수에 새로 의존하게 돼 turn 004·006 에서 계속 반례가
# 나왔다. turn 008 에서 판정을 긍정(따옴표 존재 여부)으로 뒤집었지만, "줄 전체에서
# 존재 여부만 보는" 것은 **위치**(어느 호출에 속하는가)를 버려 turn 010 에서 세 반례가
# 나왔다. 호출별 구간 분리 + 첫 토큰 판정으로 **순서**까지 반영했지만(turn 010), 대상
# 소비가 공백만 경계로 삼아 turn 012 에서 명령 구분자 누락이, turn 014 에서 인접
# 따옴표 조각·연속 리다이렉션 누락이 나왔다. 공통 원인은 "무엇이 한 단어의 끝인가"를
# 매번 다시 정의한 것이었다 — `_gd_consume_shell_word` 로 **단어 경계 판정을 한 곳에
# 모아** 리다이렉션 대상 소비와 첫 토큰 판정이 항상 같은 경계 규칙을 쓰게 했다.
# 27개 양성/음성 케이스(turn 002~014 에서 재현된 전부)로 재확인했고,
# `guard_deny_reason_detection_regression_check` 가 이 함수들을 회귀 검증한다.
_gd_segment_has_reason_arg() {
  local seg="$1"
  while true; do
    seg="${seg#"${seg%%[![:space:]]*}"}"
    if [[ "$seg" =~ ^[0-9]*(\>\>|\>\&|\>|\<\<\<|\<\<|\<) ]]; then
      seg="${seg:${#BASH_REMATCH[0]}}"
      seg="${seg#"${seg%%[![:space:]]*}"}"
      seg="$(_gd_consume_shell_word "$seg")"
      continue
    fi
    break
  done
  seg="${seg#"${seg%%[![:space:]]*}"}"
  if [[ "$seg" == \"* ]]; then
    [[ "$seg" =~ ^\"([^\"]+)\" ]] && return 0 || return 1
  elif [[ "$seg" == \'* ]]; then
    [[ "$seg" =~ ^\'([^\']+)\' ]] && return 0 || return 1
  else
    return 1
  fi
}

_gd_line_has_reason_arg_all() {
  local line="$1" remaining="$1" after seg violation=0
  while [[ "$remaining" == *guard_deny* ]]; do
    after="${remaining#*guard_deny}"
    seg="$after"
    case "$seg" in *guard_deny*) seg="${seg%%guard_deny*}" ;; esac
    _gd_segment_has_reason_arg "$seg" || violation=1
    remaining="$after"
  done
  [[ "$violation" == 0 ]]
}

guard_deny_convention_check() {
  local rc=0 root f base rel
  root="$(_hook_repo_root)"
  for base in "${root}" "${root}/_ROOT_FILES"; do
    [[ -d "${base}/rd-workflow/scripts/hooks" ]] || continue
    for f in "${base}"/rd-workflow/scripts/hooks/*.sh; do
      [[ -f "$f" ]] || continue
      rel="${f#${root}/}"
      case "${f##*/}" in
        test_*|_guard_common.sh) continue ;;   # 테스트와 헬퍼 정의 자신은 대상 아님
      esac
      # 주석을 뺀 실행 줄에서 맨 `exit 2` 를 찾습니다.
      if sed 's/#.*$//' "$f" | grep -qE '(^|[[:space:]);&|])exit[[:space:]]+2([[:space:]]|$)'; then
        echo "  ${rel}: 차단에 맨 'exit 2' 를 씁니다 — guard_deny 로 바꾸십시오 (차단 계측 누락)" >&2
        rc=1
      fi
      # 차단하는 가드라면 guard_deny 를 실제로 부르는지도 봅니다.
      if ! grep -q 'guard_deny' "$f"; then
        # 차단하지 않는 hook — 예외입니다. 새 hook 을 여기 넣을 때는 **차단하지 않음**이
        # 근거여야 합니다 (계측이 귀찮다는 것은 근거가 아닙니다).
        case "${f##*/}" in
          session_start.sh) : ;;               # 세션 시작 안내 — 차단 없음
          _compact_hint.sh) : ;;               # session_start.sh 가 source 하는 압축 안내 함수 — 차단 없음
          subagent_dispatch_display.sh) : ;;   # 구현 subagent 모델·effort 표시 — 차단 없음
          *) echo "  ${rel}: guard_deny 호출이 없습니다 — 차단 가드가 아니면 이 예외 목록에 추가하십시오" >&2; rc=1 ;;
        esac
      else
        # guard-block-reason-identifier: 이 저장소 스캔 범위(hooks/*.sh + _ROOT_FILES 사본,
        # test_*·_guard_common.sh 제외) 안의 모든 guard_deny 호출은 reason 식별자 인자를
        # 요구합니다. diff 기반 "신규"가 아니라 스캔에서 발견되는 전부에 적용하는 규약입니다
        # (외부 vendored 사본·소비 프로젝트의 extension 가드는 이 저장소 스캔 밖이라
        # 대상이 아니며, 그래서 `guard_deny` 시그니처 자체는 선택 인자로 남겨둡니다).
        # 판정은 `guard_deny` 를 포함하는 줄마다 `_gd_line_has_reason_arg_all` 로 한다
        # (위 정의 — 그 줄의 호출마다 구간을 끊어 각각 첫 토큰을 위치 기반으로 판정한다).
        _gd_violation=0
        while IFS= read -r _gd_line; do
          case "$_gd_line" in *guard_deny*) ;; *) continue ;; esac
          _gd_line_has_reason_arg_all "$_gd_line" || _gd_violation=1
        done <<EOF_GD
$(sed 's/#.*$//' "$f")
EOF_GD
        if [[ "$_gd_violation" == "1" ]]; then
          echo "  ${rel}: guard_deny 호출에 reason 식별자 인자가 없습니다 — guard_deny \"<가드 파일명>.<분기 토큰>\" 형식으로 넘기십시오" >&2
          rc=1
        fi
      fi
    done
  done
  return $rc
}

# guard_deny_reason_detection_regression_check — `_gd_line_has_reason_arg_all`(및 내부의
# `_gd_segment_has_reason_arg`) 자체의 회귀 검증 (guard-block-reason-identifier spec/plan
# review turn 008 요청: 수동 실행 기록이 아니라 실제 검사 로직에 연결된 Bash 3.2 회귀
# 테스트로 보존). 각 케이스는 turn 002~014 에서 실제로 재현된 오탐·누락 사례를 포함한다 —
# turn 010 의 4개(다른 분기 문자열 도용/서브셸+후속명령/따옴표 리다이렉션 대상/빈 첫 인자)가
# 판정을 "줄 전체 존재 여부"에서 "호출별 첫 토큰"으로 바꾼 계기이고, turn 012 의 3개(명령
# 구분자 도용)와 turn 014 의 2개(인접 따옴표 조각/연속 리다이렉션)가 단어 경계 판정을
# `_gd_consume_shell_word` 로 통합한 계기다.
guard_deny_reason_detection_regression_check() {
  # 배열로 케이스를 담는다 — bash 3.2 는 연관배열이 없지만 색인 배열은 된다. 단일
  # 문자열(단일따옴표)에 리터럴 `''`(빈 작은따옴표 케이스)를 안전하게 못 넣으므로
  # 각 원소를 "expect|label|line" 형태의 이중따옴표 문자열로 만든다(이중따옴표
  # 안에서는 작은따옴표가 그대로 리터럴이라 이스케이프가 필요 없다).
  local rc=0 line label expect got entry
  local -a _gd_cases=(
    "0|무인자|guard_deny"
    "0|세미콜론|guard_deny;"
    "0|세미콜론(공백)|guard_deny  ;"
    "0|서브셸|(guard_deny)"
    "0|리다이렉션(fd없음)|guard_deny >&2"
    "0|리다이렉션(fd 1자리)|guard_deny 2>/dev/null"
    "0|리다이렉션(fd>&2)|guard_deny 1>&2"
    "0|빈 큰따옴표|guard_deny \"\""
    "0|빈 작은따옴표|guard_deny ''"
    "0|if 문 안|if [ \"\$rc\" = \"2\" ]; then guard_deny; fi"
    "0|리다이렉션(fd 3자리)|guard_deny 100>/dev/null"
    "0|리다이렉션 대상 공백 분리|guard_deny > /dev/null"
    "0|명령 구분자 뒤 무인자|: >/dev/null;guard_deny"
    "1|정상 호출|guard_deny \"pre_commit_archive_gate.foo\""
    "1|변수 인자|guard_deny \"\$reason\""
    "1|들여쓰기 정상 호출|  guard_deny \"headless_background_gate.background-dispatch\""
    "1|정상 호출+리다이렉션 뒤|guard_deny \"pre_commit_archive_gate.foo\" 2>/dev/null"
    "1|리다이렉션 먼저+정상 호출|guard_deny 2>/dev/null \"pre_commit_archive_gate.foo\""
    "0|다른 분기 문자열 도용|if test -f flag; then guard_deny; else guard_deny \"gate.other\"; fi"
    "0|서브셸+후속명령 문자열 도용|(guard_deny); printf '%s\\n' \"finished\""
    "0|따옴표 리다이렉션 대상|guard_deny >\"/dev/null\""
    "0|빈 첫 인자+둘째 인자|guard_deny \"\" \"gate.unused\""
    "0|리다이렉션 대상+세미콜론 도용|guard_deny >/dev/null;printf \"finished\""
    "0|리다이렉션 대상+AND 도용|guard_deny >/dev/null&&printf \"finished\""
    "0|서브셸+리다이렉션+세미콜론 도용|(guard_deny >/dev/null);printf \"finished\""
    "0|인접 따옴표 조각 대상|guard_deny >\"/dev/\"\"null\""
    "1|연속 리다이렉션+정상 인자|guard_deny >/dev/null> /dev/null \"gate.reason\""
  )
  for entry in "${_gd_cases[@]}"; do
    expect="${entry%%|*}"
    label="${entry#*|}"; label="${label%%|*}"
    line="${entry#*|*|}"
    if _gd_line_has_reason_arg_all "$line"; then got=1; else got=0; fi
    if [[ "$got" != "$expect" ]]; then
      echo "  [$label] 기대 $([ "$expect" = 1 ] && echo '인자있음' || echo '무인자'), 실제 $([ "$got" = 1 ] && echo '인자있음' || echo '무인자') — 원문: $line" >&2
      rc=1
    fi
  done
  return $rc
}

hook_target_existence_check() {
  local rc=0 root settings base rel found
  root="$(_hook_repo_root)"
  for pair in "REQUIRED|${root}/.claude/settings.json|${root}" \
              "OPTIONAL|${root}/_ROOT_FILES/.claude/settings.json|${root}/_ROOT_FILES"; do
    local kind; kind="${pair%%|*}"
    settings="$(printf '%s' "$pair" | cut -d'|' -f2)"
    base="$(printf '%s' "$pair" | cut -d'|' -f3)"
    if [[ ! -f "$settings" ]]; then
      [[ "$kind" == "REQUIRED" ]] && { echo "  $settings: 필수 파일 부재" >&2; rc=1; }
      continue
    fi
    found=0
    while IFS= read -r rel; do
      found=$((found+1))
      [[ -f "${base}/${rel}" ]] || { echo "  $settings: 대상 부재 — ${base}/${rel}" >&2; rc=1; }
    done < <(_hook_extract_paths "$settings")
    [[ "$found" -gt 0 ]] || { echo "  $settings: 추출 0건" >&2; rc=1; }
  done
  return $rc
}

# skill 문서(rd-workflow/claude_skills/**/*.md)가 참조하는 저장소 상대 경로가
# 빌드된 rd-workflow/ 트리에 실재하는지 확인한다. 경고는 check_skill_reference_existence.sh
# 가 exit 0으로 신호만 내므로(hard fail 아님), 이 함수는 그 스크립트가 0이 아닌
# 코드로 끝난 경우(2뿐 아니라 스크립트 부재로 인한 127 등도 포함)에만 self_test
# 스텝을 실패로 판정한다(F4). find 실패도 파이프 뒤로 흘리지 않고 직접 캡처해
# "일부라도 찾았으니 성공"으로 조용히 덮이지 않게 한다.
skill_reference_existence_check() {
  local rc=0 root md_dir md found=0 skref_rc
  root="$(cd "${SCRIPT_DIR}/../.." && pwd)"
  md_dir="${root}/rd-workflow/claude_skills"
  if [[ ! -d "$md_dir" ]]; then
    echo "  $md_dir: 디렉터리 부재" >&2
    return 1
  fi
  local find_out find_rc
  find_out="$(find "$md_dir" -name '*.md' 2>&1)"; find_rc=$?
  if [[ "$find_rc" -ne 0 ]]; then
    echo "  $md_dir: find 실패 (rc=${find_rc}): ${find_out}" >&2
    return 1
  fi
  if [[ -z "$find_out" ]]; then
    echo "  $md_dir: 대상 markdown 0건" >&2
    return 1
  fi
  # 파일마다 bash 를 새로 띄우지 않는다. 스크립트를 한 서브셸에 한 번 source 하고(직접 실행이 아니면
  # main 을 부르지 않는다) 파일마다 그 안에서 서브셸로 _skref_main 을 부른다. _skref_main 은 exit 로
  # 끝나므로 서브셸이 종료 코드를 그대로 돌려준다. source 실패(스크립트 부재 등)도 실패로 잡는다.
  (
    # shellcheck source=/dev/null
    source "${SCRIPT_DIR}/check_skill_reference_existence.sh" || { echo "  check_skill_reference_existence.sh: source 실패" >&2; exit 1; }
    while IFS= read -r md; do
      [[ -z "$md" ]] && continue
      found=$((found + 1))
      ( _skref_main "$md" --root "$root" )
      skref_rc=$?
      [[ "$skref_rc" -ne 0 ]] && { echo "  $md: 검사 실행 오류 (rc=${skref_rc})" >&2; rc=1; }
    done <<< "$(printf '%s\n' "$find_out" | sort)"
    [[ "$found" -gt 0 ]] || { echo "  $md_dir: 대상 markdown 0건" >&2; rc=1; }
    exit $rc
  )
}

# 활성 FR 상세 파일(rd-workflow-workspace/backlog/items/*.md)의 related files 가
# 빌드된 rd-workflow/ 트리에 실재하는지 확인한다. skill_reference_existence_check()
# 와 달리 대상 0건(백로그가 비어 있음)은 정상 상태이므로 실패로 취급하지 않는다
# (spec D4 — 선례와의 유일한 판정 차이). 디렉터리 부재·find 실패·하위 스크립트의
# 0이 아닌 종료는 그대로 실패로 잡는다.
fr_related_files_existence_check() {
  local rc=0 root items_dir it found=0 rc2 line st
  local -a active=()
  root="$(cd "${SCRIPT_DIR}/../.." && pwd)"
  items_dir="${root}/rd-workflow-workspace/backlog/items"
  if [[ ! -d "$items_dir" ]]; then
    echo "  $items_dir: 디렉터리 부재" >&2
    return 1
  fi
  local find_out find_rc
  find_out="$(find "$items_dir" -maxdepth 1 -name '*.md' 2>&1)"; find_rc=$?
  if [[ "$find_rc" -ne 0 ]]; then
    echo "  $items_dir: find 실패 (rc=${find_rc}): ${find_out}" >&2
    return 1
  fi
  # 파일마다 검사기를 띄우지 않는다. 활성 여부는 공용 판정(_fr_status.sh)으로 한 번에 걸러 활성 파일만 검사기 1회에 넘긴다.
  # 판정은 `_fr_status.sh`. 분류 inactive 만 건너뛰고, 비표준·읽기 실패(코드 2)는 검사 대상이다
  # (읽기 실패는 검사기가 실행 오류로 보고한다).
  local -a files=()
  while IFS= read -r it; do
    [[ -z "$it" ]] && continue
    files+=("$it")
  done <<< "$(printf '%s\n' "$find_out" | sort)"
  found=${#files[@]}
  (( found > 0 )) || return 0
  if ! source "${SCRIPT_DIR}/_fr_status.sh"; then
    echo "  ${SCRIPT_DIR}/_fr_status.sh: 공용 판정 파일을 읽지 못했습니다" >&2
    return 1
  fi
  local scan_out cls n=0 total=""
  scan_out="$(fr_status_scan "${files[@]}")" || { echo "  판독 실행 오류: fr_status_scan 실패" >&2; return 1; }
  while IFS= read -r line; do
    if [[ "$line" == '#N'* ]]; then
      total="${line#*$'\034'}"
      continue
    fi
    cls="${line##*$'\034'}"
    if [[ "$cls" != inactive ]]; then
      active+=("${files[$n]}")
    fi
    n=$((n + 1))
  done <<< "$scan_out"
  if [[ "$total" != "$found" || "$n" -ne "$found" ]]; then
    echo "  판독 실행 오류: 파일 ${found}개에 레코드 ${n}개, #N=${total}" >&2
    return 1
  fi
  (( ${#active[@]} > 0 )) || return 0
  bash "${SCRIPT_DIR}/check_fr_related_files_existence.sh" "${active[@]}" --root "$root"
  rc2=$?
  [[ "$rc2" -ne 0 ]] && { echo "  ${items_dir}: 검사 실행 오류 (rc=${rc2})" >&2; rc=1; }
  return $rc
}

# FUTURE_REQUESTS.md 인덱스와 items/ 상세 파일의 양방향 정합성을 검사한다. 스크립트가
# 신호만 내고 항상 exit 0(불일치 건수와 무관)이므로 이 스텝은 검사 자체의 실행 오류
# (exit 2)만 실패로 잡는다.
fr_index_detail_consistency_check() {
  local root
  root="$(cd "${SCRIPT_DIR}/../.." && pwd)"
  bash "${SCRIPT_DIR}/check_fr_index_detail_consistency.sh" --root "$root"
  local rc=$?
  [[ "$rc" -ne 0 ]] && echo "  check_fr_index_detail_consistency.sh: 검사 실행 오류 (rc=${rc})" >&2
  return $rc
}

# items/ 상세 파일의 관계 필드(depends-on·series·relates)와 인덱스 관계 컬럼·요약 앞머리의
# 무결성을 검사한다. rc=1(위반)은 실패로 잡고, rc=2(검사 실행 오류)는 사유를 덧붙인다.
fr_relations_validate_check() {
  local root plat
  # 판정은 rd-fr-index 바이너리가 한다. 쓸 수 없는 비지원 플랫폼이면 건너뛴다(darwin-arm64 에서는 건너뛰지 않고 실패로 둔다).
  if ! bash -c '. "$1"; rd_core_run fr-index 1 check' _ "${SCRIPT_DIR}/_rd_core_common.sh" >/dev/null 2>&1; then
    plat="$(bash -c '. "$1"; printf %s "$RD_CORE_PLATFORM"' _ "${SCRIPT_DIR}/_rd_core_common.sh")"
    if [[ "$plat" != "darwin-arm64" ]]; then
      echo "env-skip: FR 관계 무결성 — rd-fr-index 를 쓸 수 없는 환경(${plat})" >&2
      return 0
    fi
  fi
  root="$(cd "${SCRIPT_DIR}/../.." && pwd)"
  bash "${SCRIPT_DIR}/fr_relations.sh" validate --root "$root"
  local rc=$?
  [[ "$rc" -eq 2 ]] && echo "  fr_relations.sh: 검사 실행 오류 (rc=2)" >&2
  return $rc
}

# checker 단독 실행 진입점 — 역검증이 개별 checker 의 반환값을 격리 확인할 때 쓴다.
# 예: RD_SELFTEST_CHECKER_ONLY=hook_path_reachability_check bash rd-workflow/scripts/self_test.sh
#
# **whitelist 필수**: 임의 명령을 허용하면 `RD_SELFTEST_CHECKER_ONLY=true` 같은 값으로 전체 self-test 를
# 무출력 exit 0 으로 건너뛸 수 있다. 환경변수가 남아 있거나 외부에서 잘못 주입되면 사용자는 전체 검사가
# 통과한 것으로 오인한다. 안전장치 스크립트에서 이 우회 경로는 허용하지 않는다.
if [[ -n "${RD_SELFTEST_CHECKER_ONLY:-}" ]]; then
  case "$RD_SELFTEST_CHECKER_ONLY" in
    hook_path_reachability_check|hook_target_existence_check|root_settings_hook_registration_check) ;;
    _hook_repo_root) ;;
    skill_reference_existence_check) ;;
    fr_related_files_existence_check) ;;
    fr_index_detail_consistency_check) ;;
    *)
      echo "[self_test] RD_SELFTEST_CHECKER_ONLY 허용값이 아닙니다: ${RD_SELFTEST_CHECKER_ONLY}" >&2
      echo "  허용: hook_path_reachability_check | hook_target_existence_check | _hook_repo_root | skill_reference_existence_check | fr_related_files_existence_check | fr_index_detail_consistency_check | root_settings_hook_registration_check" >&2
      exit 2
      ;;
  esac
  # 모드 표시는 stderr 로 보낸다 — `_hook_repo_root` 처럼 stdout 을 값으로 쓰는 대상의 출력을 오염시키지 않기 위해서다.
  echo "== self_test: checker-only 모드 — ${RD_SELFTEST_CHECKER_ONLY} (전체 검사는 실행하지 않습니다) ==" >&2
  # errexit 를 끄고 호출한다. checker 는 내부 실패를 rc 로 모아 반환하는 구조인데, `set -e` 하에서
  # 바로 호출하면 첫 실패 하위 명령에서 그 종료 코드로 스크립트가 즉시 죽어 checker 의 반환값과
  # 진단 출력이 사라진다. 전체 실행 경로(`run_step` 의 `if "$@"`)는 이미 errexit 가 유예된 문맥이므로,
  # 이 진입점도 같은 문맥으로 맞춘다.
  _SELFTEST_WDIR="$(mktemp -d)" || { _SELFTEST_WDIR=""; echo "[self_test] 임시 디렉터리를 만들 수 없습니다 (TMPDIR='${TMPDIR:-}')" >&2; exit 2; }
  set +e
  "$RD_SELFTEST_CHECKER_ONLY"
  _checker_rc=$?
  _SELFTEST_DONE=1
  exit "$_checker_rc"
fi

# 등록부를 **실행하지 않고** 청중 분포를 셉니다. 배너와 정적 검사(청중 미선언 0건)가 함께
# 씁니다. 미선언 스텝은 추출식(`^run_step <청중> "설명"`)에 매치되지 않으므로,
# `grep -c '^run_step '` 과 추출 행수의 차이가 곧 미선언 건수입니다.
SELFTEST_AUD_TOTAL=0
SELFTEST_AUD_CONSUMER=0
SELFTEST_AUD_DEVONLY=0
SELFTEST_AUD_UNDECLARED=0
selftest_count_audiences() {
  local self="$1" raw declared
  raw="$(grep -c '^run_step ' "$self" 2>/dev/null || true)"; [[ -n "$raw" ]] || raw=0
  SELFTEST_AUD_CONSUMER="$(grep -cE '^run_step [a-z]+ consumer ' "$self" 2>/dev/null || true)"; [[ -n "$SELFTEST_AUD_CONSUMER" ]] || SELFTEST_AUD_CONSUMER=0
  SELFTEST_AUD_DEVONLY="$(grep -cE '^run_step [a-z]+ dev-only ' "$self" 2>/dev/null || true)"; [[ -n "$SELFTEST_AUD_DEVONLY" ]] || SELFTEST_AUD_DEVONLY=0
  declared=$((SELFTEST_AUD_CONSUMER + SELFTEST_AUD_DEVONLY))
  SELFTEST_AUD_TOTAL="$raw"
  SELFTEST_AUD_UNDECLARED=$((raw - declared))
  (( SELFTEST_AUD_UNDECLARED < 0 )) && SELFTEST_AUD_UNDECLARED=0
  return 0
}
selftest_count_audiences "${BASH_SOURCE[0]}" || true

# 압축 출력의 실행 로그를 정한다. dry-run 은 스텝을 실행하지 않으므로 지난 로그를 지우지 않는다.
if [[ -z "${RD_SELFTEST_VERBOSE:-}" && -z "${RD_SELFTEST_DRYRUN:-}" ]]; then
  _gd="$(git -C "$SELFTEST_ROOT" rev-parse --absolute-git-dir 2>/dev/null || true)"
  # 실행마다 파일을 따로 만든다 — 같은 worktree 에서 겹친 실행이 서로의 로그를 지우지 않게 한다.
  # 하루 지난 로그는 여기서 지운다(실행 중인 로그는 하루를 넘지 않는다).
  if [[ -n "$_gd" ]] && mkdir -p "${_gd}/rd-selftest" 2>/dev/null; then
    # `-mtime +1` 은 1일 단위로 버림해 48시간을 넘어야 고르므로 분 단위로 비교한다.
    find "${_gd}/rd-selftest" -name 'run-*.log' -mmin +1440 -exec rm -f {} + 2>/dev/null || true
    _lf="${_gd}/rd-selftest/run-$(date +%Y%m%d-%H%M%S)-$$.log"
    if : > "$_lf" 2>/dev/null; then _SELFTEST_LOG="$_lf"; fi
    _SELFTEST_STATE_DIR="${_gd}/rd-selftest"
  fi
fi

echo "== self_test 실행 범위 =="
if [[ -n "$_SELFTEST_LOG" ]]; then
  echo "  출력: 압축 — 스텝 출력 전문은 ${_SELFTEST_LOG} (화면에 전문을 보려면 RD_SELFTEST_VERBOSE=1)"
fi
if [[ "$SELFTEST_MODE" == "consumer" ]]; then
  echo "  모드: consumer — dev-only 정본 위생 검사 제외 (${SELFTEST_AUD_DEVONLY}스텝)"
else
  echo "  모드: all — 전체 ${SELFTEST_AUD_TOTAL}스텝"
fi
if [[ -n "$SELFTEST_GROUPS" && -n "$SELFTEST_SELECTORS" ]]; then
  echo "  그룹:${SELFTEST_GROUPS} + 선택자:${SELFTEST_SELECTORS} (둘 중 하나에 드는 스텝과 mktemp 가드 대조만 돕니다)"
elif [[ -n "$SELFTEST_GROUPS" ]]; then
  echo "  그룹:${SELFTEST_GROUPS} (그 밖의 스텝은 건너뜁니다)"
elif [[ -n "$SELFTEST_SELECTORS" ]]; then
  echo "  선택자:${SELFTEST_SELECTORS} (그 스텝과 mktemp 가드 대조만 돕니다)"
fi
# 2026-12-03 에 발행 경로 시험을 lifecycle 에서 publish 로 나눴다. 예전 그룹 목록을 아는 사람이
# lifecycle 만 골라 발행 시험을 말없이 빠뜨리지 않게, lifecycle 만 고른 실행에 한 줄 알린다.
case " ${SELFTEST_GROUPS} " in
  *" lifecycle "*)
    case " ${SELFTEST_GROUPS} " in
      *" publish "*) ;;
      *) echo "  안내: 발행 경로 시험(archive.sh 의 worktree·submodule, 팀 PR·직접 PR)은 publish 그룹입니다 — archive.sh·promote.sh·_submodule_common.sh·팀 PR·직접 PR 스크립트를 고쳤으면 lifecycle publish 를 함께 고르십시오" ;;
    esac ;;
esac
if (( SELFTEST_AUD_UNDECLARED > 0 )); then
  echo "  경고: 청중을 선언하지 않은 스텝이 ${SELFTEST_AUD_UNDECLARED}건 있습니다 — 해당 스텝은 FAIL 로 보고됩니다" >&2
fi
if [[ -n "${RD_SELFTEST_DRYRUN:-}" ]]; then
  echo "== self_test: dry-run 모드 — 스텝을 하나도 실행하지 않습니다 (검증 결과 아님) ==" >&2
fi

run_step hooks consumer "implementation_gate hook (test_implementation_gate.sh)" bash "${SCRIPT_DIR}/hooks/test_implementation_gate.sh"
run_step review consumer "리뷰 프롬프트 인라인 계약 (test_review_prompt_inline.sh)" bash "${SCRIPT_DIR}/test_review_prompt_inline.sh"
run_step review consumer "리뷰 발견 형식 검사 (test_review_findings_check.sh)" bash "${SCRIPT_DIR}/test_review_findings_check.sh"
run_step review consumer "reasoning effort override (test_review_effort_override.sh)" bash "${SCRIPT_DIR}/test_review_effort_override.sh"
run_step review consumer "리뷰 턴 계측 계약 (test_review_metrics.sh)" bash "${SCRIPT_DIR}/test_review_metrics.sh"
run_step review consumer "리뷰 턴 신호·보존 안내 (test_review_turn_signal.sh)" bash "${SCRIPT_DIR}/test_review_turn_signal.sh"
run_step review consumer "중간에 죽은 시험·리뷰 스크립트의 종료 코드 (test_exit_guard.sh)" bash "${SCRIPT_DIR}/test_exit_guard.sh"
run_step review consumer "self_test 를 끊으면 시험 본체까지 끝남 (test_self_test_stop.sh)" bash "${SCRIPT_DIR}/test_self_test_stop.sh"
run_step review consumer "Author 턴 뒤 상태 자동 전환 (test_review_turn_handoff.sh)" bash "${SCRIPT_DIR}/test_review_turn_handoff.sh"
run_step review consumer "리뷰 판정 턴 (test_review_judge_turn.sh)" bash "${SCRIPT_DIR}/test_review_judge_turn.sh"
run_step review consumer "병렬 첫 리뷰 턴 (test_review_parallel_turn.sh)" bash "${SCRIPT_DIR}/test_review_parallel_turn.sh"
run_step review consumer "판정 기록 집계 (test_judge_runs_report.sh)" bash "${SCRIPT_DIR}/test_judge_runs_report.sh"
run_step review consumer "어댑터 프롬프트 parity (test_review_adapter_parity.sh)" bash "${SCRIPT_DIR}/test_review_adapter_parity.sh"
run_step review consumer "diff review base 판정·seal 계약 (test_review_base_resolution.sh)" bash "${SCRIPT_DIR}/test_review_base_resolution.sh"
run_step review consumer "submodule 리뷰 입력·내용 해시 (test_submodule_review.sh)" bash "${SCRIPT_DIR}/test_submodule_review.sh"
run_step lifecycle consumer "state 단위 테스트 (test_state_common.sh)" bash "${SCRIPT_DIR}/test_state_common.sh"
run_step hooks consumer "guard state fixture (test_guard_state.sh)" bash "${SCRIPT_DIR}/hooks/test_guard_state.sh"
run_step hooks consumer "archive gate 테스트 (test_pre_commit_archive_gate.sh)" bash "${SCRIPT_DIR}/hooks/test_pre_commit_archive_gate.sh"
run_step hooks consumer "background dispatch 차단 hook (test_headless_background_gate.sh)" bash "${SCRIPT_DIR}/hooks/test_headless_background_gate.sh"
run_step hooks consumer "subagent 모델·effort 표시 hook (test_subagent_dispatch_display.sh)" bash "${SCRIPT_DIR}/hooks/test_subagent_dispatch_display.sh"
run_step hooks consumer "압축 뒤 안내 (test_session_start_compact.sh)" bash "${SCRIPT_DIR}/hooks/test_session_start_compact.sh"
run_step hooks consumer "skill 판 대조 안내 (test_session_start_skill_version.sh)" bash "${SCRIPT_DIR}/hooks/test_session_start_skill_version.sh"
run_step hooks consumer "가드 차단 계측 (test_guard_block_log.sh)" bash "${SCRIPT_DIR}/hooks/test_guard_block_log.sh"
run_step hooks consumer "hook 무성 실패 감시 (test_hook_sentinel.sh)" bash "${SCRIPT_DIR}/hooks/test_hook_sentinel.sh"
run_step hooks consumer "자기 worktree 삭제 차단 (test_self_worktree_delete_gate.sh)" bash "${SCRIPT_DIR}/hooks/test_self_worktree_delete_gate.sh"
run_step hooks consumer "hook 입력 바이너리 배선 (test_hook_input.sh)" bash "${SCRIPT_DIR}/hooks/test_hook_input.sh"
run_step hooks consumer "커밋 판정 바이너리 배선 (test_commit_scan.sh)" bash "${SCRIPT_DIR}/hooks/test_commit_scan.sh"
run_step lifecycle consumer "LC-19 3자 일치 검증 (TASK/STATE/task-state-guide.md)" canonical_status_triple_drift_check
run_step lifecycle consumer "task CLI 단위 테스트" bash "${SCRIPT_DIR}/test_task_cli.sh"
run_step lifecycle consumer "시험용 저장소의 템플릿 .gitignore 선택 (template_gitignore_layout_check)" template_gitignore_layout_check
run_step lifecycle consumer "stage_metrics 계측 테스트 (test_stage_metrics.sh)" bash "${SCRIPT_DIR}/test_stage_metrics.sh"
run_step skills consumer "install_claude_skills 단위 테스트" bash "${SCRIPT_DIR}/test_install_claude_skills.sh"
run_step skills consumer "skill 참조 경로 실재 (skill_reference_existence_check)" skill_reference_existence_check
run_step skills consumer "FR related files 실재 (fr_related_files_existence_check)" fr_related_files_existence_check
run_step skills consumer "FR 인덱스/상세 정합성 (fr_index_detail_consistency_check)" fr_index_detail_consistency_check
run_step skills consumer "FR 인덱스/상세 정합성 검사기 단위 테스트 (test_fr_index_detail_consistency.sh)" bash "${SCRIPT_DIR}/test_fr_index_detail_consistency.sh"
run_step skills consumer "FR 관계 무결성 (fr_relations_validate_check)" fr_relations_validate_check
run_step skills consumer "FR 관계 헬퍼 테스트 (test_fr_relations.sh)" bash "${SCRIPT_DIR}/test_fr_relations.sh"
run_step skills consumer "fr 하위 명령 스크립트 테스트 (test_fr_cmd.sh)" bash "${SCRIPT_DIR}/test_fr_cmd.sh"
run_step skills consumer "FR related files 변경 이력 테스트 (test_fr_related_history.sh)" bash "${SCRIPT_DIR}/test_fr_related_history.sh"
run_step skills consumer "팀 Issue 집어 가기·넘기기 테스트 (test_issue_queue.sh)" bash "${SCRIPT_DIR}/test_issue_queue.sh"
run_step skills consumer "skill 참조 경로 검사 단위 테스트" bash "${SCRIPT_DIR}/test_skill_reference_existence.sh"
run_step skills consumer "FR related files 검사 단위 테스트" bash "${SCRIPT_DIR}/test_fr_related_files_existence.sh"
run_step lifecycle consumer "lifecycle 단위 테스트 (test_lifecycle.sh)" bash "${SCRIPT_DIR}/lifecycle/test_lifecycle.sh"
run_step lifecycle consumer "작업 색인 단위 테스트 (test_tasks_index.sh)" bash "${SCRIPT_DIR}/lifecycle/test_tasks_index.sh"
run_step lifecycle consumer "세션 기동 단위 테스트 (test_session_launch.sh)" bash "${SCRIPT_DIR}/lifecycle/test_session_launch.sh"
run_step lifecycle consumer "promote autopilot 표식 테스트 (test_promote_autopilot.sh)" bash "${SCRIPT_DIR}/lifecycle/test_promote_autopilot.sh"
run_step lifecycle consumer "작업 목록 단위 테스트 (test_tasks_list.sh)" bash "${SCRIPT_DIR}/lifecycle/test_tasks_list.sh"
run_step lifecycle consumer "발행 큐 단위 테스트 (test_publish_queue.sh)" bash "${SCRIPT_DIR}/lifecycle/test_publish_queue.sh"
run_step lifecycle consumer "감시 데몬 테스트 (watchd/test_watchd.sh)" bash "${SCRIPT_DIR}/watchd/test_watchd.sh"
run_step lifecycle consumer "발행 큐 다음 행동 배선 (test_publish_action.sh)" bash "${SCRIPT_DIR}/lifecycle/test_publish_action.sh"
run_step publish consumer "worktree archive 테스트 (test_archive_worktree.sh 1/4)" _selftest_run_in_consumer_layout lifecycle/test_archive_worktree.sh --part 1
run_step publish consumer "worktree archive 테스트 (test_archive_worktree.sh 2/4)" _selftest_run_in_consumer_layout lifecycle/test_archive_worktree.sh --part 2
run_step publish consumer "worktree archive 테스트 (test_archive_worktree.sh 3/4)" _selftest_run_in_consumer_layout lifecycle/test_archive_worktree.sh --part 3
run_step publish consumer "worktree archive 테스트 (test_archive_worktree.sh 4/4)" _selftest_run_in_consumer_layout lifecycle/test_archive_worktree.sh --part 4
run_step publish consumer "팀 저장소 PR 반영 공용 함수 테스트 (test_team_publish_common.sh)" bash "${SCRIPT_DIR}/lifecycle/test_team_publish_common.sh"
run_step publish consumer "팀 저장소 PR 반영 open·check·발행 테스트 (test_team_publish.sh)" bash "${SCRIPT_DIR}/lifecycle/test_team_publish.sh"
run_step publish consumer "직접 설치 PR 발행 테스트 (test_direct_pr.sh)" bash "${SCRIPT_DIR}/lifecycle/test_direct_pr.sh"
run_step publish consumer "seal 해시의 PR merge 치환 테스트 (test_seal_team_pr_subst.sh)" bash "${SCRIPT_DIR}/test_seal_team_pr_subst.sh"
run_step publish consumer "seal 뒤 main 병합 위치 archive 테스트 (test_archive_merge_position.sh)" bash "${SCRIPT_DIR}/lifecycle/test_archive_merge_position.sh"
run_step publish consumer "목표 루프와 대상 브랜치 전달 테스트 (test_goal_loop.sh)" _selftest_run_in_consumer_layout test_goal_loop.sh
run_step lifecycle consumer "fr 한정 해시 단위 테스트 (test_fr_changes_hash.sh)" bash "${SCRIPT_DIR}/test_fr_changes_hash.sh"
run_step publish consumer "submodule 발행·정리 (test_archive_submodule.sh 1/4)" _selftest_run_in_consumer_layout lifecycle/test_archive_submodule.sh --part 1
run_step publish consumer "submodule 발행·정리 (test_archive_submodule.sh 2/4)" _selftest_run_in_consumer_layout lifecycle/test_archive_submodule.sh --part 2
run_step publish consumer "submodule 발행·정리 (test_archive_submodule.sh 3/4)" _selftest_run_in_consumer_layout lifecycle/test_archive_submodule.sh --part 3
run_step publish consumer "submodule 발행·정리 (test_archive_submodule.sh 4/4)" _selftest_run_in_consumer_layout lifecycle/test_archive_submodule.sh --part 4
run_step lifecycle consumer "FR 등록 helper 격리 테스트 (test_fr_register.sh)" bash "${SCRIPT_DIR}/test_fr_register.sh"
run_step lifecycle consumer "미병합 브랜치 backlog 대조 (test_fr_backlog_scan.sh)" bash "${SCRIPT_DIR}/test_fr_backlog_scan.sh"
run_step lifecycle consumer "인덱스 행 집합 병합 (test_merge_fr_index.sh)" bash "${SCRIPT_DIR}/lifecycle/test_merge_fr_index.sh"
run_step lifecycle consumer "시작 계약 preflight (test_start_preflight.sh)" bash "${SCRIPT_DIR}/lifecycle/test_start_preflight.sh"
run_step lifecycle consumer "light 줄기 시작·마감·상향·정리 (test_light_stream.sh)" bash "${SCRIPT_DIR}/lifecycle/test_light_stream.sh"
run_step lifecycle consumer "standard 줄기 기록·리뷰 대조·마감·PR (test_light_solo.sh)" bash "${SCRIPT_DIR}/lifecycle/test_light_solo.sh"
run_step lifecycle consumer "lifecycle 통합 테스트 (test_integration.sh 1/3)" bash "${SCRIPT_DIR}/lifecycle/test_integration.sh" --part 1
run_step lifecycle consumer "lifecycle 통합 테스트 (test_integration.sh 2/3)" bash "${SCRIPT_DIR}/lifecycle/test_integration.sh" --part 2
run_step lifecycle consumer "lifecycle 통합 테스트 (test_integration.sh 3/3)" bash "${SCRIPT_DIR}/lifecycle/test_integration.sh" --part 3
run_step review consumer "review 대기 계약 테스트 (test_review_wait.sh)" bash "${SCRIPT_DIR}/test_review_wait.sh"
run_step review consumer "watchdog 계약·이식성 probe (test_watchdog_portability.sh)" bash "${SCRIPT_DIR}/test_watchdog_portability.sh"
run_step skills consumer "ralph_drain supervisor 테스트 (test_ralph_drain.sh)" bash "${SCRIPT_DIR}/test_ralph_drain.sh"
run_step skills consumer "/fr do 줄기 고르기 테스트 (fr_do/test_pick.sh)" bash "${SCRIPT_DIR}/fr_do/test_pick.sh"
run_step skills consumer "/fr do 지휘 스크립트 테스트 (fr_do/test_stream_ops.sh)" bash "${SCRIPT_DIR}/fr_do/test_stream_ops.sh"
run_step skills consumer "경쟁·수렴 도우미 테스트 (compete/test_compete.sh)" bash "${SCRIPT_DIR}/compete/test_compete.sh"
run_step skills consumer "blocked status 어휘 일관성 (test_fr_blocked_status.sh)" bash "${SCRIPT_DIR}/test_fr_blocked_status.sh"
run_step skills consumer "autopilot blocked 계약 회귀 (test_autopilot_blocked_contract.sh)" bash "${SCRIPT_DIR}/test_autopilot_blocked_contract.sh"
run_step skills consumer "sync_template 타입 가드 테스트 (test_sync_template.sh)" bash "${SCRIPT_DIR}/test_sync_template.sh"
# 결함 보고 로컬 조작부. 다른 배포 테스트와 같은 관례로 **배포 사본**을 실행한다 —
# 테스트가 형제 `defect_reports.sh` 를 대상으로 잡으므로 이 한 줄이 곧 설치본 구현 검증이다.
# 정본/배포본 drift 는 dev repo 전용 `build_verify_check`(build_template.sh verify)가 이미
# 트리 전체에 대해 잡는다 — 여기서 `_ROOT_FILES` 를 다시 참조하면 설치본에서 항상 실패한다
#
# 격리 `TMPDIR` 에서 돌려 **임시 디렉터리 증분 0** 까지 함께 판정한다. 이 스위트는 케이스가
# 많아(workspace 를 수십 개 만들어) 누수가 쌓이면 self-test 를 돌릴수록 디스크를 먹는다.
defect_reports_test_check() {
  local t="${SCRIPT_DIR}/test_defect_reports.sh" tmproot rc=0 left
  tmproot="$(mktemp -d "${_SELFTEST_WDIR}/check.XXXXXX")" || { echo "defect_reports_test_check: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  [[ -n "$tmproot" && -d "$tmproot" ]] || { echo "defect_reports_test_check: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  TMPDIR="$tmproot" bash "$t" || rc=1
  left="$(ls -A "$tmproot" 2>/dev/null | wc -l | tr -d ' ')"
  if [[ "$left" != "0" ]]; then
    printf '  FAIL 전용 테스트가 임시 디렉터리를 %s건 남겼습니다: %s\n' "$left" "$tmproot"; rc=1
  else
    printf '  ok   임시 디렉터리 증분 0\n'
  fi
  if ! rm -rf "$tmproot" || [[ -e "$tmproot" ]]; then
    printf '  FAIL 격리 TMPDIR 정리 실패 — 수동으로 지워야 합니다: %s\n' "$tmproot"; rc=1
  fi
  return $rc
}
run_step skills consumer "결함 보고 로컬 조작부 테스트 (test_defect_reports.sh)" defect_reports_test_check
run_step build consumer "스크립트 구문 검사 (bash -n)" syntax_check
run_step always consumer "mktemp 가드 대조 — 배포 셸" mktemp_guard_scan_shell
run_step always dev-only "mktemp 가드 대조 — 개발 셸" mktemp_guard_scan_dev_shell
run_step always consumer "mktemp 가드 대조 — 파일 mktemp (약한 검사)" mktemp_guard_scan_file
run_step always dev-only "mktemp 가드 대조 — 개발 파일 mktemp (약한 검사)" mktemp_guard_scan_dev_file
run_step always consumer "mktemp 가드 대조 — 설치본 snippet" mktemp_guard_scan_installed_snippet
run_step always dev-only "mktemp 가드 대조 — 정본 snippet" mktemp_guard_scan_canon_snippet
run_step always dev-only "mktemp 스캐너 판정 표본" mktemp_scan_sample_check
run_step skills dev-only "autopilot SKILL lifecycle 정합 (promote/rollback 일원화)" autopilot_skill_lifecycle_check
run_step skills dev-only "발행 결과 중복 판정 정본 (PUBLISH.md 호출 세션의 몫)" publish_result_dedupe_rule_check
run_step skills dev-only "무인 진입 계약 정합 (autopilot_headless_entry_check)" autopilot_headless_entry_check
run_step skills consumer "skill 호출 권한 판정표 (설치본)" skill_invocation_authority_check
run_step skills dev-only "skill 호출 권한 판정표 (정본)" skill_invocation_canon_check
run_step skills consumer "무인 wrapper 매핑 테스트 (test_autopilot_headless.sh)" bash "${SCRIPT_DIR}/test_autopilot_headless.sh"
run_step skills consumer "재개 후보 helper 테스트 (test_resume_candidates.sh)" bash "${SCRIPT_DIR}/test_resume_candidates.sh"
run_step skills consumer "무인 wrapper 경과 시간 상한 테스트 (test_autopilot_headless_timecap.sh)" bash "${SCRIPT_DIR}/test_autopilot_headless_timecap.sh"
# dev-only 인 이유: 점검 대상에 `scripts/` 가 있고 배포본에는 그 디렉터리가 없다.
# 루트는 `_hook_repo_root` 로 구한다 — `SELFTEST_ROOT` 는 정본 레이아웃에서
# `_ROOT_FILES` 를 가리켜 점검 대상 판정이 어긋난다.
promote_call_args_check() { bash "${SCRIPT_DIR}/check_promote_call_args.sh" "$(_hook_repo_root)"; }
run_step lifecycle dev-only "promote 활성 호출처가 시작 상태 인자를 갖는지 (AC 7)" promote_call_args_check

# 템플릿 dev repo 한정: build 규칙 정합성·루트 drift 검증 (설치본에는 빌더 없음 → skip)
# self_test.sh 위치는 <root>/rd-workflow/scripts/ 이므로 dev 빌더는 두 단계 위 scripts/
build_verify_check() {
  local builder="${SCRIPT_DIR}/../../scripts/build_template.sh"
  if [[ -f "$builder" ]]; then bash "$builder" verify; else _selftest_skip_optional "build_template.sh 없음 — 설치본"; fi
}
test_build_template_check() {
  local t="${SCRIPT_DIR}/../../scripts/test_build_template.sh"
  if [[ -f "$t" ]]; then bash "$t"; else _selftest_skip_optional "dev repo 아님"; fi
}
# rd-core Rust 단위 테스트(cargo test). build_core.sh 가 dev repo 전용이라 설치본에서는 skip 한다.
rd_core_test_check() {
  local b="${SCRIPT_DIR}/../../scripts/build_core.sh"
  if [[ ! -f "$b" ]]; then _selftest_skip_optional "dev repo 아님"; return 0; fi
  if ! command -v cargo >/dev/null 2>&1; then echo "env-skip: rd-core 단위 테스트 — cargo 없음" >&2; return 0; fi
  bash "$b" test
}
test_root_mirror_drift_gate_check() {
  local t="${SCRIPT_DIR}/hooks/test_root_mirror_drift_gate.sh"
  if [[ -f "$t" ]]; then bash "$t"; else _selftest_skip_optional "dev repo 아님"; fi
}
# 배포 미러 계약(체크섬 미러 + VERSION 검증). publish.sh 도 dev repo 전용이라 설치본에서는 skip.
test_publish_mirror_check() {
  local t="${SCRIPT_DIR}/../../scripts/test_publish_mirror.sh"
  if [[ -f "$t" ]]; then bash "$t"; else _selftest_skip_optional "dev repo 아님"; fi
}
# publish.sh 원격 상태 판정 회귀(빈 원격 오판 → 새 root commit). 같은 이유로 dev repo 전용이다.
test_publish_remote_state_check() {
  local t="${SCRIPT_DIR}/../../scripts/test_publish_remote_state.sh"
  if [[ -f "$t" ]]; then bash "$t"; else _selftest_skip_optional "dev repo 아님"; fi
}
# 외부 skill 사본의 원본 점검(check_upstream_skill.sh). 스크립트와 테스트가 dev repo 에만 있어 설치본에서는 skip.
test_check_upstream_skill_check() {
  local t="${SCRIPT_DIR}/../../scripts/test_check_upstream_skill.sh"
  if [[ -f "$t" ]]; then bash "$t"; else _selftest_skip_optional "dev repo 아님"; fi
}


run_step hooks consumer "hook 경로 도달 증명 (hook_path_reachability_check)" hook_path_reachability_check
run_step hooks consumer "루트 settings.json hook 등록 (root_settings_hook_registration_check)" root_settings_hook_registration_check
run_step hooks consumer "hook 대상 실재 (hook_target_existence_check)" hook_target_existence_check
run_step hooks consumer "차단 계측 규약 (guard_deny_convention_check)" guard_deny_convention_check
run_step hooks dev-only "reason 인자 판정 회귀 (guard_deny_reason_detection_regression_check)" guard_deny_reason_detection_regression_check
run_step build dev-only "프로젝트 루트 계산 양쪽 레이아웃 (root_dir_layout_check)" root_dir_layout_check
run_step build dev-only "dev 전용 mktemp 스텝의 배포본 레이아웃 건너뜀·배포 mktemp 스텝의 소비 프로젝트 배포 목록 범위 (mktemp_dev_steps_installed_layout_check)" mktemp_dev_steps_installed_layout_check
run_step build dev-only "템플릿 build 검증 (build_template.sh verify)" build_verify_check
run_step build dev-only "템플릿 빌더 단위 테스트 (test_build_template.sh)" test_build_template_check
run_step build dev-only "rd-core 단위 테스트 (cargo test)" rd_core_test_check
run_step build dev-only "루트 정본 drift 가드 테스트 (test_root_mirror_drift_gate.sh)" test_root_mirror_drift_gate_check
run_step build dev-only "배포 미러 계약 (test_publish_mirror.sh)" test_publish_mirror_check
run_step build dev-only "publish 원격 상태 판정 회귀 (test_publish_remote_state.sh)" test_publish_remote_state_check
run_step build dev-only "외부 skill 원본 점검 (test_check_upstream_skill.sh)" test_check_upstream_skill_check
claudemd_size_check() {
  local checker="${SCRIPT_DIR}/check_claudemd_size.sh"
  if [[ -f "$checker" ]]; then bash "$checker"; else _selftest_skip_optional "check_claudemd_size.sh 없음 — lite 산출물"; fi
}
run_step build consumer "CLAUDE.md 크기 제한 (check_claudemd_size.sh)" claudemd_size_check
run_step review consumer "검증 증거 래퍼 (test_verify_record.sh)" bash "${SCRIPT_DIR}/test_verify_record.sh"


# 청중 제외 요약 — `consumer` 모드에서 무엇이 빠졌는지 사용자에게 보입니다.
print_audience_summary() {
  echo ""
  echo "== 청중 제외 요약 (consumer 모드) =="
  echo "청중 제외된 스텝 (${#AUDIENCE_EXCLUDED[@]}개) — 사유: dev-only (rd-workflow 정본 저작 규칙)"
  if (( ${#AUDIENCE_EXCLUDED[@]} > 0 )); then
    printf '  - %s\n' "${AUDIENCE_EXCLUDED[@]}"
  fi
  echo "이 실행은 전수 검증이 아닙니다. 정본 위생 검사까지: bash rd-workflow/scripts/self_test.sh"
  # 예정(정적 집계)과 실제 제외가 어긋나면 배너가 사용자에게 거짓을 말한 것이므로 신고합니다.
  # rc 는 바꾸지 않습니다 — 신고이지 판정이 아닙니다.
  if [[ "${#AUDIENCE_EXCLUDED[@]}" -ne "$SELFTEST_AUD_DEVONLY" ]]; then
    echo "== 경고: 청중 제외 예정(${SELFTEST_AUD_DEVONLY}개)과 실제 제외(${#AUDIENCE_EXCLUDED[@]}개)가 다릅니다 ==" >&2
    echo "   배너가 표시한 범위와 실제 실행 범위가 어긋났습니다. full 로 전수 실행해 확인하십시오." >&2
  fi
}

print_group_summary() {
  if (( ${#GROUP_EXCLUDED[@]} > 0 )); then
    echo ""
    echo "== 선택 밖 스텝 (${#GROUP_EXCLUDED[@]}개, 실행하지 않음 — 지정 그룹:${SELFTEST_GROUPS:- 없음}, 선택자:${SELFTEST_SELECTORS:- 없음}) =="
    if [[ -n "$_SELFTEST_LOG" ]]; then
      # 압축 출력: 목록은 로그에만 쓴다. 그룹 실행마다 수십 줄이 화면을 채우지 않게 한다.
      { echo ""; echo "== 선택 밖 스텝 목록 =="; printf '  - %s\n' "${GROUP_EXCLUDED[@]}"; } >> "$_SELFTEST_LOG" || true
      echo "  (목록: ${_SELFTEST_LOG})"
    else
      printf '  - %s\n' "${GROUP_EXCLUDED[@]}"
    fi
    echo "전체 실행: bash rd-workflow/scripts/self_test.sh"
  fi
}

# 실행하지 못한 선택자를 알리고 FAIL 로 표시한다 — 오타로 0개 스텝을 돌리거나, 고른 스텝이 모두
# 청중(consumer 모드)으로 빠졌는데 PASS 하는 일을 막는다. dry-run 에서도 같다.
check_unmatched_selectors() {
  local sel unmatched="" excluded=""
  for sel in $SELFTEST_SELECTORS; do
    case " ${SELFTEST_SEL_MATCHED} " in
      *" ${sel} "*)
        case " ${SELFTEST_SEL_RAN} " in *" ${sel} "*) ;; *) excluded="${excluded} ${sel}" ;; esac ;;
      *) unmatched="${unmatched} ${sel}" ;;
    esac
  done
  if [[ -n "$unmatched" ]]; then
    echo "" >&2
    echo "== FAIL: 어느 스텝에도 맞지 않는 선택자:${unmatched} ==" >&2
    echo "   테스트 파일 이름·검사 함수 이름을 확인하십시오. 스텝 목록: RD_SELFTEST_DRYRUN=1 bash rd-workflow/scripts/self_test.sh" >&2
    FAIL=1
  fi
  if [[ -n "$excluded" ]]; then
    echo "" >&2
    echo "== FAIL: 고른 스텝이 모두 청중 필터로 빠진 선택자:${excluded} — consumer 모드는 dev-only 스텝을 돌리지 않습니다 ==" >&2
    FAIL=1
  fi
  return 0
}

# 병렬 실행이면 큐에 모은 스텝을 여기서 돌린다(직렬·dry-run 이면 큐가 비어 있다).
_selftest_par_run_all

# 실제로 실행한 스텝이 같은 인자의 dry-run 예정 목록과 정확히 같은지 대조한다. 빠진 스텝·두 번 돈 스텝·예정 밖
# 스텝이 있으면 FAIL 이다. 예정 목록은 별도 프로세스(RD_SELFTEST_DRYRUN=1)로 다시 구한다 — 실행 경로와 같은
# 변수를 다시 읽는 것이 아니라 사람이 보는 dry-run 출력과 맞춘다.
_selftest_manifest_check() {
  local planned ran missing extra np nr
  planned="$(RD_SELFTEST_DRYRUN=1 RD_SELFTEST_JOBS=1 bash "$_SELFTEST_SELF" ${_SELFTEST_ARGS[@]+"${_SELFTEST_ARGS[@]}"} 2>/dev/null \
    | sed -n '/^== 실행 예정 스텝 /,$ s/^  - //p')" || true
  ran=""
  [[ -z "$_SELFTEST_WDIR" || ! -f "${_SELFTEST_WDIR}/ran.list" ]] || ran="$(cut -f2- "${_SELFTEST_WDIR}/ran.list")"
  np="$(printf '%s' "$planned" | grep -c . || true)"
  nr="$(printf '%s' "$ran" | grep -c . || true)"
  missing="$(LC_ALL=C comm -23 <(printf '%s\n' "$planned" | grep . | LC_ALL=C sort) <(printf '%s\n' "$ran" | grep . | LC_ALL=C sort))" || true
  extra="$(LC_ALL=C comm -13 <(printf '%s\n' "$planned" | grep . | LC_ALL=C sort) <(printf '%s\n' "$ran" | grep . | LC_ALL=C sort))" || true
  echo ""
  if [[ "$np" -gt 0 && -z "$missing" && -z "$extra" ]]; then
    echo "== 실행 대조: 예정 ${np}개 = 실행 ${nr}개 (RD_SELFTEST_DRYRUN 예정 목록과 같음) =="
    return 0
  fi
  {
    echo "== FAIL: 실행 대조 — 예정 ${np}개, 실행 ${nr}개 (RD_SELFTEST_DRYRUN 예정 목록과 다름) =="
    [[ "$np" -gt 0 ]] || echo "   dry-run 예정 목록을 얻지 못했습니다"
    [[ -z "$missing" ]] || printf '%s\n' "$missing" | sed 's/^/   빠짐: /'
    [[ -z "$extra" ]] || printf '%s\n' "$extra" | sed 's/^/   두 번 돌았거나 예정에 없음: /'
  } >&2
  FAIL=1
  return 0
}

# 스텝별 소요 시간을 상태 디렉터리에 남긴다(다음 병렬 실행의 시작 순서). 판정과 무관하며 실패해도 넘어간다.
_selftest_dur_save() {
  local f tmp i
  [[ -n "$_SELFTEST_STATE_DIR" && -d "$_SELFTEST_STATE_DIR" ]] || return 0
  f="${_SELFTEST_STATE_DIR}/durations.tsv"
  tmp="${f}.$$"
  {
    for ((i = 0; i < ${#STEP_NAMES[@]}; i++)); do printf '%s\t%s\n' "${STEP_DURATIONS[i]}" "${STEP_NAMES[i]}"; done
    [[ ! -f "$f" ]] || cat "$f"
  } | awk -F'\t' '!seen[$2]++' > "$tmp" 2>/dev/null && mv "$tmp" "$f" 2>/dev/null || rm -f "$tmp"
  return 0
}

# dry-run: 스텝을 실행하지 않고 실행 예정만 보고한다.
check_unmatched_selectors
if [[ -n "${RD_SELFTEST_DRYRUN:-}" ]]; then
  print_group_summary
  if [[ "$SELFTEST_MODE" == "consumer" ]]; then print_audience_summary; fi
  echo ""
  echo "== 실행 예정 스텝 (${#STEP_NAMES[@]}개) =="
  if (( ${#STEP_NAMES[@]} > 0 )); then printf '  - %s\n' "${STEP_NAMES[@]}"; fi
  [[ "$FAIL" -eq 0 ]] || exit 1
  _SELFTEST_DONE=1
  exit 0
fi

print_group_summary
if [[ "$SELFTEST_MODE" == "consumer" ]]; then print_audience_summary; fi

echo ""
echo "== 스텝별 소요 시간 (느린 순) =="
if _step_sum="$(print_step_summary)"; then
  if [[ -n "$_SELFTEST_LOG" && -n "$_step_sum" ]]; then
    # 화면에는 느린 10개만 내고 전체 목록은 로그에 남긴다.
    printf '%s\n' "$_step_sum" | head -n 10 || true
    (( ${#STEP_NAMES[@]} <= 10 )) || echo "  (나머지 $(( ${#STEP_NAMES[@]} - 10 ))개 스텝은 ${_SELFTEST_LOG} 끝에 있습니다)"
    { echo ""; echo "== 스텝별 소요 시간 (느린 순, 전체) =="; printf '%s\n' "$_step_sum"; } >> "$_SELFTEST_LOG" || true
  elif [[ -n "$_step_sum" ]]; then
    printf '%s\n' "$_step_sum"
  fi
else
  echo "  (요약 출력 실패 — 최종 판정과 무관하게 계속 진행합니다)" >&2
fi
print_env_skip_summary
_selftest_manifest_check
_selftest_dur_save

echo ""
echo "전체 소요: $((SECONDS - _SELFTEST_T0))초 (동시 실행 ${_SELFTEST_JOBS}, 코어 ${_selftest_ncpu})"
[[ -z "$_SELFTEST_LOG" ]] || echo "스텝 출력 전문: ${_SELFTEST_LOG}"
if [[ "$FAIL" -eq 0 ]]; then
  echo "== self_test 결과: PASS =="
  _SELFTEST_DONE=1
  exit 0
else
  echo "== self_test 결과: FAIL ==" >&2
  exit 1
fi
