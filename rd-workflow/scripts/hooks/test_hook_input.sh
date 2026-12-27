#!/bin/bash
# test_hook_input.sh — hook 입력 읽기(rd-hook-input 바이너리)의 셸 배선 검증.
# macOS /bin/bash 3.2 호환 (globstar/extglob 불사용).
#
# 확인하는 것:
#   W1 배선·rd_json_str 왕복 — 따옴표·역슬래시·개행·$(…) 가 든 값이 셸 변수까지 바이트 그대로 오는지
#   W2 fail-closed       — 해석할 수 없는 입력에서 extract_json_field 가 막는지
#   U1 쓸 수 없음        — 바이너리가 없을 때 hook 이 통과하며 알림을 세션마다 한 번 내는지
#   U2 규약 번호 불일치  — 사유 문구와 load 상태(78)가 보관되는지
#   W3 Rosetta           — HOSTTYPE=x86_64 인 darwin bash 에서도 arm64 바이너리로 가드가 도는지
#   W4 줄바꿈 정규화     — `* text eol=lf` 저장소에 커밋해도 바이너리 바이트가 그대로인지(rd-core-bin/.gitattributes)
#   W5 상대 경로 source  — 상대 경로로 source 한 뒤 cd 한 사용자 hook 이 입력을 읽고 바이너리를 부르는지
#   W6 점이 든 키       — hook_input_bool_true 가 키를 나누지 않고 tool_input 의 그 키 하나를 보는지
#   W7 스칼라·거짓·NUL  — 숫자 필드가 이관 전처럼 나오는지, 입력 오류도 거짓(1)인지, NUL 값 필드를 막는지
# 모든 단언은 ok/bad 로 세고 셸을 끝내지 않는다. 앞 단언이 실패해도 뒤 단언까지 실행된다.
# 실행 가능한 바이너리가 필요한 W1·W2·W3·W5·W6·W7·U2 는 darwin-arm64 가 아니면 env-skip 한다. U1·W4 는 모든 플랫폼에서 돈다.
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS_DIR="$(cd "$HOOK_DIR/.." && pwd)"
# macOS Bash 3.2 경로를 실제로 검증한다 — PATH 의 bash 는 3.2 가 아닐 수 있다.
BASH_BIN="/bin/bash"
[[ -x "$BASH_BIN" ]] || BASH_BIN="$(command -v bash)"
PASS=0
FAIL=0

# 플랫폼·rd_json_str 는 제품 헬퍼를 그대로 쓴다.
# shellcheck disable=SC1091
source "$SCRIPTS_DIR/_rd_core_common.sh"
HAVE_BIN=0
[[ "$RD_CORE_PLATFORM" == "darwin-arm64" ]] && HAVE_BIN=1

# 이 테스트는 실제 차단 hook 을 부른다. 운영 감사 로그를 오염시키지 않게 임시 경로로 돌린다.
RD_GUARD_BLOCK_LOG="$(mktemp -t rd-guard-block-test.XXXXXX 2>/dev/null)" \
  || RD_GUARD_BLOCK_LOG="/dev/null"
export RD_GUARD_BLOCK_LOG

# 이 테스트가 만든 표시 디렉터리만 지운다.
U1_MARK="${TMPDIR:-/tmp}/rd-core-off.thi-u1-$$"
U2_MARK="${TMPDIR:-/tmp}/rd-core-off.thi-u2-$$"
W3_MARK="${TMPDIR:-/tmp}/rd-core-off.thi-w3-$$"
cleanup() {
  rm -rf "$FX_ROOT"
  rmdir "$U1_MARK" "$U2_MARK" "$W3_MARK" 2>/dev/null
  [ "$RD_GUARD_BLOCK_LOG" = "/dev/null" ] || rm -f "$RD_GUARD_BLOCK_LOG"
}
# 임시 폴더는 모두 이 안에 만든다. 만드는 도중에 끊겨 경로를 아직 돌려받지 못한 것도 함께 지워진다.
FX_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/rd-thi.XXXXXX")" || { echo "test_hook_input.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
rmdir "$U1_MARK" "$U2_MARK" "$W3_MARK" 2>/dev/null

ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "  FAIL: $*" >&2; }
skip_nobin() { echo "env-skip: $1 — rd-core 바이너리가 없는 플랫폼(${RD_CORE_PLATFORM})" >&2; }

