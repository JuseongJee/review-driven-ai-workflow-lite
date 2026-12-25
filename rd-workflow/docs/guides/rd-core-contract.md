# rd-core 규약

rd-core 는 판정 로직을 Rust 바이너리로 옮겨 단위 테스트로 지키는 길입니다. 이 문서는 셸 스크립트와 바이너리 사이의 규약을 정의합니다. 새 바이너리를 더하는 사람, 바이너리를 호출하는 셸을 쓰는 사람, 가드가 꺼졌다는 알림을 받은 사람이 읽습니다.

지원 환경은 macOS Apple Silicon(darwin-arm64) 하나입니다. 다른 환경에서는 바이너리를 쓸 수 없고, 「쓸 수 없을 때」 절의 동작을 따릅니다.

## 구성

폴더 구조는 다음과 같습니다. 경로는 모두 `rd-workflow/scripts/` 기준입니다.

```
_rd_core_common.sh               셸 헬퍼
rd-core/
  common/                        공용 라이브러리 크레이트 rd-core-common
    Cargo.toml  Cargo.lock  src/
  hook-input/                    바이너리 크레이트 rd-hook-input
    Cargo.toml  Cargo.lock  src/
  commit-scan/                   바이너리 크레이트 rd-commit-scan
    Cargo.toml  Cargo.lock  src/
  publish-action/                바이너리 크레이트 rd-publish-action
    Cargo.toml  Cargo.lock  src/
  fr-index/                      바이너리 크레이트 rd-fr-index
    Cargo.toml  Cargo.lock  src/
rd-core-bin/
  rd-hook-input-darwin-arm64     커밋하는 바이너리
  rd-commit-scan-darwin-arm64    커밋하는 바이너리
  rd-publish-action-darwin-arm64 커밋하는 바이너리
  rd-fr-index-darwin-arm64       커밋하는 바이너리
hooks/
  _hook_input.sh                 hook 입력 읽기
```

- `_rd_core_common.sh` 는 플랫폼과 바이너리 폴더를 계산하고, 바이너리를 찾아 실행하고, JSON 문자열을 만듭니다.
- `rd-core/common/` 는 인자 해석, 버전 줄, 셸 따옴표, JSON 읽기를 담은 공용 라이브러리입니다.
- `rd-core/<이름>/` 는 영역 하나를 맡은 바이너리 크레이트입니다. 현재 `hook-input`, `commit-scan`, `publish-action`, `fr-index` 넷입니다.
- `rd-core-bin/` 는 빌드한 바이너리를 커밋해 두는 폴더입니다.
- `hooks/_hook_input.sh` 는 `rd-hook-input` 을 부르는 hook 전용 셸 함수입니다.

### 이름 규칙

- 크레이트 폴더가 `hook-input` 이면 바이너리 이름은 `rd-hook-input` 입니다. 규칙은 `rd-<크레이트 폴더 이름>` 입니다.
- 바이너리 파일 이름은 `rd-<크레이트>-<os>-<arch>` 입니다. 예: `rd-hook-input-darwin-arm64`.
- `<os>` 는 bash 변수 `$OSTYPE` 에서 정합니다. `darwin*` 은 `darwin`, `linux*` 는 `linux`, 그 밖은 `unknown` 입니다.
- `<arch>` 는 `$HOSTTYPE` 에서 정합니다. `arm64` 와 `aarch64` 는 `arm64` 이고, 그 밖의 값은 그대로 씁니다. 값이 없으면 `unknown` 입니다.
- 셸은 이 이름을 `RD_CORE_PLATFORM`(예: `darwin-arm64`)과 `RD_CORE_BIN_DIR`(`_rd_core_common.sh` 옆의 `rd-core-bin`)로 계산합니다. 계산에 프로세스를 띄우지 않습니다.
- 바이너리 폴더 이름이 `bin` 이 아니라 `rd-core-bin` 인 이유는 「소비 저장소의 `.gitignore`」 절에 있습니다.

### cargo workspace 를 쓰지 않는 이유

크레이트마다 `Cargo.lock` 을 따로 둡니다. workspace 의 공용 `Cargo.lock` 과 members 목록은 크레이트를 더하는 줄기가 모두 같은 곳을 고치므로 병렬 작업에서 충돌합니다. 바이너리 크레이트는 `common` 을 `path = "../common"` 으로 씁니다.

### 바이너리 빌드 설정

- 외부 크레이트는 `serde_json` 하나입니다. `Value` API 만 쓰고 derive 는 쓰지 않습니다.
- release 프로필은 `opt-level = "z"`, `lto = true`, `codegen-units = 1`, `panic = "abort"`, `strip = true` 입니다.

## 명령·종료 코드·출력 규약

모든 바이너리가 같은 규약을 따릅니다.

### 호출 형식

- 호출은 `rd-<이름> --abi <N> <명령> [인자...]` 입니다. `<N>` 은 규약 번호입니다.
- 입력은 stdin 의 JSON 한 덩어리입니다. 판정 대상 원문이 있는 바이너리는 예외입니다. 입력이 JSON 한 줄, 개행, 원문 순서입니다(「사실 묶음 JSON」 절).
- 결과는 stdout 에 쓰고, 사람에게 보일 문구는 한국어로 stderr 에 씁니다.
- `rd-<이름> --version` 은 `--abi` 없이 부릅니다. 출력은 `rd-<이름> abi=<N> src=<sha256>` 한 줄입니다. 소스 해시 없이 빌드한 바이너리는 `src=unbuilt` 를 냅니다.
- `rd-<이름> --abi <N> check` 는 규약 번호만 확인하고 종료 코드 0 으로 끝납니다. stdin 을 읽지 않습니다.

### 종료 코드

| 코드 | 뜻 | 누가 냅니다 |
| --- | --- | --- |
| 0 | 성공 또는 참 | 바이너리 |
| 1 | 거짓 또는 값 없음(판정 결과) | 바이너리 |
| 64 | 사용법 오류: 모르는 명령, 모르는 인자, `--abi` 없음, 규약 번호가 정수가 아님 | 바이너리 |
| 65 | 입력 오류: JSON 이 아님, 최상위가 객체가 아님, 문자열로 해독할 수 없는 이스케이프(짝 없는 서로게이트), 셸로 넘길 수 없는 값(NUL) | 바이너리 |
| 69 | 쓸 수 없음: 파일 없음, 실행 권한 없음, 실행 실패(126·127) | 셸 헬퍼 `rd_core_run` |
| 78 | 규약 번호 불일치 | 바이너리 |

- 2 는 쓰지 않습니다. hook 에서 종료 코드 2 는 차단을 뜻하기 때문입니다.
- 위 표에 없는 코드(예: panic 의 134)는 「쓸 수 없음」 으로 다룹니다. 다만 안내 문구만 만드는 바이너리(`rd-publish-action`)의 쓸 수 없음은 「쓸 수 없을 때」 절의 「그 밖의 셸」 예외를 따릅니다.

### 셸 대입문 출력

바이너리가 여러 값을 셸에 돌려줄 때는 셸 대입문을 한 줄에 하나씩 냅니다.

```
_<접두>_<이름>='<값>'
```

- 값 안의 작은따옴표 `'` 는 `'\''` 로 씁니다.
- 셸은 이 출력을 `eval` 합니다.
- 값 하나만 돌려주는 명령은 값을 그대로 냅니다.

### 사실 묶음 JSON

바이너리에 판정할 사실을 넘길 때는 셸이 JSON 객체 하나를 만들어 stdin 으로 보냅니다.

- 필드 이름은 snake_case 영어입니다.
- 없는 사실은 `null` 입니다.
- 셸은 `_rd_core_common.sh` 의 `rd_json_str <값>` 로 JSON 문자열을 만듭니다. 이 함수는 따옴표를 포함한 문자열 리터럴을 냅니다. `\`·`"` 와 제어문자 0x01~0x1F 를 이스케이프하며, 제어문자는 `\u00XX` 로 씁니다. 프로세스를 띄우지 않고 bash 매개변수 치환만 씁니다.
- 이스케이프할 문자 집합은 `_rd_core_common.sh` 를 source 할 때 한 번 정의합니다. 값에 이스케이프할 문자가 없으면 `rd_json_str` 는 검사 한 번 뒤 값을 큰따옴표로 감싸 바로 냅니다. 짧은 값 1회 비용은 약 0.04ms 입니다.
- 바이너리를 더하는 줄기는 JSON 문자열 만드는 함수를 새로 만들지 않고 `rd_json_str` 를 씁니다. 호출 비용을 줄이려고 앞에 빠른 갈래를 두지도 않습니다.
- `rd_json_str` 는 이스케이프할 문자가 있는 값에서 값 길이에 비례하는 것보다 빠르게 느려집니다(약 20KB 에서 24~72ms, 약 195KB 에서 0.5~2.8초 — 낮은 쪽이 C 로캘, 높은 쪽이 ko_KR.UTF-8). 그래서 길 수 있는 값(명령 문자열처럼 사용자가 길이를 정하는 값)은 JSON 에 넣지 않습니다.
- 판정 대상 원문이 있으면 입력을 「JSON 한 줄 + 개행 + 원문」 으로 만듭니다. JSON 에는 짧은 사실만 넣고, 원문은 이스케이프하지 않고 바이트 그대로 개행 뒤에 둡니다. 원문에 개행이 있어도 첫 개행이 경계이므로 상관없습니다. 원문이 없는 바이너리는 JSON 한 덩어리만 보냅니다.
- 셸은 입력을 변수에 담지 않고 파이프로 바이너리에 바로 넘깁니다. 명령 치환이 하나 늘 때마다 약 0.6ms 가 듭니다.

### 셸 헬퍼 `rd_core_run`

`rd_core_run <이름> <규약 번호> <명령> [인자...]` 는 바이너리 `rd-<이름>-<플랫폼>` 을 `--abi <규약 번호> <명령> [인자...]` 로 부릅니다. stdin 은 그대로 넘깁니다.

