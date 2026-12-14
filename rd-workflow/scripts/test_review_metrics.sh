#!/usr/bin/env bash
# test_review_metrics.sh — 리뷰 턴 계측 계약 검증 (review-speedup-2-effort-policy-tuning)
# ① 단위: append_turn_metric / compute_target_bytes ② 통합: mock adapter 로 ok/fail/timeout 3경로
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

FAIL=0
pass() { printf '  PASS  %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; FAIL=1; }
eq()   { if [ "$1" = "$2" ]; then pass "$3"; else fail "$3 (기대=[$2] 실제=[$1])"; fi; }
chk()  { if [ "$1" -eq 0 ]; then pass "$2"; else fail "$2"; fi; }

TMP="$(mktemp -d)" || { echo "test_review_metrics.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMP" && -d "$TMP" ]] || { echo "test_review_metrics.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
cleanup() { chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"; }
trap cleanup EXIT

echo "=== 단위: append_turn_metric / compute_target_bytes ==="
(
  source "${script_dir}/run_review_turn.sh" 2>/dev/null
  set +e

  # compute_target_bytes: 줄 단위 분리 (Review Target 은 줄당 1개 — 공백 포함 경로 안전)
  printf 'aaaa' > "$TMP/a.md"          # 4 bytes
  printf 'bb'   > "$TMP/b.md"          # 2 bytes
  REVIEW_TARGET="$(printf '%s\n%s' "$TMP/a.md" "$TMP/b.md")"
  eq "$(compute_target_bytes)" "6" "target_bytes: spec+plan 2줄 합산"

  REVIEW_TARGET="git diff main...HEAD"
  eq "$(compute_target_bytes)" "-" "target_bytes: 파일 아님(diff 명령) → -"

  mkdir -p "$TMP/dir with space"
  printf 'ccc' > "$TMP/dir with space/spec.md"   # 3 bytes
  REVIEW_TARGET="$TMP/dir with space/spec.md"
  eq "$(compute_target_bytes)" "3" "target_bytes: 공백 포함 경로"

  REVIEW_TARGET="$(printf '%s\n%s' "$TMP/a.md" "$TMP/none.md")"
  eq "$(compute_target_bytes)" "4" "target_bytes: 실존 파일만 합산"

  # append_turn_metric: 헤더 + 레코드
  session_dir="$TMP/sess"; mkdir -p "$session_dir"
  append_turn_metric 2 spec-plan-review codex high 1000 6 100 160 ok gpt-6.2-sol
  eq "$(wc -l < "$session_dir/turn_metrics.tsv" | tr -d ' ')" "2" "첫 기록: 헤더 1 + 레코드 1"
  eq "$(head -1 "$session_dir/turn_metrics.tsv")" "$(printf '# turn\treview_type\ttool\teffort\tprompt_bytes\ttarget_bytes\tstart_epoch\tend_epoch\twall_seconds\tstatus\tmodel\ttokens')" "헤더 형식(12열, 맨 뒤 model·tokens)"
  eq "$(sed -n 2p "$session_dir/turn_metrics.tsv")" "$(printf '2\tspec-plan-review\tcodex\thigh\t1000\t6\t100\t160\t60\tok\tgpt-6.2-sol\t-')" "레코드: wall=60 계산 포함 12필드, 토큰 인자 없음 → -"

  append_turn_metric 4 spec-plan-review codex "" 1000 - 200 230 timeout
  eq "$(wc -l < "$session_dir/turn_metrics.tsv" | tr -d ' ')" "3" "append-only: 헤더 재기록 없음"
  eq "$(sed -n 3p "$session_dir/turn_metrics.tsv" | cut -f4)" "none" "effort 빈 값 → none"
  eq "$(sed -n 3p "$session_dir/turn_metrics.tsv" | cut -f10)" "timeout" "status=timeout"
  eq "$(sed -n 3p "$session_dir/turn_metrics.tsv" | awk -F'\t' '{print NF}')" "12" "12열 파일에 이어 쓴 행도 12열"
  eq "$(sed -n 3p "$session_dir/turn_metrics.tsv" | cut -f11)" "unknown" "model 인자 없음 → 11열 unknown"

  # 11열(토큰 열 없는) 옛 헤더 파일에는 11열 행을 이어 쓴다
  session_dir="$TMP/sess11"; mkdir -p "$session_dir"
  printf '# turn\treview_type\ttool\teffort\tprompt_bytes\ttarget_bytes\tstart_epoch\tend_epoch\twall_seconds\tstatus\tmodel\n' > "$session_dir/turn_metrics.tsv"
  append_turn_metric 2 spec-plan-review codex high 1 1 100 160 ok m 500
  eq "$(sed -n 2p "$session_dir/turn_metrics.tsv" | awk -F'\t' '{print NF}')" "11" "11열 옛 헤더 파일의 새 행은 11열"

  # 선택·결과 열 (spec D10): 새 파일에 열을 주면 24열, 옛 헤더 파일은 그 형식대로 이어 쓴다
  session_dir="$TMP/sess24"; mkdir -p "$session_dir"
  append_turn_metric 2 diff-review codex high 1 1 100 160 ok m 500 claude "rules[1] (tier full)" tool-default full 120 4 code sig1 no-objection 0 2 1
  eq "$(head -1 "$session_dir/turn_metrics.tsv" | awk -F'\t' '{print NF}')" "24" "D10 새 파일 헤더 24열"
  case "$(head -1 "$session_dir/turn_metrics.tsv")" in *$'\t'banned_n) pass "D10 헤더 끝 열 이름 banned_n";; *) fail "D10 헤더 끝 열 이름";; esac
  eq "$(sed -n 2p "$session_dir/turn_metrics.tsv")" "$(printf '2\tdiff-review\tcodex\thigh\t1\t1\t100\t160\t60\tok\tm\t500\tclaude\trules[1] (tier full)\ttool-default\tfull\t120\t4\tcode\tsig1\tno-objection\t0\t2\t1')" "D10 행 값(작업 AI·근거·tier·diff 크기·content·서명·verdict·남은 이의·메모·금지 범주)"
  append_turn_metric 3 diff-review codex high 1 1 100 160 ok m 500
  eq "$(sed -n 3p "$session_dir/turn_metrics.tsv" | awk -F'\t' '{print NF}')" "24" "D10 24열 파일에 열 인자 없이 이어 쓴 행도 24열"
  eq "$(sed -n 3p "$session_dir/turn_metrics.tsv" | cut -f13)" "-" "D10 빠진 열은 -"
  session_dir="$TMP/sess12x"; mkdir -p "$session_dir"
  printf '# turn\treview_type\ttool\teffort\tprompt_bytes\ttarget_bytes\tstart_epoch\tend_epoch\twall_seconds\tstatus\tmodel\ttokens\n' > "$session_dir/turn_metrics.tsv"
  append_turn_metric 2 diff-review codex high 1 1 100 160 ok m 500 claude b b full 1 1 code s fail - - -
  eq "$(sed -n 2p "$session_dir/turn_metrics.tsv" | awk -F'\t' '{print NF}')" "12" "D10 12열 옛 헤더 파일에는 열 인자를 줘도 12열"

  # review_cost_line: 세션 폴더 이름의 시각, 턴 파일 수, 실행 행 합, 미확인 표시
  session_dir="$TMP/20261120_100000_cost"; mkdir -p "$session_dir/turns"
  : > "$session_dir/turns/001_author.md"; : > "$session_dir/turns/002_reviewer.md"; : > "$session_dir/turns/003_author.md"
  append_turn_metric 2 spec-plan-review codex high 1 1 100 160 fail m -
  append_turn_metric 2 spec-plan-review codex high 1 1 200 320 ok m 1500
  cl="$(review_cost_line "$session_dir" 1500)"
  case "$cl" in "리뷰 비용: 누적 3턴 · 세션 경과 "*) pass "비용 줄: 누적 턴 수는 턴 파일 수(재시도 행 무관)";; *) fail "비용 줄 머리 (실제=[$cl])";; esac
  case "$cl" in *"세션 경과 - "*) fail "비용 줄: 폴더 이름 시각으로 경과 시간 계산 (실제=[$cl])";; *) pass "비용 줄: 폴더 이름 시각으로 경과 시간 계산";; esac
  case "$cl" in *"리뷰 도구 3m · 토큰 이번 턴 1500 / 누적 1500 (일부 미확인) (리뷰 도구만)") pass "비용 줄: 시간은 모든 실행 합, 토큰 - 행이 있으면 일부 미확인";; *) fail "비용 줄 합계 (실제=[$cl])";; esac
  session_dir="$TMP/sess-notime"; mkdir -p "$session_dir/turns"
  append_turn_metric 2 spec-plan-review codex high 1 1 100 130 ok m 700
  eq "$(review_cost_line "$session_dir" 700)" "리뷰 비용: 누적 0턴 · 세션 경과 - · 리뷰 도구 30s · 토큰 이번 턴 700 / 누적 700 (리뷰 도구만)" "비용 줄: 시각 없는 폴더 이름 → 경과 -, 전부 확인된 토큰은 표시 없음"

  # fail-open: 쓰기 불가 디렉토리에서도 return 0
  session_dir="$TMP/ro"; mkdir -p "$session_dir"; chmod 555 "$session_dir"
  append_turn_metric 2 spec-plan-review codex high 1 1 1 2 ok
  chk $? "fail-open: 쓰기 불가에도 return 0"
  chmod 755 "$session_dir"

  # 서브셸 내부 FAIL 을 부모로 전파 — 이 exit 이 없으면 assertion 실패가 false-green 이 된다
  exit "$FAIL"
) || fail "단위 파트 실패 (서브셸 rc 전파)"

