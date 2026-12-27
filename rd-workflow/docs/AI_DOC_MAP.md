# AI Doc Map

이 프로젝트의 AI 워크플로 문서 위치를 정리합니다.

## 루트 문서

| 파일 | 역할 |
|------|------|
| AGENTS.md | 프로젝트 규칙 (모든 AI 공통) |
| CLAUDE.md | @AGENTS.md import + rd-workflow 규칙 목차 |
| .claude/rules/rd-workflow/ | rd-workflow AI 실행 규칙 |
| PROJECT_CONTEXT.md | 프로젝트/도메인 메타데이터 |
| REQUEST.md | 현재 작업 요청서 |
| CURRENT_TASK.md | 진행 중인 작업 상태 |
| WORKING_WITH_AI.md | 사용자 치트시트 |

## rd-workflow/docs/

| 경로 | 역할 |
|------|------|
| flows/WORKFLOW.md | 위험 등급 판정·등급별 절차·기본 분기 (머리의 상황 색인) |
| flows/PROMOTE.md | promote 단계(문서 이관·세션 기동·작업 세션 모델 기준·취소) |
| flows/LIGHT.md | light 등급 체크리스트와 light 줄기 체크리스트 |
| flows/AUTONOMY.md | 자율 실행 공용 규칙(멈추지 않기·중단 조건) |
| flows/EXECUTION_MODE.md | 기본 실행 모드 판정 규칙 |
| flows/PUBLISH.md | 발행 승인과 순서, `아카이브 보류` (머리의 상황 색인) |
| flows/TEAM_PR.md | 팀 저장소 PR 반영과 직접 설치 PR 발행 |
| prompts/review/ | 리뷰 평가 프롬프트 |
| guides/setup.md | 초기 설정 가이드 (수동) |
| guides/setup_with_claude.md | Claude 실행 설치 가이드 (권장) |
| [guides/team-overlay-fresh-install.md](guides/team-overlay-fresh-install.md) | 팀 프로젝트 개인 설치 (submodule 구조) |
| [guides/team-overlay-migration.md](guides/team-overlay-migration.md) | 기존 설치를 submodule 구조로 이관 |
| [guides/test-cost.md](guides/test-cost.md) | 테스트 비용 점검 (테스트를 만들 때·spec/plan·리뷰에서 점검할 다섯 항목) |
| [guides/mutation-check.md](guides/mutation-check.md) | 변이 확인 규약 (새 부정 명제·회귀 단언의 FAIL 확인) |
| [guides/session-backends.md](guides/session-backends.md) | 세션 백엔드(터미널 herdr·herdr app·Orca) 동작 표와 백엔드를 더하는 순서 |

## rd-workflow-workspace/

| 경로 | 역할 |
|------|------|
| specs/base/ | 새 산출물 spec |
| specs/changes/ | 기존 산출물 변경 spec |
| plans/ | 실행 계획 |
| backlog/ | Future Requests, 아카이브 |
| reports/completions/ | 작업 완료 보고서 |
| reports/reviews/ | 리뷰 세션 요약 |
| reports/verifications/ | 검증 결과 |

## rd-workflow/scripts/

| 경로 | 역할 |
|------|------|
| test.sh | 테스트 실행 |
| lint.sh | 린트 실행 |
| typecheck.sh | 타입 검사 실행 |
| prepare_review_pipeline.sh | 리뷰 세션 생성 |
| run_review_turn.sh | 리뷰 턴 실행 |
| review_common.sh | 리뷰 공통 함수 |
| adapter_claude.sh | Claude CLI 어댑터 |

## rd-workflow/claude_skills/

| 스킬 | 역할 |
|------|------|
| workflow-router | 다음 단계 라우팅 |
| request-to-reviewed-plan | 요청 → 리뷰된 plan |
| brainstorming | 설계 문답 (`full` spec 전, 외부 원본 사본) |
| small-task-implement | `standard` 등급 바로 실행 |
| final-diff-review | 최종 diff 리뷰 |
| fr | Future Request 관리 |
| fr-do-all | 활성 FR 을 끝까지 처리하고 보고 (사용자가 직접 입력) |
| autopilot | 자율 파이프라인 실행 |
