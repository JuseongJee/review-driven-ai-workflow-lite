# Publish Rules (발행 규칙)

리뷰 종결(seal) 뒤 발행까지의 승인 주체와 순서의 정본이다. 2026-12-09 에 `AUTONOMY.md` 에서 옮겼다. 자율 실행 공용 규칙(절대 멈추지 않는다·중단 조건)은 [`rd-workflow/docs/flows/AUTONOMY.md`](AUTONOMY.md) 에 있고, 이 문서의 「중단 조건 N」 은 그 문서 「중단 조건」 절의 번호다.

## 상황 색인

지금 상황에 맞는 절만 찾아 읽는다.

| 상황 | 읽을 절 |
|---|---|
| final diff review 가 종결됐다(`rd review converged` 가 `converged`) — seal·`아카이브 보류`·기록 커밋 | 「seal 직후 — 묻지 않고 하는 단계」 |
| `아카이브 보류` 의 순서와 `rd publish` 종료 코드별 행동, 외부 검증 대기, `--allow-status-mismatch` | 「`아카이브 보류` — 리뷰 종결과 발행 사이」 |
| submodule 팀 저장소 반영(`rd pr open`)이 있다, 또는 `archive_publish: pr` 이다 | 「팀 저장소 반영과 직접 설치 PR 발행」(승인), 순서와 명령은 [`TEAM_PR.md`](TEAM_PR.md) |
| 누가 발행을 승인하는지 정해야 한다(`publish_approval`) | 「발행 승인 주체」 |
| 호출 세션이 띄운 작업이다 — `rd publish request`·`wait`·`run`, 부분 완료·발행 중 복구, 중복 거절(종료 코드 1), 감시 없음 경고(종료 코드 5), 우회 옵션 | 「호출 세션 허가」 |
| `rd publish request`·`wait` 가 종료 코드 12 를 냈다(`auto`) — 뒤이은 `archive.sh --auto-publish` 가 「자동 발행 자격이 없습니다」 또는 「자동 발행 자격을 확인한 뒤 … 멈춥니다」 로 멈춘 경우 포함 | 「묻지 않고 발행」·「묻는 대신 보고」. 멈췄으면 「묻지 않고 발행」 의 마지막 항목(사유를 보이고 사용자 승인을 묻는다)과 「승인 질문의 표시값」, 승인 뒤 다시 실행하는 방법은 「`아카이브 보류` — 리뷰 종결과 발행 사이」 의 종료 코드별 행동 |
| 종료 코드 10·11 을 받았다 | 「사용자 승인」·「승인 질문의 표시값」 |
| 작업을 띄운 호출 세션이다 — `rd watch register`, `[rd-watch]` 글, 띄운 작업의 멈춤·답 대기·대화 길이(`STREAM`·`CTX`), `rd publish watch`·`next`, 발행을 마친 작업의 탭 정리(`rd publish tidy`) | 「호출 세션의 몫」 |
| 호출 세션이 Codex 처럼 Claude Code 가 아닌 AI 다 — 알림 통로와 글의 형식, 샌드박스 밖 실행, 백그라운드로 둘 수 없는 명령 | 「호출 세션의 몫」 의 「Claude Code 가 아닌 호출 세션」 |
| 작업 세션에 백그라운드 실행이 없다(Codex 등) — `rd publish wait` 를 기다리는 방법 | 「`아카이브 보류` — 리뷰 종결과 발행 사이」 의 「백그라운드 실행이 없는 세션」 |
| seal 이 거부됐다 / `review-head-oid` 가 없는 세션이다 | 「seal 거부와 재리뷰」·「legacy 세션」 |

## seal 직후 — 묻지 않고 하는 단계

- spec/plan 구간의 Status 전이(`대기 중` → `spec/plan 작성 중` → `spec/plan review 대기` → `구현 대기` → `구현 중`)는 `request-to-reviewed-plan`·`implement-reviewed-plan` SKILL.md 의 절차대로 **묻지 않고 진행한다.** `아카이브 보류` 전이와 마찬가지로 되돌릴 수 있는 로컬 작업이다. 구현 착수 때 spec/plan review 종결 증거(`## Notes` 의 종결 기록과 현재 spec/plan 해시 비교)가 무효이면 그 skill 이 구현 없이 중단하고 재리뷰를 안내한다. 기록만 없는 기존 작업에 한해 사용자가 "리뷰 이후 spec/plan 이 바뀌지 않았다" 를 확인하면 진행할 수 있으며, 이 확인은 사람만 내릴 수 있는 판단이므로 자율 모드가 스스로 하지 않는다(중단 조건 3). 리뷰가 없거나 수렴하지 않았으면 확인으로 대신하지 않고 재리뷰로 보낸다.
- final diff review 가 종결되면(`rd review converged` 가 `converged` 로 판정) `rd review seal <세션 경로>` → `rd task set-status "아카이브 보류"` → archive 기록 커밋(seal 파일 포함) 까지는 **묻지 않고 진행한다.** 이 셋은 되돌릴 수 있는 로컬 작업이다.

## `아카이브 보류` — 리뷰 종결과 발행 사이

`아카이브 보류` 는 canonical Status 10종 중 하나이며, 의미는 「**리뷰 종결·발행 대기**」로 **완료가 아닙니다.** 전이는 `diff review 대기 → 아카이브 보류` 이고, 발행하면 `archive.sh` 가 `대기 중` 으로 되돌립니다. 리뷰 후 변경이 필요해지면 `아카이브 보류 → 구현 중` 으로 되돌아갑니다(그러면 마커의 트리 해시가 어긋나 재리뷰·재seal 없이는 발행할 수 없습니다). 외부 검증을 기다리며 작업물을 커밋해야 할 때는 `아카이브 보류 → 검증 중` 으로 전이합니다.

