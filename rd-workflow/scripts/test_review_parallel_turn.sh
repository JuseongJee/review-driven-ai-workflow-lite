#!/usr/bin/env bash
# test_review_parallel_turn.sh — 병렬 첫 리뷰 턴 검증
# 정본: rd-workflow-workspace/specs/base/2026-12-18-0010-parallel-first-review-turn-spec.md 6절 (M1, U1~U4, P1~P9)
#   M: model_select.sh show parallel.
#   U: review_common.sh 의 함수(순위 비교·작업 모델·로그인 확인·지시문의 병렬 블록 자리)를 직접 부른다.
#   P: 실행기를 임시 폴더에 복사하고 어댑터·도구 바이너리·herdr 를 대역으로 바꿔 통합 실행한다.
#      실제 리뷰 도구는 띄우지 않는다. run_par 는 herdr 관련 환경 변수를 지운다.
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="${RD_PARALLEL_TEST_SRC_DIR:-$script_dir}"

umask 022
FAIL=0
pass() { printf '  PASS  %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; FAIL=1; }
eq()   { if [ "$1" = "$2" ]; then pass "$3"; else fail "$3 (기대=[$2] 실제=[$1])"; fi; }
in_file()  { if grep -qF -- "$2" "$1" 2>/dev/null; then pass "$3"; else fail "$3 ([$2] 없음: $1)"; fi; }
not_in()   { if grep -qF -- "$2" "$1" 2>/dev/null; then fail "$3 ([$2] 있음: $1)"; else pass "$3"; fi; }

TMP="$(mktemp -d)" || { echo "test_review_parallel_turn.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
[[ -n "$TMP" && -d "$TMP" ]] || { echo "test_review_parallel_turn.sh: 임시 디렉터리 검증 실패" >&2; exit 1; }
cleanup() { chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"; }
trap cleanup EXIT
OUT="$TMP/out.txt"; ERR="$TMP/err.txt"; CALLS="$TMP/calls.log"; CTL="$TMP/ctl"

# --- 실행기 사본 (한 번만 만든다). project_root 는 $TMP/proj 가 된다 ---
PROJ="$TMP/proj"; FAKE="$PROJ/rd-workflow/scripts"; BIN="$TMP/bin"; HBIN="$TMP/hbin"
mkdir -p "$FAKE/hooks" "$PROJ/sessions" "$TMP/codex_home" "$BIN" "$HBIN" "$CTL"
cp "${SRC_DIR}/run_review_turn.sh" "${SRC_DIR}/review_common.sh" "${SRC_DIR}/model_select.sh" "$FAKE/"
for f in _state_common.sh _submodule_common.sh; do
  if [[ -f "${SRC_DIR}/$f" ]]; then cp "${SRC_DIR}/$f" "$FAKE/"; fi
done
cp "${SRC_DIR}/hooks/_open_issues.awk" "$FAKE/hooks/"
cp "${SRC_DIR}/fixtures/models_cache.sample.json" "$TMP/codex_home/models_cache.json"

# 대역 어댑터: SESSION_PATH 가 병렬 폴더 아래면 자리(slot), 아니면 세션 폴더(main)다. 호출마다 한 줄을 남기고 지시문을 복사한 뒤
# 턴 파일·CHECKPOINT·SESSION 을 쓴다. 제어 폴더($PAR_CTL)의 표식 파일로 실패·지연·동시 실행 확인을 조절한다.
#   barrier(숫자): 자리는 시작 표식을 남기고, 그 수만큼 표식이 생길 때까지 기다린다(상한 약 60초 — 차례로 실행되면 실패).
#   sleep.<도구>: 자리가 그 초만큼 잔다. TERM 을 받을 준비(trap)를 마치면 ready 에 한 줄을 남긴다. go 가 생기면 자식을 정리하고 끝난다(stop_bg 의 회수). TERM 을 받으면 자식(sleep)을 정리하고 143 으로 끝난다 — 실제 어댑터가 리뷰 도구를 정리하는 것의 대역이다. fail.<자리 이름>: 자리가 exit 1. fail.main: 세션 폴더 호출이 한 번 exit 1.
cat > "$FAKE/adapter_codex.sh" <<'MOCK_EOF'
#!/usr/bin/env bash
tool="$(basename "$0")"; tool="${tool#adapter_}"; tool="${tool%.sh}"
kind=main; slot=""
case "$SESSION_PATH" in */turns/parallel/*) kind=slot; slot="$(basename "$SESSION_PATH")" ;; esac
printf '%s tool=%s model=[%s] effort=[%s] session=%s expected=%s\n' "$kind" "$tool" "${TOOL_MODEL:-}" "${TOOL_EFFORT:-}" \
  "$SESSION_PATH" "$EXPECTED_TURN_FILE" >> "$PAR_CALLS"
cp "$PROMPT_FILE" "$SESSION_PATH/seen_prompt"
if [[ "$kind" == slot ]]; then
  : > "$PAR_CTL/started.$slot"
  need="$(cat "$PAR_CTL/barrier" 2>/dev/null || echo 0)"
  i=0
  while [[ "$(ls "$PAR_CTL" | grep -c '^started\.')" -lt "$need" ]]; do
    i=$((i + 1)); if [[ "$i" -gt 600 ]]; then exit 1; fi
    sleep 0.1
  done
  if [[ -f "$PAR_CTL/sleep.$tool" ]]; then
    echo "$$" >> "$PAR_CTL/pids"
    sleep "$(cat "$PAR_CTL/sleep.$tool")" &
    sp=$!
    echo "$sp" >> "$PAR_CTL/child_pids"
    trap 'kill "$sp" 2>/dev/null; exit 143' TERM
    echo "$$" >> "$PAR_CTL/ready"
    while kill -0 "$sp" 2>/dev/null; do
      if [[ -f "$PAR_CTL/go" ]]; then kill "$sp" 2>/dev/null; exit 143; fi
      sleep 0.1
    done
    wait "$sp"
  fi
  if [[ -f "$PAR_CTL/fail.$slot" ]]; then exit 1; fi
elif [[ -f "$PAR_CTL/fail.main" ]]; then
  rm -f "$PAR_CTL/fail.main"
  exit 1
fi
# tokens(숫자) 표식이 있으면 실행기가 읽는 토큰 관측 파일을 남긴다(observe_turn_tokens 의 codex·agy 형식).
if [[ -f "$PAR_CTL/tokens" ]]; then
  printf 'log_preserved: yes\nwriter_group: verified\n' > "$SESSION_PATH/.review_wait_status"
  case "$tool" in
    agy) printf '{"status":"SUCCESS","usage":{"total_tokens":%s}}\n' "$(cat "$PAR_CTL/tokens")" > "$SESSION_PATH/.agy_output.log" ;;
    *)   printf 'tokens used\n%s\n' "$(cat "$PAR_CTL/tokens")" > "$SESSION_PATH/.${tool}_output.log" ;;
  esac
fi
printf '# Turn Reviewer\n\n## Summary\n본문\n\n## Findings\n- F1 지적\n' > "$EXPECTED_TURN_FILE"
printf '# Review Checkpoint\n\n## Open Issues\n- F1 (턴 002) — 쟁점 | 해소 조건: 조건 | 상태: 미해결\n\n## Suggested Next Owner\nAuthor\n' > "$SESSION_PATH/CHECKPOINT.md"
sed -i.bak -e 's/^awaiting-reviewer$/awaiting-author/' -e 's/^Reviewer$/Author/' "$SESSION_PATH/SESSION.md" && rm -f "$SESSION_PATH/SESSION.md.bak"
MOCK_EOF
chmod +x "$FAKE/adapter_codex.sh"
cp "$FAKE/adapter_codex.sh" "$FAKE/adapter_claude.sh"
cp "$FAKE/adapter_codex.sh" "$FAKE/adapter_agy.sh"

# 대역 도구 바이너리: 로그인 상태 명령과 로그인 명령에 답한다. logout.<도구> 가 있으면 풀림(loggedin.<도구> 가 생기면 로그인됨),
# oddmsg.<도구> 가 있으면 표에 없는 문구로 exit 1 을 낸다. login_late.<도구>(초)가 있으면
# 로그인 명령은 로그인을 끝내지 못하고, 로그인용 pane 을 띄운 뒤의 둘째 상태 확인이 첫 확인부터 그만큼 지난 뒤에야 로그인됨을 답한다.
# 실행기는 첫 확인 직전에 대기 마감을 정하므로, 그 답은 부하와 상관없이 늘 마감 뒤에 나온다.
for t in codex claude agy; do
  printf '#!/usr/bin/env bash\ntool=%s\n' "$t" > "$BIN/f$t"
  cat >> "$BIN/f$t" <<'MOCK_EOF'
case "$tool:$*" in
  "codex:login status"|"claude:auth status"|"agy:login --status")
    if [[ -f "$PAR_CTL/login_late.$tool" && -f "$PAR_CTL/pane_ran" ]]; then
      if [[ -f "$PAR_CTL/first_check.$tool" ]]; then
        until (( $(date +%s) >= $(cat "$PAR_CTL/first_check.$tool") + $(cat "$PAR_CTL/login_late.$tool") )); do sleep 0.1; done
        : > "$PAR_CTL/loggedin.$tool"
      else
        date +%s > "$PAR_CTL/first_check.$tool"
      fi
    fi
    if [[ -f "$PAR_CTL/logout.$tool" && ! -f "$PAR_CTL/loggedin.$tool" ]]; then
      if [[ -f "$PAR_CTL/oddmsg.$tool" ]]; then echo "unexpected message"; exit 1; fi
      case "$tool" in
        codex) echo "Not logged in" ;;
        claude) printf '{\n  "loggedIn": false,\n  "authMethod": "none"\n}\n' ;;
        agy) echo "Error: not signed in; run 'antigravity login' to sign in" ;;
      esac
      exit 1
    fi
    exit 0 ;;
  "codex:login"|"claude:auth login"|"agy:login")
    if [[ -f "$PAR_CTL/login_late.$tool" ]]; then exit 0; fi
    : > "$PAR_CTL/loggedin.$tool"; echo "logged in"; exit 0 ;;
esac
exit 0
MOCK_EOF
  chmod +x "$BIN/f$t"
done

# 대역 herdr: 받은 인자를 남긴다. pane split 은 pane id 를 돌려주고, pane run 은 받은 명령을 실제로 실행한다(실제 herdr 가 셸에
# 치는 명령의 인용이 맞는지 함께 본다). HERDR_HOLD=split|close 면 그 pane 명령은 $PAR_CTL/go 가 생길 때까지 끝나지 않는다
# (상한 약 60초) — 테스트가 신호를 보낸 뒤 go 를 만들어, 신호가 반드시 그 명령이 도는 동안 들어가게 한다.
cat > "$HBIN/herdr" <<'MOCK_EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$HERDR_LOG"
if [[ -n "${HERDR_HOLD:-}" && "$1 $2" == "pane $HERDR_HOLD" ]]; then
  i=0; while [[ ! -f "$PAR_CTL/go" && "$i" -lt 600 ]]; do sleep 0.1; i=$((i + 1)); done
fi
case "$1 $2" in
  "pane split")
    if [[ -n "${HERDR_FAIL_SPLIT:-}" ]]; then exit 1; fi
    printf '{"pane_id":"tp:%s"}\n' "$(grep -c '^pane split' "$HERDR_LOG")" ;;
  "pane run")
    : > "$PAR_CTL/pane_ran"
    bash -c "$4" > /dev/null 2>&1 &
    ;;
esac
exit 0
MOCK_EOF
chmod +x "$HBIN/herdr"

TOOLS_CFG="$TMP/tools.json"
printf '{"default_priority":["codex","claude"],"tools":{"codex":{"bin":"%s/fcodex"},"claude":{"bin":"%s/fclaude"},"agy":{"bin":"%s/fagy"}}}' "$BIN" "$BIN" "$BIN" > "$TOOLS_CFG"

# models <이름> <parallel_review 칸의 JSON|빈 값> → MODELS_CFG (판정 턴은 끈다)
models() {
  MODELS_CFG="$TMP/models_$1.json"
  if [[ -n "${2:-}" ]]; then printf '{"version":1,"judge":{"enabled":false},"parallel_review":%s}' "$2" > "$MODELS_CFG"
  else printf '{"version":1,"judge":{"enabled":false}}' > "$MODELS_CFG"; fi
}
R_CODEX='{"tool":"codex","model":"gpt-6.1-sol"}'
R_AGY='{"tool":"agy","model":"gemini-4-neon-high"}'
R_AGY2='{"tool":"agy","model":"gemini-4-hydrogen-high"}'
R_FABLE='{"tool":"claude","model":"fable"}'
R_SONNET='{"tool":"claude","model":"sonnet"}'

# mk_sess <이름> [execution-path] [Review Target] → S (세션 경로). Author 턴 001 까지 쓴 spec-plan-review 세션이다.
mk_sess() {
  local name="$1" path="${2:-other}" target="${3:-REQUEST.md}"
  S="$PROJ/sessions/$name"
  mkdir -p "$S/turns"
  {
    printf '# Review Session\n\n## Session ID\npar-test\n\n## Review Type\nspec-plan-review\n\n'
    printf '## Review Target\n%s\n\n## Review Goal\n병렬 첫 리뷰 테스트\n\n' "$target"
    printf '## Status\nawaiting-author\n\n## Current Owner\nAuthor\n\n## Turn Limit\n40 total turns in \140turns/*.md\140\n\n'
    printf '## Branch Context\n- fr-branch: null\n- worktree-path: null\n- short-title: par-test\n- lifecycle-stage: spec-review\n- remote-mode: local-only\n'
    printf '\n## Review Scope\n- execution-path: %s\n' "$path"
  } > "$S/SESSION.md"
  printf '# Review Checkpoint\n\n## Open Issues\n-\n\n## Suggested Next Owner\nReviewer\n' > "$S/CHECKPOINT.md"
  : > "$S/USER_ACTION.md"
  printf '# 001 Author\n본문\n' > "$S/turns/001_author.md"
}

reset_ctl() { rm -rf "$CTL"; mkdir -p "$CTL"; : > "$CALLS"; : > "$TMP/herdr.log"; }
# RD_JUDGE_PANE_TIMEOUT: herdr 명령의 제품 상한(기본 5초)은 여기서 보는 것이 아니다. 부하로 대역 herdr 가 늦어도 끊기지 않게 늘린다.
export RD_JUDGE_PANE_TIMEOUT=120
PAR_ENV=(env -u HERDR_ENV -u HERDR_PANE_ID -u CLAUDE_CODE_ENTRYPOINT -u RD_PARALLEL_PANE -u RD_PARALLEL_REVIEW -u RD_AGENT
  -u RD_AUTHOR_MODEL -u CLAUDE_CODE_SESSION_ID -u RD_REVIEW_RETRY_SKIPPED -u RD_AUTOPILOT -u RD_JUDGE_PANE)
# run_par <세션> [환경 변수 할당…] — RC·$OUT·$ERR
run_par() {
  local s="$1"; shift
  RC=0
  "${PAR_ENV[@]}" PATH="$HBIN:$PATH" HERDR_LOG="$TMP/herdr.log" PAR_CALLS="$CALLS" PAR_CTL="$CTL" \
    RD_MODELS_CONFIG="$MODELS_CFG" REVIEW_TOOLS_CONFIG="$TOOLS_CFG" CODEX_HOME="$TMP/codex_home" "$@" \
    bash "$FAKE/run_review_turn.sh" "$s" >"$OUT" 2>"$ERR" || RC=$?
}
# run_par_bg <세션> [환경 변수 할당…] — 백그라운드로 띄우고 BG_PID 를 채운다(중단 케이스용)
run_par_bg() {
  local s="$1"; shift
  "${PAR_ENV[@]}" PATH="$HBIN:$PATH" HERDR_LOG="$TMP/herdr.log" PAR_CALLS="$CALLS" PAR_CTL="$CTL" \
    RD_MODELS_CONFIG="$MODELS_CFG" REVIEW_TOOLS_CONFIG="$TOOLS_CFG" CODEX_HOME="$TMP/codex_home" "$@" \
    bash "$FAKE/run_review_turn.sh" "$s" >"$OUT" 2>"$ERR" &
  BG_PID=$!
}
# wait_lines <파일> <줄 수> [패턴] — 그 파일에서 패턴(없으면 모든 줄)에 맞는 줄이 그 수 이상이 될 때까지 기다린다.
# 상한은 약 120초다. 부하가 높으면 실행기가 그 자리에 오기까지 10초를 넘길 수 있다. 실행기(BG_PID)가 먼저 끝나면 바로 그만둔다.
# rc 1 이면 호출한 케이스는 stop_bg 로 접는다 — 준비 없이 신호를 보내면 다른 구간의 중단을 판정하게 된다.
wait_lines() {
  local i=0 n done=0
  while :; do
    if ! kill -0 "$BG_PID" 2>/dev/null; then done=1; fi
    n="$(grep -c -- "${3:-}" "$1" 2>/dev/null || true)"
    if [[ "${n:-0}" -ge "$2" ]]; then return 0; fi
    i=$((i + 1)); if [[ "$done" -eq 1 || "$i" -gt 1200 ]]; then return 1; fi
    sleep 0.1
  done
}
# bgalive <PID>: 이 셸이 띄워 아직 도는 자식인가. 끝난 자식의 PID 는 다른 시험이 새로 받을 수 있고 kill -0 은 그것과 구별하지 못해, 셸의 작업표로 가린다.
bgalive() { [ -n "$1" ] || return 1; case $'\n'"$(jobs -pr)"$'\n' in *$'\n'"$1"$'\n'*) return 0 ;; esac; return 1; }
# stop_bg — 전제 실패로 케이스를 접을 때 실행기와 자리 어댑터를 끝낸다. TERM 으로 실행기가 어댑터까지 정리하게 하고(정리 상한 15초),
# 약 30초 안에 끝나지 않을 때만 KILL 한다. 실행기가 먼저 죽었으면 어댑터가 남는데, 어댑터는 go 를 보고 자식까지 정리하고 끝난다.
# 다음 케이스가 go 를 지우기 전에 그 종료를 기다린다(상한 약 10초).
stop_bg() {
  local i=0 p
  : > "$CTL/go"
  if bgalive "$BG_PID"; then kill -TERM "$BG_PID" 2>/dev/null; fi
  while bgalive "$BG_PID" && [[ "$i" -lt 300 ]]; do sleep 0.1; i=$((i + 1)); done
  if bgalive "$BG_PID"; then kill -KILL "$BG_PID" 2>/dev/null; fi
  wait "$BG_PID" 2>/dev/null
  i=0
  for p in $(cat "$CTL/pids" "$CTL/child_pids" 2>/dev/null); do
    while kill -0 "$p" 2>/dev/null && [[ "$i" -lt 100 ]]; do sleep 0.1; i=$((i + 1)); done
  done
}
calls() { local n; n="$(grep -c "^$1 " "$CALLS" 2>/dev/null || true)"; printf '%s' "${n:-0}"; }
slot_tools() { awk '$1 == "slot" { sub(/^tool=/, "", $2); print $2 }' "$CALLS" | sort | tr '\n' ' ' | sed 's/ $//'; }
skip_kinds() { awk -F'\t' -v t="$2" '$1 !~ /^#/ && $2 == t { printf "%s%s", (n++ ? " " : ""), $4 } END { print "" }' "$1/reviewer_skips.tsv" 2>/dev/null; }

echo "=== M1 model_select.sh show parallel ==="
ms_show() { RD_MODELS_CONFIG="$1" bash "$FAKE/model_select.sh" show parallel >"$OUT" 2>"$ERR"; }
models m1 '{"enabled":true,"reviewers":['"$R_CODEX,$R_FABLE,$R_AGY,$R_AGY2"'],"model_rank":{"claude":["fable","opus","sonnet","haiku"]}}'
ms_show "$MODELS_CFG"
in_file "$OUT" "병렬 첫 리뷰: 켬" "M1-1 켬"
in_file "$OUT" "자리 최대 3 · 로그인 대기 180초" "M1-1 자리 최대·로그인 대기 기본값"
eq "$(grep -c '^  후보 ' "$OUT")" "4" "M1-1 후보 4줄"
in_file "$OUT" "  모델 순위(claude): fable > opus > sonnet > haiku" "M1-1 순위 목록"
models m1b ''
ms_show "$MODELS_CFG"
in_file "$OUT" "병렬 첫 리뷰: 끔 (칸 없음)" "M1-2 칸 없음은 끔"
models m1c '{"enabled":false,"reviewers":['"$R_CODEX,$R_AGY"']}'
ms_show "$MODELS_CFG"
in_file "$OUT" "병렬 첫 리뷰: 끔 (file:" "M1-2 enabled=false 는 끔(파일 출처)"
models m1d '[1]'
ms_show "$MODELS_CFG"
in_file "$ERR" "parallel_review 형식이 올바르지 않습니다" "M1-3 객체가 아니면 경고"
in_file "$OUT" "병렬 첫 리뷰: 끔" "M1-3 객체가 아니면 끔"
models m1e '{"max_reviewers":5,"reviewers":[{"tool":"gemini"},'"$R_CODEX,$R_AGY"'],"model_rank":{"claude":"fable"}}'
ms_show "$MODELS_CFG"
in_file "$ERR" "max_reviewers 값이 올바르지 않습니다: 5" "M1-3 max_reviewers 5 경고"
in_file "$OUT" "자리 최대 3" "M1-3 max_reviewers 는 3 으로 봄"
in_file "$ERR" "reviewers 1번째 후보가 올바르지 않습니다: tool=gemini" "M1-3 잘못된 도구 경고"
eq "$(grep -c '^  후보 ' "$OUT")" "2" "M1-3 잘못된 후보만 빠짐"
in_file "$ERR" "model_rank.claude 형식이 올바르지 않습니다" "M1-3 순위 목록 형식 경고"
in_file "$OUT" "모델 순위: 없음" "M1-3 순위 없음 줄"

echo "=== U1 순위 비교 ==="
# rank <순위 목록> <계열> <후보 모델> <작업 모델> — RC 와 $OUT(사유)
rank() {
  local r="$1"; shift
  RC=0
  ( source "$FAKE/model_select.sh"; source "$FAKE/review_common.sh"; MS_PAR_RANK="$r"; review_rank_reason "$@" ) >"$OUT" 2>/dev/null || RC=$?
}
RANK3=$'claude\tfable\nclaude\topus\nclaude\tsonnet'
rank "$RANK3" claude fable claude-opus-5-5;                  eq "$RC" "0" "U1 fable 은 opus 보다 상위"
rank "$RANK3" claude fable claude-fable-5-2;                 eq "$RC" "1" "U1 같은 순위는 상위가 아님"
in_file "$OUT" "보다 상위가 아님" "U1 같은 순위의 사유"
rank "$RANK3" claude claude-opus-5-5-high claude-sonnet-5-5; eq "$RC" "0" "U1 이름 안의 토막(opus)으로 순위를 읽음"
rank "$RANK3" claude haiku claude-sonnet-5-5;                eq "$RC" "1" "U1 목록에 없는 후보는 뽑지 않음"
in_file "$OUT" "후보 모델(haiku)이 순위 목록에 없음" "U1 목록에 없는 후보의 사유"
rank "$RANK3" claude fable claude-octopus-1;                 eq "$RC" "1" "U1 octopus 는 opus 와 맞지 않음"
in_file "$OUT" "작업 모델(claude-octopus-1)이 순위 목록에 없음" "U1 octopus 의 사유"
rank "$RANK3" claude fable "";                               eq "$RC" "1" "U1 작업 모델을 모르면 뽑지 않음"
rank "" claude fable claude-opus-5-5;                        eq "$RC" "1" "U1 순위 목록이 없으면 뽑지 않음"

echo "=== U2 작업 모델 ==="
# amodel [환경 변수 할당…] — review_author_model claude 의 출력
amodel() { "${PAR_ENV[@]}" "$@" bash -c 'source "$0/model_select.sh"; source "$0/review_common.sh"; review_author_model claude' "$FAKE" 2>/dev/null; }
eq "$(amodel RD_AUTHOR_MODEL=claude-x-1)" "claude-x-1" "U2 RD_AUTHOR_MODEL 이 그대로 나옴"
mkdir -p "$TMP/cc/projects/p"
{
  printf '{"type":"assistant","message":{"model":"claude-opus-5-5"}}\n'
  printf '{"type":"assistant","isSidechain":true,"message":{"model":"claude-haiku-5-5"}}\n'
  printf '{"type":"assistant","message":{"model":"claude-fable-5-2"}}\n'
  printf '{"type":"assistant","message":{"model":"<synthetic>"}}\n'
  printf '{"type":"assistant","message":{"model":"claude-so'
} > "$TMP/cc/projects/p/sid-1.jsonl"
eq "$(amodel CLAUDE_CONFIG_DIR="$TMP/cc" CLAUDE_CODE_SESSION_ID=sid-1)" "claude-fable-5-2" "U2 transcript 의 마지막 실제 모델(sidechain·표식·잘린 줄은 건너뜀)"
eq "$(amodel CLAUDE_CONFIG_DIR="$TMP/cc")" "" "U2 세션 ID 가 없으면 빈 값"

echo "=== U3 로그인 확인 ==="
lstate() { PAR_CTL="$CTL" bash -c 'source "$0/model_select.sh"; source "$0/review_common.sh"; review_tool_login_state "$1" "$2"' "$FAKE" "$1" "$2" 2>/dev/null; }
reset_ctl
for t in codex claude agy; do
  eq "$(lstate "$t" "$BIN/f$t")" "in" "U3 $t 로그인됨"
  : > "$CTL/logout.$t"
  eq "$(lstate "$t" "$BIN/f$t")" "out" "U3 $t 풀림"
done
: > "$CTL/oddmsg.codex"
eq "$(lstate codex "$BIN/fcodex")" "unknown" "U3 exit 1 인데 문구가 다르면 unknown"
eq "$(lstate other "$BIN/fcodex")" "unknown" "U3 표에 없는 도구는 unknown"

echo "=== U4 지시문의 병렬 블록 자리 ==="
mk_sess u4
# prompt <출력 파일> [환경 변수 할당…]
prompt() {
  local out="$1"; shift
  ( cd "$PROJ" && "${PAR_ENV[@]}" -u REVIEW_PARALLEL_BLOCK PROJECT_ROOT="$PROJ" "$@" bash -c '
      source "$0/model_select.sh"; source "$0/review_common.sh"
      build_review_prompt "$1" sessions/u4 sessions/u4/SESSION.md sessions/u4/CHECKPOINT.md sessions/u4/USER_ACTION.md \
        sessions/u4/turns/001_author.md sessions/u4/turns/002_reviewer.md spec-plan-review REQUEST.md goal 40 002' "$FAKE" "$out" ) 2>/dev/null
}
prompt "$TMP/p_unset.txt"
prompt "$TMP/p_empty.txt" REVIEW_PARALLEL_BLOCK=
prompt "$TMP/p_set.txt" "REVIEW_PARALLEL_BLOCK=PARALLEL BLOCK MARK"
if [[ -s "$TMP/p_unset.txt" ]] && cmp -s "$TMP/p_unset.txt" "$TMP/p_empty.txt"; then pass "U4 블록이 비면 지시문이 같음"; else fail "U4 블록이 비면 지시문이 같음"; fi
eq "$(grep -c -F 'PARALLEL BLOCK MARK' "$TMP/p_set.txt")" "1" "U4 블록이 한 번 나옴"
l_blk="$(grep -n -F 'PARALLEL BLOCK MARK' "$TMP/p_set.txt" | head -1 | cut -d: -f1)"
l_cont="$(grep -n -F 'You are continuing an existing file-based review session.' "$TMP/p_set.txt" | head -1 | cut -d: -f1)"
if [[ -n "$l_blk" && -n "$l_cont" && "$l_blk" -lt "$l_cont" ]]; then pass "U4 블록이 본문 지시보다 앞"; else fail "U4 블록이 본문 지시보다 앞 (블록=${l_blk:-없음} 본문=${l_cont:-없음})"; fi

echo "=== P1 자리 2개 → 독립 리뷰 2개가 동시에 돌고 합침 턴 1개 ==="
models two '{"enabled":true,"login_wait_seconds":3,"reviewers":['"$R_CODEX,$R_AGY"']}'
MODELS_TWO="$MODELS_CFG"
reset_ctl; mk_sess p1; echo 2 > "$CTL/barrier"
run_par "$S"
eq "$RC" "0" "P1 rc 0"
eq "$(calls slot)" "2" "P1 자리 호출 2번"
eq "$(calls main)" "1" "P1 세션 폴더 호출 1번"
in_file "$ERR" "병렬 첫 리뷰 결과: R1 codex ok" "P1 자리 1 성공(다른 자리의 시작 표식을 기다렸다 — 동시에 실행됨)"
in_file "$CALLS" "slot tool=codex model=[gpt-6.1-sol] effort=[] session=$S/turns/parallel/002/1-codex expected=$S/turns/parallel/002/1-codex/turns/002_reviewer.md" "P1 자리 1 의 사본 경로·모델"
in_file "$CALLS" "slot tool=agy model=[gemini-4-neon-high] effort=[] session=$S/turns/parallel/002/2-agy expected=$S/turns/parallel/002/2-agy/turns/002_reviewer.md" "P1 자리 2 의 사본 경로·모델"
# 합침 실행의 리뷰어(codex)는 작업 AI(claude)와 계열이 달라 자기 리뷰가 아니다 — 턴 파일 첫 줄에 Self-Review Notice 를 넣지 않는다.
not_in "$S/turns/002_reviewer.md" "Self-Review Notice" "P1 독립 리뷰어 턴 파일에 자기 리뷰 표시가 없음"
in_file "$S/seen_prompt" "PARALLEL INDEPENDENT REVIEWS (this turn only):" "P1 합침 지시 블록"
in_file "$S/seen_prompt" "- R1 codex (model gpt-6.1-sol): sessions/p1/turns/parallel/002/1-codex/turns/002_reviewer.md" "P1 합침 블록의 자리 1 턴 파일"
in_file "$S/seen_prompt" "- R2 agy (model gemini-4-neon-high): sessions/p1/turns/parallel/002/2-agy/turns/002_reviewer.md" "P1 합침 블록의 자리 2 턴 파일"
in_file "$S/seen_prompt" "신뢰도: 높음" "P1 합침 블록의 신뢰도 규칙"
in_file "$S/turns/parallel/002/1-codex/seen_prompt" "PARALLEL INDEPENDENT REVIEW (this run only):" "P1 자리 지시문의 독립 리뷰 안내"
in_file "$S/turns/parallel/002/1-codex/seen_prompt" "- EXPECTED_TURN_FILE: sessions/p1/turns/parallel/002/1-codex/turns/002_reviewer.md" "P1 자리 지시문의 기대 턴 파일이 사본 안"
not_in "$S/turns/parallel/002/1-codex/seen_prompt" "PARALLEL INDEPENDENT REVIEWS (this turn only):" "P1 자리 지시문에 합침 블록 없음"
if [[ -f "$S/turns/002_reviewer.md" ]]; then pass "P1 합친 Reviewer 턴 파일"; else fail "P1 합친 Reviewer 턴 파일"; fi
eq "$(grep -cv '^#' "$S/reviewer_runs.tsv")" "1" "P1 reviewer_runs.tsv 실행 행 1개"
eq "$(awk -F'\t' '$2 == "parallel" { c++ } END { print c + 0 }' "$S/turn_metrics.tsv")" "2" "P1 turn_metrics.tsv 의 parallel 행 2개"
eq "$(awk -F'\t' '$2 == "spec-plan-review" { c++ } END { print c + 0 }' "$S/turn_metrics.tsv")" "1" "P1 turn_metrics.tsv 의 Reviewer 행 1개"
eq "$(find "$S/turns" -maxdepth 1 -name '*.md' | wc -l | tr -d ' ')" "2" "P1 turns/ 바로 아래 턴 파일 2개(사본은 세지 않음)"
in_file "$OUT" "parallel reviewers: 2/2" "P1 결과 출력"
in_file "$ERR" "리뷰 비용: 누적 2턴" "P1 리뷰 비용 줄(턴 수는 합친 턴만)"
in_file "$S/SESSION.md" "parallel 002: R1 codex ok, R2 agy ok" "P1 Tool History 줄"
eq "$(ls -l "$S/turns/parallel/002/1-codex/PROMPT.md" "$S/turns/parallel/002/1-codex/adapter.log" | cut -c1-10 | tr '\n' ' ')" "-rw------- -rw------- " "P1 자리의 지시문·어댑터 출력은 소유자만 읽음(umask 022)"

echo "=== P2 돌지 않는 조건: 둘째 Reviewer 턴 / standard / RD_PARALLEL_REVIEW=0 ==="
printf '# 003 Author\n본문\n' > "$S/turns/003_author.md"
: > "$CALLS"
run_par "$S"
eq "$RC:$(calls slot):$(calls main)" "0:0:1" "P2 둘째 Reviewer 턴은 단일 리뷰"
if [[ -e "$S/turns/parallel/004" ]]; then fail "P2 둘째 턴에 병렬 폴더 없음"; else pass "P2 둘째 턴에 병렬 폴더 없음"; fi
reset_ctl; mk_sess p2s small-task
run_par "$S"
eq "$RC:$(calls slot):$(calls main)" "0:0:1" "P2 standard(execution-path small-task)는 단일 리뷰"
reset_ctl; mk_sess p2e
run_par "$S" RD_PARALLEL_REVIEW=0
eq "$RC:$(calls slot):$(calls main)" "0:0:1" "P2 RD_PARALLEL_REVIEW=0 은 단일 리뷰"
if [[ -e "$S/turns/parallel" ]]; then fail "P2 끄면 병렬 폴더 없음"; else pass "P2 끄면 병렬 폴더 없음"; fi

echo "=== P3 칸 없음 / 꺼짐 / 자리 1개 ==="
models none ''
reset_ctl; mk_sess p3a; run_par "$S"
eq "$RC:$(calls slot):$(calls main)" "0:0:1" "P3 칸 없음은 단일 리뷰"
not_in "$ERR" "병렬 첫 리뷰" "P3 칸 없음은 아무 줄도 더하지 않음"
not_in "$OUT" "parallel reviewers" "P3 칸 없음은 결과 줄 없음"
models off '{"enabled":false,"reviewers":['"$R_CODEX,$R_AGY"']}'
reset_ctl; mk_sess p3b; run_par "$S"
eq "$RC:$(calls slot):$(calls main)" "0:0:1" "P3 enabled=false 는 단일 리뷰"
not_in "$ERR" "병렬 첫 리뷰" "P3 꺼짐은 아무 줄도 더하지 않음"
models one '{"enabled":true,"reviewers":['"$R_CODEX"']}'
reset_ctl; mk_sess p3c; run_par "$S"
eq "$RC:$(calls slot):$(calls main)" "0:0:1" "P3 자리 1개는 단일 리뷰"
in_file "$ERR" "병렬 첫 리뷰: 쓸 수 있는 자리가 1개라 단일 리뷰로 진행합니다." "P3 자리 1개의 사유 줄"

echo "=== P4 같은 계열은 순위 목록에서 상위 모델만, 빠진 자리는 다음 후보가 채움 ==="
models rank '{"enabled":true,"reviewers":['"$R_CODEX,$R_FABLE,$R_SONNET,$R_AGY"'],"model_rank":{"claude":["fable","opus","sonnet"]}}'
reset_ctl; mk_sess p4a; run_par "$S" RD_AUTHOR_MODEL=claude-opus-5-5
eq "$(slot_tools)" "agy claude codex" "P4 작업 모델 opus → codex·claude(fable)·agy"
in_file "$CALLS" "slot tool=claude model=[fable]" "P4 claude 자리의 모델은 fable"
eq "$(skip_kinds "$S" claude)" "rank" "P4 claude(sonnet) 은 rank 로 빠짐"
in_file "$S/seen_prompt" "- R2 claude (model fable; same model family as the Author, higher-ranked model)" "P4 합침 블록에 같은 계열 표시"
reset_ctl; mk_sess p4b; run_par "$S" RD_AUTHOR_MODEL=claude-fable-5-2
eq "$(slot_tools)" "agy codex" "P4 작업 모델 fable → claude 후보가 모두 빠짐"
in_file "$ERR" "뺀 후보 — claude(fable): 작업 AI 와 같은 계열 — 작업 모델(claude-fable-5-2)보다 상위가 아님" "P4 빠진 사유 줄"
models norank '{"enabled":true,"reviewers":['"$R_CODEX,$R_FABLE,$R_AGY"']}'
reset_ctl; mk_sess p4c; run_par "$S" RD_AUTHOR_MODEL=claude-opus-5-5
eq "$(slot_tools)" "agy codex" "P4 순위 목록이 없으면 같은 계열 후보를 뽑지 않음"
in_file "$ERR" "모델 순위 목록(parallel_review.model_rank)이 없음" "P4 순위 목록 없음 사유"

models dup '{"enabled":true,"max_reviewers":2,"reviewers":[{"tool":"codex","model":"sol"},{"tool":"codex","model":"gpt-6.2-sol"},'"$R_AGY"']}'
reset_ctl; mk_sess p4d; run_par "$S"
eq "$(slot_tools)" "agy codex" "P4 계열 이름(sol)과 그것이 가리키는 고정 이름은 한 자리 — 다음 후보가 채움"
eq "$(grep -c 'slot tool=codex model=\[gpt-6.2-sol\]' "$CALLS")" "1" "P4 같은 모델은 한 번만 실행"

echo "=== P5 로그인 사전 확인 ==="
# 로그인되면 바로 넘어가므로 대기 60초는 통과할 때의 시간을 늘리지 않는다.
models login '{"enabled":true,"max_reviewers":2,"login_wait_seconds":60,"reviewers":['"$R_CODEX,$R_AGY,$R_FABLE"'],"model_rank":{"claude":["fable","opus"]}}'
reset_ctl; mk_sess p5a; : > "$CTL/logout.agy"
run_par "$S" RD_AUTHOR_MODEL=claude-opus-5-5
eq "$RC" "0" "P5 herdr 밖 rc 0"
eq "$(slot_tools)" "claude codex" "P5 herdr 밖: 풀린 agy 가 빠지고 예비 후보(claude)가 채움"
eq "$(skip_kinds "$S" agy)" "login" "P5 reviewer_skips.tsv 의 login 행"
in_file "$ERR" "뺀 후보 — agy(gemini-4-neon-high): 로그인 풀림($BIN/fagy login 으로 로그인하십시오)" "P5 로그인 풀림 줄"
eq "$(wc -l < "$TMP/herdr.log" | tr -d ' ')" "0" "P5 herdr 밖에서는 herdr 를 부르지 않음"
reset_ctl; mk_sess p5b; : > "$CTL/logout.agy"
run_par "$S" RD_AUTHOR_MODEL=claude-opus-5-5 HERDR_ENV=1 HERDR_PANE_ID=w:p1
eq "$RC" "0" "P5 herdr 안 rc 0"
eq "$(slot_tools)" "agy codex" "P5 herdr 안: 대기 중 로그인되면 그 자리를 씀"
in_file "$ERR" "병렬 첫 리뷰: agy 로그인을 확인했습니다." "P5 로그인 확인 줄"
in_file "$TMP/herdr.log" "parallel_login_view agy" "P5 로그인용 pane 에서 로그인 명령 실행"
eq "$(sed -n 3p "$TMP/herdr.log")" "pane close tp:1" "P5 로그인용 pane 을 닫음"
# 대기 4초, 둘째 확인은 첫 확인 5초 뒤(마감 뒤)에 로그인됨을 답한다. 마감을 보지 않고 확인 결과만 보면 마감 뒤의 로그인을 받아들인다.
models login2 '{"enabled":true,"max_reviewers":2,"login_wait_seconds":4,"reviewers":['"$R_CODEX,$R_AGY,$R_FABLE"'],"model_rank":{"claude":["fable","opus"]}}'
reset_ctl; mk_sess p5d; : > "$CTL/logout.agy"; echo 5 > "$CTL/login_late.agy"
run_par "$S" RD_AUTHOR_MODEL=claude-opus-5-5 HERDR_ENV=1 HERDR_PANE_ID=w:p1
eq "$(slot_tools)" "claude codex" "P5 herdr 안: 대기 시간(4초) 뒤에 끝난 로그인은 받지 않고 예비 후보가 채움"
eq "$(skip_kinds "$S" agy)" "login" "P5 시간 초과도 login 행"
in_file "$TMP/herdr.log" "pane close tp:1" "P5 시간 초과 뒤 로그인용 pane 을 닫음"
MODELS_CFG="$MODELS_TWO"
reset_ctl; mk_sess p5c; : > "$CTL/logout.codex"; : > "$CTL/oddmsg.codex"
run_par "$S"
eq "$(slot_tools)" "agy codex" "P5 확인 결과가 표에 없으면(unknown) 진행"

echo "=== P6 herdr pane ==="
models three '{"enabled":true,"reviewers":['"$R_CODEX,$R_AGY,$R_AGY2"']}'
reset_ctl; mk_sess p6a
run_par "$S" HERDR_ENV=1 HERDR_PANE_ID=w:p1
eq "$RC:$(calls slot):$(calls main)" "0:3:1" "P6 자리 3개 실행"
eq "$(grep '^pane split' "$TMP/herdr.log" | cut -d' ' -f1-6 | tr '\n' '|')" "pane split w:p1 --direction right --no-focus|pane split tp:1 --direction down --no-focus|pane split w:p1 --direction down --no-focus|" "P6 pane 배치(오른쪽·자리 1 아래·작업 세션 아래, focus 안 뺏음)"
eq "$(grep -c '^pane run' "$TMP/herdr.log")" "3" "P6 pane 마다 뷰어 실행"
eq "$(grep '^pane close' "$TMP/herdr.log" | tr '\n' '|')" "pane close tp:1|pane close tp:2|pane close tp:3|" "P6 끝나면 pane 3개를 닫음"
in_file "$ERR" "병렬 첫 리뷰: 과정을 herdr pane 3개에 보입니다" "P6 안내 줄"
reset_ctl; mk_sess p6b
run_par "$S" HERDR_ENV=1 HERDR_PANE_ID=w:p1 HERDR_FAIL_SPLIT=1
eq "$RC:$(calls slot):$(calls main)" "0:3:1" "P6 herdr 가 실패해도 같은 결과"
in_file "$ERR" "herdr pane 을 띄우지 못해 그 자리는 과정 표시 없이 진행합니다" "P6 pane 실패 경고"
reset_ctl; mk_sess p6c
run_par "$S" HERDR_ENV=1 HERDR_PANE_ID=w:p1 RD_PARALLEL_PANE=0
eq "$RC:$(calls slot):$(wc -l < "$TMP/herdr.log" | tr -d ' ')" "0:3:0" "P6 RD_PARALLEL_PANE=0 이면 herdr 를 부르지 않음"

echo "=== P7 자리 실패 ==="
MODELS_CFG="$MODELS_TWO"
reset_ctl; mk_sess p7a; : > "$CTL/fail.2-agy"
run_par "$S"
eq "$RC:$(calls slot):$(calls main)" "0:2:1" "P7 한 자리 실패 → 합침 턴으로 감"
in_file "$S/seen_prompt" "- R1 codex (model gpt-6.1-sol)" "P7 합침 블록에 성공한 자리"
not_in "$S/seen_prompt" "- R2 agy" "P7 합침 블록에 실패한 자리 없음"
eq "$(skip_kinds "$S" agy)" "parallel-fail" "P7 reviewer_skips.tsv 의 parallel-fail 행"
in_file "$OUT" "parallel reviewers: 1/2" "P7 결과 출력"
in_file "$ERR" "R2 agy fail(exit 1)" "P7 실패한 자리의 결과 줄"
in_file "$ERR" "sessions/p7a/turns/parallel/002/2-agy/adapter.log" "P7 실패한 자리의 출력 경로"
reset_ctl; mk_sess p7b; : > "$CTL/fail.1-codex"; : > "$CTL/fail.2-agy"
run_par "$S"
eq "$RC:$(calls slot):$(calls main)" "0:2:1" "P7 모두 실패 → 단일 리뷰"
not_in "$S/seen_prompt" "PARALLEL INDEPENDENT REVIEWS" "P7 모두 실패하면 합침 블록 없음"
in_file "$ERR" "병렬 첫 리뷰: 성공한 독립 리뷰가 없어 단일 리뷰로 진행합니다." "P7 모두 실패 안내"

echo "=== P8 다시 실행 ==="
reset_ctl; mk_sess p8a; : > "$CTL/fail.main"; echo 42 > "$CTL/tokens"
run_par "$S"
eq "$RC:$(calls slot):$(calls main)" "1:2:1" "P8 합침 실행이 실패한 첫 실행"
run_par "$S"
eq "$RC:$(calls slot):$(calls main)" "0:2:2" "P8 다시 실행: 독립 리뷰를 다시 돌리지 않음"
in_file "$ERR" "토큰 이번 턴 126 / 누적 126" "P8 다시 쓴 자리의 토큰(42×2)이 합침(42)과 함께 이번 턴에 들어감"
in_file "$ERR" "병렬 첫 리뷰: 같은 대상의 독립 리뷰 2개를 다시 씁니다" "P8 다시 쓰기 안내"
in_file "$S/seen_prompt" "- R2 agy (model gemini-4-neon-high): sessions/p8a/turns/parallel/002/2-agy/turns/002_reviewer.md" "P8 다시 쓴 합침 블록"
printf 'v1\n' > "$PROJ/target.md"
reset_ctl; mk_sess p8b other target.md; : > "$CTL/fail.main"
run_par "$S"
printf 'v2\n' > "$PROJ/target.md"
run_par "$S"
eq "$RC:$(calls slot):$(calls main)" "0:4:2" "P8 대상이 바뀌면 병렬 단계를 새로 돎"
if [[ -d "$S/turns/parallel/002.old-1" && -f "$S/turns/parallel/002/result.tsv" ]]; then pass "P8 앞선 병렬 폴더를 002.old-1 로 옮김"; else fail "P8 앞선 병렬 폴더를 002.old-1 로 옮김"; fi

echo "=== P9 중단 신호 ==="
# (a) 자리 어댑터가 도는 동안 TERM
reset_ctl; mk_sess p9a; echo 120 > "$CTL/sleep.codex"; echo 120 > "$CTL/sleep.agy"
run_par_bg "$S"
if ! wait_lines "$CTL/ready" 2; then
  fail "P9a 전제 실패 — 자리 어댑터 2개가 준비되지 않아 중단을 판정할 수 없음"
  stop_bg
else
  bgalive "$BG_PID" && kill -TERM "$BG_PID" 2>/dev/null
  RC=0; wait "$BG_PID" || RC=$?
  eq "$RC" "143" "P9a 종료 코드 143"
  alive=0
  while read -r p; do if kill -0 "$p" 2>/dev/null; then alive=$((alive + 1)); fi; done < "$CTL/pids"
  eq "$alive" "0" "P9a 자리 어댑터가 남지 않음"
  alive=0
  # 남은 것이 있어도 신호를 보내지 않는다 — 끝난 번호를 새로 받은 남의 프로세스일 수 있고, 이 자식(sleep 120)은 스스로 끝난다.
  while read -r p; do if kill -0 "$p" 2>/dev/null; then alive=$((alive + 1)); fi; done < "$CTL/child_pids"
  eq "$alive" "0" "P9a 어댑터가 TERM 을 받아 자기 자식을 정리함(KILL 로 끊지 않음)"
  eq "$(calls main)" "0" "P9a 합침 실행 없음"
  eq "$(awk '$0 == "## Status" { getline; print; exit }' "$S/SESSION.md")" "awaiting-reviewer" "P9a 세션은 Reviewer 차례 그대로"
  in_file "$ERR" "병렬 리뷰가 중단됐습니다" "P9a 중단 안내"
fi
# (b) pane 을 만드는 동안(어댑터를 띄우기 전) TERM
reset_ctl; mk_sess p9b
run_par_bg "$S" HERDR_ENV=1 HERDR_PANE_ID=w:p1 HERDR_HOLD=split
if ! wait_lines "$TMP/herdr.log" 1 '^pane split'; then
  fail "P9b 전제 실패 — pane split 이 불리지 않아 중단을 판정할 수 없음"
  stop_bg
else
  bgalive "$BG_PID" && kill -TERM "$BG_PID" 2>/dev/null; : > "$CTL/go"
  RC=0; wait "$BG_PID" || RC=$?
  eq "$RC:$(calls slot):$(calls main)" "143:0:0" "P9b 종료 코드 143, 어댑터를 하나도 띄우지 않음"
  in_file "$TMP/herdr.log" "pane close tp:1" "P9b 띄운 pane 을 닫음"
fi
# (c) 자리가 모두 끝난 뒤 pane 을 닫는 동안 TERM
reset_ctl; mk_sess p9c
run_par_bg "$S" HERDR_ENV=1 HERDR_PANE_ID=w:p1 HERDR_HOLD=close
if ! wait_lines "$TMP/herdr.log" 1 '^pane close'; then
  fail "P9c 전제 실패 — pane close 가 불리지 않아 중단을 판정할 수 없음"
  stop_bg
else
  bgalive "$BG_PID" && kill -TERM "$BG_PID" 2>/dev/null; : > "$CTL/go"
  RC=0; wait "$BG_PID" || RC=$?
  eq "$RC:$(calls slot):$(calls main)" "143:2:0" "P9c 종료 코드 143, 합침 실행 없음"
fi
# (d) 자리 하나가 먼저 끝난 뒤 중단: 도는 자리에만 TERM 을 보낸다. 끝난 자리의 번호는 다른 프로그램이 새로 받을 수 있다.
: > "$TMP/p9d.sig"
RC=0
bash -c 'source "$1/run_review_turn.sh"; set +e; sig="$2"
  parallel_pane_close_all() { :; }
  kill() { if [[ "$1" != -0 ]]; then if builtin kill -0 "$2" 2>/dev/null; then echo "$1 live"; else echo "$1 dead"; fi >>"$sig"; fi; builtin kill "$@"; }
  bash -c "exit 0" & PAR_PID[0]=$!
  while builtin kill -0 "${PAR_PID[0]}" 2>/dev/null; do sleep 0.1; done
  sleep 120 & PAR_PID[1]=$!
  PAR_SIG=TERM; PAR_SIG_RC=143; parallel_abort' _ "$FAKE" "$TMP/p9d.sig" >/dev/null 2>&1 || RC=$?
eq "$RC:$(tr '\n' ' ' < "$TMP/p9d.sig")" "143:-TERM live " "P9d 먼저 끝난 자리의 번호에는 신호를 보내지 않음"

echo ""
if [[ "$FAIL" -eq 0 ]]; then
  echo "test_review_parallel_turn.sh: PASS"
else
  echo "test_review_parallel_turn.sh: FAIL"
fi
exit "$FAIL"
