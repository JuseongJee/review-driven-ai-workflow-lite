---
name: small-task-implement
description: Implement a standard-tier change — promote to a fr branch, write the abbreviated REQUEST.md with Risk Tier, implement, verify, reclassify before final diff review, and update CURRENT_TASK.md. Use when the risk tier is `standard` (see WORKFLOW.md 위험 등급 절).
---

# Small Task Implement (`standard` 등급)

`manual` 모드에서는 사용자의 단계 진입 지시 없이 이 skill 을 스스로 시작하지 않는다. 판정 기준은 `rd-workflow/docs/flows/AUTONOMY.md` 의 「실행 모드와 skill 호출 권한」 절이다.

`standard` 등급 작업의 구현 skill 입니다. 등급 판정은 이 skill 진입 **전**에 끝나 있어야 하고, 시작 보고 블록은 이 skill 의 1단계(시작 계약 확인) **직후**에 이 skill 이 1회 냅니다 — 라우터는 블록을 내지 않습니다 (`rd-workflow/docs/flows/WORKFLOW.md` 위험 등급 절). `light` 는 이 skill 을 쓰지 않고 `rd-workflow/docs/flows/LIGHT.md` 의 light 체크리스트를 따르며, `full` 은 `/request-to-reviewed-plan` 입니다. 하향은 WORKFLOW.md 위험 등급 절의 하향 규칙을 따르며, 하향했으면 주체와 근거를 `## Risk Tier` 이력에 적습니다.

Typical user requests:
- "standard 로 보고 바로 구현해줘"
- "이거 작은 수정으로 처리해줘" (AI 가 신호표로 `standard` 판정 후 진입)

## 절차

1. **시작 계약 확인** (WORKFLOW.md 시작 계약 5항, 순서 그대로): `Status = 대기 중` → switch 전에 현재 브랜치·clean 선확인(dirty 면 상태 변경 없이 중단 — 이미 기본 브랜치이고 사용자가 전부 채택을 명시한 경우만 예외) → 필요 시 기본 브랜치 checkout 후 clean 재확인 → `bash rd-workflow/scripts/lifecycle/start_preflight.sh` 실행 — exit 0(synchronized·등록 커밋만 ahead 인 자동 채택·local-only)이면 진행, exit 10 은 인계(사용자가 ahead 커밋 발행을 명시 채택하면 진행하고 `## Risk Tier` 이력에 기록) → baseline HEAD 기록 → **시작 보고 블록 1회 출력** — 필드는 WORKFLOW.md 위험 등급 절의 정본 목록을 그대로 상속하고(`실행 모드: <모드> (출처: <출처>)` 포함), 여기서 값이 정해지는 것은 셋뿐입니다: `작업 세션 모델` = 2단계에서 넘길 모델과 이유, `push 예정` = `archive.sh 경유`(채택한 ahead 커밋 수 병기), `미병합 브랜치 FR 후보` = preflight 출력 줄 그대로.
2. **fr 브랜치 승격**: `bash rd-workflow/scripts/lifecycle/promote.sh --short-title <slug> --size small --source-fr <items 경로 또는 ->`. short-title 은 promote 가 기록하므로 이 skill 은 `CURRENT_TASK.md ## Short Title` 을 read-only 로만 씁니다. raw-capture 와 3-way 분기는 하지 않습니다.
   작업 세션 모델은 `rd-workflow/docs/flows/PROMOTE.md` 「세션 기동」 절의 「작업 세션 모델 기준」 으로 정합니다. 사용자가 모델을 지정했으면 그 값을, 프로젝트 설정이 비어 있으면 `opus` 를 명령 앞에 `RD_SESSION_MODEL=<모델>` 로 붙입니다. 사용자 지정 없이 프로젝트 설정이 있으면 붙이지 않습니다. 1단계의 시작 보고 블록에 적은 값과 같아야 합니다.
   `--source-fr -`(FR 없는 요청)이면 사용자 원문을 `rd-workflow/docs/guides/promote-handoff.md` 형식 인계 파일의 `## 확정 결정` 첫 항목으로 그대로 적고 `--handoff <file>` 로 **반드시** 넘깁니다. FR 이 있을 때만 promote 호출 전에 사용자와 확정한 결정이 있으면 같은 형식으로 파일을 쓰고 `--handoff <file>` 로 넘기며, 결정이 없으면 생략합니다.

> **주의:** 위 2단계 직후 `launch=ok` 면 이 세션은 여기서 멈춘다 — 3단계부터는 기동된
> 세션이 진행한다. `launch=unknown` 이면 이 세션도 아직 이어받지 않는다 —
> `bash rd-workflow/scripts/rd task resolve-launch <slug>` 로 확정한 뒤에만 갈린다(살아
> 있으면 멈춤 / `failed` 로 확정되면 3단계로 진행). `launch` 가 `failed`·`none` 이면
> 이 세션이 곧바로 3단계로 진행한다 — 단 **`--no-worktree` 를 쓰지 않았다면 먼저 위
> promote 출력의 `worktree <path>` 로 이동한다.** promote 는 기본적으로 별도 worktree
> 를 만들 뿐 현재 세션의 작업 디렉터리를 바꾸지 않으므로, 이동하지 않고 3단계를 진행하면
> 원래 디렉터리(대개 기본 브랜치)의 파일을 건드리게 된다.

