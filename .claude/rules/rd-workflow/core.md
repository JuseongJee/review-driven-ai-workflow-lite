기본 인터페이스는 `짧은 자연어 요청`이다 (예: `"standard 로 보고 바로 구현해줘"`). 프롬프트 파일은 예문·보정·수동 복구용이다.

## 우선 원칙

1. 규칙·제약은 `PROJECT_CONTEXT.md`를 먼저 읽는다.
2. 작업은 `REQUEST.md`·`CURRENT_TASK.md`에 적힌 범위 안에서만 한다. REQUEST 가 없는 `light` 는 현재 사용자 요청과 시작 보고 블록에 적은 범위가 권위다.
3. 범위 밖이지만 가치 있는 항목은 완료 보고 `## 정리 후보` 에 남기고 AI 가 스스로 FR 로 등록하지 않는다. 후보마다 FR 등록을 추천하는지와 이유를 붙인다. 사람이 보는 세션이면 마감 응답에서 리뷰의 `범위 밖:` 줄과 그 밖의 후보를 가르지 않고 선택 창으로 등록할 것을 한 번에 묻고, 고른 것만 `/fr add` 절차로 등록한다. 무인 실행(autopilot, `/fr do --headless`)은 묻지 않고 추천과 이유만 적는다(`/fr do` 호출 세션의 예외: `fr/do.md` 3절 4단계).
4. 작업 착수 시 `rd-workflow/docs/flows/WORKFLOW.md` 위험 등급 절로 등급(`light`/`standard`/`full`)을 판정하고, 그 절의 시작 보고 블록과 절차표를 따른다. `full` 은 reviewed spec/plan 없이 구현하지 않는다.
5. 판정이 모호하면 한 단계 아래 등급을 택한다(하향 규칙도 같은 절). 배포·삭제·발송처럼 git 밖에 남는 실행은 등급과 별개로 실행 직전에 대상과 복구 방법을 확인받는다(`WORKFLOW.md` 「되돌리기 어려운 실행 — 등급과 별개」).
6. 구현 후에는 검증을 실행한다 (절대 규칙 참조).

## Intake 규칙

새 작업 요청은 등급을 판정한다. `light`·`standard` 는 FR 등록 없이 바로 진행한다(`light` 를 여기서 할지 새 줄기에서 할지는 `rd-workflow/docs/flows/LIGHT.md` 「light 등급 체크리스트」 0항). `full` 은 시작 보고 블록을 낸 뒤 FR 에 등록하고(`/fr add` 절차) "FR 등록: **{title}** — {summary}. 다음 단계를 지정해주세요."를 출력한 뒤 지시를 기다린다. `/fr take` 로 만든 FR 은 `full` 이어도 기다리지 않는다. 등록된 FR 을 `light`·`standard` 로 착수하면 마감에서 FR 을 done 처리한다.

진행 중(`CURRENT_TASK.md` Status ≠ `대기 중`)에 들어온 독립 요청은 **FR 로 등록**한다. **동시 착수 여부는 사용자가 정한다.** 지시가 있으면 별도 worktree 로 착수하고, 없으면 "FR 등록: **{title}**. 현재 작업 완료 후 진행하거나, 지금 별도 worktree 로 동시에 진행할 수 있습니다." 를 알린 뒤 현재 작업으로 복귀한다. 등록 제외: `/fr add` 직접 호출 / 단순 질문·확인, 워크플로 지시, 메타 대화 / 이미 등록된 요청의 후속 대화.

**인프라 결함 라우팅**: rd-workflow 인프라 자체(산출물 문서·`rd-workflow/scripts/`·`rd-workflow/claude_skills/`)의 결함은 FR 로 등록하지 않고 `rd-workflow-workspace/reports/workflow-defects/`에 보고 파일만 만든다 (`rd-workflow/docs/guides/workflow-defect-reporting.md`).

## Workflow 우선순위

- worktree 는 promote 가 만든 것(task-state `worktree-path`)을 쓰고, 구현은 세션이 직접 한다. plan 이 파일이 겹치지 않는 task 여럿으로 나뉠 때만 subagent 로 나누며, 순서는 `rd-workflow/docs/guides/plan-parallel-phases.md`(사용자가 방식을 지정하면 그쪽), dispatch prompt 에는 `rd-workflow/docs/guides/subagent-git-safety.md` 의 git 안전 문구를 넣는다.
- merge·폐기·데이터 삭제·외부 발행 등 파괴적·비가역 결정, 블로커(정보 부족·반복 실패·진행 불능), 요구사항이 바뀌는 범위 변경, 제품 방향은 반드시 묻는다. 예외(`fr_do_auto_push`·`defect_report_auto_publish`)는 `AUTONOMY.md` 중단 조건 6 ④.
- 실행 모드 기본값은 `rd-workflow/docs/flows/EXECUTION_MODE.md`, 중단 조건은 `rd-workflow/docs/flows/AUTONOMY.md` 가 정본이며 세션 지시가 우선한다.

## 핵심 절차

