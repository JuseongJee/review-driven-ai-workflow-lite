#!/usr/bin/env bash
# check_fr_related_files_existence.sh — 활성 FR 상세 파일의 `- related files:` 줄이
# 가리키는 저장소 상대 경로가 프로젝트 루트에 실재하는지 확인한다.
# 사용: bash check_fr_related_files_existence.sh <fr-item-file>... [--root <repo-root>]
#       파일을 여러 개 넘기면 파일별로 종전과 같은 출력을 내고, 한 파일이라도 실행 오류면
#       나머지를 모두 처리한 뒤 exit 2 로 끝낸다(뒤 파일 성공이 앞 오류를 덮지 않는다).
#
# 경로를 읽는 규칙은 _fr_related_files.sh 에 있다(fr_related_history.sh·pick.sh 와 같은 규칙).
# skill 문서 검사(check_skill_reference_existence.sh)의 규칙은 rd-workflow/ 아래만 받으므로 쓰지 않는다.
#
# 파서 로딩 검증(spec D7): source 실패, 함수 없음, 또는 함수 정의
# 전에 파서가 top-level에서 exit해 조기 종료됨 — 이 세 경우 모두 실행 오류(exit 2)
# 로 취급한다. 별도 서브프로세스에서 "성공 마커 출력"을 성공 조건으로 검증(probe)
# 하는 이유는, 파서가 조기 exit하면 그 자리에서 프로세스가 즉시 끝나 뒤이은
# declare -f 확인 자체가 실행되지 못한 채 무출력·exit 0(정상 신호)으로 위장되기
# 때문이다(Turn 002 F2 최초 발견, Turn 004 재개 — probe 방식 이전의 단순
# `if ! source ...` 로는 이 조기 종료 경로를 놓쳤다, 실측 재현). SCRIPT_DIR 는
# `bash -c` 코드 문자열에 이어붙이지 않고 위치 인자(`$1`)로 전달한다 — 문자열
# 이어붙이기는 설치 경로에 `$`·따옴표가 있으면 그 문자가 셸 코드로 재해석돼 정상
# 파서도 로딩 실패로 오판된다(Turn 006 F5, 실측 재현).
#
# 대상은 skill 문서 전체가 아니라 FR 상세 파일 1개의 `- related files:` 딱 한 줄이다.
# 그 줄이 없거나 값이 비었거나 "-" 면 "검사 대상 없음", 값이 있는데 경로를 하나도 읽지 못하면
# "판정 불가" 로 표시해 "전부 실재"(대상 N개 중 0개 부재)와 구분한다.
# 없는 경로가 submodule 안이고 그 submodule 이 체크아웃되지 않았거나 바깥 저장소가 가리키는 커밋보다 뒤처졌으면
# 부재가 아니라 판정 불가로 센다. 부재가 0개이고 판정 불가가 있으면 요약도 「판정 불가」 다.
#
# 종료 코드: 0 = 정상 실행(부재·대상없음 포함 신호는 hard fail 아님)
#            2 = 검사 자체가 성립하지 않음(입력 파일 부재·읽기 불가, 인자 오류,
#                --root 트리에 rd-workflow/ 부재, 파서 로딩 실패)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 파서 로딩을 별도 서브프로세스에서 먼저 검증한다(probe). source 대상이 함수 정의
# 전에 top-level에서 exit를 호출하면(파서 손상 등) 그 exit가 현재 프로세스를 그
# 자리에서 즉시 종료시켜, 뒤이은 declare -f 확인이 아예 실행되지 못한 채 무출력
# exit 0(정상 신호로 위장)이 된다(spec/plan review Turn 004 F2 재개, 실측 재현).
# "종료 코드가 0이 아니면 실패"가 아니라 "성공 마커가 찍혀야 성공"을 기준으로 삼아
# 이 조기 종료를 구조적으로 잡는다.
_probe_out="$(bash -c '
  source "$1/_fr_related_files.sh" || exit 2
  declare -f fr_related_read >/dev/null 2>&1 || exit 2
  echo __FR_RELATED_LOADED_OK__
' _ "$SCRIPT_DIR" 2>&1)"
_probe_rc=$?
if [[ "$_probe_rc" -ne 0 || "$_probe_out" != *"__FR_RELATED_LOADED_OK__"* ]]; then
  echo "check_fr_related_files_existence.sh: 공용 파서 로딩 실패: ${SCRIPT_DIR}/_fr_related_files.sh" >&2
  exit 2
fi
source "${SCRIPT_DIR}/_fr_related_files.sh"

