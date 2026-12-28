---
name: final-diff-review
description: Prepare final handoff after implementation by checking verification status, drafting PR text, and orchestrating the final diff review until the branch is ready to merge or the user must decide. Use when implementation is done or nearly done; if verification has not been run yet, this skill runs it first.
---

# Final Diff Review

`manual` 모드에서는 사용자의 단계 진입 지시 없이 이 skill 을 스스로 시작하지 않는다. 판정 기준은 `rd-workflow/docs/flows/AUTONOMY.md` 의 「실행 모드와 skill 호출 권한」 절이다.

Use this after implementation is done or nearly done.

Typical user request:
- "final-diff-review skill로 진행해줘"

Read these first:
- `CURRENT_TASK.md`
- `rd-workflow/docs/PR_TEMPLATE.md`
- `rd-workflow/docs/prompts/review/diff_review.md`
- `rd-workflow-workspace/review-standards.md` (리뷰 표준 — 주석 밖 내용이 있을 때만, 리뷰어가 같은 표준으로 검토합니다)

Execution rules:
- 이 skill 은 `CURRENT_TASK.md` 의 `## Short Title` 을 read-only 로 사용한다 (변경 / 삭제 금지). short-title 은 작업 시작 시점 (`planning-design-intake` 또는 `promote.sh` 승격) 에 1회 부여되고 archive 까지 immutable 이다.
- 검증은 `bash rd-workflow/scripts/verify_record.sh -- <검증 명령>` 으로 돌려 증거를 남긴다 (프로젝트의 검증 명령 — 예: `test.sh`·`lint.sh`·`typecheck.sh`·`build.sh`, 워크플로 인프라는 `self_test.sh <테스트 파일...>`). `rd review seal` 은 통과 증거의 트리가 리뷰 승인 트리와 같을 때만 종결 마커를 만든다. 검증 시점은 다음과 같다.
  - 세션을 열기 전: 전체 검증을 `verify_record.sh` 로 한 번 돌린다. 리뷰 중 트리가 바뀌지 않으면 이 증거로 seal 한다.
    - rd-workflow 템플릿 개발 저장소는 전체 검증 대신 고친 스크립트의 테스트 파일만 돌린다(`self_test.sh <테스트 파일...>`). 그룹·전수는 템플릿 배포 전에 돈다. 고르는 법은 그 저장소 `AGENTS.md` 「본 프로젝트 self-test」 를 따른다. 소비 프로젝트는 자기 검증 명령을 돌린다.
  - 리뷰 중 코드를 고친 중간 턴: 고친 영역의 테스트만 돌리고(이 저장소는 `self_test.sh <테스트 파일>` — 그룹 전체가 아니라 고친 스크립트의 테스트 파일) 그 명령과 결과를 Author 턴에 싣는다. FAIL 을 재확인할 때도 그 파일만 다시 돌린다. 전체 검증은 하지 않는다.
  - `rd review converged <세션>` 이 `converged` 를 낸 뒤(Reviewer 이의 없음 수렴 + 남은 후보 확인 턴 완료) seal 직전: 리뷰 중 트리가 바뀌었으면 전체 검증을 `verify_record.sh` 로 한 번 더 돌린다. rd-workflow 템플릿 개발 저장소는 전체 검증 대신 리뷰 중 바뀐 파일의 테스트를 실행하는 스텝만 돌린다. 범위는 그 저장소 `AGENTS.md` 「본 프로젝트 self-test」 를 따른다. 통과하면 seal 한다. 실패하면 `rd task set-status "구현 중"` 후 수정을 커밋하고, `검증 중` 에서 검증한 뒤 `diff review 대기` 로 옮긴다(이 상태 파일은 seal 뒤 기록 커밋에 넣는다). 고친 내용을 Author 턴으로 쓰고 `bash rd-workflow/scripts/run_review_turn.sh <세션> --reopen "<사유>"` 로 재확인 턴을 받는다. 세션이 이미 `closed`(사람의 `--override` 종결, 또는 seal 이 닫은 세션)이면 `--reopen` 으로 열리지 않으므로 아래 「종결된 세션 뒤 재확인」 순서를 따른다. seal 은 마커를 쓴 뒤 그 세션과 같은 작업의 수렴 세션(같은 fr 브랜치, promote 가 옮긴 기획 세션, fr 브랜치 없는 작업은 봉인한 세션과 Branch Context `short-title` 이 같은 세션)을 `closed` 로 닫고 닫은 `SESSION.md` 를 알린다 — 그 파일을 기록 커밋에 함께 넣는다. 그래서 기록 커밋·main 병합 뒤의 재확인은 「종결된 세션 뒤 재확인」 순서다.
