# File-based Review Pipeline

이 문서는 review 세션을 어떻게 만들고 어떻게 끝내는지 적어 둔 규칙 문서입니다.

평소 사용 흐름:

- 사용자는 검토 시작만 말합니다
- Claude가 세션 파일과 검토 대상을 읽고 자기 턴 파일을 씁니다
- Reviewer 차례가 되면 Author가 adapter를 실행해 Reviewer 턴 파일을 만듭니다
- 사람 결정이 필요할 때만 `awaiting-user`로 바꿔 사용자에게 돌립니다

## 언제 쓰는가

- `PROJECT_CONTEXT.md` 검토
- spec / plan 검토 (`REQUEST.md` 를 함께 봅니다. REQUEST 만 보는 리뷰는 따로 없습니다)
- 최종 diff 검토

## 세션 위치

- `rd-workflow-workspace/handoffs/review_pipeline/<session-id>/`
- `<session-id>` 는 `<YYYYMMDD_HHMMSS>_<세션 slug>` 입니다. fr 브랜치에서 만든 세션은 시각과 세션 slug 사이에 작업 slug 가 들어갑니다(`<YYYYMMDD_HHMMSS>_<작업 slug>_final-diff-review`). 병렬 줄기가 같은 초에 세션을 열어도 이름이 겹치지 않게 하기 위해서입니다. 자기 plan 의 spec/plan review 세션은 이름에 작업 slug 가 이미 있으므로(`<YYYYMMDD_HHMMSS>_<HHMM>-<작업 slug>-spec-plan-review`) 붙이지 않습니다.
- 턴 파일(`turns/`)은 git 이 추적하지 않습니다(`.gitignore`). 리뷰를 돌린 체크아웃에만 남는 로컬 기록입니다. 병렬 첫 리뷰 턴의 세션 사본과 독립 리뷰(`turns/parallel/`)도 같은 로컬 기록입니다. 커밋하는 기록은 `SESSION.md`·`CHECKPOINT.md`·`USER_ACTION.md`·`PROMPTS.md`·`reviewer_runs.tsv`·측정 파일(`turn_metrics.tsv`·`finding_metrics.tsv`), 판정 기록(`judge/`·`judge_runs.tsv`)과 리뷰 요약 보고(`rd-workflow-workspace/reports/reviews/`)입니다.
- seal 은 작업 트리의 턴 파일 해시를 `reviewer_runs.tsv` 와 대조하고, archive 게이트는 커밋된 마커만 읽습니다. 그래서 턴 파일을 커밋하지 않아도 종결과 발행이 그대로 동작합니다.
- archive 와 `rd task list` 는 작업 worktree 를 지우기 전에 그 worktree 의 턴 파일을 기본 체크아웃의 같은 경로로 복사합니다. 기본 체크아웃에 다른 내용이 있거나 복사가 실패하면 worktree 를 지우지 않고 사유와 `cmp` 확인 명령을 보입니다. 다른 컴퓨터의 clone 에는 턴 파일이 없으므로, 진행 중인 리뷰는 그 리뷰를 시작한 컴퓨터에서 이어 갑니다.

## 세션 생성

권장 명령:

- `bash rd-workflow/scripts/prepare_review_pipeline.sh <review-kind> [args...]`

스크립트를 쓸 수 없을 때:

- `bash rd-workflow/scripts/init_review_pipeline.sh "<session-slug>" "<review-type>" "<review-target>" "<review-goal>"`

review kind:

- `project-context`
- `spec-plan` — REQUEST.md 도 함께 리뷰합니다(`full` 의 설계 전 리뷰는 이것 하나입니다)
- `diff` — `diff [--base <ref>] [diff-target]`

`diff` 는 base 를 판정하지 못하면 **세션을 만들지 않고 exit 1** 합니다 (빈 diff 를 리뷰 대상으로 남기지 않기 위함). 판정 우선순위는 `--base <ref>` → task-state `fr-branch`(merge-base 계산의 입력) → task-state `base-commit` → 없음(중단) 이고, 계약 본문은 `rd-workflow/docs/flows/WORKFLOW.md` 의 "diff review base 판정" 절에 있습니다. `--base` 와 위치 인자 `diff-target` 은 **동시에 줄 수 없습니다.**

판정된 base 와 현재 HEAD 는 둘 다 **저장소 native full OID 로 resolve** 되어 `Review Target` 에 `git diff <base OID>..<head OID>` 로 기록됩니다. `main` 같은 이동 ref 를 문자열로 남기면 세션 생성과 실제 리뷰 사이에 기준이 바뀝니다.

또한 `diff` 세션 생성 시 그 session-id 가 task-state `review-session` 에 기록됩니다. 발행 게이트는 세션 디렉터리를 뒤지지 않고 이 포인터 하나로 종결 마커를 찾습니다 (`rd-workflow/docs/guides/task-state-guide.md`).

## 세션 기본 파일

- `SESSION.md`: 상태와 현재 차례
- `CHECKPOINT.md`: 합의 내용과 열린 쟁점
- `USER_ACTION.md`: 사람에게 물을 질문
- `turns/NNN_<agent>.md`: Author / Reviewer 턴 기록
- `reviewer_runs.tsv`: `run_review_turn.sh` 가 리뷰어 턴을 실행할 때마다 한 줄씩 남기는 실행 기록입니다. 열은 `turn`, `tool`, `mode`, `head`, `turn-blob`, `open-issues`, `epoch` 입니다. 손으로 고치지 않습니다. `rd review seal` 이 이 파일을 읽습니다
- `judge/NNN_judge.md`: 판정 턴이 남긴 판정 파일입니다(아래 「판정 턴」). NNN 은 판정을 부른 Reviewer 턴 번호이고, `turns/` 밖이라 턴 수에 들지 않습니다
- `judge_runs.tsv`: 판정 턴의 실행 기록입니다. 판정한 후보·실제 모델과 이의별 판정이 남습니다. 손으로 고치지 않습니다

## 상태 값

- `awaiting-author`
- `awaiting-reviewer`
- `awaiting-user`
- `closed`

## 기본 흐름

1. `prepare_review_pipeline.sh`로 세션 디렉터리와 기본 파일을 만듭니다
2. Author가 세션 파일과 검토 대상을 읽습니다
3. Author가 자기 턴 파일 하나를 쓰고 `CHECKPOINT.md`를 갱신합니다
4. `run_review_turn.sh ...`를 실행합니다. 세션이 `awaiting-author`이고 최신 턴이 Author 턴이면 스크립트가 Status·Current Owner를 넘긴 뒤 Reviewer 턴을 만듭니다
5. `rd review converged <세션>` 이 `converged` 를 낼 때까지 3~4 단계를 반복합니다. 최신 Reviewer 턴의 `이의 없음` 이 첫 조건이고, 후보가 둘 이상이면 남은 후보의 확인 턴이 더 필요합니다(아래 「리뷰어 선택과 순환」). 확인 턴만 남았으면 3단계(Author 턴) 없이 4단계의 같은 명령을 다시 실행합니다
6. 요구사항·범위가 바뀌는 선택이 필요하거나 총 턴 수가 턴 한도(기본 20)에 도달하면 `awaiting-user`로 바꿉니다. 종결을 막는 이의가 남아 있는 동안에는 사람 없이 3~4 단계를 이어 갑니다

### Author 턴 뒤 상태 넘기기

Author는 턴을 쓴 뒤 `SESSION.md`의 Status·Current Owner를 손으로 바꾸지 않습니다. `run_review_turn.sh`가 아래 표로 판정하고, 거부하면 SESSION을 바꾸지 않고 종료 코드 1로 끝나며 다음 행동을 알립니다.

| Status | Current Owner | 최신 턴 | 결과 |
|---|---|---|---|
| `awaiting-reviewer` | `Reviewer` | (기존 검사) | 기존과 같음 |
| `awaiting-author` | `Author`·`Claude` | 형식을 갖춘 Author 턴 | `awaiting-reviewer`·`Reviewer`로 전환한 뒤 Reviewer 턴 실행 |
| `awaiting-author` | `Author`·`Claude` | Reviewer 턴 / 턴 없음 / 형식 미달 Author 턴 | 거부 — 써야 할 Author 턴 경로 안내 |
| `awaiting-user` | 무관 | 무관 (옵션 없음) | 거부 — `USER_ACTION.md`의 사람 결정 안내와 `--decision`·`--override`·`--reopen` 사용법 |
| `awaiting-user` + Open Issues 종결(`- 없음`) | 무관 | 형식을 갖춘 Author 턴 (`--reopen "<사유>"`) | 사유를 `## Reopen History`에 남기고 `awaiting-reviewer`·`Reviewer`로 전환한 뒤 Reviewer 턴 실행 |
| `awaiting-user` + Open Issues 미해결 | 무관 | 무관 (`--reopen`) | 거부 — 사람 질문 대기 세션은 `--reopen` 으로 열지 않음 |
| `awaiting-user` + Open Issues 미해결 | 무관 | 형식을 갖춘 Author 턴 (`--decision "<사용자 결정>"`) | 결정을 `## Reopen History` 와 `USER_ACTION.md` 의 `## User Decision` 에 남기고 `awaiting-reviewer`·`Reviewer`로 전환한 뒤 Reviewer 턴 실행 |
| `awaiting-user` + Open Issues 미해결 | 무관 | 무관 (`--override "<결정한 사람> — <말>"`) | `## Closure Reason` 을 `user-override` 와 날짜가 붙은 `근거:` 줄로 쓰고 `closed` 로 바꿈. CHECKPOINT Open Issues 는 `- 없음` 과 남은 이의 원문을 담은 「사용자 종결」 문단이 됨. Reviewer 턴 없음. diff-review 세션에 실제 리뷰어 실행 기록이 없으면 seal 이 거부하므로 종결하지 않고 `--decision` 으로 리뷰어 턴을 받으라고 안내. 마지막 리뷰 뒤 보호 경로가 바뀌었으면 같은 이유로 종결하지 않고 아래 「종결 결정 뒤 확인 턴」 의 명령 순서를 세션 경로·근거를 채워 안내 |
| `awaiting-author` + 종결 결정 뒤 확인 턴을 마침 | 무관 | 무관 (`--override "<결정한 사람> — <말>"`) | 위 `--override` 행과 같이 종결. 조건은 최신 턴이 Reviewer 턴이고, `## Reopen History` 의 마지막 재개 줄(`--decision`·`--reopen`)이 결정 재개(기록 머리 `- <날짜> <시각> <턴 파일> 뒤 사용자 결정으로 재개: `)이며 그 결정이 확인 턴 표식 `(종결 결정 — 리뷰 뒤 변경 확인)` 으로 끝나는 것. 옵션 없는 Author 인계는 재개 줄을 남기지 않으므로 그 뒤 확인 턴에도 종결 결정이 유지되고, 다른 `--decision`·`--reopen` 이 오면 풀림. 근거는 대조하지 않음(보호 범주 이의를 다시 물어 받은 새 근거로 종결). 그 밖의 `awaiting-author` 세션은 거부 |
| `awaiting-user` + Open Issues 종결 또는 판정 불가 | 무관 | 무관 (`--decision`·`--override`) | 거부 — 종결이면 `--reopen`·seal 안내, 판정 불가(절 없음·빈 절·형식 오류)면 CHECKPOINT 복구 안내 |
| `closed` | 무관 | 무관 (옵션 무관 — `--reopen`·`--decision` 포함) | 거부 — 새 리뷰는 `prepare_review_pipeline.sh`로 새 세션. diff 리뷰는 아래 「종결된 세션 뒤 재확인」 순서와 `diff --base <review-head-oid>` 완성 명령을 안내 |
| 위 밖의 조합 | | | 거부 — Status·Owner 값을 보이고 SESSION 확인 안내 |

전환 뒤 실패(어댑터 오류 등)는 `awaiting-reviewer`·`Reviewer`로 남습니다. 옵션 없이 `run_review_turn.sh <세션>` 으로 다시 실행해 이어 갑니다. `--decision`·`--reopen`·`--extend-turns` 는 첫 실행에서 이미 반영됐으므로 다시 붙이면 거부되고 옵션 없이 실행하라고 안내합니다.

턴 한도에 도달한 세션은 다음 턴을 만들지 않고 거부합니다. 사람이 더 이어 가기로 정했으면 `--decision`·`--reopen` 또는 Author 턴 전환 실행에 늘릴 턴 수 `--extend-turns <N>` 을 붙입니다. `## Turn Limit` 이 늘어난 값으로 바뀌고 `## Reopen History` 에 결정·사유 줄과 따로 `<턴 파일> 뒤 턴 한도 연장: A → B` 줄이 남습니다. 한도에 도달하지 않은 세션에는 거부합니다.

#### 턴 한도 도달

Reviewer 턴이 턴 한도에 닿아 `awaiting-user` 로 끝나거나 한도 때문에 실행을 거부하면, `run_review_turn.sh` 가 stderr 에 지적 추세 표를 냅니다. 표의 행은 Reviewer 턴 하나이고 최근 10턴까지 보입니다. 칸은 지적 수(`## Findings` 의 `- F<번호>` 줄), 새 지적 수(앞 Reviewer 턴에 없던 번호), `범위 밖:` 줄 수, 새 지적 번호입니다. 표시 전용이며 판정을 바꾸지 않습니다.

- Author 는 사람에게 연장·종결을 묻기 전에 이 표와 수렴 판단을 함께 보입니다. 수렴 판단은 최근 턴의 새 지적이 줄었는지와 새 지적이 같은 계열(같은 원인의 다른 입력 형태)인지로 합니다.
- 턴 한도는 기본 20턴입니다. 턴 한도는 리뷰가 끝없이 도는 것을 막는 장치이고, 리뷰를 빨리 끝내는 수단이 아닙니다. 한도에 닿아 이의를 이어 가는 연장은 사람이 정합니다. 예외는 수렴한 세션을 바뀐 트리로 한 번 재확인하는 경우입니다. `--reopen` 이 한도에 막히면 거부 안내가 `--extend-turns <N>`(보통 2)을 알려 주고, AI 도 그 값으로 이어 갑니다. 종결 결정 뒤 확인 턴도 같습니다.
- 새 지적이 턴마다 나오거나 같은 계열이 반복되면 권장안은 연장이 아니라 「남은 이의를 범위 밖으로 넘기고 종결(`--override`)」 입니다. 근본 원인은 완료 보고 「정리 후보」 에 적습니다.
- 연장은 남은 이의가 줄고 있고 새 지적이 없을 때만 권장안으로 둡니다. 연장 폭은 사람이 정합니다.

#### 종결 결정 뒤 확인 턴

사람이 종결을 정했는데 마지막 리뷰 뒤 보호 경로가 바뀌었으면 `--override` 가 거부합니다. seal 은 리뷰어가 본 트리만 종결하기 때문입니다. 거부 안내는 다음 순서를 세션 경로·근거·필요한 `--extend-turns <N>` 을 채워 출력합니다. 사람의 종결 결정은 다시 묻지 않습니다.

1. 리뷰 뒤 바뀐 내용을 Author 턴으로 씁니다. 최신 턴이 아직 넘기지 않은 Author 턴이면 그 턴에 반영합니다.
2. `run_review_turn.sh <세션> --decision "<근거> (종결 결정 — 리뷰 뒤 변경 확인)"` 으로 확인 Reviewer 턴 1회를 받습니다. 확인 턴을 이미 마쳐 `awaiting-author` 인 세션(확인 턴 뒤 보호 경로가 다시 바뀐 경우)은 `--decision` 을 받지 않으므로 옵션 없이 `run_review_turn.sh <세션>` 으로 넘깁니다. 확인 턴 번호가 턴 한도를 넘으면 안내가 그 차이만큼 `--extend-turns <N>` 을 붙입니다.
3. 확인 턴이 이의 없음이면 그대로 종결 상태입니다. 이의가 남으면 Reviewer 는 보통 `awaiting-author` 로 넘기며(턴 한도 턴이면 `awaiting-user`), 두 상태 모두 `--override` 를 받습니다. 새 이의가 기본 사용 경로 결함·데이터 손실·보안이 아니면 다시 묻지 않고 같은 근거로 `--override` 를 실행합니다. 새 이의가 그 셋 가운데 하나이면 그 이의를 보이고 사람에게 다시 묻습니다. 사람이 그래도 종결하면 그 사람의 말을 근거로 `--override` 를 실행합니다.
4. 리뷰 뒤 트리가 바뀌었으므로 seal 전에 현재 트리의 검증 증거를 `verify_record.sh -- <검증 명령>` 으로 남기고 `rd review seal <세션>` 으로 종결 마커를 만듭니다. 안내의 세션 경로와 근거는 작은따옴표로 인용해 출력합니다(대화형 zsh 의 `!` 이력 참조와 `$` 를 글자 그대로 둡니다).

리뷰 head 가 고정된(`review-head-policy: pinned`) 세션은 `--decision` 으로도 같은 head 를 보므로, 안내는 새 세션(`prepare_review_pipeline.sh diff`)을 권합니다.

`--reopen`은 이의 없음으로 수렴한 세션에 재확인 턴을 잇는 경로입니다. seal 직전 전체 검증이 실패했을 때처럼 seal 전에 바뀐 부분을 확인받을 때 씁니다. 새 세션과 달리 diff 전체를 처음부터 다시 리뷰하지 않습니다. 수렴 여부는 seal 과 같은 Open Issues 판정(`hooks/_open_issues.awk`)으로 가립니다. awaiting-user 는 「이의 없음 수렴」 과 「사람 질문 대기」 가 같은 상태값이기 때문입니다. `awaiting-user` 가 아닌 세션에 `--reopen`을 붙이면 거부합니다. `closed` 세션(사람의 `--override` 종결 포함)은 `--reopen` 으로 다시 열지 않습니다.

