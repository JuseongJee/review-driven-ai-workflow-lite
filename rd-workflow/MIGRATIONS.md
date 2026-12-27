# Migrations

템플릿 구조 변경 시 기존 프로젝트에 적용할 마이그레이션 목록.
`sync_template.sh migrate pre|post` 가 **clone 된 템플릿의 스크립트**로 이 항목들을 처리합니다. 각 항목의 `**처리**:` 줄이 처리 방식(자동·판단·안내·혼합)을 밝힙니다. 판단 항목과 안내는 Claude 가 **clone 된 템플릿의 이 문서**를 읽고 사용자와 함께 처리합니다.

## 항목 추가 규칙

**보존 파일의 정의 문구를 바꾸는 배포는 그 문구를 갱신하는 마이그레이션 항목을 동반합니다.**

`sync_template.sh policy` 가 보존 파일로 내는 파일은 동기화가 덮지 않습니다. 그래서 배포가
그 파일의 **정의 문구**(상태 값·종류 값 목록, 규약 서술 등)를 바꾸면 기존 프로젝트의 문구는
구버전에 묶입니다. 그 문구를 검사하는 self_test 스텝이 있으면 **sync 직후 반드시 실패**하며,
신규 부트스트랩 프로젝트만 통과합니다.

새 어휘·새 규약을 도입할 때는 다음을 함께 확인하십시오.

1. 바뀐 문구가 보존 파일에 있는가 (`sync_template.sh policy` 의 `미전파`·`부재 시 생성`·`조건부 보존` 행 대조)
2. 그 문구를 검사하는 스텝이 있는가 (`scripts/test_*.sh` 에서 해당 파일을 grep 하는지 확인)
3. 둘 다 참이면 이 문서에 마이그레이션 항목을 추가한다 — 조건·실행·**보존 범위**(사용자
   데이터를 건드리지 않는 경계)를 명시하고, 스크립트 동작은 재실행이 안전해야 합니다

이 규칙이 없어 실제로 발생한 사례: FR status 어휘 `blocked` 도입 시 정의처
`rd-workflow-workspace/backlog/FUTURE_REQUESTS.md` 가 보존 대상인데 갱신 항목이 없어,
FR 항목을 가진 모든 기존 프로젝트가 sync 직후 `test_fr_blocked_status.sh` 로 실패했습니다
(M009 가 그 뒤처리입니다).

**새 항목은 스크립트에 등록합니다.** `rd-workflow/scripts/_tpl_migrate.py` 의 `REGISTRY` 에 `_entry(<분류>, <단계>, <안내 기준 날짜>, detect=…, notice=…)` 로 한 줄을 더하고, 단계 순서 목록(`PRE_ORDER`·`POST_DETECT`·`POST_NOTICE`)에 넣습니다.

- 분류는 `auto`(상태 판정만으로 적용)·`ask`(판단 필요 — 감지만 하고 `ASK`)·`notice`(안내)·`mixed`(혼합)·`procedure`(절차 지시) 입니다. 「판단 필요」 항목을 `auto` 로 등록하지 않습니다.
- 안내의 기준 날짜는 그 항목을 이 문서에 더한 커밋 날짜입니다. 이전 VERSION 의 날짜가 기준 날짜 이하면 `NOTICE` 를 냅니다.
- 이 문서의 항목 제목은 `## M<숫자>: <제목>` 형식을 지킵니다. 등록하지 않은 항목은 `migrate post` 가 `<Mxxx><TAB>ASK<TAB>스크립트에 없는 항목 — MIGRATIONS.md 를 읽고 처리하십시오` 로 냅니다. 조용히 건너뛰지 않습니다.
- 항목마다 `**처리**:` 줄에 처리 방식(자동·판단·안내·혼합)과 하위 명령을 적습니다. 실행 스니펫은 이 문서에 두지 않습니다. 동작의 정본은 스크립트입니다.

---

## M000: sync 절차 문서 권위 전환

**처리**: 절차 지시 (`migrate pre` 는 `NOOP`). 하위 명령이 clone 의 스크립트로 실행되고, `sync_template.md` 1단계가 clone 문서의 권위를 정하므로 충족됩니다.

**조건**: 프로젝트의 sync 절차 문서(`rd-workflow/docs/guides/sync_template.md`, 구버전 구조면 `ai/docs/guides/sync_template.md`)가 clone된 템플릿의 `rd-workflow/docs/guides/sync_template.md`와 내용이 다르거나 프로젝트에 없을 때. 판별은 `cmp -s <로컬 경로> "<임시 clone 경로>/rd-workflow/docs/guides/sync_template.md"` (exit 0이 아니면 해당).

**실행 순서**: 다른 모든 마이그레이션 항목과 sync 절차 단계보다 **먼저** 평가·실행합니다.

**실행 절차**:
1. `<임시 clone 경로>/rd-workflow/docs/guides/sync_template.md`를 읽습니다.
2. 이 시점 이후의 **모든 동기화 절차(0단계 시점 확인부터 완료 보고까지)를 clone된 sync_template.md를 권위 문서로** 실행합니다. 프로젝트 로컬 절차 문서와 로컬 skill의 절차 요약은 이번 동기화에서 따르지 않습니다.
3. 로컬 절차 문서 기준으로 이미 수행한 단계(예: 파일 분류, 사용자 확인)가 있으면 clone 문서 기준으로 다시 수행합니다.
4. 나머지 마이그레이션 항목의 실행 순서·적용 시점 규칙(실행 순서는 `_tpl_migrate.py` 의 `PRE_ORDER`·`POST_DETECT`·`POST_NOTICE` 가 정하며, M004는 동기화 후 등)은 이 항목 이후에도 clone된 스크립트와 `MIGRATIONS.md` 기준으로 유지됩니다.

**주의**:
- 이 항목은 파일을 변경하지 않는 **절차 지시**입니다. 프로젝트의 sync_template.md 파일 자체는 이후 동기화 단계에서 clone 내용으로 갱신됩니다.
- 대표 사례 (v1 → v2, VERSION 2026-06-09 배포본): v1 절차 문서는 스크립트 동기화 범위를 "review pipeline 관련"으로 한정하고, 보존 목록에 `README.md`가 없으며, 0단계(업그레이드 시점 확인)가 없습니다. v1 문서로 sync하면 v2에서 변경된 hooks/lifecycle 스크립트가 갱신되지 않아 task-state 마이그레이션(M004) 이후 active-fr을 읽는 구버전 스크립트가 오동작할 수 있고, 프로젝트 README가 배포 repo의 GitHub용 README로 덮일 수 있습니다.

## M001: `ai/` → `rd-workflow/` 디렉토리 rename

**처리**: 판단 (`migrate pre` 가 감지만 하고 `ASK` 를 냅니다. 나머지 항목은 실행하지 않고 exit 3, `classify` 도 exit 3). 아래 절차는 Claude 가 사용자와 함께 수행한 뒤 `classify` 부터 다시 합니다.

**조건**: 프로젝트 루트에 `ai/` 디렉토리가 존재하고 `rd-workflow/`가 없을 때

**실행 절차**:
1. `git mv ai rd-workflow` (git 추적 중이면) 또는 `mv ai rd-workflow` (아니면)
2. 아래 파일들에서 `ai/` 경로 참조를 `rd-workflow/`로 일괄 치환:
   - `CLAUDE.md`, `PROJECT_CONTEXT.md`, `WORKING_WITH_AI.md`
   - `.claude/settings.json` (hooks 경로)
   - `rd-workflow/` 하위 스크립트, skill, 문서 파일
3. `rd-workflow-workspace/reports/`, `rd-workflow-workspace/backlog/request-archive/`, `rd-workflow-workspace/specs/`, `rd-workflow-workspace/handoffs/`는 과거 기록이므로 치환하지 않음
4. 치환 시 URL의 `.ai/` (예: `claude.ai/code`)는 보존해야 함 — `(?<!\.)ai/` 패턴 사용
5. 스크립트 문법 검증: `find rd-workflow/scripts -name "*.sh" -exec bash -n {} \;`

**주의**: `.claude/settings.json`의 hooks에 `ai/scripts/` 경로가 있으면 반드시 `rd-workflow/scripts/`로 변경해야 세션 시작 훅이 작동합니다.

## M002: `rd-workflow/workspace/` → `rd-workflow-workspace/` 분리

**처리**: 판단 (`migrate pre` 가 감지만 하고 `ASK` 를 냅니다. 나머지 항목은 실행하지 않고 exit 3, `classify` 도 exit 3). 아래 절차는 Claude 가 사용자와 함께 수행한 뒤 `classify` 부터 다시 합니다.

**조건**: `rd-workflow/workspace/` 디렉토리가 존재하고 루트에 `rd-workflow-workspace/`가 없을 때

**실행 절차**:
1. `git mv rd-workflow/workspace rd-workflow-workspace` (git 추적 중이면) 또는 `mv rd-workflow/workspace rd-workflow-workspace`
2. 아래 파일들에서 `rd-workflow/workspace/` 경로 참조를 `rd-workflow-workspace/`로 일괄 치환:
   - `CLAUDE.md`, `PROJECT_CONTEXT.md`
   - `rd-workflow/` 하위 스크립트, skill, 문서 파일
3. `rd-workflow-workspace/reports/`, `rd-workflow-workspace/backlog/request-archive/`, `rd-workflow-workspace/specs/`, `rd-workflow-workspace/handoffs/`는 과거 기록이므로 치환하지 않음

**참고**: M001과 M002는 동시에 적용될 수 있습니다. M001을 먼저 실행한 후 M002를 실행합니다.

## M003: v2 설정 파일 reconciliation (`.claude/settings.json` hooks + `.gitignore`)

**처리**: 자동 (`migrate pre`, M005·M008 다음).

**조건** (둘 중 하나라도 해당):
- 프로젝트 `.claude/settings.json`의 hooks에 clone된 템플릿 `.claude/settings.json`의 hook 항목이 하나 이상 없을 때
- 프로젝트 `.gitignore`에 clone된 템플릿 `.gitignore`의 유효 라인(빈 줄·주석 제외)이 하나 이상 없을 때

**동작**:
1. 프로젝트에 `.claude/settings.json` 이 없으면(`.claude/` 디렉토리 부재 포함) clone 판을 복사하고 hooks 대조를 건너뜁니다. 세부 줄은 `M003: settings.json 없음 — 템플릿 판을 복사했습니다` 입니다.
2. hooks 대조: clone 된 템플릿 `.claude/settings.json` 의 각 hook 항목(event → matcher → command 단위)을 프로젝트와 대조하고, **부재 항목만** 같은 event/matcher 아래에 추가합니다. 세부 줄은 `M003: added <N>` 과 두 칸 들여쓴 `+ <event> / <matcher> / <command>` 입니다.
3. `.gitignore` 대조: clone 된 템플릿 `.gitignore` 의 유효 라인(빈 줄·주석 제외) 가운데 프로젝트 `.gitignore` 에 정확히 일치하는 줄이 없는 것만 파일 끝에 추가합니다. 세부 줄은 `.gitignore: added <N>` 과 `+ <라인>` 입니다.
4. 둘 다 없으면 `M003: 해당 없음` 입니다.

**판단 때 할 일**: 프로젝트 settings 의 parse·형식 오류는 `FAIL` 이고 병합을 시도하지 않습니다. 사용자에게 보고한 뒤 선택을 받습니다 — (a) 수동 복구 후 재시도, (b) 기존 파일을 `.claude/settings.json.bak` 으로 백업하고 clone 된 파일로 대체.

**주의**:
- 프로젝트 고유 hook·permissions 등 **기존 항목은 수정·삭제하지 않습니다.** 대조는 추가 방향으로만 동작합니다.
- 대조 기준은 항상 clone된 템플릿 파일입니다 (full/lite 산출물 차이에 자동 정합).
- **이 "추가 방향으로만" 규약은 "표기 차이는 앞선 항목이 먼저 정규화한다" 는 전제 위에 있습니다.** 동일성 판정이 command 문자열 **정확 일치**이므로, 같은 스크립트를 가리키는 표기가 프로젝트와 템플릿에서 다르면 이 항목은 그것을 "부재" 로 읽어 **같은 hook 을 이중 등록**합니다. 그래서 표기 정규화는 **M008 이 M003 보다 먼저** 처리합니다. 앞으로 hook command 표기를 바꿀 때는 M003 을 고치는 대신 **정규화 항목을 하나 추가**하십시오 — 그러지 않으면 같은 사고가 반복됩니다 (실제 발생: 2026-08-21, 구 상대경로 표기 프로젝트에서 hook 4건이 8건으로).

