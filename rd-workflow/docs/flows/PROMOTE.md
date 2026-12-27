# Promote (작업 승격과 세션 기동)

이 문서는 `promote.sh` 가 작업을 fr 브랜치·worktree 로 올리고 작업 세션을 띄우는 단계의 정본입니다. 2026-12-11 에 `WORKFLOW.md` 에서 옮겼습니다. 등급 판정과 등급별 절차는 [`WORKFLOW.md`](WORKFLOW.md) 에 있습니다.

## 상황 색인

| 상황 | 읽을 절 |
|---|---|
| promote 가 체크아웃에 커밋되지 않은 REQUEST·spec·plan 을 fr 브랜치로 옮긴다, 문서 이관이 실패했다(`exit 4`) | 「문서 이관 (promote 단계)」 |
| promote 가 작업 세션을 띄운다 — 백엔드, 모델과 effort, 인계 제출 확인, launch 상태별 호출 세션의 거취, 깊이 1 제한 | 「세션 기동」 |
| 띄울 세션의 모델을 정한다 | 「세션 기동」 의 「작업 세션 모델 기준」 |
| 줄기를 Codex 로 띄운다(`--agent codex`) | 「세션 기동」 의 「줄기 실행 AI」 |
| launch 결과를 기동한 백엔드로 조회할 수 없다 | 「기동한 백엔드로 조회할 수 없을 때」 |
| 여러 작업이 진행 중이다 — `rd task`·`archive.sh` 가 어느 작업을 대상으로 삼는가(`--task`) | 「대상 선택 규칙」 |
| `--no-worktree` 로 시작한 작업을 마감하거나 취소한다 | 「`--no-worktree` 작업의 마감 경로」 |
| promote 를 취소한다(`promote_rollback.sh`, `--force`) | 「취소(rollback)가 보존하는 것과 `--force`」 |

## 문서 이관 (promote 단계)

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

## 세션 기동

worktree 를 만든 뒤 `promote.sh` 는 **그 worktree 에서 작업할 에이전트 세션을 기동하려 시도**합니다. 여기서 보장하는 것은 두 가지뿐입니다 — worktree 가 준비되고, 그 안에서 세션을 여는 명령이 화면에 제시됩니다. **실제 자동 기동은 터미널 herdr(`HERDR_ENV=1`), herdr app(`HC_TERMINAL_ID`), Orca(`ORCA_AGENT_SESSION_ID` 또는 `ORCA_TERMINAL_HANDLE` 과 `orca` 명령) 중 한 곳 안에서 돌고 있을 때만** 일어나며, 그 밖의 환경에서는 제시된 명령을 사람이 직접 실행합니다. 즉 세 백엔드는 선택적 의존이지 전제가 아닙니다.

**백엔드 판정과 기록.** promote 는 터미널 herdr → herdr app → Orca → 없음(`none`) 순서로 기동 백엔드를 고릅니다. 여러 환경 변수가 함께 있으면 앞 순서의 백엔드를 씁니다. 고른 값은 기동 예약 때 색인의 `launch-backend` 필드(`herdr`|`hc`|`orca`|`none`)에 남습니다. Orca 는 이 필드와 함께 `launch-tab` 에 세션 handle 을 남깁니다(`term_…` 는 터미널, `structured-agent-session-<id>` 는 채팅). 이후 생존 조회·인계 확인·`resolve-launch`·rollback 은 지금 셸의 환경이 아니라 이 기록값의 백엔드로 조회합니다. 값이 없는 옛 행은 `herdr` 로 봅니다.

