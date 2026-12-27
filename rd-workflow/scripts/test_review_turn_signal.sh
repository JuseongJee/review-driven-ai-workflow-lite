#!/usr/bin/env bash
# test_review_turn_signal.sh — run_review_turn.sh 의 중단 신호 전달과 유한 정리 검증
# (change spec codex-adapter-turn-loss-and-reap §2.2·§2.3 / §3: T1 T1n T2 T5a T5b T5c T3 T4 T6)
# 출력: `PASS <단언 이름>` / `FAIL <단언 이름>`. 어떤 단언이 실패해도 끝까지 실행하고, FAIL 이 있으면 exit 1.
# 부모는 `bash -c 'set -m; ... &'` 런처로 띄운다 — 비대화형 셸의 `cmd &` 는 SIGINT 를 무시 상태로 상속한다.
set +e
set -u

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUBJECT="${script_dir}/run_review_turn.sh"

FAIL=0
ck() { # $1=이름 $2=상태(0=통과) $3=실패 시 상세
  if [ "$2" -eq 0 ]; then printf 'PASS %s\n' "$1"; else printf 'FAIL %s %s\n' "$1" "${3:-}"; FAIL=1; fi
}

TMP="$(mktemp -d)" || { echo "test_review_turn_signal.sh: 임시 디렉터리 생성 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMP" && -d "$TMP" ]] || { echo "test_review_turn_signal.sh: 임시 디렉터리 경로 검증 실패" >&2; exit 1; }

# 대역 sleep 의 길이(약 30분 — 사례의 대기 상한보다 넉넉하고, ps 를 쓸 수 없어 정리하지 못해도 곧 스스로 끝난다). 소수부가 실행마다 달라, 명령줄만 보고도 이 실행이 띄운 것인지 가린다(함께 도는 다른 실행의 대역과 섞이지 않는다).
CHILD_SLEEP="1817.$(printf '%05d%05d' "$(( $$ % 100000 ))" "$RANDOM")"
# bgalive <PID>: 이 셸이 띄워 아직 도는 자식인가. 끝난 자식의 PID 는 다른 시험이 새로 받을 수 있고 kill -0 은 그것과 구별하지 못해, 셸의 작업표로 가린다.
bgalive() { [ -n "$1" ] || return 1; case $'\n'"$(jobs -pr)"$'\n' in *$'\n'"$1"$'\n'*) return 0 ;; esac; return 1; }
# 남은 프로세스 정리: PID 파일에 기록된 프로세스만 (이름 매칭 금지)
# 기록한 PID 는 대부분 이미 끝났고 그 번호를 다른 시험이 새로 받았을 수 있다. 이 셸의 자식이 아니면 명령줄에 이 실행의 임시 폴더나
# 이 실행의 sleep 길이가 있을 때만 끝낸다(sleep 대역을 거치면 명령이 /bin/sleep 으로 보인다). ps 를 쓸 수 없으면 확인할 수 없으므로 신호를 보내지 않는다.
cleanup() {
  local f p
  for f in $(find "$TMP" -name '*.pid' 2>/dev/null); do
    p="$(cat "$f" 2>/dev/null)"
    [[ "$p" =~ ^[0-9]+$ ]] || continue
    if ! bgalive "$p"; then
      case "$(ps -ww -o command= -p "$p" 2>/dev/null)" in *"$TMP/"*|*"sleep $CHILD_SLEEP") ;; *) continue ;; esac
    fi
    { kill -KILL "$p"; wait "$p"; } 2>/dev/null || true
  done
  rm -rf "$TMP"
}
trap 'cleanup 2>/dev/null' EXIT

