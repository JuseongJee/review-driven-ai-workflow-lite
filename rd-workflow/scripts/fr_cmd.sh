#!/usr/bin/env bash
# fr_cmd.sh — /fr 하위 명령에서 결과가 정해진 처리를 한 번 호출로 한다.
#
# 판단이 필요한 일(제목·요약 만들기, 우선순위 평가, 재평가 조건 묻기, dropped 사유 적기)은 skill 문서가
# 모델에 맡기고, 이 스크립트는 그 결과를 받아 정해진 처리만 한다. 호출은 skill 문서(claude_skills/fr/)가 안내한다.
#
# 하위 명령 (모두 --root <ROOT> 를 받는다. 생략하면 이 스크립트가 놓인 설치의 프로젝트 루트):
#   list                                  /fr list 출력 전체(두 구역 표, 경고·set-aside·판독 불가 줄). 읽기 전용
#   add --title <short-title> [옵션]      stdin 의 필드로 FR 등록(중복·머리행 검사, 캡처, 상세, 인덱스 행, 등록 커밋)
#   status <short-title> <new-status>     상태 전이(인덱스 행 변경·삭제·복원, 상세 status, 캡처 이동, 선점 해제)
#   park [--check] <short-title> [--revisit <조건>]   parked 로 이동(--check 는 검사만)
#   archive                               인덱스의 종료 상태 행 일괄 삭제 + fr 캡처 이동
#   pri collect                           활성 항목의 현재 우선순위·착수 판정·summary·why·related context 출력
#   pri apply                             stdin 의 "<short-title> <P1|P2|P3|-> <근거>" 줄을 인덱스에 한 번에 반영
#   index-row                             인덱스 행 추가(환경 변수 FR_DATE … FR_GITHUB, FR_MODE=check 면 머리행 검사만)
#   index-migrate                         관계 칸이 없는 옛 머리행을 이관(이미 있으면 불변)
#   usage                                 /fr 사용법 출력
#
# 종료 코드: 0 정상 / 1 처리 거부·실패(메시지 참조) / 2 사용법 오류·실행 불가 / 3 인덱스 머리행 검사 실패 /
#           4 인덱스 잠금 실패. index-row·index-migrate 는 옛 문서 블록의 코드(0·1·3·4)를 그대로 쓴다.
#
# 인덱스 표: "## 인덱스" 아래 처음 나오는 이어진 "|" 줄 묶음이 표다(머리행·구분선·행). 칸은 머리행 이름으로 찾는다.
# 셀 안의 "\|" 는 구분자가 아니다. 쓰기는 "<파일>.lock" 폴더 잠금 + 같은 폴더의 임시 파일 + mv 로 한다.
# bash 3.2·BSD awk 에서 동작한다.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
. "${SCRIPT_DIR}/_fr_status.sh"

CMD="${1:-}"
[ "$#" -gt 0 ] && shift

ROOT=""
ARGS=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --root)
      case "${2-}" in
        "") echo "fr_cmd.sh: --root 에 값이 없습니다." >&2; exit 2 ;;
      esac
      ROOT="$2"; shift 2 ;;
    *) ARGS+=("$1"); shift ;;
  esac
done
[ -n "$ROOT" ] || ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
set -- ${ARGS[@]+"${ARGS[@]}"}

BACKLOG="${ROOT}/rd-workflow-workspace/backlog"
FRC_INDEX="${BACKLOG}/FUTURE_REQUESTS.md"
FRC_PARKED="${BACKLOG}/FUTURE_REQUESTS_PARKED.md"
FRC_ITEMS="${BACKLOG}/items"
FRC_TMP=""
frc_cleanup() { [ -n "$FRC_TMP" ] && rm -rf "$FRC_TMP"; return 0; }
trap frc_cleanup EXIT
frc_tmpdir() {
  [ -n "$FRC_TMP" ] && return 0
  FRC_TMP="$(mktemp -d)" || { echo "fr_cmd.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 2; }
}

# ---------------------------------------------------------------- 표 읽기 (awk 공용 부분)
# 본문 규칙이 표를 읽어 둔다: H[칸 이름]=칸 번호, nh=칸 수, nr=행 수, R[행,칸]=셀, RL[행]=줄 번호, L[줄]=원문.
# HL=머리행 줄, DL=구분선 줄, LAST=표의 마지막 줄. 표가 없으면 HL 이 0 이다.
FRC_AWK_LIB='
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function cells(line, c,   l, n, i) {
  l = line; gsub(/\\\|/, "\001", l)
  n = split(l, c, "|")
  for (i = 2; i < n; i++) { c[i - 1] = trim(c[i]); gsub(/\001/, "\\|", c[i - 1]) }
  return (n < 2) ? 0 : n - 2
}
function esc(s) { gsub(/\\\|/, "\001", s); gsub(/\|/, "\\|", s); gsub(/\001/, "\\|", s); return s }
function col(r, name) { return (name in H) ? R[r, H[name]] : "" }
# setcell — 줄의 pos 번째 칸만 바꾸고 나머지 칸의 바이트는 그대로 둔다.
function setcell(line, pos, val,   l, n, a, i, out) {
  l = line; gsub(/\\\|/, "\001", l)
  n = split(l, a, "|")
  a[pos + 1] = " " val " "
  out = a[1]
  for (i = 2; i <= n; i++) out = out "|" a[i]
  gsub(/\001/, "\\|", out)
  return out
}
function stem_of(r,   d) {
  d = col(r, "상세")
  if (match(d, /\(items\/[^)]*\.md\)/)) return substr(d, RSTART + 7, RLENGTH - 11)
  return col(r, "날짜") "-" col(r, "제목")
}
{ L[NR] = $0 }
/^## 인덱스/ && !frc_sec { frc_sec = 1; next }
/^## / && frc_sec == 1 && frc_n == 0 { frc_sec = 3 }
frc_sec == 1 && /^\|/ {
  frc_n++
  if (frc_n == 1) { HL = NR; nh = cells($0, frc_c); for (frc_i = 1; frc_i <= nh; frc_i++) H[frc_c[frc_i]] = frc_i }
  else if (frc_n == 2) DL = NR
  else { nr++; RL[nr] = NR; frc_k = cells($0, frc_c); for (frc_i = 1; frc_i <= frc_k; frc_i++) R[nr, frc_i] = frc_c[frc_i] }
  LAST = NR
  next
}
frc_sec == 1 && frc_n > 0 { frc_sec = 2 }
'

# frc_awk <파일> <END 프로그램> [awk 인자...] — 표를 읽은 뒤 END 프로그램을 돌린다.
#   LC_ALL=C: macOS awk 는 en_US.UTF-8 에서 서로 다른 한글을 == 로 같다고 하므로 제목·상태 칸을 바이트로 비교한다.
frc_awk() {
  local f="$1" prog="$2"; shift 2
  LC_ALL=C awk "$@" "${FRC_AWK_LIB}${prog}" "$f"
}

# frc_lock <파일> <하던 일> — index-row 와 같은 폴더 잠금. 10초 안에 못 잡으면 rc 4.
frc_lock() {
  local tries=0
  until mkdir "$1.lock" 2>/dev/null; do
    tries=$((tries + 1))
    if [ "$tries" -ge 50 ]; then
      echo "$2 실패: 다른 명령이 인덱스를 쓰고 있습니다($1.lock). 다음 조치: 잠시 뒤 다시 실행하십시오. 진행 중인 명령이 없는데 계속 실패하면 그 폴더를 지운 뒤 다시 실행하십시오. 아무것도 쓰지 않았습니다." >&2
      return 4
    fi
    sleep 0.2
  done
  return 0
}

# frc_rewrite <파일> <하던 일> <END 프로그램> — 잠금을 잡고 awk 출력으로 파일을 바꾼다. awk 가 0 이 아니면 쓰지 않는다.
frc_rewrite() {
  local f="$1" what="$2" prog="$3" out rc=0
  frc_lock "$f" "$what" || return 4
  out="$(mktemp "$f.XXXXXX")" || { echo "$what 실패: 임시 파일을 만들지 못했습니다. 다음 조치: 인덱스 폴더의 쓰기 권한을 확인한 뒤 다시 실행하십시오. 아무것도 쓰지 않았습니다." >&2; rmdir "$f.lock"; return 1; }
  LC_ALL=C awk "${FRC_AWK_LIB}${prog}" "$f" > "$out"; rc=$?
  if [ "$rc" -eq 0 ]; then mv "$out" "$f" || { rc=$?; rm -f "$out"; }; else rm -f "$out"; fi
  rmdir "$f.lock"
  return "$rc"
}

# 제목이 FRC_TITLES(줄마다 하나)에 있는 행을 지운다. 지운 행 수가 FRC_EXPECT 와 다르면 쓰지 않는다(rc 5).
FRC_DEL_PROG='
END {
  n = split(ENVIRON["FRC_TITLES"], t, "\n")
  for (i = 1; i <= n; i++) if (t[i] != "") want[t[i]] = 1
  for (r = 1; r <= nr; r++) if (col(r, "제목") in want) { del[RL[r]] = 1; cnt++ }
  if (cnt != ENVIRON["FRC_EXPECT"] + 0) exit 5
  for (i = 1; i <= NR; i++) if (!(i in del)) print L[i]
}'

# 제목이 FRC_TITLE 인 행의 FRC_COL 칸을 FRC_VAL 로 바꾼다. 행이 정확히 하나가 아니거나 칸이 없으면 쓰지 않는다(rc 5).
FRC_SETCOL_PROG='
END {
  c = ENVIRON["FRC_COL"]
  if (!(c in H)) exit 5
  for (r = 1; r <= nr; r++) if (col(r, "제목") == ENVIRON["FRC_TITLE"]) { hit = r; cnt++ }
  if (cnt != 1) exit 5
  L[RL[hit]] = setcell(L[RL[hit]], H[c], esc(ENVIRON["FRC_VAL"]))
  for (i = 1; i <= NR; i++) print L[i]
}'

# frc_row_info <파일> <제목> — 그 제목의 행을 "<행 수>\034<상태>\034<날짜>\034<stem>\034<요약>\034<상세 칸>" 한 줄로 낸다(표가 없으면 행 수 0).
frc_row_info() {
  FRC_TITLE="$2" frc_awk "$1" '
    END {
      for (r = 1; r <= nr; r++) if (col(r, "제목") == ENVIRON["FRC_TITLE"]) { hit = r; cnt++ }
      if (cnt == 0) { printf "0\034\034\034\034\034\n"; exit }
      printf "%d\034%s\034%s\034%s\034%s\034%s\n", cnt, col(hit, "상태"), col(hit, "날짜"), stem_of(hit), col(hit, "요약"), col(hit, "상세")
    }'
}

# ---------------------------------------------------------------- 상세 파일

