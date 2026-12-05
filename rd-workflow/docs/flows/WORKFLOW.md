# Workflow

이 문서는 전체 작업 흐름을 한 페이지에 모아 둔 문서입니다.

평소에는 `WORKING_WITH_AI.md`를 먼저 읽고,
위험 등급 판정과 등급별 절차가 헷갈릴 때 이 문서를 읽습니다.

## 위험 등급 (risk tier)

이 판정이 전체 흐름의 핵심 분기입니다. 작업 착수 시 AI 가 아래 신호표로 등급을 판정하고 **시작 보고 블록**(등급 / 근거 신호 / 경로 / 생략 단계 / 필수 단계 / 실행 모드 / push 예정 / 미병합 브랜치 FR 후보) 을 **한 번** 냅니다. **이 괄호 안의 목록이 필드 정본입니다** — 아래 `light` 체크리스트 1항과 `/small-task-implement` 1단계·Final output 을 비롯한 모든 생산자는 목록을 다시 열거하지 않고 이 목록을 그대로 상속하며, 그 자리에서 값이 갈리는 필드(예: `push 예정` 의 경우별 문구)만 덧붙입니다. `실행 모드` 필드는 판정된 모드와 그 출처를 병기하며, 출처 값은 `workflow.json` / `키 부재 기본값` / `파일 부재 기본값` / `세션 지시` / `판정 불가 fallback` 다섯뿐입니다(판정 규칙과 경고 문구는 `AUTONOMY.md`). 생산자와 시점은 등급별로 하나씩입니다 — `light`·`standard` 는 아래 시작 계약 5항을 확인한 **직후**(생산자: `light` 체크리스트 1항 / `/small-task-implement` 1단계 / autopilot 모드 B 는 §3 promote 직전의 시작 계약 확인 직후), `full` 은 시작 계약이 없으므로 **등급 판정 직후**(생산자: 대화 Intake 규칙 또는 autopilot 모드 결정). `full` 의 블록은 FR 등록·지시 대기보다 앞서며, 블록 직전에 **비변경 preflight** `bash rd-workflow/scripts/lifecycle/start_preflight.sh` 를 실행합니다(원격 모드면 fetch 포함) — 출력의 `push 예정` 줄과 `미병합 브랜치 FR 후보` 줄을 블록에 그대로 옮기며, ahead 수를 읽어 `push 예정` 을 `archive.sh 경유(기본 브랜치 미push N개 포함)` 로 적고, fetch 실패·upstream 부재면 `archive.sh 경유(미push 수 판정 실패: 사유)` 로 적습니다(워킹트리·브랜치는 바꾸지 않습니다). 대화 Intake 의 `full` 은 블록 뒤 "다음 단계를 지정해주세요" 로 지시를 기다리므로 사용자가 그 자리에서 ahead 커밋 발행을 막거나 채택할 수 있고, autopilot 모드 A 는 지시 대기가 없으므로 ahead N>0 이면 시작하지 않고 인계합니다(사용자 명시 채택 시 진행·채택 수 병기 — `standard` 와 같은 규칙). `/workflow-router` 는 등급과 근거 신호만 말하고 블록을 내지 않습니다. `light`·`standard` 는 블록 뒤 승인을 기다리지 않고 진행하고 `full` 은 현행 실행 모드 규칙(manual 은 단계별 확인, semi-auto·autopilot 은 `AUTONOMY.md`) 을 따릅니다. 마감 시 **종료 보고 블록**(검증 결과 / review 결과 / 커밋·archive·push 상태 / 남은 조치) 을 냅니다. `push 예정` 은 원격 모드에서 필수 필드입니다 — 마감 push 방식(`light` 는 커밋 직후 push, `standard`·`full` 은 `archive.sh` 경유) 과 그 push 에 함께 올라갈 기본 브랜치 미push 커밋 수를 적고, 로컬 전용 모드는 `없음` 으로 적습니다. 자율 실행 모드의 `light` 마감 push 는 이 필드가 있어야 허용됩니다(`AUTONOMY.md` 중단 조건 6 예외 ②). `미병합 브랜치 FR 후보` 줄은 모든 등급에서 필수이며 경고 성격입니다 — 후보가 있어도 흐름을 막지 않고, 검사 실패는 `검사 실패 — 사유` 로 적고 진행합니다. 사용자가 매 작업 시작마다 이 줄을 보므로 방치 브랜치의 FR 이 사람이 찾지 않아도 드러납니다.

등급 변경은 발생 즉시 한 줄로 표시합니다. **상향은 언제나 가능**합니다. **하향은 사용자와 AI 모두 할 수 있습니다.** AI 가 하향하면 근거를 적습니다. 근거는 하위 등급의 규모 신호(예: `standard` 는 변경 파일 ≤ 3·기존 테스트로 검증 가능)와 되돌리기 어려운 효과가 없다는 확인입니다. 하향의 주체(AI·사용자)와 근거는 감사 기록의 `override·상향 이력` 에 적습니다(`light` 는 tier-log 행의 같은 칸). 바닥은 둘입니다. 되돌리기 어려운 효과가 있으면 어떤 하향으로도 `full` 입니다. 워크플로 인프라 동작 변경은 `standard` 아래로 내리지 않습니다. 사용자는 AI 의 하향을 언제든 되돌릴 수 있습니다.

### 판정 신호표

판정 순서: ① 의미 기반 신호로 **기본 등급**을 정한다 → ② 경로·규모 신호는 **상향에만** 쓴다 — 기본 등급의 규모 한도를 넘으면 **한 단계** 올리고, 기본 등급 판정에서 낮은 등급의 규모 신호는 하향 근거가 아니다(판정 뒤의 하향은 위 하향 규칙) → ③ 인접 두 등급 사이가 모호하면 높은 쪽 → ④ 의미 신호로 기본 등급을 정할 수 없으면 `full`. 파일 수는 정본만 세고 build 산출물(루트 `rd-workflow/` 미러) 과 워크플로 생성 파일(tier-log 행·FR done 처리·task-state) 은 세지 않습니다. 경로는 역할 명칭으로 판정합니다(소비 프로젝트도 `rd-workflow/` 설치 위치가 같습니다).

| 등급 (token) | 의미 기반 신호 (우선) | 경로·규모 신호 (보조) |
|---|---|---|
| 전면 `full` | 되돌리기 어려운 효과 — 발행·삭제·권한·외부 시스템 반영, **기본 브랜치 push 가 자동 발행·배포를 유발하는 저장소의 문서·스토어 메타데이터·정책/법률 문구** / 워크플로 인프라의 **동작** 변경 — `rd-workflow/scripts/**`(hook·lifecycle·review 포함)·`.claude/settings.json`·`claude_skills/**/SKILL.md` 의 절차·`docs/flows/**` 의 규칙 / 제품 코드의 인터페이스·데이터 모델·마이그레이션·기존 동작 변경 / 새 기능 | 여러 모듈이 함께 바뀜, 테스트 전략을 새로 잡아야 함 |
| 표준 `standard` | 제품 코드의 국소 동작 변경(인터페이스 불변) / 테스트 추가·수정 / 워크플로 스크립트의 **비동작** 변경(메시지·주석·오류 문구) / 권한·배포·보안이 아닌 설정값 조정 | 변경 파일 ≤ 3, 기존 테스트로 검증 가능 |
| 경량 `light` | 동작 변경 없음 — 문서·가이드·README 의 문구·오탈자·예문, 코드 주석, 포맷팅, backlog·FR 기록물 정리 | 변경 파일 ≤ 2, 한 파일 안의 국소 수정 |

### 등급 × 단계 절차표

칸 값: **필수** / **생략** (기본) / **선택** (사용자가 요청하면 등급 변동 없이 그 단계만 추가).

| 단계 | `light` | `standard` | `full` |
|---|---|---|---|
| FR 등록·지시 대기 (Intake) | 생략 | 생략 | 필수 |
| fr 브랜치 (`promote.sh`, worktree 기본 생성) | 생략 | 필수 (`--size small`) | 필수 (`--size large`) |
| raw-capture·short-title 3-way | 생략 | 생략 (short-title 은 promote 가 기록) | 필수 |
| REQUEST | 생략 | 필수 — 축약형 | 필수 |
| spec / plan | 생략 | 생략 — 필요하면 REQUEST `Change Description` 안에 한 문단 spec + 한 목록 plan | 필수 (별도 파일) |
| 동작 질문 시제품 (아래 「설계 중 동작 질문 — 일회용 시제품」) | 생략 | 선택 | 선택 |
| spec/plan review (REQUEST 포함) | 생략 | 생략 | 필수 |
| 구현 | 필수 | 필수 | 필수 |
| 검증 (고친 영역) | 필수 | 필수 | 필수 |
| task review (subagent) | 생략 | 생략 | 필수 (`mechanical` 제외) |
| 커밋 전 재분류 | 필수 | 필수 | 필수 |
| final diff review | 생략 | 필수 | 필수 |
| 종결 마커 (`rd review seal`) + `아카이브 보류` 전이 | 생략 | 필수 | 필수 |
| 아카이브 (`archive.sh`) | 생략 | 필수 | 필수 |
| completion report | 생략 | 생략 | `auto_completion_report` 설정 |
| 감사 기록 | `reports/tier-log.md` 한 줄 | REQUEST `## Risk Tier` | REQUEST `## Risk Tier` |

`standard` 의 **축약 REQUEST** 는 `Task Type`·`Execution Path`·`User Goal`·`Change Description`·`Acceptance Criteria`·`Risk Tier`·`Source FR` 만 채우고 나머지는 `-` 로 둡니다. 범위 밖 항목은 `## Constraints` 에 `- 정리 후보: <항목> — <사유>` 줄로 남기고 완료 보고 「정리 후보」 로 넘깁니다. AI 는 FR 로 등록하지 않습니다. `promote.sh --size` 는 `standard = small`, `full = large` 입니다. autopilot 의 모드 A = `full`, 모드 B = `standard` 이고 `light` FR 은 autopilot 에서 `standard` 로 실행합니다.

### 시작 계약 (`light`·`standard` 공통)

**worktree 격리가 기본입니다.** `promote.sh` 는 인자 없이 호출해도 기본 브랜치에 커밋하지 않고 `<main worktree>/.worktrees/<slug>` 에 별도 worktree 를 만들어 그 안에서 fr 브랜치를 체크아웃합니다(main worktree 는 `$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")`). 여러 작업을 동시에 진행할 때는 각자의 worktree 안에서 독립적으로 구현·검증·커밋합니다. `--no-worktree` 로만 기존처럼 현재 체크아웃에서 `git switch` 하며, 이 옵션은 **현재 체크아웃이 기본 브랜치일 때만** 허용되고 동시에 하나만 가능합니다(대상 선택·마감 경로는 아래 절 참조).

1. `CURRENT_TASK.md Status = 대기 중`. 진행 중 작업이 있으면 Intake 의 "등록만" 규칙을 따릅니다.
2. **어떤 switch·checkout 보다 먼저** 현재 브랜치와 워킹트리 clean 여부를 읽습니다. dirty 면 상태를 바꾸지 않은 채 중단하고 알립니다. 유일한 예외는 **이미 기본 브랜치에 있고** 사용자가 **dirty 경로 전부**를 이번 작업 입력으로 채택한다고 명시한 경우이며, 채택 경로를 감사 기록의 변경 파일 필드에 적습니다. 다른 브랜치가 dirty 면 예외 없이 중단합니다. AI 는 기존 변경을 stash·checkout·삭제하지 않습니다.
3. clean 이고 기본 브랜치가 아니면 기본 브랜치로 checkout 한 뒤 clean 을 다시 확인합니다.
4. 원격 모드(`archive.sh` 의 `detect_remote_mode` 와 같은 기준)면 기본 브랜치와 upstream 관계를 확인합니다. `git fetch` 와 판정은 `bash rd-workflow/scripts/lifecycle/start_preflight.sh` 가 한 번에 합니다(1항~3항 뒤, fetch 외 비변경). synchronized → 진행 / ahead 커밋 **전부**가 FR 등록 커밋 형태(단일 부모 + `FUTURE_REQUESTS.md` 행 1개 추가 + `items/` 상세 1개 신규 + 선택적 `raw-captures/` 캡처 1개 신규 — `registration_commit_shape`, 커밋 메시지·작성자 무관)이면 **자동 채택**해 진행하고 `push 예정` 에 `archive.sh 경유(기본 브랜치 미push N개 — 전부 FR 등록 커밋, 자동 채택)` 로 적습니다(그 커밋은 `/fr add` 가 보존한 backlog 기록이며 어차피 `archive.sh` 의 기본 브랜치 push 에 실립니다 — lifecycle 밖 push 를 새로 허용하는 것이 아닙니다) / 그 외 ahead(등록 형태가 아닌 커밋이 하나라도 있음, merge·root 커밋 포함) → 그 커밋이 이번 작업의 것이라는 보장이 없으므로 **AI 는 발행하지 않습니다**: `light` 는 작업을 진행하되 `push 예정` 에 `보류(미push 커밋 N개)` 로 적고 마감 push 를 하지 않은 채 종료 보고에 "미push" 로 인계하며, `standard` 는 `archive.sh` 가 기본 브랜치 전체를 push 하므로 시작하지 않고 인계합니다. 두 경우 모두 사용자가 **ahead 커밋 전부의 발행을 명시 채택**하면(2항 dirty 예외와 같은 방식) 정상 진행하고 채택 사실을 감사 기록 이력 필드에 적습니다 / behind·diverged·upstream 부재·fetch 실패 → 시작하지 않고 사용자에게 인계합니다(AI 는 pull·rebase·reset 을 하지 않습니다). 로컬 전용 모드는 이 항을 건너뜁니다.
5. 시작 시점 `HEAD` 를 baseline 으로 감사 기록에 남깁니다.

### 마감 상태 계약