now() { perl -MTime::HiRes=time -e 'printf "%.2f", time' 2>/dev/null || date +%s; }
fcmp() { awk -v a="$1" -v b="$3" "BEGIN{exit !(a $2 b)}"; } # fcmp 값 연산자 값
alive() { [[ "$1" =~ ^[0-9]+$ ]] && kill -0 "$1" 2>/dev/null; }
pidof_file() { cat "$1" 2>/dev/null; }
wait_file() { # $1=파일 $2=최대 초 — 나타나면 0
  local n=0 max=$(( $2 * 20 ))
  while [ ! -e "$1" ]; do
    [ "$n" -ge "$max" ] && return 1
    sleep 0.05; n=$(( n + 1 ))
  done
  return 0
}
wait_dead() { # $1=pid $2=최대 초 — 죽으면 0
  local n=0 max=$(( $2 * 20 ))
  while alive "$1"; do
    [ "$n" -ge "$max" ] && return 1
    sleep 0.05; n=$(( n + 1 ))
  done
  return 0
}
count_lines() { # $1=파일 $2=고정 문자열
  grep -cF -- "$2" "$1" 2>/dev/null || true
}

mk_session() { # $1=디렉토리 (test_review_metrics.sh 의 mk_full_session 과 같은 픽스처)
  mkdir -p "$1/turns"
  cat > "$1/SESSION.md" <<'EOF'
# Review Session

## Session ID
signal-test

## Review Type
spec-plan-review

## Review Target
REQUEST.md

## Review Goal
신호 테스트

## Status
awaiting-reviewer

## Current Owner
Reviewer

## Turn Limit
20 total turns in `turns/*.md`

## Branch Context
- fr-branch: null
- worktree-path: null
- short-title: signal-test
- lifecycle-stage: spec-review
- remote-mode: local-only

## Review Scope
- execution-path: other
EOF
  cat > "$1/CHECKPOINT.md" <<'EOF'
# Review Checkpoint

## Open Issues
- 없음

## Suggested Next Owner
Reviewer
EOF
  : > "$1/USER_ACTION.md"
  printf '# Turn 001 — Author\n' > "$1/turns/001_author.md"
}

# 가짜 어댑터 본문. $1=케이스 디렉터리 $2=MODE(trap|ignore) $3=TERM trap 지연 초
# trap: TERM 을 받으면 term_seen 을 만들고 지연 뒤 자식을 죽이고 143 종료.
# ignore: TERM 을 무시. 자식 PID 기록·trap 설치가 끝난 **뒤에** ready 를 만든다. 부모가 KILL 로 끝내 자식이 남고, 프로세스 조회가 막힌
#   환경에서는 cleanup 도 그 자식을 찾아 끝낼 수 없다. 그래서 자식은 hold 가 있는 동안만 살고, 임시 폴더가 지워지면 1초 안에 스스로 끝난다.
#   시험 셸이 강제로 끝나 임시 폴더가 남아도 약 30분(1초씩 1800번) 뒤에는 끝난다.
# 자식 sleep 은 무관한 bystander 와 구분하려고 고유한 길이(CHILD_SLEEP)를 쓴다.
adapter_body() {
  local d="$1" mode="$2" delay="$3" xrc="${4:-143}"
  printf 'echo $$ > "%s/adapter.pid"\n' "$d"
  printf 'child=""\n'
  if [ "$mode" = "ignore" ]; then
    printf "trap '' TERM\n"
  else
    printf "trap 'touch \"%s/term_seen\"; sleep %s; kill \$child 2>/dev/null; exit %s' TERM\n" "$d" "$delay" "$xrc"
  fi
  if [ "$mode" = "ignore" ]; then
    printf ': > "%s/hold"\nn=0; while [ -e "%s/hold" ] && [ $n -lt 1800 ]; do /bin/sleep 1; n=$((n + 1)); done &\n' "$d" "$d"   # /bin/sleep: 호출을 적는 sleep 대역(TICK_LOG)을 거치지 않는다
  else
    printf 'sleep %s &\n' "$CHILD_SLEEP"
  fi
  printf 'child=$!\necho $child > "%s/child.pid"\n' "$d"
  printf 'touch "%s/ready"\nwait\n' "$d"
}

