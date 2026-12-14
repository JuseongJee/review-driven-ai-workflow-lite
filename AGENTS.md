# AGENTS.md

이 파일은 프로젝트 소유입니다. 템플릿 sync 가 덮어쓰지 않으므로 프로젝트에 맞게 고쳐도 됩니다.
Codex 등 Claude 가 아닌 AI 를 위한 안내입니다. rd-workflow 의 규칙 본문은 Claude 와 같은 파일을 씁니다.

## 작업을 시작할 때

다음 파일을 이 순서로 읽고 따릅니다.

1. `CLAUDE.md` — 프로젝트 규칙
2. `.claude/rules/rd-workflow/*.md` — rd-workflow 의 워크플로 규칙
3. `rd-workflow/docs/AGENTS.md` — rd-workflow 문서 안내

## Claude 전용 도구 대응표

skill 본문은 「선택 질문 도구(Claude Code 의 AskUserQuestion)」 처럼 도구를 하는 일로 부르고, 그 도구가 없을 때 할 일을 그 자리에 적어 두었습니다. 그 자리에 적힌 행동이 있으면 그것을 따르고, 없으면 아래 표처럼 바꿔 읽습니다.

| 본문의 표현 | 이 AI 에서 하는 일 |
|---|---|
| `AskUserQuestion` | 글로 묻고 턴을 끝냅니다 |
| `Agent`·subagent | 직접 수행합니다 |
| `Skill` 도구 | `.agents/skills/<이름>/SKILL.md` 를 읽고 따릅니다 |
| 백그라운드 실행(Bash 도구의 `run_in_background`) | 명령을 그 자리에서 실행하고 같은 턴 안에서 끝날 때까지 기다립니다. 명령이 실행 중인 채 도구가 돌아오면 그 실행을 계속 기다리고, 새로 실행하지 않습니다. `&`·`nohup` 으로 떼어 놓지 않습니다(도구 호출이 끝나면 함께 끝납니다) |
| 백그라운드 감시(`Monitor`) | 출력 줄마다 세션을 깨우는 도구가 없습니다. 감시 명령을 위 행처럼 끝날 때까지 기다린 뒤 출력을 처리합니다. 호출 세션의 발행 감시는 `rd-workflow/docs/flows/PUBLISH.md` 「Claude Code 가 아닌 호출 세션」 을 따릅니다 |
