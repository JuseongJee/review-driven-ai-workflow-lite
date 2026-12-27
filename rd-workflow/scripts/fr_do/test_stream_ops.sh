#!/usr/bin/env bash
# fr_do 대화형 지휘 스크립트(grant_check·watch·close·handoff·self_compact) 계약 시험.
# 실행: /bin/bash rd-workflow/scripts/fr_do/test_stream_ops.sh
# 모든 케이스는 mktemp 임시 저장소에서 병렬로 돌고, 실제 herdr·hc 대신 PATH 앞의 가짜 herdr·hc 를 씁니다.
set -u
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/fr-do-ops.XXXXXX")" || exit 1
# 감시(watch.sh)가 만드는 임시 폴더도 $T 아래에 두어, KILL 로 끝난 감시가 남긴 것까지 cleanup 이 함께 지웁니다.
export TMPDIR="$T"
# reap_jobs <초> — 이 셸이 띄워 아직 도는 백그라운드 자식만 TERM 으로 끝내고 끝날 때까지 기다립니다. <초> 안에 끝나지 않으면 KILL 합니다.
#   PID 를 따로 적어 두지 않고 셸의 작업 목록을 봅니다. 거둔 자식은 목록에서 빠지므로 다른 프로세스가 다시 받은 PID 에 신호를 보내지 않습니다.
#   정리가 시작되면 뒤이은 신호를 무시합니다. Ctrl-C 를 또 누르거나 그룹 전체가 TERM 을 받으면 정리가 끊겨 감시나 임시 폴더가 남습니다.
reap_jobs() {
  local p end
  trap '' INT TERM HUP
  end=$((SECONDS + $1))
  for p in $(jobs -rp); do kill "$p" 2>/dev/null; done
  while [ -n "$(jobs -rp)" ] && [ "$SECONDS" -lt "$end" ]; do sleep 0.2; done
  for p in $(jobs -rp); do kill -9 "$p" 2>/dev/null; done
  wait 2>/dev/null
}
# 시험을 끊으면 사례 서브셸에 TERM 을 보내고, 사례는 자기가 띄운 감시를 거둔 뒤 끝납니다(run_case).
# 사례는 실행 중인 앞쪽 명령이 끝나야 TERM 을 처리합니다. 일찍 KILL 하면 감시가 부모 없이 남으므로 넉넉히 기다립니다.
cleanup() { reap_jobs 60; rm -rf "$T"; }
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

# --- 가짜 herdr ----------------------------------------------------------
FB="$T/bin"; mkdir -p "$FB"
cat > "$FB/herdr" <<'FAKE'
#!/bin/bash
# FAKE_DIR 의 파일로 응답합니다. 표준 입력을 끝까지 읽어 소비를 흉내 냅니다(2026-11-07 결함 조건).
cat > /dev/null
d="${FAKE_DIR:?}"
case "$1 $2" in
  "agent get")
    echo . >> "$d/calls"
    # 실제 herdr 처럼 없는 에이전트는 구조화된 agent_not_found 를 냅니다(session_probe 가 이것만 dead 로 봅니다).
    [ -f "$d/status.$3" ] || { echo '{"error":{"code":"agent_not_found"}}' >&2; exit 1; }
    pn="p$3"; [ -f "$d/pane.$3" ] && pn="$(cat "$d/pane.$3")"
    sq=""; [ -f "$d/seq.$3" ] && sq=",\"state_change_seq\":$(cat "$d/seq.$3")"
    printf '{"result":{"agent":{"agent_status":"%s","pane_id":"%s","tab_id":"t-%s"%s}}}\n' "$(cat "$d/status.$3")" "$pn" "$3" "$sq"
    ;;
  "pane read")
    n=$(( $(cat "$d/n.$3" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$d/n.$3"
    [ -e "$d/fail.$3.$n" ] && exit 1
    f="$d/screen.$3.$n"; [ -f "$f" ] || f="$d/screen.$3"
    [ -f "$f" ] || exit 0
    # 실제 herdr 처럼 --format ansi 를 줄 때만 색(ESC 순서)이 든 화면을 줍니다.
    case " $* " in *" --format ansi "*) cat "$f" ;; *) LC_ALL=C sed $'s#\x1b\\[[0-?]*[ -/]*[@-~]##g' "$f" ;; esac
    exit 0 ;;
  "agent prompt") echo "$*" >> "$d/prompt.log" ;;
  "agent wait")
    echo "$*" >> "$d/wait.log"
    [ -f "$d/wait.rc" ] && exit "$(cat "$d/wait.rc")"
    exit 0 ;;
  # 탭 닫기 판정용 응답은 그 파일이 있을 때만 냅니다(없으면 전처럼 빈 응답). 닫은 탭에 적힌 에이전트는 없어집니다(재기동 시험).
  "tab get") echo "$*" >> "$d/tabget.log"; [ -f "$d/tabget.$3" ] && cat "$d/tabget.$3" ;;
  "agent list") [ -f "$d/list" ] && cat "$d/list" ;;
  "tab close") echo "$*" >> "$d/tab.log"; [ -f "$d/closes.$3" ] && rm -f "$d/status.$(cat "$d/closes.$3")" ;;
esac
exit 0
FAKE
chmod +x "$FB/herdr"
# --- 가짜 hc (herdr app) ----------------------------------------------------
cat > "$FB/hc" <<'FAKE'
#!/bin/bash
# FAKE_DIR 의 파일로 응답합니다. get 은 가짜 herdr 의 agent get 과 같은 calls 파일에 호출을 남깁니다(settle 이 감시 반복을 셈).
d="${FAKE_DIR:?}"
case "$1" in
  get)   # get <대상> --json
    echo . >> "$d/calls"
    [ -e "$d/hcfail.$2" ] && exit 1                     # 일시 조회 실패: 응답 없이 rc 1
    if [ ! -f "$d/hcstatus.$2" ]; then echo '{"error":{"kind":"not_found"}}' >&2; exit 3; fi
    # 상태를 시각보다 먼저 읽습니다. 시험은 시각을 먼저 바꾸므로(fset) 거꾸로 읽으면 두 쓰기가 사이에 끼어 새 상태를 옛 시각과 함께 냅니다.
    st="$(cat "$d/hcstatus.$2")"
    ms=1; [ -f "$d/hcms.$2" ] && ms="$(cat "$d/hcms.$2")"
    printf '{"address":"t-%s","state":"live","status":{"app":"claude-code","state":"%s"},"status_ms":%s,"turn":1}\n' "$2" "$st" "$ms" ;;
  read)  # read <대상> --lines 0 — 색 없는 글자
    [ -f "$d/hcscreen.$2" ] || exit 1
    cat "$d/hcscreen.$2" ;;
  attach)  # attach --observe <대상> — 색이 든 화면
    [ -f "$d/hcpaint.$3" ] || exit 1
    cat "$d/hcpaint.$3" ;;
  send)  # send --json -- <대상> <글>. 부른 쪽의 HC_TERMINAL_ID 를 함께 남깁니다(남아 있으면 hc 가 글을 태그로 감싸 /compact 가 먹지 않음)
    echo "$* id=${HC_TERMINAL_ID:-none}" >> "$d/hcsend.log"
    [ -f "$d/hcsend.rc" ] && exit "$(cat "$d/hcsend.rc")"
    echo '{"started":true}' ;;
  wait)  # wait <대상> --timeout <초> --json — 상한에 닿아도 rc 0 이고 ended 가 false 입니다(2026-12-15 실측)
    echo "$* id=${HC_TERMINAL_ID:-none}" >> "$d/hcwait.log"
    if [ -e "$d/hcwait.timeout" ]; then echo '{"ended":false,"reason":"timeout"}'; else echo '{"ended":true,"reason":"status","status":"idle"}'; fi ;;
esac
exit 0
FAKE
chmod +x "$FB/hc"
export PATH="$FB:$PATH"
[ "$(command -v herdr)" = "$FB/herdr" ] && [ "$(command -v hc)" = "$FB/hc" ] || { echo "가짜 herdr·hc 가 PATH 맨 앞이 아님"; exit 1; }
unset HERDR_ENV HERDR_PANE_ID HC_TERMINAL_ID ORCA_AGENT_SESSION_ID ORCA_TERMINAL_HANDLE
# 제품의 짧은 호출 상한(기본 5초)은 풀어 둡니다. 가짜 herdr·hc 는 늘 바로 끝나는데, 부하로 늦으면 제품이 조회·화면 읽기를 끊어
# 「화면에서 가려짐」·「조회 실패」 같은 다른 판정이 나옵니다. 이 파일에는 그 상한을 보는 사례가 없습니다.
export RD_LAUNCH_TIMEOUT=600

# --- 단언 ----------------------------------------------------------------
P() { echo "PASS $1"; }
F() { echo "FAIL $1: $2"; }
has() { grep -qF -- "$3" "$2" && P "$1 ($3)" || F "$1" "'$3' 없음 — $(tr '\n' '|' < "$2" | cut -c1-300)"; }
count_is() { local c; c="$(grep -cF -- "$3" "$2")"; [ "$c" = "$4" ] && P "$1 ($3 x$4)" || F "$1" "'$3' ${c}회 (기대 $4) — $(tr '\n' '|' < "$2" | cut -c1-300)"; }

# --- 임시 저장소 fixture ---------------------------------------------------
mkrepo() { # $1 디렉터리
  local d="$1"
  mkdir -p "$d/rd-workflow" "$d/rd-workflow-workspace/backlog/items"
  git -C "$d" init -q -b main
  git -C "$d" config user.email t@t; git -C "$d" config user.name t; git -C "$d" config commit.gpgsign false
  cp -R "$SRC" "$d/rd-workflow/scripts"
  touch "$d/rd-workflow-workspace/backlog/items/.gitkeep"
  echo base > "$d/a.txt"; echo base > "$d/CURRENT_TASK.md"
  echo 'rd-workflow-workspace/.lifecycle/fr-do/' > "$d/.gitignore"
  git -C "$d" add -A; git -C "$d" commit -qm init
}
mkwt() { # $1 저장소 $2 slug $3 status — 저장소 밖에 worktree 를 둡니다
  local d="$1" s="$2" st="$3" wt="$1-wt-$2"
  git -C "$d" worktree add -q -b "fr/$s" "$wt"
  mkdir -p "$wt/rd-workflow-workspace/.lifecycle"
  printf 'schema=1\nshort-title=%s\nstatus=%s\nfr-branch=fr/%s\nworktree-path=%s\nsource-fr=-\nreview-session=null\nbase-commit=0\ncreated-at=2026-11-08-0000\n' \
    "$s" "$st" "$s" "$wt" > "$wt/rd-workflow-workspace/.lifecycle/task-state"
  git -C "$wt" add -A; git -C "$wt" commit -qm "task-state"
}
conflict_edit() { # $1 저장소 $2 slug $3 파일 — main 과 fr/<slug> 가 같은 파일을 다르게 고침
  local d="$1" wt="$1-wt-$2"
  echo main-side > "$d/$3"; git -C "$d" commit -qam "main $3"
  echo branch-side > "$wt/$3"; git -C "$wt" commit -qam "branch $3"
}
GC() { bash "$1/rd-workflow/scripts/fr_do/grant_check.sh" "$2"; }

# --- grant_check ----------------------------------------------------------
grant_not_archive_hold() {
  local n=grant_not_archive_hold; local r="$T/$n" o="$T/$n.out"; mkrepo "$r"; mkwt "$r" s1 "구현 중"
  GC "$r" s1 > "$o" 2>&1; has "$n" "$o" "HOLD s1"; has "$n" "$o" "아카이브 보류"
}
grant_dirty_main_hold() {
  local n=grant_dirty_main_hold; local r="$T/$n" o="$T/$n.out"; mkrepo "$r"; mkwt "$r" s1 "아카이브 보류"
  echo x > "$r/untracked.txt"
  GC "$r" s1 > "$o" 2>&1; has "$n" "$o" "HOLD s1"; has "$n" "$o" "미커밋 변경"
}
grant_dirty_state_dir_hint() {
  local n=grant_dirty_state_dir_hint; local r="$T/$n" o="$T/$n.out"; mkrepo "$r"; mkwt "$r" s1 "아카이브 보류"
  : > "$r/.gitignore"; git -C "$r" commit -qam "무시 줄 제거"
  mkdir -p "$r/rd-workflow-workspace/.lifecycle/fr-do"; echo x > "$r/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"
  GC "$r" s1 > "$o" 2>&1; has "$n" "$o" ".gitignore 에 rd-workflow-workspace/.lifecycle/fr-do/ 를 더하십시오"
}
grant_merging_main_hold() {
  local n=grant_merging_main_hold; local r="$T/$n" o="$T/$n.out"; mkrepo "$r"; mkwt "$r" s1 "아카이브 보류"
  conflict_edit "$r" s1 a.txt
  git -C "$r" merge -q "fr/s1" > /dev/null 2>&1
  [ -e "$r/.git/MERGE_HEAD" ] || { F "$n" "fixture: MERGE_HEAD 안 생김"; return; }
  GC "$r" s1 > "$o" 2>&1; has "$n" "$o" "HOLD s1"; has "$n" "$o" "병합 진행 중"
}
grant_conflict_hold() {
  local n=grant_conflict_hold; local r="$T/$n" o="$T/$n.out"; mkrepo "$r"; mkwt "$r" s1 "아카이브 보류"
  conflict_edit "$r" s1 a.txt
  GC "$r" s1 > "$o" 2>&1; has "$n" "$o" "HOLD s1"; has "$n" "$o" "자동 해소 대상이 아닌 충돌"
}
grant_mergetree_error_holds() {
  local n=grant_mergetree_error_holds; local r="$T/$n" o="$T/$n.out"; mkrepo "$r"; mkwt "$r" s1 "아카이브 보류"
  git -C "$r" branch -m main trunk   # 기본 브랜치가 main·master 가 아니면 merge-tree 가 ref 를 못 찾습니다
  GC "$r" s1 > "$o" 2>&1; has "$n" "$o" "HOLD s1"; has "$n" "$o" "충돌 판정 실패"
}
grant_no_branch_skips_merge() {
  local n=grant_no_branch_skips_merge; local r="$T/$n" o="$T/$n.out"; mkrepo "$r"
  GC "$r" s1 > "$o" 2>&1; has "$n" "$o" "HOLD s1"; has "$n" "$o" "충돌 판정 생략 — 로컬 브랜치 fr/s1 가 없습니다"
}
grant_auto_only_ok() {
  local n=grant_auto_only_ok; local r="$T/$n" o="$T/$n.out"; mkrepo "$r"; mkwt "$r" s1 "아카이브 보류"
  conflict_edit "$r" s1 CURRENT_TASK.md
  GC "$r" s1 > "$o" 2>&1; has "$n" "$o" "GRANT-OK s1"
}

# 기록 커밋이 되돌리지 않은 REQUEST.md 는 허가 전에 HOLD 로 알립니다(archive.sh 와 같은 판정).
# 없으면 새는 실수: 허가한 뒤에야 archive.sh 가 멈춰 그 작업이 발행에 실패합니다.
grant_request_not_reset_hold() {
  local n=grant_request_not_reset_hold; local r="$T/$n" o="$T/$n.out"; mkrepo "$r"
  printf '# 고친 템플릿\n- 담당: \n' > "$r/REQUEST.md"; git -C "$r" add -A; git -C "$r" commit -qm "고친 템플릿"
  mkwt "$r" s1 "아카이브 보류"; local wt="$r-wt-s1"
  mkdir -p "$wt/rd-workflow-workspace/backlog/request-archive"; echo x > "$wt/rd-workflow-workspace/backlog/request-archive/s1.md"
  printf '# 고친 템플릿\n- 담당: 남은 내용\n' > "$wt/REQUEST.md"; git -C "$wt" add -A; git -C "$wt" commit -qm "기록"
  GC "$r" s1 > "$o" 2>&1; has "$n" "$o" "HOLD s1"; has "$n" "$o" "REQUEST.md 가 빈 템플릿이 아닙니다"
  has "$n" "$o" "git checkout $(git -C "$r" rev-parse --short main) -- REQUEST.md"
  printf '# 고친 템플릿\n- 담당:' > "$wt/REQUEST.md"; git -C "$wt" commit -qam "되돌림"
  GC "$r" s1 > "$o" 2>&1; has "$n" "$o" "GRANT-OK s1"
}

