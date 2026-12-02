## Task Tracking

Status·Short Title·Source FR 변경은 `rd task` CLI를 경유한다 (기계 판정 권위: `rd-workflow-workspace/.lifecycle/task-state` — `CURRENT_TASK.md`의 해당 필드는 표시용 미러). 미러는 표시용이면서 **권위 손실 시의 대조 출처**이므로, 세 필드를 손으로 한쪽만 고치지 않는다 — promote 는 `source-fr` 가 양쪽에서 다르면 어느 쪽이 최신인지 판정하지 않고 중단한다. 커밋할 때도 미러만 넣지 않는다 — `rd task set-status` 가 끝에 알리는 「커밋할 파일」 을 함께 커밋한다.

Status 허용값 (`rd task` CLI 전이표가 이 값으로 판정하며, hook이 강제하지 않으므로 사람과 AI가 지킨다): `대기 중` / `REQUEST review 대기`(옛 작업 호환 — 새 `full` 작업은 `대기 중` 에서 `spec/plan 작성 중` 으로 바로 간다) / `spec/plan 작성 중` / `spec/plan review 대기` / `구현 대기` / `구현 중` / `검증 중` / `diff review 대기` / `아카이브 보류` / `PR 검토 중` / `완료`.

`아카이브 보류` 는 「리뷰 종결·발행 대기」이며 **`완료` 가 아니다.** final diff review 가 종결되고 종결 마커(`rd review seal`)를 만든 뒤 진입하며, 그 상태에서 기록 커밋을 하고 `archive.sh` 로 발행한다. 전이는 `diff review 대기` → `아카이브 보류` → `완료` 이고, 리뷰 후 변경이 필요해지면 `아카이브 보류` → `구현 중` 으로 되돌린다. 외부 검증을 기다리며 작업물을 커밋해야 하면 `아카이브 보류` → `검증 중` 으로 되돌리고, 커밋한 뒤 검증이 끝나면 `검증 중` → `diff review 대기` → (보호 트리가 바뀌었으면 재seal) → `아카이브 보류` 로 돌아와 발행한다. `archive.sh` 는 발행 대상 커밋의 Status 가 `아카이브 보류` 가 아니면 거부한다(건너뛰려면 `--allow-status-mismatch <사유>`, audit 기록). 리뷰 세션 종결 뒤 커밋 게이트는 Status `구현 중`·`검증 중` 의 커밋을 허용하고 그 밖의 Status 는 종전대로 막는다.

`PR 검토 중` 은 「seal 을 마치고 팀 저장소에 PR 을 올렸으며 merge 를 기다리는 상태」다. **`완료` 가 아니고 진행 중 작업이다.** overlay 의 submodule 반영 방식이 `pr` 인 작업에서 `rd pr open` 이 PR 을 만들거나 갱신하면 `아카이브 보류` → `PR 검토 중` 으로 전이한다. 모든 PR 이 merge 되면 `rd pr check --apply` 가 submodule 포인터를 옮기고 `PR 검토 중` → `아카이브 보류` 로 되돌려 발행으로 보낸다. 포인터 커밋과 Status 커밋은 이 명령이 직접 만들므로 사용자가 커밋하지 않아도 되고, 중간에 실패하면 같은 명령을 다시 실행해 이어 간다. 수정 요청을 반영하려면 `PR 검토 중` → `구현 중` 으로 돌아간다. 이 상태에서는 코드를 바꾸는 커밋을 막고 PR 기록 같은 워크플로 기록 경로만 커밋할 수 있다. 흐름의 정본은 `rd-workflow/docs/flows/WORKFLOW.md` 「`PR 검토 중` — 팀 저장소 반영」 절이다.

`구현 대기` 는 「spec/plan review 종결·구현 착수 대기」다. spec/plan review 세션의 최신 Reviewer 턴이 `이의 없음`을 명시해 종결되면 orchestrator 가 `구현 대기` 로 전이하고, 구현을 실제로 시작하면 `구현 중` 으로 전이한다. 리뷰 후 변경이 필요해지면 `구현 대기` → `spec/plan 작성 중` 으로 되돌린다.

등급을 `standard` 로 낮추면 리뷰 단계(`REQUEST review 대기`·`spec/plan 작성 중`·`spec/plan review 대기`)에서 `구현 중` 으로 바로 전이한다(`대기 중` 을 거치면 진행 중 판정에서 빠진다). 하향 주체·근거는 `REQUEST.md ## Risk Tier` 의 `override·상향 이력` 에 적는다.

`CURRENT_TASK.md`는 orchestrator(메인 세션)가 REQUEST 정리·spec 생성·plan 생성·구현 시작·검증 완료·REQUEST 아카이브 후에 다시 쓴다. 병렬 구현자 subagent는 이 파일을 쓰지 않는다 (`implementation_gate.sh`의 subagent 주체 게이트가 `Edit`·`Write` 경유 쓰기를 차단하며, 진행 상황은 결과로 반환한다).

각 리뷰 게이트(spec/plan review·final diff review)는 최신 Reviewer 턴이 이의 없음을 명시한 시점에 갱신한다 — `awaiting-user` 전환·사람의 마무리 승인·세션 `closed` 전환은 그 뒤에 오는 별개 사건이며 갱신 의무를 그 시점까지 미루지 않는다. 세션 종료 시(사람에게 턴을 넘기며 대화가 끝나는 시점)에도 갱신한다.

Next Step 본문에 `Status: …` 문자열을 적지 않는다 — `## Status` 필드가 단일 표기 지점이다.

## Spec / Plan Naming

파일명은 `YYYY-MM-DD-HHMM-작업명-종류.md`이고 종류는 `spec` / `change-spec` / `plan` 이다. 위치는 새 기능 spec `rd-workflow-workspace/specs/base/`, 기존 코드 변경 change spec `rd-workflow-workspace/specs/changes/`, plan `rd-workflow-workspace/plans/` 이다.
