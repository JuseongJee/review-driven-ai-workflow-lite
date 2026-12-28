#!/usr/bin/env bash
# promote.sh --autopilot — 표식이 세션 기동 전에 놓이고, 플래그가 없거나 dry-run 이면 놓이지 않는다.
# 실제 herdr 는 부르지 않는다(RD_LAUNCH_STUB 대역, HERDR_ENV 비움).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PASS=0; FAIL=0
fail() { FAIL=$((FAIL+1)); printf '  FAIL: %s\n' "$1" >&2; }
pass() { PASS=$((PASS+1)); printf '  PASS: %s\n' "$1"; }
# 실제 세션 기동 차단: herdr·herdr app(HC_TERMINAL_ID) 판정을 모두 끈다.
export HERDR_ENV=
export HC_TERMINAL_ID=
export ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE=
export RD_CHILD_SESSION=1
# 감시 데몬: 이 파일을 직접 불러도 임시 저장소를 실제 사용자 데몬에 등록하지 않게 끈다(self_test.sh 를 거치면 이미 꺼져 있다).
export RD_WATCHD_DISABLE=1
# 제품의 짧은 호출 상한(기본 5초)을 풀어 둔다. 대역은 늘 바로 끝나는데, 지연으로 늦으면 제품이 조회를 끊어 probe=unknown 이 된다.
export RD_LAUNCH_TIMEOUT=600
source "$SCRIPT_DIR/_lifecycle_common.sh"

RLREPO="$(mktemp -d)" || { echo "test_promote_autopilot.sh: 임시 디렉터리 생성 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$RLREPO" && -d "$RLREPO" ]] || { echo "test_promote_autopilot.sh: 임시 디렉터리 경로 검증 실패" >&2; exit 1; }
RLREPO="$(cd "$RLREPO" && pwd -P)"
trap 'rm -rf "$RLREPO"' EXIT
mkdir -p "$RLREPO/rd-workflow"
cp -R "$SCRIPT_DIR/.." "$RLREPO/rd-workflow/scripts"
git -C "$RLREPO" init -q -b main
git -C "$RLREPO" config user.email t@t && git -C "$RLREPO" config user.name t
mkdir -p "$RLREPO/rd-workflow-workspace/.lifecycle" "$RLREPO/rd-workflow-workspace/backlog/items"
printf '.worktrees/\n' > "$RLREPO/.gitignore"
emit_current_task_baseline > "$RLREPO/CURRENT_TASK.md"
printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=null\n' \
  > "$RLREPO/rd-workflow-workspace/.lifecycle/task-state"
printf '# Change Request\n\n## Source FR\n-\n' > "$RLREPO/REQUEST.md"
git -C "$RLREPO" add -A && git -C "$RLREPO" commit -q -m seed

# 기동 대역 — 불리는 시점(기동 직전)에 자식 worktree 의 driver check rc 를 기록한다.
RC_FILE="$RLREPO/check-rc"
STUB="$RLREPO/stub-launch.sh"
cat > "$STUB" <<STUBEOF
#!/usr/bin/env bash
rc=0
bash "\$1/rd-workflow/scripts/autopilot_driver.sh" check >/dev/null 2>&1 || rc=\$?
printf '%s' "\$rc" > "$RC_FILE"
printf 'ok\n'
STUBEOF
chmod +x "$STUB"
PROMOTE="$RLREPO/rd-workflow/scripts/lifecycle/promote.sh"

# 1) --autopilot: 기동 시점에 표식이 이미 있고, 결과 줄이 ok
out="$(RD_LAUNCH_STUB="$STUB" bash "$PROMOTE" --short-title ap1 --size large --source-fr - --autopilot 2>&1)" || true
[[ "$(cat "$RC_FILE" 2>/dev/null)" == "0" && "$out" == *"promote: autopilot 표식 — ok"* ]] \
  && pass "--autopilot 은 기동 전에 표식을 둔다(check rc 0 + ok 줄)" || fail "--autopilot 표식: rc=$(cat "$RC_FILE" 2>/dev/null) out=$out"