# --- watch ----------------------------------------------------------------
# watch_start <이름> — 저장소·가짜 herdr 상태 폴더를 만들고 WR(저장소)·WD(가짜 폴더)·WS(상태 폴더)를 정합니다.
watch_start() {
  WR="$T/$1"; WD="$T/$1.fake"; mkdir -p "$WD"; mkrepo "$WR"
  WR="$(cd "$WR" && pwd -P)"; WS="$WR/rd-workflow-workspace/.lifecycle/fr-do"; mkdir -p "$WS/reports"
  # watch 는 로컬 브랜치 fr/<slug> 가 있는 줄기만 감시합니다. 케이스가 쓰는 줄기 이름의 브랜치를 만듭니다.
  git -C "$WR" branch fr/s1; git -C "$WR" branch fr/s2; git -C "$WR" branch "fr/$LONG"
  export FAKE_DIR="$WD" RD_FR_DO_WATCH_INTERVAL=1 RD_FR_DO_QUEUE_CMD=true
}
watch_run() { # <출력 파일> — 백그라운드로 띄우고 WPID 에 PID
  bash "$WR/rd-workflow/scripts/fr_do/watch.sh" > "$1" 2>&1 &
  WPID=$!
}
# watch_signal <신호> — 감시가 이 셸의 작업 목록에 아직 있을 때만 보냅니다(스스로 끝난 감시의 PID 는 다른 프로세스가 받았을 수 있습니다).
watch_signal() { if jobs -rp | grep -qx "$WPID"; then kill "-$1" "$WPID" 2>/dev/null; fi; }
watch_stop() { watch_signal TERM; wait "$WPID" 2>/dev/null; }
# fset <파일> <값> — 감시가 도는 동안 대역 상태 파일을 바꿀 때 씁니다. 임시 파일에 다 쓴 뒤 mv 로 한 번에 바꿉니다.
#   `>` 로 덮어쓰면 비운 순간에 감시가 읽어 상태를 빈 값(gone)으로 보고 없던 줄을 냅니다(부하에서 거짓 FAIL).
#   상태와 변화 표지처럼 두 파일을 바꿀 때는 변화 표지를 먼저 바꿉니다. 그 사이에 훑기가 끼어도 새 상태를 옛 표지로 보지 않습니다.
fset() { printf '%s\n' "$2" > "$1.tmp" && mv -f "$1.tmp" "$1"; }

# 대기는 지난 시간이 아니라 감시의 진행(가짜 herdr·hc 의 상태 조회 수)으로 끝냅니다. 부하가 크면 훑기 한 번이 십수 초로 늘어
# 정상으로 돌던 감시가 고정 상한에 걸렸습니다(2026-12-26 — 세 번 훑는 데 60초 초과). 아래 셋이면 그 사실을 PASS 가 아닌 줄로 남기고
# 감시를 멈춘 뒤 그 케이스를 끝냅니다(케이스는 서브셸에서 돕니다). 뒤 대기를 이어 가면 실패 보고가 몇 분씩 늦어집니다.
#   감시가 이미 끝났음 / 조회가 WAIT_CAP 초 동안 하나도 늘지 않음(멈춤) / 기다리는 것 없이 조회가 WAIT_SCANS 번 늘어남(내지 않는 결함)
WAIT_CAP=120
WAIT_SCANS=40
calls_now() { local c; c="$(wc -l 2>/dev/null < "$WD/calls" | tr -d ' ')"; echo "${c:-0}"; }
# 멈춘 감시는 자식 명령이 끝나야 TERM 을 처리하므로 KILL 로 끝냅니다(watch_stop 은 함께 멈춥니다).
wait_fail() { echo "WAIT-TIMEOUT $1"; watch_signal KILL; wait "$WPID" 2>/dev/null; exit 1; }
# wait_until <설명> <조건 명령...> — 조건이 참이 될 때까지 0.2초마다 봅니다.
wait_until() {
  local what="$1" c0 last c idle=0; shift
  c0="$(calls_now)"; last="$c0"
  while ! "$@"; do
    kill -0 "$WPID" 2>/dev/null || wait_fail "$what (감시가 끝나 있음)"
    c="$(calls_now)"
    if [ "$c" != "$last" ]; then last="$c"; idle=0; else idle=$((idle + 1)); fi
    [ "$idle" -lt $(( WAIT_CAP * 5 )) ] || wait_fail "$what (${WAIT_CAP}초 동안 훑기 진행 없음)"
    [ $(( c - c0 )) -lt "$WAIT_SCANS" ] || wait_fail "$what (조회 ${WAIT_SCANS}번 동안 나오지 않음)"
    sleep 0.2
  done
}
# watch_run 의 출력 파일은 백그라운드 자식이 열므로 첫 대기 때 아직 없을 수 있습니다. 그때 grep -c 는 아무것도 내지 않으므로 0 으로 셉니다.
seen_times() { local c; c="$(grep -cF -- "$2" "$1" 2>/dev/null)"; [ "${c:-0}" -ge "$3" ]; }
calls_reached() { [ "$(calls_now)" -ge "$1" ]; }
# wait_for <파일> <문자열> [횟수=1] — 문자열이 횟수만큼 나올 때까지 기다립니다.
wait_for() { wait_until "wait_for '$2' x${3:-1}" seen_times "$1" "$2" "${3:-1}"; }
# settle <N> — watch 가 감시 반복을 N번 더 돌 때까지 기다립니다(가짜 herdr 의 agent get 호출 수 기준. 부하와 무관한 「그 사이 반복이 있었다」 보장).
settle() { wait_until "settle $1" calls_reached $(( $(calls_now) + $1 )); }
watch_blocked_once() {
  local n=watch_blocked_once; local o="$T/$n.out"; watch_start $n
  printf 's1\t\n' > "$WS/active.tsv"; echo idle > "$WD/status.s1"
  watch_run "$o"; wait_for "$o" "STREAM s1 idle"; settle 1
  fset "$WD/status.s1" blocked; wait_for "$o" "STREAM s1 blocked"; settle 2; watch_stop
  count_is "$n" "$o" "STREAM s1 idle" 1; count_is "$n" "$o" "STREAM s1 blocked" 1
}
# blocked 가 이어져도 state_change_seq 가 바뀌면(답한 뒤 권한 창이 새로 뜸) 다시 알리고, 그대로면 다시 알리지 않습니다.
# 전환 요청 보고가 있는 줄기의 gone 은 재기동이 설계 탭을 닫는 동안이라 내지 않고, 보고가 없는 줄기의 gone 은 냅니다. 보고 자체는 REPORT 로 냅니다.
# 숨기지 못하면 재기동 중에 호출 세션이 「세션이 마감 보고 없이 끝났습니다」 를 알리고, 넓게 숨기면 실제로 사라진 줄기를 놓칩니다.
watch_relaunch_gone_hidden() {
  local n=watch_relaunch_gone_hidden; local o="$T/$n.out"; watch_start $n
  printf 's1\t\ns2\t\n' > "$WS/active.tsv"; echo idle > "$WD/status.s1"; echo idle > "$WD/status.s2"
  watch_run "$o"; wait_for "$o" "STREAM s1 idle"; wait_for "$o" "STREAM s2 idle"
  echo "전환 요청" > "$WS/reports/s1-relaunch.md"; wait_for "$o" "REPORT $WS/reports/s1-relaunch.md"
  rm -f "$WD/status.s1" "$WD/status.s2"; wait_for "$o" "STREAM s2 gone"; settle 2; watch_stop
  count_is "$n" "$o" "STREAM s1 gone" 0; count_is "$n" "$o" "STREAM s2 gone" 1
}
watch_blocked_seq_change() {
  local n=watch_blocked_seq_change; local o="$T/$n.out"; watch_start $n
  printf 's1\t\n' > "$WS/active.tsv"; echo blocked > "$WD/status.s1"; echo 5 > "$WD/seq.s1"
  watch_run "$o"; wait_for "$o" "STREAM s1 blocked"; settle 2
  fset "$WD/seq.s1" 7; wait_for "$o" "STREAM s1 blocked" 2; settle 2; watch_stop
  count_is "$n" "$o" "STREAM s1 blocked" 2
}
watch_two_streams_both_seen() {
  local n=watch_two_streams_both_seen; local o="$T/$n.out"; watch_start $n
  printf 's1\t\ns2\t\n' > "$WS/active.tsv"; echo idle > "$WD/status.s1"; echo idle > "$WD/status.s2"
  watch_run "$o"; wait_for "$o" "STREAM s2"; watch_stop
  has "$n" "$o" "STREAM s1"; has "$n" "$o" "STREAM s2"
}
watch_report_once() {
  local n=watch_report_once; local o="$T/$n.out"; watch_start $n
  printf 's1\t\n' > "$WS/active.tsv"; echo idle > "$WD/status.s1"
  watch_run "$o"; wait_for "$o" "STREAM s1 idle"
  echo q1 > "$WS/reports/s1-question.md"; wait_for "$o" "REPORT $WS/reports/s1-question.md"
  settle 2; count_is "$n" "$o" "REPORT $WS/reports/s1-question.md" 1
  echo q2 > "$WS/q2.tmp"; touch -t 202601010000 "$WS/q2.tmp"; mv "$WS/q2.tmp" "$WS/reports/s1-question.md"
  wait_for "$o" "REPORT $WS/reports/s1-question.md" 2; settle 2; watch_stop
  count_is "$n" "$o" "REPORT $WS/reports/s1-question.md" 2
}
# 감시 전·감시를 다시 걸기 전 사이에 쓴 보고는 알리고, 이미 알린 보고는 다시 걸어도 알리지 않습니다.
watch_report_across_restart() {
  local n=watch_report_across_restart; local o="$T/$n.out" o2="$T/$n.2.out"; watch_start $n
  printf 's1\t\n' > "$WS/active.tsv"; echo working > "$WD/status.s1"
  echo q1 > "$WS/reports/s1-question.md"
  watch_run "$o"; wait_for "$o" "REPORT $WS/reports/s1-question.md"; settle 1; watch_stop
  echo c1 > "$WS/reports/s1-closing.md"
  watch_run "$o2"; wait_for "$o2" "REPORT $WS/reports/s1-closing.md"; settle 2; watch_stop
  count_is "$n" "$o" "REPORT $WS/reports/s1-question.md" 1
  count_is "$n" "$o2" "REPORT $WS/reports/s1-question.md" 0; count_is "$n" "$o2" "REPORT $WS/reports/s1-closing.md" 1
}
# 사용자 직접 답변 질문은 첫 줄이 대기 표시든 답변 완료든 REPORT 를 내지 않고 보고 기록만 남깁니다.
# 비어 있는 보고 파일(쓰는 중)은 내지도 기록하지도 않습니다. 표시 없는 질문으로 바뀌면 냅니다.
watch_report_answered_skipped() {
  local n=watch_report_answered_skipped; local o="$T/$n.out"; local c; watch_start $n
  printf 's1\t\n' > "$WS/active.tsv"; echo working > "$WD/status.s1"
  : > "$WS/reports/s1-question.md"
  watch_run "$o"; settle 3
  c="$(grep -cF s1-question.md "$WS/watch-seen.tsv" 2>/dev/null)"
  [ "${c:-0}" = 0 ] && P "$n 빈 파일은 기록하지 않음" || F "$n" "빈 파일 기록 ${c}건"
  printf '사용자 직접 답변 — 호출 세션은 답하지 않음\nq\n' > "$WS/reports/s1-question.md"; settle 3
  count_is "$n" "$WS/watch-seen.tsv" "s1-question.md" 1
  printf '사용자 직접 답변 — 답변 완료 \r\nq\n답\n' > "$WS/q.tmp"; touch -t 202601010000 "$WS/q.tmp"; mv "$WS/q.tmp" "$WS/reports/s1-question.md"
  settle 3; count_is "$n" "$WS/watch-seen.tsv" "s1-question.md" 2
  printf '호출 세션에 묻는 질문\n' > "$WS/q.tmp"; touch -t 202501010000 "$WS/q.tmp"; mv "$WS/q.tmp" "$WS/reports/s1-question.md"
  wait_for "$o" "REPORT $WS/reports/s1-question.md"; settle 2; watch_stop
  count_is "$n" "$o" "REPORT $WS/reports/s1-question.md" 1
}
# 줄기가 대기 표시 질문으로 사용자 답을 기다리는 동안의 idle·done 은 내지 않고, 답한 뒤 다시 일하고 멈추면 냅니다.
watch_idle_skipped_while_user_qa() {
  local n=watch_idle_skipped_while_user_qa; local o="$T/$n.out"; watch_start $n
  printf 's1\t\n' > "$WS/active.tsv"; echo working > "$WD/status.s1"
  printf '사용자 직접 답변 — 호출 세션은 답하지 않음\nq\n' > "$WS/reports/s1-question.md"
  watch_run "$o"; settle 1; fset "$WD/status.s1" idle; settle 2; fset "$WD/status.s1" done; settle 2
  # 사용자에게 띄운 선택 창(blocked)도 내지 않습니다. 변화 표지가 바뀐 blocked 재알림도 같습니다.
  fset "$WD/seq.s1" 5; fset "$WD/status.s1" blocked; settle 2; fset "$WD/seq.s1" 7; settle 2; rm -f "$WD/seq.s1"
  count_is "$n" "$o" "STREAM s1" 0
  fset "$WD/status.s1" working; printf '사용자 직접 답변 — 답변 완료\nq\n' > "$WS/reports/s1-question.md"; settle 2
  fset "$WD/status.s1" idle; wait_for "$o" "STREAM s1 idle"; watch_stop
  count_is "$n" "$o" "STREAM s1 idle" 1
}
# idle → working → idle 이면 두 번째 멈춤도 알립니다. idle → done 전환은 알리지 않습니다.
watch_idle_again_after_working() {
  local n=watch_idle_again_after_working; local o="$T/$n.out"; watch_start $n
  printf 's1\t\n' > "$WS/active.tsv"; echo idle > "$WD/status.s1"
  watch_run "$o"; wait_for "$o" "STREAM s1 idle"; settle 1
  fset "$WD/status.s1" working; settle 2
  fset "$WD/status.s1" idle; wait_for "$o" "STREAM s1 idle" 2; settle 1
  fset "$WD/status.s1" done; settle 2; watch_stop
  count_is "$n" "$o" "STREAM s1 idle" 2; count_is "$n" "$o" "STREAM s1 done" 0
}
# ctx_screen <상태줄> — 입력줄(❯) 아래에 상태줄이 있는 화면을 씁니다(감시는 입력줄 아래에서만 비율을 읽음).
ctx_screen() { printf '❯ \n  %s\n' "$1" > "$WD/screen.ps1"; }
# ctx_lines <출력 파일> — CTX 줄을 순서대로 "|" 로 잇고 숫자 구간 ID 는 " @ID" 로 바꿉니다(ID 가 없는 줄은 그대로 남아 비교에서 걸림).
ctx_lines() { grep '^CTX ' "$1" | sed 's/ @[0-9][0-9]*$/ @ID/' | tr '\n' '|'; }
# ctx_ids <출력 파일> — CTX 줄의 구간 ID 를 중복 없이 셉니다.
ctx_ids() { grep '^CTX ' "$1" | grep -o '@[0-9]*$' | sort -u | wc -l | tr -d ' '; }
same() { [ "$3" = "$4" ] && P "$1 ($2)" || F "$1" "$2: '$3' (기대 '$4')"; }
watch_ctx_threshold() {
  local n=watch_ctx_threshold; local o="$T/$n.out"; watch_start $n
  printf 's1\t\n' > "$WS/active.tsv"; echo idle > "$WD/status.s1"; ctx_screen "87% 120k/200k"
  watch_run "$o"; wait_for "$o" "CTX s1 87%"; settle 2
  ctx_screen "40% 80k/200k"; settle 2
  ctx_screen "90% 180k/200k"; wait_for "$o" "CTX s1 90%"; settle 2; watch_stop
  count_is "$n" "$o" "CTX s1 87%" 1; count_is "$n" "$o" "CTX s1 90%" 1; count_is "$n" "$o" "CTX s1" 2
}
# working 중에도 문턱(85)에서 한 번, 긴급 문턱(100)에서 한 번 알립니다(경계값 정확히 85%·100% 로 확인). 긴급 뒤 100% 이상이 이어지거나 idle 로 바뀌어도,
# 감시를 다시 걸어도 다시 알리지 않습니다. 입력줄(❯) 위 작업 출력의 수치와 입력줄이 없는 화면은 읽지 않습니다.
# 같은 구간의 두 줄은 같은 구간 ID 를 씁니다. 문턱 아래에서 바로 긴급 문턱을 넘으면 문턱 줄·긴급 줄 순서로 함께 냅니다.
# 같은 slug 로 새 줄기(다른 pane)를 띄우면 이전 줄기의 알림 기록을 이어받지 않습니다.
watch_ctx_working() {
  local n=watch_ctx_working; local o="$T/$n.out" o2="$T/$n.2.out" o3="$T/$n.3.out"; watch_start $n
  printf 's1\t\n' > "$WS/active.tsv"; echo working > "$WD/status.s1"
  # 대화 기록의 지난 입력도 ❯ 로 시작합니다. 마지막 ❯(입력줄) 아래만 상태줄 영역입니다.
  printf '❯ 지난 입력\n본문 예시 103%% 412k/400k\n❯ \n' > "$WD/screen.ps1"
  : > "$WD/calls"; watch_run "$o"; settle 3
  printf '본문 예시 103%% 412k/400k\n' > "$WD/screen.ps1"; settle 3
  printf '본문 예시 103%% 412k/400k\n❯ \n  85%% 340k/400k\n' > "$WD/screen.ps1"; wait_for "$o" "CTX s1 85% working"; settle 2
  ctx_screen "100% 400k/400k"; wait_for "$o" "CTX s1 100% working 긴급"; settle 2
  ctx_screen "105% 420k/400k"; settle 2
  fset "$WD/status.s1" idle; wait_for "$o" "STREAM s1 idle"; settle 2; watch_stop
  watch_run "$o2"; wait_for "$o2" "STREAM s1 idle"; settle 2
  ctx_screen "40% 160k/400k"; settle 2
  ctx_screen "104% 416k/400k"; wait_for "$o2" "CTX s1 104% idle 긴급"; settle 2; watch_stop
  echo ps1-new > "$WD/pane.s1"; printf '❯ \n  100%% 400k/400k\n' > "$WD/screen.ps1-new"
  watch_run "$o3"; wait_for "$o3" "CTX s1 100% idle 긴급"; settle 2; watch_stop
  same "$n" "1차 CTX 순서" "$(ctx_lines "$o")" "CTX s1 85% working @ID|CTX s1 100% working 긴급 @ID|"
  same "$n" "1차 구간 ID 수" "$(ctx_ids "$o")" 1
  same "$n" "재등록 CTX 순서" "$(ctx_lines "$o2")" "CTX s1 104% idle @ID|CTX s1 104% idle 긴급 @ID|"
  same "$n" "재등록 구간 ID 수" "$(ctx_ids "$o2")" 1
  same "$n" "새 줄기 CTX 순서" "$(ctx_lines "$o3")" "CTX s1 100% idle @ID|CTX s1 100% idle 긴급 @ID|"
}
watch_queue_change() {
  local n=watch_queue_change; local o="$T/$n.out"; watch_start $n
  printf 's1\t\n' > "$WS/active.tsv"; echo idle > "$WD/status.s1"
  printf '#!/bin/bash\ncat "%s"\n' "$T/$n.q" > "$T/$n.q.sh"; : > "$T/$n.q"
  export RD_FR_DO_QUEUE_CMD="bash $T/$n.q.sh"
  watch_run "$o"; wait_for "$o" "STREAM s1 idle"; settle 1
  printf 's1  요청됨\n' > "$T/$n.q"; wait_for "$o" "QUEUE"; settle 2; watch_stop
  count_is "$n" "$o" "QUEUE" 1; has "$n" "$o" "요청됨"
}
# 상태 단어는 「→」 앞에서만 찾습니다 — 다음 행동에 든 worktree 경로의 단어로 허가됨·부분 완료 줄이 걸리지 않습니다.
watch_queue_ignores_action_path() {
  local n=watch_queue_ignores_action_path; local o="$T/$n.out"; watch_start $n
  printf 's1\t\n' > "$WS/active.tsv"; echo idle > "$WD/status.s1"
  printf '#!/bin/bash\ncat "%s"\n' "$T/$n.q" > "$T/$n.q.sh"
  printf 'g1  허가됨  -  → 작업 worktree(/x/승인-w)에서 rd publish run\np1  부분 완료  -  → 작업 worktree(/x/진행중/w)에서 rd publish run 으로 복구\n' > "$T/$n.q"
  export RD_FR_DO_QUEUE_CMD="bash $T/$n.q.sh"
  watch_run "$o"; wait_for "$o" "STREAM s1 idle"; settle 2
  printf 'g1  허가됨  -  → 작업 worktree(/x/승인-w)에서 rd publish run\ns1  요청됨  -  → 호출 세션이 rd publish next 로 허가\n' > "$T/$n.q"
  wait_for "$o" "QUEUE"; settle 2; watch_stop
  count_is "$n" "$o" "QUEUE" 1; count_is "$n" "$o" "QUEUE s1  요청됨  -  → 호출 세션이 rd publish next 로 허가" 1
}