**이어받기 (`full` 에서 하향한 작업):** `/request-to-reviewed-plan` 이 하향해 넘긴 작업은 이미 promote 돼 있습니다. Status 가 리뷰 단계(`spec/plan 작성 중`·`spec/plan review 대기`)이면 `bash rd-workflow/scripts/rd task set-status "구현 중"` 으로 바로 옮깁니다(`대기 중` 을 거치지 않습니다). 1~2단계를 건너뛰고 지금의 worktree·fr 브랜치·Source FR 을 그대로 씁니다. 3단계는 기존 `REQUEST.md` 를 축약형으로 정리하고, `## Risk Tier` 의 최초 등급(`full`)·baseline HEAD 는 그대로 두고 최종 등급을 `standard` 로, 이력에 하향 주체·근거를 적습니다. 그다음 4단계부터 진행합니다.

**이어받기 (`light` 줄기에서 상향한 작업):** `rd light upgrade --to standard` 가 이미 같은 worktree 를 `fr/<slug>` 작업으로 바꿨습니다(Status `구현 중`). 1~2단계를 건너뜁니다. 3단계에서 축약 REQUEST 를 새로 쓰고, `## Risk Tier` 의 최초 등급은 `light`, baseline HEAD 는 `upgrade` 출력의 값, 이력은 `light → standard` 와 사유로 적습니다. tier-log 에도 확정 행(최종 `standard`, 이력 `light → standard`)을 남깁니다. 그다음 4단계부터 진행합니다.

3. **축약 REQUEST 작성**: `Task Type`·`Execution Path`·`User Goal`·`Change Description`·`Acceptance Criteria`·`Risk Tier`·`Source FR` 만 채우고 나머지는 `-`. `## Risk Tier` 는 `- 최종 등급: standard` 를 포함해 6항목을 **작성 즉시** 채웁니다(`-` 로 두지 않음 — 파서가 malformed 로 봅니다. 재분류 때 확인·갱신). 필요하면 `Change Description` 안에 한 문단 spec + 한 목록 plan 을 적습니다.
4. **AC 확인**: Acceptance Criteria 가 비어 있거나(`-`) 모호하면 구현을 시작하지 않고 사용자에게 확인을 요청합니다.
5. **구현**: `rd-workflow-workspace/review-standards.md` 에 주석 밖 내용이 있으면 구현 전에 읽고 따릅니다(리뷰 표준 — final diff review 리뷰어가 같은 표준으로 검토합니다). 새 코드를 쓰기 전에 순서대로 봅니다: 이 저장소에 이미 있는가(헬퍼·컴포넌트·패턴) → 표준 라이브러리·플랫폼 기능 → 이미 설치된 의존성 → 그래도 없을 때만 새로 씁니다. 요청에 없는 옵션·래퍼·설정·방어 검사·「나중을 위한」 코드·투기적 리팩터를 넣지 않습니다. 신뢰 경계의 검증, 데이터 손실을 막는 오류 처리, 보안은 줄이지 않습니다.
6. **검증**: 시작할 때 `bash rd-workflow/scripts/rd task set-status "검증 중"` 으로 전이합니다(`구현 중` 에서 `diff review 대기` 로 바로 갈 수 없습니다). 고친 영역에 맞는 범위만. 제품 코드는 `bash rd-workflow/scripts/{test,lint,typecheck,build}.sh` (프로젝트가 교체한 경우), 워크플로 인프라는 고친 스크립트의 테스트 파일(`self_test.sh <테스트 파일...>`, 그룹·전수는 템플릿 배포 전). 증거를 남기는 `verify_record.sh` 는 커밋된 트리만 받으므로 그 전에 작업물을 커밋합니다(`git add`·`git commit` 분리). 새 단언이 실수를 잡는지 의심되면 `rd-workflow/docs/guides/mutation-check.md` 「절차」로 변이를 확인할 수 있습니다(선택). 확인했으면 결과를 `/final-diff-review` Author 첫 턴에 싣습니다.
7. **커밋 전 재분류**: `git status --porcelain` + `git diff --name-only <baseline>..HEAD` 의 변경 집합을 신호표와 대조합니다. `full` 신호가 있으면(하향 근거에 적은 신호는 제외 — WORKFLOW.md 「커밋 전 재분류와 상향」) 이 skill 을 멈추고 등급 상향을 한 줄로 알린 뒤 `/request-to-reviewed-plan` 으로 넘깁니다(브랜치 유지, spec/plan 정식 작성). Status 는 `검증 중` 그대로 넘깁니다 — `/request-to-reviewed-plan` 이 `구현 중` 을 거쳐 `spec/plan 작성 중` 으로 옮깁니다. 벗어나지 않으면 `## Risk Tier` 를 확정합니다.
8. `bash rd-workflow/scripts/rd task set-status "diff review 대기"` 로 전이하고 `CURRENT_TASK.md` 를 갱신한 뒤, 작업물과 set-status 가 알린 「커밋할 파일」 을 커밋합니다(리뷰는 HEAD 를 보므로 커밋하지 않은 상태 파일은 낡은 채로 리뷰됩니다). 그다음 **`/final-diff-review` 로 넘깁니다. `standard` 는 이 단계를 건너뛰지 않습니다.**

## Final output

- 시작 보고 블록(필드는 WORKFLOW.md 위험 등급 절의 정본 목록 — 여기서 다시 열거하지 않습니다) 을 1단계 직후 1회 냈는지
- What changed
- Verification status
- 재분류 결과 (유지 / 상향)
- `Next recommended skill: /final-diff-review`
- Any blocker that still needs user input
