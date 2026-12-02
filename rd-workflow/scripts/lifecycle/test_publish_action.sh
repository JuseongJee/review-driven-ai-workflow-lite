#!/usr/bin/env bash
# test_publish_action.sh — publish_queue.sh 의 다음 행동 사실 수집(_pq_action_facts·_pq_path_blocked)과
# 「rd-publish-action 을 쓸 수 없음」 배선(_pq_next_action 의 판정 불가 문구)을 시험한다.
# 문구 결정 자체는 바이너리 쪽 시험이 맡는다. 임시 저장소에서만 돈다.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_SYSTEM=/dev/null
PASS=0; FAIL=0; SKIP=0
fail() { FAIL=$((FAIL+1)); printf '  FAIL: %s\n' "$1" >&2; }
pass() { PASS=$((PASS+1)); printf '  PASS: %s\n' "$1"; }

TMP="$(mktemp -d)" || { echo "test_publish_action.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
[[ -n "$TMP" && -d "$TMP" ]] || { echo "test_publish_action.sh: 임시 디렉터리 검증 실패" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
T0=$SECONDS
PQ="$SCRIPT_DIR/publish_queue.sh"

# 바이너리를 쓸 수 있는 환경인지 판정한다(Task 4 Step 3 와 같은 조각). RD_CORE_PLATFORM 은 바꾸지 않는다.
source "$SCRIPT_DIR/../_rd_core_common.sh"
CORE_TEST_PLATFORM="$RD_CORE_PLATFORM"
CORE_OK=0
if rd_core_run publish-action 1 check >/dev/null 2>&1; then
  CORE_OK=1
elif [[ "$CORE_TEST_PLATFORM" == darwin-arm64 ]]; then
  fail "지원 환경(darwin-arm64)인데 rd-publish-action check 실패"
  CORE_OK=1
fi

ck() {  # ck <설명> <rc 0 이면 통과>
  local desc="$1"; shift
  if "$@"; then pass "$desc"; else fail "$desc"; fi
}
has() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }
# 이 파일은 사례를 파일로 받지 않으므로 env-skip 표식은 stderr 로 그대로 낸다.
core_text() {  # core_text <단언 설명>
  [[ "$CORE_OK" -eq 1 ]] && return 0
  printf 'env-skip: test_publish_action %s — rd-publish-action 을 쓸 수 없는 환경(%s)\n' "$1" "$CORE_TEST_PLATFORM" >&2
  SKIP=$((SKIP+1))
  return 1
}

REPO="$TMP/repo"
git init -q -b master "$REPO"
git -C "$REPO" config user.name rd-test
git -C "$REPO" config user.email rd-test@example.invalid
mkdir -p "$REPO/rd-workflow-workspace/.lifecycle"
printf 'fr-branch=fr/x\nshort-title=base\n' >"$REPO/rd-workflow-workspace/.lifecycle/task-state"
printf 'x\n' >"$REPO/README"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m init
HEAD0="$(git -C "$REPO" rev-parse HEAD)"

# fn <식>: 저장소 안에서 publish_queue.sh 를 source 해 식을 실행한다.
fn() { ( cd "$REPO" && project_root="$REPO" bash -c 'source "$1"; shift; eval "$@"' _ "$PQ" "$@" ); }

# ---- A1: _pq_path_blocked
P="$TMP/p"; mkdir -p "$P/d" "$P/e"
: >"$P/f"; ln -s "$TMP/none" "$P/l"; : >"$P/d/.DS_Store"
for n in f l d; do fn "_pq_path_blocked '$P/$n'"; ck "A1 _pq_path_blocked $n 는 막음(rc 0)" test $? -eq 0; done
for n in e n; do fn "_pq_path_blocked '$P/$n'"; ck "A1 _pq_path_blocked $n 는 안 막음(rc 1)" test $? -eq 1; done

# ---- A2: 요청 fr-branch 가 HEAD 면 요청 커밋의 task-state 에서 읽음
fn "pq_set a2 state=partial fr-branch=HEAD head=$HEAD0 worktree='$TMP/none'"
out="$(fn "_pq_action_facts a2 partial")"
ck "A2 detached 요청의 fr_branch 는 요청 커밋 task-state 에서 읽음" has "$out" '"fr_branch":"fr/x"'

# ---- A3: worktree 있음 → 없음
git -C "$REPO" worktree add -q "$TMP/w3" -b fr/a3 >/dev/null 2>&1
printf 'fr-branch=fr/a3\nshort-title=a3\n' >"$TMP/w3/rd-workflow-workspace/.lifecycle/task-state"
fn "pq_set a3 state=partial worktree='$TMP/w3' fr-branch=fr/a3"
out="$(fn "_pq_action_facts a3 partial")"
ck "A3 worktree 있음: wt_gone false" has "$out" '"wt_gone":false'
ck "A3 worktree 있음: wt_title a3" has "$out" '"wt_title":"a3"'
ck "A3 worktree 있음: wt_branch fr/a3" has "$out" '"wt_branch":"fr/a3"'
rm -rf "$TMP/w3"
out="$(fn "_pq_action_facts a3 partial")"
ck "A3 worktree 없음: wt_gone true" has "$out" '"wt_gone":true'
ck "A3 worktree 없음: wt_title null" has "$out" '"wt_title":null'
ck "A3 worktree 없음: wt_branch null" has "$out" '"wt_branch":null'
ck "A3 worktree 없음: main_checkout null" has "$out" '"main_checkout":null'
fn 'set -o pipefail; _pq_action_facts a3 partial | cat >/dev/null; exit "${PIPESTATUS[0]}"'
ck "A3 _pq_action_facts 는 pipefail 아래서 rc 0" test $? -eq 0
if core_text "A3 worktree 없음 문구"; then
  out="$(fn 'set -o pipefail; _pq_next_action a3 partial')"
  ck "A3 worktree 없음 문구" test "$out" = "worktree 없음 — rd publish recover a3 로 판정"
fi

# ---- A4: detached worktree
git -C "$REPO" worktree prune
git -C "$REPO" worktree add -q "$TMP/w3" fr/a3 >/dev/null 2>&1
git -C "$TMP/w3" checkout -q --detach
out="$(fn "_pq_action_facts a3 partial")"
ck "A4 detached worktree 의 wt_branch 는 HEAD" has "$out" '"wt_branch":"HEAD"'

# ---- W1~W5: 바이너리를 쓸 수 없는 배선 (바이너리가 없어도 돌므로 플랫폼 건너뛰기 없음)
cp -R "$SCRIPT_DIR/.." "$TMP/scripts"
rm -f "$TMP"/scripts/rd-core-bin/rd-publish-action-*
fn "pq_set w1 state=granted worktree='$TMP/w3' fr-branch=fr/a3"

# W1
out="$(cd "$REPO" && project_root="$REPO" bash "$TMP/scripts/lifecycle/publish_queue.sh" status w1 2>&1)"; rc=$?
ck "W1 status rc 0" test "$rc" -eq 0
ck "W1 바이너리 없음 문구" has "$out" '→ 다음 행동 판정 불가 — rd-publish-action 바이너리가 없습니다'

# W2
printf 'fr-branch=fr/a3\nshort-title=w1\n' >"$TMP/w3/rd-workflow-workspace/.lifecycle/task-state"
out="$(cd "$TMP/w3" && env -u project_root bash "$TMP/scripts/lifecycle/publish_queue.sh" wait --timeout 5 2>&1)"; rc=$?
ck "W2 wait rc 0" test "$rc" -eq 0
ck "W2 wait 허가됨 문구" has "$out" '허가됨: w1 — 다음 행동 판정 불가 — '

# W3
fn "pq_set w3r state=done"
out="$(cd "$REPO" && project_root="$REPO" bash "$TMP/scripts/lifecycle/publish_queue.sh" watch --timeout 3 2>&1)"; rc=$?
ck "W3 watch rc 0" test "$rc" -eq 0
cnt="$(printf '%s\n' "$out" | grep -cF '발행 결과 w3r: 성공 → 다음 행동 판정 불가 — ')"
ck "W3 watch 결과 줄이 한 번" test "$cnt" -eq 1
out="$(cd "$REPO" && project_root="$REPO" bash "$TMP/scripts/lifecycle/publish_queue.sh" watch --timeout 1 2>&1)"; rc=$?
ck "W3 둘째 watch rc 4" test "$rc" -eq 4
ck "W3 둘째 watch 에 w3r 없음" test "$(printf '%s' "$out" | grep -c w3r)" -eq 0

# W4: 비정상 종료(134) 대역
cp -R "$SCRIPT_DIR/.." "$TMP/scripts2"
plat="$(/bin/bash -c 'source "$1"; printf %s "$RD_CORE_PLATFORM"' _ "$TMP/scripts2/_rd_core_common.sh")"
mkdir -p "$TMP/scripts2/rd-core-bin"
STUB="$TMP/scripts2/rd-core-bin/rd-publish-action-$plat"
cat >"$STUB" <<SEOF
#!/bin/sh
printf 'x\n' >>"$TMP/w4.calls"
if [ ! -f "$TMP/w4.mark" ]; then
  : >"$TMP/w4.mark"
  printf '임시 결과'
  printf '실패\037' >&2; printf '0\037사유\n' >&2
  exit 134
fi
printf '둘째 결과'
printf '둘째 사유\n' >&2
exit 0
SEOF
chmod +x "$STUB"
out="$(cd "$REPO" && project_root="$REPO" bash "$TMP/scripts2/lifecycle/publish_queue.sh" status w1 2>&1)"
want="→ 다음 행동 판정 불가 — rd-publish-action next 가 비정상 종료했습니다 (종료 코드 134): 실패"$'\037'"0"$'\037'"사유"
ck "W4 비정상 종료 문구와 사유" has "$out" "$want"
ck "W4 실패한 실행의 stdout 을 내지 않음" test "$(printf '%s' "$out" | grep -c '임시 결과')" -eq 0
ck "W4 다시 부르지 않음(둘째 없음)" test "$(printf '%s' "$out" | grep -c '둘째')" -eq 0
ck "W4 바이너리 호출은 한 번" test "$(wc -l <"$TMP/w4.calls" | tr -d ' ')" -eq 1

# W5: 헬퍼 없음
cp -R "$SCRIPT_DIR/.." "$TMP/scripts3"
rm -f "$TMP/scripts3/_rd_core_common.sh"
out="$(cd "$REPO" && project_root="$REPO" bash "$TMP/scripts3/lifecycle/publish_queue.sh" status w1 2>"$TMP/w5.err")"
ck "W5 헬퍼 없음 문구" has "$out" '다음 행동 판정 불가 — rd-core 셸 헬퍼가 없습니다'
ck "W5 stderr 비어 있음" test ! -s "$TMP/w5.err"

printf 'publish_action: PASS=%d FAIL=%d SKIP=%d (%ds)\n' "$PASS" "$FAIL" "$SKIP" "$((SECONDS-T0))"
[[ "$FAIL" -eq 0 ]] && echo "ALL PASS"
[[ "$FAIL" -eq 0 ]]
