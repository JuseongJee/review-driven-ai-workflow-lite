---
name: goal-loop
description: >
  Goal loop — lock completion criteria (verification command + expected result) with the user once, then repeat
  FR discovery → groom → interactive /fr do on a dedicated loop branch until the criteria pass, a stop condition
  fires, or an irreversible choice needs the user. Results are merged and pushed only to the loop branch
  (goal/<name>); the default branch is never touched. Use when the user says "목표 루프", "/goal-loop <주제>",
  or "목표 루프 이어서: <이름>". Requires an explicit user request — never start it on the model's own initiative.
user-invocable: true
---

# 목표 루프

주제 하나를 목표로 받아, 완료 기준을 채울 때까지 FR 발굴 → groom → `/fr do` 를 되풀이합니다. 새 실행 엔진이 아니라 기존 FR 흐름(`/fr add`·`/fr groom`·`/fr do` 대화형)을 되풀이하는 상위 절차입니다. 설계 정본은 `rd-workflow-workspace/specs/base/2026-12-13-2355-goal-loop-spec.md` 입니다.

- 사람과 하는 문답은 시작의 완료 기준 문답뿐입니다. 그 뒤 설계·groom 질문은 권장안으로 정하고 `rd goal note` 로 남깁니다.
- 결과는 루프 브랜치 `goal/<이름>` 에만 병합·push 합니다. 저장소 기본 브랜치는 바꾸지 않고, 루프 브랜치에 기본 브랜치를 병합하거나 rebase 하지 않습니다. 기본 브랜치 반영은 루프가 끝난 뒤 사람이 따로 정합니다.
- 루프는 스스로 「다 됐다」 고 판단하지 않습니다. 완료는 잠근 기준 명령이 모두 통과하고 독립 판정자가 확인했을 때만 선언합니다.

## 세션 둘

| 세션 | 위치 | 하는 일 |
| --- | --- | --- |
| 시작 세션 | 기본 체크아웃 | 완료 기준 문답, `rd goal start`, 루프 탭 기동 |
| 루프 탭 | 루프 체크아웃(`<worktree_root>/goal-<이름>`) | 바퀴 반복. 그 루프의 `/fr do` 호출 세션 |

루프 체크아웃 안에서는 루프 브랜치가 기준 브랜치 구실을 합니다. `rd-workflow/claude_skills/fr/do.md` 가 「기본 체크아웃」·「기본 브랜치」 라고 부르는 것은 루프 탭에서 루프 체크아웃·루프 브랜치입니다. 루프 탭은 모든 명령을 루프 체크아웃 루트에서 실행합니다.

어느 절차로 갈지는 지금 세션의 위치로 정합니다.

- `bash rd-workflow/scripts/rd goal status` 가 루프 하나의 상태를 내면(루프 체크아웃) 「이어 가기」 로 갑니다.
- 기본 체크아웃이고 사용자가 새 주제를 줬으면 「시작」 으로 갑니다.
- 기본 체크아웃에서 「목표 루프 이어서: <이름>」 을 받았으면 `rd goal status <이름>` 의 체크아웃 경로를 보이고 `rd goal launch <이름>` 으로 루프 탭을 띄웁니다. 이 세션에서 바퀴를 돌리지 않습니다.

## 명령

모두 `bash rd-workflow/scripts/rd goal <명령>` 입니다. 루프 체크아웃 밖에서는 `--name <이름>` 을 붙입니다.

| 명령 | 하는 일 | 종료 코드 |
| --- | --- | --- |
| `start <이름> --criteria <파일> [--topic "<주제>"] [--setup "<명령>"] [--max-rounds n] [--max-minutes 분] [--fr-retries n]` | 루프 브랜치·루프 체크아웃·루프 기록을 만들고 원격에 루프 브랜치를 올림 | 0 / 1 거부(아무것도 만들지 않음) |
| `launch <이름>` | 터미널 herdr 에서 루프 탭을 띄움. 마지막 줄 `LAUNCH ok|none|failed …` | 0 / 1 |
| `status [<이름>] [--stop-check]` | 단계·바퀴·경과·마지막 검사·진행 중 줄기·FR 표. `--stop-check` 는 시간 상한이면 3 | 0 / 3 |
| `check [--ref <커밋>] [--record <라벨>]` | 잠근 기준 명령을 깨끗한 체크아웃에서 돌림 | 0 모두 통과 / 1 실패 있음 / 3 기준 파일이 바뀜 |
| `gate <slug>` | 발행 허가 전 독립 검증. `GATE-OK <slug> <커밋>` 또는 `GATE-FAIL <slug>` | 0 / 1 / 2 판정 불가 |
| `round begin` · `round end [--no-runnable]` | 바퀴 시작·끝과 멈춤 판정, 한 줄 보고 | 0 계속 / 10 판정으로 / 3 멈춤 |
| `judge` | 목표 완료 판정(작업 도구와 다른 도구) | 0 완료 / 1 미완료 / 2 답을 읽지 못함 / 3 판정자 없음 |
| `fr <slug> blocked|failed|closed [<상세>]` · `fr <slug> failures` | FR 사건 기록, 실패 횟수 | 0 |
| `note "<결정 한 줄>"` | 루프가 사람 대신 정한 결정 기록 | 0 |
| `finish [--reason <사유>]` | 정리 보고를 쓰고 루프 브랜치의 남은 커밋을 올림 | 0 |

