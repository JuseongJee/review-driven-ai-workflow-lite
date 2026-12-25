## /fr add

`add` 뒤의 텍스트를 입력으로 받아 Future Request를 등록합니다. 모델이 정하는 것은 2단계의 값뿐이고, 3단계부터 7단계까지는 `fr_cmd.sh add` 한 번 호출이 합니다.

### 절차 (local)

1. 인덱스 형식 확인과 중복 검사는 스크립트가 합니다. 이 때문에 `FUTURE_REQUESTS.md` 를 미리 읽지 않습니다. 선행 FR·시리즈를 정하려고 다른 FR 을 봐야 할 때만 `bash rd-workflow/scripts/fr_cmd.sh list` 출력이나 해당 상세 파일을 봅니다.
2. 입력에서 다음을 정합니다:
   - **short-title**: 영문 kebab-case, 간결하게 (예: `autopilot-review-gate`).
     canonical 정규화: `^[a-z0-9]([a-z0-9-]*[a-z0-9])?$` (영문 kebab-case, 영숫자 시작·끝, 사이만 `-` 허용). `-` 단독, empty, hyphen-only (`---` 등)는 reserved sentinel 충돌이라 스크립트가 거절합니다(rc 2) — 제목을 고쳐 다시 실행합니다.
   - **summary**: 한국어 한두 문장 요약. 입력이 너무 짧아 만들 수 없으면 한 줄 질문으로 보충을 요청합니다.
   - **kind**: feature | bug | refactor | tech-debt | tooling | research | test (맥락에서 추론, 불확실하면 feature)
   - 그 밖의 필드(없으면 줄을 빼면 됩니다 — 괄호 안이 기본값):
     `depends-on` 선행 FR 의 items 파일 stem(`YYYY-MM-DD-short-title`), 쉼표 구분 (`-`) / `series` 시리즈에 속하면 `<name> #N/M` (생략) / `relates` 참고 관계 stem, 쉼표 구분 (`-`) / `why` 사용자 입력에서 추론 (`-`) / `related context` 대화 맥락에서 추론 (`-`) / `related files` 고칠 파일의 저장소 상대 경로, 쉼표 구분. 예: `src/a.ts, src/routes/(app)/[id]/+page.svelte` — 백틱은 있어도 되고 없어도 됩니다. 이름에 공백이 든 파일은 경로마다 백틱으로 감쌉니다(예: `` `App/My File.swift` ``). 백틱 하나에는 경로 하나만 넣고 명령은 넣지 않습니다. 백틱 안에 경로가 하나라도 있으면 백틱 안만 읽으므로, 백틱을 쓰려면 모든 경로를 감쌉니다. 경로를 모르면 글로 적지 말고 `-` 로 둡니다. 값에서 경로를 하나도 읽지 못하면 등록은 되고 경고가 나옵니다 (`-`) / `not now because` (`별도 작업으로 진행 예정`) / `request seed` REQUEST 로 만들 때 쓸 초안 (summary 반복)
