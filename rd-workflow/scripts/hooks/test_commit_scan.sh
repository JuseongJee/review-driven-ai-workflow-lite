#!/bin/bash
# test_commit_scan.sh — 커밋 판정 해석기(rd-commit-scan 바이너리)의 셸 배선 검증.
# macOS /bin/bash 3.2 호환 (globstar/extglob 불사용).
#
# 확인하는 것:
#   W1  공개 계약     — scan_command_commit 의 출력 형식과 반환 0
#   W1b 공개 반환 2   — 판정 불가를 내부 코드(1)가 아니라 2 로 돌려주는지
#   W2  eval 왕복     — 시작 위치의 `'`·`$(…)`·개행이 후보까지 바이트 그대로 오고 명령이 실행되지 않는지
#   W3  판정 불가 폴백 — 바이너리 1 을 쓸 수 없음으로 오인해 판정을 끄지 않는지
#   W3b 입력 오류 폴백 — 바이너리 65(내보낸 CDPATH 의 잘못된 UTF-8)도 폴백으로 가는지
#   W6  CDPATH 내보냄 — 내보내지 않은 셸 변수 CDPATH 로 판정이 바뀌지 않는지
#   W4  쓸 수 없음 hook — 바이너리가 없으면 hook 이 0 으로 끝나며 알림을 세션마다 한 번 내는지
#   W5  세션 시작 알림 — 두 줄 알림이 나오고, hook 입력 바이너리가 없으면 커밋 판정 줄은 없는지
# 모든 단언은 ok/bad 로 세고 셸을 끝내지 않는다. 앞 단언이 실패해도 뒤 단언까지 실행된다.
# rd-commit-scan 을 실행해야 하는 W1·W1b·W2·W3·W3b·W6·W4·W5 첫 단언은 darwin-arm64 가 아니면 env-skip 한다.
# W5 의 둘째 단언(rd-core-bin 전체 없음)은 모든 플랫폼에서 돈다.
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS_DIR="$(cd "$HOOK_DIR/.." && pwd)"
# macOS Bash 3.2 경로를 실제로 검증한다 — PATH 의 bash 는 3.2 가 아닐 수 있다.
BASH_BIN="/bin/bash"
[[ -x "$BASH_BIN" ]] || BASH_BIN="$(command -v bash)"
PASS=0
FAIL=0

# 바깥 환경의 CDPATH 가 판정에 끼지 않게 한다. 필요한 케이스가 직접 정한다.
unset CDPATH

# 플랫폼은 제품 헬퍼를 그대로 쓴다.
# shellcheck disable=SC1091
source "$SCRIPTS_DIR/_rd_core_common.sh"
HAVE_BIN=0
[[ "$RD_CORE_PLATFORM" == "darwin-arm64" ]] && HAVE_BIN=1

# 이 테스트는 실제 차단 hook 을 부른다. 운영 감사 로그를 오염시키지 않게 임시 경로로 돌린다.
RD_GUARD_BLOCK_LOG="$(mktemp -t rd-guard-block-test.XXXXXX 2>/dev/null)" \
  || RD_GUARD_BLOCK_LOG="/dev/null"
export RD_GUARD_BLOCK_LOG

# 이 테스트가 만든 표시 디렉터리만 지운다.
W4_MARK="${TMPDIR:-/tmp}/rd-core-off.tcs-w4-$$"
cleanup() {
  rm -rf "$FX_ROOT"
  rmdir "$W4_MARK" 2>/dev/null
  [ "$RD_GUARD_BLOCK_LOG" = "/dev/null" ] || rm -f "$RD_GUARD_BLOCK_LOG"
}
# 임시 폴더는 모두 이 안에 만든다. 만드는 도중에 끊겨 경로를 아직 돌려받지 못한 것도 함께 지워진다.
FX_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/rd-tcs.XXXXXX")" || { echo "test_commit_scan.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
rmdir "$W4_MARK" 2>/dev/null

ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "  FAIL: $*" >&2; }
skip_nobin() { echo "env-skip: $1 — rd-core 바이너리가 없는 플랫폼(${RD_CORE_PLATFORM})" >&2; }