**외부 검증 대기 절차**: `아카이브 보류` → `검증 중` → 작업물 커밋 → 검증 후 `검증 중` → `diff review 대기` → (보호 트리가 바뀌었으면 재seal) → `아카이브 보류` → 발행. 이미 작성돼 워킹트리에 있던 파일을 그대로 커밋하면 seal 의 보호 트리 해시는 바뀌지 않고, 보호 트리 내용을 바꾸면 재seal 이 필요합니다. `archive.sh` 는 발행 대상 커밋(fr tip, no-fr 은 HEAD)의 task-state Status 가 `아카이브 보류` 가 아니면 merge·push 전에 거부하므로 `검증 중` 같은 대기 상태에서는 발행되지 않습니다. 사람이 이 검사만 건너뛰려면 `--allow-status-mismatch "<사유>"` 를 주며 사유는 `review-skip-audit.log` 에 기록됩니다. 이 플래그는 `--force-skip-review-check` 와 독립이라 서로를 우회하지 않습니다. no-fr 은 metadata cleanup 뒤 push 가 실패하면 HEAD 의 Status 가 `대기 중` 이 되어, 재실행에 두 플래그가 모두 필요합니다(거부 안내가 이 경우를 알려 주며, 쓸지는 사람이 정합니다). 발행 시 락을 `rd task list` 의 지연 정리가 잡고 있으면 `archive.sh` 는 상한(`RD_ARCHIVE_LOCK_WAIT_MAX`, 기본 60초) 안에서 기다리고, 정리는 발행 대기 표지를 보면 남은 행을 양보합니다. 리뷰 세션 종결 뒤 커밋 게이트는 Status `구현 중`·`검증 중` 의 커밋을 허용하고 그 밖의 Status 는 종전대로 막습니다.

**정상 경로의 순서가 계약입니다 — 리뷰 종결 → seal → 상태 전이 → 기록 커밋 → 발행.**

| # | 행위 | 게이트 판정 |
|---|---|---|
| 1 | final diff review 종결 — `rd review converged` 가 `converged` | — |
| 2 | `bash rd-workflow/scripts/rd review seal <세션>` — 종결 마커 생성 (워킹트리) | — |
| 3 | `bash rd-workflow/scripts/rd task set-status "아카이브 보류"` | — |
| 4 | 마커 + archive content commit (REQUEST 아카이브·FR done·completion report — 내용은 `WORKFLOW.md` 「REQUEST 아카이브」 절) | 보류 상태이고 변경이 전부 워크플로 기록 경로 안이면 **통과** |
| 5 | `bash rd-workflow/scripts/rd publish request` → 아래 종료 코드별 행동(발행은 `archive.sh`) | 마커 strict 검증 통과 시 발행 |

5번의 종료 코드별 행동입니다(승인 주체는 아래 「발행 승인 주체」).

| 명령 | 종료 코드 | 다음 행동 |
|---|---|---|
| `rd publish request` | 0 | `rd publish wait` 를 백그라운드로 실행해 허가를 기다립니다 |
| `rd publish request` | 10 | 사용자 승인 뒤 `bash rd-workflow/scripts/lifecycle/archive.sh`(우회는 사유와 함께) |
| `rd publish request`·`wait` | 11 | 사용자 승인 뒤 `rd publish approve <slug>` → `rd publish run`(저장된 우회는 큐가 넘김) |
| `rd publish request`·`wait` | 12 | 묻지 않고 `bash rd-workflow/scripts/lifecycle/archive.sh --auto-publish`, 마친 뒤 결과 보고 |
| `rd publish wait` | 0 | 출력의 상태를 봅니다. 「허가됨」 이면 `rd publish run`, 「사용자 승인 대상」 이면 사용자 승인 뒤 `rd publish approve <slug>` → `rd publish run`, 그 밖(취소·실패 등)은 출력된 사유를 사용자에게 알립니다 |
| `rd publish wait` | 5 | 감시 없음 경고를 사용자에게 알리고 `rd publish wait` 를 다시 백그라운드로 |
| `rd publish wait` | 4 | 대기 시간 초과를 사용자에게 알립니다 |

**백그라운드 실행이 없는 세션**: 이 문서의 「백그라운드로 실행」 은 명령을 띄워 두고 끝나면 알림을 받는 실행(Claude Code 는 Bash 도구의 `run_in_background`)입니다. 그런 실행이 없는 AI(Codex 등)는 `rd publish wait` 를 그 자리에서 실행하고 같은 턴 안에서 끝날 때까지 기다립니다. 명령이 실행 중인 채 도구가 돌아오면(Codex 는 약 30초 뒤 세션 번호와 함께 돌아옵니다) 그 실행을 계속 기다리고, `wait` 를 새로 실행하지 않습니다. `&`·`nohup` 으로 떼어 놓지 않습니다. 떼어 놓은 프로세스는 도구 호출이 끝나면 함께 끝나 허가를 받지 못합니다. `wait` 가 끝나면 위 표대로 합니다(기본 3600초 뒤 종료 코드 4). 2026-12-13 에 codex-cli 0.177.4(`codex exec`, `sandbox_mode = "workspace-write"`)로 잰 결과입니다. 대화형 Codex 에서 턴이 끝난 뒤에도 실행 중인 명령이 살아남는지는 재지 않았으므로, 턴을 끝내기 전에 `wait` 가 끝나기를 기다립니다.

`archive.sh --auto-publish` 는 발행 락 안에서 묻지 않고 발행할 자격을 다시 보고, 자격이 없으면 아무것도 바꾸지 않고 「자동 발행 자격이 없습니다」 로 멈춥니다. 그때는 사유를 보이고 사용자 승인을 받은 뒤 옵션 없이 다시 실행합니다.