# 실제 run_review_turn.sh 를 가짜 어댑터와 함께 `set -m` 런처로 띄운다.
# $1=케이스 이름 $2=MODE $3=지연 $4=RD_REVIEW_TERM_GRACE → 케이스 디렉터리를 전역 CASE_D 로 낸다.
start_case() {
  local name="$1" mode="$2" delay="$3" grace="$4" d bin
  d="$TMP/$name"; bin="$d/bin"
  mkdir -p "$bin"
  CASE_D="$d"
  cp "$SUBJECT" "${script_dir}/review_common.sh" "${script_dir}/model_select.sh" "$bin/"
  { printf '#!/usr/bin/env bash\n'; adapter_body "$d" "$mode" "$delay"; } > "$bin/adapter_codex.sh"
  chmod +x "$bin/adapter_codex.sh"
  printf '{"default_priority":["codex"],"tools":{"codex":{"bin":"bash","effort_default":"high"}},"_comment":"signal test"}' > "$bin/tools.json"
  mk_session "$d/session"
  # TICK_LOG=1 이면 부모의 PATH 앞에 호출 인자를 남기는 sleep 을 둔다(유예를 벽시계 대신 요청한 sleep 시간으로 재기 위함).
  local pathpfx=""
  if [ "${TICK_LOG:-}" = 1 ]; then
    mkdir -p "$d/tick"
    # 각 호출에 그 순간 어댑터 상태를 붙인다(run=살아 있음, gone=없음·좀비, unknown=ps 로 볼 수 없음). KILL 뒤 대기를 유예와 구분하기 위함.
    cat > "$d/tick/sleep" <<TICK
#!/bin/sh
s=unknown
if [ -n "\$(ps -o stat= -p \$\$ 2>/dev/null)" ]; then
  st="\$(ps -o stat= -p "\$(cat "$d/adapter.pid" 2>/dev/null)" 2>/dev/null)"
  case "\$st" in ""|Z*) s=gone ;; *) s=run ;; esac
fi
echo "\$* \$s" >> "$d/sleep.log"
exec /bin/sleep "\$@"
TICK
    chmod +x "$d/tick/sleep"
    pathpfx="PATH=\"$d/tick:\$PATH\" "
  fi
  cat > "$d/launch.sh" <<EOF
set -m
${pathpfx}RD_REVIEW_TERM_GRACE=$grace REVIEW_TOOLS_CONFIG="$bin/tools.json" bash "$bin/run_review_turn.sh" "$d/session" >"$d/out" 2>"$d/err" &
echo \$! > "$d/parent.pid"
wait \$!
echo \$? > "$d/parent.rc"
EOF
  # 런처 자신도 `set -m` 서브셸에서 띄운다 — 비동기(`&`)로만 띄우면 런처가 SIGINT 무시 상태로 시작해
  # 그 아래 부모가 INT trap 을 설치해도 INT 가 전달되지 않는다 (실측).
  # 이 테스트 자체가 백그라운드(무시 상태 상속)에서 실행돼도 견디도록 perl 로 INT 를 기본 동작으로 되돌려 exec 한다.
  if command -v perl >/dev/null 2>&1; then
    ( set -m; perl -e '$SIG{INT}="DEFAULT"; exec @ARGV' bash "$d/launch.sh" >/dev/null 2>&1 & )
  else
    ( set -m; bash "$d/launch.sh" >/dev/null 2>&1 & )
  fi
  # 준비 대기 상한은 멈춤 방지용입니다. 부하에서 어댑터 기동이 10초를 넘겨, 준비 전에 신호를 보내 T1·T2 가 흔들렸습니다.
  wait_file "$d/ready" 60
}

sig_parent() { # $1=케이스 디렉터리 $2=신호 — 부모가 이미 끝났으면(parent.rc 있음) 보내지 않는다
  [ -e "$1/parent.rc" ] || kill -"$2" "$(pidof_file "$1/parent.pid")" 2>/dev/null
}

start_bystander() { # $1=PID 파일
  sleep "$CHILD_SLEEP" &
  echo $! > "$1"
}

