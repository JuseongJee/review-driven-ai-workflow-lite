#!/usr/bin/env bash
# tasks_list.sh — 진행 중인 모든 작업의 현황(단계·worktree·세션·뒤처짐) 출력.
#   herdr 를 호출하지 않는다 — herdr 유무와 무관하게 같은 출력을 낸다(rd task list).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_tasks_index.sh"
source "$SCRIPT_DIR/session_launch.sh"

# project_root — 주입값 우선(rd 가 이미 export). 없으면 git 저장소 루트(cwd 기준) —
# SCRIPT_DIR 기반 추정은 쓰지 않는다: 독립 실행(테스트) 시 SCRIPT_DIR 는 실제 dev repo
# 경로이고 cwd 는 fixture 저장소일 수 있어, SCRIPT_DIR 기반 추정은 엉뚱한 루트를 가리킨다.
if [[ -z "${project_root:-}" ]]; then
  project_root="$(git rev-parse --show-toplevel 2>/dev/null)" || project_root="$PWD"
fi
cd "$project_root"

source "$SCRIPT_DIR/_lifecycle_common.sh"
source "$SCRIPT_DIR/../_submodule_common.sh"

# Ctrl-C 를 받으면 다음 단계(worktree·브랜치 삭제)로 가지 않고 INT 로 끝낸다(이유와 싣기 뒤에 거는 까닭은 archive.sh 의 같은 trap).
#   어떻게 끝나든 이 셸이 쥔 락은 푼다. 끝까지 갔다는 표시(_DONE) 없이 0 으로 끝나면 실패로 바꾼다(promote_rollback.sh 의 같은 표시).
_DONE=0; _INT=0
_tl_on_exit() {
  local rc=$?
  tasks_lock_release || true
  if [[ "$_INT" -eq 1 ]] || [[ "$rc" -eq 0 && "$_DONE" -eq 0 ]]; then
    echo "tasks_list: 명령이 중간에 멈췄습니다(위에 오류가 있으면 그 오류, 없으면 종료 신호 때문입니다). 끝나지 않은 것으로 보십시오." >&2; exit 1
  fi
  return 0
}
trap _tl_on_exit EXIT
trap '_INT=1; trap - INT; kill -INT $$' INT

REBUILD=0
# --close-tab-only <slug> — 지연 정리가 탭을 닫는 작업을 이 하나로 한정한다. /fr do 마감(fr_do/close.sh)이 쓴다
#   (그 줄기 탭만 닫음, 사용자 결정 2026-12-05). 다른 작업의 worktree·브랜치 정리는 그대로 하고, 탭은 건드리지 않는다.
TAB_ONLY=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --rebuild) REBUILD=1; shift ;;
    --close-tab-only)
      [[ -n "${2:-}" ]] || { echo "tasks_list: --close-tab-only 에 작업 이름이 필요합니다" >&2; exit 1; }
      TAB_ONLY="$2"; shift 2 ;;
    *) echo "tasks_list: 알 수 없는 옵션: $1" >&2; exit 1 ;;
  esac
done

# ---------------------------------------------------------------------------
# 설정
# ---------------------------------------------------------------------------
_tl_stale_threshold() {
  local cfg="${project_root}/rd-workflow/config/workflow.json"
  local v=""
  if [[ -f "$cfg" ]]; then
    v="$(sed -n 's/.*"stale_behind_threshold"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$cfg" | head -1)"
  fi
  [[ -n "$v" ]] && printf '%s\n' "$v" || printf '20\n'
}

# 전역 기준 값은 저장소 기본 브랜치다. 목표 루프 작업은 색인 행의 target-branch 가 덮는다(goal-loop spec D5 — _tl_row_base).
DEFAULT_BRANCH="$(get_repo_default_branch 2>/dev/null)" || DEFAULT_BRANCH=""
REMOTE_MODE="$(detect_remote_mode 2>/dev/null)" || REMOTE_MODE="local-only"
THRESHOLD="$(_tl_stale_threshold)"