- 마커와 상태 전이가 **커밋 앞에** 오는 것이 핵심입니다. 게이트는 워킹트리의 task-state 를 읽으므로 상태 전이가 커밋 없이 즉시 반영되고, 순서를 뒤집어 「기록 커밋 후 보류 전이」로 적으면 보류 상태에서만 통과하는 커밋을 보류 전에 하려는 **진입 불가 순환**이 됩니다.
- 4번 커밋 이후에야 마커가 발행 게이트의 판정 대상 commit 에 들어갑니다 — 워킹트리에만 있는 seal 로는 발행하지 못합니다 (판정 대상 commit 의 정의는 `FILE_BASED_REVIEW_PIPELINE.md`).
- 현재 상태에서 무엇을 해야 하는지는 `bash rd-workflow/scripts/rd task status` 가 안내합니다 (seal 이 커밋되었으면 `발행`, 워킹트리에만 있으면 `커밋하세요`, 없거나 무효면 사유별 복구 안내).
- 4번 커밋에서 게이트가 보는 대상은 index 만이 아니라 **index ∪ 워킹트리(추적 파일)** 입니다. `git commit -a`·`git commit <경로>` 도 같은 제한을 받으며, 보류 상태에서 기록 경로 밖의 파일이 수정되어 있기만 해도 막힙니다 — 코드 변경이 필요해진 것이므로 `rd task set-status "구현 중"` 으로 되돌린 뒤 재리뷰합니다.
- 5번에서 `archive.sh` 는 fr 브랜치가 없는(no-fr) 운용일 때 **발행 대상 commit 을 확정한 뒤 tag 를 만들기 전에** 마커가 승인한 보호 트리 해시와 한 번 더 대조합니다. precheck 이후 HEAD 가 전진해 미검토 코드가 발행되는 창을 닫기 위함이며, 어긋나면 되돌리거나 재리뷰(`prepare_review_pipeline.sh diff` → `rd review seal`) 후 다시 실행하라고 안내하고 중단합니다. fr 모드는 merge 이후 구간을 보는 기존 두 검사가 같은 창을 이미 닫습니다.

## 팀 저장소 반영과 직접 설치 PR 발행

- **팀 저장소 반영(`rd pr open`)**: 기록 커밋 뒤, 반영 방식 `pr`·`push` 인 submodule 이 있으면 발행 앞에 `rd pr open` → `PR 검토 중` → `rd pr check --apply` 가 들어간다(정본: [`TEAM_PR.md`](TEAM_PR.md) 「`PR 검토 중` — 팀 저장소 반영」). `pr` 반영은 팀 브랜치를 push 하고 PR 을 만드는 외부 반영이지만, merge 전에는 팀 대상 브랜치가 바뀌지 않아 되돌릴 수 있는 쪽이다. 승인 주체는 발행과 같은 `publish_approval` 이다.
  - `caller` 이고 호출 세션 허가 조건(색인 `caller-id` 있음, `launch=ok`)이면 작업 세션이 묻지 않고 `rd pr open` 을 실행한다. `auto` 이면 호출 세션 유무와 관계없이 묻지 않는다(`rd pr open` 이 origin 을 받은 뒤 원격 기본 브랜치 설정으로 판정한다).
  - `user` 이거나 호출 세션이 없거나 `launch != ok` 이면 `rd pr open` 은 `--approved` 없이는 대상 표만 보이고 종료 코드 10 으로 멈춘다. AI 는 대상 표를 사용자에게 보이고 승인을 받은 뒤에만 `--approved` 를 붙인다.
  - `push` 반영은 `publish_approval` 과 무관하게 항상 사용자 승인 뒤 `--approve-push` 로만 실행한다.
  - `rd pr check --apply`(포인터 이동)는 승인이 필요 없는 로컬 작업이다. 발행은 이어서 위 승인 경로를 따른다.
  - merge 는 팀이 하므로 `PR 검토 중` 에서 자율 모드는 merge 를 기다린다. 수정 요청·닫힘은 사람이 정한다(`rd pr check` 는 안내만 한다).
- **직접 설치 PR 발행(`archive_publish: pr`)**: 승인 대상은 원격 fr 브랜치 push 와 PR 생성까지다. merge 뒤 `rd pr check --apply`(태그 push·원격 fr 브랜치 삭제)는 이미 merge 된 결과의 기록이라 승인 없이 실행한다(정본: [`TEAM_PR.md`](TEAM_PR.md) 「직접 설치 PR 발행 — `archive_publish: pr`」).

## 발행 승인 주체

- **발행 승인 주체는 `rd-workflow/config/workflow.json` 의 `publish_approval` 이 정한다.** 값은 `caller`(기본 — 키·파일 없음 포함), `user`, `auto` 이고, 허용 밖 값·파싱 실패는 `user` 로 보고 경고한다. 승인(허가) 전에는 `archive.sh` 를 호출하지 않는다. 허가 이후의 merge·tag·push 만 중단 조건 6의 예외 ①(정규 archive lifecycle)에 포함된다.
  - `auto` 는 프로젝트 소유자가 발행을 미리 승인해 둔 값이다. 작업 쪽 설정과 함께 **발행이 향하는 기본 브랜치의 공개된 끝**(원격 모드 `origin/<기본 브랜치>`, 로컬 전용은 로컬 기본 브랜치)의 설정도 `auto` 여야 인정한다. 발행할 작업이 스스로 켤 수 없다. 켜는 방법은 기본 브랜치에 `"publish_approval": "auto"` 를 커밋하고 push 하는 것이고, 끄면 진행 중인 작업에도 곧바로 적용된다.
  - `auto` 이고 호출 세션이 있는 작업은 `caller` 와 같이 큐를 거친다(아래 호출 세션 허가).

## 호출 세션 허가

`caller` 이고 promote 가 호출 세션을 기록한 작업(색인 `caller-id` 있음, `launch=ok`): 기록 커밋 뒤 `bash rd-workflow/scripts/rd publish request` 로 발행 요청 큐에 넣고, `rd publish wait` 를 백그라운드로 실행해 허가를 기다린다(백그라운드 실행이 없는 세션은 「`아카이브 보류` — 리뷰 종결과 발행 사이」 의 「백그라운드 실행이 없는 세션」). 허가되면 `rd publish run` 으로 발행한다(`archive.sh` 를 직접 부르지 않는다). 사용자에게 묻지 않는다.

### 발행이 끝나지 않았을 때

