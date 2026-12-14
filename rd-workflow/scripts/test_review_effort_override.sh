#!/usr/bin/env bash
# test_review_effort_override.sh — reasoning effort override 판정·전달·즉시 실패·환경 격리 검증
# AC 1~9·13(개정: 자동 재시도 없음)·14b·23 (review-turn-latency-reduction)
# codex 실행 없이 판정 로직과 stub 어댑터만 검사한다.
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

FAIL=0
pass() { printf '  PASS  %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; FAIL=1; }
chk()  { if [ "$1" -eq 0 ]; then pass "$2"; else fail "$2"; fi; }
eq()   { # eq <실제> <기대> <라벨>
  if [ "$1" = "$2" ]; then pass "$3"; else fail "$3 (기대=[$2] 실제=[$1])"; fi
}

TMP="$(mktemp -d)" || { echo "test_review_effort_override.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMP" && -d "$TMP" ]] || { echo "test_review_effort_override.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

# 검사 대상이 읽는 환경 변수를 호출 환경에서 물려받지 않는다. 값이 필요한 케이스는 그 호출에만 붙인다.
# 물려받으면 effort 미전달 케이스가 상속값을 전달하고(TOOL_EFFORT), 격리 케이스가 다른
# 설정 파일·다른 턴 한도로 돈다(REVIEW_TOOLS_CONFIG·RD_MODELS_CONFIG·REVIEW_TURN_LIMIT).
unset TOOL_EFFORT REVIEW_TOOLS_CONFIG REVIEW_TURN_LIMIT
unset CODEX_HOME RD_MODELS_CONFIG RD_SESSION_MODEL RD_SESSION_EFFORT

finish() {
  echo
  if [ "$FAIL" -eq 0 ]; then
    echo "test_review_effort_override: ALL PASS"
    exit 0
  else
    echo "test_review_effort_override: FAILED"
    exit 1
  fi
}

# ============================================================
# 예시 복사 (spec D1·D12, REQUEST AC11) — 배포 트리의 models.json.example 을 그대로 복사해 쓰면
# 리뷰 턴이 그 값을 쓰는지 본다. 트리의 스크립트로 임시 프로젝트를 만들고 가짜 codex 로 실행한다.
#   기본: 이 파일이 든 트리.  RD_TEST_TREE=<트리 루트> RD_TEST_ONLY=example-copy: 그 트리에서 이 케이스만.
# ============================================================
example_copy_case() { # example_copy_case <트리 루트>
  local tree="$1" ex="$TMP/excopy" f
  rm -rf "$ex"
  mkdir -p "$ex/rd-workflow/scripts" "$ex/rd-workflow/config" "$ex/rd-workflow/docs/flows" \
           "$ex/rd-workflow/docs/prompts/review" "$ex/home/.codex" "$ex/bin" "$ex/args" "$ex/sess/turns"
  for f in run_review_turn.sh review_common.sh review_wait.sh adapter_codex.sh adapter_claude.sh model_select.sh; do
    if ! cp "$tree/rd-workflow/scripts/$f" "$ex/rd-workflow/scripts/$f" 2>/dev/null; then
      fail "example-copy: 트리에 rd-workflow/scripts/$f 가 없음 ($tree)"; return
    fi
  done
  if ! jq '.review.codex.effort = "high"' "$tree/rd-workflow/config/models.json.example" \
         > "$ex/rd-workflow/config/models.json" 2>/dev/null; then
    fail "example-copy: 트리의 rd-workflow/config/models.json.example 을 읽지 못함 ($tree)"; return
  fi
  printf '{"default_priority":["codex"]}\n' > "$ex/rd-workflow/config/review-tools.json"
  printf '기준\n' > "$ex/rd-workflow/docs/prompts/review/diff_review.md"
  printf '규칙\n' > "$ex/rd-workflow/docs/flows/FILE_BASED_REVIEW_PIPELINE.md"
  printf 'target\n' > "$ex/TARGET.md"
  cat > "$ex/sess/SESSION.md" <<'EOF'
# Review Session

## Status
awaiting-reviewer

## Current Owner
Reviewer

## Review Type
diff-review

## Review Target
TARGET.md

## Review Goal
goal

## Turn Limit
20

## Review Scope
- execution-path: other
EOF
  printf '# C\n\n## Open Issues\n- 없음\n' > "$ex/sess/CHECKPOINT.md"
  printf '# U\n\n## Question For User\n-\n' > "$ex/sess/USER_ACTION.md"
  printf '# T1\n' > "$ex/sess/turns/001_claude.md"
  cat > "$ex/bin/codex" <<'FKEOF'
#!/usr/bin/env bash
for a in "$@"; do printf '%s\n' "$a"; done > "$ARGDIR/args.codex"
cat > /dev/null
printf '# T\n' > "$EXPECTED_TURN_FILE"
sed -e 's/^awaiting-reviewer$/awaiting-author/' -e 's/^Reviewer$/Author/' \
  "$SESSION_PATH/SESSION.md" > "$SESSION_PATH/S.tmp"
mv "$SESSION_PATH/S.tmp" "$SESSION_PATH/SESSION.md"
FKEOF
  chmod +x "$ex/bin/codex"
  ( cd "$ex" && env -u RD_MODELS_CONFIG -u REVIEW_TOOLS_CONFIG -u CODEX_HOME -u TOOL_MODEL -u TOOL_EFFORT \
      HOME="$ex/home" ARGDIR="$ex/args" WAIT_TIMEOUT=20 PATH="$ex/bin:$PATH" \
      bash "$ex/rd-workflow/scripts/run_review_turn.sh" sess >"$ex/out" 2>"$ex/err" )
  grep -qF "effort 시도: high (source: tool-default · file:" "$ex/err" \
    && grep -qF "models.json#review.codex.effort)" "$ex/err"
  chk $? "example-copy 예시 복사본의 review.codex.effort=high → 실행 줄 tool-default · models.json#review.codex.effort"
  grep -qxF 'model_reasoning_effort="high"' "$ex/args/args.codex" 2>/dev/null
  chk $? "example-copy 가짜 codex 가 effort high 를 받음"
  # 예시의 review.codex.model(배포 고정값)이 허용값이라 버려지지 않고 -m 으로 넘어가는지 본다.
  local exm
  exm=$(jq -r '.review.codex.model' "$tree/rd-workflow/config/models.json.example")
  [ -n "$exm" ] && [ "$exm" != null ] \
    && [ "$(grep -A1 -xF -- '-m' "$ex/args/args.codex" 2>/dev/null | tail -n 1)" = "$exm" ]
  chk $? "example-copy 가짜 codex 가 예시의 review.codex.model($exm)을 -m 으로 받음"
}

# ============================================================
# 구현 subagent 칸 (model-select-to-config D8) — `model_select.sh show subagent`
# 자기 하네스를 함수 안에서 만든다: $TMP/sa 아래 사본 트리와 jq 를 뺀 PATH 폴더.
# ============================================================
subagent_cli_case() {
  local SAP="$TMP/sa" SAC SANOJQ d
  mkdir -p "$SAP/rd-workflow/scripts" "$SAP/rd-workflow/config"
  cp "${script_dir}/model_select.sh" "$SAP/rd-workflow/scripts/model_select.sh"
  SAC="$SAP/rd-workflow/config"
  SANOJQ="$TMP/sa-nojq"; mkdir -p "$SANOJQ"
  for d in /bin /usr/bin /usr/sbin /sbin; do [ -d "$d" ] && ln -s "$d"/* "$SANOJQ/" 2>/dev/null; done
  rm -f "$SANOJQ/jq"
  sa_cli() { ( cd "$SAP" && HOME="$TMP/sa-home" bash rd-workflow/scripts/model_select.sh show subagent "$@" ) >"$TMP/sa.out" 2>"$TMP/sa.err"; echo $?; }
  sa_out() { grep -qxF -- "$1" "$TMP/sa.out"; }
  sa_has() { grep -qF -- "$1" "$TMP/sa.out"; }
  sa_err() { grep -qF -- "$1" "$TMP/sa.err"; }
  sa_reset() { rm -f "$SAC/models.json" "$SAC/model-strategy.json"; }
  sa_models() { printf '%s' "$1" > "$SAC/models.json"; }
  sa_legacy() { printf '%s' "$1" > "$SAC/model-strategy.json"; }
  sa_quiet() { [ ! -s "$TMP/sa.err" ]; }

  # S1 파일 없음
  sa_reset; eq "$(sa_cli)" 0 "S1 rc 0"
  eq "$(cat "$TMP/sa.out")" "$(printf '%s\n' 'model=sonnet' 'effort=' "설정 파일: $SAC/models.json" \
    'subagent 모델: sonnet (기본값) · effort: 넘기지 않음 (미설정)')" "S1 stdout 네 줄 전문·순서"
  sa_quiet; chk $? "S1 stderr 비어 있음"
  eq "$(sa_cli extra)" 1 "S1 인자를 주면 rc 1"
  sa_err "사용법" && [ ! -s "$TMP/sa.out" ]; chk $? "S1 인자 → 사용법·stdout 비어 있음"

  # S2 별칭 모델·단계 effort
  sa_reset; sa_models '{"subagent":{"claude":{"model":"opus","effort":"high"}}}'; sa_cli >/dev/null
  sa_out "model=opus" && sa_out "effort=high" \
    && sa_out "subagent 모델: opus (models.json subagent.claude.model) · effort: high (models.json subagent.claude.effort)"; chk $? "S2 두 값·두 출처"
  sa_quiet; chk $? "S2 stderr 비어 있음"

  # S3 고정 이름·무효 값·숫자
  sa_reset; sa_models '{"subagent":{"claude":{"model":"claude-opus-5-5"}}}'; sa_cli >/dev/null
  sa_out "model=sonnet" && sa_err "고정 이름입니다" && sa_has "sonnet (기본값 — 경고 참조)"; chk $? "S3 고정 이름 → sonnet·「고정 이름입니다」"
  sa_models '{"subagent":{"claude":{"model":3}}}'; sa_cli >/dev/null
  sa_out "model=sonnet" && sa_err "값이 올바르지 않습니다: 3"; chk $? "S3 숫자 3 → sonnet·「올바르지 않습니다」"

  # S4 default
  sa_reset; sa_models '{"subagent":{"claude":{"model":"default"}}}'; sa_cli >/dev/null
  sa_out "model=" && sa_has "subagent 모델: 넘기지 않음 (default 지정"; chk $? "S4 default → model= 빈 값·표시"
  sa_quiet; chk $? "S4 stderr 비어 있음"

  # S5 옛 키(model-strategy.json subagent) — 적용하지 않고 옮기라고 경고 (AC3·AC6)
  sa_reset; sa_legacy '{"subagent":"haiku"}'; sa_cli >/dev/null
  sa_out "model=sonnet" && sa_out "subagent 모델: sonnet (기본값) · effort: 넘기지 않음 (미설정)"; chk $? "S5 옛 키 haiku 는 적용하지 않음 → sonnet"
  sa_err "model-strategy.json 의 subagent 는 읽지 않습니다" && sa_err "subagent.claude.model 으로 옮기십시오"; chk $? "S5 옮기라는 경고"
  sa_models '{"subagent":{"claude":{"model":"opus"}}}'; sa_cli >/dev/null
  sa_out "model=opus" && sa_err "model-strategy.json 의 subagent 는 읽지 않습니다"; chk $? "S5 새 칸을 적용해도 값이 남은 옛 키는 경고"

  # S6 models.json 손상·자기 절 비객체 → sonnet (F6: 다른 단계의 비객체 절은 영향 없음)
  sa_reset; sa_models '[]'; sa_cli >/dev/null
  sa_out "model=sonnet" && sa_out "effort=" && sa_err "를 읽지 못했습니다"; chk $? "S6 models.json [] → sonnet·effort 빈 값·경고"
  sa_has "effort: 넘기지 않음 (경고 참조)"; chk $? "S6 effort 표시 「경고 참조」"
  sa_models '{"subagent":"x"}'; sa_cli >/dev/null
  sa_out "model=sonnet" && sa_err "subagent 이 객체가 아닙니다"; chk $? "S6 subagent 비객체 → sonnet·경고"
  sa_models '{"session":"x","subagent":{"claude":{"model":"opus"}}}'; sa_cli >/dev/null
  sa_out "model=opus" && sa_quiet; chk $? "S6 다른 단계 절(session)이 비객체여도 subagent 칸은 그대로·경고 없음"

  # S7 effort 변환
  sa_reset; sa_models '{"subagent":{"claude":{"model":"opus","effort":"ultra"}}}'; sa_cli >/dev/null
  sa_out "effort=max" && sa_err "'ultra' 를 'max' 로 바꿉니다" && sa_has "ultra → max (models.json subagent.claude.effort)"; chk $? "S7 ultra → max(변환 경고)"
  sa_models '{"subagent":{"claude":{"model":"opus","effort":"default"}}}'; sa_cli >/dev/null
  sa_out "effort=" && sa_has "effort: 넘기지 않음 (default 지정"; chk $? "S7 default → 빈 값·표시"
  sa_models '{"subagent":{"claude":{"model":"opus","effort":"lowest"}}}'; sa_cli >/dev/null
  sa_out "effort=" && sa_out "model=opus" && sa_err "effort 값이 올바르지 않습니다: lowest" && sa_has "effort: 넘기지 않음 (경고 참조)"; chk $? "S7 lowest(지운 상대값) → effort 빈 값·model 유지·경고"

  # S8 설정 파일 경로 표시 (공백 경로·상대 경로는 체크아웃 루트 기준)
  mkdir -p "$TMP/sa other" "$SAP/cfg"
  printf '%s' '{"subagent":{"claude":{"model":"opus"}}}' > "$TMP/sa other/m.json"; printf '%s' '{"subagent":{"claude":{"model":"opus"}}}' > "$SAP/cfg/m.json"
  RD_MODELS_CONFIG="$TMP/sa other/m.json" sa_cli >/dev/null
  sa_out "설정 파일: $TMP/sa other/m.json" && sa_out "model=opus"; chk $? "S8 공백 절대 경로"
  RD_MODELS_CONFIG="cfg/m.json" sa_cli >/dev/null
  sa_out "설정 파일: $SAP/cfg/m.json" && sa_out "model=opus"; chk $? "S8 상대 경로 → 체크아웃 루트 기준 파일을 읽음"

  # S9 jq 없음 → 경고 후 sonnet·effort 미전달 (AC8)
  sa_reset; sa_models '{"subagent":{"claude":{"model":"opus","effort":"high"}}}'
  eq "$(PATH="$SANOJQ" sa_cli)" 0 "S9 jq 없음 rc 0"
  sa_out "model=sonnet" && sa_out "effort=" && sa_err "jq 가 없어"; chk $? "S9 jq 없음 → sonnet·effort 미전달·jq 경고"
}

case "${RD_TEST_ONLY:-}" in
  "") ;;
  example-copy)
    echo "=== 예시 복사 (example-copy) ==="
    example_copy_case "${RD_TEST_TREE:-$(cd "${script_dir}/../.." && pwd)}"
    finish ;;
  subagent)
    echo "=== 구현 subagent 칸 (subagent) ==="
    subagent_cli_case
    finish ;;
  *) echo "test_review_effort_override.sh: 알 수 없는 RD_TEST_ONLY 값: ${RD_TEST_ONLY}" >&2; exit 2 ;;
esac

# ============================================================
# 0) 선택 함수 (model_select.sh) — 계열 해석·값 판정·effort 변환·설정 읽기·조회·저장
#    HOME·CODEX_HOME 을 임시 경로로 바꾸고 고정 캐시 표본을 쓴다. 실제 ~/.codex 는 읽지 않는다.
# ============================================================
echo "=== 선택 함수 ==="

MS="${script_dir}/model_select.sh"
MS_SAMPLE="${script_dir}/fixtures/models_cache.sample.json"
MSH="$TMP/home"
mkdir -p "$MSH/.codex"
cp "$MS_SAMPLE" "$MSH/.codex/models_cache.json"
TAB="$(printf '\t')"

# ms <함수> <인자...> — HOME=$MSH 로 source 해 함수 하나를 부른다. stderr 는 $TMP/ms.err.
# 다른 홈이 필요하면 MS_HOME 을, Codex 홈은 호출 앞에 CODEX_HOME 을 붙인다.
ms() { ( export HOME="${MS_HOME:-$MSH}"; source "$MS"; "$@" ) 2>"$TMP/ms.err"; }
has_err() { grep -qF -- "$1" "$TMP/ms.err"; }

# --- U1·U2 계열 해석 (숨은 gpt-6.3-sol 이 표본에 있음) ---
eq "$(ms ms_codex_resolve_family sol)"   "gpt-6.2-sol"   "U1/U2 sol → gpt-6.2-sol (숨은 gpt-6.3-sol 제외)"
eq "$(ms ms_codex_resolve_family luna)"  "gpt-6-luna"    "U1 luna → gpt-6-luna (6 > 5.6)"
eq "$(ms ms_codex_resolve_family astra)" "gpt-6.2-astra" "U1 astra → gpt-6.2-astra"

# --- U3 버전은 정수 배열로 비교 (6.10 > 6.2) ---
mkdir -p "$TMP/h3/.codex"
jq '.models += [{"slug":"gpt-6.10-sol","visibility":"list","priority":50,
                 "supported_reasoning_levels":[{"effort":"low"}],"default_reasoning_level":"low"}]' \
  "$MS_SAMPLE" > "$TMP/h3/.codex/models_cache.json"
eq "$(MS_HOME="$TMP/h3" ms ms_codex_resolve_family sol)" "gpt-6.10-sol" "U3 gpt-6.10-sol 이 gpt-6.2-sol 보다 새 버전"

# --- U4 해석 실패 ---
out="$(ms ms_codex_resolve_family nosuch)"; rc=$?
eq "$out|$rc" "|1" "U4 없는 계열 → 빈 값·rc 1"
has_err "계열 'nosuch'"; chk $? "U4 없는 계열 경고 문구"
mkdir -p "$TMP/h4/.codex"
out="$(MS_HOME="$TMP/h4" ms ms_codex_resolve_family sol)"; rc=$?
eq "$out|$rc" "|1" "U4 캐시 없음 → 빈 값·rc 1"
has_err "$TMP/h4/.codex/models_cache.json"; chk $? "U4 캐시 없음 경고에 캐시 경로"
eq "$(ms ms_codex_resolve_family reserve)" "" "U4 버전 없는 gpt-reserve 는 계열 후보가 아님"

# --- U5 CODEX_HOME 하나로 캐시·config.toml·경고 경로를 정함 ---
mkdir -p "$TMP/h5home/.codex" "$TMP/h2"
cp "$MS_SAMPLE" "$TMP/h5home/.codex/models_cache.json"
printf 'model = "gpt-6.1-sol"\n' > "$TMP/h5home/.codex/config.toml"
printf '{"models":[{"slug":"gpt-9-sol","visibility":"list","priority":1,"supported_reasoning_levels":[{"effort":"high"}]}]}\n' \
  > "$TMP/h2/models_cache.json"
printf 'model = "gpt-9-sol"\n' > "$TMP/h2/config.toml"
eq "$(MS_HOME="$TMP/h5home" CODEX_HOME="$TMP/h2" ms ms_codex_resolve_family sol)" "gpt-9-sol" "U5 CODEX_HOME 의 캐시를 씀"
eq "$(MS_HOME="$TMP/h5home" CODEX_HOME="$TMP/h2" ms ms_codex_config_model)"     "gpt-9-sol" "U5 CODEX_HOME 의 config.toml 을 씀"
MS_HOME="$TMP/h5home" CODEX_HOME="$TMP/h2" ms ms_codex_resolve_family nosuch >/dev/null
has_err "$TMP/h2/"; chk $? "U5 경고 문구의 경로가 CODEX_HOME"

# --- U6 값 판정 ---
while IFS='|' read -r t k v want; do
  eq "$(ms ms_classify "$t" "$k" "$v")" "$want" "U6 classify $t $k [$v] → $want"
done <<'U6_TABLE'
codex|model|gpt-6.2-sol|pinned
codex|model|sol|family
claude|model|claude-opus-5-5|pinned
claude|model|opus|alias
codex|model|Sol|invalid
codex|effort|ultra|step
codex|effort|highest|invalid
claude|effort|lowest|invalid
claude|effort|default|default
codex|model||invalid
U6_TABLE

# --- U7 effort 변환 — 결과값과 경고 ---
u7() { # u7 <tool> <값> <지원 단계> <기대값> <경고 기대: 낮춤|없음> <이름>
  local out; out="$(ms ms_convert_effort "$1" "$2" "$3")"
  eq "$out" "$4" "$6"
  case "$5" in
    낮춤) has_err "'$2' 를 '$4' 로 바꿉니다"; chk $? "$6 — 낮춤 경고" ;;
    없음) ! has_err "⚠️"; chk $? "$6 — 경고 없음" ;;
  esac
}
u7 codex  ultra   "low medium high xhigh max"       max    낮춤 "U7 codex ultra → 바로 아래 max"
u7 codex  low     "medium high"                     medium 낮춤 "U7 codex low → 아래가 없으면 최저 지원 단계"
u7 codex  xhigh   ""                                xhigh  없음 "U7 codex 단계 + 모델 정보 없음 → 그대로"
u7 claude ultra   ""                                max    낮춤 "U7 claude ultra → max"
u7 claude high    ""                                high   없음 "U7 claude 지원 단계 → 그대로"

# --- U8 config.toml 최상위 model ---
mkdir -p "$TMP/h8/.codex" "$TMP/h8b/.codex"
printf 'model = "gpt-6.1-sol"\nmodel_reasoning_effort = "high"\n\n[features]\nmodel = "x"\n' > "$TMP/h8/.codex/config.toml"
printf "model = 'gpt-6-luna'\n" > "$TMP/h8b/.codex/config.toml"
eq "$(MS_HOME="$TMP/h8"  ms ms_codex_config_model)" "gpt-6.1-sol" "U8 첫 [ 절 앞의 model 만 읽음"
eq "$(MS_HOME="$TMP/h8b" ms ms_codex_config_model)" "gpt-6-luna"  "U8 작은따옴표(리터럴 문자열) model"

# --- U9~U13 models.json 읽기 (ms_load → MS_ROWS) ---
mj() { printf '%s' "$2" > "$TMP/mj_$1.json"; printf '%s' "$TMP/mj_$1.json"; }
rows() { ( source "$MS"; ms_load "$1"; printf '%s' "$MS_ROWS" ) 2>"$TMP/ms.err"; }
f="$(mj u9 '{"session":{}}')"
eq "$(rows "$f")" "" "U9 칸 없음 → 행 없음"
[ ! -s "$TMP/ms.err" ]; chk $? "U9 경고 없음(읽을 때는 경고하지 않음)"
for spec in 'empty|' 'brace|{' 'concat|{}{"review":{"claude":{"model":"opus"}}}' 'array|[]'; do
  name="${spec%%|*}"; body="${spec#*|}"
  f="$(mj "u10_$name" "$body")"
  eq "$(rows "$f")" "!corrupt" "U10 손상($name) → !corrupt"
done
f="$(mj u11 '{"review":{"codex":true,"claude":{"model":"opus"}}}')"
eq "$(rows "$f")" "$(printf '!bad\treview.codex\nreview.claude.model\tok\topus')" "U11 비객체 절은 !bad, 그 밖의 칸은 남음"
f="$(mj u12 '{"review":{"claude":{"model":3,"effort":""}}}')"
eq "$(rows "$f" | cut -f1,2 | tr '\n' ' ')" \
   "review.claude.model${TAB}invalid review.claude.effort${TAB}invalid " "U12 숫자·빈 문자열 → invalid"
f="$(mj u13 '{"review":{"codex":{"review_types":{"spec-plan-review":{"effort":"high"},"diff-review":{"effort":"low"}}}}}')"
rows "$f" | grep -qxF "review.codex.review_types.spec-plan-review.effort${TAB}ok${TAB}high" \
  && rows "$f" | grep -qxF "review.codex.review_types.diff-review.effort${TAB}ok${TAB}low"; chk $? "U13 리뷰 종류별 칸을 종류마다 냄"
# F6 — 개행·탭이 든 값은 잘려 유효값이 되지 않음, 다른 단계 절의 비객체는 session 칸을 막지 않음
f="$(mj u14 '{"session":{"claude":{"model":"opus\n","effort":"high\t"}}}')"
eq "$( ( export RD_MODELS_CONFIG="$f"; source "$MS"; ms_resolve_session "$TMP"; printf '%s|%s' "$MS_SS_MODEL_STATE" "$MS_SS_EFFORT_STATE" ) 2>/dev/null )" \
   "invalid|invalid" "U14 개행·탭이 든 값 → invalid"
f="$(mj u15 '{"subagent":"x","session":{"claude":{"model":"opus"}}}')"
eq "$( ( export RD_MODELS_CONFIG="$f"; source "$MS"; ms_resolve_session "$TMP"; printf '%s|%s' "$MS_SS_MODEL_STATE" "$MS_SS_MODEL_ARG" ) 2>"$TMP/ms.err" )" \
   "value|opus" "U15 다른 단계 절(subagent)의 비객체는 session 칸을 막지 않음"
! has_err "subagent"; chk $? "U15 session 해석은 subagent 절 경고를 내지 않음"

# --- U21 Codex·Claude 가 아닌 도구(adapter-interface.md 로 추가한 어댑터 mytool) — review-tools.json 의 tools.mytool.model 만 넘김 ---
printf '{"default_priority":["mytool","claude"],"tools":{"mytool":{"model":"my-model"},"claude":{"model":"sonnet"}}}' > "$TMP/u21b.json"
u21b="$( ( export HOME="$MSH" RD_MODELS_CONFIG="$TMP/no_models.json" REVIEW_TOOLS_CONFIG="$TMP/u21b.json"
           source "${script_dir}/run_review_turn.sh" 2>/dev/null; set +e
           load_review_config spec-plan-review 2>/dev/null; resolve_review_selection mytool other spec-plan-review
           printf '%s|%s|%s' "$MODEL_VALUE" "$MODEL_SOURCE" "$EFFORT_VALUE" ) 2>"$TMP/ms.err" )"
eq "$u21b" "my-model|review-tools.json|" "U21 mytool → tools.mytool.model 을 그대로 넘기고 effort 는 넘기지 않음"
! has_err "계열";                 chk $? "U21 mytool → Codex 계열 경고 없음"
u21r="$( ( source "${script_dir}/run_review_turn.sh" 2>/dev/null; set +e
           MODEL_VALUE=my-model; MODEL_ORIGIN="file:$TMP/u21b.json#tools.mytool.model"; REVIEW_JQ_MISSING=0
           print_selection_recovery mytool "confirmed model" ) 2>&1 )"
printf '%s' "$u21r" | grep -qF "tools.mytool.model"; chk $? "U21 mytool 모델 거부 안내가 tools.mytool.model 을 가리킴"

# jq 없는 PATH: 기본 유틸 폴더를 심링크하고 jq 만 뺀다 (/usr/bin/jq 가 있는 머신도 있음).
NOJQ="$TMP/nojq"; mkdir -p "$NOJQ"
for d in /bin /usr/bin /usr/sbin /sbin; do [ -d "$d" ] && ln -s "$d"/* "$NOJQ/" 2>/dev/null; done
rm -f "$NOJQ/jq"
# --- CLI: 임시 프로젝트에 model_select.sh 를 복사해 기본 경로가 임시 폴더가 되게 한다 ---
MSP="$TMP/msp"
mkdir -p "$MSP/rd-workflow/scripts" "$MSP/rd-workflow/config"
cp "$MS" "$MSP/rd-workflow/scripts/model_select.sh"
MSC="$MSP/rd-workflow/config"
MSCLI="$MSP/rd-workflow/scripts/model_select.sh"
# cli <인자...> → rc 출력. stdout·stderr 는 $TMP/cli.out·$TMP/cli.err.
cli() { ( cd "$MSP" && HOME="$MSH" bash "$MSCLI" "$@" ) >"$TMP/cli.out" 2>"$TMP/cli.err"; echo $?; }
cli_out() { grep -qxF -- "$1" "$TMP/cli.out"; }
cli_err() { grep -qF -- "$1" "$TMP/cli.err"; }

# --- U16 show(인자 없음) — 네 묶음·적용값·잘못된 값·옛 키 경고 (AC7) ---
printf '%s' '{"version":1,
 "review":{"codex":{"model":"sol","effort":"default","review_types":{"diff-review":{"effort":"xhigh"},"spec-plan-review":{"effort":null}}},"claude":{"model":"Opus"}},
 "headless":{"claude":{"model":"haiku"}},
 "session":{"claude":{"effort":"high"}},
 "subagent":{"claude":{"model":"opus"}}}' > "$MSC/models.json"
printf '{"default_priority":["codex","claude"],"tools":{"claude":{"model":"sonnet"},"codex":{"small_task_reasoning_effort":"medium"}}}' > "$MSC/review-tools.json"
printf '{"subagent":"haiku"}' > "$MSC/model-strategy.json"
# jq 감시 — 마지막 인자가 models.json 인 호출만 센다(전체 조회 한 번에 한 번 읽어야 묶음끼리 설정이 섞이지 않음)
mkdir -p "$TMP/jqw"; printf '#!/bin/bash
for a; do l="$a"; done
case "$l" in *models.json) echo x >> "%s/jqw/calls" ;; esac
exec %s "$@"
' "$TMP" "$(command -v jq)" > "$TMP/jqw/jq"; chmod +x "$TMP/jqw/jq"
eq "$(PATH="$TMP/jqw:$PATH" cli show)" "0" "U16 show rc 0"
eq "$(wc -l < "$TMP/jqw/calls" | tr -d ' ')" "1" "U16 전체 조회는 models.json 을 한 번만 읽음"
rm -f "$MSC/model-strategy.json"
cli_out "[리뷰]" && cli_out "[무인 세션]" && cli_out "[작업 세션]" && cli_out "[subagent]"; chk $? "U16 네 묶음 머리 줄"
cli_out "Codex 모델: sol → gpt-6.2-sol";            chk $? "U16 계열 해석 적용값"
cli_out "Codex effort: default → 넘기지 않음";      chk $? "U16 default → 넘기지 않음"
cli_out "Codex effort (diff-review): xhigh";        chk $? "U16 리뷰 종류별 칸"
cli_out "Codex effort (spec-plan-review): 미설정";  chk $? "U16 effort 를 비운 리뷰 종류도 표시"
cli_out "Codex small-task effort: 미설정";           chk $? "U16 옛 키만 있는 칸은 미설정"
cli_out "Claude 모델: 미설정";                       chk $? "U16 잘못된 값(Opus)은 미설정으로 봄"
cli_err "review.claude.model 값이 올바르지 않습니다: Opus"; chk $? "U16 잘못된 값 경고"
cli_err "tools.claude.model 는 읽지 않습니다" && cli_err "tools.codex.small_task_reasoning_effort 는 읽지 않습니다"; chk $? "U16 옛 키 경고"
cli_out "무인 세션 모델: haiku (models.json headless.claude.model) · effort: CLI 기본값 (미설정)"; chk $? "U16 무인 세션 묶음 값"
cli_out "작업 세션 모델: 미설정 — 현재 세션 상속, 없으면 CLI 기본값 · effort: high (models.json)"; chk $? "U16 작업 세션 묶음 값"
cli_out "subagent 모델: opus (models.json subagent.claude.model) · effort: 넘기지 않음 (미설정)"; chk $? "U16 subagent 묶음 값"
cli_err "model-strategy.json 의 subagent 는 읽지 않습니다"; chk $? "U16 새 칸이 있어도 값이 남은 옛 키(subagent)는 경고"
! grep -q "sonnet" "$TMP/cli.out";                   chk $? "U16 옛 키 값(sonnet)은 어느 묶음에도 적용되지 않음"

# --- U16b jq 없음 → show review 는 기본값과 경고 한 줄, exit 0 (AC8) ---
eq "$(PATH="$NOJQ" cli show review)" "0" "U16b jq 없음 show review rc 0"
cli_out "Codex 모델: 미설정" && cli_out "Claude effort: 미설정"; chk $? "U16b jq 없음 → 칸은 미설정"
eq "$(grep -c "jq 가 없어" "$TMP/cli.err")" "1" "U16b jq 없음 경고는 리뷰 묶음에 한 줄"

# --- U17 show headless 플래그 오류 → exit 1 ---
eq "$(cli show headless --effort bogus)" "1" "U17 show headless --effort bogus → rc 1"
cli_err "플래그 --effort 값이 올바르지 않습니다: bogus"; chk $? "U17 플래그 오류 이유 줄"
eq "$(cli show headless --model opus)" "0" "U17 show headless 유효 플래그 → rc 0"
cli_out "무인 세션 모델: opus (플래그 --model) · effort: CLI 기본값 (미설정)"; chk $? "U17 플래그가 파일 칸을 이김"

# --- U18 지운 명령은 사용법과 exit 1 (AC7) ---
for c in "set review.codex.effort high" "set-legacy default_priority []" "apply /dev/null" "headless" "subagent" "keep-codex-model gpt-6.1-sol gpt-6.2-sol"; do
  # shellcheck disable=SC2086
  rc="$(cli $c)"
  [ "$rc" = 1 ] && cli_err "사용법" && cli_err "models.json 을 직접 고칩니다"; chk $? "U18 지운 명령 「${c%% *}」 → rc 1·사용법"
done

# --- D5 review-tools.json.example 에 옛 모델·effort 키가 없고, 이 파일이 맡는 키는 남음 ---
RTX="${script_dir}/../config/review-tools.json.example"
rtx_paths() { jq "[paths | map(tostring) | select($1)] | length" "$RTX" 2>/dev/null; }
eq "$(rtx_paths '. == ["tools","codex","reasoning_effort"]')"            "0" "D5 tools.codex.reasoning_effort 없음"
eq "$(rtx_paths '. == ["tools","codex","small_task_reasoning_effort"]')" "0" "D5 tools.codex.small_task_reasoning_effort 없음"
eq "$(rtx_paths '. == ["tools","claude","model"]')"                      "0" "D5 tools.claude.model 없음"
eq "$(rtx_paths 'length == 5 and .[0] == "overrides" and .[2:] == ["tools","codex","reasoning_effort"]')" \
   "0" "D5 overrides.*.tools.codex.reasoning_effort 없음"
eq "$(jq 'has("default_priority")' "$RTX" 2>/dev/null)"               "true" "D5 default_priority 남음"
eq "$(jq '.tools.claude | has("self_review_policy")' "$RTX" 2>/dev/null)" "true" "D5 tools.claude.self_review_policy 남음"

# ============================================================
# 1) execution-path 판정 (AC 8·9) — run_review_turn.sh 를 source 해 함수만 쓴다. 우선순위는 4b) 절이 본다
# ============================================================
echo "=== execution-path 판정 ==="

mk_session() { # $1=이름 $2=execution-path (빈 값이면 `## Review Scope` 자체 없음 = legacy)
  mkdir -p "$TMP/$1"
  { printf '# Review Session\n\n## Status\nawaiting-reviewer\n\n## Branch Context\n- fr-branch: null\n'; } > "$TMP/$1/SESSION.md"
  [ -n "$2" ] && printf '\n## Review Scope\n- execution-path: %s\n' "$2" >> "$TMP/$1/SESSION.md"
  printf '%s' "$TMP/$1/SESSION.md"
}
S_SMALL="$(mk_session s_small small-task)"
S_OTHER="$(mk_session s_other other)"
S_LEGACY="$(mk_session s_legacy '')"

# execution-path 판정 원본 (AC 8)
ep() { ( source "${script_dir}/run_review_turn.sh" 2>/dev/null; set +e; read_execution_path "$1" ); }
eq "$(ep "$S_SMALL")"  "small-task" "AC8 execution-path: small-task"
eq "$(ep "$S_OTHER")"  "other"      "AC8 execution-path: other"
eq "$(ep "$S_LEGACY")" "unknown"    'AC8 "## Review Scope" 섹션 부재 → unknown'
printf '\n## Review Scope\n- execution-path: bogus\n' >> "$TMP/s_other/SESSION.md"
eq "$(ep "$TMP/s_other/SESSION.md")" "other" "AC8 첫 항목만 읽고 인식 불가 값에 영향받지 않음"

# AC 9 — 새 섹션이 Branch Context strict 검증을 깨뜨리지 않아야 한다.
# `## Review Scope` 를 Branch Context 안에 6번째 필드로 넣으면 5필드 strict 검증이
# 진행 중인 legacy 세션을 죽이므로 별도 섹션으로 뒀다. 그 경계가 실제로 유지되는지 고정한다.
mkdir -p "$TMP/bc"
cat > "$TMP/bc/SESSION.md" <<EOF
# Review Session

## Status
awaiting-reviewer

## Branch Context
- fr-branch: null
- worktree-path: null
- short-title: parity-fixture
- lifecycle-stage: spec-review
- remote-mode: remote

## Review Scope
- execution-path: small-task
EOF
bc_out="$( ( source "${script_dir}/review_common.sh" 2>/dev/null; set +e
             parse_branch_context "$TMP/bc" | grep -c . ) )"
eq "$bc_out" "5" "AC9 Review Scope 가 뒤따라도 Branch Context 는 5필드로 파싱됨"
( source "${script_dir}/review_common.sh" 2>/dev/null; set +e
  validate_branch_context "$TMP/bc" >/dev/null 2>&1 )
chk $? "AC9 Branch Context strict 검증이 새 섹션과 공존해도 통과"
eq "$(ep "$TMP/bc/SESSION.md")" "small-task" "AC8 두 섹션 공존 시 execution-path 정상 판정"

# ============================================================
# 1b) REQUEST `## Risk Tier` → execution-path 매핑 (review-tiering-by-risk AC 9) — _state_common.sh
#     케이스마다 파서의 다른 분기 하나를 잡는다. 기대값 `unknown` 은 stderr 경고까지 확인한다.
# ============================================================
echo "=== Risk Tier 판독 ==="
mkdir -p "$TMP/rt"
rtfix() { # rtfix <이름> <Execution Path 값> <Risk Tier 블록 (빈 값이면 섹션 없음)> [<Source FR 뒤 추가 줄>]
  { printf '# Change Request\n\n## Execution Path\n%s\n\n' "$2"
    [ -n "$3" ] && printf '## Risk Tier\n%s\n\n' "$3"
    printf '## Source FR\n-\n%s\n' "${4:-}"; } > "$TMP/rt/$1.md"
}
rtfix standard  existing-code-change '- 최종 등급: standard
- 최초 등급: standard'
rtfix full      existing-code-change '- 최종 등급: full'
rtfix absent    small-task           ''
rtfix nofield   small-task           '- 최초 등급: standard'
rtfix dupempty  existing-code-change '- 최종 등급: standard
- 최종 등급:'
rtfix duphdr    existing-code-change '- 최종 등급: full

## Risk Tier'
rtfix template  existing-code-change '- 최종 등급: -'
rtfix badcase   existing-code-change '- 최종 등급: Standard'
rtfix nextsect  existing-code-change '- 최초 등급: full' '- 최종 등급: full'
rtfix comment   existing-code-change '- 최종 등급: standard            <!-- light | standard | full -->'

# rtx <fixture> → "값|warn|nowarn"
rtx() { ( source "${script_dir}/_state_common.sh" 2>/dev/null; set +e
  v="$(review_execution_path_from_request "$TMP/rt/$1.md" 2>"$TMP/rt/$1.err")"
  if grep -q 'Risk Tier' "$TMP/rt/$1.err"; then w=warn; else w=nowarn; fi
  printf '%s|%s' "$v" "$w" ); }
while IFS='|' read -r name v w label; do
  eq "$(rtx "$name")" "$v|$w" "RT $label"
done <<'RT_TABLE'
standard|small-task|nowarn|standard → small-task
full|other|nowarn|full → other
absent|small-task|nowarn|헤더 부재 → Execution Path fallback
nofield|unknown|warn|헤더 있음 + 줄 없음 → unknown+경고
dupempty|unknown|warn|유효 1줄 + 빈 값 1줄 → unknown+경고 (필드 계수)
duphdr|unknown|warn|헤더 2개 → unknown+경고
template|unknown|warn|템플릿 값 - → unknown+경고
badcase|unknown|warn|미인식 값 Standard → unknown+경고
nextsect|unknown|warn|다음 섹션의 최종 등급 줄은 무시 → unknown+경고
comment|small-task|nowarn|inline comment 붙은 standard → small-task
RT_TABLE

# prepare_review_pipeline.sh 연결 정적 단언 — 함수 테스트는 호출 한 줄과 heredoc 기록의 회귀를 보지 못한다.
PREP="${script_dir}/prepare_review_pipeline.sh"
grep -qF -- '- execution-path: $CTX_EXEC_PATH' "$PREP"
chk $? "RT prepare 가 CTX_EXEC_PATH 를 execution-path 로 기록"

# ============================================================
# 2) 가시성 상태 (AC 23) — compute_effort_status
# ============================================================
# 어댑터가 effort 거부 시 즉시 실패하므로(자동 재시도 없음) "턴 성공 + effort 전달" =
# "codex 가 그 값을 수락" 이고, 부모가 아는 정보만으로 상태가 결정된다.
echo "=== 가시성 상태 ==="
status() { # status <EFFORT_VALUE> <EFFORT_SOURCE>
  (
    source "${script_dir}/run_review_turn.sh" 2>/dev/null
    set +e
    EFFORT_VALUE="$1"; EFFORT_SOURCE="$2"
    compute_effort_status
  )
}
eq "$(status xhigh review-type '')" \
   "applied:xhigh (source: review-type)"      "상태1 applied (source 동반)"
eq "$(status medium small-task '')" \
   "applied:medium (source: small-task)"      "상태1 source 가 실제 판정 단계를 반영"
eq "$(status '' global '')"  "none/global"                 "상태2 none/global (설정 부재)"
# Claude 도 effort 를 받으므로 상태는 도구와 상관없다 (spec D7, not-applicable 분기 삭제). 도구 인자도 없다.

# ============================================================
# 3) 어댑터 전달 계약 (AC 10) — stub codex
# ============================================================
# 자동 재시도는 없다. effort 를 전달하고, 거부되면 즉시 실패하며 부모가 복구 경로를 안내한다.
echo "=== 어댑터 전달 계약 ==="

STUB="$TMP/bin/codex"
mkdir -p "$TMP/bin"
cat > "$STUB" <<'STUBEOF'
#!/usr/bin/env bash
# stub codex. STUB_MODE 로 시나리오를 제어한다.
has_effort=0
effort_val=""
for a in "$@"; do
  case "$a" in
    model_reasoning_effort=*) has_effort=1; effort_val="${a#model_reasoning_effort=}" ;;
  esac
done
cat > /dev/null   # 프롬프트 stdin 소비
{ printf 'has_effort=%s\n' "$has_effort"; printf 'effort_val=%s\n' "$effort_val"; } > "$ARGS_CAP"

write_turn() {
  printf '# Turn\n\n리뷰 본문\n' > "$EXPECTED_TURN_FILE"
  sed -e 's/^awaiting-reviewer$/awaiting-author/' -e 's/^Reviewer$/Author/' \
    "$SESSION_PATH/SESSION.md" > "$SESSION_PATH/SESSION.md.tmp"
  mv "$SESSION_PATH/SESSION.md.tmp" "$SESSION_PATH/SESSION.md"
}

case "${STUB_MODE:-normal}" in
  normal) write_turn; exit 0 ;;
  reject-effort)
    # codex 가 지원하지 않는 effort 값을 거부하는 상황
    if [ "$has_effort" -eq 1 ]; then
      echo "error: invalid value for '-c model_reasoning_effort': unknown variant \`ultra\`" >&2
      exit 2
    fi
    write_turn; exit 0 ;;
esac
STUBEOF
chmod +x "$STUB"

prep_session() { # prep_session <이름> → 세션 디렉토리 출력
  local d="$TMP/adp_$1"
  rm -rf "$d"; mkdir -p "$d/turns"
  printf '# Review Session\n\n## Status\nawaiting-reviewer\n\n## Current Owner\nReviewer\n' > "$d/SESSION.md"
  printf '# Checkpoint\n\n## Open Issues\n- 없음\n' > "$d/CHECKPOINT.md"
  printf '# User Action\n\n## Question For User\n-\n' > "$d/USER_ACTION.md"
  printf '# Turn 001\n' > "$d/turns/001_claude.md"
  printf '%s' "$d"
}
printf 'prompt\n' > "$TMP/prompt.txt"

run_adapter() { # run_adapter <mode> <effort> <이름>
  local mode="$1" effort="$2" name="$3"
  local d; d="$(prep_session "$name")"
  : > "$TMP/args_$name"
  (
    set +e
    export STUB_MODE="$mode" TOOL_BIN="$STUB" \
      SESSION_PATH="$d" PROMPT_FILE="$TMP/prompt.txt" \
      EXPECTED_TURN_FILE="$d/turns/002_reviewer.md" \
      PROJECT_ROOT="$TMP" WAIT_TIMEOUT=20 ARGS_CAP="$TMP/args_$name"
    [ -n "$effort" ] && export TOOL_EFFORT="$effort"
    bash "${script_dir}/adapter_codex.sh" >"$TMP/out_$name" 2>"$TMP/err_$name"
    echo "rc=$?"
  )
}

r="$(run_adapter normal xhigh pass_effort)"
eq "$r" "rc=0" "effort 전달 시 정상 완료"
eq "$(grep '^effort_val=' "$TMP/args_pass_effort")" 'effort_val="xhigh"' \
   "AC10 -c model_reasoning_effort 값이 TOML 문자열로 전달됨"

r="$(run_adapter normal '' no_effort)"
eq "$r" "rc=0" "AC2 effort 미전달 시에도 정상 완료 (bash 3.2 빈 배열 전개 안전)"
eq "$(grep '^has_effort=' "$TMP/args_no_effort")" "has_effort=0" \
   "AC2 effort 미전달이면 -c 인자가 붙지 않음 (전역 설정을 따름)"

r="$(run_adapter reject-effort xhigh rejected)"
eq "$r" "rc=1" "effort 거부 시 즉시 실패한다 (자동 재시도 없음)"
grep -q 'unknown variant' "$TMP/err_rejected"
chk $? "거부 사유가 caller stderr 로 그대로 전달됨 (진단 가능)"
grep -q '재시도' "$TMP/err_rejected"; [ $? -ne 0 ]
chk $? "어댑터가 재시도를 시도하지 않음"


# ============================================================
# 4) 호출자 환경 격리 (AC 32) — 사전 export 된 내부 변수가 새지 않아야 한다
# ============================================================
# env -u 로 제거하지 않으면 ① effort 를 넘기지 않기로 해석해도 어댑터가 상속값을 읽어 실제로 effort 를
# 전달하고 ② claude 어댑터도 상속받아 codex 전용 계약이 깨지며 ③ 표시와 실제가 어긋난다.
echo "=== 호출자 환경 격리 ==="

ISO="$TMP/iso"
mkdir -p "$ISO/rd-workflow/scripts" "$ISO/rd-workflow/config" \
         "$ISO/rd-workflow/docs/flows" "$ISO/rd-workflow/docs/prompts/review" "$ISO/cap"
for f in run_review_turn.sh review_common.sh review_wait.sh adapter_codex.sh adapter_claude.sh model_select.sh; do
  cp "${script_dir}/$f" "$ISO/rd-workflow/scripts/$f"
done
printf '기준\n' > "$ISO/rd-workflow/docs/prompts/review/spec_review.md"
printf '규칙\n' > "$ISO/rd-workflow/docs/flows/FILE_BASED_REVIEW_PIPELINE.md"
printf 'target\n' > "$ISO/TARGET.md"

cat > "$ISO/envstub" <<'ESEOF'
#!/usr/bin/env bash
{ printf 'ARGS=%s\n' "$*"
  printf 'TOOL_EFFORT=%s\n' "${TOOL_EFFORT+SET}"
  printf 'EFFORT_SOURCE=%s\n' "${EFFORT_SOURCE+SET}"
  printf 'VAL=%s\n' "${TOOL_EFFORT:-}"; } > "$CAPFILE"
cat > /dev/null
printf '# T\n' > "$EXPECTED_TURN_FILE"
sed -e 's/^awaiting-reviewer$/awaiting-author/' -e 's/^Reviewer$/Author/' \
  "$SESSION_PATH/SESSION.md" > "$SESSION_PATH/S.tmp"
mv "$SESSION_PATH/S.tmp" "$SESSION_PATH/SESSION.md"
ESEOF
chmod +x "$ISO/envstub"

iso_session() { # iso_session [<리뷰 종류>] [<execution-path>] — 기본 spec-plan-review·other
  local rt="${1:-spec-plan-review}" ep="${2:-other}"
  rm -rf "$ISO/sess"; mkdir -p "$ISO/sess/turns"
  cat > "$ISO/sess/SESSION.md" <<EOF
# Review Session

## Status
awaiting-reviewer

## Current Owner
Reviewer

## Review Type
${rt}

## Review Target
TARGET.md

## Review Goal
goal

## Turn Limit
20

## Review Scope
- execution-path: ${ep}
EOF
  printf '# C\n\n## Open Issues\n- 없음\n' > "$ISO/sess/CHECKPOINT.md"
  printf '# U\n\n## Question For User\n-\n' > "$ISO/sess/USER_ACTION.md"
  printf '# T1\n' > "$ISO/sess/turns/001_claude.md"
}
iso_cfg() { # iso_cfg <priority tool> <codex effort|""> — effort 는 models.json 의 review.codex.effort
  cat > "$ISO/rd-workflow/config/review-tools.json" <<EOF
{ "default_priority": ["$1"],
  "tools": { "codex": { "bin": "$ISO/envstub" },
             "claude": { "bin": "$ISO/envstub", "self_review_policy": "warn", "self_review_warning": false } } }
EOF
  if [ -n "$2" ]; then printf '{"review":{"codex":{"effort":"%s"}}}' "$2" > "$ISO/rd-workflow/config/models.json"
  else rm -f "$ISO/rd-workflow/config/models.json"; fi
}
ISOH="$TMP/isohome"; mkdir -p "$ISOH"   # 실제 ~/.codex(모델 목록·config.toml)를 읽지 않게 빈 홈을 쓴다

# 케이스 B: claude 선택 + 호출자가 내부 변수를 export
iso_session; iso_cfg claude high
( cd "$ISO" && TOOL_EFFORT=xhigh EFFORT_SOURCE=review-type \
    HOME="$ISOH" CAPFILE="$ISO/cap/b" WAIT_TIMEOUT=20 \
    bash "$ISO/rd-workflow/scripts/run_review_turn.sh" sess >"$ISO/out_b" 2>"$ISO/err_b" )
eq "$(grep '^TOOL_EFFORT=' "$ISO/cap/b")"   "TOOL_EFFORT="   "AC32 claude 환경에 TOOL_EFFORT 부재"
eq "$(grep '^EFFORT_SOURCE=' "$ISO/cap/b")" "EFFORT_SOURCE=" "AC32 claude 환경에 EFFORT_SOURCE 부재"
grep -q 'effort override: none/global' "$ISO/out_b"
chk $? "AC23 claude 선택 시 codex 값을 보고하지 않음 (claude effort 미설정 → none/global)"

# 케이스 C: 설정 부재 + 호출자가 TOOL_EFFORT export (후퇴 없음 보증)
iso_session; iso_cfg codex ""
( cd "$ISO" && TOOL_EFFORT=xhigh HOME="$ISOH" CAPFILE="$ISO/cap/c" WAIT_TIMEOUT=20 \
    bash "$ISO/rd-workflow/scripts/run_review_turn.sh" sess >"$ISO/out_c" 2>"$ISO/err_c" )
eq "$(grep '^TOOL_EFFORT=' "$ISO/cap/c")" "TOOL_EFFORT=" \
   "AC2 설정 부재 시 상속값이 전역 설정을 덮어쓰지 못함"
grep -q 'effort override: none/global' "$ISO/out_c"
chk $? "AC2 설정 부재 시 none/global 로 보고"

# 케이스 D: 정상 주입 경로가 여전히 동작 (격리가 기능을 죽이지 않았는지)
iso_session; iso_cfg codex high
( cd "$ISO" && HOME="$ISOH" CAPFILE="$ISO/cap/d" WAIT_TIMEOUT=20 \
    bash "$ISO/rd-workflow/scripts/run_review_turn.sh" sess >"$ISO/out_d" 2>"$ISO/err_d" )
eq "$(grep '^TOOL_EFFORT=' "$ISO/cap/d")" "TOOL_EFFORT=SET" "설정된 effort 는 정상 주입됨"
eq "$(grep '^VAL=' "$ISO/cap/d")"         "VAL=high"        "주입값이 계산 결과와 일치"
grep -q 'effort override: applied:high (source: tool-default)' "$ISO/out_d"
chk $? "AC23 applied 상태와 source 표시"

# 케이스 E: 어댑터 실패 시 복구 안내 (자동 재시도의 대체 경로)
iso_session
cat > "$ISO/failstub" <<'FSEOF'
#!/usr/bin/env bash
cat > /dev/null
echo "error: invalid value for '-c model_reasoning_effort': unknown variant" >&2
exit 2
FSEOF
chmod +x "$ISO/failstub"
cat > "$ISO/rd-workflow/config/review-tools.json" <<EOF
{ "default_priority": ["codex"],
  "tools": { "codex": { "bin": "$ISO/failstub" } } }
EOF
printf '{"review":{"codex":{"effort":"ultra"}}}' > "$ISO/rd-workflow/config/models.json"
( cd "$ISO" && HOME="$ISOH" WAIT_TIMEOUT=20 \
    bash "$ISO/rd-workflow/scripts/run_review_turn.sh" sess >"$ISO/out_e" 2>"$ISO/err_e" )
grep -q "\[effort\] 이번 호출에 넘긴 값: ultra" "$ISO/err_e"
chk $? "실패 시 전달한 effort 값을 알려줌"
grep -q 'default 로 두면' "$ISO/err_e"
chk $? "실패 시 출처 칸을 default 로 두는 복구 경로를 안내함"
grep -q 'models.json 의 review.codex.effort' "$ISO/err_e"
chk $? "effort 값의 출처 칸 안내"
! grep -q '제거' "$ISO/err_e"
chk $? "영구 변경(제거) 지시 부재"

# ============================================================
# 4b) 리뷰 턴의 모델·effort 적용 (spec D4~D7) — 판정은 fn_run(함수 단위), 인자 배선은 ab_run(실행기 전체)
#     ab_run 은 가짜 codex·claude 가 받은 인자를 본다. 실행기 한 번이 수 초라 배선 확인에만 쓴다.
#     HOME 은 표본 캐시를 둔 임시 홈이다. 실제 모델·실제 ~/.codex 는 쓰지 않는다.
# ============================================================
echo "=== 리뷰 턴 모델·effort 적용 ==="

ISO_CFG="$ISO/rd-workflow/config"
ABH="$TMP/abhome"; mkdir -p "$ABH/.codex"
cp "$MS_SAMPLE" "$ABH/.codex/models_cache.json"
AB_BIN="$TMP/abbin"; AB_BIN_CLAUDE="$TMP/abbin_claude"; mkdir -p "$AB_BIN" "$AB_BIN_CLAUDE"
# 가짜 CLI: 받은 인자를 한 줄씩 $ARGDIR/args.<이름> 에 남기고 턴 파일을 만든다. FAKE_FAIL=1 이면 원인 불명 오류로 rc 1.
# FAKE_LOG=<파일> 이면 그 내용을 출력하고 rc 1 — Claude 는 stdout(stream-json), Codex 는 stderr 다.
cat > "$AB_BIN/fakecli" <<'FKEOF'
#!/usr/bin/env bash
me="$(basename "$0")"
: > "$ARGDIR/args.$me"
for a in "$@"; do printf '%s\n' "$a" >> "$ARGDIR/args.$me"; done
cat > /dev/null
if [ "${FAKE_FAIL:-0}" = 1 ]; then echo "something odd happened" >&2; exit 1; fi
if [ -n "${FAKE_LOG:-}" ]; then
  if [ "$me" = claude ]; then cat "$FAKE_LOG"; else cat "$FAKE_LOG" >&2; fi
  exit 1
fi
printf '# T\n' > "$EXPECTED_TURN_FILE"
sed -e 's/^awaiting-reviewer$/awaiting-author/' -e 's/^Reviewer$/Author/' \
  "$SESSION_PATH/SESSION.md" > "$SESSION_PATH/S.tmp"
mv "$SESSION_PATH/S.tmp" "$SESSION_PATH/SESSION.md"
FKEOF
chmod +x "$AB_BIN/fakecli"
ln -s "$AB_BIN/fakecli" "$AB_BIN/codex"
ln -s "$AB_BIN/fakecli" "$AB_BIN/claude"
ln -s "$AB_BIN/fakecli" "$AB_BIN_CLAUDE/claude"

ab_models() { if [ -z "$1" ]; then rm -f "$ISO_CFG/models.json"; else printf '%s' "$1" > "$ISO_CFG/models.json"; fi; }
ab_toml()   { if [ -z "$1" ]; then rm -f "$ABH/.codex/config.toml"; else printf '%s\n' "$1" > "$ABH/.codex/config.toml"; fi; }
ab_legacy() { # ab_legacy <도구> [<병합할 JSON>] — 그 도구 하나만 실행한다. Claude self-review 는 off.
  local x="${2:-}"; [ -n "$x" ] || x='{}'
  jq -n --arg t "$1" --argjson x "$x" \
    '{default_priority:[$t], tools:{claude:{self_review_policy:"off"}}} * $x' > "$ISO_CFG/review-tools.json"
}
ab_reset() { ab_models ""; ab_toml ""; rm -f "$ISO_CFG/review-tools.json"; }
ab_run() { # ab_run <이름> <리뷰 종류> <execution-path> [VAR=값...]
  local name="$1" rt="$2" ep="$3"; shift 3
  iso_session "$rt" "$ep"
  rm -rf "$TMP/ab/$name"; mkdir -p "$TMP/ab/$name"
  ( cd "$ISO" && env -u RD_MODELS_CONFIG -u REVIEW_TOOLS_CONFIG -u CODEX_HOME -u TOOL_MODEL -u TOOL_EFFORT \
      HOME="$ABH" ARGDIR="$TMP/ab/$name" WAIT_TIMEOUT=20 PATH="$AB_BIN:$PATH" "$@" \
      bash "$ISO/rd-workflow/scripts/run_review_turn.sh" sess >"$TMP/ab/$name/out" 2>"$TMP/ab/$name/err" )
}
ab_args() { local f="$TMP/ab/$1/args.$2"; if [ -f "$f" ]; then printf ' %s ' "$(tr '\n' ' ' < "$f")"; else printf 'NOFILE'; fi; }
ab_has()  { case "$(ab_args "$1" "$2")" in *" $3 "*) return 0 ;; esac; return 1; }  # ab_has <이름> <도구> <인자 조각>
ab_ran()  { [ -f "$TMP/ab/$1/args.$2" ]; }
ab_noarg() { ab_ran "$1" "$2" && ! ab_has "$1" "$2" "$3"; }                     # 실행됐고 그 조각이 없음
ab_noeff() { ab_ran "$1" codex && ! grep -q 'model_reasoning_effort' "$TMP/ab/$1/args.codex"; }
ab_err()  { grep -qF -- "$2" "$TMP/ab/$1/err"; }
ab_errn() { grep -cF -- "$2" "$TMP/ab/$1/err"; }
ab_out()  { grep -qF -- "$2" "$TMP/ab/$1/out"; }
MJ="$ISO_CFG/models.json"
EFF() { printf 'model_reasoning_effort="%s"' "$1"; }

# 함수 단위 판정 — 실행기를 source 해 실행기와 같은 순서로 부른다:
#   load_review_config → resolve_review_selection → format_selection_line
#   (SEL_LOG=<실패 로그> 이면 이어서 classify_adapter_failure_cause → print_selection_recovery).
# 어댑터·가짜 CLI 는 띄우지 않는다. 결과는 $TMP/ab/<이름>/out(MODEL=·EFFORT=)·err(경고·실행 줄·복구 안내).
# MODEL·EFFORT 는 실행기가 어댑터에 넘기는 TOOL_MODEL·TOOL_EFFORT 값이다(빈 값 = 인자 없음).
# 그 값이 실제 CLI 인자(-m·-c·--model·--effort)가 되는 배선은 ab_run 케이스(A1·A2·A6·A12·A14·A15·R5·R6·R7)가 본다.
cat > "$TMP/seldrv.sh" <<'SDEOF'
source "$1" 2>/dev/null
set +e
load_review_config "$3"
resolve_review_selection "$2" "$4" "$3"
format_selection_line "$2" >&2; echo >&2
printf 'MODEL=%s\nEFFORT=%s\n' "$MODEL_VALUE" "$EFFORT_VALUE"
if [ -n "${SEL_LOG:-}" ]; then
  print_selection_recovery "$2" "$(classify_adapter_failure_cause "$SEL_LOG" "$2")"
fi
SDEOF
fn_run() { # fn_run <이름> <tool> <리뷰 종류> <execution-path> [VAR=값...] — ab_run 과 같은 환경으로 판정만 한다
  local name="$1" tool="$2" rt="$3" ep="$4"; shift 4
  rm -rf "$TMP/ab/$name"; mkdir -p "$TMP/ab/$name"
  ( cd "$ISO" && env -u RD_MODELS_CONFIG -u REVIEW_TOOLS_CONFIG -u CODEX_HOME -u TOOL_MODEL -u TOOL_EFFORT \
      HOME="$ABH" PATH="$AB_BIN:$PATH" "$@" \
      bash "$TMP/seldrv.sh" "$ISO/rd-workflow/scripts/run_review_turn.sh" "$tool" "$rt" "$ep" ) \
    >"$TMP/ab/$name/out" 2>"$TMP/ab/$name/err"
}
fv()    { sed -n "s/^$2=//p" "$TMP/ab/$1/out"; }      # fv <이름> MODEL|EFFORT → 넘길 값
fnone() { grep -qx "$2=" "$TMP/ab/$1/out"; }          # fnone <이름> MODEL|EFFORT → 판정이 끝났고 값이 비어 있음

# --- A1 옛 키 네 개 — 적용하지 않고 옮기라고 경고, models.json 값이 넘어감 (실행기 실행, AC3) ---
A1_LEGACY='{"tools":{"codex":{"reasoning_effort":"low","small_task_reasoning_effort":"low"},"claude":{"model":"sonnet"}},"overrides":{"spec-plan-review":{"tools":{"codex":{"reasoning_effort":"low"}}}}}'
ab_reset; ab_toml 'model = "gpt-6.1-sol"'
ab_models '{"review":{"codex":{"effort":"high"},"claude":{"model":"haiku"}}}'
ab_legacy codex "$A1_LEGACY"
ab_run a1x spec-plan-review other
ab_noarg a1x codex "-m";                        chk $? "A1 Codex -m 없음 (옛 키에도 모델 없음)"
ab_has a1x codex "-c $(EFF high)";              chk $? "A1 Codex effort 는 models.json 의 high (옛 low 아님)"
for k in tools.claude.model tools.codex.reasoning_effort tools.codex.small_task_reasoning_effort overrides.spec-plan-review.tools.codex.reasoning_effort; do
  ab_err a1x "$k 는 읽지 않습니다";              chk $? "A1 옛 키 경고: $k"
done
ab_err a1x "review.codex.review_types.spec-plan-review.effort 으로 옮기십시오"; chk $? "A1 옮길 칸 안내(리뷰 종류별)"
ab_legacy claude "$A1_LEGACY"
ab_run a1c spec-plan-review other
ab_has a1c claude "--model haiku";              chk $? "A1 Claude --model 은 models.json 의 haiku (옛 sonnet 아님)"
ab_noarg a1c claude "--effort";                 chk $? "A1 Claude --effort 없음"
ab_err a1c "tools.claude.model 는 읽지 않습니다"; chk $? "A1 Claude 실행에도 옛 키 경고"

# --- A2 계열 sol + ultra — 실행 줄의 표기 (실행기 실행: Codex -m·-c 배선) ---
ab_reset; ab_legacy codex
ab_models '{"review":{"codex":{"model":"sol","effort":"ultra"}}}'
ab_run a2 spec-plan-review other
ab_has a2 codex "-m gpt-6.2-sol";               chk $? "A2 계열 sol → -m gpt-6.2-sol"
ab_has a2 codex "-c $(EFF ultra)";              chk $? "A2 지원 단계 ultra 그대로"
ab_err a2 "모델 요청: sol→gpt-6.2-sol (source: models.json · file:${MJ}#review.codex.model)"; chk $? "A2 실행 줄 모델 표기"
ab_err a2 "effort 시도: ultra (source: tool-default · file:${MJ}#review.codex.effort)";       chk $? "A2 실행 줄 effort 표기"

# --- A3 luna + ultra → max 하향 ---
ab_reset; ab_legacy codex
ab_models '{"review":{"codex":{"model":"luna","effort":"ultra"}}}'
fn_run a3 codex spec-plan-review other
eq "$(fv a3 MODEL)"  "gpt-6-luna"               "A3 계열 luna → -m gpt-6-luna"
eq "$(fv a3 EFFORT)" "max"                      "A3 luna 가 지원하지 않는 ultra → max"
ab_err a3 "지원하지 않는 effort 'ultra' 를 'max'"; chk $? "A3 하향 경고"

# --- A5 계열 해석 실패 ---
ab_reset; ab_legacy codex
ab_models '{"review":{"codex":{"model":"nosuch"}}}'
fn_run a5 codex spec-plan-review other
fnone a5 MODEL;                                 chk $? "A5 해석 실패 → -m 없음"
ab_err a5 "계열 'nosuch'";                      chk $? "A5 해석 실패 경고"
ab_err a5 "모델 요청: none (source: unresolved · file:${MJ}#review.codex.model = nosuch) — CLI 기본값으로 실행"; chk $? "A5 실행 줄 (파일 위치)"

# --- A6 지운 환경 변수는 무시 — models.json 값이 넘어감 (실행기 실행, AC1) ---
ab_reset; ab_legacy codex
ab_models '{"review":{"codex":{"model":"sol","effort":"medium"},"claude":{"model":"haiku","effort":"low"}}}'
ab_run a6x spec-plan-review other RD_REVIEW_CODEX_MODEL=astra RD_REVIEW_CODEX_EFFORT=xhigh RD_REVIEW_EFFORT_OVERRIDE=0
ab_has a6x codex "-m gpt-6.2-sol" && ab_has a6x codex "-c $(EFF medium)"; chk $? "A6 Codex: RD_REVIEW_CODEX_*·kill switch 를 주어도 models.json 값(sol·medium)"
ab_legacy claude
ab_run a6c spec-plan-review other RD_REVIEW_CLAUDE_MODEL=opus RD_REVIEW_CLAUDE_EFFORT=high
ab_has a6c claude "--model haiku" && ab_has a6c claude "--effort low"; chk $? "A6 Claude: RD_REVIEW_CLAUDE_* 를 주어도 models.json 값(haiku·low)"

# --- A8 small-task → 리뷰 종류별 → 기본값 우선순위, 하한 없음 (AC1) ---
ab_reset; ab_legacy codex
ab_models '{"review":{"codex":{"small_task_effort":"low","effort":"medium","review_types":{"spec-plan-review":{"effort":"high"}}}}}'
fn_run a8 codex spec-plan-review small-task
eq "$(fv a8 EFFORT)" "low"                      "A8 small-task 세션 → small_task_effort low 를 그대로 넘김(하한 없음)"
ab_err a8 "effort 시도: low (source: small-task · "; chk $? "A8 실행 줄 small-task 출처"
fn_run a8o codex spec-plan-review other
eq "$(fv a8o EFFORT)" "high"                    "A8 그 밖의 세션 → 리뷰 종류별 high (small-task 칸을 쓰지 않음)"

# --- A9 리뷰 종류별 칸이 도구 기본을 이김 ---
ab_reset; ab_legacy codex
ab_models '{"review":{"codex":{"effort":"medium","review_types":{"spec-plan-review":{"effort":"xhigh"}}}}}'
fn_run a9 codex spec-plan-review other
eq "$(fv a9 EFFORT)" "xhigh"                    "A9 review_types.spec-plan-review.effort=xhigh"
ab_err a9 "effort 시도: xhigh (source: review-type · "; chk $? "A9 실행 줄 review-type 출처"

# --- A10 default 는 미전달로 멈춤 ---
ab_reset; ab_legacy codex
ab_models '{"review":{"codex":{"effort":"default","review_types":{"diff-review":{"effort":"high"}}}}}'
fn_run a10 codex spec-plan-review other
fnone a10 EFFORT;                               chk $? "A10 effort default → 인자 없음"
ab_err a10 "effort 시도: none (source: tool-default · "; chk $? "A10 실행 줄 none·tool-default"
ab_err a10 "#review.codex.effort = default)";    chk $? "A10 실행 줄에 = default 위치"

# --- A10b 모델 default ---
ab_reset; ab_legacy claude
ab_models '{"review":{"claude":{"model":"default"}}}'
fn_run a10b claude spec-plan-review other
fnone a10b MODEL;                               chk $? "A10b Claude 모델 default → --model 없음"

# --- A11 null 은 비어 있음, 손상 파일은 경고 후 넘기지 않음 ---
ab_reset; ab_legacy codex
ab_models '{"review":{"codex":{"effort":null}}}'
fn_run a11 codex spec-plan-review other
fnone a11 EFFORT;                               chk $? "A11 effort null → 인자 없음"
ab_models '{'
fn_run a11c codex spec-plan-review other
ab_err a11c "를 읽지 못했습니다";                 chk $? "A11 models.json 손상 경고"
fnone a11c EFFORT && fnone a11c MODEL;          chk $? "A11 손상 시 모델·effort 없음"

# --- A12 Claude 모델·effort (a12 는 실행기 실행: Claude --model·--effort 배선) ---
ab_reset; ab_legacy claude
ab_models '{"review":{"claude":{"model":"haiku","effort":"high"}}}'
ab_run a12 spec-plan-review other
ab_has a12 claude "--model haiku";              chk $? "A12 Claude --model haiku"
ab_has a12 claude "--effort high";              chk $? "A12 Claude --effort high"
ab_models '{"review":{"claude":{"model":"claude-opus-5-5"}}}'
fn_run a12p claude spec-plan-review other
! ab_err a12p "고정 이름입니다";                chk $? "A12 Claude 고정 이름은 경고하지 않음"
eq "$(fv a12p MODEL)" "claude-opus-5-5"         "A12 Claude 고정 이름 그대로 전달"
ab_models '{"review":{"claude":{"effort":"ultra"}}}'
fn_run a12u claude spec-plan-review other
eq "$(fv a12u EFFORT)" "max"                    "A12 Claude ultra → --effort max"
ab_err a12u "지원하지 않는 effort 'ultra'";      chk $? "A12 Claude 하향 경고"

# --- A12b Codex 고정 이름 ---
ab_reset; ab_legacy codex
ab_models '{"review":{"codex":{"model":"gpt-6.2-sol"}}}'
fn_run a12b codex spec-plan-review other
! ab_err a12b "고정 이름입니다";                chk $? "A12b Codex 고정 이름은 리뷰 턴에서 경고하지 않음"
eq "$(fv a12b MODEL)" "gpt-6.2-sol"             "A12b Codex 고정 이름 -m 전달"

# --- A13 Claude 성공 요약 (a12·a1c 실행기 실행의 stdout) ---
ab_out a12 "effort override: applied:high (source: tool-default)"; chk $? "A13 Claude effort 전달 → applied:high (source: tool-default)"
ab_out a1c "effort override: none/global";      chk $? "A13 Claude effort 미전달 → none/global"
! cat "$TMP"/ab/*/out | grep -q 'not-applicable'; chk $? "A13 not-applicable 표시 없음"

# --- A14 호출 환경의 TOOL_MODEL·TOOL_EFFORT 는 어댑터에 닿지 않음 (실행기 실행: 상속 환경 차단) ---
ab_reset; ab_models '{"version":1}'
ab_legacy codex
ab_run a14x spec-plan-review other TOOL_MODEL=x TOOL_EFFORT=y
ab_legacy claude
ab_run a14c spec-plan-review other TOOL_MODEL=x TOOL_EFFORT=y
ab_ran a14x codex && ! grep -qxE 'x|.*"y"|y' "$TMP/ab/a14x/args.codex";  chk $? "A14 Codex 인자에 상속값 x·y 없음"
ab_ran a14c claude && ! grep -qxE 'x|y' "$TMP/ab/a14c/args.claude";      chk $? "A14 Claude 인자에 상속값 x·y 없음"

# --- A16 옛 설정 파싱 실패 → 옛 값 모두 빠짐 ---
ab_reset
printf '{"default_priority":"codex","tools":{"codex":{"reasoning_effort":"high"}}}' > "$ISO_CFG/review-tools.json"
fn_run a16 codex spec-plan-review other
ab_err a16 "설정 파일 파싱 실패";               chk $? "A16 파싱 실패 경고"
fnone a16 EFFORT;                               chk $? "A16 파싱 실패 → effort 없음 (옛 키를 다시 읽지 않음)"

# --- A17 무효 칸 → 경고 후 넘기지 않음 (옛 키로 내려가지 않음) ---
ab_reset; ab_legacy claude '{"tools":{"claude":{"model":"sonnet"}}}'
ab_models '{"review":{"claude":{"model":"Opus"}}}'
fn_run a17 claude spec-plan-review other
ab_err a17 "값이 올바르지 않습니다: Opus";        chk $? "A17 무효 값 경고"
fnone a17 MODEL;                                chk $? "A17 무효 칸 → --model 없음 (옛 키 sonnet 아님)"

# --- A18 config.toml 작은따옴표 모델로 effort 변환 ---
ab_reset; ab_legacy codex; ab_toml "model = 'gpt-6-luna'"
ab_models '{"review":{"codex":{"effort":"ultra"}}}'
fn_run a18 codex spec-plan-review other
eq "$(fv a18 EFFORT)" "max"                     "A18 config.toml 의 luna 기준으로 ultra → max"
fnone a18 MODEL;                                chk $? "A18 모델 설정 없음 → -m 없음"
ab_err a18 "지원하지 않는 effort 'ultra'";       chk $? "A18 하향 경고"

# --- A15 jq 없음 → 설정을 쓰지 않음 (실행기 실행: jq 판정은 실행기가 턴 시작 때 한다) ---
# Codex 는 원인 불명 실패(FAKE_FAIL)로 함께 돌려 인자와 복구 안내 한 줄(A15b)을 한 실행에서 본다.
ab_reset; ab_legacy codex
ab_models '{"review":{"codex":{"model":"sol","effort":"high"},"claude":{"model":"haiku","effort":"high"}}}'
ab_run a15x spec-plan-review other PATH="$AB_BIN:$NOJQ" FAKE_FAIL=1
ab_noeff a15x;                                  chk $? "A15 jq 없음 → Codex effort 없음"
ab_noarg a15x codex "-m";                       chk $? "A15 jq 없음 → Codex -m 없음"
eq "$(ab_errn a15x 'jq가 설치되지 않아')" "1"       "A15 jq 경고 1번"
ab_err a15x "jq 가 없어";                       chk $? "A15b 복구 안내에 jq 가 없어"
ab_err a15x "config.toml";                      chk $? "A15b 복구 안내에 config.toml"
ab_run a15c spec-plan-review other PATH="$AB_BIN_CLAUDE:$NOJQ" RD_SELF_REVIEW_APPROVE=1
ab_noarg a15c claude "--model";                 chk $? "A15 jq 없음 → Claude --model 없음"
ab_noarg a15c claude "--effort";                chk $? "A15 jq 없음 → Claude --effort 없음"
# jq 없음 + 원인이 용량 부족(모델·effort 아님) → jq 안내 줄을 내지 않음 (D10 「표 대신」, T2-m1)
printf 'ERROR: model is at capacity\n' > "$TMP/a15n_capacity.log"
ab_run a15n spec-plan-review other PATH="$AB_BIN:$NOJQ" FAKE_LOG="$TMP/a15n_capacity.log"
ab_err a15n "용량 부족";                         chk $? "A15n 원인 용량 부족으로 분류"
! ab_err a15n "jq 가 없어";                     chk $? "A15n 원인이 모델·effort 가 아니면 jq 안내 없음"

# ============================================================
# 4c) 거부 시 복구 안내 (spec D10·model-select-to-config D11) — 넘긴 값이면 그 출처, default 칸이면 그 칸, 값이 없으면 도구 설정·models.json 안내
#     안내 문구는 fn_run 에 SEL_LOG=<오류 로그> 를 주어 함수로 본다. 안내 줄은 `    [모델] `·`    [effort] ` 로 시작한다.
#     실행기 실행은 R6(실패 분기의 원인 줄·안내 연결)과 R5·R7 의 「안내대로 다시 실행」 만 쓴다.
# ============================================================
echo "=== 거부 시 복구 안내 ==="
RV="$TMP/rv"; mkdir -p "$RV"
printf 'ERROR: reasoning_effort unknown variant\n' > "$RV/codex_effort.log"
printf 'ERROR: model not found\n' > "$RV/codex_model.log"
printf 'ERROR: model not found\nERROR: reasoning_effort unknown variant\n' > "$RV/codex_both.log"
printf '{"type":"result","is_error":true,"result":"Request failed"}\n' > "$RV/claude_unknown.log"
RV_CL_MODEL="${script_dir}/fixtures/claude_unrecognized_model.stream.log"
rv_sec() { grep -F "    [$2] " "$TMP/ab/$1/err"; }                  # rv_sec <이름> <모델|effort>
rv_has() { rv_sec "$1" "$2" | grep -qF -- "$3"; }                  # rv_has <이름> <모델|effort> <조각>

# --- R1 models.json 칸 출처 Codex effort 거부 ---
ab_reset; ab_legacy codex
ab_models '{"review":{"codex":{"effort":"high"}}}'
fn_run r1 codex spec-plan-review other SEL_LOG="$RV/codex_effort.log"
rv_has r1 effort "$MJ";                         chk $? "R1 effort 안내에 models.json 절대 경로"
rv_has r1 effort "review.codex.effort";         chk $? "R1 effort 안내에 review.codex.effort"
rv_has r1 effort "default 로 두면";              chk $? "R1 출처 칸을 default 로 두는 안내"
! rv_sec r1 모델 >/dev/null;                    chk $? "R1 effort 만 거부 → 모델 안내 없음"

# --- R4 Codex 모델 미전달 + 모델 거부 ---
ab_reset; ab_legacy codex
fn_run r4 codex spec-plan-review other SEL_LOG="$RV/codex_model.log"
rv_has r4 모델 "프로젝트는 모델을 넘기지 않았습니다"; chk $? "R4 프로젝트는 모델을 넘기지 않았습니다"
rv_has r4 모델 "$ABH/.codex/config.toml";        chk $? "R4 Codex 홈의 config.toml 경로"
rv_has r4 모델 "review.codex.model 에 계열 이름"; chk $? "R4 models.json 의 review.codex.model 안내"
! ab_err r4 "=default";                         chk $? "R4 =default 를 권하지 않음"

# --- R5 상위 칸(리뷰 종류별)의 default 가 아래 칸을 가림 + Codex effort 거부 → 그 칸을 가리킴, 안내대로 비우고 재실행 (F1, r5b 는 실행기 실행) ---
ab_reset; ab_legacy codex
ab_models '{"review":{"codex":{"effort":"high","review_types":{"spec-plan-review":{"effort":"default"}}}}}'
fn_run r5 codex spec-plan-review other SEL_LOG="$RV/codex_effort.log"
fnone r5 EFFORT;                                chk $? "R5 리뷰 종류별 default → effort 없음"
rv_has r5 effort "review.codex.review_types.spec-plan-review.effort 이 default 라 넘기지 않았습니다"; chk $? "R5 안내가 default 인 리뷰 종류별 칸을 가리킴"
! rv_has r5 effort "review.codex.effort 에 유효 값"; chk $? "R5 가려진 아래 칸(review.codex.effort)을 고치라고 하지 않음"
ab_models '{"review":{"codex":{"effort":"high","review_types":{"spec-plan-review":{"effort":null}}}}}'
ab_run r5b spec-plan-review other
ab_has r5b codex "-c $(EFF high)";              chk $? "R5 안내대로 그 칸을 비우고 다시 실행 → model_reasoning_effort=high 전달"

# --- R6 Claude 실측 모델 거부 + models.json 고정 이름 (실행기 실행: 실패 분기의 원인 줄과 안내 연결) ---
ab_reset; ab_legacy claude
ab_models '{"review":{"claude":{"model":"claude-nonexistent-zz9"}}}'
ab_run r6 spec-plan-review other FAKE_LOG="$RV_CL_MODEL"
ab_err r6 "원인(로그 끝 오류 줄 기준): 모델 없음"; chk $? "R6 원인 모델 없음"
rv_has r6 모델 "$MJ";                           chk $? "R6 모델 안내에 models.json 경로"
rv_has r6 모델 "review.claude.model";           chk $? "R6 모델 안내에 review.claude.model"
rv_has r6 모델 "default 로 두면";               chk $? "R6 출처 칸을 default 로 두는 안내"

# --- R7 Claude 원인 불명 + effort 미전달, 이어서 안내대로 재실행 (r7b 는 실행기 실행) ---
ab_reset; ab_legacy claude
fn_run r7 claude spec-plan-review other SEL_LOG="$RV/claude_unknown.log"
rv_has r7 effort "CLI 기본값";                  chk $? "R7 effort 안내에 CLI 기본값"
rv_has r7 effort "review.claude.effort 에 유효 값"; chk $? "R7 models.json 의 review.claude.effort 안내"
! rv_has r7 effort "/.claude";                  chk $? "R7 위치를 추측하지 않음 (~/.claude 없음)"
! rv_has r7 effort "settings.json";             chk $? "R7 위치를 추측하지 않음 (settings.json 없음)"
! rv_has r7 effort "=default";                  chk $? "R7 effort 안내에 =default 없음"
ab_models '{"review":{"claude":{"effort":"high"}}}'
ab_run r7b spec-plan-review other
ab_has r7b claude "--effort high";              chk $? "R7 안내대로 다시 실행 → --effort high"

# --- R8 Claude 원인 불명 + models.json effort 넘김 ---
ab_models '{"review":{"claude":{"effort":"high"}}}'
fn_run r8 claude spec-plan-review other SEL_LOG="$RV/claude_unknown.log"
rv_has r8 effort "$MJ";                         chk $? "R8 effort 안내에 models.json 경로"
rv_has r8 effort "review.claude.effort";        chk $? "R8 effort 안내에 review.claude.effort"
rv_has r8 effort "default 로 두면";              chk $? "R8 출처 칸을 default 로 두는 안내"

# --- R9 Claude 원인 불명 + models.json effort=default (넘기지 않음) ---
ab_models '{"review":{"claude":{"effort":"default"}}}'
fn_run r9 claude spec-plan-review other SEL_LOG="$RV/claude_unknown.log"
rv_has r9 effort "review.claude.effort 이 default 라 넘기지 않았습니다"; chk $? "R9 넘기지 않은 이유의 위치"
! rv_has r9 effort "=default";                  chk $? "R9 effort 안내에 =default 없음"

# --- R10 Codex 복합 오류(effort·model 후보) → 두 칸 모두 안내 ---
ab_reset; ab_legacy codex
ab_models '{"review":{"codex":{"model":"sol","effort":"ultra"}}}'
fn_run r10 codex spec-plan-review other SEL_LOG="$RV/codex_both.log"
rv_has r10 모델 "review.codex.model";           chk $? "R10 모델 안내에 review.codex.model"
rv_has r10 effort "review.codex.effort";        chk $? "R10 effort 안내에 review.codex.effort"
ab_reset

# ============================================================
# 5) B·C 인라인 상태 표시 (AC 23) — 부모 표시와 프롬프트 식별자가 정확히 일치해야 한다
# ============================================================
echo "=== 인라인 상태 표시 5 케이스 ==="
IR="$TMP/inline"; mkdir -p "$IR/sess/turns" "$IR/rd-workflow/docs/prompts/review" "$IR/rd-workflow/docs/flows"
printf '# S\n\n## Status\nawaiting-reviewer\n' > "$IR/sess/SESSION.md"
printf '# C\n\n## Open Issues\n- 없음\n'       > "$IR/sess/CHECKPOINT.md"
printf '# U\n\n## Question For User\n-\n'      > "$IR/sess/USER_ACTION.md"
printf '# T\n\n본문\n'                          > "$IR/sess/turns/001_claude.md"
printf '리뷰 기준 본문\n'                       > "$IR/rd-workflow/docs/prompts/review/spec_review.md"
{ i=0; while [ $i -lt 300 ]; do printf 'filler %s ------------------------------------------------\n' "$i"; i=$((i+1)); done; } \
  > "$IR/rd-workflow/docs/flows/FILE_BASED_REVIEW_PIPELINE.md"

PIPE_REL='rd-workflow/docs/flows/FILE_BASED_REVIEW_PIPELINE.md'
CRIT_REL='rd-workflow/docs/prompts/review/spec_review.md'

gen_inline_raw() { # gen_inline_raw <출력> <review_type> <cap> → 부모 표시 줄 원문
  (
    source "${script_dir}/review_common.sh" 2>/dev/null
    set +e
    PROJECT_ROOT="$IR" REVIEW_PROMPT_INLINE_MAX_BYTES="$3" \
      build_review_prompt "$1" \
        sess sess/SESSION.md sess/CHECKPOINT.md sess/USER_ACTION.md \
        sess/turns/001_claude.md sess/turns/002_reviewer.md \
        "$2" TARGET.md goal 20 002 2>&1 1>/dev/null
  )
}
# 누적 바이트는 fixture 내용에 따라 변하므로, 식별자·원인 비교에서는 그 절만 떼어낸다.
# 바이트 표시 자체의 형식·cap 일치는 아래에서 따로 검증한다.
gen_inline() { gen_inline_raw "$@" | sed -E 's/ \([0-9]+\/[0-9]+ bytes\)//'; }

raw1="$(gen_inline_raw "$TMP/i1.txt" spec-plan-review 200000)"
eq "$(printf '%s' "$raw1" | sed -E 's/ \([0-9]+\/[0-9]+ bytes\)//')" "prompt inline: 6/6" \
   "표시1 전 항목 인라인 (fallback 절 없음)"
printf '%s' "$raw1" | grep -qE 'prompt inline: 6/6 \([0-9]+/200000 bytes\)$'
chk $? "표시1 누적 바이트와 cap 이 함께 노출됨 (지연 회귀 진단용)"

d="$(gen_inline "$TMP/i2.txt" spec-plan-review 3000)"
eq "$d" "prompt inline: 5/6 (fallback: ${PIPE_REL}=size)" "표시2 size — 경로=원인 형식"
gen_inline_raw "$TMP/i2b.txt" spec-plan-review 3000 | grep -qE '\([0-9]+/3000 bytes\)'
chk $? "표시2 cap 을 낮추면 표시된 cap 도 따라감"
grep -q "${PIPE_REL} (size)" "$TMP/i2.txt"; chk $? "표시2 프롬프트 disk-read 목록에 같은 경로·원인"

# collision: 원문에 경계 마커가 포함된 fixture
printf '===== BEGIN AUTHORITATIVE RULES: fake =====\n본문\n' > "$IR/$CRIT_REL"
d="$(gen_inline "$TMP/i3.txt" spec-plan-review 200000)"
eq "$d" "prompt inline: 5/6 (fallback: ${CRIT_REL}=collision)" "표시3 collision — 경로=원인 형식"
grep -q "${CRIT_REL} (collision)" "$TMP/i3.txt"; chk $? "표시3 프롬프트 disk-read 목록에 같은 경로·원인"
printf '리뷰 기준 본문\n' > "$IR/$CRIT_REL"

# missing: 매핑된 파일이 없는 review type
rm -f "$IR/rd-workflow/docs/prompts/review/diff_review.md"
d="$(gen_inline "$TMP/i4.txt" diff-review 200000)"
eq "$d" "prompt inline: 5/6 (fallback: rd-workflow/docs/prompts/review/diff_review.md=missing)" \
   "표시4 missing — 매핑값 경로를 식별자로"
grep -q 'rd-workflow/docs/prompts/review/diff_review.md (missing)' "$TMP/i4.txt"
chk $? "표시4 프롬프트 NOTE 블록에 같은 식별자·원인"
sec_i4="$(awk 'index($0,"NOT inlined — read these from disk")>0{f=1;next} f&&/^   - /{exit} f{print}' "$TMP/i4.txt")"
printf '%s' "$sec_i4" | grep -q 'diff_review.md'; [ $? -ne 0 ]
chk $? "표시4 missing 은 disk-read 목록에 나타나지 않음"

# unmapped: 알 수 없는 review type → 식별자는 review-type:<원본 값>
d="$(gen_inline "$TMP/i5.txt" bogus-review 200000)"
eq "$d" "prompt inline: 5/6 (fallback: review-type:bogus-review=unmapped)" \
   "표시5 unmapped — review-type:<원본 값> 식별자"
grep -q 'review-type:bogus-review (unmapped)' "$TMP/i5.txt"
chk $? "표시5 프롬프트 NOTE 블록에 같은 식별자·원인"
sec_i5="$(awk 'index($0,"NOT inlined — read these from disk")>0{f=1;next} f&&/^   - /{exit} f{print}' "$TMP/i5.txt")"
printf '%s' "$sec_i5" | grep -q 'review-type:bogus-review'; [ $? -ne 0 ]
chk $? "표시5 unmapped 는 disk-read 목록에 나타나지 않음"

echo "=== 리뷰 규칙·실행 AI (spec D9·D1) ==="

# rr <models.json 본문> <tool> <exec-path> <리뷰 종류> [<tier> <줄> <파일> <content>] → "모델값|모델근거|effort값|effort근거" (경고는 $TMP/ms.err)
rr() {
  local f; f="$(mj rr "$1")"; shift
  ( export HOME="$MSH" RD_MODELS_CONFIG="$f"; source "$MS"; ms_resolve_review "$@"
    printf '%s|%s|%s|%s' "$MS_MODEL_VALUE" "$MS_MODEL_BASIS" "$MS_EFFORT_VALUE" "$MS_EFFORT_BASIS" ) 2>"$TMP/ms.err"
}
RJ='{"review":{"codex":{"model":"gpt-6.1-sol","effort":"low","small_task_effort":"medium","review_types":{"diff-review":{"effort":"high"}},"rules":[
 {"when":{"review_type":"diff-review","tier":"full","min_changed_lines":800},"effort":"xhigh"},
 {"when":{"content":"docs-only"},"model":"gpt-6.2-sol","effort":"low"},
 {"effort":"medium"}]}}}'