- 플랫폼이 `darwin-x86_64` 이고 그 파일이 없으면 `rd-<이름>-darwin-arm64` 를 부릅니다. Rosetta 로 띄운 bash 는 Apple Silicon 에서도 `HOSTTYPE=x86_64` 이고, 그 셸에서도 arm64 바이너리가 실행됩니다. Intel Mac 에서는 실행이 실패해(126) 아래 셋째 경우가 됩니다.
- 파일이 없으면 stderr 에 `rd-<이름> 바이너리가 없습니다 (<플랫폼>): <경로>` 를 쓰고 69 를 돌려줍니다.
- 실행 권한이 없으면 stderr 에 `rd-<이름> 바이너리에 실행 권한이 없습니다: <경로>` 를 쓰고 69 를 돌려줍니다.
- 실행 결과가 126 또는 127 이면 stderr 에 `rd-<이름> 바이너리를 실행하지 못했습니다 (<플랫폼>, 종료 코드 <코드>): <경로>` 를 쓰고 69 를 돌려줍니다. 다른 아키텍처의 바이너리가 여기에 해당합니다.
- 그 밖에는 바이너리의 종료 코드를 그대로 돌려줍니다.
- bash 3.2 에서 돕니다. 연관 배열을 쓰지 않습니다.
- 테스트용 환경변수 override 는 두지 않습니다.

### 현재 바이너리: `rd-hook-input` (규약 번호 2)

| 명령 | 동작 |
| --- | --- |
| `load` | 아래 `_hi_*` 대입문을 모두 냅니다. |
| `get <점 경로>` 또는 `get <키> <키>...` | 값을 내고 0 으로 끝납니다. 문자열은 그대로, 숫자는 JSON 표기(`10`, `-3`, `1.5`), `true` 는 `true` 입니다. `false`·`null`·객체·배열이거나 없으면 1 입니다. 이관 전 셸의 jq `-r '… // empty'` 가 스칼라에 낸 값과 같습니다(소수·큰 수의 표기는 다를 수 있습니다). 인자가 하나면 점 경로로 객체 키를 따라갑니다(예: `tool_input.file_path`). 인자가 둘 이상이면 인자 하나가 키 하나이고, 키 안의 점은 나누지 않습니다(예: `tool_input checks.enabled` 는 `tool_input` 의 `checks.enabled` 키). |
| `bool <점 경로>` 또는 `bool <키> <키>...` | 값이 JSON `true` 이면 0, 아니면 1 입니다. 경로 인자는 `get` 과 같습니다. |

`load` 가 내는 변수는 다음과 같습니다.

| 변수 | 값 |
| --- | --- |
| `_hi_agent` | 최상위 `agent_type` 과 `agent_id` 중 먼저 비어 있지 않은 문자열 |
| `_hi_cwd` | 최상위 `cwd` 문자열 |
| `_hi_tool_name` | 최상위 `tool_name` 문자열 |
| `_hi_session_id` | 최상위 `session_id` 문자열 |
| `_hi_command` | `tool_input.command` 문자열 |
| `_hi_file_path` | `tool_input.file_path` 문자열. Codex `apply_patch` 입력이면 패치의 첫 경로 |
| `_hi_file_paths` | 대상 경로 목록(줄바꿈으로 이음). 일반 입력은 `tool_input.file_path` 하나, Codex `apply_patch` 입력은 패치의 모든 경로 |
| `_hi_model` | `tool_input.model` 문자열 |
| `_hi_effort` | `tool_input.effort` 문자열 |
| `_hi_run_in_background` | `tool_input.run_in_background` 가 `true` 이면 `1`, 아니면 `0` |

- Codex 의 `apply_patch` 입력(`tool_name` 이 `apply_patch`, 패치 원문은 `tool_input.command`)은 `_hi_tool_name` 을 `Edit` 로 바꿉니다. 패치의 `*** Add File:`·`*** Update File:`·`*** Delete File:`·`*** Move to:` 경로를 순서대로 `_hi_file_paths` 에 담고, `tool_input.file_path` 가 없으면 첫 경로를 `_hi_file_path` 로 냅니다. 셸 입력은 Claude 와 같은 `Bash`·`tool_input.command` 라서 바꾸지 않습니다. `implementation_gate.sh` 는 `_hi_file_paths` 의 경로를 모두 판정하고 하나라도 막히면 막습니다.
- 값이 문자열이 아니면(없음, `null`, 다른 타입) 빈 문자열입니다. 숫자도 빈 문자열입니다.
- JSON 이 아니거나, 최상위가 객체가 아니거나, 위 값 중 하나에 NUL 이 있으면 아무것도 내지 않고 65 로 끝납니다. `get` 과 `bool` 도 JSON 이 아니거나 최상위가 객체가 아니면 65 입니다. 경로의 값이 NUL 이 든 문자열이어도 65 입니다(`bool` 포함). 1 은 입력을 읽은 뒤의 「값 없음·거짓」 에만 씁니다.
- 짝 없는 서로게이트 이스케이프(`\udc00` 이나 `\ud800x`)는 입력 어디에 있든 65 입니다. `serde_json` 이 이런 이스케이프를 읽지 못하고 입력 전체를 거부하기 때문입니다. hook 에서는 읽는 필드를 해독할 수 없을 때 막는 정책(`extract_json_field.undecodable`)이 그대로 적용됩니다.
- jq 는 읽지만 바이너리는 65 로 거부하는 입력이 셋 더 있습니다. 범위 밖 숫자(`1e400`), 128단을 넘는 중첩, 잘못된 UTF-8 바이트입니다. Claude Code 는 hook 입력을 `JSON.stringify` 로 만들므로 이런 입력이 오지 않는다고 봅니다.

### hook 쪽 셸 함수 `hooks/_hook_input.sh`

`_hook_input.sh` 는 `RD_HOOK_INPUT_ABI=2` 를 정의하고 다음 함수를 제공합니다. `_guard_common.sh` 가 이 파일을 source 하므로, hook 과 소비 프로젝트의 사용자 hook 은 `_guard_common.sh` 만 source 해도 됩니다.

- `hook_input_load` 는 `_hook_input`(hook 입력 원문)을 `load` 로 한 번 읽어 `_hi_*` 에 채웁니다. 같은 입력으로 다시 부르면 이전 결과를 돌려줍니다.
  - 바이너리가 0 으로 끝나면 출력을 `eval` 하고 0 을 돌려줍니다.
  - 65 로 끝나면 `_hi_bad=1` 과 빈 `_hi_*` 를 두고 0 을 돌려줍니다.
  - 그 밖의 종료 코드는 「쓸 수 없음」 이며 1 을 돌려줍니다.
  - `_hook_input` 이 비어 있으면 바이너리를 부르지 않습니다. 0 을 돌려주고, 모든 `_hi_*` 는 빈 값이며 `_hi_bad=0` 입니다. 입력 없이 부르는 경우(세션 시작, 함수 단위 호출)가 이전 동작을 유지하게 하기 위해서입니다.
- `read_hook_input` 은 hook 최상위에서 stdin 을 읽고 `hook_input_load` 를 부릅니다. 1 이면 `hook_input_off_notice` 를 부른 뒤 `exit 0` 으로 hook 을 끝냅니다.
- `hook_input_check` 는 바이너리의 `check` 를 불러 쓸 수 있는지 확인합니다. 종료 코드와 stderr 를 그대로 돌려줍니다.
- `extract_json_field`, `read_hook_agent_id`, `hook_input_cwd`, `hook_input_bool_true`, `_rd_guard_json_get` 은 값을 `_hi_*` 에서 읽습니다. `_hi_*` 에 없는 필드는 바이너리의 `get`·`bool` 을 한 번 더 부릅니다. `_hi_bad=1` 이면 `extract_json_field` 가 `guard_deny extract_json_field.undecodable` 로 막습니다.
  - 인자는 이전 jq·python3 구현과 같게 읽습니다. `extract_json_field <필드>` 와 `_rd_guard_json_get <식> <점 경로>` 는 점을 중첩 경로로 읽습니다(`a.b` 는 `a` 아래의 `b`). `hook_input_bool_true <키>` 는 `tool_input` 의 키 하나로 읽고 점을 나누지 않습니다(`checks.enabled` 는 `checks.enabled` 키).
  - `hook_input_bool_true` 는 값이 `true` 일 때만 0 이고, 바이너리의 입력 오류(65 등)를 포함한 그 밖은 모두 1 입니다.
  - `extract_json_field` 는 `_hi_*` 밖의 필드를 `get` 으로 읽습니다. `get` 이 65(값에 NUL)를 내면 `guard_deny extract_json_field.undecodable` 로 막습니다. `load` 필드의 NUL 과 같은 규칙입니다. `_rd_guard_json_get` 은 계측용이라 빈 값을 냅니다.
- `hook_input_off_notice` 는 가드가 꺼졌다는 화면 알림을 냅니다. 동작은 「쓸 수 없을 때」 절에 있습니다.
- `_hook_input.sh` 와 `_rd_core_common.sh` 는 source 가드가 있습니다. 헬퍼 경로(`_RD_HI_SCRIPTS`, `RD_CORE_BIN_DIR`)는 처음 source 한 위치로 고정됩니다.
  - 상대 경로로 source 하면 그때의 작업 폴더를 붙여 절대 경로로 둡니다. 그래서 사용자 hook 이 프로젝트 루트에서 `source rd-workflow/scripts/hooks/_guard_common.sh` 를 한 뒤 다른 폴더로 `cd` 해도 hook 입력 함수가 같은 헬퍼와 바이너리를 씁니다.
  - 한 셸에서 fixture 여러 개의 `_guard_common.sh` 를 차례로 source 하는 테스트는 이 고정에 기대지 않습니다.
  - 첫 fixture 를 지운 뒤에는 hook 입력 함수가 「헬퍼가 없습니다」 로 빈 값을 내고, 테스트가 그래도 통과할 수 있습니다.
  - hook 은 프로세스마다 한 번만 source 하므로 제품 동작에는 영향이 없습니다.

