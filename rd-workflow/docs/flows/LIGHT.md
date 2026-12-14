# Light (light 등급 절차)

이 문서는 `light` 등급 작업의 순서 정본입니다. 2026-12-11 에 `WORKFLOW.md` 에서 옮겼습니다. 등급 판정·시작 계약·재분류는 [`WORKFLOW.md`](WORKFLOW.md) 에 있습니다.

| 상황 | 읽을 절 |
|---|---|
| 지금 세션이 `light` 로 판정했다 — 여기서 할지 새 줄기에서 할지 묻기부터 커밋·push 까지 | 「light 등급 체크리스트」 |
| `rd light start` 가 띄운 줄기 세션이다(브랜치 `light/<slug>`) — `rd light finish`·상향 | 「light 줄기 체크리스트」 |

## light 등급 체크리스트

0. **어디서 할지 묻기** — 시작 계약 확인보다 먼저 `bash rd-workflow/scripts/rd light check` 를 실행합니다. 이 명령은 아무것도 바꾸지 않습니다.
   - `ask` 이면 선택 창으로 「여기서 진행 / 새 줄기」 를 한 번 묻고, 답을 받기 전에는 시작하지 않습니다. 요청에 「여기서」「새 줄기로」 같은 답이 이미 있으면 묻지 않고 그 답을 따릅니다. 고칠 파일이 submodule 안이어도 같습니다.
   - `here<TAB><사유>` 이면 묻지 않고 아래 1항부터 진행합니다. 사유는 이미 줄기 안인 세션, autopilot·무인 실행, 새 세션을 자동으로 띄울 수 없는 환경, git 2.40 미만입니다.
   - 「새 줄기」 이면 요청 원문과 확정 결정, Source FR(없으면 `-`)을 인계 파일에 적고 `bash rd-workflow/scripts/rd light start <slug> --handoff <파일>` 을 실행합니다. 줄기를 Codex 로 돌리려면 `--agent codex` 를 붙입니다. 붙이지 않으면 promote 와 같은 순서(`RD_SESSION_AGENT` → `models.json` 의 `session.agent` → `claude`)로 정합니다([`PROMOTE.md`](PROMOTE.md) 「줄기 실행 AI」). 새 세션이 아래 「light 줄기 체크리스트」 로 일합니다. 이 세션은 바로 다음 요청을 받습니다. 기동 결과가 `ok` 가 아니면 출력의 안내를 따릅니다.
   - 「여기서 진행」 이면 아래 1항부터 지금과 같습니다.
1. 시작 계약 5항([`WORKFLOW.md`](WORKFLOW.md) 「시작 계약 (`light`·`standard` 공통)」) 확인 → 그 직후 시작 보고 블록 1회. 필드는 [`WORKFLOW.md`](WORKFLOW.md) 위험 등급 절의 정본 목록을 그대로 상속하고(`실행 모드` 포함), `light` 는 여기에 `baseline HEAD` 만 덧붙입니다 — 블록에만 남기고 파일에는 아직 쓰지 않습니다. `light` 에서 값이 갈리는 필드는 `push 예정` 뿐입니다: 원격 모드면 synchronized 는 "커밋 직후 push", ahead 가 전부 FR 등록 커밋이면 `start_preflight.sh` 의 자동 채택 문구 그대로, 그 외 ahead 는 "보류(미push 커밋 N개)", 사용자가 채택을 명시했으면 "커밋 직후 push(ahead N개 채택)" 로 적고, 로컬 전용 모드는 `없음` 으로 적습니다.
2. 구현 → 고친 영역 검증.
3. 커밋 전 재분류 — `bash rd-workflow/scripts/rd pr light-check` 를 실행하고 결과 줄(`standard 로 상향 — …` / `light 유지 — …` / `반영 대상 없음`)을 시작 보고·종료 보고와 tier-log 근거 신호에 옮깁니다. 종료 코드 3 이면 상향이므로 [`WORKFLOW.md`](WORKFLOW.md) 「커밋 전 재분류와 상향」 의 상향 절차로 갑니다. → tier-log 에 확정 행 1개 append(최종 등급 `light`, 변경 파일 요약). 상향이면 그 절차로(행은 `standard` / `light → standard` 로 append).
4. 기존 FR 이 있으면 done 처리(인덱스 행 삭제 + 상세 `status: done`).
5. 커밋 1회(한국어 한 줄 요약) → 원격 모드면 push(`push 예정` 이 보류였고 채택이 없으면 push 하지 않고 "미push" 로 보고). push 가 성공했고 FR 상세의 `github-issue` 가 `-` 가 아니면 `issue_queue.sh close-fr <상세> --commit-url "$(issue_queue.sh commit-url <sha>)"` 를 부릅니다. 실패해도 마감은 유지하고 종료 보고에 적습니다. → 종료 보고 블록.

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
5. push 가 성공했고 FR 상세의 `github-issue` 가 `-` 가 아니면 위 체크리스트 5항대로 Issue 를 닫습니다. → 종료 보고 블록.
6. 탭·worktree·브랜치 정리는 원래 세션의 `rd task list` 가 합니다(반영과 push 가 끝난 줄기만). 마지막 응답에 정리 명령을 적지 않습니다.

**상향**: 재분류에서 등급이 올라가면 같은 worktree·탭에서 `bash rd-workflow/scripts/rd light upgrade --to <standard|full> --source-fr <경로|->` 를 실행합니다. 브랜치 이름이 `fr/<slug>` 로 바뀌고 작업 상태가 생깁니다. 미커밋 변경은 그대로입니다. 원격에 없는 일반 커밋이 줄기에서 닿으면 아무것도 바꾸지 않고 멈춥니다.
- `standard`: `/small-task-implement` 의 「light 줄기에서 상향한 작업」 이어받기로 갑니다.
- `full`: REQUEST 를 쓰고 `## Risk Tier` 이력에 `light → full` 을 적은 뒤 `/request-to-reviewed-plan` 으로 갑니다. spec/plan review 가 끝날 때까지 구현을 더 하지 않습니다.
- 이미 기본 브랜치에 반영한 줄기는 상향하지 않고 [`WORKFLOW.md`](WORKFLOW.md) 「커밋 전 재분류와 상향」 의 「사후 발견」 절차를 따릅니다.
