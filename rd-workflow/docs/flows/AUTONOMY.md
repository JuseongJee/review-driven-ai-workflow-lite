# Autonomy Rules (자율 실행 공용 규칙)

autopilot 모드와 반자율(semi-auto) 모드가 공통으로 따르는 자율 실행 규칙의 단일 출처다. 두 모드는 이 문서의 "절대 멈추지 않는다"·"자율 판단 기준"·"중단 조건"을 동일하게 적용한다. 모드별 특화 게이트(autopilot의 작업·실행 모드 선택 등)는 각 모드 문서에 별도로 둔다.

**적용 대상:**
- autopilot 모드: `rd-workflow/claude_skills/autopilot/SKILL.md`가 이 문서를 참조한다. autopilot 특화 예외 게이트(§1 작업 선택·실행 모드 선택)는 SKILL.md에 있으며 이 문서보다 우선한다.
- 반자율 모드: `.claude/rules/rd-workflow/core.md` 「Workflow 우선순위」 의 실행 모드 항목이 이 문서를 참조한다. 착수 지시 이후부터 적용된다 (Intake 규칙은 유지 — 새 요청은 등급 판정 후 `light`·`standard` 는 즉시 진행(`light` 는 새 탭에서 시작한다 — 무인 실행에서는 `rd light check` 가 `here` 라 그 세션에서 한다), `full` 만 FR 등록 후 착수 지시 대기).
- 절대 규칙과 일반 모드의 review 턴 한도(20턴)는 이 문서로 바뀌지 않는다. 턴 한도는 리뷰가 끝없이 도는 것을 막는 장치이고, 리뷰를 빨리 끝내는 수단이 아니다.

## 절대 멈추지 않는다

착수 이후 아래 상황에서 사용자 응답을 기다리지 않는다:

- "다음 단계는...", "다음: /skill-name" 안내 후 사용자 응답을 기다리지 않는다 — 바로 실행한다
- "어떻게 하시겠습니까?", "어떤 방식을 선호하시나요?" 묻지 않는다 — 추천안을 자율 선택한다
- review 완료 후 "마무리를 승인해주세요" 묻지 않는다 — `rd review converged` 가 `converged` 면 바로 다음 단계로 간다. 이것은 리뷰 종결 후 **다음 단계 진입**을 묻지 않는다는 뜻이지 발행을 묻지 않는다는 뜻이 아니다 (발행은 [`rd-workflow/docs/flows/PUBLISH.md`](PUBLISH.md) 가 규정한다).
- final-diff-review(`standard`·`full`) 이후의 merge·tag·push 는 **자동 선택 대상이 아니다** — 발행 직전 1회 사용자 승인을 받는다. 예외는 프로젝트가 `publish_approval: auto` 로 발행을 미리 승인해 두고 그 자격을 통과한 경우다. [`rd-workflow/docs/flows/PUBLISH.md`](PUBLISH.md) 를 따른다.
- 설계 중 생기는 질문을 사용자에게 묻지 않고 자율로 정한다:
  - 요구사항 탐색 질문 → 세션 컨텍스트(REQUEST.md, PROJECT_CONTEXT.md, CURRENT_TASK.md, 대화 이력)에서 답변하고 진행
  - 설계 대안 제시 + 승인 요청 → 추천안(recommended)을 선택, 없으면 REQUEST의 제약/AC와 가장 부합하는 옵션 선택, 우열이 서지 않으면 가장 단순한 옵션 선택 (단, PROJECT_CONTEXT.md의 필수 제약을 위반하는 옵션은 제외)
  - 추가 확인 질문 → 기존 컨텍스트로 판단, 판단 불가 시에만 멈춤 (판단 근거를 완료 보고서 "주요 결정" 테이블에 기록)
  - 모든 옵션이 필수 제약을 위반하거나 판단 근거가 전혀 없으면 멈추고 사용자에게 보고
  - 버그를 재현하지 못했을 때 자료를 부탁하는 일은 설계 질문이 아니다 — 반자율은 부탁하고 답을 기다리며, autopilot 은 묻지 않는다 ([`WORKFLOW.md`](WORKFLOW.md) 「고치기 전 증거 — 버그 재현과 옛 구현 비교」)

## 자율 판단 기준

- 2-3개 선택지가 있으면 추천안(recommended)을 선택한다
- 추천이 없으면 가장 단순한 옵션을 선택한다
- 판단 근거를 완료 보고서의 "주요 결정" 테이블에 기록한다

