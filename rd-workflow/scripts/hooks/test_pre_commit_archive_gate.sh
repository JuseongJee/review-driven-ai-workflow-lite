#!/bin/bash
# test_pre_commit_archive_gate.sh — pre_commit_archive_gate.sh Source FR 해석·enforcement 격리 검증
# macOS /bin/bash 3.2 호환. fixture 패턴: test_implementation_gate.sh 준용.
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS_DIR="$(cd "$HOOK_DIR/.." && pwd)"
source "$SCRIPTS_DIR/_rd_core_common.sh"
if [[ "$RD_CORE_PLATFORM" != darwin-arm64 ]]; then
  echo "env-skip: test_pre_commit_archive_gate.sh — rd-core 바이너리가 없는 플랫폼(${RD_CORE_PLATFORM})" >&2
  exit 0
fi
HOOK_SOURCE="$HOOK_DIR/pre_commit_archive_gate.sh"
GUARD_COMMON="$HOOK_DIR/_guard_common.sh"
STATE_COMMON="$SCRIPTS_DIR/_state_common.sh"
PASS=0
FAIL=0

_current_fixture=""
cleanup_fixture() {
  if [[ -n "$_current_fixture" && -d "$_current_fixture" ]]; then
    rm -rf "$_current_fixture"
    _current_fixture=""
  fi
}

# 이 테스트는 **실제 차단 hook** 을 부르고, hook 은 자기 위치에서 project_root 를 도출해
# 운영 감사 로그(`rd-workflow-workspace/.lifecycle/guard-block-audit.log`)에 쓴다. 그대로
# 두면 검증 차단이 실사용 차단과 섞여 가드 은퇴 심사 데이터가 오염된다 — `self_test.sh`
# 경유만 격리하면 이 파일을 직접 실행하는 정상적인 개발 경로가 여전히 오염시킨다.
RD_GUARD_BLOCK_LOG="$(mktemp -t rd-guard-block-test.XXXXXX 2>/dev/null)" \
  || RD_GUARD_BLOCK_LOG="/dev/null"
export RD_GUARD_BLOCK_LOG
_rd_gbl_cleanup() {
  [ "$RD_GUARD_BLOCK_LOG" = "/dev/null" ] || rm -f "$RD_GUARD_BLOCK_LOG"
}

# 원본 불변 보장 (spec 4.1): FX_BASE·GIT_SEED 는 만든 직후 읽기 전용으로 두고 사본만 씁니다.
fx_freeze() { chmod -R a-w "$1"; }
fx_clone()  { cp -R "$1/." "$2" && chmod -R u+w "$2"; }   # 새 디렉터리에 내용 복사
fx_thaw()   { [[ -n "${1:-}" && -d "$1" ]] && { chmod -R u+w "$1" 2>/dev/null; rm -rf "$1"; }; return 0; }
fx_snap()   { find "$@" -print | LC_ALL=C sort; find "$@" -type f -exec cksum {} + | LC_ALL=C sort; }
FX_BASE=""
GIT_SEED=""
# 임시 폴더는 모두 이 안에 만든다. $( … ) 안에서 만들어 경로를 아직 돌려받지 못한 것도 중단 때 함께 지워진다.
FX_ROOT="$(mktemp -d)" || { echo "test_pre_commit_archive_gate.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_fx_cleanup_all() { fx_thaw "$FX_ROOT"; }
trap 'cleanup_fixture; _fx_cleanup_all; _rd_gbl_cleanup' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
export TMPDIR="$FX_ROOT"   # 훅이 스스로 만드는 임시 파일과 알림 표시 폴더도 이 안에 둔다

# make_fixture <source-fr-값(__NONE__=섹션 없음)> <fr상세파일 상대경로(__NONE__=생성 안 함)> <fr-status> [세션모드]
# hook 은 script_dir/../../.. 를 project_root 로 계산 → fixture/rd-workflow/scripts/hooks 에 배치.
# 세션모드 (기본 resolved): resolved=종결 세션 / open=미종결 세션 / none=세션 없음.
#   종결 세션이 기본인 이유는 대부분의 시나리오가 enforcement 경로 도달을 전제하기 때문이다.
#   open·none 은 "이 커밋이 archive 단계인가" 를 가르는 경계를 고정하는 데 쓴다.
make_fixture() {
  local src_val="$1" fr_rel="$2" fr_status="$3" sess_mode="${4:-resolved}"
  local fixture
  fixture="$(mktemp -d "$FX_ROOT/fx.XXXXXX")" || { echo "test_pre_commit_archive_gate.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  [[ -n "$fixture" && -d "$fixture" ]] || { echo "test_pre_commit_archive_gate.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  # 공통부(스크립트 사본 5개·task-state·resolved 세션)는 FX_BASE 를 복제한다. 스캐너·판정 awk
  # 복사 누락은 폴백 판정으로 흡수되어 테스트가 헛통과하므로 FX_BASE 생성 시 명시적으로 중단시킨다.
  fx_clone "$FX_BASE" "$fixture" || { echo "test_pre_commit_archive_gate.sh: FX_BASE 복제 실패" >&2; return 1; }
  local sess="$fixture/rd-workflow-workspace/handoffs/review_pipeline/20260101_000000_final-diff-review"
  if [[ "$sess_mode" == "none" ]]; then
    rm -rf "$fixture/rd-workflow-workspace/handoffs"
  elif [[ "$sess_mode" == "open" ]]; then
    # 미종결 — Status 가 awaiting-user/closed 가 아니면 is_review_session_resolved 가 거부한다.
    printf '%s\n' "# Review Session" "" "## Status" "awaiting-reviewer" "" "## Branch Context" "- short-title: t1" > "$sess/SESSION.md"
    printf '%s\n' "# Review Checkpoint" "" "## Open Issues" "- 미해결 이슈가 있습니다" > "$sess/CHECKPOINT.md"
  fi
  if [[ "$src_val" == "__NONE__" ]]; then
    printf '%s\n' "# Change Request" "" "## Task Type" "change" > "$fixture/REQUEST.md"
  else
    printf '%s\n' "# Change Request" "" "## Source FR" "$src_val" > "$fixture/REQUEST.md"
  fi
  if [[ "$fr_rel" != "__NONE__" ]]; then
    mkdir -p "$fixture/$(dirname "$fr_rel")"
    printf '%s\n' "# fr item" "- status: $fr_status" > "$fixture/$fr_rel"
  fi
  printf '%s' "$fixture"
}

_hook_last_exit=0
_hook_last_err=""
run_hook() {
  local fixture="$1" cmd="${2:-git commit -m test}"   # 인자 없으면 현행 동작
  _hook_last_exit=0
  _hook_last_err="$(printf '{"tool_input":{"command":"%s"}}' "$cmd" | \
    bash "$fixture/rd-workflow/scripts/hooks/pre_commit_archive_gate.sh" 2>&1 >/dev/null)" \
    || _hook_last_exit=$?
}

# run_scenario <num> <name> <source-fr값> <fr상세상대경로> <fr-status> <expected_exit> <expected_err_substr(-=검사안함)> [cmd] [세션모드]
run_scenario() {
  local num="$1" name="$2" src="$3" fr_rel="$4" fr_status="$5" expected="$6" err_sub="$7" cmd="${8:-}" sess_mode="${9:-resolved}"
  local fixture
  fixture="$(make_fixture "$src" "$fr_rel" "$fr_status" "$sess_mode")" || {
    echo "[FAIL] scenario ${num}: ${name} — fixture 생성 실패 (make_fixture rc=$?)" >&2
    FAIL=$((FAIL + 1))
    return 1
  }
  _current_fixture="$fixture"
  if [[ -n "$cmd" ]]; then run_hook "$fixture" "$cmd"; else run_hook "$fixture"; fi
  local ok=1
  [[ "$_hook_last_exit" == "$expected" ]] || ok=0
  if [[ "$err_sub" != "-" ]]; then
    case "$_hook_last_err" in *"$err_sub"*) ;; *) ok=0 ;; esac
  fi
  if [[ "$ok" == 1 ]]; then
    echo "[PASS] scenario ${num}: ${name} (exit=$_hook_last_exit)"
    PASS=$((PASS + 1))
  else
    echo "[FAIL] scenario ${num}: ${name} — expected exit=$expected actual=$_hook_last_exit err=[${_hook_last_err}]" >&2
    FAIL=$((FAIL + 1))
  fi
  cleanup_fixture
}

ITEM="rd-workflow-workspace/backlog/items/2026-01-01-t1.md"

