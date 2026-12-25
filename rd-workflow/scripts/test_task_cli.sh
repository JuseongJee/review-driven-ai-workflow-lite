#!/usr/bin/env bash
# test_task_cli.sh — rd task CLI 단위 테스트 (self_test.sh가 실행)
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RD="${SCRIPT_DIR}/rd"
source "${SCRIPT_DIR}/fixtures/review_run_fixture.sh"
FAIL=0
t() { # t <설명> <기대exit> <기대stdout|-> cmd...
  local desc="$1" want_rc="$2" want_out="$3"; shift 3
  local out rc
  out="$("$@" 2>/dev/null)"; rc=$?
  if [[ "$rc" != "$want_rc" ]]; then echo "FAIL: $desc (exit $rc != $want_rc)"; FAIL=1; return; fi
  if [[ "$want_out" != "-" && "$out" != "$want_out" ]]; then echo "FAIL: $desc (out '$out' != '$want_out')"; FAIL=1; return; fi
  echo "ok: $desc"
}
mk_task_file() { # mk_task_file <dir> <status> <short-title>
  cat > "$1/CURRENT_TASK.md" <<EOF
# Current Task

## Task
test

## Short Title
$3

## Status
$2

## Request
[REQUEST.md](REQUEST.md)

## Notes
-
EOF
  # v2 2b: task-state도 함께 갱신 (task-state가 권위 소스 — 결정 1/3)
  # canonical 10종이 아닌 값(손상 테스트용)은 task-state를 생성하지 않음
  local _ts_dir="$1/rd-workflow-workspace/.lifecycle"
  mkdir -p "$_ts_dir"
  # canonical 여부 판정: 기존 STATE_CANONICAL_STATUSES 파이프 문자열 사용 가능하지만
  # 함수 환경이 없으므로 직접 case 로 처리
  case "$2" in
    "대기 중"|"spec/plan 작성 중"|"spec/plan review 대기"|\
    "구현 대기"|"구현 중"|"검증 중"|"diff review 대기"|"아카이브 보류"|"PR 검토 중"|"완료"|"실행 중")
      # canonical 또는 legacy alias → task-state 생성
      local _ts_status="$2"
      # legacy alias '실행 중' → canonical '구현 중' 으로 정규화 (마이그레이션 계약)
      [[ "$_ts_status" == "실행 중" ]] && _ts_status="구현 중"
      cat > "$_ts_dir/task-state" <<TSEOF