| 항목 | `light` | `standard` | `full` |
|---|---|---|---|
| 브랜치 | 기본 브랜치 커밋 1회 | fr → `archive.sh` merge | 현행 |
| push | 원격 모드면 커밋 직후 push (`archive.sh` 의 `detect_remote_mode` 와 같은 기준). 시작 계약 4항이 ahead 를 보류로 적었고 사용자 채택이 없으면 push 하지 않음. 실패 시 완료로 보고하지 않고 종료 보고에 "미push". 반자율·autopilot 에서도 허용되는 유일한 lifecycle 밖 push 이며 조건은 `AUTONOMY.md` 중단 조건 6 | `archive.sh` | 현행 |
| tag | 없음 | `archive.sh` | 현행 |
| task-state·CURRENT_TASK·REQUEST·raw-capture | 건드리지 않음 | 현행 small 경로와 같음 | 현행 |
| 기존 FR | 있으면 같은 커밋에서 done (인덱스 삭제 + 상세 status) | archive content commit 에서 done | 현행 |
| 사용자 가시 결과 | 종료 보고 블록 | 종료 보고 + archive 출력 | 현행 |

**`archive.sh` 는 작업 worktree 안에서 호출해도 됩니다.** 발행 대상이 기본 브랜치 worktree(main worktree)가 아니면 그쪽으로 `cd` 해 자기 자신을 재실행하며, 원래 호출한 worktree 는 정리하지 않고 보존하며(skipped-self) 색인에 `state=cleanup-pending` 행을 남깁니다. 이 호출자 worktree·로컬 fr 브랜치·색인 행은 이후 기본 체크아웃에서 실행하는 `rd task list` 가 안전할 때 지연 정리합니다. 다른 세션이 그 worktree 안에 있어 `--task` 발행이 지우지 못한 worktree 도 같습니다. 이때 `archive.sh` 의 정리 잔여는 worktree 와 로컬 브랜치 두 항목만 지연 정리 대상으로 표시하고, 두 항목의 `복구:` 는 같은 `rd task list` 명령입니다. 사람이 `git worktree lock` 으로 잠근 worktree 는 `rd task list` 도 보류하므로 지연 정리 대상으로 세지 않고 지금처럼 수동 확인 항목을 냅니다. `rd task list` 실행은 그 작업을 띄운 호출 세션의 몫이고, 호출 세션이 없으면 사용자의 몫입니다. 작업 tab 의 세션은 마지막 응답에 이 정리를 적지 않고 호출 세션에 넘기는 보고에만 적습니다. 안전 조건은 그 worktree 안에 내 계정 프로세스의 CWD 가 없을 것(점유·조회 불가는 보류), locked·미커밋(untracked 포함) 변경이 없을 것, 현재 브랜치 tip 기준 발행 증거가 유지될 것입니다. 결과는 `정리됨` / `정리 보류`(사유·재시도 안내) / `정리 부분 실패`(사유·복구 명령)로 구분해 출력합니다. 다른 계정(root 포함) 프로세스의 CWD 는 조회 범위 밖입니다. 유효 uid 가 내 계정이 아닌 setuid 프로세스(예: VPN helper, `login`)도 CWD 를 읽지 못해도 조회 불가로 세지 않습니다. 읽힌 CWD 가 그 worktree 안이면 유효 uid 와 관계없이 점유입니다. `--task <slug>` 를 명시하면 어느 위치에서 불러도 그 작업을 대상으로 삼습니다.

**merge 만으로는 발행 완료가 아닙니다.** `archive.sh` 는 merge 이후 tag·기본 브랜치 push·tag push 를 별도 단계로 수행하므로, merge 직후 중단되거나 push 가 실패해도 "merge 됐다"는 사실만으로는 발행이 끝난 게 아닙니다. `rd task list`(및 `--rebuild`)는 아래 세 상태로 구별해 보여줍니다.

| 상태 | 의미 | 목록 표시 | 삭제·정리 권고 |
|---|---|---|---|
| 진행 중 | fr ref 가 기본 브랜치에 merge 되지 않음 | 진행 중 | 하지 않음 |
| **발행 확인 필요** | merge 됐지만 archive tag 가 없거나 원격 반영을 확인할 수 없음 | ⚠ 발행 확인 필요 | **하지 않음** — `archive.sh --task <slug>` 재실행으로 확인·재개를 안내 |
| 정리 잔여 | merge + 이 작업의 발행 commit 을 가리키는 archive tag + (원격 모드면) 그 commit 이 원격 기본 브랜치에 포함됨이 확인됨 | 정리 대기 | 정리 명령 제시. 호출자 worktree·로컬 브랜치는 지연 정리 대상으로 표시하고 기본 체크아웃의 `rd task list` 가 정리 — 실행은 작업을 띄운 호출 세션 몫(호출 세션이 없으면 사용자) |

### 문서 이관 (promote 단계)

`promote.sh` 를 부른 체크아웃(P)에 커밋되지 않은 채 있던 이 작업의 문서는 fr 브랜치로 따라옵니다. 착수 커밋 직후, 세션 기동 전에 별도 커밋(`chore(lifecycle): <slug> 기획 문서 이관 — REQUEST·spec·plan`)으로 싣습니다. final diff review 가 REQUEST·spec·plan 을 볼 수 있게 하려는 단계이며, 사람이 사후에 수동 커밋하지 않아도 됩니다.

**이관 대상은 파일 이름으로 귀속이 확정되는 것뿐입니다.** 날짜·시각 접두는 고정 폭 숫자이고, 부분 일치는 쓰지 않습니다(`foo` 의 문서와 `foo-bar` 의 문서는 서로 섞이지 않습니다).

| 종류 | 위치와 이름 |
|---|---|
| REQUEST | `REQUEST.md` — `## Source FR` 집합이 이 작업의 source-fr 와 같을 때만 |
| spec·change-spec | `rd-workflow-workspace/specs/{base,changes}/YYYY-MM-DD-HHMM-<slug>-{spec,change-spec}.md` |
| plan | `rd-workflow-workspace/plans/YYYY-MM-DD-HHMM-<slug>-plan.md` |
| raw-capture | `rd-workflow-workspace/raw-captures/YYYY-MM-DD-{request,spec,plan}-<slug>.md` |
| spec/plan review 세션 | `rd-workflow-workspace/handoffs/review_pipeline/YYYYMMDD_HHMMSS_HHMM-<slug>-spec-plan-review/` — 다른 작업의 fr 브랜치에서 만든 세션은 시각 뒤에 그 브랜치의 작업 slug 가 붙습니다(`YYYYMMDD_HHMMSS_<그 작업 slug>_HHMM-<slug>-spec-plan-review/`) |

리뷰 세션의 대상에는 `turns/` 를 만들어 바로 첫 턴을 이어 쓸 수 있게 합니다. 세션의 git 대상 파일이 모두 정리되면, git 이 무시하는 리뷰 런타임 기록(`.codex_output.log`·`.review_wait_status` 등)은 커밋하지 않고 대상 세션 폴더로 옮긴 뒤 원본 세션 폴더를 지웁니다. 옮긴 파일은 `원본 정리: 로컬 파일 이동(git 제외, 커밋 안 함)` 줄로 보입니다. 대상에 같은 경로가 이미 있으면 덮어쓰지 않고 원본에 남긴 채 그 사실을 출력합니다.

spec/plan review 세션은 폴더 하나를 한 단위로 옮깁니다. 세션 안에 건너뛰는 파일이 하나라도 있으면(예: staged 파일) 그 세션의 나머지 파일도 건너뛰어 원본에 통째로 남기고 사유를 출력합니다. 원인을 해소한 뒤 같은 promote 명령을 다시 실행하면 세션 전체가 옮겨집니다. 리뷰 턴이 실행 중인 세션(Status `awaiting-reviewer` 또는 상태 잠금 `.state.lock` 있음)도 같은 방식으로 통째로 남깁니다. 턴이 끝난 뒤 다시 실행합니다. 원본을 정리할 때는 세션의 `SESSION.md` 를 맨 뒤에 지웁니다. 정리가 도중에 끊겨도 같은 명령을 다시 실행하면 남은 정리를 이어받습니다.

**P 쪽에서 허용하는 Git 상태**는 untracked 파일과, `REQUEST.md` 한정으로 「working tree 만 수정, index 는 HEAD 와 같음」입니다. 이미 커밋된 파일은 후보가 아닙니다. tracked 수정 spec·plan, staged `REQUEST.md`, 다른 작업의 REQUEST 는 이관하지 않고 원본을 그대로 둔 채 경고합니다. 대상 worktree(T) 쪽에서도 쓸 경로의 index 가 HEAD 와 같을 때만 씁니다. T 에 사용자가 staged 한 내용이 있으면 건너뜁니다. T 의 해당 경로가 디렉터리나 링크처럼 일반 파일이 아니면 부재로 보지 않고 건너뜁니다(안의 사용자 파일을 커밋하지 않기 위함).

- **worktree 모드**: 복사(같은 디렉터리 임시 파일 → 검증 → 이름 변경) → 경로를 한정한 커밋 → 정리 직전에 원본과 방금 만든 커밋의 내용을 바이트 비교 → 같을 때만 P 의 원본을 정리합니다. `REQUEST.md` 는 커밋된 템플릿으로 복원하고 나머지는 삭제합니다. 비교가 다르면 그 파일은 보존하고 경고합니다. 정리하지 않으면 이후 `archive.sh` merge 가 untracked 파일 충돌로 막힐 수 있어서 넣은 단계입니다.
- **`--no-worktree`**: `git switch` 가 파일을 그대로 들고 가므로 복사·정리 없이 같은 후보를 커밋만 합니다. 이관이 실패해 체크아웃이 이 작업의 `fr/<slug>` 에 남아 있어도 같은 `--no-worktree` 명령 재실행을 허용합니다(다른 작업의 체크아웃에서는 기존대로 거부). 체크아웃이 이 작업의 `fr/<slug>` 가 아닌데 `--no-worktree` 로 부르면(다른 worktree 에 작업이 살아 있는 경우 등) 기본 브랜치에 커밋하지 않고, 후보마다 보류 사유와 복구 방법(그 worktree 안에서 옮기거나 `--no-worktree` 없이 재실행)을 출력합니다.
- **후보가 없으면** 커밋하지 않고 `promote: 문서 이관 — 대상 없음` 한 줄만 냅니다.
- **결과 요약**은 건수·대상 브랜치·커밋 해시와 파일별 `이관 완료`·`건너뜀(사유)`·`원본 정리` 결과를 출력합니다.

**실패하면 `exit 4` 로 끝납니다.** 「착수 성공 · 문서 이관 실패」를 별도 문구로 알리고, 세션을 기동하지 않으며 원본을 지우지 않습니다. 복구는 **같은 명령을 다시 실행**하는 것입니다. 이관 단계는 판정과 무관하게 매번 후보를 다시 계산합니다. 복사만 끝난 상태는 재복사 없이 커밋하고, 커밋은 됐지만 원본이 남은 상태는 커밋 없이 정리만 이어받습니다. 살아 있는 작업(`duplicate`)이라도 이관할 후보가 있으면 이어받고, 건너뜀 후보만 있으면 사유를 출력한 뒤 기존처럼 "이미 진행 중" 으로 종료합니다(exit 1).

### 세션 기동

worktree 를 만든 뒤 `promote.sh` 는 **그 worktree 에서 작업할 에이전트 세션을 기동하려 시도**합니다. 여기서 보장하는 것은 두 가지뿐입니다 — worktree 가 준비되고, 그 안에서 세션을 여는 명령이 화면에 제시됩니다. **실제 자동 기동은 터미널 herdr(`HERDR_ENV=1`), herdr app(`HC_TERMINAL_ID`), Orca(`ORCA_AGENT_SESSION_ID` 또는 `ORCA_TERMINAL_HANDLE` 과 `orca` 명령) 중 한 곳 안에서 돌고 있을 때만** 일어나며, 그 밖의 환경에서는 제시된 명령을 사람이 직접 실행합니다. 즉 세 백엔드는 선택적 의존이지 전제가 아닙니다.

**백엔드 판정과 기록.** promote 는 터미널 herdr → herdr app → Orca → 없음(`none`) 순서로 기동 백엔드를 고릅니다. 여러 환경 변수가 함께 있으면 앞 순서의 백엔드를 씁니다. 고른 값은 기동 예약 때 색인의 `launch-backend` 필드(`herdr`|`hc`|`orca`|`none`)에 남습니다. Orca 는 이 필드와 함께 `launch-tab` 에 세션 handle 을 남깁니다(`term_…` 는 터미널, `structured-agent-session-<id>` 는 채팅). 이후 생존 조회·인계 확인·`resolve-launch`·rollback 은 지금 셸의 환경이 아니라 이 기록값의 백엔드로 조회합니다. 값이 없는 옛 행은 `herdr` 로 봅니다.

| 항목 | 터미널 herdr | herdr app | Orca |
|---|---|---|---|
| 기동 방식 | `herdr` 로 tab 을 만들고 그 안에서 에이전트를 시작 | `hc run --bg --outlive-parent` 로 세션을 띄우고 `herdr.space` 라벨로 현재 space 에 tab 생성 | `orca agent launch --worktree path:<wt>` 로 그 worktree 에 채팅 에이전트를 시작(focus 를 옮기지 않음) |
| tab 이름 | 작업 slug | 번호로 생긴 tab 을 기동 직후 작업 slug 로 바꿈 | 이름을 붙이지 않음. 사이드바의 `fr/<slug>` worktree 아래에 나타남 |
| 인계 전달 | 세션이 뜬 뒤 인계 문구를 입력으로 보냄 | 인계 문구를 기동 인자로 넘기고, 첫 턴이 시작됐는지로 처리를 확인 | 인계 문구를 기동 인자(`--prompt`)로 넘기고, 첫 턴이 시작됐는지로 처리를 확인 |
| 생존 조회 | `herdr` 의 agent 상태 | `hc get` 의 상태(`finished` 면 종료) | 채팅은 `orca agent show`, 터미널은 `orca terminal show` 로 그 worktree 에 붙어 있는지 확인 |
| 세션 종료 시 tab | 발행을 마친 작업의 tab 은 pane 하나이고 세션이 입력 대기(`idle`·`done`)이며 입력창이 비어 있으면 기본 체크아웃의 `rd task list` 가 닫음. `/fr do` 마감의 `close.sh` 는 `rd task list --close-tab-only <slug>` 로 그 줄기 tab 만 닫음. 그 밖에는 남음(사람이 닫음) | 저절로 사라짐 | 남음(사람이 닫음). 채팅은 CLI 로 닫을 수 없음 |
| 확인한 OS | macOS | macOS | macOS 에서 확인함(Orca 1.4.271) |

