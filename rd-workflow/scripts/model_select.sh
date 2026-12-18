#!/usr/bin/env bash
# model_select.sh — 단계(리뷰어·무인 세션·작업 세션·subagent·판정 턴)별 모델·effort 를 models.json 하나에서 읽는다.
#
# source 용 함수(접두 ms_)와 CLI 를 함께 둔다. CLI 는 이 파일을 직접 실행할 때만 돈다.
#   (리뷰어 도구는 claude·codex·agy. review.<tool>.rules 로 리뷰 종류·tier·diff 크기·내용별 모델·effort 를 고른다.)
#   bash model_select.sh show [review [<리뷰 종류>] | headless [--model <값>] [--effort <값>] | session | subagent | judge | parallel]
#
# 칸마다 models.json 의 그 칸을 쓰고, 없으면 그 단계의 기본값이다. 예외: 작업 세션의 RD_SESSION_*,
# 무인 세션의 플래그(ralph_drain.sh), 작업 세션 상속(session_launch.sh).
# 값은 stdout, 경고는 stderr 로 낸다. bash 3.2 호환, 외부 의존은 jq 뿐이다.
# 정본: rd-workflow-workspace/specs/changes/2026-12-03-2042-model-select-to-config-change-spec.md

_MS_SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_MS_PROJECT_ROOT="$(cd "${_MS_SELF_DIR}/../.." && pwd)"
_MS_EFFORT_ORDER="low medium high xhigh max ultra"; _MS_CLAUDE_LEVELS="low medium high xhigh max"
MS_ROWS=""; MS_ROWS_PATH=""; _MS_LOADED_PATH=""; _MS_LOADED_ROWS=""

ms_jq_available() { command -v jq >/dev/null 2>&1; }
ms_codex_home() { printf '%s' "${CODEX_HOME:-$HOME/.codex}"; }

# ms_models_path [<루트>] — RD_MODELS_CONFIG(상대 경로는 루트 기준) 또는 <루트>/rd-workflow/config/models.json
ms_models_path() {
  local root="${1:-$_MS_PROJECT_ROOT}" p="${RD_MODELS_CONFIG:-}"
  if [[ -z "$p" ]]; then printf '%s/rd-workflow/config/models.json' "$root"
  elif [[ "$p" == /* ]]; then printf '%s' "$p"
  else printf '%s/%s' "$root" "$p"; fi
}

# ms_classify <claude|codex|agy> <model|effort> <값> → alias|family|pinned|default|step|invalid
ms_classify() {
  local tool="$1" kind="$2" v="${3:-}"
  local re_claude='^(claude|fable)-[a-z0-9]+(-[a-z0-9]+)*$' re_codex='^gpt-[0-9]+(\.[0-9]+)*-[a-z]+$' re_fam='^[a-z]+$' re_agy='^[a-z0-9][a-z0-9._-]*$'
  if [[ "$v" == "default" ]]; then printf 'default'; return 0; fi
  if [[ "$kind" == "effort" ]]; then
    if [[ "$tool" == "agy" ]]; then
      case "$v" in none|low|medium|high|xhigh|max) printf 'step' ;; *) printf 'invalid' ;; esac
    else
      case "$v" in low|medium|high|xhigh|max|ultra) printf 'step' ;; *) printf 'invalid' ;; esac
    fi
    return 0
  fi
  if [[ "$tool" == "agy" ]]; then
    if [[ "$v" =~ $re_agy ]]; then printf 'pinned'; else printf 'invalid'; fi
    return 0
  fi
  if [[ "$tool" == "claude" ]]; then
    case "$v" in opus|sonnet|haiku|fable) printf 'alias'; return 0 ;; esac
    if [[ "$v" =~ $re_claude ]]; then printf 'pinned'; else printf 'invalid'; fi
    return 0
  fi
  if [[ "$v" =~ $re_codex ]]; then printf 'pinned'
  elif [[ "$v" =~ $re_fam ]]; then printf 'family'
  else printf 'invalid'; fi
}

_ms_allowed_text() { # <claude|codex|agy|subagent> <model|effort>
  if [[ "$2" == "effort" && "$1" == "agy" ]]; then printf 'none·low·medium·high·xhigh·max, default'
  elif [[ "$2" == "effort" ]]; then printf 'low·medium·high·xhigh·max·ultra, default'
  elif [[ "$1" == "agy" ]]; then printf '모델 이름(소문자·숫자·.·_·-, 예: gemini-4-neon-high), default'
  elif [[ "$1" == "subagent" ]]; then printf 'opus·sonnet·haiku·fable, default'
  elif [[ "$1" == "claude" ]]; then printf 'opus·sonnet·haiku·fable, claude-<이름>·fable-<이름> 고정 이름, default'
  else printf '계열 이름(소문자, 예: sol), gpt-<버전>-<계열> 고정 이름, default'; fi
}

# ------------------------------------------------------------
# Codex 모델 목록·config.toml
# ------------------------------------------------------------
# ms_codex_resolve_family <계열> → 목록의 visibility=list 이고 gpt-<버전>-<계열> 인 모델 중 버전이 가장 높은 것
# (같은 버전은 priority 가 가장 작은 것). 못 찾으면 경고 후 rc 1.
ms_codex_resolve_family() {
  local fam="$1" cache slug=""
  cache="$(ms_codex_home)/models_cache.json"
  if [[ -f "$cache" ]] && ms_jq_available; then
    slug="$(jq -r --arg fam "$fam" '
      [ .models[]? | select(type == "object" and .visibility == "list")
        | (.slug // "") as $s
        | ($s | strings | capture("^gpt-(?<v>[0-9]+(\\.[0-9]+)*)-(?<f>[a-z]+)$")?) as $c
        | select($c.f == $fam)
        | { s: $s, v: ($c.v | split(".") | map(tonumber)), p: (.priority // 1e9) } ]
      | max_by([.v, -.p]) | .s // empty' "$cache" 2>/dev/null)" || slug=""
  fi
  if [[ -n "$slug" ]]; then printf '%s' "$slug"; return 0; fi
  echo "⚠️  Codex 계열 '${fam}' 을 모델 목록(${cache})에서 찾지 못해 모델을 지정하지 않고 실행합니다 ($(ms_codex_home)/config.toml 의 모델을 씁니다)." >&2
  return 1
}

# ms_codex_config_model → <Codex 홈>/config.toml 의 첫 `[` 절 앞 `model = "…"`/`'…'` 값(한 줄 문자열만)
ms_codex_config_model() {
  local f
  f="$(ms_codex_home)/config.toml"
  [[ -f "$f" ]] || return 0
  awk -v sq="'" '
    /^[ \t]*\[/ { exit }
    /^[ \t]*model[ \t]*=/ {
      line = $0; sub(/^[ \t]*model[ \t]*=[ \t]*/, "", line); q = substr(line, 1, 1)
      if (q == "\"" || q == sq) { rest = substr(line, 2); i = index(rest, q); if (i > 0) { print substr(rest, 1, i - 1); exit } }
    }' "$f" 2>/dev/null || true
}

# ms_codex_levels <slug> → 그 모델의 지원 effort 단계(고정 순서, 공백 구분) 또는 빈 값
ms_codex_levels() {
  local cache
  cache="$(ms_codex_home)/models_cache.json"
  [[ -n "${1:-}" && -f "$cache" ]] && ms_jq_available || return 0
  jq -r --arg s "$1" --arg order "$_MS_EFFORT_ORDER" '
    (first(.models[]? | select(type == "object" and .slug == $s))
      | [ .supported_reasoning_levels[]? | (if type == "object" then .effort else . end) | strings ]) as $l
    | [ ($order | split(" "))[] as $x | select(any($l[]; . == $x)) | $x ] | join(" ")' "$cache" 2>/dev/null || true
}

# ms_convert_effort <claude|codex> <단계> <지원 단계|빈 값> → 넘길 단계. 지원하지 않으면 바로 아래 단계로 바꾸고 경고.
ms_convert_effort() {
  local tool="$1" v="$2" levels="${3:-}" s below=""
  [[ "$tool" == "claude" ]] && levels="$_MS_CLAUDE_LEVELS"
  if [[ -z "$levels" || " $levels " == *" $v "* ]]; then printf '%s' "$v"; return 0; fi
  for s in $_MS_EFFORT_ORDER; do
    [[ "$s" == "$v" ]] && break
    [[ " $levels " == *" $s "* ]] && below="$s"
  done
  [[ -n "$below" ]] || below="${levels%% *}"
  local who="Codex 모델"; [[ "$tool" == "claude" ]] && who="Claude"
  echo "⚠️  ${who}에서 지원하지 않는 effort '${v}' 를 '${below}' 로 바꿉니다 (지원 단계: ${levels})." >&2
  printf '%s' "$below"
}