- seal 뒤 발행(`archive.sh`)의 승인 주체와 순서는 `rd-workflow/docs/flows/PUBLISH.md` 를 따른다(`publish_approval` — 호출 세션 허가, 사용자 승인, 또는 `auto` 의 묻지 않고 발행: `rd publish request` 종료 코드 12 → `archive.sh --auto-publish`, 보고는 그 문서의 「묻는 대신 보고」, 멈췄을 때의 사용자 승인은 「묻지 않고 발행」 의 마지막 항목).
- seal·`아카이브 보류`·기록 커밋 뒤, 반영 방식 `pr` 인 submodule 이 있으면 발행 앞의 다음 단계는 `bash rd-workflow/scripts/rd pr open` 입니다(`--dry-run` 으로 대상 표를 먼저 볼 수 있습니다). PR 이 올라가면 Status 가 `PR 검토 중` 이 되고, merge 뒤 `rd pr check --apply` 가 포인터를 옮기고 `아카이브 보류` 로 되돌립니다. 흐름의 정본은 `rd-workflow/docs/flows/TEAM_PR.md` 「`PR 검토 중` — 팀 저장소 반영」 절입니다. 이 PR 본문은 팀 저장소 PR 본문으로 쓰이므로 팀 독자가 읽을 수 있게 씁니다.
- PR 본문은 `rd-workflow/docs/PR_TEMPLATE.md` 로 쓰고 Author 첫 턴의 `## PR 본문` 절에 싣는다. `## PR 본문` 절 안에서는 템플릿의 `##` 제목을 그대로 쓰고, 템플릿에 없는 `##` 제목이 나오면 그 앞에서 본문이 끝난다. `## 되돌리기와 영향 범위` 의 「되돌리기」·「영향 범위」 는 커밋 전 재분류 결과(`REQUEST.md ## Risk Tier` 의 근거 신호)에서 채운다. 같은 절의 「맞닿은 곳」 은 diff 를 읽고 채운다 — 바뀐 함수·스크립트를 부르는 곳(검색), 실행되는 경로와 환경(PATH·env·실행기), 바뀐 코드가 값을 넘기는 기존 로직, 기대는 외부 도구 동작(소스·문서·실행으로 근거를 찾는다). 리뷰어는 목록의 곳까지 읽어 찾은 동작 결함을 종결을 막는 이의로 내고, 목록 누락은 `메모:` 로 적는다. 리뷰 중 본문을 고치면 그 Author 턴에 `## PR 본문` 절 전체를 다시 싣는다. 완료 보고와 발행 승인 질문이 옮겨 쓰는 출처는 이 절을 담은 가장 최근 Author 턴 하나다.
- 세션 생성 전에 커밋 전 재분류(WORKFLOW.md 위험 등급 절) 를 끝내고 `REQUEST.md ## Risk Tier` 의 `- 최종 등급:` 이 확정되어 있어야 한다 — `prepare_review_pipeline.sh` 가 이 줄로 리뷰 effort 를 정한다.
- **변이 확인(선택)**: 새 단언이 실수를 잡는지 의심되면 Author 가 `rd-workflow/docs/guides/mutation-check.md` 「절차」로 변이를 주입해 확인하고 결과를 Author 턴에 싣는다. 의무가 아니며, 결과표의 유무·형식은 종결 조건이 아니다. 실은 결과에 `생존` 이 있으면 테스트를 고친다.
- 세션 생성 전에 Status 를 `diff review 대기` 로 전이하고(`구현 중 → 검증 중 → diff review 대기`), 작업물과 `rd task set-status` 가 알린 「커밋할 파일」 을 커밋한다. 커밋하지 않은 `CURRENT_TASK.md`·task-state 는 리뷰 대상 HEAD 에서 낡은 값으로 보인다. 예외: 종결된 세션 뒤 재확인은 새 세션을 만든 뒤 상태 파일을 커밋하고(아래 「종결된 세션 뒤 재확인」), 수렴 세션의 `--reopen` 재확인은 상태 파일을 seal 뒤 기록 커밋에 넣는다. 종결된 세션이 최신인 동안 커밋 게이트가 `diff review 대기` 커밋을 막기 때문이다.
- Start the final diff review with `bash rd-workflow/scripts/prepare_review_pipeline.sh diff` and continue with `bash rd-workflow/scripts/run_review_turn.sh ...` until `bash rd-workflow/scripts/rd review converged <session>` prints `converged`, or the session stops at `awaiting-user` for a human decision.
- Do not edit the SESSION.md Status or Current Owner by hand after writing an Author turn. `run_review_turn.sh` hands them over, and tells you the next action when it cannot.
- seal 전에 수렴한(이의 없음) 세션에 재확인이 필요하면(seal 직전 전체 검증 실패) 새 세션을 만들지 않고 바뀐 내용을 Author 턴으로 쓴 뒤 `run_review_turn.sh <세션> --reopen "<사유>"` 로 다시 연다. 세션이 턴 한도에 닿아 있으면(한도를 다 쓴 수렴) 같은 명령에 `--extend-turns 2` 를 붙인다. 이 재확인은 이의를 이어 가는 연장(사람이 정함)이 아니므로 AI 가 붙이며, 실행기 거부 안내도 이 값을 알려 준다. 사유는 SESSION 의 `## Reopen History` 에 남는다. 미해결 이의가 남은 `awaiting-user` 세션은 `--reopen` 으로 열리지 않는다. 사람이 `USER_ACTION.md` 의 질문에 답한 뒤 다음 둘 중 하나로 잇는다. 두 경우 모두 SESSION 을 손으로 고치지 않는다.
  - 사람의 결정대로 이어 가기: 결정을 반영한 Author 턴을 쓴 뒤 `run_review_turn.sh <세션> --decision "<사용자 결정>"` 을 실행한다. 결정은 SESSION 의 `## Reopen History` 와 `USER_ACTION.md` 의 `## User Decision` 에 남고 Reviewer 턴이 이어서 돈다.
  - 남은 이의를 덮고 종결하기(사람이 정한 경우만): `run_review_turn.sh <세션> --override "<결정한 사람> — <그 사람이 한 말>"` 을 실행한다. Closure Reason 이 `user-override` 와 날짜가 붙은 `근거:` 줄이 되고 Status 가 `closed` 가 된다. 자율 모드는 스스로 이 결정을 내리지 않는다. 마지막 리뷰 뒤 코드가 바뀌어 거부되면 종결 결정을 다시 묻지 않고, 거부 안내가 출력한 확인 턴 명령 순서를 따른다(`FILE_BASED_REVIEW_PIPELINE.md` 「종결 결정 뒤 확인 턴」).
  - 사람이 남은 이의를 범위 밖으로 정하면 `--decision` 실행 전에 `REQUEST.md ## Constraints` 에 `- 범위 밖: <항목> — <사유> (결정: 사람, <리뷰 종류> 턴 NNN)` 줄을 쓴다. 다음 리뷰어 지시가 이 줄을 읽는다. 사유가 「이번 변경 전부터 있던 동작」 이면 `FILE_BASED_REVIEW_PIPELINE.md` 턴 규칙의 `새 입력:` 표시를 `<사유>` 에 옮긴다.
  - 종결을 막는 이의가 남아 있으면 사람을 기다리지 않고 Author 턴을 써서 잇는다. 결함인지 아닌지에 대한 이견은 코드·실행으로 확인해 고치거나 반박하며 「보류」 로 사람에게 넘기지 않는다. 「보류」 는 요구사항·범위가 바뀌는 선택에만 쓴다.
  - 턴 한도(기본 20턴)는 리뷰가 끝없이 도는 것을 막는 장치이고, 리뷰를 빨리 끝내는 수단이 아니다. 한도에 도달하면 사람에게 남은 이의를 넘기기 전에 `run_review_turn.sh` 가 낸 지적 추세 표와 수렴 판단을 보인다. 수렴하지 않으면 연장이 아니라 「범위 밖으로 넘기고 종결」 을 권장안으로 둔다. 판단 기준과 연장 방법은 `FILE_BASED_REVIEW_PIPELINE.md` 「턴 한도 도달」 을 따른다.