herdr app 에서 띄운 작업 세션은 앱 왼쪽 Agents 패널에 부모 세션의 하위 항목으로 나타납니다. Claude Code 의 Agent 도구 subagent 는 같은 프로세스 안에서 돌므로 이 패널에 나타나지 않습니다. 진행 상황은 Claude Code 하단 표시줄에서 확인합니다.

Orca 에서 띄운 작업 세션은 Orca 사이드바의 `fr/<slug>` 아래 에이전트로 나타납니다. `rd task list` 는 이 에이전트를 닫지 않으므로 직접 닫아 주십시오.

기동은 **현재 workspace 안에 tab 을 새로 만들어** 그 안에 세션을 띄웁니다(화면을 분할하지 않습니다). tab 의 이름은 작업 slug 이고, herdr 의 agents 패널은 행마다 그 tab 이름을 보여주므로 **동시에 여러 작업이 떠 있어도 목록에서 바로 구분됩니다.** 사용자의 focus 는 가져오지 않습니다.

**기동되는 세션의 모델과 effort.** 설정이 없으면 작업 탭은 **현재 세션과 같은 모델과 effort** 로 뜹니다. 별도 설정 없이도 부모를 따라갑니다. 칸마다 높은 것부터 아래 순서로 정합니다.

| 순서 | 모델 | effort |
| --- | --- | --- |
| 1 | `RD_SESSION_MODEL` 환경 변수 | `RD_SESSION_EFFORT` 환경 변수 |
| 2 | `models.json` 의 `session.claude.model` | `models.json` 의 `session.claude.effort` |
| 3 | 현재 세션 상속 | 현재 세션 상속 |
| 4 | 미지정(CLI 기본값) | 미지정(CLI 기본값) |

`default` 는 그 칸에서 값을 넘기지 않는다는 뜻입니다. 아래 순서로 내려가지 않고 상속도 하지 않습니다. 잘못된 값이나 읽지 못한 파일 칸도 상속하지 않고 미지정입니다. 옛 키 `model-strategy.json` 의 `session_model` 은 읽지 않고, 남아 있으면 promote 가 `models.json` 으로 옮기라고 경고합니다.

상속은 `CLAUDE_CODE_SESSION_ID` 로 찾은 transcript 를 읽습니다. 모델은 **실제로 응답한 모델**이라 세션 도중 `/model` 로 바꾼 것도 따라옵니다. effort 는 응답 기록의 최상위 `effort` 값입니다. 상속에 실패하면(식별자·transcript 없음 등) 그 칸은 조용히 미지정으로 떨어져 CLI 기본값으로 뜹니다.

설정 파일 위치는 호출한 체크아웃 기준입니다. `models.json` 은 `RD_MODELS_CONFIG` 가 있으면 그 경로를 씁니다. 상대 경로는 호출 체크아웃 루트 기준입니다. 없으면 호출 체크아웃의 `rd-workflow/config/models.json` 을 씁니다. 수동 기동 안내 명령은 안내를 만드는 시점의 설정으로 다시 계산합니다.

어느 값이 쓰였는지는 promote 출력의 `promote: 다음 기동에 사용할 모델 — <모델> (출처: <출처>) · effort — <effort> (출처: <출처>)` 한 줄로 확인합니다.

기동 직후 세션이 신뢰 확인 같은 다이얼로그를 띄워 `blocked` 로 들어가는 경우가 있습니다 — worktree 는 늘 처음 여는 경로라 드문 일이 아닙니다. 이때 결과는 `unknown` 이고 **tab 은 닫지 않습니다.** 승인은 사람이 합니다. 다만 **승인만으로 작업이 이어지지는 않습니다** — 인계 문구는 승인 뒤에야 전달할 수 있으므로, 그 세션은 승인 직후 지시를 기다리는 상태입니다. 승인한 뒤 `bash rd-workflow/scripts/rd task resolve-launch <slug>` 를 실행하면 세션 생존을 확인해 `launch=ok` 로 확정하고 **그 자리에서 인계 문구를 전달**합니다. 전달에 실패해도 생존 확정은 유효하며, 그때는 인계 문구를 화면에 출력하므로 세션에 직접 붙여 넣으면 됩니다. 시작 요청 뒤 응답이 늦어 시간 초과된 경우(`unknown`)도 같습니다 — tab 을 닫지 않고 같은 명령으로 확인·인계합니다.

**인계 제출을 확인하지 못했을 때 (터미널 herdr).** promote 는 인계 문구를 보낸 뒤 처리 시작을 확인합니다. 확인하지 못하면 문구가 Enter 없이 입력창에 남았을 수 있습니다. 이때 promote 가 세션 화면을 읽습니다. 세션이 idle 이고 입력창에 인계 문구(붙여넣기 표시 `[Pasted text #…]` 또는 첫 줄 `작업(FR): <slug>`)가 남아 있으면 Enter 만 한 번 보냅니다. 문구는 다시 보내지 않습니다. 승인 창이 떠 있거나(blocked) 화면으로 판정할 수 없으면 키를 보내지 않습니다. 그래도 확인하지 못하면 결과는 `unknown` 이고, 안내대로 `bash rd-workflow/scripts/rd task resolve-launch <slug>` 를 실행합니다. 호출 세션(AI)도 이 명령으로 복구할 수 있습니다. 사유(오류 코드, 마지막 상태, 복구 결과)는 색인 행의 `launch-reason` 과 promote 출력의 `promote: 기동 사유 — …` 줄에 남고, resolve-launch 가 먼저 보여 줍니다. 인계 전달 상태는 색인 행의 `launch-handoff`(`unsent`·`uncertain`·`sent`)에 남습니다. resolve-launch 는 인계를 보내지 않았음이 기록된 경우(`unsent` — 신뢰 확인 승인 뒤 등)에만 문구를 보냅니다. 그 밖에는 남은 문구에 Enter 를 보내거나, 세션이 이미 작업 중이거나 화면 기록에 제출 흔적이 있으면 그대로 둡니다. 어느 것도 확인하지 못하면 그 탭 화면을 확인하라고 사람에게 넘깁니다.

**호출 세션의 거취 (launch 상태별).** 아래 표는 `session_launch_status_hint()` 가 내는
문구와 정확히 같다 — 코드와 문서가 어긋나면 grep 으로 바로 드러난다. **`unknown` 을
`failed`·`none` 과 같은 줄로 합치지 않는다** — `unknown` 은 자식 세션이 살아 있을 수
있어 호출 세션도 아직 이어받으면 안 된다.

| `launch` | 호출 세션의 거취 |
|---|---|
| `ok` | 이 세션은 여기서 멈춘다 — 이후 단계는 기동된 작업 세션이 진행한다 |
| `unknown` | 호출 세션도 이어받지 않는다 — `resolve-launch` 로 확정한 뒤에만 갈린다(살아 있으면 멈춤 / `failed` 확정이면 이어서 진행) |
| `failed` | 자식 세션이 없다 — 호출 세션이 이어서 진행하거나 안내된 명령으로 세션을 연다. 손으로 띄웠다면 띄운 뒤 `rd task resolve-launch <slug>` 로 기록한다 |
| `none` | 자식 세션이 없다 — 호출 세션이 이어서 진행하거나 안내된 명령으로 세션을 연다 |

**이어서 진행할 때는 대상 worktree 로 먼저 이동합니다.** `promote.sh` 는 `--no-worktree`
를 쓰지 않는 한 별도 worktree 를 만들 뿐 호출 세션의 작업 디렉터리를 바꾸지 않습니다 —
`failed`·`none`(또는 `resolve-launch` 의 `dead` 확정)으로 같은 세션이 이어서 진행하는
경우, promote 출력의 `worktree <path>` 로 `cd` 한 뒤에 이후 단계를 진행해야 원래
디렉터리의 파일을 건드리지 않습니다.

**깊이 1 제한.** 기동된 자식 세션은 또 다른 세션을 기동하지 않습니다(`RD_CHILD_SESSION=1` 이 상속됩니다). 자식 세션에서 `promote.sh` 를 부르면 worktree 는 정상적으로 만들어지고 기동만 건너뛰며, 수동 기동 명령이 나옵니다.

무인(headless) 경로도 같은 제한을 받습니다. `autopilot_headless.sh` 가 스스로 `RD_CHILD_SESSION=1` 을 export 하므로, 그 아래의 `promote.sh` 는 herdr 환경에서도 탭을 띄우지 않고 `none` 을 반환합니다. 호출자가 변수를 붙이지 않아도 됩니다. 무인 세션은 위 「이어서 진행할 때는 대상 worktree 로 먼저 이동합니다」 규칙을 그대로 따릅니다.

기동 결과는 색인의 `launch` 필드에 네 값 중 하나로 남고 `rd task list` 가 그대로 보여줍니다.

| `launch` | 의미 | 사용자가 할 일 |
|---|---|---|
| `ok` | 세션이 붙었음이 확인됨 | 없음 |
| `failed` | 기동을 시도했고 실패가 확정됨 | 제시된 수동 기동 명령 실행 |
| `none` | 기동을 시도하지 않음(자동 기동 미지원 환경, 자식 세션 등) | 제시된 수동 기동 명령 실행 |
| `unknown` | 시도했으나 성공·실패를 판정하지 못함(승인 대기·응답 지연·시간 초과 등) | `rd task resolve-launch <slug>` — 생존 확인 후 `ok`/`failed` 로 확정하고, 살아 있으면 인계까지 전달. 기동한 백엔드로 조회할 수 없으면 아래 「기동한 백엔드로 조회할 수 없을 때」 |

**`unknown` 은 `none` 이 아닙니다.** 세션이 실제로 떠 있는데도 없는 것으로 다루면 같은 worktree 에 두 번째 세션을 띄우게 되므로, 자동 재기동을 하지 않고 사람이 확인합니다.

기동이 진행 중인 동안 색인의 `launch` 는 `launching` 으로 예약됩니다. 이 상태에서는 그 작업의 `rollback`·`archive` 가 거부됩니다(기동 중인 세션의 worktree 를 지우지 않기 위해서입니다). `unknown` 도 같은 이유로 거부되므로, **`launching` 과 `unknown` 은 모두 `bash rd-workflow/scripts/rd task resolve-launch <slug>` 로 해소합니다** — 세션이 살아 있으면 `ok`, 찾을 수 없으면 `failed` 로 확정하고, 판정이 서지 않으면 아무것도 바꾸지 않습니다. `launching` 은 예약을 만든 프로세스가 아직 살아 있으면 해소하지 않습니다(`unknown` 은 예약이 없을 수 있으므로 곧바로 생존 확인으로 갑니다).

#### 기동한 백엔드로 조회할 수 없을 때

지금 셸에서 기동한 백엔드를 쓸 수 없으면(예: herdr app 이나 Orca 에서 띄운 작업을 터미널 herdr 나 일반 셸에서 조회, herdr 미설치) 생존 조회가 언제나 "판정 불가" 로 돌아옵니다. `resolve-launch` 는 이때 그 작업을 어느 환경에서 기동했는지 함께 알려 줍니다. 그래도 작업을 끝낼 수 있도록 `resolve-launch` 는 두 갈래로 갈립니다.

- **자동 기동을 시도한 기록이 없는 작업** — 기동 예약(`launch-token`)이 없는 행입니다. 구버전 작업을 색인으로 흡수할 때 `launch=unknown` 으로 적히는 경우가 여기 해당합니다. 띄운 세션이 애초에 없으므로 사람 확인 없이 `launch=none` 으로 확정하고, 그 자리에서 `rollback`·`archive` 차단이 풀립니다.
- **기동을 시도했는데 결과를 모르는 작업** — 조용히 확정하지 않습니다. 살아 있는 세션을 없다고 적으면 같은 worktree 에 두 번째 세션을 띄우게 되기 때문입니다. 세션이 없거나 이미 끝났음을 **직접 확인한 뒤** `bash rd-workflow/scripts/rd task resolve-launch <slug> --assume-ended` 로 `failed` 확정합니다.

### 대상 선택 규칙

여러 작업이 동시에 진행 중일 때 `rd task` 명령(`set-status`·`archive`·`rollback` 등)이 어떤 작업을 대상으로 삼는지는 **호출 위치**가 정합니다(단일 판정 함수 `task_resolve_target`, `rd-workflow/scripts/_task_common.sh`).

| 호출 | 대상 판정 |
|---|---|
| 대상 지정 없이, 현재 체크아웃이 그 작업의 worktree 안 | 그 작업 (인자 불요) |
| 대상 지정 없이, 기본 체크아웃이고 그 task-state 가 fr 브랜치 없는 진행 중 작업(`fr-branch=null`) | 그 작업 (색인의 진행 중 작업 수와 무관) |
| 대상 지정 없이 기본 체크아웃에서 발행(`archive`), 그 작업의 발행이 정리 커밋 뒤 멈춘 상태(HEAD 또는 작업 이름 복구 커밋 아래가 fr 브랜치 없는 작업의 정리 커밋) | 그 작업 재시도 (색인 수·색인 파일과 무관) |
| 대상 지정 없이, 그 밖의 위치 | 진행 중 작업이 있으면 **자동으로 고르지 않고 중단** + 목록과 `--task` 지정 방법 안내 (상태 변경·조회·발행·취소 모두) |
| `--task <slug>` 명시 | 어느 위치에서 불러도 그 작업. 현재 체크아웃의 작업과 다르면 **경고 한 줄 후 진행**. 기본 체크아웃 작업은 이름으로 고르지 않습니다 |
| `archive.sh --fr-branch <브랜치>` (`--task` 없음) | 그 브랜치 (대상 판정을 하지 않음) |