# 유예(GRACE)는 어댑터가 신호에 끝나지 않을 때만 다 씁니다. 그래서 경과를 유예와 비교하고, 유예를 부하 지연보다 넉넉한 30초로 둡니다.
echo "=== T1: HUP·INT·TERM 전달 (GRACE=30) ==="
for sig in HUP INT TERM; do
  case "$sig" in HUP) want=129;; INT) want=130;; TERM) want=143;; esac
  start_case "t1_$sig" trap 0 30
  d="$CASE_D"
  start_bystander "$d/bystander.pid"
  [ -e "$d/ready" ] || ck "t1.ready[$sig]" 1 "(어댑터 ready 없음)"
  t0="$(now)"
  sig_parent "$d" "$sig"
  wait_file "$d/parent.rc" 40; t1="$(now)"
  elapsed="$(awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.2f", b-a}')"
  apid="$(pidof_file "$d/adapter.pid")"; cpid="$(pidof_file "$d/child.pid")"
  wait_dead "$apid" 2; ad=$?; wait_dead "$cpid" 2; cd_=$?
  if [ "$ad" -eq 0 ] && [ "$cd_" -eq 0 ]; then ck "t1.dead[$sig]" 0; else ck "t1.dead[$sig]" 1 "(어댑터 dead=$ad 자식 dead=$cd_)"; fi
  rc="$(pidof_file "$d/parent.rc")"
  if [ "$rc" = "$want" ]; then ck "t1.rc[$sig]" 0; else ck "t1.rc[$sig]" 1 "(기대=$want 실제=${rc:-없음})"; fi
  if alive "$(pidof_file "$d/bystander.pid")"; then ck "t1.bystander[$sig]" 0; else ck "t1.bystander[$sig]" 1; fi
  if fcmp "$elapsed" '<' 30; then ck "t1.fast[$sig]" 0; else ck "t1.fast[$sig]" 1 "(경과 ${elapsed}s)"; fi
  if grep -qF "중단 신호 $sig 수신" "$d/err" 2>/dev/null; then ck "t1.name[$sig]" 0; else ck "t1.name[$sig]" 1; fi
  if grep -qF "정상 종료" "$d/err" 2>/dev/null; then ck "t1.result[$sig]" 0; else ck "t1.result[$sig]" 1; fi
done

echo "=== T1n: TERM trap 이 2초 지연돼도 알림은 정리 시작 전에 나옴 ==="
start_case t1n trap 2 15
d="$CASE_D"
sig_parent "$d" TERM
wait_file "$d/term_seen" 60
if [ ! -e "$d/parent.rc" ] && grep -qF "어댑터 정리 중" "$d/err" 2>/dev/null; then
  ck "t1n.notice_early" 0
else
  ck "t1n.notice_early" 1 "(term_seen 시점에 알림 없음 또는 부모 이미 종료)"
fi
wait_file "$d/parent.rc" 60

echo "=== T2: TERM 무시 어댑터 (GRACE=2) ==="
TICK_LOG=1 start_case t2 ignore 0 2
d="$CASE_D"
: > "$d/sleep.log"   # 준비 중 호출은 세지 않는다 — TERM 뒤 부모의 sleep 만 센다
t0="$(now)"
sig_parent "$d" TERM
# TERM 을 무시하는 어댑터는 KILL 이 없으면 끝나지 않으므로, 부모가 끝났는지는 t2.rc 가 봅니다. 상한은 멈춤 방지용입니다.
wait_file "$d/parent.rc" 60; t1="$(now)"
elapsed="$(awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.2f", b-a}')"
apid="$(pidof_file "$d/adapter.pid")"
if wait_dead "$apid" 2; then ck "t2.killed" 0; else ck "t2.killed" 1 "(어댑터 생존)"; fi
if fcmp "$elapsed" '>=' 2; then ck "t2.lower" 0; else ck "t2.lower" 1 "(경과 ${elapsed}s)"; fi
# 벽시계 상한은 부하에서 흔들리므로, TERM 뒤 어댑터가 살아 있는 동안 부모가 요청한 sleep 시간의 합을 본다(GRACE=2 → 2초).
# 폴링 간격이 바뀌어도 합은 같다. 유예를 무시하거나, KILL 앞에 대기를 더하거나, 일찍 KILL 하고 그 뒤에 기다리면 합이 달라진다.
# 스케줄 지연은 합에 들어가지 않는다.
if grep -q ' unknown$' "$d/sleep.log" 2>/dev/null; then
  echo "SKIP t2.slept (ps 로 어댑터 상태를 볼 수 없음)"
  # self_test 가 환경 제약 건너뜀으로 집계하도록 env-skip 표식을 stderr 에 낸다.
  printf 'env-skip: test_review_turn_signal t2.slept — ps 로 어댑터 상태를 볼 수 없음\n' >&2
