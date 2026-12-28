---
name: request-to-reviewed-plan
description: Write spec or change spec and plan, and run spec / plan review (which also reviews REQUEST.md) until the task is ready for implementation. Requires an existing REQUEST.md written by /planning-design-intake (for free-text requirements) or by FR promotion. Use for new features and non-trivial existing code changes.
---

# Request To Reviewed Plan

`manual` 모드에서는 사용자의 단계 진입 지시 없이 이 skill 을 스스로 시작하지 않는다. 판정 기준은 `rd-workflow/docs/flows/AUTONOMY.md` 의 「실행 모드와 skill 호출 권한」 절이다.

**이 skill 은 이미 작성된 `REQUEST.md` 를 입력으로 한다** (FR 승격 또는 `/planning-design-intake` 가 만든 REQUEST).
**새 자유 텍스트 큰 작업은 `/planning-design-intake` 를 먼저 거쳐야 한다.**

Canonical workflow:
- `rd-workflow/docs/prompts/recovery/request_to_reviewed_plan_full.md`

Read these first (Always Read files are already loaded):
- `rd-workflow/docs/prompts/recovery/request_to_reviewed_plan_full.md`

Typical user requests can be short:
- "이 요구사항으로 request-to-reviewed-plan skill로 진행해줘"
- "큰 작업으로 보고 reviewed plan까지 만들어줘"

## 진입 조건 검증 (Step 0 실행 전)

skill 진입 직후, Step 0 이전에 `REQUEST.md` 상태를 확인한다:

1. **`REQUEST.md` 가 없거나 비어 있음** → skill 진행 차단 + 경고:
   > 새 작업의 REQUEST.md 가 없습니다. 새 자유 텍스트 큰 작업은 `/planning-design-intake` 를 먼저 호출하여 REQUEST.md 를 작성한 뒤 본 skill 로 진행하세요.

2. **`REQUEST.md` 가 있고 `Source FR` 명시됨 + `## Short Title = -`** → Step 0 의 (a) rebind branch 로 진행

3. **`REQUEST.md` 가 있고 `Source FR` 명시됨 + `## Short Title = FR_TITLE`** → Step 0 의 (b) baseline equal 로 진행

4. **`REQUEST.md` 가 있고 `Source FR` 명시됨 + `## Short Title` 이 `-` 도 `FR_TITLE` 도 아닌 값** → Step 0 의 (c) active-task guard 로 진행

5. **`REQUEST.md` 가 있고 `Source FR` 미명시 (또는 `-`)** → 비-promotion 진입 (기존 REQUEST 이어서 작업):
   - `CURRENT_TASK.md`의 `## Short Title` 을 read-only 로 사용
   - `## Short Title` 이 `-` 이거나 부재이면 경고 + capture skip (skill 진행 차단 안 함):
     > 경고: `CURRENT_TASK.md ## Short Title` 이 없어 raw capture 를 skip 합니다. 새 자유 텍스트 큰 작업은 `/planning-design-intake` 를 먼저 호출하세요.
   - 유효한 `## Short Title` 이 있으면 Step 1 으로 진행

비고: stale `REQUEST.md` 가 남은 상태에서 새 자유 텍스트로 RTRP 를 호출하면, `Source FR` 가 이전 FR 인 경우 위 4번 또는 3번 케이스에서 차단되거나 이어서 처리됨 → 새 자유 텍스트는 먼저 archive 또는 `/planning-design-intake` 호출 필요.

## Short Title 정책

이 skill은 `CURRENT_TASK.md`의 `## Short Title`을 **read-only**로만 사용한다.
**예외:** Step 0 guard 의 `write` 또는 `rebind` decision 발생 시 한정 1회 기록.
그 외 `## Short Title` 변경 / 삭제 금지.

## Step 0. FR 승격 3-way 분기 (skill 진입 직후, 캡처 전)

**FR 승격 진입 감지:** `REQUEST.md`의 `Source FR` 필드 또는 사용자 입력에서 source FR이 명시된 경우.

**승격 직후 이 guard 호출은 정상 경로다** — 같은 작업의 재진입에서는 `proceed-readonly` 가 기대 결과이며(순위 2·4 판정), 이는 오판이 아니다. 이 호출을 생략하지 않는다.