### `--no-worktree` 작업의 마감 경로

`--no-worktree` 로 시작한 작업은 기본 브랜치 체크아웃을 그대로 점유하므로, 별도 worktree 로 옮기지 않고 마감합니다.

1. 작업 기록을 그 체크아웃 위에서 커밋합니다.
2. `git switch <기본 브랜치>` 로 되돌립니다.
3. `bash rd-workflow/scripts/lifecycle/archive.sh --task <slug>` 로 마감합니다 — `--task` 로 대상을 명시해야 하며, 되돌린 체크아웃에는 이제 그 작업의 파일이 없으므로 경로가 아니라 fr 브랜치 tip 에 커밋된 상태를 읽습니다.

마감이 아니라 **취소**할 때도 기본 worktree 를 지우지 않습니다. `bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task <slug>` 는 대상이 기본 worktree 이면 worktree 제거 대신 **체크아웃을 기본 브랜치로 되돌린 뒤** fr 브랜치와 색인 행만 정리합니다(되돌릴 수 없으면 — 예: 커밋되지 않은 변경 — 아무것도 바꾸지 않고 멈춥니다).

### 취소(rollback)가 보존하는 것과 `--force`

`rollback` 은 worktree 와 브랜치를 지우는 파괴적 명령이므로, 지우기 전에 두 가지를 확인하고 **하나라도 걸리면 아무것도 바꾸지 않고 멈춥니다.**

| 확인 | 걸렸을 때 |
|---|---|
| 그 작업에 기동된 에이전트 세션이 살아 있는가(`launch=ok` 이고 생존 확인이 `dead` 가 아님) | 세션을 먼저 끝내라고 안내하고 중단. 실행 중인 세션이 만든 변경을 지우지 않기 위해서입니다 |
| 대상 worktree 에 커밋되지 않은 변경이 있는가 | 변경 목록(앞 10건)을 보여 주고 중단. 커밋·stash 방법을 함께 안내합니다 |

`launching`·`unknown` 은 기존대로 `resolve-launch` 로 해소한 뒤 다시 시도합니다.

취소를 정말 진행하려면 **`--force`** 를 붙입니다 — "살아 있을 수 있는 세션과 미커밋 작업물을 알고도 버린다" 는 뜻이며, 버리는 내용을 경고로 출력한 뒤 진행합니다. 무엇을 잃게 되는지 미리 보려면 `--dry-run` 이 같은 요약(세션 상태 + 미커밋 변경)을 출력합니다.

### 커밋 전 재분류와 상향

- **시점**: `light` 는 유일한 커밋 직전, `standard`·`full` 은 final diff review 세션 생성 직전.
- **대상**: baseline 이후의 실제 변경 집합 = `git status --porcelain`(staged·unstaged·untracked) + `git diff --name-only <baseline>..HEAD`. 워크플로 생성 파일은 제외.
- **팀 저장소 반영 확인**: `light` 는 `bash rd-workflow/scripts/rd pr light-check [<base-ref>]` 를 실행하고 결과 줄을 시작 보고·tier-log 에 옮깁니다. 종료 코드 3(`standard 로 상향`)이면 상향합니다 — `light` 는 기본 브랜치에 바로 커밋하므로 PR 단계를 넣을 자리가 없기 때문입니다(`team_publish.light` 가 `pr`, 대상 submodule 의 반영 방식이 `pr`·`push`). 반영 방식 `manual` 인 submodule 만 바꿨다면 `light` 입니다. `team_publish.light` 가 `merge` 이면 `light` 를 유지하고 팀 저장소 반영은 사용자 몫입니다.
- **판정**: 변경 집합에 현재 등급의 신호를 벗어나는 항목이 있으면 상향하고, 상향된 등급의 필수 단계 중 생략한 것을 그 시점부터 수행합니다. 하향했으면 그 하향 근거에 적은 신호는 상향 사유로 다시 세지 않습니다. 하향 뒤 새로 생긴 신호는 종전대로 상향 사유입니다. 되돌리기 어려운 효과가 새로 보이면 `full` 로 올립니다.
  - `light → standard`: `promote.sh --size small --source-fr <FR|->` (dirty 변경은 `git switch` 로 새 fr 브랜치에 실림) → 축약 REQUEST 작성(`## Risk Tier` 의 baseline HEAD 는 tier-log 행과 같은 값, 이력에 상향 사유) → 변경 + REQUEST 를 **같은 커밋** → final diff review → `archive.sh`. tier-log 에는 이 시점에 확정 행 1개를 append 합니다(최종 등급 `standard`, 이력 `light → standard`) — 같은 커밋에 포함하며 canonical token 밖의 값은 쓰지 않습니다.
  - `standard → full`: 별도 spec/plan 파일 작성 → spec/plan review → final diff review. 브랜치 유지.
- **사후 발견** (`light` 커밋이 이미 기본 브랜치에 있음): `bash rd-workflow/scripts/prepare_review_pipeline.sh diff "git diff <오분류 커밋>^..HEAD"` 로 세션 1개를 만들고 iteration commit 규칙으로 진행합니다. Finding 이 있으면 `이의 없음` 까지 새 작업 착수·발행을 차단하고 force-push 는 금지합니다. revert 는 리뷰가 권고할 때 사용자가 결정합니다. Finding 이 없으면 tier-log 에 사후 리뷰 결과 한 줄을 추가합니다.

### 감사 기록

단일 스키마 `baseline HEAD | 최초 등급 | 최종 등급 | 근거 신호 | override·상향 이력 | 변경 파일 요약`. 기록 시점: `standard`·`full` 은 활성 REQUEST 를 만들 때 `최종 등급` 에 **현재 등급**을 즉시 적고(`-`·빈 값으로 두지 않음 — `full` 은 spec/plan review 부터, `standard` 는 final diff review 에서 이 값을 읽습니다) 재분류 직후 확인·갱신합니다. `light` 는 재분류 직후 tier-log 에 확정 행을 **1회 append** 합니다(시작 시점에는 쓰지 않음 — light 커밋 전 상태는 Git 에 남지 않아 2회 쓰기가 이력을 더하지 않고, 중단되면 `-` 행만 남습니다). 표 값의 `|` 는 `\|` 로, 개행은 공백으로 바꾸고, 변경 파일 요약은 `파일 수 + 대표 경로 ≤ 3` 로 적습니다.

- `light`: `rd-workflow-workspace/reports/tier-log.md` 에 `| 날짜 | baseline HEAD | 최초 등급 | 최종 등급 | 근거 신호 | override·상향 이력 | 변경 파일 요약 |` 한 행을 append 하고 같은 커밋에 포함합니다. 커밋 메시지에는 넣지 않습니다.
- `standard`·`full`: `REQUEST.md ## Risk Tier` 의 항목에 적고 아카이브와 함께 보존합니다. `- 최종 등급: <token>` 줄은 `prepare_review_pipeline.sh` 가 읽는 기계 판독 줄이므로 형식을 지킵니다(`standard` 면 Codex 리뷰 effort 가 `models.json` 의 `review.codex.small_task_effort` 를 따릅니다).

### light 등급 체크리스트

1. 시작 계약 5항 확인 → 그 직후 시작 보고 블록 1회. 필드는 위 위험 등급 절의 정본 목록을 그대로 상속하고(`실행 모드` 포함), `light` 는 여기에 `baseline HEAD` 만 덧붙입니다 — 블록에만 남기고 파일에는 아직 쓰지 않습니다. `light` 에서 값이 갈리는 필드는 `push 예정` 뿐입니다: 원격 모드면 synchronized 는 "커밋 직후 push", ahead 가 전부 FR 등록 커밋이면 `start_preflight.sh` 의 자동 채택 문구 그대로, 그 외 ahead 는 "보류(미push 커밋 N개)", 사용자가 채택을 명시했으면 "커밋 직후 push(ahead N개 채택)" 로 적고, 로컬 전용 모드는 `없음` 으로 적습니다.
2. 구현 → 고친 영역 검증.
3. 커밋 전 재분류 — `bash rd-workflow/scripts/rd pr light-check` 를 실행하고 결과 줄(`standard 로 상향 — …` / `light 유지 — …` / `반영 대상 없음`)을 시작 보고·종료 보고와 tier-log 근거 신호에 옮깁니다. 종료 코드 3 이면 상향이므로 아래 상향 절차로 갑니다. → tier-log 에 확정 행 1개 append(최종 등급 `light`, 변경 파일 요약). 상향이면 위 절차로(행은 `standard` / `light → standard` 로 append).
4. 기존 FR 이 있으면 done 처리(인덱스 행 삭제 + 상세 `status: done`).
5. 커밋 1회(한국어 한 줄 요약) → 원격 모드면 push(`push 예정` 이 보류였고 채택이 없으면 push 하지 않고 "미push" 로 보고). push 가 성공했고 FR 상세의 `github-issue` 가 `-` 가 아니면 `issue_queue.sh close-fr <상세> --commit-url "$(issue_queue.sh commit-url <sha>)"` 를 부릅니다. 실패해도 마감은 유지하고 종료 보고에 적습니다. → 종료 보고 블록.

### 설계 중 동작 질문 — 일회용 시제품

`full` 의 설계 문답·spec 작성 중, 또는 `standard` 의 축약 REQUEST 작성 뒤 구현 전에, 실제로 실행해 봐야 답이 나오는 질문을 만나면 일회용 시제품으로 확인합니다. 시제품 코드는 결정을 기록한 뒤 버립니다.

1. **동작 질문 판정 기준**: 정적 목업이나 말로는 답이 갈리고, 실행해 봐야 고를 수 있는 질문입니다. 예는 드래그·스크롤 연동의 손맛, 애니메이션 타이밍, 실제 데이터 양·지연에서의 흐름입니다. 화면 배치·색상처럼 정적으로 보이는 질문은 정적 목업(화면 그림·HTML 시안)으로 충분하므로 대상이 아닙니다.
2. **판정 주체**: 모델이 "시제품으로 확인할 질문" 을 한 문장으로 제안하고, 사용자가 승인하면 만듭니다. 사용자가 먼저 요청해도 만듭니다. `standard` 는 축약 REQUEST 를 쓴 뒤 구현에 들어가기 전에 판정합니다.
3. **전제 조건**: `rd-workflow/claude_skills/tpl/status.md` 3b 의 판정 블록이 `run=작성됨` 을 낼 때만 만듭니다. `미작성`·`절 없음` 이면 제안하지 않고 "앱 실행 방법이 `PROJECT_CONTEXT.md` 의 `## Run` 절에 없어 시제품 경로를 쓸 수 없습니다" 를 알립니다.
4. **만드는 곳과 기준 커밋**: fr 브랜치가 아닌 `proto/<slug>` 브랜치의 별도 worktree 에 만듭니다. 기준 커밋은 현재 작업 worktree 의 HEAD(fr 브랜치)입니다. 시제품이 실제 구현과 같은 코드 위에서 돌게 하기 위해서입니다. 작업 worktree 에서 `git worktree add -b proto/<slug> <경로> HEAD` 를 실행합니다. 경로는 기본 체크아웃의 `.worktrees/proto-<slug>` 입니다. 만든 뒤 기준 커밋(`git rev-parse --short HEAD`)과 경로를 사용자에게 알립니다.
5. **확인**: 사용자가 `## Run` 절의 명령으로 시제품을 띄워 직접 확인합니다. 테스트와 리뷰는 하지 않습니다.
6. **결정 기록 위치**: 결과는 "시제품으로 확인한 결정" 소제목 아래에 질문·확인한 사실·결정을 적습니다. 코드는 옮기지 않습니다. `full` 은 spec 의 결정 절에, `standard` 는 축약 REQUEST 의 `Change Description` 에 적습니다.
7. **정리**: 결정을 기록한 뒤 아래 순서로 버립니다. 시제품 worktree 에는 커밋하지 않은 수정·새 파일이 남는 것이 정상이므로 `--force` 가 필요합니다.
   1. 사용자에게 "시제품 `<경로>`(브랜치 `proto/<slug>`)의 코드를 버립니다" 를 알리고 승인을 받습니다. 코드를 지우는 비가역 행동이기 때문입니다.
   2. 시제품으로 띄운 프로세스(개발 서버 등)를 끝냅니다.
   3. 원래 작업 worktree 로 돌아가 `git worktree list --porcelain` 에서 그 경로의 브랜치가 `refs/heads/proto/<slug>` 인지 확인합니다. 다르면 멈추고 보고합니다.
   4. `git worktree remove --force <경로>` 를 실행하고, 성공했을 때만 `git branch -D proto/<slug>` 를 실행합니다.
   5. 어느 하나가 실패하면 남은 경로·브랜치와 실패 출력을 사용자에게 알리고, 다시 실행할 명령(4 의 두 명령)을 적습니다. 원래 단계로의 복귀는 막지 않습니다.
   - 시제품 코드를 남기고 싶다는 요청은 새 작업 요청으로 다룹니다(Intake 규칙).
8. **복귀**: `full` 은 spec 작성으로, `standard` 는 구현으로 돌아갑니다. 등급은 바뀌지 않습니다.
9. **design-review 와의 차이** (full 배포본만 — `rd-workflow/extensions/design-review` 가 있을 때): 시제품 경로는 spec 확정 전에 동작을 확인합니다. design-review 는 spec/plan review 뒤에 확정된 디자인 레퍼런스를 점검합니다. 시제품으로 확인한 결정은 design-review 의 레퍼런스로 쓸 수 있습니다.

## 입력 소스

작업을 시작할 때 입력이 어디서 오는지에 따라 진입점이 달라집니다.

### 자유 텍스트 요구사항 (기본)