echo "=== 통합: mock adapter 3경로 ==="
# 선택 함수가 읽는 환경 변수를 호출 환경에서 물려받지 않는다. 값이 필요한 케이스는 그 실행에만 붙인다.
unset RD_MODELS_CONFIG TOOL_MODEL TOOL_EFFORT EFFORT_SOURCE
MOCK_HOME="$TMP/home"; mkdir -p "$MOCK_HOME/.codex"
cp "${script_dir}/fixtures/models_cache.sample.json" "$MOCK_HOME/.codex/models_cache.json"
# 최소 세션 픽스처 (test_review_wait.sh 의 write_session 패턴 축약)
mk_full_session() { # $1=디렉토리
  mkdir -p "$1/turns"
  cat > "$1/SESSION.md" <<'EOF'
# Review Session

## Session ID
metrics-test

## Review Type
spec-plan-review

## Review Target
REQUEST.md

## Review Goal
계측 테스트

## Status
awaiting-reviewer

## Current Owner
Reviewer

## Turn Limit
20 total turns in `turns/*.md`

## Branch Context
- fr-branch: null
- worktree-path: null
- short-title: metrics-test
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

run_with_mock_adapter() { # $1=session $2=mock-adapter-body — rc 를 echo 하고 출력은 $TMP/last_{out,err}.txt 에 캡처
  local sess="$1" body="$2" fake_dir rc=0
  if [[ -n "${MOCK_SCRIPT_DIR:-}" ]]; then
    # 그 위치(임시 프로젝트의 rd-workflow/scripts)에 실행기를 둔다 — project_root 가 그 프로젝트가 된다. 종결 판정에 쓰는 awk 도 함께 둔다.
    fake_dir="$MOCK_SCRIPT_DIR"; mkdir -p "$fake_dir/hooks" && cp "${script_dir}/hooks/_open_issues.awk" "$fake_dir/hooks/" || return 1
  else
    fake_dir="$(mktemp -d)" || { echo "test_review_metrics.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  fi
  [[ -n "$fake_dir" && -d "$fake_dir" ]] || { echo "test_review_metrics.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  # run_review_turn.sh 는 script_dir 기준으로 adapter_<tool>.sh 를 찾으므로
  # 스크립트 사본 + mock adapter 를 한 디렉토리에 구성한다.
  cp "${script_dir}/run_review_turn.sh" "${script_dir}/review_common.sh" "${script_dir}/model_select.sh" "$fake_dir/"
  # MOCK_TOOL=claude 면 Claude 어댑터 분기로 돈다(기본 codex). self-review 게이트는 off 로 통과시킨다.
  local mtool="${MOCK_TOOL:-codex}"
  printf '#!/usr/bin/env bash\n%s\n' "$body" > "$fake_dir/adapter_${mtool}.sh"
  chmod +x "$fake_dir/adapter_${mtool}.sh"
  # models.json 의 review.codex.effort 를 심어 EFFORT_VALUE 가 채워지게 한다 — 일반 실패 경로의 effort 복구
  # 안내(`[effort] … default 로 두면`)가 실제로 트리거되는지 검증하려면 필요하다. MOCK_MODELS 로 바꿀 수 있다.
  # mock adapter 는 TOOL_EFFORT 를 읽지 않으므로 기존 ok/fail/timeout 케이스에는 영향 없다.
  if [[ "$mtool" == "claude" ]]; then
    printf '{"default_priority":["claude"],"tools":{"claude":{"bin":"bash","self_review_policy":"off"}},"_comment":"metrics test"}' > "$fake_dir/tools.json"
  else
    printf '{"default_priority":["codex"],"tools":{"codex":{"bin":"bash"}},"_comment":"metrics test"}' > "$fake_dir/tools.json"
  fi
  local mm='{"review":{"codex":{"effort":"high"}}}'
  printf '%s' "${MOCK_MODELS:-$mm}" > "$fake_dir/models.json"
  # MOCK_PATH_PREPEND: 시간 원천 실패 주입 등 명령 shim 디렉토리 (미설정이면 무영향)
  # HOME·CODEX_HOME 은 고정 캐시 표본을 둔 임시 홈이다 — 실제 ~/.codex 를 읽지 않는다.
  HOME="$MOCK_HOME" CODEX_HOME="$MOCK_HOME/.codex" \
  REVIEW_TOOLS_CONFIG="$fake_dir/tools.json" RD_MODELS_CONFIG="$fake_dir/models.json" PATH="${MOCK_PATH_PREPEND:+$MOCK_PATH_PREPEND:}$PATH" \
    bash "$fake_dir/run_review_turn.sh" "$sess" \
    >"$TMP/last_out.txt" 2>"$TMP/last_err.txt" || rc=$?
  [[ -n "${MOCK_SCRIPT_DIR:-}" ]] || rm -rf "$fake_dir"
  printf '%s' "$rc"
}

# 경로 1: ok — mock 이 턴 파일 생성 + SESSION 을 완료 상태로 갱신 후 exit 0
S1="$TMP/it_ok"; mk_full_session "$S1"
OK_BODY='
tf="${SESSION_PATH}/turns/002_reviewer.md"
printf "# Turn 002 — Reviewer\n이의 없음\n" > "$tf"
sed -i.bak -e "s/^awaiting-reviewer$/awaiting-author/" -e "s/^Reviewer$/Author/" "${SESSION_PATH}/SESSION.md" && rm -f "${SESSION_PATH}/SESSION.md.bak"
exit 0'
rc="$(run_with_mock_adapter "$S1" "$OK_BODY")"
eq "$rc" "0" "통합 ok: 턴 성공"
eq "$(sed -n 2p "$S1/turn_metrics.tsv" | cut -f10)" "ok" "통합 ok: status=ok 기록"
eq "$(sed -n 2p "$S1/turn_metrics.tsv" | cut -f2)" "spec-plan-review" "통합 ok: review_type 기록"
grep -q '^turn time: [0-9][0-9]*s$' "$TMP/last_out.txt"; chk $? "가시성 ok: stdout turn time"
grep -q 'turn time: [0-9][0-9]*s (status: ok)' "$TMP/last_err.txt"; chk $? "가시성 ok: stderr turn time (status: ok)"
! grep -q '리뷰 세션 폴더 안에 git 저장소' "$TMP/last_err.txt"; chk $? "중첩 git: .git 없으면 경고 없음"

# RR1: 실행 기록 — 성공한 리뷰어 턴이 reviewer_runs.tsv 에 정확히 한 줄 남는다 (seal 대조의 근거)
RR_FILE="$S1/reviewer_runs.tsv"
RR_ROWS="$(grep -vc '^#' "$RR_FILE" 2>/dev/null || true)"
eq "${RR_ROWS:-0}" "1" "RR1: reviewer_runs.tsv 데이터 줄 1"
RR_LINE="$(grep -v '^#' "$RR_FILE" 2>/dev/null | head -n 1)"
eq "$(printf '%s' "$RR_LINE" | cut -f1)" "002" "RR1: 턴 번호"
eq "$(printf '%s' "$RR_LINE" | cut -f2)" "codex" "RR1: tool"
eq "$(printf '%s' "$RR_LINE" | cut -f3)" "reviewer" "RR1: mode"
eq "$(printf '%s' "$RR_LINE" | cut -f5)" "$(git hash-object "$S1/turns/002_reviewer.md")" "RR1: turn-blob 불일치 검사"
case "$(printf '%s' "$RR_LINE" | cut -f6)" in ok|unresolved|unknown) pass "RR1: open-issues 값";; *) fail "RR1: open-issues 값 ($(printf '%s' "$RR_LINE" | cut -f6))";; esac

# D10: 통합 실행이 남기는 선택·결과 열 — 작업 AI·근거·tier·서명·verdict
unset RD_AGENT
eq "$(sed -n 2p "$S1/turn_metrics.tsv" | awk -F'\t' '{print NF}')" "24" "D10 통합: 새 세션의 턴 행은 24열"
eq "$(sed -n 2p "$S1/turn_metrics.tsv" | cut -f13,16 | tr '\t' ' ')" "claude full" "D10 통합: author_tool·tier"
eq "$(sed -n 2p "$S1/turn_metrics.tsv" | cut -f21)" "objection" "D10 통합: awaiting-author 로 넘긴 턴의 verdict"
eq "$(sed -n 2p "$S1/turn_metrics.tsv" | cut -f20)" "$(printf '%s' "$(sed -n 2p "$S1/reviewer_runs.tsv" | cut -f8)")" "D10 통합: turn_metrics 의 target_sig 와 reviewer_runs 의 target-sig 가 같음"
eq "$(sed -n 2p "$S1/reviewer_runs.tsv" | cut -f9)" "objection" "D10 통합: reviewer_runs 의 verdict 열"

# 경로 1g: ok + 세션 안 중첩 git (경고만, 턴 결과 불변)
S1g="$TMP/it_ok_git"; mk_full_session "$S1g"
rc="$(run_with_mock_adapter "$S1g" "mkdir -p \"\${SESSION_PATH}/evidence/repro\" && git init -q \"\${SESSION_PATH}/evidence/repro\" && : > \"\${SESSION_PATH}/.git\"
$OK_BODY")"
eq "$rc" "0" "중첩 git: 턴 결과 불변(rc 0)"
grep -q '리뷰 세션 폴더 안에 git 저장소' "$TMP/last_err.txt"; chk $? "중첩 git: 경고 출력"
# 하네스의 project_root 는 사본 디렉터리(`$TMP` 와 같은 부모 아래 mktemp) 기준 `../..` 라 $TMP 가 그 안에 듭니다.
# 표시용 세션 경로는 project_root 를 뗀 상대 경로입니다.
D1g="${S1g#"$(cd "$(dirname "$TMP")/.." && pwd)"/}"
grep -Fqx -- "    - ${D1g}/evidence/repro" "$TMP/last_err.txt"; chk $? "중첩 git: 경로 표시"
grep -Fqx -- "    - ${D1g}" "$TMP/last_err.txt"; chk $? "중첩 git: 세션 루트 경로"
grep -q '^status: awaiting-author$' "$TMP/last_out.txt"; chk $? "중첩 git: SESSION 상태 불변"

# 경로 2: fail — mock exit 1
S2="$TMP/it_fail"; mk_full_session "$S2"
rc="$(run_with_mock_adapter "$S2" 'exit 1')"
eq "$rc" "1" "통합 fail: 부모 exit 1 유지"
eq "$(sed -n 2p "$S2/turn_metrics.tsv" | cut -f10)" "fail" "통합 fail: status=fail 기록"
grep -q 'turn time: [0-9][0-9]*s (status: fail)' "$TMP/last_err.txt"; chk $? "가시성 fail: stderr turn time"

# 경로 3: timeout — mock exit 124
S3="$TMP/it_timeout"; mk_full_session "$S3"
rc="$(run_with_mock_adapter "$S3" 'exit 124')"
eq "$rc" "124" "통합 timeout: 부모가 124 를 그대로 보존 (review-turn-timeout-too-short Task 6)"
eq "$(sed -n 2p "$S3/turn_metrics.tsv" | cut -f10)" "timeout" "통합 timeout: status=timeout 기록"
grep -q 'turn time: [0-9][0-9]*s (status: timeout)' "$TMP/last_err.txt"; chk $? "가시성 timeout: stderr turn time"
! grep -q '오염' "$TMP/last_err.txt"; chk $? "통합 timeout: '오염' 단정이 부모 메시지에 없음 (Task 6 회귀 방지)"

# 경로 4: adapter 성공 + 출력 무효 — mock rc=0 인데 SESSION 미갱신 (턴 파일만 생성)
# → 부모는 완료 판정/validate 에서 비0 종료, metric 은 ok. 유효 표본 판정이 부모 rc 를
#   병용해야 하는 이유의 증거 케이스 (spec §4.1·§6.3).
S4="$TMP/it_invalid"; mk_full_session "$S4"
INVALID_BODY='
tf="${SESSION_PATH}/turns/002_reviewer.md"
printf "# Turn 002 — Reviewer\n" > "$tf"
exit 0'
rc="$(run_with_mock_adapter "$S4" "$INVALID_BODY")"
[ "$rc" -ne 0 ]; chk $? "통합 invalid-output: 부모 비0 종료"
eq "$(sed -n 2p "$S4/turn_metrics.tsv" | cut -f10)" "ok" "통합 invalid-output: metric 은 ok (어댑터 rc 의미)"
grep -q 'turn time: [0-9][0-9]*s (status: ok)' "$TMP/last_err.txt"; chk $? "가시성 invalid-output: validate 실패로 부모가 죽어도 stderr 표시는 남음 (spec §4.4)"

# 경로 5: fail-open E2E — turn_metrics.tsv 자리에 디렉토리를 만들어 쓰기를 확정 실패시켜도
# 유효 mock 턴은 부모 rc=0 (권한·실행 사용자와 무관한 확정적 실패 방식)
S5="$TMP/it_failopen"; mk_full_session "$S5"
mkdir "$S5/turn_metrics.tsv"
OK_BODY5='
tf="${SESSION_PATH}/turns/002_reviewer.md"
printf "# Turn 002 — Reviewer\n이의 없음\n" > "$tf"
sed -i.bak -e "s/^awaiting-reviewer$/awaiting-author/" -e "s/^Reviewer$/Author/" "${SESSION_PATH}/SESSION.md" && rm -f "${SESSION_PATH}/SESSION.md.bak"
exit 0'
rc="$(run_with_mock_adapter "$S5" "$OK_BODY5")"
eq "$rc" "0" "fail-open E2E: 계측 쓰기 확정 실패에도 턴 성공"
grep -q '기록 실패' "$TMP/last_err.txt"; chk $? "fail-open E2E: 기록 실패가 stderr 경고로 표시됨 (무음 아님)"

# 경로 6: 시간 원천 실패 — date +%s 만 실패시키는 shim 을 PATH 에 주입해도
# 유효 mock 턴은 부모 rc=0 (fail-open 이 시간 수집 단계까지 확장)
S6="$TMP/it_datefail"; mk_full_session "$S6"
DATE_SHIM="$(mktemp -d)" || { echo "test_review_metrics.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$DATE_SHIM" && -d "$DATE_SHIM" ]] || { echo "test_review_metrics.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
cat > "$DATE_SHIM/date" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "+%s" ]; then exit 1; fi
exec /bin/date "$@"
EOF
chmod +x "$DATE_SHIM/date"
OK_BODY6='
tf="${SESSION_PATH}/turns/002_reviewer.md"
printf "# Turn 002 — Reviewer\n이의 없음\n" > "$tf"
sed -i.bak -e "s/^awaiting-reviewer$/awaiting-author/" -e "s/^Reviewer$/Author/" "${SESSION_PATH}/SESSION.md" && rm -f "${SESSION_PATH}/SESSION.md.bak"
exit 0'
MOCK_PATH_PREPEND="$DATE_SHIM"
rc="$(MOCK_PATH_PREPEND="$DATE_SHIM" run_with_mock_adapter "$S6" "$OK_BODY6")"
eq "$rc" "0" "시간 원천 실패: 유효 턴은 부모 rc=0 (어댑터 실행·턴 진행 비차단)"
grep -q '시간 원천 실패' "$TMP/last_err.txt"; chk $? "시간 원천 실패: stderr 경고 표시"
grep -q '^turn time: unavailable$' "$TMP/last_out.txt"; chk $? "시간 원천 실패: stdout turn time unavailable"
[ ! -f "$S6/turn_metrics.tsv" ]; chk $? "시간 원천 실패: 잘못된 레코드를 남기지 않음"
rm -rf "$DATE_SHIM"; unset MOCK_PATH_PREPEND