**seal 이 닫는 세션**: `rd review seal` 은 마커를 쓴 뒤 그 세션과, 같은 작업의 수렴한 세션(`awaiting-user` + Open Issues 종결)을 `closed` 로 닫고 Closure Reason 이 비어 있으면 `reviewer-no-objection` 을 적습니다. 같은 작업의 세션은 Branch Context 로 고릅니다. `fr-branch` 가 같은 세션, 그리고 기본 체크아웃에서 만들어 promote 가 옮긴 기획 세션(`fr-branch: null`)입니다. 뒤쪽은 promote 의 귀속 기준을 그대로 씁니다 — 폴더 이름 끝이 `_<HHMM>-<slug>-spec-plan-review` 인 spec/plan 리뷰 세션입니다. fr 브랜치 없이 기본 브랜치에서 한 작업(no-fr)은 모든 세션의 `fr-branch` 가 `null` 입니다. 그래서 봉인한 세션이 기록한 `short-title` 과 같은 `short-title` 을 기록한 세션을 리뷰 종류와 상관없이 고릅니다. 폴더 이름은 `short-title` 이 `unknown` 인 spec/plan 리뷰에만 쓰고, 세션 이름을 만들 때와 같은 정규화(연속 `-` 압축)를 거친 작업 이름과 맞춥니다. 정규화하면 다른 작업과 이름이 같아질 수 있으므로, 폴더 이름이 맞아도 `## Review Target` 의 plan 파일 이름에 든 작업 이름이 정확히 같을 때만 고릅니다. 미해결 이의가 남은 세션은 그대로 둡니다. 닫은 `SESSION.md` 는 seal 뒤 기록 커밋에 함께 넣습니다(`handoffs/review_pipeline/` 은 기록 경로라 보호 트리 해시가 바뀌지 않습니다). 그래서 마감한 작업의 세션이 `awaiting-user` 로 쌓이지 않고, seal 뒤(기록 커밋·main 병합 뒤)의 재확인은 아래 「종결된 세션 뒤 재확인」 순서를 따릅니다.

**종결된 세션 뒤 재확인**: `closed` 세션 뒤에 코드를 고쳐 재확인받으려면 새 세션을 엽니다. 커밋 게이트(`pre_commit_archive_gate.sh`)는 종결 세션이 최신이고 Status 가 `diff review 대기` 인 커밋을 막습니다. 그래서 순서가 정해져 있습니다.

1. `rd task set-status "구현 중"` 후 수정을 커밋합니다. `구현 중`·`검증 중` 의 커밋은 게이트가 허용합니다.
2. `rd task set-status "검증 중"` → `verify_record.sh` 로 검증 → `rd task set-status "diff review 대기"`.
3. `bash rd-workflow/scripts/prepare_review_pipeline.sh diff --base <종결 세션의 review-head-oid>` 로 새 세션을 만듭니다. `--base` 를 주면 마지막으로 리뷰한 커밋 뒤의 변경만 리뷰합니다. 빼면 diff 전체를 처음부터 다시 리뷰합니다. 종결 뒤 기본 브랜치를 병합했으면 `--base` 를 빼고 `bash rd-workflow/scripts/prepare_review_pipeline.sh diff` 로 만듭니다. 기준이 병합한 기본 브랜치 끝이 되어 이 작업의 변경과 충돌 해소만 리뷰합니다. `--base <종결 세션의 review-head-oid>` 로 열면 병합해 들어온 다른 작업의 변경까지 리뷰 대상이 됩니다. 직접 PR 발행처럼 `origin/<기본 브랜치>` 를 병합했어도 같습니다. 직접 PR 발행 작업은 `origin/<기본 브랜치>` 쪽 분기점이 더 앞이면 그것을 기준으로 쓰므로, 로컬 기본 브랜치가 뒤처져 있어도 병합해 들어온 원격 변경은 빠집니다.
4. 새 세션을 만든 뒤 상태 파일(task-state·`CURRENT_TASK.md`)을 커밋합니다. 새 세션은 미종결이라 게이트가 통과시킵니다.
5. 새 세션의 `turns/001_author.md` 를 쓰고 `run_review_turn.sh <새 세션>` 으로 잇습니다. 종결되면 `rd review seal <새 세션>` 을 실행합니다.

`run_review_turn.sh` 의 closed 거부 안내와 게이트의 차단 안내는 이 순서와 종결 세션의 `review-head-oid` 를 채운 명령을 함께 냅니다. 이의 없음으로 수렴한 `awaiting-user` 세션이 최신일 때는 게이트가 `--reopen` 경로를 안내합니다. 그 경로도 수정 커밋은 `구현 중` 에서 하고, 검증 뒤 `diff review 대기` 로 옮긴 상태 파일은 seal 뒤 기록 커밋에 넣습니다. `검증 중` 에서 `아카이브 보류` 로 바로 갈 수 없기 때문입니다.

기록 커밋 뒤의 diff review 는 루트 `REQUEST.md` 가 빈 템플릿입니다. 세션 준비와 Reviewer 턴은 리뷰 구간(base..head)에 추가된 `rd-workflow-workspace/backlog/request-archive/*.md` 를 이 작업의 REQUEST 로 씁니다. 리뷰 effort 판정, AC 누락 경고, 리뷰어 프롬프트의 완료 기준 출처가 모두 이 파일을 봅니다. 구간에 보관본이 없으면 루트 `REQUEST.md` 를 씁니다.

## 리뷰어 선택과 순환

리뷰어는 작업 AI 와 모델 계열이 다른 도구가 번갈아 맡습니다. 후보가 하나뿐인 설치(예: `review-tools.json` 이 `["codex","claude"]` 이고 작업 AI 가 claude)는 아래 순환·확인 턴이 일어나지 않고 이전과 같습니다.

### 작업 AI 와 모델 계열

- 작업 AI 는 `review_author_tool`(`review_common.sh`)이 정합니다. 환경 변수 `RD_AGENT`(`claude`·`codex`·`gemini` 값만 받습니다)가 있으면 그 값이고, 없으면 promote 가 작업 색인(`<git-common-dir>/rd-workflow/tasks.local`)에 이 worktree 의 실행 AI 로 남긴 `agent` 값(`codex`), 그것도 없으면 `claude` 입니다. 색인은 환경 변수를 넘기지 못하는 Orca 로 띄운 줄기를 위한 것입니다. Claude Code 세션(`CLAUDECODE=1`)과 판별할 수 없는 환경도 `claude` 라서 따로 보지 않아도 결과가 같습니다. promote 가 띄운 codex 세션은 `RD_AGENT=codex` 를 받습니다.
- `prepare_review_pipeline.sh` 가 세션을 만들 때 작업 AI 를 `SESSION.md` `## Branch Context` 의 `author-tool` 에 적습니다. `run_review_turn.sh` 는 그 값을 읽고, 없는 옛 세션이면 실행할 때 판별합니다.
- 리뷰어의 모델 계열은 도구 이름으로 정합니다: `codex` → `codex`, `claude` → `claude`. `agy` 는 최종 모델 값(`config_reference.md` 의 규칙·옛 키·도구 기본을 모두 적용한 값)이 `claude-` 로 시작하면 `claude`, 아니면 `gemini` 입니다. 최종 모델이 비어 있으면 계열을 알 수 없어 추정하지 않고 그 턴의 후보에서 뺍니다(`skipped: agy — 모델 계열 불명(review.agy.model 이나 rules 로 모델을 정하십시오)`).

### 후보와 순서

- 후보는 우선순위(`review-tools.json` 의 `default_priority`, 리뷰 종류별 `overrides` 포함)에서 계열이 작업 AI 와 같은 도구를 뺀 목록입니다. 어댑터(`adapter_<도구>.sh`)나 바이너리가 없는 후보는 건너뜁니다.
- 순서는 `reviewer_runs.tsv` 에서 마지막으로 성공한 리뷰어의 다음 후보부터 원형으로 돕니다. 첫 턴은 첫 후보입니다.
- 한 턴에서 후보가 실행에 실패하면 다음 독립 후보로 넘깁니다. 다음 독립 후보가 있고 세션이 깨끗할 때(턴 파일이 생기지 않았고, `SESSION.md` 가 `awaiting-reviewer`·`Reviewer` 그대로이고, 실패한 도구 프로세스의 종료를 확인했을 때)만 넘기고, 그 밖에는 실패로 끝내고 세션 상태를 알립니다. 반쯤 쓴 턴이나 아직 살아 있는 도구 위에 다른 리뷰어를 돌리지 않기 위해서입니다.
- 건너뛴 후보는 `SESSION.md` `## Tool History` 에 `skipped: <도구> — <사유>` 줄로 남고, 세션 폴더의 `reviewer_skips.tsv`(열: `turn`·`tool`·`target-sig`·`kind`·`reason`·`epoch`)에도 남습니다. `kind` 는 `unavailable`(어댑터·바이너리 없음)·`exec-fail`(실행 실패)·`same-family`(계열이 작업 AI 와 같음)·`family-unknown`(모델 계열 불명)입니다. 여기에 병렬 첫 리뷰 턴의 자리 뽑기가 남기는 `login`(로그인 풀림)·`rank`(같은 계열인데 상위 모델이 아니거나 순위를 판정할 수 없음)·`parallel-fail`(병렬 실행 실패)이 더 있습니다. 이 셋은 기록 전용이고 아래의 후보 계산·확인 턴·종결 판정은 읽지 않습니다(「병렬 첫 리뷰 턴」). 최종 모델 계열이 작업 AI 와 같아 빠진 agy 는 독립 후보가 하나도 없을 때 자기 리뷰 후보로 남아 `self_review_policy` 로 판정합니다.
- 같은 대상(target-sig)에서 `exec-fail` 로 빠진 후보는 그 대상의 확인 대상과 다음 후보 계산에서 뺍니다. 대상이 바뀌면(Author 가 고침) 다시 후보에 넣습니다. 같은 대상에서 다시 시도하려면 `RD_REVIEW_RETRY_SKIPPED=1` 을 붙여 실행합니다.
- 독립 후보가 하나도 없으면(작업 AI 계열만 남음) 그 도구로 자기 리뷰를 하고, 「self-review 차단 게이트」 가 그대로 적용됩니다. 게이트가 막지 않아 자기 리뷰 턴이 성공하면 `reviewer_runs.tsv` 에 `mode=self-review` 행이 남습니다.

### 대상 서명과 확인 턴

- 대상 서명(target-sig)은 이 턴이 보는 리뷰 대상의 식별값입니다. diff-review 는 `review-head-oid` 이고, 그 밖의 리뷰는 `## Review Target` 파일들의 `git hash-object` 를 이은 문자열의 해시입니다. 대상이 바뀌지 않으면 같고, Author 가 고치면 달라집니다.
- `reviewer_runs.tsv` 는 `target-sig`·`verdict` 열을 가집니다. `verdict` 값은 `no-objection`·`objection`·`user-question` 입니다.
- Reviewer 턴이 `awaiting-user` 로 끝났고 Open Issues 가 종결이면(`--reopen` 이 쓰는 판정과 같음), 같은 target-sig 에서 `no-objection` 을 낸 후보를 구합니다. 아직 내지 않은 사용 가능한 후보가 남았으면 스크립트가 SESSION 을 `awaiting-reviewer`·`Reviewer` 로 되돌리고 `## Reopen History` 에 `confirm: <다음 후보> — 남은 후보 확인 턴` 을 남깁니다. 그리고 「확인 턴이 남았습니다 — 같은 명령을 다시 실행하십시오 (다음 후보: <후보>)」 를 출력하고 exit 0 으로 끝납니다. 같은 `run_review_turn.sh <세션>` 을 다시 실행하면 그 후보가 리뷰합니다. Author 턴은 필요 없습니다.
- Author 가 고쳐 target-sig 가 바뀌면 앞의 `no-objection` 은 세지 않고, 처음부터 한 바퀴를 다시 돕니다.
- 확인 턴도 턴 한도에 셉니다. 한도에 닿아 만들 수 없으면 「확인 턴이 남았지만 턴 한도(<N>)에 닿아 만들 수 없습니다 — 남은 후보: …」 를 알리고 세션은 `awaiting-user` 그대로 둡니다.
- `awaiting-user` 가 사람 질문 대기(Open Issues 미종결)이면 확인 턴을 하지 않습니다. 후보가 하나뿐이면 확인 턴이 없습니다.
- 이 확인 턴은 아래 「종결 결정 뒤 확인 턴」(사람이 종결을 정한 뒤 바뀐 내용을 확인받는 턴)과 다른 것입니다.

### 종결 판정 — `rd review converged`

종결인지는 `bash rd-workflow/scripts/rd review converged <세션>` 하나로 판정합니다. 출력은 `converged` 또는 `pending<TAB><사유>` 이고, 종결이면 exit 0, 아니면 exit 1 입니다. 「최신 Reviewer 턴이 `이의 없음`」 만으로는 종결이 아닙니다.

종결은 아래를 모두 만족할 때입니다.

1. SESSION Status 가 `awaiting-user` 또는 `closed` 입니다.
2. Open Issues 가 종결입니다(`- 없음`, `--reopen` 과 같은 판정). `user-override` 로 `closed` 된 세션은 이 조건부터 기존 의미대로 종결입니다.
3. 같은 target-sig 에서 `no-objection` 을 낸 후보가 「후보 − 그 target-sig 에서 뺀 후보」 를 모두 덮고, 그 집합이 비어 있지 않습니다. 남은 후보가 하나뿐이면 1·2 만 봅니다(후보 하나인 설치는 지금과 같음).
4. 3 대신, 같은 target-sig 에서 독립 후보가 모두 빠졌고 자기 리뷰 턴(`mode=self-review`)이 성공해 `no-objection` 이면 종결입니다(자기 리뷰로 종결). 게이트가 막았거나 자기 리뷰 실행이 실패했으면 종결이 아닙니다.

`reviewer_runs.tsv` 에 `target-sig` 열이 없는 옛 세션은 1·2 만 봅니다. `rd review seal` 은 종결이 아니면 거부하고, `core.md`·`task-tracking.md` 의 게이트 갱신 시점과 `request-to-reviewed-plan`·`implement-reviewed-plan`·`final-diff-review`·`autopilot` skill 의 종결 확인이 모두 이 판정을 읽습니다.

## 병렬 첫 리뷰 턴

`full` 등급의 `spec-plan-review`·`diff-review` 세션은 첫 Reviewer 턴을 여러 리뷰어가 동시에, 서로의 결과를 보지 않고 리뷰할 수 있습니다. `run_review_turn.sh` 가 스스로 돌리며 따로 실행하는 명령은 없습니다. 독립 리뷰들은 그 턴의 리뷰어가 Reviewer 턴 하나로 합칩니다. 합친 턴 뒤는 위 「리뷰어 선택과 순환」 과 아래 「판정 턴」 그대로입니다.

설정은 `rd-workflow/config/models.json` 의 `parallel_review` 칸입니다(`rd-workflow/docs/guides/config_reference.md` 「병렬 첫 리뷰 칸」). 칸이 없으면 꺼져 있고 지금까지와 같이 리뷰어 하나가 리뷰합니다. 지금 값은 `bash rd-workflow/scripts/model_select.sh show parallel` 로 봅니다.

### 도는 조건

아래가 모두 맞을 때만 병렬 단계가 돕니다. 하나라도 아니면 단일 리뷰입니다.

1. 환경 변수 `RD_PARALLEL_REVIEW` 가 `0` 이 아닙니다.
2. 리뷰 종류가 `spec-plan-review` 또는 `diff-review` 입니다.
3. 등급이 `full` 입니다(리뷰어 모델 규칙의 tier 와 같은 값입니다).
4. 첫 Reviewer 턴입니다. 세션 `turns/` 에 Reviewer 턴 파일이 없고 `reviewer_runs.tsv` 에 실행 행이 없습니다. 확인 턴, `--reopen`, `--decision`, 둘째 이후 Reviewer 턴은 병렬로 돌지 않습니다.
5. 그 턴의 리뷰어가 독립 후보입니다. 독립 후보가 없어 자기 리뷰가 되는 턴은 「self-review 차단 게이트」 가 먼저이므로 병렬 단계가 돌지 않습니다.
6. `parallel_review` 칸이 켜져 있습니다.
7. 뽑힌 자리가 2개 이상입니다.

1~6 이 아니어서 돌지 않을 때는 아무 줄도 더 나오지 않습니다. 6 까지 맞았는데 자리가 2개 미만이면 `병렬 첫 리뷰: 쓸 수 있는 자리가 <n>개라 단일 리뷰로 진행합니다.` 와 뺀 후보 줄이 나옵니다. 판정 턴, gap-check, `standard` 등급 리뷰, project-context 리뷰에는 병렬 단계가 없습니다.

### 자리 뽑기

`parallel_review.reviewers` 의 후보(`tool`·`model`·`effort`)를 적힌 순서대로 보아 `max_reviewers`(기본 3)개까지 뽑습니다.

