# 변경 이력

템플릿을 쓰는 사람이 체감하는 큰 변화만 적습니다. 절 제목은 발행 VERSION 입니다.

- **읽는 법**: 내 프로젝트의 `rd-workflow/VERSION` 값보다 뒤에 있는 절이 `/tpl update` 로 새로 받는 변화입니다. lite 배포본의 VERSION 은 앞에 `lite-` 가 붙습니다. `/tpl update` 는 이 이력을 보여 주지 않으므로 갱신 전후에 이 파일을 직접 엽니다.
- **넣는 것**: 새 skill·명령, 기존 명령·절차의 동작 변경, 설정 키·파일 위치 변경, 마이그레이션이 필요한 변경, 기본값 변경.
- **빼는 것**: 내부 테스트, 리팩터, 템플릿 개발 저장소 전용 도구, 문구 수정.
- lite 배포본에 없는 skill·확장의 변화도 함께 적습니다. lite 에 없는 항목은 「(full)」 로 표시합니다.
- 구조 전환 절차(옛 `ai/` 폴더 등)는 [`MIGRATIONS.md`](MIGRATIONS.md) 에 있습니다.

<!-- 관리 규칙(템플릿 개발 저장소): 발행 전에 마지막 VERSION 이후 완료 보고의 「사용자에게 달라진 것」 절에서 골라 `## 다음 발행` 절에 적습니다. 발행 스크립트가 이 제목을 새 VERSION 으로 바꿉니다. -->

## 2026-12-28-232427

- **재현하지 못한 버그는 고치기 전에 자료를 부탁함**: AI 가 버그를 재현하지 못하면 짐작으로 고치지 않고, 해 본 것과 막힌 곳을 보인 뒤 재현되는 환경·기록(로그·HAR·화면 녹화)·임시 계측 허락 가운데 필요한 것을 부탁하고 답을 기다립니다. 자료를 줄 수 없다고 하면 전처럼 사유를 적고 진행합니다. autopilot 과 `/fr do --headless` 는 기다리지 않고 부탁할 것을 완료 보고에 적습니다. 한 번도 재현하지 못한 간헐 버그는 고치지 않고 보고합니다.
- **리뷰가 같은 원인의 자리를 한 번에 다룸**: 리뷰어는 같은 원인으로 생긴 여러 자리를 이의 하나에 모아 적고, 작성자는 같은 원인을 찾아본 범위를 적고 함께 고칩니다. 일부 자리만 고치면 그 이의는 남은 자리만 적힌 채 열려 있습니다.

## 2026-12-28-192942

- **요청에 없이 지우거나 바꾼 것을 드러냄**: 최종 리뷰가 요청에 없는 기능 삭제, 라이브러리·값 교체, CI·릴리스 절차 변경을 사유와 대조합니다. PR 본문 양식과 종료 보고에 「요청에 없이 지우거나 바꾼 것」 항목이 생겼고, 없으면 `없음` 으로 적습니다.
- **리뷰 세션이 많이 쌓여도 느려지지 않음**: 리뷰 턴을 시작할 때, autopilot 리뷰 턴이 이전 이력을 찾을 때(full), `rd review seal` 이 세션을 닫을 때 세션마다 따로 읽던 것을 필요한 세션만 추려 읽습니다. 세션이 1,000개가 넘는 저장소에서 1분 넘게 걸리던 구간이 몇 초로 줄었습니다. 고르는 세션과 출력은 같습니다.
- **autopilot 병렬 첫 리뷰의 이전 이력**: 지금 리뷰 세션의 요약이 이전 세션의 종결 사유로 리뷰어에게 실리던 문제를 고쳤습니다. (full)

## 2026-12-28-051148

- **발행이 원격 명령 도중의 Ctrl-C 를 놓치지 않음**: 발행·PR 만들기·Issue 닫기가 push 나 원격 조회 도중에 끊기면 다음 저장소의 push, 태그 push, 원격 브랜치 삭제로 가지 않습니다. 이미 올라갔을 수 있는 push 를 「push 실패」 라고 하지 않고, 그 가능성과 다시 실행할 명령을 알립니다. `rd pr open` 은 끝난 저장소의 결과를 기록해, 같은 명령을 다시 실행하면 이어서 끝납니다.
- **작업 시작을 끊으면 바로 멈추고, 같은 명령으로 이어 감**: 착수 표시를 올리는 중에 Ctrl-C 를 누르면 최대 30초 뒤가 아니라 바로 멈춥니다. 같은 명령을 다시 실행하면 세션을 띄우고, 받다 만 submodule 을 다시 받습니다. 이미 세션이 보이거나 `--no-worktree` 작업이면 띄우지 않고 여는 명령을 알립니다. 전에는 「이미 진행 중」 으로 끝났습니다.
- **되돌리기와 무인 재개가 열려 있는 세션을 확인함**: 자동으로 띄우지 못해 손으로 연 세션이나 착수가 끊긴 작업의 세션이 보이면, 되돌리기는 `--force` 없이 지우지 않고 무인 재개는 그 작업을 건너뜁니다. `--no-worktree` 로 착수를 마친 작업은 확인하지 않습니다. 되돌리기를 끊은 뒤 다시 실행했을 때 원격 작업 브랜치가 남아 있으면 확인·삭제 명령을 알립니다.
- **`rd light finish` 를 끊어도 이어서 끝낼 수 있음**: push 나 PR 만들기 도중에 끊으면 그 자리에서 멈추고, 다시 실행하면 이미 올린 커밋과 PR 을 그대로 씁니다.
- **목표 루프의 시작과 마감을 끊을 때**: `rd goal start` 를 끊으면 만들던 브랜치·체크아웃·기록을 되돌려 같은 이름으로 다시 시작할 수 있습니다. `rd goal finish` 는 Ctrl-C 뒤에 push 하지 않습니다.

## 2026-12-27-153407

- **`/fr-do-all` — 남은 FR 을 한 번에 끝까지 처리**: 활성 FR 을 모두 `/fr do` 줄기로 처리하고, 도중에 나온 FR 후보까지 이어서 처리한 뒤 한 번에 보고합니다. 시작할 때마다 후보를 자동 등록할지 한 번 묻고, 그 답이 그 실행 동안 `fr_do_auto_register` 설정보다 우선합니다. 그 뒤에는 묻지 않습니다. 이어서 처리하는 한도는 `fr_do_max_added_rounds`(기본 10회차)와 `fr_do_time_limit_hours`(기본 8시간)입니다. 사용자 승인이 필요한 발행은 대신 승인하지 않고 알린 뒤 기다립니다. 직접 입력할 때만 실행되고, 터미널 herdr 나 herdr app 이 없으면 시작하지 않습니다. `/fr do` 의 동작은 바뀌지 않습니다.

## 2026-12-27-131034

- **`/fr do` 의 추가 회차 상한과 시간 제약을 설정으로**: `workflow.json` 에 `fr_do_max_added_rounds`(기본 `10`)와 `fr_do_time_limit_hours`(기본 `8`)가 생겼습니다. 인자 없이 시작한 대화형 `/fr do` 가 도중에 자동 등록한 FR 을 이어서 띄우는 한도입니다. 전에는 추가 2회차로 고정이고 시간 제약이 없었습니다. 시간이 지나면 새 줄기를 띄우지 않고, 도는 줄기는 마감까지 갑니다. `fr_do_auto_register` 를 켠 저장소는 `/fr do` 한 번이 전보다 많은 줄기를 띄울 수 있습니다. 전처럼 두려면 `"fr_do_max_added_rounds": 2` 를 넣습니다. 키가 없으면 기본값으로 동작하고 `/tpl update` 가 M026 으로 알립니다. `--headless` 와 목표 루프에는 적용되지 않습니다([`MIGRATIONS.md`](MIGRATIONS.md) M026).
- **발행 도중 Ctrl-C 를 누르면 발행도 멈춤**: `rd publish run` 을 끊으면 뒤에서 돌던 병합·push 도 함께 멈추고, 요청이 「발행 중」 으로 남지 않습니다. 전에는 화면만 끝나고 발행은 push 까지 갔습니다. 발행을 시작하기 전에 끊었으면 허가가 남아 `rd publish run` 만 다시 하면 됩니다. 승인·허가·취소 도중에 끊어도 요청 상태와 발행 자리가 어긋나지 않습니다.
- **다른 명령도 Ctrl-C 를 무시하고 진행하지 않음**: 착수(`promote.sh`)·되돌리기·직접 PR·`rd light`·`rd task list` 와 세션 기동·인계가 드물게 Ctrl-C 를 무시하고 다음 단계로 가던 것을 고쳤습니다. 락을 쓰는 명령은 끊길 때 자기 락을 풉니다. 이 명령들과 `/compete` 를 끊어도 임시 파일이 쌓이지 않습니다.
- **목표 루프의 기준 검사를 끊으면 결과를 기록하지 않음**: `rd goal check` 를 끊으면 돌던 명령이 끝나고 임시 폴더와 git worktree 가 남지 않습니다. 다시 실행하면 처음부터 검사합니다. 전에는 끊은 검사가 「기준 실패」 로 기록되고 루프가 계속 갔습니다.
- **원격이 응답하지 않아도 발행 확인이 끝남**: 발행 결과를 확인하는 원격 태그 조회가 20초(`RD_LSREMOTE_TIMEOUT`)까지만 기다립니다. 넘으면 성공이나 실패로 적지 않고 「발행 확인 필요」 로 둡니다. `rd publish recover` 도 확인하지 못한 발행을 「발행되지 않았습니다」 로 단정하지 않습니다.
- **발행 성공 알림이 남은 탭 정리를 알려 줌**: 작업 탭 정리가 남았으면 호출 세션이 받는 발행 성공 줄이 「→ 없음」 대신 실행할 명령(`rd publish tidy <slug>`)으로 끝납니다. 5분(`RD_PQ_TIDY_REMIND`, 초)이 지나도 실행하지 않으면 `탭 정리 안 됨 <slug>` 줄이 한 번 더 옵니다. `/fr do` 줄기에는 나오지 않습니다.
- **직접 PR 이 덮일 파일을 빠짐없이 알림**: `rd pr sync` 와 발행이 덮일 파일 때문에 멈추면 10개까지 보이고, 더 있으면 「외 N개」 와 전체 목록을 보는 명령을 냅니다. 전에는 목록이 말없이 잘렸습니다.
- **직접 PR 이 대소문자만 다른 이름을 바르게 다룸**: macOS 기본 볼륨처럼 대소문자를 구분하지 않는 곳에서, 이름의 대소문자만 바뀐 파일 때문에 멈추지 않습니다. 대소문자만 다른 두 이름이 함께 있으면 push 전에 멈추고 두 이름을 알립니다. 그런 두 이름 가운데 하나를 지운 변경을 받아도 남은 파일이 디스크에서 사라지지 않습니다.
- **`self_test.sh` 를 끊으면 돌던 시험까지 끝남**: 시험이 정리할 시간을 최대 20초 준 뒤 남은 것을 강제로 끝냅니다. 전에는 시험 프로세스와 임시 사본이 남았습니다.
- **발행·리뷰를 끊을 때 관계없는 프로그램에 신호를 보내지 않음**: 이미 끝난 프로세스의 번호로 종료 신호를 보내던 것을 고쳤습니다. 드물게 그 번호를 새로 받은 다른 프로그램이 끊길 수 있었습니다.

## 2026-12-25-202605

- **FR 에 머지 대기 상태(`awaiting-merge`)가 생김**: `/fr status <제목> awaiting-merge --note "<PR 주소 또는 사유>"` 로 PR 머지를 기다리는 FR 을 표시합니다(`--note` 필수). `/fr do`·autopilot·`/fr pri` 는 이 FR 을 고르지 않고 `/fr push` 도 넘기지 않으며, 이 FR 을 선행으로 둔 FR 은 계속 기다립니다. `/fr list` 는 「머지 대기」 구역에 PR 주소나 사유와 함께 따로 보입니다. 작업 마감이 이 상태를 `done` 으로 덮지 않고, 발행도 연결된 Issue 를 닫지 않습니다. 머지를 확인하고 `done` 으로 바꾸면 Issue 를 닫는 명령을 안내합니다.
- **`/fr do` 인계 파일에 할 수 있는 행동과 하지 않는 행동을 적음**: `/fr do` 로 띄운 줄기가 인계 파일(`handoff-<slug>.md`)에서 두 목록을 읽고 시작합니다.

## 2026-12-25-104144

- **`rd publish run --help` 가 발행하지 않음**: `run`·`cancel`·`approve`·`recover`·`status` 가 `-h`·`--help` 에는 사용법만 보이고, 모르는 인자와 빈 값·잘못된 slug 에는 아무것도 하지 않고 종료 코드 2 로 멈춥니다. 전에는 남는 인자를 무시하고 그대로 실행해, 옵션을 확인하려던 `rd publish run --help` 가 병합·tag·push 까지 했습니다.
- **고쳐 쓴 REQUEST.md 템플릿의 발행 검사**: 프로젝트가 `REQUEST.md` 템플릿을 고쳐 쓴 경우, 되돌린 파일이 착수 때와 줄 끝 공백·끝 줄바꿈만 다르면 발행합니다(전에는 멈춤). 내용이 남아 있으면 다른 줄과 되돌리는 명령을 보이고, `rd publish request` 와 `/fr do` 의 허가 전 점검(`grant_check.sh`)이 발행 허가 전에 먼저 알립니다.
- **FR 의 `related files` 를 읽는 규칙을 하나로 맞춤**: `/fr do` 고르기(`pick.sh`), 존재 검사, 변경 이력 검사가 백틱 없는 쉼표 구분 경로와 `(app)`·`[id]`·`+page` 같은 라우트 경로를 똑같이 읽습니다. 전에는 백틱이 없으면 `/fr do` 가 같은 파일을 고치는 FR 을 서로 다른 줄기로 나눴습니다. 존재 검사는 `rd-workflow/` 밖의 제품 경로도 봅니다. 값이 있는데 경로를 읽지 못하면 `pick.sh` 는 `unread` 줄로, 두 검사는 「판정 불가」 로, `/fr add` 는 경고로 알립니다.
- **`fr_related_history.sh` 가 submodule 안의 변경도 셈**: FR 을 등록할 때의 submodule 커밋부터 지금 체크아웃된 커밋까지를 그 submodule 에서 셉니다. 셀 수 없으면 「변경 0건」 대신 「판정 불가」 와 사유를 냅니다.
- **`related files` 의 공백이 든 이름과 갱신하지 않은 submodule**: 백틱으로 감싼 `App/My File.swift` 를 `/fr do` 고르기와 두 검사가 한 경로로 읽습니다(전에는 공백에서 둘로 나눔). `git submodule update` 를 하지 않아 submodule 이 비었거나 뒤처졌으면 존재 검사는 「부재」 대신, 이력 검사는 「변경 0건」 대신 「판정 불가」 와 사유를 냅니다.
- **`light` 작업은 묻지 않고 새 탭에서 시작**: 시작 전에 「여기서 / 새 줄기」 를 묻던 것을 없앴습니다. 지금 세션에서 하는 경우는 넷입니다: 「여기서 해」 라고 말함, 새 탭을 띄울 수 없는 환경, 무인 실행이거나 이미 줄기 안, 프로젝트 규칙이 worktree 를 쓰지 않는다고 정한 저장소. `rd light check` 의 출력 `ask` 가 `new` 로 바뀌었습니다.
- **`standard` 를 명령 넷으로 하는 경로 (비교 중)**: `rd light start --tier standard` 로 시작하면 새 탭의 세션이 `verify`·`review`·`finish` 로 끝냅니다. REQUEST·CURRENT_TASK·발행 요청·기록 커밋 대신 기록 한 장을 쓰고, 기본 브랜치에는 커밋 하나만 남습니다. 다른 모델의 최종 리뷰와 리뷰한 코드의 대조는 그대로입니다. 팀 저장소 submodule 은 `--repo` 로 PR 을 엽니다. 지정했을 때만 쓰며 `standard` 의 기본 절차는 바뀌지 않았습니다(`LIGHT.md` 「standard 줄기 체크리스트 (비교 중)」).
- **새 설치의 리뷰어 Codex 가 `gpt-6.3-astra`·`high`**: `models.json.example` 의 Codex 리뷰어 모델이 `gpt-6.1-sol` 에서 `gpt-6.3-astra` 로, effort 가 `high` 로 바뀌었습니다. `standard`·`full` 리뷰와 병렬 첫 리뷰의 Codex 자리가 모두 같은 값입니다. 이미 있는 `models.json` 은 갱신이 덮어쓰지 않으므로 따르려면 `review.codex` 의 `model`·`effort`·`small_task_effort`·`review_types.spec-plan-review.effort` 와 `parallel_review.reviewers` 의 codex 자리를 직접 고칩니다.
- **`/fr batch` 별칭을 없앰**: `/fr batch` 를 입력하면 실행하지 않고 `/fr do --headless` 를 쓰라고 알립니다. 무인 순차 실행은 `/fr do --headless` 로 합니다. 안내 스크립트 `fr_do/batch_legacy.sh` 도 지웠습니다. 남은 batch manifest 안내는 `/tpl update` 의 M017 이 합니다.
- **`promote.sh`·`rd light start` 로 띄운 작업의 멈춤도 호출 세션에 알림**: `/fr do` 가 아니어도 띄운 작업이 멈추거나, 승인·질문 창을 띄우거나, 대화 길이가 85% 를 넘으면 호출 세션에 `[rd-watch]` 글이 옵니다. `rd light start` 는 감시 등록까지 하므로 `rd watch register` 를 따로 실행하지 않습니다. 등록하지 못했거나 Orca 로 띄웠으면 알림이 오지 않는다고 출력합니다. 받은 뒤 할 일은 `PUBLISH.md` 「띄운 작업의 멈춤·답 대기·대화 길이」 에 있습니다.
- **`RD_LIFECYCLE_BYPASS_REASON` 접두로 커밋 게이트를 지나지 못함**: 이 접두를 붙인 커밋도 접두 없는 커밋과 똑같이 검사합니다. 전에는 기록을 남기지 않고 검사에서 뺐습니다. 이 접두를 쓰던 스크립트가 있으면 게이트 조건에 걸릴 때 막힙니다.
- **`/fr do` 고르기와 `rd watch register` 가 스크립트가 놓인 저장소를 기준으로 함**: 셸이 옛 worktree 나 다른 저장소에 서 있어도 기본 체크아웃의 `pick.sh` 는 기본 체크아웃의 FR 목록으로 고르고, `rd watch register` 는 그 `rd` 가 속한 저장소를 등록합니다. 전에는 현재 폴더를 기준으로 했습니다.
- **`FUTURE_REQUESTS.md` 충돌 자동 해소가 표 뒤의 절을 허용**: 인덱스 표 뒤에 다른 절이 있어도 양쪽이 같으면 발행 때 충돌이 자동으로 풀립니다. 절이 다르면 멈추고 처음 다른 줄의 위치와 내용을 알립니다.
- **영어 로케일의 macOS 에서 한글을 바르게 비교**: `en_US.UTF-8` 환경에서 서로 다른 한글을 같다고 보던 것을 고쳤습니다. 유효한 판정 턴이 「판정 없음」 으로 버려지거나, 양쪽이 다르게 고친 FR 인덱스 칸 가운데 하나가 조용히 사라지거나, 이름의 한글만 다른 브랜치·파일·worktree 를 헷갈리던 문제가 없어집니다. 설정을 바꿀 필요는 없습니다.
- **스크립트가 도중에 죽으면 종료 코드 1 로 끝남**: `promote.sh`·`archive.sh`·`promote_rollback.sh`·`rd light`·`self_test.sh`·리뷰 턴이 오류로 중간에 죽으면 멈췄다는 안내를 내고 1 로 끝납니다. macOS 기본 bash 3.2 에서는 0 으로 끝나 성공처럼 보일 수 있었습니다.

## 2026-12-22-212844

