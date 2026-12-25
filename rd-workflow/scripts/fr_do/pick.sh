#!/usr/bin/env bash
# pick.sh — /fr do 고르기 진입점.
#
# 고르기 판정은 Rust 바이너리 rd-fr-index 의 `pick` 명령이 한다(규약 문서 rd-core-contract.md 의 `rd-fr-index` 절).
# 이 스크립트는 인자를 읽고 git 사실(기본 체크아웃 경로·fr/* 브랜치 목록)을 모아 바이너리를 한 번 부르고 결과를 그대로 낸다.
#
# 사용: bash rd-workflow/scripts/fr_do/pick.sh --mode interactive|headless [--slugs "<s> <s>"] [--max-streams N]
#        [--root <ROOT>] [--active <active.tsv>] [--exclude "<stem> <stem>"]
# 출력: stream/order/hold/unread/skip/stale 줄(탭 구분). unread 는 related files 에 값이 있는데 경로를 읽지 못한 FR(대화형만). rc 0 정상 / 2 실행 불가.
# 인자는 `--opt 값` 과 `--opt=값` 두 형태로 받는다. 같은 인자가 두 번이면 뒤 값이다.
# 바이너리의 종료 코드 3(판정 불가)은 2 로 바꿔 낸다. 바이너리를 쓸 수 없으면(없음·실행 불가·규약 밖 종료 코드)
# stdout 에 아무것도 내지 않고 stderr 에 `pick.sh: <사유>` 를 낸 뒤 2 로 끝낸다.
# --root 가 없으면 현재 폴더가 아니라 이 스크립트가 놓인 저장소의 기준 체크아웃을 쓴다(handoff.py 와 같음). 평소에는 기본 체크아웃,
# 목표 루프의 루프 체크아웃에 놓인 사본이면 그 체크아웃이고, 이때는 stderr 로 경로를 알린다. 정하지 못하면 2 로 끝낸다.
# 감시 목록과 브랜치 목록은 대화형일 때만 모은다. 대화형이면 감시 목록(active.tsv) 사본을 브랜치 조회보다 먼저 떠서(파일이 없으면 빈 사본) 그 경로를 넘긴다.
#
# bash 3.2 호환.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RD_FR_INDEX_ABI=1
# shellcheck source=/dev/null
[ -f "${SCRIPT_DIR}/../_rd_core_common.sh" ] && source "${SCRIPT_DIR}/../_rd_core_common.sh"

USAGE='사용: bash rd-workflow/scripts/fr_do/pick.sh --mode interactive|headless [--slugs "<s> <s>"] [--max-streams N] [--root <ROOT>] [--active <active.tsv>] [--exclude "<stem> <stem>"]'

usage_err() { printf 'pick.sh: %s\n%s\n' "$1" "$USAGE" >&2; exit 2; }

# ---------------------------------------------------------------- 인자 파싱

MODE=""
SLUGS=""
MAXS=""; MAXS_SET=0
ROOT=""; ROOT_SET=0
ACTIVE=""; ACTIVE_SET=0
EXCLUDE=""
while [ "$#" -gt 0 ]; do
  opt="$1"; val=""
  case "$opt" in
    -h|--help) printf '%s\n' "$USAGE"; exit 0 ;;
    --mode=*|--slugs=*|--max-streams=*|--root=*|--active=*|--exclude=*)
      val="${opt#*=}"; opt="${opt%%=*}"; shift ;;
    --mode|--slugs|--max-streams|--root|--active|--exclude)
      [ "$#" -ge 2 ] || usage_err "${opt} 에 값이 없습니다"
      val="$2"; shift 2 ;;
    *) usage_err "알 수 없는 인자: ${opt}" ;;
  esac
  case "$opt" in
    --mode) MODE="$val" ;;
    --slugs) SLUGS="$val" ;;
    --max-streams) MAXS="$val"; MAXS_SET=1 ;;
    --root) ROOT="$val"; ROOT_SET=1 ;;
    --active) ACTIVE="$val"; ACTIVE_SET=1 ;;
    --exclude) EXCLUDE="$val" ;;
  esac
