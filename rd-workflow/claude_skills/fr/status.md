## /fr status

항목의 status를 변경합니다. 위치 판별, 인덱스 행 변경·삭제·복원, 상세 파일 status, raw capture 이동, 선점 해제는 `fr_cmd.sh status` 가 합니다.

### 호출 형식

`/fr status <short-title> <new-status>` — `awaiting-merge` 는 `--note "<PR 주소 또는 사유>"` 가 필요합니다.

### 절차

1. 프로젝트 루트에서 실행하고 출력을 그대로 보입니다. 인자가 부족하면 스크립트가 사용법을 냅니다.

   ```bash
   bash rd-workflow/scripts/fr_cmd.sh status <short-title> <new-status>
   bash rd-workflow/scripts/fr_cmd.sh status <short-title> awaiting-merge --note "<PR 주소 또는 사유>"
   ```

2. 종료 코드가 0 이 아니면 stderr 안내를 그대로 보이고 멈춥니다. 인덱스나 상세 파일을 손으로 고쳐 이어 가지 않습니다.
3. `dropped` 로 바꿨으면 상세 파일에 아래 「규칙」 의 세 가지를 적습니다(스크립트가 `남은 일: …` 줄로 알립니다).
4. 출력에 `raw capture 이동 실패` 나 `선점 해제가 끝나지 않았습니다` 가 있으면 그 줄의 재실행 명령을 함께 보입니다. 상태 변경은 유지됩니다.

### 스크립트가 하는 전이

찾는 순서는 활성 인덱스 → `FUTURE_REQUESTS_PARKED.md` → 상세 파일(`items/*.md`)이고, 모두 없으면 `'{short-title}' 항목을 찾을 수 없습니다` 를 냅니다.

| 지금 위치 | 새 status | 하는 일 |
|---|---|---|
| 활성 인덱스에 행 있음 | `idea`·`validated`·`ready-for-request`·`blocked`·`awaiting-merge` | 인덱스의 상태 칸 변경(행 유지) + 상세 status |
| 활성 인덱스에 행 있음 | `done`·`dropped` | 인덱스 행 삭제 + 상세 status + `fr` stage raw capture 를 `raw-captures/archive/` 로 이동 |
| PARKED 인덱스에 행 있음 | 활성 | 활성 인덱스에 행 복원 + PARKED 행 삭제 + 상세 status |
| PARKED 인덱스에 행 있음 | `done`·`dropped` | PARKED 행 삭제 + 상세 status + raw capture 이동 |
| 상세 파일만 있음(done·dropped) | 활성 | 활성 인덱스에 행 복원 + 상세 status |
| 상세 파일만 있음 | `done` ↔ `dropped` | 상세 status 만 변경(인덱스에 넣지 않음) |

- **복원**은 `fr/add.md` 6단계와 같은 함수로 합니다: 상세·PARKED 를 바꾸기 전에 6-b 머리행 검사를 하고(실패하면 rc 3, 아무것도 바꾸지 않음), 6-a 이관 뒤 행을 씁니다. 날짜·제목·요약·종류·GitHub 는 상세 파일에서 읽고 우선순위는 `-`, `관계` 는 상세의 `depends-on`·`series` 에서 옮깁니다. 요약 앞머리(6-c)는 관계에서 새로 만들어 인덱스 요약 칸에만 붙이고 상세의 `- summary:` 는 바꾸지 않습니다. 상세에 `kind` 가 없으면 `-` 로 넣고 경고합니다.
- **거부**: 허용 값(`idea`·`validated`·`ready-for-request`·`blocked`·`awaiting-merge`·`done`·`dropped`) 밖이면 `허용되지 않는 상태입니다: {value}`. `handed-off` 지정은 "handed-off 는 `/fr push` 로만 만들어집니다". `parked` 지정은 `/fr park` 안내(재평가 조건 입력 필요). 지금 `handed-off` 인 항목은 복원·전환 모두 하지 않고 "handed-off 는 팀 Issue 로 넘긴 항목입니다. 다시 맡으려면 그 Issue 를 `/fr take` 로 집으십시오: <상세의 github-issue>" 를 냅니다. 현재와 같은 상태면 `이미 {status} 상태입니다`.
- **`awaiting-merge`**: 상세의 `- awaiting-merge:` 줄에 `--note` 값을 적습니다. `--note` 가 없거나 여러 줄이면 아무것도 바꾸지 않고 rc 2 입니다. 이미 `awaiting-merge` 면 그 값만 바꿉니다. 다른 상태에 `--note` 를 주면 rc 2 입니다. `awaiting-merge` 에서 `done` 으로 바꿀 때 연결된 Issue 가 있으면 닫는 명령을 `남은 일:` 줄로 냅니다.
- **`dropped`**: 선점한 Issue 를 풉니다(`issue_queue.sh release-fr <fr-stem>`, 장부에 행이 없으면 아무 일도 없음). 실패해도 상태 변경은 유지하고 재실행 명령을 냅니다 — rc 7(원격 실패, 장부 유지)·rc 10(원격 해제 성공, 장부 정리 실패)은 stderr 의 장부 행 잔존 여부를 그대로 알립니다(행이 남으면 `rd task list` 가 끊긴 선점 `FR dropped` 로 계속 보입니다). rc 9(행 찾기 잠금 실패, 무변경)는 같은 명령을 다시 실행합니다.
- **완료 메시지**: `status 변경: **{short-title}** {old-status} → {new-status}`. 행을 지운 전이에는 `raw capture 이동: {N}건` 이 붙습니다.

