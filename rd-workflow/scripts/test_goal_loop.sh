#!/usr/bin/env bash
# test_goal_loop.sh — 목표 루프(rd goal)와 대상 브랜치 전달(promote·archive·발행 큐·작업 목록·/fr do 스크립트) 테스트.
#   Spec: rd-workflow-workspace/specs/base/2026-12-13-2355-goal-loop-spec.md 「검증 기준」 T1~T11. T12 는 시작·종료 도중의 중단.
#   임시 저장소와 로컬 bare 원격만 쓴다. herdr·판정 도구는 대역이다. 실제 원격·세션·모델을 부르지 않는다.
#   본 줄기(목표 루프 demo 를 끝까지 따라가는 한 시나리오)와 서로 기대지 않는 두 부분(T8 바퀴와 멈춤 / T5 의 첫 루프 FR·T9 판정과 보고)은
#   seed 상태의 저장소 사본에서 곁줄기(서브셸)로 동시에 돌린다 — rd goal·promote·archive 한 번이 프로세스 수백 개라 차례로 돌리면 몇 분이 걸린다.
#   곁줄기의 출력은 본 줄기가 끝난 뒤 이어 찍고 PASS·FAIL 수에 더한다. RD_TEST_SERIAL=1 이면 곁줄기를 먼저 차례로 돌린다(실패 원인을 좁힐 때).
set -uo pipefail
DONE=0
_gt_cleanup=()
SIDE_NAMES=(); SIDE_PIDS=()
_gt_on_exit() {
  local ec=$? d
  # 먼저 끝난 곁줄기의 PID 는 다른 시험이 새로 받았을 수 있어, 셸의 작업표에서 아직 도는 것만 끝낸다.
  for d in $(jobs -pr); do kill "$d" 2>/dev/null; done
  for d in ${_gt_cleanup[@]+"${_gt_cleanup[@]}"}; do [[ -z "$d" ]] || rm -rf "$d"; done
  [[ "$DONE" == 1 ]] || echo "  FAIL: 스위트가 결과줄 없이 rc=${ec} 로 중단됐습니다 (조용한 중단 — 마지막 PASS 줄 다음을 보십시오)" >&2
}
trap _gt_on_exit EXIT

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_template_gitignore.sh"
TEMPLATE_GITIGNORE="$(rd_template_gitignore "$SCRIPT_DIR")" || exit 1

# 실제 herdr·세션 기동·감시 데몬·gh 를 부르지 않게 한다(파일 전체 적용 — test_archive_worktree.sh 머리와 같은 이유).
export HERDR_ENV= HC_TERMINAL_ID= ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE=
export RD_CHILD_SESSION=1 RD_WATCHD_DISABLE=1 RD_WATCHD_HOME="${TMPDIR:-/tmp}/rd-watchd-test-unused"
export RD_GH=/usr/bin/false
# 이 테스트를 띄운 Claude 세션의 기록(~/.claude/projects/…/<세션>.jsonl)을 promote 가 읽지 않게 한다 — 기동 모델 상속은
# 여기서 보는 대상이 아니고, 읽으면 호출한 세션의 기록 크기만큼 promote 마다 시간이 더 든다(test_lifecycle.sh 머리와 같은 처리).
export CLAUDE_CODE_SESSION_ID=
unset project_root TASK_STATE_PATH RD_AGENT RD_GOAL_JUDGE_CMD RD_GOAL_JUDGE_PRIORITY

# 점유 판정이 시험 셸만 대조하게 하는 대역 ps 를 PATH 앞에 둔다(지연 정리용 — _test_fake_ps.sh).
source "$SCRIPT_DIR/lifecycle/_test_fake_ps.sh"
PS_STUB_DIR="$(mktemp -d)" || { echo "test_goal_loop.sh: 대역 ps 디렉터리 생성 실패" >&2; exit 1; }
_gt_cleanup+=("$PS_STUB_DIR")
rd_test_write_own_ps "$PS_STUB_DIR" || exit 1
export PATH="$PS_STUB_DIR:$PATH"

# 지연 정리가 「점유 판정불가」 로 보류됐을 때 그 보류가 환경 탓인지 확인한다(test_archive_worktree.sh 의 같은 이름 함수와 같은 판정).
#   대역 ps 가 낸 프로세스(시험 셸)의 CWD 를 lsof 로 모두 읽을 수 있으면 0(판정 가능한 환경) — 그때의 판정불가는 FAIL 이다.
occ_env_judgeable() {
  local u ps_live cwd_seen
  u="$(id -u)"
  ps_live="$(ps -U "$u" -o pid=,uid=,stat= 2>/dev/null | awk -v me="$u" '$1 ~ /^[0-9]+$/ && $2 == me && $3 !~ /^Z/ {print $1}')"
  [[ -n "$ps_live" ]] || return 1
  command -v lsof >/dev/null 2>&1 || return 1
  cwd_seen="$(lsof -a -u "$u" -d cwd -Fpn 2>/dev/null | awk '/^p/ {c = substr($0, 2)} /^n\// && !/\(.*\)$/ && c != "" {print c}')"
  [[ -n "$cwd_seen" ]] || return 1
  printf '%s\n' "$ps_live" | CWD_SEEN="$cwd_seen" awk '
    BEGIN { n = split(ENVIRON["CWD_SEEN"], a, "\n"); for (i = 1; i <= n; i++) seen[a[i]] = 1 }
    !($1 in seen) { print $1 }' | while IFS= read -r pid; do
      kill -0 "$pid" 2>/dev/null || continue
      exit 1
    done
}

PASS=0; FAIL=0
pass() { PASS=$((PASS+1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL+1)); echo "  FAIL: $1" >&2; }
ok() { if [[ "$1" == 1 ]]; then pass "$2"; else fail "$2${3:+ — $3}"; fi; }  # ok <1|0> <설명> [<실패 상세>]

