---
name: fr
description: >
  Manage future requests — add, list, prioritize, lifecycle, take team GitHub Issues, hand FRs to the team.
  Subcommands: /fr add, /fr list, /fr pri, /fr inspect, /fr groom, /fr archive, /fr park, /fr status, /fr take, /fr push, /fr do (/fr batch is an alias of /fr do --headless until the next release).
  Use when the user wants to manage backlog items.
  Model self-invocation is limited to list / pri / inspect and local add; take (claims a team Issue), push (creates a GitHub Issue)
  and do (batch alias), groom, archive, park, status all require an explicit user request.
user-invocable: true
---

# FR — Future Request 관리

사용자가 `/fr <subcommand> [args]` 로 부르거나 자연어로 요청합니다. 첫 번째 인자로 아래 표의 행을 골라 그 일만 합니다. 결과가 정해진 처리는 `rd-workflow/scripts/fr_cmd.sh` 가 하고, 문서는 판단이 남는 하위 명령에서만 읽습니다. 명령은 프로젝트 루트에서 실행합니다.

## 서브커맨드 라우팅

| 첫 인자 | 할 일 |
|---|---|
| `list` | `bash rd-workflow/scripts/fr_cmd.sh list` 를 실행하고 **출력을 그대로** 보입니다. 문서를 읽지 않습니다(출력 읽는 법: `fr/list.md`). |
| `archive` | `bash rd-workflow/scripts/fr_cmd.sh archive` 를 실행하고 출력을 그대로 보입니다. 문서를 읽지 않습니다(REQUEST 아카이브와의 연결: `fr/archive.md`). |
| `add` | Read `rd-workflow/claude_skills/fr/add.md` and follow it. |
| `status` | Read `rd-workflow/claude_skills/fr/status.md` and follow it. |
| `park` | Read `rd-workflow/claude_skills/fr/park.md` and follow it. |
| `pri` | Read `rd-workflow/claude_skills/fr/pri.md` and follow it. |
| `inspect` | Read `rd-workflow/claude_skills/fr/inspect.md` and follow it. |
| `groom` | Read `rd-workflow/claude_skills/fr/groom.md` and follow it (it invokes the `fr-groom` skill). |
| `take` | Read `rd-workflow/claude_skills/fr/github.md`, then `rd-workflow/claude_skills/fr/take.md` and follow it. |
| `push` | Read `rd-workflow/claude_skills/fr/github.md`, then `rd-workflow/claude_skills/fr/push.md` and follow it. |
| `pull` | `rd-workflow/claude_skills/fr/pull.md` 파일이 있으면(rd 정본 저장소) `fr/github.md` 와 그 파일을 Read 하고 그 절차(결함 보고 흡수)를 따릅니다. 파일이 없으면 "`/fr pull` 은 없어졌습니다 — 팀 Issue 는 `/fr take` 로 집습니다" 를 출력하고 파일을 바꾸지 않습니다. |
| `sync` | "`/fr sync` 는 없어졌습니다 — 팀 Issue 는 `/fr take` 로 집고, 내 FR 은 `/fr push` 로 넘깁니다" 를 출력하고 파일을 바꾸지 않습니다. |
| `do` | Read `rd-workflow/claude_skills/fr/do.md` and follow it. |
| `batch` | 별칭입니다. Read `rd-workflow/claude_skills/fr/do.md` 의 「`/fr batch` 별칭」 절 and follow it. |
| 그 외 / 인자 없음 | `bash rd-workflow/scripts/fr_cmd.sh usage` 의 출력(사용법)을 보이고 끝냅니다. 파일을 절대 수정하지 않습니다. |

스크립트가 0 이 아닌 종료 코드를 내면 stderr 안내를 그대로 보이고 멈춥니다. 표를 다시 조립하거나 인덱스를 손으로 고쳐 이어 가지 않습니다.

### 자연어 요청

- "이거 FR에 넣어줘" / "future request에 기록해줘" → `add`
- "FR 목록 보여줘" → `list`
- "FR 우선순위 검토해줘" → `pri`
- "이 FR 검토해줘" → `inspect <short-title>`
- "N번 검토해줘" / "N번 autopilot 가능한지 봐줘" → 직전 `/fr list` 출력에서 N번 행의 short-title 을 찾아 `inspect <short-title>` (번호는 inspect 의 공식 인자가 아니라 라우팅 단계 변환용)
- "팀 Issue 집어 가자" / "팀 대기열에서 하나 가져와" → `take`
- "이 FR 팀에 넘겨줘" → `push <short-title>`
- "done 항목 정리해줘" → `archive`
- "이거 parked로 옮겨줘" → `park`
- "idea FR 검증해줘" → `groom [<short-title>]`
- "이 FR 문답으로 정리해줘" / "groom 하되 반영 전에 물어봐줘" → `groom --ask [<short-title>]`
- "착수 가능한 것들 띄워" / "더 띄울 FR 없나" → `do`
- "준비된 FR 무인으로 돌려줘" → `do --headless`

## 모델 자기호출 경계

모델이 사용자의 명시 요청 없이 이 skill 을 스스로 호출한 경우 `list`·`pri`·`inspect` 와 **`add`** 만 수행합니다.

- `add` 는 GitHub 를 부르지 않습니다. 팀 대기열이 있는 저장소이면 등록 뒤 "팀에 넘기려면 `/fr push <제목>` 을 요청하십시오" 를 알립니다(`fr_cmd.sh add` 가 판정해 출력합니다).
- `take`(팀 Issue 선점, 원격 변경)·`push`(외부 저장소 Issue 발행)·`do`(여러 FR 처리. 별칭 `batch` 포함)·`groom`(근거 검증 뒤 상태 변경)·`archive`·`park`·`status` 는 사용자의 명시 요청을 요구하며, 요청이 없으면 수행하지 않고 어떤 요청이 필요한지 알립니다.
- 플래그가 skill 단위여서 부분 개방이 불가하므로 이 경계는 문서 계약이며 harness 강제가 아닙니다 (`AUTONOMY.md` 「실행 모드와 skill 호출 권한」).

## 백엔드 결정

`take`·`push`·정본 `pull` 전용입니다. 본문(1~7항)과 「GitHub 공통 사항」 은 `rd-workflow/claude_skills/fr/github.md` 에 있고, 위 라우팅이 그 문서를 먼저 읽게 합니다. 그 밖의 하위 명령은 GitHub 를 부르지 않습니다.