# 비소비: turn_metrics.tsv 존재 세션에서 후속 턴 정상 (ok 세션 재사용 — Status 되돌림)
# 교대 계약(compute_next_turn — 같은 역할 연속 턴 거부) 준수를 위해 author 턴 003 을 끼운다.
printf '# Turn 003 — Author\n재검토 요청\n' > "$S1/turns/003_author.md"
sed -i.bak -e "s/^awaiting-author$/awaiting-reviewer/" -e "s/^Author$/Reviewer/" "$S1/SESSION.md" && rm -f "$S1/SESSION.md.bak"
OK_BODY2='
tf="${SESSION_PATH}/turns/004_reviewer.md"
printf "# Turn 004 — Reviewer\n이의 없음\n" > "$tf"
sed -i.bak -e "s/^awaiting-reviewer$/awaiting-author/" -e "s/^Reviewer$/Author/" "${SESSION_PATH}/SESSION.md" && rm -f "${SESSION_PATH}/SESSION.md.bak"
exit 0'
rc="$(run_with_mock_adapter "$S1" "$OK_BODY2")"
eq "$rc" "0" "비소비: 계측 파일 존재 세션에서 다음 턴 정상"
eq "$(wc -l < "$S1/turn_metrics.tsv" | tr -d ' ')" "3" "append-only: 세션 2턴 = 헤더+레코드 2"

echo "=== 관측: 실제 모델·effort (spec D8·D9) ==="
# 가짜 어댑터가 이번 실행의 안정 로그를 남기고, 부모가 그 로그에서 관측한 값을 종료 줄과 TSV 11열에 남기는지 본다.
# obs_tail: stderr 종료 줄에서 `turn time: <초> ` 뒤 부분 — `(status: …) / 실제 모델: … / 실제 effort: …`
obs_tail() { sed -n 's/^turn time: [^ ]* //p' "$TMP/last_err.txt" | head -n 1; }
obs_line() { printf '(status: %s) / 실제 모델: %s / 실제 effort: %s' "$1" "$2" "$3"; }
# 실제 어댑터처럼 도구 종료를 확인한 뒤 발행했다는 상태 파일을 함께 남긴다(관측은 이 표지가 있을 때만 로그를 읽는다).
PUB_BODY='printf "log_preserved: yes\nwriter_group: verified\n" > "${SESSION_PATH}/.review_wait_status"'
CODEX_HEAD_BODY='printf "OpenAI Codex v0.169.0\n--------\nmodel: gpt-6.2-sol\nreasoning effort: medium\n--------\nuser\n" > "${SESSION_PATH}/.codex_output.log"'"
$PUB_BODY"
TURN_OK_BODY='
tf="${SESSION_PATH}/turns/002_reviewer.md"
printf "# Turn 002 — Reviewer\n이의 없음\n" > "$tf"
sed -i.bak -e "s/^awaiting-reviewer$/awaiting-author/" -e "s/^Reviewer$/Author/" "${SESSION_PATH}/SESSION.md" && rm -f "${SESSION_PATH}/SESSION.md.bak"
exit 0'

