## 발행 방법

- 발행은 제품의 발행 요청 큐로 합니다. `.claude/rules/rd-workflow/core.md` 「발행 승인」 과 `rd-workflow/docs/flows/PUBLISH.md` 를 따릅니다. 요약: seal → 기록 커밋 → `bash rd-workflow/scripts/rd publish request` → `rd publish wait` 를 백그라운드로 실행 → 허가되면 `rd publish run`. 사용자에게 발행 승인을 묻지 않습니다(이 작업은 호출 세션이 있는 `caller` 경로입니다).
- `rd publish request`·`wait` 가 종료 코드 10·11 을 내면(사용자 승인 대상) 사용자에게 묻습니다. 11 은 승인 뒤 `rd publish approve` → `rd publish run` 으로 잇고, 10 은 승인 뒤 `archive.sh` 를 실행합니다. `archive.sh --auto-publish` 가 「자동 발행 자격이 없습니다」 나 「자동 발행 자격을 확인한 뒤 … 멈춥니다」 로 멈춰도 그 사유를 보이고 사용자에게 승인을 묻습니다. 그 밖에는 묻지 않습니다.
- `rd publish request`·`wait` 가 종료 코드 12 를 내면(`publish_approval: auto` 의 묻지 않고 발행) 묻지 않고 `bash rd-workflow/scripts/lifecycle/archive.sh --auto-publish` 를 실행합니다. 마감 보고에는 PUBLISH.md 「묻는 대신 보고」 대로 옮깁니다: 12 의 예고 줄, 성공이면 `archive: push 완료 — …` 와 `archive: 완료. tag=…` 또는 `archive: core 완료 (정리 잔여 있음). tag=…`(정리 잔여 줄 포함), PR 방식이면 원격 fr 브랜치 줄과 `archive: PR 발행 완료 — <URL>`(기본 브랜치·tag 는 그대로), 실패·부분 실패면 그 전의 push 완료 줄과 마지막 `archive:` 줄들, 그리고 그 안내가 말한 다음 행동입니다.
- `rd publish request`·`wait` 가 「호출 세션의 감시가 없습니다」 경고를 내면 사용자에게 알립니다. `wait` 가 종료 코드 5 로 끝났으면 알린 뒤 `rd publish wait` 를 다시 백그라운드로 실행합니다(PUBLISH.md 「감시 없음 경고」).
- `archive.sh` 의 자동 해소 대상은 `CURRENT_TASK.md`·`stage_metrics.tsv`·`FUTURE_REQUESTS.md`·`review-seals/verify-evidence`·`task-state` 다섯 파일입니다. `stage_metrics.tsv` 는 기본 브랜치에 파일이 없을 때 줄기끼리 같은 파일을 새로 만든 충돌(add/add)도 행 합집합으로 풉니다. 그 밖의 충돌은 이 줄기가 기본 브랜치를 병합해 풉니다. 호출 세션에 묻지 않습니다(아래 「호출 세션에 보내는 질문」 의 발행 충돌에 들지 않습니다).
  - final diff review 를 열기 전에 `git merge-tree --write-tree <기본 브랜치> HEAD` 로 충돌을 봅니다. 다섯 파일 밖이 충돌하면 먼저 `git merge <기본 브랜치>` 로 풀어 커밋하고 검증한 뒤 리뷰를 엽니다. 리뷰가 병합한 결과를 보므로 재리뷰가 생기지 않습니다.
  - seal 뒤 `rd publish request` 가 「요청할 수 없습니다 — 기본 브랜치(…)와 병합 충돌하는 파일이 있습니다」 로 거절하거나 `rd publish run` 이 같은 충돌로 멈추면, 출력된 안내 순서대로 합니다: `구현 중` 으로 되돌림 → `git merge <기본 브랜치>` 로 풀고 커밋 → 검증과 `verify_record.sh` → 새 final diff review 세션 종결 → `rd review seal` → `아카이브 보류` → 기록 커밋 → 다시 요청. 호출 세션이 같은 충돌로 요청을 거두라고 알리면 `bash rd-workflow/scripts/rd publish cancel` 뒤 같은 순서로 합니다. 병합 뒤의 리뷰 세션은 `--base` 없이 `bash rd-workflow/scripts/prepare_review_pipeline.sh diff` 로 엽니다. 기준이 병합한 기본 브랜치 끝이 되어 이 작업의 변경과 충돌 해소만 봅니다. `--base <이전 리뷰 head>` 로 열면 병합해 들어온 다른 작업의 변경까지 리뷰 대상이 됩니다. 직접 PR 발행처럼 `origin/<기본 브랜치>` 를 병합했어도 같습니다(직접 PR 발행 작업은 `origin/<기본 브랜치>` 쪽 분기점을 기준으로 씁니다).
  - 충돌을 풀 때 기본 브랜치 쪽 변경(먼저 발행된 다른 작업)을 지우지 않습니다.

