# Workflow

이 문서는 위험 등급 판정과 등급별 절차, 기본 분기의 정본입니다. 주제별 절차는 아래 상황 색인이 가리키는 문서에 있습니다.

평소에는 `WORKING_WITH_AI.md`를 먼저 읽고,
위험 등급 판정과 등급별 절차가 헷갈릴 때 이 문서를 읽습니다.

## 상황 색인

지금 상황에 맞는 절만 찾아 읽습니다. 다른 문서가 `WORKFLOW.md` 의 절 이름으로 가리키던 절 가운데 옮긴 것은 아래 「읽을 곳」 칸의 절 이름 그대로 새 문서에 있습니다.

| 상황 | 읽을 곳 |
|---|---|
| 작업을 시작한다 — 등급 판정과 시작 보고 블록 | 「위험 등급 (risk tier)」·「판정 신호표」·「등급 × 단계 절차표」 |
| `light`·`standard` 를 시작하기 전 확인할 것과 마감 상태 | 「시작 계약 (`light`·`standard` 공통)」·「마감 상태 계약」 |
| `light` 로 판정했다 — 새 탭에서 시작하기, light 줄기 세션의 순서 | [`LIGHT.md`](LIGHT.md) 「light 등급 체크리스트」·「light 줄기 체크리스트」 |
| `standard` 를 `rd light start --tier standard` 로 하라는 지정을 받았다 (비교 중) | [`LIGHT.md`](LIGHT.md) 「standard 줄기 체크리스트 (비교 중)」 |
| 커밋 직전 재분류·상향, 이미 기본 브랜치에 반영한 `light` 의 사후 발견 | 「커밋 전 재분류와 상향」 |
| tier-log 와 `REQUEST.md ## Risk Tier` 기록 | 「감사 기록」 |
| 실행해 봐야 답이 나오는 설계 질문 | 「설계 중 동작 질문 — 일회용 시제품」 |
| 버그를 고친다, 동작을 유지하며 구현을 바꾼다 — 고치기 전 재현·비교 | 「고치기 전 증거 — 버그 재현과 옛 구현 비교」 |
| 주제 하나를 목표로 완료 기준을 채울 때까지 FR 을 되풀이한다(목표 루프) | `rd-workflow/claude_skills/goal-loop/SKILL.md` (대상 브랜치 전달은 `rd-workflow/scripts/lifecycle/README.md` 「목표 루프 — 대상 브랜치 전달」) |
| 활성 FR 과 도중에 나온 FR 까지 끝까지 처리하고 보고받는다(`/fr-do-all`, 사용자가 직접 입력) | `rd-workflow/claude_skills/fr-do-all/SKILL.md` |
| promote 로 fr 브랜치·worktree 를 만든다 | [`PROMOTE.md`](PROMOTE.md) 「문서 이관 (promote 단계)」·「세션 기동」(「작업 세션 모델 기준」 포함)·「기동한 백엔드로 조회할 수 없을 때」·「대상 선택 규칙」·「`--no-worktree` 작업의 마감 경로」·「취소(rollback)가 보존하는 것과 `--force`」 |
| 요구사항이 어디서 왔는가 — 자유 텍스트·`/fr add`·기획서 | 「입력 소스」 |
| 등급별로 어느 skill 로 가는가 | 「기본 분기」·「권장 skill 순서」 |
| 리뷰가 종결됐다 — REQUEST 아카이브와 기록 커밋 | 「REQUEST 아카이브」 |
| seal 뒤 `아카이브 보류` 에서 발행까지 | [`PUBLISH.md`](PUBLISH.md) 「`아카이브 보류` — 리뷰 종결과 발행 사이」 |
| 팀 저장소 PR(`PR 검토 중`) 또는 `archive_publish: pr` | [`TEAM_PR.md`](TEAM_PR.md) 「`PR 검토 중` — 팀 저장소 반영」·「직접 설치 PR 발행 — `archive_publish: pr`」 |
| spec/plan review 가 종결됐다 — `구현 대기` | 「`구현 대기` — spec/plan review 종결과 구현 착수 사이」 |
| raw capture·Short Title·git 추적 | 「Raw Capture」 |
| lifecycle 스크립트와 `workflow.json` 설정 키 | 「Lifecycle 자동화」 |
| final diff review 의 base | 「Review Pipeline」·「diff review base 판정」 |

## 위험 등급 (risk tier)

이 판정이 전체 흐름의 핵심 분기입니다. 작업 착수 시 AI 가 아래 신호표로 등급을 판정하고 **시작 보고 블록**을 **한 번** 냅니다.

- **필드 정본**: 등급 / 근거 신호 / 경로 / 생략 단계 / 필수 단계 / 실행 모드 / 작업 세션 모델(`standard`·`full` 만) / push 예정 / 미병합 브랜치 FR 후보. **이 목록이 필드 정본입니다** — [`LIGHT.md`](LIGHT.md) 「light 등급 체크리스트」 1항과 `/small-task-implement` 1단계·Final output 을 비롯한 모든 생산자는 목록을 다시 열거하지 않고 이 목록을 그대로 상속하며, 그 자리에서 값이 갈리는 필드(예: `push 예정` 의 경우별 문구)만 덧붙입니다.
  - `실행 모드`: 판정된 모드와 그 출처를 병기하며, 출처 값은 `workflow.json` / `키 부재 기본값` / `파일 부재 기본값` / `세션 지시` / `판정 불가 fallback` 다섯뿐입니다(판정 규칙과 경고 문구는 `EXECUTION_MODE.md`).
  - `작업 세션 모델`: promote 로 띄울 세션의 모델과 이유를 한 줄로 적습니다([`PROMOTE.md`](PROMOTE.md) 「작업 세션 모델 기준」). 무인 실행은 세션을 띄우지 않으므로 이 필드를 뺍니다.
  - `push 예정`: 원격 모드에서 필수 필드입니다 — 마감 push 방식(`light` 는 커밋 직후 push, `standard`·`full` 은 `archive.sh` 경유) 과 그 push 에 함께 올라갈 기본 브랜치 미push 커밋 수를 적고, 로컬 전용 모드는 `없음` 으로 적습니다. 자율 실행 모드의 `light` 마감 push 는 이 필드가 있어야 허용됩니다(`AUTONOMY.md` 중단 조건 6 예외 ②).
  - `미병합 브랜치 FR 후보`: 모든 등급에서 필수이며 경고 성격입니다 — 후보가 있어도 흐름을 막지 않고, 검사 실패는 `검사 실패 — 사유` 로 적고 진행합니다. 사용자가 매 작업 시작마다 이 줄을 보므로 방치 브랜치의 FR 이 사람이 찾지 않아도 드러납니다.