# FX_BASE — 모든 fixture 의 공통부를 1회 만든다. hook 은 script_dir/../../.. 를 project_root 로
# 계산하므로 rd-workflow/scripts/hooks 에 배치한다. 종결(resolved) 세션이 기본인 이유는 대부분의
# 시나리오가 enforcement 경로 도달을 전제하기 때문이다.
make_fx_base() {
  local b
  b="$(mktemp -d "$FX_ROOT/fx.XXXXXX")" || { echo "test_pre_commit_archive_gate.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  [[ -n "$b" && -d "$b" ]] || return 1
  FX_BASE="$b"
  mkdir -p "$b/rd-workflow/scripts/hooks"
  cp "$HOOK_SOURCE" "$b/rd-workflow/scripts/hooks/pre_commit_archive_gate.sh"
  cp "$GUARD_COMMON" "$b/rd-workflow/scripts/hooks/_guard_common.sh"
  cp "$HOOK_DIR/_hook_input.sh" "$b/rd-workflow/scripts/hooks/_hook_input.sh"
  cp "$HOOK_DIR/../_rd_core_common.sh" "$b/rd-workflow/scripts/_rd_core_common.sh"
  cp -R "$HOOK_DIR/../rd-core-bin" "$b/rd-workflow/scripts/rd-core-bin"
  cp "$STATE_COMMON" "$b/rd-workflow/scripts/_state_common.sh"
  # **조건부(`[[ -f ]] &&`)로 두지 않는다.** 이 스크립트에는 `set -e` 가 없으므로 실패도 명시적으로 중단시킨다.
  cp "$HOOK_DIR/_open_issues.awk" "$b/rd-workflow/scripts/hooks/" \
    || { echo "test_pre_commit_archive_gate.sh: _open_issues.awk 복사 실패 (HOOK_DIR='$HOOK_DIR')" >&2; return 1; }
  cp "$SCRIPTS_DIR/_fr_status.sh" "$b/rd-workflow/scripts/" \
    || { echo "test_pre_commit_archive_gate.sh: _fr_status.sh 복사 실패" >&2; return 1; }
  mkdir -p "$b/rd-workflow-workspace/.lifecycle"
  cat > "$b/rd-workflow-workspace/.lifecycle/task-state" <<'TSEOF'
schema=1
short-title=t1
status=diff review 대기
fr-branch=null
worktree-path=null
source-fr=-
TSEOF
  local sess="$b/rd-workflow-workspace/handoffs/review_pipeline/20260101_000000_final-diff-review"
  mkdir -p "$sess"
  printf '%s\n' "# Review Session" "" "## Status" "awaiting-user" "" "## Branch Context" "- short-title: t1" > "$sess/SESSION.md"
  printf '%s\n' "# Review Checkpoint" "" "## Open Issues" "- 없음" > "$sess/CHECKPOINT.md"
}
make_fx_base || { echo "test_pre_commit_archive_gate.sh: FX_BASE 생성 실패" >&2; exit 1; }
fx_freeze "$FX_BASE"
FX_SNAP0="$(fx_snap "$FX_BASE")"
[[ "$(id -u)" != "0" ]] || echo "test_pre_commit_archive_gate.sh: root 실행 — 읽기 전용이 무시되어 원본 불변 보장은 끝의 해시 비교만 남습니다" >&2


run_scenario 1 "백틱 path + status idea → 차단" \
  '`'"$ITEM"'`' "$ITEM" "idea" 2 "done/dropped 필요"
# guard-block-reason-identifier: 이 분기(Source FR done/dropped 미완료)가 실제로 유발됐을 때
# 기대한 reason 값이 감사 로그에 기록되는지 값 대응 검증.
if tail -n1 "$RD_GUARD_BLOCK_LOG" 2>/dev/null | grep -qE 'reason=pre_commit_archive_gate\.incomplete-source-fr$'; then
  echo "[PASS] scenario 1 reason 검증"
  PASS=$((PASS + 1))
else
  echo "[FAIL] scenario 1 reason 검증 — 감사 로그에 reason=pre_commit_archive_gate.incomplete-source-fr 가 없습니다" >&2
  FAIL=$((FAIL + 1))
fi
run_scenario 2 "백틱 path + status done → 통과" \
  '`'"$ITEM"'`' "$ITEM" "done" 0 "-"
run_scenario 3 "legacy slug + status idea → 차단" \
  "2026-01-01-t1" "$ITEM" "idea" 2 "done/dropped 필요"
run_scenario 4 "legacy slug + status dropped → 통과" \
  "2026-01-01-t1" "$ITEM" "dropped" 0 "-"
run_scenario 5 "Source FR '-' → 통과" \
  "-" "__NONE__" "-" 0 "-"
run_scenario 6 "Source FR 섹션 없음 → 통과" \
  "__NONE__" "__NONE__" "-" 0 "-"
run_scenario 7 "path + FR 파일 미존재 → 차단" \
  '`rd-workflow-workspace/backlog/items/2026-01-01-none.md`' "__NONE__" "-" 2 "2026-01-01-none.md"
# guard-block-reason-identifier: 이 분기(Source FR 해석 실패)가 실제로 유발됐을 때 기대한
# reason 값이 감사 로그에 기록되는지 값 대응 검증.
if tail -n1 "$RD_GUARD_BLOCK_LOG" 2>/dev/null | grep -qE 'reason=pre_commit_archive_gate\.unresolved-source-fr$'; then
  echo "[PASS] scenario 7 reason 검증"
  PASS=$((PASS + 1))
else
  echo "[FAIL] scenario 7 reason 검증 — 감사 로그에 reason=pre_commit_archive_gate.unresolved-source-fr 가 없습니다" >&2
  FAIL=$((FAIL + 1))
fi
run_scenario 8 "절대경로 → 차단" \
  "/etc/passwd" "__NONE__" "-" 2 "/etc/passwd"
run_scenario 9 ".. 세그먼트 → 차단" \
  "rd-workflow-workspace/backlog/items/../../evil.md" "__NONE__" "-" 2 "evil.md"

# --- Source FR 표기 해석 (promote-source-fr-format-contract) ---
run_scenario 10 "markdown 링크 + status idea → 차단" \
  "[t1](${ITEM})" "$ITEM" "idea" 2 "done/dropped 필요"
run_scenario 11 "markdown 링크 + status done → 통과" \
  "[t1](${ITEM})" "$ITEM" "done" 0 "-"
run_scenario 12 "종결 세션 + 해석 불가 값 → 차단(fail-closed)" \
  "없는-항목-입니다" "__NONE__" "-" 2 "없는-항목-입니다"

# --- fail-closed 적용 범위 ---
# 해석 실패 차단은 archive 커밋에만 적용되어야 한다. review 세션이 없거나 미종결이면
# 그 커밋은 아직 archive 단계가 아니므로(구현 중 iteration commit 등) 통과시킨다.
# 이 경계가 없으면 Source FR 표기가 어긋난 REQUEST 에서 모든 git commit 이 막힌다.
run_scenario 13 "세션 없음 + 해석 불가 값 → 통과(iteration commit 보호)" \
  "없는-항목-입니다" "__NONE__" "-" 0 "-" "" "none"
run_scenario 14 "미종결 세션 + 해석 불가 값 → 통과(iteration commit 보호)" \
  "없는-항목-입니다" "__NONE__" "-" 0 "-" "" "open"

# A1: 아카이브 신호 재료 충족 + 데이터 구간(홑따옴표)의 커밋 문자열 → 오탐 해소
run_scenario A1 "데이터 구간 커밋 문자열 → 통과(오탐 해소)" \
  '`'"$ITEM"'`' "$ITEM" "idea" 0 "-" \
  "echo 'git commit -m x'"

# A2: 같은 fixture + 실제 커밋(-C 형태) → 기존 차단 동작 유지
#     현행 글롭은 git -C … commit 을 미탐으로 통과시켰다. 새 판정은 차단한다.
run_scenario A2 "git -C . 실제 커밋 → 차단 유지" \
  '`'"$ITEM"'`' "$ITEM" "idea" 2 "done/dropped 필요" \
  "git -C . commit -m x"

# --- FR 등록 helper 정규 예외 (fr-record-loss-on-unmerged-branch AC 12) ---
# helper 호출 문자열에는 git commit 이 없으므로 스캐너가 gate=0 을 낸다 — 이것이 계약이다.
# 같은 차단 상태의 일반 커밋은 계속 차단된다 (양방향 고정). helper 의 형태 제한은 test_fr_register.sh 가 고정한다.
run_scenario 15 "FR 등록 helper 호출 → 통과(정규 예외)" \
  '`'"$ITEM"'`' "$ITEM" "idea" 0 "-" \
  "bash rd-workflow/scripts/rd task fr-register --slug t1"
run_scenario 16 "같은 차단 상태의 일반 커밋 → 차단 유지" \
  '`'"$ITEM"'`' "$ITEM" "idea" 2 "done/dropped 필요" \
  "git commit -m x"

# --- 커밋 앞에 이어 붙인 단계가 있을 때의 안내 (archive-gate-chained-command-precheck) ---
# hook 은 명령 전체를 실행 전에 판정하므로 `앞 단계 && git commit` 의 앞 단계는 반영되지 않는다.
# 없으면 새는 실수: CH1 — 안내 호출이 빠져 세션이 거부 사유를 해석하느라 시간을 쓴다.
# CH2 — 안내가 명령 전체(커밋 메시지 포함)를 보거나 늘 나와, 커밋만 있는 명령에 엉뚱한 해결책을 안내한다.
# 비용: hook 실행 2회, 1초 미만.
run_scenario CH1 "fr-done && git commit 차단 → 이어 붙인 단계 안내" \
  '`'"$ITEM"'`' "$ITEM" "idea" 2 "앞 단계를 먼저 따로 실행" \
  "bash rd-workflow/scripts/rd task fr-done && git commit -m rec"
_c2_fx="$(make_fixture '`'"$ITEM"'`' "$ITEM" "idea")" && _current_fixture="$_c2_fx" \
  && run_hook "$_c2_fx" "git commit -m 'a && b; c'"
case "$_hook_last_exit|$_hook_last_err" in
  *"앞 단계를 먼저 따로 실행"*) echo "[FAIL] scenario CH2: 커밋만 있는 명령(메시지 안 &&·;)에 이어 붙인 단계 안내가 나옴" >&2; FAIL=$((FAIL + 1)) ;;
  "2|"*"done/dropped 필요"*) echo "[PASS] scenario CH2: 커밋만 있는 명령(메시지 안 &&·;) 차단 → 이어 붙인 단계 안내 없음"; PASS=$((PASS + 1)) ;;
  *) echo "[FAIL] scenario CH2: expected exit=2 + 차단 안내, actual=$_hook_last_exit err=[${_hook_last_err}]" >&2; FAIL=$((FAIL + 1)) ;;