## 모드 결정과 review 실행

**기본 실행 모드 결정**: 세션 시작 또는 작업 착수를 판단하는 시점에 agent 는 `rd-workflow/config/workflow.json` 의 `default_execution_mode` 로 기본 실행 모드를 판정한다. 판정 표·순서·경고의 정본은 [`rd-workflow/docs/flows/EXECUTION_MODE.md`](EXECUTION_MODE.md) 다.

**review 턴 실행** (autopilot 전용):
- 아래 두 환경변수는 **autopilot 모드에만 붙인다.** 기존 스크립트를 변경하지 않고 아래처럼 실행한다:
  ```bash
  REVIEW_TURN_LIMIT=50 bash rd-workflow/scripts/prepare_review_pipeline.sh <kind> [args...]
  RD_AUTOPILOT=1 bash rd-workflow/scripts/run_review_turn.sh <session-path>
  ```
- `REVIEW_TURN_LIMIT=50`: autopilot 의 review 턴 한도를 20턴이 아닌 50턴으로 올린다.
- `RD_AUTOPILOT=1`: reviewer 입력 앞에 동일 fr의 Attempt History를 주입한다. **동시에 self-review 차단 게이트를 자동 진행으로 바꾼다** — 독립 reviewer 가 없어 reviewer 가 `claude` 로 fallback 될 때 일반 모드는 차단하는데, 이 플래그가 그 차단을 없앤다. 주입만 하는 플래그가 아니다.
- **`manual`·`semi-auto` 모두 두 변수를 붙이지 않는다.** 두 모드 모두 review 턴 한도는 20턴이고 `self_review_policy=block` 이 그대로 적용된다. semi-auto 가 self-review 를 자동 통과하는 경로는 없다.

**3모드 매트릭스**

| 모드 | 턴 한도 | `RD_AUTOPILOT` | self-review |
|---|---|---|---|
| `manual` | 20 | 미설정 | `block`(차단) |
| `semi-auto` | 20 | **미설정** | `block`(차단) |
| autopilot | 50 | `1` | 자동 진행 |

## 발행

seal 뒤 발행(merge·tag·push)의 승인 주체와 순서는 [`rd-workflow/docs/flows/PUBLISH.md`](PUBLISH.md) 가 정본이다. 그 문서 머리의 상황 색인으로 필요한 절만 찾아 읽는다.

## 실행 모드와 skill 호출 권한

`disable-model-invocation` 은 **자율성 통제 축이 아니다.** 자율성은 `rd-workflow/config/workflow.json` 의 `default_execution_mode` 가 담당하고, 이 플래그는 **파괴적·고비용 행위에 사람 승인을 요구**하는 데만 쓴다. 두 축을 겹쳐 쓰면 설정과 동작이 어긋난다.

| skill 분류 | 대상 | `manual` | `semi-auto` | autopilot |
|---|---|---|---|---|
| 단계 전환 | `request-to-reviewed-plan` `planning-design-intake` `implement-reviewed-plan` `final-diff-review` `small-task-implement` `gap-check` | 모델 호출 가능하나 **사용자의 단계 진입 지시 없이 시작하지 않는다** | 자율 진입 | 자율 진입 |
| 기록·설정 | `fr` `review-config` | 자율 (`fr` 은 아래 서브커맨드 경계를 따른다) | 자율 (같음) | 자율 (같음) |
| 파괴적·고비용 | `comprehensive-audit` `tpl` `fr-do-all` (개발 저장소에서는 `publish` 포함) | 사람만 | 사람만 | 사람만 |

`fr` 서브커맨드 경계 — 모델이 사용자의 명시 요청 없이 스스로 호출한 경우 `list`·`pri`·`inspect` 와 **로컬 전용 `add`** 만 수행한다. 자기호출 `add` 는 `fr_github` 가 활성이어도 `gh issue create` 로 넘어가지 않고 로컬 등록에서 멈추며, 발행이 필요하면 사용자에게 요청을 안내한다 — **외부 발행은 파괴적·비가역 행위이므로 backend 설정이 승인을 대신하지 않는다.** `push`(외부 저장소 Issue 발행)·`take`(팀 Issue 선점)·`do`(여러 FR 처리)·`groom`·`archive`·`park`·`status` 는 사용자의 명시 요청을 요구한다. 플래그가 skill 단위여서 부분 개방이 불가하므로 이 경계는 문서 계약이며 harness 강제가 아니다.

