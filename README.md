# Review-Driven AI Workflow — Lite

비개발 도메인(기획, 마케팅, 운영, 교육 등)을 위한 AI 워크플로 템플릿.

> **"Lite"는 적용 대상이 개발과 얽히지 않는다는 뜻이지, 워크플로가 가벼워진다는 뜻이 아닙니다.**

REQUEST → 리뷰 → spec/plan → 실행 → 검증 → 최종 리뷰까지, dev 버전과 동일한 구조적 엄밀함을 유지합니다. 개발 도구 의존(test/lint/typecheck, git diff review 등)만 제거하고 프롬프트 기반 검증과 산출물 리뷰로 대체했습니다.

## 최근 변경

최근 세 발행에서 달라진 것입니다. 내 프로젝트의 `rd-workflow/VERSION` 보다 뒤의 절이 `/tpl update` 로 받을 변화입니다. 전체 이력은 [`rd-workflow/CHANGELOG.md`](rd-workflow/CHANGELOG.md) 에 있습니다.

### 2026-12-11-210416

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

### 2026-12-05-150417

- **자동 로드 규칙이 3개로 줄어듦 — 갱신 때 사람이 지울 파일 있음**: `.claude/rules/rd-workflow/` 의 자동 로드 규칙이 `core.md`·`task-tracking.md`·`efficiency.md` 셋이 됩니다(6개 10,604자 → 3개 9,647자). 빠진 `judgment.md`·`writing-style.md`·`commit.md` 는 갱신 확인 화면에 삭제 후보로 나옵니다. 템플릿 사본 그대로면 지우고, 프로젝트가 고친 파일이면 `.claude/rules/rd-workflow/` 밖으로 옮겨 원문을 보존합니다. 프로젝트 `CLAUDE.md` 의 「rd-workflow 규칙」 목차는 프로젝트 소유라 갱신이 바꾸지 않으므로, 남은 세 줄은 사람이 지웁니다.
- **템플릿이 지운 파일을 이력으로 알아봄**: 배포본에 `rd-workflow/TEMPLATE_FILES_REMOVED`(예전 판이 배포했다가 뺀 경로 목록)가 생깁니다. `/tpl update` 의 분류는 이 목록에 있는 경로를 근거 「템플릿 원본 이력에 있던 경로 — 프로젝트 파일일 수 있음」 의 삭제 후보로 냅니다. 배포 목록이 없는 옛 설치본의 첫 갱신과, 이미 `keep` 으로 굳은 파일 모두 해당합니다. 3단계가 이 후보를 따로 보이고 경로마다 묻습니다. 답이 없으면 지우지 않고 다음 갱신에 다시 나옵니다.
- **`model-strategy.json.example` 을 지움**: 새 설치의 `rd-workflow/config/` 에 이 예시 파일이 없습니다. 기존 설치는 갱신 확인 화면의 삭제 후보로 나옵니다.
- **인계 문구에 작업 제목·개요가 붙음**: promote·`/fr do`·`rd task resolve-launch` 가 새 세션에 보내는 인계 문구가 `작업:`(`/fr do` 인계 제목)·`개요:`(FR summary, FR 이 없으면 REQUEST 의 User Goal) 줄로 시작합니다. 재료가 없으면 문구는 전과 같습니다.
- **자동 기동이 없을 때도 인계 문구를 출력함**: 자동 기동 백엔드를 쓸 수 없는 환경이나 자식 세션에서 `--handoff` 없이 promote 하면, 수동 기동 명령 뒤에 `promote: 새 세션에 붙여 넣을 인계 문구:` 와 붙여 넣을 문구가 나옵니다.
- **작업 탭이 정리 안내를 사용자에게 넘기지 않음**: promote·`/fr do` 가 띄운 작업 탭의 세션은 마지막 응답에 worktree·브랜치·탭 정리와 `rd task list` 를 적지 않습니다. 정리 잔여는 호출 세션에 넘기는 마감 보고에만 적습니다. 작업 worktree 안에서 발행한 뒤의 정리 잔여는 3건에서 2건(`[worktree] <경로>`, `[local-branch] fr/<slug>`)으로 줄고, 사유가 정리 주체(호출 세션, 없으면 사용자)를 밝힙니다. 사람이 `git worktree lock` 으로 잠근 worktree 는 지연 정리로 세지 않고 전처럼 수동 확인 항목을 냅니다.
- **발행을 마친 대기 탭을 `rd task list` 가 닫음**: 발행을 마친 작업의 탭이 pane 하나이고 세션이 입력 대기(herdr `idle`·`done`)이며 입력창에 보내지 않은 글이 없으면, `rd task list` 가 `탭 닫음: <slug>` 를 내고 탭을 닫은 뒤 같은 실행에서 worktree·로컬 브랜치를 정리합니다. 닫지 않으면 보류 줄에 `(탭: 세션이 작업 중)` 같은 사유가 붙습니다. `/fr do` 마감의 `close.sh` 는 탭을 직접 닫지 않고 `rd task list --close-tab-only <slug>` 로 그 줄기 탭만 닫습니다. 줄기가 작업 중이면 최대 60초 기다립니다(`RD_FR_DO_CLOSE_WAIT`, 0 이면 기다리지 않음). 닫기 직전 확인과 탭 닫기 사이 수십 ms 안에 붙여 넣은 글은 탭과 함께 사라질 수 있습니다.