- **종결된 세션 뒤 재확인**: `closed` 세션은 `--reopen`·`--decision` 으로 다시 열지 않는다. 종결 뒤 코드를 고쳐 재확인받으려면 새 세션을 연다. 커밋 게이트는 종결 세션이 최신인 동안 `diff review 대기` 커밋을 막으므로 다음 순서를 지킨다.
  1. `rd task set-status "구현 중"` 후 수정을 커밋한다.
  2. `rd task set-status "검증 중"` → `verify_record.sh` 로 검증 → `rd task set-status "diff review 대기"`.
  3. `bash rd-workflow/scripts/prepare_review_pipeline.sh diff --base <종결 세션의 review-head-oid>` 로 새 세션을 만든다. `--base` 를 주면 마지막으로 리뷰한 커밋 뒤의 변경만 리뷰한다. 종결 뒤 기본 브랜치를 병합했으면 `--base` 를 빼고 `prepare_review_pipeline.sh diff` 로 만든다. `--base <이전 head>` 로 열면 병합해 들어온 다른 작업의 변경까지 리뷰 대상이 된다. 직접 PR 발행처럼 `origin/<기본 브랜치>` 를 병합했어도 `--base` 없이 연다(직접 PR 발행 작업은 `origin/<기본 브랜치>` 쪽 분기점을 기준으로 쓴다).
  4. 새 세션을 만든 뒤 상태 파일(task-state·`CURRENT_TASK.md`)을 커밋한다.
  5. 새 세션의 `turns/001_author.md`(PR 본문 포함)를 쓰고 `run_review_turn.sh <새 세션>` 으로 잇는다. 종결되면 `rd review seal <새 세션>` 으로 seal 한다.
  `run_review_turn.sh` 의 closed 거부 안내와 커밋 게이트의 차단 안내가 같은 순서와 `--base` 값을 알려 준다.