- **생산자와 시점**은 등급별로 하나씩입니다.
  - `light`·`standard`: 아래 시작 계약 5항을 확인한 **직후**(생산자: `light` 체크리스트 1항 / `/small-task-implement` 1단계 / autopilot 모드 B 는 §3 promote 직전의 시작 계약 확인 직후).
  - `full`: 시작 계약이 없으므로 **등급 판정 직후**(생산자: 대화 Intake 규칙 또는 autopilot 모드 결정). `full` 의 블록은 FR 등록·지시 대기보다 앞섭니다.
  - `/workflow-router` 는 등급과 근거 신호만 말하고 블록을 내지 않습니다.
- **`full` 의 preflight**: 블록 직전에 **비변경 preflight** `bash rd-workflow/scripts/lifecycle/start_preflight.sh` 를 실행합니다(원격 모드면 fetch 포함, 워킹트리·브랜치는 바꾸지 않습니다). 출력의 `push 예정` 줄과 `미병합 브랜치 FR 후보` 줄을 블록에 그대로 옮기며, ahead 수를 읽어 `push 예정` 을 `archive.sh 경유(기본 브랜치 미push N개 포함)` 로 적고, fetch 실패·upstream 부재면 `archive.sh 경유(미push 수 판정 실패: 사유)` 로 적습니다.
  - 대화 Intake 의 `full` 은 블록 뒤 "다음 단계를 지정해주세요" 로 지시를 기다리므로 사용자가 그 자리에서 ahead 커밋 발행을 막거나 채택할 수 있습니다.
  - autopilot 모드 A 는 지시 대기가 없으므로 preflight 가 exit 10 이면 시작하지 않고 인계합니다. ahead 가 전부 FR 등록 커밋이면 자동 채택되어(exit 0) 시작합니다(그 밖의 ahead 는 사용자 명시 채택 시 진행·채택 수 병기 — `standard` 와 같은 규칙).
- **블록 뒤**: `light`·`standard` 는 승인을 기다리지 않고 진행하고 `full` 은 현행 실행 모드 규칙(manual 은 단계별 확인, semi-auto·autopilot 은 `AUTONOMY.md`) 을 따릅니다.
- **마감**: **종료 보고 블록**(검증 결과 / review 결과 / 커밋·archive·push 상태 / 요청에 없이 지우거나 바꾼 것(시험의 확인 항목 포함, 사유와 함께. 없으면 `없음`) / 남은 조치) 을 냅니다. **이 목록이 필드 정본입니다.**

등급 변경은 발생 즉시 한 줄로 표시합니다. **상향은 언제나 가능**합니다. **하향은 사용자와 AI 모두 할 수 있습니다.** AI 가 하향하면 근거를 적습니다. 근거는 하위 등급의 의미·규모 신호입니다(예: `standard` 는 방향이 정해져 있고 한두 모듈 안의 변경). 하향의 주체(AI·사용자)와 근거는 감사 기록의 `override·상향 이력` 에 적습니다(`light` 는 tier-log 행의 같은 칸). 바닥은 하나입니다. 워크플로 인프라 동작 변경은 `standard` 아래로 내리지 않습니다. 배포·삭제·발송처럼 git 밖에 남는 효과는 등급을 정하지 않습니다 — 아래 「되돌리기 어려운 실행 — 등급과 별개」 를 따릅니다. 사용자는 AI 의 하향을 언제든 되돌릴 수 있습니다.

### 판정 신호표

판정 순서: ① 의미 기반 신호로 **기본 등급**을 정한다 → ② 경로·규모 신호는 **상향에만** 쓴다 — 기본 등급의 규모 한도를 넘으면 **한 단계** 올리고, 기본 등급 판정에서 낮은 등급의 규모 신호는 하향 근거가 아니다(판정 뒤의 하향은 위 하향 규칙) → ③ 인접 두 등급 사이가 모호하면 낮은 쪽 → ④ 의미 신호로 기본 등급을 정할 수 없으면 `standard`. 코드는 git 으로 되돌릴 수 있으므로 등급은 「방향이 틀렸을 때 버릴 작업량」 으로 정합니다. 파일 수는 정본만 세고 build 산출물(루트 `rd-workflow/` 미러) 과 워크플로 생성 파일(tier-log 행·FR done 처리·task-state) 은 세지 않습니다. 경로는 역할 명칭으로 판정합니다(소비 프로젝트도 `rd-workflow/` 설치 위치가 같습니다).

| 등급 (token) | 의미 기반 신호 (우선) | 경로·규모 신호 (보조) |
|---|---|---|
| 전면 `full` | 방향이 틀리면 버릴 작업량이 큼 — 무엇을 만들지나 어떤 구조로 할지가 열려 있어 며칠 분량을 다시 만들 수 있는 새 기능·구조 변경 / 나중에 되돌리기 비싼 변경 — 데이터 모델·저장 형식·마이그레이션, 다른 프로젝트나 외부가 기대는 공개 인터페이스 | 여러 모듈이 함께 바뀜, 테스트 전략을 새로 잡아야 함 |
| 표준 `standard` | git 으로 되돌릴 수 있고 방향이 정해진 새 기능·제품 코드 동작 변경 / 워크플로 인프라의 **동작** 변경 — `rd-workflow/scripts/**`(hook·lifecycle·review 포함)·`.claude/settings.json`·`claude_skills/**/SKILL.md` 의 절차·`docs/flows/**` 의 규칙 / 테스트 추가·수정 / 워크플로 스크립트의 **비동작** 변경(메시지·주석·오류 문구) / 설정값 조정 | 한두 모듈 안의 변경, 기존 테스트 방식으로 검증 가능 |
| 경량 `light` | 동작 변경 없음 — 문서·가이드·README 의 문구·오탈자·예문, 코드 주석, 포맷팅, backlog·FR 기록물 정리 / 제품 코드의 작은 동작 변경 — 틀려도 금방 다시 만들 수 있는 한 곳의 수정(값·조건·출력 문구·작은 버그 수정). 워크플로 인프라 동작 변경은 들지 않습니다 | 변경 파일 ≤ 2, 국소 수정 |

### 되돌리기 어려운 실행 — 등급과 별개

코드 변경은 git 으로 되돌릴 수 있습니다. 되돌리기 어려운 것은 실행 뒤 git 밖에 남는 결과입니다. 이런 결과는 등급 신호가 아니며, 어느 등급에서든 그 실행 직전에 멈추고 사용자에게 대상과 복구 방법(복구할 수 없으면 그렇다고)을 보여 확인받습니다.