# 감시가 도는 동안 발행 큐에 생존 표시(who=fr-do)를 남깁니다(작업 세션의 감시 없음 경고 근거).
watch_beats_queue() {
  local n=watch_beats_queue; local o="$T/$n.out" w; watch_start $n
  w="$WR/.git/rd-workflow/publish-queue/WATCH"
  watch_run "$o"
  wait_for "$w" "who=fr-do"; watch_stop
  grep -q '^who=fr-do$' "$w" 2>/dev/null && grep -q '^at=[0-9]*$' "$w" && P "$n (생존 표시 who=fr-do)" || F "$n" "생존 표시 없음 — $(cat "$w" 2>&1 | tr '\n' '|')"
}

# 큐를 읽지 못하면 조회 실패를 한 번 알리고 생존 표시를 남기지 않습니다(감시가 정상인 것처럼 보이지 않게).
watch_queue_fail_no_beat() {
  local n=watch_queue_fail_no_beat; local o="$T/$n.out"; watch_start $n
  printf 's1\t\n' > "$WS/active.tsv"; echo idle > "$WD/status.s1"
  export RD_FR_DO_QUEUE_CMD='echo "큐 깨짐" >&2; exit 3'
  watch_run "$o"; wait_for "$o" "QUEUE 조회 실패"; settle 2; watch_stop
  count_is "$n" "$o" "QUEUE 조회 실패 (rc=3): 큐 깨짐" 1
  [ ! -e "$WR/.git/rd-workflow/publish-queue/WATCH" ] && P "$n (생존 표시 없음)" || F "$n" "조회 실패인데 생존 표시가 있음"
}

# 조회 실패 뒤 회복하면 실패 전과 같은 큐 줄이어도 다시 알립니다(호출 세션이 허가 점검을 이어 가는 신호).
watch_queue_recover_reemits() {
  local n=watch_queue_recover_reemits; local o="$T/$n.out"; watch_start $n
  printf 's1\t\n' > "$WS/active.tsv"; echo idle > "$WD/status.s1"
  printf 's1  요청됨\n' > "$T/$n.q"
  printf '#!/bin/bash\n[ -e "%s" ] && { echo 깨짐 >&2; exit 3; }\ncat "%s"\n' "$T/$n.fail" "$T/$n.q" > "$T/$n.q.sh"
  export RD_FR_DO_QUEUE_CMD="bash $T/$n.q.sh"
  watch_run "$o"; wait_for "$o" "QUEUE s1"
  touch "$T/$n.fail"; wait_for "$o" "QUEUE 조회 실패"
  rm -f "$T/$n.fail"; wait_for "$o" "QUEUE s1" 2; settle 2; watch_stop
  count_is "$n" "$o" "QUEUE s1  요청됨" 2; count_is "$n" "$o" "QUEUE 조회 실패" 1
}

# 33자 이상 slug: promote 는 herdr 에이전트 이름을 앞 32자로 자릅니다. 가짜 herdr 는 잘린 이름에만 응답합니다.
LONG=promote-handoff-loses-caller-decisions LONG_AGENT=promote-handoff-loses-caller-dec
watch_long_slug_agent_name() {
  local n=watch_long_slug_agent_name; local o="$T/$n.out"; watch_start $n
  printf '%s\t\n' "$LONG" > "$WS/active.tsv"; echo blocked > "$WD/status.$LONG_AGENT"
  watch_run "$o"; wait_for "$o" "STREAM $LONG"; settle 1; watch_stop
  has "$n" "$o" "STREAM $LONG blocked"; count_is "$n" "$o" "STREAM $LONG gone" 0
}
# 로컬 브랜치 fr/<slug> 가 없는 줄(끝난 줄기의 낡은 줄)은 세션을 읽지 않고 STREAM 도 내지 않습니다.
watch_stale_row_skipped() {
  local n=watch_stale_row_skipped; local o="$T/$n.out"; watch_start $n
  printf 's1\t\ngone\t\n' > "$WS/active.tsv"; echo idle > "$WD/status.s1"; echo idle > "$WD/status.gone"
  watch_run "$o"; wait_for "$o" "STREAM s1 idle"; settle 2; watch_stop
  count_is "$n" "$o" "STREAM gone" 0
}
# 낡은 줄로 건너뛴 뒤 같은 slug 가 다시 뜨면 첫 상태를 다시 알립니다(이전 상태 기억을 지움).
#   s1 이 건너뛰어지는 동안 반복 수는 s2 조회로 셉니다.
watch_stale_then_relaunch_reports() {
  local n=watch_stale_then_relaunch_reports; local o="$T/$n.out"; watch_start $n
  printf 's1\t\ns2\t\n' > "$WS/active.tsv"; echo idle > "$WD/status.s1"; echo working > "$WD/status.s2"
  watch_run "$o"; wait_for "$o" "STREAM s1 idle"
  git -C "$WR" branch -D -q fr/s1; settle 3
  git -C "$WR" branch fr/s1; wait_for "$o" "STREAM s1 idle" 2; watch_stop
  count_is "$n" "$o" "STREAM s1 idle" 2
}

# --- watch --once / --commit (묶음 폴더) -----------------------------------
# once_start <이름> — watch_start 와 같고, 묶음 폴더 경로를 만드는 nstage 를 씁니다. 판정은 묶음 폴더의 lines·watch/ 로 봅니다.
once_start() { watch_start "$1"; }
nstage() { rm -rf "$T/$1.stage.$2"; mkdir -p "$T/$1.stage.$2"; echo "$T/$1.stage.$2"; }
once_run() { bash "$WR/rd-workflow/scripts/fr_do/watch.sh" --once --stage-dir "$1" > "$1.stdout" 2>&1; echo $? > "$1.rc"; }
commit_run() { bash "$WR/rd-workflow/scripts/fr_do/watch.sh" --commit --stage-dir "$1" > "$1.cstdout" 2>&1; echo $? > "$1.crc"; }
# 실제 기록(watch-state/·watch-seen.tsv·watch-ctx/)이 하나도 없는지 확인합니다.
real_untouched() { # <이름> <상태 폴더>
  [ ! -e "$2/watch-state" ] && [ ! -e "$2/watch-seen.tsv" ] && [ -z "$(ls "$2/watch-ctx" 2>/dev/null)" ] && P "$1 (실제 기록 불변)" || F "$1" "실제 기록이 바뀜 — $(ls -A "$2" | tr '\n' '|')"
}
once_setup_all() { # 줄기 idle + 보고 + 컨텍스트 87% + 큐 줄
  local n="$1"
  printf 's1\t\n' > "$WS/active.tsv"; echo idle > "$WD/status.s1"; ctx_screen "87% 120k/200k"
  echo q1 > "$WS/reports/s1-question.md"
  printf '#!/bin/bash\ncat "%s"\n' "$T/$n.q" > "$T/$n.q.sh"; printf 's1  요청됨  -  → 허가\n' > "$T/$n.q"
  export RD_FR_DO_QUEUE_CMD="bash $T/$n.q.sh"
}
# --once 는 stdout 에 아무것도 내지 않고 실제 기록을 고치지 않으며 생존 표시를 남기지 않습니다. --commit 뒤 새 묶음으로 다시 --once 하면 줄을 더하지 않습니다.
once_commit_then_fresh() {
  local n=once_commit_then_fresh a b; once_start $n; once_setup_all $n
  a="$(nstage $n a)"; once_run "$a"
  same "$n" "rc" "$(cat "$a.rc")" 0; same "$n" "stdout 비어 있음" "$(cat "$a.stdout")" ""
  has "$n" "$a/lines" "STREAM s1 idle"; has "$n" "$a/lines" "CTX s1 87% idle @"; has "$n" "$a/lines" "REPORT $WS/reports/s1-question.md"; has "$n" "$a/lines" "QUEUE s1  요청됨"
  real_untouched "$n" "$WS"
  [ ! -e "$WR/.git/rd-workflow/publish-queue/WATCH" ] && P "$n (생존 표시 없음)" || F "$n" "--once 가 생존 표시를 남김"
  commit_run "$a"; same "$n" "commit rc" "$(cat "$a.crc")" 0
  [ -f "$WS/watch-state/prev.s1" ] && [ -f "$WS/watch-ctx/s1.1" ] && grep -q 's1-question.md' "$WS/watch-seen.tsv" && P "$n (commit 이 실제 기록에 반영)" || F "$n" "commit 반영 없음 — $(ls -A "$WS" | tr '\n' '|')"
  [ ! -e "$a/watch" ] && P "$n (commit 뒤 watch/ 지움)" || F "$n" "watch/ 가 남음"
  b="$(nstage $n b)"; once_run "$b"; same "$n" "새 묶음 rc" "$(cat "$b.rc")" 0
  same "$n" "새 묶음 lines" "$(cat "$b/lines")" ""
}
# --commit 없이 같은 묶음으로 다시 --once 하면 같은 줄을 두 번 더하지 않습니다(STREAM·REPORT·CTX·QUEUE 각각).
once_same_stage_no_dup() {
  local n=once_same_stage_no_dup a; once_start $n; once_setup_all $n
  a="$(nstage $n a)"; once_run "$a"; once_run "$a"; once_run "$a"
  count_is "$n" "$a/lines" "STREAM s1 idle" 1; count_is "$n" "$a/lines" "CTX s1" 1
  count_is "$n" "$a/lines" "REPORT $WS/reports/s1-question.md" 1; count_is "$n" "$a/lines" "QUEUE s1" 1
  real_untouched "$n" "$WS"
}
# --commit 없이 blocked → working 으로 바뀌고 다시 --once 해도 앞의 STREAM blocked 줄이 lines 에 남습니다. 상태가 바뀌면 줄을 더합니다.
once_blocked_then_working_keeps_line() {
  local n=once_blocked_then_working_keeps_line a; once_start $n
  printf 's1\t\n' > "$WS/active.tsv"; echo blocked > "$WD/status.s1"
  a="$(nstage $n a)"; once_run "$a"; has "$n" "$a/lines" "STREAM s1 blocked"
  echo working > "$WD/status.s1"; once_run "$a"; has "$n" "$a/lines" "STREAM s1 blocked"; count_is "$n" "$a/lines" "STREAM s1" 1
  echo idle > "$WD/status.s1"; once_run "$a"; has "$n" "$a/lines" "STREAM s1 idle"; count_is "$n" "$a/lines" "STREAM s1" 2
}
# 대기 사유가 사라지면 QUEUE 줄을 다시 더합니다. 큐 조회가 실패하면 종료 코드 4, 실패 줄은 lines 에 남고 생존 표시는 없습니다.
once_queue_reason_and_fail() {
  local n=once_queue_reason_and_fail a; once_start $n
  printf '#!/bin/bash\ncat "%s"\n' "$T/$n.q" > "$T/$n.q.sh"; export RD_FR_DO_QUEUE_CMD="bash $T/$n.q.sh"
  a="$(nstage $n a)"
  printf 's1  요청됨  (대기 사유: 미커밋 변경)  -  → 정리\n' > "$T/$n.q"; once_run "$a"
  printf 's1  요청됨  -  → 호출 세션이 허가\n' > "$T/$n.q"; once_run "$a"
  count_is "$n" "$a/lines" "QUEUE s1" 2; has "$n" "$a/lines" "대기 사유: 미커밋 변경"
  export RD_FR_DO_QUEUE_CMD='echo "큐 깨짐" >&2; exit 3'; once_run "$a"
  same "$n" "큐 실패 rc" "$(cat "$a.rc")" 4; same "$n" "stdout 비어 있음" "$(cat "$a.stdout")" ""
  has "$n" "$a/lines" "QUEUE 조회 실패 (rc=3): 큐 깨짐"
  [ ! -e "$WR/.git/rd-workflow/publish-queue/WATCH" ] && P "$n (생존 표시 없음)" || F "$n" "생존 표시가 있음"
}
# 받은 묶음 폴더에 쓸 수 없으면 실패 코드로 끝나고 실제 기록은 바뀌지 않습니다.
once_unwritable_stage_fails() {
  local n=once_unwritable_stage_fails a; once_start $n; once_setup_all $n
  [ "$(id -u)" = 0 ] && { P "$n (root 라 쓰기 금지가 막지 못해 건너뜀)"; return; }
  a="$(nstage $n a)"; chmod a-w "$a"; once_run "$a"; chmod u+w "$a"
  [ "$(cat "$a.rc")" != 0 ] && P "$n (실패 코드 $(cat "$a.rc"))" || F "$n" "rc 0"
  real_untouched "$n" "$WS"
}