## M004: task-state 마이그레이션 트리거

**처리**: 자동 (`migrate post`, 동기화 후). `rd task status` 가 exit 3 이면 `ASK` 입니다 — 아래 3번의 수동 복구는 사용자가 합니다.

**조건**: `rd-workflow-workspace/.lifecycle/task-state`가 없고 `rd-workflow/scripts/rd`가 존재할 때 (sync 직후의 pre-migration 상태)

**적용 시점**: 이 항목은 다른 항목과 달리 **동기화 실행(파일 복사) 이후**에 조건을 확인하고 실행합니다. 구버전 프로젝트에는 `rd-workflow/scripts/rd`가 이번 동기화로 처음 들어오므로, 동기화 전에 조건을 평가하면 건너뛰게 됩니다.

**실행 절차**:
1. `bash rd-workflow/scripts/rd task status`를 1회 실행합니다.
2. exit 0이고 `rd-workflow-workspace/.lifecycle/task-state`가 생성/존재하면 완료입니다. 마이그레이션이 수행되었다면(stderr 안내 출력) tracked 변경(active-fr 삭제·task-state 생성)을 다음 정규 커밋에 포함하라고 사용자에게 안내합니다.
3. exit 3이면 `CURRENT_TASK.md`의 `## Status`를 canonical 10종 중 하나로 수동 복구한 뒤 재실행합니다. 복구 절차는 `rd-workflow/docs/guides/task-state-guide.md`의 "실패 시 복구"를 참조합니다.

**주의**: 마이그레이션이 만든 변경은 자동 커밋하지 않습니다 ("다음 정규 커밋에 편승" 계약 — LC-20 archive clean 검증은 이 변경이 커밋된 상태를 전제합니다).

## M005: 템플릿 유래 stale hook 제거 (`.claude/settings.json`)

**처리**: 자동 (`migrate pre`, M003 보다 먼저).

**조건**: 프로젝트 `.claude/settings.json`에 아래 3가지를 모두 만족하는 hook 항목이 하나 이상 있을 때:

1. hook command 문자열이 `rd-workflow/scripts/hooks/` 하위 스크립트를 가리킨다 (템플릿 유래 항목 한정 — 그 외 경로의 프로젝트 고유 hook은 검사 대상이 아님)
2. 그 스크립트가 clone된 템플릿 산출물에 존재하지 않는다
3. 같은 event/matcher 아래 동일 command 문자열의 hook 항목이 clone된 템플릿 `.claude/settings.json`에도 존재하지 않는다

비교 단위는 M003과 동일한 event → matcher → command 3요소이며, 동일성은 command 문자열 전체의 정확 일치로 판단합니다.

**실행 순서**: M005는 **M003보다 먼저** 실행합니다 (제거 후 추가). 제거를 먼저 수행하면 M003이 대조할 프로젝트 상태가 깨끗해지고, M003이 방금 추가한 유효 항목을 재검사하지 않습니다.

**동작**: `.claude/settings.json` 이 없으면 해당 없음입니다. 3중 조건에 걸린 hook 항목을 지우고, 비게 된 group 과 event 를 함께 지웁니다. 원본은 같은 디렉터리 임시 파일 + `os.replace` 로 교체하고, symlink 면 실경로에서 교체하고 권한을 잇습니다.

**출력**: 지운 항목마다 `removed: <event> / <matcher 또는 (matcher 없음)> / <command>` 줄을 냅니다. 지울 것이 없으면 `removed: 없음` 이고 파일은 바뀌지 않습니다. 이 줄을 9단계 보고에 옮깁니다. parse 실패는 `FAIL` 이고 제거를 시도하지 않습니다.

**예시 (대표 사례)**: 2026-08-20 게이트 정리 이전 템플릿으로 부트스트랩한 프로젝트에는 PreToolUse/Bash에 `bash rd-workflow/scripts/hooks/pre_commit_verify.sh` 등록이 남아 있으나, 그 스크립트는 지금 산출물에 존재하지 않고 템플릿 `.claude/settings.json`에도 등록이 없습니다. 3중 조건에 걸려 이 항목만 제거되고, 스크립트가 존재하는 나머지 hook 등록은 보존됩니다.

**주의**:
- 프로젝트 고유 hook(command가 `rd-workflow/scripts/hooks/` 하위를 가리키지 않는 항목)은 검사 대상이 아니며 절대 제거되지 않습니다.
- 스크립트가 clone에 존재하면 조건 2가 성립하지 않습니다 — full/lite 산출물 차이와 게이트 제거 여부에 자동 정합합니다.
- 대조 기준은 항상 clone된 템플릿 파일입니다.
- 제거가 수행되면 JSON 재직렬화로 들여쓰기가 2칸으로 정규화될 수 있습니다.

## M006: source-fr 계약 구현 — archive gate enforcement 활성화

**처리**: 안내 (`migrate post`, 이전 VERSION 이 2026-08-03 이하일 때 `NOTICE`).

**조건**: VERSION 2026-08-03 이후 템플릿으로 동기화하는 모든 프로젝트.

**동작 변화**:
1. promote가 task-state `source-fr`를 실제로 기록합니다 (`promote.sh`: `--source-fr` 인자 > `REQUEST.md ## Source FR` 추론 > `-`; `rd task guard --mode promote`: 인자 없으면 `-` 리셋).
2. `pre_commit_archive_gate.sh`가 path 형식(백틱 포함) `Source FR`을 올바르게 해석합니다. **이전에는 path 형식에서 enforcement가 조용히 무력화되어 통과하던 커밋이, 이제 diff review 종결 + FR 미아카이브 상태에서 차단됩니다 (exit 2).**

**대응**: 차단 메시지가 나오면 REQUEST 아카이브(FR status done 처리)를 먼저 실행한 뒤 커밋합니다. stale `source-fr` 정정은 `bash rd-workflow/scripts/rd task set-source-fr <path|->`를 사용합니다.

## M007: 게이트 정리 — 값어치를 증명하지 못한 hook 제거

**처리**: 안내 (`migrate post`, 이전 VERSION 이 2026-08-20 이하일 때 `NOTICE`). hook 등록 제거는 M005 가 자동으로 처리합니다.

**조건**: VERSION 2026-08-20 이후 템플릿으로 동기화하는 모든 프로젝트.

**동작 변화**: 아래 hook 스크립트가 템플릿에서 사라집니다.

| 제거된 hook | 사라진 동작 |
|---|---|
| `hooks/pre_commit_verify.sh` | 커밋 전 staged 경로 기반 검증 실행·전수 검증 증명 대조 |
| `hooks/pre_commit_review_gate.sh` | diff review 미종결 중 archive 신호 커밋 차단 |
| `hooks/fr_branch_gate.sh` | 기본 브랜치 직접 커밋 차단 (`RD_LIFECYCLE_BYPASS_REASON` 우회) |
| `hooks/stop_task_save_reminder.sh` | 세션 종료 시 진행 상태 저장 넛지 |
| `hooks/edit_provenance_record.sh` + `_edit_provenance_common.sh` | 편집 출처 기록 (위 넛지의 판정 근거) |
| `hooks/implementation_gate.sh` 의 **단계 게이트** | 리뷰 대기 단계에서 구현 파일 수정 차단 |

**유지되는 것** (혼동 주의):
- `hooks/pre_commit_archive_gate.sh` — FR 미아카이브 커밋 차단. 그대로 동작합니다.
- `hooks/implementation_gate.sh` 의 **subagent 주체 게이트** — 병렬 구현자가 `CURRENT_TASK.md`·`REQUEST.md`·`task-state` 를 쓰는 것을 계속 차단합니다. hook 파일 자체는 남으므로 등록을 지우지 마십시오.
- `hooks/session_start.sh` — 그대로 동작합니다.
- `lifecycle/archive.sh` 의 `archive_review_precheck` — 아카이브 시점의 리뷰 종결 확인. 강화도 완화도 하지 않았습니다.

**아카이브 검증 게이트에 관하여**: 이 마이그레이션의 초기 버전은 `lifecycle/archive.sh` 에 `archive_selftest_gate` 를 신설해 아카이브마다 `self_test.sh consumer` 통과를 강제했습니다. 2026-09-03 에 그 게이트와 smoke 감축 엔진을 걷어냈습니다 — 구현 직후 돌린 검증을 아카이브가 다시 돌려 얻는 것이 없었고, 아카이브마다 15~20분을 썼습니다. 지금 템플릿에는 그 게이트가 없으며, 검증은 구현 직후 `bash rd-workflow/scripts/self_test.sh [그룹...]` 로 사람이 돌리고 final diff review 가 결과를 확인합니다.

**실행 절차**:
1. `.claude/settings.json` 의 stale hook 등록 제거는 **M005 가 그대로 처리합니다.** 제거된 5개 스크립트는 clone 에 존재하지 않고 템플릿 `.claude/settings.json` 에도 등록이 없으므로 M005 의 3중 조건에 걸립니다. M007 을 위해 따로 할 일이 없습니다.
2. M005 실행 후 `.claude/settings.json` 의 `Stop` · `PostToolUse` 이벤트가 비어 남을 수 있습니다. M005 가 빈 event 를 지우므로 추가 조치는 불필요합니다.
3. 런타임 잔여물 정리 (선택, 판정에 영향 없음):
   - `rd-workflow-workspace/.lifecycle/verify-cache`
   - `rd-workflow-workspace/.lifecycle/edit-provenance.d/`
   두 항목은 `.gitignore` 에 그대로 남겨 두었습니다 — 지우지 않고 두어도 아카이브 게이트를 막지 않습니다.

**주의**:
- **`RD_LIFECYCLE_BYPASS_REASON=<reason>` 접두는 이 이전에서는 lifecycle 스크립트에 남겼고, 2026-12-23 에 지웠습니다.** 옛 hook 은 AI 가 실행하는 명령 문자열만 보므로 스크립트 안의 접두는 읽힌 적이 없습니다. hook 사본이 남은 프로젝트에서도 lifecycle 스크립트의 동작은 같습니다.
- 단계 게이트가 사라졌으므로 "리뷰 대기 중에는 구현 파일을 못 고친다" 는 **더 이상 기계가 강제하지 않습니다.** `CLAUDE.md` 의 Review 규칙을 사람과 AI 가 지킵니다.

## M008: hook command 경로 표기 정규화 (`.claude/settings.json`)

**처리**: 자동 (`migrate pre`, M005 다음·M003 앞).

**조건**: 프로젝트 `.claude/settings.json` 의 `hooks` 아래 어느 `command` 든 접두가 정확히 `bash rd-workflow/scripts/hooks/` 인 항목이 하나 이상 있을 때.

**실행 순서**: **M005 → M008 → M003** 입니다. M005(제거) 다음, **M003 보다 먼저** 실행합니다 — "정규화 후 대조" 순서입니다.

**왜 필요한가**: hook command 표기가 `bash rd-workflow/scripts/hooks/X` 에서 `bash "${CLAUDE_PROJECT_DIR:-.}"/rd-workflow/scripts/hooks/X` 로 바뀌었습니다. 구 표기는 **cwd 의존**이라 프로젝트 루트가 아닌 곳에서 hook 이 조용히 실패합니다. 그리고 M003 의 동일성 판정이 command 문자열 **정확 일치**이므로, 정규화 없이 M003 을 돌리면 같은 스크립트를 가리키는 템플릿 항목을 "부재" 로 읽어 **같은 hook 을 이중 등록**합니다 (실측: hook 4건 → 8건).

