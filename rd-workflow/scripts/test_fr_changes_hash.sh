#!/usr/bin/env bash
# test_fr_changes_hash.sh — rd_fr_changes_hash(한정 해시)와 rd_seal_verify 의 fr-changes-hash 판정(spec D1·D2)을 검증한다.
# 케이스마다 새 임시 저장소를 만든다. bash 3.2 호환.
set -uo pipefail

# 실제 herdr 호출 차단·바깥 저장소 상속 차단 (lifecycle/test_archive_worktree.sh 와 같은 이유)
export HERDR_ENV=
export HC_TERMINAL_ID=
export ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE=
export RD_CHILD_SESSION=1
unset project_root TASK_STATE_PATH

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUARD="$SCRIPT_DIR/hooks/_guard_common.sh"
PASS=0; FAIL=0
pass() { PASS=$((PASS+1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL+1)); echo "  FAIL: $1" >&2; }
assert_eq() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (기대=[$2] 실제=[$3])"; fi; }
assert_ne() { if [[ "$2" != "$3" ]]; then pass "$1"; else fail "$1 (두 값이 같음: [$2])"; fi; }

# 임시 저장소는 모두 TROOT 아래에 만든다. mk_repo 는 `R="$(mk_repo)"` 처럼 서브셸에서 불리므로
# 그 안에서 정리 목록에 추가해도 부모 셸에 전달되지 않는다 — 부모가 만든 상위 디렉터리 하나를 지운다.
TROOT="$(mktemp -d)" || { echo "mktemp 실패" >&2; exit 1; }
trap 'rm -rf "$TROOT"' EXIT

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

# mk_repo — main(a.txt 5행·b.txt·CURRENT_TASK.md) + fr/x(a.txt 1행 수정). 마지막에 fr/x 체크아웃. stdout: 경로
mk_repo() {
  local d
  d="$(mktemp -d "$TROOT/repo.XXXXXX")" || { echo "mktemp 실패" >&2; exit 1; }
  git -C "$d" init -q -b main
  printf '1\n2\n3\n4\n5\n' > "$d/a.txt"; echo b > "$d/b.txt"; echo task > "$d/CURRENT_TASK.md"
  git -C "$d" add -A; git -C "$d" commit -qm seed
  git -C "$d" checkout -q -b fr/x
  printf 'one\n2\n3\n4\n5\n' > "$d/a.txt"
  git -C "$d" commit -qam "fr: a.txt"
  printf '%s' "$d"
}
g() { git -C "$R" "$@" >/dev/null 2>&1; }

# fh <commit> [기본 쪽] — 한정 해시 (실패 시 빈 출력과 rc)
fh() {
  ( project_root="$R"; export project_root; cd "$R"
    source "$GUARD" || exit 99
    rd_fr_changes_hash "$@" ) 2>/dev/null
}

# verify_msg <target> <fr> — rd_seal_verify commit 모드. 통과 'OK', 실패 'KIND|MSG'
verify_msg() {
  ( project_root="$R"; export project_root; cd "$R"
    export TASK_STATE_PATH="$R/rd-workflow-workspace/.lifecycle/task-state"
    source "$GUARD" || exit 99
    if rd_seal_verify commit "$@"; then printf 'OK'; else printf '%s|%s' "$RD_SEAL_FAIL_KIND" "$RD_SEAL_FAIL_MSG"; fi ) 2>/dev/null
}

# verify_msg_err <target> <fr> — verify_msg 와 같고, stderr 를 "$TROOT/vm.err" 에 남깁니다(경고 줄 수 확인용).
verify_msg_err() {
  ( project_root="$R"; export project_root; cd "$R"
    export TASK_STATE_PATH="$R/rd-workflow-workspace/.lifecycle/task-state"
    source "$GUARD" 2>/dev/null || exit 99
    if rd_seal_verify commit "$@"; then printf 'OK'; else printf '%s|%s' "$RD_SEAL_FAIL_KIND" "$RD_SEAL_FAIL_MSG"; fi ) 2>"$TROOT/vm.err"
}
# ph <commit> — 전체 보호 트리 해시
ph() {
  ( project_root="$R"; export project_root; cd "$R"
    source "$GUARD" || exit 99
    rd_protected_tree_hash "$@" ) 2>/dev/null
}
late_warn_count() { grep -c '기록 경로로 넣기 전 목록' "$1" 2>/dev/null || true; }
add_defect() { mkdir -p "$R/rd-workflow-workspace/reports/workflow-defects"; printf '결함 보고\n' > "$R/rd-workflow-workspace/reports/workflow-defects/r.md"; g add -A; g commit -qm "결함 보고"; }

