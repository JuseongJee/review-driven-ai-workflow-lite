#!/usr/bin/env bash
# _template_gitignore.sh — 테스트 fixture 가 시험용 저장소에 넣을 템플릿 .gitignore 경로를 고릅니다(Issue 62).
#
# 호스트 프로젝트 루트의 .gitignore 는 쓰지 않습니다. 소비 프로젝트는 그 파일을 자기 것으로 고쳐 쓰고
# (예: rd-workflow-workspace/handoffs/ 무시), 그 규칙이 시험용 저장소로 새면 archive 테스트가 FAIL 합니다.
# 빌드(scripts/build_template.sh)가 템플릿 .gitignore 를 rd-workflow/scripts/fixtures/template.gitignore 로 함께 내보냅니다.
#
# 사용: source "<rd-workflow/scripts>/_template_gitignore.sh"
#       TEMPLATE_GITIGNORE="$(rd_template_gitignore "<rd-workflow/scripts 경로>")" || exit 1
# 제약: bash 3.2 호환.

# rd_template_gitignore <rd-workflow/scripts 경로> — 경로를 stdout 에 냅니다. 고를 파일이 없으면 rc 1.
rd_template_gitignore() {
  local sd parent
  sd="$(cd "$1" 2>/dev/null && pwd)" || { echo "rd_template_gitignore: 디렉터리가 없습니다: $1" >&2; return 1; }
  if [[ -f "$sd/fixtures/template.gitignore" ]]; then
    printf '%s\n' "$sd/fixtures/template.gitignore"; return 0
  fi
  # 빌드 전 정본 트리(_ROOT_FILES/rd-workflow/scripts)에서 직접 돌릴 때는 정본 .gitignore 가 곧 템플릿입니다.
  parent="$(dirname "$(dirname "$sd")")"
  if [[ "$(basename "$parent")" == "_ROOT_FILES" && -f "$parent/.gitignore" ]]; then
    printf '%s\n' "$parent/.gitignore"; return 0
  fi
  echo "rd_template_gitignore: 템플릿 .gitignore 사본이 없습니다 ($sd/fixtures/template.gitignore) — 빌드한 트리에서 실행하십시오." >&2
  return 1
}