- 앞 후보와 도구·모델이 같은 후보(Codex 계열 이름은 푼 뒤의 모델로 봅니다), 어댑터나 바이너리가 없는 후보, 모델 목록에서 풀지 못한 Codex 계열 후보, 모델이 없어 계열을 알 수 없는 agy 후보는 뺍니다.
- 작업 AI 와 모델 계열이 같은 후보는 `parallel_review.model_rank` 의 순위 목록에서 작업 모델보다 상위일 때만 뽑습니다. 순위 목록이 없거나, 작업 모델을 알 수 없거나, 작업 모델이나 후보 모델이 목록에 없거나, 후보의 순위가 작업 모델과 같거나 낮으면 뺍니다. 목록에 적힌 것만 보며 이름으로 상하를 추측하지 않습니다.
- 순위 목록의 조각은 모델 이름의 `-` 로 나눈 토막과 맞춥니다. 조각 `opus` 는 `opus`·`claude-opus-5-5`·`claude-opus-5-5-high` 와 맞고 `claude-octopus-1` 과는 맞지 않습니다.
- 작업 모델은 환경 변수 `RD_AUTHOR_MODEL` 이 있으면 그 값입니다. 없으면 작업 AI 가 claude 일 때 작업 세션(`CLAUDE_CODE_SESSION_ID`)의 transcript 에서 마지막으로 응답한 모델을 읽고, codex 일 때 `models.json` 의 `session.codex.model`(없으면 `~/.codex/config.toml` 의 `model`)을 읽습니다.
- 빠진 자리는 목록의 다음 후보로 채웁니다. 같은 도구를 모델만 달리해 두 자리에 둘 수 있습니다.
- 병렬 자리에는 리뷰어 칸(`review.<도구>`)의 모델·effort 와 규칙을 적용하지 않습니다. 후보에 적은 값만 넘기고, 비어 있으면 CLI 기본값입니다.

### 로그인 사전 확인

리뷰어를 띄우기 전에 뽑힌 자리의 도구마다 로그인 상태를 확인합니다.

| 도구 | 확인 명령 | 로그인 명령 |
|---|---|---|
| codex | `codex login status` | `codex login` |
| claude | `claude auth status` | `claude auth login` |
| agy | `agy login --status` | `agy login` |

- exit 0 이면 로그인됨입니다. exit 1 이고 출력에 그 도구의 로그아웃 문구가 있을 때만 풀림으로 봅니다. 그 밖의 결과(다른 종료 코드, 다른 문구, 10초 안에 끝나지 않음, 표에 없는 도구)는 확인 불가이고 로그인된 것으로 보고 진행합니다.
- 풀려 있으면 herdr pane 안에서는 로그인용 pane 을 띄워 로그인 명령을 실행하고 `login_wait_seconds`(기본 180)초까지 3초마다 다시 확인합니다. 시간 안에 로그인되면 그 자리를 씁니다. 시간이 지난 뒤에 확인된 로그인은 받지 않습니다. 대기가 끝나면 로그인용 pane 을 닫습니다.
- 시간이 지났거나 herdr 밖·무인 실행·`RD_PARALLEL_PANE=0`·`login_wait_seconds: 0` 이면 그 도구를 빼고 `reviewer_skips.tsv` 에 `kind=login` 행을 남긴 뒤 나머지로 진행합니다. 예비 후보의 로그인은 기다리지 않습니다.
- 쓸 수 있는 자리가 하나만 남으면 단일 리뷰로 돌아갑니다.

### 독립 리뷰와 합침

- 자리마다 세션 사본을 받습니다. 사본은 `<세션>/turns/parallel/<턴 번호>/<자리 번호>-<도구>/` 이고 `SESSION.md`·`CHECKPOINT.md`·`USER_ACTION.md`·Author 턴의 복사본이 들어갑니다. 리뷰어는 평소의 Reviewer 턴을 자기 사본에서 그대로 수행해 `<사본>/turns/<턴 번호>_reviewer.md` 를 씁니다. 지시문(`<사본>/PROMPT.md`)과 어댑터 출력(`<사본>/adapter.log`)도 사본에 남습니다. 이 두 파일은 소유자만 읽는 권한으로 만듭니다.
- 모든 자리의 사본과 지시문을 만들고 pane 을 띄운 뒤에 어댑터를 연달아 실행합니다. 자리들은 같은 작업 트리를 읽으며, 재현 작업을 프로젝트 밖 임시 폴더에서 하라는 지시가 그대로 들어갑니다.
- 독립 리뷰가 끝나면 그 턴의 리뷰어(평소 규칙으로 뽑히는 독립 후보)가 세션 폴더에 Reviewer 턴 하나를 씁니다. 지시문 맨 위에 합침 지시가 실리며, 대상을 처음부터 다시 리뷰하지 않고 독립 리뷰들을 합칩니다.
  - 원인이 같은 지적은 자리가 달라도 하나로 합치고 자리마다 `근거:` 줄을 남깁니다(아래 「턴 규칙」 의 「같은 원인 묶기」).
  - 지적마다 `출처: R1 codex, R2 agy` 줄과 `신뢰도: 높음`(둘 이상이 냄) 또는 `신뢰도: 보통`(하나가 냄) 줄이 붙습니다.
  - 한 리뷰어만 냈다는 이유로 지적을 빼지 않습니다. 빼는 경우는 금지 범주, 범위 규칙에 따른 `범위 밖:`·`메모:` 줄, 인용을 확인했더니 사실이 틀린 지적입니다. 사실이 틀려 뺀 지적은 Disagreement 에 `기각:` 줄로 남습니다.
  - 리뷰어끼리 결함 여부가 갈린 지적은 지적으로 남고 그 사실이 지적에 적힙니다. 합치는 리뷰어가 정하지 않고 사람에게 묻지 않습니다.
- Author 는 합친 턴의 지적에 평소처럼 응답합니다. `신뢰도` 줄은 몇 명이 냈는지를 알리는 표시이고, 응답 규칙(지적마다 사실 확인 뒤 수용·반박·보류)은 같습니다. 리뷰어끼리 갈린 지적이 남으면 판정 턴이 정합니다.
- 스크립트는 합친 턴에 `출처`·`신뢰도` 줄이 있는지 강제하지 않습니다. 독립 리뷰 파일이 사본에 남아 있으므로 대조할 수 있습니다.

### 실패·중단·다시 실행

- 자리 하나가 실패해도(어댑터 실패, 시간 초과, 턴 파일 없음) 다른 자리를 기다립니다. 실패한 자리는 `reviewer_skips.tsv` 에 `kind=parallel-fail` 행으로 남습니다.
- 성공한 독립 리뷰가 1개 이상이면 합침 턴으로 갑니다. 이미 끝난 리뷰를 버리고 같은 대상을 다시 리뷰하지 않기 위해서입니다. 0개면 합침 지시 없이 단일 리뷰로 갑니다.
- 병렬 단계 동안 HUP·INT·TERM 을 받으면 실행 중인 자리의 어댑터 모두에 TERM 을 보내고 `RD_REVIEW_TERM_GRACE` 초(기본 15)까지 기다린 뒤 남은 것을 KILL 합니다. pane 을 닫고 신호 종료 코드(129·130·143)로 끝납니다. 신호는 자리 뽑기·로그인 대기·사본 준비·pane 띄우기·어댑터 실행·대기의 어느 구간에서 와도 같은 방식으로 처리하고, 중단이 기록된 뒤에는 새 자리·pane·어댑터를 만들지 않으며 단일 리뷰나 합침 턴도 시작하지 않습니다. 세션은 `awaiting-reviewer`·`Reviewer` 그대로이므로 같은 명령으로 다시 실행합니다.
- 모든 자리가 끝나면 `<병렬 폴더>/result.tsv` 에 대상 서명과 자리별 결과가 남습니다. 합침 턴만 실패했다가 같은 대상에서 다시 실행하면 독립 리뷰를 다시 돌리지 않고 그 결과로 합칩니다. `RD_REVIEW_RETRY_SKIPPED=1` 이면 병렬 단계를 새로 돌립니다.
- 중단된 병렬 폴더(`result.tsv` 없음)나 대상이 바뀐 병렬 폴더는 지우지 않고 `<턴 번호>.old-<n>` 으로 이름을 바꾼 뒤 새로 시작합니다.
- 끝나지 않는 자리가 있으면 병렬 단계는 그 자리 어댑터의 대기 상한(`WAIT_TIMEOUT`, 기본 7200초. codex·claude 는 유휴 임계도 있음)까지 기다립니다. 진행 줄에 그 자리가 계속 「실행 중」 으로 나옵니다. 기다리지 않으려면 실행을 중단(TERM·Ctrl-C)한 뒤 `RD_PARALLEL_REVIEW=0` 으로 그 턴을 단일 리뷰로 돌리거나, 그 후보를 `parallel_review.reviewers` 에서 뺍니다. agy 전역 hook 이 사람의 답을 기다리면 agy 자리도 그 답을 기다리며 멈춥니다(`config_reference.md` 「병렬 첫 리뷰 칸」).
- 병렬 단계의 어떤 실패도 그 턴을 실패로 끝내지 않습니다. 병렬 폴더나 지시문을 만들지 못하면 경고 한 줄 뒤 단일 리뷰로 갑니다. 예외는 중단 신호뿐입니다.

### 과정 표시와 기록

- herdr pane 안에서 실행하면 자리마다 pane 이 focus 없이 뜨고 그 자리의 진행을 보입니다. 자리 1 은 작업 세션 pane 의 오른쪽, 자리 2 는 자리 1 의 아래, 자리 3 은 작업 세션 pane 의 아래입니다. 자리가 셋이면 작업 세션과 함께 2x2 가 됩니다. 병렬 단계가 끝나면(성공·실패·중단) pane 을 닫습니다. herdr 밖, `claude -p` 무인 실행, `RD_PARALLEL_PANE=0` 이면 뜨지 않습니다. pane 을 띄우거나 닫지 못해도 경고 한 줄만 내고 리뷰는 같은 결과로 끝납니다. agy 는 끝날 때 한 번에 출력하므로 그 pane 은 끝까지 비어 있을 수 있습니다.
- stderr 에 뽑힌 자리(`병렬 첫 리뷰: 자리 3개 — R1 codex(…) · …`), 뺀 후보와 사유(`병렬 첫 리뷰: 뺀 후보 — …`), `RD_REVIEW_HEARTBEAT` 초(기본 60)마다의 진행 줄, 자리별 결과(`병렬 첫 리뷰 결과: R1 codex ok 412s 지적 5 · …`)가 나옵니다. 실패한 자리는 `adapter.log` 경로가 함께 나옵니다. 병렬 단계가 돈 턴은 stdout 에 `parallel reviewers: <성공 수>/<자리 수>` 가 더 나옵니다.
- `SESSION.md` Tool History 에 뺀 후보마다 `skipped: <도구> — 병렬 자리: <사유>` 줄이, 병렬 단계가 끝나면 `parallel <턴 번호>: R1 codex ok, R2 agy fail` 한 줄이 남습니다.
- `reviewer_runs.tsv` 는 합친 턴의 한 줄만 받습니다. 자리별 실행은 아래 「턴 계측」 의 `parallel` 행으로 남습니다. 병렬 자리의 독립 리뷰는 턴 수에 들지 않고 합친 턴이 한 턴입니다.

### 끄기

- 한 번만 끄기: `RD_PARALLEL_REVIEW=0 bash rd-workflow/scripts/run_review_turn.sh <세션>`
- 계속 끄기: `models.json` 의 `parallel_review.enabled` 를 `false` 로 씁니다.
- pane 만 끄기: `RD_PARALLEL_PANE=0`

### 지금 게이트와의 관계

- 같은 계열 제외와 self-review 차단 게이트는 턴의 리뷰어(합침을 맡는 도구)에만 적용합니다. 작업 AI 와 같은 계열의 상위 모델은 순위 규칙을 통과하면 병렬 자리 하나를 맡을 수 있지만, 세션의 Reviewer 턴을 쓰는 도구는 될 수 없습니다.
- 확인 턴과 종결 판정(`rd review converged`)은 `reviewer_runs.tsv` 만 읽으므로 그대로입니다. 병렬 자리에서 지적을 내지 않은 도구도 확인 턴 대상이면 확인 턴을 받습니다.
- 병렬 단계가 `reviewer_skips.tsv` 에 남기는 `kind` 는 `login`·`rank`·`parallel-fail` 뿐이고, 종결 판정과 확인 턴은 이 값들을 읽지 않습니다.
- 판정 턴의 Reviewer 턴 수는 세션 `turns/` 바로 아래의 파일로 세므로 합친 턴이 1회입니다.

## 판정 턴

리뷰가 길어지면 `run_review_turn.sh` 가 Reviewer 턴 뒤에 판정 턴을 부릅니다. 판정은 Author 도 Reviewer 도 아닌 별도 호출입니다. 남은 이의마다 지금 고칠지, 알려진 한계로 넘길지, 이의를 낳는 장치를 걷어낼지 정합니다. Author 세션이 부를지 말지를 고르지 않고, 따로 실행하는 명령도 없습니다. 수동 리뷰(`rd-workflow/docs/prompts/manual/`)에는 판정 턴이 없습니다.

herdr pane 안에서 리뷰 턴을 돌리면 판정 턴 동안 오른쪽에 판정 과정 pane 이 focus 없이 뜨고 판정이 끝나면 닫힙니다. herdr 밖, `claude -p` 무인 실행, `RD_JUDGE_PANE=0` 이면 뜨지 않습니다. pane 을 띄우지 못해도 경고 한 줄만 내고 판정은 그대로 돕니다.

### 부르는 조건

Reviewer 턴이 `awaiting-author` 로 끝나고 CHECKPOINT `## Open Issues` 에 식별자(`F<숫자>`·`U<숫자>`)가 붙은 미해결 항목이 있을 때만 조건을 봅니다.

- 정기: 그 세션의 Reviewer 턴 수가 4 이상이고, 마지막으로 성공한 정기 판정에서 2턴 이상 지났거나 성공한 정기 판정이 없습니다. 남은 이의 전체가 대상입니다. 판정이 매번 성공하면 Reviewer 4, 6, 8회째에 돕니다.
- 범위 밖 요청: Author 가 응답 줄에 `- F2 — 범위 밖 요청. 근거: <생기는 조건>` 으로 적은 이의가 Reviewer 턴 뒤에도 열려 있고, 그 요청 뒤로 그 이의를 다룬 성공한 판정이 없습니다. Reviewer 턴 수와 상관없이 그 이의만 대상입니다. 판정이 한 번 성공하면 Author 가 다시 요청하기 전까지 같은 이의로 다시 부르지 않습니다.
- `awaiting-user` 로 끝난 턴(이의 없음, 턴 한도, 사람에게 묻는 선택)에는 부르지 않습니다. 그 뒤는 사람이 정합니다.

### 판정과 범주

| 판정 | 뜻 | 그 뒤 |
|---|---|---|
| `지금 고침` | 이 작업에서 고쳐야 하는 이의입니다 | Author 가 고칩니다 |
| `알려진 한계` | 실제 문제이지만 드문 조건에서만 생기고 이 작업에서 고치는 비용이 지키는 것보다 큽니다. 또는 근거가 확인되지 않은 지적입니다 | Author 는 고치지 않습니다. Reviewer 가 `범위 밖:` 줄로 옮깁니다 |
| `걷어냄` | Author 가 넣었거나 지키려는 장치가 이의를 계속 낳습니다 | Author 가 그 장치를 걷어내거나 더 단순한 설계로 바꿉니다 |

판정은 이의마다 범주를 하나 적습니다: `기본 경로`(평소 쓰는 방식에서 나는 결함) / `데이터 손실·보안`(환경과 무관하게 나는 것) / `요청·AC 이탈` / `검증 공백` / `드문 조건`(드문 환경·타이밍·입력에서만 나는 것. 드문 조건에서만 생기는 데이터 손실은 여기에 듭니다) / `근거 부족`(재현 출력이나 코드로 그 문제가 실제로 생기는지 확인되지 않은 지적).

- 근거 확인 원칙: 불확실한 지적은 판정이 재현·코드 근거를 직접 확인한 뒤에만 `지금 고침` 으로 정합니다. 확인되지 않으면 `알려진 한계` 와 범주 `근거 부족` 으로 넘깁니다.
- 넘김 한계: `알려진 한계` 는 범주가 `검증 공백`·`드문 조건`·`근거 부족` 일 때만 유효합니다. 근거로 확인된 `기본 경로`·`데이터 손실·보안`·`요청·AC 이탈` 결함은 넘기지 못합니다. 그런 줄은 스크립트가 무효로 처리합니다.
- 필수 칸: 모든 줄에 `근거:`, `알려진 한계` 줄에 `조건:`(그 문제가 생기는 조건, 범주가 `근거 부족` 이면 확인한 것과 없는 근거), `걷어냄` 줄에 `장치:`(걷어낼 장치와 대신할 것)가 있어야 합니다. 빠지면 그 이의는 `판정 없음` 입니다.
- `판정 없음` 인 이의는 평소대로 Author 가 고치거나 근거로 반박합니다. 요구사항이나 범위를 바꿔야 풀리는 이의는 판정이 넘기지 않고, 지금처럼 사람에게 갑니다(`보류`).

### 판정 파일과 기록

판정 파일은 `<세션>/judge/<NNN>_judge.md` 입니다. NNN 은 판정을 부른 Reviewer 턴의 번호입니다. `turns/` 밖에 있으므로 턴 수, 다음 턴 번호, 턴 한도, seal 의 대조에 들어가지 않습니다. 내용은 판정 도구의 마지막 답입니다.

```markdown
# Judge 008

## Verdicts
- F3 — 알려진 한계 | 범주: 드문 조건 | 조건: <생기는 조건> | 근거: <한두 문장>
- F5 — 지금 고침 | 범주: 검증 공백 | 근거: <한두 문장>
- F7 — 걷어냄 | 범주: 기본 경로 | 장치: <걷어낼 장치와 대신할 것> | 근거: <한두 문장>

## Reasoning
(자유 서술)
```