else
  slept="$(awk '$2 == "run" { t += $1 } END { printf "%g", t + 0 }' "$d/sleep.log" 2>/dev/null)"
  if [ "$slept" = 2 ]; then ck "t2.slept" 0; else ck "t2.slept" 1 "(TERM 뒤 어댑터 생존 중 요청한 sleep 합 ${slept:-없음}초, 기대 2초)"; fi
fi
rc="$(pidof_file "$d/parent.rc")"
if [ -n "$rc" ] && [ "$rc" != 0 ]; then ck "t2.rc" 0; else ck "t2.rc" 1 "(rc=${rc:-없음})"; fi
if grep -qF "잔존 프로세스 경고" "$d/err" 2>/dev/null; then ck "t2.warn" 0; else ck "t2.warn" 1; fi
# 143 은 어댑터가 cleanup 을 보장하는 신호다 — grace 초과여도 「보장하지 못하는 신호」 라고 말하면 자기모순이다.
if [ "$rc" = 143 ] && ! grep -qF "cleanup 을 보장하지 못하는 신호" "$d/err" 2>/dev/null \
   && grep -qF "대기 상한 안에 끝나지 않아" "$d/err" 2>/dev/null; then ck "t2.no_contradiction" 0; else ck "t2.no_contradiction" 1 "(rc=${rc:-없음})"; fi
# 잔존 위험은 실제이므로 재실행 금지 안내는 유지한다.
if grep -qF "확인하기 전에 재실행하지 마십시오" "$d/err" 2>/dev/null; then ck "t2.no_rerun" 0; else ck "t2.no_rerun" 1; fi

echo "=== T2n: SIGINT 무시로 시작한 부모는 한계를 한 번 알린다 ==="
d="$TMP/t2n"; mkdir -p "$d/bin"
cp "$SUBJECT" "${script_dir}/review_common.sh" "${script_dir}/model_select.sh" "$d/bin/"
{ printf '#!/usr/bin/env bash\nexit 0\n'; } > "$d/bin/adapter_codex.sh"; chmod +x "$d/bin/adapter_codex.sh"
printf '{"default_priority":["codex"],"tools":{"codex":{"bin":"bash","effort_default":"high"}}}' > "$d/bin/tools.json"
mk_session "$d/session"
( trap '' INT; REVIEW_TOOLS_CONFIG="$d/bin/tools.json" bash "$d/bin/run_review_turn.sh" "$d/session" >"$d/out" 2>"$d/err" )
n="$(count_lines "$d/err" "SIGINT 가 무시된 채 시작되었습니다")"
if [ "$n" = 1 ]; then ck "t2n.notice_once" 0; else ck "t2n.notice_once" 1 "(안내 ${n}회)"; fi

# T5 계열: 함수를 실제 호출 순서대로 부르고 신호만 틈에 주입한다. 드라이버는 별도 bash 프로세스다.
mk_adapter_file() { # $1=디렉터리 $2=TERM trap 지연 초 $3=TERM trap 종료 코드(기본 143)
  { printf '#!/usr/bin/env bash\n'; adapter_body "$1" trap "$2" "${3:-143}"; } > "$1/adapter.sh"
}

# 기다리는 상한(60초)은 멈춤 방지용이다. 드라이버와 어댑터의 기동이 느린 컴퓨터에서 각각 10초를 넘길 수 있다.
run_driver() { # $1=디렉터리 — 드라이버를 띄우고 driver.pid 가 생길 때까지 기다린다
  bash "$1/driver.sh" >/dev/null 2>"$1/err" &
  wait_file "$1/driver.pid" 60
}