- 대상: 배포·발행·공개 릴리스, 운영 데이터 삭제, 메시지·메일 발송, 외부 시스템 설정·권한 반영, 비밀값 공개, 커밋하지 않은 파일 삭제. 기본 브랜치 push 가 자동 발행·배포를 일으키는 저장소에서는 그 push(`light` 마감 push 포함)도 대상입니다.
- 정규 lifecycle 발행(`archive.sh`·`rd publish`)의 승인은 [`PUBLISH.md`](PUBLISH.md), 자율 실행에서의 중단은 `AUTONOMY.md` 중단 조건 6 이 정본입니다. 이 절은 그 승인을 대신하지 않습니다.
- `workflow.json` 으로 미리 승인한 실행(`fr_do_auto_push` 의 `/fr do` 회차 끝 push, `defect_report_auto_publish` 의 결함 보고 발행)은 그 설정이 실행 직전 확인을 대신합니다(`AUTONOMY.md` 중단 조건 6 ④).
- spec 과 사전 리뷰(`full`)는 방향이 틀리면 버릴 작업량이 클 때 씁니다. 실행 직전 확인을 대신하지 않습니다.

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
| 고치기 전 증거 — `bugfix`·`refactor` 만 (아래 「고치기 전 증거 — 버그 재현과 옛 구현 비교」) | 생략 | 필수 | 필수 |
| spec/plan review (REQUEST 포함) | 생략 | 생략 | 필수 |
| 구현 | 필수 | 필수 | 필수 |
| 검증 (고친 영역) | 필수 | 필수 | 필수 |
| task review (subagent) | 생략 | 생략 | 필수 (`mechanical` 제외) |
| 커밋 전 재분류 | 필수 | 필수 | 필수 |
| final diff review | 생략 | 필수 | 필수 |
| 종결 마커 (`rd review seal`) + `아카이브 보류` 전이 | 생략 | 필수 | 필수 |
| 아카이브 (`archive.sh`) | 생략 | 필수 | 필수 |
| completion report | 생략 | 생략 | `workflow.json` 의 `auto_completion_report` 설정 |
| 감사 기록 | `reports/tier-log.md` 한 줄 | REQUEST `## Risk Tier` | REQUEST `## Risk Tier` |

`standard` 의 **축약 REQUEST** 는 `Task Type`·`Execution Path`·`User Goal`·`Change Description`·`Acceptance Criteria`·`Risk Tier`·`Source FR` 만 채우고 나머지는 `-` 로 둡니다. `bugfix`·`refactor` 는 `Change Description` 에 아래 「고치기 전 증거 — 버그 재현과 옛 구현 비교」 의 소제목을 넣습니다. 범위 밖 항목은 `## Constraints` 에 `- 정리 후보: <항목> — <사유>` 줄로 남기고 완료 보고 「정리 후보」 로 넘깁니다. AI 는 FR 로 등록하지 않습니다. `promote.sh --size` 는 `standard = small`, `full = large` 입니다. autopilot 의 모드 A = `full`, 모드 B = `standard` 이고 `light` FR 은 autopilot 에서 `standard` 로 실행합니다.

### 시작 계약 (`light`·`standard` 공통)

**worktree 격리가 기본입니다.** `promote.sh` 는 인자 없이 호출해도 기본 브랜치에 커밋하지 않고 `<main worktree>/.worktrees/<slug>` 에 별도 worktree 를 만들어 그 안에서 fr 브랜치를 체크아웃합니다(main worktree 는 `$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")`). 여러 작업을 동시에 진행할 때는 각자의 worktree 안에서 독립적으로 구현·검증·커밋합니다. `--no-worktree` 로만 기존처럼 현재 체크아웃에서 `git switch` 하며, 이 옵션은 **현재 체크아웃이 기본 브랜치일 때만** 허용되고 동시에 하나만 가능합니다(대상 선택·마감 경로는 [`PROMOTE.md`](PROMOTE.md) 「대상 선택 규칙」·「`--no-worktree` 작업의 마감 경로」).

1. `CURRENT_TASK.md Status = 대기 중`. 진행 중 작업이 있으면 Intake 의 "등록만" 규칙을 따릅니다.
2. **어떤 switch·checkout 보다 먼저** 현재 브랜치와 워킹트리 clean 여부를 읽습니다. dirty 면 상태를 바꾸지 않은 채 중단하고 알립니다. 유일한 예외는 **이미 기본 브랜치에 있고** 사용자가 **dirty 경로 전부**를 이번 작업 입력으로 채택한다고 명시한 경우이며, 채택 경로를 감사 기록의 변경 파일 필드에 적습니다. 다른 브랜치가 dirty 면 예외 없이 중단합니다. AI 는 기존 변경을 stash·checkout·삭제하지 않습니다.
3. clean 이고 기본 브랜치가 아니면 기본 브랜치로 checkout 한 뒤 clean 을 다시 확인합니다.
4. 원격 모드(`archive.sh` 의 `detect_remote_mode` 와 같은 기준)면 기본 브랜치와 upstream 관계를 확인합니다. `git fetch` 와 판정은 `bash rd-workflow/scripts/lifecycle/start_preflight.sh` 가 한 번에 합니다(1항~3항 뒤, fetch 외 비변경). 로컬 전용 모드는 이 항을 건너뜁니다.
   - synchronized → 진행.
   - ahead 커밋 **전부**가 FR 등록 커밋 형태(단일 부모 + `FUTURE_REQUESTS.md` 행 1개 추가 + `items/` 상세 1개 신규 + 선택적 `raw-captures/` 캡처 1개 신규 — `registration_commit_shape`, 커밋 메시지·작성자 무관)이면 **자동 채택**해 진행하고 `push 예정` 에 `archive.sh 경유(기본 브랜치 미push N개 — 전부 FR 등록 커밋, 자동 채택)` 로 적습니다. 그 커밋은 `/fr add` 가 보존한 backlog 기록이며 어차피 `archive.sh` 의 기본 브랜치 push 에 실립니다 — lifecycle 밖 push 를 새로 허용하는 것이 아닙니다.
   - 그 외 ahead(등록 형태가 아닌 커밋이 하나라도 있음, merge·root 커밋 포함) → 그 커밋이 이번 작업의 것이라는 보장이 없으므로 **AI 는 발행하지 않습니다**.
     - `light` 는 작업을 진행하되 `push 예정` 에 `보류(미push 커밋 N개)` 로 적고 마감 push 를 하지 않은 채 종료 보고에 "미push" 로 인계합니다.
     - `standard` 는 `archive.sh` 가 기본 브랜치 전체를 push 하므로 시작하지 않고 인계합니다.
     - 두 경우 모두 사용자가 **ahead 커밋 전부의 발행을 명시 채택**하면(2항 dirty 예외와 같은 방식) 정상 진행하고 채택 사실을 감사 기록 이력 필드에 적습니다.
   - behind·diverged·upstream 부재·fetch 실패 → 시작하지 않고 사용자에게 인계합니다(AI 는 pull·rebase·reset 을 하지 않습니다).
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