eq "$(rr "$RJ" codex other diff-review full 900 3 code)" "gpt-6.1-sol|tool-default|xhigh|rules[0] (review_type=diff-review, tier=full, changed_lines>=800)" "규칙 순서 — 조건이 모두 맞는 첫 규칙이 effort 를 정함"
eq "$(rr "$RJ" codex other diff-review full 100 3 docs-only)" "gpt-6.2-sol|rules[1] (content=docs-only)|low|rules[1] (content=docs-only)" "첫 규칙은 줄 수가 모자라 건너뛰고 둘째 규칙이 모델·effort 를 정함"
eq "$(rr "$RJ" codex other diff-review standard 900 3 code)" "gpt-6.1-sol|tool-default|medium|rules[2] (조건 없음)" "조건 없는 규칙은 늘 맞음 — 모델은 규칙이 정하지 못하므로 도구 기본"
eq "$(rr "$RJ" codex other spec-plan-review full 900 3 docs-only)" "gpt-6.1-sol|tool-default|medium|rules[2] (조건 없음)" "diff 크기·content 조건 규칙은 spec-plan-review 에서 맞지 않음"
eq "$(rr '{"review":{"codex":{"model":"gpt-6.1-sol","effort":"low","small_task_effort":"medium","review_types":{"diff-review":{"effort":"high"}}}}}' codex small-task diff-review full 900 3 code)" \
   "gpt-6.1-sol|tool-default|medium|small_task_effort" "rules 가 없으면 옛 키 그대로(small_task_effort)"