# ------------------------------------------------------------
# models.json 읽기 (경로당 jq 한 번, 같은 경로는 다시 읽지 않음). MS_ROWS: <칸>\tok|invalid\t<값> / ?type\t<리뷰 종류> / !bad\t<절> / !corrupt / !nojq
#   리뷰 규칙: ?rule\t<tool>\t<N>\t<review_type>\t<tier>\t<최소 줄>\t<최소 파일>\t<content>\t<model>\t<effort>(빈 칸은 -) / !rule\t<tool>\t<N>\t<사유>
#   문서 패턴: ?docpat\t<패턴> / !docpat\t<값>
#   판정 칸(judge): judge.enabled\tok\ttrue|false / ?jc\t<tool>\t<model>\t<effort>(후보 하나, 빈 칸은 -) / ?jc-empty(빈 배열)
#   병렬 첫 리뷰 칸(parallel_review): parallel.enabled·parallel.max·parallel.login_wait\tok|invalid\t<값> /
#     ?pc\t<tool>\t<model>\t<effort>(후보 하나, 빈 칸은 -) / ?pc-empty / ?prank\t<계열>\t<조각>(순서대로) / !prank\t<계열>
# ------------------------------------------------------------
ms_load() {
  local path="$1" out rc=0
  MS_ROWS_PATH="$path"; MS_ROWS=""
  if [[ "${_MS_LOADED_PATH-}" == "$path" ]]; then MS_ROWS="$_MS_LOADED_ROWS"; return 0; fi
  _MS_LOADED_PATH="$path"; _MS_LOADED_ROWS=""
  if ! ms_jq_available; then MS_ROWS="!nojq"; _MS_LOADED_ROWS="$MS_ROWS"; return 0; fi
  [[ -e "$path" ]] || return 0
  out="$(jq -rs '
    def leaf($n; $v): if $v == null then empty
      elif ($v | type) == "string" and $v != "" then [$n, "ok", $v]
      else [$n, "invalid", ($v | if type == "string" then . else tojson end)] end;
    def sec($n; $v; f): if $v == null then empty elif ($v | type) != "object" then ["!bad", $n] else ($v | f) end;
    def claude2($s): sec("\($s).claude"; .claude; leaf("\($s).claude.model"; .model), leaf("\($s).claude.effort"; .effort));
    def rule_problems: . as $r
      | if ($r | type) != "object" then ["객체가 아님"] else
        (if ($r | has("when")) then $r.when else {} end) as $w
        | [ ( (($r | keys) - ["when","model","effort"]) | select(length > 0) | "모르는 키 " + join(",") ),
            ( if ($w | type) != "object" then "when 이 객체가 아님" else
                ( (($w | keys) - ["review_type","tier","min_changed_lines","min_changed_files","content"]) | select(length > 0) | "when 의 모르는 키 " + join(",") ),
                ( $w.review_type | select(. != null and ([.] | inside(["spec-plan-review","diff-review"]) | not)) | "when.review_type 값 오류 " + tojson ),
                ( $w.tier | select(. != null and ([.] | inside(["standard","full"]) | not)) | "when.tier 값 오류 " + tojson ),
                ( $w.content | select(. != null and ([.] | inside(["docs-only","code"]) | not)) | "when.content 값 오류 " + tojson ),
                ( ("min_changed_lines","min_changed_files") as $k | $w[$k] | select(. != null and (type != "number" or . < 0 or . != floor)) | "when.\($k) 값 오류 " + tojson )
              end ),
            ( ("model","effort") as $k | $r[$k] | select(. != null and (type != "string" or . == "")) | "\($k) 값 오류 " + tojson ),
            ( select(($r.model == null) and ($r.effort == null)) | "model·effort 둘 다 없음" ) ]
      end;
    def rules($t): if .rules == null then empty
      elif (.rules | type) != "array" then ["!bad", "review.\($t).rules"]
      else .rules | to_entries[] | .key as $i | .value as $r
        | ($r | rule_problems) as $p
        | if ($p | length) > 0 then ["!rule", $t, ($i | tostring), ($p | join("; "))]
          else (if ($r | has("when")) then $r.when else {} end) as $w
            | ["?rule", $t, ($i | tostring), ($w.review_type // "-"), ($w.tier // "-"),
               ($w.min_changed_lines | if . == null then "-" else tostring end),
               ($w.min_changed_files | if . == null then "-" else tostring end),
               ($w.content // "-"), ($r.model // "-"), ($r.effort // "-")]
          end
      end;
    def jcell: if . == null then "-" elif type == "string" and . != "" then . else tojson end;
    if length != 1 or (.[0] | type) != "object" then ["!corrupt"]
    else .[0] | (
      sec("review"; .review;
        sec("review.codex"; .codex;
          leaf("review.codex.model"; .model), leaf("review.codex.effort"; .effort),
          leaf("review.codex.small_task_effort"; .small_task_effort), rules("codex"),
          sec("review.codex.review_types"; .review_types;
            to_entries[] | .key as $k | ["?type", $k],
              sec("review.codex.review_types.\($k)"; .value; leaf("review.codex.review_types.\($k).effort"; .effort)))),
        sec("review.claude"; .claude; leaf("review.claude.model"; .model), leaf("review.claude.effort"; .effort), rules("claude")),
        sec("review.agy"; .agy; leaf("review.agy.model"; .model), leaf("review.agy.effort"; .effort), rules("agy"))),
      sec("review_content"; .review_content;
        if .docs_patterns == null then empty
        elif (.docs_patterns | type) != "array" then ["!bad", "review_content.docs_patterns"]
        else .docs_patterns[] | if type == "string" and . != "" then ["?docpat", .] else ["!docpat", tojson] end end),
      (("headless", "subagent") as $s | sec($s; .[$s]; claude2($s))),
      sec("session"; .session; claude2("session"), leaf("session.agent"; .agent),
        sec("session.codex"; .codex; leaf("session.codex.model"; .model), leaf("session.codex.effort"; .effort))),
      ( .judge as $j
        | if $j == null then empty
          elif ($j | type) != "object" then ["!bad", "judge"]
          else
            ( if $j.enabled == null then empty
              elif ($j.enabled | type) == "boolean" then ["judge.enabled", "ok", ($j.enabled | tostring)]
              else ["judge.enabled", "invalid", ($j.enabled | tojson)] end ),
            ( if $j.candidates == null then empty
              elif ($j.candidates | type) != "array" then ["!bad", "judge.candidates"]
              elif ($j.candidates | length) == 0 then ["?jc-empty"]
              else $j.candidates[]
                | if type != "object" then ["?jc", "!", "!", "!"]
                  else ["?jc", (.tool | jcell), (.model | jcell), (.effort | jcell)] end
              end )
          end ),
      ( .parallel_review as $p
        | if $p == null then empty
          elif ($p | type) != "object" then ["!bad", "parallel_review"]
          else
            ( if $p.enabled == null then empty
              elif ($p.enabled | type) == "boolean" then ["parallel.enabled", "ok", ($p.enabled | tostring)]
              else ["parallel.enabled", "invalid", ($p.enabled | tojson)] end ),
            ( if $p.max_reviewers == null then empty
              elif ($p.max_reviewers == 2 or $p.max_reviewers == 3) then ["parallel.max", "ok", ($p.max_reviewers | tostring)]
              else ["parallel.max", "invalid", ($p.max_reviewers | tojson)] end ),
            ( $p.login_wait_seconds as $w
              | if $w == null then empty
                elif ($w | type) == "number" and $w >= 0 and $w <= 600 and $w == ($w | floor) then ["parallel.login_wait", "ok", ($w | tostring)]
                else ["parallel.login_wait", "invalid", ($w | tojson)] end ),
            ( if $p.reviewers == null then empty
              elif ($p.reviewers | type) != "array" then ["!bad", "parallel_review.reviewers"]
              elif ($p.reviewers | length) == 0 then ["?pc-empty"]
              else $p.reviewers[]
                | if type != "object" then ["?pc", "!", "!", "!"]
                  else ["?pc", (.tool | jcell), (.model | jcell), (.effort | jcell)] end
              end ),
            ( if $p.model_rank == null then empty
              elif ($p.model_rank | type) != "object" then ["!bad", "parallel_review.model_rank"]
              else $p.model_rank | to_entries[] | .key as $f | .value as $v
                | if ($v | type) == "array" and ($v | all(type == "string" and . != "")) then ($v[] | ["?prank", $f, .])
                  else ["!prank", $f] end
              end )
          end ) )
    end | @tsv' "$path" 2>/dev/null)" || rc=$?
  [[ $rc -eq 0 ]] || out="!corrupt"
  MS_ROWS="$out"; _MS_LOADED_ROWS="$out"
}

# _ms_get <칸> → _MS_ST(ok|invalid|빈 값)·_MS_V
_ms_get() {
  local row
  row="$(printf '%s\n' "$MS_ROWS" | awk -F'\t' -v k="$1" '$1==k{print $2 "\t" $3; exit}')"
  _MS_ST="${row%%$'\t'*}"; _MS_V="${row#*$'\t'}"
  [[ -n "$row" ]] || { _MS_ST=""; _MS_V=""; }
}

# _ms_section_warn <단계 절> [<jq 없음 꼬리>] — 그 절의 파일 문제를 한 번 경고한다.
#   rc 1: 자기 절을 읽을 수 없음(손상·jq 없음·자기 절이나 상위 절이 비객체). 하위 절만 비객체면 경고하고 rc 0.
_ms_section_warn() {
  local pre="$1" tail="${2:-모델·effort 는 CLI 기본값으로 둡니다.}" line rest rc=0
  case "$MS_ROWS" in
    "!nojq") echo "⚠️  jq 가 없어 ${MS_ROWS_PATH} 를 읽지 못했습니다 — jq 를 설치하십시오(brew install jq). ${tail}" >&2; return 1 ;;
    "!corrupt") echo "⚠️  ${MS_ROWS_PATH} 를 읽지 못했습니다(최상위가 JSON 객체 하나가 아님) — 이 파일의 칸을 비어 있는 것으로 봅니다." >&2; return 1 ;;
  esac
  while IFS=$'\t' read -r line rest; do
    [[ "$line" == "!bad" ]] || continue
    if [[ "$rest" == "$pre" || "$pre" == "$rest".* ]]; then
      rc=1
      echo "⚠️  ${MS_ROWS_PATH} 의 ${rest} 이 객체가 아닙니다 — 그 아래 칸을 읽지 못해 CLI 기본값으로 둡니다." >&2
    elif [[ "$rest" == "$pre".* ]]; then
      echo "⚠️  ${MS_ROWS_PATH} 의 ${rest} 이 객체가 아닙니다 — 그 아래 칸을 비어 있는 것으로 봅니다." >&2
    fi
  done <<<"$MS_ROWS"
  return "$rc"
}

# ------------------------------------------------------------
# 옛 키 (읽지 않고 옮기라고만 알린다)
# ------------------------------------------------------------
# review-tools.json 의 옛 모델·effort 키 → `legacy\t<옛 키>\t<새 칸>` 행. run_review_turn.sh 의 jq 에도 쓴다.
MS_JQ_LEGACY_REVIEW='
  ( [ ["tools.claude.model", .tools.claude.model?, "review.claude.model"],
      ["tools.codex.reasoning_effort", .tools.codex.reasoning_effort?, "review.codex.effort"],
      ["tools.codex.small_task_reasoning_effort", .tools.codex.small_task_reasoning_effort?, "review.codex.small_task_effort"] ][]
    | select(.[1] != null) | ["legacy", .[0], .[2]] | @tsv ),
  ( (.overrides // {}) | objects | to_entries[]
    | select((.value | type) == "object" and (.value.tools.codex.reasoning_effort? != null))
    | ["legacy", "overrides.\(.key).tools.codex.reasoning_effort", "review.codex.review_types.\(.key).effort"] | @tsv )'

_ms_legacy_say() { # <옛 파일> <옛 키> <새 칸> <models.json 경로>
  echo "⚠️  $1 의 $2 는 읽지 않습니다 — $4 의 $3 으로 옮기십시오." >&2
}

# ms_legacy_review_rows <review-tools.json> → legacy 행 (show 용. 실행기는 자기 jq 에 MS_JQ_LEGACY_REVIEW 를 싣는다)
ms_legacy_review_rows() {
  [[ -f "$1" ]] && ms_jq_available || return 0
  jq -r "$MS_JQ_LEGACY_REVIEW" "$1" 2>/dev/null || true
}

# ms_legacy_model_strategy <루트> <session_model|subagent> <models.json 경로> — 값이 있으면 경고
ms_legacy_model_strategy() {
  local f="${1}/rd-workflow/config/model-strategy.json" new
  [[ -f "$f" ]] && ms_jq_available || return 0
  jq -e -s --arg k "$2" 'length == 1 and (.[0] | type) == "object" and .[0][$k] != null' "$f" >/dev/null 2>&1 || return 0
  if [[ "$2" == "subagent" ]]; then new="subagent.claude.model"; else new="session.claude.model"; fi
  _ms_legacy_say "$f" "$2" "$new" "$3"
}

# ------------------------------------------------------------
# Claude 칸 하나 (무인·작업 세션·subagent 공용)
# _ms_claude_col <절> <model|effort> <덮어쓴 값|빈 값> <덮어쓴 출처> [<모델 판정 도구: claude|subagent>]
#   → _MS_C_STATE(unset|default|value|invalid)·_MS_C_RAW·_MS_C_ARG·_MS_C_SRC(출처 이름, unset 이면 빈 값)
#   덮어쓴 값이 잘못되면 _MS_C_STATE=invalid 와 _MS_C_OVR_BAD=1 (경고는 호출자가 낸다).
# ------------------------------------------------------------
_ms_claude_col() {
  local sec="$1" kind="$2" ovr="$3" ovr_src="$4" who="${5:-claude}" cls
  _MS_C_STATE="unset"; _MS_C_RAW=""; _MS_C_ARG=""; _MS_C_SRC=""; _MS_C_OVR_BAD=0
  if [[ -n "$ovr" ]]; then
    _MS_C_RAW="$ovr"; _MS_C_SRC="$ovr_src"; cls="$(ms_classify claude "$kind" "$ovr")"
    if [[ "$cls" == "invalid" ]]; then _MS_C_STATE="invalid"; _MS_C_OVR_BAD=1; return 0; fi
  elif [[ "${_MS_UNREADABLE:-0}" == 1 ]]; then
    _MS_C_STATE="invalid"; _MS_C_SRC="models.json ${sec}.claude.${kind}"; return 0
  else
    _ms_get "${sec}.claude.${kind}"
    [[ -n "$_MS_ST" ]] || return 0
    _MS_C_RAW="$_MS_V"; _MS_C_SRC="models.json ${sec}.claude.${kind}"
    cls="invalid"; [[ "$_MS_ST" == "ok" ]] && cls="$(ms_classify claude "$kind" "$_MS_V")"
    if [[ "$who" == "subagent" && "$kind" == "model" && "$cls" == "pinned" ]]; then
      echo "⚠️  ${MS_ROWS_PATH} 의 subagent.claude.model 의 '${_MS_V}' 은 고정 이름입니다 — Agent 도구는 별칭(opus·sonnet·haiku·fable)만 받습니다. sonnet 을 씁니다." >&2
      _MS_C_STATE="invalid"; return 0
    fi
    if [[ "$cls" == "invalid" ]]; then
      echo "⚠️  ${MS_ROWS_PATH} 의 ${sec}.claude.${kind} 값이 올바르지 않습니다: ${_MS_V} — 허용: $(_ms_allowed_text "$who" "$kind"). 이 칸을 비어 있는 것으로 봅니다." >&2
      _MS_C_STATE="invalid"; return 0
    fi
  fi
  if [[ "$cls" == "default" ]]; then _MS_C_STATE="default"; return 0; fi
  _MS_C_STATE="value"
  if [[ "$kind" == "model" ]]; then _MS_C_ARG="$_MS_C_RAW"; else _MS_C_ARG="$(ms_convert_effort claude "$_MS_C_RAW" "")"; fi
}

# ------------------------------------------------------------
# 리뷰어 — 규칙·모델·effort 선택 (함수 설명은 ms_resolve_review 위)
# ------------------------------------------------------------
_ms_review_pick() { # <칸> <도구> <kind> → 유효하면 rc 0 과 _MS_V. 잘못된 값은 경고 후 rc 1.
  _ms_get "$1"
  [[ -n "$_MS_ST" ]] || return 1
  if [[ "$_MS_ST" == "ok" && "$(ms_classify "$2" "$3" "$_MS_V")" != "invalid" ]]; then return 0; fi
  echo "⚠️  ${MS_ROWS_PATH} 의 $1 값이 올바르지 않습니다: ${_MS_V} — 허용: $(_ms_allowed_text "$2" "$3"). 이 칸을 비어 있는 것으로 봅니다." >&2
  return 1
}

# _ms_rule_match <규칙 review_type> <tier> <최소 줄> <최소 파일> <content> <입력 review_type> <입력 tier> <줄> <파일> <입력 content> → 모두 맞으면 rc 0
#   규칙의 "-" 는 조건 없음. 줄·파일·content 조건은 diff-review 입력에서만 맞는다(spec-plan-review 에서는 맞지 않음).
_ms_rule_match() {
  [[ "$1" == "-" || "$1" == "$6" ]] || return 1
  [[ "$2" == "-" || "$2" == "$7" ]] || return 1
  if [[ "$3" != "-" ]]; then
    [[ "$6" == "diff-review" && "$8" =~ ^[0-9]+$ && "$3" =~ ^[0-9]+$ ]] || return 1
    (( 10#$8 >= 10#$3 )) || return 1
  fi
  if [[ "$4" != "-" ]]; then
    [[ "$6" == "diff-review" && "$9" =~ ^[0-9]+$ && "$4" =~ ^[0-9]+$ ]] || return 1
    (( 10#$9 >= 10#$4 )) || return 1
  fi
  [[ "$5" == "-" ]] || { [[ "$6" == "diff-review" && "$5" == "${10}" ]] || return 1; }
  return 0
}

_ms_rule_summary() { # 규칙의 조건 칸 5개 → 한 줄 요약
  local out=""
  [[ "$1" == "-" ]] || out+="review_type=$1, "
  [[ "$2" == "-" ]] || out+="tier=$2, "
  [[ "$3" == "-" ]] || out+="changed_lines>=$3, "
  [[ "$4" == "-" ]] || out+="changed_files>=$4, "
  [[ "$5" == "-" ]] || out+="content=$5, "
  if [[ -z "$out" ]]; then printf '조건 없음'; else printf '%s' "${out%, }"; fi
}

# _ms_rules_pick <tool> <review_type> <tier> <줄> <파일> <content>
#   review.<tool>.rules 를 배열 순서로 훑어 모델·effort 칸을 따로 정한다(그 칸을 정한 처음 맞는 규칙이 이김).
#   → _MS_RP_{M,E}_{IDX,VAL,SUM} (못 정했으면 IDX 가 빈 값). 잘못된 규칙은 경고하고 건너뛴다.
_ms_rules_pick() {
  local tool="$1" a b idx c1 c2 c3 c4 c5 m e bad sum
  _MS_RP_M_IDX=""; _MS_RP_M_VAL=""; _MS_RP_M_SUM=""; _MS_RP_E_IDX=""; _MS_RP_E_VAL=""; _MS_RP_E_SUM=""
  while IFS=$'\t' read -r a b idx c1 c2 c3 c4 c5 m e; do
    case "$a" in
      "!rule")
        [[ "$b" == "$tool" ]] && echo "⚠️  ${MS_ROWS_PATH} 의 review.${tool}.rules[${idx}] 규칙을 건너뜁니다: ${c1}" >&2 ;;
      "?rule")
        [[ "$b" == "$tool" ]] || continue
        bad=""
        if [[ "$m" != "-" && "$(ms_classify "$tool" model "$m")" == "invalid" ]]; then bad="model '${m}' (허용: $(_ms_allowed_text "$tool" model))"
        elif [[ "$e" != "-" && "$(ms_classify "$tool" effort "$e")" == "invalid" ]]; then bad="effort '${e}' (허용: $(_ms_allowed_text "$tool" effort))"; fi
        if [[ -n "$bad" ]]; then
          echo "⚠️  ${MS_ROWS_PATH} 의 review.${tool}.rules[${idx}] 규칙을 건너뜁니다: ${bad}" >&2; continue
        fi
        _ms_rule_match "$c1" "$c2" "$c3" "$c4" "$c5" "$2" "$3" "$4" "$5" "$6" || continue
        sum="$(_ms_rule_summary "$c1" "$c2" "$c3" "$c4" "$c5")"
        if [[ "$m" != "-" && -z "$_MS_RP_M_IDX" ]]; then _MS_RP_M_IDX="$idx"; _MS_RP_M_VAL="$m"; _MS_RP_M_SUM="$sum"; fi
        if [[ "$e" != "-" && -z "$_MS_RP_E_IDX" ]]; then _MS_RP_E_IDX="$idx"; _MS_RP_E_VAL="$e"; _MS_RP_E_SUM="$sum"; fi ;;
    esac
  done <<<"$MS_ROWS"
}

_ms_apply_model() { # <tool> <값> <source> <origin> <basis> → MS_MODEL_*
  MS_MODEL_RAW="$2"; MS_MODEL_SOURCE="$3"; MS_MODEL_ORIGIN="$4"; MS_MODEL_BASIS="$5"
  case "$(ms_classify "$1" model "$2")" in
    default) ;;
    family)
      if MS_MODEL_VALUE="$(ms_codex_resolve_family "$2")"; then :; else MS_MODEL_VALUE=""; MS_MODEL_SOURCE="unresolved"; fi ;;
    *) MS_MODEL_VALUE="$2" ;;
  esac
}

# ms_review_content <경로...> → stdout docs-only|code
#   모든 경로가 review_content.docs_patterns(셸 패턴, * 는 / 도 넘음)에 맞으면 docs-only. 패턴이 없거나 경로가 없으면 code.
ms_review_content() {
  local a b pats="" p f all=1
  ms_load "$(ms_models_path)"
  while IFS=$'\t' read -r a b; do
    case "$a" in
      "?docpat") pats+="${b}"$'\n' ;;
      "!docpat") echo "⚠️  ${MS_ROWS_PATH} 의 review_content.docs_patterns 항목 ${b} 은 문자열이 아니라 건너뜁니다." >&2 ;;
      "!bad") case "$b" in review_content*) echo "⚠️  ${MS_ROWS_PATH} 의 ${b} 형식이 올바르지 않아(객체·배열이어야 함) 문서 패턴을 비어 있는 것으로 봅니다." >&2 ;; esac ;;
    esac
  done <<<"$MS_ROWS"
  if [[ -z "$pats" || $# -eq 0 ]]; then printf 'code'; return 0; fi
  for f in "$@"; do
    local hit=0
    while IFS= read -r p; do
      [[ -n "$p" ]] || continue
      case "$f" in $p) hit=1; break ;; esac
    done <<<"$pats"
    [[ "$hit" == 1 ]] || { all=0; break; }
  done
  if [[ "$all" == 1 ]]; then printf 'docs-only'; else printf 'code'; fi
}