schema=1
short-title=$3
status=${_ts_status}
fr-branch=null
worktree-path=null
source-fr=-
TSEOF
      ;;
    *)
      # 비canonical(손상) status → task-state 파일 삭제 (손상 시나리오 테스트용)
      rm -f "$_ts_dir/task-state"
      ;;
  esac
}
# mk_fr_items <root> — set-source-fr 픽스처가 가리키는 items 파일을 실제로 만든다.
# set-source-fr 는 change-spec AC C-13 에 따라 파일 실존을 요구한다(오등록이 마감
# 시점에야 드러나는 것을 막기 위함). 그 전에는 형식만 봤으므로, 실존하지 않는
# 경로로 성공을 단정하던 종전 픽스처를 실제 파일 생성으로 바꾼다.
mk_fr_items() {
  local root="$1" rel
  mkdir -p "$root/rd-workflow-workspace/backlog/items" || return 1
  for rel in 2026-01-01-old 2026-02-02-new 2026-03-03-third; do
    printf -- '# %s\n- status: validated\n' "$rel" \
      > "$root/rd-workflow-workspace/backlog/items/${rel}.md" || return 1
  done
}
# 모든 fixture 임시 트리를 이 루트 하위에 만들고 EXIT trap 을 한 번만 건다.
# bash 의 `trap ... EXIT` 는 누적이 아니라 덮어쓰기라, fixture 마다 trap 을 새로 걸면
# 마지막 것만 살아남고 그 앞의 트리는 어느 종료 경로에서도 회수되지 않는다.
# 트리는 여전히 하나씩 따로 만들므로 fixture 간 격리는 그대로다.
TMPROOT="$(mktemp -d)" || { echo "test_task_cli.sh: 임시 루트 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMPROOT" && -d "$TMPROOT" ]] || { echo "test_task_cli.sh: 임시 루트 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
trap 'rm -rf "$TMPROOT"' EXIT
new_tmp() { mktemp -d "$TMPROOT/fixture.XXXXXXXX"; } # mktemp-scan: custom-handler — 값 반환 헬퍼, 호출부가 || 로 검사
TMP="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMP" && -d "$TMP" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
export project_root="$TMP"
mk_fr_items "$TMP" || { echo "test_task_cli.sh: FR items 픽스처 생성 실패" >&2; exit 1; }
mk_task_file "$TMP" "구현 중" "my-task"

t "status 읽기" 0 "구현 중" bash "$RD" task status
t "title 읽기" 0 "my-task" bash "$RD" task title
t "mode non-autopilot" 0 "non-autopilot" env -u RD_AUTOPILOT bash "$RD" task mode
out="$(RD_AUTOPILOT=1 bash "$RD" task mode)"; [[ "$out" == "autopilot" ]] && echo "ok: mode autopilot" || { echo "FAIL: mode autopilot"; FAIL=1; }

# v2 2b: CURRENT_TASK.md 없음 + task-state 없음 → bootstrap(대기 중 exit 0)
rm "$TMP/CURRENT_TASK.md"
rm -f "$TMP/rd-workflow-workspace/.lifecycle/task-state"
t "파일 없음 status bootstrap 대기 중" 0 "대기 중" bash "$RD" task status
# Status 섹션 부재: CURRENT_TASK.md는 있지만 Status 섹션 없음 → 마이그레이션 fail-closed exit 3
rm -f "$TMP/rd-workflow-workspace/.lifecycle/task-state"
printf '# Current Task\n' > "$TMP/CURRENT_TASK.md"
t "Status 섹션 부재 exit 3" 3 "-" bash "$RD" task status
# Short Title 섹션 부재: task-state 없음 + CURRENT_TASK.md Status 섹션 없음 → exit 3
t "Short Title 섹션 부재 exit 3" 3 "-" bash "$RD" task title
# LC-19: 비canonical Status = task-state 없음 + CURRENT_TASK.md 비canonical → exit 3 (SEC-13 fail-closed)
mk_task_file "$TMP" "깨진 값" "x"   # mk_task_file이 비canonical이면 task-state 삭제
t "비canonical Status exit 3" 3 "-" bash "$RD" task status
# legacy alias '실행 중': task-state에는 '구현 중'으로 정규화되어 저장됨 (마이그레이션 계약)
mk_task_file "$TMP" "실행 중" "x"
t "legacy alias 실행 중 → 구현 중 (마이그레이션 정규화)" 0 "구현 중" bash "$RD" task status

# --- 전이표 (spec §5) ---
mk_task_file "$TMP" "대기 중" "-"
t "옛 값 거부: REQUEST review 대기 는 허용되지 않은 값" 4 "-" bash "$RD" task set-status "REQUEST review 대기"
# 옛 값 마이그레이션: task-state 없이 CURRENT_TASK.md 만 옛 값이면 'spec/plan 작성 중' 으로 변환해 만든다
mk_task_file "$TMP" "REQUEST review 대기" "x"   # 정식 목록 밖이라 task-state 를 지운다
t "옛 값 REQUEST review 대기 마이그레이션 → spec/plan 작성 중" 0 "spec/plan 작성 중" bash "$RD" task status
mk_task_file "$TMP" "대기 중" "-"
t "허용 전이: 대기 중→구현 중 (small-task)" 0 "-" bash "$RD" task set-status "구현 중"
mk_task_file "$TMP" "구현 중" "x"
t "차단 전이: 구현 중→완료" 4 "-" bash "$RD" task set-status "완료"
t "차단 후 Status 불변" 0 "구현 중" bash "$RD" task status
mk_task_file "$TMP" "구현 중" "x"
t "승격 전이: 구현 중→spec/plan 작성 중 허용 (모드 B→A 중간 승격)" 0 "-" bash "$RD" task set-status "spec/plan 작성 중"
t "force 우회" 0 "-" bash "$RD" task set-status "완료" --force
mk_task_file "$TMP" "구현 중" "x"
t "비허용 값 거부" 4 "-" bash "$RD" task set-status "이상한 값"
t "모든 상태→대기 중 허용 (LC-14)" 0 "-" bash "$RD" task set-status "대기 중"
# 현재 Status 파손: task-state 없음 + 비canonical CURRENT_TASK.md → state_ensure fail-closed exit 3
mk_task_file "$TMP" "깨진 값" "x"   # mk_task_file이 비canonical이면 task-state 삭제
t "비canonical 현재값 exit 3" 3 "-" bash "$RD" task set-status "구현 중"
# legacy alias: mk_task_file이 '실행 중' → task-state에 '구현 중'으로 저장 (v2 정규화)
# 전이 판정은 task-state의 '구현 중' 기준
mk_task_file "$TMP" "실행 중" "x"
t "alias 실행 중→검증 중 허용 (task-state='구현 중'으로 정규화)" 0 "-" bash "$RD" task set-status "검증 중"
mk_task_file "$TMP" "실행 중" "x"
t "alias 실행 중→완료 차단 (task-state='구현 중')" 4 "-" bash "$RD" task set-status "완료"

# 전이표 전수 (10×10, 자기 전이 제외 90건): 허용 목록 외 전부 차단인지 기계 검증
ALLOWED="대기 중→구현 중|대기 중→spec/plan 작성 중|spec/plan 작성 중→spec/plan review 대기|spec/plan 작성 중→구현 중|spec/plan review 대기→spec/plan 작성 중|spec/plan review 대기→구현 대기|spec/plan review 대기→구현 중|구현 대기→구현 중|구현 대기→spec/plan 작성 중|구현 중→spec/plan 작성 중|구현 중→검증 중|검증 중→구현 중|검증 중→diff review 대기|diff review 대기→구현 중|diff review 대기→완료|diff review 대기→아카이브 보류|아카이브 보류→완료|아카이브 보류→구현 중|아카이브 보류→검증 중|아카이브 보류→PR 검토 중|PR 검토 중→아카이브 보류|PR 검토 중→구현 중"
STATUSES=("대기 중" "spec/plan 작성 중" "spec/plan review 대기" "구현 대기" "구현 중" "검증 중" "diff review 대기" "아카이브 보류" "PR 검토 중" "완료")
for from in "${STATUSES[@]}"; do
  for to in "${STATUSES[@]}"; do
    [[ "$from" == "$to" ]] && continue
    mk_task_file "$TMP" "$from" "x"
    bash "$RD" task set-status "$to" >/dev/null 2>&1; rc=$?
    if [[ "$to" == "대기 중" ]] || printf '%s' "$ALLOWED" | grep -qF "${from}→${to}"; then want=0; else want=4; fi
    [[ "$rc" == "$want" ]] && echo "ok: 전이 ${from}→${to} rc=$rc" || { echo "FAIL: 전이 ${from}→${to} rc=$rc want=$want"; FAIL=1; }
  done
done

# PR 검토 중 전이 (change-spec D3): 명시 단언 — 전수 루프와 별개로 거부 3건을 이름으로 고정
mk_task_file "$TMP" "아카이브 보류" "x"
t "PR-a 허용: 아카이브 보류→PR 검토 중" 0 "-" bash "$RD" task set-status "PR 검토 중"
t "PR-b 허용: PR 검토 중→아카이브 보류" 0 "-" bash "$RD" task set-status "아카이브 보류"
mk_task_file "$TMP" "PR 검토 중" "x"
t "PR-c 허용: PR 검토 중→구현 중" 0 "-" bash "$RD" task set-status "구현 중"
mk_task_file "$TMP" "PR 검토 중" "x"
t "PR-d 거부: PR 검토 중→완료" 4 "-" bash "$RD" task set-status "완료"
t "PR-e 거부: PR 검토 중→검증 중" 4 "-" bash "$RD" task set-status "검증 중"
mk_task_file "$TMP" "구현 중" "x"
t "PR-f 거부: 구현 중→PR 검토 중" 4 "-" bash "$RD" task set-status "PR 검토 중"

# PR 검토 중 안내: stdout 은 Status 한 줄 그대로, 안내는 stderr
mk_task_file "$TMP" "PR 검토 중" "x"
pr_out="$(bash "$RD" task status 2>"$TMP/pr_err")"
[[ "$pr_out" == "PR 검토 중" ]] && echo "ok: PR 검토 중 status stdout 한 줄" || { echo "FAIL: PR 검토 중 stdout '$pr_out'"; FAIL=1; }
grep -qF "rd pr check" "$TMP/pr_err" && echo "ok: PR 검토 중 안내에 rd pr check" || { echo "FAIL: PR 검토 중 안내 누락"; FAIL=1; }

# 리뷰 단계→구현 중(하향)은 Risk Tier 이력 기록을 안내한다. 같은 목적지라도 구현 대기에서 오면 안내하지 않는다.
mk_task_file "$TMP" "spec/plan review 대기" "x"
dg_err="$(bash "$RD" task set-status "구현 중" 2>&1 >/dev/null)"
[[ "$dg_err" == *"override·상향 이력"* ]] && echo "ok: 하향 전이 — Risk Tier 이력 기록 안내" || { echo "FAIL: 하향 전이 안내 누락 '$dg_err'"; FAIL=1; }
mk_task_file "$TMP" "구현 대기" "x"
dg_err="$(bash "$RD" task set-status "구현 중" 2>&1 >/dev/null)"
[[ "$dg_err" != *"override·상향 이력"* ]] && echo "ok: 구현 대기→구현 중 — 하향 안내 없음" || { echo "FAIL: 구현 대기→구현 중 에 하향 안내 '$dg_err'"; FAIL=1; }

# --- 연속 전이 스모크: fixture 재초기화 없이 저장값·미러 확인 ---
mirror_status() { awk '/^## Status$/{getline; print; exit}' "$1/CURRENT_TASK.md"; }
mk_task_file "$TMP" "spec/plan review 대기" "seq-task"
t "연속 전이 1/2: spec/plan review 대기→구현 대기" 0 "-" bash "$RD" task set-status "구현 대기"
t "task-state 저장값: 구현 대기" 0 "구현 대기" bash "$RD" task status
[[ "$(mirror_status "$TMP")" == "구현 대기" ]] \
  && echo "ok: CURRENT_TASK.md 미러 = 구현 대기" \
  || { echo "FAIL: CURRENT_TASK.md 미러 불일치 (got '$(mirror_status "$TMP")')"; FAIL=1; }
t "연속 전이 2/2: 구현 대기→구현 중 (재초기화 없이)" 0 "-" bash "$RD" task set-status "구현 중"
t "task-state 저장값: 구현 중" 0 "구현 중" bash "$RD" task status
[[ "$(mirror_status "$TMP")" == "구현 중" ]] \
  && echo "ok: CURRENT_TASK.md 미러 = 구현 중" \
  || { echo "FAIL: CURRENT_TASK.md 미러 불일치 (got '$(mirror_status "$TMP")')"; FAIL=1; }

# --- golden fixture round-trip (REQUEST AC 2 baseline) ---
for st in "${STATUSES[@]}"; do
  mk_task_file "$TMP" "$st" "gold-task"
  cp "$TMP/CURRENT_TASK.md" "$TMP/golden.md"
  got="$(bash "$RD" task status)"
  [[ "$got" == "$st" ]] || { echo "FAIL: golden read $st"; FAIL=1; }
  bash "$RD" task set-status "$st" --force >/dev/null 2>&1
  if ! diff -q "$TMP/golden.md" "$TMP/CURRENT_TASK.md" >/dev/null; then
    echo "FAIL: golden round-trip byte 불일치 ($st)"; FAIL=1
  else
    echo "ok: golden round-trip $st"
  fi
done

# --- guard (spec §4, GRD-01/02, SEC-13) ---
g() { # g <설명> <기대exit> <기대decision> cmd...
  local desc="$1" want_rc="$2" want_d="$3"; shift 3
  local out rc d
  out="$("$@" 2>/dev/null)"; rc=$?
  d="$(printf '%s\n' "$out" | awk -F= '$1=="decision"{print $2}')"
  [[ "$rc" == "$want_rc" && "$d" == "$want_d" ]] && echo "ok: $desc" || { echo "FAIL: $desc (rc=$rc d=$d)"; FAIL=1; }
}
# intake: 빈 title → write
mk_task_file "$TMP" "대기 중" "-"
g "intake -: write" 0 "write" bash "$RD" task guard --candidate new-task --mode intake
t "write 후 title" 0 "new-task" bash "$RD" task title
# intake: 동일 → proceed-readonly
g "intake 동일: readonly" 0 "proceed-readonly" bash "$RD" task guard --candidate new-task --mode intake
# intake: 상이 + Status=대기 중 → rebind
mk_task_file "$TMP" "대기 중" "stale-task"
g "intake stale: rebind" 0 "rebind" bash "$RD" task guard --candidate fresh --mode intake
t "rebind 후 title" 0 "fresh" bash "$RD" task title
# intake: 상이 + Status=구현 중 → block-active
mk_task_file "$TMP" "구현 중" "busy-task"
g "intake active: block" 2 "block-active" bash "$RD" task guard --candidate other --mode intake
t "block 후 title 불변" 0 "busy-task" bash "$RD" task title
# intake: task-state 없음 + Status 파싱 불가 → state_ensure fail-closed exit 3 (v2: 마이그레이션 차단)
# task-state가 있는 상태에서 손상 status는 TC-T4-f에서 block-parse exit 2로 검증
rm -f "$TMP/rd-workflow-workspace/.lifecycle/task-state"
printf '# Current Task\n\n## Short Title\nbusy-task\n' > "$TMP/CURRENT_TASK.md"
g "intake 파싱불가(legacy): state_ensure exit 3" 3 "" bash "$RD" task guard --candidate other --mode intake
# intake: task-state 없음 + 비canonical Status → state_ensure fail-closed exit 3
mk_task_file "$TMP" "깨진 값" "busy-task"   # mk_task_file이 비canonical → task-state 삭제
g "intake 비canonical(legacy): state_ensure exit 3" 3 "" bash "$RD" task guard --candidate other --mode intake
# intake: legacy alias 실행 중 → 활성으로 간주 block-active
mk_task_file "$TMP" "실행 중" "busy-task"
g "intake alias 실행 중: block-active" 2 "block-active" bash "$RD" task guard --candidate other --mode intake
# promote: intake와 동일 로직
mk_task_file "$TMP" "대기 중" "stale"
g "promote stale: rebind" 0 "rebind" bash "$RD" task guard --candidate fr-x --mode promote
# fr-add 모드는 없다 — 알 수 없는 mode 는 usage + exit 1, 상태 불변
mk_task_file "$TMP" "대기 중" "-"
_fa_ts_before="$(cat "$TMP/rd-workflow-workspace/.lifecycle/task-state")"; _fa_ct_before="$(cat "$TMP/CURRENT_TASK.md")"
bash "$RD" task guard --candidate new-fr --mode fr-add >/dev/null 2>&1; _fa_rc=$?
[[ "$_fa_rc" == "1" && "$(cat "$TMP/rd-workflow-workspace/.lifecycle/task-state")" == "$_fa_ts_before" && "$(cat "$TMP/CURRENT_TASK.md")" == "$_fa_ct_before" ]] \
  && echo "ok: guard fr-add 모드 제거 — exit 1, 상태 불변" \
  || { echo "FAIL: guard fr-add 모드 제거 — rc=${_fa_rc} 또는 상태 변경"; FAIL=1; }

# --- guard --dry-run (FR task-guard-name-hides-write) — 같은 decision, 쓰기 없음 ---
# write·rebind 는 기존 호출이 부른 순간 기록하는 경로다. --dry-run 이 그 경로에서
# 파일을 건드리면 "상태만 보려던" 호출이 다시 Short Title 을 바꾼다.
ts_file="$TMP/rd-workflow-workspace/.lifecycle/task-state"
for _dr in "write|대기 중|-|dry-new|intake" "rebind|대기 중|stale-dry|fresh-dry|intake" \
           "proceed-readonly|구현 중|busy-dry|busy-dry|intake"; do
  IFS='|' read -r _want _st _title _cand _mode <<< "$_dr"
  mk_task_file "$TMP" "$_st" "$_title"
  _ts_before="$(cat "$ts_file")"; _ct_before="$(cat "$TMP/CURRENT_TASK.md")"
  _out="$(bash "$RD" task guard --candidate "$_cand" --mode "$_mode" --dry-run 2>/dev/null)"; _rc=$?
  _d="$(printf '%s\n' "$_out" | awk -F= '$1=="decision"{print $2}')"
  [[ "$_rc" == "0" && "$_d" == "$_want" && "$_out" == *"dry-run=yes"* ]] \
    && echo "ok: guard --dry-run ${_want}: 같은 decision + dry-run=yes" \
    || { echo "FAIL: guard --dry-run ${_want}: rc=$_rc out='$_out'"; FAIL=1; }
  [[ "$(cat "$ts_file")" == "$_ts_before" && "$(cat "$TMP/CURRENT_TASK.md")" == "$_ct_before" ]] \
    && echo "ok: guard --dry-run ${_want}: task-state·미러 byte 불변" \
    || { echo "FAIL: guard --dry-run ${_want}: 파일을 썼다"; FAIL=1; }
done

# --- set-status 커밋할 파일 안내 (FR set-status-task-state-commit-guidance-missing) ---
# 미러만 커밋해 권위(task-state)와 갈라진 사고의 재발 방지 — 바뀐 파일을 정확히 알린다.
mk_task_file "$TMP" "구현 중" "cf-task"
rm -f "$TMP/rd-workflow-workspace/.lifecycle/stage_metrics.tsv"
cf_out="$(bash "$RD" task set-status "검증 중" 2>/dev/null)"
[[ "$cf_out" == "커밋할 파일: CURRENT_TASK.md, rd-workflow-workspace/.lifecycle/task-state, rd-workflow-workspace/.lifecycle/stage_metrics.tsv" ]] \
  && echo "ok: set-status 전이 — 바뀐 세 파일을 알린다" \
  || { echo "FAIL: set-status 전이 안내 '$cf_out'"; FAIL=1; }
cf_out="$(bash "$RD" task set-status "검증 중" 2>/dev/null)"
[[ "$cf_out" == "커밋할 파일: 없음 (내용 변경 없음)" ]] \
  && echo "ok: set-status 같은 값 — 바뀐 파일 없음을 알린다" \
  || { echo "FAIL: set-status 같은 값 안내 '$cf_out'"; FAIL=1; }

# --- task-state 부재(마이그레이션 전) 경계 — final diff review F1·F2 ---
# 진입부 state_ensure 가 하위 명령보다 먼저 task-state 를 만든다. dry-run 은 그 전에 멈춰야
# 하고(F1), set-status 는 그 생성도 커밋할 파일로 알려야 한다(F2).
mk_task_file "$TMP" "대기 중" "-"
rm -f "$ts_file"
_ct_before="$(cat "$TMP/CURRENT_TASK.md")"
bash "$RD" task guard --candidate mig-dry --mode intake --dry-run >/dev/null 2>&1; _rc=$?
[[ "$_rc" == "3" && ! -e "$ts_file" && "$(cat "$TMP/CURRENT_TASK.md")" == "$_ct_before" ]] \
  && echo "ok: guard --dry-run 마이그레이션 전 — exit 3, task-state 미생성, 미러 불변" \
  || { echo "FAIL: guard --dry-run 마이그레이션 전 rc=$_rc task-state=$([[ -e "$ts_file" ]] && echo 생성됨 || echo 없음)"; FAIL=1; }
cf_out="$(bash "$RD" task set-status "대기 중" 2>/dev/null)"
[[ "$cf_out" == "커밋할 파일: rd-workflow-workspace/.lifecycle/task-state" ]] \
  && echo "ok: set-status 마이그레이션 동반 — 생성된 task-state 를 알린다" \
  || { echo "FAIL: set-status 마이그레이션 동반 안내 '$cf_out'"; FAIL=1; }

# --- guard 순위 4 (신설, change spec §2.1·§2.2) — 통합 slug 재진입 ---
# cand 가 현재 task-state 의 source-fr 집합 구성원과 slug 기준으로 일치하면 mode 무관
# proceed-readonly. fr-branch 는 null(비활성)이어도 순위 4 가 순위 5 보다 먼저 판정된다.
mk_task_file "$TMP" "구현 중" "integrated-task"
bash "$RD" task set-source-fr "rd-workflow-workspace/backlog/items/2026-01-01-old.md" >/dev/null 2>&1
g "순위4: 통합 slug + 자기 source FR 재진입(intake) → proceed-readonly" 0 "proceed-readonly" \
  bash "$RD" task guard --candidate old --mode intake
t "순위4 판정 후 title 불변" 0 "integrated-task" bash "$RD" task title
g "순위4: promote 모드에서도 동일 판정" 0 "proceed-readonly" \
  bash "$RD" task guard --candidate old --mode promote

# --- capture (SEC-03/04/05/06) ---
mk_task_file "$TMP" "구현 중" "cap-task"
mkdir -p "$TMP/rd-workflow-workspace"
out="$(printf '## 원본 입력\n원문 그대로 <특수문자> $VAR `backtick`\n' | bash "$RD" task capture --stage request)"
rc=$?
[[ "$rc" == 0 && -f "$out" ]] && echo "ok: capture 생성" || { echo "FAIL: capture 생성 (rc=$rc out=$out)"; FAIL=1; }
# 파일 권한 0600, 디렉토리 0700
perm="$(stat -f %Lp "$out" 2>/dev/null || stat -c %a "$out")"
dperm="$(stat -f %Lp "$TMP/rd-workflow-workspace/raw-captures" 2>/dev/null || stat -c %a "$TMP/rd-workflow-workspace/raw-captures")"
[[ "$perm" == "600" && "$dperm" == "700" ]] && echo "ok: capture 권한" || { echo "FAIL: capture 권한 ($perm/$dperm)"; FAIL=1; }
# frontmatter + 본문 무가공 (SEC-04)
grep -q '^stage: request$' "$out" && grep -q '^short-title: cap-task$' "$out" \
  && grep -qF '원문 그대로 <특수문자> $VAR `backtick`' "$out" \
  && echo "ok: capture 내용" || { echo "FAIL: capture 내용"; FAIL=1; }
# collision suffix (SEC-05)
out2="$(printf 'x\n' | bash "$RD" task capture --stage request)"
[[ "$out2" == "${out%.md}-2.md" ]] && echo "ok: collision suffix" || { echo "FAIL: collision suffix ($out2)"; FAIL=1; }
# title 명시 인자
out3="$(printf 'y\n' | bash "$RD" task capture --stage fr --title other-title)"
grep -q '^short-title: other-title$' "$out3" && echo "ok: capture --title" || { echo "FAIL: capture --title"; FAIL=1; }
# fr stage + --title 미지정 → 진행 중 short-title 폴백 금지, untitled 로 저장 (fail-open 유지)
out4="$(printf 'w\n' | bash "$RD" task capture --stage fr 2>/dev/null)"; rc=$?
[[ "$rc" == 0 && "$out4" == *"-fr-untitled.md" ]] \
  && grep -q '^short-title: untitled$' "$out4" \
  && ! ls "$TMP/rd-workflow-workspace/raw-captures/"*-fr-cap-task.md >/dev/null 2>&1 \
  && echo "ok: capture fr --title 미지정 → untitled" \
  || { echo "FAIL: capture fr --title 미지정 (rc=$rc out=$out4)"; FAIL=1; }
# 위 분기는 stderr 경고를 남긴다 (조용히 통과하지 않음)
err4="$(printf 'w2\n' | bash "$RD" task capture --stage fr 2>&1 >/dev/null)"
[[ "$err4" == *untitled* ]] && echo "ok: capture fr 경고 출력" || { echo "FAIL: capture fr 경고 출력 ($err4)"; FAIL=1; }
# fr 이외 stage 는 기존 폴백 유지 (회귀 방지)
out5="$(printf 'v\n' | bash "$RD" task capture --stage request)"
grep -q '^short-title: cap-task$' "$out5" && echo "ok: 비-fr stage 폴백 유지" || { echo "FAIL: 비-fr stage 폴백 유지 ($out5)"; FAIL=1; }
# symlink 조상 → fail-open (경고 + exit 0 + 파일 미생성) (SEC-01 + SEC-06)
mv "$TMP/rd-workflow-workspace/raw-captures" "$TMP/real-captures"
ln -s "$TMP/real-captures" "$TMP/rd-workflow-workspace/raw-captures"
cnt_before="$(ls "$TMP/real-captures" | wc -l)"
printf 'z\n' | bash "$RD" task capture --stage request >/dev/null 2>&1; rc=$?
cnt_after="$(ls "$TMP/real-captures" | wc -l)"
[[ "$rc" == 0 && "$cnt_before" == "$cnt_after" ]] && echo "ok: capture symlink fail-open" || { echo "FAIL: capture symlink (rc=$rc)"; FAIL=1; }
rm "$TMP/rd-workflow-workspace/raw-captures"; mv "$TMP/real-captures" "$TMP/rd-workflow-workspace/raw-captures"

# --- backup-request (SEC-01/02/05) ---
mk_task_file "$TMP" "완료" "bk-task"
printf '# Change Request\ncontent-1\n' > "$TMP/REQUEST.md"
# 백업 파일명은 분 단위(YYYY-MM-DD-HHMM)이고 `rd` 는 호출할 때마다 date 를 새로 읽는다.
# 두 호출이 분 경계를 사이에 두면 이름이 애초에 겹치지 않아 충돌 처리(-2 접미사)가
# 성립하지 않고 테스트만 거짓 실패한다. 아래 두 호출의 자식 프로세스에만 date 대역을
# 놓아 파일명용 시각을 고정한다 — 프로덕션 파일명 규칙과 충돌 처리 로직은 바꾸지 않는다.
_bk_real_date="$(command -v date)" || { echo "test_task_cli.sh: date 경로 확인 실패" >&2; exit 1; }
BK_SHIM="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
cat > "$BK_SHIM/date" <<SHIM
#!/usr/bin/env bash
# 백업 파일명용 포맷만 고정 시각으로 답하고, 나머지 포맷은 실제 date 에 위임한다.
if [[ "\${1:-}" == '+%Y-%m-%d-%H%M' ]]; then printf '2026-01-02-0304\n'; exit 0; fi
exec "${_bk_real_date}" "\$@"
SHIM
chmod +x "$BK_SHIM/date"
out="$(PATH="$BK_SHIM:$PATH" bash "$RD" task backup-request)"
[[ -f "$out" ]] && grep -q 'content-1' "$out" && echo "ok: backup 생성" || { echo "FAIL: backup 생성"; FAIL=1; }
case "$out" in */rd-workflow-workspace/backlog/request-archive/*-bk-task.md) echo "ok: backup 파일명" ;; *) echo "FAIL: backup 파일명 ($out)"; FAIL=1 ;; esac
out2="$(PATH="$BK_SHIM:$PATH" bash "$RD" task backup-request)"
[[ "$out2" == "${out%.md}-2.md" ]] && echo "ok: backup collision" || { echo "FAIL: backup collision (out=$out out2=$out2)"; FAIL=1; }
out3="$(bash "$RD" task backup-request --orphan)"
case "$out3" in *-orphan.md) echo "ok: backup orphan" ;; *) echo "FAIL: backup orphan ($out3)"; FAIL=1 ;; esac
# REQUEST.md 자체가 symlink → exit 2 + 백업 미생성 (SEC-01/02)
mv "$TMP/REQUEST.md" "$TMP/real-request.md"; ln -s "$TMP/real-request.md" "$TMP/REQUEST.md"
cnt_b="$(ls "$TMP/rd-workflow-workspace/backlog/request-archive" | wc -l)"
bash "$RD" task backup-request >/dev/null 2>&1; rc=$?
cnt_a="$(ls "$TMP/rd-workflow-workspace/backlog/request-archive" | wc -l)"
[[ "$rc" == 2 && "$cnt_b" == "$cnt_a" ]] && echo "ok: backup source symlink 차단" || { echo "FAIL: backup source symlink (rc=$rc)"; FAIL=1; }
rm "$TMP/REQUEST.md"; mv "$TMP/real-request.md" "$TMP/REQUEST.md"
# --- 빈 템플릿 백업 건너뛰기 (2026-09-05 FR) ---
# 판정은 "보존할 내용이 하나도 없음" 을 확인하는 방향이어야 한다. 핵심 몇 필드만 보면
# 그 밖에 적힌 내용과 placeholder 뒤에 덧붙인 내용을 놓쳐 원문이 백업 없이 사라진다
# (final diff review F1). 아래 두 재현이 그 회귀를 고정한다.
bk_cnt() { ls "$TMP/rd-workflow-workspace/backlog/request-archive" | wc -l; }

# 실제 배포 초기 템플릿은 건너뛴다 — 손으로 만든 픽스처가 아니라 정본 파일을 쓴다
# (정본이 없는 소비 프로젝트 배포본에서는 이 단언만 건너뛴다).
TPL_SRC="$(cd "$(dirname "$RD")/../.." && pwd)/_ROOT_FILES/REQUEST.md"
if [[ -f "$TPL_SRC" ]]; then
  cp "$TPL_SRC" "$TMP/REQUEST.md"
  cnt_b="$(bk_cnt)"; out_e="$(bash "$RD" task backup-request)"; rc=$?; cnt_a="$(bk_cnt)"
  [[ "$rc" == 0 && "$cnt_b" == "$cnt_a" && "$out_e" == *건너뜀* ]] \
    && echo "ok: 배포 초기 템플릿 정본은 건너뜀 (exit 0, 미생성, 알림)" \
    || { echo "FAIL: 배포 초기 템플릿 정본 (rc=$rc, before=$cnt_b after=$cnt_a, out=$out_e)"; FAIL=1; }

  # 정본 템플릿의 `## User Goal` 값만 바꿔, 뼈대 제외 규칙이 실제 내용까지 지우지
  # 않는지 본다 (F1 004 재현). 일반 패턴(`^#` 전체 제외, 주석 줄 통째 제외)으로
  # 고치면 아래 셋이 모두 "내용 없음" 으로 판정돼 원문이 백업 없이 사라졌다.
  # 백업본이 원문과 byte-identical 한지까지 본다 — 부분 문자열 검사로는
  # 잘린 백업을 통과시킬 수 있다.
  goal_case() { # <라벨> <User Goal 에 넣을 본문>
    GOAL_BODY="$2" awk '
      $0 == "## User Goal" { print; pend=1; next }
      pend && $0 == "-" { printf "%s\n", ENVIRON["GOAL_BODY"]; pend=0; next }
      { print }
    ' "$TPL_SRC" > "$TMP/REQUEST.md"
    local out; out="$(bash "$RD" task backup-request)"
    [[ -f "$out" ]] && cmp -s "$out" "$TMP/REQUEST.md" \
      && echo "ok: $1" \
      || { echo "FAIL: $1 ($out)"; FAIL=1; }
  }
  goal_case "하위 제목으로 쓴 요구사항도 백업된다" \
    "### 기존 데이터를 보존하는 마이그레이션 구현"
  goal_case "주석 닫힘 뒤 본문도 백업된다" \
    "<!-- 초안 --> 기존 데이터를 보존하는 마이그레이션 구현"
  goal_case "여러 줄 주석 닫힘 뒤 본문도 백업된다" \
    "<!-- 초안
--> 기존 데이터를 보존하는 마이그레이션 구현"
  # 주석 **사이**의 본문 — 마지막 닫힘까지 지우면 사라진다
  goal_case "주석 사이 본문도 백업된다" \
    "<!-- 초안 --> 기존 데이터를 보존하는 마이그레이션 구현 <!-- 확정 -->"
  goal_case "여러 줄 주석 사이 본문도 백업된다" \
    "<!-- 초안
--> 기존 데이터를 보존하는 마이그레이션 구현 <!-- 확정 -->"
  # 정본 Risk Tier 키가 아닌 목록 항목은 값이 '-' 여도 내용이다
  goal_case "모르는 목록 항목은 미작성으로 보지 않는다" \
    "- 허용되는 접두 문자: -"
  # 닫히지 않은 주석은 뒤따르는 섹션의 실제 내용을 삼킨다 — 판정 불가로 보존해야 한다
  GOAL_BODY="<!-- 미완" awk '
    $0 == "## User Goal" { print; pg=1; next }
    pg && $0 == "-" { printf "%s\n", ENVIRON["GOAL_BODY"]; pg=0; next }
    $0 == "## Constraints" { print; pc=1; next }
    pc && $0 == "-" { print "- 기존 데이터는 삭제하지 않는다"; pc=0; next }
    { print }
  ' "$TPL_SRC" > "$TMP/REQUEST.md"
  out_n="$(bash "$RD" task backup-request)"
  [[ -f "$out_n" ]] && cmp -s "$out_n" "$TMP/REQUEST.md" \
    && echo "ok: 미닫힘 주석이 삼킨 뒤 섹션 내용도 백업된다" \
    || { echo "FAIL: 미닫힘 주석 뒤 내용이 백업되지 않았다 ($out_n)"; FAIL=1; }
else
  echo "skip: _ROOT_FILES/REQUEST.md 없음 — 배포 정본 기반 단언 생략"
fi

# F1 재현 ①: 핵심 3필드는 '-' 인데 Constraints 에만 내용이 있는 초안 → 원문 보존 필요
printf '# Change Request\n\n## User Goal\n-\n\n## Change Description\n-\n\n## Constraints\n- 기존 데이터는 삭제하지 않는다\n\n## Acceptance Criteria\n-\n' > "$TMP/REQUEST.md"
out_n="$(bash "$RD" task backup-request)"
[[ -f "$out_n" ]] && grep -q '기존 데이터는 삭제하지 않는다' "$out_n" \
  && echo "ok: 핵심 필드 밖(Constraints)의 내용도 백업된다" \
  || { echo "FAIL: Constraints 만 작성된 초안이 백업되지 않았다 ($out_n)"; FAIL=1; }

# F1 재현 ②: placeholder '-' 를 남긴 채 그 뒤에 내용을 덧붙인 경우 → 원문 보존 필요
printf '# Change Request\n\n## User Goal\n-\n기존 데이터를 보존하는 마이그레이션 구현\n\n## Change Description\n-\n\n## Acceptance Criteria\n-\n' > "$TMP/REQUEST.md"
out_n="$(bash "$RD" task backup-request)"
[[ -f "$out_n" ]] && grep -q '마이그레이션 구현' "$out_n" \
  && echo "ok: placeholder 뒤에 덧붙인 내용도 백업된다" \
  || { echo "FAIL: placeholder 뒤 내용이 백업되지 않았다 ($out_n)"; FAIL=1; }

# 핵심 필드에 정상 작성된 경우도 종전대로 아카이브된다
printf '# Change Request\n\n## User Goal\n실제 목표\n\n## Change Description\n-\n\n## Acceptance Criteria\n-\n' > "$TMP/REQUEST.md"
out_n="$(bash "$RD" task backup-request)"
[[ -f "$out_n" ]] && grep -q '실제 목표' "$out_n" && echo "ok: 내용 있으면 정상 아카이브" \
  || { echo "FAIL: 내용 있는 REQUEST 아카이브 ($out_n)"; FAIL=1; }
printf '# Change Request\ncontent-1\n' > "$TMP/REQUEST.md"

# --- archive-captures (SEC-07/17) ---
CAPD="$TMP/rd-workflow-workspace/raw-captures"
rm -rf "$CAPD"; mkdir -p "$CAPD"
mkcap() { printf -- '---\ndate: 2026-07-05 00:00\nstage: %s\nshort-title: %s\nsource: routed\n---\n\nbody\n' "$1" "$2" > "$CAPD/2026-07-05-$1-$2.md"; }
mkcap request bk-task; mkcap spec bk-task; mkcap plan bk-task; mkcap fr bk-task
mkcap request other-task
# 파일명은 매칭되지만 frontmatter 불일치 → 이동 금지 (SEC-07)
printf -- '---\ndate: x\nstage: request\nshort-title: DIFFERENT\nsource: r\n---\n' > "$CAPD/2026-07-05-request-bk-task-fake.md"
bash "$RD" task archive-captures --stages request,spec,plan >/dev/null
[[ -f "$CAPD/archive/2026-07-05-request-bk-task.md" && -f "$CAPD/archive/2026-07-05-spec-bk-task.md" && -f "$CAPD/archive/2026-07-05-plan-bk-task.md" ]] \
  && echo "ok: archive-captures 이동" || { echo "FAIL: archive-captures 이동"; FAIL=1; }
[[ -f "$CAPD/2026-07-05-fr-bk-task.md" ]] && echo "ok: fr stage 미이동 (SEC-17)" || { echo "FAIL: fr stage가 이동됨"; FAIL=1; }
[[ -f "$CAPD/2026-07-05-request-other-task.md" ]] && echo "ok: 타 title 미이동" || { echo "FAIL: 타 title 이동됨"; FAIL=1; }
[[ -f "$CAPD/2026-07-05-request-bk-task-fake.md" ]] && echo "ok: frontmatter 불일치 미이동" || { echo "FAIL: frontmatter 불일치 이동됨"; FAIL=1; }
bash "$RD" task archive-captures --stages fr >/dev/null
[[ -f "$CAPD/archive/2026-07-05-fr-bk-task.md" ]] && echo "ok: fr stage 명시 이동" || { echo "FAIL: fr stage 명시 이동"; FAIL=1; }
dperm="$(stat -f %Lp "$CAPD/archive" 2>/dev/null || stat -c %a "$CAPD/archive")"
[[ "$dperm" == "700" ]] && echo "ok: archive 권한" || { echo "FAIL: archive 권한 ($dperm)"; FAIL=1; }

# ===========================================================================
# --- task-state 기반 golden 계약 (Task 3: v2 2b 전환 검증) ---
# ===========================================================================

# task-state 헬퍼: 파일 직접 생성 (rd CLI를 거치지 않고 선제 주입)
mk_task_state() { # mk_task_state <dir> <status> <short-title>
  local dir="$1" st="$2" sh="$3"
  mkdir -p "${dir}/rd-workflow-workspace/.lifecycle"
  cat > "${dir}/rd-workflow-workspace/.lifecycle/task-state" <<EOF
schema=1
short-title=${sh}
status=${st}
fr-branch=null
worktree-path=null
source-fr=-
EOF
}

# --- TC-T1: rd task status — task-state 우선 ---
echo "--- TC-T1: task status task-state 우선 ---"
TMP2="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMP2" && -d "$TMP2" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
# task-state(status=검증 중) + CURRENT_TASK.md(status=구현 중): task-state 우선 보장
mk_task_file "$TMP2" "구현 중" "foo"
mk_task_state "$TMP2" "검증 중" "foo"
t "T1-a status task-state 우선" 0 "검증 중" env project_root="$TMP2" bash "$RD" task status
# task-state status=zzz(비canonical) → exit 3
mk_task_state "$TMP2" "zzz" "foo"
t "T1-b status 비canonical task-state → exit 3" 3 "-" env project_root="$TMP2" bash "$RD" task status
# 옛 값 'REQUEST review 대기' 가 task-state 에 남은 작업: 멈추지 않고 'spec/plan 작성 중' 으로 읽고, 고치는 명령을 안내한다
mk_task_file "$TMP2" "spec/plan 작성 중" "foo"
mk_task_state "$TMP2" "REQUEST review 대기" "foo"
t "T1-c 옛 값 task-state → spec/plan 작성 중 으로 읽음" 0 "spec/plan 작성 중" env project_root="$TMP2" bash "$RD" task status
old_err="$(env project_root="$TMP2" bash "$RD" task status 2>&1 >/dev/null)"
[[ "$old_err" == *'rd task set-status "spec/plan 작성 중"'* ]] && echo "ok: T1-c 옛 값 안내에 고치는 명령이 있음" \
  || { echo "FAIL: T1-c 옛 값 안내에 고치는 명령이 없음: $old_err"; FAIL=1; }
t "T1-d 옛 값에서 같은 값으로 set-status 성공" 0 "-" env project_root="$TMP2" bash "$RD" task set-status "spec/plan 작성 중"
grep -qx "status=spec/plan 작성 중" "$TMP2/rd-workflow-workspace/.lifecycle/task-state" \
  && echo "ok: T1-d 권위 파일이 새 값으로 바뀜" || { echo "FAIL: T1-d 권위 파일이 옛 값 그대로"; FAIL=1; }

# --- TC-T2: rd task title — task-state 우선 ---
echo "--- TC-T2: task title task-state 우선 ---"
# task-state(short-title=foo), CURRENT_TASK.md(short-title=old): task-state 우선
# mk_task_file 호출 후 mk_task_state로 덮어써야 task-state가 우선값을 유지
mk_task_file "$TMP2" "구현 중" "old"
mk_task_state "$TMP2" "구현 중" "foo"
t "T2-a title task-state 우선" 0 "foo" env project_root="$TMP2" bash "$RD" task title
# sentinel '-' 도 그대로 출력 exit 0
mk_task_state "$TMP2" "대기 중" "-"
t "T2-b title sentinel '-' 출력 exit 0" 0 "-" env project_root="$TMP2" bash "$RD" task title

# --- TC-T3: rd task set-status — task-state 갱신 + CURRENT_TASK.md 뷰 미러 ---
echo "--- TC-T3: set-status 양쪽 갱신 ---"
mk_task_file "$TMP2" "구현 중" "ts-task"
mk_task_state "$TMP2" "구현 중" "ts-task"
env project_root="$TMP2" bash "$RD" task set-status "검증 중" >/dev/null 2>&1
# task-state 갱신 확인
ts_status="$(awk -F'=' '$1=="status"{sub(/^[^=]+=/,"");print;exit}' "${TMP2}/rd-workflow-workspace/.lifecycle/task-state")"
[[ "$ts_status" == "검증 중" ]] && echo "ok: T3-a set-status task-state 갱신됨" || { echo "FAIL: T3-a set-status task-state 미갱신 (got='${ts_status}')"; FAIL=1; }
# CURRENT_TASK.md 뷰 미러 확인
ct_status="$(awk '/^## Status/{s=1;next} s&&/^## /{exit} s&&NF{print;exit}' "${TMP2}/CURRENT_TASK.md")"
[[ "$ct_status" == "검증 중" ]] && echo "ok: T3-b set-status 뷰 미러됨" || { echo "FAIL: T3-b set-status 뷰 미러 안됨 (got='${ct_status}')"; FAIL=1; }
# 전이 위반 exit 4
mk_task_state "$TMP2" "구현 중" "ts-task"
mk_task_file "$TMP2" "구현 중" "ts-task"
t "T3-c 전이 위반 exit 4" 4 "-" env project_root="$TMP2" bash "$RD" task set-status "완료"
# --force 우회 (stderr 경고 있어야 함)
mk_task_state "$TMP2" "구현 중" "ts-task"
mk_task_file "$TMP2" "구현 중" "ts-task"
out_force_err="$(env project_root="$TMP2" bash "$RD" task set-status "완료" --force 2>&1 >/dev/null)"
rc_force=$?
[[ "$rc_force" == "0" ]] && echo "ok: T3-d --force 우회 exit 0" || { echo "FAIL: T3-d --force 우회 exit $rc_force"; FAIL=1; }
[[ -n "$out_force_err" ]] && echo "ok: T3-e --force stderr 경고 있음" || { echo "FAIL: T3-e --force stderr 경고 없음"; FAIL=1; }
# 아카이브 보류→검증 중 (외부 검증 대기).
mk_task_file "$TMP2" "아카이브 보류" "ts-task"
t "T3-f 허용 전이: 아카이브 보류→검증 중" 0 "-" env project_root="$TMP2" bash "$RD" task set-status "검증 중"
ts_status_f="$(awk -F'=' '$1=="status"{sub(/^[^=]+=/,"");print;exit}' "${TMP2}/rd-workflow-workspace/.lifecycle/task-state")"
[[ "$ts_status_f" == "검증 중" ]] && echo "ok: T3-g 아카이브 보류→검증 중 task-state 갱신됨" || { echo "FAIL: T3-g task-state 미갱신 (got='${ts_status_f}')"; FAIL=1; }

# --- TC-T4: rd task guard — task-state 기반 판정 + 뷰 미러 ---
echo "--- TC-T4: guard task-state 기반 ---"
# 신규(short-title=-) → write + task-state 갱신 + 뷰 미러
mk_task_state "$TMP2" "대기 중" "-"
mk_task_file "$TMP2" "대기 중" "-"
out_guard="$(env project_root="$TMP2" bash "$RD" task guard --candidate new-cand --mode intake 2>/dev/null)"
d_write="$(printf '%s\n' "$out_guard" | awk -F= '$1=="decision"{print $2}')"
[[ "$d_write" == "write" ]] && echo "ok: T4-a guard 신규 → write" || { echo "FAIL: T4-a guard 신규 → '$d_write'"; FAIL=1; }
# task-state short-title 갱신 확인
ts_title="$(awk -F'=' '$1=="short-title"{sub(/^[^=]+=/,"");print;exit}' "${TMP2}/rd-workflow-workspace/.lifecycle/task-state")"
[[ "$ts_title" == "new-cand" ]] && echo "ok: T4-b guard write task-state 갱신됨" || { echo "FAIL: T4-b guard write task-state 미갱신 (got='${ts_title}')"; FAIL=1; }
# CURRENT_TASK.md 뷰 미러
ct_title="$(awk '/^## Short Title/{s=1;next} s&&/^## /{exit} s&&NF{print;exit}' "${TMP2}/CURRENT_TASK.md")"
[[ "$ct_title" == "new-cand" ]] && echo "ok: T4-c guard write 뷰 미러됨" || { echo "FAIL: T4-c guard write 뷰 미러 안됨 (got='${ct_title}')"; FAIL=1; }
# stale(status=대기 중) → rebind
mk_task_state "$TMP2" "대기 중" "old-title"
mk_task_file "$TMP2" "대기 중" "old-title"
out_guard2="$(env project_root="$TMP2" bash "$RD" task guard --candidate fresh --mode intake 2>/dev/null)"
d_rebind="$(printf '%s\n' "$out_guard2" | awk -F= '$1=="decision"{print $2}')"
[[ "$d_rebind" == "rebind" ]] && echo "ok: T4-d guard stale → rebind" || { echo "FAIL: T4-d guard stale → '$d_rebind'"; FAIL=1; }
# 충돌(status=구현 중) → block-active exit 2
mk_task_state "$TMP2" "구현 중" "busy"
mk_task_file "$TMP2" "구현 중" "busy"
out_guard3="$(env project_root="$TMP2" bash "$RD" task guard --candidate other --mode intake 2>/dev/null)"; rc_block=$?
d_block="$(printf '%s\n' "$out_guard3" | awk -F= '$1=="decision"{print $2}')"
[[ "$rc_block" == "2" && "$d_block" == "block-active" ]] && echo "ok: T4-e guard 충돌 → block-active exit 2" || { echo "FAIL: T4-e guard 충돌 → rc=$rc_block d='$d_block'"; FAIL=1; }
# 손상 status → block-parse exit 2
# mk_task_file 먼저(CURRENT_TASK.md 설정), 그 뒤 mk_task_state로 task-state를 손상 값으로 덮어씀
mk_task_file "$TMP2" "구현 중" "some"
mk_task_state "$TMP2" "zzz" "some"
out_guard4="$(env project_root="$TMP2" bash "$RD" task guard --candidate x --mode intake 2>/dev/null)"; rc_parse=$?
d_parse="$(printf '%s\n' "$out_guard4" | awk -F= '$1=="decision"{print $2}')"
[[ "$rc_parse" == "2" && "$d_parse" == "block-parse" ]] && echo "ok: T4-f guard 손상 status → block-parse exit 2" || { echo "FAIL: T4-f guard 손상 status → rc=$rc_parse d='$d_parse'"; FAIL=1; }

# --- TC-T5: 마이그레이션 통합 (task-state 부재 + legacy fixture → 첫 CLI 호출 자동 마이그레이션) ---
echo "--- TC-T5: 마이그레이션 통합 ---"
TMP3="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMP3" && -d "$TMP3" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
# legacy 환경: task-state 없이 CURRENT_TASK.md + active-fr만 존재
mkdir -p "${TMP3}/rd-workflow-workspace/.lifecycle"
cat > "${TMP3}/CURRENT_TASK.md" <<'CTEOF'
# Current Task

## Task
test

## Short Title
mig-task

## Status
구현 중

## Request
[REQUEST.md](REQUEST.md)

## Notes
-
CTEOF
# active-fr 주입 (legacy) — task-state 없음
cat > "${TMP3}/rd-workflow-workspace/.lifecycle/active-fr" <<'AFEOF'
fr-branch=fr/mig-task
short-title=mig-task
worktree-path=null
status=active
AFEOF
# rd task status 첫 호출 → 자동 마이그레이션 + 정상 출력
mig_status="$(env project_root="$TMP3" bash "$RD" task status 2>/dev/null)"
rc_mig=$?
[[ "$rc_mig" == "0" && "$mig_status" == "구현 중" ]] && echo "ok: T5-a 마이그레이션 후 status 정상" || { echo "FAIL: T5-a 마이그레이션 후 status (rc=$rc_mig out='$mig_status')"; FAIL=1; }
# task-state 생성 확인
[[ -f "${TMP3}/rd-workflow-workspace/.lifecycle/task-state" ]] && echo "ok: T5-b task-state 생성됨" || { echo "FAIL: T5-b task-state 미생성"; FAIL=1; }
# active-fr 소멸 확인
[[ ! -f "${TMP3}/rd-workflow-workspace/.lifecycle/active-fr" ]] && echo "ok: T5-c active-fr 소멸됨" || { echo "FAIL: T5-c active-fr 잔존"; FAIL=1; }
# migration-backup 생성 확인
bk_cnt="$(find "${TMP3}/rd-workflow-workspace/.lifecycle/migration-backup" -name "CURRENT_TASK.md" 2>/dev/null | wc -l | tr -d ' ')"
[[ "$bk_cnt" -ge 1 ]] && echo "ok: T5-d migration-backup 생성됨" || { echo "FAIL: T5-d migration-backup 없음"; FAIL=1; }
# 손상 legacy(비canonical status) → exit 3 + task-state 미생성
TMP4="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMP4" && -d "$TMP4" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mk_task_file "$TMP4" "이상한값" "bad-task"
env project_root="$TMP4" bash "$RD" task status >/dev/null 2>&1; rc_bad=$?
[[ "$rc_bad" == "3" ]] && echo "ok: T5-e 손상 legacy → exit 3" || { echo "FAIL: T5-e 손상 legacy → exit $rc_bad (기대: 3)"; FAIL=1; }
[[ ! -f "${TMP4}/rd-workflow-workspace/.lifecycle/task-state" ]] && echo "ok: T5-f 손상 legacy → task-state 미생성" || { echo "FAIL: T5-f 손상 legacy → task-state 생성됨"; FAIL=1; }

# ===========================================================================
# --- TC-FIX: set-status 쓰기 실패가 exit 0 으로 새는 실수를 잡는다 ---
# ===========================================================================

echo "--- TC-FIX-2: set-status 쓰기 실패 → exit 3 ---"
TMP_FIX2="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMP_FIX2" && -d "$TMP_FIX2" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mk_task_file "$TMP_FIX2" "구현 중" "fix2-task"
# task-state를 읽기 전용으로 만들어 state_write_fields 실패 시나리오 시뮬레이션
_ts_path_fix2="${TMP_FIX2}/rd-workflow-workspace/.lifecycle"
mkdir -p "$_ts_path_fix2"
cat > "${_ts_path_fix2}/task-state" <<'TS2EOF'
schema=1
short-title=fix2-task
status=구현 중
fr-branch=null
worktree-path=null
source-fr=-
TS2EOF
# 디렉토리를 읽기 전용으로 만들어 mktemp 실패 → state_write_fields return 1 → task_set_status return 3
chmod 000 "$_ts_path_fix2"
rc_fix2=0
env project_root="$TMP_FIX2" bash "$RD" task set-status "검증 중" >/dev/null 2>&1; rc_fix2=$?
chmod 700 "$_ts_path_fix2"
[[ "$rc_fix2" == "3" ]] && echo "ok: TC-FIX-2 set-status 쓰기 실패 → exit 3" || { echo "FAIL: TC-FIX-2 set-status 쓰기 실패 → exit ${rc_fix2} (기대: 3)"; FAIL=1; }

# --- source-fr 계약 (promote-source-fr-sync) ---
SRC_OK="rd-workflow-workspace/backlog/items/2026-01-01-old.md"
SRC_OK2="rd-workflow-workspace/backlog/items/2026-02-02-new.md"

mk_task_file "$TMP" "대기 중" "-"
t "set-source-fr 유효 path" 0 - bash "$RD" task set-source-fr "$SRC_OK"
t "source-fr 조회" 0 "$SRC_OK" bash "$RD" task source-fr
# 형식별 거부(.. · slug · items 밖 등)는 test_state_common 의 source_fr_validate 케이스가 본다.
# 여기서는 CLI 가 그 판정을 거쳐 거부하고 값을 바꾸지 않는지만 대표 1건으로 확인한다.
t "set-source-fr 절대경로 거부" 1 - bash "$RD" task set-source-fr "/etc/passwd"
t "set-source-fr 거부 후 값 불변" 0 "$SRC_OK" bash "$RD" task source-fr
t "set-source-fr sentinel '-'" 0 - bash "$RD" task set-source-fr "-"
t "sentinel 후 조회 '-'" 0 "-" bash "$RD" task source-fr

# --- D12: source-fr 를 미러에도 쓴다 (AC 28) ---
#
# 미러가 대조 출처가 되어야 promote 가 divergence 를 판정할 수 있다. `mk_task_file` 은
# `## Source FR` 이 없는 미러를 만드므로(= D12 이전 형식) append 경로를 함께 검증한다.
sfr_mirror() { awk '$0=="## Source FR"{f=1;next} f && /^[^#]/{print;exit}' "$TMP/CURRENT_TASK.md"; }
sfr_sections() { grep -c '^## Source FR$' "$TMP/CURRENT_TASK.md"; }

mk_task_file "$TMP" "대기 중" "-"
t "D12 섹션 부재 미러에서도 set-source-fr 성공" 0 - bash "$RD" task set-source-fr "$SRC_OK"
[[ "$(sfr_mirror)" == "$SRC_OK" ]] \
  && echo "ok: D12 섹션 부재 미러에 append 되어 값이 보인다" \
  || { echo "FAIL: D12 append 후 미러 값 '$(sfr_mirror)' != '$SRC_OK'"; FAIL=1; }
t "D12 권위도 같은 값" 0 "$SRC_OK" bash "$RD" task source-fr

# 두 번째 호출은 append 가 아니라 교체다 — 섹션이 늘어나면 파서가 첫 값만 보고
# 이후 갱신을 통째로 놓친다.
bash "$RD" task set-source-fr "$SRC_OK2" >/dev/null 2>&1
[[ "$(sfr_sections)" == "1" ]] \
  && echo "ok: D12 재호출은 섹션을 늘리지 않는다" \
  || { echo "FAIL: D12 '## Source FR' 섹션이 $(sfr_sections) 개"; FAIL=1; }
[[ "$(sfr_mirror)" == "$SRC_OK2" ]] \
  && echo "ok: D12 재호출이 미러 값을 교체한다" \
  || { echo "FAIL: D12 재호출 후 미러 값 '$(sfr_mirror)' != '$SRC_OK2'"; FAIL=1; }

# sentinel 도 미러에 반영된다 — 권위만 '-' 가 되고 미러에 경로가 남으면 divergence 오탐
bash "$RD" task set-source-fr "-" >/dev/null 2>&1
[[ "$(sfr_mirror)" == "-" ]] \
  && echo "ok: D12 sentinel 도 미러에 반영된다" \
  || { echo "FAIL: D12 sentinel 후 미러 값 '$(sfr_mirror)' != '-'"; FAIL=1; }

# 값 계약 위반은 미러도 건드리지 않는다 (권위 쓰기 전에 거부)
bash "$RD" task set-source-fr "$SRC_OK" >/dev/null 2>&1
bash "$RD" task set-source-fr "/etc/passwd" >/dev/null 2>&1 || true
[[ "$(sfr_mirror)" == "$SRC_OK" ]] \
  && echo "ok: D12 계약 위반은 미러를 바꾸지 않는다" \
  || { echo "FAIL: D12 계약 위반 후 미러 값이 바뀌었다 ('$(sfr_mirror)')"; FAIL=1; }

# 배포 템플릿처럼 값 줄 뒤에 안내 주석이 있는 미러에서, 값만 갱신되고 주석은 보존돼야
# 한다 (2026-09-18 FR). 종전 픽스처는 주석이 없어 이 결함을 가렸다. 값이 baseline 으로
# 되돌아오면 파일이 원본과 byte-identical 이어야 워킹트리에 diff 가 남지 않는다.
mk_task_file "$TMP" "대기 중" "-"
printf '# Current Task\n\n## Short Title\n-\n\n## Status\n대기 중\n\n## Source FR\n-\n<!-- 권위는 task-state. 변경은 rd task set-source-fr 경유 -->\n<!-- 복수면 한 줄에 1건씩 나열합니다 -->\n\n## Notes\n-\n' > "$TMP/CURRENT_TASK.md"
cp "$TMP/CURRENT_TASK.md" "$TMP/mirror-baseline.md"
bash "$RD" task set-source-fr "$SRC_OK" >/dev/null 2>&1
[[ "$(grep -c '^<!--' "$TMP/CURRENT_TASK.md")" == "2" && "$(sfr_mirror)" == "$SRC_OK" ]] \
  && echo "ok: 미러 쓰기가 안내 주석을 보존하고 값만 갱신한다" \
  || { echo "FAIL: 미러 쓰기 후 주석 $(grep -c '^<!--' "$TMP/CURRENT_TASK.md") 개, 값 '$(sfr_mirror)'"; FAIL=1; }
bash "$RD" task set-source-fr "-" >/dev/null 2>&1
cmp -s "$TMP/CURRENT_TASK.md" "$TMP/mirror-baseline.md" \
  && echo "ok: 값이 baseline 으로 돌아오면 파일이 원본과 동일하다 (멱등)" \
  || { echo "FAIL: baseline 복귀 후에도 미러에 diff 가 남는다"; FAIL=1; }

# guard promote write 분기: 인자 없음 → 리셋
mk_task_file "$TMP" "대기 중" "-"
bash "$RD" task set-source-fr "$SRC_OK" >/dev/null 2>&1
t "guard promote(write) 인자 없음" 0 - bash "$RD" task guard --candidate task-a --mode promote
t "write 후 source-fr 리셋" 0 "-" bash "$RD" task source-fr

# guard promote rebind 분기: stale 값 리셋 (monitoring 실사례 재현)
mk_task_file "$TMP" "대기 중" "stale-task"
bash "$RD" task set-source-fr "$SRC_OK" >/dev/null 2>&1
t "guard promote(rebind) 인자 없음" 0 - bash "$RD" task guard --candidate task-b --mode promote
t "rebind 후 source-fr 리셋" 0 "-" bash "$RD" task source-fr

# intake rebind 는 source-fr 를 건드리지 않는다 (spec: intake 는 write·rebind 모두 불변)
mk_task_file "$TMP" "대기 중" "stale-task-2"
bash "$RD" task set-source-fr "$SRC_OK" >/dev/null 2>&1
t "guard intake(rebind) 진행" 0 - bash "$RD" task guard --candidate task-g --mode intake
t "intake rebind 후 source-fr 불변" 0 "$SRC_OK" bash "$RD" task source-fr

# guard promote --source-fr 명시 기록
mk_task_file "$TMP" "대기 중" "-"
t "guard promote --source-fr 기록" 0 - bash "$RD" task guard --candidate task-c --mode promote --source-fr "$SRC_OK2"
t "기록값 조회" 0 "$SRC_OK2" bash "$RD" task source-fr
t "guard --source-fr 무효값 exit 1" 1 - bash "$RD" task guard --candidate task-d --mode promote --source-fr "/abs/path.md"

# --source-fr 는 promote 전용 — 비promote 모드에서 지정 시 오용 거부 (fail fast)
mk_task_file "$TMP" "대기 중" "-"
t "guard intake --source-fr 오용 exit 1" 1 - bash "$RD" task guard --candidate task-e --mode intake --source-fr "$SRC_OK"


# --- set-source-fr 복수 (change spec §2.4b·§2.3b) ---
SRC_OK3="rd-workflow-workspace/backlog/items/2026-03-03-third.md"

# CLI 복수 왕복 — 3건 저장 → source-fr 조회가 3건, 미러가 줄 단위 목록 (AC E-20 ⑥)
mk_task_file "$TMP" "대기 중" "-"
t "set-source-fr 복수 저장" 0 - bash "$RD" task set-source-fr "$SRC_OK" "$SRC_OK2" "$SRC_OK3"
mv_out="$(bash "$RD" task source-fr)"
mv_want="$(printf '%s\n%s\n%s' "$SRC_OK" "$SRC_OK2" "$SRC_OK3")"
[[ "$mv_out" == "$mv_want" ]] && echo "ok: 복수 왕복 — source-fr 조회 3건" \
  || { echo "FAIL: 복수 왕복 조회 불일치 ('$mv_out' != '$mv_want')"; FAIL=1; }
mv_mirror="$(awk '$0=="## Source FR"{f=1;next} f&&/^## /{exit} f&&NF{print}' "$TMP/CURRENT_TASK.md")"
[[ "$mv_mirror" == "$mv_want" ]] && echo "ok: 복수 왕복 — 미러 줄 단위 목록" \
  || { echo "FAIL: 복수 왕복 미러 불일치 ('$mv_mirror' != '$mv_want')"; FAIL=1; }
# --- final diff review F5 회귀: fr-done 의 FR 경로 검증 ---
FD5="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$FD5" && -d "$FD5" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mkdir -p "$FD5/proj/rd-workflow-workspace/backlog/items" "$FD5/proj/rd-workflow-workspace/.lifecycle"
printf '# outside\n- status: idea\n' > "$FD5/outside.md"
printf '# a\n- status: validated\n' > "$FD5/proj/$SRC_OK"
printf '# Current Task\n\n## Status\n구현 중\n\n## Short Title\nx\n\n## Source FR\n-\n' > "$FD5/proj/CURRENT_TASK.md"
fd5_rd() { env project_root="$FD5/proj" bash "$RD" "$@"; }

fd5_rd task fr-done ../outside.md >/dev/null 2>&1; fd5_rc=$?
[[ "$fd5_rc" -ne 0 ]] && echo "ok: F5 items/ 밖 경로 → 거부" \
  || { echo "FAIL: F5 items/ 밖 경로가 승인됨"; FAIL=1; }
grep -q '^- status: idea$' "$FD5/outside.md" \
  && echo "ok: F5 거부 시 프로젝트 밖 파일 불변" \
  || { echo "FAIL: F5 프로젝트 밖 파일이 수정됐다"; FAIL=1; }
fd5_rd task fr-done "rd-workflow-workspace/backlog/items/../../../outside.md" >/dev/null 2>&1 \
  && { echo "FAIL: F5 canonical 접두 안의 '..' 가 승인됨"; FAIL=1; } \
  || echo "ok: F5 canonical 접두 안의 '..' → 거부"
fd5_rd task fr-done "$(printf '%s\n%s' "$SRC_OK" "$SRC_OK2")" >/dev/null 2>&1 \
  && { echo "FAIL: F5 개행 든 인자가 승인됨"; FAIL=1; } \
  || echo "ok: F5 개행 든 인자 → 거부"
grep -q '^- status: validated$' "$FD5/proj/$SRC_OK" \
  && echo "ok: F5 인자 검증 실패 시 정상 FR 도 바뀌지 않음 (전부-또는-전무)" \
  || { echo "FAIL: F5 인자 검증 실패인데 정상 FR 이 바뀜"; FAIL=1; }
# 손상된 저장값(items/ 밖) 은 쓰기 전에 걸러 실패로 보고한다
printf 'short-title=x\nsource-fr=../outside.md\n' > "$FD5/proj/rd-workflow-workspace/.lifecycle/task-state"
fd5_out="$(fd5_rd task fr-done 2>&1)"; fd5_out_rc=$?
[[ "$fd5_out_rc" -ne 0 ]] && echo "ok: F5 손상 저장값 → 실패로 보고" \
  || { echo "FAIL: F5 손상 저장값인데 성공 (out='${fd5_out}')"; FAIL=1; }
grep -q '^- status: idea$' "$FD5/outside.md" \
  && echo "ok: F5 손상 저장값에도 프로젝트 밖 파일 불변" \
  || { echo "FAIL: F5 손상 저장값이 프로젝트 밖 파일을 바꿨다"; FAIL=1; }

# --- fr-done 옛 형식·형식 정리 ---
FDO="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$FDO" && -d "$FDO" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mkdir -p "$FDO/proj/rd-workflow-workspace/backlog/items" "$FDO/proj/rd-workflow-workspace/.lifecycle"
printf '# Current Task\n\n## Status\n구현 중\n\n## Short Title\nx\n\n## Source FR\n-\n' > "$FDO/proj/CURRENT_TASK.md"
fdo_rd() { env project_root="$FDO/proj" bash "$RD" "$@"; }
fdo_dir="rd-workflow-workspace/backlog/items"
# fdo_run <n> <상세 본문(printf 형식)> — fixture 를 만들고 fr-done 을 실행해 FDO_OUT·FDO_RC·FDO_F 를 채운다.
fdo_run() {
  FDO_F="$FDO/proj/$fdo_dir/2026-03-1$1-case.md"
  printf "$2" > "$FDO_F"
  FDO_SUM="$(cksum < "$FDO_F")"
  FDO_OUT="$(fdo_rd task fr-done "$fdo_dir/2026-03-1$1-case.md" 2>&1)"; FDO_RC=$?
}
fdo_gate() { awk '/^- status:/{sub(/^- status:[[:space:]]*/,"");print;exit}' "$FDO_F"; }
fdo_ok() { # fdo_ok <설명> <조건 rc>
  if [[ "$2" -eq 0 ]]; then echo "ok: fr-done $1"; else echo "FAIL: fr-done $1 (rc=${FDO_RC} out='${FDO_OUT}')"; FAIL=1; fi
}
# 1. 옛 키 → 새 키, 다른 줄 바이트 동일
fdo_run 1 '# t\n- 상태: idea\n- kind: feature\n'
[[ "$FDO_RC" -eq 0 && "$(cat "$FDO_F")" == "$(printf '# t\n- status: done\n- kind: feature')" && "$(fdo_gate)" == "done" ]]; fdo_ok "옛 키 '- 상태: idea' → '- status: done', 다른 줄 불변" $?
# 2. 덧붙인 설명 → note 줄
fdo_run 2 '# t\n- status: dropped (사유 a\\tb C:\\temp\\new)\n- kind: feature\n'
[[ "$FDO_RC" -eq 0 && "$(cat "$FDO_F")" == "$(printf '# t\n- status: dropped\n- status note: (사유 a\\tb C:\\temp\\new)\n- kind: feature')" && "$(wc -l < "$FDO_F" | tr -d ' ')" == 4 && "$(fdo_gate)" == "dropped" ]]; fdo_ok "dropped (사유) → dropped + status note" $?
# 3. 이미 done → 건너뜀
fdo_run 3 '# t\n- status: done\n'
[[ "$FDO_RC" -eq 0 && "$FDO_OUT" == *"건너뜀 (이미 done)"* && "$(cksum < "$FDO_F")" == "$FDO_SUM" ]]; fdo_ok "이미 done → 건너뜀·파일 불변" $?
# 4. 두 키 없음 → 실패 안내에 두 키
fdo_run 4 '# t\n- kind: feature\n'
[[ "$FDO_RC" -eq 1 && "$FDO_OUT" == *"- status:"* && "$FDO_OUT" == *"- 상태:"* ]]; fdo_ok "두 키 없음 → 실패·안내에 두 키" $?
# 5. 빈 '- status:' 가 앞서고 '- 상태: idea' 가 뒤
fdo_run 5 '# t\n- status:\n- 상태: idea\n'
[[ "$FDO_RC" -eq 0 && "$(fdo_gate)" == "done" ]]; fdo_ok "빈 '- status:' + '- 상태: idea' → 첫 '- status:' 줄이 done" $?
# 6. 빈 '- status:' 가 앞서고 '- status: idea' 가 뒤
fdo_run 6 '# t\n- status:\n- status: idea\n'
[[ "$FDO_RC" -eq 0 && "$(fdo_gate)" == "done" ]]; fdo_ok "빈 '- status:' + '- status: idea' → 첫 '- status:' 줄이 done" $?
# 7. 비표준 obsolete → done, 이전값 보고
fdo_run 7 '# t\n- status: obsolete\n'
[[ "$FDO_RC" -eq 0 && "$(fdo_gate)" == "done" && "$FDO_OUT" == *"이전값: obsolete"* ]]; fdo_ok "obsolete → done·이전값 보고" $?
# 8. parked → done, 이전값 보고
fdo_run 8 '# t\n- status: parked\n'
[[ "$FDO_RC" -eq 0 && "$(fdo_gate)" == "done" && "$FDO_OUT" == *"이전값: parked"* ]]; fdo_ok "parked → done·이전값 보고" $?
# 9. 두 키 모두 빈 값 → 실패·파일 불변
fdo_run 9 '# t\n- status:\n- 상태:\n'
[[ "$FDO_RC" -eq 1 && "$FDO_OUT" == *"- status:"* && "$FDO_OUT" == *"- 상태:"* && "$(cksum < "$FDO_F")" == "$FDO_SUM" ]]; fdo_ok "두 키 모두 빈 값 → 실패·파일 불변" $?
# 10. 권한 보존: 0644 파일이 fr-done 뒤에도 0644
FDO_F="$FDO/proj/$fdo_dir/2026-03-20-case.md"
printf '# t\n- status: idea\n' > "$FDO_F"; chmod 0644 "$FDO_F"
FDO_OUT="$(fdo_rd task fr-done "$fdo_dir/2026-03-20-case.md" 2>&1)"; FDO_RC=$?
[[ "$FDO_RC" -eq 0 && "$(ls -l "$FDO_F" | cut -c1-10)" == "-rw-r--r--" && "$(fdo_gate)" == "done" ]]; fdo_ok "권한 0644 유지" $?
# 11. 심링크 보존: 링크는 남고 대상 파일이 갱신된다
FDO_T="$FDO/target-11.md"
printf '# t\n- status: idea\n' > "$FDO_T"
FDO_F="$FDO/proj/$fdo_dir/2026-03-21-case.md"
ln -s "$FDO_T" "$FDO_F"
FDO_OUT="$(fdo_rd task fr-done "$fdo_dir/2026-03-21-case.md" 2>&1)"; FDO_RC=$?
[[ "$FDO_RC" -eq 0 && -L "$FDO_F" && "$(awk '/^- status:/{sub(/^- status:[[:space:]]*/,"");print;exit}' "$FDO_T")" == "done" ]]; fdo_ok "심링크 유지·대상 갱신" $?
# 12. 끝 개행 없는 마지막 줄 유지
FDO_F="$FDO/proj/$fdo_dir/2026-03-22-case.md"
printf '# t\n- status: idea' > "$FDO_F"
FDO_OUT="$(fdo_rd task fr-done "$fdo_dir/2026-03-22-case.md" 2>&1)"; FDO_RC=$?
[[ "$FDO_RC" -eq 0 && -n "$(tail -c1 "$FDO_F")" && "$(cat "$FDO_F")" == "$(printf '# t\n- status: done')" ]]; fdo_ok "개행 없는 마지막 줄 유지" $?