done
case "$MODE" in
  interactive|headless) ;;
  "") usage_err "--mode 가 필요합니다" ;;
  *) usage_err "--mode 는 interactive·headless 중 하나여야 합니다: ${MODE}" ;;
esac
MAXS_JSON="null"
if [ "$MAXS_SET" = 1 ]; then
  case "$MAXS" in
    -[0-9]*|[0-9]*) ;;
    *) usage_err "--max-streams 가 정수가 아닙니다: ${MAXS}" ;;
  esac
  case "${MAXS#-}" in
    *[!0-9]*|"") usage_err "--max-streams 가 정수가 아닙니다: ${MAXS}" ;;
  esac
  case "$MAXS" in
    -*) usage_err "--max-streams 는 1 이상이어야 합니다" ;;
  esac
  MAXS_JSON="$MAXS"
  while [ "${#MAXS_JSON}" -gt 1 ] && [ "${MAXS_JSON:0:1}" = 0 ]; do MAXS_JSON="${MAXS_JSON:1}"; done
  [ "$MAXS_JSON" != 0 ] || usage_err "--max-streams 는 1 이상이어야 합니다"
fi

# ---------------------------------------------------------------- 바이너리 호출

# 쓸 수 없을 때의 사유 한 줄을 REASON 에 둔다. fr_relations.sh 의 core_reason 과 같은 방식이다.
REASON=""
core_reason() {
  local rc="$1" err="$2" cmd="$3" why n
  why="${err%%$'\n'*}"
  why="${why%.}"
  case "$rc" in
    64|65|69|78) [ -n "$why" ] || why="rd-fr-index ${cmd} 이 비정상 종료했습니다 (종료 코드 ${rc})" ;;
    *)
      n="$why"
      why="rd-fr-index ${cmd} 이 비정상 종료했습니다 (종료 코드 ${rc})"
      [ -z "$n" ] || why="${why}: ${n}" ;;
  esac
  REASON="$why"
}