esac
cleanup_fixture

# --- 앞당긴 검사의 상위집합 (JSON 직렬화된 쪼갠 표기의 커밋도 차단) ---
# 없으면 새는 실수: 앞당긴 검사를 좁게 고쳐 쪼갠 표기의 커밋이 조용히 통과하는 것.
# cmd 인자는 JSON 문자열 안에 그대로 들어가므로 이스케이프된 형태로 넘긴다.
run_scenario P1 "인용 쪼갠 커밋 com'mit' → 차단" \
  '`'"$ITEM"'`' "$ITEM" "idea" 2 "done/dropped 필요" \
  "git com'mit' -m x"
run_scenario P2 "이중 인용 쪼갠 커밋 → 차단" \
  '`'"$ITEM"'`' "$ITEM" "idea" 2 "done/dropped 필요" \
  'git com\"mit\" -m x'
run_scenario P3 "줄 이음 쪼갠 커밋 → 차단" \
  '`'"$ITEM"'`' "$ITEM" "idea" 2 "done/dropped 필요" \
  'git com\\\nmit -m x'
run_scenario P4 "ANSI-C 쪼갠 커밋 → 차단" \
  '`'"$ITEM"'`' "$ITEM" "idea" 2 "done/dropped 필요" \
  'git $'"'"'com\\x6dit'"'"' -m x'
run_scenario P5 "같은 fixture 의 ls -la → 통과" \
  '`'"$ITEM"'`' "$ITEM" "idea" 0 "-" \
  "ls -la"

# --- FR status 공용 판정 (fr-status-readers) ---
# 없으면 새는 실수: 게이트가 공용 판정(_fr_status.sh)을 안 쓰고 한 줄 awk 로 되돌아가는 것,
# 로드를 조기 통과 경로보다 앞당겨 iteration commit 을 막는 것.
run_scenario S1 "status 'done (설명)' → 통과" \
  '`'"$ITEM"'`' "$ITEM" "done (설명)" 0 "-"
run_scenario S1b "status 'awaiting-merge'(PR 머지 대기) → 통과" \
  '`'"$ITEM"'`' "$ITEM" "awaiting-merge" 0 "-"
run_scenario S2 "status 'idea (메모)' → 차단·원문 표시" \
  '`'"$ITEM"'`' "$ITEM" "idea (메모)" 2 "'idea' (원문: 'idea (메모)')"

# run_custom <num> <name> <FR 본문 printf 형식> <세션모드> <rm_lib 0|1> <expected_exit> <err_sub(-=검사안함)>
# make_fixture 로 만든 뒤 FR 본문을 바꾸고, rm_lib=1 이면 사본의 _fr_status.sh 를 지운다.
run_custom() {
  local num="$1" name="$2" body="$3" sess_mode="$4" rm_lib="$5" expected="$6" err_sub="$7"
  local fixture
  fixture="$(make_fixture '`'"$ITEM"'`' "$ITEM" "x" "$sess_mode")" || {
    echo "[FAIL] scenario ${num}: ${name} — fixture 생성 실패 (make_fixture rc=$?)" >&2
    FAIL=$((FAIL + 1))
    return 1
  }
  _current_fixture="$fixture"
  # shellcheck disable=SC2059
  printf "$body" > "$fixture/$ITEM"
  [[ "$rm_lib" == "1" ]] && rm -f "$fixture/rd-workflow/scripts/_fr_status.sh"
  run_hook "$fixture"
  local ok=1
  [[ "$_hook_last_exit" == "$expected" ]] || ok=0
  if [[ "$err_sub" != "-" ]]; then
    case "$_hook_last_err" in *"$err_sub"*) ;; *) ok=0 ;; esac
  fi
  if [[ "$ok" == 1 ]]; then
    echo "[PASS] scenario ${num}: ${name} (exit=$_hook_last_exit)"
    PASS=$((PASS + 1))
  else
    echo "[FAIL] scenario ${num}: ${name} — expected exit=$expected actual=$_hook_last_exit err=[${_hook_last_err}]" >&2
    FAIL=$((FAIL + 1))
  fi
  cleanup_fixture
}
run_custom S3 "'- 상태: done' 만 → 통과" '# fr item\n- 상태: done\n' resolved 0 0 "-"
run_custom S4 "status 키 없음 → 차단·값 없음" '# fr item\n- kind: x\n' resolved 0 2 "(값 없음)"
run_custom S5 "판정 파일 없음 + 종결 세션 → 차단" '# fr item\n- status: done\n' resolved 1 2 "_fr_status.sh"
if tail -n1 "$RD_GUARD_BLOCK_LOG" 2>/dev/null | grep -qE 'reason=pre_commit_archive_gate\.fr-status-lib-missing$'; then
  echo "[PASS] scenario S5 reason 검증"
  PASS=$((PASS + 1))
else
  echo "[FAIL] scenario S5 reason 검증 — 감사 로그에 reason=pre_commit_archive_gate.fr-status-lib-missing 가 없습니다" >&2
  FAIL=$((FAIL + 1))
fi
run_custom S6 "판정 파일 없음 + 미종결 세션 → 통과" '# fr item\n- status: done\n' open 1 0 "-"

# 원시 JSON 을 그대로 stdin 에 쓰는 helper (\uXXXX 이스케이프 입력용)
run_hook_raw() {
  local fixture="$1" raw="$2"
  _hook_last_exit=0
  _hook_last_err="$(printf '%s' "$raw" | \
    bash "$fixture/rd-workflow/scripts/hooks/pre_commit_archive_gate.sh" 2>&1 >/dev/null)" \
    || _hook_last_exit=$?
}
if command -v jq >/dev/null 2>&1; then
  _fx="$(make_fixture '`'"$ITEM"'`' "$ITEM" "idea")" || { echo "[FAIL] scenario P6 fixture 실패" >&2; FAIL=$((FAIL + 1)); _fx=""; }
  if [[ -n "$_fx" ]]; then
    _current_fixture="$_fx"
    run_hook_raw "$_fx" '{"tool_input":{"command":"git com\u006dit -m x"}}'
    if [[ "$_hook_last_exit" == 2 ]]; then
      echo "[PASS] scenario P6: 원시 JSON 유니코드 이스케이프 커밋 → 차단 (exit=2)"
      PASS=$((PASS + 1))
    else
      echo "[FAIL] scenario P6: 원시 JSON 유니코드 이스케이프 커밋 — expected exit=2 actual=$_hook_last_exit err=[${_hook_last_err}]" >&2
      FAIL=$((FAIL + 1))
    fi
    cleanup_fixture
  fi
else
  echo "skip: jq 없음 (scenario P6)"
fi

# --- 복수 Source FR — 부분 미완료 전부 열거 (task-guard-source-fr-contract T4) ---
# 없으면 새는 실수: 게이트 범위 안에서도 여러 건 중 1건만 보고 나머지 미완료 FR을
# 놓친다(구 구현은 첫 유효행만 읽어 검사했다).
# 주의: 이 테스트는 게이트가 실제로 검사하는 범위(=Source FR이 남아 있는 아카이브
# 커밋 시도) **안에서의** 전수 열거만 증명한다. 마감 누락 자체를 막는다는 증명은
# 아니다 — 게이트는 REQUEST 부재·Source FR 공백·`아카이브 보류` 기록 커밋을
# 통과시키므로 최종 보장이 아니다 (spec §2.5.3).
ITEM_A="rd-workflow-workspace/backlog/items/2026-01-01-a.md"
ITEM_B="rd-workflow-workspace/backlog/items/2026-01-01-b.md"
ITEM_C="rd-workflow-workspace/backlog/items/2026-01-01-c.md"
ITEM_D="rd-workflow-workspace/backlog/items/2026-01-01-d.md"

make_multi_fixture() {
  local fixture
  fixture="$(mktemp -d "$FX_ROOT/fx.XXXXXX")" || { echo "test_pre_commit_archive_gate.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  [[ -n "$fixture" && -d "$fixture" ]] || { echo "test_pre_commit_archive_gate.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  fx_clone "$FX_BASE" "$fixture" || { echo "test_pre_commit_archive_gate.sh: FX_BASE 복제 실패" >&2; return 1; }
  printf '%s\n' "# Change Request" "" "## Source FR" \
    "- ${ITEM_A}" "- ${ITEM_B}" "- ${ITEM_C}" "- ${ITEM_D}" > "$fixture/REQUEST.md"
  mkdir -p "$fixture/$(dirname "$ITEM_A")"
  printf '%s\n' "# fr item" "- status: done" > "$fixture/$ITEM_A"
  printf '%s\n' "# fr item" "- status: idea" > "$fixture/$ITEM_B"
  printf '%s\n' "# fr item" "- status: dropped" > "$fixture/$ITEM_C"
  printf '%s\n' "# fr item" "- status: 구현 중" > "$fixture/$ITEM_D"
  printf '%s' "$fixture"
}

FX_MULTI="$(make_multi_fixture)" && { _current_fixture="$FX_MULTI"; multi_fixture_ok=1; } || multi_fixture_ok=0
if [[ "$multi_fixture_ok" == "1" ]]; then
  run_hook "$FX_MULTI"
  _ok=1
  [[ "$_hook_last_exit" == "2" ]] || _ok=0
  case "$_hook_last_err" in *"$ITEM_B"*) ;; *) _ok=0 ;; esac
  case "$_hook_last_err" in *"$ITEM_D"*) ;; *) _ok=0 ;; esac
  case "$_hook_last_err" in *"$ITEM_A"*) _ok=0 ;; esac
  case "$_hook_last_err" in *"$ITEM_C"*) _ok=0 ;; esac
  if [[ "$_ok" == 1 ]]; then
    echo "[PASS] scenario 17: 복수 Source FR 4건 중 2건만 done/dropped → 차단 + 미완료 2건 전부 열거 (exit=$_hook_last_exit)"
    PASS=$((PASS + 1))
  else
    echo "[FAIL] scenario 17: 복수 Source FR 부분 미완료 열거 — exit=$_hook_last_exit err=[${_hook_last_err}]" >&2
    FAIL=$((FAIL + 1))
  fi
  cleanup_fixture