# 2) 플래그 없음: 표식 없음
rm -f "$RC_FILE"
out="$(RD_LAUNCH_STUB="$STUB" bash "$PROMOTE" --short-title ap2 --size large --source-fr - 2>&1)" || true
[[ "$(cat "$RC_FILE" 2>/dev/null)" == "1" && "$out" != *"autopilot 표식"* ]] \
  && pass "플래그가 없으면 표식을 두지 않는다(check rc 1)" || fail "플래그 없음: rc=$(cat "$RC_FILE" 2>/dev/null) out=$out"

# 3) --autopilot --dry-run: 표식 없음 + 예정 문구
gcd="$(git -C "$RLREPO" rev-parse --path-format=absolute --git-common-dir)"
out="$(RD_LAUNCH_STUB="$STUB" bash "$PROMOTE" --short-title ap3 --size large --source-fr - --autopilot --dry-run 2>&1)" || true
[[ ! -e "$gcd/rd-workflow/autopilot-driver.ap3" && "$out" == *"(dry-run) autopilot 표식을 기동 전에 둘 예정입니다."* ]] \
  && pass "--dry-run 은 표식을 두지 않고 예정만 출력한다" || fail "dry-run: out=$out"

# T10) 기동 백엔드 기록 (change spec D2) — 예약 시점에 색인의 launch-backend 가 기록되고, 생존 조회가
#      그 값을 따라가는지. 기록 누락은 중단된 기동을 올바른 대상으로 복구하지 못하게 만든다.
#      hc 대역은 `hc get` 응답만 흉내낸다(시나리오는 $HCDIR/scn, live-same 의 cwd 는 HC_STUB_CWD).
HCDIR="$RLREPO/hcstub"; mkdir -p "$HCDIR"
cat > "$HCDIR/hc" <<'STUBEOF'
#!/usr/bin/env bash
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "$(cat "$dir/scn")" in
  live-same) printf '{"state":"live","cwd":"%s","turn":1,"status":{"state":"done"}}' "${HC_STUB_CWD:-}" ;;
  finished)  printf '{"state":"finished","cwd":"%s","turn":1,"exit_code":0}' "${HC_STUB_CWD:-}" ;;
esac
STUBEOF
chmod +x "$HCDIR/hc"
BKFILE="$RLREPO/backend-at-launch"
STUB_HC="$RLREPO/stub-launch-hc.sh"
cat > "$STUB_HC" <<STUBEOF
#!/usr/bin/env bash
cd "\$1" && source "\$1/rd-workflow/scripts/lifecycle/_tasks_index.sh" \
  && tasks_index_get "\$2" launch-backend > "$BKFILE" 2>/dev/null
printf 'ok\n'
STUBEOF
chmod +x "$STUB_HC"
t10_promote() {  # <slug> [env...]
  local slug="$1"; shift
  : > "$BKFILE"
  ( cd "$RLREPO" && env HERDR_ENV= RD_CHILD_SESSION= HC_TERMINAL_ID=t6 "$@" PATH="$HCDIR:$PATH" RD_LAUNCH_STUB="$STUB_HC" \
      bash "$PROMOTE" --short-title "$slug" --size large --source-fr - >/dev/null 2>&1 ) || true
}
idx_get() { ( cd "$RLREPO" && source "$RLREPO/rd-workflow/scripts/lifecycle/_tasks_index.sh" && tasks_index_get "$1" "$2" 2>/dev/null ); }

