#!/usr/bin/env bash
# _rd_core_common.sh — rd-core Rust 바이너리를 부르는 셸 헬퍼 (source 전용).
# bash 3.2 호환. source 할 때 프로세스를 띄우지 않는다(BASH_SOURCE·$OSTYPE·$HOSTTYPE 문자열 처리와 상수 정의만).
#
# 제공:
#   RD_CORE_PLATFORM   예: darwin-arm64
#   RD_CORE_BIN_DIR    이 파일 옆 rd-core-bin (절대 경로)
#   rd_core_run <이름> <규약 번호> <명령> [인자...]   — stdin 을 그대로 넘긴다
#   rd_json_str <값>                                   — 따옴표 포함 JSON 문자열 리터럴

if [[ -z "${_RD_CORE_COMMON_SOURCED:-}" ]]; then
_RD_CORE_COMMON_SOURCED=1

_rd_core_os="unknown"
case "${OSTYPE:-}" in
  darwin*) _rd_core_os="darwin" ;;
  linux*)  _rd_core_os="linux" ;;
esac
_rd_core_arch="${HOSTTYPE:-unknown}"
case "$_rd_core_arch" in
  arm64|aarch64) _rd_core_arch="arm64" ;;
esac
RD_CORE_PLATFORM="${_rd_core_os}-${_rd_core_arch}"

# 상대 경로로 source 했으면 지금 작업 폴더를 붙여 절대 경로로 둔다. source 한 뒤 cd 해도 같은 바이너리를 부르게 한다.
_rd_core_self="${BASH_SOURCE[0]}"
case "$_rd_core_self" in
  */*) _rd_core_self="${_rd_core_self%/*}" ;;
  *)   _rd_core_self="." ;;
esac
case "$_rd_core_self" in
  /*) ;;
  .)  _rd_core_self="$PWD" ;;
  *)  _rd_core_self="$PWD/$_rd_core_self" ;;
esac
RD_CORE_BIN_DIR="$_rd_core_self/rd-core-bin"
unset _rd_core_os _rd_core_arch _rd_core_self

# rd_core_run <이름> <규약 번호> <명령> [인자...]
# 바이너리 rd-<이름>-<플랫폼> 을 `--abi <규약 번호> <명령> [인자...]` 로 부른다.
# darwin-x86_64 용 파일이 없으면 darwin-arm64 파일을 부른다. Rosetta 로 띄운 bash 는 Apple Silicon 에서도
# HOSTTYPE 이 x86_64 이고, 그 셸에서도 arm64 바이너리가 실행된다. Intel Mac 에서는 실행 불가(126)가 된다.
# 파일 없음·실행 권한 없음·실행 불가(126·127)는 stderr 에 사유를 쓰고 69 를 돌려준다.
# 그 밖에는 바이너리의 종료 코드를 그대로 돌려준다.
rd_core_run() {
  local name="$1" abi="$2" cmd="$3" bin rc
  shift 3
  bin="${RD_CORE_BIN_DIR}/rd-${name}-${RD_CORE_PLATFORM}"
  if [[ ! -f "$bin" && "$RD_CORE_PLATFORM" == "darwin-x86_64" && -f "${RD_CORE_BIN_DIR}/rd-${name}-darwin-arm64" ]]; then
    bin="${RD_CORE_BIN_DIR}/rd-${name}-darwin-arm64"
  fi
  if [[ ! -f "$bin" ]]; then
    printf 'rd-%s 바이너리가 없습니다 (%s): %s\n' "$name" "$RD_CORE_PLATFORM" "$bin" >&2
    return 69
  fi
  if [[ ! -x "$bin" ]]; then
    printf 'rd-%s 바이너리에 실행 권한이 없습니다: %s\n' "$name" "$bin" >&2
    return 69
  fi
  if "$bin" --abi "$abi" "$cmd" "$@"; then
    return 0
  else
    rc=$?
  fi
  if [[ "$rc" -eq 126 || "$rc" -eq 127 ]]; then
    printf 'rd-%s 바이너리를 실행하지 못했습니다 (%s, 종료 코드 %s): %s\n' "$name" "$RD_CORE_PLATFORM" "$rc" "$bin" >&2
    return 69
  fi
  return "$rc"
}

# rd_json_str 이 이스케이프하는 문자. source 할 때 한 번만 정의한다(부를 때마다 표를 만들면 1회 약 0.24ms 가 든다).
#   _RD_JSON_CTL     제어문자 0x01~0x1F 를 차례로 이은 문자열. n 번째 글자가 제어문자 n 이다.
#   _RD_JSON_SPECIAL 이스케이프할 문자 전체 — `"`·`\`·제어문자.
#   배열 리터럴로 표를 두지 않는다. bash 3.2 는 `a=($'\001')` 에서 0x01 을 두 바이트로 넣는다.
#   `declare` 없이 대입한다 — 함수 안에서 source 해도(_hook_input_core) 전역으로 남게 한다.
_RD_JSON_CTL=$'\001\002\003\004\005\006\007\010\011\012\013\014\015\016\017\020\021\022\023\024\025\026\027\030\031\032\033\034\035\036\037'
_RD_JSON_SPECIAL="\"\\${_RD_JSON_CTL}"

# rd_json_str <값> — 따옴표를 포함한 JSON 문자열 리터럴을 낸다.
# `\`·`"` 와 제어문자 0x01~0x1F 를 이스케이프한다. 매개변수 치환만 쓴다(프로세스 없음).
# 이스케이프할 문자가 없는 값은 큰따옴표로 감싸 바로 낸다.
# 값을 256자 조각으로 나눠 조각마다 치환한다. bash 3.2 의 `${s//pat/rep}` 는 큰 문자열에서
# 치환 횟수에 비선형으로 느려지므로(12KB 약 13~34초), 조각 하나의 길이를 묶어 둔다.
rd_json_str() {
  if [[ "$1" != *["$_RD_JSON_SPECIAL"]* ]]; then
    printf '"%s"' "$1"
    return
  fi
  local s="$1" out="" chunk i=0 len="${#1}" n hex c
  while [[ "$i" -lt "$len" ]]; do
    chunk="${s:i:256}"
    chunk="${chunk//\\/\\\\}"
    chunk="${chunk//\"/\\\"}"
    # 흔한 제어문자는 JSON 짧은 표기 대신 \u00XX 로 통일한다(스펙: 0x01~0x1F → \u00XX).
    if [[ "$chunk" == *["$_RD_JSON_CTL"]* ]]; then
      n=1
      while [[ "$n" -le 31 ]]; do
        c="${_RD_JSON_CTL:n-1:1}"
        if [[ "$chunk" == *"$c"* ]]; then
          printf -v hex '\\u%04x' "$n"
          chunk="${chunk//"$c"/$hex}"
        fi
        n=$((n + 1))
      done
    fi
    out="$out$chunk"
    i=$((i + 256))
  done
  printf '"%s"' "$out"
}

fi