| 항목 | 터미널 herdr | herdr app | Orca |
|---|---|---|---|
| 기동 방식 | `herdr` 로 tab 을 만들고 그 안에서 에이전트를 시작 | `hc run --bg --outlive-parent` 로 세션을 띄우고 `herdr.space` 라벨로 현재 space 에 tab 생성 | `orca agent launch --worktree path:<wt>` 로 그 worktree 에 채팅 에이전트를 시작(focus 를 옮기지 않음) |
| tab 이름 | 작업 slug | 번호로 생긴 tab 을 기동 직후 작업 slug 로 바꿈 | 이름을 붙이지 않음. 사이드바의 `fr/<slug>` worktree 아래에 나타남 |
| 인계 전달 | 세션이 뜬 뒤 인계 문구를 입력으로 보냄 | 인계 문구를 기동 인자로 넘기고, 첫 턴이 시작됐는지로 처리를 확인 | 인계 문구를 기동 인자(`--prompt`)로 넘기고, 첫 턴이 시작됐는지로 처리를 확인 |
| 생존 조회 | `herdr` 의 agent 상태 | `hc get` 의 상태(`finished` 면 종료) | 채팅은 `orca agent show`, 터미널은 `orca terminal show` 로 그 worktree 에 붙어 있는지 확인 |
| 세션 종료 시 tab | 발행을 마친 작업의 tab 은 pane 하나이고 세션이 입력 대기(`idle`·`done`)이며 입력창이 비어 있으면 기본 체크아웃의 `rd task list` 가 닫음. `/fr do` 마감의 `close.sh` 는 `rd task list --close-tab-only <slug>` 로 그 줄기 tab 만 닫음. `/fr do` 재기동(`fr_do/relaunch.sh`)은 설계를 마친 줄기의 tab 을 같은 규칙으로 닫음. 그 밖에는 남음(사람이 닫음) | 저절로 사라짐. 발행을 마친 작업은 세션이 입력 대기(`idle`·`done`)이고 입력창이 비어 있으면 기본 체크아웃의 `rd task list` 가 그 세션을 끝냄(같은 tab 에 나눠 둔 다른 pane 은 남음) | 남음(사람이 닫음). 채팅은 CLI 로 닫을 수 없음 |
| 확인한 OS | macOS | macOS | macOS 에서 확인함(Orca 1.4.271) |

herdr app 에서 띄운 작업 세션은 앱 왼쪽 Agents 패널에 부모 세션의 하위 항목으로 나타납니다. Claude Code 의 Agent 도구 subagent 는 같은 프로세스 안에서 돌므로 이 패널에 나타나지 않습니다. 진행 상황은 Claude Code 하단 표시줄에서 확인합니다.

Orca 에서 띄운 작업 세션은 Orca 사이드바의 `fr/<slug>` 아래 에이전트로 나타납니다. `rd task list` 는 이 에이전트를 닫지 않으므로 직접 닫아 주십시오.

작업 세션을 띄운 뒤 promote 는 호출 세션을 공유 감시 데몬에 등록합니다(`publish_approval` 이 `caller`·`auto` 일 때). 등록되면 발행 요청·결과와 함께 작업의 멈춤·답 대기·대화 길이가 호출 세션에 옵니다. Orca 로 띄운 작업은 발행 요청·결과만 옵니다. 등록하지 못하면 promote 가 대신 쓸 명령을 안내하며, 그 명령은 발행 사건만 알립니다. 사건을 받았을 때 할 일은 [`PUBLISH.md`](PUBLISH.md) 「호출 세션의 몫」 에 있습니다.

기동은 **현재 workspace 안에 tab 을 새로 만들어** 그 안에 세션을 띄웁니다(화면을 분할하지 않습니다). tab 의 이름은 작업 slug 이고, herdr 의 agents 패널은 행마다 그 tab 이름을 보여주므로 **동시에 여러 작업이 떠 있어도 목록에서 바로 구분됩니다.** 사용자의 focus 는 가져오지 않습니다.

**기동되는 Claude 세션의 모델과 effort.** 설정이 없으면 작업 탭은 **현재 세션과 같은 모델과 effort** 로 뜹니다. 별도 설정 없이도 부모를 따라갑니다. 칸마다 높은 것부터 아래 순서로 정합니다.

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

**줄기 실행 AI (Claude 또는 Codex).** 줄기를 돌릴 AI 는 `claude`(기본)와 `codex` 입니다. 높은 것부터 아래 순서로 정합니다.

