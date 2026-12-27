#!/usr/bin/env bash
# test_watchd.sh — 감시 데몬(watchd.py) 시험. 1부: 데몬 단독 (대역 scan.sh, 가짜 세션 소켓, 가짜 herdr·ps).
# 모든 사례는 임시 RD_WATCHD_HOME 을 쓰고, 띄운 데몬·가짜 소켓은 PID 로만 끝낸다.
# 2부(실제 사슬)는 이 파일 아래쪽에 있다.
#
# 실행 방식: 사례를 묶음으로 나눠 묶음마다 자식 프로세스로 동시에 돌린다(아래 「사례 묶음과 병렬 실행」). 사례마다 임시 홈·저장소·데몬이 따로라 서로 닿지 않는다.
#   WATCHD_SERIAL=1          한 프로세스에서 차례로 돌린다(종전 방식).
#   WATCHD_TEST_PARTS="a1 b3" 그 묶음만 한 프로세스에서 돌린다. 묶음 이름은 아래 want 줄에 있다.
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
# forget_pid <PID>: 끝난 것을 확인한 PID 를 종료 정리 목록에서 뺀다. PID 는 몇 분이면 재사용되므로, 끝난 PID 를 목록에 두면
#   종료 때의 TERM 이 그 번호를 새로 받은 다른 시험의 프로세스를 끊는다(2026-12-25).
forget_pid() {
  local p k1="" k2="" k3=""
  for p in $FAKE_PIDS; do [ "$p" = "$1" ] || k1="$k1 $p"; done
  for p in $EXTRA_PIDS; do [ "$p" = "$1" ] || k2="$k2 $p"; done
  for p in $CASE_FAKES; do [ "$p" = "$1" ] || k3="$k3 $p"; done
  FAKE_PIDS="$k1"; EXTRA_PIDS="$k2"; CASE_FAKES="$k3"
}
# bgalive <PID>: 이 셸이 띄워 아직 도는 자식인가. 끝난 자식의 PID 는 다른 시험이 새로 받을 수 있고 kill -0 은 그것과 구별하지 못해, 셸의 작업표로 가린다.
bgalive() { [ -n "$1" ] || return 1; case $'\n'"$(jobs -pr)"$'\n' in *$'\n'"$1"$'\n'*) return 0 ;; esac; return 1; }
# end_pid <PID>: 아직 도는 자식이거나, 자식이 아니어도(데몬이 띄운 옛 훑기) 명령줄에 이 실행의 임시 폴더가 있을 때만 TERM 을 보낸다.
end_pid() {
  [ -n "$1" ] || return 0
  bgalive "$1" || case "$(ps -ww -o command= -p "$1" 2>/dev/null)" in *"$TMP/"*) ;; *) return 0 ;; esac
  kill "$1" 2>/dev/null; return 0
}
# stop_child <PID>: 이 셸이 띄운 자식을 끝내고 거둔 뒤 목록에서 뺀다.
stop_child() { end_pid "$1"; wait "$1" 2>/dev/null; forget_pid "$1"; }
cleanup() {
  local h p
  for h in $HOMES; do RD_WATCHD_HOME="$h" python3 -I "$WD" stop >/dev/null 2>&1 || true; done
  for p in $FAKE_PIDS $EXTRA_PIDS; do end_pid "$p"; done
  rm -rf "$TMP"
}
trap cleanup EXIT

# ---- 정리 프로세스: 이 셸이 KILL 처럼 정리(cleanup)를 못 하는 방식으로 끝나도 데몬과 대역이 남지 않게 한다.
# 받는 세션이 등록된 데몬은 스스로 끝나지 않고, 2부의 주기는 하루라 두면 하루 가까이 남는다.
# 두 프로세스로 나눈다.
#   파수: 이 셸의 직접 자식. 부모 PID 가 바뀌면 셸이 끝난 것이다(호출자가 아직 거두지 않은 셸도 알아채고, PID 재사용에 속지 않는다).
#   정리: 별도 세션의 고아. 파수가 끝나면(파이프가 닫히면) 이 실행의 임시 폴더에 있는 데몬에 stop 을 보내고 폴더를 지운다.
#         self_test.sh 가 자손에게 보내는 KILL 이나 프로세스 그룹에 가는 신호로 함께 죽지 않는다.
# 프로세스 목록에서 찾아 끝내지 않는다 — 로그를 열어 둔 남의 tail·편집기도 명령줄에 이 폴더가 있고, 샌드박스는 ps 를 막는다.
# 가짜 소켓과 가짜 데몬은 부모(이 셸)가 끝나면 스스로 끝나고, 멈춰 둔 훑기는 멈춤 파일이 폴더와 함께 지워지면 이어 가 끝난다.
# 병렬 실행의 묶음은 부모 시험의 임시 폴더(WATCHD_PARENT_TMP)도 본다. 부모가 끝나 폴더가 없어지면 파수가 이 셸에 TERM 을 보내 스스로
# 정리하게 하고, 30초 뒤에도 남으면 KILL 한다.
cat >"$TMP/reaper.py" <<'PYEOF'
import fcntl, glob, json, os, shutil, signal, socket, sys, time
tmp, shell, parent_tmp = sys.argv[1], int(sys.argv[2]), sys.argv[3]
os.chdir("/")
null = os.open(os.devnull, os.O_RDWR)
for fd in (0, 1, 2):
    os.dup2(null, fd)
os.closerange(3, 256)

def guard():
    asked = None
    while os.getppid() == shell:
        if parent_tmp and not os.path.isdir(parent_tmp):
            if asked is None:
                asked = time.time()
                os.kill(shell, signal.SIGTERM)
            elif time.time() - asked > 30:
                os.kill(shell, signal.SIGKILL)
        time.sleep(1)

def folder():
    """임시 폴더의 신원. 지워졌으면 None. 같은 경로에 새로 생긴 남의 폴더와 구별한다."""
    try:
        st = os.lstat(tmp)
        return st.st_dev, st.st_ino
    except OSError:
        return None

def stop_daemon(home):
    """데몬이 쥔 잠금으로 살아 있는지 본다. 살아 있으면 stop 을 보내고 True."""
    try:
        with open(os.path.join(home, "lock"), "a") as f:
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return False
    except FileNotFoundError:
        return False
    except OSError:
        pass
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
            s.settimeout(5)
            s.connect(os.path.join(home, "sock"))
            s.sendall((json.dumps({"op": "stop"}) + "\n").encode())
            s.recv(4096)
    except OSError:
        pass
    return True

mine = folder()
rd, wr = os.pipe()
if os.fork():
    os.close(rd)
    guard()
    os._exit(0)
os.setsid()
if os.fork():
    os._exit(0)
os.close(wr)
os.read(rd, 1)   # 파수가 끝날 때까지 기다린다

# 끝나는 중이던 명령이 데몬을 늦게 띄울 수 있어, 데몬이 없음을 1초 간격으로 세 번 이어서 본 뒤에 폴더를 지운다.
# 멈춰 둔 훑기가 쓰는 중이면 지우기가 덜 될 수 있어 폴더가 없어질 때까지 되풀이한다.
quiet = 0
for _ in range(120):
    if mine is None or folder() != mine:
        break
    left = [h for h in glob.glob(tmp + "/*/h") if stop_daemon(h)]
    quiet = 0 if left else quiet + 1
    if quiet >= 3:
        shutil.rmtree(tmp, ignore_errors=True)
    time.sleep(1)
PYEOF
python3 -I "$TMP/reaper.py" "$TMP" "$$" "${WATCHD_PARENT_TMP:-}" &