- 결과가 「부분 완료」 면 같은 `rd publish run` 으로 복구하고, 「발행 중」 으로 멈췄으면 `rd publish recover` 로 판정한다.
- 작업 worktree 가 지워진 「부분 완료」 는 `run` 으로 이어 갈 수 없으므로 `rd publish recover <slug>` 가 발행 여부를 다시 판정한다(발행됐으면 성공으로 바꾸고 허가 슬롯을 푼다).
- 발행되지 않았고 발행하지 않기로 했으면 `rd publish cancel <slug>` 로 취소한다. 그 작업이 기본 브랜치에 병합된 채 push 되지 않았으면 cancel 은 슬롯을 풀지 않는다(풀면 다음 발행이 그 병합까지 push 한다). 발행을 마칠지 버릴지 사용자에게 묻는다.
- 마치기로 했으면 `recover`·`cancel` 이 출력한 다음 행동을 따른다. 대개 fr 브랜치로 worktree 를 다시 만들고(`git worktree add <요청의 worktree 경로> fr/<slug>`) 그 worktree 에서 `rd publish run` 으로 잇는다 — 남은 병합·tag·push 는 `archive.sh` 가 마친다. 디렉터리만 지워지고 그 경로가 git 에 worktree 로 등록돼 남았으면 `worktree add` 가 거부하므로, 큐는 정리 명령을 내지 않고 `git worktree list` 로 확인해 등록을 정리한 뒤 `recover` 를 다시 실행하라고 안내한다(정리 방법은 그 경로와 다른 worktree 의 상태에 따라 사람이 정한다).
- 버리기로 했으면 기본 브랜치에서 그 병합을 되돌린 뒤 `cancel` 을 다시 실행한다.
- 상태는 `rd publish status` 로 본다.

### 중복 확인

원격 모드에서 `rd publish request` 는 큐에 넣기 전, 사용자 승인 경로(종료 코드 10)를 판정하기 전에 같은 작업의 다른 구현을 확인합니다. 거절 사유는 원격 기본 브랜치의 FR `done`·`awaiting-merge`(구현을 마치고 PR 머지 대기), 이 작업에 없는 같은 slug 의 원격 태그, 같은 slug 의 다른 원격 `fr/` 브랜치입니다. 거절은 종료 코드 1 이고 큐에 넣지 않습니다. 다른 slug 로 같은 FR 이 진행 중이면 경고만 내고 요청을 이어 갑니다.

조사가 시간 상한(`RD_DUP_CHECK_TIMEOUT`, 기본 30초)에 걸리면 한 번 다시 시도합니다(`원격 중복 확인이 시간 상한에 걸려 한 번 다시 시도합니다(…)`). 그 밖의 조사 실패(인증·주소 오류 등)는 다시 시도하지 않습니다. 끝내 조사하지 못하면 경고를 내고 요청을 이어 가되, 요청 파일에 확인하지 못한 사유(`dup-unverified`)를 남깁니다. `rd publish next`·`approve` 는 그 요청을 허가할 때 사유를 경고 줄(`경고: 원격 중복 확인을 하지 못한 요청입니다(…)`)로 보이고 호출 세션은 그 줄을 허가 보고에 옮겨 사용자에게 알립니다. 큐 경유 발행에서도 `archive.sh` 가 중복 확인을 다시 합니다(다른 구현이 있으면 발행하지 않습니다). 요청 때 확인을 마친 요청은 `archive.sh` 가 다시 확인하지 않습니다.

### 감시 없음 경고

호출 세션의 감시(`rd publish watch`, `/fr do` 감시, 공유 데몬의 훑기)는 도는 동안 큐에 생존 표시를 남긴다. 표시가 없거나 5분(`RD_PQ_WATCH_STALE`, 초) 넘게 갱신되지 않으면 감시가 없는 것으로 본다.

- `rd publish request` 는 요청을 넣은 뒤 「경고: 호출 세션의 감시가 없습니다」 줄을 낸다. 종료 코드는 0 그대로다.
- `rd publish wait` 는 같은 경고를 내고 종료 코드 5 로 바로 끝난다. 요청은 큐에 「요청됨」 그대로 남는다.
- 작업 세션은 경고를 받으면 사용자에게 알린다. 알릴 내용: 작업 slug, 「호출 세션의 발행 감시가 꺼져 있어 발행 허가가 나지 않습니다 — 호출 세션에서 감시를 다시 띄워 주십시오」, 경고 줄 원문.
- 종료 코드 5 를 받으면 알린 뒤 `rd publish wait` 를 다시 백그라운드로 실행한다(백그라운드 실행이 없는 세션은 같은 「백그라운드 실행이 없는 세션」 대로 그 자리에서 기다린다). 같은 감시 공백은 한 번만 알리므로 다시 띄운 `wait` 는 감시가 돌아와 허가할 때까지 기다린다. 감시가 돌아왔다가 다시 끊기면 `wait` 가 또 종료 코드 5 로 끝난다.

### 우회 옵션

- archive 우회(`--allow-gitlink-drop`, `--force-skip-review-check`)가 필요하면 `rd publish request [--allow-gitlink-drop <사유>] [--force-skip-review-check <사유>] --basis <근거>` 로 옵션과 사유를 붙인다. 큐는 `--allow-status-mismatch` 를 받지 않는다.
- 우회는 사람만 내릴 수 있는 판단이다(중단 조건 3). 자율 모드는 스스로 우회 옵션을 넣지 않고 멈춰 막힌 사유와 선택지를 보고한다.
- 사람이 답하면 AI 가 그 말을 `--basis` 로 옮긴다. 권장 형식은 `user-override` 근거 줄과 같다: `<날짜> <결정한 사람> — "<그 사람이 한 말>"`. 사용자가 작업 세션에 이미 지시한 결정이면 다시 묻지 않고 그 지시를 옮긴다.
- `archive.sh` 는 사유를 `<사유> (근거: <근거>)` 로 합친 값으로 받아 audit 에 남긴다.
- 호출 세션은 `rd publish watch`·`next` 출력에 우회가 보이면 허가 사실과 함께 옵션·사유·근거를 사용자에게 알린다. 사용자는 인용된 근거로 자기 결정인지 확인한다.

## 묻지 않고 발행

`auto` 이고 호출 세션이 없거나(직접 띄운 세션, no-fr 작업 포함) 호출 세션이 사라진 작업: `rd publish request`(대기 중 소실이면 `rd publish wait`)가 자격을 보고 종료 코드 12 와 발행 전 예고(발행 방식, merge, 지금 로컬 기준 미push 커밋 수)를 낸다. 사용자에게 묻지 않고 `archive.sh --auto-publish` 를 실행한다(autopilot (a)·(b) 와 같은 위치). 큐에는 쓰지 않으며, 소실이면 같은 작업의 기존 요청을 취소로 바꾼다.

