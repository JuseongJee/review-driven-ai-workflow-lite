#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export GIT_CONFIG_GLOBAL=/dev/null; export GIT_CONFIG_SYSTEM=/dev/null
PASS=0; FAIL=0
fail() { FAIL=$((FAIL+1)); printf '  FAIL: %s\n' "$1" >&2; }
pass() { PASS=$((PASS+1)); printf '  PASS: %s\n' "$1"; }

# 이 파일의 소스(_ROOT_FILES 아래)를 담고 있는 dev repo 루트를 위로 거슬러 찾는다
# (test_integration.sh setup_repo 관례). 배포본(단독 설치)에는 _ROOT_FILES 가 없으므로 skip.
PROJECT_ROOT=""
_search_dir="$SCRIPT_DIR"
while [[ "$_search_dir" != "/" ]]; do
  if [[ -d "$_search_dir/_ROOT_FILES" ]]; then PROJECT_ROOT="$_search_dir"; break; fi
  _search_dir="$(dirname "$_search_dir")"
done
if [[ -z "$PROJECT_ROOT" ]]; then
  printf '  (skip: _ROOT_FILES 없음 — 설치본 단독 환경)\n'
  exit 0
fi

TMP="$(mktemp -d)" || { echo "test_tasks_list.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMP" && -d "$TMP" ]] || { echo "test_tasks_list.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
PS_STUB_DIR=""
# 점유 대역(worktree 를 CWD 로 잡는 sleep)은 테스트가 끝낼 때까지 산다. 예전의 고정 수명(sleep 30)은 부하에서 재확인보다
# 먼저 끝나 점유가 저절로 풀렸다(2026-12-20 병렬 전수 — 「최대 재확인 보류」 사례가 정리됨으로 끝남). 중단 때도 남지 않게 여기서 끝낸다.
# 끝낸 대역은 _hold_stop 이 목록에서 뺀다. macOS 는 PID 를 99999 까지 차례로 쓰고 되돌아가므로(시험을 겹쳐 돌리면 몇 분이면 한 바퀴),
#   끝난 PID 를 목록에 두면 종료 때의 TERM 이 그 번호를 새로 받은 다른 시험의 프로세스(archive.sh 등)를 끊는다(2026-12-25).
# 대조용 대역 ps 가 이 목록을 읽으므로 환경변수로 내보낸다.
export RD_TEST_HOLD_PIDS=""
# bgalive <PID>: 이 셸이 띄워 아직 도는 자식인가. 끝난 자식의 PID 는 다른 시험이 새로 받을 수 있고 kill -0 은 그것과 구별하지 못해, 셸의 작업표로 가린다.
bgalive() { [ -n "$1" ] || return 1; case $'\n'"$(jobs -pr)"$'\n' in *$'\n'"$1"$'\n'*) return 0 ;; esac; return 1; }
#   disown 한 자식은 작업표에 나오지 않으므로 대역에는 쓰지 않는다.
_hold_stop() {  # <PID> — 대역을 끝내고 목록에서 뺀다. 빈 값이면 아무것도 하지 않는다(kill 0 은 프로세스 그룹 전체를 끊는다).
  local p keep=""
  [[ -n "${1:-}" ]] || return 0
  ! bgalive "$1" || kill "$1" 2>/dev/null || true; wait "$1" 2>/dev/null || true
  for p in $RD_TEST_HOLD_PIDS; do [[ "$p" == "$1" ]] || keep="$keep $p"; done
  RD_TEST_HOLD_PIDS="$keep"
}
trap 'for _p in $(jobs -pr); do kill "$_p" 2>/dev/null || true; done; rm -rf "$TMP" ${PS_STUB_DIR:+"$PS_STUB_DIR"}' EXIT
# macOS: /var → /private/var 심링크. git worktree 경로 표현을 일치시키기 위해 정규화한다.
TMP="$(cd "$TMP" && pwd -P)"

# fixture: repo + worktree 2개(alpha/beta 즉시 체크아웃, gamma 는 나중에) + 각자 task-state
# 스크립트 복사는 확장자 글롭이 아니라 디렉터리 단위로 한다 — 사유는 test_integration.sh
# 의 setup_repo() 주석 참조. hook 이 읽는 `.awk` 프로그램이 조용히 빠지는 것을 막는다.
( cd "$TMP" && \
  git init -q -b main && \
  git config user.email test@example.com && \
  git config user.name test && \
  if [[ -f "$PROJECT_ROOT/_ROOT_FILES/CURRENT_TASK.md" ]]; then \
    cp "$PROJECT_ROOT/_ROOT_FILES/CURRENT_TASK.md" CURRENT_TASK.md; \
  else \
    printf '# Current Task\n\n## Short Title\n-\n\n## Status\n대기 중\n' > CURRENT_TASK.md; \
  fi && \
  if [[ -f "$PROJECT_ROOT/_ROOT_FILES/REQUEST.md" ]]; then \
    cp "$PROJECT_ROOT/_ROOT_FILES/REQUEST.md" REQUEST.md; \
  else \
    printf '# Change Request\n\n## Source FR\n-\n' > REQUEST.md; \
  fi && \
  mkdir -p rd-workflow/scripts/lifecycle rd-workflow/scripts/hooks rd-workflow-workspace/.lifecycle && \
  : > rd-workflow-workspace/.gitkeep && \
  cp -R "$PROJECT_ROOT"/_ROOT_FILES/rd-workflow/scripts/lifecycle/. rd-workflow/scripts/lifecycle/ && \
  cp -R "$PROJECT_ROOT"/_ROOT_FILES/rd-workflow/scripts/hooks/. rd-workflow/scripts/hooks/ && \
  cp "$PROJECT_ROOT"/_ROOT_FILES/rd-workflow/scripts/_rd_core_common.sh rd-workflow/scripts/ && \
  cp -R "$PROJECT_ROOT"/_ROOT_FILES/rd-workflow/scripts/rd-core-bin rd-workflow/scripts/rd-core-bin && \
  cp "$PROJECT_ROOT"/_ROOT_FILES/rd-workflow/scripts/model_select.sh rd-workflow/scripts/ && \
  cp "$PROJECT_ROOT"/_ROOT_FILES/rd-workflow/scripts/_state_common.sh rd-workflow/scripts/ && \
  cp "$PROJECT_ROOT"/_ROOT_FILES/rd-workflow/scripts/_task_common.sh rd-workflow/scripts/ && \
  cp "$PROJECT_ROOT"/_ROOT_FILES/rd-workflow/scripts/_fr_status.sh rd-workflow/scripts/ && \
  cp "$PROJECT_ROOT"/_ROOT_FILES/rd-workflow/scripts/_submodule_common.sh rd-workflow/scripts/ && \
  cp "$PROJECT_ROOT"/_ROOT_FILES/rd-workflow/scripts/rd rd-workflow/scripts/ && \
  git add -A && \
  git commit -q -m "init" )

cd "$TMP"
source "$SCRIPT_DIR/_tasks_index.sh"