# a) 기동 시점(예약 뒤·결과 기록 전)에 이미 hc 가 기록돼 있고, promote 뒤에도 남는다
printf 'finished' > "$HCDIR/scn"
t10_promote hcb1
[[ "$(cat "$BKFILE")" == "hc" ]] && pass "T10-a: 기동 시점 색인 launch-backend=hc" || fail "예약 시점 백엔드 없음: [$(cat "$BKFILE")]"
[[ "$(idx_get hcb1 launch-backend)" == "hc" ]] && pass "T10-a: promote 뒤에도 launch-backend=hc" || fail "promote 뒤 백엔드 기록 없음: [$(idx_get hcb1 launch-backend)]"
# a2) 33자 이상 slug 를 hc 로 기동하면 잘린 이름 문구가 hc 명령을 짚는다 (resume-name spec C6-6)
printf 'finished' > "$HCDIR/scn"
hc_long_out="$( cd "$RLREPO" && env HERDR_ENV= RD_CHILD_SESSION= HC_TERMINAL_ID=t6 PATH="$HCDIR:$PATH" RD_LAUNCH_STUB="$STUB_HC" \
    bash "$PROMOTE" --short-title hclong-abcdefghij-abcdefghij-abcdefghij --size large --source-fr - 2>&1 )" || true
[[ "$hc_long_out" == *"promote: slug 가 32자를 넘어 hc 세션 이름은 hclong-"*"hc get·attach 에는 이 이름을 씁니다."* ]] \
  && pass "T10-a2: hc 시작 경고" || fail "hc 시작 경고 없음: $hc_long_out"
[[ "$hc_long_out" == *"promote: hc 세션 이름 — hclong-"* ]] \
  && pass "T10-a2: hc 기동 결과 뒤 이름 줄" || fail "hc 이름 줄 없음: $hc_long_out"
[[ "$hc_long_out" != *"herdr 에이전트 이름"* ]] \
  && pass "T10-a2: hc 기동에는 herdr 이름 문구가 없다" || fail "hc 기동에 herdr 문구: $hc_long_out"
# b) hc 종료 세션은 rollback 의 생존 가드가 dead 로 보고 통과시킨다 (probe 가 기록된 백엔드로 조회)
rc=0
out="$( cd "$RLREPO" && env HERDR_ENV= HC_TERMINAL_ID=t6 HC_STUB_CWD="$RLREPO/.worktrees/hcb1" PATH="$HCDIR:$PATH" bash "$RLREPO/rd-workflow/scripts/lifecycle/promote_rollback.sh" --task hcb1 2>&1 )" || rc=$?
[[ "$rc" -eq 0 && "$out" == *"이미 종료된 것으로 확인됐습니다"* ]] && pass "T10-b: hc 종료 세션 rollback 통과" || fail "rollback hc 종료 판정: rc=$rc out=$out"
# c) hc 살아 있는 세션은 rollback 이 거부한다
printf 'live-same' > "$HCDIR/scn"
t10_promote hcb2
rc=0
out="$( cd "$RLREPO" && env HERDR_ENV= HC_TERMINAL_ID=t6 HC_STUB_CWD="$RLREPO/.worktrees/hcb2" PATH="$HCDIR:$PATH" bash "$RLREPO/rd-workflow/scripts/lifecycle/promote_rollback.sh" --task hcb2 2>&1 )" || rc=$?
[[ "$rc" -ne 0 && "$out" == *"probe=alive"* ]] && pass "T10-c: hc 살아 있는 세션 rollback 거부" || fail "살아 있는 세션 rollback: rc=$rc out=$out"
# d) 자식 세션(RD_CHILD_SESSION)은 none 으로 기록한다 — 이전 기동의 값을 덮어쓰기 위해서다
t10_promote hcb3 RD_CHILD_SESSION=1
[[ "$(idx_get hcb3 launch-backend)" == "none" ]] && pass "T10-d: 자식 세션은 launch-backend=none" || fail "자식 세션 기록: [$(idx_get hcb3 launch-backend)]"

