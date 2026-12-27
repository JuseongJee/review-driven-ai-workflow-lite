#!/usr/bin/env bash
# test_compete.sh — scripts/compete/compete.sh 의 기계적 단계: 줄기 띄우기·사전 검사·지시 보내기·재전달·같은 조건 측정·일회성 변이.
#   spec: rd-workflow-workspace/specs/base/2026-12-15-2005-multi-ai-compete-converge-spec.md 「검증 기준」, plan Task 2·3 의 C1~C6
#   herdr·gh·AI CLI 는 가짜 명령을 PATH 앞에 둡니다. 저장소는 임시 폴더의 clone 과 로컬 bare 원격이고,
#   원격 주소는 git@github.com:o/r.git 으로 적고 insteadOf 로 bare 원격에 잇습니다(gh 호스트 판정을 그대로 태우기 위함).
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CP="$SCRIPT_DIR/compete.sh"
PASS=0; FAIL=0
pass() { PASS=$((PASS + 1)); printf '  PASS: %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL: %s\n' "$1"; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/rd-test-compete.XXXXXX")" || { echo "test_compete: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT

# ---- 가짜 명령 ----
BIN="$TMP/bin"; mkdir -p "$BIN"
export HERDR_LOG="$TMP/herdr.log" HERDR_AGENTS="$TMP/agents.json"
: > "$HERDR_LOG"
cat > "$BIN/herdr" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$HERDR_LOG"
case "$1 $2" in
  "tab create") n="$(grep -c '^tab create' "$HERDR_LOG")"
    printf '{"result":{"root_pane":{"pane_id":"wT:p%s","tab_id":"wT:t%s"},"tab":{"tab_id":"wT:t%s"}}}\n' "$n" "$n" "$n" ;;
  "agent start") echo '{"result":{"agent":{"agent_status":"idle"}}}' ;;
  "agent prompt") echo '{"result":{"agent":{"agent_status":"working"}}}' ;;
  "agent list") if [[ -f "$HERDR_AGENTS" ]]; then cat "$HERDR_AGENTS"; else echo '{"result":{"agents":[]}}'; fi ;;
  *) exit 0 ;;