# ms_resolve_review <codex|claude|agy> <실행 경로> <리뷰 종류> [<tier> <바뀐 줄> <바뀐 파일> <content>]
#   → MS_MODEL_{VALUE,RAW,SOURCE,ORIGIN,BASIS}·MS_EFFORT_{VALUE,RAW,SOURCE,ORIGIN,BASIS}
#   뒤 네 인자(standard|full, 정수, 정수, docs-only|code)는 호출자가 계산해 넘긴다. 빈 값이면 그 조건을 가진 규칙은 맞지 않는다.
#   고르는 순서(칸마다): review.<tool>.rules 의 처음 맞는 규칙 > 옛 키(small_task_effort·review_types) > 도구 기본 > CLI 기본.
#   SOURCE 는 규칙이 정했으면 rules, 아니면 이전과 같다. ORIGIN 은 file:<경로>#review.<tool>.rules[N].<model|effort>.
#   BASIS: rules[N] (조건 요약) | small_task_effort | review_types | tool-default | cli-default
ms_resolve_review() {
  local tool="$1" exec_path="${2:-unknown}" rt="${3:-}" key stage="" levels target
  MS_MODEL_VALUE=""; MS_MODEL_RAW=""; MS_MODEL_SOURCE="cli-default"; MS_MODEL_ORIGIN="cli-default"; MS_MODEL_BASIS="cli-default"
  MS_EFFORT_VALUE=""; MS_EFFORT_RAW=""; MS_EFFORT_SOURCE="global"; MS_EFFORT_ORIGIN="cli-default"; MS_EFFORT_BASIS="cli-default"
  ms_jq_available || return 0
  ms_load "$(ms_models_path)"
  _ms_section_warn "review.${tool}" || return 0
  _ms_rules_pick "$tool" "$rt" "${4:-}" "${5:-}" "${6:-}" "${7:-}"

  # 모델
  key="review.${tool}.model"
  if [[ -n "$_MS_RP_M_IDX" ]]; then
    _ms_apply_model "$tool" "$_MS_RP_M_VAL" rules "file:${MS_ROWS_PATH}#review.${tool}.rules[${_MS_RP_M_IDX}].model" \
      "rules[${_MS_RP_M_IDX}] (${_MS_RP_M_SUM})"
  elif _ms_review_pick "$key" "$tool" model; then
    _ms_apply_model "$tool" "$_MS_V" models.json "file:${MS_ROWS_PATH}#${key}" "tool-default"
  fi

  # effort — 규칙, 그다음 처음 값 있는 칸. default 는 넘기지 않고 멈춘다.
  if [[ -n "$_MS_RP_E_IDX" ]]; then
    _MS_V="$_MS_RP_E_VAL"; stage="rules"; key="review.${tool}.rules[${_MS_RP_E_IDX}].effort"
    MS_EFFORT_BASIS="rules[${_MS_RP_E_IDX}] (${_MS_RP_E_SUM})"
  else
    local -a keys=() stages=()
    if [[ "$tool" == "codex" ]]; then
      if [[ "$exec_path" == "small-task" ]]; then keys+=("review.codex.small_task_effort"); stages+=("small-task"); fi
      if [[ -n "$rt" ]]; then keys+=("review.codex.review_types.${rt}.effort"); stages+=("review-type"); fi
      keys+=("review.codex.effort"); stages+=("tool-default")
    else
      keys+=("review.${tool}.effort"); stages+=("tool-default")
    fi
    local i
    for ((i = 0; i < ${#keys[@]}; i++)); do
      if _ms_review_pick "${keys[$i]}" "$tool" effort; then key="${keys[$i]}"; stage="${stages[$i]}"; break; fi
    done
    [[ -n "$stage" ]] || return 0
    case "$stage" in
      small-task) MS_EFFORT_BASIS="small_task_effort" ;;
      review-type) MS_EFFORT_BASIS="review_types" ;;
      *) MS_EFFORT_BASIS="tool-default" ;;
    esac
  fi
  MS_EFFORT_RAW="$_MS_V"; MS_EFFORT_SOURCE="$stage"; MS_EFFORT_ORIGIN="file:${MS_ROWS_PATH}#${key}"
  [[ "$_MS_V" == "default" ]] && return 0
  levels=""
  if [[ "$tool" == "codex" ]]; then
    target="${MS_MODEL_VALUE:-$(ms_codex_config_model)}"
    [[ -n "$target" ]] && levels="$(ms_codex_levels "$target")"
  fi
  MS_EFFORT_VALUE="$(ms_convert_effort "$tool" "$MS_EFFORT_RAW" "$levels")"
  return 0
}