사용자가 직접 요구사항을 말하면 위험 등급을 판정합니다(Intake 규칙). 시작 보고 블록은 위 위험 등급 절의 생산자·시점(`full` 은 판정 직후, `light`·`standard` 는 시작 계약 확인 직후) 을 따릅니다:
1. `light`·`standard` → FR 등록 없이 그 등급의 절차로 즉시 진행합니다. `light` 의 범위는 현재 요청과 시작 보고 블록이 권위입니다.
2. `full` → FR 에 자동 등록하고 사용자가 다음 단계를 지정하면 해당 skill 로 진행합니다.

`full` 등급의 자유 텍스트 진행 순서:
`/planning-design-intake` → REQUEST.md 생성 → `/request-to-reviewed-plan` (spec/plan)

`/request-to-reviewed-plan` 은 이미 작성된 REQUEST.md 를 입력으로 한다.
새 자유 텍스트 `full` 작업에서 RTRP 를 직접 호출하지 않는다 — `/planning-design-intake` 를 먼저 호출한다.

### /fr add 직접 호출

등록만 수행, 실행하지 않음 (기존과 동일).

### 기획서 (외부 문서)

기획서 텍스트가 있으면:
1. FR에 자동 등록 (기획서 기반 새 기능은 `full` 이므로 Intake 규칙상 FR 등록 후 지시 대기)
2. `/planning-design-intake` → REQUEST.md 생성 → `/request-to-reviewed-plan`
(v1: 기획서 텍스트 필수. 디자인 URL/스크린샷은 선택 — 있으면 Design Reference Memo로 수집)

### 갭 체크 (선택)

spec 작성 직후, spec/plan review 전에 → `/gap-check`
Design Reference가 있으면 추천. 없어도 에러/엣지 케이스 점검 가능.

## 기본 분기

### `light`

`구현 → 검증 → 커밋 전 재분류 → 기본 브랜치 커밋 1회 (+ tier-log 행)` — 위 "light 등급 체크리스트".

### `standard`

`promote.sh --size small → 축약 REQUEST → 구현 → 검증 → 커밋 전 재분류 → final diff review → seal → 아카이브 보류 → 기록 커밋 → REQUEST 아카이브(archive.sh)`

submodule 반영 방식이 `pr` 인 overlay 작업은 기록 커밋 뒤 `rd pr open → PR 검토 중 → rd pr check --apply` 가 발행 앞에 들어갑니다(아래 「`PR 검토 중` — 팀 저장소 반영」).

### `full`

`FR 등록 → REQUEST 정리 → spec/change spec → plan → spec/plan review(REQUEST 포함) → 구현 → 검증 → final diff review → seal → 아카이브 보류 → 기록 커밋 → (반영 방식 pr 인 submodule 이 있으면 `rd pr open → PR 검토 중 → rd pr check --apply → 아카이브 보류`) → REQUEST 아카이브`

FR 승격은 `bash rd-workflow/scripts/lifecycle/promote.sh --short-title <slug> --size large|small` (`full` = large, `standard` = small). rollback 은 `promote_rollback.sh`.

autopilot 에서는 이 분기가 모드 A(`full`)/모드 B(`standard`) 로 나타나며 등급 판정이 모드를 정합니다. 상세는 `rd-workflow/claude_skills/autopilot/SKILL.md` "실행 모드".

## REQUEST 아카이브

작업이 완료되면 현재 `REQUEST.md`를 `rd-workflow-workspace/backlog/request-archive/`에 보관합니다.

- 파일명: `YYYY-MM-DD-HHMM-${SHORT_TITLE}.md` (`SHORT_TITLE` 은 `CURRENT_TASK.md ## Short Title` 에서 read — canonical regex 검증된 값)
- 새 REQUEST로 덮어쓰기 전에 먼저 아카이브합니다
- 아카이브 후 `REQUEST.md`는 빈 템플릿으로 되돌립니다
- `full`·`standard`(fr 브랜치 작업): fr branch에서 archive content commit 후 발행한다.
  - 발행은 작업 worktree 에서 부른다(`rd publish run` 또는 `archive.sh`). archive 가 기본 체크아웃에서 merge + tag + push 를 하고 작업 worktree 는 남긴다.
  - 세션은 자기 worktree 를 직접 지우지 않는다. 세션이 끝난 뒤 기본 체크아웃의 `rd task list` 가 worktree 와 branch 를 정리한다. 그 실행은 작업을 띄운 호출 세션의 몫이며, 작업 tab 의 세션은 마지막 응답에 이 정리를 적지 않는다.
  - 기본 체크아웃에서 다른 작업을 `--task` 로 발행해도, 그 작업의 세션이 worktree 안에 있으면 archive 가 지우지 않고 정리 대기로 남긴다.
  - `workflow.json` 의 `archive_publish` 가 `pr` 이면 archive 는 기본 브랜치를 바꾸지 않고 fr 브랜치를 push 해 PR 을 올리는 데서 멈춘다. 팀이 GitHub 에서 merge 한 뒤 `rd pr check --apply` 로 태그를 달고 마감한다. 순서와 명령은 「직접 설치 PR 발행 — `archive_publish: pr`」 절을 따른다.

### `아카이브 보류` — 리뷰 종결과 발행 사이

`아카이브 보류` 는 canonical Status 10종 중 하나이며, 의미는 「**리뷰 종결·발행 대기**」로 **완료가 아닙니다.** 전이는 `diff review 대기 → 아카이브 보류 → 완료` 이고, 리뷰 후 변경이 필요해지면 `아카이브 보류 → 구현 중` 으로 되돌아갑니다(그러면 마커의 트리 해시가 어긋나 재리뷰·재seal 없이는 발행할 수 없습니다). 외부 검증을 기다리며 작업물을 커밋해야 할 때는 `아카이브 보류 → 검증 중` 으로 전이합니다.

**외부 검증 대기 절차**: `아카이브 보류` → `검증 중` → 작업물 커밋 → 검증 후 `검증 중` → `diff review 대기` → (보호 트리가 바뀌었으면 재seal) → `아카이브 보류` → 발행. 이미 작성돼 워킹트리에 있던 파일을 그대로 커밋하면 seal 의 보호 트리 해시는 바뀌지 않고, 보호 트리 내용을 바꾸면 재seal 이 필요합니다. `archive.sh` 는 발행 대상 커밋(fr tip, no-fr 은 HEAD)의 task-state Status 가 `아카이브 보류` 가 아니면 merge·push 전에 거부하므로 `검증 중` 같은 대기 상태에서는 발행되지 않습니다. 사람이 이 검사만 건너뛰려면 `--allow-status-mismatch "<사유>"` 를 주며 사유는 `review-skip-audit.log` 에 기록됩니다. 이 플래그는 `--force-skip-review-check` 와 독립이라 서로를 우회하지 않습니다. no-fr 은 metadata cleanup 뒤 push 가 실패하면 HEAD 의 Status 가 `대기 중` 이 되어, 재실행에 두 플래그가 모두 필요합니다(거부 안내가 이 경우를 알려 줍니다). 발행 시 락을 `rd task list` 의 지연 정리가 잡고 있으면 `archive.sh` 는 상한(`RD_ARCHIVE_LOCK_WAIT_MAX`, 기본 60초) 안에서 기다리고, 정리는 발행 대기 표지를 보면 남은 행을 양보합니다. 리뷰 세션 종결 뒤 커밋 게이트는 Status `구현 중`·`검증 중` 의 커밋을 허용하고 그 밖의 Status 는 종전대로 막습니다.

**정상 경로의 순서가 계약입니다 — 리뷰 종결 → seal → 상태 전이 → 기록 커밋 → 발행.**

| # | 행위 | 게이트 판정 |
|---|---|---|
| 1 | final diff review 가 `이의 없음` 으로 종결 | — |
| 2 | `bash rd-workflow/scripts/rd review seal <세션>` — 종결 마커 생성 (워킹트리) | — |
| 3 | `bash rd-workflow/scripts/rd task set-status "아카이브 보류"` | — |
| 4 | 마커 + archive content commit (REQUEST 아카이브·FR done·completion report) | 보류 상태이고 변경이 전부 워크플로 기록 경로 안이면 **통과** |
| 5 | `bash rd-workflow/scripts/rd publish request` → 아래 종료 코드별 행동(발행은 `archive.sh`) | 마커 strict 검증 통과 시 발행 |

5번의 종료 코드별 행동입니다(승인 주체의 정본은 `AUTONOMY.md` 「종결 마커(seal)와 발행 승인」).

| 명령 | 종료 코드 | 다음 행동 |
|---|---|---|
| `rd publish request` | 0 | `rd publish wait` 를 백그라운드로 실행해 허가를 기다립니다 |
| `rd publish request` | 10 | 사용자 승인 뒤 `bash rd-workflow/scripts/lifecycle/archive.sh`(우회는 사유와 함께) |
| `rd publish request`·`wait` | 11 | 사용자 승인 뒤 `rd publish approve <slug>` → `rd publish run`(저장된 우회는 큐가 넘김) |
| `rd publish request`·`wait` | 12 | 묻지 않고 `bash rd-workflow/scripts/lifecycle/archive.sh --auto-publish`, 마친 뒤 결과 보고 |
| `rd publish wait` | 0 | 출력의 상태를 봅니다. 「허가됨」 이면 `rd publish run`, 「사용자 승인 대상」 이면 사용자 승인 뒤 `rd publish approve <slug>` → `rd publish run`, 그 밖(취소·실패 등)은 출력된 사유를 사용자에게 알립니다 |
| `rd publish wait` | 5 | 감시 없음 경고를 사용자에게 알리고 `rd publish wait` 를 다시 백그라운드로 |
| `rd publish wait` | 4 | 대기 시간 초과를 사용자에게 알립니다 |

`archive.sh --auto-publish` 는 발행 락 안에서 묻지 않고 발행할 자격을 다시 보고, 자격이 없으면 아무것도 바꾸지 않고 「자동 발행 자격이 없습니다」 로 멈춥니다. 그때는 사유를 보이고 사용자 승인을 받은 뒤 옵션 없이 다시 실행합니다.

- 마커와 상태 전이가 **커밋 앞에** 오는 것이 핵심입니다. 게이트는 워킹트리의 task-state 를 읽으므로 상태 전이가 커밋 없이 즉시 반영되고, 순서를 뒤집어 「기록 커밋 후 보류 전이」로 적으면 보류 상태에서만 통과하는 커밋을 보류 전에 하려는 **진입 불가 순환**이 됩니다.
- 4번 커밋 이후에야 마커가 발행 게이트의 판정 대상 commit 에 들어갑니다 — 워킹트리에만 있는 seal 로는 발행하지 못합니다 (판정 대상 commit 의 정의는 `FILE_BASED_REVIEW_PIPELINE.md`).
- 현재 상태에서 무엇을 해야 하는지는 `bash rd-workflow/scripts/rd task status` 가 안내합니다 (seal 이 커밋되었으면 `발행`, 워킹트리에만 있으면 `커밋하세요`, 없거나 무효면 사유별 복구 안내).
- 4번 커밋에서 게이트가 보는 대상은 index 만이 아니라 **index ∪ 워킹트리(추적 파일)** 입니다. `git commit -a`·`git commit <경로>` 도 같은 제한을 받으며, 보류 상태에서 기록 경로 밖의 파일이 수정되어 있기만 해도 막힙니다 — 코드 변경이 필요해진 것이므로 `rd task set-status "구현 중"` 으로 되돌린 뒤 재리뷰합니다.
- 5번에서 `archive.sh` 는 fr 브랜치가 없는(no-fr) 운용일 때 **발행 대상 commit 을 확정한 뒤 tag 를 만들기 전에** 마커가 승인한 보호 트리 해시와 한 번 더 대조합니다. precheck 이후 HEAD 가 전진해 미검토 코드가 발행되는 창을 닫기 위함이며, 어긋나면 되돌리거나 재리뷰(`prepare_review_pipeline.sh diff` → `rd review seal`) 후 다시 실행하라고 안내하고 중단합니다. fr 모드는 merge 이후 구간을 보는 기존 두 검사가 같은 창을 이미 닫습니다.

### `PR 검토 중` — 팀 저장소 반영

overlay 의 최상위 submodule 에서 코드를 바꾼 작업은 마감 때 팀 저장소에 반영합니다. 이 흐름의 정본은 이 절입니다. 다른 문서는 이 절로 링크합니다.

**반영 방식**: `rd-workflow/config/workflow.json` 의 `team_publish` 가 submodule 마다 정합니다(키: `mode`·`base`·`branch_prefix`·`light`·`submodules.<경로>`, 예시는 `workflow.json.example`).

| `mode` | 동작 |
|---|---|
| `pr` (기본) | 팀 브랜치를 push 하고 PR 을 만듭니다. merge 뒤에 overlay 를 발행합니다 |
| `push` | 대상 브랜치에 fast-forward push 합니다. 사용자 승인 뒤 `--approve-push` 로만 실행합니다 |
| `manual` | 반영하지 않습니다. 팀 저장소 반영은 사용자 몫이며 archive 게이트도 이 submodule 을 보지 않습니다. 작업 worktree 의 submodule 에만 있는 작업 커밋은 발행이 기본 체크아웃 submodule 로 옮기고, 팀 원격에 없는 커밋이면 브랜치 `rd-archive/<작업 이름>` 으로 남깁니다 |

**순서**: `리뷰 종결 → seal → 아카이브 보류 → 기록 커밋 → rd pr open → PR 검토 중 → (팀의 merge) → rd pr check --apply → 아카이브 보류 → 발행`