# --- final diff review F1~F4 회귀 ---
FDR="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$FDR" && -d "$FDR" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mk_fr_items "$FDR" || { echo "test_task_cli.sh: FR items 픽스처 생성 실패(FDR)" >&2; exit 1; }
mkdir -p "$FDR/rd-workflow-workspace/.lifecycle"
printf '# Current Task\n\n## Status\n대기 중\n\n## Short Title\n-\n\n## Source FR\n-\n\n## Notes\n-\n' > "$FDR/CURRENT_TASK.md"
fdr_rd() { env project_root="$FDR" bash "$RD" "$@"; }
fdr_mirror() { awk '$0=="## Source FR"{f=1;next} f&&/^## /{exit} f&&NF{print}' "$FDR/CURRENT_TASK.md"; }
fdr_state() { awk -F= '$1=="source-fr"{sub(/^[^=]+=/,"");print}' "$FDR/rd-workflow-workspace/.lifecycle/task-state"; }

# F1: 인덱스 행 재구성이 열 수·이스케이프 셀·상태 칸 위치를 보존한다.
#     (split 이 돌려주는 바깥쪽 빈 원소까지 다시 쓰면 7열이 9열이 되어 상태가 밀린다)
printf '| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |\n|---|---|---|---|---|---|---|\n| 2026-01-01 | old | 요약 a \\| b | feature | idea | P2 | [상세](x.md) |\n' \
  > "$FDR/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"