echo "=== T2o: 선행 0 grace (08·010) 는 10진수로 해석된다 ==="
(
  source "$SUBJECT" 2>/dev/null
  set +e
  RD_REVIEW_TERM_GRACE=08
  # 3000번(약 10분)은 시험 셸이 강제로 끝났을 때 남지 않게 하는 상한이다.
  bash -c 'trap "exit 143" TERM; : > "$1"; n=0; while [ $n -lt 3000 ]; do sleep 0.2; n=$((n + 1)); done' _ "$TMP/o.ready" &
  rr_pid=$!
  wait_file "$TMP/o.ready" 60
  rr_terminate_adapter 2>"$TMP/o.err" >/dev/null
  echo "$?" > "$TMP/o.rc"
  if bgalive "$rr_pid"; then echo alive > "$TMP/o.alive"; kill -9 "$rr_pid" 2>/dev/null; else echo dead > "$TMP/o.alive"; fi
  RD_REVIEW_TERM_GRACE=010; rr_term_grace > "$TMP/o.g010"
)
if [ "$(cat "$TMP/o.alive" 2>/dev/null)" = dead ] && [ "$(cat "$TMP/o.rc" 2>/dev/null)" = 0 ] && ! grep -q 'value too great' "$TMP/o.err"; then ck "t2.grace08" 0; else ck "t2.grace08" 1 "(alive=$(cat "$TMP/o.alive" 2>/dev/null) rc=$(cat "$TMP/o.rc" 2>/dev/null))"; fi
if [ "$(cat "$TMP/o.g010" 2>/dev/null)" = 10 ]; then ck "t2.grace010" 0; else ck "t2.grace010" 1 "(got=$(cat "$TMP/o.g010" 2>/dev/null))"; fi

echo "=== T5a: 구간 A — spawn 전 신호 ==="
d="$TMP/t5a"; mkdir -p "$d"; mk_adapter_file "$d" 0
cat > "$d/driver.sh" <<EOF
set +e
source "$SUBJECT" 2>/dev/null
set +e
echo \$\$ > "$d/driver.pid"
# spawn 이 불리면 기록한다 (어댑터가 뜨자마자 죽어 adapter.pid 를 못 남기는 경합과 무관하게 판정)
rr_spawn() {
  touch "$d/spawn_called"
  "\$@" &
  rr_spawned=\$!
}
rr_init
rr_on_signal TERM 143
rr_spawn_and_wait bash "$d/adapter.sh"
echo \$? > "$d/rc"
trap -p TERM > "$d/trap_after"
touch "$d/done"
EOF
run_driver "$d"; wait_file "$d/done" 60
if [ ! -e "$d/spawn_called" ] && [ ! -e "$d/adapter.pid" ]; then ck "t5a.notspawned" 0; else ck "t5a.notspawned" 1 "(어댑터가 기동됨)"; fi
rc="$(pidof_file "$d/rc")"
if [ "$rc" = 143 ]; then ck "t5a.rc" 0; else ck "t5a.rc" 1 "(rc=${rc:-없음})"; fi
if [ -e "$d/trap_after" ] && [ ! -s "$d/trap_after" ]; then ck "t5a.restored" 0; else ck "t5a.restored" 1 "(trap -p TERM='$(cat "$d/trap_after" 2>/dev/null)')"; fi

echo "=== T5b: 구간 B — rr_spawn 과 rr_adopt 사이 신호 ==="
d="$TMP/t5b"; mkdir -p "$d"; mk_adapter_file "$d" 2
cat > "$d/driver.sh" <<EOF
set +e
source "$SUBJECT" 2>/dev/null
set +e
echo \$\$ > "$d/driver.pid"
rr_init
rr_spawn bash "$d/adapter.sh"
while [ ! -f "$d/ready" ]; do sleep 0.05; done
rr_on_signal TERM 143
rr_adopt
wait "\$rr_pid" 2>/dev/null
rc="\$rr_sig_rc"
rr_finish
echo "\$rc" > "$d/rc"
touch "$d/done"
EOF
run_driver "$d"
if wait_file "$d/term_seen" 60; then
  sleep 0.3
  # 정리 도중(어댑터 TERM trap 이 2초 지연) 알림이 이미 있어야 한다
  if [ ! -e "$d/done" ] && grep -qF "어댑터 정리 중" "$d/err" 2>/dev/null; then ck "t5b.notice" 0; else ck "t5b.notice" 1 "(정리 도중 알림 없음)"; fi
  # 정리 도중 두 번째 TERM: 잠겨 있어야 한다. (정리가 시작되지 않았으면 보내지 않는다 — 구제가 되어 유실을 가린다)
  dpid="$(pidof_file "$d/driver.pid")"
  if bgalive "$dpid"; then kill -TERM "$dpid" 2>/dev/null; fi
