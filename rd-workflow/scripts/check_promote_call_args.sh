#!/usr/bin/env bash
# check_promote_call_args.sh — 활성 자료의 promote.sh 실행 예시가 시작 상태 인자를
# 갖는지 정적으로 점검한다. 사용: bash check_promote_call_args.sh [root]
#
# 활성 자료의 정의 (change spec D2-3): _ROOT_FILES/ · rd-workflow/ · scripts/ · CLAUDE.md · AGENTS.md
# (프로젝트 규칙은 AGENTS.md 에 있고 CLAUDE.md 가 그 파일을 import 한다. 없는 대상은 건너뛴다.)
# 제외: rd-workflow-workspace/ — 과거 plan·report·handoffs 는 그 시점의 사실을 적은
#       불변 이력이다. 지금 계약에 맞춰 고치면 이력이 아니게 된다.
# 이 경계를 바꾸려면 change spec D2-3 을 함께 고친다.
# 지속 게이트이므로 fail-closed 다 — 점검 자체가 실패하면 통과가 아니라 실패로 끝난다.
# set -e 없이 두면 임시 파일 쓰기 실패나 잘못된 root 가 "위반 0건" 으로 보인다.
#
# 종료 코드: 0 위반 0건 / 1 위반 있음(목록을 stderr) / 2 점검 자체가 성립하지 않음.
# 2 를 따로 두는 이유는 소비처가 "검사했고 깨끗했다" 와 "검사하지 못했다" 를 구분해야
# 하기 때문이다. 2 를 0 으로 뭉개면 게이트가 조용히 죽는다.
set -uo pipefail
ROOT="${1:-.}"
TARGETS="_ROOT_FILES rd-workflow scripts CLAUDE.md AGENTS.md"
FIND_MARKER="__FIND_FAILED__"
# 실행 예시 판정 (change spec §2): `bash` 직후(옵션 토큰은 건너뜀) 같은 토큰이
# promote.sh 로 끝나야 실행 예시로 본다. 토큰은 공백과 셸 구분자(; | & < > ( ))에서 끊긴다.
# 한계: `bash -c "… promote.sh"` 처럼 사이에 다른 단어가 끼는 호출과 공백이 든 인용 경로는
# 잡지 않는다. 활성 자료에 없고, 지원하려면 따옴표 짝을 해석하는 셸 파서가 필요하다.
PROMOTE_CALL_RE='(^|[^[:alnum:]_./-])bash[[:space:]]+(-[^[:space:];|&<>()]+[[:space:]]+)*[^[:space:];|&<>()]*promote\.sh([^[:alnum:]_./-]|$)'

if [[ ! -d "$ROOT" ]]; then
  echo "check_promote_call_args: 점검 루트가 디렉터리가 아닙니다: '$ROOT'" >&2
  exit 2
fi

# 점검 대상이 하나도 없으면 "위반 0건" 이 아니라 "아무것도 검사하지 못함" 이다.
# 경로 오타나 트리 구조 변경이 조용히 게이트를 무력화하는 것을 막는다.
found_targets=0
for tgt in $TARGETS; do
  [[ -e "$ROOT/$tgt" ]] && found_targets=$((found_targets+1))
done
if [[ "$found_targets" -eq 0 ]]; then
  echo "check_promote_call_args: 점검 대상이 없습니다 — '$ROOT' 아래에 다음이 하나도 없습니다: $TARGETS" >&2
  exit 2
fi

TMP="$(mktemp)" || { echo "check_promote_call_args: 임시 파일을 만들 수 없습니다." >&2; exit 2; }
trap 'rm -f "$TMP"' EXIT
# 신호를 받으면 끝낸다. 임시 파일만 지우고 계속하면 모은 위반이 사라져 "위반 0건" 으로 통과한다.
trap 'exit 130' INT
trap 'exit 143' TERM

rc=0
# 점검 대상은 "사람이 읽고 그대로 실행하는 안내 예시" 다 (change spec D2-3 의 활성 자료).
# 아래 셋은 그 성격이 아니므로 제외한다 — 제외하지 않으면 게이트가 자기 자신과
# 테스트를 위반으로 보고, 그것을 없애려면 회귀 fixture 에 --size 를 넣어야 해서
# "위반을 실제로 잡는가" 를 검증하는 케이스가 검증력을 잃는다.
#   ① 이 스크립트 자신 — 패턴 문자열(`*bash*promote.sh*`)이 자기 검사에 걸리는 순환.
#   ② `test_*.sh` — 의도적 위반 fixture 를 만드는 것이 그 파일의 일이다.
#   ③ `promote.sh "$@"`·`promote.sh "${배열[@]}"`(재실행 안내용 `$(printf ' %q' "${배열[@]}")` 포함) 형태 — 인자를
#      그대로 넘기는 래퍼는 시작 상태를 그 줄에 적지 않는다. 시작 상태는 배열을 만드는 줄이 갖는다.
# ①②는 파일 단위, ③은 줄 단위 제외다.
SELF_BASE="$(basename "${BASH_SOURCE[0]}")"
# 논리 줄 이어붙이기 + 후보 추림을 awk 1회로 한다. getline 대신 보류 버퍼를 쓴다 —
# 여러 파일을 한 awk 가 읽으면 getline 이 다음 파일 첫 줄을 끌어온다.
JOIN_AWK='
function emit(fn, s) { if (index(s, "promote.sh")) printf "%s\034%s\n", fn, s }
FNR == 1 && have { emit(pfile, pend); have = 0 }
{
  line = have ? pend " " $0 : $0; have = 0
  if (line ~ /\\[ \t]*$/) { sub(/\\[ \t]*$/, "", line); pend = line; pfile = FILENAME; have = 1; next }
  emit(FILENAME, line)
}
END { if (have) emit(pfile, pend) }'
for tgt in $TARGETS; do
  [[ -e "$ROOT/$tgt" ]] || continue
  find "$ROOT/$tgt" -type f \( -name '*.md' -o -name '*.sh' \) \
       ! -name "$SELF_BASE" ! -name 'test_*.sh' -exec awk "$JOIN_AWK" {} + \
    || printf '%s\n' "$FIND_MARKER"
done | while IFS=$'\034' read -r f logical; do
  if [[ "$f" == "$FIND_MARKER" ]]; then printf '%s\n' "$FIND_MARKER"; continue; fi
  [[ "$logical" =~ $PROMOTE_CALL_RE ]] || continue
  case "$logical" in *usage:*) continue ;; esac
  case "$logical" in *promote.sh\ \"\$@\"*) continue ;; esac
  case "$logical" in *promote.sh\ \"\$\{*\[@\]\}\"*|*promote.sh\$\(printf\ *\"\$\{*\[@\]\}\"*) continue ;; esac
  case "$logical" in *--size*|*--status*) continue ;; esac
  printf '%s: %s\n' "${f#$ROOT/}" "$logical"
done >> "$TMP" || { echo "check_promote_call_args: 점검 실행이 실패했습니다." >&2; exit 2; }

if grep -q "$FIND_MARKER" "$TMP" 2>/dev/null; then
  echo "check_promote_call_args: 파일 목록 또는 파일 내용을 읽지 못했습니다 — 점검 결과를 신뢰할 수 없습니다." >&2
  exit 2
fi

if [[ -s "$TMP" ]]; then
  echo "시작 상태 인자(--size|--status)가 없는 promote.sh 실행 예시:" >&2
  sed 's/^/  /' "$TMP" >&2
  echo "  → --size large (큰 작업) 또는 --size small (작은 작업) 을 추가하세요." >&2
  rc=1
fi
exit "$rc"