# frc_detail_field <파일> <키> — 첫 "- <키>:" 줄의 값(앞뒤 공백 제거). 없으면 빈 값.
frc_detail_field() {
  FRC_KEY="$2" awk '
    BEGIN { k = "- " ENVIRON["FRC_KEY"] ":" }
    index($0, k) == 1 { v = substr($0, length(k) + 1); sub(/^[ \t]+/, "", v); sub(/[ \t\r]+$/, "", v); print v; exit }' "$1"
}

# frc_detail_status <파일> — _fr_status.sh 규칙으로 읽은 status 값(읽지 못하면 빈 값).
frc_detail_status() {
  fr_status_scan "$1" | awk -F'\034' 'NR == 1 { print $2 }'
}

# frc_detail_write <파일> <새 내용 파일> — 원래 inode 에 써서 권한·심링크를 지킨다. 끝 개행이 없던 파일은 없는 채로 둔다.
frc_detail_write() {
  local body
  if [ -s "$1" ] && [ -n "$(tail -c1 "$1")" ]; then
    body="$(cat "$2")" || return 1
    printf '%s' "$body" > "$1" || return 1
  else
    cat "$2" > "$1" || return 1
  fi
}

# frc_detail_set_status <파일> <새 status> [<키> <값>] — status 줄을 "- status: <값>" 으로 바꾼다.
#   대상 줄은 rd task fr-done 과 같다: 첫 "- status:" 줄, 없으면 값을 준 "- 상태:" 줄. 값 뒤에 덧붙은 글은 "- status note:" 줄로 옮긴다.
#   키를 주면 "- <키>:" 줄도 바꾼다(없으면 status 줄 아래에 넣는다). 대상 줄이 없으면 rc 1.
#   awaiting-merge 줄은 첫 "## " 제목 앞에서만 찾는다 — 그 뒤에는 /fr take 가 옮긴 Issue 원문이 있을 수 있다.
frc_detail_set_status() {
  local f="$1" want="$2" out has=0
  [ "$#" -ge 4 ] && has=1
  frc_tmpdir
  out="${FRC_TMP}/detail.new"
  fr_status_awk_vars
  FRC_WANT="$want" FRC_KEY="${3-}" FRC_VAL="${4-}" FRC_HAS_KEY="$has" \
  awk "${FR_STATUS_AWK_ARGS[@]}" "$FR_STATUS_AWK"'
    BEGIN { frs_init(); frs_reset(); has = ENVIRON["FRC_HAS_KEY"] + 0; key = "- " ENVIRON["FRC_KEY"] ":"; head = (ENVIRON["FRC_KEY"] == "awaiting-merge") }
    /^## / { body = 1 }
    { L[NR] = $0; frs_feed($0, NR); if (has && !kl && !(head && body) && index($0, key) == 1) kl = NR }
    END {
      tgt = frs_status_line(); if (tgt == 0) tgt = frs_src_line()
      if (tgt == 0) exit 1
      raw = frs_src_raw(); tok = frs_value()
      note = ""
      if (frs_src_line() == tgt && raw != tok) { note = substr(raw, length(tok) + 1); sub(/^[ \t]+/, "", note) }
      for (i = 1; i <= NR; i++) {
        if (i == tgt) {
          print "- status: " ENVIRON["FRC_WANT"]
          if (note != "") print "- status note: " note
          if (has && !kl) print key " " ENVIRON["FRC_VAL"]
          continue
        }
        if (has && i == kl) { print key " " ENVIRON["FRC_VAL"]; continue }
        print L[i]
      }
    }' "$f" > "$out" || return 1
  frc_detail_write "$f" "$out"
}

# ---------------------------------------------------------------- 관계 칸·요약 앞머리 (add.md 6-c)

frc_valid_stem() {
  case "$1" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-*) ;;
    *) return 1 ;;
  esac
  case "${1:11}" in
    ""|*[!a-z0-9-]*) return 1 ;;
  esac
  return 0
}

