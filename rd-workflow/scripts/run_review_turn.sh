#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(cd "${script_dir}/../.." && pwd)"
cd "${project_root}"

source "${script_dir}/review_common.sh"
# rd_resolve_commit_oid (저장소 native full OID resolve) 를 쓰기 위해 로드합니다 (§3.2.1).
# **조건부 로드**입니다 — 이 스크립트만 복사해 쓰는 격리 fixture 가 있어서(예:
# test_review_effort_override.sh 의 iso fixture) 무조건 source 하면 그 경로가 죽습니다.
# 대신 실제로 필요할 때(reviewed OID 가 있는 diff-review 세션) 함수 부재를 fail-closed 로
# 판정합니다 — resnapshot_review_head 참조.
if [[ -f "${script_dir}/_state_common.sh" ]]; then
  source "${script_dir}/_state_common.sh"
fi
# 리뷰 대상 문자열·완전성 검사. 같은 이유로 조건부 로드이며, 함수가 없으면 호출 자리가 fail-closed 로 막습니다.
if [[ -f "${script_dir}/_submodule_common.sh" ]]; then
  source "${script_dir}/_submodule_common.sh"
fi
# 리뷰어 모델·effort 선택 함수(ms_*) — 무조건 로드합니다. 실행기를 복제하는 fixture 는 이 파일도 함께 복사합니다.
source "${script_dir}/model_select.sh"
PROJECT_ROOT="$project_root"

# turn_limit은 session 검증 후 SESSION.md에서 읽음 (source-of-truth).
# 변수는 read_session_turn_limit 호출 시점에 설정.

usage() {
  cat <<'EOF' >&2
사용법:
  bash rd-workflow/scripts/run_review_turn.sh <session-path>
  bash rd-workflow/scripts/run_review_turn.sh <session-path> --reopen "<사유>"
  bash rd-workflow/scripts/run_review_turn.sh <session-path> --decision "<사용자 결정>"
  bash rd-workflow/scripts/run_review_turn.sh <session-path> --override "<결정한 사람> — <그 사람이 한 말>"
  bash rd-workflow/scripts/run_review_turn.sh --converged <session-path>   (보통은 rd review converged <session-path> 로 부릅니다)
  (턴 한도에 도달한 세션은 --decision·--reopen 실행이나 옵션 없는 Author 턴 전환 실행에 --extend-turns <N> 을 붙입니다. --override 와는 함께 쓰지 않습니다)

--reopen: 이의 없음으로 수렴해 awaiting-user 로 끝난 세션을 다시 열어 재확인 Reviewer 턴을 돌립니다.
  먼저 바뀐 내용을 적은 Author 턴(turns/NNN_author.md)을 씁니다. 사유는 SESSION 의 Reopen History 에 남습니다.
  미해결 이의가 남은 세션(사람 답을 기다리는 세션)과 closed 세션은 다시 열지 않습니다.
--decision: 미해결 이의가 남아 awaiting-user 로 멈춘 세션에 사람이 결정한 뒤 이어 갑니다.
  먼저 결정을 반영한 Author 턴을 씁니다. 결정은 SESSION 의 Reopen History 와 USER_ACTION.md 의
  ## User Decision 에 남고, 이어서 Reviewer 턴을 돌립니다.
--converged: 리뷰 세션의 종결 판정만 합니다. 종결이면 "converged" 를 내고 exit 0, 아니면 "pending<TAB>사유" 를 내고 exit 1 입니다.
  리뷰어 후보가 둘 이상이면 같은 대상에서 아직 이의 없음을 내지 않은 후보의 확인 턴이 남은 세션이 pending 입니다.
--override: 사람이 남은 이의를 덮고 종결하기로 정했을 때 씁니다. Closure Reason 을 user-override 와
  '근거: <오늘 날짜> <입력>' 줄로 쓰고 Status 를 closed 로 바꿉니다. Reviewer 턴은 돌리지 않습니다.
--extend-turns <N>: 턴 한도에 도달한 세션의 한도를 N 턴 늘리고 Reviewer 턴을 이어 돌립니다. 한도에 도달하지 않은 세션과
  --override(종결) 에는 쓰지 않습니다.

판정 턴: Reviewer 4회째부터 이의가 남거나 Author 가 「범위 밖 요청」 한 이의가 아직 열려 있으면, Reviewer 턴 뒤에
  판정 턴이 자동으로 돕니다(옵션 없음). 끄려면 rd-workflow/config/models.json 에 "judge": {"enabled": false} 를 적습니다.
  herdr pane 안에서 실행하면 판정이 도는 동안 그 과정을 옆 pane 에 보이고 판정이 끝나면 닫습니다(무인 실행·herdr 밖에서는
  뜨지 않음). 보이지 않게 하려면 RD_JUDGE_PANE=0 을 붙여 실행합니다.

병렬 첫 리뷰: full 등급 spec/plan review·final diff review 의 첫 Reviewer 턴은 rd-workflow/config/models.json 의 parallel_review
  칸에 적은 리뷰어 자리들이 동시에 독립으로 리뷰하고, 그 턴의 리뷰어가 Reviewer 턴 하나로 합칩니다(옵션 없음. 칸이 없으면 꺼짐).
  herdr pane 안에서 실행하면 자리마다 pane 에 과정을 보이고 끝나면 닫습니다. 한 번만 끄려면 RD_PARALLEL_REVIEW=0, pane 만 끄려면
  RD_PARALLEL_PANE=0 을 붙여 실행합니다. 지금 설정은 bash rd-workflow/scripts/model_select.sh show parallel 로 봅니다.

예:
  bash rd-workflow/scripts/run_review_turn.sh rd-workflow-workspace/handoffs/review_pipeline/20260313_120000_1200-image-compression-spec-plan-review
  bash rd-workflow/scripts/run_review_turn.sh rd-workflow-workspace/handoffs/review_pipeline/20260313_120000_final-diff-review --reopen "기록 커밋에서 gitlink 가 바뀜"
  bash rd-workflow/scripts/run_review_turn.sh rd-workflow-workspace/handoffs/review_pipeline/20260313_120000_final-diff-review --decision "F5 는 값 복구 후 재확인"
  bash rd-workflow/scripts/run_review_turn.sh rd-workflow-workspace/handoffs/review_pipeline/20260313_120000_final-diff-review --decision "F2 는 범위 밖으로 둠" --extend-turns 6
EOF
}

# --- 설정 경로 (단일 변수, 모든 config 조회에 공유) ---
CONFIG_FILE="${REVIEW_TOOLS_CONFIG:-${project_root}/rd-workflow/config/review-tools.json}"
review_type=""   # load_review_config가 설정 — set -u 방어용 전역 초기화

# --- 설정 로드 (통합 파싱 — spec §2 결정 3) ---
# review-tools.json 을 프로세스당 jq 정확히 최대 1회 호출로 파싱한다.
# 출력 형식: TSV(key<TAB>value) — 값 내 '='·공백이 있어도 경계가 보존된다 (jq @tsv).
# null 필드는 문자열 "null" 로, missing 필드는 행 자체 부재로 구분된다 (현행 has($f) 계약 보존).
# jq 부재 또는 JSON 손상 시 기본값으로 fallback — 별도 유효성 검사 호출 없음.
# 같은 호출이 옛 모델·effort 키(model_select.sh 의 MS_JQ_LEGACY_REVIEW)도 찾아 `legacy` 행으로 낸다.
# 옛 키는 적용하지 않고 턴 시작 때 models.json 으로 옮기라고 알린다.
REVIEW_CFG_KV=""
# jq 가 없으면 1. 이 실행은 models.json·review-tools.json 을 쓰지 않는다 (spec D6).
REVIEW_JQ_MISSING=0

load_review_config_once() {
  PRIORITY="codex claude"
  REVIEW_CFG_KV=""

  # jq 판정은 설정 파일 존재와 상관없이 턴 시작 때 한 번 한다 (spec D6).
  if ! ms_jq_available; then
    REVIEW_JQ_MISSING=1
    echo "⚠️  jq가 설치되지 않아 기본 설정을 사용합니다." >&2
    echo "    설정 파일을 적용하려면: brew install jq" >&2
    return 0
  fi

  if ! [[ -f "$CONFIG_FILE" ]]; then
    return 0
  fi

  # TSV(key<TAB>value). null 필드는 "null" 문자열, missing 필드는 행 부재다.
  local kv p mp old new
  if ! kv="$(jq -r --arg rt "$review_type" '
    ( [ "priority", (((.overrides // {})[$rt].priority // .default_priority) | join(" ")) ] | @tsv ),
    ( (.tools // {}) | to_entries[] | .key as $t | .value | to_entries[]
      | [ "tool.\($t).\(.key)", (.value | tostring) ] | @tsv ),
    '"$MS_JQ_LEGACY_REVIEW" "$CONFIG_FILE" 2>/dev/null)"; then
    echo "⚠️  설정 파일 파싱 실패: $CONFIG_FILE" >&2
    echo "    기본 설정으로 진행합니다: codex → claude" >&2
    return 0
  fi
  mp="$(ms_models_path)"
  while IFS=$'\t' read -r p old new; do
    if [[ "$p" == "legacy" ]]; then echo "⚠️  ${CONFIG_FILE} 의 ${old} 는 읽지 않습니다 — ${mp} 의 ${new} 으로 옮기십시오." >&2; fi
  done <<<"$kv"
  REVIEW_CFG_KV="$(printf '%s\n' "$kv" | awk -F'\t' '$1 != "legacy"')"
  [[ -n "$REVIEW_CFG_KV" ]] || return 0
  p="$(printf '%s\n' "$REVIEW_CFG_KV" | awk -F'\t' '$1=="priority"{print $2; exit}')"
  [[ -n "$p" ]] && PRIORITY="$p"
  return 0
}

# load_review_config — 기존 호출자(L118)와의 인터페이스 유지.
# review_type 을 전역 변수로 노출 후 통합 파싱 함수를 위임한다.
load_review_config() {
  review_type="${1:-}"
  load_review_config_once
}

# available_review_tools — 이 설치에 어댑터가 있는 리뷰 도구 이름을 「·」 로 이어 낸다(없으면 「없음」).
available_review_tools() {
  local f out=""
  for f in "${script_dir}"/adapter_*.sh; do
    [[ -f "$f" ]] || continue
    f="${f##*/adapter_}"; f="${f%.sh}"
    out="${out:+${out}·}${f}"
  done
  printf '%s' "${out:-없음}"
}

# --- 도구별 설정 조회 ---
# 시그니처·null/missing 계약 불변 — 내부만 REVIEW_CFG_KV 조회로 교체.
# jq 재호출 없음 (spec AC 3).
# null 필드: REVIEW_CFG_KV 에 "null" 문자열로 저장 → 기본값 반환.
# missing 필드: 행 부재 → awk 출력 없음 → 빈 값 → 기본값 반환.
get_tool_config() {
  local tool_name="$1"
  local field="$2"
  local default_val="$3"

  if [[ -n "${REVIEW_CFG_KV:-}" ]]; then
    local val
    val="$(printf '%s\n' "$REVIEW_CFG_KV" \
      | awk -F'\t' -v k="tool.${tool_name}.${field}" '$1==k{print $2; exit}')"
    if [[ "$val" != "null" && -n "$val" ]]; then
      printf '%s' "$val"
      return
    fi
    printf '%s' "$default_val"
    return
  fi

  # jq 부재 또는 파싱 실패 시 fallback (REVIEW_CFG_KV 가 비어있는 경우)
  printf '%s' "$default_val"
}

# === A: 리뷰어 모델·effort 선택 (call-site-model-effort-selection, spec D4·D5) ===
# 모델은 models.json 에서 고른 경우에만 넘기고, 없으면 도구 자체 설정
# (Codex: ~/.codex/config.toml, Claude: CLI 기본값)을 따른다.
# 해석은 도구 루프 안에서 도구마다 ms_resolve_review 로 한다. 아래 전역은 현재 도구의 결과다.
MODEL_VALUE=""       # 빈 값이면 미전달
MODEL_RAW=""         # 찾은 원래 값 (계열 이름·default 등). 못 찾았으면 빈 값
MODEL_SOURCE="cli-default"
MODEL_ORIGIN="cli-default"
MODEL_BASIS="cli-default"   # rules[N] (조건 요약) | small_task_effort | review_types | tool-default | cli-default
EFFORT_BASIS="cli-default"
SEL_TIER=""; SEL_LINES=""; SEL_FILES=""; SEL_CONTENT=""   # 규칙 판정 입력 (compute_selection_inputs)
EFFORT_VALUE=""      # 빈 값이면 미전달 = 도구 자체 설정을 따름
EFFORT_RAW=""
EFFORT_SOURCE="global"
EFFORT_ORIGIN="cli-default"

# SESSION.md 의 `## Review Scope` 에서 execution-path 를 읽는다.
# 섹션·필드 부재(init_review_pipeline.sh 직접 호출로 만든 legacy 세션)나
# 인식 불가 값은 unknown 으로 흡수되어 effort 가 적용되지 않는다 (AC 8).
read_execution_path() {
  local session_file="$1" v=""
  if [[ -f "$session_file" ]]; then
    v="$(awk '
      /^## Review Scope/ { f=1; next }
      f && /^## / { exit }
      f && /^- execution-path:/ {
        sub(/^- execution-path:[ \t]*/, ""); sub(/[ \t]+$/, ""); print; exit
      }' "$session_file")"
  fi
  case "$v" in
    small-task|other) printf '%s' "$v" ;;
    *)                printf 'unknown' ;;
  esac
}

# resolve_review_selection <tool> <execution-path> <리뷰 종류>
# Codex·Claude·agy 는 ms_resolve_review 결과를 실행기 전역(MODEL_*·EFFORT_*·*_BASIS)으로 옮긴다.
# 규칙 판정에 쓰는 tier·바뀐 줄·바뀐 파일·content 는 전역 SEL_* 로 받는다(compute_selection_inputs).
# 경고(하향·해석 실패·무효 값)는 ms_resolve_review 가 stderr 로 직접 낸다 — 모두 실행 줄 앞에 온다.
# 그 밖의 도구(adapter-interface.md 로 추가한 어댑터)는 어댑터 계약대로 review-tools.json 의
# tools.<도구>.model 만 그대로 넘기고 effort 는 넘기지 않는다.
resolve_review_selection() {
  local tool="$1" exec_path="$2" rt="$3" other
  case "$tool" in
    codex|claude|agy) ;;
    *)
      MODEL_VALUE=""; MODEL_RAW=""; MODEL_SOURCE="cli-default"; MODEL_ORIGIN="cli-default"; MODEL_BASIS="cli-default"
      EFFORT_VALUE=""; EFFORT_RAW=""; EFFORT_SOURCE="global"; EFFORT_ORIGIN="cli-default"; EFFORT_BASIS="cli-default"
      other="$(get_tool_config "$tool" model "")"
      if [[ -n "$other" ]]; then
        MODEL_VALUE="$other"; MODEL_RAW="$other"; MODEL_SOURCE="review-tools.json"; MODEL_BASIS="tool-default"
        MODEL_ORIGIN="file:${CONFIG_FILE}#tools.${tool}.model"
      fi
      return 0 ;;
  esac
  ms_resolve_review "$tool" "$exec_path" "$rt" "${SEL_TIER:-}" "${SEL_LINES:-}" "${SEL_FILES:-}" "${SEL_CONTENT:-}"
  MODEL_VALUE="$MS_MODEL_VALUE"; MODEL_RAW="$MS_MODEL_RAW"; MODEL_SOURCE="$MS_MODEL_SOURCE"; MODEL_ORIGIN="$MS_MODEL_ORIGIN"; MODEL_BASIS="$MS_MODEL_BASIS"
  EFFORT_VALUE="$MS_EFFORT_VALUE"; EFFORT_RAW="$MS_EFFORT_RAW"; EFFORT_SOURCE="$MS_EFFORT_SOURCE"; EFFORT_ORIGIN="$MS_EFFORT_ORIGIN"; EFFORT_BASIS="$MS_EFFORT_BASIS"
  return 0
}

# _selection_source <단계> <위치> <원래 값> <넘긴 값> → 실행 줄의 source 칸 (spec D7)
# 「단계 · 위치」. 값을 찾았지만 넘기지 않았으면(default·해석 실패) ` = <원래 값>` 을 붙인다.
_selection_source() {
  local stage="$1" origin="$2" raw="$3" val="$4" out
  if [[ -z "$origin" || "$origin" == "$stage" ]]; then out="$stage"; else out="${stage} · ${origin}"; fi
  if [[ -z "$val" && -n "$raw" ]]; then out="${out} = ${raw}"; fi
  printf '%s' "$out"
}

# format_selection_line <tool> → `리뷰 도구: … / 모델 요청: … / effort 시도: …` (spec D7)
format_selection_line() {
  local tool="$1" mshow eshow tail=""
  if [[ -z "$MODEL_VALUE" ]]; then mshow="none"
  elif [[ -n "$MODEL_RAW" && "$MODEL_RAW" != "$MODEL_VALUE" ]]; then mshow="${MODEL_RAW}→${MODEL_VALUE}"
  else mshow="$MODEL_VALUE"; fi
  [[ "$MODEL_SOURCE" == "unresolved" ]] && tail=" — CLI 기본값으로 실행"
  eshow="${EFFORT_VALUE:-none}"
  printf '리뷰 도구: %s / 모델 요청: %s (source: %s)%s / effort 시도: %s (source: %s)' \
    "$tool" "$mshow" "$(_selection_source "$MODEL_SOURCE" "$MODEL_ORIGIN" "$MODEL_RAW" "$MODEL_VALUE")" "$tail" \
    "$eshow" "$(_selection_source "$EFFORT_SOURCE" "$EFFORT_ORIGIN" "$EFFORT_RAW" "$EFFORT_VALUE")"
}

# _origin_text <위치> → 안내에 쓰는 위치 표기. env:<변수> → 「환경 변수 <변수>」, file:<경로>#<칸> → 「<경로> 의 <칸>」
_origin_text() {
  case "$1" in
    env:*)  printf '환경 변수 %s' "${1#env:}" ;;
    file:*) local r="${1#file:}"; printf '%s 의 %s' "${r%#*}" "${r##*#}" ;;
    *)      printf '%s' "$1" ;;
  esac
}

# _selection_recovery_field <tool> <모델|effort> → 그 칸의 복구 안내 (stderr, spec D10 표·model-select-to-config D11)
# 세 경우로 나눈다. 넘긴 값이 있으면 그 출처 칸을, 출처 칸이 default 라 넘기지 않았으면 그 칸을 가리킨다
# (small-task·리뷰 종류별 칸의 default 가 아래 칸을 가린 경우 포함 — 아래 칸을 고치라고 하지 않는다).
# 어느 칸에도 값이 없으면 도구 자체 설정과 models.json 의 칸을 안내한다.
_selection_recovery_field() {
  local tool="$1" label="$2" val raw origin src p shown field
  if [[ "$label" == "모델" ]]; then
    val="$MODEL_VALUE"; raw="$MODEL_RAW"; origin="$MODEL_ORIGIN"; src="$MODEL_SOURCE"; field=model
  else
    val="$EFFORT_VALUE"; raw="$EFFORT_RAW"; origin="$EFFORT_ORIGIN"; src="$EFFORT_SOURCE"; field=effort
  fi
  p="    [${label}] "
  if [[ -n "$val" ]]; then
    shown="$val"
    [[ -n "$raw" && "$raw" != "$val" ]] && shown="${raw}→${val}"
    echo "${p}이번 호출에 넘긴 값: ${shown} (출처: $(_origin_text "$origin"))" >&2
    echo "${p}$(_origin_text "$origin") 를 고치거나 default 로 두면 다음 실행부터 이 인자를 넘기지 않습니다." >&2
    return 0
  fi
  if [[ "$origin" == file:* && "$raw" == "default" ]]; then
    echo "${p}$(_origin_text "$origin") 이 default 라 넘기지 않았습니다 — 그 칸에 유효 값을 넣거나 칸을 지우면(null) 아래 칸이 적용됩니다." >&2
    return 0
  fi
  if [[ "$src" == "unresolved" ]]; then
    echo "${p}$(_origin_text "$origin") 의 계열 '${raw}' 을 모델 목록($(ms_codex_home)/models_cache.json)에서 찾지 못해 넘기지 않았습니다 — 목록을 확인하거나 그 칸에 고정 이름을 넣으십시오." >&2
  fi
  if [[ "$tool" == "codex" && "$label" == "모델" ]]; then
    echo "${p}프로젝트는 모델을 넘기지 않았습니다. Codex 는 $(ms_codex_home)/config.toml 의 model 을 씁니다 — 그 값을 확인하거나 $(ms_models_path) 의 review.codex.model 에 계열 이름(예: sol)을 넣으십시오." >&2
  elif [[ "$tool" == "codex" ]]; then
    echo "${p}프로젝트는 effort 를 넘기지 않았습니다. Codex 는 $(ms_codex_home)/config.toml 의 model_reasoning_effort 를 씁니다 — 그 값을 확인하거나 $(ms_models_path) 의 review.codex.effort 에 유효 값(low·medium·high·xhigh·max·ultra)을 넣으십시오." >&2
  elif [[ "$tool" == "agy" && "$label" == "모델" ]]; then
    echo "${p}프로젝트는 모델을 넘기지 않았습니다 (CLI 기본값). $(ms_models_path) 의 review.agy.model 에 모델 이름을 넣으십시오 — 모델이 비면 모델 계열을 알 수 없어 리뷰어로 쓰지 않습니다." >&2
  elif [[ "$tool" == "agy" ]]; then
    echo "${p}프로젝트는 effort 를 넘기지 않았습니다 (CLI 기본값). $(ms_models_path) 의 review.agy.effort 에 유효 값(none·low·medium·high·xhigh·max)을 넣을 수 있습니다." >&2
  elif [[ "$label" == "모델" ]]; then
    echo "${p}프로젝트는 모델을 넘기지 않았습니다 (CLI 기본값). $(ms_models_path) 의 review.claude.model 에 별칭(opus·sonnet·haiku·fable)을 넣을 수 있습니다." >&2
  else
    echo "${p}프로젝트는 effort 를 넘기지 않았습니다 (CLI 기본값). $(ms_models_path) 의 review.claude.effort 에 유효 값(low·medium·high·xhigh·max)을 넣을 수 있습니다." >&2
  fi
  return 0
}

# print_selection_recovery <tool> <분류 출력> → 모델·effort 거부 시 복구 안내 (stderr, spec D10)
# 분류 출력은 일반 실패 경로에서 한 번 구한 classify_adapter_failure_cause 결과다(다시 분류하지 않는다).
# 키 목록에 model 이 있으면 모델 칸, effort 가 있으면 effort 칸, 원인 불명이면 두 칸 모두 안내한다.
# jq 가 없어 설정·환경 변수를 쓰지 않은 실행은 표 대신 한 줄을 낸다(환경 변수 덮어쓰기를 권하지 않는다).
print_selection_recovery() {
  local tool="$1" cause="$2" kind keys want_model=0 want_effort=0
  kind="${cause%% *}"
  keys=",${cause#* },"
  case "$keys" in *,model,*) want_model=1 ;; esac
  case "$keys" in *,effort,*) want_effort=1 ;; esac
  if [[ "$kind" == "unknown" ]]; then want_model=1; want_effort=1; fi
  [[ "$want_model" -eq 1 || "$want_effort" -eq 1 ]] || return 0
  case "$tool" in
    codex|claude|agy) ;;
    *)
      # 다른 도구는 effort 를 넘기지 않는다. 넘긴 모델이 있을 때만 그 출처를 알린다.
      if [[ "$want_model" -eq 1 && -n "$MODEL_VALUE" ]]; then
        echo "    모델 복구 안내 (${tool}): 이번 호출에 넘긴 값 ${MODEL_VALUE} (출처: $(_origin_text "$MODEL_ORIGIN")) — 그 칸을 고치거나 null 로 비우면 CLI 기본값으로 실행합니다." >&2
      fi
      return 0 ;;
  esac
  if [[ "$REVIEW_JQ_MISSING" -eq 1 ]]; then
    echo "    jq 가 없어 models.json·review-tools.json 을 적용하지 않았습니다 — jq 를 설치한 뒤 다시 실행하거나(brew install jq), 도구 자체 설정(Codex: $(ms_codex_home)/config.toml, Claude: CLI 기본값)을 고치십시오." >&2
    return 0
  fi
  echo "    모델·effort 복구 안내 (${tool}):" >&2
  [[ "$want_model" -eq 1 ]] && _selection_recovery_field "$tool" 모델
  [[ "$want_effort" -eq 1 ]] && _selection_recovery_field "$tool" effort
  return 0
}

# 턴 완료 후 실제 적용 상태 (spec §4.7 상태 5종).
# 어댑터는 effort 를 받으면 그대로 전달하고, 값이 거부되면 즉시 실패한다(자동 재시도 없음).
# 따라서 "턴이 성공했고 effort 를 전달했다" = "도구가 그 값을 수락했다" 이며,
# 부모가 아는 정보만으로 상태를 결정할 수 있다. 별도 결과 채널이 필요하지 않다.
# Claude 도 effort 를 받으므로 도구와 상관없이 같은 규칙으로 보고한다 (spec D7).
compute_effort_status() {
  if [[ -z "$EFFORT_VALUE" ]]; then
    printf 'none/global'
    return 0
  fi

  printf 'applied:%s (source: %s)' "$EFFORT_VALUE" "$EFFORT_SOURCE"
}

# === 턴 계측 (review-speedup-2-effort-policy-tuning) ===
# 세션 디렉토리 turn_metrics.tsv 에 턴당 소요를 append 한다.
# fail-open 계약: 계측 실패가 리뷰 턴 실행·종료 코드에 영향을 주지 않는다 (부가 기능).
# 시간 원천은 date +%s 만 사용한다 — macOS bash 3.2 / Linux 공통 (GNU 전용 옵션 금지).
compute_target_bytes() {
  # REVIEW_TARGET 은 SESSION 의 Review Target 섹션(줄당 경로 1개)에서 온다.
  # 줄 단위로 처리해야 공백 포함 경로가 깨지지 않는다 (word splitting 금지).
  local total=0 found=0 line sz
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -n "$line" && -f "$line" ]] || continue
    sz="$(wc -c < "$line" 2>/dev/null | tr -d ' ')" || continue
    total=$(( total + sz ))
    found=1
  done <<< "$REVIEW_TARGET"
  if [[ "$found" -eq 1 ]]; then printf '%s' "$total"; else printf '%s' "-"; fi
}