# ---------------------------------------------------------------------------
# --rebuild — git 에서 직접 fr ref 를 열거해 색인을 재구성한다.
#   기존 행을 지우지 않는다(키 단위 upsert 만) — cleanup-pending·launch·launch-token 은
#   그 자체로 보존된다(Task 1 계약: upsert 는 넘긴 키만 갱신한다).
# ---------------------------------------------------------------------------
_tl_rebuild() {
  tasks_lock_acquire "tasks-list-rebuild" "-" || {
    echo "tasks_list: --rebuild 락을 얻지 못했습니다 — 다른 작업이 색인을 쓰는 중일 수 있습니다." >&2
    return 1
  }

  # 1) fr ref 를 먼저 열거한다 — 체크아웃된 것만 보면 --no-worktree 작업을 놓친다.
  #
  #    **복구할 수 없는 `launch` 는 `unknown` 으로 둔다** (change spec 159행·D11 판정 4).
  #    rebuild 는 git 에서 ref 만 볼 수 있을 뿐 그 작업에 세션이 떠 있었는지는 모른다 —
  #    그런데 예전에는 이 값을 **아예 쓰지 않아** 새로 복원된 행이 빈 값으로 남았다.
  #    빈 값은 표시상 「확인 필요」지만 promote 의 재착수 판정에서는 「예약 후 기동 시도」
  #    로 떨어지므로, 색인을 잃은 뒤 rebuild 한 사용자가 **살아 있는 세션 위에 두 번째
  #    세션을 띄우게** 된다(review R5 가 막으려던 바로 그 경로가 rebuild 로 열려 있었다).
  #    이미 값이 있는 행은 덮지 않는다 — 그것은 복구할 수 있었던 사실이다.
  local ref slug cur_launch
  while IFS= read -r ref; do
    [[ -z "$ref" ]] && continue
    slug="${ref#refs/heads/fr/}"
    [[ -z "$slug" || "$slug" == "$ref" ]] && continue
    tasks_index_upsert "$slug" fr-branch="fr/${slug}" >/dev/null 2>&1 || true
    # 목표 루프 작업의 대상 브랜치는 작업 브랜치 끝의 task-state 에서 다시 채운다(goal-loop spec D5).
    _rb_tb="$(git show "${ref}:rd-workflow-workspace/.lifecycle/task-state" 2>/dev/null | awk -F= '$1=="target-branch"{sub(/^[^=]+=/,""); print; exit}')" || _rb_tb=""
    [[ -z "$_rb_tb" ]] || tasks_index_upsert "$slug" target-branch="$_rb_tb" >/dev/null 2>&1 || true
    cur_launch="$(tasks_index_get "$slug" launch 2>/dev/null)" || cur_launch=""
    [[ -z "$cur_launch" ]] && { tasks_index_upsert "$slug" launch=unknown >/dev/null 2>&1 || true; }
  done < <(git for-each-ref --format='%(refname)' 'refs/heads/fr/*' 2>/dev/null)

  # 2) 체크아웃 대조 — git worktree list --porcelain 로 실제 checkout 경로를 찾는다.
  #    여기서 찾은 slug 를 줄 단위로 모아 둔다(bash 3.2 에는 연관배열이 없다). 3) 이
  #    "git 이 체크아웃이라고 말한 작업" 과 그 밖을 가르는 근거다.
  local line wt_path wt_branch
  local found_slugs=""
  wt_path=""; wt_branch=""
  while IFS= read -r line; do
    case "$line" in
      worktree\ *) wt_path="${line#worktree }" ;;
      branch\ refs/heads/fr/*)
        wt_branch="${line#branch refs/heads/}"
        slug="${wt_branch#fr/}"
        if [[ -n "$slug" && -n "$wt_path" ]]; then
          tasks_index_upsert "$slug" worktree-path="$wt_path" checkout=yes >/dev/null 2>&1 || true
          found_slugs="${found_slugs}${slug}
"
        fi
        ;;
      "")
        wt_path=""; wt_branch=""
        ;;
    esac
  done < <(git worktree list --porcelain 2>/dev/null)

  # 3) fr ref 는 있는데 checkout 대조에서 못 찾은 작업은 checkout=none 으로 **덮어쓴다.**
  #    이전 값(`checkout=yes`)을 조건으로 삼지 않는다 (final diff review F2) — 조건으로
  #    삼으면 한 번 yes 였던 행은 그 경로가 다른 브랜치로 넘어가거나 worktree 가 사라져도
  #    영원히 yes 로 남아, rebuild 가 stale 을 복구하지 못한다. rebuild 의 권위는 git 이다.
  #    (worktree-path 는 손대지 않는다 — 이전에 알던 경로가 있으면 "worktree 없음" 판정에
  #     쓰고, checkout=none 인 행의 경로는 대상 판정에서 어차피 git 대조로 걸러진다.)
  while IFS= read -r ref; do
    [[ -z "$ref" ]] && continue
    slug="${ref#refs/heads/fr/}"
    [[ -z "$slug" || "$slug" == "$ref" ]] && continue
    case "
${found_slugs}" in
      *"
${slug}
"*) continue ;;
    esac
    tasks_index_upsert "$slug" checkout=none >/dev/null 2>&1 || true
  done < <(git for-each-ref --format='%(refname)' 'refs/heads/fr/*' 2>/dev/null)

  tasks_lock_release
  return 0
}

if [[ "$REBUILD" -eq 1 ]]; then
  _tl_rebuild || echo "tasks_list: --rebuild 락을 얻지 못해 재구성을 건너뜁니다." >&2
fi

# ---------------------------------------------------------------------------
# 정리 대기 행 지연 정리 — state=cleanup-pending 행마다 남은 것(worktree 등록·로컬 브랜치)을
# 안전할 때만 지우고 색인 행을 지운다. 발행이 끝났는데 호출자 worktree 때문에 archive.sh 가
# 지우지 못한 잔여(skipped-self)가 주 대상이다. 아무것도 안 남은 낡은 행은 예전처럼 행만 지운다.
# 행이 있을 때만 락을 잡고, 못 잡으면 색인을 바꾸지 않고 목록만 보여준다(rc 0). 판정은 락을
# 얻은 뒤 행마다 한다. 결과는 PRUNED_NOTE(낡은 행) 와 SWEEP_NOTES(정리됨·보류·부분 실패)로 모아
# 출력 끝에 낸다. 보류·부분 실패는 실제로 남은 것이 있는 행에서만 낸다.
# ---------------------------------------------------------------------------
PRUNED_NOTE=""
# 파괴적 정리(worktree·브랜치 삭제)는 기본 체크아웃에서 부른 `rd task list` 에서만 한다 — 다른 작업
# worktree 에서 목록만 보려던 호출이 발행 끝난 다른 작업의 worktree 를 지우지 않게 한다. 기본 체크아웃은
# 공유 .git 의 부모 디렉터리다(`archive.sh` Step -1 과 같은 기준). 판정 실패는 기본 체크아웃이 아닌 것으로 본다.
_tl_default_checkout_dir() {
  local common
  common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  [[ "$common" == /* ]] || return 1
  (cd "$(dirname "$common")" 2>/dev/null && pwd -P)
}
_tl_is_default_checkout() {
  local main here
  main="$(_tl_default_checkout_dir)" || return 1
  here="$(pwd -P)" || return 1
  [[ "$main" == "$here" ]]
}
if _tl_is_default_checkout; then _TL_DEFAULT_CHECKOUT=1; else _TL_DEFAULT_CHECKOUT=0; fi
# 이 실행을 부른 위치(물리 경로) — 행마다 「여기가 그 작업의 기준 체크아웃인가」 를 이 값으로 견준다(_tl_row_here_is_base).
_TL_HERE="$(pwd -P 2>/dev/null)" || _TL_HERE=""

SWEEP_NOTES=""
_SWEEP_REMOVED=0
_SWEEP_NAMES=""

_tl_note() { SWEEP_NOTES="${SWEEP_NOTES}${1}"$'\n'; }
_tl_hold() { _tl_note "정리 보류: ${1} — ${2}. 재시도: ${3}"; }  # <slug> <사유> <재시도 안내>
_tl_fail() { _tl_note "정리 부분 실패: ${1} — ${2}. 복구: ${3}"; }  # <slug> <사유> <복구 명령>

# <fr> 브랜치를 체크아웃한 worktree 등록을 "<경로><TAB><locked 0|1|2>" 줄로 낸다. rc 1: 조회 실패.
#   2 는 턴 파일 보존 잠금(이유 머리 RD_TURNS_LOCK_REASON)입니다 — 정리가 턴 파일을 복사한 뒤 풀므로 보류하지 않습니다.
_tl_branch_regs() {
  local out
  out="$(git worktree list --porcelain 2>/dev/null)" || return 1
  printf '%s\n' "$out" | LC_ALL=C awk -v ref="branch refs/heads/$1" -v ours="locked ${RD_TURNS_LOCK_REASON}:" -v oursq="locked \"${RD_TURNS_LOCK_REASON}:" '
    BEGIN { RS = ""; FS = "\n" }
    { p = ""; l = 0; m = 0
      for (i = 1; i <= NF; i++) {
        if ($i ~ /^worktree /) p = substr($i, 10)
        else if ($i == ref) m = 1
        else if (index($i, ours) == 1 || index($i, oursq) == 1) l = 2
        else if ($i == "locked" || $i ~ /^locked /) l = 1
      }
      if (m) print p "\t" l }'
}

# 색인 행을 한 번 읽어 전역 TL_* 를 채운다(서브셸 없이). 행이 없으면 모두 빈 값, rc 1.
#   파싱 규칙은 tasks_index_get 과 같다 — 첫 번째로 일치하는 slug 행, 탭 분리 k=v, 같은 키는 첫 값.
#   작업당 tasks_index_get 을 필드 수만큼 부르면 색인을 그 횟수만큼 다시 읽고 서브셸을 띄운다.
#   색인을 쓴 뒤 같은 slug 의 값을 다시 읽어야 하면 이 함수를 다시 부른다.
_tl_load_row() {  # <slug>
  TL_FR_BRANCH=""; TL_STATE=""; TL_CHECKOUT=""; TL_WORKTREE=""; TL_LAUNCH=""; TL_LAUNCH_BACKEND=""; TL_LAUNCH_TAB=""; TL_AGENT=""; TL_TARGET=""
  local slug="$1" path line fields f k v
  _tasks_shared_dir_fill || :; path="$_TASKS_SD_VAL/tasks.local"
  [[ -f "$path" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "slug=${slug}" || "$line" == "slug=${slug}"$'\t'* ]]; then
      IFS=$'\t' read -r -a fields <<<"$line"
      local seen=" "
      for f in "${fields[@]}"; do
        k="${f%%=*}"; v="${f#*=}"
        case "$seen" in *" $k "*) continue ;; esac
        seen="${seen}${k} "
        case "$k" in
          fr-branch) TL_FR_BRANCH="$v" ;;
          state) TL_STATE="$v" ;;
          checkout) TL_CHECKOUT="$v" ;;
          worktree-path) TL_WORKTREE="$v" ;;
          launch) TL_LAUNCH="$v" ;;
          launch-backend) TL_LAUNCH_BACKEND="$v" ;;
          launch-tab) TL_LAUNCH_TAB="$v" ;;
          agent) TL_AGENT="$v" ;;
          target-branch) TL_TARGET="$v" ;;
        esac
      done
      return 0
    fi
  done <"$path"
  return 1
}

# 방금 _tl_load_row 로 읽은 행의 기준 브랜치: 목표 루프 작업이면 그 루프 브랜치, 아니면 저장소 기본 브랜치.
_tl_row_base() { if [[ -n "${TL_TARGET:-}" ]]; then printf '%s\n' "$TL_TARGET"; else printf '%s\n' "$DEFAULT_BRANCH"; fi; }
# 방금 읽은 행의 기준 체크아웃 경로(물리 경로). 목표 루프 작업이면 그 루프 브랜치를 체크아웃한 worktree, 아니면 기본 체크아웃.
_tl_row_base_checkout() {
  local p
  if [[ -z "${TL_TARGET:-}" ]]; then _tl_default_checkout_dir; return $?; fi
  p="$(git worktree list --porcelain 2>/dev/null | LC_ALL=C awk -v ref="branch refs/heads/$TL_TARGET" '
    /^worktree /{p=$0; sub(/^worktree /,"",p); next}
    $0==ref{print p; exit}')"
  [[ -n "$p" ]] || return 1
  (cd "$p" 2>/dev/null && pwd -P)
}
# 지금 위치가 방금 읽은 행의 기준 체크아웃인가 — worktree·브랜치를 지우는 정리는 거기서 부른 경우에만 한다.
_tl_row_here_is_base() {
  local want
  if [[ -z "${TL_TARGET:-}" ]]; then [[ "$_TL_DEFAULT_CHECKOUT" -eq 1 ]]; return $?; fi
  want="$(_tl_row_base_checkout)" || return 1
  [[ -n "$_TL_HERE" && "$want" == "$_TL_HERE" ]]
}

# 발행 증거가 cleanup-pending 인지. 아니면 rc 1 이고 판정값을 _TL_EV 에 둔다.
_tl_evidence_ok() {  # <slug> <oid>
  _TL_EV="$(tasks_publish_evidence "$1" "$2" "$(_tl_row_base)" "$REMOTE_MODE")"
  [[ "$_TL_EV" == "cleanup-pending" ]]
}

# 발행 큐 요청이 허가 슬롯을 쥔 상태(허가됨·발행 중·부분 완료)인지. 그렇다면 "<상태 표시><TAB><큐의 다음 행동>"
#   (pq_label·_pq_next_action)을 stdout 에 내고 rc 0. 다음 행동은 큐가 실행 위치까지 정한다 — 허가됨·부분 완료는
#   작업 worktree 의 체크아웃이 이 작업이면 그 worktree 의 run, 아니면 체크아웃을 되돌리는 길, worktree 가 없으면
#   취소·다시 만들기(허가됨)나 recover(부분 완료)다.
#   다음 행동은 rd-publish-action 이 정하고, 쓸 수 없으면 「다음 행동 판정 불가 — <사유>」 문구가 들어간다.
#   요청이 없거나 그 밖의 상태면 rc 1, 상태를 판정하지 못하면 rc 3.
#   세 상태를 모두 보는 이유: 부분 완료는 발행 중에서만, 발행 중은 허가됨·부분 완료에서 worktree 안의 rd publish run
#   으로만 들어간다(publish_queue.sh 의 state= 전이). 부분 완료만 보면 검사 뒤 발행 중 → 부분 완료 전이를 놓친다.
#   요청 파일이 없으면 publish_queue.sh 를 부르지 않는다(pq_dir 가 큐 디렉터리를 만든다). publish_queue.sh 는
#   하위 셸에서만 source 한다(_tl_queue_summary 와 같은 이유).
_tl_queue_holding() {  # <slug>
  _tasks_shared_dir_fill || return 1
  # 큐 폴더는 대상별이다(goal-loop spec D4). 정리는 그 행의 기준 체크아웃에서만 하므로 이 위치의 큐가 그 행의 큐다.
  local _qsub
  _qsub="$(rd_publish_queue_subdir 2>/dev/null)" || _qsub="publish-queue"
  [[ -f "$_TASKS_SD_VAL/${_qsub}/${1}.req" ]] || return 1
  (
    set +e +u
    source "$SCRIPT_DIR/publish_queue.sh" >/dev/null 2>&1 || exit 3
    st="$(_pq_state_of "$1" 2>/dev/null)"; rc=$?
    [[ "$rc" -eq 1 ]] && exit 1
    [[ "$rc" -eq 0 ]] || exit 3
    case "$st" in
      granted|running|partial) ;;
      *) exit 1 ;;
    esac
    printf '%s\t%s' "$(pq_label "$st")" "$(_pq_next_action "$1" "$st")"
  )
}

_tl_cp_resolve() {  # <slug> — 지연 정리가 worktree·로컬 브랜치를 풀었으므로 그 정리 잔여 기록을 푼다
  bash "$SCRIPT_DIR/cleanup_pending.sh" resolve "$1" worktree local-branch >/dev/null 2>&1 \
    || echo "tasks_list: 경고 — 정리 잔여 기록 해제 실패: $1" >&2
}

_tl_sweep_one() {  # <slug>
  local slug="$1" fr wt oid regs nregs rp lk rn wn st orc oid2 err
  local again="원인을 해소한 뒤 rd task list 를 다시 실행"
  _tl_load_row "$slug" || :
  fr="$TL_FR_BRANCH"
  [[ -z "$fr" ]] && fr="fr/${slug}"
  wt="$TL_WORKTREE"

  # 1) 상태 수집
  oid="$(git rev-parse --verify --quiet "refs/heads/${fr}^{commit}" 2>/dev/null)" || oid=""
  if ! regs="$(_tl_branch_regs "$fr")"; then
    _tl_hold "$slug" "worktree 목록을 조회하지 못함" "$again"; return 0
  fi
  nregs=0
  [[ -n "$regs" ]] && nregs="$(printf '%s\n' "$regs" | grep -c '')"

  # 2) 아무것도 안 남음 — 행만 지운다
  if [[ -z "$oid" && "$nregs" -eq 0 && ( -z "$wt" || ! -d "$wt" ) ]]; then
    if tasks_index_remove "$slug" >/dev/null 2>&1; then
      _tl_cp_resolve "$slug"
      _SWEEP_REMOVED=$((_SWEEP_REMOVED + 1))
      if [[ -n "$_SWEEP_NAMES" ]]; then _SWEEP_NAMES="${_SWEEP_NAMES}, ${slug}"; else _SWEEP_NAMES="$slug"; fi
    else
      echo "tasks_list: 낡은 정리 대기 기록 삭제 실패: ${slug}" >&2
    fi
    return 0
  fi

  # 2b) 남은 것이 있는데 이 위치가 그 작업의 기준 체크아웃이 아니면 삭제하지 않는다.
  #     일반 작업의 기준 체크아웃은 기본 체크아웃이고, 목표 루프 작업은 그 루프 체크아웃이다(goal-loop spec D5).
  if ! _tl_row_here_is_base; then
    if [[ -n "$TL_TARGET" ]]; then
      _tl_hold "$slug" "목표 루프(${TL_TARGET}) 작업이라 여기서 삭제하지 않음" "루프 체크아웃($(_tl_row_base_checkout 2>/dev/null || printf '%s 를 체크아웃한 worktree' "$TL_TARGET"))에서 rd task list 를 실행"
    else
      _tl_hold "$slug" "기본 체크아웃이 아닌 worktree 에서 실행되어 삭제하지 않음" "기본 체크아웃에서 rd task list 를 실행"
    fi
    return 0
  fi

  # 2c) 발행 큐 요청이 허가 슬롯을 쥔 상태(허가됨·발행 중·부분 완료)면 worktree·브랜치를 남긴다 — 지우면 그 요청을
  #     run 으로 이어 갈 수 없고, recover 의 재개 안내(worktree add)도 fr 브랜치가 있어야 한다. 요청은 슬롯을 쥔 채 남는다.
  local qrc=0 qinfo
  qinfo="$(_tl_queue_holding "$slug")" || qrc=$?
  if [[ "$qrc" -eq 0 ]]; then
    _tl_hold "$slug" "발행 요청이 「${qinfo%%$'\t'*}」 상태라 지우지 않음" "${qinfo#*$'\t'} 뒤 rd task list 를 다시 실행"
    return 0
  elif [[ "$qrc" -ne 1 ]]; then
    _tl_hold "$slug" "발행 요청 상태를 판정하지 못함" "rd publish status ${slug} 로 확인한 뒤 rd task list 를 다시 실행"
    return 0
  fi

  # 3) 발행 증거
  if [[ -z "$oid" ]]; then
    _tl_hold "$slug" "브랜치 ${fr} 는 없는데 worktree 흔적이 남아 발행 증거를 판정할 수 없음" "남은 흔적을 직접 확인(git worktree list, ${wt:--})한 뒤 정리"
    return 0
  fi
  if ! _tl_evidence_ok "$slug" "$oid"; then
    # 발행한 작업의 fr 브랜치에 발행 뒤 커밋을 더했으면(기록 커밋 등) 그 커밋을 이어서 발행하라고 알린다
    #   (FR publish-followup-record-commit-rejected). 버리라고 하지 않는다 — 발행된 작업의 기록이 사라진다.
    local fu_tag fu_tc fu_n fu_rc=0
    fu_tag="$(tasks_index_get "$slug" publish-tag 2>/dev/null)" || fu_tag=""
    if [[ "$_TL_EV" == in-progress && -n "$fu_tag" ]] \
       && fu_tc="$(git rev-parse --verify -q "refs/tags/${fu_tag}^{commit}" 2>/dev/null)"; then
      git merge-base --is-ancestor "$oid" "$fu_tc" >/dev/null 2>&1 || fu_rc=$?
      if [[ "$fu_rc" -eq 1 ]]; then
        fu_n="$(git rev-list --count "${fu_tc}..${oid}" 2>/dev/null)" || fu_n="?"
        _tl_hold "$slug" "발행(${fu_tag}) 뒤 ${fr} 에 더한 커밋 ${fu_n}개가 기본 브랜치에 없어 지우지 않음" \
          "작업 worktree(${wt:-경로 기록 없음})에서 bash rd-workflow/scripts/rd publish request 로 이어서 발행한 뒤 rd task list 를 다시 실행"
        return 0
      fi
    fi
    _tl_hold "$slug" "발행 증거가 ${_TL_EV} 라 지우지 않음" "발행을 마치거나 원인을 해소한 뒤 rd task list 를 다시 실행"
    return 0
  fi

  # 4) worktree 등록 — 정확히 1건이어야 하고 모든 검사를 통과해야 지운다
  if [[ "$nregs" -gt 1 ]]; then
    _tl_hold "$slug" "같은 브랜치를 체크아웃한 worktree 가 ${nregs}건" "git worktree list 로 확인해 직접 정리"
    return 0
  fi
  if [[ "$nregs" -eq 1 ]]; then
    rp="${regs%%$'\t'*}"; lk="${regs##*$'\t'}"
    rn="$(cd "$rp" 2>/dev/null && pwd -P)" || rn=""
    wn=""
    if [[ -n "$wt" ]]; then wn="$(cd "$wt" 2>/dev/null && pwd -P)" || wn=""; fi
    if [[ -z "$rn" || -z "$wn" || "$rn" != "$wn" ]]; then
      _tl_hold "$slug" "worktree 경로 불일치 (등록: ${rp}, 기록: ${wt:--})" "git worktree list 로 확인해 직접 정리"
      return 0
    fi
    if [[ "$lk" == "1" ]]; then
      _tl_hold "$slug" "worktree 가 locked 상태" "git worktree unlock ${rp} 뒤 rd task list 를 다시 실행"
      return 0
    fi
    if ! st="$(git -C "$rn" -c status.showUntrackedFiles=normal status --porcelain 2>/dev/null)"; then
      _tl_hold "$slug" "worktree 상태를 조회하지 못함" "$again"
      return 0
    fi
    if [[ -n "$st" ]]; then
      _tl_hold "$slug" "미커밋 변경이 있음 ($(printf '%s\n' "$st" | grep -c '')건)" "${rp} 의 변경을 커밋하거나 버린 뒤 rd task list 를 다시 실행"
      return 0
    fi
    orc=0; tasks_path_occupied "$rn" || orc=$?
    tab_why=""
    if [[ "$orc" -eq 0 ]]; then
      # 점유 중이면 끝난 작업 탭인지 보고 닫는다 (change spec D14). 닫았으면 탭 셸이 끝나길 기다려 다시 본다.
      #   판정 규칙은 session_tab_close_if_ended 머리 주석에 있다(입력 대기 세션도 닫으므로 발행 증거 확인 뒤에만 부른다).
      #   --close-tab-only 로 다른 작업을 지정했으면 이 작업의 탭은 건드리지 않는다(다음 rd task list 가 닫는다).
      trc=1
      if [[ -n "$TAB_ONLY" && "$slug" != "$TAB_ONLY" ]]; then
        tab_why="다른 작업의 마감 정리라 닫지 않음"
      else
        trc=0; tab_why="$(session_tab_close_if_ended "$slug")" || trc=$?
      fi
      if [[ "$trc" -eq 0 ]]; then
        _tl_note "탭 닫음: ${slug}"
        tab_why=""
        # 0.5초 쉬고 다시 보기를 최대 10번 한다(쉬는 시간 합 5초). 닫은 탭의 claude 가 끝나며 SessionEnd hook 을 돌리면
        #   점유가 늦게 풀릴 수 있다. 풀린 회차에서 바로 멈춘다. 10번 뒤에도 점유면 아래에서 보류한다.
        for _i in 1 2 3 4 5 6 7 8 9 10; do
          sleep 0.5
          orc=0; tasks_path_occupied "$rn" || orc=$?
          [[ "$orc" -eq 0 ]] || break
        done
      elif [[ "$trc" -eq 2 ]]; then
        tab_why=""
      fi
    fi
    if [[ "$orc" -eq 0 ]]; then
      _tl_hold "$slug" "점유 — 세션이 ${rp} 안에 있음${tab_why:+ (탭: ${tab_why%% — *})}" "그 세션을 닫거나 worktree 를 나온 뒤 rd task list 를 다시 실행"
      return 0
    elif [[ "$orc" -ne 1 ]]; then
      _tl_hold "$slug" "점유 판정불가(${TASKS_OCCUPIED_REASON:-알 수 없음})" "lsof 를 확인한 뒤 rd task list 를 다시 실행"
      return 0
    fi
    local _rrc=0 _hi; err="$(rd_worktree_remove_safe "$rn")" || _rrc=$?
    if [[ "$_rrc" -eq 1 ]]; then
      _hi="$(rd_worktree_hold_info "${err%%$'\t'*}" "${err#*$'\t'}" "$rn")"
      _tl_hold "$slug" "${_hi%%$'\t'*}" "${_hi#*$'\t'} 로 확인한 뒤 rd task list 를 다시 실행"
      return 0
    elif [[ "$_rrc" -ne 0 ]]; then
      _tl_fail "$slug" "worktree 제거 실패 (${err//$'\n'/ })" "git worktree remove ${rp}"
      return 0
    fi
  fi

  # 5) 로컬 브랜치 — 등록 0건과 증거를 다시 확인하고, 읽은 oid 일 때만 지운다(expected-old)
  if ! regs="$(_tl_branch_regs "$fr")" || [[ -n "$regs" ]]; then
    _tl_hold "$slug" "worktree 등록이 남아 있거나 조회하지 못함" "$again"
    return 0
  fi
  oid2="$(git rev-parse --verify --quiet "refs/heads/${fr}^{commit}" 2>/dev/null)" || oid2=""
  if [[ "$oid2" != "$oid" ]] || ! _tl_evidence_ok "$slug" "$oid"; then
    _tl_hold "$slug" "판정 뒤 브랜치 ${fr} 가 바뀌었거나 발행 증거가 ${_TL_EV:-바뀜}" "$again"
    return 0
  fi
  if ! err="$(git update-ref -d "refs/heads/${fr}" "$oid" 2>&1)"; then
    _tl_fail "$slug" "로컬 브랜치 ${fr} 삭제 거부 (${err//$'\n'/ })" "브랜치 tip 을 확인한 뒤 rd task list 를 다시 실행하거나 git branch -D ${fr}"
    return 0
  fi

  # 6) 둘 다 없음을 확인한 뒤에만 색인 행을 지운다
  if git rev-parse --verify --quiet "refs/heads/${fr}" >/dev/null 2>&1 \
     || ! regs="$(_tl_branch_regs "$fr")" || [[ -n "$regs" ]]; then
    _tl_fail "$slug" "삭제 뒤 브랜치 또는 worktree 등록이 남아 있음" "git worktree list·git branch 로 확인"
    return 0
  fi
  if ! tasks_index_remove "$slug" >/dev/null 2>&1; then
    _tl_fail "$slug" "색인 행 삭제 실패" "rd task list --rebuild 뒤 다시 실행"
    return 0
  fi
  _tl_cp_resolve "$slug"
  if [[ "$nregs" -eq 1 ]]; then
    _tl_note "정리됨: ${slug} — worktree·로컬 브랜치 제거, 색인 행 삭제"
  else
    _tl_note "정리됨: ${slug} — 로컬 브랜치 제거, 색인 행 삭제"
  fi
}

_tl_sweep_pending() {
  local slug st candidates="" total=0 remaining marker mpid
  while IFS= read -r slug; do
    [[ -z "$slug" ]] && continue
    st="$(tasks_index_get "$slug" state 2>/dev/null)" || st=""
    if [[ "$st" == "cleanup-pending" ]]; then
      candidates="${candidates}${slug}
"
      total=$((total + 1))
    fi
  done < <(tasks_index_all_slugs 2>/dev/null)
  [[ -z "$candidates" ]] && return 0

  # 락은 행 하나의 판정~삭제 구간에만 잡는다. 발행(archive.sh)이 락을 기다리는 중이면
  # (archive-waiting 표지의 pid 가 살아 있음) 행 사이에서 양보한다 — 연속 재획득 기아 방지.
  marker="$(tasks_shared_dir 2>/dev/null)/archive-waiting"
  remaining="$total"
  while IFS= read -r slug; do
    [[ -z "$slug" ]] && continue
    mpid="$(cat "$marker" 2>/dev/null || true)"
    case "$mpid" in
      ''|*[!0-9]*) ;;
      *)
        if kill -0 "$mpid" 2>/dev/null; then
          echo "tasks_list: 낡은 정리 대기 기록 정리를 양보함 — 발행 대기 중 (남은 ${remaining}건)" >&2
          break
        fi
        ;;
    esac
    if ! tasks_lock_acquire "tasks-list-prune" "-"; then
      echo "tasks_list: 낡은 정리 대기 기록 정리를 건너뜀 — 락을 얻지 못했습니다 (남은 ${remaining}건)" >&2
      break
    fi
    # 락을 얻은 뒤 행을 다시 판정한다 — 그 사이 다른 실행이 행을 바꿨을 수 있다.
    st="$(tasks_index_get "$slug" state 2>/dev/null)" || st=""
    if [[ "$st" == "cleanup-pending" ]]; then
      _tl_sweep_one "$slug"
    fi
    tasks_lock_release || true
    remaining=$((remaining - 1))
  done <<< "$candidates"

  if [[ "$_SWEEP_REMOVED" -ge 1 ]]; then
    PRUNED_NOTE="정리: 낡은 정리 대기 기록 ${_SWEEP_REMOVED}건 삭제 (${_SWEEP_NAMES})"
  fi
  return 0
}

_tl_sweep_pending

# ---------------------------------------------------------------------------
# 발행 증거 판정 (spec D8) — merge 여부는 발행 완료의 증거가 아니다.
#   stdout: in-progress | needs-verify | cleanup-pending
#
# 단일 출처는 `_tasks_index.sh` 의 `tasks_publish_evidence` 다 (2026-09 final diff
# review I2) — promote.sh 의 재착수 판정(D8)도 같은 함수를 쓴다. 이 wrapper 는
# 이 파일 안에서 이미 계산해 둔 DEFAULT_BRANCH·REMOTE_MODE 를 넘기기만 한다.
# ---------------------------------------------------------------------------
_tl_publish_evidence() {
  tasks_publish_evidence "$1" "$2" "$(_tl_row_base)" "$REMOTE_MODE"
}

# ---------------------------------------------------------------------------
# 직접 설치 PR 표시 (spec D5) — 색인에 pr-head·pr-url 이 있는 작업만 본다.
#   stdout 첫 줄: none | waiting | linked. 둘째 줄부터: 사람에게 보일 행동 줄 한 줄.
#   waiting: dpr_pr_waiting(색인 pr-head == fr tip, state≠cleanup-pending) 이 참이고, gh 로 PR 상태를 조회한다.
#   linked : PR 대기는 아니지만 pr-url 이 있다 — 실제 단계를 그대로 두고 연결된 PR 만 알린다(gh 조회 없음).
# 판정은 `rd task status` 와 같은 dpr_pr_waiting 한 함수다. gh·함수 로드는 하위 셸에서만 한다
# (이 스크립트의 셸 옵션·함수를 건드리지 않기 위함). gh 시간 상한은 tp_gh(RD_PR_CHECK_TIMEOUT) 가 건다.
# ---------------------------------------------------------------------------
_tl_pr_info() {  # <slug> <fr_ref>
  local slug="$1" fr_ref="$2" url head
  url="$(tasks_index_get "$slug" pr-url 2>/dev/null)" || url=""
  head="$(tasks_index_get "$slug" pr-head 2>/dev/null)" || head=""
  if [[ -z "$url" && -z "$head" ]]; then printf 'none\n'; return 0; fi
  (
    set +e +u
    source "$SCRIPT_DIR/_team_publish_common.sh" >/dev/null 2>&1 \
      && source "$SCRIPT_DIR/_direct_pr_common.sh" >/dev/null 2>&1 \
      || { printf 'none\n'; exit 0; }
    if ! dpr_pr_waiting "$slug" "$fr_ref"; then
      if [[ -n "$url" ]]; then printf 'linked\n→ 연결된 PR: %s\n' "$url"; else printf 'none\n'; fi
      exit 0
    fi
    check="bash rd-workflow/scripts/rd pr check --task ${slug}"
    if [[ -z "$url" ]]; then
      printf 'waiting\n→ PR 주소가 기록되지 않았습니다 — bash rd-workflow/scripts/rd pr open --task %s\n' "$slug"
      exit 0
    fi
    lim="${RD_PR_CHECK_TIMEOUT:-15}"
    out="$(tp_gh "$lim" pr view "$url" --json state,mergeable,reviewDecision 2>/dev/null)" || out=""
    cls="$(printf '%s' "$out" | python3 -I -c '
import json, sys
try:
    d = json.load(sys.stdin)
    assert isinstance(d, dict)
except Exception:
    print("ERROR"); sys.exit(0)
st = str(d.get("state") or ""); mg = str(d.get("mergeable") or ""); rv = str(d.get("reviewDecision") or "")
if st == "MERGED": print("MERGED")
elif st == "CLOSED": print("CLOSED")
elif rv == "CHANGES_REQUESTED": print("CHANGES_REQUESTED")
elif mg == "CONFLICTING": print("CONFLICTING")
else: print("OPEN")
' 2>/dev/null)" || cls="ERROR"
    case "$cls" in
      MERGED)            act="→ merge 됨: ${check} --apply" ;;
      CLOSED)            act="→ 닫힘: ${check} 로 선택지 확인" ;;
      CHANGES_REQUESTED) act="→ 수정 요청: bash rd-workflow/scripts/rd pr reopen --task ${slug}" ;;
      CONFLICTING)       act="→ 충돌: ${check} 로 복구 순서 확인" ;;
      OPEN)              act="→ PR 검토 중: ${url}" ;;
      *)                 act="→ PR 상태 조회 실패 — ${check}" ;;
    esac
    printf 'waiting\n%s\n' "$act"
  ) || printf 'none\n'
}

# ---------------------------------------------------------------------------
# 단계(status) 읽기 — 체크아웃된 작업은 worktree 의 task-state, 비체크아웃(spec D13)은
# fr tip 의 blob 을 읽는다. 지금 checkout 된 baseline task-state 파일을 그대로 읽으면
# 엉뚱한 상태를 보여준다.
# ---------------------------------------------------------------------------
_tl_read_status() {
  local checked_out="$1" wt="$2" fr_ref="$3"
  local raw=""
  if [[ "$checked_out" == "yes" && -n "$wt" && -d "$wt" ]]; then
    raw="$(awk -F'=' '$1=="status"{sub(/^[^=]+=/,""); print; exit}' \
      "${wt}/rd-workflow-workspace/.lifecycle/task-state" 2>/dev/null)" || raw=""
  else
    raw="$(git show "${fr_ref}:rd-workflow-workspace/.lifecycle/task-state" 2>/dev/null \
      | awk -F'=' '$1=="status"{sub(/^[^=]+=/,""); print; exit}')" || raw=""
  fi
  [[ -n "$raw" ]] && printf '%s\n' "$raw" || printf '(알 수 없음)\n'
}

# ---------------------------------------------------------------------------
# 세션 열 — launch 값을 한국어로 표시하고, ok 가 아니면 다음 행동 줄을 붙인다.
# ---------------------------------------------------------------------------
# 표시 문구는 `session_launch.sh` 의 `task_launch_label` **한 곳**에서만 만듭니다 (F8).
# 여기에 case 문을 다시 두면 세션 시작 요약과 다시 갈라집니다 — 실제로 갈라졌던 자리입니다.
_tl_launch_label() {  # <launch-raw>
  task_launch_label "${1-}"
}

# **`unknown` 에 기동 명령을 권하지 않는다** (final diff review F1). unknown 은 "세션이
# 없다" 가 아니라 "확인되지 않았다" 이므로, 곧바로 `cd ... && claude` 를 권하면 살아 있는
# 세션 위에 두 번째 세션을 띄우게 된다. 확인·해소·인계 전달을 함께 하는 같은 복구 경로
# (`rd task resolve-launch`)로 연결한다 — 그 명령이 살아 있으면 ok 로 확정하고 인계를
# 전달하며, 죽었으면 failed 로 확정하고 그때 수동 기동 명령을 제시한다.
_tl_launch_action() {  # <slug> <launch-raw> <wt>
  local slug="$1" launch="$2" wt="$3"
  case "$launch" in
    ok) printf '' ;;
    launching|unknown|"")
      printf '→ 확인: rd task resolve-launch %s\n' "$slug" ;;
    failed|none|*)
      if [[ -n "$wt" ]]; then
        # 선택은 행 순회 루프가 한 번 해 둔다(SL_MODEL·SL_EFFORT) — 명령 치환 안이라 여기서 부르지 않는다(spec D6).
        printf '→ %s\n' "$(session_launch_command "$wt" "$slug" "${TL_ROW_MODEL-}" "${TL_ROW_EFFORT-}" "${TL_AGENT:-claude}")"
      else
        printf '→ 확인: rd task resolve-launch %s\n' "$slug"
      fi
      ;;
  esac
}

# 발행 큐 요약 (change spec D9) — 큐 디렉터리가 없거나 대기 요청이 없으면 줄을 내지 않는다.
# publish_queue.sh 는 하위 셸에서만 source 한다 (이 스크립트의 셸 옵션·함수를 건드리지 않기 위함).
_tl_queue_summary() {
  local shared
  shared="$(git -C "$project_root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
  [[ -d "${shared}/rd-workflow/$(rd_publish_queue_subdir "$project_root" 2>/dev/null || printf 'publish-queue')" ]] || return 0
  (
    set +e +u
    source "$SCRIPT_DIR/publish_queue.sh" >/dev/null 2>&1 || exit 0
    # 요청 파일마다 프로세스를 만들지 않도록 큐를 한 번에 읽는다(_pq_scan_reqs). 손상된 상태 값은 세지 않는다.
    _pq_dir_fill || exit 0
    _pq_scan_reqs "$_PQ_DIR_VAL"
    n=0; i=0
    while (( i < _PQ_RN )); do
      case "${_PQ_RSTATE[i]}" in requested|user-approval) n=$((n+1)) ;; esac
      i=$((i+1))
    done
    (( n > 0 )) || exit 0
    active="$(pq_slot_get)"
    printf '\n발행 큐: 요청 %d · 허가 %s\n' "$n" "${active:-없음}"
  ) || true
}

# PR 검토 중 표 (change spec D7·AC4b) — Status 가 `PR 검토 중` 인 작업의 submodule 마다 한 줄.
# 대상은 두 곳이다: 색인의 fr worktree 작업, 그리고 기본 체크아웃에서 fr 브랜치 없이 한 작업(task-state fr-branch=null).
# no-fr 작업은 색인에 없고 task-state·PR 기록이 기본 체크아웃에 있다. tip 은 그 HEAD 이고, 기준점은 rd pr open 과 같이
# fr-branch 값 null 로 판정한다(tp_target_base 의 base-commit 기준).
# 기존 본문 루프와 별개로 색인을 다시 읽는다(진행 중 판정·출력 형식을 건드리지 않기 위함).
# 하위 셸에서만 T3 공용 함수를 source 한다. source 에 실패하면 표를 생략하고 경고 한 줄만 낸다.
# gh 는 기록 state=open 줄에서만 부른다(조회만, --apply 없음). 시간 상한은 tp_pr_state 안(RD_PR_CHECK_TIMEOUT)에 있다.
_tl_pr_review_rows() {
  (
    set +e +u
    rows=""
    tp_loaded=0
    cfgd=""
    trap '[[ -n "$cfgd" ]] && rm -rf "$cfgd"' EXIT
    # 행동 줄의 값 인용 — 복사해 붙인 명령에서 경로·작업 이름·PR 주소가 인자 하나로 그대로 읽히게 작은따옴표로 감싼다.
    # 큰따옴표 안에서는 대화형 bash·zsh 가 ! 를 이력 확장하므로 쓰지 않는다. 값 안의 ' 는 '\'' 로 끊어 잇는다.
    _tl_q() {
      local v="$1" sq="'"
      v="${v//$sq/$sq\\$sq$sq}"
      printf "'%s'" "$v"
    }
    # fr 작업 줄의 set-status 는 --task <slug> 로 대상을 고정한다 — 현재 위치만으로 고르면, 목록 뒤에 색인 행이 사라졌을 때
    # 남은 다른 작업이 골라진다. --task 는 그 작업이 색인에 없으면 아무것도 바꾸지 않고 멈춘다.
    # 기본 체크아웃 작업(fr-branch=null)은 색인에 없어 --task 로 고를 수 없으므로 접미사 없이 기본 체크아웃 경로에서 실행하게 한다.
    # 대상 선택은 기본 체크아웃의 task-state 가 진행 중 작업이면 그 작업을 고르고, 목록 뒤에 그 작업이 끝났으면(대기 중)
    # 색인의 다른 작업을 자동으로 고르지 않고 멈춘다(change spec D2·D3).
    # 작업 하나의 표 줄을 rows 에 더한다. <slug> <작업 경로> <fr-branch 값(fr/<slug> 또는 null)> <tip 커밋(빈 값 허용)>
    _tl_pr_task_rows() {
      local slug="$1" wt="$2" fr_ref="$3" tip_c="$4" cdq task_opt=""
      cdq="cd $(_tl_q "$wt") &&"
      if [[ "$tp_loaded" == 0 ]]; then
        source "$SCRIPT_DIR/_team_publish_common.sh" >/dev/null 2>&1 \
          && command -v tp_pr_state >/dev/null 2>&1 \
          || { printf '\n경고: PR 검토 중 표를 만들 수 없습니다(_team_publish_common.sh 를 읽지 못했습니다).\n'; exit 0; }
        tp_loaded=1
        # fr tip 설정을 풀 임시 root. 만들지 못하면 PR 검토 중 표만 생략합니다(목록 본문은 그대로 — 하위 셸 실패는 || true 가 받음).
        cfgd="$(mktemp -d "${TMPDIR:-/tmp}/rd-tlcfg.XXXXXX")" || { printf '\n경고: PR 검토 중 표를 만들 수 없습니다(임시 디렉터리를 만들지 못했습니다).\n'; exit 1; }
      fi
      rec="${wt}/${RD_TEAM_PR_RECORD}"
      seen=" "; srows=""; trows=""; t_failed=""
      # 기록 경로를 먼저 모은다 — 대상 판정(아래)이 기록 행보다 먼저 돌아 merge 된 PR 행의 안내를 정한다.
      if [[ -f "$rec" ]]; then
        while IFS=$'\t' read -r r_path _r_rest || [[ -n "$r_path" ]]; do
          [[ -z "$r_path" || "$r_path" == "path" ]] || seen="${seen}${r_path} "
        done < "$rec"
      fi
      # 기록에 없는데 gitlink 가 바뀐 submodule 중 mode=manual 인 것은 반영하지 않는 대상이다.
      # 기준은 rd pr open·check 와 같다: 반영 대상 기준점(tp_target_base, spec D2-1), fr tip 에 커밋된 workflow.json.
      # 대상 경로는 리뷰한 범위로 한정한다(tp_reviewed_head, rd pr open·check 와 같은 계산).
      # 기준점·리뷰한 끝을 정하지 못하면 --apply 가 rc 2 로 멈추므로 대상 판정 실패로 원인·복구를 보인다.
      base_c=""; rhead_c=""
      if [[ -n "$tip_c" ]]; then
        if ! base_c="$(tp_target_base "$wt" "$tip_c" "$fr_ref" 2>"$cfgd/base.err")" || [[ -z "$base_c" ]]; then
          base_c=""; t_failed=1
          trows="${trows}${slug}	-	-	대상 판정 실패	→ $(tp_base_fail_line "$cfgd/base.err")"$'\n'
        elif ! rhead_c="$(tp_reviewed_head "$wt" "$tip_c" 2>/dev/null)"; then
          base_c=""; t_failed=1
          trows="${trows}${slug}	-	-	대상 판정 실패	→ seal 마커의 리뷰한 끝 커밋을 읽을 수 없습니다 / 복구: ${_TP_NEW_SESSION_HINT}"$'\n'
        fi
      fi
      if [[ -n "$base_c" ]] && tp_tip_config_root "$wt" "$tip_c" "$cfgd"; then
        # 대상 판정 실패는 빈 대상처럼 숨기지 않고 원인과 함께 한 줄로 보인다(PR 기록 행은 위에 그대로).
        if t_out="$(tp_targets "$wt" "$base_c" "$tip_c" "$rhead_c" 2>"$cfgd/targets.err")"; then
          while IFS=$'\t' read -r t_path _o _n; do
            [[ -z "$t_path" ]] && continue
            case "$seen" in *" ${t_path} "*) continue ;; esac
            [[ "$(tp_config "$cfgd" "$t_path" mode 2>/dev/null)" == "manual" ]] || continue
            trows="${trows}${slug}	${t_path}	-	반영하지 않음	→ team_publish.mode 가 manual 입니다"$'\n'
          done <<< "$t_out"
        else
          t_cause="$(sed -n 1p "$cfgd/targets.err" 2>/dev/null)"; t_cause="${t_cause#tp_targets: }"
          t_failed=1
          trows="${trows}${slug}	-	-	대상 판정 실패	→ ${t_cause:-gitlink 비교에 실패했습니다}"$'\n'
        fi
      fi
      if [[ -f "$rec" ]]; then
        while IFS=$'\037' read -r r_path r_repo r_branch r_base r_url r_head r_state r_merged r_commits || [[ -n "$r_path" ]]; do
          [[ -z "$r_path" || "$r_path" == "path" ]] && continue
          case "$r_state" in
            pushed)
              srows="${srows}${slug}	${r_path}	-	push 완료	→ 반영 끝: 팀 브랜치 ${r_branch} 에 push 했습니다"$'\n' ;;
            merged)
              srows="${srows}${slug}	${r_path}	${r_url}	merge 반영됨	→ 모든 PR 이 반영되면 rd pr check --apply 가 Status 를 옮깁니다"$'\n' ;;
            closed)
              srows="${srows}${slug}	${r_path}	${r_url}	닫힘	→ 닫힌 PR 입니다: ${cdq} bash rd-workflow/scripts/rd pr check"$'\n' ;;
            open)
              res="$(tp_pr_state "$r_url" 2>/dev/null)" || res=""
              # 빈 칸이 이어지므로 read 가 아니라 cut 으로 자른다(탭은 IFS 공백이라 빈 칸이 합쳐진다).
              verdict="$(printf '%s' "$res" | cut -f1)"; summary="$(printf '%s' "$res" | cut -f5-)"
              case "$verdict" in
                MERGED)
                  # 대상 판정에 실패한 작업은 --apply 가 rc 2 로 멈추므로 실행할 수 없는 명령을 안내하지 않는다.
                  if [[ -n "$t_failed" ]]; then
                    srows="${srows}${slug}	${r_path}	${r_url}	merge 됨	→ merge 됨: 아래 대상 판정 실패를 먼저 해결해야 rd pr check --apply 가 진행됩니다"$'\n'
                  else
                    srows="${srows}${slug}	${r_path}	${r_url}	merge 됨	→ merge 됨: ${cdq} bash rd-workflow/scripts/rd pr check --apply"$'\n'
                  fi ;;
                CHANGES_REQUESTED)
                  # 기본 체크아웃 작업은 --task 를 붙이지 않는다(위 주석).
                  task_opt=""; [[ "$fr_ref" == null ]] || task_opt=" --task $(_tl_q "$slug")"
                  srows="${srows}${slug}	${r_path}	${r_url}	수정 요청	→ 수정 요청: ${summary:-(의견 없음)} / 반영하려면 ${cdq} bash rd-workflow/scripts/rd task set-status \"구현 중\"${task_opt}"$'\n' ;;
                CLOSED)
                  srows="${srows}${slug}	${r_path}	${r_url}	닫힘	→ PR 이 merge 없이 닫혔습니다: ${cdq} bash rd-workflow/scripts/rd pr check"$'\n' ;;
                OPEN)
                  srows="${srows}${slug}	${r_path}	${r_url}	검토 대기	→ 팀의 검토·merge 를 기다립니다"$'\n' ;;
                *)
                  srows="${srows}${slug}	${r_path}	${r_url}	조회 실패	→ ${summary:-gh 조회에 실패했습니다} / 나중에 rd task list 를 다시 실행하십시오"$'\n' ;;
              esac ;;
          esac
        done < <(tr '\t' '\037' < "$rec")   # 탭은 IFS 공백이라 빈 칸이 합쳐지므로 비공백 구분자로 바꾼다
      fi
      # 기본 체크아웃 작업의 대상 판정 실패 복구(rd task set-base 등)는 실행한 위치의 task-state 를 고치므로, 다른 worktree 에서
      # 목록을 본 사용자가 실행 위치를 알 수 있게 기본 체크아웃 경로를 붙인다.
      if [[ "$fr_ref" == null && -n "$trows" ]]; then
        trows="$(printf '%s' "$trows" | TL_LOC="복구 명령은 기본 체크아웃에서 실행합니다: ${cdq} <복구 명령>" \
          LC_ALL=C awk -F'\t' -v OFS='\t' '$4 == "대상 판정 실패" { $5 = $5 " / " ENVIRON["TL_LOC"] } { print }')"$'\n'
      fi
      rows="${rows}${srows}${trows}"
    }
    while IFS= read -r slug; do
      [[ -z "$slug" ]] && continue
      _tl_load_row "$slug" || continue
      [[ "$TL_CHECKOUT" == "yes" && -n "$TL_WORKTREE" && -d "$TL_WORKTREE" ]] || continue
      fr_ref="${TL_FR_BRANCH:-fr/${slug}}"
      [[ "$(_tl_read_status yes "$TL_WORKTREE" "$fr_ref")" == "PR 검토 중" ]] || continue
      _tl_pr_task_rows "$slug" "$TL_WORKTREE" "$fr_ref" \
        "$(git -C "$TL_WORKTREE" rev-parse -q --verify "refs/heads/${fr_ref}^{commit}" 2>/dev/null)"
    done <<< "${SLUGS:-}"
    # no-fr 작업 — 기본 체크아웃의 task-state 를 읽는다(어느 worktree 에서 불러도 같은 곳).
    if main_wt="$(_tl_default_checkout_dir)"; then
      ts="${main_wt}/rd-workflow-workspace/.lifecycle/task-state"
      nf_br="$(awk -F'=' '$1=="fr-branch"{sub(/^[^=]+=/,""); print; exit}' "$ts" 2>/dev/null)"
      nf_st="$(awk -F'=' '$1=="status"{sub(/^[^=]+=/,""); print; exit}' "$ts" 2>/dev/null)"
      nf_slug="$(awk -F'=' '$1=="short-title"{sub(/^[^=]+=/,""); print; exit}' "$ts" 2>/dev/null)"
      if [[ "$nf_br" == "null" && "$nf_st" == "PR 검토 중" ]]; then
        [[ -n "$nf_slug" && "$nf_slug" != "-" ]] || nf_slug="(기본 체크아웃)"
        _tl_pr_task_rows "$nf_slug" "$main_wt" null \
          "$(git -C "$main_wt" rev-parse -q --verify "HEAD^{commit}" 2>/dev/null)"
      fi
    fi
    [[ -n "$rows" ]] || exit 0
    printf '\nPR 검토 중\n'
    printf '작업\t경로\tPR\t상태\t남은 행동\n'
    # %b 를 쓰지 않는다 — gh 요약·브랜치 이름의 역슬래시(\c·\033)가 해석돼 출력이 끊기거나 터미널을 바꾼다.
    { printf '%s' "$rows" | column -t -s $'\t' 2>/dev/null; } || printf '%s' "$rows"
  ) || true
}

# 끊긴 선점 점검 (issue-queue-take, change spec 3.7) — 팀 Issue 선점 장부가 없거나 비면 아무것도
# 내지 않고 issue_queue.sh 도 실행하지 않는다. stale 이 실패해도 종료 코드를 바꾸지 않고 경고 한 줄만 낸다.
_tl_issue_claims_report() {
  local ledger out line url reason cmd n=0 body=""
  if [[ -n "${RD_ISSUE_LEDGER:-}" ]]; then
    ledger="$RD_ISSUE_LEDGER"
  else
    ledger="$(git -C "$project_root" rev-parse --git-common-dir 2>/dev/null)" || return 0
    [[ "$ledger" == /* ]] || ledger="$project_root/$ledger"
    ledger="$ledger/rd-issue-claims.tsv"
  fi
  [[ -s "$ledger" ]] || return 0
  if ! out="$(bash "${RD_ISSUE_QUEUE:-$SCRIPT_DIR/../issue_queue.sh}" stale 2>/dev/null)"; then
    echo "tasks_list: 경고 — 끊긴 선점 점검 실패 (issue_queue.sh stale)" >&2
    return 0
  fi
  while IFS=$'\t' read -r url reason cmd; do
    [[ -n "$url" ]] || continue
    if [[ -n "$cmd" && "$cmd" != "-" ]]; then
      n=$((n + 1))
      body="${body}  ${url} — ${reason} · ${cmd}"$'\n'
    else
      body="${body}  ${url} — ${reason} · 기본 브랜치를 확인한 뒤 다시 보십시오"$'\n'
    fi
  done <<< "$out"
  [[ -n "$body" ]] || return 0
  if (( n > 0 )); then
    printf '\n끊긴 선점 %d건 — 풀지 사용자에게 한 줄로 물은 뒤 아래 명령으로 풉니다:\n%s' "$n" "$body"
  else
    printf '\n끊긴 선점 확인 필요 — 판정하지 못한 선점이 있습니다:\n%s' "$body"
  fi
}

# light 줄기 구역과 정리 — 기록 파일이 있을 때만 light_stream.sh 를 부른다. 실패해도 목록의 종료 코드는 바꾸지 않는다.
_tl_light_section() {
  _tasks_shared_dir_fill || return 0
  [[ -f "$_TASKS_SD_VAL/light.local" ]] || return 0
  bash "$SCRIPT_DIR/light_stream.sh" list ${TAB_ONLY:+--close-tab-only "$TAB_ONLY"} || echo "tasks_list: 경고 — light 줄기 목록을 만들지 못했습니다" >&2
}

# ---------------------------------------------------------------------------
# 본문 출력
# ---------------------------------------------------------------------------
SLUGS="$(tasks_index_all_slugs 2>/dev/null)" || SLUGS=""

MAIN_ROWS=""
PUBLISH_ROWS=""
ANY=0

while IFS= read -r slug; do
  [[ -z "$slug" ]] && continue
  _tl_load_row "$slug" || :
  fr_ref="$TL_FR_BRANCH"
  [[ -z "$fr_ref" ]] && fr_ref="fr/${slug}"

  # 색인에 남아 있지만 fr ref 가 실제로 없는(예: fabricated cleanup-pending fixture) 행은
  # "정리 대기" 로 남겨둔 채 별도 구역에 그대로 보여준다 — 삭제하지 않는다.
  state_field="$TL_STATE"
  if [[ "$state_field" == "cleanup-pending" ]]; then
    ANY=1
    PUBLISH_ROWS="${PUBLISH_ROWS}${slug}	정리 대기 (기록)	-	-\n"
    continue
  fi

  if ! fr_tip="$(git rev-parse --verify --quiet "refs/heads/${fr_ref}" 2>/dev/null)"; then
    continue
  fi
  ANY=1

  checkout="$TL_CHECKOUT"
  wt="$TL_WORKTREE"
  if [[ "$checkout" == "yes" && -n "$wt" && -d "$wt" ]]; then
    checked_out="yes"
  else
    checked_out="no"
  fi

  evidence="$(_tl_publish_evidence "$slug" "$fr_tip")"

  if [[ "$evidence" == "needs-verify" ]]; then
    verify_cmd="bash rd-workflow/scripts/lifecycle/archive.sh --dry-run"
    # 직접 설치 PR 작업은 archive.sh 가 아니라 rd pr check --apply 로 마감을 이어 간다 (spec D10).
    if [[ "$(tasks_index_get "$slug" pr-mode 2>/dev/null)" == "direct" ]]; then
      verify_cmd="bash rd-workflow/scripts/rd pr check --task ${slug} --apply"
    fi
    PUBLISH_ROWS="${PUBLISH_ROWS}${slug}	⚠ 발행 확인 필요	확인: ${verify_cmd}	-\n"
    continue
  elif [[ "$evidence" == "cleanup-pending" ]]; then
    # 다음 행동은 리뷰 턴 파일을 기본 체크아웃으로 복사한 뒤에만 worktree 를 지우는 명령입니다(rd_worktree_remove_cmd).
    # 맨 `git worktree remove` 는 무시된 턴 파일을 확인 없이 지웁니다.
    if [[ -n "$wt" ]]; then
      PUBLISH_ROWS="${PUBLISH_ROWS}${slug}	정리 대기	$(rd_worktree_remove_cmd "$project_root" "$wt")	-\n"
    else
      PUBLISH_ROWS="${PUBLISH_ROWS}${slug}	정리 대기	$(rd_worktree_remove_cmd "$project_root" "<worktree>")	-\n"
    fi
    continue
  fi

  # in-progress — 메인 표
  stage="$(_tl_read_status "$checked_out" "$wt" "$fr_ref")"

  # 직접 설치 PR: PR 대기이면 단계 칸을 바꾸고, 아니어도 연결된 PR 이 있으면 줄을 더한다 (spec D5).
  pr_note=""
  pr_info="$(_tl_pr_info "$slug" "$fr_ref")"
  case "${pr_info%%$'\n'*}" in
    waiting) stage="PR 검토 중"; pr_note="${pr_info#*$'\n'}" ;;
    linked)  pr_note="${pr_info#*$'\n'}" ;;
  esac

  if [[ "$checked_out" == "yes" ]]; then
    wt_col="$wt"
  else
    wt_col="(worktree 없음)"
  fi

  launch_raw="$TL_LAUNCH"

  behind="-"
  if [[ -n "$(_tl_row_base)" ]]; then
    cnt="$(git rev-list --count "${fr_ref}..$(_tl_row_base)" 2>/dev/null)" || cnt=""
    if [[ -n "$cnt" && "$cnt" =~ ^[0-9]+$ && "$cnt" -ge "$THRESHOLD" ]]; then
      behind="⚠ ${cnt}커밋"
    fi
  fi

  launch_label="$(_tl_launch_label "$launch_raw")"
  action_wt=""
  [[ "$checked_out" == "yes" ]] && action_wt="$wt"
  # 빈 값을 `none` 으로 바꾸지 않는다 — 표시(label)가 이미 빈 값을 "확인 필요"(unknown)로
  # 다루므로, 행동만 `none`(수동 기동 권유)으로 갈리면 같은 행이 서로 다른 말을 한다.
  # 수동 기동 명령을 낼 첫 행에서 모델·effort 를 한 번만 정한다(claude --help 를 목록당 1회로 묶는다).
  case "$launch_raw" in
    ok|launching|unknown|"") ;;
    *)
      if [[ -n "$action_wt" && "${_TL_SELECTION_DONE:-0}" -eq 0 ]]; then
        session_launch_selection
        _TL_SELECTION_DONE=1
      fi ;;
  esac
  # 행의 실행 AI 가 codex 면 그 모델·effort(session.codex)로 명령을 만든다. 그 밖에는 위 선택값 그대로다.
  TL_ROW_MODEL="${SL_MODEL-}"; TL_ROW_EFFORT="${SL_EFFORT-}"
  if [[ "${TL_AGENT:-claude}" == codex ]]; then
    ms_resolve_session_agent codex "${project_root:-$_MS_PROJECT_ROOT}" >/dev/null 2>&1 || true
    TL_ROW_MODEL="$MS_SAG_MODEL_ARG"; TL_ROW_EFFORT="$MS_SAG_EFFORT_ARG"
  fi
  action="$(_tl_launch_action "$slug" "$launch_raw" "$action_wt")"

  # 세션 이름은 32자에서 잘린다. 잘린 slug 의 행에만 실제 이름을 보여 호출 세션이 그 이름으로
  # 세션을 부르게 한다. 이름은 slug 에서 계산한 값이다(herdr·hc 를 호출하지 않는다). 문구는 색인에
  # 기록된 기동 백엔드의 명령을 짚는다 — hc 는 `hc get·attach`, 그 밖(빈 값 포함)은 herdr.
  name_action=""
  agent_name="$(session_agent_name "$slug")"
  if [[ "$TL_LAUNCH_BACKEND" == "orca" ]]; then
    # Orca 는 이름을 쓰지 않는다 — 조회에 쓰는 handle 을 보인다(spec D8).
    case "$launch_raw" in
      ok|unknown|launching|"") [[ -z "$TL_LAUNCH_TAB" ]] || name_action="→ Orca 세션: ${TL_LAUNCH_TAB}" ;;
    esac
  elif [[ "$agent_name" != "$slug" ]]; then
    case "$launch_raw" in
      ok|unknown|launching|"")
        if [[ "$TL_LAUNCH_BACKEND" == "hc" ]]; then
          name_action="→ hc 세션 이름: ${agent_name}"
        else
          name_action="→ herdr 이름: ${agent_name}"
        fi ;;
    esac
  fi

  cleanup_action=""
  if [[ "$checked_out" != "yes" ]]; then
    cleanup_action="→ 정리: git worktree prune"
  fi

  MAIN_ROWS="${MAIN_ROWS}${slug}	${stage}	${wt_col}	${launch_label}	${behind}\n"
  if [[ -n "$pr_note" ]]; then
    MAIN_ROWS="${MAIN_ROWS}	 	 	${pr_note}	\n"
  fi
  if [[ -n "$action" ]]; then
    MAIN_ROWS="${MAIN_ROWS}	 	 	${action}	\n"
  fi
  if [[ -n "$name_action" ]]; then
    MAIN_ROWS="${MAIN_ROWS}	 	 	${name_action}	\n"
  fi
  # 실행 AI — claude 가 아닌 세션에만 보인다(spec D1).
  if [[ -n "${TL_AGENT:-}" && "$TL_AGENT" != claude ]]; then
    MAIN_ROWS="${MAIN_ROWS}	 	 	→ 실행 AI: ${TL_AGENT}	\n"
  fi
  if [[ -n "$cleanup_action" ]]; then
    MAIN_ROWS="${MAIN_ROWS}	 	 	${cleanup_action}	\n"
  fi
done <<< "$SLUGS"

if [[ "$ANY" -eq 0 ]]; then
  # 색인이 비어도 기본 체크아웃의 no-fr 작업이 PR 검토 중일 수 있다. 그 표가 있으면 진행 중 작업이 있는 것이다.
  PR_TABLE="$(_tl_pr_review_rows)"
  # light 줄기 구역을 먼저 만들어 둔다(정리도 여기서 한다). 남은 light 행이 있으면 「작업 없음」 안내를 내지 않는다.
  LIGHT_OUT="$(_tl_light_section)"
  if [[ -n "$PR_TABLE" ]]; then printf '%s\n' "${PR_TABLE#$'\n'}"
  elif [[ "$LIGHT_OUT" != *$'\nlight 줄기\n'* ]]; then printf '진행 중인 작업이 없습니다.\n'; fi
  [[ -n "$PRUNED_NOTE" ]] && printf '%s\n' "$PRUNED_NOTE"
  [[ -n "$SWEEP_NOTES" ]] && printf '%s' "$SWEEP_NOTES"
  [[ -z "$LIGHT_OUT" ]] || printf '%s\n' "$LIGHT_OUT"
  _tl_queue_summary
  _tl_issue_claims_report
  _DONE=1; exit 0
fi

if [[ -n "$MAIN_ROWS" ]]; then
  printf '작업\t단계\tworktree\t세션\t뒤처짐\n'
  printf '%b' "$MAIN_ROWS" | column -t -s $'\t' 2>/dev/null || printf '%b' "$MAIN_ROWS"
fi

if [[ -n "$PUBLISH_ROWS" ]]; then
  printf '\n정리 대기 / 발행 확인 필요 (재기동 대상이 아닙니다)\n'
  printf '작업\t상태\t다음 행동\t-\n'
  printf '%b' "$PUBLISH_ROWS" | column -t -s $'\t' 2>/dev/null || printf '%b' "$PUBLISH_ROWS"
fi

if [[ -n "$PRUNED_NOTE" ]]; then
  printf '\n%s\n' "$PRUNED_NOTE"
fi

if [[ -n "$SWEEP_NOTES" ]]; then
  printf '\n%s' "$SWEEP_NOTES"
fi

_tl_pr_review_rows
_tl_light_section
_tl_queue_summary
_tl_issue_claims_report
_DONE=1