**계약**:
- **대상**: `hooks` 아래 모든 event/group 의 `command` 중 접두가 정확히 `bash rd-workflow/scripts/hooks/` 인 것만. **`command` 가 없거나 문자열이 아닌 item**(프로젝트 고유 prompt·agent 형태 등)은 정규화도 중복 판정도 하지 않고 내용·순서를 그대로 보존합니다.
- **치환**: `bash rd-workflow/scripts/hooks/X` → `bash "${CLAUDE_PROJECT_DIR:-.}"/rd-workflow/scripts/hooks/X`
- **보존**: 그 밖의 command(프로젝트 고유 hook), event 순서, group 순서, `matcher`·`timeout` 등 다른 필드는 그대로 둡니다.
- **접기(first-wins)**: 정규화 후 **같은 group 안에서** command 가 같은 항목이 둘 이상이면 **등장 순서상 처음 항목 전체를 남기고 나머지 항목을 버립니다.** 부가 필드가 서로 다르면 살아남은 항목의 필드가 결과이며, 버려진 항목의 필드는 유지되지 않습니다 ("다른 필드 보존" 은 접히지 않은 항목에 적용되는 규칙입니다).
- **group 경계**: 같은 matcher 를 가진 group 이 여럿이면 **각 group 을 독립으로 처리**하고 group 을 합치지 않습니다. group 을 합치면 matcher 그룹핑 의미가 바뀌고 무관한 hook 순서가 흐트러지기 때문입니다. 다른 event·다른 matcher 는 접지 않습니다. 여러 group 에 같은 command 가 걸쳐 있으면 접지 않고 **알림만** 냅니다.
- **멱등**: 신 표기만 있는 입력에 다시 실행하면 무변경이며 **파일을 재작성하지 않습니다**(mtime 도 그대로).
- **안전**: parse 또는 schema 오류는 **원본 byte 를 바꾸지 않고 실패**합니다. 변경이 있을 때만 같은 디렉터리 임시 파일에 쓴 뒤 `os.replace` 로 **원자 교체**합니다.

**출력**: `M008: 표기 정규화 <N>건, 중복 접기 <N>건`, 또는 `M008: 변경 없음 (이미 정규화됨) — 파일을 재작성하지 않았습니다` 입니다. settings 가 없으면 `M008: .claude/settings.json 없음 — 해당 없음`, `hooks` 키가 없으면 `M008: hooks 키 없음 — 무변경` 입니다. 여러 group 에 같은 command 가 걸쳐 있으면 `M008 알림: …` 줄을 냅니다. parse·schema 오류는 `FAIL` 이고 원본을 바꾸지 않습니다.

**주의**: 이 항목이 만든 변경은 자동 커밋하지 않고 다음 정규 커밋에 편승시킵니다 (M004 와 같은 계약).

## M009: 보존 파일 정의 문구 — FR status `blocked` (`FUTURE_REQUESTS.md`)

**처리**: 자동 (`migrate pre`).

**조건**: 프로젝트 `rd-workflow-workspace/backlog/FUTURE_REQUESTS.md` 의 「상태 값」 또는
「파일 분리」 섹션에 `blocked` 서술이 없을 때. 파일 자체가 없으면 해당 없음입니다.
「파일 분리」 는 아래 전용 행 또는 배포본의 `- **이 파일**:` 행(본문에 「`blocked` 은 인덱스에 **잔류**」)을
정식 서술로 봅니다. 옛 인덱스처럼 「## 파일 분리」 절 자체가 없으면 배포본 절을 그대로 옮겨 넣습니다.

**실행 순서**: 다른 항목과 독립입니다 (대상 파일이 `.claude/settings.json` 이 아닙니다).
순서 제약을 두지 않습니다.

**동작 범위**:
- **추가만 합니다.** 기존 행을 교체하지 않습니다 — 프로젝트가 그 행을 손댔을 수 있습니다.
- **인덱스 표와 기존 FR 항목 내용은 건드리지 않습니다.**
- 「상태 값」은 `- \`done\`` 행 앞에 넣어 배포본 순서를 따릅니다. 「파일 분리」는 **첫 목록
  항목 앞**에 넣습니다 — `test_fr_blocked_status.sh` 가 `grep -A4` 로 판정하므로 섹션 끝에
  붙이면 범위를 벗어납니다.
- **안전**: 사전검증 실패는 원본을 바꾸지 않고 종료합니다. 변경이 있을 때만 같은 디렉터리
  임시 파일에 쓴 뒤 `os.replace` 로 **원자 교체**하므로, 쓰기 도중 중단돼도 원본이 남습니다.
  기존 파일 권한을 보존합니다.
- **멱등입니다.** 판정은 **정식 항목 형태**(아래 canonical 행의 접두)로 하며, 단순 `blocked`
  문자열 포함 여부로 보지 않습니다 — 섹션에 `blocked 는 아직 미지원` 같은 메모만 있어도
  정식 정의가 없는 상태에서 건너뛰면 거짓 성공이 됩니다.

**canonical 결과** — 이 마이그레이션이 설치하는 정식 형태는 아래 두 행입니다.

```
## 상태 값
- `blocked`: 무인 드레인(ralph)이 중단조건에 걸려 set-aside 한 항목. 활성 인덱스에 잔류하되 auto-pick·`/fr pri`·`/fr push` 대상에서 제외되고 `/fr list` 에는 set-aside 요약(건수)으로만 표기. 원인 해소 후 `validated` 로 복원해 재시도

## 파일 분리
- **`blocked` 항목**: 활성 인덱스에 **잔류**합니다 (parked 처럼 별도 파일로 옮기지 않습니다). auto-pick·`/fr pri`·`/fr push` 대상에서 제외되고 `/fr list` 에는 set-aside 요약으로만 표기됩니다.
```

**신규 부트스트랩 프로젝트와 형태가 다릅니다.** 배포본 「파일 분리」는 `- **이 파일**:` 항목
본문 안에 `blocked` 서술을 품는데, 이 마이그레이션은 옛 「이 파일」 행을 **교체하지 않고**(프로젝트가
손댄 내용을 지우지 않기 위해) 전용 행을 추가합니다. 따라서 두 경로의 문장 구조가 갈리며,
**그것이 의도된 계약입니다** — 마이그레이션 경로의 정본은 위 전용 행이고, `test_sync_template.sh`
의 M009 회귀가 그 정확한 행을 oracle 로 고정합니다. 배포본 형태의 「이 파일」 행이 이미 있으면 전용 행을
더하지 않습니다(서술이 두 번 남지 않게).

**출력**: `M009: <N>개 섹션에 blocked 서술을 삽입했습니다.`(「파일 분리」 절을 옮겨 넣었으면 그 문장이 앞에 붙습니다) 또는 `M009: 두 섹션에 이미 blocked 서술이 있습니다 — 해당 없음`, 파일이 없으면 `M009: rd-workflow-workspace/backlog/FUTURE_REQUESTS.md 없음 — 해당 없음` 입니다. 실패는 `FAIL` 이고 원본을 바꾸지 않습니다.

- 「상태 값」 헤딩이 정확히 1개가 아니거나, 「파일 분리」 헤딩이 2개 이상이거나 이름이 바뀐 변형(`## 파일 분리 …`)만 있으면 실패합니다. 조치: 그 헤딩을 하나만 남기거나, 배포본의 해당 섹션 문구를 직접 옮겨 적습니다. 옮겨 적은 뒤 다시 실행해도 서술이 두 번 들어가지 않습니다.
- 섹션에 목록 항목이 없으면 실패합니다. 조치: 배포본의 해당 섹션 문구를 직접 옮겨 적습니다.

**검증**: `bash rd-workflow/scripts/test_fr_blocked_status.sh` 가 PASS 합니다.

## M010: 위험 등급(risk tier) 도입 — small-task 사용자 지정·final diff review 절대 규칙 대체

**처리**: 안내 (`migrate post`, 이전 VERSION 이 2026-09-04 이하일 때 `NOTICE`). 아래 ① `CLAUDE.md` 정리는 M013 이 대신합니다.

- 적용 대상: 2026-09-04 이전에 배포된 모든 소비 프로젝트.
- 변경: `CLAUDE.md`(우선 원칙 4·5, Intake 규칙, 핵심 절차, 절대 규칙 1항, Review 규칙 1항), `WORKFLOW.md` 위험 등급 절, `REQUEST.md` 템플릿 `## Risk Tier`, `reports/tier-log.md` 신설, skill 6종, `prepare_review_pipeline.sh` 의 Risk Tier 판독.
- 절차: `tpl update` 로 정본 문서·skill·스크립트를 받습니다. 손으로 유지하는 파일은 세 개입니다 — ① `CLAUDE.md`: 위 절을 배포본 문구로 교체(200줄 한도 유지) ② `REQUEST.md`: 진행 중 작업이 있으면 `## Source FR` 앞에 `## Risk Tier` 섹션(템플릿 참조) 을 추가합니다. 없어도 리뷰 파이프라인은 `Execution Path` 로 fallback 하므로 동작은 유지됩니다 ③ `rd-workflow-workspace/reports/tier-log.md`: 템플릿 헤더를 복사합니다(첫 `light` 마감 때 만들어도 됩니다).
- 진행 중 작업은 착수 시점 절차(사실상 `full`) 를 그대로 마치고, 다음 작업부터 등급제를 적용합니다.
- 검증: `bash rd-workflow/scripts/test_review_effort_override.sh` 의 `RT` 표 기반 케이스 통과, `grep -n "small로 판단\|스스로 small" CLAUDE.md` 0건.

## M011: 종결 마커(seal) 기반 archive precheck · `아카이브 보류` 상태 · no-fr 모드

**처리**: 판단(감지) + 안내 (`migrate post`). `.gitignore` 가 `review-seals/` 를 가리면 `ASK` 와 고칠 규칙 안내를 냅니다. 이전 VERSION 이 2026-09-06 이하면 `NOTICE` 를 냅니다.

**조건**: 종결 마커를 도입한 템플릿(`rd-workflow/scripts/rd` 에 `review seal` 서브커맨드가 있는 판)으로 동기화하는 모든 프로젝트.

**동작 변화**

1. **`archive.sh` 의 리뷰 종결 검사가 마커 파일 기준으로 바뀝니다.** 종전에는 fr tip 의 `handoffs/review_pipeline/` 세션 본문을 읽어 종결성을 판정했으나, 이제는 `rd-workflow-workspace/.lifecycle/review-seals/<session-id>.seal` 한 파일만 읽습니다. 세션 본문을 커밋하지 않는 프로젝트도 마커만 커밋하면 통과합니다.
2. **task-state 에 필드 2개가 늘었습니다.**
   - `base-commit` — 작업 시작 커밋의 full OID. `promote.sh` 가 fr 브랜치 생성 시 기록합니다. promote 를 쓰지 않는 프로젝트는 `bash rd-workflow/scripts/rd task set-base <ref>` 로 1회 설정합니다(입력이 ref 여도 OID 로 저장). diff review 의 base 판정에 쓰입니다.
   - `review-session` — final diff review 세션 id 포인터. `prepare_review_pipeline.sh` 가 diff 세션 생성 시 기록하며, 발행 게이트는 **이 포인터가 가리키는 마커 하나만** 읽습니다.
   두 필드는 `archive.sh` 의 metadata cleanup 이 baseline 으로 되돌립니다. 별도 마이그레이션 스크립트는 없습니다 — 위 경로(promote·`set-base`·diff 세션 생성)로 채워집니다. 다만 **promote 를 쓰지 않고 `--base` 도 주지 않으면 diff review 세션 생성이 `base 판정 입력이 없습니다` 로 실패**하므로, 그런 프로젝트는 첫 diff review 전에 `bash rd-workflow/scripts/rd task set-base` 를 1회 실행해야 합니다.