# T6) 호출 세션 식별·탭 기록·watch 안내 (change spec D2·D9) — 색인은 위 임시 저장소($RLREPO)의 것만 쓴다.
#     herdr 대역은 PATH 에 두기만 한다(백엔드 판정용). 실제 기동은 RD_LAUNCH_STUB 이 대신한다.
HDIR="$RLREPO/herdrstub"; mkdir -p "$HDIR"
printf '#!/usr/bin/env bash\nexit 0\n' > "$HDIR/herdr"; chmod +x "$HDIR/herdr"
STUB_TAB="$RLREPO/stub-launch-tab.sh"
cat > "$STUB_TAB" <<'STUBEOF'
#!/usr/bin/env bash
[[ -n "${RD_LAUNCH_META_FILE:-}" ]] && printf 'launch-tab=wS:t1\n' > "$RD_LAUNCH_META_FILE"
printf 'ok\n'
STUBEOF
chmod +x "$STUB_TAB"
t6_promote() {  # <slug> [env...]
  local slug="$1"; shift
  ( cd "$RLREPO" && env HERDR_ENV=1 HERDR_PANE_ID=wS:p1 HC_TERMINAL_ID= RD_CHILD_SESSION= "$@" PATH="$HDIR:$PATH" RD_LAUNCH_STUB="$STUB_TAB" \
      bash "$PROMOTE" --short-title "$slug" --size large --source-fr - 2>&1 ) || true
}
# test_promote_records_caller_and_tab
out="$(t6_promote ct1)"
[[ "$(idx_get ct1 caller-backend)" == "herdr" && "$(idx_get ct1 caller-id)" == "wS:p1" && "$(idx_get ct1 launch-tab)" == "wS:t1" ]] \
  && pass "T6: 색인에 caller-backend·caller-id·launch-tab 기록" \
  || fail "T6 기록: backend=[$(idx_get ct1 caller-backend)] id=[$(idx_get ct1 caller-id)] tab=[$(idx_get ct1 launch-tab)]"
[[ "$out" == *"rd publish watch"* ]] && pass "T6: caller 모드 watch 안내 출력" || fail "T6 watch 안내 없음: $out"
# test_promote_child_no_caller
out="$(t6_promote ct2 RD_CHILD_SESSION=1)"
[[ -z "$(idx_get ct2 caller-id)" && "$out" != *"rd publish watch"* ]] \
  && pass "T6: 자식 세션은 caller-id 를 기록하지 않고 안내도 없다" || fail "T6 자식 세션: id=[$(idx_get ct2 caller-id)] out=$out"
# test_promote_auto_watch — publish_approval=auto 도 호출 세션이 있으면 큐를 거치므로 watch 안내를 낸다
#   (publish-auto-defect-record spec D5). 없으면 새는 실수: auto 프로젝트의 호출 세션이 감시를 띄우지 않아 작업 세션의
#   발행 요청이 허가되지 않습니다.
mkdir -p "$RLREPO/rd-workflow/config"
printf '{"publish_approval":"auto"}\n' > "$RLREPO/rd-workflow/config/workflow.json"
git -C "$RLREPO" add -A && git -C "$RLREPO" commit -q -m "auto"
out="$(t6_promote ct3)"
[[ "$out" == *"rd publish watch"* ]] && pass "T6: auto 모드 watch 안내 출력" || fail "T6 auto watch 안내 없음: $out"
git -C "$RLREPO" rm -q rd-workflow/config/workflow.json && git -C "$RLREPO" commit -q -m "auto 해제"

# T4) 깊이 1 제한 (change spec D6) — Orca 는 기동 자식에 env 를 못 넘기므로 세션 정체(launch-tab)로 자식을 판정한다.
#     RD_LAUNCH_STUB 은 쓰지 않는다(대역 기동은 자식 검사보다 먼저 실행돼 올바른 구현도 실패시킨다).
#     새 기동 여부는 기록용 orca 대역의 로그에서 `agent launch` 줄 수로 본다.
ODIR="$RLREPO/orcastub"; mkdir -p "$ODIR"
cat > "$ODIR/orca" <<'STUBEOF'
#!/usr/bin/env bash
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
printf '%s\n' "$*" >> "$dir/orca.log"
case "$1 $2" in
  "agent launch") printf '{"ok":true,"result":{"outcome":{"kind":"terminal","handle":"term_new","paneKey":"T:L"},"prompt":{"outcome":"handed-to-terminal"},"operationId":"op"}}\n' ;;
  "agent list")   printf '{"ok":true,"result":{"agents":[{"paneKey":"T:L","state":"done","lastAssistantMessage":"x"}]}}\n' ;;