- 자격: 종결 마커가 `verified=yes`·`closure-reason=reviewer-no-objection`, 다른 작업이 허가 슬롯을 쥐지 않음, 기본 브랜치에 리뷰가 보지 않은 미push 커밋 없음(FR 등록 커밋은 허용, no-fr 은 마커의 `review-base` 이전), 대기 중 소실이면 작업 worktree 가 요청 때 그대로. 하나라도 아니면 「자동 발행하지 않습니다 — <사유>」 와 함께 사용자 승인(10·11)으로 간다.
- 우회(`--allow-gitlink-drop`·`--force-skip-review-check`)가 이번 인자나 저장된 요청에 있으면 자격 검사 없이 사용자 승인(10·11)이다. 우회는 사람만 정한다.
- `archive.sh --auto-publish` 는 발행 락을 잡고 원격을 받은 뒤, 병합 전에 같은 자격(실제로 발행할 마커, `ls-remote` 로 확인한 원격 끝의 설정, 대상 브랜치 고정, 미push 범위)을 다시 보고, 아니면 아무것도 바꾸지 않고 「자동 발행 자격이 없습니다」 로 멈춘다. 자격을 본 뒤 병합 전·병합 직후에 기본 브랜치나 작업 브랜치가 움직였으면 원격에 올리지 않고 「자동 발행 자격을 확인한 뒤 … 멈춥니다」 로 멈춘다. 어느 쪽이든 사유를 보이고 사용자 승인을 묻는다. 기본 브랜치 push 는 확인한 원격 끝을 lease 로 건다.

### 묻는 대신 보고

발행 뒤 응답에 12 의 예고 줄과 `archive.sh` 출력을 그대로 옮긴다. 근거는 그 실행의 출력뿐이다.

- 성공: `archive: push 완료 — …`(실제로 올라간 범위와 커밋 수)와 `archive: 완료. tag=…` 또는 `archive: core 완료 (정리 잔여 있음). tag=…`(정리 잔여 줄 포함). 로컬 전용은 push 줄이 없다는 사실을 적는다.
- PR 발행: 원격 fr 브랜치 줄과 `archive: PR 발행 완료 — <URL>`. 기본 브랜치·tag 는 그대로라고 적는다.
- 실패·부분 실패: 그 전의 push 완료 줄과 마지막 `archive:` 줄들(오류와 그 아래 안내)을 옮기고 그 안내대로 복구한다. 재실행 명령을 따로 지어내지 않는다.

## 사용자 승인

`user` 이거나 호출 세션이 없는 작업(직접 띄운 세션, 자동 기동 실패·미지원)이고 위 묻지 않고 발행에 해당하지 않을 때: `rd publish request` 가 종료 코드 10 으로 이 경로를 알린다. **`archive.sh` 호출 직전에 사용자에게 1회 묻고** 승인 뒤 `archive.sh` 를 실행한다(우회가 필요하면 같은 옵션과 `<사유> (근거: <근거>)` 로 합친 사유를 붙인다). 호출 세션이 사라져 요청이 「사용자 승인 대상」 이 되면(종료 코드 11) 사용자에게 묻고, 승인 뒤 `rd publish approve` → `rd publish run` 으로 진행한다.

### 승인 질문의 표시값

- 사용자 승인 질문에는 실제 효과를 드러낸다. 표시값의 의미는 현행 `archive.sh` 와 일치시킨다 — 지금 확정할 수 있는 것만 확정값으로 적고, 확정할 수 없는 것은 그렇게 적는다.

| 표시 항목 | 확정성 | 비고 |
|---|---|---|
| 변경 요약 | **PR 본문에서 옮김** | 무엇을·왜(`## Summary`)와 되돌리기와 영향 범위(`## 되돌리기와 영향 범위`)를 각 한 줄로, PR 본문 위치(`## PR 본문` 절을 담은 가장 최근 Author 턴 경로)와 함께 적는다. 새로 쓰지 않는다 — PR 본문과 어긋난다. |
| merge 대상 | **확정값 — branch 모드별** | 아래 모드 표 |
| push 대상 | **확정값 — remote 모드별** | 아래 모드 표 |
| tag | **이름 규칙과 예상값**(정확한 ref 아님) | 실제 이름은 merge·metadata cleanup 커밋 뒤 현재 분 시각과 충돌 회피 결과로 정해진다. **정확한 ref 를 약속하지 않는다.** |
| 기본 브랜치 미push 커밋 수 | **확정값 — `archive.sh` 호출 전 기준** | archive 가 새로 만들 merge·cleanup 커밋은 포함하지 않는다. 「이 발행에 얹혀 함께 올라갈, 이미 존재하는 커밋이 몇 개인가」이며, 이 정의를 질문 문구에 밝힌다. |

**모드별 표시값** — 두 축(branch 모드 × remote 모드)이 독립이므로 각각 표시한다.

| 축 | 값 | merge / push 표시 |
|---|---|---|
| branch `fr` | fr 브랜치 있음 | `merge: <fr 브랜치> → <기본 브랜치>` |
| branch `no-fr` | `fr-branch` 가 canonical `null` | **`merge 없음`** — 작업 커밋이 이미 기본 브랜치 위에 있다 |
| remote `remote` | 원격 있음 | `push: origin → refs/heads/<기본 브랜치>` + tag push |
| remote `local-only` | 원격 없음 또는 `--no-remote` | **`push 없음`** |

`local-only` 에서는 「기본 브랜치 미push 커밋 수」도 **`해당 없음`** 으로 표시한다 — 발행할 원격이 없으므로 그 수가 의미를 갖지 않는다.

- 질문 끝에 「승인 전에 변경을 퀴즈나 그림 설명으로 확인할 수 있습니다」 한 줄을 둔다. 기본은 바로 승인이고, 확인은 사용자가 원할 때만 한다.
- `아카이브 보류` 는 「리뷰 종결·발행 대기」이며 **완료가 아니다.** 사용자가 승인을 보류하거나 큐 허가를 기다리면 이 상태와 기록 커밋이 그대로 유지되어 나중에 재개할 수 있고, 이 상태로 세션이 끝나면 완료 보고에 "발행 미완" 으로 남긴다.

