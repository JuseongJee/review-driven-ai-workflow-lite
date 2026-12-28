# Light (light 등급 절차)

이 문서는 `light` 등급 작업과, 줄기에서 혼자 하는 `standard` 작업(비교 중)의 순서 정본입니다. 2026-12-11 에 `WORKFLOW.md` 에서 옮겼습니다. 등급 판정·시작 계약·재분류는 [`WORKFLOW.md`](WORKFLOW.md) 에 있습니다.

| 상황 | 읽을 절 |
|---|---|
| 지금 세션이 `light` 로 판정했다 — 새 탭에서 시작하기, 지금 세션에서 하는 경우의 커밋·push 까지 | 「light 등급 체크리스트」 |
| `rd light start` 가 띄운 줄기 세션이다(브랜치 `light/<slug>`) — `rd light finish`·상향 | 「light 줄기 체크리스트」 |
| `standard` 작업을 `rd light start --tier standard` 로 하라는 지정을 받았다, 또는 그 명령이 띄운 줄기 세션이다 | 「standard 줄기 체크리스트 (비교 중)」 |

## light 등급 체크리스트

0. **새 탭에서 시작하기** — 시작 계약 확인보다 먼저 `bash rd-workflow/scripts/rd light check` 를 실행합니다. 이 명령은 아무것도 바꾸지 않습니다. 어디서 할지 묻지 않습니다.
   - 지금 세션에서 하는 경우는 넷뿐입니다. 이때는 아래 1항부터 진행합니다.
     - 사용자가 「여기서 해」 라고 했습니다.
     - 새 탭을 띄울 수 없는 환경입니다(`here<TAB><사유>`: 새 세션을 자동으로 띄울 수 없음, git 2.40 미만).
     - 무인 실행이거나 이미 줄기 안입니다(`here<TAB><사유>`).
     - 프로젝트 규칙(`AGENTS.md` 등)이 worktree 를 쓰지 않는다고 정한 저장소입니다. 스크립트는 이것을 알 수 없으므로 세션이 봅니다.
   - 그 밖(`new`)에는 새 탭에서 합니다. 고칠 파일이 submodule 안이어도 같습니다. 요청 원문과 확정 결정, Source FR(없으면 `-`)을 인계 파일에 적고 `bash rd-workflow/scripts/rd light start <slug> --handoff <파일>` 을 실행합니다. 줄기를 Codex 로 돌리려면 `--agent codex` 를 붙입니다. 붙이지 않으면 promote 와 같은 순서(`RD_SESSION_AGENT` → `models.json` 의 `session.agent` → `claude`)로 정합니다([`PROMOTE.md`](PROMOTE.md) 「줄기 실행 AI」). 새 세션이 아래 「light 줄기 체크리스트」 로 일합니다. 기동 결과가 `ok` 면 이 명령이 이 세션을 감시에 등록합니다. 그러면 줄기의 멈춤·답 대기·대화 길이가 이 세션에 알림으로 오고, 할 일은 [`PUBLISH.md`](PUBLISH.md) 「띄운 작업의 멈춤·답 대기·대화 길이」 에 있습니다. 출력에 「알림이 오지 않습니다」 줄이 있으면 줄기가 멈춰도 알림이 오지 않는다고 사용자에게 알립니다. 등록하지 못했을 때와 Orca 로 띄웠을 때입니다(Orca 에서는 발행 사건만 오는데, 이 줄기는 발행 요청 큐를 쓰지 않습니다). 그 뒤 이 세션은 바로 다음 요청을 받습니다. 기동 결과가 `ok` 가 아니면 출력의 안내를 따릅니다.