# make_tmpdir — 전역 TMPD 에 새 임시 디렉터리를 물리 경로로 만든다.
# 바이너리는 경로를 물리 경로로 풀므로 기대 문자열도 같은 형태여야 한다(macOS 임시 폴더는 /var 가 /private/var 의 링크).
make_tmpdir() {
  TMPD="$(mktemp -d "$FX_ROOT/rd-tcs-fx.XXXXXX")" || { bad "환경: 임시 디렉터리 생성 실패 (TMPDIR='${TMPDIR:-}')"; return 1; }
  [[ -n "$TMPD" && -d "$TMPD" ]] || { bad "환경: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')"; return 1; }
  TMPD="$(cd -P "$TMPD" && pwd -P)" || { bad "환경: 임시 디렉터리 경로 정규화 실패"; return 1; }
}

# make_proj <rsync 제외 패턴 | ''> — 전역 PROJ 에 임시 프로젝트를 만든다.
# hook 은 script_dir/../../.. 를 project_root 로 계산하므로 PROJ/rd-workflow/scripts 에 스크립트를 둔다.
make_proj() {
  local excl="$1"
  make_tmpdir || return 1
  PROJ="$TMPD"
  mkdir -p "$PROJ/rd-workflow/scripts" || { bad "환경: 프로젝트 폴더 생성 실패"; return 1; }
  if [[ -n "$excl" ]]; then
    rsync -a --exclude "$excl" "$SCRIPTS_DIR/" "$PROJ/rd-workflow/scripts/" || { bad "환경: 스크립트 복사 실패"; return 1; }
  else
    rsync -a "$SCRIPTS_DIR/" "$PROJ/rd-workflow/scripts/" || { bad "환경: 스크립트 복사 실패"; return 1; }
  fi
  printf '%s\n' "# Current Task" "" "## Status" "구현 중" > "$PROJ/CURRENT_TASK.md"
}

# sh_guard <project_root> <본문> [인자...] — _guard_common.sh 를 source 한 /bin/bash 에서 본문을 실행한다.
# 본문의 $1.. 은 [인자...] 이다. LAST_OUT·LAST_ERR·LAST_RC 에 stdout·stderr·본문 마지막 명령의 종료 코드를 담는다.
sh_guard() {
  local root="$1" body="$2" errf
  shift 2
  errf="$ERRF"
  LAST_OUT="$("$BASH_BIN" -c 'project_root=$1; source "$2/hooks/_guard_common.sh"; shift 2; '"$body" _ "$root" "$SCRIPTS_DIR" "$@" 2>"$errf")"
  LAST_RC=$?
  LAST_ERR="$(cat "$errf")"
}

# run_hook <프로젝트> <hook 파일> <입력> [env 대입...] — LAST_OUT·LAST_RC 에 stdout 과 종료 코드를 담는다.
run_hook() {
  local proj="$1" hook="$2" input="$3"
  shift 3
  LAST_OUT="$(printf '%s' "$input" | env "$@" "$BASH_BIN" "$proj/rd-workflow/scripts/hooks/$hook" 2>/dev/null)"
  LAST_RC=$?
}

make_tmpdir || exit 1
T="$TMPD"
ERRF="$T/stderr.txt"
FALLBACK='스캐너 폴백(scan-unavailable)'

# --- W1·W1b 공개 계약 ---
echo "=== W1·W1b 공개 계약 ==="
if [[ "$HAVE_BIN" == 1 ]]; then
  sh_guard "$T" 'scan_command_commit "git -C /x commit -m m" /P; exit $?'
  W1_WANT="gate=1 uncertain=0 ncand=1"$'\n'"/x"
  if [[ "$LAST_RC" == 0 && "$LAST_OUT" == "$W1_WANT" ]]; then ok; else bad "W1 출력 — 기대 rc=0 + [$W1_WANT] / 실제 rc=$LAST_RC 출력: [$LAST_OUT]"; fi

  sh_guard "$T" 'scan_command_commit "git commit -m \"unclosed" /P; exit $?'
  if [[ "$LAST_RC" == 2 && -z "$LAST_OUT" ]]; then ok; else bad "W1b 판정 불가 — 기대 rc=2 + 빈 stdout / 실제 rc=$LAST_RC 출력: [$LAST_OUT]"; fi
