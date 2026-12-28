#!/usr/bin/env bash
# 이 스위트가 **FAIL 한 줄 없이 rc 1 로 조용히 죽는** 사건이 관측됐는데(1/5 회), 사후에
# 지점을 특정할 방법이 없어 원인 확정이 불가능했습니다. 아래 두 trap 은 다음 재발을
# "판정 불능" 이 아니라 "즉시 인지 + 가능하면 지점 확정" 으로 바꿉니다.
# 기대값을 맞추려고 이 trap 들을 약화시키지 마십시오 — 약화시키는 순간 같은 사건이
# 다시 익명이 됩니다.
#
# **`-E` 는 의도적으로 켜지 않습니다** (실측 근거). `-E` 를 켜면 trap 이 함수·서브셸·명령
# 치환까지 물려받는데, bash 는 errexit 의 "판정 문맥 유예" 를 그 안쪽으로 물려주지
# 않습니다. 그래서 `x="$(cmd)" || true` · `( f ) && rc=0 || rc=1` 처럼 **이미 처리된
# 실패**에서 trap 이 전부 울립니다 (실측: 무관한 지점 9곳 + `stderr 무출력` 단언 1건 파괴).
# 그 실패들은 판정 문맥 안이라 애초에 스위트를 죽이지 못하므로 진단 대상이 아닙니다.
#
# **ERR trap 하나로는 부족합니다** (전수 매트릭스 실측 — task-8b-review §4). 조용한 죽음은
# 세 형태이고 `-E` 없는 ERR trap 은 그중 하나만 잡습니다.
#   - 최상위 단순 명령       → ERR **잡음** (줄번호까지)
#   - 최상위에서 부른 함수 안 → ERR **놓침**
#   - 최상위 서브셸 `( … )` 안 → ERR **놓침**
# 이 스위트는 `ast_reset_marks` 같은 자기 헬퍼 함수와 `( … )` 를 전반에서 쓰므로 놓치는
# 범위가 예외가 아닙니다. 그래서 **EXIT 센티넬**을 함께 겁니다 — 결과줄을 찍고 `DONE=1`
# 을 세우기 전에 셸이 끝나면 무조건 FAIL 을 냅니다. 세 형태를 모두 덮고, 판정 문맥은
# bash 가 부모의 EXIT trap 을 `( … )`·명령 치환 안에서 실행하지 않으므로 오탐이 없습니다.
# 둘의 조합이 "항상 알려 주고, 가능하면 지점까지 짚는" 형태입니다.
set -euo pipefail
trap 'ec=$?; echo "  FAIL: 스위트가 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
# **EXIT trap 은 하나뿐입니다 — 두 번째를 걸면 첫 번째가 조용히 사라집니다.** 그래서
# 임시 디렉터리 정리도 이 핸들러가 함께 합니다 (실측: 센티넬만 따로 걸었더니 아래
# `TMPDIR_TEST` 정리 trap 이 그것을 덮어써 세 형태 모두 검출되지 않았습니다).
# 서브셸 `( … )` 안의 `trap … EXIT` 는 그 서브셸에만 걸리므로 여기와 충돌하지 않습니다.
# 최상위에 EXIT trap 을 새로 걸지 마십시오 — 정리 대상은 `_ast_cleanup` 에 append 하고,
# 그 규칙이 지켜졌는지는 스위트 끝의 `trap -p EXIT` 단언이 실행 시점에 확인합니다.
#
# `local _ec=$?` 를 **첫 줄**에서 붙잡습니다. `[[ … ]] || echo "…$?"` 로 쓰면 `$?` 가
# `[[ ]]` 의 rc(=1)로 전개돼 실제 중단 rc(127·2 …)를 감춥니다 — 메시지가 사실과 다른
# 말을 하게 되고, 이 스위트가 반복해서 고쳐 온 결함이 바로 그것입니다.
DONE=0
_ast_cleanup=()
_blk_pids=()
_suite_on_exit() {
  local _ec=$? _d
  # 결과줄 전에 끝나면(중단) 아직 도는 병렬 블록을 멈춘다 — 이 스위트가 띄운 PID 만.
  # 먼저 끝난 블록의 PID 는 다른 시험이 새로 받았을 수 있어, 적어 둔 목록이 아니라 셸의 작업표에서 아직 도는 것만 고른다.
  if [[ "$DONE" != 1 ]]; then for _d in $(jobs -pr); do kill "$_d" 2>/dev/null || true; done; fi
  for _d in ${_ast_cleanup[@]+"${_ast_cleanup[@]}"}; do [[ -z "$_d" ]] || rm -rf "$_d"; done
  [[ "$DONE" == 1 ]] || echo "  FAIL: 스위트가 결과줄 없이 rc=${_ec} 로 중단됐습니다 (조용한 중단 — 마지막 PASS 줄 다음을 보십시오)" >&2
}
trap _suite_on_exit EXIT
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/slug.sh"

# **실제 herdr 호출 차단 (파일 전체 적용).** 이 스위트는 promote.sh 를 자식 프로세스로
# 여러 번 실행하고, 재설계된 promote.sh 는 session_launch 를 호출한다. 이 세션 자체가
# herdr pane 안에서 돌면 HERDR_ENV=1 이 하위 프로세스로 그대로 상속되어, 임시
# fixture 에서 promote 를 실행하는 것만으로 **실제 herdr pane split/agent start** 가
# 발생한다(2026-09-15 실측 — 사용자 화면에 pane 이 실제로 생김). 지시만으로는 간접
# 호출 경로를 막지 못하므로 환경으로 원천 차단한다 — 아래 두 변수 각각이 다른
# 방어선이다(하나만으로 만족하지 않는다):
#   - HERDR_ENV= : session_launch 의 herdr 환경 판정 자체를 끈다.
#   - RD_CHILD_SESSION=1 : 이미 자식 세션이라는 깊이-1 제한 경로로 보내 기동을 거부한다.
# 파일 상단에서 한 번 export 해 이 파일의 모든 케이스(FIX1~FIX15, Task 4 worktree
# 병렬 착수 블록 포함)에 적용되게 한다. 서브셸은 export 된 환경변수를 그대로 물려받으므로
# 각 케이스에서 다시 설정할 필요가 없다.
# herdr app(HC_TERMINAL_ID)도 같은 이유로 비운다.
export HERDR_ENV=
export HC_TERMINAL_ID=
export ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE=
export RD_CHILD_SESSION=1
# 감시 데몬: 이 파일을 직접 불러도 임시 저장소를 실제 사용자 데몬에 등록하지 않게 끈다(self_test.sh 를 거치면 이미 꺼져 있다).
export RD_WATCHD_DISABLE=1
# 부모 세션 상속(모델·effort)이 실제 transcript 를 읽지 않게 파일 전역에서 비운다.
export CLAUDE_CODE_SESSION_ID=

# 점유 판정이 시험 셸과 점유 대역만 대조하게 하는 대역 ps 를 PATH 앞에 둔다(_test_fake_ps.sh).
# 대역 디렉터리는 fixture 저장소 밖에 둔다(기본 체크아웃 미커밋 판정에 섞이지 않게).
source "$SCRIPT_DIR/_test_fake_ps.sh"
PS_STUB_DIR="$(mktemp -d)" || { echo "$(basename "$0"): 대역 ps 디렉터리 생성 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_ast_cleanup+=("$PS_STUB_DIR")
rd_test_write_own_ps "$PS_STUB_DIR" || exit 1
export PATH="$PS_STUB_DIR:$PATH"

PASS=0; FAIL=0
assert_eq() {
  local got="$1" want="$2" desc="$3"
  if [[ "$got" == "$want" ]]; then PASS=$((PASS+1)); echo "  PASS: $desc";
  else FAIL=$((FAIL+1)); echo "  FAIL: $desc — got=[$got] want=[$want]" >&2; fi
}
# 지연 정리가 「점유 판정불가」 로 보류됐을 때 그 보류가 환경 탓인지 제품과 별개로 확인한다.
# 대역 ps 가 낸 프로세스(시험 셸과 점유 대역)의 CWD 를 lsof 로 모두 읽을 수 있으면 0(판정 가능한 환경)이다.
# 0 이면 제품의 판정불가는 회귀이므로 env-skip 으로 세지 않고 FAIL 한다.
occ_env_judgeable() {
  local u ps_live cwd_seen
  u="$(id -u)"
  ps_live="$(ps -U "$u" -o pid=,uid=,stat= 2>/dev/null | awk -v me="$u" '$1 ~ /^[0-9]+$/ && $2 == me && $3 !~ /^Z/ {print $1}')"
  [[ -n "$ps_live" ]] || return 1
  command -v lsof >/dev/null 2>&1 || return 1
  # `n/proc/<pid>/cwd (readlink: Permission denied)` 처럼 괄호 오류 설명이 붙은 n 줄은 읽은 것으로 치지 않는다.
  cwd_seen="$(lsof -a -u "$u" -d cwd -Fpn 2>/dev/null | awk '/^p/ {c = substr($0, 2)} /^n\// && !/\(.*\)$/ && c != "" {print c}')"
  [[ -n "$cwd_seen" ]] || return 1
  printf '%s\n' "$ps_live" | CWD_SEEN="$cwd_seen" awk '
    BEGIN { n = split(ENVIRON["CWD_SEEN"], a, "\n"); for (i = 1; i <= n; i++) seen[a[i]] = 1 }
    !($1 in seen) { print $1 }' | while IFS= read -r pid; do
      kill -0 "$pid" 2>/dev/null || continue   # 그사이 끝난 프로세스는 세지 않는다
      exit 1
    done
}

assert_err() {
  local input="$1" desc="$2"
  if normalize_slug "$input" >/dev/null 2>&1; then
    FAIL=$((FAIL+1)); echo "  FAIL: $desc — expected error but got success" >&2
  else PASS=$((PASS+1)); echo "  PASS: $desc"; fi
}

# ---- 병렬 블록 실행기 ----
# 이 스위트의 시간은 대부분 promote.sh·promote_rollback.sh·archive.sh 를 실제로 부르는 데 든다(한 번에 프로세스
# 수백 개). 서로 다른 임시 저장소만 쓰는 절을 「블록」 으로 묶어 백그라운드 서브셸에서 동시에 돌리고, 끝에서
# 블록 순서대로 출력(stdout → stderr)과 PASS·FAIL 수를 합친다.
#   - 블록은 `( … ) &` 서브셸이다. 블록 안에서 만든 변수·함수는 다른 블록과 부모에 보이지 않는다. 여러 블록이
#     쓰는 헬퍼·변수는 블록 밖(부모)에 둔다 — 부모는 블록을 띄우고 바로 다음 줄로 가므로, 블록은 「그 자리까지
#     부모가 실행한 것」 만 물려받는다. 블록끼리 같은 저장소·같은 파일을 쓰지 않는다.
#   - 블록 첫 줄은 `_blk_enter <이름>` 과 ERR trap(함수 안에서 걸면 함수가 끝날 때 풀리므로 블록 본문에 직접
#     건다), 끝 줄은 `_blk_leave` 다. `_blk_leave` 에 닿지 못한 블록(조용한 중단)은 결과 파일이 없어
#     `_blk_join` 이 FAIL 로 센다 — 최상위 센티넬과 같은 보증을 블록마다 둔다.
#   - 블록 안의 임시 디렉터리는 종전대로 `_ast_cleanup` 에 append 한다. 블록의 EXIT trap 이 블록 끝에서 지운다.
#   - `RD_LC_TEST_BLOCKS="<이름> …"` 이면 그 블록만 돈다(개발 중 좁혀 돌리기 — 이름은 `_blk_want` 호출부).
#     `RD_LC_TEST_SERIAL=1` 이면 블록을 하나씩 차례로 돈다. 출력 순서와 판정은 어느 쪽이든 같다.
#   - 한 번에 도는 블록 수에는 상한이 있다. 기본은 코어 수의 두 배이고 `RD_LC_TEST_JOBS=<n>` 으로 바꾼다(0 이면 상한 없음).
#     코어가 적은 기계에서 블록 서른 개 가까이가 한꺼번에 떠 시간을 재는 단언이 흔들리는 것을 막는다.
#   - 블록 안에서 한 번 더 가를 수 있다(`_blk_want` 없이 같은 모양). 안쪽 블록은 그 자리의 셸 상태를 물려받고,
#     바깥 블록이 `_blk_leave` 전에 `_blk_join` 으로 합친다.
#   - 블록의 stdin 은 /dev/null 이다(백그라운드). stderr 의 `env-skip: ` 줄은 합칠 때 그대로 stderr 로 나간다.
_BLK_DIR="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_BLK_DIR" && -d "$_BLK_DIR" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_ast_cleanup+=("$_BLK_DIR")
_blk_names=()
_blk_want() {  # <이름> — 이 블록을 돌릴지
  [[ -z "${RD_LC_TEST_BLOCKS:-}" ]] && return 0
  case " ${RD_LC_TEST_BLOCKS} " in *" $1 "*) return 0 ;; esac
  return 1
}
# 블록 이름은 아래 `if _blk_want <이름>; then` 줄에서 읽는다. DONE=1 은 의도한 종료를 「조용한 중단」 으로 알리지 않게 한다.
source "$SCRIPT_DIR/../fixtures/case_filter.sh"
rd_check_case_names RD_LC_TEST_BLOCKS "$(sed -nE 's/^if _blk_want ([a-z0-9-]+); then$/\1/p' "$SCRIPT_DIR/test_lifecycle.sh")" || { DONE=1; exit 2; }
_blk_on_exit() {
  local _ec=$? _d
  for _d in ${_ast_cleanup[@]+"${_ast_cleanup[@]}"}; do [[ -z "$_d" ]] || rm -rf "$_d"; done
  if [[ "$_BLK_DONE" != 1 ]]; then
    echo "  FAIL: 블록 ${_BLK_NAME} 이 결과 없이 rc=${_ec} 로 중단됐습니다 (조용한 중단 — 이 블록의 마지막 PASS 줄 다음을 보십시오)" >&2
    printf '%s %s\n' "$PASS" "$((FAIL + 1))" > "$_BLK_DIR/$_BLK_NAME.cnt"
  fi
}
_blk_enter() {  # <이름> — 블록 서브셸의 첫 줄. 수와 정리 목록을 블록 것으로 새로 시작한다(부모 것은 부모가 지운다).
  _BLK_NAME="$1"; _BLK_DONE=0; _BLK_T0=$SECONDS; PASS=0; FAIL=0
  _ast_cleanup=(); _blk_pids=(); _blk_names=()
  trap _blk_on_exit EXIT
}
_blk_leave() {
  echo "  (블록 ${_BLK_NAME}: PASS=$PASS FAIL=$FAIL, $((SECONDS - _BLK_T0))초)"
  printf '%s %s\n' "$PASS" "$FAIL" > "$_BLK_DIR/$_BLK_NAME.cnt"; _BLK_DONE=1
}
_BLK_JOBS="${RD_LC_TEST_JOBS:-}"
if [[ ! "$_BLK_JOBS" =~ ^[0-9]+$ ]]; then
  _BLK_JOBS="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"; [[ "$_BLK_JOBS" =~ ^[0-9]+$ ]] || _BLK_JOBS=4
  _BLK_JOBS=$((_BLK_JOBS * 2))
fi
_blk_running() {  # 이 셸이 띄운 블록 가운데 아직 도는 수
  local p n=0
  for p in ${_blk_pids[@]+"${_blk_pids[@]}"}; do if kill -0 "$p" 2>/dev/null; then n=$((n+1)); fi; done
  echo "$n"
}
_blk_started() {  # <이름> — 방금 띄운 블록($!)을 등록한다. 도는 블록이 상한에 닿았으면 자리가 날 때까지 다음 블록을 띄우지 않는다.
  _blk_names+=("$1"); _blk_pids+=("$!")
  if [[ -n "${RD_LC_TEST_SERIAL:-}" ]]; then wait "$!" || true; return 0; fi
  while [[ "$_BLK_JOBS" -gt 0 && "$(_blk_running)" -ge "$_BLK_JOBS" ]]; do sleep 0.2; done
}
_blk_join() {  # 블록을 띄운 순서대로 기다려 출력과 수를 합친다
  local i n p f
  for ((i = 0; i < ${#_blk_names[@]}; i++)); do
    n="${_blk_names[$i]}"
    wait "${_blk_pids[$i]}" 2>/dev/null || true
    cat "$_BLK_DIR/$n.out"
    cat "$_BLK_DIR/$n.err" >&2
    p=""; f=""
    if [[ -f "$_BLK_DIR/$n.cnt" ]] && read -r p f < "$_BLK_DIR/$n.cnt" && [[ "$p" =~ ^[0-9]+$ && "$f" =~ ^[0-9]+$ ]]; then
      PASS=$((PASS + p)); FAIL=$((FAIL + f))
    else
      FAIL=$((FAIL+1)); echo "  FAIL: 블록 ${n} 의 결과 파일이 없습니다 (블록이 강제로 끝남 — 위 블록 출력의 마지막 PASS 줄 다음을 보십시오)" >&2
    fi
  done
  _blk_pids=()
}

# 아래 두 가지는 여러 블록이 함께 쓴다(블록을 띄우기 전에 부모가 만든다).
source "$SCRIPT_DIR/_lifecycle_common.sh"
TMPDIR_TEST="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMPDIR_TEST" && -d "$TMPDIR_TEST" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_ast_cleanup+=("$TMPDIR_TEST")   # 최상위 EXIT trap 은 `_suite_on_exit` 하나뿐입니다 (상단 주석)

# 블록 units1 — 헬퍼 단위 검사(archive 단일 출처·기준선·얹힌 커밋·배선·slug·metadata·legacy·loop·리뷰 프롬프트·turn limit).
if _blk_want units1; then
(
_blk_enter units1
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
echo "== archive 단일 출처 helper =="

# 허용 경로 목록 — 개행 구분, 3개
_lmp="$(lifecycle_metadata_paths)"
assert_eq "$(printf '%s\n' "$_lmp" | wc -l | tr -d ' ')" "4" "lifecycle_metadata_paths 4행"
# 순서 고정 계약 — 행 번호에 결속해 정확히 일치를 본다.
# 포함 여부만 보면 순서가 뒤바뀌는 회귀를 놓친다 (Task 3·4 가 이 순서에 의존).
assert_eq "$(printf '%s\n' "$_lmp" | sed -n 1p)" "rd-workflow-workspace/.lifecycle/task-state" "허용 경로 1행 = task-state"
assert_eq "$(printf '%s\n' "$_lmp" | sed -n 2p)" "CURRENT_TASK.md" "허용 경로 2행 = CURRENT_TASK.md"
assert_eq "$(printf '%s\n' "$_lmp" | sed -n 3p)" "rd-workflow-workspace/.lifecycle/active-fr" "허용 경로 3행 = legacy active-fr"

# 소유 키 목록 — 공백 구분 한 줄, 9개
#
# `base-commit`·`review-session` 이 목록에 있어야 합니다 (change spec §5.3). metadata_clear 가
# 두 값을 baseline 으로 되돌리는데 목록에서 빠지면 그 차이를 archive_publish_content_check 가
# "리뷰되지 않은 내용" 으로 판정해 **정상 아카이브가 차단**됩니다.
_lok="$(lifecycle_owned_state_keys)"
assert_eq "$(printf '%s' "$_lok" | wc -w | tr -d ' ')" "9" "lifecycle_owned_state_keys 9개"
for _k in fr-branch worktree-path source-fr short-title status created-at base-commit review-session target-branch; do
  case " $_lok " in
    *" $_k "*) PASS=$((PASS+1)); echo "  PASS: 소유 키 $_k 포함" ;;
    *) FAIL=$((FAIL+1)); echo "  FAIL: 소유 키 $_k 누락" >&2 ;;
  esac
done

# 소유 키 registry 가 writer 의 **실제 동작**과 일치하는가.
#
# grep 으로 이름 존재만 보면 문자열이 있다는 사실만 증명하고 동작을 증명하지 못한다.
# metadata_clear 를 실제로 실행해 어떤 키가 바뀌었는지 관측한다.
_ok_repo="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_ok_repo" && -d "$_ok_repo" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_ok_repo="$(cd "$_ok_repo" && pwd -P)"
_ast_cleanup+=("$_ok_repo")
mkdir -p "$_ok_repo/rd-workflow-workspace/.lifecycle"
_ok_ts="$_ok_repo/rd-workflow-workspace/.lifecycle/task-state"
#
# **초기값은 writer 가 되돌릴 값과 달라야 한다.** `source-fr=-` 로 두면 metadata_clear 가
# 같은 `-` 를 쓰므로 값이 변하지 않고, 아래 역방향 검사가 그 키를 "실제로 안 바뀐 키" 로
# 판정해 **올바른 구현도 FAIL** 한다.
printf 'schema=1\nshort-title=x\nstatus=구현 중\nfr-branch=fr/x\nworktree-path=/p\nsource-fr=rd-workflow-workspace/backlog/items/x.md\ncreated-at=2026-01-01-0000\ntarget-branch=goal/x\nextensions.foo.bar=v\n' > "$_ok_ts"
cp "$_ok_ts" "$_ok_ts.before"
(
  TASK_STATE_PATH="$_ok_ts" project_root="$_ok_repo"
  . "$SCRIPT_DIR/../_state_common.sh"
  . "$SCRIPT_DIR/_lifecycle_common.sh"
  metadata_clear
  # archive.sh Step 4 가 이어서 쓰는 두 키
  state_write_fields "short-title=-" "status=대기 중"
) >/dev/null 2>&1

# 바뀐 키 집합을 관측 (추가·삭제·값 변경 모두)
_changed=""
while IFS= read -r _line; do
  _k="${_line%%=*}"
  case " $_changed " in *" $_k "*) continue ;; esac
  _changed="$_changed $_k"
done < <(diff "$_ok_ts.before" "$_ok_ts" | grep -E '^[<>]' | sed 's/^..//')

_registry=" $(lifecycle_owned_state_keys) "
_extra=""
for _k in $_changed; do
  case "$_registry" in *" $_k "*) ;; *) _extra="$_extra $_k" ;; esac
done
if [[ -z "$_extra" ]]; then
  PASS=$((PASS+1)); echo "  PASS: writer 가 바꾼 키가 모두 registry 안 (관측:$_changed)"
else
  FAIL=$((FAIL+1)); echo "  FAIL: registry 밖 키가 바뀜 —$_extra" >&2
fi
# 역방향 — registry 에만 있고 실제로 안 바뀐 키가 있으면 registry 가 과대
_unused=""
for _k in $(lifecycle_owned_state_keys); do
  case " $_changed " in *" $_k "*) ;; *) _unused="$_unused $_k" ;; esac
done
if [[ -z "$_unused" ]]; then
  PASS=$((PASS+1)); echo "  PASS: registry 의 모든 키가 실제로 바뀜 (과대 아님)"
else
  FAIL=$((FAIL+1)); echo "  FAIL: registry 에만 있고 바뀌지 않은 키 —$_unused" >&2
fi


echo "== archive_baseline_commit =="
_bc_repo="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_bc_repo" && -d "$_bc_repo" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_bc_repo="$(cd "$_bc_repo" && pwd -P)"
_ast_cleanup+=("$_bc_repo")
(
  cd "$_bc_repo"
  git init -q .; git checkout -q -b main
  git config user.email t@t; git config user.name t
  printf 'v1\n' > a.txt; git add .; git commit -qm base
  git checkout -q -b fr/probe
  printf 'v1\n' > f.txt; git add .; git commit -qm feat
  git checkout -q main
  printf 'v2\n' > a.txt; git add .; git commit -qm "main 선행"
  git merge -q --no-ff fr/probe -m "merge: probe"
) >/dev/null 2>&1

_want="$(git -C "$_bc_repo" rev-parse HEAD)"
_got="$(archive_baseline_commit "$_bc_repo" fr/probe "$(git -C "$_bc_repo" rev-parse HEAD)")"
assert_eq "$_got" "$_want" "no-ff merge 를 기준선으로 찾음"

# octopus — fr tip 이 세 번째 부모. **차단해야 한다.**
#
# 기준선은 baseline..head 검사에서 제외되므로, octopus 를 기준선으로 인정하면 그 merge 가
# fr tip 과 함께 들여온 다른 부모의 미리뷰 내용이 검사 밖에 놓인다(실측: 얹힌 커밋 0건,
# side.txt 가 발행 트리에 존재). 놓쳐서 차단하는 쪽이 안전하다.
_oc_repo="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_oc_repo" && -d "$_oc_repo" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_oc_repo="$(cd "$_oc_repo" && pwd -P)"
_ast_cleanup+=("$_oc_repo")
(
  cd "$_oc_repo"
  git init -q .; git checkout -q -b main
  git config user.email t@t; git config user.name t
  printf 'v1\n' > a.txt; git add .; git commit -qm base
  git checkout -q -b side; printf 'MIRIVIEW\n' > side.txt; git add .; git commit -qm side
  git checkout -q main
  git checkout -q -b fr/oct; printf 'v1\n' > f.txt; git add .; git commit -qm fr
  git checkout -q main
  printf 'v2\n' > a.txt; git add .; git commit -qm "main 선행"
  git merge -q --no-ff side fr/oct -m octopus
) >/dev/null 2>&1
_rc=0; archive_baseline_commit "$_oc_repo" fr/oct "$(git -C "$_oc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "octopus 는 기준선으로 인정하지 않고 차단"

# octopus — fr tip 이 **두 번째** 부모. 역시 차단해야 한다.
#
# 위 케이스만으로는 "부모가 정확히 2개" 검사가 하중을 받지 않는다. 거기서는 p2=side 라
# p2 != fr_tip 으로 먼저 걸러지므로, `n -eq 2` 를 `n -ge 2` 로 완화해도 통과한다(실측).
# 이 케이스는 p2 == fr_tip 이면서 부모가 3개이므로 개수 검사만이 막을 수 있다.
_oc2_repo="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_oc2_repo" && -d "$_oc2_repo" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_oc2_repo="$(cd "$_oc2_repo" && pwd -P)"
_ast_cleanup+=("$_oc2_repo")
(
  cd "$_oc2_repo"
  git init -q .; git checkout -q -b main
  git config user.email t@t; git config user.name t
  printf 'v1\n' > a.txt; git add .; git commit -qm base
  git checkout -q -b side2; printf 'MIRIVIEW\n' > side2.txt; git add .; git commit -qm side
  git checkout -q main
  git checkout -q -b fr/oct2; printf 'v1\n' > f.txt; git add .; git commit -qm fr
  git checkout -q main
  printf 'v2\n' > a.txt; git add .; git commit -qm "main 선행"
  git merge -q --no-ff fr/oct2 side2 -m octopus
) >/dev/null 2>&1
# 전제 확인 — fr tip 이 실제로 두 번째 부모인가. 아니면 이 케이스는 의도를 잃는다.
_oc2_head="$(git -C "$_oc2_repo" rev-parse HEAD)"
_oc2_p2="$(git -C "$_oc2_repo" rev-parse "${_oc2_head}^2")"
assert_eq "$_oc2_p2" "$(git -C "$_oc2_repo" rev-parse fr/oct2)" "octopus 전제: fr tip 이 두 번째 부모"
_rc=0; archive_baseline_commit "$_oc2_repo" fr/oct2 "$_oc2_head" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "부모 3개 octopus 는 p2 가 fr tip 이어도 차단"

# fast-forward — merge 커밋 없음, fr tip 이 first-parent 체인에 존재
_ff_repo="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_ff_repo" && -d "$_ff_repo" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_ff_repo="$(cd "$_ff_repo" && pwd -P)"
_ast_cleanup+=("$_ff_repo")
(
  cd "$_ff_repo"
  git init -q .; git checkout -q -b main
  git config user.email t@t; git config user.name t
  printf 'v1\n' > a.txt; git add .; git commit -qm base
  git checkout -q -b fr/ff; printf 'v1\n' > f.txt; git add .; git commit -qm fr
  git checkout -q main; git merge -q --ff-only fr/ff
  printf 'v2\n' > b.txt; git add .; git commit -qm "이후 커밋"
) >/dev/null 2>&1
_got="$(archive_baseline_commit "$_ff_repo" fr/ff "$(git -C "$_ff_repo" rev-parse HEAD)")"
assert_eq "$_got" "$(git -C "$_ff_repo" rev-parse fr/ff)" "fast-forward 는 fr tip 이 기준선"

# fr tip 이 조상이 아님 → 차단(rc 1)
_no_repo="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_no_repo" && -d "$_no_repo" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_no_repo="$(cd "$_no_repo" && pwd -P)"
_ast_cleanup+=("$_no_repo")
(
  cd "$_no_repo"
  git init -q .; git checkout -q -b main
  git config user.email t@t; git config user.name t
  printf 'v1\n' > a.txt; git add .; git commit -qm base
  git checkout -q -b fr/none; printf 'v1\n' > f.txt; git add .; git commit -qm fr
  git checkout -q main; printf 'v2\n' > b.txt; git add .; git commit -qm other
) >/dev/null 2>&1
_rc=0; archive_baseline_commit "$_no_repo" fr/none "$(git -C "$_no_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "merge 없고 체인에도 없으면 rc 1 차단"

# 없는 ref → git 오류(rc 2)
_rc=0; archive_baseline_commit "$_bc_repo" fr/does-not-exist "$(git -C "$_bc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "2" "없는 fr ref 는 rc 2 git 오류"

echo "== archive_extra_commits_check =="
_ec_repo="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_ec_repo" && -d "$_ec_repo" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_ec_repo="$(cd "$_ec_repo" && pwd -P)"
_ast_cleanup+=("$_ec_repo")
(
  cd "$_ec_repo"
  git init -q .; git checkout -q -b main
  git config user.email t@t; git config user.name t
  mkdir -p rd-workflow-workspace/.lifecycle
  printf 'v1\n' > a.txt; git add .; git commit -qm base
) >/dev/null 2>&1
_ec_base="$(git -C "$_ec_repo" rev-parse HEAD)"

# 얹힌 커밋 없음 → 통과
_rc=0; archive_extra_commits_check "$_ec_repo" "$_ec_base" "$_ec_base" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "0" "얹힌 커밋 0건은 통과"

# 허용 경로만 바꾼 커밋 → 통과
( cd "$_ec_repo" && printf 'x\n' > CURRENT_TASK.md && git add CURRENT_TASK.md \
  && git commit -qm "metadata only" ) >/dev/null 2>&1
_rc=0; archive_extra_commits_check "$_ec_repo" "$_ec_base" "$(git -C "$_ec_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "0" "허용 경로만 바꾼 커밋은 통과"

# 제품 코드 커밋 → 차단
( cd "$_ec_repo" && printf 'v2\n' > a.txt && git add a.txt && git commit -qm "제품 코드" ) >/dev/null 2>&1
_rc=0; archive_extra_commits_check "$_ec_repo" "$_ec_base" "$(git -C "$_ec_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "허용 경로 밖 커밋은 차단"

# 허용 경로와 밖 경로를 **한 커밋에 섞음** → 차단
#
# 위 케이스들은 경로가 모두 허용이거나 모두 밖이라, "하나라도 허용이면 통과" 로
# 완화해도 전부 통과한다. 섞인 커밋만이 "모든 경로가 허용이어야 한다" 를 검증한다.
#
# **별도 fixture 를 쓴다.** _ec_repo 는 앞 케이스의 제품 코드 커밋이 이미 범위에 있어
# 혼합 커밋이 없어도 차단되므로, 그 repo 에서는 이 케이스가 의도를 잃는다.
_mx_repo="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_mx_repo" && -d "$_mx_repo" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_mx_repo="$(cd "$_mx_repo" && pwd -P)"
_ast_cleanup+=("$_mx_repo")
(
  cd "$_mx_repo"
  git init -q .; git checkout -q -b main
  git config user.email t@t; git config user.name t
  printf 'v1\n' > a.txt; git add .; git commit -qm base
) >/dev/null 2>&1
_mx_base="$(git -C "$_mx_repo" rev-parse HEAD)"
( cd "$_mx_repo" \
    && printf 'x\n' > CURRENT_TASK.md \
    && printf 'v2\n' > a.txt \
    && git add CURRENT_TASK.md a.txt \
    && git commit -qm "허용+밖 혼합" ) >/dev/null 2>&1
# 전제 확인 — 이 커밋이 실제로 두 경로를 함께 담았는가
assert_eq "$(git -C "$_mx_repo" diff-tree --no-commit-id -r --name-only HEAD^1 HEAD | LC_ALL=C sort | tr '\n' ' ')" \
          "CURRENT_TASK.md a.txt " "혼합 전제: 한 커밋에 허용·밖 경로가 함께 있다"
_rc=0; archive_extra_commits_check "$_mx_repo" "$_mx_base" "$(git -C "$_mx_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "허용 경로와 밖 경로가 섞인 커밋은 차단"

# 허용 경로에 근접한 이름 → 차단 (정확 일치여야 한다)
#
# `CURRENT_TASK.md.bak` 은 허용 경로를 접두로 갖는다. 부분 문자열 비교로 완화하면
# 통과하므로, 이 케이스가 정확 일치 계약의 하중을 받는다.
_nm_repo="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_nm_repo" && -d "$_nm_repo" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_nm_repo="$(cd "$_nm_repo" && pwd -P)"
_ast_cleanup+=("$_nm_repo")
(
  cd "$_nm_repo"
  git init -q .; git checkout -q -b main
  git config user.email t@t; git config user.name t
  printf 'v1\n' > a.txt; git add .; git commit -qm base
) >/dev/null 2>&1
_nm_base="$(git -C "$_nm_repo" rev-parse HEAD)"
( cd "$_nm_repo" && printf 'x\n' > CURRENT_TASK.md.bak && git add . && git commit -qm "근접 이름" ) >/dev/null 2>&1
_rc=0; archive_extra_commits_check "$_nm_repo" "$_nm_base" "$(git -C "$_nm_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "허용 경로에 근접한 이름은 차단 (정확 일치)"

# 빈 커밋 → 차단
_em_repo="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_em_repo" && -d "$_em_repo" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_em_repo="$(cd "$_em_repo" && pwd -P)"
_ast_cleanup+=("$_em_repo")
(
  cd "$_em_repo"
  git init -q .; git checkout -q -b main
  git config user.email t@t; git config user.name t
  printf 'v1\n' > a.txt; git add .; git commit -qm base
) >/dev/null 2>&1
_em_base="$(git -C "$_em_repo" rev-parse HEAD)"
( cd "$_em_repo" && git commit -q --allow-empty -m "빈 커밋" ) >/dev/null 2>&1
_rc=0; archive_extra_commits_check "$_em_repo" "$_em_base" "$(git -C "$_em_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "빈 커밋은 차단"

# 사람이 다른 브랜치를 merge → 차단 (첫 부모 비교로 경로가 드러남)
_mg_repo="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_mg_repo" && -d "$_mg_repo" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_mg_repo="$(cd "$_mg_repo" && pwd -P)"
_ast_cleanup+=("$_mg_repo")
(
  cd "$_mg_repo"
  git init -q .; git checkout -q -b main
  git config user.email t@t; git config user.name t
  printf 'v1\n' > a.txt; git add .; git commit -qm base
) >/dev/null 2>&1
_mg_base="$(git -C "$_mg_repo" rev-parse HEAD)"
(
  cd "$_mg_repo"
  git checkout -q -b side; printf 'v1\n' > side.txt; git add .; git commit -qm side
  git checkout -q main; git merge -q --no-ff side -m "사람이 merge"
) >/dev/null 2>&1
_rc=0; archive_extra_commits_check "$_mg_repo" "$_mg_base" "$(git -C "$_mg_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "사람이 만든 merge 커밋은 차단 (git show --name-only 로는 통과했던 경로)"

# 공백·따옴표 경로 → 정확 판정 (차단)
_sp_repo="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_sp_repo" && -d "$_sp_repo" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_sp_repo="$(cd "$_sp_repo" && pwd -P)"
_ast_cleanup+=("$_sp_repo")
(
  cd "$_sp_repo"
  git init -q .; git checkout -q -b main
  git config user.email t@t; git config user.name t
  printf 'v1\n' > a.txt; git add .; git commit -qm base
) >/dev/null 2>&1
_sp_base="$(git -C "$_sp_repo" rev-parse HEAD)"
( cd "$_sp_repo" && printf 'v1\n' > "sp ace'q.txt" && git add -A && git commit -qm "특수문자 경로" ) >/dev/null 2>&1
_rc=0; archive_extra_commits_check "$_sp_repo" "$_sp_base" "$(git -C "$_sp_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "공백·따옴표 경로도 정확 판정"

# git 오류 → rc 2
_rc=0; archive_extra_commits_check "$_ec_repo" "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef" "$(git -C "$_ec_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "2" "존재하지 않는 기준선은 rc 2 git 오류"

echo "== archive.sh 검사 배선·순서 불변식 =="
_arch="$SCRIPT_DIR/archive.sh"
_ln() { grep -n "$1" "$_arch" 2>/dev/null | head -1 | cut -d: -f1; }

_l_merge="$(_ln 'MERGE_BASE_COMMIT=')"
_l_l1="$(_ln 'archive_extra_commits_check')"
_l_pub="$(_ln 'PUBLISH_OID=')"
_l_l2="$(_ln 'archive_publish_content_check')"
_l_tag="$(_ln 'git tag "\$TARGET_TAG"')"

for _v in _l_merge _l_l1 _l_pub _l_l2 _l_tag; do
  eval "_val=\$$_v"
  if [[ -n "$_val" ]]; then PASS=$((PASS+1)); echo "  PASS: $_v 지점 발견 ($_val)"
  else FAIL=$((FAIL+1)); echo "  FAIL: $_v 지점을 찾을 수 없음" >&2; fi
done

if [[ -n "$_l_merge" && -n "$_l_l1" && "$_l_merge" -lt "$_l_l1" ]]; then
  PASS=$((PASS+1)); echo "  PASS: L1 이 merge 판정 뒤"
else FAIL=$((FAIL+1)); echo "  FAIL: L1 이 merge 판정 뒤가 아님" >&2; fi

if [[ -n "$_l_pub" && -n "$_l_l2" && "$_l_pub" -lt "$_l_l2" ]]; then
  PASS=$((PASS+1)); echo "  PASS: PUBLISH_OID 캡처가 L2 앞"
else FAIL=$((FAIL+1)); echo "  FAIL: PUBLISH_OID 캡처가 L2 앞이 아님" >&2; fi

if [[ -n "$_l_l2" && -n "$_l_tag" && "$_l_l2" -lt "$_l_tag" ]]; then
  PASS=$((PASS+1)); echo "  PASS: L2 가 tag 생성 앞"
else FAIL=$((FAIL+1)); echo "  FAIL: L2 가 tag 앞이 아님" >&2; fi

# L3 결속 — tag 와 push 가 PUBLISH_OID 를 소비
if grep -q 'git tag "\$TARGET_TAG" "\$PUBLISH_OID"' "$_arch"; then
  PASS=$((PASS+1)); echo "  PASS: tag 가 PUBLISH_OID 를 명시 소비"
else FAIL=$((FAIL+1)); echo "  FAIL: tag 가 여전히 암묵 HEAD 를 가리킴" >&2; fi

# 기본 브랜치 push 는 _archive_push_default 가 맡습니다: 호출부가 PUBLISH_OID 를 넘기고, 함수의 두 push 가 그 인자를 씁니다.
if grep -q '_archive_push_default "\$PUBLISH_OID" ' "$_arch" \
   && [[ "$(grep -c 'push .*origin "\${oid}:refs/heads/\${br}"' "$_arch")" == 2 ]]; then
  PASS=$((PASS+1)); echo "  PASS: 기본 브랜치 push 가 PUBLISH_OID 를 명시 소비"
else FAIL=$((FAIL+1)); echo "  FAIL: push 가 여전히 브랜치 tip 을 해석" >&2; fi

if grep -q 'push .*origin "\${TAG_OID}:refs/tags/' "$_arch"; then
  PASS=$((PASS+1)); echo "  PASS: tag push 가 캡처한 tag object OID 를 명시 소비"
else FAIL=$((FAIL+1)); echo "  FAIL: tag push 가 여전히 로컬 tag ref 이름을 재해석" >&2; fi

if grep -q 'TAG_COMMIT" == "\$PUBLISH_OID' "$_arch"; then
  PASS=$((PASS+1)); echo "  PASS: 캡처한 tag OID 의 peeled commit 을 PUBLISH_OID 와 재확인"
else FAIL=$((FAIL+1)); echo "  FAIL: tag OID 캡처 후 재확인이 없음" >&2; fi

if grep -q 'points-at "\$PUBLISH_OID"' "$_arch"; then
  PASS=$((PASS+1)); echo "  PASS: tag 재사용 판정이 PUBLISH_OID 기준"
else FAIL=$((FAIL+1)); echo "  FAIL: tag 재사용 판정이 HEAD 기준" >&2; fi

# 재결속(no-fr) 이 PUBLISH_OID 확정 뒤·tag 생성 앞에 있어야 의미가 있다 — tag 뒤로 밀리면
# 이미 발행된 뒤에 알리는 꼴이라 차단이 아니다. 소스 위치로 고정한다.
_l_rb="$(_ln 'archive_publish_rebind_check "')"
if [[ -n "$_l_rb" && -n "$_l_pub" && -n "$_l_tag" && "$_l_pub" -lt "$_l_rb" && "$_l_rb" -lt "$_l_tag" ]]; then
  PASS=$((PASS+1)); echo "  PASS: no-fr 재결속이 PUBLISH_OID 확정 뒤·tag 생성 앞"
else FAIL=$((FAIL+1)); echo "  FAIL: no-fr 재결속 위치 이상 — rebind=$_l_rb pub=$_l_pub tag=$_l_tag" >&2; fi

echo "== archive_block_notice 갈래(commit/unknown/content) =="
_abn_has() {  # _abn_has <haystack> <needle> — 0 = 포함
  case "$1" in
    *"$2"*) return 0 ;;
    *) return 1 ;;
  esac
}
_abn_out() { archive_block_notice "fr/abn-test" "/tmp/abn-root" "$1" 2>&1; }

_abn_commit="$(_abn_out commit)"
_abn_unknown="$(_abn_out unknown)"
_abn_content="$(_abn_out content)"

# 공통 요건 — 세 갈래 모두 첫 줄·보존 문구·merge/metadata 잔존 안내·fr ref·상태 확인 명령을 낸다
for _abn_pair_kind in commit unknown content; do
  case "$_abn_pair_kind" in
    commit) _abn_out_val="$_abn_commit" ;;
    unknown) _abn_out_val="$_abn_unknown" ;;
    content) _abn_out_val="$_abn_content" ;;
  esac
  if _abn_has "$_abn_out_val" "tag 와 push 를 실행하지 않았습니다"; then
    PASS=$((PASS+1)); echo "  PASS: $_abn_pair_kind — 발행 안 함 고지"
  else FAIL=$((FAIL+1)); echo "  FAIL: $_abn_pair_kind — 발행 안 함 고지 누락" >&2; fi
  if _abn_has "$_abn_out_val" "그대로 보존"; then
    PASS=$((PASS+1)); echo "  PASS: $_abn_pair_kind — 보존 문구"
  else FAIL=$((FAIL+1)); echo "  FAIL: $_abn_pair_kind — 보존 문구 누락" >&2; fi
  if _abn_has "$_abn_out_val" "merge·metadata 커밋은 이력에 남아 있을 수 있습니다"; then
    PASS=$((PASS+1)); echo "  PASS: $_abn_pair_kind — merge/metadata 잔존 고지"
  else FAIL=$((FAIL+1)); echo "  FAIL: $_abn_pair_kind — merge/metadata 잔존 고지 누락" >&2; fi
  if _abn_has "$_abn_out_val" "fr 브랜치: fr/abn-test"; then
    PASS=$((PASS+1)); echo "  PASS: $_abn_pair_kind — fr ref 명시"
  else FAIL=$((FAIL+1)); echo "  FAIL: $_abn_pair_kind — fr ref 누락" >&2; fi
  if _abn_has "$_abn_out_val" "현재 상태 확인:"; then
    PASS=$((PASS+1)); echo "  PASS: $_abn_pair_kind — 상태 확인 명령"
  else FAIL=$((FAIL+1)); echo "  FAIL: $_abn_pair_kind — 상태 확인 명령 누락" >&2; fi
done

# unknown 전용 — 판정 불능 고지
if _abn_has "$_abn_unknown" "무엇이 얹혔는지 판정할 수 없었습니다"; then
  PASS=$((PASS+1)); echo "  PASS: unknown — 판정 불능 고지"
else FAIL=$((FAIL+1)); echo "  FAIL: unknown — 판정 불능 고지 누락" >&2; fi

# unknown 전용 — "위에 보고된 변경" 자기모순 제거.
# 판정 자체가 불가능한 갈래에는 특정할 수 있는 "보고된 변경" 이 없으므로 보존·복구
# 절차 문구가 그 존재를 전제해서는 안 된다. commit·content 는 특정 대상이 있으므로
# 계속 전제해도 된다 — unknown 에서만 없어야 함을 확인한다.
if ! _abn_has "$_abn_unknown" "위에 보고된 변경"; then
  PASS=$((PASS+1)); echo "  PASS: unknown — '위에 보고된 변경' 자기모순 문구 없음"
else FAIL=$((FAIL+1)); echo "  FAIL: unknown — 존재를 전제하는 문구가 남아 있음" >&2; fi
if _abn_has "$_abn_commit" "위에 보고된 변경"; then
  PASS=$((PASS+1)); echo "  PASS: commit — 특정 변경을 전제하는 문구 유지"
else FAIL=$((FAIL+1)); echo "  FAIL: commit — 변경 특정 문구가 사라짐" >&2; fi

# commit·unknown 전용 — "기본 브랜치를 merge 이전으로 되돌리고" 복구 절차
if _abn_has "$_abn_commit" "기본 브랜치를 merge 이전으로 되돌리고"; then
  PASS=$((PASS+1)); echo "  PASS: commit — 기본 브랜치 되돌리기 절차"
else FAIL=$((FAIL+1)); echo "  FAIL: commit — 기본 브랜치 되돌리기 절차 누락" >&2; fi
if _abn_has "$_abn_unknown" "기본 브랜치를 merge 이전으로 되돌리고"; then
  PASS=$((PASS+1)); echo "  PASS: unknown — 기본 브랜치 되돌리기 절차"
else FAIL=$((FAIL+1)); echo "  FAIL: unknown — 기본 브랜치 되돌리기 절차 누락" >&2; fi

# content 전용 — 기본 브랜치를 되돌리라는 절차가 **없어야** 하고, baseline 복원 + 사전 확인 절차가 있어야 함
if ! _abn_has "$_abn_content" "기본 브랜치를 merge 이전으로 되돌리고"; then
  PASS=$((PASS+1)); echo "  PASS: content — 기본 브랜치 되돌리기 절차 없음 (Task 5 리뷰 조치 2)"
else FAIL=$((FAIL+1)); echo "  FAIL: content — 기본 브랜치 되돌리기 절차가 여전히 나옴" >&2; fi
if _abn_has "$_abn_content" "baseline 상태로 되돌리고"; then
  PASS=$((PASS+1)); echo "  PASS: content — baseline 복원 절차"
else FAIL=$((FAIL+1)); echo "  FAIL: content — baseline 복원 절차 누락" >&2; fi
if _abn_has "$_abn_content" "리뷰가 필요한 변경인지"; then
  PASS=$((PASS+1)); echo "  PASS: content — 되돌리기 전 리뷰 필요성 확인 요구"
else FAIL=$((FAIL+1)); echo "  FAIL: content — 되돌리기 전 리뷰 필요성 확인 요구 누락" >&2; fi

echo "== slug normalization =="
assert_eq "$(normalize_slug 'Foo Bar')" "foo-bar" "공백 + 대문자"
assert_eq "$(normalize_slug 'foo  bar')" "foo-bar" "다중 공백 압축"
assert_eq "$(normalize_slug 'foo_bar')" "foo-bar" "underscore 치환"
assert_eq "$(normalize_slug 'foo.bar')" "foo-bar" "dot 치환"
assert_eq "$(normalize_slug '--foo--')" "foo" "양끝 trim"
assert_eq "$(normalize_slug 'foo--bar')" "foo-bar" "연속 dash 압축"
assert_err "한글" "비-ASCII 거부"
assert_err "foo!bar" "특수문자 거부"
assert_err "" "빈 문자열 거부"
assert_err "   " "공백만 거부"
assert_err "$(printf 'x%.0s' {1..61})" "61자 거부"


# === Task 2: _lifecycle_common.sh fixtures ===
source "$SCRIPT_DIR/_lifecycle_common.sh"

echo "== git state helpers =="
assert_in_set() {
  local got="$1" set="$2" desc="$3"
  if [[ ",$set," == *",$got,"* ]]; then PASS=$((PASS+1)); echo "  PASS: $desc";
  else FAIL=$((FAIL+1)); echo "  FAIL: $desc — got=[$got]" >&2; fi
}

assert_in_set "$(detect_remote_mode)" "remote,local-only" "detect_remote_mode 반환값"
ensure_worktree_clean >/dev/null 2>&1 && rc=0 || rc=$?
assert_in_set "$rc" "0,1" "ensure_worktree_clean exit code"

echo "== metadata I/O =="
# v2 2b: task-state 경로로 격리 (LIFECYCLE_METADATA_PATH 폐지 — TASK_STATE_PATH 사용)
TASK_STATE_PATH="$TMPDIR_TEST/task-state"
if metadata_exists; then FAIL=$((FAIL+1)); echo "  FAIL: empty metadata 인데 exists 반환" >&2; \
  else PASS=$((PASS+1)); echo "  PASS: metadata 부재 (fr-branch=null 또는 파일 없음)"; fi
metadata_write "fr/foo" "foo" "/path"
if metadata_exists; then PASS=$((PASS+1)); echo "  PASS: write 후 exists (fr-branch=fr/foo)"; \
  else FAIL=$((FAIL+1)); echo "  FAIL: metadata write 실패 — fr-branch 값 없음" >&2; fi
assert_eq "$(metadata_read_field fr-branch)" "fr/foo" "metadata_read fr-branch"
assert_eq "$(metadata_read_field short-title)" "foo" "metadata_read short-title"
assert_eq "$(metadata_read_field worktree-path)" "/path" "metadata_read worktree-path"
# created-at 존재 확인 (write 후 생성)
if grep -q "^created-at=" "$TASK_STATE_PATH" 2>/dev/null; then PASS=$((PASS+1)); echo "  PASS: write 후 created-at 존재"; \
  else FAIL=$((FAIL+1)); echo "  FAIL: created-at 누락" >&2; fi
metadata_clear
# clear 후: fr-branch=null, worktree-path=null, created-at 제거
assert_eq "$(metadata_read_field fr-branch)" "null" "metadata_clear 후 fr-branch=null"
assert_eq "$(metadata_read_field worktree-path)" "null" "metadata_clear 후 worktree-path=null"

echo "== archive Step 0 기본 체크아웃 검사 (archive-clean-check-transient-untracked) =="
# 겹침 판정 — 같은 경로, 미추적 파일이 보호 경로의 상위 폴더 자리(a), 보호 경로가 미추적 파일의 상위 경로(c.txt/x),
# 비교할 수 없는 인용 경로는 겹침이다. 같은 폴더의 다른 파일(a/z.txt)·무관한 파일(d.txt)은 겹치지 않는다.
_ov="$(archive_untracked_overlap "$(printf 'a/b.txt\nc.txt\n')" "$(printf 'a/b.txt\na\nc.txt/x\na/z.txt\nd.txt\n"q\\tq"\n')")"
assert_eq "$_ov" "$(printf 'a/b.txt\na\nc.txt/x\n"q\\tq"')" "archive_untracked_overlap: 같은 경로·상위 폴더 충돌·인용 경로만 겹침"
# macOS awk 는 en_US.UTF-8 에서 `한글*` 과 `*` 를 == 로 같다고 한다(없는 로캘이면 bash 가 경고만 내고 C 로 돈다).
assert_eq "$( { export LC_ALL=en_US.UTF-8; } 2>/dev/null; archive_untracked_overlap '한글*' other.txt )" "" "archive_untracked_overlap: 한글이 든 경로를 모두 겹침 표식(*)으로 보지 않음"
# 추적 변경 대기 — 대기 중에 사라지면 통과하고, 상한 뒤에도 남으면 멈춘다. 실제로 기다린다(합쳐 약 5초, 대부분 sleep).
#   사라지는 사례가 없으면 루프가 다시 보지 않는 실수(한 번 보고 바로 멈춤)를 잡지 못한다.
_cw="$TMPDIR_TEST/clean-wait"
mkdir -p "$_cw" && git -C "$_cw" init -q -b main && echo a > "$_cw/f" && git -C "$_cw" add f \
  && git -C "$_cw" -c user.name=t -c user.email=t@t commit -qm init
echo b > "$_cw/f"
# 변경은 「대기 안내가 나온 뒤」(= 함수가 변경을 한 번 본 뒤)에 되돌린다. 고정 sleep 으로 맞추면 부하가 클 때 되돌리기가
# 첫 확인보다 먼저 일어나 기다림을 보지 못한다. 안내를 파일로 받아 백그라운드가 폴링한다(상한 30초 안에 되돌리면 통과).
_cw_out="$TMPDIR_TEST/clean-wait.out"; : > "$_cw_out"
( for ((_cw_i = 0; _cw_i < 300; _cw_i++)); do grep -q '다시 확인합니다' "$_cw_out" 2>/dev/null && break; sleep 0.1; done; echo a > "$_cw/f" ) &
_cw_bg=$!
_rc=0; ( cd "$_cw" && archive_clean_wait "" 30 1 ) > "$_cw_out" 2>&1 || _rc=$?
_out="$(cat "$_cw_out")"
wait "$_cw_bg" || true
assert_eq "$_rc" "0" "archive_clean_wait: 대기 중 사라진 추적 변경은 통과"
assert_eq "$([[ "$_out" == *"다시 확인합니다"* ]] && echo y || echo n)" "y" "archive_clean_wait: 통과 전에 실제로 기다림 (대기 안내)"
echo b > "$_cw/f"
# 간격(120초)이 상한(4초)보다 길어도 상한 시점에 다시 보고 멈춘다 — 간격만큼 자면 120초 뒤에 멈춘다.
#   부하가 커도 흔들리지 않게 두 결과의 차이를 크게 둔다(맞으면 약 4초, 틀리면 120초 — 판정선 60초). 상한을 1초로 두면
#   느린 기계에서 첫 확인 전에 상한이 지나 sleep 갈래를 타지 않는다.
_cw_t0=$SECONDS
_rc=0; _out="$(cd "$_cw" && archive_clean_wait "" 4 120 2>&1)" || _rc=$?
assert_eq "$_rc" "1" "archive_clean_wait: 상한 뒤에도 남은 추적 변경은 멈춤"
assert_eq "$(( SECONDS - _cw_t0 < 60 ))" "1" "archive_clean_wait: 간격이 상한보다 길어도 상한을 넘겨 기다리지 않음"
assert_eq "$(printf '%s\n' "$_out" | tail -n 1 | cut -d' ' -f1-3)" "archive: worktree dirty" "archive_clean_wait: 멈출 때 마지막 줄이 worktree dirty 요약 (발행 큐 실패 사유)"
# 요약은 변경이 있는 체크아웃을 밝히고 주인을 확인하게 한다 — 작업 worktree 에서 부르면 기본 체크아웃으로 재실행돼 호출 위치와 다르고,
#   그 체크아웃의 변경은 다른 세션의 것일 수 있다 (archive-dirty-guard-other-session-guidance).
_cw_last="$(printf '%s\n' "$_out" | tail -n 1)"
assert_eq "$([[ "$_cw_last" == *"기본 체크아웃($(cd "$_cw" && pwd -P))"* && "$_cw_last" == *"다른 세션"* ]] && echo y || echo n)" "y" \
  "archive_clean_wait: 멈춤 요약에 변경이 있는 체크아웃 경로와 주인 확인 안내"

echo "== source-fr metadata (promote-source-fr-sync) =="
SRC_T3="rd-workflow-workspace/backlog/items/2026-01-01-baz.md"
metadata_write "fr/bar" "bar" "/path"
assert_eq "$(metadata_read_field source-fr)" "-" "3인자 metadata_write → source-fr=- 기본 (하위 호환)"
metadata_write "fr/baz" "baz" "/path" "$SRC_T3"
assert_eq "$(metadata_read_field source-fr)" "$SRC_T3" "4인자 metadata_write → source-fr 기록"
metadata_clear
assert_eq "$(metadata_read_field source-fr)" "-" "metadata_clear → source-fr=-"

# (metadata_clear 뒤 상태를 보는 두 단언 — 위 source-fr metadata 절의 마지막 clear 에 이어 확인한다.)
if grep -q "^created-at=" "$TASK_STATE_PATH" 2>/dev/null; then FAIL=$((FAIL+1)); echo "  FAIL: clear 후 created-at 잔존" >&2; \
  else PASS=$((PASS+1)); echo "  PASS: clear 후 created-at 제거"; fi
if metadata_exists; then FAIL=$((FAIL+1)); echo "  FAIL: clear 후에도 metadata_exists true" >&2; \
  else PASS=$((PASS+1)); echo "  PASS: metadata_exists false (fr-branch=null)"; fi

# --- legacy active-fr fallback (수정 2: metadata_read_field legacy fallback) ---
echo "== legacy active-fr fallback =="
LEGACY_AFR_DIR="$TMPDIR_TEST/legacy-root/rd-workflow-workspace/.lifecycle"
mkdir -p "$LEGACY_AFR_DIR"
printf 'fr-branch=fr/legacy-test\nshort-title=legacy-task\nworktree-path=/tmp/legacy\n' > "$LEGACY_AFR_DIR/active-fr"
# task-state 없는 상태 + project_root 격리
(
  set +e
  export project_root="$TMPDIR_TEST/legacy-root"
  export TASK_STATE_PATH="$TMPDIR_TEST/legacy-root/rd-workflow-workspace/.lifecycle/task-state"
  rm -f "$TASK_STATE_PATH"
  source "$SCRIPT_DIR/_lifecycle_common.sh"
  got="$(metadata_read_field fr-branch)"
  if [[ "$got" == "fr/legacy-test" ]]; then
    echo "  PASS: task-state 부재 + active-fr → fr-branch=fr/legacy-test"
    exit 0
  else
    echo "  FAIL: task-state 부재 legacy fallback — got=[$got] want=[fr/legacy-test]" >&2
    exit 1
  fi
) && PASS=$((PASS+1)) || FAIL=$((FAIL+1))

# task-state 존재 시 legacy active-fr 무시 확인
(
  set +e
  export project_root="$TMPDIR_TEST/legacy-root"
  export TASK_STATE_PATH="$TMPDIR_TEST/legacy-root/rd-workflow-workspace/.lifecycle/task-state2"
  mkdir -p "$(dirname "$TASK_STATE_PATH")"
  printf 'schema=1\nfr-branch=fr/real-state\nshort-title=real\nstatus=구현 중\nworktree-path=null\nsource-fr=-\n' > "$TASK_STATE_PATH"
  # active-fr도 존재 (무시 대상)
  printf 'fr-branch=fr/legacy-test\nshort-title=legacy-task\n' > "$LEGACY_AFR_DIR/active-fr"
  source "$SCRIPT_DIR/_lifecycle_common.sh"
  got="$(metadata_read_field fr-branch)"
  if [[ "$got" == "fr/real-state" ]]; then
    echo "  PASS: task-state 존재 시 active-fr 무시 → fr-branch=fr/real-state"
    exit 0
  else
    echo "  FAIL: task-state 존재 시 legacy 값이 노출됨 — got=[$got] want=[fr/real-state]" >&2
    exit 1
  fi
) && PASS=$((PASS+1)) || FAIL=$((FAIL+1))

# metadata_clear — legacy active-fr 삭제 확인 (수정 3)
(
  set +e
  export project_root="$TMPDIR_TEST/legacy-root"
  export TASK_STATE_PATH="$TMPDIR_TEST/legacy-root/rd-workflow-workspace/.lifecycle/task-state3"
  mkdir -p "$(dirname "$TASK_STATE_PATH")"
  printf 'schema=1\nfr-branch=fr/to-clear\nshort-title=clr\nstatus=구현 중\nworktree-path=null\nsource-fr=-\n' > "$TASK_STATE_PATH"
  printf 'fr-branch=fr/to-clear\nshort-title=clr\n' > "$LEGACY_AFR_DIR/active-fr"
  source "$SCRIPT_DIR/_lifecycle_common.sh"
  metadata_clear
  if [[ ! -f "$LEGACY_AFR_DIR/active-fr" ]]; then
    echo "  PASS: metadata_clear → legacy active-fr 삭제됨"
    exit 0
  else
    echo "  FAIL: metadata_clear 후 active-fr 잔존" >&2
    exit 1
  fi
) && PASS=$((PASS+1)) || FAIL=$((FAIL+1))

# metadata_exists — legacy fallback 회귀 테스트
# metadata_exists가 metadata_read_field 경유로 legacy fallback을 공유하는지 검증
echo "== metadata_exists legacy fallback =="
# Case 1: task-state 부재 + active-fr(fr-branch=fr/x) → metadata_exists return 0 (참)
(
  set +e
  export project_root="$TMPDIR_TEST/exists-legacy-root"
  export TASK_STATE_PATH="$TMPDIR_TEST/exists-legacy-root/rd-workflow-workspace/.lifecycle/task-state"
  local_afr="$TMPDIR_TEST/exists-legacy-root/rd-workflow-workspace/.lifecycle"
  mkdir -p "$local_afr"
  rm -f "$TASK_STATE_PATH"
  printf 'fr-branch=fr/x\nshort-title=legacy-x\n' > "$local_afr/active-fr"
  source "$SCRIPT_DIR/_lifecycle_common.sh"
  if metadata_exists; then
    echo "  PASS: task-state 부재 + active-fr(fr/x) → metadata_exists true"
    exit 0
  else
    echo "  FAIL: task-state 부재 + active-fr(fr/x) → metadata_exists false (legacy fallback 미적용)" >&2
    exit 1
  fi
) && PASS=$((PASS+1)) || FAIL=$((FAIL+1))

# Case 2: task-state 존재(fr-branch=null) + active-fr 잔존(fr-branch=fr/x) → metadata_exists return 1 (task-state 우선)
(
  set +e
  export project_root="$TMPDIR_TEST/exists-ts-root"
  export TASK_STATE_PATH="$TMPDIR_TEST/exists-ts-root/rd-workflow-workspace/.lifecycle/task-state"
  local_afr="$TMPDIR_TEST/exists-ts-root/rd-workflow-workspace/.lifecycle"
  mkdir -p "$local_afr"
  printf 'schema=1\nfr-branch=null\nshort-title=cleared\nstatus=대기 중\nworktree-path=null\nsource-fr=-\n' > "$TASK_STATE_PATH"
  printf 'fr-branch=fr/x\nshort-title=legacy-x\n' > "$local_afr/active-fr"
  source "$SCRIPT_DIR/_lifecycle_common.sh"
  if metadata_exists; then
    echo "  FAIL: task-state(fr-branch=null) + active-fr → metadata_exists true (legacy 값이 우선됨)" >&2
    exit 1
  else
    echo "  PASS: task-state(fr-branch=null) + active-fr → metadata_exists false (task-state 우선)"
    exit 0
  fi
) && PASS=$((PASS+1)) || FAIL=$((FAIL+1))

# Case 3: task-state 부재 + active-fr 부재 → metadata_exists return 1
(
  set +e
  export project_root="$TMPDIR_TEST/exists-empty-root"
  export TASK_STATE_PATH="$TMPDIR_TEST/exists-empty-root/rd-workflow-workspace/.lifecycle/task-state"
  mkdir -p "$(dirname "$TASK_STATE_PATH")"
  rm -f "$TASK_STATE_PATH" "$TMPDIR_TEST/exists-empty-root/rd-workflow-workspace/.lifecycle/active-fr"
  source "$SCRIPT_DIR/_lifecycle_common.sh"
  if metadata_exists; then
    echo "  FAIL: task-state 부재 + active-fr 부재 → metadata_exists true" >&2
    exit 1
  else
    echo "  PASS: task-state 부재 + active-fr 부재 → metadata_exists false"
    exit 0
  fi
) && PASS=$((PASS+1)) || FAIL=$((FAIL+1))


echo "== loop-state primitives =="
LOOP_STATE_PATH="$TMPDIR_TEST/loop-state"
rm -f "$LOOP_STATE_PATH"
assert_eq "$(loop_state_get 'verify-fail::test')" "0" "미존재 키 → 0"
loop_state_record "verify-fail::test" incr
loop_state_record "verify-fail::test" incr
assert_eq "$(loop_state_get 'verify-fail::test')" "2" "incr 2회 → 2"
loop_state_record "verify-fail::test" reset
assert_eq "$(loop_state_get 'verify-fail::test')" "0" "reset → 0"
loop_state_record "reedit::a/b.sh" incr
loop_state_record "rollback::foo" incr
loop_state_record "verify-fail::lint" incr
loop_state_clear_attempt
assert_eq "$(loop_state_get 'reedit::a/b.sh')" "0" "clear_attempt → reedit 제거"
assert_eq "$(loop_state_get 'verify-fail::lint')" "0" "clear_attempt → verify-fail 제거"
assert_eq "$(loop_state_get 'rollback::foo')" "1" "clear_attempt → rollback 보존"
loop_state_clear_all
if [[ -f "$LOOP_STATE_PATH" ]]; then FAIL=$((FAIL+1)); echo "  FAIL: clear_all 후 파일 잔존" >&2; \
  else PASS=$((PASS+1)); echo "  PASS: clear_all"; fi
rc=0; loop_state_record "bad=key" incr 2>/dev/null || rc=$?
assert_eq "$rc" "1" "잘못된 키(=) 거부"
rc=0; loop_state_record "$(printf 'a\nb')" incr 2>/dev/null || rc=$?
assert_eq "$rc" "1" "잘못된 키(개행) 거부"

echo "== loop-guard check =="
LOOP_GUARD_CONFIG="$TMPDIR_TEST/loop-guard.json"
export LOOP_GUARD_CONFIG
rm -f "$LOOP_STATE_PATH" "$LOOP_GUARD_CONFIG"
SLUG_T="demo"
# config 미존재 → 기본 임계 3
assert_eq "$(loop_guard_threshold verify_fail)" "3" "config 미존재 → 기본 3"
# verify-fail 임계 도달 → halt (slug-scoped key)
loop_state_record "verify-fail::${SLUG_T}::test" incr
loop_state_record "verify-fail::${SLUG_T}::test" incr
loop_state_record "verify-fail::${SLUG_T}::test" incr
rc=0; out="$(loop_guard_check "$SLUG_T")" || rc=$?
assert_eq "$rc" "1" "verify-fail 3회 → halt(return 1)"
case "$out" in *"검증 연속 실패"*) PASS=$((PASS+1)); echo "  PASS: verify-fail 사유 출력";; *) FAIL=$((FAIL+1)); echo "  FAIL: 사유 누락 — [$out]" >&2;; esac
# FR scoping: 다른 slug 로 조회 → 현재 FR 키 무시 → halt 안 함
rc=0; loop_guard_check "other" >/dev/null || rc=$?
assert_eq "$rc" "0" "다른 slug → FR scoping (halt 안 함)"
# rollback 임계 도달 → halt
rm -f "$LOOP_STATE_PATH"
loop_state_record "rollback::${SLUG_T}" incr; loop_state_record "rollback::${SLUG_T}" incr; loop_state_record "rollback::${SLUG_T}" incr
rc=0; loop_guard_check "$SLUG_T" >/dev/null || rc=$?
assert_eq "$rc" "1" "rollback 3회 → halt"
# reedit 단독 → halt 안 함
rm -f "$LOOP_STATE_PATH"
loop_state_record "reedit::${SLUG_T}::a.sh" incr; loop_state_record "reedit::${SLUG_T}::a.sh" incr; loop_state_record "reedit::${SLUG_T}::a.sh" incr
rc=0; loop_guard_check "$SLUG_T" >/dev/null || rc=$?
assert_eq "$rc" "0" "reedit 단독 3회 → halt 안 함"
# reedit + verify-fail 결합(ceil(3/2)=2) → halt
loop_state_record "verify-fail::${SLUG_T}::lint" incr; loop_state_record "verify-fail::${SLUG_T}::lint" incr
rc=0; loop_guard_check "$SLUG_T" >/dev/null || rc=$?
assert_eq "$rc" "1" "reedit 3 + verify-fail 2 → halt"
# enabled=false → 항상 0 (jq 있을 때만 의미; 없으면 skip+PASS)
if command -v jq >/dev/null 2>&1; then
  printf '{"enabled":false,"thresholds":{"verify_fail":1}}' > "$LOOP_GUARD_CONFIG"
  rm -f "$LOOP_STATE_PATH"; loop_state_record "verify-fail::${SLUG_T}::test" incr
  rc=0; loop_guard_check "$SLUG_T" >/dev/null || rc=$?
  assert_eq "$rc" "0" "enabled=false → halt 안 함"
  rm -f "$LOOP_GUARD_CONFIG"
else
  PASS=$((PASS+1)); echo "  PASS: jq 미설치 → enabled=false skip (fallback 기본값 동작)"
fi
unset LOOP_GUARD_CONFIG

echo "== rollback persistence =="
rm -f "$LOOP_STATE_PATH"
# 시뮬레이션: rollback 시 rollback:: 증가 후 clear_attempt (slug-scoped within-attempt 키)
loop_state_record "verify-fail::mytask::test" incr
loop_state_record "reedit::mytask::x.sh" incr
loop_state_record "rollback::mytask" incr
loop_state_clear_attempt
assert_eq "$(loop_state_get 'verify-fail::mytask::test')" "0" "clear_attempt → verify-fail 제거"
assert_eq "$(loop_state_get 'rollback::mytask')" "1" "rollback 1회 기록 + attempt clear 후 보존"
loop_state_record "rollback::mytask" incr
loop_state_clear_attempt
assert_eq "$(loop_state_get 'rollback::mytask')" "2" "2회 rollback 누적 (cross-attempt 지속)"
loop_state_clear_all
assert_eq "$(loop_state_get 'rollback::mytask')" "0" "clear_all → rollback 제거"


echo "== build_ac_enforcement_notice =="
( # 서브셸 — review_common.sh의 set -e / PROJECT_ROOT 격리
  set +e
  source "$SCRIPT_DIR/../review_common.sh"
  acn_tmp="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
  [[ -n "$acn_tmp" && -d "$acn_tmp" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
  trap "rm -rf '$acn_tmp'" EXIT

  mk_req() { # $1=AC 본문, $2=bypass 본문 → REQUEST.md 생성, 경로 echo
    local f="$acn_tmp/REQUEST_$RANDOM.md"
    printf '# Change Request\n\n## Acceptance Criteria\n%s\n\n## AC Bypass Reason\n%s\n\n## Source FR\n-\n' "$1" "$2" > "$f"
    printf '%s' "$f"
  }

  # 1) AC 채워짐 → 무주입 (빈 문자열)
  out="$(build_ac_enforcement_notice "$(mk_req '- 통과 조건 X' '-')")"
  [[ -z "$out" ]] || { echo "  FAIL: AC 채워짐인데 notice 발생 — [$out]" >&2; exit 9; }
  echo "  PASS: AC 채워짐 → 무주입"

  # 2) AC 비어있음(-) + bypass 없음 → 주입
  out="$(build_ac_enforcement_notice "$(mk_req '-' '-')")"
  printf '%s' "$out" | grep -q "완료 기준이 정의되지 않" || { echo "  FAIL: 누락 주입 메시지 없음" >&2; exit 9; }
  echo "  PASS: AC 비어있음 + 면제 없음 → 주입"

  # 3) AC 비어있음 + bypass=small-task → 면제 인정 (주입 메시지 미포함)
  out="$(build_ac_enforcement_notice "$(mk_req '-' 'small-task')")"
  printf '%s' "$out" | grep -q "면제 사유: small-task" || { echo "  FAIL: 면제 주석 없음" >&2; exit 9; }
  if printf '%s' "$out" | grep -q "완료 기준이 정의되지 않"; then echo "  FAIL: 면제인데 주입 메시지 포함" >&2; exit 9; fi
  echo "  PASS: bypass=small-task → 면제 인정"

  # 4) AC 비어있음 + bypass=오타 → 주입 + 경고
  out="$(build_ac_enforcement_notice "$(mk_req '-' 'typo')")"
  printf '%s' "$out" | grep -q "완료 기준이 정의되지 않" || { echo "  FAIL: 허용 외 값인데 주입 안 됨" >&2; exit 9; }
  printf '%s' "$out" | grep -q "인식할 수 없는 AC_BYPASS_REASON 값: typo" || { echo "  FAIL: 경고 누락" >&2; exit 9; }
  echo "  PASS: bypass=허용 외 값 → 주입 + 경고"

  # 5) AC가 HTML comment + '-' 만 → 비어있음 판정 → 주입
  out="$(build_ac_enforcement_notice "$(mk_req '<!-- 완료 기준을 적으세요 -->
-' '-')")"
  printf '%s' "$out" | grep -q "완료 기준이 정의되지 않" || { echo "  FAIL: comment+- 인데 채워짐으로 오판" >&2; exit 9; }
  echo "  PASS: AC=comment+'-' → 비어있음 → 주입"

  # 6) AC가 '-' 여러 줄(복수 placeholder) → 비어있음 → 주입
  out="$(build_ac_enforcement_notice "$(mk_req '-
-' '-')")"
  printf '%s' "$out" | grep -q "완료 기준이 정의되지 않" || { echo "  FAIL: 복수 '-' 인데 채워짐으로 오판" >&2; exit 9; }
  echo "  PASS: AC='-' 여러 줄 → 비어있음 → 주입"

  # 7) REQUEST.md 부재 → 빈 출력 + 성공 종료
  out="$(build_ac_enforcement_notice "$acn_tmp/NO_SUCH_REQUEST.md")" || { echo "  FAIL: 부재 경로에서 비정상 종료" >&2; exit 9; }
  [[ -z "$out" ]] || { echo "  FAIL: REQUEST 부재인데 notice 발생 — [$out]" >&2; exit 9; }
  echo "  PASS: REQUEST.md 부재 → 빈 출력 + 성공"

  # 8) AC가 multi-line HTML comment 블록 + '-' 만 → 비어있음 판정 → 주입
  out="$(build_ac_enforcement_notice "$(mk_req '<!--
완료 기준을 여기에 적으세요
placeholder 줄
-->
-' '-')")"
  printf '%s' "$out" | grep -q "완료 기준이 정의되지 않" || { echo "  FAIL: multi-line comment 블록 내부를 의미있는 줄로 오판" >&2; exit 9; }
  echo "  PASS: AC=multi-line comment 블록+'-' → 비어있음 → 주입"

  echo "  (build_ac_enforcement_notice OK)"
) || { FAIL=$((FAIL+1)); echo "FAIL: build_ac_enforcement_notice 단위 테스트" >&2; }
PASS=$((PASS+1))

echo "== build_review_prompt: AC enforcement 주입 =="
( set +e
  source "$SCRIPT_DIR/../review_common.sh"
  bp_tmp="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
  [[ -n "$bp_tmp" && -d "$bp_tmp" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
  trap "rm -rf '$bp_tmp'" EXIT
  export PROJECT_ROOT="$bp_tmp"
  # AC 비어있는 REQUEST.md
  printf '# Change Request\n\n## Acceptance Criteria\n-\n\n## AC Bypass Reason\n-\n' > "$bp_tmp/REQUEST.md"
  # 첫 reviewer 턴 세션 (turns/ 에 reviewer 파일 없음)
  mkdir -p "$bp_tmp/sess/turns"; printf '# Turn 001 — Author\n' > "$bp_tmp/sess/turns/001_author.md"

  out_f="$bp_tmp/p2.txt"
  build_review_prompt "$out_f" sess sess/SESSION.md c u sess/turns/001_author.md sess/turns/002_reviewer.md diff-review target goal 20 002
  grep -q "완료 기준이 정의되지 않" "$out_f" || { echo "  FAIL: diff-review 첫 턴 주입 누락" >&2; exit 9; }
  echo "  PASS: diff-review 첫 reviewer 턴 주입"

  # 둘째 reviewer 턴: turns/ 에 reviewer 파일 존재 → 미주입
  printf '# Turn 002 — Reviewer\n' > "$bp_tmp/sess/turns/002_reviewer.md"
  out_f="$bp_tmp/p3.txt"
  build_review_prompt "$out_f" sess sess/SESSION.md c u sess/turns/002_reviewer.md sess/turns/004_reviewer.md diff-review target goal 20 004
  if grep -q "완료 기준이 정의되지 않" "$out_f"; then echo "  FAIL: 둘째 reviewer 턴인데 주입됨" >&2; exit 9; fi
  echo "  PASS: 둘째 reviewer 턴 → 미주입"

  # legacy *_codex.md 턴도 reviewer 턴으로 취급 → 둘째 턴 미주입
  rm -f "$bp_tmp/sess/turns/002_reviewer.md"
  printf '# Turn 002 — Reviewer (codex)\n' > "$bp_tmp/sess/turns/002_codex.md"
  out_f="$bp_tmp/p_legacy.txt"
  build_review_prompt "$out_f" sess sess/SESSION.md c u sess/turns/002_codex.md sess/turns/004_reviewer.md diff-review target goal 20 004
  if grep -q "완료 기준이 정의되지 않" "$out_f"; then echo "  FAIL: legacy codex 턴 있는데 재주입됨" >&2; exit 9; fi
  echo "  PASS: legacy *_codex.md 턴 → reviewer 인식 → 미주입"
  rm -f "$bp_tmp/sess/turns/002_codex.md"

  # spec-plan-review: 대상 아님 → 미주입 (첫 턴이어도)
  rm -f "$bp_tmp/sess/turns/002_reviewer.md"
  out_f="$bp_tmp/p4.txt"
  build_review_prompt "$out_f" sess sess/SESSION.md c u sess/turns/001_author.md sess/turns/002_reviewer.md spec-plan-review target goal 20 002
  if grep -q "완료 기준이 정의되지 않" "$out_f"; then echo "  FAIL: spec-plan-review에 주입됨" >&2; exit 9; fi
  echo "  PASS: spec-plan-review → 미주입"
) || { FAIL=$((FAIL+1)); echo "FAIL: build_review_prompt AC 주입 테스트" >&2; }
PASS=$((PASS+1))


echo "== parse_turn_limit_line / read_session_turn_limit (turn-limit-parser-anchored) =="
tl_tmp="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$tl_tmp" && -d "$tl_tmp" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }

# (a) 정본 형식 추출 — 백틱 포함 리터럴
got="$( source "$SCRIPT_DIR/../review_common.sh"; parse_turn_limit_line '50 total turns in `turns/*.md`' 2>/dev/null )"
assert_eq "$got" "50" "parse: 정본 형식 → 50"

# (b) Stop Rule류 다른 줄 비추출 (exit 1 기대)
if ( source "$SCRIPT_DIR/../review_common.sh"; parse_turn_limit_line '총 턴 수가 20에 도달하면 더 이상 다음 턴을 만들지 않고' ) >/dev/null 2>&1; then
  FAIL=$((FAIL+1)); echo "  FAIL: 비정본 줄에서 추출됨" >&2
else
  PASS=$((PASS+1)); echo "  PASS: 비정본 줄 비추출"
fi

# (b2) 앵커 위반(뒤에 추가 텍스트) 비추출
if ( source "$SCRIPT_DIR/../review_common.sh"; parse_turn_limit_line '50 total turns in `turns/*.md` (note)' ) >/dev/null 2>&1; then
  FAIL=$((FAIL+1)); echo "  FAIL: 추가 텍스트 줄에서 추출됨" >&2
else
  PASS=$((PASS+1)); echo "  PASS: 앵커 위반 줄 비추출"
fi

# (f) read_session_turn_limit 정본 회귀
printf '## Turn Limit\n50 total turns in `turns/*.md`\n\n## Stop Rule\n- x\n' > "$tl_tmp/SESSION.md"
got="$( source "$SCRIPT_DIR/../review_common.sh"; REVIEW_TURN_LIMIT='' read_session_turn_limit "$tl_tmp/SESSION.md" 2>/dev/null )"
assert_eq "$got" "50" "read: 정본 → 50 (회귀)"

# (c) malformed-present → default 20 + stderr 경고
printf '## Turn Limit\nfifty turns\n\n## Stop Rule\n- x\n' > "$tl_tmp/SESSION.md"
got="$( source "$SCRIPT_DIR/../review_common.sh"; REVIEW_TURN_LIMIT='' read_session_turn_limit "$tl_tmp/SESSION.md" 2>/dev/null )"
assert_eq "$got" "20" "read: malformed-present → default 20"
warn="$( source "$SCRIPT_DIR/../review_common.sh"; REVIEW_TURN_LIMIT='' read_session_turn_limit "$tl_tmp/SESSION.md" 2>&1 >/dev/null )"
if printf '%s' "$warn" | grep -q "형식 미인식"; then
  PASS=$((PASS+1)); echo "  PASS: malformed-present stderr 경고"
else
  FAIL=$((FAIL+1)); echo "  FAIL: malformed-present 경고 누락" >&2
fi

# (d) section 부재 → fallback, 경고 없음
printf '## Stop Rule\n- x\n' > "$tl_tmp/SESSION.md"
got="$( source "$SCRIPT_DIR/../review_common.sh"; REVIEW_TURN_LIMIT='' read_session_turn_limit "$tl_tmp/SESSION.md" 2>/dev/null )"
assert_eq "$got" "20" "read: section 부재 → default 20"
warn="$( source "$SCRIPT_DIR/../review_common.sh"; REVIEW_TURN_LIMIT='' read_session_turn_limit "$tl_tmp/SESSION.md" 2>&1 >/dev/null )"
if [ -z "$warn" ]; then
  PASS=$((PASS+1)); echo "  PASS: section 부재 시 경고 없음"
else
  FAIL=$((FAIL+1)); echo "  FAIL: section 부재인데 경고 출력" >&2
fi

# (e) env fallback
printf '## Stop Rule\n- x\n' > "$tl_tmp/SESSION.md"
got="$( source "$SCRIPT_DIR/../review_common.sh"; REVIEW_TURN_LIMIT='33' read_session_turn_limit "$tl_tmp/SESSION.md" 2>/dev/null )"
assert_eq "$got" "33" "read: section 없음 + env 33 → 33"
rm -rf "$tl_tmp"
_blk_leave
) >"$_BLK_DIR/units1.out" 2>"$_BLK_DIR/units1.err" &
_blk_started units1
fi

# 블록 units1b — archive_publish_content_check (한 fixture 를 잇는 반례 묶음. 함수 덮어쓰기·복원은 이 블록 안에서만 일어난다).
if _blk_want units1b; then
(
_blk_enter units1b
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
echo "== archive_publish_content_check =="
_pc_repo="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_pc_repo" && -d "$_pc_repo" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_pc_repo="$(cd "$_pc_repo" && pwd -P)"
_ast_cleanup+=("$_pc_repo")
_pc_ts="rd-workflow-workspace/.lifecycle/task-state"
(
  cd "$_pc_repo"
  git init -q .; git checkout -q -b main
  git config user.email t@t; git config user.name t
  mkdir -p rd-workflow-workspace/.lifecycle
  printf 'schema=1\nshort-title=x\nstatus=구현 중\nfr-branch=fr/x\nworktree-path=null\nsource-fr=-\ncreated-at=2026-01-01-0000\nextensions.foo.bar=리뷰된 값\n' > "rd-workflow-workspace/.lifecycle/task-state"
  printf 'placeholder\n' > CURRENT_TASK.md
  git add -A; git commit -qm "기준선"
) >/dev/null 2>&1
_pc_base="$(git -C "$_pc_repo" rev-parse HEAD)"

# 정상 — CURRENT_TASK.md 가 baseline, task-state 는 소유 키만 전이
(
  cd "$_pc_repo"
  emit_current_task_baseline > CURRENT_TASK.md
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nextensions.foo.bar=리뷰된 값\n' > "rd-workflow-workspace/.lifecycle/task-state"
  git add -A; git commit -qm "정상 metadata 정리"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "0" "소유 키만 전이한 정상 상태는 통과"

# 반례 a — task-state 에 임의 키 추가 + extensions 변조
(
  cd "$_pc_repo"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nextensions.foo.bar=변조된 값\nevil.key=주입\n' > "rd-workflow-workspace/.lifecycle/task-state"
  git add -A; git commit -qm "metadata-only 주입"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "소유 키 밖 task-state 변화는 차단"

# 반례 b — schema 변조
(
  cd "$_pc_repo"
  printf 'schema=2\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nextensions.foo.bar=리뷰된 값\n' > "rd-workflow-workspace/.lifecycle/task-state"
  git add -A; git commit -qm "schema 변조"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "schema 변조는 차단"

# 반례 c — CURRENT_TASK.md 가 baseline 이 아님 (Step 4 skip 상황)
(
  cd "$_pc_repo"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nextensions.foo.bar=리뷰된 값\n' > "rd-workflow-workspace/.lifecycle/task-state"
  printf '# Current Task\n\n## Status\n구현 중\n' > CURRENT_TASK.md
  git add -A; git commit -qm "미러가 baseline 아님"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "CURRENT_TASK.md 가 baseline 이 아니면 차단"

# 반례 d — legacy active-fr 잔존
(
  cd "$_pc_repo"
  emit_current_task_baseline > CURRENT_TASK.md
  printf 'fr/x\n' > "rd-workflow-workspace/.lifecycle/active-fr"
  git add -A; git commit -qm "legacy active-fr 잔존"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "legacy active-fr 잔존은 차단"

# 반례 e — CURRENT_TASK.md 끝에 빈 줄만 추가 (byte-exact 여야 잡힌다)
(
  cd "$_pc_repo"
  rm -f "rd-workflow-workspace/.lifecycle/active-fr"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nextensions.foo.bar=리뷰된 값\n' > "rd-workflow-workspace/.lifecycle/task-state"
  { emit_current_task_baseline; printf '\n'; } > CURRENT_TASK.md
  git add -A && git commit -q -m "끝에 빈 줄 추가"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "CURRENT_TASK.md 끝의 빈 줄 추가도 차단 (byte-exact)"

# 반례 f — 허용 경로 목록에 검사 규칙 없는 항목이 있으면 fail-closed
(
  cd "$_pc_repo"
  emit_current_task_baseline > CURRENT_TASK.md
  git add -A && git commit -q -m "정상 복구"
) >/dev/null 2>&1

# 복원 검증 — 복원이 불완전하면 이후 반례가 자기 주입이 아니라 남은 오염 때문에
# 차단되어 전부 엉뚱한 이유로 통과한다. 여기서 통과(rc 0)를 확인해야 그 다음 반례의
# 차단이 그 반례의 주입 때문임이 보장된다.
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "0" "복원 직후에는 통과 — 이후 반례의 차단이 자기 주입 때문임을 보증"
_saved_paths="$(declare -f lifecycle_metadata_paths)"
lifecycle_metadata_paths() { printf '%s\n' 'CURRENT_TASK.md' 'rd-workflow-workspace/.lifecycle/task-state' 'unknown/new-path'; }
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "검사 규칙 없는 허용 경로는 fail-closed 차단"
eval "$_saved_paths"

# 반례 f2 — lifecycle_metadata_paths 가 빈 출력 (Important I1)
# 명령 치환이 이 함수의 rc 를 소거하므로 "목록 생성 실패" 와 "검사할 경로가 원래
# 없음" 을 구분할 수 없다. 한 건도 처리하지 못했으면 fail-closed 로 차단해야 한다 —
# 그러지 않으면 목록이 통째로 비거나 실패해도 L2 가 공허하게 rc 0 을 낸다.
_saved_paths="$(declare -f lifecycle_metadata_paths)"
lifecycle_metadata_paths() { :; }
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "허용 경로 목록이 빈 출력이면 차단 (처리 0건은 fail-closed)"
eval "$_saved_paths"

# 반례 f3 — lifecycle_metadata_paths 자체가 실패(nonzero, 빈 출력 동반)
#
# **rc 는 2(판정 불능) 다.** 검사 목록을 만들 수 없는 것은 파일 내용 판정이 아니므로,
# rc 1 로 고정하면 호출부가 content 차단으로 해석해 "baseline 상태로 되돌리십시오" 라는
# 잘못된 절차를 낸다. L1 도 같은 실패를 rc 2 로 내므로 두 층이 일치한다
# (기존에 rc 1 을 고정하고 있던 자리다).
_saved_paths="$(declare -f lifecycle_metadata_paths)"
lifecycle_metadata_paths() { return 7; }
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "2" "허용 경로 목록 생성이 실패하면 판정 불능(rc 2) — content 차단으로 오분류하지 않는다"
eval "$_saved_paths"

# 반례 f4 — lifecycle_metadata_paths 가 **한 줄을 출력한 뒤** nonzero
# 반례 f3 는 "nonzero + 빈 출력" 만 다루므로 `n_paths == 0` 가드가 우연히 막아 준다.
# 부분 출력은 그 가드를 통과해 축소된 목록으로 검사가 끝나고 rc 0 이 나온다 — 변조된
# task-state 나 남은 active-fr 이 조용히 검사에서 빠진다. helper 의 rc 를 별도로 봐야
# 막힌다.
_saved_paths="$(declare -f lifecycle_metadata_paths)"
lifecycle_metadata_paths() { printf '%s\n' 'CURRENT_TASK.md'; return 7; }
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "2" "허용 경로 목록이 부분 출력 후 실패하면 판정 불능(rc 2) (n_paths 가드로는 못 막는 갈래)"
eval "$_saved_paths"

# 같은 소거가 L1 소비처에도 없어야 한다 — 판정 불능이므로 rc 2 (호출부의 unknown 안내)
_saved_paths="$(declare -f lifecycle_metadata_paths)"
lifecycle_metadata_paths() { printf '%s\n' 'CURRENT_TASK.md'; return 7; }
_rc=0; archive_extra_commits_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "2" "L1 도 허용 경로 목록 실패를 판정 불능(rc 2)으로 낸다"
eval "$_saved_paths"

# 반례 g — task-state 가 발행 후보에 **없다** (정상적인 발견 실패 → rc 1 차단, rc 2 아님)
(
  cd "$_pc_repo"
  git rm -q --cached "rd-workflow-workspace/.lifecycle/task-state"
  rm -f "rd-workflow-workspace/.lifecycle/task-state"
  git commit -qm "task-state 삭제"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "task-state 부재는 rc 1 차단 — 실행 오류(rc 2)와 구분된다"
(
  cd "$_pc_repo"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nextensions.foo.bar=리뷰된 값\n' > "rd-workflow-workspace/.lifecycle/task-state"
  emit_current_task_baseline > CURRENT_TASK.md
  git add -A && git commit -qm "task-state 복구"
) >/dev/null 2>&1

# 복원 검증 — 복원이 불완전하면 이후 반례가 자기 주입이 아니라 남은 오염 때문에
# 차단되어 전부 엉뚱한 이유로 통과한다. 여기서 통과(rc 0)를 확인해야 그 다음 반례의
# 차단이 그 반례의 주입 때문임이 보장된다.
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "0" "복원 직후에는 통과 — 이후 반례의 차단이 자기 주입 때문임을 보증"

# 반례 h — **git 명령을 실제로 실패시킨다**
# 파이프로 filter 를 잇던 구현에서는 이 실패가 filter 의 정상 종료로 소거되어
# 빈 파일끼리 cmp 하며 통과했다. rc 2 여야 한다.
git() {
  case "$*" in
    *"cat-file blob"*) return 128 ;;
  esac
  command git "$@"
}
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(command git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
unset -f git
assert_eq "$_rc" "2" "cat-file blob 실행 실패는 통과로 소거되지 않고 rc 2"

# 반례 i — blob OID 조회 자체가 실패하는 경우도 rc 2
git() {
  case "$*" in
    *"rev-parse --verify --quiet"*":rd-workflow-workspace"*) return 128 ;;
  esac
  command git "$@"
}
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(command git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
unset -f git
assert_eq "$_rc" "2" "blob OID 조회 실패도 rc 2 (부재 rc 1 과 구분)"

# 반례 j — emit_current_task_baseline 실패도 소거되지 않는다
_saved_emit="$(declare -f emit_current_task_baseline)"
emit_current_task_baseline() { return 3; }
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
eval "$_saved_emit"
assert_eq "$_rc" "2" "baseline 생성 실패는 빈 기대값으로 소거되지 않고 rc 2"

# 반례 k — 소유 키 밖 행을 **마지막 LF 없이** 주입
# 행 단위 필터는 이 행을 버려 기준선과 같은 결과를 내고 rc 0 으로 통과했다 (실증).
(
  cd "$_pc_repo"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nextensions.foo.bar=리뷰된 값\nevil.key=주입' > "rd-workflow-workspace/.lifecycle/task-state"
  emit_current_task_baseline > CURRENT_TASK.md
  git add -A && git commit -q -m "LF 없이 임의 키 주입"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "마지막 LF 없는 임의 키 주입은 차단 (행 필터가 버리지 못하게)"

# 반례 l — 주입 없이 마지막 LF 만 제거해도 정규 형식 위반으로 차단
(
  cd "$_pc_repo"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nextensions.foo.bar=리뷰된 값' > "rd-workflow-workspace/.lifecycle/task-state"
  git add -A && git commit -q -m "마지막 LF 제거"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "LF 종단이 아닌 task-state 는 차단 (rc 1 — 실행 오류 2 와 구분)"

# 반례 m — task-state 가 빈 파일
(
  cd "$_pc_repo"
  : > "rd-workflow-workspace/.lifecycle/task-state"
  git add -A && git commit -q -m "빈 task-state"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "빈 task-state 는 차단 (LF 종단 검사가 빈 파일을 통과시키지 않음)"
(
  cd "$_pc_repo"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nextensions.foo.bar=리뷰된 값\n' > "rd-workflow-workspace/.lifecycle/task-state"
  git add -A && git commit -qm "task-state 복구"
) >/dev/null 2>&1

# 복원 검증 — 복원이 불완전하면 이후 반례가 자기 주입이 아니라 남은 오염 때문에
# 차단되어 전부 엉뚱한 이유로 통과한다. 여기서 통과(rc 0)를 확인해야 그 다음 반례의
# 차단이 그 반례의 주입 때문임이 보장된다.
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "0" "복원 직후에는 통과 — 이후 반례의 차단이 자기 주입 때문임을 보증"

# 반례 n — **NUL 종단** 주입
# `[ -z "$(tail -c 1 f)" ]` 방식은 명령 치환이 NUL 을 버려 이것을 LF 종단으로 오인했다.
(
  cd "$_pc_repo"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nextensions.foo.bar=리뷰된 값\nevil.key=주입' > "rd-workflow-workspace/.lifecycle/task-state"
  printf '\000' >> "rd-workflow-workspace/.lifecycle/task-state"
  emit_current_task_baseline > CURRENT_TASK.md
  git add -A && git commit -q -m "NUL 종단으로 임의 키 주입"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "NUL 종단 임의 키 주입은 차단 (LF 종단으로 오인하지 않음)"

# 반례 o — **중간 NUL**. read 가 NUL 을 삼켜 행을 잃게 만드는 경로도 막는다.
(
  cd "$_pc_repo"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\n' > "rd-workflow-workspace/.lifecycle/task-state"
  printf '\000' >> "rd-workflow-workspace/.lifecycle/task-state"
  printf 'source-fr=-\nextensions.foo.bar=리뷰된 값\n' >> "rd-workflow-workspace/.lifecycle/task-state"
  git add -A && git commit -q -m "중간 NUL 삽입"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "중간 NUL 이 든 task-state 는 차단"
(
  cd "$_pc_repo"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nextensions.foo.bar=리뷰된 값\n' > "rd-workflow-workspace/.lifecycle/task-state"
  git add -A && git commit -qm "task-state 복구"
) >/dev/null 2>&1

# 복원 검증 — 복원이 불완전하면 이후 반례가 자기 주입이 아니라 남은 오염 때문에
# 차단되어 전부 엉뚱한 이유로 통과한다. 여기서 통과(rc 0)를 확인해야 그 다음 반례의
# 차단이 그 반례의 주입 때문임이 보장된다.
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "0" "복원 직후에는 통과 — 이후 반례의 차단이 자기 주입 때문임을 보증"

# 반례 p — **owned 키 값 뒤 NUL 은닉** (조건 ②의 진짜 증인)
# 반례 o 는 NUL 이 행 선두라서 read 가 빈 키(owned 아님)를 남겨 우연히 cmp 불일치가
# 된다 — 조건 ② 를 빼도 다른 경로로 우연히 차단될 수 있어 충실한 증인이 아니다.
# 이 반례는 NUL 을 owned 키(status)의 **값 중간**에 심는다. read 는 NUL 을 조용히
# 삼키고 다음 개행까지 이어 붙이므로 "status=대기 중" 과 "evil.key=주입" 이 한 행으로
# 합쳐진다 — 그 행의 key 는 여전히 "status" (owned) 이므로 _archive_strip_owned 가
# evil.key 전체를 통째로 제거해 버려, strip 이후 비교만으로는 절대 잡히지 않는다.
# 마지막 바이트는 LF 이므로 종단 검사(조건 ③)도 통과한다 — 오직 조건 ②(NUL 포함
# 검사)만이 이 우회를 막는다.
(
  cd "$_pc_repo"
  printf 'schema=1\nshort-title=-\nstatus=대기 중' > "rd-workflow-workspace/.lifecycle/task-state"
  printf '\000' >> "rd-workflow-workspace/.lifecycle/task-state"
  printf 'evil.key=주입\nfr-branch=null\nworktree-path=null\nsource-fr=-\nextensions.foo.bar=리뷰된 값\n' >> "rd-workflow-workspace/.lifecycle/task-state"
  git add -A && git commit -q -m "owned 키 값 뒤 NUL 은닉으로 임의 키 주입"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "owned 키 값 뒤 NUL 로 은닉한 임의 키 주입도 차단 (조건 ②의 진짜 증인)"
(
  cd "$_pc_repo"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nextensions.foo.bar=리뷰된 값\n' > "rd-workflow-workspace/.lifecycle/task-state"
  git add -A && git commit -qm "task-state 복구"
) >/dev/null 2>&1

# 복원 검증 — 복원이 불완전하면 이후 반례가 자기 주입이 아니라 남은 오염 때문에
# 차단되어 전부 엉뚱한 이유로 통과한다. 여기서 통과(rc 0)를 확인해야 그 다음 반례의
# 차단이 그 반례의 주입 때문임이 보장된다.
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "0" "복원 직후에는 통과 — 이후 반례의 차단이 자기 주입 때문임을 보증"

# 반례 q — **소유 키 "이름" 만 있고 `=` 가 없는 행** (다섯 번째 fail-open)
# `_archive_strip_owned` 가 `${line%%=*}` 를 `=` 유무 확인 없이 그대로 쓰면, `=` 가
# 없는 행에서는 **행 전체**가 key 가 된다. 그래서 "status"·"fr-branch" 처럼 소유 키
# "이름" 만 있고 값이 없는 행이 owned 목록의 해당 key 문자열과 우연히 일치해 필터가
# 조용히 버린다. 이 행이 baseline 에는 없고 발행 후보에만 있어도 양쪽 필터 결과가
# 같아져 cmp 가 일치 — L2 가 rc 0 을 낸다. 그 행은 `state_write_fields` 의 "나열하지
# 않은 행 보존" 계약 때문에 이후 실행에서도 지워지지 않고 영구히 남고,
# `_archive_regular_text` 의 세 조건(비어 있지 않음·NUL 없음·LF 종단)은 이것을 정규
# 텍스트로 보아 걸러내지 못한다.
(
  cd "$_pc_repo"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nextensions.foo.bar=리뷰된 값\nstatus\nfr-branch\n' > "rd-workflow-workspace/.lifecycle/task-state"
  git add -A && git commit -qm "소유 키 이름만 있는 행(= 없음) 주입"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "소유 키 이름만 있는 행(= 없음) 주입도 차단 (다섯 번째 fail-open)"
(
  cd "$_pc_repo"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nextensions.foo.bar=리뷰된 값\n' > "rd-workflow-workspace/.lifecycle/task-state"
  git add -A && git commit -qm "task-state 복구"
) >/dev/null 2>&1

# 복원 검증 — 위와 동일한 이유로, 이 반례 뒤에도 통과를 재확인한다.
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "0" "복원 직후에는 통과 — 반례 q 이후에도 자기 주입만이 차단 사유임을 보증"

# 반례 r — 같은 내용을 **실행 비트(100755)** 로 커밋
# blob OID 는 그대로이므로 blob 비교만 하는 구현에서는 통과한다. git 은 같은 blob 을
# 다른 mode 로 참조할 수 있으므로 tree entry mode 를 따로 봐야 잡힌다.
# `update-index --cacheinfo` 로 같은 blob 을 다른 mode 로 심는다 — 파일시스템의
# 실행 비트·core.fileMode 설정에 의존하지 않는 결정적 주입이다.
(
  cd "$_pc_repo"
  _m_blob="$(git rev-parse "HEAD:CURRENT_TASK.md")"
  git update-index --add --cacheinfo "100755,$_m_blob,CURRENT_TASK.md"
  git commit -qm "CURRENT_TASK.md 를 실행 비트로 (내용 동일)"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "같은 내용의 실행 비트(100755) 커밋은 차단 (blob 비교만으로는 못 잡는 갈래)"
(
  cd "$_pc_repo"
  _m_blob="$(git rev-parse "HEAD:CURRENT_TASK.md")"
  git update-index --add --cacheinfo "100644,$_m_blob,CURRENT_TASK.md"
  git commit -qm "CURRENT_TASK.md mode 복구"
) >/dev/null 2>&1

# 반례 s — 같은 blob 을 **symlink(120000)** entry 로 커밋
# 내용 bytes 가 같아도 checkout 후에는 정규 파일이 아니라 링크가 되어, metadata 소비자가
# 파일을 잃거나 다른 경로를 따라간다. task-state 쪽 갈래에도 같은 검사가 있어야 한다.
(
  cd "$_pc_repo"
  _m_blob="$(git rev-parse "HEAD:rd-workflow-workspace/.lifecycle/task-state")"
  git update-index --add --cacheinfo "120000,$_m_blob,rd-workflow-workspace/.lifecycle/task-state"
  git commit -qm "task-state 를 symlink entry 로 (blob 동일)"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "같은 blob 의 symlink(120000) entry 는 차단 (type change)"
(
  cd "$_pc_repo"
  _m_blob="$(git rev-parse "HEAD:rd-workflow-workspace/.lifecycle/task-state")"
  git update-index --add --cacheinfo "100644,$_m_blob,rd-workflow-workspace/.lifecycle/task-state"
  git commit -qm "task-state mode 복구"
) >/dev/null 2>&1

# 복원 직후 통과 가드 — 이 단언이 없으면 위 두 차단이 "무엇이든 차단" 과 구별되지 않는다.
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "0" "mode 복원 직후에는 통과 — mode 검사가 정상 상태를 막지 않음"

# _archive_tree_entry_mode 단위 — 부재는 rc 1, git 실행 오류는 rc 2 (기존 rc 규약)
_mode_out="$(_archive_tree_entry_mode "$_pc_repo" HEAD "CURRENT_TASK.md")" && _rc=0 || _rc=$?
assert_eq "$_rc" "0" "_archive_tree_entry_mode: 존재하는 경로는 rc 0"
assert_eq "$_mode_out" "100644" "_archive_tree_entry_mode: 정규 파일 mode 를 돌려준다"
_rc=0; _archive_tree_entry_mode "$_pc_repo" HEAD "없는/경로" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "_archive_tree_entry_mode: 부재는 rc 1 (실행 오류와 구분)"
_rc=0; _archive_tree_entry_mode "$_pc_repo" "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef" "CURRENT_TASK.md" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "2" "_archive_tree_entry_mode: ls-tree 실행 오류는 rc 2 (통과로 소거하지 않음)"

# _archive_regular_text 단위 판정 — 9 케이스
_lf_t="$(mktemp)" || { echo "test_lifecycle.sh: 임시 파일 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_lf_t" && -f "$_lf_t" ]] || { echo "test_lifecycle.sh: 임시 파일 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_ast_cleanup+=("$_lf_t")
_rt_case() {  # _rt_case <기대: pass|block> <설명>
  if _archive_regular_text "$_lf_t"; then
    [[ "$1" == "pass" ]] && assert_eq "0" "0" "$2" || assert_eq "0" "1" "$2"
  else
    [[ "$1" == "block" ]] && assert_eq "0" "0" "$2" || assert_eq "1" "0" "$2"
  fi
}
printf 'a=1\n' > "$_lf_t";                        _rt_case pass  "정상 LF 종단은 통과"
printf 'a=1\nevil=x' > "$_lf_t";                  _rt_case block "평문 비종단은 거부"
printf 'a=1\nevil=x' > "$_lf_t"; printf '\000' >> "$_lf_t"; _rt_case block "NUL 종단은 거부"
printf 'a=1\n' > "$_lf_t"; printf '\000' >> "$_lf_t"; printf 'b=2\n' >> "$_lf_t"; _rt_case block "중간 NUL 은 거부"
: > "$_lf_t";                                      _rt_case block "빈 파일은 거부"
printf 'a=1\n \n' > "$_lf_t";                     _rt_case pass  "공백 행 + LF 는 통과"
printf 'a=1\n\n' > "$_lf_t";                      _rt_case pass  "빈 줄 + LF 는 통과"
printf '키=값 한글\n' > "$_lf_t";                  _rt_case pass  "UTF-8 다바이트 + LF 는 통과"
printf 'a=1\r\n' > "$_lf_t";                      _rt_case pass  "CRLF 는 통과 (마지막 바이트가 LF)"

# git 오류 → rc 2
_rc=0; archive_publish_content_check "$_pc_repo" "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "2" "존재하지 않는 기준선은 rc 2 git 오류"

# ============================================================================
# CURRENT_TASK.md 주석 줄 제외 비교 (mirror-comments-lost-in-promote-baseline)
# — T1~T4: emit_current_task_baseline 이 Status·Source FR 안내 주석을 담게 되면서
# archive_publish_content_check 의 CURRENT_TASK.md 케이스가 byte-hash 에서 주석 줄
# 제외 비교로 바뀌었다. 이 케이스는 baseline_oid 인자를 쓰지 않고 항상
# emit_current_task_baseline() 을 직접 호출해 기대값을 만들므로, 아래 각 케이스는
# _pc_repo 의 CURRENT_TASK.md(발행 후보)만 바꿔 커밋하면 된다.
# ============================================================================

# T1 — 구 baseline(주석 없음) 호환: 2026-09-24 이전 emit_current_task_baseline 의 실제 출력을
# 독립 fixture 문자열로 고정한다(수정된 emitter를 되돌려 재생성하지 않는다). 2026-11-13 에 초기본을
# 배포 템플릿과 같게 바꾼 뒤로는(`## Request` 평문·Branch `-`·Output Files 없음) 이 fixture 가
# emit_current_task_baseline_legacy 비교로 통과한다.
_old_baseline_fixture='# Current Task

## Task
-

## Short Title
-

## Status
대기 중

## Request
[REQUEST.md](REQUEST.md)

## Source FR
-

## Spec
-

## Plan
-

## Branch / Worktree
main

## Output Files
-

## Next Step
-

## Notes
-'
(
  cd "$_pc_repo"
  printf '%s\n' "$_old_baseline_fixture" > CURRENT_TASK.md
  git add -A && git commit -q -m "T1: 구 baseline(주석 없음) 으로 되돌림"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "0" "T1: 주석 없는 구 baseline CURRENT_TASK.md 는 통과 (구 브랜치 호환)"

# T2 — 신 baseline(주석 있음)에서 주석 줄만 변경/삭제해도 통과. 앞뒤 공백만 붙은
# 완결 주석도 함께 검증한다(정상 경계).
(
  cd "$_pc_repo"
  emit_current_task_baseline | sed 's/^<!-- 허용 상태값.*-->$/  <!-- 다른 문구로 바뀐 주석 -->  /' > CURRENT_TASK.md
  git add -A && git commit -q -m "T2: Status 주석 문구 변경 + 앞뒤 공백"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "0" "T2: 주석 줄 내용 변경(+앞뒤 공백)은 통과"
(
  cd "$_pc_repo"
  emit_current_task_baseline | grep -v '^<!--' > CURRENT_TASK.md
  git add -A && git commit -q -m "T2b: 주석 줄 전부 삭제"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "0" "T2b: 주석 줄을 전부 삭제해도 통과"

# T3 — 주석이 아닌 값(## Status 값 줄)을 바꾸면 차단 (본문 fail-closed)
(
  cd "$_pc_repo"
  emit_current_task_baseline | sed 's/^대기 중$/구현 중/' > CURRENT_TASK.md
  git add -A && git commit -q -m "T3: Status 값 변조"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "T3: 주석 아닌 Status 값 변조는 차단"

# T4 — 혼합 줄(완결된 주석처럼 보이지만 본문/추가 주석이 딸린 줄)은 제외 대상이
# 아니므로, baseline 에 없던 새 줄로 추가하면 차단돼야 한다. 탐욕 매칭으로
# `_archive_strip_comment_lines` 의 mid 검사가 빠지면 이 두 케이스가 조용히
# 통과한다.
(
  cd "$_pc_repo"
  { emit_current_task_baseline; printf '<!-- 안내 --> 실제 본문 <!-- 안내 -->\n'; } > CURRENT_TASK.md
  git add -A && git commit -q -m "T4a: 혼합 줄(본문 포함) 추가"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "T4a: <!-- 안내 --> 실제 본문 <!-- 안내 --> 형태의 새 줄은 차단"
(
  cd "$_pc_repo"
  { emit_current_task_baseline; printf '<!-- a --><!-- b -->\n'; } > CURRENT_TASK.md
  git add -A && git commit -q -m "T4b: 연속 완결 주석 두 개가 붙은 새 줄 추가"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "1" "T4b: <!-- a --><!-- b --> 형태의 새 줄은 차단"

# 복원 — 이후 블록(archive.sh 검사 배선 등)이 정상 CURRENT_TASK.md 를 전제하므로 되돌린다.
(
  cd "$_pc_repo"
  emit_current_task_baseline > CURRENT_TASK.md
  git add -A && git commit -q -m "T4 이후 정상 CURRENT_TASK.md 로 복구"
) >/dev/null 2>&1
_rc=0; archive_publish_content_check "$_pc_repo" "$_pc_base" "$(git -C "$_pc_repo" rev-parse HEAD)" >/dev/null 2>&1 || _rc=$?
assert_eq "$_rc" "0" "T4 이후 복원 직후에는 통과"

_blk_leave
) >"$_BLK_DIR/units1b.out" 2>"$_BLK_DIR/units1b.err" &
_blk_started units1b
fi

# 아래 호출은 저장소의 promote.sh 를 절대 경로로 실행하므로 project_root 를 fixture 로
# 주입한다. promote 는 이제 기준 위치를 cwd 가 아니라 스크립트 배치에서 산출하므로
# (change spec D7), 주입하지 않으면 fixture 안에서 부른 호출이 실제 작업공간의
# task-state·CURRENT_TASK 를 대상으로 삼는다. 주입값 우선은 promote 가 보장하는 계약이다.
# mk_promote_fixture <dir> <request-source-fr-라인>  ("__NONE__" 이면 Source FR 섹션 없음)
mk_promote_fixture() {
  local dir="$1" src_line="$2"
  mkdir -p "$dir"
  ( cd "$dir" \
    && { git init -q -b main 2>/dev/null || { git init -q && git checkout -q -b main; }; } \
    && git config user.email "t@t" && git config user.name "t" \
    && mkdir -p rd-workflow-workspace/backlog/items \
    && printf '%s\n' "# Current Task" "" "## Short Title" "-" "" "## Status" "대기 중" "" "## Branch / Worktree" "-" > CURRENT_TASK.md \
    && if [[ "$src_line" == "__NONE__" ]]; then
         printf '%s\n' "# Change Request" "" "## Task Type" "change" > REQUEST.md
       else
         printf '%s\n' "# Change Request" "" "## Source FR" "$src_line" > REQUEST.md
       fi \
    && touch "rd-workflow-workspace/backlog/items/2026-01-01-fix.md" \
    && git add -A && git commit -qm init )
}
read_fix_source_fr() { # read_fix_source_fr <dir> [slug]
  # Task 4 재설계 — --no-worktree 작업은 이제 task-state 를 fr 브랜치에만 커밋한다
  # (기본 브랜치에는 무커밋). 실패 경로가 main 으로 되돌아간 채 끝나면(예: 인자
  # 검증 실패로 promote 가 fr 브랜치로 switch 하기 전에 종료) 워킹트리에는 그
  # 값이 보이지 않는다 — 워킹트리에 없으면 fr/<slug> blob 에서 읽는다.
  local f="$1/rd-workflow-workspace/.lifecycle/task-state"
  if [[ -f "$f" ]]; then
    awk -F'=' '$1=="source-fr"{sub(/^[^=]+=/,"");print;exit}' "$f"
    return 0
  fi
  local br
  if [[ -n "${2:-}" ]]; then
    # 대상을 명시한다 — fr 브랜치가 둘 이상인 fixture 에서 최근 발견 순서에 기대지
    # 않는다.
    br="fr/${2}"
    git -C "$1" rev-parse --verify --quiet "refs/heads/${br}" >/dev/null 2>&1 || return 0
  else
    br="$(git -C "$1" for-each-ref --format='%(refname:short)' 'refs/heads/fr/*' 2>/dev/null | head -1)"
    [[ -n "$br" ]] || return 0
  fi
  git -C "$1" show "${br}:rd-workflow-workspace/.lifecycle/task-state" 2>/dev/null \
    | awk -F'=' '$1=="source-fr"{sub(/^[^=]+=/,"");print;exit}'
}

# T5(단일 FR) — Status·Source FR 안내 주석 및 Source FR 후행 빈 줄이 promote 가 생성한
# 실제 CURRENT_TASK.md 에 보존되는지 순서까지 확인한다(mirror-comments-lost-in-promote-baseline).
_assert_status_comment_block() { # <file> <desc>
  if awk '
    BEGIN{state=0}
    /^## Status$/{state=1; next}
    state==1 && /^<!-- 허용 상태값은 \.claude\/rules\/rd-workflow\/task-tracking\.md 참조\. 변경은 rd task set-status 경유 -->$/{state=2; next}
    state==1 {next}
    state==2 && /^$/{state=3; next}
    state==3 && /^## Request$/{found=1}
    END{exit(found?0:1)}
  ' "$1"; then PASS=$((PASS+1)); echo "  PASS: $2"; else FAIL=$((FAIL+1)); echo "  FAIL: $2" >&2; fi
}
_assert_source_fr_comment_block() { # <file> <desc>
  if awk '
    BEGIN{state=0}
    /^## Source FR$/{state=1; next}
    state==1 && /^<!-- 권위는 rd-workflow-workspace\/\.lifecycle\/task-state\. 변경은 rd task set-source-fr 경유 -->$/{state=2; next}
    state==1 {next}
    state==2 && /^<!-- 복수\(묶은 작업\)이면 미러 쓰기가 자동으로 한 줄에 1건씩 나열합니다 — 여기 직접 목록을 적지 않습니다 -->$/{state=3; next}
    state==3 && /^$/{state=4; next}
    state==4 && /^## Spec$/{found=1}
    END{exit(found?0:1)}
  ' "$1"; then PASS=$((PASS+1)); echo "  PASS: $2"; else FAIL=$((FAIL+1)); echo "  FAIL: $2" >&2; fi
}

# 블록 psrc1 — promote.sh source-fr 결정·미러 초기화 (FIX1~FIX12).
if _blk_want psrc1; then
(
_blk_enter psrc1
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
echo "== promote.sh source-fr 결정 (fixture repo) =="
FIX1="$TMPDIR_TEST/fix-infer"
mk_promote_fixture "$FIX1" '`rd-workflow-workspace/backlog/items/2026-01-01-fix.md`'
_fix1_out="$( cd "$FIX1" && project_root="$FIX1" bash "$SCRIPT_DIR/promote.sh" --short-title fix-infer --size small --no-worktree 2>&1 )"
assert_eq "$(read_fix_source_fr "$FIX1" fix-infer)" "rd-workflow-workspace/backlog/items/2026-01-01-fix.md" "promote: REQUEST 백틱 path 추론 기록"
assert_eq "$(printf '%s' "$_fix1_out" | grep -c '다음 기동에 사용할 모델')" "1" "promote: 새 기동 시 모델 표시 줄이 정확히 한 번 나온다"
_assert_status_comment_block "$FIX1/CURRENT_TASK.md" "T5(단일): promote 생성 CURRENT_TASK.md 의 Status 안내 주석 + 후행 빈 줄 순서 보존"
_assert_source_fr_comment_block "$FIX1/CURRENT_TASK.md" "T5(단일): promote 생성 CURRENT_TASK.md 의 Source FR 안내 주석 2줄 + 후행 빈 줄 순서 보존"

FIX4="$TMPDIR_TEST/fix-slug"
mk_promote_fixture "$FIX4" "2026-01-01-fix"
( cd "$FIX4" && project_root="$FIX4" bash "$SCRIPT_DIR/promote.sh" --short-title fix-slug --size small --no-worktree >/dev/null 2>&1 )
assert_eq "$(read_fix_source_fr "$FIX4" fix-slug)" "rd-workflow-workspace/backlog/items/2026-01-01-fix.md" "promote: legacy slug 추론 → path 정규화 (실존)"

FIX5="$TMPDIR_TEST/fix-badslug"
mk_promote_fixture "$FIX5" "no-such-item"
rc5=0
( cd "$FIX5" && project_root="$FIX5" bash "$SCRIPT_DIR/promote.sh" --short-title fix-badslug --size small --no-worktree >/dev/null 2>&1 ) || rc5=$?
assert_eq "$rc5" "1" "promote: 해석 실패(no-such-item) → hard error exit 1"
if [[ -f "$FIX5/rd-workflow-workspace/.lifecycle/task-state" ]]; then
  FAIL=$((FAIL+1)); echo "  FAIL: promote: 해석 실패인데 task-state 생성됨" >&2
else PASS=$((PASS+1)); echo "  PASS: promote: 해석 실패 시 task-state 미생성 (상태 무변경)"; fi
if ( cd "$FIX5" && git rev-parse --verify fr/fix-badslug >/dev/null 2>&1 ); then
  FAIL=$((FAIL+1)); echo "  FAIL: promote: 해석 실패인데 fr 브랜치 생성됨" >&2
else PASS=$((PASS+1)); echo "  PASS: promote: 해석 실패 시 fr 브랜치 미생성"; fi

FIX6="$TMPDIR_TEST/fix-badarg"
mk_promote_fixture "$FIX6" "-"
rc6=0
( cd "$FIX6" && project_root="$FIX6" bash "$SCRIPT_DIR/promote.sh" --short-title fix-badarg --size small --no-worktree \
    --source-fr "/abs/evil.md" >/dev/null 2>&1 ) || rc6=$?
assert_eq "$rc6" "1" "promote: --source-fr 무효값 hard error exit 1"

# dry-run 무변경 계약: idempotent rerun + --dry-run --source-fr 에서도 상태 불변
# (위에서 이미 착수한 FIX1 을 그대로 쓴다 — 같은 인자의 착수를 새 fixture 로 한 번 더 하지 않는다.)
( cd "$FIX1" && git checkout -q main 2>/dev/null || true )
( cd "$FIX1" && project_root="$FIX1" bash "$SCRIPT_DIR/promote.sh" --short-title fix-infer --size small --no-worktree --dry-run \
    --source-fr "rd-workflow-workspace/backlog/items/2026-01-01-other.md" >/dev/null 2>&1 || true )
assert_eq "$(read_fix_source_fr "$FIX1" fix-infer)" "rd-workflow-workspace/backlog/items/2026-01-01-fix.md" "promote: --dry-run 은 source-fr 를 변경하지 않음 (idempotent rerun)"

# non-dry idempotent rerun: 동일 값 인자 = no-op 허용 (exit 0), dirty task-state 없음
# Step A(기본 브랜치 worktree 검증) 전제 충족을 위해 첫 promote 후 main 으로 checkout (위 dry-run 케이스와 동일 패턴)
FIX8="$TMPDIR_TEST/fix-rerun-same"
mk_promote_fixture "$FIX8" "-"
( cd "$FIX8" && project_root="$FIX8" bash "$SCRIPT_DIR/promote.sh" --short-title fix-rerun-same --size small --no-worktree \
    --source-fr "rd-workflow-workspace/backlog/items/2026-01-01-fix.md" >/dev/null 2>&1 )
assert_eq "$(read_fix_source_fr "$FIX8" fix-rerun-same)" "rd-workflow-workspace/backlog/items/2026-01-01-fix.md" "promote: --source-fr 명시 인자 기록"
( cd "$FIX8" && git checkout -q main 2>/dev/null || true )
rc8=0
( cd "$FIX8" && project_root="$FIX8" bash "$SCRIPT_DIR/promote.sh" --short-title fix-rerun-same --size small --no-worktree \
    --source-fr "rd-workflow-workspace/backlog/items/2026-01-01-fix.md" >/dev/null 2>&1 ) || rc8=$?
assert_eq "$rc8" "0" "promote rerun: 동일 --source-fr no-op 허용 (exit 0)"
assert_eq "$(read_fix_source_fr "$FIX8" fix-rerun-same)" "rd-workflow-workspace/backlog/items/2026-01-01-fix.md" "promote rerun: 동일 값 유지"
assert_eq "$(cd "$FIX8" && git status --porcelain | grep -c "task-state" || true)" "0" "promote rerun: task-state dirty 없음 (동일 값)"

# non-dry idempotent rerun: 다른 값 인자 = exit 1 거부 + 값 불변 + dirty 없음 (정정은 set-source-fr 일원화)
FIX9="$TMPDIR_TEST/fix-rerun-diff"
mk_promote_fixture "$FIX9" "-"
# Task 4 재설계 — 이 두 번째 --source-fr 는 **실재하는** 파일이어야 한다. 실재하지
# 않으면 promote 가 인자 파싱 단계(source_fr_check_direct_arg 의 실존 검사)에서
# 먼저 죽어, "rerun 이 다른 source-fr 를 거부한다" 는 resume 경로의 권위 검증을
# 전혀 태우지 못한 채로 rc9==1 이 우연히 통과하는 공백 테스트가 된다.
touch "$FIX9/rd-workflow-workspace/backlog/items/2026-02-02-other.md"
( cd "$FIX9" && git add -A && git commit -qm "second item" )
( cd "$FIX9" && project_root="$FIX9" bash "$SCRIPT_DIR/promote.sh" --short-title fix-rerun-diff --size small --no-worktree \
    --source-fr "rd-workflow-workspace/backlog/items/2026-01-01-fix.md" >/dev/null 2>&1 )
( cd "$FIX9" && git checkout -q main 2>/dev/null || true )
rc9=0
FIX9_ERR="$TMPDIR_TEST/fix-rerun-diff.err"
( cd "$FIX9" && project_root="$FIX9" bash "$SCRIPT_DIR/promote.sh" --short-title fix-rerun-diff --size small --no-worktree \
    --source-fr "rd-workflow-workspace/backlog/items/2026-02-02-other.md" >/dev/null 2>"$FIX9_ERR" ) || rc9=$?
assert_eq "$rc9" "1" "promote rerun: 다른 --source-fr 거부 (exit 1)"
if grep -q "이미 초기화된 작업" "$FIX9_ERR"; then
  PASS=$((PASS+1)); echo "  PASS: promote rerun: 거부 사유가 source-fr 불일치(resume 권위 검증, C2)"
else
  FAIL=$((FAIL+1)); echo "  FAIL: promote rerun: 거부 사유가 source-fr 불일치가 아님(공백 테스트 재발 의심)" >&2
  echo "    --- stderr ---" >&2; sed 's/^/    /' "$FIX9_ERR" >&2
fi
if grep -qF -- "(cd $(printf %q "$FIX9") && bash rd-workflow/scripts/rd task set-source-fr" "$FIX9_ERR"; then
  PASS=$((PASS+1)); echo "  PASS: promote rerun: --no-worktree 정정 안내가 현재 체크아웃에 묶인다"
else
  FAIL=$((FAIL+1)); echo "  FAIL: promote rerun: --no-worktree 정정 안내가 현재 체크아웃에 묶이지 않음" >&2
  echo "    --- stderr ---" >&2; sed 's/^/    /' "$FIX9_ERR" >&2
fi
assert_eq "$(read_fix_source_fr "$FIX9" fix-rerun-diff)" "rd-workflow-workspace/backlog/items/2026-01-01-fix.md" "promote rerun: 거부 후 값 불변"
assert_eq "$(cd "$FIX9" && git status --porcelain | grep -c "task-state" || true)" "0" "promote rerun: task-state dirty 없음 (거부)"

# === 미러 초기화: 이전 작업 잔여 제거 (AC4) ===
FIX10="$TMPDIR_TEST/fix-mirror-reset"
mk_promote_fixture "$FIX10" "-"
# 직전 작업 잔여를 재현한다 — baseline 에 없는 서술이 Task·Next Step 에 들어 있는 상태
printf '%s\n' \
  "# Current Task" "" \
  "## Task" "이전 작업 설명 — 남아 있으면 안 된다" "" \
  "## Short Title" "old-task" "" \
  "## Status" "완료" "" \
  "## Spec" "specs/changes/old-spec.md" "" \
  "## Branch / Worktree" "-" "" \
  "## Next Step" "이전 작업의 다음 단계 — 남아 있으면 안 된다" "" \
  "## Notes" "이전 작업 메모" > "$FIX10/CURRENT_TASK.md"
( cd "$FIX10" && git add -A && git commit -qm "stale mirror" )
( cd "$FIX10" && project_root="$FIX10" bash "$SCRIPT_DIR/promote.sh" --short-title fix-mirror-reset --size small --no-worktree >/dev/null 2>&1 )
assert_eq "$(read_fix_source_fr "$FIX10" fix-mirror-reset)" "-" "promote: REQUEST '-' → source-fr=-"
assert_eq "$(awk '$0=="## Task"{getline; print; exit}' "$FIX10/CURRENT_TASK.md")" "-" "promote 초기화: Task 가 baseline 으로 리셋"
# baseline 의 Next Step 은 안내 주석 줄 다음에 값이 온다 — 주석 줄을 건너뛰고 첫 값 줄을 읽는다.
assert_eq "$(awk '$0=="## Next Step"{f=1; next} f && !/^<!--/{print; exit}' "$FIX10/CURRENT_TASK.md")" "-" "promote 초기화: Next Step 이 baseline 으로 리셋"
assert_eq "$(awk '$0=="## Spec"{getline; print; exit}' "$FIX10/CURRENT_TASK.md")" "-" "promote 초기화: Spec 이 baseline 으로 리셋"
assert_eq "$(awk '$0=="## Short Title"{getline; print; exit}' "$FIX10/CURRENT_TASK.md")" "fix-mirror-reset" "promote 초기화: Short Title 은 승격 값"
assert_eq "$(awk '$0=="## Status"{getline; print; exit}' "$FIX10/CURRENT_TASK.md")" "구현 중" "promote 초기화: Status 는 승격 값"
assert_eq "$(cd "$FIX10" && ls CURRENT_TASK.md.baseline.* 2>/dev/null | wc -l | tr -d ' ')" "0" "promote 초기화: 임시 파일 정리됨"

# === 미러 보존: 같은 slug 재실행 (AC5) ===
FIX11="$TMPDIR_TEST/fix-mirror-keep"
mk_promote_fixture "$FIX11" "-"
( cd "$FIX11" && project_root="$FIX11" bash "$SCRIPT_DIR/promote.sh" --short-title fix-mirror-keep --size small --no-worktree >/dev/null 2>&1 )
# 승격 후 사용자가 작업 설명을 적었다고 가정한다
( cd "$FIX11" && awk '$0=="## Task"{print; getline; print "작업 중 적어 둔 설명"; next} {print}' CURRENT_TASK.md > .ct.tmp && mv .ct.tmp CURRENT_TASK.md )
( cd "$FIX11" && git add -A && git commit -qm "author note" )
( cd "$FIX11" && git checkout -q main 2>/dev/null || true )
( cd "$FIX11" && project_root="$FIX11" bash "$SCRIPT_DIR/promote.sh" --short-title fix-mirror-keep --size small --no-worktree >/dev/null 2>&1 )
assert_eq "$(awk '$0=="## Task"{getline; print; exit}' "$FIX11/CURRENT_TASK.md")" "작업 중 적어 둔 설명" "promote 보존: 같은 slug 재실행 시 작성 내용 유지"

# === worktree 승격: 대상 worktree 만 초기화 (AC4 경로 변형) ===
# TASK_FILE 은 ${TARGET_WT_PATH:-.}/CURRENT_TASK.md 이므로 기본 worktree 의 미러는 불변이어야 한다.
FIX12="$TMPDIR_TEST/fix-mirror-wt"
mk_promote_fixture "$FIX12" "-"
printf '%s\n' \
  "# Current Task" "" \
  "## Task" "기본 worktree 내용 — 유지되어야 한다" "" \
  "## Short Title" "old-wt-task" "" \
  "## Status" "완료" "" \
  "## Branch / Worktree" "-" > "$FIX12/CURRENT_TASK.md"
( cd "$FIX12" && git add -A && git commit -qm "base mirror" )
FIX12_WT="$TMPDIR_TEST/fix-mirror-wt-tree"
( cd "$FIX12" && project_root="$FIX12" bash "$SCRIPT_DIR/promote.sh" --short-title fix-mirror-wt --size small --worktree-path "$FIX12_WT" >/dev/null 2>&1 )
assert_eq "$(awk '$0=="## Task"{getline; print; exit}' "$FIX12_WT/CURRENT_TASK.md")" "-" "promote worktree: 대상 worktree 미러가 초기화됨"
assert_eq "$(awk '$0=="## Short Title"{getline; print; exit}' "$FIX12_WT/CURRENT_TASK.md")" "fix-mirror-wt" "promote worktree: 대상 worktree Short Title 이 승격 값"
assert_eq "$(awk '$0=="## Task"{getline; print; exit}' "$FIX12/CURRENT_TASK.md")" "기본 worktree 내용 — 유지되어야 한다" "promote worktree: 기본 worktree 미러는 불변"
_blk_leave
) >"$_BLK_DIR/psrc1.out" 2>"$_BLK_DIR/psrc1.err" &
_blk_started psrc1
fi

# 블록 psrc2 — 복수 source-fr·정리 대기 행·기본 체크아웃 작업 대상 선택 (FIX13~FIX15, G·H·I·N).
if _blk_want psrc2; then
(
_blk_enter psrc2
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
# === 복수 source-fr (task-guard-source-fr-contract T3) ===
# 미러 '## Source FR' 섹션 본문(줄 단위 목록)을 읽는다 — 헤더 다음부터 다음 '## ' 헤더
# 또는 EOF 까지의 비어있지 않은 줄 전부.
read_fix_mirror_sfr() { # read_fix_mirror_sfr <CURRENT_TASK.md path>
  # emit_current_task_baseline 이 '## Source FR' 섹션에 안내 주석 2줄을 심은 뒤로는
  # 그 주석 줄도 이 섹션의 "비어있지 않은 줄"에 포함된다 — 값 목록만 비교하려면
  # 완결된 단일 주석 줄(<!-- ... -->)을 걸러낸다.
  awk '$0=="## Source FR"{f=1; next} f && /^## /{exit} f && NF{print}' "$1" \
    | grep -vE '^<!--.*-->$'
}

# --- 복수 승격: task-state 직렬화 1줄 · 미러 줄 단위 목록 ---
FIX13="$TMPDIR_TEST/fix-multi"
mk_promote_fixture "$FIX13" "-"
touch "$FIX13/rd-workflow-workspace/backlog/items/2026-01-01-second.md"
( cd "$FIX13" && git add -A && git commit -qm "second item" )
( cd "$FIX13" && project_root="$FIX13" bash "$SCRIPT_DIR/promote.sh" --short-title fix-multi --size small --no-worktree \
    --source-fr "rd-workflow-workspace/backlog/items/2026-01-01-fix.md" \
    --source-fr "rd-workflow-workspace/backlog/items/2026-01-01-second.md" >/dev/null 2>&1 )
assert_eq "$(read_fix_source_fr "$FIX13" fix-multi)" \
  "rd-workflow-workspace/backlog/items/2026-01-01-fix.md|rd-workflow-workspace/backlog/items/2026-01-01-second.md" \
  "promote: 복수 --source-fr → task-state 직렬화 1줄('|' 구분)"
assert_eq "$(read_fix_mirror_sfr "$FIX13/CURRENT_TASK.md")" \
  "$(printf '%s\n%s' "rd-workflow-workspace/backlog/items/2026-01-01-fix.md" "rd-workflow-workspace/backlog/items/2026-01-01-second.md")" \
  "promote: 복수 --source-fr → 미러는 줄 단위 목록 (저장 형식 '|' 미노출)"
_assert_status_comment_block "$FIX13/CURRENT_TASK.md" "T5(복수): promote 생성 CURRENT_TASK.md 의 Status 안내 주석 + 후행 빈 줄 순서 보존"
_assert_source_fr_comment_block "$FIX13/CURRENT_TASK.md" "T5(복수): promote 생성 CURRENT_TASK.md 의 Source FR 안내 주석 2줄 + 후행 빈 줄 순서 보존 (2건 FR)"

# --- 순서만 다른 rerun → 성공 (거짓 거부 없음) ---
( cd "$FIX13" && git checkout -q main 2>/dev/null || true )
rc13=0
( cd "$FIX13" && project_root="$FIX13" bash "$SCRIPT_DIR/promote.sh" --short-title fix-multi --size small --no-worktree \
    --source-fr "rd-workflow-workspace/backlog/items/2026-01-01-second.md" \
    --source-fr "rd-workflow-workspace/backlog/items/2026-01-01-fix.md" >/dev/null 2>&1 ) || rc13=$?
assert_eq "$rc13" "0" "promote rerun: 순서만 다른 --source-fr 는 집합 비교로 성공"
assert_eq "$(read_fix_source_fr "$FIX13" fix-multi)" \
  "rd-workflow-workspace/backlog/items/2026-01-01-fix.md|rd-workflow-workspace/backlog/items/2026-01-01-second.md" \
  "promote rerun: 순서만 다른 값 재지정은 no-op (저장값 불변)"

# --- 정리 대기 행은 진행 중 작업으로 세지 않는다 (tasks-index-cleanup-pending-accumulation) ---
# G: 정리 대기 2건 + 진행 중 1건 → task_resolve_target read 는 자동 선택 없이 멈추고, 목록에는 진행 중 행만 든다
FIXG="$TMPDIR_TEST/fix-pending-resolve"
mk_promote_fixture "$FIXG" "-"
_g_rc=0
_g_out="$( cd "$FIXG" && project_root="$FIXG" bash -c '
  source "$1/_tasks_index.sh"; source "$1/../_task_common.sh"
  tasks_index_upsert pend1 fr-branch=fr/pend1 state=cleanup-pending
  tasks_index_upsert pend2 fr-branch=fr/pend2 state=cleanup-pending
  tasks_index_upsert live1 fr-branch=fr/live1 checkout=no
  task_resolve_target read' _ "$SCRIPT_DIR" 2>&1 )" || _g_rc=$?
assert_eq "$_g_rc|$([[ "$_g_out" == *"- live1"* ]] && echo live1 || echo no-live1)|$([[ "$_g_out" == *"- pend"* ]] && echo pend || echo no-pend)" "1|live1|no-pend" "정리 대기 행은 목록에 들지 않는다 (read 도 진행 중 행만 나열하고 멈춤)"
# G0: 정리 대기 2건만(진행 중 0건) → 자동 선택 멈춤이 아니라 0건 경로(진행 중 없음·정리 대기 건수 안내)
_g0_rc=0
_g0_out="$( cd "$FIXG" && project_root="$FIXG" bash -c '
  source "$1/_tasks_index.sh"; source "$1/../_task_common.sh"
  tasks_index_remove live1
  task_resolve_target read' _ "$SCRIPT_DIR" 2>&1 )" || _g0_rc=$?
assert_eq "$_g0_rc|$([[ "$_g0_out" == *"진행 중인 작업이 없습니다"* ]] && echo none || echo x)|$([[ "$_g0_out" == *"정리 대기 작업 2건"* ]] && echo pend2 || echo x)|$([[ "$_g0_out" == *"자동으로 고르지 않습니다"* ]] && echo auto-stop || echo no-auto-stop)" "1|none|pend2|no-auto-stop" "G0: 정리 대기 2건만 있으면 0건 경로(진행 중 없음·정리 대기 건수)이고 자동 선택 멈춤이 아니다"
# H: promote --no-worktree 는 정리 대기 행(no-worktree=yes)이 있어도 거부하지 않는다
FIXH="$TMPDIR_TEST/fix-pending-nowt"
mk_promote_fixture "$FIXH" "-"
( cd "$FIXH" && project_root="$FIXH" bash -c 'source "$1/_tasks_index.sh"; tasks_index_upsert old-nw fr-branch=fr/old-nw state=cleanup-pending no-worktree=yes' _ "$SCRIPT_DIR" )
_h_rc=0
_h_out="$( cd "$FIXH" && project_root="$FIXH" bash "$SCRIPT_DIR/promote.sh" --short-title new-nw --size small --no-worktree 2>&1 )" || _h_rc=$?
assert_eq "$_h_rc" "0" "promote --no-worktree 는 정리 대기 행을 진행 중 --no-worktree 로 세지 않는다"

# --- 정리 대기 worktree 안에서 --task 없이 대상을 구하면 다른 작업으로 대체하지 않고 거부한다 (task-resolve-cleanup-pending-target) ---
# 실제 git worktree 가 필요하다(cwd 판정이 fr/<slug> 체크아웃을 확인한다). <live 수>만큼 진행 중 worktree 를 둔다.
_pend_fixture() {  # <dir> <live 수> — <dir>/wt-pend(정리 대기), <dir>/wt-live1.. (진행 중)
  local d="$1" n="$2" i
  git init -q -b main "$d/main" && git -C "$d/main" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
  git -C "$d/main" branch fr/pend && git -C "$d/main" worktree add -q "$d/wt-pend" fr/pend
  mkdir -p "$d/wt-pend/rd-workflow-workspace"
  ( cd "$d/wt-pend" && project_root="$d/wt-pend" bash -c 'source "$1/_tasks_index.sh"
    tasks_index_upsert pend fr-branch=fr/pend worktree-path="$2/wt-pend" state=cleanup-pending' _ "$SCRIPT_DIR" "$d" )
  for ((i = 1; i <= n; i++)); do
    git -C "$d/main" branch "fr/live$i" && git -C "$d/main" worktree add -q "$d/wt-live$i" "fr/live$i"
    mkdir -p "$d/wt-live$i/rd-workflow-workspace"
    ( cd "$d/wt-pend" && project_root="$d/wt-pend" bash -c 'source "$1/_tasks_index.sh"
      tasks_index_upsert "live$3" fr-branch="fr/live$3" worktree-path="$2/wt-live$3"' _ "$SCRIPT_DIR" "$d" "$i" )
  done
}
_pend_resolve() {  # <dir> <op> [task] → "rc=<n> out=<stdout> err=<정리 대기·--task·여러 건 포함 여부>"
  local d="$1" op="$2" task="${3:-}" out err rc=0
  err="$d/err.txt"
  out="$( cd "$d/wt-pend" && project_root="$d/wt-pend" bash -c 'source "$1/_tasks_index.sh"; source "$1/../_task_common.sh"
    task_resolve_target "$2" "$3"' _ "$SCRIPT_DIR" "$op" "$task" 2>"$err" )" || rc=$?
  local flags=""
  grep -q '정리 대기' "$err" && flags+="pending "
  grep -q -- '--task' "$err" && flags+="task-hint "
  grep -q '여러 건' "$err" && flags+="multi "
  printf 'rc=%s out=[%s] err=[%s]' "$rc" "$out" "${flags% }"
}
FIXI1="$TMPDIR_TEST/fix-pend-cwd-1"; mkdir -p "$FIXI1"; _pend_fixture "$FIXI1" 1
assert_eq "$(_pend_resolve "$FIXI1" write)" "rc=1 out=[] err=[pending task-hint]" "I1: 정리 대기 cwd + 진행 중 1건 → write 는 거부하고 다른 작업 경로를 내지 않는다"
assert_eq "$(_pend_resolve "$FIXI1" read)" "rc=1 out=[] err=[pending task-hint]" "I1: 정리 대기 cwd + 진행 중 1건 → read 도 거부한다"
FIXI0="$TMPDIR_TEST/fix-pend-cwd-0"; mkdir -p "$FIXI0"; _pend_fixture "$FIXI0" 0
FIXI2="$TMPDIR_TEST/fix-pend-cwd-2"; mkdir -p "$FIXI2"; _pend_fixture "$FIXI2" 2
assert_eq "$(_pend_resolve "$FIXI0" write)" "rc=1 out=[] err=[pending task-hint]" "I2: 진행 중 0건이어도 자기 자신으로 fallback 하지 않고 정리 대기 거부"
assert_eq "$(_pend_resolve "$FIXI2" read)" "rc=1 out=[] err=[pending task-hint]" "I2: 진행 중 2건이어도 「여러 건」 이 아니라 정리 대기 거부"
assert_eq "$(_pend_resolve "$FIXI1" write live1 | sed "s#$FIXI1#F#")" "rc=0 out=[F/wt-live1] err=[]" "I3: --task 명시는 막지 않는다 (다른 작업 경고 후 진행)"

# --- 기본 체크아웃에서 fr 브랜치 없이 하는 작업(기본 체크아웃 작업)의 대상 선택 (nofr-task-target-resolution) ---
# 기본 체크아웃 main(task-state fr-branch=null, short-title=nfw, status=<status>) 과 진행 중 색인 작업
# live1..N(실제 worktree)을 둔다. live 수 0 이면 빈 색인 파일만 만든다(색인을 써 본 저장소).
_nofr_fixture() {  # <dir> <live 수> <status>
  local d="$1" n="$2" st="$3" i
  git init -q -b main "$d/main" && git -C "$d/main" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
  mkdir -p "$d/main/rd-workflow-workspace/.lifecycle"
  printf 'schema=1\nshort-title=nfw\nstatus=%s\nfr-branch=null\nworktree-path=null\nsource-fr=-\n' "$st" \
    > "$d/main/rd-workflow-workspace/.lifecycle/task-state"
  ( cd "$d/main" && project_root="$d/main" bash -c 'source "$1/_tasks_index.sh"; _tasks_index_ensure >/dev/null' _ "$SCRIPT_DIR" )
  for ((i = 1; i <= n; i++)); do
    git -C "$d/main" branch "fr/live$i" && git -C "$d/main" worktree add -q "$d/wt-live$i" "fr/live$i"
    mkdir -p "$d/wt-live$i/rd-workflow-workspace"
    ( cd "$d/main" && project_root="$d/main" bash -c 'source "$1/_tasks_index.sh"
      tasks_index_upsert "live$3" fr-branch="fr/live$3" worktree-path="$2/wt-live$3"' _ "$SCRIPT_DIR" "$d" "$i" )
  done
}
_nofr_resolve() {  # <dir> <cwd: main|wt-liveN> <op> [task] → "rc=<n> out=<stdout, <dir> 는 F> err=<stderr 표지>"
  local d="$1" at="$2" op="$3" task="${4:-}" out err rc=0
  err="$d/err.txt"
  out="$( cd "$d/$at" && project_root="$d/$at" bash -c 'source "$1/_tasks_index.sh"; source "$1/../_task_common.sh"
    task_resolve_target "$2" "$3"' _ "$SCRIPT_DIR" "$op" "$task" 2>"$err" )" || rc=$?
  local flags=""
  grep -q 'live1' "$err" && flags+="live1 "
  grep -q -- '--task' "$err" && flags+="task-hint "
  grep -q '경고' "$err" && flags+="warn "
  grep -q '(nfw)' "$err" && flags+="cur-nfw "
  printf 'rc=%s out=[%s] err=[%s]' "$rc" "${out//"$d"/F}" "${flags% }"
}
FIXN1="$TMPDIR_TEST/fix-nofr-1"; mkdir -p "$FIXN1"; FIXN1="$(cd "$FIXN1" && pwd -P)"; _nofr_fixture "$FIXN1" 1 "PR 검토 중"
# N1 — 없으면 새는 실수: 색인 1건이 기본 체크아웃 작업을 밀어내는 원래 결함(다른 작업의 Status 가 바뀜).
assert_eq "$(_nofr_resolve "$FIXN1" main write)" "rc=0 out=[F/main] err=[]" "N1: 기본 체크아웃 작업 + 색인 1건 → write 는 기본 체크아웃"
assert_eq "$(_nofr_resolve "$FIXN1" main read)" "rc=0 out=[$(printf 'checkout\tF/main')] err=[]" "N1: 기본 체크아웃 작업 + 색인 1건 → read 는 checkout<TAB>기본 체크아웃"
# N2 — 없으면 새는 실수: 판정을 색인 수 판정 뒤에 두면 2건은 「여러 건」, 0건은 「막음」 으로 끝난다.
FIXN2="$TMPDIR_TEST/fix-nofr-2"; mkdir -p "$FIXN2"; FIXN2="$(cd "$FIXN2" && pwd -P)"; _nofr_fixture "$FIXN2" 2 "PR 검토 중"
FIXN0="$TMPDIR_TEST/fix-nofr-0"; mkdir -p "$FIXN0"; FIXN0="$(cd "$FIXN0" && pwd -P)"; _nofr_fixture "$FIXN0" 0 "PR 검토 중"
assert_eq "$(_nofr_resolve "$FIXN2" main write)" "rc=0 out=[F/main] err=[]" "N2: 기본 체크아웃 작업 + 색인 2건 → write 는 기본 체크아웃(여러 건으로 멈추지 않음)"
assert_eq "$(_nofr_resolve "$FIXN0" main write)" "rc=0 out=[F/main] err=[]" "N2: 기본 체크아웃 작업 + 색인 0건(파일만) → write 는 기본 체크아웃(막지 않음)"
# N3 — 없으면 새는 실수: 끝난 작업의 체크아웃에서 복사한 명령이 다른 작업을 바꿈(목록을 본 뒤 작업이 끝난 경우).
FIXN3="$TMPDIR_TEST/fix-nofr-3"; mkdir -p "$FIXN3"; FIXN3="$(cd "$FIXN3" && pwd -P)"; _nofr_fixture "$FIXN3" 1 "대기 중"
assert_eq "$(_nofr_resolve "$FIXN3" main write)" "rc=1 out=[] err=[live1 task-hint]" "N3: 작업 없는 기본 체크아웃 + 색인 1건 → write 는 자동 선택 없이 목록·--task 안내 후 rc 1"
assert_eq "$(_nofr_resolve "$FIXN3" main read)" "rc=1 out=[] err=[live1 task-hint]" "N3: 작업 없는 기본 체크아웃 + 색인 1건 → read 도 자동 선택 없이 목록·--task 안내 후 rc 1"
assert_eq "$(_nofr_resolve "$FIXN3" main write live1)" "rc=0 out=[F/wt-live1] err=[]" "N3: --task live1 명시 write 는 그 작업"
# N4 — 없으면 새는 실수: D2 를 --task 판정보다 앞에 두면 색인 작업을 명시해도 기본 체크아웃 작업이 바뀐다.
assert_eq "$(_nofr_resolve "$FIXN1" main write live1)" "rc=0 out=[F/wt-live1] err=[live1 warn cur-nfw]" "N4: 기본 체크아웃 작업 위치에서 --task live1 → 그 작업 + 현재 작업(nfw) 경고"
assert_eq "$(_nofr_resolve "$FIXN1" wt-live1 write)" "rc=0 out=[F/wt-live1] err=[]" "N4: 색인 작업 worktree 안에서 대상 없이 write → 그 작업"
# N4b — 없으면 새는 실수: 경고를 이름 비교로 거르면, 기본 체크아웃 작업과 이름이 같은 색인 작업을 --task 로 고를 때
# 경고 없이 다른 worktree 의 Status 가 바뀐다.
FIXN5="$TMPDIR_TEST/fix-nofr-5"; mkdir -p "$FIXN5"; FIXN5="$(cd "$FIXN5" && pwd -P)"; _nofr_fixture "$FIXN5" 1 "PR 검토 중"
printf 'schema=1\nshort-title=live1\nstatus=PR 검토 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\n' \
  > "$FIXN5/main/rd-workflow-workspace/.lifecycle/task-state"
assert_eq "$(_nofr_resolve "$FIXN5" main write live1)" "rc=0 out=[F/wt-live1] err=[live1 warn]" "N4b: 기본 체크아웃 작업과 같은 이름의 --task live1 → 색인 작업 + 경고"

# --- 손상된 대상 worktree task-state 의 복구 안내가 목록 전체를 담는가 ---
# ('실행하고 그대로 검증' 은 rd task set-source-fr 의 복수 positional 지원(T2, 동시
#  진행 중)에 의존하므로, 이 fixture 는 promote 자체가 만드는 **안내 문구**가 모든 FR을
#  담는지만 검증한다 — T2·T3 어느 한쪽만 끝난 상태에서도 T3 자체 결함을 놓치지 않는다.)
FIX14="$TMPDIR_TEST/fix-divergence-multi"
mk_promote_fixture "$FIX14" "-"
touch "$FIX14/rd-workflow-workspace/backlog/items/2026-01-01-second.md"
( cd "$FIX14" && git add -A && git commit -qm "second item" )
FIX14_WT="$TMPDIR_TEST/fix-divergence-multi-wt"
( cd "$FIX14" && project_root="$FIX14" bash "$SCRIPT_DIR/promote.sh" --short-title fix-divmulti --size small \
    --worktree-path "$FIX14_WT" \
    --source-fr "rd-workflow-workspace/backlog/items/2026-01-01-fix.md" \
    --source-fr "rd-workflow-workspace/backlog/items/2026-01-01-second.md" >/dev/null 2>&1 )
rm -f "$FIX14_WT/rd-workflow-workspace/.lifecycle/task-state"
( cd "$FIX14" && git checkout -q main 2>/dev/null || true )
FIX14_ERR="$TMPDIR_TEST/fix-divergence-multi.err"
rc14=0
( cd "$FIX14" && project_root="$FIX14" bash "$SCRIPT_DIR/promote.sh" --short-title fix-divmulti --size small \
    --worktree-path "$FIX14_WT" >/dev/null 2>"$FIX14_ERR" ) || rc14=$?
assert_eq "$rc14" "1" "promote: 대상 worktree task-state 손상 시 exit 1"
# Task 4 재설계 — 이 값 divergence 는 이제 D11 판정 a(워킹트리가 committed 와 다름 —
# 증명 불가)로 흡수된다. 종전에는 promote 가 committed vs 미러 source-fr 를 직접
# 비교해 두 FR 을 모두 담은 positional 복구 명령을 냈지만, 그 비교 로직 자체가 이
# 재설계로 없어졌다.
#
# 이 fixture 는 **파일을 지운(rm -f)** 상태다 — 판정 a 는 삭제와 수정을 구분해
# 안내한다. 이 시나리오에 "커밋한 뒤 재실행하십시오"
# 를 그대로 따르면(git add -A && git commit) **삭제가 그대로 커밋되어 task-state 가
# 영구 유실**된다 — 맞는 복구 명령은 `git checkout -- <path>` 다. 그래서 assert 는
# 느슨한 "커밋" 포함 여부가 아니라 이 시나리오 전용 명령 문자열을 구체적으로 본다
# (느슨한 assert 는 그 오류를 통과시켜 회귀를 가린다).
if grep -q "git checkout -- rd-workflow-workspace/.lifecycle/task-state" "$FIX14_ERR"; then
  PASS=$((PASS+1)); echo "  PASS: promote: 삭제 시나리오(D11-a)는 git checkout -- 를 안내함(커밋 유도로 인한 영구 유실 방지)"
else
  FAIL=$((FAIL+1)); echo "  FAIL: promote: 삭제 시나리오인데 git checkout -- 안내가 없음(삭제를 커밋하라고 유도할 위험)" >&2
  echo "    --- stderr ---" >&2; sed 's/^/    /' "$FIX14_ERR" >&2
fi

# --- '|' 포함 canonical 경로 1건 재지정 → 성공 (단일 값 쓰기 경로 회귀 방지) ---
# source_fr_split 의 fast-path(실존 파일이면 원소 1개로 확정)가 promote 자체의
# idempotent 비교·미러 검증에서도 지켜지는지 — 순진하게 '|' 로 나누면 이 파일 하나가
# 두 항목으로 찢어져 거짓 divergence 가 된다.
FIX15="$TMPDIR_TEST/fix-pipe-path"
mk_promote_fixture "$FIX15" "-"
mkdir -p "$FIX15/rd-workflow-workspace/backlog/items"
touch "$FIX15/rd-workflow-workspace/backlog/items/2026-01-01-a|b.md"
( cd "$FIX15" && git add -A && git commit -qm "pipe-named item" )
( cd "$FIX15" && project_root="$FIX15" bash "$SCRIPT_DIR/promote.sh" --short-title fix-pipe-path --size small --no-worktree \
    --source-fr "rd-workflow-workspace/backlog/items/2026-01-01-a|b.md" >/dev/null 2>&1 )
assert_eq "$(read_fix_source_fr "$FIX15" fix-pipe-path)" "rd-workflow-workspace/backlog/items/2026-01-01-a|b.md" \
  "promote: '|' 포함 canonical 경로 단일값 기록 (분리 없음)"
assert_eq "$(read_fix_mirror_sfr "$FIX15/CURRENT_TASK.md")" "rd-workflow-workspace/backlog/items/2026-01-01-a|b.md" \
  "promote: '|' 포함 경로 미러도 한 줄"
( cd "$FIX15" && git checkout -q main 2>/dev/null || true )
rc15=0
( cd "$FIX15" && project_root="$FIX15" bash "$SCRIPT_DIR/promote.sh" --short-title fix-pipe-path --size small --no-worktree \
    --source-fr "rd-workflow-workspace/backlog/items/2026-01-01-a|b.md" >/dev/null 2>&1 ) || rc15=$?
assert_eq "$rc15" "0" "promote rerun: '|' 포함 단일값 재지정은 성공 (오분리로 인한 거짓 divergence 없음)"
_blk_leave
) >"$_BLK_DIR/psrc2.out" 2>"$_BLK_DIR/psrc2.err" &
_blk_started psrc2
fi

# units2·cleanup 블록이 함께 쓰는 값과 fixture 헬퍼 (부모에 둔다).
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
ARCHIVE_SH="$REPO_ROOT/rd-workflow/scripts/lifecycle/archive.sh"
AUD_REL="rd-workflow-workspace/.lifecycle/review-skip-audit.log"
mk_aud_repo() { # mk_aud_repo <경로> — fr 브랜치 + 로컬 bare remote 를 갖춘 archive 대상
  local r="$1"
  mkdir -p "$r/rd-workflow-workspace/.lifecycle"
  git -C "$r" init -q -b main
  git -C "$r" config user.email t@t; git -C "$r" config user.name t
  printf 'code\n' > "$r/src.txt"
  printf '# Current Task\n\n## Short Title\naudittask\n' > "$r/CURRENT_TASK.md"
  printf 'schema=1\nshort-title=audittask\nstatus=아카이브 보류\nfr-branch=fr/audittask\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=null\n' \
    > "$r/$(dirname "$AUD_REL")/task-state"
  git -C "$r" add -A; git -C "$r" commit -q -m seed
  git -C "$r" switch -q -c fr/audittask
  printf 'work\n' >> "$r/src.txt"
  printf '# Change Request\n' > "$r/REQUEST.md"
  mkdir -p "$r/rd-workflow-workspace/backlog/request-archive"
  printf '# Change Request\n' > "$r/rd-workflow-workspace/backlog/request-archive/2026-01-01-0000-audittask.md"
  git -C "$r" add -A; git -C "$r" commit -q -m "구현"
  git -C "$r" switch -q main
  git init -q --bare "$r.git"
  git -C "$r" remote add origin "$r.git"
  git -C "$r" push -q origin main
}

# 블록 units2 — review-gate·archive precheck·재결속·archive_gate·dry-run·audit·self-review·기본 브랜치·등록 커밋.
# seal 기록 경로 절은 이 블록 안에서 한 번 더 갈라(units2-seal) 나란히 돈다.
if _blk_want units2; then
(
_blk_enter units2
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
echo "== review-gate 헬퍼 (safeguard-review-completion-checks) =="
GUARD_ROOT="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$GUARD_ROOT" && -d "$GUARD_ROOT" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mkdir -p "$GUARD_ROOT/rd-workflow-workspace/handoffs/review_pipeline"
mkdir -p "$GUARD_ROOT/rd-workflow-workspace/.lifecycle"
printf '# Current Task\n\n## Short Title\nmytask\n' > "$GUARD_ROOT/CURRENT_TASK.md"

# mk_session <dirname> <status> <open_issues_line> <short_title>
mk_session() {
  local d="$GUARD_ROOT/rd-workflow-workspace/handoffs/review_pipeline/$1"
  mkdir -p "$d"
  printf '## Status\n%s\n\n## Branch Context\n- short-title: %s\n' "$2" "$4" > "$d/SESSION.md"
  printf '## Open Issues\n%s\n' "$3" > "$d/CHECKPOINT.md"
}

project_root="$GUARD_ROOT"
# v2 2b: task-state 격리 — metadata I/O 테스트의 잔여 상태가 오염되지 않도록 TASK_STATE_PATH 재설정
TASK_STATE_PATH="$GUARD_ROOT/rd-workflow-workspace/.lifecycle/task-state"
# task-state 초기값: 대기 중 (get_current_short_title이 task-state에서 short-title을 읽음)
printf 'schema=1\nshort-title=mytask\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\n' > "$TASK_STATE_PATH"
source "$REPO_ROOT/rd-workflow/scripts/hooks/_guard_common.sh"

assert_eq "$(get_current_short_title)" "mytask" "get_current_short_title — CURRENT_TASK"

# fr-scope: mytask 세션만 반환, 다른 fr 세션 제외
mk_session "20260101_000000_final-diff-review" "closed" "- 없음" "otherfr"
mk_session "20260102_000000_final-diff-review" "closed" "- 없음" "mytask"
assert_eq "$(basename "$(get_latest_diff_review_dir)")" "20260102_000000_final-diff-review" "fr-scope — mytask 세션만"

RP="$GUARD_ROOT/rd-workflow-workspace/handoffs/review_pipeline"
# (a) closed + 없음 → 종결(0)
mk_session "20260103_000000_final-diff-review" "closed" "- 없음" "mytask"
is_review_session_resolved "$RP/20260103_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "0" "resolved — closed + 없음"
# (b) awaiting-user + 없음 → 종결(0)  ※ 운영상 정상 종료 패턴(75%)
mk_session "20260104_000000_final-diff-review" "awaiting-user" "- 없음" "mytask"
is_review_session_resolved "$RP/20260104_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "0" "resolved — awaiting-user + 없음 (정상 종료)"
# (c) awaiting-reviewer (루프 진행 중) → 미종결(1)
mk_session "20260105_000000_final-diff-review" "awaiting-reviewer" "- 없음" "mytask"
is_review_session_resolved "$RP/20260105_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "1" "unresolved — awaiting-reviewer (루프 진행 중)"
# (d) awaiting-user + 실제 이슈 → 미종결(1)
mk_session "20260106_000000_final-diff-review" "awaiting-user" "- 미해결 쟁점" "mytask"
is_review_session_resolved "$RP/20260106_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "1" "unresolved — awaiting-user + 실제 이슈"
# (e) closed (후행 공백) → trim 후 종결(0)
mk_session "20260107_000000_final-diff-review" "closed " "- 없음" "mytask"
is_review_session_resolved "$RP/20260107_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "0" "resolved — 'closed ' trim"
# (f) malformed: CHECKPOINT.md 없음 → fail-closed(1)
mkdir -p "$RP/20260108_000000_final-diff-review"
printf '## Status\nclosed\n\n## Branch Context\n- short-title: mytask\n' > "$RP/20260108_000000_final-diff-review/SESSION.md"
is_review_session_resolved "$RP/20260108_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "1" "fail-closed — CHECKPOINT.md 부재"
# (g) malformed: Open Issues 섹션 없음 → fail-closed(1)
mkdir -p "$RP/20260109_000000_final-diff-review"
printf '## Status\nclosed\n\n## Branch Context\n- short-title: mytask\n' > "$RP/20260109_000000_final-diff-review/SESSION.md"
printf '# Review Checkpoint\n\n## Current Summary\n-\n' > "$RP/20260109_000000_final-diff-review/CHECKPOINT.md"
is_review_session_resolved "$RP/20260109_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "1" "fail-closed — Open Issues 섹션 부재"

# (h)~(q) canonical 마커 계약 (precheck-open-issues-marker) — 별도 short-title(markertask)로
# 격리해 아래 get_latest_diff_review_dir(mytask 최신=20260109) assert에 간섭하지 않는다.
# (h) closed + None (영어 canonical 마커) → 종결(0)
mk_session "20260301_000000_final-diff-review" "closed" "- None" "markertask"
is_review_session_resolved "$RP/20260301_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "0" "resolved — closed + None (영어 마커)"
# (i) closed + None. (후행 마침표 — 실제 관측된 거짓 양성 사례) → 종결(0)
mk_session "20260302_000000_final-diff-review" "closed" "- None." "markertask"
is_review_session_resolved "$RP/20260302_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "0" "resolved — closed + None. (후행 마침표)"
# (j) closed + 없음. (한국어 + 후행 마침표) → 종결(0)
mk_session "20260303_000000_final-diff-review" "closed" "- 없음." "markertask"
is_review_session_resolved "$RP/20260303_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "0" "resolved — closed + 없음. (후행 마침표)"
# (k) closed + 비마커 산문 → 미종결(1) (fail-closed)
mk_session "20260304_000000_final-diff-review" "closed" "- no issues" "markertask"
is_review_session_resolved "$RP/20260304_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "1" "unresolved — 비마커 산문 (no issues)"
# (l) closed + 마커 뒤 후행 텍스트 → 미종결(1) (라인 전체 매칭, fail-closed 강화)
mk_session "20260305_000000_final-diff-review" "closed" "- 없음 (단, 후속 확인 필요)" "markertask"
is_review_session_resolved "$RP/20260305_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "1" "unresolved — 마커 뒤 후행 텍스트"
# (m) closed + 빈 섹션 (내용 라인 없음) → 미종결(1) (마커 존재 요구)
mk_session "20260306_000000_final-diff-review" "closed" "" "markertask"
is_review_session_resolved "$RP/20260306_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "1" "unresolved — 빈 Open Issues 섹션 (마커 부재)"
# (n) closed + HTML 주석만 → 미종결(1) (주석은 무시, 마커 부재)
mk_session "20260307_000000_final-diff-review" "closed" "<!-- 규약 주석 -->" "markertask"
is_review_session_resolved "$RP/20260307_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "1" "unresolved — 주석만 있는 섹션 (마커 부재)"
# (o) closed + 비-bullet 산문 (dash 없는 None) → 미종결(1)
mk_session "20260308_000000_final-diff-review" "closed" "None" "markertask"
is_review_session_resolved "$RP/20260308_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "1" "unresolved — 비-bullet 산문 (None)"
# (p) closed + 마커와 실제 이슈 혼재 → 미종결(1)
mk_session "20260309_000000_final-diff-review" "closed" "$(printf -- '- 없음\n- 실제 이슈')" "markertask"
is_review_session_resolved "$RP/20260309_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "1" "unresolved — 마커와 실제 이슈 혼재"
# (q) closed + 규약 주석 + 마커 (신규 템플릿 정상 종결 형태) → 종결(0)
mk_session "20260310_000000_final-diff-review" "closed" "$(printf -- '<!-- 규약 주석 -->\n- 없음')" "markertask"
is_review_session_resolved "$RP/20260310_000000_final-diff-review" && rc=0 || rc=1
assert_eq "$rc" "0" "resolved — 규약 주석 + 마커 (신규 템플릿 형태)"

# (r)~(ae) 종결 경위 산문 허용 (review-closure-parser-and-delegation)
# 판정 축은 라인의 순서가 아니라 구조다 — 리스트 항목 / 마커에 이어지는 줄 / 독립 문단.
# 사유는 RD_REVIEW_UNRESOLVED_REASON 으로 전달되며, 구현 전에는 미정의이므로
# ${VAR-<unset>} 로 읽는다 — 콜론 없는 형태라야 set -u 의 미정의 접근을 막으면서
# 정의된 빈 문자열(성공 시의 값)은 그대로 보존한다. `:-` 를 쓰면 성공 케이스가
# <unset> 으로 바뀌어 올바른 구현에서도 실패한다.
oi_seq=0
oi_case() { # oi_case <want_rc> <want_reason> <open_issues 본문> <desc> [status]
  local want_rc="$1" want_reason="$2" body="$3" desc="$4" st="${5:-closed}" d rc
  oi_seq=$((oi_seq+1))
  d="$(printf '204101%02d_000000_final-diff-review' "$oi_seq")"
  mk_session "$d" "$st" "$body" "markertask"
  is_review_session_resolved "$RP/$d" && rc=0 || rc=1
  assert_eq "$rc" "$want_rc" "$desc"
  assert_eq "${RD_REVIEW_UNRESOLVED_REASON-<unset>}" "$want_reason" "$desc — 사유"
}

# 완화되는 형태 — 이번 변경의 목적. 회귀하면 기능이 없는 것과 같다.
oi_case 0 "" "$(printf -- '- 없음\n\n리뷰어 턴이 없습니다. 어댑터 장애로 사용자가\n대체 인정해 종결했습니다.')" \
  "resolved — 마커 + 빈 줄 + 경위 문단"
oi_case 0 "" "$(printf -- '- 없음\n\n사용자 대체 인정으로 종결했습니다.')" \
  "resolved — awaiting-user + 경위 문단" "awaiting-user"

# 마커와 이의가 공존하면 순서를 가리지 않고 미종결이다.
oi_case 1 "open-issues-unresolved:- [ ] 잔여 한계 3건 미반영" \
  "$(printf -- '- 없음\n- [ ] 잔여 한계 3건 미반영')" "unresolved — 마커 다음 체크박스 이의"
oi_case 1 "open-issues-unresolved:- [ ] 잔여 한계 3건 미반영" \
  "$(printf -- '- [ ] 잔여 한계 3건 미반영\n- 없음')" "unresolved — 체크박스 이의 다음 마커"

# 리스트 표기 다섯 가지를 각각 확인한다. **빈 줄 뒤에** 두는 것이 핵심이다 —
# 마커 바로 다음 줄에 두면 리스트 인식이 깨져도 '마커에 이어지는 줄' 로 거부되어
# 표기 누락 회귀가 가려진다.
oi_case 1 "open-issues-unresolved:1) Linux 검증 실패 미해결" \
  "$(printf -- '- 없음\n\n1) Linux 검증 실패 미해결')" "unresolved — 빈 줄 뒤 '1)' 이의"
oi_case 1 "open-issues-unresolved:2. 잔여 이의 있음" \
  "$(printf -- '- 없음\n\n2. 잔여 이의 있음')" "unresolved — 빈 줄 뒤 '2.' 이의"
oi_case 1 "open-issues-unresolved:* 잔여 이의 있음" \
  "$(printf -- '- 없음\n\n* 잔여 이의 있음')" "unresolved — 빈 줄 뒤 '*' 이의"
oi_case 1 "open-issues-unresolved:+ 잔여 이의 있음" \
  "$(printf -- '- 없음\n\n+ 잔여 이의 있음')" "unresolved — 빈 줄 뒤 '+' 이의"

# 마커에 이어지는 줄 — 들여쓰기 유무 둘 다.
oi_case 1 "open-issues-marker-continued:  단, Linux 검증 실패는 미해결입니다" \
  "$(printf -- '- 없음\n  단, Linux 검증 실패는 미해결입니다')" "unresolved — 마커에 이어지는 줄 (들여쓰기)"
oi_case 1 "open-issues-marker-continued:단, Linux 검증 실패는 미해결입니다" \
  "$(printf -- '- 없음\n단, Linux 검증 실패는 미해결입니다')" "unresolved — 마커에 이어지는 줄 (들여쓰기 없음)"

# 마커 앞 산문 — 빈 줄 유무 둘 다.
oi_case 1 "open-issues-prose-before-marker:Linux 검증 실패는 아직 미해결입니다." \
  "$(printf -- 'Linux 검증 실패는 아직 미해결입니다.\n- 없음')" "unresolved — 마커 앞 산문 (빈 줄 없음)"
oi_case 1 "open-issues-prose-before-marker:Linux 검증 실패는 아직 미해결입니다." \
  "$(printf -- 'Linux 검증 실패는 아직 미해결입니다.\n\n- 없음')" "unresolved — 마커 앞 산문 (빈 줄 있음)"

# 마커 문법을 넓히지 않았음을 고정한다 — 셋 다 현행에서도 미종결이다.
oi_case 1 "open-issues-prose-before-marker:-없음" "-없음" \
  "unresolved — 기호 뒤 공백 없는 마커 (현행 유지)"
oi_case 1 "open-issues-unresolved:- 없음。" "- 없음。" \
  "unresolved — 전각 마침표 마커 (현행 유지)"

# (af) 판정 프로그램 부재 → 미종결(1) + parser-missing 사유.
# 「미해결 이슈가 있음」과 구별해야 한다 — 이 파일을 빠뜨린 fixture 에서 판정이 조용히
# 미종결로 떨어지면, 「미종결이면 통과」인 archive gate 가 검사 없이 지나간다.
PM_DIR="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
mkdir -p "$PM_DIR/hooks" "$PM_DIR/sess"
cp "$REPO_ROOT/rd-workflow/scripts/hooks/_guard_common.sh" "$REPO_ROOT/rd-workflow/scripts/hooks/_hook_input.sh" "$PM_DIR/hooks/"
cp "$REPO_ROOT/rd-workflow/scripts/_state_common.sh" "$PM_DIR/"
printf '## Status\nclosed\n' > "$PM_DIR/sess/SESSION.md"
printf '## Open Issues\n- 없음\n' > "$PM_DIR/sess/CHECKPOINT.md"
PM_OUT="$(
  project_root="$PM_DIR" bash -c '
    source "$1/hooks/_guard_common.sh"
    is_review_session_resolved "$1/sess" && echo "rc=0" || echo "rc=1 reason=$RD_REVIEW_UNRESOLVED_REASON"
  ' _ "$PM_DIR" 2>/dev/null
)"
case "$PM_OUT" in
  "rc=1 reason=parser-missing:"*) assert_eq "ok" "ok" "parser-missing — awk 부재는 미해결과 구별된다" ;;
  *) assert_eq "$PM_OUT" "rc=1 reason=parser-missing:<경로>" "parser-missing — awk 부재는 미해결과 구별된다" ;;
esac
rm -r "$PM_DIR"

# fr 세션 부재 시 빈 값 (다른 fr만 존재)
printf '# Current Task\n\n## Short Title\nlonelytask\n' > "$GUARD_ROOT/CURRENT_TASK.md"
# v2 2b: task-state도 함께 업데이트 (get_current_short_title이 task-state에서 읽음)
printf 'schema=1\nshort-title=lonelytask\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\n' > "$TASK_STATE_PATH"
assert_eq "$(get_latest_diff_review_dir)" "" "fr-scope — 현재 fr 세션 없으면 빈 값"
printf '# Current Task\n\n## Short Title\nmytask\n' > "$GUARD_ROOT/CURRENT_TASK.md"
printf 'schema=1\nshort-title=mytask\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\n' > "$TASK_STATE_PATH"

# malformed 세션은 short-title 미상 → fr-scope 후보 제외 (legacy/unscoped 통과, 3d 오발화 방지)
mkdir -p "$RP/20260110_000000_final-diff-review"
mkdir -p "$RP/20260111_000000_final-diff-review"
printf '## Status\nclosed\n' > "$RP/20260111_000000_final-diff-review/SESSION.md"
assert_eq "$(basename "$(get_latest_diff_review_dir)")" "20260109_000000_final-diff-review" "malformed 제외 — short-title 매칭 세션만 반환"
printf '# Current Task\n\n## Short Title\nzzz\n' > "$GUARD_ROOT/CURRENT_TASK.md"
printf 'schema=1\nshort-title=zzz\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\n' > "$TASK_STATE_PATH"
assert_eq "$(get_latest_diff_review_dir)" "" "malformed-only → 빈 값 (unscoped 통과, 오발화 방지)"
printf '# Current Task\n\n## Short Title\nmytask\n' > "$GUARD_ROOT/CURRENT_TASK.md"
printf 'schema=1\nshort-title=mytask\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\n' > "$TASK_STATE_PATH"

# archive_review_precheck (3c)
PRECHECK_AUDIT="$GUARD_ROOT/rd-workflow-workspace/.lifecycle/review-skip-audit.log"
rm -f "$PRECHECK_AUDIT"
printf '# Current Task\n\n## Short Title\nlonelytask\n' > "$GUARD_ROOT/CURRENT_TASK.md"
printf 'schema=1\nshort-title=lonelytask\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\n' > "$TASK_STATE_PATH"
archive_review_precheck "0" "" "lonelytask" "$PRECHECK_AUDIT" 2>/dev/null && rc=0 || rc=1
assert_eq "$rc" "1" "precheck — 미종결 + force-skip 아님 → 차단"
archive_review_precheck "1" "" "lonelytask" "$PRECHECK_AUDIT" 2>/dev/null && rc=0 || rc=1
assert_eq "$rc" "1" "precheck — force-skip + 사유 누락 → 차단"
archive_review_precheck "1" "긴급 핫픽스" "lonelytask" "$PRECHECK_AUDIT" 2>/dev/null && rc=0 || rc=1
assert_eq "$rc" "0" "precheck — force-skip + 사유 → 통과"
assert_eq "$(awk -F' \\| ' 'END{print $2}' "$PRECHECK_AUDIT")" "lonelytask" "precheck — audit slug 기록"
assert_eq "$(awk -F' \\| ' 'END{print $3}' "$PRECHECK_AUDIT")" "긴급 핫픽스" "precheck — audit 사유 기록"
printf '# Current Task\n\n## Short Title\nmytask\n' > "$GUARD_ROOT/CURRENT_TASK.md"
printf 'schema=1\nshort-title=mytask\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\n' > "$TASK_STATE_PATH"
# 종결 세션이 있어도 **마커가 없으면 차단**입니다 (change spec §3.3, AC 11).
# 종전 계약은 `handoffs/` 의 최신 종결 세션을 찾아 통과시켰고, 여기가 그것을 단언하던
# 자리입니다. consumer 가 마커 하나만 읽도록 전면 교체됐으므로 기대값을 뒤집습니다 —
# 이 단언이 없으면 "세션만 종결하면 발행된다" 는 옛 경로가 되살아나도 아무도 모릅니다.
mk_session "20260120_000000_final-diff-review" "closed" "- 없음" "mytask"   # 최신 종결 mytask 세션
archive_review_precheck "0" "" "mytask" "$PRECHECK_AUDIT" 2>/dev/null && rc=0 || rc=1
assert_eq "$rc" "1" "precheck — 종결 세션만 있고 마커 없음 → 차단 (세션 종결성만으로 통과하지 않는다)"

# === archive precheck 권위 tree (change spec §3.3.1) ===
#
# 이 블록은 종전의 「fr tip 세션 가시성」·「fr-branch identity 매칭」 두 블록을 대체합니다.
# 그 두 블록은 precheck 가 `handoffs/` 의 세션을 찾아 종결성을 판정하던 계약을 단언했는데,
# consumer 가 **마커 한 파일**만 읽도록 전면 교체되어(AC 11) 그 판정 경로 자체가 없어졌습니다.
# 남겨 두면 통과하더라도 없는 동작을 증명하게 되므로, 같은 실수(=main 워킹트리에 마커가
# 없다고 표준 흐름이 막히는 것)를 새 계약 위에서 잡는 케이스로 다시 씁니다.
echo "== archive precheck 권위 tree (fr tip 커밋 마커) =="
FT_REPO="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$FT_REPO" && -d "$FT_REPO" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
FT_REPO="$(cd "$FT_REPO" && pwd -P)"
git -C "$FT_REPO" init -q -b main
git -C "$FT_REPO" config user.email t@t && git -C "$FT_REPO" config user.name t
mkdir -p "$FT_REPO/rd-workflow-workspace/.lifecycle/review-seals"
printf '# Current Task\n\n## Short Title\n-\n' > "$FT_REPO/CURRENT_TASK.md"
printf 'schema=1\nshort-title=fttask\nstatus=구현 중\nfr-branch=fr/fttask\nworktree-path=null\nsource-fr=-\ncreated-at=2026-07-05-0000\n' \
  > "$FT_REPO/rd-workflow-workspace/.lifecycle/task-state"
printf 'code\n' > "$FT_REPO/src.txt"
git -C "$FT_REPO" add -A && git -C "$FT_REPO" commit -q -m seed

FT_SID="20260906_000000_final-diff-review"
FT_TS="$FT_REPO/rd-workflow-workspace/.lifecycle/task-state"
FT_SEAL="$FT_REPO/rd-workflow-workspace/.lifecycle/review-seals/${FT_SID}.seal"
# ft_write_seal <파일> <tree-hash> — 마커 10필드. rd-version 은 fixture 에 VERSION 이 없어
# `_rd_version` 이 내는 값과 같은 `unknown` 을 씁니다 (다르면 경고만 나므로 판정과 무관).
ft_write_seal() {
  # `git switch` 는 추적 파일이 사라지면 빈 디렉터리를 함께 정리하므로 매번 만듭니다.
  mkdir -p "$(dirname "$1")"
  printf 'schema=1\nsession-id=%s\nreview-type=diff-review\ntree-hash=%s\nhead=%s\nbranch-mode=fr\nfr-branch=fr/fttask\nrd-version=unknown\nverified=yes\nsealed-at=2026-09-06-0000\n' \
    "$FT_SID" "$2" "$(git -C "$FT_REPO" rev-parse HEAD)" > "$1"
}
ft_precheck() {  # ft_precheck <force_skip> <reason> <audit> [fr_ref] — rc 를 stdout 에 낸다
  local _rc=0
  ( project_root="$FT_REPO"; TASK_STATE_PATH="$FT_TS"; \
    archive_review_precheck "$1" "$2" "fttask" "$3" "${4-}" ) >/dev/null 2>&1 || _rc=1
  printf '%s' "$_rc"
}

# fr 브랜치: 작업 커밋 → 그 커밋의 보호 트리 해시로 마커 작성 → 포인터·마커 커밋.
# 마커와 포인터는 둘 다 §2.1 의 기록 경로라 커밋해도 보호 트리 해시가 변하지 않습니다 —
# 그래서 「seal → 상태 전이 → 기록 커밋」 순서가 자기 차단을 일으키지 않습니다 (§4.2).
git -C "$FT_REPO" switch -q -c fr/fttask
printf 'work\n' >> "$FT_REPO/src.txt"
git -C "$FT_REPO" add -A && git -C "$FT_REPO" commit -q -m "구현"
FT_HASH="$( ( project_root="$FT_REPO"; rd_protected_tree_hash "fr/fttask" ) )"
ft_write_seal "$FT_SEAL" "$FT_HASH"
printf 'review-session=%s\n' "$FT_SID" >> "$FT_TS"
git -C "$FT_REPO" add -A && git -C "$FT_REPO" commit -q -m "기록 커밋 (포인터 + 마커)"
git -C "$FT_REPO" switch -q main

# Case A (핵심 회귀): 기본 브랜치 워킹트리에는 포인터도 마커도 없지만 fr tip 에 있으면 통과.
# 「fr 브랜치에 커밋 → 기본 브랜치로 switch → archive.sh」 표준 흐름이 이 케이스입니다.
[[ -e "$FT_SEAL" ]] && rc=0 || rc=1
assert_eq "$rc" "1" "권위 tree — 기본 브랜치 워킹트리에 마커 없음(sanity)"
assert_eq "$(ft_precheck 0 "" "$FT_REPO/rd-workflow-workspace/.lifecycle/review-skip-audit.log" "fr/fttask")" "0" \
  "권위 tree — fr tip 의 포인터+마커로 통과 (main 워킹트리 비의존)"

# Case B: 기본 브랜치 워킹트리에 **stale 마커**가 있어도 판정은 fr tip 을 봅니다 → 통과 유지.
ft_write_seal "$FT_SEAL" "0000000000000000000000000000000000000000"
assert_eq "$(ft_precheck 0 "" "$FT_REPO/rd-workflow-workspace/.lifecycle/review-skip-audit.log" "fr/fttask")" "0" \
  "권위 tree — 워킹트리의 stale 마커가 fr tip 판정을 오염시키지 않음"

# Case C (권위 tree 음성): 마커를 fr tip 에서 지우고 워킹트리에만 두면 통과하지 못합니다.
# 「워킹트리에 seal 만 만들고 커밋하지 않은」 상태이며, 여기서 통과하면 마커는 증명이
# 아니라 실행 시점의 로컬 파일이 됩니다.
rm -f "$FT_SEAL"   # 워킹트리의 stale 마커를 치워야 fr 브랜치 체크아웃이 덮어쓰지 않습니다
git -C "$FT_REPO" switch -q fr/fttask
git -C "$FT_REPO" rm -q "rd-workflow-workspace/.lifecycle/review-seals/${FT_SID}.seal"
git -C "$FT_REPO" commit -q -m "마커 제거 (음성 케이스)"
git -C "$FT_REPO" switch -q main
ft_write_seal "$FT_SEAL" "$FT_HASH"   # 워킹트리에만 유효한 마커
assert_eq "$(ft_precheck 0 "" "$FT_REPO/rd-workflow-workspace/.lifecycle/review-skip-audit.log" "fr/fttask")" "1" \
  "권위 tree — 워킹트리에만 있는 마커로는 통과 못 함"

# Case D: 지정된 fr 브랜치의 ref 가 없으면 판정 대상이 없으므로 차단 (§3.3.1).
assert_eq "$(ft_precheck 0 "" "$FT_REPO/rd-workflow-workspace/.lifecycle/review-skip-audit.log" "fr/nonexistent")" "1" \
  "권위 tree — fr ref 부재 → 판정 대상 없음으로 차단"

# Case E (audit 정규화 회귀): 마커 무효 + force-skip + 사유 → 통과하되, audit 의 세션참조는
# temp 절대경로가 아니라 repo-상대 **마커** 경로여야 합니다.
FT_AUDIT2="$FT_REPO/rd-workflow-workspace/.lifecycle/audit2.log"
assert_eq "$(ft_precheck 1 "긴급 사유" "$FT_AUDIT2" "fr/fttask")" "0" "권위 tree — force-skip + 사유 → 통과"
assert_eq "$(awk -F' \\| ' 'END{print $4}' "$FT_AUDIT2")" \
  "rd-workflow-workspace/.lifecycle/review-seals/${FT_SID}.seal" \
  "권위 tree — audit 세션참조가 repo-상대 마커 경로"
# Case F (FR no-worktree-publish-run-ff-misjudge): --no-worktree 작업의 기본 체크아웃처럼 판정하는 체크아웃이 fr 브랜치
# 자신이면 병합할 기본 브랜치가 없습니다. seal 판정·우회보다 먼저 막고, 기본 브랜치로 돌아가 --task 로 다시 부르라고 알립니다.
# 없으면 새는 실수: 유효한 한정 해시 마커가 「fast-forward 병합 — main 의 병합을 되돌리라」 와 --force-skip-review-check
# 안내로 막히고, 그 우회를 따르면 로컬 기본 브랜치는 그대로인 채 병합 없이 fr 끝이 원격 기본 브랜치로 push 됩니다.
rm -f "$FT_SEAL"
git -C "$FT_REPO" switch -q fr/fttask
FT_FRC="$( ( project_root="$FT_REPO"; cd "$FT_REPO"; rd_fr_changes_hash fr/fttask ) )"
ft_write_seal "$FT_SEAL" "$FT_HASH"
printf 'fr-changes-hash=%s\n' "$FT_FRC" >> "$FT_SEAL"
git -C "$FT_REPO" add "$FT_SEAL" && git -C "$FT_REPO" commit -q -m "한정 해시 마커"
FT_AUDIT3="$FT_REPO/rd-workflow-workspace/.lifecycle/audit3.log"
for _ft_fs in 0 1; do
  _ft_rc=0
  _ft_err="$( ( cd "$FT_REPO"; project_root="$FT_REPO"; TASK_STATE_PATH="$FT_TS"; \
    archive_review_precheck "$_ft_fs" "긴급 사유" "fttask" "$FT_AUDIT3" "fr/fttask" ) 2>&1 >/dev/null )" || _ft_rc=1
  assert_eq "$_ft_rc" "1" "권위 tree — 체크아웃이 fr 브랜치 자신(force-skip=$_ft_fs) → 차단"
  case "$_ft_err" in *"(git switch main)"*"--task fttask"*) _ft_ok=0 ;; *) _ft_ok=1 ;; esac
  assert_eq "$_ft_ok" "0" "권위 tree — 체크아웃이 fr 브랜치 자신(force-skip=$_ft_fs) → 기본 브랜치로 돌아가 --task 로 다시 실행하라고 안내"
  case "$_ft_err" in *"--force-skip-review-check"*|*"fast-forward"*) _ft_ok=1 ;; *) _ft_ok=0 ;; esac
  assert_eq "$_ft_ok" "0" "권위 tree — 체크아웃이 fr 브랜치 자신(force-skip=$_ft_fs) → 리뷰 우회·fast-forward 안내 없음"
done
[[ -e "$FT_AUDIT3" ]] && _ft_ok=1 || _ft_ok=0
assert_eq "$_ft_ok" "0" "권위 tree — 체크아웃이 fr 브랜치 자신 → 우회 사유를 남기지 않음(우회하지 않음)"
# 같은 마커를 기본 브랜치에서 판정하면 통과합니다 — 위 차단이 마커 탓이 아니라 체크아웃 배치 탓임을 확인합니다.
git -C "$FT_REPO" switch -q main
assert_eq "$(ft_precheck 0 "" "$FT_REPO/rd-workflow-workspace/.lifecycle/review-skip-audit.log" "fr/fttask")" "0" \
  "권위 tree — 같은 한정 해시 마커를 기본 브랜치 체크아웃에서 판정하면 통과"
rm -rf "$FT_REPO"

# === 발행 직전 재결속 (no-fr) — precheck 승인 해시 ↔ PUBLISH_OID ===
#
# no-fr 은 fr 의 기준선(= fr tip 을 들여온 merge) 에 대응물이 없어
# `archive_extra_commits_check`·`archive_publish_content_check` 를 건너뜁니다. 그래서
# precheck 통과 뒤 metadata cleanup commit 이 붙는 사이에 보호 경로를 바꾼 커밋이 HEAD 를
# 전진시키면, tag/push 가 잘 결속된 `PUBLISH_OID` 그 자체가 미검토 코드를 담습니다.
# 이 블록은 그 창이 닫혀 있는지를 봅니다. fixture 는 git 로컬 연산 몇 번이라 1초 미만입니다.
echo "== 발행 직전 재결속 (no-fr) =="
RB_REPO="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$RB_REPO" && -d "$RB_REPO" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
RB_REPO="$(cd "$RB_REPO" && pwd -P)"
git -C "$RB_REPO" init -q -b main
git -C "$RB_REPO" config user.email t@t && git -C "$RB_REPO" config user.name t
mkdir -p "$RB_REPO/rd-workflow-workspace/.lifecycle/review-seals" "$RB_REPO/rd-workflow-workspace/backlog"
printf '# Current Task\n\n## Short Title\n-\n' > "$RB_REPO/CURRENT_TASK.md"
printf 'code\n' > "$RB_REPO/src.txt"
git -C "$RB_REPO" add -A && git -C "$RB_REPO" commit -q -m seed

RB_SID="20260906_010000_final-diff-review"
RB_TS="$RB_REPO/rd-workflow-workspace/.lifecycle/task-state"
RB_SEAL="$RB_REPO/rd-workflow-workspace/.lifecycle/review-seals/${RB_SID}.seal"
# 구현 커밋 → 그 트리로 마커 작성 → 포인터+마커 기록 커밋 (기록 경로라 보호 해시 불변).
printf 'work\n' >> "$RB_REPO/src.txt"
git -C "$RB_REPO" add -A && git -C "$RB_REPO" commit -q -m "구현"
RB_HASH="$( ( project_root="$RB_REPO"; rd_protected_tree_hash "HEAD" ) )"
printf 'schema=1\nsession-id=%s\nreview-type=diff-review\ntree-hash=%s\nhead=%s\nbranch-mode=no-fr\nfr-branch=null\nrd-version=unknown\nverified=yes\nsealed-at=2026-09-06-0100\n' \
  "$RB_SID" "$RB_HASH" "$(git -C "$RB_REPO" rev-parse HEAD)" > "$RB_SEAL"
printf 'schema=1\nshort-title=rbtask\nstatus=구현 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\ncreated-at=2026-09-06-0000\nreview-session=%s\n' \
  "$RB_SID" > "$RB_TS"
git -C "$RB_REPO" add -A && git -C "$RB_REPO" commit -q -m "기록 커밋 (포인터 + 마커)"

# precheck 를 **현재 셸에서** 돌립니다 — 승인 해시가 전역으로 나오는지가 검사 대상이라
# 서브셸로 감싸면 그 전달 자체를 확인할 수 없습니다.
_rb_saved_root="${project_root:-}"; _rb_saved_ts="${TASK_STATE_PATH:-}"
project_root="$RB_REPO"; TASK_STATE_PATH="$RB_TS"
_rb_rc=0
archive_review_precheck 0 "" "rbtask" "$RB_REPO/rd-workflow-workspace/.lifecycle/review-skip-audit.log" "null" \
  >/dev/null 2>&1 || _rb_rc=1
assert_eq "$_rb_rc" "0" "재결속 — no-fr precheck 통과 (sanity)"
assert_eq "$RD_ARCHIVE_REVIEWED_TREE_HASH" "$RB_HASH" "재결속 — precheck 가 승인한 보호 트리 해시를 밖으로 노출"
RB_APPROVED="$RD_ARCHIVE_REVIEWED_TREE_HASH"

# 정상 경로: cleanup commit 처럼 **기록 경로만** 바뀐 채 HEAD 가 전진하면 그대로 통과.
# 이 케이스가 없으면 아래 차단 케이스가 "무엇이든 다 막는다" 로도 통과합니다.
printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\ncreated-at=2026-09-06-0000\n' > "$RB_TS"
git -C "$RB_REPO" add -A && git -C "$RB_REPO" commit -q -m "chore(lifecycle): metadata 정리"
_rb_rc=0
archive_publish_rebind_check "$RB_APPROVED" "$(git -C "$RB_REPO" rev-parse HEAD)" >/dev/null 2>&1 || _rb_rc=$?
assert_eq "$_rb_rc" "0" "재결속 — 기록 경로만 바뀐 cleanup commit 은 통과"

# 회귀 케이스: precheck 이후 보호 경로를 바꾼 커밋이 HEAD 를 전진시키면 tag/push 전에 차단.
printf 'sneaky\n' >> "$RB_REPO/src.txt"
git -C "$RB_REPO" add -A && git -C "$RB_REPO" commit -q -m "다른 프로세스의 보호 경로 커밋"
_rb_rc=0
archive_publish_rebind_check "$RB_APPROVED" "$(git -C "$RB_REPO" rev-parse HEAD)" >/dev/null 2>&1 || _rb_rc=$?
assert_eq "$_rb_rc" "1" "재결속 — precheck 이후 보호 경로 커밋이 얹히면 차단"

# fail-closed: 판정에 필요한 값이 없거나 해시를 못 구하면 통과가 아니라 판정 불가(rc 2).
_rb_rc=0
archive_publish_rebind_check "" "$(git -C "$RB_REPO" rev-parse HEAD)" >/dev/null 2>&1 || _rb_rc=$?
assert_eq "$_rb_rc" "2" "재결속 — 승인 해시 부재는 통과가 아니라 판정 불가"
_rb_rc=0
archive_publish_rebind_check "$RB_APPROVED" "refs/heads/does-not-exist" >/dev/null 2>&1 || _rb_rc=$?
assert_eq "$_rb_rc" "2" "재결속 — 발행 대상 해시 계산 실패는 판정 불가"

project_root="$_rb_saved_root"; TASK_STATE_PATH="$_rb_saved_ts"
rm -rf "$RB_REPO"

echo "== archive_gate hook exit code =="
AG_REPO="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$AG_REPO" && -d "$AG_REPO" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mkdir -p "$AG_REPO/rd-workflow/scripts/hooks" "$AG_REPO/rd-workflow/scripts" "$AG_REPO/rd-workflow-workspace/handoffs/review_pipeline" "$AG_REPO/rd-workflow-workspace/backlog/items"
cp "$REPO_ROOT/rd-workflow/scripts/hooks/_guard_common.sh" "$REPO_ROOT/rd-workflow/scripts/hooks/_hook_input.sh" "$AG_REPO/rd-workflow/scripts/hooks/"
# 판정 규칙이 담긴 awk 도 함께 복사한다. 누락하면 fixture 안의 판정이 항상 실패해
# 종결 세션을 전제로 한 케이스가 게이트에 도달하지 못한 채 통과한다.
cp "$REPO_ROOT/rd-workflow/scripts/hooks/_open_issues.awk" "$AG_REPO/rd-workflow/scripts/hooks/"
cp "$REPO_ROOT/rd-workflow/scripts/hooks/pre_commit_archive_gate.sh" "$AG_REPO/rd-workflow/scripts/hooks/"
# _guard_common.sh가 상위 디렉토리의 _state_common.sh를 source하므로 함께 복사 (v2 2b)
cp "$REPO_ROOT/rd-workflow/scripts/_state_common.sh" "$AG_REPO/rd-workflow/scripts/"
cp "$REPO_ROOT/rd-workflow/scripts/_fr_status.sh" "$AG_REPO/rd-workflow/scripts/"
# 이 fixture 는 pre_commit_archive_gate.sh 를 실행하므로 hook 입력 바이너리도 함께 둔다. 없으면 가드가 꺼져 차단 케이스가 통과(0)한다.
cp "$REPO_ROOT/rd-workflow/scripts/_rd_core_common.sh" "$AG_REPO/rd-workflow/scripts/"
cp -R "$REPO_ROOT/rd-workflow/scripts/rd-core-bin" "$AG_REPO/rd-workflow/scripts/rd-core-bin"
printf '# Current Task\n\n## Short Title\nagtask\n' > "$AG_REPO/CURRENT_TASK.md"
printf '# Change Request\n\n## Source FR\n2026-05-15-agtask\n' > "$AG_REPO/REQUEST.md"
printf '# agtask\n- status: idea\n' > "$AG_REPO/rd-workflow-workspace/backlog/items/2026-05-15-agtask.md"
ag_mk_session() {
  local d="$AG_REPO/rd-workflow-workspace/handoffs/review_pipeline/$1"; mkdir -p "$d"
  printf '## Status\n%s\n\n## Branch Context\n- short-title: %s\n' "$2" "$4" > "$d/SESSION.md"
  printf '## Open Issues\n%s\n' "$3" > "$d/CHECKPOINT.md"
}
run_ag() {
  printf '%s' '{"tool_input":{"command":"git commit -m x"}}' \
    | bash "$AG_REPO/rd-workflow/scripts/hooks/pre_commit_archive_gate.sh" >/dev/null 2>&1; echo $?
}
ag_mk_session "20260301_000000_final-diff-review" "closed" "- 없음" "agtask"
touch "$AG_REPO/.autopilot_active"
assert_eq "$(run_ag)" "2" "archive_gate — autopilot active + 종결 + FR not done → 차단"
rm -f "$AG_REPO/.autopilot_active"
printf '# agtask\n- status: done\n' > "$AG_REPO/rd-workflow-workspace/backlog/items/2026-05-15-agtask.md"
assert_eq "$(run_ag)" "0" "archive_gate — FR done → 통과"
rm -rf "$AG_REPO"

echo "== archive.sh dry-run 비파괴성 (precheck 배치) =="
# review precheck(audit write 가능)는 dry-run exit 뒤에 있어야 dry-run --force-skip-review-check 가 audit log를 오염시키지 않는다.
dry_ln="$(grep -n 'DRY_RUN.*-eq 1' "$ARCHIVE_SH" | head -1 | cut -d: -f1)"
pc_ln="$(grep -n 'archive_review_precheck "' "$ARCHIVE_SH" | head -1 | cut -d: -f1)"
if [[ -n "$dry_ln" && -n "$pc_ln" && "$pc_ln" -gt "$dry_ln" ]]; then
  PASS=$((PASS+1)); echo "  PASS: archive_review_precheck($pc_ln) 가 dry-run exit($dry_ln) 뒤 — dry-run 비파괴"
else
  FAIL=$((FAIL+1)); echo "  FAIL: precheck($pc_ln) 가 dry-run($dry_ln) 앞 — dry-run audit 오염 위험" >&2
fi
# fr_ref 배선 회귀 (archive-precheck-premerge-session-visibility): precheck 호출이 $FR_BRANCH 를 5번째 인자로 전달하는지
pc_wire="$(grep -E 'archive_review_precheck "' "$ARCHIVE_SH" | head -1)"
if printf '%s' "$pc_wire" | grep -q '"\$AUDIT_LOG" "\$FR_BRANCH"'; then
  PASS=$((PASS+1)); echo "  PASS: archive.sh precheck 호출이 \$FR_BRANCH 를 5번째 인자로 전달"
else
  FAIL=$((FAIL+1)); echo "  FAIL: archive.sh precheck 호출에 \$FR_BRANCH(5번째 인자) 누락 — [$pc_wire]" >&2
fi
# 순서 불변식 (미러 확정 → metadata 정리): 실패 주입 테스트가 어려운 대신 배선으로 고정한다.
#   외부 도구 없이 "baseline 생성 실패" 를 fixture 에서 재현하려면 워킹트리를 쓰기 불가로
#   만들어야 하는데, 그러면 Step 4 이전의 merge 부터 실패해 이 경로에 도달하지 못한다.
#   따라서 순서 자체를 소스에서 검증한다 — 이 순서가 뒤집히면 미러 실패가 복구 불가가 된다.
_ord_mirror="$(grep -n '_ct_tmp' "$ARCHIVE_SH" | head -1 | cut -d: -f1)"
_ord_clear="$(grep -n '^  metadata_clear$' "$ARCHIVE_SH" | head -1 | cut -d: -f1)"
if [[ -n "$_ord_mirror" && -n "$_ord_clear" && "$_ord_mirror" -lt "$_ord_clear" ]]; then
  PASS=$((PASS+1)); echo "  PASS: archive.sh 미러 확정이 metadata_clear 보다 앞선다 (순서 불변식)"
else
  FAIL=$((FAIL+1)); echo "  FAIL: archive.sh 순서 불변식 위반 — mirror=$_ord_mirror clear=$_ord_clear" >&2
fi

echo "== archive.sh force-skip audit 기록 실패 → tag/push 전 정지 =="
#
# 우회 경로(`--force-skip-review-check`)의 audit 기록은 그 발행의 **유일한 흔적**입니다.
# 기록이 불가능한데도 발행이 이어지면, 리뷰 검증을 명시적으로 건너뛴 tag/push 가 사유
# 한 줄 없이 남습니다. 여기서는 헬퍼를 직접 부르지
# 않고 **실제 archive.sh 호출 경로**에서 그 정지를 봅니다 — 배선이 빠지면 헬퍼만 고쳐도
# 발행은 계속되기 때문입니다.
#
# 실패는 권한이 아니라 경로 형태(audit 파일 자리에 디렉터리)로 만듭니다 — root 실행에서도
# 결과가 같아야 합니다.
#
# 비용: fixture 2개가 실제 archive 를 끝까지 돌리므로 이 블록만 수 초입니다. 헬퍼 단위
# 테스트(test_guard_state.sh fixture 10)로는 "차단이 tag/push 앞에 있는가" 를 증명할 수
# 없어 그 비용을 집니다 — 통제군이 tag·push 까지 실제로 도달하는 것이 판정의 근거입니다.
AUD_TMP="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$AUD_TMP" && -d "$AUD_TMP" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
AUD_TMP="$(cd "$AUD_TMP" && pwd -P)"
_ast_cleanup+=("$AUD_TMP")

# archive.sh 는 cwd 의 저장소를 대상으로 삼으므로 fixture 안에 사본을 두지 않고 그대로 부릅니다.
# 스위트가 앞서 세운 project_root·TASK_STATE_PATH 가 export 되어 있으면 대상이 뒤바뀌므로 지웁니다.
run_aud_archive() { # run_aud_archive <경로> — rc 를 stdout 에 낸다
  local r="$1" rc=0
  ( cd "$r" && env -u project_root -u TASK_STATE_PATH -u STATE_MIGRATION_BACKUP_DIR \
      bash "$ARCHIVE_SH" --force-skip-review-check "긴급 발행" --allow-status-mismatch "테스트" \
  ) >/dev/null 2>&1 || rc=$?
  printf '%s' "$rc"
}

# 통제군 — audit 을 남길 수 있으면 우회 경로를 통과해 발행이 tag·push 까지 끝난다.
# (이 단언들이 없으면 아래 차단 케이스가 "fixture 가 그냥 망가져서" 통과한다.)
AUD_OK="$AUD_TMP/ok"; mk_aud_repo "$AUD_OK"
assert_eq "$(run_aud_archive "$AUD_OK")" "0" "archive.sh — audit 가능하면 발행이 끝까지 진행 (통제군)"
assert_eq "$(awk -F' \\| ' 'END{print $3}' "$AUD_OK/$AUD_REL" 2>/dev/null)" \
  "긴급 발행" "archive.sh — 우회 사유가 audit 에 기록 (통제군)"
assert_eq "$(git -C "$AUD_OK.git" tag -l | wc -l | tr -d ' ')" "1" "archive.sh — 통제군은 tag 를 push 한다"

# 차단군 — audit 파일 자리에 디렉터리를 두어 append 를 불가능하게 만든다.
AUD_NG="$AUD_TMP/ng"; mk_aud_repo "$AUD_NG"
mkdir -p "$AUD_NG/$AUD_REL"
AUD_SEED="$(git -C "$AUD_NG.git" rev-parse main)"
assert_eq "$(run_aud_archive "$AUD_NG")" "1" "archive.sh — audit 기록 불가 → nonzero 종료"
assert_eq "$(git -C "$AUD_NG" tag -l | wc -l | tr -d ' ')" "0" "archive.sh — audit 기록 불가 → 로컬 tag 미생성"
assert_eq "$(git -C "$AUD_NG.git" tag -l | wc -l | tr -d ' ')" "0" "archive.sh — audit 기록 불가 → remote tag push 없음"
assert_eq "$(git -C "$AUD_NG.git" rev-parse main)" "$AUD_SEED" "archive.sh — audit 기록 불가 → remote 기본 브랜치 push 없음"

rm -rf "$GUARD_ROOT"

# === safeguard-self-review-block: self-review 게이트 ===
source "$SCRIPT_DIR/../review_common.sh"

# 블록 units2-seal — seal 기록 경로. 이 자리(guard·review 공용 스크립트를 source 한 뒤)의 셸 상태를 그대로 물려받아
# 아래 self-review·기본 브랜치·등록 커밋 절과 나란히 돈다. 이 절은 아래 절들이 만드는 값을 쓰지 않는다.
(
_blk_enter units2-seal
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
# === seal 기록 경로 — raw-captures/ · reports/autopilot/ (change-spec §5.2·§5.3) ===
#
# 정규 마감 절차(캡처 이동 + autopilot 완료 보고)가 보호 트리를 건드리지 않는지, 그 면제가
# 코드까지 넓어지지 않았는지를 한 fixture 에서 봅니다.
#
# 비교하는 두 해시는 **언제나 같은 제외 정책**으로 계산합니다. 정상 정책의 이동 전 해시와
# 축소 정책의 이동 후 해시를 비교하면 두 변수가 동시에 달라져 아무것도 증명하지 못합니다.
echo "== seal 기록 경로 (raw-captures · reports/autopilot) =="
SR_REPO="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$SR_REPO" && -d "$SR_REPO" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
SR_REPO="$(cd "$SR_REPO" && pwd -P)"
_ast_cleanup+=("$SR_REPO")   # 최상위 EXIT trap 을 새로 걸지 않습니다 (30행 주석)
git -C "$SR_REPO" init -q -b main
git -C "$SR_REPO" config user.email t@t && git -C "$SR_REPO" config user.name t
mkdir -p "$SR_REPO/rd-workflow-workspace/.lifecycle/review-seals" \
         "$SR_REPO/rd-workflow-workspace/raw-captures" \
         "$SR_REPO/rd-workflow-workspace/reports/autopilot" \
         "$SR_REPO/rd-workflow-workspace/specs/changes" \
         "$SR_REPO/_ROOT_FILES/rd-workflow/scripts"
printf '# Current Task\n\n## Short Title\n-\n' > "$SR_REPO/CURRENT_TASK.md"
printf 'echo code\n'   > "$SR_REPO/_ROOT_FILES/rd-workflow/scripts/x.sh"
printf 'spec body\n'   > "$SR_REPO/rd-workflow-workspace/specs/changes/s.md"
printf 'capture body\n' > "$SR_REPO/rd-workflow-workspace/raw-captures/2026-09-10-request-srtask.md"
git -C "$SR_REPO" add -A && git -C "$SR_REPO" commit -q -m seed

# 구현 커밋.
printf 'echo work\n' >> "$SR_REPO/_ROOT_FILES/rd-workflow/scripts/x.sh"
git -C "$SR_REPO" add -A && git -C "$SR_REPO" commit -q -m "구현"

SR_SID="20260910_000000_final-diff-review"
SR_TS="$SR_REPO/rd-workflow-workspace/.lifecycle/task-state"
SR_SEAL="$SR_REPO/rd-workflow-workspace/.lifecycle/review-seals/${SR_SID}.seal"
SR_AUDIT="$SR_REPO/rd-workflow-workspace/.lifecycle/review-skip-audit.log"

# sr_hash_pol <제외에서 뺄 항목|''> <commit> — 지정한 정책으로 그 커밋의 보호 트리 해시.
# 빈 문자열이면 정상 정책(11개). 옛 코드를 재현하는 것이 아니라 목록에서 항목이 지워지는
# 실제 회귀를 재현합니다.
sr_hash_pol() {
  ( project_root="$SR_REPO"
    if [[ -n "$1" ]]; then
      local _keep=() _i
      for _i in "${RD_RECORD_PATHS[@]}"; do
        [[ "$_i" == "$1" ]] || _keep+=("$_i")
      done
      RD_RECORD_PATHS=("${_keep[@]}")
    fi
    rd_protected_tree_hash "$2" )
}
# sr_differ <a> <b> — 이 스위트에 assert_ne 가 없으므로 assert_eq 위에 얹습니다.
sr_differ() { [[ "$1" != "$2" ]] && printf 'differ' || printf 'same'; }
# sr_write_seal <tree-hash> <head-oid> — 마커 10필드. rd-version 은 fixture 에 VERSION 이
# 없어 `_rd_version` 이 내는 값과 같은 `unknown` 을 씁니다.
sr_write_seal() {
  mkdir -p "$(dirname "$SR_SEAL")"
  printf 'schema=1\nsession-id=%s\nreview-type=diff-review\ntree-hash=%s\nhead=%s\nbranch-mode=no-fr\nfr-branch=null\nrd-version=unknown\nverified=yes\nsealed-at=2026-09-10-0000\n' \
    "$SR_SID" "$1" "$2" > "$SR_SEAL"
}
# sr_precheck_pol <제외에서 뺄 항목|''> — 지정한 정책으로 현재 HEAD 의 발행 직전 검증.
# rc 를 stdout 에 낸다. 마커를 만든 정책과 검증하는 정책이 어긋나면 관측이 혼합되므로,
# mutation 에서도 같은 정책을 씁니다.
sr_precheck_pol() {
  local _rc=0
  ( project_root="$SR_REPO"; TASK_STATE_PATH="$SR_TS"
    if [[ -n "$1" ]]; then
      local _keep=() _i
      for _i in "${RD_RECORD_PATHS[@]}"; do
        [[ "$_i" == "$1" ]] || _keep+=("$_i")
      done
      RD_RECORD_PATHS=("${_keep[@]}")
    fi
    archive_review_precheck 0 "" "srtask" "$SR_AUDIT" ) >/dev/null 2>&1 || _rc=1
  printf '%s' "$_rc"
}
sr_precheck() { sr_precheck_pol ''; }

SR_PRE="$(git -C "$SR_REPO" rev-parse HEAD)"
SR_HASH="$(sr_hash_pol '' "$SR_PRE")"
sr_write_seal "$SR_HASH" "$SR_PRE"
printf 'schema=1\nshort-title=srtask\nstatus=구현 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\ncreated-at=2026-09-10-0000\nreview-session=%s\n' \
  "$SR_SID" > "$SR_TS"
# 마커·포인터는 둘 다 기록 경로라 커밋해도 보호 트리 해시가 변하지 않습니다.
git -C "$SR_REPO" add -A && git -C "$SR_REPO" commit -q -m "기록 커밋 (포인터 + 마커)"
SR_PRE="$(git -C "$SR_REPO" rev-parse HEAD)"
assert_eq "$(sr_hash_pol '' "$SR_PRE")" "$SR_HASH" \
  "seal 기록경로 (전제) — 마커·포인터 기록 커밋은 보호 트리 해시를 바꾸지 않음"

# (a) 양성 — 마감 절차가 실제로 하는 일: 캡처를 archive/ 로 옮기고 완료 보고를 남긴다.
mkdir -p "$SR_REPO/rd-workflow-workspace/raw-captures/archive"
git -C "$SR_REPO" mv -f "rd-workflow-workspace/raw-captures/2026-09-10-request-srtask.md" \
                        "rd-workflow-workspace/raw-captures/archive/"
printf 'autopilot report\n' > "$SR_REPO/rd-workflow-workspace/reports/autopilot/2026-09-10-srtask.md"
git -C "$SR_REPO" add -A && git -C "$SR_REPO" commit -q -m "아카이브 기록 커밋"
SR_POST="$(git -C "$SR_REPO" rev-parse HEAD)"
assert_eq "$(sr_hash_pol '' "$SR_POST")" "$(sr_hash_pol '' "$SR_PRE")" \
  "seal 기록경로 (a) — 정상 정책에서 캡처 이동 + autopilot 보고 추가가 보호 트리 해시를 바꾸지 않음"

# (b) 연결 — 실제 seal 마커와 대조하는 발행 직전 검증까지 통과해야 한다.
#     경로 분류만 맞고 마커 대조가 끊긴 구현은 여기서 걸립니다.
assert_eq "$(sr_precheck)" "0" \
  "seal 기록경로 (b) — 그 상태에서 archive_review_precheck 통과"

# (c) 음성 — 리뷰된 코드가 바뀌면 여전히 차단되어야 한다 (게이트 목적 보존).
printf 'echo tampered\n' >> "$SR_REPO/_ROOT_FILES/rd-workflow/scripts/x.sh"
git -C "$SR_REPO" add -A && git -C "$SR_REPO" commit -q -m "코드 변경"
assert_eq "$(sr_differ "$(sr_hash_pol '' HEAD)" "$SR_HASH")" "differ" \
  "seal 기록경로 (c1) — _ROOT_FILES/ 코드 변경은 보호 트리 해시를 바꿈"
assert_eq "$(sr_precheck)" "1" \
  "seal 기록경로 (c2) — 코드 변경 후에는 archive_review_precheck 가 차단"
# 뒤 단계가 이 변경에 가려지지 않도록 SR_POST 로 되돌립니다.
git -C "$SR_REPO" reset -q --hard "$SR_POST"
assert_eq "$(sr_precheck)" "0" \
  "seal 기록경로 (c3) — SR_POST 복구 후 다시 통과 (뒤 단계의 기준선 회복 확인)"

# (d) mutation — 항목 하나를 뺀 정책에서는 마감 절차가 보호 트리를 깨뜨려야 한다.
#     다른 신규 경로는 정상 제외 상태로 두므로 실패 원인이 개별 식별됩니다.
sr_mutation_case() {  # <제외에서 뺄 항목> <라벨>
  local _item="$1" _label="$2" _pre _post
  _pre="$(sr_hash_pol "$_item" "$SR_PRE")"
  _post="$(sr_hash_pol "$_item" "$SR_POST")"
  assert_eq "$(sr_differ "$_pre" "$_post")" "differ" \
    "seal 기록경로 (d-${_label}-hash) — ${_item} 를 뺀 정책에서는 마감 절차가 보호 트리를 바꿈"
  # 그 정책의 이동 전 해시를 담은 마커로 발행 직전 검증 → 차단되어야 한다.
  sr_write_seal "$_pre" "$SR_PRE"
  git -C "$SR_REPO" add -A && git -C "$SR_REPO" commit -q -m "mutation 마커 (${_label})"
  assert_eq "$(sr_precheck_pol "$_item")" "1" \
    "seal 기록경로 (d-${_label}-precheck) — 같은 정책의 archive_review_precheck 가 차단"
  git -C "$SR_REPO" reset -q --hard "$SR_POST"
}
sr_mutation_case 'rd-workflow-workspace/raw-captures/'     'raw-captures'
sr_mutation_case 'rd-workflow-workspace/reports/autopilot/' 'reports-autopilot'
assert_eq "$(sr_precheck)" "0" \
  "seal 기록경로 (d-복구) — mutation 관측 후 정상 마커 상태로 복귀"

# (§5.3) 보호 대상 고정 목록 전수 대조 — 구현의 제외 목록을 읽지 않고 고정 경로를 직접 씁니다.
#        AC4 는 각 항목을 요구하며, 항목마다 문자열이 달라 하나의 결과가 나머지를 보장하지
#        않습니다. tripwire(record-paths 4b)는 목록 변경을 눈에 띄게 할 뿐 이 판정을 하지
#        않으므로 대체하지 못합니다.
sr_assert_protected() {  # <경로>
  local _r=protected
  ( project_root="$SR_REPO"; rd_path_is_record "$1" ) && _r=record
  assert_eq "$_r" "protected" "seal 기록경로 (5.3) — 보호 대상: $1"
}
sr_assert_protected "_ROOT_FILES/rd-workflow/scripts/_state_common.sh"
sr_assert_protected "_ROOT_FILES_LITE/rd-workflow/claude_skills/fr/add.md"
sr_assert_protected "rd-workflow/scripts/_state_common.sh"
sr_assert_protected "scripts/publish.sh"
sr_assert_protected "rd-workflow-workspace/specs/changes/x-change-spec.md"
sr_assert_protected "rd-workflow-workspace/plans/x-plan.md"
sr_assert_protected "CLAUDE.md"
sr_assert_protected "PROJECT_CONTEXT.md"
sr_assert_protected ".claude/settings.json"
# 대조 기준의 sanity — 실제 기록 경로는 record 로 잡혀야 합니다. 이것이 없으면 위 9건은
# `rd_path_is_record` 가 항상 false 를 내는 고장에도 전부 통과합니다.
sr_is_record() {
  local _r=protected
  ( project_root="$SR_REPO"; rd_path_is_record "$1" ) && _r=record
  printf '%s' "$_r"
}
assert_eq "$(sr_is_record 'rd-workflow-workspace/raw-captures/archive/a.md')" "record" \
  "seal 기록경로 (5.3-sanity) — raw-captures/archive/ 는 기록으로 판정"
assert_eq "$(sr_is_record 'rd-workflow-workspace/reports/autopilot/a.md')" "record" \
  "seal 기록경로 (5.3-sanity) — reports/autopilot/ 는 기록으로 판정"
_blk_leave
) >"$_BLK_DIR/units2-seal.out" 2>"$_BLK_DIR/units2-seal.err" &
_blk_started units2-seal

echo "== resolve_self_review_policy =="
assert_eq "$(resolve_self_review_policy block "")" "block" "policy=block 그대로"
assert_eq "$(resolve_self_review_policy warn "")"  "warn"  "policy=warn 그대로"
assert_eq "$(resolve_self_review_policy off "")"   "off"   "policy=off 그대로"
assert_eq "$(resolve_self_review_policy "" false)" "off"   "미설정(빈값)+warning=false → off"
assert_eq "$(resolve_self_review_policy "" true)"  "block" "미설정(빈값)+warning=true → block"
assert_eq "$(resolve_self_review_policy "" "")"    "block" "미설정(빈값)+warning 미설정 → block"
assert_eq "$(resolve_self_review_policy bogus "")" "block" "미인식 policy + warning 빈값 → block (fail-safe)"
assert_eq "$(resolve_self_review_policy bogus false)" "block" "미인식 policy + warning=false → block (finding1 회귀방지)"

echo "== evaluate_self_review_gate =="
assert_eq "$(evaluate_self_review_gate off "" "")"   "proceed-silent"    "off → silent"
assert_eq "$(evaluate_self_review_gate warn "" "")"  "proceed-warn"      "warn → warn"
assert_eq "$(evaluate_self_review_gate block 1 "")"  "proceed-autopilot" "block+autopilot → autopilot"
assert_eq "$(evaluate_self_review_gate block "" 1)"  "proceed-warn"      "block+approve → warn"
assert_eq "$(evaluate_self_review_gate block "" "")" "block"             "block+일반 → block"
assert_eq "$(evaluate_self_review_gate block 1 1)"   "proceed-autopilot" "block+autopilot이 approve보다 우선"

echo "== record_self_review_block =="
SR_UA="$(mktemp)" || { echo "test_lifecycle.sh: 임시 파일 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$SR_UA" && -f "$SR_UA" ]] || { echo "test_lifecycle.sh: 임시 파일 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
# 기본 USER_ACTION 템플릿(차단 안내가 지워져야 하는 문구 포함)
printf '# User Action\n\n## Current Recommendation\n-\n\n## Why\n- \n\n## Question For User\n아직 사용자 확인이 필요한 단계가 아닙니다.\n' > "$SR_UA"
record_self_review_block "$SR_UA"
if grep -q "RD_SELF_REVIEW_APPROVE=1" "$SR_UA"; then PASS=$((PASS+1)); echo "  PASS: 승인 재실행 안내 포함"; \
  else FAIL=$((FAIL+1)); echo "  FAIL: 승인 안내 누락" >&2; fi
if grep -q "아직 사용자 확인이 필요한 단계가 아닙니다" "$SR_UA"; then \
  FAIL=$((FAIL+1)); echo "  FAIL: 기본 no-action 문구가 남아 모순(finding3)" >&2; \
  else PASS=$((PASS+1)); echo "  PASS: no-action 문구 제거됨"; fi
sr_snap1="$(cat "$SR_UA")"
record_self_review_block "$SR_UA"
sr_snap2="$(cat "$SR_UA")"
assert_eq "$sr_snap1" "$sr_snap2" "멱등 — 재호출 시 내용 동일"
rm -f "$SR_UA"

echo "== run_review_turn.sh self-review 차단 (script-level 통합) =="
SR_INT="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$SR_INT" && -d "$SR_INT" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
mkdir -p "$SR_INT/bin" "$SR_INT/session/turns"
# fake claude: 게이트가 block이면 호출되지 않아야 함 (호출되면 흔적 파일 생성)
cat > "$SR_INT/bin/claude" <<FAKE
#!/bin/sh
touch "$SR_INT/CLAUDE_WAS_CALLED"
exit 99
FAKE
chmod +x "$SR_INT/bin/claude"
# 임시 config: claude만 우선, policy=block
cat > "$SR_INT/review-tools.json" <<'CFG'
{ "default_priority": ["claude"], "tools": { "claude": { "self_review_policy": "block" } } }
CFG
# 최소 세션 fixture (Branch Context 생략 → validate_branch_context가 legacy로 skip)
cat > "$SR_INT/session/SESSION.md" <<'SES'
# Review Session
## Status
awaiting-reviewer
## Current Owner
Reviewer
## Review Type
spec-plan-review
## Review Target
target
## Review Goal
goal
## Turn Limit
20 total turns in `turns/*.md`
SES
printf '# Checkpoint\n## Current Summary\n-\n' > "$SR_INT/session/CHECKPOINT.md"
printf '# User Action\n\n## Current Recommendation\n-\n\n## Why\n- \n\n## Question For User\n아직 사용자 확인이 필요한 단계가 아닙니다.\n' > "$SR_INT/session/USER_ACTION.md"
printf '# Turn 001 Author\n' > "$SR_INT/session/turns/001_author.md"
# 일반 모드 실행 (RD_AUTOPILOT / RD_SELF_REVIEW_APPROVE 미설정)
sr_rc=0
PATH="$SR_INT/bin:$PATH" REVIEW_TOOLS_CONFIG="$SR_INT/review-tools.json" \
  RD_AUTOPILOT="" RD_SELF_REVIEW_APPROVE="" \
  bash "$SCRIPT_DIR/../run_review_turn.sh" "$SR_INT/session" >/dev/null 2>&1 || sr_rc=$?
assert_eq "$sr_rc" "3" "차단 exit code 3"
if [ ! -f "$SR_INT/session/turns/002_reviewer.md" ]; then PASS=$((PASS+1)); echo "  PASS: reviewer turn 미생성"; \
  else FAIL=$((FAIL+1)); echo "  FAIL: reviewer turn 생성됨" >&2; fi
if grep -q "RD_SELF_REVIEW_APPROVE=1" "$SR_INT/session/USER_ACTION.md"; then PASS=$((PASS+1)); echo "  PASS: USER_ACTION 차단 안내 기록"; \
  else FAIL=$((FAIL+1)); echo "  FAIL: USER_ACTION 차단 안내 누락" >&2; fi
assert_eq "$(awk '/^## Status/{getline; gsub(/[ \t]/,"",$0); print; exit}' "$SR_INT/session/SESSION.md")" "awaiting-reviewer" "SESSION Status awaiting-reviewer 유지"
if [ ! -f "$SR_INT/CLAUDE_WAS_CALLED" ]; then PASS=$((PASS+1)); echo "  PASS: fake claude 미호출(게이트가 adapter 전 차단)"; \
  else FAIL=$((FAIL+1)); echo "  FAIL: claude adapter 실행됨" >&2; fi
rm -rf "$SR_INT"

# === get_default_branch resolver (lifecycle-default-branch-generalize) ===
echo "== get_default_branch resolver =="
GDB_TMP="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$GDB_TMP" && -d "$GDB_TMP" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
make_gdb_repo() {  # <dir> <initial-branch>
  local d="$1" b="$2"
  mkdir -p "$d"
  ( cd "$d" && { git init -q -b "$b" 2>/dev/null || { git init -q; git checkout -q -b "$b"; }; } \
    && git config user.email t@example.com && git config user.name t \
    && git commit -q --allow-empty -m init )
}
gdb_in() { ( cd "$1" && unset project_root && get_default_branch 2>/dev/null ); }

# case 1: config 최우선 (브랜치 실존 여부와 무관하게 config 값 채택)
R="$GDB_TMP/c1"; make_gdb_repo "$R" main
mkdir -p "$R/rd-workflow/config"
printf '{\n  "default_branch": "trunk"\n}\n' > "$R/rd-workflow/config/workflow.json"
assert_eq "$(gdb_in "$R")" "trunk" "config default_branch 최우선"

# case 2: 빈 config 값("")은 미설정 — 다음 체인 진행 (master 유일 매치)
R="$GDB_TMP/c2"; make_gdb_repo "$R" master
mkdir -p "$R/rd-workflow/config"
printf '{\n  "default_branch": ""\n}\n' > "$R/rd-workflow/config/workflow.json"
assert_eq "$(gdb_in "$R")" "master" "빈 config 값 → 자동 검출 fallthrough"

# case 3: origin/HEAD 검출
R="$GDB_TMP/c3"; make_gdb_repo "$R" main
( cd "$R" && git update-ref refs/remotes/origin/devel HEAD \
  && git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/devel )
assert_eq "$(gdb_in "$R")" "devel" "origin/HEAD 검출"

# case 4: 로컬 유일 매치 (master만 존재)
R="$GDB_TMP/c4"; make_gdb_repo "$R" master
assert_eq "$(gdb_in "$R")" "master" "main/master 유일 매치"

# case 5: 모호 (main+master 동시 존재) → 에러
R="$GDB_TMP/c5"; make_gdb_repo "$R" main
( cd "$R" && git branch master )
if gdb_in "$R" >/dev/null; then FAIL=$((FAIL+1)); echo "  FAIL: 모호 케이스에서 성공 반환" >&2; \
  else PASS=$((PASS+1)); echo "  PASS: main/master 동시 존재 시 에러"; fi

# case 6: 후보 전무 → 에러
R="$GDB_TMP/c6"; make_gdb_repo "$R" work
if gdb_in "$R" >/dev/null; then FAIL=$((FAIL+1)); echo "  FAIL: 후보 전무에서 성공 반환" >&2; \
  else PASS=$((PASS+1)); echo "  PASS: 후보 전무 시 에러"; fi

# get_main_worktree_path 일반화: master 유일 repo에서 해당 worktree path 반환
R="$GDB_TMP/c7"; make_gdb_repo "$R" master
assert_eq "$( cd "$R" && get_main_worktree_path )" "$( cd "$R" && pwd -P )" "get_main_worktree_path master 일반화"

# 한글 기본 브랜치: 이름의 한글만 다른 브랜치의 worktree 가 목록에서 먼저 나와도 기본 브랜치의 worktree 를 고른다.
# macOS awk 는 en_US.UTF-8 에서 서로 다른 한글을 == 로 같다고 하므로 그런 환경이면 그 로캘로 부른다.
R="$GDB_TMP/c8"; make_gdb_repo "$R" 개발
mkdir -p "$R/rd-workflow/config"; printf '{"default_branch":"배포"}\n' > "$R/rd-workflow/config/workflow.json"
git -C "$R" worktree add -q -b 배포 "$GDB_TMP/c8-wt" >/dev/null 2>&1
assert_eq "$( cd "$R" && unset project_root && if LC_ALL=en_US.UTF-8 awk 'BEGIN{exit !("상세"=="제목")}' 2>/dev/null; then export LC_ALL=en_US.UTF-8; fi; get_main_worktree_path )" \
  "$( cd "$GDB_TMP/c8-wt" && pwd -P )" "get_main_worktree_path 한글 기본 브랜치"

rm -rf "$GDB_TMP"

echo "== registration_commit_shape / classify_ahead_commits =="
RCS_TMP="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$RCS_TMP" && -d "$RCS_TMP" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
RCS_TMP="$(cd "$RCS_TMP" && pwd -P)"
_ast_cleanup+=("$RCS_TMP")
_rcs_idx="rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"
make_rcs_repo() { # make_rcs_repo <dir>
  mkdir -p "$1" && ( cd "$1" && git init -q && git checkout -q -b main 2>/dev/null; \
    git config user.email t@e.com; git config user.name t; \
    mkdir -p rd-workflow-workspace/backlog/items rd-workflow-workspace/raw-captures; \
    printf '# FR\n\n## 인덱스\n\n| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |\n|---|---|---|---|---|---|---|\n| 2026-01-01 | base-a | a | tooling | idea | - | [상세](items/2026-01-01-base-a.md) |\n' > "$_rcs_idx"; \
    printf '# base-a\n- status: idea\n' > rd-workflow-workspace/backlog/items/2026-01-01-base-a.md; \
    git add -A && git commit -q -m init )
}
rcs_reg_commit() { # rcs_reg_commit <dir> <slug> [with-capture=1] [요약=s] — 등록 커밋 형태의 커밋 1개
  ( cd "$1" && printf '| 2026-02-02 | %s | %s | tooling | idea | - | [상세](items/2026-02-02-%s.md) |\n' "$2" "${4:-s}" "$2" >> "$_rcs_idx" \
    && printf '# %s\n- status: idea\n' "$2" > "rd-workflow-workspace/backlog/items/2026-02-02-$2.md" \
    && { [[ "${3:-1}" == 1 ]] && mkdir -p rd-workflow-workspace/raw-captures && printf -- '---\nstage: fr\n---\n' > "rd-workflow-workspace/raw-captures/2026-02-02-fr-$2.md" || true; } \
    && git add -A && git commit -q -m "docs: FR 등록 — $2" )
}
R="$RCS_TMP/r1"; make_rcs_repo "$R"
rcs_reg_commit "$R" foo
assert_eq "$( cd "$R" && registration_commit_shape HEAD )" "foo" "shape: 행1+상세1+캡처1 → slug"
rcs_reg_commit "$R" bar 0
assert_eq "$( cd "$R" && registration_commit_shape HEAD )" "bar" "shape: 캡처 없음도 통과"
# 요약에 이스케이프된 파이프가 든 등록 행 — `/fr add` 규약이 요구하는 형태다. 컬럼 수를 raw `|` 로
# 세면 헤더보다 많다고 오판해 정상 등록 커밋이 비등록으로 떨어지고 시작 계약의 자동 채택이 막힌다.
# (merge_fr_index.sh 의 xsplit() 와 같은 계약 — 한쪽만 고치면 갈린다)
rcs_reg_commit "$R" esc 0 '`x \| y` 를 셈'
assert_eq "$( cd "$R" && registration_commit_shape HEAD )" "esc" "shape: 요약의 이스케이프된 \| 는 구분자가 아니다"
# 음성 대조: 이스케이프되지 않은 생 | 가 든 행은 GFM 에서도 칸이 쪼개지므로 계속 거부한다
rcs_reg_commit "$R" raw 0 '`x | y` 를 셈'
if ( cd "$R" && registration_commit_shape HEAD >/dev/null ); then FAIL=$((FAIL+1)); echo "  FAIL: shape: 요약의 생 | 를 통과시킴" >&2; else PASS=$((PASS+1)); echo "  PASS: shape: 요약의 생 | → 거부"; fi
# 음성: 등록 경로 외 파일 동반
( cd "$R" && printf '| 2026-02-03 | baz | s | tooling | idea | - | [상세](items/2026-02-03-baz.md) |\n' >> "$_rcs_idx" \
  && printf '# baz\n' > rd-workflow-workspace/backlog/items/2026-02-03-baz.md && echo x > other.txt && git add -A && git commit -q -m mixed )
if ( cd "$R" && registration_commit_shape HEAD >/dev/null ); then FAIL=$((FAIL+1)); echo "  FAIL: shape: 등록 경로 외 파일 섞임을 통과시킴" >&2; else PASS=$((PASS+1)); echo "  PASS: shape: 등록 경로 외 파일 섞임 → 거부"; fi
# 음성: 기존 행 수정(상태 변경)
( cd "$R" && sed 's/| base-a | a | tooling | idea |/| base-a | a | tooling | validated |/' "$_rcs_idx" > "$_rcs_idx.n" && mv "$_rcs_idx.n" "$_rcs_idx" && git add -A && git commit -q -m status )
if ( cd "$R" && registration_commit_shape HEAD >/dev/null ); then FAIL=$((FAIL+1)); echo "  FAIL: shape: 기존 행 수정을 통과시킴" >&2; else PASS=$((PASS+1)); echo "  PASS: shape: 기존 행 수정 → 거부"; fi
# 음성: merge 커밋 (등록 파일만 보여도 부모 2개)
( cd "$R" && git checkout -q -b side && printf '| 2026-02-04 | qux | s | tooling | idea | - | [상세](items/2026-02-04-qux.md) |\n' >> "$_rcs_idx" \
  && printf '# qux\n' > rd-workflow-workspace/backlog/items/2026-02-04-qux.md && git add -A && git commit -q -m qux \
  && git checkout -q main && git merge -q --no-ff side -m merge )
if ( cd "$R" && registration_commit_shape HEAD >/dev/null ); then FAIL=$((FAIL+1)); echo "  FAIL: shape: merge 커밋을 통과시킴" >&2; else PASS=$((PASS+1)); echo "  PASS: shape: merge 커밋 → 거부"; fi
# 음성: helper 산출물보다 넓은 형태 4종 — 중첩 상세 경로 / symlink 상세 / 링크 불일치 / 표 아닌 줄
rcs_neg() { # rcs_neg <desc> <setup-cmds...>: 커밋 후 shape 거부를 단언
  local desc="$1"; shift
  ( cd "$R" && eval "$*" && git add -A && git commit -q -m neg ) >/dev/null 2>&1
  if ( cd "$R" && registration_commit_shape HEAD >/dev/null ); then FAIL=$((FAIL+1)); echo "  FAIL: shape: $desc 를 통과시킴" >&2; else PASS=$((PASS+1)); echo "  PASS: shape: $desc → 거부"; fi
}
rcs_neg "중첩 상세 경로" 'printf "| 2026-02-07 | n1 | s | tooling | idea | - | [상세](items/2026-02-07-n1.md) |\n" >> "$_rcs_idx" && mkdir -p rd-workflow-workspace/backlog/items/nested && printf "# n1\n" > rd-workflow-workspace/backlog/items/nested/2026-02-07-n1.md'
rcs_neg "symlink 상세(mode 120000)" 'printf "| 2026-02-08 | n2 | s | tooling | idea | - | [상세](items/2026-02-08-n2.md) |\n" >> "$_rcs_idx" && ln -s ../../../README.md rd-workflow-workspace/backlog/items/2026-02-08-n2.md'
rcs_neg "행의 상세 링크가 추가 상세와 불일치" 'printf "| 2026-02-09 | n3 | s | tooling | idea | - | [상세](items/2026-02-09-other.md) |\n" >> "$_rcs_idx" && printf "# n3\n" > rd-workflow-workspace/backlog/items/2026-02-09-n3.md'
rcs_neg "표 아닌 한 줄 추가" 'printf "<!-- n4 -->\n" >> "$_rcs_idx" && printf "# n4\n" > rd-workflow-workspace/backlog/items/2026-02-10-n4.md'

# classify_ahead_commits — bare upstream 으로 ahead/behind 상태 구성
R2="$RCS_TMP/r2"; make_rcs_repo "$R2"; B2="$RCS_TMP/r2.git"; git init -q --bare "$B2"
( cd "$R2" && git remote add origin "$B2" && git push -q -u origin main )
assert_eq "$( cd "$R2" && classify_ahead_commits refs/heads/main refs/remotes/origin/main )" "ahead=0 behind=0 registration=0 decision=synchronized" "classify: synchronized"
rcs_reg_commit "$R2" a1; rcs_reg_commit "$R2" a2 0 '`x \| y` 요약'
assert_eq "$( cd "$R2" && classify_ahead_commits refs/heads/main refs/remotes/origin/main )" "ahead=2 behind=0 registration=2 decision=auto-adopt" "classify: 등록 커밋 2개(하나는 이스케이프된 \| 요약) → auto-adopt (AC 14a)"
( cd "$R2" && sed 's/| a1 | s | tooling | idea |/| a1 | s | tooling | validated |/' "$_rcs_idx" > "$_rcs_idx.n" && mv "$_rcs_idx.n" "$_rcs_idx" && git add -A && git commit -q -m status )
assert_eq "$( cd "$R2" && classify_ahead_commits refs/heads/main refs/remotes/origin/main )" "ahead=3 behind=0 registration=2 decision=handover-ahead" "classify: 상태 변경 커밋 섞임 → handover (AC 14b)"
( cd "$R2" && git reset -q --hard HEAD~1 && printf '| 2026-02-05 | a3 | s | tooling | idea | - | [상세](items/2026-02-05-a3.md) |\n' >> "$_rcs_idx" && printf '# a3\n' > rd-workflow-workspace/backlog/items/2026-02-05-a3.md && echo y > other.txt && git add -A && git commit -q -m mixed )
assert_eq "$( cd "$R2" && classify_ahead_commits refs/heads/main refs/remotes/origin/main )" "ahead=3 behind=0 registration=2 decision=handover-ahead" "classify: 등록 경로 외 파일 섞인 커밋 → handover (AC 14c)"
( cd "$R2" && git reset -q --hard HEAD~1 && git checkout -q -b side2 && printf '| 2026-02-06 | a4 | s | tooling | idea | - | [상세](items/2026-02-06-a4.md) |\n' >> "$_rcs_idx" && printf '# a4\n' > rd-workflow-workspace/backlog/items/2026-02-06-a4.md && git add -A && git commit -q -m a4 && git checkout -q main && git merge -q --no-ff side2 -m merge )
assert_eq "$( cd "$R2" && classify_ahead_commits refs/heads/main refs/remotes/origin/main | sed 's/.*decision=//' )" "handover-ahead" "classify: merge 커밋 포함 → handover (AC 14d)"
( cd "$R2" && git reset -q --hard origin/main && git checkout -q -b tmp && rcs_reg_commit "$R2" b1 && git push -q origin tmp:main && git checkout -q main && git fetch -q )
assert_eq "$( cd "$R2" && classify_ahead_commits refs/heads/main refs/remotes/origin/main )" "ahead=0 behind=1 registration=0 decision=handover-behind" "classify: behind → handover"
assert_eq "$( cd "$R2" && classify_ahead_commits refs/heads/main "" )" "ahead=0 behind=0 registration=0 decision=no-upstream" "classify: upstream 부재"

# 조용한 중단 센티넬이 **끝까지 살아 있었는지**를 실행 시점에 확인합니다. bash 는 EXIT trap
# 을 하나만 갖고, 나중에 건 것이 앞의 것을 말없이 지웁니다 — 실제로 그 사고가 있었고
# (임시 디렉터리 정리 trap 이 센티넬을 덮어써 조용한 죽음 3형태가 전부 통과), 소스만 봐서는
# 드러나지 않았습니다. 이 단언이 실패하면 센티넬은 이미 없는 상태입니다.
_blk_join
_blk_leave
) >"$_BLK_DIR/units2.out" 2>"$_BLK_DIR/units2.err" &
_blk_started units2
fi

pass() { PASS=$((PASS+1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL+1)); echo "  FAIL: $1" >&2; }

# seed 저장소 틀 — rd-workflow 스크립트 사본 + init + seed 커밋을 한 번만 만들고, 이 모양이 필요한 fixture 는
# `seed_repo <dir>` 로 복사해 쓴다(APFS 면 clone). 틀에는 절대 경로가 들어가지 않아 어느 경로로든 복사할 수 있다.
# 실배포와 같은 진입점(rd-workflow/scripts/lifecycle/promote.sh · rd-workflow/scripts/rd)을 그대로 호출해야
# 하므로 이 dev repo 의 scripts/ 트리를 그대로 복사해 갖는다(문서·claude_skills 는 불필요해 제외).
SEED_TPL="$_BLK_DIR/seed-tpl"
mkdir -p "$SEED_TPL/rd-workflow"
cp -R "$SCRIPT_DIR/.." "$SEED_TPL/rd-workflow/scripts"
git -C "$SEED_TPL" init -q -b main
git -C "$SEED_TPL" config user.email t@t && git -C "$SEED_TPL" config user.name t
mkdir -p "$SEED_TPL/rd-workflow-workspace/.lifecycle" "$SEED_TPL/rd-workflow-workspace/backlog/items"
# 실배포 .gitignore 와 같은 계약 — .worktrees/ 는 ignored 다. 없으면 착수마다 만드는
# .worktrees/<slug> 가 untracked 로 잡혀 다음 호출의 clean 검증(1단계)이 항상 실패한다.
printf '.worktrees/\n' > "$SEED_TPL/.gitignore"
emit_current_task_baseline > "$SEED_TPL/CURRENT_TASK.md"
printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=null\n' \
  > "$SEED_TPL/rd-workflow-workspace/.lifecycle/task-state"
printf '# Change Request\n\n## Source FR\n-\n' > "$SEED_TPL/REQUEST.md"
git -C "$SEED_TPL" add -A && git -C "$SEED_TPL" commit -q -m seed
seed_repo() {  # <dir> — 틀의 내용을 <dir>(없으면 만든다) 안에 복사한다
  mkdir -p "$1"
  cp -cR "$SEED_TPL/." "$1/" 2>/dev/null || cp -R "$SEED_TPL/." "$1/"
}
cp_tree() {  # <src> <dst(없는 경로)> — 디렉터리 복사. clone 을 먼저 시도하고 안 되면 일반 복사로 다시 한다
  cp -cR "$1" "$2" 2>/dev/null || { rm -rf "$2"; cp -R "$1" "$2"; }
}

# 블록 promote-wt — promote.sh worktree 병렬 착수·D11 판정 (REPO 한 저장소를 잇는다).
if _blk_want promote-wt; then
(
_blk_enter promote-wt
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
echo "== promote.sh 재설계 — worktree 병렬 착수 (Task 4) =="

# 실배포와 같은 진입점(rd-workflow/scripts/lifecycle/promote.sh · rd-workflow/scripts/rd)을
# 그대로 호출해야 하므로(테스트가 절대경로 literal 로 그것들을 부른다), $REPO 는 이
# dev repo 의 scripts/ 트리를 그대로 복사해 갖는다(문서·claude_skills 는 불필요해 제외).
REPO="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$REPO" && -d "$REPO" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
REPO="$(cd "$REPO" && pwd -P)"
_ast_cleanup+=("$REPO")
seed_repo "$REPO"

# promote 는 기본 브랜치에 커밋을 만들지 않는다
before="$(git -C "$REPO" rev-parse main)"
bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title alpha --size large --source-fr -
after="$(git -C "$REPO" rev-parse main)"
[[ "$before" == "$after" ]] && pass "promote 가 기본 브랜치를 전진시키지 않는다" || fail "기본 브랜치 무커밋"

# 두 번째 작업이 첫 번째를 덮지 않고 성공한다
bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title beta --size large --source-fr -
# beta 를 진행 상태로 만들어 둔다 — 뒤의 "(b) 진행된 권위" D11 케이스가 이 값을 쓴다.
# **여기서 지금 커밋해 둔다.** 뒤의 eta 케이스가 `rm -rf "$REPO/.worktrees"` 로 이
# 물리 디렉터리를 통째로 지우므로(자기 시나리오상 의도된 것), 그 뒤에는 이 경로에
# 더 이상 쓸 수 없다 — 커밋해 두면 물리 디렉터리가 사라져도 fr/beta ref 의 이력에는
# 남는다(뒤에서 git show 로 읽는다).
sed -i.bak 's/^status=.*/status=검증 중/' "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state" && rm -f "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state.bak"
printf 'review-session=zzz\n' >> "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state"
git -C "$REPO/.worktrees/beta" add rd-workflow-workspace/.lifecycle/task-state
git -C "$REPO/.worktrees/beta" commit -q -m "progress: 검증 중"
[[ -n "$(git -C "$REPO" rev-parse --verify fr/alpha)" ]] \
  && [[ -n "$(git -C "$REPO" rev-parse --verify fr/beta)" ]] \
  && pass "두 작업이 공존한다" || fail "동시 착수"

# 각 worktree 의 task-state 가 자기 작업만 가리킨다
a="$(grep '^short-title=' "$REPO/.worktrees/alpha/rd-workflow-workspace/.lifecycle/task-state")"
b="$(grep '^short-title=' "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state")"
[[ "$a" == "short-title=alpha" && "$b" == "short-title=beta" ]] \
  && pass "작업별 task-state 분리" || fail "task-state 분리"

# 기본 브랜치의 task-state 는 baseline 이다
m="$(grep '^short-title=' "$REPO/rd-workflow-workspace/.lifecycle/task-state")"
[[ "$m" == "short-title=-" ]] && pass "기본 브랜치 task-state 는 baseline" || fail "baseline"

# 같은 FR 재착수는 무변경 + 안내
out="$(bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title alpha --size large --source-fr - 2>&1 || true)"
[[ "$out" == *"이미 진행 중"* ]] && pass "중복 착수 안내" || fail "중복 착수"

# --no-worktree 작업이 이미 있으면 두 번째 --no-worktree 는 거부된다

# --no-worktree 로 기본 체크아웃이 fr 브랜치가 된 뒤에도 공유 위치와 관리 진입점이 산다
# (brief 는 이 전제를 서술만 하고 착수 자체는 생략했다 — 실제로 fr/nw 를 --no-worktree 로
#  착수해야 아래 `git switch -q fr/nw` 가 뜻을 갖는다.)
bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title nw --size large --source-fr - --no-worktree
( cd "$REPO" && git switch -q fr/nw )
out="$( cd "$REPO" && bash rd-workflow/scripts/rd task list 2>&1 )"
[[ "$out" == *"alpha"* ]] && pass "기본 브랜치 미체크아웃에서도 목록이 동작한다" || fail "R1 회귀"
# 이 R1 회귀 시나리오만을 위해 $REPO 자신의 체크아웃을 fr/nw 로 옮겨 뒀다 — 이후
# 케이스(merge 등)는 기본 브랜치 위에서 진행한다는 전제이므로 되돌린다.
git -C "$REPO" switch -q main

# (경로 검증·.worktrees 자동 생성·공백 경로·D6·branch-only 케이스는 promote-wt2 블록의 새 저장소에서 돈다.
#  아래 세 줄은 그 케이스들이 이 저장소에 남기던 상태 — .worktrees 물리 삭제와 worktree_root 키 없는
#  workflow.json — 를 그대로 만들어 둔다. 뒤의 D11 케이스가 그 상태에서 돌았다.)
rm -rf "$REPO/.worktrees"
mkdir -p "$REPO/rd-workflow/config"
printf '{\n  "default_branch": "main"\n}\n' > "$REPO/rd-workflow/config/workflow.json"

# 소유권 불명확(판정 7)은 아무것도 바꾸지 않는다

# --- D11 초기화 증명 (판정 2·3·4 공통 검증) ---
# (a) baseline 을 승계한 worktree 만 남은 경우 → 신규 초기화가 허용된다
# (b) 진행된 권위(status=검증 중, review-session 있음)가 fr ref 에만 있는 경우
#     → 덮어쓰지 않고 그 상태로 재개한다
# (beta 를 진행 상태로 만드는 커밋은 위에서 beta 착수 직후에 이미 만들어 뒀다 — eta
#  케이스의 `rm -rf "$REPO/.worktrees"` 가 이 디렉터리를 통째로 지우기 전이어야 한다.)
git -C "$REPO" worktree remove --force "$REPO/.worktrees/beta" 2>/dev/null || true
rm -f "$(cd "$REPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_path')"
bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title beta --size large --source-fr -
st="$(grep '^status=' "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state")"
[[ "$st" == "status=검증 중" ]] \
  && pass "진행된 권위를 착수 값으로 되돌리지 않는다" || fail "권위 유실: $st"

# (c) 워킹트리가 committed 와 다르면(작성 후 commit 실패·파일 유실) 무변경 + 안내로 끝난다
#     문자열만이 아니라 대상 파일·index 보존을 함께 본다
echo "drift" >> "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state"
b_file="$(cat "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state")"
# index 보존은 status --porcelain 으로 증명되지 않는다 — staged blob 이 바뀌어도 같은 M 이 나온다.
# 경로·mode·OID 를 그대로 비교한다.
b_idx="$(git -C "$REPO/.worktrees/beta" ls-files --stage)"
if out="$(bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title beta --size large --source-fr - 2>&1)"; then
  fail "증명 불가 상태인데 진행했다"
else
  [[ "$out" == *"커밋"* ]] \
    && [[ "$(cat "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state")" == "$b_file" ]] \
    && [[ "$(git -C "$REPO/.worktrees/beta" ls-files --stage)" == "$b_idx" ]] \
    && pass "증명 불가는 무변경 + 복구 안내" || fail "증명 불가 보존"
fi

# (d) 구형 alpha 상태가 기본 브랜치에 남아 있어도 새 beta 착수가 막히지 않는다
#     새 ref 에는 고유 커밋이 없으므로 committed task-state 는 '물려받은 값' 이다 (판정 b)
# (brief 서술만 있고 코드가 없던 슬롯이다 — 2026-09 final diff review I1 이 이 판정
#  자체가 미구현이었음을 지적했다. b 와 g(소유권 불명확) 를 가르는 유일한 차이는
#  "그 ref 가 first-parent 이력에 있는가" 이므로, 실제로 그 상태를 만들어야 한다.
#  기본 브랜치 자체의 task-state 를 구형 값으로 오염시켜 커밋한다(이 재설계에서
#  promote 는 절대 이렇게 하지 않는다 — 이 테스트 전용 재현이다). 그 뒤 만드는
#  fr/gamma 는 고유 커밋이 없으므로 그 오염값을 그대로 물려받는다.)
sed -i.bak 's/^short-title=.*/short-title=alpha/' "$REPO/rd-workflow-workspace/.lifecycle/task-state" && rm -f "$REPO/rd-workflow-workspace/.lifecycle/task-state.bak"
git -C "$REPO" add rd-workflow-workspace/.lifecycle/task-state
git -C "$REPO" commit -q -m "구형 잔여 재현 (테스트 전용)"
git -C "$REPO" branch fr/gamma main
bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title gamma --size large --source-fr -
gst="$(grep '^short-title=' "$REPO/.worktrees/gamma/rd-workflow-workspace/.lifecycle/task-state")"
[[ "$gst" == "short-title=gamma" ]] \
  && pass "물려받은 구형 상태(short-title=alpha)는 identity 를 묻지 않고 신규 초기화된다 (판정 b)" \
  || fail "판정 b 미구현 의심: $gst"

# (d2) 판정 b 는 이력이 길어도 first-parent 포함 여부를 정확히 판정한다 (SIGPIPE 회귀)
#      `rev-list | grep -qx` 는 출력이 파이프 버퍼(64 KiB)를 넘으면 grep 이 먼저 끝나
#      rev-list 가 SIGPIPE 로 죽고 pipefail 이 판정을 뒤집는다. 이력이 짧은 기존 fixture 는
#      버퍼 근처라 경쟁을 가끔만 일으켜 못 잡는다. 비용: fast-import 약 1초 + promote 1회.
#      (d) 가 만든 오염 task-state 를 물려받은 사본에서 진행하므로 뒤 케이스에 영향이 없다.
LONG="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$LONG" && -d "$LONG" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
LONG="$(cd "$LONG" && pwd -P)"
_ast_cleanup+=("$LONG")
cp -cR "$REPO/." "$LONG/" 2>/dev/null || cp -R "$REPO/." "$LONG/"
{
  for _i in $(seq 1 3000); do
    printf 'commit refs/heads/main\ncommitter t <t@t> %d +0000\ndata 2\nx\n' "$((1900000000 + _i))"
    [[ "$_i" -eq 1 ]] && printf 'from refs/heads/main^0\n'
    printf '\n'
  done
} | git -C "$LONG" fast-import --quiet
git -C "$LONG" branch fr/delta main
long_rc=0
long_out="$(cd "$LONG" && bash "$LONG/rd-workflow/scripts/lifecycle/promote.sh" --short-title delta --size large --source-fr - 2>&1)" || long_rc=$?
dst="$(grep '^short-title=' "$LONG/.worktrees/delta/rd-workflow-workspace/.lifecycle/task-state" 2>/dev/null || true)"
if [[ "$long_rc" -eq 0 && "$dst" == "short-title=delta" ]]; then
  pass "긴 first-parent 이력(3,000커밋)에서도 물려받은 상태는 신규 초기화된다 (판정 b, SIGPIPE 회귀)"
else
  fail "판정 b SIGPIPE 오판 의심: rc=$long_rc $(printf '%s\n' "$long_out" | tail -n 3)"
fi

# (e) merge 후 tag 전 중단 + 색인·worktree 유실 → 초기화하지 않고 발행 확인 필요 (판정 c)
#     alpha 를 진행 상태로 만든 뒤 merge 만 하고 tag 는 만들지 않는다
# (brief 서술은 "alpha" 라 썼지만 아래 코드는 "eps" 를 참조한다 — 이 슬롯도 착수 코드가
#  생략됐으므로 실제로 fr/eps 를 먼저 만든다.)
bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title eps --size large --source-fr -
git -C "$REPO" merge --no-ff -q fr/eps -m "merge: eps"
git -C "$REPO" worktree remove --force "$REPO/.worktrees/eps"
rm -f "$(cd "$REPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_path')"
eps_blob="$(git -C "$REPO" show fr/eps:rd-workflow-workspace/.lifecycle/task-state)"
if out="$(bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title eps --size large --source-fr - 2>&1)"; then
  fail "merge 후 tag 전 잔여인데 새로 착수했다"
else
  [[ "$out" == *"발행 확인"* ]] \
    && [[ "$(git -C "$REPO" show fr/eps:rd-workflow-workspace/.lifecycle/task-state)" == "$eps_blob" ]] \
    && pass "merge 후 tag 전 잔여는 권위 보존 + 발행 확인 필요" || fail "판정 c (tag 전)"
fi

# (f) 정상 발행(merge + 규약 tag + 원격 반영) 후 잔여 → 권위 보존 + 정리 대기 (판정 c)
_blk_leave
) >"$_BLK_DIR/promote-wt.out" 2>"$_BLK_DIR/promote-wt.err" &
_blk_started promote-wt
fi

# 블록 promote-wt2 — 경로 검증·.worktrees 자동 생성·공백 경로·D6(worktree_root)·branch-only 잔여 (새 저장소).
if _blk_want promote-wt2; then
(
_blk_enter promote-wt2
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
REPO="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (promote 경로 케이스 저장소)" >&2; exit 1; }
[[ -n "$REPO" && -d "$REPO" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (promote 경로 케이스 저장소)" >&2; exit 1; }
REPO="$(cd "$REPO" && pwd -P)"
_ast_cleanup+=("$REPO")
seed_repo "$REPO"

# 잘못된 --worktree-path 는 branch 를 남기지 않는다 (경로 검증이 branch 생성보다 앞)
#   set -e 아래에서 `cmd; rc=$?` 는 rc 에 도달하지 못한다. if 로 감싼다.
if bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title zeta --size large \
     --source-fr - --worktree-path /nonexistent-parent/zeta 2>/dev/null; then
  fail "잘못된 경로인데 promote 가 성공했다"
else
  git -C "$REPO" rev-parse --verify fr/zeta >/dev/null 2>&1 \
    && fail "경로 오류인데 잔여 branch 가 남았다" \
    || pass "경로 오류는 잔여 branch 를 남기지 않는다"
fi

# 새 저장소에 .worktrees 가 없어도 첫 착수가 성공한다
rm -rf "$REPO/.worktrees"
bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title eta --size large --source-fr -
[[ -d "$REPO/.worktrees/eta" ]] && pass ".worktrees 부모를 자동 생성한다" || fail "부모 생성"

# 공백이 든 경로에서도 동작한다 (명시 경로는 부모가 있어야 하므로 먼저 만든다)
mkdir -p "$REPO/with space"
bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title theta --size large \
  --source-fr - --worktree-path "$REPO/with space/theta"
[[ -d "$REPO/with space/theta" ]] && pass "공백 경로 지원" || fail "공백 경로"

# --- spec D6: workflow.json 의 worktree_root override ---
# (문서 작업 중 발견된 누락 — promote.sh 가 .worktrees 를 하드코딩하고 있었다.)
mkdir -p "$REPO/rd-workflow/config"
printf '{\n  "worktree_root": "custom-root"\n}\n' > "$REPO/rd-workflow/config/workflow.json"
# 부모 디렉터리를 일부러 만들지 않는다 — override 경로도 순정 기본 경로와 같이
# 자동 생성돼야 한다(사용자가 매 착수마다 mkdir 을 선행하지 않게).
[[ -e "$REPO/custom-root" ]] && fail "D6 전제 붕괴: custom-root 가 이미 있어 자동 생성을 검증하지 못한다"
bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title hotel --size large --source-fr -
if [[ -d "$REPO/custom-root/hotel" && ! -e "$REPO/.worktrees/hotel" ]]; then
  pass "worktree_root override 가 기본 경로를 대체한다(D6)"
else
  fail "D6: worktree_root override 미적용 (custom-root/hotel 없음 또는 옛 기본 경로에도 생성됨)"
fi

# --worktree-path 명시 인자가 override 보다 우선한다(기존 우선순위 불변)
mkdir -p "$REPO/explicit-india"
bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title india --size large \
  --source-fr - --worktree-path "$REPO/explicit-india/india"
[[ -d "$REPO/explicit-india/india" ]] \
  && pass "--worktree-path 가 worktree_root override 보다 우선한다" \
  || fail "D6: --worktree-path 우선순위 붕괴"

# workflow.json 은 있는데 worktree_root 키만 없는 경우 기존 기본 동작이 그대로인지(회귀).
# 파일을 지우면 `-f` 분기 자체를 건너뛰어 키 파싱 경로를 검사하지 못한다 — 파일 부재
# 쪽은 이 절 위쪽의 eta·theta 케이스가 이미 지나므로, 여기서는 파일을 남긴 채 키만 뺀다.
printf '{\n  "default_branch": "main"\n}\n' > "$REPO/rd-workflow/config/workflow.json"
bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title juliet --size large --source-fr -
[[ -d "$REPO/.worktrees/juliet" ]] \
  && pass "worktree_root 키 부재 시 기존 .worktrees 기본 경로 유지(회귀)" \
  || fail "D6 회귀: worktree_root 부재인데 기본 경로가 깨짐"

# branch-only 잔여(판정 2)에서 재실행이 git branch 중복으로 죽지 않는다
git -C "$REPO" branch fr/iota main
bash "$REPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title iota --size large --source-fr -
[[ -d "$REPO/.worktrees/iota" ]] && pass "branch-only 잔여에서 재개한다" || fail "판정 2"
_blk_leave
) >"$_BLK_DIR/promote-wt2.out" 2>"$_BLK_DIR/promote-wt2.err" &
_blk_started promote-wt2
fi

# 블록 promote-launch — 기동 예약·기동 결과·token 경쟁·락 재시도 (RLREPO 한 저장소를 잇는다).
if _blk_want promote-launch; then
(
_blk_enter promote-launch
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
# --- 기동 예약(launch-token) — 실제 herdr 없이 예약·완료-기록 로직만 태운다 ---
# test_lifecycle.sh 최상단의 RD_CHILD_SESSION=1 이
# `session_launch` 를 항상 깊이-1 조기 반환으로 보내므로, 이 파일의 다른 promote
# 호출은 전부 launch=none 경로만 타고 예약(launch=launching+token)·완료 시 token
# 일치 기록 로직을 전혀 실행하지 않는다. `RD_LAUNCH_STUB` seam(session_launch.sh)
# 으로 herdr 를 대신할 대역 실행 파일을 꽂아 이 로직만 독립적으로 검증한다.
# **실제 herdr 는 이 블록에서도 호출되지 않는다** — 대역이 herdr 를 대신한다.
RLREPO="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$RLREPO" && -d "$RLREPO" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
RLREPO="$(cd "$RLREPO" && pwd -P)"
_ast_cleanup+=("$RLREPO")
seed_repo "$RLREPO"

# 대역 1 — 그냥 ok 를 낸다. 예약(launching+token) → session_launch 호출(대역) →
# 완료 기록(launch=ok, 같은 token) 경로가 전부 실행되는지 본다.
RL_STUB_OK="$RLREPO/stub-ok.sh"
printf '#!/usr/bin/env bash\nprintf "ok\\n"\n' > "$RL_STUB_OK"
chmod +x "$RL_STUB_OK"
rl_ok_out="$(RD_LAUNCH_STUB="$RL_STUB_OK" bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" \
  --short-title launchok --size large --source-fr - 2>&1)"
printf '%s\n' "$rl_ok_out"
[[ "$rl_ok_out" != *"herdr 에이전트 이름"* ]] \
  && pass "32자 이하 slug 는 herdr 에이전트 이름 줄을 내지 않는다" || fail "짧은 slug 에 이름 줄 출력"
rl_launch="$(cd "$RLREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get launchok launch')"
[[ "$rl_launch" == "ok" ]] \
  && pass "기동 예약 → token 일치 시 결과를 기록한다(ok)" || fail "예약-확정 불일치: launch=$rl_launch"
# 자동 기동이 된 경우(ok)는 손으로 세션을 열지 않으므로 수동 인계 문구를 내지 않는다(none 일 때만).
[[ "$rl_ok_out" == *"promote: 세션 기동 결과 — ok"* && "$rl_ok_out" != *"새 세션에 붙여 넣을 인계 문구"* ]] \
  && pass "기동 결과 ok 면 수동 인계 문구를 내지 않는다" || fail "기동 ok 인데 수동 인계 문구: $rl_ok_out"

# T11 — 기동이 메타 파일에 남긴 사유·인계 전달 상태를 색인 행과 promote 출력으로 옮긴다
#        (launch-handoff-enter-recovery change spec D4). 대역이 실제 기동 함수처럼 메타 파일에 덧붙인다.
RL_STUB_WHY="$RLREPO/stub-why.sh"
cat > "$RL_STUB_WHY" <<'STUBEOF'
#!/usr/bin/env bash
printf 'launch-reason=agent prompt 확인 실패(agent_prompt_stalled, rc=1)\nlaunch-handoff=uncertain\n' >> "$RD_LAUNCH_META_FILE"
printf 'unknown\n'
STUBEOF
chmod +x "$RL_STUB_WHY"
rl_why_out="$(RD_LAUNCH_STUB="$RL_STUB_WHY" bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" \
  --short-title launchwhy --size large --source-fr - 2>&1)"
[[ "$rl_why_out" == *"promote: 기동 사유 — agent prompt 확인 실패(agent_prompt_stalled, rc=1)"* ]] \
  && pass "promote 출력에 기동 사유 줄이 나온다(T11)" || fail "T11 기동 사유 줄 없음: $rl_why_out"
[[ "$rl_why_out" == *"promote: 세션 기동 결과 — unknown"* && "$rl_why_out" != *"새 세션에 붙여 넣을 인계 문구"* ]] \
  && pass "기동 결과 unknown 이면 수동 인계 문구를 내지 않는다" || fail "기동 unknown 인데 수동 인계 문구: $rl_why_out"
rl_why_idx="$(cd "$RLREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; printf "%s|%s|%s" "$(tasks_index_get launchwhy launch)" "$(tasks_index_get launchwhy launch-reason)" "$(tasks_index_get launchwhy launch-handoff)"')"
[[ "$rl_why_idx" == "unknown|agent prompt 확인 실패(agent_prompt_stalled, rc=1)|uncertain" ]] \
  && pass "색인 행에 launch-reason·launch-handoff 가 남는다(T11)" || fail "T11 색인: $rl_why_idx"

# 기동 실패(failed)도 수동 인계 문구를 내지 않는다(none 일 때만). 실패 안내는 기동 결과 줄의 힌트가 맡는다.
RL_STUB_FAIL="$RLREPO/stub-fail.sh"
printf '#!/usr/bin/env bash\nprintf "failed\\n"\n' > "$RL_STUB_FAIL"
chmod +x "$RL_STUB_FAIL"
rl_fail_out="$(RD_LAUNCH_STUB="$RL_STUB_FAIL" bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" \
  --short-title launchfail --size large --source-fr - 2>&1)" || true
[[ "$rl_fail_out" == *"promote: 세션 기동 결과 — failed"* && "$rl_fail_out" != *"새 세션에 붙여 넣을 인계 문구"* ]] \
  && pass "기동 결과 failed 면 수동 인계 문구를 내지 않는다" || fail "기동 failed 인데 수동 인계 문구: $rl_fail_out"

# 32자 초과 slug — 잘린 herdr 에이전트 이름을 경고·기동 결과 뒤에 낸다.
# 가짜 herdr(rc 0)와 HERDR_ENV=1 로 session_backend_usable herdr 를 참으로 만든다(기동은 대역이 맡는다).
RL_FAKE_BIN="$RLREPO/fakebin"
mkdir -p "$RL_FAKE_BIN"
printf '#!/usr/bin/env bash\nexit 0\n' > "$RL_FAKE_BIN/herdr"
chmod +x "$RL_FAKE_BIN/herdr"
rl_long_out="$(PATH="$RL_FAKE_BIN:$PATH" HERDR_ENV=1 HC_TERMINAL_ID= RD_CHILD_SESSION= RD_LAUNCH_STUB="$RL_STUB_OK" bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" \
  --short-title abcdefghij-abcdefghij-abcdefghij-abcdefg --size large --source-fr - 2>&1)"
printf '%s\n' "$rl_long_out"
[[ "$rl_long_out" == *"promote: slug 가 32자를 넘어 herdr 에이전트 이름은 abcdefghij-abcdefghij-abcdefghij 로 잘립니다"* ]] \
  && pass "slug 33자 이상이면 잘림 경고를 낸다" || fail "잘림 경고 없음"
[[ "$rl_long_out" == *"promote: herdr 에이전트 이름 — abcdefghij-abcdefghij-abcdefghij"* ]] \
  && pass "기동 결과 뒤에 herdr 에이전트 이름 줄을 낸다" || fail "에이전트 이름 줄 없음"

# 대역 2 — 기동 "도중"(대역이 실행되는 시점) 다른 프로세스가 이 slug 의
# launch-token 을 경쟁적으로 덮어썼다고 흉내낸다. promote 가 자신이 예약한 token 과
# 다른 것을 보면 결과를 쓰지 않아야 한다 — 그러지 않으면 오래된 기동 결과가 그
# 경쟁자의 새 예약을 덮어써 "확인 필요" 상태가 조용히 사라진다.
RL_STUB_RACE="$RLREPO/stub-race.sh"
cat > "$RL_STUB_RACE" <<STUBEOF
#!/usr/bin/env bash
cd "$RLREPO" || exit 1
project_root="$RLREPO"
source "$RLREPO/rd-workflow/scripts/lifecycle/_tasks_index.sh"
if tasks_lock_acquire stub-race "\$2"; then
  tasks_index_upsert "\$2" launch-token=competitor-token
  tasks_lock_release
fi
printf 'ok\n'
STUBEOF
chmod +x "$RL_STUB_RACE"
RD_LAUNCH_STUB="$RL_STUB_RACE" bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" \
  --short-title race --size large --source-fr -
rl_race_launch="$(cd "$RLREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get race launch')"
rl_race_token="$(cd "$RLREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get race launch-token')"
[[ "$rl_race_launch" != "ok" && "$rl_race_token" == "competitor-token" ]] \
  && pass "launch-token 불일치 시 기동 결과를 기록하지 않는다(경쟁자 예약 보존)" \
  || fail "token 불일치 보호 실패: launch=$rl_race_launch token=$rl_race_token"

# --- 결과 기록 락 재시도 (spec D5) — 일시 경합은 재시도로 기록하고, 지속 경합은 ok 를 단정하지 않는다 ---
# promote 가 예약 단계에서 락을 이미 쥐었다 놓은 뒤이므로, 점유는 기동 대역이 **락 밖
# 기동 구간에서** 만든다(그래야 12단계 결과 기록 락만 경합한다). 점유자는 살아 있는
# pid 를 owner 에 적은 락 디렉터리다(tasks_lock_acquire 가 rc=1 로 본다).
RL_LOCKDIR="$(cd "$RLREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_shared_dir')/tasks.lock"
RL_STUB_HOLD="$RLREPO/stub-hold.sh"
cat > "$RL_STUB_HOLD" <<STUBEOF
#!/usr/bin/env bash
# \$RL_HOLD_SECS 초 동안 락을 점유한다. 점유 sleep 의 pid 는 \$RL_HOLD_PID 파일에 남긴다.
mkdir "$RL_LOCKDIR"
nohup sleep "\$RL_HOLD_SECS" >/dev/null 2>&1 &
printf '%s\n' "\$!" > "\$RL_HOLD_PID"
printf 'pid=%s\ncmd=hold\nslug=x\nstarted-at=t\n' "\$!" > "$RL_LOCKDIR/owner"
printf 'ok\n'
STUBEOF
chmod +x "$RL_STUB_HOLD"
# L1 — promote 가 점유된 락을 한 번 보고 재시도하려고 쉴 때(sleep 0.25) 락을 놓는다. 백그라운드에서 시간을 맞춰 놓으면 느린
# 컴퓨터에서 제품의 재시도(약 5초)가 먼저 끝난다. 점유자로 적는 pid 는 이 시험 셸이라 재시도하는 동안 늘 살아 있다.
cat > "$RLREPO/stub-hold-release.sh" <<STUBEOF
#!/usr/bin/env bash
mkdir "$RL_LOCKDIR"
printf 'pid=%s\ncmd=hold\nslug=x\nstarted-at=t\n' "$$" > "$RL_LOCKDIR/owner"
printf 'ok\n'
STUBEOF
mkdir "$RLREPO/l1-bin"
cat > "$RLREPO/l1-bin/sleep" <<STUBEOF
#!/usr/bin/env bash
if [[ "\$1" == 0.25 && -d "$RL_LOCKDIR" ]]; then rm -r "$RL_LOCKDIR"; fi
exec /bin/sleep "\$@"
STUBEOF
chmod +x "$RLREPO/stub-hold-release.sh" "$RLREPO/l1-bin/sleep"
out="$(PATH="$RLREPO/l1-bin:$PATH" RD_LAUNCH_STUB="$RLREPO/stub-hold-release.sh" bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" \
    --short-title lockl1 --size large --source-fr - 2>&1)" || true
rl_l1="$(cd "$RLREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get lockl1 launch')"
[[ "$rl_l1" == "ok" && "$out" == *"세션 기동 결과 — ok"* ]] \
  && pass "일시 락 경합은 재시도로 기록한다(L1)" || fail "L1: 일시 경합 재시도 — launch=$rl_l1: $out"
rm -rf "$RL_LOCKDIR"

# L2 — 계속 점유 → 기록 포기, 요약에 ok 를 내지 않고 복구 명령을 보인다(약 5초).
rl_hold_secs="60.$(printf '%05d%05d' "$(( $$ % 100000 ))" "$RANDOM")"   # 소수부가 실행마다 달라, 명령줄만 보고도 이 실행의 점유자인지 가린다
out="$(RL_HOLD_SECS="$rl_hold_secs" RL_HOLD_PID="$RLREPO/hold.pid" RD_LAUNCH_STUB="$RL_STUB_HOLD" \
    bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title lockl2 --size large --source-fr - 2>&1)" || true
# 점유 sleep 이 먼저 끝났으면 그 번호는 남의 것일 수 있어, 명령이 맞을 때만 끝낸다.
rl_hold="$(cat "$RLREPO/hold.pid" 2>/dev/null)" || true
[[ -z "$rl_hold" || "$(ps -o command= -p "$rl_hold" 2>/dev/null)" != "sleep $rl_hold_secs" ]] || kill "$rl_hold" 2>/dev/null || true
rm -rf "$RL_LOCKDIR"
rl_l2="$(cd "$RLREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get lockl2 launch')"
[[ "$rl_l2" == "launching" && "$out" == *"상태 기록 미완료"* && "$out" == *"resolve-launch lockl2"* \
  && "$out" != *"세션 기동 결과 — ok"* ]] \
  && pass "지속 락 경합이면 기록 미완료로 알리고 ok 를 단정하지 않는다(L2)" || fail "L2: 지속 경합 요약 — launch=$rl_l2: $out"
_blk_leave
) >"$_BLK_DIR/promote-launch.out" 2>"$_BLK_DIR/promote-launch.err" &
_blk_started promote-launch
fi

# 블록 promote-launch2 — --handoff·D2·D2b·D3. 케이스마다 새 slug 를 써 promote-launch 와 다른 저장소에서 돈다.
if _blk_want promote-launch2; then
(
_blk_enter promote-launch2
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
RLREPO="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (--handoff 저장소)" >&2; exit 1; }
[[ -n "$RLREPO" && -d "$RLREPO" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (--handoff 저장소)" >&2; exit 1; }
RLREPO="$(cd "$RLREPO" && pwd -P)"
_ast_cleanup+=("$RLREPO")
seed_repo "$RLREPO"

# --- --handoff (확정 결정 인계 파일) — 기록 시점·재호출 보호·재시도·사전 검증 ---
# 대역이 **기동 호출 시점에** worktree 의 handoff.md 를 복사해 둔다. 기록이 기동보다
# 늦으면 대역이 빈손으로 돌아가 seen-handoff 가 원본과 달라진다(FR 본질: 기동 후 보강).
RL_STUB_HANDOFF="$RLREPO/stub-handoff.sh"
cat > "$RL_STUB_HANDOFF" <<STUBEOF
#!/usr/bin/env bash
rm -f "$RLREPO/seen-handoff"
cp "\$1/rd-workflow-workspace/.lifecycle/handoff.md" "$RLREPO/seen-handoff" 2>/dev/null || true
printf 'ok\n'
STUBEOF
chmod +x "$RL_STUB_HANDOFF"
HAND1_WT="$RLREPO/.worktrees/hand1"
HAND1_FILE="$HAND1_WT/rd-workflow-workspace/.lifecycle/handoff.md"

# T1 — 기록이 기동보다 먼저이고 내용이 원본과 같다.
printf 'D1: 결정\n' > "$RLREPO/h.md"
if out="$(RD_LAUNCH_STUB="$RL_STUB_HANDOFF" bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" \
    --short-title hand1 --size large --source-fr - --handoff "$RLREPO/h.md" 2>&1)" \
  && cmp -s "$RLREPO/seen-handoff" "$RLREPO/h.md" \
  && [[ "$out" == *"인계 기록 — ok"* ]]; then
  pass "--handoff 기록이 기동보다 먼저이고 내용이 원본과 같다(T1)"
else
  fail "T1: 기록이 기동보다 먼저 — 대역이 기동 시점에 원본과 같은 인계 파일을 보지 못했다: $out"
fi
# 인계 파일이 있어도 자동 기동이 됐으면(ok) 수동 안내(인계 파일 줄·붙여 넣을 문구)를 내지 않는다.
[[ "$out" == *"promote: 세션 기동 결과 — ok"* && "$out" != *"새 세션에 붙여 넣을 인계 문구"* && "$out" != *"promote: 인계 파일 — "* ]] \
  && pass "인계 파일이 있어도 기동 결과 ok 면 수동 인계 안내를 내지 않는다(T1)" || fail "T1 기동 ok 인데 수동 인계 안내: $out"

# T3 — 살아 있는 worktree + 미확정 기동(unknown) 에 다른 내용으로 재호출 → 거부·파일 불변.
(cd "$RLREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert hand1 launch=unknown')
printf 'D1: 바뀐 결정\n' > "$RLREPO/h2.md"
if out="$(RD_LAUNCH_STUB="$RL_STUB_HANDOFF" bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" \
    --short-title hand1 --size large --source-fr - --handoff "$RLREPO/h2.md" 2>&1)"; then
  fail "T3: 파일 불변 — 미확정 세션이 있는데 재호출이 성공했다: $out"
elif cmp -s "$HAND1_FILE" "$RLREPO/h.md" \
  && [[ "$out" == *"resolve-launch hand1"* ]] \
  && [[ "$out" != *"이미 진행 중입니다"* ]]; then
  pass "미확정 세션이 있으면 --handoff 재호출을 거부하고 기존 인계 파일을 보존한다(T3)"
else
  fail "T3: 파일 불변 — 기존 인계 파일 또는 안내 문구가 기대와 다르다: $out"
fi

# T3b — 기동 실패(failed) 뒤 다른 내용으로 재호출 → 교체 후 기동(D12 복구 경로).
#   T12 — 앞선 기동의 사유·전달 상태를 심어 두고, 사유 없는 새 기동(ok)이 두 키를 지우는지도 본다.
(cd "$RLREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert hand1 launch=failed "launch-reason=옛 사유" launch-handoff=uncertain')
if out="$(RD_LAUNCH_STUB="$RL_STUB_HANDOFF" bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" \
    --short-title hand1 --size large --source-fr - --handoff "$RLREPO/h2.md" 2>&1)" \
  && cmp -s "$HAND1_FILE" "$RLREPO/h2.md" \
  && cmp -s "$RLREPO/seen-handoff" "$RLREPO/h2.md"; then
  pass "기동 실패 뒤 --handoff 재호출이 인계 파일을 교체하고 기동한다(T3b)"
else
  fail "T3b: 재호출이 교체한다 — 살아 있는 worktree 의 인계 파일이 새 내용으로 바뀌지 않았다: $out"
fi
rl_h1_idx="$(cd "$RLREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; printf "%s|%s|%s" "$(tasks_index_get hand1 launch)" "$(tasks_index_get hand1 launch-reason)" "$(tasks_index_get hand1 launch-handoff)"')"
[[ "$rl_h1_idx" == "ok||" ]] \
  && pass "새 기동이 앞선 기동의 launch-reason·launch-handoff 를 지운다(T12)" || fail "T12 색인: $rl_h1_idx"

# T3c — 인계 파일 자리에 디렉터리가 남아 있으면 mv 가 그 안으로 옮기고 성공한다.
# 그대로 두면 "ok" 를 내고 기동하지만 고정 경로에는 파일이 없다(FR 본질 재현).
(cd "$RLREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert hand1 launch=failed')
rm -f "$HAND1_FILE" && mkdir "$HAND1_FILE"
if out="$(RD_LAUNCH_STUB="$RL_STUB_HANDOFF" bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" \
    --short-title hand1 --size large --source-fr - --handoff "$RLREPO/h.md" 2>&1)" \
  || [[ "$out" == *"인계 기록 — ok"* ]] \
  || [[ "$(cd "$RLREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get hand1 launch')" =~ ^(launching|ok)$ ]]; then
  fail "T3c: 일반 파일 아닌 인계 자리 거부 — 디렉터리 자리에 기록을 성공으로 쳤다: $out"
else
  pass "인계 파일 자리가 디렉터리면 기록 실패로 끝내고 기동하지 않는다(T3c)"
fi
rm -rf "$HAND1_FILE" && cp "$RLREPO/h2.md" "$HAND1_FILE"

# T4 — 입력 부재는 브랜치·worktree 를 만들기 전에 중단한다.
if out="$(RD_LAUNCH_STUB="$RL_STUB_HANDOFF" bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" \
    --short-title hand2 --size large --source-fr - --handoff "$RLREPO/없음.md" 2>&1)"; then
  fail "T4: 브랜치·worktree 부재 — 없는 인계 파일로 착수가 성공했다: $out"
elif [[ -z "$(git -C "$RLREPO" branch --list fr/hand2)" && ! -e "$RLREPO/.worktrees/hand2" ]]; then
  pass "--handoff 입력 부재는 브랜치·worktree 생성 전에 중단한다(T4)"
else
  fail "T4: 브랜치·worktree 부재 — 검증 전에 브랜치 또는 worktree 가 만들어졌다: $out"
fi
# 빈 값(`--handoff "$F"` 에서 F 가 빔)을 "인계 없음" 으로 받으면 결정이 조용히 사라진다.
if out="$(RD_LAUNCH_STUB="$RL_STUB_HANDOFF" bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" \
    --short-title hand3 --size large --source-fr - --handoff "" 2>&1)" \
  || [[ -n "$(git -C "$RLREPO" branch --list fr/hand3)" || -e "$RLREPO/.worktrees/hand3" ]]; then
  fail "T4: 빈 --handoff 값 거부 — 빈 값으로 착수가 진행됐다: $out"
else
  pass "--handoff 빈 값은 브랜치·worktree 생성 전에 중단한다(T4)"
fi

# --- D2: reinit_noattach 는 등록된 worktree 경로를 대상으로 삼는다 ---
# TARGET_DIR 선택이 NEED_ATTACH 로만 게이트돼 있으면
# worktree 는 이미 살아 있고 내용만 미초기화인 상태(reinit_noattach, NEED_ATTACH=0)
# 에서 색인/인자 경로를 무시하고 기본 경로(.worktrees/<slug>)로 떨어진다 — 그 작업이
# 명시 경로로 만들어졌다면 9단계가 존재하지 않는 경로에서 죽고, I6 트랩이 존재하지도
# 않는 경로를 "보존 대상" 이라며 재시도를 안내해 재시도 루프가 된다. RLREPO 를 재사용
# 한다(그 자체 checkout 은 여전히 main 이라 무관하다).
D2_CUSTOM="$RLREPO/custom-delta"
git -C "$RLREPO" branch fr/delta main
git -C "$RLREPO" worktree add "$D2_CUSTOM" fr/delta >/dev/null
bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title delta --size large --source-fr -
if [[ -f "$D2_CUSTOM/rd-workflow-workspace/.lifecycle/task-state" ]] \
  && grep -qx 'short-title=delta' "$D2_CUSTOM/rd-workflow-workspace/.lifecycle/task-state" \
  && [[ ! -e "$RLREPO/.worktrees/delta" ]]; then
  pass "reinit_noattach 는 실제 등록된 worktree(WT_ALIVE_PATH)를 대상 삼는다(D2)"
else
  fail "D2: 명시 경로로 이미 살아 있는 worktree 의 대상 경로 유실"
fi

# --- D2b: reinit_noattach + --no-worktree 는 거부한다 ---
# worktree 가 이미 살아 있는 작업에 --no-worktree 를 주면 현재 체크아웃(main)이 작업 자리로
# 취급돼 착수 기록 커밋이 기본 브랜치에 생긴다. 상태 변경 없이 거부하고 --no-worktree 를
# 빼라고 안내해야 한다. RLREPO 를 재사용한다(checkout 은 main).
git -C "$RLREPO" branch fr/eps main
git -C "$RLREPO" worktree add "$RLREPO/eps-wt" fr/eps >/dev/null
D2B_MAIN_BEFORE="$(git -C "$RLREPO" rev-list --count main)"
D2B_RC=0
D2B_OUT="$(bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title eps --size large --source-fr - --no-worktree 2>&1)" || D2B_RC=$?
D2B_MAIN_AFTER="$(git -C "$RLREPO" rev-list --count main)"
[[ "$D2B_RC" -eq 1 ]] \
  && pass "reinit_noattach + --no-worktree 는 rc 1 로 거부한다(D2b)" \
  || fail "D2b: rc == 1 아님(rc=$D2B_RC): $D2B_OUT"
[[ "$D2B_MAIN_BEFORE" == "$D2B_MAIN_AFTER" ]] \
  && pass "거부 시 main 커밋 수 불변(D2b)" \
  || fail "D2b: main 커밋 수 불변 아님($D2B_MAIN_BEFORE -> $D2B_MAIN_AFTER)"
if [[ "$D2B_OUT" == *"--no-worktree 를 빼고"* && "$D2B_OUT" == *"eps-wt"* ]]; then
  pass "거부 안내에 --no-worktree 제거와 worktree 경로가 있다(D2b)"
else
  fail "D2b: 안내 문구 누락: $D2B_OUT"
fi

# --- D3: session_probe 의 unknown 을 dead 로 취급하지 않는다 ---
# 색인의 launch=ok 인데 session_probe 가 alive 도
# dead 도 아닌 unknown(조회 불가)을 내면, "확인 전에는 기동하지 않는다" 는 launching·
# unknown 과 같은 경로로 가야 한다. 이 스위트는 HERDR_ENV 를 전역 차단(파일 상단)
# 했으므로 session_probe 는 herdr 부재로 **항상 unknown** 을 낸다 — 그 사실 자체를
# seam 으로 쓴다: worktree 를 잃되(그래서 resume 판정) 색인의 launch=ok 는 보존한
# 채 재실행했을 때, D3 수정 전이라면 probe=unknown 을 dead 로 오판해 재기동을
# 시도하고(RD_CHILD_SESSION=1 이 그 시도를 실제 herdr 없이 launch=none 으로 귀결시켜
# 관측 가능하다) launch=ok 가 사라진다.
RL_STUB_OK2="$RLREPO/stub-ok2.sh"
printf '#!/usr/bin/env bash\nprintf "ok\\n"\n' > "$RL_STUB_OK2"
chmod +x "$RL_STUB_OK2"
RD_LAUNCH_STUB="$RL_STUB_OK2" bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" \
  --short-title foxtrot --size large --source-fr -
git -C "$RLREPO" worktree remove --force "$RLREPO/.worktrees/foxtrot"
fx_launch_before="$(cd "$RLREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get foxtrot launch')"
if [[ "$fx_launch_before" != "ok" ]]; then
  fail "D3 사전조건 실패 — 색인에 launch=ok 가 없음(got=$fx_launch_before)"
else
  bash "$RLREPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title foxtrot --size large --source-fr -
  fx_launch_after="$(cd "$RLREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get foxtrot launch')"
  [[ "$fx_launch_after" == "ok" ]] \
    && pass "probe=unknown 은 dead 로 취급하지 않고 재기동을 보류한다(D3, launch=ok 보존)" \
    || fail "D3: probe unknown 이 dead 로 처리돼 재기동됨(launch=$fx_launch_after)"
fi
_blk_leave
) >"$_BLK_DIR/promote-launch2.out" 2>"$_BLK_DIR/promote-launch2.err" &
_blk_started promote-launch2
fi

# 블록 rollback1 — promote_rollback.sh 대상 선택·기본 체크아웃 작업·F5·F1 (RBREPO 를 잇는다).
if _blk_want rollback1; then
(
_blk_enter rollback1
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
echo "== promote_rollback.sh — 작업 대상 선택 (Task 5) =="

RBREPO="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$RBREPO" && -d "$RBREPO" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
RBREPO="$(cd "$RBREPO" && pwd -P)"
_ast_cleanup+=("$RBREPO")
seed_repo "$RBREPO"

bash "$RBREPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title alpha --size large --source-fr -
bash "$RBREPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title beta --size large --source-fr -

# 작업 2건 상태에서 대상 없이 부르면 nonzero + 두 작업의 ref·task-state·색인이 전후 동일
snap() { git -C "$RBREPO" rev-parse fr/alpha fr/beta; \
         cat "$RBREPO/.worktrees/alpha/rd-workflow-workspace/.lifecycle/task-state" \
             "$RBREPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state"; \
         cat "$(cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_path')"; }
before="$(snap)"
if out="$(bash "$RBREPO/rd-workflow/scripts/lifecycle/promote_rollback.sh" 2>&1)"; then
  fail "다건인데 대상 없는 rollback 이 성공했다"
else
  [[ "$out" == *"alpha"* && "$out" == *"beta"* && "$out" == *"--task"* ]] \
    && [[ "$(snap)" == "$before" ]] \
    && pass "다건 rollback 은 nonzero + ref·상태·색인 무변경" || fail "대상 미지정 중단"
fi

# 대상 worktree 가 현재 실행 중인 worktree 이면 제거하지 않는다(요구사항 5) — 이
# worktree 자신의 스크립트 사본으로 호출해 "그 worktree 안에서 실행 중" 을 재현한다.
before2="$(snap)"
if out="$(bash "$RBREPO/.worktrees/alpha/rd-workflow/scripts/lifecycle/promote_rollback.sh" --task alpha 2>&1)"; then
  fail "실행 중인 worktree 자기 자신을 rollback 대상으로 삼아 성공했다"
else
  [[ "$out" == *"기본"* ]] \
    && [[ "$(snap)" == "$before2" ]] \
    && pass "실행 중인 worktree 자기 자신은 기본 worktree 안내와 함께 중단" || fail "자기-worktree 보호 실패: $out"
fi

# --- 기본 체크아웃 작업(fr-branch=null)의 CLI 대상 선택 (nofr-task-target-resolution) ---
# 기본 체크아웃 task-state·CURRENT_TASK.md·색인을 복사해 두고 케이스마다 바꾼 뒤 끝에서 되돌린다.
NF_TS="$RBREPO/rd-workflow-workspace/.lifecycle/task-state"
NF_IDX="$(cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_path')"
NF_SAVE="$TMPDIR_TEST/nofr-rb-save"; mkdir -p "$NF_SAVE"
cp "$NF_TS" "$NF_SAVE/task-state"; cp "$RBREPO/CURRENT_TASK.md" "$NF_SAVE/CURRENT_TASK.md"; cp "$NF_IDX" "$NF_SAVE/tasks.local"
_nf_set_base() {  # <status> — 기본 체크아웃 task-state 를 기본 체크아웃 작업(nfw)으로 둔다
  awk -v st="$1" -F'=' 'BEGIN{OFS="="} $1=="short-title"{print "short-title=nfw"; next} $1=="status"{print "status=" st; next} {print}' \
    "$NF_SAVE/task-state" > "$NF_TS"
}
_nf_field() { awk -F'=' -v k="$2" '$1==k{sub(/^[^=]+=/,""); print; exit}' "$1"; }
_nf_wt_sums() { cksum "$RBREPO/.worktrees/alpha/rd-workflow-workspace/.lifecycle/task-state" "$RBREPO/.worktrees/alpha/CURRENT_TASK.md" \
                      "$RBREPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state" "$RBREPO/.worktrees/beta/CURRENT_TASK.md"; }
_nf_mirror_status() { awk '$0=="## Status"{getline; print; exit}' "$RBREPO/CURRENT_TASK.md"; }
_nf_idx_pending() {  # <slug...> — 색인의 그 행들을 cleanup-pending 으로 바꾼다(저장본 기준)
  cp "$NF_SAVE/tasks.local" "$NF_IDX"
  local s
  for s in "$@"; do (cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert "$1" state=cleanup-pending' _ "$s"); done
}

# R1·R1b·R1c — 없으면 새는 실수: 선택 함수는 맞아도 CLI 의 상태 파일 바인딩(rd 의 project_root·TASK_STATE_PATH 교체)이
# 어긋나 다른 파일을 씀. 진행 중 2건(R1)·1건(R1b)·0건(R1c) 모두 기본 체크아웃 작업이 대상이어야 한다.
for _nf_case in "R1:" "R1b:beta" "R1c:alpha beta"; do
  _nf_name="${_nf_case%%:*}"; _nf_pend="${_nf_case#*:}"
  # shellcheck disable=SC2086
  _nf_idx_pending $_nf_pend
  _nf_set_base "PR 검토 중"
  _nf_snap_before="$(snap)"; _nf_sums_before="$(_nf_wt_sums)"
  _nf_rc=0
  _nf_out="$(cd "$RBREPO" && bash rd-workflow/scripts/rd task set-status "구현 중" 2>&1)" || _nf_rc=$?
  assert_eq "$_nf_rc" "0" "${_nf_name}: 기본 체크아웃 작업 위치에서 대상 없는 set-status 는 성공 (out=${_nf_out})"
  assert_eq "$(_nf_field "$NF_TS" status)|$(_nf_mirror_status)" "구현 중|구현 중" "${_nf_name}: 기본 체크아웃 task-state·미러 Status 가 구현 중"
  assert_eq "$(_nf_wt_sums)" "$_nf_sums_before" "${_nf_name}: alpha·beta 의 task-state·CURRENT_TASK.md 불변"
  if [[ "$_nf_name" == "R1" ]]; then
    assert_eq "$(snap)" "$_nf_snap_before" "R1: fr ref·두 worktree task-state·색인(snap) 불변"
  fi
  cp "$NF_SAVE/CURRENT_TASK.md" "$RBREPO/CURRENT_TASK.md"
done
cp "$NF_SAVE/tasks.local" "$NF_IDX"

# R2 — 없으면 새는 실수: D2 결과를 소비하는 rollback 이 기본 체크아웃 작업을 고른 뒤 다른 작업을 지우는 경로.
_nf_set_base "PR 검토 중"
_nf_snap_before="$(snap)"
_nf_rc=0
_nf_out="$(bash "$RBREPO/rd-workflow/scripts/lifecycle/promote_rollback.sh" 2>&1)" || _nf_rc=$?
if [[ "$_nf_rc" -ne 0 && "$_nf_out" == *"fr/* 아님"* && "$(snap)" == "$_nf_snap_before" \
      && -d "$RBREPO/.worktrees/alpha" && -d "$RBREPO/.worktrees/beta" ]] \
   && git -C "$RBREPO" rev-parse --verify --quiet refs/heads/fr/alpha >/dev/null \
   && git -C "$RBREPO" rev-parse --verify --quiet refs/heads/fr/beta >/dev/null; then
  pass "R2: 기본 체크아웃 작업 위치의 대상 없는 rollback 은 「fr/* 아님」 으로 무변경 중단"
else
  fail "R2: rollback 결과 rc=${_nf_rc} out=${_nf_out}"
fi

# RB1 — 없으면 새는 실수: 작업 없는 기본 체크아웃에서 대상 없이 부른 rollback 이 색인의 진행 중 1건을 자동으로 골라 지움.
_nf_set_base "대기 중"
_nf_idx_pending beta
RB1_ONLY=alpha
_nf_snap_before="$(snap)"
_nf_rc=0
_nf_out="$(bash "$RBREPO/rd-workflow/scripts/lifecycle/promote_rollback.sh" 2>&1)" || _nf_rc=$?
if [[ "$_nf_rc" -ne 0 && "$_nf_out" == *"자동으로 고르지 않습니다"* && "$_nf_out" == *"- ${RB1_ONLY}"* && "$_nf_out" == *"--task"* \
      && "$(snap)" == "$_nf_snap_before" ]] \
   && git -C "$RBREPO" rev-parse --verify --quiet "refs/heads/fr/${RB1_ONLY}" >/dev/null; then
  pass "RB1: 작업 없는 기본 체크아웃 + 진행 중 1건 → 대상 없는 rollback 은 자동 선택 없이 목록·--task 안내로 무변경 중단"
else
  fail "RB1: rollback 결과 rc=${_nf_rc} out=${_nf_out}"
fi
cp "$NF_SAVE/task-state" "$NF_TS"; cp "$NF_SAVE/CURRENT_TASK.md" "$RBREPO/CURRENT_TASK.md"; cp "$NF_SAVE/tasks.local" "$NF_IDX"

# R3 — 없으면 새는 실수: 끝난 작업의 체크아웃에서 부른 상태 변경이 다른 작업을 바꿈.
_nf_idx_pending beta
cp "$NF_SAVE/task-state" "$NF_TS"
_nf_base_before="$(cksum "$NF_TS" "$RBREPO/CURRENT_TASK.md")"; _nf_sums_before="$(_nf_wt_sums)"
_nf_rc=0
_nf_err="$(cd "$RBREPO" && bash rd-workflow/scripts/rd task set-status "구현 중" 2>&1 >/dev/null)" || _nf_rc=$?
assert_eq "$_nf_rc" "1" "R3: 작업 없는 기본 체크아웃 + 진행 중 1건 → 대상 없는 set-status 는 rc 1"
if [[ "$_nf_err" == *"alpha"* && "$_nf_err" == *"--task"* && "$_nf_err" == *"fr 브랜치 없이 시작할 수 없습니다"* && "$_nf_err" == *"promote.sh"* ]]; then
  pass "R3: 안내에 진행 중 작업(alpha)·--task·새 작업 시작 방법(promote.sh)이 있다"
else
  fail "R3: 안내 문구 누락: ${_nf_err}"
fi
assert_eq "$(cksum "$NF_TS" "$RBREPO/CURRENT_TASK.md")|$(_nf_wt_sums)" "${_nf_base_before}|${_nf_sums_before}" "R3: 기본 체크아웃·alpha·beta 의 task-state·CURRENT_TASK.md 전후 동일"
_nf_a_ts="$RBREPO/.worktrees/alpha/rd-workflow-workspace/.lifecycle/task-state"
cp "$_nf_a_ts" "$NF_SAVE/alpha-task-state"; cp "$RBREPO/.worktrees/alpha/CURRENT_TASK.md" "$NF_SAVE/alpha-CURRENT_TASK.md"
case "$(_nf_field "$_nf_a_ts" status)" in
  "대기 중") _nf_to="구현 중" ;;
  *) _nf_to="대기 중" ;;
esac
_nf_rc=0
_nf_out="$(cd "$RBREPO" && bash rd-workflow/scripts/rd task set-status "$_nf_to" --task alpha 2>&1)" || _nf_rc=$?
# 「내용 변경 없음」 이면 전이 전후가 같은 값이라 이 단언이 아무것도 보지 않으므로 함께 막는다.
assert_eq "$_nf_rc|$(_nf_field "$_nf_a_ts" status)|$([[ "$_nf_out" == *"내용 변경 없음"* ]] && echo same || echo changed)" "0|${_nf_to}|changed" "R3: 같은 위치에서 --task alpha 는 alpha 의 Status 를 바꾼다 (out=${_nf_out})"
assert_eq "$(cksum "$NF_TS" "$RBREPO/CURRENT_TASK.md")" "$_nf_base_before" "R3: --task alpha 실행 뒤 기본 체크아웃 task-state·CURRENT_TASK.md 불변"
# 복구 — alpha·기본 체크아웃·색인을 이 절 이전 상태로 되돌린다.
cp "$NF_SAVE/alpha-task-state" "$_nf_a_ts"; cp "$NF_SAVE/alpha-CURRENT_TASK.md" "$RBREPO/.worktrees/alpha/CURRENT_TASK.md"
cp "$NF_SAVE/task-state" "$NF_TS"; cp "$NF_SAVE/CURRENT_TASK.md" "$RBREPO/CURRENT_TASK.md"; cp "$NF_SAVE/tasks.local" "$NF_IDX"

# launching/unknown 예약 중인 작업은 rollback 이 건드리지 않는다 — promote.sh 는
# worktree 부착·branch 체크아웃·색인 등록을 먼저 끝낸 뒤 launch=launching 을 기록하고
# **락을 풀고** 그 밖에서 세션을 기동한다. 그 구간에 rollback 이 끼어들면 막 기동됐거나
# 기동 중인 세션의 worktree·branch 를 통째로 지운다(spec 169행). alpha 가 다음 케이스에서
# 지워지므로 beta 로 검증한다. worktree·branch·색인(snap) 이 모두 무변경이어야 한다.
(cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert beta launch=launching launch-token=stub-token')
before3="$(snap)"
if out="$(bash "$RBREPO/rd-workflow/scripts/lifecycle/promote_rollback.sh" --task beta 2>&1)"; then
  fail "launching 예약 중인데 rollback 이 성공했다"
else
  [[ "$out" == *"beta"* && "$out" == *"launch"* && "$out" == *"resolve-launch"* ]] \
    && [[ "$(snap)" == "$before3" ]] \
    && [[ -d "$RBREPO/.worktrees/beta" ]] \
    && [[ -n "$(git -C "$RBREPO" rev-parse --verify fr/beta)" ]] \
    && pass "launching 예약 중인 작업은 rollback 이 무변경으로 거부한다" || fail "launching 가드 실패: $out"
fi

# unknown(확인 불가)도 launching 과 동일하게 차단한다 — unknown 을 none 으로 다루지 않는다.
(cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert beta launch=unknown')
if out="$(bash "$RBREPO/rd-workflow/scripts/lifecycle/promote_rollback.sh" --task beta 2>&1)"; then
  fail "launch=unknown 인데 rollback 이 성공했다"
else
  [[ "$out" == *"beta"* ]] \
    && [[ -d "$RBREPO/.worktrees/beta" ]] \
    && [[ -n "$(git -C "$RBREPO" rev-parse --verify fr/beta)" ]] \
    && pass "launch=unknown 도 launching 과 동일하게 rollback 을 차단한다" || fail "unknown 가드 실패: $out"
fi
# 이후 케이스에 영향 없도록 정상 확정 상태로 되돌린다.
(cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert beta launch=ok')

# --task 로 지정하면 그 작업만 되돌린다
bash "$RBREPO/rd-workflow/scripts/lifecycle/promote_rollback.sh" --task alpha
git -C "$RBREPO" rev-parse --verify fr/alpha 2>/dev/null && fail "alpha 가 남았다" \
  || { [[ -n "$(git -C "$RBREPO" rev-parse --verify fr/beta)" ]] \
       && pass "대상만 되돌리고 다른 작업은 보존" || fail "beta 유실"; }
[[ ! -e "$RBREPO/.worktrees/alpha" ]] && pass "alpha worktree 제거됨" || fail "alpha worktree 잔존"
[[ -d "$RBREPO/.worktrees/beta" ]] && pass "beta worktree 보존됨" || fail "beta worktree 유실"
alpha_idx="$(cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get alpha fr-branch' 2>/dev/null || true)"
[[ -z "$alpha_idx" ]] && pass "색인에서 alpha 행 제거됨" || fail "색인에 alpha 잔존: $alpha_idx"
beta_idx="$(cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get beta fr-branch' 2>/dev/null || true)"
[[ "$beta_idx" == "fr/beta" ]] && pass "색인에 beta 행 보존됨" || fail "색인에서 beta 유실: $beta_idx"

# --- F5: `--no-worktree` 작업의 취소 경로 ---
# 대상 경로가 기본 worktree 자체이므로 예전에는 self-removal 가드가 "기본 worktree 로
# 이동해 같은 명령을 실행하라" 며 거부했다 — 이미 거기 서 있는 사용자에게는 무한 루프
# 안내였고, 단일 체크아웃 시절에 있던 취소 기능의 회귀였다. 지금은 worktree 를 제거하지
# 않고 체크아웃을 기본 브랜치로 되돌린 뒤 fr 브랜치·색인 행만 정리한다.
bash "$RBREPO/rd-workflow/scripts/lifecycle/promote.sh" --short-title zulu --size large --no-worktree --source-fr -
zulu_head="$(git -C "$RBREPO" symbolic-ref --quiet --short HEAD)"
if [[ "$zulu_head" != "fr/zulu" ]]; then
  fail "F5 사전조건 실패 — --no-worktree 착수 후 체크아웃이 fr/zulu 가 아니다(${zulu_head})"
elif ! bash "$RBREPO/rd-workflow/scripts/lifecycle/promote_rollback.sh" --task zulu; then
  fail "F5: --no-worktree 작업의 rollback 이 실패했다"
else
  zulu_after_head="$(git -C "$RBREPO" symbolic-ref --quiet --short HEAD)"
  zulu_idx="$(cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get zulu fr-branch' 2>/dev/null || true)"
  if [[ "$zulu_after_head" == "main" ]] \
    && ! git -C "$RBREPO" rev-parse --verify --quiet refs/heads/fr/zulu >/dev/null \
    && [[ -z "$zulu_idx" ]] \
    && [[ -d "$RBREPO" ]] \
    && [[ -d "$RBREPO/.worktrees/beta" ]] \
    && [[ -n "$(git -C "$RBREPO" rev-parse --verify fr/beta)" ]]; then
    pass "--no-worktree 작업을 기본 worktree 보존 + fr 브랜치·색인 행 제거로 취소한다(F5)"
  else
    fail "F5 취소 결과: head=${zulu_after_head} idx=[${zulu_idx}]"
  fi
fi

# --- F1 근본: 기록 부재는 `unknown` 이고, 재기동을 막는다 ---
# 흡수의 발동 조건(기본 worktree task-state 가 `fr/*` + 색인 행 없음)은 ① 구형 배치와
# ② **색인 유실**에서 모두 참이다. ②에는 `--no-worktree` 로 착수해 세션이 살아 있는
# 작업이 포함될 수 있고, 저장소 안에는 둘을 가를 증거가 없다. 그래서 `none`(기동한 적
# 없음)으로 단언하면 재착수가 살아 있는 세션 위에 두 번째 세션을 띄운다
# (change spec 159행 R5 · AC 11). 값은 `unknown` 이어야 하고, 그 상태에서 재착수가
# **기동하지 않는 것**까지 확인한다 — 값만 보면 회귀가 되살아나도 알 수 없다.
git -C "$RBREPO" branch fr/oldtask main
# 구형/유실 배치 재현 — 기본 worktree 의 task-state 가 활성 fr 을 가리킨다.
sed -i.bak 's|^fr-branch=.*|fr-branch=fr/oldtask|' "$RBREPO/rd-workflow-workspace/.lifecycle/task-state" && rm -f "$RBREPO/rd-workflow-workspace/.lifecycle/task-state.bak"
old_idx="$( cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get oldtask launch' 2>/dev/null || true )"
if [[ -n "$old_idx" ]]; then
  fail "F1 근본 사전조건 실패 — oldtask 색인 행이 이미 있다: $old_idx"
else
  ( cd "$RBREPO" && bash rd-workflow/scripts/lifecycle/promote.sh --short-title absorbnew --size large --source-fr - ) >/dev/null 2>&1 || true
  absorbed="$( cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get oldtask launch' 2>/dev/null || true )"
  [[ "$absorbed" == "unknown" ]] \
    && pass "F1 근본: 흡수는 기록 부재를 unknown 으로 둔다(세션 부재로 해석하지 않는다)" \
    || fail "F1 근본: 흡수가 기록한 launch 값이 unknown 이 아니다: '$absorbed'"
  # 재착수가 그 상태에서 기동하지 않는다 — R5 가 실제로 닫혀 있는지의 본체다.
  reout="$( cd "$RBREPO" && bash rd-workflow/scripts/lifecycle/promote.sh --short-title oldtask --size large --source-fr - 2>&1 || true )"
  [[ "$reout" == *"새로 기동하지 않습니다"* ]] \
    && pass "F1 근본: unknown 인 작업의 재착수는 세션을 다시 띄우지 않는다 (R5·AC 11)" \
    || fail "F1 근본: 재착수가 기동을 시도했다 — $reout"
  [[ "$reout" == *"기존 세션의 모델은 확인하지 않습니다"* && "$reout" != *"다음 기동에 사용할 모델"* ]] \
    && pass "F9: 기동을 건너뛴 재착수는 모델을 적용된 것처럼 표시하지 않는다" \
    || fail "F9: 건너뛴 재착수인데 모델 표시가 뒤섞임 — $reout"
  # 그래도 herdr 없이 마감이 막히지는 않는다 — 명시 확정 경로가 열려 있다.
  _ae_out="$( cd "$RBREPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/rd task resolve-launch oldtask --assume-ended 2>&1 )" || _ae_out="RC!=0 $_ae_out"
  _rb_out="$( cd "$RBREPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task oldtask --force 2>&1 )" || _rb_out="RC!=0 $_rb_out"
  if [[ "$_ae_out" != RC!=0* && "$_rb_out" != RC!=0* ]]; then
    pass "F1 근본: --assume-ended 로 herdr 없이 마감까지 도달한다 (AC 8·AC 18)"
  else
    fail "F1 근본: 명시 확정 경로로도 차단이 풀리지 않았다 — resolve=[$_ae_out] rollback=[$_rb_out]"
  fi
  [[ "$_ae_out" == *"이어서 진행"* ]] \
    && pass "resolve-launch(dead 확정)가 호출 세션 거취(이어서 진행) 문구를 출력한다" \
    || fail "resolve-launch dead 출력에 거취 문구 없음: $_ae_out"
fi
# 기본 worktree 의 task-state 를 baseline 으로 되돌린다(이후 케이스 오염 방지).
sed -i.bak 's|^fr-branch=.*|fr-branch=null|' "$RBREPO/rd-workflow-workspace/.lifecycle/task-state" && rm -f "$RBREPO/rd-workflow-workspace/.lifecycle/task-state.bak"
_blk_leave
) >"$_BLK_DIR/rollback1.out" 2>"$_BLK_DIR/rollback1.err" &
_blk_started rollback1
fi

# 블록 rollback3 — F6(미커밋 작업물·launch=ok 보존). 새 slug 만 --task 로 지정하므로 새 저장소에서 돈다.
if _blk_want rollback3; then
(
_blk_enter rollback3
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
RBREPO="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (rollback F6 저장소)" >&2; exit 1; }
[[ -n "$RBREPO" && -d "$RBREPO" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (rollback F6 저장소)" >&2; exit 1; }
RBREPO="$(cd "$RBREPO" && pwd -P)"
_ast_cleanup+=("$RBREPO")
seed_repo "$RBREPO"

# --- F6: rollback 이 살아 있는 세션과 미커밋 작업물을 보존한다 ---
# 예전에는 보호가 거꾸로였다 — 생존이 **불확실할 때**(launching·unknown) 막고 생존이
# **확인됐을 때**(ok) 통과시킨 뒤 dirty 검사 없이 `worktree remove --force` 로 지웠다.
# AC 16(실행 중인 에이전트 세션이 만든 변경을 지우지 않는다).

# ① 미커밋 작업물 — 기본 동작으로 지우지 않고, 무엇을 잃는지 보여 준다.
( cd "$RBREPO" && bash rd-workflow/scripts/lifecycle/promote.sh --short-title dirtywt --size large --source-fr - ) >/dev/null
printf 'uncommitted work\n' > "$RBREPO/.worktrees/dirtywt/user-work.txt"
if out="$( cd "$RBREPO" && bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task dirtywt 2>&1 )"; then
  fail "F6: 미커밋 변경이 있는데 rollback 이 그대로 지웠다"
else
  [[ -f "$RBREPO/.worktrees/dirtywt/user-work.txt" ]] \
    && [[ -n "$(git -C "$RBREPO" rev-parse --verify --quiet fr/dirtywt)" ]] \
    && pass "F6: 미커밋 작업물이 있으면 무변경으로 거부하고 파일·브랜치를 보존한다" \
    || fail "F6: 거부했는데 파일·브랜치가 사라졌다"
  [[ "$out" == *"user-work.txt"* ]] \
    && pass "F6: 무엇을 잃는지(변경 목록)를 삭제 전에 보여 준다" || fail "F6 변경 목록 누락: $out"
  [[ "$out" == *"--force"* ]] \
    && pass "F6: 그래도 버리겠다는 명시 경로를 안내한다" || fail "F6 --force 안내 누락: $out"
fi
if ( cd "$RBREPO" && bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task dirtywt --force ) >/dev/null 2>&1; then
  [[ ! -d "$RBREPO/.worktrees/dirtywt" ]] \
    && ! git -C "$RBREPO" rev-parse --verify --quiet refs/heads/fr/dirtywt >/dev/null \
    && pass "F6: --force 를 주면 취소가 끝까지 완주한다(취소를 불가능하게 만들지 않는다)" \
    || fail "F6: --force 인데 정리가 끝나지 않았다"
else
  fail "F6: --force 로도 rollback 이 실패했다"
fi

# ② 기동된 세션(launch=ok) — 생존 확인이 서지 않으면(여기서는 herdr 없는 환경) 보존한다.
( cd "$RBREPO" && bash rd-workflow/scripts/lifecycle/promote.sh --short-title livewt --size large --source-fr - ) >/dev/null
( cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert livewt launch=ok' )
if out="$( cd "$RBREPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task livewt 2>&1 )"; then
  fail "F6: launch=ok 인데 rollback 이 통과했다"
else
  [[ -d "$RBREPO/.worktrees/livewt" ]] \
    && [[ -n "$(git -C "$RBREPO" rev-parse --verify --quiet fr/livewt)" ]] \
    && pass "F6: 살아 있을 수 있는 세션의 worktree·브랜치를 보존한다 (AC 16)" \
    || fail "F6: launch=ok 인데 worktree·브랜치가 지워졌다"
  [[ "$out" == *"세션"* && "$out" == *"--force"* ]] \
    && pass "F6: 세션을 끝내는 방법과 재시도·강제 경로를 함께 안내한다" || fail "F6 안내 누락: $out"
fi
if ( cd "$RBREPO" && env -u HERDR_ENV -u HC_TERMINAL_ID bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task livewt --force ) >/dev/null 2>&1; then
  pass "F6: launch=ok 도 --force 로는 취소할 수 있다"
else
  fail "F6: launch=ok 를 --force 로도 취소하지 못했다"
fi
_blk_leave
) >"$_BLK_DIR/rollback3.out" 2>"$_BLK_DIR/rollback3.err" &
_blk_started rollback3
fi

# --- rollback 의 생존 보호 — failed 작업과 failed→ok 로 확정한 손 기동 세션 ---
# 기동이 실패한 뒤 손으로 띄운 세션은 herdr 이름이 slug 가 아니라 이름 판정이 찾지 못한다.
# cwd 관측으로 그 세션을 잡는다. 관측 경계(herdr·ps·lsof)는 PATH 앞 stub 으로 고정해
# 이 맥의 실제 herdr·claude 프로세스를 보지 않는다. 「없음」 도 빈 ps stub 으로 고정한다.
# rbl_setup — 관측 경계 stub(ps·lsof·herdr)을 새 임시 폴더에 만든다. 블록마다 따로 부른다(ps.data 를 블록끼리 나눠 쓰지 않는다).
rbl_setup() {
RBL_DIR="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (rollback 생존 보호)" >&2; exit 1; }
[[ -n "$RBL_DIR" && -d "$RBL_DIR" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (rollback 생존 보호)" >&2; exit 1; }
_ast_cleanup+=("$RBL_DIR")
RBL_P="$RBL_DIR/procs-bin"; RBL_H="$RBL_DIR/herdr-bin"; mkdir -p "$RBL_P" "$RBL_H"
printf '#!/usr/bin/env bash\ncat "%s/ps.data"\n' "$RBL_P" > "$RBL_P/ps"
printf '#!/usr/bin/env bash\ncat "%s/lsof.data"\n' "$RBL_P" > "$RBL_P/lsof"
cat > "$RBL_H/herdr" <<STUBEOF
#!/usr/bin/env bash
case "\$1 \$2" in
  "agent get") echo '{"error":{"code":"agent_not_found","message":"x"}}' >&2; exit 1 ;;
  "agent list") echo '{"result":{"agents":[]}}' ;;
  *) exit 1 ;;
esac
STUBEOF
chmod +x "$RBL_P/ps" "$RBL_P/lsof" "$RBL_H/herdr"
}
# rbl_procs <ps 출력> <lsof 출력> — claude 프로세스 관측 결과를 고정한다
rbl_procs() { printf '%s' "$1" > "$RBL_P/ps.data"; printf '%s' "$2" > "$RBL_P/lsof.data"; }
# rbl_mk <slug> — 작업을 만들고 기동 실패(launch=failed, backend=herdr)로 기록한다. stdout: worktree 경로
rbl_mk() {
  ( cd "$RBREPO" && bash rd-workflow/scripts/lifecycle/promote.sh --short-title "$1" --size large --source-fr - ) >/dev/null 2>&1
  ( cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert "$1" launch=failed launch-backend=herdr; tasks_index_get "$1" worktree-path' _ "$1" )
}
rbl_kept() {  # <slug> <worktree> — worktree·브랜치가 모두 남았으면 0
  [[ -d "$2" && -n "$(git -C "$RBREPO" rev-parse --verify --quiet "refs/heads/fr/$1")" ]]
}
rbl_gone() {  # <slug> <worktree> — worktree·브랜치가 모두 지워졌으면 0
  [[ ! -d "$2" ]] && ! git -C "$RBREPO" rev-parse --verify --quiet "refs/heads/fr/$1" >/dev/null
}

# 블록 rollback2 — rollback 생존 보호(failed·손 기동). 새 slug 만 --task 로 지정하므로 새 저장소에서 돈다.
if _blk_want rollback2; then
(
_blk_enter rollback2
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
RBREPO="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (rollback 생존 보호 저장소)" >&2; exit 1; }
[[ -n "$RBREPO" && -d "$RBREPO" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (rollback 생존 보호 저장소)" >&2; exit 1; }
RBREPO="$(cd "$RBREPO" && pwd -P)"
_ast_cleanup+=("$RBREPO")
seed_repo "$RBREPO"
rbl_setup

# ① failed + 손 기동 세션 생존(herdr 밖 셸, claude·codex 프로세스 cwd 일치) → 무변경 거부, --force 면 완주
rbl_wt="$(rbl_mk rbflive)"
rbl_procs $'4242 claude\n' "p4242"$'\n'"n$rbl_wt"$'\n'
rbl_rc=0
rbl_out="$( cd "$RBREPO" && env -u HERDR_ENV -u HC_TERMINAL_ID PATH="$RBL_P:$PATH" bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task rbflive 2>&1 )" || rbl_rc=$?
[[ "$rbl_rc" -eq 1 && "$rbl_out" == *"--force"* ]] && rbl_kept rbflive "$rbl_wt" \
  && pass "rollback failed: 살아 있으면 거부" \
  || fail "rollback failed: 살아 있으면 거부 — rc=$rbl_rc wt=$([[ -d "$rbl_wt" ]] && echo 있음 || echo 없음): $rbl_out"
rbl_rc=0
rbl_out="$( cd "$RBREPO" && env -u HERDR_ENV -u HC_TERMINAL_ID PATH="$RBL_P:$PATH" bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task rbflive --force 2>&1 )" || rbl_rc=$?
[[ "$rbl_rc" -eq 0 ]] && rbl_gone rbflive "$rbl_wt" \
  && pass "rollback failed: 살아 있어도 --force 면 완주" \
  || fail "rollback failed: 살아 있어도 --force 면 완주 — rc=$rbl_rc wt=$([[ -d "$rbl_wt" ]] && echo 있음 || echo 없음): $rbl_out"

# ② failed + 관측된 세션 없음(herdr 없음, claude 프로세스 없음) → 지금처럼 완주
rbl_wt="$(rbl_mk rbfnone)"
rbl_procs '' ''
rbl_rc=0
rbl_out="$( cd "$RBREPO" && env -u HERDR_ENV -u HC_TERMINAL_ID PATH="$RBL_P:$PATH" bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task rbfnone 2>&1 )" || rbl_rc=$?
[[ "$rbl_rc" -eq 0 ]] && rbl_gone rbfnone "$rbl_wt" \
  && pass "rollback failed: 관측된 세션이 없으면 완주" \
  || fail "rollback failed: 관측된 세션이 없으면 완주 — rc=$rbl_rc: $rbl_out"

# ③ failed → resolve-launch 로 ok 확정 → rollback. 손 기동 세션은 이름 판정이 늘 dead 이므로
#   ok 갈래도 cwd 판정을 해야 지우지 않는다. 두 명령 모두 같은 환경을 쓴다.
rbl_wt="$(rbl_mk rbfchain)"
rbl_procs $'4242 claude\n' "p4242"$'\n'"n$rbl_wt"$'\n'
rbl_env=(env -u HC_TERMINAL_ID HERDR_ENV=1 PATH="$RBL_H:$RBL_P:$PATH")
rbl_probe="$( cd "$RBREPO" && "${rbl_env[@]}" bash -c 'source rd-workflow/scripts/_task_common.sh >/dev/null 2>&1 || exit 9; session_probe rbfchain "$1" herdr' _ "$rbl_wt" 2>&1 )" || rbl_probe="rc!=0 $rbl_probe"
rbl_rc=0
rbl_rl="$( cd "$RBREPO" && "${rbl_env[@]}" bash rd-workflow/scripts/rd task resolve-launch rbfchain 2>&1 )" || rbl_rc=$?
rbl_launch="$( cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get rbfchain launch' 2>/dev/null || true )"
if [[ "$rbl_probe" != "dead" || "$rbl_rc" -ne 0 || "$rbl_launch" != "ok" ]]; then
  fail "failed→resolve-launch ok→rollback: 손 기동 세션 보호 — 전제 불성립: probe=[$rbl_probe] resolve rc=$rbl_rc launch=$rbl_launch: $rbl_rl"
else
  rbl_rc=0
  rbl_out="$( cd "$RBREPO" && "${rbl_env[@]}" bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task rbfchain 2>&1 )" || rbl_rc=$?
  [[ "$rbl_rc" -eq 1 && "$rbl_out" == *"종료 뒤 재시도"* && "$rbl_out" == *"probe=alive — "* \
     && "$rbl_out" != *"이 셸에서는 세션 생존을 확인할 수 없습니다"* ]] && rbl_kept rbfchain "$rbl_wt" \
    && pass "failed→resolve-launch ok→rollback: 손 기동 세션 보호" \
    || fail "failed→resolve-launch ok→rollback: 손 기동 세션 보호 — rc=$rbl_rc wt=$([[ -d "$rbl_wt" ]] && echo 있음 || echo 없음): $rbl_out"
fi
_blk_leave
) >"$_BLK_DIR/rollback2.out" 2>"$_BLK_DIR/rollback2.err" &
_blk_started rollback2
fi

# 블록 exit-guard — archive·promote·rollback 이 락을 잡은 뒤 미정의 변수로 죽으면 0 이 아닌 코드로 끝난다(lifecycle-exit-zero-on-bash32-arith).
#   없으면 새는 실수: bash 3.2 는 set -e + EXIT trap 에서 미정의 변수로 죽을 때 종료 코드를 0 으로 둔다 — 실패한 발행·착수가 성공으로 보인다.
#   정상 종료(0)가 실패로 바뀌지 않는지는 이 스크립트들을 끝까지 부르는 다른 블록과 test_integration.sh·test_direct_pr.sh 가 본다.
if _blk_want exit-guard; then
(
_blk_enter exit-guard
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
echo "== 미정의 변수로 죽은 lifecycle 스크립트의 종료 코드 =="
EGREPO="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (exit-guard 저장소)" >&2; exit 1; }
[[ -n "$EGREPO" && -d "$EGREPO" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (exit-guard 저장소)" >&2; exit 1; }
EGREPO="$(cd "$EGREPO" && pwd -P)"
_ast_cleanup+=("$EGREPO")
seed_repo "$EGREPO"
# RDT_DIE 를 주면 락을 잡은 뒤 부르는 라이브러리 함수가 미정의 변수를 읽는다. 커밋해 두어 archive 의 clean 검사를 지난다.
cat >> "$EGREPO/rd-workflow/scripts/lifecycle/_tasks_index.sh" <<'EOF_EG'
case "${RDT_DIE:-}" in
  promote) tasks_index_upsert() { (( rdt_undefined > 0 )); } ;;
  promote-record) eval "_rdt_$(declare -f tasks_index_upsert)"   # 기동 결과 기록(launch=…)에서만 죽는다 — 다시 잡은 락 구간
                  tasks_index_upsert() { if [[ "$2" == launch=* ]]; then (( rdt_undefined > 0 )); fi; _rdt_tasks_index_upsert "$@"; } ;;
  rollback) tasks_index_remove() { echo "$rdt_undefined"; } ;;
  int:promote) tasks_index_upsert() { _rdt_int; } ;;
  int:rollback) tasks_index_remove() { _rdt_int; } ;;
  int:lock) eval "_rdt_$(declare -f tasks_lock_acquire)"   # 명령 치환 안에서 락을 잡은 직후의 Ctrl-C
            tasks_lock_acquire() { _rdt_tasks_lock_acquire "$@" && kill -INT $$; } ;;
  int:unlock) eval "_rdt_$(declare -f tasks_lock_release)"   # 락을 쥔 채 정리를 마친 순간의 Ctrl-C (한 번만)
              tasks_lock_release() { [[ -n "${_rdt_once:-}" ]] || { _rdt_once=1; _rdt_int; }; _rdt_tasks_lock_release; } ;;
esac
# _rdt_int — 셸이 기다리는 자식이 정상 종료하는 순간에 온 Ctrl-C. 터미널처럼 그룹 전체에 INT 가 가지만, 이 자식은 죽지 않고 0 으로 끝난다.
_rdt_int() { perl -e '$SIG{INT} = "IGNORE"; kill INT => -getpgrp(); select(undef, undef, undef, 0.2)'; echo "INT 뒤 계속"; }
[[ "${RDT_DIE:-}" != mkdir:direct_pr.sh ]] || shift() { _dpr_index_lock eg-x 시험; echo "INT 뒤 계속"; }
[[ "${RDT_DIE:-}" != int:dpr-lock ]] || shift() { _dpr_index_lock eg-x 시험; _rdt_int; }
[[ "${RDT_DIE:-}" != int:main ]] || shift() { _rdt_int; }   # 셋의 진입 함수가 하위 명령을 고르기 전에 부른다
EOF_EG
echo '[[ "${RDT_DIE:-}" != archive ]] || archive_status_precheck() { (( rdt_undefined > 0 )); }' >> "$EGREPO/rd-workflow/scripts/hooks/_guard_common.sh"
echo '[[ "${RDT_DIE:-}" != int:archive ]] || archive_status_precheck() { _rdt_int; }' >> "$EGREPO/rd-workflow/scripts/hooks/_guard_common.sh"
echo '[[ "${RDT_DIE:-}" != int:claim ]] || dup_claim_report() { _rdt_int; }' >> "$EGREPO/rd-workflow/scripts/lifecycle/_dup_guard.sh"
git -C "$EGREPO" add -A && git -C "$EGREPO" commit -qm "exit-guard fixture"
EGLC="$EGREPO/rd-workflow/scripts/lifecycle"
eg_die() {  # <단계> <스크립트> <인자…> — 죽인 실행이 1 로 끝나고, 멈췄다고 알리고, 락을 남기지 않는지
  local step="$1" sh="$2" out rc=0; shift 2
  out="$(cd "$EGREPO" && RDT_DIE="$step" bash "$EGLC/$sh" "$@" 2>&1)" || rc=$?
  [[ "$out" == *"rdt_undefined: unbound variable"* ]] || { fail "$sh: 주입한 자리까지 가지 못했습니다 — rc=$rc out=$out"; return 0; }
  assert_eq "$rc|$([[ "$out" == *"중간에 멈췄습니다"* ]] && echo 안내 || echo 안내없음)|$([[ -e "$EGREPO/.git/rd-workflow/tasks.lock" ]] && echo 락남음 || echo 락없음)" \
    "1|안내|락없음" "$sh($step): 락을 잡은 뒤 미정의 변수로 죽으면 rc 1 + 안내, 락 해제"
}
bash "$EGLC/promote.sh" --short-title eg-a --size large --source-fr - >/dev/null 2>&1
eg_die promote promote.sh --short-title eg-b --size large --source-fr -
eg_die promote-record promote.sh --short-title eg-c --size large --source-fr -
eg_die archive archive.sh --task eg-a --no-remote
# Ctrl-C 가 무시되지 않는지(ctrl-c-ignored-in-lifecycle-scripts). 없으면 새는 실수: bash 는 기다리던 자식이 신호로 죽지 않으면 그사이 받은
#   INT 를 버린다 — 멈추려고 누른 Ctrl-C 뒤에 병합·push 로 넘어간다. 부른 쪽도 멈추도록 종료 상태는 130 코드가 아니라 신호 2 여야 한다.
#   이 블록은 `&` 로 떠서 INT 가 무시된 채라 perl 로 기본 처리로 되돌려 띄운다.
eg_int() {  # <단계> <안내|안내없음> <스크립트> <인자…>
  local step="$1" want="$2" sh="$3" out; shift 3
  out="$(cd "$EGREPO" && RDT_DIE="int:$step" perl -e 'my $p = fork; if (!$p) { setpgrp(0, 0); $SIG{INT} = "DEFAULT"; exec @ARGV } waitpid($p, 0); print "\n끝=", $? & 127, "\n"' bash "$EGLC/$sh" "$@" 2>&1)" || true
  assert_eq "$([[ "$out" == *"끝=2"* ]] && echo 신호2 || echo 다른종료)|$([[ "$out" == *"INT 뒤 계속"* ]] && echo 계속 || echo 멈춤)|$([[ "$out" == *"중간에 멈췄습니다"* ]] && echo 안내 || echo 안내없음)|$([[ -e "$EGREPO/.git/rd-workflow/tasks.lock" ]] && echo 락남음 || echo 락없음)" \
    "신호2|멈춤|$want|락없음" "$sh($step): 자식이 정상 종료하는 순간의 Ctrl-C 에도 멈춤"
  rm -rf "$EGREPO/.git/rd-workflow/tasks.lock"   # 남은 락이 다음 사례를 막지 않게 한다
}
# 락 폴더를 만든 직후(주인을 적기 전)의 Ctrl-C. 없으면 새는 실수: 주인 없는 락이 남아 사람이 치울 때까지 다음 명령이 막힌다.
mkdir "$EGREPO/.git/eg-bin"
printf '#!/usr/bin/env bash\n"%s" "$@" || exit 1\ncase "${!#}" in */tasks.lock) [[ -e "$RDT_ON" ]] || { touch "$RDT_ON"; sleep 2; } ;; esac\n' "$(command -v mkdir)" > "$EGREPO/.git/eg-bin/mkdir"
chmod +x "$EGREPO/.git/eg-bin/mkdir"
eg_mkdir() {  # <스크립트> <인자…>
  local sh="$1" out on="$EGREPO/.git/eg-on.${1##*/}"; shift
  out="$(cd "$EGREPO" && RDT_DIE="mkdir:$sh" RDT_ON="$on" PATH="$EGREPO/.git/eg-bin:$PATH" perl -e 'my $on = shift; my $p = fork; if (!$p) { setpgrp(0, 0); $SIG{INT} = "DEFAULT"; exec @ARGV }
    for (1 .. 3000) { last if -e $on; if (waitpid($p, 1)) { print "\n락을 잡기 전에 끝남\n"; exit } select(undef, undef, undef, 0.1) }
    kill INT => -$p; waitpid($p, 0); print "\n끝=", $? & 127, "\n"' "$on" bash "$EGLC/$sh" "$@" 2>&1)" || true
  assert_eq "$([[ "$out" == *"끝=2"* ]] && echo 신호2 || echo 다른종료)|$([[ "$out" == *"INT 뒤 계속"* ]] && echo 계속 || echo 멈춤)|$([[ "$out" == *"중간에 멈췄습니다"* ]] && echo 안내 || echo 안내없음)|$([[ -e "$EGREPO/.git/rd-workflow/tasks.lock" ]] && echo 락남음 || echo 락없음)" \
    "신호2|멈춤|안내|락없음" "$sh: 락 폴더를 만든 직후의 Ctrl-C 에도 락을 남기지 않고 멈춤"
  rm -rf "$EGREPO/.git/rd-workflow/tasks.lock"
}
eg_mkdir archive.sh --task eg-a --no-remote
eg_mkdir promote.sh --short-title eg-f --size large --source-fr -
eg_mkdir promote_rollback.sh --task eg-a
eg_mkdir direct_pr.sh status
# 작업 목록·light 줄기·resolve-launch 도 같은 락을 잡는다. 없으면 새는 실수: 끊은 뒤에도 worktree·브랜치 삭제로 이어지거나 락이 남는다.
printf 'schema=1\nslug=eg-l\tfr-branch=light/eg-l\tworktree-path=/nonexistent\n' > "$EGREPO/.git/rd-workflow/light.local"
eg_mkdir tasks_list.sh --rebuild
eg_int unlock 안내 tasks_list.sh --rebuild
eg_mkdir light_stream.sh list
printf 'slug=eg-l\tfr-branch=light/eg-l\tworktree-path=/nonexistent\n' >> "$EGREPO/.git/rd-workflow/light.local"
eg_int unlock 안내 light_stream.sh list
( cd "$EGREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert eg-a launch=unknown launch-backend=herdr' )
eg_mkdir ../rd task resolve-launch eg-a --assume-ended
eg_int unlock 안내 ../rd task resolve-launch eg-a --assume-ended
eg_int archive 안내 archive.sh --task eg-a --no-remote
eg_int lock 안내 archive.sh --task eg-a --no-remote
# 원격 없이 착수한 작업을 원격이 생긴 뒤 다시 착수하면 착수 표시만 락 안에서 다시 올린다 — 종료 정리를 걸기 전의 락이다.
git init -q --bare "$EGREPO/.git/eg-origin.git"
git -C "$EGREPO" remote add origin "$EGREPO/.git/eg-origin.git"
git -C "$EGREPO" push -q origin HEAD 2>/dev/null
eg_int claim 안내 promote.sh --short-title eg-a --size large --source-fr -
# 착수 표시를 올리거나 submodule 을 받는 도중의 Ctrl-C. 셸이 INT 를 잃어도 멈추는지 본다(fixtures/int_lost.sh). 없으면 새는 실수: 끊은 뒤에도 세션을 띄운다.
source "$SCRIPT_DIR/../fixtures/int_lost.sh"
eg_lost() {  # <이름> <조각> <land|wait|-> — 멈추고, 다음 단계(원격 받기·이관·기동)로 가지 않는지
  cd "$EGREPO"; TMP="$EGREPO/.git" int_lost_run "$2" "$3" bash "$EGLC/promote.sh" --short-title "$1" --size large --source-fr -; cd - >/dev/null
  assert_eq "$IL_RC|$([[ "$IL_OUT" == *"원격 접근이 필요합니다"* || "$IL_OUT" == *"문서 이관"* || "$IL_OUT" == *"완료 ("* ]] && echo 계속 || echo 멈춤)" "130|멈춤" "promote.sh($2): 도중의 Ctrl-C 를 셸이 잃어도 멈춤"
}
eg_lost eg-p "push -q --no-follow-tags" wait
git init -q "$EGREPO/.git/eg-lib"; git -C "$EGREPO/.git/eg-lib" commit -q --allow-empty -m lib
git -C "$EGREPO" -c protocol.file.allow=always submodule --quiet add "$EGREPO/.git/eg-lib" eg-lib; git -C "$EGREPO" commit -qm "exit-guard submodule"
eg_lost eg-s "submodule update -- eg-lib" -
git -C "$EGREPO" remote remove origin
eg_die rollback promote_rollback.sh --task eg-a
eg_int promote 안내 promote.sh --short-title eg-d --size large --source-fr -
eg_int rollback 안내 promote_rollback.sh --task eg-a
for eg_sh in publish_queue.sh team_publish.sh direct_pr.sh; do eg_int main 안내없음 "$eg_sh" status; done
eg_int dpr-lock 안내 direct_pr.sh status
# submodule 을 팀 원격과 비교하며 기다리는 동안의 Ctrl-C. 비교는 셸을 130 으로 끝내는데, 부른 쪽이 신호 2 를 보지 못하면 다음 명령으로 간다.
#   130 으로 끝나는 종료 정리가 작업 락도 푸는지 함께 본다. 없으면 새는 실수: 주인이 죽은 락이 남아 다음 명령이 막힌다.
#   스크립트에서 비교 함수와 종료 정리 함수만 꺼내 부른다. 원격 명령 그룹이 KILL 전에 이미 끝난 경우를 늘 만든다(kill 대역).
cat > "$EGREPO/.git/eg-lag.sh" <<'EOF_LAG'
set -euo pipefail
sh="$1"; lag="$2"; onexit="$3"; project_root="$4"; lc="$5"
source "$lc/_tasks_index.sh"; source "$lc/_team_publish_common.sh"
for fn in "$lag" "$onexit"; do eval "$(awk -v h="$fn() {" '$0 == h { p = 1 } p { print } p && $0 == "}" { exit }' "$lc/$sh")"; done
SLUG=t _DONE=0 DRY_RUN=0 _ct_tmp="" _STEP789_DONE=1 _ARCHIVE_TMPS=()
tp_config() { echo manual; }
_rd_is_repo_root() { :; }
kill() { [[ "$1" != -KILL ]] || sleep 0.5; builtin kill "$@"; }
tp_manual_lag() { local rc=0; _tp_run_bounded 5 perl -e 'kill INT => getppid(); sleep 5' || rc=$?; return "$rc"; }
trap 'trap - INT; kill -INT $$' INT
trap "$onexit" EXIT
tasks_lock_acquire eg-lag t
[[ ! -e "$project_root/.git/rd-workflow/tasks.lock" ]] || echo "락 잡음"
"$lag" "$project_root" HEAD
echo "INT 뒤 계속"
EOF_LAG
git -C "$EGREPO" update-index --add --cacheinfo "160000,$(git -C "$EGREPO" rev-parse HEAD),eg-sub"
git -C "$EGREPO" commit -qm "exit-guard gitlink"
for eg_lag in "archive.sh archive_manual_gitlink_notice _archive_on_exit" "promote.sh _promote_manual_lag_notice _promote_on_exit"; do
  eg_out="$(perl -e '$SIG{INT} = "DEFAULT"; my $rc = system { $ARGV[0] } @ARGV; print "\n끝=", $rc & 127, "\n"' bash "$EGREPO/.git/eg-lag.sh" $eg_lag "$EGREPO" "$EGLC" 2>&1)" || true
  assert_eq "$([[ "$eg_out" == *"비교합니다"* ]] && echo 비교함)|$([[ "$eg_out" == *"끝=2"* ]] && echo 신호2 || echo 다른종료)|$([[ "$eg_out" == *"INT 뒤 계속"* ]] && echo 계속 || echo 멈춤)|$([[ "$eg_out" == *"중간에 멈췄습니다"* ]] && echo 안내 || echo 안내없음)|$([[ "$eg_out" == *"락 잡음"* ]] && echo 락잡음)|$([[ -e "$EGREPO/.git/rd-workflow/tasks.lock" ]] && echo 락남음 || echo 락없음)" \
    "비교함|신호2|멈춤|안내|락잡음|락없음" "${eg_lag%% *}: submodule 을 팀 원격과 비교하는 동안의 Ctrl-C 에도 신호 2 로 멈추고 락을 풂"
  rm -rf "$EGREPO/.git/rd-workflow/tasks.lock"   # 남은 락이 다음 사례를 막지 않게 한다
done
_blk_leave
) >"$_BLK_DIR/exit-guard.out" 2>"$_BLK_DIR/exit-guard.err" &
_blk_started exit-guard
fi

# 블록 rerun1·rerun2 — 착수·되돌리기를 Ctrl-C 로 끊은 뒤 같은 명령을 다시 실행한다(promote-interrupted-resume).
rr_setup() {  # 임시 저장소(RR)·bare 원격(RRO)·submodule rr-lib
  RRTMP="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (rerun 저장소)" >&2; exit 1; }
  [[ -n "$RRTMP" && -d "$RRTMP" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (rerun 저장소)" >&2; exit 1; }
  RRTMP="$(cd "$RRTMP" && pwd -P)"
  _ast_cleanup+=("$RRTMP")
  RR="$RRTMP/repo"; RRO="$RRTMP/origin.git"; seed_repo "$RR"
  git init -q "$RRTMP/lib"; git -C "$RRTMP/lib" commit -q --allow-empty -m lib
  git -C "$RR" -c protocol.file.allow=always submodule --quiet add "$RRTMP/lib" rr-lib; git -C "$RR" commit -qm "rerun submodule"
  git init -q --bare "$RRO"; git -C "$RR" remote add origin "$RRO"; git -C "$RR" push -q origin HEAD 2>/dev/null
}
source "$SCRIPT_DIR/../fixtures/int_lost.sh"
rr() { local sh="$1"; shift; RR_OUT="$(cd "$RR" && bash "rd-workflow/scripts/lifecycle/$sh" "$@" 2>&1)" || true; }
rr_cut() { local hit="$1" how="$2" sh="$3"; shift 3; cd "$RR"; TMP="$RRTMP" int_lost_run "$hit" "$how" bash "rd-workflow/scripts/lifecycle/$sh" "$@"; cd - >/dev/null; }
if _blk_want rerun1; then
(
_blk_enter rerun1
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
echo "== 착수 표시를 올리다 끊은 뒤 다시 실행 =="
rr_setup
# 없으면 새는 실수: 세션이 뜬 적 없는데 「이미 진행 중」 으로 끝나 세션을 열 길이 없다. 한 번 이어 간 뒤에는 또 띄우지 않아야 한다.
# 없으면 새는 실수: Ctrl-C 를 눌러도 시간 상한(여기 300초)까지 멈추지 않거나, 멈춘 뒤에 남은 push 가 원격 표시를 올린다.
#   실제 git 의 pre-push 가 push 를 기다리는 하위 셸만 INT 로 끊는다(int_lost.sh 의 wait 와 같은 경우).
printf '#!/bin/bash\necho $$ >"%s/hook.pid"\nkill -INT "$(ps -o ppid= -p "$PPID" | tr -d " ")"\nexec sleep 300\n' "$RRTMP" >"$RR/.git/hooks/pre-push"; chmod +x "$RR/.git/hooks/pre-push"
rr_t0=$SECONDS; IL_RC=0
( cd "$RR"; RD_DUP_CHECK_TIMEOUT=300 exec perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' bash rd-workflow/scripts/lifecycle/promote.sh --short-title rr-p --size large --source-fr - ) >"$RRTMP/cut.out" 2>&1 || IL_RC=$?
rr_el=$((SECONDS - rr_t0)); rm -f "$RR/.git/hooks/pre-push"
for _ in $(seq 1 50); do kill -0 "$(cat "$RRTMP/hook.pid")" 2>/dev/null || break; sleep 0.1; done
assert_eq "$([[ "$rr_el" -lt 250 ]] && echo 바로 || echo "${rr_el}초")|$(kill -0 "$(cat "$RRTMP/hook.pid")" 2>/dev/null && echo push남음)" "바로|" \
  "promote.sh: 착수 표시를 올리다 끊으면 바로 멈추고 push 도 남지 않음"
# 없으면 새는 실수: 그사이 손으로 연 세션이 있는데 --handoff 를 붙인 같은 명령이 두 번째 세션을 띄운다.
rbl_setup; rbl_procs $'4242 claude\n' "p4242"$'\n'"n$RR/.worktrees/rr-p"$'\n'; echo 결정 > "$RRTMP/handoff-in"
HERDR_ENV= HC_TERMINAL_ID= PATH="$RBL_P:$PATH" rr promote.sh --short-title rr-p --size large --source-fr - --handoff "$RRTMP/handoff-in"
assert_eq "$([[ "$RR_OUT" == *"세션이 보입니다"* ]] && echo 알림)|$([[ "$RR_OUT" == *"세션 기동 결과"* ]] && echo 기동)" "알림|" \
  "promote.sh: 끊긴 작업에 이미 세션이 보이면 --handoff 로도 또 띄우지 않음"
# 없으면 새는 실수: 손으로 연 세션이 일하는 worktree 와 브랜치를 되돌리기가 지운다.
HERDR_ENV= HC_TERMINAL_ID= PATH="$RBL_P:$PATH" rr promote_rollback.sh --task rr-p
assert_eq "$([[ "$RR_OUT" == *"세션이 살아 있습니다"* ]] && echo 거부)|$([[ -d "$RR/.worktrees/rr-p" ]] && echo 보존)" "거부|보존" \
  "promote_rollback.sh: 끊긴 작업에 세션이 보이면 되돌리지 않음"
rr promote.sh --short-title rr-p --size large --source-fr -; rr_o1="$RR_OUT"
rr promote.sh --short-title rr-p --size large --source-fr -
assert_eq "$IL_RC|$([[ "$rr_o1" == *"세션 기동 결과"* ]] && echo 기동)|$([[ "$RR_OUT" == *"이미 진행 중"* && "$RR_OUT" != *"세션 기동 결과"* ]] && echo 거부)" "130|기동|거부" \
  "promote.sh: 착수 표시를 올리다 끊은 뒤 같은 명령이 한 번만 세션을 띄움"
# 없으면 새는 실수: 자동으로 띄우지 못해(launch=none) 손으로 연 세션이 일하는 worktree 와 브랜치를 되돌리기가 지운다.
HERDR_ENV= HC_TERMINAL_ID= PATH="$RBL_P:$PATH" rr promote_rollback.sh --task rr-p
assert_eq "$([[ "$RR_OUT" == *"세션이 살아 있습니다(launch=none"* ]] && echo 거부)|$([[ -d "$RR/.worktrees/rr-p" ]] && echo 보존)" "거부|보존" \
  "promote_rollback.sh: 자동으로 띄우지 못한 작업에 손으로 연 세션이 보이면 되돌리지 않음"
_blk_leave
) >"$_BLK_DIR/rerun1.out" 2>"$_BLK_DIR/rerun1.err" &
_blk_started rerun1
fi
if _blk_want rerun2; then
(
_blk_enter rerun2
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
echo "== submodule 받기·되돌리기를 끊은 뒤 다시 실행 =="
rr_setup
# 없으면 새는 실수: 이어 간 세션이 빈 submodule 로 시작하는데 아무 안내도 없다.
rr_cut "submodule update -- rr-lib" - promote.sh --short-title rr-s --size large --source-fr -
rr promote.sh --short-title rr-s --size large --source-fr -
assert_eq "$IL_RC|$([[ "$RR_OUT" == *"세션 기동 결과"* ]] && echo 기동)|$([[ -e "$RR/.worktrees/rr-s/rr-lib/.git" ]] && echo 받음 || echo 비어있음)" "130|기동|받음" \
  "promote.sh: submodule 을 받다 끊은 뒤 다시 실행하면 submodule 을 받고 이어 감"
# 없으면 새는 실수: 원격 브랜치가 남았는데 알리지 않고 완료라고 한다.
rr_cut "push -q --no-follow-tags" wait promote_rollback.sh --task rr-s
rr promote_rollback.sh --task rr-s
rr_oid="$(git -C "$RRO" rev-parse --verify -q refs/heads/fr/rr-s || true)"
assert_eq "$IL_RC|${rr_oid:+원격남음}|$([[ -n "$rr_oid" && "$RR_OUT" == *"--force-with-lease=refs/heads/fr/rr-s:${rr_oid} origin :refs/heads/fr/rr-s"* ]] && echo 알림 || echo 알림없음)" "130|원격남음|알림" \
  "promote_rollback.sh: 원격 표시를 지우다 끊은 뒤 다시 실행하면 남은 원격 브랜치와 삭제 명령을 알림"
_blk_leave
) >"$_BLK_DIR/rerun2.out" 2>"$_BLK_DIR/rerun2.err" &
_blk_started rerun2
fi

# 블록 rollback-orca — Orca 갈래 resolve-launch·rollback (새 저장소, 자기 stub 폴더).
if _blk_want rollback-orca; then
(
_blk_enter rollback-orca
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
RBREPO="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (orca resolve-launch 저장소)" >&2; exit 1; }
[[ -n "$RBREPO" && -d "$RBREPO" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (orca resolve-launch 저장소)" >&2; exit 1; }
RBREPO="$(cd "$RBREPO" && pwd -P)"
_ast_cleanup+=("$RBREPO")
seed_repo "$RBREPO"
rbl_setup

# ---- Orca 갈래 resolve-launch (change spec D4, Task 2: 2h~2k) — 실제 진입점 `rd task resolve-launch`, `orca` 는 PATH 대역 ----
LCO="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (orca 대역)" >&2; exit 1; }
LCO="$(cd "$LCO" && pwd -P)"
_ast_cleanup+=("$LCO")
mkdir -p "$LCO/bin"
# 대역 orca — `$LCO/scn` 의 `<두 단어>\t<rc>\t<응답 파일>` 행으로 응답하고 모든 호출을 `$LCO/orca.log` 에 남긴다.
cat > "$LCO/bin/orca" <<STUBEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$LCO/orca.log"
key="\$1 \$2"
while IFS=\$'\t' read -r k rc resp; do
  if [[ "\$k" == "\$key" ]]; then
    [[ -n "\$resp" && -f "\$resp" ]] && cat "\$resp"
    exit "\$rc"
  fi
done < "$LCO/scn"
exit 2
STUBEOF
chmod +x "$LCO/bin/orca"
lco_reset() { : > "$LCO/scn"; : > "$LCO/orca.log"; rm -f "$LCO"/resp.*; }
lco_scn() {  # <두 단어> <rc> <응답 본문>
  local n; n="$(wc -l < "$LCO/scn" | tr -d ' ')"
  printf '%s' "$3" > "$LCO/resp.$n"
  printf '%s\t%s\t%s\n' "$1" "$2" "$LCO/resp.$n" >> "$LCO/scn"
}
# lco_mk <slug> <launch-tab> [<launch-pane>] — launch=unknown·launch-backend=orca 행을 만든다. stdout: worktree 경로
lco_mk() {
  ( cd "$RBREPO" && bash rd-workflow/scripts/lifecycle/promote.sh --short-title "$1" --size large --source-fr - ) >/dev/null 2>&1
  ( cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert "$1" launch=unknown launch-backend=orca launch-tab="$2" launch-pane="${3-}"; tasks_index_get "$1" worktree-path' _ "$1" "$2" "${3-}" )
}
lco_launch() { ( cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get "$1" launch' _ "$1" 2>/dev/null || true ); }
# lco_resolve <slug> <env...> — resolve-launch 를 주어진 환경으로 실행한다. stdout+stderr, rc 는 LCO_RC.
lco_resolve() {
  local slug="$1"; shift
  LCO_RC=0
  ( cd "$RBREPO" && env -u HERDR_ENV -u HC_TERMINAL_ID RD_LAUNCH_PROMPT_TIMEOUT=6 "$@" bash rd-workflow/scripts/rd task resolve-launch "$slug" 2>&1 ) || LCO_RC=$?
}
LCO_SHOW='{"ok":true,"result":{"orcaSessionId":"s1","kind":"chat","places":[{"worktreeId":"repo::WT"}]}}'
LCO_WAIT='{"ok":true,"result":{"orcaSessionId":"s1","kind":"chat","entries":[{"kind":"message","role":"user","text":"x"}],"state":"waiting"}}'
LCO_DONE='{"ok":true,"result":{"orcaSessionId":"s1","kind":"chat","entries":[{"kind":"message","role":"user","text":"x"},{"kind":"message","role":"assistant","text":"y"}],"state":"working"}}'

# 2h 채팅 행 — 1회차: 살아 있으나 미처리 → unknown 유지·재전송 없음 / 2회차: 처리 확인 → ok
lco_wt="$(lco_mk lcochat structured-agent-session-s1)"
lco_reset; lco_scn "agent show" 0 "${LCO_SHOW//WT/$lco_wt}"; lco_scn "agent read" 0 "$LCO_WAIT"
_t0=$SECONDS
_o="$(lco_resolve lcochat PATH="$LCO/bin:$RBL_P:$PATH" ORCA_AGENT_SESSION_ID=sess1; printf '%s\n' "$LCO_RC")"
LCO_RC="${_o##*$'\n'}"; _o="${_o%$'\n'*}"
[[ "$LCO_RC" -ne 0 && "$(lco_launch lcochat)" == unknown && "$_o" == *"문구를 붙여 넣지 마십시오"* ]] \
  && pass "2h-1 orca 채팅: 살아 있으나 미처리 → unknown 유지" || fail "2h-1: rc=$LCO_RC launch=$(lco_launch lcochat): $_o"
! grep -qE 'agent launch|orchestration' "$LCO/orca.log" && grep -q '^agent read s1' "$LCO/orca.log" \
  && pass "2h-1 재전송 없음(agent launch·orchestration 호출 없음, agent read 는 있음)" || fail "2h-1 orca.log: $(cat "$LCO/orca.log")"
lco_reset; lco_scn "agent show" 0 "${LCO_SHOW//WT/$lco_wt}"; lco_scn "agent read" 0 "$LCO_DONE"
_o="$(lco_resolve lcochat PATH="$LCO/bin:$RBL_P:$PATH" ORCA_AGENT_SESSION_ID=sess1; printf '%s\n' "$LCO_RC")"
LCO_RC="${_o##*$'\n'}"; _o="${_o%$'\n'*}"
[[ "$LCO_RC" -eq 0 && "$(lco_launch lcochat)" == ok ]] \
  && pass "2h-2 orca 채팅: assistant entry 확인 → launch=ok" || fail "2h-2: rc=$LCO_RC launch=$(lco_launch lcochat): $_o"
echo "  (2h 소요 $((SECONDS - _t0))초)"

# 2i 터미널 행 — 미처리 → unknown / agent list 의 paneKey 항목이 working → ok
lco_wt="$(lco_mk lcoterm term_t1 p:1)"
LCO_TSHOW='{"ok":true,"result":{"terminal":{"handle":"term_t1","connected":true,"worktreePath":"WT"}}}'
lco_reset; lco_scn "terminal show" 0 "${LCO_TSHOW//WT/$lco_wt}"; lco_scn "agent list" 0 '{"ok":true,"result":{"agents":[{"orcaSessionId":"o9","paneKey":"p:9","state":"done","lastAssistantMessage":"z"}]}}'
_o="$(lco_resolve lcoterm PATH="$LCO/bin:$RBL_P:$PATH" ORCA_TERMINAL_HANDLE=term_x; printf '%s\n' "$LCO_RC")"
LCO_RC="${_o##*$'\n'}"; _o="${_o%$'\n'*}"
[[ "$LCO_RC" -ne 0 && "$(lco_launch lcoterm)" == unknown ]] \
  && pass "2i orca 터미널: 같은 paneKey 항목 없음 → unknown 유지" || fail "2i-1: rc=$LCO_RC launch=$(lco_launch lcoterm): $_o"
lco_reset; lco_scn "terminal show" 0 "${LCO_TSHOW//WT/$lco_wt}"; lco_scn "agent list" 0 '{"ok":true,"result":{"agents":[{"orcaSessionId":"o1","paneKey":"p:1","state":"working"}]}}'
_o="$(lco_resolve lcoterm PATH="$LCO/bin:$RBL_P:$PATH" ORCA_TERMINAL_HANDLE=term_x; printf '%s\n' "$LCO_RC")"
LCO_RC="${_o##*$'\n'}"; _o="${_o%$'\n'*}"
[[ "$LCO_RC" -eq 0 && "$(lco_launch lcoterm)" == ok ]] \
  && pass "2i orca 터미널: paneKey 항목이 working → launch=ok" || fail "2i-2: rc=$LCO_RC launch=$(lco_launch lcoterm): $_o"

# 2j AC4 — Orca 변수만 비운 셸(CLI 는 PATH 에 있음): 조회·전송 없이 unknown 과 안내
lco_wt="$(lco_mk lcoenv structured-agent-session-s1)"
lco_reset; lco_scn "agent show" 0 "${LCO_SHOW//WT/$lco_wt}"; lco_scn "agent read" 0 "$LCO_DONE"
_o="$(lco_resolve lcoenv PATH="$LCO/bin:$RBL_P:$PATH" ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE=; printf '%s\n' "$LCO_RC")"
LCO_RC="${_o##*$'\n'}"; _o="${_o%$'\n'*}"
[[ "$LCO_RC" -ne 0 && "$(lco_launch lcoenv)" == unknown && "$_o" == *"기동한 환경에서 다시 실행"* && "$_o" == *"--assume-ended"* ]] \
  && pass "2j Orca 변수 없는 셸 → unknown 과 기동한 환경 안내" || fail "2j: rc=$LCO_RC launch=$(lco_launch lcoenv): $_o"
[[ ! -s "$LCO/orca.log" ]] && pass "2j orca 를 한 번도 부르지 않았다(orca.log 비어 있음)" || fail "2j orca.log: $(cat "$LCO/orca.log")"

# 2k CLI 자체가 없는 셸(Orca 변수 있음, PATH 에 orca 없음) → 같은 안내
_lco_path=""; _lco_old="$IFS"; IFS=':'
for _d in $PATH; do [[ -n "$_d" && ! -x "$_d/orca" ]] && _lco_path="${_lco_path:+$_lco_path:}$_d"; done
IFS="$_lco_old"
_o="$(lco_resolve lcoenv PATH="$RBL_P:$_lco_path" ORCA_AGENT_SESSION_ID=sess1; printf '%s\n' "$LCO_RC")"
LCO_RC="${_o##*$'\n'}"; _o="${_o%$'\n'*}"
[[ "$LCO_RC" -ne 0 && "$(lco_launch lcoenv)" == unknown && "$_o" == *"기동한 환경에서 다시 실행"* && "$_o" == *"--assume-ended"* ]] \
  && pass "2k orca CLI 없는 셸 → unknown 과 같은 안내" || fail "2k: rc=$LCO_RC launch=$(lco_launch lcoenv): $_o"

# 3g launch=ok 인 orca 행 + rollback (change spec D5·AC3) — 실제 진입점 promote_rollback.sh
#   종료(places: [])면 --assume-ended 없이 통과하고, 생존(places 에 그 worktree)이면 취소하지 않으며, 어느 쪽도 인계를 다시 보내지 않는다.
lco_mk_ok() {  # <slug> <launch-tab> — launch=ok 행. stdout: worktree 경로
  local w; w="$(lco_mk "$1" "$2")"
  ( cd "$RBREPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert "$1" launch=ok' _ "$1" ) >/dev/null
  printf '%s\n' "$w"
}
rbl_procs '' ''
lco_rbenv=(env -u HERDR_ENV -u HC_TERMINAL_ID "PATH=$LCO/bin:$RBL_P:$PATH" ORCA_AGENT_SESSION_ID=sess1)
lco_wt="$(lco_mk_ok lco3gend structured-agent-session-s1)"
lco_reset; lco_scn "agent show" 0 '{"ok":true,"result":{"orcaSessionId":"s1","kind":"chat","places":[]}}'
rbl_rc=0; rbl_out="$( cd "$RBREPO" && "${lco_rbenv[@]}" bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task lco3gend 2>&1 )" || rbl_rc=$?
[[ "$rbl_rc" -eq 0 && "$rbl_out" == *"이미 종료된 것으로 확인됐습니다"* ]] && rbl_gone lco3gend "$lco_wt" \
  && pass "3g orca 채팅 launch=ok·places: [] → --assume-ended 없이 rollback 통과" \
  || fail "3g 종료 통과: rc=$rbl_rc wt=$([[ -d "$lco_wt" ]] && echo 있음 || echo 없음): $rbl_out"
lco_wt="$(lco_mk_ok lco3galive structured-agent-session-s1)"
lco_reset; lco_scn "agent show" 0 "$(printf '{"ok":true,"result":{"orcaSessionId":"s1","kind":"chat","places":[{"worktreeId":"repo::%s"}]}}' "$lco_wt")"
rbl_rc=0; rbl_out="$( cd "$RBREPO" && "${lco_rbenv[@]}" bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task lco3galive 2>&1 )" || rbl_rc=$?
[[ "$rbl_rc" -eq 1 && "$rbl_out" == *"취소하지 않습니다"* ]] && rbl_kept lco3galive "$lco_wt" \
  && pass "3g orca 채팅 launch=ok·places 에 worktree → rollback 이 취소하지 않음" \
  || fail "3g 생존 거부: rc=$rbl_rc wt=$([[ -d "$lco_wt" ]] && echo 있음 || echo 없음): $rbl_out"
! grep -qE 'agent launch|orchestration' "$LCO/orca.log" && grep -q '^agent show s1' "$LCO/orca.log" \
  && pass "3g 재조회 중 재전송 없음(agent launch·orchestration 호출 없음, agent show 는 있음)" || fail "3g orca.log: $(cat "$LCO/orca.log")"

# 3h launch=unknown 행 + places: [] → resolve-launch 가 --assume-ended 없이 launch=failed 로 확정
lco_wt="$(lco_mk lco3h structured-agent-session-s1)"
lco_reset; lco_scn "agent show" 0 '{"ok":true,"result":{"orcaSessionId":"s1","kind":"chat","places":[]}}'
_o="$(lco_resolve lco3h PATH="$LCO/bin:$RBL_P:$PATH" ORCA_AGENT_SESSION_ID=sess1; printf '%s\n' "$LCO_RC")"
LCO_RC="${_o##*$'\n'}"; _o="${_o%$'\n'*}"
[[ "$LCO_RC" -eq 0 && "$(lco_launch lco3h)" == failed ]] \
  && pass "3h orca launch=unknown·places: [] → 플래그 없이 launch=failed" || fail "3h: rc=$LCO_RC launch=$(lco_launch lco3h): $_o"
_blk_leave
) >"$_BLK_DIR/rollback-orca.out" 2>"$_BLK_DIR/rollback-orca.err" &
_blk_started rollback-orca
fi

# 케이스마다 새 fixture 를 쓴다 — 한 fixture 에 다른 착수 표시가 남으면 어느 판정이 멈췄는지 가려진다.
DG_ROOT="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (중복 착수)" >&2; exit 1; }
[[ -n "$DG_ROOT" && -d "$DG_ROOT" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (중복 착수)" >&2; exit 1; }
DG_ROOT="$(cd "$DG_ROOT" && pwd -P)"
_ast_cleanup+=("$DG_ROOT")
DG_FR="rd-workflow-workspace/backlog/items/2026-11-01-dg-fr.md"
DG_N=0
# dg_fixture <dir> — <dir>/remote.git(bare) + <dir>/a(이 clone) + <dir>/b(다른 clone, user.name other)
#   같은 모양을 케이스마다 새로 만들지 않고, 틀($DG_TPL)을 한 번 만들어 복사한다. 틀에 든 절대 경로는 두 clone 의
#   origin URL 뿐이라 복사 뒤 그것만 새 경로로 고친다. a 의 seed 커밋은 seed 틀에 FR 파일을 더해 amend 한 것이다.
dg_fixture_build() {
  local d="$1"
  mkdir -p "$d"
  git init -q --bare -b main "$d/remote.git"
  seed_repo "$d/a"
  printf '# FR\n\n- status: validated\n' > "$d/a/$DG_FR"
  git -C "$d/a" add -A && git -C "$d/a" commit -q --amend -m seed
  git -C "$d/a" remote add origin "$d/remote.git"
  git -C "$d/a" push -q origin main
  git clone -q "$d/remote.git" "$d/b"
  git -C "$d/b" config user.email o@o && git -C "$d/b" config user.name other
}
DG_TPL="$DG_ROOT/tpl"; dg_fixture_build "$DG_TPL"
dg_fixture() {
  local d="$1"
  cp_tree "$DG_TPL" "$d"
  git -C "$d/a" remote set-url origin "$d/remote.git"
  git -C "$d/b" remote set-url origin "$d/remote.git"
}
dg_new() { DG_N=$((DG_N+1)); DG_D="$DG_ROOT/f$DG_N"; dg_fixture "$DG_D"; }
# dg_promote <clone> <args...> — OUT(stdout+stderr)·RC
dg_promote() {
  local c="$1"; shift
  RC=0
  OUT="$( cd "$c" && bash rd-workflow/scripts/lifecycle/promote.sh "$@" 2>&1 )" || RC=$?
}
dg_remote_oid() { git -C "$1/remote.git" rev-parse --verify -q "$2" 2>/dev/null || true; }
dg_idx() { ( cd "$1" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get "$1" fr-branch' _ "$2" 2>/dev/null ) || true; }

# 블록 dup1 — 중복 착수 확인: 원격 발견 갈래 (T1~T3b, T11). 케이스마다 새 fixture.
if _blk_want dup1; then
(
_blk_enter dup1
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
echo "== promote 중복 착수 확인 (fr-do-duplicate-start-guard) =="
# T1 — 다른 clone 이 같은 slug 로 착수해 push
dg_new
dg_promote "$DG_D/b" --short-title dg-a --size small --source-fr "$DG_FR"
git -C "$DG_D/b" push -q origin fr/dg-a
dg_oid="$(dg_remote_oid "$DG_D" refs/heads/fr/dg-a)"
dg_promote "$DG_D/a" --short-title dg-a --size small --source-fr "$DG_FR"
[[ "$RC" -eq 1 ]] && pass "T1 같은 slug 의 원격 착수 → RC=1" || fail "T1 RC=$RC: $OUT"
[[ "$OUT" == *"중복 착수"* && "$OUT" == *"fr/dg-a"* && "$OUT" == *"git push --no-follow-tags --force-with-lease=refs/heads/fr/dg-a:${dg_oid}"* ]] \
  && pass "T1 멈춤 출력에 이름과 lease 명령" || fail "T1 출력: $OUT"
if git -C "$DG_D/a" rev-parse --verify -q refs/heads/fr/dg-a >/dev/null 2>&1; then fail "T1 로컬 fr/dg-a 가 생겼다"; else pass "T1 로컬 fr/dg-a 없음"; fi
[[ ! -e "$DG_D/a/.worktrees/dg-a" ]] && pass "T1 worktree 없음" || fail "T1 worktree 가 생겼다"
[[ -z "$(dg_idx "$DG_D/a" dg-a)" ]] && pass "T1 색인 없음" || fail "T1 색인이 생겼다"

# T2 — 다른 slug 로 같은 FR 착수
dg_new
dg_promote "$DG_D/b" --short-title dg-other --size small --source-fr "$DG_FR"
git -C "$DG_D/b" push -q origin fr/dg-other
dg_promote "$DG_D/a" --short-title dg-a2 --size small --source-fr "$DG_FR"
[[ "$RC" -eq 1 && "$OUT" == *"fr/dg-other"* ]] && pass "T2 같은 FR 다른 slug → RC=1, fr/dg-other" || fail "T2 RC=$RC: $OUT"

# T2b — PR 정리 커밋이 source-fr 를 비운 원격 끝, 착수 전에 원격에 없는 등록 커밋이 있는 경우
dg_new
printf '# FR2\n\n- status: validated\n' > "$DG_D/b/rd-workflow-workspace/backlog/items/2026-11-02-dg-other-fr.md"
git -C "$DG_D/b" add -A && git -C "$DG_D/b" commit -q -m "docs: FR 등록"
dg_promote "$DG_D/b" --short-title dg-pr --size small --source-fr "$DG_FR"
dg_ts="$DG_D/b/.worktrees/dg-pr/rd-workflow-workspace/.lifecycle/task-state"
sed -i.bak -e 's/^source-fr=.*/source-fr=-/' -e 's/^review-session=.*/review-session=null/' "$dg_ts" && rm -f "$dg_ts.bak"
git -C "$DG_D/b/.worktrees/dg-pr" add -A && git -C "$DG_D/b/.worktrees/dg-pr" commit -q -m "chore: PR 정리"
git -C "$DG_D/b" push -q origin fr/dg-pr
dg_promote "$DG_D/a" --short-title dg-x --size small --source-fr "$DG_FR"
[[ "$RC" -eq 1 && "$OUT" == *"fr/dg-pr"* ]] && pass "T2b 착수 커밋에서 FR 을 읽어 멈춘다" || fail "T2b RC=$RC: $OUT"

# T3a — 원격 기본 브랜치에서 FR 이 done
dg_new
sed -i.bak 's/^- status:.*/- status: done/' "$DG_D/b/$DG_FR" && rm -f "$DG_D/b/$DG_FR.bak"
git -C "$DG_D/b" add -A && git -C "$DG_D/b" commit -q -m "chore: FR done"
git -C "$DG_D/b" push -q origin main
dg_promote "$DG_D/a" --short-title dg-d --size small --source-fr "$DG_FR"
[[ "$RC" -eq 1 && "$OUT" == *"done"* ]] && pass "T3a 원격에서 done 인 FR → RC=1" || fail "T3a RC=$RC: $OUT"

# T3a2 — 원격 기본 브랜치에서 FR 이 PR 머지 대기(구현은 끝남)
sed -i.bak 's/^- status:.*/- status: awaiting-merge/' "$DG_D/b/$DG_FR" && rm -f "$DG_D/b/$DG_FR.bak"
git -C "$DG_D/b" add -A && git -C "$DG_D/b" commit -q -m "chore: FR 머지 대기"
git -C "$DG_D/b" push -q origin main
dg_promote "$DG_D/a" --short-title dg-d --size small --source-fr "$DG_FR"
[[ "$RC" -eq 1 && "$OUT" == *"awaiting-merge(PR 머지 대기)"* ]] && pass "T3a2 원격에서 awaiting-merge 인 FR → RC=1" || fail "T3a2 RC=$RC: $OUT"

# T3b — 이 작업에 없는 커밋을 가리키는 같은 이름의 원격 발행 태그
dg_new
printf 'x\n' > "$DG_D/b/dg-pub.txt"
git -C "$DG_D/b" add -A && git -C "$DG_D/b" commit -q -m "feat: 다른 곳 발행"
git -C "$DG_D/b" tag fr/2026-11-25-0000/dg-t HEAD -m x
git -C "$DG_D/b" push -q origin main fr/2026-11-25-0000/dg-t
dg_promote "$DG_D/a" --short-title dg-t --size small --source-fr -
[[ "$RC" -eq 1 && "$OUT" == *"fr/2026-11-25-0000/dg-t"* ]] && pass "T3b 같은 이름 발행 태그 → RC=1" || fail "T3b RC=$RC: $OUT"

# T11 — dup_claim_report·dup_claim_push 반환
dg_o="$(git -C "$DG_ROOT/f1/a" rev-parse HEAD)"
dg_r="$( ( source "$SCRIPT_DIR/_dup_guard.sh"; DUP_SCAN_ROOT="$DG_ROOT/f1/a"; dup_claim_report 1 dg-a "$dg_o" x ) 2>&1 )" && dg_rc=0 || dg_rc=$?
[[ "$dg_rc" -eq 1 && "$dg_r" == *"되돌리기(기본 체크아웃에서 실행합니다): cd $(printf '%q' "$DG_ROOT/f1/a") && bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task dg-a"* ]] \
  && pass "T11 rc 1 → 반환 1, 되돌리기 줄" || fail "T11 rc 1: rc=$dg_rc $dg_r"
dg_r="$( ( source "$SCRIPT_DIR/_dup_guard.sh"; dup_claim_report 3 dg-a "$dg_o" 'net' ) 2>&1 )" && dg_rc=0 || dg_rc=$?
[[ "$dg_rc" -eq 0 && "$dg_r" == *"착수 표시를 원격에 올리지 못했습니다(net)"* ]] \
  && pass "T11 rc 3 → 반환 0, 경고 줄" || fail "T11 rc 3: rc=$dg_rc $dg_r"
dg_new_c="$(git -C "$DG_ROOT/f1/a" commit-tree 'HEAD^{tree}' -p HEAD -m x)"
dg_rc=0; ( source "$SCRIPT_DIR/_dup_guard.sh"; dup_claim_push "$DG_ROOT/f1/a" dg-a "$dg_new_c" ) >/dev/null 2>&1 || dg_rc=$?
[[ "$dg_rc" -eq 1 ]] && pass "T11 다른 이력이 먼저 올라가 있으면 push rc 1" || fail "T11 push rc=$dg_rc"
_blk_leave
) >"$_BLK_DIR/dup1.out" 2>"$_BLK_DIR/dup1.err" &
_blk_started dup1
fi

# 블록 dup1b — 중복 착수 확인: 로컬 진행·발견 2건·발행 뒤 남은 브랜치·조사 무변경 (T4·T12·T2c·T7~T7d·T10). fixture 번호는 f51 부터.
if _blk_want dup1b; then
(
_blk_enter dup1b
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
DG_N=50
# T4 — origin 이 없는 저장소: 같은 FR 의 로컬 진행
dg_new
cp_tree "$DG_D/a" "$DG_D/loc"
git -C "$DG_D/loc" remote remove origin
dg_promote "$DG_D/loc" --short-title dg-l1 --size small --source-fr "$DG_FR"
[[ "$RC" -eq 0 ]] && pass "T4 첫 로컬 착수 성공" || fail "T4 첫 착수 RC=$RC: $OUT"
dg_promote "$DG_D/loc" --short-title dg-l2 --size small --source-fr "$DG_FR"
[[ "$RC" -eq 1 && "$OUT" == *"이 clone 에서 같은 FR 이 진행 중"* ]] && pass "T4 같은 FR 로컬 진행 → RC=1" || fail "T4 RC=$RC: $OUT"
[[ "$OUT" == *"bash rd-workflow/scripts/rd task list 에서 확인합니다"* && "$OUT" == *"promote_rollback.sh --task <그 slug>"* ]] \
  && pass "T4 안내: slug 확인 방법과 rollback 명령" || fail "T4 안내: $OUT"
if git -C "$DG_D/loc" rev-parse --verify -q refs/heads/fr/dg-l2 >/dev/null 2>&1; then fail "T4 fr/dg-l2 가 생겼다"; else pass "T4 fr/dg-l2 없음"; fi

# T12 — 로컬 전용 저장소에서 같은 명령 재실행: 문구 그대로
dg_promote "$DG_D/loc" --short-title dg-l1 --size small --source-fr "$DG_FR"
[[ "$RC" -eq 1 && "$OUT" == *"이미 진행 중"* && "$OUT" == *"아무것도 바꾸지 않습니다"* && "$OUT" != *"로컬 작업은 바꾸지 않습니다"* ]] \
  && pass "T12 로컬 전용 재실행은 「아무것도 바꾸지 않습니다」 그대로" || fail "T12 RC=$RC: $OUT"

# T2c — 같은 FR 을 다른 slug 두 개로 착수한 원격 브랜치 2개: 발견마다 한 줄, 다음 행동과 lease 명령도 각각
dg_new
dg_promote "$DG_D/b" --short-title dg-o1 --size small --source-fr "$DG_FR"
git -C "$DG_D/b" branch fr/dg-o2 fr/dg-o1
git -C "$DG_D/b" push -q origin fr/dg-o1 fr/dg-o2
dg_r="$(dg_remote_oid "$DG_D" refs/heads/fr/dg-o1)"
dg_promote "$DG_D/a" --short-title dg-m --size small --source-fr "$DG_FR"
[[ "$RC" -eq 1 ]] && pass "T2c 발견 2건 → RC=1" || fail "T2c RC=$RC: $OUT"
[[ "$OUT" == *$'\n  - 다른 clone 이 착수했습니다: 원격 fr/dg-o1 '* && "$OUT" == *$'\n  - 다른 clone 이 착수했습니다: 원격 fr/dg-o2 '* ]] \
  && pass "T2c 발견이 줄마다 하나씩 출력" || fail "T2c 발견 줄: $OUT"
[[ "$OUT" == *"--force-with-lease=refs/heads/fr/dg-o1:${dg_r} origin :refs/heads/fr/dg-o1"* \
   && "$OUT" == *"--force-with-lease=refs/heads/fr/dg-o2:${dg_r} origin :refs/heads/fr/dg-o2"* \
   && "$OUT" == *"git fetch origin fr/dg-o1:fr/dg-o1 "* && "$OUT" == *"git fetch origin fr/dg-o2:fr/dg-o2 "* ]] \
  && pass "T2c 두 브랜치의 이어 가기·lease 삭제 명령" || fail "T2c 다음 행동: $OUT"
[[ "$OUT" != *"claimed-fr"* && "$OUT" != *"awk:"* ]] \
  && pass "T2c 날것 종류 이름·awk 오류 없음" || fail "T2c 깨진 출력: $OUT"

# T7 — 태그 객체가 로컬에 없는 같은 slug 재사용(발행 뒤 남은 브랜치)
dg_new
printf 'c\n' > "$DG_D/b/dg-c.txt"
git -C "$DG_D/b" add -A && git -C "$DG_D/b" commit -q -m "feat: C"
dg_c="$(git -C "$DG_D/b" rev-parse HEAD)"
git -C "$DG_D/b" push -q origin main
git -C "$DG_D/b" push -q origin "${dg_c}:refs/heads/fr/dg-reuse"
git -C "$DG_D/b" tag fr/2026-01-01-0000/dg-reuse "$dg_c" -m x
git -C "$DG_D/b" push -q origin fr/2026-01-01-0000/dg-reuse
git -C "$DG_D/a" pull -q --no-tags origin main
dg_t7="$(git -C "$DG_D/b" rev-parse refs/tags/fr/2026-01-01-0000/dg-reuse)"
if git -C "$DG_D/a" cat-file -e "$dg_t7" 2>/dev/null; then fail "T7 전제 붕괴: 태그 객체가 로컬에 있다"; else pass "T7 전제: 태그 객체가 로컬에 없다"; fi
dg_promote "$DG_D/a" --short-title dg-reuse --size small --source-fr -
[[ "$RC" -eq 0 ]] && pass "T7 같은 slug 재사용은 막지 않는다" || fail "T7 RC=$RC: $OUT"
[[ "$(dg_remote_oid "$DG_D" refs/heads/fr/dg-reuse)" == "$(git -C "$DG_D/a" rev-parse fr/dg-reuse)" ]] \
  && pass "T7 원격 fr/dg-reuse 가 새 착수 커밋" || fail "T7 원격 fr/dg-reuse: $(dg_remote_oid "$DG_D" refs/heads/fr/dg-reuse)"

# T7b — PR squash 병합 뒤 남은 브랜치(태그 pr-head 가 브랜치 끝)
dg_new
git -C "$DG_D/b" switch -q -c p
printf 'p\n' > "$DG_D/b/dg-p.txt"
git -C "$DG_D/b" add -A && git -C "$DG_D/b" commit -q -m "feat: P"
dg_p="$(git -C "$DG_D/b" rev-parse HEAD)"
git -C "$DG_D/b" push -q origin "p:refs/heads/fr/dg-sq"
git -C "$DG_D/b" switch -q main
printf 's\n' > "$DG_D/b/dg-s.txt"
git -C "$DG_D/b" add -A && git -C "$DG_D/b" commit -q -m "feat: S"
dg_s="$(git -C "$DG_D/b" rev-parse HEAD)"
git -C "$DG_D/b" push -q origin main
git -C "$DG_D/b" tag fr/2026-01-02-0000/dg-sq "$dg_s" -m "$(printf 'archive: dg-sq\npr: u\npr-head: %s' "$dg_p")"
git -C "$DG_D/b" push -q origin fr/2026-01-02-0000/dg-sq
git -C "$DG_D/a" pull -q --no-tags origin main
git -C "$DG_D/a" config push.followTags true
git -C "$DG_D/a" tag local-draft2 main -m x
dg_promote "$DG_D/a" --short-title dg-sq --size small --source-fr -
[[ "$RC" -eq 0 ]] && pass "T7b pr-head 와 같은 남은 브랜치는 막지 않는다" || fail "T7b RC=$RC: $OUT"
[[ "$(dg_remote_oid "$DG_D" refs/heads/fr/dg-sq)" == "$(git -C "$DG_D/a" rev-parse fr/dg-sq)" ]] \
  && pass "T7b 원격 fr/dg-sq 가 새 착수 커밋" || fail "T7b 원격 fr/dg-sq: $(dg_remote_oid "$DG_D" refs/heads/fr/dg-sq)"
[[ "$OUT" == *"발행 뒤 남은 원격 fr/dg-sq"* && "$OUT" == *"바꿨습니다"* ]] \
  && pass "T7b 교체 안내 줄" || fail "T7b 출력: $OUT"
[[ -z "$(dg_remote_oid "$DG_D" refs/tags/local-draft2)" ]] \
  && pass "T7b 교체 push 에 로컬 태그가 따라가지 않음" || fail "T7b 원격에 local-draft2 가 올라갔다"

# T7c — 다른 slug 의 squash 발행 잔여 브랜치(그 slug 태그의 pr-head 가 끝)는 다시 연 FR 의 새 착수를 막지 않는다
dg_new
dg_promote "$DG_D/b" --short-title dg-old --size small --source-fr "$DG_FR"
git -C "$DG_D/b" push -q origin fr/dg-old
dg_p7c="$(git -C "$DG_D/b" rev-parse fr/dg-old)"
printf 's\n' > "$DG_D/b/dg-s7c.txt"
git -C "$DG_D/b" add -A && git -C "$DG_D/b" commit -q -m "feat: squash 발행"
git -C "$DG_D/b" push -q origin main
git -C "$DG_D/b" tag fr/2026-01-03-0000/dg-old HEAD -m "$(printf 'archive: dg-old\npr: u\npr-head: %s' "$dg_p7c")"
git -C "$DG_D/b" push -q origin fr/2026-01-03-0000/dg-old
git -C "$DG_D/a" pull -q --no-tags origin main
dg_t7c="$(git -C "$DG_D/b" rev-parse refs/tags/fr/2026-01-03-0000/dg-old)"
if git -C "$DG_D/a" cat-file -e "$dg_t7c" 2>/dev/null; then fail "T7c 전제 붕괴: 태그 객체가 로컬에 있다"; else pass "T7c 전제: 태그 객체가 로컬에 없다"; fi
dg_promote "$DG_D/a" --short-title dg-new --size small --source-fr "$DG_FR"
[[ "$RC" -eq 0 && "$OUT" != *"중복 착수"* ]] \
  && pass "T7c 다른 slug 의 발행 잔여 브랜치는 막지 않는다" || fail "T7c RC=$RC: $OUT"

# T7d — 숫자형 slug: 원격에 fr/01 만 있을 때 slug 1 의 원격 조회는 fr/01 의 끝을 가져오지 않는다(awk 숫자 비교 회귀)
git -C "$DG_D/b" push -q origin HEAD:refs/heads/fr/01
dg_t7d="$( ( source "$SCRIPT_DIR/_dup_guard.sh"; dup_scan "$DG_D/a" 1 "" start >/dev/null 2>&1 || true; printf '%s' "$DUP_REMOTE_SLUG_OID" ) )"
git -C "$DG_D/remote.git" update-ref -d refs/heads/fr/01
[[ -z "$dg_t7d" ]] && pass "T7d 숫자형 slug 1 이 원격 fr/01 의 끝을 가져오지 않음" || fail "T7d DUP_REMOTE_SLUG_OID=$dg_t7d"

# T10 — 조사는 공유 ref 를 바꾸지 않는다(--dry-run·멈춤 모두)
dg_new
git -C "$DG_D/a" fetch -q origin
printf 'm\n' > "$DG_D/b/dg-m.txt"
git -C "$DG_D/b" add -A && git -C "$DG_D/b" commit -q -m "feat: main 전진"
git -C "$DG_D/b" push -q origin main
dg_promote "$DG_D/b" --short-title dg-a --size small --source-fr "$DG_FR"
git -C "$DG_D/b" push -q origin fr/dg-a
dg_t10_ref="$(git -C "$DG_D/a" rev-parse refs/remotes/origin/main)"
dg_t10_fh="$(cksum < "$DG_D/a/.git/FETCH_HEAD")"
dg_promote "$DG_D/a" --short-title dg-a --size small --source-fr "$DG_FR" --dry-run
[[ "$RC" -eq 1 && "$OUT" == *"중복 착수"* ]] && pass "T10 --dry-run 도 멈춤 출력" || fail "T10 dry-run RC=$RC: $OUT"
dg_promote "$DG_D/a" --short-title dg-a --size small --source-fr "$DG_FR"
[[ "$RC" -eq 1 ]] && pass "T10 실제 실행 RC=1" || fail "T10 RC=$RC: $OUT"
[[ "$(git -C "$DG_D/a" rev-parse refs/remotes/origin/main)" == "$dg_t10_ref" ]] \
  && pass "T10 원격 추적 ref 가 그대로" || fail "T10 refs/remotes/origin/main 이 바뀌었다"
[[ "$(cksum < "$DG_D/a/.git/FETCH_HEAD")" == "$dg_t10_fh" ]] \
  && pass "T10 FETCH_HEAD 가 그대로" || fail "T10 FETCH_HEAD 가 바뀌었다"
[[ -z "$(git -C "$DG_D/a" for-each-ref refs/remotes/origin/fr)" ]] \
  && pass "T10 원격 fr 추적 ref 가 생기지 않았다" || fail "T10 refs/remotes/origin/fr 이 생겼다"
_blk_leave
) >"$_BLK_DIR/dup1b.out" 2>"$_BLK_DIR/dup1b.err" &
_blk_started dup1b
fi

# 블록 dup2 — 착수 표시 한 fixture 연쇄: T5 → T5c, T9, T13 (a·b·a13 이 같은 원격을 쓴다). fixture 번호는 f101 부터.
if _blk_want dup2; then
(
_blk_enter dup2
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
DG_N=100
# ---- 착수 표시(Task 2): 한 fixture 에서 T5 → T5c, T9, T13 을 잇는다 (T5b·T6·T6b·T14 는 dup2b 블록의 fixture) ----
# 사본은 첫 promote 전에 만든다(착수 뒤 사본은 worktree 등록이 어긋난다). 같은 FR 겹침이 다른 케이스를 멈추지 않게
# T5 만 dg-local FR, T9 만 DG_FR 을 쓰고 나머지는 source-fr 없이 착수한다.
dg_new
DG_C="$DG_D"
DG_LOCAL_FR="rd-workflow-workspace/backlog/items/2026-11-02-dg-local.md"
printf '# FR\n\n- status: validated\n- summary: 로컬 FR 요약\n' > "$DG_C/a/$DG_LOCAL_FR"
git -C "$DG_C/a" add -A && git -C "$DG_C/a" commit -q -m "docs: FR 등록"
cp_tree "$DG_C/a" "$DG_C/a13"; git -C "$DG_C/a13" remote set-url origin "$DG_C/nowhere.git"

# T5 — 로컬 기본 브랜치에만 있는 FR 등록 커밋 위의 정상 착수
#   표준 출력을 따로 받아 인계 문구가 stdout 에 나오는지도 본다. OUT 은 dg_promote 처럼 두 출력을 합친 값이다.
RC=0
DG_T5_STDOUT="$( cd "$DG_C/a" && bash rd-workflow/scripts/lifecycle/promote.sh --short-title dg-ok --size small --source-fr "$DG_LOCAL_FR" 2>"$DG_C/t5.err" )" || RC=$?
OUT="${DG_T5_STDOUT}"$'\n'"$(cat "$DG_C/t5.err")"
[[ "$RC" -eq 0 ]] && pass "T5 정상 착수 RC=0" || fail "T5 RC=$RC: $OUT"
[[ -n "$(dg_remote_oid "$DG_C" refs/heads/fr/dg-ok)" && "$(dg_remote_oid "$DG_C" refs/heads/fr/dg-ok)" == "$(git -C "$DG_C/a" rev-parse fr/dg-ok)" ]] \
  && pass "T5 원격 fr/dg-ok 가 로컬 끝과 같다" || fail "T5 원격 fr/dg-ok: $(dg_remote_oid "$DG_C" refs/heads/fr/dg-ok)"
[[ "$OUT" == *"착수 표시"* && "$OUT" == *"원격 기본 브랜치에 없는 커밋 1개"* ]] \
  && pass "T5 착수 표시 줄과 미발행 커밋 수" || fail "T5 출력: $OUT"
if git --git-dir "$DG_C/remote.git" show "main:$DG_LOCAL_FR" >/dev/null 2>&1; then fail "T5 원격 기본 브랜치에 FR 상세가 올라갔다"; else pass "T5 원격 기본 브랜치에는 FR 상세 없음"; fi
# 이 스위트는 RD_CHILD_SESSION=1 이라 기동이 none 이다 — 인계 파일이 없어도 손으로 연 세션에 붙여 넣을 인계 문구(개요 포함)를
# stdout 에 낸다. REQUEST·Worktree 줄이 이 작업의 파일·폴더를 가리키는지까지 문구 전체로 본다.
dg_t5_wt="$DG_C/a/.worktrees/dg-ok"
dg_t5_text="promote: 새 세션에 붙여 넣을 인계 문구:"$'\n'"개요: 로컬 FR 요약"$'\n'"작업(FR): dg-ok"$'\n'"REQUEST: ${dg_t5_wt}/REQUEST.md"$'\n'"Worktree: ${dg_t5_wt}"$'\n'"이 작업을 이어서 진행해 주십시오."$'\n'
[[ "$DG_T5_STDOUT" == *"$dg_t5_text"* && "$OUT" != *"promote: 인계 파일 — "* && "$OUT" != *"확정 결정:"* ]] \
  && pass "T5 기동 없음: 인계 파일 없이도 개요가 든 인계 문구를 stdout 에 낸다" || fail "T5 인계 문구(stdout): $DG_T5_STDOUT"

# T5c — 같은 작업의 인계 재실행: 표시가 자기 것이면 「이미 있음」 줄
printf '# handoff\n' > "$DG_C/h5.md"
dg_promote "$DG_C/a" --short-title dg-ok --size small --source-fr "$DG_LOCAL_FR" --handoff "$DG_C/h5.md"
[[ "$OUT" == *"이미 이 작업의 착수 표시가 있습니다"* ]] && pass "T5c 이어 가기에서 이미 있음 줄" || fail "T5c RC=$RC: $OUT"
# 두 줄 모두 이 작업 worktree 의 인계 파일 전체 경로를 가리켜야 한다(기본 체크아웃의 같은 상대 경로가 아님).
dg_t5c_hf="$DG_C/a/.worktrees/dg-ok/rd-workflow-workspace/.lifecycle/handoff.md"
[[ "$OUT" == *"promote: 인계 파일 — ${dg_t5c_hf}"$'\n'"promote: 새 세션에 붙여 넣을 인계 문구:"* \
   && "$OUT" == *"확정 결정: ${dg_t5c_hf} — 먼저 읽고 시작하십시오."* ]] \
  && pass "T5c 기동 없음: 인계 파일이 있으면 경로와 확정 결정 줄을 함께 낸다" || fail "T5c 인계 문구: $OUT"

# T9 — 이어 가기: 다른 브랜치의 표시는 경고, 자기 표시는 착수 커밋만 올림
git -C "$DG_C/b" remote set-url origin "$DG_C/nowhere.git"
dg_promote "$DG_C/b" --short-title dg-rb --size small --source-fr "$DG_FR"
dg_sb="$(git -C "$DG_C/b" rev-parse fr/dg-rb 2>/dev/null || true)"
printf 'i\n' > "$DG_C/b/.worktrees/dg-rb/dg-impl.txt"
git -C "$DG_C/b/.worktrees/dg-rb" add -A && git -C "$DG_C/b/.worktrees/dg-rb" commit -q -m "feat: 구현"
git -C "$DG_C/b" worktree remove --force "$DG_C/b/.worktrees/dg-rb"
dg_promote "$DG_C/a" --short-title dg-ra --size small --source-fr "$DG_FR"
[[ -n "$(dg_remote_oid "$DG_C" refs/heads/fr/dg-ra)" ]] && pass "T9 전제: a 의 표시가 올라갔다" || fail "T9 전제 RC=$RC: $OUT"
git -C "$DG_C/b" remote set-url origin "$DG_C/remote.git"
dg_promote "$DG_C/b" --short-title dg-rb --size small --source-fr "$DG_FR"
[[ "$RC" -eq 0 && "$OUT" == *"이어 가기라 계속합니다"* && "$OUT" == *"fr/dg-ra"* ]] \
  && pass "T9 이어 가기: 경고 줄만 내고 계속(RC=0)" || fail "T9 RC=$RC: $OUT"
[[ -n "$dg_sb" && "$(dg_remote_oid "$DG_C" refs/heads/fr/dg-rb)" == "$dg_sb" ]] \
  && pass "T9 원격 fr/dg-rb = 착수 커밋" || fail "T9 원격: $(dg_remote_oid "$DG_C" refs/heads/fr/dg-rb) 착수=$dg_sb"

# T13 — 동시 착수에서 밀린 쪽의 재시도: 같은 slug 의 다른 이력이면 이어 가기도 멈춘다
dg_promote "$DG_C/a13" --short-title dg-z --size small --source-fr -
dg_promote "$DG_C/b" --short-title dg-z --size small --source-fr -
git -C "$DG_C/a13" remote set-url origin "$DG_C/remote.git"
printf '# handoff\n' > "$DG_C/h13.md"
dg_promote "$DG_C/a13" --short-title dg-z --size small --handoff "$DG_C/h13.md"
[[ "$RC" -eq 1 && "$OUT" == *"중복 착수"* && "$OUT" == *"fr/dg-z"* && "$OUT" != *"세션 기동"* ]] \
  && pass "T13 같은 slug 의 다른 이력: 이어 가기도 RC=1, 기동 없음" || fail "T13 RC=$RC: $OUT"
[[ "$OUT" == *"  이 clone 에도 같은 이름의 작업 fr/dg-z 가 있습니다."* \
   && "$OUT" == *"(기본 체크아웃에서 실행합니다): cd $(printf '%q' "$DG_C/a13") && bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task dg-z && git fetch origin fr/dg-z:fr/dg-z && bash rd-workflow/scripts/lifecycle/promote.sh --short-title dg-z --size small"* \
   && "$OUT" == *"작업을 남기려면(그 착수를 버린 것이 확실할 때): git push --no-follow-tags --force-with-lease=refs/heads/fr/dg-z:"* ]] \
  && pass "T13 로컬에 같은 이름의 작업이 있으면 rollback 뒤 이어 가기 안내" || fail "T13 안내: $OUT"
# T13b — 같은 상태에서 인계 없이 재실행(이미 진행 중 갈래): 다른 이력이 보이면 발행 요청 거절을 알린다
dg_promote "$DG_C/a13" --short-title dg-z --size small --source-fr -
[[ "$RC" -eq 1 && "$OUT" == *"이미 진행 중"* && "$OUT" == *"  같은 이름의 다른 이력이 원격에 있어 이 작업은 발행 요청이 거절됩니다."* ]] \
  && pass "T13b 이미 진행 중 갈래: 발행 요청 거절 안내 줄" || fail "T13b RC=$RC: $OUT"
_blk_leave
) >"$_BLK_DIR/dup2.out" 2>"$_BLK_DIR/dup2.err" &
_blk_started dup2
fi

# 블록 dup2b — 착수 표시: 빈 원격(T5b)·원격 불가(T6·T6b)·followTags(T14)와 안내 문구 헬퍼(T11b~T11d). fixture 번호는 f151 부터.
if _blk_want dup2b; then
(
_blk_enter dup2b
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
DG_N=150
# 사본(a5b·a6·a14)은 첫 promote 전에 만든다. 세 사본 모두 source-fr 가 겹치지 않는다(T5b 만 dg-local FR, 빈 원격).
dg_new
DG_C="$DG_D"
DG_LOCAL_FR="rd-workflow-workspace/backlog/items/2026-11-02-dg-local.md"
printf '# FR\n\n- status: validated\n- summary: 로컬 FR 요약\n' > "$DG_C/a/$DG_LOCAL_FR"
git -C "$DG_C/a" add -A && git -C "$DG_C/a" commit -q -m "docs: FR 등록"
git init -q --bare -b main "$DG_C/empty.git"
cp_tree "$DG_C/a" "$DG_C/a5b"; git -C "$DG_C/a5b" remote set-url origin "$DG_C/empty.git"
cp_tree "$DG_C/a" "$DG_C/a6";  git -C "$DG_C/a6" remote set-url origin "$DG_C/nowhere.git"
cp_tree "$DG_C/a" "$DG_C/a14"
git -C "$DG_C/a14" config push.followTags true
git -C "$DG_C/a14" tag local-draft -m x

# T5b — 기본 브랜치가 없는 빈 원격
dg_promote "$DG_C/a5b" --short-title dg-eb --size small --source-fr "$DG_LOCAL_FR"
[[ "$RC" -eq 0 && "$OUT" != *"중복 확인 경고"* && "$OUT" == *"이력 전체가 올라갔습니다"* ]] \
  && pass "T5b 빈 원격: 경고 없이 이력 전체를 올림" || fail "T5b RC=$RC: $OUT"
[[ -n "$(git -C "$DG_C/empty.git" rev-parse --verify -q refs/heads/fr/dg-eb 2>/dev/null || true)" ]] \
  && pass "T5b 빈 원격에 fr/dg-eb 있음" || fail "T5b 빈 원격에 fr/dg-eb 없음"

# T6 — 원격에 닿지 못함: 경고 후 로컬 착수
dg_promote "$DG_C/a6" --short-title dg-off --size small --source-fr -
dg_s="$(git -C "$DG_C/a6" rev-parse fr/dg-off 2>/dev/null || true)"
[[ "$RC" -eq 0 && "$OUT" == *"원격 중복 확인을 하지 못했습니다"* && -n "$dg_s" ]] \
  && pass "T6 원격 불가: 경고, RC=0, 로컬 착수" || fail "T6 RC=$RC: $OUT"

# T6b — 구현 커밋 뒤 같은 명령: dry-run 은 예정 줄만, 실제 실행은 착수 커밋만 올리고 기동 없이 RC=1
printf 'i\n' > "$DG_C/a6/.worktrees/dg-off/dg-impl.txt"
git -C "$DG_C/a6/.worktrees/dg-off" add -A && git -C "$DG_C/a6/.worktrees/dg-off" commit -q -m "feat: 구현"
git -C "$DG_C/a6" remote set-url origin "$DG_C/remote.git"
dg_promote "$DG_C/a6" --short-title dg-off --size small --source-fr - --dry-run
[[ "$OUT" == *"(dry-run) 착수 표시를 다시 올릴 예정"* && -z "$(dg_remote_oid "$DG_C" refs/heads/fr/dg-off)" ]] \
  && pass "T6b dry-run: 예정 줄만, 원격 변화 없음" || fail "T6b dry-run RC=$RC: $OUT"
dg_promote "$DG_C/a6" --short-title dg-off --size small --source-fr -
[[ "$RC" -eq 1 && "$OUT" == *"착수 표시"* && "$OUT" == *"이미 진행 중"* && "$OUT" == *"로컬 작업은 바꾸지 않습니다"* && "$OUT" != *"세션 기동 결과"* ]] \
  && pass "T6b 실제 실행: RC=1, 표시 올림, 기동 없음" || fail "T6b RC=$RC: $OUT"
[[ "$(dg_remote_oid "$DG_C" refs/heads/fr/dg-off)" == "$dg_s" && "$(git -C "$DG_C/a6" rev-parse fr/dg-off)" != "$dg_s" ]] \
  && pass "T6b 원격 fr/dg-off = 착수 커밋(구현 커밋은 올리지 않음)" || fail "T6b 원격: $(dg_remote_oid "$DG_C" refs/heads/fr/dg-off) 착수=$dg_s"

# T14 — push.followTags=true 여도 로컬 태그는 따라가지 않는다
dg_promote "$DG_C/a14" --short-title dg-tag --size small --source-fr -
[[ -z "$(dg_remote_oid "$DG_C" refs/tags/local-draft)" && -n "$(dg_remote_oid "$DG_C" refs/heads/fr/dg-tag)" ]] \
  && pass "T14 원격에 태그 없이 fr/dg-tag 만 올라감" || fail "T14 RC=$RC 태그=$(dg_remote_oid "$DG_C" refs/tags/local-draft): $OUT"

# T11b — 원격 브랜치 이름이 slug 형식이 아니면 이어 가기 명령을 내지 않고, 셸 메타문자는 인용한다(git fixture 없음)
dg_line() { printf 'claimed\t다른 clone 이 착수했습니다: 원격 fr/%s (끝 abcdef0, 마지막 커밋 o 2026-01-01 00:00, FR f)' "$1"; }
dg_r="$( ( source "$SCRIPT_DIR/_dup_guard.sh"; DUP_SCAN_ROOT="$DG_ROOT"; DUP_FOUND_OIDS="feature/review 0123abc
"; dup_stop_report dg-q "$(dg_line feature/review)" ) 2>&1 )"
[[ "$dg_r" != *"--short-title feature/review"* && "$dg_r" == *"  원격 브랜치 이름 fr/feature/review 는 이 도구가 만든 작업 이름이 아니라 이어 가기 명령을 내지 않습니다."* ]] \
  && pass "T11b slug 형식이 아닌 이름은 이어 가기 명령 없음" || fail "T11b (가): $dg_r"
dg_bad='a$(id)'
dg_q="$(printf '%q' "refs/heads/fr/${dg_bad}:0123abc")"
dg_r="$( ( source "$SCRIPT_DIR/_dup_guard.sh"; DUP_SCAN_ROOT="$DG_ROOT"; DUP_FOUND_OIDS="${dg_bad} 0123abc
"; dup_stop_report dg-q "$(dg_line "$dg_bad")" ) 2>&1 )"
[[ "$dg_r" == *"git push --no-follow-tags --force-with-lease=${dg_q} origin "* && "$dg_r" != *"--force-with-lease=refs/heads/fr/${dg_bad}:"* ]] \
  && pass "T11b 셸 메타문자가 든 이름은 lease 명령에서 인용됨" || fail "T11b (나): $dg_r"

# (다) 두 발견 중 한 작성자명에 다른 발견의 머리 문구가 들어 있어도 각 명령은 자기 이름·OID 를 쓴다
dg_r="$( ( source "$SCRIPT_DIR/_dup_guard.sh"; DUP_SCAN_ROOT="$DG_ROOT"; DUP_FOUND_OIDS="dg-a 1111aaa
dg-b 2222bbb
"; dup_stop_report dg-q "$(printf 'claimed\t%sdg-a (끝 1111aaa, 마지막 커밋 원격 fr/dg-b (담당) 2026-01-01 00:00, FR f)\nclaimed\t%sdg-b (끝 2222bbb, 마지막 커밋 o 2026-01-01 00:00, FR f)' "$_DUP_CLAIM_HEAD" "$_DUP_CLAIM_HEAD")" ) 2>&1 )"
[[ "$dg_r" == *"--force-with-lease=refs/heads/fr/dg-a:1111aaa origin :refs/heads/fr/dg-a"* \
   && "$dg_r" == *"--force-with-lease=refs/heads/fr/dg-b:2222bbb origin :refs/heads/fr/dg-b"* \
   && "$dg_r" != *"fr/dg-b:1111aaa"* && "$dg_r" != *"fr/dg-a:2222bbb"* ]] \
  && pass "T11b 작성자명에 머리 문구가 있어도 발견별 이름·OID 가 맞음" || fail "T11b (다): $dg_r"

# (라) 숫자형 slug 01·1 — 발견마다 자기 ref 의 OID 를 쓴다(awk 숫자 비교로 엇갈리지 않음)
dg_r="$( ( source "$SCRIPT_DIR/_dup_guard.sh"; DUP_SCAN_ROOT="$DG_ROOT"; DUP_FOUND_OIDS="01 aaaa111
1 bbbb222
"; dup_stop_report dg-q "$(printf 'claimed\t%s01 (끝 aaaa111, 마지막 커밋 o 2026-01-01 00:00, FR f)\nclaimed\t%s1 (끝 bbbb222, 마지막 커밋 o 2026-01-01 00:00, FR f)' "$_DUP_CLAIM_HEAD" "$_DUP_CLAIM_HEAD")" ) 2>&1 )"
[[ "$dg_r" == *"--force-with-lease=refs/heads/fr/01:aaaa111 origin :refs/heads/fr/01"* \
   && "$dg_r" == *"--force-with-lease=refs/heads/fr/1:bbbb222 origin :refs/heads/fr/1"* \
   && "$dg_r" != *"fr/1:aaaa111"* && "$dg_r" != *"fr/01:bbbb222"* ]] \
  && pass "T11b 숫자형 slug 01·1 의 OID 가 엇갈리지 않음" || fail "T11b (라): $dg_r"

# T11c — /fr do 줄기 안내는 감시 목록(active.tsv)을 고치는 명령(close.sh 포함)을 내지 않고 rollback 만 안내한다
dg_r="$( ( source "$SCRIPT_DIR/_dup_guard.sh"; DUP_SCAN_ROOT="$DG_ROOT"; dup_stop_report dg-q "$(printf 'local\t이 clone 에서 같은 FR 이 진행 중입니다: f (단계: /fr do 줄기 dg-s)')" ) 2>&1 )"
[[ "$dg_r" != *"awk"* && "$dg_r" != *"active.tsv.tmp"* && "$dg_r" != *" mv "* \
   && "$dg_r" != *"close.sh"* && "$dg_r" == *"promote_rollback.sh --task dg-s"* ]] \
  && pass "T11c 줄기 안내: 감시 목록 편집 명령 없이 rollback 만" || fail "T11c: $dg_r"

# T11d — dup_local_inprogress: /fr do 줄기 줄은 로컬 fr/<x> 가 있을 때만 진행 중으로 센다
dg_new
mkdir -p "$DG_D/a/rd-workflow-workspace/.lifecycle/fr-do"
printf 'dg-s\t\t2026-11-01-dg-fr\n' > "$DG_D/a/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"
dg_rc=0; dg_o="$( ( source "$SCRIPT_DIR/_dup_guard.sh"; dup_local_inprogress "$DG_D/a" 2026-11-01-dg-fr ) 2>&1 )" || dg_rc=$?
[[ "$dg_rc" -eq 0 && -z "$dg_o" ]] \
  && pass "T11d (가) 로컬 fr/dg-s 가 없으면 낡은 줄을 건너뜀" || fail "T11d (가): rc=$dg_rc $dg_o"
git -C "$DG_D/a" branch fr/dg-s
dg_rc=0; dg_o="$( ( source "$SCRIPT_DIR/_dup_guard.sh"; dup_local_inprogress "$DG_D/a" 2026-11-01-dg-fr ) 2>&1 )" || dg_rc=$?
[[ "$dg_rc" -eq 1 && "$dg_o" == *"단계: /fr do 줄기 dg-s"* ]] \
  && pass "T11d (나) 로컬 fr/dg-s 가 있으면 진행 중" || fail "T11d (나): rc=$dg_rc $dg_o"
_blk_leave
) >"$_BLK_DIR/dup2b.out" 2>"$_BLK_DIR/dup2b.err" &
_blk_started dup2b
fi

# 블록 dup3 — rebase 인식(T15·T15b). fixture 번호는 f201 부터.
if _blk_want dup3; then
(
_blk_enter dup3
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
DG_N=200
# T15 — rebase 된 자기 착수 표시는 자기 것이다(promote-rebase-duplicate-publish-block spec D1·D2)
# dg_git240 — git 2.40 이상(merge-tree --merge-base)이면 0. 미만이면 rebase 인식을 하지 않는 것이 설계다(spec 결정).
dg_git240() {
  local v ma mi
  v="$(git --version 2>/dev/null | awk '{print $3}')"; ma="${v%%.*}"; mi="${v#*.}"; mi="${mi%%.*}"
  [[ "$ma" =~ ^[0-9]+$ && "$mi" =~ ^[0-9]+$ ]] && (( ma > 2 || (ma == 2 && mi >= 40) ))
}
dg_new
dg_promote "$DG_D/a" --short-title dg-rb --size small --source-fr "$DG_FR"
dg_wt="$DG_D/a/.worktrees/dg-rb"
dg_s="$(dg_remote_oid "$DG_D" refs/heads/fr/dg-rb)"
printf 'w\n' > "$dg_wt/dg-work.txt"; git -C "$dg_wt" add -A && git -C "$dg_wt" commit -q -m "feat: 구현"
git -C "$DG_D/b" pull -q --no-tags origin main
printf 'm\n' > "$DG_D/b/dg-main.txt"; git -C "$DG_D/b" add -A && git -C "$DG_D/b" commit -q -m "다른 작업 발행" && git -C "$DG_D/b" push -q origin main
git -C "$DG_D/a" pull -q --no-tags origin main
git -C "$dg_wt" rebase -q main
dg_sp="$(git -C "$dg_wt" rev-parse HEAD~1)"
[[ -n "$dg_s" && "$dg_sp" != "$dg_s" && "$(git -C "$dg_wt" log -1 --format=%s "$dg_sp")" == "$(git -C "$dg_wt" log -1 --format=%s "$dg_s")" ]] \
  && pass "T15 전제: 원격 착수 표시는 rebase 전 착수 커밋" || fail "T15 전제: s=$dg_s sp=$dg_sp"
dg_r="$( ( source "$SCRIPT_DIR/_dup_guard.sh"; dup_start_commit "$DG_D/a" dg-rb ) 2>/dev/null )"
[[ "$dg_r" == "$dg_sp" ]] && pass "T15 dup_start_commit 이 rebase 된 착수 커밋을 낸다" || fail "T15 dup_start_commit=$dg_r 기대 $dg_sp"
if dg_git240; then
  for dg_ph in publish start; do
    if [[ "$dg_ph" == publish ]]; then dg_root="$dg_wt"; else dg_root="$DG_D/a"; fi
    dg_r="$( ( source "$SCRIPT_DIR/_dup_guard.sh"; rc=0
      dup_scan "$dg_root" dg-rb 2026-11-01-dg-fr "$dg_ph" >/dev/null 2>&1 || rc=$?
      printf '%s %s %s' "$rc" "$DUP_REMOTE_SLUG_OWN" "$DUP_REMOTE_SLUG_REBASED" ) )"
    [[ "$dg_r" == "0 1 $dg_sp" ]] && pass "T15 $dg_ph: rebase 된 자기 착수 표시는 자기 것, 짝은 rebase 된 착수 커밋" \
      || fail "T15 $dg_ph: rc·own·rebased=$dg_r (기대 0 1 $dg_sp)"
  done
else
  printf 'env-skip: test_lifecycle T15 rebase 인식 — git 2.40 미만(merge-tree --merge-base 없음)\n' >&2
fi

# T15b — 원격 fr 에 로컬 커밋의 rebase 전 모습이 아닌 커밋이 있으면 rebase 뒤에도 다른 이력이다(spec D1)
#   메타데이터가 같아도 내용(더한 파일·공백·줄 위치)이 다르면 교체하지 않는다 — 교체하면 그 수정이 원격에서 사라진다.
dg_new
dg_promote "$DG_D/a" --short-title dg-rc --size small --source-fr "$DG_FR"
dg_wt="$DG_D/a/.worktrees/dg-rc"
dg_s="$(dg_remote_oid "$DG_D" refs/heads/fr/dg-rc)"
git -C "$DG_D/b" fetch -q origin fr/dg-rc && git -C "$DG_D/b" checkout -q -b fr/dg-rc FETCH_HEAD
printf 'x\n' > "$DG_D/b/dg-cont.txt"; git -C "$DG_D/b" add -A && git -C "$DG_D/b" commit -q -m "feat: 이어 감" && git -C "$DG_D/b" push -q origin fr/dg-rc
git -C "$DG_D/b" checkout -q main && git -C "$DG_D/b" pull -q --no-tags origin main
printf 'm\n' > "$DG_D/b/dg-main.txt"; git -C "$DG_D/b" add -A && git -C "$DG_D/b" commit -q -m "다른 작업 발행" && git -C "$DG_D/b" push -q origin main
git -C "$DG_D/a" pull -q --no-tags origin main
git -C "$dg_wt" rebase -q main
dg_scan_rc() {
  ( source "$SCRIPT_DIR/_dup_guard.sh"; rc=0
    o="$(dup_scan "$dg_wt" dg-rc 2026-11-01-dg-fr publish 2>/dev/null)" || rc=$?
    printf '%s %s' "$rc" "${o%%$'\t'*}" )
}
dg_r="$(dg_scan_rc)"; [[ "$dg_r" == "1 claimed" ]] && pass "T15b 다른 clone 이 이어 올린 커밋 → claimed" || fail "T15b 이어 감: $dg_r"
# dg_replace <설명> <셸 식> — b 에서 착수 커밋 S 와 부모·작성자·작성 시각·메시지가 같고 내용만 다른 커밋으로 원격 fr 을 바꾼다
#   (--amend --no-edit 과 같은 모양). 내용이 S 와 같으면 전제 붕괴로 FAIL.
dg_replace() {
  git -C "$DG_D/b" checkout -q --detach "${dg_s}^"
  git -C "$DG_D/b" checkout -q "$dg_s" -- .
  ( cd "$DG_D/b" && eval "$2" )
  git -C "$DG_D/b" add -A && git -C "$DG_D/b" commit -q -C "$dg_s"
  if git -C "$DG_D/b" diff --quiet "$dg_s" HEAD; then fail "T15b 전제($1): 내용이 착수 커밋과 같다"; fi
  git -C "$DG_D/b" push -q -f origin HEAD:refs/heads/fr/dg-rc
  dg_r="$(dg_scan_rc)"; [[ "$dg_r" == "1 claimed" ]] && pass "T15b $1 → claimed" || fail "T15b $1: $dg_r"
}
dg_ts_rel="rd-workflow-workspace/.lifecycle/task-state"
dg_replace "파일을 더한 amend" "printf 'o\\n' > dg-other.txt"
dg_replace "더한 줄의 공백만 고친 amend" "awk '{ if (\$0 == \"short-title=dg-rc\") print \$0 \" \"; else print }' $dg_ts_rel > ts.n && mv ts.n $dg_ts_rel"
dg_replace "더한 줄의 위치만 옮긴 커밋" "awk '\$0 == \"short-title=dg-rc\" { h = \$0; next } { print } END { print h }' $dg_ts_rel > ts.n && mv ts.n $dg_ts_rel"

_blk_leave
) >"$_BLK_DIR/dup3.out" 2>"$_BLK_DIR/dup3.err" &
_blk_started dup3
fi

# 블록 dup3b — rollback 의 원격 착수 표시 정리(T8). fixture 번호는 f251 부터.
if _blk_want dup3b; then
(
_blk_enter dup3b
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
DG_N=250
# T8 — rollback: 원격 착수 표시 삭제(자기 커밋일 때만)와 좁힌 「이미 archive 됨」 검사
dg_new
DG_R="$DG_D"
cp_tree "$DG_R/a" "$DG_R/loc8"; git -C "$DG_R/loc8" remote remove origin
# 두 clone 모두 main 에 커밋 C 를 두고 예전 발행 태그를 건다(rb4·rb6). 태그 대상 C 는 이 작업 끝의 조상이지 후손이 아니다.
printf 'c\n' > "$DG_R/a/dg-old.txt"
git -C "$DG_R/a" add -A && git -C "$DG_R/a" commit -q -m "feat: 예전 발행"
git -C "$DG_R/a" tag fr/2026-01-01-0000/dg-rb4 HEAD -m x
git -C "$DG_R/a" push -q origin main
printf 'c\n' > "$DG_R/loc8/dg-old.txt"
git -C "$DG_R/loc8" add -A && git -C "$DG_R/loc8" commit -q -m "feat: 예전 발행"
git -C "$DG_R/loc8" tag fr/2026-01-01-0000/dg-rb6 HEAD -m x
dg_rb() { local c="$1"; shift; RC=0; OUT="$( cd "$c" && bash rd-workflow/scripts/lifecycle/promote_rollback.sh "$@" 2>&1 )" || RC=$?; }

# T8a — 자기 착수 표시는 지운다
dg_promote "$DG_R/a" --short-title dg-rb1 --size small --source-fr -
[[ -n "$(dg_remote_oid "$DG_R" refs/heads/fr/dg-rb1)" ]] && pass "T8a 전제: 착수 표시가 올라갔다" || fail "T8a 전제 RC=$RC: $OUT"
dg_rb "$DG_R/a" --task dg-rb1 --force
[[ "$RC" -eq 0 && -z "$(dg_remote_oid "$DG_R" refs/heads/fr/dg-rb1)" && "$OUT" == *"원격 착수 표시 fr/dg-rb1 를 지웠습니다"* ]] \
  && pass "T8a rollback 이 원격 fr/dg-rb1 을 지움" || fail "T8a RC=$RC 원격=$(dg_remote_oid "$DG_R" refs/heads/fr/dg-rb1): $OUT"

# T8b — 원격 끝이 다른 이력이면 남긴다
dg_promote "$DG_R/a" --short-title dg-rb2 --size small --source-fr -
printf 'o\n' > "$DG_R/b/dg-other.txt"
git -C "$DG_R/b" pull -q --no-tags origin main
git -C "$DG_R/b" add -A && git -C "$DG_R/b" commit -q -m "feat: 다른 이력"
dg_ob="$(git -C "$DG_R/b" rev-parse HEAD)"
git -C "$DG_R/b" push -q --force origin "${dg_ob}:refs/heads/fr/dg-rb2"
git -C "$DG_R/a" fetch -q origin fr/dg-rb2   # 다른 이력의 객체가 로컬에 있어야 조상 판정이 유일한 방어선이 된다
dg_rb "$DG_R/a" --task dg-rb2 --force
[[ "$RC" -eq 0 && "$(dg_remote_oid "$DG_R" refs/heads/fr/dg-rb2)" == "$dg_ob" && "$OUT" == *"로컬 브랜치에 없는 커밋이 있어 지우지 않았습니다"* \
   && "$OUT" == *"git push --no-follow-tags --force-with-lease=refs/heads/fr/dg-rb2:${dg_ob} origin :refs/heads/fr/dg-rb2"* ]] \
  && pass "T8b 다른 이력의 원격 fr/dg-rb2 는 남고 안내 줄" || fail "T8b RC=$RC 원격=$(dg_remote_oid "$DG_R" refs/heads/fr/dg-rb2): $OUT"

# T8c — --dry-run 은 원격을 건드리지 않고 예정 줄만
dg_promote "$DG_R/a" --short-title dg-rb3 --size small --source-fr -
dg_r3="$(dg_remote_oid "$DG_R" refs/heads/fr/dg-rb3)"
dg_rb "$DG_R/a" --task dg-rb3 --dry-run
[[ "$RC" -eq 0 && "$OUT" == *"would delete remote claim fr/dg-rb3"* && -n "$dg_r3" && "$(dg_remote_oid "$DG_R" refs/heads/fr/dg-rb3)" == "$dg_r3" ]] \
  && pass "T8c dry-run: 예정 줄만, 원격 그대로" || fail "T8c RC=$RC: $OUT"
dg_rb "$DG_R/a" --task dg-rb3 --force

# T8d — 같은 slug 의 예전 태그는 폐기를 막지 않고, 이 작업을 담은 태그는 막는다
dg_promote "$DG_R/a" --short-title dg-rb4 --size small --source-fr -
dg_rb "$DG_R/a" --task dg-rb4 --force
[[ "$RC" -eq 0 && -z "$(dg_remote_oid "$DG_R" refs/heads/fr/dg-rb4)" && "$OUT" != *"이미 archive"* ]] \
  && pass "T8d 예전 태그가 있어도 폐기, 원격 표시도 지움" || fail "T8d RC=$RC: $OUT"
dg_promote "$DG_R/a" --short-title dg-rb5 --size small --source-fr -
git -C "$DG_R/a" tag fr/2026-01-03-0000/dg-rb5 refs/heads/fr/dg-rb5 -m x
dg_rb "$DG_R/a" --task dg-rb5 --force
[[ "$RC" -eq 1 && "$OUT" == *"이미 archive 되었습니다"* ]] && git -C "$DG_R/a" rev-parse --verify -q refs/heads/fr/dg-rb5 >/dev/null \
  && pass "T8d 이 작업을 담은 태그는 「이미 archive 되었습니다」, 브랜치 그대로" || fail "T8d RC=$RC: $OUT"

# T8e — 로컬 전용 저장소에서도 같은 두 갈래, 원격 줄은 없음
dg_promote "$DG_R/loc8" --short-title dg-rb6 --size small --source-fr -
dg_rb "$DG_R/loc8" --task dg-rb6 --force
if git -C "$DG_R/loc8" rev-parse --verify -q refs/heads/fr/dg-rb6 >/dev/null 2>&1; then dg_gone=0; else dg_gone=1; fi
[[ "$RC" -eq 0 && "$dg_gone" -eq 1 && "$OUT" != *"원격"* ]] \
  && pass "T8e 로컬 전용: 예전 태그가 있어도 폐기, 원격 줄 없음" || fail "T8e RC=$RC gone=$dg_gone: $OUT"
dg_promote "$DG_R/loc8" --short-title dg-rb7 --size small --source-fr -
git -C "$DG_R/loc8" tag fr/2026-01-03-0000/dg-rb7 refs/heads/fr/dg-rb7 -m x
dg_rb "$DG_R/loc8" --task dg-rb7 --force
[[ "$RC" -eq 1 && "$OUT" == *"이미 archive 되었습니다"* && "$OUT" != *"원격"* ]] \
  && pass "T8e 로컬 전용: 이 작업을 담은 태그는 막음" || fail "T8e RC=$RC: $OUT"
_blk_leave
) >"$_BLK_DIR/dup3b.out" 2>"$_BLK_DIR/dup3b.err" &
_blk_started dup3b
fi

C_SPEC="rd-workflow-workspace/specs/changes"
C_PLAN="rd-workflow-workspace/plans"
cpromote() { bash "$CREPO/rd-workflow/scripts/lifecycle/promote.sh" "$@"; }
c_mkreq() { printf '# Change Request\n\n## Source FR\n-\n\n## Goal\n%s\n' "$1" > "$CREPO/REQUEST.md"; }
# c_repo_new — 문서 이관용 저장소(seed 틀 + specs/changes·plans·다른 FR 항목)를 새로 만들어 CREPO 에 둔다.
c_repo_new() {
  CREPO="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (문서 이관)" >&2; exit 1; }
  [[ -n "$CREPO" && -d "$CREPO" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (문서 이관)" >&2; exit 1; }
  CREPO="$(cd "$CREPO" && pwd -P)"
  _ast_cleanup+=("$CREPO")
  seed_repo "$CREPO"
  mkdir -p "$CREPO/rd-workflow-workspace/specs/changes" "$CREPO/rd-workflow-workspace/plans"
  : > "$CREPO/rd-workflow-workspace/specs/changes/.gitkeep"
  : > "$CREPO/rd-workflow-workspace/plans/.gitkeep"
  printf 'fr\n' > "$CREPO/rd-workflow-workspace/backlog/items/2026-01-01-other-fr.md"
  git -C "$CREPO" add -A && git -C "$CREPO" commit -q --amend -m seed
}

# 블록 docs1 — 문서 이관 T1·T2 와 T9·T10 (T9 는 T2 의 --no-worktree 작업 ct2 를 정리한 뒤 이어진다).
if _blk_want docs1; then
(
_blk_enter docs1
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
echo "== promote.sh 문서 이관 =="
c_repo_new

# ---- T1 ----
c_mkreq t1
printf 'spec-t1\n' > "$CREPO/$C_SPEC/2026-10-29-1530-ct1-change-spec.md"
printf 'plan-t1\n' > "$CREPO/$C_PLAN/2026-10-29-1600-ct1-plan.md"
printf 'bar\n' > "$CREPO/$C_PLAN/2026-10-29-1600-ct1-bar-plan.md"
printf 'other\n' > "$CREPO/$C_PLAN/2026-10-29-1600-other-plan.md"
printf 'u\n' > "$CREPO/unrelated.txt"; git -C "$CREPO" add unrelated.txt
c_out="$(cpromote --short-title ct1 --size large --source-fr - 2>&1)" || true
CT="$CREPO/.worktrees/ct1"
[[ "$c_out" == *"문서 이관 — 3건 → fr/ct1"* ]] && pass "T1 요약 줄(3건)" || fail "T1 요약 줄: $c_out"
[[ "$(printf '%s\n' "$c_out" | grep -c '원본 정리: 완료')" -eq 3 ]] && pass "T1 원본 정리 완료 3줄" || fail "T1 원본 정리 3줄"
if git -C "$CT" show HEAD:REQUEST.md 2>/dev/null | grep -q '^t1$' \
   && [[ "$(git -C "$CT" show "HEAD:$C_SPEC/2026-10-29-1530-ct1-change-spec.md")" == "spec-t1" ]] \
   && [[ "$(git -C "$CT" show "HEAD:$C_PLAN/2026-10-29-1600-ct1-plan.md")" == "plan-t1" ]]; then
  pass "T1 T HEAD 에 REQUEST·spec·plan"
else fail "T1 T HEAD 내용"; fi
if cmp -s "$CREPO/REQUEST.md" <(git -C "$CREPO" show main:REQUEST.md) \
   && [[ ! -e "$CREPO/$C_SPEC/2026-10-29-1530-ct1-change-spec.md" && ! -e "$CREPO/$C_PLAN/2026-10-29-1600-ct1-plan.md" ]]; then
  pass "T1 P 의 REQUEST 는 템플릿, 이관 파일은 정리됨"
else fail "T1 P 정리"; fi
if [[ -f "$CREPO/$C_PLAN/2026-10-29-1600-ct1-bar-plan.md" && -f "$CREPO/$C_PLAN/2026-10-29-1600-other-plan.md" \
      && ! -e "$CT/$C_PLAN/2026-10-29-1600-ct1-bar-plan.md" && ! -e "$CT/$C_PLAN/2026-10-29-1600-other-plan.md" ]]; then
  pass "T1 -bar·slug 없는 plan 은 P 에 남고 T 에 없음"
else fail "T1 귀속 배제"; fi
[[ "$(git -C "$CREPO" diff --cached --name-only)" == "unrelated.txt" ]] && pass "T1 무관 staged 보존" || fail "T1 staged 보존"
c_n="$(git -C "$CT" rev-list --count main..HEAD)"
c_msgs="$(git -C "$CT" log --format=%s main..HEAD | grep -c '기획 문서 이관' || true)"
[[ "$c_msgs" -eq 1 ]] && pass "T1 이관 커밋 정확히 1개 (main 대비 ${c_n}개)" || fail "T1 이관 커밋 수 $c_msgs"
# 후보 없는 새 slug — 이관 커밋 없음, 기본 브랜치 대비 커밋 수는 ct1 보다 1 적음
c_out="$(cpromote --short-title ct1b --size large --source-fr - 2>&1)" || true
[[ "$c_out" == *"문서 이관 — 대상 없음"* ]] && pass "T1 후보 없음 요약" || fail "T1 후보 없음 요약: $c_out"
[[ "$(git -C "$CREPO/.worktrees/ct1b" rev-list --count main..HEAD)" -eq $((c_n - 1)) ]] \
  && pass "T1 후보 없는 호출은 이관 커밋 없음" || fail "T1 후보 없음 커밋 수"
# 양방향 배제 — slug ct1-bar 착수에서 ct1 plan 이 이관되지 않음
git -C "$CREPO" reset -q unrelated.txt; rm -f "${CREPO:?}/unrelated.txt"
printf 'plan-t1-again\n' > "$CREPO/$C_PLAN/2026-10-29-1600-ct1-plan.md"
c_out="$(cpromote --short-title ct1-bar --size large --source-fr - 2>&1)" || true
[[ "$c_out" == *"문서 이관 — 1건 → fr/ct1-bar"* ]] \
  && [[ -f "$CREPO/$C_PLAN/2026-10-29-1600-ct1-plan.md" && ! -e "$CREPO/.worktrees/ct1-bar/$C_PLAN/2026-10-29-1600-ct1-plan.md" ]] \
  && pass "T1 slug ct1-bar 가 ct1 plan 을 이관하지 않음(양방향)" || fail "T1 양방향 배제: $c_out"
rm -f "${CREPO:?}/$C_PLAN/2026-10-29-1600-ct1-plan.md" "${CREPO:?}/$C_PLAN/2026-10-29-1600-ct1-bar-plan.md" "${CREPO:?}/$C_PLAN/2026-10-29-1600-other-plan.md"

# ---- T2 (--no-worktree) ----
c_mkreq t2
printf 'spec-t2\n' > "$CREPO/$C_SPEC/2026-10-29-1530-ct2-change-spec.md"
c_out="$(cpromote --short-title ct2 --size large --source-fr - --no-worktree 2>&1)" || true
[[ "$c_out" == *"문서 이관 — 2건 → fr/ct2"* ]] && pass "T2 inplace 요약" || fail "T2 요약: $c_out"
[[ "$c_out" != *"원본 정리"* ]] && pass "T2 원본 정리 줄 없음" || fail "T2 원본 정리 줄"
if [[ "$(git -C "$CREPO" show "HEAD:$C_SPEC/2026-10-29-1530-ct2-change-spec.md" 2>/dev/null)" == "spec-t2" ]] \
   && [[ -f "$CREPO/$C_SPEC/2026-10-29-1530-ct2-change-spec.md" ]] && grep -q '^t2$' "$CREPO/REQUEST.md"; then
  pass "T2 커밋되고 working tree 에 남음"
else fail "T2 커밋·working tree"; fi
git -C "$CREPO" switch -q main

# ---- T9 (--no-worktree 이관 커밋이 실제 훅에 거부된 뒤 같은 명령 재실행으로 복구) ----
git -C "$CREPO" reset -q --hard main
# --no-worktree 는 동시에 하나만 허용하므로 T2 의 ct2 를 먼저 정리한다.
bash "$CREPO/rd-workflow/scripts/lifecycle/promote_rollback.sh" --task ct2 >/dev/null 2>&1 || true
c_mkreq t9
F9="$C_SPEC/2026-10-29-1530-ct9-change-spec.md"; printf 'spec-t9\n' > "$CREPO/$F9"
printf '#!/bin/sh\nif git diff --cached --name-only | grep -q "ct9-change-spec"; then echo blocked >&2; exit 1; fi\n' > "$CREPO/.git/hooks/pre-commit"
chmod +x "$CREPO/.git/hooks/pre-commit"
if c_out="$(cpromote --short-title ct9 --size large --source-fr - --no-worktree 2>&1)"; then c_rc=0; else c_rc=$?; fi
if [[ "$c_rc" -eq 4 && "$c_out" == *"착수 성공 · 문서 이관 실패"* && -f "$CREPO/$F9" && -z "$(git -C "$CREPO" diff --cached --name-only)" ]]; then
  pass "T9 훅 거부: exit 4 + 실패 문구 + 원본 유지 + index 비움"
else fail "T9 1차 rc=$c_rc: $c_out"; fi
rm -f "$CREPO/.git/hooks/pre-commit"
if c_out="$(cpromote --short-title ct9 --size large --source-fr - --no-worktree 2>&1)"; then c_rc=0; else c_rc=$?; fi
if [[ "$c_rc" -eq 0 && "$(git -C "$CREPO" show "HEAD:$F9" 2>/dev/null)" == "spec-t9" ]] && git -C "$CREPO" show HEAD:REQUEST.md 2>/dev/null | grep -q '^t9$'; then
  pass "T9 원인 제거 뒤 같은 명령 재실행으로 이관 완료(--no-worktree)"
else fail "T9 재실행 rc=$c_rc: $c_out"; fi
git -C "$CREPO" switch -q main

# ---- T10 (다른 worktree 의 작업을 기본 체크아웃에서 --no-worktree 로 재호출 — 기본 브랜치에 커밋하지 않는다) ----
git -C "$CREPO" reset -q --hard main
( cd "$CREPO" && bash rd-workflow/scripts/rd task resolve-launch ct9 --assume-ended >/dev/null 2>&1 || true )
bash "$CREPO/rd-workflow/scripts/lifecycle/promote_rollback.sh" --task ct9 >/dev/null 2>&1 || true
cpromote --short-title ct10 --size large --source-fr - >/dev/null 2>&1
P10="$C_PLAN/2026-10-29-1600-ct10-plan.md"; printf 'plan-t10\n' > "$CREPO/$P10"
main10="$(git -C "$CREPO" rev-parse main)"; fr10="$(git -C "$CREPO" rev-parse fr/ct10)"
if c_out="$(cpromote --short-title ct10 --size large --source-fr - --no-worktree 2>&1)"; then c_rc=0; else c_rc=$?; fi
if [[ "$c_rc" -eq 1 && "$c_out" == *"이미 진행 중"* && "$c_out" != *"문서 이관 —"* \
      && "$(git -C "$CREPO" rev-parse main)" == "$main10" && "$(git -C "$CREPO" rev-parse fr/ct10)" == "$fr10" \
      && "$(git -C "$CREPO" symbolic-ref --short HEAD)" == "main" && -f "$CREPO/$P10" ]]; then
  pass "T10 다른 worktree 작업의 --no-worktree 재호출: 거부 + main·fr HEAD 불변 + 원본 유지 + 거짓 성공 표시 없음"
else fail "T10 rc=$c_rc: $c_out"; fi
rm -f "${CREPO:?}/$P10"
_blk_leave
) >"$_BLK_DIR/docs1.out" 2>"$_BLK_DIR/docs1.err" &
_blk_started docs1
fi

# 블록 docs3 — 문서 이관 T12·T13 (spec/plan review 세션 폴더 이관). 새 저장소.
if _blk_want docs3; then
(
_blk_enter docs3
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
c_repo_new
# ---- T11 은 제거했습니다 — 미초기화 fr worktree 가 따로 살아 있을 때 기본 체크아웃의 --no-worktree 는
# reinit_noattach + --no-worktree 라 D2b 가 착수 전에 거부하고 main 커밋 수 불변까지 같은 조합으로
# 확인합니다. 같은 사실을 다른 fixture 로 다시 보는 중복이라 두지 않습니다. ----
git -C "$CREPO" switch -q main 2>/dev/null || true
git -C "$CREPO" reset -q --hard main

# ---- T12 (spec/plan review 세션 — 폴더 단위 이관·정리·보류·재실행) ----
C_RP="rd-workflow-workspace/handoffs/review_pipeline"
c_mkrsess() {  # <폴더 이름> <short-title> <fr-branch>
  mkdir -p "$CREPO/$C_RP/$1/turns"
  printf '# Review Session\n\n## Topic\nspec-plan-review\n\n## Branch Context\n- fr-branch: %s\n- worktree-path: %s\n- short-title: %s\n- lifecycle-stage: spec-review\n' \
    "$3" "$CREPO" "$2" > "$CREPO/$C_RP/$1/SESSION.md"
  printf 'cp\n' > "$CREPO/$C_RP/$1/CHECKPOINT.md"
}
printf 'rd-workflow-workspace/handoffs/review_pipeline/*/.codex_output.log\n' >> "$CREPO/.gitignore"
git -C "$CREPO" commit -q -m "ignore review log" -- .gitignore
c_mkrsess 20261122_100000_1000-ct12-spec-plan-review ct12 null
printf 'log\n' > "$CREPO/$C_RP/20261122_100000_1000-ct12-spec-plan-review/.codex_output.log"
printf 'ua\n' > "$CREPO/$C_RP/20261122_100000_1000-ct12-spec-plan-review/USER_ACTION.md"
c_mkrsess 20261122_100001_1000-ct12-bar-spec-plan-review ct12-bar null
c_out="$(cpromote --short-title ct12 --size large --source-fr - 2>&1)" || true
CT="$CREPO/.worktrees/ct12"
if [[ "$c_out" == *"문서 이관 — 3건 → fr/ct12"* ]] \
   && git -C "$CT" show "HEAD:$C_RP/20261122_100000_1000-ct12-spec-plan-review/SESSION.md" 2>/dev/null | grep -qx -- '- short-title: ct12' \
   && git -C "$CT" cat-file -e "HEAD:$C_RP/20261122_100000_1000-ct12-spec-plan-review/CHECKPOINT.md" 2>/dev/null \
   && [[ ! -e "$CREPO/$C_RP/20261122_100000_1000-ct12-spec-plan-review" && -d "$CT/$C_RP/20261122_100000_1000-ct12-spec-plan-review/turns" ]] \
   && [[ "$(cat "$CT/$C_RP/20261122_100000_1000-ct12-spec-plan-review/.codex_output.log" 2>/dev/null)" == "log" ]] \
   && ! git -C "$CT" cat-file -e "HEAD:$C_RP/20261122_100000_1000-ct12-spec-plan-review/.codex_output.log" 2>/dev/null; then
  pass "T12 기본 체크아웃에서 만든 이 작업의 spec/plan review 세션은 이관되고 폴더째 정리됨(빈 turns/·git 제외 로그 포함, 로그는 대상으로 옮기고 커밋 안 함)"
else fail "T12 spec/plan review 세션 이관: $c_out"; fi
# 정리가 도중에 끊겨도 재실행이 세션을 다시 찾도록 SESSION.md 는 그 세션에서 맨 뒤에 지운다.
if [[ "$(printf '%s\n' "$c_out" | grep '원본 정리: 완료: .*20261122_100000_1000-ct12-spec-plan-review/' | tail -1)" == *"/SESSION.md" ]]; then
  pass "T12 리뷰 세션의 원본 정리는 SESSION.md 를 맨 뒤에 지움"
else fail "T12 SESSION.md 정리 순서: $c_out"; fi
if [[ -f "$CREPO/$C_RP/20261122_100001_1000-ct12-bar-spec-plan-review/SESSION.md" \
      && ! -e "$CT/$C_RP/20261122_100001_1000-ct12-bar-spec-plan-review" ]]; then
  pass "T12 다른 slug(접두 일치) 세션은 P 에 남고 T 에 없음"
else fail "T12 spec/plan review 세션 귀속 배제"; fi
rm -rf "${CREPO:?}/$C_RP"
# 세션의 일부 파일을 건너뛰면 세션 전체를 원본에 남기고, 원인을 풀고 재실행하면 통째로 옮긴다.
c_mkrsess 20261122_100004_1000-ct12s-spec-plan-review ct12s null
git -C "$CREPO" add -- "$C_RP/20261122_100004_1000-ct12s-spec-plan-review/CHECKPOINT.md"
c_out="$(cpromote --short-title ct12s --size large --source-fr - 2>&1)" || true
if [[ "$c_out" == *"같은 리뷰 세션의 다른 파일을 건너뜀"* && -f "$CREPO/$C_RP/20261122_100004_1000-ct12s-spec-plan-review/SESSION.md" ]] \
   && ! git -C "$CREPO/.worktrees/ct12s" cat-file -e "HEAD:$C_RP/20261122_100004_1000-ct12s-spec-plan-review/SESSION.md" 2>/dev/null; then
  pass "T12 일부 파일을 건너뛴 세션은 나누지 않고 P 에 통째로 남음"
else fail "T12 세션 단위 보존: $c_out"; fi
git -C "$CREPO" reset -q -- "$C_RP/20261122_100004_1000-ct12s-spec-plan-review/CHECKPOINT.md"
# 리뷰 턴이 실행 중(Status awaiting-reviewer)인 같은 작업의 세션은 원본에 통째로 남긴다.
c_mkrsess 20261122_100005_1000-ct12s-spec-plan-review ct12s null
printf '\n## Status\nawaiting-reviewer\n' >> "$CREPO/$C_RP/20261122_100005_1000-ct12s-spec-plan-review/SESSION.md"
c_out="$(cpromote --short-title ct12s --size large --source-fr - 2>&1)" || true
if git -C "$CREPO/.worktrees/ct12s" cat-file -e "HEAD:$C_RP/20261122_100004_1000-ct12s-spec-plan-review/SESSION.md" 2>/dev/null \
   && git -C "$CREPO/.worktrees/ct12s" cat-file -e "HEAD:$C_RP/20261122_100004_1000-ct12s-spec-plan-review/CHECKPOINT.md" 2>/dev/null \
   && [[ ! -e "$CREPO/$C_RP/20261122_100004_1000-ct12s-spec-plan-review" ]]; then
  pass "T12 원인을 풀고 재실행하면 세션 전체가 이관됨"
else fail "T12 세션 재실행 이관: $c_out"; fi
if [[ "$c_out" == *"리뷰 턴이 실행 중이거나 Reviewer 차례"* && -f "$CREPO/$C_RP/20261122_100005_1000-ct12s-spec-plan-review/SESSION.md" ]] \
   && ! git -C "$CREPO/.worktrees/ct12s" cat-file -e "HEAD:$C_RP/20261122_100005_1000-ct12s-spec-plan-review/SESSION.md" 2>/dev/null; then
  pass "T12 리뷰 턴 실행 중(awaiting-reviewer) 세션은 사유와 함께 P 에 통째로 남음"
else fail "T12 실행 중 세션 보존: $c_out"; fi
# 복사만 끝나고 중단된 상태(대상에 같은 바이트의 파일만 있고 turns/ 없음)에서 재실행하면 turns/ 까지 갖춰 이관한다.
c_mkrsess 20261122_100006_1000-ct12s-spec-plan-review ct12s null
mkdir -p "$CREPO/.worktrees/ct12s/$C_RP/20261122_100006_1000-ct12s-spec-plan-review"
cp "$CREPO/$C_RP/20261122_100006_1000-ct12s-spec-plan-review/"*.md "$CREPO/.worktrees/ct12s/$C_RP/20261122_100006_1000-ct12s-spec-plan-review/"
c_out="$(cpromote --short-title ct12s --size large --source-fr - 2>&1)" || true
if git -C "$CREPO/.worktrees/ct12s" cat-file -e "HEAD:$C_RP/20261122_100006_1000-ct12s-spec-plan-review/SESSION.md" 2>/dev/null \
   && [[ -d "$CREPO/.worktrees/ct12s/$C_RP/20261122_100006_1000-ct12s-spec-plan-review/turns" && ! -e "$CREPO/$C_RP/20261122_100006_1000-ct12s-spec-plan-review" ]]; then
  pass "T12 복사 뒤 중단 상태의 재실행은 대상 turns/ 를 만들고 원본을 정리함"
else fail "T12 복사 뒤 재실행 turns: $c_out"; fi

# ---- T13 (spec/plan review 세션 — fr 브랜치에서 다른 작업의 plan 을 검토하면 시각 뒤에 그 브랜치의 작업 slug 가 붙는다) ----
# fr/demo 에서 ct13 의 plan 을 검토한 세션은 ct13 착수 때 따라오고, 이름이 ct13 으로 끝나는 다른 작업(x-ct13)의 세션은 남는다.
c_mkrsess 20261126_181500_demo_1743-ct13-spec-plan-review ct13 fr/demo
c_mkrsess 20261126_181500_demo_1743-x-ct13-spec-plan-review x-ct13 fr/demo
c_out="$(cpromote --short-title ct13 --size large --source-fr - 2>&1)" || true
CT="$CREPO/.worktrees/ct13"
if git -C "$CT" cat-file -e "HEAD:$C_RP/20261126_181500_demo_1743-ct13-spec-plan-review/SESSION.md" 2>/dev/null \
   && [[ ! -e "$CREPO/$C_RP/20261126_181500_demo_1743-ct13-spec-plan-review" ]] \
   && [[ -f "$CREPO/$C_RP/20261126_181500_demo_1743-x-ct13-spec-plan-review/SESSION.md" ]] \
   && ! git -C "$CT" cat-file -e "HEAD:$C_RP/20261126_181500_demo_1743-x-ct13-spec-plan-review/SESSION.md" 2>/dev/null; then
  pass "T13 작업 slug 가 붙은 spec/plan 세션을 이관하고 다른 작업의 세션은 남김"
else fail "T13 작업 slug 가 붙은 spec/plan 세션 이관: $c_out"; fi
rm -rf "${CREPO:?}/$C_RP"
_blk_leave
) >"$_BLK_DIR/docs3.out" 2>"$_BLK_DIR/docs3.err" &
_blk_started docs3
fi

# 블록 docs2 — 문서 이관 T3·T4. 케이스마다 slug 가 달라 docs1 과 다른 저장소(새 CREPO)에서 돈다.
if _blk_want docs2; then
(
_blk_enter docs2
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
c_repo_new
# ---- T3 (거부: tracked 수정 / staged REQUEST / Source FR 불일치) ----
git -C "$CREPO" reset -q --hard main
printf 'tracked-old\n' > "$CREPO/$C_SPEC/2026-10-29-1530-ct3a-change-spec.md"
git -C "$CREPO" add -A && git -C "$CREPO" commit -q -m "seed ct3a spec"
printf 'tracked-new\n' > "$CREPO/$C_SPEC/2026-10-29-1530-ct3a-change-spec.md"
c_out="$(cpromote --short-title ct3a --size large --source-fr - 2>&1)" || true
if [[ "$c_out" == *"건너뜀 $C_SPEC/2026-10-29-1530-ct3a-change-spec.md: tracked 수정"* ]] \
   && [[ "$(cat "$CREPO/$C_SPEC/2026-10-29-1530-ct3a-change-spec.md")" == "tracked-new" ]] \
   && [[ "$(git -C "$CREPO/.worktrees/ct3a" show "HEAD:$C_SPEC/2026-10-29-1530-ct3a-change-spec.md")" == "tracked-old" ]]; then
  pass "T3 tracked 수정은 건너뜀 + P 유지"
else fail "T3 tracked 수정: $c_out"; fi
git -C "$CREPO" checkout -q -- .
c_mkreq t3b; git -C "$CREPO" add REQUEST.md
c_out="$(cpromote --short-title ct3b --size large --source-fr - 2>&1)" || true
if [[ "$c_out" == *"건너뜀 REQUEST.md: REQUEST.md 가 staged 상태"* ]] && grep -q '^t3b$' "$CREPO/REQUEST.md" \
   && ! git -C "$CREPO/.worktrees/ct3b" show HEAD:REQUEST.md 2>/dev/null | grep -q '^t3b$'; then
  pass "T3 staged REQUEST 건너뜀 + P 유지"
else fail "T3 staged REQUEST: $c_out"; fi
git -C "$CREPO" reset -q --hard main
printf '# Change Request\n\n## Source FR\n`rd-workflow-workspace/backlog/items/2026-01-01-other-fr.md`\n\n## Goal\nt3c\n' > "$CREPO/REQUEST.md"
c_out="$(cpromote --short-title ct3c --size large --source-fr - 2>&1)" || true
if [[ "$c_out" == *"건너뜀 REQUEST.md"*"귀속 불확실"* ]] && grep -q '^t3c$' "$CREPO/REQUEST.md" \
   && ! git -C "$CREPO/.worktrees/ct3c" show HEAD:REQUEST.md 2>/dev/null | grep -q '^t3c$'; then
  pass "T3 Source FR 불일치 REQUEST 건너뜀 + P 유지"
else fail "T3 Source FR 불일치: $c_out"; fi
git -C "$CREPO" reset -q --hard main

# ---- T4 (재실행 ①③ + skip-only) ----
cpromote --short-title ct4 --size large --source-fr - >/dev/null 2>&1
CT4="$CREPO/.worktrees/ct4"; F4="$C_SPEC/2026-10-29-1530-ct4-change-spec.md"
printf 'v1\n' > "$CREPO/$F4"
c_out="$(cpromote --short-title ct4 --size large --source-fr - 2>&1)" || true
if [[ "$(git -C "$CT4" show "HEAD:$F4" 2>/dev/null)" == "v1" && ! -e "$CREPO/$F4" && "$c_out" == *"이관 완료: $F4"* ]]; then
  pass "T4 재실행 ① 이관 + P 정리"
else fail "T4 ①: $c_out"; fi
n4="$(git -C "$CT4" rev-list --count HEAD)"
printf 'v1\n' > "$CREPO/$F4"
c_out="$(cpromote --short-title ct4 --size large --source-fr - 2>&1)" || true
if [[ "$(git -C "$CT4" rev-list --count HEAD)" -eq "$n4" && ! -e "$CREPO/$F4" ]]; then
  pass "T4 ③ 커밋 수 불변 + P 정리"
else fail "T4 ③: $c_out"; fi
printf 'v2\n' > "$CREPO/$F4"
if c_out="$(cpromote --short-title ct4 --size large --source-fr - 2>&1)"; then c_rc=0; else c_rc=$?; fi
if [[ "$c_rc" -eq 1 && "$c_out" == *"이관 보류 — $F4: 대상에 다른 내용"* && "$(cat "$CREPO/$F4")" == "v2" ]]; then
  pass "T4 skip-only duplicate: exit 1 + 이관 보류 + P 유지"
else fail "T4 skip-only rc=$c_rc: $c_out"; fi
rm -f "${CREPO:?}/$F4"
_blk_leave
) >"$_BLK_DIR/docs2.out" 2>"$_BLK_DIR/docs2.err" &
_blk_started docs2
fi

# 블록 docs2b — 문서 이관 T5~T8. 새 저장소.
if _blk_want docs2b; then
(
_blk_enter docs2b
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
c_repo_new
# ---- T5 (분류 ②) ----
cpromote --short-title ct5 --size large --source-fr - >/dev/null 2>&1
CT5="$CREPO/.worktrees/ct5"; F5="$C_SPEC/2026-10-29-1530-ct5-change-spec.md"
c_mkreq t5
printf 'spec-t5\n' > "$CREPO/$F5"
printf 'spec-t5\n' > "$CT5/$F5"
cp "$CREPO/REQUEST.md" "$CT5/REQUEST.md"
# 대상(T)의 무관한 staged 변경은 이관 커밋에 딸려 들어가지 않고 staged 로 남아야 한다(경로 한정 커밋).
printf 'y\n' > "$CT5/t5-unrelated.txt"; git -C "$CT5" add t5-unrelated.txt
c_out="$(cpromote --short-title ct5 --size large --source-fr - 2>&1)" || true
if [[ "$(git -C "$CT5" show "HEAD:$F5" 2>/dev/null)" == "spec-t5" ]] && git -C "$CT5" show HEAD:REQUEST.md 2>/dev/null | grep -q '^t5$' \
   && [[ ! -e "$CREPO/$F5" ]] && cmp -s "$CREPO/REQUEST.md" <(git -C "$CREPO" show main:REQUEST.md); then
  pass "T5 W==S 커밋만(②) — T HEAD 에 존재 + P 정리"
else fail "T5: $c_out"; fi
if ! git -C "$CT5" cat-file -e "HEAD:t5-unrelated.txt" 2>/dev/null \
   && [[ "$(git -C "$CT5" diff --cached --name-only)" == "t5-unrelated.txt" ]]; then
  pass "T5 대상의 무관한 staged 는 이관 커밋에 포함되지 않고 staged 유지"
else fail "T5 대상 staged 보존: $(git -C "$CT5" diff --cached --name-only | tr '\n' ' ')"; fi
git -C "$CREPO" reset -q --hard main

# ---- T6 (이관 실패 → exit 4) ----
cpromote --short-title ct6 --size large --source-fr - >/dev/null 2>&1
CT6="$CREPO/.worktrees/ct6"; R6="rd-workflow-workspace/raw-captures/2026-10-29-spec-ct6.md"
printf 'x\n' > "$CT6/t-unrelated.txt"; git -C "$CT6" add t-unrelated.txt
blob6="$(git -C "$CT6" rev-parse :t-unrelated.txt)"
rm -rf "${CT6:?}/rd-workflow-workspace/raw-captures"; printf 'file\n' > "$CT6/rd-workflow-workspace/raw-captures"
mkdir -p "$CREPO/rd-workflow-workspace/raw-captures"; printf 'cap\n' > "$CREPO/$R6"
if c_out="$(cpromote --short-title ct6 --size large --source-fr - 2>&1)"; then c_rc=0; else c_rc=$?; fi
if [[ "$c_rc" -eq 4 && "$c_out" == *"착수 성공 · 문서 이관 실패"* && -f "$CREPO/$R6" && "$c_out" != *"세션 기동 결과"* \
      && "$(git -C "$CT6" rev-parse :t-unrelated.txt)" == "$blob6" ]]; then
  pass "T6 exit 4 + 실패 문구 + 원본 유지 + 기동 안 함 + 무관 staged 불변"
else fail "T6 rc=$c_rc: $c_out"; fi
rm -f "${CT6:?}/rd-workflow-workspace/raw-captures"
if c_out="$(cpromote --short-title ct6 --size large --source-fr - 2>&1)"; then
  [[ ! -e "$CREPO/$R6" && "$(git -C "$CT6" show "HEAD:$R6" 2>/dev/null)" == "cap" ]] \
    && pass "T6 장애 제거 후 재실행으로 이관 완료" || fail "T6 재실행 결과: $c_out"
else fail "T6 재실행 실패: $c_out"; fi

# ---- T7 (대상 index 보호) ----
cpromote --short-title ct7 --size large --source-fr - >/dev/null 2>&1
CT7="$CREPO/.worktrees/ct7"; F7="$C_SPEC/2026-10-29-1530-ct7-change-spec.md"
printf 'staged-other\n' > "$CT7/$F7"; git -C "$CT7" add "$F7"
blob7="$(git -C "$CT7" rev-parse ":$F7")"
printf 'S\n' > "$CT7/$F7"; printf 'S\n' > "$CREPO/$F7"
if c_out="$(cpromote --short-title ct7 --size large --source-fr - 2>&1)"; then c_rc=0; else c_rc=$?; fi
if [[ "$c_rc" -eq 1 && "$c_out" == *"이관 보류"*"staged"* && "$(git -C "$CT7" rev-parse ":$F7")" == "$blob7" \
      && -z "$(git -C "$CT7" ls-tree HEAD -- "$F7")" && -f "$CREPO/$F7" ]]; then
  pass "T7 target staged 보호: exit 1 + 이관 보류 + index 불변 + HEAD 에 없음 + P 유지"
else fail "T7 rc=$c_rc: $c_out"; fi
rm -f "${CREPO:?}/$F7"

# ---- T8 (대상 경로가 디렉터리 — 부재로 오인해 안의 사용자 파일을 커밋하지 않는다) ----
git -C "$CREPO" reset -q --hard main
cpromote --short-title ct8 --size large --source-fr - >/dev/null 2>&1
CT8="$CREPO/.worktrees/ct8"; P8="$C_PLAN/2026-10-29-1600-ct8-plan.md"
mkdir -p "$CT8/$P8"; printf 'mine\n' > "$CT8/$P8/user.txt"
printf 'plan-t8\n' > "$CREPO/$P8"
if c_out="$(cpromote --short-title ct8 --size large --source-fr - 2>&1)"; then c_rc=0; else c_rc=$?; fi
if [[ "$c_rc" -eq 1 && "$c_out" == *"일반 파일이 아님"* && -z "$(git -C "$CT8" ls-tree -r HEAD --name-only | grep 'ct8-plan')" \
      && -f "$CT8/$P8/user.txt" && -z "$(git -C "$CT8" diff --cached --name-only)" && -f "$CREPO/$P8" ]]; then
  pass "T8 디렉터리 충돌: 이관 보류 + 사용자 파일 미커밋 + index 불변 + P 유지"
else fail "T8 rc=$c_rc: $c_out"; fi
rm -f "${CREPO:?}/$P8"
_blk_leave
) >"$_BLK_DIR/docs2b.out" 2>"$_BLK_DIR/docs2b.err" &
_blk_started docs2b
fi

# 블록 cleanup — cleanup_pending 헬퍼.
if _blk_want cleanup; then
(
_blk_enter cleanup
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
echo "== cleanup_pending 헬퍼 =="
_cp_repo="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$_cp_repo" && -d "$_cp_repo" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_ast_cleanup+=("$_cp_repo")
git -C "$_cp_repo" init -q
_cp_common="$(git -C "$_cp_repo" rev-parse --path-format=absolute --git-common-dir)"
_cp_dir="$_cp_common/rd-workflow/archive-cleanup-pending"
_cp() { ( cd "$_cp_repo" && env -u project_root bash "$SCRIPT_DIR/cleanup_pending.sh" "$@" ); }

# T1-1: 기록 디렉터리 없음 → 없음 / 출력 없음
_cp_out="$(_cp show 2>&1)" && _cp_rc=0 || _cp_rc=$?
assert_eq "$_cp_rc:$_cp_out" "0:없음" "T1-1 기록 디렉터리 없음 — show rc 0·없음"
_cp_out="$(_cp summary 2>&1)" && _cp_rc=0 || _cp_rc=$?
assert_eq "$_cp_rc:$_cp_out" "0:" "T1-1 기록 디렉터리 없음 — summary rc 0·출력 없음"

# T1-2: write → 파일 2줄, show·summary
printf 'worktree\t/tmp/a\\ b\t사유1\tgit worktree list\nlocal-branch\tfr/x\t사유2\tgit log\n' | _cp write sa && _cp_rc=0 || _cp_rc=$?
assert_eq "$_cp_rc" "0" "T1-2 write rc 0"
assert_eq "$(wc -l < "$_cp_dir/sa" | tr -d ' ')" "2" "T1-2 기록 파일 2줄"
_cp_out="$(_cp show sa)"
assert_eq "$(printf '%s\n' "$_cp_out" | head -1)" "sa: 정리 잔여 2건" "T1-2 show 제목 줄"
case "$_cp_out" in *'  [worktree] /tmp/a\ b'*) PASS=$((PASS+1)); echo "  PASS: T1-2 show 항목 [worktree] identifier";; *) FAIL=$((FAIL+1)); echo "  FAIL: T1-2 show 항목 [worktree] identifier — $_cp_out" >&2;; esac
case "$_cp_out" in *'    사유: 사유1'*) PASS=$((PASS+1)); echo "  PASS: T1-2 show 사유";; *) FAIL=$((FAIL+1)); echo "  FAIL: T1-2 show 사유 — $_cp_out" >&2;; esac
case "$_cp_out" in *'    복구: git worktree list'*) PASS=$((PASS+1)); echo "  PASS: T1-2 show 복구";; *) FAIL=$((FAIL+1)); echo "  FAIL: T1-2 show 복구 — $_cp_out" >&2;; esac
case "$_cp_out" in *'(정리를 마친 뒤 기록 지우기: bash rd-workflow/scripts/lifecycle/cleanup_pending.sh clear sa)'*) PASS=$((PASS+1)); echo "  PASS: T1-2 show clear 안내";; *) FAIL=$((FAIL+1)); echo "  FAIL: T1-2 show clear 안내 — $_cp_out" >&2;; esac
assert_eq "$(_cp summary)" "$(printf 'sa\t2')" "T1-2 summary sa<TAB>2"

# T1-3: resolve
_cp resolve sa worktree
assert_eq "$(wc -l < "$_cp_dir/sa" | tr -d ' ')" "1" "T1-3 resolve worktree → local-branch 1줄 남음"
assert_eq "$(cut -f1 "$_cp_dir/sa")" "local-branch" "T1-3 남은 줄은 local-branch"
_cp resolve sa local-branch
assert_eq "$([[ -e "$_cp_dir/sa" ]] && echo 있음 || echo 없음)" "없음" "T1-3 남은 항목 없으면 파일 삭제"

# T1-4: 소유권
printf 'worktree\t/p1\tr\tc\n' | _cp write sa
printf 'worktree\t/p2\tr\tc\n' | _cp write sb
_cp clear sb
assert_eq "$([[ -e "$_cp_dir/sb" ]] && echo 있음 || echo 없음)" "없음" "T1-4 clear sb → sb 삭제"
assert_eq "$([[ -e "$_cp_dir/sa" ]] && echo 있음 || echo 없음)" "있음" "T1-4 clear sb 뒤 sa 남음"
touch -t 200001010000 "$_cp_dir/sa"
printf 'worktree\t/p3\tr\tc\n' | _cp write sc
assert_eq "$([[ -e "$_cp_dir/sa" ]] && echo 있음 || echo 없음)" "있음" "T1-4 write sc 가 오래된 sa 를 지우지 않음"

# T1-7: --since 경계 (sa 는 mtime 2000-01-01 상태)
printf 'worktree\t/p2\tr\tc\n' | _cp write sb
_cp_m="$(stat -c %Y "$_cp_dir/sb" 2>/dev/null || stat -f %m "$_cp_dir/sb")"
_cp_out="$(_cp summary --since "$_cp_m")"
case "$_cp_out" in *$'sb\t1'*) PASS=$((PASS+1)); echo "  PASS: T1-7 --since M 에 sb 포함";; *) FAIL=$((FAIL+1)); echo "  FAIL: T1-7 --since M 에 sb 포함 — [$_cp_out]" >&2;; esac
case "$_cp_out" in *sa*) FAIL=$((FAIL+1)); echo "  FAIL: T1-7 --since M 에서 오래된 sa 제외 — [$_cp_out]" >&2;; *) PASS=$((PASS+1)); echo "  PASS: T1-7 --since M 에서 오래된 sa 제외";; esac
_cp_out="$(_cp summary --since $((_cp_m+1)))"
case "$_cp_out" in *sb*) FAIL=$((FAIL+1)); echo "  FAIL: T1-7 --since M+1 에서 sb 제외 — [$_cp_out]" >&2;; *) PASS=$((PASS+1)); echo "  PASS: T1-7 --since M+1 에서 sb 제외";; esac
_cp clear sa; _cp clear sb; _cp clear sc

# T1-8: 끝 빈 줄·빈 입력
printf 'worktree	/p	r	c

' | _cp write sx && _cp_rc=0 || _cp_rc=$?
assert_eq "$_cp_rc" "0" "T1-8 끝 빈 줄이 있는 입력 write rc 0"
assert_eq "$(wc -l < "$_cp_dir/sx" | tr -d ' ')" "1" "T1-8 끝 빈 줄 무시 — 기록 1줄"
printf 'worktree	/p	r	c
' | _cp write sz
printf '
' | _cp write sz && _cp_rc=0 || _cp_rc=$?
assert_eq "$_cp_rc" "0" "T1-8 비어 있는 입력 write rc 0"
assert_eq "$([[ -e "$_cp_dir/sz" ]] && echo 있음 || echo 없음)" "없음" "T1-8 비어 있는 입력은 기존 기록을 지움"
assert_eq "$(_cp summary sz)" "" "T1-8 비어 있는 입력 뒤 summary 출력 없음"
printf '
' | _cp write sn
assert_eq "$([[ -e "$_cp_dir/sn" ]] && echo 있음 || echo 없음)" "없음" "T1-8 비어 있는 입력은 기록을 만들지 않음"
_cp clear sx

# T1-9~T1-11: 기록 파일·디렉터리를 읽거나 쓰지 못할 때. root 는 권한 비트를 무시하므로 권한 케이스를 건너뛴다.
if [[ "$(id -u)" -ne 0 ]]; then
  # T1-9: resolve 가 원본을 읽지 못하면 원본을 지우지 않고 rc 1
  printf 'worktree\t/w\tr\tc\nloop-state\t/s\tr\tc\n' | _cp write sr
  chmod 000 "$_cp_dir/sr"
  _cp resolve sr worktree local-branch 2>/dev/null && _cp_rc=0 || _cp_rc=$?
  chmod 600 "$_cp_dir/sr" 2>/dev/null || true
  assert_eq "$_cp_rc" "1" "T1-9 resolve 원본 읽기 실패 rc 1"
  assert_eq "$(wc -l < "$_cp_dir/sr" 2>/dev/null | tr -d ' ')" "2" "T1-9 읽기 실패 뒤 원본 2줄 보존"
  _cp clear sr 2>/dev/null || true
  # T1-10: 기록 디렉터리를 읽지 못하면 show·summary 가 rc 2
  printf 'worktree\t/w\tr\tc\n' | _cp write sd
  chmod 000 "$_cp_dir"
  _cp show sd >/dev/null 2>&1 && _cp_rc1=0 || _cp_rc1=$?
  _cp show >/dev/null 2>&1 && _cp_rc2=0 || _cp_rc2=$?
  _cp summary >/dev/null 2>&1 && _cp_rc3=0 || _cp_rc3=$?
  _cp clear sd >/dev/null 2>&1 && _cp_rc4=0 || _cp_rc4=$?
  _cp resolve sd worktree >/dev/null 2>&1 && _cp_rc5=0 || _cp_rc5=$?
  chmod 700 "$_cp_dir"
  assert_eq "$_cp_rc1:$_cp_rc2:$_cp_rc3" "2:2:2" "T1-10 기록 디렉터리 접근 실패 — show slug·show·summary rc 2"
  assert_eq "$_cp_rc4:$_cp_rc5:$([[ -f "$_cp_dir/sd" ]] && echo 있음 || echo 없음)" "1:1:있음" "T1-10 기록 디렉터리 접근 실패 — clear·resolve rc 1, 기록 보존"
  # T1-12: 상위 rd-workflow 디렉터리에 들어갈 수 없으면 「없음」 이 아니라 조회 실패·해제 실패
  chmod 000 "${_cp_dir%/*}"
  _cp show sd >/dev/null 2>&1 && _cp_rc1=0 || _cp_rc1=$?
  _cp summary >/dev/null 2>&1 && _cp_rc2=0 || _cp_rc2=$?
  _cp clear sd >/dev/null 2>&1 && _cp_rc3=0 || _cp_rc3=$?
  _cp resolve sd worktree >/dev/null 2>&1 && _cp_rc4=0 || _cp_rc4=$?
  chmod 700 "${_cp_dir%/*}"
  assert_eq "$_cp_rc1:$_cp_rc2:$_cp_rc3:$_cp_rc4:$([[ -f "$_cp_dir/sd" ]] && echo 있음 || echo 없음)" "2:2:1:1:있음" "T1-12 상위 디렉터리 접근 실패 — show·summary rc 2, clear·resolve rc 1, 기록 보존"
  _cp clear sd 2>/dev/null || true
fi
# T1-11: slug 자리가 디렉터리면 write rc 1, 그 안에 아무것도 남기지 않고, show slug 는 rc 2
mkdir -p "$_cp_dir/sq"
printf 'worktree\t/w\tr\tc\n' | _cp write sq 2>/dev/null && _cp_rc=0 || _cp_rc=$?
assert_eq "$_cp_rc" "1" "T1-11 slug 자리가 디렉터리 — write rc 1"
assert_eq "$(ls -A "$_cp_dir/sq" | wc -l | tr -d ' ')" "0" "T1-11 디렉터리 안에 임시 파일을 남기지 않음"
_cp show sq >/dev/null 2>&1 && _cp_rc=0 || _cp_rc=$?
assert_eq "$_cp_rc" "2" "T1-11 slug 자리가 디렉터리 — show slug rc 2"
rm -rf "$_cp_dir/sq"

# T1-6: slug 거부 (하위 디렉터리 a, ... 를 미리 만들어 검사가 없으면 쓰기가 성공하는 fixture)
mkdir -p "$_cp_dir/a" "$_cp_dir/.a" "$_cp_dir/..."
for _cp_bad in 'a/b' '../x' '.x' ''; do
  printf 'worktree\t/p\tr\tc\n' | _cp write "$_cp_bad" 2>/dev/null && _cp_rc=0 || _cp_rc=$?
  assert_eq "$_cp_rc" "1" "T1-6 write [$_cp_bad] 거부 rc 1"
done
assert_eq "$([[ -e "$_cp_dir/a/b" ]] && echo 있음 || echo 없음)" "없음" "T1-6 a/b 파일 없음"
assert_eq "$([[ -e "$_cp_common/rd-workflow/x" ]] && echo 있음 || echo 없음)" "없음" "T1-6 <common>/rd-workflow/x 파일 없음"
_cp show a/b >/dev/null 2>&1 && _cp_rc=0 || _cp_rc=$?
assert_eq "$_cp_rc" "2" "T1-6 show a/b rc 2"
_cp show '' >/dev/null 2>&1 && _cp_rc=0 || _cp_rc=$?
assert_eq "$_cp_rc" "2" "T1-6 빈 slug 거부 — show rc 2"
_cp resolve '' worktree >/dev/null 2>&1 && _cp_rc=0 || _cp_rc=$?
assert_eq "$_cp_rc" "1" "T1-6 빈 slug 거부 — resolve rc 1"
trash_cp() { rm -rf "$_cp_dir"; }
trash_cp

# T1-5: 조회 실패 — 기록 디렉터리 자리가 일반 파일
mkdir -p "$_cp_common/rd-workflow"; : > "$_cp_dir"
_cp_so="$(_cp show 2>"$_cp_repo/.err")" && _cp_rc=0 || _cp_rc=$?
assert_eq "$_cp_rc" "2" "T1-5 조회 실패 rc 2"
assert_eq "$([[ "$_cp_so" == *없음* ]] && echo 있음 || echo 없음)" "없음" "T1-5 stdout 에 없음 없음"
assert_eq "$(grep -c 'cleanup_pending: 조회 실패' "$_cp_repo/.err")" "1" "T1-5 stderr 에 조회 실패 사유"
_cp summary >/dev/null 2>&1 && _cp_rc=0 || _cp_rc=$?
assert_eq "$_cp_rc" "2" "T1-5 summary rc 2"
rm -f "$_cp_dir"
_blk_leave
) >"$_BLK_DIR/cleanup.out" 2>"$_BLK_DIR/cleanup.err" &
_blk_started cleanup
fi

# 블록 cleanup2 — archive 정리 잔여 기록.
if _blk_want cleanup2; then
(
_blk_enter cleanup2
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
echo "== archive 정리 잔여 기록 =="
# archive 를 끝까지 도는 fixture 4개 + tasks_list.sh 1회(약 8초). 헬퍼 단위 테스트로는
# "archive 가 발행 뒤 헬퍼를 부르고 종료 코드를 바꾸는가", "지연 정리가 기록을 푸는가" 를 증명할 수 없어 이 비용을 진다.
# 잔여는 잠긴 worktree 로 만든다 — archive 가 지우지 못해 3건(worktree 제거 실패·worktree 등록 잔존·local-branch)이 남는다.
# 작업은 잠긴 worktree 에 있으므로 기본 체크아웃에서 부를 때 --task 로 대상을 명시한다(대상 없는 조회는 자동 선택하지 않음).
CPR_TMP="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
CPR_TMP="$(cd "$CPR_TMP" && pwd -P)"; _ast_cleanup+=("$CPR_TMP")
cpr_archive() { # cpr_archive <경로> [archive 인자...] — rc 를 CPR_RC, stdout·stderr 를 CPR_OUT·CPR_ERR 에 둔다
  CPR_RC=0
  local d="$1"; shift
  ( cd "$d" && env -u project_root -u TASK_STATE_PATH -u STATE_MIGRATION_BACKUP_DIR \
      bash "$ARCHIVE_SH" --force-skip-review-check "테스트" --allow-status-mismatch "테스트" "$@" \
  ) >"$CPR_TMP/out" 2>"$CPR_TMP/err" || CPR_RC=$?
  CPR_OUT="$(cat "$CPR_TMP/out")"; CPR_ERR="$(cat "$CPR_TMP/err")"
}
cpr_locked_repo() { # 잠긴 worktree 가 fr 브랜치를 쥔 fixture
  mk_aud_repo "$1"
  git -C "$1" worktree add -q "$1.wt" fr/audittask
  git -C "$1" worktree lock "$1.wt"
  # 지연 정리는 색인 행의 worktree-path 가 등록 경로와 같아야 풀므로 promote 가 남기는 행을 미리 만든다.
  ( cd "$1" && env -u project_root -u TASK_STATE_PATH bash -c 'source "$1/_tasks_index.sh"; tasks_index_upsert audittask fr-branch=fr/audittask worktree-path="$2" checkout=yes' _ "$SCRIPT_DIR" "$1.wt" )
}
cpr_common() { git -C "$1" rev-parse --path-format=absolute --git-common-dir; }

# T2-1 (AC3·AC4): 자기 slug 기록 2줄, 다른 slug 기록 보존
CPR1="$CPR_TMP/r1"; cpr_locked_repo "$CPR1"; CPR1C="$(cpr_common "$CPR1")"
mkdir -p "$CPR1C/rd-workflow/archive-cleanup-pending"
printf 'worktree\t/x\t사유\tgit worktree list\n' > "$CPR1C/rd-workflow/archive-cleanup-pending/other"
cpr_archive "$CPR1" --task audittask
assert_eq "$CPR_RC" "0" "T2-1 잠긴 worktree 잔여 archive rc 0"
# 실측: 잠긴 worktree 는 worktree 제거 실패 + 브랜치 등록 잔존 + local-branch 보류의 3건을 남긴다.
assert_eq "$(wc -l < "$CPR1C/rd-workflow/archive-cleanup-pending/audittask" 2>/dev/null | tr -d ' ')" "3" "T2-1 자기 slug 기록 3줄"
assert_eq "$(cut -f1 "$CPR1C/rd-workflow/archive-cleanup-pending/audittask" 2>/dev/null | tr '\n' ,)" "worktree,worktree,local-branch," "T2-1 기록 kind 순서"
assert_eq "$(awk -F'\t' 'NF!=4{n++} END{print n+0}' "$CPR1C/rd-workflow/archive-cleanup-pending/audittask" 2>/dev/null)" "0" "T2-1 기록이 모두 4필드"
assert_eq "$(cat "$CPR1C/rd-workflow/archive-cleanup-pending/other")" "$(printf 'worktree\t/x\t사유\tgit worktree list')" "T2-1 다른 slug 기록 그대로"

# T2-2 (AC7b): 잠금 해제 뒤 지연 정리가 기록을 풀어 파일째 사라짐
git -C "$CPR1" worktree unlock "$CPR1.wt"
( cd "$CPR1" && env -u project_root -u TASK_STATE_PATH bash "$SCRIPT_DIR/tasks_list.sh" ) >"$CPR_TMP/tl.out" 2>&1 || true
# 점유 판정을 할 수 없는 환경(ps·lsof 불가 샌드박스)에서는 제품이 정리를 보류하는 것이 맞다 — 그 환경을 따로 확인했고
# 기록과 worktree 가 그대로 남았을 때만 env-skip 으로 센다. 판정 가능한 환경의 판정불가는 아래 단언의 FAIL 이다.
cpr_hold="$(grep -m1 '^정리 보류: audittask — 점유 판정불가' "$CPR_TMP/tl.out" || true)"
if [[ -e "$CPR1C/rd-workflow/archive-cleanup-pending/audittask" && -d "$CPR1.wt" && -n "$cpr_hold" ]] && ! occ_env_judgeable; then
  printf 'env-skip: test_lifecycle T2-2 지연 정리 — 점유 판정을 할 수 없는 환경(%s)\n' "${cpr_hold#정리 보류: audittask — }" >&2
else
  assert_eq "$([[ -e "$CPR1C/rd-workflow/archive-cleanup-pending/audittask" ]] && echo 있음 || echo 없음)" "없음" "T2-2 지연 정리 뒤 자기 slug 기록 사라짐"
fi
assert_eq "$([[ -e "$CPR1C/rd-workflow/archive-cleanup-pending/other" ]] && echo 있음 || echo 없음)" "있음" "T2-2 다른 slug 기록은 남음"

# T2-3 (AC3 해제): 잔여 없음 → 기존 자기 slug 기록 제거, rc 0 (기록 성공 경로의 종료 코드)
CPR3="$CPR_TMP/r3"; mk_aud_repo "$CPR3"; CPR3C="$(cpr_common "$CPR3")"
mkdir -p "$CPR3C/rd-workflow/archive-cleanup-pending"
printf 'worktree\t/x\t사유\tgit worktree list\n' > "$CPR3C/rd-workflow/archive-cleanup-pending/audittask"
cpr_archive "$CPR3"
assert_eq "$CPR_RC" "0" "T2-3 깨끗한 archive rc 0"
assert_eq "$([[ -e "$CPR3C/rd-workflow/archive-cleanup-pending/audittask" ]] && echo 있음 || echo 없음)" "없음" "T2-3 자기 slug 기록 사라짐"

# T2-4 (AC5·AC7d): 쓰기 실패 → rc 1, stderr 표식, stdout 요약 유지, 발행은 끝남
CPR4="$CPR_TMP/r4"; cpr_locked_repo "$CPR4"; CPR4C="$(cpr_common "$CPR4")"
mkdir -p "$CPR4C/rd-workflow"; : > "$CPR4C/rd-workflow/archive-cleanup-pending"
cpr_archive "$CPR4" --task audittask
assert_eq "$CPR_RC" "1" "T2-4 기록 쓰기 실패 → rc 1"
assert_eq "$(printf '%s\n' "$CPR_ERR" | grep -c 'archive: CLEANUP-RECORD-FAILED write')" "1" "T2-4 stderr 표식 write"
assert_eq "$(printf '%s\n' "$CPR_OUT" | grep -c 'archive: CLEANUP-PENDING')" "1" "T2-4 stdout CLEANUP-PENDING 유지"
assert_eq "$(printf '%s\n' "$CPR_OUT" | grep -c '복구:')" "3" "T2-4 stdout 복구 줄 3개 유지"
assert_eq "$(git -C "$CPR4.git" tag -l | wc -l | tr -d ' ')" "1" "T2-4 원격 tag 존재 (발행은 끝남)"

# T2-5 (AC5 해제 실패): 기록 자리가 비어 있지 않은 디렉터리 → clear 실패
CPR5="$CPR_TMP/r5"; mk_aud_repo "$CPR5"; CPR5C="$(cpr_common "$CPR5")"
mkdir -p "$CPR5C/rd-workflow/archive-cleanup-pending/audittask/x"
cpr_archive "$CPR5"
assert_eq "$CPR_RC" "1" "T2-5 기록 해제 실패 → rc 1"
assert_eq "$(printf '%s\n' "$CPR_ERR" | grep -c 'archive: CLEANUP-RECORD-FAILED clear')" "1" "T2-5 stderr 표식 clear"
_blk_leave
) >"$_BLK_DIR/cleanup2.out" 2>"$_BLK_DIR/cleanup2.err" &
_blk_started cleanup2
fi

# 블록 model — promote 모델·effort 선택 (가짜 herdr·claude 로 실제 promote 진입점).
if _blk_want model; then
(
_blk_enter model
trap 'ec=$?; echo "  FAIL: 블록 ${_BLK_NAME} 이 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
echo "== promote 모델·effort 선택 — 실제 promote 진입점 (spec 2026-11-22-1010 D4~D8) =="
# 가짜 herdr(호출을 calls.log 에 적고 tab create·agent start·agent prompt 에 성공 JSON)와 가짜 claude 를
# PATH 앞에 두고 HERDR_ENV=1 로 promote 를 실제로 부른다. RD_LAUNCH_STUB 은 쓰지 않는다.
LS_DIR="$(mktemp -d)" || { echo "test_lifecycle.sh: 임시 디렉터리 생성 실패 (promote 선택)" >&2; exit 1; }
[[ -n "$LS_DIR" && -d "$LS_DIR" ]] || { echo "test_lifecycle.sh: 임시 디렉터리 경로 검증 실패 (promote 선택)" >&2; exit 1; }
LS_DIR="$(cd "$LS_DIR" && pwd -P)"
_ast_cleanup+=("$LS_DIR")
LS_H="$LS_DIR/herdr-bin"; LS_OK="$LS_DIR/claude-ok"
mkdir -p "$LS_H" "$LS_OK"
cat > "$LS_H/herdr" <<STUBEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$LS_DIR/calls.log"
case "\$1 \$2" in
  "tab create") echo '{"result":{"root_pane":{"pane_id":"wX:p9","tab_id":"wX:t9"},"tab":{"tab_id":"wX:t9"}}}' ;;
  "agent start") exit 0 ;;
  "agent prompt") echo '{"id":"cli:agent:prompt","result":{"type":"agent_prompted","agent":{"agent_status":"working"}}}' ;;
  "agent get") echo '{"error":{"code":"agent_not_found","message":"x"}}' >&2; exit 1 ;;
  "agent list") echo '{"result":{"agents":[]}}' ;;
  "tab close") exit 0 ;;
esac
STUBEOF
# 가짜 claude — 실제 CLI 가 실행되지 않게 막는 자리만 둔다(선택은 claude 를 부르지 않는다).
printf '#!/usr/bin/env bash\nexit 0\n' > "$LS_OK/claude"
chmod +x "$LS_H/herdr" "$LS_OK/claude"
# ps·lsof 는 claude 프로세스가 없다고 고정한다(resolve-launch 의 cwd 관측이 실제 프로세스를 보지 않게).
mkdir -p "$LS_DIR/procs-bin"
printf '#!/usr/bin/env bash\nexit 0\n' > "$LS_DIR/procs-bin/ps"; printf '#!/usr/bin/env bash\nexit 0\n' > "$LS_DIR/procs-bin/lsof"
chmod +x "$LS_DIR/procs-bin/ps" "$LS_DIR/procs-bin/lsof"

# lsf_new <dir> — rd-workflow 스크립트 사본이 든 임시 저장소(RBREPO 와 같은 모양)를 만든다
lsf_new() { seed_repo "$1"; }
LSF="$LS_DIR/fx"; lsf_new "$LSF"
LSF_CFG="$LSF/rd-workflow/config"; mkdir -p "$LSF_CFG"
# lsf_promote <slug> <PATH 값> <env 대입...> — LSF 에서 promote 를 실제로 실행한다. stdout→$LS_DIR/out, stderr→$LS_DIR/err
lsf_promote() {
  local slug="$1" path="$2"; shift 2
  : > "$LS_DIR/calls.log"
  ( cd "$LSF" && env -u RD_LAUNCH_STUB RD_SESSION_MODEL= RD_SESSION_EFFORT= RD_MODELS_CONFIG= CLAUDE_CODE_SESSION_ID= \
      RD_CHILD_SESSION= HERDR_ENV=1 HC_TERMINAL_ID= PATH="$path" "$@" \
      bash rd-workflow/scripts/lifecycle/promote.sh --short-title "$slug" --size large --source-fr - ) >"$LS_DIR/out" 2>"$LS_DIR/err" || true
}
lsf_start_call() { grep '^agent start' "$LS_DIR/calls.log" || true; }
LS_P="$LS_H:$LS_OK:$PATH"

# L-2 (AC7) env 로 모델·effort 를 정하면 출처 줄과 agent start 에 함께 나온다
lsf_promote ls-l2 "$LS_P" RD_SESSION_MODEL=sonnet RD_SESSION_EFFORT=xhigh
_ls_line="$(grep '다음 기동에 사용할 모델 —' "$LS_DIR/out" || true)"
[[ "$_ls_line" == *"sonnet (출처: RD_SESSION_MODEL) · effort — xhigh (출처: RD_SESSION_EFFORT)" ]] \
  && pass "L-2 출처 줄: 모델·effort 와 각 출처" || fail "L-2 출처 줄: [$_ls_line]"
_ls_start="$(lsf_start_call)"
[[ "$_ls_start" == *"-- --model sonnet --effort xhigh" ]] && pass "L-2 agent start 에 -- --model sonnet --effort xhigh" || fail "L-2 agent start: [$_ls_start]"

# L-3 (AC8) 호출 체크아웃의 커밋하지 않은 models.json 을 읽는다 — 새 worktree 에는 그 파일이 없다
printf '%s' '{"session":{"claude":{"model":"opus","effort":"high"}}}' > "$LSF_CFG/models.json"
lsf_promote ls-l3 "$LS_P"
_ls_line="$(grep '다음 기동에 사용할 모델 —' "$LS_DIR/out" || true)"
[[ ! -e "$LSF/.worktrees/ls-l3/rd-workflow/config/models.json" ]] && pass "L-3 전제: 새 worktree 에 models.json 이 없다" || fail "L-3 전제 불성립"
[[ "$_ls_line" == *"opus (출처: models.json) · effort — high (출처: models.json)" ]] \
  && pass "L-3 출처 줄이 호출 체크아웃의 models.json 값" || fail "L-3 출처 줄: [$_ls_line] err=$(cat "$LS_DIR/err")"
_ls_start="$(lsf_start_call)"
[[ "$_ls_start" == *"--model opus --effort high" ]] && pass "L-3 agent start 에 --model opus --effort high" || fail "L-3 agent start: [$_ls_start]"

# L-3c (AC8b promote 쪽) 하위 디렉터리에서 상대 RD_MODELS_CONFIG 를 호출 체크아웃 기준으로 읽는다
mkdir -p "$LSF/sub" "$LSF/elsewhere/sub"
printf '%s' '{"session":{"claude":{"model":"sonnet","effort":"low"}}}' > "$LSF/sub/m.json"
printf '%s' '{"session":{"claude":{"model":"haiku","effort":"max"}}}' > "$LSF/elsewhere/sub/m.json"
: > "$LS_DIR/calls.log"
( cd "$LSF/elsewhere" && env -u RD_LAUNCH_STUB RD_SESSION_MODEL= RD_SESSION_EFFORT= RD_MODELS_CONFIG=sub/m.json CLAUDE_CODE_SESSION_ID= \
    RD_CHILD_SESSION= HERDR_ENV=1 HC_TERMINAL_ID= PATH="$LS_P" \
    bash ../rd-workflow/scripts/lifecycle/promote.sh --short-title ls-l3c --size large --source-fr - ) >"$LS_DIR/out" 2>"$LS_DIR/err" || true
_ls_line="$(grep '다음 기동에 사용할 모델 —' "$LS_DIR/out" || true)"
_ls_start="$(lsf_start_call)"
[[ "$_ls_line" == *"sonnet (출처: models.json) · effort — low (출처: models.json)" && "$_ls_start" == *"--model sonnet --effort low" ]] \
  && pass "L-3c 하위 디렉터리 promote 도 호출 체크아웃 루트 기준(sonnet·low)" || fail "L-3c: [$_ls_line] [$_ls_start] err=$(cat "$LS_DIR/err")"

# L-3b (AC8 수동 안내) 대상 worktree 에 커밋된 haiku 가 있어도 수동 안내는 호출 체크아웃 설정(opus·high)
printf '%s' '{"session":{"claude":{"model":"haiku","effort":"low"}}}' > "$LSF_CFG/models.json"
git -C "$LSF" add -f rd-workflow/config/models.json && git -C "$LSF" commit -q -m "haiku config"
printf '%s' '{"session":{"claude":{"model":"opus","effort":"high"}}}' > "$LSF_CFG/models.json"
: > "$LS_DIR/calls.log"
( cd "$LSF" && env -u RD_LAUNCH_STUB -u HERDR_ENV -u HC_TERMINAL_ID RD_SESSION_MODEL= RD_SESSION_EFFORT= RD_MODELS_CONFIG= CLAUDE_CODE_SESSION_ID= \
    RD_CHILD_SESSION= PATH="$LS_OK:$PATH" \
    bash rd-workflow/scripts/lifecycle/promote.sh --short-title ls-l3b --size large --source-fr - ) >"$LS_DIR/out" 2>"$LS_DIR/err" || true
_ls_wt="$LSF/.worktrees/ls-l3b"
grep -q 'haiku' "$_ls_wt/rd-workflow/config/models.json" 2>/dev/null && pass "L-3b 전제: 대상 worktree 의 models.json 은 haiku" || fail "L-3b 전제 불성립"
grep -F "cd $(printf '%q' "$_ls_wt") && claude --model opus --effort high" "$LS_DIR/err" >/dev/null \
  && pass "L-3b 수동 기동 명령이 대상 worktree 경로와 --model opus --effort high" || fail "L-3b 수동 명령: $(cat "$LS_DIR/err")"

# L-5 (AC8b) 하위 디렉터리에서 rd task resolve-launch — failed 로 기록된 작업의 수동 기동 안내
lsf_promote ls-l5 "$LS_H:$LS_OK:$PATH"
printf '%s' '{"session":{"claude":{"model":"opus"}}}' > "$LSF/sub/m.json"
printf '%s' '{"session":{"claude":{"model":"haiku"}}}' > "$LSF/elsewhere/sub/m.json"
( cd "$LSF" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert "$1" launch=failed launch-backend=herdr' _ ls-l5 )
_ls_rl="$( cd "$LSF/elsewhere" && env -u RD_LAUNCH_STUB RD_SESSION_MODEL= RD_SESSION_EFFORT= RD_MODELS_CONFIG=sub/m.json CLAUDE_CODE_SESSION_ID= \
    RD_CHILD_SESSION= HERDR_ENV=1 HC_TERMINAL_ID= PATH="$LS_H:$LS_DIR/procs-bin:$LS_OK:$PATH" \
    bash ../rd-workflow/scripts/rd task resolve-launch ls-l5 2>&1 )" || true
_ls_man="$(printf '%s\n' "$_ls_rl" | grep '수동 기동:' || true)"
[[ "$_ls_man" == *"$LSF/.worktrees/ls-l5"* && "$_ls_man" == *"--model opus"* && "$_ls_man" != *haiku* ]] \
  && pass "L-5 resolve-launch 수동 기동 줄이 대상 worktree 경로와 호출 체크아웃 설정(opus)" || fail "L-5: [$_ls_man] / $_ls_rl"

# L-6 (review F7) 인계 파일 기록 실패 — 수동 명령에 선택값이 실린다
lsf_promote ls-l6 "$LS_H:$LS_OK:$PATH" RD_CHILD_SESSION=1
_ls_wt6="$LSF/.worktrees/ls-l6"
mkdir -p "$_ls_wt6/rd-workflow-workspace/.lifecycle/handoff.md"
printf 'handoff\n' > "$LS_DIR/handoff-src.md"
_ls_rc=0
( cd "$LSF" && env -u RD_LAUNCH_STUB RD_SESSION_MODEL= RD_SESSION_EFFORT=high RD_MODELS_CONFIG= CLAUDE_CODE_SESSION_ID= \
    RD_CHILD_SESSION= HERDR_ENV=1 HC_TERMINAL_ID= PATH="$LS_H:$LS_OK:$PATH" \
    bash rd-workflow/scripts/lifecycle/promote.sh --short-title ls-l6 --size large --source-fr - --handoff "$LS_DIR/handoff-src.md" ) >"$LS_DIR/out" 2>"$LS_DIR/err" || _ls_rc=$?
[[ "$_ls_rc" -eq 1 ]] && pass "L-6 인계 기록 실패는 exit 1" || fail "L-6 rc=$_ls_rc: $(cat "$LS_DIR/err")"
grep -F -- '--effort high' "$LS_DIR/err" >/dev/null && pass "L-6 수동 명령에 선택값(--effort high)" || fail "L-6 stderr: $(cat "$LS_DIR/err")"

# T2-12 (promote) bash 3.2 — 설정·transcript 가 없어도(두 칸 미지정) promote 가 끝까지 간다
printf '%s' '{}' > "$LSF_CFG/models.json"
: > "$LS_DIR/calls.log"
( cd "$LSF" && env -i HOME="$LS_DIR/home" PATH="$LS_H:/usr/bin:/bin:/usr/sbin:/sbin" HERDR_ENV=1 \
    /bin/bash rd-workflow/scripts/lifecycle/promote.sh --short-title ls-t12 --size large --source-fr - ) >"$LS_DIR/out" 2>"$LS_DIR/err" || true
_ls_start="$(lsf_start_call)"
grep -q '^promote: 세션 기동 결과' "$LS_DIR/out" && [[ -n "$_ls_start" && "$_ls_start" != *" -- "* ]] \
  && pass "T2-12 /bin/bash 로 두 칸 미지정 promote 가 세션 기동 결과 줄까지 간다" || fail "T2-12 promote: [$_ls_start] out=$(cat "$LS_DIR/out") err=$(cat "$LS_DIR/err")"

# T2-11 (review F6) rd task list — 수동 안내 행이 둘이면 각 행은 자기 worktree
LST="$LS_DIR/fx-list"; lsf_new "$LST"; mkdir -p "$LST/rd-workflow/config"
printf '%s' '{"session":{"claude":{"model":"opus","effort":"high"}}}' > "$LST/rd-workflow/config/models.json"
for _sl in ls-t11a ls-t11b; do
  ( cd "$LST" && env -u RD_LAUNCH_STUB RD_SESSION_MODEL= RD_SESSION_EFFORT= RD_MODELS_CONFIG= CLAUDE_CODE_SESSION_ID= RD_CHILD_SESSION=1 HERDR_ENV= HC_TERMINAL_ID= \
      PATH="$LS_OK:$PATH" bash rd-workflow/scripts/lifecycle/promote.sh --short-title "$_sl" --size large --source-fr - ) >/dev/null 2>&1 || true
done
_ls_list="$( cd "$LST" && env -u RD_LAUNCH_STUB RD_SESSION_MODEL= RD_SESSION_EFFORT= RD_MODELS_CONFIG= CLAUDE_CODE_SESSION_ID= HERDR_ENV= HC_TERMINAL_ID= \
    PATH="$LS_H:$LS_OK:$PATH" bash rd-workflow/scripts/rd task list 2>&1 )" || true
_ls_a="$(printf '%s\n' "$_ls_list" | grep -F "cd $(printf '%q' "$LST/.worktrees/ls-t11a") && claude --model opus --effort high" || true)"
_ls_b="$(printf '%s\n' "$_ls_list" | grep -F "cd $(printf '%q' "$LST/.worktrees/ls-t11b") && claude --model opus --effort high" || true)"
[[ -n "$_ls_a" && -n "$_ls_b" ]] && pass "T2-11 두 행의 수동 안내가 각자의 worktree 경로와 --model opus --effort high" || fail "T2-11: $_ls_list"
_blk_leave
) >"$_BLK_DIR/model.out" 2>"$_BLK_DIR/model.err" &
_blk_started model
fi

_blk_join

if [[ "$(trap -p EXIT)" == *_suite_on_exit* ]]; then
  PASS=$((PASS+1)); echo "  PASS: 조용한 중단 센티넬(EXIT trap)이 스위트 끝까지 유지됨"
else
  FAIL=$((FAIL+1)); echo "  FAIL: 최상위 EXIT trap 이 센티넬을 덮어썼다 — 조용한 중단이 다시 익명이 된다. 정리 대상은 _ast_cleanup 에 append 하십시오 — [$(trap -p EXIT)]" >&2; fi

echo "== 결과: PASS=$PASS FAIL=$FAIL =="
# `DONE=1` 은 결과줄 **직후**이고 `[[ $FAIL -eq 0 ]]` **앞**입니다. 뒤에 두면 정상적으로
# FAIL 로 끝나는 실행(rc 1)에서 센티넬이 "조용한 중단" 을 오탐합니다 — 센티넬이 묻는 것은
# "결과를 보고했는가" 이지 "통과했는가" 가 아닙니다.
DONE=1
[[ $FAIL -eq 0 ]]
