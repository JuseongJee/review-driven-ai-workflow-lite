#!/usr/bin/env bash
# test_merge_fr_index.sh — FUTURE_REQUESTS.md 행 집합 3-way 병합 단위 테스트 (self_test lifecycle 그룹)
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
M="$SCRIPT_DIR/merge_fr_index.sh"
T="$(mktemp -d)" || { echo "test_merge_fr_index.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$T" && -d "$T" ]] || { echo "test_merge_fr_index.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
pass() { PASS=$((PASS+1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL+1)); echo "  FAIL: $1" >&2; }
hdr='# FUTURE_REQUESTS

설명 문단.

## 인덱스

| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |
|------|------|------|------|------|----------|------|'
rowA='| 2026-01-01 | a | 요약a | tooling | idea | - | [상세](items/2026-01-01-a.md) |'
rowB='| 2026-01-02 | b | 요약b | tooling | idea | - | [상세](items/2026-01-02-b.md) |'
rowX='| 2026-01-03 | x | 요약x | tooling | idea | - | [상세](items/2026-01-03-x.md) |'
rowY='| 2026-01-04 | y | 요약y | tooling | idea | - | [상세](items/2026-01-04-y.md) |'
rowA2='| 2026-01-01 | a | 요약a | tooling | validated | P1 | [상세](items/2026-01-01-a.md) |'
rowA3='| 2026-01-01 | a | 요약a | tooling | dropped | - | [상세](items/2026-01-01-a.md) |'
mk() { printf '%s\n' "$hdr" "${@}" > "$T/$F"; }  # mk 는 F 변수의 파일명에 쓴다
run() { bash "$M" "$T/base" "$T/ours" "$T/theirs" > "$T/out" 2> "$T/err"; echo $?; }

# 1) 동일 행을 양쪽이 추가 + ours 가 하나 더 추가 (AC 13 변형: 기본 브랜치에 다른 행 직접 추가)
F=base mk "$rowA"; F=ours mk "$rowA" "$rowX" "$rowY"; F=theirs mk "$rowA" "$rowX"
[[ "$(run)" == 0 ]] && [[ "$(cat "$T/out")" == "$(printf '%s\n' "$hdr" "$rowA" "$rowX" "$rowY")" ]] \
  && pass "동일 추가 X 는 한 번, ours 추가 Y 유지" || fail "동일 추가 — $(cat "$T/out" "$T/err")"
# 2) 서로 다른 행 추가 (ours 먼저, theirs 다음)
F=base mk "$rowA"; F=ours mk "$rowA" "$rowX"; F=theirs mk "$rowA" "$rowY"
[[ "$(run)" == 0 ]] && [[ "$(cat "$T/out")" == "$(printf '%s\n' "$hdr" "$rowA" "$rowX" "$rowY")" ]] \
  && pass "서로 다른 추가 → ours 순서 뒤 theirs" || fail "서로 다른 추가 — $(cat "$T/out" "$T/err")"
# 3) theirs 가 행 삭제(FR done), ours 는 행 추가
F=base mk "$rowA" "$rowB"; F=ours mk "$rowA" "$rowB" "$rowX"; F=theirs mk "$rowB"
[[ "$(run)" == 0 ]] && [[ "$(cat "$T/out")" == "$(printf '%s\n' "$hdr" "$rowB" "$rowX")" ]] \
  && pass "theirs 삭제 + ours 추가" || fail "삭제+추가 — $(cat "$T/out" "$T/err")"
# 4) 한쪽만 행 수정 → 수정 반영
F=base mk "$rowA"; F=ours mk "$rowA2"; F=theirs mk "$rowA"
[[ "$(run)" == 0 ]] && [[ "$(cat "$T/out")" == "$(printf '%s\n' "$hdr" "$rowA2")" ]] \
  && pass "ours 만 수정 → 반영" || fail "한쪽 수정 — $(cat "$T/out" "$T/err")"
# 5) 같은 행을 양쪽이 다르게 수정 → 충돌
F=base mk "$rowA"; F=ours mk "$rowA2"; F=theirs mk "$rowA3"
[[ "$(run)" == 1 && ! -s "$T/out" ]] && pass "양쪽 상이 수정 → rc 1, stdout 없음" || fail "충돌 미감지 — $(cat "$T/out")"
# 6) 서문을 양쪽이 다르게 수정 → 충돌
F=base mk "$rowA"; F=ours mk "$rowA"; F=theirs mk "$rowA"
printf '%s\n' "${hdr/설명 문단./ours 문단.}" "$rowA" > "$T/ours"; printf '%s\n' "${hdr/설명 문단./theirs 문단.}" "$rowA" > "$T/theirs"
[[ "$(run)" == 1 ]] && pass "서문 상이 수정 → rc 1" || fail "서문 충돌 미감지"
# 7) 한 파일 안 제목 중복 → 충돌
F=base mk "$rowA"; F=ours mk "$rowA" "$rowA2"; F=theirs mk "$rowA"
[[ "$(run)" == 1 ]] && pass "제목 중복 → rc 1" || fail "중복 미감지"
# 8~11) malformed 입력은 fail-closed (archive 가 손상된 인덱스를 merge 커밋으로 확정하지 못하게)
F=base mk "$rowA"; F=ours mk "$rowA"; printf '# 표 없음\n' > "$T/theirs"
[[ "$(run)" == 1 && ! -s "$T/out" ]] && pass "표 없는 입력 → rc 1, stdout 없음" || fail "표 없음 미감지"
F=base mk "$rowA"; F=ours mk "$rowA" '| 2026-01-05 |  | 빈 제목 | tooling | idea | - | x |'; F=theirs mk "$rowA"
[[ "$(run)" == 1 ]] && pass "빈 제목 행 → rc 1" || fail "빈 제목 미감지"
F=base mk "$rowA"; F=ours mk "$rowA" '| 2026-01-05 | short | 컬럼 부족 |'; F=theirs mk "$rowA"
[[ "$(run)" == 1 ]] && pass "컬럼 수 불일치 → rc 1" || fail "컬럼 수 미감지"
F=base mk "$rowA"; F=ours mk "$rowA" '' '## 다른 절' '| 날짜 | 제목 |' '|---|---|'; F=theirs mk "$rowA"
[[ "$(run)" == 1 ]] && pass "표 뒤 본문·둘째 표 → rc 1" || fail "둘째 표 미감지"
F=base mk "$rowA"; F=ours mk "$rowA"; printf '%s\n' '# FUTURE_REQUESTS' '' '| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |' '|---|---|---|' "$rowA" > "$T/theirs"
[[ "$(run)" == 1 ]] && pass "구분선 컬럼 수 불일치 → rc 1" || fail "구분선 컬럼 수 미감지"
# 스키마 변경(theirs 헤더·기존 행 8열) + 반대편 행 추가(ours 7열): 입력 셋은 각각 유효하지만 결과는 malformed → 충돌로 처리(rc 1, stdout 없음)
hdr8="${hdr%|------|------|------|------|------|----------|------|}"; hdr8="${hdr8/| 상세 |/| 상세 | GitHub |}|------|------|------|------|------|----------|------|--------|"
rowA8='| 2026-01-01 | a | 요약a | tooling | idea | - | [상세](items/2026-01-01-a.md) | - |'
F=base mk "$rowA"; F=ours mk "$rowA" "$rowX"; printf '%s\n' "$hdr8" "$rowA8" > "$T/theirs"
[[ "$(run)" == 1 && ! -s "$T/out" ]] && pass "스키마 변경 + 반대편 행 추가 → rc 1(결과 컬럼 불일치)" || fail "스키마 변경 병합 통과 — $(cat "$T/out" "$T/err")"

# 14~16) 셀 본문의 파이프 — 컬럼 분해는 GFM 과 같게 이스케이프되지 않은 `|` 로만 나눈다
#   (fr-index-merge-escaped-pipe: `split($0,t,"|")` 가 `\|` 를 구분자로 오인해 정상 행을 거부했다)
rowEsc='| 2026-01-05 | e | `foo `\|`\| true` 를 붙임 | bug | idea | P2 | [상세](items/2026-01-05-e.md) |'
F=base mk "$rowA"; F=ours mk "$rowA" "$rowEsc"; F=theirs mk "$rowA"
[[ "$(run)" == 0 ]] && [[ "$(cat "$T/out")" == "$(printf '%s\n' "$hdr" "$rowA" "$rowEsc")" ]] \
  && pass "이스케이프된 \\| 는 구분자가 아니고 원본 바이트가 보존된다" || fail "이스케이프 파이프 — rc=$(run) $(cat "$T/err")"

rowRaw='| 2026-01-06 | r | `grep -c x | wc -l` 로 셈 | bug | idea | P2 | [상세](items/2026-01-06-r.md) |'
F=base mk "$rowA"; F=ours mk "$rowA" "$rowRaw"; F=theirs mk "$rowA"
[[ "$(run)" == 1 && ! -s "$T/out" ]] && grep -q "ours 10행" "$T/err" \
  && grep -qF '`\|` 로 이스케이프' "$T/err" \
  && grep -qF '구분자로 센 위치: >|< 2026-01-06 >|< r >|< `grep -c x >|< wc -l` 로 셈 >|<' "$T/err" \
  && pass "이스케이프 안 된 생 | 는 거부되고 메시지에 행 번호·이스케이프 안내가 담긴다" || fail "생 파이프 — rc=$(run) err=$(cat "$T/err")"

# `\\|` = 본문 역슬래시 + 구분자. 아래 행은 그래서 8열로 세어져 헤더(7열)와 어긋난다 (분해기의 역슬래시 처리 검증)
rowBs='| 2026-01-07 | s | 경로는 `C:\\| 뒤 | bug | idea | P2 | [상세](items/2026-01-07-s.md) |'
F=base mk "$rowA"; F=ours mk "$rowA" "$rowBs"; F=theirs mk "$rowA"
[[ "$(run)" == 1 && ! -s "$T/out" ]] && pass "\\\\| 는 본문 역슬래시 + 구분자로 세어진다" || fail "\\\\| 처리 — rc=$(run) $(cat "$T/out" "$T/err")"

# 17) 이중 백틱 스팬 안의 생 | — 진단은 백틱 문법을 해석하지 않으므로 스팬 길이에 무관하게 같다
rowRaw2='| 2026-01-08 | t | ``code | span`` 안 | bug | idea | P2 | [상세](items/2026-01-08-t.md) |'
F=base mk "$rowA"; F=ours mk "$rowA" "$rowRaw2"; F=theirs mk "$rowA"
[[ "$(run)" == 1 && ! -s "$T/out" ]] && grep -qF '구분자로 센 위치: >|< 2026-01-08 >|< t >|< ``code >|< span`` 안 >|<' "$T/err" \
  && pass "이중 백틱 스팬도 같은 진단(구분자 표시)을 받는다" || fail "이중 백틱 — rc=$(run) err=$(cat "$T/err")"

# 18~21) 칸 단위 재판정 (fr-index-merge-cell-level: 2026-11-07 changelog 발행이 우선순위만·상태만 바꾼 한 행에서 멈췄다)
rowC='| 2026-01-09 | c | `a `\|` b` 요약 | tooling | idea | P3 | [상세](items/2026-01-09-c.md) |'
rowCo='| 2026-01-09 | c | `a `\|` b` 요약 | tooling | idea | P2 | [상세](items/2026-01-09-c.md) |'
rowCt='| 2026-01-09 | c | `a `\|` b` 요약 | tooling | done | P3 | [상세](items/2026-01-09-c.md) |'
rowCm='| 2026-01-09 | c | `a `\|` b` 요약 | tooling | done | P2 | [상세](items/2026-01-09-c.md) |'
F=base mk "$rowA" "$rowC"; F=ours mk "$rowA" "$rowCo"; F=theirs mk "$rowA" "$rowCt"
[[ "$(run)" == 0 ]] && [[ "$(cat "$T/out")" == "$(printf '%s\n' "$hdr" "$rowA" "$rowCm")" ]] \
  && pass "다른 칸 수정은 칸 단위로 합쳐지고 \\| 요약은 보존된다" || fail "칸 단위 병합 — $(cat "$T/out" "$T/err")"
# 두 칸(상태·우선순위)을 양쪽이 다르게 수정 → 충돌 칸 이름을 헤더 순서대로 모두 알린다
rowCv='| 2026-01-09 | c | `a `\|` b` 요약 | tooling | validated | P2 | [상세](items/2026-01-09-c.md) |'
rowCd='| 2026-01-09 | c | `a `\|` b` 요약 | tooling | dropped | P1 | [상세](items/2026-01-09-c.md) |'
F=base mk "$rowA" "$rowC"; F=ours mk "$rowA" "$rowCv"; F=theirs mk "$rowA" "$rowCd"
[[ "$(run)" == 1 && ! -s "$T/out" ]] && [[ "$(cat "$T/err")" == 'merge_fr_index: 행 충돌(같은 칸을 양쪽이 다르게 수정): c — 칸: 상태, 우선순위' ]] \
  && pass "같은 칸 상이 수정 → rc 1, 충돌 칸 이름 모두 안내" || fail "같은 칸 충돌 — rc=$(run) err=$(cat "$T/err")"
# 행 삭제 대 칸 수정 → 칸 단위로 풀지 않는다
F=base mk "$rowA" "$rowC"; F=ours mk "$rowA" "$rowCo"; F=theirs mk "$rowA"
[[ "$(run)" == 1 && ! -s "$T/out" ]] && grep -qF '행 충돌(양쪽 상이 수정): c' "$T/err" \
  && pass "행 삭제 대 칸 수정 → rc 1" || fail "삭제 대 수정 — rc=$(run) $(cat "$T/out" "$T/err")"
# 열 이름만 바꾼 헤더(칸 수 같음) + 서로 다른 칸 수정 → 칸 의미가 다를 수 있어 풀지 않는다
hdrR="${hdr/| 상태 |/| 진행 |}"
F=base mk "$rowA" "$rowC"; F=ours mk "$rowA" "$rowCo"; printf '%s\n' "$hdrR" "$rowA" "$rowCt" > "$T/theirs"
[[ "$(run)" == 1 && ! -s "$T/out" ]] && pass "헤더가 다르면 칸 단위로 풀지 않음 → rc 1" || fail "헤더 상이 칸 병합 — $(cat "$T/out" "$T/err")"

# 22~30) 표 본문의 한 줄 HTML 주석은 집합 원소로 보존된다 (archive-publish-fixes D2: done 처리가 남긴 주석 줄에서 병합이 멈췄다)
cm='<!-- (2026-11-07) old → done, 인덱스에서 삭제 -->'
cm2='<!-- (2026-11-17) b → done -->'
# ok <이름> <기대 줄...> — rc 0 과 출력 전체를 본다
ok() { local nm="$1"; shift; local rc; rc="$(run)"
  [[ "$rc" == 0 ]] && [[ "$(cat "$T/out")" == "$(printf '%s\n' "$hdr" "$@")" ]] \
    && pass "$nm" || fail "$nm — rc=$rc $(cat "$T/out" "$T/err")"; }
F=base mk "$rowA" "$cm" "$rowB" "$rowX"; F=ours mk "$rowA" "$cm" "$rowX"; F=theirs mk "$rowA" "$cm" "$rowB"
ok "a 주석 줄이 있는 표에서 양쪽 행 삭제가 합쳐지고 주석은 남는다" "$rowA" "$cm"
F=base mk "$rowA" "$cm" "$rowB"; F=ours mk "$cm" "$rowB"; F=theirs mk "$rowA" "$cm" "$rowB"
ok "a2 주석 앞 행이 지워져도 주석은 base 순서 자리에 남는다" "$cm" "$rowB"
F=base mk "$rowA" "$rowB" "$rowX"; F=ours mk "$rowA" "$cm2" "$rowX"; F=theirs mk "$rowA" "$rowB" "$rowX" "$rowY"
ok "b 새 주석은 그쪽 파일의 앞 원소 뒤에 들어가고 반대편 새 행은 끝에 붙는다" "$rowA" "$cm2" "$rowX" "$rowY"
F=base mk "$rowA" "$rowB"; F=ours mk "$rowA" "$cm2"; F=theirs mk "$rowA" "$cm2"
ok "c 양쪽이 같은 새 주석을 넣으면 한 번만 남는다" "$rowA" "$cm2"
F=base mk "$rowA" "$cm" "$rowB"; F=ours mk "$rowA" "$rowB"; F=theirs mk "$rowA" "$cm" "$rowB"
ok "d 한쪽이 지운 base 주석은 사라진다" "$rowA" "$rowB"
F=base mk "$rowA" "$cm" "$rowB"; F=ours mk "$rowA" "$cm2" "$rowB"; F=theirs mk "$rowA" "$cm" "$rowB"
ok "d2 한쪽이 주석 글을 바꾸면 바뀐 글만 남는다" "$rowA" "$cm2" "$rowB"
F=base mk "$rowA" "$cm" "$rowB" "$cm"; F=ours mk "$rowA" "$cm" "$rowB" "$cm" "$rowX"; F=theirs mk "$rowA" "$cm" "$rowB" "$cm"
ok "e 같은 글의 주석 두 줄이 모두 보존된다" "$rowA" "$cm" "$rowB" "$cm" "$rowX"
F=base mk "$rowA" "$cm" "$rowB" "$cm"; F=ours mk "$rowA" "$cm" "$rowB"; F=theirs mk "$rowA" "$cm" "$rowB" "$cm" "$rowX"
ok "e2 같은 글의 주석 두 줄 중 한쪽이 지운 줄만 사라진다" "$rowA" "$cm" "$rowB" "$rowX"
F=base mk "$rowA"; F=ours mk "$cm2" "$rowA"; F=theirs mk "$rowA"
ok "f 앞 원소가 없는 새 주석은 표 본문 맨 앞에 들어간다" "$cm2" "$rowA"
F=base mk "$rowA"; F=ours mk "$rowA" '<!-- 시작' '끝 -->'; F=theirs mk "$rowA"
[[ "$(run)" == 1 && ! -s "$T/out" ]] && grep -qF 'ours 10행 — 표 뒤 내용이 base 와 다릅니다(세 판이 같아야 합니다): <!-- 시작' "$T/err" \
  && pass "g 한쪽만 넣은 여러 줄 주석은 표 뒤 내용으로 거부된다 → rc 1" || fail "g 여러 줄 주석 허용됨 — $(cat "$T/out" "$T/err")"

# 31~39) 표 뒤의 절 — 세 판이 바이트까지 같을 때만 그대로 두고 행을 병합한다 (fr-index-merge-trailing-sections)
tail_='
## 완료 항목 (아카이브)

| 날짜 | 제목 | 요약 |
|---|---|---|
| 2025-12-01 | old | 끝남 |

맺음말'
rowB2="${rowB/| idea |/| done |}"
# no <이름> <오류 문구> — rc 1, stdout 없음, 오류 문구를 본다
no() { local rc; rc="$(run)"; [[ "$rc" == 1 && ! -s "$T/out" ]] && grep -qF "$2" "$T/err" && pass "$1" || fail "$1 — rc=$rc $(cat "$T/out" "$T/err")"; }
F=base mk "$rowA" "$rowB" "$tail_"; F=ours mk "$rowA2" "$rowB" "$tail_"; F=theirs mk "$rowA" "$rowB2" "$rowX" "$tail_"
ok "h 세 판의 절(표 포함)이 같으면 행만 병합하고 절은 그대로 남는다" "$rowA2" "$rowB2" "$rowX" "$tail_"
F=base mk "$rowA" "$tail_"; F=ours mk "$rowA2" "$tail_"; F=theirs mk "$rowA" "${tail_/| 끝남 |/| 끝남 |
| 2025-12-02 | new | 끝남 |}"
no "i 한쪽만 절에 행을 더해도 거부하고 처음 다른 줄을 알린다" 'theirs 16행 — 표 뒤 내용이 base 와 다릅니다(세 판이 같아야 합니다): | 2025-12-02 | new | 끝남 |'
F=ours mk "$rowA2"; F=theirs mk "$rowA" "$tail_"
no "j 한쪽이 절을 통째로 지우면 거부한다" 'ours — 표 뒤 내용이 base 와 다릅니다(세 판이 같아야 합니다). base 10행이 없습니다: '
F=base mk "$rowA" '' "$rowB"; cp "$T/base" "$T/ours"; cp "$T/base" "$T/theirs"
no "k 빈 줄로 끊긴 표는 세 판이 같아도 거부한다" 'base 11행 — 표가 둘 이상 있습니다'
F=base mk "$rowA" "$tail_" '' ''; F=ours mk "$rowA2" "$tail_" '' ''; cp "$T/base" "$T/theirs"
[[ "$(run)" == 0 ]] && cmp -s "$T/out" "$T/ours" && pass "n 절 뒤의 파일 끝 빈 줄까지 그대로 남는다" || fail "n 파일 끝 빈 줄 — $(cat "$T/err")"
F=base mk "$rowA" "$tail_"; F=ours mk "$rowA2" "$tail_"; printf '%s\n' "$hdr" "$rowA" > "$T/theirs"; printf '%s' "$tail_" >> "$T/theirs"
no "o 절이 있으면 파일 끝 개행만 달라도 거부한다" 'theirs — 표 뒤 내용이 base 와 다릅니다(세 판이 같아야 합니다): 파일 끝의 개행'
F=base mk "$rowA" '## 완료' 2026.10; F=ours mk "$rowA2" '## 완료' 2026.10; F=theirs mk "$rowA" '## 완료' 2026.1
no "p 숫자로 읽히는 줄도 글자로 비교해 처음 다른 줄을 알린다" 'theirs 11행 — 표 뒤 내용이 base 와 다릅니다(세 판이 같아야 합니다): 2026.1'
# macOS awk 는 이 로캘에서 다른 한글 문자열을 같다고 본다. 로캘이 없는 환경에서는 C 로 돌아 그대로 통과한다.
export LC_ALL=en_US.UTF-8
F=base mk "$rowA" "$tail_"; F=ours mk "$rowA2" "$tail_"; F=theirs mk "$rowA" "${tail_/맺음말/달라짐}"
no "l en_US.UTF-8 에서도 글자 수가 같은 한글 차이를 다른 절로 본다" 'theirs 17행 — 표 뒤 내용이 base 와 다릅니다'
F=base mk "$rowA"; F=ours mk "${rowA/요약a/가나a}"; F=theirs mk "${rowA/요약a/다라a}"
no "m en_US.UTF-8 에서도 한글 칸의 상이 수정을 충돌로 본다" '행 충돌(같은 칸을 양쪽이 다르게 수정): a — 칸: 요약'
unset LC_ALL

echo "merge_fr_index: PASS=$PASS FAIL=$FAIL"
[[ "$FAIL" == 0 ]]