fdr_rd task fr-done "$SRC_OK" >/dev/null 2>&1
fdr_row="$(tail -1 "$FDR/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md")"
[[ "$fdr_row" == '| 2026-01-01 | old | 요약 a \| b | feature | done | P2 | [상세](x.md) |' ]] \
  && echo "ok: F1 인덱스 행이 열 수·이스케이프 셀 보존하며 상태만 done" \
  || { echo "FAIL: F1 인덱스 행 손상 ('${fdr_row}')"; FAIL=1; }
fdr_rd task fr-done "$SRC_OK" 2>&1 | grep -q "건너뜀 1" \
  && echo "ok: F1 재실행 멱등 (행 부재 오보고 없음)" \
  || { echo "FAIL: F1 재실행이 멱등하지 않음"; FAIL=1; }

# F2: guard 의 write·rebind 가 미러에 저장 형식('|')을 노출하지 않는다.
fdr_rd task guard --candidate bundle --mode promote --source-fr "$SRC_OK" --source-fr "$SRC_OK2" >/dev/null 2>&1
[[ "$(fdr_mirror)" == "$(printf '%s\n%s' "$SRC_OK" "$SRC_OK2")" ]] \
  && echo "ok: F2 guard write — 미러는 줄 단위 목록" \
  || { echo "FAIL: F2 guard write 미러 형식 ('$(fdr_mirror)')"; FAIL=1; }
[[ "$(fdr_state)" == "${SRC_OK}|${SRC_OK2}" ]] \
  && echo "ok: F2 guard write — 권위는 직렬화 한 줄" \
  || { echo "FAIL: F2 guard write 권위 형식 ('$(fdr_state)')"; FAIL=1; }
# rebind 경로 (Status 대기 중 + 다른 후보)
printf '# Current Task\n\n## Status\n대기 중\n\n## Short Title\nstale-one\n\n## Source FR\n-\n\n## Notes\n-\n' > "$FDR/CURRENT_TASK.md"
fdr_rd task guard --candidate rebound --mode promote --source-fr "$SRC_OK" --source-fr "$SRC_OK3" >/dev/null 2>&1
[[ "$(fdr_mirror)" == "$(printf '%s\n%s' "$SRC_OK" "$SRC_OK3")" ]] \
  && echo "ok: F2 guard rebind — 미러는 줄 단위 목록" \
  || { echo "FAIL: F2 guard rebind 미러 형식 ('$(fdr_mirror)')"; FAIL=1; }

# F3: guard 도 파일 실존을 검사하고, 실패 시 아무것도 쓰지 않는다.
fdr_state_before="$(fdr_state)"; fdr_mirror_before="$(fdr_mirror)"
fdr_f3="$(fdr_rd task guard --candidate x --mode promote --source-fr "$SRC_OK" \
  --source-fr rd-workflow-workspace/backlog/items/2099-12-31-missing.md 2>&1)"; fdr_f3_rc=$?
[[ "$fdr_f3_rc" -ne 0 ]] && echo "ok: F3 guard 부재 경로 혼합 → 거부" \
  || { echo "FAIL: F3 guard 부재 경로 혼합인데 성공"; FAIL=1; }
case "$fdr_f3" in *"2099-12-31-missing.md"*) echo "ok: F3 부재 항목을 이름으로 알림" ;;
  *) echo "FAIL: F3 부재 항목 이름 없음 ('${fdr_f3}')"; FAIL=1 ;; esac
[[ "$(fdr_state)" == "$fdr_state_before" && "$(fdr_mirror)" == "$fdr_mirror_before" ]] \
  && echo "ok: F3 거부 시 권위·미러 불변" \
  || { echo "FAIL: F3 거부인데 상태가 바뀜"; FAIL=1; }

# F4: 개행이 든 인자 하나가 두 항목으로 승인되지 않는다 (인자 경계 보존).
fdr_f4="$(fdr_rd task guard --candidate y --mode promote --source-fr "$(printf '%s\n%s' "$SRC_OK" "$SRC_OK2")" 2>&1)"; fdr_f4_rc=$?
[[ "$fdr_f4_rc" -ne 0 ]] && echo "ok: F4 개행 든 인자 → 거부" \
  || { echo "FAIL: F4 개행 든 인자가 승인됨"; FAIL=1; }
[[ "$(fdr_state)" == "$fdr_state_before" ]] \
  && echo "ok: F4 거부 시 권위 불변" \
  || { echo "FAIL: F4 거부인데 권위가 바뀜 ('$(fdr_state)')"; FAIL=1; }

# 섹션이 **이미 있는** 미러에 복수 값 쓰기 (2026-09-10 실측 결함).
# BSD awk 는 `-v` 값에 개행이 있으면 죽고, 그러면 `awk ... && mv` 가 끊겨 권위만
# 갱신되고 미러는 그대로인 partial state 가 남는다. 섹션이 없는 픽스처는 append
# 경로로 빠져 이 결함을 가리므로, 여기서는 섹션이 있는 상태에서 확인한다.
MW_ROOT="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$MW_ROOT" && -d "$MW_ROOT" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mk_fr_items "$MW_ROOT" || { echo "test_task_cli.sh: FR items 픽스처 생성 실패(MW_ROOT)" >&2; exit 1; }
mkdir -p "$MW_ROOT/rd-workflow-workspace/.lifecycle"
printf '# Current Task\n\n## Status\n구현 중\n\n## Short Title\nmw\n\n## Source FR\n-\n\n## Notes\n-\n' > "$MW_ROOT/CURRENT_TASK.md"
mw_out="$(env project_root="$MW_ROOT" bash "$RD" task set-source-fr "$SRC_OK" "$SRC_OK2" 2>&1)"; mw_rc=$?
[[ "$mw_rc" -eq 0 ]] \
  && echo "ok: 섹션 존재 미러에 복수 값 쓰기 성공" \
  || { echo "FAIL: 섹션 존재 미러 복수 쓰기 실패 (rc=${mw_rc}, out='${mw_out}')"; FAIL=1; }
mw_mirror="$(awk '$0=="## Source FR"{f=1;next} f&&/^## /{exit} f&&NF{print}' "$MW_ROOT/CURRENT_TASK.md")"
[[ "$mw_mirror" == "$(printf '%s\n%s' "$SRC_OK" "$SRC_OK2")" ]] \
  && echo "ok: 섹션 존재 미러가 줄 단위 목록으로 갱신" \
  || { echo "FAIL: 섹션 존재 미러 불일치 ('${mw_mirror}')"; FAIL=1; }
grep -q '^## Notes$' "$MW_ROOT/CURRENT_TASK.md" \
  && echo "ok: 뒤따르는 섹션 보존" \
  || { echo "FAIL: 복수 쓰기가 뒤 섹션을 삼켰다"; FAIL=1; }

mv_state="$(awk -F= '$1=="source-fr"{sub(/^[^=]+=/,"");print}' "$TMP/rd-workflow-workspace/.lifecycle/task-state")"
[[ "$mv_state" == "${SRC_OK}|${SRC_OK2}|${SRC_OK3}" ]] && echo "ok: 복수 왕복 — task-state 저장 형식('|' 구분)" \
  || { echo "FAIL: 복수 왕복 task-state 형식 불일치 ('$mv_state')"; FAIL=1; }

# CLI 거부 시 상태 보존 — 유효값과 부재(계약 위반) 값 혼합 → nonzero + 상태·미러 불변 (AC E-20 ⑦)
mk_task_file "$TMP" "대기 중" "-"
bash "$RD" task set-source-fr "$SRC_OK" >/dev/null 2>&1
rej_state_before="$(cat "$TMP/rd-workflow-workspace/.lifecycle/task-state")"
rej_mirror_before="$(cat "$TMP/CURRENT_TASK.md")"
# 형식은 맞지만 **실존하지 않는** 경로 (AC C-13). 종전 계약은 형식만 봤으므로 통과했고,
# 오등록이 아카이브 게이트의 해석 실패로 **마감 시점에야** 드러났다.
ne_before="$(bash "$RD" task source-fr)"
ne_out="$(bash "$RD" task set-source-fr "$SRC_OK" "rd-workflow-workspace/backlog/items/2099-12-31-missing.md" 2>&1)"; ne_rc=$?
[[ "$ne_rc" -ne 0 ]] \
  && echo "ok: set-source-fr 실존하지 않는 경로 혼합 → 거부" \
  || { echo "FAIL: set-source-fr 실존하지 않는 경로 혼합인데 성공 (rc=0)"; FAIL=1; }
case "$ne_out" in
  *"2099-12-31-missing.md"*) echo "ok: 실존하지 않는 항목을 이름으로 알림" ;;
  *) echo "FAIL: 실존하지 않는 항목 이름이 출력에 없음 (out='${ne_out}')"; FAIL=1 ;;
esac
t "실존 거부 후 source-fr 불변" 0 "$ne_before" bash "$RD" task source-fr