| # | 행위 | 설명 |
|---|---|---|
| 1 | `bash rd-workflow/scripts/rd pr open [--dry-run] [--approved] [--approve-push]` | `아카이브 보류` 에서 실행합니다. 반영 대상 표를 보이고, `pr` 대상마다 팀 브랜치를 push 해 PR 을 만들거나 갱신합니다. PR 이 하나 이상이면 Status 를 `PR 검토 중` 으로 옮기고 PR 기록을 커밋합니다. `--dry-run` 은 표와 PR 제목·본문 첫 줄만 보이고 원격을 바꾸지 않습니다 |
| 2 | `bash rd-workflow/scripts/rd pr check [--task <slug>]` | PR 상태(merge 됨·수정 요청·닫힘·검토 중)와 다음 행동을 보입니다. 조회만 합니다 |
| 3 | `bash rd-workflow/scripts/rd pr check --apply` | 모든 `pr` 대상이 merge 되었을 때 submodule 포인터를 팀 브랜치의 merge 된 커밋으로 옮기고 Status 를 `아카이브 보류` 로 되돌립니다. 포인터 커밋과 Status 커밋을 이 명령이 직접 만들므로 사용자가 커밋하지 않아도 되고, 중간에 실패하면 같은 명령을 다시 실행해 이어 갑니다. 실패 뒤 되돌릴 때 실행 도중 생긴 submodule 안쪽 편집과 새 커밋은 지우거나 옮기지 않고, 남은 상태와 직접 되돌릴 명령을 알립니다. seal 은 유지되므로 재리뷰하지 않습니다 |
| 4 | `rd publish request` 또는 `archive.sh` | 기존 발행 절차입니다 |

- **판정 기준**: `rd pr open` 과 archive 게이트는 둘 다 fr 브랜치에 커밋된 `rd-workflow/config/workflow.json` 과 반영 대상 기준점(seal 마커의 `review-base`, 없으면 SESSION 의 `review-base-oid`, 그다음 fr merge-base, 마지막으로 task-state 의 `base-commit`)과 리뷰한 끝(seal 마커의 `review-head`)으로 대상·반영 방식을 판정합니다. 작업 폴더의 설정이 커밋과 다르면 `rd pr open` 은 커밋한 뒤 다시 실행하라고 하고 멈춥니다. main 을 병합한 뒤에도 리뷰한 범위의 submodule 만 대상입니다. 기준점을 정할 수 없으면 `rd pr open`·`--apply`·archive 게이트는 판정하지 않고 멈추고, `rd pr check`·`rd task list` 는 「대상 판정 실패」 행에 원인과 복구 명령을 보입니다.
- **seal 과 설정**: `workflow.json` 은 seal 이 보호하는 트리에 들어 있고, `아카이브 보류`·`PR 검토 중` 에서는 커밋 게이트가 기록 경로 밖의 커밋을 막습니다. 그래서 seal 뒤에 반영 방식을 바꾸는 방법은 셋입니다. 이번 작업만 반영하지 않으려면 `archive.sh` 에 `--allow-unpublished-submodule "<사유>"` 를 붙입니다. 다음 작업부터 바꾸려면 기본 브랜치에서 `team_publish.mode` 를 `manual` 로 바꿔 커밋합니다. 이번 fr 브랜치에서 바꾸려면 `rd task set-status "구현 중"` → 설정 커밋 → final diff review 재종결 → `rd review seal` 순서로 합니다.
- **승인**: `pr` 반영의 승인 주체는 `publish_approval` 입니다(`AUTONOMY.md` 「종결 마커(seal)와 발행 승인」). 사용자 승인이 필요한 조건이면 `rd pr open` 은 대상 표만 보이고 종료 코드 10 으로 멈추며, 사용자 승인 뒤 `--approved` 를 붙여 다시 실행합니다. `publish_approval: auto` 이면(원격 기본 브랜치 설정으로 판정) 호출 세션이 없어도 묻지 않습니다. `push` 대상은 `publish_approval` 과 무관하게 `--approve-push` 없이는 대상 표만 보이고 종료 코드 10 으로 멈춥니다.
- **수정 요청·닫힘**: `rd pr check` 는 안내만 하고 Status 를 바꾸지 않습니다. 수정 요청이면 `rd task set-status "구현 중"` → 수정·검증 → final diff review 를 같은 세션에서 이어 종결 → `rd review seal` → `아카이브 보류` → `rd pr open` 을 다시 실행합니다(같은 브랜치에 push 하고 열린 PR 의 본문을 갱신하며 새 PR 은 만들지 않습니다). 열린 PR 의 대상 브랜치가 설정과 다르면 `rd pr open` 은 원격을 바꾸지 않고 멈추며, 이어 가는 두 가지를 알립니다. 가) PR 의 대상을 설정에 맞추는 `gh pr edit <URL> --base <설정 base>` 뒤 `rd pr open` 재실행. 나) 실제 대상 브랜치가 맞다면 `workflow.json` 의 `team_publish.base`(또는 `submodules.<경로>.base`)를 그 브랜치로 바꿈(seal 뒤 설정 변경은 아래 「seal 과 설정」 항목). 닫힌 PR 이 있으면 새 PR 을 만들지 않는 정책은 그대로입니다.
- **닫힘**: PR 이 merge 없이 닫히면 `rd pr check` 가 선택지를 안내하며 Status 는 바뀌지 않습니다. 작업을 폐기하려면 `/fr status <slug> dropped` 뒤, fr 작업은 기본 체크아웃에서 `promote_rollback.sh --task <slug>`, 기본 체크아웃 작업(fr 브랜치 없음)은 기본 체크아웃에서 이 작업의 변경을 정리하고 `rd task set-status "대기 중"` 입니다(`promote_rollback.sh` 는 fr 브랜치가 아니면 멈춥니다 — `rd pr check` 의 선택지 1) 이 작업 종류에 맞는 명령을 보입니다). 다시 올리려면 `gh pr reopen <URL>`, 연결된 Issue 의 선점을 풀려면 `gh issue edit <Issue URL> --remove-assignee @me` 입니다.
- **`--apply` 가 멈추는 경우**: merge 된 PR 에 리뷰 뒤 더해진 커밋이 있거나 merge 결과가 리뷰한 변경과 다르면(충돌 해소·merge 중 수정·squash 중 변경) 포인터를 옮기지 않고 원인을 알립니다. `rd task set-status "구현 중"` → 포인터를 merge 된 커밋으로 옮김 → final diff review 재종결 → `rd review seal` → `아카이브 보류` → 발행 순으로 다시 리뷰합니다.
- **archive 게이트**: 반영 방식 `pr`·`push` 인 submodule 의 새 포인터가 팀 대상 브랜치의 조상(또는 같음)이어야 `archive.sh` 가 발행합니다. 아니면 어느 submodule 인지와 다음 행동을 알리고 거부합니다. 우회는 `--allow-unpublished-submodule <사유>` 이고 audit 에 `[team-publish]` 가 남습니다. 게이트는 fr 발행과 no-fr 발행(fr 브랜치 없이 기본 브랜치에서 바로 발행) 모두에 적용합니다. no-fr 은 기본 체크아웃의 submodule 로 판정합니다. 대상 경로를 판정할 수 없으면(탭·개행이 든 gitlink 경로, 기준점 오류) 원인과 함께 거부하고 `--allow-unpublished-submodule "<사유>"` 로만 넘어갑니다. 게이트는 fr 작업이면 작업 worktree, no-fr 작업이면 기본 체크아웃의 submodule 로 판정하므로 그 submodule 이 초기화돼 있어야 합니다.
- **no-fr 작업**: fr 브랜치 없이 기본 브랜치에서 하는 작업도 `rd pr open` → 팀 merge → `rd pr check --apply` → 발행 흐름을 씁니다. 기본 브랜치를 체크아웃한 곳에서 실행하고, `archive_publish` 가 `pr` 이면 기록을 바꾸기 전에 거부합니다. 반영 대상 기준점은 SESSION 의 `review-base-oid`(seal 마커가 있으면 그 `review-base`)이고, 없으면 task-state 의 `base-commit` 입니다.
- **기록과 목록**: PR 기록 `rd-workflow-workspace/.lifecycle/team-prs.tsv` 는 rd 명령만 쓰고 archive 가 지웁니다. `rd task list` 는 `PR 검토 중` 작업마다 submodule 별 PR 상태와 다음 행동 줄을 보입니다.
- **종료 코드**: 성공 0, 실패 1, 사용법·판정 불가 2, `light-check` 상향 3, 사용자 승인 필요 10.
- **Status 규칙**: `PR 검토 중` 은 `완료` 가 아니고 진행 중 작업입니다. 전이는 `아카이브 보류 → PR 검토 중 → 아카이브 보류`(merge 확인 뒤)와 `PR 검토 중 → 구현 중`(수정 요청 반영)이며, 이 상태에서는 기록 경로 밖의 커밋을 막습니다. 발행 요청(`rd publish request`)은 `아카이브 보류` 만 받으므로 `PR 검토 중` 에서는 거부됩니다.
- **첫 실행 안내**: `team_publish` 설정이 없으면 한 번 알립니다 — `이번부터 마감 때 팀 저장소에 PR 을 올립니다(기본 반영 방식 pr). 이전 방식은 rd-workflow/config/workflow.json 의 team_publish.mode 를 manual 로 설정하십시오.`

### 직접 설치 PR 발행 — `archive_publish: pr`

rd 를 팀 저장소에 직접 설치한 팀은 기본 브랜치를 보호하거나 PR 검토를 merge 조건으로 둡니다. 이 팀은 `archive_publish` 를 `pr` 로 두면 archive 발행이 기본 브랜치 push 대신 PR 생성으로 바뀝니다. overlay submodule 의 `team_publish`(위 「`PR 검토 중` — 팀 저장소 반영」)와 별개 설정입니다.

**설정**: `rd-workflow/config/workflow.json` 최상위 키 `archive_publish` 입니다(예시는 `workflow.json.example`).

| 값 | 동작 |
|---|---|
| `push` (기본, 키 없음 포함) | 지금까지의 발행입니다. 기본 브랜치에 merge + tag + push 합니다 |
| `pr` | fr 브랜치를 push 해 PR 을 올리고 멈춥니다. 기본 브랜치는 바꾸지 않습니다 |

- 값은 fr 브랜치 끝 커밋에 커밋된 `workflow.json` 에서 읽습니다. 작업 폴더의 설정이 아닙니다.
- 허용 값 밖이거나 JSON 을 읽을 수 없으면 아무것도 바꾸지 않고 종료 코드 1 로 멈춥니다. `push` 로 흡수하지 않습니다.
- seal 뒤에는 설정을 바꿀 수 없습니다(`workflow.json` 이 보호 트리에 들어 있음). 이번 작업에 적용하려면 `pr` 을 커밋한 뒤 final diff review 와 seal 을 거쳐야 합니다. 다음 작업부터 적용하려면 기본 브랜치에서 바꿔 커밋합니다.

**순서**: `리뷰 종결 → seal → 아카이브 보류 → 기록 커밋 → rd publish request → PR → (팀의 merge) → rd pr check --apply → rd task list 정리`

`archive.sh`(발행 큐 포함)가 `pr` 방식에서 하는 일은 아래와 같습니다. 기존 게이트(Status·seal·기록 커밋 검사)는 `push` 방식과 같습니다.

1. 작업 worktree 의 fr 브랜치 끝에 작업 상태 되돌리기 커밋(`chore(lifecycle): archive <slug> metadata 정리`)을 만듭니다.
2. fr 브랜치를 force 없이 origin 에 push 합니다.
3. PR 을 만들거나, 열린 PR 이 있으면 제목·본문을 갱신합니다. PR 본문은 final diff review 의 `## PR 본문` 절입니다.
4. 기본 브랜치와 기본 worktree 를 바꾸지 않습니다. force push 와 태그를 하지 않습니다. 작업 worktree 와 로컬·원격 fr 브랜치를 지우지 않습니다.

발행 큐(`rd publish run`)는 PR 을 올리면 그 요청을 끝난 것으로 기록하고 `PR 발행 완료: <slug> — merge 뒤 … rd pr check --task <slug> --apply` 한 줄을 냅니다. 태그가 없어도 실패가 아닙니다. 마감은 merge 뒤 `rd pr check --apply` 가 합니다.

발행이 중간에 끊겼으면 같은 발행 요청(`rd publish request`)을 다시 하면 됩니다. `archive.sh` 는 되돌리기 커밋을 push 가 성공한 뒤에만 fr 브랜치에 올리므로, push 전에 끊기면 작업은 `아카이브 보류` 그대로 남고 처음부터 다시 발행합니다. push 뒤에 끊겼으면 원격의 되돌리기 커밋이나 자동 병합 커밋으로 이어 가 PR 만 만듭니다. 이때는 충돌을 다시 판정하지 않습니다. 이어 간 head 가 기본 브랜치와 충돌하면 PR 을 올린 뒤 경고하고 `rd pr check --task <slug>` 를 안내합니다. 자동 병합 커밋으로 fr 브랜치를 옮기다 무시 파일과 겹쳐 멈추면, 안내된 파일을 작업 worktree 밖으로 옮긴 뒤 같은 발행 요청을 다시 합니다. 발행 큐도 이 재개 상태를 알아보고, 로컬 기본 브랜치와 충돌해도 요청을 막지 않습니다. 마감한 작업이나 PR 단계만 남은 작업을 다시 발행하면 `archive.sh` 는 아무것도 바꾸지 않고 다음 행동(`rd task list` 정리 또는 `rd pr open --task <slug>`)을 알립니다. 원격을 조회하지 못하면 판정하지 않고 연결을 확인한 뒤 다시 실행하라고 알립니다.

발행 승인(`publish_approval`)은 이 PR 생성까지 걸립니다. rd 는 기본 브랜치를 직접 merge 하지 않습니다. merge 는 팀이 GitHub 에서 합니다.

**사전 거부**: 아래 경우는 어떤 커밋·태그·push 보다 먼저 사유와 다음 행동을 알리고 종료 코드 1 로 멈춥니다. `--dry-run` 도 같은 검사를 합니다.

| 조건 | 다음 행동 |
|---|---|
| no-fr 작업(fr 브랜치 없이 기본 브랜치에서 하는 작업) | 기본 브랜치의 변경을 fr 작업으로 옮기려면 `promote.sh` 로 작업을 시작합니다 |
| 원격 없음 또는 `--no-remote` | `origin` 을 설정하거나 `archive_publish` 를 `push` 로 둡니다 |
| `gh` 없음 | GitHub CLI 를 설치하고 `gh auth login` 뒤 다시 실행합니다 |
| 기본 브랜치를 정할 수 없음 | `workflow.json` 의 `default_branch` 를 설정합니다 |