### 현재 바이너리: `rd-commit-scan` (규약 번호 1)

셸 명령 문자열에서 `git commit` 호출을 찾아, 그 커밋이 실행될 위치를 판정합니다.

| 명령 | 동작 |
| --- | --- |
| `scan` | stdin 의 입력을 판정하고 아래 `_cs_*` 대입문을 냅니다. 인자는 없습니다. |

입력은 첫 줄의 사실 JSON, 개행, 명령 원문입니다.

```
{"start_dir":"<시작 위치 절대 경로>","cdpath":"<CDPATH 값>"}
<명령 원문>
```

- `start_dir` 는 문자열이어야 합니다. `cdpath` 는 문자열이거나 `null`(없음)입니다. 그 밖의 타입은 65 입니다.
- 명령 원문은 JSON 에 넣지 않고 바이트 그대로 둡니다. 첫 개행 뒤가 모두 원문입니다.
- 첫 줄에 개행이 없거나, 첫 줄이 JSON 객체가 아니거나, `start_dir`·`cdpath`·원문에 NUL 이 있으면 65 입니다.

`scan` 이 0 으로 끝나면 다음 변수를 냅니다.

| 변수 | 값 |
| --- | --- |
| `_cs_gate` | 차단 대상 커밋이 있으면 `1`, 없으면 `0` |
| `_cs_uncertain` | 차단 후보 중 실행 위치를 확정할 수 없는 것이 있으면 `1`, 아니면 `0` |
| `_cs_ncand` | `_cs_cand_<i>` 의 개수 |
| `_cs_cand_<i>` | 후보 i(1부터)의 실행 위치 절대 경로. 위치가 확정된 차단 후보의 위치와, 위치를 확정하지 못한 차단 후보의 가능한 위치(bash 가 가는 첫 경로)가 들어갑니다. 위치를 확정할 수 없는 후보는 목록에 넣지 않고 `_cs_uncertain` 을 `1` 로 둡니다. |
| `_cs_npath` | 절대 경로 토큰 수. `_cs_gate` 와 `_cs_uncertain` 이 모두 `1` 일 때만 셉니다. 아니면 0 입니다. |
| `_cs_path_<i>` | 명령 문자열에서 모은 절대 경로 토큰 i(1부터) |

- 값은 바이트열 인용(`'` 는 `'\''`)으로 냅니다. UTF-8 이 아닌 바이트도 그대로 나옵니다.
- 경로 풀기는 `Resolver` trait 으로 받습니다. 바이너리는 실제 파일 시스템으로 푸는 구현(`OsResolver`)을 넣고, 단위 테스트는 표 구현을 넣습니다. `CDPATH` 는 따라가지 않습니다.

종료 코드는 이 바이너리의 의미를 따로 갖습니다.

| 코드 | 뜻 |
| --- | --- |
| 0 | 판정을 냈습니다. |
| 1 | 판정 불가입니다. 조건은 표 아래에 있습니다. 출력은 없습니다. |
| 64 | 모르는 명령이거나 `scan` 에 인자를 줬습니다. 입력을 읽기 전에 검사합니다. |
| 65 | 입력 오류입니다. 위 입력 조건을 어겼습니다. |

종료 코드 1 의 조건은 다음과 같습니다.

- 닫히지 않은 인용·치환이 있습니다. 닫히지 않은 홑따옴표·겹따옴표·`$(`·백틱이 해당합니다.
- heredoc 의 델리미터 단어에 닫히지 않은 따옴표가 있습니다(`<<"EOF`).
- 명령 치환 안에 heredoc 이 있습니다.
- 한 줄(다음 개행 전)에 heredoc 연산자가 둘 이상 있습니다(`cat <<A <<B`, `cat <<A; cat <<B`). 줄을 나눠 연산자를 하나씩 두면(`cat <<A` 다음 줄에 본문과 `A`, 그 뒤 줄에 `cat <<B`) 판정 불가가 아닙니다.
- 마스킹 결과의 길이가 입력과 다른 내부 불일치가 있습니다.
- 판정 결과를 stdout 에 쓰지 못한 경우에도 1 입니다. 이때 stderr 에 `출력하지 못했습니다: <사유>` 를 냅니다.

종료 델리미터 없이 입력 끝으로 끝나는 heredoc 은 판정 불가가 아닙니다.

셸은 1 과 65 를 같은 「판정 불가」 로 다룹니다. 가드는 이때 문자열 판정으로 되돌아가(폴백) 판정하므로 막는 쪽이 아니라 이관 전과 같은 보수적 판정으로 갑니다. 64·69·78 과 그 밖의 코드는 「쓸 수 없음」 입니다(「쓸 수 없을 때」 절).

#### commit scan 셸 함수 `hooks/_guard_common.sh`

`_guard_common.sh` 는 `RD_COMMIT_SCAN_ABI=1` 을 정의하고 다음 함수를 제공합니다.

- `_commit_scan_run <명령> <시작>` 은 내부 함수입니다. 입력(`start_dir` 와 `cdpath` 를 담은 JSON 한 줄과 명령 원문)을 만들어 파이프로 바이너리에 바로 넘기고, 결과를 `_cs_*` 변수에 담습니다. `cdpath` 는 내보낸 `CDPATH` 가 비어 있지 않을 때만 넘기고 아니면 `null` 입니다. stderr 는 버립니다. 반환은 다음과 같습니다.
  - 0 은 판정을 냈다는 뜻입니다.
  - 1 은 판정 불가입니다(바이너리가 1 또는 65 를 냈습니다).
  - 그 밖은 「쓸 수 없음」 입니다. `rd_core_run` 의 69 나 바이너리가 낸 코드가 그대로 나옵니다.
- `scan_command_commit <명령> [<시작>]` 은 공개 계약입니다. 판정을 냈으면 첫 줄에 `gate=<0|1> uncertain=<0|1> ncand=<N>` 을, 이어서 후보 위치를 한 줄에 하나씩 쓰고 0 을 돌려줍니다. 판정 불가이거나 쓸 수 없으면 2 를 돌려줍니다. 호출부는 2 를 보고 문자열 판정으로 폴백합니다.
- `commit_target_roots <명령> <hook 이름>` 은 커밋 gate 용입니다. 판정할 루트를 한 줄에 하나씩 냅니다. 0 줄은 판정할 커밋이 없다는 뜻입니다. 반환은 다음과 같습니다.
  - 0 은 정상입니다. 판정 불가이면 stderr 에 `[<hook 이름>] 스캐너 폴백(scan-unavailable) — 문자열 판정으로 처리합니다.` 를 쓰고, 문자열 판정(`git` 과 `commit` 이 함께 있는지)으로 세션 시작 위치 한 곳을 냅니다.
  - 그 밖의 코드는 바이너리를 쓸 수 없다는 뜻입니다. 호출부가 `commit_scan_off_exit` 로 알리고 통과합니다.
- `commit_scan_check` 는 바이너리를 쓸 수 있는지, 규약 번호가 맞는지 확인합니다. 종료 코드와 stderr 를 그대로 돌려줍니다.
- `commit_scan_off_exit [<종료 코드>]` 는 커밋 판정 가드가 꺼졌음을 `rd_core_off_notice` 로 알리고 hook 을 0 으로 끝냅니다. 사유는 `commit_scan_check` 의 stderr 첫 줄입니다. `check` 가 성공하면 `scan` 이 비정상으로 끝난 것이므로 사유는 `rd-commit-scan scan 이 비정상 종료했습니다 (종료 코드 <코드>)` 입니다.

### 현재 바이너리: `rd-publish-action` (규약 번호 1)

발행 큐의 요청 상태와 그 요청을 둘러싼 사실에서 「다음 행동」 안내 문구를 정합니다. 문구만 만들고 상태 전이나 파일 변경은 하지 않습니다.

| 명령 | 동작 |
| --- | --- |
| `next` | stdin 의 사실 JSON 을 읽어 다음 행동 문구를 냅니다. 인자는 없습니다. 인자가 있으면 입력을 읽기 전에 64 입니다. |

입력은 JSON 객체 하나입니다. 판정 대상 원문이 없으므로 개행 뒤 원문은 없습니다. 필드는 다음과 같습니다.

| 필드 | 타입 | 셸이 채우는 때 | 값 |
| --- | --- | --- | --- |
| `slug` | 문자열 | 언제나 | 요청 slug |
| `state` | 문자열 | 언제나 | 큐 상태 값 |
| `worktree` | 문자열·null | `granted`·`partial` | 요청 파일의 worktree 경로. 빈 값이면 null |
| `fr_branch` | 문자열·null | `granted`·`partial` | 요청한 fr 브랜치. 요청 값이 비었거나 `HEAD` 이면 요청 커밋의 task-state 에서 읽습니다. 그래도 없으면 null |
| `wt_gone` | 불·null | `granted`·`partial` | worktree 가 없거나 그 경로가 더 이상 그 worktree 가 아니면 true |
| `wt_title` | 문자열·null | `wt_gone` 이 false | worktree 의 task-state short-title. 빈 값이면 null |
| `wt_branch` | 문자열·null | `wt_gone` 이 false | worktree 의 현재 브랜치. 조회에 실패하거나 빈 값이면 null |
| `main_checkout` | 문자열·null | `granted` 이고 `wt_gone` 이 true | 기본 체크아웃 경로. 찾지 못하면 null |
| `blocking_registration` | 문자열·null | `granted` 이고 `wt_gone` 이 true | worktree 경로나 fr 브랜치를 쓰고 있는 git 등록 경로. 없으면 null |
| `path_blocked` | 불·null | `granted` 이고 `wt_gone` 이 true | worktree 경로에 git 이 모르는 파일이 남아 다시 만들 수 없으면 true |

