#!/usr/bin/env bash
# 저장소 훑기 명령(공유 감시 데몬이 부름). bash 3.2 호환. 정본 spec: D3·D5.
#   scan.sh [--gen-out <파일>]     저장소를 한 번 훑고 사건 줄을 stdout 에 냅니다. 「이미 알림」 기록은 확정하지 않습니다.
#                                  새 묶음의 세대 번호를 --gen-out 파일에 씁니다(줄이 없어도 씁니다).
#   scan.sh --commit <세대>        그 세대의 묶음이 지금 유효할 때만 기록을 실제 자리에 반영하고 묶음을 지웁니다. 다르면 5.
#   scan.sh --pending              훑지 않고 남은 일만 판정합니다(출력 없음, 임시 자리를 고치지 않음). 0 남은 일 있음 / 3 없음.
# 종료 코드: 0 훑었음 / 3 훑었고 남은 일이 없음 / 4 큐 조회·상태 판정 실패(줄은 냄, 전달할 수 있음) /
#           5 --commit 의 세대 불일치 / 그 밖: 안에서 부른 명령의 실패 코드 그대로(current 불변), 6 잠금을 60초 안에 못 얻음, 7 출력 쓰기 실패.
# 임시 자리: <상태 폴더>/watch-stage/<세대>/ 묶음 폴더(lines, watch/, queue)와 유효한 묶음을 가리키는 watch-stage/current.
#   current 를 바꾸고 묶음을 정리하는 것은 이 스크립트뿐입니다. 하위 명령은 받은 묶음 폴더 안에서만 읽고 씁니다.
#   훑기가 current 를 바꾸기 전에 끊기면 새 묶음은 아무도 가리키지 않으므로 다음 훑기가 지웁니다.
# 잠금: <상태 폴더>/watch-state.lock 에 배타 잠금(python fcntl)을 걸고 끝날 때까지 쥡니다. 60초 안에 못 얻으면 6.
#   먼저 비차단으로 시도하고 거절되면 RD_WATCH_SCAN_TRACE 파일에 "<PID> lock-busy" 를 덧붙인 뒤 기다리며,
#   얻은 직후 "<PID> lock-held" 를 덧붙입니다(PID 는 이 스크립트의 PID).
# 호출 순서: publish_queue.sh scan 먼저, fr_do/watch.sh --once 나중(spec D5).
# 테스트용 지점(환경 변수):
#   RD_WATCH_SCAN_TRACE=<파일>      위 잠금 관측 기록
#   RD_WATCH_SCAN_PAUSE_FILE=<파일> 훑기가 잠금을 얻고 새 묶음을 복사한 뒤 그 파일이 있는 동안 기다립니다(지우면 이어 감).
#                                  기다리기 직전 RD_WATCH_SCAN_TRACE 파일에 "<PID> paused" 를 덧붙입니다
#   RD_WATCH_SCAN_STOP_AT=<지점>    그 지점에서 종료 코드 9 로 스스로 끝납니다. 지점: after-copy(묶음을 복사한 직후),
#                                  before-publish(두 하위 명령이 끝난 직후, current 를 바꾸기 전), after-publish(current 를 바꾼 직후, 줄을 내기 전)
#   RD_WATCH_SCAN_RO_LINES=1        묶음을 복사한 직후 새 묶음의 lines 를 읽기 전용으로 바꿉니다
#   RD_WATCH_SCAN_RO_QUEUE=1        publish_queue.sh scan 이 읽습니다(lines 에 쓴 직후 queue 를 읽기 전용으로 바꿈)
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE=scan; GEN=""; GENOUT=""
ARGS=("$@")
while [[ $# -gt 0 ]]; do
  case "$1" in
    --gen-out) [[ $# -ge 2 ]] || { echo "scan.sh: --gen-out 에 파일이 필요합니다" >&2; exit 2; }; GENOUT="$2"; shift 2 ;;
    --commit) [[ $# -ge 2 ]] || { echo "scan.sh: --commit 에 세대가 필요합니다" >&2; exit 2; }; MODE=commit; GEN="$2"; shift 2 ;;
    --pending) MODE=pending; shift ;;
    *) echo "scan.sh: 알 수 없는 인자 $1" >&2; exit 2 ;;
  esac
done
source "$HERE/../fr_do/_state.sh"
ROOT="$(fr_do_main_root)" || exit 1
[[ -n "$ROOT" ]] || exit 1
cd "$ROOT" || exit 1
# 남은 일 판정(--pending)은 읽기만 합니다 — 상태 폴더가 없어도 만들지 않습니다.
if [[ "$MODE" == pending ]]; then
  STATE="$ROOT/rd-workflow-workspace/.lifecycle/fr-do"
else
  STATE="$(fr_do_state_dir)" || exit 1
fi
STAGE="$STATE/watch-stage"
LOCK="$STATE/watch-state.lock"
export project_root="$ROOT"
PQ="$HERE/../lifecycle/publish_queue.sh"
WATCH="$HERE/../fr_do/watch.sh"

# 잠금: 잠금을 쥔 채 이 스크립트를 다시 실행합니다(exec 이라 PID 가 같고, 잠금은 fd 9 가 쥡니다).
if [[ -z "${_RD_SCAN_LOCKED:-}" && "$MODE" != pending ]]; then
  # stdout 을 쓸 수 없으면 아무것도 건드리기 전에 끝냅니다(닫힌 fd 1 이 잠금 파일에 배정되는 것도 막음).
  if [[ "$MODE" == scan ]]; then ( exec 7>&1 ) 2>/dev/null || { echo "scan.sh: stdout 을 쓸 수 없습니다" >&2; exit 7; }; fi
  command -v python3 >/dev/null 2>&1 || { echo "scan.sh: python3 가 없습니다" >&2; exit 1; }
  export _RD_SCAN_LOCKED=1
  exec python3 -I -c '
import os, sys, fcntl, time
trace = os.environ.get("RD_WATCH_SCAN_TRACE")
def tr(m):
    if trace:
        try:
            with open(trace, "a") as f:
                f.write("%d %s\n" % (os.getpid(), m))
        except OSError:
            pass
fd = os.open(sys.argv[1], os.O_RDWR | os.O_CREAT, 0o600)
try:
    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
except OSError:
    tr("lock-busy")
    end = time.time() + 60
    while True:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            break
        except OSError:
            if time.time() >= end:
                sys.stderr.write("scan.sh: 잠금을 60초 안에 얻지 못했습니다\n")
                sys.exit(6)
            time.sleep(0.1)
tr("lock-held")
if fd != 9:
    os.dup2(fd, 9)
    os.close(fd)
os.set_inheritable(9, True)
os.execvp("bash", ["bash"] + sys.argv[2:])
' "$LOCK" "${BASH_SOURCE[0]}" ${ARGS[@]+"${ARGS[@]}"}
  exit 6
fi

stop_at() { [[ "${RD_WATCH_SCAN_STOP_AT:-}" == "$1" ]] && exit 9; return 0; }
count_lines() { local n; n="$(grep -c . "$1" 2>/dev/null)"; printf '%s' "${n:-0}"; }
# 숫자 이름의 묶음 폴더 가운데 $1(비어 있을 수 있음) 말고는 모두 지웁니다.
prune_stages() {
  local d n
  for d in "$STAGE"/*; do
    [[ -e "$d" ]] || continue
    n="${d##*/}"
    [[ "$n" =~ ^[0-9]+$ ]] || continue
    [[ -n "$1" && "$n" == "$1" ]] && continue
    rm -rf "$d"
  done
}
cur_gen() { local g; g="$(cat "$STAGE/current" 2>/dev/null)"; [[ "$g" =~ ^[0-9]+$ ]] && printf '%s' "$g"; return 0; }

# 남은 일의 (1) active.tsv 의 살아 있는 줄기, (3) 공유 색인의 진행 중 작업과 감시할 light 줄기, (4) 알리지 않은 보고 파일. 합계를 냅니다.
remaining_static() {
  local n=0 s grc c r
  if [[ -f "$STATE/active.tsv" ]]; then
    while IFS=$'\t' read -r s _ <&3; do
      [[ -z "$s" ]] && continue
      grc=0; git show-ref --verify --quiet "refs/heads/fr/$s" 2>/dev/null || grc=$?
      [[ "$grc" -eq 1 ]] || n=$((n+1))
    done 3< "$STATE/active.tsv"
  fi
  # 공유 색인 폴더가 없으면 진행 중 작업도 없습니다. 색인 함수는 폴더를 만들 수 있어 그때는 부르지 않습니다.
  c=0
  if [[ -d "$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/rd-workflow" ]]; then
    c="$( ( source "$HERE/../lifecycle/_tasks_index.sh" >/dev/null 2>&1 && tasks_index_slugs 2>/dev/null ) | grep -c . )"
  fi
  # light 줄기는 공유 색인에 없습니다. promote 작업도 함께 세지만 합계는 0 인지만 봅니다.
  n=$((n + ${c:-0} + $(fr_do_index_streams | grep -c .)))
  r="$(python3 -I -c '
import os, sys
d, seen = sys.argv[1], sys.argv[2]
m = {}
try:
    for l in open(seen):
        p = l.rstrip("\n").split("\t")
        if len(p) >= 2 and p[0]:
            m[p[0]] = p[1]
except OSError:
    pass
n = 0
try:
    for f in sorted(os.listdir(d)):
        p = os.path.join(d, f)
        if f.endswith(".md") and os.path.isfile(p) and m.get(f) != repr(os.stat(p).st_mtime):
            n += 1
except OSError:
    pass
print(n)' "$STATE/reports" "$STATE/watch-seen.tsv" 2>/dev/null)" || r=1
  [[ "$r" =~ ^[0-9]+$ ]] || r=1
  printf '%s' "$((n + r))"
}

if [[ "$MODE" == pending ]]; then
  # (2) 큐: 판정 실패(1)도 남은 일로 칩니다(알림을 잃지 않는 쪽).
  qrc=0; bash "$PQ" scan --check </dev/null >/dev/null 2>&1 || qrc=$?
  [[ "$qrc" -eq 3 ]] || exit 0
  [[ "$(remaining_static)" -gt 0 ]] && exit 0
  g="$(cur_gen)"
  if [[ -n "$g" && -d "$STAGE/$g" ]]; then
    [[ "$(( $(count_lines "$STAGE/$g/lines") + $(count_lines "$STAGE/$g/queue") ))" -gt 0 ]] && exit 0
  fi
  exit 3
fi

mkdir -p "$STAGE" || exit 1

if [[ "$MODE" == commit ]]; then
  cur="$(cur_gen)"
  if [[ -z "$cur" || "$cur" != "$GEN" || ! -d "$STAGE/$cur" ]]; then
    echo "scan.sh: 세대 불일치 — 아무것도 확정하지 않았습니다 (요청 $GEN, 지금 ${cur:-없음})" >&2
    exit 5
  fi
  r1=0; r2=0
  bash "$WATCH" --commit --stage-dir "$STAGE/$cur" </dev/null 9>&- || r1=$?
  bash "$PQ" scan-commit --stage-dir "$STAGE/$cur" </dev/null 9>&- || r2=$?
  [[ "$r1" -ne 0 ]] && exit "$r1"
  [[ "$r2" -ne 0 ]] && exit "$r2"
  rm -f "$STAGE/current" || exit 1
  prune_stages ""
  exit 0
fi

# ---- 훑기 ----
cur="$(cur_gen)"
prune_stages "$cur"
# 세대 번호는 단조 증가합니다. commit 뒤에도 되돌아가지 않아 옛 데몬의 세대와 겹치지 않습니다.
seq="$(cat "$STAGE/seq" 2>/dev/null)"; [[ "$seq" =~ ^[0-9]+$ ]] || seq=0
[[ -n "$cur" && "$cur" -gt "$seq" ]] && seq="$cur"
new=$((seq + 1))
printf '%s\n' "$new" > "$STAGE/seq.tmp.$$" && mv -f "$STAGE/seq.tmp.$$" "$STAGE/seq" || exit 1
NEWD="$STAGE/$new"
mkdir "$NEWD" || exit 1
if [[ -n "$cur" && -d "$STAGE/$cur" ]]; then
  cp -R "$STAGE/$cur/." "$NEWD/" || exit 1
fi
if [[ -n "${RD_WATCH_SCAN_PAUSE_FILE:-}" ]]; then
  # 멈추기 직전에 관측 파일에 "<PID> paused" 를 남깁니다(테스트가 묶음 폴더를 다 만든 뒤에 확인하게 함).
  [[ -n "${RD_WATCH_SCAN_TRACE:-}" && -e "$RD_WATCH_SCAN_PAUSE_FILE" ]] && printf '%s paused\n' "$$" >> "$RD_WATCH_SCAN_TRACE" 2>/dev/null
  while [[ -e "$RD_WATCH_SCAN_PAUSE_FILE" ]]; do sleep 0.1; done
fi
if [[ "${RD_WATCH_SCAN_RO_LINES:-}" == 1 ]]; then : >> "$NEWD/lines"; chmod a-w "$NEWD/lines"; fi
stop_at after-copy

QFAIL=0
prc=0; bash "$PQ" scan --stage-dir "$NEWD" </dev/null 9>&- || prc=$?
case "$prc" in
  0|3) ;;
  1) QFAIL=4 ;;
  *) exit "$prc" ;;