1. 시작 계약 5항([`WORKFLOW.md`](WORKFLOW.md) 「시작 계약 (`light`·`standard` 공통)」) 확인 → 그 직후 시작 보고 블록 1회. 필드는 [`WORKFLOW.md`](WORKFLOW.md) 위험 등급 절의 정본 목록을 그대로 상속하고(`실행 모드` 포함), `light` 는 여기에 `baseline HEAD` 만 덧붙입니다 — 블록에만 남기고 파일에는 아직 쓰지 않습니다. `light` 에서 값이 갈리는 필드는 `push 예정` 뿐입니다: 원격 모드면 synchronized 는 "커밋 직후 push", ahead 가 전부 FR 등록 커밋이면 `start_preflight.sh` 의 자동 채택 문구 그대로, 그 외 ahead 는 "보류(미push 커밋 N개)", 사용자가 채택을 명시했으면 "커밋 직후 push(ahead N개 채택)" 로 적고, 로컬 전용 모드는 `없음` 으로 적습니다.
2. 구현 → 고친 영역 검증.
3. 커밋 전 재분류 — `bash rd-workflow/scripts/rd pr light-check` 를 실행하고 결과 줄(`standard 로 상향 — …` / `light 유지 — …` / `반영 대상 없음`)을 시작 보고·종료 보고와 tier-log 근거 신호에 옮깁니다. 종료 코드 3 이면 상향이므로 [`WORKFLOW.md`](WORKFLOW.md) 「커밋 전 재분류와 상향」 의 상향 절차로 갑니다. → tier-log 에 확정 행 1개 append(최종 등급 `light`, 변경 파일 요약). 상향이면 그 절차로(행은 `standard` / `light → standard` 로 append).
4. 기존 FR 이 있으면 done 처리(인덱스 행 삭제 + 상세 `status: done`).
5. 커밋 1회(한국어 한 줄 요약) → 원격 모드면 push(`push 예정` 이 보류였고 채택이 없으면 push 하지 않고 "미push" 로 보고). push 가 성공했고 FR 상세의 `github-issue` 가 `-` 가 아니면 `issue_queue.sh close-fr <상세> --commit-url "$(issue_queue.sh commit-url <sha>)"` 를 부릅니다. 실패해도 마감은 유지하고 종료 보고에 적습니다. → 종료 보고 블록(필드는 [`WORKFLOW.md`](WORKFLOW.md) 위험 등급 절의 「마감」).

## light 줄기 체크리스트

`rd light start` 가 띄운 세션(브랜치 `light/<slug>`, worktree `.worktrees/light-<slug>`)이 따릅니다. REQUEST·리뷰·아카이브·태그는 없습니다.

1. 인계 파일을 읽고, 위 「light 등급 체크리스트」 1항의 시작 보고 블록을 냅니다. 시작 계약은 `rd light start` 가 이미 확인했습니다. 다시 묻지 않습니다.
2. 구현 → 고친 영역 검증.
3. 커밋 전 재분류와 tier-log 행 추가는 위 체크리스트 3항과 같습니다. `rd pr light-check` 의 기준은 줄기 시작 커밋(`git merge-base HEAD <기본 브랜치>`)입니다. `rd light finish` 도 반영 직전에 같은 판정을 다시 해 상향이면 멈춥니다. 기존 FR 이 있으면 4항대로 done 처리합니다.
4. 이 worktree 에서 커밋 1회를 만들고 `bash rd-workflow/scripts/rd light finish` 를 실행합니다. 이 명령이 다음을 합니다.
   - 줄기 worktree 는 rebase 하지 않고, 커밋을 최신 기본 브랜치 위로 옮긴 커밋 하나를 만들어 기본 체크아웃에 fast-forward 로 반영합니다. tier-log 행은 자동으로 합칩니다.
   - 충돌, 사용자 파일(미커밋·무시 파일, submodule 안 포함)과 겹침, 기본 브랜치의 이동을 만나면 아무것도 덮어쓰지 않고 멈춥니다. 출력의 순서대로 해소한 뒤 같은 명령을 다시 실행합니다.
   - submodule 커밋은 기본 체크아웃의 submodule 로 옮기고, 팀 원격에 없으면 브랜치 `rd-light/<slug>` 로 남깁니다. 팀 저장소 반영은 지금처럼 사용자 몫입니다.
   - push 는 반영한 커밋 하나만 올립니다. 원격에 없는 일반 커밋이 그 아래에 있으면 보류하고 채택 명령(`--adopt-ahead <커밋>`)을 보입니다. 채택은 그 커밋과 조상까지만입니다.
5. push 가 성공했고 FR 상세의 `github-issue` 가 `-` 가 아니면 위 체크리스트 5항대로 Issue 를 닫습니다. → 종료 보고 블록(필드는 [`WORKFLOW.md`](WORKFLOW.md) 위험 등급 절의 「마감」).
6. 탭·worktree·브랜치 정리는 원래 세션의 `rd task list` 가 합니다(반영과 push 가 끝난 줄기만). 마지막 응답에 정리 명령을 적지 않습니다.