eq "$(rr '{"review":{"codex":{"effort":"low","review_types":{"diff-review":{"effort":"high"}}}}}' codex other diff-review)" "|cli-default|high|review_types" "rules 가 없으면 옛 키 그대로(review_types), 모델은 CLI 기본"
eq "$(rr '{"review":{"agy":{"model":"gemini-4-neon-high","effort":"max","rules":[{"when":{"tier":"standard"},"effort":"none"}]}}}' agy other diff-review standard 5 1 code)" \
   "gemini-4-neon-high|tool-default|none|rules[0] (tier=standard)" "agy — 모델 이름·effort none 을 받음"
eq "$(rr '{"review":{"agy":{"effort":"ultra"}}}' agy other diff-review)" "|cli-default||cli-default" "agy 는 ultra 를 받지 않음"
has_err "review.agy.effort"; chk $? "agy 잘못된 effort 경고"
out="$(rr '{"review":{"codex":{"effort":"low","rules":[{"when":{"bogus":1},"effort":"high"},{"effort":"nope"},{"when":{"min_changed_lines":"x"},"effort":"high"},{"effort":"medium"}]}}}' codex other diff-review full 9 1 code)"
eq "$out" "|cli-default|medium|rules[3] (조건 없음)" "잘못된 규칙(모르는 키·값 오류)은 건너뛰고 다음 규칙을 씀"
has_err "rules[0]" && has_err "rules[1]" && has_err "rules[2]"; chk $? "잘못된 규칙마다 경고"