3. 아래 명령을 한 번 실행합니다. `--source` 는 직접 호출이면 `direct`, 자연어 라우팅이면 `routed` 입니다. `=== 원본 입력 ===` 아래에는 사용자 원문을 그대로 둡니다(raw capture 로 저장됩니다). 그 줄 아래는 입력 끝까지 원문으로 저장되며, 원문 안의 어떤 줄도 구분자로 읽지 않습니다. 그래서 이 절은 항상 맨 끝에 둡니다.

   ```bash
   bash rd-workflow/scripts/fr_cmd.sh add --title {short-title} --source direct <<'FR_EOF'
   summary: {summary}
   kind: {kind}
   depends-on: {stem, stem 또는 -}
   series: {<name> #N/M — 없으면 이 줄을 뺍니다}
   relates: {stem, stem 또는 -}
   why: {…}
   related context: {…}
   related files: {…}
   not now because: {…}
   request seed: {…}
   === 원본 입력 ===
   {사용자 원문}
   FR_EOF
   ```

   필드는 명령 안의 heredoc 이나 `< 파일` 로만 넘깁니다. 변수에 만들어 둔 필드나 명령 밖에서 따로 주는 stdin 은 스크립트에 닿지 않습니다. stdin 을 따로 줄 수 없는 실행 환경(REPL 의 셸 호출 등)에서는 위 heredoc 을 명령 문자열에 그대로 넣거나, 필드를 임시 파일에 쓴 뒤 `< 파일` 로 넘깁니다. 입력이 비어 있거나 5초 안에 첫 줄이 들어오지 않으면 스크립트는 아무것도 쓰지 않고 rc 2 로 끝납니다.

   스크립트는 아래를 순서대로 하고, 어느 검사에서든 걸리면 안내를 stderr 로 내고 멈춥니다. 단계 번호는 다른 문서(`fr/take.md`·`fr/status.md`·`fr/do.md`)가 가리키는 번호입니다.

   - **3단계 — raw capture**: 원문을 `rd-workflow-workspace/raw-captures/{date}-fr-{short-title}.md` 로 저장합니다(충돌 시 `-2`, `-3` suffix). 실패는 경고만 하고 등록을 막지 않습니다. `=== 원본 입력 ===` 절이 없으면 만들지 않습니다.
   - **3.5단계 — 인덱스 머리행 사전 검사**: 머리행·구분선, 칸 이름(`날짜·제목·요약·종류·상태·우선순위·관계·GitHub·상세` 중 하나), `상세` 칸, `관계` 칸이 없을 때의 `우선순위` 칸을 봅니다. 실패하면 rc 3 이고 상세 파일·인덱스를 쓰지 않습니다.
   - **4단계 — 상세 파일**: `rd-workflow-workspace/backlog/items/YYYY-MM-DD-{short-title}.md` 를 만듭니다. 첫 줄은 `# YYYY-MM-DD {short-title}` 이고 필드는 `- <키>: <값>` 줄로 이 순서입니다: `status`(`idea`) · `kind` · `summary` · `depends-on` · `series`(있을 때만) · `relates` · `why` · `related context` · `related files` · `not now because` · `revisit when`(`-`) · `github-issue`(`-`) · `request seed`.
   - **5단계**: Short Title 은 건드리지 않습니다. 등록은 작업 상태(`CURRENT_TASK.md`·task-state)를 바꾸지 않으며, 이름은 착수할 때 promote 가 정합니다.
   - **6단계 — 인덱스 행 추가**: `FUTURE_REQUESTS.md` 의 `## 인덱스` 표 끝에 행을 씁니다. 활성 인덱스에 행을 새로 넣는 경로(`/fr add`·`/fr take`·`/fr status` 의 복원)는 모두 이 함수를 씁니다.
     - **6-a 헤더 이관** (`fr_cmd.sh index-migrate`): 머리행에 `관계` 칸이 없는 옛 설치면 `우선순위` 칸 바로 뒤에 넣고 기존 행을 `-` 로 채웁니다. 이미 있으면 불변입니다. `FUTURE_REQUESTS.md` 머리말에 컬럼 순서가 적혀 있으면 그 문장은 사람이 함께 고칩니다.
     - **6-b 행 추가** (`fr_cmd.sh index-row`): 머리행의 칸 이름마다 값을 넣습니다(상태 `idea`, 우선순위 `-`, GitHub `-`). 값의 `|` 는 `\|` 로 바꿉니다.
     - **6-c 요약 앞머리**: `관계` 가 `-` 가 아니면 인덱스 요약 칸 맨 앞에 `**[<표시명> N/M · 선행: <short-title>]**` 를 붙입니다(상세의 `- summary:` 는 그대로). `<표시명>` 은 같은 시리즈의 다른 행이 쓰는 이름을 재사용하고 없으면 `series` 의 `<name>` 입니다. 새 시리즈에 한국어 이름을 주려면 명령에 `--series-label <표시명>` 을 붙입니다. 선행이 여럿이면 `·` 로 잇고, 없는 조각은 뺍니다(예: `**[리뷰품질 2/3 · 선행: review-finding-confidence-citation-gate]**`, `**[선행: base-engine]**`).
     - `관계` 칸 값은 `series:<name>#N/M; dep:<stem>,<stem>` 이고 없으면 `-` 입니다. 관계 칸·앞머리·상세 필드가 어긋나면 `fr_relations.sh validate` 가 막습니다(`rd-fr-index` 를 쓸 수 있는 환경에서만).
   - **6.5단계 — 기본 브랜치 등록 커밋** (`rd task fr-register --slug {short-title}`): 등록 결과가 fr 브랜치와 함께 유실되지 않도록 기본 브랜치에 커밋합니다. **AI 는 별도 등록 커밋을 만들지 않고 push 하지 않습니다** — 이 커밋은 그 작업의 `archive.sh` push 에 실립니다. 등록 뒤에 행·상세를 고치면 기본 브랜치와 fr 브랜치가 갈라져 archive 가 풀지 못하므로, 필드를 다 정한 뒤 한 번만 등록합니다.
   - **7단계 — 완료 메시지**: 아래를 출력합니다. 그대로 보입니다.

     > FR 등록: **{short-title}** — {summary}
     > FR 등록 커밋: {기본 브랜치} {해시}   ← 이미 있으면 그 줄, 생략됐으면 `경고: …` 줄
     > 팀에 넘기려면 `/fr push {short-title}` 을 요청하십시오.   ← 팀 대기열이 있는 저장소에서만 (`issue_queue.sh has-team-queue` 가 0)

     둘째 줄이 `경고: 기본 브랜치 등록 커밋을 생략했습니다 — …` 이면 **등록은 성공**입니다(파일은 현재 워킹트리에 있습니다). 사유와 복구 명령을 그대로 보이고 계속합니다. 커밋 게이트·훅을 우회해 대신 커밋하지 않습니다. 사유가 `index-header-mismatch` 면 안내대로 기본 브랜치에서 `fr_cmd.sh index-migrate` 를 먼저 커밋합니다(helper 규약: `rd-workflow/scripts/lifecycle/README.md` 의 `fr-register` 절).
