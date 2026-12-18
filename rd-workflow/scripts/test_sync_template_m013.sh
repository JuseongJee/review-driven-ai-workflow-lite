#!/usr/bin/env bash
# test_sync_template_m013.sh — migrate M013 시험 (C6b: template 절 걷어내기·목차 보충·modified 질문·결정 반영·기준본 변경·fence·서두 keep·AGENTS.md 제목 keep)
# fixture 는 mktemp -d 아래에만 만든다. 네트워크·실제 프로젝트 접근 없음.
# 호출 경로: _tpl_migrate.py 가 소스 디렉터리에 있으면 `migrate M013` 하위 명령, 없으면 _tpl_m013.run 직접 호출 보조(M013<TAB>상태 + 세부 줄).
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FAIL=0
WORK="$(mktemp -d)" || { echo "test_sync_template_m013.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$WORK" && -d "$WORK" ]] || { echo "test_sync_template_m013.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
WORK="$(cd -P "$WORK" && pwd)"   # /var → /private/var 정규화(경로 문자열 비교용)
trap 'rm -rf "$WORK"' EXIT
# shellcheck source=_tpl_test_common.sh
source "$SCRIPT_DIR/_tpl_test_common.sh"

TAB=$'\t'
# m013 <프로젝트> <clone> [제목=값 ...] — 결정은 --decide 인자로 넘긴다. TPL_OUT·TPL_RC 에 저장
m013() {
  local proj="$1" clone="$2"; shift 2
  if [[ -e "$TPL_SRC/_tpl_migrate.py" ]]; then
    local args=() d
    for d in "$@"; do args+=(--decide "$d"); done
    tpl_run "$proj" "$clone" migrate M013 ${args[@]+"${args[@]}"}
    # 상태 줄은 앞 두 칸(M013<TAB>상태)만, 세부 줄은 앞 두 칸 들여쓰기를 뗀다
    TPL_OUT="$(printf '%s\n' "$TPL_OUT" | awk -F'\t' 'NR==1 { print $1 "\t" $2; next } { sub(/^  /, ""); print }')"
  else
    TPL_OUT="$(cd "$proj" && python3 -B - "$clone" "$@" <<PY 2>"$WORK/.tpl_err"
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, "$TPL_SRC")
import os
from _tpl_m013 import run
from _tpl_common import TplError
dec = dict(a.split("=", 1) for a in sys.argv[2:])
try:
    st, lines = run(sys.argv[1], os.getcwd(), dec)
except TplError as e:
    sys.stderr.write(e.msg + "\n")
    sys.exit(e.code)
print("M013\t" + st)
for l in lines:
    print(l)
PY
)"; TPL_RC=$?
    TPL_ERR="$(cat "$WORK/.tpl_err")"
  fi
}

mk() { # mk <clone> <project> — C6b fixture
  local clone="$1" proj="$2"
  tpl_make_clone "$clone"
  tpl_put "$clone" CLAUDE.md "# P

## 언어

한국어

## rd-workflow 규칙

- core.md"
  tpl_put "$clone" .claude/rules/rd-workflow/core.md "## Intake 규칙

본문 A

## Review 규칙

본문 B"
  git -C "$clone" init -q
  tpl_commit "$clone"
  tpl_make_project "$proj" "$clone"
  tpl_put "$proj" CLAUDE.md "# P

## 언어

한국어

## Intake 규칙

본문 A

## Review 규칙

본문 B 수정"
  tpl_commit "$proj"
}

has() { grep -qxF -- "$2" "$1" && echo yes || echo no; }