`manual` 의 단계 진입 대기도 문서 계약이다. 2026-09-07 결정으로 harness 강제 대신 이 절과 각 skill 본문의 자기 점검 한 줄이 그 계약을 담당한다.

### 오해 이력 (2026-04-07)

`rd-workflow-workspace/handoffs/review_pipeline/20260407_051351_final-diff-review/turns/007_author.md:7` 은 이 플래그를 **"이 skill 이 내부에서 다른 모델을 호출하지 않는다는 의미이며 자연어 매칭 자체를 막지 않는다"** 로 해석해, 같은 세션 `turns/006_reviewer.md:9`(Medium) 과 `20260409_100035_final-diff-review/turns/002_reviewer.md`(High) 의 "자연어 진입 경로 dead-end" 지적을 종결시켰다. **이 해석은 사실과 다르다.** 실제 의미는 **"모델이 이 skill 을 Skill 도구로 호출할 수 없다"** 이며, 2026-09-07 세션의 거부 메시지(`cannot be used with Skill tool due to disable-model-invocation`)가 이를 직접 확인했다. 플래그를 새로 붙이거나 떼기 전에 위 축 분리를 먼저 확인한다.

## 중단 조건 (= "중대한 변경 사항"의 객관 정의)

아래 중 하나라도 발생하면 자율 진행을 멈추고 `awaiting-user`로 전환한 뒤 사유를 보고한다:

1. review 턴 한도 도달 — **50턴은 autopilot 기준**이다. `semi-auto` 는 manual 과 동일하게 20턴에서 `awaiting-user` 로 전환한다. 한도 전에는 종결을 막는 이의가 남아 있어도 멈추지 않고 Author·Reviewer 턴을 잇는다. 결함인지 아닌지에 대한 이견은 중단 조건이 아니다(Author 가 코드·실행으로 확인해 고치거나 반박한다). 한도에 닿아 이의를 이어 가는 연장은 사람이 정한다. 예외: 이의 없이 수렴한 세션을 바뀐 트리로 한 번 재확인하는 `--reopen` 과 종결 결정 뒤 확인 턴은 실행기·seal 안내가 알려 주는 연장 값을 그대로 쓰며 중단 조건이 아니다.
2. 디버깅 3회 실패
3. 사람의 우선순위 결정이 반드시 필요한 경우 (기술적 판단이 아닌 비즈니스 판단 — REQUEST/FR의 전제가 깨지는 요구사항·범위 변화 포함)
4. 세션 한계 도달
5. 설계 중 모든 옵션이 필수 제약을 위반하거나 판단 근거가 전혀 없는 경우
6. **파괴적·비가역 작업** — 데이터 삭제, 외부 배포·공개 릴리즈 발행, 권한/계정 변경 등은 자율 진행하지 않고 멈춘다. **예외 다섯 가지**: ① **사용자 승인, 호출 세션 허가, 또는 `publish_approval: auto` 의 자격 통과 이후** 현재 FR의 정규 archive lifecycle(`archive.sh`, 큐 경유면 `rd publish run`, 묻지 않고 발행이면 `archive.sh --auto-publish`)에서 수행되는 merge·tag·push — `PUBLISH.md` 의 승인·허가를 받은 뒤의 단계다. **사용자 승인 경로에서는 승인 자체를 이 조건의 일반 규칙대로 반드시 묻는다.** 무인(headless) 실행에서는 front-end(`/fr do --headless`, 엔진 `ralph_drain.sh`)를 띄울 때 사람이 고른 `RD_FINISH_POLICY` 가 그 실행의 발행 승인이며, wrapper 가 발행 요청 큐 없이 `archive.sh` 를 실행한다. ② `light` 등급 마감의 기본 브랜치 커밋 1개 직후 push(새 줄기면 `rd light finish` 의 push) — 원격 모드이고, 시작 보고 블록의 `push 예정` 필드에 `light` 마감 push 를 적었고, 커밋 전 재분류가 `light` 를 확정한 경우에 한한다(WORKFLOW.md 시작 계약·마감 상태 계약). 시작 계약 4항이 ahead 를 감지해 `push 예정` 을 보류로 적었으면 사용자의 명시 채택 없이는 이 push 도 하지 않고 "미push" 로 인계한다. 실패하면 push 를 재시도하지 않고 종료 보고에 "미push" 로 넘긴다. ③ **`publish_approval` 에 따른 `rd pr open`**(push 대상 제외, `auto` 포함) — `PUBLISH.md` 의 승인 주체가 허가한 뒤 팀 저장소에 PR 을 올리는 단계다. `push` 반영은 이 예외에 들지 않으며 항상 중단 대상이다. ④ **`workflow.json` 으로 미리 승인한 두 실행** — `fr_do_auto_push` 가 `true` 인 저장소에서 `/fr do` 호출 세션이 회차 끝에 하는 기본 브랜치 push(`rd-workflow/claude_skills/fr/do.md` 3절 9단계 — 강제 push 없음, `archive_publish: pr` 이면 하지 않음), `defect_report_auto_publish` 가 `true` 인 저장소의 결함 보고 Issue 발행(`rd-workflow/docs/guides/workflow-defect-reporting.md` 「2. 전달 시작」 — 공개 저장소 대상 제외). 설정을 켠 것이 그 실행의 승인이다. ⑤ **목표 루프의 루프 브랜치 push** — `rd goal start` 가 루프 브랜치 `goal/<이름>` 을 원격에 만들 때와 `rd goal finish` 가 루프 브랜치의 남은 커밋을 올릴 때다(강제 push 없음, 저장소 기본 브랜치는 올리지 않음). 시작 문답의 잠금 확인에서 사용자가 승인한 범위다(`rd-workflow/claude_skills/goal-loop/SKILL.md` 「시작」 4단계). 그 밖의 lifecycle script 밖 push·배포·릴리즈·삭제는 착수 지시가 있어도 항상 중단 대상이다.