**`archive.sh` 는 작업 worktree 안에서 호출해도 됩니다.**

- 발행 대상이 기본 브랜치 worktree(main worktree)가 아니면 그쪽으로 `cd` 해 자기 자신을 재실행하며, 원래 호출한 worktree 는 정리하지 않고 보존하며(skipped-self) 색인에 `state=cleanup-pending` 행을 남깁니다.
- `--task <slug>` 를 명시하면 어느 위치에서 불러도 그 작업을 대상으로 삼습니다.
- **지연 정리**: 이 호출자 worktree·로컬 fr 브랜치·색인 행은 이후 기본 체크아웃에서 실행하는 `rd task list` 가 안전할 때 지연 정리합니다. 다른 세션이 그 worktree 안에 있어 `--task` 발행이 지우지 못한 worktree 도 같습니다.
  - 이때 `archive.sh` 의 정리 잔여는 worktree 와 로컬 브랜치 두 항목만 지연 정리 대상으로 표시하고, 두 항목의 `복구:` 는 같은 `rd task list` 명령입니다.
  - 사람이 `git worktree lock` 으로 잠근 worktree 는 `rd task list` 도 보류하므로 지연 정리 대상으로 세지 않고 지금처럼 수동 확인 항목을 냅니다.
  - `rd task list` 실행은 그 작업을 띄운 호출 세션의 몫이고, 호출 세션이 없으면 사용자의 몫입니다. 작업 tab 의 세션은 마지막 응답에 이 정리를 적지 않고 호출 세션에 넘기는 보고에만 적습니다.
- **안전 조건**: 그 worktree 안에 내 계정 프로세스의 CWD 가 없을 것(점유·조회 불가는 보류), locked·미커밋(untracked 포함) 변경이 없을 것, 현재 브랜치 tip 기준 발행 증거가 유지될 것입니다.
  - 다른 계정(root 포함) 프로세스의 CWD 는 조회 범위 밖입니다. 유효 uid 가 내 계정이 아닌 setuid 프로세스(예: VPN helper, `login`)도 CWD 를 읽지 못해도 조회 불가로 세지 않습니다. 읽힌 CWD 가 그 worktree 안이면 유효 uid 와 관계없이 점유입니다.
- 결과는 `정리됨` / `정리 보류`(사유·재시도 안내) / `정리 부분 실패`(사유·복구 명령)로 구분해 출력합니다.

**merge 만으로는 발행 완료가 아닙니다.** `archive.sh` 는 merge 이후 tag·기본 브랜치 push·tag push 를 별도 단계로 수행하므로, merge 직후 중단되거나 push 가 실패해도 "merge 됐다"는 사실만으로는 발행이 끝난 게 아닙니다. `rd task list`(및 `--rebuild`)는 아래 세 상태로 구별해 보여줍니다.

| 상태 | 의미 | 목록 표시 | 삭제·정리 권고 |
|---|---|---|---|
| 진행 중 | fr ref 가 기본 브랜치에 merge 되지 않음 | 진행 중 | 하지 않음 |
| **발행 확인 필요** | merge 됐지만 archive tag 가 없거나 원격 반영을 확인할 수 없음 | ⚠ 발행 확인 필요 | **하지 않음** — `archive.sh --task <slug>` 재실행으로 확인·재개를 안내 |
| 정리 잔여 | merge + 이 작업의 발행 commit 을 가리키는 archive tag + (원격 모드면) 그 commit 이 원격 기본 브랜치에 포함됨이 확인됨 | 정리 대기 | 정리 명령 제시. 호출자 worktree·로컬 브랜치는 지연 정리 대상으로 표시하고 기본 체크아웃의 `rd task list` 가 정리 — 실행은 작업을 띄운 호출 세션 몫(호출 세션이 없으면 사용자) |

### 커밋 전 재분류와 상향

- **시점**: `light` 는 유일한 커밋 직전, `standard`·`full` 은 final diff review 세션 생성 직전.
- **대상**: baseline 이후의 실제 변경 집합 = `git status --porcelain`(staged·unstaged·untracked) + `git diff --name-only <baseline>..HEAD`. 워크플로 생성 파일은 제외.
- **팀 저장소 반영 확인**: `light` 는 `bash rd-workflow/scripts/rd pr light-check [<base-ref>]` 를 실행하고 결과 줄을 시작 보고·tier-log 에 옮깁니다. 종료 코드 3(`standard 로 상향`)이면 상향합니다 — `light` 는 기본 브랜치에 바로 커밋하므로 PR 단계를 넣을 자리가 없기 때문입니다(`team_publish.light` 가 `pr`, 대상 submodule 의 반영 방식이 `pr`·`push`). 반영 방식 `manual` 인 submodule 만 바꿨다면 `light` 입니다. `team_publish.light` 가 `merge` 이면 `light` 를 유지하고 팀 저장소 반영은 사용자 몫입니다.
- **판정**: 변경 집합에 현재 등급의 신호를 벗어나는 항목이 있으면 상향하고, 상향된 등급의 필수 단계 중 생략한 것을 그 시점부터 수행합니다. 하향했으면 그 하향 근거에 적은 신호는 상향 사유로 다시 세지 않습니다. 하향 뒤 새로 생긴 신호는 종전대로 상향 사유입니다. 되돌리기 어려운 실행은 등급을 올리지 않고 「되돌리기 어려운 실행 — 등급과 별개」 대로 실행 직전에 확인받습니다.
  - `light → standard`: [`PROMOTE.md`](PROMOTE.md) 「작업 세션 모델 기준」 으로 모델을 정해 모델과 이유를 한 줄로 보인 뒤 `promote.sh --size small --source-fr <FR|->` (dirty 변경은 `git switch` 로 새 fr 브랜치에 실림) → 축약 REQUEST 작성(`## Risk Tier` 의 baseline HEAD 는 tier-log 행과 같은 값, 이력에 상향 사유) → 변경 + REQUEST 를 **같은 커밋** → final diff review → `archive.sh`. tier-log 에는 이 시점에 확정 행 1개를 append 합니다(최종 등급 `standard`, 이력 `light → standard`) — 같은 커밋에 포함하며 canonical token 밖의 값은 쓰지 않습니다.
  - `standard → full`: 별도 spec/plan 파일 작성 → spec/plan review → final diff review. 브랜치 유지.