- 셸이 채우지 않는 필드는 null 로 보냅니다. 바이너리는 없는 필드를 null 로 읽습니다.
- `slug`·`state` 가 문자열이 아니거나 다른 필드의 타입이 표와 다르면 65 입니다. JSON 이 아니거나 최상위가 객체가 아니어도, 값에 NUL 이 있어도 65 입니다.

출력과 종료 코드는 다음과 같습니다.

- `next` 는 문구를 끝 개행 없이 stdout 에 쓰고 0 으로 끝납니다. 모르는 상태 값이면 아무것도 쓰지 않고 0 입니다.
- 64 는 사용법 오류, 65 는 입력 오류, 78 은 규약 번호 불일치입니다. 1 은 쓰지 않습니다.
- stdout 쓰기가 실패하면 stderr 에 `출력하지 못했습니다: <사유>` 를 쓰고 74 로 끝납니다. 74 는 위 표에 없는 코드이므로 셸은 「쓸 수 없음」 으로 다룹니다.

#### 발행 큐 셸 함수 `lifecycle/publish_queue.sh`

`publish_queue.sh` 는 `_rd_core_common.sh` 가 있을 때만 source 하고, `RD_PUBLISH_ACTION_ABI=1` 을 정의합니다. 다음 함수를 제공합니다.

- `_pq_action_facts <slug> <state>` 는 위 입력 JSON 한 줄을 stdout 에 냅니다. 조회 오류는 버리고 언제나 0 을 돌려줍니다. `slug`·`state` 는 `rd_json_str <값>` 으로, 그 밖의 문자열 값은 `_pq_json_nstr <값>`(빈 값이면 `null`, 아니면 `rd_json_str`)으로 만듭니다.
- `_pq_blocking_registration <worktree> <fr 브랜치> <기본 체크아웃>` 는 worktree 경로나 fr 브랜치를 쓰는 git 등록 경로를 냅니다. 없으면 빈 값입니다. 기본 체크아웃은 부르는 쪽이 넘깁니다.
- `_pq_path_blocked <worktree>` 는 경로가 막고 있으면 0 을 돌려줍니다.
- `_pq_next_action <slug> <state>` 는 사실 JSON 을 파이프로 `rd_core_run publish-action "$RD_PUBLISH_ACTION_ABI" next` 에 넘겨, 개행 없는 한 줄을 냅니다. 언제나 0 을 돌려줍니다. 바이너리를 한 번만 실행하고 stdout·stderr·종료 코드를 한꺼번에 받습니다.
  - 종료 코드가 0 이면 stdout 을 그대로 냅니다.
  - 0 이 아니면 stdout 을 버리고 `다음 행동 판정 불가 — <사유>` 를 냅니다. 65·69·78 이면 사유는 stderr 첫 줄(끝 마침표를 뗌)입니다. 그 밖의 코드나 첫 줄이 없는 경우의 사유는 `rd-publish-action next 가 비정상 종료했습니다 (종료 코드 <코드>)` 이고, 첫 줄이 있으면 뒤에 `: <첫 줄>` 을 붙입니다.
  - `rd_core_run` 함수가 없으면 `다음 행동 판정 불가 — rd-core 셸 헬퍼가 없습니다: <헬퍼 경로>` 를 냅니다.

호출 세션의 감시는 먼저 `bash rd-workflow/scripts/rd watch register` 로 공유 데몬에 등록하고, 종료 코드가 0 이 아니면 `bash rd-workflow/scripts/rd publish watch` 를 백그라운드로 실행합니다(백그라운드 실행과 완료 알림이 없는 세션은 `rd-workflow/docs/flows/PUBLISH.md` 「Claude Code 가 아닌 호출 세션」 을 따릅니다). 등록이 0 이면 사건은 `[rd-watch]` 로 시작하는 글로 세션 입력에 오고, 글 아래 줄마다 `rd publish watch` 출력과 같게 처리하며 감시를 다시 걸 일은 없습니다. 같은 요청의 같은 상태는 slug·요청 번호·상태가 모두 같을 때 한 번만 처리합니다.

판정 불가는 사용자에게 명령마다 다음 행동 자리에서 보입니다. 상태 표시·사유·종료 코드·상태 전이는 바이너리를 쓸 수 있을 때와 같습니다.

| 명령 | 표시 |
| --- | --- |
| `rd publish status` | `<slug>  허가됨  -  → 다음 행동 판정 불가 — <사유>` |
| `rd publish wait` | `허가됨: <slug> — 다음 행동 판정 불가 — <사유>` 를 내고 0 |
| `rd publish watch` | `발행 결과 <slug>: 성공 → 다음 행동 판정 불가 — <사유>` 를 한 번 내고 0 |
| `rd task list` | `정리 보류: <slug> — 발행 요청이 「허가됨」 상태라 지우지 않음. 재시도: 다음 행동 판정 불가 — <사유> 뒤 rd task list 를 다시 실행` |

세션 시작 알림은 없습니다. 문구가 명령마다 사유를 보여 주므로 꺼진 사실이 드러납니다. hook 이 아니므로 `rd_core_off_notice` 를 쓰지 않습니다.

### 현재 바이너리: `rd-fr-index` (규약 번호 1)

FR 상세 파일과 인덱스를 읽어 FR 사이의 관계(선행 FR 의 완료 여부)를 판정하고, `/fr do` 가 착수할 FR 을 고릅니다. 파일을 고치지 않습니다.

| 명령 | 동작 |
| --- | --- |
| `readiness` | 활성 FR 마다 `<stem><TAB><판정>` 한 줄을 냅니다. 판정은 `ready`, `waiting:<stem>,<stem>`, `check:<stem>,<stem>`, `error:<사유>` 입니다. |
| `validate` | 관계 위반을 찾아 줄마다 냅니다. 위반이 있으면 1 로 끝납니다. |
| `candidates` | `/fr do` 가 고를 수 있는 FR 후보를 냅니다. |
| `auto-pick` | autopilot 이 고를 FR 을 냅니다. |
| `pick` | `/fr do` 의 줄기 배정(stream·hold·unread·skip·stale)을 냅니다. |

명령 뒤에 인자는 없습니다. 인자가 있으면 입력을 읽기 전에 64 입니다. 명령별 출력 줄의 형식은 이관 전 `fr_relations.sh`·`pick.py` 가 낸 바이트와 같고, 오류 줄의 접두(`fr_relations.sh: `, `pick.sh: `)도 바이너리가 씁니다.

입력은 JSON 객체 하나입니다. 판정 대상 원문이 없으므로 개행 뒤 원문은 없습니다. 관계 명령(`readiness`·`validate`·`candidates`·`auto-pick`)의 필드는 다음과 같습니다.

| 필드 | 타입 | 값 |
| --- | --- | --- |
| `root` | 문자열 | `fr_relations.sh` 가 정한 ROOT. 상대 경로면 그대로 넘깁니다. |
| `slugs` | 문자열·null | `--slugs` 값 원문. 없으면 null 입니다. `readiness`·`validate` 는 읽지 않습니다. |

`pick` 의 필드는 다음과 같습니다.

| 필드 | 타입 | 값 |
| --- | --- | --- |
| `mode` | 문자열 | `interactive` 또는 `headless`. 필수입니다. |
| `root` | 문자열·null | `--root` 값. `--root` 가 없으면 셸이 스크립트 위치에서 찾은 기준 체크아웃(평소 기본 체크아웃, 목표 루프에서는 루프 체크아웃)을 넣습니다. null 이면 바이너리가 현재 폴더의 실제 경로를 쓰지만 `pick.sh` 는 null 을 넘기지 않습니다. |
| `slugs` | 문자열 | `--slugs` 값. 없으면 빈 문자열입니다. |
| `max_streams` | 수·null | `--max-streams` 값. 없으면 null 입니다. |
| `active` | 문자열·null | `active.tsv` 경로. 셸은 `--active` 값을 넣고, 대화형이면 그 파일(`--active` 가 없으면 기본 체크아웃의 `active.tsv`)을 브랜치 조회 전에 임시 사본으로 떠서 사본 경로를 넣습니다. 파일이 없거나 읽지 못하면 빈 사본입니다. 사본 파일을 만들지 못하면 `--active` 값 그대로이고(`--active` 도 없으면 null), 이때 `fr_branches` 는 null 입니다. |
| `exclude` | 문자열 | `--exclude` 값. 없으면 빈 문자열입니다. |
| `main_checkout` | 문자열·null | 대화형이고 `active` 가 null 일 때만 셸이 채웁니다. `git worktree list --porcelain` 의 첫 worktree 경로입니다. 구하지 못하면 null 입니다. 기본 체크아웃의 `active.tsv` 사본을 떴으면 `active` 가 사본 경로이므로 null 입니다. |
| `fr_branches` | 문자열·null | 대화형일 때만 셸이 채웁니다. `refs/heads/fr` 아래 ref 이름을 개행으로 이은 값입니다. git 이 실패하면 null 이고, 이때 바이너리는 모든 감시 줄을 실행 중으로 봅니다. 셸은 `active.tsv` 사본을 뜬 뒤에 이 목록을 조회합니다. `handoff.py` 는 브랜치를 만든 뒤 감시 줄을 덧붙이므로(첫 줄이면 파일을 만들므로), 이 순서면 사본에 있는 줄의 브랜치는 목록에 있습니다(이관 전 `pick.py` 와 같은 순서). 사본 파일을 만들지 못하면 셸은 이 목록을 조회하지 않고 null 을 넘깁니다. 나중에 읽은 감시 줄을 먼저 만든 목록과 맞춰 낡은 줄로 오판하지 않기 위해서입니다. |