- **`full`**: `FR 등록 → REQUEST 작성 → spec/change spec → plan → spec/plan review(REQUEST 포함) → 구현 → 검증 → final diff review → REQUEST 아카이브`
- **`standard`**: `promote.sh --size small → 축약 REQUEST → 구현 → 검증 → 커밋 전 재분류 → final diff review → REQUEST 아카이브`
- **`light`**: `구현 → 검증 → 커밋 전 재분류 → 기본 브랜치 커밋 1회 (+ reports/tier-log.md 행)` — REQUEST·리뷰·아카이브 없음.

### REQUEST 아카이브

- 마감(REQUEST 보관·FR done·완료 보고·`/clear` 안내·작업 tab 정리의 몫)은 `rd-workflow/docs/flows/WORKFLOW.md` 「REQUEST 아카이브」 절을 따른다.
- **발행 승인**: 승인 주체와 큐 경유 발행, 호출 세션의 `rd publish watch`·`next` 는 `rd-workflow/docs/flows/PUBLISH.md` 를 따른다(머리의 상황 색인으로 필요한 절을 찾는다).

## 절대 규칙 (모든 skill에 공통 적용)

- **`standard`·`full` 은 구현 완료 후 반드시 `/final-diff-review`를 거친다.** 건너뛰고 merge하거나 작업을 종료하지 않는다. `light` 는 커밋 전 재분류가 이를 대신하며, 재분류에서 신호가 벗어나면 상향한다.
- **테스트는 꼭 필요한 것만, 시간 비용을 재서 만든다.** 통과만 하고 시간을 먹는 테스트는 부채이므로 만들지 않고, 발견하면 지운다. spec/plan 과 리뷰에서 점검한다: ① 이 테스트가 없으면 어떤 실수가 실제로 새는가 — 답이 없으면 만들지 않는다 ② 테스트 도구·fixture·판정 로직을 검사하는 메타 테스트, 같은 사실을 다른 경로로 다시 확인하는 중복, "옛 패턴이 다시 나타나지 않는가" 류의 잔존 grep, 현실에서 일어나지 않는 실패 주입(가짜 git·바이트 훼손·경쟁 창 재현)은 기본적으로 만들지 않는다 ③ 수 초를 넘는 케이스는 그 비용을 정당화하는 사유를 plan 에 적는다 ④ 검증은 고친 영역에 맞는 범위만 돌리고, 전수 재실행을 절차(아카이브·커밋 게이트)에 넣지 않는다 ⑤ 새 단언이 실수를 잡는지 의심되면 변이를 주입해 FAIL 을 확인할 수 있다(선택, `rd-workflow/docs/guides/mutation-check.md`. 일회성 검사라 ②의 대상이 아니다).
- **검증**: 구현 후 `bash rd-workflow/scripts/{test,lint,typecheck,build}.sh`를 실행한다(프로젝트에 맞게 교체, build 실패는 검증 실패). 교체 전(`TEMPLATE_STUB` 마커 존재)에는 설계상 exit 1 이므로 plan의 검증 Expected를 exit 0으로 쓰지 않는다.
- **워크플로 인프라 검증**: rd-workflow 인프라(lifecycle·review 스크립트)를 수정했다면 고친 스크립트의 테스트 파일만 `bash rd-workflow/scripts/self_test.sh <테스트 파일...>` 로 돌린다(리뷰 전 증거 포함). 그룹(`hooks` `review` `lifecycle` `publish` `skills` `build`)·전수(인자 없음)는 템플릿 배포 전에 한 번 돌리거나 사람이 요청할 때 돌린다.

## Review 규칙

- `full` 은 `spec/plan review`(REQUEST 포함)와 `final diff review`를, `standard` 는 `final diff review` 를 건너뛰지 않는다.
- `bash rd-workflow/scripts/rd review converged <세션>` 이 `converged` 로 판정하면 종결한다. 종결을 막는 이의는 제품·워크플로 스크립트의 동작 결함(요청·AC·spec 과 다른 동작 포함)뿐이고, 남아 있으면 사람 없이 턴을 잇는다. `awaiting-user` 는 요구사항·범위가 바뀌는 선택과 턴 한도 도달 둘뿐이다. 이의 문턱·범위 밖·판정 턴·턴 한도·리뷰 보고서는 `rd-workflow/docs/flows/FILE_BASED_REVIEW_PIPELINE.md` 「턴 규칙」·「판정 턴」·「턴 한도 도달」·「리뷰 요약 report」 가 정본이다.
- **autopilot·반자율 모드에서는** `rd-workflow/docs/flows/AUTONOMY.md`의 자율 실행 규칙이 이 섹션보다 우선한다.
- plan의 `mechanical` task는 task별 리뷰를 생략하고, spec/plan review는 같은 phase task의 파일 비중첩을 필수 확인한다 (`rd-workflow/docs/guides/plan-parallel-phases.md`).

## Always Read

- 작업 시작 시: `REQUEST.md`, `PROJECT_CONTEXT.md`, `CURRENT_TASK.md`
- 필요할 때만: `rd-workflow-workspace/backlog/FUTURE_REQUESTS.md`(FR 기록·조회·autopilot) / `rd-workflow/docs/flows/WORKFLOW.md`(작업 분기) / `rd-workflow/docs/AI_DOC_MAP.md`(문서 위치) / `rd-workflow/docs/prompts/README.md`(프롬프트 파일)