- **agy·claude 리뷰어도 승인을 요청하지 않음**: agy 리뷰어는 `RD_CHILD_SESSION` 없이 뜹니다. 작업 탭의 승인을 사람에게 넘기는 agy 전역 hook 이 이 변수로 작업 탭을 알아보면, 전에는 리뷰어가 명령마다 그 답을 기다렸습니다. claude 리뷰어는 `--permission-mode dontAsk` 로 떠서 허용 목록 밖의 도구를 `PermissionRequest` hook 없이 바로 거부합니다. 사용자·관리 설정의 `defaultMode` 가 `auto` 이거나 WSL·Windows 이면 명령별 안전 검사를 지키려고 모드를 바꾸지 않습니다. 이때는 사용자가 `ask` 규칙을 둔 도구에서 hook 이 불릴 수 있습니다.
- **병렬 리뷰·판정 예시·fr-groom 의 모델을 Opus 5.6 에 맞춤**: `models.json.example` 의 병렬 첫 리뷰 claude 자리와 판정 후보가 `fable` 에서 `opus` 로, 모델 순위가 `opus > fable > sonnet > haiku` 로 바뀌었습니다. 이 값을 쓰면 `opus` 작업의 첫 리뷰는 claude 자리가 빠져 Codex 단일 리뷰로 돌고, `fable` 작업은 Codex 와 claude(opus) 가 함께 리뷰합니다. 이미 있는 `models.json` 은 갱신이 덮어쓰지 않으므로 따르려면 직접 고칩니다. `/fr-groom` 을 직접 입력하면 `opus`·`high` 로 돕니다.

## 2026-12-22-135403

- **Codex 리뷰어가 승인을 요청하지 않음**: 리뷰·판정 턴의 `codex exec` 에 승인 정책 `never` 가 실제로 적용됩니다. 전에는 codex 가 `exec` 앞의 `--ask-for-approval never` 를 오류 없이 무시해 `on-request` 로 돌았고, 승인 hook 을 쓰는 환경에서는 리뷰어의 승인 요청이 사람에게 갔습니다. 이제 sandbox 안 명령은 묻지 않고 실행하고 밖은 바로 거부합니다. sandbox 범위는 그대로입니다. 리뷰어 지시문(모든 리뷰 도구 공통)에 못 한 확인을 「메모: 확인하지 못함 — …」 줄로 적으라는 안내가 생겼습니다.
- **작업 세션 모델·effort 기준을 Opus 5.6 에 맞춤**: 작업 세션과 대화형 `/fr do` 줄기가 설계가 큰 작업도 `fable` 이 아니라 `opus` 로 뜹니다. `fable` 은 직접 지정했거나, `opus` 를 `xhigh` 이상으로 돌려도 모자라 AI 가 제안하고 사용자가 고른 작업에만 씁니다. 모자란 결과는 리뷰가 이의를 남긴 채 턴 한도에 닿음·구현을 버림·사용자의 재작업 지시입니다(`PROMOTE.md` 「작업 세션 모델 기준」). `/fr do` 줄기 effort 는 스크립트 변경이 `high`→`medium`, lifecycle·리뷰·발행 엔진 변경과 FR 3건 묶음이 `xhigh`→`high` 로 내려가고, `xhigh` 는 설계가 열려 있고 틀리면 다시 만드는 비용이 큰 작업에만 씁니다. 설계 `fable`·구현 `opus` 재기동은 `fable` 로 띄운 줄기에서만 전처럼 돕니다.

## 2026-12-21-104551

- **`/fr add`·`/fr pri` 가 필드 없이 불려도 멈추지 않음**: 필드를 넘기지 않은 `fr_cmd.sh add`·`pri apply` 호출(열린 채 비어 있는 stdin 포함)이 끝없이 기다리지 않고 5초 안에 rc 2 와 「필드를 stdin 으로 주십시오 — 입력이 비어 있거나 5초 안에 들어오지 않았습니다 …」 로 끝납니다. 아무것도 쓰지 않습니다. `/fr add` 3단계(`fr/add.md`)에 필드는 명령 안의 heredoc 이나 `< 파일` 로만 넘긴다는 것과, stdin 을 따로 줄 수 없는 실행 환경에서는 필드를 임시 파일에 써서 `< 파일` 로 넘기는 법이 적혔습니다.

## 2026-12-21-075227

- **늘 실리는 규칙(`core.md`·`task-tracking.md`)을 줄임**: 특정 단계에서만 쓰는 세부를 정본 문서로 옮기고 rules 에는 한 줄 안내만 남겼습니다. 테스트 비용 점검 다섯 항목은 새 문서 `rd-workflow/docs/guides/test-cost.md` 로, Status 값 목록과 상태별 정본 안내는 `rd-workflow/docs/guides/task-state-guide.md` 「canonical 10종 Status」 로 옮겼습니다. 리뷰의 이의 문턱은 이미 정본인 `FILE_BASED_REVIEW_PIPELINE.md` 에 맡겼고, 「사람 없이 턴을 잇는다」 는 리뷰 턴에만 해당한다고 분명히 적었습니다. 규칙의 뜻은 바뀌지 않았습니다.
- **발행 뒤 탭 정리가 선택 창에 답할 때까지 기다림**: 터미널 herdr 로 띄운 작업 세션에 선택·승인 창이 떠 있으면 `rd publish tidy <slug>`·`rd publish watch` 의 탭 정리가 바로 정리 보류로 끝나지 않고 10초마다 다시 봅니다. 창에 답해 입력 대기가 되면 탭을 닫습니다. `RD_PQ_TIDY_WAIT`(기본 30분) 안에 답하지 않으면 사유가 「세션이 승인·질문 창을 띄움」 으로 나오고, 질문 창에 답한 뒤 `rd task list` 를 다시 실행하라는 안내가 붙습니다.
- **self-test 스텝을 동시에 돌림**: `bash rd-workflow/scripts/self_test.sh` 와 소비 프로젝트의 `self_test.sh consumer` 가 스텝을 기본 8개(코어 수가 더 적으면 코어 수)씩 동시에 돌립니다. 화면에는 전처럼 스텝 정의 순서로 결과가 나오고, 끝에 「실행 대조: 예정 N개 = 실행 N개」 와 「전체 소요: N초 (동시 실행 N, 코어 N)」 줄이 더 나옵니다. `RD_SELFTEST_JOBS=1` 이면 예전처럼 하나씩 돕니다.

## 2026-12-18-153248

- **지시 파일을 `AGENTS.md`(모든 AI 공통)와 `CLAUDE.md`(Claude Code 전용)로 나눔**: 프로젝트 규칙을 적는 곳이 `AGENTS.md` 의 `## 언어`·`## 프로젝트 규칙` 으로 바뀌었습니다. `CLAUDE.md` 는 첫 줄 `@AGENTS.md` 로 그 파일을 읽고 `## rd-workflow 규칙` 목차만 갖습니다. Claude Code 가 받는 지시는 전과 같고, Codex 처럼 `AGENTS.md` 를 읽는 AI 가 프로젝트 규칙을 처음부터 받습니다. 이미 설치한 프로젝트는 다음 `/tpl update` 에서 마이그레이션 M025 가 `CLAUDE.md` 의 프로젝트 절을 원문 그대로 `AGENTS.md` 로 옮깁니다. `AGENTS.md` 가 없거나 템플릿이 만든 그대로일 때만 묻지 않고 옮기고, 프로젝트가 쓴 내용이 있으면 옮길 절을 보이고 승인을 받습니다. 옮긴 절은 완료 보고와 `git diff -- AGENTS.md CLAUDE.md` 로 확인합니다([`MIGRATIONS.md`](MIGRATIONS.md) M025).
- **Claude 전용 도구 대응표가 `rd-workflow/docs/AGENTS.md` 로 옮겨 감**: 루트 `AGENTS.md` 는 프로젝트 소유라 갱신되지 않아 표가 낡았습니다. 템플릿 소유 문서로 옮겨 `/tpl update` 때 함께 갱신됩니다. 루트 `AGENTS.md` 의 「Claude Code 가 아닌 AI 가 읽을 것」 절이 `.claude/rules/rd-workflow/*.md` 와 이 문서를 읽으라고 안내합니다.
- **`/fr do` 가 자동 등록한 FR 을 같은 회차에서 띄움**: `fr_do_auto_register` 가 켜진 저장소에서 인자 없이(`<slug들>` 없이) 시작한 대화형 `/fr do` 회차는, 줄기 마감 때 자동 등록·합침한 FR 을 다음 줄기를 고르기 전에 묻지 않고 groom(사람이 정할 것 행도 권장 답)하고 `validated` 로 정해진 것을 같은 회차에서 새 줄기로 띄웁니다. 연쇄는 세대 3까지이고, 3세대 줄기가 남긴 후보는 `idea` 로 두어 다음 `/fr do` 가 다룹니다. 착수 보고에 줄기의 세대가, 회차 끝 요약에 세대별 줄기 수가 나옵니다. slug 를 지정한 회차·`--headless`·목표 루프는 전과 같습니다.
- **`/fr do` 줄기 effort 기준에 `medium` 칸이 늘어남**: 바꿀 값·위치를 FR 상세가 정해 두었고 분기·조건은 바꾸지 않는 코드 변경(값·리소스·문구 상수만 바꿈)은 대화형 `/fr do` 가 줄기를 `high` 가 아니라 `medium` 으로 띄웁니다. 값·위치가 정해지지 않았거나 분기가 바뀔 수 있으면 전처럼 `high` 이고, lifecycle·리뷰·발행 엔진을 바꾸면 `xhigh` 입니다. 모델 기준은 바뀌지 않았습니다.
- **작업을 `full` 로 올리면 멈추지 않고 spec·plan 작성으로 들어감**: `/fr do` 줄기나 `standard` 작업을 `full` 로 올려(커밋 전 재분류 상향 포함) `/request-to-reviewed-plan` 을 부르면 Status 를 `spec/plan 작성 중` 으로 옮기고 바로 spec·plan 을 씁니다. spec/plan review 종결 기록이 있는 작업, 재분류 상향이 아닌 `검증 중`, `diff review 대기` 이후는 전처럼 멈춥니다.
- **리뷰를 다시 해야 할 때 무엇이 바뀌었는지 보여 줌**: `archive.sh`·`rd publish run` 의 seal 불일치 거부, `rd task status` 의 재리뷰 필요, `rd review seal` 거부가 「seal 뒤 바뀐 보호 경로」 목록(20줄까지)을 함께 냅니다. 문구 「코드가 변경되었습니다」 는 「보호 경로가 변경되었습니다」 로 바뀌었습니다. `아카이브 보류`·`PR 검토 중` 의 커밋 게이트도 걸린 파일을 `[guard]   <경로>` 줄로 보입니다.
- **기본 브랜치를 병합한 뒤의 리뷰는 `--base` 없이 엶**: 발행 병합 충돌 안내, 종결된 세션 거부 안내, 커밋 게이트 안내가 기본 브랜치(직접 PR 발행이면 `origin/<기본>`)를 병합한 뒤에는 `--base` 없는 `prepare_review_pipeline.sh diff` 로 새 리뷰를 열라고 안내합니다. 직접 PR 발행 작업은 `--base` 없이 열어도 병합한 `origin/<기본>` 끝을 비교 기준으로 잡아, 병합해 들어온 변경이 리뷰 대상에서 빠집니다.
- **`full` 등급 첫 리뷰 턴을 여러 리뷰어가 동시에 봄**: `models.json` 에 `parallel_review` 칸(리뷰어 자리 목록·`max_reviewers`·`login_wait_seconds`·`model_rank`)이 생겼습니다. 켜져 있으면 `full` 등급 spec/plan review·final diff review 의 첫 Reviewer 턴에서 자리마다 독립 리뷰를 동시에 돌려 하나의 턴으로 합칩니다(지적마다 `출처:`·`신뢰도:`). 띄우기 전에 도구별 로그인을 확인하고, herdr 안이면 자리마다 pane 이 떴다가 닫힙니다. 칸이 없으면 꺼져 있고 전과 같습니다. 배포 예시 `models.json.example` 에는 켠 값이 들어 있습니다.
- **자기 리뷰 표시가 모든 리뷰 도구에 붙음**: 작업 AI 와 같은 계열의 codex·agy 가 자기 리뷰로 돈 턴에도 턴 파일 첫 줄에 Self-Review Notice 가, 실행 화면에 fallback 경고가 나옵니다. 문구는 「작업 AI 와 같은 계열의 <도구>(self-review)」 입니다. 작업 AI 가 codex 이고 claude 가 독립 리뷰어로 뽑힌 턴에는 더 이상 붙지 않습니다.
- **agy 리뷰어가 무인으로 셸 명령을 실행함**: agy 를 리뷰어(단일 턴·병렬 자리·판정 턴)로 쓰면 셸 명령이 agy 터미널 샌드박스 안에서 묻지 않고 실행되고, 무인 실행은 승인이 필요한 도구를 기다리지 않고 거부합니다. 사람의 답을 기다리는 agy 전역 hook 이 있으면 무인 실행도 멈춘다는 주의가 문서에 있습니다.
- **`/fr do` 줄기가 병합 충돌을 스스로 풀고 다시 발행 요청**: 발행 요청 때 자동 해소 밖 병합 충돌을 만나면 줄기가 호출 세션에 묻지 않고 큐가 낸 순서대로 병합·재리뷰·재seal 한 뒤 다시 요청합니다. 리뷰 전에 충돌을 미리 보면 병합한 뒤 리뷰를 한 번만 합니다.
- **`/fr do` 호출 세션이 받는 알림이 줄어듦**: 줄기가 탭에서 사용자에게 직접 묻는 질문의 `REPORT …-question.md` 와 그 줄기의 `STREAM <slug> blocked` 가 호출 세션에 오지 않습니다. 줄기가 보고 파일을 비운 뒤 쓰는 순간과 감시 주기가 겹쳐도 같은 `REPORT` 가 한 번만 옵니다.
- **설계는 fable, 구현은 opus 로 이어 감**: 대화형 `/fr do` 가 `fable` 로 띄운 줄기는 spec/plan 리뷰를 마치면 멈추고, 호출 세션이 그 탭을 닫은 뒤 같은 worktree 에 `opus` 세션을 띄워 구현을 잇게 합니다(`fr_do/relaunch.sh`). 착수 보고의 모델 칸이 `fable→opus·xhigh` 처럼 나옵니다. 모델은 기동 인자로만 넘기고 사용자 설정·`/model` 은 바꾸지 않습니다. 탭을 닫지 못하면 「<slug> 재기동」 으로 다시 할 수 있다는 안내가, 새 세션이 뜨지 않으면 직접 열 명령과 인계 문구가 나옵니다.
- **`/fr add` 뒤 작업 트리가 깨끗함**: `FUTURE_REQUESTS.md` 의 인덱스 아래에 다른 표가 있어도 등록 커밋의 행 위치가 워킹트리와 같아, 등록 뒤 미커밋 변경이 남지 않습니다.
- **`CLAUDE.md` 크기 검사가 `AGENTS.md` 를 합쳐 잼 (full)**: `check_claudemd_size.sh` 는 `CLAUDE.md` 에 `@AGENTS.md` 만 있는 줄이 있으면 두 파일의 글자 수 합계를 한도(12000자)와 비교합니다.

## 2026-12-16-164801

- **발행이 다른 작업의 체크아웃을 건드리지 않음**: 작업 worktree 에서 `archive.sh`(또는 `rd publish run`)를 부를 때 기본 체크아웃이 기본 브랜치가 아니면, 병합 전에 「발행 위치 체크아웃이 기본 브랜치가 아니라 …에 있습니다 — 병합하지 않고 멈춥니다」 와 `git -C <경로> switch <기본>` 안내를 내고 멈춥니다. 전에는 그 브랜치 위에 병합해 그 브랜치에만 있던 리뷰 안 된 커밋까지 원격 기본 브랜치에 올렸습니다. 기본 체크아웃을 다른 작업(`--no-worktree`)이 쓰고 있어서 멈출 때는 체크아웃 경로, 그 작업, 바른 순서(그 작업 먼저 마감하거나 기본 브랜치로 돌린 뒤 다시 발행, 명령 포함)를 네 줄로 알립니다. 추적 파일 변경이 있어도 「commit/stash」 안내보다 이 안내가 먼저, 기다림 없이 나옵니다. 그 밖의 이유로 clean 검사가 멈추면 마지막 줄(발행 큐 실패 사유)에 체크아웃 경로와 `git -C <경로> status` 확인, 다른 세션의 변경이면 그 세션이 마친 뒤 다시 하라는 안내가 들어갑니다. `promote_rollback.sh` 안내는 없어졌습니다.
- **`--no-worktree` 작업을 큐로 발행**: 기본 체크아웃이 작업 브랜치(`fr/<slug>`)인 채로 큐 허가 뒤 `rd publish run` 을 실행하면, 체크아웃을 기본 브랜치로 바꾸고 `archive.sh --task <slug>` 로 같은 seal 을 발행합니다. 발행이 끝나지 않으면 체크아웃을 작업 브랜치로 되돌립니다. 그 상태에서 `archive.sh` 를 바로 부르면 `--force-skip-review-check` 를 줘도 발행하지 않고 `git switch <기본>` 뒤 `--task <slug>` 를 붙여 다시 실행하라고 안내합니다.
- **발행 기록 검사와 이어서 발행**: 작업이 REQUEST.md 를 바꿨는데 REQUEST 보관본이 없으면 `rd publish request`·`archive.sh` 가 「기록 커밋이 없습니다」 로 멈추고 실행할 명령(REQUEST 보관 → FR done → 완료 보고 → 커밋)을 보여 줍니다. REQUEST.md 를 바꾸지 않은 작업은 경고만 냅니다. 발행을 마친 작업의 fr 브랜치에 커밋을 더하면 `rd publish request` 가 폐기를 안내하지 않고 「발행 뒤 더한 커밋 N개를 이어서 발행」 으로 진행하며, `rd task list` 는 그 작업을 지우지 않고 이어서 발행하라고 보여 줍니다. 발행 push 가 원격에 밀려 거부되면 `git fetch origin && git merge --no-edit origin/<기본>` 뒤 다시 발행하라고 안내하고, 그렇게 합친 병합은 리뷰 검사에서 빠집니다.
- **호스트 없는 Issue 참조는 늘 github.com**: 발행 때 Issue 닫기와 `/fr take`·`/fr push` 가 호스트 없는 저장소 참조를 셸의 `GH_HOST` 와 상관없이 github.com 에서 처리합니다. `GH_HOST=github.com` 을 붙여 다시 실행할 필요가 없습니다. 호스트가 적힌 참조는 전처럼 그 호스트로 갑니다.
- **작업 색인 락의 거짓 「불확실」 이 사라짐**: promote·archive·`rd task list`·light 줄기·직접 PR 기록이 서로 락을 주고받는 순간에 「락 점유자 정보(owner)가 없습니다」·「점유자가 살아 있지 않아 불확실합니다」 를 내지 않습니다. 정말 버려진 락은 전처럼 알리며, owner 없이 버려진 락은 안내가 약 1초 늦게 나옵니다.
- **마감 때 정리 후보 전부를 추천과 함께 한 번에 물음**: 작업 마감에서 세션이 정리 후보 전부를 후보마다 등록 추천 여부·이유와 함께 보이고 선택 창 한 번으로 등록할 것을 묻습니다. 전에는 리뷰의 `범위 밖:` 줄만 묻고 나머지는 목록만 보였습니다. autopilot·`/fr do --headless` 는 묻지 않고 추천과 이유만 남기고, `/fr do` 줄기의 마감 보고에도 후보마다 추천과 이유가 붙습니다.
- **`/fr do` 줄기 조작 명령**: `stream.sh send <줄기> "<글>"` 은 줄기가 승인·질문 창을 띄운 상태면 터미널 herdr 에서도 보내지 않고 종료 코드 9 로 끝납니다. 성공하면 아무것도 출력하지 않고, 실패하면 사유를 문장으로 냅니다. `stream.sh status <줄기>` 가 생겼고 `stream.sh read <줄기> [줄 수]` 가 줄 수를 받습니다. herdr app 줄기의 상태가 아직 보고되지 않은 동안은 「작업 중」 으로 보고 `close.sh` 가 최대 60초 기다립니다.
- **자기 압축·탭 닫기가 화면을 덜 오판함**: 호출 세션 입력줄에 흐린 추천 입력어만 있으면 `/fr do` 의 자기 압축이 기다리다 건너뛰지 않고 `/compact` 를 보냅니다(사람이 치던 글이 있으면 전처럼 기다림). 세션 윗선에 제목(`claude -n`)이 있어도 입력줄이 비어 있으면 빈 입력으로 보아, 발행을 마친 작업의 탭을 `rd task list` 가 닫습니다.
- **결함 보고를 비공개 저장소로 보내는 방법**: 결함 보고 가이드(`rd-workflow/docs/guides/workflow-defect-reporting.md`) 「1. 전달 대상」 에 비공개 저장소를 지정하는 방법과 확인할 것(운영자가 흡수하는 저장소인지, `defect-report` 라벨)이 생겼습니다.

