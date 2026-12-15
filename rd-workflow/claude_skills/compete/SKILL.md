---
name: compete
description: >
  Hand the same task to several AI streams (claude·codex·agy), each in its own worktree, branch and herdr tab, then converge
  them: measure every branch and the base under the same conditions one at a time, run one-off mutation checks on weakly
  justified deletions, run three discussion rounds on the PRs (comment on others → accept or rebut and fix → per-file vote,
  one rebuttal for split files, moderator decides the rest on evidence), and build one derived PR whose body records each
  raised point, rebuttal and acceptance with measurement and mutation tables. Use when the user says "/compete <FR slug 또는
  작업 설명>", "여러 AI 에 같은 작업을 맡겨 경쟁시켜", "세 AI 안을 토론시켜 하나로 모아". Requires an explicit user request —
  never start it on the model's own initiative.
user-invocable: true
---

# /compete — 여러 AI 경쟁·수렴

같은 작업을 여러 AI 줄기에 따로 맡긴 뒤, 이 세션(진행 세션)이 같은 조건 측정·변이 확인·토론 3바퀴로 파일마다 가장 나은 안을 모아 도출안 PR 하나를 만듭니다. 진행 세션은 안을 내지 않고 측정·변이·진행·결정 기록만 합니다. 설계 정본은 `rd-workflow-workspace/specs/base/2026-12-15-2005-multi-ai-compete-converge-spec.md` 입니다(2026-12-14 test-diet 실험의 진행을 옮긴 것).

- 기계적인 단계는 도우미 `bash rd-workflow/scripts/compete/compete.sh <명령> <이름>` 이 합니다. 판단(지시 파일 쓰기, 댓글 읽기, 투표 집계, 결정, PR 본문)은 이 세션이 합니다.
- 바퀴마다 지시는 파일로 씁니다(틀: `rd-workflow/claude_skills/compete/rounds.md`). 줄기 탭에는 `compete.sh send` 로 경로 한 문장만 보냅니다.
- PR 본문·추천표·댓글 틀은 `rd-workflow/claude_skills/compete/pr-body.md` 입니다.
- 진행 상태는 기본 체크아웃의 `rd-workflow-workspace/.lifecycle/compete/<이름>/`(git 무시)에 있습니다. 지시 파일은 그 안의 `rounds/` 에 둡니다(`send` 가 상태 폴더 밖 파일은 보내지 않음).

## 하지 않는 것

- 어느 PR 이든(도출안 포함) 닫거나 merge 하지 않습니다. 도출안의 기본 브랜치 반영은 사용자가 따로 정하고, 반영은 별도 rd 작업(`standard`, final diff review 포함)으로 합니다.
- 줄기에게 서로를 판정시키지 않습니다. 줄기는 자기 안을 감싸는 쪽으로 기울 수 있어, 투표의 근거를 측정 숫자·변이 결과·코드 위치로 묶고 갈린 건은 진행 세션이 근거로 정합니다.
- 줄기 탭의 확인 창(blocked)에 답하지 않습니다. 사용자에게 「<탭> 탭이 답을 기다립니다」 한 줄만 알리고, 사용자가 그 탭에서 답합니다.
- 줄기들이 동시에 잰 시간을 비교 근거로 쓰지 않습니다. 같은 기계에서 겹쳐 돌면 시간이 몇 배로 흔들립니다. 비교는 `compete.sh measure` 의 차례 측정만 씁니다.
- 진행 세션이 줄기 브랜치를 고치거나 자기 안을 내지 않습니다. 예외는 줄기가 샌드박스 때문에 push·`gh` 를 못 할 때 그 브랜치를 대신 push 하고, 줄기가 파일로 넘긴 본문으로 PR 을 여는 것뿐입니다.

## 명령

