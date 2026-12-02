#!/usr/bin/env bash
# fr_relations.sh — FR 관계(의존·시리즈) 판정 진입점.
#
# 판정은 Rust 바이너리 rd-fr-index(rd-core/fr-index/, 규약 문서 rd-core-contract.md 의 `rd-fr-index` 절)가 한다.
# 이 스크립트는 인자를 읽어 바이너리를 한 번 부르고 결과를 그대로 낸다. `in-progress` 만 셸에 남아 있다.
# skill 산문(`/fr list`·autopilot·`/fr do`)은 이 스크립트를 호출해 출력을 표시만 한다.
#
# 서브커맨드:
#   readiness   --root <ROOT>                     활성 FR 1건당 `<stem><TAB><판정>`
#   in-progress --root <ROOT>                     진행 중 FR 1건당 `<stem><TAB><단계>` (읽기 전용, 판정과 무관)
#   validate    --root <ROOT>                     위반 1건당 `<종류><TAB><stem><TAB><설명>`
#   candidates  --root <ROOT> [--slugs "<s> <s>"] 활성 FR 1건당 `<stem><TAB><status><TAB><priority><TAB><판정>`
#                                                 (--slugs 면 지정한 비활성 FR 도 판정 `-` 로 냄)
#   auto-pick   --root <ROOT> [--slugs "<s> <s>"] 첫 줄 select/queue-empty/queue-blocked/unavailable
#
# 판정 값: ready / waiting:<stem>,<stem> / check:<stem>,<stem> / error:<사유>
#
# 종료 코드:
#   readiness    0 정상 / 2 실행 불가
#   in-progress  0 정상 / 2 실행 불가(git worktree list 실패)
#   validate     0 위반 없음(priority-drift 만 있으면 0) / 1 위반 / 2 실행 불가
#   candidates   0 정상 / 2 실행 불가(--slugs 미해결 포함)
#   auto-pick    0 정상 / 2 unavailable(--slugs 미해결 포함)
#
# 바이너리의 종료 코드 3(판정 불가)은 2 로 바꿔 낸다. 바이너리를 쓸 수 없으면(없음·실행 불가·규약 밖 종료 코드)
# stderr 에 사유를 내고 2 로 끝낸다. `auto-pick` 은 stdout 에도 `unavailable` 블록을 낸다.
# 같은 사유를 두 채널에 내는 이유: autopilot 이 stdout 둘째 줄을, ralph_drain.sh 가 stderr 마지막 줄을 중단 사유로 옮긴다.
#
# bash 3.2 호환.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RD_FR_INDEX_ABI=1
# shellcheck source=/dev/null
[ -f "${SCRIPT_DIR}/_rd_core_common.sh" ] && source "${SCRIPT_DIR}/_rd_core_common.sh"

# ---------------------------------------------------------------- 인자 파싱

CMD="${1:-}"
[ "$#" -gt 0 ] && shift

ROOT=""
SLUGS=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --root)
      case "${2-}" in
        ""|-?*) echo "fr_relations.sh: --root 에 값이 없습니다." >&2; exit 2 ;;
      esac
      ROOT="$2"; shift 2 ;;
    --slugs)
      case "${2-}" in
        "") echo "fr_relations.sh: --slugs 에 값이 없습니다." >&2; exit 2 ;;
      esac
      SLUGS="$2"; shift 2 ;;
    *) echo "fr_relations.sh: 알 수 없는 인자: $1" >&2; exit 2 ;;
  esac
done
[ -n "$ROOT" ] || ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

# valid_stem <문자열> — FR stem 형식 `YYYY-MM-DD-<slug>` 인지 본다.
# slug charset 은 `[a-z0-9-]+` 이다.
valid_stem() {
  case "$1" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-*) ;;
    *) return 1 ;;
  esac
  case "${1:11}" in
    ""|*[!a-z0-9-]*) return 1 ;;
  esac
  return 0
}


# ---------------------------------------------------------------- 바이너리 호출