## 2026-12-15-221145

- **`/fr do` 대화형이 herdr app(`hc`) 안에서도 돎**: 줄기 감시·컨텍스트 알림·자기 압축·발행 뒤 정리 대기가 줄기를 띄운 백엔드에 맞춰 동작합니다. herdr app 줄기에서는 `STREAM <줄기> error` 사건이 더 있습니다. 발행을 마친 herdr app 작업의 탭을 `rd task list` 가 닫습니다. 새 명령 `bash rd-workflow/scripts/fr_do/stream.sh backend|read <줄기>|send <줄기> "<글>"` 로 줄기 화면을 읽고 글을 보냅니다(터미널 herdr 와 herdr app 에서 같음). Claude 세션 소켓이 없는 호출 세션(Codex 등)이 herdr app 안에서도 감시 데몬에 등록됩니다(통로 `hc-prompt`).
- **새 skill `compete`(`/compete <FR slug 또는 작업 설명>`)**: 같은 작업을 여러 AI(claude·codex·agy) 줄기에 맡기고, 시작 문답(AI·비교 명령·결과물 범위·원격 반영 확인) 뒤 AI 마다 `exp/<이름>-<AI>` 브랜치·worktree·herdr 탭을 띄웁니다. 진행 세션이 `bash rd-workflow/scripts/compete/compete.sh` 의 `measure`·`mutate`·`send` 등으로 같은 조건 측정·변이 확인·토론 3바퀴를 돌려 도출안 PR(또는 추천표)을 만들고, 건별 제기·반박·수용 흐름을 PR 본문에 정리합니다. 기존 PR 은 닫거나 merge 하지 않습니다. 줄기를 agy 로 띄울 수 있고(터미널 herdr 한정), agy 신뢰 기록에 그 worktree 가 없으면 그 탭에서 승인한 뒤 `compete.sh resend` 로 보내라고 안내합니다. full·lite 모두에 들어갑니다. 실제로 여러 AI 줄기를 끝까지 돌린 실측은 아직 없습니다.
- **`/fr do` 자동 등록 기준에 「중요」 조건**: `fr_do_auto_register` 가 켜진 저장소에서, 마감 보고에 일을 멈추게 했다는 사실이나 시간·토큰·비용 손실의 실측값이 적힌 FR 후보는 「편의·개선」·「설계 필요」 제외와 상한에 걸리지 않고 `idea` 로 등록됩니다(설계가 필요한 것은 상세에 「방향은 사람이 정함」 을 적음). 그 밖의 후보 상한은 줄기당 2건·회차당 3건입니다.
- **`/fr do` 호출 세션이 줄기의 대기 알림을 내지 않음**: 줄기가 자기 탭에서 사용자에게 묻는 질문·선택 창과 권한 승인 창에 대해 호출 세션이 「`<줄기>` 탭에서 답을 기다립니다」·「권한 승인을 기다립니다」 를 더는 알리지 않습니다. 사용자는 줄기 탭(herdr 탭 상태)에서 직접 보고 답합니다. 호출 세션이 권한 창을 대신 누르지 않는 것은 그대로입니다.
- **`/fr` 하위 명령을 스크립트가 처리**: 새 `rd-workflow/scripts/fr_cmd.sh` 가 `list`·`add`·`status`·`park`·`archive`·`pri` 의 정해진 처리(표 조립, 인덱스 행 쓰기·이관·이동, 상태 전이, 등록 커밋)를 명령 한 번으로 합니다. fr skill 본문은 라우팅만 남고, GitHub 관련 공통 절은 `fr/github.md` 로 옮겨 `take`·`push` 만 읽습니다. `/fr list` 한 번의 비용이 약 20% 줄고(실측 $0.463 → $0.373), 구역 제목에 건수가 붙고 번호가 두 구역에 걸쳐 이어집니다. `/fr pri` 는 `pri collect`·`pri apply` 로 한 번에 반영하며, 모르는 제목이나 허용 값 밖이 있으면 아무 행도 바꾸지 않습니다.
- **`/fr list` 표가 짧아짐**: 60자를 넘는 요약은 앞 60자 + `…` 로 나오고, 우선순위·GitHub 가 모든 행에서 `-` 이면 그 칸이 빠집니다(이 저장소 실측 출력 3,094 → 1,745 바이트).
- **`/fr add` 가 다른 날짜의 같은 제목도 막음**: 이미 쓴 short-title(닫혀 인덱스에서 빠진 FR 포함)로 다른 날 등록하면 rc 1 로 등록하지 않고 그 상세 파일 경로를 알립니다. 기본 브랜치에만 있는 경우도 찾습니다.
- **세션 시작 때 실리는 rd-workflow 규칙이 줄어듦**: `.claude/rules/rd-workflow/` 가 10,734자에서 6,725자로 줄었습니다. 뜻은 같고, 마감 단계의 FR done·완료 보고·`/clear` 안내는 `WORKFLOW.md` 「REQUEST 아카이브」 아래 절에서 읽습니다.
- **`.lifecycle/` 의 새 런타임 파일이 발행을 막지 않음**: `.lifecycle/` 를 기본 무시하고 커밋하는 기록만 예외로 둡니다. 소비 프로젝트는 다음 `/tpl update` 에서 `.gitignore` 정리 마이그레이션(M003)이 이 줄들을 `.gitignore` 끝에 더합니다. worktree 를 지울 때 그 안 `.lifecycle/` 의 새 런타임 파일은 정리를 보류시키지 않습니다.

## 2026-12-14-134853

- **줄기를 Codex 로 띄울 수 있음**: `promote.sh --agent codex`(light 줄기는 `rd light start … --agent codex`, 또는 `RD_SESSION_AGENT`·`models.json` 의 `session.agent`)로 작업 줄기를 Codex 로 돌립니다. 모델·effort 는 `session.codex` 칸입니다. 저장소마다 처음 한 번 Codex 의 폴더 신뢰 창과 hook 검토 창을 화면에서 승인해야 프로젝트 hook 이 켜지고(worktree 는 기본 체크아웃의 신뢰를 씀, promote 가 기동 전에 필요한 창만 알림), `rd task list` 가 `실행 AI: codex` 를 보입니다. Codex 줄기는 기동 때 업데이트 확인을 끄고, 커밋·마감 보고를 위해 기본 체크아웃·`.git`·그 worktree 의 git 폴더를 쓰기 허용(`--add-dir`)으로 받습니다. 그 줄기에서는 Codex 의 `.git` 보호가 꺼지며 `RD_CODEX_ADD_DIRS=0` 으로 끕니다. 호출 세션(FR 관리·감시·발행 허가)은 여전히 Claude 입니다.
- **Codex 용 규칙·hook·skill 위치**: 루트 `AGENTS.md`(없을 때만 만들어지는 프로젝트 소유 파일), `.codex/hooks.json`(없으면 만들어지고, 있으면 `/tpl update` 가 템플릿의 hook 등록에 맞춰 병합 — 프로젝트 고유 hook 은 그대로), `.agents/skills/`(`install_claude_skills.sh project` 가 `.claude/skills/` 와 같은 링크를 만듦)가 새로 생깁니다. `AGENTS.md` 가 이미 있는 프로젝트는 `CLAUDE.md` 와 `.claude/rules/rd-workflow/` 를 읽으라는 안내 줄을 손으로 넣어야 하며, 빠져 있으면 `/tpl update` 가 알립니다. hook 입력 규약 번호가 2 로 올랐고 Codex `apply_patch` 입력이 `Edit` 로 정규화됩니다(`rd-hook-input` 바이너리가 새 판이라 템플릿 sync 를 다시 해야 합니다).
- **리뷰어가 작업 AI 외 AI 로 번갈아 돌고 확인 턴이 생김**: 우선순위 기본값이 `["codex","agy","claude"]` 이고(새 예시 파일 기준, 기존 `review-tools.json` 은 그대로), Gemini 계열 리뷰어 `agy`(Antigravity CLI)가 추가됩니다. 후보가 둘 이상이면 작업 AI 와 계열이 같은 도구를 빼고 번갈아 리뷰하며, 한 리뷰어가 이의 없음을 내도 남은 후보가 같은 대상을 한 번 더 확인해야 종결합니다. 종결 판정은 `rd review converged <세션>` 으로 모였고 `rd review seal` 이 종결이 아니면 거부합니다. 후보가 하나뿐이면 이전과 같습니다.
- **리뷰어 지시에 쓰지 않는 지적 목록**: 주석·포맷·이름 취향·동작 같은 리팩터·문서 문체·성능 미세 최적화·import 순서·테스트 추가 요구·커밋 메시지와 PR 본문 형식은 Findings 에도 `메모:` 에도 쓰지 않습니다. 받아들인 반박을 새 근거 없이 다시 올리는 것도 막고, 이번 변경 전부터 있던 결함은 `범위 밖: … — FR 등록 후보` 줄로만 적습니다.
- **리뷰어 모델·effort 를 조건으로 고름**: `models.json` 의 `review.<도구>.rules`(리뷰 종류·등급·바뀐 줄·파일 수·문서 여부 조건)와 `review_content.docs_patterns`, `review.agy` 칸이 새로 생겼고, 리뷰 턴마다 `리뷰어 모델·effort: … — 근거: …` 줄이 나옵니다.
- **목표 루프(새 skill `goal-loop`, 명령 `rd goal`)**: 「목표 루프: <주제>」 로 시작하면 완료 기준(검증 명령과 기대 결과)을 한 번 문답으로 잠근 뒤, 기준이 찰 때까지 FR 발굴 → groom → `/fr do` 를 되풀이합니다. 결과는 루프 브랜치 `goal/<이름>` 에만 병합·push 하고 기본 브랜치는 바꾸지 않습니다. FR 은 독립 검증(`rd goal gate` — 병합 결과에서 기준 명령을 돌려 통과하던 기준이 깨지지 않는지 확인)을 통과해야 루프 브랜치에 들어가고, 목표 완료는 작업 도구와 다른 판정 도구가 확인했을 때만 선언합니다. 멈춤 조건은 바퀴 수 상한·두 바퀴 연속 진전 없음·시간 상한·실행할 FR 없음입니다. `promote.sh --target-branch`, `rd publish next --expect <slug> --head <커밋>`, task-state·작업 색인·발행 큐 요청의 `target-branch` 칸, 대상별 발행 큐 폴더(`publish-queue-goal/<이름>`)가 새로 생겼습니다. 터미널 herdr 에서, push 발행·`publish_approval: caller` 저장소에서만 돕니다.
- **리뷰 측정 기록**: `turn_metrics.tsv` 에 열이 늘었고, 세션이 종결되면 `rd-workflow-workspace/reports/review-metrics/<세션 폴더>.tsv` 에 턴과 이의 결말이 저장됩니다(집계 명령은 아직 없음).
- **`/fr do` 자동 처리 설정 3개**: `workflow.json` 에 `fr_do_auto_register`(마감 보고의 FR 후보를 기준으로 걸러 `idea` 로 등록, 줄기당 1건·회차당 3건까지), `fr_do_auto_push`(회차 끝에 기본 브랜치의 미push 커밋을 push, 강제 push 없음), `defect_report_auto_publish`(결함 보고를 묻지 않고 Issue 로 발행, 공개 저장소면 여전히 물음)가 생겼습니다. 키가 없거나 `true` 가 아니면 꺼짐이고 이전과 같습니다. `/tpl update` 의 `migrate post` 가 정하지 않은 키가 있으면 M024 `ASK` 로 알립니다.
- **`/fr do` 감시 알림이 줄어듦**: 답변이 끝난 사용자 직접 답변 질문의 `REPORT` 와, 사용자 직접 답변을 기다리는 줄기의 `STREAM idle`·`done` 이 호출 세션에 오지 않습니다.
- **Codex 세션의 감시 등록**: herdr pane 안의 Codex 세션에서도 `rd watch register` 가 `herdr-prompt` 통로로 등록됩니다. 샌드박스 안이라 데몬을 띄울 수 없으면 5초를 기다리지 않고 샌드박스 밖에서 다시 실행하라고 알립니다. Claude Code 가 아닌 호출 세션의 절차는 `PUBLISH.md` 「Claude Code 가 아닌 호출 세션」 에 있습니다(Codex 로 `/fr do` 전 과정을 도는 것은 아직 확인하지 않음).
- **diff 리뷰가 슬롭 패턴을 이름으로 짚음**: final diff review 리뷰어가 AI 코드에 흔한 슬롭 패턴을 이름과 위험도로 짚습니다. 동작 결함으로 이어질 때만 종결을 막는 이의가 되고, 그 밖에는 `제거:`(이의로 세지 않음)나 `메모:`(턴당 3줄 상한)로 나옵니다.

- **확장 기능(design-review, verify) 폐지**: `rd-workflow/extensions/` 와 `config/extensions.json.example` 이 없어지고, setup·`/tpl update` 가 확장 기능 설치·재설치·verify preset 머지를 더 묻거나 하지 않습니다. `/tpl update` 의 `reinstall` 은 skill 재설치만 하며 답 인자(`--declined` 등)를 받지 않습니다. 이미 설치한 프로젝트는 다음 `/tpl update` 확인 단계에서 `rd-workflow/extensions/`·`rd-workflow/claude_skills/verify/`·`rd-workflow/claude_skills/design-review/`·`rd-workflow/config/extensions.json` 이 삭제 후보로 나옵니다. `rd-workflow/config/verification.json` 은 사용자 데이터라 남깁니다. 그 뒤 skill 재설치가 `.claude/skills/verify`·`.claude/skills/design-review` 에 깨진 채 남은 링크를 지웁니다. `/tpl status` 의 verify 줄도 없어집니다. (full)

## 2026-12-12-213851

- **brainstorming skill 본문이 한국어**: brainstorming skill 의 본문과 빌더 점검 프롬프트를 합니다체 한국어로 옮겼습니다. 해석 한 줄, 「내가 설계한다면」 기본 설계, 「맞으면 그대로 진행하겠다」는 제안도 영어 고정 문구 대신 사용자가 쓰는 언어로 말합니다. 뜻과 절차(질문 순서, 설계 문서, 관문)는 그대로입니다.

## 2026-12-12-204236

- **위험 등급 기준을 낮춤**: `full` 은 방향이 틀리면 며칠을 버리는 새 기능·구조 변경과 데이터 형식·마이그레이션·공개 인터페이스 변경만입니다. git 으로 되돌릴 수 있는 새 기능·동작 변경과 워크플로 인프라 동작 변경은 `standard`, 금방 다시 만들 수 있는 제품 코드의 작은 동작 변경은 `light` 입니다. 판정이 모호하면 한 단계 낮은 쪽, 판정할 수 없으면 `standard` 입니다. 외부 기획서 입력도 같은 판정을 거칩니다.
- **되돌리기 어려운 실행은 등급과 별개로 확인**: 배포·발행·삭제·발송·외부 설정·비밀값 공개는 등급을 올리지 않고, 어느 등급에서든 실행 직전에 대상과 복구 방법을 확인받습니다(`WORKFLOW.md` 「되돌리기 어려운 실행 — 등급과 별개」).
- **워크플로 인프라 검증은 고친 스크립트의 테스트 파일만**: `core.md` 「워크플로 인프라 검증」 이 리뷰 전 증거를 포함해 `self_test.sh <테스트 파일...>` 로 고친 스크립트의 테스트만 돌리게 바뀝니다. 그룹·전수는 템플릿 배포 전이나 사람이 요청할 때 돌립니다.
- **brainstorming 을 원본 7.1.0 에 맞춤**: 한 파일로 끝나는 새 스크립트·도구는 묻지 않고 만든 뒤 고른 기본값을 알립니다. 왜를 말하지 않았어도 요청과 프로젝트로 분명하면 묻는 대신 「I think」 로 시작하는 한 줄 해석을 내고, 이름으로 부르지 않은 요청에는 「내가 설계한다면」 기본 설계를 붙여 그대로 받을 수 있게 합니다. 찾은 것은 요청에 주는 뜻으로 말하고, 요청보다 넓히지 않으며 한계는 한 줄 메모로 남깁니다. 원본이 더한 설계 승인 대기와 「보여 준 변경이 곧 설계」 규칙은 들이지 않았습니다.
- **테스트 공백 지적은 리뷰 종결을 막지 않음**: 리뷰에서 「테스트가 실수를 잡지 못함」(변이 `생존` 포함)은 종결을 막는 이의가 아니라 `메모:` 줄로 남습니다. 종결을 막는 이의는 제품·워크플로 스크립트의 동작 결함뿐입니다.

## 2026-12-11-235912

- **`/tpl update` 가 변경 이력을 보여 주지 않음, 배포 README 는 링크만**: `/tpl update` 완료 보고 끝의 「템플릿 변경 이력」 이 없어집니다. 이력은 `rd-workflow/CHANGELOG.md` 를 직접 엽니다. 배포 README 의 「최근 변경」 절은 CHANGELOG 링크와 읽는 법 한 줄만 있는 「변경 이력」 절로 바뀝니다. 다음 `/tpl update` 에서 `rd-workflow/scripts/_tpl_changelog.py`·`test_sync_template_changelog.sh` 가 삭제 후보로 나옵니다.
- **Claude 판정 턴의 입력·비용이 줄어듦**: Claude 판정 호출이 사용자 설정의 MCP 서버를 싣지 않습니다(`--strict-mcp-config`). 같은 판정을 한 번씩 잰 값으로 첫 요청 입력 92,985 → 27,223 토큰, 비용(정가 환산) $0.864 → $0.297 이고 판정 형식·결론은 같습니다. 줄어드는 양은 MCP 서버 수에 비례합니다. Claude 리뷰어 턴은 그대로입니다.
- **구현 지시에 「기존 코드부터 찾기·요청에 없는 코드 넣지 않기」 두 문장**: `small-task-implement`(full 은 `implement-reviewed-plan` 과 그 subagent 지시도)가 새 코드를 쓰기 전에 저장소·표준 기능·설치된 의존성을 먼저 보고, 요청에 없는 옵션·래퍼·방어 검사를 넣지 않게 지시합니다. 시험에서 bash 과제의 새 코드가 21.4줄 → 11.0줄로 줄었습니다.
- **비거나 망가진 REQUEST.md 는 발행하지 않음**: 기록 커밋에서 REQUEST.md 가 비었거나 빈 템플릿이 아닌 내용으로 바뀌었으면 `rd publish run`·`archive.sh` 가 병합 전에 멈추고 `git checkout <기준 커밋> -- REQUEST.md` 와 커밋 명령을 안내합니다. 정상 기록 커밋은 그대로 발행됩니다.

## 2026-12-11-210416

- **`light` 작업을 새 줄기에서 할 수 있음**: `light` 로 판정되면 시작 전에 「여기서 진행 / 새 줄기」 를 한 번 묻습니다. 「새 줄기」 를 고르면 `rd light start` 가 `light/<slug>` worktree 와 새 탭을 띄우고, 원래 탭은 바로 다른 일을 받습니다. 새 탭은 리뷰·아카이브 없이 커밋 1개를 만들고 `rd light finish` 로 기본 브랜치에 반영·push 합니다. 끝난 줄기는 `rd task list` 가 정리합니다. 줄기 안에서 등급이 오르면 `rd light upgrade --to standard|full` 로 같은 탭에서 이어 갑니다. 자식 세션·autopilot·무인 실행·자동 기동이 없는 환경에서는 묻지 않습니다. git 2.40 이상이 필요합니다.