- 필드 타입이 표와 다르거나, JSON 이 아니거나, 최상위가 객체가 아니거나, 값에 NUL 이 있으면 65 입니다. 없는 필드는 null 로 읽습니다.
- 셸은 모든 문자열을 `rd_json_str` 로 만듭니다.

바이너리가 읽는 파일은 다음과 같습니다. 파일 위치는 사실 JSON 의 `root` 에서 계산합니다.

| 파일 | 읽는 명령 |
| --- | --- |
| `<root>/rd-workflow-workspace/backlog/items/` 아래 FR 상세 파일(`.md` 로 끝나고 `.` 로 시작하지 않으며 `README.md` 가 아닌 것) | 다섯 명령 모두 |
| `<root>/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md` | `validate`·`candidates`·`auto-pick`·`pick` |
| `active.tsv`(`--active` 또는 `<main_checkout>/rd-workflow-workspace/.lifecycle/fr-do/active.tsv`) | `pick` |
| `<root>/rd-workflow/config/workflow.json` (`fr_do_max_streams`) | `pick`, `max_streams` 가 null 일 때만 |

FR 의 status 규칙(어떤 status 가 활성·완료·선행으로 쓸 수 있는 상태인지)은 두 곳에 있습니다. 셸의 `scripts/_fr_status.sh` 와 Rust 의 `rd-core/fr-index/src/items.rs` 입니다. status 규칙을 바꾸는 작업은 두 곳을 함께 고칩니다. 활성 status 는 `idea`·`validated`·`ready-for-request`·`blocked`·`awaiting-merge` 이고, 이 가운데 `blocked` 와 `awaiting-merge`(구현을 마치고 PR 머지 대기)는 `pick`·`auto-pick` 이 고르지 않으며 선행으로 두면 `waiting` 입니다. 새 status 를 모르는 옛 바이너리는 그 FR 을 고르지는 않지만 `readiness`·`validate` 에서 `error:parse:status` 와 status 값 오류로 냅니다. `related files` 에서 경로를 읽는 규칙도 셸의 `scripts/_fr_related_files.sh` 와 `items.rs` 두 곳에 있고 함께 고칩니다.

종료 코드는 이 바이너리의 의미를 따로 갖습니다.

| 코드 | 뜻 |
| --- | --- |
| 0 | 결과를 냈습니다. |
| 1 | `validate` 에서 위반이 있습니다. 결과는 stdout 에 있습니다. |
| 3 | 판정 불가입니다. 상세 폴더가 없거나 읽지 못함, 인덱스가 없거나 구조가 깨짐, `--slugs` 를 해석하지 못함, `pick` 의 상태 폴더를 찾지 못함이 해당합니다. stdout·stderr 는 이관 전 스크립트가 종료 코드 2 로 낸 출력과 같습니다. |
| 64 | 모르는 명령이거나 명령 뒤에 인자를 줬습니다. 입력을 읽기 전에 검사합니다. |
| 65 | 입력 JSON 오류입니다. 위 입력 조건을 어겼습니다. |
| 74 | stdout 쓰기에 실패했습니다. stderr 에 `출력하지 못했습니다: <사유>` 를 씁니다. 위 규약 표에 없는 코드이므로 셸은 「쓸 수 없음」 으로 다룹니다. |
| 78 | 규약 번호 불일치입니다. |

판정 불가를 2 가 아니라 3 으로 내는 이유는 두 가지입니다. 규약은 2 를 쓰지 않습니다(hook 에서 2 는 차단입니다). 1 은 `validate` 가 「위반」 으로 씁니다. 진입점 셸은 3 을 이관 전과 같은 2 로 바꿔 호출부에 돌려줍니다.

출력은 계산이 끝난 뒤 한 번에 씁니다. 그래서 바이너리가 중간에 실패해도 stdout 에 일부만 나간 채로 끝나지 않습니다.

#### FR 셸 진입점 `fr_relations.sh`·`fr_do/pick.sh`

두 스크립트가 `rd_core_run fr-index "$RD_FR_INDEX_ABI" <명령>` 으로 바이너리를 부릅니다. `RD_FR_INDEX_ABI=1` 은 두 스크립트가 각각 정의합니다(서로를 source 하지 않습니다). 두 스크립트는 바이너리를 한 번만 실행하고 stdout·stderr·종료 코드를 한꺼번에 받은 뒤, 종료 코드를 보고 나서 stdout 을 냅니다. 바이너리가 비정상으로 끝나기 전에 stdout 에 쓴 내용은 밖으로 나가지 않습니다.

| 바이너리 종료 코드 | 진입점의 처리 |
| --- | --- |
| 0, 1 | stdout·stderr 를 그대로 내고 같은 코드로 끝납니다. |
| 3 | stdout·stderr 를 그대로 내고 2 로 끝납니다. |
| 그 밖(쓸 수 없음) | 받은 stdout 을 버리고 아래 표대로 사유를 내며 2 로 끝납니다. |

쓸 수 없을 때의 사유는 `rd_core_run` 이나 바이너리가 stderr 에 쓴 첫 줄에서 끝 마침표를 뗀 값입니다. 종료 코드가 64·65·69·78 이 아니거나 첫 줄이 없으면 사유는 `rd-fr-index <명령> 이 비정상 종료했습니다 (종료 코드 <코드>)` 이고, 첫 줄이 있으면 뒤에 `: <첫 줄>` 을 붙입니다. `rd_core_run` 함수가 없으면(`_rd_core_common.sh` 가 없음) 사유는 `rd-core 셸 헬퍼가 없습니다: <헬퍼 경로>` 입니다.

| 진입점·명령 | 표시 |
| --- | --- |
| `fr_relations.sh readiness`·`validate`·`candidates` | stderr 에 `fr_relations.sh: <사유>`, 종료 코드 2 |
| `fr_relations.sh auto-pick` | stdout 에 `unavailable` 한 줄과 `-<TAB><사유><TAB>템플릿 sync 를 다시 하거나 지원 환경(macOS Apple Silicon)에서 실행` 한 줄, stderr 에 `fr_relations.sh: <사유>`, 종료 코드 2 |
| `fr_do/pick.sh` | stderr 에 `pick.sh: <사유>`, 종료 코드 2 (`unavailable` 블록은 내지 않습니다) |

`auto-pick` 이 stdout 과 stderr 에 모두 사유를 내는 이유는 소비자가 서로 다르기 때문입니다. autopilot 은 stdout 의 둘째 줄을, `ralph_drain.sh` 는 stderr 의 마지막 줄을 중단 사유로 옮깁니다.

## 판 대조

바이너리와 스크립트가 서로 맞는 판인지 두 값으로 확인합니다.

### 규약 번호

- 바이너리마다 정수 하나입니다. `rd-hook-input` 의 규약 번호는 2 입니다.
- 명령, 인자, 출력 형식, 종료 코드의 뜻을 바꿀 때만 올립니다.
- 두 곳에 같은 값을 둡니다. Rust 의 `ABI` 상수(`rd-core/<이름>/src/main.rs`)와 셸 상수(`rd-hook-input` 은 `hooks/_hook_input.sh` 의 `RD_HOOK_INPUT_ABI`)입니다.
- 셸은 매 호출에 `--abi <N>` 을 넘깁니다. 값이 다르면 바이너리가 stderr 에 다음 문구를 쓰고 78 로 끝납니다.

```
rd-<이름> 규약 번호가 맞지 않습니다 (바이너리 <N>, 스크립트 <M>). 템플릿 sync 를 다시 하십시오.
```

### 소스 해시

- 개발 저장소의 빌드 스크립트가 크레이트 소스로 sha256 을 계산해 빌드 환경변수 `RD_CORE_SRC_HASH` 로 넘깁니다. 바이너리는 `--version` 에 그 값을 냅니다.
- 해시 입력은 그 크레이트와, 그 크레이트가 `path = "../<이름>"` 으로 의존하는 크레이트의 `Cargo.toml`, `Cargo.lock`, `*.rs` 입니다.
- 파일마다 `<rd-core/ 기준 상대 경로> <내용 sha256>` 한 줄을 만들고, `LC_ALL=C` 로 정렬해 이은 문자열의 sha256 이 소스 해시입니다.
- 소스 해시는 `rd-workflow/VERSION` 과 관계가 없습니다. 발행마다 바이너리가 바뀌지 않게 하기 위해서입니다. 바이너리는 Rust 소스가 바뀔 때만 다시 빌드하고 커밋합니다.
- `common` 을 고치면 모든 바이너리의 해시가 바뀌므로 모든 바이너리를 다시 빌드합니다.
- `rd-core/` 아래에 `.cargo/config*`·`rust-toolchain*` 같은 빌드 설정 파일을 더하면 해시 입력에도 더합니다. 입력에 빠진 파일이 바뀌어도 해시는 그대로여서, 빌드 결과가 달라진 바이너리를 「최신」 으로 판정합니다.

### 확인 지점

- 개발 저장소의 `scripts/build_template.sh` 안 `build_tree` 가 복사 전에 `bash scripts/build_core.sh check` 를 부릅니다.
- `check` 는 바이너리 크레이트마다 바이너리가 있는지, 실행할 수 있는지, `--version` 의 `src=` 가 지금 소스 해시와 같은지 봅니다. 하나라도 다르면 다음 문구를 stderr 에 쓰고 멈춥니다.

```
rd-<크레이트>: 바이너리가 소스와 맞지 않습니다 (바이너리 src=<값>, 소스 src=<값>). bash scripts/build_core.sh build 를 실행하고 바이너리를 커밋하십시오.
```

- 크레이트 폴더 안에 `target/` 이 있으면 `check` 가 멈춥니다. 산출물에 `target/` 이 섞이면 배포본이 수백 MB 로 커지기 때문입니다.
- full, lite, install-root, verify, publish 가 모두 `build_tree` 를 거칩니다. 그래서 소스보다 낡은 바이너리는 발행이나 루트 설치로 나가지 않습니다.
- `check` 는 바이너리를 실행합니다. darwin-arm64 가 아닌 머신에서는 `build_tree` 가 실패합니다.
- `rd-core/` 가 없는 정본 트리(빌더 테스트 fixture)에서는 `check` 가 아무것도 하지 않습니다.