# ---- 도우미
cnt() { local n; n="$(grep -c "$2" "$1" 2>/dev/null)"; echo "${n:-0}"; }
# waitfor <초> <명령...>: 명령이 참이 될 때까지 0.2초마다 다시 본다. 한도는 벽시계 초로 잰다(되풀이 횟수로 세면 명령이 느릴수록
#   한도가 늘어난다). 한도는 WAIT_X(10)배로 늘린다 — 부하가 크면 훑기 한 번이 1분을 넘기도 한다. 참이 되면 바로 끝나는 상한이라
#   통과하는 실행을 늦추지 않는다. 배수는 여기 한 곳에서만 곱한다. $SECONDS 는 초 단위라 1초를 더해 한도가 짧아지지 않게 한다.
WAIT_X="${WATCHD_WAIT_X:-10}"
waitfor() { local end=$((SECONDS + $1 * WAIT_X + 1)); shift; while :; do "$@" && return 0; [ "$SECONDS" -ge "$end" ] && return 1; sleep 0.2; done; }
ge() { [ "$(cnt "$1" "$2")" -ge "$3" ]; }          # ge <파일> <패턴> <n>
has() { printf '%s' "$1" | grep -q -- "$2"; }
pyperm() { python3 -I -c "import os,sys;print(oct(os.stat(sys.argv[1]).st_mode & 0o777))" "$1"; }
# 1부의 데몬 주기(초). 데몬은 실수 주기를 받는다(watchd.py 의 float). 1초 대신 짧게 두어 「다음 주기」 를 기다리는 시간을 줄인다.
# 데몬의 제어 소켓 accept 시한이 0.2초라 실제 주기는 약 0.4초다.
IV=0.3
# 주기 훑기가 끼면 안 되는 사례의 주기(초). 「찌르기로 왔다」·「훑기가 몇 번이다」 는 주기가 어떤 기다림 한도보다도 길어야 뜻이 있다.
#   종전의 300초는 느린 기계에서 한도(훑기 시간에 비례)나 사례 전체 시간이 넘겼다.
LONG_IV=86400
# 「사건이 오지 않음」 을 확인하는 두 가지 대기.
#   scans_more <n> — 훑기가 이어지는 상태에서 쓴다. 지금부터 훑기가 n 번 더 시작될 때까지 기다린다. 훑기는 저장소마다
#                    직렬이므로 n=2 면 그 사이의 훑기 한 번이 전달·commit·beat 까지 끝난 것이다. 고정 대기와 달리 기계 속도에 맞춰진다.
#   quiet          — 훑기가 멈춘 상태(받는 세션 없음·자격 없음)에서 쓴다. 이때는 데몬이 밖으로 남기는 사건이 없어 폴링할 수 없다.
#                    먼저 status 로 데몬이 바뀐 상태를 판정했음을 확인하고(그 뒤로는 앞선 훑기의 commit·beat 가 남아 있지 않다),
#                    주기 세 번쯤의 고정 대기를 둔다.
scans_more() { local s; s="$(cnt "$F/calls" '^scan')"; waitfor 12 ge "$F/calls" '^scan' $((s + $1)); }
quiet() { sleep 1.2; }
INELIGIBLE='받을 자격 없음'

# 가짜 세션 소켓 서버(받은 글을 recv 파일에 덧붙임. mode 파일이 reject 면 받지 않고 바로 연결을 닫음)
cat >"$TMP/fake_sock.py" <<'PYEOF'
import os, socket, sys, threading, time
path, recv, modef = sys.argv[1:4]
# 띄운 시험 셸이 정리 없이 끝나면 스스로 끝난다.
def watch(shell):
    while os.getppid() == shell:
        time.sleep(1)
    os._exit(0)
threading.Thread(target=watch, args=(int(sys.argv[4]),), daemon=True).start()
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
    c.settimeout(60)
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