## 실행 규칙 (반드시 지킵니다)

- 검증·커밋·테스트 등록은 프로젝트 규칙(`AGENTS.md`, 옛 배치면 `CLAUDE.md`)의 검증·커밋 규칙을 따릅니다.
- **오래 걸리는 명령(전체 테스트, 리뷰 턴)은 `run_in_background` 와 로그 파일로 실행하고 `&` 로 직접 분리하지 않습니다.** 백그라운드 명령 끝의 `echo "exit=$?"` 는 알림 종료 코드를 `echo` 의 것으로 만드니 로그의 `exit=` 줄로 판단합니다.
- **마감 때 FR 상태**: 작업 기록을 발행할 때 코드를 담은 PR(팀 저장소 PR 등)이 아직 머지되지 않았거나 PR 없이 로컬에만 두었으면, 기록 커밋의 `rd task fr-done` 전에 FR 마다 `bash rd-workflow/scripts/fr_cmd.sh status <slug> awaiting-merge --note "<PR 주소 또는 사유>"` 를 실행합니다. `done` 이나 `validated` 로 두지 않습니다. 코드가 이 작업의 발행과 함께 기본 브랜치에 들어가면(이 저장소만 고친 작업, 이미 머지된 PR, `archive_publish: pr`) 그대로 `done` 입니다. 마감 보고에 기다리는 PR 주소와 「머지 확인 뒤 `/fr status <slug> done`」 을 담당과 함께 적습니다.
- 시간 의존 단언이 한 번 실패하면 재실행으로 확인하고 보고에 적습니다.
- 테스트는 **임시 저장소와 로컬 bare 원격에서만** 시험합니다. 이 저장소에 시험용 worktree·브랜치를 만들지 않습니다. 새 회귀 단언이 실수를 잡는지 의심되면 변이를 주입해 FAIL 을 확인할 수 있습니다(선택 — `docs/guides/mutation-check.md`).
- **자동 해소 밖 충돌이 없으면 fr 브랜치에 기본 브랜치를 미리 병합하지 않습니다**(seal 의 보호 트리 해시가 깨지고, 다섯 파일의 충돌은 발행 때 `archive.sh` 가 풉니다). 자동 해소 밖 충돌은 「발행 방법」 대로 병합하고 재리뷰·재seal 합니다.
- **리뷰 종결(seal) 뒤에는 `specs/`·`plans/`·`reports/verifications/` 를 고치지 않습니다.** 증거 파일은 `reports/reviews/` 에 둡니다. 마감 검증은 `verify_record.sh` 증거 기록을 거쳐야 `rd review seal` 이 통과합니다.
- **`rd task list` 를 실행하지 않습니다**(지연 정리는 호출 세션 몫). 상태 확인은 `rd task status` 나 `CURRENT_TASK.md` 로 합니다.
- **기본 체크아웃에 쓰기 전에 `MERGE_HEAD` 와 `git status` 를 확인합니다.**
- FR 상세의 설명을 사실로 받지 않습니다. 코드·git·실측으로 먼저 확인하고, 재현이 안 되면 추측으로 고치지 않고 보고합니다.
- 사용자 결정이 필요한 선택은 선택지마다 얻는 것·잃는 것을 풀어 써서 묻습니다(「1안」 같은 기호만으로 묻지 않습니다).
- 다른 세션이 만든 임시 파일·디렉터리·프로세스를 지우거나 멈추지 않습니다. 자기 것만 task ID·PID 로 정리합니다.
- 새로 발견한 별개 결함은 이 작업에 섞지 말고 마감 보고에 FR 후보로 적습니다. FR 로 등록하지 않습니다(등록 여부는 호출 세션이 정합니다). 후보마다 근거(파일:줄·명령 출력·실측, 확인하지 않았으면 「추측」)와 사용자가 겪는 영향을 한 줄로 적습니다.
- rd-workflow 결함 보고(`rd-workflow-workspace/reports/workflow-defects/`)를 만들었으면 `rd-workflow/docs/guides/workflow-defect-reporting.md` 「2. 전달 시작」 을 따릅니다. `workflow.json` 의 `defect_report_auto_publish` 가 `true` 면 그 발행은 사용자에게 묻는 외부 발행 승인이 아닙니다(공개 저장소 대상은 묻습니다).
- 컨텍스트가 80%에 가까우면 `CURRENT_TASK.md` 를 먼저 갱신합니다. 발행 전에 여유가 적으면 `/compact` 를 먼저 합니다.