# Claude 표본 — 실측 거부 로그(fixtures/claude_unrecognized_model.stream.log)에서 만든다.
CL_FIX="${script_dir}/fixtures/claude_unrecognized_model.stream.log"
CL_HOOK="$(sed -n 1p "$CL_FIX")"
CL_INIT_OK="$(sed -n 2p "$CL_FIX" | jq -c '.model = "claude-opus-5-5"')"
CL_RESULT_OK="$(sed -n 5p "$CL_FIX" | jq -c '.is_error = false')"
{ printf 'stderr before init\n%s\n%s\n%s\n{"type":"res\n' "$CL_HOOK" "$CL_INIT_OK" "$CL_RESULT_OK"; } > "$TMP/cl_ok.log"
{ printf 'stderr before init\n%s\n%s\n' "$CL_HOOK" "$CL_INIT_OK"; } > "$TMP/cl_noresult.log"
{ printf '%s\n%s\n' "$CL_HOOK" "$(sed -n 2p "$CL_FIX" | jq -c 'del(.model) | .effort = "high"')"; } > "$TMP/cl_nomodel.log"
printf '%s\n' "$CL_HOOK" > "$TMP/cl_hookonly.log"
cl_copy() { printf 'cat "%s" > "${SESSION_PATH}/.claude_output.log"\n%s' "$1" "$PUB_BODY"; }

# Codex 표본 — 머리말만, 머리말 + 복합 오류(effort·model 후보)
printf 'OpenAI Codex v0.169.0\n--------\nmodel: gpt-6.2-sol\nreasoning effort: medium\n--------\nuser\n' > "$TMP/cx_head.log"
{ cat "$TMP/cx_head.log"; printf 'ERROR: model not found\nERROR: reasoning_effort unknown variant\n'; } > "$TMP/cx_both.log"
# 로그 파싱 변형(O2·O2c·O2d·O2e·O2g·O3)은 아래 「원인·세션 판정 함수」 절에서 observe_actual(review_common.sh)을 직접 부른다.
# 여기서는 실행기가 관측값을 종료 줄·TSV 에 잇는 경로만 실행기 실행으로 본다.

# O1: Codex 머리말 → 종료 줄·TSV 11열
sess="$TMP/o1"; mk_full_session "$sess"
rc="$(run_with_mock_adapter "$sess" "$CODEX_HEAD_BODY
$TURN_OK_BODY")"
eq "$(obs_tail)" "$(obs_line ok gpt-6.2-sol medium)" "O1: Codex 머리말의 실제 모델·effort"
eq "$(sed -n 2p "$sess/turn_metrics.tsv" | cut -f11)" "gpt-6.2-sol" "O1: TSV 11열 model"
eq "$(sed -n 2p "$sess/turn_metrics.tsv" | cut -f4)" "high" "O1: TSV 4열은 요청 effort"

# O1t: 토큰·비용 줄·범위 밖 줄 — Codex 푸터의 토큰을 TSV 12열과 비용 줄에 잇고, 앞 턴의 범위 밖 줄도 모아 낸다
sess="$TMP/o1t"; mk_full_session "$sess"
printf '범위 밖: a.sh:3 — 앞 턴 항목 — 드문 환경\n' > "$sess/turns/000_reviewer.md"
rc="$(run_with_mock_adapter "$sess" "$CODEX_HEAD_BODY
printf 'tokens used\n12,345\n' >> \"\${SESSION_PATH}/.codex_output.log\"
$TURN_OK_BODY")"
eq "$(sed -n 2p "$sess/turn_metrics.tsv" | cut -f12)" "12345" "O1t: TSV 12열 토큰(쉼표 제거)"
grep -q '^리뷰 비용: 누적 3턴 · .* · 토큰 이번 턴 12345 / 누적 12345 (리뷰 도구만)$' "$TMP/last_err.txt"; chk $? "O1t: 비용 줄"
grep -q '^  턴 000: 범위 밖: a.sh:3 — 앞 턴 항목 — 드문 환경$' "$TMP/last_err.txt"; chk $? "O1t: 앞 턴의 범위 밖 줄을 모아 출력"
# O1u: 로그 확인 표지(상태 파일)가 없으면 토큰을 읽지 않는다
sess="$TMP/o1u"; mk_full_session "$sess"
rc="$(run_with_mock_adapter "$sess" "printf 'tokens used\n999\n' > \"\${SESSION_PATH}/.codex_output.log\"
$TURN_OK_BODY")"
eq "$(sed -n 2p "$sess/turn_metrics.tsv" | cut -f12)" "-" "O1u: 확인 표지 없는 로그의 토큰은 -"

# O2b: 모델 거부 Claude 로그(실측 표본 그대로) — init 의 거부 모델을 쓰지 않는다
sess="$TMP/o2b"; mk_full_session "$sess"
rc="$(MOCK_TOOL=claude run_with_mock_adapter "$sess" "$(cl_copy "$CL_FIX")
exit 1")"
eq "$(obs_tail)" "$(obs_line fail unknown 미확인)" "O2b: 모델 거부 → 실제 모델 unknown"
eq "$(sed -n 2p "$sess/turn_metrics.tsv" | cut -f11)" "unknown" "O2b: TSV 11열 unknown"
# O4b·O4c·O6: 10열 헤더+행이 있는 세션에서 머리말 + 모델 오류 줄을 쓴 뒤 시간 초과.
# 시간 초과는 분류하지 않으므로 남은 머리말 값을 쓰고, 설정 복구 안내를 내지 않는다.
sess="$TMP/o4c"; mk_full_session "$sess"
OLD_HDR="$(printf '# turn\treview_type\ttool\teffort\tprompt_bytes\ttarget_bytes\tstart_epoch\tend_epoch\twall_seconds\tstatus')"
printf '%s\n%s\n' "$OLD_HDR" "$(printf '0\tspec-plan-review\tcodex\thigh\t1\t1\t1\t2\t1\tok')" > "$sess/turn_metrics.tsv"
rc="$(run_with_mock_adapter "$sess" "$CODEX_HEAD_BODY
printf 'ERROR: model not found\n' >> \"\${SESSION_PATH}/.codex_output.log\"
exit 124")"
eq "$rc" "124" "O4c: 부모가 124 를 보존"
eq "$(obs_tail)" "$(obs_line timeout gpt-6.2-sol medium)" "O4b/O4c: 시간 초과 — 머리말 값, 분류하지 않음"
! grep -qF '[모델]' "$TMP/last_err.txt"; chk $? "O4c: 모델 복구 안내 없음"
grep -q '리뷰 턴 대기가 종료되었습니다' "$TMP/last_err.txt"; chk $? "O4c: 기존 대기 종료 안내 유지"
eq "$(head -n 1 "$sess/turn_metrics.tsv")" "$OLD_HDR" "O6: 10열 헤더는 그대로"
eq "$(tail -n 1 "$sess/turn_metrics.tsv" | awk -F'\t' '{print NF}')" "10" "O6: 10열 헤더 세션의 새 행은 10열"
eq "$(tail -n 1 "$sess/turn_metrics.tsv" | cut -f10)" "timeout" "O6: cut -f10 이 status"

# O4d: 같은 로그 + 신호 종료(143) — 분류하지 않음
sess="$TMP/o4d"; mk_full_session "$sess"
rc="$(run_with_mock_adapter "$sess" "$CODEX_HEAD_BODY
printf 'ERROR: model not found\n' >> \"\${SESSION_PATH}/.codex_output.log\"
kill -TERM \$\$; sleep 5")"
eq "$rc" "143" "O4d: 부모가 143 을 보존"
eq "$(obs_tail)" "$(obs_line fail gpt-6.2-sol medium)" "O4d: 신호 종료 — 머리말 값, 분류하지 않음"
! grep -qF '[모델]' "$TMP/last_err.txt"; chk $? "O4d: 설정 복구 안내 없음"

# O5: 사전 정리 실패(STALE_UNCLEARED=1) — 이번 실행이 머리말을 새로 써도 관측하지 않는다.
# 요청값(models.json 의 sol·high)이 있어도 관측 실패를 요청값으로 채우지 않는다(O3).
sess="$TMP/o5"; mk_full_session "$sess"
mkdir -p "$sess/.review_wait_status"
rc="$(export MOCK_MODELS='{"review":{"codex":{"model":"sol","effort":"high"}}}'; run_with_mock_adapter "$sess" "$CODEX_HEAD_BODY
$TURN_OK_BODY")"
grep -q '모델 요청: sol→gpt-6.2-sol' "$TMP/last_err.txt"; chk $? "O5: fixture 유효 — 요청 모델이 gpt-6.2-sol 로 해석됨"
eq "$(obs_tail)" "$(obs_line ok unknown unknown)" "O5/O3: STALE_UNCLEARED=1 → 요청값 대신 unknown"

echo "=== 회귀: 부모 종료 코드 분류 (review-turn-timeout-too-short Task 6) ==="
# ---------------------------------------------------------------------------
# 신호 종료: 부모는 종료 코드를 보존하고, metric 은 coarse tri-state 의 fail 로 남는다.
# 두 층을 분리한 결정(REQUEST AC 10 / 10-1)을 회귀에서 지킨다.
# 기존 헬퍼 사용: mk_full_session <dir> / run_with_mock_adapter <session> <mock-adapter-body>
#   run_with_mock_adapter 는 rc 를 stdout 으로 돌려주고 출력을 $TMP/last_{out,err}.txt 에 남긴다.
# ---------------------------------------------------------------------------
sess="$TMP/sig"; mk_full_session "$sess"
rc="$(run_with_mock_adapter "$sess" 'kill -TERM $$; sleep 5')"
if [ "$rc" = "143" ]; then
  pass "신호 종료: 부모가 143 을 보존"
else
  fail "신호 종료: 기대 rc=143 — 실제 $rc"
fi
st="$(tail -n 1 "$sess/turn_metrics.tsv" 2>/dev/null | cut -f10)"
if [ "$st" = "fail" ]; then
  pass "신호 종료: metric status=fail 유지 (스키마 불변)"
else
  fail "신호 종료: 기대 status=fail — 실제 '$st'"