- **리뷰가 길어지면 판정 턴이 남은 이의를 정함**: `run_review_turn.sh` 가 리뷰어 4회째부터 이의가 남아 있으면(그 뒤 2턴마다), 또는 작성자가 `- F2 — 범위 밖 요청. 근거: <생기는 조건>` 으로 답한 이의를 리뷰어가 열어 두면, 리뷰어 턴 뒤에 판정을 한 번 더 부릅니다. 판정은 이의마다 `지금 고침`·`알려진 한계`·`걷어냄` 중 하나이고, 작성자는 그 판정을 따르며 `알려진 한계` 는 다음 리뷰어가 `범위 밖:` 줄로 옮깁니다. 화면에 `judge:`·`judge verdict:` 줄이 나오고 세션 폴더에 `judge/`·`judge_runs.tsv` 가 생깁니다(턴 수에는 들어가지 않음). 판정은 읽기 전용으로 돌고, 실패해도 리뷰를 멈추지 않습니다. 기본은 켜짐·후보 Claude 하나이며 `rd-workflow/config/models.json` 의 `judge` 칸으로 끄거나(`"enabled": false`) 후보를 여럿 적습니다. herdr pane 안에서 돌리면 판정 과정을 옆 pane 에 보입니다(끄기: `RD_JUDGE_PANE=0`). 판정 결과는 `bash rd-workflow/scripts/rd review judge-stats [<디렉터리>...]` 로 모아 봅니다.
- **`/review-config` 로 판정 턴 설정 (full)**: 상태 출력에 판정 턴 블록이 붙고, 「판정 턴 꺼줘」「판정 후보를 claude opus 로 바꿔줘」 같은 요청과 `/review-config setup` 이 `models.json` 의 `judge` 칸을 고칩니다.
- **final diff review 공통 검토 기준**: 리뷰어가 PR 본문·테스트가 말하는 표본 수·실행 횟수를 실제 실행과 대조하고, 저장소에 있는 유틸을 두고 새로 짠 코드를 `제거:` 줄로 알리며, 워크플로 기록(`rd-workflow-workspace/` 의 `handoffs/`·`.lifecycle/`·`reports/`·`backlog/`)·lock 파일·빌드 산출물에는 지적하지 않고, `메모:` 줄은 턴마다 3줄까지만 씁니다.
- **새 설치의 리뷰어 Codex 모델이 `gpt-6.1-sol`**: `models.json.example` 을 복사해 새로 설치한 프로젝트는 리뷰어 Codex 모델로 `gpt-6.1-sol` 을 씁니다. 이미 `models.json` 이 있는 프로젝트는 그대로입니다.
- **작업 세션 모델을 AI 가 정하고 시작 보고에 적음**: 작업을 띄울 때 모델을 묻지 않고 정하며, 시작 보고(대화형 `/fr do` 는 착수 보고 표)에 모델과 이유를 적습니다. 사용자가 지정하면 그것이, 하나씩 띄울 때 `models.json` 의 `session.claude.model` 이 있으면 그 설정이 우선합니다.
- **완료 보고 자동 작성 설정이 `workflow.json` 하나로**: `rd-workflow/config/workflow.json` 의 `auto_completion_report` 만 읽습니다(없으면 `false` — 마감 때 물음). `PROJECT_CONTEXT.md` 의 `## Workflow Settings` 값은 더 읽지 않습니다. `/tpl update` 가 옛 값이 남은 프로젝트에 `M021 ASK`(옮길 곳)나 `M021 NOTICE` 를 냅니다. 파일은 바꾸지 않습니다.
- **promote 줄기 감시를 공유 데몬이 맡음**: promote 로 줄기를 띄우면 「감시: 공유 데몬에 등록했습니다」 가 나오고 호출 세션은 감시를 따로 걸지 않습니다. 사건이 생기면 `[rd-watch] …` 글이 호출 세션에 와서 새 턴이 시작됩니다. `~/.claude/settings.json` 에 `"crossSessionInbound": "accept"` 가 있어야 등록되고, 없으면 사유와 함께 옛 감시를 씁니다. 상태는 `rd watch status` 로 봅니다. 발행 결과 줄 끝에 `[요청 <seq>]` 가 붙습니다.
- **발행을 마친 작업 탭을 감시가 정리함**: `rd publish watch` 를 쓰는 호출 세션에서는 발행을 마친 herdr 작업 탭이 입력 대기가 되는 대로 닫히고 worktree·로컬 브랜치가 정리됩니다(`rd task list` 와 같은 조건). 감시 출력에 `탭 정리 <slug>:` 줄이 나옵니다. 공유 데몬을 쓰는 호출 세션은 성공 줄을 받으면 `rd publish tidy <slug>` 를 실행합니다.
- **발행 큐가 쌓여도 빠름, 끝난 요청은 보관 폴더로**: 요청 파일이 쌓여도 `rd publish next`·`watch`·`rd task list`·세션 시작 확인이 몇 초 안(보관본이 수천 건이어도 감시 훑기는 1초 안)에 끝납니다. 끝난 요청은 한 시간 뒤 `<git-common-dir>/rd-workflow/publish-queue/done/<slug>/<번호>.req` 로 옮기고 지우지 않습니다(7일 뒤 삭제 없어짐). `rd publish status` 목록의 「성공」 줄은 끝난 뒤 한 시간까지만 나옵니다. 같은 결과는 한 번만 알립니다.
- **읽을 수 없는 요청 파일이 있으면 발행 허가를 멈춤**: `rd publish next` 가 큐에서 읽을 수 없는 요청 파일을 만나면 뒤 요청을 허가하지 않고 rc 3 과 고칠 경로를 냅니다.
- **원격 중복 확인 시간 초과를 다시 시도함**: `rd publish request` 의 원격 중복 확인이 시간 상한에 걸리면 한 번 다시 시도하고, 끝내 못 하면 경고 뒤 요청을 받습니다. 그 요청을 허가할 때 경고가 붙고, 발행 때 `archive.sh` 가 다시 확인해 다른 구현이 있으면 발행하지 않습니다.
- **rebase 한 작업의 발행 요청을 받음**: 작업 worktree 를 rebase 한 뒤 `rd publish request` 가 「같은 작업의 다른 구현」 으로 거절하지 않고 원격 `fr/<slug>` 착수 표시를 rebase 된 커밋으로 바꾼 뒤 요청을 받습니다(`착수 표시 갱신:` 줄). 다른 clone 이 올린 커밋이 원격에 있으면 지금처럼 거절합니다.
- **무관한 미추적 파일이 발행을 막지 않음**: 기본 체크아웃에 발행과 무관한 미추적 파일이 있으면 경고와 목록만 내고 발행합니다. fr 브랜치가 들여오는 경로와 겹치면 멈춥니다. 커밋하지 않은 추적 파일 변경은 최대 60초 다시 확인한 뒤 남으면 멈춥니다(`RD_ARCHIVE_CLEAN_WAIT_MAX`, `0` 이면 기다리지 않음).
- **커밋 게이트가 이어 붙인 명령에 안내를 붙임**: 커밋 앞에 다른 단계를 `&&`·`;` 로 이어 붙인 명령이 막히면, 판정이 실행 전 상태로 났으니 앞 단계를 먼저 따로 실행하라는 두 줄이 붙습니다. 차단·통과 결과는 같습니다.
- **`/fr groom` 이 권장 판정을 바로 반영함**: 판정 권장표를 보인 뒤 권장대로 반영하고, 답에 따라 판정·범위가 달라지는 행만 묻습니다. 표 전체를 확인받으려면 `--ask` 를 붙입니다. 요약표에 「자동 반영 / 사용자 답」 과 되돌리는 방법이 나옵니다.
- **`/fr do` 줄기의 질문은 줄기 탭에서만**: 원격 변경이 필요한 발행 충돌과 사용자가 직접 실행할 명령 부탁도 줄기가 자기 탭에서 묻습니다. 선택 창이 답 없이 닫히면 대화 글로 바꾸지 않고 다시 띄웁니다. 호출 세션은 질문을 옮겨 묻지 않고 「`<s>` 탭에서 답을 기다립니다」 만 알리며, 권한 창은 「`<s>` 탭에서 권한 승인을 기다립니다 — <도구 이름>」 으로 알립니다. 줄기가 다른 저장소에 띄운 탭은 결과를 확인한 뒤 줄기가 닫습니다(닫지 못하면 마감 보고에 이유).
- **워크플로 문서를 상황 색인으로 나눔**: `WORKFLOW.md`·`AUTONOMY.md` 머리에 「상황 색인」 이 생기고, 발행 규칙은 `PUBLISH.md`, 실행 모드 판정은 `EXECUTION_MODE.md`, promote 는 `PROMOTE.md`, light 체크리스트는 `LIGHT.md`, 팀 PR·직접 PR 발행은 `TEAM_PR.md` 로 옮겼습니다(모두 `rd-workflow/docs/flows/`). 규칙 내용은 그대로입니다.

## 2026-12-05-150417

- **자동 로드 규칙이 3개로 줄어듦 — 갱신 때 사람이 지울 파일 있음**: `.claude/rules/rd-workflow/` 의 자동 로드 규칙이 `core.md`·`task-tracking.md`·`efficiency.md` 셋이 됩니다(6개 10,604자 → 3개 9,647자). 빠진 `judgment.md`·`writing-style.md`·`commit.md` 는 갱신 확인 화면에 삭제 후보로 나옵니다. 템플릿 사본 그대로면 지우고, 프로젝트가 고친 파일이면 `.claude/rules/rd-workflow/` 밖으로 옮겨 원문을 보존합니다. 프로젝트 `CLAUDE.md` 의 「rd-workflow 규칙」 목차는 프로젝트 소유라 갱신이 바꾸지 않으므로, 남은 세 줄은 사람이 지웁니다.
- **템플릿이 지운 파일을 이력으로 알아봄**: 배포본에 `rd-workflow/TEMPLATE_FILES_REMOVED`(예전 판이 배포했다가 뺀 경로 목록)가 생깁니다. `/tpl update` 의 분류는 이 목록에 있는 경로를 근거 「템플릿 원본 이력에 있던 경로 — 프로젝트 파일일 수 있음」 의 삭제 후보로 냅니다. 배포 목록이 없는 옛 설치본의 첫 갱신과, 이미 `keep` 으로 굳은 파일 모두 해당합니다. 3단계가 이 후보를 따로 보이고 경로마다 묻습니다. 답이 없으면 지우지 않고 다음 갱신에 다시 나옵니다.
- **`model-strategy.json.example` 을 지움**: 새 설치의 `rd-workflow/config/` 에 이 예시 파일이 없습니다. 기존 설치는 갱신 확인 화면의 삭제 후보로 나옵니다.
- **인계 문구에 작업 제목·개요가 붙음**: promote·`/fr do`·`rd task resolve-launch` 가 새 세션에 보내는 인계 문구가 `작업:`(`/fr do` 인계 제목)·`개요:`(FR summary, FR 이 없으면 REQUEST 의 User Goal) 줄로 시작합니다. 재료가 없으면 문구는 전과 같습니다.
- **자동 기동이 없을 때도 인계 문구를 출력함**: 자동 기동 백엔드를 쓸 수 없는 환경이나 자식 세션에서 `--handoff` 없이 promote 하면, 수동 기동 명령 뒤에 `promote: 새 세션에 붙여 넣을 인계 문구:` 와 붙여 넣을 문구가 나옵니다.
- **작업 탭이 정리 안내를 사용자에게 넘기지 않음**: promote·`/fr do` 가 띄운 작업 탭의 세션은 마지막 응답에 worktree·브랜치·탭 정리와 `rd task list` 를 적지 않습니다. 정리 잔여는 호출 세션에 넘기는 마감 보고에만 적습니다. 작업 worktree 안에서 발행한 뒤의 정리 잔여는 3건에서 2건(`[worktree] <경로>`, `[local-branch] fr/<slug>`)으로 줄고, 사유가 정리 주체(호출 세션, 없으면 사용자)를 밝힙니다. 사람이 `git worktree lock` 으로 잠근 worktree 는 지연 정리로 세지 않고 전처럼 수동 확인 항목을 냅니다.
- **발행을 마친 대기 탭을 `rd task list` 가 닫음**: 발행을 마친 작업의 탭이 pane 하나이고 세션이 입력 대기(herdr `idle`·`done`)이며 입력창에 보내지 않은 글이 없으면, `rd task list` 가 `탭 닫음: <slug>` 를 내고 탭을 닫은 뒤 같은 실행에서 worktree·로컬 브랜치를 정리합니다. 닫지 않으면 보류 줄에 `(탭: 세션이 작업 중)` 같은 사유가 붙습니다. `/fr do` 마감의 `close.sh` 는 탭을 직접 닫지 않고 `rd task list --close-tab-only <slug>` 로 그 줄기 탭만 닫습니다. 줄기가 작업 중이면 최대 60초 기다립니다(`RD_FR_DO_CLOSE_WAIT`, 0 이면 기다리지 않음). 닫기 직전 확인과 탭 닫기 사이 수십 ms 안에 붙여 넣은 글은 탭과 함께 사라질 수 있습니다.

## 2026-12-04-043145

- **모델·effort 는 `models.json` 한 파일에서만 정함**: 리뷰어·무인 세션·작업 세션·구현 subagent 의 모델과 effort 를 `rd-workflow/config/models.json` 에서만 읽습니다. `RD_REVIEW_CODEX_MODEL`·`RD_REVIEW_CODEX_EFFORT`·`RD_REVIEW_CLAUDE_MODEL`·`RD_REVIEW_CLAUDE_EFFORT`·`RD_REVIEW_EFFORT_OVERRIDE`·`RD_HEADLESS_CLAUDE_MODEL`·`RD_HEADLESS_CLAUDE_EFFORT` 환경 변수는 이제 아무 효과가 없습니다. CI·셸 설정에 이 값을 두었으면 `models.json` 으로 옮기십시오. `review-tools.json`·`model-strategy.json` 에 옛 모델·effort 키가 남아 있으면 적용하지 않고 옮길 칸을 알리는 경고를 냅니다. 작업 세션의 `RD_SESSION_MODEL`·`RD_SESSION_EFFORT` 와 `ralph_drain.sh --model`·`--effort` 는 그대로입니다. effort 값 `lowest`·`highest` 와 「낡은 Codex 모델」 알림, 작은 작업의 effort 하한, `claude --help` 확인이 없어졌습니다. `model_select.sh` 는 `show [review|session|subagent|headless]` 만 남았고, 설정은 파일을 직접 고치거나 `/review-config`·`/model-strategy` 로 고칩니다.
- **REQUEST review 를 지움**: `prepare_review_pipeline.sh request`(별칭 `request-review`)는 「알 수 없는 review-kind」 로 거부합니다. Status 허용값에서 `REQUEST review 대기` 가 빠졌습니다. task-state 에 이 옛 값이 남은 작업은 경고와 `rd task set-status "spec/plan 작성 중"` 안내를 내고 `spec/plan 작성 중` 으로 읽습니다. `REVIEW_TURN_LIMIT` 이 1 이상의 정수가 아니면 리뷰 세션을 만들지 않고 거부합니다.
- **worktree 정리가 git 무시 파일을 지우지 않음**: 정리 대기 worktree 에 git 이 무시하는 사용자 파일(예: `.env.local`)이 있으면 `rd task list` 와 발행 뒤 정리가 그 worktree 를 지우지 않고 보류합니다. 보류 줄에 파일 수와 경로, 모든 파일을 보이는 확인 명령이 나옵니다. 파일을 옮기거나 지운 뒤 다시 정리하면 됩니다. 통째로 무시되는 폴더(`node_modules/` 등), 기본 체크아웃에 같은 사본이 있는 파일, 워크플로 기록 파일, `.DS_Store` 같은 OS 파일은 정리를 막지 않습니다.
- **`/tpl update` 가 프로젝트가 만든 파일을 지우자고 하지 않음**: `classify` 가 템플릿이 배포하지 않은 파일을 `keep … 템플릿이 배포하지 않은 파일(프로젝트 소유)` 로 냅니다. 템플릿이 배포했다가 지운 파일만 `delete` 입니다. 배포 목록을 처음 받는 갱신 한 번은 그런 파일을 `ask` 로 내고 `apply --delete` 로도 지우지 않습니다. 같은 목록으로 self_test 의 mktemp 가드 대조도 템플릿 스크립트만 검사합니다.
- **`/tpl update` 가 worktree 작업을 알아봄**: worktree 에서 작업이 진행 중이면 갱신 전에 그 작업의 이름·단계·위치를 알리고 「먼저 마감 / 지금 갱신」 을 묻습니다.
- **M013 서두 `keep` 이 끝까지 적용됨**: 서두에 프로젝트 고유 문단이 있는 `CLAUDE.md` 에서 서두 질문에 `keep` 을 고르면 표식을 넣고 `APPLIED` 로 끝납니다. 다음 갱신은 서두를 묻지 않습니다.
- **수렴한 리뷰 세션 닫기가 fr 브랜치 없는 작업에도 적용됨**: 기본 브랜치에서 한 작업도 `rd review seal` 이 같은 작업의 수렴한 세션을 `closed` 로 닫고 그 `SESSION.md` 를 알립니다.
- **자동 기동이 남은 인계 문구를 Enter 로 복구**: promote 의 세션 자동 기동이 「작업 시작을 확인하지 못함」 이어도 입력창에 인계 문구가 남아 있으면 Enter 를 한 번 보내 시작합니다. 그래도 확인하지 못하면 `bash rd-workflow/scripts/rd task resolve-launch <slug>` 로 다시 확인합니다. promote 출력에 `promote: 기동 사유 — …` 줄이 생깁니다. 승인 창이 떠 있거나 상태를 판정할 수 없는 세션에는 키를 보내지 않습니다.
- **`self_test.sh publish` 그룹**: 발행 경로 시험이 `publish` 그룹으로 나뉘어 `self_test.sh lifecycle` 이 약 24분에서 약 8분으로 줄었습니다. `archive.sh`·`promote.sh`·`_submodule_common.sh`·팀 PR·직접 PR 스크립트를 고쳤으면 `lifecycle publish` 를 함께 고릅니다(`core.md` 「워크플로 인프라 검증」 에도 적었습니다).
- **FR 인덱스를 읽는 명령의 오판 정리**: 행 끝 `|` 를 생략한 행이 있어도 `/fr do`·autopilot·`fr_relations.sh` 의 고르기가 멈추지 않습니다. 우선순위는 `P0` < `P1` < … < `P10` < `-` 처럼 숫자 순입니다. 같은 선행을 두 번 적어도 한 번만 보입니다. `/fr do` 의 줄기 묶기는 related files 의 함수 이름을 경로로 보지 않습니다. `rd task fr-done` 은 칸 정렬을 확인할 수 없는 행을 바꾸지 않고 실패로 알립니다.
- **고부하에서 섞이던 `setpgid` 오류 줄이 사라짐**: archive·발행 큐·promote·`rd pr` 출력에 가끔 섞이던 `child setpgid … Operation not permitted` 줄이 나오지 않습니다. 시간 상한에 걸린 프로세스 그룹도 바로 정리됩니다.

## 2026-12-03-045046