## 호출 세션에 보내는 질문과 마감 보고

- **호출 세션(메인 체크아웃)의 입력창에 글을 보내지 않습니다.** `herdr agent prompt`·`pane send-text`·`hc send` 로 보내면 사람이 그 창에 치던 글 뒤에 붙어 섞입니다. 대신 아래 파일을 쓰고 턴을 끝내면 호출 세션의 감시가 가져갑니다.
  - 호출 세션이 사용자 없이 정할 수 있는 질문(다른 줄기 소유 파일 수정, 원격 변경 없이 풀리는 발행 충돌, 되돌리기 쉬운 선택): `{REPORTS}/<slug>-question.md`. 선택지마다 얻는 것·잃는 것을 적습니다. 다시 물을 때는 같은 파일을 덮어씁니다. 답은 호출 세션이 이 세션 입력으로 보냅니다. 호출 세션이 대신 답할 수 없는 질문(원격 변경이 필요한 발행 충돌, 사용자가 직접 실행할 명령의 부탁 포함)은 이 경로로 보내지 않고 「사용자에게 직접 묻는 질문」 절을 따릅니다.
  - 마감 보고: `{REPORTS}/<slug>-closing.md`. 행동마다 담당(받는 세션 / 호출 세션 / 사용자)과 발견한 징후(FR 후보)를 적습니다. 이 작업 리뷰 세션들의 `범위 밖:` 줄(드문 환경 지적과 기존 결함의 `— FR 등록 후보` 줄)은 원문 그대로 따로 목록으로 싣습니다. 발견한 징후와 `범위 밖:` 줄마다 FR 등록을 추천하는지와 이유를 붙입니다(`범위 밖:` 줄은 원문 뒤에 덧붙임). 이 세션은 그 항목을 고치지 않고 FR 로 등록하지도 않습니다. 등록 여부는 호출 세션이 정합니다(`workflow.json` 의 `fr_do_auto_register` 에 따라 기준으로 자동 등록하거나 사용자에게 묻습니다).
- 질문·마감 보고 파일을 쓴 뒤 `bash rd-workflow/scripts/rd watch poke` 를 실행합니다. 실패해도 무시합니다. 빠져도 다음 주기 훑기가 파일을 잡습니다.
- 발행 결과는 큐가 호출 세션에 알립니다. 마감 보고는 발행을 마친 뒤 씁니다.
- 이 작업의 worktree·로컬 브랜치와 이 세션의 작업 탭 정리는 호출 세션의 `rd task list` 가 하므로 이 세션은 지우지 않습니다. `archive.sh` 의 정리 잔여 줄(`archive: CLEANUP-PENDING` 블록)은 마감 보고에만 옮깁니다.
- 이 세션이 작업 중에 띄운 탭·세션(예: 다른 저장소 폴더에 `herdr agent start` 나 herdr app 의 `hc run --bg` 로 띄워 수정을 맡긴 탭)은 이 세션이 닫습니다. 호출 세션의 정리는 이 탭을 닫지 않으므로 이 세션이 닫지 않으면 남습니다. 맡긴 결과를 확인한 뒤, 마감 보고를 쓰기 전에 탭마다 아래 순서로 정합니다.
  1. `herdr agent list` 에서 그 에이전트의 `agent_status`·`tab_id` 를 보고, 화면(`herdr agent read <에이전트 이름> --source visible`)과 그 탭의 작업 폴더(`git -C <폴더> status --porcelain`)를 봅니다. herdr app 이면 상태는 `hc get <이름> --json` 의 `status.state`, 화면은 `hc read <이름>` 입니다.
  2. 아래 가운데 하나라도 있으면 닫지 않습니다. 사용자에게 묻는 질문(`blocked` 상태의 선택 창·권한 창, 답을 기다리는 대화 글 질문), 사용자가 그 탭에서 이어 가는 일(이 세션이 보내지 않은 사용자 입력이 화면에 있음, 입력창에 글이 있음, `working` 상태), 커밋하지 않은 변경. 상태·화면·폴더를 읽지 못해 판단할 수 없을 때도 닫지 않습니다. 마감 보고에 탭 이름과 닫지 않은 이유를 적고 담당을 「사용자」 로 둡니다.
  3. 하나도 없으면 `herdr tab close <tab_id>`(herdr app 이면 `hc kill <이름>`)로 닫고, 마감 보고에 닫은 탭 이름을 적습니다.
- 마지막 응답(이 탭)에는 worktree·로컬 브랜치·탭 정리와 `rd task list` 를 적지 않습니다. 사용자가 할 일이 아니고, 정리 잔여는 마감 보고를 받은 호출 세션이 처리합니다. 마감 보고를 쓴 뒤 세션을 끝내도 됩니다.
