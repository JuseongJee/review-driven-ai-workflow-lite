#!/usr/bin/env bash
# _fr_related_files.sh — FR 상세의 "- related files:" 줄에서 경로를 읽는 규칙(셸 정본). source 해서 쓴다.
#   쓰는 곳: check_fr_related_files_existence.sh, fr_related_history.sh, fr_cmd.sh add.
#   pick.sh 는 같은 규칙의 Rust 사본(rd-core/fr-index/src/items.rs 의 related_from_value)을 쓴다. 규칙을 바꾸면 두 곳을 함께 고친다.
#
# 규칙:
#   1. 처음 나오는 "- related files:" 줄만 본다. 값이 없거나 "-" 면 적지 않은 것(empty)이다.
#   2. 백틱 쌍이 있으면 그 안만 읽는다. 쉼표로 나눈 조각이 공백이 든 이름(App/My File.swift)이면 한 경로다.
#      조각이 목록이나 명령으로 보이면 공백에서도 나눈다: 마지막이 아닌 단어가 확장자나 "/" 로 끝나는 경로이거나
#      (a.sh b.sh, x.sh --opt), 뒤 단어가 "/", "./", "../", "-옵션" 으로 시작하거나, 조각 전체가 4의 경로가 아닐 때.
#      백틱 쌍이 없거나 그 안에 경로가 하나도 없으면(예: x.sh (`함수`)) 줄 전체를 공백·쉼표로 나눈다.
#      백틱이 없으면 이름의 공백과 설명 글을 구분할 수 없으므로 공백이 든 이름은 백틱으로 감싸야 읽힌다.
#   3. 단어(공백이 든 이름은 조각 전체)마다 앞뒤 공백, 끝의 ", ; : ." 와 ":<줄 번호>", 짝이 맞지 않거나 단어 전체를 감싼 괄호, 이름 뒤에 붙은 "(설명)", 앞의 "./" 를 뗀다.
#   4. 영문·숫자·_ . @ + ( ) [ ] / - (공백이 든 이름은 공백도) 로만 되어 있고 "/" 나 "-" 로 시작하지 않으며 ".." 폴더가 없고,
#      "/" 를 담았거나 ".<영문으로 시작하는 확장자>" 로 끝나면 저장소 상대 경로다.
# bash 3.2 호환.