승격 진입이 감지되면:

1. source FR의 short-title 추출 → `FR_TITLE` 변수
2. `bash rd-workflow/scripts/rd task guard --candidate "${FR_TITLE}" --mode promote` 를 실행하고 출력의 `decision` 에 따라 진행한다:
   - `write` / `rebind`: `message` 를 사용자에게 알리고 Step 1 로 진행
   - `proceed-readonly`: 변경 없이 Step 1 로 진행
   - `block-parse` / `block-active` (exit 2): `message` 를 출력하고 skill 진행을 중단

**비-promotion 진입** (기존 REQUEST 이어서 작업 등): 이 분기 skip → Step 1부터 read-only로 진행.

## Step 1. skill 진입 직후 캡처 (Step 0 rebind branch 통과 후 또는 비-promotion 진입)

1. `CURRENT_TASK.md`의 `## Short Title` 값 read → `SHORT_TITLE`
2. `SHORT_TITLE`이 없거나 `-`이면: 경고 출력 + 캡처 생략 (skill 진행은 차단 안 함)
   - 필드가 없거나 default `-`이면 경고 + 캡처 생략 (skill 진행 차단 안 함). 이는 `Source FR` 없는 진입이면서 `## Short Title`도 비어 있는 edge 케이스 — `Source FR` 없는 정상 continuing-work 진입은 active task의 valid `## Short Title`을 갖고 있으므로 정상 캡처됨. 이 경고가 뜨는 경우는 오직 진행 중 작업이 없어 캡처할 short-title을 알 수 없는 상태.
3. `SHORT_TITLE`이 유효하면: `rd-workflow-workspace/raw-captures/{date}-request-{short-title}.md` 생성
   - frontmatter(date/stage/short-title/source)는 CLI가 생성한다. stdin에는 본문만 전달한다:
     ```bash
     bash rd-workflow/scripts/rd task capture --stage request --source direct <<'CAPTURE_EOF'
     ## 원본 입력
     {사용자 입력 원문}
     CAPTURE_EOF
     ```
     (`--source`: 직접 호출이면 `--source direct`, 자연어 라우팅이면 `--source routed`. CLI 기본값은 `routed`)
   - 캡처 실패 시 경고만 (skill 진행 차단 안 함) — CLI 가 fail-open (exit 0) 으로 처리

## Step 2. spec / change-spec 작성 단계 직전 캡처

1. 명시적 사용자 입력 원문이 있으면: `rd-workflow-workspace/raw-captures/{date}-spec-{short-title}.md` 생성
   - frontmatter(date/stage/short-title/source)는 CLI가 생성한다. stdin에는 본문만 전달한다:
     ```bash
     bash rd-workflow/scripts/rd task capture --stage spec --source direct <<'CAPTURE_EOF'
     ## 원본 입력
     {spec 작성 트리거 사용자 입력 원문}
     CAPTURE_EOF
     ```
     (`--source`: 직접 호출이면 `--source direct`, 자연어 라우팅이면 `--source routed`. CLI 기본값은 `routed`)
   - 캡처 실패 시 경고만 (skill 진행 차단 안 함) — CLI 가 fail-open (exit 0) 으로 처리
2. **명시적 원문 부재 시 (모델 자체 판단으로 진행): 캡처 생략 + 경고** — surrogate(직전 사용자 메시지 등) 저장 금지. spec의 raw-input 계약과 일관성 유지.

## Step 3. plan 작성 단계 직전 캡처

1. 명시적 사용자 입력 원문이 있으면: `rd-workflow-workspace/raw-captures/{date}-plan-{short-title}.md` 생성
   - frontmatter(date/stage/short-title/source)는 CLI가 생성한다. stdin에는 본문만 전달한다:
     ```bash
     bash rd-workflow/scripts/rd task capture --stage plan --source direct <<'CAPTURE_EOF'
     ## 원본 입력
     {plan 작성 트리거 사용자 입력 원문}
     CAPTURE_EOF
     ```
     (`--source`: 직접 호출이면 `--source direct`, 자연어 라우팅이면 `--source routed`. CLI 기본값은 `routed`)
   - 캡처 실패 시 경고만 (skill 진행 차단 안 함) — CLI 가 fail-open (exit 0) 으로 처리
