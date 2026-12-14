기본 인터페이스는 `짧은 자연어 요청`이다 (예: `"standard 로 보고 바로 구현해줘"`). 프롬프트 파일은 예문·보정·수동 복구용이다.

## 우선 원칙

1. 규칙·제약은 `PROJECT_CONTEXT.md`를 먼저 읽는다.
2. 작업은 `REQUEST.md`·`CURRENT_TASK.md`에 적힌 범위 안에서만 한다. REQUEST 가 없는 `light` 는 현재 사용자 요청과 시작 보고 블록에 적은 범위가 권위이며, 그 밖의 변경은 하지 않는다.
3. 범위 밖이지만 가치 있는 항목은 완료 보고 `## 정리 후보` 에 목록으로 남긴다. AI 는 이 항목을 FR 로 등록하지 않는다. 등록은 사용자가 `/fr add` 로 고른다. 예외: `/fr do` 호출 세션은 `workflow.json` 의 `fr_do_auto_register` 가 `true` 면 줄기 마감 보고의 후보를 기준으로 걸러 `idea` 로 등록한다(`fr/do.md` 3절 4단계).
4. 작업 착수 시 `rd-workflow/docs/flows/WORKFLOW.md` 위험 등급 절로 등급(`light`/`standard`/`full`)을 판정하고, 그 절의 시작 보고 블록과 절차표를 따른다. `full` 은 reviewed spec/plan 없이 구현하지 않는다.
5. 판정이 모호하면 한 단계 아래 등급을 택한다. 하향 규칙도 같은 절을 따른다. 배포·삭제·발송처럼 git 밖에 남는 실행은 등급과 별개로 실행 직전에 대상과 복구 방법을 확인받는다(`WORKFLOW.md` 「되돌리기 어려운 실행 — 등급과 별개」).
6. 구현 후에는 검증을 실행한다 (절대 규칙 참조).

## Intake 규칙

새 작업 요청이 오면 등급을 판정한다. `light`·`standard` 는 FR 등록 없이 바로 진행하고(`light` 는 시작 전에 `rd light check` 가 `ask` 이면 여기서 할지 새 줄기에서 할지 한 번 묻는다. 요청에 「여기서」「새 줄기로」 같은 답이 이미 있으면 묻지 않고 그 답을 따른다 — `rd-workflow/docs/flows/LIGHT.md` 「light 등급 체크리스트」 0항), `full` 은 시작 보고 블록을 낸 뒤 FR 에 등록하고(`/fr add` 절차) "FR 등록: **{title}** — {summary}. 다음 단계를 지정해주세요."를 출력한 뒤 지시를 기다린다. 이미 등록된 FR 을 착수할 때 `light`·`standard` 로 판정되면 그 등급 절차로 진행하고 마감에서 FR 을 done 처리한다. `/fr take` 로 만든 FR 은 `full` 이어도 지시를 기다리지 않는다(`rd-workflow/claude_skills/fr/take.md`).

진행 중(`CURRENT_TASK.md` Status ≠ `대기 중`)에 들어온 독립 요청은 **FR 로 등록**한다. **동시 착수 여부는 사용자가 정하며 AI 가 임의로 동시 착수하지 않는다.** 지시가 있으면 별도 worktree 로 착수하고, 없으면 "FR 등록: **{title}**. 현재 작업 완료 후 진행하거나, 지금 별도 worktree 로 동시에 진행할 수 있습니다." 를 알린 뒤 현재 작업으로 복귀한다.

등록 제외: `/fr add` 직접 호출(FR skill이 처리) / 단순 질문·확인, 워크플로 지시, 메타 대화 / 이미 등록된 요청의 후속 대화(clarification·수정·재시도).

**인프라 결함 라우팅**: rd-workflow 인프라 자체(산출물 문서·`rd-workflow/scripts/`·`rd-workflow/claude_skills/`)의 결함은 소비 프로젝트 FR 로 등록하지 않고 `rd-workflow-workspace/reports/workflow-defects/`에 보고 파일만 만든다 (기준·형식: `rd-workflow/docs/guides/workflow-defect-reporting.md`).

