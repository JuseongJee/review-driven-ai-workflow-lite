#!/usr/bin/env bash
# test_watchd.sh — 감시 데몬(watchd.py) 시험. 1부: 데몬 단독 (대역 scan.sh, 가짜 세션 소켓, 가짜 herdr·ps).
# 모든 사례는 임시 RD_WATCHD_HOME 을 쓰고, 띄운 데몬·가짜 소켓은 PID 로만 끝낸다.
# 2부(실제 사슬)는 이 파일 아래쪽에 있다.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WD="$SCRIPT_DIR/watchd.py"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
# self_test.sh 가 걸어 둔 격리를 이 시험만 푼다(자기 임시 홈을 쓴다).
unset RD_WATCHD_DISABLE
ORIG_PATH="$PATH"
EXTRA_PIDS=""

PASS=0; FAIL=0
pass() { PASS=$((PASS+1)); printf '  PASS: %s\n' "$1"; }
fail() {
  FAIL=$((FAIL+1)); printf '  FAIL: %s\n' "$1" >&2
  # 원인 확인용: 이 사례의 데몬 로그와 대역 호출 기록 끝부분
  [ -n "${HOME_W:-}" ] && { tail -n 5 "$HOME_W/daemon.log" 2>/dev/null | sed 's/^/    daemon.log: /' >&2; tail -n 6 "$REPO/.fake/calls" 2>/dev/null | sed 's/^/    calls: /' >&2; }
  return 0
}
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

# 유닉스 소켓 경로 길이 한도(약 104바이트) 안에 들어가도록 사례 폴더 이름을 짧게 둔다.
TMP="$(mktemp -d)" || { echo "test_watchd.sh: 임시 디렉터리 생성 실패 (mktemp)" >&2; exit 1; }
[[ -n "$TMP" && -d "$TMP" ]] || { echo "test_watchd.sh: 임시 디렉터리 검증 실패 ($TMP)" >&2; exit 1; }
TMP="$(cd "$TMP" && pwd -P)"
FAKE_PIDS=""
HOMES=""
cleanup() {
  local h p
  for h in $HOMES; do RD_WATCHD_HOME="$h" python3 -I "$WD" stop >/dev/null 2>&1 || true; done
  for p in $FAKE_PIDS $EXTRA_PIDS; do kill "$p" 2>/dev/null || true; done
  rm -rf "$TMP"
}
trap cleanup EXIT

# ---- 도우미
cnt() { local n; n="$(grep -c "$2" "$1" 2>/dev/null)"; echo "${n:-0}"; }
waitfor() { local t="$1" i=0; shift; while [ "$i" -lt $((t*5)) ]; do "$@" && return 0; sleep 0.2; i=$((i+1)); done; return 1; }
ge() { [ "$(cnt "$1" "$2")" -ge "$3" ]; }          # ge <파일> <패턴> <n>
has() { printf '%s' "$1" | grep -q -- "$2"; }
pyperm() { python3 -I -c "import os,sys;print(oct(os.stat(sys.argv[1]).st_mode & 0o777))" "$1"; }

# 가짜 세션 소켓 서버(받은 글을 recv 파일에 덧붙임. mode 파일이 reject 면 받지 않고 바로 연결을 닫음)
cat >"$TMP/fake_sock.py" <<'PYEOF'
import os, socket, sys
path, recv, modef = sys.argv[1:4]
if os.path.exists(path):
    os.unlink(path)
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(path)
s.listen(16)
while True:
    c, _ = s.accept()
    mode = open(modef).read().strip() if os.path.exists(modef) else "ok"
    if mode == "reject":
        c.close()
        continue
    c.settimeout(2)
    data = b""
    try:
        while True:
            d = c.recv(65536)
            if not d:
                break
            data += d
    except Exception:
        pass
    c.close()
    if data.strip():
        with open(recv, "ab") as f:
            f.write(data)
PYEOF

# new_case <이름> [IDLE_EXIT]: 임시 홈·저장소·가짜 도구·환경을 만든다.
new_case() {
  CASE="$TMP/$1"; mkdir -p "$CASE/bin" "$CASE/cfg" "$CASE/mgrp" "$CASE/prefs"
  REPO="$CASE/repo"; HOME_W="$CASE/h"; HOMES="$HOMES $HOME_W"
  git init -q "$REPO"
  mkdir -p "$REPO/rd-workflow/scripts/watchd" "$REPO/rd-workflow/scripts/lifecycle" "$REPO/.fake"
  F="$REPO/.fake"
  cat >"$REPO/rd-workflow/scripts/watchd/scan.sh" <<'EOS'
#!/usr/bin/env bash
F="$(pwd)/.fake"
if [ "${1:-}" = "--commit" ]; then
  echo "commit $2" >>"$F/calls"
  rc="$(cat "$F/commit_rc" 2>/dev/null || echo 0)"
  # 확정은 그 훑기가 낸 줄만 지운다(훑기 뒤에 새로 쓴 줄은 남는다).
  if [ "$rc" = 0 ] && [ -f "$F/lines.sent" ]; then
    cmp -s "$F/lines" "$F/lines.sent" && mv "$F/lines" "$F/lines.done"
    rm -f "$F/lines.sent"
  fi
  exit "$rc"
fi
echo "scan $*" >>"$F/calls"
while [ -f "$F/hold" ]; do sleep 0.1; done
[ -f "$F/scan_sleep" ] && sleep "$(cat "$F/scan_sleep")"
n="$(cat "$F/gen" 2>/dev/null || echo 0)"; n=$((n+1)); echo "$n" >"$F/gen"
echo "$n" >"$2"
rm -f "$F/lines.sent"
[ -f "$F/lines" ] && { cp "$F/lines" "$F/lines.sent"; cat "$F/lines"; }
exit "$(cat "$F/scan_rc" 2>/dev/null || echo 0)"
EOS
  cat >"$REPO/rd-workflow/scripts/lifecycle/publish_queue.sh" <<'EOS'
#!/usr/bin/env bash
echo "beat $* pr=${project_root:-}" >>"$(pwd)/.fake/calls"
EOS
  cat >"$CASE/bin/ps" <<'EOS'
#!/bin/bash
field="${2%=}"; pid="$4"
case "$field" in
  ppid) if [ "$pid" = "$FAKE_PS_CLAUDE_PID" ]; then echo 1; else echo "$FAKE_PS_CLAUDE_PID"; fi ;;
  command) if [ "$pid" = "$FAKE_PS_CLAUDE_PID" ]; then echo "$FAKE_PS_CMD"; else echo bash; fi ;;
  lstart) LC_ALL=C date -r "$FAKE_PS_START" "+%a %b %e %H:%M:%S %Y" 2>/dev/null || LC_ALL=C date -d "@$FAKE_PS_START" "+%a %b %e %H:%M:%S %Y" ;;
esac
EOS
  cat >"$CASE/bin/herdr" <<'EOS'