# make_tmpdir — 전역 TMPD 에 새 임시 디렉터리를 만든다.
make_tmpdir() {
  TMPD="$(mktemp -d "$FX_ROOT/rd-thi-fx.XXXXXX")" || { bad "환경: 임시 디렉터리 생성 실패 (TMPDIR='${TMPDIR:-}')"; return 1; }
  [[ -n "$TMPD" && -d "$TMPD" ]] || { bad "환경: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')"; return 1; }
  # hook 은 script_dir 을 `cd … && pwd` 로 계산하므로 `//` 가 접힌다. 기대 문자열도 같은 형태로 맞춘다.
  TMPD="$(cd "$TMPD" && pwd)" || { bad "환경: 임시 디렉터리 경로 정규화 실패"; return 1; }
}

# make_proj <바이너리 포함 1|0> — 전역 PROJ 에 임시 프로젝트를 만든다.
# hook 은 script_dir/../../.. 를 project_root 로 계산하므로 PROJ/rd-workflow/scripts 에 스크립트를 둔다.
make_proj() {
  local withbin="$1"
  make_tmpdir || return 1
  PROJ="$TMPD"
  mkdir -p "$PROJ/rd-workflow/scripts" || { bad "환경: 프로젝트 폴더 생성 실패"; return 1; }
  if [[ "$withbin" == 1 ]]; then
    rsync -a "$SCRIPTS_DIR/" "$PROJ/rd-workflow/scripts/" || { bad "환경: 스크립트 복사 실패"; return 1; }
  else
    rsync -a --exclude rd-core-bin "$SCRIPTS_DIR/" "$PROJ/rd-workflow/scripts/" || { bad "환경: 스크립트 복사 실패"; return 1; }
  fi
  printf '%s\n' "# Current Task" "" "## Status" "구현 중" > "$PROJ/CURRENT_TASK.md"
}

# run_hook <프로젝트> <hook 파일> <입력> [env 대입...] — LAST_OUT·LAST_RC 에 stdout 과 종료 코드를 담는다.
run_hook() {
  local proj="$1" hook="$2" input="$3"
  shift 3
  LAST_OUT="$(printf '%s' "$input" | env "$@" "$BASH_BIN" "$proj/rd-workflow/scripts/hooks/$hook" 2>/dev/null)"
  LAST_RC=$?
}

# --- W1 배선·rd_json_str 왕복 ---
echo "=== W1 배선·rd_json_str 왕복 ==="
if [[ "$HAVE_BIN" == 1 ]]; then
  if make_tmpdir; then
    W1_DIR="$TMPD"
    M="$W1_DIR/injected-mark"
    W1_VALUES=()
    W1_VALUES+=("it's")
    W1_VALUES+=('back\slash')
    W1_VALUES+=('a"b')
    W1_VALUES+=("l1
l2")
    W1_VALUES+=($'t\ta\x01b')
    W1_VALUES+=("한글 ✓")
    W1_VALUES+=('$(touch '"$M"')')
    W1_VALUES+=('`touch '"$M"'`')
    # 256자 조각 경계를 넘는 값(700자). 254~257·510~513번째 글자에 이스케이프 대상을 둔다.
    W1_LONG=""
    w1i=1
    while [[ "$w1i" -le 700 ]]; do
      case "$w1i" in
        254) W1_LONG="$W1_LONG"$'\x01' ;;
        255) W1_LONG="${W1_LONG}한" ;;
        256) W1_LONG="$W1_LONG\"" ;;
        257) W1_LONG="$W1_LONG\\" ;;
        510) W1_LONG="$W1_LONG\\" ;;
        511) W1_LONG="$W1_LONG"$'\n' ;;
        512) W1_LONG="$W1_LONG"$'\t' ;;
        513) W1_LONG="${W1_LONG}한" ;;
        700) W1_LONG="${W1_LONG}끝" ;;
        *) W1_LONG="${W1_LONG}x" ;;
      esac
      w1i=$((w1i + 1))
    done
    W1_VALUES+=("$W1_LONG")
    n=0
    for v in "${W1_VALUES[@]}"; do
      n=$((n+1))
      printf '{"tool_input":{"command":%s,"file_path":%s}}' "$(rd_json_str "$v")" "$(rd_json_str "$v")" \
        | "$BASH_BIN" -c 'source "$1/hooks/_hook_input.sh"; _hook_input=$(cat); hook_input_load; printf "%s\0%s" "$_hi_command" "$_hi_file_path"' _ "$SCRIPTS_DIR" \
        > "$W1_DIR/got.$n" 2>/dev/null
      printf '%s\0%s' "$v" "$v" > "$W1_DIR/exp.$n"
      if cmp -s "$W1_DIR/got.$n" "$W1_DIR/exp.$n"; then ok; else bad "W1 값 $n 왕복이 원래 값과 다릅니다"; fi
    done
    if [[ ! -e "$M" ]]; then ok; else bad "W1 주입 표식 없음 — 값 안의 명령이 실행됐습니다"; fi
  fi