| 순서 | 출처 |
| --- | --- |
| 1 | `promote.sh --agent <값>` |
| 2 | 환경 변수 `RD_SESSION_AGENT` |
| 3 | `models.json` 의 `session.agent` |
| 4 | `claude` |

- `gemini` 나 모르는 값은 worktree 를 만들기 전에 거부하고, 이번 범위 밖(후속 작업)이라고 알립니다.
- light 줄기(`rd light start <slug> --handoff <파일> --agent <값>`)도 같은 순서로 정하고 light 기록에 같은 `agent` 칸을 남깁니다. `rd light upgrade` 로 올리면 그 줄기의 값을 promote 에 넘겨 작업 색인에 그대로 남깁니다.
- codex 의 모델·effort 는 `models.json` 의 `session.codex.model`·`session.codex.effort` 에서 읽어 `-m <모델>`·`-c model_reasoning_effort=<값>` 으로 넘깁니다. 비어 있으면 넘기지 않습니다. `RD_SESSION_MODEL`·`RD_SESSION_EFFORT` 와 아래 「작업 세션 모델 기준」 은 Claude 줄기에만 적용됩니다.
- 백엔드별 기동: 터미널 herdr 는 `herdr agent start --kind codex`, herdr app 은 `hc run … env RD_CHILD_SESSION=1 RD_AGENT=codex codex …`, Orca 는 `orca agent launch --agent codex` 입니다. 인계문은 각 백엔드가 Claude 때와 같은 방식으로 넘깁니다(herdr 는 agent prompt, hc 는 `codex` 의 첫 위치 인자, Orca 는 `--prompt`). 수동 안내 명령은 `cd <worktree> && RD_AGENT=codex codex …` 입니다. Orca 는 이 머신에 없어 `--agent codex` 는 실측하지 못했습니다.
- codex 로 띄운 세션에는 herdr·hc·수동 명령이 `RD_AGENT=codex` 를 넘깁니다. Orca 는 환경 변수를 넘기지 않으므로, 리뷰 세션은 `RD_AGENT` 가 없으면 작업 색인에 남은 이 worktree 의 `agent=codex` 를 읽습니다. 리뷰 세션이 이 값으로 작업 AI 를 알아 리뷰어 후보에서 같은 계열을 뺍니다(`FILE_BASED_REVIEW_PIPELINE.md` 「리뷰어 선택과 순환」). Claude 줄기에는 넘기지 않습니다(`CLAUDECODE` 로 판별되고, 기동 명령이 이전과 같습니다).
- **확인 창은 저장소마다 처음 한 번 사람이 승인합니다** (2026-12-14 실측, codex-cli 0.177.4). linked worktree 는 기본 체크아웃의 Codex 신뢰를 그대로 씁니다. rd 는 신뢰를 대신 등록하지 않습니다 — 신뢰하면 프로젝트 hook 이 샌드박스 밖에서 돌기 때문입니다. promote 는 기동 전에 `<Codex 홈>/config.toml`(`${CODEX_HOME:-~/.codex}`)을 읽기만 하고, 아래 창이 뜰 때만 알립니다. 창이 뜨면 결과는 `unknown` 이고 승인 뒤 아래 「resolve-launch」 로 인계합니다.
  - 폴더 신뢰 창(Trust this folder?): 기본 체크아웃이 신뢰돼 있지 않을 때 뜹니다. worktree 에서 「Trust and continue」 를 승인해도 저장소 루트(기본 체크아웃)에 저장돼 다음 줄기부터는 뜨지 않습니다.
  - hook 검토 창(Hooks need review): 프로젝트 `.codex/hooks.json` 을 아직 신뢰하지 않았거나 내용이 바뀌었을 때 뜹니다. 「Trust all and continue」 로 승인해야 rd hook 이 켜집니다. 승인은 기본 체크아웃 경로로 저장되고 worktree 도 그 기록을 씁니다. 내용이 바뀐 경우는 promote 가 미리 알리지 못합니다(기록이 있는지만 봅니다).
  - 업데이트 창: codex 줄기에는 `-c check_for_update_on_startup=false` 를 넘겨 기동 때 업데이트 확인을 끕니다. npm·bun·brew 로 설치한 Codex 는 이 확인이 켜져 있으면 업데이트 창이 입력을 막습니다. 사용자의 `config.toml` 은 바꾸지 않습니다.