## 호출 세션의 몫

작업을 띄운 호출 세션은 먼저 `bash rd-workflow/scripts/rd watch register` 를 실행한다(promote 나 `rd light start` 가 이미 `감시: 공유 데몬에 등록했습니다` 를 냈으면 다시 실행하지 않아도 된다). 종료 코드가 0 이면 공유 데몬이 사건을 `[rd-watch]` 로 시작하는 글로 이 세션 입력에 보내므로 `rd publish watch` 를 걸지 않는다. 그 글은 사용자가 친 글이 아니라 감시 출력이다. 글 아래 줄마다 아래 처리를 그대로 하고, 다시 걸 것은 없다. 같은 결과는 한 번만 처리한다 — `발행 결과 <slug>: <상태>(…) [요청 <seq>]` 줄과 `QUEUE` 줄은 같은 일을 두 형태로 알릴 수 있으므로, slug·요청 번호·상태·사유가 모두 같은 줄은 처음 한 번만 처리하고 요청 번호가 다르면 새 결과로 처리한다. 같은 요청 번호·상태라도 사유가 다르면 새 결과다(부분 완료를 재시도해 다른 이유로 다시 멈춘 경우). 그런 줄이 한 글에 여럿이면 나중 줄이 지금 결과다. 종료 코드가 0 이 아니면 옛 방식으로 `rd publish watch` 를 백그라운드로 두고, 끝나면 출력된 사건을 처리한 뒤 다시 띄운다(백그라운드 실행과 완료 알림이 없는 세션은 아래 「Claude Code 가 아닌 호출 세션」). `rd publish watch` 는 시한 없이 사건이 있을 때만 끝난다(`--timeout <초>` 를 주면 그 시간 뒤 종료 코드 4 로 끝난다). 감시가 끊긴 지 5분이 지나면 작업 세션의 `request`·`wait` 가 감시 없음 경고를 낸다. 요청이 오면 `rd publish next` 로 가장 오래된 요청 하나만 허가한다. 결과·부분 완료·사용자 승인 대상은 사용자에게 알리고, 자동 해소 밖 충돌·발행 실패는 사용자에게 올린다. 요청·허가·결과는 큐 파일로만 주고받고 어느 세션의 입력창에도 글을 넣지 않는다.

### 띄운 작업의 멈춤·답 대기·대화 길이

공유 데몬에 등록한 호출 세션은 발행 사건과 함께 띄운 작업의 `STREAM`·`CTX` 줄도 받습니다. 대상은 이 저장소에서 자동으로 띄운 진행 중 작업입니다(`promote.sh`, `rd light start`, `/fr do`). `promote.sh` 와 `rd light start` 는 기동에 성공하면 호출 세션을 스스로 등록하고, 등록하지 못하면 그 사실을 출력합니다(`promote.sh` 는 `publish_approval` 이 `user` 면 등록하지 않습니다). 다음 경우에는 오지 않습니다.

- Orca 로 띄운 작업: 상태를 읽는 동작이 없어 발행 사건만 옵니다. `rd light start` 로 띄운 작업은 발행 요청 큐를 쓰지 않으므로 아무 알림도 오지 않습니다.
- 등록하지 못해 `rd publish watch` 를 쓰는 호출 세션: 발행 사건만 받습니다.
- `CTX` 만 오지 않는 경우: Claude Code 상태줄에 `NN% NNNk/` 형식의 대화 길이 표시가 없습니다.

`/fr do` 줄기의 줄은 `claude_skills/fr/do.md` 「감시 이벤트 처리」 를 따르고, 그 밖의 작업은 아래 표대로 합니다. 화면은 `bash rd-workflow/scripts/fr_do/stream.sh read <slug>` 로 읽고, 글은 `bash rd-workflow/scripts/fr_do/stream.sh send <slug> "<글>"` 로 보냅니다.

| 줄 | 할 일 |
|---|---|
| `STREAM <slug> idle`·`done` | 화면을 읽습니다. 작업을 마쳤거나 백그라운드 작업·발행 허가(`rd publish wait`)를 기다리면 둡니다. 「Context limit reached」 로 멈췄으면 아래 「압축」 대로 합니다. 그 밖에 멈춰 있으면 사용자에게 화면 요지를 알립니다 |
| `STREAM <slug> blocked` | 승인 창이나 질문 창이 떠 있습니다. 글을 보내지 않고, 그 탭이 답을 기다린다고 사용자에게 알립니다. 승인과 답은 사용자가 그 탭에서 합니다 |
| `STREAM <slug> gone` | 세션이 없어졌습니다. 발행을 마친 작업이면 할 일이 없습니다. 아니면 사용자에게 worktree 경로와 함께 알립니다. 다시 띄울지는 사용자가 정합니다 |
| `STREAM <slug> error` | herdr app 에서만 옵니다. 화면을 읽고 원인을 사용자에게 알립니다. 글을 보내 다시 시작하게 하지 않습니다 |
| `CTX <slug> N% <상태> @<구간>` | 대화 길이가 85% 이상입니다. 발행 중이면 두고, 아니면 아래 「압축」 대로 합니다. 같은 `<구간>` 에는 한 번만 보냅니다 |
| `CTX <slug> N% <상태> 긴급 @<구간>` | 100% 이상입니다. 같은 `<구간>` 에 압축을 이미 보냈으면 다시 보내지 않고 사용자에게 알립니다. 보내지 않았으면 아래 「압축」 대로 합니다 |

**압축**: `/compact` 를 보냅니다. 작업 중이면 지금 턴이 끝난 뒤 압축됩니다. 압축만 하면 작업이 멈춘 채로 남을 수 있으므로, 압축이 끝나 입력을 기다리는데 할 일이 남아 있으면 「이어서 진행하십시오」 를 보냅니다. 압축이 끝나면 보통 `STREAM <slug> idle` 이나 `done` 이 옵니다. 감시 주기(30초) 안에 끝난 압축은 줄이 오지 않을 수 있으므로, 보낸 뒤 3분쯤 지나도 줄이 없으면 화면을 한 번 읽어 확인합니다. `send` 가 종료 코드 9 를 내면 승인·질문 창이 떠 있는 것이므로 `blocked` 와 같이 합니다.

