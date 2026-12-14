#!/usr/bin/env bash
# _hook_input.sh — hook 입력(JSON) 읽기. rd-hook-input 바이너리를 한 번 불러 셸 변수로 받는다 (source 전용).
# bash 3.2 호환. `_guard_common.sh` 가 source 하므로 hook·사용자 hook 은 `_guard_common.sh` 만 source 해도 된다.
#
# source 때는 `_rd_core_common.sh` 를 부르지 않는다(바이너리를 쓰지 않는 스크립트가 source 해도 비용이 없게).
# 바이너리를 처음 부를 때 `_hook_input_core` 가 그 헬퍼를 source 한다.
#
# 제공 함수: hook_input_load, read_hook_input, hook_input_check, hook_input_off_notice, rd_core_off_notice,
#   extract_json_field, read_hook_agent_id, hook_input_cwd, hook_input_bool_true, _rd_guard_json_get
# 읽는 변수: _hook_input (hook 입력 원문)   채우는 변수: _hi_* (hook_input_load 가 채움)

[[ -n "${_RD_HOOK_INPUT_SOURCED:-}" ]] && return 0
_RD_HOOK_INPUT_SOURCED=1

# 이 파일과 바이너리 사이의 규약 번호. 바이너리의 `--abi` 와 다르면 바이너리가 78 로 거절한다.
RD_HOOK_INPUT_ABI=2

_hook_input="${_hook_input-}"

# 이 파일의 폴더에서 scripts 폴더를 정한다(`hooks/..` 가 경로에 끼지 않게 `/hooks` 를 뗀다).
# 상대 경로로 source 했으면 지금 작업 폴더를 붙여 절대 경로로 둔다. 헬퍼는 바이너리를 처음 부를 때 source 하므로,
# source 한 뒤 cd 하는 사용자 hook 에서도 같은 파일을 찾아야 한다.
case "${BASH_SOURCE[0]}" in
  */*) _hi_d="${BASH_SOURCE[0]%/*}" ;;
  *)   _hi_d="." ;;
esac
case "$_hi_d" in
  /*) ;;
  .)  _hi_d="$PWD" ;;
  *)  _hi_d="$PWD/$_hi_d" ;;
esac
case "$_hi_d" in
  */hooks) _RD_HI_SCRIPTS="${_hi_d%/hooks}" ;;
  *)       _RD_HI_SCRIPTS="$_hi_d" ;;
esac
unset _hi_d

# _hook_input_core — 바이너리 헬퍼(`_rd_core_common.sh`)를 처음 부를 때 source 한다.
# 파일이 없으면 stderr 에 사유를 쓰고 69(쓸 수 없음)를 돌려준다.
_hook_input_core() {
  declare -F rd_core_run >/dev/null 2>&1 && return 0
  local f="${_RD_HI_SCRIPTS}/_rd_core_common.sh"
  if [[ ! -f "$f" ]]; then
    printf 'rd-core 셸 헬퍼가 없습니다: %s\n' "$f" >&2
    return 69
  fi
  # shellcheck disable=SC1090
  source "$f"
}

# hook_input_check — 바이너리를 쓸 수 있는지(규약 번호 일치 포함) 확인한다. 종료 코드를 돌려주고 stderr 를 그대로 낸다.
hook_input_check() {
  _hook_input_core || return $?
  rd_core_run hook-input "$RD_HOOK_INPUT_ABI" check
}

# _hi_clear — 모든 _hi_* 를 빈 값으로 둔다.
_hi_clear() {
  _hi_agent=""; _hi_cwd=""; _hi_tool_name=""; _hi_session_id=""
  _hi_command=""; _hi_file_path=""; _hi_file_paths=""; _hi_model=""; _hi_effort=""
  _hi_run_in_background=0
}