rej_out="$(bash "$RD" task set-source-fr "$SRC_OK2" "some-slug" 2>&1)"; rej_rc=$?
[[ "$rej_rc" != "0" ]] && echo "ok: 혼합 입력 거부(exit $rej_rc)" || { echo "FAIL: 혼합 입력이 성공했다"; FAIL=1; }
printf '%s' "$rej_out" | grep -q "some-slug" && echo "ok: 거부 사유에 실패 항목 포함" \
  || { echo "FAIL: 거부 메시지에 실패 항목이 없다 ('$rej_out')"; FAIL=1; }
[[ "$(cat "$TMP/rd-workflow-workspace/.lifecycle/task-state")" == "$rej_state_before" ]] \
  && echo "ok: 거부 시 task-state 불변" || { echo "FAIL: 거부인데 task-state 가 바뀌었다"; FAIL=1; }
[[ "$(cat "$TMP/CURRENT_TASK.md")" == "$rej_mirror_before" ]] \
  && echo "ok: 거부 시 미러 불변" || { echo "FAIL: 거부인데 미러가 바뀌었다"; FAIL=1; }

# --- rd task fr-done (change spec §2.5.1·§2.5.2, 리뷰 F1·F2) ---
FD_ROOT="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$FD_ROOT" && -d "$FD_ROOT" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mkdir -p "$FD_ROOT/rd-workflow-workspace/.lifecycle" "$FD_ROOT/rd-workflow-workspace/backlog/items"
fd_rd() { env project_root="$FD_ROOT" bash "$RD" "$@"; }

FD_A="rd-workflow-workspace/backlog/items/2026-04-01-alpha.md"    # items 아직 활성, 인덱스 아직 활성 → 둘 다 done
FD_B="rd-workflow-workspace/backlog/items/2026-04-02-beta.md"     # items 이미 done, 인덱스 아직 활성 → 인덱스만 done (F1 회귀 방지)
FD_C="rd-workflow-workspace/backlog/items/2026-04-03-gamma.md"    # 인덱스 행 자체가 없음 → "행 부재", 실패 아님
FD_D="rd-workflow-workspace/backlog/items/2026-04-04-missing.md"  # 파일 자체가 없음 → 실패

printf '%s\n' "# fr item" "- status: idea" > "$FD_ROOT/$FD_A"
printf '%s\n' "# fr item" "- status: done" > "$FD_ROOT/$FD_B"
printf '%s\n' "# fr item" "- status: idea" > "$FD_ROOT/$FD_C"
# FD_D 는 의도적으로 만들지 않는다 (파일 부재 시나리오)

cat > "$FD_ROOT/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md" <<EOF
# FUTURE_REQUESTS

## 인덱스

| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |
|------|------|------|------|------|----------|------|
| 2026-04-01 | alpha | 요약 a\\|b | feature | idea | - | [상세](items/2026-04-01-alpha.md) |
| 2026-04-02 | beta | 요약 | feature | validated | - | [상세](items/2026-04-02-beta.md) |
EOF
# FD_C(gamma)·FD_D(missing) 는 인덱스에 행이 없다 (행 부재 시나리오)

cat > "$FD_ROOT/rd-workflow-workspace/.lifecycle/task-state" <<EOF
schema=1
short-title=bundle-task
status=구현 중
fr-branch=null
worktree-path=null
source-fr=${FD_A}|${FD_B}|${FD_C}|${FD_D}
EOF
printf '# Current Task\n\n## Short Title\nbundle-task\n\n## Status\n구현 중\n' > "$FD_ROOT/CURRENT_TASK.md"

fd_out="$(fd_rd task fr-done 2>&1)"; fd_rc=$?
[[ "$fd_rc" == "1" ]] && echo "ok: fr-done 부분 실패 → exit 1" || { echo "FAIL: fr-done rc=$fd_rc (기대 1)"; FAIL=1; }
# alpha: items·인덱스 둘 다 변경(처리) / beta: items 건너뜀+인덱스 변경(처리) /
# gamma: items 변경+인덱스 행 부재(처리, 행 부재는 실패로 세지 않는다) /
# missing: items 실패(실패) → 처리 3 / 건너뜀 0 / 실패 1
echo "$fd_out" | grep -q "처리 3 / 건너뜀 0 / 실패 1" \
  && echo "ok: fr-done 요약 — 처리3/건너뜀0/실패1" \
  || { echo "FAIL: fr-done 요약 불일치 (출력: $fd_out)"; FAIL=1; }
echo "$fd_out" | grep -q "$FD_D" && echo "ok: fr-done 실패 항목 이름 노출" \
  || { echo "FAIL: fr-done 출력에 실패 이름($FD_D)이 없다"; FAIL=1; }

# items·인덱스 단계 분리 보고 확인 (FD_B: items 건너뜀 + 인덱스 done)
fd_b_block="$(printf '%s\n' "$fd_out" | awk -v t="FR: ${FD_B}" '$0==t{f=1;next} f&&/^FR: /{exit} f')"
printf '%s' "$fd_b_block" | grep -q "items: 건너뜀" \
  && echo "ok: fr-done FD_B items 건너뜀 보고" || { echo "FAIL: FD_B items 단계 보고 없음 (block='$fd_b_block')"; FAIL=1; }
printf '%s' "$fd_b_block" | grep -q "인덱스: done" \
  && echo "ok: fr-done FD_B 인덱스 done 보고" || { echo "FAIL: FD_B 인덱스 단계 보고 없음 (block='$fd_b_block')"; FAIL=1; }

# F1 회귀 방지 — FD_B 는 items 만 done 이었지만 인덱스가 실제로 done 으로 바뀌었는지 단정
# 컬럼 인덱스로 읽지 않는다 — alpha 행은 요약 컬럼에 이스케이프된 '\|' 를 담고 있어
# 순수 '|' 분리가 컬럼을 밀어낸다(운영 코드는 그 자리표시자 처리를 하지만, 테스트
# 검증까지 같은 파싱을 다시 구현하는 대신 행 전체에서 최종 상태 문구를 확인한다).
fd_b_row="$(grep 'beta' "$FD_ROOT/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md")"
[[ "$fd_b_row" == *"| done |"* ]] && echo "ok: F1 회귀 방지 — FD_B 인덱스 status 가 실제로 done" \
  || { echo "FAIL: F1 회귀 — FD_B 인덱스 행에 'done' 없음 (row='$fd_b_row')"; FAIL=1; }
fd_a_row="$(grep 'alpha' "$FD_ROOT/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md")"
[[ "$fd_a_row" == *"| done |"* ]] && echo "ok: fr-done FD_A 인덱스 status done" \
  || { echo "FAIL: FD_A 인덱스 행에 'done' 없음 (row='$fd_a_row')"; FAIL=1; }
fd_a_items_status="$(awk '/^- status:/{print $3; exit}' "$FD_ROOT/$FD_A")"
[[ "$fd_a_items_status" == "done" ]] && echo "ok: fr-done FD_A items status done" \
  || { echo "FAIL: FD_A items status='$fd_a_items_status' (기대 done)"; FAIL=1; }
# 이스케이프된 '\|' 를 담은 alpha 행의 요약 컬럼이 손상되지 않았는지 확인 (표 형식 보존)
grep -q '요약 a\\|b' "$FD_ROOT/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md" \
  && echo "ok: fr-done 이스케이프된 셀(\\|)을 보존한다" \
  || { echo "FAIL: 이스케이프된 셀이 손상되었다"; FAIL=1; }
# FD_C(행 부재)는 실패로 세지 않는다 — 이미 위 요약(실패 1)에 FD_D 만 포함된 것으로 검증됨
echo "$fd_out" | grep -q "행 부재" && echo "ok: fr-done 행 부재 보고" \
  || { echo "FAIL: 행 부재 보고 없음"; FAIL=1; }

# fr-done 인덱스 머리행 해석 — 로캘 고정(en_US.UTF-8 한글 collation)과 해석 실패의 실패 보고
# fdl_mk <root> <머리행> <slug> — items 파일 하나와 그 slug 행 하나를 가진 인덱스를 만든다.
fdl_mk() {
  mkdir -p "$1/rd-workflow-workspace/backlog/items"
  printf '%s\n' "# fr item" "- status: idea" > "$1/rd-workflow-workspace/backlog/items/2026-06-01-$3.md"
  printf '%s\n' "# FUTURE_REQUESTS" "" "## 인덱스" "" "$2" \
    "|------|------|------|------|------|----------|------|" \
    "| 2026-06-01 | $3 | 요약 | feature | idea | - | [상세](items/2026-06-01-$3.md) |" \
    > "$1/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"
}
if LC_ALL=en_US.UTF-8 awk 'BEGIN{exit !("상세"=="제목")}' 2>/dev/null; then
  FDL="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
  fdl_mk "$FDL" "| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |" enus
  fdl_out="$(env LC_ALL=en_US.UTF-8 project_root="$FDL" bash "$RD" task fr-done \
    rd-workflow-workspace/backlog/items/2026-06-01-enus.md 2>&1)"; fdl_rc=$?
  fdl_row="$(grep '| enus |' "$FDL/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md")"
  [[ "$fdl_rc" == "0" && "$fdl_out" == *"인덱스: done"* && "$fdl_row" == *"| feature | done | - |"* ]] \
    && echo "ok: fr-done: en_US.UTF-8 에서 상태 칸을 done 으로" \
    || { echo "FAIL: fr-done: en_US.UTF-8 에서 상태 칸을 done 으로 (rc=$fdl_rc row='$fdl_row' out='$fdl_out')"; FAIL=1; }
else
  echo "skip: en_US.UTF-8 에서 한글 collation 결함이 재현되지 않음"
fi
FDH="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
fdl_mk "$FDH" "| 날짜 | 이름 | 요약 | 종류 | 상태 | 우선순위 | 상세 |" hdrfail
fdh_out="$(env project_root="$FDH" bash "$RD" task fr-done \
  rd-workflow-workspace/backlog/items/2026-06-01-hdrfail.md 2>&1)"; fdh_rc=$?
[[ "$fdh_rc" == "1" && "$fdh_out" == *"머리행 해석 실패"* && "$fdh_out" == *"실패 1"* ]] \
  && echo "ok: fr-done: slug 셀이 있는데 제목 칸을 못 찾으면 실패" \
  || { echo "FAIL: fr-done: slug 셀이 있는데 제목 칸을 못 찾으면 실패 (rc=$fdh_rc out='$fdh_out')"; FAIL=1; }

# fr-done 인덱스 행 모양 (fr-index-legacy-quirks): 요약의 이스케이프 안 된 '|', 옛 머리행, 행 끝 '|' 생략,
# 칸 정렬을 확인할 수 없는 행. fdx_run <slug> <머리행> <데이터 행> — FDX_OUT·FDX_RC·FDX_ROW·FDX_SAME 을 채운다.
fdx_run() {
  local d idx before
  d="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
  mkdir -p "$d/rd-workflow-workspace/backlog/items"
  printf '%s\n' "# fr item" "- status: idea" > "$d/rd-workflow-workspace/backlog/items/2026-06-01-$1.md"
  idx="$d/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"
  printf '%s\n' "# FUTURE_REQUESTS" "" "## 인덱스" "" "$2" "|------|------|------|" "$3" > "$idx"
  before="$(cksum < "$idx")"
  FDX_OUT="$(env project_root="$d" bash "$RD" task fr-done "rd-workflow-workspace/backlog/items/2026-06-01-$1.md" 2>&1)"; FDX_RC=$?
  FDX_ROW="$(grep "| $1 |" "$idx")"
  [[ "$(cksum < "$idx")" == "$before" ]] && FDX_SAME=1 || FDX_SAME=0
}
FDX_H8="| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 관계 | 상세 |"
fdx_ok() {  # fdx_ok <이름> <기대 행>
  [[ "$FDX_RC" == "0" && "$FDX_OUT" == *"인덱스: done"* && "$FDX_ROW" == "$2" ]] && echo "ok: fr-done: $1" \
    || { echo "FAIL: fr-done: $1 (rc=$FDX_RC row='$FDX_ROW' out='$FDX_OUT')"; FAIL=1; }
}
fdx_bad() {  # fdx_bad <이름> — 칸 정렬 실패: rc 1, 실패 문구, 인덱스 바이트 그대로
  [[ "$FDX_RC" == "1" && "$FDX_OUT" == *"칸 정렬을 확인할 수 없습니다"* && "$FDX_OUT" == *"실패 1"* && "$FDX_SAME" == "1" ]] \
    && echo "ok: fr-done: $1" || { echo "FAIL: fr-done: $1 (rc=$FDX_RC same=$FDX_SAME out='$FDX_OUT')"; FAIL=1; }
}
fdx_run rawpipe "$FDX_H8" "| 2026-06-01 | rawpipe | x | y 요약 | bug | validated | P3 | - | [상세](items/2026-06-01-rawpipe.md) |"
fdx_ok "요약에 이스케이프 안 된 | 가 있어도 상태 칸만 done" \
  "| 2026-06-01 | rawpipe | x | y 요약 | bug | done | P3 | - | [상세](items/2026-06-01-rawpipe.md) |"
fdx_run legacy "| 날짜 | 제목 | 요약 | 상태 | 우선순위 | 상세 |" "| 2026-06-01 | legacy | a | b | validated | P3 | [상세](items/2026-06-01-legacy.md) |"
fdx_ok "종류 칸 없는 옛 머리행에서도 상태 칸만 done" \
  "| 2026-06-01 | legacy | a | b | done | P3 | [상세](items/2026-06-01-legacy.md) |"
fdx_run notrail "$FDX_H8" "| 2026-06-01 | notrail | 끝 | bug | validated | P3 | - | [상세](items/2026-06-01-notrail.md)"
fdx_ok "행 끝 | 를 생략한 행에서 상세 칸을 지우지 않음" \
  "| 2026-06-01 | notrail | 끝 | bug | done | P3 | - | [상세](items/2026-06-01-notrail.md) |"
CR=$'\r'
fdx_run notrailcr "$FDX_H8$CR" "| 2026-06-01 | notrailcr | 끝 | bug | validated | P3 | - | [상세](items/2026-06-01-notrailcr.md)$CR"
fdx_ok "CRLF 행에서 행 끝 | 를 생략해도 CR 을 줄 끝에 둠" \
  "| 2026-06-01 | notrailcr | 끝 | bug | done | P3 | - | [상세](items/2026-06-01-notrailcr.md) |$CR"
fdx_run trailcr "$FDX_H8$CR" "| 2026-06-01 | trailcr | 끝 | bug | validated | P3 | - | [상세](items/2026-06-01-trailcr.md) |$CR"
fdx_ok "CRLF 행을 다시 써도 CR 을 지우지 않음" \
  "| 2026-06-01 | trailcr | 끝 | bug | done | P3 | - | [상세](items/2026-06-01-trailcr.md) |$CR"
fdx_run badpri "$FDX_H8" "| 2026-06-01 | badpri | 요약 | 둘 | feature | validated | P-1 | - | [상세](items/2026-06-01-badpri.md) |"
fdx_bad "상태 칸은 맞지만 우선순위 칸이 형식 밖인 행은 바꾸지 않고 실패"
fdx_run norel "$FDX_H8" "| 2026-06-01 | norel | 요약 | 둘 | feature | validated | P1 | [상세](items/2026-06-01-norel.md) |"
fdx_bad "요약의 | 가 빠진 관계 칸을 상쇄한 행은 바꾸지 않고 실패"
fdx_run nostat "$FDX_H8" "| 2026-06-01 | nostat | 요약 | 둘 | feature | P1 | - | [상세](items/2026-06-01-nostat.md) |"
fdx_bad "요약의 | 가 빠진 상태 칸을 상쇄한 행은 바꾸지 않고 실패"

# handed-off: 상세 status 와 인덱스 상태 칸을 done 으로 덮지 않는다
FDHO="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
fdl_mk "$FDHO" "| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |" hoff
FDHO_F="$FDHO/rd-workflow-workspace/backlog/items/2026-06-01-hoff.md"
FDHO_IDX="$FDHO/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"
printf '%s\n' "# fr item" "- status: handed-off" > "$FDHO_F"
sed 's/| idea |/| handed-off |/' "$FDHO_IDX" > "$FDHO_IDX.new" && cat "$FDHO_IDX.new" > "$FDHO_IDX" && rm -f "$FDHO_IDX.new"
fdho_sum="$(cksum < "$FDHO_F")"
fdho_out="$(env project_root="$FDHO" bash "$RD" task fr-done rd-workflow-workspace/backlog/items/2026-06-01-hoff.md 2>&1)"; fdho_rc=$?
[[ "$fdho_rc" == "0" && "$fdho_out" == *"건너뜀 (이미 handed-off)"* && "$(cksum < "$FDHO_F")" == "$fdho_sum" ]] \
  && echo "ok: fr-done: handed-off 상세 불변·건너뜀 보고" \
  || { echo "FAIL: fr-done: handed-off 상세 불변·건너뜀 보고 (rc=$fdho_rc out='$fdho_out')"; FAIL=1; }
fdho_row="$(grep '| hoff |' "$FDHO_IDX")"
[[ "$fdho_row" == *"| feature | handed-off | - |"* ]] \
  && echo "ok: fr-done: handed-off 인덱스 상태 칸 유지" \
  || { echo "FAIL: fr-done: handed-off 인덱스 상태 칸 유지 (row='$fdho_row')"; FAIL=1; }

# awaiting-merge: 마감의 fr-done 이 머지를 기다리는 FR 을 done 으로 닫지 않는다. 인덱스가 어긋나 있어도 done 으로 바꾸지 않는다
printf '%s\n' "# fr item" "- status: awaiting-merge" > "$FDHO_F"
sed 's/| handed-off |/| validated |/' "$FDHO_IDX" > "$FDHO_IDX.new" && cat "$FDHO_IDX.new" > "$FDHO_IDX" && rm -f "$FDHO_IDX.new"
fdho_sum="$(cat "$FDHO_F" "$FDHO_IDX" | cksum)"
fdho_out="$(env project_root="$FDHO" bash "$RD" task fr-done rd-workflow-workspace/backlog/items/2026-06-01-hoff.md 2>&1)"; fdho_rc=$?
[[ "$fdho_rc" == "0" && "$fdho_out" == *"머지 대기 유지"*"/fr status hoff done"* && "$fdho_out" == *"처리 0 / 건너뜀 1 / 실패 0"* && "$(cat "$FDHO_F" "$FDHO_IDX" | cksum)" == "$fdho_sum" ]] \
  && echo "ok: fr-done: awaiting-merge 상세·인덱스 불변" \
  || { echo "FAIL: fr-done: awaiting-merge 상세·인덱스 불변 (rc=$fdho_rc out='$fdho_out')"; FAIL=1; }

# fr-done <path>... 인자 지정 — task-state 없이도 동작 (발행 후 재시도 경로, §2.5.4)
FD_ROOT2="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$FD_ROOT2" && -d "$FD_ROOT2" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mkdir -p "$FD_ROOT2/rd-workflow-workspace/backlog/items"
FD2_A="rd-workflow-workspace/backlog/items/2026-05-01-retry.md"
printf '%s\n' "# fr item" "- status: idea" > "$FD_ROOT2/$FD2_A"
cat > "$FD_ROOT2/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md" <<EOF
# FUTURE_REQUESTS

## 인덱스

| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |
|------|------|------|------|------|----------|------|
| 2026-05-01 | retry | 요약 | feature | idea | - | [상세](items/2026-05-01-retry.md) |
EOF
# task-state 를 만들지 않는다 (발행 후 초기화된 상황 재현)
fd2_out="$(env project_root="$FD_ROOT2" bash "$RD" task fr-done "$FD2_A" 2>&1)"; fd2_rc=$?
[[ "$fd2_rc" == "0" ]] && echo "ok: fr-done 인자 지정 — task-state 없이 성공" \
  || { echo "FAIL: fr-done 인자 지정 rc=$fd2_rc (out: $fd2_out)"; FAIL=1; }
fd2_items_status="$(awk '/^- status:/{print $3; exit}' "$FD_ROOT2/$FD2_A")"
[[ "$fd2_items_status" == "done" ]] && echo "ok: fr-done 인자 지정 — items done" \
  || { echo "FAIL: fr-done 인자 지정 items status='$fd2_items_status'"; FAIL=1; }

# 대상 없음 — task-state source-fr sentinel + 인자 없음 → exit 0
mk_task_file "$TMP" "구현 중" "no-sfr-task"
t "fr-done 대상 없음 → exit 0" 0 - bash "$RD" task fr-done

# --- 루트 판정: cwd 비의존 (AC 14·15·16·17·18) ---
# fixture helper — _task_common.sh 의 런타임 의존 전체를 복사한다.
# Task 2 가 lifecycle/slug.sh source 를 추가하므로 그것까지 포함한다. 빠뜨리면
# Task 2 반영 후 이 fixture 가 의존 부재로 실패해 루트 판정을 시험하지 못한다.
rt_make_root() { # rt_make_root <dir>
  local d="$1"
  mkdir -p "$d/rd-workflow-workspace/.lifecycle" \
           "$d/rd-workflow/scripts/hooks" "$d/rd-workflow/scripts/lifecycle" \
           "$d/sub/deeper"
  cp "$SCRIPT_DIR/rd" "$SCRIPT_DIR/_task_common.sh" "$SCRIPT_DIR/_state_common.sh" \
     "$SCRIPT_DIR/_submodule_common.sh" "$d/rd-workflow/scripts/"
  cp "$SCRIPT_DIR/hooks/_guard_common.sh" "$SCRIPT_DIR/hooks/_hook_input.sh" "$d/rd-workflow/scripts/hooks/"
  cp "$SCRIPT_DIR/lifecycle/slug.sh" "$d/rd-workflow/scripts/lifecycle/"
}
rt_make_bare() { # rt_make_bare <dir> — 마커 없는 배치
  local d="$1"
  mkdir -p "$d/rd-workflow/scripts/hooks" "$d/rd-workflow/scripts/lifecycle"
  cp "$SCRIPT_DIR/rd" "$SCRIPT_DIR/_task_common.sh" "$SCRIPT_DIR/_state_common.sh" \
     "$SCRIPT_DIR/_submodule_common.sh" "$d/rd-workflow/scripts/"
  cp "$SCRIPT_DIR/hooks/_guard_common.sh" "$SCRIPT_DIR/hooks/_hook_input.sh" "$d/rd-workflow/scripts/hooks/"
  cp "$SCRIPT_DIR/lifecycle/slug.sh" "$d/rd-workflow/scripts/lifecycle/"
}