루프 기록은 `<공유 git 디렉터리>/rd-workflow/goal-loop/<이름>/` 에 있고 어느 브랜치에도 들어가지 않습니다(`state`, `criteria.tsv`, `checks.tsv`, `rounds.tsv`, `frs.tsv`, `decisions.md`, `logs/`, `judge/`, `report.md`).

## 시작 (시작 세션)

1. 조건을 봅니다. 하나라도 아니면 사유를 보이고 끝냅니다.
   - 터미널 herdr 의 Claude Code 세션입니다(`HERDR_ENV` 가 있고 `herdr` 명령이 있음). 루프 탭은 `/fr do` 대화형으로 줄기를 띄웁니다.
   - 기본 체크아웃이고 현재 브랜치가 저장소 기본 브랜치입니다.
   - `publish_approval` 이 `caller` 이고, `archive_publish` 가 `pr` 이 아니고, `workflow.json` 에 `team_publish` 가 없습니다(`rd goal start` 도 같은 조건으로 거부합니다).
2. 완료 기준 문답을 합니다. `grill-me` skill 이 있으면 그것으로, 없으면 `brainstorming` skill 로 사용자와 문답합니다. 끝나면 아래가 정해져 있어야 합니다.
   - 루프 이름(영문 소문자·숫자·하이픈)과 주제 한 줄.
   - 완료 기준 표. 기준마다 검증 명령과 기대 결과가 있어야 합니다. 사람이 눈으로 봐야 하는 기준은 명령으로 바꾸거나 기준에서 뺍니다.
   - 깨지면 안 되는 보호 검사(예: 기존 테스트 명령). 완료 판정에는 세지 않고, 통과하던 것이 깨지면 FR 을 병합하지 않습니다.
   - 상한 세 값: 바퀴 수(기본 5), 시간(기본 480분), FR 재시도(기본 2회).
3. 완료 기준 파일을 씁니다. `mktemp` 로 만든 임시 파일에 탭으로 나눈 한 줄을 기준 하나로 적습니다. 칸에 탭·줄바꿈을 쓰지 않습니다.

   | 칸 | 값 |
   | --- | --- |
   | id | `C1`, `C2` … |
   | kind | `goal`(완료 기준) 또는 `guard`(보호 검사) |
   | expect | `exit:0` 처럼 기대 종료 코드, 또는 `grep:<확장 정규식>`(종료 코드 0 이고 출력이 정규식에 맞음) |
   | timeout | 초 |
   | command | 체크아웃 루트에서 `bash -c` 로 도는 한 줄 명령. 깨끗한 체크아웃에서 혼자 돌아야 합니다. 의존물 설치가 필요하면 `--setup` 명령에 둡니다 |
   | description | 한 줄 설명 |

4. 잠금 확인을 선택 창으로 받습니다. 완료 기준 표, 상한 세 값, 그리고 「루프 브랜치 `goal/<이름>` 을 원격에 만들고, 완료한 FR 을 그 브랜치와 발행 태그로만 올립니다. 기본 브랜치는 바꾸지 않습니다」 를 보입니다. 이것이 루프에서 사람과 하는 마지막 문답입니다. 기준은 시작한 뒤 루프가 바꿀 수 없습니다.
5. 시작합니다.

   ```bash
   bash rd-workflow/scripts/rd goal start <이름> --criteria <파일> --topic "<주제>" [--setup "<명령>"] [--max-rounds n] [--max-minutes 분] [--fr-retries n]
   bash rd-workflow/scripts/rd goal check --name <이름> --record round:0
   bash rd-workflow/scripts/rd goal launch <이름>
   ```

   - `check --record round:0` 의 표(시작 시점에 이미 통과하는 기준과 아닌 기준)를 사용자에게 보입니다. 종료 코드 1 은 정상입니다(아직 채우지 못한 기준이 있음).
   - `launch` 의 마지막 줄이 `LAUNCH ok` 면 루프 탭이 떴습니다. `LAUNCH none`·`LAUNCH failed` 면 출력의 「루프 탭을 여는 명령」 과 「입력할 말」 을 사용자에게 그대로 보입니다.
6. 「루프 탭 `goal-<이름>` 에서 진행합니다」 와 루프 체크아웃 경로, 루프 기록 경로를 보이고 끝냅니다. 시작 세션은 바퀴를 돌리지 않습니다.

