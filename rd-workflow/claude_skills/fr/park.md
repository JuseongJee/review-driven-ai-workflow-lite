## /fr park

활성 항목을 `parked` 상태로 변경하고 `FUTURE_REQUESTS_PARKED.md`로 이동합니다. 모델이 하는 일은 4단계(재평가 조건 받기)뿐입니다.

### 호출 형식

`/fr park <short-title>`

### 절차

1. 옮길 수 있는지 먼저 봅니다. short-title 인자가 없으면 스크립트가 사용법을 냅니다.

   ```bash
   bash rd-workflow/scripts/fr_cmd.sh park --check <short-title>
   ```

2. `이미 parked 상태입니다` 나 `'{short-title}' 항목을 찾을 수 없습니다` 가 나오면 그대로 보이고 끝냅니다.
3. `활성 상태의 항목만 park할 수 있습니다 (현재: {status})` 가 나오면 그대로 보이고 끝냅니다. 옮길 수 있는 상태는 `idea`·`validated`·`ready-for-request` 입니다.
4. `park 가능: …` 이 나오면 재평가 조건을 묻습니다: "재평가 조건을 입력해주세요 (언제 다시 검토할지)". 선택 질문 도구(Claude Code 의 AskUserQuestion)가 있으면 그 자유 입력 칸으로 받고, 없으면 대화 글로 묻고 답을 기다립니다. 조건이 이미 정해져 있으면(예: `fr-groom` 이 넘긴 조건) 묻지 않습니다.
5. 받은 조건으로 실행합니다.

   ```bash
   bash rd-workflow/scripts/fr_cmd.sh park <short-title> --revisit "<재평가 조건>"
   ```

6. 스크립트가 순서대로 합니다: `FUTURE_REQUESTS_PARKED.md` 인덱스 끝에 행 추가(`| {날짜} | {short-title} | {요약} | {재평가 조건} | [상세](...) |` — 칸은 머리행 이름으로 채웁니다) → `FUTURE_REQUESTS.md` 인덱스에서 그 행 삭제 → 상세 파일의 `status` 를 `parked` 로, `revisit when` 을 재평가 조건으로 변경.
7. 출력 `park 완료: **{short-title}** → parked (재평가: {조건})` 을 그대로 보입니다. 종료 코드가 0 이 아니면 stderr 안내를 그대로 보이고 멈춥니다.

### 규칙

- 상세 파일이 없으면 스크립트가 경고를 내되 인덱스 이동은 수행합니다.
- 되살릴 때는 `/fr status <short-title> validated` 를 씁니다.