- 기록 커밋(REQUEST.md 비우기·보관본 추가) 뒤에 여는 리뷰는 구간에 추가된 `request-archive/` 보관본을 완료 기준과 리뷰 effort 의 출처로 쓴다. 세션 준비와 리뷰 턴이 보관본 경로를 자동으로 찾아 리뷰어에게 알린다.
- Author 턴은 Reviewer 지적에 응답하기 전에 지적마다 사실을 확인하고 「수용 / 반박 / 보류」 와 근거를 적는다. 수용한 지적은 같은 원인의 다른 자리도 찾아 함께 고치고, 찾아본 범위를 응답 줄에 적는다 (`FILE_BASED_REVIEW_PIPELINE.md` 턴 규칙).
  - 드문 환경에서만 생기는 지적이라고 보면 고치지 않고 `- F2 — 범위 밖 요청. 근거: <생기는 조건>` 으로 적는다. 리뷰가 길어지거나 범위 밖 요청이 열려 있으면 `run_review_turn.sh` 가 Reviewer 턴 뒤에 판정 턴을 스스로 부르며 따로 실행할 명령은 없다. 판정 턴이 정한 이의는 `지금 고침` 이면 고치고, `알려진 한계` 는 `- F3 — 판정(알려진 한계). 고치지 않음`, `걷어냄` 은 장치를 걷어낸 뒤 `- F7 — 판정(걷어냄). <걷어낸 것과 바꾼 것>` 으로 적는다 (`FILE_BASED_REVIEW_PIPELINE.md` 「판정 턴」).
- 독립 reviewer가 없어 self-review(claude)로 fallback될 때, 기본 정책 `self_review_policy=block`이면 일반 모드에서 차단된다. 독립 reviewer 없이 진행하려면 `RD_SELF_REVIEW_APPROVE=1`로 재실행하거나 `review-tools.json`에서 정책을 `warn`/`off`로 바꾼다.
- **범위 밖 항목**: 리뷰어는 첫 Reviewer 턴부터 드문 환경에서만 생기는 문제를 이의가 아니라 `범위 밖:` 줄로 적는다(`FILE_BASED_REVIEW_PIPELINE.md` 「범위 규칙」). Author 는 이 줄의 항목을 이 작업에서 고치지 않는다. 한두 줄로 끝나는 수정도 고치지 않는다. `run_review_turn.sh` 가 Reviewer 턴 뒤에 출력하는 「범위 밖으로 돌린 항목」 목록을 세션이 끝날 때 리뷰 보고서(`rd-workflow-workspace/reports/reviews/`)에 옮기고, completion report 「정리 후보」 에도 옮긴다.
- **마감 때 FR 등록 여부 묻기**: 발행까지 끝낸 뒤의 마감 응답에서, 이 작업의 정리 후보 전부(리뷰 세션들(spec/plan review 포함)의 `범위 밖:` 줄과 그 밖의 정리 후보)를 모아 후보마다 FR 등록을 추천하는지와 이유를 붙여 보이고, 둘을 가르지 않고 선택 창(여러 개 고르기, 후보가 많으면 질문을 나눔. 선택 창이 없으면 대화 글)으로 등록할 것을 한 번에 묻는다. 이 질문은 병합·발행을 막지 않는다. 사용자가 고른 것만 `/fr add` 절차로 등록하고, 답이 없으면 등록하지 않는다. `/fr do` 줄기는 마감 보고에 후보와 추천·이유를 싣고 호출 세션이 묻는다. 무인 실행(autopilot, `/fr do --headless`)은 묻지 않고 완료 보고에 추천과 이유만 남긴다.
- Update `CURRENT_TASK.md` if the task status changes.

Final output:
- Verification status
- 변이 확인을 했으면 그 결과 요약
- PR 본문 위치 (`## PR 본문` 절을 담은 가장 최근 Author 턴 경로)
- final diff review session path
- 정리 후보 (Reviewer 턴의 `정리 후보:`·`범위 밖:`·`제거:` 줄과 Author 가 본 범위 밖 정리거리, 없으면 `없음`) — 완료 보고 `## 정리 후보` 에 후보마다 FR 등록 추천과 이유를 붙여 옮긴다. 마감 응답에서 후보 전부의 FR 등록 여부를 묻는다(위 「마감 때 FR 등록 여부 묻기」)
- merge readiness or the exact user decision still needed