fi
! grep -q '오염' "$TMP/last_err.txt"; chk $? "신호 종료: '오염' 단정이 부모 메시지에 없음 (Task 6 회귀 방지)"
# 이 fixture 는 **재개 가능** 상태다(턴 파일 미생성 + Owner=Reviewer/awaiting-reviewer).
grep -q '재실행하면 그대로 이어집니다' "$TMP/last_err.txt"; chk $? "신호 종료(재개 가능): 조건 확인 후 재실행 안내"
grep -q '다른 파일은 검사하지 않았습니다' "$TMP/last_err.txt"; chk $? "신호 종료: 부모가 확인한 범위를 밝힘"

# ---------------------------------------------------------------------------
# 신호 종료 — 재개 가능 판정 (final diff review Important 4)
# 신호는 리뷰 도구가 턴 파일·SESSION 을 쓰기 전·도중·직후 어느 때나 도착한다.
# 부모는 아무 파일도 다시 읽지 않은 채 모든 신호에 "재실행하면 이어집니다" 를 출력했다.
#   (1) 완성 턴: 같은 명령은 즉시 거부된다 (Owner 가 이미 Author)
#   (2) 부분 산출물: 안전한 재개가 증명되지 않았다 (턴 파일만 존재)
# ---------------------------------------------------------------------------
sess="$TMP/sig_complete"; mk_full_session "$sess"
SIG_COMPLETE_BODY='
tf="${SESSION_PATH}/turns/002_reviewer.md"
printf "# Turn 002 — Reviewer\n이의 없음\n" > "$tf"
sed -i.bak -e "s/^awaiting-reviewer$/awaiting-author/" -e "s/^Reviewer$/Author/" "${SESSION_PATH}/SESSION.md" && rm -f "${SESSION_PATH}/SESSION.md.bak"
kill -TERM $$
sleep 5'
rc="$(run_with_mock_adapter "$sess" "$SIG_COMPLETE_BODY")"
[ "$rc" = "143" ] && pass "신호 종료(완성 턴): 부모가 143 을 보존" || fail "신호 종료(완성 턴): 기대 143 — 실제 $rc"
! grep -q '재실행하면 그대로 이어집니다' "$TMP/last_err.txt"; chk $? "신호 종료(완성 턴): 거짓 재개 안내 없음"
grep -q '재개 가능 조건을 만족하지 않습니다' "$TMP/last_err.txt"; chk $? "신호 종료(완성 턴): 실제 상태와 수동 확인 필요성 보고"

sess="$TMP/sig_partial"; mk_full_session "$sess"
SIG_PARTIAL_BODY='
tf="${SESSION_PATH}/turns/002_reviewer.md"
printf "# Turn 002 — Reviewer\n작성 중\n" > "$tf"
kill -TERM $$
sleep 5'
rc="$(run_with_mock_adapter "$sess" "$SIG_PARTIAL_BODY")"
[ "$rc" = "143" ] && pass "신호 종료(부분 산출물): 부모가 143 을 보존" || fail "신호 종료(부분 산출물): 기대 143 — 실제 $rc"
! grep -q '재실행하면 그대로 이어집니다' "$TMP/last_err.txt"; chk $? "신호 종료(부분 산출물): 거짓 재개 안내 없음"
grep -q '재개 가능 조건을 만족하지 않습니다' "$TMP/last_err.txt"; chk $? "신호 종료(부분 산출물): 실제 상태 보고"

# 타임아웃 rc=124 + status=timeout 재확인은 위 "경로 3" 에서 이미 검증한다
# (동일 mock·동일 두 단정의 중복 방지 — 절대 규칙 「테스트 시간 비용」).

sess="$TMP/other"; mk_full_session "$sess"
rc="$(run_with_mock_adapter "$sess" 'exit 7')"
[ "$rc" = "1" ] && pass "일반 실패: 부모가 1 로 매핑" || fail "일반 실패: 기대 1 — 실제 $rc"
grep -q '\[effort\] .*default 로 두면' "$TMP/last_err.txt"; chk $? "일반 실패: effort 복구 안내 보존 (기타 non-zero 경로 약화 금지)"
! grep -q '제거' "$TMP/last_err.txt"; chk $? "일반 실패: 영구 변경(제거) 지시 없음"
grep -q '^세션: (나)' "$TMP/last_err.txt"; chk $? "일반 실패: 상태 파일 없음 → 세션 (나)"

# ---------------------------------------------------------------------------
# 일반 실패 진단 통합 (원인·세션 분리). mock 어댑터가 로그·상태 파일을 만든 뒤 exit 1.
# 판정 경계는 함수 층이 보고, 여기서는 처방·세션 표시가 부모 출력에 연결되는지만 본다.
# ---------------------------------------------------------------------------
mk_log_body() { # $1=로그 끝 오류 줄 $2=상태 파일 발행 여부(1|0) — 본문 + 빈 줄 + 오류 줄 + 푸터
  local body='printf "본문 한 줄\n\n%s\ntokens used\n1,234\n" "'"$1"'" > "${SESSION_PATH}/.codex_output.log"'
  [ "${2:-1}" = "1" ] && body="$body"$'\n''printf "done\nwriter_group: verified\n" > "${SESSION_PATH}/.review_wait_status"'
  printf '%s\nexit 1' "$body"
}
CAP_LINE='ERROR: Selected model is at capacity. Please try a different model.'
NOEFF_VARIANT_LINE="error: unknown variant 'foo' in config"

# T1: 용량 부족 + 상태 파일 + 정상 세션
sess="$TMP/t1"; mk_full_session "$sess"
rc="$(run_with_mock_adapter "$sess" "$(mk_log_body "$CAP_LINE" 1)")"
eq "$rc" "1" "T1: 부모 종료 1"
grep -q '^어댑터 실행 실패: codex\.$' "$TMP/last_err.txt"; chk $? "T1: 첫 줄 실패 도구 표시"
grep -q '원인(로그 끝 오류 줄 기준):.*용량' "$TMP/last_err.txt"; chk $? "T1: 용량 원인 라벨"
grep -q '재시도' "$TMP/last_err.txt"; chk $? "T1: 재시도 처방"
! grep -qF '[effort]' "$TMP/last_err.txt"; chk $? "T1: effort 복구 안내 부재"
! grep -q '오염되었을 수 있으므로' "$TMP/last_err.txt"; chk $? "T1: 오염 문구 부재"
! grep -q '제거' "$TMP/last_err.txt"; chk $? "T1: 영구 변경(제거) 지시 부재"
grep -q '^세션: (가)' "$TMP/last_err.txt"; chk $? "T1: 세션 (가)"
# T4a·T10(capacity) 는 T1 과 같은 mock 입력이라 같은 stderr 를 쓴다 — 같은 실행을 되풀이하지 않는다.
cp "$TMP/last_err.txt" "$TMP/cap_err.txt"

# T3: effort 전달 + effort 키 없는 unknown variant
sess="$TMP/t3"; mk_full_session "$sess"
rc="$(run_with_mock_adapter "$sess" "$(mk_log_body "$NOEFF_VARIANT_LINE" 1)")"
eq "$rc" "1" "T3: 부모 종료 1"
grep -q '원인 불명' "$TMP/last_err.txt"; chk $? "T3: 원인 불명 표시"
! grep -q 'effort 거부' "$TMP/last_err.txt"; chk $? "T3: effort 거부 확정 문구 부재"
grep -q '\[effort\] .*default 로 두면' "$TMP/last_err.txt" && grep -q 'review.codex.effort 를 고치거나' "$TMP/last_err.txt"; chk $? "T3: 포괄 안내(default 로 두기 + 값 출처) 존재"
! grep -q '제거' "$TMP/last_err.txt"; chk $? "T3: 영구 변경(제거) 지시 부재"

# T4: 끝 블록 안의 구분 불가 인용 두 변형
grep -q '원인(로그 끝 오류 줄 기준)' "$TMP/cap_err.txt"; chk $? "T4(capacity 인용): 출처 표시 라벨"
! grep -qF '[effort]' "$TMP/cap_err.txt"; chk $? "T4(capacity 인용): 설정 변경 처방 부재"
! grep -q '제거' "$TMP/cap_err.txt"; chk $? "T4(capacity 인용): 영구 변경(제거) 지시 부재"
sess="$TMP/t4b"; mk_full_session "$sess"
rc="$(run_with_mock_adapter "$sess" "$(mk_log_body "error: invalid value for '-c model_reasoning_effort': unknown variant 'x'" 1)")"
grep -q '원인(로그 끝 오류 줄 기준)' "$TMP/last_err.txt"; chk $? "T4(effort 인용): 출처 표시 라벨"
! grep -q '제거' "$TMP/last_err.txt"; chk $? "T4(effort 인용): 영구 변경(제거) 지시 부재"

# T6: 상태 파일 없음 + 턴 파일 일부 존재
sess="$TMP/t6"; mk_full_session "$sess"
rc="$(run_with_mock_adapter "$sess" 'printf "작성 중\n" > "${SESSION_PATH}/turns/002_reviewer.md"
exit 1')"
eq "$rc" "1" "T6: 부모 종료 1"
grep -q '^세션: (나)' "$TMP/last_err.txt"; chk $? "T6: 세션 (나)"
grep -q '턴 파일: 존재' "$TMP/last_err.txt"; chk $? "T6: 관측 줄에 턴 파일 존재"
! grep -q '재실행하면 이어집니다' "$TMP/last_err.txt"; chk $? "T6: 재실행 보장 문구 부재"

# T7: 로그 부재 + 상태 파일 + 세션 불변
sess="$TMP/t7"; mk_full_session "$sess"
rc="$(run_with_mock_adapter "$sess" 'printf "done\nwriter_group: verified\n" > "${SESSION_PATH}/.review_wait_status"
exit 1')"
grep -q '원인 불명' "$TMP/last_err.txt"; chk $? "T7: 원인 불명"
grep -q '\[effort\] .*default 로 두면' "$TMP/last_err.txt"; chk $? "T7: 포괄 안내 존재"
grep -q '^세션: (가)' "$TMP/last_err.txt"; chk $? "T7: 세션 (가)"
! grep -q '제거' "$TMP/last_err.txt"; chk $? "T7: 영구 변경(제거) 지시 부재"