# 점유 판정이 시험 셸과 점유 대역만 대조하게 하는 대역 ps 를 PATH 앞에 둔다(_test_fake_ps.sh).
# 대역 디렉터리는 fixture 저장소 밖에 둔다(기본 체크아웃 미커밋 판정에 섞이지 않게).
source "$SCRIPT_DIR/_test_fake_ps.sh"
PS_STUB_DIR="$(mktemp -d)" || { echo "test_tasks_list.sh: 대역 ps 디렉터리 생성 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
rd_test_write_own_ps "$PS_STUB_DIR" || exit 1
export PATH="$PS_STUB_DIR:$PATH"

# 1) 진행 중 작업이 없으면 그 사실을 알린다 (아직 fr 작업이 없다)
out="$(bash "$SCRIPT_DIR/tasks_list.sh" 2>&1)"
[[ "$out" == *"진행 중인 작업이 없습니다"* ]] && pass "빈 목록 안내" || fail "빈 목록"

# alpha/beta: 브랜치를 만들고 각자 커밋을 하나씩 얹은 뒤(merge-base 오판 방지) worktree
# 로 체크아웃한다. gamma 는 브랜치만 먼저 만들고(뒤에서 merge 시나리오에 쓴다) 아직
# worktree 는 만들지 않는다 — "worktree 없음" 표시 케이스로 쓴다.
git branch fr/alpha
git branch fr/beta
git branch fr/gamma
git checkout -q fr/alpha; git commit -q --allow-empty -m "alpha work"; git checkout -q main
git checkout -q fr/beta;  git commit -q --allow-empty -m "beta work";  git checkout -q main
git checkout -q fr/gamma; git commit -q --allow-empty -m "gamma work"; git checkout -q main

# 기본 브랜치를 충분히 전진시켜 alpha/beta 를 "뒤처짐" 임계(기본 20) 이상으로 만든다.
n=0
while [[ "$n" -lt 24 ]]; do
  git commit -q --allow-empty -m "main advance $n"
  n=$((n+1))
done

git worktree add -q .worktrees/alpha fr/alpha
git worktree add -q .worktrees/beta fr/beta

tasks_index_upsert alpha fr-branch=fr/alpha worktree-path="$TMP/.worktrees/alpha" checkout=yes launch=ok
tasks_index_upsert beta  fr-branch=fr/beta  worktree-path="$TMP/.worktrees/beta"  checkout=yes launch=failed
# gamma: fr 브랜치는 있지만 아직 체크아웃되지 않았다 (worktree 없음 케이스).
tasks_index_upsert gamma fr-branch=fr/gamma checkout=no

( cd .worktrees/alpha && bash rd-workflow/scripts/rd task set-status "구현 중" --force >/dev/null )
( cd .worktrees/beta  && bash rd-workflow/scripts/rd task set-status "검증 중" --force >/dev/null )

# 2) 작업 2건(+gamma)이 각자의 워크플로 단계와 함께 나온다
#    (단계는 색인이 아니라 그 worktree 의 task-state 에서 읽는다)
out="$(bash "$SCRIPT_DIR/tasks_list.sh")"
[[ "$out" == *"alpha"* && "$out" == *"beta"* ]] \
  && [[ "$out" == *"구현 중"* && "$out" == *"검증 중"* ]] \
  && pass "두 작업의 단계를 각 worktree 에서 읽는다" || fail "단계 표시"

# 3) 세션 기동 상태와 다음 행동이 함께 나온다
[[ "$out" == *"기동 실패"* || "$out" == *"failed"* ]] && pass "기동 상태 표시" || fail "기동 상태"

# 4) worktree 가 사라진 행은 표시하고 정리 명령을 붙인다
[[ "$out" == *"worktree 없음"* ]] && pass "유실 worktree 표시" || fail "유실 표시"

# gamma 를 이제 체크아웃한다 — 8b 에서 이 worktree 에 커밋해야 하기 때문이다.
git worktree add -q .worktrees/gamma fr/gamma

# 5) --rebuild 가 색인을 지운 뒤에도 목록을 복구하고, launch 를 unknown 으로 둔다
rm -f "$(tasks_index_path)"
out="$(bash "$SCRIPT_DIR/tasks_list.sh" --rebuild)"
[[ "$out" == *"alpha"* ]] && pass "--rebuild 로 복구한다" || fail "rebuild"
[[ "$out" == *"확인 필요"* ]] \
  && pass "복구된 세션 상태는 확인 필요(unknown)" || fail "rebuild 후 launch"

# 6) 뒤처진 작업에 경고가 붙는다 (임계 초과 fixture)
[[ "$out" == *"뒤처짐"* ]] && pass "묵은 작업 경고" || fail "묵음 경고"

# 7) merge 만 되고 archive tag 가 없으면 '정리 대기' 가 아니라 '발행 확인 필요' 다.
#    merge 직후 중단·수동 merge 도 ancestor 를 참으로 만들므로, merge 는 발행의 증거가 아니다.
#    여기서 삭제를 권하면 사용자가 발행하지 못한 일을 완료로 받아들인다.
git -C "$TMP" merge --no-ff -q fr/gamma -m "merge: gamma"
out="$(bash "$SCRIPT_DIR/tasks_list.sh" --rebuild)"
[[ "$out" == *"발행 확인 필요"* && "$out" == *"gamma"* ]] \
  && [[ "$out" != *"worktree remove"* ]] \
  && pass "merge 만으로는 발행 확인 필요이며 삭제를 권하지 않는다" || fail "발행 증거 판정"

# 8) 실제 규약(fr/<시각>/<slug>)의 **annotated** tag 가 현재 fr tip 을 포함하는 commit 을 가리키면 정리 대기
#    archive.sh 는 `git tag ... -m ...` 으로 annotated tag 를 만든다. lightweight fixture 로는
#    정상 annotated tag 의 회귀(원격 조회가 tag 객체 OID 를 돌려주는 경우)를 잡지 못한다.
git -C "$TMP" tag -a "fr/20260915-2000/gamma" -m "archive: gamma" "$(git -C "$TMP" rev-parse HEAD)"
out="$(bash "$SCRIPT_DIR/tasks_list.sh" --rebuild)"
[[ "$out" == *"정리 대기"* && "$out" == *"gamma"* ]] \
  && pass "tag 계보가 맞으면 정리 대기" || fail "정리 대기 분류"
# 정리 대기 행의 다음 행동은 리뷰 턴 파일을 기본 체크아웃으로 복사한 뒤에만 지우는 명령이다 — 맨 `git worktree remove` 는
#   무시된 턴 파일을 지운다(change spec 2026-12-02-0415 D3a). 명령의 실제 실행은 test_direct_pr.sh 가 같은 함수로 확인한다.
_gamma_row="$(printf '%s\n' "$out" | grep -m1 'gamma.*정리 대기' || true)"
[[ "$_gamma_row" == *"rd_worktree_prepare_remove"*"&& git -C "*" worktree remove "* ]] \
  && pass "정리 대기 행은 턴 파일 복사 뒤 worktree 를 지우는 명령을 안내한다" || fail "정리 대기 행 명령 — [$_gamma_row]"

# 8b) 과거 동일 slug tag 가 남아 있고 **fr 이 더 전진해** 새 tip 을 merge 한 직후 중단한 경우
#     → 이름만 보면 tag 가 있지만 그 tag 는 이번 tip 의 발행 증거가 아니다. 삭제를 권하면 안 된다.
#     주의: 커밋은 **gamma 의 worktree 에서** 해야 fr tip 이 전진한다. 기본 브랜치에서 커밋하면
#           전진하는 것은 기본 브랜치이고 fr/gamma 는 그대로여서 이 케이스를 만들지 못한다.
old_tip="$(git -C "$TMP" rev-parse fr/gamma)"
git -C "$TMP/.worktrees/gamma" commit -q --allow-empty -m "gamma 추가 작업"
new_tip="$(git -C "$TMP" rev-parse fr/gamma)"
[[ "$old_tip" != "$new_tip" ]] || fail "fixture 전제 실패: fr/gamma 가 전진하지 않았다"
git -C "$TMP" merge-base --is-ancestor "$new_tip" "fr/20260915-2000/gamma" \
  && fail "fixture 전제 실패: 새 tip 이 이전 tag 의 조상이다"
git -C "$TMP" merge --no-ff -q fr/gamma -m "merge: gamma 2차"
out="$(bash "$SCRIPT_DIR/tasks_list.sh" --rebuild)"
[[ "$out" == *"발행 확인 필요"* ]] && [[ "$out" != *"worktree remove"* ]] \
  && pass "과거 tag 는 새 tip 의 발행 증거가 아니다" || fail "tag 계보 검증"

# 9) 기존 cleanup-pending 행은 rebuild 가 덮어쓰지 않고 보존한다 (원격 정리만 실패한 잔여)
git -C "$TMP" branch fr/delta main   # branch 가 남은 행만 보존 대상이다 (낡은 행은 list 가 지운다)
tasks_index_upsert delta state=cleanup-pending published-at=2026-09-15-1900
bash "$SCRIPT_DIR/tasks_list.sh" --rebuild >/dev/null
[[ "$(tasks_index_get delta state)" == "cleanup-pending" ]] \
  && pass "rebuild 가 기존 정리 대기 행을 보존한다" || fail "cleanup-pending 보존"

# ---------------------------------------------------------------------------
# 낡은 정리 대기 행 정리 (A~F) — state=cleanup-pending AND fr branch 없음 AND worktree 디렉터리 없음
# ---------------------------------------------------------------------------
_has_row() { [[ -n "$(tasks_index_all_slugs | grep -x "$1" || true)" ]]; }
git -C "$TMP" branch fr/brn main
mkdir -p "$TMP/.worktrees/pthdir"
tasks_index_upsert stale1 state=cleanup-pending published-at=2026-10-01-1000
tasks_index_upsert stale2 fr-branch=fr/stale2 worktree-path="$TMP/.worktrees/gone" state=cleanup-pending
tasks_index_upsert brn state=cleanup-pending published-at=2026-10-02-1000
tasks_index_upsert pth state=cleanup-pending worktree-path="$TMP/.worktrees/pthdir"
rc=0; out="$(bash "$SCRIPT_DIR/tasks_list.sh" 2>"$TMP/err")" || rc=$?
# A1
if [[ "$rc" -eq 0 ]] && ! _has_row stale1 && ! _has_row stale2 \
   && [[ -z "$(grep -v '^정리:' <<<"$out" | grep -e stale1 -e stale2 || true)" ]]; then
  pass "A1 낡은 정리 대기 행은 색인에서 삭제되고 목록에서 빠진다"
else
  fail "A1 낡은 행이 색인에 남음 (rc=$rc)"
fi
# A2
grep -qxF '정리: 낡은 정리 대기 기록 2건 삭제 (stale1, stale2)' <<<"$out" \
  && pass "A2 정리 안내가 정확한 건수·slug 로 나온다" || fail "A2 정리 안내 없음/불일치: $(grep '^정리:' <<<"$out" || true)"
# B
if _has_row brn && [[ "$(tasks_index_get brn state)" == "cleanup-pending" ]] \
   && [[ -n "$(grep brn <<<"$out" | grep "정리 대기" || true)" ]]; then
  pass "B branch 가 남은 정리 대기 행은 보존되고 정리 대기로 표시된다"
else
  fail "B branch 가 남은 행이 삭제됨"
fi
# C
_has_row pth && pass "C worktree 디렉터리가 남은 정리 대기 행은 보존된다" || fail "C 경로가 남은 행이 삭제됨"
# F
rc=0; out="$(bash "$SCRIPT_DIR/tasks_list.sh" 2>/dev/null)" || rc=$?
if [[ "$rc" -eq 0 && -z "$(grep '^정리:' <<<"$out" || true)" ]]; then
  pass "F 삭제할 행이 없으면 정리 안내가 없다"
else
  fail "F 삭제 0건인데 정리 안내 출력"
fi
# E — 락 점유(살아 있는 pid) / owner pid 가 죽은 불확실 케이스. 색인 불변 + 목록 표시 + rc 0 + stderr 안내
_lockdir="$(tasks_shared_dir)/tasks.lock"
tasks_index_upsert stale4 state=cleanup-pending
for _mode in alive dead; do
  mkdir -p "$_lockdir"
  if [[ "$_mode" == alive ]]; then _pid=$$; else _pid=999999; fi
  printf 'pid=%s\ncmd=other\nslug=x\nstarted-at=2026-10-29-1000\n' "$_pid" > "$_lockdir/owner"
  for _opt in "" "--rebuild"; do
    _before="$(cat "$(tasks_index_path)")"
    rc=0; out="$(bash "$SCRIPT_DIR/tasks_list.sh" $_opt 2>"$TMP/err")" || rc=$?
    if [[ "$rc" -eq 0 && "$(cat "$(tasks_index_path)")" == "$_before" && "$out" == *"brn"* ]] \
       && grep -q "낡은 정리 대기 기록 정리를 건너뜀" "$TMP/err"; then
      pass "E 락 점유($_mode) 중 list ${_opt:-일반}: 색인 불변·목록 표시·rc 0·안내"
    else
      fail "E 락 점유($_mode) 중 list ${_opt:-일반}: rc=$rc 색인변경/목록/안내 확인 필요: $(cat "$TMP/err")"
    fi
  done
  rm -rf "$_lockdir"
done
# D1 — 락이 풀린 뒤 --rebuild 에서도 낡은 행이 삭제된다 (stale4)
rc=0; out="$(bash "$SCRIPT_DIR/tasks_list.sh" --rebuild 2>/dev/null)" || rc=$?
[[ "$rc" -eq 0 ]] && ! _has_row stale4 && grep -qF '정리: 낡은 정리 대기 기록 1건 삭제 (stale4)' <<<"$out" \
  && pass "D1 --rebuild 에서도 낡은 정리 대기 행이 삭제된다" || fail "D1 --rebuild 후 낡은 행이 색인에 남음 (rc=$rc)"
# D2 — rebuild 가 살아 있는 정리 대기 행의 state·published-at 을 보존한다
[[ "$(tasks_index_get brn state)" == "cleanup-pending" && "$(tasks_index_get brn published-at)" == "2026-10-02-1000" ]] \
  && pass "D2 --rebuild 가 branch 가 남은 정리 대기 행의 state·published-at 을 보존한다" \
  || fail "D2 state 가 덮어써짐: $(tasks_index_get brn state)"
# A3 — 정리 대기 stale 행만 있어 목록이 비는 저장소: 빈 안내와 정리 줄이 함께 나온다
MINI="$TMP/mini-empty"; mkdir -p "$MINI"  # $TMP 아래라 종료 trap 이 함께 지운다
( cd "$MINI" && git init -q -b main && git config user.email t@example.com && git config user.name t \
  && git commit -q --allow-empty -m init )
rc=0; out="$( cd "$MINI" && project_root="$MINI" bash -c 'source "$1/_tasks_index.sh"; tasks_index_upsert only-stale state=cleanup-pending; tasks_index_upsert only-stale2 state=cleanup-pending; bash "$1/tasks_list.sh"' _ "$SCRIPT_DIR" 2>/dev/null )" || rc=$?
if [[ "$rc" -eq 0 && "$out" == *"진행 중인 작업이 없습니다"* ]] \
   && grep -qxF '정리: 낡은 정리 대기 기록 2건 삭제 (only-stale, only-stale2)' <<<"$out"; then
  pass "A3 목록이 비는 경우에도 빈 안내와 정리 줄이 함께 나온다"
else
  fail "A3 빈 목록에서 안내 없음 (rc=$rc): $out"
fi
rm -rf "$MINI"
for _s in stale1 stale2 brn pth; do tasks_index_remove "$_s"; done
git -C "$TMP" branch -D fr/brn >/dev/null

# ---------------------------------------------------------------------------
# set-status 대상 선택 (spec D4)
# ---------------------------------------------------------------------------
REPO="$TMP"

# 작업 worktree 안: 인자 없이 기존 사용법 그대로 동작한다 (인자를 새로 요구하지 않는다)
( cd "$REPO/.worktrees/alpha" && bash rd-workflow/scripts/rd task set-status "검증 중" ) \
  && pass "작업 worktree 안에서는 자기 작업이 기본 대상" || fail "worktree 기본 대상"

# 기본 worktree: 작업 2건이면 무변경 중단 + 목록·--task 안내
#   nonzero 와 양쪽 task-state 보존을 함께 본다 (|| true 로 종료 코드를 지우지 않는다)
before_a="$(cat "$REPO/.worktrees/alpha/rd-workflow-workspace/.lifecycle/task-state")"
before_b="$(cat "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state")"
if out="$( cd "$REPO" && bash rd-workflow/scripts/rd task set-status "검증 중" 2>&1 )"; then
  fail "다건인데 대상 없는 전이가 성공했다"
else
  [[ "$out" == *"--task"* && "$out" == *"alpha"* && "$out" == *"beta"* ]] \
    && [[ "$(cat "$REPO/.worktrees/alpha/rd-workflow-workspace/.lifecycle/task-state")" == "$before_a" ]] \
    && [[ "$(cat "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state")" == "$before_b" ]] \
    && pass "다건은 nonzero + 무변경 + 목록 안내" || fail "다건 중단"
fi

# 명시 대상이 현재 worktree 의 작업과 달라도 경고 후 진행한다 (관리 진입점 보존)
out="$( cd "$REPO/.worktrees/alpha" && bash rd-workflow/scripts/rd task set-status "검증 중" --task beta 2>&1 )"
rc=$?
[[ "$rc" -eq 0 ]] && [[ "$out" == *"경고"* ]] \
  && [[ "$(grep '^status=' "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state")" == "status=검증 중" ]] \
  && pass "불일치 대상은 경고 후 진행" || fail "불일치 경고 진행"

# ---------------------------------------------------------------------------
# rd task resolve-launch (spec D7)
# ---------------------------------------------------------------------------
# 예약 pid 가 살아 있으면 해소하지 않는다 (현재 셸 pid 는 확실히 살아 있다)
tasks_index_upsert alpha launch=launching launch-token="2026-09-15-2000-$$"
if out="$( cd "$REPO" && bash rd-workflow/scripts/rd task resolve-launch alpha 2>&1 )"; then
  fail "살아 있는 launcher 의 예약을 해제했다"
else
  [[ "$out" == *"진행 중"* ]] && pass "살아 있는 예약은 해제하지 않는다" || fail "생존 예약"
fi

# herdr 대역 — pid 가 죽고 세션 조회가 dead/unknown 인 상황을 흉내낸다.
export HERDR_ENV=1
STUB_DEAD="$TMP/.stub-dead"; mkdir -p "$STUB_DEAD"
cat > "$STUB_DEAD/herdr" <<'EOS'
#!/usr/bin/env bash
echo '{"error":{"code":"agent_not_found","message":"agent target not found"},"id":"cli:agent:get"}' >&2
exit 1
EOS
chmod +x "$STUB_DEAD/herdr"
STUB="$STUB_DEAD"

STUB_UNKNOWN="$TMP/.stub-unknown"; mkdir -p "$STUB_UNKNOWN"
cat > "$STUB_UNKNOWN/herdr" <<'EOS'
#!/usr/bin/env bash
exit 1
EOS
chmod +x "$STUB_UNKNOWN/herdr"

# pid 가 죽고 세션 조회가 dead 면 failed 로 확정한다
tasks_index_upsert beta launch=launching launch-token="2026-09-15-2000-999999"
out="$( cd "$REPO" && PATH="$STUB:$PATH" bash rd-workflow/scripts/rd task resolve-launch beta )"
[[ "$(tasks_index_get beta launch)" == "failed" ]] \
  && pass "죽은 예약 + dead 조회는 failed 로 확정" || fail "resolve-launch 확정"

# 조회가 unknown 이면 확정하지 않고 unknown 으로 유지한다
tasks_index_upsert gamma launch=launching launch-token="2026-09-15-2000-999998"
if out="$( cd "$REPO" && PATH="$STUB_UNKNOWN:$PATH" bash rd-workflow/scripts/rd task resolve-launch gamma 2>&1 )"; then
  fail "unknown 조회인데 확정했다"
else
  [[ "$(tasks_index_get gamma launch)" == "launching" ]] \
    && pass "죽은 예약 + unknown 조회는 확정하지 않고 유지한다" || fail "resolve-launch unknown 유지"
  [[ "$out" == *"unknown"* || "$out" == *"확인"* ]] \
    && pass "unknown 은 사람이 확인하라는 안내를 낸다" || fail "resolve-launch unknown 안내"
fi

# ---------------------------------------------------------------------------
# F1·F4 (final diff review): 저장된 unknown 도 해소할 수 있어야 하고, 살아 있다고
# 확인되면 **그 자리에서 인계를 전달**해야 한다. 이전에는 launching 이 아니면 probe 도
# 하지 않고 거절해, 신뢰 승인을 마친 사용자가 archive·rollback 차단을 풀 길이 없었다.
# 인계를 보내는 것은 기동 때 보내지 않았음이 기록된 행(launch-handoff=unsent — 신뢰 승인 대기)뿐이다.
# 그 밖의 행은 확인만 한다(test_session_launch.sh T10b).
# ---------------------------------------------------------------------------
STUB_ALIVE="$TMP/.stub-alive"; mkdir -p "$STUB_ALIVE"
cat > "$STUB_ALIVE/herdr" <<EOS
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$STUB_ALIVE/calls.log"
if [[ "\$1 \$2" == "agent get" ]]; then
  echo '{"result":{"agent":{"cwd":"$REPO/.worktrees/alpha"},"type":"agent_info"}}'
fi
exit 0
EOS
chmod +x "$STUB_ALIVE/herdr"
: > "$STUB_ALIVE/calls.log"

tasks_index_upsert alpha launch=unknown launch-handoff=unsent worktree-path="$REPO/.worktrees/alpha" checkout=yes
if out="$( cd "$REPO" && PATH="$STUB_ALIVE:$PATH" bash rd-workflow/scripts/rd task resolve-launch alpha 2>&1 )"; then
  [[ "$(tasks_index_get alpha launch)" == "ok" ]] \
    && pass "저장된 unknown 도 생존 확인으로 ok 확정된다 (마감 차단 해소, F1)" || fail "F1 unknown 해소: $(tasks_index_get alpha launch)"
else
  fail "F1: unknown 을 해소하지 못했다 — $out"
fi
# 인계 문구는 여러 줄이라 로그도 여러 줄이다 — 호출 여부와 문구 내용을 따로 본다.
if grep -q '^agent prompt alpha ' "$STUB_ALIVE/calls.log" \
  && grep -Fq "Worktree: $REPO/.worktrees/alpha" "$STUB_ALIVE/calls.log"; then
  pass "생존 확정 시 인계를 실제로 전달한다(slug·worktree 포함, F4)"
else
  fail "F4 인계 전달: [$(cat "$STUB_ALIVE/calls.log")]"
fi

# ---------------------------------------------------------------------------
# F1 잔여 (final diff review): **herdr 밖에서도** unknown 을 끝낼 수 있어야 한다.
# probe 는 herdr 가 없으면 언제나 unknown 을 내므로, 이전에는 `launch=unknown` 인 작업이
# herdr 를 한 번도 쓴 적 없는 환경에서 archive·rollback 에 영구히 막혔다(AC 8·AC 18).
#
# 해소는 **사람이 밝히는 명시적 경로 하나**(`--assume-ended`)뿐이다. 색인의 기록만으로는
# 「기동한 적 없음」과 「기록이 사라짐」을 가를 수 없어(색인이 유실되면 launch-token 도
# 함께 사라진다) 자동 확정은 살아 있는 세션 위 중복 기동을 부른다 — change spec 159행
# 「기동 기록의 부재를 세션 부재로 해석하지 않는다」(review R5). 여기서 확인하는 것은
# ① 기본 동작은 무변경 nonzero ② herdr 없는 셸에 herdr 명령을 권하지 않음
# ③ 명시 경로로는 확정되고 마감 차단이 실제로 풀림 이다.
# ---------------------------------------------------------------------------
git -C "$TMP" branch fr/legacy main
git -C "$TMP" worktree add -q "$TMP/.worktrees/legacy" fr/legacy
# 흡수가 남기는 행의 모양 — 기동 예약이 없었으므로 launch-token 이 없다.
tasks_index_upsert legacy fr-branch=fr/legacy worktree-path="$TMP/.worktrees/legacy" checkout=yes launch=unknown

if out="$( cd "$REPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task legacy 2>&1 )"; then
  fail "F1 사전조건: unknown 인데 rollback 이 통과했다"
else
  pass "F1 사전조건 — 기록된 unknown 은 rollback 을 막는다"
fi

# 기본 동작은 확정하지 않는다 — token 이 없어도 마찬가지다(유실과 구별할 수 없다).
if out="$( cd "$REPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/rd task resolve-launch legacy 2>&1 )"; then
  fail "F1: herdr 없이 unknown 을 조용히 확정했다"
else
  [[ "$(tasks_index_get legacy launch)" == "unknown" ]] \
    && pass "예약 기록이 없어도 herdr 없이는 확정하지 않는다 (F1·R5)" || fail "F1 unknown 유지 실패"
  [[ "$out" != *"herdr agent get"* ]] \
    && pass "herdr 없는 환경에서 herdr 명령을 권하지 않는다 (F1)" || fail "F1: 실행할 수 없는 herdr 명령을 안내했다"
  [[ "$out" == *"--assume-ended"* ]] \
    && pass "명시 확정 경로(--assume-ended)를 안내한다 (F1)" || fail "F1 안내 누락: $out"
fi

if out="$( cd "$REPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/rd task resolve-launch legacy --assume-ended 2>&1 )"; then
  [[ "$(tasks_index_get legacy launch)" == "failed" ]] \
    && pass "--assume-ended 는 사용자 확인으로 failed 확정한다 (F1)" || fail "F1 --assume-ended 확정 실패"
else
  fail "F1: --assume-ended 가 실패했다 — $out"
fi

if ( cd "$REPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task legacy >/dev/null 2>&1 ); then
  pass "확정 뒤 herdr 없이도 마감(rollback)까지 도달한다 (F1, AC 8·AC 18)"
else
  fail "F1: 확정했는데도 차단이 풀리지 않았다"
fi

# 예약(launch-token)이 남아 있는 unknown 도 같은 규칙이다 — token 유무로 갈리지 않는다.
git -C "$TMP" branch fr/pending main
tasks_index_upsert pending fr-branch=fr/pending checkout=no launch=unknown launch-token="2026-09-16-1200-424242"
if out="$( cd "$REPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/rd task resolve-launch pending 2>&1 )"; then
  fail "F1: 예약이 있는 unknown 을 herdr 없이 조용히 확정했다"
else
  [[ "$(tasks_index_get pending launch)" == "unknown" ]] \
    && pass "예약 있는 unknown 도 herdr 없이 확정하지 않는다 (F1)" || fail "F1 unknown 유지 실패(pending)"
fi

# F8 (final diff review): 세션 시작 요약도 `rd task list` 와 **같은 표시 계약**을 쓴다.
# 예전에는 session_start.sh 가 자체 case 문으로 unknown 을 「자동 기동 미수행」이라고
# 했다 — 같은 색인 값을 두고 두 화면이 서로 다른 말을 했다. 여기서는 위에서 만들어 둔
# `pending`(launch=unknown, 확정 전)이 「확인 필요」로 보이는지 확인한다.
ss_out="$( cd "$REPO" && bash rd-workflow/scripts/hooks/session_start.sh 2>&1 )" || ss_out=""
ss_row="$(printf '%s\n' "$ss_out" | grep -E '(^|[[:space:]])pending([[:space:]]|$)' || true)"
if [[ -n "$ss_row" ]]; then
  [[ "$ss_row" == *"확인 필요"* && "$ss_row" != *"자동 기동 미수행"* ]] \
    && pass "세션 시작 요약도 unknown 을 '확인 필요' 로 표시한다 (F8)" \
    || fail "F8 표시 불일치 — pending 행: '$ss_row'"
  [[ "$ss_out" == *"resolve-launch"* ]] \
    && pass "세션 시작 요약이 해소 명령(resolve-launch)으로 연결한다 (F8)" || fail "F8 다음 행동 누락: $ss_out"
else
  fail "F8: 세션 시작 요약에 pending 행이 없다 — $ss_out"
fi

if out="$( cd "$REPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/rd task resolve-launch pending --assume-ended 2>&1 )"; then
  [[ "$(tasks_index_get pending launch)" == "failed" ]] \
    && pass "--assume-ended 는 사용자 확인으로 failed 확정한다 (F1)" || fail "F1 --assume-ended 확정 실패"
else
  fail "F1: --assume-ended 가 실패했다 — $out"
fi

# ---------------------------------------------------------------------------
# `launch=ok` 도 herdr 밖에서 종료를 확정할 수 있어야 한다.
# 자동 기동에 성공해 ok 가 남은 뒤 사용자가 그 세션을 끝내고 일반 터미널로 옮기면 probe 는
# unknown 이고 rollback 의 생존 가드가 막는다. 그때 `ok` 가 resolve-launch 에서도 막히면
# 남는 길이 `--force` 뿐인데, `--force` 는 **미커밋 작업물 보호까지 함께 해제**한다 —
# 「세션 종료만 확인하고 파일 보호는 유지」하는 정상 취소 경로가 사라진다.
# ---------------------------------------------------------------------------
git -C "$TMP" branch fr/ended main
git -C "$TMP" worktree add -q "$TMP/.worktrees/ended" fr/ended
tasks_index_upsert ended fr-branch=fr/ended worktree-path="$TMP/.worktrees/ended" checkout=yes launch=ok

# 취소가 막히는 **그 화면**에 종료 확정 경로가 보여야 한다 (F9 잔여). 기능만 만들고
# 막힌 자리에 적지 않으면 사용자에게는 없는 것과 같고, 눈에 보이는 유일한 출구가
# 두 보호를 함께 해제하는 --force 가 된다.
rb_out="$( cd "$REPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task ended 2>&1 )" || true
[[ "$rb_out" == *"resolve-launch ended --assume-ended"* ]] \
  && pass "ok/unknown 취소 거부가 종료 확정 경로를 안내한다 (F9 잔여)" || fail "F9 잔여 안내 누락: $rb_out"