`<세션>/judge_runs.tsv` 에는 판정마다 이의별로 한 줄이 남습니다. 열은 `turn`(판정을 부른 Reviewer 턴), `round`(그때의 Reviewer 턴 수), `trigger`(`round`·`oos`·`round+oos`), `candidate`(설정에 적힌 후보 `<tool>:<model>:<effort>`), `model`(관측한 실제 모델), `id`, `verdict`, `category`, `detail`(조건 또는 장치), `status`(`ok`·`fail`·`timeout`·`invalid`), `epoch` 입니다. `ok` 가 아닌 판정은 식별자 칸이 `-` 인 한 줄입니다. 손으로 고치지 않습니다. 부르는 조건과 후보 고정이 이 파일을 읽습니다.

여러 세션의 판정 기록은 `bash rd-workflow/scripts/rd review judge-stats [<디렉터리>...]`(`judge_runs_report.sh`)로 모아 봅니다. 판정이 리뷰 턴 수를 줄이는지 재는 데 씁니다. 읽기만 합니다.

- 디렉터리: 프로젝트 루트, 세션들이 든 디렉터리, 세션 디렉터리 가운데 무엇이든 여러 개를 줍니다(예: `~/@privatecodes/* ~/@workcodes/*`). 없으면 현재 프로젝트 루트입니다. 같은 세션 ID 가 여러 체크아웃에 있으면 턴이 더 많이 남은 사본 하나만 셉니다.
- 판정 도구·모델별 분포: 후보·실제 모델마다 판정 실행 수(한 세션의 한 턴에서 부른 판정), 성공·실패 수, 성공한 판정의 이의 수와 판정별 수입니다. 범주별 판정 표가 뒤따릅니다.
- 판정 뒤 종결까지 걸린 턴: 성공한 판정이 있는 세션마다 첫 성공 판정을 부른 Reviewer 턴부터 마지막 턴까지의 턴 수(전체·Reviewer)와 세션 상태입니다. 끝난 세션(`closed`·`awaiting-user`)의 평균·중앙값을 붙입니다.
- 비교 기준: 판정이 없고 Reviewer 턴이 5 이상인 끝난 세션의 「4번째 Reviewer 턴 뒤 Reviewer 턴 수」 평균·중앙값을 판정 있는 세션의 「첫 판정 뒤 Reviewer 턴 수」 와 나란히 보입니다. 정기 판정이 4번째 Reviewer 턴부터 불리기 때문입니다. 판정 없는 세션은 대부분 판정 기능 이전 세션이라 작업 성격·시기 차이가 섞입니다.
- 턴 번호는 세션의 `turns/` 에서 읽고, `turns/` 가 없는 체크아웃(git 이 추적하지 않습니다)에서는 `turn_metrics.tsv` 의 리뷰어 행에서 읽습니다. 둘 다 없는 세션은 턴 수를 `-` 로 두고 통계에서 뺍니다.

### 판정을 따르는 방법

- 판정이 끝나면 stdout 에 판정 파일 경로와 이의별 판정이, stderr 에 Author 가 할 일이 나옵니다.
- Author: `지금 고침` 은 고치고 응답 줄을 평소처럼 씁니다. `알려진 한계` 는 고치지 않고 `- F3 — 판정(알려진 한계). 고치지 않음` 으로 적습니다. `걷어냄` 은 판정이 적은 장치를 걷어내거나 바꾸고 `- F7 — 판정(걷어냄). <걷어낸 것과 바꾼 것>` 으로 적습니다. 걷어낼 수 없는 이유가 요구사항·범위 문제이면 `보류` 로 사람에게 넘깁니다.
- Reviewer: 다음 Reviewer 턴의 지시문에 이의별 최신 판정(판정, 범주, 조건 또는 장치, 판정 파일 경로)과 규칙이 들어갑니다.
  - `알려진 한계`: 그 이의를 Open Issues 에서 빼고 Summary 끝에 `범위 밖: <위치> — <내용> — <판정이 적은 조건> (결정: 판정 턴 NNN)` 줄로 적습니다. 이 판정은 아래 「범위 규칙」 의 「드문 환경으로 돌리지 않는다」 보다 위입니다. 드문 조건에서만 생기는 데이터 손실과 검증 공백도 이 판정으로 넘어갑니다.
  - Reviewer 가 그 이의를 계속 열어 둘 수 있는 경우는 셋입니다. 판정이 적은 조건 없이도 문제가 생긴다는 근거가 기록에 있거나 새로 나온 경우, `근거 부족` 판정에 판정이 없다고 한 근거(재현 출력, 잘못된 동작을 보이는 코드 인용)를 대는 경우, 판정이 다루지 않은 기본 경로 결함·환경과 무관한 데이터 손실·보안·요청·AC 이탈의 근거가 있는 경우입니다. Reviewer 는 그 근거와 판정의 어느 부분과 어긋나는지를 적습니다. 근거 없이 다른 범주를 주장하는 것만으로는 유지하지 않습니다.
  - `걷어냄`: Author 가 그 장치를 걷어냈는지 봅니다. 걷어낸 장치를 되살리라는 요구를 이의로 내지 않습니다.
- 사람의 결정이 판정보다 위입니다. REQUEST 의 `범위 밖:`(결정: 사람) 줄, `--decision` 으로 적은 결정, `--override` 종결은 판정과 어긋나도 그대로 적용합니다.
- Reviewer 가 판정을 따랐는지 스크립트가 강제하지는 않습니다. 이의가 계속 열려 있으면 다음 정기 판정이 앞선 판정과 함께 다시 봅니다.

### 후보와 실행

- 판정 도구·모델은 `rd-workflow/config/models.json` 의 `judge` 칸에 후보 목록으로 적습니다(`rd-workflow/docs/guides/config_reference.md` 「판정 칸」). 칸이 없으면 켜져 있고 후보는 Claude 하나입니다. 지금 값은 `bash rd-workflow/scripts/model_select.sh show judge` 로 봅니다.
- 후보가 여럿이면 세션의 첫 판정 때 사용 가능한 후보 가운데 하나를 무작위로 뽑고, 그 뒤로는 그 세션에서 가장 최근에 성공한 판정의 후보를 씁니다. 쓸 수 없는 후보(어댑터나 바이너리가 없음, Codex 계열 이름을 실제 모델로 해석하지 못함)는 이유와 함께 알리고 뺍니다. 해석하지 못한 후보를 다른 모델로 대신 실행하지 않습니다.
- 판정은 읽기 전용으로 실행합니다. Codex 는 read-only sandbox 로, Claude 는 읽기 도구(Read·Glob·Grep)만 주고 MCP 서버는 싣지 않은 채(`--strict-mcp-config`) 실행하며, 어댑터가 도구의 마지막 답을 판정 파일로 씁니다(어댑터 환경 변수 `TOOL_ANSWER_ONLY=1`). 판정 도구는 Reviewer 턴·SESSION·CHECKPOINT·작업 트리를 바꿀 수 없습니다.
- self-review 차단 게이트는 판정에 적용하지 않습니다. 판정은 Reviewer 턴이 아니고, 어느 도구·모델이 판정했는지는 기록에 남습니다.

### 실패와 끄기

- 판정 도구가 실패하거나 판정 파일에 유효한 줄이 하나도 없어도 Reviewer 턴의 결과, 세션 상태, `run_review_turn.sh` 의 종료 코드는 그대로입니다. 경고와 실패 행이 남고, 다음 Reviewer 턴 뒤에 같은 조건으로 다시 시도합니다. 따로 재시도 명령은 없습니다.
- 판정 실행 중 HUP·INT·TERM 을 받으면 Reviewer 턴과 같은 방식으로 어댑터를 정리하고 신호 종료 코드로 끝납니다. Reviewer 턴은 이미 완료·기록된 상태입니다.
- 끄려면 `models.json` 에 `"judge": {"enabled": false}` 를 적습니다.

## 턴 규칙

- 자기 차례가 아니면 새 턴 파일을 만들지 않는다
- 자기 차례면 새 턴 파일 하나만 추가한다
- Author는 `CHECKPOINT.md`를 갱신하고 `SESSION.md`의 Status·Current Owner는 손으로 바꾸지 않는다(`run_review_turn.sh`가 넘긴다). Reviewer는 `CHECKPOINT.md`와 `SESSION.md`를 함께 갱신한다
- 구현이나 머지를 직접 확정하지 않는다
- 이미 합의된 쟁점은 반복하지 않는다
- 이전 턴 파일을 전부 읽지 않는다. CHECKPOINT.md와 최신 턴 파일로 맥락을 파악하고, 부족할 때만 특정 턴을 선택적으로 참조한다 (턴 파일 경로: SESSION_DIR/turns/NNN_role.md)
- CHECKPOINT.md의 Open Issues 항목은 `- F2 (턴 004·006) — <쟁점> | 해소 조건: <조건> | 상태: <미해결 사유>` 형식으로 적는다. 발견 번호가 없는 쟁점은 `U<번호>`를 쓴다. `awaiting-user`로 끝날 때 항목에 근거 턴(`턴 NNN`)이나 `해소 조건:`이 없으면 `validate_turn_output`이 경고한다(종결 판정은 그대로). Agreed Points에는 합의 내용과 근거 턴 번호를 포함한다
- Open Issues의 **미해결 항목은 리스트 항목**으로 적는다 (`-` `*` `+` `1.` `1)` 중 무엇이든). 미해결이 없으면 `- 없음` 또는 `- None` 한 줄을 절의 **첫 줄**에 둔다 (후행 마침표 1개 허용, 기호 뒤 공백 1개 필수)
- 종결 경위는 그 마커 **아래**에 빈 줄로 한 번 띄운 뒤 문단으로 적는다. 문단의 내용은 판정에 쓰이지 않는다. 마커와 같은 줄, 마커 바로 다음 줄, 마커 앞에 적으면 `is_review_session_resolved`가 미해결로 판정한다 (fail-closed)
- final diff review 의 검증 증거 시점: 리뷰 중 코드를 고친 중간 Author 턴은 고친 영역의 테스트 결과와 바뀐 변이 결과표 행만 싣는다. Reviewer 는 중간 턴에 전체 검증이나 결과표 전체 재생성을 요구하지 않는다. 고친 영역의 테스트가 수정 내용을 덮지 못하면 그 점을 `메모:` 줄로 적는다(종결을 막지 않는다). 전체 검증의 시점(세션을 열기 전 1회, 리뷰 중 트리가 바뀌었으면 seal 직전 1회 더)은 `final-diff-review` skill 을 따르고, `rd review seal` 이 그 증거의 트리를 승인 트리와 대조한다
- Reviewer 는 재현 작업(임시 git 저장소, 스크립트 실행)을 프로젝트 밖 임시 디렉터리(`mktemp -d`)에서 합니다. 세션 폴더에는 명령과 출력만 텍스트로 남기고, `.git` 을 만들지 않습니다. 중첩 저장소는 기록 커밋의 `git add` 를 실패시키거나 gitlink 한 줄로 들어가 증거 내용을 잃게 합니다.
- Reviewer 발견은 `- F<번호> 제목` + `근거:` 줄 형식으로 쓴다. 인용하지 못한 발견은 `### 부록: 인용하지 못한 발견` 아래에 쓴다.
- 이의 문턱: 모든 리뷰 종류에서 종결을 막는 이의(Findings 발견·Open Issues 항목)는 아래 하나뿐이다. 기준 파일의 점검 항목은 찾을 곳이고, 이의로 낼지는 이 문턱으로 정한다.
  - (가) 제품·워크플로 스크립트의 동작 결함: 사용자가 실제 사용에서 겪는 잘못된 결과·데이터 손실·보안 문제·회귀, 그리고 요청·AC·spec 과 다른 동작. 기준 파일의 치명 결함 범주(데이터 안전·경쟁 조건·신뢰 경계·열거형 완전성)가 여기에 든다. spec/plan review 에서는 그대로 구현하면 이런 결함이 생기는 설계의 오류·누락·모호함이 여기에 든다
  - 테스트 공백(고친 동작을 덮는 테스트가 없음, 테스트가 거짓으로 통과함, Author 가 실은 변이 결과의 `생존`, plan 에 AC 를 확인하는 검증이 없음)은 이의가 아니다. Summary 끝 `메모:` 줄로 적는다. 테스트가 없어 실제로 생긴 동작 결함은 (가) 이의다
  - final diff review 에서 PR 본문 「맞닿은 곳」 목록의 곳(바뀐 코드를 부르는 곳·실행 환경, 새 입력을 받는 기존 로직, 기대는 외부 동작)까지 읽고 찾은 동작 결함은 (가) 이의다. 새 입력을 받는 기존 로직의 결함은 「이번 변경 전부터 있던 동작」 이 아니라 이번 변경이 드러낸 결함이다. 목록 누락과 근거 없는 「추론」 은 `메모:` 다
  - 현재 PR 본문은 같은 세션에서 `## PR 본문` 절을 실은 가장 최근 Author 턴의 그 절 전체다. 발행될 본문은 `rd-workflow/scripts/lifecycle/team_publish.sh` 의 `tp_extract_pr_body` 가 그 Author 턴에서 추출하는 결과다
- 이의마다 `경로:` 줄에 그 결함이 현실에서 일어나는 경로(누가 어떤 정상 사용에서 겪는가)를 한 줄 적는다. `맞닿은 곳:` 발견은 그 맞닿은 곳을 지나는 실제 실행 경로를 적는다. 경로를 적지 못하면 이의가 아니다.
- 같은 원인 묶기: Reviewer 는 결함을 찾으면 턴을 쓰기 전에 같은 원인의 다른 자리를 찾아 이의 하나에 모아 적는다. `run_review_turn.sh` 가 모든 Reviewer 턴의 지시에 이 규칙을 넣는다.
  - 같은 원인은 같은 실수가 같은 까닭으로 되풀이된 것이다. 파일이 같거나 증상이 비슷하다는 것만으로 묶지 않는다.
  - 찾는 범위는 이번 변경과 그 변경이 바로 닿는 곳이다(부르는 곳, 값을 받는 기존 로직, 기대는 외부 동작. final diff review 는 PR 본문 「맞닿은 곳」 목록 포함). 저장소 전체를 훑지 않는다.
  - 자리마다 `근거:` 줄을 하나씩 쓴다. 이의 문턱과 아래 범위 규칙은 자리마다 따로 적용하고, 넘지 못한 자리는 이의에 넣지 않고 `메모:`·`범위 밖:` 줄로 적는다.
  - 일부 자리만 정리됐으면(고침, 받아들인 반박, 범위 밖으로 옮김) 같은 번호를 열어 두고 Open Issues 의 해소 조건에 남은 자리만 적는다. 나중에 찾은 같은 원인의 자리도 같은 번호에 더한다. 판정 턴은 Open Issues 에 남은 자리만 판정하고, 앞선 판정은 그 뒤에 더한 자리에는 적용하지 않는다.
- 문턱 밖 지적은 Findings 에 넣지 않고 Summary 끝에 `메모: <위치> — <내용>` 줄로 적는다. 유지보수성, 기록·증거 형식(`CURRENT_TASK.md` 정합, 변이 결과표의 유무·형식·기준 SHA·「무효」·「생존」 표기, 검증 증거가 최신 트리와 어긋남 — `rd review seal` 이 검증 증거의 종료 코드와 트리를 대조한다, 측정 결과를 문서로 옮기지 않음), 실패 주입으로만 재현되는 경로, rd 가 만들지 않는 입력의 경계 사례, 사람이 이미 결정한 사항이 여기에 든다. 아래 금지 범주는 메모로도 쓰지 않고, 이번 변경 전부터 있던 범위 밖 결함은 아래 범위 규칙대로 `범위 밖:` 줄로 적는다. 이 저장소의 이전 판에서 이의였던 `분할:`·`제거:` 발견도 `제거:`·`메모:` 줄로 적으며 종결을 막지 않는다. 메모는 종결을 막지 않고 Author 는 응답하지 않아도 된다. 다음 턴에 같은 메모를 이의로 올리지 않는다.
- 쓰지 않는 지적(금지 범주): Reviewer 는 아래 범주를 Findings 에도 `메모:` 줄에도 쓰지 않는다. `run_review_turn.sh` 가 모든 Reviewer 턴의 지시에 이 목록을 넣는다.
  - 주석 문구·유무
  - 코드 포맷: 들여쓰기·줄 길이·공백·따옴표·빈 줄
  - 이름 짓기 취향
  - 동작이 같은 리팩터·대안 구현
  - 문서·출력 메시지 문체. 서술이 사실과 틀린 경우는 동작 결함으로 지적할 수 있다
  - 측정 근거 없는 성능 미세 최적화
  - import·함수 배치 순서
  - 테스트 추가 요구. 고친 동작을 덮는 테스트가 없다는 사실은 요구가 아니므로 위 「테스트 공백」 대로 `메모:` 줄로 적는다
  - 커밋 메시지·PR 본문·완료 보고·REQUEST 형식
  - 그래도 Findings 에 오면 Author 는 응답 줄을 `- F2 — 금지 범주(<범주>). 응답 생략` 으로 적는다. 다음 Reviewer 는 그 이의를 Open Issues 에서 빼고 `메모:` 로도 옮기지 않는다. 다시 이의로 올리려면 동작 결함 근거가 있어야 한다. 이 응답은 판정 턴 호출 조건에 넣지 않는다.