### Claude Code 가 아닌 호출 세션

Codex 처럼 Claude Code 가 아닌 AI 로 호출 세션을 돌릴 때 달라지는 점입니다. 2026-12-13 에 codex-cli 0.172.0·0.177.4(`sandbox_mode = "workspace-write"`)로 잰 결과입니다.

- **알림 통로**: Claude 세션 소켓이 없으므로 herdr pane(통로 `herdr-prompt`)이나 herdr app 터미널(통로 `hc-prompt`) 안에서만 공유 데몬에 등록됩니다. 둘 다 아니면 `rd watch register` 가 종료 코드 4 로 끝납니다.
- **알림 글의 형식**: 두 통로의 사건은 `herdr agent prompt` 나 `hc send` 가 입력창에 넣는 한 줄입니다. 머리(`[rd-watch] <저장소> 감시 사건 N건 — …`)와 사건 줄들이 ` ; `(앞뒤에 공백이 있는 세미콜론)로 이어져 옵니다. ` ; ` 로 나눈 조각 하나가 위의 줄 하나입니다. `QUEUE` 조각 안에서 큐 줄을 나누는 것은 공백 없는 `;` 입니다.
- **작업 중에 온 알림**: Codex 는 입력 대기 중이면 이 글을 새 턴으로 받고, 작업 중이면 진행 중인 턴에 끼워 받습니다. 작업 중에 들어온 `[rd-watch]` 글은 하던 일을 마친 뒤 같은 턴에서 처리합니다. 데몬은 전달을 마친 사건을 다시 보내지 않습니다.
- **샌드박스 밖 실행**: 명령을 샌드박스 안에서 실행하는 AI 는 `.git` 아래 쓰기(커밋, worktree·브랜치 생성, 발행 큐, 작업 색인)와 프로세스 조회(`ps`)가 거부됩니다. 호출 세션이 실행하는 promote, `rd publish next`·`approve`·`tidy`, `rd task list`, 커밋은 샌드박스 밖 실행으로 돌립니다. 승인 창이 뜨면 사용자가 승인합니다. `rd watch register`·`status`·`poke` 는 데몬이 떠 있으면 샌드박스 안에서도 됩니다. 데몬이 꺼져 있으면 「데몬 홈에 쓸 수 없어 데몬을 띄우지 못했습니다」 로 종료 코드 5 가 나오므로 샌드박스 밖에서 다시 실행합니다.
- **백그라운드로 두는 명령**: 백그라운드 실행과 완료 알림이 없는 세션은 `rd publish watch` 를 걸어 둘 수 없습니다. 등록이 0 이 아니면 register 가 낸 줄을 사용자에게 보이고, 원인(herdr·herdr app 밖, 샌드박스)을 없앤 뒤 다시 등록합니다. 끝내 등록하지 못하면 「이 세션은 발행 요청을 자동으로 받지 못합니다 — 요청이 오면 알려 주십시오」 를 알리고, 사용자가 요청할 때 `bash rd-workflow/scripts/rd publish status` 로 큐를 보고 위 처리를 합니다. 그동안 작업 세션은 감시 없음 경고를 냅니다.
- **탭 정리**: 아래 「발행을 마친 작업의 탭 정리」 의 `rd publish tidy <slug>` 를 백그라운드로 둘 수 없으면 `--timeout 60` 을 붙여 그 자리에서 실행합니다. 종료 코드 4 면 「`<slug>` 탭 정리가 남았습니다」 를 알립니다. 남은 정리는 같은 명령을 다시 실행하거나 `rd task list` 로 합니다.

### 발행을 마친 작업의 탭 정리

발행을 마친 작업의 탭·worktree·로컬 브랜치는 기본 체크아웃의 `rd task list --close-tab-only <slug>` 가 정리합니다. 탭을 닫는 조건은 정리 규칙 그대로입니다. 터미널 herdr 는 pane 하나, 탭 안 세션이 모두 입력 대기, 입력창이 빔입니다. herdr app 은 세션이 입력 대기이고 입력창이 빌 때 그 세션의 터미널을 끝냅니다(같은 탭에 나눠 둔 다른 pane 은 남습니다). 호출 세션은 `rd task list` 를 직접 치지 않고 아래 경로로 부릅니다. 기다렸다가 부르는 대상은 herdr 탭을 기록한 작업(색인 `launch-backend=herdr`, `launch-tab` 있음)과 herdr app 으로 띄운 작업(색인 `launch-backend=hc`)이고, 그 밖의 작업은 전처럼 `rd task list` 로 정리합니다.

- `rd publish watch` 를 쓰는 호출 세션: 감시가 `발행 결과 <slug>: 성공` 줄 아래 `탭 정리:` 줄을 냈으면 따로 할 일이 없습니다. 다시 띄운 감시가 작업 세션이 입력 대기가 된 때 정리를 한 번 부르고, 그 결과를 사건으로 내고 끝납니다. 입력 대기가 아니면(작업 중·승인 창·상태 판정 불가) 다음 주기(10초, `RD_PQ_TIDY_POLL`)에 다시 봅니다. 터미널 herdr 는 herdr 가 입력 대기로 보고해도 작업 탭 화면에 선택·승인 창이 떠 있으면 입력 대기가 아닌 것으로 봅니다.
- 공유 데몬에 등록한 호출 세션: `[rd-watch]` 글의 `발행 결과 <slug>: 성공` 줄에 `→ 호출 세션이 bash rd-workflow/scripts/rd publish tidy <slug> 를 백그라운드로 실행` 이 있으면 그대로 실행합니다(정리할 것이 없으면 `→ 없음` 입니다). 감시와 같은 판정으로 기다렸다가 정리를 한 번 부르고 종료 코드 0 으로 끝납니다(`--timeout <초>` 를 넘기면 종료 코드 4). `/fr do` 줄기는 마감의 `close.sh` 가 같은 정리를 하므로 부르지 않아도 되고, 성공 줄도 `→ 없음` 입니다.
  - 빠뜨렸을 때: 성공 줄을 전달한 지 5분(`RD_PQ_TIDY_REMIND`, 초)이 지나도 `rd publish tidy <slug>` 를 실행한 기록이 없으면 `[rd-watch]` 로 `탭 정리 안 됨 <slug>: …` 줄이 한 번 더 옵니다. 줄에 적힌 명령을 실행합니다. 정리가 도는 중이거나 이미 정리된 작업, `/fr do` 줄기에는 오지 않습니다. `rd task list` 가 `정리 보류` 를 냈고 `tidy` 를 실행하지 않았으면 옵니다.