echo "--- T1: 한정 해시 단위 ---"
R="$(mk_repo)"; H0="$(fh fr/x)"
[[ -n "$H0" ]] || { fail "T1 준비: 기준 해시 계산 실패"; H0=""; }

# T1a: main 의 무관한 변경을 fr 이 병합해도 동일
g checkout -q main; echo c > "$R/c.txt"; g add -A; g commit -qm "main: c.txt"
g checkout -q fr/x; g merge -q --no-edit main
assert_eq "T1a: main 무관 병합 뒤 해시 동일" "$H0" "$(fh fr/x)"

# T1b: fr 이 a.txt 를 다시 고침
R="$(mk_repo)"; H0="$(fh fr/x)"
printf 'one\n2\nTHREE\n4\n5\n' > "$R/a.txt"; g commit -qam "fr: a.txt again"
assert_ne "T1b: 리뷰 경로 내용 변경 → 해시 상이" "$H0" "$(fh fr/x)"

# T1e: main 이 a.txt 의 다른 줄을 고치고 fr 이 자동 병합
R="$(mk_repo)"; H0="$(fh fr/x)"
g checkout -q main; printf '1\n2\n3\n4\nfive\n' > "$R/a.txt"; g commit -qam "main: a.txt line5"
g checkout -q fr/x; g merge -q --no-edit main
assert_ne "T1e: main 이 fr 경로를 바꿔 자동 병합 → 해시 상이" "$H0" "$(fh fr/x)"

# T1c: fr 이 d.txt 추가
R="$(mk_repo)"; H0="$(fh fr/x)"
echo d > "$R/d.txt"; g add -A; g commit -qm "fr: d.txt"
assert_ne "T1c: 새 경로 추가 → 해시 상이" "$H0" "$(fh fr/x)"

# T1d: fr 이 seal 뒤 b.txt 삭제
R="$(mk_repo)"; H0="$(fh fr/x)"
g rm -q b.txt; g commit -qm "fr: rm b.txt"
assert_ne "T1d: 삭제 → 해시 상이" "$H0" "$(fh fr/x)"

# T1f: 기록 경로만 바뀜
R="$(mk_repo)"; H0="$(fh fr/x)"
echo more >> "$R/CURRENT_TASK.md"; g commit -qam "fr: record"
assert_eq "T1f: 기록 경로만 변경 → 해시 동일" "$H0" "$(fh fr/x)"

# T1g: main 이 fr 을 --no-ff 로 병합한 뒤 M^1 을 기본 쪽으로 주면 동일, 인자 없으면 상이
R="$(mk_repo)"; H0="$(fh fr/x)"
g checkout -q main; g merge -q --no-ff -m "merge fr" fr/x
M1="$(git -C "$R" rev-parse 'main^1')"
assert_eq "T1g: 병합 뒤 M^1 기준 해시 동일" "$H0" "$(fh fr/x "$M1")"
assert_ne "T1g: 병합 뒤 인자 없이 부르면 해시 상이(목록 빔)" "$H0" "$(fh fr/x)"

# T1h: 기본 브랜치가 모호하면(main·master 둘 다, config·origin/HEAD 없음) 실패
R="$(mk_repo)"; g branch master main
out="$(fh fr/x)"; rc=$?
if [[ "$rc" != "0" && -z "$out" ]]; then pass "T1h: 기본 브랜치 모호 → 해시 실패"; else fail "T1h: 기본 브랜치 모호인데 해시가 성공함 (rc=${rc} out=[$out])"; fi

# T1i: submodule 이 ignore=all 이어도 seal 뒤 gitlink 이동을 잡는다 (diff-tree --ignore-submodules=none)
R="$(mk_repo)"
printf '[submodule "s"]\n\tpath = s\n\turl = ../sub\n\tignore = all\n' > "$R/.gitmodules"
g update-index --add --cacheinfo "160000,1111111111111111111111111111111111111111,s"
g add .gitmodules; g commit -qm "fr: sub"
H0s="$(fh fr/x)"
g update-index --cacheinfo "160000,2222222222222222222222222222222222222222,s"; g commit -qm "fr: sub 이동"
H1s="$(fh fr/x)"
if [[ -n "$H0s" && -n "$H1s" && "$H0s" != "$H1s" ]]; then pass "T1i: ignore=all submodule 의 gitlink 이동 → 해시 상이"
else fail "T1i: ignore=all submodule 의 gitlink 이동을 놓침 (H0=[$H0s] H1=[$H1s])"; fi

