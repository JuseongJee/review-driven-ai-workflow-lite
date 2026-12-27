#!/usr/bin/env bash
# test_review_judge_turn.sh — 판정 턴(review-judge-turn) 검증
# 정본: rd-workflow-workspace/specs/base/2026-12-11-1340-review-judge-turn-spec.md 6절 (J1~J9, A1, A2, M1)
#   J: 실행기를 임시 폴더에 복사하고 어댑터를 대역으로 바꿔 통합 실행한다.
#   A: 어댑터 정본을 대역 CLI 로 직접 실행한다(답만 받기).
#   M: model_select.sh show judge.
#   H: 판정 동안 herdr pane 표시(대역 herdr), V: pane 안의 뷰어(judge_pane_view).
#   run_turn 은 herdr 관련 환경 변수를 지운다 — herdr 안에서 돌려도 실제 pane 을 띄우지 않는다.
set -uo pipefail
# macOS awk 는 en_US.UTF-8 에서만 서로 다른 한글을 == 로 같다고 한다. 그런 환경이면 이 파일을 그 로캘로 돌려
# 한글 이름을 비교하는 제품 awk 에서 LC_ALL=C 가 빠지는 회귀를 잡는다.
if LC_ALL=en_US.UTF-8 awk 'BEGIN{exit !("상세"=="제목")}' 2>/dev/null; then export LC_ALL=en_US.UTF-8; fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="${RD_JUDGE_TEST_SRC_DIR:-$script_dir}"