[[ "$rb_out" == *"작업물 보호까지"* ]] \
  && pass "--force 가 작업물 보호까지 해제함을 그 자리에서 알린다 (F9 잔여)" || fail "F9 잔여 --force 경고 누락: $rb_out"
[[ "$rb_out" != *"종료 뒤 재시도"* ]] \
  && pass "판정 불가에서 되풀이되는 재시도를 권하지 않는다 (F9 잔여)" || fail "F9 잔여: 실패하는 재시도를 안내했다"

# 플래그 없이는 여전히 거부한다 — 그때는 해소할 것이 없다.
if out="$( cd "$REPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/rd task resolve-launch ended 2>&1 )"; then
  fail "F9: ok 를 플래그 없이 해소했다"
else
  [[ "$(tasks_index_get ended launch)" == "ok" ]] \
    && pass "ok 는 플래그 없이 해소하지 않는다 (F9)" || fail "F9 ok 유지 실패"
  [[ "$out" == *"--assume-ended"* ]] \
    && pass "ok 거부 메시지가 종료 확정 경로를 안내한다 (F9)" || fail "F9 ok 안내 누락: $out"
fi

if out="$( cd "$REPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/rd task resolve-launch ended --assume-ended 2>&1 )"; then
  [[ "$(tasks_index_get ended launch)" == "failed" ]] \
    && pass "ok + --assume-ended 는 종료로 확정된다 (F9)" || fail "F9 ok 확정 실패: $(tasks_index_get ended launch)"
else
  fail "F9: ok + --assume-ended 가 실패했다 — $out"
fi

# **미추적 파일은 표시 설정과 무관하게 dirty 로 잡혀야 한다** (F6 잔여).
# `status.showUntrackedFiles=no` 를 켠 상태에서 새 파일이 보호되는지 본다 — 이 설정을 쓰는
# 사용자에게 보호와 손실 안내가 함께 사라지던 자리다.
git -C "$TMP/.worktrees/ended" config status.showUntrackedFiles no
printf 'work in progress\n' > "$TMP/.worktrees/ended/untracked-work.txt"
if out="$( cd "$REPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task ended 2>&1 )"; then
  fail "F6 잔여: showUntrackedFiles=no 에서 미추적 작업물이 있는데 취소가 통과했다"
else
  [[ -f "$TMP/.worktrees/ended/untracked-work.txt" ]] \
    && pass "showUntrackedFiles=no 여도 미추적 작업물이 보존된다 (F6 잔여)" || fail "F6 잔여: 미추적 파일이 사라졌다"
  [[ "$out" == *"untracked-work.txt"* ]] \
    && pass "잃을 파일을 이름으로 보여준다 (F6 잔여)" || fail "F6 잔여: 손실 목록에 파일이 없다: $out"
fi

# dry-run 의 손실 목록도 같은 helper 를 쓴다 — 여기서 비어 보이면 사용자는 취소 전에
# 위험을 볼 수 없다.
dry_out="$( cd "$REPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task ended --dry-run 2>&1 )" || true
[[ "$dry_out" == *"untracked-work.txt"* ]] \
  && pass "--dry-run 손실 목록에도 미추적 파일이 나온다 (F6 잔여)" || fail "F6 잔여 dry-run 목록: $dry_out"

# --force 로는 버릴 수 있다 — 취소 기능 자체는 살아 있다.
if out="$( cd "$REPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task ended --force 2>&1 )"; then
  [[ ! -d "$TMP/.worktrees/ended" ]] \
    && pass "--force 는 미추적 작업물을 알고도 버리고 완주한다 (F6)" || fail "F6 --force 미완주"
else
  fail "F6: --force 취소가 실패했다 — $out"
fi

# ---------------------------------------------------------------------------
# F2 (final diff review): 색인의 경로는 캐시일 뿐이다. 그 경로가 실제로 등록된
# worktree 이고 HEAD 가 fr/<요청 slug> 인지 git 으로 대조하지 않으면, 경로 재사용·
# 브랜치 전환으로 낡은 행이 생겼을 때 `--task A` 가 B 를 쓰거나 지운다.
#   stale 재현: alpha 의 캐시 경로를 beta 의 worktree 로 돌린다.
# ---------------------------------------------------------------------------
tasks_index_upsert alpha launch=ok worktree-path="$REPO/.worktrees/beta" checkout=yes
beta_state_before="$(cat "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state")"
if out="$( cd "$REPO" && bash rd-workflow/scripts/rd task set-status "구현 중" --task alpha 2>&1 )"; then
  fail "stale 경로로 다른 작업(beta)의 task-state 를 썼다"
else
  [[ "$(cat "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state")" == "$beta_state_before" ]] \
    && pass "stale 경로 쓰기는 nonzero + 다른 작업의 task-state 보존 (F2)" || fail "F2 set-status 보호"
fi

if out="$( cd "$REPO" && bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task alpha 2>&1 )"; then
  fail "stale 색인 상태에서 rollback 이 그대로 진행됐다"
else
  [[ -d "$REPO/.worktrees/beta" ]] \
    && [[ -n "$(git -C "$REPO" rev-parse --verify --quiet fr/beta)" ]] \
    && [[ "$(tasks_index_get beta fr-branch)" == "fr/beta" ]] \
    && [[ "$(cat "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state")" == "$beta_state_before" ]] \
    && [[ -n "$(git -C "$REPO" rev-parse --verify --quiet fr/alpha)" ]] \
    && pass "stale 색인 rollback 은 nonzero + 다른 작업의 worktree·브랜치·색인·상태 보존 (F2)" || fail "F2 rollback 보호: $out"
fi

# --rebuild 는 이전 값을 조건으로 삼지 않고 git 대조 결과로 덮어쓴다 — 그러지 않으면
# 한 번 yes 였던 행이 영원히 yes 로 남아 stale 이 복구되지 않는다.
git -C "$TMP" branch fr/epsilon main
tasks_index_upsert epsilon fr-branch=fr/epsilon worktree-path="$REPO/.worktrees/beta" checkout=yes
bash "$SCRIPT_DIR/tasks_list.sh" --rebuild >/dev/null
[[ "$(tasks_index_get epsilon checkout)" == "none" ]] \
  && pass "--rebuild 가 stale checkout=yes 를 git 기준으로 되돌린다 (F2)" || fail "F2 rebuild 갱신: $(tasks_index_get epsilon checkout)"

# ---------------------------------------------------------------------------
# AC 4 회귀: 색인 파일은 존재하는데(worktree 기능을 써 본 저장소) 행이 0건이고,
# 기본 브랜치 worktree 에서 --task 없이 set-status 를 부르면 baseline 을 건드리지
# 않고 nonzero 로 끝나야 한다(final diff review 지적).
# ---------------------------------------------------------------------------
for _s in alpha beta gamma delta epsilon legacy pending; do tasks_index_remove "$_s"; done
[[ -z "$(tasks_index_all_slugs)" ]] || fail "fixture 전제 실패: 색인 행이 남아 있다"
before_baseline="$(cat "$REPO/rd-workflow-workspace/.lifecycle/task-state" 2>/dev/null || printf '')"
if out="$( cd "$REPO" && bash rd-workflow/scripts/rd task set-status "구현 중" 2>&1 )"; then
  fail "색인 0건 + 기본 브랜치인데 baseline 을 대상으로 전이가 성공했다"
else
  after_baseline="$(cat "$REPO/rd-workflow-workspace/.lifecycle/task-state" 2>/dev/null || printf '')"
  [[ "$out" == *"진행 중인 작업이 없습니다"* ]] \
    && [[ "$after_baseline" == "$before_baseline" ]] \
    && pass "색인 0건 + 기본 브랜치는 baseline 을 대상 삼지 않는다 (AC 4)" || fail "AC4 baseline 보호"
  # 거부 안내 — 원인(색인 경로·현재 브랜치)·새 작업 명령·빈 색인의 rm 안내
  _ac4_idx="$(tasks_index_path)"
  [[ "$out" == *"$_ac4_idx"* && "$out" == *"(main)"* && "$out" == *"promote.sh"* \
     && "$out" == *"rm '$_ac4_idx'"* && "$out" != *"rd task list"* ]] \
    && pass "no-fr 거부 안내: 빈 색인이면 색인 경로·원인·promote·rm 안내" || fail "no-fr 거부 안내(빈 색인): $out"
fi
# 정리 대기 행 1건 — rm 대신 rd task list 정리를 안내한다
tasks_index_upsert ac4-pending state=cleanup-pending
if out="$( cd "$REPO" && bash rd-workflow/scripts/rd task set-status "구현 중" 2>&1 )"; then
  fail "정리 대기 행만 있는 기본 브랜치에서 전이가 성공했다"
else
  [[ "$out" == *"진행 중인 작업이 없습니다"* && "$out" == *"정리 대기 작업 1건"* \
     && "$out" == *"rd task list"* && "$out" != *"rm '"* ]] \
    && pass "no-fr 거부 안내: 정리 대기 행이 있으면 rd task list 안내(rm 안내 없음)" || fail "no-fr 거부 안내(정리 대기): $out"
fi
tasks_index_remove ac4-pending
# detached HEAD — 브랜치 자리가 비지 않고 detached 로 나온다
git -C "$REPO" update-ref --no-deref HEAD "$(git -C "$REPO" rev-parse HEAD)"
if out="$( cd "$REPO" && bash rd-workflow/scripts/rd task set-status "구현 중" 2>&1 )"; then
  fail "detached HEAD 에서 전이가 성공했다"
else
  [[ "$out" == *"진행 중인 작업이 없습니다"* && "$out" == *"(detached)"* ]] \
    && pass "no-fr 거부 안내: detached HEAD 는 브랜치 자리에 detached" || fail "no-fr 거부 안내(detached): $out"
fi
git -C "$REPO" symbolic-ref HEAD refs/heads/main

# ---------------------------------------------------------------------------
# 정리 대기 행 지연 정리 (S1~S10) — 발행 증거가 있고 worktree 가 깨끗·비점유·미잠금일 때만
# worktree·로컬 브랜치·색인 행을 지운다. 하나라도 어긋나면 전부 보존하고 사유를 출력한다.
# 기본 브랜치가 main 이고 origin 이 없어 local-only 증거(merge + 계보가 맞는 tag)를 쓴다.
# ---------------------------------------------------------------------------
_SW_T0=$SECONDS
# <slug>: fr/<slug> 브랜치 + worktree + merge·tag(발행 증거) + cleanup-pending 행
_sw_mk() {
  git -C "$TMP" branch "fr/$1" main
  git -C "$TMP" worktree add -q "$TMP/.worktrees/$1" "fr/$1"
  git -C "$TMP/.worktrees/$1" commit -q --allow-empty -m "$1 work"
  git -C "$TMP" merge --no-ff -q "fr/$1" -m "merge: $1"
  git -C "$TMP" tag -a "fr/20261029-1200/$1" -m "archive: $1" "$(git -C "$TMP" rev-parse HEAD)"
  tasks_index_upsert "$1" fr-branch="fr/$1" worktree-path="$TMP/.worktrees/$1" state=cleanup-pending
}
_sw_reg() { git -C "$TMP" worktree list --porcelain | grep -qxF "worktree $TMP/.worktrees/$1"; }
_sw_br()  { git -C "$TMP" rev-parse --verify --quiet "refs/heads/fr/$1" >/dev/null; }
_sw_all_kept() { _sw_reg "$1" && _sw_br "$1" && _has_row "$1"; }
_sw_all_gone() { ! _sw_reg "$1" && ! _sw_br "$1" && ! _has_row "$1"; }
_sw_run() { bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true; }
# _cwd_wait <pid> <dir> — 대역 프로세스의 CWD 가 <dir> 로 잡힐 때까지 기다린다(고정 sleep 0.5 는 부하에서 점유가 잡히기 전에 판정이 돌 수 있다).
#   상한 20초는 멈춤 방지 장치다. 닿으면 호출부가 준비 실패를 FAIL 로 남긴다.
_cwd_wait() {
  local want i=0; want="$(cd "$2" && pwd -P)"
  while [[ "$i" -lt 200 ]]; do
    lsof -a -p "$1" -d cwd -Fn 2>/dev/null | grep -qxF "n$want" && return 0
    sleep 0.1; i=$((i + 1))
  done
  return 1
}
_sw_cleanup() {  # 보존된 fixture 를 강제로 치운다(다음 케이스에 영향 없게)
  git -C "$TMP" worktree unlock "$TMP/.worktrees/$1" 2>/dev/null || true
  git -C "$TMP" worktree remove --force "$TMP/.worktrees/$1" 2>/dev/null || true
  git -C "$TMP" branch -D "fr/$1" >/dev/null 2>&1 || true
  tasks_index_remove "$1"
}

# S1 정상 — 행이 전부 사라져 목록이 비어도 결과 줄이 출력된다
_sw_mk s1
out="$(_sw_run)"
if _sw_all_gone s1 && grep -qxF '정리됨: s1 — worktree·로컬 브랜치 제거, 색인 행 삭제' <<<"$out" \
   && [[ "$out" == *"진행 중인 작업이 없습니다"* ]]; then
  pass "S1 증거 + 깨끗한 비점유 worktree 는 worktree·브랜치·행이 모두 정리되고 줄이 나온다"
else
  fail "S1 정리 실패: $out"
fi

# S2 점유 — worktree 안에서 sleep 이 CWD 를 잡고 있으면 보존한다
_sw_mk s2
( cd "$TMP/.worktrees/s2" && exec sleep 86400 ) & _sw_pid=$!; RD_TEST_HOLD_PIDS="$RD_TEST_HOLD_PIDS $_sw_pid"
_cwd_wait "$_sw_pid" "$TMP/.worktrees/s2" || fail "S2 준비: 대역 프로세스의 CWD 가 20초 안에 worktree 로 잡히지 않음"
out="$(_sw_run)"
_hold_stop "$_sw_pid"
if _sw_all_kept s2 && grep -E '^정리 보류: s2 — ' <<<"$out" | grep -q '점유 — 세션이' \
   && grep -E '^정리 보류: s2 ' <<<"$out" | grep -q '재시도: '; then
  pass "S2 점유된 worktree 는 보존되고 점유 사유와 재시도 안내가 나온다"
else
  fail "S2 점유 보존 실패: $out"
fi
_sw_cleanup s2

# S3 tip 어긋남 — 발행 뒤 fr 브랜치에 새 커밋이 생기면 보존한다
_sw_mk s3
git -C "$TMP/.worktrees/s3" commit -q --allow-empty -m "s3 발행 뒤 추가"
out="$(_sw_run)"
if _sw_all_kept s3 && grep -E '^정리 보류: s3 — ' <<<"$out" | grep -q 'in-progress'; then
  pass "S3 발행 뒤 새 커밋이 있으면 보존되고 증거 판정값이 나온다"
else
  fail "S3 tip 어긋남 보존 실패: $out"
fi
_sw_cleanup s3

# S4 미커밋 — untracked 파일 하나여도 보존하고, git 의 거부(부분 실패)에 기대지 않는다
_sw_mk s4
printf 'wip\n' > "$TMP/.worktrees/s4/wip.txt"
out="$(_sw_run)"
if _sw_all_kept s4 && grep -E '^정리 보류: s4 — ' <<<"$out" | grep -q '미커밋' \
   && ! grep -q '^정리 부분 실패' <<<"$out"; then
  pass "S4 미커밋 파일이 있으면 보류 줄과 함께 보존되고 부분 실패는 나지 않는다"
else
  fail "S4 미커밋 보존 실패: $out"
fi
_sw_cleanup s4

# S5 재시도 — worktree 만 먼저 사라진 상태(브랜치·행 잔존)는 브랜치와 행을 지우고, 다시 돌려도 불변이다
_sw_mk s5
git -C "$TMP" worktree remove "$TMP/.worktrees/s5"
out="$(_sw_run)"
if _sw_all_gone s5 && grep -qxF '정리됨: s5 — 로컬 브랜치 제거, 색인 행 삭제' <<<"$out"; then
  pass "S5 worktree 만 먼저 제거된 행은 브랜치와 행이 정리된다"
else
  fail "S5 재시도 정리 실패: $out"
fi
_sw_before="$(cat "$(tasks_index_path)"; git -C "$TMP" for-each-ref refs/heads)"
out2="$(_sw_run)"
_sw_after="$(cat "$(tasks_index_path)"; git -C "$TMP" for-each-ref refs/heads)"
if [[ "$_sw_before" == "$_sw_after" ]] && ! grep -q '^정리' <<<"$out2"; then
  pass "S5 두 번째 실행은 출력·상태가 변하지 않는다(멱등)"
else
  fail "S5 멱등 실패: $out2"
fi

# S5b 경로 불일치 — 행의 worktree-path 가 실제 등록 경로와 다르면 보존한다
_sw_mk s5b
mkdir -p "$TMP/.worktrees/other-s5b"
tasks_index_upsert s5b worktree-path="$TMP/.worktrees/other-s5b"
out="$(_sw_run)"
if _sw_all_kept s5b && grep -E '^정리 보류: s5b — ' <<<"$out" | grep -q '경로 불일치'; then
  pass "S5b 행 경로와 등록 경로가 다르면 보존되고 경로 불일치 사유가 나온다"
else
  fail "S5b 경로 불일치 보존 실패: $out"
fi
_sw_cleanup s5b

# S7a lsof 실패 — 조회 실패는 rc 2
STUB_LSOF="$TMP/.stub-lsof"; mkdir -p "$STUB_LSOF"
printf '#!/usr/bin/env bash\nexit 1\n' > "$STUB_LSOF/lsof"; chmod +x "$STUB_LSOF/lsof"
rc=0; ( PATH="$STUB_LSOF:$PATH"; tasks_path_occupied "$TMP" ) || rc=$?
[[ "$rc" -eq 2 ]] && pass "S7a lsof 조회가 실패하면 점유 판정은 rc 2" || fail "S7a rc=$rc (기대 2)"