### 2026-12-04-043145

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

## 전제 조건

- [Claude Code](https://claude.ai/code) 설치 및 로그인 (2.1.310 이상 — 그 미만은 `.claude/rules/` 하위 폴더 로드를 보장하지 않습니다)

## 빠른 시작

프로젝트 디렉토리에서 Claude Code를 열고:

```text
이 AI 워크플로 템플릿 적용해: https://github.com/JuseongJee/review-driven-ai-workflow-lite
```

> **Claude에게:** 이 요청을 받았다면 [`rd-workflow/docs/guides/setup_with_claude.md`](rd-workflow/docs/guides/setup_with_claude.md)를 읽고 절차대로 실행하세요.

AI가 필요한 파일을 가져온 뒤, 프로젝트에 대해 질문하면서 PROJECT_CONTEXT.md를 함께 채워줍니다. 빈 폴더에서 시작해도 대화를 통해 프로젝트의 목적, 산출물, 품질 기준을 구체화합니다.


### 적용 후

설정이 끝나면 바로 첫 작업을 시작합니다:

```text
이 요구사항으로 진행해줘: ...
```

## 사용 예시 — 단계별 프롬프트

### `full` 등급

```text
1. "이 요구사항으로 진행해줘: 면접 질문지에 컬쳐 인터뷰 항목 추가"
   → AI가 REQUEST를 작성하고 review를 시작합니다

2. (review 확인, AI의 질문에 답변 후) "진행해"
   → AI가 spec과 plan을 작성하고 review를 시작합니다

3. (spec/plan review 확인, 필요시 수정 방향 전달 후) "진행해"
   → AI가 작성을 시작합니다

4. 작성 완료 → AI가 자동으로 검증 + 산출물 review를 진행합니다

5. (review 확인 후) "좋아, 마무리해줘"
```

### `standard` 등급

```text
1. "운영 매뉴얼의 고객 응대 섹션 업데이트해줘"
   → AI 가 등급(`standard`) 을 보고하고 작성 → 검증 → review 까지 진행합니다
```

### Autopilot

```text
1. "/autopilot"
   → 백로그에서 작업을 선택하고 전체 파이프라인을 자율 실행합니다
```

사용자가 하는 건 **요구사항 전달 + review 결과 판단** 정도입니다. 나머지는 워크플로가 이어갑니다.

## 핵심 구조

| 파일 | 역할 |
|------|------|
| `CLAUDE.md` | 프로젝트 규칙 (프로젝트 소유 — sync 가 덮어쓰지 않음) |
| `.claude/rules/rd-workflow/` | AI 실행 규칙 (템플릿 소유 — sync 가 덮어씀) |
| `PROJECT_CONTEXT.md` | 프로젝트/도메인 메타데이터 |
| `REQUEST.md` | 현재 작업 요청서 |
| `CURRENT_TASK.md` | 진행 중인 작업 상태 |
| `WORKING_WITH_AI.md` | 사용법 치트시트 |

## 워크플로

모든 작업은 위험 등급(`light` / `standard` / `full`) 에 따라 절차가 달라집니다. 등급은 AI 가 `rd-workflow/docs/flows/WORKFLOW.md` 위험 등급 절의 신호표로 판정해 시작 보고를 내고, 하향은 사용자만 합니다.

### `full` (새 기능, 산출물 구조·품질 기준의 큰 변경)

FR 자동 등록 → REQUEST 작성 → spec/plan → spec/plan review(REQUEST 포함) → 실행 → 검증 → final output review → 아카이브

### `standard` (국소 변경)

promote → 축약 REQUEST → 실행 → 검증 → 재분류 → final output review → 아카이브

### `light` (문구·포맷 수정)

실행 → 검증 → 재분류 → 기본 브랜치 커밋 1회 (+ `reports/tier-log.md` 행, 원격 모드면 push — 실패 시 "미push" 로 보고). REQUEST·리뷰·아카이브 없음

## Developer 버전과의 차이

| 항목 | Developer | Lite |
|------|-----|------|
| 검증 | test.sh + lint.sh + typecheck.sh | verify.sh (프롬프트 기반) |
| 최종 리뷰 | diff review (코드 변경) | output review (산출물 품질) |
| PROJECT_CONTEXT | tech stack, build 명령 | 도메인, 산출물 유형, 품질 기준 |
| 스킬 | 12개 | 6개 (핵심만) |
| 리뷰 파이프라인 | 동일 | 동일 |

## 템플릿 업데이트

이미 적용된 프로젝트에서 최신 버전으로 업데이트하는 방법입니다.

### URL로 업데이트 (repo 접근 가능할 때)

```text
/tpl update
```

또는:

```text
이 템플릿으로 업데이트해: https://github.com/JuseongJee/review-driven-ai-workflow-lite
```


## 문서

- [초기 설정 가이드](rd-workflow/docs/guides/setup.md)
- [사용자 매뉴얼](rd-workflow/docs/USER_MANUAL.md)
- [워크플로 판단 기준](rd-workflow/docs/flows/WORKFLOW.md)
- [문서 인덱스](rd-workflow/docs/AI_DOC_MAP.md)