else
  ck "t5b.notice" 1 "(정리가 시작되지 않음: 어댑터가 TERM 을 받지 못함)"
fi
wait_file "$d/done" 60
apid="$(pidof_file "$d/adapter.pid")"; cpid="$(pidof_file "$d/child.pid")"
wait_dead "$apid" 2; ad=$?; wait_dead "$cpid" 2; cd_=$?
if [ "$ad" -eq 0 ] && [ "$cd_" -eq 0 ]; then ck "t5b.dead" 0; else ck "t5b.dead" 1 "(어댑터 dead=$ad 자식 dead=$cd_)"; fi
rc="$(pidof_file "$d/rc")"
if [ "$rc" = 143 ]; then ck "t5b.rc" 0; else ck "t5b.rc" 1 "(rc=${rc:-없음})"; fi
n_notice="$(count_lines "$d/err" "어댑터 정리 중")"; n_result="$(count_lines "$d/err" "어댑터 정리 결과")"
if [ "$n_notice" = 1 ] && [ "$n_result" = 1 ] && [ "$rc" = 143 ]; then ck "t5b.locked" 0; else ck "t5b.locked" 1 "(알림=$n_notice 결과=$n_result rc=${rc:-없음})"; fi

echo "=== T5c: PID 대입 직후 경계 — 정리·알림 중복 없음 ==="
d="$TMP/t5c"; mkdir -p "$d"; mk_adapter_file "$d" 1
cat > "$d/driver.sh" <<EOF
set +e
source "$SUBJECT" 2>/dev/null
set +e
echo \$\$ > "$d/driver.pid"
rr_init
rr_spawn bash "$d/adapter.sh"
while [ ! -f "$d/ready" ]; do sleep 0.05; done
rr_set_pid
rr_on_signal TERM 143
rr_check_pending
wait "\$rr_pid" 2>/dev/null
rc="\$rr_sig_rc"
rr_finish
echo "\$rc" > "$d/rc"
touch "$d/done"
EOF
run_driver "$d"; wait_file "$d/done" 60
n_notice="$(count_lines "$d/err" "어댑터 정리 중")"; n_result="$(count_lines "$d/err" "어댑터 정리 결과")"
if [ "$n_notice" = 1 ] && [ "$n_result" = 1 ]; then ck "t5c.once" 0; else ck "t5c.once" 1 "(알림=$n_notice 결과=$n_result)"; fi
rc="$(pidof_file "$d/rc")"
if [ "$rc" = 143 ]; then ck "t5c.rc" 0; else ck "t5c.rc" 1 "(rc=${rc:-없음})"; fi

echo "=== T5d: 구간 B 신호 뒤 어댑터가 코드 7 로 끝나도 rr_spawn_and_wait 는 143 을 반환 (덮어쓰기) ==="
d="$TMP/t5d"; mkdir -p "$d"; mk_adapter_file "$d" 0 7
cat > "$d/driver.sh" <<EOF
set +e
source "$SUBJECT" 2>/dev/null
set +e
echo \$\$ > "$d/driver.pid"
# 구간 B 재현: spawn 직후(rr_pid 대입 전)에 신호가 기록되도록 rr_spawn 을 감싼다
rr_spawn() {
  "\$@" &
  rr_spawned=\$!
  while [ ! -f "$d/ready" ]; do sleep 0.05; done
  rr_on_signal TERM 143
}
rr_init
rr_spawn_and_wait bash "$d/adapter.sh"
echo \$? > "$d/rc"
touch "$d/done"
EOF
run_driver "$d"; wait_file "$d/done" 60
rc="$(pidof_file "$d/rc")"
if [ "$rc" = 143 ]; then ck "t5d.rc" 0; else ck "t5d.rc" 1 "(rc=${rc:-없음})"; fi