# S7b 권한 제한 — 조회는 성공했지만 살아 있는 내 계정 pid 하나가 lsof 출력에서 빠지면 rc 2
# ps·lsof 를 모두 스텁으로 고정한다 — 실제 프로세스 목록의 일시적 읽기 불가가 결과를 가리지 못하게 한다.
# 대상은 어느 프로세스의 CWD 도 아닌 빈 디렉터리다($TMP 는 이 테스트 셸의 CWD 라 점유(rc 0)로 읽힌다).
# _s7_recheck <재조회 출력> — 스냅샷에는 내 계정의 살아 있는(S) pid 를 두고, CWD 조회 뒤의 상태 재조회
# (`ps -o stat=,uid=`)만 인자로 바꾼다. lsof 출력에서는 그 pid 가 빠진다.
mkdir -p "$TMP/.s7b-empty"
_s7_recheck() {  # <재조회 출력>
  ( sleep 30 & _spid=$!
    _now="$1"
    ps() { if [[ "$1" == "-o" ]]; then echo "$_now"; else printf '%s %s S\n%s %s S\n' "$_spid" "$(id -u)" "$$" "$(id -u)"; fi; }
    lsof() { printf 'p%s\nn/\n' "$$"; }
    tasks_path_occupied "$TMP/.s7b-empty"; _r=$?
    ! bgalive "$_spid" || kill "$_spid" 2>/dev/null; exit "$_r" )
}
rc=0; _s7_recheck "S $(id -u)" || rc=$?
[[ "$rc" -eq 2 ]] && pass "S7b 재조회에도 살아 있는 내 계정 pid 의 CWD 를 못 읽었으면 rc 2" || fail "S7b rc=$rc (기대 2)"

# S7i·S7j 스냅샷 뒤 상태가 바뀜 — 스냅샷에서는 내 계정의 살아 있는(S) pid 가 CWD 조회 전에 회수 전 좀비(Z)가 되거나(S7i)
# setuid 프로그램을 exec 해 유효 uid 가 다른 계정이 되면(S7j) CWD 를 못 읽어도 판정불가로 세지 않는다(rc 1).
rc=0; _s7_recheck "Z+ $(id -u)" || rc=$?
[[ "$rc" -eq 1 ]] && pass "S7i 스냅샷 뒤 좀비가 된 pid 는 CWD 를 못 읽어도 판정불가로 세지 않는다 (rc 1)" || fail "S7i rc=$rc (기대 1)"
if [[ "$(id -u)" -eq 0 ]]; then
  echo "  SKIP: S7j root 로 실행 중이라 유효 uid 가 다른 프로세스를 스텁으로 만들 수 없음"
else
  rc=0; _s7_recheck "R 0" || rc=$?
  [[ "$rc" -eq 1 ]] && pass "S7j 스냅샷 뒤 setuid exec 로 유효 uid 가 바뀐 pid 는 판정불가로 세지 않는다 (rc 1)" || fail "S7j rc=$rc (기대 1)"
fi

# S7d CWD 경로 읽기 실패 — `p<pid>` 는 있어도 `n` 줄이 오류 설명이면 읽은 것으로 치지 않아 rc 2
# 모든 pid 가 `p` 줄은 있으므로, rc 2 는 오직 경로 검증 때문에 나온다(ps·lsof 스텁 고정).
rc=0
( sleep 30 & _spid=$!
  ps() { printf '%s %s S\n' "$_spid" "$(id -u)"; }
  lsof() { printf 'p%s\nn/proc/%s/cwd (readlink: Permission denied)\n' "$_spid" "$_spid"; }
  tasks_path_occupied "$TMP/.s7b-empty"; _r=$?
  ! bgalive "$_spid" || kill "$_spid" 2>/dev/null; exit "$_r" ) || rc=$?
[[ "$rc" -eq 2 ]] && pass "S7d pid 는 있으나 CWD 경로를 못 읽었으면 rc 2" || fail "S7d rc=$rc (기대 2)"

# S7e ps 실패 — 대조 근거가 없으면 비점유로 흘리지 않고 rc 2
rc=0
( ps() { return 1; }
  lsof() { printf 'p%s\nn/\n' "$$"; }
  tasks_path_occupied "$TMP/.s7b-empty" ) || rc=$?
[[ "$rc" -eq 2 ]] && pass "S7e ps 조회가 실패하면 점유 판정은 rc 2" || fail "S7e rc=$rc (기대 2)"

# S7f ps 는 성공했지만 출력이 비어 있음 — 유효한 pid 행이 없으면 대조 근거가 없으므로 rc 2
rc=0
( ps() { return 0; }
  lsof() { printf 'p%s\nn/\n' "$$"; }
  tasks_path_occupied "$TMP/.s7b-empty" ) || rc=$?
[[ "$rc" -eq 2 ]] && pass "S7f ps 출력이 비어 있으면 점유 판정은 rc 2" || fail "S7f rc=$rc (기대 2)"

# S7g·S7h 유효 uid 가 다른(setuid) 프로세스 — ps 는 실 uid 로 고르므로 VPN helper·login 같은 setuid 프로세스가
# 내 계정 행으로 들어온다. lsof 가 그 CWD 를 읽지 못해도 판정불가로 세지 않고(S7g), 읽힌 CWD 가 대상 안이면
# 유효 uid 와 관계없이 점유다(S7h). 스텁의 유효 uid 0 이 내 계정과 같아지는 root 실행에서는 건너뛴다.
if [[ "$(id -u)" -eq 0 ]]; then
  echo "  SKIP: S7g·S7h root 로 실행 중이라 유효 uid 가 다른 프로세스를 스텁으로 만들 수 없음"
else
  rc=0
  ( sleep 30 & _spid=$!
    ps() { printf '%s 0 S\n%s %s S\n' "$_spid" "$$" "$(id -u)"; }
    lsof() { printf 'p%s\nn/\n' "$$"; }
    tasks_path_occupied "$TMP/.s7b-empty"; _r=$?
    ! bgalive "$_spid" || kill "$_spid" 2>/dev/null; exit "$_r" ) || rc=$?
  [[ "$rc" -eq 1 ]] && pass "S7g 유효 uid 가 다른(setuid) 프로세스의 CWD 를 못 읽어도 나머지가 대상 밖이면 rc 1" || fail "S7g rc=$rc (기대 1)"

  rc=0
  ( sleep 30 & _spid=$!
    ps() { printf '%s 0 S\n%s %s S\n' "$_spid" "$$" "$(id -u)"; }
    lsof() { printf 'p%s\nn/\np%s\nn%s\n' "$$" "$_spid" "$TMP/.s7b-empty"; }
    tasks_path_occupied "$TMP/.s7b-empty"; _r=$?
    ! bgalive "$_spid" || kill "$_spid" 2>/dev/null; exit "$_r" ) || rc=$?
  [[ "$rc" -eq 0 ]] && pass "S7h 유효 uid 가 다른 프로세스라도 읽힌 CWD 가 대상 안이면 rc 0" || fail "S7h rc=$rc (기대 0)"
fi

# S7c 판정불가 보류 — lsof 가 실패하면 worktree 를 지우지 않고 다음 행동을 안내한다
_sw_mk s7c
out="$(PATH="$STUB_LSOF:$PATH" _sw_run)"
if _sw_all_kept s7c && grep -E '^정리 보류: s7c — ' <<<"$out" | grep -q '점유 판정불가' \
   && grep -E '^정리 보류: s7c ' <<<"$out" | grep -q 'lsof'; then
  pass "S7c 점유 판정불가는 보존되고 lsof 확인 안내가 나온다"
else
  fail "S7c 판정불가 보존 실패: $out"
fi
_sw_cleanup s7c

# S8 locked — git worktree lock 한 worktree 는 보존한다
_sw_mk s8
git -C "$TMP" worktree lock "$TMP/.worktrees/s8"
out="$(_sw_run)"
if _sw_all_kept s8 && grep -E '^정리 보류: s8 — ' <<<"$out" | grep -q 'locked'; then
  pass "S8 locked worktree 는 보존되고 locked 사유가 나온다"
else
  fail "S8 locked 보존 실패: $out"
fi
_sw_cleanup s8

# S9 기본 체크아웃이 아닌 worktree 에서 부른 rd task list 는 파괴적 정리를 하지 않는다
_sw_mk s9
git -C "$TMP" worktree add -q -b host-s9 "$TMP/.worktrees/host-s9"
out="$( cd "$TMP/.worktrees/host-s9" && project_root="$TMP/.worktrees/host-s9" bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true )"
if _sw_all_kept s9 && grep -E '^정리 보류: s9 — ' <<<"$out" | grep -q '기본 체크아웃'; then
  pass "S9 기본 체크아웃이 아닌 worktree 의 목록 조회는 정리하지 않고 기본 체크아웃 안내를 낸다"
else
  fail "S9 비기본 체크아웃 보존 실패: $out"
fi
git -C "$TMP" worktree remove --force "$TMP/.worktrees/host-s9" 2>/dev/null || true
git -C "$TMP" branch -D host-s9 >/dev/null 2>&1 || true
_sw_cleanup s9

# S6 원격 — 접근할 수 없는 origin 이면 원격 증거를 확인할 수 없어 보존한다(local-only 증거는 충족)
_sw_mk s6
git -C "$TMP" remote add origin "$TMP/.no-such-origin"
out="$(_sw_run)"
git -C "$TMP" remote remove origin
if _sw_all_kept s6 && grep -E '^정리 보류: s6 — ' <<<"$out" | grep -q 'needs-verify'; then
  pass "S6 원격 증거를 확인할 수 없으면 보존되고 needs-verify 사유가 나온다"
else
  fail "S6 원격 보존 실패: $out"
fi
_sw_cleanup s6

# S10 발행 큐 요청 — 발행 증거가 있어도 그 작업의 발행 요청이 허가 슬롯을 쥔 상태(허가됨·발행 중·부분 완료)면
#   보존하고 큐의 다음 행동을 낸다. 발행 중을 보는 이유: 부분 완료는 발행 중에서만 넘어온다(검사 뒤 전이).
#   worktree 만 먼저 없어진 부분 완료는 브랜치·행을 남기고 recover 를 안내한다(recover 의 재개 안내가 브랜치를 쓴다).
#   부분 완료는 작업 worktree 의 run 을 안내하고, worktree 가 없는 허가됨은 cancel 과 worktree 를
#   다시 만드는 명령을 안내한다 — 그 명령을 실제로 실행해 worktree 가 돌아오는지 본다. 디렉터리만 지워지고 git 등록이
#   남았으면 add 가 거부되므로 add 대신 등록 확인·정리를 안내하는지 본다(요청과 다른 경로의 fr 브랜치 등록, 링크
#   경로로 적힌 요청의 detached 등록). 등록 없이 경로에 파일이 남은 경우도 add 대신 파일을 옮기라고 안내하는지 본다.
#   요청이 그 밖의 상태(done)면 요청 파일이 있어도 정리한다 — 발행을 마친 작업에는 모두 요청 파일이 남는다.
#   run 은 그 worktree 의 task-state short-title 로 slug 를 정하므로, worktree 에 short-title=s10 을 둔다(promote 가
#   fr 브랜치에 남기는 상태).
# 정리 보류 줄의 다음 행동 문구 단언은 rd-publish-action 을 쓸 수 있을 때만 돈다. RD_CORE_PLATFORM 은 바꾸지 않는다.
#   이 파일은 사례를 파일로 받지 않으므로 env-skip 표식은 stderr 로 그대로 낸다.
source "$SCRIPT_DIR/../_rd_core_common.sh"
CORE_TEST_PLATFORM="$RD_CORE_PLATFORM"
_TL_CORE_OK=0
if rd_core_run publish-action 1 check >/dev/null 2>&1; then
  _TL_CORE_OK=1
elif [[ "$CORE_TEST_PLATFORM" == darwin-arm64 ]]; then
  fail "지원 환경(darwin-arm64)인데 rd-publish-action check 실패"
  _TL_CORE_OK=1
fi
_tl_core_text() {  # _tl_core_text <단언 설명>: 문구 단언을 돌릴 수 있으면 0, 아니면 건너뜀 표식을 내고 1
  [[ "$_TL_CORE_OK" -eq 1 ]] && return 0
  printf 'env-skip: test_tasks_list %s — rd-publish-action 을 쓸 수 없는 환경(%s)\n' "$1" "$CORE_TEST_PLATFORM" >&2
  return 1
}
_sw_mk s10
_sw_q="$(git -C "$TMP" rev-parse --path-format=absolute --git-common-dir)/rd-workflow/publish-queue"
mkdir -p "$_sw_q"
_sw_req() { printf 'slug=s10\nstate=%s\nworktree=%s\nfr-branch=fr/s10\n' "$1" "${2:-$TMP/.worktrees/s10}" >"$_sw_q/s10.req"; }
_sw_ts() { mkdir -p "$TMP/.worktrees/s10/rd-workflow-workspace/.lifecycle" && printf 'short-title=%s\n' "$1" >"$TMP/.worktrees/s10/rd-workflow-workspace/.lifecycle/task-state"; }
_sw_ts s10
_sw_req partial
out="$(_sw_run)"
if _sw_all_kept s10 && grep -E '^정리 보류: s10 — ' <<<"$out" | grep -q '「부분 완료」'; then
  pass "S10 발행 요청이 부분 완료면 보존되고 정리 보류 줄에 「부분 완료」 가 나온다"
else
  fail "S10 부분 완료 보존 실패: $out"
fi
if _tl_core_text "S10 부분 완료의 rd publish run 안내"; then
  if grep -E '^정리 보류: s10 ' <<<"$out" | grep -qF "작업 worktree($TMP/.worktrees/s10)에서 rd publish run"; then
    pass "S10 부분 완료의 정리 보류 줄에 그 worktree 의 rd publish run 안내가 나온다"
  else
    fail "S10 부분 완료 run 안내 실패: $out"
  fi