2. 명시적 원문 부재 시: 캡처 생략 + 경고 (Step 2와 동일 정책)

## Status 전이

이 skill 은 spec/plan review 종결까지의 Status 를 `bash rd-workflow/scripts/rd task set-status "<값>"` 으로 기록한다. 허용 전이는 `rd` CLI 가 판정하고(`_task_common.sh`), 이 절은 어느 시점에 어느 값으로 옮기는지를 정한다. 전이는 되돌릴 수 있는 로컬 작업이므로 묻지 않고 진행한다.

| 시점 | 옮길 값 | 출발 Status |
|---|---|---|
| spec/plan 작성을 시작할 때 | `spec/plan 작성 중` | `대기 중` |
| `--size small` 로 승격한 작업을 full 로 진행해 spec/plan 작성을 시작할 때 (`CURRENT_TASK.md ## Notes` 에 `spec/plan review 종결:` 기록이 없을 때만) | `spec/plan 작성 중` | `구현 중` |
| `/small-task-implement` 커밋 전 재분류에서 full 로 올려 넘어왔을 때 (`## Notes` 에 `spec/plan review 종결:` 기록이 없을 때만). 이어서 둘째 행을 실행한다 | `구현 중` | `검증 중` |
| spec/plan review 세션을 만들기 직전 | `spec/plan review 대기` | `spec/plan 작성 중` |
| spec/plan review 를 `rd review converged <세션>` 이 `converged` 로 판정할 때 | `구현 대기` | `spec/plan review 대기` |
| 종결 뒤 spec/plan 변경이 필요해질 때 | `spec/plan 작성 중` | `구현 대기` |

- 각 행은 현재 Status 가 그 행의 출발 상태일 때만 실행한다. 이미 목표 값이면 건너뛴다. 그 밖의 값이면 전이하지 않고 아래 재진입 규칙으로 처리한다. 전이표 위반(exit 4)을 `--force` 로 우회하지 않는다.
- `구현 대기` 전이 직후 종결 기록을 `CURRENT_TASK.md` 의 `## Notes` 에 한 줄 남긴다 (`implement-reviewed-plan` 이 이 기록과 현재 spec/plan 을 비교한다):
  `spec/plan review 종결: <review 세션 경로> | spec=<git hash-object <spec 경로> 출력> | plan=<git hash-object <plan 경로> 출력> | request=<git hash-object REQUEST.md 출력>`
  spec/plan review 가 REQUEST.md 도 리뷰하므로 `request=` 를 함께 남긴다. 종결 뒤 REQUEST 의 범위·AC 를 바꾸면 이 값이 달라져 `/implement-reviewed-plan` 이 재리뷰로 보낸다.
  이전 종결 기록이 있으면 새 기록으로 바꾼다.
- `구현 대기` 에서 이 skill 이 끝난다. `구현 중` 전이는 `/implement-reviewed-plan` 이 착수할 때 한다.
- 재진입은 현재 Status 의 단계부터 재개한다: `spec/plan 작성 중` → spec·plan 작성 계속 / `spec/plan review 대기` → spec/plan review 계속 / `구현 대기` → 사용자가 spec/plan 변경 또는 재리뷰를 요청했거나 `/implement-reviewed-plan` 이 증거 무효로 재리뷰를 안내해 온 경우에는 표의 마지막 행(`spec/plan 작성 중`)을 먼저 실행해 (내용 수정 없이도) 작성·재리뷰로 진행하고 재리뷰 수렴 뒤 새 종결 기록을 남긴다. 그런 요청이 없을 때만 `/implement-reviewed-plan` 을 안내 / `구현 중` → `CURRENT_TASK.md ## Notes` 에 `spec/plan review 종결:` 기록이 없으면 `--size small` 로 승격한 작업을 full 로 진행하는 진입이다(`/fr do` 가 띄운 줄기를 full 로 판정함, standard 로 구현하던 중 등급을 올림). 표의 둘째 행을 실행해 spec·plan 작성부터 진행한다. 기록이 있으면 reviewed plan 의 구현이 진행 중이므로 이 skill 의 대상이 아니다 — 중단한다 / `검증 중` → `## Notes` 에 `spec/plan review 종결:` 기록이 없고 `/small-task-implement` 커밋 전 재분류에서 full 로 올려 넘어온 진입이면 표의 셋째 행으로 `구현 중` 에 옮긴 뒤 둘째 행을 실행해 spec·plan 작성부터 진행한다(`검증 중` 에서 `spec/plan 작성 중` 으로 바로 갈 수 없다). 기록이 있으면 reviewed plan 구현의 검증이고, 재분류 상향이 아닌 `검증 중`(외부 검증 대기 등)도 이 skill 의 대상이 아니다 — 중단한다 / `diff review 대기` 이후 → 이 skill 의 대상이 아니므로 중단한다. `대기 중` 에서 시작하면 첫 행부터 실행한다.

