# 세션 백엔드 — 동작 표와 백엔드를 더하는 법

세션 백엔드는 rd-workflow 가 작업 세션을 띄우고 다루는 곳입니다. 지금은 셋입니다.

| 백엔드 | 값 | 명령 | 파일 |
|---|---|---|---|
| 터미널 herdr | `herdr` | `herdr` | `rd-workflow/scripts/lifecycle/session_backends/herdr.sh` |
| herdr app | `hc` | `hc` | `rd-workflow/scripts/lifecycle/session_backends/hc.sh` |
| Orca | `orca` | `orca` | `rd-workflow/scripts/lifecycle/session_backends/orca.sh` |

백엔드 하나의 코드는 파일 하나에 있습니다. 이 문서가 동작 표의 정본입니다.

## 구조

- `lifecycle/session_launch.sh` 는 공통 코드(모델·기동 인자, 인계 문구, 시간 상한, JSON 읽기 도우미, 백엔드 판정)와 디스패치를 가집니다. 파일 끝에서 `session_backends/` 의 세 파일을 source 합니다.
- 백엔드 파일은 `sb_<백엔드>_<동작>` 함수를 정의합니다. `session_launch.sh` 의 공통 도우미를 부르므로 단독으로 source 하지 않습니다.
- 디스패치 함수는 둘입니다.
  - `session_backend_has <백엔드> <동작>` 은 그 함수가 있으면 종료 코드 0 입니다.
  - `session_backend_call <백엔드> <동작> [인자…]` 는 그 함수를 부르고 stdout·stderr·종료 코드를 그대로 돌려줍니다. 함수가 없거나 백엔드 값이 `herdr`·`hc`·`orca` 가 아니면 stderr 에 「<백엔드> 백엔드는 <동작> 을 지원하지 않습니다」 를 내고 종료 코드 3 입니다.
- `session_launch.sh` 의 공개 함수(`session_launch`, `session_handoff_deliver`, `session_probe`, `session_tab_close_if_ended`, `session_caller_alive`, `session_backend_usable`, `session_is_orca_child` 등)는 이름·인자·출력·종료 코드를 그대로 두고 안에서 백엔드 동작을 부릅니다. 부르는 쪽(`promote.sh`·`tasks_list.sh`·`_task_common.sh` 등)은 공개 함수만 씁니다.

## 어느 백엔드를 쓰는가

- 줄기의 백엔드는 작업 색인의 `launch-backend` 입니다. 줄기를 띄울 때 promote 가 기록합니다. 감시·마감·`stream.sh` 는 빈 값을 `herdr` 로 봅니다. 탭 닫기와 발행 큐의 탭 정리는 빈 값을 대상이 아닌 것으로 봅니다.
- 이 세션이 어느 백엔드 안인지는 `session_launch_backend` 가 정합니다(터미널 herdr → herdr app → Orca → `none`). `bash rd-workflow/scripts/fr_do/stream.sh backend` 가 같은 값을 냅니다.
- 줄기를 읽고 다루는 동작(아래 「줄기를 읽고 다루는 동작」)은 환경 변수를 요구하지 않습니다. 그 백엔드의 명령이 있는지만 봅니다. 감시 데몬처럼 세션 밖에서 도는 프로세스도 부르기 때문입니다.

## 동작 표

`<대상>` 은 그 백엔드가 세션을 가리키는 값입니다. 줄기는 `session_agent_name <slug>`(slug 가 32자를 넘으면 앞 32자) 이고, 자기 세션은 `self_id` 의 값입니다.

### 기동·인계·생존

| 동작 | 인자 | 결과 | herdr | hc | orca |
|---|---|---|---|---|---|
| `usable` | 없음 | 이 셸에서 이 백엔드로 세션을 띄울 수 있으면 종료 코드 0 (환경 변수와 명령이 모두 있음) | 있음 | 있음 | 있음 |
| `launch` | `<worktree> <slug> <REQUEST 경로> <모델> <effort> <agent>` | 세션을 띄우고 stdout 한 줄 `ok`·`failed`·`unknown` | 있음 | 있음 | 있음 |
| `handoff_deliver` | `<slug> <worktree> <REQUEST 경로> <mode> <agent>` | 인계 문구를 전달하거나 처리 여부를 확인. 종료 코드 0 전달됨 / 1 보내지 않음 / 2 모름 | 있음 | 있음 | 있음 |
| `probe` | `<slug> <worktree>` | stdout 한 줄 `alive`·`dead`·`unknown` | 있음 | 있음 | 있음 |
| `observe_name` | `<slug> <worktree> <worktree 물리 경로>` | 종료 판정용 이름 관측. stdout `absent`, `alive<TAB><근거>`, `unknown<TAB><원인>` | 있음 | 있음 | 있음 |
| `caller_alive` | `<호출 세션 ID>` | 종료 코드 0 생존 / 1 소실 / 2 판정 불가 | 있음 | 있음 | 있음 |
| `tab_close` | `<slug>` | 발행을 마친 작업의 탭, 또는 `/fr do` 재기동의 설계 탭을 판정해 닫음. 종료 코드 0 닫음 / 1 닫지 않음(사유 stdout 한 줄) / 2 이미 없음 | 있음 | 있음 | 닫지 않고 안내만 냄 |
| `is_child` | 없음 | 내가 이 백엔드로 띄운 자식 세션이면 종료 코드 0 | 없음 | 없음 | 있음 |