# T8: 이전 턴의 stale 로그·상태 파일 → 부모 사전 정리
sess="$TMP/t8"; mk_full_session "$sess"
printf '본문\n\n%s\ntokens used\n9\n' "$CAP_LINE" > "$sess/.codex_output.log"
printf 'done\nwriter_group: verified\n' > "$sess/.review_wait_status"
rc="$(run_with_mock_adapter "$sess" 'exit 1')"
eq "$rc" "1" "T8: 부모 종료 1"
grep -q '원인 불명' "$TMP/last_err.txt"; chk $? "T8: 이전 capacity 로그를 읽지 않고 원인 불명"
! grep -q '용량' "$TMP/last_err.txt"; chk $? "T8: 이전 원인 미표시"
grep -q '^세션: (나)' "$TMP/last_err.txt"; chk $? "T8: 이전 상태 파일을 증거로 쓰지 않고 (나)"

# T8b: 이전 턴 stale 이 있어도 이번 실행이 새로 발행하면 정상 진단 (사전 정리가 없으면 stale 표시로 진단이 후퇴한다)
sess="$TMP/t8b"; mk_full_session "$sess"
printf '본문\n\n%s\ntokens used\n9\n' "$CAP_LINE" > "$sess/.codex_output.log"
printf 'old\n' > "$sess/.review_wait_status"
rc="$(run_with_mock_adapter "$sess" "$(mk_log_body 'ERROR: rate limit exceeded, retry later' 1)")"
eq "$rc" "1" "T8b: 부모 종료 1"
grep -q '원인(로그 끝 오류 줄 기준):.*rate limit' "$TMP/last_err.txt"; chk $? "T8b: 이번 실행의 로그를 원인으로 읽음"
! grep -q '용량' "$TMP/last_err.txt"; chk $? "T8b: 이전 턴 원인 미표시"
grep -q '^세션: (가)' "$TMP/last_err.txt"; chk $? "T8b: 이번 실행이 발행한 상태 파일로 (가)"

# T9: stale 삭제 불가(로그 경로가 디렉터리) + 새 유효 상태 파일 + 정상 세션
sess="$TMP/t9"; mk_full_session "$sess"
mkdir -p "$sess/.codex_output.log"
rc="$(run_with_mock_adapter "$sess" 'printf "done\nwriter_group: verified\n" > "${SESSION_PATH}/.review_wait_status"
exit 1')"
eq "$rc" "1" "T9: 부모 종료 1"
grep -q '원인 불명' "$TMP/last_err.txt"; chk $? "T9: 원인 불명"
grep -q '^세션: (나)' "$TMP/last_err.txt"; chk $? "T9: 삭제 불가 표시 시 writer 종료 미확인 (나)"

# T11: 어댑터가 종료를 증명하지 못하고(unverified) 발행 + 세션 불변 → (나), 재실행 보장 문구 부재
sess="$TMP/t11"; mk_full_session "$sess"
rc="$(run_with_mock_adapter "$sess" 'printf "done\nwriter_group: unverified\n" > "${SESSION_PATH}/.review_wait_status"
exit 1')"
eq "$rc" "1" "T11: 부모 종료 1"
grep -q '^세션: (나)' "$TMP/last_err.txt"; chk $? "T11: unverified 발행은 종료 미확인 → 세션 (나)"
! grep -q '재실행하면 이어집니다' "$TMP/last_err.txt"; chk $? "T11: 재실행 보장 문구 부재"
grep -q 'writer 종료: 미확인' "$TMP/last_err.txt"; chk $? "T11: 관측 줄에 writer 종료 미확인"

SPEND_LINE_T10='ERROR: You hit your spend cap set by the owner of your workspace. Ask an owner to increase your spend cap to continue.'
# T10: 4원인 처방 연결
t10_check() { # $1=이름 $2=오류 줄 $3=처방 문구 $4=(선택) 이미 얻은 stderr 파일 — 있으면 실행을 건너뜀
  local err="$TMP/last_err.txt"
  if [[ -n "${4:-}" ]]; then
    err="$4"
  else
    sess="$TMP/t10_$1"; mk_full_session "$sess"
    run_with_mock_adapter "$sess" "$(mk_log_body "$2" 1)" >/dev/null
  fi
  grep -q "$3" "$err"; chk $? "T10($1): 처방 '$3'"
  ! grep -qF '[effort]' "$err"; chk $? "T10($1): effort 안내 부재"
  ! grep -q '제거' "$err"; chk $? "T10($1): 영구 변경(제거) 지시 부재"
}
t10_check capacity "$CAP_LINE" '재시도' "$TMP/cap_err.txt"
t10_check rate 'ERROR: rate limit exceeded, too many requests' '재시도'
t10_check auth 'ERROR: unauthorized: not logged in' '로그인'
t10_check model 'ERROR: model not found: gpt-x' '프로젝트는 모델을 넘기지 않았습니다'
t10_check spendcap "$SPEND_LINE_T10" '소유자'
! grep -q '잠시 뒤' "$TMP/last_err.txt"; chk $? "T10(spendcap): 잠시 뒤 재시도 권고 없음"
t10_check usagelimit 'ERROR: You’ve hit your usage limit. Try again later.' '재설정'
! grep -q '잠시 뒤' "$TMP/last_err.txt"; chk $? "T10(usagelimit): 잠시 뒤 재시도 권고 없음"

# 한도 오류: 처방이 재실행을 직접 말하지 않고 세션 판정 줄이 정한다
sess="$TMP/spend_manual"; mk_full_session "$sess"
run_with_mock_adapter "$sess" "$(mk_log_body "$SPEND_LINE_T10" 0)" >/dev/null
grep -q '^세션: (나)' "$TMP/last_err.txt"; chk $? "한도(나): 세션 (나) 판정"
! grep -q '재실행하면 이어집니다' "$TMP/last_err.txt"; chk $? "한도(나): 무조건 재실행 지시 없음"

# ---------------------------------------------------------------------------
# 137(SIGKILL) — cleanup 을 보장하지 못하는 신호
# 어댑터가 cleanup(= 리뷰 도구 process group 종료)을 보장하는 것은 명시적으로 트랩한
# HUP(129)·INT(130)·TERM(143) 뿐이다. SIGKILL 은 트랩 불가이므로 **어댑터만 죽고 자손은
# 계속 실행·수정할 수 있다.** 그런데도 세션 상태(턴 파일 부재 + Owner=Reviewer/
# awaiting-reviewer)는 그대로 참이므로, 상태만 보고 "재실행하면 이어집니다" 를 내면 두
# agent 가 같은 세션·워크스페이스를 동시에 건드린다.
#
# fixture 는 **실제 SIGKILL + 생존 자손**이어야 한다. `exit 137` 만 하는 mock 은 이 경로를
# 고정하지 못한다(자손이 없고 신호도 실제가 아니다). 그래서 자손을 하나 띄운 뒤 자기 자신을
# SIGKILL 하고, 그 자손이 실제로 살아남았는지까지 확인한다 — 살아남지 않았다면 이 케이스는
# 아무것도 증명하지 못하므로 FAIL 로 처리한다.
# 세션은 **재개 가능 상태**로 둔다: 게이트가 세션 상태가 아니라 신호 코드로 판정한다는 것이
# 이 케이스의 요점이다.
# ---------------------------------------------------------------------------
sess="$TMP/kill"; mk_full_session "$sess"
KILL_BODY='
child_pid_file="${SESSION_PATH}/.mock_child_pid"
# 자체 process group 으로 띄워 어댑터가 죽어도 함께 죽지 않게 한다 (현실의 codex 배치).
set -m
( sleep 30 ) &
child=$!
set +m
printf "%s" "$child" > "$child_pid_file"
kill -KILL $$
sleep 30'
rc="$(run_with_mock_adapter "$sess" "$KILL_BODY")"
[ "$rc" = "137" ] && pass "137(SIGKILL): 부모가 137 을 보존" || fail "137(SIGKILL): 기대 137 — 실제 $rc"
! grep -q '오염' "$TMP/last_err.txt"; chk $? "137(SIGKILL): '오염' 단정이 부모 메시지에 없음 (Minor 1)"

# fixture 유효성: 자손이 실제로 살아남았는가 (살아남지 않으면 이 경로를 검증하지 못한다)
kill_child="$( { cat "$sess/.mock_child_pid" 2>/dev/null || true; } | tr -d ' ' )"
if [ -n "$kill_child" ] && kill -0 "$kill_child" 2>/dev/null; then
  pass "137(SIGKILL): fixture 유효 — 어댑터 사후에도 자손 생존"
else
  fail "137(SIGKILL): fixture 무효 — 자손이 살아남지 않아 잔존 프로세스 경로를 검증할 수 없음"
fi

# 핵심 단정: 재개 안내를 내지 않고, 잔존 process group 가능성과 확인 전 재실행 금지를 밝힌다
! grep -q '재실행하면 그대로 이어집니다' "$TMP/last_err.txt"
chk $? "137(SIGKILL): 재개 안내 없음 (cleanup 미보장 신호)"
grep -q '잔존 프로세스 경고' "$TMP/last_err.txt"
chk $? "137(SIGKILL): 잔존 process group 가능성을 밝힘"
grep -q '확인하기 전에 재실행하지 마십시오' "$TMP/last_err.txt"
chk $? "137(SIGKILL): 프로세스 종료 확인 전 재실행 금지 안내"