3. **canonical Status 에 `아카이브 보류` 가 추가됐습니다.** 「리뷰 종결·발행 대기」이며 **완료가 아닙니다.** 전이는 `diff review 대기` → `아카이브 보류` → `완료` 이고, 리뷰 후 변경이 필요하면 `아카이브 보류` → `구현 중` 으로 되돌립니다. 프로젝트 `CLAUDE.md` 의 Task Tracking 절에 있는 Status 허용값 목록에도 이 값이 들어가야 합니다. `CLAUDE.md` 는 동기화 대상이라 템플릿 판을 그대로 받으면 함께 들어오지만, 프로젝트가 이 절을 손댄 상태라면 동기화 후 목록에 `아카이브 보류` 가 있는지 직접 확인하고 없으면 추가합니다.
4. **마커 디렉터리 `rd-workflow-workspace/.lifecycle/review-seals/` 는 추적 대상입니다.** 마커는 커밋되어야 효력이 생기므로(게이트가 워킹트리가 아니라 판정 대상 commit 에서 읽습니다) 프로젝트 `.gitignore` 에 `.lifecycle/` 을 통째로 무시하는 규칙이 있으면 **제거해야 합니다.** 그대로 두면 정상 작업이 발행 시점에 `마커 없음` 으로 차단됩니다.
5. **fr 브랜치 없이 기본 브랜치에서 작업하는 no-fr 모드가 생겼습니다.** task-state 의 `fr-branch` 가 canonical `null` 일 때만 진입하며(빈 문자열·공백·`main` 등은 malformed 로 차단), 기본 브랜치가 아니거나 detached HEAD 이면 차단됩니다. 기존 fr 경로는 그대로입니다.

**발행 절차 (새 순서 — 사용자·AI 가 지킵니다)**

```
final diff review 종결
  → bash rd-workflow/scripts/rd review seal <세션 경로>
  → bash rd-workflow/scripts/rd task set-status "아카이브 보류"
  → archive 기록 커밋 (seal 파일 포함)
  → bash rd-workflow/scripts/lifecycle/archive.sh
```

`archive.sh` 의 호출 형태·인자·내부 순서는 바뀌지 않았으므로, 위 준비를 마친 뒤 곧바로 부르면 종전의 one-shot 실행과 같습니다. 다음에 할 일은 `bash rd-workflow/scripts/rd task status` 가 안내합니다.

**기존 리뷰 세션 (legacy)**

동기화 이전에 만든 세션에는 `SESSION.md` 의 `## Branch Context` 에 `review-head-oid` 가 없습니다. **그것이 legacy 의 기계적 정의**이며, 이런 세션은 리뷰 당시 커밋이 어디에도 기록되어 있지 않아 일반 `rd review seal` 이 거부합니다. 진행 중이던 작업을 마감해야 한다면 전용 경로를 씁니다.

```bash
bash rd-workflow/scripts/rd review seal --legacy-unverified "<사유>" <세션 경로>
```

- **포기하는 것**: 이 마커는 **리뷰 당시 트리를 증명하지 않습니다.** 종결 이후 코드가 변경되었어도 발행을 막지 못합니다.
- **남는 것**: 사유가 `rd-workflow-workspace/.lifecycle/review-skip-audit.log` 에 append 되고, `archive.sh` 와 `rd task status` **양쪽이 통과할 때마다 경고**를 냅니다.
- `review-head-oid` 가 **있는** 세션에 이 플래그를 쓰면 거부됩니다 — 검증 가능한 세션을 무검증으로 낮추지 않습니다.
- `--force-skip-review-check`(리뷰를 아예 건너뜀)와 구분됩니다. 이쪽은 "리뷰는 했으나 대상을 증명 못 함" 입니다.
- 진행 중 작업이 없다면 이 경로가 필요 없습니다 — 동기화 후 새로 만드는 세션은 두 OID 를 기록합니다.

## M012: 기본 실행 모드 `semi-auto` 전환 · `rd task mode` 출력 어휘 변경

**처리**: 안내 (`migrate post`, 이전 VERSION 이 2026-09-06 이하일 때 `NOTICE`).

**조건**: 이 변경 이후 템플릿으로 동기화하는 모든 프로젝트.

**동작 변화**

1. **기본 실행 모드가 `semi-auto` 가 됩니다.** `rd-workflow/config/workflow.json` 의 `default_execution_mode` 가 없거나 그 파일 자체가 없으면(= 선호를 표현한 적이 없는 상태) 종전의 `manual` 대신 `semi-auto` 로 판정합니다. 없어지는 것은 **단계 진입 대기 하나**입니다 — 착수 지시를 받은 뒤에는 단계마다 확인을 받지 않고 진행합니다.
   - **그대로인 것**: 리뷰 20턴 한도, self-review 차단(`self_review_policy=block`), 발행 승인(`archive.sh` 호출 직전 1회 질문). `REVIEW_TURN_LIMIT=50` 과 `RD_AUTOPILOT=1` 은 autopilot 전용이며 `semi-auto` 에는 붙지 않습니다.
   - **판정 불가는 종전대로 `manual` + 경고**입니다 — 파싱 실패·최상위 non-object·비허용 값·`default_execution_mode` 키 중복·regular file 이 아닌 경로(디렉터리·dangling symlink·FIFO·socket)·읽기 실패·경로의 존재와 종류를 확인하지 못한 경우. 정본 규칙과 전체 목록은 `rd-workflow/docs/flows/EXECUTION_MODE.md` 입니다.
   - Intake 규칙과 등급별 진입(`full` 의 FR 대기)은 모드와 무관하게 유지됩니다.
2. **`rd task mode` 의 출력이 `manual` 에서 `non-autopilot` 으로 바뀝니다.** 이 명령은 처음부터 실행 모드 조회가 아니라 **`RD_AUTOPILOT=1` 여부 판정기**였고, 출력 어휘가 그 의미와 어긋나 기본 모드가 `semi-auto` 인 프로젝트에서 시작 보고와 서로 다른 값을 말하게 되므로 어휘를 실제 의미에 맞췄습니다. 출력은 `autopilot` | `non-autopilot` 이며, 판정 로직 자체는 바뀌지 않았습니다. **이 값을 파싱하던 스크립트·문서가 있으면 `manual` 비교를 `non-autopilot` 으로 고쳐야 합니다.** 실행 모드(`manual`/`semi-auto`)를 알고 싶다면 이 명령이 아니라 `EXECUTION_MODE.md` 의 판정 규칙을 따릅니다.
3. **동기화가 `rd-workflow/config/workflow.json` 을 배포합니다.** 동기화 5단계 복사에서 경로가 없으면 배포본(`{"default_execution_mode": "semi-auto"}`)이 새로 놓이고, 경로가 있으면(regular file 이든 symlink 이든) 내용도 경로 종류도 손대지 않습니다. 이 복사 단계는 사용자 설정 파일의 내용을 읽어 고치거나 키를 병합하지 않습니다.
   - **다만 전체 sync 가 이 파일을 한 바이트도 건드리지 않는다는 뜻은 아닙니다.** 이어지는 5.1 절이 같은 파일에 **`defect_report_upstream` 키 하나만** 씁니다 — 그 값이 비어 있을 때에 한하며, 이미 값이 있으면 쓰지 않습니다. `default_execution_mode` 를 포함한 다른 키와 경로 종류는 그때도 바뀌지 않으므로, 이 M012 가 약속하는 실행 모드 보존은 그대로입니다. 절차는 `rd-workflow/docs/guides/sync_template.md` 5.1 절입니다.

**종전 동작을 유지하는 방법**

`rd-workflow/config/workflow.json` 에 `manual` 을 **명시**합니다. 명시된 값은 이후 동기화가 덮지 않습니다.

```json
{
  "default_execution_mode": "manual"
}
```

**자기 프로젝트가 어느 시나리오인지 판별하는 법**

```bash
ls -l rd-workflow/config/workflow.json          # 경로 유무와 종류(regular file / symlink / 그 밖)
cat rd-workflow/config/workflow.json            # 내용과 default_execution_mode 키 유무
```

- **경로가 없었다면** — 동기화가 배포본을 새로 둡니다. 그 결과 파일이 생기고 값은 `semi-auto` 입니다. 대부분의 기존 프로젝트가 여기에 해당합니다.
- **파일은 있는데 `default_execution_mode` 키가 없다면** — 파일은 그대로 두고 「키 부재 기본값」으로 `semi-auto` 로 판정합니다. 종전 동작을 원하면 위 키를 직접 추가합니다.
- **값이 `manual` 또는 `semi-auto` 로 적혀 있다면** — 그 값이 그대로 쓰입니다. 아무 조치도 필요하지 않습니다.
- **위 어디에도 해당하지 않는다면**(JSON 이 깨졌거나, 값이 허용 범위 밖이거나, 경로가 regular file 이 아니거나, 읽거나 확인할 수 없다면) — 판정 불가로 `manual` + 경고가 납니다. 경고에 적힌 원인·경로·복구 방법을 따라 고칩니다.

판정 규칙의 전체 표와 경고 문구의 최소 정보는 `rd-workflow/docs/flows/EXECUTION_MODE.md` 가 정본입니다.

## M013: CLAUDE.md 프로젝트 소유 전환 · rules 분리

**처리**: 혼합 (`migrate post` + `migrate M013 --decide`). 묻지 않는 처리(`template` 절 걷어내기·`index missing` 보충)와 사용자 결정의 반영은 스크립트가 합니다. `modified` 절의 선택만 사용자에게 묻습니다.

**조건**: clone 에 `.claude/rules/rd-workflow/` 가 있고 프로젝트에 `CLAUDE.md` 가 있으면 항상 실행합니다. 분류기 결과가 할 일을 정합니다. `template`·`modified` 행이 있으면 절을 정리합니다. `abort`·`ambiguous` 행과 분류기 오류는 자동 편집 없이 9단계 완료 보고에 넣습니다. 처리할 행이 없으면 편집 없이 보고만 합니다.

**동작 변화**

1. **`CLAUDE.md` 가 프로젝트 소유가 됩니다.** 동기화 대상에서 빠지고 보존 대상이 됩니다. 경로가 없으면 배포본이 새로 놓이고, 있으면 5단계 복사가 손대지 않습니다.
2. **템플릿 규칙이 `.claude/rules/rd-workflow/{core,task-tracking,writing-style,efficiency,commit}.md` 로 옮겨 갑니다.** 이 폴더는 템플릿 소유라 동기화가 템플릿 파일을 템플릿과 같게 맞춥니다. 폴더 안에서 템플릿에 없는 파일은 템플릿이 예전에 배포한 경로(프로젝트의 이전 배포 목록 `rd-workflow/TEMPLATE_FILES` 나 clone 의 예전 배포 경로 목록 `rd-workflow/TEMPLATE_FILES_REMOVED` 에 있음)일 때만 삭제 후보이고, 템플릿이 배포한 적 없는 파일은 프로젝트 소유로 보존합니다. `.claude/rules/` 의 그 밖 파일도 프로젝트 소유이며 보존합니다.
3. **기존 프로젝트의 `CLAUDE.md` 에 남은 템플릿 규칙 절은 이 항목이 정리합니다.** 그대로 두면 같은 규칙이 `CLAUDE.md` 와 rules 에서 두 벌로 로드됩니다.

**적용 시점**: 동기화 후(6단계, M004 와 같은 자리). rules 가 먼저 배치된 뒤에 `CLAUDE.md` 의 절을 걷어냅니다. 그래서 중간에 끊겨도 규칙이 빠지는 창이 없습니다. 끊긴 경우 최악의 상태는 "두 벌 로드" 입니다.

**지원 하한**: Claude Code 2.1.310 이상. 그 미만은 프로젝트 rules 하위 폴더 로드를 보장하지 않습니다. 버전 검사를 코드로 넣지 않았습니다. 실측이 한 버전뿐이라 하한을 단정할 근거가 없기 때문입니다.

**git 추적 확인**: 프로젝트 `.gitignore` 가 `.claude/` 를 가리면 rules 가 커밋되지 않아 다른 clone 에서 규칙이 통째로 빠집니다. `migrate post` 가 `git check-ignore -v .claude/rules/rd-workflow/core.md` 를 실행합니다. 출력이 있으면 `M013` 의 `ASK` 세부 줄 `gitignore<TAB><그 출력><TAB><고치는 방법>` 으로 냅니다. Claude 는 그 `.gitignore` 줄을 사용자에게 보여 주고 고치는 방법을 안내합니다. `.gitignore` 편집은 사용자 파일이라 스크립트가 하지 않습니다. 그 줄이 `.claude/` 또는 `.claude` 처럼 폴더 전체를 가리키면 Git 은 그 아래를 예외로 다시 포함하지 않습니다. 이때는 그 줄을 `.claude/*` 로 바꾸고 다음 줄에 `!.claude/rules/` 를 넣습니다. 그러면 `.claude/` 의 다른 파일은 계속 무시되고 rules 만 추적됩니다. 고친 뒤 같은 명령을 다시 실행해 출력이 없는지 확인합니다.