# T3·T4·T6: 중단된 턴의 보존 안내 (§2.3). 신호가 필요 없으므로 어댑터가 exit 1 로 끝나는 일반 실패 경로를 쓴다.
# $1=케이스 이름 $2=어댑터가 실행할 셸 조각 → 전역 CASE_D 에 케이스 디렉터리.
run_fail_case() {
  local name="$1" body="$2" d bin
  d="$TMP/$name"; bin="$d/bin"
  mkdir -p "$bin"
  CASE_D="$d"
  cp "$SUBJECT" "${script_dir}/review_common.sh" "${script_dir}/model_select.sh" "$bin/"
  { printf '#!/usr/bin/env bash\n'; printf 'sd="%s/session"\n' "$d"; printf '%s\n' "$body"; printf 'exit 1\n'; } > "$bin/adapter_codex.sh"
  chmod +x "$bin/adapter_codex.sh"
  printf '{"default_priority":["codex"],"tools":{"codex":{"bin":"bash","effort_default":"high"}},"_comment":"signal test"}' > "$bin/tools.json"
  mk_session "$d/session"
  REVIEW_TOOLS_CONFIG="$bin/tools.json" bash "$bin/run_review_turn.sh" "$d/session" >"$d/out" 2>"$d/err"
  echo $? > "$d/rc"
}
turn_sum() { cksum < "$1" 2>/dev/null; }
WRITE_TURN='printf "# Turn 002 — Reviewer\n\n부분 기록" > "$sd/turns/002_reviewer.md"'

echo "=== T3: turn 파일만 쓰고 실패 — 보존 안내, CHECKPOINT 같음 ==="
run_fail_case t3 "$WRITE_TURN"
d="$CASE_D"; turn="$d/session/turns/002_reviewer.md"
expect_sum="$(printf '# Turn 002 — Reviewer\n\n부분 기록' | cksum)"
if grep -qF "보존된 턴 파일: " "$d/err" && grep -F "보존된 턴 파일: " "$d/err" | grep -qF "turns/002_reviewer.md"; then ck "t3.path" 0; else ck "t3.path" 1 "(보존 경로 줄 없음)"; fi
if grep -qF "CHECKPOINT.md 내용이 어댑터 실행 전과 같음" "$d/err"; then ck "t3.same" 0; else ck "t3.same" 1; fi
if [ -f "$turn" ] && [ "$(turn_sum "$turn")" = "$expect_sum" ]; then ck "t3.turnsum" 0; else ck "t3.turnsum" 1 "(turn cksum 불일치)"; fi

echo "=== T4: turn + CHECKPOINT 를 쓰고 실패 — CHECKPOINT 다름 ==="
run_fail_case t4 "$WRITE_TURN
printf x >> \"\$sd/CHECKPOINT.md\""
d="$CASE_D"; turn="$d/session/turns/002_reviewer.md"
if grep -qF "CHECKPOINT.md 내용이 어댑터 실행 전과 다름" "$d/err"; then ck "t4.diff" 0; else ck "t4.diff" 1; fi
if [ -f "$turn" ] && [ "$(turn_sum "$turn")" = "$expect_sum" ]; then ck "t4.turnsum" 0; else ck "t4.turnsum" 1 "(turn cksum 불일치)"; fi

echo "=== T6: CHECKPOINT.md 부재 (하네스는 시작 시 CHECKPOINT.md 를 요구하므로 어댑터가 지운다) ==="
run_fail_case t6 "$WRITE_TURN
rm -f \"\$sd/CHECKPOINT.md\"" 
d="$CASE_D"
if grep -qF "CHECKPOINT.md 내용이 어댑터 실행 전과 없음(파일 없음)" "$d/err"; then ck "t6.absent" 0; else ck "t6.absent" 1; fi

echo "=== T3 경로 보강: 어댑터가 124(대기 초과)·143(신호 종료)으로 끝나는 경로에서도 보존 안내가 나온다 ==="
for code in 124 143; do
  run_fail_case "t3x$code" "$WRITE_TURN
exit $code"
  d="$CASE_D"
  if grep -F "보존된 턴 파일: " "$d/err" | grep -qF "turns/002_reviewer.md"; then ck "t3.path.exit$code" 0; else ck "t3.path.exit$code" 1 "(보존 경로 줄 없음)"; fi
done

echo
if [ "$FAIL" -eq 0 ]; then echo "ALL PASS"; else echo "SOME FAIL"; fi
exit "$FAIL"