fi
# 다음 행동을 판정할 수 없는 환경(바이너리 없음)에서도 정리 보류 줄이 나오고 rc 가 0 이며 보존된다. 옮길 바이너리가 없으면 옮기지 않는다.
_sw_req granted
_sw_held=""
_sw_hold="$(mktemp -d)" || { echo "test_tasks_list.sh: 바이너리 보관 디렉터리 생성 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
for _sw_f in "$TMP"/rd-workflow/scripts/rd-core-bin/rd-publish-action-*; do
  [[ -e "$_sw_f" ]] || continue
  mv "$_sw_f" "$_sw_hold/"
  _sw_held="$_sw_held ${_sw_f##*/}"
done
_sw_rc=0
out="$(cd "$TMP" && bash "$TMP/rd-workflow/scripts/lifecycle/tasks_list.sh" 2>&1)" || _sw_rc=$?
if [[ "$_sw_rc" -eq 0 ]] && _sw_all_kept s10 && grep -E '^정리 보류: s10 — ' <<<"$out" | grep -q '「허가됨」' \
   && grep -E '^정리 보류: s10 ' <<<"$out" | grep -qF "재시도: 다음 행동 판정 불가 — rd-publish-action 바이너리가 없습니다"; then
  pass "S10 바이너리가 없으면 허가됨 정리 보류 줄의 재시도가 다음 행동 판정 불가이고 rc 0 으로 보존된다"
else
  fail "S10 다음 행동 판정 불가 정리 보류 실패 (rc=$_sw_rc): $out"
fi
for _sw_f in $_sw_held; do mv "$_sw_hold/$_sw_f" "$TMP/rd-workflow/scripts/rd-core-bin/$_sw_f"; done
rm -rf "$_sw_hold"
_sw_req running
out="$(_sw_run)"
if _sw_all_kept s10 && grep -E '^정리 보류: s10 — ' <<<"$out" | grep -q '「발행 중」'; then
  pass "S10 발행 요청이 발행 중이면 보존되고 정리 보류 줄에 「발행 중」 이 나온다"
else
  fail "S10 발행 중 보존 실패: $out"
fi
if _tl_core_text "S10 발행 중의 rd publish recover 안내"; then
  if grep -E '^정리 보류: s10 ' <<<"$out" | grep -qF "rd publish recover s10"; then
    pass "S10 발행 중의 정리 보류 줄에 rd publish recover 안내가 나온다"
  else
    fail "S10 발행 중 recover 안내 실패: $out"
  fi
fi
# 요청이 적은 경로와 다른 곳에 fr 브랜치의 등록이 남은 경우(git worktree move 로 옮긴 worktree) — add 는 그 브랜치를
#   쓰는 등록이 있으면 경로와 상관없이 거부하므로, 경로 대조로는 못 찾는 이 등록을 브랜치 대조로 찾아야 한다.
_sw_req granted "$TMP/.worktrees/s10-before-move"
rm -rf "$TMP/.worktrees/s10"
out="$(_sw_run)"
if _sw_reg s10 && _sw_br s10 && _has_row s10; then
  pass "S10 디렉터리만 없고 요청과 다른 경로에 fr 브랜치 등록이 남은 허가됨은 브랜치·행·등록이 보존된다"
else
  fail "S10 등록만 남은 허가됨 보존 실패: $out"
fi
if _tl_core_text "S10 등록만 남은 허가됨의 등록 확인 안내"; then
  if grep -E '^정리 보류: s10 ' <<<"$out" | grep -qF "worktree 가 없고 그 경로나 fr 브랜치(fr/s10)를 쓰는 git 등록($TMP/.worktrees/s10)이 남아 지금은 다시 만들 수 없음 — 버리려면 rd publish cancel s10, 발행을 마치려면 git -C " \
     && grep -E '^정리 보류: s10 ' <<<"$out" | grep -qF " worktree list 로 그 등록을 확인해 정리" \
     && ! grep -E '^정리 보류: s10 ' <<<"$out" | grep -qF 'worktree add'; then
    pass "S10 디렉터리만 없고 요청과 다른 경로에 fr 브랜치 등록이 남은 허가됨은 worktree add 대신 등록 확인·정리를 안내한다"
  else
    fail "S10 등록만 남은 허가됨 안내 실패: $out"
  fi
fi
git -C "$TMP" worktree prune
# 같은 경로의 등록이 fr 브랜치를 쓰지 않아도(detached HEAD) add 는 그 경로를 거부한다 — 브랜치 대조로는 못 찾으므로
#   경로로 찾아야 한다. 요청은 심볼릭 링크를 거친 경로로 적는다 — 링크 안에서 rd publish request 를 부르면 요청에는
#   링크 경로가, git 등록에는 실제 경로가 남는다. 요청 경로를 실제 경로로 풀지 않으면 이 등록을 놓친다.
#   경로 이름에는 리터럴 \t 를 넣는다 — 경로를 awk -v 로 넘기면 이스케이프가 풀려 같은 등록을 놓친다.
_sw_al="$(mktemp -d)" || { echo "test_tasks_list.sh: 링크 경로 디렉터리 생성 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
ln -s "$TMP" "$_sw_al/repo"
git -C "$TMP" worktree add -q --detach "$TMP/.worktrees/"'s10\tx' >/dev/null 2>&1
rm -rf "$TMP/.worktrees/"'s10\tx'
_sw_req granted "$_sw_al/repo/.worktrees/"'s10\tx'
out="$(_sw_run)"
if _sw_reg 's10\tx' && _sw_br s10 && _has_row s10; then
  pass "S10 요청 경로(링크·백슬래시 포함)에 fr 브랜치가 아닌 등록이 남은 허가됨은 브랜치·행·등록이 보존된다"
else
  fail "S10 같은 경로의 다른 등록 보존 실패: $out"
fi
if _tl_core_text "S10 같은 경로의 다른 등록 안내"; then
  if grep -E '^정리 보류: s10 ' <<<"$out" | grep -qF "worktree 가 없고 그 경로나 fr 브랜치(fr/s10)를 쓰는 git 등록($TMP/.worktrees/"'s10\tx)이 남아 지금은 다시 만들 수 없음' \
     && ! grep -E '^정리 보류: s10 ' <<<"$out" | grep -qF 'worktree add'; then
    pass "S10 요청 경로(링크·백슬래시 포함)에 fr 브랜치가 아닌 등록이 남은 허가됨도 worktree add 대신 등록 확인·정리를 안내한다"
  else
    fail "S10 같은 경로의 다른 등록 안내 실패: $out"
  fi
fi
rm -rf "$_sw_al"
git -C "$TMP" worktree prune
_sw_req partial
out="$(_sw_run)"
if ! _sw_reg s10 && _sw_br s10 && _has_row s10; then
  pass "S10 worktree 없는 부분 완료는 브랜치·행이 보존된다"
else
  fail "S10 worktree 없는 부분 완료 보존 실패: $out"
fi
if _tl_core_text "S10 worktree 없는 부분 완료의 recover 안내"; then
  if grep -E '^정리 보류: s10 ' <<<"$out" | grep -qF "worktree 없음 — rd publish recover s10"; then
    pass "S10 worktree 없는 부분 완료의 정리 보류 줄에 rd publish recover 안내가 나온다"
  else
    fail "S10 worktree 없는 부분 완료 recover 안내 실패: $out"
  fi
fi
# 등록은 없어도 그 경로에 파일이 남으면(git 연결만 끊긴 디렉터리) add 가 거부한다 — 파일을 지우지 않고 옮기라고
#   안내하는지 본다. 파일은 두 경우다: 이름이 개행 하나인 파일(ls 출력을 명령 치환으로 받으면 사라진다)과 점으로
#   시작하는 파일만 남은 경우(.DS_Store, glob 이 기본으로 건너뛴다). 그다음 파일을 치워 빈 디렉터리를 남긴다 — 빈
#   디렉터리에는 add 가 되므로 아래 단언이 add 명령을 본다.
_sw_files_case() {  # <파일 이름> <설명>
  printf '작업 파일\n' >"$TMP/.worktrees/s10/$1"
  _sw_req granted
  out="$(_sw_run)"
  if ! _sw_reg s10 && _sw_br s10 && _has_row s10 && [[ -f "$TMP/.worktrees/s10/$1" ]]; then
    pass "S10 등록 없이 경로에 파일($2)이 남은 허가됨은 브랜치·행·파일을 남긴다"
  else
    fail "S10 파일($2)이 남은 경로의 허가됨 보존 실패: $out"
  fi
  if _tl_core_text "S10 경로에 파일($2)이 남은 허가됨의 안내"; then
    if grep -E '^정리 보류: s10 ' <<<"$out" | grep -qF "worktree 경로($TMP/.worktrees/s10)에 git 이 worktree 로 알지 못하는 파일이 남아 지금은 다시 만들 수 없음 — 버리려면 rd publish cancel s10, 발행을 마치려면 그 경로의 파일을 확인해 다른 곳으로 옮겨 경로를 비움" \
       && ! grep -E '^정리 보류: s10 ' <<<"$out" | grep -qF 'worktree add'; then
      pass "S10 등록 없이 경로에 파일($2)이 남은 허가됨은 worktree add 대신 파일을 옮기라고 안내한다"
    else
      fail "S10 파일($2)이 남은 경로의 허가됨 안내 실패: $out"
    fi
  fi
  rm -f "$TMP/.worktrees/s10/$1"
}
mkdir -p "$TMP/.worktrees/s10"
_sw_files_case $'\n' '이름이 개행 하나'
_sw_files_case .DS_Store '점으로 시작하는 파일만'
_sw_req granted
out="$(_sw_run)"
if _sw_br s10 && _has_row s10 && grep -E '^정리 보류: s10 — ' <<<"$out" | grep -q '「허가됨」'; then
  pass "S10 worktree 없는 허가됨은 브랜치·행이 보존되고 정리 보류 줄에 「허가됨」 이 나온다"
else
  fail "S10 worktree 없는 허가됨 보존 실패: $out"
fi
if _tl_core_text "S10 worktree 없는 허가됨의 worktree add 안내와 실행"; then
  _sw_add="$(grep -E '^정리 보류: s10 ' <<<"$out" | sed -n 's/.*발행을 마치려면 \(git .* worktree add .*\) 로 다시 만든 뒤 그 worktree 에서 rd publish run.*/\1/p')" || true
  if [[ -n "$_sw_add" ]]; then eval "$_sw_add" >/dev/null 2>&1 || true; fi
  if grep -E '^정리 보류: s10 ' <<<"$out" | grep -qF "worktree 없음 — 버리려면 rd publish cancel s10, " \
     && _sw_reg s10 && [[ "$(git -C "$TMP/.worktrees/s10" symbolic-ref --short HEAD 2>/dev/null)" == fr/s10 ]]; then
    pass "S10 worktree 없는 허가됨은 안내한 worktree add 명령이 fr 브랜치의 worktree 를 되살린다"
  else
    fail "S10 worktree 없는 허가됨 안내 실패 (worktree add 명령: ${_sw_add:-없음}): $out"
  fi
fi
_sw_req done
out="$(_sw_run)"
if _sw_all_gone s10 && grep -qE '^정리됨: s10 — (worktree·)?로컬 브랜치 제거, 색인 행 삭제$' <<<"$out"; then
  pass "S10 발행 요청이 done 이면 요청 파일이 있어도 정리된다"
else
  fail "S10 done 요청 정리 실패: $out"
  _sw_cleanup s10
fi
rm -f "$_sw_q/s10.req"
printf '  (S1~S10 소요 %d초)\n' "$((SECONDS - _SW_T0))"

# T6·T6b — _tl_sweep_pending 은 행마다 락을 잡고 풀며, 발행 대기 표지가 살아 있으면 양보한다.
#   함수만 추출해 별도 임시 저장소에서 스텁과 함께 돌린다(이 저장소·공유 락과 무관).
T6DIR="$TMP/t6repo"; mkdir -p "$T6DIR"
git -C "$T6DIR" init -q
cat >"$TMP/t6run.sh" <<'T6EOF'
set -u
SD="$1"; MODE="$2"; export SD
cd "$3"; export project_root="$3"
source "$SD/_tasks_index.sh"
LOG="$3/events.log"; : >"$LOG"
tasks_index_upsert r1 state=cleanup-pending
tasks_index_upsert r2 state=cleanup-pending
eval "$(sed -n '/^_tl_sweep_pending() {/,/^}/p' "$SD/tasks_list.sh")"
_SWEEP_REMOVED=0; _SWEEP_NAMES=""; PRUNED_NOTE=""
_tl_note() { :; }
_probe() {
  bash -c 'source "$SD/_tasks_index.sh"; tasks_lock_acquire probe x 2>/dev/null || exit 1; tasks_lock_release; exit 0'
}
_n=0
_tl_sweep_one() {
  _n=$((_n + 1)); echo "start $_n" >>"$LOG"
  if _probe; then echo free >>"$LOG"; else echo busy >>"$LOG"; fi
  echo "end $_n" >>"$LOG"
}
eval "$(declare -f tasks_lock_release | sed '1s/tasks_lock_release/_orig_release/')"
tasks_lock_release() {
  local r=0; _orig_release || r=$?
  if _probe; then echo free_after_release >>"$LOG"; fi
  return $r
}
case "$MODE" in
  lock) ;;
  live) sleep 30 & P=$!; echo "$P" >"$(tasks_shared_dir)/archive-waiting" ;;
  dead) true & P=$!; wait "$P"; echo "$P" >"$(tasks_shared_dir)/archive-waiting" ;;
esac
_tl_sweep_pending 2>"$3/sweep.err"
echo "calls=$_n" >>"$LOG"
[[ "$MODE" == live ]] && jobs -pr | grep -qx "$P" && kill "$P" 2>/dev/null
exit 0
T6EOF
bash "$TMP/t6run.sh" "$SCRIPT_DIR" lock "$T6DIR"
_ev="$(tr '\n' ',' <"$T6DIR/events.log")"
if [[ ",$_ev" != *,free,* ]]; then
  pass "T6 행 처리 중에는 락이 잡혀 있다 (probe 가 모두 busy)"
else
  fail "T6 행 처리 중 락이 비어 있음: $_ev"
fi
if [[ "$_ev" == "start 1,busy,end 1,free_after_release,start 2,busy,end 2,free_after_release,calls=2," ]]; then
  pass "T6 행 사이마다 락이 풀린다 (end 1 과 start 2 사이 해제)"
else
  fail "T6 행 단위 해제 순서가 다름: $_ev"
fi
rm -f "$T6DIR/events.log"
bash "$TMP/t6run.sh" "$SCRIPT_DIR" live "$T6DIR"
if grep -q '^calls=0$' "$T6DIR/events.log" && grep -q '양보함' "$T6DIR/sweep.err"; then
  pass "T6b 표지 pid 가 살아 있으면 정리를 양보한다 (처리 0회·양보함 문구)"
else
  fail "T6b 양보하지 않음: $(tr '\n' ',' <"$T6DIR/events.log") $(cat "$T6DIR/sweep.err")"
fi
rm -f "$T6DIR/events.log" "$T6DIR/.git/rd-workflow/archive-waiting"
bash "$TMP/t6run.sh" "$SCRIPT_DIR" dead "$T6DIR"
if grep -q '^calls=2$' "$T6DIR/events.log" && ! grep -q '양보함' "$T6DIR/sweep.err"; then
  pass "T6b 표지 pid 가 죽어 있으면 무시하고 2건 모두 처리한다"
else
  fail "T6b stale 표지를 무시하지 않음: $(tr '\n' ',' <"$T6DIR/events.log") $(cat "$T6DIR/sweep.err")"
fi

# N1 이름 줄 — herdr 에이전트 이름은 32자에서 잘린다. 잘린 slug(33자 이상)의 행에만
#    실제 이름 줄을 보여 호출 세션이 그 이름으로 herdr 를 부르게 한다. 이름은 계산값이다(herdr 미호출).
_N1_LONG="abcdefghij-abcdefghij-abcdefghij-xyz12345"
_N1_SHORT="short-name"
cd "$TMP"
# 브랜치에 커밋이 있어야 발행 확인 행이 아니라 메인 표 행(in-progress)으로 분류된다.
for _b in "$_N1_LONG" "$_N1_SHORT"; do
  git branch "fr/$_b"
  git checkout -q "fr/$_b"; git commit -q --allow-empty -m "$_b work"; git checkout -q main
done
tasks_index_upsert "$_N1_LONG" fr-branch="fr/$_N1_LONG" checkout=no launch=ok
tasks_index_upsert "$_N1_SHORT" fr-branch="fr/$_N1_SHORT" checkout=no launch=ok
n1_out="$(bash "$SCRIPT_DIR/tasks_list.sh")"
n1_cnt="$(printf '%s\n' "$n1_out" | grep -c -F '→ herdr 이름: abcdefghij-abcdefghij-abcdefghij' || true)"
[[ "$n1_cnt" == "1" ]] \
  && pass "N1 33자 이상 slug 행에 herdr 이름 줄이 1회 나온다" || fail "N1 이름 줄 횟수=$n1_cnt"
n1_cnt="$(printf '%s\n' "$n1_out" | grep -c -F 'herdr 이름' || true)"
[[ "$n1_cnt" == "1" ]] \
  && pass "N1 32자 이하 slug 행에는 herdr 이름 줄이 없다" || fail "N1 짧은 slug 에 이름 줄 있음 (전체 ${n1_cnt}줄)"
# N2 hc 로 기동한 작업(launch-backend=hc)은 hc 명령을 짚는 이름 줄을 낸다 (resume-name spec C6-6)
_N2_LONG="hclong-abcdefghij-abcdefghij-abcdefghij"
git branch "fr/$_N2_LONG"; git checkout -q "fr/$_N2_LONG"; git commit -q --allow-empty -m "n2 work"; git checkout -q main
tasks_index_upsert "$_N2_LONG" fr-branch="fr/$_N2_LONG" checkout=no launch=ok launch-backend=hc
n2_out="$(bash "$SCRIPT_DIR/tasks_list.sh")"
n2_line="$(printf '%s\n' "$n2_out" | grep -F "→ hc 세션 이름: $(bash -c 'source "$1/session_launch.sh"; session_agent_name "$2"' _ "$SCRIPT_DIR" "$_N2_LONG")" || true)"
[[ -n "$n2_line" ]] && pass "N2 hc 작업 행에 hc 세션 이름 줄" || fail "N2 hc 이름 줄 없음: $n2_out"
n1_cnt="$(printf '%s\n' "$n2_out" | grep -c -F 'herdr 이름' || true)"
[[ "$n1_cnt" == "1" ]] && pass "N2 hc 작업 행에는 herdr 이름 줄이 없다(N1 행 1줄만)" || fail "N2 herdr 이름 줄 수=$n1_cnt"
# ---------------------------------------------------------------------------
# resolve-launch 의 hc(herdr app) 갈래 (change spec D6). 기록된 launch-backend 로만 조회·인계 확인을
# 하고, 인계가 처리되기 전에는 launch 를 ok 로 바꾸지 않는다. hc 대역은 `hc get` 응답만 흉내낸다.
# ---------------------------------------------------------------------------
HCT="$TMP/.stub-hc"; mkdir -p "$HCT"
make_hc_get_stub() {  # <scenario: live-same|live-turn0|finished>
  local out
  case "$1" in
    live-same)  out='{"state":"live","cwd":"/tmp/wt","turn":1,"status":{"state":"done"}}' ;;
    live-turn0) out='{"state":"live","cwd":"/tmp/wt","turn":0,"status":null}' ;;
    finished)   out='{"state":"finished","cwd":"/tmp/wt","turn":1,"exit_code":0}' ;;
  esac
  : > "$HCT/hc.log"
  printf '%s' "$out" > "$HCT/hc.out"
  cat > "$HCT/hc" <<STUBEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$HCT/hc.log"
cat "$HCT/hc.out"
STUBEOF
  chmod +x "$HCT/hc"
}
hc_resolve() {  # <slug> [env...] — hc 대역을 PATH 앞에 두고 resolve-launch 를 실행한다
  local slug="$1"; shift
  ( cd "$REPO" && env HERDR_ENV= ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE= "$@" PATH="$HCT:$PATH" bash rd-workflow/scripts/rd task resolve-launch "$slug" 2>&1 )
}

# 처리 전(turn=0)에는 ok 로 바꾸지 않는다
tasks_index_upsert hc1 launch=unknown launch-backend=hc worktree-path=/tmp/wt checkout=yes
make_hc_get_stub live-turn0
rc=0; out="$(hc_resolve hc1 HC_TERMINAL_ID=t6)" || rc=$?
[[ "$rc" -ne 0 && "$(tasks_index_get hc1 launch)" == "unknown" ]] \
  && pass "hc 인계 미처리는 unknown 유지" || fail "처리 전 ok 확정: rc=$rc launch=$(tasks_index_get hc1 launch)"
[[ "$out" == *"붙여 넣지 마십시오"* ]] \
  && pass "hc 인계 미처리는 붙여 넣지 말라는 안내를 낸다" || fail "hc 미처리 안내 누락: $out"
# 처리됨
make_hc_get_stub live-same
rc=0; out="$(hc_resolve hc1 HC_TERMINAL_ID=t6)" || rc=$?
[[ "$rc" -eq 0 && "$(tasks_index_get hc1 launch)" == "ok" ]] \
  && pass "hc 인계 처리 확인 뒤 launch=ok" || fail "hc 처리 확인 뒤 ok 아님: rc=$rc launch=$(tasks_index_get hc1 launch) out=$out"
grep -q 'send' "$HCT/hc.log" && fail "hc send 호출됨" || pass "hc resolve 는 hc send 를 부르지 않는다"
# 세션 종료
tasks_index_upsert hc1 launch=unknown
make_hc_get_stub finished
rc=0; out="$(hc_resolve hc1 HC_TERMINAL_ID=t6)" || rc=$?
[[ "$(tasks_index_get hc1 launch)" == "failed" ]] \
  && pass "hc 세션 종료는 launch=failed" || fail "hc 종료 failed 아님: $(tasks_index_get hc1 launch)"
# 기록된 hc 인데 이 셸에서 hc 를 쓸 수 없음
tasks_index_upsert hc1 launch=unknown
make_hc_get_stub live-same
rc=0; out="$(hc_resolve hc1 HC_TERMINAL_ID=)" || rc=$?
[[ "$rc" -ne 0 && "$(tasks_index_get hc1 launch)" == "unknown" ]] \
  && pass "기록 hc + HC_TERMINAL_ID 없음 → unknown 유지" || fail "기록된 백엔드 무시: rc=$rc launch=$(tasks_index_get hc1 launch)"
[[ "$out" == *"herdr app 에서 기동했습니다"* && "$out" == *"--assume-ended"* ]] \
  && pass "hc 사용 불가 안내에 기동 환경과 --assume-ended 가 있다" || fail "기동 환경 안내 누락: $out"
# Review Focus 5 — launch-backend 없는 행(레거시)은 herdr 로 본다. hc 환경이어도 hc 를 부르지 않는다
tasks_index_upsert hc2 launch=unknown worktree-path=/tmp/wt checkout=yes
make_hc_get_stub live-same
rc=0; out="$(hc_resolve hc2 HC_TERMINAL_ID=t6)" || rc=$?
[[ "$rc" -ne 0 && "$(tasks_index_get hc2 launch)" == "unknown" ]] \
  && pass "레거시 행은 herdr 로 보고 unknown 유지" || fail "기록된 백엔드 무시: 레거시 행 rc=$rc launch=$(tasks_index_get hc2 launch)"