else
  echo "[FAIL] scenario 17: multi fixture 생성 실패" >&2
  FAIL=$((FAIL + 1))
fi


# ===========================================================================
# 보호 트리 해시·기록 경로 판정 (change spec §2.1~§2.3, §6 의 1~4)
# ---------------------------------------------------------------------------
# 위 시나리오들은 git 저장소 없이 Source FR 해석 경로만 다룹니다. 아래 케이스는
# `rd_protected_tree_hash`·`rd_commit_scope_all_records` 를 대상으로 하므로 fixture 를
# 실제 git 저장소로 만들어 씁니다.
#
# **실행 시간**: 이 절은 git 저장소 fixture 2개 + 커밋 여러 번이라 수 초가 듭니다
# (spec §6 의 1~4 예상 합계 ~16초). 비용을 정당화하는 근거는 여기서 고정하는 것이
# 이번 설계의 핵심 불변식이기 때문입니다 — 판정이 틀리면 정상 아카이브가 자기 자신을
# 차단하거나(AC 10) 리뷰 종결 후의 코드 변경이 통과합니다(AC 16). 대신 fixture 를 케이스
# 그룹당 하나로 묶고 `git config` 를 파일 한 번 쓰기로 대신해 프로세스 기동을 줄였습니다.
# ===========================================================================

# _state_common.sh 의 함수를 fixture 컨텍스트에서 실행하는 러너입니다.
# fixture 안에 두면 tracked/untracked 상태가 트리 해시 케이스와 얽히므로 밖에 둡니다.
_SC_RUNNER="$(mktemp "${TMPDIR:-/tmp}/rd-sc-runner.XXXXXX")" || { echo "test_pre_commit_archive_gate.sh: 임시 파일 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_SC_RUNNER" && -f "$_SC_RUNNER" ]] || { echo "test_pre_commit_archive_gate.sh: 임시 파일 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
cat > "$_SC_RUNNER" <<'RUNEOF'
#!/bin/bash
# <fixture(스크립트 사본 위치)> <project_root> <실행할 셸 코드>
set -uo pipefail
project_root="$2"
source "$1/rd-workflow/scripts/_state_common.sh"
eval "$3"
RUNEOF

cleanup_runner() { [[ -n "${_SC_RUNNER:-}" ]] && rm -f "$_SC_RUNNER"; }
trap 'cleanup_fixture; cleanup_runner; _fx_cleanup_all; _rd_gbl_cleanup' EXIT

# sc_run <fixture> <project_root> <cwd> <코드> — stdout 만 돌려줍니다.
# project_root 를 fixture 와 따로 받는 것이 이식성 케이스(§6 의 2)의 핵심입니다 — 하위
# 디렉터리에서 호출한 상황을 그대로 재현합니다.
sc_run() {
  local fx="$1" pr="$2" cwd="$3" code="$4"
  ( cd "$cwd" && bash "$_SC_RUNNER" "$fx" "$pr" "$code" 2>/dev/null )
}

assert_eq() {
  local name="$1" exp="$2" act="$3"
  if [[ "$exp" == "$act" ]]; then
    echo "[PASS] ${name}"
    PASS=$((PASS + 1))
  else
    echo "[FAIL] ${name} — expected=[${exp}] actual=[${act}]" >&2
    FAIL=$((FAIL + 1))
  fi
}

assert_ne() {
  local name="$1" a="$2" b="$3"
  if [[ -n "$a" && "$a" != "$b" ]]; then
    echo "[PASS] ${name}"
    PASS=$((PASS + 1))
  else
    echo "[FAIL] ${name} — 두 값이 같거나 비어 있습니다: a=[${a}] b=[${b}]" >&2
    FAIL=$((FAIL + 1))
  fi
}

# set_state_status <fixture> <status> — task-state 의 status 를 바꿉니다 (sed -i 비의존).
set_state_status() {
  local f="$1/rd-workflow-workspace/.lifecycle/task-state" tmp
  tmp="$(mktemp "$FX_ROOT/rd-ts.XXXXXX")" || { echo "test_pre_commit_archive_gate.sh: 임시 파일 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  [[ -n "$tmp" && -f "$tmp" ]] || { echo "test_pre_commit_archive_gate.sh: 임시 파일 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  awk -v s="$2" '/^status=/{print "status=" s; next} {print}' "$f" > "$tmp" && mv "$tmp" "$f"
}

# make_git_fixture — 아카이브 보류 상태 + git 저장소인 fixture.
# 기록 경로(reports/completions)·보호 경로(src, 제외 목록 밖의 `.lifecycle/` 파일)를 함께
# 심어 경계 케이스가 같은 fixture 에서 재현되게 합니다.
make_git_seed() {
  local fixture
  fixture="$(make_fixture '`'"$ITEM"'`' "$ITEM" "idea" "resolved")" || {
    echo "test_pre_commit_archive_gate.sh: make_fixture 실패 (rc=$?)" >&2
    return 1
  }
  set_state_status "$fixture" "아카이브 보류"
  printf '%s\n' "# Current Task" > "$fixture/CURRENT_TASK.md"
  mkdir -p "$fixture/src" "$fixture/rd-workflow-workspace/reports/completions"
  printf 'code v1\n' > "$fixture/src/app.sh"
  printf 'note v1\n' > "$fixture/rd-workflow-workspace/reports/completions/note.md"
  # 제외 목록 밖의 `.lifecycle/` 파일 — 설정·source 되는 조각을 대표합니다.
  printf 'hook input v1\n' > "$fixture/rd-workflow-workspace/.lifecycle/hook-input.sh"
  git -C "$fixture" init -q >/dev/null 2>&1
  # git config 를 4번 부르는 대신 설정 파일에 한 번에 씁니다 (프로세스 기동 절약).
  # diff.renames 를 켜는 이유: rename 이 R 레코드로 나와야 old path 검사 자체를 시험할 수
  # 있습니다 (D+A 로 갈라져도 결론은 같지만 검사 경로가 달라집니다).
  cat >> "$fixture/.git/config" <<'CFGEOF'
[user]
	name = rd test
	email = rd-test@example.com
[commit]
	gpgsign = false
[diff]
	renames = true
CFGEOF
  git -C "$fixture" add -A >/dev/null 2>&1
  git -C "$fixture" commit -qm base >/dev/null 2>&1
  printf '%s' "$fixture"
}

# make_git_fixture — GIT_SEED(1회 생성·읽기 전용)를 복제한 git 저장소 fixture.
# git config 에 절대 경로가 없으므로 복제해도 유효합니다 (index stat 어긋남은 porcelain 이 흡수).
make_git_fixture() {
  local fixture
  fixture="$(mktemp -d "$FX_ROOT/fx.XXXXXX")" || { echo "test_pre_commit_archive_gate.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  [[ -n "$fixture" && -d "$fixture" ]] || return 1
  fx_clone "$GIT_SEED" "$fixture" || { echo "test_pre_commit_archive_gate.sh: GIT_SEED 복제 실패" >&2; return 1; }
  printf '%s' "$fixture"
}

GIT_SEED="$(make_git_seed)" || { echo "test_pre_commit_archive_gate.sh: GIT_SEED 생성 실패" >&2; exit 1; }
fx_freeze "$GIT_SEED"
GIT_SEED_SNAP0="$(fx_snap "$GIT_SEED")"

hash_of() { sc_run "$1" "$1" "$1" "rd_protected_tree_hash \"$2\""; }

# ---------------------------------------------------------------------------
# 그룹 A — §6 의 1: 트리 해시 핵심 불변식 + 보류 상태의 기록 커밋 예외
# 없으면 새는 실수: 정상 archive content commit 이 자기 자신을 차단하거나(AC 10),
# 리뷰 종결 후의 코드 변경이 통과합니다(AC 16). 게이트와 해시가 같은 목록을 쓰는지도
# 여기서 함께 고정합니다 — 두 소비처가 어긋나면 "커밋은 되는데 발행에서 막히는" 상태가
# 생깁니다.
# ---------------------------------------------------------------------------
FX="$(make_git_fixture)" || { echo "test_pre_commit_archive_gate.sh:290: make_git_fixture 실패 (rc=$?)" >&2; exit 1; }
_current_fixture="$FX"

# 게이트: 보류 상태 + 기록 경로만 staged → 통과
printf '%s\n' "# Change Request" > "$FX/REQUEST.md"
printf 'done\n' > "$FX/rd-workflow-workspace/reports/completions/2026-01-01-t1.md"
git -C "$FX" add -A >/dev/null 2>&1
run_hook "$FX"
assert_eq "gate 1a: 보류 상태 + 기록 경로만 staged → 통과" "0" "$_hook_last_exit"

# 게이트: 보류 상태 + 결함 보고 파일만 staged → 통과. 없으면 새는 실수: 게이트가 RD_RECORD_PATHS 가 아닌
# 다른 목록을 써서, 검증·봉인 뒤 결함 보고를 커밋하려면 상태를 되돌려야 합니다.
git -C "$FX" reset --hard -q HEAD >/dev/null 2>&1
mkdir -p "$FX/rd-workflow-workspace/reports/workflow-defects"
printf '결함 보고\n' > "$FX/rd-workflow-workspace/reports/workflow-defects/2026-01-01-d1.md"
git -C "$FX" add -A >/dev/null 2>&1
run_hook "$FX"
assert_eq "gate 1a-2: 보류 상태 + 결함 보고 파일만 staged → 통과" "0" "$_hook_last_exit"
git -C "$FX" reset -q HEAD >/dev/null 2>&1
rm -rf "$FX/rd-workflow-workspace/reports/workflow-defects"

# 게이트: 보류 상태 + 보호 경로 변경 staged → 차단
# T7 의 완화 분기는 차단 시 기존 세 줄 앞에 사유 한 줄을 덧붙이므로 부분 문자열로 봅니다.
git -C "$FX" reset --hard -q HEAD >/dev/null 2>&1
printf 'code v2\n' > "$FX/src/app.sh"
git -C "$FX" add -A >/dev/null 2>&1
run_hook "$FX"
_ok=1
[[ "$_hook_last_exit" == "2" ]] || _ok=0
case "$_hook_last_err" in *"기록 경로 밖의 파일"*) ;; *) _ok=0 ;; esac
assert_eq "gate 1b: 보류 상태 + 보호 경로 변경 staged → 차단" "1" "$_ok"
# 걸린 파일을 보입니다. 없으면 새는 실수: 사용자가 어느 파일이 기록 경로 밖인지 git status 로 따로 찾아야 합니다.
_ok=1; case "$_hook_last_err" in *"[guard]   src/app.sh"*) ;; *) _ok=0 ;; esac
assert_eq "gate 1b-2: 차단 안내가 기록 경로 밖 파일(staged)을 보임" "1" "$_ok"
# 주의: gate 1b 의 fixture 는 FR status 가 "idea"(미완료)라서 실제로 유발되는 분기는
# incomplete-source-fr 이다(아래 gate 1d 가 FR→done 으로 만들어 pending-out-of-scope 를
# 유발한다) — reason 값 대응 검증은 실제로 그 분기를 유발하는 gate 1d 뒤에서 한다.