4. 종료 코드가 0 이 아니면 stderr 안내를 그대로 보이고 멈춥니다: 1 은 중복(등록하지 않음), 2 는 값 형식 오류(고쳐서 다시 실행), 3 은 머리행 검사 실패, 4 는 인덱스 잠금 실패(잠시 뒤 다시 실행)입니다. 인덱스 쓰기가 실패하면 스크립트가 방금 만든 상세 파일을 지우므로 같은 short-title 로 다시 등록할 수 있습니다.

### 다른 하위 명령이 쓰는 옵션

- `--status <idea|validated|ready-for-request>`, `--github <값>`: 상세의 `status`·`github-issue` 와 인덱스의 상태·GitHub 칸을 그 값으로 씁니다(`/fr take` 가 `validated` 와 Issue URL 을 넘깁니다). `--github` 를 주면 `/fr push` 안내 줄을 내지 않습니다.
- stdin 의 `work-submodule: <경로>` 줄: 상세에 그 필드를 넣습니다.
- `--append-file <파일>`: 그 파일의 내용을 상세 파일 끝에 그대로 붙입니다(`/fr take` 의 Issue 본문 절 — 절 전체를 파일에 써서 넘깁니다). 외부에서 온 글을 stdin 필드와 섞지 않기 위해 파일로 받습니다.
- `--date YYYY-MM-DD`: 날짜를 지정합니다(기본은 오늘).

### 규칙

- **reset**: 이전 버전의 `/fr add` 가 기본 체크아웃에 Short Title 을 남겼으면 `bash rd-workflow/scripts/rd task set-title -` 를 씁니다. 허용 조건은 `Status == 대기 중` **그리고** `fr-branch` 가 활성이 아님(값이 비었거나 그 브랜치 ref 가 없음) 이며, 둘 다 성립해야 `short-title`·`source-fr` 을 함께 sentinel(`-`)로 되돌립니다. **`--force` 로는 reset 되지 않습니다** — 이 경로는 진행 중 작업 보호의 우회 통로를 열지 않기 위해 의도적으로 `--force` 를 받지 않으며, 조건 미충족·force 동반 모두 상태를 바꾸지 않고 사유만 알립니다. 정말 막혔다면 그 작업을 archive 하는 것이 정본 경로입니다.
- 같은 short-title 이 인덱스에 이미 있거나 `items/` 에 같은 파일명이 있으면 스크립트가 등록하지 않고 알립니다(done/dropped 로 인덱스에서 삭제된 항목도 상세 파일이 남습니다). 기본 브랜치의 `items/` 에 같은 파일이 있는지도 봅니다 — fr 브랜치 세션에서는 현재 트리에 없어도 기본 브랜치에 이미 등록된 FR 이 있을 수 있습니다.
- FUTURE_REQUESTS.md의 기존 형식(테이블 구조, 상태 값)을 변경하지 않습니다. 인덱스를 손으로 고치거나 `sed -i` 로 행을 넣지 않습니다.
- 이 subcommand는 FR 등록만 합니다. REQUEST.md 작성이나 구현은 하지 않습니다.
- 등록 대상이 rd-workflow 인프라 자체의 결함이면(소비 프로젝트 한정) FR로 등록하지 않고 `rd-workflow/docs/guides/workflow-defect-reporting.md` 규약(보고 파일 생성)을 따릅니다.
- `/fr add` 는 `fr_github` 값과 상관없이 GitHub Issue 를 만들지 않습니다. `fr_github` 와 기존 `github-issue` 값은 `/fr list` 의 GitHub 칸 표시에만 남습니다. 팀 대기열로 넘기는 것은 `/fr push` 입니다.
- 상태 허용값은 `idea`·`validated`·`ready-for-request`·`blocked`·`awaiting-merge`·`done`·`dropped`·`parked`·`handed-off` 입니다. 등록은 `idea` 로 시작합니다. `handed-off` 는 `/fr push` 로만 만들어집니다.
- `priority` 는 인덱스에서만 관리하고 상세 파일에는 넣지 않습니다(허용 값 `P1`·`P2`·`P3`·`-`, 바꾸는 것은 `/fr pri`).