# ms_resolve_session_agent [<플래그 값>] [<루트>] — 줄기 실행 AI.
#   우선순위: 플래그 --agent > RD_SESSION_AGENT > models.json session.agent > claude.
#   → MS_SAG_AGENT(claude|codex)·MS_SAG_SRC(flag|env|file|default)·MS_SAG_MODEL_ARG·MS_SAG_EFFORT_ARG
#   (MODEL·EFFORT 는 codex 일 때만 session.codex.{model,effort} 에서. 빈 값이면 넘기지 않음. claude 의 모델·effort 는 ms_resolve_session.)
#   claude·codex 가 아닌 값은 rc 1 (이유는 stderr). 값을 읽을 수 없는 파일은 경고 후 claude.
ms_resolve_session_agent() {
  local flag="${1:-}" root="${2:-$_MS_PROJECT_ROOT}" v="" what="" unread=0 levels="" target mv=""
  MS_SAG_AGENT="claude"; MS_SAG_SRC="default"; MS_SAG_MODEL_ARG=""; MS_SAG_EFFORT_ARG=""
  _MS_ST=""
  if [[ -n "$flag" ]]; then v="$flag"; MS_SAG_SRC="flag"; what="플래그 --agent"
  elif [[ -n "${RD_SESSION_AGENT:-}" ]]; then v="$RD_SESSION_AGENT"; MS_SAG_SRC="env"; what="환경 변수 RD_SESSION_AGENT"; fi
  if [[ -z "$v" || "$v" == "codex" ]]; then
    ms_load "$(ms_models_path "$root")"
    _ms_section_warn session "실행 AI 는 claude, codex 의 모델·effort 는 CLI 기본값으로 둡니다." || unread=1
  fi
  if [[ -z "$v" && "$unread" == 0 ]]; then
    _ms_get session.agent
    if [[ -n "$_MS_ST" ]]; then v="$_MS_V"; MS_SAG_SRC="file"; what="${MS_ROWS_PATH} 의 session.agent"; fi
  fi
  if [[ -n "$v" ]]; then
    if [[ ( "$MS_SAG_SRC" == "file" && "$_MS_ST" != "ok" ) ]] || { [[ "$v" != "claude" && "$v" != "codex" ]]; }; then
      echo "⚠️  ${what} 값이 올바르지 않습니다: ${v} — 허용: claude·codex. gemini 등 다른 실행 AI 는 이번 범위 밖입니다(후속 작업)." >&2
      MS_SAG_SRC="default"; return 1
    fi
    MS_SAG_AGENT="$v"
  fi
  if [[ "$MS_SAG_AGENT" == "codex" && "$unread" == 0 ]]; then
    if _ms_review_pick session.codex.model codex model; then
      case "$(ms_classify codex model "$_MS_V")" in
        default) ;;
        family)  if mv="$(ms_codex_resolve_family "$_MS_V")"; then MS_SAG_MODEL_ARG="$mv"; fi ;;
        *)       MS_SAG_MODEL_ARG="$_MS_V"; mv="$_MS_V" ;;
      esac
    fi
    if _ms_review_pick session.codex.effort codex effort && [[ "$_MS_V" != "default" ]]; then
      target="${MS_SAG_MODEL_ARG:-$(ms_codex_config_model)}"
      [[ -n "$target" ]] && levels="$(ms_codex_levels "$target")"
      MS_SAG_EFFORT_ARG="$(ms_convert_effort codex "$_MS_V" "$levels")"
    fi
  fi
  return 0
}