# 쓰기 성공 여부는 전역 METRIC_WRITE_OK 에 남긴다 (1=기록됨) — 호출부가 실패를
# stderr 경고로 표시하기 위한 것으로, 함수 자체는 항상 return 0 (fail-open 계약 불변).
METRIC_WRITE_OK=0
# 열 수 (spec D9): 새 파일은 12열(관측 model, 리뷰 도구 tokens). 기존 파일은 헤더 끝을 보고
# `tokens` 면 12열, `model` 이면 11열, 그 밖은 10열 행을 쓰고 헤더는 바꾸지 않는다 —
# 진행 중 세션의 옛 파일을 섞인 열로 만들지 않는다.
# 12번째 인자부터(선택·측정용, spec D10)는 선택·결과 열이다: author_tool model_basis effort_basis tier changed_lines
# changed_files content_kind target_sig verdict blocking_n memo_n banned_n. 그 인자를 주면 새 파일은 24열이고,
# 헤더 끝이 `banned_n` 인 파일은 24열 행(빠진 인자는 -)을, 그보다 옛 헤더의 파일은 그 형식의 행을 쓴다.
append_turn_metric() {
  local turn="$1" rt="$2" tool="$3" effort="$4" pbytes="$5" tbytes="$6" s="$7" e="$8" status="$9" model="${10:-}" tokens="${11:--}"
  local x_args=0
  [[ $# -ge 12 ]] && x_args=1
  METRIC_WRITE_OK=0
  {
    local f="${session_dir}/turn_metrics.tsv" hdr="" with_model=0 with_tokens=0 with_x=0
    if [[ ! -f "$f" ]]; then
      if [[ "$x_args" -eq 1 ]]; then
        printf '# turn\treview_type\ttool\teffort\tprompt_bytes\ttarget_bytes\tstart_epoch\tend_epoch\twall_seconds\tstatus\tmodel\ttokens\tauthor_tool\tmodel_basis\teffort_basis\ttier\tchanged_lines\tchanged_files\tcontent_kind\ttarget_sig\tverdict\tblocking_n\tmemo_n\tbanned_n\n' > "$f"
        with_x=1
      else
        printf '# turn\treview_type\ttool\teffort\tprompt_bytes\ttarget_bytes\tstart_epoch\tend_epoch\twall_seconds\tstatus\tmodel\ttokens\n' > "$f"
      fi
      with_model=1; with_tokens=1
    else
      IFS= read -r hdr < "$f" || true
      [[ "$hdr" == *$'\t'model ]] && with_model=1
      [[ "$hdr" == *$'\t'model$'\t'tokens ]] && { with_model=1; with_tokens=1; }
      [[ "$hdr" == *$'\t'banned_n ]] && { with_model=1; with_tokens=1; with_x=1; }
    fi
    if [[ "$with_x" -eq 1 ]]; then
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$turn" "$rt" "$tool" "${effort:-none}" "$pbytes" "$tbytes" "$s" "$e" "$(( e - s ))" "$status" "${model:-unknown}" "$tokens" \
        "${12:--}" "${13:--}" "${14:--}" "${15:--}" "${16:--}" "${17:--}" "${18:--}" "${19:--}" "${20:--}" "${21:--}" "${22:--}" "${23:--}" >> "$f" \
        && METRIC_WRITE_OK=1
    elif [[ "$with_tokens" -eq 1 ]]; then
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$turn" "$rt" "$tool" "${effort:-none}" "$pbytes" "$tbytes" "$s" "$e" "$(( e - s ))" "$status" "${model:-unknown}" "$tokens" >> "$f" \
        && METRIC_WRITE_OK=1
    elif [[ "$with_model" -eq 1 ]]; then
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$turn" "$rt" "$tool" "${effort:-none}" "$pbytes" "$tbytes" "$s" "$e" "$(( e - s ))" "$status" "${model:-unknown}" >> "$f" \
        && METRIC_WRITE_OK=1
    else
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$turn" "$rt" "$tool" "${effort:-none}" "$pbytes" "$tbytes" "$s" "$e" "$(( e - s ))" "$status" >> "$f" \
        && METRIC_WRITE_OK=1
    fi
  } 2>/dev/null || true
  return 0
}

# === reviewer 턴 head 재snapshot (change-spec §3.2.1) ===
# 이 파이프라인의 표준 흐름은 reviewer 지적 → author 의 iteration commit → 다음 reviewer 턴입니다.
# 세션 생성 시의 head 에 target 을 묶어두면 정상적인 다회차 리뷰가 봉인 불가능해지므로,
# reviewer 턴을 시작하기 직전에 head 를 다시 snapshot 합니다.
#
# **base 는 갱신하지 않습니다 (불변).** 기본 브랜치가 리뷰 도중 전진하면 base 가 따라 움직여
# 이미 리뷰된 변경분이 조용히 diff 에서 빠집니다. 리뷰 대상은 작업 전체이지 마지막 턴의 증분이 아닙니다.

# session_branch_field <session-file> <key> — `## Branch Context` 의 `- key: value` 값
# Review Target 문자열을 파싱하지 않습니다 — 파싱 계약을 두면 표현이 바뀔 때마다 깨집니다.
session_branch_field() {
  local session_file="$1" key="$2"
  [[ -f "$session_file" ]] || return 0
  awk -v k="- ${key}:" '
    $0 == "## Branch Context" { f = 1; next }
    f && /^## / { exit }
    f && index($0, k) == 1 {
      sub(/^[^:]*:[ \t]*/, ""); sub(/[ \t]+$/, ""); print; exit
    }' "$session_file"
}

# session_scope_field <session-file> <key> — `## Review Scope` 의 `- key: value` 값
session_scope_field() {
  [[ -f "$1" ]] || return 0
  awk -v k="- ${2}:" '
    $0 == "## Review Scope" { f = 1; next }
    f && /^## / { exit }
    f && index($0, k) == 1 { sub(/^[^:]*:[ \t]*/, ""); sub(/[ \t]+$/, ""); print; exit }' "$1"
}

# turn_change_state <base> <head> — 두 커밋 사이에 실제 변경이 있는지 판정합니다.
#   0 = 변경 있음 / 1 = 빈 diff / 2 = 판정 오류
# `git diff --quiet` 의 종료 코드는 일반 명령과 의미가 반대입니다 (0 = 차이 없음). 세 값을
# 구분하지 않으면 git 오류를 통과로 오독하므로 2 도 fail-closed 로 막습니다. OID 가 다르다는
# 조건만으로는 부족합니다 — 완전 revert 로 트리가 base 와 같아지면 diff 가 비어 있습니다.
turn_change_state() {
  local rc=0
  git diff --quiet "${1}..${2}" >/dev/null 2>&1 || rc=$?
  case "$rc" in
    0) return 1 ;;
    1) return 0 ;;
    *) return 2 ;;
  esac
}