- 받아들인 반박은 다시 열지 않는다: 앞 Reviewer 턴이 받아들여 Open Issues 에서 뺀 Author 반박을 새 근거(`경로:줄` 인용이나 실행 결과) 없이 다시 이의로 올리지 않는다. 그래도 올라오면 Author 는 `- F4 — 재제기(턴 NNN 에서 받아들임). 응답 생략` 으로 적고, 다음 Reviewer 는 새 근거가 없으면 그 이의를 Open Issues 에서 뺀다.
- 범위 규칙: `run_review_turn.sh` 가 모든 Reviewer 턴(첫 턴 포함)의 리뷰어 지시에 이 규칙을 넣는다. 종결을 막는 이의는 작업의 기본 사용 경로 결함, 환경과 상관없는 데이터 손실·보안 문제, 요청·AC·spec 이탈뿐이다. 테스트 공백은 위 이의 문턱대로 `메모:` 다. 이 셋은 드문 환경으로 돌리지 않고 끝까지 간다. 판정 턴의 `알려진 한계` 판정은 이 문장의 예외입니다(위 「판정 턴」).
  - Reviewer 는 문제가 평소 쓰는 방식에서 나는지 판단한다. 판단이 서지 않으면 드문 환경으로 적고 생기는 조건을 쓴다. 드문 환경에서만 생기는 잘못된 결과·불편과 방어 절차 추가 요구는 이의로 내지 않고 Summary 끝에 `범위 밖: <위치> — <내용> — <생기는 조건>` 줄로 적는다. 종결을 막지 않는다.
  - final diff review 에서 PR 본문 「맞닿은 곳」 목록의 곳은 평소 쓰는 경로일 가능성이 높으니 그 점을 감안해 판단한다.
  - 이번 변경 전부터 있던 결함이고 작업이 바꾼 범위 밖이면 이의도 Author 에게 고치라는 요구도 아니다. Summary 끝에 `범위 밖: <항목> — FR 등록 후보` 한 줄로 적는다. 마감 때 FR 등록 여부를 묻는 아래 흐름이 그대로 받는다.
  - Author 는 `범위 밖:` 줄의 항목을 이 작업에서 고치지 않는다. 한두 줄로 끝나는 수정이라도 고치지 않는다(범위가 늘면 리뷰가 다시 돈다). Author 가 드문 환경이라고 보면 응답 줄을 `- F2 — 범위 밖 요청. 근거: <생기는 조건>` 으로 적습니다. Reviewer 가 받아들이면 그 이의를 Open Issues 에서 빼고 `범위 밖:` 줄로 옮깁니다. 받아들이지 않으면 열어 두고 이유를 적으며, 그 이견은 판정 턴이 정합니다(위 「판정 턴」). 이 이견도 사람에게 넘기지 않습니다.
  - 종결을 막는 이의가 없는 Reviewer 턴에서 끝낸다. 기록 메모, `범위 밖:` 줄로 적은 기존 결함, 드문 환경 지적만 남으면 Reviewer 가 그 턴에서 `이의 없음` 으로 닫는다.
  - 작업을 마감할 때(발행 뒤 마감 응답) 리뷰 세션들의 `범위 밖:` 줄을 그 밖의 정리 후보와 함께 모아 후보마다 FR 등록 추천과 이유를 붙여 보이고, 가르지 않고 선택 창으로 등록할 것을 한 번에 묻는다. 이 질문은 병합·발행을 막지 않는다. 사람이 고른 것만 `/fr add` 로 등록하고, 답이 없으면 등록하지 않는다. 무인 실행(autopilot, `/fr do --headless`)은 묻지 않고 완료 보고에 추천과 이유만 남긴다.
- 이미 정한 범위 밖: 리뷰어 지시에는 REQUEST(diff review 는 보관본) `## Constraints` 의 `- 범위 밖:` 줄(사람이 정한 것)과, short-title 이 같고 task-state `base-commit` 에 없던(이번 작업에서 연) 리뷰 세션들의 Reviewer 턴 `범위 밖:` 줄이 함께 들어간다. Reviewer 는 같은 사실·같은 영향의 지적을 이의로도 메모로도 다시 내지 않는다. 새 근거로 드러난 보호 범주(위 범위 규칙의 넷) 결함은 이의로 낸다. final diff review 에서 앞선 Reviewer 턴이 범위 밖으로 돌린 줄이 PR 본문 「맞닿은 곳」 목록의 곳을 덮으면, 그곳이 평소 쓰는 경로일 가능성이 높다는 점을 감안해 다시 판단한다. 사람이 정한 줄(`결정: 사람`)은 그대로 적용한다. `(결정: 판정 턴 NNN)` 이 붙은 줄은 판정 턴이 넘긴 것이며, 다시 이의로 낼 수 있는 경우는 위 「판정 턴」 의 「계속 열어 둘 수 있는 경우」 와 같습니다. `run_review_turn.sh` 는 Reviewer 턴 뒤에 그 세션의 `범위 밖:` 줄을 턴 번호와 함께 출력한다.
- Author 는 Reviewer 지적에 응답하기 전에 지적마다 사실을 확인한다 — 지적마다 코드·실행으로 사실을 확인하고, 확인 전에 동의하지 않는다.
- Author 턴 `Findings` 에 지적마다 `- F2 — 수용|반박|보류. 근거: …` 한 줄을 쓴다. 수용은 고친 위치와 같은 원인을 찾아본 범위, 반박은 반대 근거 인용(`경로:줄` — `원문`, 또는 명령과 그 결과), 보류는 요구사항·범위가 바뀌는 선택이라 사람이 정해야 할 때만 쓰고 그 이유를 적는다. 결함인지 아닌지에 대한 이견은 보류로 두지 않고 코드·실행으로 확인해 수용하거나 반박한다. 반박·보류의 근거가 「이번 변경 전부터 있던 동작」 이거나 그 이유로 범위 밖을 제안하면(사람에게 판단을 요청하기 전, 제안하는 Author 턴에서) 같은 줄에 `새 입력: 넣음|안 넣음 — <근거>` 를 적는다. 이번 변경이 그 로직에 새 입력을 넣으면 그 결함은 이번 변경의 결함이라 반박·범위 밖 근거가 되지 않는다. 판정 턴이 정한 이의는 `- F3 — 판정(알려진 한계). 고치지 않음`·`- F7 — 판정(걷어냄). <걷어낸 것과 바꾼 것>` 으로 적고, 범위 밖을 요청할 때는 `- F2 — 범위 밖 요청. 근거: <생기는 조건>` 으로 적습니다(위 「판정 턴」).
- Author 는 수용한 지적을 고칠 때 Reviewer 가 적은 자리만 고치지 않고, 위 「같은 원인 묶기」 의 범위에서 같은 원인의 다른 자리도 찾아 함께 고친다. 이번 변경 전부터 있던 범위 밖 결함은 찾아도 고치지 않고 응답 줄에 위치만 적는다. 자리마다 처리가 갈리면 같은 번호로 처리마다 한 줄씩 쓰고 수용 줄을 먼저 둔다(예: `- F2 — 수용. …` 다음 줄에 `- F2 — 반박. …`).
- `run_review_turn.sh` 가 턴 뒤 인용을 파일과 대조해 경고를 보여 준다(턴은 막지 않는다).
- `run_review_turn.sh` 는 턴이 성공하면 세션 폴더 안의 `.git` 을 찾아 경로와 조치를 경고합니다. 파일을 옮기거나 지우지 않고, 턴 결과도 바꾸지 않습니다.

### 종결 사유 (Closure Reason)

`SESSION.md` 의 `## Closure Reason` 절이 리뷰를 어떻게 종결했는지 정합니다. 값은 `-`(비어 있음), `reviewer-no-objection`, `user-override` 중 하나입니다.

- 비어 있으면 `rd review seal` 이 실행 기록으로 판정합니다. 마지막 턴이 리뷰어 턴이고, 그 턴의 실행 기록이 `open-issues=ok` 이며, 기록한 `head` 가 `review-head-oid` 와 같아야 합니다.
- 사람이 리뷰어의 남은 이의를 덮고 종결하기로 정했을 때만 `user-override` 를 적습니다. 손으로 고치지 않고 `run_review_turn.sh <세션> --override "<결정한 사람> — <그 사람이 한 말>"` 로 적습니다(값·근거 줄·`closed` 를 함께 씁니다).
- `user-override` 는 `## Closure Reason` 절의 주석 줄은 그대로 두고, 그 아래 `-` 줄을 `user-override` 로 바꿔 적습니다.
- 턴 한도(기본 20턴)에 도달한 뒤 사람이 종결하기로 정한 경우도 `user-override` 입니다.
- `user-override` 에는 근거 줄이 필요합니다. 값 줄 아래, 같은 절 안에 `근거:` 로 시작하는 줄을 한 줄 적습니다. 앞의 `- ` 는 허용합니다.

  ```markdown
  ## Closure Reason
  <!-- (템플릿 주석) -->
  user-override
  근거: 2026-11-06 사용자 — "남은 이의는 다음 FR 로 넘기고 지금 종결해 주십시오"
  ```

- 근거 줄은 주석 밖에서 앞뒤 공백을 뺀 뒤 `근거:` 로 시작하는 첫 줄입니다. `근거:` 뒤 내용에서 HTML 주석(`<!-- … -->`)을 지운 결과가 비었거나 `-` 하나뿐이면 근거가 없는 것으로 봅니다.
- 권장 내용은 날짜, 결정한 사람, 그 사람이 한 말입니다. seal 은 이 세 요소를 따로 검사하지 않습니다.
- 근거 줄을 값 줄보다 위에 적으면 값 판독이 그 줄을 값으로 읽고 `reason-invalid` 로 거부합니다.
- 근거 줄은 값이 `user-override` 일 때만 읽습니다. 다른 값일 때는 무시합니다.
- 자율 모드는 스스로 `user-override` 를 정하지 않습니다(`PUBLISH.md` 「seal 거부와 재리뷰」 절).
- 이 절이 없는 옛 세션은 비어 있음으로 봅니다.

## 어댑터 대기 계약 (두 어댑터 공통)

Reviewer 턴 생성 시 `adapter_codex.sh`·`adapter_claude.sh`는 다음 계약으로 대기합니다. **구현은 공용 엔진 `review_wait.sh` 하나**이며, 도구별로 갈리는 것은 spawn 방식·로그 이름·기본 임계값·표시 방식뿐입니다. 아래에서 「도구」는 codex 또는 claude 리더 프로세스를 뜻합니다.

- 도구를 background에서 실행하고 **stdout·stderr를 세션 디렉토리의 로그 파일로 리다이렉트**합니다. 파이프를 쓰지 않으므로 어댑터가 reader를 갖지 않습니다.
- **claude는 `-p --output-format stream-json --verbose`로 호출합니다.** 평범한 `-p`는 종료 직전까지 아무 출력도 내지 않아(2026-09-22 실측: 29.83초 전 구간 무출력, stderr도 없음) **활동 신호 자체가 만들어지지 않기** 때문입니다. `--include-partial-messages`는 쓰지 않습니다 — 최대 침묵이 71.67초에서 3.90초로 줄지만 이벤트가 46배(31 → 1,448), 로그가 19배(약 7KB/s)로 늘고 heartbeat가 보여줄 마지막 줄이 토큰 델타 조각이 되어 사람에게 무의미해집니다. **그 대가는 유휴 임계를 더 낮게 잡을 수 없다는 것입니다** — 탐지 시간은 두 경우 모두 설정한 임계값이 정하며, 3.90초는 출력 공백이지 탐지 시간이 아닙니다. CLI가 이 옵션을 지원하지 않으면 **조용히 옛 형태로 되돌리지 않고** 그대로 실패를 보입니다(자동 fallback은 진단을 숨깁니다).
- **로그 경로는 두 단계입니다.** 실행 중에는 `mktemp`로 만든 무작위 경로(codex `.codex_output.XXXXXX` / claude `.claude_output.XXXXXX`)이고(symlink 추종·동시 실행 충돌 방지), 종료 시 `cleanup`이 안정 경로(`.codex_output.log` / `.claude_output.log`)로 옮깁니다. 어댑터는 생성 직후 **실제 경로를 stderr에 1회 출력**하며 heartbeat와 상태 snapshot의 `log_path`에도 담습니다 — 진행 중 `tail -f`는 그 경로로 합니다(안정 경로는 종료 후에만 생깁니다). 안정 경로는 **세션당 최신 턴 1개**만 보존합니다(이전 턴 로그를 덮어씁니다). 이전 턴의 안정 로그는 **시작 시점(codex spawn 전)에 제거**하므로, `.codex_output.log`의 존재는 `.review_wait_status`와 마찬가지로 「이번 실행이 끝났다」를 뜻합니다.
- **watchdog + `wait`** 방식으로 종료를 감지합니다 (폴링 루프 없음). watchdog은 1초 주기로 깨어나 ① 로그에서 새 바이트 관측(= 도구 발 활동) ② 절대 상한 판정 ③ 유휴 판정 ④ heartbeat 표시를 수행합니다.
- **두 축으로 대기합니다.**

  | 변수 | 의미 | 기본값 |
  |---|---|---|
  | `WAIT_TIMEOUT` (legacy alias `POLL_TIMEOUT`) | 절대 상한 | `7200` (두 도구 동일) |
  | `RD_REVIEW_IDLE_TIMEOUT` | 유휴 임계. `0` = 유휴 판별 비활성 | codex `600` / **claude `900`** |
  | `RD_REVIEW_HEARTBEAT` | 사용자 표시 주기 | `60` |
  | `RD_REVIEW_OBSERVER_FALLBACK_CAP` | 관측기 고장 시 유효 상한의 천장 | `600` |

  값은 `WAIT_TIMEOUT` → `POLL_TIMEOUT` → 기본값 순으로 **설정됐고 유효한(양의 정수) 첫 값**을 씁니다. 설정됐지만 무효한 값은 경고 후 무시하고 다음 원천으로 내려갑니다.
- 어느 축이 만료되든 **타임아웃 마커**에 사유를 쓰고 Codex process group을 종료합니다. 마커 내용은 공백으로 구분된 **세 필드** `<사유(idle|cap)> <유효상한(초)> <관측기상태(ok|failed)>`입니다 — 관측기가 고장나면 유효 상한이 절대 상한보다 조여지므로, 사유 하나만으로는 부모가 "몇 초에서, 관측기가 살아 있었는지"를 알 수 없어 나머지 두 값도 함께 싣습니다. `wait` 복귀 후 **마커 내용**으로 타임아웃/비정상 종료를 구분하며 종료 코드는 `124`입니다.
  - **마커는 안정 이름(`.wait_timeout`)을 쓰지 않습니다.** 마커는 codex 생존 중에 만들어져야 하므로 상태 파일처럼 "종료 후 1회 발행"으로 옮길 수 없습니다. 안정 이름은 예측 가능하므로 실행 중 codex가 그 자리에 세션 밖 디렉터리 symlink를 심을 수 있고, 그러면 마커가 sandbox 밖으로 나가 부모의 검사가 실패해 **실제 타임아웃을 일반 조기 종료로 오분류**합니다. 그래서 codex spawn **전에** 배타 `mktemp`로 `.wait_timeout.XXXXXX`를 만들고(그 시점엔 사전 심기가 불가능) 쓰기·읽기 fd를 그 자리에서 열어 둡니다. watchdog은 그 fd로 쓰고 부모는 그 fd로 읽으므로, codex가 세션을 열거해 경로를 unlink·symlink로 바꿔도 두 쪽 모두 원래 inode를 봅니다. 파일은 시작부터 존재하고 비어 있으므로 **판정 기준은 존재가 아니라 내용**이며, 쓰기가 실패해 내용이 비면 부모는 타임아웃이 아닌 조기 종료(`exit 1`)로 끝냅니다(무한 대기보다 낫습니다).