| 명령 | 하는 일 |
| --- | --- |
| `start <이름> --ai <a,b[,c]> --task-file <파일> [--cmd <비교 명령>] [--setup <준비 명령>] [--pass-regex <ERE>] [--scope pr\|table] [--model <ai>=<값>] [--effort <ai>=<값>]` | 사전 검사 뒤 AI 마다 `exp/<이름>-<AI>` 브랜치·worktree·인계 파일을 만들고 herdr 탭으로 띄웁니다. 검사가 하나라도 실패하면 아무것도 만들지 않습니다 |
| `status <이름>` | 줄기마다 탭·모델·herdr 상태·인계·브랜치 끝·PR |
| `wait <이름>` | 모든 줄기가 idle·done 이면 0, blocked 면 3, 사라지면 4 로 끝납니다. 백그라운드로 돌립니다 |
| `send <이름> <지시 파일> [--to <ai,…>]` | idle·done 인 줄기에만 경로 한 문장을 보냅니다 |
| `resend <이름> <ai>` | 기동 때 인계를 보내지 못한 줄기(확인 창·agy 신뢰 창)에 인계를 보냅니다 |
| `measure <이름> [--targets base,<ai>…,merged] [--label <라벨>]` | 기준과 대상을 같은 명령으로 하나씩 차례로 잽니다. 다른 self_test·같은 비교 명령이 돌면 기다리고 load 를 30초 간격으로 기록합니다 |
| `mutate <이름> --id <id> --target <base\|ai\|merged> --patch <파일> [--cmd <명령>] [--control] [--skip-precheck]` | 임시 worktree 에서 준비 → 변이 전 실행 → patch 적용 → 실행. 잡힘·샘·준비 실패·변이 전 실패·적용 실패. `--control` 은 기준 커밋 대조 |
| `merged <이름> --from <ai>` | 도출안 브랜치 `exp/<이름>-merged` 와 worktree 를 그 줄기 브랜치 끝에서 만듭니다 |
| `close <이름>` | idle·done 이고 미커밋 변경이 없는 줄기 탭만 닫습니다. worktree·브랜치는 지우지 않습니다 |

`measure`·`mutate` 는 오래 걸리므로 백그라운드로 돌리고 출력은 로그 파일로 받습니다. 결과는 상태 폴더의 `measure/<라벨>/summary.md`·`mutate/summary.tsv` 에 남습니다.

## 시작

1. **자리 확인** — 이 세션이 기본 체크아웃의 진행 세션인지, 터미널 herdr 안인지 봅니다. 자식 세션(`RD_CHILD_SESSION`)이면 줄기를 띄울 수 없으니 기본 체크아웃에서 새 세션을 열라고 안내하고 멈춥니다. 나머지 사전 조건(고른 AI 의 CLI, `gh` 로그인, GitHub 원격, 같은 이름의 브랜치 없음)은 `start` 가 검사하고 무엇이 없는지 알립니다.
2. **작업 확정** — 인자가 FR slug 면 `rd-workflow-workspace/backlog/items/` 의 상세 파일을 읽어 목표·제약·완료 조건을 가져옵니다. 작업 설명이면 그 글을 씁니다. 이름은 FR slug, 없으면 작업 설명에서 만든 소문자·숫자·`-` slug 입니다(`<이름>-<AI>` 가 60자 안).
3. **시작 문답** — 선택 창 하나에 아래 넷을 묻습니다. 선택지마다 얻는 것·잃는 것을 적습니다.
   - 줄기 AI(여러 개 고르기): claude·codex·agy. 설치되지 않은 CLI 는 설명에 「설치 안 됨」 으로 적습니다. 둘 이상이어야 합니다.
   - 비교 명령과 통과 조건: 프로젝트 규칙에서 찾은 검증 명령 후보와 「없음 — 측정 생략(변이·토론만)」. 의존성 설치가 필요한 프로젝트면 준비 명령도 받습니다(시간 재지 않음). 통과 조건은 종료 코드 0 이고, 출력에서 찾을 정규식이 필요하면 함께 받습니다.
   - 결과물 범위: 「도출안 PR 까지(기본)」 · 「추천표까지」(도출안 브랜치·PR 을 만들지 않음).
   - 원격에 올라가는 것의 확인: 「줄기마다 `exp/<이름>-<AI>` 브랜치를 원격에 올리고 PR·댓글을 답니다. 기존 PR 은 닫거나 merge 하지 않습니다」 — 「진행」·「그만둠」.
4. **작업 파일** — 진행 세션이 임시 파일에 작업 내용을 씁니다: 목표, 지켜야 할 것(FR 의 제약·완료 조건, 지우거나 줄이는 것마다 다른 무엇이 대신하는지 근거를 적을 것), 검증 방법(프로젝트 규칙의 명령), 비교 명령이 있으면 그 명령. `start` 가 상태 폴더의 `task.md` 로 옮깁니다.
5. **띄우기** — `bash rd-workflow/scripts/compete/compete.sh start <이름> --ai … --task-file <파일> [--cmd … --setup … --pass-regex …] --scope <pr|table>`. 결과 표를 사용자에게 보입니다. 인계를 보내지 못한 줄기가 있으면(첫 기동의 확인 창, agy 의 폴더 신뢰 창) 그 탭에서 승인할 것과 `compete.sh resend <이름> <ai>` 를 안내하고, 승인 뒤 실행합니다.