# hook_input_load — _hook_input 을 바이너리로 한 번 읽어 _hi_* 에 채운다.
#   반환 0: 읽음(해석할 수 없는 입력이면 _hi_bad=1 과 빈 값) / 반환 1: 바이너리를 쓸 수 없음(빈 값, _hi_load_rc 에 상태).
# 같은 _hook_input 으로 이미 불렀으면 같은 결과를 돌려준다. 입력이 바뀌면 다시 읽는다.
# `set -e`·`pipefail` 아래에서도 hook 이 끝나지 않게 모든 실패를 if 로 받는다.
hook_input_load() {
  if [[ "${_hi_loaded:-0}" == 1 && "${_hi_loaded_input-}" == "$_hook_input" ]]; then
    case "${_hi_load_rc:-0}" in 0|65) return 0 ;; *) return 1 ;; esac
  fi
  local out="" rc=0
  _hi_clear
  _hi_bad=0
  if [[ -z "$_hook_input" ]]; then
    # 읽을 입력이 없으면 판정할 값도 없다 — 바이너리를 부르지 않는다.
    rc=0
  elif _hook_input_core 2>/dev/null; then
    if out="$(printf '%s' "$_hook_input" | rd_core_run hook-input "$RD_HOOK_INPUT_ABI" load 2>/dev/null)"; then
      rc=0
    else
      rc=$?
    fi
  else
    rc=69
  fi
  _hi_loaded=1
  _hi_loaded_input="$_hook_input"
  _hi_load_rc="$rc"
  case "$rc" in
    0)
      if [[ -n "$out" ]]; then eval "$out"; fi
      _hi_bad=0
      return 0
      ;;
    65)
      _hi_clear
      _hi_bad=1
      return 0
      ;;
    *)
      _hi_clear
      return 1
      ;;
  esac
}

# rd_core_off_notice <대상> <사유> — 가드가 꺼졌음을 화면 알림({"systemMessage":…})으로 세션마다 한 번 낸다. 항상 반환 0.
# <대상> 은 조사까지 받는다(`hook 가드가`, `커밋 판정 가드가`). 문구: `[rd-core] <대상> 꺼졌습니다 — <사유>. 지원 환경: macOS Apple Silicon.`
# 표시 디렉터리 ${TMPDIR:-/tmp}/rd-core-off.<session_id> 를 mkdir 한다(원자적). 두 대상이 함께 쓴다.
#   만들었음 → 알림. 못 만들었고 디렉터리가 있음 → 이 세션에서 이미 알림, 조용함.
#   못 만들었고 디렉터리도 없음(임시 폴더에 쓸 수 없음) → 첫 알림이 사라지지 않게 알림. session_id 가 없으면 매번 알림.
# session_id 는 바이너리가 해석하지 못하므로 이 한 필드만 정규식으로 꺼낸다(판정에는 쓰지 않는다).
rd_core_off_notice() {
  local target="$1" reason="$2" sid="" m="" msg="" lit="" notify=1
  if [[ $_hook_input =~ \"session_id\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9_-]+)\" ]]; then
    sid="${BASH_REMATCH[1]}"
  fi
  if [[ -n "$sid" ]]; then
    m="${TMPDIR:-/tmp}/rd-core-off.${sid}"
    if mkdir "$m" 2>/dev/null; then
      notify=1
    elif [[ -d "$m" ]]; then
      notify=0
    else
      notify=1
    fi
  fi
  if [[ "$notify" == 1 ]]; then
    msg="[rd-core] ${target} 꺼졌습니다 — ${reason}. 지원 환경: macOS Apple Silicon."
    if declare -F rd_json_str >/dev/null 2>&1; then
      lit="$(rd_json_str "$msg")"
    else
      msg="${msg//\\/\\\\}"
      lit="\"${msg//\"/\\\"}\""
    fi
    printf '{"systemMessage":%s}\n' "$lit"
  fi
  return 0
}

# hook_input_off_notice — hook 입력 바이너리를 쓸 수 없음을 알린다. 사유를 계산해 rd_core_off_notice 에 넘긴다. 항상 반환 0.
hook_input_off_notice() {
  local reason="" rc=0
  if reason="$(hook_input_check 2>&1 >/dev/null)"; then rc=0; else rc=$?; fi
  reason="${reason%%$'\n'*}"
  if [[ "$rc" == 0 ]]; then
    reason="rd-hook-input load 가 비정상 종료했습니다 (종료 코드 ${_hi_load_rc:-?})"
  elif [[ -z "$reason" ]]; then
    reason="rd-hook-input check 가 비정상 종료했습니다 (종료 코드 ${rc})"
  fi
  reason="${reason%.}"
  rd_core_off_notice "hook 가드가" "$reason"
}

# read_hook_input — hook 최상위에서 부른다. stdin 을 읽고(이미 읽었으면 건너뜀) 바이너리로 해석한다.
# 바이너리를 쓸 수 없으면 알림을 낸 뒤 exit 0 으로 hook 을 끝낸다(가드 끔).
read_hook_input() {
  if [[ "${_hook_input_read:-0}" != 1 ]]; then
    _hook_input="$(cat)"
    _hook_input_read=1
  fi
  if hook_input_load; then
    return 0
  fi
  hook_input_off_notice
  exit 0
}

# extract_json_field <필드> — .tool_input.<필드> 값을 출력한다(점은 중첩 경로). 없으면 빈 값.
# 문자열은 그대로, 숫자는 JSON 표기, true 는 true 다(바이너리 get 의 규칙, 이관 전 jq 와 같음).
# 해석할 수 없는 입력(_hi_bad=1)이나 셸로 넘길 수 없는 값(get 65, NUL)이면 막는다(fail-closed): guard_deny 가 exit 2 로 끝낸다.
extract_json_field() {
  local field="$1" value="" rc
  hook_input_load || return 0
  if [[ "${_hi_bad:-0}" == 1 ]]; then
    echo "[guard] hook 입력을 해석할 수 없어 막습니다 (rd-hook-input)." >&2
    # reason: 바이너리가 hook 입력 JSON 을 해석하지 못한 분기 (fail-closed).
    guard_deny "extract_json_field.undecodable"
  fi
  case "$field" in
    file_path) value="$_hi_file_path" ;;
    file_paths) value="$_hi_file_paths" ;;
    command)   value="$_hi_command" ;;
    *)
      if value="$(printf '%s' "$_hook_input" | rd_core_run hook-input "$RD_HOOK_INPUT_ABI" get "tool_input.${field}" 2>/dev/null)"; then
        :
      else
        rc=$?
        value=""
        if [[ "$rc" == 65 ]]; then
          echo "[guard] hook 입력의 ${field} 값을 셸로 넘길 수 없어 막습니다 (rd-hook-input)." >&2
          # reason: 읽으려는 필드 값에 NUL 이 있어 셸 값으로 넘길 수 없는 분기 (fail-closed).
          guard_deny "extract_json_field.undecodable"
        fi
      fi
      ;;
  esac
  printf '%s' "$value"
}