else
  skip_nobin "W1 배선·rd_json_str 왕복"
fi

# --- W2 fail-closed ---
echo "=== W2 fail-closed ==="
if [[ "$HAVE_BIN" == 1 ]]; then
  if make_proj 1; then
    : > "$RD_GUARD_BLOCK_LOG"
    run_hook "$PROJ" implementation_gate.sh \
      '{"agent_type":"t","session_id":"thi-w2-'"$$"'","tool_name":"Write","tool_input":{"file_path":"'"$PROJ"'/src/x.md","content":"\udc00"}}'
    if [[ "$LAST_RC" == 2 ]]; then ok; else bad "W2 해석 불가 입력의 종료 코드 — 기대 2, 실제 $LAST_RC"; fi
    if tail -n1 "$RD_GUARD_BLOCK_LOG" 2>/dev/null | grep -q 'reason=extract_json_field\.undecodable'; then ok; else bad "W2 감사 로그에 reason=extract_json_field.undecodable 이 없습니다"; fi
  fi
else
  skip_nobin "W2 fail-closed"
fi

# --- W3 Rosetta: Apple Silicon 의 Rosetta bash 는 HOSTTYPE=x86_64 다 ---
echo "=== W3 Rosetta ==="
if [[ "$HAVE_BIN" == 1 ]]; then
  if make_proj 1; then
    W3_IN='{"agent_type":"t","session_id":"thi-w3-'"$$"'","tool_name":"Edit","tool_input":{"file_path":"'"$PROJ"'/CURRENT_TASK.md"}}'
    run_hook "$PROJ" implementation_gate.sh "$W3_IN" "OSTYPE=darwin26" "HOSTTYPE=x86_64"
    if [[ "$LAST_RC" == 2 ]]; then ok; else bad "W3 darwin-x86_64 bash 의 가드 차단 — 기대 2, 실제 $LAST_RC 출력: ${LAST_OUT:0:300}"; fi
  fi
else
  skip_nobin "W3 Rosetta"
fi