# resnapshot_review_head <session-dir> <session-file> <review-type>
#   return 0 — 갱신 완료 또는 대상 아님(no-op) / return 1 — 실패, SESSION 은 그대로
#
# 원자성 계약 (spec §3.2.1 — 순서 자체가 계약입니다):
#   ① OID resolve·계보 검증을 먼저 전부 끝냅니다
#   ② SESSION 전체를 같은 디렉터리의 임시 파일에 렌더링합니다
#   ③ mv 로 원자적으로 교체하고 **그 종료 상태를 확인해 전파합니다**
#   ④ 교체가 성공한 뒤에야 호출부가 어댑터 호출·턴 파일 생성으로 넘어갑니다
# 1~3 중 어디서 실패해도 기존 SESSION 을 그대로 두고 턴을 시작하지 않습니다. `review-head-oid` 와
# `Review Target` 이 한쪽만 바뀐 SESSION 으로 reviewer 가 dispatch 되면 이 절이 막으려던 상태
# ("기록된 OID 와 reviewer 가 읽은 diff 가 다름") 가 그대로 생깁니다.
resnapshot_review_head() {
  local session_dir="$1" session_file="$2" rtype="$3"
  local base_oid old_head new_head policy tmp rc cs render_target rr

  # diff-review 가 아니면 대상이 아닙니다 (author 턴은 호출부에서 이미 걸러집니다).
  [[ "$rtype" == "diff-review" ]] || return 0

  # 리뷰 대상 커밋이 다른 저장소(submodule)에 있는 세션이면 아래 git 판정을 그 저장소에서 합니다.
  rr="$(session_branch_field "$session_file" "review-repo")"
  base_oid="$(session_branch_field "$session_file" "review-base-oid")"
  old_head="$(session_branch_field "$session_file" "review-head-oid")"
  # 둘 다 없으면 §5.2.1 의 파싱 불가 세션이거나 이 계약 이전의 legacy 세션이므로
  # 건드리지 않습니다 (legacy 경로 유지).
  if [[ -z "$base_oid" && -z "$old_head" ]]; then
    return 0
  fi
  # **한쪽만 있는 세션은 legacy 가 아니라 손상입니다**.
  # 종전에는 이것도 조용한 no-op 이었는데, `rd review seal` 은 head 가 있다는 이유만으로
  # 일반 `verified=yes` 경로를 허용하므로 base 없는 세션이 검증된 것처럼 봉인됩니다.
  if [[ -z "$base_oid" || -z "$old_head" ]]; then
    echo "review turn: SESSION 의 reviewed OID 가 한쪽만 있습니다 (base='${base_oid}', head='${old_head}')." >&2
    echo "  두 줄은 한 묶음이라 한쪽만 있는 상태는 손상입니다. 판정 불가이므로 턴을 시작하지 않습니다." >&2
    echo "  세션을 다시 만드십시오: bash rd-workflow/scripts/prepare_review_pipeline.sh diff" >&2
    return 1
  fi

  # head 갱신 정책 (§3.2.1). 사용자가 위치 인자로 현재 HEAD 가 아닌 head 를 명시한 세션은
  # `pinned` 이며, 재snapshot 하면 그 대상이 조용히 현재 HEAD 로 바뀝니다 — 사용자가 지정한
  # 검토 대상과 reviewer 가 실제로 보는 대상이 갈리고, 내부 OID 와 프롬프트는 서로 일치하므로
  # 오검토가 눈에 띄지 않습니다. 필드가 없는 기존 세션은 `auto`(현재 동작)로 봅니다.
  policy="$(session_branch_field "$session_file" "review-head-policy")"
  [[ -n "$policy" ]] || policy="auto"
  if [[ "$policy" != "auto" && "$policy" != "pinned" ]]; then
    echo "review turn: review-head-policy 값이 유효하지 않습니다: '${policy}' (허용: auto|pinned) — 판정 불가로 중단합니다." >&2
    return 1
  fi

  # ① resolve · 계보 검증
  #
  # **정책은 갱신 여부만 가릅니다 — 대상 무결성 검증은 두 정책 모두 받습니다**
  # `pinned` 을 검증 앞에서 조기 반환시키면,
  # 명시 ref 삭제 후 객체 정리·저장소 교체·SESSION 의 부분 수정으로 기록 OID 가 더 이상
  # resolve 되지 않는 세션이 그대로 reviewer dispatch 까지 가고, 사용자는 `git diff
  # <invalid>..<invalid>` 로 돈 결과를 **성공한 리뷰 턴처럼** 받게 됩니다.
  # 검증 대상 head 만 다릅니다 — `auto` 는 현재 `HEAD`, `pinned` 은 세션에 기록된 head.
  if ! declare -f rd_resolve_commit_oid >/dev/null 2>&1; then
    echo "review turn: rd_resolve_commit_oid 를 쓸 수 없습니다 (_state_common.sh 미로드) — 판정 불가로 중단합니다." >&2
    return 1
  fi
  local resolved_base head_input head_label
  resolved_base="$(review_in_repo "$rr" rd_resolve_commit_oid "$base_oid")" || {
    echo "review turn: 세션의 review-base-oid '${base_oid}' 를 커밋으로 해석할 수 없습니다 — 판정 불가로 중단합니다." >&2
    return 1
  }
  if [[ "$policy" == "pinned" ]]; then
    head_input="$old_head"
    head_label="세션에 고정된 head"
  else
    head_input="HEAD"
    head_label="현재 HEAD"
  fi
  new_head="$(review_in_repo "$rr" rd_resolve_commit_oid "$head_input")" || {
    echo "review turn: ${head_label} ('${head_input}') 를 커밋으로 해석할 수 없습니다 — 판정 불가로 중단합니다." >&2
    return 1
  }
  if ! review_in_repo "$rr" git merge-base --is-ancestor "$resolved_base" "$new_head" >/dev/null 2>&1; then
    echo "review turn: ${head_label} (${new_head}) 가 review-base-oid (${resolved_base}) 의 후손이 아닙니다." >&2
    echo "  amend·reset 등으로 계보가 끊긴 상태입니다. 판정 불가이므로 SESSION 을 바꾸지 않고 중단합니다." >&2
    return 1
  fi
  # 조상 관계만으로는 빈 target 을 막지 못합니다 — iteration 중 변경이 완전히 revert 되면
  # base 와 head 의 OID 는 달라도 트리가 같아 diff 가 비어 있습니다 (AC 4).
  cs=0
  review_in_repo "$rr" turn_change_state "$resolved_base" "$new_head" || cs=$?
  if [[ "$cs" == "1" ]]; then
    echo "review turn: base (${resolved_base}) 와 ${head_label} (${new_head}) 사이에 변경이 없습니다 (커밋은 다르지만 트리가 같습니다)." >&2
    echo "  빈 diff 를 리뷰 대상으로 기록하지 않기 위해 SESSION 을 바꾸지 않고 중단합니다." >&2
    return 1
  elif [[ "$cs" != "0" ]]; then
    echo "review turn: base (${resolved_base}) 와 ${head_label} (${new_head}) 의 diff 판정에 실패했습니다 (git 오류)." >&2
    echo "  판정 불가이므로 SESSION 을 바꾸지 않고 중단합니다." >&2
    return 1
  fi

  # **raw 필드는 저장소 native full OID 여야 합니다**.
  # `rd_resolve_commit_oid` 는 `branch-B` 같은 이동 ref 와 축약 OID 도 해석하므로, 필드에
  # 그런 값이 들어 있으면 reviewer 시점과 seal 시점 사이에 대상이 다시 움직일 수 있습니다.
  # resolve 결과와 원본이 같은지 확인해 그 창을 닫습니다.
  if [[ "$base_oid" != "$resolved_base" ]]; then
    echo "review turn: review-base-oid('${base_oid}') 가 full OID 가 아닙니다 (resolve 결과: ${resolved_base})." >&2
    echo "  이동 ref·축약 OID 는 리뷰 도중 대상이 바뀔 수 있어 받지 않습니다. 세션을 다시 만드십시오:" >&2
    echo "  bash rd-workflow/scripts/prepare_review_pipeline.sh diff" >&2
    return 1
  fi
  if [[ "$policy" == "pinned" && "$old_head" != "$new_head" ]]; then
    echo "review turn: review-head-oid('${old_head}') 가 full OID 가 아닙니다 (resolve 결과: ${new_head})." >&2
    echo "  pinned 세션의 head 는 고정 대상이므로 이동 ref·축약 OID 를 받지 않습니다. 세션을 다시 만드십시오:" >&2
    echo "  bash rd-workflow/scripts/prepare_review_pipeline.sh diff" >&2
    return 1
  fi

  # 검증을 통과한 `pinned` 세션은 여기서 끝냅니다 — SESSION 을 바꾸지 않습니다.
  #
  # **다만 반환 전에 `Review Target` 까지 같은 묶음으로 확인합니다** (같은 Finding).
  # reviewer 에게 실제로 전달되는 것은 OID 두 줄이 아니라 `## Review Target` 섹션이고,
  # `auto` 는 이 섹션을 재렌더링하면서 결속하지만 `pinned` 은 아무것도 다시 쓰지 않습니다.
  # 그래서 OID 는 유효한데 target 만 stale·부분 수정된 세션이 검증을 통과한 채 **OID 가
  # 가리키지 않는 diff** 를 reviewer 에게 보냈습니다. seal 은 `review-head-oid` 만 보므로
  # 그렇게 잘못 리뷰된 결과도 `verified=yes` 로 봉인될 수 있습니다.
  if [[ "$policy" == "pinned" ]]; then
    local cur_target want_target
    cur_target="$(extract_section "$session_file" "Review Target" | trim_blank_lines)"
    review_in_repo "$rr" rd_review_input_check "$resolved_base" "$new_head" || return 1
    want_target="$(review_diff_target "$rr" "$resolved_base" "$new_head")"
    if [[ "$cur_target" != "$want_target" ]]; then
      echo "review turn: SESSION 의 Review Target 이 기록된 OID 와 어긋납니다." >&2
      echo "  기록된 OID 기준: ${want_target}" >&2
      echo "  SESSION 의 값  : ${cur_target}" >&2
      echo "  reviewer 가 읽을 diff 와 봉인 대상이 갈리므로 턴을 시작하지 않습니다. 세션을 다시 만드십시오:" >&2
      echo "  bash rd-workflow/scripts/prepare_review_pipeline.sh diff" >&2
      return 1
    fi
  fi

  if [[ "$policy" == "pinned" ]]; then
    echo "review head 정책: pinned — 지정된 head (${new_head}) 를 유지하고 재snapshot 하지 않습니다." >&2
    echo "  이 세션에는 리뷰 도중의 iteration commit 이 반영되지 않습니다." >&2
    return 0
  fi

  # 대상 문자열 계산과 완전성 검사는 임시 파일을 만들기 전에 합니다 — 차단돼도 SESSION 디렉터리에 찌꺼기가 남지 않습니다.
  review_in_repo "$rr" rd_review_input_check "$resolved_base" "$new_head" || return 1
  render_target="$(review_diff_target "$rr" "$resolved_base" "$new_head")"

  # ② 같은 디렉터리 임시 파일에 SESSION 전체를 렌더링
  tmp="$(mktemp "${session_dir}/.SESSION.md.XXXXXX")" || {
    echo "review turn: 임시 파일 생성 실패 — SESSION 을 바꾸지 않고 중단합니다." >&2
    return 1
  }
  awk -v newhead="$new_head" -v target="$render_target" '
    {
      if (skip) {
        if ($0 ~ /^## /) { skip = 0; print "" } else { next }
      }
      if ($0 == "## Review Target") { print; print target; skip = 1; next }
      if ($0 == "## Branch Context") { inbc = 1; print; next }
      if (inbc && /^## /) { inbc = 0 }
      if (inbc && index($0, "- review-head-oid:") == 1) {
        print "- review-head-oid: " newhead; next
      }
      print
    }' "$session_file" > "$tmp"
  rc=$?
  if [[ "$rc" != "0" || ! -s "$tmp" ]]; then
    rm -f "$tmp"
    echo "review turn: SESSION 렌더링 실패 (awk exit ${rc}) — 기존 SESSION 을 그대로 두고 중단합니다." >&2
    return 1
  fi

  # ③ 원자적 교체. mv 의 종료 상태를 확인하지 않고 어댑터를 계속 부르면
  #    reviewer 가 stale target 으로 시작합니다 — 이 계약이 막으려는 실수가 그것입니다.
  if ! mv "$tmp" "$session_file"; then
    rm -f "$tmp"
    echo "review turn: SESSION 교체(mv) 실패 — 기존 SESSION 을 그대로 두고 턴을 시작하지 않습니다." >&2
    return 1
  fi

  # ④ 여기부터가 어댑터 호출이 허용되는 지점입니다.
  echo "review head 재snapshot: ${old_head} → ${new_head} (base ${resolved_base} 는 불변)" >&2
  return 0
}

# reopen_session_converged <session-dir> — CHECKPOINT Open Issues 가 seal 과 같은 판정으로 종결(ok)인가.
#   rc 0 = 수렴 / rc 1 = 미수렴·판정 불가 (사유는 REOPEN_UNRESOLVED_REASON)
# awaiting-user 는 「이의 없음 수렴」 과 「사람 질문 대기」 가 같은 상태값이라 Open Issues 로 가릅니다.
# 판정 규칙을 다시 쓰지 않고 hooks/_open_issues.awk 를 그대로 씁니다. 파일이 없으면 열지 않습니다(fail-closed).
REOPEN_UNRESOLVED_REASON=""
reopen_session_converged() {
  local cp="${1}/CHECKPOINT.md" awk_file="${script_dir}/hooks/_open_issues.awk" verdict
  REOPEN_UNRESOLVED_REASON=""
  [[ -f "$awk_file" ]] || { REOPEN_UNRESOLVED_REASON="판정 파일 없음: ${awk_file#${project_root}/}"; return 1; }
  [[ -f "$cp" ]] || { REOPEN_UNRESOLVED_REASON="CHECKPOINT.md 없음"; return 1; }
  verdict="$(awk -f "$awk_file" "$cp" 2>/dev/null)" || verdict=""
  [[ "$verdict" == "ok" ]] && return 0
  REOPEN_UNRESOLVED_REASON="Open Issues: ${verdict:-판정 실패}"
  return 1
}

# session_unresolved_confirmed <session-dir> — Open Issues 에 미해결 리스트 항목이 확인되는가 (--decision·--override).
#   rc 0 = 확인됨 / rc 1 = 수렴·판정 불가 (사유와 복구 안내를 stderr 에 냄)
# 판정 실패(파일 없음·절 없음·빈 절·형식 오류)를 미해결로 보지 않습니다 — 사람 결정 경로가 상태를 바꾸려면 근거가 있어야 합니다.
session_unresolved_confirmed() {
  local cp="${1}/CHECKPOINT.md" awk_file="${script_dir}/hooks/_open_issues.awk" verdict rel item
  rel="${1#${project_root}/}"
  if [[ ! -f "$awk_file" || ! -f "$cp" ]]; then
    echo "리뷰 세션의 미해결 이의를 판정할 수 없습니다 ($([[ -f "$cp" ]] && echo "판정 파일 없음: ${awk_file#${project_root}/}" || echo "${rel}/CHECKPOINT.md 없음")). 파일을 복구한 뒤 다시 실행하십시오." >&2
    return 1
  fi
  verdict="$(awk -f "$awk_file" "$cp" 2>/dev/null)" || verdict=""
  case "$verdict" in
    open-issues-unresolved:*)
      # 판정기는 마커가 아닌 첫 리스트 항목을 돌려줍니다. 기호만 있고 내용이 없는 항목(`- `)은 이의로 보지 않습니다.
      item="$(printf '%s' "${verdict#open-issues-unresolved:}" | sed -E 's/^[[:space:]]*([-*+]|[0-9]+[.)])[[:space:]]*//; s/[[:space:]]+$//')"
      [[ -n "$item" ]] && return 0
      echo "리뷰 세션의 미해결 이의를 판정할 수 없습니다 (Open Issues: 내용 없는 리스트 항목)." >&2
      echo "  ${rel}/CHECKPOINT.md 의 ## Open Issues 에 미해결 이의를 리스트 항목(- F1 (턴 NNN) — …)으로 적거나, 없으면 '- 없음' 한 줄로 고친 뒤 다시 실행하십시오." >&2
      return 1 ;;
    ok)
      if override_checkpoint_done "$1"; then pending_override_notice "$1"; return 1; fi
      echo "리뷰 세션에 미해결 이의가 없습니다 (Open Issues: ok). 수렴한 세션의 재확인은 --reopen \"<사유>\" 를 쓰고, 종결은 user-override 없이 rd review seal 로 합니다." >&2
      return 1 ;;
    *)
      echo "리뷰 세션의 미해결 이의를 판정할 수 없습니다 (Open Issues: ${verdict:-판정 실패})." >&2
      echo "  ${rel}/CHECKPOINT.md 의 ## Open Issues 에 미해결 이의를 리스트 항목(- F1 (턴 NNN) — …)으로 적거나, 없으면 '- 없음' 한 줄로 고친 뒤 다시 실행하십시오." >&2
      return 1 ;;
  esac
}

# classify_session_for_reviewer <session-dir> — Reviewer 턴 시작 전 세션 상태를 판정합니다.
#   rc 0  = 이미 awaiting-reviewer·Reviewer (기존 경로 그대로 진행)
#   rc 10 = awaiting-author 이고 형식을 갖춘 최신 Author 턴이 있음 → 전환 예약 (HANDOFF_TURN_FILE 에 그 경로)
#   rc 1  = 거부 (다음 행동 안내를 stderr 에 냄)
# 이 함수는 SESSION 을 쓰지 않습니다 (전환은 apply_author_handoff, 모든 검사 통과 뒤).
# 전역 STATUS·CURRENT_OWNER·TURNS_DIR 를 읽습니다. 서브셸로 부르면 HANDOFF_TURN_FILE 이 사라집니다.
# closed_session_notice <session-dir> — 종결(closed) 세션 거부 안내.
# 종결 세션은 --reopen·--decision 으로 다시 열지 않습니다. 재확인은 새 세션으로 하고,
# diff 리뷰는 마지막으로 리뷰한 head 를 base 로 주어 그 뒤의 변경만 리뷰합니다.
# 종결 뒤 기본 브랜치를 병합했으면 그 head 를 base 로 주면 병합해 들어온 다른 작업의 변경까지 리뷰하므로,
# base 를 빼라는 안내(원격 추적 브랜치를 병합했으면 그 브랜치와의 merge-base)를 함께 냅니다.
closed_session_notice() {
  local head
  echo "리뷰 세션이 종결됐습니다 (status=closed). 종결된 세션은 --reopen·--decision 으로 다시 열지 않습니다. 다시 리뷰하려면 새 세션을 만드십시오." >&2
  if [[ "$REVIEW_TYPE" != "diff-review" ]]; then
    echo "  bash rd-workflow/scripts/prepare_review_pipeline.sh 로 새 세션을 만드십시오." >&2
    return 0
  fi
  head="$(session_branch_field "${1}/SESSION.md" "review-head-oid" 2>/dev/null || true)"
  [[ -n "$head" ]] || head="<마지막으로 리뷰한 커밋>"
  echo "  종결 뒤 고친 내용을 재확인받는 순서:" >&2
  echo "  1. bash rd-workflow/scripts/rd task set-status \"구현 중\" 후 수정을 커밋합니다 (이미 커밋했으면 건너뜁니다)." >&2
  echo "  2. bash rd-workflow/scripts/rd task set-status \"검증 중\" → verify_record.sh 로 검증 → bash rd-workflow/scripts/rd task set-status \"diff review 대기\"" >&2
  echo "  3. bash rd-workflow/scripts/prepare_review_pipeline.sh diff --base ${head}" >&2
  echo "     (마지막으로 리뷰한 커밋 뒤의 변경만 리뷰합니다. --base 를 빼면 diff 전체를 처음부터 다시 리뷰합니다.)" >&2
  echo "     종결 뒤 기본 브랜치를 병합했으면 --base 를 빼고 bash rd-workflow/scripts/prepare_review_pipeline.sh diff 로 엽니다. 기준이 병합한 기본 브랜치 끝이 되어 이 작업의 변경과 충돌 해소만 봅니다. --base ${head} 로 열면 병합해 들어온 다른 작업의 변경까지 리뷰합니다." >&2
  echo "  4. 새 세션을 만든 뒤 상태 파일(task-state·CURRENT_TASK.md)을 커밋합니다. 종결된 세션이 최신인 동안에는 커밋 게이트가 'diff review 대기' 커밋을 막습니다." >&2
  echo "  5. 새 세션의 turns/001_author.md 를 쓰고 bash rd-workflow/scripts/run_review_turn.sh <새 세션> 을 실행합니다." >&2
}

classify_session_for_reviewer() {
  local session_dir="$1" rel latest base num role next
  HANDOFF_TURN_FILE=""
  rel="${session_dir#${project_root}/}"

  # closed 세션은 옵션이 무엇이든 아래 closed 안내로 갑니다. 「옵션 없이 다시 실행」 을 안내하면
  # 그대로 따른 다음 실행이 다시 closed 로 거부되기 때문입니다.
  if [[ "$STATUS" == "closed" ]]; then
    closed_session_notice "$session_dir"
    return 1
  fi
  if [[ -n "$REOPEN_REASON" && "$STATUS" != "awaiting-user" ]]; then
    echo "--reopen 은 awaiting-user 로 수렴한 세션에만 씁니다 (status=${STATUS}). --reopen 없이 다시 실행하십시오." >&2
    return 1
  fi
  if [[ -n "$DECISION_TEXT" && "$STATUS" != "awaiting-user" ]]; then
    echo "--decision 은 사람 결정을 기다리는 awaiting-user 세션에만 씁니다 (status=${STATUS}). --decision 없이 다시 실행하십시오." >&2
    return 1
  fi

  if [[ "$STATUS" == "awaiting-reviewer" && "$CURRENT_OWNER" == "Reviewer" ]]; then
    return 0
  fi

  case "$STATUS" in
    awaiting-user)
      if [[ -n "$DECISION_TEXT" ]]; then
        session_unresolved_confirmed "$session_dir" || return 1
      elif [[ -z "$REOPEN_REASON" ]]; then
        echo "리뷰 세션이 사람 결정을 기다립니다 (status=awaiting-user). ${rel}/USER_ACTION.md 의 질문에 사람이 답한 뒤 진행하십시오. 자동으로 넘기지 않습니다." >&2
        echo "  사람의 결정대로 이어 가려면 결정을 반영한 Author 턴을 쓴 뒤 --decision \"<사용자 결정>\" 을 붙여 다시 실행하십시오. 턴 한도에 도달한 세션이면 --extend-turns <N> 도 함께 붙입니다." >&2
        echo "  사람이 남은 이의를 덮고 종결하기로 정했으면 --override \"<결정한 사람> — <그 사람이 한 말>\" 로 종결하십시오." >&2
        echo "  이의 없음으로 수렴한 세션에 재확인 턴을 이으려면 바뀐 내용을 Author 턴으로 쓴 뒤 --reopen \"<사유>\" 를 붙여 다시 실행하십시오." >&2
        return 1
      elif override_checkpoint_done "$session_dir"; then
        pending_override_notice "$session_dir"
        return 1
      elif ! reopen_session_converged "$session_dir"; then
        echo "리뷰 세션을 다시 열 수 없습니다 — 수렴한 세션이 아닙니다 (${REOPEN_UNRESOLVED_REASON}). 미해결 이의가 남은 세션은 사람이 결정한 뒤 --decision \"<사용자 결정>\" 으로 이어 가십시오." >&2
        return 1
      fi
      ;;
    awaiting-author)
      if [[ "$CURRENT_OWNER" != "Author" && "$CURRENT_OWNER" != "Claude" ]]; then
        echo "리뷰 세션 상태가 맞지 않습니다 (status=${STATUS}, owner=${CURRENT_OWNER}). SESSION.md 의 Status·Current Owner 를 확인하십시오." >&2
        return 1
      fi
      ;;
    *)
      echo "리뷰 세션 상태가 맞지 않습니다 (status=${STATUS}, owner=${CURRENT_OWNER}). SESSION.md 의 Status·Current Owner 를 확인하십시오." >&2
      return 1
      ;;
  esac

  # awaiting-author + Author·Claude: 최신 턴(compute_next_turn 과 같은 정렬 기준)이 형식을 갖춘 Author 턴이어야 합니다.
  latest="$(find "$TURNS_DIR" -maxdepth 1 -name '*.md' | sort | tail -n 1)"
  if [[ -n "$latest" ]]; then
    base="$(basename "$latest")"
    if [[ "$base" =~ ^[0-9]{3}_(author|claude)\.md$ ]]; then
      if [[ -f "$latest" && ! -L "$latest" ]] && grep -q '[^[:space:]]' "$latest"; then
        HANDOFF_TURN_FILE="$latest"
        return 10
      fi
      echo "리뷰 세션이 Author 턴을 기다립니다 (status=awaiting-author). ${rel}/turns/${base} 가 비었거나 일반 파일이 아닙니다. 내용을 채운 일반 파일로 고친 뒤 같은 명령을 다시 실행하십시오." >&2
      return 1
    fi
    num="${base%%_*}"
    if [[ "$num" =~ ^[0-9]{3}$ ]]; then
      next="$(printf '%03d' "$((10#${num} + 1))")"
    else
      next="001"
    fi
  else
    next="001"
  fi
  echo "리뷰 세션이 Author 턴을 기다립니다 (status=awaiting-author). Author 턴을 ${rel}/turns/${next}_author.md 에 쓴 뒤 같은 명령을 다시 실행하십시오." >&2
  return 1
}

# --- 상태 전환 잠금 (같은 세션에 겹친 실행이 서로의 전환을 덮지 않게 합니다) ---
# with_state_guard <session-file> <함수> [인자…] — 세션 디렉터리에 잠금 디렉터리를 만들고(mkdir 원자성),
# 실행 시작 때 읽은 Status(전역 STATUS)가 지금도 같은지 확인한 뒤 함수를 부릅니다. 끝나면 잠금을 풉니다.
#   rc = 함수의 rc / rc 1 = 잠금 실패 또는 다른 실행이 먼저 상태를 바꿈 (SESSION 은 그대로)
# 잠금은 상태를 읽어 쓰는 짧은 구간만 감쌉니다. Reviewer 실행은 감싸지 않습니다 — 전환 뒤 겹친 실행은 바뀐 Status 로 거부됩니다.
with_state_guard() {
  local session_file="$1" fn="$2" lock cur i rc=0
  shift 2
  lock="$(dirname "$session_file")/.state.lock"
  for i in 1 2 3 4 5 6 7 8 9 10; do
    mkdir "$lock" 2>/dev/null && break
    if [[ "$i" == "10" ]]; then
      echo "review turn: 다른 실행이 이 세션의 상태를 바꾸는 중입니다 (${lock#${project_root}/}). 그 실행이 끝난 뒤 다시 실행하십시오." >&2
      echo "  돌고 있는 실행이 없는데도 이 안내가 반복되면 중단된 실행이 남긴 잠금입니다. 그 디렉터리를 지운 뒤 다시 실행하십시오." >&2
      return 1
    fi
    sleep 0.2
  done
  cur="$(extract_section "$session_file" "Status" | trim_blank_lines)"
  if [[ "$cur" != "$STATUS" ]]; then
    rmdir "$lock" 2>/dev/null || true
    echo "review turn: 다른 실행이 먼저 세션 상태를 바꿨습니다 (시작 때 ${STATUS}, 지금 ${cur}). SESSION 을 바꾸지 않았습니다. 지금 상태에 맞게 다시 실행하십시오." >&2
    return 1
  fi
  "$fn" "$@" || rc=$?
  rmdir "$lock" 2>/dev/null || true
  return "$rc"
}

# apply_author_handoff <session-file> <turn-file> — SESSION 의 Status·Current Owner 만 바꿉니다.
#   rc 0 = 교체 성공 + 알림 한 줄 / rc 1 = SESSION 원본 그대로 + 사유 한 줄
# 같은 디렉터리 임시 파일에 전체를 렌더링하고, 두 값을 다시 읽어 확인한 뒤 mv 로 교체합니다.
apply_author_handoff() {
  local session_file="$1" turn_file="$2" reopen_line="${3:-}" new_limit="${4:-}" tmp rc st ow lim
  tmp="$(mktemp "$(dirname "$session_file")/.SESSION.md.XXXXXX")" || {
    echo "review turn: 임시 파일 생성 실패 — SESSION 을 바꾸지 않고 중단합니다." >&2
    return 1
  }
  # 마지막 줄의 개행 유무도 원본 그대로 둡니다 (두 값 밖의 바이트를 바꾸지 않는 계약).
  # awk 의 print 는 마지막 줄에도 개행을 붙이므로, 줄 사이에만 개행을 넣고 끝 개행은 원본을 따릅니다.
  local trail_nl=1
  [[ -s "$session_file" && -n "$(tail -c 1 "$session_file")" ]] && trail_nl=0
  # reopen_line 이 있으면 `## Reopen History` 절 끝에 한 줄을 더합니다(절이 없으면 파일 끝에 만듭니다).
  # new_limit 이 있으면 `## Turn Limit` 절의 첫 비공백 줄을 정본 형식으로 바꿉니다(--extend-turns).
  # 사유는 ENVIRON 으로 넘깁니다 — awk -v 는 `\n`·`\\` 같은 이스케이프를 해석해 사유 원문을 바꿉니다.
  RD_REOPEN_LINE="$reopen_line" awk -v trail_nl="$trail_nl" -v new_limit="$new_limit" '
    BEGIN { rl = ENVIRON["RD_REOPEN_LINE"] }
    function emit(line) { if (started) printf "\n"; printf "%s", line; started = 1 }
    function flush_reopen() { if (rl != "" && sec == "## Reopen History" && !added) { emit(rl); added = 1 } }
    function limit_line() { return new_limit " total turns in `turns/*.md`" }
    function flush_limit() { if (new_limit != "" && sec == "## Turn Limit" && !seen) { emit(limit_line()); emit(""); seen = 1 } }
    /^## / { flush_reopen(); flush_limit(); if ($0 == "## Turn Limit") had_limit = 1; sec = $0; seen = 0; emit($0); next }
    sec == "## Status" && !seen && NF { emit("awaiting-reviewer"); seen = 1; next }
    sec == "## Current Owner" && !seen && NF { emit("Reviewer"); seen = 1; next }
    sec == "## Turn Limit" && new_limit != "" && !seen && NF { emit(limit_line()); seen = 1; next }
    { emit($0) }
    END {
      flush_reopen()
      if (new_limit != "" && sec == "## Turn Limit" && !seen) { emit(limit_line()); seen = 1 }
      if (new_limit != "" && !had_limit) { emit(""); emit("## Turn Limit"); emit(limit_line()) }
      if (rl != "" && !added) { emit(""); emit("## Reopen History"); emit(rl) }
      if (started && trail_nl) printf "\n"
    }' "$session_file" > "$tmp"
  rc=$?
  if [[ "$rc" != "0" || ! -s "$tmp" ]]; then
    rm -f "$tmp"
    echo "review turn: SESSION 렌더링 실패 (awk exit ${rc}) — SESSION 을 바꾸지 않고 중단합니다." >&2
    return 1
  fi
  st="$(extract_section "$tmp" "Status" | trim_blank_lines)"
  ow="$(extract_section "$tmp" "Current Owner" | trim_blank_lines)"
  if [[ -n "$reopen_line" ]]; then
    local rl_one
    while IFS= read -r rl_one; do
      if ! grep -qxF -- "$rl_one" "$tmp"; then
        rm -f "$tmp"
        echo "review turn: 재개 사유 기록 검증 실패 — SESSION 을 바꾸지 않고 중단합니다." >&2
        return 1
      fi
    done <<<"$reopen_line"
  fi
  if [[ -n "$new_limit" ]]; then
    lim="$(parse_turn_limit_line "$(extract_section "$tmp" "Turn Limit" | trim_blank_lines | awk 'NR==1')")" || lim=""
    if [[ "$lim" != "$new_limit" ]]; then
      rm -f "$tmp"
      echo "review turn: 턴 한도 갱신 검증 실패 (기대 ${new_limit}, 결과 '${lim}') — SESSION 을 바꾸지 않고 중단합니다." >&2
      return 1
    fi
  fi
  if [[ "$st" != "awaiting-reviewer" || "$ow" != "Reviewer" ]]; then
    rm -f "$tmp"
    echo "review turn: 전환 결과 검증 실패 (status='${st}', owner='${ow}') — SESSION 을 바꾸지 않고 중단합니다." >&2
    return 1
  fi
  if ! mv "$tmp" "$session_file"; then
    rm -f "$tmp"
    echo "review turn: SESSION 교체(mv) 실패 — SESSION 을 바꾸지 않고 중단합니다." >&2
    return 1
  fi
  # 완료 안내는 바로 내지 않고 HANDOFF_NOTICES 에 모읍니다. 호출부가 SESSION 교체에 성공한 뒤 출력합니다.
  HANDOFF_NOTICES=()
  if [[ -n "$DECISION_TEXT" ]]; then
    HANDOFF_NOTICES+=("리뷰 세션 재개: 사람의 결정으로 이어 갑니다. 결정을 SESSION 의 Reopen History 에 남겼습니다.")
  elif [[ -n "$REOPEN_REASON" ]]; then
    HANDOFF_NOTICES+=("리뷰 세션 재개: 수렴한 세션을 다시 열었습니다. 사유를 SESSION 의 Reopen History 에 남겼습니다.")
  fi
  if [[ -n "$new_limit" ]]; then
    HANDOFF_NOTICES+=("리뷰 세션 턴 한도: ${new_limit} 턴으로 늘렸습니다.")
  fi
  HANDOFF_NOTICES+=("리뷰 세션 상태: Author 턴($(basename "$turn_file"))을 확인해 Status 를 awaiting-reviewer, Current Owner 를 Reviewer 로 넘겼습니다.")
  return 0
}

# append_user_decision <user-action-file> <line> — `## User Decision` 절 끝에 한 줄을 더합니다(절이 없으면 파일 끝에 만듭니다).
#   rc 0 = 교체 성공 / rc 1 = 원본 그대로
# 사람이 읽는 기록입니다. Reviewer 가 다음 awaiting-user 때 이 파일을 다시 쓸 수 있으므로 SESSION 의 Reopen History 가 정본입니다.
append_user_decision() {
  local ua="$1" line="$2" tmp rc
  tmp="$(mktemp "$(dirname "$ua")/.USER_ACTION.md.XXXXXX")" || return 1
  RD_DECISION_LINE="$line" awk '
    BEGIN { dl = ENVIRON["RD_DECISION_LINE"] }
    function flush() { if (sec == "## User Decision" && !added) { while (nblank > 0) { print ""; nblank-- } print dl; added = 1 } }
    /^## / { flush(); while (nblank > 0) { print ""; nblank-- } sec = $0; print; next }
    /^[[:space:]]*$/ { nblank++; next }
    { while (nblank > 0) { print ""; nblank-- } print }
    END {
      flush()
      if (!added) { if (NR > 0) print ""; print "## User Decision"; print dl }
      else while (nblank > 0) { print ""; nblank-- }
    }' "$ua" > "$tmp"
  rc=$?
  if [[ "$rc" != "0" ]] || ! grep -qxF -- "$line" "$tmp" || ! mv "$tmp" "$ua"; then
    rm -f "$tmp"
    return 1
  fi
  return 0
}

# sync_user_decisions — SESSION `## Reopen History` 의 「사용자 결정으로 재개」 줄마다 USER_ACTION.md 의
# `## User Decision` 에 같은 결정 표시가 있는지 보고, 없으면 더합니다(정본은 SESSION, USER_ACTION 은 사람용 표시).
#   rc 0 = 맞춤 / rc 1 = 기록 실패(경고를 냄)
sync_user_decisions() {
  local line ts turn text re='^- ([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}) ([^ ]+) 뒤 사용자 결정으로 재개: (.*)$'
  [[ -f "$USER_ACTION_FILE" ]] || return 0
  while IFS= read -r line; do
    [[ "$line" =~ $re ]] || continue
    ts="${BASH_REMATCH[1]}"; turn="${BASH_REMATCH[2]}"; text="${BASH_REMATCH[3]}"
    grep -qF -- "결정: ${text} (적용: ${turn} 뒤" "$USER_ACTION_FILE" && continue
    if ! append_user_decision "$USER_ACTION_FILE" "- ${ts} 결정: ${text} (적용: ${turn} 뒤 Reviewer 재확인)"; then
      echo "경고: ${USER_ACTION_FILE#${project_root}/} 에 결정을 기록하지 못했습니다. 결정은 SESSION 의 Reopen History 에 있고, 다음 실행이 다시 기록합니다." >&2
      return 1
    fi
  done < <(extract_section "$SESSION_FILE" "Reopen History")
  return 0
}

# OVERRIDE_NOTE_MARK — --override 가 CHECKPOINT 에 남기는 종결 문단의 고정 문구. 이어 하기 판정에 씁니다.
OVERRIDE_NOTE_MARK="SESSION.md Closure Reason user-override): 남은 아래 이의는 사람이 덮고 종결했습니다."

# override_checkpoint_done <session-dir> — 이전 --override 실행이 CHECKPOINT 정리까지 하고 SESSION 교체 전에
# 멈춘 세션인가(Open Issues 판정 ok + 종결 문단 있음). rc 0 = 이어 하기 대상.
override_checkpoint_done() {
  local cp="${1}/CHECKPOINT.md"
  [[ -f "$cp" ]] || return 1
  grep -qF -- "$OVERRIDE_NOTE_MARK" "$cp" || return 1
  [[ "$(awk -f "${script_dir}/hooks/_open_issues.awk" "$cp" 2>/dev/null)" == "ok" ]]
}

# pending_override_notice <session-dir> — 끝나지 않은 --override(CHECKPOINT 만 정리됨)를 알리고 두 길을 안내합니다.
pending_override_notice() {
  local sd="$1" bak
  bak="$(ls -1 "$sd"/.CHECKPOINT.bak.* 2>/dev/null | head -1)"
  echo "리뷰 세션에 끝나지 않은 --override 종결이 있습니다 — CHECKPOINT 는 「사용자 종결」 문단으로 정리됐지만 SESSION 은 아직 ${STATUS} 입니다." >&2
  echo "  종결을 마치려면 CHECKPOINT 의 「근거:」 줄과 같은 근거로 --override 를 다시 실행하십시오." >&2
  if [[ -n "$bak" ]]; then
    echo "  종결하지 않기로 했으면 정리 전 CHECKPOINT(${bak#${project_root}/})를 CHECKPOINT.md 로 되돌린 뒤 다시 실행하십시오." >&2
  else
    echo "  종결하지 않기로 했으면 「원문:」 줄의 이의를 CHECKPOINT 의 ## Open Issues 리스트로 되돌린 뒤 다시 실행하십시오." >&2
  fi
}

# print_finding_trend <session-dir> — 턴 한도에 닿았을 때 Reviewer 턴별 지적 추세를 stderr 에 표로 냅니다.
#   지적은 `## Findings` 절의 `- F<번호>` 줄이고, 새 지적은 앞 Reviewer 턴에 없던 번호입니다.
#   수렴 판단과 권장안은 Author 가 정합니다(FILE_BASED_REVIEW_PIPELINE.md 「턴 한도 도달」). 표시 전용이며 실패해도 결과를 바꾸지 않습니다.
print_finding_trend() {
  local sd="$1" f n ids id new cnt nnew oos seen=" " rows=() max=10 skip
  # 옛 이름(NNN_codex.md)과 새 이름(NNN_reviewer.md)이 섞인 세션도 턴 번호순으로 셉니다.
  while IFS= read -r f; do
    [[ -n "$f" && -f "$f" ]] || continue
    n="$(basename "$f")"; n="${n:0:3}"
    ids="$(awk '/^## Findings[[:space:]]*$/ { f = 1; next } f && /^## / { exit }
      f && match($0, /^[[:space:]]*- F[0-9]+/) { s = substr($0, RSTART, RLENGTH); sub(/^[[:space:]]*- /, "", s); if (!(s in u)) { u[s] = 1; print s } }' "$f" 2>/dev/null)"
    cnt=0; nnew=0; new=""
    for id in $ids; do
      cnt=$((cnt + 1))
      if [[ "$seen" != *" ${id} "* ]]; then nnew=$((nnew + 1)); new="${new:+$new }${id}"; seen="${seen}${id} "; fi
    done
    oos="$(_rc_oos_lines "$f" | grep -c . || true)"
    rows+=("$(printf '  %s  %4s  %7s  %7s  %s' "$n" "$cnt" "$nnew" "${oos:-0}" "${new:--}")")
  done < <(for f in "$sd"/turns/[0-9][0-9][0-9]_reviewer.md "$sd"/turns/[0-9][0-9][0-9]_codex.md; do
             [[ -f "$f" ]] && printf '%s\t%s\n' "$(basename "$f")" "$f"
           done | sort | cut -f2-)
  [[ "${#rows[@]}" -gt 0 ]] || return 0
  {
    echo "지적 추세 (Reviewer 턴별, 새 지적 = 앞 턴에 없던 번호):"
    echo "  턴   지적  새 지적  범위 밖  새 지적 번호"
    skip=$(( ${#rows[@]} - max ))
    if [[ "$skip" -gt 0 ]]; then
      echo "  (앞 ${skip}턴 생략)"
      printf '%s\n' "${rows[@]:$skip}"
    else
      printf '%s\n' "${rows[@]}"
    fi
    echo "  사람에게 묻기 전에 이 표와 수렴 판단을 보이십시오. 새 지적이 턴마다 나오거나 같은 계열이 반복되면 연장이 아니라 「범위 밖으로 넘기고 종결」 을 권장안으로 둡니다."
  } >&2
}

# _sq <text> — 사람이 복사해 실행할 작은따옴표 인자로 바꿉니다. 대화형 zsh·bash 의 이력 참조(!)와 $·` 가 모두 글자 그대로 남습니다.
#   글 안의 작은따옴표는 '\'' 로 닫고 다시 엽니다.
_sq() { local q="'\\''"; printf "'%s'" "${1//\'/$q}"; }

# === 리뷰어 후보·순환·확인 턴 (spec D5·D6·D6b) ===
# 작업 AI 판별과 대상 서명은 한 번 구해 둔다. 아래 전역은 init_review_author 가 정한다.
AUTHOR_TOOL=""     # 작업 AI (SESSION 의 author-tool, 없으면 실행 때 판별)
AUTHOR_FAMILY=""   # 모델 계열 비교에 쓰는 값 — 지금은 작업 AI 이름과 같다
TARGET_SIG=""      # 이 턴이 보는 리뷰 대상 서명
INDEP_ALL=()       # PRIORITY 에서 작업 AI 와 계열이 같은 도구를 뺀 후보
SELF_ALL=()        # 계열이 작업 AI 와 같은 도구(독립 후보가 없을 때만 자기 리뷰로 쓴다)
ROT_ORDER=()       # 마지막으로 성공한 리뷰어의 다음 후보부터 원형으로 돈 INDEP_ALL
RUN_ORDER=()       # 이번 실행에서 차례로 시도할 도구
RUN_SELF=0         # 1 이면 RUN_ORDER 가 자기 리뷰 도구다
CONV_REASON=""     # review_converged_check 가 종결이 아니라고 본 사유

init_review_author() {
  AUTHOR_TOOL="$(session_branch_field "$SESSION_FILE" author-tool 2>/dev/null || true)"
  [[ -n "$AUTHOR_TOOL" ]] || AUTHOR_TOOL="$(review_author_tool)"
  AUTHOR_FAMILY="$AUTHOR_TOOL"
}

# review_split_priority — PRIORITY 를 독립 후보(INDEP_ALL)와 작업 AI 와 같은 계열(SELF_ALL)로 나눈다. agy 는 계열이 모델로 정해져 후보에 둔다.
review_split_priority() {
  local t seen=" " fam
  INDEP_ALL=(); SELF_ALL=()
  for t in $PRIORITY; do
    [[ "$seen" == *" $t "* ]] && continue
    seen="${seen}${t} "
    fam="$(review_tool_family "$t" "")"
    if [[ -n "$fam" && "$fam" == "$AUTHOR_FAMILY" ]]; then SELF_ALL+=("$t"); else INDEP_ALL+=("$t"); fi
  done
  return 0
}

# review_rotate_order — 마지막으로 성공한 리뷰어의 다음 후보부터 원형으로 도는 순서(ROT_ORDER). 첫 턴은 첫 후보다.
review_rotate_order() {
  local f="${session_dir}/reviewer_runs.tsv" last="" n i start=0
  n=${#INDEP_ALL[@]}
  ROT_ORDER=()
  [[ -f "$f" ]] && last="$(awk -F'\t' '!/^#/ && NF >= 7 { t = $2 } END { print t }' "$f")"
  if [[ -n "$last" ]]; then
    for ((i = 0; i < n; i++)); do
      if [[ "${INDEP_ALL[$i]}" == "$last" ]]; then start=$((i + 1)); break; fi
    done
  fi
  for ((i = 0; i < n; i++)); do ROT_ORDER+=("${INDEP_ALL[$(( (start + i) % n ))]}"); done
  return 0
}

# review_skip_kind_has <tool> <kind> — 이 대상 서명에서 그 도구가 그 사유로 빠진 기록이 있는가.
review_skip_kind_has() {
  awk -F'\t' -v t="$1" -v s="$TARGET_SIG" -v k="$2" '!/^#/ && $2 == t && $3 == s && $4 == k { f = 1 } END { exit !f }' \
    "${session_dir}/reviewer_skips.tsv" 2>/dev/null
}

# review_noobj_tools <runs_file> <sig> — 그 서명에서 독립 리뷰어(mode=reviewer)로 이의 없음을 낸 도구(공백 구분, 정렬).
review_noobj_tools() {
  awk -F'\t' -v s="$2" '!/^#/ && NF >= 9 && $8 == s && $9 == "no-objection" && $3 == "reviewer" { print $2 }' "$1" 2>/dev/null | sort -u | tr '\n' ' '
}

# review_note_skip <tool> <kind|-> <사유> — Tool History 에 skipped 줄을 남기고, kind 가 있으면 후보 제외 기록(reviewer_skips.tsv)도 남긴다.
review_note_skip() {
  append_tool_skip_note "$SESSION_FILE" "$1" "$3"
  [[ "$2" == "-" ]] || append_reviewer_skip "$session_dir" "${NEXT_TURN_NUMBER:-000}" "$1" "$TARGET_SIG" "$2" "$3"
  return 0
}

# review_tool_usable <tool> <indep|self> — 어댑터·바이너리가 있고(독립 후보 agy 는 모델 계열도 맞고) 쓸 수 있으면 rc 0.
# 쓸 수 없으면 안내와 skipped 기록을 남기고 rc 1. 독립 후보 agy 의 최종 모델 계열이 작업 AI 와 같으면 rc 2(자기 리뷰 후보).
review_tool_usable() {
  local tool="$1" phase="$2" bin chk fam
  if [[ ! -f "${script_dir}/adapter_${tool}.sh" ]]; then
    echo "어댑터 없음, 건너뜀: $tool — 이 설치의 리뷰 도구는 $(available_review_tools) 입니다. review-tools.json 우선순위에서 빼려면 /review-config setup" >&2
    review_note_skip "$tool" - "어댑터 없음"
    return 1
  fi
  bin="$(get_tool_config "$tool" "bin" "")"
  chk="${bin:-$tool}"
  if ! command -v "$chk" &>/dev/null; then
    echo "바이너리 없음, 건너뜀: ${tool} (${chk})" >&2
    review_note_skip "$tool" - "바이너리 없음 (${chk})"
    return 1
  fi
  if [[ "$phase" == "indep" && "$tool" == "agy" ]]; then
    # 계열은 규칙·옛 키·도구 기본을 모두 적용한 최종 모델 값으로 정한다. 경고는 실제 실행 때 한 번 낸다.
    resolve_review_selection "$tool" "$EXECUTION_PATH" "$REVIEW_TYPE" 2>/dev/null
    fam="$(review_tool_family "$tool" "$MODEL_VALUE")"
    if [[ -z "$fam" ]]; then
      echo "모델 계열 불명, 건너뜀: agy — review.agy.model 이나 rules 로 모델을 정하십시오" >&2
      review_note_skip "$tool" family-unknown "모델 계열 불명(review.agy.model 이나 rules 로 모델을 정하십시오)"
      return 1
    fi
    if [[ "$fam" == "$AUTHOR_FAMILY" ]]; then
      # 독립 후보에서는 빼되, 독립 후보가 없을 때 자기 리뷰 정책으로 판정할 후보로 남긴다(rc 2).
      echo "모델 계열이 작업 AI 와 같아 독립 후보에서 뺌: agy (${MODEL_VALUE})" >&2
      review_note_skip "$tool" same-family "모델 계열(${fam})이 작업 AI(${AUTHOR_TOOL})와 같음"
      return 2
    fi
  fi
  return 0
}

# review_build_run_order — 이번 실행에서 시도할 도구를 RUN_ORDER 에 정한다.
# 독립 후보를 원형 순서로 쓰고, 같은 대상 서명에서 실행에 실패한 후보는 뺀다(남는 후보가 없으면 다시 시도한다.
# RD_REVIEW_RETRY_SKIPPED=1 이면 뺀 후보도 다시 시도한다). 쓸 수 있는 독립 후보가 없을 때만 자기 리뷰 도구를 쓴다.
review_build_run_order() {
  local t kept=() urc
  RUN_ORDER=(); RUN_SELF=0
  review_split_priority
  review_rotate_order
  for t in ${ROT_ORDER[@]+"${ROT_ORDER[@]}"}; do
    urc=0; review_tool_usable "$t" indep || urc=$?
    if [[ "$urc" -eq 0 ]]; then RUN_ORDER+=("$t"); elif [[ "$urc" -eq 2 ]]; then SELF_ALL+=("$t"); fi
  done
  if [[ "${RD_REVIEW_RETRY_SKIPPED:-}" != "1" && ${#RUN_ORDER[@]} -gt 0 ]]; then
    for t in "${RUN_ORDER[@]}"; do
      review_skip_kind_has "$t" exec-fail || kept+=("$t")
    done
    if [[ ${#kept[@]} -gt 0 && ${#kept[@]} -lt ${#RUN_ORDER[@]} ]]; then
      echo "이 대상에서 실행에 실패한 후보는 건너뜁니다 (다시 시도하려면 RD_REVIEW_RETRY_SKIPPED=1): $(printf '%s ' "${RUN_ORDER[@]}")" >&2
      RUN_ORDER=("${kept[@]}")
    fi
  fi
  if [[ ${#RUN_ORDER[@]} -eq 0 ]]; then
    for t in ${SELF_ALL[@]+"${SELF_ALL[@]}"}; do
      if review_tool_usable "$t" self; then RUN_ORDER+=("$t"); RUN_SELF=1; fi
    done
  fi
  return 0
}

# compute_selection_inputs — 모델·effort 규칙 판정 입력 (spec D9). tier·바뀐 줄·바뀐 파일·content.
# 바뀐 줄·파일·content 는 diff-review 만 구한다. 계산이 안 되면 그 칸을 비우고 그 조건을 가진 규칙은 맞지 않는다.
compute_selection_inputs() {
  local t="" base head f nums rr
  local paths=()
  SEL_TIER="full"; SEL_LINES=""; SEL_FILES=""; SEL_CONTENT=""
  if declare -f risk_tier_from_request >/dev/null 2>&1; then
    t="$(risk_tier_from_request "${project_root}/${REVIEW_REQUEST_FILE:-REQUEST.md}" 2>/dev/null)" || t=""
  fi
  case "$t" in
    standard|full) SEL_TIER="$t" ;;
    *) if [[ "$EXECUTION_PATH" == "small-task" ]]; then SEL_TIER="standard"; fi ;;
  esac
  [[ "$REVIEW_TYPE" == "diff-review" ]] || return 0
  base="$(session_branch_field "$SESSION_FILE" review-base-oid 2>/dev/null || true)"
  head="$(session_branch_field "$SESSION_FILE" review-head-oid 2>/dev/null || true)"
  [[ -n "$base" && -n "$head" ]] || return 0
  rr="$(session_branch_field "$SESSION_FILE" review-repo 2>/dev/null || true)"
  nums="$(review_in_repo "$rr" git diff --numstat "$base" "$head" 2>/dev/null | awk -F'\t' '{ a = ($1 ~ /^[0-9]+$/) ? $1 : 0; d = ($2 ~ /^[0-9]+$/) ? $2 : 0; l += a + d; n++ } END { printf "%d %d", l, n }')" || nums=""
  if [[ -n "$nums" ]]; then SEL_LINES="${nums% *}"; SEL_FILES="${nums#* }"; fi
  while IFS= read -r f; do
    [[ -n "$f" ]] && paths+=("$f")
  done < <(review_in_repo "$rr" git diff --name-only "$base" "$head" 2>/dev/null)
  if ms_jq_available; then
    SEL_CONTENT="$(ms_review_content ${paths[@]+"${paths[@]}"})" || SEL_CONTENT=""
  fi
  return 0
}

# compute_turn_outcome — 어댑터가 성공한 턴의 결과(측정 열). 읽기 전용이고 읽지 못한 값은 -.
#   OUT_VERDICT no-objection|objection|user-question, OUT_BLOCKING 턴 뒤 Open Issues 항목 수, OUT_MEMO 이 턴의 메모: 줄 수,
#   OUT_BANNED 앞 Author 턴의 금지 범주 응답 수.
OUT_VERDICT="-"; OUT_BLOCKING="-"; OUT_MEMO="-"; OUT_BANNED="-"
compute_turn_outcome() {
  local st cp="${session_dir}/CHECKPOINT.md" prev
  OUT_VERDICT="-"; OUT_BLOCKING="-"; OUT_MEMO="-"; OUT_BANNED="-"
  st="$( { extract_section "$SESSION_FILE" "Status" 2>/dev/null || true; } | trim_blank_lines)"
  case "$st" in
    awaiting-author|awaiting-claude) OUT_VERDICT="objection" ;;
    awaiting-user)
      if reopen_session_converged "$session_dir"; then OUT_VERDICT="no-objection"; else OUT_VERDICT="user-question"; fi ;;
    closed) OUT_VERDICT="no-objection" ;;
  esac
  if [[ -f "$cp" ]]; then
    OUT_BLOCKING="$(awk '/^## Open Issues/ { s = 1; next } s && /^## / { exit }
      s && /^[ \t]*([-*+]|[0-9]+[.)])[ \t]/ && $0 !~ /^- (없음|None)\.?[ \t]*$/ { n++ } END { print n + 0 }' "$cp" 2>/dev/null)" || OUT_BLOCKING="-"
  fi
  if [[ -f "$EXPECTED_TURN_FILE" ]]; then
    OUT_MEMO="$(grep -cE '^[[:space:]]*(- )?메모:' "$EXPECTED_TURN_FILE" 2>/dev/null || true)"
  fi
  prev="${LATEST_TURN_FILE:-}"
  if [[ -n "$prev" && -f "$prev" && "$(basename "$prev")" =~ ^[0-9]{3}_(author|claude)\.md$ ]]; then
    OUT_BANNED="$(grep -c '금지 범주' "$prev" 2>/dev/null || true)"
  else
    OUT_BANNED="0"
  fi
  return 0
}

# review_converged_check <session_dir> — 종결 판정 한 곳 (spec D6b). rc 0 = 종결, rc 1 = 아님(사유는 CONV_REASON).
# 조건: Status 가 awaiting-user·closed, Open Issues 종결, 그리고 「같은 target-sig 에서 이의 없음을 낸 후보 ⊇ (후보 − 빠진 후보)」
# (남은 후보가 하나뿐이면 확인할 다른 후보가 없으므로 앞 두 조건만 본다 — 후보 하나인 설치는 지금과 같다)
# (비어 있지 않을 때) 이거나, 독립 후보가 모두 빠졌고 허용된 자기 리뷰 턴이 이의 없음일 때다.
# user-override 로 closed 된 세션은 그 의미대로 종결이다. reviewer_runs.tsv 에 target-sig 열이 없는 옛 세션은 Open Issues 종결만 본다.
# 빠진 후보 = 어댑터·바이너리가 지금 없는 후보, 그 대상 서명에서 실행에 실패했거나 계열이 맞지 않아 빠진 기록(reviewer_skips.tsv)이 있는 후보.
review_converged_check() {
  local sd="$1" sf="${1}/SESSION.md" runs="${1}/reviewer_runs.tsv" status closure sig noobj required="" missing="" t seen=" " selfn
  CONV_REASON=""
  status="$(extract_section "$sf" "Status" | trim_blank_lines)"
  case "$status" in
    awaiting-user|closed) ;;
    *) CONV_REASON="세션 상태가 ${status:-없음} 입니다 (awaiting-user·closed 가 아님)"; return 1 ;;
  esac
  closure="$(awk '$0 == "## Closure Reason" { f = 1; next } f && /^## / { exit } !f { next }
    /^[ \t]*<!--/ { next } NF { sub(/^[ \t]+/, ""); sub(/[ \t]+$/, ""); print; exit }' "$sf")"
  [[ "$closure" == "user-override" ]] && return 0
  if ! reopen_session_converged "$sd"; then CONV_REASON="$REOPEN_UNRESOLVED_REASON"; return 1; fi
  if [[ ! -f "$runs" ]] || ! review_runs_has_sig "$runs"; then return 0; fi
  sig="$(awk -F'\t' '!/^#/ && NF >= 9 { s = $8 } END { print s }' "$runs")"
  [[ -n "$sig" ]] || return 0
  TARGET_SIG="$sig"; session_dir="$sd"
  noobj="$(review_noobj_tools "$runs" "$sig")"
  for t in $PRIORITY; do
    [[ "$seen" == *" $t "* ]] && continue
    seen="${seen}${t} "
    local fam; fam="$(review_tool_family "$t" "")"
    [[ -n "$fam" && "$fam" == "$AUTHOR_FAMILY" ]] && continue
    [[ -f "${script_dir}/adapter_${t}.sh" ]] || continue
    command -v "$(get_tool_config "$t" bin "$t")" &>/dev/null || continue
    if review_skip_kind_has "$t" exec-fail || review_skip_kind_has "$t" same-family || review_skip_kind_has "$t" family-unknown; then continue; fi
    required="${required}${t} "
  done
  # 후보가 하나뿐이면 지금과 같다: 그 도구가 돌았고 Open Issues 가 종결이면 종결이다(위에서 확인).
  local nreq=0
  for t in $required; do nreq=$((nreq + 1)); done
  [[ "$nreq" -eq 1 ]] && return 0
  for t in $required; do
    [[ " $noobj " == *" $t "* ]] || missing="${missing}${t} "
  done
  if [[ -z "$missing" ]]; then
    [[ -n "${noobj// /}" ]] && return 0
    selfn="$(awk -F'\t' -v s="$sig" '!/^#/ && NF >= 9 && $8 == s && $9 == "no-objection" && $3 == "self-review" { n++ } END { print n + 0 }' "$runs")"
    if [[ -z "$required" && "$selfn" -gt 0 ]]; then return 0; fi
    CONV_REASON="독립 리뷰어의 이의 없음 기록이 없습니다"
    return 1
  fi
  CONV_REASON="확인 턴이 남았습니다 — 아직 이의 없음을 내지 않은 후보: ${missing% }"
  return 1
}

# confirm_turn_pending <session_dir> — 앞 Reviewer 턴 뒤에 이어지는 확인 턴을 기다리는 세션인가
# (awaiting-reviewer·Reviewer, 최신 턴이 Reviewer 턴이고 Reopen History 에 그 턴을 가리키는 confirm 줄이 있음).
confirm_turn_pending() {
  local latest
  [[ "$STATUS" == "awaiting-reviewer" && "$CURRENT_OWNER" == "Reviewer" ]] || return 1
  latest="$(_latest_turn_file "$1")"
  [[ "$latest" =~ ^[0-9]{3}_(reviewer|codex)\.md$ ]] || return 1
  extract_section "$SESSION_FILE" "Reopen History" | grep -qF -- " ${latest} 뒤 confirm: "
}

# review_confirm_step — Reviewer 턴이 awaiting-user 로 수렴했을 때, 같은 대상 서명에서 아직 이의 없음을 내지 않은
# 사용 가능한 후보가 남았으면 SESSION 을 awaiting-reviewer·Reviewer 로 되돌려 확인 턴을 남긴다 (spec D6).
# 후보 하나뿐인 설치, 사람 질문 대기, 자기 리뷰 턴, 턴 한도에 닿은 경우는 건드리지 않는다.
CONFIRM_NOTE=""
review_confirm_step() {
  local runs="${session_dir}/reviewer_runs.tsv" noobj t remaining=() line
  [[ "$updated_status" == "awaiting-user" ]] || return 0
  [[ -f "$runs" ]] && review_runs_has_sig "$runs" || return 0
  reopen_session_converged "$session_dir" || return 0
  noobj="$(review_noobj_tools "$runs" "$TARGET_SIG")"
  review_rotate_order
  for t in ${ROT_ORDER[@]+"${ROT_ORDER[@]}"}; do
    [[ " $noobj " == *" $t "* ]] && continue
    if [[ "${RD_REVIEW_RETRY_SKIPPED:-}" != "1" ]] && review_skip_kind_has "$t" exec-fail; then continue; fi
    review_tool_usable "$t" indep || continue
    remaining+=("$t")
  done
  [[ ${#remaining[@]} -gt 0 ]] || return 0
  if [[ "$NEXT_TURN_INDEX" -ge "$turn_limit" ]]; then
    echo "확인 턴이 남았지만 턴 한도(${turn_limit})에 닿아 만들 수 없습니다 — 남은 후보: ${remaining[*]}" >&2
    return 0
  fi
  line="- $(date '+%Y-%m-%d %H:%M') $(basename "$EXPECTED_TURN_FILE") 뒤 confirm: ${remaining[0]} — 남은 후보 확인 턴"
  if ! apply_author_handoff "$SESSION_FILE" "$EXPECTED_TURN_FILE" "$line" ""; then
    echo "경고: 확인 턴 전환에 실패했습니다 — 세션은 awaiting-user 그대로입니다. 남은 후보: ${remaining[*]}" >&2
    return 0
  fi
  updated_status="awaiting-reviewer"
  CONFIRM_NOTE="확인 턴이 남았습니다 — 같은 명령을 다시 실행하십시오 (다음 후보: ${remaining[0]})"
  return 0
}

# write_review_metrics_report — 리뷰 세션이 종결될 때 측정 기록을 한 파일로 모은다 (spec D10).
# rd-workflow-workspace/reports/review-metrics/<세션 폴더 이름>.tsv. 같은 세션을 다시 열면 덮어쓴다.
# turn 행은 turn_metrics.tsv 의 행(24열로 채움), finding 행은 Reviewer 턴의 지적 번호마다 한 줄이고 결말은 그 번호에 대한
# 마지막 Author 응답 줄 「- F<n> — <말>」 에서 읽는다(응답이 없으면 미응답, 말머리를 못 알아보면 미분류).
write_review_metrics_report() {
  local sd="$session_dir" out_dir="${project_root}/rd-workflow-workspace/reports/review-metrics" out tmp tm="${session_dir}/turn_metrics.tsv"
  local f n ids id af an txt oc me rtool last_txt
  out="${out_dir}/$(basename "$sd").tsv"
  mkdir -p "$out_dir" 2>/dev/null || return 1
  tmp="$(mktemp "${out_dir}/.rm.XXXXXX")" || return 1
  {
    printf '# kind\tturn\treview_type\ttool\teffort\tprompt_bytes\ttarget_bytes\tstart_epoch\tend_epoch\twall_seconds\tstatus\tmodel\ttokens\tauthor_tool\tmodel_basis\teffort_basis\ttier\tchanged_lines\tchanged_files\tcontent_kind\ttarget_sig\tverdict\tblocking_n\tmemo_n\tbanned_n\n'
    printf '# kind\tturn\ttool\tmodel\teffort\tissue\toutcome\n'
    if [[ -f "$tm" ]]; then
      awk -F'\t' '!/^#/ && NF > 0 { printf "turn"; for (i = 1; i <= 24; i++) printf "\t%s", (i <= NF ? $i : "-"); printf "\n" }' "$tm"
    fi
    for f in "${sd}"/turns/[0-9][0-9][0-9]_reviewer.md "${sd}"/turns/[0-9][0-9][0-9]_codex.md; do
      [[ -f "$f" ]] || continue
      n="$(basename "$f")"; n="${n:0:3}"
      ids="$(awk '/^## Findings[[:space:]]*$/ { f = 1; next } f && /^## / { exit }
        f && match($0, /^[[:space:]]*- F[0-9]+/) { s = substr($0, RSTART, RLENGTH); sub(/^[[:space:]]*- /, "", s); if (!(s in u)) { u[s] = 1; print s } }' "$f" 2>/dev/null)"
      me="-"$'\t'"-"; rtool="-"
      if [[ -f "$tm" ]]; then
        me="$(awk -F'\t' -v t="$((10#$n))" '!/^#/ && $1 + 0 == t && $10 == "ok" { m = $11; e = $4 } END { print (m == "" ? "-" : m) "\t" (e == "" ? "-" : e) }' "$tm")"
        rtool="$(awk -F'\t' -v t="$((10#$n))" '!/^#/ && $1 + 0 == t && $10 == "ok" { r = $3 } END { print (r == "" ? "-" : r) }' "$tm")"
      fi
      for id in $ids; do
        last_txt=""
        for af in "${sd}"/turns/[0-9][0-9][0-9]_author.md "${sd}"/turns/[0-9][0-9][0-9]_claude.md; do
          [[ -f "$af" ]] || continue
          an="$(basename "$af")"; an="${an:0:3}"
          [[ "$((10#$an))" -gt "$((10#$n))" ]] || continue
          txt="$(grep -E "^[[:space:]]*- ${id} — " "$af" 2>/dev/null | tail -n 1 | sed -E "s/^[[:space:]]*- ${id} — //")" || txt=""
          [[ -n "$txt" ]] && last_txt="$txt"
        done
        txt="$last_txt"
        case "$txt" in
          "") oc="미응답" ;;
          수용*) oc="수용" ;;
          반박*) oc="반박" ;;
          보류*) oc="보류" ;;
          범위\ 밖*) oc="범위 밖" ;;
          금지\ 범주*) oc="금지 범주" ;;
          재제기*) oc="재제기" ;;
          판정*) oc="판정"; if [[ "$txt" =~ ^판정\(([^\)]*)\) ]]; then oc="판정(${BASH_REMATCH[1]})"; fi ;;
          *) oc="미분류" ;;
        esac
        printf 'finding\t%s\t%s\t%s\t%s\t%s\n' "$n" "$rtool" "$me" "$id" "$oc"
      done
    done
  } > "$tmp" 2>/dev/null || { rm -f "$tmp"; return 1; }
  mv "$tmp" "$out" || { rm -f "$tmp"; return 1; }
  return 0
}

# 종결 결정 뒤 확인 턴의 --decision 표식입니다. override_confirm_steps 가 안내 명령에 넣고, confirm_turn_closable 이 찾습니다.
CONFIRM_MARK="(종결 결정 — 리뷰 뒤 변경 확인)"

# _latest_turn_file <session-dir> — 번호가 가장 큰 턴 파일 이름(없으면 빈 값).
_latest_turn_file() {
  local f
  for f in "$1"/turns/[0-9][0-9][0-9]_*.md; do [[ -f "$f" ]] && basename "$f"; done | sort | tail -1
}

# confirm_turn_closable <session-dir> — 사람의 종결 결정 뒤 확인 턴을 마치고 Reviewer 가 Author 에게 넘긴 세션인지 봅니다.
#   종결 결정은 확인 턴 전에 이미 내려졌으므로, 이 세션은 awaiting-author 여도 --override 를 받습니다.
#   조건: Status awaiting-author, 최신 턴이 Reviewer 턴, Reopen History 의 마지막 재개 줄(--decision·--reopen)이
#   결정 재개이고 결정 본문이 ${CONFIRM_MARK} 로 끝남. 재개 종류는 기록 머리(「- 날짜 시각 NNN_*.md 뒤 …재개: 」)로 가립니다.
#   옵션 없는 Author 인계는 재개 줄을 남기지 않으므로 그 뒤 확인 턴을 이어도 결정이 유지되고, 다른 --decision·--reopen 이 오면 풀립니다.
#   근거는 대조하지 않습니다. 확인 턴의 보호 범주 이의를 사람에게 다시 물어 받은 새 근거로 종결할 수 있어야 하고,
#   awaiting-user 의 --override 도 사람의 말을 그대로 근거로 받습니다. rc 0 = 받음 / rc 1 = 아님
_REOPEN_HEAD_RE='^- [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2} [0-9]{3}_[a-z]+\.md 뒤 '
_last_reopen_line() {
  extract_section "$SESSION_FILE" "Reopen History" | grep -E "${_REOPEN_HEAD_RE}(사용자 결정으로 )?재개: " | tail -1
}
confirm_turn_closable() {
  local sd="$1" line
  [[ "$STATUS" == "awaiting-author" ]] || return 1
  [[ "$(_latest_turn_file "$sd")" =~ ^[0-9]{3}_(reviewer|codex)\.md$ ]] || return 1
  line="$(_last_reopen_line)"
  [[ "$line" =~ ${_REOPEN_HEAD_RE}사용자\ 결정으로\ 재개:\ (.*)$ ]] || return 1
  [[ "${BASH_REMATCH[1]}" == *" ${CONFIRM_MARK}" ]]
}

# override_confirm_steps <session-dir> — 사람이 종결을 정했지만 마지막 리뷰 뒤 보호 경로가 바뀐 세션의 다음 명령 순서.
#   종결 결정은 다시 묻지 않습니다. 바뀐 부분만 리뷰어 확인 1회를 받고, 그 결과로 seal 또는 같은 근거의 --override 를 합니다.
#   턴 한도를 넘는 확인 턴이면 필요한 --extend-turns 를 함께 냅니다(전역 turn_limit·OVERRIDE_TEXT 를 읽습니다).
override_confirm_steps() {
  local sd="$1" rel qrel latest n=0 author reviewer ext="" step1 run
  rel="${sd#${project_root}/}"; qrel="$(_sq "$rel")"
  latest="$(_latest_turn_file "$sd")"
  [[ "$latest" =~ ^([0-9]{3})_ ]] && n=$((10#${BASH_REMATCH[1]}))
  if [[ "$latest" =~ ^[0-9]{3}_(author|claude)\.md$ ]]; then
    # 이미 써 둔 Author 턴이 다음 Reviewer 에게 넘길 턴입니다(실행기도 이 턴을 넘깁니다).
    author="$latest"; reviewer="$(printf '%03d' $((n + 1)))"
    step1="리뷰 뒤 바뀐 내용을 대기 중인 Author 턴 ${rel}/turns/${author} 에 반영합니다."
  else
    author="$(printf '%03d' $((n + 1)))_author.md"; reviewer="$(printf '%03d' $((n + 2)))"
    step1="리뷰 뒤 바뀐 내용을 Author 턴 ${rel}/turns/${author} 로 씁니다."
  fi
  if [[ "$turn_limit" =~ ^[0-9]+$ && $((10#$reviewer)) -gt "$turn_limit" ]]; then
    ext=" --extend-turns $((10#$reviewer - turn_limit))"
  fi
  # awaiting-author(확인 턴을 이미 마친 세션)는 --decision 을 받지 않습니다. 옵션 없는 인계가 확인 턴을 돌리고 종결 결정은 유지됩니다.
  if [[ "$STATUS" == "awaiting-author" ]]; then
    run="bash rd-workflow/scripts/run_review_turn.sh ${qrel}${ext}"
  else
    run="bash rd-workflow/scripts/run_review_turn.sh ${qrel} --decision $(_sq "${OVERRIDE_TEXT} ${CONFIRM_MARK}")${ext}"
  fi
  echo "  사람의 종결 결정은 다시 묻지 않습니다. 리뷰 뒤 바뀐 부분만 리뷰어 확인 1회(턴 ${reviewer})를 받고 종결합니다."
  echo "    1. ${step1}"
  echo "    2. ${run}"
  echo "    3. 확인 턴이 이의 없음으로 끝나면 그대로 종결 상태입니다. 이의가 남았고(awaiting-author 여도 됩니다) 새 이의가 기본 사용 경로 결함·데이터 손실·보안이 아니면"
  echo "       다시 묻지 않고 bash rd-workflow/scripts/run_review_turn.sh ${qrel} --override $(_sq "$OVERRIDE_TEXT") 로 종결합니다."
  echo "       새 이의가 그 셋 가운데 하나이면 그 이의를 보이고 사람에게 다시 묻습니다. 사람이 그래도 종결하면 그 사람의 말을 근거로 --override 를 실행합니다."
  echo "    4. 트리가 바뀌었으므로 seal 전에 현재 트리의 검증 증거를 남깁니다: bash rd-workflow/scripts/verify_record.sh -- <이 저장소의 검증 명령>"
  echo "       그다음 bash rd-workflow/scripts/rd review seal ${qrel} 로 종결 마커를 만듭니다."
}

# override_seal_precheck <session-dir> — 종결해도 rd review seal 이 거부할 세션을 종결 전에 거릅니다.
#   새 검증으로 고칠 수 없는 두 조건만 봅니다: 실제로 실행된 리뷰어 턴 기록, 마지막 리뷰 뒤 보호 경로 변경.
#   reviewed OID 가 있는 diff-review 세션만 대상입니다(seal 이 이 두 검사를 하는 세션과 같습니다).
#   보호 경로 비교는 seal 과 같습니다: fr 세션은 fr 이 바꾼 경로의 한정 해시(rd_fr_changes_hash)로 비교하고,
#   계산할 수 없으면 전체 보호 트리로 비교합니다. fr 여부는 seal 과 같이 task-state 의 fr-branch(rd_branch_mode)로 정합니다.
#   rc 0 = 진행 / rc 1 = 사유와 다음 행동 안내
override_seal_precheck() {
  local sd="$1" rtype head runs nvalid=0 turn blob tf cur rh="" ch="" fr_val policy guard="${script_dir}/hooks/_guard_common.sh"
  local next="  결정을 반영한 Author 턴을 쓰고 --decision \"<사용자 결정>\" 으로 리뷰어 턴을 받으십시오. 그 뒤에도 사람이 덮기로 하면 --override 를 다시 실행합니다."
  rtype="$(extract_section "$SESSION_FILE" "Review Type" | trim_blank_lines | awk 'NR==1')"
  [[ "$rtype" == "diff-review" ]] || return 0
  head="$(session_branch_field "$SESSION_FILE" "review-head-oid")"
  [[ -n "$head" ]] || return 0
  runs="${sd}/reviewer_runs.tsv"
  if [[ -f "$runs" ]]; then
    while IFS=$'\t' read -r turn blob; do
      tf="${sd}/turns/${turn}_reviewer.md"
      [[ -f "$tf" ]] || continue
      cur="$(git -C "$project_root" hash-object "$tf" 2>/dev/null)" || continue
      [[ -n "$cur" && "$cur" == "$blob" ]] && nvalid=$((nvalid + 1))
    done < <(awk -F'\t' '/^#/ || NF == 0 { next } { last[$1] = $0 }
      END { for (k in last) { n = split(last[k], c, "\t"); if ((n == 7 || n == 9) && k ~ /^[0-9][0-9][0-9]$/) print k "\t" c[5] } }' "$runs" 2>/dev/null)
  fi
  if [[ "$nvalid" -eq 0 ]]; then
    echo "--override 를 받을 수 없습니다 — 실제로 실행된 리뷰어 턴 기록이 없어 종결해도 rd review seal 이 거부합니다 (${runs#${project_root}/})." >&2
    echo "$next" >&2
    return 1
  fi
  # 기록 한 장으로 리뷰하는 세션(rd light)은 task-state·seal 을 쓰지 않습니다. 리뷰한 트리와 지금 트리만 견줍니다.
  if [[ -n "$(session_scope_field "$SESSION_FILE" request-file)" ]]; then
    local rr; rr="$(session_branch_field "$SESSION_FILE" "review-repo")"
    if ! review_in_repo "$rr" git diff --quiet "$head" HEAD >/dev/null 2>&1; then
      echo "--override 를 받을 수 없습니다 — 마지막 리뷰(review-head-oid ${head}) 뒤 코드가 바뀌었습니다." >&2
      echo "$next" >&2
      return 1
    fi
    return 0
  fi
  if ! declare -f rd_protected_tree_hash >/dev/null 2>&1; then
    echo "--override 를 받을 수 없습니다 — 보호 경로 대조 함수(_state_common.sh)를 불러올 수 없어 판정할 수 없습니다." >&2
    return 1
  fi
  local mode
  if ! declare -f state_read_field >/dev/null 2>&1 || ! declare -f rd_branch_mode >/dev/null 2>&1; then
    echo "--override 를 받을 수 없습니다 — task-state 판정 함수(_state_common.sh)를 불러올 수 없어 판정할 수 없습니다." >&2
    return 1
  fi
  fr_val="$(state_read_field "fr-branch")"
  if ! mode="$(rd_branch_mode "$fr_val" 2>/dev/null)"; then
    echo "--override 를 받을 수 없습니다 — task-state 의 fr-branch 값('${fr_val}')으로 branch mode 를 정할 수 없어 rd review seal 도 거부합니다." >&2
    return 1
  fi
  if [[ "$mode" == "fr" && -f "$guard" ]]; then
    # rd_fr_changes_hash 는 hooks/_guard_common.sh 에 있습니다. 전역을 덮지 않도록 서브셸에서 불러 계산합니다.
    if ! rh="$( source "$guard" >/dev/null 2>&1 && rd_fr_changes_hash "$head" 2>/dev/null )" \
       || ! ch="$( source "$guard" >/dev/null 2>&1 && rd_fr_changes_hash HEAD 2>/dev/null )" \
       || [[ -z "$rh" || -z "$ch" ]]; then
      rh=""; ch=""
    fi
  fi
  if [[ -z "$rh" ]]; then
    if ! rh="$(rd_protected_tree_hash "$head" 2>/dev/null)" || ! ch="$(rd_protected_tree_hash HEAD 2>/dev/null)"; then
      echo "--override 를 받을 수 없습니다 — 보호 경로 해시를 계산할 수 없어 판정할 수 없습니다 (review-head-oid ${head})." >&2
      return 1
    fi
  fi
  if [[ "$rh" != "$ch" ]]; then
    echo "--override 를 받을 수 없습니다 — 마지막 리뷰(review-head-oid ${head}) 뒤 보호 경로가 바뀌어, 종결해도 rd review seal 이 재리뷰를 요구합니다." >&2
    policy="$(session_branch_field "$SESSION_FILE" "review-head-policy")"
    if [[ "$policy" == "pinned" ]]; then
      echo "  이 세션은 리뷰 head 가 고정(pinned)돼 --decision 으로도 같은 head 를 다시 봅니다. bash rd-workflow/scripts/prepare_review_pipeline.sh diff 로 새 세션을 만들어 바뀐 내용을 리뷰하십시오." >&2
    else
      override_confirm_steps "$sd" >&2
    fi
    return 1
  fi
  return 0
}

# apply_user_override <session-dir> — 사람이 남은 이의를 덮고 종결합니다 (--override).
#   rc 0 = 종결 / rc 1 = SESSION 원본 그대로 + 사유
# SESSION 은 Status 를 closed, Closure Reason 값을 user-override, 그 아래에 근거 줄을 씁니다.
# Closure Reason 절의 주석 줄은 그대로 두고, 절이 없으면 파일 끝에 만듭니다. Reviewer 턴은 돌리지 않습니다.
# CHECKPOINT 의 Open Issues 는 seal 이 `- 없음` 만 종결로 받으므로, 첫 줄을 `- 없음` 으로 바꾸고 남은 이의 원문을
# 「사용자 종결(…)」 문단에 옮깁니다(빈 줄 뒤 문단은 판정기가 보지 않습니다). 이 형식은 손으로 종결하던 세션과 같습니다.
apply_user_override() {
  local session_dir="$1" rel tmp rc st cr basis_line trail_nl=1 cp_file cp_tmp cp_bak note resume=0
  rel="${session_dir#${project_root}/}"
  if [[ "$STATUS" != "awaiting-user" ]] && ! confirm_turn_closable "$session_dir"; then
    echo "--override 는 사람 결정을 기다리는 awaiting-user 세션과 종결 결정 뒤 확인 턴을 마친 세션에만 씁니다 (status=${STATUS})." >&2
    return 1
  fi
  # 이전 --override 가 CHECKPOINT 를 정리한 뒤 SESSION 교체 전에 멈췄으면 SESSION 기록만 이어 씁니다.
  if override_checkpoint_done "$session_dir"; then
    resume=1
  else
    session_unresolved_confirmed "$session_dir" || return 1
  fi
  override_seal_precheck "$session_dir" || return 1
  basis_line="근거: $(date '+%Y-%m-%d') ${OVERRIDE_TEXT}"
  if [[ "$resume" == "1" ]]; then
    # 이어 하기는 CHECKPOINT 종결 문단에 남은 근거(날짜 포함)를 그대로 씁니다. 다른 근거면 기록이 갈리므로 거부합니다.
    # 근거는 종결 문단의 표시 줄 바로 다음 줄에 한 줄로 있습니다(이의 원문과 섞이지 않습니다).
    local stored re_basis='^(근거: [0-9]{4}-[0-9]{2}-[0-9]{2} (.*))$'
    stored="$(awk -v m="$OVERRIDE_NOTE_MARK" 'f { print; exit } index($0, m) { f = 1 }' "${session_dir}/CHECKPOINT.md")"
    if ! [[ "$stored" =~ $re_basis ]]; then
      echo "--override 를 이어 할 수 없습니다 — CHECKPOINT 의 「사용자 종결」 문단에서 이전 근거를 읽을 수 없습니다." >&2
      return 1
    fi
    if [[ "${BASH_REMATCH[2]}" != "$OVERRIDE_TEXT" ]]; then
      echo "--override 를 이어 할 수 없습니다 — 이전 --override 실행이 CHECKPOINT 에 남긴 근거와 다릅니다." >&2
      echo "  남은 근거: ${BASH_REMATCH[1]}" >&2
      echo "  같은 근거로 다시 실행하면 종결을 이어 합니다: --override \"${BASH_REMATCH[2]}\"" >&2
      return 1
    fi
    basis_line="${BASH_REMATCH[1]}"
  fi
  [[ -s "$SESSION_FILE" && -n "$(tail -c 1 "$SESSION_FILE")" ]] && trail_nl=0
  tmp="$(mktemp "${session_dir}/.SESSION.md.XXXXXX")" || {
    echo "review turn: 임시 파일 생성 실패 — SESSION 을 바꾸지 않고 중단합니다." >&2
    return 1
  }
  # 값 줄: Closure Reason 절에서 주석(<!-- … -->)·빈 줄이 아닌 첫 줄. 그 뒤 같은 절의 기존 `근거:` 줄은 지웁니다.
  RD_BASIS_LINE="$basis_line" awk -v trail_nl="$trail_nl" '
    BEGIN { bl = ENVIRON["RD_BASIS_LINE"] }
    function emit(line) { if (started) printf "\n"; printf "%s", line; started = 1 }
    function flush_cr() { if (sec == "## Closure Reason" && !done) { emit("user-override"); emit(bl); done = 1 } }
    /^## / { flush_cr(); sec = $0; seen = 0; incomment = 0; if ($0 == "## Closure Reason") had = 1; emit($0); next }
    sec == "## Status" && !seen && NF { emit("closed"); seen = 1; next }
    sec == "## Closure Reason" {
      if (incomment || $0 ~ /^[[:space:]]*<!--/) { incomment = ($0 !~ /-->/); emit($0); next }
      if ($0 ~ /^[[:space:]]*(- )?근거:/) next
      if (!done && NF) { emit("user-override"); emit(bl); done = 1; next }
    }
    { emit($0) }
    END {
      flush_cr()
      if (!had) { emit(""); emit("## Closure Reason"); emit("user-override"); emit(bl) }
      if (started && trail_nl) printf "\n"
    }' "$SESSION_FILE" > "$tmp"
  rc=$?
  st="$(extract_section "$tmp" "Status" | trim_blank_lines)"
  cr="$(extract_section "$tmp" "Closure Reason" | grep -v '^[[:space:]]*<!--' | trim_blank_lines | awk 'NR==1')"
  if [[ "$rc" != "0" || "$st" != "closed" || "$cr" != "user-override" ]] || ! grep -qxF -- "$basis_line" "$tmp"; then
    rm -f "$tmp"
    echo "review turn: user-override 기록 검증 실패 (status='${st}', closure='${cr}') — SESSION 을 바꾸지 않고 중단합니다." >&2
    return 1
  fi
  # 사람용 결정 표시를 먼저 씁니다. 실패하면 SESSION·CHECKPOINT 를 바꾸지 않으므로 같은 명령을 다시 실행해 이어 갈 수 있습니다.
  # 같은 근거의 표시가 이미 있으면(이어 하기·재실행) 다시 더하지 않습니다.
  # 표시는 사람이 내린 결정이고 적용 완료를 뜻하지 않습니다. 적용 여부는 SESSION 의 Status·Closure Reason 이 정본입니다.
  # 비교 값은 환경 변수로 넘겨 awk -v 의 백슬래시 해석을 피합니다.
  local ua_body="결정: 남은 이의를 덮고 종결하기로 정함(user-override). ${basis_line} — 적용 여부는 SESSION.md 의 Status·Closure Reason 에서 확인"
  # LC_ALL=C: macOS awk 는 en_US.UTF-8 에서 한글만 다른 근거를 == 로 같다고 해 새 결정을 적지 않는다.
  if ! RD_UA_WANT="$ua_body" LC_ALL=C awk '
      BEGIN { want = ENVIRON["RD_UA_WANT"] }
      $0 == "## User Decision" { f = 1; next } f && /^## / { exit }
      f { n = length($0) - length(want); if (n >= 0 && substr($0, n + 1) == want && (n == 0 || substr($0, n, 1) == " ")) { found = 1; exit } }
      END { exit !found }' "$USER_ACTION_FILE" 2>/dev/null; then
    if ! append_user_decision "$USER_ACTION_FILE" "- $(date '+%Y-%m-%d %H:%M') ${ua_body}"; then
      rm -f "$tmp"
      echo "review turn: ${rel}/USER_ACTION.md 에 결정을 기록하지 못했습니다 — SESSION·CHECKPOINT 를 바꾸지 않고 중단합니다. 원인을 고친 뒤 같은 --override 를 다시 실행하십시오." >&2
      return 1
    fi
  fi
  if [[ "$resume" == "1" ]]; then
    if ! mv "$tmp" "$SESSION_FILE"; then
      rm -f "$tmp"
      echo "review turn: SESSION 교체(mv) 실패 — 바꾸지 않고 중단합니다. 원인을 고친 뒤 같은 --override 를 다시 실행하십시오." >&2
      return 1
    fi
    echo "리뷰 세션 종결 이어 하기: CHECKPOINT 는 이전 --override 실행이 이미 정리했습니다. SESSION 의 종결 기록을 썼습니다." >&2
  else
    cp_file="${session_dir}/CHECKPOINT.md"
    note="사용자 종결($(date '+%Y-%m-%d'), ${OVERRIDE_NOTE_MARK}"
    cp_tmp="$(mktemp "${session_dir}/.CHECKPOINT.md.XXXXXX")" || { rm -f "$tmp"; echo "review turn: 임시 파일 생성 실패 — SESSION 을 바꾸지 않고 중단합니다." >&2; return 1; }
    RD_OVERRIDE_NOTE="$note" RD_BASIS_LINE="$basis_line" awk '
      BEGIN { note = ENVIRON["RD_OVERRIDE_NOTE"]; basis = ENVIRON["RD_BASIS_LINE"] }
      function flush() {
        if (sec && !done) { print "- 없음"; print ""; print note; print basis; print "원문: " orig; print ""; done = 1 }
      }
      /^## / { if (sec) flush(); sec = ($0 == "## Open Issues"); print; next }
      sec && /^[ \t]*<!--/ { next }
      sec && NF { l = $0; sub(/^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/, "", l); sub(/[ \t]+$/, "", l); orig = orig (orig == "" ? "" : " / ") l; next }
      sec { next }
      { print }
      END { if (sec) flush() }' "$cp_file" > "$cp_tmp"
    rc=$?
    if [[ "$rc" != "0" ]] || [[ "$(awk -f "${script_dir}/hooks/_open_issues.awk" "$cp_tmp" 2>/dev/null)" != "ok" ]] || ! grep -qxF -- "$note" "$cp_tmp" || ! grep -qxF -- "$basis_line" "$cp_tmp"; then
      rm -f "$tmp" "$cp_tmp"
      echo "review turn: CHECKPOINT 의 Open Issues 정리 검증 실패 — SESSION·CHECKPOINT 를 바꾸지 않고 중단합니다." >&2
      return 1
    fi
    cp_bak="$(mktemp "${session_dir}/.CHECKPOINT.bak.XXXXXX")" && cp "$cp_file" "$cp_bak" || { rm -f "$tmp" "$cp_tmp" "${cp_bak:-}"; echo "review turn: CHECKPOINT 백업 실패 — 바꾸지 않고 중단합니다." >&2; return 1; }
    if ! mv "$cp_tmp" "$cp_file"; then
      rm -f "$tmp" "$cp_tmp" "$cp_bak"
      echo "review turn: CHECKPOINT 교체(mv) 실패 — SESSION·CHECKPOINT 를 바꾸지 않고 중단합니다." >&2
      return 1
    fi
    if ! mv "$tmp" "$SESSION_FILE"; then
      rm -f "$tmp"
      if mv "$cp_bak" "$cp_file" 2>/dev/null; then
        echo "review turn: SESSION 교체(mv) 실패 — CHECKPOINT 를 되돌리고 중단합니다. 원인을 고친 뒤 같은 --override 를 다시 실행하십시오." >&2
      else
        echo "review turn: SESSION 교체(mv) 실패 — CHECKPOINT 도 되돌리지 못했습니다. 정리 전 CHECKPOINT 는 ${cp_bak#${project_root}/} 에 남깁니다." >&2
        echo "  원인을 고친 뒤 같은 --override 를 다시 실행하면 종결을 이어 합니다. 종결하지 않기로 했으면 그 백업을 CHECKPOINT.md 로 되돌리십시오." >&2
      fi
      return 1
    fi
    rm -f "$cp_bak"
  fi
  echo "리뷰 세션 종결: 사람의 결정으로 남은 이의를 덮고 종결했습니다 (Status closed, Closure Reason user-override)." >&2
  echo "  ${basis_line}" >&2
  echo "  CHECKPOINT 의 Open Issues 를 '- 없음' 으로 바꾸고 남은 이의 원문을 「사용자 종결」 문단에 옮겼습니다." >&2
  [[ -n "$(session_scope_field "$SESSION_FILE" request-file)" ]] \
    || echo "  다음 단계: 검증 증거를 확인한 뒤 bash rd-workflow/scripts/rd review seal ${rel} 로 종결 마커를 만드십시오." >&2
  return 0
}

# --- 어댑터 신호 전달과 유한 정리 (change spec codex-adapter-turn-loss-and-reap §2.2) ---
# 어댑터를 백그라운드로 띄우고 wait 한다. 포그라운드 자식이 실행 중이면 bash 는 신호 trap 을
# 자식 종료까지 미루므로 포그라운드로는 신호를 가로챌 수 없다.
# 수명: A(rr_init ~ spawn 직전) B(spawn ~ rr_pid 대입 전) C(rr_adopt 직후) D(wait 중) E(수거 후).
# **trap '' (신호 잠금)은 어댑터 spawn 뒤 rr_begin_terminate 에서만 쓴다.** 무시(ignore) 상태는
# 자식이 상속하고 자식이 그 신호의 trap 을 설치할 수 없게 만든다. spawn 전에는 기록 전용 trap 이다.
# 대상은 이번 실행의 rr_pid 하나다 (pkill·이름 매칭·프로세스 그룹 전체 kill 을 쓰지 않는다).
rr_sig=""
rr_sig_rc=""
rr_pid=""
rr_spawned=""
rr_grace_expired=0
rr_terminating=0
rr_int_checked=0

# bash 는 비대화형 셸이 시작 때 무시(ignore)된 신호를 trap 으로 되돌릴 수 없다. 부모가 `cmd &` 로
# 이 스크립트를 띄우면 SIGINT 가 무시된 채 시작되어 INT 로는 어댑터 정리가 일어나지 않는다
# (HUP·TERM 은 영향 없음). trap 재설정이 불가능하므로 한계를 실행당 한 번 알린다.
# 감지: 상속된 무시 상태는 `trap -p` 에 나타나지 않으므로, INT trap 을 건 직후에도 `trap -p INT`
# 가 비어 있으면 trap 이 적용되지 않은 것(= 무시 상태로 시작)이다.
rr_warn_int_ignored() {
  [[ "$rr_int_checked" -eq 1 ]] && return 0
  rr_int_checked=1
  if [[ -z "$(trap -p INT)" ]]; then
    echo "주의: 이 실행은 SIGINT 가 무시된 채 시작되었습니다(부모가 \`cmd &\` 로 띄웠을 수 있습니다). INT 로는 어댑터 정리가 되지 않습니다. 중단은 TERM 또는 HUP 을 쓰십시오." >&2
  fi
}

rr_init() {
  rr_sig=""
  rr_sig_rc=""
  rr_pid=""
  rr_spawned=""
  rr_grace_expired=0
  rr_terminating=0
  trap 'rr_on_signal HUP 129' HUP
  trap 'rr_on_signal INT 130' INT
  trap 'rr_on_signal TERM 143' TERM
  rr_warn_int_ignored
}

# 구간 A·B(rr_pid 없음)는 최초 신호만 기록하고 돌아온다. 구간 D 는 정리 진입점으로 넘긴다.
rr_on_signal() {
  if [[ -z "$rr_sig" ]]; then
    rr_sig="$1"
    rr_sig_rc="$2"
  fi
  if [[ -z "$rr_pid" ]]; then
    return 0
  fi
  rr_begin_terminate
}

# 유일한 정리 진입점 (일회성). 신호 경로(구간 D)와 보류 확인 경로(구간 C)가 겹쳐도 한 번만 실행한다.
rr_begin_terminate() {
  if [[ "$rr_terminating" -eq 1 ]]; then
    return 0
  fi
  rr_terminating=1
  trap '' HUP INT TERM
  echo "중단 신호 ${rr_sig} 수신 — 어댑터 정리 중 (최대 $(rr_term_grace)초)" >&2
  rr_terminate_adapter
}

# 대기 상한(초). 숫자가 아니면 기본값 15.
rr_term_grace() {
  local g="${RD_REVIEW_TERM_GRACE:-15}"
  case "$g" in
    ''|*[!0-9]*) g=15 ;;
  esac
  # 선행 0 은 bash 산술식에서 8진수로 해석된다(08 은 오류, 010 은 8초). 10진수로 고정한다.
  printf '%s' "$((10#$g))"
}

# 어댑터에 항상 SIGTERM 을 보낸다 (백그라운드 자식은 SIGINT 무시 상태일 수 있어 INT·HUP 을 그대로 전달하지 않는다).
# 종료되면 즉시 반환하고, 상한을 넘기면 KILL 한다.
rr_terminate_adapter() {
  local max_ticks i=0
  max_ticks=$(( $(rr_term_grace) * 2 ))
  if _rc_child_running "$rr_pid"; then kill -TERM "$rr_pid" 2>/dev/null || true; fi
  while _rc_child_running "$rr_pid"; do
    if [[ "$i" -ge "$max_ticks" ]]; then
      kill -KILL "$rr_pid" 2>/dev/null || true
      rr_grace_expired=1
      break
    fi
    sleep 0.5
    i=$(( i + 1 ))
  done
  if [[ "$rr_grace_expired" -eq 1 ]]; then
    echo "    어댑터 정리 결과: 대기 초과 후 강제 종료" >&2
  else
    echo "    어댑터 정리 결과: 정상 종료" >&2
  fi
}

# 구간 E: PID 무효화와 기본 동작 복원. 모든 반환 경로가 거친다.
rr_finish() {
  rr_pid=""
  trap - HUP INT TERM
}

rr_spawn() {
  "$@" &
  rr_spawned=$!
}

rr_set_pid() {
  rr_pid="$rr_spawned"
}

rr_check_pending() {
  if [[ -n "$rr_sig" ]]; then
    rr_begin_terminate
  fi
}

rr_adopt() {
  rr_set_pid
  rr_check_pending
}

# 초기화는 하지 않는다 (호출자가 rr_init 을 먼저 부른다). 신호가 있었으면 반환값을 128+n 으로 덮어쓴다.
rr_spawn_and_wait() {
  local rc=0 pid
  if [[ -n "$rr_sig" ]]; then
    rr_finish
    return "$rr_sig_rc"
  fi
  rr_spawn "$@"
  rr_adopt
  pid="$rr_pid"
  wait "$pid" || rc=$?
  # 신호가 wait 을 끊었으면 정리(trap)가 끝난 뒤 실제 수거를 마친다.
  while [[ -n "$rr_sig" ]] && _rc_child_running "$pid"; do
    wait "$pid" || rc=$?
  done
  rr_finish
  if [[ -n "$rr_sig" ]]; then
    rc="$rr_sig_rc"
  fi
  return "$rc"
}

# === 병렬 첫 리뷰 턴 (spec 2026-12-18-0010-parallel-first-review-turn) ===
# full 등급 spec-plan-review·diff-review 의 첫 Reviewer 턴에서, 설정한 자리(models.json 의 parallel_review)마다 세션 사본을
# 주고 평소 Reviewer 턴을 동시에 돌린다. 끝나면 그 턴의 리뷰어(아래 fallback 루프)가 독립 리뷰들을 Reviewer 턴 하나로 합친다.
# 이 단계의 실패는 턴을 실패로 끝내지 않는다 — 단일 리뷰로 간다. 예외는 중단 신호뿐이다.
# 메인의 전역(session_dir, relative_session_dir, NEXT_TURN_NUMBER, TARGET_SIG, SEL_*, RUN_ORDER, RUN_SELF, AUTHOR_*,
# turn_limit, REVIEW_TYPE, REVIEW_TARGET, REVIEW_GOAL, LATEST_TURN_FILE)을 읽는다.
PAR_MERGE_BLOCK=""   # 합침 지시 블록. 비어 있으면 리뷰어 지시문이 지금과 같다
PAR_RAN=0            # 1 이면 이번 실행에서 병렬 단계가 돌았거나 그 결과를 다시 썼다
PAR_SLOT_N=0         # 자리 수
PAR_OK_N=0           # 성공한 독립 리뷰 수
PAR_TOKENS=""        # 병렬 자리의 토큰 합(숫자로 읽힌 것만). 읽힌 것이 없으면 빈 값
PAR_DIR=""           # <세션>/turns/parallel/<NNN>
PAR_REUSE=0          # 1 이면 같은 대상의 끝난 병렬 결과를 다시 쓴다
PAR_SIG=""           # 병렬 단계에서 처음 받은 신호
PAR_SIG_RC=""
PAR_SKIP_LINES=""    # 뺀 후보 표시 줄
PAR_LOGIN_SEEN=" "   # 도구별 로그인 확인 결과 (" codex=in agy=out ")
PAR_LOGIN_STATE=""
PAR_TOOL=(); PAR_MODEL=(); PAR_MODEL_ARG=(); PAR_EFFORT_ARG=(); PAR_BIN=()
PAR_SLOT_DIR=(); PAR_READY=(); PAR_PID=(); PAR_RC=(); PAR_START=(); PAR_END=()
# 지시문의 병렬 블록(build_review_prompt 가 읽는다)은 이 실행기만 채운다. 호출자 환경에 같은 이름의 변수가 남아 있어도
# 리뷰어 지시문에 섞이지 않게 비운다.
REVIEW_PARALLEL_BLOCK=""

# parallel_first_turn_wanted — 병렬 단계를 돌릴 조건(spec D1 의 1~6). 아니면 rc 1 이고 아무 줄도 내지 않는다.
parallel_first_turn_wanted() {
  [[ "${RD_PARALLEL_REVIEW:-}" != "0" ]] || return 1
  case "$REVIEW_TYPE" in spec-plan-review|diff-review) ;; *) return 1 ;; esac
  [[ "${SEL_TIER:-}" == "full" ]] || return 1
  [[ "$(judge_round "$TURNS_DIR")" -eq 0 ]] || return 1
  if [[ -f "${session_dir}/reviewer_runs.tsv" ]] \
     && grep -qv -e '^#' -e '^[[:space:]]*$' "${session_dir}/reviewer_runs.tsv" 2>/dev/null; then
    return 1
  fi
  [[ ${#RUN_ORDER[@]} -gt 0 && "$RUN_SELF" -eq 0 ]] || return 1
  ms_parallel_config
  [[ "$MS_PAR_ENABLED" -eq 1 ]]
}

# --- 신호 (spec D8) ---
# trap 은 처음 받은 신호와 종료 코드만 기록한다. 신호를 무시 상태로 바꾸지 않는다(자식이 상속한다 — 위 rr_* 머리 주석).
# 기록된 신호는 parallel_check_abort 를 부르는 경계에서 처리하고, 병렬 단계에서 나갈 때는 parallel_release 가 처리한다.
parallel_on_signal() {
  if [[ -z "$PAR_SIG" ]]; then PAR_SIG="$1"; PAR_SIG_RC="$2"; fi
}

# 중단 정리: 그때까지 띄운 어댑터 pid 모두에 TERM, 대기 상한 뒤 KILL, 수거, pane 닫기, 신호 종료 코드로 끝낸다.
# 대상은 이 실행이 띄워 아직 도는 pid 뿐이다(먼저 끝난 자리의 번호에는 보내지 않는다. 이름 매칭·프로세스 그룹 전체 kill 을 쓰지 않는다).
parallel_abort() {
  local pid i=0 max_ticks alive
  max_ticks=$(( $(rr_term_grace) * 2 ))
  echo "중단 신호 ${PAR_SIG} 수신 — 병렬 리뷰어 정리 중 (최대 $(rr_term_grace)초)" >&2
  for pid in ${PAR_PID[@]+"${PAR_PID[@]}"}; do
    if _rc_child_running "$pid"; then kill -TERM "$pid" 2>/dev/null || true; fi
  done
  while :; do
    alive=0
    for pid in ${PAR_PID[@]+"${PAR_PID[@]}"}; do
      if _rc_child_running "$pid"; then alive=1; fi
    done
    [[ "$alive" -eq 1 ]] || break
    if [[ "$i" -ge "$max_ticks" ]]; then
      for pid in ${PAR_PID[@]+"${PAR_PID[@]}"}; do
        if _rc_child_running "$pid"; then kill -KILL "$pid" 2>/dev/null || true; fi
      done
      echo "    병렬 리뷰어 정리 결과: 대기 초과 후 어댑터를 강제 종료했습니다 — 리뷰 도구 프로세스가 남았을 수 있습니다." >&2
      break
    fi
    sleep 0.5
    i=$(( i + 1 ))
  done
  for pid in ${PAR_PID[@]+"${PAR_PID[@]}"}; do
    if [[ -n "$pid" ]]; then wait "$pid" 2>/dev/null || true; fi
  done
  parallel_pane_close_all
  echo "병렬 리뷰가 중단됐습니다 (signal exit ${PAR_SIG_RC}). 세션은 Reviewer 차례 그대로입니다 — 같은 명령으로 다시 실행하십시오." >&2
  if [[ -n "$PAR_DIR" && -d "$PAR_DIR" ]]; then
    echo "    남은 사본: ${PAR_DIR#${project_root}/} (다시 실행하면 ${NEXT_TURN_NUMBER}.old-<n> 으로 옮기고 새로 돕니다)" >&2
  fi
  trap - HUP INT TERM
  exit "$PAR_SIG_RC"
}

parallel_check_abort() {
  if [[ -n "$PAR_SIG" ]]; then parallel_abort; fi
  return 0
}

# 병렬 단계에서 나가는 유일한 자리. trap 을 기본 동작으로 되돌린 뒤에 기록된 신호를 본다 — 되돌리기 전에 온 신호는
# PAR_SIG 에 있고, 되돌린 뒤에 오는 신호는 기본 동작으로 실행기를 끝낸다. 이 자리에는 실행 중인 어댑터가 없다.
parallel_release() {
  parallel_pane_close_all
  trap - HUP INT TERM
  if [[ -n "$PAR_SIG" ]]; then parallel_abort; fi
  return 0
}

# parallel_skip <도구> <kind|-> <사유> <표시 이름> — 뺀 후보를 기록하고 표시 줄을 모은다.
parallel_skip() {
  review_note_skip "$1" "$2" "병렬 자리: $3"
  PAR_SKIP_LINES+="병렬 첫 리뷰: 뺀 후보 — ${4}: ${3}"$'\n'
  return 0
}

# parallel_login <도구> <바이너리> → PAR_LOGIN_STATE(in|out|unknown). 도구마다 한 번만 확인한다.
parallel_login() {
  local tool="$1" rest
  case "$PAR_LOGIN_SEEN" in
    *" ${tool}="*)
      rest="${PAR_LOGIN_SEEN#* ${tool}=}"
      PAR_LOGIN_STATE="${rest%% *}"
      return 0 ;;
  esac
  PAR_LOGIN_STATE="$(review_tool_login_state "$tool" "$2")"
  PAR_LOGIN_SEEN="${PAR_LOGIN_SEEN}${tool}=${PAR_LOGIN_STATE} "
  return 0
}

# parallel_login_wait <도구>:<바이너리>… — 풀린 도구마다 로그인용 pane 을 띄우고, 모두 로그인되거나 대기 시간이 지날 때까지
# 3초마다(남은 시간이 그보다 짧으면 남은 시간만큼) 다시 확인한다(spec D5). 마감 뒤의 확인 결과는 받지 않는다.
# pane 을 하나도 띄우지 못하면 기다리지 않는다. 끝나면 로그인용 pane 을 닫는다.
parallel_login_wait() {
  local pair t b anchor="$HERDR_PANE_ID" dir="right" opened=0 deadline now left pending st names=""
  for pair in "$@"; do names="${names:+${names}·}${pair%%:*}"; done
  echo "병렬 첫 리뷰: ${names} 로그인이 풀려 있습니다 — herdr pane 에서 로그인하십시오(최대 ${MS_PAR_LOGIN_WAIT}초 기다립니다)." >&2
  for pair in "$@"; do
    parallel_check_abort
    t="${pair%%:*}"; b="${pair#*:}"
    parallel_pane_open "$anchor" "$dir" parallel_login_view "$t" "$b" "$$" "병렬 첫 리뷰 — ${t} 로그인 (${b} $(review_tool_login_argv "$t"))"
    if [[ -n "$PAR_PANE_LAST" ]]; then anchor="$PAR_PANE_LAST"; dir="down"; opened=$((opened + 1)); fi
  done
  if [[ "$opened" -eq 0 ]]; then return 0; fi
  now="$(date +%s 2>/dev/null)" || now=0
  deadline=$(( now + MS_PAR_LOGIN_WAIT ))
  while :; do
    parallel_check_abort
    pending=0
    for pair in "$@"; do
      t="${pair%%:*}"; b="${pair#*:}"
      case "$PAR_LOGIN_SEEN" in *" ${t}=out "*) ;; *) continue ;; esac
      st="$(review_tool_login_state "$t" "$b")"
      # 마감 뒤에 나온 확인 결과는 받지 않는다(확인 명령이 늦게 끝난 경우 포함) — 그 자리는 로그인 풀림으로 빠진다.
      now="$(date +%s 2>/dev/null)" || now=$(( deadline + 1 ))
      if [[ "$st" != "out" && "$now" -le "$deadline" ]]; then
        PAR_LOGIN_SEEN="${PAR_LOGIN_SEEN/ ${t}=out / ${t}=${st} }"
        echo "병렬 첫 리뷰: ${t} 로그인을 확인했습니다." >&2
      else
        pending=1
      fi
    done
    [[ "$pending" -eq 1 ]] || break
    now="$(date +%s 2>/dev/null)" || break
    left=$(( deadline - now ))
    [[ "$left" -gt 0 ]] || break
    if [[ "$left" -gt 3 ]]; then left=3; fi
    sleep "$left"
  done
  parallel_pane_close_all
  return 0
}

# parallel_select_slots — 자리 뽑기(spec D3·D5). 결과는 PAR_TOOL·PAR_MODEL·PAR_MODEL_ARG·PAR_EFFORT_ARG·PAR_BIN 과 PAR_SLOT_N.
parallel_select_slots() {
  local tool model effort fam fm bin name why seen=" " author_model="" author_done=0
  local n i picked=0 count=0 hint wseen=" " dup
  local -a s_tool=() s_model=() s_marg=() s_earg=() s_bin=() s_name=() c_use=() waits=()
  PAR_TOOL=(); PAR_MODEL=(); PAR_MODEL_ARG=(); PAR_EFFORT_ARG=(); PAR_BIN=(); PAR_SLOT_N=0
  PAR_SKIP_LINES=""; PAR_LOGIN_SEEN=" "

  # 1. 정적 검사
  while IFS=: read -r tool model effort; do
    [[ -n "$tool" ]] || continue
    parallel_check_abort
    fm="$model"; if [[ "$fm" == "-" ]]; then fm=""; fi
    name="$tool"; if [[ -n "$fm" ]]; then name="${tool}(${fm})"; fi
    if [[ ! -f "${script_dir}/adapter_${tool}.sh" ]]; then parallel_skip "$tool" - "어댑터 없음" "$name"; continue; fi
    bin="$(get_tool_config "$tool" "bin" "")"; bin="${bin:-$tool}"
    if ! command -v "$bin" &>/dev/null; then parallel_skip "$tool" - "바이너리 없음 (${bin})" "$name"; continue; fi
    if ! ms_resolve_parallel "$tool" "$model" "$effort"; then
      parallel_skip "$tool" - "Codex 모델 목록에서 계열 '${model}' 을 찾지 못함(다른 모델로 대신 실행하지 않습니다)" "$name"; continue
    fi
    # 앞 후보와 도구·모델이 같으면 뺀다(기록 없음). 계열 이름을 푼 뒤의 모델로 본다 — sol 과 그것이 가리키는 고정 이름은 같은 자리다.
    dup="${tool}:${MS_MODEL_VALUE:-$fm}"
    case "$seen" in *" ${dup} "*) continue ;; esac
    seen="${seen}${dup} "
    fam="$(review_tool_family "$tool" "$fm")"
    if [[ -z "$fam" ]]; then parallel_skip "$tool" - "모델 계열 불명(후보에 모델을 적으십시오)" "$name"; continue; fi
    if [[ "$fam" == "$AUTHOR_FAMILY" ]]; then
      if [[ "$author_done" -eq 0 ]]; then author_model="$(review_author_model "$AUTHOR_TOOL")"; author_done=1; fi
      if ! why="$(review_rank_reason "$fam" "${MS_MODEL_VALUE:-$fm}" "$author_model")"; then
        parallel_skip "$tool" rank "작업 AI 와 같은 계열 — ${why}" "$name"; continue
      fi
    fi
    s_tool+=("$tool"); s_model+=("${fm:--}"); s_marg+=("$MS_MODEL_VALUE"); s_earg+=("$MS_EFFORT_VALUE"); s_bin+=("$bin"); s_name+=("$name")
  done <<<"$MS_PAR_CANDS"
  n=${#s_tool[@]}

  # 2·3. 앞에서 max 개가 1차 선택. 도구마다 로그인을 확인한다(w = 풀려 있어 기다릴 자리).
  for ((i = 0; i < n; i++)); do c_use[i]=0; done
  for ((i = 0; i < n && picked < MS_PAR_MAX; i++)); do
    parallel_check_abort
    parallel_login "${s_tool[i]}" "${s_bin[i]}"
    if [[ "$PAR_LOGIN_STATE" == "out" ]]; then
      c_use[i]=w
      case "$wseen" in
        *" ${s_tool[i]} "*) ;;
        *) wseen="${wseen}${s_tool[i]} "; waits+=("${s_tool[i]}:${s_bin[i]}") ;;
      esac
    else
      c_use[i]=1
    fi
    picked=$((picked + 1))
  done
  if [[ ${#waits[@]} -gt 0 && "$MS_PAR_LOGIN_WAIT" -gt 0 ]] && parallel_pane_wanted; then
    parallel_login_wait "${waits[@]}"
  fi

  # 4. 여전히 풀린 도구의 자리는 뺀다.
  for ((i = 0; i < n; i++)); do
    [[ "${c_use[i]}" == "w" ]] || continue
    parallel_login "${s_tool[i]}" "${s_bin[i]}"
    if [[ "$PAR_LOGIN_STATE" == "out" ]]; then
      hint="${s_bin[i]} $(review_tool_login_argv "${s_tool[i]}")"
      parallel_skip "${s_tool[i]}" login "로그인 풀림(${hint} 으로 로그인하십시오)" "${s_name[i]}"
      c_use[i]=x
    else
      c_use[i]=1
    fi
  done

  # 5. 빈 자리는 예비 후보로 채운다. 예비 후보의 로그인은 기다리지 않는다.
  for ((i = 0; i < n; i++)); do
    if [[ "${c_use[i]}" == "1" ]]; then count=$((count + 1)); fi
  done
  for ((i = 0; i < n && count < MS_PAR_MAX; i++)); do
    [[ "${c_use[i]}" == "0" ]] || continue
    parallel_check_abort
    parallel_login "${s_tool[i]}" "${s_bin[i]}"
    if [[ "$PAR_LOGIN_STATE" == "out" ]]; then
      hint="${s_bin[i]} $(review_tool_login_argv "${s_tool[i]}")"
      parallel_skip "${s_tool[i]}" login "로그인 풀림(${hint} 으로 로그인하십시오)" "${s_name[i]}"
      c_use[i]=x
    else
      c_use[i]=1; count=$((count + 1))
    fi
  done

  for ((i = 0; i < n; i++)); do
    [[ "${c_use[i]}" == "1" ]] || continue
    PAR_TOOL+=("${s_tool[i]}"); PAR_MODEL+=("${s_model[i]}"); PAR_MODEL_ARG+=("${s_marg[i]}")
    PAR_EFFORT_ARG+=("${s_earg[i]}"); PAR_BIN+=("${s_bin[i]}")
  done
  PAR_SLOT_N=${#PAR_TOOL[@]}
  return 0
}

# parallel_locate — 병렬 폴더 경로를 정하고, 같은 대상의 끝난 결과가 있으면 PAR_REUSE=1 (spec D8).
parallel_locate() {
  local sig=""
  PAR_DIR="${session_dir}/turns/parallel/${NEXT_TURN_NUMBER}"; PAR_REUSE=0
  if [[ -f "${PAR_DIR}/result.tsv" && "${RD_REVIEW_RETRY_SKIPPED:-}" != "1" ]]; then
    sig="$(awk -F'\t' 'NR == 1 && $1 == "# target-sig" { print $2 }' "${PAR_DIR}/result.tsv" 2>/dev/null)" || sig=""
    if [[ -n "$sig" && "$sig" == "$TARGET_SIG" ]]; then PAR_REUSE=1; fi
  fi
  return 0
}

# parallel_prepare_dir — 새로 돌 병렬 폴더를 만든다. 앞선 폴더(중단됐거나 대상이 바뀜)는 지우지 않고 <NNN>.old-<n> 으로 옮긴다.
# 만들지 못하면 rc 1.
parallel_prepare_dir() {
  local n=1 rel="${PAR_DIR#${project_root}/}"
  case "$PAR_DIR" in
    "${session_dir}/turns/parallel/"?*) ;;
    *) echo "병렬 첫 리뷰: 병렬 폴더 경로가 올바르지 않아 단일 리뷰로 진행합니다 (${rel})." >&2; return 1 ;;
  esac
  if [[ -e "$PAR_DIR" || -L "$PAR_DIR" ]]; then
    while [[ -e "${PAR_DIR}.old-${n}" || -L "${PAR_DIR}.old-${n}" ]]; do n=$((n + 1)); done
    if ! mv "$PAR_DIR" "${PAR_DIR}.old-${n}" 2>/dev/null; then
      echo "병렬 첫 리뷰: 앞선 병렬 폴더를 옮기지 못해 단일 리뷰로 진행합니다 (${rel})." >&2
      return 1
    fi
    echo "병렬 첫 리뷰: 앞선 병렬 폴더를 ${NEXT_TURN_NUMBER}.old-${n} 으로 옮겼습니다(중단됐거나 대상이 바뀌었습니다)." >&2
  fi
  if ! mkdir -p "$PAR_DIR" 2>/dev/null; then
    echo "병렬 첫 리뷰: 병렬 폴더를 만들지 못해 단일 리뷰로 진행합니다 (${rel})." >&2
    return 1
  fi
  return 0
}

# parallel_slot_prompt <k> — 자리 k 의 사본 경로로 리뷰어 지시문을 만든다(<사본>/PROMPT.md). 실패하면 rc 1.
parallel_slot_prompt() {
  local slot="${PAR_SLOT_DIR[$1]}" rel rc=0
  rel="${slot#${project_root}/}"
  REVIEW_PARALLEL_BLOCK="PARALLEL INDEPENDENT REVIEW (this run only):
- Several reviewers are reviewing this same target at the same time, independently of each other. You are one of them.
- SESSION_DIR below is your private copy of the review session. Follow the session execution contract below exactly as written, inside your SESSION_DIR only. Another reviewer merges all results into the real session after every reviewer has finished.
- Do not read or write anything under ${relative_session_dir}/turns/parallel/ except your own SESSION_DIR (${rel}). Do not write to the original session files in ${relative_session_dir}/."
  build_review_prompt "${slot}/PROMPT.md" \
    "$rel" "${rel}/SESSION.md" "${rel}/CHECKPOINT.md" "${rel}/USER_ACTION.md" \
    "${rel}/turns/$(basename "$LATEST_TURN_FILE")" "${rel}/turns/${NEXT_TURN_NUMBER}_reviewer.md" \
    "$REVIEW_TYPE" "$REVIEW_TARGET" "$REVIEW_GOAL" "$turn_limit" "$NEXT_TURN_NUMBER" 2>/dev/null || rc=$?
  REVIEW_PARALLEL_BLOCK=""
  [[ "$rc" -eq 0 && -s "${slot}/PROMPT.md" ]]
}

# parallel_launch — 준비(모든 자리의 사본·지시문) → pane → 어댑터 연속 실행(spec D6). 어댑터를 하나라도 띄우기 전에
# 준비와 pane 을 끝낸다. 단계마다 자리 루프의 첫머리에서, 그리고 pid 를 넣은 직후에 기록된 신호를 본다.
parallel_launch() {
  local k tool slot f ok anchor dir title p1="" opened=0
  local -a env_k
  PAR_SLOT_DIR=(); PAR_READY=(); PAR_PID=(); PAR_RC=(); PAR_START=(); PAR_END=()
  for ((k = 0; k < PAR_SLOT_N; k++)); do
    parallel_check_abort
    tool="${PAR_TOOL[k]}"; slot="${PAR_DIR}/$((k + 1))-${tool}"
    PAR_SLOT_DIR[k]="$slot"; PAR_READY[k]=0; PAR_PID[k]=""; PAR_RC[k]=""; PAR_START[k]=""; PAR_END[k]=""
    ok=1
    mkdir -p "${slot}/turns" 2>/dev/null || ok=0
    if [[ "$ok" -eq 1 ]]; then cp "$SESSION_FILE" "$CHECKPOINT_FILE" "$USER_ACTION_FILE" "${slot}/" 2>/dev/null || ok=0; fi
    if [[ "$ok" -eq 1 ]]; then
      for f in "$TURNS_DIR"/*.md; do
        [[ -f "$f" ]] || continue
        cp "$f" "${slot}/turns/" 2>/dev/null || ok=0
      done
    fi
    # 지시문과 어댑터 출력은 세션·Author 기록을 담는다. 메인 지시문(chmod 600)과 같이 소유자만 읽는 파일로 먼저 만든다
    # (뒤의 쓰기는 이 파일을 다시 쓰므로 권한이 그대로다).
    if [[ "$ok" -eq 1 ]]; then
      ( umask 077; : > "${slot}/PROMPT.md"; : > "${slot}/adapter.log" ) 2>/dev/null || ok=0
    fi
    if [[ "$ok" -eq 1 ]] && parallel_slot_prompt "$k"; then
      PAR_READY[k]=1
    else
      echo "병렬 첫 리뷰: R$((k + 1)) ${tool} 의 사본·지시문을 만들지 못해 그 자리를 실패로 둡니다 (${slot#${project_root}/})." >&2
    fi
  done

  if parallel_pane_wanted; then
    for ((k = 0; k < PAR_SLOT_N; k++)); do
      parallel_check_abort
      [[ "${PAR_READY[k]}" -eq 1 ]] || continue
      tool="${PAR_TOOL[k]}"
      case "$k" in
        0) anchor="$HERDR_PANE_ID"; dir="right" ;;
        1) anchor="${p1:-$HERDR_PANE_ID}"; dir="down" ;;
        *) anchor="$HERDR_PANE_ID"; dir="down" ;;
      esac
      title="병렬 리뷰 R$((k + 1)) — ${tool} / 모델 ${PAR_MODEL_ARG[k]:-CLI 기본값} (${relative_session_dir})"
      if [[ "$tool" == "agy" ]]; then title="${title} — agy 는 끝날 때 한 번에 출력합니다"; fi
      parallel_pane_open "$anchor" "$dir" judge_pane_view "${PAR_SLOT_DIR[k]}" "$tool" /dev/null "$$" "$title" "이 pane 은 병렬 리뷰가 끝나면 닫힙니다."
      if [[ -n "$PAR_PANE_LAST" ]]; then
        opened=$((opened + 1))
        if [[ "$k" -eq 0 ]]; then p1="$PAR_PANE_LAST"; fi
      fi
    done
    if [[ "$opened" -gt 0 ]]; then
      echo "병렬 첫 리뷰: 과정을 herdr pane ${opened}개에 보입니다(끝나면 닫힘, 끄기: RD_PARALLEL_PANE=0)." >&2
    fi
  fi

  for ((k = 0; k < PAR_SLOT_N; k++)); do
    [[ "${PAR_READY[k]}" -eq 1 ]] || continue
    parallel_check_abort
    tool="${PAR_TOOL[k]}"; slot="${PAR_SLOT_DIR[k]}"
    # 평소 Reviewer 턴과 같은 환경 변수다. 상속값은 지우고 이 자리의 모델·effort 만 넣는다(메인 루프와 같은 이유).
    env_k=(env -u TOOL_MODEL -u TOOL_EFFORT -u EFFORT_SOURCE -u TOOL_ANSWER_ONLY
      "SESSION_PATH=${slot}" "PROMPT_FILE=${slot}/PROMPT.md" "EXPECTED_TURN_FILE=${slot}/turns/${NEXT_TURN_NUMBER}_reviewer.md"
      "TOOL_BIN=$(get_tool_config "$tool" "bin" "")" "PROJECT_ROOT=${project_root}")
    if [[ -n "${PAR_MODEL_ARG[k]}" ]]; then env_k+=("TOOL_MODEL=${PAR_MODEL_ARG[k]}"); fi
    if [[ -n "${PAR_EFFORT_ARG[k]}" ]]; then env_k+=("TOOL_EFFORT=${PAR_EFFORT_ARG[k]}" "EFFORT_SOURCE=parallel"); fi
    PAR_START[k]="$(date +%s 2>/dev/null)" || PAR_START[k]=""
    "${env_k[@]}" bash "${script_dir}/adapter_${tool}.sh" > "${slot}/adapter.log" 2>&1 &
    PAR_PID[k]=$!
    parallel_check_abort
  done
  return 0
}

# parallel_wait — 띄운 어댑터가 모두 끝날 때까지 기다린다. 0.2초마다 기록된 신호와 종료를 보고, RD_REVIEW_HEARTBEAT 초마다 진행 줄을 낸다.
parallel_wait() {
  local k alive t0 now last=0 hb="${RD_REVIEW_HEARTBEAT:-60}" line rc
  [[ "$hb" =~ ^[0-9]+$ && "$hb" -ge 1 ]] || hb=60
  t0="$(date +%s 2>/dev/null)" || t0=0
  while :; do
    parallel_check_abort
    alive=0; line=""
    for ((k = 0; k < PAR_SLOT_N; k++)); do
      if [[ -z "${PAR_PID[k]}" ]]; then line="${line:+${line} · }R$((k + 1)) ${PAR_TOOL[k]} 준비 실패"; continue; fi
      if [[ -z "${PAR_END[k]}" ]]; then
        if kill -0 "${PAR_PID[k]}" 2>/dev/null; then
          alive=1; line="${line:+${line} · }R$((k + 1)) ${PAR_TOOL[k]} 실행 중"; continue
        fi
        PAR_END[k]="$(date +%s 2>/dev/null)" || PAR_END[k]="-"
      fi
      line="${line:+${line} · }R$((k + 1)) ${PAR_TOOL[k]} 끝남"
    done
    [[ "$alive" -eq 1 ]] || break
    now="$(date +%s 2>/dev/null)" || now="$t0"
    if (( now - t0 - last >= hb )); then
      last=$(( now - t0 ))
      echo "병렬 첫 리뷰 진행: ${line} (경과 ${last}s)" >&2
    fi
    sleep 0.2
  done
  for ((k = 0; k < PAR_SLOT_N; k++)); do
    [[ -n "${PAR_PID[k]}" ]] || continue
    rc=0
    wait "${PAR_PID[k]}" 2>/dev/null || rc=$?
    PAR_RC[k]="$rc"
  done
  return 0
}

# parallel_record — 자리별 결과를 판정해 turn_metrics.tsv·reviewer_skips.tsv·Tool History·result.tsv 에 남기고 결과 줄을 낸다(spec D10).
parallel_record() {
  local k tool slot tf rc st verdict nfind obs model tok wall desc piece line="" hist="" rows="" tmp pb tb
  tb="$(compute_target_bytes)"
  for ((k = 0; k < PAR_SLOT_N; k++)); do
    tool="${PAR_TOOL[k]}"; slot="${PAR_SLOT_DIR[k]}"; rc="${PAR_RC[k]}"
    tf="${slot}/turns/${NEXT_TURN_NUMBER}_reviewer.md"
    if [[ "${PAR_READY[k]}" -ne 1 ]]; then st="fail"; desc="준비 실패"
    elif [[ "$rc" == "0" && -s "$tf" ]]; then st="ok"; desc=""
    elif [[ "$rc" == "124" ]]; then st="timeout"; desc="대기 초과"
    elif [[ "$rc" == "0" ]]; then st="fail"; desc="턴 파일 없음"
    else st="fail"; desc="exit ${rc:-?}"; fi
    nfind="-"; verdict="fail"
    if [[ "$st" == "ok" ]]; then
      nfind="$( { _rf_parse_findings "$tf" 2>/dev/null | awk -F'\t' '$1 == "H" && $2 == "main" { n++ } END { print n + 0 }'; } || true )"
      [[ "$nfind" =~ ^[0-9]+$ ]] || nfind=0
      if [[ "$nfind" -gt 0 ]]; then verdict="objection"; else verdict="no-objection"; fi
    else
      review_note_skip "$tool" parallel-fail "병렬 자리: R$((k + 1)) 실행 실패(${desc})"
    fi
    wall="-"; tok="-"
    if [[ -n "${PAR_PID[k]}" ]]; then
      obs="$(observe_actual "$tool" "$slot" "-" 2>/dev/null)" || obs=""
      [[ "$obs" == *$'\t'* ]] || obs=$'unknown\tunknown'
      model="${obs%%$'\t'*}"
      tok="$(observe_turn_tokens "$tool" "$slot" 2>/dev/null)" || tok="-"
      if [[ "${PAR_START[k]}" =~ ^[0-9]+$ && "${PAR_END[k]}" =~ ^[0-9]+$ ]]; then
        wall="$(( PAR_END[k] - PAR_START[k] ))s"
        pb="$(wc -c < "${slot}/PROMPT.md" 2>/dev/null | tr -d ' ' || printf '-')"
        append_turn_metric "$NEXT_TURN_NUMBER" "parallel" "$tool" "${PAR_EFFORT_ARG[k]}" "$pb" "$tb" \
          "${PAR_START[k]}" "${PAR_END[k]}" "$st" "$model" "$tok" \
          "$AUTHOR_TOOL" "parallel_review" "parallel_review" "$SEL_TIER" "${SEL_LINES:--}" "${SEL_FILES:--}" "${SEL_CONTENT:--}" "$TARGET_SIG" \
          "$verdict" "-" "-" "-" || true
        if [[ "$METRIC_WRITE_OK" -ne 1 ]]; then
          echo "⚠️  병렬 자리 계측 기록 실패 — R$((k + 1)) ${tool} 은 turn_metrics.tsv 에 남지 않습니다 (리뷰 진행에는 영향 없음)" >&2
        fi
      fi
    fi
    if [[ "$st" == "ok" ]]; then piece="R$((k + 1)) ${tool} ok ${wall} 지적 ${nfind}"
    else piece="R$((k + 1)) ${tool} ${st}(${desc}) ${wall} — 출력: ${slot#${project_root}/}/adapter.log"; fi
    line="${line:+${line} · }${piece}"
    hist="${hist:+${hist}, }R$((k + 1)) ${tool} ${st}"
    rows+="$((k + 1))"$'\t'"${tool}"$'\t'"${PAR_MODEL_ARG[k]:--}"$'\t'"${PAR_EFFORT_ARG[k]:--}"$'\t'"${st}"$'\t'"${tf#${project_root}/}"$'\t'"${tok}"$'\n'
  done
  echo "병렬 첫 리뷰 결과: ${line}" >&2
  append_tool_note "$SESSION_FILE" "parallel ${NEXT_TURN_NUMBER}: ${hist}"
  tmp="$(mktemp "${PAR_DIR}/.result.XXXXXX" 2>/dev/null)" || { echo "병렬 첫 리뷰: 결과 파일을 쓰지 못했습니다 — 다시 실행하면 병렬 단계가 새로 돕니다 (${PAR_DIR#${project_root}/})." >&2; return 0; }
  if { printf '# target-sig\t%s\n' "$TARGET_SIG"; printf '%s' "$rows"; } > "$tmp" 2>/dev/null && mv "$tmp" "${PAR_DIR}/result.tsv" 2>/dev/null; then
    return 0
  fi
  rm -f "$tmp" 2>/dev/null || true
  echo "병렬 첫 리뷰: 결과 파일을 쓰지 못했습니다 — 다시 실행하면 병렬 단계가 새로 돕니다 (${PAR_DIR#${project_root}/})." >&2
  return 0
}

# parallel_build_block — result.tsv 의 성공한 독립 리뷰로 합침 지시 블록(PAR_MERGE_BLOCK)을 만든다(spec D7).
# 성공한 것이 없으면 블록이 비고 그 턴은 단일 리뷰다. PAR_SLOT_N·PAR_OK_N 과 자리의 토큰 합(PAR_TOKENS)도 이 파일에서 다시 센다 —
# 끝난 결과를 다시 쓰는 실행도 「이번 턴」 토큰에 자리의 토큰을 한 번씩 넣기 위해서다(실패한 자리가 쓴 토큰 포함).
parallel_build_block() {
  local f="${PAR_DIR}/result.tsv" k tool model effort st tf tok fm note lines="" n=0 total=0 tsum=0 tany=0
  PAR_MERGE_BLOCK=""; PAR_OK_N=0; PAR_TOKENS=""
  [[ -f "$f" ]] || return 0
  while IFS=$'\t' read -r k tool model effort st tf tok; do
    case "$k" in ''|'#'*) continue ;; esac
    total=$((total + 1))
    if [[ "${tok:-}" =~ ^[0-9]+$ ]]; then tsum=$(( tsum + tok )); tany=1; fi
    if [[ "$st" != "ok" || ! -s "${project_root}/${tf}" ]]; then continue; fi
    n=$((n + 1))
    fm="$model"; if [[ "$fm" == "-" ]]; then fm=""; fi
    note=""
    if [[ "$(review_tool_family "$tool" "$fm")" == "$AUTHOR_FAMILY" ]]; then note="; same model family as the Author, higher-ranked model"; fi
    lines+="- R${k} ${tool} (model ${fm:-CLI default}${note}): ${tf}"$'\n'
  done < "$f"
  PAR_SLOT_N="$total"; PAR_OK_N="$n"
  if [[ "$tany" -eq 1 ]]; then PAR_TOKENS="$tsum"; fi
  [[ "$n" -gt 0 ]] || return 0
  PAR_MERGE_BLOCK="PARALLEL INDEPENDENT REVIEWS (this turn only):
${n} reviewer(s) reviewed this same target independently and in parallel before this turn. Each one wrote a full reviewer turn in a private copy of the session:
${lines}Your task in this turn is to merge these reviews into the single Reviewer turn of this session (EXPECTED_TURN_FILE, CHECKPOINT_FILE and SESSION_FILE, as described below). Do not review the target again from scratch.
- Read every file listed above. Before you carry a finding over, open the lines it cites and check that the citation is real.
- Findings with the same cause become one finding, even when they name different places. Keep the strongest evidence line for each place.
- Under each finding add two lines: \"  - 출처: R1 codex, R2 agy\" (the reviewers that raised it) and \"  - 신뢰도: 높음\" when two or more reviewers raised it, otherwise \"  - 신뢰도: 보통\".
- Do not drop a finding because only one reviewer raised it. Leave a finding out only when (a) UNWANTED POINTS forbids it, (b) SCOPE RULES turn it into a \"범위 밖:\" or \"메모:\" line, or (c) you checked its citation and the stated fact is wrong. For (c), write one line in Disagreement: \"기각: R2 agy 의 <finding title> — <what you checked>\".
- If the reviewers disagree on whether something is a defect, keep it as a finding and state the disagreement inside that finding. Do not settle it yourself and do not ask the user: the Author answers it, and a judge turn decides it if it stays open.
- Carry the reviewers' \"메모:\" and \"범위 밖:\" lines over to the end of Summary, and merge duplicates.
- Number the merged findings F1, F2, ... in this turn, and write CHECKPOINT_FILE Open Issues from the merged findings.
- If no finding survives, close with no objections as usual.
- Do not write inside the reviewers' directories."
  return 0
}

# parallel_first_turn — 병렬 단계 전체. 신호 trap 을 건 뒤 갈래별 작업을 하고, 어느 갈래든 parallel_release 를 지나서만 돌아온다.
# 중단 신호 말고는 항상 rc 0 이다.
parallel_first_turn() {
  local k names=""
  PAR_MERGE_BLOCK=""; PAR_RAN=0; PAR_TOKENS=""; PAR_SIG=""; PAR_SIG_RC=""; PAR_PID=()
  trap 'parallel_on_signal HUP 129' HUP
  trap 'parallel_on_signal INT 130' INT
  trap 'parallel_on_signal TERM 143' TERM
  # SIGINT 가 무시된 채 시작된 실행(부모가 백그라운드로 띄움)은 INT 로 정리되지 않는다 — 단일 실행과 같은 안내를 한 번 낸다.
  rr_warn_int_ignored
  parallel_locate
  if [[ "$PAR_REUSE" -eq 1 ]]; then
    parallel_build_block
    PAR_RAN=1
    if [[ "$PAR_OK_N" -gt 0 ]]; then
      echo "병렬 첫 리뷰: 같은 대상의 독립 리뷰 ${PAR_OK_N}개를 다시 씁니다(${PAR_DIR#${project_root}/}). 새로 돌리려면 RD_REVIEW_RETRY_SKIPPED=1" >&2
    else
      echo "병렬 첫 리뷰: 앞선 병렬 실행에 성공한 독립 리뷰가 없어 단일 리뷰로 진행합니다. 병렬 단계를 새로 돌리려면 RD_REVIEW_RETRY_SKIPPED=1" >&2
    fi
  else
    parallel_select_slots
    if [[ -n "$PAR_SKIP_LINES" ]]; then printf '%s' "$PAR_SKIP_LINES" >&2; fi
    if [[ "$PAR_SLOT_N" -lt 2 ]]; then
      echo "병렬 첫 리뷰: 쓸 수 있는 자리가 ${PAR_SLOT_N}개라 단일 리뷰로 진행합니다." >&2
    elif parallel_prepare_dir; then
      for ((k = 0; k < PAR_SLOT_N; k++)); do
        names="${names:+${names} · }R$((k + 1)) ${PAR_TOOL[k]}(${PAR_MODEL_ARG[k]:-CLI 기본값})"
      done
      echo "병렬 첫 리뷰: 자리 ${PAR_SLOT_N}개 — ${names} (설정: ${MS_PAR_SOURCE}, 끄기: RD_PARALLEL_REVIEW=0)" >&2
      parallel_launch
      parallel_wait
      parallel_pane_close_all
      parallel_record
      parallel_build_block
      PAR_RAN=1
      if [[ "$PAR_OK_N" -eq 0 ]]; then
        echo "병렬 첫 리뷰: 성공한 독립 리뷰가 없어 단일 리뷰로 진행합니다." >&2
      fi
    fi
  fi
  parallel_release
  return 0
}

# === 판정 턴 (review-judge-turn, spec D1·D6·D8·D10) ===
# 리뷰어 턴이 끝나고 실행 기록까지 쓴 뒤에 부른다. 이 단계의 실패는 리뷰어 턴의 결과·세션 상태·종료 코드를
# 바꾸지 않는다(신호 종료만 예외). 그래서 호출부는 `run_judge_step || true` 다 — 이 함수 안에서는 errexit 가
# 꺼지므로 실패를 값으로 확인한다. 메인의 전역(session_dir, relative_session_dir, updated_status,
# NEXT_TURN_NUMBER, prompt_file, metric_tokens)을 읽는다. 지시문은 리뷰어 지시문의 임시 파일을 다시 쓴다
# (리뷰어 어댑터는 이미 끝났다).
run_judge_step() {
  [[ "${updated_status:-}" == "awaiting-author" ]] || return 0
  ms_judge_candidates
  [[ "$MS_JUDGE_ENABLED" -eq 1 ]] || return 0
  judge_decide "$session_dir"
  if [[ -z "$JUDGE_TRIGGER" ]]; then
    if [[ -n "$JUDGE_SKIP_NOTE" ]]; then echo "$JUDGE_SKIP_NOTE" >&2; fi
    return 0
  fi

  # 후보 가운데 지금 쓸 수 있는 것: 어댑터 파일, 바이너리, (Codex 계열 이름이면) 실제 모델 이름 해석
  local line j_tool j_model j_effort j_bin avail=""
  while IFS=: read -r j_tool j_model j_effort; do
    [[ -n "$j_tool" ]] || continue
    line="${j_tool}:${j_model}:${j_effort}"
    if [[ ! -f "${script_dir}/adapter_${j_tool}.sh" ]]; then
      echo "판정 턴: 후보 ${line} 를 뺍니다 — 어댑터가 없습니다(adapter_${j_tool}.sh)." >&2; continue
    fi
    j_bin="$(get_tool_config "$j_tool" "bin" "")"; j_bin="${j_bin:-$j_tool}"
    if ! command -v "$j_bin" &>/dev/null; then
      echo "판정 턴: 후보 ${line} 를 뺍니다 — 바이너리가 없습니다(${j_bin})." >&2; continue
    fi
    if ! ms_resolve_judge "$j_tool" "$j_model" "$j_effort"; then
      echo "판정 턴: 후보 ${line} 를 뺍니다 — Codex 모델 목록에서 계열 '${j_model}' 을 찾지 못했습니다(다른 모델로 대신 실행하지 않습니다)." >&2; continue
    fi
    avail+="${line}"$'\n'
  done <<<"$MS_JUDGE_CANDS"
  avail="${avail%$'\n'}"
  if [[ -z "$avail" ]]; then
    echo "판정 턴: 쓸 수 있는 후보가 없어 판정을 건너뜁니다. 다음 리뷰어 턴 뒤 다시 시도합니다. (후보 확인: bash rd-workflow/scripts/model_select.sh show judge)" >&2
    return 0
  fi
  judge_pick_candidate "$session_dir" "$avail"
  [[ -n "$JUDGE_CANDIDATE" ]] || return 0
  IFS=: read -r j_tool j_model j_effort <<<"$JUDGE_CANDIDATE"
  ms_resolve_judge "$j_tool" "$j_model" "$j_effort" || return 0
  local j_model_value="$MS_MODEL_VALUE" j_effort_value="$MS_EFFORT_VALUE"

  local judge_dir="${session_dir}/judge" judge_file judge_rel reason_text
  judge_file="${judge_dir}/${NEXT_TURN_NUMBER}_judge.md"
  judge_rel="${relative_session_dir}/judge/${NEXT_TURN_NUMBER}_judge.md"
  if ! mkdir -p "$judge_dir" 2>/dev/null; then
    echo "판정 턴: ${relative_session_dir}/judge 폴더를 만들지 못해 판정을 건너뜁니다. 다음 리뷰어 턴 뒤 다시 시도합니다." >&2
    return 0
  fi
  rm -f "$judge_file" 2>/dev/null || true
  # shellcheck disable=SC2086
  if ! build_judge_prompt "$prompt_file" "$relative_session_dir" "$NEXT_TURN_NUMBER" "$JUDGE_TRIGGER" $JUDGE_TARGETS; then
    echo "판정 턴: 지시문을 만들지 못해 판정을 건너뜁니다. 다음 리뷰어 턴 뒤 다시 시도합니다." >&2
    return 0
  fi
  case "$JUDGE_TRIGGER" in
    round) reason_text="리뷰어 ${JUDGE_ROUND}회째" ;;
    oos)   reason_text="범위 밖 요청" ;;
    *)     reason_text="리뷰어 ${JUDGE_ROUND}회째 + 범위 밖 요청" ;;
  esac
  echo "--- 판정 턴: ${j_tool} (사유: ${reason_text}, 대상: ${JUDGE_TARGETS}) ---" >&2
  echo "판정 도구: ${j_tool} / 모델 요청: ${j_model_value:-none} / effort 시도: ${j_effort_value:-none} (후보: ${JUDGE_CANDIDATE}, 읽기 전용 실행)" >&2

  # 어댑터 실행 — 리뷰어 턴과 같은 환경에서 턴 파일·지시문·실행 방식만 바꾼다. TOOL_ANSWER_ONLY=1 은 판정 도구가
  # 파일을 쓰지 못하게 하고 마지막 답을 어댑터가 판정 파일로 쓰게 한다(spec D7).
  local j_env=(env -u TOOL_MODEL -u TOOL_EFFORT -u EFFORT_SOURCE
    "SESSION_PATH=${session_dir}" "PROMPT_FILE=${prompt_file}" "EXPECTED_TURN_FILE=${judge_file}"
    "TOOL_BIN=$(get_tool_config "$j_tool" "bin" "")" "PROJECT_ROOT=${project_root}"
    "TOOL_ANSWER_ONLY=1")
  if [[ -n "$j_model_value" ]]; then j_env+=("TOOL_MODEL=${j_model_value}"); fi
  if [[ -n "$j_effort_value" ]]; then j_env+=("TOOL_EFFORT=${j_effort_value}"); fi
  local j_start j_end j_rc=0 j_status="ok" j_stale=0
  rm -f "${session_dir}/.review_wait_status" "${session_dir}/.codex_output.log" "${session_dir}/.claude_output.log" 2>/dev/null || true
  if [[ -e "${session_dir}/.review_wait_status" || -L "${session_dir}/.review_wait_status" \
        || -e "${session_dir}/.codex_output.log" || -L "${session_dir}/.codex_output.log" \
        || -e "${session_dir}/.claude_output.log" || -L "${session_dir}/.claude_output.log" ]]; then
    j_stale=1
  fi
  rr_init
  # 판정 과정을 옆 herdr pane 에 보인다(표시 전용 — 실패해도 판정은 그대로, review_common.sh judge_pane_*).
  # rr_init 뒤에 부르므로 herdr 를 기다리는 동안 온 신호는 기록되고 rr_spawn_and_wait 가 어댑터를 띄우지 않는다.
  judge_pane_open "$session_dir" "$j_tool" "판정 턴 — ${j_tool} / 모델 ${j_model_value:-CLI 기본값} / 사유: ${reason_text} / 대상: ${JUDGE_TARGETS} (${relative_session_dir})"
  j_start="$(date +%s 2>/dev/null)" || j_start=""
  rr_spawn_and_wait "${j_env[@]}" bash "${script_dir}/adapter_${j_tool}.sh" || j_rc=$?
  j_end="$(date +%s 2>/dev/null)" || j_end=""
  judge_pane_close
  if [[ "$j_rc" -gt 128 ]]; then
    echo "판정이 중단됐습니다. 리뷰어 턴 ${NEXT_TURN_NUMBER} 은 완료돼 기록됐습니다(${relative_expected_turn_file}). 판정은 다음 리뷰어 턴 뒤 다시 시도합니다." >&2
    exit "$j_rc"
  fi
  if [[ "$j_rc" -ne 0 ]]; then
    j_status="fail"
    if [[ "$j_rc" -eq 124 ]]; then j_status="timeout"; fi
  fi

  # 실제 모델·토큰 관측과 계측 행 (review_type 자리에 judge). 리뷰 비용 줄이 이 행을 더한다.
  local j_obs_dir="$session_dir" j_obs j_actual_model j_tokens j_wall="unavailable"
  if [[ "$j_stale" -eq 1 ]]; then j_obs_dir="-"; fi
  j_obs="$(observe_actual "$j_tool" "$j_obs_dir" "-" 2>/dev/null)" || j_obs=""
  [[ "$j_obs" == *$'\t'* ]] || j_obs=$'unknown\tunknown'
  j_actual_model="${j_obs%%$'\t'*}"
  j_tokens="$(observe_turn_tokens "$j_tool" "$j_obs_dir" 2>/dev/null)" || j_tokens="-"
  if [[ "$j_start" =~ ^[0-9]+$ && "$j_end" =~ ^[0-9]+$ ]]; then
    j_wall="$(( j_end - j_start ))s"
    append_turn_metric "$NEXT_TURN_NUMBER" "judge" "$j_tool" "$j_effort_value" \
      "$(wc -c < "$prompt_file" 2>/dev/null | tr -d ' ' || printf '-')" "-" "$j_start" "$j_end" "$j_status" "$j_actual_model" "$j_tokens" || true
    if [[ "$METRIC_WRITE_OK" -ne 1 ]]; then
      echo "⚠️  판정 턴 계측 기록 실패 — 이 판정은 turn_metrics.tsv 에 남지 않습니다 (리뷰 진행에는 영향 없음)" >&2
    fi
  fi
  # 리뷰 비용 줄의 「이번 턴」 토큰에 이 판정을 더한다 (둘 다 숫자일 때만).
  if [[ "${metric_tokens:-}" =~ ^[0-9]+$ && "$j_tokens" =~ ^[0-9]+$ ]]; then
    metric_tokens=$(( metric_tokens + j_tokens ))
  fi

  # 판독과 기록
  local parsed="" j_run_status="$j_status"
  if [[ "$j_status" == "ok" ]]; then
    if [[ ! -f "$judge_file" ]]; then
      j_run_status="fail"
    else
      # shellcheck disable=SC2086
      if parsed="$(judge_parse "$judge_file" $JUDGE_TARGETS)"; then j_run_status="ok"; else j_run_status="invalid"; parsed=""; fi
    fi
  fi
  if ! append_judge_run "$session_dir" "$NEXT_TURN_NUMBER" "$JUDGE_ROUND" "$JUDGE_TRIGGER" "$JUDGE_CANDIDATE" "$j_actual_model" "$j_run_status" "$parsed"; then
    echo "⚠️  판정 기록(judge_runs.tsv)을 쓰지 못했습니다 — 이 판정이 기록되지 않아 다음 판정에서 후보가 다시 뽑히거나 2턴 간격이 지켜지지 않을 수 있습니다." >&2
  fi

  # 끝 출력 (spec D10)
  local id v c d
  case "$j_run_status" in
    ok)
      echo "judge: ${j_tool} / ${j_actual_model} / ${j_wall}"
      echo "judge file: ${judge_rel}"
      while IFS=$'\t' read -r id v c d; do
        [[ -n "$id" ]] || continue
        if [[ "$v" == "판정 없음" ]]; then echo "judge verdict: ${id} 판정 없음"
        else echo "judge verdict: ${id} ${v} (${c})"; fi
      done <<<"$parsed"
      {
        echo "판정에 따라 다음 Author 턴에서 할 일:"
        while IFS=$'\t' read -r id v c d; do
          [[ -n "$id" ]] || continue
          case "$v" in
            "지금 고침")   echo "  ${id}: 고칩니다. 응답 줄은 평소와 같습니다(수용)." ;;
            "알려진 한계") echo "  ${id}: 고치지 않습니다. 응답 줄에 「- ${id} — 판정(알려진 한계). 고치지 않음」 으로 적습니다." ;;
            "걷어냄")     echo "  ${id}: 판정이 적은 장치를 걷어내거나 바꿉니다(${d}). 응답 줄에 「- ${id} — 판정(걷어냄). <걷어낸 것과 바꾼 것>」 으로 적습니다." ;;
            *)            echo "  ${id}: 판정 없음 — 평소대로 고치거나 근거로 반박합니다." ;;
          esac
        done <<<"$parsed"
        echo "  사람이 정한 것(REQUEST 의 「결정: 사람」 줄, --decision)이 판정과 어긋나면 사람의 결정을 따릅니다."
      } >&2
      ;;
    invalid)
      echo "⚠️  판정 턴: 판정 파일에 유효한 판정 줄이 없습니다(${judge_rel}). 리뷰어 턴 결과는 그대로입니다. 다음 리뷰어 턴 뒤 다시 시도합니다." >&2 ;;
    timeout)
      echo "⚠️  판정 턴: 판정 도구(${j_tool})가 시간 안에 끝나지 않았습니다. 리뷰어 턴 결과는 그대로입니다. 다음 리뷰어 턴 뒤 다시 시도합니다." >&2 ;;
    *)
      echo "⚠️  판정 턴: 판정 도구(${j_tool})가 실패했습니다(exit ${j_rc}). 리뷰어 턴 결과는 그대로입니다. 다음 리뷰어 턴 뒤 다시 시도합니다." >&2 ;;
  esac
  return 0
}

# --- 메인 ---
# 테스트 seam: `source run_review_turn.sh` 로 호출되면 함수 정의만 로드하고 반환한다.
# production 경로는 항상 `bash run_review_turn.sh <session>` 이므로 동작이 바뀌지 않는다.
if [[ "${BASH_SOURCE[0]}" != "${0}" ]]; then
  return 0
fi

case "${1:-}" in
  -h|--help|help)
    usage
    exit 0
    ;;
esac

REOPEN_REASON=""
CONVERGED_MODE=0
DECISION_TEXT=""
OVERRIDE_TEXT=""
EXTEND_TURNS=""
session_arg=""
# require_line_arg <옵션> <남은 인자 수> <값> <예시> — 비지 않은 한 줄 값인지 검사합니다.
require_line_arg() {
  if [[ "$2" -lt 2 || -z "${3//[[:space:]]/}" ]]; then
    echo "$1 은 값이 필요합니다. 예: $1 \"$4\"" >&2
    exit 1
  fi
  case "$3" in
    *$'\n'*) echo "$1 값은 한 줄이어야 합니다." >&2; exit 1 ;;
    -*)
      # 지원 옵션·도움말(-h·--help)·오타 옵션이 값으로 소비돼 기록되는 것을 막습니다.
      echo "$1 의 값 자리에 옵션처럼 보이는 값($3)이 왔습니다. 값을 따옴표로 감싸 옵션 바로 뒤에 적고, '-' 로 시작하지 않게 쓰십시오. 예: $1 \"$4\"" >&2; exit 1 ;;
  esac
}
while [[ $# -gt 0 ]]; do
  case "$1" in
    --reopen)
      if [[ $# -lt 2 || -z "${2//[[:space:]]/}" ]]; then
        echo "--reopen 은 사유가 필요합니다. 예: --reopen \"기록 커밋에서 gitlink 가 바뀜\"" >&2
        exit 1
      fi
      case "$2" in
        *$'\n'*) echo "--reopen 사유는 한 줄이어야 합니다." >&2; exit 1 ;;
        -*)
          echo "--reopen 의 사유 자리에 옵션처럼 보이는 값($2)이 왔습니다. 사유를 따옴표로 감싸 --reopen 바로 뒤에 적고, '-' 로 시작하지 않게 쓰십시오." >&2; exit 1 ;;
      esac
      REOPEN_REASON="$2"
      shift 2
      ;;
    --decision)
      require_line_arg --decision "$#" "${2:-}" "F5 는 값 복구 후 재확인"
      DECISION_TEXT="$2"
      shift 2
      ;;
    --override)
      require_line_arg --override "$#" "${2:-}" "주성 — 남은 F2 는 수용하고 종결"
      OVERRIDE_TEXT="$2"
      shift 2
      ;;
    --converged)
      CONVERGED_MODE=1
      shift
      ;;
    --extend-turns)
      if [[ $# -lt 2 || ! "${2:-}" =~ ^[1-9][0-9]?$ ]]; then
        echo "--extend-turns 는 늘릴 턴 수(1~99)가 필요합니다. 예: --extend-turns 6" >&2
        exit 1
      fi
      EXTEND_TURNS="$2"
      shift 2
      ;;
    -*)
      usage
      exit 1
      ;;
    *)
      if [[ -n "$session_arg" ]]; then
        usage
        exit 1
      fi
      session_arg="$1"
      shift
      ;;
  esac
done
if [[ -z "$session_arg" ]]; then
  usage
  exit 1
fi
if [[ -n "$REOPEN_REASON" && -n "$DECISION_TEXT" ]]; then
  echo "--reopen 과 --decision 은 함께 쓰지 않습니다. 수렴한 세션은 --reopen, 미해결 이의가 남은 세션은 --decision 을 씁니다." >&2
  exit 1
fi
if [[ -n "$OVERRIDE_TEXT" && ( -n "$REOPEN_REASON" || -n "$DECISION_TEXT" || -n "$EXTEND_TURNS" ) ]]; then
  echo "--override 는 세션을 종결하므로 --reopen·--decision·--extend-turns 와 함께 쓰지 않습니다." >&2
  exit 1
fi

session_dir="$(resolve_path "$session_arg")"

if [[ ! -d "$session_dir" ]]; then
  echo "session directory not found: $session_dir" >&2
  exit 1
fi

validate_session_dir "$session_dir"
load_session_state "$SESSION_FILE"
turn_limit="$(read_session_turn_limit "$SESSION_FILE")"

# --converged: 종결 판정만 하고 끝냅니다 (rd review converged·seal 이 부릅니다).
if [[ "$CONVERGED_MODE" == "1" ]]; then
  load_review_config "$REVIEW_TYPE"
  init_review_author
  if review_converged_check "$session_dir"; then
    echo "converged"
    exit 0
  fi
  printf 'pending\t%s\n' "$CONV_REASON"
  exit 1
fi

# Branch Context strict 검증 (Task 8 — fr-branch-tag-lifecycle)
if declare -f validate_branch_context >/dev/null 2>&1; then
  if ! validate_branch_context "$session_dir"; then
    echo "review turn: branch context 불일치로 중단" >&2
    exit 1
  fi
fi

# --override: 사람이 남은 이의를 덮고 종결합니다. 어댑터·턴 한도와 무관하므로 여기서 끝냅니다.
if [[ -n "$OVERRIDE_TEXT" ]]; then
  with_state_guard "$SESSION_FILE" apply_user_override "$session_dir" || exit 1
  exit 0
fi

handoff_pending=0
classify_rc=0
classify_session_for_reviewer "$session_dir" || classify_rc=$?
case "$classify_rc" in
  0) ;;
  10) handoff_pending=1 ;;
  *) exit 1 ;;
esac

load_review_config "$REVIEW_TYPE"
# 확인 턴(앞 Reviewer 턴이 수렴해 남은 후보에게 넘긴 턴)만 Reviewer 턴이 연달아 오는 것을 받는다.
allow_same=""
if confirm_turn_pending "$session_dir"; then allow_same="allow-same"; fi
compute_next_turn "$TURNS_DIR" "reviewer" $allow_same

# --- A: 모델·effort 해석의 입력 (spec D4) ---
# 판정 원본은 세션 생성 시 SESSION.md 에 고정 기록된 execution-path 다.
# 턴마다 REQUEST.md 를 재파싱하지 않으므로 REQUEST 아카이브 후에도 안전하다.
# 해석 자체는 도구 루프 안에서 도구마다 한다(resolve_review_selection).
EXECUTION_PATH="$(read_execution_path "$SESSION_FILE")"

relative_session_dir="${session_dir#${project_root}/}"
relative_session_file="${SESSION_FILE#${project_root}/}"
relative_checkpoint_file="${CHECKPOINT_FILE#${project_root}/}"
relative_user_action_file="${USER_ACTION_FILE#${project_root}/}"
relative_expected_turn_file="${EXPECTED_TURN_FILE#${project_root}/}"
relative_latest_turn_file="${LATEST_TURN_FILE#${project_root}/}"

# --extend-turns: 한도에 도달한 세션만 늘립니다. SESSION 쓰기는 아래 전환(apply_author_handoff)에서 한 번에 합니다.
old_turn_limit="$turn_limit"
new_turn_limit=""
limit_reached=0
if [[ "$EXISTING_TURN_COUNT" -ge "$turn_limit" || "$NEXT_TURN_INDEX" -gt "$turn_limit" ]]; then
  limit_reached=1
fi
if [[ -n "$EXTEND_TURNS" ]]; then
  if [[ "$limit_reached" != "1" ]]; then
    echo "--extend-turns 는 턴 한도에 도달한 세션에만 씁니다 (한도 ${turn_limit}, 다음 턴 ${NEXT_TURN_NUMBER}). --extend-turns 없이 다시 실행하십시오." >&2
    exit 1
  fi
  if [[ "$handoff_pending" != "1" ]]; then
    echo "--extend-turns 는 Author 턴을 Reviewer 에게 넘기는 실행에서만 씁니다. 먼저 Author 턴을 쓰십시오." >&2
    exit 1
  fi
  new_turn_limit=$((turn_limit + EXTEND_TURNS))
  if [[ "$NEXT_TURN_INDEX" -gt "$new_turn_limit" ]]; then
    echo "--extend-turns ${EXTEND_TURNS} 로는 다음 턴(${NEXT_TURN_NUMBER})이 한도(${new_turn_limit}) 안에 들지 않습니다. 더 큰 값을 주십시오." >&2
    exit 1
  fi
  turn_limit="$new_turn_limit"
  limit_reached=0
fi
if [[ "$limit_reached" == "1" ]]; then
  echo "session already reached the turn limit (${turn_limit}): $relative_session_dir" >&2
  print_finding_trend "$session_dir" || true
  if [[ "$handoff_pending" == "1" && -n "$REOPEN_REASON" ]]; then
    # 수렴한 세션의 재확인은 이의를 이어 가는 회전이 아니라 바뀐 트리를 한 번 확인하는 턴이므로 AI 도 2턴을 늘려 잇습니다.
    echo "  수렴한 세션의 재확인 턴입니다. 같은 명령에 --extend-turns $((10#$NEXT_TURN_INDEX - turn_limit)) 을 붙여 다시 실행하십시오." >&2
  elif [[ "$handoff_pending" == "1" ]]; then
    echo "  사람이 더 이어 가기로 정했으면 늘릴 턴 수를 --extend-turns <N> 으로 붙여 다시 실행하십시오." >&2
  fi
  # --override 는 미해결 이의가 확인된 awaiting-user 세션에서만 실행됩니다(--decision 이 그 확인을 통과한 경우).
  if [[ "$STATUS" == "awaiting-user" && -n "$DECISION_TEXT" ]]; then
    echo "  사람이 남은 이의를 덮고 종결하기로 정했으면 --override \"<결정한 사람> — <그 사람이 한 말>\" 로 종결하십시오." >&2
  fi
  exit 1
fi

# --- reviewer 턴 dispatch 직전 head 재snapshot (§3.2.1) ---
# 턴 한도 검사 뒤에 둡니다 — 턴을 시작하지 않는 경로에서 SESSION 을 건드리지 않기 위함입니다.
# Author 턴 전환이 있는 실행은 재snapshot 과 전환을 같은 상태 잠금 안에서 합니다. 잠금 밖에서 재snapshot 하면
# 거부될 실행이 SESSION 을 먼저 바꾸거나, 겹친 종결이 쓴 상태를 낡은 내용으로 덮을 수 있습니다.
resnapshot_then_handoff() {
  # 재snapshot 과 전환을 같은 디렉터리의 작업 사본에 차례로 적용하고, 둘 다 검증을 통과한 뒤 SESSION 을 한 번만
  # 교체합니다. 중간에 거부되거나 실행이 끊겨도 SESSION 은 실행 전 그대로이고 작업 사본만 남습니다.
  # 완료 안내(재snapshot·재개·연장·인계)는 SESSION 교체에 성공한 뒤에만 냅니다.
  local work rs_file rs_log rs_rc=0 line
  # 잠금 밖에서 본 Open Issues 조건을 잠금 안에서 다시 확인합니다(겹친 --override 가 CHECKPOINT 를 바꿨을 수 있음).
  if [[ -n "$REOPEN_REASON" || -n "$DECISION_TEXT" ]] && override_checkpoint_done "$session_dir"; then
    pending_override_notice "$session_dir"
    return 1
  fi
  if [[ -n "$DECISION_TEXT" ]] && ! session_unresolved_confirmed "$session_dir"; then
    return 1
  fi
  if [[ -n "$REOPEN_REASON" ]] && ! reopen_session_converged "$session_dir"; then
    echo "리뷰 세션을 다시 열 수 없습니다 — 수렴한 세션이 아닙니다 (${REOPEN_UNRESOLVED_REASON})." >&2
    return 1
  fi
  work="$(mktemp "${session_dir}/.SESSION.work.XXXXXX")" && cp -p "$SESSION_FILE" "$work" || {
    rm -f "${work:-}"
    echo "review turn: SESSION 작업 사본을 만들지 못했습니다 — 바꾸지 않고 중단합니다." >&2
    return 1
  }
  # 재snapshot 은 현재 셸에서 실행하고(전역 유지) 안내만 임시 파일로 받습니다.
  rs_file="$(mktemp "${session_dir}/.resnapshot.log.XXXXXX")" || { rm -f "$work"; echo "review turn: 임시 파일 생성 실패 — 바꾸지 않고 중단합니다." >&2; return 1; }
  resnapshot_review_head "$session_dir" "$work" "$REVIEW_TYPE" 2>"$rs_file" || rs_rc=$?
  rs_log="$(cat "$rs_file")"; rm -f "$rs_file"
  if [[ "$rs_rc" != "0" ]]; then
    rm -f "$work"
    [[ -n "$rs_log" ]] && printf '%s\n' "$rs_log" >&2
    echo "review turn: head 재snapshot 실패로 턴을 시작하지 않습니다." >&2
    return 1
  fi
  # 재snapshot 의 완료 안내 외 줄(경고)은 결과와 상관없이 보여 줍니다.
  while IFS= read -r line; do
    [[ -z "$line" || "$line" == "review head 재snapshot: "* ]] || printf '%s\n' "$line" >&2
  done <<<"$rs_log"
  if ! apply_author_handoff "$work" "${@:2}"; then
    rm -f "$work"
    return 1
  fi
  if ! mv "$work" "$SESSION_FILE"; then
    rm -f "$work"
    echo "review turn: SESSION 교체(mv) 실패 — SESSION 을 바꾸지 않고 중단합니다." >&2
    return 1
  fi
  while IFS= read -r line; do
    [[ "$line" == "review head 재snapshot: "* ]] && printf '%s\n' "$line" >&2
  done <<<"$rs_log"
  for line in "${HANDOFF_NOTICES[@]}"; do printf '%s\n' "$line" >&2; done
}
# 모든 거부 검사를 통과한 뒤에만 Author→Reviewer 상태 전환을 씁니다 (spec 3.2).
if [[ "$handoff_pending" != "1" ]]; then
  if ! resnapshot_review_head "$session_dir" "$SESSION_FILE" "$REVIEW_TYPE"; then
    echo "review turn: head 재snapshot 실패로 턴을 시작하지 않습니다." >&2
    exit 1
  fi
else
  reopen_line=""
  reopen_head="- $(date '+%Y-%m-%d %H:%M') $(basename "$HANDOFF_TURN_FILE") 뒤"
  if [[ -n "$REOPEN_REASON" ]]; then
    reopen_line="${reopen_head} 재개: ${REOPEN_REASON}"
  elif [[ -n "$DECISION_TEXT" ]]; then
    reopen_line="${reopen_head} 사용자 결정으로 재개: ${DECISION_TEXT}"
  fi
  # 턴 한도 연장은 결정·사유 줄과 섞지 않고 별도 줄로 남깁니다(결정 본문을 그대로 보존하기 위해).
  if [[ -n "$new_turn_limit" ]]; then
    ext_line="${reopen_head} 턴 한도 연장: ${old_turn_limit} → ${new_turn_limit}"
    if [[ -n "$reopen_line" ]]; then reopen_line+=$'\n'"$ext_line"; else reopen_line="$ext_line"; fi
  fi
  if ! with_state_guard "$SESSION_FILE" resnapshot_then_handoff "$SESSION_FILE" "$HANDOFF_TURN_FILE" "$reopen_line" "$new_turn_limit"; then
    exit 1
  fi
fi
# 어댑터 실행 직전 head — 실행 기록(reviewer_runs.tsv)의 head 열. 값이 없는 세션은 `-`.
RUN_HEAD="$(session_branch_field "$SESSION_FILE" review-head-oid 2>/dev/null || true)"
[[ -n "$RUN_HEAD" ]] || RUN_HEAD="-"
# USER_ACTION.md 의 결정 표시는 SESSION 의 Reopen History 에서 만듭니다. 매 실행 맞추므로
# 첫 기록이 실패했어도 옵션 없는 재시도가 복구합니다.
sync_user_decisions || true
# 이 작업의 REQUEST 경로 — 기록 커밋 뒤에는 루트 REQUEST.md 가 비어 있어 구간의 보관본을 씁니다 (review_request_file).
REVIEW_REQUEST_FILE="REQUEST.md"
REVIEW_REQUEST_RECORD=""
request_file_opt="$(session_scope_field "$SESSION_FILE" request-file)"
if [[ -n "$request_file_opt" ]]; then
  # rd light 의 기록 한 장. 없으면 완료 기준 없이 리뷰하게 되므로 멈춥니다.
  [[ -f "${project_root}/${request_file_opt}" ]] || { echo "review turn: 이 세션의 완료 기준 파일이 없습니다: ${request_file_opt}" >&2; exit 1; }
  REVIEW_REQUEST_FILE="$request_file_opt"; REVIEW_REQUEST_RECORD=1
elif [[ "$REVIEW_TYPE" == "diff-review" ]] && declare -f review_request_file >/dev/null 2>&1; then
  REVIEW_REQUEST_FILE="$(review_request_file \
    "$(session_branch_field "$SESSION_FILE" review-base-oid 2>/dev/null || true)" \
    "$(session_branch_field "$SESSION_FILE" review-head-oid 2>/dev/null || true)")"
fi
export REVIEW_REQUEST_FILE REVIEW_REQUEST_RECORD
# 갱신된 Review Target 을 프롬프트에 반영합니다 — 기록된 OID 와 reviewer 가 읽는 diff 를 같게 유지합니다.
load_session_state "$SESSION_FILE"
# 작업 AI·리뷰 대상 서명·모델 규칙 판정 입력 (spec D5·D6·D9). 갱신된 Review Target 기준이라 재snapshot 뒤에 구한다.
init_review_author
TARGET_SIG="$(review_target_sig "$session_dir")"
compute_selection_inputs

# 프롬프트 생성
prompt_file="$(mktemp)" || { echo "run_review_turn: 임시 파일 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$prompt_file" && -f "$prompt_file" ]] || { echo "run_review_turn: 임시 파일 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
chmod 600 "$prompt_file"
# macOS 기본 bash 3.2 는 set -e 와 EXIT trap 이 함께 있으면 미정의 변수로 죽을 때 종료 코드를 0 으로 둔다(trap 이 없으면 1).
#   그래서 끝까지 갔다는 표시(_DONE) 없이 0 으로 끝나면 실패로 바꾼다. trap 을 건 뒤 0 으로 끝내는 자리는 먼저 이 표시를 세운다.
#   신호로 끝날 때도 trap 의 $? 가 0 일 수 있어 같은 안내가 나온다(신호의 종료 상태는 그대로다). 그래서 안내는 원인을 하나로 단정하지 않는다.
_DONE=0
cleanup() {
  local rc=$?
  rm -f "$prompt_file"
  # 병렬 첫 리뷰 턴이 띄운 pane 이 남았으면 닫는다(예기치 않은 종료 — 평소에는 이미 닫혀 있다).
  if declare -f parallel_pane_close_all >/dev/null 2>&1; then parallel_pane_close_all; fi
  if [[ "$rc" -eq 0 && "$_DONE" -eq 0 ]]; then echo "review turn: 중간에 멈췄습니다(위에 오류가 있으면 그 오류, 없으면 종료 신호 때문입니다). 리뷰 턴이 끝나지 않은 것으로 보십시오." >&2; exit 1; fi
}
trap cleanup EXIT

build_review_prompt "$prompt_file" \
  "$relative_session_dir" "$relative_session_file" \
  "$relative_checkpoint_file" "$relative_user_action_file" \
  "$relative_latest_turn_file" "$relative_expected_turn_file" \
  "$REVIEW_TYPE" "$REVIEW_TARGET" "$REVIEW_GOAL" \
  "$turn_limit" "$NEXT_TURN_NUMBER"

# 자기 리뷰 턴(RUN_SELF=1)의 턴 파일 첫 줄에 Self-Review Notice 를 넣는다. 도구와 상관없이 여기 한 곳에서 넣는다 — 어댑터는 넣지 않는다.
# 어댑터가 성공한 뒤(리뷰 도구의 프로세스 그룹이 끝난 것을 어댑터가 확인한 뒤)에만 부른다. 넣지 못해도 턴을 실패로 돌리지 않는다 —
# 자기 리뷰라는 사실은 reviewer_runs.tsv 의 mode=self-review 와 Tool History 에 남는다.
insert_self_review_notice() { # insert_self_review_notice <턴 파일> <리뷰 도구> <세션 폴더>
  local turn="$1" tool="$2" dir="$3" tmp
  tmp="$(mktemp "${dir}/.self_review_notice.XXXXXX")" || tmp=""
  if [[ -n "$tmp" ]] \
     && { printf '> **⚠️ Self-Review Notice:** 이 턴은 독립 리뷰어 대신 작업 AI 와 같은 계열의 %s(self-review)가 작성했습니다. 독립성이 보장되지 않으므로 결과를 비판적으로 검토하세요.\n\n' "$tool"
          cat "$turn"; } > "$tmp" \
     && mv "$tmp" "$turn"; then
    return 0
  fi
  [[ -z "$tmp" ]] || rm -f "$tmp" 2>/dev/null || true
  echo "⚠️  자기 리뷰 표시(Self-Review Notice)를 턴 파일에 넣지 못했습니다: ${turn}" >&2
  echo "    이 턴은 ${tool} 의 자기 리뷰입니다. reviewer_runs.tsv 에는 mode=self-review 로 남습니다." >&2
  return 0
}

# --- Fallback 루프 ---
succeeded=false
used_tool=""

# 후보: PRIORITY 에서 작업 AI 와 모델 계열이 같은 도구를 뺀 목록을 원형 순서로 돈다. 쓸 수 없는 후보(어댑터·바이너리 없음, 모델 계열 불명)는
# 건너뛰고 skipped 줄을 남긴다. 쓸 수 있는 독립 후보가 없을 때만 작업 AI 와 같은 계열의 도구를 자기 리뷰로 쓴다 (spec D6).
review_build_run_order

# --- 병렬 첫 리뷰 턴 (spec parallel-first-review-turn D1·D7) ---
# 조건이 맞으면 자리마다 독립 리뷰를 동시에 돌리고, 성공한 것이 있으면 합침 지시 블록을 실어 지시문을 다시 만든다.
# 아래 fallback 루프는 그대로다 — 그 턴의 리뷰어가 세션 폴더에 Reviewer 턴 하나를 쓴다.
if parallel_first_turn_wanted; then
  parallel_first_turn || true
fi
if [[ -n "$PAR_MERGE_BLOCK" ]]; then
  REVIEW_PARALLEL_BLOCK="$PAR_MERGE_BLOCK"
  if ! build_review_prompt "$prompt_file" \
    "$relative_session_dir" "$relative_session_file" \
    "$relative_checkpoint_file" "$relative_user_action_file" \
    "$relative_latest_turn_file" "$relative_expected_turn_file" \
    "$REVIEW_TYPE" "$REVIEW_TARGET" "$REVIEW_GOAL" \
    "$turn_limit" "$NEXT_TURN_NUMBER" 2>/dev/null; then
    echo "병렬 첫 리뷰: 합침 지시문을 만들지 못해 합침 없이 단일 리뷰로 진행합니다." >&2
    PAR_MERGE_BLOCK=""; REVIEW_PARALLEL_BLOCK=""
    build_review_prompt "$prompt_file" \
    "$relative_session_dir" "$relative_session_file" \
    "$relative_checkpoint_file" "$relative_user_action_file" \
    "$relative_latest_turn_file" "$relative_expected_turn_file" \
    "$REVIEW_TYPE" "$REVIEW_TARGET" "$REVIEW_GOAL" \
    "$turn_limit" "$NEXT_TURN_NUMBER" 2>/dev/null
  fi
  REVIEW_PARALLEL_BLOCK=""
fi

for ((ri = 0; ri < ${#RUN_ORDER[@]}; ri++)); do
  tool="${RUN_ORDER[$ri]}"
  adapter="${script_dir}/adapter_${tool}.sh"
  tool_bin="$(get_tool_config "$tool" "bin" "")"
  self_review_warning="$(get_tool_config "$tool" "self_review_warning" "true")"

  # self-review 게이트 (safeguard-self-review-block)
  # 도구의 모델 계열이 작업 AI 와 같으면 generator==reviewer(self-review) — 정책에 따라 차단/승인/진행
  if [[ "$RUN_SELF" -eq 1 ]]; then
    sr_policy="$(resolve_self_review_policy \
      "$(get_tool_config "$tool" self_review_policy "")" \
      "$self_review_warning")"
    sr_decision="$(evaluate_self_review_gate "$sr_policy" "${RD_AUTOPILOT:-}" "${RD_SELF_REVIEW_APPROVE:-}")"
    case "$sr_decision" in
      block)
        record_self_review_block "$USER_ACTION_FILE"
        # 차단 안내는 USER_ACTION.md 를 통째로 다시 씁니다. SESSION 의 Reopen History 에서 결정 표시를 다시 만듭니다
        # (옵션 없이 재시도해 다시 차단될 때도 같습니다).
        sync_user_decisions || true
        echo "self-review 차단: 독립 reviewer 부재 + self_review_policy=block." >&2
        echo "재개 방법은 ${relative_user_action_file} 를 참조하세요." >&2
        exit 3
        ;;
      proceed-silent)
        self_review_warning="false"
        ;;
      proceed-warn)
        self_review_warning="true"
        ;;
      proceed-autopilot)
        self_review_warning="true"
        echo "autopilot: self-review 차단 정책이나 자율성 보존을 위해 자동 진행합니다 (mode=self-review 기록)." >&2
        ;;
    esac
    # 자기 리뷰 경고는 도구와 상관없이 여기서 낸다. 턴 파일의 Self-Review Notice 는 어댑터가 성공한 뒤 넣는다.
    if [[ "$self_review_warning" == "true" ]]; then
      echo "⚠️  독립 리뷰어를 사용할 수 없어 ${tool}(self-review)로 fallback합니다." >&2
      echo "    셀프 리뷰는 독립성이 보장되지 않습니다." >&2
    fi
  fi

  echo "--- 리뷰 도구 실행: ${tool} ---" >&2
  if [[ -n "$PAR_MERGE_BLOCK" ]]; then
    echo "    이 실행이 독립 리뷰 ${PAR_OK_N}개를 Reviewer 턴 하나로 합칩니다." >&2
  fi

  export SESSION_PATH="$session_dir"
  export PROMPT_FILE="$prompt_file"
  export EXPECTED_TURN_FILE="$EXPECTED_TURN_FILE"
  export TOOL_BIN="$tool_bin"
  export PROJECT_ROOT="$project_root"

  # 모델·effort 는 도구마다 해석해 해석값만 어댑터에 넘긴다 (spec D4·D5).
  # `env -u` 로 먼저 **제거**하는 것이 핵심이다. 호출자 환경에 이 변수들이 남아 있으면
  # ① effort 를 넘기지 않기로 해석해도 어댑터가 상속값을 읽어 실제로 effort 를 전달하고
  # ② 설정하지 않은 도구도 상속값을 받아 입력 환경에 따라 계약이 깨지며
  # ③ 부모 표시는 계산값을 보고하므로 표시와 실제가 어긋난다.
  resolve_review_selection "$tool" "$EXECUTION_PATH" "$REVIEW_TYPE"
  # TOOL_ANSWER_ONLY 는 판정 턴만 쓴다. 호출자 환경에 남아 있어도 리뷰어 턴이 「답만 받기」 로 돌지 않게 지운다.
  adapter_env=(env -u TOOL_MODEL -u TOOL_EFFORT -u EFFORT_SOURCE -u TOOL_ANSWER_ONLY)
  if [[ -n "$MODEL_VALUE" ]]; then
    adapter_env+=("TOOL_MODEL=${MODEL_VALUE}")
  fi
  if [[ -n "$EFFORT_VALUE" ]]; then
    adapter_env+=("TOOL_EFFORT=${EFFORT_VALUE}" "EFFORT_SOURCE=${EFFORT_SOURCE}")
  fi
  printf '%s\n' "$(format_selection_line "$tool")" >&2
  if [[ "$MODEL_BASIS" == "$EFFORT_BASIS" ]]; then sel_basis="$EFFORT_BASIS"; else sel_basis="모델 ${MODEL_BASIS}, effort ${EFFORT_BASIS}"; fi
  echo "리뷰어 모델·effort: ${tool} ${MODEL_VALUE:-none}/${EFFORT_VALUE:-none} — 근거: ${sel_basis}" >&2

  # 어댑터 실행 — 실행 후 실패하면 즉시 중단 (세션 오염 가능)
  # 계측: 시작/종료 경계는 어댑터 프로세스 전후 (spec §4.2). 후처리(validate)는 비포함.
  # effort 열은 요청 effort 다 — 두 도구 모두 해석값을 넘기므로 도구와 상관없이 기록한다 (spec D9).
  metric_effort="$EFFORT_VALUE"
  metric_prompt_bytes="$(wc -c < "$prompt_file" 2>/dev/null | tr -d ' ' || printf '-')"
  metric_target_bytes="$(compute_target_bytes)"
  # 시간 원천도 fail-open — date 실패가 어댑터 실행·턴 진행·종료 코드에 영향을 주지 않는다.
  metric_start="$(date +%s 2>/dev/null)" || metric_start=""
  # 사전 정리(spec §2.1): 이전 턴의 상태 파일·안정 로그를 이번 실행의 것으로 읽지 않도록
  # 어댑터 실행 직전에 부모가 지운다. 지운 뒤에도 경로가 남으면(디렉터리 형태·권한 문제)
  # STALE_UNCLEARED=1 — 실패 진단이 세 파일을 모두 없는 것으로 취급한다. 어댑터는 그대로 실행한다.
  rm -f "${session_dir}/.review_wait_status" "${session_dir}/.codex_output.log" "${session_dir}/.claude_output.log" "${session_dir}/.agy_output.log" 2>/dev/null || true
  STALE_UNCLEARED=0
  if [[ -e "${session_dir}/.review_wait_status" || -L "${session_dir}/.review_wait_status" \
        || -e "${session_dir}/.codex_output.log" || -L "${session_dir}/.codex_output.log" \
        || -e "${session_dir}/.claude_output.log" || -L "${session_dir}/.claude_output.log" \
        || -e "${session_dir}/.agy_output.log" || -L "${session_dir}/.agy_output.log" ]]; then
    STALE_UNCLEARED=1
  fi
  # HUP·INT·TERM 을 받으면 어댑터에 SIGTERM 을 전달하고 RD_REVIEW_TERM_GRACE 초(기본 15)까지 기다린다.
  # 어댑터 실행 직전 CHECKPOINT.md 내용 지문 (파일 없으면 빈 값). 중단 시 보존 안내가 변경 여부를 관측하는 기준이다.
  checkpoint_sum_before="$(cksum < "$CHECKPOINT_FILE" 2>/dev/null || true)"
  rr_init
  adapter_rc=0
  rr_spawn_and_wait "${adapter_env[@]}" bash "$adapter" || adapter_rc=$?
  metric_end="$(date +%s 2>/dev/null)" || metric_end=""

  metric_status="ok"
  if [[ "$adapter_rc" -ne 0 ]]; then
    metric_status="fail"
    [[ "$adapter_rc" -eq 124 ]] && metric_status="timeout"
  fi
  # 일반 실패(시간 초과 124·신호 종료 128+n 이 아님)만 원인을 분류한다. 분류는 여기서 한 번만 하고
  # 그 출력을 관측(모델 거부 판정)과 아래 일반 실패 분기가 함께 쓴다. 시간 초과·신호 종료는 `-` (spec D8).
  cause_out=""
  obs_cause="-"
  fail_log=""
  fail_status=""
  if [[ "$adapter_rc" -ne 0 && "$adapter_rc" -ne 124 && "$adapter_rc" -le 128 ]]; then
    fail_log="${session_dir}/.${tool}_output.log"
    fail_status="${session_dir}/.review_wait_status"
    if [[ "$STALE_UNCLEARED" -eq 1 ]]; then
      fail_log=""
      fail_status=""
    fi
    cause_out="$(classify_adapter_failure_cause "$fail_log" "$tool")"
    obs_cause="$cause_out"
  fi
  # 실제 값 관측 (spec D8): 표시·계측 전용이며 턴의 종료 코드·상태를 바꾸지 않는다.
  # 사전 정리에 실패했으면 남은 로그가 이번 실행의 것인지 알 수 없으므로 세션 대신 `-` 를 넘긴다.
  obs_dir="$session_dir"
  [[ "$STALE_UNCLEARED" -eq 1 ]] && obs_dir="-"
  obs_out="$(observe_actual "$tool" "$obs_dir" "$obs_cause" 2>/dev/null)" || obs_out=""
  [[ "$obs_out" == *$'\t'* ]] || obs_out=$'unknown\tunknown'
  actual_model="${obs_out%%$'\t'*}"
  actual_effort="${obs_out#*$'\t'}"
  metric_tokens="$(observe_turn_tokens "$tool" "$obs_dir" 2>/dev/null)" || metric_tokens="-"
  metric_wall="unavailable"
  if [[ "$metric_start" =~ ^[0-9]+$ && "$metric_end" =~ ^[0-9]+$ ]]; then
    metric_wall="$(( metric_end - metric_start ))s"
    # 선택·결과 열 (spec D10): 성공한 턴은 그 턴의 verdict·남은 이의·메모·금지 범주 응답 수, 실패한 턴은 fail.
    if [[ "$adapter_rc" -eq 0 ]]; then
      compute_turn_outcome
    else
      OUT_VERDICT="fail"; OUT_BLOCKING="-"; OUT_MEMO="-"; OUT_BANNED="-"
    fi
    append_turn_metric "$NEXT_TURN_NUMBER" "$REVIEW_TYPE" "$tool" "$metric_effort" \
      "$metric_prompt_bytes" "$metric_target_bytes" "$metric_start" "$metric_end" "$metric_status" "$actual_model" "$metric_tokens" \
      "$AUTHOR_TOOL" "$MODEL_BASIS" "$EFFORT_BASIS" "$SEL_TIER" "${SEL_LINES:--}" "${SEL_FILES:--}" "${SEL_CONTENT:--}" "$TARGET_SIG" \
      "$OUT_VERDICT" "$OUT_BLOCKING" "$OUT_MEMO" "$OUT_BANNED" || true
    if [[ "$METRIC_WRITE_OK" -ne 1 ]]; then
      echo "⚠️  turn metric 기록 실패 — 이 턴은 turn_metrics.tsv 에 남지 않습니다 (턴 진행에는 영향 없음)" >&2
    fi
  else
    echo "⚠️  turn metric 시간 원천 실패 — 이 턴은 계측되지 않습니다 (턴 진행에는 영향 없음)" >&2
  fi
  # 가시성(spec §4.4): 모든 경로에서 stderr 한 줄 — validate 실패로 부모가 죽는 경로도 표시가 남는다.
  echo "turn time: ${metric_wall} (status: ${metric_status}) / 실제 모델: ${actual_model} / 실제 effort: ${actual_effort}" >&2

  if [[ "$adapter_rc" -eq 0 ]]; then
    # 독립 리뷰어(RUN_SELF=0)의 턴은 자기 리뷰가 아니므로 넣지 않는다. 판정은 리뷰어가 쓴 본문으로 이미 끝났다(compute_turn_outcome).
    if [[ "$RUN_SELF" -eq 1 && "$self_review_warning" == "true" && -f "$EXPECTED_TURN_FILE" ]]; then
      insert_self_review_notice "$EXPECTED_TURN_FILE" "$tool" "$session_dir"
    fi
    succeeded=true
    used_tool="$tool"
    break
  else
    case "$adapter_rc" in
      124)
        # 대기 초과. 어댑터가 이미 사유·세션 상태·재개 방법을 출력했다.
        # **여기서 "오염" 을 단정하지 않는다** — 어댑터가 판별한 사실이 권위다.
        # **"재실행하십시오" 를 덧붙이지 않는다** — 부모는 재개 가능 여부(resumable)를
        # 모른다. 어댑터가 재개 불가로 판정했으면(adapter_codex.sh) 재개 명령을 일부러
        # 침묵했는데, 부모가 그 뒤에 "재실행하십시오" 를 붙이면 그 침묵이 무효화되어
        # 사용자가 확인 없이 재실행해 부분 산출물을 덮어쓸 위험이 생긴다.
        echo "리뷰 턴 대기가 종료되었습니다: ${tool}. 위의 세션 상태 안내를 확인하십시오." >&2
        report_preserved_turn "$EXPECTED_TURN_FILE" "$CHECKPOINT_FILE" "$checkpoint_sum_before" "$SESSION_FILE" "$relative_expected_turn_file"
        exit 124
        ;;
      *)
        # 신호 종료(128+n, POSIX 셸 관례): 129=HUP 130=INT 143=TERM 137=KILL 131=QUIT 등
        # 번호를 열거하지 않고 부등식으로 판정한다 — OOM killer·`timeout -k` 의 SIGKILL(137)
        # 처럼 열거에 없는 신호도 외부 중단이며, 열거식이면 그런 신호가 아래 "오염" 분기로
        # 떨어져 거짓 문장과 함께 코드까지 1 로 뭉개진다. 124(대기 초과)는 128 미만이라
        # 이 판정과 충돌하지 않고, 어댑터 자신의 실패 코드(주로 1)도 안전하다.
        if [[ "$adapter_rc" -gt 128 ]]; then
          # 외부 중단(Ctrl-C, HUP, TERM, KILL 등). 도구 결함이 아니다.
          # **재개 가능을 단정하지 않는다.** 신호는 리뷰 도구가 턴 파일이나 SESSION 을 쓰기
          # 전·도중·직후 어느 때나 도착한다. 아무 파일도 다시 읽지 않은 채 "재실행하면
          # 이어집니다" 를 출력하면 ① 이미 Owner 가 Author 로 넘어간 완성 턴에서는 같은
          # 명령이 즉시 거부되고 ② 부분 산출물이 있으면 안전한 재개가 증명되지 않았는데
          # 사용자가 확인 없이 재실행해 덮어쓴다. 타임아웃 경로에서 걷어낸 거짓 재개
          # 안내가 신호 경로에 그대로 남아 있던 셈이다(final diff review Important 4).
          # 판별 범위는 어댑터의 report_session_state 와 같다 — 턴 파일 부재 + SESSION.md 의
          # Current Owner / Status 두 필드뿐이며, 그 범위를 함께 밝힌다.
          echo "리뷰 턴이 외부에서 중단되었습니다: ${tool} (signal exit ${adapter_rc})." >&2
          echo "    도구 결함이 아닙니다." >&2
          # extract_section 은 awk 기반이라 파일을 열 수 없으면 rc=2 를 낸다. pipefail +
          # errexit 아래에서 가드 없이 대입하면 여기서 부모가 죽어 신호 종료 코드조차
          # 보존하지 못한다 — 흡수하면 빈 문자열이 되어 아래 조건을 자연히 불만족시킨다.
          sig_owner="$( { extract_section "$SESSION_FILE" "Current Owner" 2>/dev/null || true; } | trim_blank_lines )"
          sig_status="$( { extract_section "$SESSION_FILE" "Status" 2>/dev/null || true; } | trim_blank_lines )"
          # **cleanup 완료를 보장하는 신호에서만** 조건부 재실행 안내를 허용한다.
          # 어댑터가 cleanup(= codex process group 종료)을 보장하는 것은 명시적으로 트랩한
          # HUP(129)·INT(130)·TERM(143) 뿐이다. SIGKILL(137)·SIGQUIT(131) 등은 트랩 불가이거나
          # 트랩되지 않으므로, **어댑터만 죽고 별도 process group 의 codex 와 자손은 계속
          # 실행·수정할 수 있다.** 그 상태에서도 "턴 파일 부재 + Owner=Reviewer/awaiting-reviewer"
          # 는 그대로 참이므로, 세션 상태만 보고 재실행을 권하면 두 agent 가 같은 세션과
          # 워크스페이스를 동시에 건드린다.
          case "$adapter_rc" in
            129|130|143) sig_cleanup_guaranteed=1 ;;
            *)           sig_cleanup_guaranteed=0 ;;
          esac
          # 부모가 대기 상한 안에 어댑터를 정리하지 못해 KILL 했다면 어댑터 cleanup 보장이 깨졌다.
          # 신호 번호가 보장 범위 안(143 등)이어도 이 사유는 따로 말한다 — 「이 신호는 보장하지
          # 못한다」 는 문장은 신호 번호가 실제로 범위 밖일 때만 쓴다(143 에서 자기모순이 된다).
          if [[ "$rr_grace_expired" -eq 1 ]]; then
            sig_cleanup_guaranteed=0
            echo "    (어댑터가 대기 상한 안에 종료하지 않아 부모가 어댑터만 강제 종료했습니다.)" >&2
          fi
          if [[ "$sig_cleanup_guaranteed" -eq 1 && ! -f "$EXPECTED_TURN_FILE" \
                && "$sig_owner" == "Reviewer" && "$sig_status" == "awaiting-reviewer" ]]; then
            echo "    세션 상태: 턴 파일이 생성되지 않았고 SESSION.md 의 Current Owner=Reviewer / Status=awaiting-reviewer 가" >&2
            echo "               보존되어 있습니다 → 같은 명령으로 재실행하면 그대로 이어집니다." >&2
          elif [[ "$sig_cleanup_guaranteed" -ne 1 ]]; then
            if [[ "$rr_grace_expired" -eq 1 ]]; then
              echo "    잔존 프로세스 경고: 어댑터의 정리가 대기 상한 안에 끝나지 않아 정리 완료를 확인하지 못했습니다(exit ${adapter_rc})." >&2
            else
              echo "    잔존 프로세스 경고: 이 신호(exit ${adapter_rc})는 어댑터가 cleanup 을 보장하지 못하는 신호입니다" >&2
              echo "               (보장 범위는 HUP=129 / INT=130 / TERM=143 뿐이며 SIGKILL 은 트랩할 수 없습니다)." >&2
            fi
            echo "               어댑터만 죽고 **별도 process group 의 리뷰 도구와 그 자손이 계속 실행·수정 중일 수 있습니다.**" >&2
            echo "               세션 상태(턴 파일: $( [[ -f "$EXPECTED_TURN_FILE" ]] && echo 존재 || echo 부재 ), Current Owner='${sig_owner}', Status='${sig_status}')만으로는" >&2
            echo "               재개 안전성을 말할 수 없습니다 — **프로세스가 모두 종료된 것을 확인하기 전에 재실행하지 마십시오.**" >&2
            echo "               확인 없이 재실행하면 두 agent 가 같은 세션·워크스페이스를 동시에 건드립니다." >&2
          else
            echo "    세션 상태: 재개 가능 조건을 만족하지 않습니다 (턴 파일: $( [[ -f "$EXPECTED_TURN_FILE" ]] && echo 존재 || echo 부재 ), Current Owner='${sig_owner}', Status='${sig_status}')." >&2
            echo "               세션을 직접 확인한 뒤 이어가십시오 — 확인 없이 재실행하면 거부되거나 부분 산출물을 덮어쓸 수 있습니다." >&2
          fi
          echo "    (부모가 확인한 것은 이 두 필드와 턴 파일뿐입니다. CHECKPOINT.md 등 다른 파일은 검사하지 않았습니다.)" >&2
          report_preserved_turn "$EXPECTED_TURN_FILE" "$CHECKPOINT_FILE" "$checkpoint_sum_before" "$SESSION_FILE" "$relative_expected_turn_file"
          exit "$adapter_rc"
        fi
        # 일반 실패 진단: 원인(로그)과 세션 안전성(상태 파일 + 세션 상태)을 독립 판정한다 (spec §2).
        # 의존: writer 종료 확인은 어댑터가 .review_wait_status 에 남기는 `writer_group: verified` 줄에만 의존한다.
        # 발행 자체는 종료 증명이 아니다(pgid·ps 조회 실패 시 `unverified` 로 발행) — 줄이 없거나 unverified 면 (나).
        # cause_out·fail_status 는 종료 줄 앞에서 한 번 구했다(STALE_UNCLEARED=1 이면 빈 경로로 분류).
        cause_kind="${cause_out%% *}"
        cause_keys="${cause_out#* }"
        safety_out="$(assess_session_safety "$SESSION_FILE" "$EXPECTED_TURN_FILE" "$fail_status")"
        safety_verdict="$(printf '%s\n' "$safety_out" | sed -n '1p')"
        safety_obs="$(printf '%s\n' "$safety_out" | sed -n '2p')"

        echo "어댑터 실행 실패: ${tool}." >&2
        cause_labels=""
        cause_hints=()
        IFS=',' read -r -a cause_arr <<< "$cause_keys"
        for ck in "${cause_arr[@]+"${cause_arr[@]}"}"; do
          case "$ck" in
            effort)    cause_labels="${cause_labels:+$cause_labels, }effort 거부" ;;
            capacity)  cause_labels="${cause_labels:+$cause_labels, }모델 용량 부족"
                       cause_hints+=("모델 용량 부족은 일시적입니다. 잠시 뒤 같은 명령을 재시도하십시오. 설정을 바꾸지 마십시오.") ;;
            ratelimit) cause_labels="${cause_labels:+$cause_labels, }rate limit"
                       cause_hints+=("rate limit 입니다. 잠시 뒤 재시도하십시오.") ;;
            auth)      cause_labels="${cause_labels:+$cause_labels, }인증 실패"
                       cause_hints+=("도구 로그인 상태와 API 키를 확인하십시오 (로그인 후 재실행).") ;;
            model)     cause_labels="${cause_labels:+$cause_labels, }모델 없음" ;;
            spendcap)  cause_labels="${cause_labels:+$cause_labels, }지출 한도·크레딧 소진"
                       cause_hints+=("지출 상한 도달 또는 크레딧 소진입니다. 시간이 지나도 풀리지 않습니다. 워크스페이스 소유자(관리자)가 상한을 올리거나 크레딧을 채운 뒤, 아래 「세션」 안내에 따라 재개하십시오.") ;;
            usagelimit) cause_labels="${cause_labels:+$cause_labels, }사용량 한도"
                       cause_hints+=("요금제 사용량 한도입니다. 바로 재시도해도 풀리지 않습니다. 한도가 재설정된 뒤(오류 문구에 시각이 있으면 그 시각) 아래 「세션」 안내에 따라 재개하십시오.") ;;
          esac
        done
        case "$cause_kind" in
          confirmed)  echo "원인(로그 끝 오류 줄 기준): ${cause_labels}" >&2 ;;
          candidates) echo "원인 후보: ${cause_labels}" >&2 ;;
          *)          echo "원인 불명 (로그 끝 확인: $( [[ -n "$fail_log" && -f "$fail_log" ]] && printf '%s' "$fail_log" || printf '없음' ))" >&2 ;;
        esac
        for hint in "${cause_hints[@]+"${cause_hints[@]}"}"; do
          echo "    처방: ${hint}" >&2
        done
        # 모델·effort 복구 안내 (spec D10): 위에서 구한 분류 출력을 그대로 넘긴다.
        print_selection_recovery "$tool" "$cause_out"
        # 독립 후보의 실행 실패는 이 대상 서명에서 그 후보를 뺀 기록으로 남긴다(spec D6). 다음 후보가 있고 세션이 깨끗하면(가) 그 후보로 넘긴다.
        if [[ "$RUN_SELF" -eq 0 ]]; then
          review_note_skip "$tool" exec-fail "실행 실패 (${cause_labels:-원인 불명})"
          if [[ "$safety_verdict" == "ok" && $((ri + 1)) -lt ${#RUN_ORDER[@]} ]]; then
            echo "세션: (가) 재실행 가능 — 이 후보는 이 대상에서 건너뛰고 다음 후보 ${RUN_ORDER[$((ri + 1))]} 로 넘어갑니다." >&2
            continue
          fi
        fi
        case "$safety_verdict" in
          ok)      echo "세션: (가) 재실행 가능 — 같은 명령으로 재실행하면 이어집니다." >&2 ;;
          anomaly) echo "세션: (다) 세션 상태 이상 — 아래 관측 사실을 근거로 세션을 직접 확인하십시오." >&2 ;;
          *)       echo "세션: (나) 수동 확인 필요 — 잔존 프로세스를 확인하기 전에 재실행하지 마십시오." >&2 ;;
        esac
        echo "    관측: ${safety_obs}" >&2
        report_preserved_turn "$EXPECTED_TURN_FILE" "$CHECKPOINT_FILE" "$checkpoint_sum_before" "$SESSION_FILE" "$relative_expected_turn_file"
        exit 1
        ;;
    esac
  fi
done

if [[ "$succeeded" != "true" ]]; then
  echo "모든 리뷰 도구가 실패했습니다: $PRIORITY" >&2
  exit 1
fi

# --- 출력 검증 ---
updated_status="$(validate_turn_output "$SESSION_FILE" "$EXPECTED_TURN_FILE" "$NEXT_TURN_INDEX" "$turn_limit" "$used_tool")"
report_nested_git "$session_dir" "$relative_session_dir"

# --- 실행 기록 (reviewer_runs.tsv) — Tool History 보다 먼저, 쓰기 실패면 턴을 실패로 끝냅니다 ---
# 자기 리뷰 = 리뷰어의 모델 계열이 작업 AI 와 같음 (독립 후보가 없어 RUN_SELF 로 돈 턴).
if [[ "$RUN_SELF" -eq 1 ]]; then
  mode="self-review"
else
  mode="reviewer"
fi
if ! append_reviewer_run "$session_dir" "$NEXT_TURN_NUMBER" "$used_tool" "$mode" "$RUN_HEAD" "$EXPECTED_TURN_FILE" "$TARGET_SIG" "$OUT_VERDICT"; then
  cat >&2 <<EOM
오류: 리뷰어 턴 실행 기록(reviewer_runs.tsv)을 쓰지 못했습니다 — ${relative_session_dir}
    이 턴은 seal 대조에 쓰이지 않습니다. 이대로는 rd review seal 이 이 턴을 실행된 턴으로 인정하지 않습니다.
조치: 쓰기 권한·디스크 공간을 확인한 뒤 같은 턴을 다시 실행하십시오.
    1. 턴 파일을 세션 밖으로 옮깁니다: ${relative_expected_turn_file}
    2. SESSION.md 의 Status 를 awaiting-reviewer, Current Owner 를 Reviewer 로 되돌립니다.
    3. 같은 명령으로 다시 실행합니다: bash rd-workflow/scripts/run_review_turn.sh ${relative_session_dir}
EOM
  exit 1
fi

# --- Tool History 기록 ---
append_tool_history "$SESSION_FILE" "$NEXT_TURN_NUMBER" "$used_tool" "$mode"

# --- 확인 턴 (spec D6): 수렴했지만 같은 대상에서 아직 이의 없음을 내지 않은 후보가 남았으면 Reviewer 로 되돌린다 ---
if [[ "$RUN_SELF" -eq 0 ]]; then review_confirm_step || true; fi

# --- 결과 출력 ---
updated_owner="$(extract_section "$SESSION_FILE" "Current Owner" | trim_blank_lines)"

echo "review turn completed (tool: ${used_tool})"
echo "session: ${relative_session_dir}"
echo "turn: ${relative_expected_turn_file}"
echo "status: ${updated_status}"
echo "owner: ${updated_owner}"
echo "turn time: ${metric_wall}"
echo "effort override: $(compute_effort_status)"
if [[ "$PAR_RAN" -eq 1 ]]; then echo "parallel reviewers: ${PAR_OK_N}/${PAR_SLOT_N}"; fi
[[ -z "$CONFIRM_NOTE" ]] || echo "$CONFIRM_NOTE"

# 리뷰 비용 줄의 「이번 턴」 토큰에 병렬 자리의 토큰을 더한다 (둘 다 숫자일 때만).
if [[ "${metric_tokens:-}" =~ ^[0-9]+$ && "${PAR_TOKENS:-}" =~ ^[0-9]+$ ]]; then
  metric_tokens=$(( metric_tokens + PAR_TOKENS ))
fi

# --- 판정 턴 (review-judge-turn) — 리뷰 비용 줄보다 먼저 돈다. 그래야 그 줄이 이 판정의 시간·토큰을 포함한다 ---
run_judge_step || true

# --- 리뷰 비용·범위 밖 (review-loop-formal-closure) — 표시 전용, fail-open ---
review_cost_line "$session_dir" "${metric_tokens:--}" >&2 2>/dev/null || true
# 이 Reviewer 턴으로 턴 한도에 닿아 사람에게 넘어가면 지적 추세를 보입니다.
if [[ "$updated_status" == "awaiting-user" && "$NEXT_TURN_INDEX" -ge "$turn_limit" ]]; then
  print_finding_trend "$session_dir" || true
fi
# 종결(남은 후보 없는 awaiting-user 수렴, closed)이면 측정 기록을 한 파일로 모읍니다 (spec D10) — 실패는 경고만.
# 기록 한 장으로 리뷰하는 세션(rd light)은 추적 파일을 만들지 않습니다. 턴별 기록은 세션 폴더에 있습니다.
if [[ -z "$REVIEW_REQUEST_RECORD" && ( "$updated_status" == "awaiting-user" || "$updated_status" == "closed" ) ]]; then
  if review_converged_check "$session_dir" 2>/dev/null; then
    write_review_metrics_report || echo "⚠️  리뷰 측정 기록(reports/review-metrics)을 쓰지 못했습니다 (리뷰 진행에는 영향 없음)" >&2
  fi
fi
oos_out="$(session_out_of_scope "$session_dir" 2>/dev/null)" || oos_out=""
if [[ -n "$oos_out" ]]; then
  {
    echo "범위 밖으로 돌린 항목 (이 세션의 Reviewer 턴):"
    printf '%s\n' "$oos_out" | sed 's/^/  /'
  } >&2
fi
_DONE=1
