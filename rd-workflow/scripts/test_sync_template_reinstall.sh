#!/usr/bin/env bash
# test_sync_template_reinstall.sh — sync_template.sh reinstall 시험 (C8: 7단계 skill 재설치)
# fixture 는 mktemp -d 아래에만 만든다. install_claude_skills.sh project 는 프로젝트 안만 쓰지만 HOME 도 임시로 돌린다.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FAIL=0
WORK="$(mktemp -d)" || { echo "test_sync_template_reinstall.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$WORK" && -d "$WORK" ]] || { echo "test_sync_template_reinstall.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
trap 'rm -rf "$WORK"' EXIT
# shellcheck source=_tpl_test_common.sh
source "$SCRIPT_DIR/_tpl_test_common.sh"
export HOME="$WORK/home"; mkdir -p "$HOME"

TAB=$'\t'
has_prefix() { printf '%s\n' "$TPL_OUT" | grep -q -- "^$1" && echo yes || echo no; }

echo "== C8: skill 재설치 =="
tpl_make_clone "$WORK/c1/clone" full
tpl_make_project "$WORK/c1/proj" "$WORK/c1/clone"
cp -p "$SCRIPT_DIR/install_claude_skills.sh" "$WORK/c1/proj/rd-workflow/scripts/"
tpl_put "$WORK/c1/proj" rd-workflow/claude_skills/x/SKILL.md 'x'
tpl_run "$WORK/c1/proj" "$WORK/c1/clone" reinstall
tpl_check "1 종료 코드" "$TPL_RC" "0"
tpl_check "1 stderr 비어 있음" "$TPL_ERR" ""
tpl_check "1 출력은 skills 줄 하나" "$(printf '%s\n' "$TPL_OUT" | cut -f1)" "skills"
tpl_check "1 skill 설치됨" "$([[ -e "$WORK/c1/proj/.claude/skills/x/SKILL.md" ]] && echo yes || echo no)" "yes"

if [[ "$FAIL" == "0" ]]; then
  echo "test_sync_template_reinstall: 전체 통과"
else
  echo "test_sync_template_reinstall: 실패 있음" >&2
  exit 1
fi