RT_ROOT="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$RT_ROOT" && -d "$RT_ROOT" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
rt_make_root "$RT_ROOT"
mk_task_file "$RT_ROOT" "구현 중" "roottest"
RT_RD="$RT_ROOT/rd-workflow/scripts/rd"

# 호출 전 상태 파일 집합 기록 (AC 15-(3))
rt_state_set() { ( cd "$RT_ROOT" && find . -name task-state -type f | LC_ALL=C sort ); }
RT_BEFORE="$(rt_state_set)"

# (1) 하위 디렉터리에서 호출 — 정본을 읽는다
t "root: 하위 디렉터리 호출이 정본 status 를 읽는다" 0 "구현 중" \
  env -u project_root bash -c "cd '$RT_ROOT/sub/deeper' && bash '$RT_RD' task status"

# (2) 파일 집합이 변하지 않았다 (AC 15-(3))
if [[ "$(rt_state_set)" != "$RT_BEFORE" ]]; then
  echo "FAIL: root: 하위 디렉터리 호출이 상태 파일을 새로 만들었다"; FAIL=1
else
  echo "ok: root: 하위 디렉터리 호출이 상태 파일을 만들지 않는다"
fi

# (3) 금지 경로 부재 (AC 15-(2))
if [[ -e "$RT_ROOT/sub/deeper/rd-workflow-workspace" ]]; then
  echo "FAIL: root: 하위 cwd 아래에 금지 경로가 생겼다"; FAIL=1
else
  echo "ok: root: 하위 cwd 아래 금지 경로 부재"
fi

# (4) 프로젝트 밖 cwd + 절대 경로 호출 = 성공 (AC 16)
RT_OUT="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$RT_OUT" && -d "$RT_OUT" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
t "root: 밖의 cwd 에서 절대 경로 호출이 성공한다" 0 "구현 중" \
  env -u project_root bash -c "cd '$RT_OUT' && bash '$RT_RD' task status"

# (4-1) PATH 경유 호출도 성공 (AC 16)
t "root: PATH 경유 호출이 성공한다" 0 "구현 중" \
  env -u project_root PATH="$RT_ROOT/rd-workflow/scripts:$PATH" bash -c "cd '$RT_OUT' && rd task status"

# (5) 마커 없는 배치 = 멈춤 + 파일 0개 생성 (AC 17)
RT_BAD="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$RT_BAD" && -d "$RT_BAD" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
rt_make_bare "$RT_BAD"
rt_bad_out="$(env -u project_root bash "$RT_BAD/rd-workflow/scripts/rd" task status 2>&1)"; rt_bad_rc=$?
if [[ "$rt_bad_rc" == "0" ]]; then
  echo "FAIL: root: 마커 없는 배치가 성공했다"; FAIL=1
elif ! printf '%s' "$rt_bad_out" | grep -q "프로젝트 루트"; then
  echo "FAIL: root: 마커 없는 배치 메시지에 루트 미확정 사유가 없다 ('$rt_bad_out')"; FAIL=1
elif [[ -n "$(find "$RT_BAD" -name task-state -type f)" ]]; then
  echo "FAIL: root: 마커 없는 배치가 상태 파일을 만들었다"; FAIL=1
else
  echo "ok: root: 마커 없는 배치는 멈추고 파일을 만들지 않는다"
fi

# (6) 조상 경로 심볼릭 링크는 지원 (AC 18)
RT_LINKBASE="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$RT_LINKBASE" && -d "$RT_LINKBASE" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
ln -s "$RT_ROOT" "$RT_LINKBASE/linked"
t "root: 조상 경로 링크 경유가 동작한다" 0 "구현 중" \
  env -u project_root bash "$RT_LINKBASE/linked/rd-workflow/scripts/rd" task status

# (6-1) 실행 파일 자체가 링크 = 비지원, 명시적 오류 + 파일 0개 (AC 18)
# 링크를 마커 밖에 두면 dirname 이 그 위치를 주므로 마커를 잃는다.
RT_EXECLINK="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$RT_EXECLINK" && -d "$RT_EXECLINK" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
ln -s "$RT_RD" "$RT_EXECLINK/rd-link"
rt_el_out="$(env -u project_root bash "$RT_EXECLINK/rd-link" task status 2>&1)"; rt_el_rc=$?
if [[ "$rt_el_rc" == "0" ]]; then
  echo "FAIL: root: 실행 파일 링크 경유가 성공했다 (비지원이어야 함)"; FAIL=1
elif ! printf '%s' "$rt_el_out" | grep -q "프로젝트 루트"; then
  echo "FAIL: root: 실행 파일 링크 오류에 루트 미확정 사유가 없다 ('$rt_el_out')"; FAIL=1
elif [[ -n "$(find "$RT_EXECLINK" -name task-state -type f 2>/dev/null)" ]]; then
  echo "FAIL: root: 실행 파일 링크 경유가 상태 파일을 만들었다"; FAIL=1
else
  echo "ok: root: 실행 파일 링크는 명시적 오류로 멈추고 파일을 만들지 않는다"
fi

# (7) 공백 포함 경로 (AC 18)
RT_SP_BASE="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$RT_SP_BASE" && -d "$RT_SP_BASE" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
RT_SP="$RT_SP_BASE/has space"
mkdir -p "$RT_SP"
cp -R "$RT_ROOT/." "$RT_SP/"
t "root: 공백 포함 경로에서 동작한다" 0 "구현 중" \
  env -u project_root bash "$RT_SP/rd-workflow/scripts/rd" task status

rm -rf "$RT_ROOT" "$RT_OUT" "$RT_BAD" "$RT_LINKBASE" "$RT_EXECLINK" "${RT_SP%/*}"

# --- set-title (AC 8~12) ---
ST_ROOT="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$ST_ROOT" && -d "$ST_ROOT" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mkdir -p "$ST_ROOT/rd-workflow-workspace/.lifecycle"
mk_task_file "$ST_ROOT" "대기 중" "-"
st_rd() { env project_root="$ST_ROOT" bash "$RD" "$@"; }
st_state() { awk -F= '$1=="short-title"{print $2}' "$ST_ROOT/rd-workflow-workspace/.lifecycle/task-state"; }
st_mirror() { awk '/^## Short Title/{f=1;next} f&&NF{print;exit}' "$ST_ROOT/CURRENT_TASK.md"; }

# (1) sentinel 에서 기록 성공 + 미러 갱신 (AC 8)
t "set-title: sentinel 에서 기록한다" 0 "-" st_rd task set-title my-task
[[ "$(st_state)" == "my-task" ]] && echo "ok: set-title: task-state 기록" || { echo "FAIL: set-title: task-state='$(st_state)'"; FAIL=1; }
[[ "$(st_mirror)" == "my-task" ]] && echo "ok: set-title: 미러 갱신" || { echo "FAIL: set-title: 미러='$(st_mirror)'"; FAIL=1; }

# (2) 동일 값 재실행 = 멱등 성공 + 미러 복구 (AC 11)
# sed -i.bak + rm 은 BSD(macOS)·GNU 양립 형태다. 이 저장소의 test_defect_reports.sh 가
# 쓰는 관례와 같다. `sed -i 's/../../' f` 는 macOS 에서 실패한다.
sed -i.bak 's/^my-task$/drifted/' "$ST_ROOT/CURRENT_TASK.md"; rm -f "$ST_ROOT/CURRENT_TASK.md.bak"
t "set-title: 동일 값 재실행이 성공한다" 0 "-" st_rd task set-title my-task
[[ "$(st_mirror)" == "my-task" ]] && echo "ok: set-title: 동일 값 재실행이 미러를 복구한다" || { echo "FAIL: set-title: 미러 미복구='$(st_mirror)'"; FAIL=1; }

# (3) 다른 값은 거부 + 현재 값·복구 방법 노출 (AC 9·12)
st_out="$(st_rd task set-title other-task 2>&1)"; st_rc=$?
[[ "$st_rc" == "2" ]] && echo "ok: set-title: 다른 값 거부(exit 2)" || { echo "FAIL: set-title: 거부 exit=$st_rc"; FAIL=1; }
printf '%s' "$st_out" | grep -q "my-task" && echo "ok: set-title: 메시지에 현재 값" || { echo "FAIL: set-title: 메시지에 현재 값 없음"; FAIL=1; }
printf '%s' "$st_out" | grep -q -- "--force" && echo "ok: set-title: 메시지에 복구 방법" || { echo "FAIL: set-title: 메시지에 --force 없음"; FAIL=1; }
[[ "$(st_state)" == "my-task" ]] && echo "ok: set-title: 거부 시 값 미변경" || { echo "FAIL: set-title: 거부인데 값이 바뀜"; FAIL=1; }

# (4) --force 로 덮기 (AC 9)
t "set-title: --force 로 덮는다" 0 "-" st_rd task set-title other-task --force
[[ "$(st_state)" == "other-task" ]] && echo "ok: set-title: force 덮기" || { echo "FAIL: set-title: force 후 '$(st_state)'"; FAIL=1; }

# (5) 값 계약 위반 (AC 10)
t "set-title: 빈 값 거부" 1 "-" st_rd task set-title ""
# '-' 는 더 이상 무조건 거부가 아니다 — change spec D5(§2.6)로 reset 경로가 됐다.
# 조건부 허용/거부는 아래 "set-title reset" 전용 섹션에서 검증한다.
t "set-title: 비-ASCII 거부" 1 "-" st_rd task set-title 한글제목
t "set-title: 인자 누락은 usage" 1 "-" st_rd task set-title
t "set-title: 잉여 인자는 usage" 1 "-" st_rd task set-title a b c
# slug 자리의 option token — 이 케이스가 없으면 val='--force' 가 'force' 로 정규화되어
# 실제 제목으로 기록된다
t "set-title: slug 없이 --force 만 주면 usage" 1 "-" st_rd task set-title --force
t "set-title: slug 자리의 알 수 없는 옵션은 usage" 1 "-" st_rd task set-title --nope x
# 이 블록 진입 시점의 값은 (4) 가 --force 로 기록한 other-task 다. 거부 케이스는
# 어느 것도 값을 바꾸지 않아야 한다.
[[ "$(st_state)" == "other-task" ]] && echo "ok: set-title: 거부 케이스가 값을 바꾸지 않았다" \
  || { echo "FAIL: set-title: 거부 케이스가 값을 바꿨다 ('$(st_state)')"; FAIL=1; }
# 개행 포함 입력 거부 (AC 10, D3 값 검증) — state_write_fields 의 개행 금지 계약보다
# 앞에서 걸러야 오류 메시지가 사용자 입력을 지목한다
t "set-title: 개행 포함 거부" 1 "-" st_rd task set-title "$(printf 'a\nb')"
# 정규화 후 빈 값이 되는 입력 — normalize_slug 가 거부하는 계약을 명시적으로 고정한다
t "set-title: 정규화 후 빈 값이 되는 입력 거부" 1 "-" st_rd task set-title "---"

# (6) usage 에 복구 전용 표기 (AC 12)
printf '%s' "$(st_rd task set-title 2>&1)" | grep -q "복구 전용" \
  && echo "ok: set-title: usage 에 복구 전용 표기" || { echo "FAIL: set-title: usage 에 복구 전용 표기 없음"; FAIL=1; }

# (7) 정규화 적용 (AC 10)
mk_task_file "$ST_ROOT" "대기 중" "-"
printf 'schema=1\nshort-title=-\nstatus=대기 중\n' > "$ST_ROOT/rd-workflow-workspace/.lifecycle/task-state"
t "set-title: 대문자·공백을 정규화한다" 0 "-" st_rd task set-title "My Task"
[[ "$(st_state)" == "my-task" ]] && echo "ok: set-title: 정규화" || { echo "FAIL: set-title: 정규화 결과 '$(st_state)'"; FAIL=1; }

# (8) 미러에 '## Short Title' 섹션이 없으면 **아무것도 쓰지 않고** 실패한다
#
# 종전에는 `_task_section_write` 가 섹션을 못 찾아도 입력을 그대로 복사하고 0 을 반환해,
# CLI 가 "기록 성공" 을 보고하면서 미러는 계속 부재했다. 게다가 task-state 는 이미
# 갱신된 뒤였으므로 partial state write 였다. 그래서 "실패한다" 만이 아니라
# **"권위도 바뀌지 않았다"** 를 함께 단언한다.
ST_NOSEC="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$ST_NOSEC" && -d "$ST_NOSEC" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mkdir -p "$ST_NOSEC/rd-workflow-workspace/.lifecycle"
printf '# Current Task\n\n## Task\ntest\n\n## Status\n대기 중\n' > "$ST_NOSEC/CURRENT_TASK.md"
printf 'schema=1\nshort-title=-\nstatus=대기 중\n' \
  > "$ST_NOSEC/rd-workflow-workspace/.lifecycle/task-state"
ns_state() { awk -F= '$1=="short-title"{print $2}' "$ST_NOSEC/rd-workflow-workspace/.lifecycle/task-state"; }
NS_FILE_BEFORE="$(cat "$ST_NOSEC/CURRENT_TASK.md")"
ns_out="$(env project_root="$ST_NOSEC" bash "$RD" task set-title my-task 2>&1)"; ns_rc=$?
[[ "$ns_rc" != "0" ]] && echo "ok: set-title: 섹션 부재는 실패한다 (exit $ns_rc)" \
  || { echo "FAIL: set-title: 섹션 부재인데 성공했다"; FAIL=1; }
[[ "$(ns_state)" == "-" ]] && echo "ok: set-title: 섹션 부재 시 task-state 불변" \
  || { echo "FAIL: set-title: 섹션 부재인데 task-state 를 썼다 ('$(ns_state)')"; FAIL=1; }
[[ "$(cat "$ST_NOSEC/CURRENT_TASK.md")" == "$NS_FILE_BEFORE" ]] \
  && echo "ok: set-title: 섹션 부재 시 미러 byte 불변" \
  || { echo "FAIL: set-title: 섹션 부재인데 미러를 고쳤다"; FAIL=1; }
printf '%s' "$ns_out" | grep -q "Short Title" \
  && echo "ok: set-title: 섹션 부재 사유를 사용자에게 알린다" \
  || { echo "FAIL: set-title: 섹션 부재 메시지가 사유를 지목하지 않는다 ('$ns_out')"; FAIL=1; }
rm -rf "$ST_NOSEC"

# --- set-title reset ('-') — change spec §2.6 (D5), plan T2 테스트 ⑤·⑨ ---
#
# 허용: Status == 대기 중 AND fr-branch 비활성(§2.2) → short-title·source-fr 을 함께
# sentinel 로 되돌린다(미러 포함). 거부: 그 외 — 어떤 상태도 바꾸지 않는다.
RST_ROOT="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$RST_ROOT" && -d "$RST_ROOT" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mk_fr_items "$RST_ROOT" || { echo "test_task_cli.sh: FR items 픽스처 생성 실패(RST_ROOT)" >&2; exit 1; }
mkdir -p "$RST_ROOT/rd-workflow-workspace/.lifecycle"
rst_rd() { env project_root="$RST_ROOT" bash "$RD" "$@"; }
rst_state() { awk -F= '$1=="short-title"{print $2}' "$RST_ROOT/rd-workflow-workspace/.lifecycle/task-state"; }
rst_sfr() { awk -F= '$1=="source-fr"{print $2}' "$RST_ROOT/rd-workflow-workspace/.lifecycle/task-state"; }
rst_mirror_title() { awk '/^## Short Title/{f=1;next} f&&NF{print;exit}' "$RST_ROOT/CURRENT_TASK.md"; }
rst_mirror_sfr() { awk '$0=="## Source FR"{f=1;next} f && /^[^#]/{print;exit}' "$RST_ROOT/CURRENT_TASK.md"; }

# 허용 케이스: Status=대기 중 + fr-branch=null(비활성)
mk_task_file "$RST_ROOT" "대기 중" "reset-ok"
rst_rd task set-source-fr "$SRC_OK" >/dev/null 2>&1
t "set-title reset: 허용 조건에서 성공" 0 "-" rst_rd task set-title -
[[ "$(rst_state)" == "-" ]] && echo "ok: reset 허용 — short-title sentinel" || { echo "FAIL: reset 허용 short-title='$(rst_state)'"; FAIL=1; }
[[ "$(rst_sfr)" == "-" ]] && echo "ok: reset 허용 — source-fr sentinel" || { echo "FAIL: reset 허용 source-fr='$(rst_sfr)'"; FAIL=1; }
[[ "$(rst_mirror_title)" == "-" ]] && echo "ok: reset 허용 — 미러 short title sentinel" || { echo "FAIL: reset 허용 미러 title='$(rst_mirror_title)'"; FAIL=1; }
[[ "$(rst_mirror_sfr)" == "-" ]] && echo "ok: reset 허용 — 미러 source fr sentinel" || { echo "FAIL: reset 허용 미러 sfr='$(rst_mirror_sfr)'"; FAIL=1; }

# 거부 케이스: Status != 대기 중 (구현 중) — 상태 무변경
mk_task_file "$RST_ROOT" "구현 중" "busy-task"
rst_rd task set-source-fr "$SRC_OK" >/dev/null 2>&1
rst_out="$(rst_rd task set-title - 2>&1)"; rst_rc=$?
[[ "$rst_rc" != "0" ]] && echo "ok: reset 거부 — Status!=대기 중" || { echo "FAIL: reset 이 Status=구현 중 에서도 통과했다"; FAIL=1; }
[[ "$(rst_state)" == "busy-task" ]] && echo "ok: reset 거부 — short-title 불변" || { echo "FAIL: reset 거부인데 short-title 바뀜 ('$(rst_state)')"; FAIL=1; }
[[ "$(rst_sfr)" == "$SRC_OK" ]] && echo "ok: reset 거부 — source-fr 불변" || { echo "FAIL: reset 거부인데 source-fr 바뀜 ('$(rst_sfr)')"; FAIL=1; }

# reset 은 --force 를 지원하지 않는다 (허용 조건이어도 --force 동반은 거부)
mk_task_file "$RST_ROOT" "대기 중" "reset-force-test"
rst_out_force="$(rst_rd task set-title - --force 2>&1)"; rst_rc_force=$?
[[ "$rst_rc_force" != "0" ]] && echo "ok: reset + --force 는 거부된다" || { echo "FAIL: reset+--force 가 통과했다"; FAIL=1; }
[[ "$(rst_state)" == "reset-force-test" ]] && echo "ok: reset+--force 거부 — 상태 불변" || { echo "FAIL: reset+--force 거부인데 상태 바뀜 ('$(rst_state)')"; FAIL=1; }

# 거부 케이스: Status=대기 중 이지만 fr-branch 활성(ref 실재) — 제목 불일치(rename) 겸용
# (테스트 ⑨) — 실제 git 저장소가 있어야 show-ref 판정이 의미를 가진다.
RST_GIT="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$RST_GIT" && -d "$RST_GIT" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mk_fr_items "$RST_GIT" || { echo "test_task_cli.sh: FR items 픽스처 생성 실패(RST_GIT)" >&2; exit 1; }
( cd "$RST_GIT" && git init -q . && git commit --allow-empty -qm init -q && git branch fr/rename-live )
mkdir -p "$RST_GIT/rd-workflow-workspace/.lifecycle"
mk_task_file "$RST_GIT" "대기 중" "old-title"
cat > "$RST_GIT/rd-workflow-workspace/.lifecycle/task-state" <<TSEOF
schema=1
short-title=old-title
status=대기 중
fr-branch=fr/rename-live
worktree-path=null
source-fr=$SRC_OK
TSEOF
rgit_rd() { env project_root="$RST_GIT" bash "$RD" "$@"; }
rgit_state() { awk -F= '$1=="short-title"{print $2}' "$RST_GIT/rd-workflow-workspace/.lifecycle/task-state"; }
rgit_sfr() { awk -F= '$1=="source-fr"{print $2}' "$RST_GIT/rd-workflow-workspace/.lifecycle/task-state"; }
rgit_fb() { awk -F= '$1=="fr-branch"{print $2}' "$RST_GIT/rd-workflow-workspace/.lifecycle/task-state"; }

# 무관 후보(브랜치 slug 'rename-live' 와 다른 candidate) guard → block-active, 3필드 보존
rgit_guard_out="$(rgit_rd task guard --candidate unrelated-fr --mode intake 2>/dev/null)"; rgit_guard_rc=$?
rgit_guard_d="$(printf '%s\n' "$rgit_guard_out" | awk -F= '$1=="decision"{print $2}')"
[[ "$rgit_guard_rc" == "2" && "$rgit_guard_d" == "block-active" ]] \
  && echo "ok: 대기 중+ref 실재+제목 불일치 → 무관 후보 block-active" \
  || { echo "FAIL: 무관 후보 rc=$rgit_guard_rc d=$rgit_guard_d"; FAIL=1; }