8. **FR 경과 시간 상한** — 무인(headless) 실행에만 적용한다. 기준은 `autopilot_headless.sh` 호출 1회에서 claude 세션이 도는 경과 시간이고(세션 종료 뒤 wrapper 의 발행 단계는 포함하지 않는다), 기본 상한은 240분이다. 상한은 환경변수 `RD_FR_WALL_MINUTES` > `loop-guard.json` 의 `wall_minutes` 키(분 단위 정수) > 기본값 순으로 정하며, `0` 은 상한 없음이다. 대화형 autopilot·반자율에는 적용하지 않는다. 무인에서는 `awaiting-user` 대신 outcome `blocked:time-cap` 을 기록한다. 발행 단계는 별도 상한을 가진다. 상한은 환경변수 `RD_PUBLISH_WALL_MINUTES` > `loop-guard.json` 의 `publish_wall_minutes` 키 > 기본 30분 순으로 정하며, 분 단위이고 소수를 허용한다. `0` 은 상한 없음이다. 유예는 `RD_FR_WALL_GRACE_SECONDS` 를 공유한다. 상한을 넘기면 발행 그룹에 TERM 을 보내고 유예 뒤 KILL 한다. 결과는 병합 전이면 `blocked:publish-failed`, 병합 후이면 `blocked:publish-incomplete`(이어붙이기)이다. KILL 뒤에도 프로세스가 남으면 `blocked:publish-unsafe` 이며 재실행하지 않는다. 발행 중 wrapper 가 INT·TERM·HUP 을 받으면 같은 회수·분류를 한 뒤 128+신호 번호로 끝난다. 발행 그룹 밖으로 스스로 빠져나간 후손(`setsid` 를 직접 부른 프로세스)은 회수 대상이 아니다.

## 무인(headless) 모드 outcome 매핑

무인 진입(autopilot SKILL.md "무인 진입" 섹션)에서는 위 중단조건에 도달해도 사람을 기다릴 수 없다. 따라서 `awaiting-user` 로 멈춰 대기하는 대신, outcome 토큰 `blocked:<reason>` 을 `$RD_AUTOPILOT_OUTCOME_FILE` 에 기록하고 종료한다(중단조건 도달 시 skill 은 해당 FR status 를 `blocked` 로 기록한다. fr 브랜치가 활성인 작업의 `CURRENT_TASK.md`·task-state 는 reset 하지 않고 보존하며, 재개 후보 제외는 FR 의 blocked 항목이 맡는다. 상세는 autopilot SKILL.md "중단조건 → blocked 매핑"). 정상 완주는 `completed`, 세션 한계는 `resume`, 큐 빔은 `queue-empty` 다. wrapper `rd-workflow/scripts/autopilot_headless.sh` 가 이를 exit code(0/10/20/30/40)로 매핑한다. exit code 해석은 front-end(`/fr do --headless`·`ralph_drain.sh`) 소관이다. `push`·`merge` 정책의 발행은 세션이 아니라 wrapper 가 한다. 세션은 기록 커밋 뒤 내부 토큰 `publish-ready` 를 남기고 끝나며, wrapper 가 `archive.sh` 를 실행한 결과로 `completed` 또는 `blocked:publish-failed`·`blocked:publish-incomplete`·`blocked:publish-unsafe` 를 쓴다. exit code 표는 바뀌지 않는다.