- **`publish_approval: auto` — 묻지 않고 발행**: `rd-workflow/config/workflow.json` 의 `publish_approval` 에 셋째 값 `auto` 가 생겼습니다. 프로젝트가 발행을 미리 승인해 두는 값입니다. 호출 세션이 없는 작업(직접 연 세션, 기본 체크아웃에서 한 작업, 호출 세션 소실)도 `rd publish request`(대기 중 소실이면 `rd publish wait`)가 종료 코드 12 와 발행 전 예고(발행 방식·merge·미push 커밋 수)를 내고, 세션이 묻지 않고 `archive.sh --auto-publish` 를 실행한 뒤 실제 결과를 보고합니다. 호출 세션이 있는 작업은 지금처럼 큐를 거칩니다. `rd pr open` 의 `pr` 반영도 묻지 않습니다(`push` 반영은 그대로 사용자 승인). `auto` 는 기본 브랜치에 커밋해 push 해야 인정되고(작업 브랜치에서만 켜면 경고 뒤 기본 브랜치 값), 이의를 덮은 종결·검증 안 된 마커·리뷰가 보지 않은 미push 커밋·다른 발행 진행 중·우회 옵션이 있으면 「자동 발행하지 않습니다 — <사유>」 와 함께 지금처럼 묻습니다. `archive.sh --auto-publish` 는 발행 락 안에서 같은 자격을 다시 보고, 기본 브랜치 push 는 확인한 원격 끝을 lease 로 겁니다. 기본값(`caller`)과 `user` 의 동작은 그대로입니다. 켜는 줄: `"publish_approval": "auto"`.
- **`archive.sh` 가 기본 브랜치 push 결과를 한 줄로 냄**: 원격 모드의 기본 브랜치 push 가 성공하면 `archive: push 완료 — origin/<기본 브랜치> <이전>..<새> (커밋 N개)` 를 냅니다. git 이 보고한 실제 변경으로 세고, 이미 같으면 「올린 커밋 0개」 입니다. 태그 push 전에 나오므로 태그만 실패해도 남습니다.
- **결함 보고 파일 커밋이 봉인을 막지 않음**: `rd-workflow-workspace/reports/workflow-defects/` 가 워크플로 기록 경로가 됐습니다. 검증 증거를 남긴 뒤 결함 보고 파일을 커밋해도 `rd review seal` 이 「검증 증거가 현재 트리와 다릅니다」 로 거부하지 않아 검증을 다시 돌리지 않습니다. `아카이브 보류` 에서 결함 보고만 담은 커밋도 커밋 게이트가 받습니다. 템플릿을 갱신하기 전에 봉인한 작업은 발행 때 옛 목록으로 한 번 더 대조해 받아 주고 경고 한 줄을 냅니다.
- **설계 문답 skill `brainstorming` 이 템플릿에 들어옴**: 무엇을 왜 만드는지가 덜 정해진 요청에서 열린 질문으로 의도를 끌어내고, 접근 방식을 사용자와 견줘 고른 뒤 설계를 씁니다. `request-to-reviewed-plan` 이 `full` spec 을 쓰기 전에 이 조건일 때만 부르고, 설계는 그 절차의 spec 이 됩니다(문서를 두 벌 만들지 않습니다). 사용자가 이름으로 불러도 됩니다. 자율 진행(`/autopilot`, `/fr do` 줄기)에서는 부르지 않습니다. 원본은 https://github.com/obra/superpowers 의 `skills/brainstorming`(v7.0.2, MIT License)이고 `LICENSE` 를 함께 둡니다. 화면 목업 보조(브라우저에 목업을 띄우는 기능)는 넣지 않았습니다. 고친 곳은 `SKILL.md` 끝 출처 주석에 있습니다. `/tpl update` 의 skill 재설치가 새 skill 을 프로젝트(`.claude/skills/`)에 설치합니다. 계정(`~/.claude/skills/`)에 같은 이름의 `brainstorming` 이 있으면 Claude Code 는 계정 사본을 보이고 템플릿 사본은 가려집니다. skill 목록에 보이는 설명문이 「Run a design Q&A …」로 시작하면 템플릿 사본입니다. 템플릿 사본을 쓰려면 계정 사본을 지우거나 이름을 바꿉니다.
- **`/fr do` 설계 문답 회차의 묻는 방식**: 줄기가 결정 가지를 하나씩 따라가며 묻고, 앞 결정에 달린 결정은 앞 답을 받은 뒤에 묻습니다. 질문마다 추천 답과 이유를 붙이고, 코드·git 기록·문서로 답할 수 있는 것은 묻지 않습니다. 인계 문구가 특정 계정 규칙의 제목을 인용하지 않습니다.
- **seal 이 수렴한 리뷰 세션을 `closed` 로 닫음**: `rd review seal` 이 마커를 쓴 뒤 그 세션과, 같은 작업의 수렴한 세션(`awaiting-user` + Open Issues `- 없음`)을 `closed`(Closure Reason `reviewer-no-objection`)로 닫고 닫은 `SESSION.md` 경로를 알립니다. 그 파일을 seal 뒤 기록 커밋에 함께 넣습니다. 같은 작업의 세션은 같은 fr 브랜치에서 만든 세션과, 기본 체크아웃에서 만들어 promote 가 옮긴 기획 세션(`fr-branch: null` — promote 와 같은 귀속 기준: spec/plan 리뷰는 폴더 이름의 작업 slug, request-review 는 `short-title`)입니다. 미해결 이의가 남은 세션은 그대로입니다. 그래서 마감한 작업의 세션이 쌓이지 않고, `/tpl update` 0단계가 진행 중 작업이 없는데도 「열린 review 세션」 으로 멈추지 않습니다. seal 뒤(기록 커밋·main 병합 뒤)의 재확인은 `--reopen` 이 아니라 새 세션(`prepare_review_pipeline.sh diff --base <review-head-oid>`)으로 합니다. 갱신 전에 쌓인 `awaiting-user` 세션은 그대로 남습니다.
- **`verify_record.sh` 가 커밋된 증거 파일을 지우지 않음**: 검증 전에 증거를 지우지 않고 무효 표시(`exit-code=pending`)로 덮어씁니다. 검증이 실패하면 `exit-code=<종료 코드>` 로 남아 seal 이 받지 않습니다. 증거를 커밋한 뒤에도 git 추적 파일 목록으로 작업 트리를 복사하는 검증 명령이 그대로 돕니다.
- **소비 프로젝트의 self_test 고정 FAIL 두 건이 사라짐**: archive·발행 테스트가 프로젝트 루트 `.gitignore` 대신 템플릿 `.gitignore` 사본(`rd-workflow/scripts/fixtures/template.gitignore`)을 씁니다. 프로젝트가 `.gitignore` 에 줄을 더해도(예: `rd-workflow-workspace/handoffs/`) 테스트가 깨지지 않습니다. 템플릿 개발 저장소의 self_test 도 worktree archive·submodule 발행 테스트를 그런 프로젝트 모양(루트 `.gitignore` 가 `rd-workflow-workspace/handoffs/` 를 무시)의 임시 호스트에서 돌려, 테스트가 다시 호스트 `.gitignore` 를 읽으면 개발 단계에서 FAIL 합니다. 템플릿 개발 저장소 전용 mktemp 가드 스텝 셋은 소비 프로젝트에서 `dev repo 아님` 으로 건너뜁니다.
- **`/tpl update` 가 `미전파` 파일을 새로 만들지 않음**: 프로젝트에 `README.md` 같은 `미전파` 경로가 없어도 템플릿 사본을 넣지 않습니다(전에는 배포 저장소 소개문이 프로젝트 루트에 생겼습니다).
- **M009 가 옛 요청서 인덱스에서 멈추지 않음**: `FUTURE_REQUESTS.md` 에 「## 파일 분리」 절이 없으면 배포본 절을 옮겨 넣습니다. 배포본 형태(「이 파일」 행에 `blocked` 서술)가 이미 있으면 서술을 더하지 않아 두 번 들어가지 않습니다.
- **새 `CLAUDE.md` 목차 절의 끝 문장**: 「이 파일의 `## 프로젝트 규칙` 절(없으면 만든다)에 대체할 규칙을 이름으로 적는다」 로 바뀌었습니다. M013 이 목차 절을 붙인 프로젝트에 `## 프로젝트 규칙` 절이 없어도 문장이 맞습니다. 이미 목차 절이 있는 프로젝트의 문장은 바꾸지 않습니다.

## 2026-12-02-153127

- **superpowers 플러그인이 필요 없어짐**: 템플릿의 규칙·skill·사용 설명서가 superpowers 를 전제하지 않습니다. 항상 로드되는 `core.md` 의 「Workflow 우선순위」 에서 superpowers 를 부르는 문장과 「superpowers skill 을 부를 때의 규칙」 을 지웠고, 구현의 기본은 세션이 직접 구현하는 것입니다. 템플릿 밖에서 쓰지 않으면 플러그인을 꺼도 됩니다. `/fr do` 의 「설계 문답」 인계 문구는 brainstorming 없이 「코드를 읽은 뒤 설계 질문을 이 탭에서 사용자에게 직접 묻는다」 로 바뀌었고 기능은 같습니다.
- **리뷰 종결을 막는 이의가 두 종류로 좁아짐**: 제품·워크플로 스크립트의 동작 결함(요청·AC·spec 과 다른 동작 포함)과 테스트가 실제 실수를 잡지 못하는 경우만 종결을 막습니다. `CURRENT_TASK.md` 정합, 변이 결과표·PR 본문·완료 보고·REQUEST 의 형식, 범위 밖의 기존 결함은 `메모:`·`제거:` 줄로만 적습니다. 변이 확인은 Author 가 필요할 때 쓰는 선택 수단입니다.
- **드문 환경 지적은 첫 리뷰 턴부터 `범위 밖:` 줄로 적음**: 리뷰어는 첫 Reviewer 턴부터 드문 환경에서만 생기는 문제를 이의 대신 `범위 밖: <위치> — <내용> — <생기는 조건>` 줄로 적고, Author 는 고치지 않습니다. 6턴 뒤에 범위를 좁히던 `REVIEW_SCOPE_NARROW_AFTER` 는 없어졌습니다. 작업 마감 응답(발행 뒤)이 `범위 밖:` 목록을 보이고 FR 로 등록할지 한 번에 묻습니다. 무인 실행은 묻지 않고 완료 보고에 목록만 남깁니다.
- **리뷰가 사용자를 부르는 경우가 둘로 줄어듦**: 턴 한도 기본값은 20(`REVIEW_TURN_LIMIT`), autopilot 은 50 그대로입니다. 이의가 남아도 Author 가 고치거나 코드·실행 근거로 반박해 Reviewer 가 받아들일 때까지 턴을 잇습니다. `awaiting-user` 는 요구사항·범위가 바뀌는 선택이 필요할 때와 턴 한도에 닿았을 때뿐이고, 결함인지 아닌지에 대한 이견은 사용자에게 넘기지 않습니다.
- **마감 때 AI 가 FR 을 등록하지 않음**: 완료 보고 `## 정리 후보` 는 목록 하나이고, FR 등록은 사용자가 `/fr add` 로 고릅니다. `FR 등록: <slug>` 선택지와 `archive.sh` 의 「후속 FR 확인」 경고(`followup_check.sh`)가 없어졌습니다. `/fr do` 호출 세션도 후보를 목록으로만 보입니다.
- **REQUEST review 를 spec/plan review 가 함께 함**: `full` 절차에서 REQUEST review 단계가 빠집니다. `prepare_review_pipeline.sh spec-plan` 의 Review Target 첫 줄이 `REQUEST.md` 이고, spec/plan review 종결 기록에 `request=` 해시가 붙습니다. `/implement-reviewed-plan`(full) 은 종결 뒤 REQUEST 가 바뀌었으면 재리뷰로 보냅니다. 상태 전이 `대기 중 → spec/plan 작성 중` 이 생겼고, `REQUEST review 대기` 는 옛 작업 호환으로만 남습니다.
- **리뷰 턴 파일을 git 추적에서 뺌(M020)**: 새 리뷰 세션의 턴 파일(`rd-workflow-workspace/handoffs/review_pipeline/<세션>/turns/`)이 `git status`·커밋에 나오지 않습니다. `SESSION.md`·`CHECKPOINT.md`·`reviewer_runs.tsv`·측정 파일과 리뷰 요약 보고는 계속 커밋합니다. archive·`rd task list` 가 작업 worktree 를 지울 때 턴 파일을 기본 체크아웃의 같은 경로로 복사하고, 같은 경로에 다른 파일이 있거나 복사가 실패하면 worktree 를 지우지 않고 사유와 `cmp` 확인 명령을 보입니다. 갱신 뒤 할 일: 이미 추적 중인 턴 파일은 그대로 남습니다. 빼려면 `MIGRATIONS.md` M020 의 명령을 실행합니다. 작업 worktree 에서 갱신하면 그 worktree 를 `rd-turns-carry:` 이유로 잠그고 발행 순서를 안내합니다.
- **skill 버전 대조를 세션 시작 안내로 바꿈**: skill 을 부를 때 버전 대조 명령을 먼저 실행하지 않고, 판이 맞지 않아도 skill 진행을 멈추지 않습니다. 세션 시작 hook 이 `.claude/skills/`·`~/.claude/skills/` 에 설치된 rd-workflow skill 의 판이 `rd-workflow/VERSION` 과 다르면 `[rd-workflow] skill 버전 불일치 — …` 안내와 설치 경로·판·해결 방법을 냅니다. `install_claude_skills.sh personal copy` 로 설치한 skill 폴더에는 `.rd-version` 파일이 생깁니다.
- **대화형 `/autopilot` 의 마감이 발행 승인을 거침**: 작업 세션은 `rd publish request` 로 발행을 요청합니다. 종료 코드 0 이면 호출 세션의 허가를 기다려 `rd publish run` 을, 10 이면 사용자에게 한 번 묻고 `archive.sh` 를 실행합니다. 자동 기동한 호출 세션은 `rd publish watch` 를 띄우고 `rd publish next` 로 허가합니다. 전에는 마무리 선택지의 추천안을 자동으로 골라 승인 없이 `archive.sh` 를 불렀습니다.
- **`/fr do` 줄기가 사용자에게 자기 탭에서 직접 물음**: 줄기 인계 파일에 「사용자에게 직접 묻는 질문」 절이 붙습니다. 줄기는 되돌리기 어려운 선택·외부 발행 승인(예: PR 리뷰 올리기)·설계 문답을 자기 탭의 선택 창으로 묻고, 선택지에 결정에 필요한 값을 모두 넣습니다. 호출 세션은 「`<줄기>` 탭에서 답을 기다립니다」 한 줄만 알리고, 답을 기다리는 탭에는 자동 압축(`/compact`)을 보내지 않습니다. 호출 세션에 보내는 질문은 호출 세션이 답할 수 있는 것(다른 줄기 소유 파일 수정, 발행 충돌, 되돌리기 쉬운 선택)으로 좁혀집니다.
- **hook 가드가 macOS Apple Silicon 바이너리로 돎**: hook 입력 해석과 커밋 판정(`pre_commit_archive_gate`)을 Rust 바이너리(`rd-workflow/scripts/rd-core-bin/`, 소스 `rd-workflow/scripts/rd-core/`)가 맡습니다. Apple Silicon 에서는 판정이 같고 jq·python3 가 없어도 됩니다. 그 밖의 환경(Intel Mac·Linux)이거나 바이너리를 쓸 수 없으면 해당 가드가 꺼지고(도구 호출을 막지 않음) 세션마다 한 번 `[rd-core] hook 가드가 꺼졌습니다 — …` 또는 `[rd-core] 커밋 판정 가드가 꺼졌습니다 — …` 알림이 나옵니다. 템플릿 sync 때 `rd-workflow/scripts/hooks/_commit_scan.awk` 가 삭제 후보로 나옵니다. 남겨 두어도 어떤 스크립트도 부르지 않습니다.
- **발행 큐의 다음 행동 판정을 바이너리가 맡음**: `rd publish` 의 다음 행동 문구는 같습니다. 바이너리를 쓸 수 없으면(Apple Silicon 이 아닌 환경 포함) 명령을 멈추지 않고 다음 행동 자리만 `다음 행동 판정 불가 — <사유>` 로 나옵니다. 상태 전이와 종료 코드는 그대로입니다. 이 문구를 본 뒤 할 일은 `rd-workflow/docs/guides/rd-core-contract.md` 「사용자가 할 일」 에 있습니다.
- **FR 고르기·관계 판정이 빨라지고 `pick.py` 가 `pick.sh` 로 바뀜**: `/fr list`·`/fr pri`·autopilot 선택·`ralph_drain.sh`·`/fr do` 고르기의 출력은 같고, 명령마다 0.7~0.9초가 0.02~0.04초로 줄었습니다. `/fr do` 의 고르기 명령은 `bash rd-workflow/scripts/fr_do/pick.sh` 이고 `fr_do/pick.py` 는 지워집니다. 갱신 때 진행 중인 `/fr do` 회차가 옛 `do.md` 대로 `pick.py` 를 부르면 「파일 없음」 으로 멈춥니다. 진행 중인 회차가 없을 때 갱신하면 이 문제가 없습니다. 바이너리를 쓸 수 없는 환경에서는 `/fr list` 가 관계 판정 없이, `/fr pri` 가 의존 관계 없이 결과를 내고, `/fr do` 고르기와 autopilot 자동 선택은 사유를 보이고 멈춥니다.
- **긴 커밋 명령의 커밋 판정이 빨라짐**: 긴 커밋 명령(예: 20KB 한국어 heredoc 본문)에서 아카이브 커밋 검사(`pre_commit_archive_gate`)가 48~79초 걸리던 것이 0.1초 안에 끝납니다. 판정 결과는 같습니다.
- **자기 worktree 삭제 가드가 한글이 든 명령도 막음**: `echo x >메모.txt; trash <자기 worktree>` 처럼 한글이 든 명령에서도 자기 worktree 삭제를 막습니다. 해석기가 비정상 종료해 판정하지 못하면 명령을 통과시키고 `[guard] 자기 worktree 삭제 가드가 이 명령을 판정하지 못해 통과시켰습니다 — …` 알림을 냅니다. 전에는 조용히 통과했습니다.

## 2026-11-27-002331

