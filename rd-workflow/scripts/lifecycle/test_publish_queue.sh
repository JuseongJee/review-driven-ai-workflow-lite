#!/usr/bin/env bash
# test_publish_queue.sh — publish_queue.sh 의 큐 저장소·락·설정·조회·취소·request·next·approve 시험.
# 임시 저장소(+로컬 bare 원격)에서만 돈다. 뒤 task 가 run/wait/watch 사례를 이어 붙인다.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# 템플릿 .gitignore — 호스트 프로젝트 루트의 .gitignore 가 아니라 빌드가 함께 내보낸 사본을 씁니다(Issue 62, _template_gitignore.sh).
source "$SCRIPT_DIR/../_template_gitignore.sh"
TEMPLATE_GITIGNORE="$(rd_template_gitignore "$SCRIPT_DIR/..")" || exit 1
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_SYSTEM=/dev/null
PASS=0; FAIL=0
# 시험이 실제 사용자 감시 데몬을 찌르지 않게 막는다(찌르기 시험만 푼다).
export RD_WATCHD_DISABLE=1 RD_WATCHD_HOME="${TMPDIR:-/tmp}/rd-watchd-test-unused"
# 사례는 서브셸에서 병렬로 돌 수 있어, 집계는 파일에 한 줄씩 덧붙여 센다.
fail() { printf 'F\n' >>"$TMP/cnt"; printf '  FAIL: %s\n' "$1" >&2; }
pass() { printf 'P\n' >>"$TMP/cnt"; printf '  PASS: %s\n' "$1"; }