**상향**: 재분류에서 등급이 올라가면 같은 worktree·탭에서 `bash rd-workflow/scripts/rd light upgrade --to <standard|full> --source-fr <경로|->` 를 실행합니다. 브랜치 이름이 `fr/<slug>` 로 바뀌고 작업 상태가 생깁니다. 미커밋 변경은 그대로입니다. 원격에 없는 일반 커밋이 줄기에서 닿으면 아무것도 바꾸지 않고 멈춥니다.
- `standard`: `/small-task-implement` 의 「light 줄기에서 상향한 작업」 이어받기로 갑니다.
- `full`: REQUEST 를 쓰고 `## Risk Tier` 이력에 `light → full` 을 적은 뒤 `/request-to-reviewed-plan` 으로 갑니다. spec/plan review 가 끝날 때까지 구현을 더 하지 않습니다.
- 이미 기본 브랜치에 반영한 줄기는 상향하지 않고 [`WORKFLOW.md`](WORKFLOW.md) 「커밋 전 재분류와 상향」 의 「사후 발견」 절차를 따릅니다.

## standard 줄기 체크리스트 (비교 중)

`standard` 작업을 새 탭의 세션 하나가 명령 넷(`start`·`verify`·`review`·`finish`)으로 끝내는 경로입니다. 지금 `standard` 절차([`WORKFLOW.md`](WORKFLOW.md), `/small-task-implement`)와 비교하는 중이므로, **사용자나 호출 세션이 이 경로를 지정했을 때만** 씁니다. 지정이 없으면 기존 절차를 씁니다. `/fr do`·무인 실행·`full` 에는 쓰지 않습니다.

REQUEST·CURRENT_TASK·seal·발행 요청 큐·완료 보고를 쓰지 않습니다. 기록 한 장이 대신합니다. 기본 브랜치에는 작업마다 커밋 하나만 남습니다.

### 시작하는 세션

1. 등급·이유·범위만 한 번 말합니다(시작 보고 9칸은 쓰지 않습니다). 지금 세션에서 하는 네 경우(「light 등급 체크리스트」 0항: 「여기서 해」, 새 탭을 띄울 수 없음, 무인 실행·줄기 안, worktree 를 쓰지 않는 저장소)이면 이 경로를 쓰지 않고 기존 `standard` 절차로 합니다.
2. 기록 한 장을 임시 파일로 씁니다. 대화에서 정한 것은 「결정」 에 사용자 원문으로 적습니다. 「목표」·「완료 기준」·「결정」 이 비면 `start` 가 멈춥니다. 대화에서 정한 것이 없으면 그렇게 적습니다.

   ```markdown
   # <작업 제목>

   - FR: <rd-workflow-workspace/backlog/items/….md | ->

   ## 목표
   ## 완료 기준
   ## 결정
   ## 범위 밖
   ```

   FR 이 여러 건이면 `- FR:` 줄을 건마다 적습니다.
3. `bash rd-workflow/scripts/rd light start <slug> --tier standard --handoff <파일>` 을 실행합니다. 팀 저장소 submodule 의 작업이면 `--repo <submodule 경로>` 를 붙입니다. 감시 등록과 「알림이 오지 않습니다」 줄의 처리는 위 「light 등급 체크리스트」 0항과 같습니다. 그 뒤 이 세션은 바로 다음 요청을 받습니다.

### 새 탭의 세션

기록은 `rd-workflow-workspace/.lifecycle/handoff.md` 입니다. git 이 무시하므로 고쳐도 커밋할 것이 생기지 않습니다. 명령은 모두 이 worktree 의 맨 위 폴더에서 실행합니다.