## 쓸 수 없을 때

「쓸 수 없음」 은 다섯 경우입니다.

1. 이 플랫폼용 바이너리 파일이 없습니다.
2. 실행 권한이 없습니다.
3. 실행에 실패합니다(종료 코드 126·127, 다른 아키텍처 포함).
4. 규약 번호가 다릅니다(78).
5. 비정상으로 끝납니다(종료 코드 표에 없는 코드, 예: panic 의 134).

경우 1~3 은 `rd_core_run` 이 69 로 돌려줍니다. 경우 4 와 5 는 바이너리의 종료 코드가 그대로 나옵니다.

Rosetta 로 띄운 bash(예: Intel Homebrew 의 Node 로 실행한 Claude Code)는 Apple Silicon 에서도 `HOSTTYPE=x86_64` 입니다. `rd_core_run` 이 이때 arm64 바이너리를 불러 가드가 그대로 돕니다. Intel Mac 에서는 같은 호출이 경우 3 이 되고, 알림 사유는 「바이너리를 실행하지 못했습니다 (darwin-x86_64, 종료 코드 126)」 입니다.

소비 저장소가 `* text eol=lf` 같은 줄바꿈 정규화를 두면 git 이 바이너리의 CRLF 바이트열을 바꿔 경우 5 가 됩니다(macOS 가 서명이 깨진 실행 파일을 137 로 끝냄). 그래서 `rd-core-bin/` 에 `* binary` 한 줄짜리 `.gitattributes` 를 함께 배포합니다. 하위 폴더의 `.gitattributes` 가 상위 규칙을 이깁니다. 다만 `.git/info/attributes` 는 이 파일보다 앞서므로, 거기에 정규화 규칙을 둔 저장소는 `rd-workflow/scripts/rd-core-bin/* binary` 줄을 그 파일에도 더해야 합니다.

### hook: 가드를 끄고 통과합니다

hook 은 바이너리를 쓸 수 없으면 가드를 끄고 종료 코드 0 으로 끝납니다. 도구 호출은 막히지 않습니다. 사용자에게는 알림이 두 경로로 갑니다. 알림 문구는 한 줄입니다.

```
[rd-core] hook 가드가 꺼졌습니다 — <사유>. 지원 환경: macOS Apple Silicon.
```

`<사유>` 는 `rd_core_run` 이나 바이너리가 stderr 에 쓴 첫 줄이며, 끝의 마침표는 뗍니다. 규약 번호가 다르면 사유에 「템플릿 sync 를 다시 하십시오」 안내가 들어 있습니다.

알림 함수는 `rd_core_off_notice "<대상>" "<사유>"`(`hooks/_hook_input.sh`)입니다. `<대상>` 은 조사까지 받는 구절이고, 알림은 `[rd-core] <대상> 꺼졌습니다 — <사유>. 지원 환경: macOS Apple Silicon.` 한 줄입니다. 대상은 둘입니다.

| 대상 | 쓰는 곳 | 알림 문구 접두 |
| --- | --- | --- |
| `hook 가드가` | `hook_input_off_notice` | `[rd-core] hook 가드가 꺼졌습니다 — ` |
| `커밋 판정 가드가` | `commit_scan_off_exit` | `[rd-core] 커밋 판정 가드가 꺼졌습니다 — ` |

두 대상은 같은 표시 디렉터리(`${TMPDIR:-/tmp}/rd-core-off.<session_id>`)를 쓰므로, 한 세션에서 화면 알림은 대상과 상관없이 한 번만 나옵니다.

커밋 판정 가드(`rd-commit-scan`)의 알림 경로는 앞의 표에서 `커밋 판정 가드가` 를 쓰는 다음 둘입니다.

1. 세션 시작: `hooks/session_start.sh` 가 `rd-hook-input` 의 `check` 가 성공했을 때만 `commit_scan_check` 를 부릅니다. 실패하면 `[rd-core] 커밋 판정 가드가 꺼졌습니다 — <사유>. 지원 환경: macOS Apple Silicon.` 와 `[rd-core] 이 알림을 사용자에게 전하십시오.` 를 평문으로 출력합니다. `rd-hook-input` 의 `check` 가 먼저 실패하면 hook 가드 알림만 나옵니다.
2. 커밋 판정이 필요한 첫 호출: 가드 hook 이 `commit_target_roots` 의 반환이 0 이 아닌 것을 보고 `commit_scan_off_exit` 를 부릅니다. 화면에 `{"systemMessage":"[rd-core] 커밋 판정 가드가 꺼졌습니다 — …"}` 가 나오고 hook 은 0 으로 끝나 호출을 통과시킵니다.

`commit_scan_off_exit` 처럼 알림을 내는 함수는 명령 치환 안에서 부르지 않습니다. 명령 치환 안의 함수는 종료 코드만 돌려주고, 호출부가 알립니다(`roots="$(commit_target_roots …)" || commit_scan_off_exit "$?"`). 알림의 stdout 이 치환 결과에 섞이지 않게 하기 위해서입니다.

hook 가드(`rd-hook-input`)의 알림 경로는 다음과 같습니다.

1. 세션 시작에서 모델 문맥으로 알립니다.
   - `hooks/session_start.sh` 가 `hook_input_check` 를 한 번 부릅니다.
   - 실패하면 평문으로 알림 문구 한 줄과 `[rd-core] 이 알림을 사용자에게 전하십시오.` 한 줄을 출력합니다.
   - 성공하면 출력은 바뀌지 않습니다.
2. 가드가 판정해야 할 첫 호출에서 화면으로 알립니다.
   - 가드 hook 이 `read_hook_input` 에서 바이너리를 쓸 수 없음을 확인하면 `hook_input_off_notice` 가 `{"systemMessage":"<알림>"}` 를 stdout 에 냅니다.
   - 세션마다 한 번만 냅니다. 표시 디렉터리 `${TMPDIR:-/tmp}/rd-core-off.<session_id>` 를 `mkdir` 해서 만들면 알립니다. 만들지 못했는데 디렉터리가 이미 있으면 이미 알린 세션이므로 조용합니다. 만들지 못했고 디렉터리도 없으면(임시 폴더에 쓸 수 없음) 첫 알림이 사라지지 않게 알립니다. `session_id` 를 꺼내지 못하면 매번 알립니다.
   - 빠른 종료로 판정할 것이 없는 호출은 바이너리를 부르지 않으므로 알리지 않습니다.
   - 표시 디렉터리는 지우지 않습니다. 쓸 수 없는 세션마다 빈 디렉터리 하나가 남고, OS 의 임시 폴더 정리가 지웁니다.

세션 시작 알림은 모델이 사용자에게 전해야 보입니다. 화면 알림은 PreToolUse 의 `systemMessage` 로 나옵니다. SessionStart 의 `systemMessage` 는 화면에 보이지 않기 때문에 세션 시작 hook 은 JSON 이 아니라 평문을 씁니다.

### 그 밖의 셸: 69 로 멈춥니다

hook 이 아닌 셸 스크립트(이후 단계의 판정 스크립트)는 판정을 대신할 경로가 없습니다. `rd_core_run` 이 사유를 stderr 에 쓰고 69 를 돌려주면, 부른 스크립트는 그 종료 코드로 멈춥니다.

예외가 하나 있습니다. 결과가 행동을 정하지 않고 안내 문구만 만드는 바이너리는 멈추지 않습니다. 그 문구 자리만 `<무엇> 판정 불가 — <사유>` 로 바꾸고 나머지는 그대로 진행합니다. 현재는 `rd-publish-action` 이 여기에 해당하며, 문구는 `다음 행동 판정 불가 — <사유>` 입니다. 결과가 행동을 정하는 바이너리(예: 이후 단계의 판정 스크립트)는 위 규칙대로 69 로 멈춥니다.

두 번째 예외가 있습니다. 스크립트가 자기 「실행 불가」 종료 코드를 이미 정했고 호출부가 그 코드를 판정 불가로 다루면, 바이너리를 쓸 수 없을 때 69 대신 그 코드로 멈춥니다. 사유는 stderr 에 냅니다. 현재는 `fr_relations.sh` 와 `fr_do/pick.sh` 가 여기에 해당하며 코드는 2 입니다(「`rd-fr-index`」 절).

### 사용자가 할 일

- 알림에 「바이너리가 없습니다」 가 있으면 템플릿 sync 를 다시 하거나, 소비 저장소의 `.gitignore` 를 확인합니다(「소비 저장소의 `.gitignore`」 절).
- 알림에 「규약 번호가 맞지 않습니다」 가 있으면 템플릿 sync 를 다시 합니다. 스크립트와 바이너리의 판이 어긋난 상태입니다.
- 발행 큐의 다음 행동 자리에 `다음 행동 판정 불가 — …` 가 나오면 바로 위 항목과 같이 템플릿 sync 를 다시 하거나 `.gitignore` 를 확인합니다. 상태 전이와 명령의 종료 코드는 그대로입니다.
- `/fr list` 가 `관계 판정 불가 — 의존 상태를 표시하지 않습니다 — <사유>` 를 내거나, `/fr do` 고르기가 종료 코드 2 와 `fr_relations.sh: <사유>`·`pick.sh: <사유>` 를 내면 같은 조치를 합니다. 템플릿 sync 를 다시 하거나 `.gitignore` 를 확인합니다. `/fr do` 는 선별과 엔진 시작 전에 멈춥니다.
- macOS Apple Silicon 이 아닌 환경에서는 가드가 꺼진 채로 돕니다. 이 환경은 지원 범위 밖입니다.

## 새 크레이트를 더하는 순서