echo "== C6b M013 =="
CL="$WORK/clone"; PJ="$WORK/proj"
mk "$CL" "$PJ"
m013 "$PJ" "$CL"
DIFF="$(git -C "$PJ" rev-parse --git-path rd-tpl-m013)/1.diff"
[[ "$DIFF" == /* ]] || DIFF="$PJ/$DIFF"
tpl_check "1 종료 코드" "$TPL_RC" "0"
tpl_check "1 상태 줄" "$(printf '%s\n' "$TPL_OUT" | head -1)" "M013${TAB}ASK"
tpl_check "1 modified 세부 줄" "$(printf '%s\n' "$TPL_OUT" | grep '^modified')" "modified${TAB}Review 규칙${TAB}$DIFF"
tpl_check "1 Intake 절 없음" "$(has "$PJ/CLAUDE.md" '## Intake 규칙')" "no"
tpl_check "1 Review 절 남아 있음" "$(has "$PJ/CLAUDE.md" '## Review 규칙')" "yes"
tpl_check "1 목차 절 있음" "$(has "$PJ/CLAUDE.md" '## rd-workflow 규칙')" "yes"
tpl_check "1 목차 절이 끝에" "$(tail -1 "$PJ/CLAUDE.md")" "- core.md"
tpl_check "1 diff 파일 존재" "$([[ -f "$DIFF" ]] && echo yes || echo no)" "yes"
tpl_check "1 diff 에 양쪽 본문" "$(grep -c -e '^-본문 B 수정' -e '^+본문 B$' "$DIFF")" "2"
cp -p "$PJ/CLAUDE.md" "$WORK/after1.md"

m013 "$PJ" "$CL" 'Review 규칙=adopt'
tpl_check "2 상태 줄" "$(printf '%s\n' "$TPL_OUT" | head -1)" "M013${TAB}APPLIED"
tpl_check "2 Review 절 없음" "$(has "$PJ/CLAUDE.md" '## Review 규칙')" "no"
tpl_check "2 언어 절 보존" "$(has "$PJ/CLAUDE.md" '## 언어')" "yes"
cp -p "$PJ/CLAUDE.md" "$WORK/after2.md"
m013 "$PJ" "$CL"
tpl_check "2 재실행 NOOP" "$(printf '%s\n' "$TPL_OUT" | head -1)" "M013${TAB}NOOP"
tpl_check "2 재실행 바이트 무변경" "$(cmp -s "$PJ/CLAUDE.md" "$WORK/after2.md" && echo same || echo diff)" "same"

# 3: 기준본이 바뀐 뒤 결정
cp -p "$WORK/after1.md" "$PJ/CLAUDE.md"
m013 "$PJ" "$CL"                       # 새 기준본(1 상태와 같은 파일)
printf '%s\n' "- 사용자가 추가한 줄" >> "$PJ/CLAUDE.md"
m013 "$PJ" "$CL" 'Review 규칙=adopt'
tpl_check "3 다시 묻습니다 출력" "$(printf '%s\n' "$TPL_OUT" | grep -c '다시 묻습니다')" "1"
tpl_check "3 상태 ASK" "$(printf '%s\n' "$TPL_OUT" | head -1)" "M013${TAB}ASK"
tpl_check "3 Review 절 남아 있음" "$(has "$PJ/CLAUDE.md" '## Review 규칙')" "yes"

# 4: keep 은 표식 삽입
cp -p "$WORK/after1.md" "$PJ/CLAUDE.md"
m013 "$PJ" "$CL"
m013 "$PJ" "$CL" 'Review 규칙=keep'
tpl_check "4 표식 줄" "$(grep -A1 -x '## Review 규칙' "$PJ/CLAUDE.md" | tail -1)" "<!-- rd-workflow:project-override -->"
tpl_check "4 상태 줄" "$(printf '%s\n' "$TPL_OUT" | head -1)" "M013${TAB}APPLIED"
m013 "$PJ" "$CL"
tpl_check "4 표식 뒤 NOOP" "$(printf '%s\n' "$TPL_OUT" | head -1)" "M013${TAB}NOOP"

# 4b: defer 는 손대지 않고 NOTICE
cp -p "$WORK/after1.md" "$PJ/CLAUDE.md"
m013 "$PJ" "$CL"
m013 "$PJ" "$CL" 'Review 규칙=defer'
tpl_check "4b defer 상태 NOTICE" "$(printf '%s\n' "$TPL_OUT" | head -1)" "M013${TAB}NOTICE"
tpl_check "4b defer 파일 무변경" "$(cmp -s "$PJ/CLAUDE.md" "$WORK/after1.md" && echo same || echo diff)" "same"

# 4c: 기준본 없이 결정
trash_base="$(git -C "$PJ" rev-parse --git-path rd-tpl-m013-base.md)"; [[ "$trash_base" == /* ]] || trash_base="$PJ/$trash_base"
rm -f "$trash_base"
m013 "$PJ" "$CL" 'Review 규칙=adopt'
tpl_check "4c 기준본 없이 결정 → exit 2 와 문구" "$TPL_RC:$(printf '%s' "$TPL_ERR" | grep -c '결정 없이 먼저 실행하십시오')" "2:1"

# 5: fence 줄 → ASK (분류기가 abort 한 줄만 내므로 편집 대상이 없다)
tpl_put "$PJ" CLAUDE.md "# P

## Intake 규칙

본문 A

\`\`\`
코드
\`\`\`"
m013 "$PJ" "$CL"
tpl_check "5 상태 ASK" "$(printf '%s\n' "$TPL_OUT" | head -1)" "M013${TAB}ASK"
tpl_check "5 abort 세부 줄" "$(printf '%s\n' "$TPL_OUT" | grep -c '^abort	fence-present')" "1"

# 6: .gitignore 가 .claude/ 를 가리면 gitignore 세부 줄과 ASK
tpl_put "$PJ" CLAUDE.md "# P

## 언어

한국어"
printf '%s\n' '.claude/' > "$PJ/.gitignore"
m013 "$PJ" "$CL"
tpl_check "6 상태 ASK" "$(printf '%s\n' "$TPL_OUT" | head -1)" "M013${TAB}ASK"
tpl_check "6 gitignore 세부 줄" "$(printf '%s\n' "$TPL_OUT" | grep -c '^gitignore	.gitignore:1:.claude/')" "1"

# 7: 절을 걷어낸 뒤 목차 보충이 실패(clone 에 목차 절 없음) → FAIL 과 함께 걷어낸 절을 보고
tpl_put "$CL" CLAUDE.md "# P

## 언어

한국어"
tpl_put "$PJ" CLAUDE.md "# P

## Intake 규칙

본문 A"
m013 "$PJ" "$CL"
tpl_check "7 상태 FAIL" "$(printf '%s\n' "$TPL_OUT" | head -1)" "M013${TAB}FAIL"
tpl_check "7 걷어낸 절 보고" "$(printf '%s\n' "$TPL_OUT" | grep -c '^removed	Intake 규칙')" "1"
tpl_check "7 파일에서도 절이 없음" "$(has "$PJ/CLAUDE.md" '## Intake 규칙')" "no"

# 9: 서두(첫 `##` 앞 본문)에 keep — 제목 줄이 없는 절이라 분류기가 표식을 못 읽어 표식만 끝없이 넣던 결함.
#    제목 뒤에 빈 줄을 둔 서두(보고된 형태), 제목 바로 뒤에 본문이 붙은 서두, 제목 없는 서두 모두 한 번에 끝나고
#    다음 실행에서 다시 묻지 않아야 합니다. 표식은 서두 본문 바로 앞(빈 줄 뒤)에 들어갑니다.
CL9="$WORK/clone9"
tpl_make_clone "$CL9"
tpl_put "$CL9" CLAUDE.md "# P

템플릿 서두

## rd-workflow 규칙

- core.md"
tpl_put "$CL9" .claude/rules/rd-workflow/core.md "템플릿 서두

## Intake 규칙

본문 A"
git -C "$CL9" init -q
tpl_commit "$CL9"
for c in titleblank title notitle formfeed; do
  PJ9="$WORK/proj9-$c"
  tpl_make_project "$PJ9" "$CL9"
  case "$c" in
    titleblank) pre="# 내 프로젝트

" ;;
    title) pre="# 내 프로젝트
" ;;
    formfeed) pre=$'# 내 프로젝트\n\n\f\n' ;;   # 폼 피드 줄은 분류기(awk)가 빈 줄로 보지 않음 — 표식 위치 판정이 같아야 함
    *) pre="" ;;
  esac
  tpl_put "$PJ9" CLAUDE.md "${pre}작업공간을 소개하는 프로젝트 고유 문단

## rd-workflow 규칙

- core.md"
  tpl_commit "$PJ9"
  m013 "$PJ9" "$CL9"
  tpl_check "9 $c 서두 modified 질문" "$(printf '%s\n' "$TPL_OUT" | grep -c '^modified	(서두)	')" "1"
  m013 "$PJ9" "$CL9" '(서두)=keep'
  tpl_check "9 $c keep 상태 APPLIED" "$(printf '%s\n' "$TPL_OUT" | head -1)" "M013${TAB}APPLIED"
  tpl_check "9 $c 표식 1줄" "$(grep -cxF '<!-- rd-workflow:project-override -->' "$PJ9/CLAUDE.md")" "1"
  # 표식은 서두의 첫 비지 않은 줄 바로 앞 — 폼 피드 입력은 그 줄이 폼 피드 줄입니다
  want9="작업공간을 소개하는 프로젝트 고유 문단"; [[ "$c" == formfeed ]] && want9=$'\f'
  tpl_check "9 $c 표식이 서두의 첫 비지 않은 줄 바로 앞" \
    "$(grep -A1 -xF '<!-- rd-workflow:project-override -->' "$PJ9/CLAUDE.md" | tail -1)" "$want9"
  cp -p "$PJ9/CLAUDE.md" "$WORK/after9-$c.md"
  m013 "$PJ9" "$CL9"
  tpl_check "9 $c 재실행 NOOP" "$(printf '%s\n' "$TPL_OUT" | head -1)" "M013${TAB}NOOP"
  tpl_check "9 $c 재실행 바이트 무변경" "$(cmp -s "$PJ9/CLAUDE.md" "$WORK/after9-$c.md" && echo same || echo diff)" "same"
done

# 9b: 실제 제목이 `## (서두)` 인 절은 합성 서두가 아니므로 표식을 제목 다음 줄에 넣습니다(기존 `##` 절 규칙).
PJ9B="$WORK/proj9b"
tpl_make_project "$PJ9B" "$CL9"
tpl_put "$PJ9B" CLAUDE.md "# 내 프로젝트

## (서두)

프로젝트 고유 문단

## rd-workflow 규칙

- core.md"
tpl_commit "$PJ9B"
m013 "$PJ9B" "$CL9"
m013 "$PJ9B" "$CL9" '(서두)=keep'
tpl_check "9b 실제 (서두) 제목: keep 상태 APPLIED" "$(printf '%s\n' "$TPL_OUT" | head -1)" "M013${TAB}APPLIED"
tpl_check "9b 실제 (서두) 제목: 표식이 제목 다음 줄" "$(grep -A1 -x '## (서두)' "$PJ9B/CLAUDE.md" | tail -1)" "<!-- rd-workflow:project-override -->"
cp -p "$PJ9B/CLAUDE.md" "$WORK/after9b.md"
m013 "$PJ9B" "$CL9"
tpl_check "9b 실제 (서두) 제목: 재실행 NOOP·ambiguous 없음" \
  "$(printf '%s\n' "$TPL_OUT" | head -1):$(printf '%s\n' "$TPL_OUT" | grep -c '^ambiguous')" "M013${TAB}NOOP:0"
tpl_check "9b 실제 (서두) 제목: 재실행 바이트 무변경" "$(cmp -s "$PJ9B/CLAUDE.md" "$WORK/after9b.md" && echo same || echo diff)" "same"

# 10: 지시 파일을 나눈 템플릿(M025)에서는 프로젝트가 채우는 절 제목(`## 프로젝트 규칙` 등)이 clone 의 AGENTS.md 에만 있습니다.
#     아직 나누지 않은 프로젝트 CLAUDE.md 의 같은 제목 절은 지금처럼 keep 이어야 합니다. clone CLAUDE.md 이력에 그 제목이
#     있으므로, AGENTS.md 의 제목을 보지 않으면 본문을 고친 절이 modified 로 나와 갱신마다 「지울지」 를 묻습니다.
CL10="$WORK/clone10"; PJ10="$WORK/proj10"
tpl_make_clone "$CL10"
tpl_put "$CL10" CLAUDE.md "# P

## 프로젝트 규칙

## rd-workflow 규칙

- core.md"
tpl_put "$CL10" .claude/rules/rd-workflow/core.md "## Intake 규칙

본문 A"
git -C "$CL10" init -q
tpl_commit "$CL10"   # 이력 판: 나누기 전 템플릿(`## 프로젝트 규칙` 이 CLAUDE.md 에 있음)
tpl_put "$CL10" CLAUDE.md "@AGENTS.md

# P

## rd-workflow 규칙

- core.md"
tpl_put "$CL10" AGENTS.md "# A

## 프로젝트 규칙"
tpl_commit "$CL10"
tpl_make_project "$PJ10" "$CL10"
tpl_put "$PJ10" CLAUDE.md "# P

## 프로젝트 규칙

- 우리 규칙

## rd-workflow 규칙

- core.md"
tpl_commit "$PJ10"
cp -p "$PJ10/CLAUDE.md" "$WORK/before10.md"
m013 "$PJ10" "$CL10"
tpl_check "10 AGENTS.md 에만 있는 제목: modified 질문 없음" "$(printf '%s\n' "$TPL_OUT" | grep -c '^modified	프로젝트 규칙')" "0"
tpl_check "10 AGENTS.md 에만 있는 제목: 절을 걷어내지 않음" "$(cmp -s "$PJ10/CLAUDE.md" "$WORK/before10.md" && echo same || echo diff)" "same"

# 8: 실제 템플릿 CLAUDE.md 의 목차 절을 `## 프로젝트 규칙` 절이 없는 프로젝트에 붙여도, 대체 규칙을 적을 곳을
#    알 수 있어야 합니다 — 목차 절 끝 문장이 없는 절을 「위」 로 가리키던 결함(결함 6). 템플릿 CLAUDE.md 는
#    개발 저장소의 정본(_ROOT_FILES/CLAUDE.md)에만 있습니다. 소비 프로젝트의 CLAUDE.md 는 프로젝트 소유라 건너뜁니다.
REAL_TPL=""
for c in "$SCRIPT_DIR/../../_ROOT_FILES/CLAUDE.md" "$SCRIPT_DIR/../../CLAUDE.md"; do
  [[ -f "$c" && -d "$(dirname "$c")/rd-workflow" && "$(basename "$(dirname "$c")")" == "_ROOT_FILES" ]] && { REAL_TPL="$c"; break; }
done
if [[ -n "$REAL_TPL" ]]; then
  CL8="$WORK/clone8"; PJ8="$WORK/proj8"
  tpl_make_clone "$CL8"
  cp "$REAL_TPL" "$CL8/CLAUDE.md"
  tpl_put "$CL8" .claude/rules/rd-workflow/core.md "## Intake 규칙

본문 A"
  git -C "$CL8" init -q
  tpl_commit "$CL8"
  tpl_make_project "$PJ8" "$CL8"
  tpl_put "$PJ8" CLAUDE.md "# P

## 언어

한국어"
  tpl_commit "$PJ8"
  m013 "$PJ8" "$CL8"
  tpl_check "8 실제 템플릿: 종료 코드" "$TPL_RC" "0"
  tpl_check "8 실제 템플릿: 목차 절 붙음" "$(has "$PJ8/CLAUDE.md" '## rd-workflow 규칙')" "yes"
  tpl_check "8 실제 템플릿: 프로젝트에 규칙 절 없음(전제)" "$(has "$PJ8/CLAUDE.md" '## 프로젝트 규칙')" "no"
  # 규칙 절을 가리키는 문장마다 절이 없으면 만들라는 안내가 있어야 합니다.
  tpl_check "8 실제 템플릿: 규칙 절을 가리키는 문장이 있음" \
    "$(grep -c '`## 프로젝트 규칙`' "$PJ8/CLAUDE.md" | awk '{print ($1>0)?"yes":"no"}')" "yes"
  tpl_check "8 실제 템플릿: 규칙 절을 가리키는 문장이 절이 없을 때 만들라고 안내" \
    "$(grep '`## 프로젝트 규칙`' "$PJ8/CLAUDE.md" | grep -vc '없으면 만든다')" "0"
else
  echo "  skip  8 실제 템플릿: 템플릿 정본 CLAUDE.md 없음(소비 프로젝트)"
fi

[[ "$FAIL" -eq 0 ]] && echo "== M013 시험 통과 ==" || echo "== M013 시험 실패 =="
exit "$FAIL"