# frc_relation <depends-on 값> <series 값> — 결과를 FRC_REL(관계 칸)·FRC_PREFIX_DEPS(선행 short-title 을 "·" 로 이은 것)·
#   FRC_DEP_CSV(선행 stem 을 "," 로 이은 것)·FRC_SERIES_NAME·FRC_SERIES_NM 에 둔다. 형식이 틀리면 사유를 stderr 에 내고 rc 1.
frc_relation() {
  local deps="$1" series="$2" one rest dep_csv="" shorts=""
  FRC_REL="-"; FRC_PREFIX_DEPS=""; FRC_SERIES_NAME=""; FRC_SERIES_NM=""; FRC_DEP_CSV=""
  case "$deps" in ""|-) deps="" ;; esac
  case "$series" in ""|-) series="" ;; esac
  rest="$deps"
  while [ -n "$rest" ]; do
    case "$rest" in *,*) one="${rest%%,*}"; rest="${rest#*,}" ;; *) one="$rest"; rest="" ;; esac
    one="${one#"${one%%[![:space:]]*}"}"; one="${one%"${one##*[![:space:]]}"}"
    [ -n "$one" ] || continue
    frc_valid_stem "$one" || { echo "depends-on 값이 FR stem(YYYY-MM-DD-short-title) 이 아닙니다: ${one}" >&2; return 1; }
    dep_csv="${dep_csv}${dep_csv:+,}${one}"
    shorts="${shorts}${shorts:+·}${one:11}"
  done
  if [ -n "$series" ]; then
    case "$series" in
      *" #"[0-9]*/[0-9]*) ;;
      *) echo "series 값 형식이 \"<name> #N/M\" 이 아닙니다: ${series}" >&2; return 1 ;;
    esac
    FRC_SERIES_NAME="${series%% #*}"; FRC_SERIES_NM="${series##* #}"
    case "$FRC_SERIES_NAME" in ""|*[!a-z0-9-]*) echo "series 이름은 영문 소문자·숫자·'-' 만 씁니다: ${FRC_SERIES_NAME}" >&2; return 1 ;; esac
    case "$FRC_SERIES_NM" in *[!0-9/]*|/*|*/|*/*/*) echo "series 번호 형식이 N/M 이 아닙니다: ${FRC_SERIES_NM}" >&2; return 1 ;; esac
  fi
  FRC_PREFIX_DEPS="$shorts"; FRC_DEP_CSV="$dep_csv"
  if [ -n "$FRC_SERIES_NAME" ] && [ -n "$dep_csv" ]; then FRC_REL="series:${FRC_SERIES_NAME}#${FRC_SERIES_NM}; dep:${dep_csv}"
  elif [ -n "$FRC_SERIES_NAME" ]; then FRC_REL="series:${FRC_SERIES_NAME}#${FRC_SERIES_NM}"
  elif [ -n "$dep_csv" ]; then FRC_REL="dep:${dep_csv}"
  fi
  return 0
}

# frc_series_label <name> — 같은 시리즈의 인덱스 행이 이미 쓰는 표시명. 없으면 name.
frc_series_label() {
  local found=""
  [ -f "$FRC_INDEX" ] && found="$(FRC_NAME="$1" frc_awk "$FRC_INDEX" '
    END {
      key = "series:" ENVIRON["FRC_NAME"] "#"
      for (r = 1; r <= nr; r++) {
        if (index(col(r, "관계"), key) == 0) continue
        s = col(r, "요약")
        if (index(s, "**[") != 1) continue
        s = substr(s, 4)
        if (match(s, / [0-9]+\/[0-9]+/)) { print substr(s, 1, RSTART - 1); exit }
      }
    }')"
  printf '%s' "${found:-$1}"
}

# frc_index_summary <summary> <표시명> — 인덱스 요약 칸 값(앞머리 포함)을 FRC_IDX_SUMMARY 에 둔다. frc_relation 뒤에 부른다.
#   이미 앞머리("**[")로 시작하는 요약은 그대로 둔다. 표시명이 비면 같은 시리즈의 기존 행에서 찾는다.
frc_index_summary() {
  local sm="$1" label="$2" head=""
  FRC_IDX_SUMMARY="$sm"
  [ "$FRC_REL" != "-" ] || return 0
  case "$sm" in "**["*) return 0 ;; esac
  if [ -n "$FRC_SERIES_NAME" ]; then
    [ -n "$label" ] || label="$(frc_series_label "$FRC_SERIES_NAME")"
    head="${label} ${FRC_SERIES_NM}"
  fi
  if [ -n "$FRC_PREFIX_DEPS" ]; then head="${head}${head:+ · }선행: ${FRC_PREFIX_DEPS}"; fi
  FRC_IDX_SUMMARY="**[${head}]** ${sm}"
}

# ---------------------------------------------------------------- index-migrate · index-row
# 아래 두 함수의 본문은 옛 add.md 6-a·6-b 의 bash 블록을 그대로 옮긴 것이다(INDEX 기본값만 이 설치의 인덱스 경로).
# 환경 변수 INDEX 로 대상 파일을 바꿀 수 있다. 종료 코드와 안내 문구는 옮기기 전과 같다.

# index-migrate — 머리행에 관계 칸이 없으면 우선순위 칸 바로 뒤에 넣고 기존 행의 관계를 - 로 채운다. 이미 있으면 불변.
#   rc 0 정상(불변 포함) / 1 임시 파일 실패 / 3 우선순위 칸 없음 / 4 잠금 실패.
cmd_index_migrate() {
  local rc LOCK OUT tries
  INDEX=${INDEX:-$FRC_INDEX}
  rc=0; LOCK=""; OUT=""
  tries=0
  until mkdir "$INDEX.lock" 2>/dev/null; do
    tries=$((tries + 1))
    if [ "$tries" -ge 50 ]; then
      echo "인덱스 이관 실패: 다른 등록이 인덱스를 쓰고 있습니다($INDEX.lock). 다음 조치: 잠시 뒤 다시 실행하십시오. 진행 중인 등록이 없는데 계속 실패하면 그 폴더를 지운 뒤 다시 실행하십시오. 아무것도 쓰지 않았습니다." >&2
      rc=4; break
    fi
    sleep 0.2
  done
  [ "$rc" -eq 0 ] && LOCK="$INDEX.lock"
  [ "$rc" -eq 0 ] && { OUT="$(mktemp "$INDEX.XXXXXX")" || { echo "인덱스 이관 실패: 임시 파일을 만들지 못했습니다. 다음 조치: 인덱스 폴더의 쓰기 권한을 확인한 뒤 다시 실행하십시오. 아무것도 쓰지 않았습니다." >&2; rc=1; }; }
  if [ "$rc" -eq 0 ]; then
  LC_ALL=C awk '
  function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
  function ins(line, val,   head, tail) {
    if (match(line, RX) == 0) return line
    head = substr(line, 1, RSTART - 1); tail = substr(line, RSTART)
    return head "|" val tail
  }
  /^## 인덱스/ { sec = 1 }
  sec && /^\|/ {
    n++
    if (n == 1) {
      if (index($0, "| 관계 |") > 0) skip = 1
      else {
        cnt = split($0, h, /\|/); pos = 0
        for (i = 2; i < cnt; i++) if (trim(h[i]) == "우선순위") pos = i
        if (pos == 0) { print "우선순위 칸을 찾지 못했습니다 — 이관을 중단합니다." > "/dev/stderr"; exit 3 }
        RX = "\\|"
        for (i = pos; i < cnt - 1; i++) RX = RX "[^|]*\\|"
        RX = RX "[ \t]*$"
      }
    }
    if (!skip) {
      if (n == 1) { print ins($0, " 관계 "); next }
      if (n == 2) { print ins($0, "------"); next }
      print ins($0, " - "); next
    }
  }
  { print }
  ' "$INDEX" > "$OUT"; rc=$?
  if [ "$rc" -eq 0 ] && ! cmp -s "$OUT" "$INDEX"; then mv "$OUT" "$INDEX" || { rc=$?; rm -f "$OUT"; }; else rm -f "$OUT"; fi
  fi
  [ -n "$LOCK" ] && rmdir "$LOCK"
  (exit "$rc")
}

# index-row — 머리행의 칸 이름마다 FR_DATE·FR_TITLE·FR_SUMMARY·FR_KIND·FR_STATUS·FR_PRIORITY·FR_RELATION·FR_GITHUB 값을 넣어 표 끝에 행을 쓴다.
#   값이 비면 - 가 들어가고 값의 | 는 \| 로 바꾼다(이미 \| 인 것은 그대로). FR_MODE=check 면 머리행 검사만 하고 쓰지 않는다.
#   머리행 검사: 머리행·구분선 있음 / 칸 이름이 9개(날짜·제목·요약·종류·상태·우선순위·관계·GitHub·상세) 중 하나 / 상세 칸 있음 /
#   관계 칸이 없으면 우선순위 칸 있음. rc 0 정상 / 1 임시 파일 실패 / 3 머리행 검사 실패 / 4 잠금 실패.
cmd_index_row() {
  local rc OUT LOCK tries
  INDEX=${INDEX:-$FRC_INDEX}
  rc=0; OUT=/dev/null; LOCK=""
  if [ "${FR_MODE:-}" != check ]; then
    tries=0
    until mkdir "$INDEX.lock" 2>/dev/null; do
      tries=$((tries + 1))
      if [ "$tries" -ge 50 ]; then
        echo "인덱스 행 추가 실패: 다른 등록이 인덱스를 쓰고 있습니다($INDEX.lock). 다음 조치: 잠시 뒤 다시 실행하십시오. 진행 중인 등록이 없는데 계속 실패하면 그 폴더를 지운 뒤 다시 실행하십시오. 아무것도 쓰지 않았습니다." >&2
        rc=4; break
      fi
      sleep 0.2
    done
    [ "$rc" -eq 0 ] && LOCK="$INDEX.lock"
    [ "$rc" -eq 0 ] && { OUT="$(mktemp "$INDEX.XXXXXX")" || { echo "인덱스 행 추가 실패: 임시 파일을 만들지 못했습니다. 다음 조치: 인덱스 폴더의 쓰기 권한을 확인한 뒤 다시 실행하십시오. 아무것도 쓰지 않았습니다." >&2; rc=1; }; }
  fi
  if [ "$rc" -eq 0 ]; then
  awk '
  function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
  function esc(s) { gsub(/\\\|/, "\001", s); gsub(/\|/, "\\|", s); gsub(/\001/, "\\|", s); return s }
  function fail(why, fix) {
    print "인덱스 머리행 검사 실패: " why ". 다음 조치: " fix ". 아무것도 쓰지 않았습니다." > "/dev/stderr"
    bad = 1; exit 3
  }
  function validate(   i, nm, has) {
    if (n < 2 || dv !~ /^\|[ \t]*:?-/) fail("## 인덱스 아래에서 머리행과 구분선을 찾지 못했습니다", "표 머리행과 구분선을 만든 뒤 다시 실행하십시오")
    for (i = 2; i < hc; i++) {
      nm = trim(h[i])
      if (!(nm in VAL)) fail("알 수 없는 칸이 있습니다: " nm, "그 칸을 지우거나 날짜·제목·요약·종류·상태·우선순위·관계·GitHub·상세 중 하나로 바꾼 뒤 다시 실행하십시오")
      has[nm] = 1
    }
    if (!("상세" in has)) fail("상세 칸이 없습니다", "상세 칸을 추가한 뒤 다시 실행하십시오")
    if (!("관계" in has) && !("우선순위" in has)) fail("우선순위 칸이 없습니다", "우선순위 칸을 추가한 뒤 다시 실행하십시오")
  }
  function build(   i, v, out) {
    out = "|"
    for (i = 2; i < hc; i++) { v = VAL[trim(h[i])]; out = out " " (v == "" ? "-" : esc(v)) " |" }
    return out
  }
  BEGIN {
    VAL["날짜"] = ENVIRON["FR_DATE"]; VAL["제목"] = ENVIRON["FR_TITLE"]; VAL["요약"] = ENVIRON["FR_SUMMARY"]
    VAL["종류"] = ENVIRON["FR_KIND"]; VAL["상태"] = ENVIRON["FR_STATUS"]; VAL["우선순위"] = ENVIRON["FR_PRIORITY"]
    VAL["관계"] = ENVIRON["FR_RELATION"]; VAL["GitHub"] = ENVIRON["FR_GITHUB"]
    VAL["상세"] = "[상세](items/" ENVIRON["FR_DATE"] "-" ENVIRON["FR_TITLE"] ".md)"
  }
  /^## 인덱스/ { sec = 1; print; next }
  /^## / && sec == 1 && n == 0 { sec = 3 }
  sec == 1 && /^\|/ { n++; if (n == 1) hc = split($0, h, /\|/); if (n == 2) dv = $0; print; next }
  sec == 1 && n > 0 { validate(); print build(); done = 1; sec = 2 }
  { print }
  END {
    if (bad) exit 3
    if (!done) { validate(); print build() }
  }
  ' "$INDEX" > "$OUT"; rc=$?
  if [ "$OUT" != /dev/null ]; then
    if [ "$rc" -eq 0 ]; then mv "$OUT" "$INDEX" || { rc=$?; rm -f "$OUT"; }; else rm -f "$OUT"; fi
  fi
  fi
  [ -n "$LOCK" ] && rmdir "$LOCK"
  (exit "$rc")
}

# ---------------------------------------------------------------- list

FRC_LIST_PROG='
function prank(p) { return (p == "P1") ? 1 : (p == "P2") ? 2 : (p == "P3") ? 3 : 4 }
# 판정 값의 선행 stem 목록을 short-title 목록으로 바꾼다(앞 11자 YYYY-MM-DD- 를 뗀다).
function shorts(list,   n, a, i, out) {
  n = split(list, a, ","); out = ""
  for (i = 1; i <= n; i++) out = out (i > 1 ? ", " : "") substr(a[i], 12)
  return out
}
function start_cell(r,   v) {
  if (STEM[r] in IP) return "진행 중(" IP[STEM[r]] ")"
  if (!rd_ok) return "-"
  v = VER[r]
  if (v == "ready") return "착수 가능"
  if (index(v, "waiting:") == 1) return "대기(선행: " shorts(substr(v, 9)) ")"
  if (index(v, "check:") == 1) return "확인 필요(선행 dropped: " shorts(substr(v, 7)) ")"
  if (index(v, "error:") == 1) return "오류(" substr(v, 7) ")"
  return v
}
# 행 a 가 행 b 보다 앞인가: 우선순위(P1 → P2 → P3 → -) → 날짜 오름차순 → 인덱스에 적힌 순서.
function less(a, b) {
  if (PR[a] != PR[b]) return PR[a] < PR[b]
  if (DT[a] != DT[b]) return (DT[a] "") < (DT[b] "")
  return a < b
}
function sort_rows(arr, n,   i, j, t) {
  for (i = 2; i <= n; i++) {
    t = arr[i]; j = i - 1
    while (j >= 1 && less(t, arr[j])) { arr[j + 1] = arr[j]; j-- }
    arr[j + 1] = t
  }
}
# 시리즈 블록 안의 순서: N 오름차순.
function sort_series(arr, n,   i, j, t) {
  for (i = 2; i <= n; i++) {
    t = arr[i]; j = i - 1
    while (j >= 1 && (SNUM[t] < SNUM[arr[j]] || (SNUM[t] == SNUM[arr[j]] && less(t, arr[j])))) { arr[j + 1] = arr[j]; j-- }
    arr[j + 1] = t
  }
}
# 요약 칸은 SUMMARY_MAX 문자에서 자르고 끝에 … 를 붙인다. awk 가 바이트 단위(macOS awk·mawk)면 UTF-8 이어지는
# 바이트(0x80–0xBF)를 빼고 세어 글자 경계에서 자른다. 잘린 끝의 \ 는 다음 칸 구분자를 가리지 않게 뗀다.
function cut_init(   i) {
  CHARMODE = (length("가") == 1)
  if (!CHARMODE) for (i = 128; i < 192; i++) CONT[sprintf("%c", i)] = 1
}
function cut(s, n,   i, len, out) {
  if (CHARMODE) { if (length(s) <= n) return s; out = substr(s, 1, n) }
  else {
    len = 0
    for (i = 1; i <= length(s); i++) if (!(substr(s, i, 1) in CONT) && ++len > n) break
    if (len <= n) return s
    out = substr(s, 1, i - 1)
  }
  sub(/\\$/, "", out)
  return out "…"
}
# 우선순위·GitHub 칸은 활성 행 전체에서 값(- 아닌 것)이 하나라도 있을 때만 낸다(HP·HG). 두 구역의 칸 구성은 같다.
function table_head(   h, d) {
  h = "| #"; d = "| ---"
  if (HP) { h = h " | 우선순위"; d = d " | ---" }
  h = h " | 날짜 | 제목 | 착수 | 요약 | 종류 | 상태"; d = d " | --- | --- | --- | --- | --- | ---"
  if (HG) { h = h " | GitHub"; d = d " | ---" }
  print h " |"; print d " |"
}
function emit(r,   t, pri, kind, gh, line) {
  num++; SHOWN[STEM[r]] = 1
  t = col(r, "제목"); if (SN[r] != "") t = t " [" SN[r] " " SNM[r] "]"
  pri = col(r, "우선순위"); if (pri == "") pri = "-"
  kind = col(r, "종류"); if (kind == "") kind = "-"
  gh = col(r, "GitHub"); if (gh == "") gh = "-"
  line = "| " num
  if (HP) line = line " | " pri
  line = line " | " col(r, "날짜") " | " t " | " start_cell(r) " | " cut(col(r, "요약"), SUMMARY_MAX) " | " kind " | " col(r, "상태")
  if (HG) line = line " | " gh
  print line " |"
}
function footer(s) { print ""; print s }
# 머지 대기 행의 상세 파일에서 "- awaiting-merge:" 값을 읽는다(첫 "## " 제목 앞까지 — 뒤는 옮겨 온 Issue 원문일 수 있다). 상세의 status 도 awaiting-merge 면 SHOWN 에 넣는다 —
# 이 값을 모르는 옛 rd-fr-index 가 판정 오류를 내도 「status 를 읽지 못한 FR」 로 겹쳐 내지 않는다.
function wait_note(r,   f, x, v) {
  f = ENVIRON["FRC_ITEMS_DIR"] "/" STEM[r] ".md"; v = ""
  while ((getline x < f) > 0) {
    if (x ~ /^## /) break
    if (v == "" && index(x, "- awaiting-merge:") == 1) { v = substr(x, 18); sub(/\r$/, "", v); v = trim(v) }
    if (x ~ /^- status:[ \t]*awaiting-merge([ \t\r]|$)/) SHOWN[STEM[r]] = 1
  }
  close(f)
  return (v == "") ? "적힌 값 없음" : esc(v)
}
END {
  if (!HL || !("제목" in H) || !("상태" in H)) {
    print "fr_cmd.sh list: 인덱스 표(## 인덱스 아래 머리행의 제목·상태 칸)를 찾지 못했습니다." > "/dev/stderr"
    exit 2
  }
  rd_ok = ENVIRON["FRC_RD_OK"] + 0; ip_ok = ENVIRON["FRC_IP_OK"] + 0
  SUMMARY_MAX = 60; cut_init()
  while ((getline line < ENVIRON["FRC_RD"]) > 0) {
    t = index(line, "\t"); if (t == 0) continue
    s = substr(line, 1, t - 1); V[s] = substr(line, t + 1); VO[++nv] = s
  }
  while ((getline line < ENVIRON["FRC_IP"]) > 0) {
    t = index(line, "\t"); if (t == 0) continue
    IP[substr(line, 1, t - 1)] = substr(line, t + 1)
  }
  for (r = 1; r <= nr; r++) {
    st = col(r, "상태")
    if (st == "blocked") nblocked++
    if (st == "awaiting-merge") { STEM[r] = stem_of(r); PR[r] = prank(col(r, "우선순위")); DT[r] = col(r, "날짜"); ZW[++nw] = r; continue }
    if (st != "idea" && st != "validated" && st != "ready-for-request") continue
    STEM[r] = stem_of(r); PR[r] = prank(col(r, "우선순위")); DT[r] = col(r, "날짜")
    v = col(r, "우선순위"); if (v != "" && v != "-") HP = 1
    v = col(r, "GitHub"); if (v != "" && v != "-") HG = 1
    rel = col(r, "관계")
    if (match(rel, /series:[^#; ]+#[0-9]+\/[0-9]+/)) {
      s = substr(rel, RSTART + 7, RLENGTH - 7); h = index(s, "#")
      SN[r] = substr(s, 1, h - 1); SNM[r] = substr(s, h + 1); SNUM[r] = SNM[r] + 0
    }
    na++
    if (!rd_ok) { Z0[++n0] = r; continue }
    VER[r] = (STEM[r] in V) ? V[STEM[r]] : "error:판정 없음"
    if (index(VER[r], "error:") == 1) nerr++
    if (VER[r] == "ready") Z1[++n1] = r; else Z2[++n2] = r
  }

  if (na == 0) { if (nw == 0) print "활성 항목이 없습니다" }
  else if (!rd_ok) {
    sort_rows(Z0, n0); table_head()
    for (i = 1; i <= n0; i++) emit(Z0[i])
  } else {
    sort_rows(Z1, n1)
    printf "**착수 가능** — %d건\n", n1
    if (n1 > 0) { print ""; table_head(); for (i = 1; i <= n1; i++) emit(Z1[i]) }
    print ""
    printf "**대기·확인 필요·오류** — %d건\n", n2
    if (n2 > 0) {
      # 단위 = 시리즈 블록(같은 name) 또는 낱개 행. 블록의 자리는 그 안 최소 N 구성원의 우선순위 자리다.
      for (k = 1; k <= n2; k++) {
        r = Z2[k]
        if (SN[r] != "") {
          u = "S:" SN[r]
          if (!(u in UI)) { UI[u] = ++nu; UREP[nu] = r; UM[nu] = "" }
          else if (SNUM[r] < SNUM[UREP[UI[u]]]) UREP[UI[u]] = r
          UM[UI[u]] = UM[UI[u]] " " r
        } else { nu++; UREP[nu] = r; UM[nu] = " " r }
      }
      for (k = 1; k <= nu; k++) { UO[k] = UREP[k]; UOF[UREP[k]] = k }
      sort_rows(UO, nu)
      print ""; table_head()
      for (k = 1; k <= nu; k++) {
        m = split(substr(UM[UOF[UO[k]]], 2), mem, " ")
        for (i = 1; i <= m; i++) mem[i] = mem[i] + 0
        if (m > 1) sort_series(mem, m)
        for (i = 1; i <= m; i++) emit(mem[i])
      }
    }
  }

  if (nw > 0) {
    sort_rows(ZW, nw)
    if (na > 0) print ""
    printf "**머지 대기** — %d건 (구현은 끝났고 PR 머지를 기다립니다. 머지되면 /fr status <slug> done, 더 할 일이 생기면 validated)\n\n", nw
    print "| # | 날짜 | 제목 | 기다리는 PR·사유 | 요약 | 종류 |"; print "| --- | --- | --- | --- | --- | --- |"
    for (i = 1; i <= nw; i++) {
      r = ZW[i]; kind = col(r, "종류"); if (kind == "") kind = "-"
      print "| " (++num) " | " col(r, "날짜") " | " col(r, "제목") " | " wait_note(r) " | " cut(col(r, "요약"), SUMMARY_MAX) " | " kind " |"
    }
  }

  if (nerr > 0) footer("관계 데이터 오류 " nerr "건 — bash rd-workflow/scripts/fr_relations.sh validate --root . 로 확인")
  if (nblocked > 0) footer("set-aside(blocked): " nblocked "건 — 복원은 /fr status <slug> validated")
  for (k = 1; k <= nv; k++) if (V[VO[k]] == "error:parse:status" && !(VO[k] in SHOWN)) { nun++; un = un (nun > 1 ? ", " : "") substr(VO[k], 12) }
  if (nun > 0) footer("status 를 읽지 못한 FR " nun "건: " un " — 상세 파일의 \"- status:\" 를 허용값(idea validated ready-for-request blocked awaiting-merge done dropped parked handed-off) 하나로 고치십시오. 확인: bash rd-workflow/scripts/fr_relations.sh validate --root .")
  if (!rd_ok) footer("관계 판정 불가 — 의존 상태를 표시하지 않습니다 — " ENVIRON["FRC_RD_WHY"])
  if (!ip_ok) footer("진행 중 판정 불가 — 진행 중 표시를 하지 않습니다")
}'

# list — 활성 FR(idea·validated·ready-for-request)을 표로 낸다. 읽기 전용.
#   판정(fr_relations.sh readiness)이 되면 두 구역(착수 가능 / 대기·확인 필요·오류), 안 되면(rc 2) 구역 없이 표 하나와 경고 줄.
#   머지 대기(awaiting-merge) FR 은 끝에 따로 구역을 두고 상세의 "- awaiting-merge:" 값(PR 주소나 사유)을 보인다.
#   진행 중(fr_relations.sh in-progress)인 FR 은 착수 칸만 "진행 중(<단계>)" 으로 바꾼다. 번호(#)는 두 구역에 걸쳐 이어진다.
cmd_list() {
  local rd_ok=1 ip_ok=1 rd_why=""
  [ -f "$FRC_INDEX" ] || { echo "fr_cmd.sh list: 인덱스 파일이 없습니다: ${FRC_INDEX}" >&2; return 2; }
  frc_tmpdir
  bash "${SCRIPT_DIR}/fr_relations.sh" readiness --root "$ROOT" > "${FRC_TMP}/rd.out" 2> "${FRC_TMP}/rd.err" || rd_ok=0
  if [ "$rd_ok" -eq 0 ]; then
    rd_why="$(sed -n 1p "${FRC_TMP}/rd.err")"; rd_why="${rd_why#fr_relations.sh: }"
    : > "${FRC_TMP}/rd.out"
  fi
  bash "${SCRIPT_DIR}/fr_relations.sh" in-progress --root "$ROOT" > "${FRC_TMP}/ip.out" 2>/dev/null || { ip_ok=0; : > "${FRC_TMP}/ip.out"; }
  FRC_RD="${FRC_TMP}/rd.out" FRC_IP="${FRC_TMP}/ip.out" FRC_RD_OK="$rd_ok" FRC_IP_OK="$ip_ok" FRC_RD_WHY="$rd_why" FRC_ITEMS_DIR="$FRC_ITEMS" \
    frc_awk "$FRC_INDEX" "$FRC_LIST_PROG"
}

# ---------------------------------------------------------------- add

FRC_SEP="$(printf '\034')"
FRC_ADD_KEYS="summary|kind|depends-on|series|relates|why|related context|related files|not now because|revisit when|request seed|work-submodule"

# frc_read_stdin <파일> — stdin 을 파일로 옮긴다. 첫 줄을 FRC_STDIN_WAIT 초(기본 5) 안에 받지 못했거나 입력이 비어 있으면 rc 1.
#   stdin 이 열린 채 비어 있으면(닫히지 않는 파이프, 넘길 것 없이 이어받은 stdin) cat 이 EOF 를 끝없이 기다리므로 첫 줄에만 시간 제한을 둔다.
#   첫 줄을 받으면 나머지는 입력 끝까지 읽는다. bash 3.2 의 read -t 는 시간 초과도 rc 1 이라 빈 입력(EOF)과 가르지 않는다.
frc_read_stdin() {
  local first=""
  if IFS= read -r -t "${FRC_STDIN_WAIT:-5}" first; then
    { printf '%s\n' "$first"; cat; } > "$1"
  elif [ -n "$first" ]; then
    printf '%s' "$first" > "$1"
  else
    return 1
  fi
}

# 기본 브랜치 이름(rd task fr-register 와 같은 판정). git 저장소가 아니거나 판정하지 못하면 빈 값.
frc_default_branch() {
  ( cd "$ROOT" 2>/dev/null && project_root="$ROOT" && . "${SCRIPT_DIR}/lifecycle/_lifecycle_common.sh" >/dev/null 2>&1 && get_default_branch 2>/dev/null ) || true
}

# add --title <short-title> [--source direct|routed] [--status idea|validated|ready-for-request] [--github <값>]
#     [--date YYYY-MM-DD] [--series-label <표시명>] [--append-file <파일>]
#   stdin: "<키>: <값>" 줄들(키는 FRC_ADD_KEYS), 이어서 "=== 원본 입력 ===" 줄과 사용자 원문(raw capture 로 저장).
#          그 줄 아래는 입력 끝까지 원문이다 — 원문 안의 어떤 줄도 구분자로 읽지 않는다.
#   --append-file: 그 파일의 내용을 상세 파일 끝에 그대로 붙인다(/fr take 의 Issue 본문 절). 외부에서 온 글이라 stdin 에 섞지 않는다.
#   순서: 형식 검사 → 중복 검사(인덱스·items/·기본 브랜치 items/ 의 같은 제목, 상세는 날짜 무관) → raw capture → 머리행 사전 검사 → 상세 파일 →
#         머리행 이관·인덱스 행 추가(요약 앞머리 포함) → rd task fr-register → 완료 메시지.
#   인덱스 쓰기가 실패하면 방금 만든 상세 파일을 지워 같은 short-title 로 다시 등록할 수 있게 한다.
cmd_add() {
  local title="" source="routed" status="idea" github="-" date="" label="" append=""
  local k v f_summary="" f_kind="" f_dep="" f_series="" f_relates="" f_why="" f_ctx="" f_files="" f_notnow="" f_revisit="" f_seed="" f_worksub=""
  local detail_rel detail info cnt def dup f rc reg_out reg_rc reg_line dep_disp
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --title|--source|--status|--github|--date|--series-label|--append-file)
        [ "$#" -ge 2 ] || { echo "fr_cmd.sh add: $1 에 값이 없습니다." >&2; return 2; }
        case "$1" in
          --title) title="$2" ;;
          --source) source="$2" ;;
          --status) status="$2" ;;
          --github) github="$2" ;;
          --date) date="$2" ;;
          --series-label) label="$2" ;;
          --append-file) append="$2" ;;
        esac
        shift 2 ;;
      *) echo "fr_cmd.sh add: 알 수 없는 인자: $1" >&2; return 2 ;;
    esac
  done
  case "$title" in
    ""|-*|*-|*[!a-z0-9-]*)
      echo "short-title 이 영문 kebab-case 가 아닙니다: '${title}'. 영문 소문자·숫자로 시작하고 끝나며 사이에만 '-' 를 씁니다(예: autopilot-review-gate). 고쳐서 다시 실행하십시오. 아무것도 쓰지 않았습니다." >&2
      return 2 ;;
  esac
  case "$status" in
    idea|validated|ready-for-request) ;;
    *) echo "fr_cmd.sh add: --status 는 idea·validated·ready-for-request 중 하나입니다: ${status}" >&2; return 2 ;;
  esac
  case "$source" in
    direct|routed) ;;
    *) echo "fr_cmd.sh add: --source 는 direct·routed 중 하나입니다: ${source}" >&2; return 2 ;;
  esac
  [ -n "$github" ] || github="-"
  [ -n "$date" ] || date="$(date +%Y-%m-%d)"
  case "$date" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
    *) echo "fr_cmd.sh add: --date 형식이 YYYY-MM-DD 가 아닙니다: ${date}" >&2; return 2 ;;
  esac
  if [ -n "$append" ] && [ ! -f "$append" ]; then echo "fr_cmd.sh add: --append-file 파일이 없습니다: ${append}" >&2; return 2; fi
  if [ -t 0 ]; then echo "fr_cmd.sh add: 필드를 stdin 으로 주십시오(summary: … 줄들)." >&2; return 2; fi
  [ -f "$FRC_INDEX" ] || { echo "fr_cmd.sh add: 인덱스 파일이 없습니다: ${FRC_INDEX}" >&2; return 2; }

  frc_tmpdir
  frc_read_stdin "${FRC_TMP}/in" || {
    echo "fr_cmd.sh add: 필드를 stdin 으로 주십시오 — 입력이 비어 있거나 ${FRC_STDIN_WAIT:-5}초 안에 들어오지 않았습니다. 필드는 명령 안의 heredoc 이나 '< 파일' 로 넘깁니다(heredoc 예시는 add.md 3단계). 아무것도 쓰지 않았습니다." >&2
    return 2; }
  FRC_D="$FRC_TMP" FRC_KEYS="$FRC_ADD_KEYS" LC_ALL=C awk '
    BEGIN { d = ENVIRON["FRC_D"]; n = split(ENVIRON["FRC_KEYS"], ks, "|"); for (i = 1; i <= n; i++) known[ks[i]] = 1 }
    sec == 1 { print > (d "/raw"); next }
    $0 == "=== 원본 입력 ===" { sec = 1; printf "" > (d "/raw"); next }
    {
      line = $0; sub(/\r$/, "", line)
      if (line ~ /^[ \t]*$/) next
      sub(/^- /, "", line)
      p = index(line, ":")
      key = (p > 0) ? substr(line, 1, p - 1) : ""
      if (!(key in known)) { print "필드 줄이 아닙니다: " $0 > "/dev/stderr"; bad = 1; next }
      val = substr(line, p + 1); sub(/^[ \t]+/, "", val); sub(/[ \t]+$/, "", val)
      printf "%s\034%s\n", key, val > (d "/fields")
    }
    END { exit bad ? 3 : 0 }' "${FRC_TMP}/in" \
    || { echo "쓸 수 있는 키: ${FRC_ADD_KEYS//|/, }. 아무것도 쓰지 않았습니다." >&2; return 2; }
  if [ -f "${FRC_TMP}/fields" ]; then
    while IFS="$FRC_SEP" read -r k v; do
      case "$k" in
        summary) f_summary="$v" ;;
        kind) f_kind="$v" ;;
        depends-on) f_dep="$v" ;;
        series) f_series="$v" ;;
        relates) f_relates="$v" ;;
        why) f_why="$v" ;;
        "related context") f_ctx="$v" ;;
        "related files") f_files="$v" ;;
        "not now because") f_notnow="$v" ;;
        "revisit when") f_revisit="$v" ;;
        "request seed") f_seed="$v" ;;
        work-submodule) f_worksub="$v" ;;
      esac
    done < "${FRC_TMP}/fields"
  fi
  [ -n "$f_summary" ] || { echo "summary 가 없습니다 — 한두 문장 요약을 \"summary: …\" 줄로 주십시오. 아무것도 쓰지 않았습니다." >&2; return 2; }
  [ -n "$f_kind" ] || f_kind="feature"
  frc_relation "$f_dep" "$f_series" || { echo "아무것도 쓰지 않았습니다." >&2; return 2; }
  if [ -f "${SCRIPT_DIR}/_fr_related_files.sh" ]; then
    . "${SCRIPT_DIR}/_fr_related_files.sh"; fr_related_parse "$f_files"
    [ "$FR_RELATED_STATE" != unread ] || echo "경고: related files 에서 경로를 읽지 못했습니다('${f_files}') — 등록은 계속합니다. 저장소 상대 경로를 쉼표로 나눠 적으면 /fr do 의 겹침 판정과 존재·이력 검사가 읽습니다." >&2
  fi
  dep_disp="${FRC_DEP_CSV//,/, }"

  # 중복 검사 — 인덱스의 같은 제목, items/ 와 기본 브랜치 items/(fr 브랜치 세션 대비)의 같은 제목 상세.
  #   상세는 날짜와 무관하게 본다. 같은 제목의 상세가 둘이면 /fr status 가 그 제목을 고르지 못하고 멈춘다(cmd_status).
  detail_rel="rd-workflow-workspace/backlog/items/${date}-${title}.md"
  detail="${ROOT}/${detail_rel}"
  info="$(frc_row_info "$FRC_INDEX" "$title")"; cnt="${info%%"$FRC_SEP"*}"
  if [ "${cnt:-0}" -gt 0 ]; then
    echo "'${title}' 은 이미 인덱스에 있습니다 — 등록하지 않았습니다." >&2; return 1
  fi
  for f in "$FRC_ITEMS"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-"$title".md; do
    [ -e "$f" ] || continue
    echo "같은 제목의 상세 파일이 이미 있습니다: rd-workflow-workspace/backlog/items/${f##*/} — 등록하지 않았습니다(done·dropped 로 닫힌 FR 도 상세 파일은 남고, 날짜가 달라도 같은 제목이면 /fr status 가 그 제목을 쓸 수 없습니다). 다른 short-title 로 등록하십시오." >&2; return 1
  done
  def="$(frc_default_branch)"
  if [ -n "$def" ]; then
    dup="$(git -C "$ROOT" ls-tree --name-only "${def}:./rd-workflow-workspace/backlog/items" 2>/dev/null \
      | grep -E "^[0-9]{4}-[0-9]{2}-[0-9]{2}-${title}\.md$" | sed -n 1p)"
    if [ -n "$dup" ]; then
      echo "기본 브랜치(${def})에 같은 제목의 상세 파일이 이미 있습니다: rd-workflow-workspace/backlog/items/${dup} — 등록하지 않았습니다. 다른 short-title 로 등록하십시오." >&2; return 1
    fi
  fi

  # raw capture — 실패해도 등록을 막지 않는다(rd task capture 가 경고만 낸다).
  if [ -f "${FRC_TMP}/raw" ]; then
    { printf '## 원본 입력\n'; cat "${FRC_TMP}/raw"; } \
      | ( cd "$ROOT" && bash "${SCRIPT_DIR}/rd" task capture --stage fr --title "$title" --source "$source" ) >/dev/null \
      || echo "경고: raw capture 를 저장하지 못했습니다 — 등록은 계속합니다." >&2
  fi

  # 머리행 사전 검사 — 실패하면 상세 파일·인덱스를 쓰지 않고 멈춘다.
  ( export FR_MODE=check INDEX="$FRC_INDEX"; cmd_index_row ) || return $?

  mkdir -p "$FRC_ITEMS" || { echo "items 폴더를 만들지 못했습니다: ${FRC_ITEMS}" >&2; return 1; }
  ( set -C
    {
      printf '# %s %s\n' "$date" "$title"
      printf -- '- status: %s\n' "$status"
      printf -- '- kind: %s\n' "$f_kind"
      printf -- '- summary: %s\n' "$f_summary"
      printf -- '- depends-on: %s\n' "${dep_disp:--}"
      [ -z "$FRC_SERIES_NAME" ] || printf -- '- series: %s #%s\n' "$FRC_SERIES_NAME" "$FRC_SERIES_NM"
      printf -- '- relates: %s\n' "${f_relates:--}"
      printf -- '- why: %s\n' "${f_why:--}"
      printf -- '- related context: %s\n' "${f_ctx:--}"
      printf -- '- related files: %s\n' "${f_files:--}"
      printf -- '- not now because: %s\n' "${f_notnow:-별도 작업으로 진행 예정}"
      printf -- '- revisit when: %s\n' "${f_revisit:--}"
      printf -- '- github-issue: %s\n' "$github"
      [ -z "$f_worksub" ] || printf -- '- work-submodule: %s\n' "$f_worksub"
      printf -- '- request seed: %s\n' "${f_seed:-$f_summary}"
      if [ -n "$append" ]; then printf '\n'; cat "$append"; fi
    } > "$detail"
  ) 2>/dev/null || { echo "상세 파일을 만들지 못했습니다: ${detail_rel}. 등록하지 않았습니다." >&2; return 1; }

  frc_index_summary "$f_summary" "$label"
  rc=0
  ( export INDEX="$FRC_INDEX"; cmd_index_migrate ) || rc=$?
  if [ "$rc" -eq 0 ]; then
    ( unset FR_MODE
      export INDEX="$FRC_INDEX" FR_DATE="$date" FR_TITLE="$title" FR_SUMMARY="$FRC_IDX_SUMMARY" FR_KIND="$f_kind" \
             FR_STATUS="$status" FR_PRIORITY="-" FR_RELATION="$FRC_REL" FR_GITHUB="$github"
      cmd_index_row ) || rc=$?
  fi
  if [ "$rc" -ne 0 ]; then
    rm -f "$detail"
    echo "인덱스에 행을 쓰지 못해 방금 만든 상세 파일(${detail_rel})을 지웠습니다. 위 안내대로 고친 뒤 같은 short-title 로 다시 등록하십시오." >&2
    return "$rc"
  fi

  # 기본 브랜치 등록 커밋 — skipped(rc 3)여도 등록은 성공이다. 둘째 줄(커밋 또는 경고·복구 명령)을 그대로 보인다.
  reg_rc=0
  reg_out="$(cd "$ROOT" && bash "${SCRIPT_DIR}/rd" task fr-register --slug "$title" 2>&1)" || reg_rc=$?
  reg_line="$(printf '%s\n' "$reg_out" | sed -n 2p)"
  case "$(printf '%s\n' "$reg_out" | sed -n 1p)" in
    result=*) ;;
    *) reg_line="경고: 기본 브랜치 등록 커밋 결과를 읽지 못했습니다(rc ${reg_rc}): $(printf '%s\n' "$reg_out" | sed -n 1p). 등록 파일은 현재 워킹트리에 있습니다. 복구: bash rd-workflow/scripts/rd task fr-register --slug ${title}" ;;
  esac
  printf 'FR 등록: **%s** — %s\n' "$title" "$f_summary"
  printf '%s\n' "$reg_line"
  if [ "$github" = "-" ] && ( cd "$ROOT" && bash "${SCRIPT_DIR}/issue_queue.sh" has-team-queue ) >/dev/null 2>&1; then
    printf '팀에 넘기려면 `/fr push %s` 을 요청하십시오.\n' "$title"
  fi
  return 0
}