**분류기** `rd-workflow/scripts/claudemd_rules_migrate.sh` (읽기 전용):

```bash
bash rd-workflow/scripts/claudemd_rules_migrate.sh classify <project CLAUDE.md> <임시 clone 경로>
```

- 프로젝트 `CLAUDE.md` 를 `##` 절 단위로 나눕니다. `###` 이하는 상위 `##` 절에 속합니다. 첫 `##` 앞의 본문(제목 줄 제외)은 `(서두)` 절로 취급합니다.
- 출력은 절마다 한 줄 TSV `class<TAB>start<TAB>end<TAB>heading<TAB>dest` 입니다. `start`·`end` 는 그 절의 첫 줄(제목 줄)과 마지막 줄 번호(1부터)이고, `dest` 는 rules 파일 basename 또는 `-` 입니다. 마지막 줄은 `index<TAB>present|missing` 입니다(`## rd-workflow 규칙` 목차 유무).
- 종료코드는 0(정상), 2(사용법 오류), 1(입력 부재·읽기/비교 오류)입니다.
- fence 줄(앞 공백 0~3칸 뒤 ```` ``` ```` 또는 `~~~` 로 시작하는 줄)이 하나라도 있으면 `abort<TAB>fence-present` 한 줄만 냅니다. 이 경우 어떤 절도 분류하지 않고 파일 전체를 보존합니다.
- class 는 다섯입니다.
  - `keep` — 새 템플릿 `CLAUDE.md` 또는 `AGENTS.md` 에도 있는 제목(`## rd-workflow 규칙`·`## 언어`·`## 프로젝트 규칙` 등. 지시 파일을 나눈 템플릿은 프로젝트가 채우는 절을 `AGENTS.md` 에 두며, 그 절을 옮기는 것은 M025 입니다), 또는 제목 다음 줄에 `<!-- rd-workflow:project-override -->` 표식이 있는 절. `(서두)` 는 제목 줄이 없으므로 맨 앞 `#` 제목 줄을 뺀 첫 비지 않은 줄이 표식이면 `keep` 입니다. 손대지 않습니다.
  - `template` — 현재 또는 과거 템플릿의 같은 제목 절과 본문이 정확히 같은 절(구버전 미수정 포함). 걷어냅니다. `dest` 는 그 절이 옮겨 간 rules 파일입니다.
  - `modified` — 어느 판의 템플릿 제목과 같지만 본문이 어느 판과도 다른 절. 사용자에게 묻습니다.
  - `project` — 어느 판의 템플릿에도 없는 제목. 손대지 않습니다.
  - `ambiguous` — 같은 제목이 반복된 절. 손대지 않고 사용자에게 보고합니다.

**스크립트가 하는 것** (`migrate post`, 결정 없이 실행):

1. 분류기를 clone 의 사본으로 실행합니다(clone 이 권위 — M000 과 같은 원칙). 종료코드가 0 이 아니면 그 자리에서 멈추고 `FAIL`(세부 줄 `fail<TAB><원인>`)을 냅니다. 파일은 바뀌지 않습니다.
2. `abort` 면 편집하지 않고 `ASK`(세부 줄 `abort<TAB>…`)를 냅니다. 다음 행동은 사용자가 절 목록과 diff 를 보고 직접 정리한 뒤 sync 를 다시 실행하는 것입니다.
3. `template` 절을 하나씩 걷어냅니다. 매번 분류기를 다시 실행해 그 절의 현재 `start`·`end` 로 지우고, `template` 절이 없을 때까지 반복합니다. 이전 출력의 줄 번호를 재사용하지 않습니다. 걷어낸 절은 `removed<TAB><제목>` 세부 줄로 냅니다.
4. `index missing` 이면 clone 의 `CLAUDE.md` 에서 `## rd-workflow 규칙` 절을 파일 끝에 붙이고 `index<TAB>목차 절을 보충했습니다` 를 냅니다.
5. 이 시점의 `CLAUDE.md` 를 결정 기준본(git 디렉터리의 `rd-tpl-m013-base.md`)으로 저장합니다.
6. `modified` 절마다 프로젝트 판 절과 현재 rules 판 절의 diff 파일(git 디렉터리의 `rd-tpl-m013/<번호>.diff`)을 만들고 `modified<TAB><제목><TAB><diff 파일>` 세부 줄과 함께 `ASK` 를 냅니다. `ambiguous` 절은 `ambiguous<TAB><제목>` 으로 보고만 합니다.
7. 처리할 `modified` 가 없으면 `APPLIED`(걷어낸 절 또는 목차 보충이 있음) 또는 `NOOP` 입니다.

**사용자에게 묻는 것**: `modified` 절마다 diff 를 보여 주고 셋 중 하나를 받습니다. 결정은 제목으로 기록합니다(`ambiguous` 를 뺀 제목은 파일 안에서 유일합니다). 사용자 답을 받기 전에는 그 절을 바꾸지 않습니다.

- 템플릿 채택(`adopt`) → 절을 지웁니다.
- 프로젝트 판 유지(`keep`) → 절을 남기고 제목 다음 줄에 `<!-- rd-workflow:project-override -->` 표식을 넣습니다. `(서두)` 는 서두의 첫 비지 않은 줄 바로 앞에 넣습니다. 다음 sync 의 분류기는 이 절을 `keep` 으로 봅니다. 이 절과 rules 판이 함께 로드되므로, 사용자가 절 첫 줄에 대체 대상을 적도록 안내합니다.
- 보류(`defer`) → 원문 그대로 둡니다. 다음 sync 에 다시 묻습니다.

**`--decide` 로 답 넘기기**:

```bash
bash "$C/rd-workflow/scripts/sync_template.sh" migrate M013 --decide '<제목>=adopt' --decide '<제목>=keep' --decide '<제목>=defer'
```

1. 기준본이 없으면 `결정 없이 먼저 실행하십시오` 와 함께 exit 2 입니다.
2. 기준본과 현재 `CLAUDE.md` 가 다르면 사용자가 본 diff 와 지금 본문이 다를 수 있으므로 결정을 모두 버립니다. `changed<TAB>CLAUDE.md 가 결정을 받는 동안 바뀌어 다시 묻습니다` 를 내고 결정 없이 실행을 처음부터 합니다(새 기준본·새 `modified` 줄). Claude 는 사유를 알리고 다시 묻습니다.
3. 편집은 한 번에 하나씩, 매번 재분류한 범위로 합니다. 첫 처리 대상(`template` 절, 또는 결정이 `adopt`·`keep` 인 `modified` 절)을 그 절의 현재 `start`·`end` 로 편집하고 다시 분류합니다. 처리 대상이 없을 때까지 반복합니다. 반복 중에도 분류기 종료코드가 0 이 아니면 멈추고 `FAIL` 입니다. 표식을 넣은 절이 같은 실행에서 다시 처리 대상으로 나오면 표식을 거듭 넣지 않고 `FAIL` 입니다.
4. 세부 줄은 `removed`·`override`·`deferred`(보류 절 — 이 절과 rules 판이 두 벌로 로드되는 상태)·`unknown-decision`(분류 결과에 `modified` 절로 없어 반영하지 않음)·`ambiguous`·`index`·`gitignore` 입니다. 상태는 `unknown-decision`·`gitignore` 가 있으면 `ASK`, 보류 절이 남으면 `NOTICE`, 아니면 `APPLIED`·`NOOP` 입니다.
5. 끝나면 기준본을 지웁니다. 쓰기는 같은 디렉터리 임시 파일 + `os.replace` 이고, symlink 면 실경로에서 교체하고 권한을 잇습니다.

세부 줄은 9단계 완료 보고에 들어갑니다: 걷어낸 절, 유지(override)한 절, 보류한 절, `ambiguous` 절, `abort` 사유, 분류기 오류, 다음 행동.

**재실행 성질**: 걷어낸 절은 더 이상 분류되지 않습니다. override 절은 `keep` 입니다. 보류 절만 다시 `modified` 로 나옵니다. 모든 절을 정리한 프로젝트에서 다시 실행하면 `template`·`modified` 행이 0 이고 `CLAUDE.md` 는 바뀌지 않습니다.

## M014: `.turn_ready` 마커 추적 방지 · 이미 추적된 마커 안내

**처리**: 판단(감지) (`migrate post`). 추적 중인 `.turn_ready` 가 있으면 `ASK` 와 아래 명령을 세부 줄로 냅니다. 추적 해제와 커밋은 사용자가 합니다.

**조건**: 프로젝트에 추적 중인 `.turn_ready` 파일이 있을 때(`git ls-files | grep -c '\.turn_ready'` 가 0 보다 큼). 추적 중인 파일이 없으면 이 항목은 할 일이 없습니다.

**동작 변화**

1. 템플릿 `.gitignore` 에 `rd-workflow-workspace/handoffs/review_pipeline/*/.turn_ready` 가 추가되었습니다. **패턴 전파는 M003 3번의 「부재 라인만 추가」 절차가 처리합니다.** 이 항목이 따로 추가하지 않습니다. 그 결과 신규 마커와 아직 추적되지 않은 마커는 커밋에 들어가지 않습니다.
2. 마커 내용이 절대 경로에서 턴 파일 이름으로 바뀌었습니다. 소비자는 존재 여부만 확인하므로 동작은 같습니다.

**실행 절차**: 이 항목은 프로젝트 파일을 **자동으로 바꾸지 않습니다.** `.gitignore` 는 이미 추적 중인 파일에 적용되지 않으므로, 기존 마커는 사용자가 직접 추적에서 뺍니다. sync 보고에 아래 안내를 그대로 옮깁니다.

```bash
git ls-files 'rd-workflow-workspace/handoffs/review_pipeline/*/.turn_ready' | xargs git rm --cached
git commit -m "chore: 추적 중인 .turn_ready 마커 추적 해제"
```

- `git rm --cached` 는 워킹트리 파일을 지우지 않습니다. 진행 중인 리뷰 세션이 영향을 받지 않습니다.
- **완료 확인**: `git ls-files | grep -c '\.turn_ready'` 가 `0` 이면 끝입니다.
- 과거 커밋에 남은 마커는 이력 문제라 이 안내의 범위 밖입니다.


## M015: 템플릿 permissions.allow 부재 규칙 추가 (`.claude/settings.json`)

**처리**: 자동 (`migrate pre`). JSON·타입 오류는 `FAIL` 이며 원본을 바꾸지 않습니다.

**조건**: 프로젝트 `.claude/settings.json` 이 있고, clone 된 템플릿 `.claude/settings.json` 의 `permissions.allow` 규칙 가운데 프로젝트 `permissions.allow` 에 없는 것이 하나 이상 있을 때. 프로젝트에 settings 가 없으면 M003 이 템플릿 파일을 통째로 복사하므로(permissions 포함) 이 항목은 해당 없음입니다.

**실행 순서**: M005 → M008 → M003 다음(4단계 안)입니다. hooks 와 독립이므로 순서 의존은 없습니다.

**왜 필요한가**: 템플릿이 리뷰 턴 실행과 검증 실행 스크립트의 권한 허용 목록을 배포하기 시작했습니다. 기존 소비 프로젝트는 지금까지 `permissions` 가 없는 settings 를 받았으므로, 이 항목이 없으면 새 목록이 전파되지 않습니다.

**계약**:
- 선행 검증: JSON parse 에 실패하면 파일을 바꾸지 않고 `M015 실패: …` 로 보고합니다.
- `permissions` 키가 없으면 빈 dict 로, `allow` 키가 없으면 빈 list 로 만들어 진행합니다. 지금까지 배포된 settings 의 정상 상태가 키 부재입니다.
- 키가 있는데 타입이 다르면(`null` 포함 — `permissions` 가 dict 가 아니거나 `allow` 가 list 가 아님) `M015 실패: …` 를 출력하고 파일을 바꾸지 않습니다.
- 템플릿 allow 순서대로, 프로젝트 allow 에 정확히 일치하는 문자열이 없는 규칙만 끝에 추가합니다.
- `deny`·`ask`·`defaultMode` 등 다른 키와 기존 규칙의 순서·값은 바꾸지 않습니다. 프로젝트 `deny`·`ask` 에 같은 문자열이 있는 규칙도 추가합니다. deny 가 우선하므로 프로젝트 정책은 유지됩니다.
- 추가가 있을 때만 다시 씁니다(`indent=2`, `ensure_ascii=False`, 끝 개행). 출력은 `M015: added <N>` 과 추가한 규칙 목록, 또는 `M015: 해당 없음` 입니다.
- 두 번째 실행은 `M015: 해당 없음` 이고 파일을 바꾸지 않습니다.

**출력**: `M015: added <N>` 과 두 칸 들여쓴 `+ <규칙>` 줄, 또는 `M015: 해당 없음` 입니다. 실패는 `M015 실패: <원인>` 이고 파일을 바꾸지 않습니다. 템플릿 settings 에 `permissions.allow` 가 없거나 list 가 아니면 실패합니다.

**주의**:
- 프로젝트 `permissions.allow` 는 Claude Code 가 신뢰한 폴더에서만 적용됩니다. worktree 는 메인 저장소의 신뢰를 따릅니다.
- 환경 변수 접두(`REVIEW_TURN_LIMIT=`·`WAIT_TIMEOUT=`·`RD_AUTOPILOT=`)는 하나만 붙인 호출에 맞습니다. 접두 변수를 둘 이상 붙인 호출은 맞지 않으며 권한 확인이 뜹니다.
- 이 항목이 만든 변경은 자동 커밋하지 않고 다음 정규 커밋에 편승시킵니다 (M004 와 같은 계약).

## M016: 세션 자기 worktree 삭제 차단 가드 추가 (`.claude/settings.json`)

**처리**: 안내 (`migrate post`, 이전 VERSION 이 2026-11-07 이하일 때 `NOTICE`). 등록 변경은 M005·M003 이 자동으로 처리합니다.

**조건**: 이 버전 이후로 동기화하는 모든 프로젝트.

**동작 변화**: 새 Bash PreToolUse 가드(`self_worktree_delete_gate.sh`)가 세션이 쓰는 worktree 또는 그 상위 폴더를 `trash`·`rm`·`git worktree remove` 로 지우는 명령을 막습니다. 판정은 같은 명령 안의 변수·`cd`·`git -C` 를 풀어 대상 경로를 구합니다. 대상을 구할 수 없으면 통과합니다. 다음 경로는 정상으로 통과합니다.
- 기본 체크아웃 세션에서 다른 worktree 를 정리하는 명령
- worktree 안의 하위 경로를 삭제하는 명령
- 시제품 worktree 정리

**실행 절차**: 별도 스니펫이 없습니다. M005 가 옛 감시 항목 문자열을 지우고, M003 이 새 가드 등록과 새 감시 항목을 더합니다. 순서는 M005 → M008 → M003 입니다.

**사용자가 할 일**: 세션 안에서 worktree 를 지우려다 막히면 세션을 끝낸 뒤 기본 체크아웃에서 `cd <기본 체크아웃> && bash rd-workflow/scripts/rd task list` 를 실행합니다.

## M017: `/fr batch` 를 `/fr do` 로 대체 · batch manifest 폐지 · `scripts/batch/` 제거

**처리**: 판단(감지) + 안내 (`migrate post`). `rd-workflow-workspace/.batch-manifest.json` 이 있으면 `ASK` 와 남은 항목 처리 안내를 냅니다. 이전 VERSION 이 2026-11-08 이하면 `NOTICE` 를 냅니다.

**조건**: 이 버전 이후로 동기화하는 모든 프로젝트.

**동작 변화**:
- `/fr do` 가 새 진입점입니다. `/fr batch` 는 없어졌습니다(별칭으로 남겼다가 2026-12-23 에 지움). 무인 순차 실행은 `/fr do --headless` 입니다.
- batch manifest(`rd-workflow-workspace/.batch-manifest.json`)를 더는 쓰지 않습니다. `scripts/batch/` 의 `batch_manifest.sh`·`headless_result.sh`·`README.md` 와 그 테스트가 지워집니다.
- `scripts/batch/resume_candidates.sh` 는 `scripts/resume_candidates.sh` 로 옮겨졌습니다.
- `fr_relations.sh batch-draft` 서브커맨드가 없어졌습니다.
- `workflow.json` 에 선택 키 `fr_do_max_streams`(기본 `4`)가 생겼습니다. 키가 없어도 `4` 로 동작합니다.

**실행 절차**: 필수 스니펫은 없습니다. M003 이 `.gitignore` 에 아래 줄을 부재 라인으로 더합니다. 기존 `.batch-manifest.json`·`.batch-outcome-*`·`.batch-logs/` 줄은 남은 파일이 미추적으로 잡히지 않도록 그대로 둡니다.

```
rd-workflow-workspace/.lifecycle/fr-do/
```

**사용자가 할 일**:
- 진행 중이던 batch manifest 가 있으면 파일을 지우지 않고 남은 항목(`state` 가 `completed` 가 아니고 `feasibility` 가 `excluded` 가 아닌 항목)을 `/fr do <slug들>` 로 이어 처리합니다. 확인이 끝나면 manifest 파일을 직접 지웁니다.
- `scripts/batch/resume_candidates.sh` 를 직접 부르던 스크립트는 `scripts/resume_candidates.sh` 로 바꿉니다.
- `batch_manifest.sh`·`headless_result.sh` 를 직접 부르던 스크립트는 대체 경로가 없습니다. 무인 완주는 `/fr do --headless`(엔진 `ralph_drain.sh` 에 `RD_RALPH_SLUGS` 로 slug 목록 전달)로 바꿉니다.

## M018: 마감 때 팀 저장소 PR 단계 추가 · 기본 반영 방식 `pr`

**처리**: 안내 (`migrate post` 가 `NOTICE` 를 냅니다). 설정 파일을 자동으로 쓰지 않습니다. 반영 방식은 사용자가 고릅니다.

**조건**: overlay(팀 저장소를 submodule 로 둔 구조)를 쓰고 소스에서 코드를 바꾸는 모든 프로젝트. submodule 이 없는 프로젝트는 영향이 없습니다.

**동작 변화**:
- 마감 흐름에 팀 저장소 반영 단계가 생겼습니다. `rd pr open` 이 팀 브랜치를 push 하고 PR 을 만들면 Status 가 `PR 검토 중` 이 되고, 팀이 merge 한 뒤 `rd pr check --apply` 가 submodule 포인터를 옮기고 `아카이브 보류` 로 되돌립니다. 그다음에 기존 발행 절차를 씁니다.
- `rd-workflow/config/workflow.json` 에 선택 키 `team_publish` 가 생겼습니다(`mode`·`base`·`branch_prefix`·`light`·`submodules.<경로>`). 키가 없으면 기본값 `mode=pr` 로 동작합니다.
- archive 가 반영 방식 `pr`·`push` 인 submodule 의 새 포인터가 팀 대상 브랜치에 들어 있는지 확인합니다. 들어 있지 않으면 발행을 거부합니다. **안내를 놓친 기존 사용자는 업데이트 직후 첫 발행에서 거부될 수 있습니다.** 거부 메시지가 어느 submodule 인지와 다음 행동을 알립니다.
- `light` 작업이 반영 대상 submodule 을 바꾸면 `rd pr light-check` 가 `standard` 로 상향합니다(`team_publish.light` 가 `pr` 일 때).
- `rd task list` 가 `PR 검토 중` 작업마다 submodule 별 PR 상태와 다음 행동을 보입니다.
- 새 Status `PR 검토 중` 이 생겨 허용값이 11종이 됩니다.

**실행 절차**: 필수 스니펫은 없습니다. 설정 파일도 자동으로 고치지 않습니다.

**사용자가 할 일**:
- 새 흐름을 쓰려면 `gh` 를 설치하고 팀 저장소 호스트에 로그인합니다(`gh auth status`). 순서는 `rd-workflow/docs/guides/team-overlay-fresh-install.md` 의 「마감 — 팀 저장소 반영」 절에 있습니다.
- 이전 방식(팀 저장소 반영을 직접 하고 overlay 만 발행)으로 두려면 `rd-workflow/config/workflow.json` 에 `"team_publish": { "mode": "manual" }` 을 적고 커밋합니다. 일부 submodule 만 직접 반영하려면 `team_publish.submodules.<경로>.mode` 를 `manual` 로 적습니다.
- seal 을 만든 뒤 반영 방식을 바꾸려면 설정을 커밋하고 diff review 를 다시 종결해 seal 을 새로 만들어야 합니다. `workflow.json` 이 seal 보호 트리에 들어 있기 때문입니다.

## M019: 구현 subagent 모델·effort 표시 hook 추가 (`.claude/settings.json`)

**처리**: 안내 (`migrate post`, 이전 VERSION 이 2026-11-21 이하일 때 `NOTICE`). 등록 변경은 M003 이 자동으로 처리합니다.

**조건**: 이 버전 이후로 동기화하는 모든 프로젝트.

**동작 변화**: 새 PreToolUse hook(`subagent_dispatch_display.sh`, matcher `Agent`)이 Status 가 `구현 중` 일 때 Agent 호출마다 넘긴 모델·effort 와 `models.json` 설정·출처·경고를 화면에 한 줄로 보입니다. 넘긴 값이 설정과 다르면 「설정과 다름」 을 붙입니다. 표시 전용이며 호출을 막지 않습니다. 무인 실행에서는 같은 줄이 transcript 에 남습니다(찾는 방법은 `rd-workflow/claude_skills/fr/do.md` 「4. 무인」 7단계).

**실행 절차**: 별도 스니펫이 없습니다. M003 이 새 hook 등록을 더합니다.

**사용자가 할 일**: 없습니다.

## M020: 리뷰 턴 파일 추적 제외 · worktree 삭제 전 기본 체크아웃으로 복사

**처리**: 안내·판단(감지) (`migrate post`, 이전 VERSION 이 2026-12-02 이하일 때 `NOTICE`). 그 갱신을 작업 worktree(기본 체크아웃이 아닌 linked worktree)에서 하면 그 worktree 를 이유 `rd-turns-carry:` 로 잠그고(`git worktree lock`) `ASK` 와 발행 순서를 세부 줄로 냅니다(아래 「첫 발행 순서」). `.gitignore` 줄은 M003 이 더합니다.

**조건**: 이 버전 이후로 동기화하는 모든 프로젝트. `ASK` 는 작업 worktree 에서 이 버전으로 넘어갈 때만입니다.

**동작 변화**

1. 템플릿 `.gitignore` 에 `rd-workflow-workspace/handoffs/review_pipeline/*/turns/` 가 추가되었습니다. 새 리뷰 세션의 턴 파일(`turns/NNN_author.md`·`turns/NNN_reviewer.md`)은 커밋되지 않고 리뷰를 돌린 체크아웃에만 남습니다. 세션의 `SESSION.md`·`CHECKPOINT.md`·`reviewer_runs.tsv`·측정 파일과 리뷰 요약 보고(`reports/reviews/`)는 계속 커밋합니다.
2. archive 와 `rd task list` 가 작업 worktree 를 지울 때, 그 worktree 의 추적되지 않은 턴 파일을 기본 체크아웃의 같은 경로로 복사한 뒤 지웁니다. 출력에 「리뷰 턴 파일 N개를 기본 체크아웃(<경로>)으로 옮겼습니다」 가 나옵니다.
3. 기본 체크아웃의 같은 경로에 다른 내용이 있거나 복사가 실패하면 worktree 를 지우지 않습니다. archive 는 정리 잔여로, `rd task list` 는 정리 보류로 사유와 `cmp` 확인 명령을 보입니다. 두 파일을 비교해 남길 쪽을 정리한 뒤 기본 체크아웃에서 `rd task list` 를 다시 실행합니다.
4. `rd task list` 의 「정리 대기」 행, 직접 PR 마감의 수동 정리, promote 의 등록 경로 정리 안내도 턴 파일을 복사한 뒤에만 worktree 를 지우는 명령을 보입니다.
5. 한계: 다른 컴퓨터의 clone 에서 진행 중인 리뷰를 이어 가면 그쪽에는 턴 파일이 없습니다.

**첫 발행 순서**: 이 버전을 fr 브랜치 작업으로 들여오고 그 작업 안에서 리뷰를 돌렸다면, 그 작업은 **작업 worktree 안에서** `archive.sh` 로 발행합니다. 기본 체크아웃에서 `archive.sh --task` 로 발행하면 기본 체크아웃의 옛 정리 함수가 실행돼 무시된 턴 파일을 복사하지 않고 worktree 를 지웁니다. 작업 worktree 에서 발행하면 archive 가 그 worktree 를 남기고, 세션이 끝난 뒤 기본 체크아웃(새 코드)에서 `bash rd-workflow/scripts/rd task list` 를 실행하면 턴 파일을 복사하고 정리합니다. 무인 발행(autopilot·`/fr do --headless` 의 발행 단계)도 기본 체크아웃에서 `archive.sh --task` 를 부르므로 같은 경로입니다. 그래서 `migrate post` 가 작업 worktree 에서 이 버전을 들여올 때 그 worktree 를 잠급니다. git 은 잠긴 worktree 를 `git worktree remove` 와 `--force` 한 번으로 지우지 않으므로, 옛 정리 함수는 worktree 를 남기고 정리 잔여(`CLEANUP-PENDING`)로 알립니다. 그 뒤 기본 체크아웃(병합으로 새 코드)에서 `bash rd-workflow/scripts/rd task list` 를 실행하면 턴 파일을 복사하고 이 잠금을 풀어 worktree 를 지웁니다. 새 정리 함수는 이유가 `rd-turns-carry:` 로 시작하는 잠금만 풀고, 다른 이유의 잠금은 그대로 둡니다. 이 문제는 들여오는 그 작업 자신의 턴 파일에만 생깁니다. 기본 체크아웃이 새 버전을 받은 뒤의 작업은 어느 발행 경로에서든 턴 파일을 복사합니다. 템플릿 갱신을 기본 체크아웃에서 적용해 커밋했다면 이 순서는 필요 없습니다.

**이미 추적 중인 턴 파일 (선택)**: `.gitignore` 는 이미 추적 중인 파일에 적용되지 않으므로 지난 세션의 턴 파일은 계속 추적됩니다. 원하면 기본 체크아웃(기본 브랜치)에서 아래 명령으로 추적에서 뺄 수 있습니다. 이 항목은 프로젝트 파일을 자동으로 바꾸지 않습니다.

```bash
git ls-files -z 'rd-workflow-workspace/handoffs/review_pipeline/*/turns/*' | xargs -0 git rm -q --cached --
git commit -m "chore: 리뷰 턴 파일 추적 해제"
```

- `git rm --cached` 는 이 체크아웃의 로컬 파일을 지우지 않습니다. 과거 커밋의 턴 파일은 이력에 남습니다.
- 작업 fr 브랜치에서 실행하지 않습니다. fr 브랜치의 삭제가 archive merge 로 기본 체크아웃에 들어오면 기본 체크아웃의 로컬 턴 파일이 지워집니다.
- 이 커밋을 받는 다른 clone 은 받을 때 그 clone 의 로컬 턴 파일이 지워집니다(내용은 이력에 남습니다).
- **완료 확인**: `git ls-files 'rd-workflow-workspace/handoffs/review_pipeline/*/turns/*' | wc -l` 이 `0` 입니다.
- **되돌리기**: 이 커밋을 `git revert` 하면 다시 추적합니다. revert 는 로컬 턴 파일을 커밋된 내용으로 덮어쓰므로, 먼저 `turns/` 폴더들을 저장소 밖에 복사해 두고 revert 뒤 `diff -r` 로 비교해 달라진 파일을 되돌려 놓습니다.

**사용자가 할 일**: 없습니다. 추적 해제는 선택입니다.

## M021: 완료 보고서 자동 생성 설정을 `workflow.json` 에서만 읽음

**처리**: 판단(감지) (`migrate post`). 파일을 바꾸지 않습니다. `PROJECT_CONTEXT.md` 에 `auto_completion_report: true` 가 있고 `rd-workflow/config/workflow.json` 의 값이 `true` 가 아니면 `ASK` 를 냅니다. 줄은 있으나 옮길 필요가 없으면 `NOTICE` 를 냅니다. 줄이 없으면 `NOOP` 입니다.

**조건**: 프로젝트 `PROJECT_CONTEXT.md` 에 `auto_completion_report: <값>` 줄(목록 기호·백틱 허용)이 있을 때.

**동작 변화**: 규칙 `core.md` 「REQUEST 아카이브」 와 `/fr archive` 절차가 완료 보고서 자동 생성 여부를 `rd-workflow/config/workflow.json` 의 `auto_completion_report` 에서만 읽습니다. 파일·키가 없으면 `false` 이고, 마감 때 보고서를 쓸지 묻습니다. 예전 규칙은 `PROJECT_CONTEXT.md` 의 `## Workflow Settings` 에서 읽었습니다. lite 판 `PROJECT_CONTEXT.md` 템플릿에서도 이 절을 뺐습니다.

**사용자가 할 일**:
- `ASK` 이면 `rd-workflow/config/workflow.json` 에 `"auto_completion_report": true` 를 넣고, `PROJECT_CONTEXT.md` 의 그 줄을 지웁니다(`## Workflow Settings` 절에 그 줄만 있으면 절째). 세부 줄의 「지금:」 이 지금 `workflow.json` 의 상태입니다.
- `NOTICE` 이면 `PROJECT_CONTEXT.md` 의 그 줄을 지워도 됩니다. 세부 줄의 「적용 값」 이 앞으로 쓰이는 값입니다. 예전에 `PROJECT_CONTEXT.md` 에 `false` 를 두고 `workflow.json` 에 `true` 를 두었다면 이제 보고서를 자동으로 씁니다.

**보존 범위**: `PROJECT_CONTEXT.md` 는 프로젝트 소유이고 `workflow.json` 은 심링크이거나 사용자 서식일 수 있어 스크립트가 두 파일 모두 쓰지 않습니다.

## M022: Codex hook 등록 병합 (`.codex/hooks.json`)

**처리**: 자동 (`migrate pre`, M009 다음).

**조건**: clone 된 템플릿에 `.codex/hooks.json` 이 있을 때. 없으면 `해당 없음` 입니다.

**동작**:
1. 프로젝트에 `.codex/hooks.json` 이 없으면(`.codex/` 디렉터리 부재 포함) clone 판을 복사합니다. 세부 줄은 `M022: .codex/hooks.json 없음 — 템플릿 판을 복사했습니다` 입니다. 전파 정책이 「부재 항목 머지」 라 5단계 `apply` 는 이 파일을 복사하지 않습니다.
2. 제거: M005 와 같은 3중 조건(command 가 `rd-workflow/scripts/hooks/` 하위 스크립트를 가리킴, 그 스크립트가 clone 에 없음, 같은 event/matcher/command 등록이 템플릿 `.codex/hooks.json` 에도 없음)에 걸린 등록을 지웁니다. 지워서 비게 된 group 과 event 도 지웁니다. 세부 줄은 `removed: <event> / <matcher> / <command>` 입니다.
3. 추가: M003 과 같은 규칙으로 템플릿의 event → matcher → command 가운데 프로젝트에 없는 것만 같은 event/matcher 아래에 더합니다. 세부 줄은 `M022: added <N>` 과 두 칸 들여쓴 `+ <event> / <matcher> / <command>` 입니다.
4. 지울 것도 더할 것도 없으면 `M022: 해당 없음` 이고 파일을 다시 쓰지 않습니다.

**판단 때 할 일**: 프로젝트 `.codex/hooks.json` 의 parse·형식 오류는 `FAIL` 이고 병합을 시도하지 않습니다. 사용자에게 보고한 뒤 선택을 받습니다 — (a) 수동 복구 후 `migrate M022` 재실행, (b) 기존 파일을 `.codex/hooks.json.bak` 으로 옮긴 뒤 `migrate pre` 재실행(M022 가 템플릿 판을 복사합니다).

**주의**:
- 프로젝트 고유 hook(command 가 `rd-workflow/scripts/hooks/` 하위를 가리키지 않는 등록)과 프로젝트가 고친 등록(같은 스크립트라도 command 문자열이 템플릿과 다른 등록)은 고치지도 지우지도 않습니다. 고친 등록이 있으면 템플릿 등록이 함께 더해져 같은 스크립트가 두 번 돌 수 있습니다. 세부 줄의 `+` 줄로 확인하고 필요하면 한쪽을 지웁니다.
- 동일성 판정은 command 문자열 정확 일치입니다. 앞으로 템플릿의 hook command 표기를 바꿀 때는 M003 과 같이 정규화 항목을 먼저 더합니다(M003 「주의」).
- 템플릿이 gate 감시 hook(`rd-hook-sentinel`)의 감시 목록을 바꾸면 옛 감시 등록은 2 의 조건으로 지워지고 새 등록이 3 으로 더해집니다.
- 바꿀 때 JSON 재직렬화로 들여쓰기가 2칸으로 정규화될 수 있습니다. symlink 면 실경로에서 교체하고 권한을 잇습니다.

## M023: 이미 있던 `AGENTS.md` 의 rd 안내 줄 확인

**처리**: 판단(감지) (`migrate post`). 파일을 바꾸지 않습니다. 프로젝트 `AGENTS.md` 가 `.claude/rules/rd-workflow` 를 언급하지 않으면 `ASK` 를 냅니다. 언급하거나 `AGENTS.md` 가 없으면 `NOOP` 입니다.

**조건**: 프로젝트에 `AGENTS.md` 가 있을 때. `AGENTS.md` 는 「부재 시 생성」 파일이라, 템플릿을 설치하기 전부터 있던 `AGENTS.md` 에는 rd 안내 줄이 들어가지 않습니다.

**동작 변화**: Codex 등 Claude 가 아닌 AI 는 `.claude/rules/rd-workflow/` 를 스스로 읽지 않습니다. 템플릿의 `AGENTS.md` 는 「Claude Code 가 아닌 AI 가 읽을 것」 절에서 작업을 시작할 때 `.claude/rules/rd-workflow/*.md` → `rd-workflow/docs/AGENTS.md` 를 읽으라고 안내합니다. 이 줄이 없으면 그 AI 는 rd 규칙 없이 일합니다. M025 가 지시 파일을 나누며 이 절을 넣으므로, 그 실행에서 나뉜 프로젝트는 이 항목이 `NOOP` 입니다.

**사용자가 할 일**: `ASK` 이면 위 두 곳을 그 순서로 읽고 따르라는 줄을 `AGENTS.md` 에 넣습니다. 본보기는 배포 저장소의 `AGENTS.md` 「Claude Code 가 아닌 AI 가 읽을 것」 절입니다. Claude 가 아닌 AI 로 이 프로젝트를 쓰지 않으면 넣지 않아도 되며, 그 경우 갱신마다 같은 `ASK` 가 다시 나옵니다. `AGENTS.md` 가 다른 파일(예: `CLAUDE.md`)을 가리키는 링크면 가리키는 파일의 내용으로 판정합니다.

**보존 범위**: `AGENTS.md` 는 프로젝트 소유라 스크립트가 쓰지 않습니다.

## M024: `/fr do` 마감 자동 처리 설정을 켤지 묻기

**처리**: 판단(감지) (`migrate post`). 파일을 바꾸지 않습니다. `rd-workflow/config/workflow.json` 에 아래 세 키 가운데 없거나 JSON 불리언(`true`·`false`)이 아닌 키가 있으면 `ASK` 와 그 키마다 설명 줄을 냅니다. 세 키가 모두 불리언이면 `NOOP` 입니다. 파일을 읽지 못하면(JSON 오류, 객체가 아님) 고치라는 `ASK` 를 냅니다.

**조건**: 세 키 가운데 정하지 않은 키가 있을 때(파일 없음 포함). 배포 기본 `workflow.json` 에는 이 키를 넣지 않으므로 새로 설치한 프로젝트도 첫 갱신에서 묻습니다.

| 키 | 켜면 | 끄면(키 없음과 같음) |
|---|---|---|
| `fr_do_auto_register` | `/fr do` 줄기 마감 때 FR 후보 가운데 기준과 상한(줄기당 2건·회차당 3건, 일을 멈추게 했거나 손실이 실측된 「중요」 후보는 상한 없음)을 통과한 것을 `idea` 로 등록합니다(`rd-workflow/claude_skills/fr/do.md` 3절 4단계). 인자 없이(`<slug들>` 없이) 시작한 대화형 `/fr do` 회차에서는 이렇게 등록·합침한 FR 을 같은 회차에서 묻지 않고 groom 해, `validated` 로 정해진 것을 새 줄기로 띄웁니다(`fr_do_max_added_rounds`·`fr_do_time_limit_hours` 까지, M026. 같은 파일 3절 8단계 1항) | 후보 목록만 보이고 등록은 사용자가 고릅니다 |
| `fr_do_auto_push` | 회차가 끝날 때 호출 세션이 기본 브랜치의 미push 커밋을 origin 에 push 합니다. 강제 push 는 하지 않고, `archive_publish` 가 `pr` 이면 하지 않습니다(같은 파일 3절 9단계). 기본 브랜치 push 가 배포를 일으키는 저장소라면 그 배포도 승인하는 것입니다 | push 는 다음 발행이나 사용자 몫입니다 |
| `defect_report_auto_publish` | rd-workflow 결함 보고를 만든 뒤 묻지 않고 Issue 로 발행합니다. 전달 대상이 공개 저장소면 지금처럼 묻습니다(`rd-workflow/docs/guides/workflow-defect-reporting.md` 「2. 전달 시작」) | 발행마다 승인을 묻습니다 |

**사용자가 할 일**: 세부 줄의 설정마다 켤지 사용자에게 묻고(선택 창), 답대로 `workflow.json` 에 `true` 또는 `false` 를 넣습니다. 끄기로 한 것도 `false` 로 적어야 다음 갱신에서 다시 묻지 않습니다. 답하지 않으면 키를 넣지 않고 다음 갱신에서 다시 묻습니다.

**보존 범위**: `workflow.json` 은 사용자 서식·심링크일 수 있어 스크립트가 쓰지 않습니다(M021 과 같은 이유). 사용자가 키를 넣을 때도 다른 키와 서식은 그대로 둡니다.

## M025: 지시 파일 나누기 — `AGENTS.md` 공통 본문 · `CLAUDE.md` 의 `@AGENTS.md` import

**처리**: 혼합 (`migrate post` + `migrate M025 --apply`). `AGENTS.md` 가 없거나 템플릿이 만든 그대로이면 묻지 않고 나눕니다. `AGENTS.md` 에 프로젝트가 쓴 내용이 있으면 `ASK` 를 내고, 사용자가 승인하면 `--apply` 로 덧붙여 나눕니다.

**조건**: 프로젝트에 `CLAUDE.md` 가 있고 그 파일이 `AGENTS.md` 를 import 하지 않을 때. import 는 code fence 와 인라인 코드 밖에 `@AGENTS.md` 또는 `@./AGENTS.md` 토큰이 있는 것입니다. `CLAUDE.md` 가 없거나, 두 파일이 같은 파일(한쪽이 다른 쪽의 링크)이거나, 이미 import 가 있으면 `NOOP` 입니다.

**동작 변화**

1. **프로젝트 규칙을 적는 곳이 `AGENTS.md` 로 바뀝니다.** 템플릿의 `AGENTS.md` 는 모든 AI 가 읽는 공통 본문(「Claude Code 가 아닌 AI 가 읽을 것」 절과 `## 언어`·`## 프로젝트 규칙` 자리)이고, `CLAUDE.md` 는 첫 줄 `@AGENTS.md` 와 `## rd-workflow 규칙` 목차만 갖습니다. Claude Code 는 import 로 `AGENTS.md` 를 읽으므로 받는 프로젝트 지시는 전과 같고, Codex 처럼 `AGENTS.md` 를 읽는 AI 는 프로젝트 규칙을 처음부터 받습니다.
2. **Claude 전용 도구 대응표가 `rd-workflow/docs/AGENTS.md` 로 옮겨 갑니다.** 이 문서는 템플릿 소유라 갱신 때 표가 템플릿을 따라갑니다. `AGENTS.md` 의 「Claude Code 가 아닌 AI 가 읽을 것」 절이 이 문서를 읽으라고 안내합니다.
3. **이 항목이 옛 배치 프로젝트의 두 파일을 나눕니다.** `CLAUDE.md` 에서 `## rd-workflow 규칙` 절만 남기고 나머지 절과 서두를 원문 그대로 `AGENTS.md` 로 옮깁니다.

**적용 시점**: 동기화 후(6단계). M013 다음, M023 앞입니다. M013 이 템플릿 규칙 절을 걷어낸 뒤에 옮기고, 이 항목이 안내 절을 넣은 뒤에 M023 이 봅니다.

**스크립트가 하는 것** (`migrate post`, `--apply` 없이 실행):

1. `CLAUDE.md` 를 M013 분류기로 절 단위로 나눕니다. code fence 는 이 항목이 줄 수를 그대로 둔 채 중화한 사본으로 분류하므로, fence 때문에 M013 이 멈춘 파일도 절을 나눕니다. 분류기가 실패하면 `FAIL` 이고 파일을 바꾸지 않습니다.
2. 분류 결과에 `template`·`modified`·`ambiguous` 절이 있으면 나누지 않고 `NOTICE`(세부 줄 `blocked<TAB><제목><TAB><class>`)를 냅니다. 그 절을 옮기면 M013 이 다시 보지 못하기 때문입니다. `--apply` 를 줘도 이 경우에는 나누지 않습니다.
3. `AGENTS.md` 가 없거나 템플릿이 만든 그대로이면 두 파일을 쓰고 `APPLIED` 를 냅니다. 「템플릿이 만든 그대로」 는 줄 끝 공백과 앞뒤 빈 줄을 뺀 본문이 clone 의 현재 판 또는 나누기 전 배포 판과 같은 것입니다.
   - 새 `AGENTS.md`: clone `AGENTS.md` 의 머리 → 프로젝트의 서두 → clone 의 「Claude Code 가 아닌 AI 가 읽을 것」 절 → 옮긴 `##` 절(원래 순서). 옮길 `##` 절이 없으면 clone 의 나머지 절을 그대로 둡니다.
   - 새 `CLAUDE.md`: clone `CLAUDE.md` 의 머리(`@AGENTS.md`, 제목, 서두) → 프로젝트의 `## rd-workflow 규칙` 절(없으면 clone 의 절).
4. 그 밖(`AGENTS.md` 에 프로젝트가 쓴 내용이 있음)이면 `ASK` 와 옮길 절 목록(`pending<TAB><제목>`)을 내고 파일을 바꾸지 않습니다.

**옮기는 것**: `## rd-workflow 규칙` 이 아닌 모든 `##` 절과 첫 `##` 앞의 서두 본문을 바이트 그대로 옮깁니다. 맨 앞 `#` 제목 줄은 템플릿 제목(`# Claude Project Rules`)이면 버리고, 프로젝트가 고친 줄이면 `AGENTS.md` 의 제목 줄 자리에 원문 그대로 옮깁니다(세부 줄 `title`). `## rd-workflow 규칙` 절의 끝 문장이 템플릿의 옛 문장(「…위 `## 프로젝트 규칙` 에…」 또는 「…이 파일의 `## 프로젝트 규칙` 절(없으면 만든다)에…」)과 글자 그대로 같으면 `AGENTS.md` 의 그 절을 가리키는 문장으로 바꿉니다(세부 줄 `index`). 그 절의 다른 줄은 바꾸지 않습니다.

**사용자가 할 일**

- `APPLIED`: `git diff -- AGENTS.md CLAUDE.md` 로 확인합니다. Claude Code 에만 해당하는 절이 옮겨졌으면 `CLAUDE.md` 의 `@AGENTS.md` 아래로 되돌립니다. 세부 줄은 `moved<TAB><제목>`(옮긴 절마다)·`agents<TAB><새로 만듦|템플릿 본을 공통 본문으로 바꿈|기존 내용 뒤에 덧붙임>`·`title`·`index`·`dup`·`next` 입니다.
- `ASK`: 옮길 절 목록을 보고 승인하면 Claude 가 `sync_template.sh migrate M025 --apply` 를 실행합니다. 기존 `AGENTS.md` 내용 뒤에 옮긴 절을 덧붙이고, `.claude/rules/rd-workflow` 를 언급하는 줄이 없으면 안내 절도 덧붙입니다. `CLAUDE.md` 는 자동 적용과 같게 씁니다. 같은 제목의 절이 `AGENTS.md` 에 이미 있으면 `dup<TAB><제목>` 줄로 알리며, 합치는 것은 사용자가 합니다. 승인하지 않으면 두 파일은 그대로이고 갱신마다 같은 `ASK` 가 다시 나옵니다.
- `NOTICE`: M013 의 결정을 끝낸 뒤 `migrate M025` 를 다시 실행합니다. code fence 때문에 M013 이 멈춘 파일이면 `blocked` 줄의 절을 지우거나 제목 다음 줄에 `<!-- rd-workflow:project-override -->` 표식을 넣은 뒤 다시 실행합니다.

**보존 범위**: 옮기는 절은 원문 그대로이고 절 안의 줄과 절 사이 빈 줄 수도 그대로입니다. 프로젝트가 쓴 `AGENTS.md` 는 `--apply` 없이는 바꾸지 않고, `--apply` 도 기존 내용을 지우지 않고 뒤에 덧붙입니다. 쓰기는 `AGENTS.md` 먼저 `CLAUDE.md` 나중이고, 같은 디렉터리 임시 파일 + 교체이며 링크면 실경로에서 교체합니다. 팀 overlay 에서는 overlay 루트의 두 파일만 나누고 submodule(팀 저장소) 안의 파일은 읽지도 쓰지도 않습니다.

**재실행 성질**: 나눈 뒤에는 `CLAUDE.md` 에 import 가 있어 `NOOP` 입니다. `AGENTS.md` 를 쓰고 `CLAUDE.md` 를 쓰기 전에 끊기면 프로젝트 절이 두 파일에 다 있는 상태가 되며, 다시 실행하면 `AGENTS.md` 는 그대로 두고 `CLAUDE.md` 만 씁니다. `--apply` 도 덧붙일 내용이 이미 `AGENTS.md` 끝에 있으면 다시 덧붙이지 않습니다.

## M026: `/fr do` 의 추가 회차 상한과 시간 제약 설정

**처리**: 안내 (`migrate post`, 이전 VERSION 이 2026-12-26 이하일 때 `NOTICE`). 파일을 바꾸지 않습니다.

**조건**: 이 버전 이후로 동기화하는 모든 프로젝트.

**동작 변화**: `workflow.json` 에 선택 키 두 개가 생겼습니다. 새로 설치한 프로젝트의 `workflow.json` 에는 기본값이 들어 있고, 이미 있는 `workflow.json` 은 동기화가 덮지 않으므로 키가 보이지 않습니다. 키가 없어도 기본값으로 동작합니다.

| 키 | 기본값 | 뜻 | 전에는 |
|---|---|---|---|
| `fr_do_max_added_rounds` | `10` | 인자 없이 시작한 대화형 `/fr do` 가 도중에 추가된 FR 을 이어서 띄우는 최대 추가 회차(처음 줄기는 세지 않음). `fr_do_auto_register` 가 `true` 일 때만 이어서 띄웁니다 | 2회차(「세대 3까지」)로 고정 |
| `fr_do_time_limit_hours` | `8` | 대화형 `/fr do` 가 새 줄기를 스스로 더 띄우는 시간. 지나면 새 줄기를 띄우지 않고 도는 줄기는 마감까지 갑니다 | 제약 없음 |

**사용자가 할 일**: 기본값으로 쓰려면 없습니다. `fr_do_auto_register` 를 켠 프로젝트는 한 번의 `/fr do` 가 전보다 많은 줄기를 띄울 수 있습니다. 전처럼 두려면 `rd-workflow/config/workflow.json` 에 `"fr_do_max_added_rounds": 2` 를 넣습니다. 갱신할 때 돌고 있던 `/fr do` 회차는 시작할 때의 규칙으로 끝납니다.

**보존 범위**: `workflow.json` 은 사용자 서식·심링크일 수 있어 스크립트가 쓰지 않습니다(M024 와 같은 이유).