FR_FILES=("${1:-}")
[[ $# -gt 0 ]] && shift
ROOT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --root)
      case "${2-}" in
        ""|-?*)
          echo "check_fr_related_files_existence.sh: --root 에 값이 없습니다." >&2
          exit 2 ;;
      esac
      ROOT="$2"; shift 2 ;;
    -?*)
      echo "check_fr_related_files_existence.sh: 알 수 없는 인자: $1" >&2
      exit 2 ;;
    *) FR_FILES+=("$1"); shift ;;
  esac
done
[[ -n "$ROOT" ]] || ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

# _frrel_sub_undecided_r <경로> — 없는 경로가 갱신되지 않은 submodule 안이면 사유를 REPLY 에 담고 0, 아니면 1.
# submodule 안의 submodule 도 따라 들어간다. 뒤처진 체크아웃을 git add 하면 인덱스는 옛 커밋이 되므로 HEAD 의 gitlink 를 본다.
_frrel_sub_undecided_r() {
  local repo="$ROOT" rest="$1" mode type sha link found
  while :; do
    found=""
    while read -r mode type sha link; do
      [[ "$rest" == "$link"/* ]] && { found="$link"; break; }
    done <<< "$(git -C "$repo" -c core.quotepath=off ls-tree -r HEAD 2>/dev/null | grep '^160000 ')"
    [[ -n "$found" ]] || return 1
    repo="${repo}/${found}"; rest="${rest#"$found"/}"
    # .git 이 없으면 git -C 가 바깥 저장소를 잡으므로 먼저 본다.
    [[ -e "${repo}/.git" ]] || { REPLY="submodule 이 체크아웃되지 않음"; return 0; }
    git -C "$repo" merge-base --is-ancestor "$sha" HEAD 2>/dev/null \
      || { REPLY="submodule 체크아웃에 바깥 저장소가 가리키는 커밋이 없음 — git submodule update 필요"; return 0; }
  done
}

ROOT_CHECKED=0
# _frrel_check_one <file> — 파일 하나를 검사한다. 0 정상, 2 그 파일의 실행 오류.
# 기준 루트 오류는 파일과 무관하므로 그 자리에서 exit 2 한다(첫 읽을 수 있는 파일에서
# 확인 — 단일 파일 호출의 오류 우선순위 「파일 부재 → 루트 부재」 를 그대로 둔다).
_frrel_check_one() {
  local FR_FILE="$1" TOTAL=0 WARN=0 UNDEC=0 WHY="" tok
  if [[ -z "$FR_FILE" || ! -f "$FR_FILE" ]]; then
    echo "check_fr_related_files_existence.sh: 입력 FR 파일이 없습니다: '${FR_FILE}'" >&2
    return 2
  fi
  if [[ ! -r "$FR_FILE" ]]; then
    echo "check_fr_related_files_existence.sh: 입력 FR 파일을 읽을 수 없습니다: '${FR_FILE}'" >&2
    return 2
  fi
  if [[ "$ROOT_CHECKED" -eq 0 ]]; then
    if [[ ! -d "${ROOT}/rd-workflow" ]]; then
      echo "check_fr_related_files_existence.sh: 기준 루트에 rd-workflow/ 가 없습니다: '${ROOT}'" >&2
      exit 2
    fi
    ROOT_CHECKED=1
  fi
  fr_related_read "$FR_FILE"
  case "$FR_RELATED_STATE" in
    empty) echo "${FR_FILE}: 검사 대상 없음 (related files 가 비어 있음)"; return 0 ;;
    unread) echo "${FR_FILE}: 판정 불가 (related files 에 값이 있지만 경로를 읽지 못해 존재를 판정하지 못함)"; return 0 ;;
  esac
  for tok in "${FR_RELATED_PATHS[@]}"; do
    TOTAL=$((TOTAL + 1))
    [[ ! -e "${ROOT}/${tok}" ]] || continue
    if _frrel_sub_undecided_r "$tok"; then
      UNDEC=$((UNDEC + 1)); WHY="${WHY:-$REPLY}"
      echo "${FR_FILE}:${FR_RELATED_LINENO}: 판정 불가 — ${tok} (${REPLY})" >&2
    else
      WARN=$((WARN + 1))
      echo "${FR_FILE}:${FR_RELATED_LINENO}: 참조 경로 없음 — ${tok}" >&2
    fi
  done
  if [[ "$WARN" -eq 0 && "$UNDEC" -gt 0 ]]; then
    echo "${FR_FILE}: 판정 불가 (submodule 경로 ${UNDEC}개 — ${WHY})"
  elif [[ "$UNDEC" -gt 0 ]]; then
    echo "${FR_FILE}: 대상 ${TOTAL}개 중 ${WARN}개 부재, 판정 불가 ${UNDEC}개"
  else
    echo "${FR_FILE}: 대상 ${TOTAL}개 중 ${WARN}개 부재"
  fi
}

rc=0
for f in "${FR_FILES[@]}"; do
  _frrel_check_one "$f" || rc=2
done
exit "$rc"
