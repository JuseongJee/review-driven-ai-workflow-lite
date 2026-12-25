#!/usr/bin/env bash
# fr_related_history.sh — FR 상세 파일이 처음 커밋된 뒤, 그 `- related files:` 경로를
# 바꾼 커밋이 있는지 git 이력으로 알려준다. "이미 해결된 FR 일 수 있다" 는 착수 전 신호다.
# 사용: bash fr_related_history.sh <fr-item-file> [--root <repo-root>] [--limit <n>]
#
# 출력 (stdout 첫 줄이 판독 줄, exit 0):
#   <파일>: 변경 N건 (기준 <short>..HEAD, 경로 M개[, submodule <경로> <short>..<short>][, 판정 불가 K개])
#       N>0 이면 다음 줄에 `  <short> <제목>`, submodule 의 커밋은 `  [<submodule>] <short> <제목>` (저장소마다 최대 limit 줄)
#   <파일>: 검사 대상 없음 (related files 가 비어 있음)
#   <파일>: 판정 불가 (<사유>)
#   세지 못한 경로는 끝에 `  판정 불가: <경로> — <사유>` 로 한 줄씩 낸다. 센 변경이 0건이고 세지 못한 경로가 있으면
#   첫 줄은 「변경 0건」 이 아니라 「판정 불가」 다.
# 판정 불가 사유: 값이 있는데 경로를 읽지 못함 / submodule 경로를 셀 수 없음 / 기준점 없음 / 이력 불완전(얕은 clone) /
#   git 실행 실패 / git 저장소가 아닙니다.
# exit 2 는 인자 오류와 입력 파일 부재·읽기 불가, 공용 규칙 파일을 읽지 못한 경우에 쓴다
# (check_fr_related_files_existence.sh 와 같은 계약).
#
# 이 출력은 참고 신호다. 신호만으로 FR 을 종결하거나 선별에서 제외하지 않는다.
# 판정은 사람이 한다.
#
# 경로를 읽는 규칙은 _fr_related_files.sh 에 있다. submodule 안의 경로는 바깥 저장소의 이력에 없으므로
# 그 submodule 저장소에서, 기준 커밋이 가리키던 gitlink 부터 지금 체크아웃된 커밋까지를 센다.
# 체크아웃이 HEAD 의 gitlink 를 담고 있지 않으면(git submodule update 를 하지 않음) 세지 않고 판정 불가로 둔다.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ME="fr_related_history.sh"
# shellcheck source=/dev/null
source "${SCRIPT_DIR}/_fr_related_files.sh" || { echo "${ME}: 공용 규칙 파일을 읽지 못했습니다: ${SCRIPT_DIR}/_fr_related_files.sh" >&2; exit 2; }

FR_FILE="${1:-}"
[[ $# -gt 0 ]] && shift
ROOT=""
LIMIT=5
while [[ $# -gt 0 ]]; do
  case "$1" in
    --root)
      case "${2-}" in
        ""|-?*) echo "${ME}: --root 에 값이 없습니다." >&2; exit 2 ;;
      esac
      ROOT="$2"; shift 2 ;;
    --limit)
      case "${2-}" in
        ""|*[!0-9]*|0) echo "${ME}: --limit 은 1 이상의 정수여야 합니다." >&2; exit 2 ;;
      esac
      LIMIT="$2"; shift 2 ;;
    *)
      echo "${ME}: 알 수 없는 인자: $1" >&2
      exit 2 ;;
  esac
done
[[ -n "$ROOT" ]] || ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

if [[ -z "$FR_FILE" || ! -f "$FR_FILE" ]]; then
  echo "${ME}: 입력 FR 파일이 없습니다: '${FR_FILE}'" >&2
  exit 2
fi
if [[ ! -r "$FR_FILE" ]]; then
  echo "${ME}: 입력 FR 파일을 읽을 수 없습니다: '${FR_FILE}'" >&2
  exit 2
fi

report() { printf '%s: %s\n' "$FR_FILE" "$1"; }

# 1) git 저장소·얕은 clone 검사 (한 번의 호출로 둘 다 읽는다)
if ! gitinfo="$(git -C "$ROOT" rev-parse --git-dir --is-shallow-repository 2>/dev/null)"; then
  report "판정 불가 (git 저장소가 아닙니다)"; exit 0
fi
if [[ "${gitinfo##*$'\n'}" == "true" ]]; then
  report "판정 불가 (이력 불완전 — 얕은 clone 입니다)"; exit 0
