# AGENTS.md

이 파일은 프로젝트 소유입니다. 템플릿 sync 가 덮어쓰지 않으므로 프로젝트에 맞게 고쳐도 됩니다.
이 프로젝트에서 일하는 모든 AI 가 읽는 공통 지시입니다. Claude Code 는 `CLAUDE.md` 의 `@AGENTS.md` 로 이 파일을 읽습니다.

## Claude Code 가 아닌 AI 가 읽을 것

rd-workflow 의 워크플로 규칙은 Claude Code 만 자동으로 읽습니다. Claude Code 가 아닌 AI 는 작업을 시작할 때 다음 파일을 이 순서로 읽고 따릅니다. Claude Code 는 이 절을 건너뜁니다.

1. `.claude/rules/rd-workflow/*.md` — rd-workflow 의 워크플로 규칙
2. `rd-workflow/docs/AGENTS.md` — Claude 전용 도구 대응표, Git 워크플로와 handoff 규칙

## 언어

## 프로젝트 규칙

<!-- 프로젝트 고유 규칙을 이 절에 적는다. rd-workflow 규칙과 다르게 하려면 대체할 규칙을 이름으로 함께 적는다 (예: "core.md 의 `**검증**` 항목을 이 프로젝트에서는 ... 로 대체한다"). -->