- **유휴 임계의 기본값이 도구마다 다릅니다.** codex는 실행 내내 stderr로 진행을 내며 관측 최대 무출력이 123초였습니다(600 = 약 4.9배). claude의 `stream-json`은 **메시지 단위**로 이벤트를 내므로 가장 길게 침묵하는 구간이 곧 **마지막 메시지를 생성하는 구간**입니다 — 실측 71.67초의 침묵은 hang이 아니라 정상 생성이었습니다(14.65초에 시작해 86.32초에 한 이벤트로 도착). 침묵 길이가 **생성물 길이에 비례**해 커져 관측값이 상한의 추정치가 되지 못하므로 배수를 크게 잡았습니다(900 = 약 12.6배). **이는 확률적 완화이지 증명이 아니며**, 긴 `Write` 호출 하나가 900초를 넘으면 일하는 리뷰어를 죽입니다 — 회수 수단은 `WAIT_TIMEOUT`과 `RD_REVIEW_IDLE_TIMEOUT=0`입니다.
- **claude 의 최종 상태 파일에는 `outcome` 필드가 있습니다.** 진행 중 snapshot 은 어느 결말에서나 같은 모습이므로, 종료 사유(`ok` / `turn-missing` / `group-alive` / `timeout: idle|cap` / `cli-failed` / `signal: ...` / `unknown`)를 남겨야 터미널 출력을 놓친 사용자가 **디스크만으로 원인을 판별**할 수 있습니다. `ok` 는 CLI 종료 코드만으로 정해지지 않습니다 — **writer 가 모두 정리된 뒤 발행 직전에** 턴 파일 존재를 확인해 확정하므로, `exit 0` 이지만 턴 파일이 없는 실패는 `turn-missing` 으로 남습니다. 엔진은 `RW_OUTCOME` 이 설정된 경우에만 이 줄을 쓰므로 **codex 상태 파일은 그대로입니다.**
- **활동 신호와 heartbeat는 다릅니다.** 유휴 타이머를 갱신할 자격은 도구 프로세스에서 비롯된 로그 증가에만 있습니다. heartbeat는 표시 전용이며 타이머를 갱신하지 않습니다 (어댑터가 자기 신호로 자기 타이머를 갱신하면 유휴 판별이 무력해집니다).
- **heartbeat 표시는 도구별로 갈립니다.** codex는 로그의 마지막 줄을 **그대로** 냅니다. claude의 로그는 원시 JSON이라 긴 `text`·`Write` 입력 한 줄이 수십 KB로 도착해 경과·로그 경로 안내를 덮으므로, `RW_LINE_FORMATTER` 훅으로 `assistant: tool_use Grep` 같은 요약으로 줄이고 미분류 입력도 **생략 부호를 포함해 200자 이하**로 자릅니다. 훅을 설정하지 않으면 원본을 그대로 쓰므로 **codex의 표시는 바뀌지 않습니다.** 이 변환은 표시 전용이며 원본 로그와 활동 관측(fd의 새 바이트 유무)에는 영향이 없습니다.
- **타임아웃 escalation은 두 어댑터가 켭니다(`RW_KILL_ESCALATE`, 엔진 기본값은 꺼짐).** watchdog은 마커를 쓴 뒤 TERM을 보내고 종료하는데, 부모의 `cleanup`은 `wait <리더>`가 복귀해야 도달하므로 **리더가 TERM을 무시하면 watchdog은 사라지고 부모는 영원히 기다립니다** — 유한 회수 계약이 그 경우에 성립하지 않습니다. 두 어댑터 모두 리더의 `wait` 복귀와 독립적으로 TERM → grace → **KILL**까지 수행하며, SIGKILL은 무시할 수 없으므로 `wait`가 반드시 복귀합니다. grace는 `sleep` 자식을 두지 않고 이미 열린 타이머 fd에 `read -t`로 기다립니다(고아 `sleep`이 상속 stderr fd를 붙잡는 것을 막기 위함이며, watchdog이 애초에 fd 타이머를 쓰는 이유와 같습니다). 대상 선택은 TERM과 같은 분기입니다 — 확인된 pgid가 있으면 그룹, 없으면 살아 있는 리더 PID이며, **확인되지 않은 pgid를 추정해 그룹 신호를 보내지 않습니다.** pgid 미확보 경로는 **리더만 회수하며 자손 전체 회수를 보장하지 않습니다.**
- **읽기도 경로가 아니라 fd로 합니다(쓰기와 같은 계약).** 어댑터는 실행 중 codex가 쓸 수 있는 세션 디렉터리를 그 sandbox **밖에서 호출자 권한으로** 다룹니다. 가변 경로를 다시 열어 읽으면 codex가 그 이름을 세션 밖의 읽기 가능한 파일 symlink로 바꿔 그 내용을 stderr·상태 파일로 끌어낼 수 있습니다(cleanup의 `log-source-replaced` 판정은 내용이 이미 노출된 뒤라 너무 늦습니다). 그래서 로그와 last-message의 **모든 내용 읽기**를 codex spawn 전에 열어 둔 fd로만 합니다:
  - 로그 읽기 fd는 **부모용과 watchdog용을 각각 따로** 엽니다. 서브셸이 상속한 fd는 부모와 **파일 오프셋을 공유**하므로 하나만 열면 양쪽이 서로 줄을 놓칩니다(`exec`를 두 번 하면 open file description이 둘이 되어 오프셋이 독립합니다).
  - watchdog은 매 tick 자기 fd에서 **가용한 줄을 bounded 루프로 드레인**합니다(상한 500줄 — 실측 근거는 어댑터 주석). 한 줄이라도 읽혔으면 활동이고, 마지막으로 읽은 완성된 줄이 heartbeat가 보여줄 줄입니다. `wc`·`tr` fork가 사라집니다. 상한·유휴 판정은 tick 수가 아니라 `date` 벽시계로 하므로 드레인이 밀려도 판정은 왜곡되지 않습니다.
  - 부모는 `wait` 복귀 **후** 자기 fd에서 tail(20줄)과 last-message를 한 번 읽어 변수에 담고, 타임아웃·조기 종료 보고는 그 변수만 씁니다. `[ -s <경로> ]` 같은 존재·크기 검사도 쓰지 않고 **읽어 온 값이 비었는지**로만 판단합니다.
  - **읽기 채널 open 실패는 시작 실패가 아닙니다.** 쓰기 채널(로그 생성·상태 스트림·마커)이 없으면 이번 실행을 정직하게 수행할 수 없어 조기 실패가 맞지만, 읽기 채널이 없으면 잃는 것은 관측·진단뿐이므로 기능 저하로 합류시킵니다 — 관측 fd 부재는 관측기 고장, 부모 쪽 fd 부재는 해당 진단 출력의 생략입니다.
- **활동 관측기 고장의 조건**: **로그 관측 fd를 확보하지 못한 경우** 하나입니다(도구 spawn 전 open 실패). 그때 유휴 판별을 끄고 유효 상한을 `min(해석된 절대 상한, RD_REVIEW_OBSERVER_FALLBACK_CAP)`으로 조입니다. 기준은 어댑터 시작 시점부터의 **총 경과**이며, 고장 시점부터 새로 재지 않습니다. 사용자가 지정한 더 짧은 상한은 절대 늘어나지 않습니다.
  - **크기 감소(truncation)·경로 소실은 더 이상 관측기 고장이 아닙니다.** 관측 기준이 「경로의 절대 크기」에서 「내 fd에서 새 바이트가 보이는가」로 바뀌었기 때문입니다. 외부의 truncate·unlink·경로 교체는 fd가 가리키는 inode를 바꾸지 못하므로 관측을 **훼손하지 못하고**(codex도 spawn 시 열린 자기 fd로 같은 inode에 계속 씁니다), 훼손이 가능한 유일한 방향인 「새 바이트가 보이지 않는」 쪽은 활동 없음과 구별할 필요가 없어 유휴 판정·절대 상한이 그대로 받습니다. 경로 사보타주는 이제 관측 문제가 아니라 **사후 로그 보존 실패**로만 나타납니다(`log-vanished-during-run` / `log-source-replaced`).
- **시계 점프를 보정합니다.** tick 간격이 `max(30초, TICK×5)`를 넘으면(시스템 절전·NTP 스텝 등으로 프로세스 자체가 멈춰 있었다는 뜻) 그 초과분을 총 경과·유휴 경과 양쪽 계산에서 제외합니다. 정지 구간 동안 codex도 함께 멈춰 있었으므로 그 구간을 유휴로 오판하지 않기 위함이며, 임계를 고정 5초가 아니라 30초 이상으로 둔 것은 부하로 인한 통상적인 tick 지연(수 초)까지 정지로 오판하지 않기 위함입니다.
- **로그 파일을 처음부터 만들지 못하면** 관측기 고장이 아니라 **시작 실패**입니다(`exit 1`). codex를 시작할 출력 대상 자체가 없으므로 fallback하지 않습니다.
- **보존 산출물**: `.codex_output.log`(codex 전체 출력)와 `.review_wait_status`(대기 상태 snapshot)는 정상·타임아웃·신호 종료 모든 경로에서 **삭제하지 않습니다.** 사후 관찰이 목적이며 `turn_metrics.tsv`와 같은 세션 아티팩트로 취급합니다. 다만 **소스 관리 대상은 아닙니다** — 리뷰어 입력 전문·CLI 세션 ID·홈 절대 경로·명령 출력이 담기므로 `.gitignore`로 추적에서 제외하고 로컬에만 남깁니다.
  - **산출물 수명 계약: 안정 이름은 실행 중에 존재하지 않습니다.** `.review_wait_status`는 진행 중에는 만들지 않고, codex process group 종료를 확인한 뒤 cleanup이 **1회 발행**합니다. 이 계약을 실제로 지키려면 발행만으로는 부족합니다 — 이전 턴이 발행한 안정 파일이 남아 있으면 이번 실행 중에도 그것이 현재 상태처럼 보이므로(안정 경로만 보는 headless 소비자는 이전 턴의 `log_path`·observer·보존 결과를 현재 실행 상태로 오인합니다), **codex spawn 전 안전한 시점에 이전 안정 파일(`.review_wait_status`·`.codex_output.log`)을 제거**합니다. 잃는 것은 「이번 실행 동안의 이전 산출물 열람」뿐이고(둘 다 이번 실행 종료 시 어차피 덮어쓰입니다), 얻는 것은 두 안정 이름의 존재가 곧 「이번 실행이 끝났다」를 뜻하는 단일 계약입니다. 진행 중 갱신은 `mktemp` 스트림 `.review_wait_status.XXXXXX`에만 하며, 각 갱신은 구분선으로 시작하는 **완전한 snapshot 블록**을 append합니다(발행 시 마지막 블록만 씁니다). 진행 가시성은 stderr heartbeat가 담당하고, heartbeat는 codex 로그 경로와 **상태 스트림의 실제 경로**를 함께 냅니다.
  - **진행 중 쓰기는 경로가 아니라 fd로 합니다.** 세션 디렉토리는 실행 중인 codex가 쓸 수 있습니다. 예측 가능한 규칙(`.review_wait_status.tmp.$$` — background codex에서 `$PPID`가 곧 어댑터 PID)은 codex가 계산할 수 있고, `mktemp`로 무작위화해도 codex는 세션 디렉터리를 **열거**해 이름을 찾을 수 있습니다. 그 자리에 세션 밖 파일 symlink를 심으면 `>` 리다이렉션이 링크를 따라가 **sandbox 밖에서 호출자 권한으로** 그 파일을 truncate하는 confused-deputy 경로가 됩니다. 그래서 스트림은 codex spawn **전에** 배타 `mktemp`(권한 `600`)로 만들고 그 시점에 append fd를 열어, 이후 모든 갱신을 그 fd로만 씁니다 — 경로를 다시 해석하지 않으므로 심어 둔 symlink가 무해해집니다(codex 자식에게는 이 fd들을 닫아 전달합니다).
  - **안정 이름 rename은 경쟁자가 없을 때만 합니다.** 검사(`-L`/`-d`)·삭제·`mv`는 셸에서 하나의 원자 연산이 될 수 없습니다. 진행 중에 매 갱신마다 rename하면 codex가 그 이름을 외부 디렉터리 symlink로 **타이트한 루프로 계속 재생성**해 창을 반복 공략할 수 있고, 한 번만 이겨도 그 교체분이 세션 밖으로 나갑니다("한 번 미리 배치"가 아니라 반복 공략입니다). codex process group 종료를 확인한 뒤 발행하면 그 창을 공략할 주체가 없어 경쟁이 **구조적으로 사라집니다.** 발행 시에도 목적지가 symlink면 링크째 제거한 뒤 교체하고 실제 디렉터리면 교체를 포기하며(`mv`는 목적지가 디렉터리면 그 **안으로** 옮깁니다), 발행 실패는 삼키지 않고 스트림 경로와 함께 stderr로 알립니다. 그룹이 아직 살아 있으면 발행하지 않고 그 사실을 알립니다(`log_preserved_reason: codex-group-alive`).
  - **로그 최종 이동도 process group 정리 후에, 결과를 확인한 뒤에만 성공으로 기록합니다.** `mv ... || true` 뒤에 무조건 `log_preserved: yes`를 적으면 I/O·권한 오류로 안정 경로에 로그가 없어도 보존 성공으로 보고합니다. 기대 형태(안정 경로가 symlink가 아닌 정규 파일이고 원본이 사라짐)를 확인한 경우에만 `yes`입니다. 실패하면 **원본이 실제로 남아 있는 경우에만** `log_preserved_reason: log-move-failed` / `log_path_recovery: <임시 경로>`로 회수 경로를 남기고, 남아 있지 않으면 `log-move-failed-source-lost`로 회수 불가를 밝힙니다(존재하지 않는 경로를 "회수 가능"으로 보고하지 않습니다).
  - **소스 변조 예외**: codex는 무작위 `.codex_output.*` 이름을 열거로 찾아 그 경로를 세션 밖 **정규 파일** symlink로 바꿀 수 있습니다. 그러면 `[ -f ]`가 링크를 따라 참이 되고 `mv`는 symlink 자체를 안정 경로로 옮겨 **남의 파일을 codex 출력이라고 보고**하게 됩니다. 그래서 이동 전에 소스가 symlink가 아닌 정규 파일인지 확인하고, symlink면 옮기지 않고 링크만 제거한 뒤 `log_preserved_reason: log-source-replaced`로 보존 실패를 알립니다(회수 경로는 적지 않습니다). 안정 경로에 symlink가 들어앉은 경우에도 남기지 않습니다.
  - **소실 예외**: 실행 중 로그 경로가 사라진 경우(관측 자체는 fd로 계속되므로 훼손되는 것은 보존뿐입니다)에는 옮길 원본이 없어 보존할 수 없습니다. 이때는 `log_preserved: no` / `log_preserved_reason: log-vanished-during-run` / `log_path_final: (없음)` 세 필드와 stderr 알림으로 보존 실패를 명시적으로 보고하며, 복구 설계는 두지 않습니다.
- 타임아웃(124)뿐 아니라 **턴 완료 전 조기 종료(exit 1)에서도** codex 로그의 최근 tail(20줄)을 stderr로 출력합니다 — codex가 시작 직후 설정 오류 등으로 죽으면 그 사유가 last-message 파일이 아니라 로그에만 남기 때문입니다. 그 tail은 **spawn 전에 열어 둔 fd에서 읽은 값**이며 경로를 다시 열지 않습니다(타임아웃 보고의 5줄도 같은 값에서 잘라 냅니다).
- cleanup 시 watchdog reap, 열어 둔 fd 전부 닫기, 마커 파일 제거를 수행합니다.

### 턴 완료 판정 계약 (SESSION 단일 권위)

완료 판정 조건은 **세 가지 모두 충족**이어야 합니다.

1. 턴 파일 존재
2. SESSION `Current Owner` ∈ `{Author, User}` (enum 긍정 조건 — 부정 조건 금지)
3. SESSION `Status` ∈ `{awaiting-author, awaiting-user}`

**CHECKPOINT.md는 리뷰어 산문 전용**입니다 — Summary / Agreed Points / Open Issues / Questions / Suggested Next Owner 섹션은 리뷰 기록과 종결성 판정(`is_review_session_resolved`의 Open Issues 확인)에 사용되며, 어댑터의 턴 완료 판정에는 소비되지 않습니다. 기계 판정 필드(Status·Current Owner·Turn Limit·Branch Context)는 SESSION.md가 유일 권위입니다.

## diff-review iteration 중 commit (review-gate-iteration-commit)

final-diff-review 진행 중 reviewer 가 코드 수정을 요청하면, author 는 작업 브랜치(fr 브랜치, fr 브랜치를 쓰지 않으면 기본 브랜치) 에 수정을 **그대로 commit** 합니다 (iteration commit). 수정이 HEAD 에 반영되어야 reviewer 가 다음 턴에서 확인할 수 있습니다.

- author: 수정 commit → 새 author 턴 파일 작성 → `run_review_turn.sh` 실행(상태는 스크립트가 넘긴다).
- reviewer: `run_review_turn.sh` 가 갱신된 target 을 재검토합니다 (아래 재snapshot 계약).
- 미검증 archive/merge 의 최종 차단은 `archive.sh` 의 종결 마커 재검증이 담당합니다(마커 부재·malformed 포함 fail-closed). iteration commit 허용이 이 안전장치를 약화하지 않습니다.

### reviewer 턴마다의 `review-head-oid` 재snapshot (계약)

다회차 리뷰가 정상 경로이므로, **head 는 reviewer 턴마다 다시 snapshot 되고 base 는 불변**입니다. 단, 사용자가 검토 대상 head 를 명시한 세션(`review-head-policy: pinned`)은 예외입니다 — 아래 정책 절을 보십시오.

| 값 | 생성 | 갱신 |
|---|---|---|
| `review-base-oid` | 세션 생성 시 base 판정 우선순위로 1회 | **하지 않습니다 (불변)** |
| `review-head-oid` | 세션 생성 시 `HEAD^{commit}` | **reviewer 턴 dispatch 직전마다** 현재 `HEAD^{commit}` 으로 다시 snapshot |

