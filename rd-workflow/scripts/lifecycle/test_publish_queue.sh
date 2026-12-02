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
reset_q() { rm -f "$(pqf "$1" pq_dir)"/*.req "$(pqf "$1" pq_dir)/ACTIVE"; }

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
  kill "$lp" 2>/dev/null; wait "$lp" 2>/dev/null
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
  kill "$lp" 2>/dev/null; wait "$lp" 2>/dev/null
  if [[ "$rc" -eq 1 && -d "$d/.lock" && ! -d "$d/.lock.reclaim" ]]; then
    pass "읽은 뒤 락 pid 가 살아 있는 pid 로 바뀌면 회수하지 않음(가드 반납)"
  else
    fail "재확인: rc=$rc 락=$([[ -d "$d/.lock" ]] && echo 있음 || echo 없음)"
  fi
  rm -rf "$d/.lock"
}
test_lock_without_pid() {
  local d rc; d="$(pqf "$R" pq_dir)"
  mkdir "$d/.lock"
  rc=0; pqf "$R" "_pq_lock_reclaim '$d' ''" || rc=$?
  [[ "$rc" -eq 1 && -d "$d/.lock" ]] && pass "pid 없는 새 락은 회수하지 않음(mkdir 직후 구간)" || fail "새 pid 없는 락: rc=$rc"
  touch -t 200001010000 "$d/.lock"
  mkreq "$R" h state=requested
  OUT="$(cd "$R" && project_root="$R" RD_PQ_LOCK_TRIES=3 bash "$PQ" cancel h 2>&1)"; RC=$?
  [[ "$RC" -eq 0 && "$(pqf "$R" "pq_get h state")" == cancelled && ! -d "$d/.lock" ]] && pass "10초 넘게 pid 가 없는 락은 회수" || fail "오래된 pid 없는 락: rc=$RC out=$OUT"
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
  mkreq "$SP" old state=done seq=1
  mkreq "$SP" young state=done seq=2
  touch -t 200001010000 "$d/old.req"
  pq "$SP" status
  [[ ! -f "$d/old.req" && -f "$d/young.req" ]] && pass "공백 경로에서 7일 지난 done 만 정리" || fail "정리: old=$([[ -f "$d/old.req" ]] && echo 남음) young=$([[ -f "$d/young.req" ]] && echo 있음 || echo 없음)"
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
  pq "$W" request
  if [[ "$RC" -eq 10 && "$OUT" == *"사용자 승인 대상"* && ! -f "$(pqf "$W" pq_dir)/pq-a.req" ]]; then
    pass "설정 user → rc 10, 요청 파일 없음"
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
test_gitlink_fetch_timeout() {
  # AC0: 객체가 어디에도 없고 submodule 원격이 응답하지 않으면 상한 안에 rc 3, 하위 프로세스 종료, fetch 는 경로당 한 번.
  local r h0 h1 res t0 el pk="$TMP/gl4.pid" ck="$TMP/gl4.cnt" dk="$TMP/gl4.done"
  mc_gl_repo gl4; r="$TMP/gl4"
  git -C "$r/sub" config remote.origin.uploadpack "echo \$\$ > '$pk'; echo x >> '$ck'; sleep 30 && echo x > '$dk'; git-upload-pack"
  mg -C "$r" branch ours; mg -C "$r" branch theirs
  git -C "$r" checkout -q ours; mg -C "$r" update-index --cacheinfo "160000,1111111111111111111111111111111111111111,sub"; mg -C "$r" commit -q -m o
  git -C "$r" checkout -q theirs; mg -C "$r" update-index --cacheinfo "160000,2222222222222222222222222222222222222222,sub"; mg -C "$r" commit -q -m t
  git -C "$r" checkout -q master; mg -C "$r" submodule update -q 2>/dev/null
  h0="$(git -C "$r" rev-parse master)"; t0=$SECONDS
  res="$(RD_MERGE_FETCH_TIMEOUT=1 bash -c '
    source "$1/../_state_common.sh"; source "$1/_merge_precheck.sh"
    s=$SECONDS; rc1=0; rd_merge_gitlink_pick "$2" sub 1111111111111111111111111111111111111111 2222222222222222222222222222222222222222 || rc1=$?
    el=$((SECONDS - s)); kids="$(pgrep -P $$ | tr "\n" " ")"; done1=0; [[ -e "$3" ]] && done1=1
    rc2=0; out="$(rd_merge_conflicts "$2" ours theirs --gitlink-auto)" || rc2=$?
    printf "rc1=%s el=%s done1=%s kids=[%s] rc2=%s out=%s\n" "$rc1" "$el" "$done1" "$kids" "$rc2" "$out"' _ "$SCRIPT_DIR" "$r" "$dk" 2>"$r.err")"
  el=$((SECONDS - t0)); ERR="$(cat "$r.err")"
  h1="$(git -C "$r" rev-parse master)"
  [[ "$res" == "rc1=3 "* ]] && pass "fetch 시간 초과 → pick rc 3 (G4)" || fail "G4 rc: $res err=$ERR"
  # 「무한 대기 없음」 은 벽시계 문턱이 아니라 늦춘 원격의 완료 표식으로 판정한다. 원격은 30초 sleep 뒤에야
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
test_request_duplicate_updates() {
  local W n s1 s2; W="$(mk_work rq6 pq-f)"
  pq "$W" request; s1="$(pqf "$W" "pq_get pq-f seq")"
  [[ "$RC" -eq 0 ]] || fail "첫 요청: rc=$RC out=$OUT"
  pq "$W" request; s2="$(pqf "$W" "pq_get pq-f seq")"
  n="$(ls "$(pqf "$W" pq_dir)"/*.req | wc -l | tr -d ' ')"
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
  ( cd "$M" && project_root="$M" bash "$PQ" next >/dev/null 2>&1 ) &
  ( cd "$M" && project_root="$M" bash "$PQ" next >/dev/null 2>&1 ) &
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
# waitfor <식>: 최대 30초 동안 식이 참이 되길 기다린다.
waitfor() { local i; for i in $(seq 1 300); do eval "$1" && return 0; sleep 0.1; done; return 1; }
getk() { pqf "$W" "pq_get '$1' $2"; }

test_run_without_grant() {
  setup_run rn1 ra
  mkstate ra requested
  pq "$W" run
  [[ "$RC" -eq 1 && "$(logn)" == 0 ]] && pass "허가 없는 run → rc 1, archive 미호출" || fail "허가 없음: rc=$RC log=$(logn) out=$OUT"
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
  pq "$W" run
  [[ "$RC" -eq 1 && "$(getk re state)" == partial && "$(pqf "$W" pq_slot_get)" == re ]] && pass "재실행도 거부 → partial 유지" || fail "partial 2: rc=$RC state=$(getk re state) out=$OUT"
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
  bash -c 'sleep 600; : publish_queue.sh' & local lp=$!
  mkstate rg running "run-pid=$lp"
  pq "$W" recover rg
  local rc=$RC st; st="$(getk rg state)"
  pkill -P "$lp" 2>/dev/null; kill "$lp" 2>/dev/null; wait "$lp" 2>/dev/null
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
  kill "$lp" 2>/dev/null; wait "$lp" 2>/dev/null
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
  rm -rf "$ld"; kill "$lp" 2>/dev/null; wait "$lp" 2>/dev/null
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

# --- wait·watch (D9·D13). 백그라운드 프로세스는 --timeout 으로 스스로 끝나고, 사례 끝에서 한 번 더 정리한다.
bgrun() {  # <repo> <out> <args...>: 큐 명령을 백그라운드로 실행하고 pid 를 BGPID 에 담는다.
  local repo="$1" out="$2"; shift 2
  ( cd "$repo" && project_root="$repo" bash "$PQ" "$@" >"$out" 2>&1 ) &
  BGPID=$!
}
# runlim <초> <repo> <args...>: 상한 안에 끝나지 않으면 죽이고 RC=124. 출력은 $OUT.
runlim() {
  local lim="$1" repo="$2" f i p; shift 2
  f="$(mktemp "$TMP/rl.XXXXXX")" || { RC=125; OUT="mktemp 실패"; return 1; }
  bgrun "$repo" "$f" "$@"; p=$BGPID
  for i in $(seq 1 $((lim*10))); do kill -0 "$p" 2>/dev/null || break; sleep 0.1; done
  if kill -0 "$p" 2>/dev/null; then bgend "$p"; RC=124; else wait "$p"; RC=$?; fi
  OUT="$(cat "$f")"
}
bgend() { local p="$1"; kill "$p" 2>/dev/null; pkill -P "$p" 2>/dev/null; wait "$p" 2>/dev/null; }
test_wait_wakes_on_grant() {
  local W2 M2 rc; W2="$(mk_work wt1 wa)"; M2="$TMP/wt1"
  mkreq "$W2" wa state=requested seq=1 "worktree='$W2'" fr-branch=fr/wa
  bgrun "$W2" "$TMP/wt1.out" wait --timeout 60; local p=$BGPID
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
  bgend "$p"
}
test_wait_timeout() {
  local W2 rc out; W2="$(mk_work wt2 wb)"
  mkreq "$W2" wb state=requested seq=1
  # --timeout 을 지키지 않으면 runlim 이 죽여 rc 124 가 된다. 상한은 hang 방지라 부하에서 걸리지 않게 넉넉히 둔다
  runlim 60 "$W2" wait --timeout 1; rc=$RC; out="$OUT"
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
  bgrun "$W2" "$TMP/wt3.out" wait --timeout 60; local p=$BGPID
  wait "$p"; rc=$?
  if [[ "$rc" -eq 11 && "$(getk_in "$W2" wc state)" == user-approval && "$(cat "$TMP/wt3.out")" == *"rd publish approve"* ]]; then
    pass "wait 중 호출 세션 소실 → rc 11, user-approval, 승인 안내"
  else
    fail "wait 소실: rc=$rc state=$(getk_in "$W2" wc state) out=$(cat "$TMP/wt3.out")"
  fi
  [[ "$(cat "$TMP/wt3.out")" == *"--allow-gitlink-drop (사유: gx) · 근거: bx"* ]] && pass "표시:wait 소실" || fail "표시:wait 소실: $(cat "$TMP/wt3.out")"
  bgend "$p"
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
  runlim 60 "$W" wait --timeout 60; rc=$RC; out="$OUT"
  if [[ "$rc" -eq 5 && "$out" == *"호출 세션의 감시가 없습니다"* && "$(getk_in "$W" pw-c state)" == requested ]]; then
    pass "wait 중 감시 낡음 → rc 5, 경고, 요청은 requested 그대로"
  else
    fail "wait 감시 낡음: rc=$rc state=$(getk_in "$W" pw-c state) out=$out"
  fi
  # 같은 공백으로 다시 띄운 wait 는 곧바로 끝나지 않고 기다린다
  runlim 60 "$W" wait --timeout 1; rc=$RC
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
  bgrun "$M2" "$TMP/wt4.out" watch --timeout 60; local p=$BGPID
  sleep 0.5
  mkreq "$M2" r1 state=requested seq=1
  wait "$p"; rc=$?
  if [[ "$rc" -eq 0 && "$(cat "$TMP/wt4.out")" == *"rd publish next"* && "$(cat "$TMP/wt4.out")" == *"watch"* ]]; then
    pass "watch → 새 요청에 rc 0, 출력에 rd publish next 와 반복 안내"
  else
    fail "watch 요청: rc=$rc out=$(cat "$TMP/wt4.out")"
  fi
  bgend "$p"
}
test_watch_on_result() {
  local M2 rc; M2="$(mk_repo wt5)"
  mkreq "$M2" a state=running seq=1
  pqf "$M2" "pq_slot_set a"
  bgrun "$M2" "$TMP/wt5.out" watch --timeout 60; local p=$BGPID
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
  bgend "$p"
}
test_watch_result_between_watches() {
  local M2 rc1 rc2 out1 out2; M2="$(mk_repo wt6)"
  mkreq "$M2" a state=requested seq=1
  pq "$M2" next
  mkreq "$M2" a state=done
  pqf "$M2" pq_slot_clear
  # runlim 은 hang 방지용이다. 결과는 watch 자체 상한(--timeout)이 정하므로, 모든 사례를 한꺼번에 띄우는
  # 부하에서 걸리지 않게 넉넉히 둔다(5초는 부하 16, 20초는 부하 40 이상에서 먼저 걸렸다)
  runlim 60 "$M2" watch --timeout 3; rc1=$RC; out1="$OUT"
  runlim 60 "$M2" watch --timeout 1; rc2=$RC; out2="$OUT"
  if [[ "$rc1" -eq 0 && "$out1" == *a* && "$out1" == *"성공"* && "$rc2" -eq 4 ]]; then
    pass "감시 사이에 끝난 결과를 다음 watch 가 즉시 보고하고 두 번 보고하지 않음"
  else
    fail "watch 사이 결과: rc1=$rc1 out1=$out1 rc2=$rc2 out2=$out2"
  fi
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
  kill "$lp" 2>/dev/null; wait "$lp" 2>/dev/null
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
  pq "$W" watch --timeout 60   # 사용자 승인 사건이 있으면 바로 끝난다. runlim 상한은 병렬 부하에서 먼저 걸려 쓰지 않는다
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
  local W; W="$(mk_auto ar1 ar-a nocaller)"
  pq "$W" request
  if [[ "$RC" -eq 12 && ! -f "$(pqf "$W" pq_dir)/ar-a.req" && "$OUT" == *"발행 방식: 기본 브랜치 병합·push"* && "$OUT" == *"merge: fr/ar-a → master"* \
        && "$OUT" == *"미push 커밋(지금 로컬 기준): 0개"* && "$OUT" == *"archive.sh --auto-publish"* ]]; then
    pass "auto·호출 세션 없음·자격 충족 → rc 12, 요청 파일 없음, 예고 줄"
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
  pq "$W" request
  [[ "$RC" -eq 10 && "$OUT" == *"허가 슬롯"* && "$(pqf "$W" pq_slot_get)" == other ]] && pass "auto: 다른 작업이 슬롯을 쥠 → rc 10 + 사유, 슬롯 그대로" || fail "auto 슬롯: rc=$RC out=$OUT"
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
  bgrun "$W" "$TMP/aw1.out" wait --timeout 60; local p=$BGPID
  wait "$p"; rc=$?; bgend "$p"
  [[ "$rc" -eq 12 && "$(getk_in "$W" aw-a state)" == cancelled && "$(cat "$TMP/aw1.out")" == *"archive.sh --auto-publish"* ]] && pass "auto·대기 중 소실 → rc 12, cancelled" || fail "auto wait 소실: rc=$rc state=$(getk_in "$W" aw-a state) out=$(cat "$TMP/aw1.out")"
  W="$(mk_auto aw2 aw-b)"
  pqf "$W" "tasks_index_upsert aw-b caller-id=wX:p9" >/dev/null
  mkreq "$W" aw-b state=requested seq=1 "head=$(git -C "$W" rev-parse HEAD)" bypass-gitlink=gx bypass-basis=bx
  bgrun "$W" "$TMP/aw2.out" wait --timeout 60; p=$BGPID
  wait "$p"; rc=$?; bgend "$p"
  [[ "$rc" -eq 11 && "$(getk_in "$W" aw-b state)" == user-approval && "$(getk_in "$W" aw-b bypass-basis)" == bx ]] && pass "auto·대기 중 소실+저장된 우회 → rc 11, user-approval, 우회 보존" || fail "auto wait 우회: rc=$rc out=$(cat "$TMP/aw2.out")"
  W="$(mk_auto aw3 aw-c)"
  pqf "$W" "tasks_index_upsert aw-c caller-id=wX:p9" >/dev/null
  mkreq "$W" aw-c state=requested seq=1 "head=$(git -C "$W" rev-parse HEAD)"
  printf 'dirty\n' >"$W/dirty.txt"
  bgrun "$W" "$TMP/aw3.out" wait --timeout 60; p=$BGPID
  wait "$p"; rc=$?; bgend "$p"
  [[ "$rc" -eq 11 && "$(getk_in "$W" aw-c state)" == user-approval && "$(cat "$TMP/aw3.out")" == *"미커밋 변경"* ]] && pass "auto·대기 중 소실+요청 뒤 미커밋 변경 → rc 11 + 사유" || fail "auto wait dirty: rc=$rc out=$(cat "$TMP/aw3.out")"
  # 대기 중 소유자가 원격에서 auto 를 끔 → 소실 때 사용자 승인으로 가며 그 사유(정책 경고)를 함께 보입니다.
  W="$(mk_auto aw4 aw-d)"
  pqf "$W" "tasks_index_upsert aw-d caller-id=wX:p9" >/dev/null
  mkreq "$W" aw-d state=requested seq=1 "head=$(git -C "$W" rev-parse HEAD)"
  set_origin_cfg "$TMP/aw4" '{"publish_approval":"user"}' >/dev/null 2>&1
  bgrun "$W" "$TMP/aw4.out" wait --timeout 60; p=$BGPID
  wait "$p"; rc=$?; bgend "$p"
  [[ "$rc" -eq 11 && "$(getk_in "$W" aw-d state)" == user-approval && "$(cat "$TMP/aw4.out")" == *"publish_approval=auto 가"*"호출 세션이 사라졌습니다"* ]] \
    && pass "auto·대기 중 원격에서 auto 끔+소실 → rc 11, user-approval, 정책 경고와 승인 안내" || fail "auto wait 정책 철회: rc=$rc out=$(cat "$TMP/aw4.out")"
}

SEQ_CASES="test_config_default_caller test_config_invalid_user test_config_file_without_key test_cancel_granted_releases_slot test_cancel_running_refused test_cancel_terminal_and_missing test_cancel_more_states test_status_line test_status_orders_by_seq test_corrupt_req_is_undecidable test_stale_lock_reclaimed test_stale_guard_cleared test_lock_reclaim_rechecks_pid test_lock_without_pid test_unlock_not_owner test_live_lock_blocks test_unimplemented_and_usage"
PAR_CASES="test_slot_state_must_hold test_prune_done_path_with_space test_request_user_mode test_request_no_caller test_request_preconditions test_request_auto_files_ok test_request_hangul_conflict test_request_auto_plus_code test_request_newline_path test_precheck_task_state_auto test_precheck_index_merge_fails test_precheck_index_merge_ok test_precheck_merger_missing test_gitlink_desc_and_optin test_gitlink_pr_mode_no_auto test_gitlink_diverged test_gitlink_fetch_timeout test_gitlink_rollback test_gitlink_crisscross test_gitlink_base_not_gitlink test_request_undecidable test_request_caller_lost test_request_duplicate_updates test_next_blocked_by_merge_head test_next_oldest_first test_next_parallel_single_grant test_next_refuses_with_corrupt test_approve_user_approval test_run_without_grant test_run_twice test_run_head_changed test_run_success test_partial_retry test_partial_reverify_keeps_slot test_partial_recover_with_worktree test_detached_request_branch test_partial_other_checkout test_partial_orphan_recover_published test_partial_orphan_unpublished test_partial_orphan_publish_choice test_recover_alive_pid test_recover_not_merged test_recover_orphan_archive test_recover_lock_owner test_exec_refused_after_recover test_exec_records_pgid_then_recover_refused test_exec_stale_token_next_generation test_exec_refused_non_running_state test_run_failed_reason_last_line test_wait_wakes_on_grant test_wait_timeout test_wait_caller_lost test_request_watch_warning test_wait_watch_gone test_watch_no_default_timeout test_watch_on_request test_watch_on_result test_watch_result_between_watches test_real_archive_partial_recovery test_status_wait_reason test_recover_ps_fail test_exec_ps_fail test_request_bypass_rejects test_request_bypass_passes test_request_bypass_cleared test_run_bypass_hint test_user_approval_bypass_shown test_request_dup_published test_request_dup_same_slug test_request_dup_rerun_ok test_request_dup_claim_warns test_request_dup_own_remote_ahead test_auto_mode_source test_auto_request_direct test_auto_request_pr_mode test_auto_request_preconditions test_auto_request_ineligible test_auto_nofr test_auto_request_lost test_auto_wait_lost"
want() { [[ -z "${PQ_TEST_ONLY:-}" || "$PQ_TEST_ONLY" == "$1" ]]; }
# 실제 ps 를 한 번 실행해 쓸 수 있는지 정한다(샌드박스 등에서는 실패).
PQ_PS_OK=0
ps -o pgid= -p $$ >/dev/null 2>&1 && PQ_PS_OK=1
# ps 로 프로세스 그룹을 확인해야 하는 사례. 병렬 사례만 담는다(순차 루프는 표식이 stderr 에 닿지 않음).
PQ_NEEDS_PS="test_run_twice test_partial_other_checkout test_run_success test_partial_retry test_partial_reverify_keeps_slot test_recover_alive_pid test_recover_orphan_archive test_exec_records_pgid_then_recover_refused test_run_failed_reason_last_line test_real_archive_partial_recovery test_partial_orphan_publish_choice test_request_bypass_passes test_run_bypass_hint"
# pq_env_skip <사례>: ps 불가 환경이고 목록에 있으면 건너뜀 표식을 내고 0 을 반환한다.
pq_env_skip() {
  [[ "$PQ_PS_OK" -eq 0 ]] || return 1
  case " $PQ_NEEDS_PS " in *" $1 "*) ;; *) return 1 ;; esac
  printf 'env-skip: test_publish_queue %s — ps 를 쓸 수 없는 환경(프로세스 그룹 확인 불가)\n' "$1" >&2
  printf 'S\n' >>"$TMP/cnt"
  return 0
}
for t in $SEQ_CASES $PAR_CASES; do
  case " $SEQ_CASES " in *" $t "*) continue ;; esac
  want "$t" || continue
  pq_env_skip "$t" && continue
  "$t" >"$TMP/out.$t" 2>&1 &
done
(
  for t in $SEQ_CASES; do want "$t" && "$t"; done
) >"$TMP/out.0seq" 2>&1 &
wait
for f in "$TMP/out.0seq" "$TMP"/out.test_*; do [[ -f "$f" ]] && cat "$f"; done
[[ -z "${PQ_TEST_ONLY:-}" ]] && check_no_input_injection
PASS="$(grep -c '^P$' "$TMP/cnt")"; FAIL="$(grep -c '^F$' "$TMP/cnt")"; SKIP="$(grep -c '^S$' "$TMP/cnt")"

printf 'publish_queue: PASS=%d FAIL=%d SKIP=%d (%ds)\n' "$PASS" "$FAIL" "$SKIP" "$((SECONDS-T0))"
[[ "$FAIL" -eq 0 ]] && echo "ALL PASS"
[[ "$FAIL" -eq 0 ]]