# --- close ----------------------------------------------------------------
# 줄 삭제는 문자열 비교입니다. awk 숫자 비교면 slug 1 을 닫을 때 01 줄도 지웁니다.
close_numeric_slug_string_compare() {
  local n=close_numeric_slug_string_compare; local r="$T/$n" o="$T/$n.out" a; mkrepo "$r"
  FAKE_DIR="$T/$n.fake"; mkdir -p "$FAKE_DIR"; export FAKE_DIR
  a="$r/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"; mkdir -p "${a%/*}"; printf '01\ta\n1\tb\n' > "$a"
  bash "$r/rd-workflow/scripts/fr_do/close.sh" 1 > "$o" 2>&1
  has "$n" "$o" "CLOSED 1"
  [ "$(cat "$a")" = "$(printf '01\ta')" ] && P "$n 01 줄만 남음" || F "$n" "active.tsv: $(tr '\t\n' '^|' < "$a")"
}
close_not_closed_keeps_row() {
  local n=close_not_closed_keeps_row; local r="$T/$n" o="$T/$n.out" rc; mkrepo "$r"; mkwt "$r" s1 "구현 중"
  FAKE_DIR="$T/$n.fake"; mkdir -p "$FAKE_DIR"; export FAKE_DIR
  mkdir -p "$r/rd-workflow-workspace/.lifecycle/fr-do"; printf 's1\ta;b\ns2\tc\n' > "$r/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"
  bash "$r/rd-workflow/scripts/fr_do/close.sh" s1 > "$o" 2>&1; rc=$?
  case "$(tail -1 "$o")" in "NOT-CLOSED s1 ("*) P "$n 마지막 줄";; *) F "$n" "마지막 줄: $(tail -1 "$o")";; esac
  [ "$rc" = 1 ] && P "$n rc=1" || F "$n" "rc=$rc"
  has "$n" "$r/rd-workflow-workspace/.lifecycle/fr-do/active.tsv" "s1"
}
close_closed_removes_row() {
  local n=close_closed_removes_row; local r="$T/$n" o="$T/$n.out" rc a; mkrepo "$r"
  FAKE_DIR="$T/$n.fake"; mkdir -p "$FAKE_DIR"; export FAKE_DIR
  a="$r/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"
  mkdir -p "${a%/*}/reports"; printf 's1\ta;b\ts1-fr\ns2\tc\n' > "$a"
  echo q > "${a%/*}/reports/s1-question.md"; echo c > "${a%/*}/reports/s1-closing.md"; echo o > "${a%/*}/reports/s2-closing.md"
  bash "$r/rd-workflow/scripts/fr_do/close.sh" s1 > "$o" 2>&1; rc=$?
  [ "$(tail -1 "$o")" = "CLOSED s1" ] && P "$n 마지막 줄" || F "$n" "마지막 줄: $(tail -1 "$o")"
  [ "$rc" = 0 ] && P "$n rc=0" || F "$n" "rc=$rc"
  [ "$(cat "$a")" = "$(printf 's2\tc')" ] && P "$n s2 줄만 남음" || F "$n" "active.tsv: $(tr '\t\n' '^|' < "$a")"
  # 보고 파일은 waves/closed/ 로 옮겨지고 다른 줄기 보고는 남습니다.
  [ ! -e "${a%/*}/reports/s1-question.md" ] && [ ! -e "${a%/*}/reports/s1-closing.md" ] && [ -f "${a%/*}/reports/s2-closing.md" ] \
    && P "$n s1 보고만 reports/ 에서 빠짐" || F "$n" "reports: $(ls "${a%/*}/reports" | tr '\n' ' ')"
  [ "$(cat "${a%/*}"/waves/closed/s1-*-closing.md 2>/dev/null)" = c ] && [ "$(cat "${a%/*}"/waves/closed/s1-*-question.md 2>/dev/null)" = q ] \
    && P "$n 보고 보관" || F "$n" "waves/closed: $(ls "${a%/*}/waves/closed" 2>&1 | tr '\n' ' ')"
}
# --stale 정리는 로컬 브랜치 fr/<slug> 가 다시 있으면(같은 slug 로 다시 띄움) 탭·목록을 건드리지 않습니다.
close_stale_branch_back_keeps_tab() {
  local n=close_stale_branch_back_keeps_tab; local r="$T/$n" o="$T/$n.out" rc a; mkrepo "$r"; git -C "$r" branch fr/s1
  FAKE_DIR="$T/$n.fake"; mkdir -p "$FAKE_DIR"; export FAKE_DIR; echo idle > "$FAKE_DIR/status.s1"
  a="$r/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"; mkdir -p "${a%/*}"; printf 's1\ta\n' > "$a"
  bash "$r/rd-workflow/scripts/fr_do/close.sh" s1 --stale > "$o" 2>&1; rc=$?
  has "$n" "$o" "NOT-CLOSED s1 (로컬 브랜치 fr/s1 가 다시 있음"; [ "$rc" = 1 ] && P "$n rc=1" || F "$n" "rc=$rc"
  [ ! -e "$FAKE_DIR/tab.log" ] && P "$n 탭 닫지 않음" || F "$n" "tab.log: $(cat "$FAKE_DIR/tab.log")"
  has "$n" "$a" "s1"
}
# --stale 확인은 git pull 뒤에 합니다. pull 이 시작될 때 브랜치가 없고 pull 중(post-merge)에 생기면 탭을 닫지 않습니다.
close_stale_branch_back_during_pull() {
  local n=close_stale_branch_back_during_pull; local r="$T/$n" o="$T/$n.out" a; mkrepo "$r"
  git clone -q --bare "$r" "$r.git"; git -C "$r" remote add origin "$r.git"; git -C "$r" fetch -q origin; git -C "$r" branch -q -u origin/main main
  git clone -q "$r.git" "$r.up"; git -C "$r.up" -c user.name=t -c user.email=t@t commit -q --allow-empty -m up; git -C "$r.up" push -q origin HEAD:main
  printf '#!/bin/sh\ngit branch fr/s1\n' > "$r/.git/hooks/post-merge"; chmod +x "$r/.git/hooks/post-merge"
  FAKE_DIR="$T/$n.fake"; mkdir -p "$FAKE_DIR"; export FAKE_DIR; echo idle > "$FAKE_DIR/status.s1"
  a="$r/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"; mkdir -p "${a%/*}"; printf 's1\ta\n' > "$a"
  bash "$r/rd-workflow/scripts/fr_do/close.sh" s1 --stale > "$o" 2>&1
  has "$n" "$o" "NOT-CLOSED s1 (로컬 브랜치 fr/s1 가 다시 있음"
  [ ! -e "$FAKE_DIR/tab.log" ] && P "$n 탭 닫지 않음" || F "$n" "tab.log: $(cat "$FAKE_DIR/tab.log")"
  has "$n" "$a" "s1"
}
# --stale 은 탭을 닫지 않습니다. 에이전트 이름으로 찾은 탭이 다른 줄기(다른 체크아웃 포함)의 것일 수 있습니다.
close_stale_never_closes_tab() {
  local n=close_stale_never_closes_tab; local r="$T/$n" o="$T/$n.out" a; mkrepo "$r"
  FAKE_DIR="$T/$n.fake"; mkdir -p "$FAKE_DIR"; export FAKE_DIR; echo working > "$FAKE_DIR/status.s1"
  a="$r/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"; mkdir -p "${a%/*}"; printf 's1\ta\n' > "$a"
  bash "$r/rd-workflow/scripts/fr_do/close.sh" s1 --stale > "$o" 2>&1
  has "$n" "$o" "탭 건드리지 않음: s1"; has "$n" "$o" "CLOSED s1"
  [ ! -e "$FAKE_DIR/tab.log" ] && P "$n 탭 닫지 않음" || F "$n" "tab.log: $(cat "$FAKE_DIR/tab.log")"
  [ ! -e "$FAKE_DIR/calls" ] && [ ! -e "$FAKE_DIR/wait.log" ] && P "$n 세션을 조회·대기하지 않음" \
    || F "$n" "agent get $(grep -c . "$FAKE_DIR/calls" 2>/dev/null || echo 0)회, wait.log: $(cat "$FAKE_DIR/wait.log" 2>/dev/null)"
}
# close.sh 는 실제 rd 를 거쳐 목록 정리에 --close-tab-only <slug> 를 넘깁니다(그 줄기 탭만 닫음). 목록 정리만 인자를 남기는 대역입니다.
close_passes_tab_only_through_rd() {
  local n=close_passes_tab_only_through_rd; local r="$T/$n" o="$T/$n.out"; mkrepo "$r"
  FAKE_DIR="$T/$n.fake"; mkdir -p "$FAKE_DIR"; export FAKE_DIR
  printf '#!/bin/bash\nprintf "%%s\\n" "$*" > "%s/tl.args"\n' "$FAKE_DIR" > "$r/rd-workflow/scripts/lifecycle/tasks_list.sh"
  # 실제 rd 는 task-state 를 CURRENT_TASK.md 의 Status 로 만들므로 유효한 Status 를 둡니다.
  printf '# Current Task\n\n## Short Title\n-\n\n## Status\n대기 중\n' > "$r/CURRENT_TASK.md"
  mkdir -p "$r/rd-workflow-workspace/.lifecycle/fr-do"; printf 's1\ta\n' > "$r/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"
  bash "$r/rd-workflow/scripts/fr_do/close.sh" s1 > "$o" 2>&1
  [ "$(cat "$FAKE_DIR/tl.args" 2>/dev/null)" = "--close-tab-only s1" ] && P "$n 목록 정리 인자" || F "$n" "tasks_list 인자: $(cat "$FAKE_DIR/tl.args" 2>/dev/null) / 출력: $(tr '\n' '|' < "$o")"
  # 낡은 줄 정리(--stale)도 같은 인자를 넘깁니다.
  rm -f "$FAKE_DIR/tl.args"; printf 's1\ta\n' > "$r/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"
  bash "$r/rd-workflow/scripts/fr_do/close.sh" s1 --stale > "$o" 2>&1
  [ "$(cat "$FAKE_DIR/tl.args" 2>/dev/null)" = "--close-tab-only s1" ] && P "$n 낡은 줄 정리 인자" || F "$n" "--stale 의 tasks_list 인자: $(cat "$FAKE_DIR/tl.args" 2>/dev/null) / 출력: $(tr '\n' '|' < "$o")"
}
# rd task list 의 정리·보류·탭 닫음 줄은 close.sh 출력으로 넘어가고 무관한 줄은 걸러집니다. rd 는 대역입니다.
close_passes_task_list_tab_note() {
  local n=close_passes_task_list_tab_note; local r="$T/$n" o="$T/$n.out"; mkrepo "$r"
  FAKE_DIR="$T/$n.fake"; mkdir -p "$FAKE_DIR"; export FAKE_DIR
  printf '#!/bin/bash\necho "탭 닫음: other"\necho "무관한 줄"\n' > "$r/rd-workflow/scripts/rd"
  mkdir -p "$r/rd-workflow-workspace/.lifecycle/fr-do"; printf 's1\ta\n' > "$r/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"
  bash "$r/rd-workflow/scripts/fr_do/close.sh" s1 --stale > "$o" 2>&1
  has "$n" "$o" "탭 닫음: other"; grep -qF "무관한 줄" "$o" && F "$n" "무관한 줄이 넘어옴" || P "$n 무관한 줄 거름"
}

# close.sh 는 탭을 직접 닫지 않고 rd task list --close-tab-only <slug> 의 지연 정리에 맡깁니다. rd 대역은 받은 인자와 그때 wait.log 줄 수를
#   rd.log 에 남기고, 인자가 `task list --close-tab-only <slug>` 일 때만 로컬 fr/<slug> 브랜치를 지우고 「탭 닫음: <slug>」 를 냅니다(목록 정리 흉내).
mk_rd_stub() { # $1 저장소
  cat > "$1/rd-workflow/scripts/rd" <<RDEOF
#!/bin/bash
w=0; [ -f "\$FAKE_DIR/wait.log" ] && w=\$(grep -c '' "\$FAKE_DIR/wait.log")
echo "\$* waited=\$w" >> "\$FAKE_DIR/rd.log"
if [ \$# -eq 4 ] && [ "\$1 \$2 \$3" = "task list --close-tab-only" ]; then
  git branch -D -q "fr/\$4" && echo "탭 닫음: \$4"
fi
RDEOF
}
close_case() { # $1 케이스 이름 $2 slug $3 agent get 상태 — 브랜치 fr/<slug>·감시 줄·rd 대역을 둔 저장소를 만듭니다(r, o, FAKE_DIR)
  r="$T/$1" o="$T/$1.out"; mkrepo "$r"; git -C "$r" branch "fr/$2"; mk_rd_stub "$r"
  FAKE_DIR="$T/$1.fake"; mkdir -p "$FAKE_DIR"; export FAKE_DIR; echo "$3" > "$FAKE_DIR/status.$(echo "$2" | cut -c1-32 | sed 's/-$//')"
  mkdir -p "$r/rd-workflow-workspace/.lifecycle/fr-do"; printf '%s\ta\n' "$2" > "$r/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"
}
close_closed_tail() { # $1 케이스 이름 $2 slug — 목록 정리가 대상 브랜치를 지워 CLOSED 로 끝났는지
  git -C "$r" show-ref --verify --quiet "refs/heads/fr/$2" && F "$1" "브랜치 fr/$2 가 남음" || P "$1 브랜치 정리"
  [ "$(tail -1 "$o")" = "CLOSED $2" ] && P "$1 마지막 줄" || F "$1" "마지막 줄: $(tail -1 "$o")"
  [ ! -e "$FAKE_DIR/tab.log" ] && P "$1 탭을 직접 닫지 않음" || F "$1" "tab.log: $(cat "$FAKE_DIR/tab.log")"
}
# 작업 중인 줄기는 잘린 이름으로 agent wait 한 번 기다린 뒤 목록 정리를 부르고, 목록 정리의 「탭 닫음」 줄이 넘어옵니다.
close_waits_then_lists() {
  local n=close_waits_then_lists r o; close_case $n "$LONG" working
  bash "$r/rd-workflow/scripts/fr_do/close.sh" "$LONG" > "$o" 2>&1
  has "$n" "$o" "세션을 기다림: $LONG — 세션이 작업 중 (최대 60초)"
  [ "$(cat "$FAKE_DIR/wait.log" 2>/dev/null)" = "agent wait $LONG_AGENT --until idle --until done --until blocked --timeout 60000" ] \
    && P "$n 대기 인자" || F "$n" "wait.log: $(cat "$FAKE_DIR/wait.log" 2>/dev/null)"
  [ "$(cat "$FAKE_DIR/rd.log" 2>/dev/null)" = "task list --close-tab-only $LONG waited=1" ] && P "$n 대기 뒤 목록 정리" || F "$n" "rd.log: $(cat "$FAKE_DIR/rd.log" 2>/dev/null)"
  has "$n" "$o" "탭 닫음: $LONG"
  grep -qF "더 기다리지 않음" "$o" && F "$n" "상한 줄이 나옴" || P "$n 상한 줄 없음"
  close_closed_tail $n "$LONG"
}
# 기다림이 상한으로 끝나도 목록 정리를 부르고, 안내는 결과를 단정하지 않으며 목록 정리의 결과 줄이 그 뒤에 나옵니다.
close_wait_timeout() {
  local n=close_wait_timeout r o a b; close_case $n s1 working; echo 1 > "$FAKE_DIR/wait.rc"
  RD_FR_DO_CLOSE_WAIT=5 bash "$r/rd-workflow/scripts/fr_do/close.sh" s1 > "$o" 2>&1
  has "$n" "$FAKE_DIR/wait.log" "--timeout 5000"
  a="$(grep -nxF "세션을 더 기다리지 않음: s1 — herdr agent wait 종료 코드 1 (최대 5초)" "$o" | cut -d: -f1)"
  b="$(grep -nxF "탭 닫음: s1" "$o" | cut -d: -f1)"
  [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] && P "$n 상한 줄 뒤 탭 닫음" || F "$n" "출력: $(tr '\n' '|' < "$o")"
  [ "$(cat "$FAKE_DIR/rd.log" 2>/dev/null)" = "task list --close-tab-only s1 waited=1" ] && P "$n 목록 정리 1번" || F "$n" "rd.log: $(cat "$FAKE_DIR/rd.log" 2>/dev/null)"
  close_closed_tail $n s1
}
# 작업 중이 아니면(입력 대기·승인·질문 창) 기다리지 않습니다.
close_no_wait_when_idle() {
  local st n r o
  for st in idle blocked; do
    n=close_no_wait_when_idle_$st; close_case $n s1 "$st"
    bash "$r/rd-workflow/scripts/fr_do/close.sh" s1 > "$o" 2>&1
    [ ! -e "$FAKE_DIR/wait.log" ] && ! grep -qF "세션을 기다" "$o" && P "$n 기다리지 않음" || F "$n" "출력: $(tr '\n' '|' < "$o") wait.log: $(cat "$FAKE_DIR/wait.log" 2>/dev/null)"
    [ "$(cat "$FAKE_DIR/rd.log" 2>/dev/null)" = "task list --close-tab-only s1 waited=0" ] && P "$n 목록 정리" || F "$n" "rd.log: $(cat "$FAKE_DIR/rd.log" 2>/dev/null)"
    close_closed_tail $n s1
  done
}
# 상한 0 이면 작업 중이어도 기다리지 않고 그 사실을 알린 뒤 목록 정리를 부릅니다.
close_wait_zero() {
  local n=close_wait_zero r o; close_case $n s1 working
  RD_FR_DO_CLOSE_WAIT=0 bash "$r/rd-workflow/scripts/fr_do/close.sh" s1 > "$o" 2>&1
  grep -qxF "세션을 기다리지 않음: s1 — 세션이 작업 중 (RD_FR_DO_CLOSE_WAIT=0)" "$o" && P "$n 안내" || F "$n" "출력: $(tr '\n' '|' < "$o")"
  [ ! -e "$FAKE_DIR/wait.log" ] && P "$n 대기 호출 없음" || F "$n" "wait.log: $(cat "$FAKE_DIR/wait.log")"
  [ "$(cat "$FAKE_DIR/rd.log" 2>/dev/null)" = "task list --close-tab-only s1 waited=0" ] && P "$n 목록 정리" || F "$n" "rd.log: $(cat "$FAKE_DIR/rd.log" 2>/dev/null)"
  close_closed_tail $n s1
}

# --- handoff --------------------------------------------------------------
handoff_generate_paths() {
  local n=handoff_generate_paths; local r="$T/$n" o="$T/$n.out" st h
  mkrepo "$r"; : > "$r/rd-workflow-workspace/backlog/items/2026-11-08-s1-fr.md"
  cat > "$T/$n.json" <<JSON
{"wave":"w1","why":"시험입니다.","streams":[{"slug":"s1","title":"t","frs":["2026-11-08-s1-fr"],
 "owns":"a, b","owns_paths":["a.txt","b/"],"notes":"- n"}]}
JSON
  python3 "$r/rd-workflow/scripts/fr_do/handoff.py" "$T/$n.json" > "$o" 2>&1 || { F "$n" "handoff.py 실패: $(cat "$o")"; return; }
  st="$(bash -c "source '$r/rd-workflow/scripts/fr_do/_state.sh'; fr_do_state_dir")"
  h="$st/waves/w1/handoff-s1.md"
  [ -f "$h" ] || { F "$n" "인계 파일 없음: $h"; return; }
  has "$n" "$h" "## 발행 방법"; has "$n" "$h" "## 실행 규칙"
  has "$n" "$h" "$st/reports/<slug>-question.md"; has "$n" "$h" "$st/reports/<slug>-closing.md"
  grep -qF '{REPORTS}' "$h" && F "$n" "{REPORTS} 치환자가 남음" || P "$n 치환자 없음"
  # 인계 파일 첫 줄 모양이 바뀌면 세션 인계 문구의 `작업: <제목>` 줄이 조용히 빠집니다.
  [ "$(bash -c "source '$r/rd-workflow/scripts/lifecycle/session_launch.sh'; _session_handoff_title '$h'")" = t ] \
    && P "$n 인계 문구가 제목을 읽음" || F "$n" "인계 파일 제목을 읽지 못함: $(head -1 "$h")"
  # 기동 문구는 인계 파일의 절을 이름으로 가리킵니다. 그 이름의 절이 없으면 줄기가 작업 범위를 짐작합니다.
  local sec
  sec="$(bash -c "source '$r/rd-workflow/scripts/lifecycle/session_launch.sh'; session_handoff_text s1 REQUEST.md '$r' '$h'" | sed -n "s/^확정 결정: .*그 파일의 '\\(.*\\)' 밖의 행동은.*/\\1/p")"
  [ -n "$sec" ] && grep -qxF "## $sec" "$h" && P "$n 기동 문구가 가리키는 절이 있음" || F "$n" "기동 문구가 가리키는 절 없음: '${sec}'"
}

handoff_design_qa() {
  # 설계 문답을 고른 회차만 인계 파일에 그 절이 붙어야 합니다. 빠지면 줄기가 설계 질문을 스스로 정합니다.
  # 「사용자에게 직접 묻는 질문」 절은 회차와 상관없이 붙어야 합니다. 빠지면 줄기가 사용자 판단 질문을 표시 없이 호출 세션에 보내거나 대화 글로만 묻습니다.
  local n=handoff_design_qa; local r="$T/$n" o="$T/$n.out" st
  mkrepo "$r"; : > "$r/rd-workflow-workspace/backlog/items/2026-11-08-s1-fr.md"
  for q in on off; do
    if [ "$q" = on ]; then dq=',"design_qa":true'; else dq=''; fi
    printf '{"wave":"%s","why":"x","streams":[{"slug":"s1","title":"t","frs":["2026-11-08-s1-fr"],"owns":"a","notes":"- n"}]%s}\n' "w-$q" "$dq" > "$T/$n.$q.json"
    python3 "$r/rd-workflow/scripts/fr_do/handoff.py" "$T/$n.$q.json" > "$o" 2>&1 || { F "$n" "handoff.py 실패($q): $(cat "$o")"; return; }
  done
  st="$(bash -c "source '$r/rd-workflow/scripts/fr_do/_state.sh'; fr_do_state_dir")"
  has "$n" "$st/waves/w-on/handoff-s1.md" "## 설계 문답"
  has "$n" "$st/waves/w-on/handoff-s1.md" "설계 질문을 이 탭에서 사용자에게 직접 묻고 답을 기다립니다"
  has "$n" "$st/waves/w-on/handoff-s1.md" "설계·스펙 승인을 기다리지 말라는 다른 규칙보다 이 절이 우선합니다"
  has "$n" "$st/waves/w-on/handoff-s1.md" "앞 결정에 달린 결정은 앞 질문의 답을 받은 뒤에 묻습니다"
  has "$n" "$st/waves/w-on/handoff-s1.md" "질문마다 추천 답과 그 이유를 붙입니다"
  for q in on off; do
    has "$n" "$st/waves/w-$q/handoff-s1.md" "## 사용자에게 직접 묻는 질문"
    has "$n" "$st/waves/w-$q/handoff-s1.md" "$st/reports/s1-question.md"
    has "$n" "$st/waves/w-$q/handoff-s1.md" "첫 줄은 「사용자 직접 답변 — 호출 세션은 답하지 않음」"
    has "$n" "$st/waves/w-$q/handoff-s1.md" "첫 줄을 「사용자 직접 답변 — 답변 완료」 으로 바꾸고"
    # 빠지면 줄기가 답 없이 닫힌 선택 창을 「쓸 수 없음」 으로 읽고 대화 글로 바꿔 물어, 탭이 blocked 가 아니라 done 으로 보입니다.
    has "$n" "$st/waves/w-$q/handoff-s1.md" "선택 창이 답 없이 닫히면 대화 글로 바꾸지 않고 같은 질문으로 선택 창을 다시 띄웁니다. 답을 받을 때까지 되풀이합니다."
    has "$n" "$st/waves/w-$q/handoff-s1.md" "해결에 원격 변경(원격 브랜치 강제 push·삭제)이 필요한 발행 충돌, 훅·권한 설정이 막아 사용자가 직접 실행해야 하는 명령의 부탁"
    has "$n" "$st/waves/w-$q/handoff-s1.md" "호출 세션이 사용자 없이 정할 수 있는 질문(다른 줄기 소유 파일 수정, 원격 변경 없이 풀리는 발행 충돌, 되돌리기 쉬운 선택)"
  done
  grep -qF "## 설계 문답" "$st/waves/w-off/handoff-s1.md" && F "$n" "design_qa 없는 회차에 설계 문답 절이 붙음" || P "$n 미선택 회차에는 절 없음"
}

handoff_impl_relaunch() {
  # impl_model 이 model 과 다른 줄기만 전환 절과 표시 줄을 받아야 합니다. 빠지면 fable 줄기가 구현까지 fable 로 돌고,
  # 같은 모델·칸 없는 줄기에 붙으면 설계를 마친 줄기가 이유 없이 멈춥니다. 표시 줄의 꼴은 relaunch.sh 가 읽는 약속입니다.
  local n=handoff_impl_relaunch; local r="$T/$n" o="$T/$n.out" st rc q ex
  mkrepo "$r"; : > "$r/rd-workflow-workspace/backlog/items/2026-11-08-s1-fr.md"
  for q in on same none; do
    case "$q" in
      on) ex=',"model":"fable","effort":"xhigh","impl_model":"opus"' ;;
      same) ex=',"model":"opus","impl_model":"opus"' ;;
      none) ex=',"model":"fable"' ;;
    esac
    printf '{"wave":"w-%s","why":"x","streams":[{"slug":"s1","title":"t","frs":["2026-11-08-s1-fr"],"owns":"a","notes":"- n"%s}]}\n' "$q" "$ex" > "$T/$n.$q.json"
    python3 "$r/rd-workflow/scripts/fr_do/handoff.py" "$T/$n.$q.json" > "$o" 2>&1 || { F "$n" "handoff.py 실패($q): $(cat "$o")"; return; }
  done
  st="$(bash -c "source '$r/rd-workflow/scripts/fr_do/_state.sh'; fr_do_state_dir")"
  has "$n" "$st/waves/w-on/handoff-s1.md" '## 설계 뒤 구현 세션 전환 (구현은 `opus` 새 세션)'
  grep -qxF '<!-- rd-relaunch: model=opus effort=xhigh -->' "$st/waves/w-on/handoff-s1.md" \
    && P "$n 표시 줄 한 줄" || F "$n" "표시 줄 없음: $(grep -F rd-relaunch "$st/waves/w-on/handoff-s1.md")"
  has "$n" "$st/waves/w-on/handoff-s1.md" "$st/reports/s1-relaunch.md"
  for q in same none; do
    grep -qF "rd-relaunch" "$st/waves/w-$q/handoff-s1.md" && F "$n" "$q 회차에 전환 절이 붙음" || P "$n $q 회차에는 전환 절 없음"
  done
  printf '{"wave":"w-bad","why":"x","streams":[{"slug":"s1","title":"t","frs":["2026-11-08-s1-fr"],"owns":"a","notes":"- n","impl_model":"opuz"}]}\n' > "$T/$n.bad.json"
  python3 "$r/rd-workflow/scripts/fr_do/handoff.py" "$T/$n.bad.json" --launch > "$o" 2>&1; rc=$?
  [ "$rc" = 2 ] && P "$n 잘못된 impl_model rc=2" || F "$n" "rc=$rc (기대 2) — $(cat "$o")"
  has "$n" "$o" "s1: impl_model 'opuz'"
  [ -e "$st/waves/w-bad" ] && F "$n" "잘못된 값인데 wave 를 만듦" || P "$n 잘못된 값이면 wave 를 만들지 않음"
}

