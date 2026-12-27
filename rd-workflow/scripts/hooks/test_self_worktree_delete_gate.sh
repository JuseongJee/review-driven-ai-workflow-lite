#!/bin/bash
# test_self_worktree_delete_gate.sh — 세션 자기 worktree 삭제 차단 가드의 판정표 테스트.
# macOS /bin/bash 3.2 호환. fixture 는 mktemp -d 아래에만 만든다 (경로에 공백 포함).
# 케이스 설명 앞의 ID(B1 등)는 change spec 4절 단언 묶음과 짝이다.
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASH_BIN="/bin/bash"; [[ -x "$BASH_BIN" ]] || BASH_BIN="$(command -v bash)"
PASS=0; FAIL=0; T=""

source "$HOOK_DIR/../_rd_core_common.sh"
if [[ "$RD_CORE_PLATFORM" != darwin-arm64 ]]; then
  echo "env-skip: test_self_worktree_delete_gate.sh — rd-core 바이너리가 없는 플랫폼(${RD_CORE_PLATFORM})" >&2
  exit 0
fi

RD_GUARD_BLOCK_LOG="$(mktemp -t rd-guard-block-test.XXXXXX 2>/dev/null)" || RD_GUARD_BLOCK_LOG="/dev/null"
export RD_GUARD_BLOCK_LOG
cleanup() {
  [[ -n "$T" && -d "$T" ]] && rm -rf "$T"
  [[ "$RD_GUARD_BLOCK_LOG" == "/dev/null" ]] || rm -f "$RD_GUARD_BLOCK_LOG"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

ok()  { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "  FAIL: $*" >&2; }

# mkjson <cmd> <cwd|__NONE__>
mkjson() {
  if [[ "$2" == "__NONE__" ]]; then
    printf '{"tool_name":"Bash","session_id":"t","tool_input":{"command":%s}}' "$(rd_json_str "$1")"
  else
    printf '{"tool_name":"Bash","session_id":"t","cwd":%s,"tool_input":{"command":%s}}' "$(rd_json_str "$2")" "$(rd_json_str "$1")"
  fi
}

T="$(mktemp -d)" || { echo "mktemp 실패"; exit 1; }   # mktemp-scan: custom-handler
[[ -n "$T" && -d "$T" ]] || { echo "mktemp 경로 검증 실패"; exit 1; }   # mktemp-scan: custom-handler
B="$T/my repo"; M="$B/main"; R="$M/.worktrees/x"
mkfix() { # <루트> [common 포함 1|0]
  mkdir -p "$1/rd-workflow/scripts/hooks"
  cp "$HOOK_DIR/self_worktree_delete_gate.sh" "$HOOK_DIR/_delete_scan.awk" "$1/rd-workflow/scripts/hooks/"
  if [[ "${2:-1}" == 1 ]]; then
    cp "$HOOK_DIR/_guard_common.sh" "$HOOK_DIR/_hook_input.sh" "$1/rd-workflow/scripts/hooks/"
    cp "$HOOK_DIR/../_state_common.sh" "$HOOK_DIR/../_rd_core_common.sh" "$1/rd-workflow/scripts/"
    cp -R "$HOOK_DIR/../rd-core-bin" "$1/rd-workflow/scripts/rd-core-bin"
  fi
}
mkfix "$R"
mkfix "$M/.worktrees/x-old"
mkdir -p "$M/.worktrees/x-old" "$M/.worktrees/proto-y" "$R/node_modules"
ln -s "$M" "$B/alias"
S="$T/solo"; mkfix "$S"; git init -q "$S" 2>/dev/null
# 실제 git worktree fixture (B20·P11·M3). 기본 체크아웃 경로에 공백을 넣는다.
GM="$T/git main"; GW="$GM/.worktrees/w"
git init -q "$GM" 2>/dev/null && git -C "$GM" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init 2>/dev/null \
  && git -C "$GM" worktree add -q --detach "$GW" 2>/dev/null && git -C "$GM" worktree add -q --detach "$GM/.worktrees/w2" 2>/dev/null \
  && mkfix "$GW" || bad "환경: git worktree fixture 를 만들지 못했습니다"
# 끝 이름이 같은 worktree 가 둘(.worktrees/w = 세션, w = 다른 worktree)이면 git 은 축약 대신 정확한 경로를 지운다 (P12).
GM2="$T/git two"; GW2="$GM2/.worktrees/w"
git init -q "$GM2" 2>/dev/null && git -C "$GM2" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init 2>/dev/null \
  && git -C "$GM2" worktree add -q --detach "$GW2" 2>/dev/null && git -C "$GM2" worktree add -q --detach "$GM2/w" 2>/dev/null \
  && mkfix "$GW2" || bad "환경: 끝 이름이 겹치는 git worktree fixture 를 만들지 못했습니다"
GATE="rd-workflow/scripts/hooks/self_worktree_delete_gate.sh"

LAST_ERR=""
# run_case <기대rc> <설명> <cwd> <cmd> [루트=$R]
run_case() {
  local want="$1" desc="$2" cwd="$3" cmd="$4" root="${5:-$R}" json rc
  json="$(mkjson "$cmd" "$cwd")"
  if [[ "$cwd" == "__NONE__" ]]; then
    LAST_ERR="$(cd "$root" && printf '%s' "$json" | "$BASH_BIN" "$root/$GATE" 2>&1 >/dev/null)"; rc=$?
  else
    LAST_ERR="$(printf '%s' "$json" | "$BASH_BIN" "$root/$GATE" 2>&1 >/dev/null)"; rc=$?
  fi
  if [[ "$rc" -eq "$want" ]]; then ok; else bad "$desc — 기대 $want, 실제 $rc / cmd=[$cmd]${LAST_ERR:+ / $LAST_ERR}"; fi
}
block() { run_case 2 "$1" "$R" "$2"; }
pass()  { run_case 0 "$1" "$R" "$2"; }

: > "$RD_GUARD_BLOCK_LOG" 2>/dev/null || true
block "B1" "/usr/bin/trash \"$R\" && git -C \"$M\" worktree prune"
B1_ERR="$LAST_ERR"
if [[ "$RD_GUARD_BLOCK_LOG" != "/dev/null" ]]; then
  n="$(grep -c 'self_worktree_delete_gate.sh.*reason=self_worktree_delete_gate.self-delete' "$RD_GUARD_BLOCK_LOG")"
  [[ "$n" == 1 && "$(wc -l < "$RD_GUARD_BLOCK_LOG" | tr -d ' ')" == 1 ]] && ok || bad "A5: 차단 로그 줄 수 n=$n"
fi
case "$B1_ERR" in *"$R"*"지우려던 대상:"*"rd task list"*) ok ;; *) bad "M1: 문구 누락 [$B1_ERR]" ;; esac