# read_hook_agent_id — 최상위 agent_type(우선)·agent_id 중 먼저 비어 있지 않은 값을 출력한다.
# 값이 있으면 subagent 안에서 발동한 hook 이다. 없으면 빈 값(메인 스레드로 간주, fail-open).
# tool_input 하위의 같은 이름은 보지 않는다 — 메인 세션이 subagent 로 오인되면 과잉 차단이 된다.
# 선택 규칙은 바이너리의 load 가 가진다.
read_hook_agent_id() {
  hook_input_load || return 0
  printf '%s' "$_hi_agent"
}

# hook_input_cwd — hook 입력 .cwd 를 출력한다. 존재하는 디렉터리가 아니면 빈 문자열. 항상 반환 0.
hook_input_cwd() {
  hook_input_load || return 0
  if [[ -n "$_hi_cwd" && -d "$_hi_cwd" ]]; then printf '%s' "$_hi_cwd"; fi
  return 0
}

# hook_input_bool_true <키> — tool_input 의 <키> 가 JSON true 이면 0, 그 밖(판정 불가 포함)은 1.
# <키> 는 키 하나다. 점이 들어 있어도 나누지 않는다(`checks.enabled` 는 tool_input 의 "checks.enabled" 키).
# positive 감지 한정 fail-open 이다. 이 판정은 hook 전용이며 완료 판정에 쓰지 않는다.
hook_input_bool_true() {
  local key="$1"
  [[ -n "$_hook_input" ]] || return 1
  hook_input_load || return 1
  [[ "${_hi_bad:-0}" == 1 ]] && return 1
  if [[ "$key" == run_in_background ]]; then
    [[ "$_hi_run_in_background" == 1 ]]
    return $?
  fi
  # 바이너리의 입력 오류(65 등)도 「참 아님」 이므로 1 로 돌려준다.
  if printf '%s' "$_hook_input" | rd_core_run hook-input "$RD_HOOK_INPUT_ABI" bool tool_input "$key" >/dev/null 2>&1; then
    return 0
  fi
  return 1
}

# _rd_guard_json_get <jq 식> <점 경로> — 경로의 값을 출력한다. 첫 인자는 읽지 않는다(기존 호출 형태 유지).
# 계측용이라 읽지 못하면 빈 값을 낸다(차단 판정에는 영향이 없다).
_rd_guard_json_get() {
  local out=""
  hook_input_load || return 0
  case "${2-}" in
    tool_name)             printf '%s' "$_hi_tool_name" ;;
    session_id)            printf '%s' "$_hi_session_id" ;;
    tool_input.command)    printf '%s' "$_hi_command" ;;
    tool_input.file_path)  printf '%s' "$_hi_file_path" ;;
    tool_input.model)      printf '%s' "$_hi_model" ;;
    tool_input.effort)     printf '%s' "$_hi_effort" ;;
    *)
      if out="$(printf '%s' "$_hook_input" | rd_core_run hook-input "$RD_HOOK_INPUT_ABI" get "${2-}" 2>/dev/null)"; then
        printf '%s' "$out"
      fi
      ;;
  esac
  return 0
}