## Workflow 우선순위

worktree 는 promote 가 만든 것(task-state `worktree-path`)을 쓴다. 구현의 기본은 세션이 직접 구현하는 것이다. plan 이 파일이 겹치지 않는 task 여럿으로 나뉠 때만 subagent 로 나눈다.

- merge·폐기·데이터 삭제·외부 발행 등 파괴적·비가역 결정, 블로커(정보 부족·반복 실패·진행 불능), 요구사항이 바뀌는 범위 변경, 제품 방향은 반드시 묻는다. `workflow.json` 으로 미리 승인한 회차 끝 push(`fr_do_auto_push`)와 결함 보고 발행(`defect_report_auto_publish`)은 예외다(`AUTONOMY.md` 중단 조건 6 ④).
- subagent 로 나눌 때 dispatch 순서(순차 의존은 순차, phase 안은 병렬)는 `rd-workflow/docs/guides/plan-parallel-phases.md` 를 따르고, 사용자가 방식을 지정하면 그쪽을 따른다.
- subagent dispatch prompt에 `rd-workflow/docs/guides/subagent-git-safety.md`의 git 안전 문구를 포함한다 (공유 워킹트리 브랜치 전환 금지).

실행 모드(`manual`·`semi-auto`(기본)·`/autopilot`)의 기본값 판정은 `rd-workflow/docs/flows/EXECUTION_MODE.md`, 중단 조건은 `rd-workflow/docs/flows/AUTONOMY.md` 가 정본이며 세션 지시가 우선한다.

## 핵심 절차

- **`full`**: `FR 등록 → REQUEST 작성 → spec/change spec → plan → spec/plan review(REQUEST 포함) → 구현 → 검증 → final diff review → REQUEST 아카이브`
- **`standard`**: `promote.sh --size small → 축약 REQUEST → 구현 → 검증 → 커밋 전 재분류 → final diff review → REQUEST 아카이브`
- **`light`**: `구현 → 검증 → 커밋 전 재분류 → 기본 브랜치 커밋 1회 (+ reports/tier-log.md 행)` — REQUEST·리뷰·아카이브 없음.

### REQUEST 아카이브

- `REQUEST.md`를 `rd-workflow-workspace/backlog/request-archive/YYYY-MM-DD-HHMM-${SHORT_TITLE}.md`로 복사한 뒤 초기 템플릿 상태로 비운다. 기록 커밋과 발행 순서는 `WORKFLOW.md` 「REQUEST 아카이브」 절을 따르고, `CURRENT_TASK.md` 미러는 `archive.sh` 가 되돌린다.
- `Source FR`이 `-`가 아니면 기록 커밋 단계에서 `bash rd-workflow/scripts/rd task fr-done`을 호출한다. 폐기로 닫는 FR 은 그 전에 `/fr status <slug> dropped` 로 닫는다(`fr-done` 은 dropped 를 보존한다). `fr-done`이 실패해도 발행은 계속하고 출력을 completion report 의 「FR 정리 결과」 절로 옮긴다(재시도·인덱스 정리는 `fr/archive.md`).
- `rd-workflow/config/workflow.json` 의 `auto_completion_report` 가 `true` 면 자동으로(파일·키가 없으면 `false`), 아니면 물은 뒤 `rd-workflow-workspace/reports/completions/YYYY-MM-DD-HHMM-작업명.md`에 report를 쓴다. 첫 절 `## 사용자에게 달라진 것` 은 `## PR 본문` 절을 담은 가장 최근 final diff review Author 턴의 `User-visible Changes` 를 옮기고, 마지막 절 `## 정리 후보` 에는 final-diff-review 가 넘긴 후보를 목록으로 적는다(없으면 `없음`). AI 는 후보를 FR 로 등록하지 않는다.
- **완전 마감 후 `/clear` 안내 (필수)**: 아카이브 완료 + 산출물 손실 없음 확인(remote-mode는 push까지, local-only는 commit·merge까지) 후 마지막 응답에 `/clear` 가능 여부를 한 줄 명시한다. 같은 응답에서 `범위 밖:` 목록의 FR 등록 여부를 묻는다(「Review 규칙」). 사용자가 FR 등록을 요청하면 등록을 먼저 처리한다. promote 가 띄운 작업 tab 의 세션은 마지막 응답에 worktree·로컬 브랜치·tab 정리와 `rd task list` 를 적지 않는다. 그 정리는 tab 을 띄운 호출 세션의 `rd task list` 몫이므로 정리 잔여 줄은 호출 세션에 넘기는 보고에만 적는다. `rd task list` 가 tab 을 닫지 못했다고 알리면 그 명령을 실행한 세션이 사용자에게 직접 닫아 달라고 안내한다.
- **발행 승인**: 승인 주체(`publish_approval`)와 큐 경유 발행(`rd publish request·wait·run`), 호출 세션의 `rd publish watch`·`next` 는 `rd-workflow/docs/flows/PUBLISH.md` 를 따른다(머리의 상황 색인으로 필요한 절을 찾는다).