- **사후 발견** (`light` 커밋이 이미 기본 브랜치에 있음): `bash rd-workflow/scripts/prepare_review_pipeline.sh diff "git diff <오분류 커밋>^..HEAD"` 로 세션 1개를 만들고 iteration commit 규칙으로 진행합니다. Finding 이 있으면 `rd review converged` 가 `converged` 로 판정할 때까지 새 작업 착수·발행을 차단하고 force-push 는 금지합니다. revert 는 리뷰가 권고할 때 사용자가 결정합니다. Finding 이 없으면 tier-log 에 사후 리뷰 결과 한 줄을 추가합니다.

### 감사 기록

단일 스키마 `baseline HEAD | 최초 등급 | 최종 등급 | 근거 신호 | override·상향 이력 | 변경 파일 요약`. 기록 시점: `standard`·`full` 은 활성 REQUEST 를 만들 때 `최종 등급` 에 **현재 등급**을 즉시 적고(`-`·빈 값으로 두지 않음 — `full` 은 spec/plan review 부터, `standard` 는 final diff review 에서 이 값을 읽습니다) 재분류 직후 확인·갱신합니다. `light` 는 재분류 직후 tier-log 에 확정 행을 **1회 append** 합니다(시작 시점에는 쓰지 않음 — light 커밋 전 상태는 Git 에 남지 않아 2회 쓰기가 이력을 더하지 않고, 중단되면 `-` 행만 남습니다). 표 값의 `|` 는 `\|` 로, 개행은 공백으로 바꾸고, 변경 파일 요약은 `파일 수 + 대표 경로 ≤ 3` 로 적습니다.

- `light`: `rd-workflow-workspace/reports/tier-log.md` 에 `| 날짜 | baseline HEAD | 최초 등급 | 최종 등급 | 근거 신호 | override·상향 이력 | 변경 파일 요약 |` 한 행을 append 하고 같은 커밋에 포함합니다. 커밋 메시지에는 넣지 않습니다.
- `standard`·`full`: `REQUEST.md ## Risk Tier` 의 항목에 적고 아카이브와 함께 보존합니다. `- 최종 등급: <token>` 줄은 `prepare_review_pipeline.sh` 가 읽는 기계 판독 줄이므로 형식을 지킵니다(`standard` 면 Codex 리뷰 effort 가 `models.json` 의 `review.codex.small_task_effort` 를 따릅니다).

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

### 고치기 전 증거 — 버그 재현과 옛 구현 비교

`REQUEST.md ## Task Type` 이 `bugfix`·`refactor` 인 `standard`·`full` 작업은 코드를 고치기 전에 증명 방법을 정하고, 그 방법으로 얻은 고치기 전 결과를 남깁니다. 고친 뒤에는 같은 방법으로 다시 확인합니다. 테스트에는 작성자가 떠올린 경우만 있어서, 테스트를 통과해도 버그가 남거나 옛 구현과 다르게 동작할 수 있기 때문입니다. 동작을 유지하는 이전·재작성도 `refactor` 로 적습니다.

| | `bugfix` — 재현 명령 | `refactor` — 옛 구현과 비교 |
|---|---|---|
| 고치기 전 | 그 버그에서 실패하는 명령 하나(실패하는 테스트, `curl`, 브라우저 자동화 등)를 만들어 돌리고 실패 출력을 남깁니다 | 옛 구현과 새 구현에 넣을 입력 묶음과 비교 명령을 정하고, 옛 구현의 결과를 남깁니다 |
| 기록 위치 | `REQUEST.md ## Change Description` 의 `### 고치기 전 재현` 소제목: 명령, 돌린 커밋, 실패를 보여 주는 출력 발췌 | 같은 절의 `### 옛 구현과 비교` 소제목: 입력 출처, 비교 명령, 차이가 나면 첫 차이를 찾는 방법 |
| 완료 기준 | `## Acceptance Criteria` 에 「재현 명령이 통과한다」 항목 | 「같은 입력 묶음에서 옛 구현과 새 구현의 결과가 같다(의도한 차이는 목록으로)」 항목 |
| 고친 뒤 | 같은 명령을 다시 돌린 출력을 final diff review Author 첫 턴의 검증 결과에 싣습니다 | 비교 명령의 결과(비교한 입력 수, 차이 수, 의도한 차이)를 같은 곳에 싣습니다 |

- **시점**: REQUEST 를 쓸 때 돌립니다. REQUEST 는 구현 전에 쓰므로 그때 출력이 고치기 전 출력입니다. `full` 은 spec 을 쓰기 전입니다. 고친 뒤 확인은 `full` 은 plan 의 검증 행, `standard` 는 `Change Description` 의 한 목록 plan 에 넣습니다.
- **비교 입력**: 옛 구현이 실제로 받는 입력을 먼저 씁니다. 옛 구현 사본의 입구에 입력을 기록하는 줄을 넣고 기존 테스트를 그대로 돌려 모읍니다. 테스트 파일에서 입력을 글자로 뽑아내지 않습니다. 여기에 경계값과 시드를 고정한 무작위 입력을 더합니다. 옛 구현은 baseline 커밋의 사본(예: `git archive <baseline> | tar -x -C <임시 폴더>`)에서 돌립니다.
- **첫 차이 찾기**: 결과를 입력 단위로 나란히 놓고 처음 어긋난 입력부터 봅니다. 처리 단계가 여럿이면 단계마다 중간 결과를 같은 방식으로 남겨, 어느 단계에서 갈라지는지 좁힙니다.
- **값으로 비교하기 어려운 출력(화면)**: 비교할 상태 목록을 적고, 옛·새 구현을 같은 상태에서 캡처해 나란히 둡니다. 상태 목록이 비교 입력입니다.
- **재현하지 못했을 때 — 고치기 전에 자료를 부탁**: `bugfix` 에서 실패하는 명령을 만들지 못하면 짐작으로 고치지 않습니다. 해 본 것과 막힌 곳을 보이고, 아래에서 그 버그에 필요한 것을 골라 사용자에게 부탁합니다. 답을 받기 전에는 코드를 고치지 않습니다.
  - 부탁할 것: 재현되는 환경에 접근하는 방법 / 문제가 생긴 때의 기록(로그·HAR·화면 녹화) / 임시 계측을 넣어도 된다는 허락. 기록은 비밀값과 개인정보를 지우고 달라고 함께 적고, 받은 기록은 커밋하지 않습니다. 계측은 무엇을 어디에 남기고 언제 뺄지 적습니다. 운영 환경에 넣는 실행은 위 「되돌리기 어려운 실행 — 등급과 별개」 대로 직전에 다시 확인받습니다.
  - 자료를 받으면 그것으로 재현 명령을 다시 만듭니다. 그래도 재현하지 못하거나 사용자가 자료를 줄 수 없다고 하면 아래 「면제」 를 따르고, 받은 자료가 가리키는 원인이나 받지 못한 사유를 함께 적습니다.
  - 무인 실행(autopilot, `/fr do --headless`)은 묻거나 기다리지 않습니다. 부탁할 것을 소제목 아래와 완료 보고에 적고 「면제」 대로 진행합니다. `AUTONOMY.md` 의 중단 조건은 그대로 적용합니다.
  - 간헐 버그는 자료를 받지 못해도 면제하지 않습니다. 재현율을 올려도 한 번도 재현하지 못하면 고치지 않고, 해 본 것과 부탁할 것을 보고합니다(무인 실행도 같습니다).