# 자손 정리 — 소유가 확인된 pid 만 종료한다
[ -n "$kill_child" ] && kill -9 "$kill_child" 2>/dev/null || true

echo "=== 원인·세션 판정 함수 ==="
(
  set +e
  source "${script_dir}/review_common.sh"
  set -euo pipefail
  D="$TMP/fn"; mkdir -p "$D"
  # 실측 로그 끝 블록 형태: 본문 + 빈 줄 + ERROR 줄 + tokens used + 숫자 줄
  mk_codex_log() { # $1=파일 $2=끝 오류 줄 [$3=앞쪽 본문에 넣을 줄]
    { printf 'exec\n'; [ -n "${3:-}" ] && printf '%s\n' "$3"; printf 'some model output\ncodex\nwork done\n\n%s\ntokens used\n12,345\n' "$2"; } > "$1"
  }
  cls() { classify_adapter_failure_cause "$1" "$2"; }

  mk_codex_log "$D/effort.log" "error: invalid value for '-c model_reasoning_effort': unknown variant 'x'"
  eq "$(cls "$D/effort.log" codex)" "confirmed effort" "F-effort: effort 키+거부 문구 → confirmed effort"
  mk_codex_log "$D/variant.log" "error: unknown variant 'foo' in config"
  eq "$(cls "$D/variant.log" codex)" "unknown " "F-variant: effort 키 없는 unknown variant → unknown"
  mk_codex_log "$D/cap.log" "ERROR: Selected model is at capacity. Please try a different model."
  eq "$(cls "$D/cap.log" codex)" "confirmed capacity" "F-capacity"
  mk_codex_log "$D/rate.log" "ERROR: Rate limit exceeded, retry later"
  eq "$(cls "$D/rate.log" codex)" "confirmed ratelimit" "F-rate"
  mk_codex_log "$D/auth.log" "ERROR: Not logged in. Please run login"
  eq "$(cls "$D/auth.log" codex)" "confirmed auth" "F-auth"
  mk_codex_log "$D/model.log" "ERROR: model not found: gpt-xyz"
  eq "$(cls "$D/model.log" codex)" "confirmed model" "F-model"
  SPEND_LINE='ERROR: You hit your spend cap set by the owner of your workspace. Ask an owner to increase your spend cap to continue.'
  mk_codex_log "$D/spend.log" "$SPEND_LINE"
  eq "$(cls "$D/spend.log" codex)" "confirmed spendcap" "F-spendcap: 실제 사례 문구"
  # 재현 원형: 푸터 없음, 같은 ERROR 줄 두 번, 곡선 아포스트로피
  { printf 'warning: Model metadata for `gpt-x` not found.\n'; printf 'ERROR: You’ve hit your usage limit. Try again later.\nERROR: You’ve hit your usage limit. Try again later.\n'; } > "$D/usage-raw.log"
  eq "$(cls "$D/usage-raw.log" codex)" "confirmed usagelimit" "F-usagelimit: 재현 원형(푸터 없음)"
  { printf 'body\n\n'; printf 'ERROR: Selected model is at capacity.\nERROR: Rate limit exceeded\ntokens used\n5\n'; } > "$D/multi.log"
  eq "$(cls "$D/multi.log" codex)" "candidates capacity,ratelimit" "F-multi: 끝 블록의 두 원인 → candidates 병기"
  mk_codex_log "$D/qmid.log" "ERROR: something unrelated failed" "ERROR: Selected model is at capacity. (본문 인용)"
  # 앞쪽 인용은 블록 밖: 끝 블록에 다른 내용만 있고, 그 앞에 비-ERROR 줄이 끼어 있어야 한다
  eq "$(cls "$D/qmid.log" codex)" "unknown " "F-quote-mid: 블록 밖 앞쪽 capacity 인용은 세지 않음"
  mk_codex_log "$D/qblk-cap.log" "ERROR: Selected model is at capacity."
  eq "$(cls "$D/qblk-cap.log" codex)" "confirmed capacity" "F-quote-block(capacity): 형식상 구분 불가 → confirmed capacity"
  mk_codex_log "$D/qblk-eff.log" "ERROR: invalid value for model_reasoning_effort: unknown variant 'q'"
  eq "$(cls "$D/qblk-eff.log" codex)" "confirmed effort" "F-quote-block(effort): 형식상 구분 불가 → confirmed effort"

  { printf '{"type":"assistant","message":"ERROR: model is at capacity"}\n'; printf '{"type":"result","is_error":true,"result":"API Error: rate limit reached"}\n'; } > "$D/claude.log"
  if command -v jq >/dev/null 2>&1; then
    eq "$(cls "$D/claude.log" claude)" "confirmed ratelimit" "F-claude: 어시스턴트 본문 줄 무시, result 오류 줄만"
    { printf '{"type":"assistant","message":"spend cap 문구 인용"}\n'; printf '{"type":"result","is_error":true,"result":"You'"'"'ve hit your limit · resets 3pm (Asia/Seoul)"}\n'; } > "$D/claude-limit.log"
    eq "$(cls "$D/claude-limit.log" claude)" "confirmed usagelimit" "F-claude-limit: result 줄만, 본문 spend cap 무시"
  else
    pass "F-claude: jq 없음 — 건너뜀"
  fi
  NOJQ="$TMP/nojq-bin"; mkdir -p "$NOJQ"
  for t in tail awk grep cat; do ln -sf "$(command -v $t)" "$NOJQ/$t"; done
  # errexit+pipefail 을 실제로 켠 새 bash 에서 호출한다 (명령 치환 안에서는 errexit 가 꺼져 jq 실패 흡수를 검증하지 못한다)
  nojq_out="$(PATH="$NOJQ" "$BASH" -c 'set -euo pipefail; source "$1"; classify_adapter_failure_cause "$2" claude' _ "${script_dir}/review_common.sh" "$D/claude.log")"; nojq_rc=$?
  eq "$nojq_out|$nojq_rc" "unknown |0" "F-nojq: jq 부재에도 unknown·rc 0 (부모 생존)"

  eq "$(cls "$D/none.log" codex)" "unknown " "F-absent: 로그 부재 → unknown"
  ln -sf "$D/cap.log" "$D/link.log"
  eq "$(cls "$D/link.log" codex)" "unknown " "F-symlink: symlink 로그 → unknown"
  eq "$(cls "" codex)" "unknown " "F-stale: STALE_UNCLEARED 빈 경로 → unknown"

  # O2f: 관측 jq 가 부분 출력을 낸 뒤 실패 → 부분 출력을 버리고 unknown/unknown, rc 0
  mkdir -p "$D/o2f" "$D/fakejq"
  printf '{"type":"system","subtype":"init","model":"claude-opus-5-5"}\n' > "$D/o2f/.claude_output.log"
  printf 'log_preserved: yes\nwriter_group: verified\n' > "$D/o2f/.review_wait_status"
  printf '#!/usr/bin/env bash\nprintf "claude-opus-5-5\\t\\n"\nexit 5\n' > "$D/fakejq/jq"
  chmod +x "$D/fakejq/jq"
  o2f_out="$(PATH="$D/fakejq:$PATH" "$BASH" -c 'set -euo pipefail; source "$1"; observe_actual claude "$2" -' _ "${script_dir}/review_common.sh" "$D/o2f")"; o2f_rc=$?
  eq "$o2f_out|$o2f_rc" "$(printf 'unknown\tunknown|0')" "O2f: 관측 jq 실패 → 부분 출력 버리고 unknown/unknown, rc 0"

  # O2·O2c·O2d·O2e·O2g·O3: observe_actual 의 로그 파싱. 실행기와 같게 일반 실패(fail)일 때만 그 로그의
  # classify_adapter_failure_cause 출력을 넘기고, 성공·시간 초과는 `-` 를 넘긴다.
  source "${script_dir}/review_common.sh"
  obs() { # obs <codex|claude> <로그 원본|""> <fail|-> [상태 파일 내용] → "<model>\t<effort>"
    local d c="-"
    d="$(mktemp -d "$D/obs.XXXXXX")" || { echo "test_review_metrics.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, D='$D')" >&2; return 1; }
    if [ -n "$2" ]; then cp "$2" "$d/.$1_output.log"; fi
    printf '%s\n' "${4-log_preserved: yes
writer_group: verified}" > "$d/.review_wait_status"
    if [ "$3" = fail ]; then c="$(cls "$d/.$1_output.log" "$1")"; fi
    observe_actual "$1" "$d" "$c"
  }
  TABC="$(printf '\t')"
  eq "$(obs claude "$TMP/cl_ok.log" -)"         "claude-opus-5-5${TABC}미확인" "O2: Claude init 의 모델(JSON 아닌 줄·hook 줄 뒤), effort 근거 없음 → 미확인"
  eq "$(obs claude "$TMP/cl_noresult.log" -)"   "claude-opus-5-5${TABC}미확인" "O2c: 시간 초과도 남은 init 값을 씀"
  eq "$(obs codex "$TMP/cx_both.log" fail)"     "unknown${TABC}medium"         "O2d: candidates effort,model → 실제 모델 unknown"
  eq "$(obs claude "$TMP/cl_nomodel.log" -)"    "unknown${TABC}high"           "O2e: 빈 모델 → unknown, effort high"
  eq "$(obs claude "$TMP/cl_hookonly.log" fail)" "unknown${TABC}unknown"       "O2g: init 없음 → unknown / unknown"
  eq "$(obs codex "" fail)"                     "unknown${TABC}unknown"        "O3: 로그 없음 → unknown"
  # O8: Claude 토큰 — 마지막 result 이벤트의 usage 네 값 합. result 가 없으면 -.
  d8="$(mktemp -d "$D/tok.XXXXXX")" || { echo "test_review_metrics.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, D='$D')" >&2; exit 1; }
  printf 'log_preserved: yes\nwriter_group: verified\n' > "$d8/.review_wait_status"
  { cat "$TMP/cl_noresult.log"; printf '%s\n' '{"type":"result","usage":{"input_tokens":10,"cache_creation_input_tokens":200,"cache_read_input_tokens":3000,"output_tokens":45}}'; } > "$d8/.claude_output.log"
  eq "$(observe_turn_tokens claude "$d8")" "3255" "O8: Claude result usage 합"
  cp "$TMP/cl_noresult.log" "$d8/.claude_output.log"
  eq "$(observe_turn_tokens claude "$d8")" "-" "O8: result 없음 → -"
  # O7: 어댑터가 도구 종료를 확인하고 발행했다는 표지가 없으면 같은 이름의 로그가 있어도 읽지 않는다.
  eq "$(obs codex "$TMP/cx_head.log" - "writer_group: verified")" "unknown${TABC}unknown" "O7: 상태 파일에 log_preserved: yes 없음 → 로그를 읽지 않음"
  eq "$(obs claude "$TMP/cl_ok.log" - "log_preserved: yes