# ------------------------------------------------------------
# 무인 세션 — ms_resolve_headless [<플래그 모델>] [<플래그 effort>]
#   칸마다 플래그 > models.json headless.claude. 플래그 값이 잘못되면 rc 1.
#   → MS_HL_MODEL_ARG·MS_HL_EFFORT_ARG·MS_HL_LINE
# ------------------------------------------------------------
_ms_hl_cell() {
  case "$_MS_C_STATE" in
    value)   if [[ "$_MS_C_RAW" == "$_MS_C_ARG" ]]; then printf '%s (%s)' "$_MS_C_RAW" "$_MS_C_SRC"
             else printf '%s → %s (%s)' "$_MS_C_RAW" "$_MS_C_ARG" "$_MS_C_SRC"; fi ;;
    default) printf 'CLI 기본값 (default 지정, %s)' "$_MS_C_SRC" ;;
    invalid) printf 'CLI 기본값 (경고 참조, %s)' "$_MS_C_SRC" ;;
    *)       printf 'CLI 기본값 (미설정)' ;;
  esac
}

ms_resolve_headless() {
  local fm="${1:-}" fe="${2:-}" k flag mcell ecell
  MS_HL_MODEL_ARG=""; MS_HL_EFFORT_ARG=""; MS_HL_LINE=""
  for k in model effort; do
    if [[ "$k" == "model" ]]; then flag="$fm"; else flag="$fe"; fi
    if [[ -n "$flag" && "$(ms_classify claude "$k" "$flag")" == "invalid" ]]; then
      echo "⚠️  플래그 --${k} 값이 올바르지 않습니다: ${flag} — 허용: $(_ms_allowed_text claude "$k")." >&2
      return 1
    fi
  done
  ms_load "$(ms_models_path)"
  _MS_UNREADABLE=0
  if [[ -z "$fm" || -z "$fe" ]]; then _ms_section_warn headless.claude || _MS_UNREADABLE=1; fi
  _ms_claude_col headless model "$fm" "플래그 --model"; MS_HL_MODEL_ARG="$_MS_C_ARG"; mcell="$(_ms_hl_cell)"
  _ms_claude_col headless effort "$fe" "플래그 --effort"; MS_HL_EFFORT_ARG="$_MS_C_ARG"; ecell="$(_ms_hl_cell)"
  MS_HL_LINE="무인 세션 모델: ${mcell} · effort: ${ecell}"
  return 0
}

# ------------------------------------------------------------
# 작업 세션 — ms_resolve_session <루트>. 칸마다 RD_SESSION_* > models.json session.claude.
#   → MS_SS_{MODEL,EFFORT}_{STATE,RAW,ARG,SRC} (SRC env|file). 항상 rc 0.
# ------------------------------------------------------------
ms_resolve_session() {
  local root="${1:-$_MS_PROJECT_ROOT}" k up var v
  _MS_UNREADABLE=0
  if [[ -n "${RD_SESSION_MODEL:-}" && -n "${RD_SESSION_EFFORT:-}" ]]; then
    MS_ROWS=""; MS_ROWS_PATH="$(ms_models_path "$root")"   # 두 칸 모두 환경 변수면 파일을 읽지 않는다
  else
    ms_load "$(ms_models_path "$root")"
    _ms_section_warn session.claude || _MS_UNREADABLE=1
  fi
  for k in model effort; do
    if [[ "$k" == "model" ]]; then up=MODEL; else up=EFFORT; fi
    var="RD_SESSION_${up}"; v="${!var:-}"
    _ms_claude_col session "$k" "$v" env
    if [[ "$_MS_C_OVR_BAD" == 1 ]]; then
      echo "⚠️  환경 변수 ${var} 의 세션 ${k} 값이 올바르지 않습니다: ${v} — 허용: $(_ms_allowed_text claude "$k"). 이 칸은 CLI 기본값으로 둡니다." >&2
    fi
    if [[ -n "$_MS_C_SRC" && "$_MS_C_SRC" != env ]]; then _MS_C_SRC=file; fi
    printf -v "MS_SS_${up}_STATE" '%s' "$_MS_C_STATE"
    printf -v "MS_SS_${up}_RAW" '%s' "$_MS_C_RAW"
    printf -v "MS_SS_${up}_ARG" '%s' "$_MS_C_ARG"
    printf -v "MS_SS_${up}_SRC" '%s' "$_MS_C_SRC"
  done
  ms_legacy_model_strategy "$root" session_model "$MS_ROWS_PATH"
  return 0
}