`--dry-run` 은 검사 뒤 `would open PR: branch=<fr> base=<기본 브랜치>` 한 줄만 냅니다.

**명령**

| 명령 | 하는 일 |
|---|---|
| `bash rd-workflow/scripts/rd pr open [--task <slug>]` | PR 단계만 다시 합니다(PR 생성 실패 재시도). 커밋·push 는 하지 않습니다. 처음 PR 을 올리는 일은 `rd publish request` 로 합니다(이 명령은 종료 코드 2) |
| `bash rd-workflow/scripts/rd pr check [--task <slug>]` | PR 상태(검토 중·수정 요청·충돌·닫힘·merge 됨)와 다음 행동을 보입니다. 조회만 합니다 |
| `bash rd-workflow/scripts/rd pr check [--task <slug>] --apply` | merge 를 확인하고 merge 커밋에 태그를 달아 마감합니다. 승인 없이 실행합니다 |
| `bash rd-workflow/scripts/rd pr reopen [--task <slug>]` | 수정 요청·충돌을 반영하려고 작업을 `구현 중` 으로 되돌립니다 |
| `bash rd-workflow/scripts/rd pr sync [--task <slug>]` | 기록 파일만 충돌한 PR 에 기본 브랜치를 병합하고 push 해 PR 을 갱신합니다. 재리뷰는 없습니다. 그 밖의 충돌은 아래 「수정 요청·충돌」 순서로 풉니다 |

`--task` 를 생략하면 현재 브랜치 `fr/<slug>` 의 작업이 대상입니다. overlay 작업은 `rd pr open`·`check` 가 지금처럼 `team_publish` 경로로 갑니다. `rd pr reopen` 은 직접 설치 작업 전용입니다(overlay 작업에서는 종료 코드 2 와 `rd task set-status "구현 중"` 안내).

**merge 확인 — `rd pr check --apply`**: merge 방식(merge commit·squash·rebase)은 제한하지 않습니다. 아래 네 조건이 모두 참일 때만 태그를 답니다. 하나라도 거짓이면 태그 없이 어느 조건인지와 다음 행동을 알리고 종료 코드 1 로 멈춥니다.

1. gh 가 PR 상태를 `MERGED` 로 알립니다.
2. PR 의 merge 대상이 기본 브랜치이고, PR 저장소가 `origin` 의 저장소입니다.
3. merge 시점의 PR head 가 rd 가 push 했거나 `rd pr sync` 가 검증한 커밋과 같습니다. 리뷰 뒤 커밋이 더해졌거나 GitHub 에서 충돌을 풀었으면 다릅니다. 이 경우 더해진 커밋은 새 작업으로 리뷰하고, 이 작업은 태그 없이 남습니다.
4. merge 커밋이 `origin/<기본 브랜치>` 에 들어 있습니다. 아직 없으면 잠시 뒤 다시 실행합니다.

통과하면 `fr/<시각>/<slug>` 주석 태그(주석에 PR URL 과 `pr-head`)를 merge 커밋에 달아 push 하고, 원격 태그를 확인한 뒤 작업을 정리 대기로 넘기고 원격 fr 브랜치를 지웁니다. 원격 fr 브랜치 삭제가 실패하면 경고와 명령만 보입니다(완료에는 영향 없음). 마지막 줄은 `마감됨 — 작업 worktree·로컬 브랜치는 기본 체크아웃의 rd task list 가 정리합니다` 입니다. 다만 PR 이 옛 head 로 merge 된 뒤 `rd pr sync` 가 로컬 fr 을 옮겼으면 로컬 fr 끝이 merge 된 head 와 달라 `rd task list` 가 정리하지 않습니다. 이때 마감 출력(과 archive 재실행)은 그 사실과 함께 로컬에만 있는 커밋 확인, 커밋하지 않은 파일·무시 파일 확인(`git status --short --ignored --untracked-files=all` — `status.showUntrackedFiles` 설정과 상관없이 보입니다), fr 이 체크아웃된 곳(작업 worktree·기본 체크아웃·없음)에 맞는 정리 명령을 순서대로 보입니다. 기본 체크아웃의 정리 명령은 `switch --no-overwrite-ignore` 라 무시 파일을 덮지 않고 멈춥니다. `worktree remove` 는 무시 파일을 확인 없이 지우므로 확인을 먼저 합니다. 태그 push·확인이 실패하면 같은 명령을 다시 실행합니다(로컬 태그를 재사용합니다). 이 명령은 기본 체크아웃의 로컬 기본 브랜치를 갱신하지 않으므로, 필요하면 그 체크아웃에서 `git pull --ff-only` 를 실행합니다.

**`PR 검토 중` 표시**: 이 방식의 PR 대기는 task-state Status 가 아니라 작업 색인의 표시입니다. PR head 의 task-state 는 merge 뒤 기본 브랜치의 task-state 가 되므로 `대기 중` 이어야 하기 때문입니다.
- `rd task list`: PR 대기 행의 단계 칸이 `PR 검토 중` 이고, 아래 줄에 gh 로 조회한 PR 상태와 다음 행동이 나옵니다. 열림은 `→ PR 검토 중: <URL>`, 수정 요청은 `→ 수정 요청: … rd pr reopen --task <slug>`, 충돌은 `→ 충돌: … rd pr check --task <slug> 로 복구 순서 확인`, merge 됨은 `→ merge 됨: … rd pr check --task <slug> --apply`, 닫힘은 `→ 닫힘: … rd pr check --task <slug> 로 선택지 확인` 입니다. 조회가 실패하면 `→ PR 상태 조회 실패 — rd pr check --task <slug>` 가 나옵니다. PR 주소가 기록되지 않았으면 `→ PR 주소가 기록되지 않았습니다 — rd pr open --task <slug>` 가 나옵니다.
- `rd task status`: 현재 브랜치가 PR 대기 중인 `fr/<slug>` 이면 Status 줄(`대기 중`) 뒤 stderr 에 `PR 검토 중(직접 설치 PR) — <URL 또는 PR 주소 미기록>. 확인: bash rd-workflow/scripts/rd pr check` 안내가 나옵니다. stdout 한 줄은 바뀌지 않습니다.
- PR 대기 판정은 로컬 ref 만 봅니다. 수정 재개로 fr 브랜치 끝이 전진하거나 push 실패로 PR head 기록이 지워지면 PR 대기가 아닙니다. 그때는 실제 단계를 보이고 `→ 연결된 PR: <URL>` 만 덧붙입니다.

**기록 파일만 충돌**: 기록 파일(다섯 경로)은 `CURRENT_TASK.md`, `rd-workflow-workspace/.lifecycle/stage_metrics.tsv`, `rd-workflow-workspace/backlog/FUTURE_REQUESTS.md`, `rd-workflow-workspace/.lifecycle/review-seals/verify-evidence`, `rd-workflow-workspace/.lifecycle/task-state` 입니다. PR 이 GitHub 에서 충돌로 보이고 충돌 파일이 기록 파일뿐이면 `rd pr check` 가 `rd pr sync --task <slug>` 를 안내합니다. `rd pr sync` 는 PR 을 기다리는 작업에서만 돕니다. 작업 worktree 에 미커밋 변경이 없어야 하고, PR 이 merge 됐거나 닫혔으면 병합하지 않고 멈춥니다. 기본 브랜치가 새로 추적하는 경로(또는 그 상·하위 경로)에 작업 worktree 의 무시 파일이 있으면(같은 경로, 그 하위 경로, 그 상위 경로) push 전에 그 파일 목록을 보이고 멈춥니다 — 파일을 작업 worktree 밖으로 옮긴 뒤 다시 실행합니다. push 뒤 작업 worktree 를 옮기는 보존 절차도 `switch --no-overwrite-ignore` 로 무시 파일을 덮지 않습니다. `rd pr sync` 는 기본 브랜치를 병합해 push 하고 PR 을 갱신하며, 재리뷰와 새 seal 을 요구하지 않습니다. 이 PR 은 `rd pr check --apply` 의 조건 3 을 검증된 head 목록으로 확인하므로, `rd pr sync` 가 만든 커밋이 PR head 여도 마감됩니다. 기록 파일 밖에서도 충돌하면 `rd pr sync` 는 아무것도 바꾸지 않고 아래 「수정 요청·충돌」 순서를 안내합니다.

**수정 요청·충돌**: `rd pr check` 는 안내만 합니다. 이어 가는 순서는 아래와 같습니다.
1. `bash rd-workflow/scripts/rd pr reopen --task <slug>` — 작업 상태를 복원하고 `구현 중` 으로 옮겨 커밋합니다(`chore(lifecycle): <slug> PR 수정 재개 — 작업 상태 복원`). PR 은 그대로 둡니다. PR 이 이미 merge 됐으면 거부하고 `--apply` 를 안내합니다(종료 코드 1).
2. 작업 worktree 에서 수정합니다. 충돌이면 `git merge origin/<기본 브랜치>` 로 해소하고 커밋합니다.
3. 재검증 → 새 final diff review 종결 → `rd review seal` → `아카이브 보류` → 기록 커밋.
4. `rd publish request` — 열린 PR 의 본문을 갱신하고 fast-forward 로 push 합니다. 새 PR 을 만들지 않고 force push 도 하지 않습니다.

**처음 발행에서 충돌**: PR 이 아직 없는 첫 발행에서 기본 브랜치와의 충돌을 사전에 감지하면 `archive: PR 발행 실패 — P4 충돌 사전 감지` 로 멈추고 순서를 안내합니다. `rd task set-status "구현 중"` → 작업 worktree 에서 `git merge origin/<기본 브랜치>`·해소·커밋 → 재검증 → 새 final diff review → `rd review seal` → `아카이브 보류` → 기록 커밋 → `rd publish request`. 이때는 `rd pr reopen` 을 쓰지 않습니다(PR 이 없음). 충돌 파일이 기록 파일(다섯 경로)뿐이면 push 전에 `rd pr sync` 와 같은 병합·검증으로 기본 브랜치를 자동 병합하고, 충돌 없는 PR 을 올립니다. 자동 병합을 하지 못하면 병합 없이 PR 을 올리고 사유와 다음 행동을 경고합니다. 사유는 판정 불가, 기록 파일 밖 충돌, 병합 커밋 생성·검증 실패, 서명 검증 설정(`merge.verifySignatures`), 무시 파일 겹침, 색인 기록 실패입니다. 이 규칙은 열린 PR 을 갱신하는 재발행에도 같습니다.

**닫힘**: merge 없이 닫힌 PR 은 완료가 아닙니다. `rd pr check`·`rd task list` 는 정리하지 않고 두 경로를 안내합니다. 새 PR 은 만들지 않습니다(닫힌 PR 이 있는 상태의 발행·`rd pr open` 도 같은 안내로 멈춥니다).
1. 다시 열고 이어 가기: `gh pr reopen <URL>`.
2. 작업 폐기: `/fr status <slug> dropped` → 기본 체크아웃에서 `bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task <slug>` → `git push origin --delete <fr 브랜치>`. 연결된 Issue 의 선점은 `gh issue edit <Issue URL> --remove-assignee @me` 로 풉니다.

**부분 실패**: 발행 중 실패하면 `archive: PR 발행 실패 — <단계>: <원인>` 뒤에 `archive:   재시도: <명령>` 이 나옵니다.

| 실패 지점 | 상태 | 재시도 |
|---|---|---|
| 작업 worktree 확인(미커밋 변경·HEAD 불일치), 원격 fr 브랜치 확인(앞서 있음 — force push 하지 않음), PR 본문 없음 | 바꾼 것 없음 | 원인을 해소한 뒤 `rd publish request` |
| 기존 PR 조회: 이미 merge 된 PR 이 있음 | 바꾼 것 없음 | `bash rd-workflow/scripts/rd pr check --task <slug> --apply` |
| 기존 PR 조회: 열린 PR 의 대상 브랜치가 기본 브랜치가 아님 | 바꾼 것 없음 | `gh pr edit <URL> --base <기본 브랜치>` 뒤 `rd publish request` |
| 기존 PR 조회: PR 이 닫혀 있음 | 바꾼 것 없음 | 위 「닫힘」 선택지를 실행한 뒤 `rd publish request` |
| 되돌리기 커밋 실패 | 작업 worktree 를 이전 상태로 복원 | 원인 해소 뒤 `rd publish request` |
| push 실패 | 되돌리기 커밋을 되돌려 `아카이브 보류` 로 복귀 | 원인 해소 뒤 `rd publish request` |
| PR 생성·갱신 실패 | 커밋·push 는 남음 | `bash rd-workflow/scripts/rd pr open --task <slug>` |
| 태그 push·확인 실패(`--apply`) | 색인 그대로 | 같은 `rd pr check --apply` |

**종료 코드** (`rd pr open`·`check`·`reopen`): 성공 0, 실패 1, 대상 아님·전제 불충족·판정 불가 2. `archive.sh` 의 사전 거부·PR 발행 실패는 1 입니다.

### `구현 대기` — spec/plan review 종결과 구현 착수 사이

`구현 대기` 는 canonical Status 10종 중 하나이며, 의미는 「**spec/plan review 종결·구현 착수 대기**」입니다. 전이는 `spec/plan review 대기 → 구현 대기 → 구현 중` 이고, 리뷰 후 변경이 필요해지면 `구현 대기 → spec/plan 작성 중` 으로 되돌아갑니다. spec/plan review 세션의 최신 Reviewer 턴이 `이의 없음` 을 명시해 종결되면 orchestrator 가 그 자리에서 `구현 대기` 로 전이하고, 구현을 실제로 시작하면 `구현 중` 으로 전이합니다(`아카이브 보류` 와 같은 패턴 — 위 절 참조, 다만 `구현 대기` 자체는 별도 발행 절차를 갖지 않는 단순 중간 상태입니다).

## Raw Capture

각 진입점에서 사용자 원본 입력을 `rd-workflow-workspace/raw-captures/YYYY-MM-DD-HHMM-{stage}-{short-title}.md` 에 가공 없이 기록한다.