else
  skip_nobin "W1·W1b"
fi

# --- W2 eval 왕복 ---
echo "=== W2 eval 왕복 ==="
if [[ "$HAVE_BIN" == 1 ]]; then
  # 시작 위치 문자열 자체에 `'`·`$(…)`·개행이 있다. rd_json_str → JSON → 바이너리 → _cs_cand_1 → eval 을 모두 거친다.
  W2_START="$T/a'b\$(touch $T/PWNED)"$'\n'"c"
  sh_guard "$T" '_commit_scan_run "git commit -m x" "$1"; rc=$?; if [[ "$_cs_cand_1" == "$1" ]]; then echo same; else echo "differ [$_cs_cand_1]"; fi; exit $rc' "$W2_START"
  if [[ "$LAST_RC" == 0 && "$LAST_OUT" == "same" ]]; then ok; else bad "W2 후보 왕복 — 기대 rc=0 + same / 실제 rc=$LAST_RC 출력: [$LAST_OUT]"; fi
  if [[ ! -e "$T/PWNED" ]]; then ok; else bad "W2 명령 주입 — eval 이 \$(touch …) 를 실행했습니다"; fi
  # `'` 없이 `$(…)` 만 있는 시작 위치. 호출부가 후보 값을 한 번 더 eval 하거나 eval 전에 펼치는 실수를 잡는다.
  W2B_START="$T/q\$(touch $T/PWNED2)"
  sh_guard "$T" '_commit_scan_run "git commit -m x" "$1"; rc=$?; if [[ "$_cs_cand_1" == "$1" ]]; then echo same; else echo "differ [$_cs_cand_1]"; fi; scan_command_commit "git commit -m x" "$1" | sed -n 2p; exit $rc' "$W2B_START"
  W2B_WANT="same"$'\n'"$W2B_START"
  if [[ "$LAST_RC" == 0 && "$LAST_OUT" == "$W2B_WANT" ]]; then ok; else bad "W2B 후보 왕복 — 기대 rc=0 + [$W2B_WANT] / 실제 rc=$LAST_RC 출력: [$LAST_OUT]"; fi
  if [[ ! -e "$T/PWNED2" ]]; then ok; else bad "W2B 명령 주입 — eval 이 \$(touch …) 를 실행했습니다"; fi
else
  skip_nobin "W2"
fi

# --- W3·W3b 판정 불가와 입력 오류는 폴백 ---
echo "=== W3·W3b 폴백 ==="
if [[ "$HAVE_BIN" == 1 ]]; then
  sh_guard "$T" 'commit_target_roots "git commit -m \"unclosed" w3; exit $?'
  if [[ "$LAST_ERR" == *"$FALLBACK"* && "$LAST_OUT" == "$T" ]]; then ok; else bad "W3 판정 불가 폴백 — 기대 stderr 에 [$FALLBACK] + stdout [$T] / 실제 stderr: [$LAST_ERR] stdout: [$LAST_OUT]"; fi

  sh_guard "$T" '( export CDPATH=$'"'"'/tmp/\xff'"'"'; commit_target_roots "git commit -m x" w3b ); exit $?'
  if [[ "$LAST_ERR" == *"$FALLBACK"* && "$LAST_OUT" == "$T" ]]; then ok; else bad "W3b 입력 오류 폴백 — 기대 stderr 에 [$FALLBACK] + stdout [$T] / 실제 stderr: [$LAST_ERR] stdout: [$LAST_OUT]"; fi
else
  skip_nobin "W3·W3b"
fi