# 쓸 수 없을 때의 사유 한 줄을 REASON 에 둔다. <rc> <stderr> <명령>
#   사유는 stderr 첫 줄에서 끝 마침표 하나를 뗀 값이다. 코드가 64·65·69·78 이 아니거나 첫 줄이 없으면
#   `rd-fr-index <명령> 이 비정상 종료했습니다 (종료 코드 <코드>)` 에 첫 줄을 `: ` 로 붙인다.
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

# run_core <명령> — 바이너리를 한 번 실행해 stdout(fd 3 → 바깥 치환)·stderr(안쪽 치환)·종료 코드를 받는다.
#   끝에 <stderr>\037<stderr 길이>\037<종료 코드> 를 붙이고 오른쪽부터 떼어 낸다(publish_queue.sh 의 _pq_next_action 과 같은 방식).
#   종료 코드를 본 뒤에야 stdout 을 낸다. 0·1·3 에서만 낸다.
run_core() {
  local cmd="$1" res out err rc n json slugs="null"
  if ! declare -F rd_core_run >/dev/null; then
    core_reason 69 "rd-core 셸 헬퍼가 없습니다: ${SCRIPT_DIR}/_rd_core_common.sh" "$cmd"
    unavailable "$cmd"; return 2
  fi
  [ -z "$SLUGS" ] || slugs="$(rd_json_str "$SLUGS")"
  json="{\"root\":$(rd_json_str "$ROOT"),\"slugs\":${slugs}}"
  res="$( { err="$(printf '%s' "$json" | rd_core_run fr-index "$RD_FR_INDEX_ABI" "$cmd" 2>&1 >&3 3>&-)"; n=$?; printf '%s\037%s\037%s' "$err" "${#err}" "$n"; } 3>&1 )"
  rc="${res##*$'\037'}"; res="${res%$'\037'*}"
  n="${res##*$'\037'}"; res="${res%$'\037'*}"
  if [ "$n" -gt 0 ]; then err="${res: -$n}"; out="${res:0:${#res}-$n}"; else err=""; out="$res"; fi
  case "$rc" in
    0|1|3)
      printf '%s' "$out"
      [ -z "$err" ] || printf '%s\n' "$err" >&2
      [ "$rc" -eq 3 ] && return 2
      return "$rc" ;;
  esac
  core_reason "$rc" "$err" "$cmd"
  unavailable "$cmd"
  return 2
}

# unavailable <명령> — 쓸 수 없을 때의 출력. REASON 을 stderr 에 내고, auto-pick 은 stdout 에도 블록을 낸다.
unavailable() {
  [ "$1" != auto-pick ] || printf 'unavailable\n-\t%s\t템플릿 sync 를 다시 하거나 지원 환경(macOS Apple Silicon)에서 실행\n' "$REASON"
  printf 'fr_relations.sh: %s\n' "$REASON" >&2
}

# ---------------------------------------------------------------- in-progress

# 진행 중 FR 을 `<stem><TAB><단계>` 로 낸다. 읽기 전용이다 — `rd task list`(tasks_list.sh)는
# 지연 정리를 하므로 `/fr list` 가 부르지 않고, 같은 출처(task-state)를 여기서 직접 읽는다.
#   ① 체크아웃마다(기본 체크아웃 포함) 그 체크아웃의 task-state 파일
#   ② 체크아웃되지 않은 `fr/*` 브랜치의 tip task-state
#   ③ `/fr do` 의 active.tsv 3번째 칸 — ①② 에서 나오지 않은 stem 만, 단계는 `/fr do 줄기 <slug>`.
#      `fr_do/pick.sh` 와 같은 기준으로, 로컬 브랜치 `fr/<slug>` 가 없다고 git 이 답한(rc 1)
#      줄은 낡은 줄이라 내지 않는다. 그 밖의 git 실패는 진행 중으로 둔다.
# status 가 `대기 중`·`완료`·빈 값이면 진행 중이 아니다. 같은 stem 은 처음 나온 것만 낸다.
IP_BUF=""
IP_SEEN=" "
ip_emit_state() { # ip_emit_state <task-state 내용>
  local st src one stem
  st="$(printf '%s\n' "$1" | awk -F'=' '$1=="status"{sub(/^[^=]+=/,""); print; exit}')"
  case "$st" in ""|"대기 중"|"완료") return 0 ;; esac
  src="$(printf '%s\n' "$1" | awk -F'=' '$1=="source-fr"{sub(/^[^=]+=/,""); print; exit}')"
  local IFS='|'
  for one in $src; do
    stem="${one##*/}"; stem="${stem%.md}"
    valid_stem "$stem" || continue
    case "$IP_SEEN" in *" $stem "*) continue ;; esac
    IP_SEEN="${IP_SEEN}${stem} "
    IP_BUF="${IP_BUF}${stem}	${st}