- **샌드박스 쓰기 경로.** Codex 의 `workspace-write` 샌드박스는 작업 폴더의 `.git` 과 linked worktree 의 git 폴더를 읽기 전용으로 둬 커밋이 막히고, 기본 체크아웃(마감 보고·archive 의 병합)에도 쓰지 못합니다. promote 는 codex 줄기에 `--add-dir <기본 체크아웃> --add-dir <기본 체크아웃>/.git --add-dir <기본 체크아웃>/.git/worktrees/<이름>` 을 넘깁니다(`--no-worktree` 면 `--add-dir <기본 체크아웃>/.git` 만). `.git` 만 넘기면 worktree 의 git 폴더가 다시 막혀 셋을 함께 넘깁니다. git 폴더가 체크아웃 밖에 있는 저장소(`git init --separate-git-dir`)는 git 이 기본 체크아웃 위치를 알려 주지 않아 기본 체크아웃을 넘기지 않고 git 폴더와 worktree 의 git 폴더만 넘깁니다. 이때 Codex 줄기는 기본 체크아웃에 쓰지 못합니다.
  - 그 줄기에서는 Codex 의 `.git` 보호가 꺼져 `.git/hooks`·`.git/config` 도 고칠 수 있습니다. 넘기지 않으려면 promote 앞에 `RD_CODEX_ADD_DIRS=0` 을 붙입니다. 그러면 Codex 줄기는 커밋할 때 승인 창을 띄우거나 커밋하지 못합니다.
  - Codex 의 `sandbox_mode` 가 `workspace-write` 가 아니면 Codex 가 「Ignoring --add-dir … Switch to workspace-write」 를 알리고 이 인자를 무시합니다.
  - Orca 백엔드는 `orca agent launch` 가 codex 인자를 받지 않아 업데이트 끄기·쓰기 경로가 가지 않습니다.
- codex 세션은 Claude 화면 전용 판정을 쓰지 않습니다. 입력창 잔존 판정과 붙여넣기 재전달을 하지 않고, `resolve-launch` 는 「<slug> 탭 화면을 직접 확인하십시오」 로 끝납니다. 프로세스 확인은 `codex` 프로세스도 받습니다.
- 고른 값은 색인에 `agent=codex` 로 남고(claude 이면 남기지 않아 색인 모양이 이전과 같음), `rd task list` 가 그 작업 줄에 `→ 실행 AI: codex` 를 보입니다. 고르지 않으면 이전과 같은 명령이 나옵니다.

**작업 세션 모델 기준.** 위 표는 promote 가 값을 읽는 순서입니다. 어떤 모델로 띄울지는 promote 를 부르는 세션이 묻지 않고 정합니다. 아래에서 처음 맞는 것을 씁니다.

1. 사용자가 이 작업의 모델을 지정했으면 그 값을 `RD_SESSION_MODEL` 로 넘깁니다.
2. `bash rd-workflow/scripts/model_select.sh show session` 의 `작업 세션 모델` 이 `미설정` 이 아니면 프로젝트가 정해 둔 것입니다. 변수를 넘기지 않고 그 설정을 따릅니다. 대화형 `/fr do` 는 이 단계를 건너뜁니다(`claude_skills/fr/do.md` 「1. 고르기와 착수 보고 표」 7단계).
3. 아래 표로 정해 `RD_SESSION_MODEL` 로 넘깁니다.

| 작업 | 모델 |
| --- | --- |
| 모든 작업(설계가 열려 있는 작업 포함) | `opus` |
| `opus` 를 `xhigh` 이상으로 돌렸는데도 결과가 모자랐던 작업을 다시 함(아래 「모자란 결과의 기준」) | `fable` — 사용자가 정함 |