## 바퀴 (루프 탭)

`phase` 가 `complete`·`stopped` 가 될 때까지 아래를 되풀이합니다. 단계마다 정한 것(무엇을 FR 로 묶었는지, 어느 권장안을 골랐는지, 등록하지 않은 후보)은 `rd goal note` 로 남깁니다.

1. `rd goal round begin`. 종료 코드 3 이면 「마무리」 로, 10 이면 6단계의 판정으로 갑니다.
2. **발굴**: `rd goal status` 의 마지막 검사에서 통과하지 못한 기준마다, 그 기준에 기여하는 FR 을 backlog 에서 고르거나 새로 정합니다.
   - 기준에 기여하지 않는 FR 은 만들지 않습니다.
   - 새 FR 은 `/fr add` 로컬 절차(`rd-workflow/claude_skills/fr/add.md`)로 등록하고, `related context` 에 「목표 루프 <이름> — 기여 기준: C1, C3」 을 적습니다. 등록 커밋은 루프 브랜치에 들어갑니다.
   - 첫 바퀴는 직접 실행해 확인할 수 있는 가장 작은 결과 하나를 먼저 고릅니다. 같은 기준에 기여하는 작은 변경과 사소한 후속 수정은 FR 하나로 묶습니다.
3. **groom**: 이번 바퀴의 `idea` FR 을 `/fr groom <slug들>` 일괄 절차로 판정합니다(권장안 자동 반영, 사용자 판단이 필요한 행도 권장안으로 정함). 결과는 `do.md` 1절 4단계의 방법(경로를 한정한 `git add` 와 `git commit`)으로 커밋합니다.
4. **실행**: `/fr do <slug들>` 대화형 절차(`do.md` 1~3절)를 수행합니다. 다른 점은 아래뿐입니다.
   - 「idea FR 확인」(1절 4단계)과 「설계 문답 확인」(1절 6단계)을 묻지 않습니다. 설계 문답은 「그냥 진행」 입니다.
   - 새 줄기를 띄우기 전마다 `rd goal status --stop-check` 를 봅니다. 종료 코드 3 이면 새 줄기를 띄우지 않고 발행 요청을 더 허가하지 않습니다.
   - `handoff.py --launch` 는 루프 체크아웃에서 부르면 promote 에 `--target-branch <루프 브랜치>` 를 붙이고 인계에 루프 줄을 넣습니다. 따로 할 일은 없습니다.
   - 감시: `rd watch register --launcher` 는 루프 체크아웃에서 종료 코드 3 을 냅니다(연결된 worktree 세션). `do.md` 2절 4단계의 옛 방식(백그라운드 감시 도구로 `fr_do/watch.sh`)으로 겁니다.
   - **발행 요청**(`QUEUE … 요청됨`)은 큐의 가장 앞 요청 하나만 처리합니다.
     1. 그 slug 로 `grant_check.sh <slug>` 를 부릅니다. `HOLD` 면 `do.md` 「HOLD 처리」 를 따릅니다.
     2. `GRANT-OK` 면 `rd goal gate <slug>` 를 돌립니다.
     3. `GATE-OK <slug> <커밋>` 이면 `rd publish next --expect <slug> --head <커밋>` 으로 허가합니다. 「허가하지 않습니다」 가 나오면 가장 앞 요청이 바뀐 것이므로 바뀐 요청으로 1부터 다시 합니다.
     4. `GATE-FAIL` 이면 `rd publish cancel <slug>` 로 그 요청을 거둔 뒤, `herdr agent prompt <에이전트 이름>` 으로 줄기에 회귀한 기준과 로그 경로를 보내 「고친 뒤 다시 요청」 하게 합니다. 거두기 전에는 다른 요청을 허가하지 않습니다.
     5. `gate` 가 종료 코드 2 면 허가하지 않고 사유를 탭에 보입니다. 요청 뒤 브랜치가 움직인 경우는 줄기의 다음 요청에서 다시 처리합니다. 시험 병합을 만들 수 없는 경우는 `rd goal fr <slug> failed "<사유>"` 로 남깁니다.
   - **실패 한도**: `rd goal fr <slug> failures` 가 `fr-retries`(`rd goal status` 의 「FR 재시도 한도」)를 넘으면 그 FR 을 `/fr status <slug> blocked` 로 두고 `rd goal fr <slug> blocked` 를 적습니다. 줄기에는 요청을 거두게 하고 worktree 는 남깁니다. 다른 FR 은 계속합니다. 마감 보고 없이 끝난 줄기(`STREAM <s> gone`)는 `rd goal fr <slug> failed` 를 적고 한도 안이면 같은 promote 명령으로 한 번 다시 띄웁니다.
   - **마감의 FR 후보**(3절 4단계): `fr_do_auto_register` 설정과 무관하게 그 단계의 기준·상한을 적용하되, 통과하지 못한 기준에 기여하는 후보만 `idea` 로 등록합니다(`related context` 에 기여 기준). 나머지는 `rd goal note "등록하지 않은 후보: …"` 로 남깁니다.
   - 3절 9단계의 회차 끝 push 는 하지 않습니다. 루프 브랜치는 FR 발행 때마다 올라가고, 남은 커밋은 `rd goal finish` 가 올립니다.
   - 발행 성공과 줄기 착수는 스크립트가 루프 기록에 남깁니다(`promoted`·`merged`). 따로 적지 않습니다.
