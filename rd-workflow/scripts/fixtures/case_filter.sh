#!/usr/bin/env bash
# case_filter.sh — 사례를 골라 돌리는 시험이 없는 이름을 받았을 때 통과로 끝나지 않게 하는 확인.
# 이 파일은 source 용이며 직접 실행하지 않습니다. bash 3.2 호환.

# rd_check_case_names <고르는 변수 이름> <사례 이름 목록(공백·줄바꿈 구분)>
#   변수가 비었으면 0(고르지 않음). 이름이 하나라도 목록에 없거나 공백뿐이면 stderr 에 알리고 2 를 돌려줍니다.
#   통과하면 변수의 값을 공백 하나로 이어 다시 씁니다 — 시험은 앞뒤 공백으로 이름을 찾으므로 탭·줄바꿈으로 나눈 이름도 맞게 됩니다.
rd_check_case_names() {
  local var="$1" file n bad=""
  local -a known picked
  [[ -n "${!var:-}" ]] || return 0
  file="$(basename "${BASH_SOURCE[1]}")"
  read -r -d '' -a known <<<"$2" || true
  read -r -d '' -a picked <<<"${!var}" || true
  if [[ "${#picked[@]}" -eq 0 ]]; then echo "$file: $var 값에 사례 이름이 없습니다" >&2; return 2; fi
  for n in "${picked[@]}"; do
    case " ${known[*]-} " in *" $n "*) ;; *) bad="$bad $n" ;; esac
  done
  if [[ -n "$bad" ]]; then echo "$file: 사례 목록에 없는 $var 값:$bad" >&2; return 2; fi
  printf -v "$var" '%s' "${picked[*]}"
}