TMP="$(mktemp -d)" || { echo "test_publish_queue.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
[[ -n "$TMP" && -d "$TMP" ]] || { echo "test_publish_queue.sh: 임시 디렉터리 검증 실패" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
: >"$TMP/cnt"
# 사례는 stdout·stderr 를 파일로 받는다. fd 4 는 원래 stderr 라 env-skip 표식이 실제 stderr 에 닿는다.
exec 4>&2
PQ="$SCRIPT_DIR/publish_queue.sh"
T0=$SECONDS

# 다음 행동 문구 단언은 rd-publish-action 을 쓸 수 있을 때만 돈다. RD_CORE_PLATFORM 은 바꾸지 않는다.
source "$SCRIPT_DIR/../_rd_core_common.sh"
CORE_TEST_PLATFORM="$RD_CORE_PLATFORM"
PQ_CORE_OK=0
if rd_core_run publish-action 1 check >/dev/null 2>&1; then
  PQ_CORE_OK=1
elif [[ "$CORE_TEST_PLATFORM" == darwin-arm64 ]]; then
  fail "지원 환경(darwin-arm64)인데 rd-publish-action check 실패"
  PQ_CORE_OK=1
fi
core_text() {  # core_text <단언 설명>: 문구 단언을 돌릴 수 있으면 0, 아니면 건너뜀 표식을 내고 1
  [[ "$PQ_CORE_OK" -eq 1 ]] && return 0
  printf 'env-skip: test_publish_queue %s — rd-publish-action 을 쓸 수 없는 환경(%s)\n' "$1" "$CORE_TEST_PLATFORM" >&4
  printf 'S\n' >>"$TMP/cnt"
  return 1
}

# mk_repo <name>: bare 원격 + 클론(기본 브랜치 master). 클론 경로를 stdout 으로 낸다.
mk_repo() {
  local name="$1" bare="$TMP/$1.git" wc="$TMP/$1"
  git init -q --bare -b master "$bare"
  git clone -q "$bare" "$wc" 2>/dev/null
  git -C "$wc" checkout -q -b master 2>/dev/null || true
  git -C "$wc" config user.name rd-test
  git -C "$wc" config user.email rd-test@example.invalid
  mkdir -p "$wc/rd-workflow/config" "$wc/rd-workflow-workspace/.lifecycle"
  printf 'x\n' >"$wc/README"
  git -C "$wc" add -A && git -C "$wc" commit -q -m init
  git -C "$wc" push -q origin master 2>/dev/null
  printf '%s\n' "$wc"
}

# 저장소 안에서 큐 명령 실행: pq <repo> <args...> — stdout+stderr 를 $OUT, rc 를 $RC 에 담는다.
OUT=""; RC=0
pq() {
  local repo="$1"; shift
  OUT="$(cd "$repo" && project_root="$repo" bash "$PQ" "$@" 2>&1)"; RC=$?
}
# 함수 직접 호출용: pqf <repo> <식>
pqf() {
  local repo="$1"; shift
  (cd "$repo" && project_root="$repo" bash -c 'source "$1"; shift; eval "$@"' _ "$PQ" "$@")
}
# freeze_clock <epoch 초> — 뒤에 띄우는 큐 명령이 보는 지금 시각(date +%s)을 그 값에 멈춘다. 시각 차이로 갈리는 판정을 부하와 상관없이
#   경계 앞뒤 1초로 본다. 함수를 export 하므로 순차 사례는 끝에서 unfreeze_clock 으로 되돌린다(병렬 사례는 서브셸이라 새지 않는다).
freeze_clock() {
  export PQ_CLOCK="$1"
  date() { if [[ "${1:-}" == +%s ]]; then printf '%s\n' "$PQ_CLOCK"; else command date "$@"; fi; }
  export -f date
}
unfreeze_clock() { unset -f date; unset PQ_CLOCK; }
# 요청 파일 만들기: mkreq <repo> <slug> k=v...
mkreq() {
  local repo="$1" slug="$2"; shift 2
  pqf "$repo" "pq_set '$slug' $*"
}

R="$(mk_repo r1)"

# 호출 세션 생존 확인용 herdr 대역: `herdr agent list` 가 $AGENTS_OUT 을 낸다.
BIN="$TMP/bin"; mkdir -p "$BIN"
AGENTS_OUT="$TMP/agents.out"
CALLS="$TMP/stub.calls"; : >"$CALLS"
cat >"$BIN/herdr" <<HEOF
#!/usr/bin/env bash
printf 'herdr %s\\n' "\$*" >>"$CALLS"
case "\$1 \$2" in
  "agent list") cat "$AGENTS_OUT" ;;
esac
HEOF
chmod +x "$BIN/herdr"
printf '#!/usr/bin/env bash\nprintf "hc %%s\\n" "$*" >>"%s"\nexit 1\n' "$CALLS" >"$BIN/hc"
chmod +x "$BIN/hc"
# 감시 생존 표시가 낡았다고 보는 시한. 시험 전체가 이 안에 끝나므로 mk_work 의 생존 표시는 시험 내내 새롭다.
export RD_PQ_POLL=0.1 RD_PQ_CALLER_CHECK=0.2 RD_PQ_WATCH_STALE=3600
# 원격 명령의 제품 상한(기본 30초·60초)은 시간 초과를 보는 사례만 줄여 쓴다. 나머지는 부하에서 상한이 먼저 걸리지 않게 늘린다.
export RD_DUP_CHECK_TIMEOUT=300 RD_MERGE_FETCH_TIMEOUT=300
set_agents() {  # set_agents <pane_id>...
  local out="" p
  for p in "$@"; do out="${out:+$out,}{\"pane_id\":\"$p\",\"tab_id\":\"t\",\"name\":\"n\",\"agent_status\":\"working\"}"; done
  printf '{"id":"cli:agent:list","result":{"agents":[%s]}}' "$out" >"$AGENTS_OUT"
}
set_agents wX:p1
export PATH="$BIN:$PATH"

# 기준 저장소(스크립트·code.txt 커밋)를 한 번만 만들고, 사례마다 bare 를 cp -R 해 쓴다.
mk_base() {
  local main s="$SCRIPT_DIR/.."
  main="$(mk_repo base)"
  ( cd "$main" && mkdir -p rd-workflow/scripts/lifecycle rd-workflow/scripts/hooks &&
    cp "$s"/lifecycle/_tasks_index.sh "$s"/lifecycle/session_launch.sh "$s"/lifecycle/slug.sh "$s"/lifecycle/_lifecycle_common.sh rd-workflow/scripts/lifecycle/ &&
    cp "$s"/hooks/_guard_common.sh "$s"/hooks/_hook_input.sh rd-workflow/scripts/hooks/ &&
    cp "$s"/model_select.sh "$s"/_state_common.sh "$s"/_task_common.sh "$s"/_submodule_common.sh "$s"/rd rd-workflow/scripts/ &&
    printf '# Current Task\n\n## Short Title\n-\n\n## Status\n대기 중\n' >CURRENT_TASK.md &&
    printf '1\n2\n3\n' >code.txt &&
    git add -A && git commit -q -m scripts && git push -q origin master 2>/dev/null )
}
mk_base

# mk_work <name> <slug> [nocaller]: 기준 저장소 사본(기본 체크아웃) + 작업 worktree(fr/<slug>).
# 작업 worktree 경로를 stdout 으로 낸다. Status 는 아카이브 보류, 호출 세션 wX:p1(herdr), 호출 세션 감시 생존 표시 있음.
mk_work() {
  local name="$1" slug="$2" nocaller="${3:-}" main wt
  main="$TMP/$name"
  cp -R "$TMP/base.git" "$TMP/$name.git"
  git clone -q --local "$TMP/$name.git" "$main" 2>/dev/null
  git -C "$main" config user.name rd-test; git -C "$main" config user.email rd-test@example.invalid
  wt="$TMP/$name-w"
  git -C "$main" worktree add -q -b "fr/$slug" "$wt" master 2>/dev/null
  git -C "$wt" config user.name rd-test; git -C "$wt" config user.email rd-test@example.invalid
  mkdir -p "$wt/rd-workflow-workspace/.lifecycle"
  printf 'schema=1\nshort-title=%s\nstatus=아카이브 보류\nfr-branch=fr/%s\nworktree-path=%s\nsource-fr=-\nreview-session=null\nbase-commit=x\ncreated-at=2026-11-04-0000\n' "$slug" "$slug" "$wt" >"$wt/rd-workflow-workspace/.lifecycle/task-state"
  git -C "$wt" add -A && git -C "$wt" commit -q -m task-state
  if [[ "$nocaller" == nocaller ]]; then
    pqf "$wt" "tasks_index_upsert '$slug' launch=ok" >/dev/null
  else
    pqf "$wt" "tasks_index_upsert '$slug' launch=ok caller-backend=herdr caller-id=wX:p1" >/dev/null
  fi
  pqf "$wt" "pq_beat watch"
  printf '%s\n' "$wt"
}
# set_beat_at <repo> <epoch|none>: 감시 생존 표시의 시각을 바꾼다(none 이면 표시를 지운다).
set_beat_at() {
  local d; d="$(pqf "$1" pq_dir)"
  if [[ "$2" == none ]]; then rm -f "$d/WATCH"; else printf 'who=watch\nat=%s\n' "$2" >"$d/WATCH"; fi
}
# set_status <wt> <값>: task-state 의 status 를 바꿔 커밋한다.
set_status() {
  local f="$1/rd-workflow-workspace/.lifecycle/task-state"
  awk -v v="$2" 'index($0,"status=")==1{print "status=" v; next}{print}' "$f" >"$f.n" && cat "$f.n" >"$f" && rm -f "$f.n"
  git -C "$1" commit -q -am "status $2"
}
reset_q() { rm -f "$(pqf "$1" pq_dir)"/*.req "$(pqf "$1" pq_dir)/ACTIVE"; rm -rf "$(pqf "$1" pq_dir)/done"; }
# age_req <요청 파일>: 끝난 시각(done-at)과 마지막 갱신 시각(updated-at)을 오래전으로 바꾼다 — 끝난 요청을 큐 폴더에 두는
#   시간이 지난 것으로 만든다.
age_req() { awk 'index($0,"updated-at=")==1{print "updated-at=1"; next} index($0,"done-at=")==1{print "done-at=1"; next}{print}' "$1" >"$1.n" && mv "$1.n" "$1"; }

# --- 설정 (D1)
test_config_default_caller() {
  local got
  got="$(pqf "$R" pq_approval_mode 2>&1)"
  [[ "$got" == "caller" ]] && pass "키 없음·파일 없음 → caller" || fail "기대 caller, 실제 $got"
}
test_config_invalid_user() {
  local got
  printf '{"publish_approval":"maybe"}\n' >"$R/rd-workflow/config/workflow.json"
  got="$(pqf "$R" pq_approval_mode 2>"$TMP/err")"
  if [[ "$got" == "user" ]] && grep -q 'publish_approval' "$TMP/err"; then
    pass "허용 밖 값 → user + 경고"
  else
    fail "허용 밖 값: stdout=$got stderr=$(cat "$TMP/err")"
  fi
  printf '{bad json' >"$R/rd-workflow/config/workflow.json"
  got="$(pqf "$R" pq_approval_mode 2>/dev/null)"
  [[ "$got" == "user" ]] && pass "파싱 실패 → user" || fail "파싱 실패: 기대 user, 실제 $got"
  printf '{"publish_approval":"caller"}\n' >"$R/rd-workflow/config/workflow.json"
  got="$(pqf "$R" pq_approval_mode 2>/dev/null)"
  [[ "$got" == "caller" ]] && pass "명시 caller → caller" || fail "명시 caller: 실제 $got"
  rm -f "$R/rd-workflow/config/workflow.json"
}

# --- 취소 (D10)
test_cancel_granted_releases_slot() {
  mkreq "$R" a state=granted
  pqf "$R" "pq_slot_set a"
  pq "$R" cancel a
  local st slot
  st="$(pqf "$R" "pq_get a state")"; slot="$(pqf "$R" pq_slot_get)"
  if [[ "$RC" -eq 0 && "$st" == "cancelled" && -z "$slot" ]]; then
    pass "granted 취소 → cancelled, 슬롯 반납"
  else
    fail "granted 취소: rc=$RC state=$st $([[ -n "$slot" ]] && echo '슬롯 남음')"
  fi
}
test_cancel_running_refused() {
  mkreq "$R" b state=running
  pqf "$R" "pq_slot_set b"
  pq "$R" cancel b
  if [[ "$RC" -eq 1 && "$OUT" == *recover* && "$(pqf "$R" "pq_get b state")" == "running" ]]; then
    pass "running 취소 거부(rc 1, recover 안내, 상태 유지)"
  else
    fail "running 취소: rc=$RC out=$OUT"
  fi
  pqf "$R" pq_slot_clear
}
test_cancel_terminal_and_missing() {
  mkreq "$R" c state=done
  pq "$R" cancel c
  [[ "$RC" -eq 1 && "$OUT" == *"취소할 요청 없음"* ]] && pass "종단 상태 취소 → 취소할 요청 없음" || fail "종단 취소: rc=$RC out=$OUT"
  pq "$R" cancel nosuch
  [[ "$RC" -eq 1 ]] && pass "없는 요청 취소 → rc 1" || fail "없는 요청: rc=$RC"
}

# --- 조회 (D4)
test_status_line() {
  mkreq "$R" d state=requested seq=100
  pq "$R" status d
  if [[ "$RC" -eq 0 && "$OUT" == *요청됨* && "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" == "1" ]]; then
    pass "status 한 줄에 표시 상태"
  else
    fail "status 줄: rc=$RC out=$OUT"
  fi
  if core_text "status 줄의 → 다음 행동"; then
    [[ "$OUT" == *"→ 호출 세션이 rd publish next"* ]] && pass "status 줄의 → 다음 행동" || fail "status 다음 행동: $OUT"
  fi
}
test_status_orders_by_seq() {
  mkreq "$R" s2 state=requested seq=200
  mkreq "$R" s1 state=granted seq=150
  pq "$R" status
  local order
  order="$(printf '%s\n' "$OUT" | awk '{print $1}' | grep '^s[12]$' | tr '\n' ' ')"
  [[ "$order" == "s1 s2 " ]] && pass "status 목록이 seq 순" || fail "status 정렬: $OUT"
}

# --- 손상 (Review Focus 1)
test_corrupt_req_is_undecidable() {
  local d; d="$(pqf "$R" pq_dir)"
  mkreq "$R" bad state=
  pq "$R" status bad
  [[ "$RC" -eq 3 && "$OUT" == *"판정 불가"* ]] && pass "빈 state → status rc 3 + 사유" || fail "빈 state: rc=$RC out=$OUT"
  [[ "$OUT" == *"$d/bad.req"* && "$OUT" == *"직접 고치거나 삭제"* ]] && pass "손상 문구에 절대 경로와 다음 행동" || fail "손상 문구: $OUT"
  mkreq "$R" bad2 state=zzz
  pq "$R" status bad2
  [[ "$RC" -eq 3 ]] && pass "모르는 state → rc 3" || fail "모르는 state: rc=$RC out=$OUT"
  pq "$R" cancel bad
  [[ "$RC" -eq 3 ]] && pass "손상 요청 cancel → rc 3" || fail "손상 cancel: rc=$RC out=$OUT"
  rm -f "$d/bad.req" "$d/bad2.req"
  : >"$d/ACTIVE"
  pq "$R" status
  [[ "$RC" -eq 3 && "$OUT" == *ACTIVE* && "$OUT" == *"삭제하면 슬롯이 풀립니다"* ]] && pass "빈 ACTIVE → status rc 3 + 삭제 안내" || fail "빈 ACTIVE: rc=$RC out=$OUT"
  pqf "$R" pq_slot_clear
}
test_slot_state_must_hold() {
  local M; M="$(mk_repo sl1)"
  mkreq "$M" x state=done seq=1
  pqf "$M" "pq_slot_set x"
  pq "$M" status
  [[ "$RC" -eq 3 && "$OUT" == *ACTIVE* ]] && pass "ACTIVE 가 done 요청을 가리키면 status rc 3" || fail "슬롯-done status: rc=$RC out=$OUT"
  mkreq "$M" y state=requested seq=2
  pq "$M" next
  [[ "$RC" -eq 3 && "$(pqf "$M" "pq_get y state")" == requested ]] && pass "같은 경우 next rc 3, 허가 없음" || fail "슬롯-done next: rc=$RC out=$OUT"
  pqf "$M" "pq_slot_set nosuch"
  pq "$M" next
  [[ "$RC" -eq 3 ]] && pass "ACTIVE 가 없는 요청을 가리키면 next rc 3" || fail "슬롯-없는요청 next: rc=$RC out=$OUT"
}
# 이미 거둔 PID 는 다른 시험이 새로 받았을 수 있어 신호를 보내지 않는다. 살아 있는지는 kill -0 이 아니라 이 셸의 작업표로 가린다.
bgalive() { case $'\n'"$(jobs -pr)"$'\n' in *$'\n'"$1"$'\n'*) return 0 ;; esac; return 1; }
bgend() { bgalive "$1" && kill "$1" 2>/dev/null; wait "$1" 2>/dev/null; }
# bgclean: 사례 셸의 EXIT trap. 사례가 wait 에 이르지 못하고 끊겨도 띄운 프로세스를 남기지 않는다.
bgclean() {
  local p
  # 표식을 기다리는 archive 대역은 자식의 자식이라 신호가 닿지 않으므로, 표식을 만들어 스스로 끝나게 한다.
  if [[ -n "${PQ_ARCH_WAIT:-}" ]]; then touch "$PQ_ARCH_WAIT"; wait; return; fi
  for p in $(jobs -pr); do bgend "$p"; done
}
# --- 큐 락 (Review Focus 2)
test_stale_lock_reclaimed() {
  local dead d
  ( exit 0 ) & dead=$!; wait "$dead" 2>/dev/null
  d="$(pqf "$R" pq_dir)"
  mkreq "$R" e state=requested
  mkdir "$d/.lock"; printf '%s\n' "$dead" >"$d/.lock/pid"
  OUT="$(cd "$R" && project_root="$R" RD_PQ_LOCK_TRIES=3 bash "$PQ" cancel e 2>&1)"; RC=$?
  if [[ "$RC" -eq 0 && "$(pqf "$R" "pq_get e state")" == "cancelled" && ! -d "$d/.lock" && ! -d "$d/.lock.reclaim" ]]; then
    pass "죽은 pid 의 락을 가드 경로로 회수 후 진행(가드 정리됨)"
  else
    fail "락 회수 실패: rc=$RC out=$OUT"
  fi
}
test_live_lock_blocks() {
  local d
  d="$(pqf "$R" pq_dir)"
  mkreq "$R" f state=requested
  sleep 600 & local lp=$!
  mkdir "$d/.lock"; printf '%s\n' "$lp" >"$d/.lock/pid"
  OUT="$(cd "$R" && project_root="$R" RD_PQ_LOCK_TRIES=2 bash "$PQ" cancel f 2>&1)"; RC=$?
  bgend "$lp"
  rm -rf "$d/.lock"
  [[ "$RC" -eq 1 && "$(pqf "$R" "pq_get f state")" == "requested" ]] && pass "살아 있는 락은 회수하지 않음(rc 1)" || fail "살아 있는 락: rc=$RC out=$OUT"
}

test_stale_guard_cleared() {
  local dead d; ( exit 0 ) & dead=$!; wait "$dead" 2>/dev/null
  d="$(pqf "$R" pq_dir)"
  mkreq "$R" g state=requested
  mkdir "$d/.lock" "$d/.lock.reclaim"
  printf '%s\n' "$dead" >"$d/.lock/pid"; printf '%s\n' "$dead" >"$d/.lock.reclaim/pid"
  OUT="$(cd "$R" && project_root="$R" RD_PQ_LOCK_TRIES=5 bash "$PQ" cancel g 2>&1)"; RC=$?
  [[ "$RC" -eq 0 && ! -d "$d/.lock" && ! -d "$d/.lock.reclaim" ]] && pass "죽은 가드 보유자의 가드를 치우고 락 회수" || fail "낡은 가드: rc=$RC out=$OUT"
}
test_lock_reclaim_rechecks_pid() {
  local dead d lp rc; ( exit 0 ) & dead=$!; wait "$dead" 2>/dev/null
  d="$(pqf "$R" pq_dir)"
  sleep 600 & lp=$!
  mkdir "$d/.lock"; printf '%s\n' "$lp" >"$d/.lock/pid"
  rc=0; pqf "$R" "_pq_lock_reclaim '$d' '$dead'" || rc=$?
  bgend "$lp"
  if [[ "$rc" -eq 1 && -d "$d/.lock" && ! -d "$d/.lock.reclaim" ]]; then
    pass "읽은 뒤 락 pid 가 살아 있는 pid 로 바뀌면 회수하지 않음(가드 반납)"
  else
    fail "재확인: rc=$rc 락=$([[ -d "$d/.lock" ]] && echo 있음 || echo 없음)"
  fi
  rm -rf "$d/.lock"
}
test_lock_without_pid() {
  local d rc m; d="$(pqf "$R" pq_dir)"
  mkreq "$R" h state=requested
  # 락의 나이는 멈춘 시계로 정한다 — 실제 시계로 재면 mkdir 뒤 판정까지 10초를 넘긴 기계에서 정상 회수를 실패로 읽는다.
  mkdir "$d/.lock"; touch -t 200001010000 "$d/.lock"
  m="$(stat -c %Y "$d/.lock" 2>/dev/null || stat -f %m "$d/.lock")"
  freeze_clock $((m+10))
  rc=0; pqf "$R" "_pq_lock_reclaim '$d' ''" || rc=$?
  [[ "$rc" -eq 1 && -d "$d/.lock" ]] && pass "pid 없는 락은 10초까지 회수하지 않음(mkdir 직후 구간)" || fail "새 pid 없는 락: rc=$rc"
  freeze_clock $((m+11))
  OUT="$(cd "$R" && project_root="$R" RD_PQ_LOCK_TRIES=3 bash "$PQ" cancel h 2>&1)"; RC=$?
  [[ "$RC" -eq 0 && "$(pqf "$R" "pq_get h state")" == cancelled && ! -d "$d/.lock" ]] && pass "10초 넘게 pid 가 없는 락은 회수" || fail "오래된 pid 없는 락: rc=$RC out=$OUT"
  unfreeze_clock
  rm -rf "$d/.lock"   # 위 단언이 실패해도 다음 사례가 남은 락에 걸리지 않게 한다
}
test_unlock_not_owner() {
  local d rc; d="$(pqf "$R" pq_dir)"
  mkdir "$d/.lock"; printf '1\n' >"$d/.lock/pid"
  rc=0; pqf "$R" pq_unlock || rc=$?
  [[ "$rc" -eq 1 && -d "$d/.lock" ]] && pass "pq_unlock 은 남의 락을 지우지 않음" || fail "남의 락 해제: rc=$rc"
  rm -rf "$d/.lock"
}
test_prune_done_path_with_space() {
  local SP d; SP="$(mk_repo "sp ace")"; d="$(pqf "$SP" pq_dir)"
  # 끝난 지 오래된 done 은 알렸든 아니든(/fr do 감시처럼 결과를 알리지 않는 흐름) 지우지 않고 보관 폴더로 옮기고,
  #   막 끝난 done 은 감시가 알릴 수 있게 큐 폴더에 둔다.
  mkreq "$SP" old state=done notified=done seq=1 head=first
  mkreq "$SP" quiet state=done seq=3
  mkreq "$SP" young state=done seq=2
  # 끝나고 오래 지나 알린 done — 한 시간은 알린 시각이 아니라 끝난 시각(done-at)부터 센다.
  mkreq "$SP" late state=done seq=4
  # done-at 이 없는 done(이 변경 전에 끝난 요청)을 새 감시가 알려도 끝난 시각(그때의 updated-at)부터 센다.
  mkreq "$SP" legacy state=done seq=5
  local lt; lt="$(( $(date +%s) - 1800 ))"
  awk -v t="$lt" 'index($0,"done-at=")==1{next} index($0,"updated-at=")==1{print "updated-at=" t; next}{print}' "$d/legacy.req" >"$d/legacy.req.n" && mv "$d/legacy.req.n" "$d/legacy.req"
  age_req "$d/old.req"; age_req "$d/quiet.req"; age_req "$d/late.req"; pqf "$SP" "pq_set late notified=done"
  local lc; lc="$(pqf "$SP" 'pq_lock; _pq_claim_result legacy done 5; echo "rc=$?"; pq_unlock')"
  if [[ "$lc" == "rc=0" ]] && grep -qx 'notified=done' "$d/legacy.req" && grep -qx "done-at=$lt" "$d/legacy.req"; then
    pass "done-at 없는 옛 done 을 알리면 notified 와 함께 그때의 updated-at 을 끝난 시각으로 남김"
  else
    fail "옛 done 알림: $lc $(tr '\n' ' ' <"$d/legacy.req" 2>&1)"
  fi
  age_req "$d/legacy.req"
  pq "$SP" status
  [[ ! -f "$d/old.req" && ! -f "$d/quiet.req" && ! -f "$d/late.req" && ! -f "$d/legacy.req" && -f "$d/young.req" ]] \
    && compgen -G "$d/done/old/*.req" >/dev/null && compgen -G "$d/done/quiet/*.req" >/dev/null && compgen -G "$d/done/late/*.req" >/dev/null && compgen -G "$d/done/legacy/*.req" >/dev/null \
    && pass "공백 경로에서 끝난 지 오래된 done 만 지우지 않고 보관 폴더로 옮김" || fail "옮김: top=$(ls "$d"/*.req 2>&1) done=$(ls "$d/done" 2>&1)"
  # 같은 slug 가 다시 끝나도 지난 보관본을 덮어쓰지 않고, seq 가 같아도 가장 최근 보관본을 읽는다.
  pqf "$SP" "pq_set old state=done notified=done seq=1 head=second"; age_req "$d/old.req"; pqf "$SP" _pq_prune_done
  [[ "$(compgen -G "$d/done/old/*.req" | wc -l | tr -d ' ')" == 2 && "$(pqf "$SP" "pq_get old head")" == second ]] \
    && pass "같은 slug 의 보관본을 덮어쓰지 않고 둘 다 남기며 가장 최근 것을 읽음" || fail "보관본: $(ls "$d/done/old" 2>&1) head=$(pqf "$SP" "pq_get old head")"
  # 이 변경 전 코드의 감시는 읽은 요청이 보관된 뒤에도 notified 를 써서 state 없는 조각을 큐 폴더에 만든다(pq_set 과 같은 결과).
  #   조각이 손상으로 읽혀 다른 요청의 허가를 막지 않고, 지우지 않고 보관 폴더로 옮겨진다.
  pqf "$SP" "pq_set old notified=done"
  # 조각이 있는 동안에도 같은 slug 의 명령(run·status <slug> 등)은 보관된 성공을 읽는다.
  local stv; stv="$(pqf "$SP" "_pq_state_of old")"
  mkreq "$SP" nx state=requested seq=10
  pq "$SP" next
  [[ "$stv" == done && "$RC" -eq 0 && "$OUT" == *"허가했습니다: nx"* && ! -f "$d/old.req" && "$(pqf "$SP" "pq_get old head")" == second ]] && compgen -G "$d/done/old/*.stray" >/dev/null \
    && pass "옛 감시가 남긴 state 없는 조각은 보관된 성공을 가리지 않고, 보관 폴더로 옮겨 다음 요청을 허가" || fail "조각: state=$stv rc=$RC out=$OUT top=$(ls "$d"/*.req 2>&1) done=$(ls "$d/done/old" 2>&1)"
}
test_cancel_more_states() {
  mkreq "$R" ua state=user-approval
  pq "$R" cancel ua
  [[ "$RC" -eq 0 && "$(pqf "$R" "pq_get ua state")" == cancelled ]] && pass "user-approval 취소 → cancelled" || fail "user-approval 취소: rc=$RC out=$OUT"
  mkreq "$R" pt state=partial "worktree='$R'"
  pq "$R" cancel pt
  [[ "$RC" -eq 1 && "$(pqf "$R" "pq_get pt state")" == partial ]] && pass "worktree 있는 partial 취소 거부(상태 유지)" || fail "partial 취소: rc=$RC out=$OUT"
  if core_text "partial 취소 거부의 run 안내"; then
    [[ "$OUT" == *"rd publish run"* ]] && pass "worktree 있는 partial 취소 거부문에 run 안내" || fail "partial 취소 문구: $OUT"
  fi
}
test_config_file_without_key() {
  mkdir -p "$R/rd-workflow/config"
  printf '{"other":1}\n' >"$R/rd-workflow/config/workflow.json"
  local got; got="$(pqf "$R" pq_approval_mode 2>&1)"
  rm -f "$R/rd-workflow/config/workflow.json"
  [[ "$got" == caller ]] && pass "workflow.json 은 있고 키만 없음 → caller" || fail "키 없음: $got"
}

# --- 디스패치
test_unimplemented_and_usage() {
  pq "$R" bogus; [[ "$RC" -eq 2 ]] && pass "모르는 하위 명령 rc 2" || fail "모르는 명령: rc=$RC"
  pq "$R" cancel '../x'; [[ "$RC" -eq 2 ]] && pass "올바르지 않은 slug rc 2" || fail "slug 검증: rc=$RC"
}


# --- 요청 (D5)
test_request_user_mode() {
  local W; W="$(mk_work rq1 pq-a)"
  mkdir -p "$W/rd-workflow/config"
  printf '{"publish_approval":"user"}\n' >"$W/rd-workflow/config/workflow.json"
  git -C "$W" add -A && git -C "$W" commit -q -m "approval=user"
  # 큐를 거치지 않는 경로도 큐 폴더의 끝난 지 오래된 요청은 옮긴다.
  local d; d="$(pqf "$W" pq_dir)"
  mkreq "$W" olddone state=done seq=1; age_req "$d/olddone.req"
  pq "$W" request
  if [[ "$RC" -eq 10 && "$OUT" == *"사용자 승인 대상"* && ! -f "$d/pq-a.req" && ! -f "$d/olddone.req" ]] && compgen -G "$d/done/olddone/*.req" >/dev/null; then
    pass "설정 user → rc 10, 요청 파일 없음, 오래된 done 은 보관"
  else
    fail "user 모드: rc=$RC out=$OUT"
  fi
}
test_request_no_caller() {
  local W; W="$(mk_work rq2 pq-b nocaller)"
  pq "$W" request
  if [[ "$RC" -eq 10 && ! -f "$(pqf "$W" pq_dir)/pq-b.req" ]]; then
    pass "색인에 caller-id 없음 → rc 10"
  else
    fail "caller 없음: rc=$RC out=$OUT"
  fi
}
test_request_preconditions() {
  local W R2; W="$(mk_work rq3 pq-c)"; R2="$TMP/rq3"
  set_status "$W" "구현 중"
  pq "$W" request
  [[ "$RC" -eq 1 && "$OUT" == *"구현 중"* ]] && pass "Status 구현 중 → rc 1" || fail "Status 사례: rc=$RC out=$OUT"
  set_status "$W" "아카이브 보류"
  printf 'x\n' >"$W/dirty.txt"
  pq "$W" request
  [[ "$RC" -eq 1 && "$OUT" == *dirty.txt* ]] && pass "미커밋 파일 → rc 1" || fail "미커밋 사례: rc=$RC out=$OUT"
  rm -f "$W/dirty.txt"
  printf 'm\n' >"$R2/code.txt"; git -C "$R2" commit -q -am "main code"
  printf 'w\n' >"$W/code.txt"; git -C "$W" commit -q -am "work code"
  pq "$W" request
  [[ "$RC" -eq 1 && "$OUT" == *code.txt* ]] && pass "양쪽이 같은 코드 파일을 고침 → rc 1, 경로 출력" || fail "코드 충돌 사례: rc=$RC out=$OUT"
  [[ ! -f "$(pqf "$W" pq_dir)/pq-c.req" ]] && pass "사전 확인 실패는 요청을 만들지 않음" || fail "실패인데 요청 파일 생김"
}
test_request_hangul_conflict() {
  local W R2; W="$(mk_work rq9 pq-h)"; R2="$TMP/rq9"
  mkdir -p "$R2/d"; printf 'base\n' >"$R2/d/한글.md"; git -C "$R2" add -A; git -C "$R2" commit -q -m "add hangul"
  git -C "$W" merge -q --no-edit master >/dev/null 2>&1
  printf 'm\n' >"$R2/d/한글.md"; git -C "$R2" commit -q -am "main hangul"
  printf 'w\n' >"$W/d/한글.md"; git -C "$W" commit -q -am "work hangul"
  pq "$W" request
  [[ "$RC" -eq 1 && "$OUT" == *"d/한글.md"* && "$OUT" != *'\355'* ]] && pass "한글 충돌 경로가 인용 없이 나옴 (T2 경로)" || fail "T2 경로: rc=$RC out=$OUT"
  [[ "$OUT" == *'set-status "구현 중"'* ]] && pass "요청 충돌에 해소 안내가 나옴 (T2 안내)" || fail "T2 안내: rc=$RC out=$OUT"
}
test_request_auto_files_ok() {
  local W R2 p; W="$(mk_work rq4 pq-d)"; R2="$TMP/rq4"
  # 인덱스는 사전 판정이 병합기를 미리 돌리므로(spec 2026-11-17-1710 D3) 기준점을 두고 양쪽이 다른 행을 더한다.
  mkdir -p "$R2/$(dirname "$MC_IDX")"
  printf '%s\n' "$MC_HDR" "$(mc_row a)" >"$R2/$MC_IDX"; git -C "$R2" add -A; git -C "$R2" commit -q -m "add index"
  git -C "$W" merge -q --no-edit master >/dev/null 2>&1
  for p in CURRENT_TASK.md rd-workflow-workspace/.lifecycle/stage_metrics.tsv rd-workflow-workspace/.lifecycle/review-seals/verify-evidence; do
    mkdir -p "$R2/$(dirname "$p")" "$W/$(dirname "$p")"
    printf 'm\n' >"$R2/$p"; printf 'w\n' >"$W/$p"
  done
  printf '%s\n' "$(mc_row m)" >>"$R2/$MC_IDX"; printf '%s\n' "$(mc_row w)" >>"$W/$MC_IDX"
  git -C "$R2" add -A; git -C "$R2" commit -q -m "main auto"
  git -C "$W" add -A; git -C "$W" commit -q -m "work auto"
  pq "$W" request
  [[ "$RC" -eq 0 && "$(pqf "$W" "pq_get pq-d state")" == requested ]] && pass "자동 해소 네 경로가 모두 충돌 → 요청 생성 (T4)" || fail "T4 자동 해소 사례: rc=$RC out=$OUT"
}
test_request_auto_plus_code() {
  local W R2; W="$(mk_work rq10 pq-i)"; R2="$TMP/rq10"
  printf 'm\n' >"$R2/CURRENT_TASK.md"; printf 'm\n' >"$R2/code.txt"; git -C "$R2" commit -q -am "main both"
  printf 'w\n' >"$W/CURRENT_TASK.md"; printf 'w\n' >"$W/code.txt"; git -C "$W" commit -q -am "work both"
  pq "$W" request
  [[ "$RC" -eq 1 && "$OUT" == *code.txt* ]] && pass "자동 해소 + 코드 충돌 → 코드 경로 나열, rc 1 (T4b 포함)" || fail "T4b 포함: rc=$RC out=$OUT"
  [[ "$OUT" != *"- CURRENT_TASK.md"* ]] && pass "자동 해소 경로는 나열하지 않음 (T4b 제외)" || fail "T4b 제외: out=$OUT"
}
test_request_newline_path() {
  # 줄바꿈을 품은 경로의 조각이 자동 해소 대상과 같아도 충돌로 잡는다 (final diff review F1).
  local W R2 n; W="$(mk_work rq12 pq-k)"; R2="$TMP/rq12"; n=$'CURRENT_TASK.md\nCURRENT_TASK.md'
  printf 'm\n' >"$R2/$n"; git -C "$R2" add -A; git -C "$R2" commit -q -m "main nl"
  printf 'w\n' >"$W/$n"; git -C "$W" add -A; git -C "$W" commit -q -m "work nl"
  pq "$W" request
  [[ "$RC" -eq 1 && "$OUT" == *'CURRENT_TASK.md\nCURRENT_TASK.md'* ]] && pass "줄바꿈 경로는 자동 해소에서 빠지지 않고 충돌로 나열 (T6)" || fail "T6: rc=$RC out=$OUT"
}
# rd_merge_conflicts 직접 호출 사례 (P1~P4). 임시 저장소에 기준점(master)·ours·theirs 브랜치를 만든다.
MC_IDX=rd-workflow-workspace/backlog/FUTURE_REQUESTS.md
MC_HDR='# FUTURE_REQUESTS

## 인덱스

| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |
|------|------|------|------|------|----------|------|'
mc_row() { printf '| 2026-01-01 | %s | 요약%s | tooling | idea | - | [상세](items/2026-01-01-%s.md) |' "$1" "$1" "$1"; }
# mc_repo <name> <path> <base> <ours> <theirs>: 한 경로의 세 판을 커밋한 저장소를 만들고 경로를 낸다.
mc_repo() {
  local r="$TMP/$1" p="$2"
  git init -q -b master "$r"
  git -C "$r" config user.name rd-test; git -C "$r" config user.email rd-test@example.invalid
  mkdir -p "$r/$(dirname "$p")"
  printf '%s\n' "$3" >"$r/$p"; git -C "$r" add -A; git -C "$r" commit -q -m base
  git -C "$r" checkout -q -b ours; printf '%s\n' "$4" >"$r/$p"; git -C "$r" commit -q -am ours
  git -C "$r" checkout -q -b theirs master; printf '%s\n' "$5" >"$r/$p"; git -C "$r" commit -q -am theirs
  printf '%s\n' "$r"
}
# mc_run <precheck 파일> <repo>: rd_merge_conflicts <repo> ours theirs 를 불러 $OUT·$ERR·$RC 에 담는다.
ERR=""
mc_run() {
  OUT="$(bash -c 'source "$1"; rd_merge_conflicts "$2" ours theirs' _ "$1" "$2" 2>"$2.err")"; RC=$?
  ERR="$(cat "$2.err")"
}
test_precheck_task_state_auto() {
  local r; r="$(mc_repo mc1 rd-workflow-workspace/.lifecycle/task-state 'status=a' 'status=b' 'status=c')"
  mc_run "$SCRIPT_DIR/_merge_precheck.sh" "$r"
  [[ "$RC" -eq 0 && -z "$OUT" ]] && pass "task-state 만 충돌 → rc 0, 경로 없음 (P1)" || fail "P1: rc=$RC out=$OUT err=$ERR"
}
test_precheck_index_merge_fails() {
  local r b; b="$MC_HDR"$'\n'"$(mc_row a)"$'\n<!-- 시작\n끝 -->\n'"$(mc_row b)"
  r="$(mc_repo mc2 "$MC_IDX" "$b" "$b"$'\n'"$(mc_row x)" "$b"$'\n'"$(mc_row y)")"
  mc_run "$SCRIPT_DIR/_merge_precheck.sh" "$r"
  [[ "$RC" -eq 1 && "$OUT" == "$MC_IDX" ]] && pass "병합기 실패 인덱스 → rc 1, 인덱스 경로 출력 (P2)" || fail "P2: rc=$RC out=$OUT err=$ERR"
  [[ "$ERR" == *"rd_merge_conflicts: FUTURE_REQUESTS.md 는 자동 병합할 수 없습니다 —"* ]] && pass "병합기 실패 사유를 stderr 에 냄 (P2)" || fail "P2 stderr: err=$ERR"
}
test_precheck_index_merge_ok() {
  local r; r="$(mc_repo mc3 "$MC_IDX" "$MC_HDR"$'\n'"$(mc_row a)" "$MC_HDR"$'\n'"$(mc_row a)"$'\n'"$(mc_row x)" "$MC_HDR"$'\n'"$(mc_row a)"$'\n'"$(mc_row y)")"
  mc_run "$SCRIPT_DIR/_merge_precheck.sh" "$r"
  [[ "$RC" -eq 0 && -z "$OUT" ]] && pass "서로 다른 행 추가 충돌은 병합기가 풀어 rc 0 (P3)" || fail "P3: rc=$RC out=$OUT err=$ERR"
}
test_precheck_merger_missing() {
  # 설치 배치(scripts/_submodule_common.sh, scripts/lifecycle/_merge_precheck.sh)를 따르되 병합기만 뺍니다.
  local r lib="$TMP/mc4-scripts/lifecycle"
  r="$(mc_repo mc4 "$MC_IDX" "$MC_HDR"$'\n'"$(mc_row a)" "$MC_HDR"$'\n'"$(mc_row a)"$'\n'"$(mc_row x)" "$MC_HDR"$'\n'"$(mc_row a)"$'\n'"$(mc_row y)")"
  mkdir -p "$lib"; cp "$SCRIPT_DIR/_merge_precheck.sh" "$lib/"; cp "$SCRIPT_DIR/../_submodule_common.sh" "$lib/.."
  mc_run "$lib/_merge_precheck.sh" "$r"
  [[ "$RC" -eq 3 ]] && pass "병합기 파일이 없으면 인덱스 충돌은 판정 불가 rc 3 (P4)" || fail "P4: rc=$RC out=$OUT err=$ERR"
}
# gitlink 자동 해소 사례 (G1~G7, spec 2026-11-18-0900 D1-1~D1-3). 상위 저장소(master)와 submodule 의 팀 bare 저장소를 만든다.
#   submodule 커밋은 linked worktree 의 submodule 에서 만들고 push 하지 않는다 — 기본 체크아웃 submodule 과 팀 원격에는 없다.
mg() { git -c user.name=rd-test -c user.email=rd-test@example.invalid -c protocol.file.allow=always "$@"; }
# mc_gl_repo <name> [<submodule 경로>]: 상위 저장소 $TMP/<name>(master 에 submodule 하나)을 만든다.
mc_gl_repo() {
  local r="$TMP/$1" team="$TMP/$1-team.git" seed="$TMP/$1-seed" sp="${2:-sub}"
  git init -q --bare -b master "$team"
  git init -q -b master "$seed"; mg -C "$seed" commit -q --allow-empty -m c0; git -C "$seed" push -q "$team" master 2>/dev/null
  git init -q -b master "$r"
  mg -C "$r" submodule add -q "$team" "$sp" 2>/dev/null
  mg -C "$r" commit -q -m base
}
# mc_gl_wt <repo> <branch> [<start>]: linked worktree $TMP/<repo 이름>-<branch> 를 만들고 submodule 을 초기화한다.
mc_gl_wt() {
  local w="$1-$2"
  git -C "$1" worktree add -q -b "$2" "$w" "${3:-master}" 2>/dev/null
  mg -C "$w" submodule update -q --init 2>/dev/null
}
# mc_gl_ci <submodule dir> <msg>: 빈 커밋을 만들고 OID 를 낸다.
mc_gl_ci() { mg -C "$1" commit -q --allow-empty -m "$2"; git -C "$1" rev-parse HEAD; }
# mc_gl_take <dst submodule> <src submodule> <oid>: src 의 커밋을 받아 detach 로 체크아웃한다.
mc_gl_take() { mg -C "$1" fetch -q "$2" "$3" 2>/dev/null; git -C "$1" checkout -q --detach "$3"; }
# mc_gl_set <worktree> [<경로>]: submodule gitlink 를 커밋한다.
mc_gl_set() { mg -C "$1" add "${2:-sub}"; mg -C "$1" commit -q -m "gitlink ${2:-sub}"; }
# mc_gl_run <repo> [--gitlink-auto]: rd_merge_conflicts <repo> ours theirs 를 불러 $OUT·$ERR·$RC 에 담는다.
#   _state_common.sh 를 먼저 source 한다(호출부가 _lifecycle_common.sh 를 먼저 source 하는 것과 같은 전제).
mc_gl_run() {
  OUT="$(bash -c 'source "$1/../_state_common.sh"; source "$1/_merge_precheck.sh"; rd_merge_conflicts "$2" ours theirs ${3:+"$3"}' _ "$SCRIPT_DIR" "$1" "${2:-}" 2>"$1.err")"; RC=$?
  ERR="$(cat "$1.err")"
}
test_gitlink_desc_and_optin() {
  local r a b; mc_gl_repo gl1; r="$TMP/gl1"
  mc_gl_wt "$r" ours; mc_gl_wt "$r" theirs
  a="$(mc_gl_ci "$r-ours/sub" A)"; mc_gl_set "$r-ours"
  mc_gl_take "$r-theirs/sub" "$r-ours/sub" "$a"; b="$(mc_gl_ci "$r-theirs/sub" B)"; mc_gl_set "$r-theirs"
  git -C "$r/sub" cat-file -e "$a^{commit}" 2>/dev/null && { fail "G1 준비: 기본 체크아웃 submodule 에 A 가 있음"; return; }
  mc_gl_run "$r" --gitlink-auto
  [[ "$RC" -eq 0 && -z "$OUT" ]] && pass "조상·자손 gitlink(작업 worktree 에만 있음) → --gitlink-auto 로 rc 0 (G1)" || fail "G1: rc=$RC out=$OUT err=$ERR"
  mc_gl_run "$r"
  [[ "$RC" -eq 1 && "$OUT" == sub ]] && pass "--gitlink-auto 없으면 조상·자손도 충돌 rc 1 (G3)" || fail "G3: rc=$RC out=$OUT err=$ERR"
}
# pq_merge_check 는 발행 대상 커밋의 archive_publish 가 push 일 때만 gitlink 자동 해소를 켭니다.
# 없으면 새는 실수: 직접 설치 PR(pr) 작업의 큐 요청·허가 판정이 조상·자손 gitlink 충돌을 지워, archive 의 P4 에서야 막힙니다.
test_gitlink_pr_mode_no_auto() {
  local r a; mc_gl_repo gl8; r="$TMP/gl8"
  mc_gl_wt "$r" ours; mc_gl_wt "$r" theirs
  a="$(mc_gl_ci "$r-ours/sub" A)"; mc_gl_set "$r-ours"
  mc_gl_take "$r-theirs/sub" "$r-ours/sub" "$a"; mc_gl_ci "$r-theirs/sub" B >/dev/null; mc_gl_set "$r-theirs"
  pq_mc() { OUT="$(project_root="$1" bash -c 'source "$1"; pq_merge_check ours theirs' _ "$PQ" 2>"$1.err")"; RC=$?; ERR="$(cat "$1.err")"; }
  pq_mc "$r"
  [[ "$RC" -eq 0 && -z "$OUT" ]] && pass "archive_publish 없음(push) → pq_merge_check 가 조상·자손 gitlink 를 자동 해소 rc 0" || fail "push: rc=$RC out=$OUT err=$ERR"
  mkdir -p "$r-theirs/rd-workflow/config"; printf '{"archive_publish":"pr"}\n' >"$r-theirs/rd-workflow/config/workflow.json"
  mg -C "$r-theirs" add rd-workflow/config/workflow.json; mg -C "$r-theirs" commit -q -m pr
  pq_mc "$r"
  [[ "$RC" -eq 1 && "$OUT" == sub ]] && pass "archive_publish=pr → pq_merge_check 가 자동 해소 없이 충돌 rc 1, sub" || fail "pr: rc=$RC out=$OUT err=$ERR"
}
test_gitlink_diverged() {
  local r; mc_gl_repo gl2; r="$TMP/gl2"
  mc_gl_wt "$r" ours; mc_gl_wt "$r" theirs
  mc_gl_ci "$r-ours/sub" A >/dev/null; mc_gl_set "$r-ours"
  mc_gl_ci "$r-theirs/sub" D >/dev/null; mc_gl_set "$r-theirs"
  mc_gl_run "$r" --gitlink-auto
  [[ "$RC" -eq 1 && "$OUT" == sub ]] && pass "갈라진 gitlink → --gitlink-auto 로도 rc 1, sub (G2)" || fail "G2: rc=$RC out=$OUT err=$ERR"
}
# lim_after_start <표식 파일> <상한 초> — 지금 셸이 띄우는 bash 에서 _rd_run_limited 의 상한 시계(`sleep <상한 초>`)를
#   가짜 원격이 표식 파일에 기록을 남긴 뒤에 시작하게 한다. 부하가 크면 git 이 가짜 원격을 띄우기 전에 상한이 먼저 끝나
#   기록을 보는 단언이 빈 값으로 실패한다. 표식을 기다리는 횟수는 끝이 있다 — 원격이 끝내 뜨지 않으면 단언이 실패한다.
#   sleep 함수를 export 하므로 하위 셸에서 부르거나, 쓴 뒤 `unset -f sleep` 으로 되돌린다.
lim_after_start() {
  export LIM_MARK="$1" LIM_S="$2"
  sleep() {
    local i=0
    if [[ "$1" == "$LIM_S" ]]; then
      while [[ ! -s "$LIM_MARK" && "$i" -lt 1200 ]]; do command sleep 0.1; i=$((i + 1)); done
    fi
    command sleep "$@"
  }
  export -f sleep
}
test_gitlink_fetch_timeout() {
  # AC0: 객체가 어디에도 없고 submodule 원격이 응답하지 않으면 상한 안에 rc 3, 하위 프로세스 종료, fetch 는 경로당 한 번.
  local r h0 h1 res t0 el pk="$TMP/gl4.pid" ck="$TMP/gl4.cnt" dk="$TMP/gl4.done"
  mc_gl_repo gl4; r="$TMP/gl4"
  git -C "$r/sub" config remote.origin.uploadpack "echo \$\$ > '$pk'; echo x >> '$ck'; sleep 300 && echo x > '$dk'; git-upload-pack"
  mg -C "$r" branch ours; mg -C "$r" branch theirs
  git -C "$r" checkout -q ours; mg -C "$r" update-index --cacheinfo "160000,1111111111111111111111111111111111111111,sub"; mg -C "$r" commit -q -m o
  git -C "$r" checkout -q theirs; mg -C "$r" update-index --cacheinfo "160000,2222222222222222222222222222222222222222,sub"; mg -C "$r" commit -q -m t
  git -C "$r" checkout -q master; mg -C "$r" submodule update -q 2>/dev/null
  h0="$(git -C "$r" rev-parse master)"; t0=$SECONDS
  res="$(lim_after_start "$ck" 1; RD_MERGE_FETCH_TIMEOUT=1 bash -c '
    source "$1/../_state_common.sh"; source "$1/_merge_precheck.sh"
    s=$SECONDS; rc1=0; rd_merge_gitlink_pick "$2" sub 1111111111111111111111111111111111111111 2222222222222222222222222222222222222222 || rc1=$?
    el=$((SECONDS - s)); kids="$(pgrep -P $$ | tr "\n" " ")"; done1=0; [[ -e "$3" ]] && done1=1
    rc2=0; out="$(rd_merge_conflicts "$2" ours theirs --gitlink-auto)" || rc2=$?
    printf "rc1=%s el=%s done1=%s kids=[%s] rc2=%s out=%s\n" "$rc1" "$el" "$done1" "$kids" "$rc2" "$out"' _ "$SCRIPT_DIR" "$r" "$dk" 2>"$r.err")"
  el=$((SECONDS - t0)); ERR="$(cat "$r.err")"
  h1="$(git -C "$r" rev-parse master)"
  [[ "$res" == "rc1=3 "* ]] && pass "fetch 시간 초과 → pick rc 3 (G4)" || fail "G4 rc: $res err=$ERR"
  # 「무한 대기 없음」 은 벽시계 문턱이 아니라 늦춘 원격의 완료 표식으로 판정한다. 원격은 300초 sleep 뒤에야
  # 표식(dk)을 쓰므로, pick 이 돌아온 시점에 표식이 없으면 그 sleep 을 기다리지 않은 것이다. 표식은 sleep 이
  # 끝까지 돈 경우(&&)에만 쓴다 — sleep 만 중단되고 셸이 살아남아도 표식이 생기지 않는다. 벽시계 문턱(종전 15초)은
  # 부하가 큰 공유 머신에서 넘어 FAIL 했다. 경과(el)는 진단용으로 실패 메시지에만 남긴다. 정밀한 「상한 + 4초」 는
  # git 을 거치지 않는 test_team_publish_common.sh 의 t_run_limited_timeout 이 본다.
  [[ "$res" == *" done1=0 "* ]] && pass "늦춘 원격이 끝나기 전에 반환 — 무한 대기 없음 (G4)" || fail "G4 무한 대기: 전체 ${el}s res=$res"
  [[ "$ERR" == *"rd_merge_conflicts: submodule sub fetch 가 1초 안에 끝나지 않아 중단했습니다"* ]] && pass "초과 안내 한 줄 (G4)" || fail "G4 안내: err=$ERR"
  [[ -s "$pk" ]] && ! kill -0 "$(cat "$pk")" 2>/dev/null && pass "반환 뒤 전송 하위 프로세스가 살아 있지 않음 (G4)" || fail "G4 하위 프로세스: pid=$(cat "$pk" 2>/dev/null)"
  [[ "$res" == *"kids=[]"* ]] && pass "반환 뒤 감시 프로세스가 남지 않음 (G4)" || fail "G4 감시: $res"
  [[ "$res" == *"rc2=1 out=sub" && "$h0" == "$h1" ]] && pass "사전 판정은 그 경로를 충돌로 냄, 기본 브랜치 불변 (G4)" || fail "G4 사전 판정: $res"
  [[ "$(grep -c . "$ck" 2>/dev/null)" == 1 ]] && pass "같은 셸에서 경로당 fetch 한 번 (G4)" || fail "G4 횟수: $(cat "$ck" 2>/dev/null)"
}
test_gitlink_rollback() {
  # AC2c: 기준 X, ours = X 의 자손 B, theirs = X 의 조상 A(롤백) → 자손을 고르지 않는다.
  local r a x; mc_gl_repo gl5; r="$TMP/gl5"
  a="$(mc_gl_ci "$r/sub" A)"; x="$(mc_gl_ci "$r/sub" X)"; git -C "$r/sub" push -q origin HEAD:master 2>/dev/null; mc_gl_set "$r"
  mc_gl_wt "$r" ours; mc_gl_wt "$r" theirs
  mc_gl_ci "$r-ours/sub" B >/dev/null; mc_gl_set "$r-ours"
  git -C "$r-theirs/sub" checkout -q --detach "$a"; mc_gl_set "$r-theirs"
  mc_gl_run "$r" --gitlink-auto
  [[ "$RC" -eq 1 && "$OUT" == sub ]] && pass "롤백 충돌 → --gitlink-auto 로도 rc 1, sub (G5)" || fail "G5: rc=$RC out=$OUT err=$ERR"
}
test_gitlink_crisscross() {
  # AC2e: 병합 기준이 둘이면 조상·자손 gitlink 라도 자동 해소하지 않는다.
  local r a n mt; mc_gl_repo gl6; r="$TMP/gl6"
  git -C "$r" checkout -q -b p master; printf 'p\n' >"$r/p.txt"; mg -C "$r" add p.txt; mg -C "$r" commit -q -m P
  git -C "$r" checkout -q -b q master; printf 'q\n' >"$r/q.txt"; mg -C "$r" add q.txt; mg -C "$r" commit -q -m Q
  git -C "$r" checkout -q master
  mc_gl_wt "$r" ours p; mc_gl_wt "$r" theirs q
  mg -C "$r-ours" merge -q --no-edit q; mg -C "$r-theirs" merge -q --no-edit p
  a="$(mc_gl_ci "$r-ours/sub" A)"; mc_gl_set "$r-ours"
  mc_gl_take "$r-theirs/sub" "$r-ours/sub" "$a"; mc_gl_ci "$r-theirs/sub" B >/dev/null; mc_gl_set "$r-theirs"
  n="$(git -C "$r" merge-base --all ours theirs | grep -c .)"
  mt="$(git -C "$r" merge-tree --write-tree --name-only --no-messages ours theirs 2>/dev/null | sed -n '2,$p')"
  [[ "$n" -eq 2 && "$mt" == sub ]] || { fail "G6 준비: merge-base ${n}개, merge-tree 충돌=[$mt]"; return; }
  mc_gl_run "$r" --gitlink-auto
  [[ "$RC" -eq 1 && "$OUT" == sub ]] && pass "교차 병합 → --gitlink-auto 로도 rc 1, sub (G6)" || fail "G6: rc=$RC out=$OUT err=$ERR"
}
test_gitlink_base_not_gitlink() {
  # 기준의 일반 파일 sub 를 두 줄기가 gitlink 로 바꿈 → 기준 gitlink 없이 판정해 rc 0.
  local r a b; mc_gl_repo gl7 lib; r="$TMP/gl7"
  printf 'f\n' >"$r/sub"; mg -C "$r" add sub; mg -C "$r" commit -q -m "file sub"
  mc_gl_wt "$r" ours; mc_gl_wt "$r" theirs
  a="$(mc_gl_ci "$r-ours/lib" A)"
  mg -C "$r-ours" rm -q sub; mg -C "$r-ours" update-index --add --cacheinfo "160000,$a,sub"; mg -C "$r-ours" commit -q -m "sub gl A"
  mc_gl_take "$r-theirs/lib" "$r-ours/lib" "$a"; b="$(mc_gl_ci "$r-theirs/lib" B)"
  mg -C "$r-theirs" rm -q sub; mg -C "$r-theirs" update-index --add --cacheinfo "160000,$b,sub"; mg -C "$r-theirs" commit -q -m "sub gl B"
  mc_gl_run "$r" --gitlink-auto
  [[ "$RC" -eq 0 && -z "$OUT" ]] && pass "기준이 일반 파일인 gitlink 조상·자손 → rc 0 (G7)" || fail "G7: rc=$RC out=$OUT err=$ERR"
}
test_request_undecidable() {
  local W; W="$(mk_work rq11 pq-j)"
  mkdir -p "$W/rd-workflow/config"
  printf '{"default_branch": "no-such-branch"}\n' >"$W/rd-workflow/config/workflow.json"
  git -C "$W" add -A; git -C "$W" commit -q -m "bad default branch"
  pq "$W" request
  [[ "$RC" -eq 3 && ! -f "$(pqf "$W" pq_dir)/pq-j.req" ]] && pass "판정 불가 → rc 3, 요청 파일 없음 (T5)" || fail "T5: rc=$RC out=$OUT"
}
test_request_caller_lost() {
  local W; W="$(mk_work rq5 pq-e)"
  pqf "$W" "tasks_index_upsert pq-e caller-id=wX:p9" >/dev/null
  pq "$W" request
  local st; st="$(pqf "$W" "pq_get pq-e state")"
  [[ "$RC" -eq 11 && "$st" == user-approval ]] && pass "호출 세션 소실 → rc 11, user-approval" || fail "소실 사례: rc=$RC state=$st out=$OUT"
}
test_request_parks_stray() {
  local W d out; W="$(mk_work rq7 pq-g)"; d="$(pqf "$W" pq_dir)"
  # 처음 정리 뒤에 이 변경 전 코드의 감시가 남긴 조각도 새 요청이 덮어쓰지 않고 보관 폴더로 옮긴다
  #   (처음 정리를 건너뛰어 그 순서를 만든다).
  pqf "$W" 'pq_set pq-g state=done seq=1 head=prev; pq_lock; _pq_dir_fill; _pq_archive_file "$_PQ_DIR_VAL/pq-g.req" pq-g; pq_unlock'
  pqf "$W" "pq_set pq-g notified=done"
  # 조각을 옮기지 못하면(보관 폴더 쓰기 불가) 요청을 받지 않고 조각을 그대로 둔다.
  chmod u-w "$d/done/pq-g"
  out="$(pqf "$W" '_pq_prune_done() { :; }; pq_cmd_request; echo "rc=$?"' 2>&1)"
  chmod u+w "$d/done/pq-g"
  [[ "${out##*$'\n'}" == "rc=1" ]] && grep -qx 'notified=done' "$d/pq-g.req" && ! grep -q '^state=' "$d/pq-g.req" && ! compgen -G "$d/done/pq-g/*.stray" >/dev/null \
    && pass "조각을 보관하지 못하면 재요청을 거부하고 조각을 그대로 둠" || fail "조각 보관 실패: out=$out top=$(tr '\n' ' ' <"$d/pq-g.req" 2>&1)"
  out="$(pqf "$W" '_pq_prune_done() { :; }; pq_cmd_request; echo "rc=$?"' 2>&1)"
  [[ "${out##*$'\n'}" == "rc=0" && "$(pqf "$W" "pq_get pq-g state")" == requested && "$(cat "$d"/done/pq-g/*.req 2>/dev/null | grep -c '^head=prev$')" == 1 ]] && compgen -G "$d/done/pq-g/*.stray" >/dev/null \
    && pass "처음 정리 뒤에 생긴 조각은 새 요청이 보관 폴더로 옮김" || fail "조각 재요청: out=$out top=$(tr '\n' ' ' <"$d/pq-g.req" 2>&1) done=$(ls "$d/done/pq-g" 2>&1)"
}
test_request_duplicate_updates() {
  local W n s1 s2 d; W="$(mk_work rq6 pq-f)"; d="$(pqf "$W" pq_dir)"
  # 같은 slug 의 최근 done 은 새 요청을 쓰기 전에 보관하고, 보관하지 못하면(보관 폴더 자리에 파일) 덮어쓰지 않고 거부한다.
  pqf "$W" "pq_set pq-f state=done seq=1 head=prev"
  mkdir -p "$d/done" && : >"$d/done/pq-f"
  pq "$W" request
  [[ "$RC" -eq 1 && "$(pqf "$W" "pq_get pq-f state")" == done && "$(pqf "$W" "pq_get pq-f head")" == prev ]] \
    && pass "같은 slug 의 done 을 보관하지 못하면 재요청을 거부하고 기록을 그대로 둠" || fail "보관 실패 재요청: rc=$RC out=$OUT"
  rm -f "$d/done/pq-f"
  pq "$W" request; s1="$(pqf "$W" "pq_get pq-f seq")"
  [[ "$RC" -eq 0 && "$(pqf "$W" "pq_get pq-f state")" == requested && "$(cat "$d"/done/pq-f/*.req 2>/dev/null | grep -c '^head=prev$')" == 1 ]] \
    && pass "같은 slug 의 done 은 보관하고 새 요청을 씀" || fail "보관 뒤 재요청: rc=$RC out=$OUT done=$(ls "$d/done/pq-f" 2>&1)"
  pq "$W" request; s2="$(pqf "$W" "pq_get pq-f seq")"
  n="$(ls "$d"/*.req | wc -l | tr -d ' ')"
  [[ "$RC" -eq 0 && "$n" == 1 && "$s2" -gt "$s1" ]] && pass "같은 slug 재요청 → 파일 하나, seq 갱신" || fail "재요청: rc=$RC n=$n seq ${s1}→$s2"
  pqf "$W" "pq_set pq-f state=granted"
  pq "$W" request
  [[ "$RC" -eq 1 && "$(pqf "$W" "pq_get pq-f state")" == granted ]] && pass "granted 상태 재요청 → rc 1" || fail "granted 재요청: rc=$RC out=$OUT"
}

# --- 허가 (D6)
test_next_blocked_by_merge_head() {
  local M; M="$(mk_repo nx1)"
  mkreq "$M" a state=requested seq=1
  : >"$M/.git/MERGE_HEAD"
  pq "$M" next
  local st; st="$(pqf "$M" "pq_get a state")"
  rm -f "$M/.git/MERGE_HEAD"
  [[ "$RC" -eq 1 && "$st" == requested && "$OUT" == *MERGE_HEAD* ]] && pass "MERGE_HEAD → rc 1, 허가 없음" || fail "MERGE_HEAD: rc=$RC state=$st out=$OUT"
  printf 'x\n' >"$M/dirty"
  pq "$M" next
  rm -f "$M/dirty"
  [[ "$RC" -eq 1 && "$(pqf "$M" "pq_get a state")" == requested ]] && pass "기본 체크아웃 미커밋 → rc 1" || fail "미커밋 기본 체크아웃: rc=$RC"
}
test_next_oldest_first() {
  local M; M="$(mk_repo nx2)"
  mkreq "$M" a state=requested seq=2000
  mkreq "$M" b state=requested seq=1000
  pq "$M" next
  if [[ "$RC" -eq 0 && "$(pqf "$M" "pq_get b state")" == granted && "$(pqf "$M" "pq_get a state")" == requested && "$(pqf "$M" pq_slot_get)" == b ]]; then
    pass "가장 오래된 요청 b 허가, 슬롯 b"
  else
    fail "oldest_first: rc=$RC out=$OUT a=$(pqf "$M" "pq_get a state") b=$(pqf "$M" "pq_get b state")"
  fi
  pq "$M" next
  [[ "$RC" -eq 1 && "$OUT" == *b* && "$(pqf "$M" "pq_get a state")" == requested ]] && pass "슬롯 점유 중 두 번째 next → rc 1, 사유에 b" || fail "두 번째 next: rc=$RC out=$OUT"
}
test_next_parallel_single_grant() {
  local M i n=0 gr; M="$(mk_repo nx3)"
  mkreq "$M" a state=requested seq=1
  mkreq "$M" b state=requested seq=2
  # exec 가 없으면 사례가 끊겼을 때 bgclean 이 서브셸만 끝내고 큐 명령이 남는다.
  ( cd "$M" && project_root="$M" exec bash "$PQ" next >/dev/null 2>&1 ) &
  ( cd "$M" && project_root="$M" exec bash "$PQ" next >/dev/null 2>&1 ) &
  wait
  for i in a b; do [[ "$(pqf "$M" "pq_get $i state")" == granted ]] && n=$((n+1)); done
  [[ "$n" -eq 1 ]] && pass "동시 next 두 개 → granted 정확히 하나" || fail "동시 허가: granted ${n}건"
}
test_next_refuses_with_corrupt() {
  local M; M="$(mk_repo nx5)"
  mkreq "$M" a state=requested seq=1
  mkreq "$M" bad state=
  pq "$M" next
  [[ "$RC" -eq 3 && "$(pqf "$M" "pq_get a state")" == requested && -z "$(pqf "$M" pq_slot_get)" && "$OUT" == *"bad.req"* ]] && pass "손상 요청 파일이 있으면 next 는 허가하지 않고 rc 3" || fail "손상 next: rc=$RC out=$OUT"
  # 내용 없는 요청 파일도 손상이다 — 큐를 한 번에 읽는 도우미가 빈 파일을 건너뛰면 허가가 난다.
  rm -f "$(pqf "$M" pq_dir)/bad.req"; : >"$(pqf "$M" pq_dir)/empty.req"
  pq "$M" next
  [[ "$RC" -eq 3 && "$(pqf "$M" "pq_get a state")" == requested && "$OUT" == *"empty.req"* ]] && pass "내용 없는 요청 파일이 있으면 next 는 허가하지 않고 rc 3" || fail "빈 요청 파일 next: rc=$RC out=$OUT"
}
# 읽을 수 없는 요청 파일은 순번을 알 수 없다 — 건너뛰고 뒤 요청을 허가하면 발행 순서가 알림 없이 바뀐다.
test_next_refuses_unreadable() {
  local M f
  if [[ "$(id -u)" -eq 0 ]]; then
    printf 'env-skip: test_publish_queue test_next_refuses_unreadable — root 로 돌면 읽기 권한이 막히지 않음\n' >&4
    printf 'S\n' >>"$TMP/cnt"
    return 0
  fi
  M="$(mk_repo nx6)"
  mkreq "$M" a state=requested seq=1
  mkreq "$M" b state=requested seq=2
  f="$(pqf "$M" pq_dir)/a.req"
  chmod 000 "$f"
  pq "$M" next
  chmod 644 "$f"
  [[ "$RC" -eq 3 && "$(pqf "$M" "pq_get b state")" == requested && -z "$(pqf "$M" pq_slot_get)" && "$OUT" == *"$f"* ]] \
    && pass "앞 요청 파일을 읽을 수 없으면 next 는 뒤 요청을 허가하지 않고 rc 3, 그 파일 경로를 알림" || fail "읽을 수 없는 요청 next: rc=$RC out=$OUT"
  pq "$M" next
  [[ "$RC" -eq 0 && "$(pqf "$M" pq_slot_get)" == a && "$(pqf "$M" "pq_get b state")" == requested ]] \
    && pass "읽기 권한을 되돌리면 앞 요청 a 를 먼저 허가" || fail "권한 복구 뒤 next: rc=$RC out=$OUT"
}
test_approve_user_approval() {
  local M; M="$(mk_repo nx4)"
  mkreq "$M" x state=user-approval seq=1
  mkreq "$M" y state=user-approval seq=2
  pq "$M" approve x
  [[ "$RC" -eq 0 && "$(pqf "$M" "pq_get x state")" == granted && "$(pqf "$M" pq_slot_get)" == x ]] && pass "approve → granted, 슬롯 점유" || fail "approve: rc=$RC out=$OUT"
  pq "$M" approve y
  [[ "$RC" -eq 1 && "$(pqf "$M" "pq_get y state")" == user-approval ]] && pass "슬롯 점유 중 approve → rc 1, 상태 유지" || fail "점유 중 approve: rc=$RC out=$OUT"
  mkreq "$M" z state=requested seq=3
  pqf "$M" pq_slot_clear
  pq "$M" approve z
  [[ "$RC" -eq 1 && "$(pqf "$M" "pq_get z state")" == requested ]] && pass "user-approval 이 아니면 approve 거부" || fail "비대상 approve: rc=$RC out=$OUT"
}

# --- run·recover (D8·D11). archive 대역은 실제 git 병합·tag·push 를 멱등하게 수행한다.
#   PQ_ARCH_WAIT=<표식 파일>  표식이 생길 때까지 대기   REJECT 파일(bare 안)이 있으면 push 거부
cat >"$TMP/archive_double.sh" <<'AEOF'
#!/usr/bin/env bash
echo "called" >>"$PQ_ARCH_LOG"
if [[ -n "${PQ_ARCH_WAIT:-}" ]]; then
  for _i in $(seq 1 3000); do [[ -f "$PQ_ARCH_WAIT" ]] && break; sleep 0.1; done
fi
cd "$PQ_MAIN" || exit 1
git merge-base --is-ancestor "fr/$PQ_SLUG" master 2>/dev/null || git merge -q --no-ff -m merge "fr/$PQ_SLUG" || exit 1
git tag --list "fr/*/$PQ_SLUG" | grep -q . || git tag "fr/t/$PQ_SLUG"
git push -q origin master "fr/t/$PQ_SLUG" 2>&1 || exit 1
AEOF
chmod +x "$TMP/archive_double.sh"

# setup_run <name> <slug>: 작업 worktree $W, 기본 체크아웃 $M, bare $B 를 만들고 대역 환경을 건다.
W=""; M=""; B=""
setup_run() {
  W="$(mk_work "$1" "$2")"; M="$TMP/$1"; B="$TMP/$1.git"
  export RD_PQ_ARCHIVE="$TMP/archive_double.sh" PQ_MAIN="$M" PQ_SLUG="$2" PQ_ARCH_LOG="$TMP/$1.log"
  printf '#!/bin/sh\n[ -f "%s/REJECT" ] && { echo reject >&2; exit 1; }\nexit 0\n' "$B" >"$B/hooks/pre-receive"
  chmod +x "$B/hooks/pre-receive"
}
# mkstate <slug> <state> [k=v...]: W 의 HEAD 를 head 로 하는 요청을 만들고, granted|running|partial 이면 슬롯을 쥔다.
mkstate() {
  local slug="$1" st="$2"; shift 2
  pqf "$W" "pq_set '$slug' state=$st head=$(git -C "$W" rev-parse HEAD) seq=1 worktree='$W' fr-branch=fr/$slug $*"
  case "$st" in granted|running|partial) pqf "$W" "pq_slot_set '$slug'" ;; esac
}
# 시간 상한은 hang 방지로만 쓴다. 생존 역할 프로세스(sleep 600)·표식 대기·waitfor·wait/watch --timeout 은
# 성공 경로에서 사건 즉시 끝나므로 넉넉히 둔다 — 동시 실행 부하(평균 40 이상)에서 한 단계가 30초를 넘어
# sleep 30 이 먼저 끝나 「죽은 pid」 로 판정되거나 8초 대기가 먼저 끝나는 FAIL 이 반복됐다.
logn() { [[ -f "$PQ_ARCH_LOG" ]] && wc -l <"$PQ_ARCH_LOG" | tr -d ' ' || echo 0; }
deadpid() { local p; ( exit 0 ) & p=$!; wait "$p" 2>/dev/null; echo "$p"; }
# waitfor <식>: 최대 약 300초 동안 식이 참이 되길 기다린다.
waitfor() { local i; for i in $(seq 1 3000); do eval "$1" && return 0; sleep 0.1; done; return 1; }
getk() { pqf "$W" "pq_get '$1' $2"; }
# pq_run_bg <표식> <출력 파일> [하위 명령]: 터미널처럼 새 프로세스 그룹에서 INT 기본 처리로 run(또는 그 명령)을 띄우고 표식이 생기길 기다린다.
#   그룹 번호는 부른 쪽의 rp.
pq_run_bg() {
  set -m
  ( cd "$W" && project_root="$W" exec perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' bash "$PQ" "${3:-run}" ) >"$2" 2>&1 &
  rp=$!
  set +m
  waitfor "[[ -e '$1' ]]"
}

test_run_without_grant() {
  setup_run rn1 ra
  mkstate ra requested
  pq "$W" run
  [[ "$RC" -eq 1 && "$(logn)" == 0 ]] && pass "허가 없는 run → rc 1, archive 미호출" || fail "허가 없음: rc=$RC log=$(logn) out=$OUT"
}
# 하위 명령이 모르는 인자를 조용히 무시하지 않는다(FR publish-run-ignores-unknown-args).
#   없으면 새는 실수: 옵션을 확인하려던 rd publish run --help 가 병합·tag·push 까지 끝내는 것, 잘못 적은 취소·승인이 실행되는 것.
test_args_rejected() {
  local c st
  setup_run args1 ra
  mkstate ra granted
  pq "$W" run --help
  [[ "$RC" -eq 0 && "$OUT" == *"사용법: rd publish run"* && "$(getk ra state)" == granted && "$(logn)" == 0 ]] \
    && pass "run --help → rc 0·사용법만, 발행하지 않음" || fail "run --help: rc=$RC state=$(getk ra state) archive=$(logn) out=$OUT"
  pq "$W" run --dry-run
  [[ "$RC" -eq 2 && "$OUT" == *"--dry-run"*"사용법: rd publish run"* && "$(getk ra state)" == granted && "$(logn)" == 0 ]] \
    && pass "run 모르는 인자 → rc 2, 발행하지 않음" || fail "run --dry-run: rc=$RC state=$(getk ra state) archive=$(logn) out=$OUT"
  # 명령마다 인자를 무시하면 상태가 실제로 바뀌는 요청을 두고, 남는 인자와 뒤에 붙은 --help 로 바뀌지 않는지 본다.
  mkreq "$W" cx state=requested seq=2; mkreq "$W" ax state=user-approval seq=3; mkreq "$W" rx state=running run-pid="$(deadpid)" seq=4
  pqf "$W" pq_slot_clear
  for c in cancel:cx:requested approve:ax:user-approval recover:rx:running; do
    st="${c##*:}"; c="${c%:*}"
    pq "$W" "${c%%:*}" "${c#*:}" extra
    [[ "$RC" -eq 2 && "$OUT" == *"extra"*"사용법: rd publish ${c%%:*}"* && "$(getk "${c#*:}" state)" == "$st" ]] \
      && pass "${c%%:*} 남는 인자 → rc 2, 상태 유지" || fail "${c%%:*} extra: rc=$RC state=$(getk "${c#*:}" state) out=$OUT"
    pq "$W" "${c%%:*}" "${c#*:}" --help
    [[ "$RC" -eq 0 && "$OUT" == *"사용법: rd publish ${c%%:*}"* && "$(getk "${c#*:}" state)" == "$st" ]] \
      && pass "${c%%:*} --help → rc 0, 상태 유지" || fail "${c%%:*} --help: rc=$RC state=$(getk "${c#*:}" state) out=$OUT"
  done
  # 빈 값으로 준 slug(조회 결과가 빈 변수)를 생략으로 읽어 현재 작업을 승인·취소하지 않는다. 생략은 전처럼 현재 작업이다.
  mkreq "$W" ra state=user-approval
  for c in approve cancel; do
    pq "$W" "$c" ""
    [[ "$RC" -eq 2 && "$OUT" == *"slug"* && "$(getk ra state)" == user-approval ]] \
      && pass "$c 빈 slug → rc 2, 현재 작업 상태 유지" || fail "$c 빈 slug: rc=$RC state=$(getk ra state) out=$OUT"
  done
  pq "$W" cancel
  [[ "$RC" -eq 0 && "$(getk ra state)" == cancelled ]] && pass "cancel 인자 생략 → 현재 작업 취소" || fail "cancel 생략: rc=$RC state=$(getk ra state) out=$OUT"
  # 잘못된 slug 는 오래된 끝난 요청을 옮기는 등 큐를 건드리기 전에 거부한다.
  local q; q="$(pqf "$W" pq_dir)"; mkreq "$W" old state=done seq=5; age_req "$q/old.req"
  pq "$W" status fr/ra
  [[ "$RC" -eq 2 && -f "$q/old.req" ]] && pass "status 잘못된 slug → rc 2, 큐 그대로" || fail "status 잘못된 slug: rc=$RC req=$(ls "$q") out=$OUT"
}
test_run_twice() {
  setup_run rn2 rb
  mkstate rb granted
  export PQ_ARCH_WAIT="$TMP/rn2.mark"
  ( cd "$W" && project_root="$W" bash "$PQ" run >"$TMP/rn2.out1" 2>&1 ) &
  local first=$!
  if ! waitfor '[[ -n "$(getk rb archive-pgid)" ]]'; then fail "첫 run 이 archive 에 진입하지 못함"; touch "$PQ_ARCH_WAIT"; wait "$first"; return; fi
  local rp; rp="$(getk rb run-pid)"
  pq "$W" run
  local n2; n2="$(logn)"
  touch "$PQ_ARCH_WAIT"; wait "$first"
  if [[ "$RC" -eq 1 && "$OUT" == *"이미 발행 중"* && "$OUT" == *"$rp"* && "$n2" == 1 && "$(logn)" == 1 ]]; then
    pass "발행 중 두 번째 run → rc 1 '이미 발행 중'(pid), archive 1회"
  else
    fail "run 두 번: rc=$RC out=$OUT archive=$(logn) rp=$rp"
  fi
}
test_run_head_changed() {
  setup_run rn3 rc
  mkstate rc granted
  printf 'z\n' >"$W/z.txt"; git -C "$W" add -A; git -C "$W" commit -q -m more
  pq "$W" run
  if [[ "$RC" -eq 1 && "$(getk rc state)" == failed && -z "$(pqf "$W" pq_slot_get)" && "$(logn)" == 0 ]]; then
    pass "허가 뒤 HEAD 변경 → failed, 슬롯 반납, archive 미호출"
  else
    fail "HEAD 변경: rc=$RC state=$(getk rc state) out=$OUT"
  fi
}
test_run_success() {
  setup_run rn4 rd
  mkstate rd granted
  mkreq "$M" nx state=requested seq=99999999999999
  pq "$W" run
  local tag; tag="$(getk rd result-tag)"
  if [[ "$RC" -eq 0 && "$(getk rd state)" == done && -n "$tag" && -z "$(pqf "$W" pq_slot_get)" ]]; then
    pass "run 성공 → done, result-tag 기록, 슬롯 반납"
  else
    fail "run 성공: rc=$RC state=$(getk rd state) tag=$tag out=$OUT"
  fi
  # 끝난 요청은 감시가 알릴 때까지 큐 폴더에 그대로 둔다 — 큐 폴더 바로 아래만 보는 감시(이 변경 전 코드로 도는 호출 세션의
  #   감시 포함)가 결과를 놓치지 않게. 같은 slug 의 run 은 「성공」 으로 거부한다.
  local d; d="$(pqf "$W" pq_dir)"
  pq "$W" run
  grep -qx 'state=done' "$d/rd.req" 2>/dev/null && [[ "$RC" -eq 1 && "$OUT" == *"성공 상태"* ]] \
    && pass "성공한 요청은 알릴 때까지 큐 폴더에 두고 다시 run 하면 성공 상태로 거부" || fail "done 남김: top=$(cat "$d/rd.req" 2>&1) rc=$RC out=$OUT"
  pq "$M" next
  [[ "$RC" -eq 0 && "$(pqf "$M" "pq_get nx state")" == granted ]] && pass "성공 뒤 다음 요청 next 허가" || fail "성공 뒤 next: rc=$RC out=$OUT"
}
test_partial_retry() {
  setup_run rn5 re
  mkstate re granted
  mkreq "$M" nx state=requested seq=99999999999999
  touch "$B/REJECT"
  pq "$W" run
  [[ "$RC" -eq 1 && "$(getk re state)" == partial && "$(pqf "$W" pq_slot_get)" == re ]] && pass "push 거부 → partial, 슬롯 유지" || fail "partial 1: rc=$RC state=$(getk re state) out=$OUT"
  # 첫 부분 완료를 감시가 알렸다고 두고 다시 실행한다 — 재시도의 결과는 같은 상태라도 새로 알려야 한다.
  pqf "$W" "pq_set re notified=partial"
  pq "$W" run
  [[ "$RC" -eq 1 && "$(getk re state)" == partial && "$(pqf "$W" pq_slot_get)" == re ]] && pass "재실행도 거부 → partial 유지" || fail "partial 2: rc=$RC state=$(getk re state) out=$OUT"
  [[ -z "$(getk re notified)" ]] && pass "재실행은 지난 알림 표시를 지워 다시 멈춘 결과를 새로 알리게 함" || fail "재실행 뒤 notified=$(getk re notified)"
  rm -f "$B/REJECT"
  pq "$W" run
  [[ "$RC" -eq 0 && "$(getk re state)" == done ]] && pass "거부 해소 뒤 run → done" || fail "partial 3: rc=$RC state=$(getk re state) out=$OUT"
  pq "$M" next
  [[ "$RC" -eq 0 && "$(pqf "$M" "pq_get nx state")" == granted ]] && pass "복구 완료 뒤 next 허가" || fail "복구 뒤 next: rc=$RC out=$OUT"
}
test_partial_reverify_keeps_slot() {
  setup_run rn6 rf
  mkstate rf partial
  mkreq "$M" nx state=requested seq=99999999999999
  printf 'x\n' >"$M/dirty"
  pq "$W" run
  if [[ "$RC" -eq 1 && "$(getk rf state)" == partial && "$(pqf "$W" pq_slot_get)" == rf && "$(logn)" == 0 ]]; then
    pass "partial 재검증 실패 → partial·슬롯 유지, archive 미호출"
  else
    fail "partial 재검증: rc=$RC state=$(getk rf state) slot=$(pqf "$W" pq_slot_get) out=$OUT"
  fi
  rm -f "$M/dirty"
  pq "$M" next
  [[ "$RC" -eq 1 && "$(pqf "$M" "pq_get nx state")" == requested ]] && pass "슬롯이 유지돼 다른 요청 next 거부" || fail "슬롯 유지 next: rc=$RC out=$OUT"
  pq "$W" run
  [[ "$RC" -eq 0 && "$(getk rf state)" == done ]] && pass "원인 제거 뒤 run → done" || fail "원인 제거 뒤 run: rc=$RC state=$(getk rf state) out=$OUT"
}
# 작업 worktree 가 있는 부분 완료 — recover 는 상태를 바꾸지 않고 run 을 안내한다 (AC4·AC5).
test_partial_recover_with_worktree() {
  setup_run po1 ps1
  mkstate ps1 partial
  mkreq "$M" nx state=requested seq=99999999999999
  pq "$W" recover ps1
  [[ "$RC" -eq 1 && "$(getk ps1 state)" == partial && "$(pqf "$W" pq_slot_get)" == ps1 ]] \
    && pass "worktree 있는 partial recover → 거부, 상태·슬롯 유지" || fail "worktree 있는 partial recover: rc=$RC out=$OUT"
  if core_text "partial recover 거부의 run 안내"; then
    [[ "$OUT" == *"작업 worktree 가 있습니다"*"rd publish run"* ]] && pass "worktree 있는 partial recover 거부문에 run 안내" || fail "partial recover 문구: $OUT"
  fi
  pq "$W" status ps1
  if core_text "partial status 의 run 안내"; then
    [[ "$OUT" == *"→ 작업 worktree($W)에서 rd publish run"* ]] && pass "worktree 있는 partial status → 그 worktree 의 run 안내" || fail "status: $OUT"
  fi
  pq "$M" status nx
  if core_text "앞 요청 partial 의 요청됨 줄"; then
    [[ "$OUT" == *"앞 요청 ps1"*"작업 worktree($W)에서 rd publish run"* ]] && pass "앞 요청이 worktree 있는 partial 이면 요청됨 줄이 그 run 을 가리킴" || fail "대기 사유: $OUT"
  fi
  pq "$M" next
  if core_text "next 거부 문구의 run 안내"; then
    [[ "$RC" -eq 1 && "$OUT" == *"작업 worktree($W)에서 rd publish run"* ]] && pass "next 거부 문구에 run 안내" || fail "next 거부: rc=$RC out=$OUT"
  fi
}
# detached 에서 만든 요청은 fr-branch 가 `HEAD` 다. 다시 detached 로 바꾼 worktree 의 status 가 되돌릴 브랜치를
#   `HEAD` 가 아니라 요청 커밋의 task-state fr-branch 로 안내하는지만 본다.
test_detached_request_branch() {
  setup_run dr1 dd1
  git -C "$W" checkout -q --detach HEAD
  pq "$W" request
  if [[ "$RC" -ne 0 || "$(getk dd1 fr-branch)" != HEAD ]]; then fail "detached 요청 준비: rc=$RC fr-branch=$(getk dd1 fr-branch) out=$OUT"; return; fi
  pq "$M" next
  git -C "$W" checkout -q fr/dd1
  git -C "$W" checkout -q --detach master
  pq "$M" status dd1
  if core_text "detached 요청의 되돌릴 브랜치"; then
    [[ "$OUT" == *"fr 브랜치(fr/dd1)로 되돌린 뒤 그 worktree 에서 rd publish run" && "$OUT" != *"(HEAD)"* ]] && pass "detached 에서 만든 요청의 되돌릴 브랜치는 요청 커밋의 fr 브랜치" || fail "detached 요청 되돌릴 브랜치: $OUT"
  fi
}
# 부분 완료 worktree 에 다른 작업 브랜치가 체크아웃돼 있으면 cancel 이 거부될 run 대신 체크아웃을
#   되돌리는 길을 안내하고, 안내대로 되돌리면 run 이 발행을 마친다.
test_partial_other_checkout() {
  setup_run pc1 pp1
  mkstate pp1 partial
  git -C "$W" checkout -q -b fr/other
  printf 'schema=1\nshort-title=other\nstatus=아카이브 보류\n' >"$W/rd-workflow-workspace/.lifecycle/task-state"
  git -C "$W" commit -q -am other
  local s want="task-state 가 이 작업(pp1)이 아니라 거기서 rd publish run 이 slug 를 정하지 못함 — git -C '$W' status 로 그 worktree 의 체크아웃을 확인해 fr 브랜치(fr/pp1)로 되돌린 뒤 그 worktree 에서 rd publish run 으로 복구"
  s="cancel pp1"
  pq "$M" $s
  if core_text "체크아웃이 다른 partial: $s 안내"; then
    [[ "$OUT" == *"$want"* && "$OUT" != *"작업 worktree($W)에서 rd publish run"* ]] && pass "체크아웃이 다른 partial: $s 가 run 대신 되돌리는 길을 안내" || fail "체크아웃이 다른 partial $s: $OUT"
  fi
  [[ "$(getk pp1 state)" == partial && "$(pqf "$W" pq_slot_get)" == pp1 ]] || fail "안내 명령이 상태·슬롯을 바꿈: state=$(getk pp1 state)"
  git -C "$W" checkout -q fr/pp1
  pq "$W" run
  [[ "$RC" -eq 0 && "$(getk pp1 state)" == done ]] && pass "안내대로 fr 브랜치로 되돌린 뒤 run → done" || fail "되돌린 뒤 run: rc=$RC state=$(getk pp1 state) out=$OUT"
}
# worktree 없는 부분 완료가 실제로는 발행된 경우 — recover 가 done 으로 바꾸고 슬롯을 푼다 (AC1).
test_partial_orphan_recover_published() {
  setup_run po2 ps2
  mkstate ps2 partial
  mkreq "$M" nx state=requested seq=99999999999999
  git -C "$M" merge -q --no-ff -m "merge fr/ps2" fr/ps2 && git -C "$M" tag fr/t/ps2 && git -C "$M" push -q origin master fr/t/ps2 2>/dev/null
  git -C "$M" worktree remove --force "$W"
  # 원격이 응답하지 않으면 발행 여부를 단정하지 않고 상태·슬롯을 그대로 둔다. 원격이 돌아오면 아래 recover 가 성공으로 바꾼다.
  printf '#!/bin/sh\nexec sleep 600\n' >"$TMP/po2-stall"; chmod +x "$TMP/po2-stall"
  git -C "$M" config remote.origin.uploadpack "$TMP/po2-stall"
  RD_LSREMOTE_TIMEOUT=2 pq "$M" recover ps2
  git -C "$M" config --unset remote.origin.uploadpack
  [[ "$RC" -eq 1 && "$OUT" == *"응답하지 않았습니다"*"발행됐는지 확인하지 못했습니다"*"rd publish recover ps2"* && "$OUT" != *"발행되지 않았습니다"* && "$(pqf "$M" "pq_get ps2 state")" == partial && "$(pqf "$M" pq_slot_get)" == ps2 ]] \
    && pass "응답 없는 원격의 orphan recover → 발행 여부를 단정하지 않음, 상태·슬롯 유지" || fail "응답 없는 원격 orphan recover: rc=$RC out=$OUT"
  pq "$M" recover ps2
  if [[ "$RC" -eq 0 && "$(pqf "$M" "pq_get ps2 state")" == done && -z "$(pqf "$M" pq_slot_get)" ]]; then
    pass "worktree 없는 발행 완료 partial recover → done, 슬롯 반납"
  else
    fail "발행 완료 orphan recover: rc=$RC state=$(pqf "$M" "pq_get ps2 state") out=$OUT"
  fi
  pq "$M" next
  [[ "$RC" -eq 0 && "$(pqf "$M" "pq_get nx state")" == granted ]] && pass "recover 뒤 next 가 다음 요청 허가" || fail "recover 뒤 next: rc=$RC out=$OUT"
}
# worktree 없는 부분 완료가 발행되지 않은 경우 — recover 는 바꾸지 않고 cancel 을 안내하고,
# 안내(status)가 recover 를 가리키며, cancel 이 슬롯을 풀고 push 안 된 커밋을 알린다 (AC2·AC3·AC5).
# worktree 경로는 기본 체크아웃 안에 남은 빈 디렉터리로 둔다(발행 완료 사례가 경로가 사라진 경우를 덮는다).
test_partial_orphan_unpublished() {
  setup_run po3 ps3
  # 이전 판이 저장한 사유(고정 run 안내 포함)를 그대로 둔다 — worktree 가 없으면 실행할 수 없는 run 안내가 나오면 안 된다.
  mkstate ps3 partial "'reason=병합됐으나 tag·push 미확인 — rd publish run 으로 복구'"
  mkreq "$M" nx state=requested seq=99999999999999
  git -C "$M" merge -q --no-ff -m "merge fr/ps3" fr/ps3
  git -C "$M" worktree remove --force "$W"
  # 등록이 빠진 빈 디렉터리가 기본 체크아웃 안에 남은 경우 — 바깥 저장소의 작업 트리로 읽혀도 「worktree 없음」 이어야 한다.
  mkdir -p "$M/.worktrees/ps3"; pqf "$M" "pq_set ps3 worktree='$M/.worktrees/ps3'"
  pq "$M" recover ps3
  [[ "$RC" -eq 1 && "$OUT" == *"rd publish cancel ps3"* && "$(pqf "$M" "pq_get ps3 state")" == partial && "$(pqf "$M" pq_slot_get)" == ps3 ]] \
    && pass "worktree 없는 미발행 partial recover → 상태·슬롯 유지, cancel 안내" || fail "미발행 orphan recover: rc=$RC out=$OUT"
  pq "$M" status ps3
  if core_text "worktree 없는 partial status 의 recover 안내"; then
    [[ "$OUT" == *"worktree 없음"*"rd publish recover ps3"* && "$OUT" != *"rd publish run"* ]] && pass "worktree 없는 partial status → recover 안내만(이전 사유의 run 안내 없음)" || fail "orphan status: $OUT"
  fi
  # 작업이 기본 브랜치에 병합된 채 push 되지 않았으면 슬롯을 풀지 않는다 — 풀면 다음 발행이 그 병합까지 push 한다.
  pq "$M" cancel ps3
  if [[ "$RC" -eq 1 && "$(pqf "$M" "pq_get ps3 state")" == partial && "$(pqf "$M" pq_slot_get)" == ps3 && "$OUT" == *"취소하지 않았습니다"*"merge fr/ps3"*"reset --keep 'origin/master'"* ]]; then
    pass "미push 병합이 남은 orphan cancel → 거부, partial·슬롯 유지, 남은 커밋 안내"
  else
    fail "미push 병합 orphan cancel: rc=$RC state=$(pqf "$M" "pq_get ps3 state") out=$OUT"
  fi
  pq "$M" next
  [[ "$RC" -eq 1 && "$(pqf "$M" "pq_get nx state")" == requested ]] && pass "미push 병합이 남은 동안 next 거부" || fail "미push 병합 next: rc=$RC out=$OUT"
  # 미push 목록이 20개를 넘어 잘리면 reset 명령을 내지 않는다 — 화면 밖 커밋까지 되돌리기 때문이다 (리뷰 F12).
  local i; for i in $(seq 1 20); do git -C "$M" commit -q --allow-empty -m "local $i"; done
  pq "$M" cancel ps3
  [[ "$RC" -eq 1 && "$OUT" == *"외 2개"* && "$OUT" != *"reset --keep"* && "$OUT" == *"직접 확인"* ]] && pass "미push 목록이 잘리면 reset 명령 대신 직접 확인 안내" || fail "잘린 목록 안내: rc=$RC out=$OUT"
  git -C "$M" reset -q --keep origin/master
  pq "$M" cancel ps3
  if [[ "$RC" -eq 0 && "$(pqf "$M" "pq_get ps3 state")" == cancelled && -z "$(pqf "$M" pq_slot_get)" ]]; then
    pass "병합을 되돌린 뒤 orphan cancel → cancelled, 슬롯 반납"
  else
    fail "orphan cancel: rc=$RC state=$(pqf "$M" "pq_get ps3 state") out=$OUT"
  fi
  pq "$M" next
  [[ "$RC" -eq 0 && "$(pqf "$M" "pq_get nx state")" == granted ]] && pass "cancel 뒤 next 가 다음 요청 허가" || fail "cancel 뒤 next: rc=$RC out=$OUT"
}
# 발행을 마치기로 한 경우 — 안내대로 worktree 를 다시 만들면 run 이 archive 로 남은 발행을 마친다 (리뷰 F6·F9·F10).
test_partial_orphan_publish_choice() {
  setup_run po4 ps4
  mkstate ps4 partial
  git -C "$M" merge -q --no-ff -m "merge fr/ps4" fr/ps4
  # 디렉터리만 치우고 git 등록은 남긴다(파일 관리자로 휴지통에 옮긴 경우) — 큐는 정리 명령을 내지 않고 확인을 요구한다 (리뷰 F13·F15·F16).
  rm -rf "$W"
  pq "$M" cancel ps4
  [[ "$RC" -eq 1 && "$OUT" == *"git -C '$M' worktree list"*"rd publish recover ps4 를 다시 실행"* && "$OUT" != *"worktree prune"* && "$OUT" != *"worktree remove"* && "$OUT" != *"worktree add"* && "$OUT" != *"push origin"* ]] && pass "등록이 남은 경로는 정리 명령 없이 확인 뒤 recover 재실행을 안내" || fail "등록 남은 안내: rc=$RC out=$OUT"
  # 사람이 등록을 정리한 뒤 다시 물으면 worktree add 안내가 나오고, 그대로 실행하면 발행을 이어 간다.
  git -C "$M" worktree prune
  pq "$M" cancel ps4
  [[ "$RC" -eq 1 && "$OUT" == *"git -C '$M' worktree add '$W' 'fr/ps4'"* && "$OUT" != *"push origin"* ]] && pass "등록 정리 뒤 미push 병합 cancel 거부가 worktree 를 다시 만들어 run 하는 길을 안내(push 명령 없음)" || fail "발행 안내: rc=$RC out=$OUT"
  local cmd; cmd="$(printf '%s\n' "$OUT" | sed -n 's/.*archive.sh 가 마칩니다): //p' | head -1)"
  [[ -n "$cmd" ]] && (cd "$M" && eval "$cmd") >/dev/null 2>&1
  pq "$W" run
  if [[ "$RC" -eq 0 && "$(getk ps4 state)" == done && -z "$(pqf "$W" pq_slot_get)" ]] && git -C "$B" merge-base --is-ancestor "$(git -C "$W" rev-parse HEAD)" master; then
    pass "안내대로 worktree 를 다시 만든 뒤 run → done, 슬롯 반납, 원격 기본 브랜치에 발행"
  else
    fail "다시 만든 worktree 의 run: rc=$RC state=$(getk ps4 state) out=$OUT"
  fi
}
test_recover_alive_pid() {
  setup_run rn7 rg
  # 명령줄에 publish_queue.sh 가 있는 생존 프로세스. 내장 read 로 기다려 자식이 없으므로 lp 만 끝내면 된다
  # (sleep 을 자식으로 두면 프로세스 목록을 못 읽는 환경에서 pkill 이 실패해 sleep 이 남는다). <> 는 EOF 를 막는다.
  mkfifo "$TMP/rn7.fifo"
  bash -c 'read -r -t 600 _; : publish_queue.sh' <>"$TMP/rn7.fifo" & local lp=$!
  mkstate rg running "run-pid=$lp"
  pq "$W" recover rg
  local rc=$RC st; st="$(getk rg state)"
  bgend "$lp"
  [[ "$rc" -eq 1 && "$st" == running ]] && pass "run-pid 생존 → recover 거부, running 유지" || fail "생존 pid: rc=$rc state=$st"
}
test_recover_not_merged() {
  setup_run rn8 rh
  mkstate rh running "run-pid=$(deadpid)" run-token=T
  pq "$W" recover rh
  local rc=$RC
  if [[ "$rc" -eq 0 && "$(getk rh state)" == requested && -z "$(pqf "$W" pq_slot_get)" && -z "$(getk rh run-token)" ]]; then
    pass "미병합 recover → requested, 슬롯 반납, 토큰 비움"
  else
    fail "미병합 recover: rc=$rc state=$(getk rh state) slot=$(pqf "$W" pq_slot_get)"
  fi
  pq "$W" status rh
  [[ "$OUT" != *recover* ]] && pass "recover 뒤 status 에 recover 안내 없음" || fail "status: $OUT"
}
test_recover_orphan_archive() {
  setup_run rn10 rj
  set -m; sleep 600 & local lp=$!; set +m
  local pg; pg="$(ps -o pgid= -p "$lp" | tr -d ' ')"
  mkstate rj running "run-pid=$(deadpid)" "archive-pgid=$pg"
  pq "$W" recover rj
  local rc=$RC st; st="$(getk rj state)"
  bgend "$lp"
  [[ "$rc" -eq 1 && "$st" == running ]] && pass "archive 그룹 생존 → recover 거부" || fail "고아 archive: rc=$rc state=$st out=$OUT"
}
test_recover_lock_owner() {
  setup_run rn11 rk
  sleep 600 & local lp=$!
  mkstate rk running "run-pid=$(deadpid)"
  local ld; ld="$(pqf "$W" tasks_shared_dir)/tasks.lock"
  mkdir "$ld"; printf 'pid=%s\ncmd=archive\nslug=rk\nstarted-at=x\n' "$lp" >"$ld/owner"
  pq "$W" recover rk
  local rc=$RC st; st="$(getk rk state)"
  rm -rf "$ld"; bgend "$lp"
  [[ "$rc" -eq 1 && "$st" == running ]] && pass "tasks 락 owner(archive, 생존) → recover 거부" || fail "락 owner: rc=$rc state=$st out=$OUT"
}
test_exec_refused_after_recover() {
  setup_run rn12 rl
  mkstate rl running "run-pid=$(deadpid)" run-token=T
  pq "$W" recover rl
  local rc=$RC tok; tok="$(getk rl run-token)"
  pq "$W" _exec rl T
  if [[ "$rc" -eq 0 && -z "$tok" && "$RC" -eq 1 && "$(logn)" == 0 ]]; then
    pass "recover 뒤 늦은 _exec → 거부, archive 미진입, run-token 비움"
  else
    fail "recover 뒤 _exec: recover=$rc token=$tok exec=$RC archive=$(logn)"
  fi
}
test_exec_records_pgid_then_recover_refused() {
  setup_run rn13 rm
  mkstate rm running "run-pid=$(deadpid)" run-token=T
  export PQ_ARCH_WAIT="$TMP/rn13.mark"
  set -m
  ( cd "$W" && project_root="$W" bash "$PQ" _exec rm T >/dev/null 2>&1 ) &
  local ep=$!
  set +m
  if ! waitfor '[[ -n "$(getk rm archive-pgid)" ]]'; then
    fail "archive-pgid 대기 시간 초과"; touch "$PQ_ARCH_WAIT"; wait "$ep"; return
  fi
  pq "$W" recover rm
  local rc=$RC st; st="$(getk rm state)"
  touch "$PQ_ARCH_WAIT"; wait "$ep"
  [[ "$rc" -eq 1 && "$st" == running ]] && pass "_exec 가 pgid 기록 → 죽은 run-pid 에도 recover 거부" || fail "pgid 인계: rc=$rc state=$st out=$OUT"
}
test_exec_stale_token_next_generation() {
  setup_run rn14 rn
  mkstate rn running "run-pid=$(deadpid)" run-token=T2 archive-pgid=77777
  pq "$W" _exec rn T
  if [[ "$RC" -eq 1 && "$(logn)" == 0 && "$(getk rn archive-pgid)" == 77777 ]]; then
    pass "옛 토큰 _exec → 거부, archive 미호출, pgid 그대로"
  else
    fail "옛 토큰: rc=$RC archive=$(logn) pgid=$(getk rn archive-pgid)"
  fi
}
test_exec_refused_non_running_state() {
  setup_run rn15 ro
  mkstate ro requested run-token=T
  pq "$W" _exec ro T
  [[ "$RC" -eq 1 && "$(logn)" == 0 ]] && pass "running 이 아닌 상태의 _exec → 거부" || fail "비 running _exec: rc=$RC archive=$(logn)"
}

# --- run 실패 사유 (D8.4)
# 발행 중 Ctrl-C (ctrl-c-ignored-in-lifecycle-scripts). 없으면 새는 실수: archive 는 별도 프로세스 그룹이라 터미널의 INT 가 닿지 않는다 —
#   run 만 죽고 archive 가 병합·push 까지 이어 간다. 사례는 `&` 로 떠서 INT 가 무시된 채라 perl 로 기본 처리로 되돌려 띄운다.
test_run_interrupted() {
  setup_run rnint rint
  mkstate rint granted
  # INT 를 못 받은 archive 는 표식(rnint.go)을 본 뒤 push 로 넘어간다. INT trap 은 실제 archive.sh 와 같다 — 없으면 bash 3.2 는
  #   앞쪽 sleep 이 막 정상으로 끝난 순간에 온 INT 를 버린다. 6000번은 시험이 강제로 끝났을 때 남지 않게 하는 상한이다(waitfor 의 두 배).
  printf '#!/usr/bin/env bash\ntrap "echo 멈춤안내" EXIT\ntrap "trap - INT; kill -INT $$" INT\ntouch "%s"\nn=0\nuntil [[ -e "%s" ]]; do [[ $((n+=1)) -le 6000 ]] || exit 1; sleep 0.1; done\ntouch "%s"\n' \
    "$TMP/rnint.on" "$TMP/rnint.go" "$TMP/rnint.pushed" >"$TMP/rnint.arch"
  chmod +x "$TMP/rnint.arch"
  export RD_PQ_ARCHIVE="$TMP/rnint.arch"
  local rp rc=0 pg hung="" i
  pq_run_bg "$TMP/rnint.on" "$TMP/rnint.out"
  pg="$(getk rint archive-pgid)"
  kill -INT -- "-$rp"
  # 상한에 걸리면 남은 프로세스를 적고, archive 는 표식으로 끝낸 뒤 그래도 도는 run 만 강제로 끝낸다.
  if ! waitfor '! bgalive "$rp"'; then
    hung="$(ps -A -o pid=,pgid=,stat=,command= | awk -v a="$rp" -v b="$pg" '$2 == a || $2 == b')"
    hung="INT 뒤에도 끝나지 않음: ${hung:-남은 프로세스를 찾지 못함}"
    touch "$TMP/rnint.go"
    for i in $(seq 1 300); do bgalive "$rp" || break; sleep 0.1; done
    bgalive "$rp" && kill -KILL -- "-$rp" 2>/dev/null
  fi
  wait "$rp" 2>/dev/null || rc=$?
  kill -0 -- "-$pg" 2>/dev/null && pg="남음" || pg="없음"
  touch "$TMP/rnint.go"
  [[ "$pg" == 남음 ]] && waitfor '[[ -e "$TMP/rnint.pushed" ]]'
  if [[ -z "$hung" && "$rc" -eq 130 && "$pg" == 없음 && ! -e "$TMP/rnint.pushed" && "$(getk rint state)" == failed && -z "$(pqf "$W" pq_slot_get)" ]] \
     && grep -q 멈춤안내 "$TMP/rnint.out"; then
    pass "run 중 Ctrl-C → archive 도 멈추고 안내를 내며, failed·슬롯 반납, 신호로 끝남"
  else
    fail "run 중 Ctrl-C: ${hung:+$hung }rc=$rc archive=$pg pushed=$([[ -e "$TMP/rnint.pushed" ]] && echo yes || echo no) state=$(getk rint state) out=$(cat "$TMP/rnint.out")"
  fi
}
# 발행을 띄우기 전(재검증)과 발행이 끝난 뒤(원격 태그 조회)의 Ctrl-C. 그 git 이 도는 동안 터미널 그룹에 INT 를 보낸다.
#   없으면 새는 실수: 띄우지도 않은 요청이 「발행 중」 으로 남아 다음 발행을 막는 것, 끝난 발행을 실패로 적는 것.
test_run_interrupted_around() {
  local st hold rp rc want got n=0
  mkdir -p "$TMP/rnia.bin"
  printf '#!/usr/bin/env bash\ncase "$*" in *"$PQ_HOLD"*) [[ -e "$PQ_HOLD_ON" ]] || { touch "$PQ_HOLD_ON"; sleep 2; } ;; esac\nexec "%s" "$@"\n' "$(command -v git)" >"$TMP/rnia.bin/git"
  chmod +x "$TMP/rnia.bin/git"
  while IFS='|' read -r st hold want; do
    n=$((n+1)); rc=0
    setup_run "rnia$n" "ria$n"
    mkstate "ria$n" "$st"
    PATH="$TMP/rnia.bin:$PATH" PQ_HOLD="$hold" PQ_HOLD_ON="$TMP/rnia$n.on" pq_run_bg "$TMP/rnia$n.on" "$TMP/rnia$n.out"
    kill -INT -- "-$rp"
    wait "$rp" 2>/dev/null || rc=$?
    got="rc=$rc state=$(getk "ria$n" state) slot=$(pqf "$W" pq_slot_get) archive=$(logn)"
    [[ "$got" == "rc=130 ${want//@/ria$n}" ]] && pass "$st 에서 run, git $hold 도중 Ctrl-C → $want" || fail "$st, git $hold 도중 Ctrl-C: $got out=$(cat "$TMP/rnia$n.out")"
  done <<'EOF_IA'
granted|status --porcelain|state=granted slot=@ archive=0
partial|status --porcelain|state=partial slot=@ archive=0
granted|ls-remote --tags|state=done slot= archive=1
EOF_IA
}
# 승인·허가·취소가 요청 파일을 바꾼 직후(mv)와 큐 락 폴더를 만든 직후(mkdir)의 Ctrl-C.
#   없으면 새는 실수: 「허가됨」 인데 슬롯이 없거나 「취소됨」 인데 슬롯을 쥔 채 남아, 발행도 다음 허가도 막히는 것, 주인 없는 큐 락이 남는 것.
test_grant_interrupted() {
  local cmd tool st rp rc want got n=0
  mkdir -p "$TMP/rngi.bin"
  for tool in mv mkdir; do
    printf '#!/usr/bin/env bash\n"%s" "$@" || exit 1\ncase "$PQ_TOOL ${!#}" in "mv "*.req|"mkdir "*/.lock) [[ -e "$PQ_TOOL_ON" ]] || { touch "$PQ_TOOL_ON"; sleep 2; } ;; esac\nexit 0\n' "$(command -v "$tool")" >"$TMP/rngi.bin/$tool"
    chmod +x "$TMP/rngi.bin/$tool"
  done
  while IFS='|' read -r cmd tool st want; do
    n=$((n+1)); rc=0
    setup_run "rngi$n" "rgi$n"
    mkstate "rgi$n" "$st"
    PATH="$TMP/rngi.bin:$PATH" PQ_TOOL="$tool" PQ_TOOL_ON="$TMP/rngi$n.on" pq_run_bg "$TMP/rngi$n.on" "$TMP/rngi$n.out" "$cmd"
    kill -INT -- "-$rp"
    wait "$rp" 2>/dev/null || rc=$?
    got="rc=$rc state=$(getk "rgi$n" state) slot=$(pqf "$W" pq_slot_get) lock=$([[ -e "$(pqf "$W" pq_dir)/.lock" ]] && echo 남음 || echo 없음) $(grep -oE '승인했습니다|허가했습니다|취소했습니다|중간에 멈췄습니다' "$TMP/rngi$n.out")"
    [[ "$got" == "rc=130 ${want//@/rgi$n}" ]] && pass "$cmd 의 $tool 직후 Ctrl-C → $want" || fail "$cmd 의 $tool 직후 Ctrl-C: $got out=$(cat "$TMP/rngi$n.out")"
  done <<'EOF_GI'
approve|mv|user-approval|state=granted slot=@ lock=없음 승인했습니다
next|mv|requested|state=granted slot=@ lock=없음 허가했습니다
cancel|mv|granted|state=cancelled slot= lock=없음 취소했습니다
cancel|mkdir|granted|state=granted slot=@ lock=없음 중간에 멈췄습니다
EOF_GI
}
test_run_failed_reason_last_line() {
  setup_run rn16 rp
  mkstate rp granted
  printf '#!/usr/bin/env bash\necho "시작"\necho "merge 실패 — conflict resolve 후 재실행"\necho\nexit 1\n' >"$TMP/rn16.arch"
  chmod +x "$TMP/rn16.arch"
  export RD_PQ_ARCHIVE="$TMP/rn16.arch"
  pq "$W" run
  local why; why="$(getk rp reason)"
  if [[ "$RC" -eq 1 && "$(getk rp state)" == failed && "$why" == *"종료 코드 1"* && "$why" == *"merge 실패 — conflict resolve 후 재실행"* && "$OUT" == *"conflict resolve"* ]]; then
    pass "archive 실패 → failed, 사유에 종료 코드와 마지막 출력 줄(터미널에도 출력)"
  else
    fail "실패 사유: rc=$RC reason=$why out=$OUT"
  fi
}

# --- wait·watch (D9·D13). 백그라운드 프로세스는 --timeout 으로 스스로 끝나고 사례가 wait 로 거둔다. 거두기 전에 사례가 끊기면 bgclean 이 끝낸다.
bgrun() {  # <repo> <out> <args...>: 큐 명령을 백그라운드로 실행하고 pid 를 BGPID 에 담는다.
  # exec 로 BGPID 가 곧 큐 명령이 되게 한다. bgend 가 프로세스 목록 없이 그 PID 만으로 끝낸다.
  local repo="$1" out="$2"; shift 2
  ( cd "$repo" && project_root="$repo" exec bash "$PQ" "$@" >"$out" 2>&1 ) &
  BGPID=$!
}
# runlim <초> <repo> <args...>: 상한 안에 끝나지 않으면 죽이고 RC=124. 출력은 $OUT.
runlim() {
  local lim="$1" repo="$2" f i p; shift 2
  f="$(mktemp "$TMP/rl.XXXXXX")" || { RC=125; OUT="mktemp 실패"; return 1; }
  bgrun "$repo" "$f" "$@"; p=$BGPID
  for i in $(seq 1 $((lim*10))); do bgalive "$p" || break; sleep 0.1; done
  if bgalive "$p"; then bgend "$p"; RC=124; else wait "$p"; RC=$?; fi
  OUT="$(cat "$f")"
}
test_wait_wakes_on_grant() {
  local W2 M2 rc; W2="$(mk_work wt1 wa)"; M2="$TMP/wt1"
  mkreq "$W2" wa state=requested seq=1 "worktree='$W2'" fr-branch=fr/wa
  bgrun "$W2" "$TMP/wt1.out" wait --timeout 600; local p=$BGPID
  sleep 0.5
  pq "$M2" next
  wait "$p"; rc=$?
  if [[ "$rc" -eq 0 && "$(cat "$TMP/wt1.out")" == *"허가됨: wa — "* ]]; then
    pass "wait → next 허가에 깨어 rc 0, 허가됨 보고"
  else
    fail "wait 허가: rc=$rc out=$(cat "$TMP/wt1.out") next=$OUT"
  fi
  if core_text "wait 허가 보고의 run 안내"; then
    [[ "$(cat "$TMP/wt1.out")" == *"허가됨: wa — 작업 worktree($W2)에서 rd publish run"* ]] && pass "wait 허가 보고에 그 worktree 의 rd publish run" || fail "wait 허가 문구: out=$(cat "$TMP/wt1.out")"
  fi
}
test_wait_timeout() {
  local W2 rc out; W2="$(mk_work wt2 wb)"
  mkreq "$W2" wb state=requested seq=1
  # --timeout 을 지키지 않으면 runlim 이 죽여 rc 124 가 된다. 상한은 hang 방지라 부하에서 걸리지 않게 넉넉히 둔다
  runlim 600 "$W2" wait --timeout 1; rc=$RC; out="$OUT"
  if [[ "$rc" -eq 4 && "$out" == *"큐 확인을 요청"* ]]; then
    pass "wait --timeout 1 → rc 4, 호출 세션 확인 안내"
  else
    fail "wait 시간 초과: rc=$rc out=$out"
  fi
}
test_wait_caller_lost() {
  local W2 rc; W2="$(mk_work wt3 wc)"
  pqf "$W2" "tasks_index_upsert wc caller-id=wX:p9" >/dev/null
  mkreq "$W2" wc state=requested seq=1 bypass-gitlink=gx bypass-basis=bx
  bgrun "$W2" "$TMP/wt3.out" wait --timeout 600; local p=$BGPID
  wait "$p"; rc=$?
  if [[ "$rc" -eq 11 && "$(getk_in "$W2" wc state)" == user-approval && "$(cat "$TMP/wt3.out")" == *"rd publish approve"* ]]; then
    pass "wait 중 호출 세션 소실 → rc 11, user-approval, 승인 안내"
  else
    fail "wait 소실: rc=$rc state=$(getk_in "$W2" wc state) out=$(cat "$TMP/wt3.out")"
  fi
  [[ "$(cat "$TMP/wt3.out")" == *"--allow-gitlink-drop (사유: gx) · 근거: bx"* ]] && pass "표시:wait 소실" || fail "표시:wait 소실: $(cat "$TMP/wt3.out")"
}
getk_in() { pqf "$1" "pq_get '$2' $3"; }
# 감시 생존 표시 (publish-wait-no-watch-liveness)
test_request_watch_warning() {
  local W W2 ww; W="$(mk_work rw1 pw-a)"
  set_beat_at "$W" none
  pq "$W" request; ww="$(getk_in "$W" pw-a watch-warned)"
  [[ "$RC" -eq 0 && "$OUT" == *"호출 세션의 감시가 없습니다 (생존 표시 없음)"* && "$ww" == none ]] \
    && pass "감시 없음 → request rc 0 + 경고, 알린 공백 기록" || fail "request 감시 없음: rc=$RC ww=$ww out=$OUT"
  W2="$(mk_work rw2 pw-b)"
  pq "$W2" request
  [[ "$RC" -eq 0 && "$OUT" != *"감시가 없습니다"* ]] && pass "감시 있음 → request 경고 없음" || fail "request 감시 있음: rc=$RC out=$OUT"
}
test_wait_watch_gone() {
  local W rc out; W="$(mk_work rw3 pw-c)"
  mkreq "$W" pw-c state=requested seq=1
  set_beat_at "$W" 1000
  runlim 600 "$W" wait --timeout 300; rc=$RC; out="$OUT"
  if [[ "$rc" -eq 5 && "$out" == *"호출 세션의 감시가 없습니다"* && "$(getk_in "$W" pw-c state)" == requested ]]; then
    pass "wait 중 감시 낡음 → rc 5, 경고, 요청은 requested 그대로"
  else
    fail "wait 감시 낡음: rc=$rc state=$(getk_in "$W" pw-c state) out=$out"
  fi
  # 같은 공백으로 다시 띄운 wait 는 곧바로 끝나지 않고 기다린다
  runlim 600 "$W" wait --timeout 1; rc=$RC
  [[ "$rc" -eq 4 ]] && pass "같은 감시 공백은 다시 띄운 wait 가 기다림" || fail "같은 공백 재대기: rc=$rc out=$OUT"
}
test_watch_no_default_timeout() {
  # 시한 유무는 실제로 기다리지 않고 가린다. sleep 대역이 부를 때마다 SECONDS 를 4000초 앞당기고, 5번째에 끝낸다.
  # 기본 시한(옛 3600초)이 있으면 두 번째 반복에서 rc 4 로 끝나 대역 끝 표식이 나오지 않는다.
  local M2 out who; M2="$(mk_repo rw4)"
  out="$(pqf "$M2" 'n=0; sleep() { n=$((n+1)); [[ $n -ge 5 ]] && { echo STUB-END; exit 0; }; SECONDS=$((SECONDS+4000)); }; pq_cmd_watch' 2>&1)"
  who="$(sed -n 's/^who=//p' "$(pqf "$M2" pq_dir)/WATCH" 2>/dev/null)"
  [[ "$out" == *STUB-END* && "$out" != *"변화 없음"* && "$who" == watch ]] \
    && pass "watch 인자 없음 → 시한 없이 계속 돌고 생존 표시를 남김" || fail "watch 기본 시한: who=$who out=$out"
}
test_watch_on_request() {
  local M2 rc; M2="$(mk_repo wt4)"
  bgrun "$M2" "$TMP/wt4.out" watch --timeout 600; local p=$BGPID
  sleep 0.5
  mkreq "$M2" r1 state=requested seq=1
  wait "$p"; rc=$?
  if [[ "$rc" -eq 0 && "$(cat "$TMP/wt4.out")" == *"rd publish next"* && "$(cat "$TMP/wt4.out")" == *"watch"* ]]; then
    pass "watch → 새 요청에 rc 0, 출력에 rd publish next 와 반복 안내"
  else
    fail "watch 요청: rc=$rc out=$(cat "$TMP/wt4.out")"
  fi
}
test_watch_on_result() {
  local M2 rc d; M2="$(mk_repo wt5)"; d="$(pqf "$M2" pq_dir)"
  # 감시가 없던 사이에 끝나 오래된 결과는 알리지 않고 보관 폴더로 옮긴다(지우지 않음). 옮기지 못해도(보관 폴더 자리에 파일)
  #   알리지 않고 그대로 둔다.
  mkreq "$M2" old state=done seq=0; age_req "$d/old.req"
  mkreq "$M2" stale state=done seq=0; age_req "$d/stale.req"; mkdir -p "$d/done" && : >"$d/done/stale"
  mkreq "$M2" a state=running seq=1
  pqf "$M2" "pq_slot_set a"
  bgrun "$M2" "$TMP/wt5.out" watch --timeout 600; local p=$BGPID
  sleep 0.5
  mkreq "$M2" a state=done
  pqf "$M2" pq_slot_clear
  wait "$p"; rc=$?
  if [[ "$rc" -eq 0 && "$(cat "$TMP/wt5.out")" == *"성공"* ]]; then
    pass "watch → 슬롯 요청이 done 이 되면 rc 0"
  else
    fail "watch 결과: rc=$rc out=$(cat "$TMP/wt5.out")"
  fi
  if core_text "watch 결과 줄의 → 다음 행동"; then
    [[ "$(cat "$TMP/wt5.out")" == *"발행 결과 a: 성공 → 없음"* ]] && pass "watch 결과 줄의 → 다음 행동" || fail "watch 결과 다음 행동: $(cat "$TMP/wt5.out")"
  fi
  [[ ! -f "$d/old.req" && "$(cat "$TMP/wt5.out")" != *"발행 결과 old"* ]] && compgen -G "$d/done/old/*.req" >/dev/null \
    && pass "watch 는 오래된 done 을 알리지 않고 보관 폴더로 옮김" || fail "오래된 done: top=$([[ -f "$d/old.req" ]] && echo 남음) done=$(ls "$d/done" 2>&1) out=$(cat "$TMP/wt5.out")"
  [[ -f "$d/stale.req" && "$(cat "$TMP/wt5.out")" != *"발행 결과 stale"* ]] && ! grep -q '^notified=' "$d/stale.req" \
    && pass "watch 는 옮기지 못한 오래된 done 도 알리지 않고 그대로 둠" || fail "옮기지 못한 오래된 done: top=$(cat "$d/stale.req" 2>&1) out=$(cat "$TMP/wt5.out")"
  # 보관을 기다리는 오래된 done 은 status 목록에 내지 않고, status <slug> 로는 보인다.
  local lst one; pq "$M2" status; lst="$OUT"; pq "$M2" status stale; one="$OUT"
  [[ "$lst" != *"stale"* && "$one" == *"stale"*"성공"* ]] && pass "보관을 기다리는 오래된 done 은 status 목록에서 빼고 status <slug> 로 보임" || fail "목록: $lst / slug: $one"
  rm -f "$d/done/stale"; pq "$M2" status
  [[ ! -f "$d/stale.req" ]] && compgen -G "$d/done/stale/*.req" >/dev/null && pass "막힌 보관이 풀리면 다음 정리가 원본을 보관" || fail "다음 정리: top=$([[ -f "$d/stale.req" ]] && echo 남음) done=$(ls "$d/done/stale" 2>&1)"
}
test_watch_result_between_watches() {
  local M2 rc1 rc2 out1 out2; M2="$(mk_repo wt6)"
  mkreq "$M2" a state=requested seq=1
  pq "$M2" next
  mkreq "$M2" a state=done
  pqf "$M2" pq_slot_clear
  # runlim 은 hang 방지용이다. 결과는 watch 자체 상한(--timeout)이 정하므로, 모든 사례를 한꺼번에 띄우는
  # 부하에서 걸리지 않게 넉넉히 둔다(5초는 부하 16, 20초는 부하 40 이상에서 먼저 걸렸다)
  runlim 600 "$M2" watch --timeout 3; rc1=$RC; out1="$OUT"
  runlim 600 "$M2" watch --timeout 1; rc2=$RC; out2="$OUT"
  if [[ "$rc1" -eq 0 && "$out1" == *a* && "$out1" == *"성공"* && "$rc2" -eq 4 ]]; then
    pass "감시 사이에 끝난 결과를 다음 watch 가 즉시 보고하고 두 번 보고하지 않음"
  else
    fail "watch 사이 결과: rc1=$rc1 out1=$out1 rc2=$rc2 out2=$out2"
  fi
}
test_watch_claim_rechecks() {
  local M d out; M="$(mk_repo wcl)"; d="$(pqf "$M" pq_dir)"
  # 감시가 읽은 뒤 요청이 바뀌었거나(상태·seq) 다른 감시가 먼저 알렸으면 알리지 않고, 없는 요청 파일을 만들지 않는다.
  mkreq "$M" c state=done seq=7
  # 알리는 순간의 시각으로 끝난 지 한 시간이 된 done 은 알리지 않는다(락을 기다리는 사이에 한 시간이 지난 경우).
  mkreq "$M" e state=done seq=3
  awk -v t="$(( $(date +%s) - 3600 ))" 'index($0,"done-at=")==1{print "done-at=" t; next}{print}' "$d/e.req" >"$d/e.req.n" && mv "$d/e.req.n" "$d/e.req"
  out="$(pqf "$M" 'pq_lock; _pq_claim_result c partial 7; echo "s=$?"; _pq_claim_result c done 6; echo "q=$?"; _pq_claim_result c done 7; echo "a=$?"; _pq_claim_result c done 7; echo "b=$?"; _pq_claim_result gone done 1; echo "g=$?"; _pq_claim_result e done 3; echo "e=$?"; pq_unlock')"
  if [[ "$out" == *"s=1"* && "$out" == *"q=1"* && "$out" == *"a=0"* && "$out" == *"b=1"* && "$out" == *"g=1"* && "$out" == *"e=1"* && ! -e "$d/gone.req" ]] \
    && grep -qx 'state=done' "$d/c.req" && [[ "$(grep -c '^notified=done$' "$d/c.req")" == 1 ]] && ! grep -q '^notified=' "$d/e.req"; then
    pass "감시는 락 안에서 읽은 요청 그대로일 때만 한 번 알리고 없는 요청 파일을 만들지 않음"
  else
    fail "알림 재확인: out=$out c=$(cat "$d/c.req" 2>&1) gone=$([[ -e "$d/gone.req" ]] && cat "$d/gone.req")"
  fi
  # 감시가 락을 기다리는 사이에 한 시간이 되면 알리지 않는다 — 락 전 3599초, 락을 쥔 뒤 3600초가 되도록 시각을 돌린다.
  local M3 d3; M3="$(mk_repo wcl2)"; d3="$(pqf "$M3" pq_dir)"
  mkreq "$M3" edge state=done seq=4
  awk 'index($0,"done-at=")==1{print "done-at=1999996401"; next}{print}' "$d3/edge.req" >"$d3/edge.req.n" && mv "$d3/edge.req.n" "$d3/edge.req"
  printf '2000000000\n' >"$TMP/wcl2.clk"
  out="$(CLK="$TMP/wcl2.clk" pqf "$M3" 'date() { if [[ "${1:-}" == +%s ]]; then cat "$CLK"; else command date "$@"; fi; }
    eval "real_pq_lock() $(declare -f pq_lock | sed 1d)"
    pq_lock() { real_pq_lock || return 1; printf "2000000001\n" >"$CLK"; }
    _pq_watch_scan; echo "rc=$?"')"
  [[ "$out" != *"발행 결과 edge"* && "$out" == *"rc=1"* ]] && ! grep -q '^notified=' "$d3/edge.req" \
    && pass "감시가 락을 기다리는 사이에 한 시간이 된 done 은 알리지 않음" || fail "락 대기 중 만료: out=$out file=$(tr '\n' ' ' <"$d3/edge.req" 2>&1)"
}
check_no_input_injection() {
  if grep -qE '^(herdr agent prompt|herdr pane send-text|hc send|herdr .*send-text|herdr .*agent prompt)' "$CALLS"; then
    fail "입력 주입 호출 기록: $(grep -E 'prompt|send' "$CALLS" | head -3 | tr '\n' ' ')"
  else
    pass "herdr·hc 대역이 prompt·send-text·send 호출을 받지 않음"
  fi
}

# 통합: 실제 archive.sh 가 「병합 뒤 push 거부 → 중단 → recover → 재실행(병합 건너뛰고 tag·push)」 을 통과하는지.
# 실제 archive.sh 재실행 경로를 검증하는 유일한 사례라 수 초의 비용을 감수한다(예산 15초).
test_real_archive_partial_recovery() {
  export HERDR_ENV= HC_TERMINAL_ID= ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE= RD_CHILD_SESSION=1
  unset project_root TASK_STATE_PATH
  local REPO="$TMP/int" BARE="$TMP/int.git" WT slug=alpha out
  mkdir -p "$REPO/rd-workflow"; cp -R "$SCRIPT_DIR/.." "$REPO/rd-workflow/scripts"
  git init -q -b main "$REPO"; git init -q --bare -b main "$BARE"
  git -C "$REPO" config user.email t@t; git -C "$REPO" config user.name t
  mkdir -p "$REPO/rd-workflow-workspace/.lifecycle" "$REPO/rd-workflow-workspace/backlog/items"
  cp "$TEMPLATE_GITIGNORE" "$REPO/.gitignore"
  bash -c "source '$SCRIPT_DIR/_lifecycle_common.sh'; emit_current_task_baseline" >"$REPO/CURRENT_TASK.md"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=null\n' >"$REPO/rd-workflow-workspace/.lifecycle/task-state"
  printf '# Change Request\n\n## Source FR\n-\n' >"$REPO/REQUEST.md"
  git -C "$REPO" add -A; git -C "$REPO" commit -q -m seed
  git -C "$REPO" remote add origin "$BARE"; git -C "$REPO" push -q origin main 2>/dev/null
  bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title "$slug" --size large --source-fr - >/dev/null 2>&1 || { fail "통합: promote 실패"; return; }
  WT="$REPO/.worktrees/$slug"
  printf 'work\n' >"$WT/src-alpha.txt"; git -C "$WT" add -A; git -C "$WT" commit -q -m impl
  sed -i.bak 's/^status=.*/status=아카이브 보류/' "$WT/rd-workflow-workspace/.lifecycle/task-state" && rm -f "$WT/rd-workflow-workspace/.lifecycle/task-state.bak"
  git -C "$WT" add -A; git -C "$WT" commit -q -m status
  printf '#!/usr/bin/env bash\nexec bash rd-workflow/scripts/lifecycle/archive.sh --force-skip-review-check 테스트 --allow-status-mismatch 테스트\n' >"$TMP/int-wrap.sh"
  chmod +x "$TMP/int-wrap.sh"
  printf '#!/bin/sh\n[ -f "%s/REJECT" ] && { echo reject >&2; exit 1; }\nexit 0\n' "$BARE" >"$BARE/hooks/pre-receive"
  chmod +x "$BARE/hooks/pre-receive"
  export RD_PQ_ARCHIVE="$TMP/int-wrap.sh"
  PQ="$REPO/rd-workflow/scripts/lifecycle/publish_queue.sh"
  pqf "$WT" "pq_set $slug state=granted head=$(git -C "$WT" rev-parse HEAD) seq=1 worktree='$WT' fr-branch=fr/$slug; pq_slot_set $slug"
  # 1. push 거부 → partial, 슬롯 유지
  touch "$BARE/REJECT"
  pq "$WT" run
  [[ "$RC" -eq 1 && "$(pqf "$WT" "pq_get $slug state")" == partial && "$(pqf "$WT" pq_slot_get)" == "$slug" ]] \
    && pass "통합 1: 병합 뒤 push 거부 → partial, 슬롯 유지" || fail "통합 1: rc=$RC state=$(pqf "$WT" "pq_get $slug state") out=$OUT"
  # 2. 병합 뒤 push 전 중단을 흉내 → recover → partial
  pqf "$WT" "pq_set $slug state=running run-pid=999999 run-token=T archive-pgid="
  pq "$WT" recover "$slug"
  [[ "$RC" -eq 0 && "$(pqf "$WT" "pq_get $slug state")" == partial && "$(pqf "$WT" pq_slot_get)" == "$slug" ]] \
    && pass "통합 2: running 중단 → recover → partial(슬롯 유지)" || fail "통합 2: rc=$RC state=$(pqf "$WT" "pq_get $slug state") out=$OUT"
  if core_text "통합 2 recover 의 run 복구 안내"; then
    [[ "$OUT" == *"복구: 부분 완료 — 작업 worktree($WT)에서 rd publish run 으로 복구"* ]] && pass "통합 2: recover 출력에 부분 완료 복구 안내" || fail "통합 2 문구: out=$OUT"
  fi
  # 3. 거부 해소 → 실제 archive.sh 재실행이 tag·push 만 하고 done
  rm -f "$BARE/REJECT"
  pq "$WT" run
  if [[ "$RC" -eq 0 && "$(pqf "$WT" "pq_get $slug state")" == done && -n "$(git -C "$BARE" tag --list "fr/*/$slug")" ]]; then
    pass "통합 3: 재실행이 병합을 건너뛰고 tag·push → done, 원격에 tag"
  else
    fail "통합 3: rc=$RC state=$(pqf "$WT" "pq_get $slug state") tag=$(git -C "$BARE" tag --list) out=$OUT"
  fi
  # 4. 다음 요청 허가
  pqf "$REPO" "pq_set beta state=requested seq=99999999999999"
  pq "$REPO" next
  [[ "$RC" -eq 0 && "$(pqf "$REPO" "pq_get beta state")" == granted ]] && pass "통합 4: 복구 완료 뒤 다음 요청 next 허가" || fail "통합 4: rc=$RC out=$OUT"
}

# 공용 저장소 R 을 쓰는 사례는 순서가 있어 한 서브셸에서 차례로 돌고, 나머지는 사례마다 병렬로 돈다.
# PQ_TEST_ONLY=<함수명> 이면 그 사례만 돈다(변이 확인용).
# --- final diff review 002 보완: 대기 사유 표시·ps 실패 (F2·F3)
test_status_wait_reason() {
  local Q; Q="$(mk_repo sw)"
  mkreq "$Q" sa state=requested seq=1
  mkreq "$Q" sb state=granted seq=2
  pqf "$Q" "pq_slot_set sb"
  pq "$Q" status sa
  [[ "$OUT" == *"앞 요청 sb 가 허가됨"*"→ 앞 발행이 끝나면"* ]] && pass "status: 슬롯 점유 사유와 다음 행동" || fail "슬롯 대기 사유: $OUT"
  pqf "$Q" pq_slot_clear
  printf 'y\n' >"$Q/dirty.txt"
  pq "$Q" status sa
  [[ "$OUT" == *"기본 체크아웃에 미커밋 변경"*"→ 기본 체크아웃을 커밋"* ]] && pass "status: 기본 체크아웃 미커밋 사유와 다음 행동" || fail "미커밋 대기 사유: $OUT"
}
# ps 가 실패하는 환경(샌드박스 등)의 대역 PATH
mk_psfail() { mkdir -p "$TMP/psfail"; printf '#!/bin/sh\necho "ps: Operation not permitted" >&2\nexit 1\n' >"$TMP/psfail/ps"; chmod +x "$TMP/psfail/ps"; }
mk_psfail
test_recover_ps_fail() {
  setup_run rn17 rq
  sleep 600 & local lp=$!
  mkstate rq running "run-pid=$lp"
  OUT="$(cd "$W" && PATH="$TMP/psfail:$PATH" project_root="$W" bash "$PQ" recover rq 2>&1)"; RC=$?
  local st slot; st="$(getk rq state)"; slot="$(pqf "$W" pq_slot_get)"
  bgend "$lp"
  [[ "$RC" -eq 3 && "$st" == running && "$slot" == rq ]] && pass "생존 pid 의 ps 실패 → recover 판정 불가(3), 슬롯 유지" || fail "ps 실패 recover: rc=$RC state=$st slot=$slot out=$OUT"
}
test_exec_ps_fail() {
  setup_run rn18 rr
  mkstate rr running "run-pid=$(deadpid)" run-token=T
  OUT="$(cd "$W" && PATH="$TMP/psfail:$PATH" project_root="$W" bash "$PQ" _exec rr T 2>&1)"; RC=$?
  [[ "$RC" -eq 1 && "$(logn)" == 0 && -z "$(getk rr archive-pgid)" ]] && pass "ps 실패로 pgid 가 없으면 _exec 가 archive 에 들어가지 않음" || fail "ps 실패 _exec: rc=$RC archive=$(logn) pgid=$(getk rr archive-pgid) out=$OUT"
}

# --- 큐의 archive 우회 옵션 (publish-location-docs 변경 2)
BP_R1=$'sq\'s "병합" $HOME `x`'
BP_BASIS='2026-11-07 주성님 — "건너뛰어"'
test_request_bypass_rejects() {
  local W; W="$(mk_work rq20 pq-x)"
  rej() {
    local n="$1"; shift
    rm -f "$(pqf "$W" pq_dir)/pq-x.req"
    pq "$W" request "$@"
    if [[ "$RC" -eq 2 && ! -f "$(pqf "$W" pq_dir)/pq-x.req" ]]; then pass "거부:$n"; else fail "거부:$n rc=$RC out=$OUT"; fi
  }
  rej unknown --bogus
  rej no-reason --basis x --allow-gitlink-drop
  rej dash-reason --allow-gitlink-drop -x --basis y
  rej empty-reason --allow-gitlink-drop "" --basis x
  rej empty-basis --allow-gitlink-drop a --basis ""
  rej blank-reason --allow-gitlink-drop "  " --basis x
  rej multiline-reason --allow-gitlink-drop $'a\nb' --basis x
  rej multiline-basis --allow-gitlink-drop a --basis $'x\ny'
  rej no-basis --allow-gitlink-drop a
  rej basis-only --basis x
  rej duplicate --allow-gitlink-drop a --allow-gitlink-drop b --basis x
  rej status-mismatch --allow-status-mismatch a --basis x
  [[ "$OUT" == *"archive.sh --allow-status-mismatch"* ]] && pass "거부:status-mismatch 안내" || fail "거부:status-mismatch 안내 문구 없음: $OUT"
  # user 모드: 인자 검사가 승인 판정보다 먼저, 안내 명령은 인자를 원문대로 복원
  mkdir -p "$W/rd-workflow/config"
  printf '{"publish_approval":"user"}\n' >"$W/rd-workflow/config/workflow.json"
  git -C "$W" add -A && git -C "$W" commit -q -m "approval=user"
  pq "$W" request --bogus
  [[ "$RC" -eq 2 ]] && pass "거부:user모드 오타" || fail "거부:user모드 오타 rc=$RC out=$OUT"
  OUT="$(cd "$W" && LC_ALL=ko_KR.UTF-8 project_root="$W" bash "$PQ" request --allow-gitlink-drop "$BP_R1" --basis "$BP_BASIS" 2>&1)"; RC=$?
  local tail line i want got="" ok=0
  line="$(printf '%s\n' "$OUT" | grep '승인 뒤 실행할 명령: ' | head -1)"
  tail="${line#*승인 뒤 실행할 명령: }"
  if [[ "$RC" -eq 10 && -n "$line" ]]; then
    eval "set -- $tail"
    for i in "$@"; do
      if [[ "$got" == flag ]]; then [[ "$i" == "$BP_R1 (근거: $BP_BASIS)" ]] && ok=1; got=""; fi
      [[ "$i" == --allow-gitlink-drop ]] && got=flag
    done
  fi
  [[ "$ok" -eq 1 ]] && pass "user모드 안내: 승인 뒤 명령이 합친 사유를 원문대로 복원" || fail "user모드 안내: rc=$RC out=$OUT"
  if printf '%s\n' "$line" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 && [[ "$line" == *주성님* ]]; then
    pass "user모드 안내 UTF-8: 유효한 UTF-8 이고 한글 근거가 원문 그대로"
  else
    fail "user모드 안내 UTF-8: 한글이 깨짐: $line"
  fi
}
test_request_bypass_passes() {
  setup_run rn20 rx
  local arch="$TMP/rn20.arch" argv="$TMP/rn20.argv" c want got
  : >"$argv"
  printf '#!/usr/bin/env bash\n{ echo "--- call"; for a in "$@"; do printf "%%s\\n" "$a"; done; } >>"%s"\nexec "%s"\n' "$argv" "$TMP/archive_double.sh" >"$arch"
  chmod +x "$arch"
  export RD_PQ_ARCHIVE="$arch"
  pq "$W" request --allow-gitlink-drop "$BP_R1" --force-skip-review-check 수동리뷰 --basis "$BP_BASIS"
  [[ "$RC" -eq 0 ]] && pass "우회 요청 rc 0" || fail "우회 요청: rc=$RC out=$OUT"
  chk() {  # <이름> — 직전 $OUT 에 다섯 문자열이 모두 있는지
    local s ok=1
    for s in --allow-gitlink-drop --force-skip-review-check "$BP_R1" 수동리뷰 "$BP_BASIS"; do [[ "$OUT" == *"$s"* ]] || ok=0; done
    [[ "$ok" -eq 1 ]] && pass "표시:$1" || fail "표시:$1 — 옵션·사유·근거 누락: $OUT"
  }
  pq "$W" status; chk status
  pq "$M" watch --timeout 3; chk watch
  pq "$M" next; chk next
  touch "$B/REJECT"
  pq "$W" run
  [[ "$RC" -eq 1 && "$(getk rx state)" == partial ]] && pass "첫 run partial" || fail "첫 run: rc=$RC state=$(getk rx state) out=$OUT"
  rm -f "$B/REJECT"
  pq "$W" run
  [[ "$RC" -eq 0 && "$(getk rx state)" == done ]] && pass "재run done" || fail "재run: rc=$RC state=$(getk rx state) out=$OUT"
  want="$(printf '%s\n%s\n%s\n%s' --allow-gitlink-drop "$BP_R1 (근거: $BP_BASIS)" --force-skip-review-check "수동리뷰 (근거: $BP_BASIS)")"
  for c in 1 2; do
    got="$(awk -v n="$c" '/^--- call$/{i++; next} i==n{print}' "$argv")"
    [[ "$got" == "$want" ]] && pass "전달:$([[ $c -eq 1 ]] && echo 첫 실행 || echo 재실행)" || fail "전달:호출 $c 인자 불일치: $got"
  done
}
test_request_bypass_cleared() {
  local W; W="$(mk_work rq21 pq-y)"
  pq "$W" request --allow-gitlink-drop "$BP_R1" --basis "$BP_BASIS"
  [[ "$RC" -eq 0 && "$(pqf "$W" "pq_get pq-y bypass-gitlink")" == "$BP_R1" && "$(pqf "$W" "pq_get pq-y bypass-basis")" == "$BP_BASIS" ]] \
    && pass "기록: 요청 파일에 사유·근거" || fail "기록: rc=$RC out=$OUT"
  pq "$W" cancel
  pq "$W" request
  if [[ "$RC" -eq 0 && -z "$(pqf "$W" "pq_get pq-y bypass-gitlink")" && -z "$(pqf "$W" "pq_get pq-y bypass-review")" && -z "$(pqf "$W" "pq_get pq-y bypass-basis")" ]]; then
    pass "초기화: 우회 없이 다시 요청하면 이전 값이 남지 않음"
  else
    fail "초기화: rc=$RC gl=$(pqf "$W" "pq_get pq-y bypass-gitlink") out=$OUT"
  fi
}
# 호출 세션 소실로 사용자 승인에 넘어가도 승인자가 우회 옵션·사유·근거를 본다 (request rc 11·watch·approve)
test_user_approval_bypass_shown() {
  local W want; W="$(mk_work rq22 pq-u)"
  want="--allow-gitlink-drop (사유: $BP_R1), --force-skip-review-check (사유: 수동리뷰) · 근거: $BP_BASIS"
  pqf "$W" "tasks_index_upsert pq-u caller-id=wX:p9" >/dev/null
  pq "$W" request --allow-gitlink-drop "$BP_R1" --force-skip-review-check 수동리뷰 --basis "$BP_BASIS"
  [[ "$RC" -eq 11 && "$OUT" == *"$want"* ]] && pass "표시:소실 request" || fail "표시:소실 request: rc=$RC out=$OUT"
  pq "$W" watch --timeout 600   # 사용자 승인 사건이 있으면 바로 끝난다. runlim 상한은 병렬 부하에서 먼저 걸려 쓰지 않는다
  [[ "$OUT" == *"사용자 승인 대상"*"$want"* ]] && pass "표시:소실 watch" || fail "표시:소실 watch: rc=$RC out=$OUT"
  pq "$W" approve pq-u
  [[ "$RC" -eq 0 && "$OUT" == *"$want"* ]] && pass "표시:approve" || fail "표시:approve: rc=$RC out=$OUT"
}
test_run_bypass_hint() {
  setup_run rn21 ry
  mkstate ry granted
  printf '#!/usr/bin/env bash\necho '"'"'archive:   ... --allow-gitlink-drop "<사유>" 로 이 검사만 건너뛸 수 있습니다'"'"'\necho 끝\nexit 1\n' >"$TMP/rn21.arch"
  chmod +x "$TMP/rn21.arch"
  export RD_PQ_ARCHIVE="$TMP/rn21.arch"
  pq "$W" run
  printf '%s\n' "$OUT" | grep -q 'rd publish request --allow-gitlink-drop.*--basis' && pass "안내: 큐 경로 재요청 명령" || fail "안내: rc=$RC out=$OUT"
}

# --- 발행 요청의 중복 확인 (spec D5)
# dq_work <name> <slug>: mk_work + task-state source-fr + FR 상세·코드 한 줄 커밋. 기본 체크아웃 master 에도 같은 FR 상세를 push 한다.
DQ_FR=rd-workflow-workspace/backlog/items/2026-11-25-dq.md
dq_work() {
  local name="$1" slug="$2" W main f
  W="$(mk_work "$name" "$slug")"; main="$TMP/$name"
  f="$W/rd-workflow-workspace/.lifecycle/task-state"
  awk -v v="$DQ_FR" 'index($0,"source-fr=")==1{print "source-fr=" v; next}{print}' "$f" >"$f.n" && cat "$f.n" >"$f" && rm -f "$f.n"
  mkdir -p "$W/$(dirname "$DQ_FR")" "$main/$(dirname "$DQ_FR")"
  printf -- '- status: validated\n' >"$W/$DQ_FR"; printf '4\n' >>"$W/code.txt"
  git -C "$W" add -A && git -C "$W" commit -q -m "source-fr dq"
  printf -- '- status: validated\n' >"$main/$DQ_FR"
  git -C "$main" add -A && git -C "$main" commit -q -m "fr dq" && git -C "$main" push -q origin master 2>/dev/null
  printf '%s\n' "$W"
}
# dq_other <name>: 같은 원격의 다른 clone 경로를 낸다.
dq_other() {
  local o="$TMP/$1-o"
  git clone -q "$TMP/$1.git" "$o" 2>/dev/null
  git -C "$o" config user.name other; git -C "$o" config user.email other@example.invalid
  printf '%s\n' "$o"
}
# 기록 커밋(REQUEST 보관본 추가)이 없는 fr 작업은 요청하지 않는다(FR archive-missing-record-commit-warn-only).
#   없으면 새는 실수: 기록 없는 발행 요청이 허가까지 가서 사용자 승인·허가를 받은 뒤에야 archive 에서 멈추는 것.
test_request_no_record() {
  local W; W="$(mk_work rq40 nr)"
  printf '# Change Request\n\n## User Goal\n기록 없는 작업\n' >"$W/REQUEST.md"; git -C "$W" add -A && git -C "$W" commit -q -m "request: nr"
  pq "$W" request
  [[ "$RC" -eq 1 && "$OUT" == *"fr/nr 에 기록 커밋"*"없습니다"* && "$OUT" == *"rd task fr-done"* ]] \
    && pass "R1 기록 커밋 없음 → rc 1·기록 커밋 순서 안내" || fail "R1: rc=$RC out=$OUT"
  [[ -z "$(pqf "$W" "pq_get nr state" 2>/dev/null)" ]] && pass "R1 .req 없음" || fail "R1 .req 있음"
}
# 되돌리지 않은 REQUEST.md 는 허가 전에 알린다(FR archive-request-reset-custom-template). 판정은 archive.sh Step 2b 와 같은 함수다.
#   없으면 새는 실수: 허가를 받은 뒤에야 archive 에서 멈추는 것, 고친 템플릿에서 끝 줄바꿈·줄 끝 공백 차이로 멈추는 것.
test_request_reset_check() {
  local W main; W="$(mk_work rq41 rs)"; main="$TMP/rq41"
  printf '# Change Request\n\n## 우리 팀 항목\n- 담당: \n' >"$main/REQUEST.md"
  git -C "$main" add -A && git -C "$main" commit -q -m "고친 템플릿" && git -C "$main" push -q origin master 2>/dev/null
  git -C "$W" rebase -q master >/dev/null 2>&1
  mkdir -p "$W/rd-workflow-workspace/backlog/request-archive"; printf 'x\n' >"$W/rd-workflow-workspace/backlog/request-archive/rs.md"
  printf '# Change Request\n\n## 우리 팀 항목\n- 담당: 남은 내용\n' >"$W/REQUEST.md"
  git -C "$W" add -A && git -C "$W" commit -q -m "docs: rs 기록"
  pq "$W" request
  [[ "$RC" -eq 1 && "$OUT" == *"요청할 수 없습니다"*"REQUEST.md 가 빈 템플릿이 아닙니다"* && "$OUT" == *"+- 담당: 남은 내용"* \
     && "$OUT" == *"git checkout $(git -C "$W" rev-parse --short master) -- REQUEST.md"* && -z "$(pqf "$W" "pq_get rs state" 2>/dev/null)" ]] \
    && pass "R2 내용이 남은 REQUEST.md → rc 1·다른 줄·되돌리는 명령, .req 없음" || fail "R2: rc=$RC out=$OUT"
  printf '# Change Request\n\n## 우리 팀 항목  \n- 담당:' >"$W/REQUEST.md"; git -C "$W" commit -q -am "docs: 되돌림"
  pq "$W" request
  [[ "$RC" -eq 0 && "$(pqf "$W" "pq_get rs state")" == requested ]] && pass "R2 고친 템플릿과 줄 끝 공백·끝 줄바꿈만 다름 → 요청됨" || fail "R2 공백 차이: rc=$RC out=$OUT"
  : >"$W/REQUEST.md"; git -C "$W" commit -q -am "docs: 비움"
  pq "$W" request
  [[ "$RC" -eq 1 && "$OUT" == *"REQUEST.md 가 비어 있습니다"* && "$OUT" == *"-## 우리 팀 항목"* ]] && pass "R2 빈 REQUEST.md → rc 1·사라진 줄" || fail "R2 빈 파일: rc=$RC out=$OUT"
}
test_request_dup_published() {
  local W o; W="$(dq_work rq30 dq-a)"; o="$(dq_other rq30)"
  printf -- '- status: done\n' >"$o/$DQ_FR"; git -C "$o" commit -q -am "fr done" && git -C "$o" push -q origin master 2>/dev/null
  pq "$W" request
  if [[ "$RC" -eq 1 && "$OUT" == *"다른 구현이 있습니다"* && "$OUT" == *"promote_rollback.sh --task dq-a"* ]]; then pass "Q1 다른 곳에서 발행된 FR → rc 1·거절 출력"; else fail "Q1: rc=$RC out=$OUT"; fi
  [[ -z "$(pqf "$W" "pq_get dq-a state" 2>/dev/null)" ]] && pass "Q1 .req 없음" || fail "Q1 .req 있음: $(pqf "$W" "pq_get dq-a state")"
  mkdir -p "$W/rd-workflow/config"; printf '{"publish_approval":"user"}' >"$W/rd-workflow/config/workflow.json"
  git -C "$W" add -A && git -C "$W" commit -q -m "approval user"
  pq "$W" request
  [[ "$RC" -eq 1 && "$OUT" == *"다른 구현이 있습니다"* ]] && pass "Q1 사용자 승인 모드에서도 rc 1(10 아님)" || fail "Q1 승인 모드: rc=$RC out=$OUT"
}
test_request_dup_same_slug() {
  local W o; W="$(dq_work rq31 dq-b)"; o="$(dq_other rq31)"
  git -C "$o" checkout -q -b fr/dq-b origin/master && printf 'o\n' >"$o/other.txt" && git -C "$o" add -A && git -C "$o" commit -q -m other
  git -C "$o" push -q origin fr/dq-b 2>/dev/null
  pq "$W" request
  [[ "$RC" -eq 1 && "$OUT" == *"fr/dq-b"* && "$OUT" == *"같은 이름의 원격 브랜치가 다른 이력"* ]] && pass "Q1b 같은 slug 의 다른 이력 → rc 1" || fail "Q1b: rc=$RC out=$OUT"
}
test_request_dup_rerun_ok() {
  local W main; W="$(dq_work rq32 dq-c)"; main="$TMP/rq32"
  git -C "$main" merge -q --no-ff -m "merge fr/dq-c" fr/dq-c >/dev/null 2>&1
  printf -- '- status: done\n' >"$main/$DQ_FR"; git -C "$main" commit -q -am "fr done" && git -C "$main" push -q origin master 2>/dev/null
  pq "$W" request
  [[ "$RC" -eq 0 && "$OUT" == *"요청했습니다"* ]] && pass "Q2 HEAD 가 원격 기본 브랜치에 있으면 FR done 이어도 rc 0" || fail "Q2: rc=$RC out=$OUT"
}
test_request_dup_claim_warns() {
  local W o; W="$(dq_work rq33 dq-d)"; o="$(dq_other rq33)"
  git -C "$o" checkout -q -b fr/other origin/master
  mkdir -p "$o/rd-workflow-workspace/.lifecycle"
  printf 'schema=1\nshort-title=other\nstatus=구현 중\nfr-branch=fr/other\nsource-fr=%s\n' "$DQ_FR" >"$o/rd-workflow-workspace/.lifecycle/task-state"
  git -C "$o" add -A && git -C "$o" commit -q -m "claim other" && git -C "$o" push -q origin fr/other 2>/dev/null
  pq "$W" request
  [[ "$RC" -eq 0 && "$OUT" == *"다른 clone 에서 같은 FR 이 진행 중"* && "$OUT" == *"요청했습니다"* ]] && pass "Q3 다른 slug 의 같은 FR 착수 → 경고 + rc 0" || fail "Q3: rc=$RC out=$OUT"
}

test_request_dup_own_remote_ahead() {
  local W o; W="$(dq_work rq34 dq-e)"; o="$(dq_other rq34)"
  git -C "$W" push -q origin HEAD:refs/heads/fr/dq-e 2>/dev/null
  git -C "$o" fetch -q origin fr/dq-e 2>/dev/null; git -C "$o" checkout -q -b fr/dq-e FETCH_HEAD
  printf 'o\n' >"$o/other.txt" && git -C "$o" add -A && git -C "$o" commit -q -m "ahead" && git -C "$o" push -q origin fr/dq-e 2>/dev/null
  pq "$W" request
  [[ "$RC" -eq 0 && "$OUT" != *"같은 작업의 다른 구현"* ]] && pass "Q4 원격 fr 이 HEAD 보다 앞서도 자기 것 → 중복 거절 없음" || fail "Q4: rc=$RC out=$OUT"
}

# rebase 된 자기 착수(promote-rebase-duplicate-publish-block spec D1·D3): 착수 표시를 올린 뒤 기본 브랜치 위로 rebase 하면
#   요청이 거절하지 않고 원격 fr 을 rebase 된 커밋(로컬 끝의 조상)으로 lease 교체한다. git 2.40 미만은 rebase 인식을 하지 않는다(설계).
test_request_dup_own_rebased() {
  local W o main s sp got v ma mi
  v="$(git --version 2>/dev/null | awk '{print $3}')"; ma="${v%%.*}"; mi="${v#*.}"; mi="${mi%%.*}"
  if ! { [[ "$ma" =~ ^[0-9]+$ && "$mi" =~ ^[0-9]+$ ]] && (( ma > 2 || (ma == 2 && mi >= 40) )); }; then
    printf 'env-skip: test_publish_queue test_request_dup_own_rebased — git 2.40 미만(merge-tree --merge-base 없음)\n' >&4
    printf 'S\n' >>"$TMP/cnt"; return 0
  fi
  W="$(dq_work rq35 dq-g)"; o="$(dq_other rq35)"; main="$TMP/rq35"
  s="$(git -C "$W" rev-parse HEAD)"
  git -C "$W" push -q origin "$s:refs/heads/fr/dq-g" 2>/dev/null
  printf '5\n' >>"$W/code.txt"; git -C "$W" commit -q -am "구현"
  printf 'o\n' >"$o/other.txt"; git -C "$o" add -A && git -C "$o" commit -q -m "다른 작업 발행" && git -C "$o" push -q origin master 2>/dev/null
  git -C "$main" pull -q --no-tags origin master 2>/dev/null
  git -C "$W" rebase -q master >/dev/null 2>&1
  sp="$(git -C "$W" rev-parse HEAD~1)"
  pq "$W" request
  got="$(git -C "$TMP/rq35.git" rev-parse --verify -q refs/heads/fr/dq-g)"
  [[ "$RC" -eq 0 && "$OUT" == *"착수 표시 갱신"* && "$OUT" != *"같은 작업의 다른 구현"* ]] \
    && pass "Q5 rebase 된 자기 착수 → 거절 없이 착수 표시 갱신" || fail "Q5: rc=$RC out=$OUT"
  [[ -n "$got" && "$got" == "$sp" && "$sp" != "$s" ]] && git -C "$W" merge-base --is-ancestor "$got" HEAD \
    && pass "Q5 원격 fr 이 rebase 된 커밋(로컬 끝의 조상)" || fail "Q5 원격 fr=$got 기대 $sp (이전 $s)"
}

# 원격 중복 확인의 시간 초과(FR publish-request-remote-dup-check-timeout spec D1~D3). 원격 응답 지연은 remote.origin.uploadpack 으로
#   만들고(2026-12-10 의 실제 증상과 같은 조건), 상한은 RD_DUP_CHECK_TIMEOUT 으로 둡니다.
# 다시 시도가 확인을 마쳐야 하는 사례(Q6·Q9)는 상한 시계를 dq_retry_clock 으로 바꿉니다. 상한은 첫 조회와 다시 시도에 같은 값이 걸리므로,
#   짧으면 부하에서 다시 시도까지 끊기고(FR publish-queue-q9-load-timeout) 길면 첫 조회를 그만큼 기다립니다.
DQ_RETRY_LIM=599
# dq_retry_clock <work> — 상한 시계(`sleep <DQ_RETRY_LIM>`)의 첫 호출은 늦춘 원격이 뜬 뒤 1초에 끝내고, 그 뒤 호출은 상한 그대로 둡니다.
#   sleep 함수를 export 하므로 쓴 뒤 `unset -f sleep` 으로 되돌립니다.
dq_retry_clock() {
  export DQ_MARK="$1.slow-mark" DQ_RETRY_LIM
  sleep() {
    local i=0
    if [[ "$1" == "$DQ_RETRY_LIM" ]] && mkdir "$DQ_MARK.clk" 2>/dev/null; then
      while [[ ! -e "$DQ_MARK" && "$i" -lt 1200 ]]; do command sleep 0.1; i=$((i + 1)); done
      set -- 1
    fi
    command sleep "$@"
  }
  export -f sleep
}
# dq_slow <work> <mode> — first: 첫 호출만 600초 늦춤 / always: 매번 늦춤 / fail: 호출마다 <work>.calls 에 한 줄 쓰고 곧바로 실패.
#   늦춘 원격은 상한에 걸려 회수되므로 사례가 그만큼 길어지지 않습니다.
#   git 은 이 명령 끝에 원격 경로를 붙여 셸로 돌리므로 마지막 명령은 인자를 받아도 되는 것(git-upload-pack·false)으로 둡니다.
dq_slow() {
  local W="$1" mk="$1.slow-mark" ck="$1.calls"
  case "$2" in
    first) git -C "$W" config remote.origin.uploadpack "if [ ! -e '$mk' ]; then : >'$mk'; sleep 600; fi; git-upload-pack" ;;
    always) git -C "$W" config remote.origin.uploadpack "sleep 600; git-upload-pack" ;;
    fail) git -C "$W" config remote.origin.uploadpack "echo x >>'$ck'; false" ;;
  esac
}
test_request_dup_timeout_retry() {
  local W; W="$(dq_work rq36 dq-h)"
  local -x RD_DUP_CHECK_TIMEOUT="$DQ_RETRY_LIM"
  dq_slow "$W" first; dq_retry_clock "$W"
  pq "$W" request
  unset -f sleep
  [[ "$RC" -eq 0 && "$OUT" == *"한 번 다시 시도합니다"* && "$OUT" != *"확인 없이 요청합니다"* && "$OUT" == *"요청했습니다"* ]] \
    && pass "Q6 첫 조회만 시간 초과 → 다시 시도해 확인을 마치고 경고 없이 요청" || fail "Q6: rc=$RC out=$OUT"
  [[ "$(pqf "$W" "pq_get dq-h state")" == requested && -z "$(pqf "$W" "pq_get dq-h dup-unverified")" ]] \
    && pass "Q6 요청 파일 dup-unverified 빈 값" || fail "Q6 dup-unverified=[$(pqf "$W" "pq_get dq-h dup-unverified")]"
}
test_request_dup_timeout_unverified() {
  local W n; W="$(dq_work rq37 dq-i)"
  local -x RD_DUP_CHECK_TIMEOUT=1
  dq_slow "$W" always
  pq "$W" request
  [[ "$RC" -eq 0 && "$OUT" == *"한 번 다시 시도합니다"* && "$OUT" == *"확인 없이 요청합니다. 발행 때 archive.sh 가 다시 확인합니다"* && "$OUT" == *"요청했습니다"* ]] \
    && pass "Q7 다시 시도도 시간 초과 → 경고 뒤 요청" || fail "Q7: rc=$RC out=$OUT"
  [[ "$(pqf "$W" "pq_get dq-i dup-unverified")" == *"초 안에 끝나지 않았습니다"* ]] \
    && pass "Q7 요청 파일에 확인하지 못한 사유" || fail "Q7 dup-unverified=[$(pqf "$W" "pq_get dq-i dup-unverified")]"
  # 시간 초과가 아닌 조회 실패는 다시 시도하지 않는다 — 최종 기록만으로는 구분되지 않아 원격 호출 횟수를 센다.
  # 끝나는 조회이므로 상한은 넉넉히 두고, 시계는 원격 호출이 기록된 뒤에 시작한다(lim_after_start).
  dq_slow "$W" fail
  RD_DUP_CHECK_TIMEOUT="$DQ_RETRY_LIM"; lim_after_start "$W.calls" "$DQ_RETRY_LIM"
  pq "$W" request
  unset -f sleep
  n="$(wc -l <"$W.calls" 2>/dev/null | tr -d ' ')"
  [[ "$RC" -eq 0 && "$OUT" != *"다시 시도합니다"* && "$OUT" == *"확인 없이 요청합니다"* && "$n" == 1 ]] \
    && pass "Q7 조회 실패 → 다시 시도 없이(원격 호출 1번) 경고 뒤 요청" || fail "Q7 조회 실패: rc=$RC 호출=$n out=$OUT"
  [[ "$(pqf "$W" "pq_get dq-i dup-unverified")" == *"조회 실패"* ]] \
    && pass "Q7 조회 실패 사유를 기록" || fail "Q7 조회 실패 dup-unverified=[$(pqf "$W" "pq_get dq-i dup-unverified")]"
}
test_request_dup_timeout_then_found() {
  local W o; W="$(dq_work rq38 dq-j)"; o="$(dq_other rq38)"
  local -x RD_DUP_CHECK_TIMEOUT="$DQ_RETRY_LIM"
  printf -- '- status: done\n' >"$o/$DQ_FR"; git -C "$o" commit -q -am "fr done" && git -C "$o" push -q origin master 2>/dev/null
  dq_slow "$W" first; dq_retry_clock "$W"
  pq "$W" request
  unset -f sleep
  [[ "$RC" -eq 1 && "$OUT" == *"한 번 다시 시도합니다"* && "$OUT" == *"다른 구현이 있습니다"* ]] \
    && pass "Q9 시간 초과 뒤 다시 시도에서 다른 곳의 발행을 찾음 → rc 1·거절" || fail "Q9: rc=$RC out=$OUT"
  [[ -z "$(pqf "$W" "pq_get dq-j state" 2>/dev/null)" ]] && pass "Q9 .req 없음" || fail "Q9 .req 있음: $(pqf "$W" "pq_get dq-j state")"
}
# 허가·승인 출력의 확인하지 못한 요청 표시(spec D3). 원격 없이 요청 파일만 만든다.
test_grant_shows_dup_unverified() {
  local M why='원격 조회가 1초 안에 끝나지 않았습니다(ls-remote)'
  M="$(mk_repo nx9)"
  mkreq "$M" a state=requested seq=1
  pq "$M" next
  [[ "$RC" -eq 0 && "$OUT" == *"허가했습니다: a"* && "$OUT" != *"원격 중복 확인을 하지 못한 요청"* ]] \
    && pass "Q8 확인을 마친 요청의 허가 → 경고 줄 없음" || fail "Q8 a: rc=$RC out=$OUT"
  pqf "$M" "pq_set a state=cancelled; pq_slot_clear"
  mkreq "$M" b state=requested seq=2 "'dup-unverified=$why'"
  pq "$M" next
  [[ "$RC" -eq 0 && "$OUT" == *"허가했습니다: b"* && "$OUT" == *"원격 중복 확인을 하지 못한 요청입니다($why) — 발행 때 archive.sh 가 다시 확인합니다"* ]] \
    && pass "Q8 확인하지 못한 요청의 허가 → 사유가 든 경고 줄" || fail "Q8 b: rc=$RC out=$OUT"
  pqf "$M" "pq_set b state=cancelled; pq_slot_clear"
  mkreq "$M" c state=user-approval seq=3 "'dup-unverified=$why'"
  pq "$M" approve c
  [[ "$RC" -eq 0 && "$OUT" == *"승인했습니다: c"* && "$OUT" == *"원격 중복 확인을 하지 못한 요청입니다($why)"* ]] \
    && pass "Q8 확인하지 못한 요청의 승인 → 사유가 든 경고 줄" || fail "Q8 c: rc=$RC out=$OUT"
}

# --- publish_approval=auto (publish-auto-defect-record spec D1·D2·D2a) ---
AUTO_SID="20261203_000000_final-diff-review"
# mk_seal <repo> <마커 추가 줄(printf 서식)> — 종결 마커를 쓰고 task-state 의 review-session 을 가리킨 뒤 커밋한다.
mk_seal() {
  local r="$1" extra="$2" ts="$1/rd-workflow-workspace/.lifecycle/task-state"
  mkdir -p "$r/rd-workflow-workspace/.lifecycle/review-seals"
  printf "schema=1\nsession-id=${AUTO_SID}\nreview-type=diff-review\n${extra}\n" >"$r/rd-workflow-workspace/.lifecycle/review-seals/${AUTO_SID}.seal"
  awk -v s="$AUTO_SID" 'index($0,"review-session=")==1{print "review-session=" s; next}{print}' "$ts" >"$ts.n" && cat "$ts.n" >"$ts" && rm -f "$ts.n"
  git -C "$r" add -A && git -C "$r" commit -q -m seal
}
set_origin_cfg() {  # <main> <json> — 기본 브랜치(master)에 설정을 커밋해 push
  mkdir -p "$1/rd-workflow/config"
  printf '%s\n' "$2" >"$1/rd-workflow/config/workflow.json"
  git -C "$1" add -A && git -C "$1" commit -q -m "cfg $2" && git -C "$1" push -q origin master 2>/dev/null
}
# mk_auto <이름> <slug> [nocaller] — origin/master 와 작업 쪽 모두 auto, 이의 없음 종결 마커를 커밋한 작업 worktree.
AUTO_OK_SEAL='verified=yes\nclosure-reason=reviewer-no-objection'
mk_auto() {
  local wt main
  wt="$(mk_work "$1" "$2" "${3:-}")"; main="$TMP/$1"
  { set_origin_cfg "$main" '{"publish_approval":"auto"}'
    git -C "$wt" merge -q --no-edit master
    mk_seal "$wt" "${4:-$AUTO_OK_SEAL}"; } >/dev/null 2>&1
  printf '%s\n' "$wt"
}
test_auto_mode_source() {
  local W M got; W="$(mk_auto am1 am-a nocaller)"; M="$TMP/am1"
  got="$(pqf "$W" pq_approval_mode 2>/dev/null)"
  [[ "$got" == auto ]] && pass "auto: 작업·origin/master 모두 auto → auto" || fail "auto 양쪽: $got"
  got="$(RD_LIFECYCLE_NO_REMOTE=1 pqf "$W" pq_approval_mode 2>/dev/null)"
  [[ "$got" == auto ]] && pass "auto: 로컬 전용은 refs/heads/master 기준 → auto" || fail "auto 로컬 전용: $got"
  # 과거 auto 커밋을 base-commit 으로 바꿔도 출처는 지금 origin/master 끝이다(task-state 를 읽지 않음).
  local past; past="$(git -C "$M" rev-parse HEAD)"
  # 소유자가 다른 클론에서 auto 를 끄고 push 한다. 작업 쪽 추적 ref 는 낡은 auto 로 남는다 — 요청은 원격 끝을 받아
  # 읽어야 합니다(큐 허가 뒤의 archive.sh 는 승인 모드를 다시 보지 않음).
  { git clone -q "$TMP/am1.git" "$TMP/am1-o"
    git -C "$TMP/am1-o" config user.name rd-test; git -C "$TMP/am1-o" config user.email rd-test@example.invalid
    set_origin_cfg "$TMP/am1-o" '{"publish_approval":"user"}'
    git -C "$M" fetch -q origin; git -C "$M" merge -q --ff-only origin/master
    git -C "$M" update-ref refs/remotes/origin/master "$past"; } >/dev/null 2>&1
  [[ "$(git -C "$W" show refs/remotes/origin/master:rd-workflow/config/workflow.json 2>/dev/null)" == *auto* ]] || fail "준비: 추적 ref 가 auto 가 아님"
  awk -v b="$past" 'index($0,"base-commit=")==1{print "base-commit=" b; next}{print}' "$W/rd-workflow-workspace/.lifecycle/task-state" >"$TMP/am1.ts" && cat "$TMP/am1.ts" >"$W/rd-workflow-workspace/.lifecycle/task-state"
  got="$(pqf "$W" pq_approval_mode 2>"$TMP/am1.err")"
  if [[ "$got" == user ]] && grep -q 'publish_approval=auto 가' "$TMP/am1.err"; then pass "auto: 작업만 auto·원격 끝 user(추적 ref 는 낡은 auto, base-commit 을 과거 auto 로 바꿔도) → user + 경고"; else fail "auto 작업만: $got $(cat "$TMP/am1.err")"; fi
  got="$(pqf "$W" 'rd_publish_approval_mode "$project_root"' 2>/dev/null)"
  [[ "$got" == auto ]] && pass "auto: --approval 없는 안내 전용 호출은 작업 쪽 값" || fail "auto 안내 전용: $got"
  set_origin_cfg "$M" '{"other":1}'
  git -C "$W" fetch -q origin 2>/dev/null
  got="$(pqf "$W" pq_approval_mode 2>/dev/null)"
  [[ "$got" == caller ]] && pass "auto: origin/master 에 키 없음 → caller" || fail "auto origin 키 없음: $got"
}
test_auto_request_direct() {
  local W d; W="$(mk_auto ar1 ar-a nocaller)"; d="$(pqf "$W" pq_dir)"
  mkreq "$W" olddone state=done seq=0; age_req "$d/olddone.req"
  pq "$W" request
  if [[ "$RC" -eq 12 && ! -f "$d/ar-a.req" && "$OUT" == *"발행 방식: 기본 브랜치 병합·push"* && "$OUT" == *"merge: fr/ar-a → master"* \
        && "$OUT" == *"미push 커밋(지금 로컬 기준): 0개"* && "$OUT" == *"archive.sh --auto-publish"* && ! -f "$d/olddone.req" ]] && compgen -G "$d/done/olddone/*.req" >/dev/null; then
    pass "auto·호출 세션 없음·자격 충족 → rc 12, 요청 파일 없음, 예고 줄, 오래된 done 보관"
  else
    fail "auto 직접: rc=$RC out=$OUT"
  fi
  RD_LIFECYCLE_NO_REMOTE=1 pq "$W" request
  [[ "$RC" -eq 12 && "$OUT" == *"로컬 전용, push 없음"* && "$OUT" != *"미push 커밋"* ]] && pass "auto 예고: 로컬 전용 → push 없음, 미push 줄 없음" || fail "auto 로컬 전용 예고: rc=$RC out=$OUT"
}
test_auto_request_pr_mode() {
  local W M; W="$(mk_work apr1 apr-a nocaller)"; M="$TMP/apr1"
  { set_origin_cfg "$M" '{"publish_approval":"auto","archive_publish":"pr"}'
    git -C "$W" merge -q --no-edit master
    mk_seal "$W" "$AUTO_OK_SEAL"; } >/dev/null 2>&1
  pq "$W" request
  [[ "$RC" -eq 12 && "$OUT" == *"PR 발행(archive_publish=pr"* && "$OUT" == *"merge 없음(PR 로 올림)"* && "$OUT" != *"미push 커밋"* ]] \
    && pass "auto 예고: archive_publish=pr → PR 발행, merge 없음, 미push 줄 없음" || fail "auto pr 예고: rc=$RC out=$OUT"
}
test_auto_request_preconditions() {
  local W; W="$(mk_auto ap1 ap-a nocaller)"
  set_status "$W" "구현 중"
  pq "$W" request
  [[ "$RC" -eq 1 && ! -f "$(pqf "$W" pq_dir)/ap-a.req" ]] && pass "auto·호출 세션 없음·Status 아님 → rc 1" || fail "auto Status: rc=$RC out=$OUT"
  set_status "$W" "아카이브 보류"
  printf 'dirty\n' >"$W/dirty.txt"
  pq "$W" request
  [[ "$RC" -eq 1 && "$OUT" == *"미커밋 변경"* ]] && pass "auto·호출 세션 없음·미커밋 변경 → rc 1" || fail "auto dirty: rc=$RC out=$OUT"
  rm -f "$W/dirty.txt"
  pq "$W" request --allow-gitlink-drop gx --basis bx
  [[ "$RC" -eq 10 ]] && pass "auto·호출 세션 없음·우회 옵션 → rc 10" || fail "auto 우회: rc=$RC out=$OUT"
}
test_auto_request_ineligible() {
  local W M c _ai=0
  for c in 'verified=yes\nclosure-reason=user-override' 'verified=legacy-unverified\nclosure-reason=reviewer-no-objection' 'verified=yes'; do
    _ai=$((_ai+1)); W="$(mk_auto "ai$_ai" "ai-$_ai" nocaller "$c")"
    pq "$W" request
    [[ "$RC" -eq 10 && "$OUT" == *"자동 발행하지 않습니다"* ]] && pass "auto 자격 미달(마커: ${c//\\n/ }) → rc 10 + 사유" || fail "auto 마커 미달 ${c}: rc=$RC out=$OUT"
  done
  W="$(mk_auto ai9 ai-9 nocaller)"
  mkreq "$W" other state=partial seq=1; pqf "$W" "pq_slot_set other"
  mkreq "$W" olddone state=done seq=0; age_req "$(pqf "$W" pq_dir)/olddone.req"
  pq "$W" request
  [[ "$RC" -eq 10 && "$OUT" == *"허가 슬롯"* && "$(pqf "$W" pq_slot_get)" == other && ! -f "$(pqf "$W" pq_dir)/olddone.req" ]] \
    && pass "auto: 다른 작업이 슬롯을 쥠 → rc 10 + 사유, 슬롯 그대로, 오래된 done 보관" || fail "auto 슬롯: rc=$RC out=$OUT"
  W="$(mk_auto ai8 ai-8 nocaller)"; M="$TMP/ai8"
  printf 'left\n' >"$M/leftover.txt"; git -C "$M" add -A; git -C "$M" commit -q -m "남은 병합 모양 커밋"
  pq "$W" request
  [[ "$RC" -eq 10 && "$OUT" == *"리뷰가 보지 않은 미push 커밋"* ]] && pass "auto fr: 기본 브랜치에 등록 커밋 아닌 미push 커밋 → rc 10 + 사유" || fail "auto 미push: rc=$RC out=$OUT"
}
# no-fr: 기본 체크아웃에서 직접 한 작업. review-base 뒤의 커밋은 이 작업, 그 앞 미push 커밋은 이 작업 밖.
mk_nofr() {  # <이름> <slug> [foreign] — stdout: 기본 체크아웃 경로
  local W M rb; W="$(mk_work "$1" "$1-fr" nocaller)"; M="$TMP/$1"
  { set_origin_cfg "$M" '{"publish_approval":"auto"}'
    if [[ "${3:-}" == foreign ]]; then printf 'x\n' >"$M/foreign.txt"; git -C "$M" add -A; git -C "$M" commit -q -m "이 작업 밖 커밋"; fi
    rb="$(git -C "$M" rev-parse HEAD)"
    printf 'work\n' >>"$M/code.txt"
    mkdir -p "$M/rd-workflow-workspace/.lifecycle"
    printf 'schema=1\nshort-title=%s\nstatus=아카이브 보류\nfr-branch=null\nworktree-path=null\nsource-fr=-\nreview-session=null\nbase-commit=%s\n' "$2" "$rb" >"$M/rd-workflow-workspace/.lifecycle/task-state"
    git -C "$M" add -A && git -C "$M" commit -q -m "no-fr 작업"
    mk_seal "$M" "verified=yes\nclosure-reason=reviewer-no-objection\nreview-base=${rb}"
    pqf "$M" "tasks_index_upsert '$2' launch=ok"; } >/dev/null 2>&1
  printf '%s\n' "$M"
}
test_auto_nofr() {
  local M; M="$(mk_nofr an1 an-a)"
  pq "$M" request
  [[ "$RC" -eq 12 && "$OUT" == *"merge 없음(no-fr"* ]] && pass "auto no-fr: review-base 뒤 작업 커밋만 미push → rc 12, merge 없음 예고" || fail "auto no-fr: rc=$RC out=$OUT"
  M="$(mk_nofr an2 an-b foreign)"
  pq "$M" request
  [[ "$RC" -eq 10 && "$OUT" == *"리뷰가 보지 않은 미push 커밋"* ]] && pass "auto no-fr: review-base 이전 등록 커밋 아닌 미push → rc 10 + 사유" || fail "auto no-fr 밖 커밋: rc=$RC out=$OUT"
}
# fr 브랜치 없는 작업도 archive.sh 가 볼 커밋(HEAD 와 그 부모)으로 승인 전에 막는다. 없으면 새는 실수: 승인을 받은 뒤에야 멈추는 것.
test_request_reset_nofr() {
  local M; M="$(mk_nofr rq42 rs-n)"
  mkdir -p "$M/rd-workflow-workspace/backlog/request-archive"; printf 'x\n' >"$M/rd-workflow-workspace/backlog/request-archive/n.md"
  printf '# Change Request\n\n## User Goal\n남은 내용\n' >"$M/REQUEST.md"; git -C "$M" add -A && git -C "$M" commit -q -m "docs: 기록"
  pq "$M" request
  [[ "$RC" -eq 1 && "$OUT" == *"REQUEST.md 가 빈 템플릿이 아닙니다"* ]] && pass "R3 no-fr 내용이 남은 REQUEST.md → rc 1" || fail "R3: rc=$RC out=$OUT"
}
test_auto_request_lost() {
  local W; W="$(mk_auto al1 al-a)"
  pq "$W" request
  [[ "$RC" -eq 0 ]] || fail "auto 소실 준비: 호출 세션 있음 → rc 0 이어야 함 (rc=$RC out=$OUT)"
  [[ "$(getk_in "$W" al-a state)" == requested ]] && pass "auto·호출 세션 있음 → 큐 requested, rc 0" || fail "auto 호출 세션 있음: $(getk_in "$W" al-a state)"
  pqf "$W" "tasks_index_upsert al-a caller-id=wX:p9" >/dev/null
  pq "$W" request
  [[ "$RC" -eq 12 && "$(getk_in "$W" al-a state)" == cancelled ]] && pass "auto·요청 때 소실 → 기존 요청 cancelled, rc 12" || fail "auto 소실: rc=$RC state=$(getk_in "$W" al-a state) out=$OUT"
  W="$(mk_auto al2 al-b)"
  pqf "$W" "tasks_index_upsert al-b caller-id=wX:p9" >/dev/null
  pq "$W" request --allow-gitlink-drop gx --basis bx
  [[ "$RC" -eq 11 && "$(getk_in "$W" al-b state)" == user-approval && "$(getk_in "$W" al-b bypass-gitlink)" == gx ]] && pass "auto·소실+우회 → rc 11, user-approval, 우회 보존" || fail "auto 소실 우회: rc=$RC out=$OUT"
  pq "$W" request
  [[ "$RC" -eq 11 && "$(getk_in "$W" al-b bypass-gitlink)" == gx && "$(getk_in "$W" al-b bypass-basis)" == bx ]] && pass "auto·저장된 우회 요청을 인자 없이 재요청 → rc 11, 우회 기록 그대로" || fail "auto 재요청: rc=$RC gl=$(getk_in "$W" al-b bypass-gitlink) out=$OUT"
}
test_auto_wait_lost() {
  local W rc; W="$(mk_auto aw1 aw-a)"
  pqf "$W" "tasks_index_upsert aw-a caller-id=wX:p9" >/dev/null
  mkreq "$W" aw-a state=requested seq=1 "head=$(git -C "$W" rev-parse HEAD)"
  bgrun "$W" "$TMP/aw1.out" wait --timeout 600; local p=$BGPID
  wait "$p"; rc=$?
  [[ "$rc" -eq 12 && "$(getk_in "$W" aw-a state)" == cancelled && "$(cat "$TMP/aw1.out")" == *"archive.sh --auto-publish"* ]] && pass "auto·대기 중 소실 → rc 12, cancelled" || fail "auto wait 소실: rc=$rc state=$(getk_in "$W" aw-a state) out=$(cat "$TMP/aw1.out")"
  W="$(mk_auto aw2 aw-b)"
  pqf "$W" "tasks_index_upsert aw-b caller-id=wX:p9" >/dev/null
  mkreq "$W" aw-b state=requested seq=1 "head=$(git -C "$W" rev-parse HEAD)" bypass-gitlink=gx bypass-basis=bx
  bgrun "$W" "$TMP/aw2.out" wait --timeout 600; p=$BGPID
  wait "$p"; rc=$?
  [[ "$rc" -eq 11 && "$(getk_in "$W" aw-b state)" == user-approval && "$(getk_in "$W" aw-b bypass-basis)" == bx ]] && pass "auto·대기 중 소실+저장된 우회 → rc 11, user-approval, 우회 보존" || fail "auto wait 우회: rc=$rc out=$(cat "$TMP/aw2.out")"
  W="$(mk_auto aw3 aw-c)"
  pqf "$W" "tasks_index_upsert aw-c caller-id=wX:p9" >/dev/null
  mkreq "$W" aw-c state=requested seq=1 "head=$(git -C "$W" rev-parse HEAD)"
  printf 'dirty\n' >"$W/dirty.txt"
  bgrun "$W" "$TMP/aw3.out" wait --timeout 600; p=$BGPID
  wait "$p"; rc=$?
  [[ "$rc" -eq 11 && "$(getk_in "$W" aw-c state)" == user-approval && "$(cat "$TMP/aw3.out")" == *"미커밋 변경"* ]] && pass "auto·대기 중 소실+요청 뒤 미커밋 변경 → rc 11 + 사유" || fail "auto wait dirty: rc=$rc out=$(cat "$TMP/aw3.out")"
  # 대기 중 소유자가 원격에서 auto 를 끔 → 소실 때 사용자 승인으로 가며 그 사유(정책 경고)를 함께 보입니다.
  W="$(mk_auto aw4 aw-d)"
  pqf "$W" "tasks_index_upsert aw-d caller-id=wX:p9" >/dev/null
  mkreq "$W" aw-d state=requested seq=1 "head=$(git -C "$W" rev-parse HEAD)"
  set_origin_cfg "$TMP/aw4" '{"publish_approval":"user"}' >/dev/null 2>&1
  bgrun "$W" "$TMP/aw4.out" wait --timeout 600; p=$BGPID
  wait "$p"; rc=$?
  [[ "$rc" -eq 11 && "$(getk_in "$W" aw-d state)" == user-approval && "$(cat "$TMP/aw4.out")" == *"publish_approval=auto 가"*"호출 세션이 사라졌습니다"* ]] \
    && pass "auto·대기 중 원격에서 auto 끔+소실 → rc 11, user-approval, 정책 경고와 승인 안내" || fail "auto wait 정책 철회: rc=$rc out=$(cat "$TMP/aw4.out")"
}

# --- scan / scan-commit / 찌르기 (공유 감시 데몬, spec D5)
# stage_dir <이름>: 빈 묶음 폴더를 만들어 경로를 낸다.
stage_dir() { mkdir -p "$TMP/stage.$1" && printf '%s\n' "$TMP/stage.$1"; }
count_lines() { grep -c "$2" "$1" 2>/dev/null || true; }
test_scan_stage_and_commit() {
  local M st; M="$(mk_repo sc1)"; st="$(stage_dir sc1)"
  mkreq "$M" a state=failed seq=10 "reason=사유1"
  pq "$M" scan --stage-dir "$st"
  [[ "$RC" -eq 0 && -z "$OUT" ]] && pass "scan: stdout 없음, 남은 일 있음 → rc 0" || fail "scan 출력/코드: rc=$RC out=$OUT"
  if grep -q '^발행 결과 a: 실패 (사유1) → .* \[요청 10\]$' "$st/lines" && grep -q '^a 10 failed ' "$st/queue"; then
    pass "scan: lines 에 결과 줄(요청 번호), queue 에 열쇠"
  else
    fail "scan 기록: lines=$(cat "$st/lines" 2>/dev/null) queue=$(cat "$st/queue" 2>/dev/null)"
  fi
  [[ -z "$(pqf "$M" "pq_get a notified")" ]] && pass "scan 은 notified 를 쓰지 않음" || fail "scan 뒤 notified=$(pqf "$M" "pq_get a notified")"
  pq "$M" scan --stage-dir "$st"
  [[ "$(count_lines "$st/lines" '^발행 결과')" == 1 ]] && pass "commit 없이 다시 scan 해도 결과 줄 그대로" || fail "중복 줄: $(cat "$st/lines")"
  pq "$M" scan-commit --stage-dir "$st"
  [[ "$RC" -eq 0 && "$(pqf "$M" "pq_get a notified")" == failed && ! -f "$st/queue" ]] && pass "scan-commit 뒤 notified 확정, queue 삭제" || fail "commit: rc=$RC notified=$(pqf "$M" "pq_get a notified") out=$OUT"
}
test_scan_rerequest_seq() {
  local M st st2; M="$(mk_repo sc2)"; st="$(stage_dir sc2)"; st2="$(stage_dir sc2b)"
  mkreq "$M" a state=failed seq=10 "reason=같은 사유"
  pq "$M" scan --stage-dir "$st"
  mkreq "$M" a state=failed seq=11 "reason=같은 사유" notified=
  pq "$M" scan --stage-dir "$st"
  pq "$M" scan --stage-dir "$st"
  if [[ "$(count_lines "$st/lines" '^발행 결과')" == 2 ]] && grep -q '\[요청 10\]' "$st/lines" && grep -q '\[요청 11\]' "$st/lines"; then
    pass "같은 사유 재실패 → 요청 번호 다른 두 줄, 다시 scan 해도 그대로"
  else
    fail "재요청 줄: $(cat "$st/lines")"
  fi
  pq "$M" scan-commit --stage-dir "$st"
  [[ "$(pqf "$M" "pq_get a notified")" == failed ]] && pass "commit 뒤 지금 요청(11)의 notified 확정" || fail "재요청 commit: notified=$(pqf "$M" "pq_get a notified")"
  mkreq "$M" b state=failed seq=20 "reason=x"
  pq "$M" scan --stage-dir "$st2"
  mkreq "$M" b state=failed seq=21 "reason=x" notified=
  pq "$M" scan-commit --stage-dir "$st2"
  [[ -z "$(pqf "$M" "pq_get b notified")" ]] && pass "앞 요청의 줄만 staged 면 지금 요청의 notified 그대로" || fail "앞 요청 commit: notified=$(pqf "$M" "pq_get b notified")"
}
test_scan_check_and_exit_codes() {
  local M st d; M="$(mk_repo sc3)"; st="$(stage_dir sc3)"; d="$(pqf "$M" pq_dir)"
  pq "$M" scan --stage-dir "$st"
  [[ "$RC" -eq 3 ]] && pass "큐 비어 있음 → scan rc 3" || fail "빈 큐: rc=$RC out=$OUT"
  mkreq "$M" a state=done seq=1 notified=done
  mkreq "$M" c state=cancelled seq=2
  pq "$M" scan --stage-dir "$st"
  [[ "$RC" -eq 3 && ! -e "$st/lines" ]] && pass "알린 done·cancelled 만 있으면 rc 3, 줄 없음" || fail "끝난 요청: rc=$RC lines=$(cat "$st/lines" 2>/dev/null)"
  mkreq "$M" r state=done seq=3 notified=
  pq "$M" scan --check --stage-dir "$st"
  [[ "$RC" -eq 0 && -z "$OUT" && ! -e "$st/queue" && ! -e "$st/lines" ]] && pass "scan --check: 알리지 않은 결과 → rc 0, 출력·묶음 폴더 변화 없음" || fail "check: rc=$RC out=$OUT"
  pq "$M" scan --check
  [[ "$RC" -eq 0 ]] && pass "scan --check(묶음 폴더 없이) → rc 0" || fail "check 단독: rc=$RC"
  mkreq "$M" r state=done notified=done
  mkreq "$M" q state=requested seq=4
  pq "$M" scan --check
  [[ "$RC" -eq 0 ]] && pass "끝나지 않은 요청 → rc 0" || fail "requested check: rc=$RC"
  rm -f "$d/q.req"
  pq "$M" scan --check
  [[ "$RC" -eq 3 ]] && pass "모두 끝나고 알림 → rc 3" || fail "check 3: rc=$RC out=$OUT"
  mkreq "$M" bad state=zzz
  pq "$M" scan --stage-dir "$st"
  [[ "$RC" -eq 1 ]] && pass "상태 판정 실패 → scan rc 1" || fail "판정 실패 scan: rc=$RC out=$OUT"
  pq "$M" scan --check
  [[ "$RC" -eq 1 ]] && pass "상태 판정 실패 → scan --check rc 1" || fail "판정 실패 check: rc=$RC out=$OUT"
}
test_scan_write_failures() {
  local M st; [[ "$(id -u)" -ne 0 ]] || return 0
  M="$(mk_repo sc4)"; st="$(stage_dir sc4)"
  mkreq "$M" a state=done seq=5 notified=
  : >"$st/lines"; chmod 444 "$st/lines"
  pq "$M" scan --stage-dir "$st"
  [[ "$RC" -eq 6 && ! -s "$st/queue" ]] && pass "lines 쓰기 실패 → 6, queue 에 열쇠 없음" || fail "lines RO: rc=$RC queue=$(cat "$st/queue" 2>/dev/null)"
  st="$(stage_dir sc4b)"
  RD_WATCH_SCAN_RO_QUEUE=1 pq "$M" scan --stage-dir "$st"
  [[ "$RC" -eq 6 && -s "$st/lines" && ! -s "$st/queue" ]] && pass "queue 쓰기 실패(RD_WATCH_SCAN_RO_QUEUE) → 6" || fail "queue RO: rc=$RC"
  [[ -z "$(pqf "$M" "pq_get a notified")" ]] && pass "쓰기 실패 뒤에도 notified 그대로" || fail "RO notified 변함"
  chmod u+w "$st/queue" 2>/dev/null
  st="$(stage_dir sc4c)"
  pq "$M" scan --stage-dir "$st"
  [[ "$RC" -eq 0 && "$(count_lines "$st/lines" '\[요청 5\]')" == 1 ]] && pass "새 묶음의 다음 scan 이 같은 요청 번호의 줄을 한 번 냄" || fail "재scan: rc=$RC lines=$(cat "$st/lines" 2>/dev/null)"
}
# 끝난 지 한 시간이 지나 보관된 미전달 done 도 데몬 훑기가 전달한다(사용자 결정 2026-12-10). 데몬이 처음 훑기 전에 끝난 것·
#   이미 알린 것은 전달하지 않고, 확정 뒤에는 다시 내지 않는다.
set_done_at() { awk -v t="$2" 'index($0,"done-at=")==1{print "done-at=" t; next}{print}' "$1" >"$1.n" && mv "$1.n" "$1"; }
test_scan_archived() {
  local M d st st2 now; M="$(mk_repo sc6)"; d="$(pqf "$M" pq_dir)"; st="$(stage_dir sc6)"; st2="$(stage_dir sc6b)"
  now="$(date +%s)"
  printf '%s\n' "$((now-10000))" >"$d/watchd-since"
  mkreq "$M" a state=done seq=7
  mkreq "$M" b state=done seq=8
  mkreq "$M" c state=done seq=9 notified=done
  set_done_at "$d/a.req" "$((now-5000))"; set_done_at "$d/b.req" "$((now-20000))"; set_done_at "$d/c.req" "$((now-5000))"
  pq "$M" status
  [[ ! -f "$d/a.req" && -f "$d/done/a/0000000001.req" ]] && pass "알리지 않은 done 도 한 시간 뒤 보관 폴더로 옮김" || fail "보관: $(ls -R "$d" 2>/dev/null | tr '\n' ' ')"
  pq "$M" scan --check
  [[ "$RC" -eq 0 ]] && pass "보관된 미전달 결과가 있으면 scan --check rc 0" || fail "보관본 check: rc=$RC out=$OUT"
  pq "$M" scan --stage-dir "$st"
  if [[ "$(count_lines "$st/lines" '^발행 결과')" == 1 ]] && grep -q '^발행 결과 a: .*\[요청 7\]$' "$st/lines" \
    && grep -qxF '@archive a/0000000001.req' "$st/queue" && grep -qxF '@seen b/0000000001.req' "$st/queue" && grep -qxF '@seen c/0000000001.req' "$st/queue"; then
    pass "보관본: 미전달만 한 줄, 데몬 이전에 끝난 것·알린 것은 줄 없이 표시만"
  else
    fail "보관본 scan: rc=$RC lines=$(cat "$st/lines" 2>/dev/null) queue=$(cat "$st/queue" 2>/dev/null)"
  fi
  pq "$M" scan-commit --stage-dir "$st"
  [[ "$RC" -eq 0 && ! -f "$st/queue" && "$(grep -c . "$d/watchd-seen" 2>/dev/null)" == 3 ]] && pass "scan-commit 이 보관본 셋을 watchd-seen 에 남김" || fail "보관본 commit: rc=$RC seen=$(cat "$d/watchd-seen" 2>/dev/null)"
  pq "$M" scan --stage-dir "$st2"
  [[ "$RC" -eq 3 && ! -e "$st2/lines" ]] && pass "확정 뒤 다시 훑으면 보관본을 다시 내지 않고 rc 3" || fail "보관본 재scan: rc=$RC lines=$(cat "$st2/lines" 2>/dev/null)"
  # watchd-seen 의 줄과 줄 전체가 같을 때만 같은 보관본이다 — 기록된 a/0000000001.req 를 끝에 품은 ba/0000000001.req 는 전달한다.
  st2="$(stage_dir sc6c)"
  mkreq "$M" ba state=done seq=10
  set_done_at "$d/ba.req" "$((now-5000))"
  pq "$M" status
  pq "$M" scan --stage-dir "$st2"
  if [[ "$RC" -eq 0 && "$(count_lines "$st2/lines" '^발행 결과')" == 1 ]] && grep -q '^발행 결과 ba: .*\[요청 10\]$' "$st2/lines"; then
    pass "기록된 보관본 이름을 품은 다른 보관본은 건너뛰지 않음(줄 전체 일치)"
  else
    fail "줄 전체 일치: rc=$RC lines=$(cat "$st2/lines" 2>/dev/null)"
  fi
}
# 한 시간 경계: 보관 전에 담은 결과는 보관 뒤 다시 훑어도 한 줄, 전달 뒤 확정이 경계를 넘어도 다시 내지 않음,
#   보관본 안내는 같은 slug 의 새 요청이 아니라 그 보관본을 가리킴.
test_scan_archive_boundary() {
  local M d st st2 now; M="$(mk_repo sc7)"; d="$(pqf "$M" pq_dir)"; st="$(stage_dir sc7)"; st2="$(stage_dir sc7b)"
  # 시계를 멈춰 경계를 1초 단위로 본다. 실제 시계로 두면 준비가 늦어진 만큼 결과가 나이를 먹어 훑기 전에 보관 대상이 된다.
  now="$(date +%s)"; freeze_clock "$now"
  printf '%s\n' "$((now-10000))" >"$d/watchd-since"
  mkreq "$M" a state=done seq=7 "reason=첫결과"
  set_done_at "$d/a.req" "$((now-3599))"
  pq "$M" scan --stage-dir "$st"
  set_done_at "$d/a.req" "$((now-3600))"
  pq "$M" status
  pq "$M" scan --stage-dir "$st"
  [[ "$(count_lines "$st/lines" '^발행 결과 a:')" == 1 ]] && grep -qxF '@seen a/0000000001.req' "$st/queue" && pass "보관 전에 담은 결과는 보관 뒤 다시 훑어도 한 줄, 보관본은 표시만" || fail "경계 중복: lines=$(cat "$st/lines") queue=$(cat "$st/queue")"
  pq "$M" scan-commit --stage-dir "$st"
  mkreq "$M" a state=failed seq=8 "reason=newer"
  pq "$M" scan --stage-dir "$st2"
  [[ "$(count_lines "$st2/lines" '\[요청 7\]')" == 0 && "$(count_lines "$st2/lines" '\[요청 8\]')" == 1 ]] && pass "확정 뒤 보관본(요청 7)은 다시 내지 않고 새 요청(8)만 냄" || fail "경계 재전달: $(cat "$st2/lines" 2>/dev/null)"
  local M2 d2 s3 s4; M2="$(mk_repo sc8)"; d2="$(pqf "$M2" pq_dir)"; s3="$(stage_dir sc8)"; s4="$(stage_dir sc8b)"
  printf '%s\n' "$((now-10000))" >"$d2/watchd-since"
  mkreq "$M2" b state=done seq=3
  set_done_at "$d2/b.req" "$((now-1500))"
  pq "$M2" scan --stage-dir "$s3"
  # 훑기와 확정 사이에 한 시간이 흐른 것을 내용을 바꾸지 않고 흉내 낸다 — 확정 때만 보관 기준을 1000초로 줄인다.
  RC=0; pqf "$M2" "_PQ_DONE_KEEP=1000; pq_cmd_scan_commit --stage-dir '$s3'" || RC=$?
  [[ "$RC" -eq 0 && "$(pqf "$M2" "pq_get b notified")" == done ]] && pass "전달 뒤 확정이 한 시간을 넘겨도 notified 기록" || fail "경계 확정: rc=$RC notified=$(pqf "$M2" "pq_get b notified")"
  pq "$M2" scan --stage-dir "$s4"
  [[ ! -e "$s4/lines" ]] && pass "경계를 넘겨 확정한 결과는 보관 뒤 다시 내지 않음" || fail "경계 확정 뒤 재전달: $(cat "$s4/lines")"
  local M3 d3 s5 s6; M3="$(mk_repo sc9)"; d3="$(pqf "$M3" pq_dir)"; s5="$(stage_dir sc9)"; s6="$(stage_dir sc9b)"
  printf '%s\n' "$((now-10000))" >"$d3/watchd-since"
  mkreq "$M3" c state=done seq=4 "reason=보관사유"
  set_done_at "$d3/c.req" "$((now-5000))"
  pq "$M3" status
  mkreq "$M3" c state=failed seq=5 "reason=newer"
  pq "$M3" scan --stage-dir "$s5"
  if grep -q "^발행 결과 c: 성공 (보관사유) → .*보관본 $d3/done/c/0000000001.req.*\[요청 4\]$" "$s5/lines" && ! grep -q 'rd publish status' "$s5/lines"; then
    pass "보관본 안내는 그 보관본의 사유·경로·요청 번호를 씀"
  else
    fail "보관본 안내: lines=$(cat "$s5/lines" 2>/dev/null) queue=$(cat "$s5/queue" 2>/dev/null) files=$(cd "$d3" && find . -type f | tr '\n' ' ') since=$(cat "$d3/watchd-since")"
  fi
  # 보관 뒤 다시 훑지 않고 확정: 보관본을 찾아 watchd-seen 에 남기고, 같은 slug 의 새 요청이 있어도 그 notified 는 그대로.
  local M4 d4 s7 s8; M4="$(mk_repo sc10)"; d4="$(pqf "$M4" pq_dir)"; s7="$(stage_dir sc10)"; s8="$(stage_dir sc10b)"
  printf '%s\n' "$((now-10000))" >"$d4/watchd-since"
  mkreq "$M4" e state=done seq=7
  mkreq "$M4" g state=done seq=2
  set_done_at "$d4/e.req" "$((now-3599))"; set_done_at "$d4/g.req" "$((now-3599))"
  pq "$M4" scan --stage-dir "$s7"
  set_done_at "$d4/e.req" "$((now-3600))"; set_done_at "$d4/g.req" "$((now-3600))"
  pq "$M4" status
  mkreq "$M4" g state=failed seq=3 "reason=newer"
  pq "$M4" scan-commit --stage-dir "$s7"
  if [[ "$RC" -eq 0 ]] && grep -qxF 'e/0000000001.req' "$d4/watchd-seen" && grep -qxF 'g/0000000001.req' "$d4/watchd-seen" && [[ -z "$(pqf "$M4" "pq_get g notified")" ]]; then
    pass "보관 뒤 재훑기 없이 확정해도 보관본을 watchd-seen 에 남기고 같은 slug 새 요청의 notified 는 그대로"
  else
    fail "보관 뒤 확정: rc=$RC seen=$(cat "$d4/watchd-seen" 2>/dev/null) g.notified=$(pqf "$M4" "pq_get g notified")"
  fi
  pq "$M4" scan --stage-dir "$s8"
  [[ "$(count_lines "$s8/lines" '\[요청 7\]')" == 0 && "$(count_lines "$s8/lines" '\[요청 2\]')" == 0 && "$(count_lines "$s8/lines" '\[요청 3\]')" == 1 ]] && pass "그 뒤 훑기는 이미 전달한 보관본을 다시 내지 않고 새 요청만 냄" || fail "보관 뒤 확정 재전달: $(cat "$s8/lines" 2>/dev/null)"
}
# 끝난 요청을 보관한 뒤 같은 초에 다시 요청해도 번호가 다르다. 같은 초를 결정적으로 만들려고 보관본 번호를 지금 초보다
#   뒤로 둔다(같은 초의 번호와 같은 조건: 새 번호 후보 <= 보관본 번호).
test_request_seq_after_archive() {
  local W d s1 now; W="$(mk_work sq1 pq-seq)"; d="$(pqf "$W" pq_dir)"
  now="$(date +%s)"
  mkreq "$W" pq-seq state=done seq=$(( (now + 100) * 1000 ))
  pqf "$W" "pq_lock && _pq_archive_file '$d/pq-seq.req' pq-seq; pq_unlock"
  pqf "$W" "pq_lock && _pq_write_request pq-seq requested '' herdr x fr/pq-seq h; pq_unlock"
  s1="$(pqf "$W" "pq_get pq-seq seq")"
  [[ -f "$d/done/pq-seq/0000000001.req" && "$s1" -gt $(( (now + 100) * 1000 )) ]] && pass "보관 뒤 같은 초 재요청의 번호가 보관본 번호보다 큼" || fail "재요청 번호: seq=$s1 archived=$(( (now + 100) * 1000 ))"
}
# 훑기가 요청을 읽은 뒤 사유를 읽기 전에 같은 slug 재요청이 끼어든다(재요청은 앞선 done 을 보관하고 새 요청을 쓴다).
#   앞선 번호의 줄은 보관본의 사유를 한 번만 담고, 새 요청의 사유는 새 번호에만 붙는다.
test_scan_rerequest_race() {
  local M d st st2 now; M="$(mk_repo sc11)"; d="$(pqf "$M" pq_dir)"; st="$(stage_dir sc11)"; st2="$(stage_dir sc11b)"
  now="$(date +%s)"; printf '%s\n' "$((now-10000))" >"$d/watchd-since"
  mkreq "$M" a state=done seq=7 "reason=앞결과"
  PQ_RACE_FLAG="$TMP/race.sc11" PQ_RACE_STAGE="$st" pqf "$M" '
    eval "$(declare -f _pq_reason | sed "1s/_pq_reason/_pq_reason_orig/")"
    _pq_reason() {
      if [[ "$1" == a && ! -f "$PQ_RACE_FLAG" ]]; then
        : >"$PQ_RACE_FLAG"
        _pq_archive_file "$_PQ_DIR_VAL/a.req" a
        pq_set a state=failed seq=8 reason=newer notified=
      fi
      _pq_reason_orig "$@"
    }
    pq_cmd_scan --stage-dir "$PQ_RACE_STAGE" >/dev/null 2>&1'
  if [[ -f "$TMP/race.sc11" && "$(count_lines "$st/lines" '\[요청 7\]')" == 1 ]] && grep -q '^발행 결과 a: 성공 (앞결과) .*\[요청 7\]$' "$st/lines" && ! grep -q newer "$st/lines"; then
    pass "재요청이 끼어든 훑기: 앞선 번호의 줄은 보관본 사유로 한 번, 새 요청 사유는 섞이지 않음"
  else
    fail "재요청 경합: lines=$(cat "$st/lines" 2>/dev/null) queue=$(cat "$st/queue" 2>/dev/null)"
  fi
  pq "$M" scan-commit --stage-dir "$st"
  pq "$M" scan --stage-dir "$st2"
  [[ "$(count_lines "$st2/lines" '\[요청 7\]')" == 0 ]] && grep -q '^발행 결과 a: 실패 (newer) .*\[요청 8\]$' "$st2/lines" && pass "다음 훑기는 새 요청(8)만 그 사유로 냄" || fail "재요청 경합 다음: $(cat "$st2/lines" 2>/dev/null)"
}
# 같은 번호 안에서 요청이 바뀌는 경합: 훑기가 결과 줄을 만드는 사이 사용자 승인 대상이 승인되거나(granted), 부분 완료가
#   재시도 뒤 새 사유로 다시 부분 완료가 된다. 지난 내용의 줄은 내지 않고, 확정은 바뀐 결과를 알린 것으로 기록하지 않는다.
test_scan_same_seq_change_race() {
  local M d st st2 st3 st4; M="$(mk_repo sc12)"; d="$(pqf "$M" pq_dir)"; st="$(stage_dir sc12)"; st2="$(stage_dir sc12b)"; st3="$(stage_dir sc12c)"; st4="$(stage_dir sc12d)"
  mkreq "$M" u state=user-approval seq=5 "reason=호출세션소실"
  PQ_RACE_FLAG="$TMP/race.sc12" PQ_RACE_STAGE="$st" pqf "$M" '
    eval "$(declare -f _pq_reason | sed "1s/_pq_reason/_pq_reason_orig/")"
    _pq_reason() {
      if [[ "$1" == u && ! -f "$PQ_RACE_FLAG" ]]; then : >"$PQ_RACE_FLAG"; pq_set u state=granted reason=; fi
      _pq_reason_orig "$@"
    }
    pq_cmd_scan --stage-dir "$PQ_RACE_STAGE" >/dev/null 2>&1'
  [[ -f "$TMP/race.sc12" ]] && ! grep -q '^발행 결과 u:' "$st/lines" 2>/dev/null && pass "훑는 사이 승인되면 지난 승인 안내 줄을 내지 않음" || fail "승인 경합: $(cat "$st/lines" 2>/dev/null)"
  mkreq "$M" p state=partial seq=9 "reason=옛사유"
  pq "$M" scan --stage-dir "$st2"
  grep -q '^발행 결과 p: .*옛사유' "$st2/lines" || fail "부분 완료 첫 줄 없음: $(cat "$st2/lines" 2>/dev/null)"
  mkreq "$M" p state=running
  mkreq "$M" p state=partial "reason=재검증실패새사유"
  pq "$M" scan-commit --stage-dir "$st2"
  [[ "$RC" -eq 0 && -z "$(pqf "$M" "pq_get p notified")" ]] && pass "전달 뒤 같은 번호로 다시 부분 완료되면 확정이 notified 를 쓰지 않음" || fail "재시도 확정: rc=$RC notified=$(pqf "$M" "pq_get p notified")"
  pq "$M" scan --stage-dir "$st3"
  grep -q '^발행 결과 p: .*재검증실패새사유.*\[요청 9\]$' "$st3/lines" && pass "다음 훑기가 새 사유의 부분 완료를 냄" || fail "재시도 다음 훑기: $(cat "$st3/lines" 2>/dev/null)"
  pq "$M" scan-commit --stage-dir "$st3"
  pq "$M" scan --stage-dir "$st4"
  ! grep -q '^발행 결과 p:' "$st4/lines" 2>/dev/null && pass "새 사유를 확정한 뒤에는 다시 내지 않음" || fail "재시도 확정 뒤: $(cat "$st4/lines")"
  # 전달이 미뤄져 같은 묶음을 이어 쓰는 경로: 옛 사유 줄 뒤에 새 사유 줄이 붙고, 확정은 새 사유를 알린 것으로 기록한다.
  local st5; st5="$(stage_dir sc12e)"
  mkreq "$M" q state=partial seq=11 "reason=미커밋변경"
  pq "$M" scan --stage-dir "$st5"
  mkreq "$M" q state=running
  mkreq "$M" q state=partial "reason=push미확인"
  pq "$M" scan --stage-dir "$st5"
  if [[ "$(count_lines "$st5/lines" '^발행 결과 q:')" == 2 ]] && [[ "$(grep '^발행 결과 q:' "$st5/lines" | tail -n 1)" == *push미확인*'[요청 11]' ]] && grep -q '미커밋변경' "$st5/lines"; then
    pass "이어 쓴 묶음: 같은 번호·상태의 옛 사유 줄 뒤에 새 사유 줄(나중 줄이 지금 결과)"
  else
    fail "이어 쓴 묶음: $(cat "$st5/lines" 2>/dev/null)"
  fi
  pq "$M" scan-commit --stage-dir "$st5"
  [[ "$(pqf "$M" "pq_get q notified")" == partial ]] && pass "이어 쓴 묶음 확정은 새 사유를 알린 것으로 기록" || fail "이어 쓴 묶음 확정: notified=$(pqf "$M" "pq_get q notified")"
}
# 옛 감시가 사유를 읽은 뒤 확정하기 전에 같은 번호의 재시도가 다른 사유로 끝난다. 옛 감시는 지난 사유를 내지 않고
#   알림도 확정하지 않으며, 다음 데몬 훑기가 새 사유를 낸다.
test_watch_same_seq_change_race() {
  local M st out; M="$(mk_repo sc13)"; st="$(stage_dir sc13)"
  mkreq "$M" p state=partial seq=9 "reason=옛사유"
  out="$(PQ_RACE_FLAG="$TMP/race.sc13" pqf "$M" '
    eval "$(declare -f _pq_reason | sed "1s/_pq_reason/_pq_reason_orig/")"
    _pq_reason() {
      local r; r="$(_pq_reason_orig "$@")"
      if [[ "$1" == p && ! -f "$PQ_RACE_FLAG" ]]; then : >"$PQ_RACE_FLAG"; pq_set p state=running notified= reason=; pq_set p state=partial "reason=새사유"; fi
      printf "%s" "$r"
    }
    _pq_watch_scan')"
  if [[ -f "$TMP/race.sc13" ]] && ! grep -q '옛사유' <<<"$out" && [[ -z "$(pqf "$M" "pq_get p notified")" ]]; then
    pass "옛 감시: 읽는 사이 재시도로 사유가 바뀌면 지난 사유를 내지 않고 알림도 확정하지 않음"
  else
    fail "옛 감시 경합: out=$out notified=$(pqf "$M" "pq_get p notified")"
  fi
  pq "$M" scan --stage-dir "$st"
  grep -q '^발행 결과 p: .*새사유.*\[요청 9\]$' "$st/lines" && pass "다음 데몬 훑기가 새 사유를 냄" || fail "옛 감시 경합 뒤 훑기: $(cat "$st/lines" 2>/dev/null)"
}
# 찌르기: 스크립트 폴더를 사본으로 만들고(lifecycle 은 복사, 나머지는 링크) 실패 코드로 끝나는 대역 watchd.py 를 둔다.
test_poke_after_request() {
  local FK="$TMP/pokefake" W e n o1 o2 r1 r2 calls="$TMP/poke.calls"
  mkdir -p "$FK/watchd"
  for e in "$SCRIPT_DIR/.."/*; do
    n="$(basename "$e")"; case "$n" in lifecycle|watchd) continue ;; esac
    ln -s "$e" "$FK/$n"
  done
  cp -R "$SCRIPT_DIR" "$FK/lifecycle"
  printf 'import sys\nopen(%s, "a").write(" ".join(sys.argv[1:]) + "\\n")\nsys.exit(1)\n' "\"$calls\"" >"$FK/watchd/watchd.py"
  : >"$calls"
  W="$(mk_work pk1 pq-poke)"
  mkdir -p "$W/rd-workflow/config"
  printf '{"publish_approval":"user"}\n' >"$W/rd-workflow/config/workflow.json"
  git -C "$W" add -A && git -C "$W" commit -q -m "approval=user"
  o1="$(cd "$W" && project_root="$W" RD_WATCHD_DISABLE=1 bash "$FK/lifecycle/publish_queue.sh" request 2>&1)"; r1=$?
  sleep 0.5
  [[ ! -s "$calls" ]] && pass "RD_WATCHD_DISABLE=1 이면 찌르지 않음" || fail "DISABLE 인데 찌름: $(cat "$calls")"
  # 제품은 찌르기를 0.1초씩 20번(약 2초) 기다리고 끊는다. 부하로 대역이 늦게 떠도 끊기지 않게 그 기다림만 3초씩으로 늘린다.
  o2="$(sleep() { [[ "$1" == 0.1 ]] && set -- 3; command sleep "$@"; }; export -f sleep
    cd "$W" && project_root="$W" RD_WATCHD_DISABLE= bash "$FK/lifecycle/publish_queue.sh" request 2>&1)"; r2=$?
  waitfor 'grep -qx poke "$calls"'
  grep -qx poke "$calls" && pass "request 뒤 watchd.py poke 를 부름" || fail "poke 안 불림: $(cat "$calls")"
  [[ "$r1" -eq "$r2" && "$o1" == "$o2" && "$r2" -eq 10 ]] && pass "poke 가 실패해도 request 의 종료 코드·출력 그대로" || fail "poke 영향: rc $r1/$r2 out1=$o1 out2=$o2"
  # 끝난 poke 의 번호는 다른 프로그램이 새로 받을 수 있으므로 종료 신호를 보내지 않는다. 이미 없는 대상에 보낸 신호만 적는다.
  #   부하로 대역이 늦게 떠도 상한에 끊기지 않게 기다림을 0.5초씩으로 늘린다.
  RD_WATCHD_DISABLE= project_root="$W" bash -c 'source "$1"; dead="$2"
    sleep() { [[ "$1" == 0.1 ]] && set -- 0.5; command sleep "$@"; }
    kill() { [[ "$1" == -0 ]] || builtin kill -0 "${@: -1}" 2>/dev/null || echo "$*" >>"$dead"; builtin kill "$@"; }
    _pq_poke; wait' _ "$FK/lifecycle/publish_queue.sh" "$TMP/poke.dead" >/dev/null 2>&1
  [[ "$(grep -cx poke "$calls")" -eq 2 && ! -s "$TMP/poke.dead" ]] && pass "끝난 poke 의 번호에 신호를 보내지 않음" || fail "끝난 poke 에 보낸 신호: $(cat "$TMP/poke.dead" 2>/dev/null) calls=$(cat "$calls")"
}

# --- 탭 정리 (publish-watch-close-finished-tab)
# 정리 호출(_pq_tidy_tasks_list)과 세션 상태(_pq_tidy_busy)는 대역으로 바꾼다 — 탭을 닫는 규칙은 test_tasks_list.sh 가 본다.
#   대역 세션은 $TIDY_DIR/busy.<slug> 가 있으면 작업 중이다. 대역 정리는 부른 slug 를 $TIDY_DIR/calls 에 남기고, 다른 작업과
#   이름 앞부분이 같은 작업(<slug>-2)의 줄을 섞어 낸다.
cat >"$TMP/tidy_stub.sh" <<'TSEOF'
_pq_tidy_busy() { [[ -f "$TIDY_DIR/busy.$1" ]]; }
_pq_tidy_tasks_list() {
  printf '%s\n' "$1" >>"$TIDY_DIR/calls"
  printf '작업 표\n\n정리 보류: other — 점유. 재시도: x\n탭 닫음: %s\n정리됨: %s — worktree·로컬 브랜치 제거, 색인 행 삭제\n정리됨: %s-2 — 로컬 브랜치 제거\n' "$1" "$1" "$1"
}
TSEOF
test_tidy_watch() {
  local M d out
  M="$(mk_repo td1)"; d="$(pqf "$M" pq_dir)"; export TIDY_DIR="$TMP/td1.tidy"; mkdir -p "$TIDY_DIR"
  pqf "$M" "tasks_index_upsert ta launch=ok launch-backend=herdr launch-tab=tT; tasks_index_upsert tb launch=ok" >/dev/null
  mkreq "$M" ta state=done seq=1
  mkreq "$M" tb state=done seq=1
  out="$(pqf "$M" _pq_watch_scan)"
  [[ "$(cut -f1 "$d/tidy" 2>/dev/null | tr '\n' ' ')" == "ta " && "$out" == *"발행 결과 ta: "*"탭 정리: "*"--close-tab-only ta"* && "$out" == *"발행 결과 tb: "* ]] \
    && pass "감시가 알린 성공 가운데 herdr 탭을 기록한 작업만 탭 정리 대기에 올리고 안내함" || fail "탭 정리 올리기: tidy=$(cat "$d/tidy" 2>&1) out=$out"
  : >"$TIDY_DIR/busy.ta"
  out="$(pqf "$M" "source '$TMP/tidy_stub.sh'; _pq_tidy_pass; echo rc=\$?")"
  [[ "$out" == "rc=1" && ! -f "$TIDY_DIR/calls" && "$(cut -f1 "$d/tidy")" == ta ]] \
    && pass "세션이 작업 중이면 정리를 부르지 않고 대기에 남김" || fail "작업 중: out=$out calls=$(cat "$TIDY_DIR/calls" 2>&1) tidy=$(cat "$d/tidy")"
  rm -f "$TIDY_DIR/busy.ta"
  out="$(RD_PQ_TIDY_POLL=0 pqf "$M" "source '$TMP/tidy_stub.sh'; pq_cmd_watch --timeout 300; echo rc=\$?")"
  if [[ "$out" == *"탭 정리 ta:"$'\n'"  탭 닫음: ta"$'\n'"  정리됨: ta — worktree"* && "$out" != *other* && "$out" != *"ta-2"* \
        && "$out" == *"rd publish watch 를 다시"*"rc=0" && "$(cat "$TIDY_DIR/calls")" == ta ]] && ! _tidy_has_line "$d" ta; then
    pass "입력 대기가 되면 감시가 정리를 한 번 부르고 그 작업의 줄만 사건으로 내고 끝남"
  else
    fail "감시 정리: out=$out calls=$(cat "$TIDY_DIR/calls" 2>&1) tidy=$(cat "$d/tidy" 2>&1)"
  fi
  # 기다림 상한이 지난 줄은 작업 중이어도 한 번 부르고 지운다. 색인에서 빠진 작업은 출력 없이 지운다.
  : >"$TIDY_DIR/calls"; : >"$TIDY_DIR/busy.tc"
  pqf "$M" "tasks_index_upsert tc launch=ok launch-backend=herdr launch-tab=tT" >/dev/null
  printf 'tc\t1\ngone\t%s\n' "$(date +%s)" >"$d/tidy"
  out="$(pqf "$M" "source '$TMP/tidy_stub.sh'; _pq_tidy_pass; echo rc=\$?")"
  [[ "$out" == *"탭 정리 tc (세션이 1800초 안에 입력 대기가 되지 않아"* && "$out" != *gone* && "$out" == *"rc=0" && "$(cat "$TIDY_DIR/calls")" == tc && ! -s "$d/tidy" ]] \
    && pass "기다림 상한이 지나면 지금 상태로 한 번 부르고, 색인에 없는 작업은 조용히 지움" || fail "상한·색인 없음: out=$out calls=$(cat "$TIDY_DIR/calls") tidy=$(cat "$d/tidy")"
  # 질문 창 때문에 정리 보류로 끝나면 질문 창에 답한 뒤 다시 정리하는 명령을 붙인다.
  out="$(pqf "$M" "_pq_tidy_tasks_list() { printf '정리 보류: %s — 점유 — 세션이 /w 안에 있음 (탭: 세션이 승인·질문 창을 띄움). 재시도: x\n' \"\$1\"; }; _pq_tidy_report tq 1800")"
  [[ "$out" == *"정리 보류: tq — "*$'\n'"  질문 창에 답한 뒤 기본 체크아웃에서 rd task list 를 다시 실행하면 탭을 닫습니다"* ]] \
    && pass "정리 보류 사유가 승인·질문 창이면 답한 뒤 rd task list 를 다시 실행하라고 안내함" || fail "질문 창 보류 안내: out=$out"
}
_tidy_has_line() { awk -F'\t' -v s="$2" '$1 == s {f=1} END {exit !f}' "$1/tidy" 2>/dev/null; }
# 세션 상태 판정은 실제 함수로 본다. herdr 대역이 탭 tT 의 에이전트 상태를 바꿔 내고, 다른 탭(tO)의 작업 중 세션은 섞어 둔다.
test_tidy_busy_states() {
  local M b f r="" s row
  M="$(mk_repo td2)"; b="$TMP/td2.bin"; mkdir -p "$b"; f="$TMP/td2.agents"
  printf '#!/usr/bin/env bash\n[[ -f "%s.fail" ]] && exit 1\n[[ "$1 $2" == "agent list" ]] && cat "%s"\n[[ "$1 $2" == "pane read" && -f "%s.screen" ]] && cat "%s.screen"\nexit 0\n' "$f" "$f" "$f" "$f" >"$b/herdr"; chmod +x "$b/herdr"
  pqf "$M" "tasks_index_upsert ta launch=ok launch-backend=herdr launch-tab=tT" >/dev/null
  # dialog: herdr 가 idle 로 보는 세션의 화면에 선택 창이 떠 있다(좁은 탭에서 하단 안내가 낱말 사이에서 줄바꿈된 모양).
  for s in working blocked unknown dialog idle,done none fail; do
    row='{"tab_id":"tO","pane_id":"q1","agent_status":"working"}'
    case "$s" in
      working|blocked|unknown) row="$row,{\"tab_id\":\"tT\",\"pane_id\":\"p1\",\"agent_status\":\"idle\"},{\"tab_id\":\"tT\",\"pane_id\":\"p2\",\"agent_status\":\"$s\"}" ;;
      dialog|idle,done) row="$row,{\"tab_id\":\"tT\",\"pane_id\":\"p1\",\"agent_status\":\"idle\"},{\"tab_id\":\"tT\",\"pane_id\":\"p2\",\"agent_status\":\"done\"}" ;;
    esac
    printf '{"result":{"agents":[%s]}}' "$row" >"$f"
    rm -f "$f.fail" "$f.screen"; [[ "$s" == fail ]] && : >"$f.fail"
    [[ "$s" == dialog ]] && printf '%s\n' '대화 글' ' ☐ 정리 후보' '정리 후보를 FR 로 등록할까요?' '❯ 1. 등록 (권장)' '  2. 등록하지 않음' '' \
      'Enter to select · ↑/↓ to navigate · Esc to' 'cancel' >"$f.screen"
    r="$r $s=$(PATH="$b:$PATH" pqf "$M" '_pq_tidy_busy ta && echo wait || echo go')"
  done
  [[ "$r" == " working=wait blocked=wait unknown=wait dialog=wait idle,done=go none=go fail=wait" ]] \
    && pass "작업 중·승인 창·판정 불가·조회 실패, 입력 대기로 보여도 화면에 선택 창이 있으면 기다리고, 입력 대기·에이전트 없음이면 정리로 넘김" || fail "세션 상태 판정:$r"
  # herdr app 작업은 탭 기록이 없어도 대상이고, 에이전트 이름으로 hc get 의 상태를 본다.
  printf '#!/usr/bin/env bash\n[[ "$*" == "get th --json" ]] || exit 1\ncat "%s"\n[[ ! -s "%s" ]] || ! grep -q error "%s"\n' "$f" "$f" "$f" >"$b/hc"; chmod +x "$b/hc"
  pqf "$M" "tasks_index_upsert th launch=ok launch-backend=hc" >/dev/null
  r="$(PATH="$b:$PATH" pqf "$M" '_pq_tidy_eligible th && echo 대상')"
  for s in working blocked null idle done finished gone fail; do
    case "$s" in
      null) row='{"state":"live","status":null}' ;;
      finished) row='{"state":"finished","status":null}' ;;
      gone) row='{"error":{"kind":"not_found"}}' ;;
      fail) row='' ;;
      *) row="{\"state\":\"live\",\"status\":{\"state\":\"$s\"}}" ;;
    esac
    printf '%s' "$row" >"$f"
    r="$r $s=$(PATH="$b:$PATH" pqf "$M" '_pq_tidy_busy th && echo wait || echo go')"
  done
  [[ "$r" == "대상 working=wait blocked=wait null=wait idle=go done=go finished=go gone=go fail=wait" ]] \
    && pass "herdr app 작업도 탭 정리 대상이고, 입력 대기·끝남·없음이면 정리로 넘기고 그 밖은 기다림" || fail "hc 세션 상태 판정:$r"
}
# 정리 호출은 대역 없이 실제 _pq_tidy_tasks_list 로 본다. 기본 체크아웃에 받은 위치·인자를 남기는 가짜 rd 를 두고, 작업 worktree 에서
#   부른다. 세션 상태는 herdr 대역이 unknown 에서 idle 로 바뀐다 — unknown 주기는 부르지 않고 idle 주기에 한 번만 불러야 한다.
test_tidy_real_call() {
  local M W b f out
  M="$(mk_repo td4)"; W="$TMP/td4-w"; b="$TMP/td4.bin"; f="$TMP/td4.agents"; mkdir -p "$b" "$M/rd-workflow/scripts"
  git -C "$M" worktree add -q -b fr/tw "$W" master 2>/dev/null
  printf '#!/usr/bin/env bash\nprintf "%%s|%%s\\n" "$PWD" "$*" >>"%s"\nprintf "작업 표\\n\\n탭 닫음: %%s\\n정리됨: %%s — worktree·로컬 브랜치 제거, 색인 행 삭제\\n" "$4" "$4"\n' "$TMP/td4.calls" >"$M/rd-workflow/scripts/rd"
  printf '#!/usr/bin/env bash\n[[ "$1 $2" == "agent list" ]] && cat "%s"\nexit 0\n' "$f" >"$b/herdr"; chmod +x "$b/herdr"
  pqf "$W" "tasks_index_upsert tw launch=ok launch-backend=herdr launch-tab=tT; pq_lock; _pq_tidy_add tw; pq_unlock" >/dev/null
  printf '{"result":{"agents":[{"tab_id":"tT","pane_id":"p1","agent_status":"unknown"}]}}' >"$f"
  out="$(PATH="$b:$PATH" pqf "$W" '_pq_tidy_pass; echo rc=$?')"
  [[ "$out" == "rc=1" && ! -f "$TMP/td4.calls" ]] && pass "세션 상태가 unknown 이면 정리를 부르지 않고 대기에 남김" || fail "unknown 주기: out=$out calls=$(cat "$TMP/td4.calls" 2>&1)"
  printf '{"result":{"agents":[{"tab_id":"tT","pane_id":"p1","agent_status":"idle"}]}}' >"$f"
  out="$(RD_PQ_TIDY_POLL=0 PATH="$b:$PATH" pqf "$W" 'pq_cmd_watch --timeout 300; echo rc=$?')"
  [[ "$out" == *"탭 정리 tw:"$'\n'"  탭 닫음: tw"$'\n'"  정리됨: tw — "* && "$out" == *"rc=0" && "$(cat "$TMP/td4.calls")" == "$M|task list --close-tab-only tw" ]] \
    && pass "입력 대기가 되면 기본 체크아웃에서 rd task list --close-tab-only <slug> 를 한 번 부르고 그 출력을 사건으로 냄" || fail "실제 정리 호출: out=$out calls=$(cat "$TMP/td4.calls" 2>&1)"
}
test_tidy_cmd() {
  local M d out
  M="$(mk_repo td3)"; d="$(pqf "$M" pq_dir)"; export TIDY_DIR="$TMP/td3.tidy"; mkdir -p "$TIDY_DIR"
  pqf "$M" "tasks_index_upsert tc launch=ok launch-backend=herdr launch-tab=tT; tasks_index_upsert tn launch=none" >/dev/null
  # 세션이 두 번 작업 중으로 보인 뒤 입력 대기가 된다
  out="$(RD_PQ_TIDY_POLL=0 pqf "$M" "source '$TMP/tidy_stub.sh'; _pq_tidy_busy() { local n; n=\$(cat \"\$TIDY_DIR/n\" 2>/dev/null || echo 0); echo \$((n+1)) >\"\$TIDY_DIR/n\"; (( n < 2 )); }; pq_cmd_tidy tc; echo rc=\$?")"
  [[ "$out" == *"탭 정리 tc:"$'\n'"  탭 닫음: tc"* && "$out" == *"rc=0" && "$(cat "$TIDY_DIR/n")" == 3 && "$(cat "$TIDY_DIR/calls")" == tc ]] && ! _tidy_has_line "$d" tc \
    && pass "rd publish tidy <slug> 가 입력 대기까지 기다렸다가 정리를 한 번 부르고 rc 0" || fail "tidy 명령: out=$out n=$(cat "$TIDY_DIR/n" 2>&1) calls=$(cat "$TIDY_DIR/calls" 2>&1)"
  : >"$TIDY_DIR/calls"; : >"$TIDY_DIR/busy.tc"
  out="$(pqf "$M" "source '$TMP/tidy_stub.sh'; pq_cmd_tidy tc --timeout 0; echo rc=\$?")"
  [[ "$out" == *"대기 시간 초과"*"rc=4" && ! -s "$TIDY_DIR/calls" ]] && _tidy_has_line "$d" tc \
    && pass "tidy --timeout 을 넘기면 rc 4, 정리하지 않고 대기에 남김" || fail "tidy 시간 초과: out=$out calls=$(cat "$TIDY_DIR/calls")"
  out="$(pqf "$M" "source '$TMP/tidy_stub.sh'; pq_cmd_tidy tn --timeout 0; echo rc=\$?")"
  [[ "$out" == *"탭 정리 tn:"*"rc=0" && "$(cat "$TIDY_DIR/calls")" == tn ]] \
    && pass "herdr 탭을 기록하지 않은 작업은 기다리지 않고 바로 정리를 부름" || fail "tidy 비 herdr: out=$out calls=$(cat "$TIDY_DIR/calls")"
}

# 공유 데몬 경로에서 호출 세션이 탭 정리를 빠뜨리면 한 번 알린다(publish-tidy-skipped-stop-hook). 없으면 새는 실수: 정리가 남은
#   성공이 「→ 없음」 으로 전달되고 다시 알리는 것이 없음 / 정리 중·정리됨·/fr do 줄기·탭 없는 작업에도 알림 / 같은 알림이 되풀이됨.
scan_once() {  # <repo> <묶음 이름> <재알림 초> — 훑고 확정한다. 줄은 $OUT, 훑기 rc 는 $RC
  local dir rc; dir="$(stage_dir "$2")"
  RD_PQ_TIDY_REMIND="$3" pq "$1" scan --stage-dir "$dir"; rc=$RC
  pq "$1" scan-commit --stage-dir "$dir"
  OUT="$(cat "$dir/lines" 2>/dev/null)"; RC=$rc
}
test_tidy_due() {
  local M d out
  M="$(mk_repo td6)"; d="$(pqf "$M" pq_dir)"; export TIDY_DIR="$TMP/td6.tidy"; mkdir -p "$TIDY_DIR" "$M/rd-workflow-workspace/.lifecycle/fr-do"
  pqf "$M" 'for n in ta tr tf tg tk; do tasks_index_upsert $n launch=ok launch-backend=herdr launch-tab=tT state=cleanup-pending; done
    tasks_index_upsert tn launch=ok state=cleanup-pending
    for n in ta tr tf tg tk tn; do pq_set $n state=done seq=1; done
    pq_lock; _pq_tidy_add tr; pq_unlock' >/dev/null
  printf 'tf\ta\n' >"$M/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"
  scan_once "$M" td61 9999
  out="$(printf '%s\n' "$OUT" | grep 'rd publish tidy' | sed 's/^발행 결과 \([^:]*\):.*rd publish tidy \([^ ]*\) .*/\1=\2/' | tr '\n' ' ')"
  [[ "$out" == "ta=ta tg=tg tk=tk " && "$(grep -c '^발행 결과' <<<"$OUT")" == 6 ]] \
    && pass "성공 줄: 정리가 남은 작업에만 할 일을 적고 정리 중·/fr do 줄기·탭 없는 작업에는 적지 않음" || fail "성공 줄 할 일: $OUT"
  scan_once "$M" td62 9999
  [[ -z "$OUT" && "$RC" -eq 0 ]] && pass "기다리는 동안은 줄 없이 rc 0(데몬이 저장소를 빼지 않음)" || fail "재알림 전: rc=$RC out=$OUT"
  # tk 는 정리를 불렀지만 보류로 행이 남은 작업, tg 는 다른 정리가 끝내 색인에서 빠진 작업이다.
  pqf "$M" "source '$TMP/tidy_stub.sh'; pq_cmd_tidy tk; tasks_index_remove tg" >/dev/null
  scan_once "$M" td63 0
  [[ "$(grep -c . <<<"$OUT")" == 1 && "$OUT" == "탭 정리 안 됨 ta: "*"rd publish tidy ta "*"[요청 1]" ]] \
    && pass "정리를 부른 기록이 없는 작업만 다시 알림(부른 작업·이미 정리된 작업은 알리지 않음)" || fail "재알림: $OUT due=$(cat "$d/tidy-due" 2>&1)"
  scan_once "$M" td64 0
  [[ -z "$OUT" && "$RC" -eq 3 && ! -s "$d/tidy-due" ]] && pass "한 번 알린 뒤에는 되풀이하지 않고 rc 3" || fail "되풀이: rc=$RC out=$OUT"
}
# 전달·확정이 어긋난 때와 보관된 성공. 없으면 새는 실수: 방금 부른 정리를 부르지 않았다고 알림 / 전달이 밀린 사이 정리된 작업을 알림 /
#   같은 slug 로 새로 띄운 작업의 탭을 정리하라고 안내함.
test_tidy_due_late() {
  local M d n out now s1 s2
  M="$(mk_repo td7)"; d="$(pqf "$M" pq_dir)"; export TIDY_DIR="$TMP/td7.tidy"; mkdir -p "$TIDY_DIR"
  s1="$(stage_dir td7r1)"; s2="$(stage_dir td7r2)"
  # tb 는 첫 훑기 전에, tk 는 전달과 확정 사이에 정리를 불렀지만 보류로 행이 남은 작업이다. 둘 다 부른 것으로 본다.
  #   tg 는 전달이 밀린 사이 정리하고 같은 slug 로 새로 띄운 작업(정리 대기 아님)이다. 밀린 성공 줄의 정리 명령을 걷어낸다.
  #   ta 는 전달이 밀린 사이 한 시간이 지나 보관된다(watchd-since 전에 끝나 보관본에서는 다시 만들 수 없다). 줄을 잃지 않는다.
  pqf "$M" "source '$TMP/tidy_stub.sh'"'; for n in tk ta tb tg; do tasks_index_upsert $n launch=ok launch-backend=herdr launch-tab=tT state=cleanup-pending; pq_set $n state=done seq=3; done; pq_cmd_tidy tb' >/dev/null
  pq "$M" scan --stage-dir "$s1"; out="$(grep -o 'rd publish tidy t.' "$s1/lines" | cut -d' ' -f4 | tr '\n' ' ')"
  pqf "$M" "tasks_index_upsert tg state=" >/dev/null; set_done_at "$d/ta.req" "$(($(date +%s)-5000))"
  pq "$M" scan --stage-dir "$s1"
  [[ "$out" == "ta tg tk " && "$(cut -d: -f1 "$s1/lines" | sort | tr '\n' ' ')" == "발행 결과 ta 발행 결과 tb 발행 결과 tg 발행 결과 tk " && "$(grep '^@' "$s1/queue")" == "@seen ta/"*.req ]] \
    && [[ "$(grep -o 'rd publish tidy t.' "$s1/lines" | cut -d' ' -f4 | tr '\n' ' ')" == "ta tk " ]] \
    && pass "밀린 성공 줄은 보관돼도 한 줄씩 남고 정리 명령만 지금 상태에 맞춤" || fail "밀린 성공 줄: 처음=$out lines=$(cat "$s1/lines") queue=$(cat "$s1/queue")"
  pqf "$M" "source '$TMP/tidy_stub.sh'; pq_cmd_tidy tk" >/dev/null
  pq "$M" scan-commit --stage-dir "$s1"
  [[ "$(cut -f1 "$d/tidy-due")" == ta ]] && pass "첫 훑기 전, 전달과 확정 사이에 부른 정리도 부른 것으로 봄" || fail "확정 전 정리: due=$(cat "$d/tidy-due" 2>&1)"
  # 전달하지 못한 재알림은 다음 훑기가 지금 상태로 다시 만든다 — 그사이 정리된 작업의 줄은 빠진다.
  RD_PQ_TIDY_REMIND=0 pq "$M" scan --stage-dir "$s2"; out="$(cut -d: -f1 "$s2/lines" 2>/dev/null)"
  RD_PQ_TIDY_REMIND=0 pq "$M" scan --stage-dir "$s2"
  [[ "$out" == "탭 정리 안 됨 ta" && "$(cut -d: -f1 "$s2/lines")" == "$out" ]] && pass "전달 전에 다시 훑어도 재알림은 한 줄" || fail "재알림 중복: $(cat "$s2/lines" 2>&1)"
  pqf "$M" "tasks_index_remove ta" >/dev/null
  RD_PQ_TIDY_REMIND=0 pq "$M" scan --stage-dir "$s2"
  [[ ! -s "$s2/lines" ]] && pass "전달 전에 정리된 작업의 재알림은 다음 훑기에서 빠짐" || fail "낡은 재알림: $(cat "$s2/lines")"
  pq "$M" scan-commit --stage-dir "$s2"
  # 한 시간이 지나 보관된 성공도 할 일을 적고 다시 알림 대상에 올린다.
  now="$(date +%s)"; printf '%s\n' "$((now-10000))" >"$d/watchd-since"
  #   같은 slug 로 새로 띄운 작업(tw, 정리 대기 아님)의 탭은 지난 성공의 정리 대상이 아니다.
  pqf "$M" "tasks_index_upsert ta launch=ok launch-backend=herdr launch-tab=tT state=cleanup-pending; tasks_index_upsert tw launch=ok launch-backend=herdr launch-tab=tN" >/dev/null
  for n in ta tw; do mkreq "$M" "$n" state=done seq=2 notified=; set_done_at "$d/$n.req" "$((now-5000))"; done
  scan_once "$M" td7a 9999
  [[ "$OUT" == *"발행 결과 tw: "* && "$OUT" != *"rd publish tidy tw"* ]] && pass "같은 slug 로 새로 띄운 작업의 탭을 지난 성공의 정리 대상으로 적지 않음" || fail "새 작업 오안내: $OUT"
  OUT="$(grep -v ' tw: ' <<<"$OUT")"
  [[ "$OUT" == "발행 결과 ta: "*"보관본 "*"rd publish tidy ta "*"[요청 2]" && "$(cut -f1,2 "$d/tidy-due")" == $'ta\t2' ]] \
    && pass "보관된 뒤 전달한 성공도 할 일을 적고 다시 알림 대상에 올림" || fail "보관본 할 일: $OUT due=$(cat "$d/tidy-due" 2>&1)"
}

# hc(herdr app) 작업도 발행 성공 뒤 탭 정리 대기에 오른다. 세션 상태는 실제 판정(_pq_tidy_busy → 백엔드 tidy_state)으로 보고
#   hc 대역이 working 에서 idle 로 바뀐다 — working 주기는 부르지 않고 idle 주기에 정리를 한 번 부른다(fr-do-session-backend-herdr-app V5).
test_tidy_hc() {
  local M d b f out stub
  M="$(mk_repo td5)"; d="$(pqf "$M" pq_dir)"; b="$TMP/td5.bin"; f="$TMP/td5.hcget"; mkdir -p "$b"
  export TIDY_DIR="$TMP/td5.tidy"; mkdir -p "$TIDY_DIR"
  printf '#!/usr/bin/env bash\n[[ "$1" == get ]] && cat "%s"\nexit 0\n' "$f" >"$b/hc"; chmod +x "$b/hc"
  stub='_pq_tidy_tasks_list() { printf "%s\n" "$1" >>"$TIDY_DIR/calls"; printf "탭 닫음: %s\n" "$1"; }'
  pqf "$M" "tasks_index_upsert th launch=ok launch-backend=hc" >/dev/null
  mkreq "$M" th state=done seq=1
  out="$(pqf "$M" _pq_watch_scan)"
  [[ "$(cut -f1 "$d/tidy" 2>/dev/null | tr '\n' ' ')" == "th " ]] \
    && pass "hc 작업의 발행 성공도 탭 정리 대기에 올림" || fail "hc 탭 정리 올리기: tidy=$(cat "$d/tidy" 2>&1) out=$out"
  printf '{"address":"t7","state":"live","status":{"state":"working"},"status_ms":1}' >"$f"
  out="$(PATH="$b:$PATH" pqf "$M" "$stub; _pq_tidy_pass; echo rc=\$?")"
  [[ "$out" == "rc=1" && ! -f "$TIDY_DIR/calls" ]] && _tidy_has_line "$d" th \
    && pass "hc 세션이 작업 중이면 정리를 부르지 않고 대기에 남김" || fail "hc 작업 중: out=$out calls=$(cat "$TIDY_DIR/calls" 2>&1)"
  printf '{"address":"t7","state":"live","status":{"state":"idle"},"status_ms":2}' >"$f"
  out="$(PATH="$b:$PATH" pqf "$M" "$stub; _pq_tidy_pass; echo rc=\$?")"
  [[ "$out" == *"탭 정리 th:"$'\n'"  탭 닫음: th"*"rc=0" && "$(cat "$TIDY_DIR/calls" 2>/dev/null)" == th ]] && ! _tidy_has_line "$d" th \
    && pass "hc 세션이 입력 대기가 되면 정리를 한 번 부름" || fail "hc 입력 대기: out=$out calls=$(cat "$TIDY_DIR/calls" 2>&1) tidy=$(cat "$d/tidy" 2>&1)"
}

# --no-worktree 배치(FR no-worktree-publish-run-ff-misjudge) — 작업 worktree 가 기본 체크아웃 자신이고 fr/<slug> 를 체크아웃했다.
# mk_nowt <name> <slug>: 기준 저장소 사본에서 fr/<slug> 로 바꾼 기본 체크아웃 경로를 낸다. Status·호출 세션·감시 생존 표시는 mk_work 와 같다.
mk_nowt() {
  local name="$1" slug="$2" main="$TMP/$1"
  cp -R "$TMP/base.git" "$TMP/$name.git"
  git clone -q --local "$TMP/$name.git" "$main" 2>/dev/null
  git -C "$main" config user.name rd-test; git -C "$main" config user.email rd-test@example.invalid
  git -C "$main" switch -q -c "fr/$slug"
  mkdir -p "$main/rd-workflow-workspace/.lifecycle"
  printf 'schema=1\nshort-title=%s\nstatus=아카이브 보류\nfr-branch=fr/%s\nworktree-path=%s\nsource-fr=-\nreview-session=null\nbase-commit=x\ncreated-at=2026-12-16-0000\n' "$slug" "$slug" "$main" >"$main/rd-workflow-workspace/.lifecycle/task-state"
  git -C "$main" add -A && git -C "$main" commit -q -m task-state
  pqf "$main" "tasks_index_upsert '$slug' launch=ok caller-backend=herdr caller-id=wX:p1" >/dev/null
  pqf "$main" "pq_beat watch"
  printf '%s\n' "$main"
}
# archive 대역: 부른 위치의 브랜치와 인자를 PQ_ARCH_LOG 에 남긴다. PQ_NOWT_FAIL 이 있으면 병합 없이 실패하고,
#   기본 브랜치(master)가 아닌 곳에서 부르면 실제 archive.sh 처럼 병합할 수 없어 실패한다.
cat >"$TMP/archive_nowt.sh" <<'AEOF'
#!/usr/bin/env bash
printf 'branch=%s args=%s\n' "$(git symbolic-ref -q --short HEAD)" "$*" >>"$PQ_ARCH_LOG"
[[ -z "${PQ_NOWT_FAIL:-}" ]] || { echo "archive: 대역 실패" >&2; exit 1; }
[[ "$(git symbolic-ref -q --short HEAD)" == master ]] || { echo "archive: 기본 브랜치가 아닙니다" >&2; exit 1; }
git merge -q --no-ff -m merge "fr/$PQ_SLUG" || exit 1
git tag "fr/t/$PQ_SLUG"
git push -q origin master "fr/t/$PQ_SLUG" 2>&1 || exit 1
AEOF
chmod +x "$TMP/archive_nowt.sh"
# 없으면 새는 실수: run 이 fr 브랜치 위에서 archive.sh 를 불러 병합할 기본 브랜치가 없고, 리뷰 우회 안내로 막힌다(옛 결함).
test_run_no_worktree() {
  W="$(mk_nowt rnw1 nwa)"
  export RD_PQ_ARCHIVE="$TMP/archive_nowt.sh" PQ_MAIN="$W" PQ_SLUG=nwa PQ_ARCH_LOG="$TMP/rnw1.log"
  mkstate nwa granted
  pq "$W" run
  local log; log="$(cat "$PQ_ARCH_LOG" 2>/dev/null)"
  [[ "$RC" -eq 0 && "$(getk nwa state)" == done && "$log" == "branch=master args=--task nwa" && "$(git -C "$W" symbolic-ref -q --short HEAD)" == master ]] \
    && pass "--no-worktree 배치의 run → 기본 브랜치로 바꾼 뒤 archive.sh --task nwa 로 발행, done" \
    || fail "--no-worktree run: rc=$RC state=$(getk nwa state) log=$log branch=$(git -C "$W" symbolic-ref -q --short HEAD) out=$OUT"
}
# 없으면 새는 실수: 발행이 실패한 뒤 체크아웃이 기본 브랜치에 남아, 그 자리의 rd publish request·run 이 slug 를 정하지 못한다.
test_run_no_worktree_fail_restores() {
  W="$(mk_nowt rnw2 nwb)"
  export RD_PQ_ARCHIVE="$TMP/archive_nowt.sh" PQ_MAIN="$W" PQ_SLUG=nwb PQ_ARCH_LOG="$TMP/rnw2.log" PQ_NOWT_FAIL=1
  mkstate nwb granted
  pq "$W" run
  [[ "$RC" -eq 1 && "$(getk nwb state)" == failed && "$(cat "$PQ_ARCH_LOG" 2>/dev/null)" == "branch=master args=--task nwb" \
     && "$(git -C "$W" symbolic-ref -q --short HEAD)" == fr/nwb && "$OUT" == *"작업 브랜치(fr/nwb)로 되돌렸습니다"* ]] \
    && pass "--no-worktree 배치의 발행 실패 → 체크아웃을 fr/nwb 로 되돌리고 failed" \
    || fail "--no-worktree 실패 복귀: rc=$RC state=$(getk nwb state) log=$(cat "$PQ_ARCH_LOG" 2>&1) branch=$(git -C "$W" symbolic-ref -q --short HEAD) out=$OUT"
}

# 이름의 한글만 다른 브랜치의 등록을 막는 등록으로 보지 않는다. 없으면 새는 실수: 등록이 없는데 다른 작업의 worktree 를 확인하라고 안내한다.
# macOS awk 는 en_US.UTF-8 에서 서로 다른 한글을 == 로 같다고 하므로 그런 환경이면 그 로캘로 부른다.
test_blocking_registration_hangul() {
  local r="$TMP/breg" out
  git init -q -b main "$r" && git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init \
    && git -C "$r" worktree add -q -b fr/개발 "$TMP/breg-개발" || { fail "막는 등록(한글): 준비 실패"; return; }
  if LC_ALL=en_US.UTF-8 awk 'BEGIN{exit !("상세"=="제목")}' 2>/dev/null; then local -x LC_ALL=en_US.UTF-8; fi
  out="$(pqf "$r" "_pq_blocking_registration '$TMP/breg-배포' fr/배포 '$r'")"
  [[ -z "$out" ]] && pass "이름의 한글만 다른 브랜치·경로의 등록은 막는 등록이 아님" || fail "막는 등록(한글): out=$out"
}

SEQ_CASES="test_config_default_caller test_config_invalid_user test_config_file_without_key test_cancel_granted_releases_slot test_cancel_running_refused test_cancel_terminal_and_missing test_cancel_more_states test_status_line test_status_orders_by_seq test_corrupt_req_is_undecidable test_stale_lock_reclaimed test_stale_guard_cleared test_lock_reclaim_rechecks_pid test_lock_without_pid test_unlock_not_owner test_live_lock_blocks test_unimplemented_and_usage"
PAR_CASES="test_scan_stage_and_commit test_scan_rerequest_seq test_scan_check_and_exit_codes test_scan_write_failures test_scan_archived test_scan_archive_boundary test_request_seq_after_archive test_scan_rerequest_race test_scan_same_seq_change_race test_watch_same_seq_change_race test_poke_after_request test_slot_state_must_hold test_prune_done_path_with_space test_request_user_mode test_request_no_caller test_request_preconditions test_request_auto_files_ok test_request_hangul_conflict test_request_auto_plus_code test_request_newline_path test_precheck_task_state_auto test_precheck_index_merge_fails test_precheck_index_merge_ok test_precheck_merger_missing test_gitlink_desc_and_optin test_gitlink_pr_mode_no_auto test_gitlink_diverged test_gitlink_fetch_timeout test_gitlink_rollback test_gitlink_crisscross test_gitlink_base_not_gitlink test_request_undecidable test_request_caller_lost test_request_parks_stray test_request_duplicate_updates test_next_blocked_by_merge_head test_next_oldest_first test_next_parallel_single_grant test_next_refuses_with_corrupt test_approve_user_approval test_run_without_grant test_run_twice test_run_head_changed test_run_success test_partial_retry test_partial_reverify_keeps_slot test_partial_recover_with_worktree test_detached_request_branch test_partial_other_checkout test_partial_orphan_recover_published test_partial_orphan_unpublished test_partial_orphan_publish_choice test_recover_alive_pid test_recover_not_merged test_recover_orphan_archive test_recover_lock_owner test_exec_refused_after_recover test_exec_records_pgid_then_recover_refused test_exec_stale_token_next_generation test_exec_refused_non_running_state test_run_failed_reason_last_line test_wait_wakes_on_grant test_wait_timeout test_wait_caller_lost test_request_watch_warning test_wait_watch_gone test_watch_no_default_timeout test_watch_on_request test_watch_on_result test_watch_result_between_watches test_watch_claim_rechecks test_real_archive_partial_recovery test_status_wait_reason test_recover_ps_fail test_exec_ps_fail test_request_bypass_rejects test_request_bypass_passes test_request_bypass_cleared test_run_bypass_hint test_user_approval_bypass_shown test_request_no_record test_request_dup_published test_request_dup_same_slug test_request_dup_rerun_ok test_request_dup_claim_warns test_request_dup_own_remote_ahead test_request_dup_own_rebased test_request_dup_timeout_retry test_request_dup_timeout_unverified test_request_dup_timeout_then_found test_grant_shows_dup_unverified test_auto_mode_source test_auto_request_direct test_auto_request_pr_mode test_auto_request_preconditions test_auto_request_ineligible test_auto_nofr test_auto_request_lost test_auto_wait_lost"
want() { [[ -z "${PQ_TEST_ONLY:-}" || "$PQ_TEST_ONLY" == "$1" ]]; }
# 탭 정리 사례(publish-watch-close-finished-tab) — 다른 줄기가 고치는 사례 목록 줄과 병합 충돌하지 않게 따로 덧붙임
PAR_CASES="$PAR_CASES test_tidy_watch test_tidy_busy_states test_tidy_cmd test_tidy_real_call"
# herdr app 탭 정리 사례(fr-do-session-backend-herdr-app) — 위와 같은 이유로 따로 덧붙임
PAR_CASES="$PAR_CASES test_tidy_hc"
# 읽을 수 없는 요청 파일 사례(publish-queue-unreadable-front-skip) — 다른 줄기가 고치는 사례 목록 줄과 병합 충돌하지 않게 따로 덧붙임
PAR_CASES="$PAR_CASES test_next_refuses_unreadable"
# --no-worktree 배치의 run 사례(no-worktree-publish-run-ff-misjudge) — 같은 이유로 따로 덧붙임. 둘 다 ps 로 프로세스 그룹을 확인한다
PAR_CASES="$PAR_CASES test_run_no_worktree test_run_no_worktree_fail_restores"
# 발행 명령 인자·REQUEST.md 되돌림 사례(publish-input-guards) — 같은 이유로 따로 덧붙임
PAR_CASES="$PAR_CASES test_args_rejected test_request_reset_check test_request_reset_nofr"
# 한글 이름 비교 사례(publish-hangul-compare-locale) — 같은 이유로 따로 덧붙임
PAR_CASES="$PAR_CASES test_blocking_registration_hangul"
# 탭 정리 빠뜨림 알림 사례(publish-tidy-skipped-stop-hook) — 같은 이유로 따로 덧붙임
PAR_CASES="$PAR_CASES test_tidy_due test_tidy_due_late"
# 발행 중 Ctrl-C 사례(ctrl-c-ignored-in-lifecycle-scripts) — 같은 이유로 따로 덧붙임. ps 로 프로세스 그룹을 확인한다
PAR_CASES="$PAR_CASES test_run_interrupted test_run_interrupted_around test_grant_interrupted"
# 고른 이름이 목록에 없거나 목록의 이름이 정의되지 않았으면 여기서 끝낸다. 그대로 돌리면 확인 0건이 ALL PASS 로 끝난다.
KNOWN=0
for t in $SEQ_CASES $PAR_CASES; do
  want "$t" && KNOWN=1
  declare -F "$t" >/dev/null || { echo "test_publish_queue.sh: 사례 목록에 있으나 정의되지 않은 사례: $t" >&2; exit 2; }
done
[[ "$KNOWN" -eq 1 ]] || { echo "test_publish_queue.sh: 사례 목록에 없는 PQ_TEST_ONLY 값: $PQ_TEST_ONLY" >&2; exit 2; }
# 실제 ps 를 한 번 실행해 쓸 수 있는지 정한다(샌드박스 등에서는 실패).
PQ_PS_OK=0
ps -o pgid= -p $$ >/dev/null 2>&1 && PQ_PS_OK=1
# ps 로 프로세스 그룹을 확인해야 하는 사례. 병렬 사례만 담는다(순차 루프는 표식이 stderr 에 닿지 않음).
PQ_NEEDS_PS="test_run_interrupted test_run_interrupted_around test_run_no_worktree test_run_no_worktree_fail_restores test_run_twice test_partial_other_checkout test_run_success test_partial_retry test_partial_reverify_keeps_slot test_recover_alive_pid test_recover_orphan_archive test_exec_records_pgid_then_recover_refused test_run_failed_reason_last_line test_real_archive_partial_recovery test_partial_orphan_publish_choice test_request_bypass_passes test_run_bypass_hint"
# pq_env_skip <사례>: ps 불가 환경이고 목록에 있으면 건너뜀 표식을 내고 0 을 반환한다.
pq_env_skip() {
  [[ "$PQ_PS_OK" -eq 0 ]] || return 1
  case " $PQ_NEEDS_PS " in *" $1 "*) ;; *) return 1 ;; esac
  printf 'env-skip: test_publish_queue %s — ps 를 쓸 수 없는 환경(프로세스 그룹 확인 불가)\n' "$1" >&2
  printf 'S\n' >>"$TMP/cnt"
  return 0
}
# 사례가 끝까지 돌면 끝 표식을 남긴다. 도중에 끊긴 사례(exit·정의 안 된 변수·신호)는 FAIL 줄도 없어 표식이 없는 것으로만 알 수 있다.
run_case() { "$1"; : >"$TMP/end.$1"; }
STARTED=""
for t in $SEQ_CASES; do want "$t" && STARTED="$STARTED $t"; done
for t in $SEQ_CASES $PAR_CASES; do
  case " $SEQ_CASES " in *" $t "*) continue ;; esac
  want "$t" || continue
  pq_env_skip "$t" && continue
  STARTED="$STARTED $t"
  ( trap bgclean EXIT; run_case "$t" ) >"$TMP/out.$t" 2>&1 &
done
(
  trap bgclean EXIT
  for t in $SEQ_CASES; do want "$t" && run_case "$t"; done
) >"$TMP/out.0seq" 2>&1 &
wait
for f in "$TMP/out.0seq" "$TMP"/out.test_*; do [[ -f "$f" ]] && cat "$f"; done
# 순차 사례는 한 셸에서 이어 돌므로 하나가 끊기면 뒤 사례도 함께 나온다. 첫 줄이 끊긴 사례다.
for t in $STARTED; do
  [[ -f "$TMP/end.$t" ]] || fail "사례가 끝까지 돌지 않음: $t"
done
[[ -z "${PQ_TEST_ONLY:-}" ]] && check_no_input_injection
PASS="$(grep -c '^P$' "$TMP/cnt")"; FAIL="$(grep -c '^F$' "$TMP/cnt")"; SKIP="$(grep -c '^S$' "$TMP/cnt")"

printf 'publish_queue: PASS=%d FAIL=%d SKIP=%d (%ds)\n' "$PASS" "$FAIL" "$SKIP" "$((SECONDS-T0))"
[[ "$FAIL" -eq 0 ]] && echo "ALL PASS"
[[ "$FAIL" -eq 0 ]]