# --- 보류 분기가 `done` 조기 통과보다 먼저 적용되는가 ---
# 없으면 새는 실수: 정상 archive content commit 은 **같은 커밋에서** FR 을 done 으로 바꾸므로,
# `done` 조기 통과가 앞에 있으면 「기록 경로만 커밋」 제한이 통째로 우회됩니다. 또 hook 은
# 커밋 전에 돌기 때문에 index 만 보면 `git commit -a`·`git commit <경로>` 가 그냥 통과합니다.
# 아래 네 케이스는 전부 FR status 를 done 으로 두어 **차단이 오직 보류 분기에서만** 나오게
# 통제합니다 — 첫 케이스(통과)가 없으면 나머지는 "다 막힌다" 로도 통과해 버립니다.
# 비용: hook 실행 4회 + reset 4회로 1초 미만입니다(커밋을 만들지 않습니다).
set_fr_status() { printf '%s\n' "# fr item" "- status: $1" > "$FX/$ITEM"; }

pending_case() { # <이름> <기대 exit> <커밋 명령> <상태를 만드는 코드> [err 부분문자열]
  git -C "$FX" reset --hard -q HEAD >/dev/null 2>&1
  set_fr_status done
  ( cd "$FX" && eval "$4" ) >/dev/null 2>&1
  run_hook "$FX" "$3"
  local ok=1
  [[ "$_hook_last_exit" == "$2" ]] || ok=0
  if [[ -n "${5:-}" ]]; then
    case "$_hook_last_err" in *"${5}"*) ;; *) ok=0 ;; esac
  fi
  if [[ "$ok" == 1 ]]; then
    echo "[PASS] $1"
    PASS=$((PASS + 1))
  else
    echo "[FAIL] $1 — expected exit=$2 actual=$_hook_last_exit err=[${_hook_last_err}]" >&2
    FAIL=$((FAIL + 1))
  fi
}

pending_case "gate 1c(통제군): 정상 archive content commit(FR→done + 기록 경로만) → 통과" \
  0 "git commit -m archive" \
  'printf "%s\n" "# Change Request" > REQUEST.md && printf "done\n" > rd-workflow-workspace/reports/completions/2026-01-01-t1.md && git add -A'
pending_case "gate 1d: 같은 커밋에서 FR→done + 보호 경로 staged → 차단" \
  2 "git commit -m archive" \
  'printf "code v2\n" > src/app.sh && git add -A' \
  "기록 경로 밖의 파일"
pending_case "gate 1d-2: 같은 차단 안내가 검증 중 전이를 알림" \
  2 "git commit -m archive" \
  'printf "code v2\n" > src/app.sh && git add -A' \
  "검증 중"
# guard-block-reason-identifier: 이 분기(아카이브 보류 + FR 전부 done/dropped 인데 기록
# 경로 밖 변경이 있는 경우)가 실제로 유발됐을 때 기대한 reason 값이 감사 로그에 기록되는지
# 값 대응 검증. (gate 1b 는 FR 미완료라 incomplete-source-fr 이 대신 유발되므로 여기서 본다.)
if tail -n1 "$RD_GUARD_BLOCK_LOG" 2>/dev/null | grep -qE 'reason=pre_commit_archive_gate\.pending-out-of-scope$'; then
  echo "[PASS] gate 1d reason 검증"
  PASS=$((PASS + 1))
else
  echo "[FAIL] gate 1d reason 검증 — 감사 로그에 reason=pre_commit_archive_gate.pending-out-of-scope 가 없습니다" >&2
  FAIL=$((FAIL + 1))
fi
pending_case "gate 1e: 빈 index + 보호 경로 워킹트리 수정 + git commit -a → 차단" \
  2 "git commit -a -m x" \
  'printf "code v2\n" > src/app.sh' \
  "기록 경로 밖의 파일"
# 없으면 새는 실수: 표시가 index 만 보면 git commit -a 의 워킹트리 수정은 판정에 걸리고도 목록이 빕니다.
pending_case "gate 1e-2: git commit -a 차단 안내가 워킹트리 수정 파일을 보임" \
  2 "git commit -a -m x" \
  'printf "code v2\n" > src/app.sh' \
  "[guard]   src/app.sh"
pending_case "gate 1f: 빈 index + git commit <보호파일> → 차단" \
  2 "git commit src/app.sh -m x" \
  'printf "code v2\n" > src/app.sh' \
  "기록 경로 밖의 파일"
git -C "$FX" reset --hard -q HEAD >/dev/null 2>&1

# --- gate 2: 리뷰 종결 뒤 Status 별 판정 (구현 중·검증 중만 통과) ---
# 없으면 새는 실수: 허용 Status 열거가 의도보다 넓거나 좁아집니다 (외부 검증 대기 중 작업물
# 커밋이 막히거나, seal 전 구간·발행 뒤·알 수 없는 값까지 열립니다). FR 은 미완료(idea),
# 보호 파일(src/app.sh)이 staged 입니다. 비용: hook 실행 9회, 1초 미만.
status_case() { # <이름> <Status> <기대 exit> [stderr 부분문자열]
  git -C "$FX" reset --hard -q HEAD >/dev/null 2>&1
  set_fr_status idea
  set_state_status "$FX" "$2"
  printf 'code v2\n' > "$FX/src/app.sh"
  git -C "$FX" add -A >/dev/null 2>&1
  run_hook "$FX"
  local ok=1
  [[ "$_hook_last_exit" == "$3" ]] || ok=0
  if [[ -n "${4:-}" ]]; then
    case "$_hook_last_err" in *"${4}"*) ;; *) ok=0 ;; esac
  fi
  if [[ "$ok" == 1 ]]; then
    echo "[PASS] $1"
    PASS=$((PASS + 1))
  else
    echo "[FAIL] $1 — expected exit=$3 actual=$_hook_last_exit err=[${_hook_last_err}]" >&2
    FAIL=$((FAIL + 1))
  fi
}
status_case "gate 2a: 구현 중 + 보호 파일 staged + FR 미완료 → 통과 + 안내" "구현 중" 0 "리뷰 종결 뒤 작업이 다시 열린"
status_case "gate 2b: 검증 중 + 보호 파일 staged + FR 미완료 → 통과 + 안내" "검증 중" 0 "리뷰 종결 뒤 작업이 다시 열린"
status_case "gate 2c: diff review 대기 + 보호 파일 staged → 차단 + 구현 중 전이·--reopen 안내" "diff review 대기" 2 'rd task set-status "구현 중"'
# 없으면 새는 실수: 종결 뒤 재확인하려는 사람에게 「아카이브를 먼저」 라는 틀린 다음 행동을 안내합니다.
case "$_hook_last_err" in
  *"REQUEST 아카이브를 먼저 실행하세요"*) echo "[FAIL] gate 2c-2: diff review 대기 차단에 「REQUEST 아카이브를 먼저」 안내가 섞임" >&2; FAIL=$((FAIL + 1)) ;;
  *'rd task set-status "검증 중"'*'rd task set-status "diff review 대기"'*"--reopen"*) echo "[PASS] gate 2c-2: 이의 없음 수렴 세션 + diff review 대기 차단이 검증 중 → diff review 대기 → --reopen 순서를 안내"; PASS=$((PASS + 1)) ;;
  *) echo "[FAIL] gate 2c-2: 이의 없음 수렴 세션 + diff review 대기 차단에 검증 중 → diff review 대기 → --reopen 순서 안내가 없음 err=[${_hook_last_err}]" >&2; FAIL=$((FAIL + 1)) ;;