# _fr_related_token_r <단어 또는 공백이 든 조각> — 경로면 REPLY 에 담고 0, 아니면 1.
_fr_related_token_r() {
  local t="$1" prev="" o c inner
  local re_chars='^[]A-Za-z0-9_.@+()[][]A-Za-z0-9_.@+()/[ -]*$' re_note='^(.*[^/(])\([^/]*$'
  REPLY=""
  while [[ "$t" != "$prev" ]]; do
    prev="$t"
    t="${t# }"; t="${t% }"
    t="${t%[,;:.]}"
    [[ "$t" =~ ^(.*):[0-9]+(-[0-9]+)?$ ]] && t="${BASH_REMATCH[1]}"
    t="${t#./}"
    o="${t//[^(]/}"; c="${t//[^)]/}"
    if [[ "$t" == *')' && ${#c} -gt ${#o} ]]; then t="${t%?}"
    elif [[ "$t" == '('* && ${#o} -gt ${#c} ]]; then t="${t#?}"
    elif [[ "$t" == '('*')' ]]; then
      inner="${t#?}"; inner="${inner%?}"; o="${inner//[^()]/}"
      [[ "$o" == ')'* ]] || t="$inner"
    elif [[ ( "$t" == *')' || ${#o} -gt ${#c} ) && "$t" =~ $re_note ]]; then t="${BASH_REMATCH[1]}"
    fi
  done
  [[ "$t" =~ $re_chars && "$t" == *[A-Za-z0-9]* ]] || return 1
  case "/$t/" in */../*) return 1 ;; esac
  [[ "$t" == */* || "$t" =~ \.[A-Za-z][A-Za-z0-9]*$ ]] || return 1
  REPLY="$t"
}

# _fr_related_add <단어 또는 조각> — 경로면 FR_RELATED_PATHS 에 더한다(중복 없이).
_fr_related_add() {
  local p
  _fr_related_token_r "$1" || return 0
  for p in ${FR_RELATED_PATHS[@]+"${FR_RELATED_PATHS[@]}"}; do [[ "$p" != "$REPLY" ]] || return 0; done
  FR_RELATED_PATHS+=("$REPLY")
}

# _fr_related_collect <글> — 글을 공백·쉼표로 나눠 경로를 더한다.
_fr_related_collect() {
  local w
  local -a words=()
  # read -a 는 따옴표 없는 단어 분리와 달리 [ ] 를 파일 이름으로 풀지 않는다.
  IFS=' ' read -r -a words <<< "${1//,/ }"
  for w in ${words[@]+"${words[@]}"}; do
    _fr_related_add "$w"
  done
}

# _fr_related_is_one <조각> — 백틱 안의 조각을 공백째 한 경로로 읽을 수 있으면 0, 공백에서 나눠야 하면 1.
_fr_related_is_one() {
  local i n
  local re_next='^(\.{0,2}/|-.)' re_end='(/|\.[A-Za-z][A-Za-z0-9]*)$'
  local -a words=()
  IFS=' ' read -r -a words <<< "$1"
  n=${#words[@]}
  for ((i = 0; i < n; i++)); do
    [[ "$i" -eq 0 || ! "${words[$i]}" =~ $re_next ]] || return 1
    if [[ "$i" -lt $((n - 1)) ]] && _fr_related_token_r "${words[$i]}" && [[ "$REPLY" =~ $re_end ]]; then return 1; fi
  done
  _fr_related_token_r "$1"
}

# _fr_related_span <백틱 안의 글> — 쉼표로 나눈 조각마다 경로를 더한다.
_fr_related_span() {
  local piece
  local -a pieces=()
  IFS=',' read -r -a pieces <<< "$1"
  for piece in ${pieces[@]+"${pieces[@]}"}; do
    if _fr_related_is_one "$piece"; then _fr_related_add "$piece"; else _fr_related_collect "$piece"; fi
  done
}

# fr_related_parse <값> — FR_RELATED_STATE(empty|unread|ok)와 FR_RELATED_PATHS(중복 없음)를 채운다.
#   unread 는 값이 있는데 경로를 하나도 읽지 못한 것이다. 호출자는 「대상 없음」 과 구분해 알린다.
fr_related_parse() {
  local v="$1" rest
  FR_RELATED_STATE="empty"; FR_RELATED_PATHS=()
  v="${v//[$'\t\r']/ }"
  rest="${v//[ \`]/}"
  [[ -n "$rest" && "$rest" != "-" ]] || return 0
  rest="$v"
  while [[ "$rest" == *'`'*'`'* ]]; do
    rest="${rest#*\`}"; _fr_related_span "${rest%%\`*}"; rest="${rest#*\`}"
  done
  [[ ${#FR_RELATED_PATHS[@]} -gt 0 ]] || _fr_related_collect "${v//\`/ }"
  if [[ ${#FR_RELATED_PATHS[@]} -gt 0 ]]; then FR_RELATED_STATE="ok"; else FR_RELATED_STATE="unread"; fi
}

# fr_related_read <상세 파일> — 줄을 찾아 fr_related_parse 를 부른다. FR_RELATED_LINENO 는 줄 번호(줄이 없으면 0).
fr_related_read() {
  local line n=0
  FR_RELATED_LINENO=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    n=$((n + 1))
    if [[ "$line" == "- related files:"* ]]; then
      FR_RELATED_LINENO="$n"
      fr_related_parse "${line#- related files:}"
      return 0
    fi
  done < "$1"
  fr_related_parse ""
}