T="$(mktemp -d)" || { echo "test_goal_loop.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
T="$(cd "$T" && pwd -P)"
_gt_cleanup+=("$T")
R="$T/repo"; B="$T/repo.git"
RD="rd-workflow/scripts/rd"
ARC=(--force-skip-review-check "테스트" --allow-status-mismatch "테스트")

# 스크립트 사본을 담은 임시 저장소(main)와 bare 원격. keep.txt 는 보호 검사용이다.
mkdir -p "$R/rd-workflow"
cp -R "$SCRIPT_DIR" "$R/rd-workflow/scripts"
git -C "$R" init -q -b main
git -C "$R" config user.email t@t && git -C "$R" config user.name t
mkdir -p "$R/rd-workflow-workspace/.lifecycle" "$R/rd-workflow-workspace/backlog/items"
cp "$TEMPLATE_GITIGNORE" "$R/.gitignore"
bash -c "source '$SCRIPT_DIR/lifecycle/_lifecycle_common.sh'; emit_current_task_baseline" > "$R/CURRENT_TASK.md"
printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=null\n' \
  > "$R/rd-workflow-workspace/.lifecycle/task-state"
printf '# Change Request\n\n## Source FR\n-\n' > "$R/REQUEST.md"
printf 'keep\n' > "$R/keep.txt"
IDX=rd-workflow-workspace/backlog/FUTURE_REQUESTS.md
mkdir -p "$R/rd-workflow-workspace/raw-captures" && : > "$R/rd-workflow-workspace/raw-captures/.gitkeep"
printf '# FR\n\n## 인덱스\n\n| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |\n|---|---|---|---|---|---|---|\n' > "$R/$IDX"
git -C "$R" add -A && git -C "$R" commit -q -m seed
git init -q --bare "$B" && git -C "$R" remote add origin "$B" && git -C "$R" push -q -u origin main

COMMON="$(git -C "$R" rev-parse --path-format=absolute --git-common-dir)"
goal() { ( cd "$1" && shift && bash "$RD" goal "$@" ); }                 # goal <cwd> <args...>
gout() { g_rc=0; g_out="$(goal "$@" 2>&1)" || g_rc=$?; }                 # 출력 g_out, 종료 코드 g_rc
rmain() { git --git-dir="$B" rev-parse -q --verify "refs/heads/$1" 2>/dev/null || echo none; }
# log_has <ref> <패턴> — 커밋 제목에 패턴이 있는가. git log 를 grep -q 에 파이프로 넘기면 grep 이 먼저 끝날 때
#   git 이 SIGPIPE(141)로 죽어 pipefail 아래에서 일치해도 실패한다(부하가 걸리면 드러남) — 변수에 받아 대조한다.
log_has() { local s; s="$(git -C "$R" log --format=%s "$1")" || return 1; grep -q -- "$2" <<<"$s"; }
promote() { ( cd "$1" && shift && bash rd-workflow/scripts/lifecycle/promote.sh "$@" ); }
work() {  # work <slug> <파일> [<내용>] — 작업 worktree 에 파일 하나를 커밋한다
  printf '%s\n' "${3:-work-$1}" > "$R/.worktrees/$1/$2"
  git -C "$R/.worktrees/$1" add -A && git -C "$R/.worktrees/$1" commit -q -m "구현: $1"
}
archive() { a_rc=0; a_out="$( cd "$1" && shift && bash rd-workflow/scripts/lifecycle/archive.sh "$@" "${ARC[@]}" 2>&1 )" || a_rc=$?; }
tsfield() { sed -n "s/^$2=//p" "$1/rd-workflow-workspace/.lifecycle/task-state" | head -1; }
has() { [[ "$1" == *"$2"* ]]; }
mkloop() { gout "$R" start "$1" --criteria "$2" ${3:+--max-rounds "$3"}; LW="$R/.worktrees/goal-$1"; LD="$COMMON/rd-workflow/goal-loop/$1"; }

# 완료 기준: C1 lf1 결과물, C2 marker(끝까지 미충족), C3·C4 보호 검사.
CR="$T/crit.tsv"
{
  printf 'C1\tgoal\texit:0\t30\ttest -f src-lf1.txt\tlf1 결과물이 있다\n'
  printf 'C2\tgoal\tgrep:done\t30\tcat marker.txt\tmarker.txt 에 done 이 있다\n'
  printf 'C3\tguard\texit:0\t30\ttest -f keep.txt\tkeep.txt 가 남아 있다\n'
  printf 'C4\tguard\texit:0\t30\t! grep -q "^<<<<<<<" rd-workflow-workspace/.lifecycle/stage_metrics.tsv\t단계 기록에 충돌 표시가 없다\n'
} > "$CR"

# ---- 곁줄기: seed 상태의 저장소 사본에서 본 줄기와 동시에 돈다 ----
# side_copy <이름> — 지금(seed 상태)의 저장소와 bare 원격을 $T/<이름>/ 에 복사한다. 저장소에 든 절대 경로는 원격 주소뿐이라 그것만 고친다.
side_copy() {
  local d="$T/$1"
  mkdir -p "$d" || return 1
  cp -cR "$R" "$d/repo" 2>/dev/null || { rm -rf "$d/repo"; cp -R "$R" "$d/repo"; } || return 1
  cp -cR "$B" "$d/repo.git" 2>/dev/null || { rm -rf "$d/repo.git"; cp -R "$B" "$d/repo.git"; } || return 1
  git -C "$d/repo" remote set-url origin "$d/repo.git"
}
# side_use <이름> — 곁줄기 서브셸 안에서 R·B·COMMON 을 그 사본으로 돌린다.
side_use() { R="$T/$1/repo"; B="$T/$1/repo.git"; COMMON="$(git -C "$R" rev-parse --path-format=absolute --git-common-dir)"; }
# side_start <이름> <함수> — 사본을 만들고 함수를 서브셸에서 돌린다. 출력은 $T/<이름>/out·err, 끝까지 돌면 done 표시.
side_start() {
  local n="$1" fn="$2"
  side_copy "$n" || { fail "곁줄기 $n: 저장소 사본을 만들지 못했습니다"; return; }
  SIDE_NAMES+=("$n")
  if [[ "${RD_TEST_SERIAL:-0}" == 1 ]]; then
    ( side_use "$n"; "$fn"; : > "$T/$n/done" ) >"$T/$n/out" 2>"$T/$n/err"
    SIDE_PIDS+=("")
  else
    ( side_use "$n"; "$fn"; : > "$T/$n/done" ) >"$T/$n/out" 2>"$T/$n/err" &
    SIDE_PIDS+=("$!")
  fi
}
# side_collect — 곁줄기를 기다려 출력을 찍고 PASS·FAIL 수를 더한다.
side_collect() {
  local i n
  for ((i = 0; i < ${#SIDE_NAMES[@]}; i++)); do
    n="${SIDE_NAMES[$i]}"
    [[ -z "${SIDE_PIDS[$i]}" ]] || { wait "${SIDE_PIDS[$i]}" 2>/dev/null; SIDE_PIDS[$i]=""; }   # 거둔 PID 는 지워 종료 처리가 다시 건드리지 않게 한다
    cat "$T/$n/out"; cat "$T/$n/err" >&2
    PASS=$((PASS + $(grep -c '^  PASS: ' "$T/$n/out")))
    FAIL=$((FAIL + $(grep -c '^  FAIL: ' "$T/$n/err")))
    [[ -e "$T/$n/done" ]] || fail "곁줄기 $n 이 끝까지 돌지 못했습니다 (위 마지막 PASS 줄 다음을 보십시오)"
  done
}

side_rounds() {
echo "== T8 바퀴와 멈춤 — rd goal round =="
# 없으면 새는 실수: 루프가 멈추지 않음.
RC2="$T/crit2.tsv"; printf 'C1\tgoal\texit:0\t30\ttest -f r1.txt\tr1\nC2\tgoal\texit:0\t30\ttest -f r2.txt\tr2\n' > "$RC2"
mkloop rr "$RC2" 5
gout "$LW" round begin; b_rc=$g_rc
printf 'x\n' > "$LW/r1.txt"; git -C "$LW" add -A && git -C "$LW" commit -q -m r1
gout "$LW" round end
[[ "$b_rc" -eq 0 && "$g_rc" -eq 0 ]] && has "$g_out" "바퀴 1: 기준 2개 중 1개 충족, 이번 바퀴 FR 0개 완료 → 계속"
ok $(( $? == 0 )) "진전이 있으면 계속(한 줄 보고)" "rc=$g_rc out=$g_out"
gout "$LW" round begin; gout "$LW" round end; e2=$g_rc
gout "$LW" round begin; gout "$LW" round end
[[ "$e2" -eq 0 && "$g_rc" -eq 3 ]] && has "$g_out" "멈춤(no-progress)" && [[ "$(sed -n 's/^stop-reason=//p' "$LD/state")" == no-progress ]]
ok $(( $? == 0 )) "두 바퀴 연속 충족 기준 수가 늘지 않으면 멈춤(no-progress)" "e2=$e2 rc=$g_rc out=$g_out"
mkloop rc1 "$RC2" 1
gout "$LW" round begin; gout "$LW" round end
[[ "$g_rc" -eq 3 ]] && has "$g_out" "멈춤(round-cap)"
ok $(( $? == 0 )) "바퀴 수 상한에 닿으면 멈춤(round-cap)" "rc=$g_rc out=$g_out"
mkloop tc "$RC2"
awk '{ if (index($0,"created-at=")==1) print "created-at=1"; else print }' "$LD/state" > "$T/st" && cp "$T/st" "$LD/state"
gout "$LW" status --stop-check; s_rc=$g_rc
gout "$LW" round begin
[[ "$s_rc" -eq 3 && "$g_rc" -eq 3 ]] && has "$g_out" "멈춤(time-cap)"
ok $(( $? == 0 )) "시간 상한에 닿으면 status --stop-check 와 round begin 이 멈춤(time-cap)" "s_rc=$s_rc rc=$g_rc out=$g_out"
mkloop nr "$RC2"
gout "$LW" round begin; gout "$LW" round end --no-runnable
[[ "$g_rc" -eq 3 ]] && has "$g_out" "멈춤(no-runnable-fr)"
ok $(( $? == 0 )) "실행 가능한 FR 이 없으면 멈춤(no-runnable-fr)" "rc=$g_rc out=$g_out"
}

side_interrupt() {
echo "== T11 기준 검사 도중 Ctrl-C =="
# 없으면 새는 실수: 기준 명령은 자기 프로세스 그룹이라 터미널의 INT 가 닿지 않는다 — 끊긴 기준을 「실패」 로 적고 바퀴를 시작하며, 명령은 뒤에서 계속 돈다.
#   TERM 이면 임시 폴더와 저장소에 등록된 worktree 가 남는다. 시험이 INT 가 무시된 채 떠도 되도록 perl 로 기본 처리로 되돌려 띄운다.
#   끊기 전에 통과한 C1 만 적히면 다음 바퀴 시작이 그것을 완성된 기준선으로 읽어 C2 를 건너뛴다. finish 는 표를 버리면서 멈춘다는 안내까지 버리기 쉽다.
local d="$T/interrupt" sig want cmd phase p rc c i wts left other
mkdir -p "$d/tmp"
printf 'C1\tgoal\texit:0\t60\ttrue\t먼저 통과하는 기준\nC2\tgoal\texit:0\t900\techo $$ > %s/mark; exec sleep 600\t오래 걸리는 시험\n' "$d" > "$d/crit.tsv"
mkloop slow "$d/crit.tsv"
printf 'x\n' > "$LW/사용자변경.txt"
for sig in INT TERM; do
  rm -f "$d/mark"; rc=0; want=130; cmd="round begin"; phase=started
  [[ "$sig" == INT ]] || { want=143; cmd="finish --reason manual"; phase=stopped; }
  set -m
  ( cd "$LW" && TMPDIR="$d/tmp" exec perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' bash rd-workflow/scripts/goal_loop.sh $cmd ) >"$d/out.$sig" 2>&1 &
  p=$!
  set +m
  for ((i = 0; i < 3000; i++)); do [[ ! -s "$d/mark" ]] && kill -0 "$p" 2>/dev/null || break; sleep 0.1; done
  c="$(cat "$d/mark" 2>/dev/null)"
  # 검사용 체크아웃과 끝 두 폴더 이름이 같은 사용자의 worktree. 이름 끝만 보고 등록을 지우면 스테이징한 변경까지 잃는다.
  other="$d/other-$sig/$(ls "$d/tmp" | head -1)/co"
  git -C "$R" worktree add -q --detach "$other" main 2>/dev/null && printf 'x\n' > "$other/staged.txt" && git -C "$other" add staged.txt
  wts="$(git -C "$R" worktree list --porcelain | grep -v "^worktree $d/tmp/" | grep -c '^worktree ')"
  kill -"$sig" -- "-$p" 2>/dev/null; wait "$p" 2>/dev/null || rc=$?
  # 남았는지는 kill -0 으로 보고, ps 를 쓸 수 있으면 번호를 새로 받은 남의 프로세스를 거른다.
  left=""
  if [[ -n "$c" ]] && kill -0 "$c" 2>/dev/null; then left="$(ps -o command= -p "$c" 2>/dev/null)" || left="sleep 600"; fi
  [[ -n "$c" && "$rc" -eq "$want" && "$left" != "sleep 600" && -z "$(ls -A "$d/tmp")" && "$(git -C "$R" worktree list --porcelain | grep -c '^worktree ')" == "$wts" \
     && "$(git -C "$other" diff --cached --name-only 2>/dev/null)" == staged.txt \
     && -e "$LW/사용자변경.txt" && ! -s "$LD/checks.tsv" && "$(sed -n 's/^phase=//p' "$LD/state")" == "$phase" ]] \
    && grep -q "검사를 멈춥니다" "$d/out.$sig"
  ok $(( $? == 0 )) "$sig($cmd): 멈춘다고 알리고 기준 명령을 끝내고 임시 체크아웃을 지우며, 검사 기록을 하나도 적지 않고 같은 신호로 끝남" \
    "rc=$rc 남은 명령=$left 임시=$(ls -A "$d/tmp") worktree=$(git -C "$R" worktree list | wc -l) checks=$(cat "$LD/checks.tsv" 2>/dev/null) out=$(cat "$d/out.$sig")"
  [[ "$left" != "sleep 600" ]] || kill -KILL "$c" 2>/dev/null
done
# 없으면 새는 실수: 검사를 뒤에서 띄우면서 기준 명령까지 INT 를 무시해, INT 로 끝나야 할 시험이 뒤의 성공 명령까지 가서 통과로 적힌다.
printf 'C1\tgoal\texit:0\t60\tkill -INT $$; echo survived\t스스로 INT 로 끝나는 시험\n' > "$d/crit2.tsv"
mkloop selfint "$d/crit2.tsv"
g_rc=0; g_out="$(cd "$LW" && perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' bash rd-workflow/scripts/goal_loop.sh check 2>&1)" || g_rc=$?
[[ "$g_rc" -eq 1 ]] && has "$g_out" "exit=130"
ok $(( $? == 0 )) "기준 명령이 INT 로 끝나면 통과가 아니라 실패(exit=130)" "rc=$g_rc out=$g_out"
}

side_stop() {
echo "== T12 시작·종료 도중 Ctrl-C =="
# 없으면 새는 실수: 시작이 끊기면 루프 브랜치·체크아웃·기록이 남아 같은 이름으로 다시 시작하지 못한다. finish 는 fetch 가 정상 종료하는 순간의
#   INT 를 버리고 push 로 넘어간다. 대역 git 은 HIT 이 든 첫 명령을 마친 뒤 INT 를 받아도 0 으로 끝난다. INT 는 터미널처럼 그룹에 보낸다.
#   LOST=1 은 bash 3.2 가 자기 INT 를 잃는 경합이다 — git 만 INT 로 죽고 셸은 받지 못한다. trap 만 걸면 여기서 다음 단계로 넘어간다.
local d="$T/stop" git p rc i hit out LOST start_rc
git="$(command -v git)"; mkdir -p "$d/bin"
cat > "$d/bin/git" <<GIT_EOF
#!/usr/bin/env bash
case " \$* " in *"\$HIT"*) if [[ ! -e "$d/on" ]]; then
  if [[ -n "\${OTHER:-}" ]]; then : > "$d/on"; "$git" -C "$R" worktree add -q --lock "$R/.worktrees/goal-st" goal/st; printf 'x\n' > "$R/.worktrees/goal-st/staged.txt"; "$git" -C "$R/.worktrees/goal-st" add staged.txt; exec "$git" "\$@"; fi
  if [[ "\$HIT" == "branch goal/"* ]]; then : > "$d/on"; "$git" -C "$R" branch goal/st main; exec "$git" "\$@"; fi
  if [[ -n "\${LOST:-}" ]]; then : > "$d/on"; kill -INT \$\$; fi
  "$git" "\$@" || exit 1
  trap 'exit 0' INT; : > "$d/on"; for i in {1..600}; do sleep 0.1; done; exit 0
fi ;; esac
exec "$git" "\$@"
GIT_EOF
chmod +x "$d/bin/git"
stop_at() {  # <HIT> <cwd> <goal 인자…> — 그 git 이 끝나는 순간 INT 를 보낸다. rc·out 을 채운다.
  local hit="$1" cwd="$2"; shift 2; rm -f "$d/on"; rc=0
  set -m
  ( cd "$cwd" && HIT="$hit" PATH="$d/bin:$PATH" exec perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' bash rd-workflow/scripts/goal_loop.sh "$@" ) >"$d/cmd.out" 2>&1 &
  p=$!
  set +m
  for ((i = 0; i < 3000; i++)); do [[ ! -e "$d/on" ]] && kill -0 "$p" 2>/dev/null || break; sleep 0.1; done
  [[ "$hit" == "branch "* || -n "${LOST:-}${OTHER:-}" ]] || kill -INT -- "-$p" 2>/dev/null
  wait "$p" 2>/dev/null || rc=$?
  out="$(cat "$d/cmd.out")"
}
left() { printf '%s%s%s' "$(git -C "$R" branch --list goal/st)" "$(git -C "$R" worktree list | grep goal-st)" "$(ls -d "$R/.worktrees/goal-st" "$COMMON/rd-workflow/goal-loop/st" 2>/dev/null)"; }
for hit in "worktree add" "push -u"; do
  LOST=""; [[ "$hit" == push* ]] || LOST=1
  LOST="$LOST" stop_at "$hit" "$R" start st --criteria "$CR"
  [[ -e "$d/on" && "$rc" -eq 130 && -z "$(left)" ]] && has "$out" "시작을 멈춥니다" && { [[ "$hit" != push* ]] || { has "$out" "올라갔을 수 있습니다" && [[ "$(rmain goal/st)" != none ]]; }; }
  ok $(( $? == 0 )) "start($hit): 이번 시작이 만든 브랜치·체크아웃·기록을 되돌리고 INT 로 끝나며, 올라갔을 원격 브랜치는 지우지 않고 알림" "rc=$rc 남음=$(left) 원격=$(rmain goal/st) out=$out"
done
# 없으면 새는 실수: 확인한 뒤에 다른 사람이 만든 같은 이름의 브랜치를 되돌리면서 지운다.
stop_at "branch goal/st" "$R" start st --criteria "$CR"
[[ -e "$d/on" && "$rc" -eq 1 && "$(git -C "$R" branch --list goal/st)" == *goal/st* && ! -e "$R/.worktrees/goal-st" && ! -e "$COMMON/rd-workflow/goal-loop/st" ]]
ok $(( $? == 0 )) "start: 이번 시작이 만들지 않은 브랜치는 되돌릴 때 지우지 않음" "rc=$rc 남음=$(left) out=$out"
git -C "$R" branch -q -D goal/st
# 없으면 새는 실수: 시작하는 사이 다른 작업이 같은 경로에 같은 브랜치로 만든 worktree 를, 뒤늦게 실패한 시작이 되돌리면서 커밋하지 않은 파일까지 지운다.
OTHER=1 stop_at "worktree add" "$R" start st --criteria "$CR"
[[ -e "$d/on" && "$rc" -eq 1 && "$(git -C "$R/.worktrees/goal-st" diff --cached --name-only 2>/dev/null)" == staged.txt ]] && has "$out" "지우지 않았습니다"
ok $(( $? == 0 )) "start: 시작하는 사이 다른 작업이 같은 경로에 같은 브랜치로 만든 worktree 도 되돌릴 때 지우지 않음" "rc=$rc out=$out"
git -C "$R" worktree remove -f -f "$R/.worktrees/goal-st"; git -C "$R" branch -q -D goal/st
mkloop st "$CR"; printf 'x\n' > "$LW/f.txt"; git -C "$LW" add f.txt && git -C "$LW" commit -q -m f
start_rc=$g_rc; ! git -C "$R" worktree list | grep -q "goal-st .*locked" || start_rc=99   # 시작이 끝나면 잠금을 푼다
# 없으면 새는 실수: 검사용 체크아웃을 만드는 도중 끊으면 git 의 출력을 버리는 리다이렉션이 멈춘다는 안내까지 버린다.
stop_at "worktree add" "$LW" check --record tip
[[ -e "$d/on" && "$rc" -eq 130 && ! -s "$LD/checks.tsv" ]] && has "$out" "검사를 멈춥니다" && ! git -C "$R" worktree list | grep -q rd-goal-check
ok $(( $? == 0 )) "check: 검사용 체크아웃을 만드는 도중의 INT 에도 멈춘다고 알리고 체크아웃을 남기지 않음" "rc=$rc out=$out"
# 없으면 새는 실수: 폴더 없이 등록만 남은 다른 사람의 worktree 를 시작이 실패하며 지워, 옮겨 둔 체크아웃의 스테이징을 잃는다.
git -C "$R" worktree add -q --lock -b other "$R/.worktrees/goal-lk" main && printf 'x\n' > "$R/.worktrees/goal-lk/staged.txt" && git -C "$R/.worktrees/goal-lk" add staged.txt && mv "$R/.worktrees/goal-lk" "$d/moved"
gout "$R" start lk --criteria "$CR"
[[ "$g_rc" -eq 1 && "$(git -C "$d/moved" diff --cached --name-only 2>/dev/null)" == staged.txt && -z "$(git -C "$R" branch --list goal/lk)" ]] && has "$g_out" "git worktree list"
ok $(( $? == 0 )) "start: 체크아웃 경로에 다른 worktree 의 등록만 남아 있으면 그 등록을 건드리지 않고 실패" "rc=$g_rc out=$g_out"
for LOST in 1 ""; do
  LOST="$LOST" stop_at "fetch -q" "$LW" finish --reason manual
  [[ "$start_rc" -eq 0 && -e "$d/on" && "$rc" -eq 130 && "$(rmain goal/st)" == "$(git -C "$R" rev-parse main)" && ! -e "$LD/report.md" ]]
  ok $(( $? == 0 )) "끊긴 시작 뒤 같은 이름으로 다시 시작되고, finish 는 fetch 도중의 INT 뒤에 push 로 넘어가지 않음${LOST:+ (셸이 INT 를 잃어도)}" "start rc=$start_rc finish rc=$rc 원격=$(rmain goal/st) out=$out"
done
}

side_judge() {
echo "== T5 대상 대조(이어서) — 첫 루프 FR =="
LM1="$(git -C "$R" rev-parse main)"
# 첫 루프 FR: 루프 브랜치가 아직 기본 브랜치와 같은 커밋이라 커밋 그래프로는 구분되지 않는다 — 색인·루프 기록이 잡는다.
gout "$R" start fresh --criteria "$CR"; FRESH="$R/.worktrees/goal-fresh"
promote "$FRESH" --short-title lf3 --size small --source-fr - --target-branch goal/fresh >/dev/null 2>&1; W3="$R/.worktrees/lf3"
awk -F= '$1!="target-branch"' "$W3/rd-workflow-workspace/.lifecycle/task-state" > "$T/ts" && cp "$T/ts" "$W3/rd-workflow-workspace/.lifecycle/task-state"
work lf3 src-lf3.txt
mb_ok=0; git -C "$R" merge-base --is-ancestor "$(git -C "$R" merge-base fr/lf3 goal/fresh)" main && mb_ok=1
archive "$W3"
[[ "$mb_ok" -eq 1 && "$a_rc" -ne 0 ]] && has "$a_out" "task-state 에 대상 기록(target-branch)이 없습니다" && has "$a_out" "작업 색인=goal/fresh" \
  && [[ "$(git -C "$R" rev-parse main)" == "$LM1" && "$(git -C "$R" rev-parse goal/fresh)" == "$(sed -n 's/^start-commit=//p' "$COMMON/rd-workflow/goal-loop/fresh/state")" ]]
ok $(( $? == 0 )) "첫 루프 FR 의 task-state 에서 target-branch 가 빠져도 색인·루프 기록 대조로 중단" "mb_ok=$mb_ok rc=$a_rc out=$a_out"

echo "== T9 판정·보고·상태 — rd goal judge·finish·status =="
# 없으면 새는 실수: 판정 없이 완료 선언, 이어 가기에 필요한 값 누락.
RC3="$T/crit3.tsv"; printf 'C1\tgoal\texit:0\t30\ttest -f keep.txt\tkeep 이 있다\n' > "$RC3"
mkloop ap "$RC3"
gout "$LW" round begin; gout "$LW" round end
[[ "$g_rc" -eq 10 ]] && has "$g_out" "→ 판정"
ok $(( $? == 0 )) "모든 기준이 통과하면 판정 단계로(종료 코드 10)" "rc=$g_rc out=$g_out"
FAKEBIN="$T/judge/bin"; mkdir -p "$FAKEBIN"; printf '#!/usr/bin/env bash\nexit 0\n' > "$FAKEBIN/fakejudge"; chmod +x "$FAKEBIN/fakejudge"
printf '#!/usr/bin/env bash\nprintf "## Verdicts\\n- C1 — 미충족 | 근거: 설명한 결과가 없음\\n\\n판정: 미완료\\n" > "$2"\n' > "$T/judge-no.sh"
printf '#!/usr/bin/env bash\nprintf "## Verdicts\\n- C1 — 충족 | 근거: 확인함\\n\\n판정: 완료\\n" > "$2"\n' > "$T/judge-yes.sh"
chmod +x "$T/judge-no.sh" "$T/judge-yes.sh"
j_rc=0; j_out="$( cd "$LW" && PATH="$FAKEBIN:$PATH" RD_GOAL_JUDGE_PRIORITY="fakejudge" RD_GOAL_JUDGE_CMD="$T/judge-no.sh" bash "$RD" goal judge 2>&1 )" || j_rc=$?
[[ "$j_rc" -eq 1 ]] && has "$j_out" "미완료" && has "$j_out" "C1" && [[ "$(sed -n 's/^phase=//p' "$LD/state")" == between ]]
ok $(( $? == 0 )) "판정자가 미충족이라고 답하면 완료를 선언하지 않고 다음 바퀴로" "rc=$j_rc out=$j_out"
# 없으면 새는 실수: 판정자의 미충족 기록이 같은 커밋의 기계 검사 기준선을 덮어, 통과하던 기준을 깨는 작업이 GATE-OK 를 받음.
git -C "$LW" checkout -q -b fr/apbad && git -C "$LW" rm -q keep.txt && git -C "$LW" commit -q -m "구현: keep 삭제" && git -C "$LW" checkout -q goal/ap
gout "$LW" gate apbad
[[ "$g_rc" -eq 1 ]] && has "$g_out" "GATE-FAIL apbad" && has "$g_out" "회귀: C1"
ok $(( $? == 0 )) "gate: 판정자가 거절한 뒤에도 기준선은 기계 검사 결과 — 통과하던 기준을 깨면 GATE-FAIL" "rc=$g_rc out=$g_out"
gout "$LW" round begin; gout "$LW" round end
j_rc=0; j_out="$( cd "$LW" && PATH="$FAKEBIN:$PATH" RD_GOAL_JUDGE_PRIORITY="fakejudge" RD_GOAL_JUDGE_CMD="$T/judge-yes.sh" bash "$RD" goal judge 2>&1 )" || j_rc=$?
[[ "$g_rc" -eq 10 && "$j_rc" -eq 0 ]] && has "$j_out" "판정: 완료" && [[ "$(sed -n 's/^phase=//p' "$LD/state")" == complete ]]
ok $(( $? == 0 )) "판정자가 모두 충족·완료라고 답할 때만 완료" "round rc=$g_rc judge rc=$j_rc out=$j_out"
goal "$LW" note "FR 묶음은 기준 단위로 정함" >/dev/null
gout "$LW" finish
[[ "$g_rc" -eq 0 && -f "$LD/report.md" ]] && grep -q "^- 결과: 완료" "$LD/report.md" && grep -q "^## 완료 기준" "$LD/report.md" && grep -q "^## FR" "$LD/report.md" \
  && grep -q "FR 묶음은 기준 단위로 정함" "$LD/report.md" && grep -q "^## 시간" "$LD/report.md" && grep -q "^## 다음 행동" "$LD/report.md" \
  && git -C "$R" show-ref --verify --quiet refs/heads/goal/ap && [[ -d "$LW" ]]
ok $(( $? == 0 )) "finish: 정리 보고의 절과 결정 기록, 루프 브랜치·체크아웃은 남김" "rc=$g_rc out=$g_out"
# 없으면 새는 실수: 앞선 판정의 미충족이 다음 판정의 충족으로 풀리지 않아, 완료한 루프의 보고가 그 기준을 남은 일로 적음.
grep -q "^| C1 | goal | pass | 충족 |" "$LD/report.md" && grep -q "^남은 기준.*: 없음$" "$LD/report.md"
ok $(( $? == 0 )) "finish: 판정자 칸은 기준별 마지막 답이고, 완료한 루프의 남은 기준은 없음" "$(grep -n -E '^\| C1 |^남은 기준' "$LD/report.md" | tr '\n' ';')"
# 없으면 새는 실수: 바퀴 도중 멈춘 루프의 보고가 병합하지 않은 시험 병합(gate)이나 옛 커밋의 검사 결과를 끝 상태로 적어 남은 기준이 틀림.
mkloop fx "$RC3"
gout "$LW" round begin
git -C "$LW" checkout -q -b fr/fxbad && git -C "$LW" rm -q keep.txt && git -C "$LW" commit -q -m "구현: keep 삭제" && git -C "$LW" checkout -q goal/fx
gout "$LW" gate fxbad; fx_gate=$g_rc
printf 'x\n' > "$LW/more.txt"; git -C "$LW" add -A && git -C "$LW" commit -q -m more
gout "$LW" finish --reason "테스트 중단"
[[ "$fx_gate" -eq 1 && "$g_rc" -eq 0 ]] && grep -q "^| C1 | goal | pass | - |" "$LD/report.md" && grep -q "^남은 기준.*: 없음$" "$LD/report.md"
ok $(( $? == 0 )) "finish: 기준 표는 루프 브랜치 끝의 검사 결과(시험 병합의 실패나 옛 커밋의 결과가 아님)" "gate rc=$fx_gate finish rc=$g_rc $(grep -n -E '^\| C1 |^남은 기준' "$LD/report.md" | tr '\n' ';')"
mkloop ju "$RC3"
gout "$LW" round begin; gout "$LW" round end
j_rc=0; j_out="$( cd "$LW" && RD_AGENT=claude RD_GOAL_JUDGE_PRIORITY="claude" bash "$RD" goal judge 2>&1 )" || j_rc=$?
[[ "$j_rc" -eq 3 ]] && has "$j_out" "판정자 없음" && [[ "$(sed -n 's/^stop-reason=//p' "$LD/state")" == judge-unavailable ]]
ok $(( $? == 0 )) "작업 도구와 다른 판정 도구가 없으면 완료를 선언하지 않고 멈춤(judge-unavailable)" "rc=$j_rc out=$j_out"
}

side_start rounds side_rounds
side_start judge side_judge
side_start interrupt side_interrupt
side_start stop side_stop

echo "== T2 시작 — rd goal start =="
# 없으면 새는 실수: 지원하지 않는 설정에서 거부한 뒤 브랜치·worktree·기록이 남는 것.
mkdir -p "$R/rd-workflow/config"; printf '{"publish_approval":"user"}\n' > "$R/rd-workflow/config/workflow.json"
gout "$R" start demo --criteria "$CR"
[[ "$g_rc" -eq 1 ]] && has "$g_out" "publish_approval" && ! git -C "$R" show-ref --verify --quiet refs/heads/goal/demo \
  && [[ ! -e "$R/.worktrees/goal-demo" && ! -e "$COMMON/rd-workflow/goal-loop/demo" ]]
ok $(( $? == 0 )) "publish_approval=user → 거부하고 브랜치·체크아웃·기록을 만들지 않음" "rc=$g_rc out=$g_out"
rm -f "$R/rd-workflow/config/workflow.json"; rmdir "$R/rd-workflow/config" 2>/dev/null || true
printf 'C1\tbogus\texit:0\t30\ttrue\tx\n' > "$T/bad.tsv"
gout "$R" start demo --criteria "$T/bad.tsv"
[[ "$g_rc" -eq 1 ]] && has "$g_out" "kind 는 goal 또는 guard" && ! git -C "$R" show-ref --verify --quiet refs/heads/goal/demo
ok $(( $? == 0 )) "완료 기준 형식 오류 → 거부" "rc=$g_rc out=$g_out"
S0="$(git -C "$R" rev-parse main)"
gout "$R" start demo --criteria "$CR" --topic "데모 목표" --max-rounds 3
LOOP="$R/.worktrees/goal-demo"; GD="$COMMON/rd-workflow/goal-loop/demo"
[[ "$g_rc" -eq 0 && "$(git -C "$R" rev-parse goal/demo)" == "$S0" && -d "$LOOP" && "$(sed -n 's/^start-commit=//p' "$GD/state")" == "$S0" \
   && "$(rmain goal/demo)" == "$S0" && -f "$GD/criteria.tsv" && "$(git -C "$LOOP" rev-parse --abbrev-ref 'goal/demo@{upstream}' 2>/dev/null)" == "origin/goal/demo" ]]
ok $(( $? == 0 )) "시작: 시작 커밋 기록·루프 브랜치·루프 체크아웃·원격 루프 브랜치(upstream)·기준 사본" "rc=$g_rc out=$g_out"

echo "== T1 문맥 판정 =="
# 없으면 새는 실수: 일반 작업이 엉뚱한 기준 브랜치를 받거나, 기록이 깨졌을 때 기본 브랜치로 넘어가는 것.
[[ "$(goal "$R" base-branch)" == main && "$(cd "$(goal "$R" base-checkout)" && pwd -P)" == "$R" ]]
ok $(( $? == 0 )) "기본 체크아웃: 기준 브랜치 main, 기준 체크아웃 = 기본 체크아웃"
[[ "$(goal "$LOOP" base-branch)" == goal/demo && "$(cd "$(goal "$LOOP" base-checkout)" && pwd -P)" == "$LOOP" ]]
ok $(( $? == 0 )) "루프 체크아웃: 기준 브랜치 goal/demo, 기준 체크아웃 = 루프 체크아웃"
mkdir -p "$T/orphan/rd-workflow-workspace/.lifecycle" && git -C "$T/orphan" init -q -b main \
  && printf 'schema=1\nfr-branch=fr/x\ntarget-branch=goal/nope\n' > "$T/orphan/rd-workflow-workspace/.lifecycle/task-state"
o_rc=0; o_out="$( cd "$T/orphan" && bash -c "source '$SCRIPT_DIR/lifecycle/_lifecycle_common.sh'; get_default_branch" 2>&1 )" || o_rc=$?
[[ "$o_rc" -ne 0 ]] && has "$o_out" "루프의 기록이 없습니다"
ok $(( $? == 0 )) "루프 기록 없는 target-branch → get_default_branch 가 실패(기본 브랜치로 넘어가지 않음)" "rc=$o_rc out=$o_out"

# 루프 시작 뒤 기본 브랜치에 더한 커밋(인수 ② 의 대상).
printf 'm\n' > "$R/m.txt"; git -C "$R" add m.txt && git -C "$R" commit -q -m "main-after-start" && git -C "$R" push -q origin main
MAFTER="$(git -C "$R" rev-parse main)"

echo "== T3 promote — --target-branch =="
# 없으면 새는 실수: 대상 누락이 기본 브랜치 착수로 이어지는 것.
p_rc=0; p_out="$(promote "$LOOP" --short-title lfx --size small --source-fr - 2>&1)" || p_rc=$?
[[ "$p_rc" -ne 0 ]] && has "$p_out" "--target-branch goal/demo 가 필요합니다" && ! git -C "$R" show-ref --verify --quiet refs/heads/fr/lfx
ok $(( $? == 0 )) "루프 체크아웃에서 --target-branch 없이 → 중단, 브랜치 없음" "rc=$p_rc out=$p_out"
p_rc=0; p_out="$(promote "$R" --short-title lfx --size small --source-fr - --target-branch goal/demo 2>&1)" || p_rc=$?
[[ "$p_rc" -ne 0 ]] && has "$p_out" "루프 체크아웃에서만" && ! git -C "$R" show-ref --verify --quiet refs/heads/fr/lfx
ok $(( $? == 0 )) "기본 체크아웃에서 --target-branch → 중단, 브랜치 없음" "rc=$p_rc out=$p_out"
p_rc=0; p_out="$(promote "$LOOP" --short-title lfx --size small --source-fr - --target-branch goal/other 2>&1)" || p_rc=$?
[[ "$p_rc" -ne 0 ]] && has "$p_out" "다릅니다" && ! git -C "$R" show-ref --verify --quiet refs/heads/fr/lfx
ok $(( $? == 0 )) "루프 체크아웃에서 다른 --target-branch → 중단" "rc=$p_rc out=$p_out"
LTIP="$(git -C "$R" rev-parse goal/demo)"
p_rc=0; p_out="$(promote "$LOOP" --short-title lf1 --size small --source-fr - --target-branch goal/demo 2>&1)" || p_rc=$?
W1="$R/.worktrees/lf1"
[[ "$p_rc" -eq 0 && "$(git -C "$R" merge-base fr/lf1 goal/demo)" == "$LTIP" && "$(tsfield "$W1" target-branch)" == goal/demo \
   && "$(tsfield "$W1" base-commit)" == "$LTIP" ]] && grep -q $'^slug=lf1\t.*target-branch=goal/demo' "$COMMON/rd-workflow/tasks.local" \
  && awk -F'\t' '$2=="lf1" && $3=="promoted"{f=1} END{exit !f}' "$GD/frs.tsv" && [[ "$(rmain fr/lf1)" == none ]] \
  && ! git -C "$R" merge-base --is-ancestor "$MAFTER" fr/lf1
ok $(( $? == 0 )) "루프 체크아웃에서 맞는 --target-branch → 루프 브랜치 끝에서 갈라짐, 대상 기록 셋, 원격 fr 브랜치 없음" "rc=$p_rc out=$p_out"
p_rc=0; p_out="$(promote "$R" --short-title reg1 --size small --source-fr - 2>&1)" || p_rc=$?
[[ "$p_rc" -eq 0 && -z "$(tsfield "$R/.worktrees/reg1" target-branch)" && "$(git -C "$R" merge-base fr/reg1 main)" == "$MAFTER" ]]
ok $(( $? == 0 )) "일반 작업 promote 는 종전과 같음(기본 브랜치에서 갈라지고 target-branch 없음)" "rc=$p_rc out=$p_out"
# /fr do 스크립트: 루프 체크아웃에서 상태 폴더가 루프 체크아웃 아래이고 handoff.py 가 대상 브랜치를 넘긴다.
sd="$( cd "$LOOP" && bash -c 'source rd-workflow/scripts/fr_do/_state.sh; fr_do_state_dir' )"
sm="$( cd "$R" && bash -c 'source rd-workflow/scripts/fr_do/_state.sh; fr_do_state_dir' )"
[[ "$(cd "$sd" && pwd -P)" == "$LOOP/rd-workflow-workspace/.lifecycle/fr-do" && "$(cd "$sm" && pwd -P)" == "$R/rd-workflow-workspace/.lifecycle/fr-do" ]]
ok $(( $? == 0 )) "/fr do 상태 폴더: 루프 체크아웃은 그 아래, 기본 체크아웃은 종전 위치" "loop=$sd main=$sm"
# FR 등록(/fr add 의 쓰기 단계 모사 뒤 rd task fr-register): 루프 체크아웃에서는 루프 브랜치에 커밋되고 기본 브랜치는 그대로다.
# 없으면 새는 실수: 루프가 등록한 FR 이 기본 브랜치에 커밋됨.
mkdir -p "$LOOP/rd-workflow-workspace/backlog/items"
printf '| 2026-01-01 | lf2 | 요약 lf2 | tooling | validated | - | [상세](items/2026-01-01-lf2.md) |\n' >> "$LOOP/$IDX"
printf '# 2026-01-01 lf2\n- status: validated\n- related context: 목표 루프 demo — 기여 기준: C2\n' > "$LOOP/rd-workflow-workspace/backlog/items/2026-01-01-lf2.md"
printf -- '---\nstage: fr\nshort-title: lf2\n---\n\n## 원본 입력\nx\n' > "$LOOP/rd-workflow-workspace/raw-captures/2026-01-01-fr-lf2.md"
MREG="$(git -C "$R" rev-parse main)"
fr_out="$( cd "$LOOP" && bash "$RD" task fr-register --slug lf2 2>&1 )"
[[ "$(printf '%s\n' "$fr_out" | sed -n 1p)" == "result=committed branch=goal/demo commit="* ]] \
  && git -C "$R" cat-file -e "goal/demo:rd-workflow-workspace/backlog/items/2026-01-01-lf2.md" 2>/dev/null \
  && [[ "$(git -C "$R" rev-parse main)" == "$MREG" && -z "$(git -C "$LOOP" status --porcelain)" ]]
ok $(( $? == 0 )) "rd task fr-register(루프 체크아웃): 루프 브랜치에 등록 커밋, 기본 브랜치는 그대로" "out=$fr_out status=$(git -C "$LOOP" status --porcelain | tr '\n' ';')"
# 없으면 새는 실수: 루프 탭의 고르기가 기본 체크아웃의 FR 목록을 읽음. 바이너리가 없는 플랫폼에서도 보도록 기준 알림(stderr)으로 판정한다.
pk_out="$( cd "$R" && bash "$LOOP/rd-workflow/scripts/fr_do/pick.sh" --mode headless 2>&1 >/dev/null )"
has "$pk_out" "기본 체크아웃이 아니라 $LOOP 의 FR 목록을 읽습니다"
ok $(( $? == 0 )) "루프 체크아웃의 pick.sh: --root 없이 루프 체크아웃을 기준으로 삼고 경로를 알림" "out=$pk_out"
printf '{"wave":"w1","why":"테스트로 띄웠습니다.","streams":[{"slug":"lf2","title":"두 번째 루프 작업","frs":["2026-01-01-lf2"],"owns":"x","owns_paths":["x"],"notes":"- 메모"}]}\n' > "$T/spec.json"
h_rc=0; h_out="$( cd "$LOOP" && python3 -I rd-workflow/scripts/fr_do/handoff.py "$T/spec.json" --launch 2>&1 )" || h_rc=$?
W2="$R/.worktrees/lf2"; HF="$LOOP/rd-workflow-workspace/.lifecycle/fr-do/waves/w1/handoff-lf2.md"
[[ "$h_rc" -eq 0 && "$(tsfield "$W2" target-branch 2>/dev/null)" == goal/demo && -f "$HF" ]] && grep -q '목표 루프 `demo` 의 작업입니다' "$HF" \
  && grep -q "대상 브랜치는 .goal/demo." "$HF" && grep -q "$GD/criteria.tsv" "$HF"
ok $(( $? == 0 )) "handoff.py --launch(루프 체크아웃): promote 에 대상 브랜치를 넘기고 인계에 루프 줄을 넣음" "rc=$h_rc out=$h_out"

echo "== T7 검사와 독립 검증 — rd goal check·gate =="
# 없으면 새는 실수: 회귀를 넣는 FR 이 병합됨, 기준이 몰래 바뀜, 실제 병합 결과와 다른 트리를 검사.
gout "$LOOP" check --record tip
[[ "$g_rc" -eq 1 ]] && has "$g_out" "기준 2개 중 0개 충족 (보호 검사 2개 중 2개 통과)" && [[ "$(git -C "$R" worktree list | wc -l | tr -d ' ')" == 5 ]]
ok $(( $? == 0 )) "check: 기준별 통과·실패와 요약, 검사용 체크아웃을 남기지 않음" "rc=$g_rc out=$g_out"
cp "$GD/criteria.tsv" "$T/crit.keep"; printf 'C9\tgoal\texit:0\t5\ttrue\t몰래 더한 기준\n' >> "$GD/criteria.tsv"
gout "$LOOP" check
[[ "$g_rc" -eq 3 ]] && has "$g_out" "잠근 뒤 바뀌었습니다"
ok $(( $? == 0 )) "기준 파일이 잠근 뒤 바뀌면 검사하지 않고 종료 코드 3" "rc=$g_rc out=$g_out"
cp "$T/crit.keep" "$GD/criteria.tsv"
work lf1 src-lf1.txt
gout "$LOOP" gate lf1
F1="$(git -C "$R" rev-parse fr/lf1)"
[[ "$g_rc" -eq 0 ]] && has "$g_out" "GATE-OK lf1 $F1" && has "$g_out" "새로 통과한 기준: C1"
ok $(( $? == 0 )) "gate: 회귀 없는 작업 브랜치 → GATE-OK 와 새로 통과한 기준" "rc=$g_rc out=$g_out"
promote "$LOOP" --short-title lfbad --size small --source-fr - --target-branch goal/demo >/dev/null 2>&1
git -C "$R/.worktrees/lfbad" rm -q keep.txt && git -C "$R/.worktrees/lfbad" commit -q -m "구현: keep 삭제"
gout "$LOOP" gate lfbad
[[ "$g_rc" -eq 1 ]] && has "$g_out" "GATE-FAIL lfbad" && has "$g_out" "회귀: C3" && [[ "$(goal "$LOOP" fr lfbad failures)" == 1 ]]
ok $(( $? == 0 )) "gate: 통과하던 보호 검사를 깨는 작업 브랜치 → GATE-FAIL 과 실패 횟수 기록" "rc=$g_rc out=$g_out"

echo "== T4 발행과 인수 ①② — 일반 FR 과 루프 FR =="
# 없으면 새는 실수: 루프 병합이 기본 브랜치로 올라감, 대상이 섞임.
RM0="$(rmain main)"; LM0="$(git -C "$R" rev-parse main)"
archive "$W1"
LT1="$(git -C "$R" rev-parse goal/demo)"
[[ "$a_rc" -eq 0 ]] && log_has goal/demo "^merge: lf1 (archive)" && [[ "$(rmain goal/demo)" == "$LT1" ]]
ok $(( $? == 0 )) "루프 FR 발행: 루프 체크아웃에서 병합하고 루프 브랜치를 원격에 올림" "rc=$a_rc out=$(printf '%s' "$a_out" | tail -15)"
[[ "$(git -C "$R" rev-parse main)" == "$LM0" && "$(rmain main)" == "$RM0" ]] && ! git -C "$R" merge-base --is-ancestor "$MAFTER" goal/demo
ok $(( $? == 0 )) "루프 FR 발행 뒤 기본 브랜치의 로컬·원격 끝이 그대로이고, 루프 시작 뒤 main 에 더한 커밋이 루프 이력에 없음(인수 ②)"
[[ "$(git -C "$R" show goal/demo:rd-workflow-workspace/.lifecycle/task-state | grep -c '^target-branch=')" == 0 ]] \
  && awk -F'\t' '$2=="lf1" && $3=="merged"{f=1} END{exit !f}' "$GD/frs.tsv"
ok $(( $? == 0 )) "루프 FR 발행 뒤 루프 브랜치의 기준 task-state 에 target-branch 가 없고 루프 기록에 merged 가 남음" "frs=$(cat "$GD/frs.tsv" | tr '\t\n' ' ;')"
[[ -n "$(git --git-dir="$B" tag --list 'fr/*/lf1')" && "$(rmain fr/lf1)" == none ]] && has "$a_out" "Issue 를 닫지 않습니다"
ok $(( $? == 0 )) "루프 FR 발행: 원격에 발행 태그만 더 올라가고 fr 브랜치는 없음, Issue 는 닫지 않음" "tags=$(git --git-dir="$B" tag --list | tr '\n' ' ') out=$(printf '%s' "$a_out" | grep -n 'Issue' | head -3)"
# 정리(T11)의 기본 체크아웃 쪽: 발행을 마친 루프 작업을 기본 체크아웃이 지우지 않는다. 일반 작업 reg1 을 발행하기 전에 본다 —
#   뒤에 두면 점유를 판정할 수 있는 환경에서 이 실행이 reg1 을 정상 정리해, 루프 체크아웃 쪽 단언(T11)이 볼 대상이 사라진다.
tl_out="$( cd "$R" && bash "$RD" task list 2>&1 )"
[[ -d "$W1" ]] && git -C "$R" show-ref --verify --quiet refs/heads/fr/lf1 && has "$tl_out" "목표 루프(goal/demo) 작업이라 여기서 삭제하지 않음"
ok $(( $? == 0 )) "기본 체크아웃의 rd task list 는 발행을 마친 루프 작업을 지우지 않고 실행할 위치를 알림" "out=$(printf '%s' "$tl_out" | tail -8)"
work reg1 src-reg1.txt
archive "$R/.worktrees/reg1"
[[ "$a_rc" -eq 0 ]] && log_has main "^merge: reg1 (archive)" && ! log_has main "lf1" \
  && ! log_has goal/demo "reg1" && [[ "$(rmain main)" == "$(git -C "$R" rev-parse main)" && "$(rmain goal/demo)" == "$LT1" ]]
ok $(( $? == 0 )) "일반 FR 발행: 기본 브랜치에만 들어가고 루프 브랜치는 그대로(인수 ①)" "rc=$a_rc main=$(git -C "$R" log --format=%s -6 main | tr '\n' ';') goal=$(git -C "$R" log --format=%s -6 goal/demo | tr '\n' ';') rmain=$(rmain main) lmain=$(git -C "$R" rev-parse main) rgoal=$(rmain goal/demo) LT1=$LT1"
# 한 바퀴 검증의 나머지: 발행 뒤 다음 줄기의 병합은 단계 기록 파일에서 자동 해소 대상 충돌이 난다 — 독립 검증은 해소한 트리를 본다.
work lf2 marker.txt done
mt_rc=0; git -C "$R" merge-tree --write-tree goal/demo fr/lf2 >/dev/null 2>&1 || mt_rc=$?
gout "$LOOP" gate lf2
[[ "$mt_rc" -eq 1 && "$g_rc" -eq 0 ]] && has "$g_out" "GATE-OK lf2" && has "$g_out" "C4    guard pass"
ok $(( $? == 0 )) "gate: 자동 해소 대상 충돌이 있는 병합도 archive 와 같은 규칙으로 푼 트리를 검사(충돌 표시 없음)" "merge-tree rc=$mt_rc gate rc=$g_rc out=$g_out"

echo "== T6 큐 분리와 허가 대상 =="
# 없으면 새는 실수: 일반 호출 세션이 독립 검증 없이 루프 요청을 허가, 검사하지 않은 요청이 허가됨.
PQ="rd-workflow/scripts/lifecycle/publish_queue.sh"
pqf() { local d="$1"; shift; ( cd "$d" && project_root="$d" bash -c 'source "$1"; shift; eval "$@"' _ "$PQ" "$@" ); }
pq() { q_rc=0; q_out="$( cd "$1" && shift && bash "$PQ" "$@" 2>&1 )" || q_rc=$?; }
F2="$(git -C "$R" rev-parse fr/lf2)"; FB="$(git -C "$R" rev-parse fr/lfbad)"
pqf "$R/.worktrees/lfbad" "pq_set lfbad state=requested seq=100 head=$FB fr-branch=fr/lfbad worktree=$R/.worktrees/lfbad target-branch=goal/demo" >/dev/null
pqf "$W2" "pq_set lf2 state=requested seq=200 head=$F2 fr-branch=fr/lf2 worktree=$W2 target-branch=goal/demo" >/dev/null
[[ -f "$COMMON/rd-workflow/publish-queue-goal/demo/lf2.req" && ! -e "$COMMON/rd-workflow/publish-queue/lf2.req" ]]
ok $(( $? == 0 )) "루프 작업의 요청은 그 루프의 큐 폴더에만 생김"
pq "$R" next
[[ "$q_rc" -eq 1 ]] && has "$q_out" "허가할 요청 없음"
ok $(( $? == 0 )) "기본 체크아웃의 rd publish next 는 루프 요청을 보지 못함(허가할 요청 없음)" "rc=$q_rc out=$q_out"
pq "$LOOP" next --expect lf2 --head "$F2"
[[ "$q_rc" -eq 1 ]] && has "$q_out" "가장 앞의 요청은 lfbad"
ok $(( $? == 0 )) "next --expect: 가장 앞 요청이 다른 작업이면 허가하지 않음" "rc=$q_rc out=$q_out"
pq "$LOOP" cancel lfbad
pq "$LOOP" next --expect lf2 --head "$FB"
[[ "$q_rc" -eq 1 ]] && has "$q_out" "기대한 커밋"
ok $(( $? == 0 )) "next --head: 요청의 head 가 검사한 커밋과 다르면 허가하지 않음" "rc=$q_rc out=$q_out"
pq "$LOOP" next --expect lf2 --head "$F2"
[[ "$q_rc" -eq 0 ]] && has "$q_out" "허가했습니다: lf2"
ok $(( $? == 0 )) "루프 체크아웃의 next --expect·--head 가 맞으면 허가" "rc=$q_rc out=$q_out"
pq "$LOOP" cancel lf2

echo "== T5 대상 대조 — 누락·불일치 중단 =="
# 없으면 새는 실수: 기록이 빠진 발행이 기본 브랜치로 감.
LM1="$(git -C "$R" rev-parse main)"; LT2="$(git -C "$R" rev-parse goal/demo)"
archive "$R" --task lf2
[[ "$a_rc" -ne 0 ]] && has "$a_out" "대상 브랜치는 goal/demo" && [[ "$(git -C "$R" rev-parse main)" == "$LM1" ]]
ok $(( $? == 0 )) "기본 체크아웃에서 루프 작업 발행 → 병합 전 중단" "rc=$a_rc out=$a_out"
promote "$R" --short-title reg2 --size small --source-fr - >/dev/null 2>&1; work reg2 src-reg2.txt
archive "$LOOP" --task reg2
[[ "$a_rc" -ne 0 ]] && has "$a_out" "대상 브랜치 기록이 없는 작업" && [[ "$(git -C "$R" rev-parse goal/demo)" == "$LT2" ]]
ok $(( $? == 0 )) "루프 체크아웃에서 target-branch 없는 작업 발행 → 병합 전 중단" "rc=$a_rc out=$a_out"
git -C "$R" branch fr/orphan goal/demo
archive "$R" --fr-branch fr/orphan
[[ "$a_rc" -ne 0 ]] && has "$a_out" "루프 브랜치 goal/demo 에만 있는 커밋" && [[ "$(git -C "$R" rev-parse main)" == "$LM1" ]]
ok $(( $? == 0 )) "기록 없이 루프 브랜치에서 갈라진 작업을 기본 브랜치로 발행 → 구조 검사로 중단" "rc=$a_rc out=$a_out"

echo "== T6b 큐 경유 한 바퀴 — request → grant_check → gate → next → run =="
# 없으면 새는 실수: 큐를 거친 루프 발행이 기본 브랜치를 건드리거나, 발행 결과 판정이 기본 브랜치를 봐서 실패로 기록됨.
QBIN="$T/qbin"; mkdir -p "$QBIN"
cat > "$QBIN/herdr" <<'QH_EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "agent list") printf '{"id":"cli:agent:list","result":{"agents":[{"pane_id":"wX:p1","tab_id":"t","name":"n","agent_status":"working"}]}}' ;;
esac
exit 0
QH_EOF
chmod +x "$QBIN/herdr"
awk '{ if (index($0,"status=")==1) print "status=아카이브 보류"; else print }' "$W2/rd-workflow-workspace/.lifecycle/task-state" > "$T/ts2" \
  && cp "$T/ts2" "$W2/rd-workflow-workspace/.lifecycle/task-state"
git -C "$W2" add -A && git -C "$W2" commit -q -m "chore: lf2 아카이브 보류"
F2="$(git -C "$R" rev-parse fr/lf2)"
pqf "$W2" "tasks_index_upsert lf2 launch=ok caller-backend=herdr caller-id=wX:p1" >/dev/null
pqf "$W2" "pq_beat watch" >/dev/null
RM1="$(rmain main)"; LM2="$(git -C "$R" rev-parse main)"
q_rc=0; q_out="$( cd "$W2" && PATH="$QBIN:$PATH" bash "$RD" publish request --force-skip-review-check "테스트" --basis "테스트" 2>&1 )" || q_rc=$?
[[ "$q_rc" -eq 0 && -f "$COMMON/rd-workflow/publish-queue-goal/demo/lf2.req" ]] \
  && [[ "$(pqf "$W2" "pq_get lf2 target-branch")" == goal/demo && "$(pqf "$W2" "pq_get lf2 head")" == "$F2" ]]
ok $(( $? == 0 )) "rd publish request(루프 작업): 그 루프의 큐에 요청이 생기고 target-branch 가 기록됨" "rc=$q_rc out=$q_out"
gc_out="$( cd "$LOOP" && bash rd-workflow/scripts/fr_do/grant_check.sh lf2 2>&1 )"
gout "$LOOP" gate lf2
has "$gc_out" "GRANT-OK lf2" && [[ "$g_rc" -eq 0 ]] && has "$g_out" "GATE-OK lf2 $F2"
ok $(( $? == 0 )) "루프 체크아웃의 grant_check 와 gate 가 루프 브랜치를 기준으로 통과" "grant=$gc_out gate rc=$g_rc out=$g_out"
pq "$LOOP" next --expect lf2 --head "$F2"; n_rc=$q_rc; n_out="$q_out"
# 큐는 발행에 들어갈 때 ps 로 자기 프로세스 그룹을 기록하고, 못 읽으면 진입을 거부한다(publish_queue.sh). ps 를 쓸 수 없는
#   환경(샌드박스)에서는 발행 단언을 건너뛴다 — test_publish_queue.sh 의 pq_env_skip 과 같은 판정.
GT_PS_OK=0; ps -o pgid= -p $$ >/dev/null 2>&1 && GT_PS_OK=1
if [[ "$GT_PS_OK" -eq 1 ]]; then
  q_rc=0; q_out="$( cd "$W2" && PATH="$QBIN:$PATH" bash "$RD" publish run 2>&1 )" || q_rc=$?
  LT3="$(git -C "$R" rev-parse goal/demo)"
  [[ "$n_rc" -eq 0 && "$q_rc" -eq 0 ]] && log_has goal/demo "^merge: lf2 (archive)" \
    && [[ "$(rmain goal/demo)" == "$LT3" && "$(git -C "$R" rev-parse main)" == "$LM2" && "$(rmain main)" == "$RM1" ]]
  ok $(( $? == 0 )) "rd publish next·run(루프 작업): 루프 브랜치에만 병합·push 하고 기본 브랜치 로컬·원격은 그대로" "next rc=$n_rc out=$n_out run rc=$q_rc out=$(printf '%s' "$q_out" | tail -12)"
  [[ "$(pqf "$W2" "pq_get lf2 state")" == done && "$(pqf "$W2" "pq_get lf2 result-main")" == "$LT3" ]] \
    && awk -F'\t' '$2=="lf2" && $3=="merged"{f=1} END{exit !f}' "$GD/frs.tsv"
  ok $(( $? == 0 )) "큐가 발행 결과를 루프 브랜치 기준으로 성공으로 기록하고 루프 기록에 merged 가 남음" "state=$(pqf "$W2" "pq_get lf2 state") reason=$(pqf "$W2" "pq_get lf2 reason")"
else
  [[ "$n_rc" -eq 0 && "$(pqf "$W2" "pq_get lf2 state")" == granted ]]
  ok $(( $? == 0 )) "rd publish next --expect --head(루프 작업): 독립 검증을 통과한 요청을 허가" "next rc=$n_rc out=$n_out"
  printf 'env-skip: test_goal_loop 큐 경유 발행(rd publish run) — ps 를 쓸 수 없는 환경(프로세스 그룹 확인 불가)\n' >&2
fi

echo "== T11 정리 — rd task list =="
# 없으면 새는 실수: 루프 작업이 정리되지 않아 마감이 반복 실패, 다른 문맥의 worktree 를 지움.
#   기본 체크아웃 쪽(루프 작업을 지우지 않음)은 T4 에서 lf1 발행 직후에 봤다. 여기서는 루프 체크아웃 쪽만 본다.
tl_out="$( cd "$LOOP" && bash "$RD" task list 2>&1 )"
if [[ ! -d "$W1" ]] && ! git -C "$R" show-ref --verify --quiet refs/heads/fr/lf1 && [[ -d "$R/.worktrees/reg2" ]]; then
  pass "루프 체크아웃의 rd task list 는 발행을 마친 루프 작업의 worktree·브랜치를 정리하고 일반 작업은 두어 둠"
elif grep -q '정리 보류: lf1 — 점유 판정불가' <<<"$tl_out" && ! occ_env_judgeable && [[ -d "$W1" && -d "$R/.worktrees/reg2" ]]; then
  # 기준 체크아웃 판정은 지나 점유 확인까지 갔다. 점유를 판정할 수 없는 환경(샌드박스)이라 삭제만 보류됐다.
  printf 'env-skip: test_goal_loop 루프 체크아웃의 지연 정리 — 점유 판정을 할 수 없는 환경\n' >&2
else
  fail "루프 체크아웃의 rd task list 는 발행을 마친 루프 작업의 worktree·브랜치를 정리하고 일반 작업은 두어 둠 — out=$(printf '%s' "$tl_out" | tail -12)"
fi
has "$tl_out" "정리 보류: reg1 — 기본 체크아웃이 아닌 worktree 에서 실행되어 삭제하지 않음" && [[ -d "$R/.worktrees/reg1" ]] \
  && git -C "$R" show-ref --verify --quiet refs/heads/fr/reg1
ok $(( $? == 0 )) "루프 체크아웃의 rd task list 는 발행을 마친 일반 작업을 지우지 않음" "out=$(printf '%s' "$tl_out" | tail -6)"

echo "== T9 상태(본 줄기) — rd goal status =="
gout "$LOOP" status
lf2_last=merged; [[ "$GT_PS_OK" -eq 1 ]] || lf2_last=gate-pass   # 큐 경유 발행을 건너뛴 환경에서는 lf2 의 마지막 사건이 독립 검증 통과다
has "$g_out" "단계: started" && has "$g_out" "바퀴: 0/3" && has "$g_out" "lf1 / merged / 0" && has "$g_out" "lf2 / ${lf2_last} / 0" && has "$g_out" "lfbad / gate-fail / 1" && has "$g_out" "마지막 검사: gate:lf2"
ok $(( $? == 0 )) "status: 단계·바퀴·FR 별 마지막 사건과 실패 횟수·마지막 검사" "out=$g_out"

echo "== T10 루프 탭 기동 — rd goal launch =="
# 없으면 새는 실수: 루프 탭이 자식 세션 표시를 받아 줄기를 띄우지 못함.
HLOG="$T/herdr.log"; : > "$HLOG"
FAKEBIN="$T/bin"; mkdir -p "$FAKEBIN"
cat > "$FAKEBIN/herdr" <<HERDR_EOF
#!/usr/bin/env bash
printf 'herdr %s | RD_CHILD_SESSION=%s\n' "\$*" "\${RD_CHILD_SESSION:-}" >> "$HLOG"
case "\$1 \$2" in
  "tab create") printf '{"result":{"pane":{"pane_id":"p9"},"tab":{"tab_id":"t9"}}}\n' ;;
esac
exit 0
HERDR_EOF
chmod +x "$FAKEBIN/herdr"
l_rc=0; l_out="$( cd "$R" && PATH="$FAKEBIN:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= bash "$RD" goal launch demo 2>&1 )" || l_rc=$?
[[ "$l_rc" -eq 0 ]] && has "$l_out" "LAUNCH ok goal-demo" && grep -q -- "tab create .*--cwd $LOOP --label goal-demo" "$HLOG" \
  && ! grep -q -- "--env RD_CHILD_SESSION" "$HLOG" && grep -q "agent start goal-demo --kind claude --pane p9" "$HLOG" \
  && grep -q "agent prompt goal-demo goal-loop skill 로 목표 루프 demo 을 이어서 진행해 주십시오" "$HLOG"
ok $(( $? == 0 )) "launch: 루프 체크아웃에 탭을 만들고 자식 세션 표시 없이 세션을 시작해 이어 갈 말을 보냄" "rc=$l_rc out=$l_out log=$(cat "$HLOG")"
: > "$HLOG"
l_out="$( cd "$R" && PATH="$FAKEBIN:$PATH" HERDR_ENV=1 RD_CHILD_SESSION=1 bash "$RD" goal launch demo 2>&1 )"
l2_out="$( cd "$R" && PATH="$FAKEBIN:$PATH" HERDR_ENV= RD_CHILD_SESSION= bash "$RD" goal launch demo 2>&1 )"
has "$l_out" "LAUNCH none" && has "$l2_out" "LAUNCH none" && has "$l2_out" "입력할 말:" && [[ ! -s "$HLOG" ]]
ok $(( $? == 0 )) "launch: 자식 세션이거나 herdr 밖이면 띄우지 않고 여는 명령과 입력할 말을 보임" "child=$l_out noherdr=$l2_out"

side_collect

echo "== 결과: PASS=$PASS FAIL=$FAIL =="
DONE=1
[[ $FAIL -eq 0 ]]