esac
# 종결(closed) 세션이면 다시 열 수 없으므로 새 세션 명령을 마지막 리뷰 head 와 함께 안내합니다.
# 없으면 새는 실수: closed 세션에 --reopen 을 안내해 거부로 이어집니다(FR review-closed-session-recheck-path).
git -C "$FX" reset --hard -q HEAD >/dev/null 2>&1
set_fr_status idea
set_state_status "$FX" "diff review 대기"
printf '%s\n' "# Review Session" "" "## Status" "closed" "" "## Branch Context" "- short-title: t1" \
  "- review-head-oid: 0123456789abcdef0123456789abcdef01234567" \
  > "$FX/rd-workflow-workspace/handoffs/review_pipeline/20260101_000000_final-diff-review/SESSION.md"
printf 'code v2\n' > "$FX/src/app.sh"
git -C "$FX" add src/app.sh >/dev/null 2>&1
run_hook "$FX"
case "$_hook_last_exit|$_hook_last_err" in
  *"--reopen"*) echo "[FAIL] gate 2c-3: closed 세션 차단 안내에 --reopen 이 섞임" >&2; FAIL=$((FAIL + 1)) ;;
  "2|"*'rd task set-status "검증 중"'*'rd task set-status "diff review 대기"'*"prepare_review_pipeline.sh diff --base 0123456789abcdef0123456789abcdef01234567"*"기본 브랜치를 병합했으면 --base 를 빼고"*)
    echo "[PASS] gate 2c-3: closed 세션 + diff review 대기 → 차단 + 검증 중 → diff review 대기 → 새 세션 명령(--base 마지막 리뷰 head, 병합 뒤에는 --base 없이) 순서 안내"; PASS=$((PASS + 1)) ;;
  *) echo "[FAIL] gate 2c-3: closed 세션 + diff review 대기 — expected exit=2 + 새 세션 안내, actual=$_hook_last_exit err=[${_hook_last_err}]" >&2; FAIL=$((FAIL + 1)) ;;
esac
status_case "gate 2d: 완료 + 보호 파일 staged → 차단" "완료" 2
status_case "gate 2e: 대기 중 + 보호 파일 staged → 차단" "대기 중" 2
status_case "gate 2f: 아카이브 보류 + 보호 파일 staged + FR 미완료 → 차단 + 검증 중 전이 안내" "아카이브 보류" 2 'rd task set-status "검증 중"'
# 같은 호출의 stderr 에 「지금 아카이브하라」 는 틀린 안내가 없어야 한다 (외부 검증 대기 중 발행 유도 방지).
case "$_hook_last_err" in
  *"REQUEST 아카이브를 먼저 실행하세요"*) echo "[FAIL] gate 2f-2: 아카이브 보류 + FR 미완료 차단에 「REQUEST 아카이브를 먼저」 안내가 섞임" >&2; FAIL=$((FAIL + 1)) ;;
  *) echo "[PASS] gate 2f-2: 아카이브 보류 + FR 미완료 차단에 「REQUEST 아카이브를 먼저」 안내 없음"; PASS=$((PASS + 1)) ;;
esac
status_case "gate 2g: 빈 Status + 보호 파일 staged → 차단 (fail-closed)" "" 2
status_case "gate 2h: 검증 중 뒤에 공백이 붙은 값 → 차단 (정확 일치)" "검증 중 " 2

# --- gate 3: PR 검토 중 (D11) — 기록 경로만 허용, 코드는 차단 + 구현 중 안내 ---
# 없으면 새는 실수: 팀 PR 검토를 기다리는 동안 코드 커밋이 통과해 PR 과 어긋나거나, 기록 커밋까지 막힙니다.
# 기록 경로 단언은 이미 기록 경로인 CURRENT_TASK.md 로 합니다.
git -C "$FX" reset --hard -q HEAD >/dev/null 2>&1
set_fr_status idea
set_state_status "$FX" "PR 검토 중"
printf '%s\n' "# Current Task" "note" > "$FX/CURRENT_TASK.md"
git -C "$FX" add -A >/dev/null 2>&1
run_hook "$FX"
assert_eq "gate 3a: t_pr_review_records_only_allowed — PR 검토 중 + 기록 경로만 staged → 통과" "0" "$_hook_last_exit"
status_case "gate 3b: t_pr_review_code_blocked — PR 검토 중 + 보호 파일 staged → 차단 + 구현 중 안내" "PR 검토 중" 2 'rd task set-status "구현 중"'
# 걸린 파일을 보입니다. 없으면 새는 실수: 사용자가 어느 파일이 기록 경로 밖인지 git status 로 따로 찾아야 합니다.
_ok=1; case "$_hook_last_err" in *"[guard]   src/app.sh"*) ;; *) _ok=0 ;; esac
assert_eq "gate 3b-2: PR 검토 중 차단 안내가 기록 경로 밖 파일(staged)을 보임" "1" "$_ok"
# 없으면 새는 실수: git commit -a 의 워킹트리 수정은 판정에 걸리고도 목록에서 빠집니다.
git -C "$FX" reset --hard -q HEAD >/dev/null 2>&1
set_fr_status idea
set_state_status "$FX" "PR 검토 중"
printf 'code v2\n' > "$FX/src/app.sh"
run_hook "$FX" "git commit -a -m x"
_ok=1
[[ "$_hook_last_exit" == "2" ]] || _ok=0
case "$_hook_last_err" in *"[guard]   src/app.sh"*) ;; *) _ok=0 ;; esac
assert_eq "gate 3c: PR 검토 중 + git commit -a 워킹트리 수정 → 차단 + 그 파일을 보임" "1" "$_ok"
git -C "$FX" reset --hard -q HEAD >/dev/null 2>&1

# 트리 해시: archive content commit 은 해시를 바꾸지 않습니다.
git -C "$FX" reset --hard -q HEAD >/dev/null 2>&1
h0="$(hash_of "$FX" HEAD)"
printf '%s\n' "# Change Request" > "$FX/REQUEST.md"
printf '%s\n' "# fr item" "- status: done" > "$FX/$ITEM"
printf 'done\n' > "$FX/rd-workflow-workspace/reports/completions/2026-01-01-t1.md"
printf '%s\n' "# Current Task" "Status: 완료" > "$FX/CURRENT_TASK.md"
set_state_status "$FX" "완료"
git -C "$FX" add -A >/dev/null 2>&1
git -C "$FX" commit -qm archive >/dev/null 2>&1
h1="$(hash_of "$FX" HEAD)"
_ok=1
[[ -n "$h0" ]] || _ok=0
assert_eq "tree-hash 1c: 보호 트리 해시가 계산됨(fail-closed 아님)" "1" "$_ok"
assert_eq "tree-hash 1d: archive content commit 은 보호 트리 해시를 바꾸지 않음" "$h0" "$h1"

# 트리 해시: 보호 경로 코드 변경은 해시를 바꿉니다.
printf 'code v2\n' > "$FX/src/app.sh"
git -C "$FX" add -A >/dev/null 2>&1
git -C "$FX" commit -qm code >/dev/null 2>&1
assert_ne "tree-hash 1e: 보호 경로 코드 변경은 해시를 바꿈" "$h1" "$(hash_of "$FX" HEAD)"
cleanup_fixture

# ---------------------------------------------------------------------------
# 그룹 B — §6 의 2·3·4: 이식성 / 경로 경계 / fail-closed·제외 목록
# fixture 하나를 `reset --hard` 로 되돌려 가며 재사용합니다.
# ---------------------------------------------------------------------------
FX="$(make_git_fixture)" || { echo "test_pre_commit_archive_gate.sh:383: make_git_fixture 실패 (rc=$?)" >&2; exit 1; }
_current_fixture="$FX"

# --- §6 의 3: 경로 경계 -----------------------------------------------------
# 없으면 새는 실수: rename 의 한쪽만 검사해 코드 변경이 기록 커밋으로 위장하거나,
# `rd-workflow-workspace-x/` 를 기록 경로로 오판해 신뢰 경계가 조용히 넓어집니다.
boundary_case() { # <이름> <기대 exit> <staged 를 만드는 코드>
  git -C "$FX" reset --hard -q HEAD >/dev/null 2>&1
  ( cd "$FX" && eval "$3" ) >/dev/null 2>&1
  run_hook "$FX"
  assert_eq "$1" "$2" "$_hook_last_exit"
}

boundary_case "path-boundary 3a: rename 안→밖 (기록 경로 → 보호 경로) 차단" 2 \
  'git mv rd-workflow-workspace/reports/completions/note.md src/note.md'
boundary_case "path-boundary 3b: rename 밖→안 (보호 경로 → 기록 경로) 차단" 2 \
  'git mv src/app.sh rd-workflow-workspace/reports/completions/app.sh'