`tab_close` 의 규칙은 두 백엔드가 같고 화면을 얻는 방법만 다릅니다.

- 터미널 herdr: 탭 이름이 작업과 같고, pane 이 하나이고, 탭 안의 세션이 모두 입력 대기(`idle`·`done`)이고, 입력창에 보내지 않은 글이 없을 때 닫습니다. 입력창은 화면의 색 정보(`paint`)로 봅니다.
- herdr app: 세션의 기동 폴더가 색인의 `worktree-path`(논리 경로나 물리 경로)와 같고, 세션이 입력 대기이고, 입력창에 보내지 않은 글이 없을 때 그 세션의 터미널을 `hc kill` 로 끝냅니다. 입력창은 `hc attach --observe` 가 내는 색이 든 화면으로 봅니다(`hc read` 는 색을 주지 않아 흐린 추천 입력어와 쓰다 만 글을 구분하지 못함). 터미널이 끝나면 앱이 그 탭을 없애고, 같은 탭에 나눠 둔 다른 pane 은 다른 터미널이라 남습니다. 같은 이름을 쓰는 다른 저장소의 세션은 기동 폴더가 달라 끝내지 않습니다.
- 두 백엔드 모두 닫기 직전에 판정을 한 번 더 합니다. 「발행을 마친」 은 부르는 쪽(`tasks_list.sh` 의 지연 정리)이 확인합니다. `/fr do` 재기동(`fr_do/relaunch.sh`)은 전환 요청 보고와 작업 상태 `구현 대기` 를 확인한 뒤 부릅니다.

### 줄기를 읽고 다루는 동작

| 동작 | 인자 | 결과 | herdr | hc | orca |
|---|---|---|---|---|---|
| `self_id` | 없음 | 이 세션의 `<대상>`. 그 백엔드 안이 아니면 빈 값 | `HERDR_PANE_ID` | `HC_TERMINAL_ID` | 없음 |
| `status` | `<대상>` | stdout 한 줄 `<상태><TAB><변화 표지><TAB><화면 ID>`. 상태는 `idle`·`working`·`done`·`blocked`·`error`·`gone`. 종료 코드 0, 판정할 수 없으면 아무것도 내지 않고 1 | `herdr agent get`. 변화 표지 `state_change_seq`, 화면 ID `pane_id`. 조회 실패는 `gone` | `hc get --json`. 변화 표지 `status_ms`, 화면 ID `address`. 없는 이름과 끝난 터미널은 `gone`, 시간 초과와 읽지 못한 응답은 판정 불가 | 없음 |
| `screen` | `<화면 ID> <줄 수>` | 보이는 화면의 마지막 줄들(색 없는 글자). 실패하면 0 이 아닌 종료 코드 | `herdr pane read --source visible --lines` | `hc read --lines 0` 의 마지막 줄들 | 없음 |
| `paint` | `<화면 ID> <줄 수>` | 보이는 화면의 마지막 줄들(색이 든 글자 — ESC 순서 포함). 입력 상자의 흐린 추천 입력어와 쓰던 글을 가를 때 씀. 실패하면 0 이 아닌 종료 코드 | `herdr pane read --source visible --lines --format ansi`(상한 `RD_LAUNCH_TIMEOUT`, 기본 5초) | `hc attach --observe` 의 마지막 줄들(최대 3초). 출력이 비면 실패 | 없음 |
| `send` | `<대상> <글>` | 입력창에 글을 넣고 보냄. 종료 코드 0 보냄 / 1 실패 / 9 대상이 승인·질문 창이라 보내지 않음 | `herdr agent prompt` (0 또는 1) | `hc send` (`--force`·`--if` 없음, 상한 90초) | 없음 |
| `wait` | `<대상> <초>` | 작업 중이 끝날 때까지 기다림. 끝나면 종료 코드 0, 상한 도달·실패는 0 이 아닌 값 | `herdr agent wait --until idle --until done --until blocked` | `hc wait --timeout` 응답의 `ended` 로 판정 | 없음 |
| `tidy_target` | `<slug>` | 발행을 마친 작업이 탭 정리 대상이면 종료 코드 0. 색인만 보고 세션은 조회하지 않음(발행 큐가 큐 락을 쥐기 직전에 부름) | 색인에 `launch-tab` 이 있음 | hc 로 띄운 작업 모두 | 없음 |
| `tidy_state` | `<slug>` | stdout 한 줄 `none`(대상 아님)·`busy`(아직 입력 대기가 아님, 다음 주기에 다시)·`ready`(정리를 불러도 됨) | 탭의 에이전트가 모두 입력 대기면 `ready`. 입력 대기로 보여도 그 pane 화면에 선택·승인 창(하단 `Esc to cancel` 안내)이 떠 있으면 `busy` | 상태가 `idle`·`done`·`gone` 이면 `ready`, 그 밖과 판정 불가는 `busy` | 없음 |