#!/bin/bash
echo "$*" >>"$FAKE_HERDR_LOG"
if [ "$1 $2" = "agent get" ] && [ -f "$FAKE_HERDR_SLEEPF" ]; then sleep "$(cat "$FAKE_HERDR_SLEEPF")"; fi
if [ "$1 $2" = "agent prompt" ]; then exit "$(cat "$FAKE_HERDR_RC" 2>/dev/null || echo 0)"; fi
exit 0
EOS
  chmod +x "$CASE/bin/ps" "$CASE/bin/herdr"
  touch -t 202001010000 "$CASE/mgrp"
  echo '{"crossSessionInbound":"accept"}' >"$CASE/cfg/settings.json"
  export RD_WATCHD_HOME="$HOME_W" RD_WATCHD_INTERVAL=1 RD_WATCHD_IDLE_EXIT="${2:-600}"
  export CLAUDE_CONFIG_DIR="$CASE/cfg" RD_WATCHD_MANAGED_DIR="$CASE/mgrp/ClaudeCode" RD_WATCHD_MANAGED_PREFS_DIR="$CASE/prefs"
  export PATH="$CASE/bin:$PATH" FAKE_PS_CLAUDE_PID=424242 FAKE_PS_CMD="claude" FAKE_PS_START="$(( $(date +%s) - 100 ))"
  export FAKE_HERDR_LOG="$CASE/herdr.log" FAKE_HERDR_RC="$CASE/herdr.rc" FAKE_HERDR_SLEEPF="$CASE/herdr.sleep"
  start_fake s1
}
# start_fake <이름>: 가짜 세션 소켓을 띄우고 CLAUDE_CODE_MESSAGING_SOCKET 을 그 경로로 둔다. 서버 PID 는 LAST_FAKE_PID.
start_fake() {
  local n="$1"
  : >"$CASE/$n.recv"; echo ok >"$CASE/$n.mode"
  python3 -I "$TMP/fake_sock.py" "$CASE/$n.sock" "$CASE/$n.recv" "$CASE/$n.mode" &
  LAST_FAKE_PID=$!; FAKE_PIDS="$FAKE_PIDS $LAST_FAKE_PID"
  waitfor 5 test -S "$CASE/$n.sock"
  SOCK="$CASE/$n.sock"; RECV="$CASE/$n.recv"; MODEF="$CASE/$n.mode"
  export CLAUDE_CODE_MESSAGING_SOCKET="$SOCK"
}
reg() { OUT="$(cd "$REPO" && python3 -I "$WD" register "$@" 2>&1)"; RC=$?; }
st() { (cd "$REPO" && python3 -I "$WD" status 2>&1); }
st_has() { st | grep -q -- "$1"; }
st_lacks() { ! st | grep -q -- "$1"; }
daemon_pid() { st | sed -n 's/^감시 데몬: PID \([0-9]*\),.*/\1/p'; }
age_managed() { touch -t 202001010000 "$CASE/mgrp" "$CASE/mgrp/ClaudeCode" "$CASE/mgrp/ClaudeCode"/* "$CASE/mgrp/ClaudeCode/managed-settings.d"/* 2>/dev/null; return 0; }
recv_lines() { grep -c . "$RECV" 2>/dev/null || true; }
ok0() { [ "$RC" -eq 0 ]; }
rc_is() { [ "$RC" -eq "$1" ]; }
gone() { ! kill -0 "$1" 2>/dev/null; }
nofile() { [ ! -f "$1" ]; }

# ======================================================================
echo "== 1. 두 번 등록해도 데몬 하나 (AC1)"
# 데몬을 띄운 셸에 다른 저장소의 project_root 가 있어도 저장소별 명령은 그 저장소를 써야 합니다(사례 2 에서 확인).
export project_root="$TMP/elsewhere"
new_case c1
reg; ok0 || fail "첫 등록 실패: $OUT"
P1="$(daemon_pid)"
reg
P2="$(daemon_pid)"
check "두 번 등록해도 같은 데몬 PID" test -n "$P1" -a "$P1" = "$P2"
python3 -I "$WD" daemon; DRC=$?
check "잠금을 쥔 데몬이 있으면 두 번째 데몬은 바로 끝나고 PID 가 그대로" test "$DRC" -eq 0 -a "$(daemon_pid)" = "$P1"
check "제어 소켓 권한 0600" test "$(pyperm "$HOME_W/sock")" = 0o600
check "데몬 홈 권한 0700" test "$(pyperm "$HOME_W")" = 0o700
check "등록이 registry.json 에 남음" grep -q "$REPO" "$HOME_W/registry.json"

echo "== 2. 줄 없음·전달·commit·beat (AC2·AC5·AC12)"
waitfor 12 ge "$F/calls" '^beat' 1
check "줄이 없으면 commit 을 부르고 beat 를 남김" test "$(cnt "$F/calls" '^commit')" -ge 1 -a "$(cnt "$F/calls" '^beat')" -ge 1
check "줄이 없으면 소켓에 아무것도 안 감" test "$(recv_lines)" -eq 0
check "생존 표시는 그 저장소의 project_root 로 남김(데몬이 물려받은 값을 쓰지 않음)" grep -q "^beat _beat watchd pr=$REPO$" "$F/calls"
unset project_root
printf 'STREAM s1 blocked\nQUEUE q1 대기\n' >"$F/lines"
waitfor 12 ge "$RECV" . 1
check "줄이 소켓에 한 줄로 도착" test "$(recv_lines)" -eq 1
GOT="$(python3 -I -c "
import json,sys
d=json.loads(open(sys.argv[1]).readline())
assert d['type']=='user' and d['message']['role']=='user'
print(d['message']['content'])" "$RECV" 2>&1)"
check "글 첫 줄이 D6 형식" test "$(printf '%s\n' "$GOT" | sed -n 1p | grep -c "^\[rd-watch\] $REPO 감시 사건 2건 — 처리 절차는 rd-workflow/docs/flows/PUBLISH.md 「호출 세션의 몫」, /fr do 줄기는 fr/do.md 「감시 이벤트 처리」$")" -eq 1
check "이어서 사건 줄" test "$(printf '%s\n' "$GOT" | sed -n '2,3p' | tr '\n' '|')" = "STREAM s1 blocked|QUEUE q1 대기|"
waitfor 5 nofile "$F/lines"
check "전달 뒤 commit 이 세대를 넘겨 불림" test ! -f "$F/lines" -a "$(grep -c '^commit [0-9]' "$F/calls")" -ge 1
sleep 2.5
check "같은 줄이 다시 가지 않음" test "$(recv_lines)" -eq 1

echo "== 3. 전달 실패 때 commit·beat 없음, 같은 세션으로 다시 (AC7·AC12)"
new_case c3
echo reject >"$MODEF"; echo "STREAM s2 blocked" >"$F/lines"
reg; ok0 || fail "등록 실패: $OUT"
waitfor 12 ge "$F/calls" '^scan' 3
check "전달 실패 동안 commit 없음" test "$(cnt "$F/calls" '^commit')" -eq 0
check "전달 실패 동안 beat 없음" test "$(cnt "$F/calls" '^beat')" -eq 0
check "전달 실패해도 세션이 목록에 남음" st_has claude-socket
check "status 에 이어진 전달 실패 횟수" st_has '이어진 전달 실패 [1-9]'
echo ok >"$MODEF"
waitfor 12 ge "$RECV" . 1
check "거절을 멈추면 재등록 없이 같은 세션에 도착" test "$(recv_lines)" -ge 1
waitfor 5 ge "$F/calls" '^beat' 1
check "도착 뒤 commit 과 beat" test "$(cnt "$F/calls" '^commit')" -ge 1 -a "$(cnt "$F/calls" '^beat')" -ge 1

echo "== 4. herdr 통로 (AC5, F10)"
new_case c4
unset CLAUDE_CODE_MESSAGING_SOCKET
echo 1 >"$FAKE_HERDR_RC"; echo "STREAM s3 blocked" >"$F/lines"
reg --herdr-pane pane-7; ok0 || fail "herdr 등록 실패: $OUT"
waitfor 12 ge "$FAKE_HERDR_LOG" '^agent prompt pane-7' 2
check "거절 동안 같은 pane 으로 계속 시도" test "$(cnt "$FAKE_HERDR_LOG" '^agent prompt pane-7')" -ge 2
check "거절 동안 commit 없음" test "$(cnt "$F/calls" '^commit')" -eq 0
check "거절 동안 세션이 목록에 남음" st_has 'herdr-prompt pane-7'
echo 0 >"$FAKE_HERDR_RC"
waitfor 12 nofile "$F/lines"
check "거절을 멈추면 재등록 없이 도착하고 commit" test ! -f "$F/lines"
check "가짜 herdr 가 받은 인자" test "$(grep -c "^agent prompt pane-7 \[rd-watch\] $REPO 감시 사건 1건 — .* ; STREAM s3 blocked$" "$FAKE_HERDR_LOG")" -ge 1

echo "== 5. 세션 고르기 (AC6)"
new_case c5
A_SOCK="$SOCK"; A_RECV="$RECV"; A_PID="$LAST_FAKE_PID"
reg --launcher; ok0 || fail "A 등록 실패: $OUT"
start_fake s2; B_RECV="$RECV"
sleep 0.2
reg; ok0 || fail "B 등록 실패: $OUT"
export CLAUDE_CODE_MESSAGING_SOCKET="$A_SOCK"; reg; ok0 || fail "A 재등록 실패: $OUT"
check "같은 id 재등록이 launcher 를 지우지 않음" st_has 's1.sock.*띄운 세션'
check "세션이 둘 등록됨" test "$(st | grep -c '받는 세션')" -eq 2
echo "STREAM s5 blocked" >"$F/lines"
waitfor 12 ge "$A_RECV" . 1
check "띄운 세션이 받음(더 늦게 등록한 세션이 아님)" test "$(grep -c . "$A_RECV")" -eq 1 -a "$(grep -c . "$B_RECV")" -eq 0
kill "$A_PID" 2>/dev/null; wait "$A_PID" 2>/dev/null
waitfor 12 st_lacks 's1.sock'
check "생존 확인이 실패한 세션만 빠짐" test "$(st | grep -c '받는 세션')" -eq 1 -a "$(st | grep -c 's2.sock')" -eq 1
echo "STREAM s6 blocked" >"$F/lines"
waitfor 12 ge "$B_RECV" . 1
check "남은 세션이 받음" test "$(grep -c . "$B_RECV")" -eq 1

echo "== 6. 받는 세션 없음 (AC7)"
new_case c6
reg; ok0 || fail "등록 실패: $OUT"
waitfor 12 ge "$F/calls" '^beat' 1
kill "$LAST_FAKE_PID" 2>/dev/null; wait "$LAST_FAKE_PID" 2>/dev/null
sleep 2.5
S0="$(cnt "$F/calls" '^scan')"; B0="$(cnt "$F/calls" '^beat')"
sleep 3
check "받는 세션이 없으면 훑지 않고 beat 도 없음" test "$(cnt "$F/calls" '^scan')" = "$S0" -a "$(cnt "$F/calls" '^beat')" = "$B0"

echo "== 7. 종료 코드 4 는 줄을 전달하되 beat 없음 (AC7)"
new_case c7
echo 4 >"$F/scan_rc"; echo "QUEUE 조회 실패 (rc=1): x" >"$F/lines"
reg; ok0 || fail "등록 실패: $OUT"
waitfor 12 ge "$RECV" . 1
check "rc 4 의 줄을 전달" test "$(recv_lines)" -ge 1
waitfor 5 ge "$F/calls" '^commit' 1
check "전달에 성공했으니 commit 은 함" test "$(cnt "$F/calls" '^commit')" -ge 1
sleep 2.5
check "rc 4 에서는 beat 없음" test "$(cnt "$F/calls" '^beat')" -eq 0

echo "== 8. commit 이 5(세대 불일치)면 beat 없고 다음 주기에 다시 훑음"
new_case c8
echo 5 >"$F/commit_rc"
reg; ok0 || fail "등록 실패: $OUT"
waitfor 12 ge "$F/calls" '^commit' 3
check "commit 5 가 이어져도 계속 훑음" test "$(cnt "$F/calls" '^scan')" -ge 3
check "commit 5 면 beat 없음" test "$(cnt "$F/calls" '^beat')" -eq 0

echo "== 9. 수신 설정 조건 (D8)"
new_case c9
echo '{}' >"$CASE/cfg/settings.json"; reg; check "사용자 설정에 accept 없음 → 7" rc_is 7
check "7 의 안내 줄에 crossSessionInbound" has "$OUT" crossSessionInbound
check "7 의 안내 줄에 rd publish watch" has "$OUT" 'rd publish watch'
echo '{"crossSessionInbound":"accept"}' >"$CASE/cfg/settings.json"
FAKE_PS_CMD="claude --settings /x.json"; export FAKE_PS_CMD; reg; check "--settings 가 있으면 7" rc_is 7
FAKE_PS_CMD="claude --setting-sources user"; export FAKE_PS_CMD; reg; check "--setting-sources 가 있으면 7" rc_is 7
FAKE_PS_CMD="claude"; export FAKE_PS_CMD
mkdir -p "$REPO/.claude"; echo '{"crossSessionInbound":"refuse"}' >"$REPO/.claude/settings.local.json"
reg; check "저장소 설정이 다른 값이면 7" rc_is 7
rm -f "$REPO/.claude/settings.local.json"
MD="$CASE/mgrp/ClaudeCode"; mkdir -p "$MD/managed-settings.d"
for s in "$MD/managed-settings.json" "$MD/managed-settings.d/20-x.json" "$CASE/cfg/remote-settings.json"; do
  for v in refuse hold accept; do
    echo "{\"crossSessionInbound\":\"$v\"}" >"$s"; age_managed; reg
    check "관리 설정 $(basename "$s") 의 crossSessionInbound=$v → 7" rc_is 7
  done
  echo '{"policyHelper":"/bin/true"}' >"$s"; age_managed; reg
  check "관리 설정 $(basename "$s") 의 policyHelper → 7" rc_is 7
  echo '{"model":"x"}' >"$s"; age_managed; reg
  check "관리 설정 $(basename "$s") 에 다른 키만 → 등록 0" ok0
  (cd "$REPO" && python3 -I "$WD" unregister) >/dev/null 2>&1
  rm -f "$s"
done
echo 'not json' >"$MD/managed-settings.json"; age_managed; reg; check "관리 설정이 JSON 이 아니면 7" rc_is 7
rm -f "$MD/managed-settings.json"
touch "$CASE/prefs/com.anthropic.claudecode.plist"; age_managed; reg
check "관리 프로파일 plist 가 있으면 7" rc_is 7
check "7 인 동안 소켓에 아무것도 안 쓰이고 beat 도 없음" test "$(recv_lines)" -eq 0 -a "$(cnt "$F/calls" '^beat')" -eq 0
rm -f "$CASE/prefs/com.anthropic.claudecode.plist"
echo '{"forceLoginMethod":"claudeai","forceLoginOrgUUID":"u"}' >"$MD/managed-settings.json"
echo '{"channelsEnabled":true,"companyAnnouncements":["a"],"env":{"A":"1"},"model":"m"}' >"$CASE/cfg/remote-settings.json"
age_managed; reg; check "작성 맥과 같은 조합에서 등록 0" ok0
echo "STREAM s9 blocked" >"$F/lines"
waitfor 12 ge "$RECV" . 1
check "같은 조합에서 다음 주기에 줄이 도착" test "$(recv_lines)" -ge 1
waitfor 5 nofile "$F/lines"; check "도착 뒤 commit" test ! -f "$F/lines"

echo "== 10. 등록 뒤 자격 변화 (AC7·AC12)"
new_case c10
reg; ok0 || fail "등록 실패: $OUT"
waitfor 12 ge "$F/calls" '^beat' 1
echo '{"crossSessionInbound":"refuse"}' >"$CASE/cfg/settings.json"
sleep 2.5
S0="$(cnt "$F/calls" '^scan')"; C0="$(cnt "$F/calls" '^commit')"; B0="$(cnt "$F/calls" '^beat')"
echo "STREAM s10 blocked" >"$F/lines"
sleep 3
check "자격을 잃으면 훑지도 commit·beat 도 하지 않음" test "$(cnt "$F/calls" '^scan')" = "$S0" -a "$(cnt "$F/calls" '^commit')" = "$C0" -a "$(cnt "$F/calls" '^beat')" = "$B0"
check "자격을 잃으면 소켓에 아무것도 안 쓰임" test "$(recv_lines)" -eq 0
check "status 에 자격 없음 사유" st_has '받을 자격 없음 (사유: .*crossSessionInbound'
echo '{"crossSessionInbound":"accept"}' >"$CASE/cfg/settings.json"
waitfor 12 ge "$RECV" . 1
check "accept 로 되돌리면 재등록 없이 줄이 도착" test "$(recv_lines)" -eq 1
waitfor 5 nofile "$F/lines"; check "도착 뒤 commit" test ! -f "$F/lines"
MD="$CASE/mgrp/ClaudeCode"; mkdir -p "$MD"; echo '{"policyHelper":"/bin/true"}' >"$MD/managed-settings.json"; age_managed
echo "STREAM s10b blocked" >"$F/lines"; sleep 3
check "등록 뒤 관리 설정 소스에 policyHelper 가 생기면 전달 안 됨" test "$(recv_lines)" -eq 1 -a -f "$F/lines"

echo "== 11. 훑는 동안 자격이 바뀜 (AC7·AC12)"
new_case c11
reg; ok0 || fail "등록 실패: $OUT"
waitfor 12 ge "$F/calls" '^beat' 1
touch "$F/hold"; S0="$(cnt "$F/calls" '^scan')"
waitfor 12 ge "$F/calls" '^scan' $((S0+1))
echo '{"crossSessionInbound":"refuse"}' >"$CASE/cfg/settings.json"
B0="$(cnt "$F/calls" '^beat')"; C0="$(cnt "$F/calls" '^commit')"
rm -f "$F/hold"; sleep 2.5
check "빈 훑기 중 자격을 잃으면 commit·beat 가 갱신되지 않음" test "$(cnt "$F/calls" '^beat')" = "$B0" -a "$(cnt "$F/calls" '^commit')" = "$C0"
echo '{"crossSessionInbound":"accept"}' >"$CASE/cfg/settings.json"
waitfor 5 ge "$F/calls" '^beat' $((B0+1))
touch "$F/hold"; S0="$(cnt "$F/calls" '^scan')"
waitfor 12 ge "$F/calls" '^scan' $((S0+1))
echo "STREAM s11 blocked" >"$F/lines"
echo '{"crossSessionInbound":"refuse"}' >"$CASE/cfg/settings.json"
C0="$(cnt "$F/calls" '^commit')"; B0="$(cnt "$F/calls" '^beat')"
rm -f "$F/hold"; sleep 2.5
check "줄을 낸 훑기 중 자격을 잃으면 소켓에 아무것도 안 쓰이고 commit·beat 없음" test "$(recv_lines)" -eq 0 -a "$(cnt "$F/calls" '^commit')" = "$C0" -a "$(cnt "$F/calls" '^beat')" = "$B0" -a -f "$F/lines"
echo '{"crossSessionInbound":"accept"}' >"$CASE/cfg/settings.json"
waitfor 12 ge "$RECV" . 1
check "accept 로 되돌리면 다음 주기에 그 줄이 도착" test "$(recv_lines)" -eq 1

echo "== 12. 시스템 관리 설정이 세션 시작 뒤에 바뀜 (D8)"
new_case c12
MD="$CASE/mgrp/ClaudeCode"; mkdir -p "$MD"; echo '{"model":"x"}' >"$MD/managed-settings.json"; age_managed
reg; ok0 || fail "등록 실패: $OUT"
waitfor 12 ge "$F/calls" '^beat' 1
echo '{"model":"y"}' >"$MD/managed-settings.json"
echo "STREAM s12 blocked" >"$F/lines"; sleep 3
check "등록 뒤 시스템 관리 설정이 바뀌면 소켓에 아무것도 안 쓰임" test "$(recv_lines)" -eq 0 -a -f "$F/lines"
check "status 에 세션 시작 뒤에 바뀌었습니다 사유" st_has '세션 시작 뒤에 바뀌었습니다'
reg; check "세션 시작 뒤에 바뀐 파일이 있으면 등록 7" rc_is 7
age_managed
reg; check "파일이 세션 시작 전에 바뀌었으면 등록 0" ok0
waitfor 12 ge "$RECV" . 1
check "시작 전 변경이면 다음 주기에 전달" test "$(recv_lines)" -ge 1
new_case c12b
MD="$CASE/mgrp/ClaudeCode"; mkdir -p "$MD"; echo '{"model":"x"}' >"$MD/managed-settings.json"; age_managed
reg; ok0 || fail "등록 실패: $OUT"
waitfor 12 ge "$F/calls" '^beat' 1
rm -rf "$MD"
echo "STREAM s12b blocked" >"$F/lines"; sleep 3
check "폴더를 지우면 이미 등록된 세션도 소켓 쓰기·commit 없음" test "$(recv_lines)" -eq 0 -a -f "$F/lines"
reg; check "폴더를 지우기 전에 시작한 세션은 등록 7" rc_is 7
touch -t 202001010000 "$CASE/mgrp"
reg; check "폴더를 지운 뒤에 시작한 세션이면 등록 0" ok0
waitfor 12 ge "$RECV" . 1
check "지운 뒤 시작한 세션은 다음 주기에 전달" test "$(recv_lines)" -ge 1
waitfor 5 nofile "$F/lines"; check "전달 뒤 commit" test ! -f "$F/lines"
# 관리 설정 폴더가 없는 기기: 다른 프로그램이 상위 폴더를 고쳐도 등록된 세션은 자격을 잃지 않습니다.
new_case c12c
MD="$CASE/mgrp/ClaudeCode"
reg; ok0 || fail "등록 실패: $OUT"
waitfor 12 ge "$F/calls" '^beat' 1
mkdir "$CASE/mgrp/OtherApp"
echo "STREAM s12c blocked" >"$F/lines"
waitfor 12 ge "$RECV" . 1
check "관리 설정 폴더가 없을 때 상위 폴더가 바뀌어도 등록된 세션에 전달" test "$(recv_lines)" -ge 1
waitfor 5 nofile "$F/lines"; check "그 전달 뒤 commit" test ! -f "$F/lines"
mkdir -p "$MD"; echo '{"model":"x"}' >"$MD/managed-settings.json"
R0="$(recv_lines)"
echo "STREAM s12c2 blocked" >"$F/lines"; sleep 3
check "세션 시작 뒤 관리 설정 폴더가 생기면 소켓에 더 쓰이지 않음" test "$(recv_lines)" -eq "$R0" -a -f "$F/lines"

echo "== 13. poke 와 종료 (AC8)"
new_case c13 2
reg; ok0 || fail "등록 실패: $OUT"
P1="$(daemon_pid)"; kill "$P1"
waitfor 5 gone "$P1"
(cd "$REPO" && python3 -I "$WD" poke)
P2="$(daemon_pid)"
check "poke 가 죽은 데몬을 다시 띄움" test -n "$P2" -a "$P2" != "$P1"
check "다시 뜬 데몬에 등록이 남음" st_has claude-socket
(cd "$REPO" && python3 -I "$WD" unregister) >/dev/null 2>&1
waitfor 10 gone "$P2"
check "등록 0곳이면 데몬이 끝남" gone "$P2"
(cd "$REPO" && python3 -I "$WD" poke)
check "등록이 없으면 poke 는 데몬을 띄우지 않음" test -z "$(daemon_pid)"

echo "== 13b. 저장소를 빼기 직전에 들어온 찌르기도 훑음"
new_case c13b
export RD_WATCHD_INTERVAL=300
echo 3 >"$F/scan_rc"
reg; ok0 || fail "등록 실패: $OUT"
# 등록은 훑기를 일으키지 않고 주기는 300초이므로, 첫 훑기(남은 일 없음 1번째)는 찌르기로 일으킵니다.
(cd "$REPO" && python3 -I "$WD" poke)
waitfor 12 ge "$F/calls" '^beat' 1
touch "$F/hold"
(cd "$REPO" && python3 -I "$WD" poke)
waitfor 12 ge "$F/calls" '^scan' 2
(cd "$REPO" && python3 -I "$WD" poke)
rm -f "$F/hold"
waitfor 12 ge "$F/calls" '^scan' 3
check "남은 일 없음 두 번째 훑기 중에 온 찌르기로 세 번째 훑기가 돈다" test "$(cnt "$F/calls" '^scan')" -ge 3

echo "== 13f. 빈 훑기 사이에 실패가 끼면 연속으로 세지 않음"
new_case c13f
export RD_WATCHD_INTERVAL=300
echo 3 >"$F/scan_rc"
reg; ok0 || fail "등록 실패: $OUT"
(cd "$REPO" && python3 -I "$WD" poke)
waitfor 12 ge "$F/calls" '^beat' 1
echo 6 >"$F/scan_rc"
(cd "$REPO" && python3 -I "$WD" poke)
waitfor 12 ge "$HOME_W/daemon.log" '훑기 실패' 1
echo 3 >"$F/scan_rc"
(cd "$REPO" && python3 -I "$WD" poke)
waitfor 12 ge "$F/calls" '^beat' 2
# 해제 판정은 beat 뒤에 옵니다. 판정이 끝날 틈을 두고 읽습니다(맞는 구현에서는 기다림과 무관하게 남습니다).
sleep 2
check "3 → 실패 → 3 뒤에는 저장소가 남음" st_has "저장소 $REPO"
(cd "$REPO" && python3 -I "$WD" poke)
waitfor 12 ge "$F/calls" '^beat' 3
waitfor 12 st_lacks "저장소 $REPO"
check "네 번째 훑기(3)가 끝난 뒤 저장소가 빠짐" test "$(cnt "$F/calls" '^scan')" -eq 4 -a "$(cnt "$F/calls" '^beat')" -eq 3
check "이어진 3 두 번째에서 저장소가 빠짐" st_lacks "저장소 $REPO"
export RD_WATCHD_INTERVAL=1

echo "== 13d. 훑기가 주기보다 길어도 찌르기가 없으면 빈 저장소를 뺌"
new_case c13d
echo 3 >"$F/scan_rc"; echo 1.5 >"$F/scan_sleep"
reg; ok0 || fail "등록 실패: $OUT"
(cd "$REPO" && python3 -I "$WD" poke)
waitfor 20 st_lacks "저장소 $REPO"
check "주기 예약만 겹치면 남은 일 없음 두 번 뒤 저장소가 빠짐" st_lacks "저장소 $REPO"

echo "== 13c. status 는 느린 생존 확인을 기다리지 않음"
new_case c13c
unset CLAUDE_CODE_MESSAGING_SOCKET
reg --herdr-pane pane-9; ok0 || fail "herdr 등록 실패: $OUT"
waitfor 12 ge "$F/calls" '^beat' 1
echo 4 >"$FAKE_HERDR_SLEEPF"
T0="$(python3 -I -c 'import time;print(time.time())')"; SOUT="$(st)"; T1="$(python3 -I -c 'import time;print(time.time())')"
check "생존 확인이 4초 걸려도 status 가 2.5초 안에 답함" python3 -I -c "import sys;sys.exit(0 if float(sys.argv[2])-float(sys.argv[1])<2.5 else 1)" "$T0" "$T1"
check "status 에 그 세션이 보임" has "$SOUT" 'herdr-prompt pane-9'
rm -f "$FAKE_HERDR_SLEEPF"

echo "== 13e. 등록·찌르기의 연결 확인은 status 가 느려도 ping 으로 진행"
new_case c13e
# 상태 응답만 6초 걸리는 가짜 데몬. 잠금을 쥐어 진짜 데몬이 대신 뜨지 못하게 한다.
# 첫 연결에는 답하지 않아, 등록이 데몬을 띄운 뒤의 기동 대기(wait_status)를 지나게 한다.
mkdir -m 700 "$HOME_W"
cat >"$CASE/fake_ctl.py" <<'PYEOF'
import fcntl, json, os, socket, sys, time
home, logf = sys.argv[1:3]
lk = open(os.path.join(home, "lock"), "a+"); fcntl.flock(lk, fcntl.LOCK_EX)
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); s.bind(os.path.join(home, "sock")); s.listen(16)
n = 0
while True:
    c, _ = s.accept(); n += 1; buf = b""
    if n == 1:
        c.close(); continue
    while b"\n" not in buf:
        d = c.recv(65536)
        if not d: break
        buf += d
    op = json.loads(buf.decode()).get("op")
    open(logf, "a").write(op + "\n")
    if op == "status": time.sleep(6)
    try: c.sendall((json.dumps({"ok": True, "proto": 1, "pid": os.getpid()}) + "\n").encode())
    except OSError: pass
    c.close()
PYEOF
python3 -I "$CASE/fake_ctl.py" "$HOME_W" "$CASE/ops" &
EXTRA_PIDS="$EXTRA_PIDS $!"
waitfor 5 test -S "$HOME_W/sock"
echo '{"repos":{"x":{}}}' >"$HOME_W/registry.json"
T0="$(python3 -I -c 'import time;print(time.time())')"; reg; (cd "$REPO" && python3 -I "$WD" poke); PRC=$?; T1="$(python3 -I -c 'import time;print(time.time())')"
check "status 가 6초 걸려도 등록과 찌르기가 함께 3초 안에 끝남" python3 -I -c "import sys;sys.exit(0 if float(sys.argv[2])-float(sys.argv[1])<3 else 1)" "$T0" "$T1"
check "등록·찌르기 모두 종료 코드 0" test "$RC" -eq 0 -a "$PRC" -eq 0
check "연결 확인·기동 대기에 status 를 쓰지 않음" test "$(cnt "$CASE/ops" '^status')" -eq 0 -a "$(cnt "$CASE/ops" '^ping')" -ge 2

echo "== 14. 종료 코드 4·5·6 (AC9·AC11·AC13)"
new_case c14
SAVE_SOCK="$CLAUDE_CODE_MESSAGING_SOCKET"; unset CLAUDE_CODE_MESSAGING_SOCKET
reg; check "쓸 통로가 없으면 4" rc_is 4
export CLAUDE_CODE_MESSAGING_SOCKET="$SAVE_SOCK"
mkdir -m 755 "$HOME_W"; reg
check "데몬 홈 권한이 열려 있으면 5" rc_is 5
check "5 의 사유가 출력에 있음" has "$OUT" 권한
for c in status stop poke unregister; do
  (cd "$REPO" && python3 -I "$WD" "$c" >/dev/null 2>&1); r=$?
  check "데몬 홈 권한이 열려 있으면 $c 도 5" test "$r" -eq 5
done
rmdir "$HOME_W"
rm -f "$REPO/rd-workflow/scripts/watchd/scan.sh"; reg
check "scan.sh 가 없는 저장소는 6" rc_is 6

echo "== 15. status (AC10)"
new_case c15
OUT="$(st)"; RC=$?
check "데몬이 없으면 안내와 종료 코드 1" test "$RC" -eq 1 -a "$(printf '%s' "$OUT" | grep -c '감시 데몬이 떠 있지 않습니다')" -eq 1
check "status 는 데몬을 띄우지 않음" test -z "$(daemon_pid)"
reg; ok0 || fail "등록 실패: $OUT"
waitfor 12 ge "$F/calls" '^beat' 1
OUT="$(st)"
check "status 에 PID·proto" has "$OUT" '^감시 데몬: PID [0-9]*, 시작 .*, proto 1'
check "status 에 저장소" has "$OUT" "저장소 $REPO"
check "status 에 마지막 훑기 종료 코드" has "$OUT" '마지막 훑기: .*종료 코드 0'
check "status 에 마지막 전달" has "$OUT" '마지막 전달:'
check "status 에 받는 세션의 상태" has "$OUT" '받는 세션: claude-socket .*살아 있음, 받을 자격 있음'

# ======================================================================
# 2부 — 실제 사슬. 임시 git 저장소에 이 저장소의 scripts 를 놓고 실제 rd watch·scan.sh·watch.sh·publish_queue.sh·
# session_start.sh·promote.sh 를 씁니다. herdr·ps 는 PATH 앞의 가짜 실행 파일, 세션 소켓은 python 가짜입니다.
echo
echo "######## 2부: 실제 사슬"
# 부하가 큰 기계에서는 훑기 한 번이 데몬의 기본 시한(60초)을 넘을 수 있어 2부는 시한을 넉넉히 둡니다.
export RD_WATCHD_SCAN_TIMEOUT=600
unset RD_CHILD_SESSION HERDR_ENV HERDR_PANE_ID ORCA_TERMINAL_HANDLE ORCA_AGENT_SESSION_ID HC_TERMINAL_ID
unset RD_WATCH_SCAN_TRACE RD_WATCH_SCAN_PAUSE_FILE RD_WATCH_SCAN_STOP_AT RD_WATCH_SCAN_RO_LINES RD_WATCH_SCAN_RO_QUEUE
source "$SCRIPT_DIR/../_template_gitignore.sh"
TPL_GI="$(rd_template_gitignore "$SCRIPT_DIR/..")" || { echo "test_watchd.sh: 템플릿 .gitignore 를 찾지 못했습니다" >&2; exit 1; }
DPIDS=""

# 기준 저장소: 이 저장소의 scripts 와 promote 가 요구하는 최소 파일을 커밋해 둡니다. 사례마다 clone 해 씁니다.
BASE2="$TMP/base2"
mkdir -p "$BASE2/rd-workflow" "$BASE2/rd-workflow-workspace/.lifecycle" "$BASE2/rd-workflow-workspace/backlog/items"
git init -q -b master "$BASE2"
git -C "$BASE2" config user.name rd-test; git -C "$BASE2" config user.email rd-test@example.invalid
cp -R "$SCRIPT_DIR/.." "$BASE2/rd-workflow/scripts"
{ cat "$TPL_GI"; printf '.worktrees/\n'; } >"$BASE2/.gitignore"
( project_root="$BASE2"; source "$SCRIPT_DIR/../lifecycle/_lifecycle_common.sh"; emit_current_task_baseline ) >"$BASE2/CURRENT_TASK.md"
printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=null\n' >"$BASE2/rd-workflow-workspace/.lifecycle/task-state"
printf '# Change Request\n\n## Source FR\n-\n' >"$BASE2/REQUEST.md"
git -C "$BASE2" add -A && git -C "$BASE2" add -f rd-workflow-workspace/.lifecycle/task-state && git -C "$BASE2" commit -q -m seed

# new2 <이름> [주기=300] [IDLE_EXIT=600]: 기준 저장소 clone + 임시 데몬 홈·가짜 도구·환경 + 가짜 세션 소켓 s1.
new2() {
  CASE="$TMP/$1"; mkdir -p "$CASE/bin" "$CASE/cfg" "$CASE/mgrp" "$CASE/prefs" "$CASE/hd"
  REPO="$CASE/repo"; HOME_W="$CASE/h"; HOMES="$HOMES $HOME_W"
  git clone -q --local "$BASE2" "$REPO" >/dev/null 2>&1
  git -C "$REPO" remote remove origin
  git -C "$REPO" config user.name rd-test; git -C "$REPO" config user.email rd-test@example.invalid
  STATE="$REPO/rd-workflow-workspace/.lifecycle/fr-do"; QD="$REPO/.git/rd-workflow/publish-queue"
  cat >"$CASE/bin/ps" <<'EOS'
#!/bin/bash
# FAKE_PS_FAIL=1: 샌드박스가 ps 실행을 막는 세션처럼 실패한다.
[ -n "${FAKE_PS_FAIL:-}" ] && exit 126
field=""; pid=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) field="${2%=}"; shift 2 ;;
    -p) pid="$2"; shift 2 ;;
    *) shift ;;
  esac
done
case "$field" in
  ppid)
    if [ "$pid" = "$FAKE_PS_CLAUDE_PID" ]; then echo "${FAKE_PS_HOST_PID:-1}"
    elif [ "$pid" = "${FAKE_PS_HOST_PID:-0}" ]; then echo 1
    else echo "$FAKE_PS_CLAUDE_PID"; fi ;;
  command)
    if [ "$pid" = "$FAKE_PS_CLAUDE_PID" ]; then echo "$FAKE_PS_CMD"
    elif [ "$pid" = "${FAKE_PS_HOST_PID:-0}" ]; then echo "$FAKE_PS_HOST_CMD"
    else echo bash; fi ;;
  lstart) LC_ALL=C date -r "$FAKE_PS_START" "+%a %b %e %H:%M:%S %Y" 2>/dev/null || LC_ALL=C date -d "@$FAKE_PS_START" "+%a %b %e %H:%M:%S %Y" ;;
esac
exit 0
EOS
  cat >"$CASE/bin/herdr" <<'EOS'
#!/bin/bash
echo "$*" >>"$FAKE_HERDR_LOG"
case "$1 $2" in
  "agent list") cat "$FAKE_HERDR_AGENTS" 2>/dev/null; exit 0 ;;
  "agent get")
    n="$3"
    if [ -f "$FAKE_HERDR_DIR/st.$n" ]; then
      printf '{"id":"x","result":{"agent":{"pane_id":"pn-%s","agent_status":"%s"}}}\n' "$n" "$(cat "$FAKE_HERDR_DIR/st.$n")"; exit 0
    fi
    case "$n" in pane-*) exit 0 ;; esac
    exit 1 ;;
  "agent prompt") exit "$(cat "$FAKE_HERDR_RC" 2>/dev/null || echo 0)" ;;
esac
exit 0
EOS
  chmod +x "$CASE/bin/ps" "$CASE/bin/herdr"
  touch -t 202001010000 "$CASE/mgrp"
  echo '{"crossSessionInbound":"accept"}' >"$CASE/cfg/settings.json"
  export RD_WATCHD_HOME="$HOME_W" RD_WATCHD_INTERVAL="${2:-300}" RD_WATCHD_IDLE_EXIT="${3:-600}"
  export CLAUDE_CONFIG_DIR="$CASE/cfg" RD_WATCHD_MANAGED_DIR="$CASE/mgrp/ClaudeCode" RD_WATCHD_MANAGED_PREFS_DIR="$CASE/prefs"
  export PATH="$CASE/bin:$ORIG_PATH" FAKE_PS_CLAUDE_PID=424242 FAKE_PS_CMD="claude" FAKE_PS_START="$(( $(date +%s) - 100 ))"
  unset FAKE_PS_HOST_PID FAKE_PS_HOST_CMD FAKE_PS_FAIL RD_CHILD_SESSION HERDR_ENV HERDR_PANE_ID ORCA_TERMINAL_HANDLE ORCA_AGENT_SESSION_ID HC_TERMINAL_ID
  unset RD_WATCH_SCAN_TRACE RD_WATCH_SCAN_PAUSE_FILE RD_WATCH_SCAN_STOP_AT RD_WATCH_SCAN_RO_LINES RD_WATCH_SCAN_RO_QUEUE
  export FAKE_HERDR_LOG="$CASE/herdr.log" FAKE_HERDR_RC="$CASE/herdr.rc" FAKE_HERDR_DIR="$CASE/hd" FAKE_HERDR_AGENTS="$CASE/agents.json"
  export RD_PQ_POLL=0.2
  start_fake s1
}
rreg() { OUT="$(cd "$REPO" && bash rd-workflow/scripts/rd watch register "$@" 2>&1)"; RC=$?; }
rw() { (cd "$REPO" && bash rd-workflow/scripts/rd watch "$@" 2>&1); }
trk() { local p; p="$(daemon_pid)"; [ -n "$p" ] && DPIDS="$DPIDS $p"; return 0; }
pqset() {   # pqset <slug> k=v...
  local s="$1"; shift
  ( cd "$REPO" && project_root="$REPO" bash -c 'source "$1"; shift; pq_set "$@"' _ "$REPO/rd-workflow/scripts/lifecycle/publish_queue.sh" "$s" "$@" )
}
idx_up() {  # idx_up <slug> k=v...
  local s="$1"; shift
  ( cd "$REPO" && project_root="$REPO" bash -c 'source "$1"; shift; tasks_index_upsert "$@"' _ "$REPO/rd-workflow/scripts/lifecycle/publish_queue.sh" "$s" "$@" ) >/dev/null
}
reqis() { [ "$(req_get "$1" "$2")" = "$3" ]; }
req_get() { awk -v k="$2" 'index($0,k "=")==1{sub(/^[^=]*=/,""); print; exit}' "$QD/$1.req" 2>/dev/null; }
# mk_work2 <slug>: 작업 worktree(fr/<slug>, Status 아카이브 보류)와 색인 행(호출 세션 wX:p1). 경로는 WT.
mk_work2() {
  local slug="$1"
  WT="$CASE/w-$slug"
  git -C "$REPO" worktree add -q -b "fr/$slug" "$WT" master >/dev/null 2>&1
  git -C "$WT" config user.name rd-test; git -C "$WT" config user.email rd-test@example.invalid
  mkdir -p "$WT/rd-workflow-workspace/.lifecycle"
  printf 'schema=1\nshort-title=%s\nstatus=아카이브 보류\nfr-branch=fr/%s\nworktree-path=%s\nsource-fr=-\nreview-session=null\nbase-commit=x\ncreated-at=2026-11-04-0000\n' "$slug" "$slug" "$WT" >"$WT/rd-workflow-workspace/.lifecycle/task-state"
  git -C "$WT" add -f rd-workflow-workspace/.lifecycle/task-state && git -C "$WT" commit -q -m task-state
  idx_up "$slug" launch=ok caller-backend=herdr caller-id=wX:p1
  echo '{"id":"cli:agent:list","result":{"agents":[{"pane_id":"wX:p1","tab_id":"t","name":"n","agent_status":"working"}]}}' >"$FAKE_HERDR_AGENTS"
}
# 받은 글(소켓에 쓰인 JSON 줄들)의 본문. 글 사이는 --- 줄.
msgs() {
  python3 -I -c '
import json,sys
for l in open(sys.argv[1]):
    l=l.strip()
    if l:
        print(json.loads(l)["message"]["content"]); print("---")' "$RECV" 2>/dev/null
}
msg_has() { msgs | grep -q -- "$1"; }
msg_n() { local n; n="$(msgs | grep -c -- "$1")"; echo "${n:-0}"; }
msg_ge() { [ "$(msg_n "$1")" -ge "$2" ]; }
lacks() { ! has "$@"; }
cur_gen() { cat "$STATE/watch-stage/current" 2>/dev/null; }
# scanx [환경 NAME=값...] -- [scan.sh 인자...]: 실제 scan.sh 를 기본 체크아웃에서 부른다. stdout 은 OUT, 종료 코드는 RC.
scanx() {
  local envs=()
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done
  shift
  OUT="$(cd "$REPO" && env ${envs[@]+"${envs[@]}"} bash rd-workflow/scripts/watchd/scan.sh "$@" 2>/dev/null)"; RC=$?
}
add_report() { mkdir -p "$STATE/reports"; echo "$2" >"$STATE/reports/$1"; }

# 기계 속도 보정: 이 기계에서 실제 scan.sh 한 번이 걸리는 초. 기다림 한도는 이 값에 비례합니다(느린 기계에서 시한 때문에 실패하지 않게).
new2 cal 300
CT0=$SECONDS; scanx -- --gen-out "$CASE/g"; SCAN_COST=$((SECONDS - CT0)); [ "$SCAN_COST" -ge 1 ] || SCAN_COST=1
WS=$((SCAN_COST * 4 + 8)); WP=$((SCAN_COST + 5))
echo "   (이 기계의 훑기 1회 ${SCAN_COST}초 — 일반 기다림 한도 ${WS}초, 찌르기 도착 한도 ${WP}초)"

# ----------------------------------------------------------------------
echo "== 16. 찌르기 → 실제 훑기 → QUEUE 줄, 대기 사유 변화, 발행 결과 줄 (AC3)"
new2 d1 300
mk_work2 pub1
rreg; ok0 || fail "등록 실패: $OUT"; trk
( cd "$WT" && bash rd-workflow/scripts/rd publish request ) >"$CASE/req.out" 2>&1; REQRC=$?
[ "$REQRC" -eq 0 ] || fail "발행 요청 실패(rc=$REQRC): $(head -3 "$CASE/req.out")"
waitfor $WP msg_has 'QUEUE pub1'
check "주기 300초에서도 요청 뒤 5초 안에 QUEUE 줄이 도착" msg_has 'QUEUE pub1'
check "받은 글에 slug·상태·다음 행동(rd publish next)" msg_has 'QUEUE pub1  요청됨.*rd publish next'
check "대기 사유가 없을 때는 사유 칸이 비어 있음" test "$(msg_n 'QUEUE pub1  요청됨  -  → ')" -ge 1
touch "$REPO/dirty.txt"
rw poke >/dev/null
waitfor $WS msg_has 'QUEUE pub1.*미커밋 변경'
check "기본 체크아웃에 미커밋 변경이 있으면 대기 사유가 붙은 줄이 옴" msg_has 'QUEUE pub1  요청됨  기본 체크아웃에 미커밋 변경'
rm -f "$REPO/dirty.txt"
rw poke >/dev/null
waitfor $WS msg_ge 'QUEUE pub1  요청됨  -  → ' 2
check "변경을 치우면 사유 없는 줄이 다시 옴" msg_ge 'QUEUE pub1  요청됨  -  → ' 2
pqset pub1 state=done
rw poke >/dev/null
waitfor $WS msg_has '^발행 결과 pub1: '
check "발행 결과 상태를 만들면 발행 결과 줄이 지금 형식으로 도착" test "$(msg_n '^발행 결과 pub1: 성공.* → .* \[요청 [0-9][0-9]*\]$')" -ge 1
waitfor $WS reqis pub1 notified done

echo "== 17. 전달 거절 동안 훑기를 두 번 돌려도 기록 불변, 풀면 같은 결과 줄과 REPORT 줄 (AC12)"
new2 d2 300
rreg; ok0 || fail "등록 실패: $OUT"; trk
pqset q2 state=failed seq=4242 reason=충돌
add_report r1-closing.md x
echo reject >"$MODEF"
rw poke >/dev/null
waitfor $WS st_has '이어진 전달 실패 [1-9]'
rw poke >/dev/null
waitfor $WS st_has '이어진 전달 실패 [2-9]'
check "거절 동안 훑기를 두 번 돌려도 notified 가 그대로" test -z "$(req_get q2 notified)"
check "거절 동안 watch-seen.tsv 가 생기지 않음" nofile "$STATE/watch-seen.tsv"
check "거절 동안 watch-state/ 에 기록이 확정되지 않음" test -z "$(ls "$STATE/watch-state" 2>/dev/null)"
echo ok >"$MODEF"
rw poke >/dev/null
waitfor $WS msg_has 'REPORT '
check "거절을 풀면 같은 결과 줄이 도착" msg_has '^발행 결과 q2: 실패.*\[요청 4242\]$'
check "거절을 풀면 REPORT 줄이 도착" msg_has "^REPORT $STATE/reports/r1-closing.md$"
waitfor $WS reqis q2 notified failed

echo "== 18. 줄기 상태 변화 STREAM 줄(AC4), 거절 동안 blocked 였다가 working 으로 돌아와도 STREAM blocked 도착(AC12)"
new2 d3 300
git -C "$REPO" branch fr/st1; git -C "$REPO" branch fr/st2
mkdir -p "$STATE"; printf 'st1\t\t\nst2\t\t\n' >"$STATE/active.tsv"
echo blocked >"$FAKE_HERDR_DIR/st.st1"; echo working >"$FAKE_HERDR_DIR/st.st2"
rreg; ok0 || fail "등록 실패: $OUT"; trk
rw poke >/dev/null
waitfor $WS msg_has '^STREAM st1 blocked$'
check "가짜 herdr 의 줄기 상태를 바꾸면 STREAM 줄이 도착" msg_has '^STREAM st1 blocked$'
echo reject >"$MODEF"
echo blocked >"$FAKE_HERDR_DIR/st.st2"
rw poke >/dev/null
waitfor $WS st_has '이어진 전달 실패 [1-9]'
echo working >"$FAKE_HERDR_DIR/st.st2"
rw poke >/dev/null
waitfor $WS st_has '이어진 전달 실패 [2-9]'
echo ok >"$MODEF"
rw poke >/dev/null
waitfor $WS msg_has '^STREAM st2 blocked$'
check "거절 동안 blocked → working 으로 돌아온 뒤 거절을 풀면 STREAM st2 blocked 줄이 도착" msg_has '^STREAM st2 blocked$'

echo "== 19. 큐 조회 실패 (AC7)"
new2 d4 300
mk_work2 qf1
rreg; ok0 || fail "등록 실패: $OUT"; trk
( cd "$WT" && bash rd-workflow/scripts/rd publish request ) >"$CASE/req.out" 2>&1
waitfor $WS msg_has 'QUEUE qf1  요청됨'
waitfor $WS grep -q 'who=watchd' "$QD/WATCH"
printf 'who=watchd\nat=1\n' >"$QD/WATCH"
pqset qf1 state=bogus
rw poke >/dev/null
waitfor $WS msg_has '^QUEUE 조회 실패'
check "큐 조회를 실패하게 하면 QUEUE 조회 실패 줄이 옴" msg_has '^QUEUE 조회 실패'
sleep 0.5
check "조회 실패 동안 beat 가 갱신되지 않음" grep -q '^at=1$' "$QD/WATCH"
pqset qf1 state=requested
rw poke >/dev/null
waitfor $WS msg_ge 'QUEUE qf1  요청됨' 2
check "회복하면 큐 줄이 다시 옴" msg_ge 'QUEUE qf1  요청됨' 2

echo "== 20. 결과를 알린 뒤·취소한 뒤에는 scan.sh 가 3 을 내고 저장소가 목록에서 빠짐"
new2 d5 1
pqset zz state=done notified=done seq=5
scanx -- --gen-out "$CASE/g1"
check "알린 done 요청 파일이 남아 있어도 scan.sh 가 3" test "$RC" -eq 3
rreg; ok0 || fail "등록 실패: $OUT"; trk
waitfor $((WS*2)) st_lacks "저장소 $REPO"
check "저장소가 목록에서 빠짐(알린 done)" st_lacks "저장소 $REPO"
pqset zz state=cancelled notified=
scanx -- --gen-out "$CASE/g2"
check "취소된 요청 파일이 남아 있어도 scan.sh 가 3" test "$RC" -eq 3
rreg; ok0 || fail "다시 등록 실패: $OUT"
waitfor $((WS*2)) st_lacks "저장소 $REPO"
check "저장소가 목록에서 빠짐(취소)" st_lacks "저장소 $REPO"

echo "== 21. session_start.sh hook 의 등록 (AC6, D8)"
# hook 의 등록 시한은 이 테스트에서 넉넉히 둡니다(느린 기계에서도 hook 등록 단언을 건너뛰지 않기 위함).
export RD_WATCHD_HOOK_TIMEOUT=120
hchk() { local d="$1"; shift; check "$d" "$@"; }
hook() { ( cd "$REPO" && printf '{"source":"startup"}' | env "$@" bash rd-workflow/scripts/hooks/session_start.sh 2>/dev/null ); }
new2 h1 300
add_report a.md x
HOUT="$(hook A=1)"
trk
hchk "기본 체크아웃에서 hook 을 실행하면 등록됨" st_has claude-socket
hchk "hook 출력에 감시 줄이 없음" lacks "$HOUT" '감시'
new2 h2 300
add_report a.md x
HOUT="$(hook RD_CHILD_SESSION=1)"
hchk "RD_CHILD_SESSION=1 이면 등록되지 않음" st_lacks claude-socket
new2 h3 300
add_report a.md x
idx_up orc launch-backend=orca launch=launching launch-tab=term_h3
HOUT="$(hook ORCA_TERMINAL_HANDLE=term_h3)"
hchk "Orca 식별자와 launching 인 Orca 행이 있으면 hook 이 등록하지 않음" st_lacks claude-socket
OUT="$(cd "$REPO" && env ORCA_TERMINAL_HANDLE=term_h3 bash rd-workflow/scripts/rd watch register 2>&1)"; RC=$?
check "Orca 식별자가 색인의 launch-tab 과 같으면 등록은 3" rc_is 3
new2 h4 300
add_report a.md x
HOUT="$(hook ORCA_TERMINAL_HANDLE=term_h4)"; trk
hchk "launching 인 Orca 행이 없으면 hook 이 등록함" st_has claude-socket
new2 h5 300
add_report a.md x
export FAKE_PS_HOST_PID=424243 FAKE_PS_HOST_CMD="/x/orca/daemon-host/y/terminal-host"
OUT="$(cd "$REPO" && env -u CLAUDE_CODE_MESSAGING_SOCKET HERDR_ENV=1 HERDR_PANE_ID=pane-9 bash rd-workflow/scripts/rd watch register 2>&1)"; RC=$?
check "조상이 Orca 이고 물려받은 HERDR 변수뿐이면 등록이 4" rc_is 4
check "그때 가짜 herdr 의 agent prompt 가 불리지 않음" test "$(cnt "$FAKE_HERDR_LOG" '^agent prompt')" -eq 0
export FAKE_PS_HOST_CMD="herdr server"
OUT="$(cd "$REPO" && env -u CLAUDE_CODE_MESSAGING_SOCKET HERDR_ENV=1 HERDR_PANE_ID=pane-9 bash rd-workflow/scripts/rd watch register 2>&1)"; RC=$?; trk
check "조상이 herdr server 이면 같은 환경에서 등록 0" rc_is 0
check "herdr-prompt 통로로 등록됨" st_has 'herdr-prompt pane-9'
rw poke >/dev/null
waitfor $WS ge "$FAKE_HERDR_LOG" '^agent prompt pane-9 ' 1
check "줄이 가짜 herdr 에 도착" test "$(grep -c "^agent prompt pane-9 \[rd-watch\] $REPO 감시 사건 1건 — .* ; REPORT $STATE/reports/a.md$" "$FAKE_HERDR_LOG")" -ge 1
# 명령을 샌드박스 안에서 실행하는 세션(Codex 등)은 ps 가 거부되어 조상을 볼 수 없다.
new2 h6 300
export FAKE_PS_FAIL=1
OUT="$(cd "$REPO" && env -u CLAUDE_CODE_MESSAGING_SOCKET HERDR_ENV=1 HERDR_PANE_ID=pane-9 bash rd-workflow/scripts/rd watch register 2>&1)"; RC=$?; trk
check "ps 를 실행할 수 없고 HERDR 변수만 있으면 등록 0" rc_is 0
check "그때 herdr-prompt 통로로 등록됨" st_has 'herdr-prompt pane-9'
OUT="$(cd "$REPO" && env -u CLAUDE_CODE_MESSAGING_SOCKET HERDR_ENV=1 HERDR_PANE_ID=pane-8 ORCA_TERMINAL_HANDLE=term_h6 bash rd-workflow/scripts/rd watch register 2>&1)"; RC=$?
check "ps 를 실행할 수 없어도 Orca 식별 변수가 있으면 등록이 4" rc_is 4
unset FAKE_PS_FAIL

echo "== 22. 알리지 않은 31일 전 결과와 새 세션의 hook (AC6)"
new2 s1c 300
rreg; ok0 || fail "등록 실패: $OUT"; trk
kill "$LAST_FAKE_PID" 2>/dev/null; wait "$LAST_FAKE_PID" 2>/dev/null
pqset zz state=done seq=777
python3 -I -c 'import os,sys,time;t=time.time()-31*86400;os.utime(sys.argv[1],(t,t))' "$QD/zz.req"
(cd "$REPO" && bash rd-workflow/scripts/rd publish status) >/dev/null 2>&1
check "rd publish status 뒤에도 알리지 않은 31일 전 결과 파일이 남음" test -f "$QD/zz.req"
start_fake s2
HOUT="$(hook A=1)"
hchk "새 소켓의 hook 이 등록함" st_has 's2.sock'
hchk "hook 때문에 묶음 폴더의 queue·watch/ 가 생기지 않음" test -z "$(find "$STATE/watch-stage" \( -name queue -o -name watch \) 2>/dev/null)"
rw poke >/dev/null
waitfor $WS msg_has '^발행 결과 zz: .*\[요청 777\]$'
hchk "결과 줄이 요청 번호와 함께 새 소켓에 도착" msg_has '^발행 결과 zz: 성공.*\[요청 777\]$'

echo "== 23. scan.sh 단독: 쓰기 실패·stdout 닫힘·중간 종료 (AC12)"
# 23a. 묶음을 복사한 직후 lines 를 읽기 전용으로 바꿈
new2 g1 300
pqset zz state=done seq=11
scanx RD_WATCH_SCAN_RO_LINES=1 -- --gen-out "$CASE/g"
check "RO_LINES: 0·3·4 가 아닌 실패 코드로 끝남" test "$RC" -ne 0 -a "$RC" -ne 3 -a "$RC" -ne 4
check "RO_LINES: current 가 바뀌지 않음" test -z "$(cur_gen)"
check "RO_LINES: notified 가 그대로" test -z "$(req_get zz notified)"
scanx -- --gen-out "$CASE/g"
check "RO_LINES: 지점 없이 다음 scan.sh 가 같은 요청 번호의 결과 줄을 냄" test "$(printf '%s\n' "$OUT" | grep -c '^발행 결과 zz: 성공.*\[요청 11\]$')" -eq 1
# 23b. publish_queue.sh scan 이 lines 를 쓴 직후 queue 를 읽기 전용으로 바꿈
new2 g2 300
pqset zz state=done seq=12
scanx RD_WATCH_SCAN_RO_QUEUE=1 -- --gen-out "$CASE/g"
check "RO_QUEUE: 6 으로 끝남" test "$RC" -eq 6
check "RO_QUEUE: current 가 바뀌지 않음" test -z "$(cur_gen)"
check "RO_QUEUE: notified 가 그대로" test -z "$(req_get zz notified)"
scanx -- --gen-out "$CASE/g"
check "RO_QUEUE: 지점 없이 다음 scan.sh 가 같은 요청 번호의 결과 줄을 한 번 냄" test "$(printf '%s\n' "$OUT" | grep -c '^발행 결과 zz: 성공.*\[요청 12\]$')" -eq 1
# 23c. stdout 을 닫고 부름
new2 g3 300
pqset zz state=done seq=13
add_report n-closing.md x
( cd "$REPO" && bash rd-workflow/scripts/watchd/scan.sh --gen-out "$CASE/g" >&- 2>/dev/null ); RC=$?
check "stdout 을 닫고 부르면 실패 코드로 끝남" test "$RC" -ne 0 -a "$RC" -ne 3 -a "$RC" -ne 4
check "stdout 을 닫은 뒤 notified 가 그대로" test -z "$(req_get zz notified)"
check "stdout 을 닫은 뒤 watch-seen.tsv 가 바뀌지 않음" nofile "$STATE/watch-seen.tsv"
scanx -- --gen-out "$CASE/g"
check "다음 scan.sh 가 같은 발행 결과 줄을 다시 냄" test "$(printf '%s\n' "$OUT" | grep -c '^발행 결과 zz: 성공.*\[요청 13\]$')" -eq 1
check "다음 scan.sh 가 REPORT 줄을 다시 냄" test "$(printf '%s\n' "$OUT" | grep -c "^REPORT $STATE/reports/n-closing.md$")" -eq 1
# 23d. 보고의 관측 기억을 새 묶음 폴더에 쓴 직후(줄을 쓰기 전)에 끝남: 두 하위 명령이 끝난 직후, current 를 바꾸기 전 지점
new2 g4 300
add_report s-closing.md x
scanx RD_WATCH_SCAN_STOP_AT=before-publish -- --gen-out "$CASE/g"
check "STOP_AT: 지점에서 스스로 끝남(9)" test "$RC" -eq 9
check "STOP_AT: current 가 바뀌지 않음" test -z "$(cur_gen)"
scanx -- --gen-out "$CASE/g"
check "STOP_AT: 다음 scan.sh 가 그 REPORT 줄을 냄" test "$(printf '%s\n' "$OUT" | grep -c "^REPORT $STATE/reports/s-closing.md$")" -eq 1
check "STOP_AT: 전달 전에는 watch-seen.tsv 가 바뀌지 않음" nofile "$STATE/watch-seen.tsv"
# 23e. 줄 A 를 낸 뒤 commit 전에 다른 scan.sh 가 줄 B 를 덧붙임
new2 g5 300
add_report ra-closing.md x
scanx -- --gen-out "$CASE/genA"
GENA="$(cat "$CASE/genA")"
check "줄 A 를 냄" test "$(printf '%s\n' "$OUT" | grep -c "^REPORT $STATE/reports/ra-closing.md$")" -eq 1
add_report rb-closing.md x
: >"$CASE/pause"; : >"$CASE/trace"
( cd "$REPO" && RD_WATCH_SCAN_TRACE="$CASE/trace" RD_WATCH_SCAN_PAUSE_FILE="$CASE/pause" bash rd-workflow/scripts/watchd/scan.sh --gen-out "$CASE/genB" >"$CASE/b.out" 2>/dev/null ) &
BPID=$!; EXTRA_PIDS="$EXTRA_PIDS $BPID"
waitfor $WS ge "$CASE/trace" 'lock-held' 1
rm -f "$CASE/pause"
wait "$BPID"
scanx -- --commit "$GENA"
check "scan.sh --commit <A 를 낸 세대> 가 5 로 끝남" test "$RC" -eq 5
check "B 의 watch-seen.tsv 가 확정되지 않음" nofile "$STATE/watch-seen.tsv"
check "B 의 watch-state/ 가 확정되지 않음" test -z "$(ls "$STATE/watch-state" 2>/dev/null)"
scanx -- --gen-out "$CASE/g"
check "다음 scan.sh 가 A·B 를 함께 냄" test "$(printf '%s\n' "$OUT" | grep -c "^REPORT $STATE/reports/r[ab]-closing.md$")" -eq 2

echo "== 24. 잠금을 쥔 옛 훑기가 멈춘 채 데몬을 바꿈 (AC8·AC12)"
new2 lk 300
add_report r-closing.md x
TRACE="$CASE/trace"; PAUSEF="$CASE/pause"; : >"$PAUSEF"; : >"$TRACE"
export RD_WATCH_SCAN_TRACE="$TRACE" RD_WATCH_SCAN_PAUSE_FILE="$PAUSEF"
rreg; ok0 || fail "등록 실패: $OUT"; trk
rw poke >/dev/null
waitfor $WS ge "$TRACE" 'paused' 1
OLD="$(sed -n 's/^\([0-9]*\) paused$/\1/p' "$TRACE" | head -1)"
EXTRA_PIDS="$EXTRA_PIDS $OLD"
STAGE_BEFORE="$(ls "$STATE/watch-stage" 2>/dev/null | tr '\n' ' ')"
DP="$(daemon_pid)"; kill -9 "$DP" 2>/dev/null
waitfor 5 gone "$DP"
unset RD_WATCH_SCAN_PAUSE_FILE
rw poke >/dev/null
trace_busy() { sed -n 's/^\([0-9]*\) lock-busy$/\1/p' "$TRACE" | grep -qv "^$OLD$"; }
waitfor $WS trace_busy
NEWP="$(sed -n 's/^\([0-9]*\) lock-busy$/\1/p' "$TRACE" | grep -v "^$OLD$" | head -1)"
trk
check "새 데몬의 훑기가 실제 잠금 시도에서 경합을 받음(옛 훑기와 다른 PID 의 lock-busy)" test -n "$NEWP" -a "$NEWP" != "$OLD"
check "그 PID 의 lock-held 줄이 없음" test "$(cnt "$TRACE" "^$NEWP lock-held")" -eq 0
check "새 묶음 폴더를 만들지 않음" test "$(ls "$STATE/watch-stage" 2>/dev/null | tr '\n' ' ')" = "$STAGE_BEFORE"
check "current 도 바뀌지 않음" test -z "$(cur_gen)"
check "가짜 소켓에 아무것도 오지 않음" test "$(recv_lines)" -eq 0
rm -f "$PAUSEF"
waitfor $WS msg_has '^REPORT '
check "멈춤을 풀면 옛 훑기의 줄이 다음 전달에 도착" msg_has "^REPORT $STATE/reports/r-closing.md$"
waitfor $WS test -f "$STATE/watch-seen.tsv"
check "전달 뒤에 기록이 확정됨" grep -q 'r-closing.md' "$STATE/watch-seen.tsv"
unset RD_WATCH_SCAN_TRACE

echo "== 25. 실제 promote.sh 의 등록 (AC2·AC9)"
mkstub() { printf '#!/usr/bin/env bash\nprintf "ok\\n"\n' >"$CASE/stub.sh"; chmod +x "$CASE/stub.sh"; }
new2 pm1 300
mkstub
POUT="$(cd "$REPO" && env HERDR_ENV=1 HERDR_PANE_ID=pane-p RD_LAUNCH_STUB="$CASE/stub.sh" bash rd-workflow/scripts/lifecycle/promote.sh --short-title pr1 --size large --source-fr - 2>&1)"; trk
check "수신 설정이 있으면 출력에 감시: 공유 데몬에 등록했습니다 줄이 있음" has "$POUT" '감시: 공유 데몬에 등록했습니다'
check "옛 안내 줄(rd publish watch 를 백그라운드로 실행해 두십시오)이 없음" lacks "$POUT" 'rd publish watch 를 백그라운드로 실행해 두십시오'
check "rd watch status 에 그 세션이 띄운 세션으로 보임" test "$(rw status | grep -c 's1.sock.*띄운 세션')" -eq 1
new2 pm2 300
mkstub
echo '{}' >"$CASE/cfg/settings.json"
POUT="$(cd "$REPO" && env HERDR_ENV=1 HERDR_PANE_ID=pane-p RD_LAUNCH_STUB="$CASE/stub.sh" bash rd-workflow/scripts/lifecycle/promote.sh --short-title pr2 --size large --source-fr - 2>&1)"
check "수신 설정이 없으면 등록 실패 사유(종료 코드 7 의 안내 줄)가 있음" has "$POUT" 'crossSessionInbound'
check "수신 설정이 없으면 옛 안내 줄도 함께 있음" has "$POUT" 'promote: 호출 세션은 발행 요청을 받으려면 bash rd-workflow/scripts/rd publish watch 를 백그라운드로 실행해 두십시오'
check "수신 설정이 없으면 등록되지 않음" st_lacks claude-socket

echo "== 26. 받는 세션을 죽인 뒤 옛 rd publish watch (AC9)"
new2 ow 300
rreg; ok0 || fail "등록 실패: $OUT"; trk
kill "$LAST_FAKE_PID" 2>/dev/null; wait "$LAST_FAKE_PID" 2>/dev/null
pqset ow1 state=done seq=31
OUT="$(cd "$REPO" && bash rd-workflow/scripts/rd publish watch --timeout 5 2>&1)"; RC=$?
check "옛 rd publish watch --timeout 5 가 발행 결과 줄을 받음" has "$OUT" '발행 결과 ow1: 성공'

echo "== 26b. 남은 일 판정은 폴더를 만들지 않음 (D5)"
new2 r26b
check "새 저장소에 공유 폴더와 fr-do 상태 폴더가 아직 없음" test ! -e "$REPO/.git/rd-workflow" -a ! -e "$STATE"
(cd "$REPO" && bash rd-workflow/scripts/watchd/scan.sh --pending >/dev/null 2>&1); PRC=$?
check "남은 일이 없으면 3" test "$PRC" -eq 3
check "판정 뒤에도 .git/rd-workflow 와 fr-do 상태 폴더가 생기지 않음" test ! -e "$REPO/.git/rd-workflow" -a ! -e "$STATE"

echo "== 27. 정리: 이 시험이 띄운 프로세스가 남지 않음"
for h in $HOMES; do RD_WATCHD_HOME="$h" python3 -I "$WD" stop >/dev/null 2>&1 || true; done
for p in $FAKE_PIDS $EXTRA_PIDS; do kill "$p" 2>/dev/null || true; done
LEFT=""
for p in $DPIDS $FAKE_PIDS $EXTRA_PIDS; do waitfor 5 gone "$p" || LEFT="$LEFT $p"; done
check "띄운 데몬·가짜 소켓·멈춘 훑기가 남아 있지 않음" test -z "$LEFT"

echo
echo "test_watchd.sh: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