report_reask_rule() {
  # 옛 인계로 띄운 줄기에는 handoff.py 가 만든 규칙이 없어, 호출 세션이 do.md 「감시 이벤트 처리」 REPORT 행의 절차 문장을 보냅니다.
  # 그 문장에서 다시 띄우기 규칙이 빠지거나 대화 글 예외에 닫힘이 다시 들어가면 그 줄기의 질문이 done 으로 끝납니다.
  local n=report_reask_rule; local o="$T/$n.row"
  grep -F '| `REPORT …/<s>-question.md` |' "$SRC/../claude_skills/fr/do.md" > "$o" || { F "$n" "do.md 의 REPORT 행을 찾지 못함: $SRC/../claude_skills/fr/do.md"; return; }
  has "$n" "$o" "선택 창이 답 없이 닫히면 대화 글로 바꾸지 않고 같은 질문으로 다시 띄움"
  has "$n" "$o" "도구가 없거나 사용자가 창을 거부하면 결정값을 적은 대화 글"
}

handoff_bad_slug_rejected() {
  local n=handoff_bad_slug_rejected; local r="$T/$n" o="$T/$n.out" rc
  mkrepo "$r"
  echo '{"wave":"w1","why":"x","streams":[{"slug":"../x","title":"t","frs":[],"owns":"a","notes":"-"}]}' > "$T/$n.json"
  python3 "$r/rd-workflow/scripts/fr_do/handoff.py" "$T/$n.json" > "$o" 2>&1; rc=$?
  [ "$rc" = 2 ] && P "$n rc=2" || F "$n" "rc=$rc (기대 2) — $(cat "$o")"
  [ -e "$r/rd-workflow-workspace/.lifecycle/x" ] && F "$n" "경로 이탈 산출물 생성" || P "$n 이탈 산출물 없음"
}

fake_promote() { # $1 저장소 — 받은 RD_SESSION_* 를 promote 의 적용 줄 형식으로 냅니다
  cat > "$1/rd-workflow/scripts/lifecycle/promote.sh" <<'FAKE'
#!/bin/bash
echo "promote: 다음 기동에 사용할 모델 — ${RD_SESSION_MODEL-없음} · effort — ${RD_SESSION_EFFORT-없음}"
echo "promote: 세션 기동 결과 — ok (가짜)"
FAKE
}

handoff_launch_session_env() {
  # 줄기 항목의 model·effort 가 그 줄기 promote 에만 가야 합니다. 새면 칸이 빈 줄기도 남의 값으로 뜹니다.
  local n=handoff_launch_session_env; local r="$T/$n" o="$T/$n.out"
  mkrepo "$r"; fake_promote "$r"
  : > "$r/rd-workflow-workspace/backlog/items/2026-11-08-s1-fr.md"; : > "$r/rd-workflow-workspace/backlog/items/2026-11-08-s2-fr.md"
  cat > "$T/$n.json" <<JSON
{"wave":"w1","why":"x","streams":[
 {"slug":"s1","title":"t","frs":["2026-11-08-s1-fr"],"owns":"a","notes":"- n","model":"opus","effort":"xhigh"},
 {"slug":"s2","title":"t","frs":["2026-11-08-s2-fr"],"owns":"b","notes":"- n"}]}
JSON
  (unset RD_SESSION_MODEL RD_SESSION_EFFORT; python3 "$r/rd-workflow/scripts/fr_do/handoff.py" "$T/$n.json" --launch) > "$o" 2>&1 \
    || { F "$n" "handoff.py 실패: $(cat "$o")"; return; }
  has "$n" "$o" "s1: 다음 기동에 사용할 모델 — opus · effort — xhigh"
  has "$n" "$o" "s2: 다음 기동에 사용할 모델 — 없음 · effort — 없음"
}

handoff_bad_session_value_rejected() {
  # 값 하나가 틀리면 어느 줄기도 띄우지 않아야 합니다. 일부만 뜨면 회차가 반쯤 시작된 채 남습니다.
  local n=handoff_bad_session_value_rejected; local r="$T/$n" o="$T/$n.out" rc st
  mkrepo "$r"; fake_promote "$r"
  : > "$r/rd-workflow-workspace/backlog/items/2026-11-08-s1-fr.md"
  cat > "$T/$n.json" <<JSON
{"wave":"w1","why":"x","streams":[
 {"slug":"s1","title":"t","frs":["2026-11-08-s1-fr"],"owns":"a","notes":"- n","model":"opuz","effort":"high"},
 {"slug":"s2","title":"t","frs":["2026-11-08-s1-fr"],"owns":"b","notes":"- n","model":"opus","effort":"huge"}]}
JSON
  python3 "$r/rd-workflow/scripts/fr_do/handoff.py" "$T/$n.json" --launch > "$o" 2>&1; rc=$?
  [ "$rc" = 2 ] && P "$n rc=2" || F "$n" "rc=$rc (기대 2) — $(cat "$o")"
  has "$n" "$o" "s1: model 'opuz'"
  has "$n" "$o" "s2: effort 'huge'"
  grep -qF "s1: effort" "$o" && F "$n" "올바른 effort 를 거부함" || P "$n 올바른 값은 거부하지 않음"
  st="$(bash -c "source '$r/rd-workflow/scripts/fr_do/_state.sh'; fr_do_state_dir")"
  [ -e "$st/waves/w1/promote.log" ] && F "$n" "promote 를 불렀음" || P "$n promote 부르지 않음"
}

handoff_wave_reserved() {
  # 이미 있는 wave 는 거부해야 합니다. 겹치면 두 /fr do 호출의 회차 값이 한 회차로 섞입니다.
  local n=handoff_wave_reserved; local r="$T/$n" o="$T/$n.out" rc
  mkrepo "$r"; : > "$r/rd-workflow-workspace/backlog/items/2026-11-08-s1-fr.md"
  echo '{"wave":"w1","why":"x","streams":[{"slug":"s1","title":"t","frs":["2026-11-08-s1-fr"],"owns":"a","notes":"- n"}]}' > "$T/$n.json"
  python3 "$r/rd-workflow/scripts/fr_do/handoff.py" "$T/$n.json" > "$o" 2>&1 || { F "$n" "첫 실행 실패: $(cat "$o")"; return; }
  python3 "$r/rd-workflow/scripts/fr_do/handoff.py" "$T/$n.json" > "$o" 2>&1; rc=$?
  [ "$rc" = 2 ] && P "$n 두 번째 rc=2" || F "$n" "rc=$rc (기대 2) — $(cat "$o")"
  has "$n" "$o" "wave 가 이미 있습니다"
}

handoff_launch_verdict() {
  local n=handoff_launch_verdict r
  r="$(cd "$SRC/fr_do" && python3 -I -B -c '
import importlib.util,sys
sp=importlib.util.spec_from_file_location("h","handoff.py"); m=importlib.util.module_from_spec(sp); sp.loader.exec_module(m)
v=m.launch_verdict
print(v(0,["promote: 세션 기동 결과 — failed (x)"])[1], v(0,["promote: 세션 기동 결과 — ok (x)"])[1],
      v(0,["promote: 기동 결과를 기록할 락을 얻지 못했습니다 — launching 상태로 남습니다.","promote: 세션 기동 성공 / 상태 기록 미완료 — x"]),
      v(1,["promote: 세션 기동 결과 — ok (x)"])[1])
' 2>&1)"
  case "$r" in
    "False True ('promote: 세션 기동 성공 / 상태 기록 미완료 — x', True) False") P "$n failed 미등록·ok 등록·기록 미완료 요약·rc≠0 미등록" ;;
    *) F "$n" "$r" ;;
  esac
}