echo "--- T5: 마커 판정 ---"
SID="20261104_000000_diff-review"
# mk_marker <extra 줄들> — fr/x tip 에 task-state·마커를 커밋. tree-hash 는 일부러 틀린 값.
mk_marker() {
  local mode="${MARK_MODE:-fr}" frb="${MARK_FR:-fr/x}"
  mkdir -p "$R/rd-workflow-workspace/.lifecycle/review-seals"
  printf 'schema=1\nshort-title=x\nstatus=아카이브 보류\nfr-branch=%s\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=%s\n' \
    "$frb" "$SID" > "$R/rd-workflow-workspace/.lifecycle/task-state"
  {
    printf 'schema=1\nsession-id=%s\nreview-type=diff-review\n' "$SID"
    printf 'tree-hash=%s\n' "${MARK_TREE:-0000000000000000000000000000000000000000}"
    [[ $# -gt 0 ]] && printf '%s\n' "$@"
    printf 'head=%s\nbranch-mode=%s\nfr-branch=%s\nrd-version=9.9.9\nverified=yes\nsealed-at=2026-11-04-1200\n' \
      "$(git -C "$R" rev-parse HEAD)" "$mode" "$( [[ "$mode" == no-fr ]] && echo null || echo "$frb" )"
  } > "$R/rd-workflow-workspace/.lifecycle/review-seals/${SID}.seal"
  g add -A; g commit -qm "record seal"
}

R="$(mk_repo)"; H0="$(fh fr/x)"
mk_marker "fr-changes-hash=${H0}"
g checkout -q main; echo c > "$R/c.txt"; g add -A; g commit -qm "main: c.txt"
g checkout -q fr/x; g merge -q --no-edit main
assert_eq "T5a: 한정 마커 + main 무관 병합 → 통과" "OK" "$(verify_msg fr/x fr/x)"

R="$(mk_repo)"
mk_marker "fr-changes-hash=XYZ"
r="$(verify_msg fr/x fr/x)"
assert_eq "T5b: fr-changes-hash 형식 오류 → malformed" "malformed" "${r%%|*}"
case "$r" in *"fr-changes-hash 형식"*) pass "T5b: 형식 오류 사유 안내" ;; *) fail "T5b: 형식 오류 사유 없음 [$r]" ;; esac

R="$(mk_repo)"
mk_marker "fr-changes-hash="
r="$(verify_msg fr/x fr/x)"
case "$r" in "malformed|"*"fr-changes-hash 형식"*) pass "T5d: 빈 fr-changes-hash → malformed" ;; *) fail "T5d: 빈 fr-changes-hash 가 malformed 가 아님 [$r]" ;; esac

R="$(mk_repo)"
MARK_MODE=no-fr MARK_FR=null mk_marker "fr-changes-hash=${H0}"
r="$(verify_msg HEAD null)"
assert_eq "T5c: no-fr 마커에 fr-changes-hash → malformed" "malformed" "${r%%|*}"
case "$r" in *"no-fr 마커에"*) pass "T5c: no-fr 사유 안내" ;; *) fail "T5c: no-fr 사유 없음 [$r]" ;; esac

echo "--- T6: 결함 보고 폴더가 기록 경로가 되기 전 목록으로 만든 마커 (publish-auto-defect-record spec D9) ---"
# 없으면 새는 실수: 템플릿 갱신 전에 봉인한 작업이 발행에서 「리뷰 대상 불일치」 로 막히거나(호환 대조 누락),
# 호환 대조가 실제 코드 변경까지 통과시키거나, 경고가 나오지 않거나 두 번 나옵니다.
R="$(mk_repo)"; add_defect
HN="$(fh fr/x)"; HO="$(RD_RECORD_PATHS_BEFORE_LATE=1 fh fr/x)"
assert_ne "T6 준비: 옛·새 목록 한정 해시가 다름(사례가 옛 목록 경로를 탐)" "$HN" "$HO"
mk_marker "fr-changes-hash=${HO}"
assert_eq "T6a: 옛 목록 한정 해시 마커 → 통과" "OK" "$(verify_msg_err fr/x fr/x)"
assert_eq "T6a: 경고 한 줄" "1" "$(late_warn_count "$TROOT/vm.err")"
echo "seal 뒤 변경" >> "$R/b.txt"; g commit -qam "fr: b.txt"
r="$(verify_msg_err fr/x fr/x)"
assert_eq "T6c: 옛 목록 마커 뒤 보호 경로 변경 → hash-mismatch" "hash-mismatch" "${r%%|*}"