[[ "$out" == *"터미널 herdr 에서 기동했습니다"* && ! -s "$HCT/hc.log" ]] \
  && pass "레거시 행은 hc 를 부르지 않고 터미널 herdr 안내를 낸다" || fail "레거시 행 hc 조회: log=$(cat "$HCT/hc.log") out=$out"

# ---------------------------------------------------------------------------
# publish-queue-tab-close Task 8 — 지연 정리의 탭 닫기, 큐 요약 줄, rd publish 디스패치
#   가짜 herdr 는 TB 의 파일로 응답을 정하고 호출을 남긴다. 점유 대역 프로세스는 사례 끝에 반드시 정리한다.
# ---------------------------------------------------------------------------
TB="$TMP/tb"; mkdir -p "$TB/bin"
TB_REAL_LSOF="$(command -v lsof)"
TB_RULE="$(printf '─%.0s' $(seq 1 40))"
TB_B=$'\e[0m\e[38;2;136;136;136m'"$TB_RULE"$'\e[0m'   # 입력 상자 경계(2026-12-05 실측 모양)
tb_stub() {  # <agents-json-array 내용> <탭 이름> [탭 닫기 때 점유 대역 처리: 0 바로 죽임(기본) | <초> 그만큼 뒤 죽임 | keep 안 죽임]
  : > "$TB/calls.log"; : > "$TB/lsof.log"; rm -f "$TB/holder.pid" "$TB/bin/sleep" "$TB/sleep.log"
  printf '{"id":"cli:tab:get","result":{"tab":{"label":"%s","pane_count":1,"tab_id":"wX:t9"},"type":"tab_info"}}' "$2" > "$TB/tabget.out"
  printf '{"id":"cli:agent:list","result":{"agents":[%s]}}' "$1" > "$TB/list.out"
  printf '%s\n' "응답 끝" "" "$TB_B" "❯"$'\xc2\xa0' "$TB_B" "  상태 1" > "$TB/screen.out"
  printf '%s\n' "${3:-0}" > "$TB/kill.mode"
  cat > "$TB/bin/herdr" <<TBEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$TB/calls.log"
case "\$1 \$2" in
  "tab get") cat "$TB/tabget.out" ;;
  "agent list") cat "$TB/list.out" ;;
  "pane read") cat "$TB/screen.out" ;;
  "tab close")
    echo CLOSE >> "$TB/lsof.log"
    m="\$(cat "$TB/kill.mode")"
    if [[ -f "$TB/holder.pid" ]]; then
      case "\$m" in
        keep) ;;
        0) kill "\$(cat "$TB/holder.pid")" 2>/dev/null ;;
        *) hp="\$(cat "$TB/holder.pid")"; ( /bin/sleep "\$m"; [[ "\$(cat "$TB/holder.pid" 2>/dev/null)" != "\$hp" ]] || kill "\$hp" 2>/dev/null ) </dev/null >/dev/null 2>&1 & ;;  # pid 를 지금 잡아 뒤 사례의 대역을 죽이지 않음. 시험이 먼저 끝냈으면(holder.pid 가 없음) 보내지 않음
      esac
    fi
    exit 0 ;;
esac
TBEOF
  chmod +x "$TB/bin/herdr"
  # lsof 대역: 점유 확인(tasks_path_occupied)의 `-Fpn` 질의마다 한 줄 남기고 실제 lsof 를 부른다.
  #   가짜 tab close 가 남긴 CLOSE 뒤 줄 수가 탭을 닫은 뒤의 재확인 횟수다.
  cat > "$TB/bin/lsof" <<TBEOF
#!/usr/bin/env bash
[[ " \$* " == *" -Fpn "* ]] && echo call >> "$TB/lsof.log"
exec "$TB_REAL_LSOF" "\$@"
TBEOF
  chmod +x "$TB/bin/lsof"
}
tb_sleep_stub() {  # sleep 대역: 인자를 모두 남기고 0.5 만 바로 끝낸다(재확인 간격). 그 밖(herdr 호출 시간 상한의 0.05·0.2)은 실제로 쉰다.
  cat > "$TB/bin/sleep" <<TBEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$TB/sleep.log"
[[ "\$*" == 0.5 ]] && exit 0
exec /bin/sleep "\$@"
TBEOF
  chmod +x "$TB/bin/sleep"
}
tb_rechecks() { awk '/^CLOSE$/ { f = 1; next } f && /^call$/ { n++ } END { print n + 0 }' "$TB/lsof.log"; }
tb_holder() {  # <slug> — worktree 를 cwd 로 잡는 대역 프로세스(탭 셸 흉내)
  ( cd "$TMP/.worktrees/$1" && exec sleep 86400 ) & TB_PID=$!; RD_TEST_HOLD_PIDS="$RD_TEST_HOLD_PIDS $TB_PID"
  echo "$TB_PID" > "$TB/holder.pid"
  _cwd_wait "$TB_PID" "$TMP/.worktrees/$1" || fail "tb_holder 준비($1): 대역 프로세스의 CWD 가 20초 안에 worktree 로 잡히지 않음"
}
tb_holder_stop() { rm -f "$TB/holder.pid"; _hold_stop "${TB_PID:-}"; TB_PID=""; }
tb_run() { PATH="$TB/bin:$PATH" bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true; }
tb_idle_agent='{"pane_id":"p1","tab_id":"wX:t9","name":"n","agent_status":"idle"}'

# test_sweep_closes_ended_tab: 발행을 마친 작업 탭의 세션이 입력 대기(idle)이고 입력창이 비면 탭을 닫고 정리한다.
#   탭을 닫자 점유가 풀리므로 재확인은 1번에서 멈춘다.
_sw_mk tb1
tasks_index_upsert tb1 launch-backend=herdr launch-tab=wX:t9
tb_stub "$tb_idle_agent" tb1; tb_holder tb1
out="$(tb_run)"
tb_holder_stop
if _sw_all_gone tb1 && grep -qxF '탭 닫음: tb1' <<<"$out" && grep -q '^tab close' "$TB/calls.log" && [[ "$(tb_rechecks)" == 1 ]]; then
  pass "입력 대기 세션의 탭을 닫고 점유가 풀리면 재확인 1번에서 멈춰 정리한다"
else
  fail "대기 세션 탭 닫기 후 정리 실패 (재확인 $(tb_rechecks)번): $out"
fi
_sw_cleanup tb1

# test_sweep_keeps_live_tab: 세션이 작업 중이면 닫지 않고 보류, 사유에 탭 사정이 붙는다
_sw_mk tb2
tasks_index_upsert tb2 launch-backend=herdr launch-tab=wX:t9
tb_stub '{"pane_id":"p1","tab_id":"wX:t9","name":"n","agent_status":"working"}' tb2; tb_holder tb2
out="$(tb_run)"
tb_holder_stop
if _sw_all_kept tb2 && grep -E '^정리 보류: tb2 — ' <<<"$out" | grep -q '점유 — 세션이 .* 안에 있음 (탭: 세션이 작업 중)' \
   && ! grep -q '^tab close' "$TB/calls.log"; then
  pass "작업 중인 세션의 탭은 닫지 않고 보류 사유에 탭 사정을 덧붙인다"
else
  fail "작업 중 탭 보류 실패 (tab close 호출 $(grep -c '^tab close' "$TB/calls.log")회): $out"
fi
_sw_cleanup tb2

# 비점유 worktree 에서는 탭 닫기를 부르지 않는다(herdr 조회 자체가 없다)
_sw_mk tb3
tasks_index_upsert tb3 launch-backend=herdr launch-tab=wX:t9
tb_stub "" tb3
out="$(tb_run)"
if [[ -s "$TB/calls.log" ]]; then
  fail "비점유인데 herdr 호출: $(cat "$TB/calls.log") / $out"
elif ! _sw_all_gone tb3; then
  fail "비점유 worktree 정리 실패 (herdr 호출은 없음): $out"
else
  pass "비점유 worktree 는 herdr 를 호출하지 않고 정리한다"
fi
_sw_cleanup tb3

# test_sweep_waits_slow_exit: 탭을 닫은 뒤 점유가 4초 뒤에 풀려도(claude 종료가 늦음) 같은 실행에서 정리한다.
#   재확인이 예전처럼 4번(쉬는 시간 2초)이면 그 전에 끝나 보류된다. 실제로 약 4초 걸린다.
_sw_mk tb4
tasks_index_upsert tb4 launch-backend=herdr launch-tab=wX:t9
tb_stub "$tb_idle_agent" tb4 4; tb_holder tb4
out="$(tb_run)"
tb_holder_stop
if _sw_all_gone tb4 && grep -qxF '탭 닫음: tb4' <<<"$out"; then
  pass "탭을 닫은 뒤 4초 뒤에 풀리는 점유를 기다려 정리한다"
else
  fail "늦게 풀리는 점유 정리 실패 (재확인 $(tb_rechecks)번): $out"
fi
_sw_cleanup tb4

# test_sweep_hold_after_max_recheck: 탭을 닫아도 점유가 풀리지 않으면 0.5초 간격으로 정확히 10번 재확인한 뒤 보류한다.
#   sleep 대역이 0.5 를 바로 끝내 실제로 기다리지 않는다.
_sw_mk tb5
tasks_index_upsert tb5 launch-backend=herdr launch-tab=wX:t9
tb_stub "$tb_idle_agent" tb5 keep; tb_sleep_stub; tb_holder tb5
out="$(tb_run)"
tb_holder_stop
if grep -qxF '탭 닫음: tb5' <<<"$out" && grep -E '^정리 보류: tb5 — ' <<<"$out" | grep -q '점유 — 세션이 .* 안에 있음' \
   && [[ "$(tb_rechecks)" == 10 ]] && [[ "$(grep -cxF 0.5 "$TB/sleep.log")" == 10 ]] \
   && ! grep -vxE '0\.5|0\.05|0\.2' "$TB/sleep.log" >/dev/null; then
  pass "점유가 풀리지 않으면 0.5초 간격 10번 재확인 뒤 보류한다"
else
  fail "최대 재확인 보류 실패 (재확인 $(tb_rechecks)번, sleep 인자: $(sort "$TB/sleep.log" 2>/dev/null | uniq -c | tr '\n' ' ')): $out"
fi
_sw_cleanup tb5
rm -f "$TB/bin/sleep"

# test_sweep_close_tab_only: --close-tab-only <slug>(/fr do 마감의 close.sh)는 그 작업의 탭만 닫는다. 다른 작업은 세션이
#   입력 대기여도 탭을 조회·종료하지 않고 보류 사유를 붙인다(다음 rd task list 가 닫는다). 점유가 없는 다른 작업(tc3)은
#   탭 조회 없이 worktree·브랜치·색인 행을 정리한다.
_sw_mk tc1; _sw_mk tc2; _sw_mk tc3
tasks_index_upsert tc1 launch-backend=herdr launch-tab=wX:t9
tasks_index_upsert tc2 launch-backend=herdr launch-tab=wX:t8
tasks_index_upsert tc3 launch-backend=herdr launch-tab=wX:t7
tb_stub "$tb_idle_agent" tc1; tb_holder tc1
( cd "$TMP/.worktrees/tc2" && exec sleep 86400 ) & tc2_pid=$!; RD_TEST_HOLD_PIDS="$RD_TEST_HOLD_PIDS $tc2_pid"
_cwd_wait "$tc2_pid" "$TMP/.worktrees/tc2" || fail "tc2 준비: 대역 프로세스의 CWD 가 20초 안에 worktree 로 잡히지 않음"
out="$(PATH="$TB/bin:$PATH" bash "$SCRIPT_DIR/tasks_list.sh" --close-tab-only tc1 2>&1 || true)"
tb_holder_stop; _hold_stop "$tc2_pid"
if _sw_all_gone tc1 && grep -qxF '탭 닫음: tc1' <<<"$out" && _sw_all_kept tc2 \
   && grep -E '^정리 보류: tc2 — ' <<<"$out" | grep -qF '(탭: 다른 작업의 마감 정리라 닫지 않음)' \
   && _sw_all_gone tc3 \
   && [[ "$(grep -c '^tab close' "$TB/calls.log")" == 1 ]] && ! grep -qE 'wX:t[78]' "$TB/calls.log"; then
  pass "--close-tab-only 는 그 작업의 탭만 닫고 다른 작업의 대기 탭은 보류하며 점유 없는 다른 작업은 정리한다"
else
  fail "--close-tab-only 범위 실패 (호출: $(tr '\n' '|' < "$TB/calls.log")): $out"
fi
_sw_cleanup tc1; _sw_cleanup tc2; _sw_cleanup tc3

# ---------------------------------------------------------------------------
# herdr app(hc) 작업의 탭 닫기 (fr-do-session-backend-herdr-app V4). 가짜 hc 는 TB 의 파일로 응답하고 호출을 남긴다.
#   닫는 규칙은 터미널 herdr 와 같다: 세션의 기동 폴더 = 색인의 worktree-path, 입력 대기(idle·done), 입력창에 보내지 않은 글이 없음.
#   입력창은 hc attach --observe 가 내는 색이 든 화면으로 본다(흐린 추천 입력어는 쓰던 글이 아니다). 닫기는 그 터미널의 hc kill 이다.
# ---------------------------------------------------------------------------
th_paint() { printf '본문\r\n\033[0m\033[38;2;136;136;136m──────────\033[0m\r\n❯\302\240%b\r\n\033[0m\033[38;2;136;136;136m──────────\033[0m\r\n  87%% 174k/200k' "$1"; }
th_stub() {  # <slug> <status.state> [<세션의 cwd>(기본: 그 작업 worktree)] [<입력창의 글>(기본: 빈 입력)]
  local cwd="${3:-$TMP/.worktrees/$1}"
  : > "$TB/hc.log"; rm -f "$TB/holder.pid"
  printf '{"address":"t7","name":"%s","state":"live","status":{"app":"claude-code","state":"%s"},"status_ms":1,"cwd":"%s","turn":3}' "$1" "$2" "$cwd" > "$TB/hcget.out"
  th_paint "${4:-}" > "$TB/hcpaint.out"
  cat > "$TB/bin/hc" <<THEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$TB/hc.log"
case "\$1" in
  get)    cat "$TB/hcget.out" ;;
  attach) cat "$TB/hcpaint.out"; exec /bin/sleep 30 ;;
  kill)   [[ -f "$TB/holder.pid" ]] && kill "\$(cat "$TB/holder.pid")" 2>/dev/null; echo '{"state":"finished"}' ;;
esac
exit 0
THEOF
  chmod +x "$TB/bin/hc"
}
th_kept() {  # <slug> <기대 사유> <설명> — 닫지 않고 보류하며 hc kill 을 부르지 않는다
  if _sw_all_kept "$1" && grep -E "^정리 보류: $1 — " <<<"$out" | grep -qF "(탭: $2)" && ! grep -q '^kill ' "$TB/hc.log"; then
    pass "$3"
  else
    fail "$3 — 실패 (hc 호출: $(tr '\n' '|' < "$TB/hc.log")): $out"
  fi
}

# 입력 대기 세션이고 입력창에 흐린 추천 입력어만 있다: 그 세션의 터미널을 hc kill 로 끝낸 뒤 정리한다.
_sw_mk th1
tasks_index_upsert th1 launch-backend=hc launch=ok
th_stub th1 idle "" '\033[2m추천 입력어\033[0m'; tb_holder th1
out="$(tb_run)"
tb_holder_stop
if _sw_all_gone th1 && grep -qxF '탭 닫음: th1' <<<"$out" && [[ "$(grep -c '^kill t7 ' "$TB/hc.log")" == 1 ]]; then
  pass "hc 작업: 입력 대기이고 입력창이 빈(추천 입력어만 있는) 세션은 hc kill 로 끝낸 뒤 정리한다"
else
  fail "hc 대기 세션 닫기 실패 (hc 호출: $(tr '\n' '|' < "$TB/hc.log")): $out"
fi
_sw_cleanup th1

_sw_mk th2
tasks_index_upsert th2 launch-backend=hc launch=ok
th_stub th2 working; tb_holder th2
out="$(tb_run)"; tb_holder_stop
th_kept th2 "세션이 작업 중" "hc 작업: 작업 중인 세션은 끝내지 않고 보류한다"
_sw_cleanup th2

_sw_mk th3
tasks_index_upsert th3 launch-backend=hc launch=ok
th_stub th3 blocked; tb_holder th3
out="$(tb_run)"; tb_holder_stop
th_kept th3 "세션이 승인·질문 창을 띄움" "hc 작업: 승인·질문 창이 뜬 세션은 끝내지 않고 보류한다"
_sw_cleanup th3

# 같은 이름의 세션이 다른 폴더에서 돈다(다른 저장소의 같은 slug). 이 작업의 세션이 아니므로 끝내지 않는다.
_sw_mk th4
tasks_index_upsert th4 launch-backend=hc launch=ok
th_stub th4 idle "$TMP/other-repo"; tb_holder th4
out="$(tb_run)"; tb_holder_stop
th_kept th4 "같은 이름의 다른 작업 세션임" "hc 작업: 기동 폴더가 다른 같은 이름의 세션은 끝내지 않는다"
_sw_cleanup th4

# 입력창에 보내지 않은 글이 있다. 끝내지 않는다.
_sw_mk th5
tasks_index_upsert th5 launch-backend=hc launch=ok
th_stub th5 idle "" '쓰던 글'; tb_holder th5
out="$(tb_run)"; tb_holder_stop
th_kept th5 "입력창에 보내지 않은 글이 있음" "hc 작업: 입력창에 쓰던 글이 있으면 끝내지 않는다"
_sw_cleanup th5
rm -f "$TB/bin/hc"

# test_list_shows_queue_summary: 요청 1 + done 1 + 슬롯 없음 → 「요청 1 · 허가 없음」, 요청이 없으면 줄이 없다
out="$(bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
[[ "$out" != *"발행 큐:"* ]] && pass "큐 디렉터리가 없으면 요약 줄을 내지 않는다" || fail "큐 없는데 요약 줄: $out"
_qd="$(git -C "$TMP" rev-parse --path-format=absolute --git-common-dir)/rd-workflow/publish-queue"
mkdir -p "$_qd"
printf 'state=done\n' > "$_qd/q-done.req"
out="$(bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
[[ "$out" != *"발행 큐:"* ]] && pass "done 만 있으면 요약 줄을 내지 않는다" || fail "done 만인데 요약 줄: $out"
printf 'state=requested\n' > "$_qd/q-req.req"
out="$(bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
grep -qxF '발행 큐: 요청 1 · 허가 없음' <<<"$out" && pass "요청 1·done 1·슬롯 없음 → 요청 1 · 허가 없음" || fail "큐 요약: $out"
printf 'state=user-approval\n' > "$_qd/q-ua.req"; printf 'q-ua\n' > "$_qd/ACTIVE"
out="$(bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
grep -qxF '발행 큐: 요청 2 · 허가 q-ua' <<<"$out" && pass "user-approval 도 세고 허가 슬롯 slug 를 보인다" || fail "큐 요약 2: $out"
rm -rf "$_qd"

