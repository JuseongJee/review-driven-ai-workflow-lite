## Task Tracking

Status·Short Title·Source FR 변경은 `rd task` CLI를 경유한다 (기계 판정 권위: `rd-workflow-workspace/.lifecycle/task-state` — `CURRENT_TASK.md`의 해당 필드는 표시용 미러). 미러는 **권위 손실 시의 대조 출처**이므로 세 필드를 손으로 한쪽만 고치지 않는다(promote 는 `source-fr` 가 양쪽에서 다르면 중단한다). 커밋할 때는 `rd task set-status` 가 끝에 알리는 「커밋할 파일」 을 함께 커밋한다.

Status 허용값 (`rd task` CLI 전이표가 이 값으로 판정하며, hook이 강제하지 않으므로 사람과 AI가 지킨다): `대기 중` / `spec/plan 작성 중` / `spec/plan review 대기` / `구현 대기` / `구현 중` / `검증 중` / `diff review 대기` / `아카이브 보류` / `PR 검토 중` / `완료`.

`아카이브 보류`(리뷰 종결·발행 대기)와 `PR 검토 중`(팀 저장소 PR 의 merge 대기)은 **`완료` 가 아니다.** `구현 대기` 는 spec/plan review 종결 뒤 구현 착수 전이다. 상태별 의미와 전이는 `rd-workflow/docs/guides/task-state-guide.md` 「canonical 10종 Status」, `아카이브 보류` 의 발행 순서와 외부 검증 대기는 `rd-workflow/docs/flows/PUBLISH.md` 「`아카이브 보류` — 리뷰 종결과 발행 사이」, `PR 검토 중` 은 `rd-workflow/docs/flows/TEAM_PR.md`, `구현 대기` 는 `WORKFLOW.md` 「`구현 대기`」 절이 정본이다.

`CURRENT_TASK.md`는 orchestrator(메인 세션)가 REQUEST 정리·spec 생성·plan 생성·구현 시작·검증 완료·REQUEST 아카이브 후에 다시 쓴다. 각 리뷰 게이트(spec/plan review·final diff review)는 `rd review converged` 가 `converged` 로 판정한 시점에 갱신하고(`awaiting-user`·사람의 승인·`closed` 전환까지 미루지 않는다), 세션 종료 시에도 갱신한다. 병렬 구현자 subagent는 이 파일을 쓰지 않는다 (`implementation_gate.sh` 가 막으며, 진행 상황은 결과로 반환한다). Next Step 본문에 `Status: …` 문자열을 적지 않는다.

## Spec / Plan Naming

파일명은 `YYYY-MM-DD-HHMM-작업명-종류.md`이고 종류는 `spec` / `change-spec` / `plan` 이다. 위치는 새 기능 spec `rd-workflow-workspace/specs/base/`, 기존 코드 변경 change spec `rd-workflow-workspace/specs/changes/`, plan `rd-workflow-workspace/plans/` 이다.
