# /fr 의 GitHub 공통 (take · push · pull)

`/fr take`·`/fr push`·정본 `/fr pull` 을 수행하기 전에 읽습니다. `SKILL.md` 의 라우팅이 이 문서를 먼저 읽게 합니다. `add`·`list`·`status`·`park`·`archive`·`pri` 는 GitHub 를 부르지 않으므로 이 문서를 읽지 않습니다.

## 백엔드 결정

`take`·`push`·정본 `pull`(결함 보고 흡수)은 GitHub 를 부릅니다. 아래 전제조건을 검증합니다. `add` 는 `fr_github` 값과 상관없이 GitHub 를 부르지 않습니다. `fr_github` 는 `/fr list` 의 GitHub 칸 표시에만 남습니다.

1. 인자의 `--github`·`--local` 플래그는 쓰지 않습니다. 발견하면 인자에서 제거하고 무시합니다.
2. 대상 저장소는 `bash rd-workflow/scripts/issue_queue.sh repos` 가 정합니다. 설정 키는 `rd-workflow/config/workflow.json` 의 세 가지입니다.
   - `issue_queue_repos`: Issue 를 가져올 저장소 배열 (`owner/repo`, `host/owner/repo`). 호스트 없는 값은 셸의 `GH_HOST` 와 상관없이 github.com 입니다. 없으면 overlay 의 submodule URL 전부, submodule 이 없으면 `origin` 입니다.
   - `issue_queue_labels`: 이 중 하나라도 붙은 Issue 만 고르기 화면에 보입니다. 없으면 라벨로 거르지 않습니다.
   - `issue_claim_label`: 선점할 때 assignee 와 함께 붙이는 라벨입니다. 이 라벨이 붙은 Issue 는 고르기 화면에서 빠집니다.
3. 선점 표시는 항상 GitHub assignee 입니다. 라벨은 팀 규약이 있을 때만 함께 붙습니다.
4. 전제조건을 검증합니다:
   - `gh` CLI 설치 여부 — 미설치: "gh CLI가 설치되어 있지 않습니다" 출력 후 종료
   - `gh auth status` 통과 여부 — 미인증: "gh auth login으로 인증이 필요합니다" 출력 후 종료
   - 대상 저장소 결정 — `/fr push` 에 `--repo` 가 있으면 그 값을 대상으로 쓰고 이 검사를 건너뜁니다. 그 밖에는 `issue_queue.sh repos` 가 rc 3 이면 "Issue 를 가져올 저장소를 정하지 못했습니다 — `issue_queue_repos` 를 설정하십시오" 출력 후 종료
5. 검증 실패 시 로컬 fallback 없이 종료합니다.
6. **예외 — 결함 보고 전달 경로**: `workflow-defect-reporting.md` 규약에 따른 결함 보고 발행은 전제조건 실패 시 **종료하지 않습니다.** 보고 파일을 그대로 두고 미전달로 표시한 뒤, 사유·미전달 목록·재시도 명령을 안내합니다. 여기서 종료하면 보고서가 다시 조용히 쌓여 규약이 해결하려는 문제로 되돌아갑니다. 이 예외는 결함 보고 경로에만 적용되며 `take`·`push` 는 위 5번 그대로입니다.
7. `take`·`push`·정본 `pull` 은 설정과 무관하게 항상 전제조건 검증을 실행합니다.

---

## GitHub 공통 사항

### Label 체계

rd 가 만들거나 읽는 라벨은 생산자 라벨 둘뿐입니다. Issue 상태 라벨(`fr:*`)은 만들지도 읽지도 않습니다.

- `rd-handoff`: `/fr push` 가 넘긴 Issue (`issue_queue.sh produce --label rd-handoff`)
- `defect-report`: 결함 보고 전달 (`defect_reports.sh`)
- 선점 표시는 assignee 이고, `issue_claim_label` 은 팀 규약이 있을 때만 붙입니다.
- priority 는 사용하지 않습니다 (pri 는 로컬 전용).

### 에러 처리

| 상황 | 메시지 | 동작 |
|------|--------|------|
| gh 미설치 | "gh CLI가 설치되어 있지 않습니다" | 종료 |
| gh 미인증 | "gh auth login으로 인증이 필요합니다" | 종료 |
| 대상 저장소 미결정 | "Issue 를 가져올 저장소를 정하지 못했습니다" | 종료 |
| Issue 생성·조회 실패 | `issue_queue.sh` 의 종료 코드와 stderr | push: 건너뜀+경고, take: 종료 코드별 안내 (`take.md`) |

### 데이터 분리

- 로컬과 GitHub 는 독립 저장소입니다. 연결은 인덱스의 GitHub 컬럼과 상세 파일의 `github-issue` 필드 양쪽에서 추적합니다.
- 기존 `github-issue` 필드는 설정을 바꿔도 유지합니다 (삭제 안 함).
- 선점 장부는 `$(git rev-parse --git-common-dir)/rd-issue-claims.tsv` 이고 저장소에 커밋되지 않습니다.

---

## 규칙

- `github-issue` 는 인덱스(GitHub 컬럼)와 상세 파일 양쪽에서 관리합니다. 연결/해제 시 양쪽 모두 갱신합니다.
- `take`·`push`·정본 `pull` 은 `fr_github` 설정과 무관하게 실행하며 항상 전제조건 검증을 합니다.
- 종료 상태는 `done`·`dropped`·`handed-off` 입니다. `handed-off` 는 `/fr push` 로만 만들어집니다.
- 결함 보고 전달은 FR 경로와 분리됩니다 — 라벨은 `defect-report`, 도구는 `defect_reports.sh`, 실패는 종료가 아니라 미전달 표시입니다.