esac
exit 0
STUBEOF
chmod +x "$ODIR/orca"
t4_promote() {  # <slug> <env...> — 출력은 $ODIR/out, 기동 횟수는 t4_launches
  local slug="$1"; shift
  : > "$ODIR/orca.log"
  ( cd "$RLREPO" && env HERDR_ENV= HC_TERMINAL_ID= RD_CHILD_SESSION= RD_LAUNCH_STUB= ORCA_TERMINAL_HANDLE= ORCA_AGENT_SESSION_ID= "$@" PATH="$ODIR:$PATH" \
      bash "$PROMOTE" --short-title "$slug" --size large --source-fr - > "$ODIR/out" 2>&1 ) || true
}
t4_launches() { grep -c '^agent launch' "$ODIR/orca.log" || true; }
t4_seed() {  # <slug> <backend> <tab>
  ( cd "$RLREPO" && source "$RLREPO/rd-workflow/scripts/lifecycle/_tasks_index.sh" \
    && tasks_index_upsert "$1" launch-backend="$2" launch-tab="$3" )
}
t4_seed t4par1 orca term_c1
t4_seed t4par2 orca structured-agent-session-s9
t4_seed t4par3 herdr term_c4
# a) 터미널 자식 — 기본 체크아웃에서 다른 slug 를 promote 해도 막힌다
t4_promote t4a ORCA_TERMINAL_HANDLE=term_c1
[[ "$(t4_launches)" == 0 && "$(idx_get t4a launch-backend)" == "none" && "$(cat "$ODIR/out")" == *"이미 자식 세션입니다(깊이 1 제한)"* ]] \
  && pass "T4-a: orca 터미널 자식은 기동을 건너뛴다" || fail "T4-a: launches=$(t4_launches) backend=[$(idx_get t4a launch-backend)] out=$(cat "$ODIR/out")"
# b) 채팅 자식
t4_promote t4b ORCA_AGENT_SESSION_ID=s9
[[ "$(t4_launches)" == 0 && "$(idx_get t4b launch-backend)" == "none" && "$(cat "$ODIR/out")" == *"이미 자식 세션입니다(깊이 1 제한)"* ]] \
  && pass "T4-b: orca 채팅 자식은 기동을 건너뛴다" || fail "T4-b: launches=$(t4_launches) backend=[$(idx_get t4b launch-backend)] out=$(cat "$ODIR/out")"
# c) 사용자가 손으로 연 세션(색인에 없는 정체)은 자식이 아니다
t4_promote t4c ORCA_TERMINAL_HANDLE=term_other
[[ "$(t4_launches)" == 1 && "$(idx_get t4c launch-backend)" == "orca" ]] \
  && pass "T4-c: 색인에 없는 orca 세션은 자식이 아니다" || fail "T4-c: launches=$(t4_launches) backend=[$(idx_get t4c launch-backend)] out=$(cat "$ODIR/out")"
# d) 같은 정체 값이어도 행의 launch-backend 가 orca 가 아니면 자식이 아니다
t4_promote t4d ORCA_TERMINAL_HANDLE=term_c4
[[ "$(t4_launches)" == 1 && "$(idx_get t4d launch-backend)" == "orca" ]] \
  && pass "T4-d: launch-backend 가 herdr 인 행은 자식 근거가 아니다" || fail "T4-d: launches=$(t4_launches) backend=[$(idx_get t4d launch-backend)] out=$(cat "$ODIR/out")"

printf 'promote_autopilot: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