R="$(mk_repo)"; add_defect
mk_marker "fr-changes-hash=$(fh fr/x)"
assert_eq "T6b: 새 목록 한정 해시 마커 → 통과" "OK" "$(verify_msg_err fr/x fr/x)"
assert_eq "T6b: 경고 없음" "0" "$(late_warn_count "$TROOT/vm.err")"

# T7: 전체 해시(no-fr) 마커 → 발행 재대조까지. 재대조는 rd_seal_verify 가 남긴 승인 해시로 부르고 경고를 다시 내지 않습니다.
R="$(mk_repo)"; g checkout -q main; add_defect
PN="$(ph HEAD)"; PO="$(RD_RECORD_PATHS_BEFORE_LATE=1 ph HEAD)"
assert_ne "T7 준비: 옛·새 목록 전체 해시가 다름" "$PN" "$PO"
MARK_MODE=no-fr MARK_FR=null MARK_TREE="$PO" mk_marker
t7="$( ( project_root="$R"; export project_root; cd "$R"
  export TASK_STATE_PATH="$R/rd-workflow-workspace/.lifecycle/task-state"
  source "$GUARD" 2>/dev/null || exit 99
  rd_seal_verify commit HEAD null 2>"$TROOT/t7v.err" || { echo "verify-fail:$RD_SEAL_FAIL_KIND"; exit 0; }
  archive_publish_rebind_check "$RD_SEAL_TREE_HASH" "$(git rev-parse HEAD)" 2>"$TROOT/t7r.err"; echo "rebind=$?" ) )"
assert_eq "T7a: 옛 목록 전체 해시 마커 → 검증 통과 뒤 재대조 rc 0" "rebind=0" "$t7"
assert_eq "T7a: 검증에서 경고 한 줄" "1" "$(late_warn_count "$TROOT/t7v.err")"
assert_eq "T7a: 재대조에서 경고 없음" "0" "$(late_warn_count "$TROOT/t7r.err")"
echo "changed" > "$R/a.txt"; g commit -qam "보호 파일 변경"
r="$(verify_msg_err HEAD null)"
assert_eq "T7b: 옛 목록 전체 해시 마커 뒤 보호 파일 변경 → hash-mismatch" "hash-mismatch" "${r%%|*}"

echo "--- T8: seal 뒤 바뀐 보호 경로 안내 (FR seal-scope-excludes-handoff-docs) ---"
# 없으면 새는 실수: 발행 거부가 무엇이 바뀌었는지 보이지 않거나(경로 누락), seal 전에 fr 이 바꾼 경로·기록 경로·
# 기본 브랜치 병합으로 들어온 경로까지 「seal 뒤 바뀜」 으로 보여 사용자가 재리뷰 필요 여부를 잘못 판단합니다.
R="$(mk_repo)"; SH="$(git -C "$R" rev-parse HEAD)"; mk_marker "fr-changes-hash=$(fh fr/x)"
g checkout -q main; echo c > "$R/c.txt"; g add -A; g commit -qm "main: c.txt"
g checkout -q fr/x; g merge -q --no-edit main
mkdir -p "$R/rd-workflow-workspace/handoff"; echo "결과" > "$R/rd-workflow-workspace/handoff/d.md"
echo more >> "$R/CURRENT_TASK.md"; g add -A; g commit -qm "fr: 인계 문서·기록"
assert_eq "T8a: 인계 문서만 바뀌어도 막고 보호 경로 문구로 알림" \
  "hash-mismatch|리뷰 대상 불일치 — 종결 후 보호 경로가 변경되었습니다. 재리뷰 후 seal 을 다시 실행하세요" "$(verify_msg fr/x fr/x)"
g checkout -q main
t8="$( ( project_root="$R"; export project_root; cd "$R"
  export TASK_STATE_PATH="$R/rd-workflow-workspace/.lifecycle/task-state"
  source "$GUARD" 2>/dev/null || exit 99
  archive_review_precheck 0 "" x "$TROOT/t8-audit.log" fr/x; echo "rc=$?" >&2 ) 2>&1 )"
assert_eq "T8b: archive 가 막음" "rc=1" "$(printf '%s\n' "$t8" | grep '^rc=')"
assert_eq "T8c: 바뀐 보호 경로는 인계 문서 하나만" \
  "archive:   seal 뒤 바뀐 보호 경로 (1개, seal 때 커밋 ${SH:0:12} 기준):"$'\n'"archive:     rd-workflow-workspace/handoff/d.md" \
  "$(printf '%s\n' "$t8" | grep -e '^archive:   seal 뒤' -e '^archive:     ')"

echo ""
echo "PASS=${PASS} FAIL=${FAIL}"
[[ "$FAIL" -eq 0 ]]