handoff_launch_dup_lines() {
  # promote 가 내는 멈춤·경고·착수 표시 줄이 줄기 줄 뒤에 그대로 보여야 합니다. 사용자는 이 출력으로 원격 표시 상태를 봅니다.
  local n=handoff_launch_dup_lines; local r="$T/$n" o="$T/$n.out" i
  mkrepo "$r"
  cat > "$r/rd-workflow/scripts/lifecycle/promote.sh" <<'FAKE'
#!/bin/bash
case "$2" in
s1) echo "promote: 중복 착수 — 's1' 를 시작하지 않았습니다 (상태 변경 없음)."; echo "  - 다른 clone 이 착수했습니다: 원격 fr/s1"; echo "  되돌리기: x"; exit 1 ;;
s2) echo "promote: 중복 확인 경고 — 착수 표시를 원격에 올리지 못했습니다(net)."; echo "promote: 세션 기동 결과 — ok (가짜)" ;;
s3) echo "promote: 착수 표시 — origin 의 fr/s3 에 착수 커밋(abc1234)을 올렸습니다."; echo "promote: 세션 기동 결과 — ok (가짜)" ;;
s4) echo "promote: 착수 표시 — origin 의 fr/s4 에 이미 이 작업의 착수 표시가 있습니다(abc1234)."; echo "promote: 세션 기동 결과 — ok (가짜)" ;;
s5) echo "promote: 다른 작업이 색인을 쓰는 중입니다 — 잠시 후 다시 시도하세요." >&2; exit 1 ;;
s6) echo "promote: 착수 표시 — origin 의 fr/s6 에 착수 커밋(abc1234)을 올렸습니다."; exit 4 ;;
s7) echo "promote: 중복 확인 경고 — 같은 작업의 다른 흔적이 있습니다(이어 가기라 계속합니다):"; echo "  - 다른 clone 이 착수했습니다: 원격 fr/s7-other"; echo "promote: 중복 착수 — 다른 clone 이 같은 이름(fr/s7)으로 먼저 착수 표시를 올렸습니다. 세션을 띄우지 않았습니다."; echo "  되돌리기: y"; exit 1 ;;
esac
FAKE
  for i in 1 2 3 4 5 6 7; do : > "$r/rd-workflow-workspace/backlog/items/2026-11-08-s$i-fr.md"; done
  cat > "$T/$n.json" <<JSON
{"wave":"w1","why":"x","streams":[
 {"slug":"s1","title":"t","frs":["2026-11-08-s1-fr"],"owns":"a","notes":"- n"},
 {"slug":"s2","title":"t","frs":["2026-11-08-s2-fr"],"owns":"b","notes":"- n"},
 {"slug":"s3","title":"t","frs":["2026-11-08-s3-fr"],"owns":"c","notes":"- n"},
 {"slug":"s4","title":"t","frs":["2026-11-08-s4-fr"],"owns":"d","notes":"- n"},
 {"slug":"s5","title":"t","frs":["2026-11-08-s5-fr"],"owns":"e","notes":"- n"},
 {"slug":"s6","title":"t","frs":["2026-11-08-s6-fr"],"owns":"f","notes":"- n"},
 {"slug":"s7","title":"t","frs":["2026-11-08-s7-fr"],"owns":"g","notes":"- n"}]}
JSON
  python3 "$r/rd-workflow/scripts/fr_do/handoff.py" "$T/$n.json" --launch > "$o" 2>&1 || { F "$n" "handoff.py 실패: $(cat "$o")"; return; }
  has "$n" "$o" "s1: promote rc=1 promote: 중복 착수"
  has "$n" "$o" "s1:   - 다른 clone 이 착수했습니다: 원격 fr/s1"
  has "$n" "$o" "s1:   되돌리기: x"
  grep -F "s1:" "$o" | grep -qF "기동 결과 줄 없음" && F "$n" "s1 은 머리 줄이 있는데 「기동 결과 줄 없음」 이 나옴" || P "$n s1 에 기동 결과 줄 없음 문구 없음"
  has "$n" "$o" "s2: promote rc=0 promote: 세션 기동 결과 — ok"
  has "$n" "$o" "s2: promote: 중복 확인 경고 — 착수 표시를 원격에 올리지 못했습니다(net)."
  has "$n" "$o" "s3: promote: 착수 표시 — origin 의 fr/s3"
  has "$n" "$o" "s4: promote: 착수 표시 — origin 의 fr/s4 에 이미"
  has "$n" "$o" "s5: 착수 표시 상태 — 착수 실패(promote rc=1"
  has "$n" "$o" "s1: 착수 표시 상태 — 멈춤"
  has "$n" "$o" "s3: 착수 표시 상태 — 올림"
  has "$n" "$o" "s4: 착수 표시 상태 — 이미 있음"
  # rc≠0 이고 기동 줄이 없을 때 착수 표시 성공 줄은 요약 자리에 오르지 않고 「log 확인」 힌트가 남는다.
  has "$n" "$o" "s6: promote rc=4 (기동 결과 줄 없음 —"
  has "$n" "$o" "s6: promote: 착수 표시 — origin 의 fr/s6"
  # 확인 경고가 멈춤 머리 줄보다 먼저 나와도 멈춤 줄이 요약에 오르고, 경고·되돌리기 안내가 함께 보여야 합니다.
  has "$n" "$o" "s7: promote rc=1 promote: 중복 착수 — 다른 clone 이 같은 이름(fr/s7)"
  has "$n" "$o" "s7:   되돌리기: y"
  has "$n" "$o" "s7: promote: 중복 확인 경고 — 같은 작업의 다른 흔적"
  grep -F "s7:" "$o" | grep -qF "기동 결과 줄 없음" && F "$n" "s7 은 경고 뒤에 멈춤 머리 줄이 있는데 「기동 결과 줄 없음」 이 나옴" || P "$n s7 에 기동 결과 줄 없음 문구 없음"
}

handoff_claim_state() {
  local n=handoff_claim_state r
  r="$(cd "$SRC/fr_do" && python3 -I -B -c '
import importlib.util
sp=importlib.util.spec_from_file_location("h","handoff.py"); m=importlib.util.module_from_spec(sp); sp.loader.exec_module(m)
c=m.claim_state
print(c(1,["promote: 다른 작업이 색인을 쓰는 중입니다 — 잠시 후 다시 시도하세요."]))
print(c(0,["promote: 중복 확인 경고 — 같은 작업의 다른 흔적이 있습니다(이어 가기라 계속합니다):","  - x","promote: 착수 표시 — origin 의 fr/a 에 착수 커밋(abc)을 올렸습니다."]))
print(c(1,["promote: 중복 착수 — …","promote: 중복 확인 경고 — 원격 중복 확인을 하지 못했습니다(net)."]))
print(c(0,["promote: 중복 확인 경고 — 착수 표시를 원격에 올리지 못했습니다(net)."]))
print(c(0,["promote: 착수 표시 — origin 의 fr/a 에 이미 이 작업의 착수 표시가 있습니다(abc)."]))
print(c(0,[]))
' 2>&1)"
  local want='착수 실패(promote rc=1 — promote.log 확인)
올림
멈춤(다른 착수·발행 있음)
못 올림(net)
이미 있음
원격 없음(로컬 전용)'
  [ "$r" = "$want" ] && P "$n 여섯 갈래 상태" || F "$n" "$r"
}

handoff_active_row() {
  local n=handoff_active_row r
  r="$(cd "$SRC/fr_do" && python3 -I -B -c '
import importlib.util
sp=importlib.util.spec_from_file_location("h","handoff.py"); m=importlib.util.module_from_spec(sp); sp.loader.exec_module(m)
print(repr(m.active_row({"slug":"s1","owns_paths":["a.txt","b/"],"frs":["2026-11-08-x","2026-11-08-y"]})))
' 2>&1)"
  [ "$r" = "'s1\\ta.txt;b/\\t2026-11-08-x;2026-11-08-y\\n'" ] && P "$n slug·경로·FR stem 3칸" || F "$n" "$r"
}

# --- relaunch (설계 뒤 구현 세션 재기동) -------------------------------------
# 탭 닫기 판정이 읽는 화면 조각 — 경계는 색 코드 + `─`, 입력줄은 `❯` + U+00A0(test_session_launch.sh 의 탭 닫기 시험과 같은 꼴).
RL_RULE="$(printf '─%.0s' $(seq 1 40))"
RL_B=$'\e[0m\e[38;2;136;136;136m'"$RL_RULE"$'\e[0m'
RL_P="❯"$'\xc2\xa0'
relaunch_screen() { printf '%s\n' "응답 끝" "" "$RL_B" "$RL_P${3:-}" "$RL_B" "  상태 1" > "$1/screen.$2"; }  # <가짜 폴더> <pane> [입력창의 글]
# relaunch_tab <가짜 폴더> <slug> <탭> — 이름이 slug 이고 pane 하나인 탭, 그 탭의 입력 대기 에이전트(pane p<slug>), 닫으면 사라지는 세션
relaunch_tab() {
  printf '{"result":{"tab":{"label":"%s","tab_id":"%s","pane_count":1}}}\n' "$2" "$3" > "$1/tabget.$3"
  printf '{"result":{"agents":[{"pane_id":"p%s","tab_id":"%s","name":"%s","agent_status":"idle"}]}}\n' "$2" "$3" "$2" > "$1/list"
  echo idle > "$1/status.$2"; echo "$2" > "$1/closes.$3"
}
# relaunch_fake_promote <저장소> <요약 줄> — 불린 사실(인자·모델·effort)을 promote.called 에 남기고 요약 줄을 내는 가짜 promote
relaunch_fake_promote() {
  cat > "$1/rd-workflow/scripts/lifecycle/promote.sh" <<FAKEP
#!/bin/bash
echo "\$* model=\${RD_SESSION_MODEL-} effort=\${RD_SESSION_EFFORT-}" >> "$1/promote.called"
echo "promote: 다음 기동에 사용할 모델 — \${RD_SESSION_MODEL-} (출처: RD_SESSION_MODEL)"
echo "$2"
FAKEP
}
# relaunch_prep <저장소> <가짜 폴더> <작업 상태> — promote 없이 재기동 전제를 만듭니다(worktree·색인 행·감시 목록·보고·인계 표시 줄·탭)
relaunch_prep() {
  local r="$1" d="$2" wt="$1-wt-s1" st
  mkrepo "$r"; mkdir -p "$d"; mkwt "$r" s1 "$3"
  printf '<!-- rd-relaunch: model=opus effort=xhigh -->\n' > "$wt/rd-workflow-workspace/.lifecycle/handoff.md"
  (cd "$r" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert s1 fr-branch=fr/s1 worktree-path="$1" launch=ok launch-backend=herdr launch-tab=t-s1' _ "$wt")
  st="$r/rd-workflow-workspace/.lifecycle/fr-do"; mkdir -p "$st/reports"
  printf 's1\ta.txt\t\n' > "$st/active.tsv"; echo "전환 요청" > "$st/reports/s1-relaunch.md"
  relaunch_tab "$d" s1 t-s1; relaunch_screen "$d" ps1
  relaunch_fake_promote "$r" "promote: 세션 기동 결과 — ok (가짜)"
}
relaunch_run() {  # <저장소> <가짜 폴더> <출력 파일>
  (cd "$1" && env -u RD_CHILD_SESSION FAKE_DIR="$2" HERDR_ENV=1 RD_WATCHD_DISABLE=1 CLAUDE_CODE_SESSION_ID= bash rd-workflow/scripts/fr_do/relaunch.sh s1) > "$3" 2>&1
}
relaunch_archived() {  # <이름> <저장소> — 보고가 waves/closed/ 로 옮겨지고 reports/ 에 없음
  local st="$2/rd-workflow-workspace/.lifecycle/fr-do"
  if ls "$st"/waves/closed/s1-*-relaunch.md >/dev/null 2>&1 && [ ! -e "$st/reports/s1-relaunch.md" ]; then P "$1 보고 보관"; else F "$1" "보고 보관 안 됨: $(ls -R "$st" | tr '\n' ' ')"; fi
}

# 정상 재기동 — 실제 promote(기동 대역)로 띄운 설계 줄기를 구현 대기로 커밋한 뒤 재기동합니다. relaunch.sh 와 promote 의 handoff_retry 사이의 약속
#   (세션이 사라진 뒤 같은 worktree 에 다시 기동, 작업 상태 불변, 색인 갱신, 구현 모델·effort 전달)은 가짜 promote 로 잡을 수 없어 실제 promote 를 씁니다.
relaunch_ok() {
  local n=relaunch_ok; local r="$T/$n" o="$T/$n.out" d="$T/$n.fake" wt st tab
  mkrepo "$r"; mkdir -p "$d"
  printf '.worktrees/\nrd-workflow-workspace/.lifecycle/fr-do/\n' > "$r/.gitignore"
  mkdir -p "$r/rd-workflow-workspace/.lifecycle"
  printf '# Current Task\n\n## Task\n-\n\n## Short Title\n-\n\n## Status\n대기 중\n\n## Request\nREQUEST.md\n\n## Source FR\n-\n\n## Spec\n-\n\n## Plan\n-\n\n## Branch / Worktree\n-\n\n## Next Step\n-\n\n## Notes\n-\n' > "$r/CURRENT_TASK.md"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=null\n' > "$r/rd-workflow-workspace/.lifecycle/task-state"
  printf '# Change Request\n\n## Source FR\n-\n' > "$r/REQUEST.md"
  git -C "$r" add -A; git -C "$r" commit -qm seed
  cat > "$T/$n.stub" <<STUB
#!/bin/bash
k=\$(( \$(wc -l < "$d/stub.log" 2>/dev/null || echo 0) + 1 ))
echo "model=\${RD_SESSION_MODEL-} effort=\${RD_SESSION_EFFORT-}" >> "$d/stub.log"
printf 'launch-tab=t-new%s\n' "\$k" >> "\$RD_LAUNCH_META_FILE"
echo ok
STUB
  chmod +x "$T/$n.stub"
  printf '# 인계 — 줄기 `s1` (t)\n\n<!-- rd-relaunch: model=opus effort=xhigh -->\n' > "$T/$n.h.md"
  (cd "$r" && env -u RD_CHILD_SESSION FAKE_DIR="$d" HERDR_ENV=1 RD_WATCHD_DISABLE=1 CLAUDE_CODE_SESSION_ID= RD_LAUNCH_STUB="$T/$n.stub" RD_SESSION_MODEL=fable \
    bash rd-workflow/scripts/lifecycle/promote.sh --short-title s1 --size small --source-fr - --handoff "$T/$n.h.md") > "$T/$n.p1" 2>&1 \
    || { F "$n" "첫 promote 실패: $(tail -5 "$T/$n.p1" | tr '\n' '|')"; return; }
  wt="$(git -C "$r" worktree list --porcelain | awk '/^worktree /{p=substr($0,10)} $0=="branch refs/heads/fr/s1"{print p}')"
  [ -n "$wt" ] || { F "$n" "worktree 없음"; return; }
  sed -i.bak 's/^status=.*/status=구현 대기/' "$wt/rd-workflow-workspace/.lifecycle/task-state" && rm -f "$wt/rd-workflow-workspace/.lifecycle/task-state.bak"
  git -C "$wt" add -A; git -C "$wt" commit -qm "구현 대기"
  st="$r/rd-workflow-workspace/.lifecycle/fr-do"; mkdir -p "$st/reports"
  printf 's1\ta.txt\t\n' > "$st/active.tsv"; echo "전환 요청" > "$st/reports/s1-relaunch.md"
  relaunch_tab "$d" s1 t-new1; relaunch_screen "$d" ps1
  (cd "$r" && env -u RD_CHILD_SESSION FAKE_DIR="$d" HERDR_ENV=1 RD_WATCHD_DISABLE=1 CLAUDE_CODE_SESSION_ID= RD_LAUNCH_STUB="$T/$n.stub" \
    bash rd-workflow/scripts/fr_do/relaunch.sh s1) > "$o" 2>&1
  [ "$(tail -n 1 "$o")" = "RELAUNCHED s1" ] && P "$n 마지막 줄 RELAUNCHED" || F "$n" "마지막 줄: $(tr '\n' '|' < "$o")"
  has "$n" "$d/tab.log" "tab close t-new1"
  [ "$(sed -n 2p "$d/stub.log")" = "model=opus effort=xhigh" ] && P "$n 구현 모델·effort 로 다시 띄움" || F "$n" "대역 기록: $(tr '\n' '|' < "$d/stub.log")"
  grep -qx 'status=구현 대기' "$wt/rd-workflow-workspace/.lifecycle/task-state" && P "$n 작업 상태 그대로" || F "$n" "task-state: $(grep status= "$wt/rd-workflow-workspace/.lifecycle/task-state")"
  tab="$(cd "$r" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get s1 launch-tab')"
  [ "$tab" = t-new2 ] && P "$n 색인의 탭이 새 기동 값" || F "$n" "launch-tab=$tab"
  relaunch_archived "$n" "$r"
}
# 전제가 어긋나면 탭·promote 를 건드리지 않고 NOT-RELAUNCHED 로 끝나며 보고를 보관합니다. 탭을 닫은 뒤에는 되돌릴 수 없으므로 전제를 먼저 가려야 합니다.
relaunch_refused() {
  local n=relaunch_refused v r d o st want
  for v in status agent mark launch; do
    r="$T/$n.$v"; d="$T/$n.$v.fake"; o="$T/$n.$v.out"
    case "$v" in status) relaunch_prep "$r" "$d" "구현 중" ;; *) relaunch_prep "$r" "$d" "구현 대기" ;; esac
    case "$v" in
      status) want="구현 대기" ;;
      agent) want="Claude"; (cd "$r" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert s1 agent=codex') ;;
      mark) want="표시 줄"; : > "$r-wt-s1/rd-workflow-workspace/.lifecycle/handoff.md" ;;
      launch) want="ok"; (cd "$r" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert s1 launch=unknown') ;;
    esac
    relaunch_run "$r" "$d" "$o"
    case "$(tail -n 1 "$o")" in "NOT-RELAUNCHED s1 ("*"$want"*) P "$n $v → NOT-RELAUNCHED" ;; *) F "$n" "$v: $(tr '\n' '|' < "$o")" ;; esac
    [ ! -e "$d/tab.log" ] && [ ! -e "$r/promote.called" ] && P "$n $v 탭·promote 건드리지 않음" || F "$n" "$v: tab.log=$(cat "$d/tab.log" 2>/dev/null) promote=$(cat "$r/promote.called" 2>/dev/null)"
    relaunch_archived "$n $v" "$r"
  done
}
# 입력창에 보내지 않은 글이 있으면 세 번 시도한 뒤 RELAUNCH-RETRY 로 끝나고 보고를 남깁니다(다음 사건·사용자의 「재기동」 으로 다시 시도).
relaunch_retry() {
  local n=relaunch_retry; local r="$T/$n" d="$T/$n.fake" o="$T/$n.out" c
  relaunch_prep "$r" "$d" "구현 대기"; relaunch_screen "$d" ps1 "쓰던 글"
  relaunch_run "$r" "$d" "$o"
  case "$(tail -n 1 "$o")" in "RELAUNCH-RETRY s1 (입력창에 보내지 않은 글이 있음"*) P "$n 마지막 줄 RELAUNCH-RETRY" ;; *) F "$n" "$(tr '\n' '|' < "$o")" ;; esac
  c="$(grep -c '^tab get t-s1' "$d/tabget.log" 2>/dev/null)"
  [ "${c:-0}" -ge 3 ] && P "$n 탭 닫기를 세 번 시도" || F "$n" "tab get ${c:-0}회"
  [ ! -e "$d/tab.log" ] && [ ! -e "$r/promote.called" ] && P "$n 탭·promote 건드리지 않음" || F "$n" "tab.log=$(cat "$d/tab.log" 2>/dev/null) promote=$(cat "$r/promote.called" 2>/dev/null)"
  [ -f "$r/rd-workflow-workspace/.lifecycle/fr-do/reports/s1-relaunch.md" ] && P "$n 보고가 남음" || F "$n" "보고가 없어짐"
}
# 탭을 닫은 뒤 새 세션이 뜨지 않으면 RELAUNCH-FAILED 와 함께 다시 띄우기·직접 열기 명령과 붙여 넣을 인계 문구를 냅니다(설계 탭이 없어 사용자가 복구).
relaunch_failed() {
  local n=relaunch_failed; local r="$T/$n" d="$T/$n.fake" o="$T/$n.out"
  relaunch_prep "$r" "$d" "구현 대기"; relaunch_fake_promote "$r" "promote: 세션 기동 결과 — failed (가짜)"
  relaunch_run "$r" "$d" "$o"
  [ "$(tail -n 1 "$o")" = "RELAUNCH-FAILED s1 (promote: 세션 기동 결과 — failed (가짜))" ] && P "$n 마지막 줄 RELAUNCH-FAILED" || F "$n" "$(tr '\n' '|' < "$o")"
  has "$n" "$d/tab.log" "tab close t-s1"
  grep '^다시 띄우기:' "$o" | grep -qF 'RD_SESSION_MODEL=opus' && P "$n 다시 띄우기 명령" || F "$n" "다시 띄우기 줄: $(grep '^다시' "$o")"
  grep '^직접 열기:' "$o" | grep -qF -- '--model opus' && P "$n 직접 열기 명령" || F "$n" "직접 열기 줄: $(grep '^직접' "$o")"
  sed -n '/^붙여 넣을 인계 문구:/,$p' "$o" | grep -q '^구현 세션:' && P "$n 붙여 넣을 인계 문구에 구현 세션 줄" || F "$n" "인계 문구: $(tr '\n' '|' < "$o")"
  relaunch_archived "$n" "$r"
}