### 규칙

- `handed-off` 는 종료 상태입니다(`done`·`dropped` 와 같이 인덱스에 행이 없습니다). 상세에서 바꾸지 않고 `/fr push` 로만 만듭니다.
- 상세 파일의 `- status:` 줄에는 허용값 하나만 씁니다. 사유·경위는 바로 아래 `- status note:` 줄이나 본문에 씁니다. FR 도구(`fr_cmd.sh`, `fr_relations.sh`, `rd task fr-done`, `self_test.sh` related-files 검사, `check_fr_index_detail_consistency.sh`, 아카이브 커밋 게이트, `resume_candidates.sh`)는 모두 `rd-workflow/scripts/_fr_status.sh` 의 규칙으로 읽습니다: 값이 있는 첫 `- status:` 줄의 첫 토큰, 없으면 옛 키 `- 상태:` 로 보충합니다. 첫 토큰 뒤의 글자는 판정에 쓰이지 않으므로, 사유를 그 줄에 덧붙이면 사람이 읽는 값과 도구가 판정한 값이 달라 보입니다. 그래서 허용값 하나만 씁니다. `done (…)` 처럼 덧붙인 줄은 `fr_cmd.sh status` 와 `rd task fr-done` 이 `- status: <값>` 과 `- status note: <설명>` 으로 정리합니다.
- `dropped` 로 바꿀 때는 상세에 세 가지를 남깁니다: (1) 어느 항목이 왜 해결됐거나 무의미해졌는지 (2) 폐기된 실측치·지표 (3) 되살릴 조건.
- `blocked` 은 무인 드레인(ralph)이 중단조건에 걸린 FR 을 set-aside 한 상태입니다. 활성 인덱스에 잔류하되 auto-pick·`/fr pri`·`/fr push` 대상에서 제외되고 `/fr list` 기본 목록 행에서도 제외되어 표 아래 set-aside 요약(건수)으로만 표기됩니다. 활성 ↔ blocked 전이는 인덱스 상태 칸 + 상세 status 변경(인덱스 행 유지)이고, blocked → done/dropped 는 다른 활성 항목과 같습니다. blocked 를 재시도하려면 `/fr status <slug> validated` 로 되돌립니다.
- `awaiting-merge` 는 구현을 마치고 PR 머지를 기다리는 FR 입니다. 활성 인덱스에 남지만 `/fr do`(대화형·무인, `--slugs` 지정 포함)·autopilot·`/fr pri`·`/fr push` 대상이 아니고, `/fr list` 는 「머지 대기」 구역에 기다리는 PR 과 함께 보입니다. 이 FR 을 `depends-on` 으로 둔 FR 은 선행이 끝나지 않은 것으로 판정됩니다.
  - 언제: 작업 기록을 발행하고 마감하는데 코드를 담은 PR 이 아직 머지되지 않았을 때입니다. 팀 저장소에 PR 을 열어 두었거나, 올리지 않고 로컬에만 둔 경우(사유를 적음)입니다. 코드와 작업 기록이 한 PR 로 함께 머지되면(`archive_publish: pr`) 쓰지 않고 `done` 으로 닫습니다.
  - `--note`: PR 이 여럿이면 주소를 쉼표로 이어 적습니다. PR 이 없으면 `로컬에만 둠 — <사유>` 처럼 적습니다.
  - 다음 상태: 기다리던 PR 이 모두 머지된 것을 확인하면 `done`, PR 이 닫히거나 수정 요청처럼 더 할 일이 생기면 `validated` 입니다. 자동으로 옮기지 않습니다. `gh pr view <PR 주소> --json state` 로 확인합니다.
  - 마감의 `rd task fr-done` 은 이 상태를 `done` 으로 바꾸지 않습니다. 연결된 GitHub Issue 도 발행 때 닫지 않습니다.