boundary_case "path-boundary 3c: 보호 경로 파일 삭제 차단" 2 \
  'git rm -q src/app.sh'
boundary_case "path-boundary 3d: 기록 경로 파일 삭제만 → 통과" 0 \
  'git rm -q rd-workflow-workspace/reports/completions/note.md'
boundary_case "path-boundary 3e: 유사 접두사 rd-workflow-workspace-x/ 는 기록 경로 아님" 2 \
  'mkdir -p rd-workflow-workspace-x && printf "x\n" > rd-workflow-workspace-x/note.md && git add -A'
# 목록 항목 바로 옆의 유사 접두사도 봅니다. 위 3e 는 어느 목록 항목의 접두사도 아니라서
# `/` 를 떼고 접두 비교하는 구현에서도 통과합니다 — 경계를 실제로 시험하려면 목록 항목
# (`.../backlog/`) 에서 `/` 만 뺀 문자열로 시작하는 경로가 필요합니다.
boundary_case "path-boundary 3f: 유사 접두사 backlog-x/ 는 backlog/ 가 아님" 2 \
  'mkdir -p rd-workflow-workspace/backlog-x && printf "x\n" > rd-workflow-workspace/backlog-x/note.md && git add -A'
git -C "$FX" reset --hard -q HEAD >/dev/null 2>&1

# --- §6 의 2: 해시 이식성 ---------------------------------------------------
# 없으면 새는 실수: 하위 디렉터리에서 호출하거나 특수문자 파일명이 섞이면 같은 트리가 다른
# 해시로 계산되어, 정상 발행이 "리뷰 종결 후 변경" 으로 오판됩니다.
printf 'x\n' > "$FX/src/a b.txt"
printf 'x\n' > "$FX/src/$(printf 'ta\tb').txt"
printf 'x\n' > "$FX/src/$(printf 'new\nline').txt"
printf 'x\n' > "$FX/src/한글-비ASCII.txt"
git -C "$FX" add -A >/dev/null 2>&1
git -C "$FX" commit -qm weird >/dev/null 2>&1
h_root="$(hash_of "$FX" HEAD)"
h_sub="$(sc_run "$FX" "$FX/src" "$FX/src" 'rd_protected_tree_hash HEAD')"
assert_eq "hash-portability 2a: repo root 와 하위 디렉터리 호출 결과가 동일" "$h_root" "$h_sub"
# 특수문자 파일명이 실제로 스트림에 들어갔는지 — 필터가 그런 레코드를 조용히 건너뛰면
# 여기서 걸립니다 (해시가 그대로면 그 파일은 판정 대상이 아니었다는 뜻입니다).
printf 'y\n' > "$FX/src/$(printf 'new\nline').txt"
git -C "$FX" add -A >/dev/null 2>&1
git -C "$FX" commit -qm weird2 >/dev/null 2>&1
assert_ne "hash-portability 2b: 개행 포함 파일명의 변경도 해시에 반영" "$h_root" "$(hash_of "$FX" HEAD)"

# --- §6 의 4: fail-closed + 제외 목록 exact-match ----------------------------
# 없으면 새는 실수: `ls-tree` 실패가 두 빈 해시의 일치로 둔갑해 게이트가 통째로 무력화되고
# (Git 버전·pathspec 지원 차이로 실제로 일어나는 경로입니다 — spec §2.2), 제외 목록이
# 조용히 넓어져 자동화의 입력이 되는 파일이 리뷰 없이 바뀔 수 있게 됩니다.

# ls-tree 실패 주입: PATH 앞단의 git shim 이 `ls-tree` 만 nonzero 로 만들고 나머지 인자는
# 그대로 실제 git 에 넘깁니다. 저장소를 훼손하지 않는 좁은 주입입니다.
SHIM_DIR="$(mktemp -d "$FX_ROOT/rd-shim.XXXXXX")" || { echo "test_pre_commit_archive_gate.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$SHIM_DIR" && -d "$SHIM_DIR" ]] || { echo "test_pre_commit_archive_gate.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
REAL_GIT="$(command -v git)"
cat > "$SHIM_DIR/git" <<SHIMEOF
#!/bin/bash
for _a in "\$@"; do
  if [[ "\$_a" == "ls-tree" ]]; then exit 128; fi
done
exec "$REAL_GIT" "\$@"
SHIMEOF
chmod +x "$SHIM_DIR/git"
shim_out="$(cd "$FX" && PATH="$SHIM_DIR:$PATH" bash "$_SC_RUNNER" "$FX" "$FX" 'rd_protected_tree_hash HEAD' 2>/dev/null)"
shim_rc=$?
rm -rf "$SHIM_DIR"
_ok=1
[[ "$shim_rc" != "0" ]] || _ok=0
[[ -z "$shim_out" ]] || _ok=0
assert_eq "fail-closed 4a: ls-tree 실패 시 빈 해시를 내지 않고 nonzero 로 차단" "1" "$_ok"

# 제외 목록 exact-match — spec §2.1 의 9개 항목(디렉터리 5·파일 4).
# 목록을 넓히려면 이 기대값을 함께 고쳐야 합니다. 실행 비트 검사는 설정·source 되는 조각을
# 걸러내지 못해 신뢰 경계를 강제하지 못하므로 쓰지 않습니다.
expected_record_paths="$(printf '%s\n' \
  "CURRENT_TASK.md" \
  "REQUEST.md" \
  "rd-workflow-workspace/.lifecycle/review-seals/" \
  "rd-workflow-workspace/.lifecycle/review-skip-audit.log" \
  "rd-workflow-workspace/.lifecycle/stage_metrics.tsv" \
  "rd-workflow-workspace/.lifecycle/task-state" \
  "rd-workflow-workspace/.lifecycle/team-prs.tsv" \
  "rd-workflow-workspace/backlog/" \
  "rd-workflow-workspace/handoffs/review_pipeline/" \
  "rd-workflow-workspace/raw-captures/" \
  "rd-workflow-workspace/reports/autopilot/" \
  "rd-workflow-workspace/reports/completions/" \
  "rd-workflow-workspace/reports/review-metrics/" \
  "rd-workflow-workspace/reports/reviews/" \
  "rd-workflow-workspace/reports/workflow-defects/")"
actual_record_paths="$(sc_run "$FX" "$FX" "$FX" 'printf "%s\n" "${RD_RECORD_PATHS[@]}"' | LC_ALL=C sort)"
# 이 검사는 값을 확인하는 것이 아니라 **tripwire** 입니다 (선행 change-spec §6-4).
# 목록에 항목을 더하려면 반드시 여기 기대값도 고쳐야 하므로, 제외 확대가 diff 에 두 번
# 나타나 리뷰어 눈에 띕니다. 「구현 상수를 그대로 베낀 기대값」 금지 규칙의 예외이며,
# 자동 생성으로 바꾸면 tripwire 로서의 목적이 사라집니다.
assert_eq "record-paths 4b: RD_RECORD_PATHS 가 change-spec §3.1 의 15개 항목과 정확히 일치(team-prs.tsv 는 publish-via-pull-request spec 3.1·D4, workflow-defects/ 는 publish-auto-defect-record spec D8, review-metrics/ 는 multi-agent-runner-support 구현 중 변경)" \
  "$expected_record_paths" "$actual_record_paths"

# 목록 밖 `.lifecycle/` 파일은 보호 대상이어야 합니다 — 바꾸면 해시가 바뀝니다.
h_before="$(hash_of "$FX" HEAD)"
printf 'hook input v2\n' > "$FX/rd-workflow-workspace/.lifecycle/hook-input.sh"
git -C "$FX" add -A >/dev/null 2>&1
git -C "$FX" commit -qm lifecycle-other >/dev/null 2>&1
assert_ne "record-paths 4c: 목록 밖 .lifecycle/ 파일 변경은 해시를 바꿈" "$h_before" "$(hash_of "$FX" HEAD)"
cleanup_fixture

# === parser-missing: 판정 프로그램이 없으면 통과하되 사실을 알린다 ===
# 이 hook 은 미종결이면 exit 0 으로 통과하는데, 판정 프로그램이 없어 판정하지 못한 경우도
# 같은 경로로 빠진다. 그대로 두면 아래 Source FR 검사가 통째로 생략된 사실이 아무 데도
# 남지 않는다. 통과 정책은 그대로 두고 경고만 관측되는지 확인한다.
# Source FR 은 실재하지 않는 경로로 둔다 — 파서가 있으면 해석 실패로 차단(exit 2)되고,
# 파서가 없으면 그 검사에 도달조차 못 한다. 두 상태의 차이가 이 케이스의 관찰 대상이다.
FX="$(make_fixture "rd-workflow-workspace/backlog/items/2026-01-01-nonexistent.md" "__NONE__" "-")" \
  || { echo "FAIL: parser-missing fixture 생성"; FAIL=$((FAIL+1)); }
_current_fixture="$FX"
rm -f "$FX/rd-workflow/scripts/hooks/_open_issues.awk"
run_hook "$FX"
assert_eq "parser-missing: 통과 정책은 유지 (exit 0)" "0" "$_hook_last_exit"
case "$_hook_last_err" in
  *"Source FR 검사를 건너뜁니다"*) assert_eq "parser-missing: 검사 생략 사실을 알린다" "1" "1" ;;
  *) assert_eq "parser-missing: 검사 생략 사실을 알린다" "경고 있음" "경고 없음 (stderr='${_hook_last_err}')" ;;