# ---------------------------------------------------------------- status

# frc_move_captures <short-title> — fr stage raw capture 를 raw-captures/archive/ 로 옮기고 옮긴 건수를 FRC_MOVED 에 더한다. 실패하면 rc 1.
FRC_MOVED=0
frc_move_captures() {
  local out n
  out="$(cd "$ROOT" && bash "${SCRIPT_DIR}/rd" task archive-captures --stages fr --title "$1")" || return 1
  n="$(printf '%s\n' "$out" | grep -c . || true)"
  FRC_MOVED=$((FRC_MOVED + n))
  return 0
}

# frc_restore_row <stem> <short-title> <status> <상세가 없을 때 쓸 요약> — 비활성 FR 을 활성 인덱스에 되살린다.
#   날짜·제목은 stem, 요약·종류·관계·GitHub 는 상세 파일에서 읽고 우선순위는 - 다. 요약 앞머리는 관계에서 새로 만든다.
frc_restore_row() {
  local stem="$1" title="$2" st="$3" sum="$4" d="${FRC_ITEMS}/$1.md" v kind="" dep="" series="" gh=""
  if [ -f "$d" ]; then
    v="$(frc_detail_field "$d" summary)"; [ -z "$v" ] || sum="$v"
    kind="$(frc_detail_field "$d" kind)"
    dep="$(frc_detail_field "$d" depends-on)"
    series="$(frc_detail_field "$d" series)"
    gh="$(frc_detail_field "$d" github-issue)"
  fi
  if [ -z "$kind" ]; then kind="-"; echo "경고: 상세 파일에 kind 가 없어 종류를 - 로 넣었습니다." >&2; fi
  frc_relation "$dep" "$series" || return 1
  frc_index_summary "$sum" ""
  ( export INDEX="$FRC_INDEX"; cmd_index_migrate ) || return $?
  ( unset FR_MODE
    export INDEX="$FRC_INDEX" FR_DATE="${stem:0:10}" FR_TITLE="$title" FR_SUMMARY="$FRC_IDX_SUMMARY" FR_KIND="$kind" \
           FR_STATUS="$st" FR_PRIORITY="-" FR_RELATION="$FRC_REL" FR_GITHUB="${gh:--}"
    cmd_index_row )
}