# base_checkout — 기준 체크아웃 경로. 평소에는 기본 체크아웃(worktree 목록 첫 항목), 목표 루프의 루프 체크아웃에서는 그 체크아웃이다.
#   _state.sh 의 fr_do_main_root 가 그 판정을 한다. 그 파일이 없는 배치에서는 worktree 목록 첫 항목을 쓴다.
#   실패 사유(깨진 루프 기록 등)는 stderr 로 나온다.
default_checkout() { git -C "$SCRIPT_DIR" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p'; }
base_checkout() {
  if [ -f "${SCRIPT_DIR}/_state.sh" ]; then
    ( source "${SCRIPT_DIR}/_state.sh" 2>/dev/null && fr_do_main_root )
  else
    default_checkout
  fi
}

# run_core — 바이너리를 한 번 실행해 stdout(fd 3 → 바깥 치환)·stderr(안쪽 치환)·종료 코드를 받는다.
#   종료 코드를 본 뒤에야 stdout 을 낸다. 0·3 에서만 낸다.
run_core() {
  local res out err rc n json active="null" main="null" fb="null" gc gout apath snap_ok=1
  if ! declare -F rd_core_run >/dev/null; then
    core_reason 69 "rd-core 셸 헬퍼가 없습니다: ${SCRIPT_DIR}/../_rd_core_common.sh" pick
    printf 'pick.sh: %s\n' "$REASON" >&2; return 2
  fi
  [ "$ACTIVE_SET" = 0 ] || active="$(rd_json_str "$ACTIVE")"
  if [ "$MODE" = interactive ]; then
    apath=""; [ "$ACTIVE_SET" = 0 ] || apath="$ACTIVE"
    if [ "$ACTIVE_SET" = 0 ]; then
      if [ "$ROOT_SET" = 0 ]; then gout="$ROOT"; gc=0; else gout="$(base_checkout 2>/dev/null)"; gc=$?; fi
      if [ "$gc" -eq 0 ] && [ -n "$gout" ]; then
        main="$(rd_json_str "$gout")"
        apath="${gout}/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"
      fi
    fi
    # 감시 목록을 브랜치 목록보다 먼저 읽어 사본 경로로 넘긴다(이관 전 pick.py 와 같은 순서). handoff.py 는 브랜치를
    # 만든 뒤 감시 줄을 덧붙이므로(첫 줄이면 파일을 만들므로), 이 순서면 사본에 있는 줄의 브랜치는 아래 목록에 있다.
    # 파일이 없거나 읽지 못하면 빈 사본이다(원래 경로를 넘겨도 바이너리는 빈 목록으로 본다).
    # 사본을 만들지 못하면 브랜치 목록을 넘기지 않는다(null → 모든 감시 줄을 실행 중으로 봄, 거짓 stale 없음).
    if [ -n "$apath" ]; then
      SNAP="$(mktemp "${TMPDIR:-/tmp}/rd-pick-active.XXXXXX" 2>/dev/null)" || SNAP=""
      if [ -n "$SNAP" ]; then
        [ ! -e "$apath" ] || cat 2>/dev/null < "$apath" > "$SNAP" || : > "$SNAP"
        active="$(rd_json_str "$SNAP")"; main="null"
      else
        snap_ok=0
      fi
    fi
    if [ "$snap_ok" = 1 ]; then
      gout="$(git -C "$ROOT" for-each-ref --format='%(refname)' refs/heads/fr 2>/dev/null)"; gc=$?
      [ "$gc" -ne 0 ] || fb="$(rd_json_str "$gout")"
    fi
  fi
  json="{\"mode\":$(rd_json_str "$MODE"),\"root\":$(rd_json_str "$ROOT")"
  json="${json},\"slugs\":$(rd_json_str "$SLUGS"),\"max_streams\":${MAXS_JSON},\"active\":${active}"
  json="${json},\"exclude\":$(rd_json_str "$EXCLUDE"),\"main_checkout\":${main},\"fr_branches\":${fb}}"
  res="$( { err="$(printf '%s' "$json" | rd_core_run fr-index "$RD_FR_INDEX_ABI" pick 2>&1 >&3 3>&-)"; n=$?; printf '%s\037%s\037%s' "$err" "${#err}" "$n"; } 3>&1 )"
  rc="${res##*$'\037'}"; res="${res%$'\037'*}"
  n="${res##*$'\037'}"; res="${res%$'\037'*}"
  if [ "$n" -gt 0 ]; then err="${res: -$n}"; out="${res:0:${#res}-$n}"; else err=""; out="$res"; fi
  case "$rc" in
    0|3)
      printf '%s' "$out"
      [ -z "$err" ] || printf '%s\n' "$err" >&2
      [ "$rc" -eq 3 ] && return 2
      return 0 ;;
  esac
  core_reason "$rc" "$err" pick
  printf 'pick.sh: %s\n' "$REASON" >&2
  return 2
}

SNAP=""
trap '[ -z "$SNAP" ] || rm -f "$SNAP"' EXIT

if [ "$ROOT_SET" = 1 ]; then
  case "$ROOT" in
    ""|-?*)
      printf 'fr_relations.sh: --root 에 값이 없습니다.\npick.sh: candidates 실행 불가 (rc 2)\n' >&2
      exit 2 ;;
  esac
else
  ROOT="$(base_checkout)" || ROOT=""
  if [ -z "$ROOT" ]; then
    printf 'pick.sh: 기준 체크아웃을 찾지 못했습니다 (스크립트 위치: %s) — --root 로 지정하십시오\n' "$SCRIPT_DIR" >&2
    exit 2
  fi
  [ "$ROOT" -ef "$(default_checkout)" ] || printf 'pick.sh: 기본 체크아웃이 아니라 %s 의 FR 목록을 읽습니다\n' "$ROOT" >&2
fi
run_core
exit $?