writer_group: unverified")" "unknown${TABC}unknown" "O7: writer_group 이 verified 가 아님 → 로그를 읽지 않음"
  # O7c: 최종 상태 블록은 스냅샷의 writer_group 을 물려받지 않는다. 스냅샷에 verified 가 있어도
  # 이번 판정이 unverified 면 발행 파일에는 unverified 한 줄만 남고 관측하지 않는다.
  o7c="$(mktemp -d "$D/o7c.XXXXXX")" || { echo "test_review_metrics.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, D='$D')" >&2; exit 1; }
  cp "$TMP/cx_head.log" "$o7c/.codex_output.log"
  o7c_out="$("$BASH" -c 'source "$1"; source "$2"; set +eu; cd "$3"
    RW_STATUS_STREAM_PATH=stream RW_LOG_STABLE=.codex_output.log
    printf "%s\n" "$RW_SNAP_DELIM" "log_path: tmp.log" "writer_group: verified" > stream
    RW_GROUP_STATE=unverified rw_render_final_block yes "" > .review_wait_status
    grep -c "^writer_group:" .review_wait_status; observe_actual codex . -' _ "${script_dir}/review_wait.sh" "${script_dir}/review_common.sh" "$o7c" 2>/dev/null)"
  eq "$o7c_out" "$(printf '1\nunknown\tunknown')" "O7c: 스냅샷의 writer_group: verified 를 물려받지 않음 → 한 줄, 관측하지 않음"

  # S-*: assess_session_safety
  mk_sess() { # $1=파일 $2=Owner $3=Status
    printf '# Review Session\n\n## Status\n%s\n\n## Current Owner\n%s\n\n## Turn Limit\n20\n' "$3" "$2" > "$1"
  }
  mk_sess "$D/s_ok.md" Reviewer awaiting-reviewer
  mk_sess "$D/s_own.md" Author awaiting-reviewer
  mk_sess "$D/s_sta.md" Reviewer awaiting-author
  # 종료 확인은 상태 파일의 `writer_group: verified` 줄이 있을 때만 인정한다(spec §6).
  printf 'log_preserved: yes\nwriter_group: verified\n' > "$D/wait_status"; ln -sf "$D/wait_status" "$D/wait_link"
  printf 'log_preserved: yes\nwriter_group: unverified\n' > "$D/wait_unverified"
  printf 'log_preserved: yes\noutcome: cli-failed\n' > "$D/wait_nomarker"
  : > "$D/turn_exists.md"
  s1() { assess_session_safety "$@" | head -n 1; }
  eq "$(s1 "$D/s_ok.md" "$D/nope.md" "$D/none_status")" "manual" "S-없음: 상태 파일 없음 → manual"
  eq "$(s1 "$D/s_ok.md" "$D/nope.md" "$D/wait_link")" "manual" "S-symlink: symlink 상태 파일 → manual"
  eq "$(s1 "$D/s_ok.md" "$D/turn_exists.md" "$D/wait_status")" "anomaly" "S-턴 파일 존재 → anomaly"
  eq "$(s1 "$D/s_own.md" "$D/nope.md" "$D/wait_status")" "anomaly" "S-Owner 만 불일치 → anomaly"
  eq "$(s1 "$D/s_sta.md" "$D/nope.md" "$D/wait_status")" "anomaly" "S-Status 만 불일치 → anomaly"
  eq "$(s1 "$D/s_ok.md" "$D/nope.md" "$D/wait_status")" "ok" "S-정상 → ok"
  eq "$(s1 "$D/s_ok.md" "$D/nope.md" "")" "manual" "S-빈 경로 → manual"
  eq "$(s1 "$D/s_ok.md" "$D/nope.md" "$D/wait_unverified")" "manual" "S-unverified: writer_group: unverified → manual"
  eq "$(s1 "$D/s_ok.md" "$D/nope.md" "$D/wait_nomarker")" "manual" "S-nomarker: writer_group 줄 없음(옛 형식) → manual"
  eq "$(s1 "$D/s_ok.md" "$D/nope.md" "$D/wait_status")" "ok" "S-verified: writer_group: verified + 턴 파일 부재 + 세션 정상 → ok"
  eq "$(assess_session_safety "$D/s_ok.md" "$D/nope.md" "$D/wait_status" | sed -n 2p)" "턴 파일: 부재, Current Owner='Reviewer', Status='awaiting-reviewer', writer 종료: 확인" "S-관측 줄 형식"
  exit "$FAIL"
) || fail "판정 함수 파트 실패 (서브셸 rc 전파)"

echo "=== D10: 종결 때 누적 파일 (reports/review-metrics) ==="
# 임시 프로젝트(rd-workflow/scripts + rd-workflow-workspace)에서 두 턴을 돌린다: 1턴은 지적 F1·F2, Author 응답 뒤 2턴이 이의 없음.
PJ="$TMP/pj"; mkdir -p "$PJ/rd-workflow/scripts" "$PJ/rd-workflow-workspace"
S7="$TMP/it_rep"; mk_full_session "$S7"
OBJ_BODY='
tf="${SESSION_PATH}/turns/002_reviewer.md"
printf "# Turn 002 — Reviewer\n\n## Findings\n- F1 첫 지적\n- F2 둘째 지적\n" > "$tf"
printf "# Review Checkpoint\n\n## Open Issues\n- F1 (턴 002) — 첫 지적 | 해소 조건: 고침 | 상태: 열림\n- F2 (턴 002) — 둘째 | 해소 조건: x | 상태: 열림\n\n## Suggested Next Owner\nAuthor\n" > "${SESSION_PATH}/CHECKPOINT.md"
sed -i.bak -e "s/^awaiting-reviewer$/awaiting-author/" -e "s/^Reviewer$/Author/" "${SESSION_PATH}/SESSION.md" && rm -f "${SESSION_PATH}/SESSION.md.bak"'
NOOBJ_BODY='
tf="${SESSION_PATH}/turns/004_reviewer.md"
printf "# Turn 004 — Reviewer\n\n## Findings\n- 없음\n\n메모: 참고 한 줄\n" > "$tf"
printf "# Review Checkpoint\n\n## Open Issues\n- 없음\n\n## Suggested Next Owner\nUser\n" > "${SESSION_PATH}/CHECKPOINT.md"
sed -i.bak -e "s/^awaiting-reviewer$/awaiting-user/" -e "s/^Reviewer$/User/" "${SESSION_PATH}/SESSION.md" && rm -f "${SESSION_PATH}/SESSION.md.bak"'
rc="$(MOCK_SCRIPT_DIR="$PJ/rd-workflow/scripts" run_with_mock_adapter "$S7" "$OBJ_BODY")"
eq "$rc" "0" "D10 누적: 1턴 성공"
[ ! -e "$PJ/rd-workflow-workspace/reports/review-metrics/it_rep.tsv" ]; chk $? "D10 누적: 이의가 남은 동안에는 누적 파일을 쓰지 않음"
printf '# Turn 003 — Author\n\n- F1 — 수용\n- F2 — 금지 범주(주석 문구). 응답 생략\n' > "$S7/turns/003_author.md"
rc="$(MOCK_SCRIPT_DIR="$PJ/rd-workflow/scripts" run_with_mock_adapter "$S7" "$NOOBJ_BODY")"
eq "$rc" "0" "D10 누적: 2턴 성공"
RPT="$PJ/rd-workflow-workspace/reports/review-metrics/it_rep.tsv"
[ -f "$RPT" ]; chk $? "D10 누적: 종결 때 reports/review-metrics/<세션 폴더 이름>.tsv 를 씀"
eq "$(awk -F'\t' '$1=="turn"{n++} END{print n+0}' "$RPT")" "2" "D10 누적: turn 행 2개"
eq "$(awk -F'\t' '$1=="finding" && $6=="F1"{print $2 " " $7}' "$RPT")" "002 수용" "D10 누적: F1 결말은 Author 응답 줄에서 읽음"
eq "$(awk -F'\t' '$1=="finding" && $6=="F2"{print $7}' "$RPT")" "금지 범주" "D10 누적: F2 결말 금지 범주"
eq "$(awk -F'\t' '$1=="turn" && $2=="004"{print $22 " " $23 " " $24 " " $25}' "$RPT")" "no-objection 0 1 1" "D10 누적: 종결 턴의 verdict·남은 이의·메모·앞 Author 턴의 금지 범주 응답 수"

[ "$FAIL" -eq 0 ] && echo "OK" || { echo "FAILED"; exit 1; }