esac
case "$_hook_last_err" in
  *"_open_issues.awk"*) assert_eq "parser-missing: 찾은 경로를 보여준다" "1" "1" ;;
  *) assert_eq "parser-missing: 찾은 경로를 보여준다" "경로 있음" "경로 없음" ;;
esac
cleanup_fixture

# --- 커밋 위치의 worktree 로 판정 (gate-hook-root-from-cwd) ---
# M(기본 체크아웃, hook 포함), W(M 의 worktree, 차단 조건의 REQUEST), O(다른 git 저장소).
# 없으면 새는 실수: hook 파일 위치(M)의 REQUEST 로만 판정해 W 의 아카이브 커밋을 놓치거나(C3·C3b·C7·C8),
# 무관한 다른 저장소 커밋을 M 기준으로 막는 것(C6·C7b). 기존 시나리오(git 아닌 fixture, cwd 없음)가 none 경계의 회귀 확인이다.
GT_ROOT=""; GT_M=""; GT_W=""; GT_O=""
# make_git_fx <M 도 차단 조건이면 1>
make_git_fx() {
  local m_block="${1:-0}" g="git -c user.name=t -c user.email=t@t -c commit.gpgsign=false"
  GT_ROOT="$(mktemp -d "$FX_ROOT/rd-ag-wt.XXXXXX")" || return 1
  _current_fixture="$GT_ROOT"
  GT_M="$GT_ROOT/M"; GT_W="$GT_ROOT/W"; GT_O="$GT_ROOT/O"
  mkdir -p "$GT_M" "$GT_O" || return 1
  fx_clone "$FX_BASE" "$GT_M" || return 1
  printf '%s\n' "# Change Request" "" "## Task Type" "change" > "$GT_M/REQUEST.md"
  if [[ "$m_block" == 1 ]]; then
    printf '%s\n' "# Change Request" "" "## Source FR" '`'"$ITEM"'`' > "$GT_M/REQUEST.md"
    mkdir -p "$GT_M/$(dirname "$ITEM")"; printf '%s\n' "# fr item" "- status: idea" > "$GT_M/$ITEM"
  fi
  $g -C "$GT_M" init -q . >/dev/null 2>&1 || return 1
  $g -C "$GT_M" add -A >/dev/null 2>&1 && $g -C "$GT_M" commit -q -m init >/dev/null 2>&1 || return 1
  $g -C "$GT_M" worktree add -q "$GT_W" -b w >/dev/null 2>&1 || return 1
  printf '%s\n' "# Change Request" "" "## Source FR" '`'"$ITEM"'`' > "$GT_W/REQUEST.md"
  mkdir -p "$GT_W/$(dirname "$ITEM")" "$GT_W/sub"; printf '%s\n' "# fr item" "- status: idea" > "$GT_W/$ITEM"
  $g -C "$GT_O" init -q . >/dev/null 2>&1 || return 1
}
# run_git_scenario <번호> <이름> <hook 루트> <입력 cwd> <명령> <기대 exit> <stderr 에 있어야 할 문자열(-=검사안함)> <없어야 할 문자열(-=검사안함)>
run_git_scenario() {
  local num="$1" name="$2" hroot="$3" cwd="$4" cmd="$5" expected="$6" want="$7" unwant="$8" ok=1
  _hook_last_exit=0
  _hook_last_err="$(printf '{"cwd":"%s","tool_input":{"command":"%s"}}' "$cwd" "$cmd" | \
    bash "$hroot/rd-workflow/scripts/hooks/pre_commit_archive_gate.sh" 2>&1 >/dev/null)" || _hook_last_exit=$?
  [[ "$_hook_last_exit" == "$expected" ]] || ok=0
  if [[ "$want" != "-" ]]; then case "$_hook_last_err" in *"$want"*) ;; *) ok=0 ;; esac; fi
  if [[ "$unwant" != "-" ]]; then case "$_hook_last_err" in *"$unwant"*) ok=0 ;; esac; fi
  if [[ "$ok" == 1 ]]; then
    echo "[PASS] scenario ${num}: ${name} (exit=$_hook_last_exit)"; PASS=$((PASS + 1))
  else
    echo "[FAIL] scenario ${num}: ${name} — expected exit=$expected actual=$_hook_last_exit want='${want}' unwant='${unwant}' err=[${_hook_last_err}]" >&2
    FAIL=$((FAIL + 1))
  fi
}
if make_git_fx 0; then
  run_git_scenario C3 "M 의 hook, cwd=W → W 의 REQUEST 로 차단, 셸이 W 최상위라 cd 줄 없음" "$GT_M" "$GT_W" "git commit -m x" 2 "판정 기준 worktree: " "실행하세요: cd"
  run_git_scenario C3b "M 의 hook, cwd=W/sub, cd .. && git commit → 차단" "$GT_M" "$GT_W/sub" "cd .. && git commit -m x" 2 "판정 기준 worktree: " -
  run_git_scenario C4 "W 의 hook, cwd=W → 차단, 판정 기준 줄 없음" "$GT_W" "$GT_W" "git commit -m x" 2 "done/dropped 필요" "판정 기준 worktree"
  run_git_scenario C7 "M 의 hook, M 통과 + W 차단 두 루트 → 차단" "$GT_M" "$GT_M" "git -C $GT_M commit -m a; git -C $GT_W commit -m b" 2 "판정 기준 worktree: " -
  run_git_scenario C7b "M 의 hook, 다른 저장소 후보를 걸러 내고 W 차단" "$GT_M" "$GT_M" "git -C $GT_O commit -m a; git -C $GT_W commit -m b" 2 "판정 기준 worktree: " -
  run_git_scenario C8 "M 의 hook, 없는 폴더 W/new 커밋 → 차단" "$GT_M" "$GT_M" "git -C $GT_W/new commit -m a" 2 "판정 기준 worktree: " -
else
  echo "[FAIL] scenario C3~C8: git fixture 생성 실패" >&2; FAIL=$((FAIL + 1))
fi
cleanup_fixture
if make_git_fx 1; then
  run_git_scenario C6 "M 의 hook, cwd=다른 저장소 평범한 git commit → 통과(M 이 차단 조건이어도)" "$GT_M" "$GT_O" "git commit -m x" 0 - -
  # 이동 안내(gate-retarget-cd-hint) — 안내 명령은 상대 경로라 셸이 판정한 worktree 최상위에 있어야 한다.
  # 없으면 새는 실수: 판정 기준 줄 조건(hook 위치와 다를 때)에 묶어 셸이 W 인 채 M 이 막히면 안내가 빠지는 것(C9),
  # 경로를 인용하지 않아 붙여 넣은 cd 가 다른 곳으로 가거나 경로 안의 $·백틱을 실행하는 것(C10).
  _gt_m_phys="$(cd -P "$GT_M" && pwd -P)"
  run_git_scenario C9 "M 의 hook, cwd=W, git -C M commit → M 차단, 판정 기준 줄 없이 cd M 안내" "$GT_M" "$GT_W" "git -C $GT_M commit -m x" 2 \
    "실행하세요: cd $(printf '%q' "$_gt_m_phys")" "판정 기준 worktree"
  GT_X="$GT_ROOT/x d\$HOME\`touch PWNED\`"
  if git -C "$GT_M" worktree add -q "$GT_X" -b x >/dev/null 2>&1 && mkdir -p "$GT_X/sub"; then
    run_git_scenario C10 "M 의 hook, cwd=특수문자 경로 X/sub → X 차단" "$GT_M" "$GT_X/sub" "git commit -m x" 2 "실행하세요: cd " -
    _cdline="$(printf '%s\n' "$_hook_last_err" | sed -n 's/^\[guard\] 위 안내의 명령은 판정한 worktree 최상위에서 실행하세요: //p')"
    _moved="$(cd "$GT_ROOT" && bash -c "$_cdline && pwd -P" 2>/dev/null)"
    if [[ -n "$_cdline" && "$_moved" == "$(cd -P "$GT_X" && pwd -P)" && ! -e "$GT_ROOT/PWNED" && ! -e "$GT_X/sub/PWNED" ]]; then
      echo "[PASS] scenario C10b: 붙여 넣은 cd 줄이 공백·\$·백틱 경로로 이동하고 경로 안 구문을 실행하지 않음"; PASS=$((PASS + 1))
    else
      echo "[FAIL] scenario C10b: 안내=[${_cdline}] 이동=[${_moved}]" >&2; FAIL=$((FAIL + 1))
    fi
  else
    echo "[FAIL] scenario C10: 특수문자 worktree 생성 실패" >&2; FAIL=$((FAIL + 1))
  fi
else
  echo "[FAIL] scenario C6: git fixture 생성 실패" >&2; FAIL=$((FAIL + 1))
fi
cleanup_fixture

# 보조: 복제 원본이 바뀌지 않았는지 (PASS 줄은 내지 않고 FAIL 만 냅니다)
[[ "$(fx_snap "$FX_BASE")" == "$FX_SNAP0" ]] || { echo "[FAIL] 복제 원본이 바뀜: FX_BASE" >&2; FAIL=$((FAIL + 1)); }
[[ "$(fx_snap "$GIT_SEED")" == "$GIT_SEED_SNAP0" ]] || { echo "[FAIL] 복제 원본이 바뀜: GIT_SEED" >&2; FAIL=$((FAIL + 1)); }

echo ""
echo "pre_commit_archive_gate: PASS=$PASS FAIL=$FAIL"
[[ "$FAIL" == 0 ]] && exit 0 || exit 1