block "B2a" "M=\"$M\"; cd \"\$M\" && /usr/bin/trash \"\$M/.worktrees/x\""
block "B2b" "W=\"$R\"; /usr/bin/trash \"\$W\""
block "B3" "cd \"$M\" && git worktree remove .worktrees/x 2>&1 | head -5"
block "B4" "cd \"$M\" && git worktree remove --force \"$R\""
block "B5a" "trash \"$M/.worktrees\""
block "B5b" "trash \"$M\""
block "B6a" "trash ."
block "B6b" "rm -rf \"\$PWD\""
block "B7a" "trash '$R'"
block "B7b" "W='$R'; trash \"\$W\""
block "B8a" "trash \"$R/\""
block "B8b" "trash \"$R/../x\""
block "B9" "trash \"$T/my repo/alias/.worktrees/x\""
block "B10" "cd \"$R/missing\"; trash ."
block "B16" "cd \"$R/missing\" && true; trash ."
block "B17a" $'r\\\nm -rf .'
block "B17b" $'rm\\\n -rf .'
block "B18" "cd -- \"$M\" && trash .worktrees/x"
# 이름 바로 뒤에 리다이렉션이 붙은 호출도 빠른 종료를 지나야 한다.
block "B19" "rm</dev/null -rf \"\$PWD\""
# git 은 worktree 경로의 끝 구성 요소(유일하면)로도 대상을 찾는다.
run_case 2 "B20" "$GW" "git -C \"$GM\" worktree remove --force w" "$GW"
run_case 0 "P11" "$GW" "git -C \"$GM\" worktree remove --force w2" "$GW"
run_case 0 "P12" "$GW2" "git -C \"$GM2\" worktree remove --force w" "$GW2"
# 파이프라인 안의 cd 는 밖으로 나가지 않는다. `&&` 로 이어 실패 경로 규칙과 분리해 격리만 본다.
block "B11" "cd \"$R/node_modules\" | cat && trash ."
block "B12" "W=\"$R\"; (W=\"$R-old\"); trash \"\$W\""
block "B13a" '"rm" -rf .'
block "B13b" 'r\m -rf .'
block "B14" "{ cd \"$M\"; trash .worktrees/x; }"
run_case 2 "B15" "__NONE__" "trash ."