1. 기록을 읽고 구현해 커밋합니다. 커밋은 여러 개여도 됩니다. 마감이 하나로 합칩니다. `--repo` 작업은 그 submodule 안에서 커밋하고 바깥 저장소에는 커밋하지 않습니다. `full` 신호가 새로 보이면 바로 알리고 아래 「올리기」 로 갑니다.
2. `bash rd-workflow/scripts/rd light verify -- <검증 명령>` — 통과한 커밋을 기록합니다. `verify_record.sh` 로 감싸지 않습니다(추적 파일을 바꿉니다).
3. 기록의 「변경 내용」 에 요약, 돌린 검증과 결과, 「맞닿은 곳」 목록, 「요청에 없이 지우거나 바꾼 것」(`PR_TEMPLATE.md` 의 같은 항목)을 씁니다. 검증 명령에 비밀값을 넘겼으면 그 값은 적지 않습니다(`verify` 는 명령을 기록하지 않습니다). 이 절이 리뷰어가 읽는 PR 본문이고, PR 을 여는 저장소에서는 실제 PR 본문입니다. 안의 제목은 `###` 부터 씁니다.
4. `bash rd-workflow/scripts/rd light review` — 다른 모델의 최종 리뷰를 끝까지 돌립니다.
   - 종료 코드 5: 변경이 `standard` 기준보다 큽니다(폴더 3개 이상, 파일 15개 초과, 600줄 초과, 데이터 형식·공개 인터페이스 파일. 기록·생성 파일은 세지 않음). `full` 로 올리거나, 올리지 않을 이유를 `--keep-standard "<이유>"` 로 적고 이어 갑니다.
   - 이의가 남으면 고쳐 커밋하고 다시 검증한 뒤, 출력이 알려 준 파일에 답(`- F1 — 수용. …`)을 쓰고 같은 명령을 다시 실행합니다. 이의에 답하는 규칙은 [`FILE_BASED_REVIEW_PIPELINE.md`](FILE_BASED_REVIEW_PIPELINE.md) 「턴 규칙」 과 같습니다.
   - 사용자에게 묻는 것은 요구사항·범위가 바뀌는 선택과 턴 한도뿐입니다. 답을 받으면 `--decision "<결정>"`, 사용자가 이의를 덮기로 했으면 `--override "<사람> — <한 말>"`, 턴을 늘리면 `--extend-turns <N>` 을 붙입니다.
5. `bash rd-workflow/scripts/rd light finish` — 리뷰한 코드와 지금 코드를 대조하고, 코드·기록·FR 완료 처리를 커밋 하나로 반영하고 push 합니다. 멈추면 출력의 안내를 따라 같은 명령을 다시 실행합니다.
   - 리뷰 뒤 코드를 고쳤거나 충돌을 풀었으면 거부합니다. 2~4항을 다시 합니다. 기본 브랜치가 충돌 없이 움직인 것만으로는 다시 리뷰하지 않습니다.
   - 종료 코드 10: `publish_approval` 설정상 사용자 승인이 필요합니다. 이 탭에서 묻고, 승인하면 `--approved` 를 붙여 다시 실행합니다.
   - 배포·삭제·발송처럼 되돌리기 어려운 실행은 [`WORKFLOW.md`](WORKFLOW.md) 「되돌리기 어려운 실행 — 등급과 별개」 를 따릅니다.
   - 직접 설치 PR 저장소(`archive_publish: pr`)와 `--repo` 작업은 병합하지 않고 PR 을 엽니다. 수정 요청이 오면 이 탭에서 고쳐 2~5항을 다시 하면 같은 PR 에 커밋 하나가 더해집니다.
6. 마지막 응답에 반영한 커밋이나 PR 주소, 리뷰의 `범위 밖:` 줄과 FR 등록 추천을 적습니다. 탭·worktree·브랜치 정리는 원래 세션의 `rd task list` 가 합니다.

### 남는 것

| 무엇 | 어디 |
|---|---|
| 기록(목표·완료 기준·결정·리뷰 결과·걸린 시간) | `rd-workflow-workspace/records/<시각>-<slug>.md` — 마감 커밋에 들어갑니다. `--repo` 작업은 커밋하지 않고 아래 폴더에만 둡니다 |
| 리뷰 턴 전체와 기록의 사본 | 기본 체크아웃의 `rd-workflow-workspace/.lifecycle/light/<시각>-<slug>/` (이 컴퓨터에만) |
| 단계별 시각 | `<git common dir>/rd-workflow/light-events.tsv` |

`--repo` 작업의 FR 은 마감이 바꾸지 않습니다. PR 이 병합되면 `rd task list` 가 완료 처리 명령을 보입니다.

### 올리기

`bash rd-workflow/scripts/rd light upgrade --to full --source-fr <경로|->` 을 실행합니다. 그때까지의 기록과 리뷰 세션을 먼저 사본으로 남기고, 같은 worktree·탭에서 이어 갑니다. 기존 `standard` 절차로 바꾸려면 `--to standard` 입니다. 그 뒤는 위 「상향」 과 같습니다. `--repo` 작업은 자동으로 올리지 않고 명령만 보입니다.