- **gate 가 건드린 worktree 의 상태로 판정함**: 기본 체크아웃에서 시작한 세션이 작업 worktree 를 건드려도, gate 가 그 worktree 의 REQUEST·task-state·리뷰 기록·index 로 판정합니다. 대상은 subagent 의 공유 상태 파일 쓰기 차단(`implementation_gate`)과 아카이브 커밋 검사(`pre_commit_archive_gate`)입니다. 편집은 그 파일이 속한 worktree, 커밋은 커밋 위치의 worktree 로 정하고, 한 명령이 여러 worktree 에 커밋하면 각각 판정합니다. 다른 저장소는 판정하지 않고, git 밖이면 예전처럼 판정합니다. 판정 기준이 hook 을 실행한 체크아웃과 다르면 차단 메시지에 `[guard] 판정 기준 worktree: <경로>` 를 붙입니다. worktree 에서 시작한 세션(promote 가 띄운 작업 탭 등)의 판정은 그대로입니다.
- **낡은 Codex 리뷰 모델 알림**: 리뷰 세션을 만들 때(`init_review_pipeline.sh`·`prepare_review_pipeline.sh`) 이번 리뷰를 Codex 가 맡고 Codex 모델이 계열 최신이 아니면 한 번 알립니다. 대상은 고정 이름(`RD_REVIEW_CODEX_MODEL`·`models.json`)과 `~/.codex/config.toml` 의 모델입니다. 경고는 이번만 옛 모델로 진행(선택 1)과 옛 모델을 계속 쓰고 기록(선택 2)을 보입니다. 선택 2 는 `bash rd-workflow/scripts/model_select.sh keep-codex-model <현재 모델> <새 모델>` 로 사용자 단위 파일 `<상태 폴더>/rd-workflow/codex-model-keep.tsv`(`XDG_STATE_HOME` 또는 `$HOME/.local/state`)에 기록하며, 같은 계열에 더 새 모델이 나오면 다시 알립니다. 리뷰 턴마다 나오던 Codex 「고정됨, 낡을 수 있음」 경고는 없어졌습니다(Claude 고정 이름 경고는 그대로입니다).
- **직접 설치 PR 발행이 기록 파일 충돌을 자동 병합함**: 직접 설치 PR 발행(`archive_publish=pr`)에서 기본 브랜치와 충돌하는 파일이 기록 파일뿐이면, 첫 발행과 열린 PR 을 갱신하는 재발행 모두 push 전에 자동 병합하고 충돌 없는 PR 을 올립니다. 병합 커밋과 해소한 기록 파일 목록을 알립니다. 자동 병합을 못 하면(기록 파일 밖 충돌, `merge.verifySignatures` 설정, 무시 파일 겹침 등) 병합 없이 PR 을 올리고 사유별 다음 행동을 경고합니다. push 뒤 끊긴 발행은 같은 `rd publish request` 로 이어 가고, 발행 큐는 그 재개 요청을 로컬 기본 브랜치 충돌로 막지 않습니다.
- **작업 탭의 모델·effort 선택과 부모 effort 상속**: promote·대화형 `/fr do` 가 띄우는 작업 탭의 모델·effort 를 `rd-workflow/config/models.json` 의 `session.claude.model`·`session.claude.effort` 로 고릅니다(템플릿 기본값은 비어 있음). 한 번만 바꿀 때는 `RD_SESSION_MODEL`·`RD_SESSION_EFFORT` 를 쓰고, 넘기지 않으려면 `default` 를 줍니다. 아무 설정이 없으면 작업 탭이 부모 세션의 모델과 effort 로 뜹니다(effort 상속은 새 동작). promote 가 고른 값과 출처를 한 줄로 보이고, 수동 기동 안내 명령에도 같은 값이 들어갑니다. Claude CLI 가 `--effort` 를 받지 않으면 경고 뒤 effort 없이 띄웁니다. 옛 `model-strategy.json` 의 `session_model` 은 읽기만 하고 `models.json` 으로 옮기라고 안내합니다.
- **`/fr do --headless` 의 모델·effort 선택**: `/fr do --headless --model <모델> --effort <effort>` 로 그 회차의 모델·effort 를 고릅니다. 플래그가 없으면 `RD_HEADLESS_CLAUDE_MODEL`·`RD_HEADLESS_CLAUDE_EFFORT`, 그다음 `rd-workflow/config/models.json` 의 `headless.claude.model`·`headless.claude.effort` 를 칸마다 따로 씁니다. 모두 없으면 CLI 기본값입니다. 착수 보고·로그·요약에 고른 값과 출처가 나옵니다. 값이 틀렸거나 `claude` 가 옵션을 지원하지 않으면 세션을 띄우기 전에 멈춥니다.
- **`/fr do` 호출 세션이 줄기의 질문을 중계하지 않음**: 대화형 `/fr do` 에서 줄기가 사용자에게 직접 묻는 설계 질문·답변 완료·승인 다이얼로그를 호출 세션이 다시 알리지 않습니다. 사용자는 herdr 탭에서 직접 보고 답합니다.
- **seal 거부 안내가 바로 실행할 명령을 보여 줌**: seal 이 거부되면 세션 상태별로 다음 명령을 세션 절대 경로까지 채워 보입니다(수렴 세션은 `--reopen`, 종결 세션은 새 세션, 미해결 이의는 `--decision`·`--override`, 턴 한도는 `--extend-turns <N>`, 이전 형식 세션은 `--legacy-unverified`). SESSION.md 의 Status·Closure Reason 을 손으로 고치라는 안내는 없어졌습니다.
- **종결된 리뷰 세션 뒤 재확인 순서 안내**: closed 세션에 `run_review_turn.sh` 를 실행하면 옵션과 상관없이 재확인 순서를 안내합니다. diff 리뷰는 `prepare_review_pipeline.sh diff --base <그 세션의 review-head-oid>` 완성 명령을 냅니다. 종결 세션 뒤 `diff review 대기` 상태의 커밋 게이트는 seal 경로와 재확인 경로를 안내합니다.
- **final diff review 가 검사 약화를 점검함**: 리뷰어가 diff 의 검사 끄기 주석(`@ts-ignore`·`eslint-disable`·`noqa` 등), `.skip`·테스트 파일 삭제, assertion 제거, 임계값 하향, 통과만 시키는 stub 을 찾습니다. 그 사유가 REQUEST·spec 에 없으면 종결을 막는 이의로 냅니다.
- **fr 브랜치 없는 작업의 명령 대상 판정**: 기본 체크아웃에서 fr 브랜치 없이 진행 중인 작업이 있으면, 대상 없이 부른 `rd task set-status`·`rd pr open`·`rd pr check --apply` 가 그 작업을 바꿉니다. 작업이 없는 체크아웃에서 대상 없이 `rd task set-status` 를 부르면 다른 작업을 자동으로 고르지 않고 목록과 `--task <slug>` 사용법을 보이며 멈춥니다. `rd pr check` 표와 `rd task list` 의 명령은 `cd '<작업 체크아웃>' && ` 로 시작합니다.
- **Issue 선점 기록이 Issue URL 을 씀**: `/fr take` 로 만든 FR 의 `github-issue` 칸이 `owner/repo#N` 대신 Issue URL 이 됩니다. 선점·끊긴 선점 표시가 실제 호스트 URL 을 쓰고, 다른 호스트의 같은 번호 Issue 를 따로 선점할 수 있습니다. 옮겨진 Issue 는 선점하지 않고 옮긴 주소를 알립니다. 장부 행만 지우는 `forget` 은 호스트를 붙여 부릅니다(`forget <호스트>/<owner>/<repo> <번호>`).
- **Gemini 리뷰 도구 안내 정리**: Gemini 리뷰 어댑터는 이미 없으므로 `/review-config` 가 Gemini 를 감지하거나 선택지·우선순위 예시·모델 질문으로 내지 않습니다(권장 우선순위 `codex → claude`). 기존 `review-tools.json` 우선순위에 어댑터 없는 도구가 있으면 `/review-config` 상태 출력이 도구마다 경고하고, setup 은 그 도구를 빼고 저장합니다. 리뷰 턴은 `어댑터 없음, 건너뜀: gemini — … /review-config setup` 으로 알립니다. `model_select.sh set-legacy tools.gemini.*` 는 거부됩니다. 예시 설정·설치 안내·`config_reference.md`·`USER_MANUAL.md` 에서 Gemini 안내를 지웠습니다. 직접 추가한 어댑터(`adapter_<도구>.sh`)는 도구 목록에 남습니다.
- **바쁜 머신에서 끝난 작업 정리가 보류되지 않음**: 다른 작업이 함께 도는 머신에서 `rd task list` 와 archive 가 끝난 작업의 worktree 를 「점유 판정불가」로 보류하던 일이 줄어듭니다. 프로세스 목록을 찍은 뒤 끝난 프로세스와 setuid 프로그램으로 계정이 바뀐 프로세스를 점유로 세지 않습니다. 정리가 한 번에 끝나 다시 실행할 필요가 줄어듭니다.
- **대화형 `/fr do` 가 줄기마다 모델·effort 를 고름**: 착수 보고 표에 「모델·effort」 칸과 근거가 붙고, 줄기마다 그 값으로 작업 탭을 띄웁니다. 기준표는 Opus 고정에 effort 3단계입니다(문서·skill 문구만 `medium`, 스크립트 변경 `high`, lifecycle·리뷰·발행 엔진·FR 3건 묶음·큰 feature `xhigh`). 값은 사용자의 줄기별 지시 > 회차 플래그 > 기준표 순서로 정합니다. 대화형에서도 `/fr do --model <값> --effort <값>` 을 받습니다. 띄운 뒤 줄기마다 실제 적용 값과 출처가 한 줄씩 나오고, 값이 틀리면 어느 줄기도 띄우지 않고 이유를 알립니다.
- **`rd pr sync` 가 사용자 git 병합 설정을 따라가지 않음**: 브랜치에 `mergeOptions=--squash` 가 있어도 sync 가 끝나면 작업 worktree 가 push 한 병합 커밋에 있습니다. 서명 확인 설정(`merge.verifySignatures`, `mergeOptions` 의 `--verify-signatures`)이 켜져 있으면 원격·색인·작업 worktree 를 바꾸지 않고 멈추고, 기본 브랜치 끝 커밋의 서명 확인 명령과 복구·설정 끄기 순서를 안내합니다. 끝나지 않은 병합(`MERGE_HEAD`)이나 진행 중인 cherry-pick·revert 가 있어도 아무것도 바꾸지 않고 멈춥니다. 수동 복구 안내의 병합 명령은 `git merge --no-squash origin/<기본>` 입니다.
- **닫힌 PR 의 작업 폐기 안내가 두 단계로 바뀜**: `rd pr check`·`rd pr sync`·발행의 닫힌 PR 안내가 `/fr status <slug> dropped` 다음에 `cd <기본 체크아웃> && bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task <slug>` 한 줄을 냅니다. 어느 폴더에서 실행해도 그 저장소의 작업만 정리합니다. 원격 착수 표시 브랜치는 rollback 이 지웁니다.
- **대상 없이 부른 발행·취소가 작업을 자동으로 고르지 않음**: 작업이 없는 위치(기본 체크아웃 등)에서 `--task` 없이 부른 `archive.sh`·`promote_rollback.sh` 는 진행 중 작업이 1건이어도 고르지 않고 멈춥니다. 작업 목록과 `--task <slug>` 사용법을 냅니다. 이렇게 부르던 자동화는 `--task` 를 붙여야 합니다. `archive.sh --fr-branch <브랜치>` 만 주면 대상 판정 없이 그 브랜치를 발행합니다.
- **기본 체크아웃 작업의 발행 재시도**: fr 브랜치 없는 작업의 발행이 정리 커밋 뒤 멈춘 상태에서 대상 없이 `archive.sh` 를 다시 부르면 그 작업의 재시도로 보고 이어서 발행합니다. push 가 두 번 이상 실패해도 같습니다. 다른 작업을 발행하려면 `--task` 를 붙이라고 알립니다.
- **다른 FR 의 선점 행을 남기면 알림**: 발행이 Issue 선점 장부에서 다른 FR 에 연결된 행을 지우지 않고 남기면 `archive: 다른 FR(<FR>)에 연결된 선점 행 … 은 남겼습니다` 줄을 냅니다.
- **낡은 Codex 모델 알림**: 리뷰 세션을 만들 때 이번 리뷰를 Codex 가 맡고 모델이 계열 최신보다 낮으면 경고를 한 번 냅니다. 새 모델 이름과 늘 최신을 쓰는 설정 명령, 선택지를 함께 보입니다. 옛 모델을 계속 쓰려면 `bash rd-workflow/scripts/model_select.sh keep-codex-model <현재 모델> <새 모델>` 로 기록하고, 같은 조합은 다시 알리지 않습니다(사용자 단위 파일 `${XDG_STATE_HOME:-~/.local/state}/rd-workflow/codex-model-keep.tsv`). 대화형 AI 는 첫 리뷰 턴 전에 선택지를 묻고, 무인 실행은 「이번만」 으로 진행한 뒤 보고에 경고를 옮깁니다. 리뷰 턴의 Codex 「고정 이름입니다」 경고는 없어졌습니다.
- **구현 subagent 의 모델·effort 를 `models.json` 에서 고름**: implement-reviewed-plan·autopilot 이 subagent 를 띄우기 전에 `bash rd-workflow/scripts/model_select.sh subagent` 로 `rd-workflow/config/models.json` 의 `subagent.claude.model`·`subagent.claude.effort` 를 읽어 Agent 도구 `model`·`effort` 인자로 넘기고, 적용값과 출처를 사용자에게 보입니다. 템플릿 기본값은 비어 있고, 설정하지 않으면 모델 `sonnet`, effort 미전달로 종전과 같습니다. 옛 키 `model-strategy.json` 의 `subagent` 는 칸이 비어 있을 때만 읽고 `models.json` 으로 옮기라고 안내합니다. `/model-strategy` 가 선택을 `models.json` 에 쓰고(`model-strategy.json` 은 더 이상 쓰지 않음), `model_select.sh set` 이 `subagent.claude.model`·`subagent.claude.effort` 를 받습니다.
- **`/fr do` 감시가 작업 중인 줄기의 컨텍스트 초과도 알림**: 감시가 턴이 끝난 줄기만이 아니라 작업 중(working)인 줄기의 컨텍스트 비율도 상태줄에서 읽습니다. 85% 이상이면 한 번, 100% 이상이면 「긴급」 으로 한 번 더 알립니다. 같은 체크아웃에서 감시가 여럿 돌면 하나만 알립니다. 작업 중에 보낸 `/compact` 는 지금 턴이 끝난 뒤 실행된다는 점을 `/fr do` 안내에 적었습니다.
- **`/fr do` 호출 세션이 압축을 건너뛴 이유를 알림**: 호출 세션의 자기 압축이 대기 상한에서 건너뛰면 결과 줄에 이유를 한 문장으로 적습니다. 「상태줄의 컨텍스트 표시를 읽지 못함」 은 회차마다 처음 한 번만 알리고, 승인 창·작업 중·입력 중 같은 일시 사유는 건너뛸 때마다 알립니다.
- **`/fr-groom` skill**: idea FR 검증(groom)을 별도 skill 로 떼었습니다. 대상 FR 전부의 판정 권장표를 한 턴에 보이고, 사용자가 한 번 답하면 그 턴에 기록·상태 반영까지 합니다. 개별 문답은 「N번 따로」 로 남았습니다. frontmatter 기본값은 모델 `fable`·effort `high` 입니다. `/fr groom` 은 이 skill 을 부르지만 그 경로에서는 effort 만 걸리므로, 모델까지 올리려면 `/fr-groom` 을 직접 입력합니다. (full·lite)
- **구현 subagent 의 모델·effort 를 hook 이 화면에 표시함**: 작업 상태가 `구현 중` 일 때 Agent 호출마다 PreToolUse hook(`subagent_dispatch_display.sh`)이 넘긴 모델·effort 와 `models.json` 설정 값·출처·경고를 한 줄로 보입니다. 대화형 화면에는 `PreToolUse:Agent says: [rd-workflow] subagent …` 로 나옵니다. 넘긴 값이 설정과 다르면 「설정과 다름」 을 붙이지만 호출은 막지 않습니다. implement-reviewed-plan·autopilot 의 「응답 텍스트로 표시」 단계는 없어졌습니다. 무인 실행에서는 transcript 에 같은 줄이 남고, `/fr do` 「4. 무인」 7단계의 조회 명령으로 작업 이름별로 찾습니다. 소비 프로젝트는 sync 때 hook 등록이 자동으로 더해집니다(M003, 안내 M019).
- **커밋 gate 가 셸이 실제로 이동한 위치로 판정함**: 아카이브 커밋 검사(`pre_commit_archive_gate`)가 `git -C`·`env -C` 경로의 심링크 뒤 `..` 를 물리 경로로 풀어, git 이 실제로 커밋하는 체크아웃 기준으로 판정합니다. `-C` 를 여러 번 이어 써도 같습니다. `cd -P`·`cd -L`·`cd --` 와 리다이렉션·here-string·here-document 가 붙은 `cd`·`git` 도 셸이 이동한 위치에서 판정합니다. 셸마다 결과가 다른 형태(해석할 수 없는 `cd` 옵션, `cd -PL`, 경로 뒤 둘째 인자, `CDPATH` 가 걸린 상대 경로)는 위치를 확정하지 않고 「대상 디렉토리를 확정할 수 없어 …」 를 알립니다. 이때 명령에 같은 저장소의 다른 worktree 경로가 있으면 그 worktree 의 상태로도 판정하고, 막을 상태가 있으면 커밋을 막습니다. 옵션·리다이렉션이 없는 `cd` 의 판정은 바뀌지 않습니다.
- **아카이브 커밋 차단 메시지가 이동할 위치를 알려 줌**: 아카이브 커밋 gate 가 셸 위치와 다른 worktree 를 판정해 막으면, 메시지 끝에 `[guard] 위 안내의 명령은 판정한 worktree 최상위에서 실행하세요: cd <경로>` 줄이 붙습니다. 경로는 셸 인용되어 그대로 붙여 넣으면 됩니다.
- **push 하지 않은 submodule 커밋도 발행이 성공함**: submodule 커밋을 팀 원격에 push 하지 않고 발행해도, 기본 체크아웃 submodule 이 발행한 커밋으로 맞춰지고 작업 worktree 가 지워집니다. 그 커밋이 팀 원격에 없으면 submodule 에 브랜치 `rd-archive/<작업 이름>` 을 남기고 `git -C <submodule 경로> push origin rd-archive/<작업 이름>` 명령을 알립니다. 커밋을 옮기지 못하거나 보존 근거를 확신할 수 없으면(alternates 사용 등) 원인을 알리고 종전처럼 worktree 를 보존합니다. 발행 병합의 `stage_metrics.tsv` add/add 충돌은 줄 합집합으로 자동 해결합니다.
- **`/fr-groom` 이 질문 창과 번호 코드로 답을 받음**: 판정 권장표 뒤에 「전부 권장대로 (Recommended)」·「행별로 바꾸기」·「한 행만 따로 문답」·「중단」 질문 창이 뜨고, 답할 때까지 화면 아래에 남습니다. Other 칸에는 번호 코드(`1` 전부 권장대로, `0` 중단, 행별 `Nv`·`Np <조건>`·`Nd`·`Ni`·`Ns`·`N?`, 쉼표로 여러 개)를 칠 수 있고, 적지 않은 행은 권장대로 반영합니다. 읽지 못한 코드가 하나라도 있으면 아무 행도 반영하지 않고 다시 묻습니다. 질문 창이 없는 실행에서는 문장이나 번호 답을 기다립니다.
- **PR 본문의 「맞닿은 곳」 목록과 리뷰어 대조**: PR 템플릿(`PR_TEMPLATE.md`)의 「되돌리기와 영향 범위」 절에 「맞닿은 곳」 항목(부르는 곳·실행 환경, 새 입력을 받는 기존 로직, 기대는 외부 동작)이 생겼습니다. 외부 동작에는 근거·「추론」·「확인 불가 — 시도한 방법과 막힌 이유」 중 하나를 붙입니다. final diff review 리뷰어는 목록 누락·사실과 다른 항목·근거 없는 「추론」·확인할 길이 있는 「확인 불가」 를 `맞닿은 곳:` 이의로 내고, 6턴 뒤 범위를 줄여도 목록의 곳을 「드문 환경」 으로 돌리지 않습니다. Author 가 「전부터 있던 동작」 을 이유로 반박·보류할 때는 `새 입력: 넣음|안 넣음 — <근거>` 를 적습니다.
- **다른 clone 과의 중복 착수를 막음**: 원격이 있는 저장소에서 promote 가 다른 clone 의 착수 표시, 원격 기본 브랜치의 FR `done`, 같은 slug 의 다른 발행 태그를 확인합니다. 하나라도 있으면 아무것도 만들지 않고 `promote: 중복 착수 — …` 로 멈추며 발견 내용과 다음 행동을 보입니다. 같은 clone 에서 같은 Source FR 의 작업이 진행 중이어도 멈춥니다. 착수에 성공하면 원격 `fr/<slug>` 에 착수 커밋을 올리고 `promote: 착수 표시 — …` 를 알립니다. 원격 조회가 실패하거나 30초(`RD_DUP_CHECK_TIMEOUT`)를 넘으면 경고만 내고 계속합니다. `rd publish request` 도 다른 곳에서 이미 발행됐거나 같은 slug 의 다른 이력이 원격에 있으면 거절합니다. `promote_rollback.sh` 는 이 작업의 원격 착수 표시를 lease 로 지우므로, 닫힌 PR 폐기 안내는 이제 rollback 한 줄만 냅니다(원격 브랜치 삭제 명령 없음). `/fr do` 인계 요약은 줄기마다 착수 표시 상태와 중복 착수 사유를 보입니다.
- **직접 실행한 `archive.sh` 도 원격 중복을 확인함**: 원격이 있는 저장소에서 `archive.sh` 를 직접 실행하면 병합 전에 `rd publish request` 와 같은 원격 중복 확인을 돌립니다. 같은 작업의 다른 구현이 있으면 「발행하지 않습니다 — 같은 작업의 다른 구현이 있습니다 (상태 변경 없음)」 과 발견 내용, 폐기 명령, 우회 옵션을 안내하고 멈춥니다. 새 우회 옵션 `--allow-duplicate-publish "<사유>"` 는 검사가 멈출 때만 사유를 보고 `review-skip-audit.log` 에 `[dup-publish] <사유>` 를 남깁니다. 원격 조회가 실패하면 경고만 내고 계속하며, 원격이 없거나 `--no-remote`·`--dry-run`, 큐가 띄운 archive 는 확인하지 않습니다.
- **리뷰 턴 한도에서 지적 추세 표를 보임**: Reviewer 턴이 턴 한도로 `awaiting-user` 가 되거나 한도로 실행이 거부되면 stderr 에 「지적 추세」 표(최근 10턴의 지적 수·새 지적 수·`범위 밖:` 줄 수·새 지적 번호)가 나옵니다. Author 는 사람에게 묻기 전에 이 표를 보이고, 새 지적이 턴마다 나오면 「범위 밖으로 넘기고 종결」 을 권장안으로 둡니다. `--override` 가 리뷰 뒤 코드 변경으로 거부되면 확인 턴(`--decision "<근거> (종결 결정 — 리뷰 뒤 변경 확인)"`)부터 `rd review seal` 까지의 명령을 채워 안내하고, 확인 턴에서 보호 범주가 아닌 이의가 남으면 같은 근거의 `--override` 를 받습니다.
- **`manual` submodule 의 gitlink 가 팀 기본 브랜치보다 뒤면 알림**: promote 가 새 worktree 를 만들 때 `manual` submodule 의 gitlink 가 팀 기본 브랜치 끝보다 뒤면 「N 커밋 뒤입니다」, 기본 브랜치에 없는 커밋이면 「origin/<브랜치> 에 없는 커밋입니다」 를 알리고, 기본 브랜치 끝에서 작업 브랜치를 따는 명령을 냅니다. archive 는 발행 뒤 gitlink 가 팀 기본 브랜치에 없는 커밋이면 팀 PR 머지 뒤 gitlink 를 옮기는 명령과 반영 방식을 `pr` 로 바꾸는 방법을 한 번 안내합니다. 둘 다 gitlink 를 옮기거나 발행을 막지 않고, 원격 조회가 실패하거나 20초(`RD_TP_LAG_TIMEOUT`)를 넘으면 건너뛴다고 한 줄 알립니다.
- **worktree 가 없는 부분 완료 발행을 큐 명령으로 풂**: `rd publish recover <slug>` 가 부분 완료를 받습니다. 작업 worktree 가 있으면 그 worktree 에서 `rd publish run` 을 안내하고, 없으면 발행 증거를 다시 판정해 발행됐으면 성공으로 바꾸고 허가 슬롯을 풉니다. 발행되지 않았으면 worktree 를 다시 만들어 `rd publish run` 할지 `rd publish cancel <slug>` 로 버릴지 명령을 채워 안내합니다. `rd publish cancel` 은 worktree 없는 부분 완료를 취소하고 슬롯을 풀되, 그 작업이 기본 브랜치에 병합된 채 origin 에 없으면 남은 커밋과 다음 행동을 보이고 슬롯을 유지합니다. `rd publish status`·감시 알림·`wait`·`next` 의 안내도 worktree 유무에 따라 다음 행동을 가리킵니다.
- **`/fr do` 가 되돌린 줄기의 낡은 줄을 정리함**: 로컬 브랜치 `fr/<slug>` 가 없는 감시 목록 줄은 `pick.py` 가 `stale` 로 내고, 그 FR 은 더 이상 보류되지 않으며 동시 상한에도 세지 않습니다. `/fr do` 는 그 줄을 `close.sh <slug> --stale` 로 정리하고(탭은 닫지 않음) 「정리한 낡은 줄」 로 보인 뒤 다시 고릅니다. promote 가 중복 착수로 멈춘 FR 은 `log.md` 에 기록하고 재선정 때 `pick.py --exclude` 로 뺍니다. 새 줄기의 slug 는 감시 목록·보고 파일에 남은 slug 와도 겹치지 않게 정합니다. `watch.sh` 는 낡은 줄의 알림을 내지 않고, `close.sh 1` 이 `01` 줄을 지우던 문제가 고쳐졌습니다.