# --- self_compact ---------------------------------------------------------
# 자기 압축은 탭 닫기와 같이 색이 든 화면의 입력 상자(같은 색 테두리 두 줄 사이의 ❯ 줄)로 입력줄을 읽습니다.
SC_BD=$'\e[38;2;136;136;136m────────\e[0m'
sc_box() { printf '%s\n❯\xc2\xa0%s\n%s\n' "$SC_BD" "$1" "$SC_BD"; }   # <입력 상자 안의 글>
SC_GHOST=$'\e[2m줄기 끝나면 전수 돌리고 publish 해\e[0m'          # 흐린 추천 입력어
SCR_OK="$(sc_box '')"$'\n87% 174k/200k'
# sc_run <이름> <대기초> [회차] — SC_OUT(마지막 줄) 과 prompt 횟수 SC_N 을 정합니다. 호출 전에 $T/$name.fake 에 상태·화면을 둡니다.
#   대기 상한(<대기초>)은 반복마다 판독을 마친 뒤에 보므로 부하로 늦어도 첫 판독의 결과가 먼저입니다.
sc_run() {
  local d="$T/$1.fake"
  FAKE_DIR="$d" HERDR_PANE_ID=p1 RD_FR_DO_COMPACT_POLL=1 bash "$SRC/fr_do/self_compact.sh" 80 "$2" ${3:+"$3"} > "$T/$1.out" 2>&1
  SC_OUT="$(tail -1 "$T/$1.out")"; SC_N="$(grep -c . "$d/prompt.log" 2>/dev/null || true)"; SC_N="${SC_N:-0}"
}
sc_case() { mkdir -p "$T/$1.fake"; echo "$2" > "$T/$1.fake/status.p1"; }
sc_expect() { # <이름> <마지막 줄 접두> <prompt 횟수>
  case "$SC_OUT" in "$2"*) P "$1 ($2)";; *) F "$1" "마지막 줄 '$SC_OUT' (기대 '$2')";; esac
  [ "$SC_N" = "$3" ] && P "$1 prompt ${3}회" || F "$1" "prompt ${SC_N}회 (기대 $3)"
}
compact_sent() {
  local n=compact_sent d="$T/compact_sent.fake"; sc_case $n idle; printf '%s\n' "$SCR_OK" > "$d/screen.p1"
  sc_run $n 5; sc_expect $n "SENT 87%" 1; has $n "$d/prompt.log" "/compact"
}
compact_status_below_input() {
  # 지난 입력(❯)과 본문의 문턱 아래 수치가 입력줄 위에 있습니다. 마지막 ❯ 아래 상태줄(87%)만 비율입니다.
  local n=compact_status_below_input d="$T/compact_status_below_input.fake"; sc_case $n idle
  { printf '❯ 지난 입력\n본문 예시 40%% 80k/200k\n'; sc_box ''; printf '87%% 174k/200k\n'; } > "$d/screen.p1"
  sc_run $n 5; sc_expect $n "SENT 87%" 1
}
compact_no_status_after_input() {
  # 문턱 이상 수치는 입력줄 위 본문에만 있고 마지막 ❯ 아래에는 상태줄이 없습니다. 비율을 모르므로 보내지 않습니다.
  local n=compact_no_status_after_input d="$T/compact_no_status_after_input.fake"; sc_case $n idle
  { printf '❯ 지난 입력\n본문 예시 87%% 174k/200k\n'; sc_box ''; } > "$d/screen.p1"
  sc_run $n 2; sc_expect $n "SKIP 대기 상한 2초 — 상태줄의 컨텍스트 표시를 읽지 못함" 0
}
compact_below_limit() {
  local n=compact_below_limit d="$T/compact_below_limit.fake"; sc_case $n idle; { sc_box ''; printf '40%% 80k/200k\n'; } > "$d/screen.p1"
  sc_run $n 5; sc_expect $n "SKIP 컨텍스트 40% < 80%" 0
}
compact_typing_waits() {
  local n=compact_typing_waits d="$T/compact_typing_waits.fake"; sc_case $n idle; { sc_box '안녕'; printf '87%% 174k/200k\n'; } > "$d/screen.p1"
  sc_run $n 2; sc_expect $n "SKIP 대기 상한 2초 — 입력창에 글이 남아 있음" 0
}
compact_ghost_suggestion() {
  # 입력 상자에 흐린 추천 입력어만 떠 있으면 빈 입력줄입니다(색 없는 화면으로는 쓰던 글과 같아 보임).
  local n=compact_ghost_suggestion d="$T/compact_ghost_suggestion.fake"; sc_case $n idle
  { sc_box "$SC_GHOST"; printf '87%% 174k/200k\n'; } > "$d/screen.p1"
  sc_run $n 5; sc_expect $n "SENT 87%" 1
}
compact_working() {
  local n=compact_working d="$T/compact_working.fake"; sc_case $n working; printf '%s\n' "$SCR_OK" > "$d/screen.p1"
  sc_run $n 2; sc_expect $n "SKIP 대기 상한 2초 — 세션이 계속 작업 중" 0
}
compact_unreadable() {
  # 회차를 주면 마지막 줄 끝에 붙습니다(완료 알림을 건 회차에 연결하는 값).
  local n=compact_unreadable d="$T/compact_unreadable.fake"; sc_case $n idle; sc_box '' > "$d/screen.p1"
  sc_run $n 2 w7; sc_expect $n "SKIP 대기 상한 2초 — 상태줄의 컨텍스트 표시를 읽지 못함" 0
  case "$SC_OUT" in *" 회차=w7") P "$n 회차 표지";; *) F "$n" "회차 표지 없음: '$SC_OUT'";; esac
}
compact_typing_from_start() {
  # 처음부터 입력창에 글이 있고 상태줄이 없습니다. 비율을 못 읽었어도 입력 중(일시 사유)입니다.
  local n=compact_typing_from_start d="$T/compact_typing_from_start.fake"; sc_case $n idle; sc_box '아직 보내지 않은 입력' > "$d/screen.p1"
  sc_run $n 2; sc_expect $n "SKIP 대기 상한 2초 — 입력창에 글이 남아 있음" 0
}
compact_no_input_line_from_start() {
  # 처음부터 입력줄이 화면에 없습니다. 상태줄 설정 문제(고정 사유)가 아니라 화면 가림(일시 사유)입니다.
  local n=compact_no_input_line_from_start d="$T/compact_no_input_line_from_start.fake"; sc_case $n idle; printf '87%% 174k/200k\n' > "$d/screen.p1"
  sc_run $n 2; sc_expect $n "SKIP 대기 상한 2초 — 상태줄·입력줄이 화면에서 가려짐" 0
}
compact_blocked_from_start() {
  # 승인 창이 처음부터 입력줄을 가려 비율을 한 번도 못 읽었습니다. 상태줄 설정 문제(고정 사유)가 아니라 일시 사유입니다.
  local n=compact_blocked_from_start d="$T/compact_blocked_from_start.fake"; sc_case $n blocked
  printf 'Do you want to proceed?\n  1. Yes\n  2. No\n' > "$d/screen.p1"
  sc_run $n 2; sc_expect $n "SKIP 대기 상한 2초 — 승인·선택 창이 떠 있음" 0
}
compact_recheck_typing() {
  local n=compact_recheck_typing d="$T/compact_recheck_typing.fake"; sc_case $n idle
  printf '%s\n' "$SCR_OK" > "$d/screen.p1.1"; { sc_box a; printf '87%% 174k/200k\n'; } > "$d/screen.p1.2"; cp "$d/screen.p1.2" "$d/screen.p1"
  sc_run $n 2; sc_expect $n "SKIP" 0
}
compact_missing_input_line() {
  # 첫 판독: 입력줄 없음. 둘째 판독: 빈 입력(다음 회차의 첫 판독). 셋째 이후(재확인): 글자 있음.
  local n=compact_missing_input_line d="$T/compact_missing_input_line.fake"; sc_case $n idle
  printf '87%% 174k/200k\n' > "$d/screen.p1.1"; printf '%s\n' "$SCR_OK" > "$d/screen.p1.2"; { sc_box x; printf '87%% 174k/200k\n'; } > "$d/screen.p1"
  sc_run $n 2; sc_expect $n "SKIP" 0
}
compact_recheck_read_fail() {
  local n=compact_recheck_read_fail d="$T/compact_recheck_read_fail.fake"; sc_case $n idle
  printf '%s\n' "$SCR_OK" > "$d/screen.p1.1"; : > "$d/fail.p1.2"; { sc_box x; printf '87%% 174k/200k\n'; } > "$d/screen.p1"
  sc_run $n 2; sc_expect $n "SKIP" 0
}
compact_recheck_status_gone() {
  # 첫 판독은 상태줄 87%, 재확인은 빈 입력줄만 있고 문턱 이상 수치가 입력줄 위 본문에만 남습니다(화면이 다시 그려진 경우).
  local n=compact_recheck_status_gone d="$T/compact_recheck_status_gone.fake"; sc_case $n idle
  printf '%s\n' "$SCR_OK" > "$d/screen.p1.1"; { printf '본문 예시 87%% 174k/200k\n'; sc_box ''; } > "$d/screen.p1"
  sc_run $n 2; sc_expect $n "SKIP 대기 상한 2초 — 상태줄·입력줄이 화면에서 가려짐" 0
}
compact_recheck_below_limit() {
  # 첫 판독은 상태줄 87%, 재확인 상태줄은 40%(그 사이 컨텍스트가 줄어든 경우)입니다. 재확인 비율이 기준 아래면 보내지 않습니다.
  # 대기 상한 0초로 재확인과 상한이 같은 반복에 겹치게 합니다. 이때도 사유는 기준 미만이어야 합니다(화면 가림으로 알리지 않음).
  local n=compact_recheck_below_limit d="$T/compact_recheck_below_limit.fake"; sc_case $n idle
  printf '%s\n' "$SCR_OK" > "$d/screen.p1.1"; { sc_box ''; printf '40%% 80k/200k\n'; } > "$d/screen.p1"
  sc_run $n 0; sc_expect $n "SKIP 컨텍스트 40% < 80%" 0
}
compact_recheck_line_gone() {
  local n=compact_recheck_line_gone d="$T/compact_recheck_line_gone.fake"; sc_case $n idle
  printf '%s\n' "$SCR_OK" > "$d/screen.p1.1"; printf '87%% 174k/200k\n' > "$d/screen.p1.2"; printf '87%% 174k/200k\n' > "$d/screen.p1"
  sc_run $n 2; sc_expect $n "SKIP 대기 상한 2초 — 상태줄·입력줄이 화면에서 가려짐" 0
}