새 영역의 판정 로직을 옮길 때 아래 순서를 따릅니다. 이름 `<이름>` 은 크레이트 폴더 이름입니다.

1. `rd-workflow/scripts/rd-core/<이름>/` 에 바이너리 크레이트를 만듭니다. `Cargo.toml` 은 `hook-input` 을 본떠 `rd-core-common = { path = "../common" }`, release 프로필, 빈 `[workspace]` 표를 넣습니다. `[workspace]` 가 없으면 빌드 stage 상위 폴더의 `Cargo.toml` 이 빌드를 바꿀 수 있습니다(「빌드 방식」). 새 크레이트 폴더에서 `cargo generate-lockfile` 을 실행해 `Cargo.lock` 을 만듭니다. 이 명령은 `target/` 을 만들지 않습니다. `build` 와 `test` 는 둘 다 `--locked` 로 돌므로 `Cargo.lock` 이 없으면 단계 2에서 실패합니다. `Cargo.lock` 은 소스 해시 입력이므로 단계 5에서 소스와 함께 커밋합니다. 단계 1~2 에서 `build_core.sh` 가 아닌 다른 cargo 명령을 직접 돌릴 때는 `CARGO_TARGET_DIR` 를 크레이트 폴더 밖으로 지정합니다. 크레이트 안에 `target/` 이 생기면 `build_core.sh check` 가 거부합니다. `src/main.rs` 는 `rd_core_common::run` 에 규약 번호 상수 `ABI`, 소스 해시, 명령 처리 함수를 넘깁니다. 소스 해시는 `option_env!("RD_CORE_SRC_HASH")` 로 읽습니다. 새 크레이트는 같은 폴더 이름 규칙(`rd-<이름>`)을 따릅니다. Rust 소스에 `BUILD:FULL_ONLY` 나 `BUILD:LITE_ONLY` 문자열을 쓰지 않습니다. 템플릿 빌드의 마커 처리가 바이너리까지 훑기 때문입니다.
2. 단위 테스트를 씁니다. 새 회귀 단언은 변이를 넣어 실패하는지 확인합니다(`rd-workflow/docs/guides/mutation-check.md`). 개발 저장소에서 `bash scripts/build_core.sh test` 로 돌립니다.
3. 개발 저장소 루트에서 `bash scripts/build_core.sh build <이름>` 으로 바이너리를 만듭니다.
4. 셸 쪽에 규약 번호 상수를 둡니다. 값은 Rust 의 `ABI` 와 같아야 합니다. 바이너리는 `rd_core_run <이름> <규약 번호> <명령> [인자...]` 로 부릅니다.
5. 바이너리(`rd-core-bin/rd-<이름>-darwin-arm64`)와 소스를 함께 커밋합니다. 소스만 커밋하면 `build_tree` 의 확인이 실패합니다.
6. self_test 의 `build` 그룹과, 고친 영역의 그룹을 돌립니다. `build` 그룹에는 `cargo test` 스텝과 `build_tree` 의 바이너리 확인이 들어 있습니다.

`common` 을 고쳤다면 모든 바이너리가 다시 빌드 대상이 됩니다. 마감 보고에 그 사실을 적습니다.

## 판정 로직을 옮기는 방식

새 영역의 판정 로직을 셸에서 바이너리로 옮길 때 아래 열 항목을 따릅니다. 「새 크레이트를 더하는 순서」 가 파일과 빌드를 다루고, 이 절은 판정 로직의 모양을 다룹니다.

1. **판정 함수**: 판정은 입출력이 없는 함수 하나로 둡니다. 외부 사실은 사실 JSON 으로 받습니다. 무엇을 조회할지가 판정 중에 정해지는 읽기 전용 조회(예: 경로 풀기)만 trait 인자로 받습니다. 바이너리가 OS 구현을 넣고 단위 테스트가 표 구현을 넣습니다. 판정 대상이 파일이고 셸이 넘기기에 비싸면(파일 수가 많음) 바이너리의 `main` 이 파일을 읽고, 판정 함수는 읽은 값을 받습니다. 파일 읽기는 임시 폴더를 쓰는 테스트로 지킵니다.
2. **입력**: 사실은 JSON 으로 넘깁니다. 판정 대상이 파일이면 그 위치를 사실 JSON 의 경로 필드로 받습니다. 필드는 snake_case 이고, 없는 사실은 `null` 이며, 셸은 `rd_json_str` 로 만듭니다. 필드 타입이 틀리면 65 입니다. 판정 대상 원문(명령처럼 길 수 있고 바이트 그대로 판정해야 하는 값)이 있으면 JSON 에 넣지 않고, JSON 한 줄과 개행 뒤에 원문 그대로 둡니다. 원문이 없는 바이너리는 JSON 한 덩어리만 넘깁니다. 입력은 변수에 담지 않고 파이프로 바이너리에 바로 넘깁니다. 셸이 사실을 모을 때는 다음 두 가지를 지킵니다.
    - 셸이 git 사실과 파일 내용을 함께 모으는 판정은 이관 전 구현의 조회 순서도 계약입니다. 다른 프로세스가 같은 사실을 동시에 바꾸면 조회 순서가 결과를 바꾸기 때문입니다(예: 감시 파일과 `fr/*` 브랜치 목록). 사실 수집 함수를 새로 쓸 때 이관 전 조회 순서를 spec 에 표로 적고 같은 순서로 조회합니다.
    - 셸이 파일 내용을 사본으로 떠서 넘길 때는 경로를 명령 인자로 주지 않고 리다이렉트(`< "$경로"`)로 읽습니다. 명령이 `-` 로 시작하는 경로를 옵션으로 읽기 때문입니다.
3. **출력**: `_<접두>_<이름>='<값>'` 대입문으로 냅니다. 접두는 크레이트마다 두 글자입니다(`hi`, `cs`). 목록은 개수 변수 `_<접두>_n<이름>` 과 항목 변수 `_<접두>_<이름>_<i>`(i 는 1부터)로 냅니다. 이미 정한 이름(`_cs_ncand`)은 그대로 씁니다. 값이 바이트열이면 크레이트 안의 바이트열 인용 함수를 씁니다.
4. **종료 코드**: 0 은 결과를 냅니다. 65 는 입력 오류입니다. 64·69·78 과 그 밖의 코드는 「쓸 수 없음」 입니다. 1 의 뜻과, 셸이 1 과 65 를 어떻게 다루는지는 크레이트마다 다르므로 이 문서의 그 바이너리 절에 적습니다. `rd-hook-input` 은 1 을 「값 없음·거짓」 으로, 65 를 「해독할 수 없음」(막음, `extract_json_field.undecodable`)으로 다룹니다. `rd-commit-scan` 은 1 을 「판정 불가」 로 쓰고, 셸은 1 과 65 를 모두 판정 불가(문자열 판정 폴백)로 다룹니다. `rd-publish-action` 은 1 을 쓰지 않고, 0 이 아닌 모든 종료 코드(65 포함)를 판정 불가 문구(`다음 행동 판정 불가 — <사유>`)로 다룹니다. 새 크레이트는 1 과 65 가 판정을 끄는 쪽인지 막는 쪽인지를 가드의 안전한 쪽으로 정해 적습니다.
5. **단위 테스트**: 판정 표 하나와 테스트 함수 하나를 둡니다. 행마다 `id`, 입력, 기대값을 적고, 어긋난 행을 모두 모아 보고합니다. 기대값은 이관 전 구현의 출력입니다. 출처가 옛 테스트면 옛 `id` 를 씁니다. 파일 시스템 같은 외부 상태가 필요한 행은 실제 환경에서 이관 전 구현으로 돌린 출력을 표기만 바꿔 씁니다. 이관 전 구현이 macOS awk(onetrue-awk)이면 그 특이점을 표 행으로 넣어 지킵니다. 확인한 특이점은 셋입니다. `split(s, a, "/")` 처럼 구분자가 한 글자이면 개행에서도 끊습니다. `index(s, "")` 는 1 을 돌려줍니다. UTF-8 로캘에서 UTF-8 이 아닌 바이트가 정규식에 닿으면 `towc: multibyte conversion failure` 로 죽으므로 기대값은 `LC_ALL=C` 로 얻습니다.
6. **차분 확인**: 이관 전 구현과 바이너리를 같은 입력 묶음(단위 표, 기존 통합 테스트 입력, 시드를 고정한 무작위 입력)에 돌려 대조합니다. 기존 통합 테스트 입력은 테스트 파일에서 정규식으로 뽑지 않습니다. 이관 전 트리 사본의 판정 함수 첫 줄에 기록 장치를 넣고 테스트를 그대로 돌려, 실제로 받은 입력을 모읍니다. 셸이 사실을 모으는 판정은 판정 함수가 받은 입력이 아니라 새 사실 수집 함수가 낸 사실을 모읍니다. 그리고 지우기 전 통합 테스트를 이관 후 구현에 돌리는 끝에서 끝까지의 확인을 더합니다. 일회성 확인이며 결과만 검증 보고서에 남깁니다.
7. **self_test 등록**: cargo 단위 테스트는 기존 `build` 그룹 스텝이 모든 크레이트를 돌리므로 따로 등록하지 않습니다. 셸 배선 테스트 파일(`test_<영역>.sh`)을 새로 만들면 고친 영역의 그룹에 등록합니다. `rd-commit-scan` 의 배선 테스트는 `hooks/test_commit_scan.sh` 이고 `hooks` 그룹에 있습니다. `rd-publish-action` 의 배선 테스트는 `lifecycle/test_publish_action.sh` 이고 `lifecycle` 그룹에 있습니다.
8. **통합 케이스 정리**: 셸이 판정 결과를 쓰는 갈래마다 케이스를 하나만 남깁니다. 같은 갈래를 판정 입력만 바꿔 지나는 케이스는 표로 옮긴 뒤 지웁니다. 지운 케이스의 입력은 모두 표에 있어야 합니다. 남기는 케이스가 판정 경로에 닿는지는 판정 결과를 버리는 변이로 FAIL 을 확인합니다. 셸이 모으는 사실은 사실 수집 함수를 직접 부르는 셸 케이스로 지킵니다.
9. **쓸 수 없을 때(hook)**: `rd_core_off_notice "<대상>" "<사유>"` 로 알리고 `exit 0` 합니다. 명령 치환 안에서 부르는 함수는 종료 코드만 돌려주고 호출부가 알립니다. 세션 시작 hook 에 그 바이너리의 `check` 를 더합니다.
10. **호출 경로와 소비자 점검**: 셸 판정을 바이너리로 바꿀 때 다음 다섯 가지를 확인합니다.
    - 판정 결과를 버리는 호출 경로를 찾고, 결과가 필요할 때만 바이너리를 부릅니다.
    - 남길 통합 단언은 판정 결과를 쓰는 호출부 목록과 대조합니다. 단언이 없던 갈래에도 하나를 둡니다.
    - 판정 결과 문자열을 받는 diff 밖 소비자를 출력 문구로 검색하고, PR 본문 「맞닿은 곳」 에 적습니다.
    - 실행 불가 종료 코드를 받는 소비자 문서(skill 문서처럼 사람과 모델이 읽고 따르는 문서)마다 그 코드의 실패 처리 문장이 있는지 확인합니다. 없으면 그 문서에 한두 문장을 더합니다.
    - 실행 시간 기준은 첫 구현으로 바로 잽니다. 기준을 넘으면 사실 수집 쪽 비용부터 잽니다.