- **Orca 세션에서 promote 가 Orca 에이전트를 띄움**: Orca 채팅·터미널 세션에서 promote 하면 Orca 사이드바의 `fr/<slug>` 아래에 claude 에이전트가 뜨고 인계 문구가 첫 메시지로 처리됩니다. 포커스는 옮기지 않습니다. 신뢰 확인 등으로 첫 턴이 시작되지 않으면 `launch=unknown` 과 「확인 창을 승인한 뒤 resolve-launch 를 실행하십시오」 안내가 나옵니다. 세션을 닫거나 Orca 에서 workspace 를 지운 뒤에는 rollback·archive 가드가 `--assume-ended` 없이 통과합니다. herdr·herdr app 사용자의 동작과 문구는 그대로입니다.
- **promote 가 기본 브랜치의 REQUEST review 세션을 작업으로 옮김**: 기본 브랜치에서 작업 이름을 정하고 REQUEST review 를 한 뒤 promote 하면, 그 `…_request-review/` 세션이 「문서 이관」 목록에 나오고 작업 worktree 로 옮겨져 바로 이어 쓸 수 있습니다. git 이 무시하는 로컬 로그는 커밋하지 않고 같은 폴더로 옮깁니다. 리뷰 턴이 실행 중이거나 옮길 수 없는 파일이 있으면 세션을 통째로 남기고 사유를 알리며, 같은 promote 를 다시 실행하면 이어받습니다.
- **`/fr list` 가 끝난 `/fr do` 줄기를 진행 중으로 보이지 않음**: 감시 목록에 줄이 남아 있어도 로컬 브랜치 `fr/<slug>` 가 없으면 그 줄로 「진행 중(/fr do 줄기 <slug>)」 을 붙이지 않습니다. 같은 FR 의 낡은 줄이 살아 있는 줄보다 앞에 있어도 살아 있는 줄기로 표시하고, promote 의 중복 착수 확인도 그 줄기를 찾아 막습니다.
- **lifecycle push 가 로컬 태그를 함께 올리지 않음**: `push.followTags=true` 인 저장소에서도 archive 발행·PR 방식 발행·`rd pr check --apply`·`rd pr open` 이 원격에 새로 만드는 태그는 이번 발행 태그 하나뿐입니다. 원격에 없던 다른 로컬 태그는 사용자가 직접 push 할 때 올라갑니다. 사용자에게 직접 실행하라고 보여 주는 복구 push 명령(promote 중복 착수, promote_rollback, `rd pr check --apply`, archive 의 submodule·원격 브랜치 삭제, `rd pr open` force push 안내)도 `git push --no-follow-tags …` 로 나옵니다. archive 의 원격 fr 브랜치 삭제 실패 안내는 병합을 확인한 tip 으로 lease 를 고정한 삭제 명령을 냅니다.
- **fr 브랜치에서 만든 리뷰 세션 이름에 작업 slug 가 붙음**: 작업 worktree 에서 만든 리뷰 세션 폴더 이름이 `<시각>_<slug>_<세션 종류>` 가 됩니다(예: `20261126_174331_review-session-id-collision_final-diff-review`). 서로 다른 작업이 같은 초에 세션을 만들어도 이름이 겹치지 않습니다. 기본 체크아웃·detached HEAD 의 세션과 자기 plan 의 spec/plan review 세션은 이름이 그대로입니다.
- **발행이 끝나지 않은 작업의 정리 보류 안내**: 발행 요청이 「부분 완료」·「발행 중」·「허가됨」 인 작업은 `rd task list`(와 `/fr do` 마감의 `close.sh`)가 worktree·브랜치를 지우지 않고 `정리 보류: <slug> — …` 줄에 상태별 재시도 명령을 냅니다(작업 worktree 에서 `rd publish run`, `rd publish recover`, `rd publish cancel`, worktree 를 다시 만드는 `git worktree add` 명령 등). 요청 상태를 판정하지 못해도 지우지 않습니다.
- **발행 큐의 다음 행동이 실행 위치를 알려 줌**: `rd publish status` 의 허가됨 줄과 `rd publish wait` 의 허가 보고가 `→ 작업 worktree(<경로>)에서 rd publish run` 을 냅니다. 허가 슬롯을 쥔 요청이 허가됨이면 `rd publish next` 거부 문구에도 그 다음 행동이 붙습니다. 작업 worktree 에 다른 작업이나 다른 커밋이 체크아웃돼 있으면 fr 브랜치로 되돌리는 명령을 안내하고, 허가됨인데 worktree 가 없으면 다시 만드는 방법과 `rd publish cancel` 을 냅니다. `/fr do` 의 큐 감시는 「→」 앞(slug·상태·사유)만 보고 알림을 냅니다.

## 2026-11-21-001711

- **overlay 마감 때 팀 저장소에 PR 을 올림**: 소스(submodule)에서 코드를 바꾼 overlay 작업은 final diff review 종결 뒤 `bash rd-workflow/scripts/rd pr open` 으로 팀 저장소에 PR 을 올립니다. PR 이 올라가면 작업 Status 가 `PR 검토 중` 이 되고, `rd task list` 가 submodule 별 PR 상태와 다음 행동을 보입니다. 팀이 merge 하면 `rd pr check --apply` 가 submodule 포인터를 merge 된 커밋으로 옮기고 `아카이브 보류` 로 되돌리며, 재리뷰 없이 기존 발행 절차로 갑니다. `rd pr check` 는 수정 요청·닫힘도 알립니다. archive 는 반영 방식 `pr`·`push` 인 submodule 의 새 포인터가 팀 대상 브랜치에 없으면 발행을 거부합니다(우회 `--allow-unpublished-submodule <사유>`). `light` 작업이 반영 대상 submodule 을 바꾸면 `rd pr light-check` 가 `standard` 로 상향합니다. 반영 방식은 `rd-workflow/config/workflow.json` 의 `team_publish`(`mode` `pr`·`push`·`manual`, `base`, `branch_prefix`, `light`, `submodules.<경로>`)로 고릅니다. **기본값이 `pr` 이라서 기존 overlay 사용자는 업데이트 직후 첫 발행이 거부될 수 있습니다.** 이전 방식으로 두려면 `team_publish.mode` 를 `manual` 로 적고 커밋합니다. 업데이트가 설정 파일을 자동으로 고치지 않습니다. 자세한 내용은 [`MIGRATIONS.md`](MIGRATIONS.md) M018 에 있습니다.
- **`/fr take` 추가, `/fr pull`(FR 경로)·`/fr sync` 제거**: 팀 저장소의 Issue 를 `/fr take` 로 골라 선점하고, FR 을 만들어 바로 착수합니다. 제거: `/fr pull`(FR 경로)·`/fr sync`·Issue 상태 라벨·`/fr add` 자동 Issue 발행. 추가: `/fr take`·FR 종료 상태 `handed-off`·`issue_queue.sh`. 바뀜: `/fr push` 는 내 FR 을 팀 Issue 로 넘기고 FR 을 `handed-off` 로 닫습니다. 대체 경로: 팀 Issue 는 `/fr take` 로 집고, 내 FR 은 `/fr push` 로 넘깁니다. `fr_github: true` 로 쓰던 사람은 등록 때 Issue 가 생기지 않으므로 넘기려면 `/fr push` 를 부릅니다.
  - 호환성 1: 열린 `fr:*` 라벨 Issue 는 담당자가 없으면 `/fr take` 고르기 화면에 그대로 보입니다. 별도 이관은 없습니다.
  - 호환성 2: 이미 `github-issue` 로 연결된 로컬 FR 은 그대로 둡니다. 상태 동기화가 없어지므로 이후에는 `close-fr` 이나 사람이 닫습니다.
  - 호환성 3: 원격의 `fr:*` 라벨은 지우지 않습니다.
- **리뷰어 발견의 확신도 칸 제거**: 리뷰어 발견 머리 줄이 `- F<번호> [confidence N/10] <제목>` 에서 `- F<번호> <제목>` 으로 바뀝니다. 확신도가 8~10 에만 몰려 경중 신호로 쓰이지 않았기 때문입니다. 리뷰 턴 뒤 `confidence-missing`·`appendix-confidence` 경고가 더는 나오지 않습니다. 근거 줄 없는 본문 발견은 「본문 발견에 근거 줄이 없습니다. 해소 확인·합의라면 Agreement 에 적습니다」 경고 하나로 안내합니다. 세션 폴더의 `finding_metrics.tsv` 는 마지막 `confidences` 칸이 빠져 7칸이 됩니다.
- **promote 의 submodule 을 메인 체크아웃에서 받음**: promote 가 새 worktree 의 submodule 을 원격이 아니라 메인 체크아웃에서 복제해 빨라지고, 원격에 닿지 못해도 착수합니다. 메인 체크아웃에서 초기화하지 않은 submodule 은 비워 두고, 그 경로와 받는 명령 `bash rd-workflow/scripts/rd submodule init [<경로>...]` 을 알립니다. 브랜치가 메인에 없는 submodule 커밋을 가리킬 때만 원격에서 받으며, 원격 대기는 한 번의 promote 전체에서 `RD_SUBMODULE_REMOTE_TIMEOUT` 초(기본 120)까지입니다. 받기에 실패하면 경로·원인·재시도 명령을 알리고 착수는 계속합니다. 리뷰 입력 검사가 submodule 객체 부재로 막힐 때의 첫 복구 안내도 `rd submodule init` 입니다.
- **final diff review 가 사용자 확인을 점검함**: final diff review 리뷰어가 사용자에게 보이는 결과나 백그라운드 동작이 바뀐 diff 에서 결과·진행·실패를 사용자가 볼 수 있는지 점검합니다. 빠졌거나 spec·AC 와 다르면 이의로 냅니다. 사용자에게 닿지 않는 내부 변경은 이 점검을 하지 않습니다. 이제 REQUEST review·spec/plan review·final diff review 세 단계가 모두 사용자 확인을 봅니다.
- **`/tpl update` 의 기계적 단계를 스크립트가 맡음**: `/tpl update` 가 파일 분류·복사·마이그레이션·skill 재설치·변경 이력 추출을 `sync_template.sh` 하위 명령(`policy`·`classify`·`apply`·`migrate`·`reinstall`·`changelog`)으로 처리하고, Claude 는 스크립트가 넘긴 판단 항목만 다룹니다. 그래서 update 한 번에 드는 시간이 줄어듭니다. 3단계에서 확인한 분류 목록과 복사 시점의 분류·내용이 다르면 `apply` 가 아무것도 바꾸지 않고 멈추고, 바뀐 쪽(`프로젝트 내용 바뀜`·`clone 내용 바뀜`)을 알립니다. 판단이 필요한 마이그레이션(M001·M002·M011·M014·M017, M013 의 `modified` 절)은 자동 적용하지 않고 판단 항목으로 묻습니다. 마이그레이션이 실패하면 이미 바꾼 파일과 바꾸지 않은 파일을 나눠 보고합니다. `sync_template.md` 는 1,074줄에서 약 600줄로, `MIGRATIONS.md` 는 893줄에서 약 510줄로 줄었습니다.
- **archive 뒤 `CURRENT_TASK.md` 가 배포 템플릿과 같음**: archive 가 쓰는 초기본을 배포 템플릿과 같게 맞췄습니다. `## Request` 는 `REQUEST.md`, `## Branch / Worktree` 는 `-` 이고, 쓰이지 않던 `## Output Files` 절이 없어집니다. 그래서 archive 를 거친 프로젝트도 `/tpl update` 에서 `REQUEST.md`·`CURRENT_TASK.md` 가 「판정 불가로 보존」 되지 않고 템플릿 본으로 동기화됩니다. 이전 초기본이 남은 파일도 템플릿 본으로 인정합니다. 사용자가 쓴 줄이 남아 있으면 지금처럼 보존합니다. lite 배포본의 `CURRENT_TASK.md` 도 full 과 같아집니다(`## Source FR` 절과 안내 주석이 생기고 절 순서가 같아짐). 세션 시작 안내가 Next Step 안내 주석을 값으로 보이지 않습니다.
- **발행 대기가 호출 세션의 감시 생존을 확인함**: 호출 세션의 감시(`rd publish watch`, `/fr do` 감시)가 5분 넘게 없으면 `rd publish request` 가 「경고: 호출 세션의 감시가 없습니다」 줄을 냅니다(종료 코드 0 그대로). 같은 상황에서 `rd publish wait` 는 같은 경고와 종료 코드 5 로 바로 끝나고, 요청은 큐에 「요청됨」 그대로 남습니다. 작업 세션은 사용자에게 알리고 `wait` 를 다시 띄웁니다. `rd publish watch` 는 인자 없이 실행하면 사건이 있을 때만 끝나므로 1시간마다 다시 띄울 필요가 없습니다. `--timeout <초>` 를 주면 그 시간 뒤 종료 코드 4 로 끝납니다. `/fr do` 감시는 발행 큐를 읽지 못하면 `QUEUE 조회 실패 (rc=N)` 이벤트를 냅니다.
- **`/fr list` 가 진행 중 FR 을 표시함**: 작업 worktree 나 `/fr do` 줄기가 맡은 FR 의 `착수` 칸이 `진행 중(구현 중)`·`진행 중(PR 검토 중)`·`진행 중(/fr do 줄기 <slug>)` 처럼 보입니다. 판정에 실패하면 경고 한 줄을 보이고 목록은 그대로 냅니다.
- **대화형 `/fr do` 의 설계 문답**: 착수 보고 전에 「설계 문답 / 그냥 진행」 을 한 번 묻습니다. 설계 문답을 고르면 각 줄기 탭에 설계 질문이 뜨고, 호출 세션은 대신 답하지 않고 어느 탭에서 답을 기다리는지 알립니다. 무인(`--headless`)은 바뀌지 않았습니다.
- **기록 커밋 뒤 리뷰와 수렴한 세션 재개**: 기록 커밋(REQUEST.md 비우기) 뒤 연 diff review 는 완료 기준과 effort 를 REQUEST 보관본에서 읽습니다. 수렴한 세션은 새 Author 턴을 쓴 뒤 `run_review_turn.sh <세션> --reopen "<사유>"` 로 재확인 턴을 받습니다. final-diff-review 는 중간 턴에 고친 영역의 테스트만 돌리고, 전체 검증은 seal 직전 한 번입니다.
- **사람 결정 뒤 리뷰 재개·종결·턴 연장**: 미해결 이의로 멈춘 세션은 `run_review_turn.sh <세션> --decision "<결정>"` 으로 결정을 기록하고 Reviewer 턴을 바로 돌립니다. `--override "<결정한 사람> — <그 사람이 한 말>"` 은 남은 이의를 덮고 세션을 `closed` 로 종결합니다(seal 이 거부할 세션은 미리 거부). 턴 한도에 닿은 세션은 `--extend-turns <N>` 으로 한도를 늘립니다.
- **리뷰 이의의 중요도 문턱**: 리뷰어가 이의마다 현실에서 일어나는 경로를 `경로:` 줄로 적습니다. 문구·서식·주석·유지보수성, 검증 증거의 형식 같은 지적은 Summary 끝 `메모:` 줄로 나오고 종결을 막지 않습니다. 검증 관련 이의는 검증이 실제로 결함을 덮지 못할 때만 나옵니다.
- **리뷰 비용 표시와 6턴 뒤 자동 범위 축소**: Reviewer 턴마다 `리뷰 비용: 누적 N턴 · 세션 경과 X · 리뷰 도구 Y · 토큰 …` 한 줄이 나옵니다. 6턴(`REVIEW_SCOPE_NARROW_AFTER`)을 넘기면 리뷰어는 기본 사용 경로 결함·데이터 손실·보안·요청 이탈·검증 공백만 이의로 내고, 나머지는 `범위 밖:` 줄로 적어 종결을 막지 않습니다. 사람에게 묻지 않습니다. `범위 밖:` 줄은 같은 작업의 다음 리뷰 단계에 자동으로 넘어가고, 사람이 정한 범위 밖은 REQUEST `## Constraints` 의 `- 범위 밖:` 줄로 넘깁니다. 새 세션의 `turn_metrics.tsv` 는 12열(`tokens`)입니다.
- **리뷰 모델·effort 를 `models.json` 에서 고름**: `rd-workflow/config/models.json` 에 리뷰어별 모델·effort, 리뷰 종류별 effort, small-task effort 를 적습니다. Codex 는 계열 이름(`sol` 등)으로 가장 높은 버전을 고르고, 지원하지 않는 effort 는 한 단계 낮추며 경고합니다. `RD_REVIEW_CODEX_MODEL`·`RD_REVIEW_CODEX_EFFORT`·`RD_REVIEW_CLAUDE_MODEL`·`RD_REVIEW_CLAUDE_EFFORT` 로 한 번만 바꿀 수 있습니다. 리뷰 턴 출력에 요청값과 실제 모델·effort 가 나오고, 새 세션의 `turn_metrics.tsv` 에 `model` 열이 생깁니다. `bash rd-workflow/scripts/model_select.sh show review` 가 칸마다 값과 출처를 보입니다. `/review-config`(full)는 이 파일에 씁니다. 기존 `review-tools.json` 의 모델·effort 키는 계속 동작하며 옮길 칸을 안내합니다.
- **직접 설치 프로젝트의 PR 발행(`archive_publish: pr`)**: `rd-workflow/config/workflow.json` 에 `"archive_publish": "pr"` 을 두면 발행이 fr 브랜치를 push 하고 PR 을 만들거나 갱신한 뒤 멈춥니다. 팀이 merge 하면 `rd pr check --task <작업> --apply` 가 태그를 달아 마감합니다. 수정 요청은 `rd pr reopen --task <작업>` 으로 되돌려 고칩니다. PR 이 기록 파일만 충돌하면 새 명령 `rd pr sync [--task <slug>]` 가 기본 브랜치를 병합해 PR 을 갱신합니다(재리뷰·새 seal 없음). 값이 없거나 `push` 이면 지금과 같습니다. 흐름은 `WORKFLOW.md` 「직접 설치 PR 발행」 절에 있습니다.
- **기본 브랜치 작업도 팀 저장소 PR 흐름을 씀**: 기본 브랜치에서 한 작업도 `rd pr open` → 팀 merge → `rd pr check --apply` → archive 순서로 발행합니다. `rd task list` 는 진행 중 fr 작업이 없어도 기본 체크아웃 작업의 「PR 검토 중」 표를 보이고, 행동 줄의 경로·이름·PR 주소를 작은따옴표로 인용합니다. archive 는 submodule 포인터 충돌에서 한쪽이 조상이면 자손 커밋으로 풀고, 팀 원격 조회와 받기에 시간 상한을 둡니다.
- **발행 뒤 연결된 Issue 를 닫음**: 원격 push 발행이 끝나면 Source FR 의 `github-issue` 에 적힌 Issue 마다 반영 커밋 댓글을 달고 닫습니다. 값은 `owner/repo#N` 을 쉼표로 잇거나 브라우저의 Issue URL 을 적습니다. 형식이 어긋나면 어느 Issue 도 건드리지 않고 틀린 조각을 알립니다. 닫기 실패는 발행을 실패로 두지 않고 재실행 명령을 보입니다. `issue_queue.sh close-fr` 에 `--skip-closed` 가, 장부 행만 지우는 `issue_queue.sh forget <저장소> <번호>` 가 생겼습니다. PR 본문의 `Closes` 줄은 값 형식이 맞을 때만 들어가고, 호스트가 붙은 값은 URL 로 씁니다.
- **늦게 끝난 줄기의 발행 충돌 자동 해소**: 늦은 줄기의 `archive.sh` 가 task-state 충돌을 스스로 풉니다. FR 인덱스 안의 한 줄 주석도 병합하고, 병합할 수 없는 인덱스는 병합을 시작하기 전에 사유와 함께 멈춥니다.
- **`/fr add` 가 미커밋 변경을 남기지 않음**: `/fr add`(와 `/fr take` 의 등록 단계)를 마친 뒤 기본 체크아웃의 Short Title 은 `-` 그대로이고 미커밋 변경이 남지 않습니다. 이전 버전이 남긴 Short Title 은 `rd task set-title -` 로 되돌립니다.
- **큰 FR 은 REQUEST review 에서 나눔(full)**: full 작업의 REQUEST review 리뷰어가 `분할:` 발견을 내면 Author 는 묻지 않고 범위를 선행 없는 기능으로 좁히고, 뗀 기능은 후속 FR 로 등록합니다.
- **`self_test.sh` 에 테스트 파일 하나만 돌리기**: `bash rd-workflow/scripts/self_test.sh test_tasks_list.sh` 처럼 테스트 파일 이름이나 검사 함수 이름을 주면 그 스텝만 돕니다. 맞는 스텝이 없으면 FAIL 로 끝납니다. 그룹과 함께 주면 합집합을 돕니다.