## Execution rules

- Keep the original scope. Do not widen the request.
- Ask only when a missing fact is required to create `REQUEST.md` or to choose the execution path safely.
- 이 skill 은 `full` 등급 경로다. 진행 중(`구현 대기` 전까지) `standard` 로 보이면 WORKFLOW.md 위험 등급 절의 하향 조건을 확인해 하향하고, 주체·근거를 `REQUEST.md ## Risk Tier` 이력에 적는다. Status 는 바꾸지 않고 넘긴다 — `/small-task-implement` 의 「이어받기」 가 리뷰 단계 Status 에서 `구현 중` 으로 바로 전이한다. 진행 중이던 리뷰 세션은 고치지 않고 두며 그 경로를 이력에 「하향으로 중단」 과 함께 적는다. 그 뒤 `/small-task-implement` 의 「이어받기」 로 넘긴다.
- If `Execution Path` is `existing-code-change` or `new-feature-or-large-task`, continue through spec or change spec, plan, and spec / plan review. There is no separate REQUEST review: the spec / plan review also checks REQUEST.md (requirements, scope, AC).
- spec 작성을 시작하기 전에 `REQUEST.md ## Risk Tier` 6항목을 즉시 채운다 — `- 최종 등급: full`(이 skill 의 경로는 `full`), 최초 등급, baseline HEAD(`git rev-parse HEAD`), 근거 신호, override·상향 이력, 변경 파일 요약. `-` 로 두면 `prepare_review_pipeline.sh` 가 malformed 경고를 낸다. 표의 둘째·셋째 행(`구현 중`·`검증 중` 출발)으로 들어온 작업은 이미 적힌 최초 등급·baseline HEAD 를 그대로 두고, standard 에서 올렸으면 이력에 `standard → full` 과 주체·근거를 적는다.
- Use `bash rd-workflow/scripts/prepare_review_pipeline.sh spec-plan` or the explicit spec / plan paths plus `bash rd-workflow/scripts/run_review_turn.sh ...` for spec / plan review.
- Do not edit the SESSION.md Status or Current Owner by hand after writing an Author turn. `run_review_turn.sh` hands them over, and tells you the next action when it cannot.
- spec/plan review 가 REQUEST 의 요구·범위·AC 를 고치라고 하면 Author 턴에서 REQUEST.md 를 함께 고친다. 범위를 좁혀 뗀 기능은 `## Constraints` 에 `- 정리 후보: <기능> — <사유>` 줄로 적고 완료 보고 `## 정리 후보` 로 넘긴다. FR 로 등록하지 않는다.
- **범위 밖 항목**: `run_review_turn.sh` 가 Reviewer 턴 뒤에 출력하는 「범위 밖으로 돌린 항목」 목록(모든 Reviewer 턴 — `FILE_BASED_REVIEW_PIPELINE.md` 「범위 규칙」. 구현에서 이 항목을 고치지 않고, 작업 마감 때 FR 등록 여부를 묻는다)을 세션이 끝날 때 리뷰 보고서(`rd-workflow-workspace/reports/reviews/`)와 사용자 응답에 옮긴다. 다음 리뷰 단계의 리뷰어 지시는 스크립트가 같은 작업의 세션에서 이 줄을 직접 모으므로 REQUEST 에 옮겨 적지 않는다. 사람이 남은 이의를 범위 밖으로 정하면 `--decision` 실행 전에 `REQUEST.md ## Constraints` 에 `- 범위 밖: <항목> — <사유> (결정: 사람, <리뷰 종류> 턴 NNN)` 줄을 쓴다.
- Author 턴은 Reviewer 지적에 응답하기 전에 지적마다 사실을 확인하고 「수용 / 반박 / 보류」 와 근거를 적는다. 수용한 지적은 같은 원인의 다른 자리도 찾아 함께 고치고, 찾아본 범위를 응답 줄에 적는다 (`FILE_BASED_REVIEW_PIPELINE.md` 턴 규칙).
  - 드문 환경에서만 생기는 지적이라고 보면 고치지 않고 `- F2 — 범위 밖 요청. 근거: <생기는 조건>` 으로 적는다. 리뷰가 길어지거나 범위 밖 요청이 열려 있으면 `run_review_turn.sh` 가 Reviewer 턴 뒤에 판정 턴을 스스로 부르며 따로 실행할 명령은 없다. 판정 턴이 정한 이의는 `지금 고침` 이면 고치고, `알려진 한계` 는 `- F3 — 판정(알려진 한계). 고치지 않음`, `걷어냄` 은 장치를 걷어낸 뒤 `- F7 — 판정(걷어냄). <걷어낸 것과 바꾼 것>` 으로 적는다 (`FILE_BASED_REVIEW_PIPELINE.md` 「판정 턴」).