[[ "$(rgit_state)" == "old-title" && "$(rgit_sfr)" == "$SRC_OK" && "$(rgit_fb)" == "fr/rename-live" ]] \
  && echo "ok: block-active 후 3필드(short-title·source-fr·fr-branch) 보존" \
  || { echo "FAIL: block-active 후 필드 변경 (title=$(rgit_state) sfr=$(rgit_sfr) fb=$(rgit_fb))"; FAIL=1; }

# reset 거부 — fr-branch 활성(ref 실재)
rgit_rst_out="$(rgit_rd task set-title - 2>&1)"; rgit_rst_rc=$?
[[ "$rgit_rst_rc" != "0" ]] && echo "ok: reset 거부 — fr-branch 활성(ref 실재)" || { echo "FAIL: reset 이 fr-branch 활성에서도 통과했다"; FAIL=1; }
[[ "$(rgit_state)" == "old-title" && "$(rgit_sfr)" == "$SRC_OK" && "$(rgit_fb)" == "fr/rename-live" ]] \
  && echo "ok: reset 거부 후 3필드 보존" \
  || { echo "FAIL: reset 거부인데 필드 변경 (title=$(rgit_state) sfr=$(rgit_sfr) fb=$(rgit_fb))"; FAIL=1; }

# archive 직후(ref 부재)에도 fr-branch 값은 남을 수 있다 — 그때는 비활성으로 판정해
# rebind 가 여전히 동작해야 한다 (기존 동작 회귀 방지, 테스트 ②)
cat > "$RST_GIT/rd-workflow-workspace/.lifecycle/task-state" <<TSEOF2
schema=1
short-title=stale-after-archive
status=대기 중
fr-branch=fr/deleted-branch
worktree-path=null
source-fr=-
TSEOF2
rgit_rebind_out="$(rgit_rd task guard --candidate fresh-task --mode intake 2>/dev/null)"; rgit_rebind_rc=$?
rgit_rebind_d="$(printf '%s\n' "$rgit_rebind_out" | awk -F= '$1=="decision"{print $2}')"
[[ "$rgit_rebind_rc" == "0" && "$rgit_rebind_d" == "rebind" ]] \
  && echo "ok: archive 직후(ref 부재) → 여전히 rebind" \
  || { echo "FAIL: archive 직후 rebind 기대 rc=$rgit_rebind_rc d=$rgit_rebind_d"; FAIL=1; }
rm -rf "$RST_GIT"

# --- set-status 도 같은 계약이다 — 미러에 '## Status' 가 없으면 **권위도 쓰지 않는다**
#
# `_task_section_write` 가 섹션 부재를 실패로 바꾼 뒤부터, 선검사가 없으면 task-state 는
# 새 값이고 미러는 그대로인 부분 갱신이 남는다. `task_read_status` 로는 못 잡는다 —
# `get_task_status` 는 task-state 가 있으면 그것만 읽어 미러의 섹션 부재를 보지 못한다.
ST_NOST="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$ST_NOST" && -d "$ST_NOST" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mkdir -p "$ST_NOST/rd-workflow-workspace/.lifecycle"
printf '# Current Task\n\n## Task\ntest\n\n## Short Title\nx\n' > "$ST_NOST/CURRENT_TASK.md"
printf 'schema=1\nshort-title=x\nstatus=대기 중\n' \
  > "$ST_NOST/rd-workflow-workspace/.lifecycle/task-state"
nst_state() { awk -F= '$1=="status"{sub(/^[^=]+=/,"");print;exit}' \
  "$ST_NOST/rd-workflow-workspace/.lifecycle/task-state"; }
NST_FILE_BEFORE="$(cat "$ST_NOST/CURRENT_TASK.md")"
nst_out="$(env project_root="$ST_NOST" bash "$RD" task set-status "spec/plan 작성 중" 2>&1)"; nst_rc=$?
[[ "$nst_rc" != "0" ]] && echo "ok: set-status: Status 섹션 부재는 실패한다 (exit $nst_rc)" \
  || { echo "FAIL: set-status: Status 섹션 부재인데 성공했다"; FAIL=1; }
[[ "$(nst_state)" == "대기 중" ]] && echo "ok: set-status: 섹션 부재 시 권위 불변 (부분 갱신 없음)" \
  || { echo "FAIL: set-status: 섹션 부재인데 권위를 썼다 ('$(nst_state)')"; FAIL=1; }
[[ "$(cat "$ST_NOST/CURRENT_TASK.md")" == "$NST_FILE_BEFORE" ]] \
  && echo "ok: set-status: 섹션 부재 시 미러 byte 불변" \
  || { echo "FAIL: set-status: 섹션 부재인데 미러를 고쳤다"; FAIL=1; }
printf '%s' "$nst_out" | grep -q "Status" \
  && echo "ok: set-status: 섹션 부재 사유를 사용자에게 알린다" \
  || { echo "FAIL: set-status: 섹션 부재 메시지가 사유를 지목하지 않는다 ('$nst_out')"; FAIL=1; }
rm -rf "$ST_NOST"

rm -rf "$ST_ROOT"

# --- promote 호출 인자 정적 점검 (AC 7) ---
# 임시 루트를 인자로 주므로 실제 저장소를 건드리지 않는다.
CK="$SCRIPT_DIR/check_promote_call_args.sh"
CK_ROOT="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$CK_ROOT" && -d "$CK_ROOT" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mkdir -p "$CK_ROOT/rd-workflow/docs" "$CK_ROOT/rd-workflow-workspace/plans"

# (1) 인자 있는 단일 줄 호출 = 통과
printf 'bash rd-workflow/scripts/lifecycle/promote.sh --short-title x --size large\n' \
  > "$CK_ROOT/rd-workflow/docs/ok.md"
bash "$CK" "$CK_ROOT" >/dev/null 2>&1 && echo "ok: check: 인자 있는 호출은 통과" \
  || { echo "FAIL: check: 인자 있는 호출을 위반으로 봤다"; FAIL=1; }

# (2) 멀티라인 호출 = 통과 (README 용법 블록 형태 — 오탐 회귀)
printf 'bash rd-workflow/scripts/lifecycle/promote.sh \\\n  [--short-title <slug>] \\\n  (--size large|small) \\\n  [--no-worktree]\n' \
  > "$CK_ROOT/rd-workflow/docs/multiline.md"
bash "$CK" "$CK_ROOT" >/dev/null 2>&1 && echo "ok: check: 멀티라인 호출을 오탐하지 않는다" \
  || { echo "FAIL: check: 멀티라인 호출을 위반으로 오탐했다"; FAIL=1; }

# (3) usage 문자열 = 대상 아님
printf 'echo "usage: promote.sh --short-title <slug>"\n' > "$CK_ROOT/rd-workflow/docs/usage.sh"
bash "$CK" "$CK_ROOT" >/dev/null 2>&1 && echo "ok: check: usage 문자열은 대상이 아니다" \
  || { echo "FAIL: check: usage 문자열을 위반으로 봤다"; FAIL=1; }

# (4) 이력(rd-workflow-workspace/)은 제외
printf 'bash rd-workflow/scripts/lifecycle/promote.sh --short-title old\n' \
  > "$CK_ROOT/rd-workflow-workspace/plans/past.md"
bash "$CK" "$CK_ROOT" >/dev/null 2>&1 && echo "ok: check: 이력 자료는 점검 대상이 아니다" \
  || { echo "FAIL: check: 이력 자료를 점검했다"; FAIL=1; }

# (5) 위반은 실제로 잡는다 — 이 케이스가 실패하면 검사가 아무것도 보지 않는 것이다
printf 'bash rd-workflow/scripts/lifecycle/promote.sh --short-title x --no-worktree\n' \
  > "$CK_ROOT/rd-workflow/docs/bad.md"
ck_out="$(bash "$CK" "$CK_ROOT" 2>&1)"; ck_rc=$?
# exit 1 이어야 한다. 0 은 못 잡은 것이고 2 는 점검 자체가 성립하지 않은 것이므로
# 둘 다 "위반을 잡았다" 의 증거가 아니다.
if [[ "$ck_rc" != "1" ]]; then
  echo "FAIL: check: 위반 검출 exit=$ck_rc (1 이어야 한다)"; FAIL=1
elif ! printf '%s' "$ck_out" | grep -q "bad.md"; then
  echo "FAIL: check: 위반 목록에 파일명이 없다 ('$ck_out')"; FAIL=1
else
  echo "ok: check: 위반을 잡고 파일명을 보고한다"
fi

# (6) 위반을 고치면 다시 통과
printf 'bash rd-workflow/scripts/lifecycle/promote.sh --short-title x --no-worktree --size small\n' \
  > "$CK_ROOT/rd-workflow/docs/bad.md"
bash "$CK" "$CK_ROOT" >/dev/null 2>&1 && echo "ok: check: 고친 뒤 통과" \
  || { echo "FAIL: check: 고쳤는데 여전히 위반"; FAIL=1; }

# (7) 없는 root 는 실패한다 — fail-open 회귀
# 이 케이스가 없으면 경로 오타가 "위반 0건 통과" 로 보여 게이트가 조용히 죽는다.
bash "$CK" "$CK_ROOT/does-not-exist-$$" >/dev/null 2>&1; ck_rc=$?
[[ "$ck_rc" == "2" ]] && echo "ok: check: 없는 root 는 exit 2" \
  || { echo "FAIL: check: 없는 root 를 exit $ck_rc 로 처리했다"; FAIL=1; }

# (8) 점검 대상이 하나도 없으면 실패한다
CK_EMPTY="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$CK_EMPTY" && -d "$CK_EMPTY" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mkdir -p "$CK_EMPTY/unrelated"
printf 'bash rd-workflow/scripts/lifecycle/promote.sh --short-title x\n' > "$CK_EMPTY/unrelated/x.md"
bash "$CK" "$CK_EMPTY" >/dev/null 2>&1; ck_rc=$?
[[ "$ck_rc" == "2" ]] && echo "ok: check: 점검 대상 0개는 exit 2" \
  || { echo "FAIL: check: 점검 대상이 없는데 exit $ck_rc"; FAIL=1; }
rm -rf "$CK_EMPTY"

# (9) 테스트 스크립트는 대상이 아니다 — 의도적 위반 fixture 를 만드는 것이 그 일이다.
# 이 케이스가 없으면 제외 규칙이 조용히 넓어지거나(다른 .sh 도 빠짐) 사라진다(회귀
# fixture 에 --size 를 넣게 되어 (5)(8) 이 검증력을 잃음).
printf 'bash rd-workflow/scripts/lifecycle/promote.sh --short-title x\n' \
  > "$CK_ROOT/rd-workflow/docs/test_fixture_writer.sh"
bash "$CK" "$CK_ROOT" >/dev/null 2>&1 && echo "ok: check: test_*.sh 는 점검 대상이 아니다" \
  || { echo "FAIL: check: test_*.sh 를 위반으로 봤다"; FAIL=1; }

# (10) 인자 전달 래퍼는 대상이 아니다 — 시작 상태는 호출자가 준다
printf 'run_promote() { bash rd-workflow/scripts/lifecycle/promote.sh "$@"; }\n' \
  > "$CK_ROOT/rd-workflow/docs/wrapper.sh"
bash "$CK" "$CK_ROOT" >/dev/null 2>&1 && echo "ok: check: 인자 전달 래퍼는 대상이 아니다" \
  || { echo "FAIL: check: 인자 전달 래퍼를 위반으로 봤다"; FAIL=1; }

# (11) 점검기 자신은 대상이 아니다 — 패턴 문자열이 자기 검사에 걸리는 순환을 막는다
printf 'case "$l" in *bash*promote.sh*) ;; esac\n' \
  > "$CK_ROOT/rd-workflow/docs/check_promote_call_args.sh"
bash "$CK" "$CK_ROOT" >/dev/null 2>&1 && echo "ok: check: 점검기 자신은 대상이 아니다" \
  || { echo "FAIL: check: 점검기 자신을 위반으로 봤다"; FAIL=1; }

# (12) 제외 규칙이 .md 안내 예시까지 넓어지지 않았음을 재확인한다.
# (9)~(11) 로 제외를 넣은 뒤에도 실제 안내 예시의 위반은 여전히 잡혀야 한다.
printf 'bash rd-workflow/scripts/lifecycle/promote.sh --short-title y\n' \
  > "$CK_ROOT/rd-workflow/docs/still_bad.md"
bash "$CK" "$CK_ROOT" >/dev/null 2>&1; ck_rc=$?
[[ "$ck_rc" == "1" ]] && echo "ok: check: 제외 규칙이 안내 예시 판정을 무력화하지 않았다" \
  || { echo "FAIL: check: 제외 규칙이 안내 예시 위반을 놓쳤다 (exit $ck_rc)"; FAIL=1; }

# (12a) 줄 이음은 파일 경계를 넘지 않는다 — 점검기가 모든 파일을 awk 1회로 읽으므로
# 파일 끝의 `\` 이음이 다음 파일 첫 줄과 합쳐지면 위반이 가려진다(회귀).
# 두 파일 모두 `--size` 줄로 시작하고 인자 없는 이음 호출로 끝난다. find 순서와 상관없이
# 앞 파일의 호출이 뒤 파일 첫 줄과 합쳐지면 한쪽 위반이 사라지므로 두 파일명을 모두 단언한다.
CK_EOF="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$CK_EOF" && -d "$CK_EOF" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mkdir -p "$CK_EOF/rd-workflow/docs"
for _n in eofa eofb; do
  printf -- '--size small\nbash rd-workflow/scripts/lifecycle/promote.sh --short-title %s \\\n' "$_n" \
    > "$CK_EOF/rd-workflow/docs/${_n}.md"
done
ck_out="$(bash "$CK" "$CK_EOF" 2>&1)"; ck_rc=$?
if [[ "$ck_rc" == "1" ]] && printf '%s' "$ck_out" | grep -q "eofa.md" \
   && printf '%s' "$ck_out" | grep -q "eofb.md"; then
  echo "ok: check: 파일 끝 줄 이음이 다음 파일로 넘어가지 않는다"
else
  echo "FAIL: check: 파일 끝 줄 이음이 다음 파일과 합쳐졌다 (exit $ck_rc, '$ck_out')"; FAIL=1
fi
rm -rf "$CK_EOF"

# (12b) 설명 문장 속 promote.sh 언급은 실행 예시가 아니다 — 오탐 회귀.
# 앞의 resume_candidates.sh 실행과 뒤의 설명 문장 `promote.sh` 가 한 줄에 있어도 걸리면 안 된다.
# (12) 가 남긴 still_bad.md 때문에 CK_ROOT 는 exit 1 이므로 별도 임시 root 를 쓴다.
CK_PROSE="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$CK_PROSE" && -d "$CK_PROSE" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mkdir -p "$CK_PROSE/rd-workflow/docs"
printf '%s\n' '1. `bash rd-workflow/scripts/resume_candidates.sh` 를 실행한다. `promote.sh` 는 작업 상태를 쓴다' \
  > "$CK_PROSE/rd-workflow/docs/prose.md"
bash "$CK" "$CK_PROSE" >/dev/null 2>&1 && echo "ok: check: 설명 문장 속 promote.sh 언급을 오탐하지 않는다" \
  || { echo "FAIL: check: 설명 문장 속 promote.sh 언급을 위반으로 오탐했다"; FAIL=1; }
rm -rf "$CK_PROSE"

# (13) 파일을 읽지 못하면 exit 2 다 — "위반 0건" 으로 소실되지 않는다
#
# `find` 가 이름은 찾았지만 `awk` 가 읽지 못하는 상황을 만든다. 종전에는 awk 종료 상태를
# 검사하지 않아 `joined` 가 비고 pipeline 이 0 으로 끝나서, 검사하지 못한 파일이
# 깨끗한 것으로 처리됐다 — "점검 자체 실패는 exit 2" 계약과 어긋난다.
# root 를 깨끗한 상태로 두고 읽기 불가 파일 하나만 넣어, exit 2 가 이 파일 때문임을 고립한다.
CK_UNREAD="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$CK_UNREAD" && -d "$CK_UNREAD" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mkdir -p "$CK_UNREAD/rd-workflow/docs"
printf 'bash rd-workflow/scripts/lifecycle/promote.sh --short-title x --size large\n' \
  > "$CK_UNREAD/rd-workflow/docs/unreadable.md"
chmod 000 "$CK_UNREAD/rd-workflow/docs/unreadable.md"
if [[ -r "$CK_UNREAD/rd-workflow/docs/unreadable.md" ]]; then
  # root 권한 등으로 chmod 가 무력한 환경 — 이 케이스는 성립하지 않으므로 건너뛴다.
  echo "ok: check: 읽기 실패 케이스 건너뜀 (이 환경에서는 chmod 000 이 읽기를 막지 못함)"
else
  bash "$CK" "$CK_UNREAD" >/dev/null 2>&1; ck_rc=$?
  [[ "$ck_rc" == "2" ]] && echo "ok: check: 읽지 못한 파일은 exit 2 (깨끗함으로 소실 안 됨)" \
    || { echo "FAIL: check: 읽기 실패를 exit $ck_rc 로 처리했다 (2 여야 한다)"; FAIL=1; }
fi
chmod 644 "$CK_UNREAD/rd-workflow/docs/unreadable.md" 2>/dev/null || true
rm -rf "$CK_UNREAD"

rm -rf "$CK_ROOT"

# --- autopilot 승격 명령 계약 정적 점검 ---
#
# 판정 로직을 스크립트로 분리한 이유가 바로 이 회귀다 — 실제 SKILL.md 를 오염시켜
# 확인하면 같은 작업의 다른 변경과 로컬 변경을 함께 날린다. fixture 로 시험한다.
AP="$SCRIPT_DIR/check_autopilot_promote_contract.sh"
AP_DIR="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$AP_DIR" && -d "$AP_DIR" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
ap_write() { # ap_write <파일> — 계약을 만족하는 최소 SKILL.md
  cat > "$1" <<'APEOF'
### 1. 작업 선택

- 목록을 보여주고 사용자가 선택한다
- **선택한 항목의 상세 파일 경로를 기억한다.** 이 값이 §3 승격의 `--source-fr` 인자이고,
  이 단계가 유일한 producer 다.
- **다음은 §3 승격이다** (아래 REQUEST.md 생성보다 **앞**).
- §3 승격 완료 후 REQUEST.md 를 생성한다.

### 3. fr 브랜치 승격 (promote)

- 호출한다:
  모드 A (큰 작업):
  ```bash
  bash rd-workflow/scripts/lifecycle/promote.sh --short-title <slug> --size large \
    --source-fr rd-workflow-workspace/backlog/items/<선택한-항목>.md
  ```
  모드 B (작은 작업):
  ```bash
  bash rd-workflow/scripts/lifecycle/promote.sh --short-title <slug> --size small \
    --source-fr rd-workflow-workspace/backlog/items/<선택한-항목>.md
  ```
APEOF
}

# (1) 계약을 만족하는 문서는 통과
ap_write "$AP_DIR/ok.md"
bash "$AP" "$AP_DIR/ok.md" >/dev/null 2>&1 \
  && echo "ok: ap: 계약을 만족하는 문서는 통과" \
  || { echo "FAIL: ap: 정상 문서를 위반으로 봤다 ($(bash "$AP" "$AP_DIR/ok.md" 2>&1))"; FAIL=1; }

# (2) 모드 B 도 large — 이번 리뷰에서 실제로 발견된 오용
ap_write "$AP_DIR/b_large.md"
sed -i.bak 's/--size small/--size large/' "$AP_DIR/b_large.md"; rm -f "$AP_DIR/b_large.md.bak"
bash "$AP" "$AP_DIR/b_large.md" >/dev/null 2>&1; ap_rc=$?
[[ "$ap_rc" == "1" ]] && echo "ok: ap: 모드 B 의 large 오용을 잡는다" \
  || { echo "FAIL: ap: 모드 B large 오용에서 exit $ap_rc (1 이어야 한다)"; FAIL=1; }

# (3) A/B 의 size 를 서로 바꿈 — 전역 존재 검사로는 통과해 버리는 오용
ap_write "$AP_DIR/swap.md"
sed -i.bak 's/--size large/--size SWAP/; s/--size small/--size large/; s/--size SWAP/--size small/' \
  "$AP_DIR/swap.md"; rm -f "$AP_DIR/swap.md.bak"
bash "$AP" "$AP_DIR/swap.md" >/dev/null 2>&1; ap_rc=$?
[[ "$ap_rc" == "1" ]] && echo "ok: ap: A/B size 교차를 잡는다" \
  || { echo "FAIL: ap: A/B size 교차에서 exit $ap_rc (1 이어야 한다)"; FAIL=1; }

# (4) --source-fr 삭제 — continuation(`\`) 이 남아 있어 한 줄 grep 으로는 못 잡는 오용
ap_write "$AP_DIR/no_sfr.md"
sed -i.bak '/--source-fr rd-workflow-workspace/d' "$AP_DIR/no_sfr.md"; rm -f "$AP_DIR/no_sfr.md.bak"
bash "$AP" "$AP_DIR/no_sfr.md" >/dev/null 2>&1; ap_rc=$?
[[ "$ap_rc" == "1" ]] && echo "ok: ap: --source-fr 누락을 잡는다 (논리 줄 판정)" \
  || { echo "FAIL: ap: --source-fr 누락에서 exit $ap_rc (1 이어야 한다)"; FAIL=1; }