## 2026-11-08-092219

- **`/fr groom` 추가**: `/fr groom <제목>` 으로 idea 상태 FR 한 건을, `/fr groom` 으로 idea FR 전부를 차례로 문답 검증합니다. AI 가 한 번에 한 질문과 권장 답을 내고, 마지막에 validated·parked·dropped 중 하나를 제안합니다. 결정하면 상세 파일에 `## groom 기록` 이 남고 상태가 바뀝니다. 일괄 모드에서는 「건너뛰기」·「중단」 을 말할 수 있고, 끝에 결과 요약표가 나옵니다. 사용자가 직접 요청할 때만 실행합니다.
- **`/fr do` 의 idea FR 확인**: 대화형 `/fr do` 는 띄울 줄기에 idea FR 이 있을 때만 「groom 먼저 / 그대로 띄우기」 를 묻습니다. groom 을 고르면 결과를 기본 브랜치에 커밋한 뒤 후보를 다시 골라 띄우고, groom 을 중단하면 그 `/fr do` 는 새 줄기를 띄우지 않습니다. 무인 `/fr do --headless` 는 동작이 같고, 뺀 FR 표에 「groom 대상」 표시만 더합니다.

## 2026-11-08-074131

- **거절한 extension 을 다시 묻지 않음**: `/tpl update` 가 설치하지 않은 extension(design-review·verify)을 update 마다 다시 묻지 않습니다. 안내한 extension 을 `rd-workflow/config/extensions.json` 의 `seen_extensions` 에 기록하고, 템플릿에 새로 추가된 extension 만 묻습니다. 새 extension 이 없으면 질문이 나오지 않습니다. 이미 설치해 쓰던 프로젝트는 첫 update 에서 묻지 않고 지금 있는 extension 으로 기록을 채웁니다. 거절한 extension 을 설치하려면 「<이름> extension 설치해줘」 로 요청하고, update 에서 다시 질문을 받으려면 `seen_extensions` 에서 그 이름을 빼고 `/tpl update` 를 실행합니다.

## 2026-11-08-065139

- **`/fr do` 추가**: 여러 FR 을 한 번에 처리하는 진입점입니다. `/fr do [<slug들>]` 는 대화형으로 FR 마다 줄기(세션)를 띄워 동시에 진행하고, `/fr do --headless [--finish push|merge|none] [<slug들>]` 는 무인으로 순서대로 완주합니다. 대화형의 동시 줄기 수 상한은 `workflow.json` 의 새 키 `fr_do_max_streams`(기본 `4`)로 정합니다.
- **`/fr batch` 별칭화**: `/fr batch` 는 `/fr do --headless` 로 바뀌었습니다. 이번 발행까지 별칭으로 동작하고 다음 발행에서 없어집니다.
- **batch manifest 폐지**: `rd-workflow-workspace/.batch-manifest.json` 과 `scripts/batch/` 의 `batch_manifest.sh`·`headless_result.sh` 를 없앴습니다. `fr_relations.sh batch-draft` 도 없앴습니다. 처리 대상은 slug 목록으로 지정합니다.
- **`resume_candidates.sh` 경로 이동**: `scripts/batch/resume_candidates.sh` 가 `scripts/resume_candidates.sh` 로 옮겨졌습니다.
- **후속 FR 확인**: REQUEST `## Constraints` 에 범위 밖 후속을 `- 후속 FR: <slug> — <설명>` 으로 적으면, `archive.sh` 가 등록되지 않은 slug 를 `archive: 후속 FR 확인` 경고로 알립니다. Source FR 과 서로 언급하는 dropped FR 이 있으면 `archive: 흡수 확인` 을 냅니다. 발행은 막지 않습니다. final diff review 의 최종 출력에도 같은 확인이 들어갑니다.
- **submodule 저장소의 promote·정리**: `.gitmodules` 가 있으면 promote 가 새 worktree 의 submodule 을 중첩까지 초기화합니다. 실패해도 착수는 끝나고 복구 명령을 안내합니다. 원격 tag 로 닿는 submodule 커밋은 worktree 정리에서 더 이상 「원격에 없는 커밋」 으로 보류되지 않습니다.
- **로캘과 무관한 FR 인덱스 처리**: 한글 collation 이 없는 로캘(`en_US.UTF-8` 등)에서도 `rd task fr-done`·`/fr add` 가 인덱스 칸을 바르게 찾습니다.
- **작업 색인이 막을 때 안내**: 작업 색인이 있는 저장소의 기본 브랜치에서 `rd task` 쓰기가 거부되면, 색인 경로·원인·복구 방법을 함께 보입니다.
- **손으로 띄운 세션 기록**: 자동 기동이 실패한(`launch=failed`) 작업도 `rd task resolve-launch <slug>` 로 손 기동 세션을 확정할 수 있습니다. 자동 기동 실패 안내가 이 방법을 알립니다. 확인 중 색인이 바뀌었거나 저장이 실패하면 확정했다고 보고하지 않고 다시 실행할 명령을 안내합니다. 세션이 살아 있으면 `promote_rollback.sh` 가 worktree 를 지우지 않습니다(`--force` 는 경고 후 계속).
- **리뷰 인용 경고 정확도**: 리뷰어 턴 뒤의 `cite-mismatch` 경고가 맞는 인용에는 나오지 않습니다. 리뷰어는 재현 명령과 출력을 `## Reproduction` 절에 적습니다.

## 2026-11-07-210251

- **팀 overlay 가이드**: rd-workflow 가 없는 기존 팀 저장소 클론을 새로 clone 하지 않고 overlay 아래로 옮겨 submodule 로 등록하는 짧은 경로를 이관 가이드에 더했습니다(브랜치·stash·미커밋 작업 유지). 예시 이름을 overlay `rd-myproject` 아래 submodule `myproject` 로 맞추고, 기존 클론 안의 세션에서 진행하지 말고 끝나면 overlay 루트에서 새 세션을 띄우라는 실행 위치 안내를 넣었습니다.

## 2026-11-07-201215

- 이 변경 이력(`rd-workflow/CHANGELOG.md`)을 새로 두었습니다. 배포 README 첫 화면에 최근 세 발행의 변화가 나옵니다.
- **리뷰 턴 넘기기**: Author 턴 파일을 쓴 뒤 `run_review_turn.sh <세션>` 한 줄이면 Reviewer 턴이 돕니다. SESSION 의 Status·Owner 를 손으로 바꾸지 않습니다. 넘길 수 없는 상태면 다음 행동을 안내합니다.
- **리뷰 종결 근거**: 사람이 남은 이의를 덮고 종결하면 `## Closure Reason` 의 `user-override` 아래에 `근거: <날짜> <결정한 사람> — <한 말>` 줄을 적어야 `rd review seal` 이 통과합니다. 자율 모드는 `user-override` 를 스스로 정하지 않고 `awaiting-user` 로 멈춥니다.
- **리뷰 실행 기록**: `rd review seal` 이 리뷰어 턴 실행 기록(`reviewer_runs.tsv`)을 대조합니다. 리뷰어 턴을 돌리지 않은 세션과 이의를 손으로 지운 세션을 거부합니다.
- **리뷰 발견 형식**: 리뷰어는 발견마다 `[confidence N/10]` 과 `경로:줄` 인용을 붙입니다. 프로젝트 리뷰 표준 파일 `rd-workflow-workspace/review-standards.md` 를 새로 둡니다. 내용이 있으면 diff review 리뷰어와 standard 구현이 읽습니다.
- **완료 보고 양식**: completion report 와 autopilot 보고가 「사용자에게 달라진 것」 절로 시작하고 「정리 후보」 절로 끝납니다.
- **자기 worktree 삭제 차단**: 세션 안에서 자기 작업 worktree 를 지우는 명령을 막고 정리 명령(`rd task list`)을 안내합니다.
- **archive 안전**: 살아 있는 세션의 worktree 를 지우지 않고 정리 잔여로 남깁니다. submodule 커밋을 빠뜨린 병합은 기본 브랜치를 바꾸기 전에 멈춥니다.
- **FR status 읽기**: `- status: done (설명)` 과 옛 키 `- 상태:` 를 모든 FR 도구가 같은 규칙으로 읽습니다. 아카이브 커밋 게이트가 막을 때 FR 마다 판정 값과 원문을 보입니다.
- **무인 실행 발행**(full): `ralph_drain.sh`·`/fr batch` 의 발행을 wrapper 가 맡고 로그를 남깁니다. 실패는 `publish-failed`·`publish-incomplete`·`publish-unsafe` 로 나뉩니다. 발행 단계는 기본 30분 상한이 있습니다(`RD_PUBLISH_WALL_MINUTES`, `loop-guard.json` 의 `publish_wall_minutes`).
- **무인 실행 비용**(full): 무인 실행 출력에 실행 비용·토큰·소요 시간 줄이 나옵니다. `/fr batch`·`ralph_drain.sh` 요약에 합계가 나옵니다.
- **verify 설정 점검**(full): `verify.sh --check` 가 덜 채운 설정(TODO, 필수 환경 변수 미설정, 실행 대상 0개)을 나열합니다. `/tpl status` 에 `verify:` 줄이 나옵니다. verifier 에 `requires_env` 필드가 생겼습니다.
- **`/tpl update` 와 verify 프리셋**(full): 기존 verifier 에 없는 `requires_env` 를 템플릿 값으로 채웁니다. 사용자가 지운 프리셋 verifier 를 다시 넣지 않습니다(`extensions.verify.seen_verifiers`).
- **마이그레이션**: settings.json 의 권한 허용 10건(M015), gate hook 감시 항목(M003)이 sync 때 더해집니다. M003·M005·M015 는 저장에 실패하면 원본을 두고 실패를 알립니다.
- **권한 허용 배포**: 템플릿 settings 가 리뷰·검증 스크립트 실행을 권한 확인 없이 허용합니다. 발행·archive·`rd` 는 지금처럼 확인을 받습니다.
- **hook 실패 알림**: gate hook 파일이 없거나 읽을 수 없으면 화면과 모델 문맥에 경고합니다.
- **설계 중 시제품**: 실행해 봐야 답이 나오는 동작 질문을 일회용 시제품 worktree 로 확인하는 절차가 `WORKFLOW.md` 에 생겼습니다. `PROJECT_CONTEXT.md` 에 `## Run`·`## Feature Entry Paths` 절이 생겼고 `/tpl status` 가 작성 여부를 보입니다(full).
- **`/tpl update` 변경 이력**: update 완료 보고 끝에 이전 VERSION 뒤의 CHANGELOG 절이 나옵니다. 항목이 40개를 넘으면 가장 최근 절만 전문으로 보입니다. 이전 VERSION 을 모르거나 같은 버전을 다시 받으면 한 줄로 알립니다.
- **판단 원칙 규칙**: `.claude/rules/rd-workflow/judgment.md` 가 새로 로드됩니다. root cause 우선, 테스트 편의를 위한 production 변경 금지, 사용자 편의 우선을 따릅니다.
- **AI 등급 하향**: AI 가 근거를 `## Risk Tier` 이력에 적고 등급을 내릴 수 있습니다. 되돌리기 어려운 효과가 있으면 `full` 로 고정됩니다. `rd task set-status "구현 중"` 이 리뷰 단계(`REQUEST review 대기`·`spec/plan 작성 중`·`spec/plan review 대기`)에서 바로 통과합니다. 템플릿 규칙 합계가 약 1,000자 줄었습니다.
- **standard 절차 안내**: `/small-task-implement`·`/final-diff-review` 가 `구현 중 → 검증 중 → diff review 대기` 순서와, 증거 기록·리뷰 세션 전에 작업물을 커밋하라고 안내합니다.
- **FR 인덱스 병합**: 한 FR 행의 서로 다른 칸을 양쪽이 바꿔도 발행이 멈추지 않습니다. 같은 칸을 다르게 바꾸면 멈추고 풀어야 할 칸을 알립니다.
- **FR 폐기 마감**: FR 을 폐기로 닫을 때는 `/fr status <slug> dropped` 뒤 `fr-done` 을 부릅니다. `/fr status` 로 종료하면 그 FR 의 raw capture 를 `raw-captures/archive/` 로 옮깁니다.
- **발행 큐 우회 옵션**: `rd publish request --allow-gitlink-drop '<사유>' --basis '<근거>'`(또는 `--force-skip-review-check`)로 archive 우회를 요청합니다. 잘못된 인자는 종료 코드 2 로 거부합니다. 호출 세션의 `status`·`watch`·`next` 가 우회 사유와 근거를 보입니다.
- **발행 실패 사유**: `rd publish run` 이 실패하면 부하와 상관없이 실패 사유에 archive 의 마지막 출력 줄이 남습니다. 출력 기록이 늦으면 대기 안내와 전체 로그 경로가 나옵니다.
- **hook 입력 해석**: jq 가 없어도 hook 이 이스케이프된 경로·명령 값을 jq 와 같게 읽습니다. 해석할 수 없는 값은 막습니다.
- **리뷰 기준**: diff review 리뷰어가 새·변경 셸 테스트를 macOS 기본 PATH 로 한 번 실행합니다.
- **리뷰 진행 줄**: C 로캘에서 Claude 리뷰어 진행 줄을 글자 경계에서 자릅니다.
- **lite 보완**: lite 의 세션 시작 화면에 진행 중 작업 표와 `rd task list` 안내가 나옵니다. lite autopilot 리뷰 턴의 `command not found: build_attempt_history` 를 고쳤습니다. lite 설치 직후 `self_test.sh consumer` 가 통과합니다. `subagent-git-safety.md` 가 lite 에 들어갑니다.
- **`/fr batch` 재개**(full): 신호로 멈춘 batch 를 다시 돌리면 재개 확인에 판정 불가 사유가 보입니다. batch 밖 의존 FR 때문에 착수할 수 없는 FR 은 `blocked` 로 기록하고 독립 FR 은 계속합니다.
- **`/fr batch` 원격 시간 상한**(full): 원격 조회가 30초 안에 응답하지 않으면 batch 를 `paused` 로 멈추고 `remote-timeout` 을 남깁니다. `RD_BATCH_REMOTE_TIMEOUT`(1~600초)으로 바꿉니다.

## 2026-11-04-203832

2026-11-01-202303 이후의 변화입니다. 같은 날 앞선 발행(2026-11-04-101302 ~ 195042)의 변화도 여기에 있습니다.

- **발행 요청 큐**: promote 로 띄운 작업 세션이 호출 세션에 발행을 요청합니다(`rd publish request·wait·run`). 지연 정리(`rd task list`)가 세션이 끝난 작업 탭을 닫습니다.
- **herdr app 기동**: promote 가 herdr app 안에서도 작업 세션을 자동으로 띄웁니다.
- **세션 이름 충돌 거부**: promote 가 다른 작업과 세션 이름이 같은 slug 를 거부합니다.
- **`rd task set-status`**: 커밋할 파일을 알립니다. `rd task guard --dry-run` 이 생겼습니다.
- **seal 위치**: seal 뒤 fr 브랜치에 기본 브랜치를 병합하면 seal 이 깨집니다. 문서가 그 순서를 안내합니다.
- **submodule 저장소**: 제품 코드가 submodule 안에 있어도 seal·발행·worktree 정리가 끝까지 돕니다.
- **sync 보존 규칙**: `/tpl update` 가 행이 있는 표 파일(FUTURE_REQUESTS·PARKED·tier-log)과 템플릿 본이 아닌 REQUEST·CURRENT_TASK 를 보존합니다.
- **`prepare_review_pipeline.sh diff main`**: 리뷰한 커밋을 고정한 세션을 만듭니다. `rd review seal <세션 이름>` 이 표준 위치에서 세션을 찾습니다.
- **병렬 발행 충돌**: `archive.sh` 가 `verify-evidence` 충돌을 자동으로 풉니다.
- **세션 기동 대기**: promote 가 기동이 느린 세션에도 시작 프롬프트를 전달합니다(`RD_LAUNCH_START_TIMEOUT` 기본 60초). autopilot 이 승격한 자식 세션에 autopilot 지시를 넘깁니다.
- **FR 인덱스 칸**: 맨 앞에 칸을 더한 FR 인덱스에서도 `/fr add` 등록 커밋이 성공합니다.

## 2026-11-01-202303

2026-10-27-004054 이후의 변화입니다.

- **`promote.sh --handoff <file>`**: 호출 세션이 확정한 결정을 기동 전에 worktree 의 `handoff.md` 로 넘깁니다.
- **미커밋 문서 이관**: promote 가 호출한 체크아웃에 남은 이 작업의 REQUEST·spec·plan·리뷰 세션을 fr 브랜치로 옮깁니다.
- **지연 정리**: 작업 worktree 안에서 `archive.sh` 를 불러도 됩니다. 남은 worktree·브랜치는 기본 체크아웃의 `rd task list` 가 안전할 때 지웁니다.
- **seal 의 검증 증거**: `rd review seal` 이 `verify_record.sh` 로 남긴 새 검증 증거를 요구합니다.
- **리뷰 응답 언어**: `workflow.json` 의 `review_response_language` 로 리뷰 턴 언어를 정합니다(기본 한국어). seal 거부 때 사유별 복구 안내가 나옵니다.
- **리뷰 어댑터 실패 진단**: 원인(로그 끝 오류 줄)과 세션 안전성을 따로 보입니다. 설정을 영구히 바꾸라고 안내하지 않습니다.
- **리뷰 턴 중단**: `run_review_turn.sh` 가 신호를 받으면 어댑터를 정리하고 128+n 으로 끝납니다. codex 가 TERM 을 무시해도 리뷰 턴이 멈추지 않습니다.
- **Status 전이**: 리뷰 종결 뒤에도 Status `구현 중`·`검증 중` 이면 커밋을 허용합니다. `아카이브 보류 → 검증 중` 전이가 생겼습니다. spec/plan 구간에 `구현 대기` 단계가 보입니다.
- **archive 자동 해소**: 병합 충돌이 `stage_metrics.tsv`·`FUTURE_REQUESTS.md`·`CURRENT_TASK.md` 안에만 있으면 자동으로 풉니다.
- **무인 실행 시간 상한**(full): `autopilot_headless.sh` 1회 호출에 기본 240분 상한이 있습니다(`RD_FR_WALL_MINUTES`). 무인 재개가 진행 중인 fr worktree 를 찾습니다.
- **압축 뒤 autopilot**: 컨텍스트 압축 뒤 SessionStart 훅이 autopilot 규칙을 다시 읽으라고 안내합니다.

## 그 이전

2026-10-27-004054 이전 발행은 이 파일에 기록하지 않았습니다. 구조 전환이 필요한 변화는 [`MIGRATIONS.md`](MIGRATIONS.md) 를 봅니다.