# status <short-title> <new-status> [--note <PR 주소 또는 사유>]
#   --note 는 awaiting-merge(구현을 마치고 PR 머지 대기)에만 쓰고 그때는 필수다. 상세의 "- awaiting-merge:" 줄에 적는다.
#     이미 awaiting-merge 면 그 줄만 바꾼다.
#   찾는 순서: 활성 인덱스 → PARKED 인덱스 → items/ 상세 파일. 전이:
#     인덱스 행 있음 → 활성(idea·validated·ready-for-request·blocked·awaiting-merge): 상태 칸 변경 / → done·dropped: 행 삭제 + fr 캡처 이동
#     PARKED 행 있음 → 활성: 활성 인덱스에 행 복원 + PARKED 행 삭제 / → done·dropped: PARKED 행 삭제 + fr 캡처 이동
#     상세만 있음   → 활성: 활성 인덱스에 행 복원 / done ↔ dropped: 상세만
#   모든 전이에서 상세 파일의 status 줄을 바꾼다. dropped 면 선점한 Issue 를 푼다(issue_queue.sh release-fr).
cmd_status() {
  local title="" new="" note="" has_note=0 loc="" cur="" stem="" sum="" date="" dcell="" info cnt detail tclass f n=0 rc=0 gh
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --note)
        [ "$#" -ge 2 ] || { echo "fr_cmd.sh status: --note 에 값이 없습니다." >&2; return 2; }
        note="$2"; has_note=1; shift 2 ;;
      *)
        if [ -z "$title" ]; then title="$1"; elif [ -z "$new" ]; then new="$1"; else title=""; break; fi
        shift ;;
    esac
  done
  if [ -z "$title" ] || [ -z "$new" ]; then
    echo '사용법: /fr status <short-title> <new-status> (awaiting-merge 는 --note "<PR 주소 또는 사유>" 필요)' >&2; return 2
  fi
  if [ "$new" = "awaiting-merge" ]; then
    [ -n "${note//[[:space:]]/}" ] || note=""
    case "$note" in
      ""|*$'\n'*) echo '기다리는 PR 주소나 PR 을 올리지 않은 사유를 한 줄로 주십시오: --note "<PR 주소 또는 사유>". 아무것도 바꾸지 않았습니다.' >&2; return 2 ;;
    esac
  elif [ "$has_note" -eq 1 ]; then
    echo "--note 는 awaiting-merge 에만 씁니다. 아무것도 바꾸지 않았습니다." >&2; return 2
  fi
  case "$new" in
    idea|validated|ready-for-request|blocked|awaiting-merge) tclass="active" ;;
    done|dropped) tclass="terminal" ;;
    handed-off) echo 'handed-off 는 `/fr push` 로만 만들어집니다' >&2; return 1 ;;
    parked) printf 'parked 로 바꾸려면 `/fr park %s` 를 쓰십시오(재평가 조건 입력 필요).\n' "$title" >&2; return 1 ;;
    *) echo "허용되지 않는 상태입니다: ${new}" >&2; return 1 ;;
  esac

  if [ -f "$FRC_INDEX" ]; then
    info="$(frc_row_info "$FRC_INDEX" "$title")"
    IFS="$FRC_SEP" read -r cnt cur date stem sum dcell <<EOF