- base 를 함께 갱신하지 않는 이유: 리뷰 도중 기본 브랜치가 전진할 때 base 가 따라 움직이면 **이미 리뷰된 변경분이 조용히 diff 에서 빠집니다.** 리뷰 대상은 작업 전체이지 마지막 턴의 증분이 아닙니다.
- 갱신 주체는 `run_review_turn.sh` 이고, author 턴은 갱신하지 않습니다. `review-base-oid`·`review-head-oid` 가 **둘 다 있는 diff-review 세션에서만** 갱신합니다 — 두 OID 가 없는 세션(위치 인자를 OID 로 해석할 수 없었던 세션, 이 계약 이전의 legacy 세션) 은 건드리지 않습니다.
- 새 head 가 base 의 후손이 아니면(`amend`·`reset` 등으로 계보가 끊긴 경우) 판정 불가이므로 갱신하지 않고 실패합니다.
- **base 와 새 head 사이에 실제 변경이 없으면 갱신하지 않고 실패합니다.** 조상 관계와 OID 상이만으로는 부족합니다 — iteration 중 변경이 완전히 revert 되면 OID 는 달라도 트리가 같아 diff 가 비어 있습니다. 판정은 `git diff --quiet <base>..<head>` 의 **세 값**(0=차이 없음 → 차단, 1=차이 있음 → 진행, 그 밖=git 오류 → 판정 불가로 차단)으로 합니다.
- **원자성**: `review-head-oid` 와 `Review Target` 은 한 번에 교체됩니다. ① OID resolve·계보 검증을 먼저 전부 끝내고 ② SESSION 전체를 같은 디렉터리의 임시 파일에 렌더링한 뒤 ③ `mv` 로 교체하고 그 종료 상태를 확인하며 ④ 교체가 성공한 뒤에야 어댑터 호출·턴 파일 생성으로 넘어갑니다. 1~3 중 어디서 실패해도 기존 SESSION 을 그대로 두고 턴을 시작하지 않습니다. 한쪽만 바뀐 SESSION 으로 reviewer 가 dispatch 되면 "기록된 OID 와 reviewer 가 읽은 diff 가 다름" 이라는, 이 계약이 막으려는 상태가 그대로 생깁니다.
- 기계 판독 권위는 `SESSION.md` 의 `## Branch Context` 에 있는 `- review-base-oid:` / `- review-head-oid:` 두 줄입니다. **`Review Target` 문자열을 파싱하지 않습니다** — 파싱 계약을 두면 표현이 바뀔 때마다 깨집니다.
- **종결 마커(`rd review seal`) 의 권위는 마지막 reviewer 턴의 snapshot 입니다.** 「이의 없음」을 낸 그 턴이 실제로 본 head 가 `review-head-oid` 이므로, 그 뒤에 보호 경로를 고치면 seal 이 거부합니다 — 재리뷰 없이 봉인할 방법이 없습니다. fr 모드에서 이 대조의 비교 단위는 전체 트리가 아니라 fr 변경 경로의 한정 해시(`fr-changes-hash`)입니다.

### head 갱신 정책 (`review-head-policy`)

`## Branch Context` 의 `- review-head-policy: auto|pinned` 가 위 재snapshot 을 할지 정합니다.

| 값 | 언제 붙는가 | 동작 |
|---|---|---|
| `auto` | 기본. `--base <ref>` 세션, 그리고 위치 인자의 **오른쪽이 문자 그대로 `HEAD`** 인 세션(예: `git diff main...HEAD`) | 위 재snapshot 계약대로 reviewer 턴마다 갱신 |
| `pinned` | 위치 인자의 오른쪽이 `HEAD` 가 **아닌** ref·OID 인 세션(예: `git diff main..branch-B`) | 갱신하지 않습니다. 지정된 head 를 그대로 유지합니다 |

- **검증 단위는 「snapshot 묶음」입니다** — `review-base-oid`·`review-head-oid`·`review-head-policy`·`Review Target` 네 값을 한 묶음으로 봅니다. 아래 세 상태는 SESSION 을 바꾸지 않고 어댑터를 부르지 않은 채 중단합니다: ① 두 OID 중 한쪽만 있음(legacy 가 아니라 손상 — seal 도 같이 막습니다) ② raw 필드가 저장소 native full OID 가 아님(이동 ref·축약 OID 는 reviewer 시점과 seal 시점 사이에 대상이 다시 움직입니다 — seal 도 같이 막습니다) ③ `pinned` 세션의 `Review Target` 이 `git diff <resolved-base>..<resolved-head>` 와 다름. `auto` 는 target 을 원자적으로 재렌더링하므로 ③ 이 필요 없습니다 — 갱신 자체가 결속입니다.
- **정책은 갱신 여부만 가릅니다.** 기록된 base/head 의 resolve·조상 관계·비어 있지 않은 diff 검증은 `auto`·`pinned` 양쪽 모두 받으며, 검증 대상 head 만 다릅니다(`auto` 는 현재 `HEAD`, `pinned` 은 세션에 기록된 head). 검증에 실패하면 SESSION 을 바꾸지 않고 어댑터를 부르지 않은 채 중단합니다 — 그러지 않으면 기록 OID 가 더 이상 resolve 되지 않는 세션이 reviewer dispatch 까지 가서, 성공한 리뷰 턴처럼 보이는 결과가 나옵니다.
- 판정 기준은 OID 비교가 아니라 **ref 문자열**입니다. 생성 시점에 두 OID 가 우연히 같더라도 그 뒤 HEAD 가 전진하면 사용자가 지정한 대상이 조용히 바뀌므로, 적힌 표현의 의미를 보존합니다.
- `pinned` 세션에는 **리뷰 도중의 iteration commit 이 반영되지 않습니다.** 세션 생성 시와 reviewer 턴마다 그 사실과 대안(`diff --base <ref>` 또는 `diff "git diff <base>..HEAD"`)을 알립니다.
- 필드가 없는 기존 세션은 `auto` 로 봅니다(하위호환). `auto`·`pinned` 가 아닌 값은 판정 불가이므로 턴을 시작하지 않습니다.

### archive precheck 의 판정 대상 commit

`archive.sh` 의 `archive_review_precheck` 는 **세션 디렉터리(`handoffs/`) 를 더 이상 읽지 않습니다.** 검증 입력은 세 가지이고, 셋 다 **하나의 판정 대상 commit** 에서 읽습니다.

| 검증 입력 | 읽는 곳 |
|---|---|
| task-state 의 `review-session` 포인터 | `git show <판정 대상>:rd-workflow-workspace/.lifecycle/task-state` |
| 포인터가 가리키는 `<session-id>.seal` 마커 | `git show <판정 대상>:rd-workflow-workspace/.lifecycle/review-seals/<session-id>.seal` |
| 현재 보호 트리 해시 (마커의 `tree-hash` 와 비교) | `git ls-tree` 로 계산 (워크플로 기록 경로 제외) |

보호 트리 해시는 submodule 을 두 가지 방식으로 다룹니다.

- **gitlink 는 내용 ID 로 셉니다.** 해시는 gitlink 의 커밋 OID 가 아니라 그 커밋의 트리 내용으로 계산합니다. submodule 안에서 같은 내용을 다른 커밋으로 옮기면(머지 커밋 등) 해시가 변하지 않습니다. 내용이 바뀌면 해시가 바뀝니다. 그 체크아웃에 커밋 객체가 없으면 같은 저장소의 다른 worktree 가 가진 submodule 객체로 계산합니다. 어디에도 없을 때만 `commit:<OID>` 로 대신합니다.
- **submodule 포인터가 바뀐 구간은 리뷰 대상 형식과 완전성을 검사합니다.** 리뷰 대상은 안쪽 변경까지 보이는 `git diff --submodule=diff` 형식으로 냅니다. `prepare_review_pipeline.sh`, `run_review_turn.sh`, `rd review seal` 은 리뷰 입력에 안쪽 파일의 머리줄이 모두 있는지 대조합니다. 하나라도 빠지거나 객체를 읽을 수 없으면 세션을 만들지 않고 seal 을 거부합니다.

판정 대상 commit 은 모드에 따라 정해집니다.

| 모드 | 판정 대상 commit | 근거 |
|---|---|---|
| fr | `<fr-branch>^{commit}` (fr branch tip) | 기존 main 워킹트리 비의존 계약을 그대로 보존합니다 |
| no-fr | 현재 `HEAD^{commit}` (clean 검사 통과 후) | 병합할 다른 브랜치가 없습니다 |

- 따라서 "마커와 task-state 를 fr branch 에 commit → 작업 worktree 에서 `archive.sh`" 표준 흐름이 force-skip 없이 통과합니다. 세션 본문을 커밋하지 않는 프로젝트도 **마커만 커밋하면** 통과합니다.
- **마커는 커밋되어야 효력이 생깁니다.** 워킹트리에만 있는 seal 로는 발행하지 못합니다.
- fr 브랜치 **이름만** 예외입니다. 그것은 판정 입력이 아니라 판정 대상을 **찾는** 값이므로 워킹트리 task-state 또는 `archive.sh --fr-branch` 에서 옵니다. 그 이름이 가리키는 ref 가 없으면 차단합니다.
- 마커 검증은 strict 입니다 — 파일 존재 / `schema` 지원 / 필수 필드 / 파일명과 내부 `session-id` 일치 / 포인터와 일치 / `review-type=diff-review` / `branch-mode`·`fr-branch` 일치 / `verified` 값 / `tree-hash` 일치 / 해시 계산 성공. 부재·문법 오류·의미 불일치·해시 불일치가 각각 다른 메시지로 나옵니다.
- `rd review seal` 은 보호 트리 해시를 계산하기 전에 `reviewer_runs.tsv` 를 대조합니다. 거부 사유는 아래 표와 같습니다. `run-missing` 과 「실행 기록 없음」 형태의 `reason-unproven` 에는 수동 fallback 안내가 붙습니다.

| 사유 | 거부 조건 | 조치 |
|---|---|---|
| `run-missing` | 유효한 실행 기록이 0건입니다 (Closure Reason 과 상관없습니다) | 리뷰어 턴을 `run_review_turn.sh` 로 실행합니다 |
| `reason-invalid` | Closure Reason 이 `reviewer-no-objection`·`user-override` 도 비어 있음도 아닙니다 | 값을 고치거나 비웁니다 |
| `reason-unproven` | 비어 있음·`reviewer-no-objection` 인데 마지막 리뷰어 턴의 기록이 이의 없음·`head` 일치를 증명하지 않습니다 | 리뷰어 턴을 다시 받아 이의 없음을 받습니다. 다시 받는 명령은 seal 이 세션 상태에 맞춰 출력합니다(수렴한 `awaiting-user` 는 Author 턴 뒤 `--reopen "<사유>"`, head 가 고정된 뒤 코드가 바뀐 세션과 `closed` 세션은 새 세션). 재리뷰가 `awaiting-author` 로 끝나면 Author 턴을 쓰고 옵션 없이 `run_review_turn.sh` 로 잇습니다. 미해결 이의가 남은 `awaiting-user` 로 멈추면 사람이 정한 뒤 결정을 반영한 Author 턴을 쓰고 `--decision "<사용자 결정>"` 으로 잇거나 `--override "<결정한 사람> — <그 사람이 한 말>"` 로 종결합니다 |
| `override-basis-missing` | `user-override` 인데 `근거:` 줄이 없거나 내용이 비었습니다 | 손으로 넣은 `user-override` 줄을 지운 뒤 `reason-unproven` 행과 같은 방법으로 리뷰어 턴을 다시 받고 이어 갑니다. 근거 줄은 `--override` 가 씁니다 |

- 봉인에 성공하면 마커에 `closure-reason=<값>` 줄을 남깁니다. 선택 필드입니다.
- `verified=legacy-unverified` 마커로 통과할 때는 `archive.sh` 와 `rd task status` **양쪽**이 매번 경고를 냅니다 (리뷰 당시 트리를 증명하지 않는 마커이므로).
- 발행 순서는 `PUBLISH.md` 의 「`아카이브 보류` — 리뷰 종결과 발행 사이」 절에 있습니다: **리뷰 종결 → seal → 상태 전이 → 기록 커밋 → 발행.**

### seal 뒤 기본 브랜치 병합

fr 모드 seal 은 전체 보호 트리가 아니라 **fr 브랜치가 바꾼 경로**를 보호합니다. 마커의 선택 필드 `fr-changes-hash` 가 그 범위를 담고, `tree-hash` 는 지금처럼 전체 보호 트리 해시로 남습니다 (마커 schema 는 `1` 그대로입니다).

- **보호 범위**: `fr-changes-hash` 는 기본 쪽 commit 과 대상 commit 의 merge-base 이후 대상 commit 이 바꾼 경로와 그 결과 내용을 해시합니다. 워크플로 기록 경로와, 내용이 같은 커밋으로 옮긴 gitlink 는 뺍니다.
- **판정**: 마커가 `branch-mode=fr` 이고 `fr-changes-hash` 가 있으면 검증은 이 값만 비교하고 `tree-hash` 는 보지 않습니다. 필드가 없는 마커(옛 마커, 전체 기준 봉인)는 종전대로 `tree-hash` 를 전체 보호 트리 해시와 비교합니다.
- **결과**: main 이 fr 이 바꾸지 않은 경로만 바꾼 병합은 seal 을 유지합니다. fr 이 바꾼 경로의 내용이 달라지면 병합 방식과 상관없이 불일치로 막습니다.
- **계산 불가**: 한정 해시를 계산할 수 없으면 `hash-error` 로 차단하고 전체 해시로 내려가지 않습니다. seal 은 예외로, 기본 브랜치를 정할 수 없으면 `fr-changes-hash` 없이 전체 트리 기준으로 봉인하고 stderr 에 알립니다. 이 seal 은 main 병합 뒤 무효가 됩니다.

#### 병합 위치

- **충돌이 없으면** fr 브랜치에 main 을 병합하지 않습니다. `archive.sh` 가 기본 브랜치 쪽에서 `--no-ff` 로 병합하고, 그 병합은 위 한정 해시로 통과합니다.
- **fast-forward 병합은 발행하지 않습니다.** 한정 해시 마커는 기본 쪽 기준점이 있어야 리뷰 범위를 정합니다. 사람이 main 을 fr tip 으로 fast-forward 하면 기준점이 fr tip 자신이라 범위를 정할 수 없고, `archive.sh` 는 `hash-error` 로 막습니다. main 의 병합을 되돌리고 `archive.sh` 가 병합하게 합니다. 필드 없는 마커는 이 제한을 받지 않습니다.
- **재실행의 기준점**: 앞선 실행이 병합한 뒤 push 에서 멈췄다면 fr tip 은 이미 HEAD 의 조상입니다. 이때 `archive_review_precheck` 는 `archive_baseline_commit` 으로 병합 커밋 M 을 찾아 **M^1**(병합 직전의 기본 쪽)을 기준점으로 씁니다. 기준선이 fr tip 자신(fast-forward)이거나 찾지 못하면 기준점이 없습니다.

#### 코드 충돌

충돌을 풀기 위한 fr 브랜치의 main 병합은 허용됩니다. 그 병합은 리뷰하지 않은 코드를 만들므로 **재검증, 새 final diff review, 재seal** 이 따릅니다. 충돌은 두 경로로 드러납니다.

| 경로 | 시점 | `archive.sh` 동작 |
|---|---|---|
| 사전 감지 | 병합 전. fr 이 아직 HEAD 에 합쳐지지 않았음 | `git merge-tree --write-tree` 로 충돌을 미리 확인합니다. 자동 해소 대상 네 파일(`CURRENT_TASK.md`, `stage_metrics.tsv`, `FUTURE_REQUESTS.md`, `review-seals/verify-evidence`) 밖에 충돌이 있으면 main 을 바꾸지 않고 exit 1 로 멈춥니다. |
| 손 병합 거부 | 병합 후. 이미 「이미 merge 됨」 경로이고 사람이 기본 체크아웃에서 병합 커밋을 만들었음 | 기준선 병합 커밋 M 을 `M^1`·`M^2` 의 자동 병합 결과와 비교합니다. 기록 경로 밖에서 충돌이 있었거나 결과 트리가 다르면 발행하지 않습니다. 이번 실행이 직접 만든 병합은 검사하지 않습니다. |

- **사전 감지 후 순서**: 출력 안내를 작업 worktree 에서 따릅니다.
  1. `rd task set-status "구현 중"`
  2. `git merge <기본 브랜치>` 로 충돌을 풀고 커밋합니다.
  3. `rd task set-status "검증 중"` 후 검증하고 `verify_record.sh -- <검증 명령>` 을 다시 돌립니다.
  4. `rd task set-status "diff review 대기"` 후 새 final diff review 세션을 종결합니다.
  5. `rd review seal <새 세션>` → `set-status "아카이브 보류"` → 기록 커밋 → 다시 발행합니다.
- **손 병합이 이미 커밋된 뒤의 순서**: 먼저 기본 체크아웃에서 `git reset --keep <M^1 OID>` 로 손 병합을 되돌립니다. 되돌리기 전에 `git log --oneline <M^1 OID>..HEAD` 로 되돌릴 커밋이 이 병합과 archive 정리 커밋뿐인지 확인합니다. 이 검사는 Step 6 push 보다 앞서므로 손 병합 커밋은 아직 원격에 없고, 되돌려도 원격에 영향이 없습니다. 이후는 사전 감지 때의 1~5단계와 같습니다. `archive.sh` 는 이 명령을 실행하지 않고 안내만 합니다.
- 두 안내가 막는 이유: 충돌을 사람이 푼 결과는 seal 이 보호하는 경로의 내용을 바꿀 수 있고, 한정 해시는 그 변경을 리뷰하지 않은 채 통과시키지 않습니다.
- git 2.38 미만처럼 `merge-tree --write-tree` 를 쓸 수 없으면 사전 감지는 경고만 내고 병합으로 넘어갑니다. 손 병합 거부는 판정 불가로 보고 발행하지 않습니다.

## 종료 규칙

아래 중 하나면 `awaiting-user`로 전환합니다.

1. 최신 Reviewer 턴이 `이의 없음`을 명시했다. 후보가 둘 이상이면 이 전환 뒤 남은 후보의 확인 턴이 이어질 수 있고, 종결인지는 `rd review converged` 가 정한다(「리뷰어 선택과 순환」)
2. 요구사항·범위가 바뀌는 선택(사람의 우선순위 결정 포함)이 필요하다. 결함인지 아닌지에 대한 이견은 여기에 들지 않는다
3. 총 턴 수가 턴 한도(기본 20)에 도달했다

`awaiting-user` 전환 시:

- `SESSION.md`의 `Status`를 `awaiting-user`로 바꿉니다
- `Current Owner`를 `User`로 바꿉니다
- `CHECKPOINT.md`에 현재 결론과 남은 쟁점을 적습니다
- `USER_ACTION.md`에 사용자 질문을 남깁니다. 미해결 항목이 있으면 항목 번호마다 사람이 고를 선택지를 적습니다

## 리뷰 요약 report

리뷰 세션이 종료(`awaiting-user` 또는 `closed`)되면, 요약 report를 작성한다.

저장 위치: `rd-workflow-workspace/reports/reviews/YYYY-MM-DD-HHMM-작업명-<review종류>.md`

review종류: `spec-plan-review`, `diff-review`, `project-context-review`

형식:

```markdown
# [Review 종류] 요약

- 일시: YYYY-MM-DD HH:MM
- 세션: rd-workflow-workspace/handoffs/review_pipeline/<session-id>/
- 대상: [검토 대상 파일/경로]

## 주요 쟁점
1. [쟁점] — Author: [입장] / Reviewer: [입장]

## 결론
1. [합의 내용과 근거]

## 미해결 쟁점
[CHECKPOINT Open Issues 를 그대로 옮긴다. 없으면 `- 없음`]

## 반영 내역
- [변경한 내용]
```

## Branch Context schema (fr-branch-tag-lifecycle FR 도입)

Review pipeline session의 `SESSION.md`는 `## Branch Context` 섹션에 5필드를 보존한다:

```
## Branch Context
- fr-branch: fr/{slug} | null | main
- worktree-path: {absolute-path} | null
- short-title: {slug} | unknown
- lifecycle-stage: spec-review | plan-review | implementing | validating | archive-pending | archived
- remote-mode: remote | local-only
```

diff-review 세션은 여기에 **reviewed OID 두 줄**을 덧붙입니다. 두 값을 다 resolve 한 세션에만 붙으므로, 없는 세션은 일반 `rd review seal` 로 봉인할 수 없고 `--legacy-unverified` 경로로만 갑니다.

```
- review-base-oid: {full OID}
- review-head-oid: {full OID}
- review-head-policy: auto|pinned
```

모든 리뷰 종류의 세션은 작업 AI 를 `- author-tool: claude|codex|gemini` 한 줄로도 적습니다(`prepare_review_pipeline.sh`). 리뷰어 후보에서 작업 AI 와 같은 계열을 빼는 데 쓰며, 없는 옛 세션은 실행할 때 판별합니다. 5필드 strict 검증의 대상은 아닙니다.

- 이 두 줄이 리뷰 대상의 **기계 판독 권위**입니다. `Review Target` 문자열은 사람이 읽는 표현이며 파싱 대상이 아닙니다.
- OID 길이를 하드코딩하지 않습니다. 값은 언제나 `git rev-parse --verify <입력>^{commit}` 이 돌려준 **저장소 native full OID** 이며(SHA-256 object-format 저장소를 배제하지 않기 위함), 형식 검증도 같은 명령의 성공 여부로 합니다.
- `review-head-oid` 는 reviewer 턴마다 갱신됩니다 (위 재snapshot 계약). 단 `review-head-policy: pinned` 세션은 갱신하지 않습니다 (위 정책 절).
- 5필드 strict 검증(`validate_branch_context`) 의 대상은 그대로 위 5필드이며, 이 두 줄은 추가 정보입니다.

### Producer / Consumer
- **Producer**: `rd-workflow/scripts/prepare_review_pipeline.sh` — session 생성 시 자동 채움.
- **Consumer**: `rd-workflow/scripts/review_common.sh`의 `validate_branch_context()` — `run_review_turn.sh`가 adapter 호출 직전에 strict 검증.

### 검증 정책
- 5필드 모두 strict parse — 라벨/값 누락 시 hard error.
- `fr-branch` (null/main 외) → `git rev-parse --verify` 검증, 미존재 시 hard error.
- `worktree-path` (null/main 외) → 디렉토리 존재 검증, 미존재 시 hard error.
- `short-title` / `remote-mode` → 현재 상태와 비교, 불일치 시 informational warning.
- `## Branch Context` 섹션 부재 = legacy session → warning + skip (grandfathering).

## 수동 fallback

Claude가 CLI를 실행할 수 없을 때만 `rd-workflow/docs/prompts/manual/` 안의 프롬프트를 사용합니다.

- 시작: `review_pipeline_start_manual.md`
- 이어가기: `review_pipeline_continue_manual.md`
- 수동으로 쓴 리뷰어 턴은 실행 기록을 남기지 않습니다. 수동으로만 리뷰한 final diff 세션은 `rd review seal` 이 거부하며, 발행은 `archive.sh --force-skip-review-check <사유>`(audit 기록)로 합니다.

## 관련 스크립트

- `rd-workflow/scripts/prepare_review_pipeline.sh`
- `rd-workflow/scripts/init_review_pipeline.sh`
- `rd-workflow/scripts/run_review_turn.sh`
- `rd-workflow/scripts/review_common.sh`
- `rd-workflow/scripts/adapter_codex.sh`
- `rd-workflow/scripts/adapter_claude.sh`
- `rd-workflow/scripts/adapter_agy.sh` — Gemini 계열 리뷰어(Antigravity CLI `agy`) 어댑터
- `rd-workflow/scripts/rd` — `review seal` (종결 마커 생성), `task set-base` (base-commit 설정)

## 리뷰 도구 설정

설정 파일: `rd-workflow/config/review-tools.json`

예제를 복사해서 시작:

```bash
cp rd-workflow/config/review-tools.json.example rd-workflow/config/review-tools.json
```

주요 설정:

| 키 | 설명 | 기본값 |
|----|------|--------|
| `default_priority` | 도구 우선순위 | 예시 파일은 `["codex", "agy", "claude"]`, 설정 파일이 없으면 내장 `codex → claude` |
| `tools.<name>.bin` | 바이너리 경로 (`null`이면 PATH 탐색) | `null` |
| `tools.<name>.self_review_warning` | 셀프 리뷰 경고 표시 — 자기 리뷰 턴이면 도구와 상관없이 `run_review_turn.sh` 가 터미널 경고와 턴 파일 첫 줄 `Self-Review Notice` 를 넣는다 | `true` |
| `tools.<name>.self_review_policy` | self-review 정책 `block`(기본,차단) / `warn`(경고 후 통과) / `off`(무음 통과) | `block` |
| `overrides.<type>.priority` | 리뷰 타입별 우선순위 오버라이드 | - |

`REVIEW_TOOLS_CONFIG` 환경변수로 설정 파일 경로를 override할 수 있다.

모델·effort 는 `rd-workflow/config/models.json` 에서 고치고 `bash rd-workflow/scripts/model_select.sh show review` 로 확인합니다. 병렬 첫 리뷰 턴의 자리는 같은 파일의 `parallel_review` 칸이고 `bash rd-workflow/scripts/model_select.sh show parallel` 로 확인합니다.
`models.json` 은 `rd-workflow/config/models.json.example` 을 복사해 만들고, 경로는 `RD_MODELS_CONFIG` 환경변수로 바꿀 수 있습니다.
칸과 우선순위는 `rd-workflow/docs/guides/config_reference.md` 「models.json」 절을 따릅니다.
리뷰 턴은 도구마다 어댑터 실행 직전에 stderr 로 실행 줄을 냅니다.

```
리뷰 도구: <도구> / 모델 요청: <값|none> (source: <단계> · <위치>) / effort 시도: <값|none> (source: <단계> · <위치>)
```

`<위치>` 는 값을 고른 곳(`env:<변수>`·`file:<경로>#<칸>`·`cli-default`)입니다.

리뷰 턴은 이 줄 바로 뒤에 어느 규칙이 모델·effort 를 정했는지도 stderr 로 냅니다.

```
리뷰어 모델·effort: <도구> <모델|none>/<effort|none> — 근거: <근거>
```

`<근거>` 는 `rules[N] (조건 요약)`·`small_task_effort`·`review_types`·`tool-default`·`cli-default` 중 하나입니다. 모델과 effort 의 근거가 다르면 `모델 <근거>, effort <근거>` 로 적습니다. 규칙(`review.<도구>.rules`)의 칸·조건·고르는 순서는 `rd-workflow/docs/guides/config_reference.md` 「models.json」 절에 있습니다.

### 턴 계측 (turn_metrics.tsv)

`run_review_turn.sh` 는 리뷰어 턴마다 세션 디렉토리의 `turn_metrics.tsv` 에
`turn / review_type / tool / effort / prompt_bytes / target_bytes / start_epoch / end_epoch / wall_seconds / status(ok|timeout|fail) / model / tokens` 에 선택·결과 열 12개(`author_tool / model_basis / effort_basis / tier / changed_lines / changed_files / content_kind / target_sig / verdict / blocking_n / memo_n / banned_n`)를 이어 붙인 24열을 append 한다.
`effort` 는 이번 호출에 요청한 effort 이고(Claude 포함, 넘기지 않았으면 `none`), `model` 은 어댑터 로그에서 관측한 실제 모델이다(관측하지 못하면 `unknown`).
`tokens` 는 리뷰 도구 토큰이다(Codex 는 로그의 `tokens used` 값, Claude 는 마지막 `result` 이벤트 `usage` 네 값의 합). 실제 모델과 같은 로그 확인 조건일 때만 읽고, 못 읽으면 `-` 이다.
리뷰어 턴이 새로 만드는 파일은 24열 헤더로 시작한다. 이미 있는 파일은 헤더를 바꾸지 않는다. 첫 줄이 `\tbanned_n` 으로 끝나면 24열, `\ttokens` 로 끝나면 12열, `\tmodel` 로 끝나면 11열, 그 밖(10열 헤더, 계측 확장 이전 세션)이면 10열 행을 이어 쓴다. 그래서 `status` 는 마지막 열이 아니라 10번째 열로 읽는다.
`status` 는 어댑터 프로세스 종료 상태(0→ok, 124→timeout, 그 외→fail)이며 턴 최종 유효성과는 별개다.
새 열의 값: `author_tool` 은 작업 AI, `model_basis`·`effort_basis` 는 「리뷰어 모델·effort」 줄의 근거, `tier` 는 작업 등급(`standard`·`full`), `changed_lines`·`changed_files` 는 diff 크기(spec/plan review 는 `-`), `content_kind` 는 `docs-only`·`code`, `target_sig` 는 대상 서명, `verdict` 는 `no-objection`·`objection`·`user-question`·`fail`, `blocking_n` 은 턴 뒤 Open Issues 항목 수, `memo_n` 은 `메모:` 줄 수, `banned_n` 은 앞 Author 턴의 `금지 범주` 응답 수다.

리뷰 세션이 종결될 때(확인 턴까지 끝나 남은 후보가 없는 `awaiting-user` 수렴, 또는 `closed`) `rd-workflow-workspace/reports/review-metrics/<세션 폴더 이름>.tsv` 를 쓴다. 세션마다 파일이 하나라 병렬 worktree 가 같은 파일에 쓰지 않는다. 같은 세션을 다시 열면 덮어쓰고, 기록 커밋에 함께 들어간다. `kind` 열로 행을 가른다: `turn` 행은 `turn_metrics.tsv` 의 24열(토큰·시간 포함), `finding` 행은 `turn`·`tool`·`model`·`effort`·이의 번호·결말이고 결말은 `수용`·`반박`·`보류`·`범위 밖`·`금지 범주`·`재제기`·`판정(<값>)`·`미응답`(뜻을 못 읽으면 `미분류`)이며 그 이의에 대한 마지막 Author 응답 줄 `- F<n> — <말>` 에서 읽는다. 쓰기 실패는 경고만 하고 리뷰를 막지 않는다. 집계·보고 명령은 아직 없고 저장만 한다.
기록 실패는 턴 실행을 막지 않는다(fail-open — 시간 원천 실패 포함). 단, 기록 실패는 stderr 에 `⚠️ turn metric ...` 경고로 표시되므로, 파일 부재는 계측 도입 이전 세션이거나 **기록 실패**(실행 stderr 의 경고로 구분)일 수 있다.
턴 완료 시 stdout `turn time: <N>s` 와 stderr `turn time: <N>s (status: <s>) / 실제 모델: <관측값> / 실제 effort: <관측값>` 로도 표시된다.
Reviewer 턴이 끝나면 stderr 에 `리뷰 비용: 누적 <N>턴 · 세션 경과 <시간> · 리뷰 도구 <시간> · 토큰 이번 턴 <T> / 누적 <U> (리뷰 도구만)` 한 줄이 나온다. 누적 턴 수는 `turns/` 의 턴 파일 수, 세션 경과는 세션 폴더 이름의 시각부터 지금까지(Author 시간 포함, 못 읽으면 `-`), 리뷰 도구 시간과 누적 토큰은 이 파일의 실행 행 합(실패·재시도 포함)이다. 토큰을 못 읽은 행이나 토큰 열 없는 파일이면 누적 토큰 뒤에 `(일부 미확인)` 이 붙는다. Author(메인 세션) 토큰은 들어가지 않는다.
실제 값은 Codex 는 `.codex_output.log` 머리말의 `model:`·`reasoning effort:` 줄, Claude 는 `.claude_output.log` 의 첫 `system`/`init` 이벤트의 `model`·`effort` 에서 읽는다. 읽지 못하면 `unknown` 이다. 요청값으로 채우지 않는다.
Claude 실제 effort 가 `미확인` 이면 init 이벤트가 effort 를 담지 않은 것이다. 로컬 `claude -p` 실행의 init 은 `effort` 를 `null` 로 내므로(2026-11-19 실측) 보통 `미확인` 으로 보인다. effort 를 넘기지 못했다는 뜻이 아니다. 넘긴 값은 실행 줄의 `effort 시도:` 로 확인한다.
어댑터가 모델 거부로 실패하면 로그의 모델은 실제 사용 근거가 아니므로 실제 모델을 `unknown` 으로 둔다.
관측은 어댑터가 리뷰 도구의 종료를 확인하고 로그를 발행했을 때만 한다. 상태 파일 `.review_wait_status` 에 `log_preserved: yes` 와 `writer_group: verified` 가 없으면(도구가 살아 있거나 종료를 확인하지 못해 발행하지 않음) 실제 모델·effort 는 `unknown` 이다.

`validate_turn_output` 은 리뷰어 턴 뒤 `check_reviewer_findings` 로 `## Findings` 의 형식과 인용을 검사하고 세션 디렉토리의 `finding_metrics.tsv` 에 턴마다 한 줄을 append 한다.
칸은 `turn / review_type / findings / main / appendix / cite_ok / violations` 이다.
검사는 경고만 한다(fail-open) — 위반도 파싱 오류도 턴 결과와 세션 상태를 바꾸지 않고, 기록 실패는 stderr 에 `⚠️  finding metric 기록 실패` 로 표시된다.
`turn_metrics.tsv` 와는 별개 파일이다.

병렬 첫 리뷰 턴이 돌면 `turn_metrics.tsv` 에 자리마다 한 줄이 더 남습니다. 열은 리뷰어 턴과 같고 `review_type` 칸이 `parallel`, `turn` 칸이 그 Reviewer 턴 번호, `model_basis`·`effort_basis` 칸이 `parallel_review`, `verdict` 칸이 독립 리뷰의 지적 유무(`objection`·`no-objection`, 실패한 자리는 `fail`)입니다. 「리뷰 비용」 줄의 리뷰 도구 시간·토큰 합과 「이번 턴」 토큰에 병렬 자리의 실행이 들어갑니다. 끝난 병렬 결과를 다시 쓰는 실행은 행을 더하지 않습니다.

판정 턴을 실행하면 `turn_metrics.tsv` 에 한 줄이 더 남습니다. 열은 리뷰어 턴과 같고 `review_type` 칸이 `judge`, `turn` 칸이 판정을 부른 Reviewer 턴 번호입니다. 그 실행의 「리뷰 비용」 줄은 판정 뒤에 나오며, 리뷰 도구 시간·토큰 합에 판정 실행이 들어갑니다. 이의별 판정은 `judge_runs.tsv` 에 남습니다(위 「판정 턴」 의 「판정 파일과 기록」).

`jq`가 설치되지 않으면 설정 파일을 무시하고 기본값(`codex → claude`)으로 동작한다.
설정 파일이 없어도 기본값으로 동작한다.

### self-review 차단 게이트 (safeguard-self-review-block)

독립 reviewer(codex 등)가 없어 reviewer 의 모델 계열이 작업 AI 와 같아지면(기본은 작업 AI 가 claude 이고 reviewer 가 `claude`) generator와 동일 모델이 평가하는 self-review가 된다. 판정은 도구 이름이 아니라 「리뷰어 선택과 순환」 의 모델 계열 비교다. `self_review_policy=block`(기본)이면:

- **일반 모드**: review turn을 차단한다(reviewer turn 미생성, exit 3). `USER_ACTION.md`에 재개 안내를 남기고 세션 Status는 `awaiting-reviewer`로 유지한다.
- **autopilot**(`RD_AUTOPILOT=1`): 자율성 보존을 위해 자동 진행하되 `mode=self-review`로 기록한다.
- **1회 승인**(`RD_SELF_REVIEW_APPROVE=1`): 해당 실행 1회만 통과한다.

`warn`은 기존 동작(경고 후 통과), `off`는 무음 통과다. `self_review_policy` 미설정 시 `self_review_warning=false`이면 `off`, 그 외에는 `block`으로 해석한다(하위호환). 이는 기존 `self_review_warning=true` 환경의 동작을 "경고 후 통과"에서 "차단"으로 격상한다.