esac
wrc=0; bash "$WATCH" --once --stage-dir "$NEWD" </dev/null 9>&- || wrc=$?
case "$wrc" in
  0) ;;
  4) QFAIL=4 ;;
  3) exit 1 ;;
  *) exit "$wrc" ;;
esac
stop_at before-publish

# 남은 일은 방금 훑은 결과로 판정합니다(current 를 바꾸기 전에 구해 둠).
if [[ "$QFAIL" -eq 4 ]]; then RC=4
elif [[ "$prc" -eq 0 ]]; then RC=0
elif [[ "$(remaining_static)" -gt 0 ]]; then RC=0
elif [[ "$(( $(count_lines "$NEWD/lines") + $(count_lines "$NEWD/queue") ))" -gt 0 ]]; then RC=0
else RC=3; fi

printf '%s\n' "$new" > "$STAGE/current.tmp.$$" && mv -f "$STAGE/current.tmp.$$" "$STAGE/current" || exit 1
stop_at after-publish
if [[ -s "$NEWD/lines" ]]; then
  cat "$NEWD/lines" || exit 7
fi
if [[ -n "$GENOUT" ]]; then
  printf '%s\n' "$new" > "$GENOUT.tmp.$$" && mv -f "$GENOUT.tmp.$$" "$GENOUT" || exit 7
fi
exit "$RC"