# --- W6 CDPATH 는 내보낸 값만 본다 ---
echo "=== W6 CDPATH 내보냄 ==="
if [[ "$HAVE_BIN" == 1 ]]; then
  mkdir -p "$T/sub"
  sh_guard "$T" '( unset CDPATH; CDPATH=/tmp; scan_command_commit "cd sub && git commit -m x" "$1" ); exit $?' "$T"
  W6_WANT="gate=1 uncertain=0 ncand=1"$'\n'"$T/sub"
  if [[ "$LAST_RC" == 0 && "$LAST_OUT" == "$W6_WANT" ]]; then ok; else bad "W6 내보내지 않은 CDPATH — 기대 rc=0 + [$W6_WANT] / 실제 rc=$LAST_RC 출력: [$LAST_OUT]"; fi
  sh_guard "$T" '( unset CDPATH; CDPATH=/tmp; export CDPATH; scan_command_commit "cd sub && git commit -m x" "$1" ); exit $?' "$T"
  W6_HEAD="${LAST_OUT%%$'\n'*}"
  if [[ "$LAST_RC" == 0 && "$W6_HEAD" == "gate=1 uncertain=1 ncand=0" ]]; then ok; else bad "W6 내보낸 CDPATH — 기대 첫 줄 [gate=1 uncertain=1 ncand=0] / 실제 rc=$LAST_RC 출력: [$LAST_OUT]"; fi
else
  skip_nobin "W6"
fi

# --- W4 쓸 수 없음 hook ---
echo "=== W4 쓸 수 없음 hook ==="
if [[ "$HAVE_BIN" == 1 ]]; then
  if make_proj 'rd-commit-scan-*'; then
    W4_PREFIX='{"systemMessage":"[rd-core] 커밋 판정 가드가 꺼졌습니다 — rd-commit-scan 바이너리가 없습니다 ('
    W4_IN='{"session_id":"tcs-w4-'"$$"'","tool_input":{"command":"git commit -m x"}}'
    run_hook "$PROJ" pre_commit_archive_gate.sh "$W4_IN"
    if [[ "$LAST_RC" == 0 && "$LAST_OUT" == "$W4_PREFIX"* ]]; then ok; else bad "W4 알림 — 기대 rc=0 + [${W4_PREFIX}…] / 실제 rc=$LAST_RC 출력: [$LAST_OUT]"; fi
    run_hook "$PROJ" pre_commit_archive_gate.sh "$W4_IN"
    if [[ "$LAST_RC" == 0 && -z "$LAST_OUT" ]]; then ok; else bad "W4 같은 세션 두 번째는 조용함 — rc=$LAST_RC 출력: [$LAST_OUT]"; fi
  fi
else
  skip_nobin "W4"
fi

# --- W5 세션 시작 알림 ---
echo "=== W5 세션 시작 알림 ==="
if [[ "$HAVE_BIN" == 1 ]]; then
  if make_proj 'rd-commit-scan-*'; then
    SS_OUT="$(printf '' | env "$BASH_BIN" "$PROJ/rd-workflow/scripts/hooks/session_start.sh" 2>/dev/null)"
    if printf '%s\n' "$SS_OUT" | grep -q '^\[rd-core\] 커밋 판정 가드가 꺼졌습니다 — ' \
       && printf '%s\n' "$SS_OUT" | grep -qxF -- '[rd-core] 이 알림을 사용자에게 전하십시오.'; then
      ok
    else
      bad "W5 커밋 판정 알림 — 알림 줄 또는 전달 지시 줄이 없습니다: $SS_OUT"
    fi
  fi
else
  skip_nobin "W5 커밋 판정 알림"
fi
if make_proj 'rd-core-bin'; then
  SS_OUT="$(printf '' | env "$BASH_BIN" "$PROJ/rd-workflow/scripts/hooks/session_start.sh" 2>/dev/null)"
  if printf '%s\n' "$SS_OUT" | grep -q '^\[rd-core\] hook 가드가 꺼졌습니다 — ' \
     && ! printf '%s\n' "$SS_OUT" | grep -q '커밋 판정'; then
    ok
  else
    bad "W5 hook 가드 알림만 — hook 가드 줄이 없거나 커밋 판정 줄이 있습니다: $SS_OUT"
  fi
fi

echo "test_commit_scan: PASS=$PASS FAIL=$FAIL"
[[ "$FAIL" -eq 0 ]]