## 개발 저장소 명령

아래 명령은 이 템플릿의 개발 저장소 루트에서 입력합니다. `scripts/build_core.sh` 는 개발 저장소 전용이며 배포하지 않습니다.

```
bash scripts/build_core.sh build [<크레이트>...]
bash scripts/build_core.sh check [<정본 루트>]
bash scripts/build_core.sh test
bash scripts/build_core.sh src-hash <크레이트> [<정본 루트>]
```

| 명령 | 동작 |
| --- | --- |
| `build [<크레이트>...]` | 바이너리를 빌드해 `rd-core-bin/` 에 둡니다. 인자가 없으면 `src/main.rs` 가 있는 모든 크레이트가 대상입니다. 이미 있는 바이너리의 `--version` 해시가 소스 해시와 같으면 「최신」 을 출력하고 건너뜁니다. darwin-arm64 와 `cargo` 가 필요합니다. |
| `check [<정본 루트>]` | 커밋된 바이너리가 소스와 맞는지 확인합니다. 「판 대조」 절의 확인과 같습니다. |
| `test` | 크레이트마다 `cargo test --locked` 를 돌립니다. |
| `src-hash <크레이트> [<정본 루트>]` | 크레이트의 소스 해시 한 줄을 냅니다. |

### 빌드 방식

- `build` 는 `rd-core/` 를 고정 경로 `/private/tmp/rd-core-stage-<소스 해시>` 에 복사해 거기서 빌드합니다. cargo 빌드가 성공하면 그 사본을 지우고, 실패하면 원인을 볼 수 있게 남깁니다. 제자리에서 빌드하지 않습니다.
- 이유는 다음과 같습니다. cargo 가 path 의존 크레이트의 절대 경로를 `-C metadata` 에 넣고, 그 값이 Mach-O 의 LC_UUID 와 코드 서명을 바꿉니다. 해시가 이름인 고정 경로에서 빌드하면 체크아웃 위치가 달라도 같은 소스에서 같은 바이트가 나옵니다.
- 같은 해시를 동시에 빌드하면 한쪽이 다른 쪽의 stage 를 지워 cargo 빌드가 실패할 수 있습니다. 실패한 쪽은 배포 파일을 바꾸지 않습니다. 다시 실행하면 됩니다.
- `/private/tmp` 는 모든 계정이 쓸 수 있는 폴더입니다. 그래서 `build` 는 매번 stage 를 이 계정만 쓰는 빈 폴더(권한 700)로 새로 만듭니다. 같은 이름의 폴더나 링크가 다른 계정의 것이면 멈춥니다.
- stage 상위 폴더의 파일은 빌드에 들어가지 않습니다. 다른 계정이 그 폴더에 파일을 두어도 빌드가 바뀌지 않게 하는 장치는 두 가지입니다.
  - cargo 는 작업 폴더에서 위로 올라가며 `.cargo/config`·`.cargo/config.toml` 을 읽고, rustup 은 `rust-toolchain`·`rust-toolchain.toml` 을 찾습니다. 둘 다 작업 폴더 기준입니다. 그래서 `build` 는 cargo 를 루트 폴더(`/`)에서 `--manifest-path <stage>/<크레이트>/Cargo.toml` 로 부릅니다. 그러면 탐색하는 곳이 `/` 하나와 `$CARGO_HOME`(이 계정의 cargo 설정과 레지스트리 캐시)뿐입니다. macOS 의 `/` 는 root 소유의 읽기 전용 시스템 볼륨이라 어느 계정도 여기에 파일을 둘 수 없습니다. 홈 폴더처럼 권한·ACL 로 다른 계정이 쓸 수 있는 폴더는 탐색에 들어가지 않습니다.
  - cargo 는 워크스페이스 루트(`[workspace]` 가 있는 `Cargo.toml`)를 manifest 폴더에서 위로 올라가며 찾습니다. 상위의 워크스페이스가 크레이트를 member 로 잡으면 그 프로필·잠금 파일이 빌드에 쓰입니다. 그래서 모든 크레이트의 `Cargo.toml` 에 빈 `[workspace]` 표를 둡니다. 크레이트가 자기 워크스페이스의 루트가 되어 탐색이 거기서 멈춥니다.
- `RUSTFLAGS` 의 `--remap-path-prefix` 가 소스 사본, cargo 홈, target 폴더의 경로를 고정 이름(`/rd-core`, `/cargo`, `/rd-core-target`)으로 바꿉니다.
- `CARGO_TARGET_DIR` 는 `<git 공용 디렉터리의 절대 경로>/rd-core-target` 입니다. 정본 트리 안에 `target/` 을 만들지 않습니다. worktree 를 여럿 써도 빌드 산출물 폴더는 하나입니다.
- cargo 가 끝나면 산출물을 `rd-core-bin/` 안의 후보 파일(`.rd-<크레이트>.new.<임의 문자>`)로 복사합니다. 후보의 `--version` 해시가 소스 해시와 같을 때만 `mv` 로 배포 파일을 바꿉니다. 다른 worktree 의 빌드가 그 사이 같은 산출물 폴더를 바꾸면 해시가 달라 멈추고, 배포 파일은 그대로 남습니다. 다시 실행하면 됩니다.
- 후보 파일은 배포 파일과 같은 폴더에 있어 `mv` 가 이름 바꾸기 한 번으로 교체합니다. 교체 전에 복사가 끊기거나 디스크가 차도 기존 배포 파일은 바뀌지 않습니다. `build` 가 실패하거나 INT·TERM·HUP 신호로 끝나면 후보 파일을 지웁니다. `kill -9` 처럼 정리할 수 없게 끝나면 후보 파일이 남고 `git status` 에 추적하지 않는 파일로 나옵니다. 그러면 `check` 가 「build_core.sh build 가 남긴 후보 파일이 있습니다」 로 멈춥니다. `build_template.sh` 의 full·lite·install-root·verify 와 그것을 부르는 발행이 rsync 전에 `check` 를 부르므로, 남은 후보 파일이 템플릿 산출물과 발행 커밋에 들어가지 않습니다. 그 파일을 지운 뒤 다시 실행하십시오.
- Rust 툴체인 버전이 오르면 같은 소스여도 바이트가 달라질 수 있습니다. 해시가 같으면 `build` 는 다시 빌드하지 않습니다.

## 소비 저장소의 `.gitignore`

소비 저장소는 `rd-workflow/` 를 자기 저장소에 커밋합니다. 그 저장소의 `.gitignore` 가 `rd-workflow/scripts/rd-core-bin/` 이나 `rd-workflow/scripts/rd-core/` 를 무시하면 바이너리가 커밋에서 빠집니다.

- 증상: sync 가 기본 체크아웃에 바이너리를 써도 `git add` 가 경고 없이 바이너리를 뺍니다. 그래서 커밋에서 만든 worktree(promote 가 만드는 작업 worktree)와 다른 clone 에는 바이너리가 없습니다. 그 worktree 에서 세션을 열면 세션 시작 알림이 「파일 없음」 사유로 가드가 꺼졌다고 알립니다.
- 흔한 무시 패턴(`bin/`, `build/`, `dist/`, `out/`, `target/`, `lib/`, `debug/`)은 `rd-core-bin` 과 `rd-core` 이름과 겹치지 않습니다. 폴더 이름을 `bin` 이 아닌 `rd-core-bin` 으로 정한 이유입니다. Visual Studio 계열의 `[Bb]in/` 패턴은 어느 깊이의 `bin/` 이든 무시합니다.
- 해결: 소비 저장소의 `.gitignore` 에서 무시를 푸는 예외 줄을 더합니다. 무시 줄 아래에 다음 줄을 둡니다.

```
!rd-workflow/scripts/rd-core-bin/
```

- 소스 폴더 `rd-workflow/scripts/rd-core/` 가 무시되고 있으면 같은 방식으로 `!rd-workflow/scripts/rd-core/` 를 더합니다.
- 예외 줄을 더한 뒤 소비 저장소 루트에서 `git add rd-workflow/scripts/rd-core-bin/` 으로 바이너리를 추가하고 커밋합니다. `git check-ignore -v rd-workflow/scripts/rd-core-bin/rd-hook-input-darwin-arm64` 가 아무것도 출력하지 않으면 무시되지 않는 상태입니다.