- 세션이 30분(`RD_PQ_TIDY_WAIT`, 초) 안에 입력 대기가 되지 않으면 그때 상태로 한 번 부릅니다.
- 결과는 `탭 정리 <slug>:` 머리줄 아래 그 작업의 `탭 닫음`·`정리됨`·`정리 보류`·`정리 부분 실패` 줄입니다. 사용자에게 알립니다. `정리 보류`·`정리 부분 실패` 면 사유와 재시도 안내를 함께 알리고, 탭을 닫지 못했으면 사용자에게 직접 닫아 달라고 안내합니다. 사유가 승인·질문 창이면 결과에 「질문 창에 답한 뒤 기본 체크아웃에서 `rd task list` 를 다시 실행」 줄이 붙으니 그 줄을 함께 알립니다.

## seal 거부와 재리뷰

- seal 이 「리뷰 종결 후 보호 경로가 변경되었습니다」로 거부되면 그것은 실패가 아니라 정상 판정이다. 재리뷰를 받아 종결시킨 뒤 seal 을 다시 실행한다. 수렴한 `awaiting-user` 세션은 바뀐 내용을 Author 턴으로 쓰고 `--reopen "<사유>"` 로 같은 세션에서 다시 받는다. head 가 고정(pinned)된 세션과 `closed` 세션은 같은 세션으로 다시 받을 수 없으므로 final-diff-review skill 의 「종결된 세션 뒤 재확인」 순서로 새 세션을 만든다 (마커는 4검사를 모두 통과할 때만 교체되고, 실패하면 기존 마커가 보존된다).
- seal 은 세션의 `reviewer_runs.tsv` 실행 기록을 대조한다. 기록이 없거나(`run-missing`) 마지막 리뷰어 턴이 이의 없이 끝났다는 기록이 없으면(`reason-unproven`) 거부한다. 거부되면 seal 이 세션 상태에 맞춰 출력한 명령(수렴한 `awaiting-user` 는 `--reopen`, head 가 고정된 뒤 코드가 바뀐 세션과 `closed` 세션은 새 세션)으로 리뷰어 턴을 다시 받는다. 재리뷰가 `awaiting-author` 로 끝나면 Author 턴을 쓰고 옵션 없이 `run_review_turn.sh` 로 잇는다. 다시 받은 리뷰어 턴이 미해결 이의를 남겨 `awaiting-user` 로 멈췄고 사람이 남은 이의를 덮고 종결하기로 정한 경우에만 `run_review_turn.sh <세션> --override "<결정한 사람> — <그 사람이 한 말>"` 로 종결한다. 이 명령이 SESSION 의 `## Closure Reason` 에 `user-override` 와 `근거:` 줄을 적고 Status 를 `closed` 로 바꾼다. SESSION 을 손으로 고치지 않는다.
  - 이 결정은 중단 조건 3(사람만 내릴 수 있는 판단)이다. 자율 모드는 스스로 `user-override` 를 정하지 않고 `awaiting-user` 로 멈춰 남은 이의와 선택지를 보고한다.
  - 사람이 답하면(예: autopilot 이 멈춘 뒤 사람이 「덮고 종결해」 라고 답함) AI 가 그 말을 `--override` 의 인자로 옮겨 실행한 뒤 seal 한다. 이 경로는 막히지 않는다. 사람이 이의를 덮지 않고 고치기로 정했으면 결정을 반영한 Author 턴을 쓰고 `--decision "<사용자 결정>"` 으로 이어 간다.
  - seal 은 근거 줄이 없으면 거부한다(`override-basis-missing`, `FILE_BASED_REVIEW_PIPELINE.md` 「종결 사유 (Closure Reason)」 절).

## legacy 세션

`--legacy-unverified` 는 자율 진행 대상이 아니다.

- **legacy 의 정의는 기계적이다.** 세션 `SESSION.md` 의 `## Branch Context` 에 `review-head-oid` 가 **없는** 세션이 legacy 다. 사람도 AI 도 "오래된 세션 같다" 로 판단하지 않는다. 이런 세션은 리뷰 당시 커밋이 어디에도 기록되어 있지 않아 일반 `rd review seal` 이 검사 3에서 거부한다.
- 전환 경로는 `bash rd-workflow/scripts/rd review seal --legacy-unverified "<사유>" <세션 경로>` 하나뿐이다. **자율 모드는 이 플래그를 스스로 붙이지 않는다** — 중단 조건 3(사람만 내릴 수 있는 판단)에 해당하므로 사유와 아래 트레이드오프를 보고하고 사용자 결정을 받는다.
- **무엇을 포기하는가:** 이 마커는 **리뷰 당시 트리를 증명하지 않는다.** 종결 이후 코드가 변경되었어도 발행을 막지 못한다. `verified=yes` 마커가 주는 "리뷰된 대상이 그대로 발행된다" 는 보장이 이 세션에 대해서만 사라진다.
- **남는 것:** 사유가 `rd-workflow-workspace/.lifecycle/review-skip-audit.log` 에 append 되고, `archive.sh` 와 `rd task status` **양쪽이 그 마커로 통과할 때마다 경고**를 낸다 — 나중에 다른 사람이 실행해도 차이를 알 수 있다.
- `review-head-oid` 가 **있는** 세션에 이 플래그를 쓰면 거부된다. 검증 가능한 세션을 무검증으로 낮추는 우회로는 없다.
- `--force-skip-review-check` 와 혼동하지 않는다 — 그쪽은 "리뷰를 아예 건너뜀", 이쪽은 "리뷰는 했으나 대상을 증명 못 함" 이다. 둘 다 자율 진행 대상이 아니다.