- hc 의 `send`·`wait` 는 `HC_TERMINAL_ID` 를 지우고 `hc` 를 부릅니다. herdr app 터미널 안에서 보내면 `hc` 가 글을 `<hc from="…">` 태그로 감싸 `/compact` 같은 명령이 먹지 않고, 기다림은 그 세션에 온 글로 끝나기 때문입니다.
- `send` 는 대상의 상태를 미리 보지 않습니다. 승인·질문 창에 글을 넣지 않는 규칙은 부르는 쪽이 지킵니다. 호출 세션(AI)이 부르는 `fr_do/stream.sh send` 는 보내기 전에 `status` 를 보고 `blocked` 면 보내지 않습니다. herdr app 은 `hc` 가 스스로도 거절합니다(종료 코드 9).
- 동작이 없는 백엔드의 줄기는 감시가 건너뜁니다. Orca 줄기의 상태 감시는 아직 없습니다.

### 부르는 쪽

| 스크립트 | 쓰는 동작 |
|---|---|
| `fr_do/watch.sh` (줄기 감시) | `status`, `screen` |
| `fr_do/close.sh` (줄기 마감) | `status`, `wait` — 탭은 `rd task list --close-tab-only` 의 `tab_close` 가 닫음 |
| `fr_do/relaunch.sh` (재기동) | `status`, `wait`, `tab_close`, `probe` — 설계 탭을 닫고 promote 를 다시 불러 같은 worktree 에 구현 세션을 띄움 |
| `fr_do/self_compact.sh` (호출 세션 자기 압축) | `self_id`, `status`, `paint`, `send` — 입력줄은 탭 닫기와 같은 색 판독(`_session_launch_input_state`)으로 봐서 흐린 추천 입력어만 있으면 빈 입력줄 |
| `fr_do/stream.sh` (호출 세션이 줄기를 읽고 말 걸기) | `status`, `screen`, `send` |
| `lifecycle/publish_queue.sh` (발행 뒤 탭 정리) | `tidy_target`, `tidy_state` — 이 스크립트는 `send` 를 부르지 않음 |
| `watchd/watchd.py` (감시 데몬 알림) | python 이라 동작 함수를 부르지 않고 통로마다 명령을 직접 부름: `herdr-prompt`(`herdr agent get`·`prompt`), `hc-prompt`(`hc get`·`hc send`) |

## 백엔드를 더하는 순서

1. `lifecycle/session_backends/<값>.sh` 를 만들고 `sb_<값>_<동작>` 함수를 정의합니다. 인자와 결과는 위 표를 따릅니다. 지원하지 않는 동작은 정의하지 않습니다. 임시 파일을 만드는 함수는 몸통을 하위 셸 `( … )` 로 쓰고, 첫 줄에서 `_sl_tmp_guard` 를 부르고, 파일은 `_sl_tmp <변수>` 로 만듭니다. 그러면 응답을 기다리다 Ctrl-C·TERM 으로 끊겨도 파일이 남지 않습니다. 기다릴 때는 `sleep` 대신 `_sl_nap <초>` 를 쓰고(bash 3.2 는 `sleep` 이 막 끝난 순간의 Ctrl-C 를 버립니다), 명령을 직접 `&` 로 띄우면 바로 `_SL_BG=$!` 로 적어 끊길 때 함께 끝나게 합니다. 부른 셸에 변수를 남겨야 하는 함수는 `sb_herdr_handoff_deliver` 처럼 값을 stdout 으로 받아 옮깁니다.
2. `lifecycle/session_launch.sh` 에서 세 곳을 고칩니다: `session_backend_has` 의 허용 값, 파일 끝의 source 목록, `session_launch_backend` 의 판정 순서.
3. `session_ended_judge` 가 백엔드 값을 받아들이는지 확인합니다. herdr 의 에이전트 목록에 나타나지 않는 백엔드는 `hc`·`orca` 와 같은 갈래에 둡니다.
4. 감시 데몬 알림을 받으려면 `watchd/watchd.py` 에 통로(생존 확인과 전달)를 더하고, `watchd/session_env.sh` 와 `rd watch register` 가 그 세션 ID 를 넘기게 합니다.
5. 이 문서의 표와 `docs/flows/PROMOTE.md` 「세션 기동」 의 백엔드 표에 열을 더합니다.
6. 테스트는 그 백엔드의 가짜 명령을 PATH 앞에 두고 기존 사례 옆에 더합니다. 실제 세션을 띄우지 않습니다.