- spec·plan 은 이 세션이 직접 쓴다.
- `REQUEST.md` 에 무엇을 만드는지나 왜 만드는지가 비어 있어 답에 따라 만드는 것이 달라지면, spec 을 쓰기 전에 `brainstorming` skill 을 불러 사용자와 설계 문답을 한다. 문답 결과는 이 절차의 spec 에 쓰고 설계 문서를 따로 만들지 않는다. REQUEST 로 정해지면 부르지 않는다. 자율 진행(`/autopilot`, `/fr do` 줄기)에서는 부르지 않는다(`AUTONOMY.md` 「절대 멈추지 않는다」).
- `REQUEST.md ## Task Type` 이 `bugfix`·`refactor` 면 spec 을 쓰기 전에 `rd-workflow/docs/flows/WORKFLOW.md` 「고치기 전 증거 — 버그 재현과 옛 구현 비교」 대로 재현 명령의 실패 출력(`bugfix`)이나 비교 입력·비교 명령·옛 구현 결과(`refactor`)를 `REQUEST.md ## Change Description` 소제목에 적는다. 버그를 재현하지 못하면 spec 을 쓰지 않고 같은 절의 「재현하지 못했을 때」 항목을 먼저 따른다. plan 의 검증에는 고친 뒤 같은 명령·비교를 돌리는 행을 넣고, `refactor` 는 비교 입력의 출처와 차이가 나면 첫 차이를 찾는 방법을 함께 적는다.
- 설계 문답·spec 작성 중 정적 목업으로 답이 안 나오는 동작 질문을 만나면 `rd-workflow/docs/flows/WORKFLOW.md` 「설계 중 동작 질문 — 일회용 시제품」 절을 따른다.
- Update `CURRENT_TASK.md` at the major checkpoints.
- Status 는 위 `## Status 전이` 절을 따라 기록한다.
- Stop before implementation.
- `/planning-design-intake`에서 REQUEST.md가 이미 생성된 경우, REQUEST.md를 읽고 spec 작성부터 시작한다. REQUEST를 처음부터 새로 작성하지 않는다.
- REQUEST.md에 `## Design Reference Memo`가 있으면, spec 작성 시 해당 내용을 spec의 `## Design Reference` 섹션으로 승격한다.
- spec 작성 완료 후 `/gap-check` 실행을 추천한다: "spec 작성 완료. → `/gap-check`로 기획-디자인 갭 체크를 추천합니다."

Final output:
- `Execution Path`
- `REQUEST.md` status
- spec/plan review 에서 범위를 좁혔으면 남긴 범위와 `정리 후보:` 목록
- spec path
- plan path
- spec / plan review session path
- `Next recommended skill: /implement-reviewed-plan` or `/small-task-implement`
- Any remaining user question, only if it is actually blocking