# review_content
RC='{"review_content":{"docs_patterns":["*.md","docs/**"]}}'
f="$(mj rc "$RC")"
eq "$( ( export HOME="$MSH" RD_MODELS_CONFIG="$f"; source "$MS"; ms_review_content README.md docs/a/b.txt ) 2>/dev/null )" "docs-only" "모든 경로가 문서 패턴이면 docs-only"
eq "$( ( export HOME="$MSH" RD_MODELS_CONFIG="$f"; source "$MS"; ms_review_content README.md src/a.sh ) 2>/dev/null )" "code" "하나라도 패턴 밖이면 code"

# 실행 AI
sag() { # sag <models.json 본문|-> <플래그> [VAR=값...] → "agent|src|model|effort"
  local body="$1" flag="$2" f; shift 2
  if [ "$body" = "-" ]; then f="$TMP/no_models.json"; else f="$(mj sag "$body")"; fi
  ( export HOME="$MSH" RD_MODELS_CONFIG="$f"; unset RD_SESSION_AGENT; for kv in "$@"; do export "$kv"; done
    source "$MS"; ms_resolve_session_agent "$flag" "$TMP"; rc=$?
    printf '%s|%s|%s|%s|%s' "$MS_SAG_AGENT" "$MS_SAG_SRC" "$MS_SAG_MODEL_ARG" "$MS_SAG_EFFORT_ARG" "$rc" ) 2>"$TMP/ms.err"
}
SJ='{"session":{"agent":"codex","codex":{"model":"sol","effort":"high"}}}'
eq "$(sag - "")" "claude|default|||0" "session.agent 우선순위 — 아무것도 없으면 claude"
eq "$(sag "$SJ" "")" "codex|file|gpt-6.2-sol|high|0" "session.agent 우선순위 — models.json (계열 해석·effort)"
eq "$(sag "$SJ" "" RD_SESSION_AGENT=claude)" "claude|env|||0" "session.agent 우선순위 — 환경 변수가 파일을 이김"
eq "$(sag "$SJ" claude RD_SESSION_AGENT=codex)" "claude|flag|||0" "session.agent 우선순위 — 플래그가 환경 변수를 이김"
eq "$(sag "$SJ" gemini)" "claude|default|||1" "gemini 는 거부(rc 1)"
has_err "범위 밖"; chk $? "거부 안내에 범위 밖 문구"

echo "=== 구현 subagent 칸 ==="; subagent_cli_case

echo "=== 예시 복사 ==="
example_copy_case "${RD_TEST_TREE:-$(cd "${script_dir}/../.." && pwd)}"

finish