# ------------------------------------------------------------
# subagent — ms_resolve_subagent. 칸이 없거나 쓸 수 없으면 모델 sonnet, effort 미전달.
#   → MS_SA_MODEL_ARG·MS_SA_EFFORT_ARG·MS_SA_PATH·MS_SA_LINE. 항상 rc 0.
# ------------------------------------------------------------
ms_resolve_subagent() {
  local mcell ecell
  _MS_UNREADABLE=0
  ms_load "$(ms_models_path)"; ms_legacy_model_strategy "$_MS_PROJECT_ROOT" subagent "$MS_ROWS_PATH"
  MS_SA_PATH="$MS_ROWS_PATH"; MS_SA_MODEL_ARG=""; MS_SA_EFFORT_ARG=""
  if ! _ms_section_warn subagent.claude "subagent 모델은 sonnet, effort 는 넘기지 않습니다."; then
    MS_SA_MODEL_ARG="sonnet"
    MS_SA_LINE="subagent 모델: sonnet (기본값 — 경고 참조) · effort: 넘기지 않음 (경고 참조)"
    return 0
  fi
  _ms_claude_col subagent model "" "" subagent
  case "$_MS_C_STATE" in
    value)   MS_SA_MODEL_ARG="$_MS_C_ARG"; mcell="${_MS_C_ARG} (models.json subagent.claude.model)" ;;
    default) mcell="넘기지 않음 (default 지정 — Agent 도구 기본값)" ;;
    invalid) MS_SA_MODEL_ARG="sonnet"; mcell="sonnet (기본값 — 경고 참조)" ;;
    *)       MS_SA_MODEL_ARG="sonnet"; mcell="sonnet (기본값)" ;;
  esac
  _ms_claude_col subagent effort "" ""
  case "$_MS_C_STATE" in
    value)
      MS_SA_EFFORT_ARG="$_MS_C_ARG"
      if [[ "$_MS_C_RAW" == "$_MS_C_ARG" ]]; then ecell="${_MS_C_ARG} (models.json subagent.claude.effort)"
      else ecell="${_MS_C_RAW} → ${_MS_C_ARG} (models.json subagent.claude.effort)"; fi ;;
    default) ecell="넘기지 않음 (default 지정 — Agent 도구 기본값)" ;;
    invalid) ecell="넘기지 않음 (경고 참조)" ;;
    *)       ecell="넘기지 않음 (미설정)" ;;
  esac
  MS_SA_LINE="subagent 모델: ${mcell} · effort: ${ecell}"
  return 0
}

# ------------------------------------------------------------
# 판정 턴 — ms_judge_candidates. models.json 의 judge 칸을 읽는다.
#   → MS_JUDGE_ENABLED(1|0)·MS_JUDGE_SOURCE(file:<경로>#judge|builtin)·MS_JUDGE_CANDS(줄마다 <tool>:<model>:<effort>, 빈 칸은 -)
#   칸이 없거나 파일을 읽지 못하면 켬·내장 후보(claude, 모델·effort 미전달). 항상 rc 0.
# ------------------------------------------------------------
_MS_JUDGE_BUILTIN="claude:-:-"
ms_judge_candidates() {
  local a b c d cands="" seen=0 empty=0 n=0 ok
  MS_JUDGE_ENABLED=1; MS_JUDGE_SOURCE="builtin"; MS_JUDGE_CANDS="$_MS_JUDGE_BUILTIN"
  ms_load "$(ms_models_path)"
  case "$MS_ROWS" in "!nojq"|"!corrupt"|"") return 0 ;; esac
  while IFS=$'\t' read -r a b c d; do
    case "$a" in
      "!bad")
        if [[ "$b" == "judge" || "$b" == "judge.candidates" ]]; then
          seen=1
          echo "⚠️  ${MS_ROWS_PATH} 의 ${b} 형식이 올바르지 않습니다(judge 는 객체, candidates 는 배열) — 판정 턴은 내장 후보로 켭니다." >&2
        fi ;;
      "judge.enabled")
        seen=1
        if [[ "$b" == "ok" && "$c" == "false" ]]; then MS_JUDGE_ENABLED=0
        elif [[ "$b" != "ok" ]]; then
          echo "⚠️  ${MS_ROWS_PATH} 의 judge.enabled 값이 올바르지 않습니다: ${c} — true·false 만 받습니다. 켠 것으로 봅니다." >&2
        fi ;;
      "?jc-empty") seen=1; empty=1 ;;
      "?jc")
        seen=1; n=$((n + 1)); ok=1
        case "$b" in claude|codex) ;; *) ok=0 ;; esac
        if [[ "$ok" == 1 && "$c" != "-" && "$(ms_classify "$b" model "$c")" == "invalid" ]]; then ok=0; fi
        if [[ "$ok" == 1 && "$d" != "-" && "$(ms_classify "$b" effort "$d")" == "invalid" ]]; then ok=0; fi
        if [[ "$ok" == 1 ]]; then cands+="${b}:${c}:${d}"$'\n'
        else
          echo "⚠️  ${MS_ROWS_PATH} 의 judge.candidates ${n}번째 후보가 올바르지 않습니다: tool=${b} model=${c} effort=${d} — tool 은 claude·codex, model·effort 는 리뷰어 칸과 같은 값만 받습니다. 이 후보를 뺍니다." >&2
        fi ;;
    esac
  done <<<"$MS_ROWS"
  [[ "$seen" == 1 ]] && MS_JUDGE_SOURCE="file:${MS_ROWS_PATH}#judge"
  if [[ "$MS_JUDGE_ENABLED" == 0 || "$empty" == 1 ]]; then MS_JUDGE_ENABLED=0; MS_JUDGE_CANDS=""; return 0; fi
  if [[ -n "$cands" ]]; then MS_JUDGE_CANDS="${cands%$'\n'}"
  elif [[ "$n" -gt 0 ]]; then
    echo "⚠️  ${MS_ROWS_PATH} 의 judge.candidates 에 쓸 수 있는 후보가 없어 내장 후보(claude)를 씁니다." >&2
  fi
  return 0
}

# ms_resolve_judge <claude|codex> <model|-> <effort|-> → MS_MODEL_VALUE·MS_EFFORT_VALUE (어댑터에 넘길 값. 빈 값이면 넘기지 않음)
#   Codex 계열 이름을 모델 목록에서 찾지 못하면 rc 1 이다. 그 후보는 쓸 수 없고, 다른 모델로 대신 실행하지 않는다.
#   (ms_codex_resolve_family 의 「모델을 지정하지 않고 실행합니다」 경고는 판정에 맞지 않아 버린다. 알림은 부르는 쪽이 낸다.)
ms_resolve_judge() {
  local tool="$1" model="${2:--}" effort="${3:--}" levels="" target
  MS_MODEL_VALUE=""; MS_EFFORT_VALUE=""
  if [[ "$model" != "-" ]]; then
    case "$(ms_classify "$tool" model "$model")" in
      default) ;;
      family)  MS_MODEL_VALUE="$(ms_codex_resolve_family "$model" 2>/dev/null)" || { MS_MODEL_VALUE=""; return 1; } ;;
      invalid) return 1 ;;
      *)       MS_MODEL_VALUE="$model" ;;
    esac
  fi
  if [[ "$effort" != "-" && "$effort" != "default" ]]; then
    if [[ "$tool" == "codex" ]]; then
      target="${MS_MODEL_VALUE:-$(ms_codex_config_model)}"
      [[ -n "$target" ]] && levels="$(ms_codex_levels "$target")"
    fi
    MS_EFFORT_VALUE="$(ms_convert_effort "$tool" "$effort" "$levels")"
  fi
  return 0
}