# end_case: 앞 사례의 데몬과 가짜 세션 소켓을 끝낸다. 사례마다 임시 홈이 따로라 뒤 사례는 앞 사례의 데몬을 쓰지 않는다.
#   두지 않으면 1부의 데몬(주기 약 0.4초)이 묶음이 끝날 때까지 계속 훑어 뒤 사례의 시간을 먹는다.
CASE_FAKES=""
end_case() {
  local p
  [ -n "${HOME_W:-}" ] && RD_WATCHD_HOME="$HOME_W" python3 -I "$WD" stop >/dev/null 2>&1
  for p in $CASE_FAKES; do stop_child "$p"; done
  return 0
}
# new_case <이름> [IDLE_EXIT]: 임시 홈·저장소·가짜 도구·환경을 만든다.
new_case() {
  end_case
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
if [ "$1 $2" = "agent get" ] && [ -f "$FAKE_HERDR_SLEEPF" ]; then
  s="$(cat "$FAKE_HERDR_SLEEPF")"; echo "$$" >"$FAKE_HERDR_SLEEPF.pid.n" && mv "$FAKE_HERDR_SLEEPF.pid.n" "$FAKE_HERDR_SLEEPF.pid"; exec sleep "$s"
fi
if [ "$1 $2" = "agent prompt" ]; then exit "$(cat "$FAKE_HERDR_RC" 2>/dev/null || echo 0)"; fi
exit 0
EOS
  chmod +x "$CASE/bin/ps" "$CASE/bin/herdr"
  touch -t 202001010000 "$CASE/mgrp"
  echo '{"crossSessionInbound":"accept"}' >"$CASE/cfg/settings.json"
  export RD_WATCHD_HOME="$HOME_W" RD_WATCHD_INTERVAL="$IV" RD_WATCHD_IDLE_EXIT="${2:-600}"
  export CLAUDE_CONFIG_DIR="$CASE/cfg" RD_WATCHD_MANAGED_DIR="$CASE/mgrp/ClaudeCode" RD_WATCHD_MANAGED_PREFS_DIR="$CASE/prefs"
  export PATH="$CASE/bin:$ORIG_PATH" FAKE_PS_CLAUDE_PID=424242 FAKE_PS_CMD="claude" FAKE_PS_START="$(( $(date +%s) - 100 ))"
  export FAKE_HERDR_LOG="$CASE/herdr.log" FAKE_HERDR_RC="$CASE/herdr.rc" FAKE_HERDR_SLEEPF="$CASE/herdr.sleep"
  start_fake s1
}
# fake_hc <status.state>: 가짜 hc. 빈 값이면 status 가 null 이다. 보내기의 종료 코드는 $CASE/hc.rc.
fake_hc() {
  local s=null; [ -n "$1" ] && s="{\"state\":\"$1\"}"
  printf '{"state":"live","status":%s}\n' "$s" >"$CASE/hc.get"
  cat >"$CASE/bin/hc.tmp" <<EOS
#!/bin/bash
echo "\$* id=\${HC_TERMINAL_ID:-none}" >>"$CASE/hc.log"
case "\$1" in get) cat "$CASE/hc.get" ;; send) exit "\$(cat "$CASE/hc.rc" 2>/dev/null || echo 0)" ;; esac
EOS
  chmod +x "$CASE/bin/hc.tmp"; mv "$CASE/bin/hc.tmp" "$CASE/bin/hc"
}
# start_fake <이름>: 가짜 세션 소켓을 띄우고 CLAUDE_CODE_MESSAGING_SOCKET 을 그 경로로 둔다. 서버 PID 는 LAST_FAKE_PID.
start_fake() {
  local n="$1"
  : >"$CASE/$n.recv"; echo ok >"$CASE/$n.mode"
  python3 -I "$TMP/fake_sock.py" "$CASE/$n.sock" "$CASE/$n.recv" "$CASE/$n.mode" "$$" &
  LAST_FAKE_PID=$!; FAKE_PIDS="$FAKE_PIDS $LAST_FAKE_PID"; CASE_FAKES="$CASE_FAKES $LAST_FAKE_PID"
  waitfor 5 test -S "$CASE/$n.sock"
  SOCK="$CASE/$n.sock"; RECV="$CASE/$n.recv"; MODEF="$CASE/$n.mode"
  export CLAUDE_CODE_MESSAGING_SOCKET="$SOCK"
}
reg() { OUT="$(cd "$REPO" && python3 -I "$WD" register "$@" 2>&1)"; RC=$?; }
st() { (cd "$REPO" && python3 -I "$WD" status 2>&1); }
st_has() { st | grep -q -- "$1"; }
# st_lacks 는 status 조회가 실패해도(데몬 없음) 참이다 — 데몬이 떠 있지 않아도 되는 자리(등록되지 않았음을 보는 곳)에서 쓴다.
# st_dropped 는 데몬이 답했고 그 답에 패턴이 없을 때만 참이다. 「데몬이 저장소·세션을 목록에서 뺐다」 를 볼 때 쓴다(데몬이 죽은 것을 빠진 것으로 읽지 않는다).
st_lacks() { ! st | grep -q -- "$1"; }
st_dropped() { local o; o="$(st)" || return 1; ! printf '%s\n' "$o" | grep -q -- "$1"; }
daemon_pid() { st | sed -n 's/^감시 데몬: PID \([0-9]*\),.*/\1/p'; }
age_managed() { touch -t 202001010000 "$CASE/mgrp" "$CASE/mgrp/ClaudeCode" "$CASE/mgrp/ClaudeCode"/* "$CASE/mgrp/ClaudeCode/managed-settings.d"/* 2>/dev/null; return 0; }
recv_lines() { grep -c . "$RECV" 2>/dev/null || true; }
ok0() { [ "$RC" -eq 0 ]; }
rc_is() { [ "$RC" -eq "$1" ]; }
gone() { ! kill -0 "$1" 2>/dev/null; }
nofile() { [ ! -f "$1" ]; }


# ======================================================================
# 2부(실제 사슬)의 도우미. 임시 git 저장소에 이 저장소의 scripts 를 놓고 실제 rd watch·scan.sh·watch.sh·publish_queue.sh·
# session_start.sh·promote.sh 를 씁니다. herdr·ps 는 PATH 앞의 가짜 실행 파일, 세션 소켓은 python 가짜입니다.
DPIDS=""
new2() {
  end_case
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
  export RD_WATCHD_HOME="$HOME_W" RD_WATCHD_INTERVAL="${2:-$LONG_IV}" RD_WATCHD_IDLE_EXIT="${3:-600}"
  export CLAUDE_CONFIG_DIR="$CASE/cfg" RD_WATCHD_MANAGED_DIR="$CASE/mgrp/ClaudeCode" RD_WATCHD_MANAGED_PREFS_DIR="$CASE/prefs"
  export PATH="$CASE/bin:$ORIG_PATH" FAKE_PS_CLAUDE_PID=424242 FAKE_PS_CMD="claude" FAKE_PS_START="$(( $(date +%s) - 100 ))"
  unset FAKE_PS_HOST_PID FAKE_PS_HOST_CMD FAKE_PS_FAIL RD_CHILD_SESSION HERDR_ENV HERDR_PANE_ID ORCA_TERMINAL_HANDLE ORCA_AGENT_SESSION_ID HC_TERMINAL_ID
  unset RD_WATCH_SCAN_TRACE RD_WATCH_SCAN_PAUSE_FILE RD_WATCH_SCAN_STOP_AT RD_WATCH_SCAN_RO_LINES RD_WATCH_SCAN_RO_QUEUE
  export FAKE_HERDR_LOG="$CASE/herdr.log" FAKE_HERDR_RC="$CASE/herdr.rc" FAKE_HERDR_DIR="$CASE/hd" FAKE_HERDR_AGENTS="$CASE/agents.json"
  export RD_PQ_POLL=0.2
  start_fake s1
}
rreg() { OUT="$(cd "$REPO" && bash rd-workflow/scripts/rd watch register "$@" 2>&1)"; RC=$?; }
# pubreq: 작업 worktree(WT)에서 발행을 요청한다. 제품은 요청 뒤의 찌르기를 0.1초씩 20번(약 2초) 기다리고 끊는다. 실제로는 30초 주기가
#   메우지만 여기는 주기가 하루라, 부하로 python 이 늦게 뜨면 첫 줄이 오지 않는다. 그 기다림만 3초씩 20번으로 늘린다.
pubreq() {
  ( sleep() { [ "$1" = 0.1 ] && set -- 3; command sleep "$@"; }; export -f sleep
    cd "$WT" && bash rd-workflow/scripts/rd publish request ) >"$CASE/req.out" 2>&1
}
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

# p2_setup: 2부 묶음이 시작할 때마다 부른다. 환경을 2부용으로 맞추고, 처음 한 번만 기준 저장소를 준비한다.
#   병렬 실행의 자식은 부모가 만든 기준 저장소(WATCHD_BASE2)를 받아 쓴다 — clone 만 하므로 나눠 써도 된다.
_P2_READY=""
p2_setup() {
  # 부하가 큰 기계에서는 훑기 한 번이 데몬의 기본 시한(60초)을 넘을 수 있어 2부는 시한을 넉넉히 둡니다.
  export RD_WATCHD_SCAN_TIMEOUT=600
  unset RD_CHILD_SESSION HERDR_ENV HERDR_PANE_ID ORCA_TERMINAL_HANDLE ORCA_AGENT_SESSION_ID HC_TERMINAL_ID
  unset RD_WATCH_SCAN_TRACE RD_WATCH_SCAN_PAUSE_FILE RD_WATCH_SCAN_STOP_AT RD_WATCH_SCAN_RO_LINES RD_WATCH_SCAN_RO_QUEUE
  [ -n "$_P2_READY" ] && return 0
  _P2_READY=1
  echo
  echo "######## 2부: 실제 사슬"
  if [ -n "${WATCHD_BASE2:-}" ] && [ -d "$WATCHD_BASE2/.git" ]; then
    BASE2="$WATCHD_BASE2"
  else
    source "$SCRIPT_DIR/../_template_gitignore.sh"
    TPL_GI="$(rd_template_gitignore "$SCRIPT_DIR/..")" || { echo "test_watchd.sh: 템플릿 .gitignore 를 찾지 못했습니다" >&2; exit 1; }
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
  fi
  # WS: 실제 훑기 한 번이 끝나기를 기다릴 때 waitfor 에 넘기는 값. 실제 한도는 waitfor 가 WAIT_X 를 곱한 벽시계 초다.
  WS=60
}

# ======================================================================
# 사례 묶음과 병렬 실행. 묶음 고르기(WATCHD_TEST_PARTS)도 WATCHD_SERIAL=1 도 없으면 이 파일을 묶음마다 자식 프로세스로 동시에 돌리고
# 결과를 모은다. 이 시험은 CPU 보다 기다림(데몬 주기, 실제 훑기, 프로세스 기동)이 대부분이라 동시에 돌리면 거의 그만큼 빨라진다.
#   a1~a6 = 1부(데몬 단독), b1~b8 = 2부(실제 사슬), t0 = 느린 상대를 기다리지 않는지 보는 두 사례(13c·13e).
#   t0 은 먼저 혼자 돌린다(13c 는 4초 걸리는 생존 확인이 도는 사이에 status 가 답하는 것을 본다).
PARTS_PARALLEL="a1 a2 a3 a4 a5 a6 b1 b2 b3 b4 b5 b6 b7 b8"
want() { [[ -z "${WATCHD_TEST_PARTS:-}" || " $WATCHD_TEST_PARTS " == *" $1 "* ]]; }
# 묶음 이름은 아래 `if want <묶음>; then` 줄에서 읽는다.
source "$SCRIPT_DIR/../fixtures/case_filter.sh"
rd_check_case_names WATCHD_TEST_PARTS "$(sed -nE 's/^if want ([a-z0-9]+); then$/\1/p' "$SCRIPT_DIR/test_watchd.sh")" || exit 2
if [[ -z "${WATCHD_TEST_PARTS:-}${WATCHD_SERIAL:-}" ]]; then
  T0=$SECONDS
  # 2부의 기준 저장소는 여기서 한 번만 만든다. 서브셸에서 해 부모의 환경을 그대로 둔다.
  ( p2_setup )
  export WATCHD_BASE2="$TMP/base2" WATCHD_PARENT_TMP="$TMP"
  WATCHD_TEST_PARTS=t0 bash "$SCRIPT_DIR/test_watchd.sh" >"$TMP/part-t0.out" 2>"$TMP/part-t0.err"
  wd_pids=""
  for wd_p in $PARTS_PARALLEL; do
    WATCHD_TEST_PARTS="$wd_p" bash "$SCRIPT_DIR/test_watchd.sh" >"$TMP/part-$wd_p.out" 2>"$TMP/part-$wd_p.err" &
    wd_pids="$wd_pids $!"
  done
  echo "병렬 $(echo $PARTS_PARALLEL | wc -w | tr -d ' ')묶음 시작 — 묶음 출력은 모두 끝난 뒤 차례로 보입니다. 실행 중 로그: $TMP/part-<묶음>.out·.err"
  wd_rc=0
  for wd_pid in $wd_pids; do wait "$wd_pid" || wd_rc=1; done
  for wd_p in t0 $PARTS_PARALLEL; do
    echo "== 묶음 $wd_p =="
    cat "$TMP/part-$wd_p.out"
    cat "$TMP/part-$wd_p.err" >&2
    wd_line="$(grep '^test_watchd.sh: PASS=' "$TMP/part-$wd_p.out" | tail -1)"
    [ -n "$wd_line" ] || { echo "  FAIL: 묶음 $wd_p 가 결과 줄 없이 끝났습니다" >&2; FAIL=$((FAIL+1)); continue; }
    wd_n="${wd_line#*PASS=}"; wd_n="${wd_n%% *}"; PASS=$((PASS + wd_n))
    wd_n="${wd_line#*FAIL=}"; wd_n="${wd_n%% *}"; FAIL=$((FAIL + wd_n))
  done
  echo
  echo "test_watchd.sh: PASS=$PASS FAIL=$FAIL (병렬, 소요 $((SECONDS - T0))초)"
  [ "$FAIL" -eq 0 ] && [ "$wd_rc" -eq 0 ]
  exit
fi

# ======================================================================
if want a1; then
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
scans_more 2 || fail "전달 뒤 훑기가 두 번 더 돌지 않음(시간 초과) — 아래 「다시 가지 않음」 은 훑기가 이어질 때만 뜻이 있다"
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

echo "== 4b. herdr app 통로"
new_case c4b
unset CLAUDE_CODE_MESSAGING_SOCKET
fake_hc done; export HC_TERMINAL_ID=t-launcher
echo 9 >"$CASE/hc.rc"; echo "STREAM s3 blocked" >"$F/lines"
reg --hc-terminal t7; ok0 || fail "herdr app 등록 실패: $OUT"
waitfor 12 ge "$CASE/hc.log" '^send ' 2
check "거절 동안 commit 없이 다시 시도하고 세션이 목록에 남음" test "$(cnt "$F/calls" '^commit')" -eq 0 -a "$(st | grep -c 'hc-prompt t7')" -eq 1
echo 0 >"$CASE/hc.rc"
waitfor 12 nofile "$F/lines"
# 데몬이 물려받은 HC_TERMINAL_ID 가 남으면 hc 가 글을 태그로 감싼다.
check "거절을 멈추면 한 줄로 도착하고 HC_TERMINAL_ID 를 넘기지 않음" test "$(grep -c "^send --json -- t7 \[rd-watch\] $REPO 감시 사건 1건 — .* ; STREAM s3 blocked id=none$" "$CASE/hc.log")" -ge 1
# 상태가 빈 터미널은 확인 창이 떠 있거나 AI 가 끝나고 셸로 돌아온 것이다. 셸에 보내면 글이 명령으로 실행되므로 보내지 않되, 등록은 남긴다.
fake_hc ""; waitfor 12 st_has 'hc-prompt t7 — 살아 있음, 받을 자격 없음'
n="$(cnt "$CASE/hc.log" '^send ')"; echo "STREAM s3 idle" >"$F/lines"; quiet
check "상태를 알리지 않는 동안 보내지 않고 등록은 남음" test "$(st | grep -c 'hc-prompt t7')" -eq 1 -a "$(cnt "$CASE/hc.log" '^send ')" -eq "$n"
printf 'x' >"$CASE/hc.get"; waitfor 12 st_has '조회하지 못했습니다'
check "조회 실패도 등록을 지우지 않음" st_has 'hc-prompt t7 — 살아 있음, 받을 자격 없음'
fake_hc working; waitfor 12 nofile "$F/lines"
check "상태가 돌아오면 재등록 없이 밀린 줄이 도착" test "$(grep -c '^send .* ; STREAM s3 idle id=none$' "$CASE/hc.log")" -ge 1
printf '{"state":"finished","status":null}' >"$CASE/hc.get"; waitfor 12 st_lacks 'hc-prompt t7'
check "끝난 터미널은 받는 세션에서 빠짐" st_lacks 'hc-prompt t7'
unset HC_TERMINAL_ID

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
stop_child "$A_PID"
waitfor 12 st_dropped 's1.sock'
check "생존 확인이 실패한 세션만 빠짐" test "$(st | grep -c '받는 세션')" -eq 1 -a "$(st | grep -c 's2.sock')" -eq 1
echo "STREAM s6 blocked" >"$F/lines"
waitfor 12 ge "$B_RECV" . 1
check "남은 세션이 받음" test "$(grep -c . "$B_RECV")" -eq 1
fi

if want a2; then
echo "== 6. 받는 세션 없음 (AC7)"
new_case c6
reg; ok0 || fail "등록 실패: $OUT"
waitfor 12 ge "$F/calls" '^beat' 1
stop_child "$LAST_FAKE_PID"
# 생존 확인이 실패하면 데몬이 그 세션을 빼고, 세션이 없어진 저장소도 목록에서 뺀다. 그 판정을 본 뒤에 기준 횟수를 읽는다.
waitfor 12 st_dropped "저장소 $REPO"
check "받는 세션이 없어지면 데몬이 살아 있는 채로 저장소를 목록에서 뺌" st_dropped "저장소 $REPO"
S0="$(cnt "$F/calls" '^scan')"; B0="$(cnt "$F/calls" '^beat')"
quiet
check "받는 세션이 없으면 훑지 않고 beat 도 없음" test "$(cnt "$F/calls" '^scan')" = "$S0" -a "$(cnt "$F/calls" '^beat')" = "$B0"

echo "== 7. 종료 코드 4 는 줄을 전달하되 beat 없음 (AC7)"
new_case c7
echo 4 >"$F/scan_rc"; echo "QUEUE 조회 실패 (rc=1): x" >"$F/lines"
reg; ok0 || fail "등록 실패: $OUT"
waitfor 12 ge "$RECV" . 1
check "rc 4 의 줄을 전달" test "$(recv_lines)" -ge 1
waitfor 5 ge "$F/calls" '^commit' 1
check "전달에 성공했으니 commit 은 함" test "$(cnt "$F/calls" '^commit')" -ge 1
scans_more 2 || fail "commit 뒤 훑기가 두 번 더 돌지 않음(시간 초과) — 아래 「beat 없음」 은 훑기가 이어질 때만 뜻이 있다"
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
# 이 사례는 거부(7)만 이어지는 동안 beat 가 한 번도 없었음을 확인한 뒤, 등록에 성공하는 짧은 틈(등록 0 → unregister)을 확인한다.
# 주기는 1초로 둔다(뒤의 「다음 주기에 줄이 도착」 대기).
export RD_WATCHD_INTERVAL=1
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
  rm -f "$s"
done
echo 'not json' >"$MD/managed-settings.json"; age_managed; reg; check "관리 설정이 JSON 이 아니면 7" rc_is 7
rm -f "$MD/managed-settings.json"
touch "$CASE/prefs/com.anthropic.claudecode.plist"; age_managed; reg
check "관리 프로파일 plist 가 있으면 7" rc_is 7
check "7 인 동안 소켓에 아무것도 안 쓰이고 beat 도 없음" test "$(recv_lines)" -eq 0 -a "$(cnt "$F/calls" '^beat')" -eq 0
rm -f "$CASE/prefs/com.anthropic.claudecode.plist"
# 등록에 성공하는 틈(다른 키만 → 등록 0 → unregister)은 위 「7 인 동안」 판정 뒤에 둔다. 틈 사이에 주기 훑기가 끼면 정상 beat 가
# 남는데, 판정 앞에 두면 그 beat 가 거부 구간의 beat 로 세어진다(2026-12-20 부하에서 해제가 주기보다 늦어 FAIL).
for s in "$MD/managed-settings.json" "$MD/managed-settings.d/20-x.json" "$CASE/cfg/remote-settings.json"; do
  echo '{"model":"x"}' >"$s"; age_managed; reg
  check "관리 설정 $(basename "$s") 에 다른 키만 → 등록 0" ok0
  (cd "$REPO" && python3 -I "$WD" unregister) >/dev/null 2>&1
  rm -f "$s"
done
echo '{"forceLoginMethod":"claudeai","forceLoginOrgUUID":"u"}' >"$MD/managed-settings.json"
echo '{"channelsEnabled":true,"companyAnnouncements":["a"],"env":{"A":"1"},"model":"m"}' >"$CASE/cfg/remote-settings.json"
age_managed; reg; check "작성 맥과 같은 조합에서 등록 0" ok0
echo "STREAM s9 blocked" >"$F/lines"
waitfor 12 ge "$RECV" . 1
check "같은 조합에서 다음 주기에 줄이 도착" test "$(recv_lines)" -ge 1
waitfor 5 nofile "$F/lines"; check "도착 뒤 commit" test ! -f "$F/lines"
fi

if want a3; then
echo "== 10. 등록 뒤 자격 변화 (AC7·AC12)"
new_case c10
reg; ok0 || fail "등록 실패: $OUT"
waitfor 12 ge "$F/calls" '^beat' 1
echo '{"crossSessionInbound":"refuse"}' >"$CASE/cfg/settings.json"
waitfor 12 st_has "$INELIGIBLE"
S0="$(cnt "$F/calls" '^scan')"; C0="$(cnt "$F/calls" '^commit')"; B0="$(cnt "$F/calls" '^beat')"
echo "STREAM s10 blocked" >"$F/lines"
quiet
check "자격을 잃으면 훑지도 commit·beat 도 하지 않음" test "$(cnt "$F/calls" '^scan')" = "$S0" -a "$(cnt "$F/calls" '^commit')" = "$C0" -a "$(cnt "$F/calls" '^beat')" = "$B0"
check "자격을 잃으면 소켓에 아무것도 안 쓰임" test "$(recv_lines)" -eq 0
check "status 에 자격 없음 사유" st_has '받을 자격 없음 (사유: .*crossSessionInbound'
echo '{"crossSessionInbound":"accept"}' >"$CASE/cfg/settings.json"
waitfor 12 ge "$RECV" . 1
check "accept 로 되돌리면 재등록 없이 줄이 도착" test "$(recv_lines)" -eq 1
waitfor 5 nofile "$F/lines"; check "도착 뒤 commit" test ! -f "$F/lines"
MD="$CASE/mgrp/ClaudeCode"; mkdir -p "$MD"; echo '{"policyHelper":"/bin/true"}' >"$MD/managed-settings.json"; age_managed
waitfor 12 st_has "$INELIGIBLE"
echo "STREAM s10b blocked" >"$F/lines"; quiet
check "등록 뒤 관리 설정 소스에 policyHelper 가 생기면 전달 안 됨" test "$(recv_lines)" -eq 1 -a -f "$F/lines"

echo "== 11. 훑는 동안 자격이 바뀜 (AC7·AC12)"
new_case c11
reg; ok0 || fail "등록 실패: $OUT"
waitfor 12 ge "$F/calls" '^beat' 1
touch "$F/hold"; S0="$(cnt "$F/calls" '^scan')"
waitfor 12 ge "$F/calls" '^scan' $((S0+1))
echo '{"crossSessionInbound":"refuse"}' >"$CASE/cfg/settings.json"
B0="$(cnt "$F/calls" '^beat')"; C0="$(cnt "$F/calls" '^commit')"
rm -f "$F/hold"; waitfor 12 st_has "$INELIGIBLE"; quiet
check "빈 훑기 중 자격을 잃으면 commit·beat 가 갱신되지 않음" test "$(cnt "$F/calls" '^beat')" = "$B0" -a "$(cnt "$F/calls" '^commit')" = "$C0"
echo '{"crossSessionInbound":"accept"}' >"$CASE/cfg/settings.json"
waitfor 5 ge "$F/calls" '^beat' $((B0+1))
touch "$F/hold"; S0="$(cnt "$F/calls" '^scan')"
waitfor 12 ge "$F/calls" '^scan' $((S0+1))
echo "STREAM s11 blocked" >"$F/lines"
echo '{"crossSessionInbound":"refuse"}' >"$CASE/cfg/settings.json"
C0="$(cnt "$F/calls" '^commit')"; B0="$(cnt "$F/calls" '^beat')"
rm -f "$F/hold"; waitfor 12 st_has "$INELIGIBLE"; quiet
check "줄을 낸 훑기 중 자격을 잃으면 소켓에 아무것도 안 쓰이고 commit·beat 없음" test "$(recv_lines)" -eq 0 -a "$(cnt "$F/calls" '^commit')" = "$C0" -a "$(cnt "$F/calls" '^beat')" = "$B0" -a -f "$F/lines"
echo '{"crossSessionInbound":"accept"}' >"$CASE/cfg/settings.json"
waitfor 12 ge "$RECV" . 1
check "accept 로 되돌리면 다음 주기에 그 줄이 도착" test "$(recv_lines)" -eq 1
fi

if want a4; then
echo "== 12. 시스템 관리 설정이 세션 시작 뒤에 바뀜 (D8)"
new_case c12
MD="$CASE/mgrp/ClaudeCode"; mkdir -p "$MD"; echo '{"model":"x"}' >"$MD/managed-settings.json"; age_managed
reg; ok0 || fail "등록 실패: $OUT"
waitfor 12 ge "$F/calls" '^beat' 1
echo '{"model":"y"}' >"$MD/managed-settings.json"
waitfor 12 st_has '세션 시작 뒤에 바뀌었습니다'
echo "STREAM s12 blocked" >"$F/lines"; quiet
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
waitfor 12 st_has "$INELIGIBLE"
echo "STREAM s12b blocked" >"$F/lines"; quiet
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
waitfor 12 st_has "$INELIGIBLE"
R0="$(recv_lines)"
echo "STREAM s12c2 blocked" >"$F/lines"; quiet
check "세션 시작 뒤 관리 설정 폴더가 생기면 소켓에 더 쓰이지 않음" test "$(recv_lines)" -eq "$R0" -a -f "$F/lines"
fi

if want a5; then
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
export RD_WATCHD_INTERVAL="$LONG_IV"
echo 3 >"$F/scan_rc"
reg; ok0 || fail "등록 실패: $OUT"
# 등록은 훑기를 일으키지 않고 주기는 하루이므로, 첫 훑기(남은 일 없음 1번째)는 찌르기로 일으킵니다.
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
export RD_WATCHD_INTERVAL="$LONG_IV"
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
# 해제 판정은 beat 뒤에 옵니다(데몬 안에서 beat 명령이 끝난 바로 다음 줄). 판정이 끝날 틈을 두고 읽습니다(맞는 구현에서는 기다림과 무관하게 남습니다).
sleep 0.5
check "3 → 실패 → 3 뒤에는 저장소가 남음" st_has "저장소 $REPO"
(cd "$REPO" && python3 -I "$WD" poke)
waitfor 12 ge "$F/calls" '^beat' 3
waitfor 12 st_dropped "저장소 $REPO"
check "네 번째 훑기(3)가 끝난 뒤 저장소가 빠짐" test "$(cnt "$F/calls" '^scan')" -eq 4 -a "$(cnt "$F/calls" '^beat')" -eq 3
check "이어진 3 두 번째에서 저장소가 빠짐" st_dropped "저장소 $REPO"
export RD_WATCHD_INTERVAL="$IV"

echo "== 13d. 훑기가 주기보다 길어도 찌르기가 없으면 빈 저장소를 뺌"
new_case c13d
echo 3 >"$F/scan_rc"; echo 0.8 >"$F/scan_sleep"   # 훑기 한 번이 주기(약 0.4초)의 두 배
reg; ok0 || fail "등록 실패: $OUT"
(cd "$REPO" && python3 -I "$WD" poke)
waitfor 20 st_dropped "저장소 $REPO"
check "주기 예약만 겹치면 남은 일 없음 두 번 뒤 저장소가 빠짐" st_dropped "저장소 $REPO"
fi

if want t0; then
echo "== 13c. status 는 느린 생존 확인을 기다리지 않음"
new_case c13c
unset CLAUDE_CODE_MESSAGING_SOCKET
reg --herdr-pane pane-9; ok0 || fail "herdr 등록 실패: $OUT"
waitfor 12 ge "$F/calls" '^beat' 1
echo 4 >"$FAKE_HERDR_SLEEPF"
# 벽시계 문턱 대신 순서로 본다 — status 답을 받은 때 그 생존 확인이 아직 도는 중인가. 외부 명령을 부르면 그 기동 지연이 순서를 뒤집으므로
#   이미 뜬 python 하나가 「도는 중임을 확인 → 요청 → 답 → 아직 도는 중인지」 를 이어서 한다. 요청 직전에 확인이 끝날 수 있어 다섯 번까지 본다
#   (기다리는 구현이면 답이 늘 확인이 끝난 뒤에 온다).
cat >"$CASE/ahead.py" <<'PYEOF'
import json, os, socket, sys, time
sockp, pidf = sys.argv[1:3]
def running():
    try:
        pid = int(open(pidf).read()); os.kill(pid, 0); return pid
    except (OSError, ValueError):
        return 0
end = time.time() + 120; tries = 0
while time.time() < end and tries < 5:
    pid = running()
    if not pid:
        time.sleep(0.01); continue
    tries += 1
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); s.settimeout(60)
    s.connect(sockp); s.sendall(b'{"op": "status", "v": 1}\n')
    buf = b""
    while b"\n" not in buf:
        d = s.recv(65536)
        if not d: break
        buf += d
    s.close()
    try: os.kill(pid, 0)
    except OSError: continue
    sys.exit(0 if json.loads(buf.decode()).get("ok") else 1)
sys.exit(1)
PYEOF
check "4초 걸리는 생존 확인이 도는 사이에 status 가 답함" python3 -I "$CASE/ahead.py" "$HOME_W/sock" "$FAKE_HERDR_SLEEPF.pid"
SOUT="$(st)"
check "status 에 그 세션이 보임" has "$SOUT" 'herdr-prompt pane-9'
rm -f "$FAKE_HERDR_SLEEPF"

echo "== 13e. 등록·찌르기의 연결 확인은 status 가 느려도 ping 으로 진행"
new_case c13e
# 상태 응답만 6초 걸리는 가짜 데몬. 잠금을 쥐어 진짜 데몬이 대신 뜨지 못하게 한다.
# 첫 연결에는 답하지 않아, 등록이 데몬을 띄운 뒤의 기동 대기(wait_status)를 지나게 한다.
mkdir -m 700 "$HOME_W"
cat >"$CASE/fake_ctl.py" <<'PYEOF'
import fcntl, json, os, socket, sys, threading, time
home, logf = sys.argv[1:3]
# 띄운 시험 셸이 정리 없이 끝나면 스스로 끝난다.
def watch(shell):
    while os.getppid() == shell:
        time.sleep(1)
    os._exit(0)
threading.Thread(target=watch, args=(int(sys.argv[3]),), daemon=True).start()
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
python3 -I "$CASE/fake_ctl.py" "$HOME_W" "$CASE/ops" "$$" &
EXTRA_PIDS="$EXTRA_PIDS $!"
waitfor 5 test -S "$HOME_W/sock"
echo '{"repos":{"x":{}}}' >"$HOME_W/registry.json"
# status 를 부르지 않았다는 아래 기록이 「느린 status 를 기다리지 않음」 의 증거다(벽시계로 재지 않는다).
reg; (cd "$REPO" && python3 -I "$WD" poke); PRC=$?
check "등록·찌르기 모두 종료 코드 0" test "$RC" -eq 0 -a "$PRC" -eq 0
check "연결 확인·기동 대기에 status 를 쓰지 않음" test "$(cnt "$CASE/ops" '^status')" -eq 0 -a "$(cnt "$CASE/ops" '^ping')" -ge 2
fi

if want a6; then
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
fi

if want b1; then
p2_setup
echo "== 16. 찌르기 → 실제 훑기 → QUEUE 줄, 대기 사유 변화, 발행 결과 줄 (AC3)"
new2 d1
mk_work2 pub1
rreg; ok0 || fail "등록 실패: $OUT"; trk
pubreq; REQRC=$?
[ "$REQRC" -eq 0 ] || fail "발행 요청 실패(rc=$REQRC): $(head -3 "$CASE/req.out")"
# 주기는 하루(LONG_IV)라, 찌르기가 없으면 이 줄은 기다림 한도 안에 오지 않는다.
waitfor $WS msg_has 'QUEUE pub1'
check "주기가 하루여도 요청 뒤 찌르기로 QUEUE 줄이 도착" msg_has 'QUEUE pub1'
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
fi

if want b2; then
p2_setup
echo "== 17. 전달 거절 동안 훑기를 두 번 돌려도 기록 불변, 풀면 같은 결과 줄과 REPORT 줄 (AC12)"
new2 d2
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
new2 d3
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
fi

if want b3; then
p2_setup
echo "== 19. 큐 조회 실패 (AC7)"
new2 d4
mk_work2 qf1
rreg; ok0 || fail "등록 실패: $OUT"; trk
pubreq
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

echo "== 20. 결과를 알린 뒤·취소한 뒤에는 scan.sh 가 3 을 냄"
# 「3 이 두 번 이어지면 데몬이 저장소를 목록에서 뺀다」 는 1부 13f·13d 가 대역 scan.sh 로 확인한다.
# 여기서는 실제 scan.sh 가 3 을 내는지만 본다(실제 데몬으로 같은 해제를 다시 기다리던 단언은 뺐다 — 실제 훑기 네 번 이상).
new2 d5
pqset zz state=done notified=done seq=5
scanx -- --gen-out "$CASE/g1"
check "알린 done 요청 파일이 남아 있어도 scan.sh 가 3" test "$RC" -eq 3
# 데몬은 훑기가 세대 번호를 남기고 그 세대의 commit 까지 간 뒤에야 빈 훑기로 센다(watchd.py run_repo). 1부의 대역 scan.sh 는 늘
#   세대를 남기므로, 실제 scan.sh 가 3 을 낼 때도 세대를 남기고 commit 이 0 인지는 여기서 본다.
check "3 을 낸 훑기도 세대 번호를 남김" test -s "$CASE/g1"
scanx -- --commit "$(cat "$CASE/g1" 2>/dev/null)"
check "3 을 낸 세대의 commit 이 0" test "$RC" -eq 0
pqset zz state=cancelled notified=
scanx -- --gen-out "$CASE/g2"
check "취소된 요청 파일이 남아 있어도 scan.sh 가 3" test "$RC" -eq 3
check "취소 뒤의 훑기도 세대 번호를 남김" test -s "$CASE/g2"
fi

if want b4; then
p2_setup
echo "== 21. session_start.sh hook 의 등록 (AC6, D8)"
# hook 의 등록 시한은 이 테스트에서 넉넉히 둡니다(느린 기계에서도 hook 등록 단언을 건너뛰지 않기 위함).
export RD_WATCHD_HOOK_TIMEOUT=120
hchk() { local d="$1"; shift; check "$d" "$@"; }
hook() { ( cd "$REPO" && printf '{"source":"startup"}' | env "$@" bash rd-workflow/scripts/hooks/session_start.sh 2>/dev/null ); }
new2 h1
add_report a.md x
HOUT="$(hook A=1)"
trk
hchk "기본 체크아웃에서 hook 을 실행하면 등록됨" st_has claude-socket
hchk "hook 출력에 감시 줄이 없음" lacks "$HOUT" '감시'
# 없으면 새는 실수: 끝난 작업의 worktree 에 셸이 서 있는 호출 세션이 줄기로 판정돼 감시를 받지 못한다.
git -C "$REPO" worktree add -q -b fr/old "$CASE/w-old" >/dev/null 2>&1
OUT="$(cd "$CASE/w-old" && bash "$REPO/rd-workflow/scripts/rd" watch register 2>&1)"; RC=$?
check "옛 worktree 에 서서 기본 체크아웃의 rd 로 등록하면 0" rc_is 0
OUT="$(cd "$CASE/w-old" && bash rd-workflow/scripts/rd watch register 2>&1)"; RC=$?
check "worktree 안의 rd 로 등록하면 3" rc_is 3
# 없으면 새는 실수: 다른 저장소에 서서 부르면 그 저장소가 등록되고 이 저장소의 알림은 오지 않는다.
git init -q "$CASE/other"
OUT="$(cd "$CASE/other" && bash "$REPO/rd-workflow/scripts/rd" watch register 2>&1)"; RC=$?
check "다른 저장소에 서서 부르면 rd 가 놓인 저장소만 등록" test "$RC" -eq 0 -a "$(python3 -I -c 'import json,os,sys
print(" ".join(os.path.basename(os.path.dirname(r))+"/"+os.path.basename(r) for r in json.load(open(sys.argv[1]))["repos"]))' "$HOME_W/registry.json")" = h1/repo
new2 h2
add_report a.md x
HOUT="$(hook RD_CHILD_SESSION=1)"
hchk "RD_CHILD_SESSION=1 이면 등록되지 않음" st_lacks claude-socket
new2 h3
add_report a.md x
idx_up orc launch-backend=orca launch=launching launch-tab=term_h3
HOUT="$(hook ORCA_TERMINAL_HANDLE=term_h3)"
hchk "Orca 식별자와 launching 인 Orca 행이 있으면 hook 이 등록하지 않음" st_lacks claude-socket
OUT="$(cd "$REPO" && env ORCA_TERMINAL_HANDLE=term_h3 bash rd-workflow/scripts/rd watch register 2>&1)"; RC=$?
check "Orca 식별자가 색인의 launch-tab 과 같으면 등록은 3" rc_is 3
new2 h4
add_report a.md x
HOUT="$(hook ORCA_TERMINAL_HANDLE=term_h4)"; trk
hchk "launching 인 Orca 행이 없으면 hook 이 등록함" st_has claude-socket
new2 h5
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
new2 h6
export FAKE_PS_FAIL=1
OUT="$(cd "$REPO" && env -u CLAUDE_CODE_MESSAGING_SOCKET HERDR_ENV=1 HERDR_PANE_ID=pane-9 bash rd-workflow/scripts/rd watch register 2>&1)"; RC=$?; trk
check "ps 를 실행할 수 없고 HERDR 변수만 있으면 등록 0" rc_is 0
check "그때 herdr-prompt 통로로 등록됨" st_has 'herdr-prompt pane-9'
OUT="$(cd "$REPO" && env -u CLAUDE_CODE_MESSAGING_SOCKET HERDR_ENV=1 HERDR_PANE_ID=pane-8 ORCA_TERMINAL_HANDLE=term_h6 bash rd-workflow/scripts/rd watch register 2>&1)"; RC=$?
check "ps 를 실행할 수 없어도 Orca 식별 변수가 있으면 등록이 4" rc_is 4
unset FAKE_PS_FAIL
new2 h7
fake_hc working
OUT="$(cd "$REPO" && env -u CLAUDE_CODE_MESSAGING_SOCKET HC_TERMINAL_ID=t7 ORCA_TERMINAL_HANDLE=term_h7 bash rd-workflow/scripts/rd watch register 2>&1)"; RC=$?
check "Orca 터미널에 샌 HC_TERMINAL_ID 로는 등록이 4" rc_is 4
OUT="$(cd "$REPO" && env -u CLAUDE_CODE_MESSAGING_SOCKET HC_TERMINAL_ID=t7 bash rd-workflow/scripts/rd watch register 2>&1)"; RC=$?; trk
check "herdr app 터미널이면 hc-prompt 통로로 등록됨" test "$RC" -eq 0 -a "$(st | grep -c 'hc-prompt t7')" -eq 1

echo "== 22. 알리지 않은 31일 전 결과와 새 세션의 hook (AC6)"
new2 s1c
rreg; ok0 || fail "등록 실패: $OUT"; trk
stop_child "$LAST_FAKE_PID"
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
fi

if want b5; then
p2_setup
echo "== 23. scan.sh 단독: 쓰기 실패·stdout 닫힘 (AC12)"
# 23b 는 publish_queue.sh scan 이 묶음 폴더에 쓰다 실패한 경우다(줄은 썼고 열쇠를 쓰지 못함). scan.sh 가 그 실패 코드(6)를 무시하면
#   덜 쓴 세대를 current 로 내놓는다 — 23c 는 current 를 바꾼 뒤의 실패, 23d 는 두 하위 명령이 성공한 뒤의 중단이라 이 갈래를 타지 않는다.
#   lines 를 읽기 전용으로 바꾸는 사례(종전 23a, RD_WATCH_SCAN_RO_LINES)는 두지 않는다. 같은 갈래를 타고, 그 갈래를 꺼도
#   뒤따르는 watch.sh 의 쓰기 실패로 통과해 23b 가 못 잡는 실수를 따로 잡지 않는다(변이로 확인).
# 23b. publish_queue.sh scan 이 lines 를 쓴 직후 queue 를 읽기 전용으로 바꿈
new2 g2
pqset zz state=done seq=12
scanx RD_WATCH_SCAN_RO_QUEUE=1 -- --gen-out "$CASE/g"
check "RO_QUEUE: 6 으로 끝남" test "$RC" -eq 6
check "RO_QUEUE: current 가 바뀌지 않음" test -z "$(cur_gen)"
check "RO_QUEUE: notified 가 그대로" test -z "$(req_get zz notified)"
scanx -- --gen-out "$CASE/g"
check "RO_QUEUE: 지점 없이 다음 scan.sh 가 같은 요청 번호의 결과 줄을 한 번 냄" test "$(printf '%s\n' "$OUT" | grep -c '^발행 결과 zz: 성공.*\[요청 12\]$')" -eq 1
# 23c. stdout 을 닫고 부름
new2 g3
pqset zz state=done seq=13
add_report n-closing.md x
( cd "$REPO" && bash rd-workflow/scripts/watchd/scan.sh --gen-out "$CASE/g" >&- 2>/dev/null ); RC=$?
check "stdout 을 닫고 부르면 실패 코드로 끝남" test "$RC" -ne 0 -a "$RC" -ne 3 -a "$RC" -ne 4
check "stdout 을 닫은 뒤 notified 가 그대로" test -z "$(req_get zz notified)"
check "stdout 을 닫은 뒤 watch-seen.tsv 가 바뀌지 않음" nofile "$STATE/watch-seen.tsv"
scanx -- --gen-out "$CASE/g"
check "다음 scan.sh 가 같은 발행 결과 줄을 다시 냄" test "$(printf '%s\n' "$OUT" | grep -c '^발행 결과 zz: 성공.*\[요청 13\]$')" -eq 1
check "다음 scan.sh 가 REPORT 줄을 다시 냄" test "$(printf '%s\n' "$OUT" | grep -c "^REPORT $STATE/reports/n-closing.md$")" -eq 1
fi

if want b8; then
p2_setup
echo "== 23 (이어서). scan.sh 단독: 중간 종료·세대 불일치 (AC12)"
# 23d. 보고의 관측 기억을 새 묶음 폴더에 쓴 직후(줄을 쓰기 전)에 끝남: 두 하위 명령이 끝난 직후, current 를 바꾸기 전 지점
new2 g4
add_report s-closing.md x
scanx RD_WATCH_SCAN_STOP_AT=before-publish -- --gen-out "$CASE/g"
check "STOP_AT: 지점에서 스스로 끝남(9)" test "$RC" -eq 9
check "STOP_AT: current 가 바뀌지 않음" test -z "$(cur_gen)"
scanx -- --gen-out "$CASE/g"
check "STOP_AT: 다음 scan.sh 가 그 REPORT 줄을 냄" test "$(printf '%s\n' "$OUT" | grep -c "^REPORT $STATE/reports/s-closing.md$")" -eq 1
check "STOP_AT: 전달 전에는 watch-seen.tsv 가 바뀌지 않음" nofile "$STATE/watch-seen.tsv"
# 23e. 줄 A 를 낸 뒤 commit 전에 다른 scan.sh 가 줄 B 를 덧붙임
new2 g5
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
wait "$BPID"; forget_pid "$BPID"
scanx -- --commit "$GENA"
check "scan.sh --commit <A 를 낸 세대> 가 5 로 끝남" test "$RC" -eq 5
check "B 의 watch-seen.tsv 가 확정되지 않음" nofile "$STATE/watch-seen.tsv"
check "B 의 watch-state/ 가 확정되지 않음" test -z "$(ls "$STATE/watch-state" 2>/dev/null)"
scanx -- --gen-out "$CASE/g"
check "다음 scan.sh 가 A·B 를 함께 냄" test "$(printf '%s\n' "$OUT" | grep -c "^REPORT $STATE/reports/r[ab]-closing.md$")" -eq 2
fi

if want b6; then
p2_setup
echo "== 24. 잠금을 쥔 옛 훑기가 멈춘 채 데몬을 바꿈 (AC8·AC12)"
new2 lk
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
waitfor 5 gone "$OLD" && forget_pid "$OLD"

echo "== 25. 실제 promote.sh 의 등록 (AC2·AC9)"
mkstub() { printf '#!/usr/bin/env bash\nprintf "ok\\n"\n' >"$CASE/stub.sh"; chmod +x "$CASE/stub.sh"; }
new2 pm1
mkstub
POUT="$(cd "$REPO" && env HERDR_ENV=1 HERDR_PANE_ID=pane-p RD_LAUNCH_STUB="$CASE/stub.sh" bash rd-workflow/scripts/lifecycle/promote.sh --short-title pr1 --size large --source-fr - 2>&1)"; trk
check "수신 설정이 있으면 출력에 감시: 공유 데몬에 등록했습니다 줄이 있음" has "$POUT" '감시: 공유 데몬에 등록했습니다'
check "옛 안내 줄(rd publish watch 를 백그라운드로 실행해 두십시오)이 없음" lacks "$POUT" 'rd publish watch 를 백그라운드로 실행해 두십시오'
check "rd watch status 에 그 세션이 띄운 세션으로 보임" test "$(rw status | grep -c 's1.sock.*띄운 세션')" -eq 1
new2 pm2
mkstub
echo '{}' >"$CASE/cfg/settings.json"
POUT="$(cd "$REPO" && env HERDR_ENV=1 HERDR_PANE_ID=pane-p RD_LAUNCH_STUB="$CASE/stub.sh" bash rd-workflow/scripts/lifecycle/promote.sh --short-title pr2 --size large --source-fr - 2>&1)"
check "수신 설정이 없으면 등록 실패 사유(종료 코드 7 의 안내 줄)가 있음" has "$POUT" 'crossSessionInbound'
check "수신 설정이 없으면 옛 안내 줄도 함께 있음" has "$POUT" 'promote: 호출 세션은 발행 요청을 받으려면 bash rd-workflow/scripts/rd publish watch 를 백그라운드로 실행해 두십시오'
check "수신 설정이 없으면 등록되지 않음" st_lacks claude-socket
fi

if want b7; then
p2_setup
echo "== 26. 받는 세션을 죽인 뒤 옛 rd publish watch (AC9)"
new2 ow
rreg; ok0 || fail "등록 실패: $OUT"; trk
stop_child "$LAST_FAKE_PID"
pqset ow1 state=done seq=31
OUT="$(cd "$REPO" && bash rd-workflow/scripts/rd publish watch --timeout 5 2>&1)"; RC=$?
check "옛 rd publish watch --timeout 5 가 발행 결과 줄을 받음" has "$OUT" '발행 결과 ow1: 성공'

echo "== 26b. 남은 일 판정은 폴더를 만들지 않음 (D5)"
new2 r26b
check "새 저장소에 공유 폴더와 fr-do 상태 폴더가 아직 없음" test ! -e "$REPO/.git/rd-workflow" -a ! -e "$STATE"
(cd "$REPO" && bash rd-workflow/scripts/watchd/scan.sh --pending >/dev/null 2>&1); PRC=$?
check "남은 일이 없으면 3" test "$PRC" -eq 3
check "판정 뒤에도 .git/rd-workflow 와 fr-do 상태 폴더가 생기지 않음" test ! -e "$REPO/.git/rd-workflow" -a ! -e "$STATE"
mkdir -p "$REPO/.git/rd-workflow"; printf 'schema=1\nslug=l1\tfr-branch=light/l1\tlaunch=ok\tcaller-id=c1\n' >"$REPO/.git/rd-workflow/light.local"
(cd "$REPO" && bash rd-workflow/scripts/watchd/scan.sh --pending >/dev/null 2>&1); PRC=$?
check "진행 중인 light 줄기만 있어도 남은 일로 침(데몬이 저장소를 빼지 않음)" test "$PRC" -eq 0
fi

echo "== 27. 정리: 이 시험이 띄운 프로세스가 남지 않음"
for h in $HOMES; do RD_WATCHD_HOME="$h" python3 -I "$WD" stop >/dev/null 2>&1 || true; done
for p in $FAKE_PIDS $EXTRA_PIDS; do end_pid "$p"; done
LEFT=""
for p in $DPIDS $FAKE_PIDS $EXTRA_PIDS; do waitfor 5 gone "$p" || LEFT="$LEFT $p"; done
[ -n "$LEFT" ] || { FAKE_PIDS=""; EXTRA_PIDS=""; }   # 모두 끝난 것을 확인했으면 종료 정리(cleanup)가 다시 신호를 보내지 않게 비운다
check "띄운 데몬·가짜 소켓·멈춘 훑기가 남아 있지 않음" test -z "$LEFT"

echo
echo "test_watchd.sh: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