- **면제**: 재현이나 비교를 할 수 없으면(운영 환경에서만 생기는 버그, 외부 서비스가 있어야 하는 경우. `bugfix` 는 위 부탁을 거친 뒤) 소제목 아래에 `재현 불가 — <사유>` 또는 `비교 불가 — <사유>` 와 해 본 것을 적고, 완료 기준에는 그 대신 확인할 것을 둡니다. 간헐 버그는 면제하지 않습니다. 반복·부하·시드 고정으로 재현율을 올린 뒤 재현율(같은 명령 N회 중 M회 실패)을 남기고, 고친 뒤에는 같은 N회가 모두 통과해야 합니다.
- **강제**: 절차로 지킵니다. 스크립트 검사는 없습니다. 템플릿 `## Change Description` 의 주석이 REQUEST 를 쓰는 사람에게 알리고, final diff review 리뷰어는 `## Acceptance Criteria` 의 항목으로 확인합니다.
- rd-core 판정 로직 이관의 「차분 확인」([`rd-core-contract.md`](../guides/rd-core-contract.md) 「판정 로직을 옮기는 방식」 6항)이 이 비교를 rd-core 에 맞춘 예입니다.

## 입력 소스

작업을 시작할 때 입력이 어디서 오는지에 따라 진입점이 달라집니다.

### 자유 텍스트 요구사항 (기본)

사용자가 직접 요구사항을 말하면 위험 등급을 판정합니다(Intake 규칙). 시작 보고 블록은 위 위험 등급 절의 생산자·시점(`full` 은 판정 직후, `light`·`standard` 는 시작 계약 확인 직후) 을 따릅니다:
1. `light`·`standard` → FR 등록 없이 그 등급의 절차로 즉시 진행합니다. `light` 는 묻지 않고 새 탭에서 시작합니다(지금 세션에서 하는 경우는 [`LIGHT.md`](LIGHT.md) 「light 등급 체크리스트」 0항). `light` 의 범위는 현재 요청과 시작 보고 블록이 권위입니다.
2. `full` → FR 에 자동 등록하고 사용자가 다음 단계를 지정하면 해당 skill 로 진행합니다.

`full` 등급의 자유 텍스트 진행 순서:
`/planning-design-intake` → REQUEST.md 생성 → `/request-to-reviewed-plan` (spec/plan)

`/request-to-reviewed-plan` 은 이미 작성된 REQUEST.md 를 입력으로 한다.
새 자유 텍스트 `full` 작업에서 RTRP 를 직접 호출하지 않는다 — `/planning-design-intake` 를 먼저 호출한다.

### /fr add 직접 호출

등록만 수행, 실행하지 않음 (기존과 동일).

### 기획서 (외부 문서)

기획서 텍스트가 있어도 먼저 자유 텍스트와 같은 위험 등급 판정을 합니다(문서가 있다는 것만으로 `full` 이 되지 않습니다):
1. `full` → FR에 자동 등록하고 지시를 기다린 뒤 `/planning-design-intake` → REQUEST.md 생성 → `/request-to-reviewed-plan`
2. `light`·`standard` → 그 등급의 절차로 진행합니다. `standard` 는 축약 REQUEST 의 `Change Description` 에 기획서의 요구사항을 요약합니다
(v1: 기획서 텍스트 필수. 디자인 URL/스크린샷은 선택 — 있으면 Design Reference Memo로 수집)

### 갭 체크 (선택)

spec 작성 직후, spec/plan review 전에 → `/gap-check`
Design Reference가 있으면 추천. 없어도 에러/엣지 케이스 점검 가능.

## 기본 분기

### `light`

`구현 → 검증 → 커밋 전 재분류 → 기본 브랜치 커밋 1회 (+ tier-log 행)` — [`LIGHT.md`](LIGHT.md) 「light 등급 체크리스트」. 새 탭의 세션은 같은 문서의 「light 줄기 체크리스트」.

### `standard`

`promote.sh --size small → 축약 REQUEST → 구현 → 검증 → 커밋 전 재분류 → final diff review → seal → 아카이브 보류 → 기록 커밋 → REQUEST 아카이브(archive.sh)`

submodule 반영 방식이 `pr` 인 overlay 작업은 기록 커밋 뒤 `rd pr open → PR 검토 중 → rd pr check --apply` 가 발행 앞에 들어갑니다([`TEAM_PR.md`](TEAM_PR.md) 「`PR 검토 중` — 팀 저장소 반영」).

### `full`

`FR 등록 → REQUEST 정리 → spec/change spec → plan → spec/plan review(REQUEST 포함) → 구현 → 검증 → final diff review → seal → 아카이브 보류 → 기록 커밋 → (반영 방식 pr 인 submodule 이 있으면 `rd pr open → PR 검토 중 → rd pr check --apply → 아카이브 보류`) → REQUEST 아카이브`

FR 승격은 `bash rd-workflow/scripts/lifecycle/promote.sh --short-title <slug> --size large|small` (`full` = large, `standard` = small). 띄울 세션의 모델은 [`PROMOTE.md`](PROMOTE.md) 「작업 세션 모델 기준」 을 따릅니다. rollback 은 `promote_rollback.sh`.

autopilot 에서는 이 분기가 모드 A(`full`)/모드 B(`standard`) 로 나타나며 등급 판정이 모드를 정합니다. 상세는 `rd-workflow/claude_skills/autopilot/SKILL.md` "실행 모드".

## REQUEST 아카이브

작업이 완료되면 현재 `REQUEST.md`를 `rd-workflow-workspace/backlog/request-archive/`에 보관합니다.