## 절대 규칙 (모든 skill에 공통 적용)

- **`standard`·`full` 은 구현 완료 후 반드시 `/final-diff-review`를 거친다.** 건너뛰고 merge하거나 작업을 종료하지 않는다. `light` 는 커밋 전 재분류가 이를 대신하며, 재분류에서 신호가 벗어나면 상향한다.
- **테스트는 꼭 필요한 것만, 시간 비용을 재서 만든다.** 테스트의 가치는 실수를 잡는 데 있다. 통과만 하고 시간을 먹는 테스트는 부채이므로 만들지 않고, 발견하면 지운다. spec/plan 과 리뷰에서 다음을 점검한다: ① 이 테스트가 없으면 어떤 실수가 실제로 새는가 — 답이 없으면 만들지 않는다 ② 테스트 도구·fixture·판정 로직 자체를 검사하는 메타 테스트, 같은 사실을 다른 경로로 다시 확인하는 중복, "옛 패턴이 다시 나타나지 않는가" 류의 잔존 grep, 현실에서 일어나지 않는 실패 주입(가짜 git·바이트 훼손·경쟁 창 재현)은 기본적으로 만들지 않는다 ③ 실행 시간을 추정해 수 초를 넘는 케이스는 그 비용을 정당화하는 사유를 plan 에 적는다 ④ 검증은 고친 영역에 맞는 범위만 돌리고, 전수 재실행을 절차(아카이브·커밋 게이트)에 넣지 않는다. ⑤ 새 단언이 실수를 잡는지 의심되면 변이를 주입해 FAIL 을 확인할 수 있다(선택, `rd-workflow/docs/guides/mutation-check.md`). 저장소에 남지 않는 일회성 검사라 ②의 실패 주입 금지 대상이 아니다.
- **검증**: 구현 후 `bash rd-workflow/scripts/{test,lint,typecheck,build}.sh`를 실행한다(프로젝트에 맞게 교체, build 실패는 검증 실패). 교체 전(`TEMPLATE_STUB` 마커 존재)에는 설계상 exit 1 이므로 plan의 검증 Expected를 exit 0으로 쓰지 않는다.
- **워크플로 인프라 검증**: rd-workflow 인프라(lifecycle·review 스크립트)를 수정했다면 고친 스크립트의 테스트 파일만 `bash rd-workflow/scripts/self_test.sh <테스트 파일...>` 로 돌린다(리뷰 전 증거 포함). 그룹(`hooks` `review` `lifecycle` `publish` `skills` `build`)·전수(인자 없음)는 템플릿 배포 전에 한 번 돌리거나 사람이 요청할 때 돌린다.