## 단계

### 1. 구현 끝 기다리기

`compete.sh wait <이름>` 을 백그라운드로 돌립니다. 끝나면 줄기마다 화면을 읽어(`herdr agent read <에이전트> --source recent-unwrapped`) 끝났는지 판단합니다. idle 만으로 끝났다고 보지 않습니다. 종료 코드 3(blocked)이면 사용자에게 「<탭> 탭이 답을 기다립니다」 한 줄을 알리고 다시 기다립니다.

### 2. PR 확인

`compete.sh status <이름>` 으로 줄기마다 PR 이 열렸는지 봅니다. 본문 첫 줄 「작성:」 과 (가)(나)(다) 절이 빠졌으면 그 줄기에 보완을 요청합니다(`rounds.md` 「PR 보완 요청」, `send --to <ai>`). 줄기가 push·`gh` 를 못 한다고 하면 진행 세션이 그 브랜치를 대신 push 하고, 줄기가 상태 폴더에 넘긴 본문 파일로 PR 을 엽니다.

### 3. 같은 조건 측정

비교 명령이 없으면 건너뜁니다. 먼저 모든 줄기에 「측정 중 알림」(테스트 금지와 예상 끝 시각)을 보냅니다. 그다음 `compete.sh measure <이름> --label first` 를 백그라운드로 돌립니다. 끝나면 `measure/first/summary.md` 의 표를 모든 PR 에 같은 댓글로 답니다(`pr-body.md` 「측정 댓글」). 동시에 잰 각 줄기의 (다) 값은 비교에 쓰지 않습니다.

### 4. 변이 확인

각 PR 이 지우거나 줄인 것 가운데 근거가 약한 것(다른 무엇이 대신한다는 근거가 코드에 없음)을 고릅니다. 그것이 잡던 결함을 대상 코드에 넣는 짧은 unified diff 를 `<상태 폴더>/mutate/<id>.patch` 로 쓰고, `compete.sh mutate <이름> --id <id> --target <ai> --patch <파일> [--cmd <좁힌 테스트 명령>] --control` 로 돌립니다. 「적용 실패」 면 patch 를 그 커밋에 맞게 고칩니다. 결과를 해당 PR 에 댓글로 답니다(`pr-body.md` 「변이 댓글」). 규약은 `rd-workflow/docs/guides/mutation-check.md` 이고, patch 는 커밋하지 않습니다.

### 5. 토론 1바퀴

`rounds.md` 「토론 1바퀴」 를 채워 `rounds/round1.md` 로 쓰고 `send` 로 보냅니다. 각 줄기가 남의 PR 마다 동의 / 반대 + 근거(코드 위치) / 결함 댓글을 답니다. 이 바퀴에는 자기 브랜치를 고치지 않습니다. 측정·변이가 돌고 있으면 테스트 금지와 그 끝 시각을 지시에 넣습니다.

### 6. 토론 2바퀴

「토론 2바퀴」 를 보냅니다. 각 줄기가 자기 PR 의 지적마다 수용·반박 + 근거로 답하고, 수용한 것은 고쳐 push 하고 답 끝에 「고친 커밋: <해시>」 를 적습니다. 변이에서 「샘」 이 나온 항목은 되살리거나 같은 실수를 잡는 단언을 넣는 것이 기본입니다.

### 7. 3바퀴 파일별 투표

대상 파일 목록을 만듭니다: 줄기 브랜치마다 `git diff --name-only <기준 커밋>..exp/<이름>-<AI>` 의 합집합에서 빌드 산출물(정본을 따라 만들어지는 사본)을 뺍니다. 「3바퀴 투표」 를 보내면 각 줄기가 자기 PR 에 `## 3바퀴 투표 · <탭>` 댓글로 표와 「포기한 것」 절을 답니다. 판단 대상은 각 PR 의 지금 head 입니다.

### 8. 갈린 건만 반박 1회

투표를 모아(아래 「투표 집계와 결정」) 갈린 파일만 「3바퀴 반박」 으로 보냅니다. 새 근거가 아니면 유지로 세지 않습니다. 그래도 갈리면 진행 세션이 정합니다. 결과물 범위가 「추천표까지」 면 여기서 「추천표까지」 절로 갑니다.

### 9. 도출안 브랜치