$info
EOF
    if [ "${cnt:-0}" -gt 1 ]; then echo "인덱스에 '${title}' 행이 ${cnt}개입니다 — 인덱스를 먼저 고치십시오. 아무것도 바꾸지 않았습니다." >&2; return 1; fi
    [ "${cnt:-0}" -eq 1 ] && loc="index"
  fi
  if [ -z "$loc" ] && [ -f "$FRC_PARKED" ]; then
    info="$(frc_row_info "$FRC_PARKED" "$title")"
    IFS="$FRC_SEP" read -r cnt cur date stem sum dcell <<EOF
$info
EOF
    if [ "${cnt:-0}" -gt 1 ]; then echo "PARKED 인덱스에 '${title}' 행이 ${cnt}개입니다 — 인덱스를 먼저 고치십시오. 아무것도 바꾸지 않았습니다." >&2; return 1; fi
    if [ "${cnt:-0}" -eq 1 ]; then loc="parked"; cur="parked"; fi
  fi
  if [ -z "$loc" ]; then
    for f in "$FRC_ITEMS"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-"$title".md; do
      [ -f "$f" ] || continue
      n=$((n + 1)); stem="${f##*/}"; stem="${stem%.md}"
    done
    if [ "$n" -gt 1 ]; then echo "items/ 에 '${title}' 상세 파일이 ${n}개입니다 — 날짜가 다른 같은 이름의 FR 입니다. 아무것도 바꾸지 않았습니다." >&2; return 1; fi
    if [ "$n" -eq 0 ]; then echo "'${title}' 항목을 찾을 수 없습니다" >&2; return 1; fi
    loc="detail"; sum=""
    cur="$(frc_detail_status "${FRC_ITEMS}/${stem}.md")"
  fi
  detail="${FRC_ITEMS}/${stem}.md"

  if [ "$cur" = "handed-off" ] || { [ -f "$detail" ] && [ "$(frc_detail_status "$detail")" = "handed-off" ]; }; then
    gh=""; [ -f "$detail" ] && gh="$(frc_detail_field "$detail" github-issue)"
    printf 'handed-off 는 팀 Issue 로 넘긴 항목입니다. 다시 맡으려면 그 Issue 를 `/fr take` 로 집으십시오: %s\n' "${gh:--}" >&2
    return 1
  fi
  if [ "$new" = "awaiting-merge" ]; then
    [ -f "$detail" ] || { echo "상세 파일이 없어 기다리는 PR 을 적을 수 없습니다: ${detail}. 아무것도 바꾸지 않았습니다." >&2; return 1; }
    if [ "$cur" = "$new" ]; then
      frc_detail_set_status "$detail" "$new" "$new" "$note" || { echo "상세 파일을 바꾸지 못했습니다: ${detail}" >&2; return 1; }
      printf '머지 대기 값 변경: **%s** — %s\n' "$title" "$note"; return 0
    fi
  fi
  if [ "$cur" = "$new" ]; then echo "이미 ${new} 상태입니다"; return 0; fi

  case "${loc}:${tclass}" in
    index:active)
      FRC_TITLE="$title" FRC_COL="상태" FRC_VAL="$new" frc_rewrite "$FRC_INDEX" "인덱스 상태 변경" "$FRC_SETCOL_PROG" \
        || { echo "인덱스의 상태 칸을 바꾸지 못했습니다(상태 칸이 없거나 행을 찾지 못함). 아무것도 바꾸지 않았습니다." >&2; return 1; } ;;
    index:terminal)
      FRC_TITLES="$title" FRC_EXPECT=1 frc_rewrite "$FRC_INDEX" "인덱스 행 삭제" "$FRC_DEL_PROG" \
        || { echo "인덱스에서 행을 지우지 못했습니다. 아무것도 바꾸지 않았습니다." >&2; return 1; } ;;
    parked:active|detail:active)
      # 복원 — 상세·PARKED 를 바꾸기 전에 머리행을 검사한다.
      ( export FR_MODE=check INDEX="$FRC_INDEX"; cmd_index_row ) || return $?
      frc_restore_row "$stem" "$title" "$new" "$sum" || { rc=$?; echo "활성 인덱스에 행을 되살리지 못했습니다. 상세 파일과 PARKED 인덱스는 바꾸지 않았습니다." >&2; return "$rc"; }
      if [ "$loc" = "parked" ]; then
        FRC_TITLES="$title" FRC_EXPECT=1 frc_rewrite "$FRC_PARKED" "PARKED 인덱스 행 삭제" "$FRC_DEL_PROG" \
          || echo "경고: 활성 인덱스에는 되살렸지만 PARKED 인덱스의 행을 지우지 못했습니다 — ${FRC_PARKED} 에서 '${title}' 행을 지우십시오." >&2
      fi ;;
    parked:terminal)
      FRC_TITLES="$title" FRC_EXPECT=1 frc_rewrite "$FRC_PARKED" "PARKED 인덱스 행 삭제" "$FRC_DEL_PROG" \
        || { echo "PARKED 인덱스에서 행을 지우지 못했습니다. 아무것도 바꾸지 않았습니다." >&2; return 1; } ;;
    detail:terminal) ;;
  esac

  if [ -f "$detail" ]; then
    if [ "$has_note" -eq 1 ]; then set -- "$new" "$note"; else set --; fi
    frc_detail_set_status "$detail" "$new" "$@" \
      || echo "경고: 상세 파일의 status 줄을 바꾸지 못했습니다(- status: 줄 없음): ${detail} — 직접 \"- status: ${new}\" 로 고치십시오." >&2
  else
    echo "경고: 상세 파일이 없어 status 를 바꾸지 못했습니다: ${detail}" >&2
  fi

  printf 'status 변경: **%s** %s → %s\n' "$title" "${cur:-(읽지 못함)}" "$new"
  if [ "$tclass" = "terminal" ] && [ "$loc" != "detail" ]; then
    if frc_move_captures "$title"; then printf 'raw capture 이동: %d건\n' "$FRC_MOVED"
    else echo "raw capture 이동 실패 — 재실행: bash rd-workflow/scripts/rd task archive-captures --stages fr --title ${title}"; fi
  fi
  if [ "$cur" = "awaiting-merge" ] && [ "$new" = "done" ] && [ -f "$detail" ]; then
    gh="$(frc_detail_field "$detail" github-issue)"
    case "$gh" in
      ""|-) ;;
      *) printf '남은 일: 머지를 기다리느라 닫지 않은 Issue(%s)를 닫으십시오: bash rd-workflow/scripts/issue_queue.sh close-fr %q --skip-closed --commit-url <머지된 PR 주소>\n' "$gh" "${detail#"$ROOT"/}" ;;
    esac
  fi
  if [ "$new" = "dropped" ]; then
    if [ -f "${SCRIPT_DIR}/issue_queue.sh" ]; then
      rc=0
      ( cd "$ROOT" && bash "${SCRIPT_DIR}/issue_queue.sh" release-fr "$stem" ) || rc=$?
      [ "$rc" -eq 0 ] || echo "선점 해제가 끝나지 않았습니다(rc ${rc}) — 상태 변경은 유지했습니다. 위 안내를 확인하고 다시 실행하십시오: bash rd-workflow/scripts/issue_queue.sh release-fr ${stem}"
    fi
    echo "남은 일: 상세 파일에 dropped 사유 세 가지(무엇이 왜 해결됐거나 무의미해졌는지, 폐기된 실측치·지표, 되살릴 조건)를 적으십시오."
  fi
  return 0
}