- 설계가 크거나 어려워 보인다는 것만으로는 `fable` 을 쓰지 않습니다. 그런 작업은 effort 를 올립니다.
- **모자란 결과의 기준**: 처음 띄울 때는 보지 않고, 같은 작업을 다시 띄울 때만 봅니다. 다음 중 하나면 모자란 결과입니다.
  - 리뷰가 턴 한도에 닿았는데 종결을 막는 이의가 남았습니다.
  - 구현을 버리고 처음부터 다시 하기로 했습니다.
  - 사용자가 결과를 보고 다시 하라고 했습니다.
  - 요구사항이 모호했거나 권한·환경 문제로 막힌 작업은 해당하지 않습니다. 모델을 바꿔도 풀리지 않습니다.
- 모자란 결과면 먼저 `opus` 그대로 `RD_SESSION_EFFORT=xhigh`(`/fr do` 는 그 줄기의 effort)로 다시 띄웁니다. 이미 `xhigh` 이상이었으면 AI 가 이유와 함께 `fable` 을 제안하고 사용자가 정합니다. 사용자가 정하기 전에는 `fable` 로 띄우지 않습니다.
- 근거(2026-12-22 확인): Opus 5.6 은 Anthropic 이 발표한 코딩 벤치마크에서 Fable 5.2 를 앞섭니다(FrontierCode 2.0 57.6% 대 50.2%, Terminal-Bench 4.1 73.0% 대 68.0%, https://www.anthropic.com/news/claude-opus-5-6 ). 입력·출력·캐시 쓰기 단가는 Fable 5.2 의 절반이고 캐시 읽기는 같습니다. 공식 모델 선택 안내도 Opus 5.6 에서 시작하고 `xhigh`·`max` 로 모자랄 때 Fable 5.2 로 옮기라고 합니다(https://platform.claude.com/docs/en/about-claude/models/choosing-a-model ). 새 모델이 나오면 이 표를 다시 봅니다.
- `opus` 도 생략하지 않고 넘깁니다. 넘기지 않으면 부모 세션을 상속해 fable 세션이 띄운 작업이 모두 fable 로 뜹니다.
- 넘기는 형식은 `RD_SESSION_MODEL=<모델> bash rd-workflow/scripts/lifecycle/promote.sh --size large|small …` 입니다. effort 는 모자란 결과로 다시 띄울 때 말고는 이 기준으로 정하지 않습니다.
- 시작 보고 블록의 `작업 세션 모델` 에 `opus — 기본` 처럼 모델과 이유를 적습니다. 2번이면 `<설정값> — 프로젝트 설정` 으로 적습니다. 이 줄이 있는 시작 보고 블록을 내지 않았으면(`light` 에서 올린 작업 포함) promote 직전에 같은 줄을 냅니다.
- 띄운 세션은 구현까지 같은 모델로 돕니다. 예외는 대화형 `/fr do` 줄기입니다 — `fable` 로 띄운 줄기는 spec/plan 리뷰를 마치면 호출 세션이 설계 탭을 닫고 같은 worktree 에 `opus` 세션을 다시 띄워 구현을 잇습니다(`claude_skills/fr/do.md` 1절 7단계의 구현 모델과 「감시 이벤트 처리」 의 「전환 요청 처리」, `scripts/fr_do/relaunch.sh`). 다시 띄우는 것은 이 promote 를 같은 slug·같은 인계 파일로 다시 부르는 것이라 작업 상태·브랜치·worktree 는 그대로이고, 새 세션의 첫 입력에 「구현 세션:」 줄과 spec·plan 경로가 들어갑니다.
  - 실측(2026-12-18, 설계 단계가 있던 `fable` 작업 5건): 구현 이후(spec/plan 리뷰 종결부터 발행까지)가 작업 비용의 약 70% 였습니다. 같은 세션에서 `opus` 로 바꿨다면 약 20%(전환 때 그 시점 대화를 한 번 다시 캐시하는 비용 포함), 문서만 읽는 새 `opus` 세션으로 넘겼다면 그보다 더 줄었을 것으로 추정합니다.
  - 그래서 대화형 `/fr do` 는 위 예외로 재기동합니다. 그 밖의 경로(사람이 부른 promote, 무인 실행)는 자동으로 다시 띄우지 않습니다.
  - 설계 탭에서 `/model` 로 모델을 바꾸지 않습니다. Claude Code 의 `/model` 은 고른 모델을 새 세션의 기본값으로도 저장해, 사용자가 직접 여는 세션의 모델까지 바뀝니다(2.1.352 기준). `/fr do` 밖에서 사람이 구현을 `opus` 로 넘기려면 설계 세션을 끝내고 같은 worktree 에서 `claude --model opus` 로 새 세션을 열어 「REQUEST.md·CURRENT_TASK.md·spec·plan 을 읽고 `구현 대기` 에서 이어서 구현」 을 입력합니다.
- 무인 실행(`--headless`)에는 쓰지 않습니다. 세션을 띄우지 않고 `headless.claude` 값을 씁니다.

기동 직후 세션이 신뢰 확인 같은 다이얼로그를 띄워 `blocked` 로 들어가는 경우가 있습니다 — worktree 는 늘 처음 여는 경로라 드문 일이 아닙니다. 이때 결과는 `unknown` 이고 **tab 은 닫지 않습니다.** 승인은 사람이 합니다. 다만 **승인만으로 작업이 이어지지는 않습니다** — 인계 문구는 승인 뒤에야 전달할 수 있으므로, 그 세션은 승인 직후 지시를 기다리는 상태입니다. 승인한 뒤 `bash rd-workflow/scripts/rd task resolve-launch <slug>` 를 실행하면 세션 생존을 확인해 `launch=ok` 로 확정하고 **그 자리에서 인계 문구를 전달**합니다. 전달에 실패해도 생존 확정은 유효하며, 그때는 인계 문구를 화면에 출력하므로 세션에 직접 붙여 넣으면 됩니다. 시작 요청 뒤 응답이 늦어 시간 초과된 경우(`unknown`)도 같습니다 — tab 을 닫지 않고 같은 명령으로 확인·인계합니다.

**인계 제출을 확인하지 못했을 때 (터미널 herdr).** promote 는 인계 문구를 보낸 뒤 처리 시작을 확인합니다. 확인하지 못하면 문구가 Enter 없이 입력창에 남았을 수 있습니다.

- 이때 promote 가 세션 화면을 읽습니다. 세션이 idle 이고 입력창에 인계 문구(붙여넣기 표시 `[Pasted text #…]` 또는 첫 줄 `작업(FR): <slug>`)가 남아 있으면 Enter 만 한 번 보냅니다. 문구는 다시 보내지 않습니다. 승인 창이 떠 있거나(blocked) 화면으로 판정할 수 없으면 키를 보내지 않습니다.
- 그래도 확인하지 못하면 결과는 `unknown` 이고, 안내대로 `bash rd-workflow/scripts/rd task resolve-launch <slug>` 를 실행합니다. 호출 세션(AI)도 이 명령으로 복구할 수 있습니다.
- 사유(오류 코드, 마지막 상태, 복구 결과)는 색인 행의 `launch-reason` 과 promote 출력의 `promote: 기동 사유 — …` 줄에 남고, resolve-launch 가 먼저 보여 줍니다. 인계 전달 상태는 색인 행의 `launch-handoff`(`unsent`·`uncertain`·`sent`)에 남습니다.
- resolve-launch 는 인계를 보내지 않았음이 기록된 경우(`unsent` — 신뢰 확인 승인 뒤 등)에만 문구를 보냅니다. 그 밖에는 남은 문구에 Enter 를 보내거나, 세션이 이미 작업 중이거나 화면 기록에 제출 흔적이 있으면 그대로 둡니다. 어느 것도 확인하지 못하면 그 탭 화면을 확인하라고 사람에게 넘깁니다.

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

**대상 브랜치(`--target-branch goal/<이름>`).** 목표 루프의 루프 체크아웃에서 promote 를 부를 때는 그 체크아웃의 기준 브랜치(루프 브랜치)를 `--target-branch` 로 넘깁니다. 루프 체크아웃에서 빠뜨리거나 값이 기준 브랜치와 다르면 기본 브랜치로 넘어가지 않고 중단합니다. 루프 체크아웃이 아닌 곳에서 쓰거나 `--no-worktree` 와 함께 쓰면 거부합니다. 값은 task-state 의 `target-branch` 로 남아 archive·발행 큐가 같은 브랜치를 대상으로 씁니다. 목표 루프의 정본은 `claude_skills/goal-loop/` 입니다.

**깊이 1 제한.** 기동된 자식 세션은 또 다른 세션을 기동하지 않습니다(`RD_CHILD_SESSION=1` 이 상속됩니다). 자식 세션에서 `promote.sh` 를 부르면 worktree 는 정상적으로 만들어지고 기동만 건너뛰며, 수동 기동 명령이 나옵니다.

예외는 목표 루프의 루프 탭입니다. 루프 탭은 `/fr do` 로 줄기를 띄워야 하므로 `rd goal` 이 `RD_CHILD_SESSION` 을 넘기지 않고 띄웁니다(`scripts/goal_loop.sh`). 루프 탭이 띄운 줄기에는 이 제한이 그대로 걸립니다.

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

### 기동한 백엔드로 조회할 수 없을 때

지금 셸에서 기동한 백엔드를 쓸 수 없으면(예: herdr app 이나 Orca 에서 띄운 작업을 터미널 herdr 나 일반 셸에서 조회, herdr 미설치) 생존 조회가 언제나 "판정 불가" 로 돌아옵니다. `resolve-launch` 는 이때 그 작업을 어느 환경에서 기동했는지 함께 알려 줍니다. 그래도 작업을 끝낼 수 있도록 `resolve-launch` 는 두 갈래로 갈립니다.

- **자동 기동을 시도한 기록이 없는 작업** — 기동 예약(`launch-token`)이 없는 행입니다. 구버전 작업을 색인으로 흡수할 때 `launch=unknown` 으로 적히는 경우가 여기 해당합니다. 띄운 세션이 애초에 없으므로 사람 확인 없이 `launch=none` 으로 확정하고, 그 자리에서 `rollback`·`archive` 차단이 풀립니다.
- **기동을 시도했는데 결과를 모르는 작업** — 조용히 확정하지 않습니다. 살아 있는 세션을 없다고 적으면 같은 worktree 에 두 번째 세션을 띄우게 되기 때문입니다. 세션이 없거나 이미 끝났음을 **직접 확인한 뒤** `bash rd-workflow/scripts/rd task resolve-launch <slug> --assume-ended` 로 `failed` 확정합니다.

## 대상 선택 규칙

여러 작업이 동시에 진행 중일 때 `rd task` 명령(`set-status`·`archive`·`rollback` 등)이 어떤 작업을 대상으로 삼는지는 **호출 위치**가 정합니다(단일 판정 함수 `task_resolve_target`, `rd-workflow/scripts/_task_common.sh`).

| 호출 | 대상 판정 |
|---|---|
| 대상 지정 없이, 현재 체크아웃이 그 작업의 worktree 안 | 그 작업 (인자 불요) |
| 대상 지정 없이, 기본 체크아웃이고 그 task-state 가 fr 브랜치 없는 진행 중 작업(`fr-branch=null`) | 그 작업 (색인의 진행 중 작업 수와 무관) |
| 대상 지정 없이 기본 체크아웃에서 발행(`archive`), 그 작업의 발행이 정리 커밋 뒤 멈춘 상태(HEAD 또는 작업 이름 복구 커밋 아래가 fr 브랜치 없는 작업의 정리 커밋) | 그 작업 재시도 (색인 수·색인 파일과 무관) |
| 대상 지정 없이, 그 밖의 위치 | 진행 중 작업이 있으면 **자동으로 고르지 않고 중단** + 목록과 `--task` 지정 방법 안내 (상태 변경·조회·발행·취소 모두) |
| `--task <slug>` 명시 | 어느 위치에서 불러도 그 작업. 현재 체크아웃의 작업과 다르면 **경고 한 줄 후 진행**. 기본 체크아웃 작업은 이름으로 고르지 않습니다 |
| `archive.sh --fr-branch <브랜치>` (`--task` 없음) | 그 브랜치 (대상 판정을 하지 않음) |

## `--no-worktree` 작업의 마감 경로

`--no-worktree` 로 시작한 작업은 기본 브랜치 체크아웃을 그대로 점유하므로, 별도 worktree 로 옮기지 않고 마감합니다.

1. 작업 기록을 그 체크아웃 위에서 커밋합니다.
2. `git switch <기본 브랜치>` 로 되돌립니다.
3. `bash rd-workflow/scripts/lifecycle/archive.sh --task <slug>` 로 마감합니다 — `--task` 로 대상을 명시해야 하며, 되돌린 체크아웃에는 이제 그 작업의 파일이 없으므로 경로가 아니라 fr 브랜치 tip 에 커밋된 상태를 읽습니다.

발행 큐로 발행하는 작업(`rd publish request` → 허가 → `rd publish run`)은 2·3 단계를 손으로 하지 않습니다. 체크아웃을 fr 브랜치에 둔 채 그 자리에서 `rd publish run` 을 실행하면, run 이 재검증 뒤 체크아웃을 기본 브랜치로 바꾸고 `archive.sh --task <slug>` 로 발행합니다. 발행이 끝나지 않으면(실패·부분 완료) 체크아웃을 fr 브랜치로 되돌리므로 그 자리에서 다시 요청하거나 `rd publish run` 으로 복구합니다. `rd publish run` 전에 먼저 `git switch` 하면 그 체크아웃의 task-state 가 기본 브랜치의 것이 되어 run 이 작업을 정하지 못합니다. 체크아웃이 fr 브랜치인 채로 `archive.sh` 를 직접 부르면 리뷰 판정 전에 멈추고 2·3 단계를 안내합니다.

마감이 아니라 **취소**할 때도 기본 worktree 를 지우지 않습니다. `bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task <slug>` 는 대상이 기본 worktree 이면 worktree 제거 대신 **체크아웃을 기본 브랜치로 되돌린 뒤** fr 브랜치와 색인 행만 정리합니다(되돌릴 수 없으면 — 예: 커밋되지 않은 변경 — 아무것도 바꾸지 않고 멈춥니다).

## 취소(rollback)가 보존하는 것과 `--force`

`rollback` 은 worktree 와 브랜치를 지우는 파괴적 명령이므로, 지우기 전에 두 가지를 확인하고 **하나라도 걸리면 아무것도 바꾸지 않고 멈춥니다.**

| 확인 | 걸렸을 때 |
|---|---|
| 그 작업에 기동된 에이전트 세션이 살아 있는가(`launch=ok` 이고 생존 확인이 `dead` 가 아님. 자동으로 띄우지 못한 `none`·`failed` 는 worktree 에서 손으로 연 세션이 보일 때) | 세션을 먼저 끝내라고 안내하고 중단. 실행 중인 세션이 만든 변경을 지우지 않기 위해서입니다 |
| 대상 worktree 에 커밋되지 않은 변경이 있는가 | 변경 목록(앞 10건)을 보여 주고 중단. 커밋·stash 방법을 함께 안내합니다 |

`launching`·`unknown` 은 기존대로 `resolve-launch` 로 해소한 뒤 다시 시도합니다.

취소를 정말 진행하려면 **`--force`** 를 붙입니다 — "살아 있을 수 있는 세션과 미커밋 작업물을 알고도 버린다" 는 뜻이며, 버리는 내용을 경고로 출력한 뒤 진행합니다. 무엇을 잃게 되는지 미리 보려면 `--dry-run` 이 같은 요약(세션 상태 + 미커밋 변경)을 출력합니다.