- 파일명: `YYYY-MM-DD-HHMM-${SHORT_TITLE}.md` (`SHORT_TITLE` 은 `CURRENT_TASK.md ## Short Title` 에서 read — canonical regex 검증된 값)
- 새 REQUEST로 덮어쓰기 전에 먼저 아카이브합니다
- 아카이브 후 `REQUEST.md`는 빈 템플릿으로 되돌립니다
- `full`·`standard`(fr 브랜치 작업): fr branch에서 archive content commit 후 발행한다.
  - 발행은 작업 세션이 자기 작업 worktree 에서 부른다(`rd publish run` 또는 `archive.sh`). archive 가 기본 체크아웃에서 merge + tag + push 를 하고 호출한 worktree 는 남긴다. `archive.sh --task <slug>` 는 다른 위치에서 불러도 된다(위 「마감 상태 계약」).
  - 세션은 자기 worktree 를 직접 지우지 않는다. 세션이 끝난 뒤 기본 체크아웃의 `rd task list` 가 worktree 와 branch 를 정리한다. 그 실행은 작업을 띄운 호출 세션의 몫이며, 작업 tab 의 세션은 마지막 응답에 이 정리를 적지 않는다.
  - 기본 체크아웃에서 다른 작업을 `--task` 로 발행해도, 그 작업의 세션이 worktree 안에 있으면 archive 가 지우지 않고 정리 대기로 남긴다.
  - `workflow.json` 의 `archive_publish` 가 `pr` 이면 archive 는 기본 브랜치를 바꾸지 않고 fr 브랜치를 push 해 PR 을 올리는 데서 멈춘다. 팀이 GitHub 에서 merge 한 뒤 `rd pr check --apply` 로 태그를 달고 마감한다. 순서와 명령은 [`TEAM_PR.md`](TEAM_PR.md) 「직접 설치 PR 발행 — `archive_publish: pr`」 절을 따른다.

### 마감 — FR done·완료 보고·`/clear` 안내

- `Source FR`이 `-`가 아니면 기록 커밋 단계에서 `bash rd-workflow/scripts/rd task fr-done`을 호출한다. 폐기로 닫는 FR 은 그 전에 `/fr status <slug> dropped` 로 닫는다(`fr-done` 은 dropped 를 보존한다). 코드를 담은 팀 PR 이 머지되기 전에 작업 기록을 발행하면 `done` 이 아니라 그 전에 `/fr status <slug> awaiting-merge --note "<PR 주소 또는 사유>"` 로 둔다(`fr-done` 은 이 상태도 보존하고, 발행은 연결된 Issue 를 닫지 않는다). 머지를 확인하면 `done`, PR 이 닫히거나 더 할 일이 생기면 `validated` 로 옮긴다. `fr-done`이 실패해도 발행은 계속하고 출력을 completion report 의 「FR 정리 결과」 절로 옮긴다(재시도·인덱스 정리는 `fr/archive.md`).
- `rd-workflow/config/workflow.json` 의 `auto_completion_report` 가 `true` 면 자동으로(파일·키가 없으면 `false`), 아니면 물은 뒤 `rd-workflow-workspace/reports/completions/YYYY-MM-DD-HHMM-작업명.md`에 report를 쓴다. 첫 절 `## 사용자에게 달라진 것` 은 `## PR 본문` 절을 담은 가장 최근 final diff review Author 턴의 `User-visible Changes` 를 옮기고, 마지막 절 `## 정리 후보` 에는 final-diff-review 가 넘긴 후보를 후보마다 FR 등록 추천과 이유를 붙여 적는다(없으면 `없음`). AI 는 사용자가 고르지 않은 후보를 FR 로 등록하지 않는다.
- **완전 마감 후 `/clear` 안내 (필수)**: 아카이브 완료 + 산출물 손실 없음 확인(remote-mode는 push까지, local-only는 commit·merge까지) 후 마지막 응답에 `/clear` 가능 여부를 한 줄 명시한다. 같은 응답에서 정리 후보 전부(`범위 밖:` 줄 포함)의 FR 등록 여부를 추천·이유와 함께 선택 창으로 한 번에 묻는다(`.claude/rules/rd-workflow/core.md` 「우선 원칙」 3항, [`FILE_BASED_REVIEW_PIPELINE.md`](FILE_BASED_REVIEW_PIPELINE.md) 「턴 규칙」 의 범위 규칙). 사용자가 FR 등록을 요청하면 등록을 먼저 처리한다. promote 가 띄운 작업 tab 의 세션은 마지막 응답에 worktree·로컬 브랜치·tab 정리와 `rd task list` 를 적지 않는다. 그 정리는 tab 을 띄운 호출 세션의 `rd task list` 몫이므로 정리 잔여 줄은 호출 세션에 넘기는 보고에만 적는다. `rd task list` 가 tab 을 닫지 못했다고 알리면 그 명령을 실행한 세션이 사용자에게 직접 닫아 달라고 안내한다.

### `구현 대기` — spec/plan review 종결과 구현 착수 사이

`구현 대기` 는 canonical Status 10종 중 하나이며, 의미는 「**spec/plan review 종결·구현 착수 대기**」입니다. 전이는 `spec/plan review 대기 → 구현 대기 → 구현 중` 이고, 리뷰 후 변경이 필요해지면 `구현 대기 → spec/plan 작성 중` 으로 되돌아갑니다. spec/plan review 세션이 종결되면(`rd review converged` 가 `converged` 로 판정) orchestrator 가 그 자리에서 `구현 대기` 로 전이하고, 구현을 실제로 시작하면 `구현 중` 으로 전이합니다(`아카이브 보류` 와 같은 패턴 — [`PUBLISH.md`](PUBLISH.md) 「`아카이브 보류` — 리뷰 종결과 발행 사이」 참조, 다만 `구현 대기` 자체는 별도 발행 절차를 갖지 않는 단순 중간 상태입니다).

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
- reset trigger 3 가지: (1) 발행(`archive.sh` 가 metadata 를 정리할 때 — autopilot·수동 공통. 기록 커밋 단계에서 손으로 비우지 않는다), (2) `planning-design-intake` overwrite-backup (implicit archive), (3) `rd task set-title -` 수동 reset(위 예외 조건 충족 시). (1)·(2) 는 default `-` 로 복귀, (3) 은 `short-title` 과 `source-fr` 을 함께 `-` 로 복귀

### Archive 통합

archive trigger 3 가지:

- `/fr archive`: `done`/`dropped` FR 의 short-title → `*-fr-{short-title}.md` 를 `raw-captures/archive/` 로 이동
- REQUEST archive (autopilot / 수동): 활성 작업 short-title → `*-{request,spec,plan}-{short-title}.md` 를 `raw-captures/archive/` 로 이동 (`## Short Title` reset 은 발행 때 `archive.sh` 가 한다)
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
| `rd-workflow/scripts/goal_loop.sh` | 목표 루프 — `rd goal start·launch·status·check·gate·round·judge·fr·note·finish`. 기록은 `<git common dir>/rd-workflow/goal-loop/<이름>/` |
| `rd-workflow/scripts/lifecycle/light_stream.sh` | light 줄기 — `rd light check·start·finish·upgrade`, standard 줄기는 `verify·review` 도(`_light_solo.sh`). 기록은 `<git common dir>/rd-workflow/light.local` |
| `rd-workflow/scripts/lifecycle/start_preflight.sh` | 작업 시작 계약 진입점 — fetch·ahead 분류(등록 커밋 자동 채택)·미병합 브랜치 backlog 대조를 한 번에 |
| `rd-workflow/scripts/lifecycle/merge_fr_index.sh` | `FUTURE_REQUESTS.md` 행 집합 3-way 병합 (archive 의 인덱스 단독 충돌 해결) |
| `rd-workflow/scripts/fr_backlog_scan.sh` | 미병합 브랜치의 backlog 추가 파일 대조 (단독 실행 가능) |