# ---------------------------------------------------------------- park

# PARKED 인덱스 표 끝에 행을 추가한다. 칸은 머리행 이름(날짜·제목·요약·재평가 조건·상세)으로 채운다.
FRC_PARK_ADD_PROG='
END {
  if (!HL || !DL) { print "PARKED 인덱스에서 표 머리행과 구분선을 찾지 못했습니다. 아무것도 쓰지 않았습니다." > "/dev/stderr"; exit 3 }
  VAL["날짜"] = ENVIRON["FRC_DATE"]; VAL["제목"] = ENVIRON["FRC_TITLE"]; VAL["요약"] = ENVIRON["FRC_SUMMARY"]
  VAL["재평가 조건"] = ENVIRON["FRC_REVISIT"]; VAL["상세"] = ENVIRON["FRC_DETAIL"]
  for (name in H) {
    if (!(name in VAL)) { print "PARKED 인덱스에 알 수 없는 칸이 있습니다: " name ". 아무것도 쓰지 않았습니다." > "/dev/stderr"; exit 3 }
    N[H[name]] = name
  }
  row = "|"
  for (i = 1; i <= nh; i++) { v = VAL[N[i]]; row = row " " (v == "" ? "-" : esc(v)) " |" }
  for (i = 1; i <= NR; i++) { print L[i]; if (i == LAST) print row }
}'

# park [--check] <short-title> [--revisit <조건>]
#   활성(idea·validated·ready-for-request) 항목만 옮긴다. --check 는 옮길 수 있는지만 본다(재평가 조건을 묻기 전에 쓴다).
#   쓰는 순서: PARKED 행 추가 → 활성 인덱스 행 삭제 → 상세의 status·revisit when.
cmd_park() {
  local check=0 title="" revisit="" info cnt cur date stem sum dcell detail
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --check) check=1; shift ;;
      --revisit)
        [ "$#" -ge 2 ] || { echo "fr_cmd.sh park: --revisit 에 값이 없습니다." >&2; return 2; }
        revisit="$2"; shift 2 ;;
      -*) echo "fr_cmd.sh park: 알 수 없는 인자: $1" >&2; return 2 ;;
      *)
        [ -z "$title" ] || { echo '사용법: /fr park <short-title>' >&2; return 2; }
        title="$1"; shift ;;
    esac
  done
  [ -n "$title" ] || { echo '사용법: /fr park <short-title>' >&2; return 2; }
  [ -f "$FRC_INDEX" ] || { echo "fr_cmd.sh park: 인덱스 파일이 없습니다: ${FRC_INDEX}" >&2; return 2; }

  info="$(frc_row_info "$FRC_INDEX" "$title")"
  IFS="$FRC_SEP" read -r cnt cur date stem sum dcell <<EOF
$info
EOF
  if [ "${cnt:-0}" -eq 0 ]; then
    if [ -f "$FRC_PARKED" ]; then
      info="$(frc_row_info "$FRC_PARKED" "$title")"
      if [ "${info%%"$FRC_SEP"*}" -gt 0 ]; then echo "이미 parked 상태입니다"; return 0; fi
    fi
    echo "'${title}' 항목을 찾을 수 없습니다" >&2; return 1
  fi
  if [ "$cnt" -gt 1 ]; then echo "인덱스에 '${title}' 행이 ${cnt}개입니다 — 인덱스를 먼저 고치십시오. 아무것도 바꾸지 않았습니다." >&2; return 1; fi
  case "$cur" in
    idea|validated|ready-for-request) ;;
    *) echo "활성 상태의 항목만 park할 수 있습니다 (현재: ${cur:--})" >&2; return 1 ;;
  esac
  if [ "$check" -eq 1 ]; then echo "park 가능: **${title}** (현재: ${cur})"; return 0; fi
  [ -n "$revisit" ] || { echo "재평가 조건이 없습니다 — --revisit <조건> 으로 주십시오. 아무것도 바꾸지 않았습니다." >&2; return 2; }
  [ -f "$FRC_PARKED" ] || { echo "PARKED 인덱스 파일이 없습니다: ${FRC_PARKED}. 아무것도 바꾸지 않았습니다." >&2; return 1; }

  FRC_DATE="$date" FRC_TITLE="$title" FRC_SUMMARY="$sum" FRC_REVISIT="$revisit" FRC_DETAIL="$dcell" \
    frc_rewrite "$FRC_PARKED" "PARKED 인덱스 행 추가" "$FRC_PARK_ADD_PROG" || return $?
  FRC_TITLES="$title" FRC_EXPECT=1 frc_rewrite "$FRC_INDEX" "인덱스 행 삭제" "$FRC_DEL_PROG" \
    || { echo "PARKED 인덱스에는 추가했지만 활성 인덱스의 행을 지우지 못했습니다 — ${FRC_INDEX} 에서 '${title}' 행을 지우고 상세의 status 를 parked 로 고치십시오." >&2; return 1; }
  detail="${FRC_ITEMS}/${stem}.md"
  if [ -f "$detail" ]; then
    frc_detail_set_status "$detail" parked "revisit when" "$revisit" \
      || echo "경고: 상세 파일의 status 줄을 바꾸지 못했습니다(- status: 줄 없음): ${detail} — 직접 고치십시오." >&2
  else
    echo "경고: 상세 파일이 없습니다: ${detail} — 인덱스만 옮겼습니다." >&2
  fi
  printf 'park 완료: **%s** → parked (재평가: %s)\n' "$title" "$revisit"
  return 0
}

# ---------------------------------------------------------------- archive

# archive — 인덱스에서 종료 상태(done·dropped·handed-off) 행을 한 번에 지우고, 지운 항목마다 fr 캡처를 옮긴다. 상세 파일은 지우지 않는다.
cmd_archive() {
  local list st t titles="" nd=0 np=0 nh=0 total=0 failed=""
  [ -f "$FRC_INDEX" ] || { echo "fr_cmd.sh archive: 인덱스 파일이 없습니다: ${FRC_INDEX}" >&2; return 2; }
  list="$(frc_awk "$FRC_INDEX" '
    END { for (r = 1; r <= nr; r++) { s = col(r, "상태"); if (s == "done" || s == "dropped" || s == "handed-off") print s "\t" col(r, "제목") } }')"
  if [ -z "$list" ]; then echo "삭제할 종료 항목이 없습니다"; return 0; fi
  while IFS="$(printf '\t')" read -r st t; do
    case "$st" in done) nd=$((nd + 1)) ;; dropped) np=$((np + 1)) ;; handed-off) nh=$((nh + 1)) ;; esac
    total=$((total + 1))
    titles="${titles}${t}
"
  done <<EOF
