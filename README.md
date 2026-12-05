# Review-Driven AI Workflow — Lite

비개발 도메인(기획, 마케팅, 운영, 교육 등)을 위한 AI 워크플로 템플릿.

> **"Lite"는 적용 대상이 개발과 얽히지 않는다는 뜻이지, 워크플로가 가벼워진다는 뜻이 아닙니다.**

REQUEST → 리뷰 → spec/plan → 실행 → 검증 → 최종 리뷰까지, dev 버전과 동일한 구조적 엄밀함을 유지합니다. 개발 도구 의존(test/lint/typecheck, git diff review 등)만 제거하고 프롬프트 기반 검증과 산출물 리뷰로 대체했습니다.

## 최근 변경

최근 세 발행에서 달라진 것입니다. 내 프로젝트의 `rd-workflow/VERSION` 보다 뒤의 절이 `/tpl update` 로 받을 변화입니다. 전체 이력은 [`rd-workflow/CHANGELOG.md`](rd-workflow/CHANGELOG.md) 에 있습니다.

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

### 2026-12-03-045046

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