5. 띄울 수 있는 FR 이 없고 진행 중 줄기도 없으면 `rd goal round end` 를 부릅니다. 이번 바퀴에 띄울 수 있는 FR 이 하나도 없었으면 `--no-runnable` 을 붙입니다.
   - 출력의 마지막 줄(「목표 루프 <이름> — 바퀴 N: 기준 T개 중 M개 충족, 이번 바퀴 FR K개 완료 → …」)을 탭에 그대로 보입니다. 푸시 알림 도구(Claude Code 의 PushNotification)가 있으면 같은 줄을 보냅니다.
6. 종료 코드로 갑니다.
   - 0(계속): 1단계로.
   - 10(판정): `rd goal judge` 를 부릅니다. 0 이면 「마무리」, 1 이면 1단계로(판정자가 미충족으로 본 기준은 `rd goal status` 와 판정 답 파일에 있습니다), 2 면 한 번 다시 부르고 또 2 면 멈춰 사유를 보입니다, 3 이면 「마무리」.
   - 3(멈춤): 「마무리」 로.

## 마무리와 질문

- `phase` 가 `complete`·`stopped` 면 `rd goal finish` 를 부르고, 정리 보고 경로와 요약(결과, 남은 기준, 루프 브랜치와 원격 상태)을 보입니다. 푸시 알림 도구가 있으면 결과 한 줄을 보냅니다.
- 루프 브랜치·루프 체크아웃·루프 기록은 지우지 않습니다. 기본 브랜치에 병합하지 않습니다.
- 되돌리기 어려운 선택(원격 강제 push, 데이터 삭제, 루프 범위를 넘는 변경)이 필요해지면 멈추고 루프 탭의 선택 창으로 묻습니다. 그 밖의 질문은 권장안으로 정합니다.
- 줄기가 사용자에게 직접 묻는 질문(「사용자 직접 답변」 표시)은 종전대로 줄기 탭에서 답합니다. 루프 탭은 대신 답하지 않습니다.

## 이어 가기

루프 탭이 끝났거나 압축 뒤 맥락을 잃었으면, 루프 체크아웃의 세션에서 「목표 루프 이어서: <이름>」 으로 다시 들어옵니다. `rd goal status` 를 읽고 `단계` 로 다음 행동을 정합니다.

| 단계 | 다음 행동 |
| --- | --- |
| `started`·`between` | 바퀴 1단계부터 |
| `round` | 「진행 중 줄기」 가 있으면 감시를 다시 걸고 4단계의 이벤트 처리로 갑니다(`do.md` 의 `log.md`·`active.tsv` 로 회차를 되살림). 없으면 남은 FR 이 있는지 보고 4단계나 5단계로 갑니다 |
| `judge` | `rd goal judge` |
| `complete`·`stopped` | 정리 보고(`report.md`)가 없으면 `rd goal finish` |

- 「마지막 검사」 의 커밋이 루프 브랜치 끝(`git rev-parse --short HEAD`)과 다르면 `rd goal check --record resume` 을 먼저 돌립니다.
- 시작 커밋·완료 기준·바퀴 수·정체 횟수·FR 실패 횟수는 루프 기록에 있어 그대로 이어집니다.

## 하지 않는 것

- 완료 기준 파일(`criteria.tsv`)을 고치지 않습니다. 검사 명령은 파일이 바뀌면 돌지 않습니다(종료 코드 3). 기준을 바꿔야 하면 멈추고 사용자에게 묻습니다.
- `rd goal gate` 를 통과하지 않은 요청을 허가하지 않습니다. `rd publish next` 를 `--expect` 없이 부르지 않습니다.
- 저장소 기본 브랜치에 커밋·병합·push 하지 않습니다. 루프 브랜치에 기본 브랜치를 병합하거나 rebase 하지 않습니다.
- 무인(`--headless`) `/fr do` 를 쓰지 않습니다. 첫 버전은 터미널 herdr 대화형만 지원합니다.
- `publish_approval` 이 `user`·`auto` 인 저장소, `archive_publish: pr` 저장소, 팀 저장소 반영(`team_publish`)이 있는 overlay 에서는 시작하지 않습니다.