$list
EOF
  FRC_TITLES="$titles" FRC_EXPECT="$total" frc_rewrite "$FRC_INDEX" "인덱스 행 삭제" "$FRC_DEL_PROG" \
    || { echo "인덱스에서 종료 행을 지우지 못했습니다(같은 제목의 활성 행이 섞여 있을 수 있습니다). 아무것도 바꾸지 않았습니다." >&2; return 1; }
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    frc_move_captures "$t" || failed="${failed} ${t}"
  done <<EOF
$titles
EOF
  printf 'archive 완료: done %d건, dropped %d건, handed-off %d건 인덱스에서 삭제\n' "$nd" "$np" "$nh"
  printf 'raw capture 이동: %d건\n' "$FRC_MOVED"
  [ -z "$failed" ] || echo "raw capture 이동 실패:${failed} — 재실행: bash rd-workflow/scripts/rd task archive-captures --stages fr --title <제목>"
  return 0
}

# ---------------------------------------------------------------- pri

# pri collect — 활성 항목(idea·validated·ready-for-request)마다 현재 우선순위·상태·착수 판정과 상세의 summary·why·related context 를 낸다.
#   판정을 못 하면(readiness rc 2) 경고 한 줄을 맨 위에 낸다. 읽기 전용.
cmd_pri_collect() {
  local rd_ok=1 why rows title pri st stem d verdict
  [ -f "$FRC_INDEX" ] || { echo "fr_cmd.sh pri: 인덱스 파일이 없습니다: ${FRC_INDEX}" >&2; return 2; }
  frc_tmpdir
  bash "${SCRIPT_DIR}/fr_relations.sh" readiness --root "$ROOT" > "${FRC_TMP}/rd.out" 2> "${FRC_TMP}/rd.err" || rd_ok=0
  rows="$(frc_awk "$FRC_INDEX" '
    END { for (r = 1; r <= nr; r++) { s = col(r, "상태"); if (s == "idea" || s == "validated" || s == "ready-for-request") { p = col(r, "우선순위"); printf "%s\034%s\034%s\034%s\n", col(r, "제목"), (p == "" ? "-" : p), s, stem_of(r) } } }')"
  if [ -z "$rows" ]; then echo "검토할 활성 항목이 없습니다"; return 0; fi
  if [ "$rd_ok" -eq 0 ]; then
    why="$(sed -n 1p "${FRC_TMP}/rd.err")"; why="${why#fr_relations.sh: }"
    echo "관계 판정 불가 — 의존 관계를 반영하지 않았습니다 — ${why}"
    echo
    : > "${FRC_TMP}/rd.out"
  fi
  while IFS="$FRC_SEP" read -r title pri st stem; do
    d="${FRC_ITEMS}/${stem}.md"
    if [ ! -f "$d" ]; then
      printf '## %s — 현재 %s · %s · 상세 파일 없음(건너뜀)\n\n' "$title" "$pri" "$st"
      continue
    fi
    verdict="$(FRC_STEM="$stem" awk -F'\t' '$1 == ENVIRON["FRC_STEM"] { print $2; exit }' "${FRC_TMP}/rd.out")"
    printf '## %s — 현재 %s · %s · 착수: %s\n' "$title" "$pri" "$st" "${verdict:--}"
    printf -- '- summary: %s\n' "$(frc_detail_field "$d" summary)"
    printf -- '- why: %s\n' "$(frc_detail_field "$d" why)"
    printf -- '- related context: %s\n\n' "$(frc_detail_field "$d" "related context")"
  done <<EOF
$rows
EOF
  return 0
}

# stdin 의 평가 줄을 검사하고 우선순위 칸을 바꾼 인덱스를 stdout 으로, 결과 표를 FRC_OUT 파일로 낸다. 검사에 걸리면 아무것도 내지 않고 rc 3.
FRC_PRI_APPLY_PROG='
function bad(msg) { print msg > "/dev/stderr"; nbad++ }
END {
  out = ENVIRON["FRC_OUT"]
  if (!HL || !("우선순위" in H) || !("제목" in H) || !("상태" in H)) { print "인덱스 표에서 제목·상태·우선순위 칸을 찾지 못했습니다." > "/dev/stderr"; exit 3 }
  while ((getline line < ENVIRON["FRC_IN"]) > 0) {
    sub(/\r$/, "", line); line = trim(line)
    if (line == "") continue
    n = split(line, w, /[ \t]+/)
    t = w[1]; p = w[2]
    reason = line; sub(/^[^ \t]+[ \t]+[^ \t]+[ \t]*/, "", reason)
    if (n < 2 || (p != "P1" && p != "P2" && p != "P3" && p != "-")) { bad("우선순위는 P1·P2·P3·- 중 하나입니다: " line); continue }
    if (t in WANT) { bad("같은 제목이 두 번 나왔습니다: " t); continue }
    hit = 0; cnt = 0
    for (r = 1; r <= nr; r++) if (col(r, "제목") == t) { hit = r; cnt++ }
    s = col(hit, "상태")
    if (cnt != 1 || (s != "idea" && s != "validated" && s != "ready-for-request")) { bad("활성 항목(idea·validated·ready-for-request)이 아닙니다: " t); continue }
    WANT[t] = p; ORD[++no] = t; ROW[t] = hit; WHY[t] = reason
  }
  if (nbad > 0 || no == 0) { if (no == 0 && nbad == 0) print "평가 줄이 없습니다." > "/dev/stderr"; exit 3 }
  print "| 제목 | 이전 | 신규 | 근거 | 처리결과 |" > out
  print "| --- | --- | --- | --- | --- |" > out
  for (k = 1; k <= no; k++) {
    t = ORD[k]; r = ROW[t]
    old = col(r, "우선순위"); if (old == "") old = "-"
    f = ENVIRON["FRC_ITEMS_DIR"] "/" stem_of(r) ".md"
    if ((getline x < f) < 0) { printf "| %s | %s | %s | %s | 건너뜀(상세 파일 없음) |\n", t, old, old, esc(WHY[t]) > out; continue }
    close(f)
    L[RL[r]] = setcell(L[RL[r]], H["우선순위"], WANT[t])
    printf "| %s | %s | %s | %s | 반영 |\n", t, old, WANT[t], esc(WHY[t]) > out
  }
  for (i = 1; i <= NR; i++) print L[i]
}'

# pri apply — stdin 의 "<short-title> <P1|P2|P3|-> <근거>" 줄을 검사한 뒤 인덱스 우선순위 칸에 한 번에 반영하고 결과 표를 낸다.
#   하나라도 검사에 걸리면(모르는 제목, 활성 아님, 허용값 밖) 어떤 행도 바꾸지 않는다. 상세 파일이 없는 항목은 건너뛴다.
cmd_pri_apply() {
  if [ -t 0 ]; then echo "fr_cmd.sh pri apply: 평가 줄을 stdin 으로 주십시오(<short-title> <P1|P2|P3|-> <근거>)." >&2; return 2; fi
  [ -f "$FRC_INDEX" ] || { echo "fr_cmd.sh pri: 인덱스 파일이 없습니다: ${FRC_INDEX}" >&2; return 2; }
  frc_tmpdir
  frc_read_stdin "${FRC_TMP}/pri.in" || {
    echo "fr_cmd.sh pri apply: 평가 줄을 stdin 으로 주십시오 — 입력이 비어 있거나 ${FRC_STDIN_WAIT:-5}초 안에 들어오지 않았습니다. 평가 줄은 명령 안의 heredoc 이나 '< 파일' 로 넘깁니다(heredoc 예시는 pri.md 4단계). 어떤 행도 바꾸지 않았습니다." >&2
    return 2; }
  : > "${FRC_TMP}/pri.out"
  FRC_IN="${FRC_TMP}/pri.in" FRC_OUT="${FRC_TMP}/pri.out" FRC_ITEMS_DIR="$FRC_ITEMS" \
    frc_rewrite "$FRC_INDEX" "우선순위 반영" "$FRC_PRI_APPLY_PROG" \
    || { echo "우선순위를 반영하지 못했습니다 — 어떤 행도 바꾸지 않았습니다." >&2; return 1; }
  cat "${FRC_TMP}/pri.out"
  return 0
}

# usage — /fr 사용법(하위 명령이 없거나 알 수 없을 때 skill 이 보이는 글). 파일을 바꾸지 않는다.
cmd_usage() {
  cat <<'FRC_USAGE'
/fr 사용법:
- `/fr add 내용` — FR 등록
- `/fr list` — 활성 항목 목록 출력
- `/fr pri` — 우선순위 검토
- `/fr inspect <제목>` — 단일 FR 심층 검토 + autopilot 가능 여부 보고
- `/fr groom [--ask] [<제목들>]` — idea FR 을 조사해 권장 판정(validated·parked·dropped)대로 자동 정리하고, 판단이 필요한 것만 질문 (`--ask` 면 반영 전에 권장표 전체를 확인받음, 제목 없으면 idea 전부, `fr-groom` skill 호출. 모델까지 올리려면 `/fr-groom` 직접 입력)
- `/fr archive` — done 항목 인덱스에서 일괄 삭제
- `/fr park <제목>` — 항목을 parked로 이동
- `/fr status <제목> <상태>` — 항목 상태 변경 (PR 머지 대기는 `awaiting-merge --note "<PR 주소 또는 사유>"`)
- `/fr take` — 팀 GitHub Issue 하나를 골라 선점하고 FR 을 만들어 착수
- `/fr push [제목]` — 내 FR 을 팀 GitHub Issue 로 넘김 (FR 은 handed-off 로 닫힘)
- `/fr do [--model <값>] [--effort <값>] [<slug들>]` — 여러 FR 을 줄기로 묶어 병렬로 띄우고 감시·발행 허가·마감까지 처리 (터미널 herdr)
- `/fr do --headless [--finish push|merge|none] [--model <값>] [--effort <값>] [<slug들>]` — 고른 FR 을 무인으로 순차 완주 (모델·effort 는 그 회차에만 적용)

예: `/fr add autopilot에서 review gate 자동화`
FRC_USAGE
}

# ---------------------------------------------------------------- 진입점

frc_usage() {
  echo "usage: fr_cmd.sh {list|add|status|park|archive|pri collect|pri apply|index-row|index-migrate|usage} [--root <ROOT>] [인자...]" >&2
}

case "$CMD" in
  list) cmd_list ;;
  add) cmd_add "$@" ;;
  status) cmd_status "$@" ;;
  park) cmd_park "$@" ;;
  archive) cmd_archive ;;
  pri)
    case "${1-}" in
      collect) cmd_pri_collect ;;
      apply) cmd_pri_apply ;;
      *) frc_usage; exit 2 ;;
    esac ;;
  index-row) cmd_index_row ;;
  index-migrate) cmd_index_migrate ;;
  usage) cmd_usage ;;
  ""|-h|--help|help) frc_usage; exit 2 ;;
  *) echo "fr_cmd.sh: 알 수 없는 하위 명령: ${CMD}" >&2; frc_usage; exit 2 ;;
esac
exit $?