세부 사용법은 `rd-workflow/scripts/lifecycle/README.md` 참조.

### 관련 `workflow.json` 설정 키

- `fr_do_max_streams`(기본 `4`) — `/fr do` 대화형의 동시 줄기 수 상한. `scripts/fr_do/pick.sh` 가 읽고, 없거나 1 미만·정수가 아니면 `4` 를 씁니다.
- `fr_do_max_added_rounds`(기본 `10`) — 인자 없이 시작한 대화형 `/fr do` 가 도중에 추가된 FR 을 이어서 띄우는 최대 추가 회차. 처음 고른 줄기는 세지 않습니다. `0` 이면 추가된 FR 을 같은 회차에 띄우지 않습니다. 추가된 FR 을 이어서 띄우는 것은 `fr_do_auto_register` 가 `true` 일 때만입니다(`/fr-do-all` 은 설정 대신 시작할 때 받은 답을 따름). 없거나 0 이상의 정수가 아니면 `10` 을 씁니다.
- `fr_do_time_limit_hours`(기본 `8`) — 대화형 `/fr do` 가 새 줄기를 스스로 더 띄우는 시간(시간 단위, 첫 줄기를 띄우기 직전부터). 지나면 새 줄기를 띄우지 않고, 도는 줄기는 마감까지 갑니다. 없거나 0보다 큰 수가 아니면 `8` 을 씁니다. 두 키는 절차를 수행하는 AI 세션이 첫 줄기를 띄우기 직전에 읽고(`claude_skills/fr/do.md` 2절 띄우기 5단계의 `제약`), `--headless` 와 목표 루프에는 적용되지 않습니다. `/fr-do-all` 은 두 값을 실행 전체에 한 번 적용합니다(`claude_skills/fr-do-all/SKILL.md` 2절).
- `fr_do_auto_register`·`fr_do_auto_push`·`defect_report_auto_publish`(기본 꺼짐 — 키가 없거나 `true` 가 아니면 꺼짐) — `/fr do` 줄기 마감의 FR 후보 자동 등록(`claude_skills/fr/do.md` 3절 4단계. `/fr-do-all` 은 시작할 때마다 묻고 그 답이 이 설정보다 우선), 회차 끝 기본 브랜치 push(같은 파일 3절 9단계), 결함 보고 자동 발행(`docs/guides/workflow-defect-reporting.md` 「2. 전달 시작」). 절차를 수행하는 AI 세션이 읽고, 켤지는 `/tpl update` 의 M024 가 묻습니다.
- `stale_behind_threshold`(기본 `20`) — `rd task list` 가 작업을 "묵은 작업"(`⚠ N커밋 뒤처짐`)으로 표시하는 기준. 판정은 기본 브랜치 대비 그 fr 브랜치가 뒤처진 커밋 수(`git rev-list --count <fr-branch>..<default-branch>`)입니다. `tasks_list.sh` 가 이 키를 읽고, 없거나 파싱할 수 없으면 `20` 을 씁니다.
- `worktree_root`(기본값 `.worktrees`) — `promote.sh` 가 worktree 를 만드는 기본 위치. 상대 경로는 main worktree 기준이고(`<main worktree>/<worktree_root>/<slug>`), 절대 경로와 `~/...` 도 씁니다. 부모 디렉터리가 없으면 만듭니다(새로 만들 때 안내 한 줄). `--worktree-path` 로 넘긴 명시 경로가 이 키보다 우선하며, 그 경우는 부모가 이미 있어야 합니다. 저장소 밖으로 옮기면 `.gitignore` 의 `.worktrees/` 항목이 더는 의미가 없으므로, 새 위치가 저장소 안이면 그 경로를 직접 무시 목록에 넣어야 합니다.

## 기본 원칙

- skill이 있으면 skill부터 호출합니다
- skill이 없거나 원하는 출력이 안 나오면 `rd-workflow/docs/prompts/`에서 맞는 프롬프트를 꺼냅니다
- `full` 등급은 reviewed spec / plan 파일을 만든 뒤에만 구현합니다
- 범위를 벗어난 아이디어는 완료 보고 「정리 후보」 에 남기고, 사용자가 고른 것만 `/fr add` 로 등록합니다(`.claude/rules/rd-workflow/core.md` 「우선 원칙」 3항)
- plan 은 실행 시간(self_test 그룹 소요 등)을 통과 판정 기준으로 쓰지 않고 기록만 합니다. 같은 트리·같은 조건에서도 회차 간 분산이 24~34% 라 구현 전후 1회씩 잰 값의 비교는 사실이 아니라 측정 순서를 반영합니다(2026-09-10 실측, `rd-workflow-workspace/reports/mktemp-guard-timing.md`). 가드·검사 추가의 오버헤드는 「단가 × 지점 수 × 실행 횟수」 산술 상한으로 논증합니다.

## 권장 skill 순서

- 다음 단계를 고르기 어렵다면 `workflow-router`
- 기획서 텍스트가 있으면 `planning-design-intake`
- 자유 텍스트 `full` 작업 시작은 `planning-design-intake` → REQUEST.md 생성 → `request-to-reviewed-plan`
- REQUEST.md 가 이미 있으면 `request-to-reviewed-plan` (spec/plan 작성 + review)
- spec 갭 점검은 `gap-check`
- `standard` 등급 구현은 `small-task-implement`, `light` 는 [`LIGHT.md`](LIGHT.md) 「light 등급 체크리스트」(skill 없음)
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
| 2 | task-state `fr-branch` | `merge-base <기본 브랜치> <fr-branch tip>` — `fr-branch` 는 **merge-base 계산의 입력이지 base 자체가 아닙니다**. 직접 PR 발행(fr tip 의 `archive_publish` 가 `pr`) 작업은 `merge-base origin/<기본 브랜치> <fr-branch tip>` 이 이보다 앞(자손)이면 그것을 씁니다(`origin/<기본 브랜치>` 를 병합한 뒤 뒤처진 로컬 기본 브랜치가 기준이 되지 않게) |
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