## Review 규칙

- `full` 은 `spec/plan review`, `final diff review`를 건너뛰지 않는다. REQUEST 는 spec/plan review 가 함께 본다(별도 REQUEST review 없음). `standard` 는 `final diff review` 를 건너뛰지 않는다.
- `bash rd-workflow/scripts/rd review converged <세션>` 이 `converged` 로 판정하면 종결한다(최신 Reviewer 턴의 `이의 없음` 에 더해 후보가 둘 이상이면 남은 후보의 확인 턴이 필요하다). 종결을 막는 이의가 남으면 Author 가 고치거나 코드·실행 근거로 반박해 Reviewer 가 받아들일 때까지 사람 없이 턴을 잇는다.
- 턴 한도(`REVIEW_TURN_LIMIT`, 기본 20)는 리뷰가 끝없이 도는 것을 막는 장치이고, 리뷰를 빨리 끝내는 수단이 아니다. `awaiting-user` 는 요구사항·범위가 바뀌는 선택과 턴 한도 도달 둘뿐이다(연장: `FILE_BASED_REVIEW_PIPELINE.md` 「턴 한도 도달」).
- 종결을 막는 이의는 제품·워크플로 스크립트의 동작 결함(요청·AC·spec 과 다른 동작 포함)뿐이다. 테스트가 실수를 잡지 못한다는 지적(테스트 공백), `CURRENT_TASK.md` 정합, 변이 표·PR 본문·완료 보고·REQUEST 의 형식, 범위 밖의 기존 결함은 참고 줄로만 적는다. 정본은 `FILE_BASED_REVIEW_PIPELINE.md` 「턴 규칙」 이고, 리뷰어가 쓰지 않는 지적의 금지 목록도 그 절에 있다.
- 드문 환경에서만 생기는 문제는 첫 Reviewer 턴부터 `범위 밖:` 줄로 적고 Author 는 고치지 않는다(기준: `FILE_BASED_REVIEW_PIPELINE.md` 「범위 규칙」). FR 등록 여부는 발행 뒤 마감 응답에서 한 번에 묻는다. `/fr do` 줄기는 호출 세션이 `fr/do.md` 3절 4단계로 처리한다(`fr_do_auto_register` 가 켜지면 묻지 않고 기준으로 등록).
- Author 는 「수용 / 반박 / 보류」 외에 드문 환경이라고 보는 지적을 `범위 밖 요청` 으로 응답할 수 있다. 리뷰가 길어지거나 범위 밖 요청이 열려 있으면 `run_review_turn.sh` 가 판정 턴을 불러 남은 이의를 `지금 고침`·`알려진 한계`·`걷어냄` 으로 정하고, Author 는 그 판정을 따른다(정본: `FILE_BASED_REVIEW_PIPELINE.md` 「판정 턴」).
- **autopilot·반자율 모드에서는** `rd-workflow/docs/flows/AUTONOMY.md`의 자율 실행 규칙이 이 섹션보다 우선한다.
- 세션 종료 시 `rd-workflow-workspace/reports/reviews/`에 쟁점과 결론을 요약한 report를 쓴다.
- plan의 `mechanical` task는 task별 리뷰를 생략하고, spec/plan review는 같은 phase task의 파일 비중첩을 필수 확인한다 (`rd-workflow/docs/guides/plan-parallel-phases.md`).

## Always Read

- 작업 시작 시: `REQUEST.md`, `PROJECT_CONTEXT.md`, `CURRENT_TASK.md`
- 필요할 때만: `rd-workflow-workspace/backlog/FUTURE_REQUESTS.md`(FR 기록·조회·autopilot) / `rd-workflow/docs/flows/WORKFLOW.md`(작업 분기) / `rd-workflow/docs/AI_DOC_MAP.md`(문서 위치) / `rd-workflow/docs/prompts/README.md`(프롬프트 파일)