## `hc` 실측 (herdr-core `hc` 0.1.21, macOS)

| 확인한 것 | 결과 | 날짜 |
|---|---|---|
| `hc get <이름> --json` | `state`(`live`·`finished`), `status.state`(`idle`·`working`·`done`·`blocked`·`error`, 상태를 보고하지 않는 프로그램은 `status: null`), `status_ms`, `turn`, `address`, `cwd`(기동 폴더), `labels`. 없는 이름은 종료 코드 3 과 stderr 의 `{"error":{"kind":"not_found"}}` | 2026-12-15 |
| `hc read <t> --lines 0` | 보이는 화면을 색 없는 글자로 줌. 색·굵기 정보를 주는 옵션이 없음 | 2026-12-15 |
| `hc send <t> "<글>"` | 글을 붙여 넣고 Enter. 대상이 `blocked` 면 거절(종료 코드 9). 사람이 치던 초안이 있으면 마지막 키 입력 뒤 최대 60초 기다림. `--if` 는 `idle`·`working` 만 받음 | 2026-12-15 |
| `hc send --json -- <t> "<글>"` | `--` 뒤에 대상과 글을 두면 `-` 로 시작하는 글도 그대로 들어감(`cat` 터미널에서 확인) | 2026-12-15 |
| `hc send` 로 보낸 `/compact` | 대기 중인 Claude Code 터미널에 보내면 응답 `{"started":true,"status":"done","turn":1}`. 상태가 `working` 을 거쳐 `done` 으로 돌아오고 `turn` 이 1→2. 화면 기록에 `❯ /compact` 와 `Compacted` 줄이 남고 상태줄의 컨텍스트가 12%→0%. 슬래시 명령으로 처리됨 | 2026-12-15 |
| `hc wait <t> --timeout <초> --json` | 상한에 닿으면 종료 코드 0 과 `{"ended":false,"reason":"timeout"}`. 프로그램이 끝나면 `{"ended":true,"reason":"exit"}`. 에이전트가 작업을 멈추면 `{"ended":true,"reason":"status","status":"idle"}`. 종료 코드로는 가를 수 없어 `ended` 로 판정함 | 2026-12-15 |
| 새로 띄운 Claude Code 터미널 | 첫 메시지를 처리하기 전에 `idle` 을 한 번 보고함(`turn` 0). `hc wait` 가 이때 `ended:true` 로 돌아옴 | 2026-12-15 |
| `hc kill <t>`, `hc rm <t>` | 프로그램을 끝내고(`state: finished`, `reason: killed`), 끝난 터미널을 목록에서 지움 | 2026-12-15 |
| 터미널 herdr 세션에서 `hc` 부르기 | `HC_TERMINAL_ID` 없이도 `hc ls`·`get`·`read`·`send`·`wait`·`kill`·`rm` 이 동작 | 2026-12-15 |
| 터미널을 끝낸 뒤 앱 창의 탭 | 터미널이 끝나면 앱이 그 터미널의 탭을 없앰. 그래서 `tab_close` 는 앱 창의 탭을 따로 닫지 않음 | 2026-11-03 |
| herdr app 터미널 안에서 `hc send` | `HC_TERMINAL_ID` 가 있으면 `hc` 가 글을 `<hc from="…">…</hc>` 로 감싸 `/compact` 같은 슬래시 명령이 먹지 않음. 지우고 보내면 그대로 들어감 | 2026-12-15 |
| `hc send` 를 초안 대기 중에 끊음 | 그 글은 나중에도 들어가지 않음. 상한으로 끊어도 두 번 전달되지 않음 | 2026-12-15 |
| `hc attach --observe <주소>` | 입력·크기 변경 없이 색이 든 화면을 줄 단위로 냄. 첫 그림 뒤에도 계속 이어지므로 출력이 멎으면 끊음(탭 닫기와 자기 압축의 입력창 판독이 씀, 최대 3초) | 2026-12-15 |
| `HC_TERMINAL_ID` 의 값 | 그 터미널의 주소(`t6` 꼴)와 같음. 자기 압축은 이 값을 `hc attach --observe` 의 대상으로 씀 | 2026-12-16 |

## 알려진 한계

- 리뷰 판정 과정을 옆 창에 보이는 기능과 목표 루프의 루프 탭 기동은 터미널 herdr 에서만 동작합니다.
- Orca 는 기동·인계·생존 조회만 지원합니다. 줄기 감시, 자기 압축, 탭 정리는 지원하지 않습니다.