# --- herdr app(hc) 줄기 (fr-do-session-backend-herdr-app) -----------------------
# hc_row <저장소> <slug> — 작업 색인에 그 줄기를 herdr app 으로 띄운 기록을 둡니다(줄기의 백엔드는 색인의 launch-backend 로 정함).
hc_row() { ( cd "$1" && project_root="$1" bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh && tasks_index_upsert "$1" launch=ok launch-backend=hc' _ "$2" ) > /dev/null; }
# 색인의 launch-backend 가 hc 인 줄기는 hc get 의 상태로 STREAM 을, hc read 화면의 상태줄로 CTX 를 냅니다. blocked 가 이어져도
# status_ms 가 바뀌면 다시 알리고, 조회가 실패한 주기에는 gone 을 내지 않으며, 터미널이 없어지면(not_found) gone 을 냅니다.
watch_hc_stream() {
  local n=watch_hc_stream; local o="$T/$n.out"; watch_start $n; hc_row "$WR" s1
  printf 's1\t\n' > "$WS/active.tsv"; echo idle > "$WD/hcstatus.s1"
  printf '응답 끝\n❯ \n  87%% 390k/450k  $0.01\n' > "$WD/hcscreen.t-s1"
  watch_run "$o"; wait_for "$o" "STREAM s1 idle"; wait_for "$o" "CTX s1 87% idle"; settle 1
  fset "$WD/hcms.s1" 5; fset "$WD/hcstatus.s1" blocked; wait_for "$o" "STREAM s1 blocked"; settle 2
  fset "$WD/hcms.s1" 7; wait_for "$o" "STREAM s1 blocked" 2; settle 2
  : > "$WD/hcfail.s1"; settle 3; rm -f "$WD/hcfail.s1"; settle 2
  count_is "$n" "$o" "STREAM s1 gone" 0
  fset "$WD/hcstatus.s1" error; wait_for "$o" "STREAM s1 error"; settle 1
  rm -f "$WD/hcstatus.s1"; wait_for "$o" "STREAM s1 gone"; settle 1; watch_stop
  count_is "$n" "$o" "STREAM s1 idle" 1; count_is "$n" "$o" "STREAM s1 blocked" 2; count_is "$n" "$o" "STREAM s1 error" 1; count_is "$n" "$o" "STREAM s1 gone" 1
  count_is "$n" "$o" "CTX s1 87% idle" 1
}
# idx_row <저장소> <색인 파일> <slug> <k=v…> — promote(tasks.local)·rd light start(light.local)가 남기는 행을 만듭니다.
idx_row() { ( cd "$1" && project_root="$1" bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; TASKS_INDEX_NAME="$1"; shift; tasks_index_upsert "$@"' _ "${@:2}" ) > /dev/null; }
# /fr do 를 거치지 않은 줄기(색인에만 있음)도 STREAM·CTX 를 내고, active.tsv 에도 있는 s1 은 한 번만 냅니다.
# 끝났거나(cp·ld) 기동을 확인하지 못했거나(un) 호출 세션이 없거나(nc) 브랜치가 없거나(nb) 목표 루프의 것(gl)이면 내지 않습니다.
# active.tsv 에 남은 l1(끝난 /fr do 줄기의 이름)은 같은 이름의 light 줄기를 가리지 않습니다.
once_index_streams() {
  local n=once_index_streams a b k; once_start $n; a="$(nstage $n 1)"
  printf 's1\t\nl1\t\n' > "$WS/active.tsv"
  idx_row "$WR" tasks.local s1 fr-branch=fr/s1 launch=ok caller-id=c
  for k in p1 cp un nc gl; do git -C "$WR" branch "fr/$k"; done; git -C "$WR" branch light/l1; git -C "$WR" branch light/ld
  idx_row "$WR" tasks.local p1 fr-branch=fr/p1 launch=ok caller-id=c
  idx_row "$WR" tasks.local cp fr-branch=fr/cp launch=ok caller-id=c state=cleanup-pending
  idx_row "$WR" tasks.local un fr-branch=fr/un launch=unknown caller-id=c
  idx_row "$WR" tasks.local nc fr-branch=fr/nc launch=ok
  idx_row "$WR" tasks.local gl fr-branch=fr/gl launch=ok caller-id=c target-branch=goal/x
  idx_row "$WR" tasks.local nb fr-branch=fr/nb launch=ok caller-id=c
  idx_row "$WR" light.local l1 fr-branch=light/l1 launch=ok caller-id=c
  idx_row "$WR" light.local ld fr-branch=light/ld launch=ok caller-id=c state=landed push=done
  for k in s1 p1 cp un nc gl nb l1 ld; do echo idle > "$WD/status.$k"; done
  for k in p1 l1; do printf '❯ \n  87%% 120k/200k\n' > "$WD/screen.p$k"; done
  once_run "$a"
  same $n "STREAM 줄" "$(grep '^STREAM ' "$a/lines" | sort | tr '\n' '|')" "STREAM l1 idle|STREAM p1 idle|STREAM s1 idle|"
  same $n "CTX 줄" "$(ctx_lines "$a/lines")" "CTX p1 87% idle @ID|CTX l1 87% idle @ID|"
  # 알림을 확정한 뒤 같은 이름으로 다시 띄우면(화면 ID 가 바뀜) 상태가 같아도 다시 알리고, 그대로인 줄기는 다시 알리지 않습니다.
  commit_run "$a"; echo pnew > "$WD/pane.l1"; a="$(nstage $n 3)"; once_run "$a"
  same $n "다시 띄운 줄기만 다시 알림" "$(grep '^STREAM ' "$a/lines" | tr '\n' '|')" "STREAM l1 idle|"
  # /fr do 줄기는 발행을 마쳤거나(cp) 기동을 확인하지 못했어도(un) 마감이 active.tsv 줄을 지울 때까지 봅니다.
  printf 'cp\t\nun\t\n' > "$WS/active.tsv"; a="$(nstage $n 2)"; once_run "$a"
  same $n "/fr do 줄기는 색인 상태와 무관" "$(grep -E '^STREAM (cp|un) ' "$a/lines" | sort | tr '\n' '|')" "STREAM cp idle|STREAM un idle|"
  b="$(cd "$WR" && source rd-workflow/scripts/fr_do/_state.sh && fr_do_index_streams goal/x | cut -f1 | tr '\n' '|')"
  same $n "루프 체크아웃은 자기 작업만" "$b" "gl|"
}
# hc 줄기의 마감: 작업 중이면 hc wait 로 기다린 뒤 목록 정리를 부릅니다. 상한으로 끝나면 hc wait 라고 알립니다.
close_hc_waits_then_lists() {
  local n=close_hc_waits_then_lists r o; close_case $n s1 working
  hc_row "$r" s1; rm -f "$FAKE_DIR/status.s1"; echo working > "$FAKE_DIR/hcstatus.s1"; : > "$FAKE_DIR/hcwait.timeout"
  # 호출 세션이 herdr app 터미널 안이어도 HC_TERMINAL_ID 없이 기다립니다(남아 있으면 호출 세션에 온 글이 기다림을 끝냄).
  HC_TERMINAL_ID=t-me RD_FR_DO_CLOSE_WAIT=90 bash "$r/rd-workflow/scripts/fr_do/close.sh" s1 > "$o" 2>&1
  [ "$(cat "$FAKE_DIR/hcwait.log" 2>/dev/null)" = "wait s1 --timeout 90 --json id=none" ] && [ ! -e "$FAKE_DIR/wait.log" ] \
    && P "$n hc wait 한 번" || F "$n" "hcwait.log: $(cat "$FAKE_DIR/hcwait.log" 2>/dev/null) / wait.log: $(cat "$FAKE_DIR/wait.log" 2>/dev/null)"
  has "$n" "$o" "세션을 더 기다리지 않음: s1 — hc wait 종료 코드 1 (최대 90초)"
  [ "$(cat "$FAKE_DIR/rd.log" 2>/dev/null)" = "task list --close-tab-only s1 waited=0" ] && P "$n 대기 뒤 목록 정리" || F "$n" "rd.log: $(cat "$FAKE_DIR/rd.log" 2>/dev/null)"
  close_closed_tail $n s1
}
# herdr app 터미널 안(HC_TERMINAL_ID 만 있음)의 자기 압축은 hc get·attach --observe(색이 든 화면)·send 로 같은 판정을 거쳐 /compact 를 보냅니다.
# 입력 상자의 흐린 추천 입력어는 빈 입력줄로 봅니다.
# 터미널 herdr 도 herdr app 도 아니면 지금의 SKIP 입니다.
compact_hc_sent() {
  local n=compact_hc_sent d="$T/compact_hc_sent.fake" o; mkdir -p "$d"; echo idle > "$d/hcstatus.tH"; { sc_box "$SC_GHOST"; printf '87%% 174k/200k\n'; } > "$d/hcpaint.tH"
  o="$(FAKE_DIR="$d" HC_TERMINAL_ID=tH RD_FR_DO_COMPACT_POLL=1 bash "$SRC/fr_do/self_compact.sh" 80 5 2>&1 | tail -1)"
  [ "$o" = "SENT 87%" ] && P "$n (SENT 87%)" || F "$n" "마지막 줄 '$o'"
  [ "$(cat "$d/hcsend.log" 2>/dev/null)" = "send --json -- tH /compact id=none" ] && [ ! -e "$d/prompt.log" ] \
    && P "$n hc send 1회, herdr 는 부르지 않음" || F "$n" "hcsend.log: $(cat "$d/hcsend.log" 2>/dev/null) / prompt.log: $(cat "$d/prompt.log" 2>/dev/null)"
  o="$(FAKE_DIR="$d" bash "$SRC/fr_do/self_compact.sh" 80 1 2>&1 | tail -1)"
  [ "$o" = "SKIP herdr pane 아님(HERDR_PANE_ID·HC_TERMINAL_ID 없음)" ] && P "$n 세션 백엔드가 없으면 SKIP" || F "$n" "마지막 줄 '$o'"
}
# stream.sh backend: 이 세션의 백엔드와 종료 코드(herdr·hc 는 0 — 대화형 병렬, 그 밖은 1).
stream_backend() {
  local n=stream_backend o rc
  o="$(HERDR_ENV=1 bash "$SRC/fr_do/stream.sh" backend 2>&1)"; rc=$?
  [ "$o $rc" = "herdr 0" ] && P "$n 터미널 herdr → herdr, rc 0" || F "$n" "herdr: '$o' rc=$rc"
  o="$(HC_TERMINAL_ID=t1 bash "$SRC/fr_do/stream.sh" backend 2>&1)"; rc=$?
  [ "$o $rc" = "hc 0" ] && P "$n herdr app → hc, rc 0" || F "$n" "hc: '$o' rc=$rc"
  o="$(bash "$SRC/fr_do/stream.sh" backend 2>&1)"; rc=$?
  [ "$o $rc" = "none 1" ] && P "$n 둘 다 아니면 none, rc 1" || F "$n" "none: '$o' rc=$rc"
}
# stream.sh send: 대상이 승인·질문 창(blocked)이면 어느 백엔드에서도 보내지 않고 9, 입력 대기면 그 백엔드의 명령으로 보냅니다.
# hc 가 스스로 거절해도(상태를 본 뒤 창이 뜸) 9 입니다. read 는 그 줄기의 화면 ID 로 읽습니다.
stream_send_blocked() {
  local n=stream_send_blocked r="$T/stream_send_blocked" o="$T/stream_send_blocked.out" rc S; mkrepo "$r"
  FAKE_DIR="$T/$n.fake"; mkdir -p "$FAKE_DIR"; export FAKE_DIR; S="$r/rd-workflow/scripts/fr_do/stream.sh"
  echo blocked > "$FAKE_DIR/status.s1"
  bash "$S" send s1 "안녕" > "$o" 2>&1; rc=$?
  [ "$rc" = 9 ] && [ ! -e "$FAKE_DIR/prompt.log" ] && P "$n herdr blocked → rc 9, 보내지 않음" || F "$n" "herdr blocked: rc=$rc prompt.log=$(cat "$FAKE_DIR/prompt.log" 2>/dev/null)"
  has "$n" "$o" "s1 세션이 승인·질문 창을 띄워 보내지 않았습니다"
  echo idle > "$FAKE_DIR/status.s1"
  bash "$S" send s1 "안녕" > "$o" 2>&1; rc=$?
  [ "$rc" = 0 ] && [ "$(cat "$FAKE_DIR/prompt.log" 2>/dev/null)" = "agent prompt s1 안녕" ] && P "$n herdr 입력 대기 → 보냄" || F "$n" "herdr idle: rc=$rc prompt.log=$(cat "$FAKE_DIR/prompt.log" 2>/dev/null) out=$(tr '\n' '|' < "$o")"
  hc_row "$r" s2; echo blocked > "$FAKE_DIR/hcstatus.s2"
  bash "$S" send s2 "안녕" > "$o" 2>&1; rc=$?
  [ "$rc" = 9 ] && [ ! -e "$FAKE_DIR/hcsend.log" ] && P "$n hc blocked → rc 9, 보내지 않음" || F "$n" "hc blocked: rc=$rc hcsend.log=$(cat "$FAKE_DIR/hcsend.log" 2>/dev/null)"
  echo idle > "$FAKE_DIR/hcstatus.s2"
  bash "$S" send s2 "안녕" > "$o" 2>&1; rc=$?
  [ "$rc" = 0 ] && [ "$(cat "$FAKE_DIR/hcsend.log" 2>/dev/null)" = "send --json -- s2 안녕 id=none" ] && P "$n hc 입력 대기 → 보냄" || F "$n" "hc idle: rc=$rc hcsend.log=$(cat "$FAKE_DIR/hcsend.log" 2>/dev/null) out=$(tr '\n' '|' < "$o")"
  idx_row "$r" light.local s3 launch=ok launch-backend=hc; echo idle > "$FAKE_DIR/hcstatus.s3"
  bash "$S" send s3 "/compact" > "$o" 2>&1; rc=$?
  [ "$rc" = 0 ] && grep -qx "send --json -- s3 /compact id=none" "$FAKE_DIR/hcsend.log" && P "$n light 줄기도 띄운 백엔드로 보냄" || F "$n" "light hc: rc=$rc hcsend.log=$(cat "$FAKE_DIR/hcsend.log" 2>/dev/null) out=$(tr '\n' '|' < "$o")"
  echo 9 > "$FAKE_DIR/hcsend.rc"
  bash "$S" send s2 "안녕" > "$o" 2>&1; rc=$?
  [ "$rc" = 9 ] && P "$n hc 가 거절하면 rc 9" || F "$n" "hc 거절: rc=$rc out=$(tr '\n' '|' < "$o")"
  printf '화면 첫 줄\n화면 끝 줄\n' > "$FAKE_DIR/hcscreen.t-s2"
  [ "$(bash "$S" read s2 1 2>&1)" = "화면 끝 줄" ] && P "$n read 는 줄기 화면의 마지막 줄들" || F "$n" "read: $(bash "$S" read s2 1 2>&1 | tr '\n' '|')"
}

CASES="grant_not_archive_hold grant_dirty_main_hold grant_dirty_state_dir_hint grant_merging_main_hold grant_conflict_hold grant_mergetree_error_holds grant_no_branch_skips_merge grant_auto_only_ok grant_request_not_reset_hold
watch_blocked_once watch_blocked_seq_change watch_two_streams_both_seen watch_report_once watch_report_across_restart watch_report_answered_skipped watch_idle_skipped_while_user_qa watch_idle_again_after_working watch_ctx_threshold watch_ctx_working watch_queue_change watch_queue_ignores_action_path watch_long_slug_agent_name watch_beats_queue watch_queue_fail_no_beat watch_queue_recover_reemits watch_stale_row_skipped watch_stale_then_relaunch_reports watch_relaunch_gone_hidden once_commit_then_fresh once_same_stage_no_dup once_blocked_then_working_keeps_line once_queue_reason_and_fail once_unwritable_stage_fails
close_not_closed_keeps_row close_closed_removes_row close_numeric_slug_string_compare close_stale_branch_back_keeps_tab close_stale_branch_back_during_pull close_stale_never_closes_tab close_passes_task_list_tab_note close_passes_tab_only_through_rd close_waits_then_lists close_wait_timeout close_no_wait_when_idle close_wait_zero handoff_generate_paths handoff_design_qa handoff_impl_relaunch report_reask_rule handoff_bad_slug_rejected handoff_launch_session_env handoff_bad_session_value_rejected handoff_wave_reserved handoff_launch_verdict handoff_launch_dup_lines handoff_claim_state handoff_active_row
relaunch_ok relaunch_refused relaunch_retry relaunch_failed
compact_sent compact_status_below_input compact_no_status_after_input compact_below_limit compact_typing_waits compact_ghost_suggestion compact_working compact_unreadable compact_typing_from_start compact_no_input_line_from_start compact_blocked_from_start compact_recheck_typing compact_missing_input_line compact_recheck_read_fail compact_recheck_status_gone compact_recheck_below_limit compact_recheck_line_gone
watch_hc_stream once_index_streams close_hc_waits_then_lists compact_hc_sent stream_backend stream_send_blocked"
# 환경변수(FAKE_DIR 등)가 섞이지 않게 케이스마다 서브셸로 돌리고, 한 번에 CASE_JOBS 개까지만 함께 돌립니다.
# 84개를 한꺼번에 띄우면 이 파일 혼자 돌 때도 프로세스 기동이 밀려 감시의 세 번째 훑기까지 41~55초가 걸렸습니다(2026-12-26 실측).
CASE_JOBS=12
# run_case <사례> — 사례가 끝까지 가든 중간에 끊기든 자기가 띄운 감시를 거둡니다. 서브셸은 맨 위의 trap 을 물려받지 않아 여기서 겁니다.
#   끝까지 돌면 끝 표식을 남깁니다. 단언 사이에서 조용히 끊긴 사례(exit·신호)는 앞선 PASS 만 남아 표식이 없는 것으로만 알 수 있습니다.
run_case() { trap 'reap_jobs 5' EXIT; trap 'exit 143' TERM HUP; "$1"; : > "$T/end.$1"; }
for c in $CASES; do
  while [ "$(jobs -rp | grep -c .)" -ge "$CASE_JOBS" ]; do sleep 0.2; done
  ( run_case "$c" ) > "$T/log.$c" 2>&1 &
done
wait
fail=0
# PASS 로 시작하지 않는 줄(FAIL·셸 오류)이 하나라도 있거나 PASS 가 없거나 끝까지 돌지 않은 케이스는 실패입니다.
for c in $CASES; do
  cat "$T/log.$c"
  grep -qv '^PASS' "$T/log.$c" && { echo "FAIL $c: PASS 가 아닌 출력이 있음"; fail=1; }
  grep -q '^PASS' "$T/log.$c" || { echo "FAIL $c: PASS 없음"; fail=1; }
  [ -f "$T/end.$c" ] || { echo "FAIL $c: 사례가 끝까지 돌지 않음"; fail=1; }
done > "$T/all"
cat "$T/all"
[ "$fail" = 0 ] && echo "ALL PASS" || echo "FAILED"
exit "$fail"