# (5) 블록을 하나로 병합 — 모드 라벨과 한쪽 명령을 없앤 형태
ap_write "$AP_DIR/merged.md"
awk '!/모드 B \(/ && !/--size small/' "$AP_DIR/merged.md" > "$AP_DIR/merged.tmp" \
  && mv "$AP_DIR/merged.tmp" "$AP_DIR/merged.md"
bash "$AP" "$AP_DIR/merged.md" >/dev/null 2>&1; ap_rc=$?
[[ "$ap_rc" == "1" ]] && echo "ok: ap: 블록 병합을 잡는다" \
  || { echo "FAIL: ap: 블록 병합에서 exit $ap_rc (1 이어야 한다)"; FAIL=1; }

# (6) §1 의 producer 서술 제거
ap_write "$AP_DIR/no_producer.md"
sed -i.bak '/유일한 producer/d' "$AP_DIR/no_producer.md"; rm -f "$AP_DIR/no_producer.md.bak"
bash "$AP" "$AP_DIR/no_producer.md" >/dev/null 2>&1; ap_rc=$?
[[ "$ap_rc" == "1" ]] && echo "ok: ap: §1 producer 서술 제거를 잡는다" \
  || { echo "FAIL: ap: §1 producer 제거에서 exit $ap_rc (1 이어야 한다)"; FAIL=1; }

# (7) §1 의 **순서 관계** 서술 제거 — '§3' 과 '앞' 이 한 줄에 함께 있어야 한다.
#     토큰을 따로 세면 두 단어가 무관한 문장에 흩어져 있어도 통과한다.
ap_write "$AP_DIR/no_order.md"
sed -i.bak 's/- \*\*다음은 §3 승격이다\*\* (아래 REQUEST.md 생성보다 \*\*앞\*\*)./- 다음 단계로 넘어간다./' \
  "$AP_DIR/no_order.md"; rm -f "$AP_DIR/no_order.md.bak"
bash "$AP" "$AP_DIR/no_order.md" >/dev/null 2>&1; ap_rc=$?
[[ "$ap_rc" == "1" ]] && echo "ok: ap: §1 순서 관계 서술 제거를 잡는다" \
  || { echo "FAIL: ap: §1 순서 관계 제거에서 exit $ap_rc (1 이어야 한다)"; FAIL=1; }

# (8) 값 prefix 통과 차단 — `--size largeish` 는 large 가 아니다
ap_write "$AP_DIR/prefix.md"
sed -i.bak 's/--size large /--size largeish /' "$AP_DIR/prefix.md"; rm -f "$AP_DIR/prefix.md.bak"
bash "$AP" "$AP_DIR/prefix.md" >/dev/null 2>&1; ap_rc=$?
[[ "$ap_rc" == "1" ]] && echo "ok: ap: --size 값 prefix(largeish)를 잡는다" \
  || { echo "FAIL: ap: --size largeish 에서 exit $ap_rc (1 이어야 한다)"; FAIL=1; }

# (9) 한쪽 모드만 --source-fr - 로 바꿈 — CLI 가 허용해 **조용히** FR 연결을 잃는 형태.
#     canonical 예시를 문서 전체에서 한 번만 확인하면 통과해 버린다.
ap_write "$AP_DIR/sfr_dash.md"
awk '{ if ($0 ~ /--source-fr rd-workflow-workspace/ && !seen) { seen=1; print } else if ($0 ~ /--source-fr rd-workflow-workspace/) { sub(/--source-fr rd-workflow-workspace\/backlog\/items\/<선택한-항목>\.md/, "--source-fr -"); print } else print }' \
  "$AP_DIR/sfr_dash.md" > "$AP_DIR/sfr_dash.tmp" && mv "$AP_DIR/sfr_dash.tmp" "$AP_DIR/sfr_dash.md"
bash "$AP" "$AP_DIR/sfr_dash.md" >/dev/null 2>&1; ap_rc=$?
[[ "$ap_rc" == "1" ]] && echo "ok: ap: 한쪽 모드의 --source-fr - 를 잡는다" \
  || { echo "FAIL: ap: 한쪽 --source-fr - 에서 exit $ap_rc (1 이어야 한다)"; FAIL=1; }

# (10) --source-fr 값 누락 (이름만 남김)
ap_write "$AP_DIR/sfr_noval.md"
sed -i.bak 's|--source-fr rd-workflow-workspace/backlog/items/<선택한-항목>.md|--source-fr|' \
  "$AP_DIR/sfr_noval.md"; rm -f "$AP_DIR/sfr_noval.md.bak"
bash "$AP" "$AP_DIR/sfr_noval.md" >/dev/null 2>&1; ap_rc=$?
[[ "$ap_rc" == "1" ]] && echo "ok: ap: --source-fr 값 누락을 잡는다" \
  || { echo "FAIL: ap: --source-fr 값 누락에서 exit $ap_rc (1 이어야 한다)"; FAIL=1; }

# (11a~11d) **같은 옵션 중복** — 파서는 마지막 값을 쓰므로 기대값의 존재만 보면 뚫린다
# 앞뒤 순서를 바꾼 네 형태를 모두 고정한다.
ap_dup() { # ap_dup <이름> <sed 식> <설명>
  ap_write "$AP_DIR/$1.md"
  sed -i.bak "$2" "$AP_DIR/$1.md"; rm -f "$AP_DIR/$1.md.bak"
  bash "$AP" "$AP_DIR/$1.md" >/dev/null 2>&1; local r=$?
  [[ "$r" == "1" ]] && echo "ok: ap: $3 을 잡는다" \
    || { echo "FAIL: ap: $3 에서 exit $r (1 이어야 한다)"; FAIL=1; }
}
ap_dup dup_sb 's/--size small /--size small --size large /' "--size small 뒤 large 중복"
ap_dup dup_bs 's/--size large /--size large --size small /' "--size large 뒤 small 중복"
ap_dup dup_sfr1 \
  's|--source-fr rd-workflow-workspace/backlog/items/<선택한-항목>.md|--source-fr rd-workflow-workspace/backlog/items/<선택한-항목>.md --source-fr -|' \
  "--source-fr canonical 뒤 - 중복"
ap_dup dup_sfr2 \
  's|--source-fr rd-workflow-workspace/backlog/items/<선택한-항목>.md|--source-fr - --source-fr rd-workflow-workspace/backlog/items/<선택한-항목>.md|' \
  "--source-fr - 뒤 canonical 중복"

# (11e~11f) **옵션명 왼쪽 경계** — `x--size` 는 파서가 unknown arg 로 거부하는데,
#           오른쪽 경계만 보면 정상 1회로 세어진다.
ap_dup pre_size 's/ --size large/ x--size large/' "--size 앞 prefix 오타(x--size)"
ap_dup pre_sfr 's| --source-fr rd-workflow| x--source-fr rd-workflow|' \
  "--source-fr 앞 prefix 오타(x--source-fr)"

# (11) 읽기 불가 파일은 exit 2 — 계약 위반(1)으로 오분류하지 않는다
ap_write "$AP_DIR/unreadable.md"
chmod 000 "$AP_DIR/unreadable.md"
if [[ -r "$AP_DIR/unreadable.md" ]]; then
  echo "ok: ap: 읽기 불가 케이스 건너뜀 (이 환경에서는 chmod 000 이 읽기를 막지 못함)"
else
  bash "$AP" "$AP_DIR/unreadable.md" >/dev/null 2>&1; ap_rc=$?
  [[ "$ap_rc" == "2" ]] && echo "ok: ap: 읽기 불가는 exit 2 (계약 위반으로 오분류 안 함)" \
    || { echo "FAIL: ap: 읽기 불가에서 exit $ap_rc (2 여야 한다)"; FAIL=1; }
fi
chmod 644 "$AP_DIR/unreadable.md" 2>/dev/null || true

# (12) 점검이 성립하지 않으면 exit 2 — 위반(1)과 구분한다
bash "$AP" "$AP_DIR/does-not-exist-$$.md" >/dev/null 2>&1; ap_rc=$?
[[ "$ap_rc" == "2" ]] && echo "ok: ap: 대상 파일 부재는 exit 2" \
  || { echo "FAIL: ap: 파일 부재에서 exit $ap_rc (2 여야 한다)"; FAIL=1; }
bash "$AP" >/dev/null 2>&1; ap_rc=$?
[[ "$ap_rc" == "2" ]] && echo "ok: ap: 인자 없음은 exit 2" \
  || { echo "FAIL: ap: 인자 없음에서 exit $ap_rc (2 여야 한다)"; FAIL=1; }
rm -rf "$AP_DIR"

# --- `아카이브 보류` 안내 우선순위 (change-spec §4.4, §6 의 12번) ---
#
# 이 절이 없으면 새는 실수: **정상 순서 중 사용자가 반대 안내를 받는 것**입니다. seal 은
# §4.2 의 2번에서 워킹트리에 생기고 4번 커밋에서야 판정 대상 commit 에 들어가므로, 그 사이에
# 판정 대상 commit 만 보고 안내하면 방금 seal 을 만든 사용자에게 "seal 을 먼저 실행하세요" 라고
# 되돌려 보냅니다. reseal 전이(②)는 그보다 한 겹 더 깊습니다 — 커밋된 stale seal 이 있는데
# 워킹트리에는 유효한 seal 이 있는 상태이며, 초안의 우선순위(해시 불일치를 워킹트리보다 앞에
# 둠)는 여기서 "재리뷰 필요" 라는 반대 안내를 냅니다.
#
# 안내는 **stderr** 로 나갑니다 — `rd task status` 의 stdout 은 Status 값 한 줄이라는 기계
# 계약이고, 이 파일이 그 계약을 정확히 비교합니다.
G="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$G" && -d "$G" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
G="$(cd "$G" && pwd -P)"
# CLI 출력 캡처 파일은 **저장소 밖**에 둡니다 — 안에 두면 `git add -A` 가 그 파일까지
# 커밋해 보호 트리 해시가 바뀌고, 검증이 테스트 자신의 부산물 때문에 실패합니다.
GT="$(new_tmp)" || { echo "test_task_cli.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$GT" && -d "$GT" ]] || { echo "test_task_cli.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
GUARD="${SCRIPT_DIR}/hooks/_guard_common.sh"
(
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  git init -q -b main "$G" 2>/dev/null || { git init -q "$G"; git -C "$G" checkout -q -b main; }
  git -C "$G" config user.email test@example.com
  git -C "$G" config user.name test
) >/dev/null 2>&1
mkdir -p "$G/rd-workflow-workspace/.lifecycle/review-seals" \
         "$G/rd-workflow-workspace/handoffs/review_pipeline"
printf '# Current Task\n\n## Short Title\ndemo\n\n## Status\n아카이브 보류\n' > "$G/CURRENT_TASK.md"
printf '# Change Request\n\n## Source FR\n-\n' > "$G/REQUEST.md"
printf 'seed\n' > "$G/code.txt"
cat > "$G/rd-workflow-workspace/.lifecycle/task-state" <<'GSTATE'
schema=1
short-title=demo
status=아카이브 보류
fr-branch=null
worktree-path=null
source-fr=-
GSTATE
git -C "$G" add -A >/dev/null 2>&1
git -C "$G" commit -q -m base >/dev/null 2>&1

g_state_set() { # g_state_set <key> <value>
  local f="$G/rd-workflow-workspace/.lifecycle/task-state"
  awk -F'=' -v k="$1" -v v="$2" '
    $1 == k { print k "=" v; d = 1; next } { print }
    END { if (!d) print k "=" v }' "$f" > "${f}.tmp"
  cat "${f}.tmp" > "$f"; rm -f "${f}.tmp"
}

# g_session <session-id> <review-head-oid|""> — 종결된 diff-review 세션을 만듭니다.
# review-head-oid 가 빈 값이면 §3.4 의 legacy 세션(일반 seal 로는 봉인 불가)입니다.
g_session() {
  local sd="$G/rd-workflow-workspace/handoffs/review_pipeline/$1"
  mkdir -p "$sd/turns"
  cat > "$sd/SESSION.md" <<GSESS
# Review Session

## Session ID
$1

## Review Type
diff-review

## Review Target
git diff base..head

## Status
closed

## Current Owner
Author

## Branch Context
- fr-branch: null
- worktree-path: $G
- short-title: demo
- lifecycle-stage: validating
- remote-mode: local-only
GSESS
  if [[ -n "${2:-}" ]]; then
    printf -- '- review-base-oid: %s\n- review-head-oid: %s\n' "$(git -C "$G" rev-parse HEAD)" "$2" \
      >> "$sd/SESSION.md"
  fi
  printf '# Review Checkpoint\n\n## Open Issues\n- 없음\n' > "$sd/CHECKPOINT.md"
  # 일반 seal 은 리뷰어 턴 실행 기록을 대조합니다. legacy 세션(head 없음)은 대조 대상이 아닙니다.
  if [[ -n "${2:-}" ]]; then
    fixture_reviewer_turn "$sd" "$SCRIPT_DIR" || return 1
  fi
  printf '%s\n' "$sd"
}

g_seal() { # g_seal <session-path> [옵션...] — rd review seal
  local sp="$1"; shift
  # seal 은 현재 트리의 검증 증거를 요구합니다 — HEAD 트리에 대한 통과 증거를 먼저 깝니다.
  local h; h="$( ( project_root="$G"; source "${SCRIPT_DIR}/_state_common.sh"; rd_protected_tree_hash HEAD ) )"
  mkdir -p "$G/rd-workflow-workspace/.lifecycle/review-seals"
  printf 'schema=1\ncommand=true\nexit-code=0\ntree-hash=%s\nhead=%s\nrecorded-at=2026-10-29-0000\n' \
    "$h" "$(git -C "$G" rev-parse HEAD)" > "$G/rd-workflow-workspace/.lifecycle/review-seals/verify-evidence"
  ( cd "$G" && project_root="$G" bash "$RD" review seal "$@" "${sp#$G/}" ) >/dev/null 2>&1
}

# 한 번의 호출로 stdout·stderr·exit code 를 모두 잡습니다 — 같은 상태를 확인하려고 CLI 를
# 두 번 부르면 이 절만으로 실행 시간이 배로 늡니다.
g_status() { # 결과: G_OUT / G_ERR
  ( cd "$G" && project_root="$G" bash "$RD" task status ) >"${GT}/out" 2>"${GT}/err"
  G_OUT="$(cat "${GT}/out")"; G_ERR="$(cat "${GT}/err")"
}
g_precheck() { # archive.sh 가 발행 직전에 부르는 그 함수. 결과: G_ERR / G_RC
  ( cd "$G" && bash -c '
      project_root="$1"; export project_root
      source "$2"
      archive_review_precheck 0 "" demo "${1}/audit.log"
    ' _ "$G" "$GUARD" ) >/dev/null 2>"${GT}/err"
  G_RC=$?
  G_ERR="$(cat "${GT}/err")"
}
g_has() { case "$2" in *"$1"*) echo "ok: $3" ;; *) echo "FAIL: $3 (문구 없음: ${1})"; FAIL=1 ;; esac; }
g_nothas() { case "$2" in *"$1"*) echo "FAIL: $3 (있으면 안 되는 문구: ${1})"; FAIL=1 ;; *) echo "ok: $3" ;; esac; }

GS1="$(g_session "20260906_100000_final-diff-review" "$(git -C "$G" rev-parse HEAD)")"
g_state_set "review-session" "20260906_100000_final-diff-review"
# 포인터는 커밋해 두고 마커만 없는 상태를 만듭니다 — 포인터까지 없으면 '세션 미지정' 이라는
# 다른 사유가 되어 "마커 없음" 안내를 시험할 수 없습니다 (§4.4 는 사유를 합치지 않습니다).
git -C "$G" add -A >/dev/null 2>&1; git -C "$G" commit -q -m "review-session 포인터" >/dev/null 2>&1

# 상태 3 — 마커 없음
g_status
[[ "$G_OUT" == "아카이브 보류" ]] && echo "ok: status stdout 은 Status 한 줄 (기계 계약)" \
  || { echo "FAIL: status stdout 기계 계약 (실제 '${G_OUT}')"; FAIL=1; }
g_has "rd review seal" "$G_ERR" "안내(마커 없음): seal 을 먼저 실행"

# 전이 ① — seal 직후(워킹트리에만 있음) → 커밋 안내
g_seal "$GS1"
g_status
g_has "seal 과 archive 기록을 커밋하세요" "$G_ERR" "안내(워킹트리 seal): 커밋하세요"

# AC3 마커 — 세션의 review-base-oid 가 마커 review-base= 로 기록됩니다.
_g_mk="$(ls "$G"/rd-workflow-workspace/.lifecycle/review-seals/*.seal 2>/dev/null | head -1)"
_g_base="$(sed -n 's/^- review-base-oid: //p' "$GS1/SESSION.md")"
if [[ -n "$_g_mk" && -n "$_g_base" ]] && grep -qx "review-base=${_g_base}" "$_g_mk"; then
  echo "ok: seal 마커에 review-base=<세션 review-base-oid> 가 있음"
else
  echo "FAIL: seal 마커에 review-base=${_g_base} 가 없음 (마커: ${_g_mk:-없음})"; FAIL=1
fi
# 리뷰한 끝 — 세션의 review-head-oid 가 마커 review-head= 로 기록됩니다. 세션을 만든 뒤 포인터 커밋으로 HEAD 가
# 움직였으므로 head=(seal 시점 HEAD)와 값이 다릅니다. 반영 대상 경로는 이 값으로 한정합니다.
_g_rhead="$(sed -n 's/^- review-head-oid: //p' "$GS1/SESSION.md")"
if [[ -n "$_g_mk" && -n "$_g_rhead" ]] && grep -qx "review-head=${_g_rhead}" "$_g_mk"; then
  echo "ok: seal 마커에 review-head=<세션 review-head-oid> 가 있음"
else
  echo "FAIL: seal 마커에 review-head=${_g_rhead} 가 없음 (마커: ${_g_mk:-없음})"; FAIL=1
fi

# 전이 ① — 기록 커밋 직후 → 발행 안내
git -C "$G" add -A >/dev/null 2>&1; git -C "$G" commit -q -m "seal + 기록" >/dev/null 2>&1
g_status
g_has "archive.sh" "$G_ERR" "안내(커밋된 seal): 발행"
# 안내와 실제 게이트가 어긋나면 사용자는 "발행하세요" 를 보고 실행해 곧바로 막힙니다.
g_precheck
[[ "$G_RC" == 0 ]] && echo "ok: 안내가 '발행' 일 때 실제 precheck 도 통과 (안내와 게이트 일치)" \
  || { echo "FAIL: 안내는 발행인데 precheck 가 막았다"; FAIL=1; }

# 상태 4 — 해시 불일치 (종결 후 보호 경로 변경)
printf 'changed\n' >> "$G/code.txt"; git -C "$G" commit -q -am "code 변경" >/dev/null 2>&1
g_status
g_has "재리뷰 필요" "$G_ERR" "안내(해시 불일치): 재리뷰 필요"
# 바뀐 보호 경로를 보입니다. 없으면 새는 실수: 해시 불일치 안내에 경로가 빠져 사용자가 문서만 바뀌었는지 코드가 바뀌었는지 모릅니다.
g_has "      code.txt" "$G_ERR" "안내(해시 불일치): seal 뒤 바뀐 보호 경로를 보임"

# 전이 ② — reseal: 커밋된 stale seal + 유효한 워킹트리 seal 상태에서도 다음 행동은 '커밋' 입니다.
#           ①만으로는 이 상태 자체가 만들어지지 않아 초안의 우선순위 오류가 재발합니다.
sed -i.bak "s|^- review-head-oid: .*|- review-head-oid: $(git -C "$G" rev-parse HEAD)|" \
  "$GS1/SESSION.md" && rm -f "$GS1/SESSION.md.bak"
# 재리뷰 — head 가 바뀌었으므로 새 head 에서 리뷰어 턴이 다시 실행된 기록이 있어야 reseal 됩니다.
fixture_reviewer_turn "$GS1" "$SCRIPT_DIR"
g_seal "$GS1"
g_status
g_has "seal 과 archive 기록을 커밋하세요" "$G_ERR" "안내(reseal 직후): 커밋하세요"
g_nothas "재리뷰 필요" "$G_ERR" "안내(reseal 직후): '재리뷰 필요' 가 아님"

# 전이 ② — reseal 커밋 직후 → 발행
git -C "$G" add -A >/dev/null 2>&1; git -C "$G" commit -q -m "reseal 기록" >/dev/null 2>&1
g_status
g_has "archive.sh" "$G_ERR" "안내(reseal 커밋): 발행"

# legacy 마커의 지속 고지 — 생성 시점 1회로는 나중에 실행하는 사람이 차이를 알 수 없으므로
# `rd task status` 와 `archive.sh`(archive_review_precheck) 양쪽이 매번 냅니다 (§3.3).
GS2="$(g_session "20260906_110000_final-diff-review" "")"
g_state_set "review-session" "20260906_110000_final-diff-review"
g_seal "$GS2" --legacy-unverified "OID 없는 legacy 세션"
git -C "$G" add -A >/dev/null 2>&1; git -C "$G" commit -q -m "legacy seal 기록" >/dev/null 2>&1
g_status
g_has "legacy 전환입니다" "$G_ERR" "legacy 고지: rd task status 쪽"
g_precheck
g_has "legacy 전환입니다" "$G_ERR" "legacy 고지: archive.sh(precheck) 쪽"

rm -rf "$G" "$GT"

[[ "$FAIL" == 0 ]] && echo "test_task_cli: ALL PASS" || echo "test_task_cli: FAIL"
exit "$FAIL"