FAIL=0
pass() { printf '  PASS  %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; FAIL=1; }
eq()   { if [ "$1" = "$2" ]; then pass "$3"; else fail "$3 (기대=[$2] 실제=[$1])"; fi; }
in_file()  { if grep -qF -- "$2" "$1" 2>/dev/null; then pass "$3"; else fail "$3 ([$2] 없음: $1)"; fi; }
not_in()   { if grep -qF -- "$2" "$1" 2>/dev/null; then fail "$3 ([$2] 있음: $1)"; else pass "$3"; fi; }
same() { if cmp -s "$1" "$2"; then pass "$3"; else fail "$3 (바이트 불일치)"; fi; }

TMP="$(mktemp -d)" || { echo "test_review_judge_turn.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
[[ -n "$TMP" && -d "$TMP" ]] || { echo "test_review_judge_turn.sh: 임시 디렉터리 검증 실패" >&2; exit 1; }
cleanup() { chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"; }
trap cleanup EXIT
OUT="$TMP/out.txt"; ERR="$TMP/err.txt"

# --- 실행기 사본 (한 번만 만든다). project_root 는 $TMP/proj 가 된다 ---
PROJ="$TMP/proj"; FAKE="$PROJ/rd-workflow/scripts"
mkdir -p "$FAKE/hooks" "$PROJ/sessions" "$TMP/codex_home"
cp "${SRC_DIR}/run_review_turn.sh" "${SRC_DIR}/review_common.sh" "${SRC_DIR}/model_select.sh" "$FAKE/"
for f in _state_common.sh _submodule_common.sh; do
  if [[ -f "${SRC_DIR}/$f" ]]; then cp "${SRC_DIR}/$f" "$FAKE/"; fi
done
cp "${SRC_DIR}/hooks/_open_issues.awk" "$FAKE/hooks/"
cp "${SRC_DIR}/fixtures/models_cache.sample.json" "$TMP/codex_home/models_cache.json"

# 대역 어댑터: EXPECTED_TURN_FILE 이 judge/ 아래이면 판정 파일을, 아니면 리뷰어 턴·CHECKPOINT·SESSION 을 쓴다.
# 호출마다 받은 환경 변수와 지시문을 남긴다. 판정 분기는 시작할 때 리뷰어 산출물을 snap/ 에 복사한다.
cat > "$FAKE/adapter_codex.sh" <<'MOCK_EOF'
#!/usr/bin/env bash
kind=reviewer
case "$EXPECTED_TURN_FILE" in */judge/*) kind=judge ;; esac
printf '%s answer_only=[%s] model=[%s] tool=%s\n' "$kind" "${TOOL_ANSWER_ONLY:-}" "${TOOL_MODEL:-}" "$(basename "$0")" >> "$SESSION_PATH/calls.log"
cp "$PROMPT_FILE" "$SESSION_PATH/seen_prompt.$kind"
if [[ "$kind" == judge ]]; then
  mkdir -p "$SESSION_PATH/snap"
  cp "$SESSION_PATH/SESSION.md" "$SESSION_PATH/CHECKPOINT.md" "$SESSION_PATH"/turns/*_reviewer.md "$SESSION_PATH/snap/"
  if [[ -f "$SESSION_PATH/judge_fail" ]]; then exit 1; fi
  cp "$SESSION_PATH/judge_body.md" "$EXPECTED_TURN_FILE"
  exit 0
fi
printf '# Turn Reviewer\n\n## Findings\n- 없음\n' > "$EXPECTED_TURN_FILE"
cp "$SESSION_PATH/next_checkpoint.md" "$SESSION_PATH/CHECKPOINT.md"
st="$(cat "$SESSION_PATH/next_status" 2>/dev/null || echo awaiting-author)"
ow=Author; if [[ "$st" == awaiting-user ]]; then ow=User; fi
sed -i.bak -e "s/^awaiting-reviewer$/$st/" -e "s/^Reviewer$/$ow/" "$SESSION_PATH/SESSION.md" && rm -f "$SESSION_PATH/SESSION.md.bak"
MOCK_EOF
chmod +x "$FAKE/adapter_codex.sh"
cp "$FAKE/adapter_codex.sh" "$FAKE/adapter_claude.sh"

TOOLS_OK="$TMP/tools.json"
printf '{"default_priority":["codex"],"tools":{"codex":{"bin":"bash"},"claude":{"bin":"bash"}}}' > "$TOOLS_OK"
TOOLS_NO_CLAUDE="$TMP/tools_no_claude.json"
printf '{"default_priority":["codex"],"tools":{"codex":{"bin":"bash"},"claude":{"bin":"%s/no-such-claude"}}}' "$TMP" > "$TOOLS_NO_CLAUDE"

# mk_sess <이름> <이미 끝난 리뷰어 턴 수> [마지막 작성자 턴의 Findings 줄] → S (세션 경로)
# 턴 001(Author)부터 번갈아 쓰고 새 Author 턴으로 끝낸다. 다음 실행이 (끝난 수 + 1)번째 리뷰어 턴이다.
mk_sess() {
  local name="$1" done_n="$2" last_findings="${3:-}" i n
  S="$PROJ/sessions/$name"
  mkdir -p "$S/turns"
  {
    printf '# Review Session\n\n## Session ID\njudge-test\n\n## Review Type\nspec-plan-review\n\n'
    printf '## Review Target\nREQUEST.md\n\n## Review Goal\n판정 턴 테스트\n\n'
    printf '## Status\nawaiting-author\n\n## Current Owner\nAuthor\n\n## Turn Limit\n40 total turns in `turns/*.md`\n\n'
    printf '## Branch Context\n- fr-branch: null\n- worktree-path: null\n- short-title: judge-test\n- lifecycle-stage: spec-review\n- remote-mode: local-only\n'
    printf '\n## Review Scope\n- execution-path: other\n'
  } > "$S/SESSION.md"
  printf '# Review Checkpoint\n\n## Open Issues\n- F1 (턴 002) — a | 해소 조건: b | 상태: c\n\n## Suggested Next Owner\nReviewer\n' > "$S/CHECKPOINT.md"
  : > "$S/USER_ACTION.md"
  for ((i = 1; i <= done_n; i++)); do
    n="$(printf '%03d' $((i * 2 - 1)))"; printf '# %s Author\n본문\n' "$n" > "$S/turns/${n}_author.md"
    n="$(printf '%03d' $((i * 2)))";     printf '# %s Reviewer\n본문\n' "$n" > "$S/turns/${n}_reviewer.md"
  done
  add_author "$S" "$last_findings"
  open_issues "$S" F1 F2
}

# add_author <세션> [Findings 줄] — 다음 번호의 Author 턴을 쓴다
add_author() {
  local s="$1" findings="${2:-}" c n
  c="$(find "$s/turns" -maxdepth 1 -name '[0-9][0-9][0-9]_*.md' | wc -l | tr -d ' ')"
  n="$(printf '%03d' $((c + 1)))"
  { printf '# %s Author\n본문\n' "$n"; if [[ -n "$findings" ]]; then printf '\n## Findings\n%s\n' "$findings"; fi; } > "$s/turns/${n}_author.md"
}

# open_issues <세션> <식별자…> — 다음 리뷰어 턴이 남길 Open Issues
open_issues() {
  local s="$1" id; shift
  {
    printf '# Review Checkpoint\n\n## Open Issues\n'
    for id in "$@"; do printf -- '- %s (턴 002) — 쟁점 | 해소 조건: 조건 | 상태: 미해결\n' "$id"; done
    printf '\n## Suggested Next Owner\nAuthor\n'
  } > "$s/next_checkpoint.md"
}

judge_body() { printf '%s\n' "# Judge" "" "## Verdicts" "$@" "" "## Reasoning" "x" > "$S/judge_body.md"; }
judge_calls() { local n; n="$(grep -c '^judge ' "$1/calls.log" 2>/dev/null || true)"; printf '%s' "${n:-0}"; }
tsv_rows() { awk -F'\t' -v st="$2" '$1 !~ /^#/ && $10 == st { c++ } END { print c + 0 }' "$1/judge_runs.tsv" 2>/dev/null || printf '0'; }

# run_turn <세션> — RC·$OUT·$ERR. MODELS_CFG·TOOLS_CFG 로 설정을, RUN_ENV 로 호출자 환경 변수 하나를 바꾼다.
MODELS_CFG=""; TOOLS_CFG=""; RUN_ENV="RD_JUDGE_TEST=1"
run_turn() {
  RC=0
  env -u HERDR_ENV -u HERDR_PANE_ID -u CLAUDE_CODE_ENTRYPOINT -u RD_JUDGE_PANE "$RUN_ENV" RD_MODELS_CONFIG="${MODELS_CFG:-$TMP/no-models.json}" REVIEW_TOOLS_CONFIG="${TOOLS_CFG:-$TOOLS_OK}" CODEX_HOME="$TMP/codex_home" \
    bash "$FAKE/run_review_turn.sh" "$1" >"$OUT" 2>"$ERR" || RC=$?
}

echo "=== J2 r=3 → 부르지 않음 ==="
mk_sess s1 2
judge_body '- F1 — 지금 고침 | 범주: 기본 경로 | 근거: 재현 출력이 턴 006 에 있음' \
           '- F2 — 알려진 한계 | 범주: 드문 조건 | 조건: 감시가 한 시간 넘게 멈췄다 재개할 때 | 근거: 평소 경로에서는 생기지 않음'
run_turn "$S"
eq "$RC" "0" "J2 r=3 rc 0"
eq "$(judge_calls "$S")" "0" "J2 r=3 판정 호출 없음"

echo "=== J1 r=4, 남은 이의 둘 → 판정 한 번 ==="
add_author "$S"
RUN_ENV="TOOL_ANSWER_ONLY=1"; run_turn "$S"; RUN_ENV="RD_JUDGE_TEST=1"
eq "$RC" "0" "J1 rc 0"
eq "$(judge_calls "$S")" "1" "J1 판정 호출 1회"
in_file "$ERR" "--- 판정 턴: claude (사유: 리뷰어 4회째, 대상: F1 F2) ---" "J1 시작 줄(도구·사유·대상)"
in_file "$OUT" "judge file: sessions/s1/judge/008_judge.md" "J1 판정 파일 경로"
in_file "$OUT" "judge verdict: F1 지금 고침 (기본 경로)" "J1 F1 판정 줄"
in_file "$OUT" "judge verdict: F2 알려진 한계 (드문 조건)" "J1 F2 판정 줄"
if [[ -f "$S/judge/008_judge.md" ]]; then pass "J1 판정 파일 생성"; else fail "J1 판정 파일 생성"; fi
eq "$(tsv_rows "$S" ok)" "2" "J1 judge_runs.tsv 성공 행 2"
eq "$(awk -F'\t' '$2 == "judge" { c++ } END { print c + 0 }' "$S/turn_metrics.tsv" 2>/dev/null)" "1" "J1 turn_metrics.tsv 의 judge 행"
l_judge="$(grep -n -F -- '--- 판정 턴:' "$ERR" | head -1 | cut -d: -f1)"
l_cost="$(grep -n -F -- '리뷰 비용:' "$ERR" | head -1 | cut -d: -f1)"
if [[ -n "$l_judge" && -n "$l_cost" && "$l_cost" -gt "$l_judge" ]]; then pass "J1 리뷰 비용 줄이 판정 뒤"; else fail "J1 리뷰 비용 줄이 판정 뒤 (판정 줄=${l_judge:-없음} 비용 줄=${l_cost:-없음})"; fi
eq "$(find "$S/turns" -maxdepth 1 -name '*.md' | wc -l | tr -d ' ')" "8" "J1 turns/ 파일 수(판정 파일은 세지 않음)"
in_file "$S/calls.log" "judge answer_only=[1]" "J1 판정 실행은 답만 받기"
eq "$(grep -c '^reviewer answer_only=\[\]' "$S/calls.log")" "2" "J1 리뷰어 실행에는 답만 받기가 새지 않음"
not_in "$S/seen_prompt.reviewer" "JUDGE VERDICTS" "J1 판정 전 리뷰어 지시문에 판정 블록 없음"

echo "=== J2 r=5 → 부르지 않음, r=6 → 부름 ==="
add_author "$S"; run_turn "$S"
eq "$(judge_calls "$S")" "1" "J2 r=5 판정 호출 없음(직전 성공에서 1턴)"
add_author "$S"; run_turn "$S"
eq "$(judge_calls "$S")" "2" "J2 r=6 판정 호출"

echo "=== J3 범위 밖 요청 → 그 식별자만, 성공 뒤에는 다시 부르지 않음 ==="
mk_sess s3 1 '- F1 — 범위 밖 요청. 근거: 드문 입력에서만 생김'
judge_body '- F1 — 알려진 한계 | 범주: 드문 조건 | 조건: 다섯 조건이 겹친 입력 | 근거: 평소 입력에서는 생기지 않음'
run_turn "$S"
eq "$(judge_calls "$S")" "1" "J3 r=2 판정 호출"
in_file "$ERR" "(사유: 범위 밖 요청, 대상: F1) ---" "J3 사유·대상"
in_file "$S/seen_prompt.judge" "TARGETS: F1" "J3 판정 지시문의 대상"
not_in "$S/seen_prompt.judge" "TARGETS: F1 F2" "J3 대상에 F2 없음"
add_author "$S"; run_turn "$S"
eq "$(judge_calls "$S")" "1" "J3 r=3 다시 부르지 않음(요청 뒤 성공한 판정 있음)"

echo "=== J4 이의가 남은 awaiting-user → 부르지 않음 ==="
mk_sess s4 3; printf 'awaiting-user\n' > "$S/next_status"
run_turn "$S"
eq "$RC" "0" "J4 rc 0"
eq "$(judge_calls "$S")" "0" "J4 판정 호출 없음"

echo "=== J5 꺼짐 / 쓸 수 있는 후보 없음 ==="
mk_sess s5a 3
printf '{"version":1,"judge":{"enabled":false}}' > "$TMP/models_off.json"
MODELS_CFG="$TMP/models_off.json"; run_turn "$S"; MODELS_CFG=""
eq "$(judge_calls "$S")" "0" "J5 enabled=false 판정 호출 없음"
not_in "$ERR" "판정 턴" "J5 enabled=false 판정 안내 없음"
mk_sess s5b 3
printf '{"version":1,"judge":{"candidates":[{"tool":"claude","model":"fable"}]}}' > "$TMP/models_claude.json"
MODELS_CFG="$TMP/models_claude.json"; TOOLS_CFG="$TOOLS_NO_CLAUDE"; run_turn "$S"; MODELS_CFG=""; TOOLS_CFG=""
eq "$RC" "0" "J5 후보 없음 rc 0"
eq "$(judge_calls "$S")" "0" "J5 후보 없음 판정 호출 없음"
in_file "$ERR" "쓸 수 있는 후보가 없어 판정을 건너뜁니다" "J5 후보 없음 알림"

echo "=== J6 판정 실패 → 리뷰는 그대로, 다음 턴에 다시 ==="
mk_sess s6a 3; judge_body '- F1 — 지금 고침 | 범주: 기본 경로 | 근거: x'; : > "$S/judge_fail"
run_turn "$S"
eq "$RC" "0" "J6 실패해도 rc 0"
in_file "$ERR" "판정 도구(claude)가 실패했습니다" "J6 경고"
eq "$(tsv_rows "$S" fail)" "1" "J6 실패 행"
same "$S/SESSION.md" "$S/snap/SESSION.md" "J6 SESSION 바이트 불변"
same "$S/CHECKPOINT.md" "$S/snap/CHECKPOINT.md" "J6 CHECKPOINT 바이트 불변"
same "$S/turns/008_reviewer.md" "$S/snap/008_reviewer.md" "J6 리뷰어 턴 파일 바이트 불변"
rm -f "$S/judge_fail"; add_author "$S"; run_turn "$S"
eq "$(judge_calls "$S")" "2" "J6 r=5 다시 부름(성공한 정기 판정이 없음)"
eq "$(awk -F'\t' '$6 == "F1" && $10 == "ok" { c++ } END { print c + 0 }' "$S/judge_runs.tsv")" "1" "J6 r=5 성공 행"
mk_sess s6b 1 '- F1 — 범위 밖 요청. 근거: 드문 입력'; judge_body '- F1 — 지금 고침 | 범주: 기본 경로 | 근거: x'; : > "$S/judge_fail"
run_turn "$S"
eq "$(tsv_rows "$S" fail)" "1" "J6 범위 밖 요청 판정 실패 행"
rm -f "$S/judge_fail"; add_author "$S"; run_turn "$S"
eq "$(judge_calls "$S")" "2" "J6 r=3 다시 부름(요청을 다시 적지 않음)"
in_file "$S/seen_prompt.judge" "TARGETS: F1" "J6 r=3 대상은 F1"

echo "=== J7 무효 줄·빠진 대상 → 판정 없음, 유효 줄은 그대로 ==="
mk_sess s7a 3; open_issues "$S" F1 F2 F3 F4 F5 F6
judge_body '- F1 — 알려진 한계 | 범주: 기본 경로 | 조건: c | 근거: r' \
           '- F2 — 알려진 한계 | 범주: 드문 조건 | 근거: r' \
           '- F3 — 걷어냄 | 범주: 기본 경로 | 근거: r' \
           '- F4 — 지금 고침 | 범주: 검증 공백' \
           '- F5 — 알려진 한계 | 범주: 근거 부족 | 조건: 코드 인용만 있고 재현 출력이 없음 | 근거: 잘못된 동작을 확인하지 못함'
run_turn "$S"
for id in F1 F2 F3 F4 F6; do in_file "$OUT" "judge verdict: ${id} 판정 없음" "J7 ${id} 판정 없음"; done
in_file "$OUT" "judge verdict: F5 알려진 한계 (근거 부족)" "J7 유효 줄(근거 부족)"
in_file "$ERR" "F1 은 판정 없음으로 둡니다 — 범주 기본 경로 은 알려진 한계로 넘기지 못함" "J7 사유: 넘기지 못하는 범주"
in_file "$ERR" "F2 은 판정 없음으로 둡니다 — 알려진 한계에 조건 칸이 없음" "J7 사유: 조건 없음"
in_file "$ERR" "F3 은 판정 없음으로 둡니다 — 걷어냄에 장치 칸이 없음" "J7 사유: 장치 없음"
in_file "$ERR" "F4 은 판정 없음으로 둡니다 — 근거 칸이 없음" "J7 사유: 근거 없음"
in_file "$ERR" "F6 은 판정 없음으로 둡니다 — 판정 줄이 없음" "J7 사유: 줄 없음"
eq "$(awk -F'\t' '$6 == "F5" { print $7 "|" $8 "|" $9 "|" $10 }' "$S/judge_runs.tsv")" "알려진 한계|근거 부족|코드 인용만 있고 재현 출력이 없음|ok" "J7 기록의 조건 칸"
mk_sess s7b 3; judge_body '- F1 — 알려진 한계 | 범주: 기본 경로 | 조건: c | 근거: r' '- F2 — 넘김 | 범주: 드문 조건 | 근거: r'
run_turn "$S"
eq "$RC" "0" "J7 유효 줄 없음 rc 0"
eq "$(tsv_rows "$S" invalid)" "1" "J7 유효 줄 없음 → invalid 행"
in_file "$ERR" "유효한 판정 줄이 없습니다" "J7 유효 줄 없음 경고"

echo "=== J8 다음 리뷰어 지시문의 판정 블록 ==="
mk_sess s8 1
{
  printf '# turn\tround\ttrigger\tcandidate\tmodel\tid\tverdict\tcategory\tdetail\tstatus\tepoch\n'
  printf '008\t4\tround\tclaude:-:-\tm\tF1\t알려진 한계\t드문 조건\t감시를 재개할 때\tok\t1\n'
  printf '008\t4\tround\tclaude:-:-\tm\tF2\t지금 고침\t기본 경로\t-\tok\t1\n'
  printf '010\t5\toos\tclaude:-:-\tm\tF2\t걷어냄\t기본 경로\t잠금 파일을 없애고 단일 실행으로\tok\t2\n'
} > "$S/judge_runs.tsv"
run_turn "$S"
P="$S/seen_prompt.reviewer"
in_file "$P" "- F1 — 알려진 한계 | 범주: 드문 조건 | 조건: 감시를 재개할 때 | sessions/s8/judge/008_judge.md" "J8 F1 줄(조건·008 파일)"
in_file "$P" "- F2 — 걷어냄 | 범주: 기본 경로 | 장치: 잠금 파일을 없애고 단일 실행으로 | sessions/s8/judge/010_judge.md" "J8 F2 줄(최신 판정·010 파일)"
in_file "$P" "(결정: 판정 턴 NNN)" "J8 범위 밖 줄로 옮기라는 규칙"
in_file "$P" "occurs without the condition the judge wrote" "J8 조건과 어긋나는 근거가 있으면 유지"
in_file "$P" 'Exception: an "알려진 한계" verdict in the JUDGE VERDICTS block' "J8 SCOPE RULES 예외 줄"

echo "=== J9 후보 고르기 ==="
mkdir -p "$TMP/pick_none" "$TMP/pick_pinned"
{
  printf '# turn\tround\ttrigger\tcandidate\tmodel\tid\tverdict\tcategory\tdetail\tstatus\tepoch\n'
  printf '008\t4\tround\tclaude:-:-\tm\tF1\t지금 고침\t기본 경로\t-\tok\t1\n'
  printf '010\t5\tround\tcodex:gpt-6.1-sol:-\tm\tF1\t지금 고침\t기본 경로\t-\tok\t2\n'
} > "$TMP/pick_pinned/judge_runs.tsv"
pick_many() { # <세션> <횟수> → 뽑힌 후보의 종류(정렬·중복 제거)
  bash -c 'source "$1/review_common.sh"; set +e
    for ((i = 0; i < $3; i++)); do judge_pick_candidate "$2" "$(printf "claude:-:-\ncodex:gpt-6.1-sol:-")"; printf "%s\n" "$JUDGE_CANDIDATE"; done' _ "$FAKE" "$1" "$2" 2>/dev/null | sort -u | tr '\n' ' '
}
eq "$(pick_many "$TMP/pick_none" 40)" "claude:-:- codex:gpt-6.1-sol:- " "J9 기록 없음: 40번 중 두 후보가 모두 나옴"
eq "$(pick_many "$TMP/pick_pinned" 20)" "codex:gpt-6.1-sol:- " "J9 성공 행이 A 다음 B: 20번 모두 B"
mk_sess s9 3; judge_body '- F1 — 지금 고침 | 범주: 기본 경로 | 근거: x'
printf '{"version":1,"judge":{"candidates":[{"tool":"codex","model":"zzz"},{"tool":"claude","model":"fable"}]}}' > "$TMP/models_mix.json"
MODELS_CFG="$TMP/models_mix.json"; run_turn "$S"; MODELS_CFG=""
in_file "$S/calls.log" "judge answer_only=[1] model=[fable] tool=adapter_claude.sh" "J9 남은 후보(Claude)로 실행, 모델 전달"
in_file "$ERR" "계열 'zzz' 을 찾지 못했습니다" "J9 빠진 후보 알림"

echo "=== H1 herdr pane 안 → 판정 동안 옆 pane 을 띄우고 끝나면 닫음 ==="
# 대역 herdr: 받은 인자를 남기고, pane split 에는 pane id 를 돌려주고, pane run 에는 받은 명령을 실제로 실행한다
# (실제 herdr 가 셸에 치는 명령의 인용이 맞는지와 뷰어가 스스로 끝나는지를 함께 본다).
HBIN="$TMP/hbin"; mkdir -p "$HBIN"
cat > "$HBIN/herdr" <<'MOCK_EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$HERDR_LOG"
case "$1 $2" in
  "pane split")
    if [[ -n "${HERDR_FAIL_SPLIT:-}" ]]; then exit 1; fi
    printf '{"id":"cli:pane:split","result":{"pane":{"pane_id":"tp:9","tab_id":"tt:1"},"type":"pane_info"}}\n' ;;
  "pane run")
    bash -c "$4" > "$HERDR_VIEW_OUT" 2>&1 &
    printf '%s\n' "$!" > "$HERDR_VIEW_PID" ;;
esac
exit 0
MOCK_EOF
chmod +x "$HBIN/herdr"
# run_turn_h <세션> <환경 변수 할당…> — 대역 herdr 를 PATH 앞에 두고 실행한다
run_turn_h() {
  local s="$1"; shift
  RC=0; : > "$TMP/herdr.log"; rm -f "$TMP/view.out" "$TMP/view.pid"
  env -u HERDR_ENV -u HERDR_PANE_ID -u CLAUDE_CODE_ENTRYPOINT -u RD_JUDGE_PANE PATH="$HBIN:$PATH" \
    HERDR_LOG="$TMP/herdr.log" HERDR_VIEW_OUT="$TMP/view.out" HERDR_VIEW_PID="$TMP/view.pid" \
    RD_MODELS_CONFIG="$TMP/no-models.json" REVIEW_TOOLS_CONFIG="$TOOLS_OK" CODEX_HOME="$TMP/codex_home" "$@" \
    bash "$FAKE/run_review_turn.sh" "$s" >"$OUT" 2>"$ERR" || RC=$?
}
# gone <pid> — 끝나면 바로 0. 상한 60초는 멈춤 방지용이다(느린 컴퓨터에서는 뷰어가 판정이 끝난 뒤에 뜨기도 한다)
gone() { local i; for ((i = 0; i < 600; i++)); do kill -0 "$1" 2>/dev/null || return 0; sleep 0.1; done; return 1; }

mk_sess sh1 3; judge_body '- F1 — 지금 고침 | 범주: 기본 경로 | 근거: x'
run_turn_h "$S" HERDR_ENV=1 HERDR_PANE_ID=w:p1
eq "$RC" "0" "H1 rc 0"
in_file "$OUT" "judge verdict: F1 지금 고침 (기본 경로)" "H1 판정 줄 그대로"
eq "$(tsv_rows "$S" ok)" "2" "H1 judge_runs.tsv 성공 행(대상 F1·F2)"
eq "$(wc -l < "$TMP/herdr.log" | tr -d ' ')" "3" "H1 herdr 호출 3번(split·run·close)"
eq "$(sed -n 1p "$TMP/herdr.log" | cut -d' ' -f1-6)" "pane split w:p1 --direction right --no-focus" "H1 지금 pane 을 오른쪽으로 나눔(focus 안 뺏음)"
eq "$(sed -n 2p "$TMP/herdr.log" | cut -d' ' -f1-5)" "pane run tp:9 exec bash" "H1 띄운 pane 에서 뷰어 실행"
if LC_ALL=C grep -q '[^ -~]' <(sed -n 2p "$TMP/herdr.log"); then fail "H1 pane 명령이 ASCII 가 아님"; else pass "H1 pane 명령은 ASCII(한글은 \$'\\NNN')"; fi
eq "$(sed -n 3p "$TMP/herdr.log")" "pane close tp:9" "H1 판정 뒤 같은 pane 을 닫음"
in_file "$ERR" "판정 턴: 과정을 옆 herdr pane 에 보입니다" "H1 안내 줄"
vpid="$(cat "$TMP/view.pid" 2>/dev/null)"
if [[ -n "$vpid" ]] && gone "$vpid"; then pass "H1 판정을 돌린 프로세스가 끝나면 뷰어도 끝남"; else fail "H1 뷰어가 끝나지 않음 (pid=${vpid:-없음})"; case "$(ps -ww -o command= -p "${vpid:-0}" 2>/dev/null)" in *"$TMP/"*) kill "$vpid" 2>/dev/null ;; esac; fi   # 이 실행의 뷰어일 때만 끝낸다
in_file "$TMP/view.out" "판정 턴 — claude / 모델 CLI 기본값 / 사유: 리뷰어 4회째 / 대상: F1 F2 (sessions/sh1)" "H1 pane 명령의 인용이 셸에서 풀려 머리 줄이 나옴"

echo "=== H2 herdr 밖·무인 실행·끔 → herdr 를 부르지 않음 ==="
for e in "HERDR_PANE_ID=w:p1" "HERDR_ENV=1" "CLAUDE_CODE_ENTRYPOINT=sdk-cli" "RD_JUDGE_PANE=0"; do
  mk_sess "sh2-${e%%=*}" 3; judge_body '- F1 — 지금 고침 | 범주: 기본 경로 | 근거: x'
  case "$e" in
    HERDR_PANE_ID=*|HERDR_ENV=*) run_turn_h "$S" "$e" ;;
    *) run_turn_h "$S" HERDR_ENV=1 HERDR_PANE_ID=w:p1 "$e" ;;
  esac
  eq "$(wc -l < "$TMP/herdr.log" | tr -d ' ')" "0" "H2 [$e] herdr 호출 없음"
  in_file "$OUT" "judge verdict: F1 지금 고침 (기본 경로)" "H2 [$e] 판정은 그대로"
done

echo "=== H3 pane 을 띄우지 못함 → 경고만, 판정은 그대로 ==="
mk_sess sh3 3; judge_body '- F1 — 지금 고침 | 범주: 기본 경로 | 근거: x'
run_turn_h "$S" HERDR_ENV=1 HERDR_PANE_ID=w:p1 HERDR_FAIL_SPLIT=1
eq "$RC" "0" "H3 rc 0"
in_file "$ERR" "herdr pane 을 띄우지 못해 과정 표시 없이 진행합니다" "H3 경고"
in_file "$OUT" "judge verdict: F1 지금 고침 (기본 경로)" "H3 판정 줄 그대로"
eq "$(tsv_rows "$S" ok)" "2" "H3 judge_runs.tsv 성공 행(대상 F1·F2)"
not_in "$TMP/herdr.log" "pane run" "H3 뷰어를 실행하지 않음"

echo "=== V1 뷰어: 이번 실행의 로그만, claude 출력을 읽을 줄로, 감시 프로세스가 끝나면 끝남 ==="
if ! command -v jq >/dev/null 2>&1; then
  printf 'env-skip: test_review_judge_turn V1 — jq 가 없어 claude 출력 변환을 볼 수 없음\n' >&2
else
  V="$TMP/v1"; mkdir -p "$V"
  printf 'OLD-LOG\n' > "$V/.claude_output.OLD111"
  printf '%s\n' "$V/.claude_output.OLD111" > "$V/skip"
  printf 'STABLE-LOG\n' > "$V/.claude_output.log"
  {
    printf '%s\n' '{"type":"system","subtype":"init","model":"claude-mock"}'
    printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/x/turns/008_reviewer.md"}}]}}'
    printf '%s\n' 'plain stderr line'
    printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"F1 은 기본 경로에서 재현됩니다."}]}}'
    printf '%s' '{"type":"result","subtype":"success","duration_ms":'
  } > "$V/.claude_output.NEW222"
  # 감시 대상(owner)은 뷰어가 이어 붙인 줄까지 낸 뒤에 끝낸다. 고정 2초로 두면 느린 컴퓨터에서 뷰어가 뜨기 전에 끝난다.
  sleep 300 & owner=$!
  # shellcheck disable=SC2016
  bash -c 'source "$1" && judge_pane_view "${@:2}"' _ "$FAKE/review_common.sh" "$V" claude "$V/skip" "$owner" "머리 줄 V1" > "$V/out" 2>&1 &
  vp=$!
  # view_has <문자열> — 뷰어 출력에 나올 때까지 기다린다(최대 120초, 뷰어가 먼저 끝나면 그만둔다). 나오지 않으면 아래 단언이 FAIL 한다.
  view_has() { local t0=$SECONDS; until grep -qF -- "$1" "$V/out"; do (( SECONDS - t0 < 120 )) && jobs -pr | grep -qx "$vp" || return 1; sleep 0.1; done; }
  view_has "F1 은 기본 경로에서 재현됩니다."
  sleep 0.5   # 뷰어가 끊긴 줄의 앞부분을 읽을 틈
  printf '%s\n' '98765}' >> "$V/.claude_output.NEW222"
  view_has "끝 — "
  if jobs -pr | grep -qx "$owner"; then kill "$owner"; fi
  wait "$owner" 2>/dev/null
  if gone "$vp"; then pass "V1 감시 프로세스가 끝나면 뷰어도 끝남"; else fail "V1 뷰어가 끝나지 않음"; if jobs -pr | grep -qx "$vp"; then kill "$vp" 2>/dev/null; fi; fi
  in_file "$V/out" "머리 줄 V1" "V1 머리 줄"
  in_file "$V/out" "시작 — 모델 claude-mock" "V1 시작 줄"
  in_file "$V/out" "→ Read /x/turns/008_reviewer.md" "V1 도구 호출과 대상 파일"
  in_file "$V/out" "· F1 은 기본 경로에서 재현됩니다." "V1 답 글"
  in_file "$V/out" "plain stderr line" "V1 JSON 이 아닌 줄은 그대로"
  in_file "$V/out" "끝 — success (98초)" "V1 끊겨 들어온 줄을 이어 붙임"
  not_in "$V/out" "OLD-LOG" "V1 이전 실행의 임시 로그를 읽지 않음"
  not_in "$V/out" "STABLE-LOG" "V1 안정 이름 로그를 읽지 않음"
fi

echo "=== A1 adapter_codex.sh 답만 받기 ==="
A="$TMP/a1"; mkdir -p "$A/turns" "$A/judge" "$A/bin"
printf '## Current Owner\nAuthor\n\n## Status\nawaiting-author\n\n## Turn Limit\n20\n' > "$A/SESSION.md"
cat > "$A/bin/codex" <<'MOCK_EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$MOCK_ARGS_OUT"
lm=""
for ((i = 1; i <= $#; i++)); do
  if [ "${!i}" = "--output-last-message" ]; then j=$((i + 1)); lm="${!j}"; fi
done
if [ -n "$lm" ]; then printf '# Judge 008\n\n## Verdicts\n- F1 — 지금 고침 | 범주: 기본 경로 | 근거: codex\n' > "$lm"; fi
cat >/dev/null
exit 0
MOCK_EOF
chmod +x "$A/bin/codex"
rc=0
MOCK_ARGS_OUT="$A/args.txt" TOOL_ANSWER_ONLY=1 TOOL_BIN="$A/bin/codex" SESSION_PATH="$A" PROMPT_FILE="/dev/null" \
  EXPECTED_TURN_FILE="$A/judge/008_judge.md" PROJECT_ROOT="$A" bash "${SRC_DIR}/adapter_codex.sh" >"$OUT" 2>"$ERR" || rc=$?
eq "$rc" "0" "A1 rc 0"
eq "$(awk '/^--sandbox$/ { getline; print }' "$A/args.txt" 2>/dev/null)" "read-only" "A1 --sandbox read-only"
not_in "$A/args.txt" "workspace-write" "A1 workspace-write 없음"
eq "$(awk '/^exec$/ { e = 1 } e && p == "-c" && /^approval_policy=/ { print } { p = $0 }' "$A/args.txt" 2>/dev/null)" 'approval_policy="never"' "A1 승인 정책 never 를 exec 뒤 -c 로 넘김"
not_in "$A/args.txt" "--add-dir" "A1 --add-dir 없음"
eq "$(cat "$A/judge/008_judge.md" 2>/dev/null)" "$(printf '# Judge 008\n\n## Verdicts\n- F1 — 지금 고침 | 범주: 기본 경로 | 근거: codex')" "A1 판정 파일 = 마지막 답"

echo "=== A2 adapter_claude.sh 답만 받기 ==="
A="$TMP/a2"; mkdir -p "$A/turns" "$A/judge" "$A/bin"
printf '## Current Owner\nAuthor\n\n## Status\nawaiting-author\n\n## Turn Limit\n20\n' > "$A/SESSION.md"
cat > "$A/bin/claude" <<'MOCK_EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$MOCK_ARGS_OUT"
cat >/dev/null
printf '%s\n' '{"type":"system","subtype":"init","model":"claude-mock"}'
printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"# Judge 008\n\n## Verdicts\n- F1 — 지금 고침 | 범주: 기본 경로 | 근거: claude"}'
exit 0
MOCK_EOF
chmod +x "$A/bin/claude"
# 프로젝트 설정의 auto 는 claude 가 무시하므로 dontAsk 를 막지 않아야 한다.
mkdir -p "$A/cfg" "$A/.claude"; printf '{"permissions":{"defaultMode":"auto"}}\n' > "$A/.claude/settings.local.json"
rc=0
WSL_DISTRO_NAME="" CLAUDE_CONFIG_DIR="$A/cfg" MOCK_ARGS_OUT="$A/args.txt" TOOL_ANSWER_ONLY=1 TOOL_BIN="$A/bin/claude" SESSION_PATH="$A" PROMPT_FILE="/dev/null" \
  EXPECTED_TURN_FILE="$A/judge/008_judge.md" PROJECT_ROOT="$A" bash "${SRC_DIR}/adapter_claude.sh" >"$OUT" 2>"$ERR" || rc=$?
eq "$rc" "0" "A2 rc 0"
eq "$(awk '/^--tools$/ { getline; print }' "$A/args.txt" 2>/dev/null)" "Read,Glob,Grep" "A2 --tools Read,Glob,Grep"
eq "$(awk '/^--allowedTools$/ { getline; print }' "$A/args.txt" 2>/dev/null)" "Read,Glob,Grep" "A2 --allowedTools Read,Glob,Grep"
not_in "$A/args.txt" "Edit" "A2 쓰는 도구 없음"
in_file "$A/args.txt" "--strict-mcp-config" "A2 MCP 서버를 싣지 않음(--strict-mcp-config)"
eq "$(cat "$A/judge/008_judge.md" 2>/dev/null)" "$(printf '# Judge 008\n\n## Verdicts\n- F1 — 지금 고침 | 범주: 기본 경로 | 근거: claude')" "A2 판정 파일 = result 이벤트의 답"
eq "$(awk '/^--permission-mode$/ { getline; print }' "$A/args.txt" 2>/dev/null)" "dontAsk" "A2 허용 밖 도구는 묻지 않고 거부(--permission-mode dontAsk)"
printf '{"permissions":{"defaultMode":\n  "auto"}}\n' > "$A/cfg/settings.json"
rc=0
CLAUDE_CONFIG_DIR="$A/cfg" MOCK_ARGS_OUT="$A/args_auto.txt" TOOL_BIN="$A/bin/claude" SESSION_PATH="$A" PROMPT_FILE="/dev/null" \
  EXPECTED_TURN_FILE="$A/turns/002_reviewer.md" PROJECT_ROOT="$A" bash "${SRC_DIR}/adapter_claude.sh" >"$OUT" 2>"$ERR" || rc=$?
in_file "$A/args_auto.txt" "Edit,Write,Read,Glob,Grep,Bash" "A2 auto 사용자 — 리뷰어 턴 허용 목록"
not_in "$A/args_auto.txt" "--permission-mode" "A2 auto 사용자 — 모드를 바꾸지 않음(명령별 안전 검사 유지)"

echo "=== M1 model_select.sh show judge ==="
show_judge() { RD_MODELS_CONFIG="$1" CODEX_HOME="$TMP/codex_home" bash "$FAKE/model_select.sh" show judge >"$OUT" 2>"$ERR" || true; }
show_judge "$TMP/no-models.json"
in_file "$OUT" "판정 턴: 켬 (내장 기본값)" "M1 파일 없음 → 켬"
eq "$(grep -c '후보 ' "$OUT")" "1" "M1 내장 후보 하나"
in_file "$OUT" "후보 1: claude / 모델 CLI 기본값" "M1 내장 후보는 claude"
show_judge "$TMP/models_off.json"
in_file "$OUT" "판정 턴: 끔" "M1 enabled=false → 끔"
printf '{"version":1,"judge":{"candidates":[{"tool":"gemini","model":"x"},{"tool":"claude","model":"fable"},{"tool":"codex","model":"zzz"}]}}' > "$TMP/models_bad.json"
show_judge "$TMP/models_bad.json"
in_file "$ERR" "1번째 후보가 올바르지 않습니다" "M1 허용값 밖의 후보 경고"
not_in "$OUT" "gemini" "M1 허용값 밖의 후보를 뺌"
in_file "$OUT" "codex / 모델 zzz / effort 미전달 (사용할 수 없음" "M1 해석하지 못하는 계열"

echo
if [[ "$FAIL" == "0" ]]; then echo "ALL PASS"; else echo "FAILED"; fi
exit "$FAIL"