# test_rd_publish_dispatch: rd publish <하위 명령> 이 publish_queue.sh 와 같은 결과·종료 코드를 낸다
_d_rc=0; _d_rd="$(cd "$TMP" && bash rd-workflow/scripts/rd publish status 2>&1)" || _d_rc=$?
_d_pqrc=0; _d_pq="$(cd "$TMP" && bash rd-workflow/scripts/lifecycle/publish_queue.sh status 2>&1)" || _d_pqrc=$?
[[ "$_d_rd" == "$_d_pq" && "$_d_rc" == "$_d_pqrc" && "$_d_rd" != *"알 수 없는 명령"* && "$_d_rd" != *"사용법: bash rd-workflow/scripts/rd task"* ]] \
  && pass "rd publish status 가 publish_queue.sh status 와 같다" || fail "rd publish 디스패치: rd=[$_d_rd]/$_d_rc pq=[$_d_pq]/$_d_pqrc"
_d_rc=0; ( cd "$TMP" && bash rd-workflow/scripts/rd publish no-such-sub >/dev/null 2>&1 ) || _d_rc=$?
_d_pqrc=0; ( cd "$TMP" && bash rd-workflow/scripts/lifecycle/publish_queue.sh no-such-sub >/dev/null 2>&1 ) || _d_pqrc=$?
[[ "$_d_rc" == "$_d_pqrc" ]] && pass "rd publish 는 하위 명령의 종료 코드를 그대로 돌려준다" || fail "종료 코드 불일치: rd=$_d_rc pq=$_d_pqrc"
rm -rf "$(git -C "$TMP" rev-parse --path-format=absolute --git-common-dir)/rd-workflow/publish-queue"

# ---------------------------------------------------------------------------
# PR 검토 중 표 (change spec D7·AC4b) — 가짜 gh 를 PATH 앞에 두고 mktemp fixture 안에서만 돈다.
# ---------------------------------------------------------------------------
GH_DIR="$(mktemp -d)" || { echo "test_tasks_list.sh: 가짜 gh 디렉터리 생성 실패" >&2; exit 1; }
GH_DIR="$(cd "$GH_DIR" && pwd -P)"
cat > "$GH_DIR/gh" <<'GH_EOF'
#!/usr/bin/env bash
# 가짜 gh — `gh pr view <url> --json ...` 에만 답한다. 호출마다 calls.log 에 한 줄을 남긴다.
printf '%s\n' "$*" >> "$(dirname "$0")/calls.log"
url="$3"
case "$url" in
  *slow*) sleep 120 ;;
  */merged) printf '{"state":"MERGED","mergeCommit":{"oid":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},"reviewDecision":"","headRefOid":"bbbb","commits":[{}],"latestReviews":[]}\n' ;;
  */open)   printf '{"state":"OPEN","mergeCommit":null,"reviewDecision":"","headRefOid":"bbbb","commits":[{}],"latestReviews":[]}\n' ;;
  */gone) printf '{"state":"CLOSED","mergeCommit":null,"reviewDecision":"","headRefOid":"bbbb","commits":[{}],"latestReviews":[]}\n' ;;
  */changes) printf '{"state":"OPEN","mergeCommit":null,"reviewDecision":"CHANGES_REQUESTED","headRefOid":"bbbb","commits":[{}],"latestReviews":[]}\n' ;;
esac
GH_EOF
chmod +x "$GH_DIR/gh"
_PR_OLD_PATH="$PATH"
_pr_mk() {  # <slug> — 팀 submodule gitlink 1개(sub/m)를 바꾼 fr 브랜치 + worktree, Status PR 검토 중
  git -C "$TMP" branch "fr/$1" main
  git -C "$TMP" worktree add -q "$TMP/.worktrees/$1" "fr/$1"
  git -C "$TMP/.worktrees/$1" update-index --add --cacheinfo "160000,1111111111111111111111111111111111111111,sub/m"
  git -C "$TMP/.worktrees/$1" commit -q -m "$1 gitlink"
  tasks_index_upsert "$1" fr-branch="fr/$1" worktree-path="$TMP/.worktrees/$1" checkout=yes launch=ok
  ( cd "$TMP/.worktrees/$1" && bash rd-workflow/scripts/rd task set-status "PR 검토 중" --force >/dev/null )
}
_pr_cleanup() { _sw_cleanup "$1"; }

# t_list_pr_review_rows: MERGED·OPEN·pushed·manual 네 줄과 행동 줄
# manual 판정은 rd pr open 과 같게 반영 대상 기준점(tp_target_base)과 fr tip 에 커밋된 workflow.json 으로 한다 —
# 그래서 manual 설정을 커밋한 뒤 작업 worktree 의 파일만 기본값({})으로 바꿔 둔다(worktree 파일을 읽으면 manual 줄이 빠짐).
# 기록 마지막 줄(sub/c)은 개행 없이 쓰고 브랜치 이름에 역슬래시(\c)를 넣는다 — 마지막 줄 유실과 %b 해석(\c 뒤 출력 끊김)을 잡는다.
# 호출부 회귀(spec D2-2): 기본 브랜치가 sub/other(manual)를 바꾼 커밋을 fr/prr 가 병합한다. manual 줄 기준이 반영 대상
# 기준점(merge-base)이면 sub/other 는 이 작업의 대상이 아니므로 표에 없다. base-commit 기준으로 남으면 sub/other 줄이 생긴다.
# main 은 기본 체크아웃의 작업 트리를 건드리지 않게 plumbing 으로 옮기고, prr 를 치운 뒤 되돌린다.
_pr_mk prr
_prr="$TMP/.worktrees/prr"
mkdir -p "$_prr/rd-workflow-workspace/.lifecycle" "$_prr/rd-workflow/config"
printf '{"team_publish":{"submodules":{"sub/m":{"mode":"manual"},"sub/other":{"mode":"manual"}}}}\n' > "$_prr/rd-workflow/config/workflow.json"
awk -F= -v b="$(git -C "$TMP" rev-parse main)" '$1=="base-commit"{print "base-commit=" b; f=1; next} {print} END{if(!f) print "base-commit=" b}' \
  "$_prr/rd-workflow-workspace/.lifecycle/task-state" > "$_prr/ts.tmp" && mv "$_prr/ts.tmp" "$_prr/rd-workflow-workspace/.lifecycle/task-state"
git -C "$_prr" add -f rd-workflow/config/workflow.json rd-workflow-workspace/.lifecycle/task-state
git -C "$_prr" commit -q -m "prr 설정·base-commit"
_pr_main_old="$(git -C "$TMP" rev-parse main)"
_pr_idx="$TMP/.main-other.idx"
GIT_INDEX_FILE="$_pr_idx" git -C "$TMP" read-tree main
GIT_INDEX_FILE="$_pr_idx" git -C "$TMP" update-index --add --cacheinfo "160000,2222222222222222222222222222222222222222,sub/other"
_pr_main_new="$(git -C "$TMP" commit-tree "$(GIT_INDEX_FILE="$_pr_idx" git -C "$TMP" write-tree)" -p main -m "main: sub/other 변경")"
rm -f "$_pr_idx"
git -C "$TMP" update-ref refs/heads/main "$_pr_main_new" "$_pr_main_old"
git -C "$_prr" merge -q --no-edit main >/dev/null || fail "prr 준비: main 병합 실패"
printf '{}\n' > "$_prr/rd-workflow/config/workflow.json"
{ printf 'path\trepo\tbranch\tbase\turl\thead-oid\tstate\tmerged-oid\tcommits\nsub/a\tr\tbr\tmain\thttps://example.test/x/1/merged\tbbbb\topen\t\t\nsub/b\tr\tbr\tmain\thttps://example.test/x/2/open\tbbbb\topen\t\t\nsub/d\tr\tbr\tmain\thttps://example.test/x/5/closed\tbbbb\tclosed\t\t\nsub/e\tr\tbr\tmain\thttps://example.test/x/8/changes\tbbbb\topen\t\t\n'
  printf '%s' 'sub/c	r	br\cX	main	-	bbbb	pushed	bbbb	'; } > "$_prr/rd-workflow-workspace/.lifecycle/team-prs.tsv"
: > "$GH_DIR/calls.log"
out="$(PATH="$GH_DIR:$_PR_OLD_PATH" bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
_pr_ok=1
for needle in "sub/a" "merge 됨" "sub/b" "검토 대기" "sub/c" "push 완료" 'br\cX 에 push 했습니다' "sub/m" "반영하지 않음" \
              "→ merge 됨: cd '$TMP/.worktrees/prr' && bash rd-workflow/scripts/rd pr check --apply" \
              "→ 닫힌 PR 입니다: cd '$TMP/.worktrees/prr' && bash rd-workflow/scripts/rd pr check" \
              "→ 수정 요청: (의견 없음) / 반영하려면 cd '$TMP/.worktrees/prr' && bash rd-workflow/scripts/rd task set-status \"구현 중\" --task 'prr'"; do
  [[ "$out" == *"$needle"* ]] || { _pr_ok=0; fail "PR 검토 중 표에 '$needle' 없음: $out"; }
done
[[ "$_pr_ok" == 1 ]] && pass "PR 검토 중 표가 MERGED·OPEN·pushed·manual 줄과 행동 줄을 보인다"
[[ "$out" != *"sub/other"* ]] && pass "main 에서 병합해 온 submodule(sub/other)은 manual 줄에 없다(반영 대상 기준점)" \
  || fail "PR 검토 중 표에 main 에서 온 sub/other 줄이 있음: $out"
[[ "$(wc -l < "$GH_DIR/calls.log" | tr -d ' ')" == 3 ]] \
  && pass "gh 는 기록 state=open 줄에서만 부른다(3회)" || fail "gh 호출 수: $(cat "$GH_DIR/calls.log")"

# t_list_gh_timeout: gh 가 멈춰도 상한 안에 끝나고 조회 실패로 보이며 목록은 끝까지 간다
printf 'path\trepo\tbranch\tbase\turl\thead-oid\tstate\tmerged-oid\tcommits\nsub/a\tr\tbr\tmain\thttps://example.test/x/3/slow\tbbbb\topen\t\t\n' \
  > "$TMP/.worktrees/prr/rd-workflow-workspace/.lifecycle/team-prs.tsv"
_t0=$SECONDS
out="$(PATH="$GH_DIR:$_PR_OLD_PATH" RD_PR_CHECK_TIMEOUT=1 bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
_el=$((SECONDS - _t0))
# 상한(1초)이 듣지 않으면 가짜 gh 가 120초를 멈춥니다. 그래서 경과를 가짜 gh 수명과 비교합니다(U5 방식).
# 고정 상한(종전 10초)은 쓰지 않습니다 — 병렬 self_test 부하에서 목록 시간이 10초를 넘어 FAIL 한 적이 있습니다(2026-11-19).
if [[ "$_el" -lt 120 && "$out" == *"조회 실패"* && "$out" == *"시간 초과"* ]]; then
  pass "gh 시간 초과: ${_el}초 만에 끝나고 조회 실패로 표시한다"
else
  fail "gh 시간 초과 처리: ${_el}초 / $out"
fi
# t_list_merged_target_fail: PR 은 merge 됐지만 반영 대상 판정에 실패하면(대상 범위에 탭 경로) --apply 를 안내하지 않는다.
# 없으면 새는 실수: 조회가 「merge 됨 → rd pr check --apply」를 안내하고, 사용자가 실행하면 대상 판정에서 rc 2 로 멈춥니다.
git -C "$_prr" update-index --add --cacheinfo "160000,3333333333333333333333333333333333333333,$(printf 'z\tother')"
git -C "$_prr" commit -q -m "탭 경로 gitlink"
printf 'path\trepo\tbranch\tbase\turl\thead-oid\tstate\tmerged-oid\tcommits\nsub/a\tr\tbr\tmain\thttps://example.test/x/1/merged\tbbbb\topen\t\t\n' \
  > "$_prr/rd-workflow-workspace/.lifecycle/team-prs.tsv"
out="$(PATH="$GH_DIR:$_PR_OLD_PATH" bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
if [[ "$out" == *"대상 판정 실패"* && "$out" == *"→ merge 됨: 아래 대상 판정 실패를 먼저 해결해야 rd pr check --apply 가 진행됩니다"* \
      && "$out" != *"&& bash rd-workflow/scripts/rd pr check --apply"* ]]; then
  pass "merge 된 PR 과 대상 판정 실패가 함께 있으면 --apply 실행을 안내하지 않는다"
else
  fail "merge 됨 + 대상 판정 실패 행동 줄: $out"
fi
# 같은 작업에서 rd pr check(조회)도 같은 안내를 냅니다(두 조회는 따로 구현돼 있습니다).
out="$(cd "$_prr" && PATH="$GH_DIR:$_PR_OLD_PATH" bash rd-workflow/scripts/rd pr check 2>&1 || true)"
if [[ "$out" == *"대상 판정 실패"* && "$out" == *"$(printf 'merge 됨\t아래 대상 판정 실패를 먼저 해결해야 rd pr check --apply 가 진행됩니다')"* \
      && "$out" != *"&& bash rd-workflow/scripts/rd pr check --apply"* ]]; then
  pass "rd pr check 도 merge 된 PR 과 대상 판정 실패가 함께 있으면 --apply 실행을 안내하지 않는다"
else
  fail "rd pr check 의 merge 됨 + 대상 판정 실패 행동 줄: $out"
fi
# t_list_merged_base_fail: 반영 대상 기준점(seal 마커 review-base)을 쓸 수 없으면 두 조회가 원인·복구를 보이고 --apply 를 안내하지 않는다.
# 없으면 새는 실수: 기준점 오류를 버리고 대상 판정을 건너뛰어 merge 된 PR 행이 --apply 를 안내하고, 실행하면 rc 2 로 멈춥니다.
mkdir -p "$_prr/rd-workflow-workspace/.lifecycle/review-seals"
printf 'schema=1\nsession-id=probe\nreview-base=4444444444444444444444444444444444444444\nreview-head=%s\nhead=%s\n' \
  "$(git -C "$_prr" rev-parse HEAD)" "$(git -C "$_prr" rev-parse HEAD)" > "$_prr/rd-workflow-workspace/.lifecycle/review-seals/probe.seal"
awk -F= '$1=="review-session"{print "review-session=probe"; f=1; next} {print} END{if(!f) print "review-session=probe"}' \
  "$_prr/rd-workflow-workspace/.lifecycle/task-state" > "$_prr/ts.tmp" && mv "$_prr/ts.tmp" "$_prr/rd-workflow-workspace/.lifecycle/task-state"
git -C "$_prr" add -f rd-workflow-workspace/.lifecycle/review-seals/probe.seal rd-workflow-workspace/.lifecycle/task-state
git -C "$_prr" commit -q -m "기준점이 커밋이 아닌 seal 마커"
out="$(PATH="$GH_DIR:$_PR_OLD_PATH" bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
if [[ "$out" == *"대상 판정 실패"*"리뷰 기준점 4444444 를 쓸 수 없습니다"*"복구: tip 의 조상 중"* \
      && "$out" == *"→ merge 됨: 아래 대상 판정 실패를 먼저 해결해야 rd pr check --apply 가 진행됩니다"* \
      && "$out" != *"&& bash rd-workflow/scripts/rd pr check --apply"* ]]; then
  pass "기준점을 쓸 수 없으면 rd task list 가 원인·복구를 보이고 --apply 실행을 안내하지 않는다"
else
  fail "기준점 실패의 rd task list 행동 줄: $out"
fi
out="$(cd "$_prr" && PATH="$GH_DIR:$_PR_OLD_PATH" bash rd-workflow/scripts/rd pr check 2>&1 || true)"
if [[ "$out" == *"대상 판정 실패"*"리뷰 기준점 4444444 를 쓸 수 없습니다"*"복구: tip 의 조상 중"* \
      && "$out" == *"$(printf 'merge 됨\t아래 대상 판정 실패를 먼저 해결해야 rd pr check --apply 가 진행됩니다')"* \
      && "$out" != *"&& bash rd-workflow/scripts/rd pr check --apply"* ]]; then
  pass "기준점을 쓸 수 없으면 rd pr check 가 원인·복구를 보이고 --apply 실행을 안내하지 않는다"
else
  fail "기준점 실패의 rd pr check 행동 줄: $out"
fi
_pr_cleanup prr
git -C "$TMP" update-ref refs/heads/main "$_pr_main_old"

# t_list_no_pr_review: PR 검토 중 작업이 없으면 표도 gh 호출도 없다
# (구현 중인 prn 에 open 기록이 남아 있어도 Status 가 다르면 조회하지 않는다)
_pr_mk prn
( cd "$TMP/.worktrees/prn" && bash rd-workflow/scripts/rd task set-status "구현 중" --force >/dev/null 2>&1 )
mkdir -p "$TMP/.worktrees/prn/rd-workflow-workspace/.lifecycle"
printf 'path\trepo\tbranch\tbase\turl\thead-oid\tstate\tmerged-oid\tcommits\nsub/a\tr\tbr\tmain\thttps://example.test/x/4/open\tbbbb\topen\t\t\n' \
  > "$TMP/.worktrees/prn/rd-workflow-workspace/.lifecycle/team-prs.tsv"
: > "$GH_DIR/calls.log"
out="$(PATH="$GH_DIR:$_PR_OLD_PATH" bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
if [[ "$out" != *"조회 실패"* && "$out" != *"검토 대기"* && ! -s "$GH_DIR/calls.log" ]]; then
  pass "PR 검토 중 작업이 없으면 표도 gh 호출도 없다"
else
  fail "PR 검토 중 없는데 표·호출: $out / $(cat "$GH_DIR/calls.log")"
fi
_pr_cleanup prn