# --- W5 상대 경로 source: 사용자 hook 이 프로젝트 루트에서 상대 경로로 source 한 뒤 다른 폴더로 cd 한다 ---
echo "=== W5 상대 경로 source 뒤 cd ==="
if [[ "$HAVE_BIN" == 1 ]]; then
  if make_proj 1 && mkdir -p "$PROJ/sub"; then
    got="$(cd "$PROJ" && "$BASH_BIN" -c 'project_root="$PWD"; source rd-workflow/scripts/hooks/_guard_common.sh || exit 9; cd sub || exit 9; _hook_input="{\"tool_input\":{\"file_path\":\"CURRENT_TASK.md\"}}"; printf "<%s>" "$(extract_json_field file_path)"' 2>&1)"
    if [[ "$got" == "<CURRENT_TASK.md>" ]]; then ok; else bad "W5 _guard_common.sh 상대 경로 source → cd → extract_json_field — 기대 <CURRENT_TASK.md> / 실제 ${got:0:300}"; fi
    got="$(cd "$PROJ" && "$BASH_BIN" -c 'source rd-workflow/scripts/_rd_core_common.sh || exit 9; cd sub || exit 9; rd_core_run hook-input 2 check </dev/null >/dev/null 2>&1; printf "rc=%s" "$?"' 2>&1)"
    if [[ "$got" == "rc=0" ]]; then ok; else bad "W5 _rd_core_common.sh 상대 경로 source → cd → rd_core_run — 기대 rc=0 / 실제 ${got:0:300}"; fi
  fi
else
  skip_nobin "W5 상대 경로 source 뒤 cd"
fi

# --- W6 점이 든 키: 사용자 hook 의 hook_input_bool_true checks.enabled (옛 jq `.[$k]` 와 같은 판정) ---
echo "=== W6 점이 든 키 ==="
if [[ "$HAVE_BIN" == 1 ]]; then
  W6_OUT="$("$BASH_BIN" -c 'project_root="$1"; source "$1/hooks/_guard_common.sh" || exit 9
    for s in "{\"tool_input\":{\"checks.enabled\":true}}" "{\"tool_input\":{\"checks\":{\"enabled\":true}}}"; do
      _hook_input="$s"; hook_input_bool_true checks.enabled; printf "%s " "$?"
    done' _ "$SCRIPTS_DIR" 2>&1)"
  if [[ "$W6_OUT" == "0 1 " ]]; then ok; else bad "W6 hook_input_bool_true checks.enabled — 기대 「직접 키 0, 중첩만 1」(0 1) / 실제 ${W6_OUT:0:300}"; fi
else
  skip_nobin "W6 점이 든 키"
fi

# --- W7 사용자 hook 의 숫자 필드·거짓 반환·NUL 값 (이관 전 jq 경로와 같은 출력, NUL 은 막음) ---
echo "=== W7 스칼라·거짓·NUL ==="
if [[ "$HAVE_BIN" == 1 ]]; then
  W7_OUT="$("$BASH_BIN" -c 'project_root="$1"; source "$1/hooks/_guard_common.sh" || exit 9
    _hook_input="{\"tool_input\":{\"limit\":10,\"note\":\"a\\u0000b\"}}"
    printf "%s|%s|" "$(extract_json_field limit)" "$(_rd_guard_json_get .tool_input.limit tool_input.limit)"
    hook_input_bool_true note; printf "%s|" "$?"
    ( extract_json_field note >/dev/null 2>&1 ); printf "%s" "$?"' _ "$SCRIPTS_DIR" 2>&1)"
  if [[ "$W7_OUT" == "10|10|1|2" ]]; then ok; else bad "W7 숫자 필드·NUL 값 — 기대 10|10|1|2(extract·guard 숫자, bool_true 1, extract 차단 2) / 실제 ${W7_OUT:0:300}"; fi
else
  skip_nobin "W7 스칼라·거짓·NUL"
fi

# --- W8 Codex 입력 정규화: apply_patch → Edit, 패치의 모든 경로가 _hi_file_paths 로 온다 ---
echo "=== W8 Codex apply_patch 정규화 ==="
if [[ "$HAVE_BIN" == 1 ]]; then
  W8_OUT="$("$BASH_BIN" -c 'project_root="$1"; source "$1/hooks/_guard_common.sh" || exit 9
    _hook_input="{\"tool_name\":\"apply_patch\",\"tool_input\":{\"command\":\"*** Begin Patch\\n*** Add File: a.txt\\n+hi\\n*** Update File: b.txt\\n*** Move to: c.txt\\n*** End Patch\"}}"
    hook_input_load; printf "%s|%s|%s" "$_hi_tool_name" "$_hi_file_path" "$(printf "%s" "$_hi_file_paths" | tr "\n" ",")"' _ "$SCRIPTS_DIR" 2>&1)"
  if [[ "$W8_OUT" == "Edit|a.txt|a.txt,b.txt,c.txt" ]]; then ok; else bad "W8 apply_patch 정규화 — 기대 Edit|a.txt|a.txt,b.txt,c.txt / 실제 ${W8_OUT:0:300}"; fi
else
  skip_nobin "W8 Codex apply_patch 정규화"
fi

# --- W4 줄바꿈 정규화 (모든 플랫폼) ---
echo "=== W4 줄바꿈 정규화 ==="
W4_BIN="$SCRIPTS_DIR/rd-core-bin/rd-hook-input-darwin-arm64"
if [[ ! -f "$W4_BIN" ]]; then
  bad "W4 배포 바이너리가 없습니다: $W4_BIN"
elif make_tmpdir; then
  W4_REPO="$TMPD/r"
  w4git() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$W4_REPO" "$@"; }
  if mkdir -p "$W4_REPO/rd-workflow/scripts" \
     && w4git init -q \
     && printf '* text eol=lf\n' > "$W4_REPO/.gitattributes" \
     && cp -R "$SCRIPTS_DIR/rd-core-bin" "$W4_REPO/rd-workflow/scripts/" \
     && w4git add -A 2>/dev/null \
     && w4git -c user.name=t -c user.email=t@t commit -qm w4 >/dev/null 2>&1; then
    if w4git cat-file blob HEAD:rd-workflow/scripts/rd-core-bin/rd-hook-input-darwin-arm64 | cmp -s - "$W4_BIN"; then
      ok
    else
      bad "W4 \`* text eol=lf\` 저장소에 커밋한 바이너리가 원본과 다릅니다 — rd-core-bin/.gitattributes 를 확인하십시오"
    fi
  else
    bad "환경: W4 임시 저장소를 준비하지 못했습니다"
  fi
fi

# --- U1 쓸 수 없음 (모든 플랫폼) ---
echo "=== U1 쓸 수 없음 ==="
if make_proj 0; then
  U1_MSG="[rd-core] hook 가드가 꺼졌습니다 — rd-hook-input 바이너리가 없습니다 (${RD_CORE_PLATFORM}): ${PROJ}/rd-workflow/scripts/rd-core-bin/rd-hook-input-${RD_CORE_PLATFORM}. 지원 환경: macOS Apple Silicon."
  U1_JSON='{"systemMessage":"'"$U1_MSG"'"}'
  U1_IN='{"agent_type":"t","session_id":"thi-u1-'"$$"'","tool_name":"Edit","tool_input":{"file_path":"'"$PROJ"'/CURRENT_TASK.md"}}'
  run_hook "$PROJ" implementation_gate.sh "$U1_IN"
  if [[ "$LAST_RC" == 0 && "$LAST_OUT" == "$U1_JSON" ]]; then ok; else bad "U1 알림 — 기대 rc=0 + $U1_JSON / 실제 rc=$LAST_RC 출력: $LAST_OUT"; fi
  if [[ "$HAVE_BIN" == 1 ]]; then
    got="$(printf '%s' "$LAST_OUT" | rd_core_run hook-input 2 get systemMessage 2>/dev/null)"
    if [[ "$got" == "$U1_MSG" ]]; then ok; else bad "U1 알림 JSON 해석 — rd-hook-input get systemMessage 가 알림 문구를 내지 않았습니다: $got"; fi
  else
    skip_nobin "U1 알림 JSON 해석"
  fi
  run_hook "$PROJ" implementation_gate.sh "$U1_IN"
  if [[ "$LAST_RC" == 0 && -z "$LAST_OUT" ]]; then ok; else bad "U1 같은 세션 두 번째는 조용함 — rc=$LAST_RC 출력: $LAST_OUT"; fi

  U1_NOSID='{"agent_type":"t","tool_name":"Edit","tool_input":{"file_path":"'"$PROJ"'/CURRENT_TASK.md"}}'
  run_hook "$PROJ" implementation_gate.sh "$U1_NOSID"; r1="$LAST_RC"; o1="$LAST_OUT"
  run_hook "$PROJ" implementation_gate.sh "$U1_NOSID"
  if [[ "$r1" == 0 && "$LAST_RC" == 0 && "$o1" == "$U1_JSON" && "$LAST_OUT" == "$U1_JSON" ]]; then ok; else bad "U1 세션 id 없음 알림 — rc=$r1/$LAST_RC 출력: $o1 / $LAST_OUT"; fi

  U1B_IN='{"agent_type":"t","session_id":"thi-u1b-'"$$"'","tool_name":"Edit","tool_input":{"file_path":"'"$PROJ"'/CURRENT_TASK.md"}}'
  run_hook "$PROJ" implementation_gate.sh "$U1B_IN" "TMPDIR=$PROJ/없는폴더/x"
  if [[ "$LAST_RC" == 0 && "$LAST_OUT" == "$U1_JSON" ]]; then ok; else bad "U1 표시 불가 알림 — 기대 rc=0 + $U1_JSON / 실제 rc=$LAST_RC 출력: $LAST_OUT"; fi

  SS_OUT="$(printf '' | env "$BASH_BIN" "$PROJ/rd-workflow/scripts/hooks/session_start.sh" 2>/dev/null)"
  if printf '%s\n' "$SS_OUT" | grep -qxF -- "$U1_MSG" \
     && printf '%s\n' "$SS_OUT" | grep -qxF -- '[rd-core] 이 알림을 사용자에게 전하십시오.'; then
    ok
  else
    bad "U1 session_start 알림 — 알림 문구 줄 또는 전달 지시 줄이 없습니다: $SS_OUT"
  fi
fi

# --- U2 규약 번호 불일치 ---
echo "=== U2 규약 번호 불일치 ==="
if [[ "$HAVE_BIN" == 1 ]]; then
  if make_proj 1; then
    # sed -i.bak + rm 은 BSD(macOS)·GNU 양립 형태다. 접미사 없는 `sed -i` 는 BSD 에서 실패한다.
    sed -i.bak 's/^RD_HOOK_INPUT_ABI=2$/RD_HOOK_INPUT_ABI=99/' "$PROJ/rd-workflow/scripts/hooks/_hook_input.sh"
    rm -f "$PROJ/rd-workflow/scripts/hooks/_hook_input.sh.bak"
    if grep -q '^RD_HOOK_INPUT_ABI=99$' "$PROJ/rd-workflow/scripts/hooks/_hook_input.sh"; then ok; else bad "환경: 복사본의 RD_HOOK_INPUT_ABI 를 99 로 바꾸지 못했습니다"; fi
    BIG="$(head -c 200000 /dev/zero | tr '\0' 'x')"
    U2_IN='{"agent_type":"t","session_id":"thi-u2-'"$$"'","tool_name":"Write","tool_input":{"file_path":"'"$PROJ"'/src/x.md","content":"'"$BIG"'"}}'
    run_hook "$PROJ" implementation_gate.sh "$U2_IN"
    if [[ "$LAST_RC" == 0 ]]; then ok; else bad "U2 hook 종료 0 — 실제 $LAST_RC"; fi
    if [[ "$LAST_OUT" == *'(바이너리 2, 스크립트 99)'* && "$LAST_OUT" == *'템플릿 sync 를 다시 하십시오'* ]]; then ok; else bad "U2 불일치 사유 — systemMessage 에 규약 번호와 sync 안내가 없습니다: ${LAST_OUT:0:300}"; fi
    got="$(printf '%s' "$U2_IN" | "$BASH_BIN" -c 'source "$1/rd-workflow/scripts/hooks/_hook_input.sh"; _hook_input="$(cat)"; hook_input_load; printf "rc=%s load=%s" "$?" "$_hi_load_rc"' _ "$PROJ" 2>/dev/null)"
    if [[ "$got" == "rc=1 load=78" ]]; then ok; else bad "U2 load 상태 78 — 기대 rc=1 load=78 / 실제 $got"; fi
  fi
else
  skip_nobin "U2 규약 번호 불일치"
fi

echo "test_hook_input: PASS=$PASS FAIL=$FAIL"
[[ "$FAIL" -eq 0 ]]