fi

# 2) related files 경로 추출
fr_related_read "$FR_FILE"
case "$FR_RELATED_STATE" in
  empty) report "검사 대상 없음 (related files 가 비어 있음)"; exit 0 ;;
  unread) report "판정 불가 (related files 에 값이 있지만 경로를 읽지 못함)"; exit 0 ;;
esac

# 3) 기준점: 상세 파일이 처음 추가된 커밋 (rename 을 따라간다)
root_abs="$(cd "$ROOT" && pwd -P)"
fr_dir="."
[[ "$FR_FILE" == */* ]] && fr_dir="${FR_FILE%/*}"
fr_dir="$(cd "$fr_dir" && pwd -P)"
fr_rel="${fr_dir#"${root_abs}"/}/${FR_FILE##*/}"
adds="$(git -C "$ROOT" log --follow --diff-filter=A --format=%H -- "$fr_rel" 2>/dev/null)" || {
  report "판정 불가 (git 실행 실패 — git log --follow)"; exit 0; }
adds="${adds%$'\n'}"
base_commit="${adds##*$'\n'}"
if [[ -z "$base_commit" ]]; then
  report "판정 불가 (기준점 없음 — 상세 파일이 HEAD 이력에 커밋되지 않았습니다)"; exit 0
fi

# 4) 경로를 바깥 저장소의 것과 submodule 의 것으로 나눈다
# 라우트 폴더의 [ ] 를 glob 으로 풀지 않도록 pathspec 을 글자 그대로 넘긴다.
export GIT_LITERAL_PATHSPECS=1
# gitlinks_r <저장소> <기준 커밋> — 기준 커밋이나 지금 인덱스에 있는 submodule 경로를 GITLINKS 에 담는다. git 실패면 1.
gitlinks_r() {
  local now then p
  GITLINKS=()
  now="$(git -C "$1" -c core.quotepath=off ls-files -s 2>/dev/null)" || return 1
  then="$(git -C "$1" -c core.quotepath=off ls-tree -r "$2" 2>/dev/null)" || return 1
  # LC_ALL=C: macOS sort -u 는 en_US.UTF-8 에서 이름의 한글만 다른 submodule 경로를 하나로 합친다.
  while IFS= read -r p; do [[ -z "$p" ]] || GITLINKS+=("$p"); done \
    <<< "$(printf '%s\n%s\n' "$now" "$then" | awk -F'\t' '/^160000 /{ print $2 }' | LC_ALL=C sort -u)"
}
# in_gitlink_r <경로> — GITLINKS 가운데 그 경로를 담은 submodule 을 REPLY 에 담는다. 없으면 1.
in_gitlink_r() {
  local l
  for l in ${GITLINKS[@]+"${GITLINKS[@]}"}; do
    [[ "${1%/}" != "$l" && "$1" != "$l"/* ]] || { REPLY="$l"; return 0; }
  done
  return 1
}
gitlinks_r "$ROOT" "$base_commit" || { report "판정 불가 (git 실행 실패 — submodule 목록)"; exit 0; }
SUBS=(${GITLINKS[@]+"${GITLINKS[@]}"})
OUTER=(); IN_SUB=()
for p in "${FR_RELATED_PATHS[@]}"; do
  if in_gitlink_r "$p"; then IN_SUB+=("$p"); else OUTER+=("$p"); fi
done

# 5) 집계
TOTAL=0; LIST=""; RANGES=""; UNDEC=0; UNDEC_LIST=""; UNDEC_WHY=""
undecided() { # undecided <사유> <경로...>
  local why="$1" p; shift
  [[ -n "$UNDEC_WHY" ]] || UNDEC_WHY="$why"
  for p in "$@"; do UNDEC=$((UNDEC + 1)); UNDEC_LIST="${UNDEC_LIST}  판정 불가: ${p} — ${why}"$'\n'; done
}
# tally <저장소> <기준> <목록 줄 앞머리> <경로...> — 건수와 커밋 목록을 더한다. git 실패면 1.
tally() {
  local repo="$1" from="$2" head="$3" n log; shift 3
  n="$(git -C "$repo" rev-list --count "${from}..HEAD" -- "$@" 2>/dev/null)" || return 1
  [[ "$n" -gt 0 ]] || return 0
  log="$(git -C "$repo" log --format='%h %s' -n "$LIMIT" "${from}..HEAD" -- "$@" 2>/dev/null)" || return 1
  TOTAL=$((TOTAL + n))
  while IFS= read -r line; do LIST="${LIST}  ${head}${line}"$'\n'; done <<< "$log"
}
# sub_base_r <submodule> — 등록 시점의 gitlink 커밋을 REPLY 에 담는다. 셀 수 없으면 사유를 담고 1.
sub_base_r() {
  local dir="${ROOT}/$1" ent now rc
  ent="$(git -C "$ROOT" ls-tree "$base_commit" -- "$1" 2>/dev/null)"
  [[ "$ent" == "160000 commit "* ]] || { REPLY="FR 등록 시점에 이 submodule 이 없었음"; return 1; }
  ent="${ent#160000 commit }"; ent="${ent%%$'\t'*}"
  # .git 이 없으면 git -C 가 바깥 저장소를 잡으므로 먼저 본다.
  [[ -e "${dir}/.git" ]] || { REPLY="submodule 이 체크아웃되지 않음"; return 1; }
  [[ "$(git -C "$dir" rev-parse --is-shallow-repository 2>/dev/null)" == false ]] \
    || { REPLY="submodule 이 얕은 clone 이거나 읽을 수 없음"; return 1; }
  # 바깥 저장소만 pull 하면 체크아웃이 뒤처져 새 변경이 빠진다. 체크아웃이 앞선 것은 빠지는 변경이 없으므로 그대로 센다.
  now="$(git -C "$ROOT" ls-tree HEAD -- "$1" 2>/dev/null)"
  [[ "$now" == "160000 commit "* ]] || { REPLY="지금 바깥 저장소에 이 submodule 이 없음"; return 1; }
  now="${now#160000 commit }"; now="${now%%$'\t'*}"
  git -C "$dir" merge-base --is-ancestor "$now" HEAD 2>/dev/null \
    || { REPLY="submodule 체크아웃에 바깥 저장소가 가리키는 커밋이 없음 — git submodule update 필요"; return 1; }
  git -C "$dir" merge-base --is-ancestor "$ent" HEAD 2>/dev/null; rc=$?
  case "$rc" in
    0) REPLY="$ent" ;;
    1) REPLY="지금 체크아웃된 커밋이 등록 시점 커밋에서 이어지지 않음"; return 1 ;;
    *) REPLY="등록 시점 커밋이 submodule 저장소에 없음"; return 1 ;;
  esac
}

if [[ ${#OUTER[@]} -gt 0 ]]; then
  tally "$ROOT" "$base_commit" "" "${OUTER[@]}" || { report "판정 불가 (git 실행 실패 — git rev-list·log)"; exit 0; }
fi
for sub in ${SUBS[@]+"${SUBS[@]}"}; do
  mine=(); rels=()
  for p in ${IN_SUB[@]+"${IN_SUB[@]}"}; do
    [[ "${p%/}" == "$sub" || "$p" == "$sub"/* ]] && mine+=("$p")
  done
  [[ ${#mine[@]} -gt 0 ]] || continue
  if ! sub_base_r "$sub"; then undecided "$REPLY" "${mine[@]}"; continue; fi
  from="$REPLY"
  if ! gitlinks_r "${ROOT}/${sub}" "$from"; then undecided "submodule 을 읽을 수 없음" "${mine[@]}"; continue; fi
  for p in "${mine[@]}"; do
    r="${p#"$sub"}"; r="${r#/}"
    if [[ -n "$r" ]] && in_gitlink_r "$r"; then undecided "submodule 안의 submodule" "$p"; else rels+=("${r:-.}"); fi
  done
  [[ ${#rels[@]} -gt 0 ]] || continue
  tally "${ROOT}/${sub}" "$from" "[${sub}] " "${rels[@]}" || { undecided "submodule 에서 git 실행 실패" "${mine[@]}"; continue; }
  RANGES="${RANGES}, submodule ${sub} ${from:0:8}..$(git -C "${ROOT}/${sub}" rev-parse --short=8 HEAD)"
done

if [[ "$TOTAL" -eq 0 && "$UNDEC" -gt 0 ]]; then
  report "판정 불가 (submodule 경로 — ${UNDEC_WHY})"
else
  [[ "$UNDEC" -eq 0 ]] || RANGES="${RANGES}, 판정 불가 ${UNDEC}개"
  report "변경 ${TOTAL}건 (기준 ${base_commit:0:8}..HEAD, 경로 ${#FR_RELATED_PATHS[@]}개${RANGES})"
fi
printf '%s%s' "$LIST" "$UNDEC_LIST"
exit 0
