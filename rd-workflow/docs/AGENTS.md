# AGENTS.md

이 문서는 Claude 전용 도구 대응표, Git 워크플로, handoff 규칙을 다룹니다.

프로젝트 규칙은 루트 `AGENTS.md` 를, 워크플로 규칙은 `.claude/rules/rd-workflow/*.md` 를 기준으로 봅니다.

## Claude 전용 도구 대응표

Claude Code 가 아닌 AI 에만 해당합니다.

skill 본문은 「선택 질문 도구(Claude Code 의 AskUserQuestion)」 처럼 도구를 하는 일로 부르고, 그 도구가 없을 때 할 일을 그 자리에 적어 두었습니다. 그 자리에 적힌 행동이 있으면 그것을 따르고, 없으면 아래 표처럼 바꿔 읽습니다.

| 본문의 표현 | 이 AI 에서 하는 일 |
|---|---|
| `AskUserQuestion` | 글로 묻고 턴을 끝냅니다 |
| `Agent`·subagent | 직접 수행합니다 |
| `Skill` 도구 | `.agents/skills/<이름>/SKILL.md` 를 읽고 따릅니다 |
| 백그라운드 실행(Bash 도구의 `run_in_background`) | 명령을 그 자리에서 실행하고 같은 턴 안에서 끝날 때까지 기다립니다. 명령이 실행 중인 채 도구가 돌아오면 그 실행을 계속 기다리고, 새로 실행하지 않습니다. `&`·`nohup` 으로 떼어 놓지 않습니다(도구 호출이 끝나면 함께 끝납니다) |
| 백그라운드 감시(`Monitor`) | 출력 줄마다 세션을 깨우는 도구가 없습니다. 감시 명령을 위 행처럼 끝날 때까지 기다린 뒤 출력을 처리합니다. 호출 세션의 발행 감시는 `rd-workflow/docs/flows/PUBLISH.md` 「Claude Code 가 아닌 호출 세션」 을 따릅니다 |

## Git 워크플로 규칙

아래는 AI가 Git을 사용할 때 따르는 규칙입니다.

### 브랜치 전략
- 기능 개발 시작 시 반드시 새 브랜치를 생성합니다.
- 브랜치 네이밍: `fr/{slug}` 단일 규칙.
  - slug 정규화는 `rd-workflow/scripts/lifecycle/slug.sh`의 `normalize_slug()` 사용.
  - 예: `fr/my-feature`, `fr/fix-login-bug`
- 작업 완료 후 lifecycle 정책에 따라 archive 처리:
  - `main --no-ff merge → fr/{YYYY-MM-DD-HHMM}/{slug} tag → branch 삭제 (local + remote)`
  - 자세한 절차는 `rd-workflow/scripts/lifecycle/README.md` 참조.

### 커밋 규칙
- 커밋 메시지는 Conventional Commits(`type: 요약`) 형식으로 쓰고, 파일 나열보다 무엇이 왜 바뀌었는지를 우선 적습니다.
- 모든 커밋 메시지는 한글로 작성합니다.
- 의미 있는 단위로 커밋합니다.

### 머지 규칙
Fast Forward 머지 금지

예:

git merge --no-ff fr/기능명

---

## Handoff Branch Context

review_pipeline 세션의 `SESSION.md`에는 `## Branch Context` 섹션(5필드)을 보존한다:

- `fr-branch`: 현재 작업 중인 fr/{slug} 브랜치 이름 (null 또는 main 가능)
- `worktree-path`: worktree 절대 경로 (null이면 기본 브랜치 worktree)
- `short-title`: fr branch의 slug 식별자 (unknown이면 미확정)
- `lifecycle-stage`: 현재 lifecycle 단계 (spec-review / plan-review / implementing / validating / archive-pending / archived)
- `remote-mode`: remote 또는 local-only

자세한 schema와 검증 정책은 `rd-workflow/docs/flows/FILE_BASED_REVIEW_PIPELINE.md` 참조.

---

# 핸드오프 규칙

작업을 다른 사람이나 세션에 넘길 때 rd-workflow-workspace/handoffs/ 폴더에 작업 컨텍스트를 저장합니다.

파일명 형식:

{순번}_{커밋해시8자}_{날짜시간}_{요약}.md

예:

rd-workflow-workspace/handoffs/001_ed5d699a_20260224_190530_앱아이콘추가.md