pass "P1a" "trash \"$R/node_modules\""
pass "P1b" "rm -rf build"
pass "P2" "trash \"$R-old\""
# 루트 이름이 대상 이름으로 시작하는 쪽(루트 x-old, 대상 x)이 문자열 접두 비교의 실제 오탐 방향이다.
run_case 0 "P2b" "$M/.worktrees/x-old" "trash \"$R\"" "$M/.worktrees/x-old"
pass "P3a" "git worktree remove --force \"$M/.worktrees/proto-y\""
run_case 0 "P3b" "$M" "trash .worktrees/x-old"
pass "P4a" 'trash $UNKNOWN'
pass "P4b" 'rm -rf $(git rev-parse --show-toplevel)'
pass "P5" "git rm -r --cached ."
pass "P6a" "echo 'trash $R'"
pass "P6b" "printf '%s' \"rm -rf $R\""
# 인용 없이 단어로 나뉜 문구도 명령 위치가 아니면 삭제가 아니다.
pass "P6c" "echo trash \"$R\""
pass "P6d" "printf '%s\\n' rm -rf \"$R\""
# 본문 경로를 인용해 둔다 — 인용이 없으면 공백 경로가 두 단어로 나뉘어 heredoc 건너뛰기를 지워도 막히지 않는다.
pass "P7" $'cat > f.txt <<\'EOF\'\ntrash "'"$R"$'"\nEOF'
pass "P8" "cd \"$R/node_modules\" && trash ."
pass "P10" "cd \"$R/node_modules\" && true && trash ."
pass "P9" "W=\"$R-old\"; (W=\"$R\"); trash \"\$W\""
# 빠른 종료 통과 케이스 (tool_input 앞쪽 필드의 worktree 문구는 무시)
pass "Q1" "ls -la"
# Q2: 큰 명령에서 빠른 종료 비용이 선형인지. bash 3.2 의 ${v//패턴/} 로 정규화하면 8KB 에 약 10초가
# 걸려 모든 큰 heredoc 명령에서 hook 이 멈췄다(구현 중 실측). 정상은 수십 ms 이므로 5초로 가른다.
_q2="cat > f.txt <<'EOF'"$'\n'; while [[ ${#_q2} -lt 12000 ]]; do _q2+="echo \"a \\\$b 'c'\" >> log"$'\n'; done; _q2+="EOF"
# 입력 JSON 만들기(rd_json_str 도 bash 3.2 에서 입력 길이에 느리다)는 시간에서 뺀다 — hook 실행만 잰다.
_q2json="$(mkjson "$_q2" "$R")"
_s=$SECONDS; printf '%s' "$_q2json" | "$BASH_BIN" "$R/$GATE" >/dev/null 2>&1; _q2rc=$?; _q2t=$((SECONDS - _s))
[[ $_q2rc -eq 0 ]] && ok || bad "Q2 — 기대 0, 실제 $_q2rc"
[[ $_q2t -lt 5 ]] && ok || bad "Q2: 12KB 명령에 ${_q2t}초"

# AC4(빠른 종료)는 판정 결과가 아니라 비용의 차이라 이 판정표로 관찰할 수 없다. 빠른 종료가
# 너무 좁아지는 회귀는 B13·B17 이 잡고, 비용은 mutation 보고의 실측으로 남긴다.

# M3: 안내의 정리 명령을 그대로 붙여 넣으면 (공백 경로라도) 기본 체크아웃으로 이동한다.
run_case 2 "M3" "$GW" "trash ." "$GW"
_m3="$(printf '%s\n' "$LAST_ERR" | sed -n 's/^ *\(cd .*\) && bash rd-workflow\/scripts\/rd task list$/\1/p')"
_m3d="$( (eval "$_m3" && pwd -P) 2>/dev/null )"
[[ -n "$_m3" && "$_m3d" == "$(cd "$GM" && pwd -P)" ]] && ok || bad "M3: 안내 명령 [$_m3] 이 기본 체크아웃으로 가지 않음 (도착: $_m3d)"

# U: UTF-8 로캘에서 기호 바로 뒤에 한글이 오는 명령. 해석기를 C 로캘로 부르지 않으면 awk 가
# rc=2(towc: multibyte conversion failure)로 죽어 가드가 통과시켰다. 실행 환경의 로캘과 무관하게
# 재현되도록 UTF-8 로캘을 명시한다.
U8=en_US.UTF-8
LC_ALL=$U8 block "U1" "trash \"$R\" ~주성/x"
LC_ALL=$U8 block "U2" "echo x >메모.txt; trash \"$R\""
# 한국어가 든 세션 루트의 판정은 로캘을 바꾼 뒤에도 같다.
K="$T/한글 저장소/.worktrees/작업"; mkfix "$K"
LC_ALL=$U8 run_case 2 "U3" "$K" "trash \"$T/한글 저장소\"" "$K"
LC_ALL=$U8 run_case 0 "U4" "$K" "trash \"$T/한글 저장소/.worktrees/작업-old\" ~/문서" "$K"

# N: 해석기가 해석 불가(3)가 아닌 코드로 죽으면 통과하되 세션마다 한 번 화면 알림을 낸다.
# 이번 결함처럼 해석기가 죽는 입력은 고친 뒤 남아 있지 않으므로 죽는 해석기로 바꿔 끼운다.
NB="$T/notice"; mkfix "$NB"; mkdir -p "$T/ntmp"
printf 'BEGIN { print "awk: \\"boom\\"" > "/dev/stderr"; exit 2 }\n' > "$NB/rd-workflow/scripts/hooks/_delete_scan.awk"
_njson="$(mkjson "trash \"$NB\"" "$NB")"
_n1="$(printf '%s' "$_njson" | TMPDIR="$T/ntmp" "$BASH_BIN" "$NB/$GATE" 2>/dev/null)"; _n1rc=$?
[[ $_n1rc -eq 0 ]] && ok || bad "N1 — 기대 0, 실제 $_n1rc"
case "$_n1" in '{"systemMessage":"[guard] '*'(종료 코드 2, awk: \"boom\")'*'다시 알리지 않습니다."}') ok ;; *) bad "N1: 알림 누락 [$_n1]" ;; esac
if command -v python3 >/dev/null 2>&1; then
  printf '%s' "$_n1" | python3 -I -c 'import json,sys; json.load(sys.stdin)' 2>/dev/null && ok || bad "N1: 알림이 JSON 이 아님 [$_n1]"