### Stage / 진입점

| stage | skill |
|-------|-------|
| fr | `/fr add` |
| request | `planning-design-intake`, `request-to-reviewed-plan` |
| spec | `request-to-reviewed-plan` (spec 작성 직전) |
| plan | `request-to-reviewed-plan` (plan 작성 직전) |

### Short Title 계약

- single source of truth: `CURRENT_TASK.md ## Short Title`
- canonical: `^[a-z0-9]([a-z0-9-]*[a-z0-9])?$` (영문 kebab-case, 영숫자 시작·끝, `-` 단독 / empty / hyphen-only 금지 — `-` 는 reserved sentinel)
- 부여 진입점 (start point — 2 곳): `planning-design-intake` (FR 없는 직접 REQUEST), `promote.sh` (`--short-title` — `/fr take`·`small-task-implement`·autopilot·`/fr do` 가 넘김. `small-task-implement` skill 자체는 read-only). 부여 조건은 진입점별로 다름:
  - **`planning-design-intake`(`--mode intake`) · `request-to-reviewed-plan` FR 승격 진입(`--mode promote`)** — 둘 다 `rd task guard` 의 같은 판정 함수(`task_guard_decide`)를 mode 만 다르게 호출한다. 판정 6순위·`fr-branch` 활성 판정은 `rd-workflow/docs/guides/task-state-guide.md` 「guard 판정」·「fr-branch 활성 판정」 절이 정본이며 여기서 중복 서술하지 않는다. 요지만 적으면:
    - (a) `## Short Title = -` 또는 섹션 부재 → CANDIDATE 기록 (부재 시 섹션 자동 추가)
    - (b) `## Short Title = CANDIDATE` (equal) → read-only continue
    - (c) 그 외 → 순위 3(같은 source FR 로 재진입) 이후를 따른다 — `fr-branch` 활성이면 차단, `## Status = 대기 중` 이면 stale 값으로 보고 rebind, 그 외(완료 포함)·부재/파싱불가는 차단
  - **`/fr add`** 는 Short Title 을 바꾸지 않는다(등록 전용).
- 부여 후 ~ archive 까지 원칙적으로 immutable (변경 금지). 예외: `rd task set-title -` — `## Status == 대기 중` 이고 `fr-branch` 가 비활성일 때만 허용되는 수동 reset(상세는 `task-state-guide.md` 「Short Title reset」)
- 캡처 단계 (`request-to-reviewed-plan` 의 일반 진입) 는 short-title 부재 시 부여 안 함, 캡처 생략 + 경고
- post-plan skill (`implement-reviewed-plan`, `final-diff-review`) 은 read-only
- reset trigger 4 가지: (1) autopilot REQUEST archive, (2) 수동 archive (`request-archive/README.md` 4 단계), (3) `planning-design-intake` overwrite-backup (implicit archive), (4) `rd task set-title -` 수동 reset(위 예외 조건 충족 시). (1)~(3) 은 default `-` 로 복귀, (4) 는 `short-title` 과 `source-fr` 을 함께 `-` 로 복귀

### Archive 통합

archive trigger 3 가지:

- `/fr archive`: `done`/`dropped` FR 의 short-title → `*-fr-{short-title}.md` 를 `raw-captures/archive/` 로 이동
- REQUEST archive (autopilot / 수동): 활성 작업 short-title → `*-{request,spec,plan}-{short-title}.md` 를 `raw-captures/archive/` 로 이동 + `## Short Title` reset
- `planning-design-intake` overwrite-backup = implicit archive: 기존 REQUEST.md 존재 시 자동으로 REQUEST 백업 + 같은 short-title 의 request/spec/plan 캡처 archive + `## Short Title` reset → 새 작업 진행. drift 상태 (REQUEST.md 있는데 `## Short Title` = `-`/부재) 는 캡처 archive skip + 명시적 경고

archive 매칭은 frontmatter exact match (filename prefix collision + body-content collision 모두 차단).

### git 추적

`rd-workflow-workspace/raw-captures/` 는 git 추적 대상이다 (정책 변경 — 이전엔 `.gitignore` 제외). capture 본문은 입력 원문이라 민감정보 (token / API key / password) 포함 가능 — commit 전 검토와 노출 시 secret rotation 은 프로젝트 책임 (`raw-captures/README.md` 보안 경고 참조).

리뷰 턴 파일(`rd-workflow-workspace/handoffs/review_pipeline/<세션>/turns/`)은 git 추적 대상이 아닙니다(`.gitignore`). 리뷰를 돌린 체크아웃에만 남고, archive·`rd task list` 가 작업 worktree 를 지울 때 기본 체크아웃의 같은 경로로 복사합니다. 복사하지 못하면 worktree 를 지우지 않습니다. 세션의 나머지 파일(`SESSION.md`·`reviewer_runs.tsv`·측정 파일)과 리뷰 요약 보고는 커밋합니다. 다른 컴퓨터의 clone 에는 턴 파일이 없으므로 진행 중인 리뷰는 시작한 컴퓨터에서 이어 갑니다. 이전에 추적하던 턴 파일을 빼는 방법은 `MIGRATIONS.md` M020 입니다.

`/fr add` 의 등록 결과(인덱스 행·`items/` 상세·`fr` 캡처)는 `rd task fr-register` 가 호출 브랜치와 무관하게 **기본 브랜치에 커밋**합니다(내용 단위 합성, plumbing + CAS, push 안 함, 실패는 fail-open). fr 브랜치의 워킹트리에도 같은 파일이 남아 iteration commit 에 실리며 archive merge 에서 같은 변경으로 수렴합니다. 상세는 `rd-workflow/scripts/lifecycle/README.md`.

## Lifecycle 자동화

fr branch lifecycle 관련 스크립트 요약:

| 스크립트 | 역할 |
|----------|------|
| `rd-workflow/scripts/lifecycle/promote.sh` | FR 승격 시 fr branch 생성 |
| `rd-workflow/scripts/lifecycle/archive.sh` | 작업 완료 시 merge + tag + push + branch 삭제 일괄 처리 |
| `rd-workflow/scripts/lifecycle/promote_rollback.sh` | fr branch abandon (rollback) |
| `rd-workflow/scripts/lifecycle/slug.sh` | slug 정규화 (`normalize_slug()`) |
| `rd-workflow/scripts/lifecycle/test_lifecycle.sh` | lifecycle 전체 self-test |
| `rd-workflow/scripts/lifecycle/start_preflight.sh` | 작업 시작 계약 진입점 — fetch·ahead 분류(등록 커밋 자동 채택)·미병합 브랜치 backlog 대조를 한 번에 |
| `rd-workflow/scripts/lifecycle/merge_fr_index.sh` | `FUTURE_REQUESTS.md` 행 집합 3-way 병합 (archive 의 인덱스 단독 충돌 해결) |
| `rd-workflow/scripts/fr_backlog_scan.sh` | 미병합 브랜치의 backlog 추가 파일 대조 (단독 실행 가능) |

세부 사용법은 `rd-workflow/scripts/lifecycle/README.md` 참조.

### 관련 `workflow.json` 설정 키

- `fr_do_max_streams`(기본 `4`) — `/fr do` 대화형의 동시 줄기 수 상한. `scripts/fr_do/pick.sh` 가 읽고, 없거나 1 미만·정수가 아니면 `4` 를 씁니다.
- `stale_behind_threshold`(기본 `20`) — `rd task list` 가 작업을 "묵은 작업"(`⚠ N커밋 뒤처짐`)으로 표시하는 기준. 판정은 기본 브랜치 대비 그 fr 브랜치가 뒤처진 커밋 수(`git rev-list --count <fr-branch>..<default-branch>`)입니다. `tasks_list.sh` 가 이 키를 읽고, 없거나 파싱할 수 없으면 `20` 을 씁니다.
- `worktree_root`(기본값 `.worktrees`) — `promote.sh` 가 worktree 를 만드는 기본 위치. 상대 경로는 main worktree 기준이고(`<main worktree>/<worktree_root>/<slug>`), 절대 경로와 `~/...` 도 씁니다. 부모 디렉터리가 없으면 만듭니다(새로 만들 때 안내 한 줄). `--worktree-path` 로 넘긴 명시 경로가 이 키보다 우선하며, 그 경우는 부모가 이미 있어야 합니다. 저장소 밖으로 옮기면 `.gitignore` 의 `.worktrees/` 항목이 더는 의미가 없으므로, 새 위치가 저장소 안이면 그 경로를 직접 무시 목록에 넣어야 합니다.

## 기본 원칙

- skill이 있으면 skill부터 호출합니다
- skill이 없거나 원하는 출력이 안 나오면 `rd-workflow/docs/prompts/`에서 맞는 프롬프트를 꺼냅니다
- `full` 등급은 reviewed spec / plan 파일을 만든 뒤에만 구현합니다
- 범위를 벗어난 아이디어는 `rd-workflow-workspace/backlog/FUTURE_REQUESTS.md`에 적습니다
- plan 은 실행 시간(self_test 그룹 소요 등)을 통과 판정 기준으로 쓰지 않고 기록만 합니다. 같은 트리·같은 조건에서도 회차 간 분산이 24~34% 라 구현 전후 1회씩 잰 값의 비교는 사실이 아니라 측정 순서를 반영합니다(2026-09-10 실측, `rd-workflow-workspace/reports/mktemp-guard-timing.md`). 가드·검사 추가의 오버헤드는 「단가 × 지점 수 × 실행 횟수」 산술 상한으로 논증합니다.

## 권장 skill 순서

- 다음 단계를 고르기 어렵다면 `workflow-router`
- 기획서 텍스트가 있으면 `planning-design-intake`
- 자유 텍스트 `full` 작업 시작은 `planning-design-intake` → REQUEST.md 생성 → `request-to-reviewed-plan`
- REQUEST.md 가 이미 있으면 `request-to-reviewed-plan` (spec/plan 작성 + review)
- spec 갭 점검은 `gap-check`
- `standard` 등급 구현은 `small-task-implement`, `light` 는 위 체크리스트(skill 없음)
- reviewed plan 구현은 `implement-reviewed-plan`
- 마무리는 `final-diff-review`

## 프로젝트 초기 설정

1. `PROJECT_CONTEXT.md`를 만듭니다
2. `rd-workflow/scripts/{build,test,lint,typecheck}.sh`를 프로젝트 명령으로 채웁니다
3. 빈칸이나 불명확한 제약이 남아 있으면 `PROJECT_CONTEXT` review를 돌립니다

초기 설정 절차는 `rd-workflow/docs/guides/setup_with_claude.md`에 있습니다.

## Review Pipeline

- review는 기본적으로 `prepare_review_pipeline.sh`로 세션을 만들고 `run_review_turn.sh`로 턴을 이어갑니다
- 사용자는 보통 검토 시작만 말하고, 세션 파일 작성과 턴 전환은 AI가 처리합니다
- 세부 규칙은 `rd-workflow/docs/flows/FILE_BASED_REVIEW_PIPELINE.md`에 적혀 있습니다

### diff review base 판정

final diff review 의 base 는 고정되어 있지 않습니다. `bash rd-workflow/scripts/prepare_review_pipeline.sh diff [--base <ref>] [diff-target]` 가 아래 우선순위로 판정합니다.

| 순위 | 입력 | base |
|---|---|---|
| 1 | `--base <ref>` | `<ref>^{commit}` |
| 2 | task-state `fr-branch` | `merge-base <기본 브랜치> <fr-branch tip>` — `fr-branch` 는 **merge-base 계산의 입력이지 base 자체가 아닙니다** |
| 3 | task-state `base-commit` | 저장된 OID 그대로 |
| 4 | 없음 | **세션을 만들지 않고 중단 (exit 1)** |

- **판정 실패는 중단입니다.** 빈 diff 나 엉뚱한 base 를 리뷰 대상으로 남기지 않기 위함이며, 다음도 모두 세션 미생성 + exit 1 입니다 — `--base` ref 가 없거나 커밋이 아님 / merge-base 계산 실패(얕은 clone 등) / `fr-branch` 가 stale·삭제됨 / 현재 HEAD 가 `fr-branch` 계보에 없음 / base 가 HEAD 의 조상이 아님(입력이 서로 모순) / base 와 HEAD 가 같은 커밋(리뷰할 변경 없음).
- **base 와 head 는 둘 다 full commit OID 로 resolve 되어 기록됩니다** — `Review Target` 은 `git diff <base OID>..<head OID>` 이고, `SESSION.md ## Branch Context` 의 `review-base-oid`·`review-head-oid` 가 기계 판독 권위입니다. `main` 같은 이동 ref 를 문자열로 남기면 세션 생성과 실제 리뷰 사이에 기준이 바뀝니다.
- **fr 브랜치를 쓰지 않는 운용**(기본 브랜치에서 바로 작업) 은 2번이 성립하지 않으므로 `bash rd-workflow/scripts/rd task set-base <ref>` 로 `base-commit` 을 1회 설정합니다. 입력이 ref 여도 저장 시점에 OID 로 resolve 되며, 커밋으로 해석되지 않으면 기록하지 않습니다.
- FR 승격을 거치는 경로는 이 값을 자동으로 기록하므로 별도 설정이 필요 없습니다 (승격 직전 HEAD).
- 기존 위치 인자 `diff-target` 은 그대로 지원합니다. `--base` 와 **동시에 줄 수 없고**, `git diff <base>..<head>` / `git diff <base>...<head>` 형태로 파싱되면 양끝을 OID 로 resolve 해 같은 검증을 적용합니다. 파싱되지 않는 임의 표현(서브모듈을 겨냥한 `git -C sub diff ...` 등) 은 세션은 만들되 두 OID 를 기록하지 않으므로, 그 세션은 봉인 시 `rd review seal --legacy-unverified` 가 필요합니다.

## Prompt 사용 위치

- 보정: `rd-workflow/docs/prompts/recovery/`
- 수동 복구: `rd-workflow/docs/prompts/manual/`
- 리뷰 기준: `rd-workflow/docs/prompts/review/`