"
  done
}

cmd_in_progress() {
  local porc line wt="" main="" checked=" " ref slug stem ts gone=" " live=" " rc
  porc="$(git -C "$ROOT" worktree list --porcelain 2>/dev/null)" \
    || { echo "fr_relations.sh: git worktree list 실패 (root=${ROOT})" >&2; return 2; }
  while IFS= read -r line; do
    case "$line" in
      "worktree "*)
        wt="${line#worktree }"
        [ -n "$main" ] || main="$wt"
        ts="${wt}/rd-workflow-workspace/.lifecycle/task-state"
        [ -f "$ts" ] && ip_emit_state "$(cat "$ts")" ;;
      "branch refs/heads/"*) checked="${checked}${line#branch } " ;;
    esac
  done <<EOF
$porc
EOF
  while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    case "$checked" in *" $ref "*) continue ;; esac
    ts="$(git -C "$ROOT" show "${ref}:rd-workflow-workspace/.lifecycle/task-state" 2>/dev/null)" || continue
    ip_emit_state "$ts"
  done <<EOF
$(git -C "$ROOT" for-each-ref --format='%(refname)' 'refs/heads/fr/*' 2>/dev/null)
EOF
  # active.tsv 는 2번째 칸(소유 경로)이 빌 수 있다. 탭 IFS 로 read 하면 빈 칸이 접혀
  # 3번째 칸이 밀리므로 awk 로 1·3번째 칸을 stem 단위로 풀어 \034 로 넘긴다.
  ts="${main}/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"
  if [ -n "$main" ] && [ -f "$ts" ]; then
    while IFS="$(printf '\034')" read -r slug stem; do
      valid_stem "$stem" || continue
      case "$IP_SEEN" in *" $stem "*) continue ;; esac
      # 한 줄의 stem 이 여러 개면 같은 slug 를 다시 묻지 않도록 판정을 기억한다.
      case "$gone" in *" $slug "*) continue ;; esac
      case "$live" in
        *" $slug "*) ;;
        *)
          rc=0
          git -C "$ROOT" show-ref --verify --quiet "refs/heads/fr/${slug}" </dev/null 2>/dev/null || rc=$?
          if [ "$rc" -eq 1 ]; then gone="${gone}${slug} "; continue; fi
          live="${live}${slug} " ;;
      esac
      IP_SEEN="${IP_SEEN}${stem} "
      IP_BUF="${IP_BUF}${stem}	/fr do 줄기 ${slug}
"
    done <<EOF
$(awk -F'\t' '$1!="" {n=split($3,a,";"); for(i=1;i<=n;i++) if(a[i]!="") printf "%s\034%s\n", $1, a[i]}' "$ts")
EOF
  fi
  printf '%s' "$IP_BUF"
  return 0
}

# ---------------------------------------------------------------- 진입점

case "$CMD" in
  readiness)   run_core readiness ;;
  in-progress) cmd_in_progress ;;
  validate)    run_core validate ;;
  candidates)  run_core candidates ;;
  auto-pick)   run_core auto-pick ;;
  ""|-h|--help|help)
    echo "usage: fr_relations.sh {readiness|in-progress|validate|candidates|auto-pick} [--root <ROOT>] [--slugs \"<s> <s>\"]" >&2
    exit 2 ;;
  *)
    echo "fr_relations.sh: 알 수 없는 서브커맨드: ${CMD}" >&2
    exit 2 ;;
esac
exit $?