# ------------------------------------------------------------
# 병렬 첫 리뷰 — ms_parallel_config. models.json 의 parallel_review 칸을 읽는다.
#   → MS_PAR_ENABLED(1|0)·MS_PAR_SOURCE(none|file:<경로>#parallel_review)
#     MS_PAR_CANDS(줄마다 <tool>:<model>:<effort>, 빈 칸과 default 는 -)·MS_PAR_MAX(2|3)·MS_PAR_LOGIN_WAIT(초)
#     MS_PAR_RANK(줄마다 <계열>\t<모델 이름 조각>, 앞이 상위)
#   칸이 없거나 파일을 읽지 못하면 끔이다(판정 칸과 달리 내장 후보가 없다). 항상 rc 0.
# ------------------------------------------------------------
ms_parallel_config() {
  local a b c d cands="" rank="" seen=0 n=0 ok off=0 bad=0
  MS_PAR_ENABLED=0; MS_PAR_SOURCE="none"; MS_PAR_CANDS=""; MS_PAR_MAX=3; MS_PAR_LOGIN_WAIT=180; MS_PAR_RANK=""
  ms_load "$(ms_models_path)"
  case "$MS_ROWS" in "!nojq"|"!corrupt"|"") return 0 ;; esac
  while IFS=$'\t' read -r a b c d; do
    case "$a" in
      "!bad")
        case "$b" in
          parallel_review|parallel_review.reviewers)
            seen=1; bad=1
            echo "⚠️  ${MS_ROWS_PATH} 의 ${b} 형식이 올바르지 않습니다(parallel_review 는 객체, reviewers 는 배열) — 병렬 첫 리뷰를 끕니다." >&2 ;;
          parallel_review.model_rank)
            seen=1
            echo "⚠️  ${MS_ROWS_PATH} 의 parallel_review.model_rank 형식이 올바르지 않습니다(계열 이름마다 모델 이름 조각의 배열) — 순위 목록이 없는 것으로 봅니다." >&2 ;;
        esac ;;
      "parallel.enabled")
        seen=1
        if [[ "$b" == "ok" && "$c" == "false" ]]; then off=1
        elif [[ "$b" != "ok" ]]; then
          bad=1
          echo "⚠️  ${MS_ROWS_PATH} 의 parallel_review.enabled 값이 올바르지 않습니다: ${c} — true·false 만 받습니다. 병렬 첫 리뷰를 끕니다." >&2
        fi ;;
      "parallel.max")
        seen=1
        if [[ "$b" == "ok" ]]; then MS_PAR_MAX="$c"
        else echo "⚠️  ${MS_ROWS_PATH} 의 parallel_review.max_reviewers 값이 올바르지 않습니다: ${c} — 2·3 만 받습니다. 3 으로 봅니다." >&2; fi ;;
      "parallel.login_wait")
        seen=1
        if [[ "$b" == "ok" ]]; then MS_PAR_LOGIN_WAIT="$c"
        else echo "⚠️  ${MS_ROWS_PATH} 의 parallel_review.login_wait_seconds 값이 올바르지 않습니다: ${c} — 0 이상 600 이하의 정수만 받습니다. 180 으로 봅니다." >&2; fi ;;
      "?pc-empty") seen=1 ;;
      "?pc")
        seen=1; n=$((n + 1)); ok=1
        case "$b" in claude|codex|agy) ;; *) ok=0 ;; esac
        if [[ "$ok" == 1 && "$c" != "-" && "$(ms_classify "$b" model "$c")" == "invalid" ]]; then ok=0; fi
        if [[ "$ok" == 1 && "$d" != "-" && "$(ms_classify "$b" effort "$d")" == "invalid" ]]; then ok=0; fi
        if [[ "$ok" == 1 ]]; then
          [[ "$c" == "default" ]] && c="-"
          [[ "$d" == "default" ]] && d="-"
          cands+="${b}:${c}:${d}"$'\n'
        else
          echo "⚠️  ${MS_ROWS_PATH} 의 parallel_review.reviewers ${n}번째 후보가 올바르지 않습니다: tool=${b} model=${c} effort=${d} — tool 은 claude·codex·agy, model·effort 는 그 도구의 리뷰어 칸과 같은 값만 받습니다. 이 후보를 뺍니다." >&2
        fi ;;
      "?prank") seen=1; rank+="${b}"$'\t'"${c}"$'\n' ;;
      "!prank")
        seen=1
        echo "⚠️  ${MS_ROWS_PATH} 의 parallel_review.model_rank.${b} 형식이 올바르지 않습니다(비지 않은 문자열의 배열) — 이 계열의 순위 목록이 없는 것으로 봅니다." >&2 ;;
    esac
  done <<<"$MS_ROWS"
  [[ "$seen" == 1 ]] || return 0
  MS_PAR_SOURCE="file:${MS_ROWS_PATH}#parallel_review"
  MS_PAR_CANDS="${cands%$'\n'}"; MS_PAR_RANK="${rank%$'\n'}"
  if [[ "$bad" == 0 && "$off" == 0 ]]; then
    if [[ -n "$MS_PAR_CANDS" ]]; then MS_PAR_ENABLED=1
    elif [[ "$n" -gt 0 ]]; then
      echo "⚠️  ${MS_ROWS_PATH} 의 parallel_review.reviewers 에 쓸 수 있는 후보가 없어 병렬 첫 리뷰를 끕니다." >&2
    fi
  fi
  return 0
}

# ms_resolve_parallel <claude|codex|agy> <model|-> <effort|-> → MS_MODEL_VALUE·MS_EFFORT_VALUE (어댑터에 넘길 값)
#   판정 후보와 같은 규칙이다: Codex 계열 이름은 모델 목록으로 풀고, 풀지 못하면 rc 1(다른 모델로 대신 실행하지 않는다).
#   agy 는 ms_classify 가 고정 이름으로 받고 effort 변환표가 없어 값이 그대로 나온다.
ms_resolve_parallel() { ms_resolve_judge "$@"; }

# ------------------------------------------------------------
# CLI — show
# ------------------------------------------------------------
_ms_show_parallel() {
  local tool model effort n=0 src mshown eshown note fam piece fams="" f line
  ms_load "$(ms_models_path)"
  case "$MS_ROWS" in "!nojq"|"!corrupt") _ms_section_warn parallel_review "병렬 첫 리뷰를 끕니다." || true ;; esac
  ms_parallel_config
  src="$MS_PAR_SOURCE"; [[ "$src" == "none" ]] && src="칸 없음"
  if [[ "$MS_PAR_ENABLED" != 1 ]]; then printf '병렬 첫 리뷰: 끔 (%s)\n' "$src"; return 0; fi
  printf '병렬 첫 리뷰: 켬 (%s) · 자리 최대 %s · 로그인 대기 %s초\n' "$src" "$MS_PAR_MAX" "$MS_PAR_LOGIN_WAIT"
  while IFS=: read -r tool model effort; do
    [[ -n "$tool" ]] || continue
    n=$((n + 1)); note=""
    if ms_resolve_parallel "$tool" "$model" "$effort"; then
      if [[ -z "$MS_MODEL_VALUE" ]]; then mshown="CLI 기본값"
      elif [[ "$MS_MODEL_VALUE" == "$model" ]]; then mshown="$model"
      else mshown="${model} → ${MS_MODEL_VALUE}"; fi
      if [[ -z "$MS_EFFORT_VALUE" ]]; then eshown="미전달"
      elif [[ "$MS_EFFORT_VALUE" == "$effort" ]]; then eshown="$effort"
      else eshown="${effort} → ${MS_EFFORT_VALUE}"; fi
    else
      mshown="$model"; eshown="$effort"; [[ "$effort" == "-" ]] && eshown="미전달"
      note=" (사용할 수 없음: Codex 모델 목록에 이 계열이 없음)"
    fi
    printf '  후보 %d: %s / 모델 %s / effort %s%s\n' "$n" "$tool" "$mshown" "$eshown" "$note"
  done <<<"$MS_PAR_CANDS"
  if [[ -z "$MS_PAR_RANK" ]]; then
    printf '  모델 순위: 없음 — 작업 AI 와 같은 계열의 후보는 뽑히지 않습니다\n'
    return 0
  fi
  while IFS=$'\t' read -r fam piece; do
    [[ -n "$fam" ]] || continue
    case " $fams " in *" $fam "*) ;; *) fams="${fams} ${fam}" ;; esac
  done <<<"$MS_PAR_RANK"
  for f in $fams; do
    line=""
    while IFS=$'\t' read -r fam piece; do
      [[ "$fam" == "$f" ]] || continue
      line="${line:+${line} > }${piece}"
    done <<<"$MS_PAR_RANK"
    printf '  모델 순위(%s): %s\n' "$f" "$line"
  done
}

_ms_show_judge() {
  local tool model effort n=0 src mshown eshown note
  ms_load "$(ms_models_path)"
  case "$MS_ROWS" in "!nojq"|"!corrupt") _ms_section_warn judge "판정 턴은 내장 후보로 켭니다." || true ;; esac
  ms_judge_candidates
  src="$MS_JUDGE_SOURCE"; [[ "$src" == "builtin" ]] && src="내장 기본값"
  if [[ "$MS_JUDGE_ENABLED" != 1 ]]; then printf '판정 턴: 끔 (%s)\n' "$src"; return 0; fi
  printf '판정 턴: 켬 (%s)\n' "$src"
  while IFS=: read -r tool model effort; do
    [[ -n "$tool" ]] || continue
    n=$((n + 1)); note=""
    if ms_resolve_judge "$tool" "$model" "$effort"; then
      if [[ -z "$MS_MODEL_VALUE" ]]; then mshown="CLI 기본값"
      elif [[ "$MS_MODEL_VALUE" == "$model" ]]; then mshown="$model"
      else mshown="${model} → ${MS_MODEL_VALUE}"; fi
      if [[ -z "$MS_EFFORT_VALUE" ]]; then eshown="미전달"
      elif [[ "$MS_EFFORT_VALUE" == "$effort" ]]; then eshown="$effort"
      else eshown="${effort} → ${MS_EFFORT_VALUE}"; fi
    else
      mshown="$model"; eshown="$effort"; [[ "$effort" == "-" || "$effort" == "default" ]] && eshown="미전달"
      note=" (사용할 수 없음: Codex 모델 목록에 이 계열이 없음)"
    fi
    printf '  후보 %d: %s / 모델 %s / effort %s%s\n' "$n" "$tool" "$mshown" "$eshown" "$note"
  done <<<"$MS_JUDGE_CANDS"
}