# t_list_direct_gh_timeout: 직접 설치 PR(색인 pr-head == fr 끝, pr-url)의 gh 조회도 상한 안에 끝나고 조회 실패로 보인다.
# 없으면 새는 실수: _tl_pr_info 를 고치다 tp_gh 를 gh 로 바꾸거나 상한을 빠뜨리면 gh 가 늦은 만큼 rd task list 가 멈춥니다.
# 팀 overlay 경로(t_list_gh_timeout)와 조회 함수가 달라 따로 봅니다. 상한 판정은 t_list_gh_timeout 과 같이 가짜 gh 수명(120초)과 비교합니다.
_pr_mk dpt
( cd "$TMP/.worktrees/dpt" && bash rd-workflow/scripts/rd task set-status "대기 중" --force >/dev/null 2>&1 )
tasks_index_upsert dpt pr-mode=direct pr-head="$(git -C "$TMP" rev-parse fr/dpt)" pr-url=https://example.test/x/13/slow
_t0=$SECONDS
out="$(PATH="$GH_DIR:$_PR_OLD_PATH" RD_PR_CHECK_TIMEOUT=1 bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
_el=$((SECONDS - _t0))
if [[ "$_el" -lt 120 && "$(grep -F 'dpt' <<<"$out" | head -1)" == *"PR 검토 중"* \
      && "$out" == *"→ PR 상태 조회 실패 — bash rd-workflow/scripts/rd pr check --task dpt"* ]]; then
  pass "직접 설치 PR 의 gh 시간 초과: ${_el}초 만에 끝나고 조회 실패로 표시한다"
else
  fail "직접 설치 PR 의 gh 시간 초과 처리: ${_el}초 / $out"
fi
_pr_cleanup dpt

# t_list_nofr_pr_review: fr 브랜치 없이 기본 체크아웃에서 한 작업(fr-branch=null)이 PR 검토 중이면 색인이 비어도 표에 나온다.
# 없으면 새는 실수: no-fr 작업은 색인에 없어 표가 비고, 빈 색인이면 「진행 중인 작업이 없습니다」 로 끝나 열린 PR 을 놓칩니다.
# 기준점은 rd pr open 과 같이 tip(기본 체크아웃 HEAD)의 task-state base-commit 으로 정하므로 그 커밋을 만들고 끝나면 되돌린다.
_tasks_shared_dir_fill || :
_nf_idx="$_TASKS_SD_VAL/tasks.local"
[[ -f "$_nf_idx" ]] && mv "$_nf_idx" "$_nf_idx.nofr-bak"
_nf_old="$(git -C "$TMP" rev-parse HEAD)"
_nf_ts="$TMP/rd-workflow-workspace/.lifecycle/task-state"
_nf_ts_had=0; [[ -f "$_nf_ts" ]] && { _nf_ts_had=1; cp "$_nf_ts" "$TMP/.nf-ts.bak"; }
git -C "$TMP" update-index --add --cacheinfo "160000,1111111111111111111111111111111111111111,sub/m"
git -C "$TMP" commit -q -m "nofr gitlink"
printf 'schema=1\nshort-title=nfx\nstatus=PR 검토 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nreview-session=null\nbase-commit=%s\n' "$_nf_old" > "$_nf_ts"
git -C "$TMP" add -f "$_nf_ts"
git -C "$TMP" commit -q -m "nofr task-state"
printf 'path\trepo\tbranch\tbase\turl\thead-oid\tstate\tmerged-oid\tcommits\nsub/m\tr\tbr\tmain\thttps://example.test/x/6/open\tbbbb\topen\t\t\nsub/n\tr\tbr\tmain\thttps://example.test/x/7/changes\tbbbb\topen\t\t\nsub/o\tr\tbr\tmain\thttps://example.test/x/9/merged\tbbbb\topen\t\t\nsub/p\tr\tbr\tmain\thttps://example.test/x/10/merged\tbbbb\tmerged\tbbbb\t\nsub/q\tr\tbr\tmain\thttps://example.test/x/11/closed\tbbbb\tclosed\t\t\nsub/r\tr\tbr\tmain\thttps://example.test/x/12/gone\tbbbb\topen\t\t\n' \
  > "$TMP/rd-workflow-workspace/.lifecycle/team-prs.tsv"
: > "$GH_DIR/calls.log"
out="$(PATH="$GH_DIR:$_PR_OLD_PATH" bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
if [[ "$out" == *"PR 검토 중"* && "$out" == *"nfx"*"sub/m"*"https://example.test/x/6/open"*"검토 대기"* \
      && "$out" != *"진행 중인 작업이 없습니다"* && "$out" != *"대상 판정 실패"* ]]; then
  pass "no-fr 작업의 열린 PR 이 색인이 비어도 PR 검토 중 표에 나오고 빈 목록 문구가 없다"
else
  fail "no-fr PR 검토 중 표: $out"
fi
# t_list_nofr_no_state_cmd: 기본 체크아웃 작업 줄은 fr 작업 줄과 같은 다음 행동을 기본 체크아웃 경로에서 안내하고,
# set-status 에는 --task 를 붙이지 않는다(change spec D7·AC9). 기록이 merge 반영됨(state=merged)·기록상 닫힘(closed)인 줄도 같다.
# 없으면 새는 실수: 대상 제약 문구가 남거나 다음 행동 명령이 빠지면, 고를 수 있게 된 작업의 PR 을 사용자가 손으로 옮겨야 합니다.
_nf_c="cd '$TMP' && bash rd-workflow/scripts/rd"
_nf_line="$(grep -F 'nfx' <<<"$out" || true)"
_nf_n="$(grep -F 'sub/n' <<<"$out" || true)"; _nf_o="$(grep -F 'sub/o' <<<"$out" || true)"; _nf_p="$(grep -F 'sub/p' <<<"$out" || true)"
_nf_q="$(grep -F 'sub/q' <<<"$out" || true)"; _nf_r="$(grep -F 'sub/r' <<<"$out" || true)"
if [[ "$_nf_n" == *"→ 수정 요청: (의견 없음) / 반영하려면 ${_nf_c} task set-status \"구현 중\"" && "$_nf_n" != *"--task"* \
      && "$_nf_o" == *"→ merge 됨: ${_nf_c} pr check --apply" \
      && "$_nf_p" == *"merge 반영됨"*"→ 모든 PR 이 반영되면 rd pr check --apply 가 Status 를 옮깁니다" \
      && "$_nf_q" == *"https://example.test/x/11/closed"*"→ 닫힌 PR 입니다: ${_nf_c} pr check" \
      && "$_nf_r" == *"https://example.test/x/12/gone"*"→ PR 이 merge 없이 닫혔습니다: ${_nf_c} pr check" \
      && "$_nf_line" != *"후속 FR nofr-task-target-resolution"* && "$_nf_line" != *"대상으로 고르지 못할 수 있습니다"* ]]; then
  pass "기본 체크아웃 작업 줄은 fr 작업과 같은 다음 행동을 기본 체크아웃 경로에서 안내하고 set-status 에 --task 가 없다"
else
  fail "no-fr 행동 줄: $_nf_line"
fi
# 수정 요청 줄의 명령(「반영하려면 」 뒤)을 그대로 뽑아 아래 실행 단언에 쓴다.
_nf_cmd="${_nf_n#*반영하려면 }"; _nf_cmd="${_nf_cmd%"${_nf_cmd##*[![:space:]]}"}"
# t_list_nofr_target_fail: 기본 체크아웃 작업의 반영 대상 기준점을 정할 수 없으면(base-commit=null, seal 마커 없음) merge 줄은
# --apply 실행 명령 없이 대상 판정 실패를 먼저 해결하라고 안내하고, 대상 판정 실패 줄은 복구를 기본 체크아웃에서 하라고 경로를 보인다.
# 없으면 새는 실수: 공통 실패 분기가 --apply 를 다음 행동으로 지목하고, 다른 worktree 에서 본 사용자가 set-base 를 엉뚱한 task-state 에 씁니다.
awk -F= '$1=="base-commit"{print "base-commit=null"; next} {print}' "$_nf_ts" > "$TMP/.nf-ts.tmp" && mv "$TMP/.nf-ts.tmp" "$_nf_ts"
git -C "$TMP" add -f "$_nf_ts"; git -C "$TMP" commit -q -m "nofr base-commit null"
out="$(PATH="$GH_DIR:$_PR_OLD_PATH" bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
_nf_o="$(grep -F 'sub/o' <<<"$out" || true)"; _nf_f="$(grep -F '대상 판정 실패' <<<"$out" | grep -F 'nfx' || true)"
if [[ "$_nf_o" == *"→ merge 됨: 아래 대상 판정 실패를 먼저 해결해야 rd pr check --apply 가 진행됩니다"* \
      && "$_nf_o" != *"&& bash rd-workflow/scripts/rd pr check --apply"* && "$_nf_o" != *"후속 FR nofr-task-target-resolution"* \
      && "$_nf_f" == *"복구 명령은 기본 체크아웃에서 실행합니다: cd '$TMP' &&"* ]]; then
  pass "기본 체크아웃 작업의 대상 판정 실패는 merge 줄에 실행 명령을 내지 않고, 실패 줄에 복구 위치를 보인다"
else
  fail "no-fr 대상 판정 실패: $_nf_o / $_nf_f"
fi
# t_list_nofr_cmd_run: 수정 요청 줄의 명령을 그대로 실행하면 기본 체크아웃 작업의 Status 가 구현 중이 되고, 목록 뒤에 그 작업이 끝나
# (대기 중) 색인에 진행 중 작업이 있으면 같은 명령이 아무것도 바꾸지 않고 멈춘다(AC9). rd 를 두 번 부른다(1~2초).
# 없으면 새는 실수: 안내 명령이 기본 체크아웃 작업을 고르지 못하거나, 끝난 뒤 다시 실행했을 때 색인의 다른 작업 Status 를 바꿉니다.
_nf_rc=0; ( bash -c "$_nf_cmd" ) >/dev/null 2>&1 || _nf_rc=$?
_nf_st1="$(awk -F= '$1=="status"{sub(/^[^=]+=/,""); print; exit}' "$_nf_ts")"
if [[ "$_nf_cmd" == "${_nf_c} task set-status \"구현 중\"" && "$_nf_rc" == 0 && "$_nf_st1" == "구현 중" ]]; then
  pass "수정 요청 줄의 명령을 그대로 실행하면 기본 체크아웃 작업의 Status 가 구현 중이 된다"
else
  fail "no-fr 안내 명령 실행: cmd=[$_nf_cmd] rc=$_nf_rc status=$_nf_st1"
fi
awk -F= '$1=="status"{print "status=대기 중"; next} {print}' "$_nf_ts" > "$TMP/.nf-ts.tmp" && mv "$TMP/.nf-ts.tmp" "$_nf_ts"
# _pr_mk 는 sub/m gitlink 커밋을 만드는데 기본 체크아웃 HEAD 가 이미 같은 gitlink 를 담아 빈 커밋이 되므로 직접 만든다.
git -C "$TMP" branch fr/nfo HEAD
git -C "$TMP" worktree add -q "$TMP/.worktrees/nfo" fr/nfo
tasks_index_upsert nfo fr-branch=fr/nfo worktree-path="$TMP/.worktrees/nfo" checkout=yes launch=ok
printf 'schema=1\nshort-title=nfo\nstatus=PR 검토 중\nfr-branch=fr/nfo\nworktree-path=%s\nsource-fr=-\nreview-session=null\nbase-commit=null\n' \
  "$TMP/.worktrees/nfo" > "$TMP/.worktrees/nfo/rd-workflow-workspace/.lifecycle/task-state"
_nf_snap() { cat "$_nf_ts" "$TMP/CURRENT_TASK.md" "$TMP/.worktrees/nfo/rd-workflow-workspace/.lifecycle/task-state" "$TMP/.worktrees/nfo/CURRENT_TASK.md" 2>&1; }
_nf_before="$(_nf_snap)"
_nf_rc=0; ( bash -c "$_nf_cmd" ) >/dev/null 2>&1 || _nf_rc=$?
if [[ "$_nf_rc" != 0 && "$(_nf_snap)" == "$_nf_before" && "$_nf_before" == *"status=PR 검토 중"* ]]; then
  pass "기본 체크아웃 작업이 끝난 뒤 같은 명령은 색인의 진행 중 작업을 고르지 않고 아무것도 바꾸지 않고 멈춘다"
else
  fail "no-fr 끝난 뒤 안내 명령: rc=$_nf_rc / $(diff <(printf '%s\n' "$_nf_before") <(_nf_snap))"
fi
_pr_cleanup nfo
# t_list_nofr_not_pr_review: 기본 체크아웃 작업이 PR 검토 중이 아니면(열린 기록이 남아 있어도) 그 작업 줄도 gh 호출도 없다(AC3).
# 없으면 새는 실수: Status 조건이 빠지면 수정하러 구현 중으로 돌아간 작업의 PR 을 목록이 계속 조회·표시합니다.
awk -F= '$1=="status"{print "status=구현 중"; next} {print}' "$_nf_ts" > "$TMP/.nf-ts.tmp" && mv "$TMP/.nf-ts.tmp" "$_nf_ts"
: > "$GH_DIR/calls.log"
out="$(PATH="$GH_DIR:$_PR_OLD_PATH" bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
if [[ "$out" != *"nfx"* && ! -s "$GH_DIR/calls.log" ]]; then
  pass "기본 체크아웃 작업이 PR 검토 중이 아니면 그 줄도 gh 호출도 없다"
else
  fail "no-fr 구현 중인데 줄·호출: $out / $(cat "$GH_DIR/calls.log")"
fi
rm -f "$TMP/rd-workflow-workspace/.lifecycle/team-prs.tsv"
git -C "$TMP" reset -q --hard "$_nf_old"
if [[ "$_nf_ts_had" == 1 ]]; then mv "$TMP/.nf-ts.bak" "$_nf_ts"; else rm -f "$_nf_ts"; fi
[[ -f "$_nf_idx.nofr-bak" ]] && mv "$_nf_idx.nofr-bak" "$_nf_idx"
trash "$GH_DIR" 2>/dev/null || rm -rf "$GH_DIR"

# test_issue_claims_report: 끊긴 선점 점검 블록 (issue-queue-take, 변경 spec 3.7)
#   issue_queue.sh 는 RD_ISSUE_QUEUE 로 주입한 가짜다. 장부는 RD_ISSUE_LEDGER 로 지정한다.
_IQ="$(mktemp -d)" || { echo "test_tasks_list.sh: 대역 issue_queue 디렉터리 생성 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
printf '#!/usr/bin/env bash\necho "$*" >> "%s/calls.log"\ncat "%s/out.txt" 2>/dev/null\nexit "$(cat "%s/rc.txt" 2>/dev/null || echo 0)"\n' "$_IQ" "$_IQ" "$_IQ" > "$_IQ/fake_iq.sh"
export RD_ISSUE_QUEUE="$_IQ/fake_iq.sh" RD_ISSUE_LEDGER="$_IQ/ledger.tsv"

# no_ledger_no_call: 장부가 없으면 아무것도 내지 않고 issue_queue.sh 를 실행하지 않는다
rm -f "$RD_ISSUE_LEDGER" "$_IQ/calls.log"
out="$(bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
if [[ "$out" != *"끊긴 선점"* && ! -e "$_IQ/calls.log" ]]; then
  pass "장부가 없으면 끊긴 선점을 내지 않고 issue_queue.sh 를 부르지 않는다"
else
  fail "no_ledger_no_call: 호출 $(cat "$_IQ/calls.log" 2>/dev/null | wc -l)회 / $out"
fi

# stale_lines_shown: 풀기 명령이 있는 줄만 머리줄 건수에 센다. 판정 불가 줄은 명령 없이 나온다
printf 'o/r\t1\thttps://h/o/r/issues/1\t-\t2026-01-01T00:00:00Z\n' > "$RD_ISSUE_LEDGER"
printf 'https://h/o/r/issues/1\t연결 FR 없음\tbash rd-workflow/scripts/issue_queue.sh release o/r 1\nhttps://h/o/r/issues/2\t판정 불가\t-\nhttps://h/o/r/issues/3\tFR dropped\tbash rd-workflow/scripts/issue_queue.sh release o/r 3\n' > "$_IQ/out.txt"
: > "$_IQ/calls.log"
out="$(bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
if grep -qxF '끊긴 선점 2건 — 풀지 사용자에게 한 줄로 물은 뒤 아래 명령으로 풉니다:' <<<"$out" \
   && grep -qxF '  https://h/o/r/issues/1 — 연결 FR 없음 · bash rd-workflow/scripts/issue_queue.sh release o/r 1' <<<"$out" \
   && grep -qxF '  https://h/o/r/issues/3 — FR dropped · bash rd-workflow/scripts/issue_queue.sh release o/r 3' <<<"$out" \
   && grep -qxF '  https://h/o/r/issues/2 — 판정 불가 · 기본 브랜치를 확인한 뒤 다시 보십시오' <<<"$out" \
   && [[ "$(grep -c '^stale$' "$_IQ/calls.log")" == 1 ]]; then
  pass "끊긴 선점 줄을 형식대로 내고 판정 불가 줄은 명령 없이 머리줄 건수에서 뺀다"
else
  fail "stale_lines_shown: $out"
fi

# undecided_only_header: 판정 불가 줄만 있으면 "0건 … 명령으로 풉니다" 대신 확인 필요 머리줄을 낸다
printf 'https://h/o/r/issues/2\t판정 불가\t-\n' > "$_IQ/out.txt"
out="$(bash "$SCRIPT_DIR/tasks_list.sh" 2>&1 || true)"
if grep -qxF '끊긴 선점 확인 필요 — 판정하지 못한 선점이 있습니다:' <<<"$out" && [[ "$out" != *"명령으로 풉니다"* ]]; then
  pass "판정 불가 줄만 있으면 풀기 안내 대신 확인 필요 머리줄을 낸다"
else
  fail "undecided_only_header: $out"
fi

# stale_failure_warns: stale 이 실패하면 경고 한 줄만 내고 rd task list 종료 코드는 그대로다
printf '1\n' > "$_IQ/rc.txt"; : > "$_IQ/out.txt"
_f_rc=0; out="$(bash "$SCRIPT_DIR/tasks_list.sh" 2>&1)" || _f_rc=$?
rm -f "$RD_ISSUE_LEDGER"
_b_rc=0; bash "$SCRIPT_DIR/tasks_list.sh" >/dev/null 2>&1 || _b_rc=$?
if [[ "$_f_rc" == "$_b_rc" && "$(grep -c '끊긴 선점 점검 실패' <<<"$out")" == 1 ]]; then
  pass "stale 실패는 경고 한 줄만 내고 종료 코드를 바꾸지 않는다"
else
  fail "stale_failure_warns: rc=$_f_rc 기준 rc=$_b_rc / $out"
fi
unset RD_ISSUE_QUEUE RD_ISSUE_LEDGER
rm -rf "$_IQ"

printf 'tasks_list: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