가장 많은 파일이 뽑힌 줄기를 고릅니다(같으면 측정 합계가 짧은 쪽, 측정이 없으면 변이에서 「샘」 이 적은 쪽). `compete.sh merged <이름> --from <ai>` 로 브랜치·worktree 를 만들고, 「도출안 만들기」(맨 앞 「작업 대상」 절로 작업 대상을 도출안 worktree 로 바꿈)를 `send --to <ai>` 로 보냅니다. 그 줄기가 채택표대로 파일을 모아 push 하고 `[도출안·<AI>]` PR 을 엽니다.

### 10. 재측정·변이 재확인

`compete.sh measure <이름> --targets base,merged --label merged` 와, 4단계의 변이를 `--target merged` 로 다시 돌립니다. 도출안에서 「샘」 이 나오면 그 파일을 고른 줄기에 고치게 하고 다시 확인합니다.

### 11. PR 본문 정리

`pr-body.md` 「도출안 PR 본문」 절들을 채워 도출안 PR 본문 끝에 붙입니다(`GH_HOST=<호스트> gh pr view <번호> --repo <저장소> --json body -q .body` 로 받아 덧붙인 뒤 `gh pr edit <번호> --body-file <파일>`). 댓글이 아니라 본문입니다.

마치면 사용자에게 도출안 PR 주소, 측정·변이 요약, 남은 것을 보이고, `compete.sh close <이름>` 으로 쓴 탭을 닫습니다. 닫지 못한 탭과 남은 worktree·브랜치는 그 출력 그대로 보입니다. 기존 PR 과 브랜치는 그대로 둡니다.

## 투표 집계와 결정

- 파일마다 고른 안을 세고, 만장일치·다수·갈림으로 나눕니다. 근거 칸이 측정·변이·코드 위치가 아닌 표는 그 파일에서 세지 않고 그 줄기에 근거를 다시 묻습니다.
- 「다른 파일과 묶어야 하는가」 칸이 「묶임」 이면 그 묶음을 한 단위로 정합니다. 묶인 파일이 다른 안으로 갈리면 반박 1회에 그 사실을 넣습니다.
- 반박 뒤에도 갈린 파일은 진행 세션이 근거로 정하고, 결정과 근거를 PR 본문 「투표와 결정」 표에 적습니다.
- 고른 안의 AI 계열이 진행 세션과 같으면 「(진행 AI 와 같은 계열: <계열>)」 을 붙입니다. 같은 계열이어도 고르는 것을 막지 않습니다. 계열은 claude → claude, codex → codex, agy → 모델 값이 `claude-` 로 시작하면 claude·다른 값이면 gemini·비어 있으면 「불명」 입니다(모델은 `compete.sh status` 의 모델 칸). 진행 세션의 계열은 Claude Code 면 claude, Codex 면 codex 입니다.
- 시간 차가 측정표 기준 10~20% 안쪽이면 흔들림으로 보고, 지운 것이 적고 변이가 안전한 쪽을 고릅니다.

## 추천표까지

결과물 범위가 「추천표까지」 면 9~11단계를 하지 않습니다. 8단계 뒤 `pr-body.md` 「추천표」 틀로 `<상태 폴더>/recommendation.md` 를 쓰고(파일별 추천과 도출안 PR 본문과 같은 절들) 사용자에게 보입니다. 모으기는 사용자가 정합니다.

## 겪은 함정 (2026-12-14 test-diet)

- 같은 gh 로그인이라 PR·댓글 작성자가 구분되지 않습니다. 제목 접두어 `[<AI>]`·`[도출안·<AI>]` 와 본문 첫 줄 「작성: <탭> (<AI>)」 로 구분합니다. 진행 세션 댓글도 첫 줄 「작성: 진행 세션 (<AI>)」 을 씁니다.
- 셸의 기본 gh 호스트가 다르면 조회가 엉뚱한 서버로 갑니다. gh 는 늘 `GH_HOST=<원격 호스트>` 와 `--repo <owner/repo>` 로 부릅니다(`compete.sh status` 출력과 상태 폴더 `meta` 의 host·repo).
- 가장 빠른 안이 가장 좋은 안은 아니었습니다. 시간만 보고 고르면 지운 테스트가 잡던 결함을 놓칩니다. 변이가 그것을 드러냈습니다.
- 기준 브랜치가 기본 체크아웃에 꺼져 있어 기준 worktree 는 detach 로 만들어야 했습니다. `measure`·`mutate` 는 커밋마다 임시 detached worktree 를 만들고 지웁니다.
