#!/usr/bin/env bash
# test_judge_runs_report.sh — judge_runs_report.sh(rd review judge-stats) 집계 검증
#   임시 디렉터리에 세션 fixture 를 만들고 출력의 표 줄을 비교한다.
set -uo pipefail
# macOS awk 는 en_US.UTF-8 에서만 서로 다른 한글을 == 로 같다고 한다. 그런 환경이면 이 파일을 그 로캘로 돌려
# 한글 이름을 비교하는 제품 awk 에서 LC_ALL=C 가 빠지는 회귀를 잡는다.
if LC_ALL=en_US.UTF-8 awk 'BEGIN{exit !("상세"=="제목")}' 2>/dev/null; then export LC_ALL=en_US.UTF-8; fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="${RD_JUDGE_REPORT_TEST_SRC_DIR:-$script_dir}"

FAIL=0
pass() { printf '  PASS  %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; FAIL=1; }
has_line() { if grep -qxF -- "$2" "$1"; then pass "$3"; else fail "$3 (줄 없음: [$2])"; fi; }
no_text()  { if grep -qF -- "$2" "$1"; then fail "$3 ([$2] 있음)"; else pass "$3"; fi; }

TMP="$(mktemp -d)" || { echo "test_judge_runs_report.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
[[ -n "$TMP" && -d "$TMP" ]] || { echo "test_judge_runs_report.sh: 임시 디렉터리 검증 실패" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT
T=$'\t'
HDR="# turn${T}round${T}trigger${T}candidate${T}model${T}id${T}verdict${T}category${T}detail${T}status${T}epoch"

# mk_session <dir> <status> <closure>
mk_session() {
  mkdir -p "$1"
  printf '# Review Session\n\n## Status\n%s\n\n## Closure Reason\n<!-- 안내 -->\n%s\n\n## Current Owner\nUser\n' "$2" "$3" > "$1/SESSION.md"
}
# mk_turns <dir> <마지막 턴> — 001 부터 홀수는 author, 짝수는 reviewer
mk_turns() {
  local i; mkdir -p "$1/turns"
  for ((i = 1; i <= $2; i++)); do
    if ((i % 2)); then : > "$1/turns/$(printf '%03d' "$i")_author.md"; else : > "$1/turns/$(printf '%03d' "$i")_reviewer.md"; fi
  done
}
# mk_metrics <dir> <리뷰어 턴...> — turns/ 없는 사본의 대체 기록
mk_metrics() {
  local d="$1" t; shift
  printf '# turn\treview_type\ttool\n' > "$d/turn_metrics.tsv"
  for t in "$@"; do printf '%s\tdiff-review\tcodex\n' "$t" >> "$d/turn_metrics.tsv"; done
}
judge_row() { printf '%s\n' "$*" | tr '|' '\t'; }

P1="$TMP/proj1/rd-workflow-workspace/handoffs/review_pipeline"
# S1: turns/ 012 까지, 006 실패·008 성공(이의 2)·010 성공(판정 없음 1), closed
mk_session "$P1/S1" closed reviewer-no-objection; mk_turns "$P1/S1" 12
{ printf '%s\n' "$HDR"
  judge_row '006|3|oos|claude:-:-|claude-opus|-|-|-|-|fail|1'
  judge_row '008|4|round|claude:-:-|claude-opus|F3|지금 고침|요청·AC 이탈|-|ok|2'
  judge_row '008|4|round|claude:-:-|claude-opus|F5|알려진 한계|드문 조건|조건|ok|2'
  judge_row '010|5|round|claude:-:-|claude-opus|F3|판정 없음|-|-|ok|3'
} > "$P1/S1/judge_runs.tsv"
# S2: 판정 없음, turns/ 없이 turn_metrics.tsv 만(리뷰어 턴 7개), closed → 4번째 뒤 3
mk_session "$P1/S2" closed -; mk_metrics "$P1/S2" 002 004 006 008 010 012 014
# S3: 판정 없음, 리뷰어 턴 6개, awaiting-user → 4번째 뒤 2
mk_session "$P1/S3" awaiting-user ""; mk_turns "$P1/S3" 12
# S4: 판정 없음, 리뷰어 턴 3개 → 비교에서 빠짐
mk_session "$P1/S4" closed -; mk_turns "$P1/S4" 6

# 두 번째 위치: 세션들이 든 디렉터리. S1 의 덜 진행된 사본(무시돼야 함)과 진행 중인 S5.
P2="$TMP/other"
mk_session "$P2/S1" awaiting-author -; mk_turns "$P2/S1" 8
{ printf '%s\n' "$HDR"; judge_row '008|4|round|codex:dup:-|dup-model|F3|지금 고침|기본 경로|-|ok|2'; } > "$P2/S1/judge_runs.tsv"
mk_session "$P2/S5" awaiting-reviewer -; mk_metrics "$P2/S5" 002 004 006 008 010
{ printf '%s\n' "$HDR"; judge_row '008|4|round|codex:gpt-x:high|gpt-x|F2|걷어냄|기본 경로|장치|ok|2'; } > "$P2/S5/judge_runs.tsv"

OUT="$TMP/out.txt"
bash "$SRC_DIR/judge_runs_report.sh" "$TMP/proj1" "$P2" > "$OUT" 2>"$TMP/err.txt"
echo "== 모델별 분포 =="
has_line "$OUT" "claude:-:-${T}claude-opus${T}3${T}2${T}1${T}3${T}1${T}1${T}0${T}1" "R1 후보·모델별 실행·성공·실패·이의·판정 수"
has_line "$OUT" "codex:gpt-x:high${T}gpt-x${T}1${T}1${T}0${T}1${T}0${T}0${T}1${T}0" "R2 다른 위치의 다른 모델 행"
no_text "$OUT" "codex:dup" "R3 같은 세션 ID 의 덜 진행된 사본은 세지 않음"
has_line "$OUT" "드문 조건${T}0${T}1${T}0" "R4 범주별 판정"
echo "== 판정 뒤 턴 =="
has_line "$OUT" "S1${T}008${T}2${T}012${T}4${T}2${T}closed${T}reviewer-no-objection" "R5 첫 성공 판정 뒤 턴(실패 판정은 기준 아님)"
has_line "$OUT" "S5${T}008${T}1${T}010${T}2${T}1${T}awaiting-reviewer (진행 중)${T}-" "R6 turns/ 없는 세션은 turn_metrics.tsv 의 리뷰어 행으로"
has_line "$OUT" "끝난 세션(closed·awaiting-user)의 판정 뒤 턴: 세션 1개, 평균 4.0, 중앙값 4" "R7 진행 중 세션은 통계에서 뺌"
echo "== 비교 기준 =="
has_line "$OUT" "판정 없는 세션(4번째 Reviewer 턴 뒤): 세션 2개, 평균 2.5, 중앙값 2.5" "R8 판정 없는 끝난 세션의 4번째 Reviewer 턴 뒤"
echo "== rd 연결 =="
if (cd "$TMP" && bash "$SRC_DIR/rd" review judge-stats "$TMP/proj1" "$P2") 2>/dev/null | cmp -s - "$OUT"; then pass "R9 rd review judge-stats 가 같은 출력"; else fail "R9 rd review judge-stats 출력이 다름"; fi

if [[ "$FAIL" -ne 0 ]]; then echo "--- 출력 ---"; cat "$OUT"; cat "$TMP/err.txt"; exit 1; fi
echo "test_judge_runs_report.sh: 모두 통과"