_ms_show_review() {
  local rt="${1:-}" t lpath raw shown cls levels cm
  ms_load "$(ms_models_path)"
  printf '설정: %s\n' "$MS_ROWS_PATH"
  _ms_section_warn review || true   # 두 도구가 함께 쓰는 문제(jq 없음·손상·review 비객체)를 한 번만 알린다
  lpath="${REVIEW_TOOLS_CONFIG:-${_MS_PROJECT_ROOT}/rd-workflow/config/review-tools.json}"
  while IFS=$'\t' read -r _ old new; do
    [[ -n "$old" ]] && _ms_legacy_say "$lpath" "$old" "$new" "$MS_ROWS_PATH"
  done <<<"$(ms_legacy_review_rows "$lpath")"
  local -a labels=("Codex 모델" "Codex effort" "Codex small-task effort") keys=("review.codex.model" "review.codex.effort" "review.codex.small_task_effort")
  local types
  if [[ -n "$rt" ]]; then types="$rt"
  else types="$(printf '%s\n' "$MS_ROWS" | awk -F'\t' '$1=="?type"{print $2}')"; fi
  while IFS= read -r t; do
    [[ -n "$t" ]] || continue
    labels+=("Codex effort (${t})"); keys+=("review.codex.review_types.${t}.effort")
  done <<<"$types"
  labels+=("Claude 모델" "Claude effort" "Agy 모델" "Agy effort"); keys+=("review.claude.model" "review.claude.effort" "review.agy.model" "review.agy.effort")
  cm=""
  local i tool kind
  for ((i = 0; i < ${#keys[@]}; i++)); do
    case "${keys[$i]}" in review.claude.*) tool=claude ;; review.agy.*) tool=agy ;; *) tool=codex ;; esac
    case "${keys[$i]}" in *.model) kind=model ;; *) kind=effort ;; esac
    if ! _ms_review_pick "${keys[$i]}" "$tool" "$kind"; then printf '%s: 미설정\n' "${labels[$i]}"; continue; fi
    raw="$_MS_V"; cls="$(ms_classify "$tool" "$kind" "$raw")"
    if [[ "$cls" == "default" ]]; then shown="넘기지 않음"
    elif [[ "$cls" == "family" ]]; then
      if shown="$(ms_codex_resolve_family "$raw")"; then cm="$shown"; else shown="넘기지 않음(해석 실패)"; fi
    elif [[ "$kind" == "model" ]]; then shown="$raw"; if [[ "$tool" == codex ]]; then cm="$raw"; fi
    else
      levels=""
      [[ "$tool" == codex ]] && levels="$(ms_codex_levels "${cm:-$(ms_codex_config_model)}")"
      shown="$(ms_convert_effort "$tool" "$raw" "$levels")"
    fi
    if [[ "$shown" == "$raw" ]]; then printf '%s: %s\n' "${labels[$i]}" "$raw"
    else printf '%s: %s → %s\n' "${labels[$i]}" "$raw" "$shown"; fi
  done
  _ms_show_rules
}

# 규칙 목록과 판정 순서. 규칙(유효한 것이든 아니든)이 하나도 없으면 아무것도 내지 않는다.
_ms_show_rules() {
  local a b idx c1 c2 c3 c4 c5 m e head="" cells
  while IFS=$'\t' read -r a b idx c1 c2 c3 c4 c5 m e; do
    case "$a" in
      "?rule"|"!rule") ;;
      *) continue ;;
    esac
    if [[ -z "$head" ]]; then
      head=1
      printf '리뷰 규칙 (review.<도구>.rules — 칸마다 위에서부터 처음 맞는 규칙이 이기고, 없으면 옛 키(small_task_effort·review_types) > 도구 기본 > CLI 기본):\n'
    fi
    if [[ "$a" == "!rule" ]]; then
      printf '  %s rules[%s]: 건너뜀 — %s\n' "$b" "$idx" "$c1"
    else
      cells=""
      [[ "$m" == "-" ]] || cells+="모델 $m, "
      [[ "$e" == "-" ]] || cells+="effort $e, "
      printf '  %s rules[%s]: %s → %s\n' "$b" "$idx" "$(_ms_rule_summary "$c1" "$c2" "$c3" "$c4" "$c5")" "${cells%, }"
    fi
  done <<<"$MS_ROWS"
}

_ms_ss_cell() { # <STATE> <ARG> <SRC> <변수 이름>
  case "$1" in
    value)   if [[ "$3" == env ]]; then printf '%s (%s)' "$2" "$4"; else printf '%s (models.json)' "$2"; fi ;;
    default) printf 'default 지정 — CLI 기본값' ;;
    invalid) printf '잘못된 값 — CLI 기본값' ;;
    *)       printf '미설정 — 현재 세션 상속, 없으면 CLI 기본값' ;;
  esac
}

_ms_show_session() {
  ms_resolve_session "$_MS_PROJECT_ROOT"
  ms_resolve_session_agent "" "$_MS_PROJECT_ROOT" >/dev/null || true
  printf '작업 세션 실행 AI: %s (%s)\n' "$MS_SAG_AGENT" "$MS_SAG_SRC"
  printf '작업 세션 모델: %s · effort: %s\n' \
    "$(_ms_ss_cell "$MS_SS_MODEL_STATE" "$MS_SS_MODEL_ARG" "$MS_SS_MODEL_SRC" RD_SESSION_MODEL)" \
    "$(_ms_ss_cell "$MS_SS_EFFORT_STATE" "$MS_SS_EFFORT_ARG" "$MS_SS_EFFORT_SRC" RD_SESSION_EFFORT)"
}

_ms_usage() {
  cat >&2 <<'EOF'
사용법:
  bash rd-workflow/scripts/model_select.sh show [review [<리뷰 종류>] | headless [--model <값>] [--effort <값>] | session | subagent | judge | parallel]
설정은 rd-workflow/config/models.json 을 직접 고칩니다.
EOF
  return 1
}

_ms_cli_show() {
  local what="${1:-}"
  [[ $# -gt 0 ]] && shift
  case "$what" in
    review)  [[ $# -le 1 ]] || { _ms_usage; return 1; }; _ms_show_review "${1:-}" ;;
    session) [[ $# -eq 0 ]] || { _ms_usage; return 1; }; _ms_show_session ;;
    judge)   [[ $# -eq 0 ]] || { _ms_usage; return 1; }; _ms_show_judge ;;
    parallel) [[ $# -eq 0 ]] || { _ms_usage; return 1; }; _ms_show_parallel ;;
    subagent)
      [[ $# -eq 0 ]] || { _ms_usage; return 1; }
      ms_resolve_subagent
      printf 'model=%s\neffort=%s\n설정 파일: %s\n%s\n' "$MS_SA_MODEL_ARG" "$MS_SA_EFFORT_ARG" "$MS_SA_PATH" "$MS_SA_LINE" ;;
    headless)
      local fm="" fe=""
      while [[ $# -gt 0 ]]; do
        case "$1" in
          --model)  [[ -z "$fm" && $# -ge 2 && -n "$2" && "$2" != --* ]] || { _ms_usage; return 1; }; fm="$2"; shift 2 ;;
          --effort) [[ -z "$fe" && $# -ge 2 && -n "$2" && "$2" != --* ]] || { _ms_usage; return 1; }; fe="$2"; shift 2 ;;
          *) _ms_usage; return 1 ;;
        esac
      done
      ms_resolve_headless "$fm" "$fe" || return 1
      printf '%s\n' "$MS_HL_LINE" ;;
    "")
      echo "[리뷰]"; _ms_show_review
      echo "[무인 세션]"; ms_resolve_headless; printf '%s\n' "$MS_HL_LINE"
      echo "[작업 세션]"; _ms_show_session
      echo "[subagent]"; ms_resolve_subagent; printf '%s\n' "$MS_SA_LINE"
      echo "[판정 턴]"; _ms_show_judge
      echo "[병렬 첫 리뷰]"; _ms_show_parallel ;;
    *) _ms_usage ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -uo pipefail
  case "${1:-}" in
    show) shift; _ms_cli_show "$@" ;;
    *) _ms_usage ;;
  esac
  exit $?
fi