esac
EOF
printf '#!/usr/bin/env bash\ncase "$1 $2" in "auth status") exit 0 ;; *) exit 0 ;; esac\n' > "$BIN/gh"
for c in claude codex agy; do printf '#!/usr/bin/env bash\nexit 0\n' > "$BIN/$c"; done
chmod +x "$BIN"/*
# agy 가 없는 PATH — 실제 agy(예: /opt/homebrew/bin)가 보이지 않게 필요한 도구만 링크합니다.
BIN2="$TMP/bin2"; mkdir -p "$BIN2"
for c in herdr gh claude codex; do ln -s "$BIN/$c" "$BIN2/$c"; done
for c in git python3; do ln -s "$(command -v "$c")" "$BIN2/$c"; done
PATH2="$BIN2:/usr/bin:/bin:/usr/sbin:/sbin"
mkdir -p "$TMP/cxh" "$TMP/agyh"

agents() {  # agents <이름=상태>... → 가짜 herdr agent list 응답
  local first=1 kv
  { printf '{"result":{"agents":['
    for kv in "$@"; do
      [[ "$first" -eq 1 ]] || printf ','
      printf '{"name":"%s","agent_status":"%s","tab_id":"wT:t0"}' "${kv%%=*}" "${kv#*=}"; first=0
    done
    printf ']}}\n'; } > "$HERDR_AGENTS"
}

# ---- 저장소 ----
ORIGIN="$TMP/origin.git"; REPO="$TMP/repo"
git init -q --bare -b main "$ORIGIN"
git init -q -b main "$REPO"
git -C "$REPO" config user.name t; git -C "$REPO" config user.email t@t
git -C "$REPO" remote add origin "git@github.com:o/r.git"
git -C "$REPO" config url."$ORIGIN".insteadOf "git@github.com:o/r.git"
printf 'rd-workflow-workspace/.lifecycle/*\n.worktrees/\n' > "$REPO/.gitignore"
echo base > "$REPO/who.txt"; echo good > "$REPO/target.txt"
git -C "$REPO" add -A; git -C "$REPO" commit -q -m init; git -C "$REPO" push -q origin main 2>/dev/null
BASE="$(git -C "$REPO" rev-parse HEAD)"
STATE="$REPO/rd-workflow-workspace/.lifecycle/compete"
printf '# 작업\n시험용 작업입니다.\n' > "$TMP/task.md"

cpx() {  # cpx <PATH> <명령 인자…> — 진행 세션 환경(터미널 herdr, 자식 세션 아님)으로 compete.sh 를 부릅니다.
  local p="$1"; shift
  ( cd "$REPO" && env PATH="$p" HERDR_ENV=1 HERDR_WORKSPACE_ID=wT RD_CHILD_SESSION= RD_CHILD_DETECTED= HC_TERMINAL_ID= \
      ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE= CODEX_HOME="$TMP/cxh" RD_AGY_HOME="$TMP/agyh" \
      RD_COMPETE_WAIT_POLL=1 RD_COMPETE_WAIT_MAX=60 RD_COMPETE_LOAD_INTERVAL=1 RD_LAUNCH_PROMPT_TIMEOUT=6 \
      RD_COMPETE_BUSY_PATTERN="${BUSY:-rd-compete-test-busy.sh}" bash "$CP" "$@" )
}
MODELS=(--model claude=mc --effort claude=ec --model codex=mx --effort codex=ex --model agy=ma --effort agy=ea)

# ---- C1 start ----
out="$(cpx "$BIN:$PATH" start t1 --ai claude,codex,agy --task-file "$TMP/task.md" "${MODELS[@]}" 2>"$TMP/c1.err")"; rc=$?
HO="$REPO/.worktrees/t1-codex/rd-workflow-workspace/.lifecycle/handoff.md"
ok=1
for a in claude codex agy; do
  [[ "$(git -C "$REPO" rev-parse "exp/t1-$a" 2>/dev/null)" == "$BASE" && -d "$REPO/.worktrees/t1-$a" ]] || ok=0
done
[[ "$rc" -eq 0 && "$ok" -eq 1 ]] && pass "C1-1 start 가 AI 마다 기준 커밋(origin/main 끝)에서 exp 브랜치와 worktree 를 만든다" \
  || fail "C1-1 rc=$rc out=$out err=$(cat "$TMP/c1.err")"
[[ "$(head -1 "$HO" 2>/dev/null)" == '# 인계 — 줄기 `t1-codex` (/compete t1 — Codex 안)' ]] \
   && grep -qF '[codex] <한 줄 요약>' "$HO" && grep -qF '작성: t1-codex (Codex)' "$HO" \
   && grep -qF '이 줄기는 rd 작업이 아닙니다' "$HO" && grep -qF '어느 PR 이든 merge·close' "$HO" \
   && grep -qF 'GH_HOST=github.com gh pr create --repo o/r --base main --head exp/t1-codex' "$HO" \
  && pass "C1-2 인계 파일에 제목·PR 접두어·작성 줄·rd 작업 아님·merge 금지·gh 호스트가 있다" || fail "C1-2 $(cat "$HO" 2>/dev/null | head -20)"
[[ "$(grep -c '^agent start t1-agy --kind agy' "$HERDR_LOG")" == 1 && "$(grep -c '^agent prompt' "$HERDR_LOG")" == 2 \
   && "$(grep -c '^agent prompt t1-agy' "$HERDR_LOG")" == 0 \
   && "$(awk -F'\t' '$1 == "agy" { print $9 }' "$STATE/t1/streams.tsv")" == unsent \
   && "$(awk -F'\t' '$1 == "claude" { print $9 }' "$STATE/t1/streams.tsv")" == sent ]] \
  && pass "C1-3 agy 는 --kind agy 로 띄우고 신뢰 기록이 없어 인계를 보내지 않는다(claude·codex 만 보냄)" || fail "C1-3 log=$(cat "$HERDR_LOG") streams=$(cat "$STATE/t1/streams.tsv")"
all="$out$(cat "$TMP/c1.err")"
[[ "$all" == *"compete.sh resend t1 agy"* && "$all" != *"rd task resolve-launch"* ]] \
  && pass "C1-4 재전달 안내가 rd task resolve-launch 가 아니라 compete.sh resend 로 나온다" || fail "C1-4 $all"

# ---- C2 사전 검사 ----
out="$(cpx "$PATH2" start t2 --ai claude,agy --task-file "$TMP/task.md" "${MODELS[@]}" 2>"$TMP/c2a.err")"; rc=$?
[[ "$rc" -eq 1 && ! -e "$STATE/t2" && -z "$(git -C "$REPO" branch --list 'exp/t2-*')" && ! -e "$REPO/.worktrees/t2-claude" ]] \
   && grep -qF 'Antigravity CLI(agy)' "$TMP/c2a.err" \
  && pass "C2-1 AI CLI 가 없으면 아무것도 만들지 않고 rc 1" || fail "C2-1 rc=$rc err=$(cat "$TMP/c2a.err")"
git -C "$REPO" branch exp/t3-codex "$BASE"
out="$(cpx "$BIN:$PATH" start t3 --ai claude,codex --task-file "$TMP/task.md" "${MODELS[@]}" 2>"$TMP/c2b.err")"; rc=$?
[[ "$rc" -eq 1 && ! -e "$STATE/t3" && -z "$(git -C "$REPO" branch --list 'exp/t3-claude')" ]] && grep -qF '브랜치 exp/t3-codex 가 이미 있습니다' "$TMP/c2b.err" \
  && pass "C2-2 같은 이름의 브랜치가 있으면 다른 줄기도 만들지 않는다" || fail "C2-2 rc=$rc err=$(cat "$TMP/c2b.err")"
out="$( (cd "$REPO" && env PATH="$BIN:$PATH" HERDR_ENV= RD_CHILD_SESSION= HC_TERMINAL_ID= ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE= \
  bash "$CP" start t5 --ai claude,codex --task-file "$TMP/task.md" "${MODELS[@]}") 2>"$TMP/c2c.err")"; rc=$?
[[ "$rc" -eq 1 && ! -e "$STATE/t5" ]] && grep -qF '터미널 herdr 안에서' "$TMP/c2c.err" \
  && pass "C2-3 터미널 herdr 밖이면 멈춘다" || fail "C2-3 rc=$rc err=$(cat "$TMP/c2c.err")"

# ---- C5 send ----
mkdir -p "$STATE/t1/rounds"; printf '# 1바퀴\n' > "$STATE/t1/rounds/r1.md"
agents t1-claude=idle t1-codex=blocked t1-agy=done
: > "$HERDR_LOG"
out="$(cpx "$BIN:$PATH" send t1 "$STATE/t1/rounds/r1.md" 2>&1)"; rc=$?
R1="$(cd "$STATE/t1/rounds" && pwd -P)/r1.md"
[[ "$rc" -eq 1 && "$(grep -c '^agent prompt' "$HERDR_LOG")" == 2 && "$(grep -c '^agent prompt t1-codex' "$HERDR_LOG")" == 0 ]] \
   && grep -q "^agent prompt t1-claude 진행 세션의 지시입니다. $R1 를 읽고" "$HERDR_LOG" && [[ "$out" == *"codex: 확인 창을 기다리는 중(blocked) — 보내지 않음"* ]] \
  && pass "C5 send 는 idle·done 줄기에만 지시 파일 경로를 보내고 blocked 줄기는 보내지 않는다" || fail "C5 rc=$rc out=$out log=$(cat "$HERDR_LOG")"

# ---- C6 resend ----
: > "$HERDR_LOG"
out="$(cpx "$BIN:$PATH" resend t1 agy 2>&1)"; rc=$?
[[ "$rc" -eq 0 && "$(grep -c '^agent prompt t1-agy' "$HERDR_LOG")" == 1 && "$(awk -F'\t' '$1 == "agy" { print $9 }' "$STATE/t1/streams.tsv")" == sent ]] \
   && grep -qx '작업(FR): t1-agy' "$HERDR_LOG" \
  && pass "C6 resend 는 보내지 않았던 agy 줄기에 인계를 한 번 보내고 sent 로 기록한다" || fail "C6 rc=$rc out=$out log=$(cat "$HERDR_LOG")"

# ---- C7 wait ----
agents t1-claude=idle t1-codex=done t1-agy=idle
out="$(cpx "$BIN:$PATH" wait t1 --interval 1 --max 10 2>&1)"; rc=$?
agents t1-claude=idle t1-codex=blocked t1-agy=working
out2="$(cpx "$BIN:$PATH" wait t1 --interval 1 --max 10 2>&1)"; rc2=$?
[[ "$rc" -eq 0 && "$rc2" -eq 3 && "$out2" == *"확인 창을 기다리는 줄기: codex"* ]] \
  && pass "C7 wait 는 모든 줄기가 idle·done 이면 0, blocked 줄기가 있으면 3 으로 끝난다" || fail "C7 rc=$rc rc2=$rc2 out=$out out2=$out2"

# ---- C3 measure ----
cat > "$TMP/m.sh" <<'EOF'
#!/usr/bin/env bash
[[ -f .ready ]] || { echo "NOT READY"; exit 3; }
w="$(cat who.txt)"
printf 'S %s\n' "$w" >> "$MLOG"; sleep 1; printf 'E %s\n' "$w" >> "$MLOG"
echo "RESULT ok-$w"
EOF
export MLOG="$TMP/m.log"; : > "$MLOG"
out="$(cpx "$BIN:$PATH" start t4 --ai claude,codex --task-file "$TMP/task.md" --cmd "bash $TMP/m.sh" --setup 'touch .ready' \
  --pass-regex 'RESULT ok-(base|claude)' "${MODELS[@]}" 2>/dev/null)" || fail "C3 준비: start t4 실패"
for a in claude codex; do
  echo "$a" > "$REPO/.worktrees/t4-$a/who.txt"
  git -C "$REPO/.worktrees/t4-$a" commit -q -am "$a 안"
done
BUSYF="$TMP/rd-compete-test-busy.sh"
# 다른 테스트의 대역: 뜬 것을 알리고, measure 가 기다린다고(ps 불가면 기다리지 못한다고) 알린 뒤 1초 더 돌다가 끝난다.
#   고정 시간만 돌면 느린 컴퓨터에서 measure 가 보기 전에 끝나거나 measure 보다 늦게 뜬다. measure 가 기다리지 않고 시작해도 끝난다.
cat > "$BUSYF" <<EOF
: > "$TMP/busy.on"
for ((i = 0; i < 1200; i++)); do
  if [[ -s "$MLOG" ]] || grep -qE '도는 중이라 기다립니다|읽지 못해' "$TMP/c3.err"; then break; fi
  sleep 0.1
done
sleep 1
printf 'FAKE-END\n' >> "$MLOG"
EOF
: > "$TMP/c3.err"
bash "$BUSYF" & busy_pid=$!
for ((i = 0; i < 1200; i++)); do [[ ! -e "$TMP/busy.on" ]] || break; sleep 0.1; done
[[ -e "$TMP/busy.on" ]] || fail "C3 준비: 다른 테스트의 대역이 뜨지 않음"
out="$(cpx "$BIN:$PATH" measure t4 --targets base,claude,codex --label first 2>"$TMP/c3.err")"; rc=$?
wait "$busy_pid" 2>/dev/null
seq="$(tr '\n' ' ' < "$MLOG")"
# 프로세스 목록(ps)을 못 읽는 환경(Codex 리뷰어 샌드박스 등)에서는 compete.sh 가 기다리지 않고 경고만 냅니다(cp_busy_procs rc 3).
#   그 환경에서는 차례 실행과 경고를 보고, 「다른 테스트가 끝난 뒤 시작」 은 env-skip 으로 집계합니다. 시험은 compete.sh 와 같은 명령입니다.
if [[ -n "$(ps -A -o pid=,ppid=,command= 2>/dev/null)" ]]; then
  [[ "$seq" == "FAKE-END S base E base S claude E claude S codex E codex " ]] \
    && pass "C3-1 measure 는 다른 무거운 테스트가 끝난 뒤 시작하고 대상을 하나씩 차례로 돈다" || fail "C3-1 seq=$seq err=$(cat "$TMP/c3.err")"
else
  [[ "${seq/FAKE-END /}" == "S base E base S claude E claude S codex E codex " && "$(cat "$TMP/c3.err")" == *"프로세스 목록(ps)을 읽지 못해"* ]] \
    && pass "C3-1 (ps 불가) measure 는 대상을 하나씩 차례로 돌고 기다리지 못한 사실을 알린다" || fail "C3-1 (ps 불가) seq=$seq err=$(cat "$TMP/c3.err")"
  printf 'env-skip: test_compete C3-1 다른 테스트가 끝난 뒤 시작 — ps 를 쓸 수 없는 환경(프로세스 목록 조회 불가)\n' >&2
fi
SUM="$STATE/t4/measure/first/summary.tsv"
[[ "$rc" -eq 1 && "$(awk -F'\t' 'NR > 1' "$SUM" | wc -l | tr -d ' ')" == 3 \
   && "$(awk -F'\t' '$1 == "base" { print $5 }' "$SUM")" == 통과 && "$(awk -F'\t' '$1 == "claude" { print $5 }' "$SUM")" == 통과 \
   && "$(awk -F'\t' '$1 == "codex" { print $5 "/" $4 }' "$SUM")" == "실패/0" ]] \
  && pass "C3-2 통과 정규식이 맞지 않는 대상은 종료 코드 0 이어도 통과가 아니고 measure 는 rc 1" || fail "C3-2 rc=$rc sum=$(cat "$SUM")"
[[ "$(awk -F'\t' '$1 == "base" { print $6 }' "$SUM")" =~ ^[0-9]+\.[0-9]$ ]] \
  && pass "C3-3 load 표본이 기록된다" || fail "C3-3 sum=$(cat "$SUM")"
git -C "$REPO" worktree list | grep -q 't4-measure' && fail "C3-4 측정용 임시 worktree 가 남았다: $(git -C "$REPO" worktree list)" \
  || pass "C3-4 측정용 임시 worktree 가 남지 않는다"

# C3-5) 임시 worktree 자리에 사용자의 worktree 가 있으면 지우지 않고 멈춘다(미커밋 변경 보존)
git -C "$REPO" worktree add -q -b user-work "$REPO/.worktrees/t4-measure" "$BASE"
echo edit > "$REPO/.worktrees/t4-measure/target.txt"; echo notes > "$REPO/.worktrees/t4-measure/notes"
out="$(cpx "$BIN:$PATH" measure t4 --targets base --label foreign 2>&1)"; rc=$?
[[ "$rc" -eq 1 && -f "$REPO/.worktrees/t4-measure/notes" && "$(cat "$REPO/.worktrees/t4-measure/target.txt")" == edit && "$out" == *"이 도우미가 만들지 않은 것이 있어 멈춥니다"* ]] \
  && pass "C3-5 측정 자리에 도우미가 만들지 않은 worktree 가 있으면 지우지 않고 rc 1 로 멈춘다" || fail "C3-5 rc=$rc out=$out"
git -C "$REPO" worktree remove --force "$REPO/.worktrees/t4-measure" >/dev/null 2>&1

# ---- C4 mutate ----
cat > "$TMP/chk.sh" <<'EOF'
#!/usr/bin/env bash
[[ -f .ready ]] || exit 4
grep -qx good target.txt
EOF
printf '#!/usr/bin/env bash\nexit 1\n' > "$TMP/chk_fail.sh"
cat > "$TMP/break.patch" <<'EOF'
diff --git a/target.txt b/target.txt
--- a/target.txt
+++ b/target.txt
@@ -1 +1 @@
-good
+bad
EOF
cat > "$TMP/harmless.patch" <<'EOF'
diff --git a/note.txt b/note.txt
new file mode 100644
--- /dev/null
+++ b/note.txt
@@ -0,0 +1 @@
+note
EOF
cat > "$TMP/stale.patch" <<'EOF'
diff --git a/target.txt b/target.txt
--- a/target.txt
+++ b/target.txt
@@ -1 +1 @@
-nothing-here
+bad
EOF
HEAD_BEFORE="$(git -C "$REPO" rev-parse exp/t4-claude)"
m1="$(cpx "$BIN:$PATH" mutate t4 --id m1 --target claude --patch "$TMP/break.patch" --cmd "bash $TMP/chk.sh" --control 2>/dev/null)"
m2="$(cpx "$BIN:$PATH" mutate t4 --id m2 --target claude --patch "$TMP/harmless.patch" --cmd "bash $TMP/chk.sh" 2>/dev/null)"
m3="$(cpx "$BIN:$PATH" mutate t4 --id m3 --target claude --patch "$TMP/stale.patch" --cmd "bash $TMP/chk.sh" 2>/dev/null)"
m4="$(cpx "$BIN:$PATH" mutate t4 --id m4 --target claude --patch "$TMP/break.patch" --cmd "bash $TMP/chk_fail.sh" 2>/dev/null)"
[[ "$m1" == *"claude("*"): 잡힘 / 기준 대조: 잡힘" ]] && pass "C4-1 결함을 넣어 검사가 실패하면 잡힘, --control 은 기준 커밋도 같은 절차로 돈다" || fail "C4-1 $m1"
[[ "$m2" == *": 샘 / 기준 대조: -" ]] && pass "C4-2 결함을 넣어도 통과하면 샘(준비 명령을 거쳐 변이 전 실행이 통과함)" || fail "C4-2 $m2"
[[ "$m3" == *": 적용 실패 /"* ]] && pass "C4-3 patch 가 맞지 않으면 적용 실패" || fail "C4-3 $m3"
[[ "$m4" == *": 변이 전 실패 /"* ]] && pass "C4-4 변이 전부터 실패하는 명령은 잡힘이 아니라 변이 전 실패" || fail "C4-4 $m4"
[[ "$(git -C "$REPO" rev-parse exp/t4-claude)" == "$HEAD_BEFORE" ]] && ! git -C "$REPO" worktree list | grep -q 't4-mut-' \
  && pass "C4-5 변이 뒤 임시 worktree 가 없고 대상 브랜치 끝 커밋이 그대로다" || fail "C4-5 $(git -C "$REPO" worktree list)"

printf 'compete: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