**재개 판정과 `blocked:resume-undetermined`**: 무인 진입은 새 작업을 고르기 전에 진행 중인 fr 작업이 있는지 `rd-workflow/scripts/resume_candidates.sh` 로 판정한다. 출처는 tasks 색인(`<git-common-dir>/rd-workflow/tasks.local`)과 각 worktree 의 `task-state` 이며 메인 `CURRENT_TASK.md` 가 아니다. 판정은 읽기 전용이다. `launch=ok`(대화형 세션 기동 이력) 작업은 무조건 제외하지 않고 세 갈래로 판정한다. herdr 에이전트 목록·이름과 로컬 `claude` 프로세스 cwd 를 읽기 전용으로 관측해 세 관측이 모두 완전하고 세션이 없으면 종료로 보고 후보에 넣는다(색인의 launch 값은 바꾸지 않는다). herdr app 으로 기동한 작업(색인 `launch-backend=hc`)은 이름 조회를 `hc get` 으로 하고, Orca 로 기동한 작업(`launch-backend=orca`)은 색인의 `launch-tab` 으로 `orca agent show`·`orca terminal show` 를 부른다. 세션이 살아 있다는 근거가 있으면 제외한다. 판정할 수 없으면(herdr 없음·조회 실패·시간 초과·불완전 관측) 제외하고 `rd task resolve-launch <slug> --assume-ended` 로 수동 확정하라고 안내한다. 자동으로 띄우지 못한 작업(`launch=none`·`failed`)은 그 worktree 에 손으로 연 세션이 보일 때만 제외하고, 세션이 없거나 판정할 수 없으면 후보에 넣는다(`--no-worktree` 작업의 `launch=none`·`failed` 는 판정을 부른 세션과 작업 폴더가 같아 보지 않는다). `완료`·정리 대기·worktree 부재·source FR 이 `blocked` 인 작업은 후보가 아니다. 생존·소유를 확인할 수 없는 작업(`launch` 가 `unknown`·`launching`·빈 값, 단계 판정 불가, 색인과 작업 파일 불일치, 색인 읽기 실패)이 있고 검증된 후보가 없으면 새 FR 을 고르지 않고 outcome `blocked:resume-undetermined` 로 멈춘다. FR status 와 `CURRENT_TASK.md` 는 바꾸지 않는다(대상 FR 이 없는 전역 실패). 재개 대상·제외 사유·다음 조치는 outcome 둘째 줄 이후에 남고 wrapper 가 이를 출력한다. exit code 표(0/10/20/30/40)는 바뀌지 않는다.

**claude 종료 코드 보존**: wrapper 는 `claude -p` 의 종료 코드를 보존해 stderr 에 `claude 종료 코드=<N>` 으로 남긴다. outcome 토큰이 있으면 종료 코드와 무관하게 토큰대로 매핑한다. outcome 이 비었거나 판독 불가여서 exit 40 이 될 때만 요약 줄에 비정상 종료(코드 N)·신호 종료·정상 종료(0)인데 outcome 미기록·종료 코드 확인 불가를 구분해 붙인다. exit code 표와 40 의 재시도 정책은 바뀌지 않는다.

**wrapper 가 직접 기록하는 blocked**: 중단조건 8 은 skill 이 아니라 wrapper 가 판정한다. 상한에 도달하면 wrapper 가 후손 프로세스까지 회수하고 outcome 을 `blocked:time-cap` 으로 기록한다. 회수에 실패하면 `blocked:time-cap-unreaped` 를 기록하며, 유예 시간+5초+폴링 오차 안에 반환한다. 상한 전에 `completed` 가 이미 기록됐으면 회수 성공 시 `completed` 를 유지하고, 회수 실패 시 `time-cap-unreaped` 가 우선한다. wrapper 는 `CURRENT_TASK.md`·FR·리뷰 세션 파일을 쓰지 않는다. outcome 둘째 줄 이후에 진단(경과·상한·상한 출처·작업 상태·열린 리뷰 세션·잔여 프로세스)만 남긴다. exit code 표(0/10/20/30/40)는 바뀌지 않는다.
