@AGENTS.md

# CLAUDE.md

이 파일은 프로젝트 소유다. 템플릿 sync 가 이 파일을 덮어쓰지 않는다. 프로젝트 규칙은 `AGENTS.md` 에 적는다(첫 줄의 import 로 Claude Code 도 읽는다). 이 파일에는 Claude Code 에만 해당하는 내용을 `##` 절로 둔다.

## rd-workflow 규칙

rd-workflow 의 워크플로 규칙은 `.claude/rules/rd-workflow/` 의 파일에 있다. Claude Code 가 이 폴더를 자동으로 읽는다 (Claude Code 2.1.310 이상 필요).

- `core.md` — 기본 인터페이스, 우선 원칙, Intake 규칙, Workflow 우선순위, 핵심 절차(REQUEST 아카이브 포함), 절대 규칙, Review 규칙, Always Read
- `task-tracking.md` — Task Tracking, Spec / Plan Naming
- `efficiency.md` — 토큰 효율 규칙, 세션 한계 대응

이 폴더는 템플릿 소유라 sync 가 덮어쓰므로 직접 고치지 않는다. 규칙을 다르게 하려면 `AGENTS.md` 의 `## 프로젝트 규칙` 절(없으면 만든다)에 대체할 규칙을 이름으로 적는다.