fi
_n2="$(printf '%s' "$_njson" | TMPDIR="$T/ntmp" "$BASH_BIN" "$NB/$GATE" 2>/dev/null)"; _n2rc=$?
[[ $_n2rc -eq 0 && -z "$_n2" ]] && ok || bad "N2: 같은 세션의 두 번째 알림 — rc=$_n2rc [$_n2]"
# N4: 임시 폴더에 표시를 만들 수 없어도(부모 없는 TMPDIR) 첫 알림은 낸다.
_n4="$(printf '%s' "$_njson" | TMPDIR="$T/none/tmp" "$BASH_BIN" "$NB/$GATE" 2>/dev/null)"; _n4rc=$?
case "$_n4rc:$_n4" in *'다시 알리지 않습니다'*) bad "N4: 표시를 못 만들었는데 다시 알리지 않는다고 안내 [$_n4]" ;; '0:{"systemMessage":"[guard] '*) ok ;; *) bad "N4: 표시를 못 만들 때 알림 누락 — rc=$_n4rc [$_n4]" ;; esac
# N3: 해석 불가(3, 닫히지 않은 따옴표)는 해석기 결함이 아니므로 알림 없이 통과한다.
mkdir -p "$T/ntmp3"
_n3="$(mkjson "trash \"$R" "$R" | TMPDIR="$T/ntmp3" "$BASH_BIN" "$R/$GATE" 2>/dev/null)"; _n3rc=$?
[[ $_n3rc -eq 0 && -z "$_n3" ]] && ok || bad "N3: 닫히지 않은 따옴표 — rc=$_n3rc [$_n3]"

# M2: 기본 체크아웃 자체
run_case 2 "M2" "$S" "trash \"$S\"" "$S"
case "$LAST_ERR" in *"기본 체크아웃입니다"*) ok ;; *) bad "M2: 문구 누락 [$LAST_ERR]" ;; esac

echo "test_self_worktree_delete_gate: PASS=$PASS FAIL=$FAIL"
[[ "$FAIL" -eq 0 ]]
