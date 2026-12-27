#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PASS=0; FAIL=0
fail() { FAIL=$((FAIL+1)); printf '  FAIL: %s\n' "$1" >&2; }
pass() { PASS=$((PASS+1)); printf '  PASS: %s\n' "$1"; }
TMP="$(mktemp -d)" || { echo "test_session_launch.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMP" && -d "$TMP" ]] || { echo "test_session_launch.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT
# 실제 herdr app tab 기동 차단: 케이스마다 HERDR_ENV= 를 주는 것과 같은 이유로 비운다.
export HC_TERMINAL_ID= ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE=
# 부모 세션 상속이 실제 transcript·실제 claude(--help)를 건드리지 않게 파일 전역에서 비운다. 상속을 시험하는 절은 자기 안에서 세션 id 를 지정한다.
export CLAUDE_CODE_SESSION_ID=
# 제품의 짧은 호출 상한(기본 5초)과 인계 처리 확인 상한(기본 15초)을 풀어 둔다. 대역은 늘 바로 끝나는데, 부하로 늦으면
# 제품이 호출을 끊어 「탭 조회 실패」 같은 다른 판정이 나온다. 상한 자체를 보는 사례는 자기 줄에서 값을 준다.
export RD_LAUNCH_TIMEOUT=600 RD_LAUNCH_PROMPT_TIMEOUT=300
source "$SCRIPT_DIR/session_launch.sh"

# 1) herdr 밖이면 기동하지 않고 none 을 낸다
out="$(HERDR_ENV= RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md 2>/dev/null)"
[[ "$out" == "none" ]] && pass "herdr 밖에서는 none" || fail "herdr 밖 판정: $out"

# 2) 자식 세션이면 herdr 환경이어도 기동하지 않고 none + 거부 사유
err="$(HERDR_ENV=1 RD_CHILD_SESSION=1 session_launch /tmp/wt alpha REQUEST.md 2>&1 >/dev/null)"
[[ "$err" == *"자식 세션"* ]] && pass "자식 세션은 기동을 거부한다" || fail "깊이 1 거부"

# 3) 수동 기동 명령에 worktree 경로가 들어간다
cmd="$(session_launch_command /tmp/wt alpha)"
[[ "$cmd" == *"/tmp/wt"* ]] && pass "수동 명령에 worktree 경로 포함" || fail "수동 명령"

# 3-1) 인계 문구 — 인계 파일 인자가 없으면 현행 바이트와 같고, 있으면 확정 결정 줄이 끝 줄 앞에 붙는다
[[ "$(session_handoff_text a /r /w)" == "$(printf '작업(FR): %s\nREQUEST: %s\nWorktree: %s\n이 작업을 이어서 진행해 주십시오.' a /r /w)" ]] \
  && pass "3인자 출력이 현행과 같다" || fail "3인자 출력이 현행과 같다: $(session_handoff_text a /r /w)"
_ht="$(session_handoff_text a /r /w /w/h.md)"
[[ "$_ht" == *"확정 결정: /w/h.md — 먼저 읽고 시작하십시오."* && "${_ht##*$'\n'}" == "이 작업을 이어서 진행해 주십시오." ]] \
  && pass "4인자는 경로 줄을 더한다" || fail "4인자는 경로 줄을 더한다: $_ht"

# 3-2) 작업 개요 — 인계 파일 제목·Source FR 요약(여러 건은 FR 마다 한 줄)·FR 이 없을 때 REQUEST 목표가
#      `작업(FR):` 줄 앞에 실리고, 그 줄은 그대로 남아 입력창 잔존·제출 흔적 판정이 문구를 찾는다
_ow="$TMP/ov"; mkdir -p "$_ow/rd-workflow-workspace/.lifecycle" "$_ow/rd-workflow-workspace/backlog/items"
_oi="rd-workflow-workspace/backlog/items"
printf '# x\n- status: validated\n- summary: 요약 하나입니다\n' > "$_ow/$_oi/a.md"
printf '# y\n- summary:  요약 둘 (괄호)\n' > "$_ow/$_oi/b.md"
printf '# 인계 — 줄기 `s1` (제목 (부제) 입니다)\n\n본문\n' > "$_ow/h.md"
printf 'schema=1\nsource-fr=%s/a.md\n' "$_oi" > "$_ow/rd-workflow-workspace/.lifecycle/task-state"
_ot="$(session_handoff_text s1 /r "$_ow" "$_ow/h.md")"
[[ "$_ot" == "작업: 제목 (부제) 입니다"$'\n'"개요: 요약 하나입니다"$'\n'"작업(FR): s1"$'\n'* ]] \
  && pass "개요 — 인계 파일 제목과 FR 요약이 작업(FR) 줄 앞에 온다" || fail "개요 — 제목·요약: $_ot"
printf 'schema=1\nsource-fr=%s/a.md|%s/b.md\n' "$_oi" "$_oi" > "$_ow/rd-workflow-workspace/.lifecycle/task-state"
_ot="$(session_handoff_text s1 /r "$_ow")"
[[ "$_ot" == "개요:"$'\n'"- 요약 하나입니다"$'\n'"- 요약 둘 (괄호)"$'\n'"작업(FR): s1"$'\n'* ]] \
  && pass "개요 — FR 여러 건은 FR 마다 한 줄" || fail "개요 — 여러 FR: $_ot"
printf '# Change Request\n\n## User Goal\n<!-- 설명 -->\n- 목표 첫 줄\n  둘째 줄\n\n## Change Description\n- 다른 절\n' > "$_ow/REQUEST.md"
# 상세를 일부 못 읽어도 형식은 지정된 FR 수로 정하고, FR 이 지정됐으면 REQUEST 목표로 바꿔 싣지 않는다
printf 'schema=1\nsource-fr=%s/a.md|%s/gone.md\n' "$_oi" "$_oi" > "$_ow/rd-workflow-workspace/.lifecycle/task-state"
_ot="$(session_handoff_text s1 /r "$_ow")"
[[ "$_ot" == "개요:"$'\n'"- 요약 하나입니다"$'\n'"작업(FR): s1"$'\n'* ]] \
  && pass "개요 — 여러 FR 중 일부만 읽어도 목록 형식" || fail "개요 — 일부 FR: $_ot"
printf 'schema=1\nsource-fr=%s/gone.md\n' "$_oi" > "$_ow/rd-workflow-workspace/.lifecycle/task-state"
[[ "$(session_handoff_text s1 /r "$_ow")" == "작업(FR): s1"$'\n'* ]] \
  && pass "개요 — FR 상세를 못 읽으면 REQUEST 목표를 싣지 않는다" || fail "개요 — 못 읽은 FR: $(session_handoff_text s1 /r "$_ow")"
# Source FR 경로 계약 밖(상위 경로·링크)의 파일은 읽지 않는다
printf '# s\n- summary: 비밀\n' > "$TMP/ov-secret.md"; ln -s "$TMP/ov-secret.md" "$_ow/$_oi/link.md"
printf 'schema=1\nsource-fr=%s/../../../../ov-secret.md|%s/link.md\n' "$_oi" "$_oi" > "$_ow/rd-workflow-workspace/.lifecycle/task-state"
[[ "$(session_handoff_text s1 /r "$_ow")" == "작업(FR): s1"$'\n'* ]] \
  && pass "개요 — items 밖 경로와 링크는 읽지 않는다" || fail "개요 — 경로 계약: $(session_handoff_text s1 /r "$_ow")"
# items 폴더가 상위 링크로 worktree 밖을 가리켜도 읽지 않는다
_ox="$TMP/ov-ext"; mkdir -p "$_ox/rd-workflow-workspace/.lifecycle" "$_ox/rd-workflow-workspace/backlog" "$TMP/ov-outside"
printf '# o\n- summary: 바깥\n' > "$TMP/ov-outside/a.md"; ln -s "$TMP/ov-outside" "$_ox/$_oi"
printf 'schema=1\nsource-fr=%s/a.md\n' "$_oi" > "$_ox/rd-workflow-workspace/.lifecycle/task-state"
[[ "$(session_handoff_text s1 /r "$_ox")" == "작업(FR): s1"$'\n'* ]] \
  && pass "개요 — 상위 링크로 worktree 밖을 가리키는 items 는 읽지 않는다" || fail "개요 — 상위 링크: $(session_handoff_text s1 /r "$_ox")"
# 인계 파일이 다른 작업의 인계 파일로 가는 링크이면 그 제목을 싣지 않는다
_oy="$TMP/ov-link"; mkdir -p "$_oy"; ln -s "$_ow/h.md" "$_oy/h.md"
[[ "$(session_handoff_text s1 /r "$_oy" "$_oy/h.md")" == "작업(FR): s1"$'\n'* ]] \
  && pass "개요 — 링크된 인계 파일의 제목은 싣지 않는다" || fail "개요 — 링크된 인계 파일: $(session_handoff_text s1 /r "$_oy" "$_oy/h.md")"
printf 'schema=1\nsource-fr=-\n' > "$_ow/rd-workflow-workspace/.lifecycle/task-state"
_ot="$(session_handoff_text s1 /r "$_ow")"
[[ "$_ot" == "개요: 목표 첫 줄 둘째 줄"$'\n'"작업(FR): s1"$'\n'* ]] \
  && pass "개요 — FR 이 없으면 REQUEST User Goal" || fail "개요 — REQUEST 목표: $_ot"
printf '# Change Request\n\n## User Goal\n-\n\n## Change Description\n- 다른 절\n' > "$_ow/REQUEST.md"
[[ "$(session_handoff_text s1 /r "$_ow")" == "작업(FR): s1"$'\n'* ]] \
  && pass "개요 — FR·목표가 모두 없으면 현행 문구" || fail "개요 — 빈 목표: $(session_handoff_text s1 /r "$_ow")"

# 3-3) 구현 세션 줄 — 작업 상태가 `구현 대기` 면 Worktree 줄 다음에 구현 세션 줄과 실제 있는 spec·plan 경로가 오고, 그 밖의 상태면 없다.
#      /fr do 재기동으로 뜬 세션이 설계·리뷰를 다시 하지 않고 구현부터 잇게 하는 첫 입력이다.
_iw="$TMP/impl"; mkdir -p "$_iw/rd-workflow-workspace/.lifecycle" "$_iw/rd-workflow-workspace/specs/changes" "$_iw/rd-workflow-workspace/plans"
: > "$_iw/rd-workflow-workspace/specs/changes/s-change-spec.md"; : > "$_iw/rd-workflow-workspace/plans/s-plan.md"
printf '# Current Task\n\n## Spec\n<!-- 주석 -->\nrd-workflow-workspace/specs/changes/s-change-spec.md\n\n## Plan\n`rd-workflow-workspace/plans/s-plan.md`\n\n## Notes\n-\n' > "$_iw/CURRENT_TASK.md"
printf 'schema=1\nstatus=구현 대기\nsource-fr=-\n' > "$_iw/rd-workflow-workspace/.lifecycle/task-state"
_it="$(session_handoff_text s1 /r "$_iw")"
[[ "$_it" == *"Worktree: $_iw"$'\n'"구현 세션: spec/plan 리뷰를 마친 작업입니다(상태 구현 대기)."*$'\n'"Spec: rd-workflow-workspace/specs/changes/s-change-spec.md"$'\n'"Plan: rd-workflow-workspace/plans/s-plan.md"$'\n'"이 작업을 이어서 진행해 주십시오." ]] \
  && pass "구현 대기 — Worktree 줄 다음에 구현 세션 줄과 spec·plan 경로" || fail "구현 세션 줄: $_it"
rm -f "$_iw/rd-workflow-workspace/specs/changes/s-change-spec.md"
_it="$(session_handoff_text s1 /r "$_iw")"
[[ "$_it" == *"구현 세션:"* && "$_it" != *"Spec:"* && "$_it" == *"Plan: rd-workflow-workspace/plans/s-plan.md"* ]] \
  && pass "구현 대기 — 없는 spec 파일의 경로는 싣지 않는다" || fail "없는 spec: $_it"
printf 'schema=1\nstatus=구현 중\nsource-fr=-\n' > "$_iw/rd-workflow-workspace/.lifecycle/task-state"
[[ "$(session_handoff_text s1 /r "$_iw")" != *"구현 세션:"* ]] \
  && pass "구현 중 — 구현 세션 줄이 없다" || fail "구현 중에 구현 세션 줄: $(session_handoff_text s1 /r "$_iw")"
printf '## User Goal\n<!-- 초안 --> 결제 화면을 보여 줍니다.\n\n## X\n' > "$_ow/REQUEST.md"
[[ "$(session_handoff_text s1 /r "$_ow")" == "개요: 결제 화면을 보여 줍니다."$'\n'* ]] \
  && pass "개요 — 주석 뒤 같은 줄의 목표는 남긴다" || fail "개요 — 주석 뒤 목표: $(session_handoff_text s1 /r "$_ow")"
printf '## User Goal\n- <!-- 작성용 메모 -->\n\n## X\n' > "$_ow/REQUEST.md"
[[ "$(session_handoff_text s1 /r "$_ow")" == "작업(FR): s1"$'\n'* ]] \
  && pass "개요 — 주석만 있는 항목은 빈 목표" || fail "개요 — 주석만: $(session_handoff_text s1 /r "$_ow")"
printf '## User Goal\n<!-- 이전 초안\n## 이전 목표\n-->\n- 실제 목표\n## Change Description\n- 다른 절\n' > "$_ow/REQUEST.md"
[[ "$(session_handoff_text s1 /r "$_ow")" == "개요: 실제 목표"$'\n'* ]] \
  && pass "개요 — 여러 줄 주석 안의 제목은 절로 보지 않는다" || fail "개요 — 주석 안 제목: $(session_handoff_text s1 /r "$_ow")"
printf '## User Goal\n- 바깥 목표\n' > "$TMP/ov-ext-req.md"; rm -f "$_ow/REQUEST.md"; ln -s "$TMP/ov-ext-req.md" "$_ow/REQUEST.md"
[[ "$(session_handoff_text s1 /r "$_ow")" == "작업(FR): s1"$'\n'* ]] \
  && pass "개요 — 링크된 REQUEST 는 읽지 않는다" || fail "개요 — 링크된 REQUEST: $(session_handoff_text s1 /r "$_ow")"
printf 'schema=1\nsource-fr=%s/a.md\n' "$_oi" > "$_ow/rd-workflow-workspace/.lifecycle/task-state"
{ printf '이전 출력\n────────\n❯ '; session_handoff_text s1 /r "$_ow" "$_ow/h.md"; printf '\n────────\n'; } > "$TMP/ov-screen"
_orc=0; _session_handoff_input_pending "$TMP/ov-screen" s1 || _orc=$?
[[ "$_orc" -eq 0 ]] && pass "개요가 붙은 문구도 입력창 잔존 판정이 찾는다" || fail "개요 문구 입력창 판정 rc=$_orc"
# 제출 뒤 화면 기록 — claude 는 첫 줄에 ❯ 를 붙이고 다음 줄을 들여 쓴다. 첫 줄이 개요여도 제출 흔적을 찾아야 한다
mkdir -p "$TMP/ov-stub"
session_handoff_text s1 /r "$_ow" "$_ow/h.md" | sed '1s/^/❯ /; 2,$s/^/  /' > "$TMP/ov-hist"
printf '#!/usr/bin/env bash\n[[ "$1 $2" == "agent read" ]] && cat %q\n' "$TMP/ov-hist" > "$TMP/ov-stub/herdr"; chmod +x "$TMP/ov-stub/herdr"
head -1 "$TMP/ov-hist" | grep -q '^❯ 작업: ' && PATH="$TMP/ov-stub:$PATH" _session_handoff_submitted_in_history s1 s1 \
  && pass "개요가 붙은 문구도 화면 기록의 제출 흔적 판정이 찾는다" || fail "개요 문구 제출 흔적: $(cat "$TMP/ov-hist")"

# 4) 상태별 문구가 호출 세션의 거취를 담는다 (AC1). unknown 은 failed/none 과 다른
#    분기임을 명시적으로 검증한다(F1 재발 방지).
[[ "$(session_launch_status_hint ok tab7)" == *"멈춥니다"* && "$(session_launch_status_hint ok tab7)" == *"tab7"* ]] \
  && pass "ok — 호출 세션은 멈춘다는 문구 + slug" || fail "ok 문구: $(session_launch_status_hint ok tab7)"
[[ "$(session_launch_status_hint unknown alpha)" == *"이어받지 않습니다"* && "$(session_launch_status_hint unknown alpha)" == *"resolve-launch alpha"* ]] \
  && pass "unknown — 이어받지 않는다는 문구 + resolve-launch 명령" || fail "unknown 문구: $(session_launch_status_hint unknown alpha)"
[[ "$(session_launch_status_hint unknown alpha)" != *"이어서 진행"* ]] \
  && pass "unknown 문구에는 '이어서 진행' 이 없다(failed/none 과 구분)" || fail "unknown 이 failed/none 문구와 섞였다"
[[ "$(session_launch_status_hint failed tab7)" == *"이어서 진행"* && "$(session_launch_status_hint failed tab7)" == *"resolve-launch tab7"* ]] \
  && pass "failed — 이어서 진행한다는 문구 + 손으로 띄운 경우의 resolve-launch 명령" || fail "failed 문구: $(session_launch_status_hint failed tab7)"
[[ "$(session_launch_status_hint none)" == *"이어서 진행"* && "$(session_launch_status_hint none)" != *"resolve-launch"* ]] \
  && pass "none — 이어서 진행한다는 문구, resolve-launch 없음" || fail "none 문구: $(session_launch_status_hint none)"

# 5) CLI 대역(stub)으로 상태 분기를 검사한다 — PATH 앞에 가짜 herdr 를 둔다.
#    실제 herdr 화면 동작은 수동 확인이지만, 상태 분기까지 수동에 맡기지 않는다.
#    stub 은 받은 인자를 calls.log 에 남겨, cwd·env 전달 같은 호출 형태도 검사한다.
#    (실제 응답 스키마 — 이 머신에서 실측: `tab create` 는 `.result.root_pane.pane_id` 와
#     `.result.tab.tab_id` 를 함께 돌려준다.)
STUB="$TMP/bin"; mkdir -p "$STUB"
make_stub() {  # make_stub <tab-create-rc> <start-rc> <prompt-rc> [start-body] [prompt-out] [prompt-err] [sleep-secs]
  : > "$STUB/calls.log"
  local _tab_rc="$1" _start_rc="$2" _prompt_rc="$3"
  local _start_body="${4:-}" _prompt_out="${5:-}" _prompt_err="${6:-}" _sleep="${7:-0}"
  cat > "$STUB/herdr" <<STUBEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$STUB/calls.log"
case "\$1 \$2" in
  "tab create")
    [[ "${_tab_rc}" -ne 0 ]] && exit ${_tab_rc}
    echo '{"result":{"root_pane":{"pane_id":"wX:p9","tab_id":"wX:t9"},"tab":{"tab_id":"wX:t9"}}}' ;;
  "agent start") sleep ${_sleep}; printf '%s' '${_start_body}'; exit ${_start_rc} ;;
  "agent prompt") sleep ${_sleep}; printf '%s' '${_prompt_out}'; printf '%s' '${_prompt_err}' >&2; exit ${_prompt_rc} ;;
  "agent get") echo '{"error":{"code":"agent_not_found","message":"x"}}' >&2; exit 1 ;;
  "tab close") exit 0 ;;
esac
STUBEOF
  chmod +x "$STUB/herdr"
}

make_stub 0 0 0
out="$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md 2>/dev/null)"
[[ "$out" == "ok" ]] && pass "start·prompt 모두 성공이면 ok" || fail "ok 판정: $out"

make_stub 0 0 1
out="$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md 2>/dev/null)"
[[ "$out" == "unknown" ]] \
  && pass "start 성공 + prompt 실패는 unknown (세션이 살아 있을 수 있다)" || fail "부분 성공: $out"

make_stub 0 1 0
out="$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md 2>/dev/null)"
[[ "$out" == "failed" ]] && pass "start 실패는 failed" || fail "failed 판정: $out"
grep -q '^tab close' "$STUB/calls.log" \
  && pass "agent start 실패 시 만들어진 tab 을 닫으려 시도한다" || fail "agent start 실패 후 tab close 미시도"

# 5-1) **`agent_not_ready` 는 failed 가 아니다.** 새 worktree 는 늘 처음 여는 경로라
#      claude 가 기동 직후 신뢰 확인 다이얼로그를 띄우고 blocked 로 들어가는데, 그때
#      agent start 가 이 코드로 rc≠0 을 낸다 — **에이전트는 떠 있다**(2026-09-16 실측).
#      failed 로 보고 tab 을 닫으면 사람이 승인하기 전에 방금 뜬 세션을 죽인다.
make_stub 0 1 0 '{"error":{"code":"agent_not_ready","message":"blocked during startup"}}'
: > "$TMP/meta51"
out="$(RD_LAUNCH_META_FILE="$TMP/meta51" PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md 2>/dev/null)"
[[ "$out" == "unknown" ]] \
  && pass "agent_not_ready(blocked)는 unknown 이다" || fail "agent_not_ready 판정: $out"
# 신뢰 승인 뒤 resolve-launch 가 인계를 보낼 수 있게(send) 「보내지 않음」 을 남긴다.
grep -qx 'launch-handoff=unsent' "$TMP/meta51" \
  && pass "agent_not_ready 는 메타에 launch-handoff=unsent 를 남긴다" || fail "agent_not_ready 메타: $(cat "$TMP/meta51")"
grep -q '^tab close' "$STUB/calls.log" \
  && fail "blocked 세션의 tab 을 닫았다(승인 전 세션 소실)" \
  || pass "blocked 세션의 tab 은 닫지 않는다"

# 5-2) **타임아웃(rc=124)도 failed 가 아니다** (F3). 시작 요청은 이미 보냈으므로 "만들어지지
#      않았다" 는 증거가 없다. tab 을 닫으면 응답만 늦은 살아 있는 세션을 죽인다.
make_stub 0 124 0
: > "$TMP/meta52"
out="$(RD_LAUNCH_META_FILE="$TMP/meta52" PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md 2>/dev/null)"
[[ "$out" == "unknown" ]] \
  && pass "agent start 타임아웃(124)은 unknown 이다" || fail "start 타임아웃 판정: $out"
grep -qx 'launch-handoff=unsent' "$TMP/meta52" \
  && pass "agent start 타임아웃은 메타에 launch-handoff=unsent 를 남긴다" || fail "start 타임아웃 메타: $(cat "$TMP/meta52")"
grep -q '^tab close' "$STUB/calls.log" \
  && fail "타임아웃 뒤 tab 을 닫았다(살아 있을 수 있는 세션 소실)" \
  || pass "start 타임아웃에서는 tab 을 닫지 않는다"

# 5-3) 기동·전달 대기 상한 (change spec D1~D3) — 대역 성공 stdout 은 herdr 0.9.4 내장 스키마
#      (`result.agent.agent_status`)를 쓴다. 기동·전달 대기 변수는 이 구획(A1~A7)에서 비워 기본값을 본다.
unset RD_LAUNCH_START_TIMEOUT RD_LAUNCH_PROMPT_TIMEOUT
_pj() { printf '{"id":"cli:agent:prompt","result":{"type":"agent_prompted","agent":{"agent_status":"%s"}}}' "$1"; }
_calls() { cat "$STUB/calls.log"; }
_nclose() { grep -c '^tab close' "$STUB/calls.log" || true; }
_nprompt() { grep -c '^agent prompt' "$STUB/calls.log" || true; }

# A1) agent start 에 herdr --timeout 이 `--` 앞에 실린다
make_stub 0 0 0
: "$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md opus 2>/dev/null)"
[[ "$(grep '^agent start' "$STUB/calls.log")" == *"--timeout 60000 -- --model opus"* ]] \
  && pass "agent start 에 --timeout 60000 이 -- 앞에 실린다" || fail "A1 agent start 인자: $(grep '^agent start' "$STUB/calls.log")"

# A2) 짧은 호출 상한(RD_LAUNCH_TIMEOUT=1)에 기동·전달이 묶이지 않는다 — 이번 결함의 본체
#     대역의 기동·전달은 늘 상한보다 1초 길다. 부하로 바로 끝나는 tab create 까지 상한을 넘기면 전제가 서지 않으므로
#     상한을 늘려 다시 돈다(1→4→12초). 기동·전달이 상한에 묶이는 퇴행은 어느 상한에서도 ok 가 되지 않는다.
for _a2 in 1 4 12; do
  make_stub 0 0 0 '' '' '' "$((_a2 + 1))"
  out="$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_LAUNCH_TIMEOUT=$_a2 RD_LAUNCH_PROMPT_TIMEOUT=300 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md "" 2>/dev/null)"
  [[ "$out" != "ok" ]] || break
done
[[ "$out" == "ok" ]] \
  && pass "짧은 호출 상한(RD_LAUNCH_TIMEOUT)에 기동·전달이 묶이지 않는다" || fail "A2 기동·전달이 짧은 상한에 묶임: $out"

# A3) agent prompt 에 --wait --until working --until blocked --timeout 15000
make_stub 0 0 0 '' "$(_pj working)"
: "$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md "" 2>/dev/null)"
[[ "$(_calls)" == *"--wait --until working --until blocked --timeout 15000"* ]] \
  && pass "agent prompt 에 --wait --until working --until blocked --timeout 15000" || fail "A3 agent prompt 인자: $(_calls)"

# A4) 전달 결과 판정 (D3 표) — 각 행: 결과값, stderr 핵심 문구, tab close 없음, agent prompt 1회
_deliver_row() {  # <이름> <기대 결과> <prompt-rc> <prompt-out> <prompt-err> → $TMP/dc.err, $_dc_out
  make_stub 0 0 "$3" '' "$4" "$5"
  _dc_out="$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_LAUNCH_PROMPT_TIMEOUT=300 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md "" 2>"$TMP/dc.err")"
  [[ "$_dc_out" == "$2" ]] && pass "A4 $1 → 결과 $2" || fail "A4 $1 결과: $_dc_out"
  [[ "$(_nclose)" == "0" ]] && pass "A4 $1 → tab 을 닫지 않는다" || fail "A4 $1 tab close 호출됨"
  [[ "$(_nprompt)" == "1" ]] && pass "A4 $1 → agent prompt 1회" || fail "A4 $1 agent prompt 횟수: $(_nprompt)"
}
_err_has() { grep -qF -- "$1" "$TMP/dc.err"; }

_deliver_row "working" ok 0 "$(_pj working)" ""
{ ! _err_has '확인을 기다립니다' && ! _err_has '처리 상태를 읽지 못했습니다'; } \
  && pass "A4 working → 안내 줄 없음" || fail "A4 working 에 안내가 나옴: $(cat "$TMP/dc.err")"

_deliver_row "blocked 관측" ok 0 "$(_pj blocked)" ""
_err_has '제출됐고 세션이 확인을 기다립니다' \
  && pass "A4 blocked 관측 → 승인 안내" || fail "A4 blocked 안내 없음: $(cat "$TMP/dc.err")"

_deliver_row "형식 이상" ok 0 "" ""
_err_has '처리 상태를 읽지 못했습니다' \
  && pass "A4 형식 이상 → 상태 확인 안내" || fail "A4 형식 이상 안내 없음: $(cat "$TMP/dc.err")"

_deliver_row "agent_blocked" unknown 1 "" '{"error":{"code":"agent_blocked","message":"x"}}'
{ _err_has '시작 프롬프트를 보내지 않았습니다' && _err_has 'resolve-launch alpha'; } \
  && pass "A4 agent_blocked → 승인 뒤 전달 안내" || fail "A4 agent_blocked 안내: $(cat "$TMP/dc.err")"

_deliver_row "stalled" unknown 1 "" '{"error":{"code":"agent_prompt_stalled","message":"x"}}'
{ _err_has '확인하지 못했습니다(agent_prompt_stalled)' && _err_has '다시 확인: bash rd-workflow/scripts/rd task resolve-launch alpha' && ! _err_has 'Enter 를 누르'; } \
  && pass "A4 stalled → resolve-launch 로 다시 확인 안내(사람에게 Enter 를 넘기지 않음)" || fail "A4 stalled 안내: $(cat "$TMP/dc.err")"
! _err_has '재시도: ' \
  && pass "A4 stalled → 무조건 재시도 줄 없음" || fail "A4 stalled 에 재시도 줄이 있음: $(cat "$TMP/dc.err")"

_deliver_row "timeout 코드" unknown 1 "" '{"error":{"code":"timeout","message":"x"}}'
_err_has '확인하지 못했습니다(timeout)' \
  && pass "A4 timeout 코드 → 사유에 timeout" || fail "A4 timeout 안내: $(cat "$TMP/dc.err")"

# A8) 인계 확인 실패 뒤 입력창 복구와 재전달 모드 (change spec launch-handoff-enter-recovery D1~D4).
#     가짜 herdr 는 응답을 파일로 받는다. 화면은 실측(2026-12-03, Claude Code 2.1.335) 모양이다 — 입력창은
#     가로줄 두 개 사이, 붙여넣은 인계 문구는 `[Pasted text #1 +3 lines]`, 빈 입력창도 회색 추천 문구가 글자로 읽힌다.
RS="$TMP/rbin"; mkdir -p "$RS"
_SEP='──────────────────────────────'
_scr() {  # _scr <입력창 줄...> → stdout: 실측 모양의 화면
  printf '⏺ 이전 출력\n%s\n' "$_SEP"
  printf '%s\n' "$@"
  printf '%s\n  Haiku 5.5  ~/x  fr/x\n  ⏵⏵ auto mode on\n' "$_SEP"
}
_scr '❯ [Pasted text #1 +3 lines]' > "$TMP/scr-paste.txt"
_scr '❯ 작업(FR): alpha' '  REQUEST: /r' > "$TMP/scr-full.txt"
_scr '❯ Try "refactor verify-evidence"' > "$TMP/scr-empty.txt"
printf '⏺ 화면에 입력창이 없음\n' > "$TMP/scr-none.txt"
{ printf '❯ 작업(FR): alpha\n  REQUEST: /r\n⏺ 확인\n'; cat "$TMP/scr-empty.txt"; } > "$TMP/hist-sent.txt"

# T1) 입력창 판정 4종
_ip() { local r=0; _session_handoff_input_pending "$1" alpha || r=$?; printf '%s' "$r"; }
[[ "$(_ip "$TMP/scr-paste.txt")" == 0 ]] && pass "T1 붙여넣기 접힘 표시 → 남아 있음(0)" || fail "T1 paste: $(_ip "$TMP/scr-paste.txt")"
[[ "$(_ip "$TMP/scr-full.txt")" == 0 ]] && pass "T1 첫 줄 전문 → 남아 있음(0)" || fail "T1 full: $(_ip "$TMP/scr-full.txt")"
[[ "$(_ip "$TMP/scr-empty.txt")" == 1 ]] && pass "T1 회색 추천 문구만 → 없음(1)" || fail "T1 empty: $(_ip "$TMP/scr-empty.txt")"
[[ "$(_ip "$TMP/scr-none.txt")" == 3 ]] && pass "T1 입력창 없음 → 판정 불가(3)" || fail "T1 none: $(_ip "$TMP/scr-none.txt")"

make_rstub() {  # make_rstub <prompt-rc> <prompt-err> <status> <visible1> [visible2] [keys-rc] [wait-rc] [wait-status] [visible-rc] [recent]
  rm -rf "$RS"; mkdir -p "$RS"
  : > "$RS/calls.log"
  printf '%s' "$1" > "$RS/prompt.rc"; printf '%s' "$2" > "$RS/prompt.err"
  if [[ "$1" == 0 ]]; then _pj working > "$RS/prompt.out"; else : > "$RS/prompt.out"; fi
  printf '%s' "$3" > "$RS/get.status"
  cp "$4" "$RS/vis1.txt"; cp "${5:-$4}" "$RS/vis2.txt"
  printf '%s' "${6:-0}" > "$RS/keys.rc"; printf '%s' "${7:-0}" > "$RS/wait.rc"; printf '%s' "${8:-working}" > "$RS/wait.status"
  printf '%s' "${9:-0}" > "$RS/vis.rc"
  cp "${10:-$4}" "$RS/recent.txt"
  cat > "$RS/herdr" <<'STUBEOF'
#!/usr/bin/env bash
D="$(cd "$(dirname "$0")" && pwd)"
printf '%s\n' "$*" >> "$D/calls.log"
case "$1 $2" in
  "tab create") echo '{"result":{"root_pane":{"pane_id":"wX:p9","tab_id":"wX:t9"},"tab":{"tab_id":"wX:t9"}}}' ;;
  "agent start") exit 0 ;;
  "agent prompt") [[ -n "${RS_PROMPT_HOOK:-}" ]] && "$RS_PROMPT_HOOK"
    cat "$D/prompt.out"; cat "$D/prompt.err" >&2; exit "$(cat "$D/prompt.rc")" ;;
  "agent get") st="$(cat "$D/get.status")"; [[ -n "$st" ]] || exit 1
    printf '{"result":{"agent":{"agent_status":"%s","cwd":"%s"}}}' "$st" "${RS_CWD:-/tmp/wt}" ;;
  "agent read")
    if [[ "$*" == *"--source recent"* ]]; then cat "$D/recent.txt"; exit 0; fi
    n=$(( $(cat "$D/read.n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$D/read.n"
    if [[ "$n" -ge 2 ]]; then cat "$D/vis2.txt"; else cat "$D/vis1.txt"; fi
    exit "$(cat "$D/vis.rc")" ;;
  "agent send-keys") exit "$(cat "$D/keys.rc")" ;;
  "agent wait") rc="$(cat "$D/wait.rc")"
    [[ "$rc" == 0 ]] && printf '{"result":{"agent":{"agent_status":"%s"}}}' "$(cat "$D/wait.status")"; exit "$rc" ;;
  "tab close") exit 0 ;;
esac
STUBEOF
  chmod +x "$RS/herdr"
}
_rl() {  # 기동 직후 경로 — stdout 결과, stderr 는 $RS/err, 메타는 $RS/meta
  : > "$RS/meta"
  RD_LAUNCH_PROMPT_TIMEOUT=300 RD_LAUNCH_META_FILE="$RS/meta" PATH="$RS:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md "" 2>"$RS/err"
}
_rd() {  # 재전달 경로 — <mode>, stdout: rc
  local r=0
  RD_LAUNCH_PROMPT_TIMEOUT=300 PATH="$RS:$PATH" HERDR_ENV=1 session_handoff_deliver alpha /tmp/wt REQUEST.md herdr "$1" 2>"$RS/err" || r=$?
  printf '%s' "$r"
}
_rn() { grep -c "^$1" "$RS/calls.log" || true; }
# Enter 한 번 계약 — send-keys 호출이 모두 합쳐 1회이고, 그 줄이 정확히 `agent send-keys <이름> Enter` 다(final diff review 턴 004 F2).
_renter1() { [[ "$(_rn 'agent send-keys')" == 1 ]] && grep -qx "agent send-keys $1 Enter" "$RS/calls.log"; }
_rerr() { grep -qF -- "$1" "$RS/err"; }
_meta() { grep -qF -- "$1" "$RS/meta"; }
_STALL='{"error":{"code":"agent_prompt_stalled","message":"x"}}'

# T2) stalled → idle·붙여넣기 남음 → Enter → working
make_rstub 1 "$_STALL" idle "$TMP/scr-paste.txt"
out="$(_rl)"
[[ "$out" == ok ]] && pass "T2 Enter 복구 → ok" || fail "T2 결과: $out / $(cat "$RS/err")"
[[ "$(_rn 'agent prompt')" == 1 ]] && _renter1 alpha \
  && pass "T2 agent prompt 1회, Enter 1회" || fail "T2 호출: $(cat "$RS/calls.log")"
{ grep -q '^launch-reason=.*agent_prompt_stalled.*Enter 로 제출함' "$RS/meta" && _meta 'launch-handoff=sent'; } \
  && pass "T2 메타에 사유와 launch-handoff=sent" || fail "T2 메타: $(cat "$RS/meta")"

# T2b) Enter 뒤 승인 대기(blocked) → ok + 승인 안내
make_rstub 1 "$_STALL" idle "$TMP/scr-paste.txt" "" 0 0 blocked
out="$(_rl)"
[[ "$out" == ok ]] && _rerr '세션이 확인을 기다립니다 — herdr 화면에서 승인' \
  && pass "T2b Enter 뒤 blocked → 승인 안내" || fail "T2b: $out / $(cat "$RS/err")"

# T3) stalled → idle·빈 입력창(추천 문구) → 키를 보내지 않음
make_rstub 1 "$_STALL" idle "$TMP/scr-empty.txt"
out="$(_rl)"
[[ "$out" == unknown && "$(_rn 'agent send-keys')" == 0 ]] \
  && pass "T3 빈 입력창 → unknown, Enter 없음" || fail "T3: $out / $(cat "$RS/calls.log")"
{ _rerr 'resolve-launch alpha' && ! _rerr 'Enter 를 누르'; } \
  && pass "T3 안내는 resolve-launch 이고 사람에게 Enter 를 넘기지 않는다" || fail "T3 안내: $(cat "$RS/err")"
{ grep -q '^launch-reason=.*agent_prompt_stalled.*입력창에 인계 문구 없음' "$RS/meta" && _meta 'launch-handoff=uncertain'; } \
  && pass "T3 메타에 오류 코드·판정과 launch-handoff=uncertain" || fail "T3 메타: $(cat "$RS/meta")"

# T3b) visible 화면 조회가 실패하면(출력에 표식이 있어도) 키를 보내지 않음
make_rstub 1 "$_STALL" idle "$TMP/scr-paste.txt" "" 0 0 working 1
out="$(_rl)"
[[ "$out" == unknown && "$(_rn 'agent send-keys')" == 0 ]] && _rerr 'resolve-launch alpha' \
  && pass "T3b 화면 조회 실패 → unknown, Enter 없음" || fail "T3b: $out / $(cat "$RS/calls.log")"

# T4) stalled → 승인 창(blocked) → 키를 보내지 않음
make_rstub 1 "$_STALL" blocked "$TMP/scr-paste.txt"
out="$(_rl)"
[[ "$out" == unknown && "$(_rn 'agent send-keys')" == 0 ]] \
  && pass "T4 승인 창에는 Enter 를 보내지 않음" || fail "T4: $out / $(cat "$RS/calls.log")"

# T5) Enter 뒤 wait 실패 → 다시 읽어도 남음 → unknown, Enter 1회
make_rstub 1 "$_STALL" idle "$TMP/scr-paste.txt" "$TMP/scr-paste.txt" 0 1
out="$(_rl)"
[[ "$out" == unknown ]] && _renter1 alpha \
  && pass "T5 처리 시작 미확인 → unknown, Enter 1회" || fail "T5: $out / $(cat "$RS/calls.log")"

# T6) timeout → Enter 뒤 wait 실패 → 다시 읽으니 비워짐 → ok
make_rstub 1 '{"error":{"code":"timeout","message":"x"}}' idle "$TMP/scr-paste.txt" "$TMP/scr-empty.txt" 0 1
out="$(_rl)"
[[ "$out" == ok && "$(_rn 'agent prompt')" == 1 ]] && _renter1 alpha \
  && pass "T6 timeout 뒤 복구·짧은 턴(입력창 비워짐) → ok" || fail "T6: $out / $(cat "$RS/calls.log") / $(cat "$RS/err")"

# T7) 첫 전달 성공 경로는 agent prompt 전에 상태·화면을 조회하지 않는다
make_rstub 0 "" idle "$TMP/scr-empty.txt"
out="$(_rl)"
[[ "$out" == ok && "$(_rn 'agent get')" == 0 && "$(_rn 'agent read')" == 0 ]] && _meta 'launch-handoff=sent' \
  && pass "T7 첫 전달은 사전 확인 없이 보내고 sent 를 남긴다" || fail "T7: $out / $(cat "$RS/calls.log") / $(cat "$RS/meta")"

# T8) send — 입력창에 남아 있으면 문구를 보내지 않고 Enter 만
make_rstub 0 "" idle "$TMP/scr-paste.txt"
[[ "$(_rd send)" == 0 && "$(_rn 'agent prompt')" == 0 ]] && _renter1 alpha \
  && pass "T8 send: 남은 문구에 Enter 만" || fail "T8: $(cat "$RS/calls.log") / $(cat "$RS/err")"

# T9) send — 세션이 working 이면 아무것도 보내지 않음
make_rstub 0 "" working "$TMP/scr-empty.txt"
[[ "$(_rd send)" == 0 && "$(_rn 'agent prompt')" == 0 && "$(_rn 'agent send-keys')" == 0 ]] \
  && pass "T9 send: working 이면 보내지 않음" || fail "T9: $(cat "$RS/calls.log") / $(cat "$RS/err")"

# T9b) send — idle·빈 입력창이면 지금처럼 보냄(신뢰 승인 뒤 정상 전달)
make_rstub 0 "" idle "$TMP/scr-empty.txt"
[[ "$(_rd send)" == 0 && "$(_rn 'agent prompt')" == 1 ]] \
  && pass "T9b send: idle·빈 입력창이면 인계를 보냄" || fail "T9b: $(cat "$RS/calls.log") / $(cat "$RS/err")"

# T9c) recheck — idle·빈 입력창, 기록에 제출 흔적 → 이미 제출
make_rstub 0 "" idle "$TMP/scr-empty.txt" "" 0 0 working 0 "$TMP/hist-sent.txt"
[[ "$(_rd recheck)" == 0 && "$(_rn 'agent prompt')" == 0 ]] && _rerr '이미 제출됐습니다' \
  && pass "T9c recheck: 기록에 제출 흔적 → 다시 보내지 않고 완료" || fail "T9c: $(cat "$RS/calls.log") / $(cat "$RS/err")"

# T9d) recheck — idle·빈 입력창, 기록에도 없음 → 2, 사람 안내, 재실행 안내 없음
make_rstub 0 "" idle "$TMP/scr-empty.txt"
[[ "$(_rd recheck)" == 2 && "$(_rn 'agent prompt')" == 0 ]] && _rerr 'alpha 탭 화면에서' && ! _rerr 'resolve-launch alpha' \
  && pass "T9d recheck: 확인 못 하면 보내지 않고 탭 확인을 사람에게 넘김" || fail "T9d: $(cat "$RS/calls.log") / $(cat "$RS/err")"

# A6) 대기 안내 줄에 slug 와 상한이 나온다
make_stub 0 0 0 '' "$(_pj working)"
err="$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md "" 2>&1 >/dev/null)"
[[ "$err" == *"세션 기동 대기: alpha"*"최대 65초"* && "$err" == *"시작 프롬프트 처리 확인: alpha"*"최대 20초"* ]] \
  && pass "대기 안내 줄에 slug 와 상한이 나온다" || fail "A6 대기 안내: $err"

# A7) 범위 밖 대기 값은 경고 후 기본값
make_stub 0 0 0 '' "$(_pj working)"
err="$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_LAUNCH_START_TIMEOUT=abc RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md "" 2>&1 >/dev/null)"
[[ "$(grep '^agent start' "$STUB/calls.log")" == *"--timeout 60000"* && "$err" == *"RD_LAUNCH_START_TIMEOUT=abc"*"기본값 60초"* ]] \
  && pass "범위 밖 RD_LAUNCH_START_TIMEOUT 은 경고 후 기본값 60초" || fail "A7 start 값: $err / $(grep '^agent start' "$STUB/calls.log")"
make_stub 0 0 0 '' "$(_pj working)"
err="$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_LAUNCH_PROMPT_TIMEOUT=5 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md "" 2>&1 >/dev/null)"
[[ "$(_calls)" == *"--timeout 15000"* && "$err" == *"RD_LAUNCH_PROMPT_TIMEOUT=5"*"기본값 15초"* ]] \
  && pass "하한 아래 RD_LAUNCH_PROMPT_TIMEOUT=5 는 경고 후 기본값 15초" || fail "A7 prompt 값: $err / $(_calls)"
export RD_LAUNCH_PROMPT_TIMEOUT=300   # A1~A7 이 끝났으므로 다시 푼다

# 5a) tab create 자체가 실패하면 ok 가 아니다 (agent start·prompt 는 아예 호출되지 않아야 한다)
make_stub 1 0 0
out="$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md 2>/dev/null)"
[[ "$out" == "failed" ]] && pass "tab create 실패는 failed(ok 아님)" || fail "tab create 실패 판정: $out"
if grep -q '^tab create' "$STUB/calls.log" && ! grep -q '^agent start' "$STUB/calls.log"; then
  pass "tab create 실패 시 agent start 를 호출하지 않는다"
else
  fail "tab create 실패 후에도 agent start 가 호출됨"
fi

# 5b) 기동 경로가 cwd·env·label 을 tab create 인자로 직접 전달한다 (send-text 로 타이핑해
#     넣지 않는다 — 그 방식은 셸 준비 시점과 경합한다). **label 에 slug 를 싣는 것이
#     식별의 근거다** — herdr agents 패널이 행마다 그 tab 의 label 을 보여준다(실측).
make_stub 0 0 0
: "$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md 2>/dev/null)"
create_call="$(grep '^tab create' "$STUB/calls.log" || true)"
[[ "$create_call" == *"--cwd /tmp/wt"* && "$create_call" == *"--env RD_CHILD_SESSION=1"* ]] \
  && pass "tab create 인자에 --cwd·--env 가 담긴다" || fail "cwd·env 전달: $create_call"
[[ "$create_call" == *"--label alpha"* ]] \
  && pass "tab label 에 작업 slug 가 담긴다(목록 식별)" || fail "label 전달: $create_call"
grep -q 'send-text' "$STUB/calls.log" \
  && fail "send-text 경로가 남아 있다(경합 원인)" \
  || pass "send-text 를 호출하지 않는다"

# 5c) herdr 에이전트 이름은 1~32자다(실측). normalize_slug 는 60자까지 허용하므로 그 사이
#     구간을 줄이지 않으면 정상 착수가 기동 실패로 떨어진다. 전체 slug 는 label 이 지킨다.
make_stub 0 0 0
long_slug="aaaaaaaaaa-bbbbbbbbbb-cccccccccc-dddddddddd"   # 43자
: "$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt "$long_slug" REQUEST.md 2>/dev/null)"
start_call="$(grep '^agent start' "$STUB/calls.log" || true)"
started_name="$(printf '%s' "$start_call" | awk '{print $3}')"
[[ -n "$started_name" && "${#started_name}" -le 32 ]] \
  && pass "긴 slug 의 에이전트 이름을 32자 이하로 줄인다" || fail "이름 길이: [${started_name}] ${#started_name}자"
create_call="$(grep '^tab create' "$STUB/calls.log" || true)"
[[ "$create_call" == *"--label $long_slug"* ]] \
  && pass "이름을 줄여도 tab label 에는 전체 slug 가 남는다" || fail "긴 slug label: $create_call"

# 5d) 인계 전달 — 인계 파일이 있을 때만 문구에 확정 결정 줄이 실린다 (여러 줄 문구라
#     calls.log 전체를 본다)
mkdir -p "$TMP/wt/rd-workflow-workspace/.lifecycle"
_hf="$TMP/wt/rd-workflow-workspace/.lifecycle/handoff.md"
make_stub 0 0 0
PATH="$STUB:$PATH" HERDR_ENV=1 session_handoff_deliver alpha "$TMP/wt" "$TMP/wt/REQUEST.md" || true
grep -q '확정 결정' "$STUB/calls.log" \
  && fail "인계 파일 없으면 확정 결정 줄 없음" || pass "인계 파일 없으면 확정 결정 줄 없음"
make_stub 0 0 0
: > "$_hf"
PATH="$STUB:$PATH" HERDR_ENV=1 session_handoff_deliver alpha "$TMP/wt" "$TMP/wt/REQUEST.md" || true
grep -qF "확정 결정: $_hf" "$STUB/calls.log" \
  && pass "deliver 문구에 인계 경로" || fail "deliver 문구에 인계 경로: $(cat "$STUB/calls.log")"
rm -f "$_hf"

# 5e) autopilot 줄 — 5번째 인자가 autopilot 일 때만 끝 줄 바로 앞에 실린다. deliver 는
#     driver check 가 0 일 때만 그 인자를 채운다
_at="$(session_handoff_text a /r /w "" autopilot)"
_last="${_at##*$'\n'}"; _rest="${_at%$'\n'*}"; _prev="${_rest##*$'\n'}"
[[ "$_prev" == "autopilot: 이 작업은 autopilot 으로 진행합니다."* && "$_last" == "이 작업을 이어서 진행해 주십시오." ]] \
  && pass "5인자 autopilot 은 끝 줄 앞에 autopilot 줄을 더한다" || fail "5인자 autopilot 줄 위치: $_at"
mkdir -p "$TMP/wt5/rd-workflow/scripts"
printf '#!/usr/bin/env bash\nexit 0\n' > "$TMP/wt5/rd-workflow/scripts/autopilot_driver.sh"
make_stub 0 0 0
PATH="$STUB:$PATH" HERDR_ENV=1 session_handoff_deliver alpha "$TMP/wt5" "$TMP/wt5/REQUEST.md" 2>/dev/null || true
grep -qF 'autopilot: 이 작업은' "$STUB/calls.log" \
  && pass "driver check 0 이면 deliver 문구에 autopilot 줄" || fail "deliver autopilot 줄 없음: $(cat "$STUB/calls.log")"
printf '#!/usr/bin/env bash\nexit 1\n' > "$TMP/wt5/rd-workflow/scripts/autopilot_driver.sh"
make_stub 0 0 0
PATH="$STUB:$PATH" HERDR_ENV=1 session_handoff_deliver alpha "$TMP/wt5" "$TMP/wt5/REQUEST.md" 2>/dev/null || true
grep -qF 'autopilot: 이 작업은' "$STUB/calls.log" \
  && fail "driver check 1 인데 autopilot 줄이 있음" || pass "driver check 1 이면 deliver 문구에 autopilot 줄 없음"

# 6) 조회 실패는 unknown 이다 (세션 부재로 단정하지 않는다)
cat > "$STUB/herdr" <<'STUBEOF'
#!/usr/bin/env bash
[[ "$1 $2" == "agent get" ]] && exit 3
echo '{"result":{"pane":{"id":"wX:p9"}}}'
STUBEOF
chmod +x "$STUB/herdr"
out="$(PATH="$STUB:$PATH" HERDR_ENV=1 session_probe alpha 2>/dev/null)"
[[ "$out" == "unknown" ]] && pass "조회 실패는 unknown" || fail "조회 실패 판정: $out"

# 7) 무응답은 유한 시간 안에 unknown 으로 끝난다 (이 머신에 timeout 명령이 없다)
cat > "$STUB/herdr" <<'STUBEOF'
#!/usr/bin/env bash
exec sleep 30
STUBEOF
chmod +x "$STUB/herdr"
# 판정 기준은 「대역의 30초를 다 기다리지 않았다」 이다. 상한 2초에 10초 기준을 두면 부하에서 간헐 FAIL 했다.
# 대역 대기보다 넉넉히 짧은 25초로 본다(정상 경로는 약 2초라 시간 비용은 늘지 않는다).
start=$SECONDS
out="$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_LAUNCH_TIMEOUT=2 session_probe alpha 2>/dev/null)"
elapsed=$((SECONDS-start))
[[ "$out" == "unknown" && "$elapsed" -lt 25 ]] \
  && pass "무응답이 유한 시간 안에 unknown 으로 끝난다" || fail "타임아웃: $out/${elapsed}s"

# 8) 살아 있는 세션이 다른 작업을 맡고 있으면 대상 불일치로 본다
cat > "$STUB/herdr" <<'STUBEOF'
#!/usr/bin/env bash
[[ "$1 $2" == "agent get" ]] && { echo '{"result":{"agent":{"cwd":"/other/wt"},"type":"agent_info"}}'; exit 0; }
STUBEOF
chmod +x "$STUB/herdr"
out="$(PATH="$STUB:$PATH" HERDR_ENV=1 session_probe alpha /tmp/wt 2>/dev/null)"
[[ "$out" == "dead" ]] && pass "대상 불일치 세션은 dead 다(다른 작업의 세션)" || fail "대상 불일치: $out"

# 13) resolve-launch 의 alive 확정도 호출 세션 거취(멈춤) 문구를 낸다.
TMP_RL="$(mktemp -d)" || { echo "test_session_launch.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMP_RL" && -d "$TMP_RL" ]] || { echo "test_session_launch.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
TMP_RL2="$(mktemp -d)" || { echo "test_session_launch.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMP_RL2" && -d "$TMP_RL2" ]] || { echo "test_session_launch.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
TMP_RL="$(cd -P "$TMP_RL" && pwd -P)"
TMP_RL2="$(cd -P "$TMP_RL2" && pwd -P)"
git -C "$TMP_RL" init -q
git -C "$TMP_RL2" init -q
mkdir -p "$TMP_RL/rd-workflow-workspace/.lifecycle" "$TMP_RL2/rd-workflow-workspace/.lifecycle"

if (
  cd "$TMP_RL" || exit 1
  export project_root="$TMP_RL"
  source "$SCRIPT_DIR/../_task_common.sh" || exit 1
  _common="$(git -C "$project_root" rev-parse --path-format=absolute --git-common-dir)"
  [[ "$_common" == "$TMP_RL/.git" ]] || { echo "project_root 격리 실패: $_common" >&2; exit 1; }
  tasks_index_upsert rl-alpha launch=unknown worktree-path="$TMP_RL"
); then
  pass "alive 테스트가 쓰기 직전 격리를 같은 실행 안에서 검증하고 임시 repo1 에만 쓴다"
else
  fail "project_root 주입/격리 검증 실패 — repo1 쓰기 서브셸이 비정상 종료"
fi

if (
  cd "$TMP_RL2" || exit 1
  export project_root="$TMP_RL2"
  source "$SCRIPT_DIR/../_task_common.sh" || exit 1
  tasks_index_upsert rl-beta launch=unknown worktree-path="$TMP_RL2"
); then
  :
else
  fail "repo2 fixture 준비 서브셸이 비정상 종료(rl-beta 심기 실패)"
fi
_pos="$(
  cd "$TMP_RL2" || exit 1
  export project_root="$TMP_RL2"
  source "$SCRIPT_DIR/../_task_common.sh" || exit 1
  tasks_index_get rl-beta launch 2>/dev/null
)"
[[ "$_pos" == "unknown" ]] \
  && pass "repo2 fixture 가 정상 기록됐다(rl-beta=unknown)" \
  || fail "repo2 fixture 준비 실패 — rl-beta 를 못 읽음: $_pos"

_leak="$(
  cd "$TMP_RL" || exit 1
  export project_root="$TMP_RL"
  source "$SCRIPT_DIR/../_task_common.sh" || exit 1
  tasks_index_get rl-beta launch 2>/dev/null || true
)"
[[ -z "$_leak" ]] \
  && pass "repo2 에 심은 행이 repo1 색인으로 새지 않는다(대상 격리 확인)" \
  || fail "repo 간 색인이 섞였다 — repo1 에서 rl-beta 조회됨: $_leak"

cat > "$STUB/herdr" <<'STUBEOF'
#!/usr/bin/env bash
case "$1 $2" in
  "agent get") echo '{"result":{"agent":{"cwd":"'"$PWD"'"},"type":"agent_info"}}' ;;
  "agent prompt") exit 0 ;;
esac
STUBEOF
chmod +x "$STUB/herdr"
rl_out="$(cd "$TMP_RL" && PATH="$STUB:$PATH" HERDR_ENV=1 project_root="$TMP_RL" bash -c '
  source "'"$SCRIPT_DIR"'/../_task_common.sh" || exit 1
  _common="$(git -C "$project_root" rev-parse --path-format=absolute --git-common-dir)"
  [[ "$_common" == "'"$TMP_RL"'/.git" ]] || { echo "project_root 격리 실패: $_common" >&2; exit 1; }
  task_resolve_launch rl-alpha
' 2>&1)" || true
[[ "$rl_out" == *"멈춥니다"* ]] \
  && pass "resolve-launch(alive 확정)가 호출 세션 거취(멈춤) 문구를 출력한다" \
  || fail "resolve-launch alive 출력에 거취 문구 없음: $rl_out"
# 13-1) agent prompt 가 실패하면 수동 안내 문구에도 인계 파일 경로가 실린다
cat > "$STUB/herdr" <<'STUBEOF'
#!/usr/bin/env bash
case "$1 $2" in
  "agent get") echo '{"result":{"agent":{"cwd":"'"$PWD"'"},"type":"agent_info"}}' ;;
  "agent prompt") exit 1 ;;
esac
STUBEOF
chmod +x "$STUB/herdr"
: > "$TMP_RL/rd-workflow-workspace/.lifecycle/handoff.md"
# 앞 확정으로 launch=ok 가 됐으므로 다시 unknown 으로 되돌린다
(cd "$TMP_RL" && project_root="$TMP_RL" bash -c 'source "'"$SCRIPT_DIR"'/../_task_common.sh" && tasks_index_upsert rl-alpha launch=unknown launch-handoff=unsent') \
  || fail "13-1 fixture 되돌리기 실패"
rl_out="$(cd "$TMP_RL" && PATH="$STUB:$PATH" HERDR_ENV=1 project_root="$TMP_RL" bash -c '
  source "'"$SCRIPT_DIR"'/../_task_common.sh" || exit 1
  task_resolve_launch rl-alpha
' 2>&1)" || true
[[ "$rl_out" == *"$TMP_RL/rd-workflow-workspace/.lifecycle/handoff.md"* ]] \
  && pass "resolve-launch 수동 문구에 인계 경로" || fail "resolve-launch 수동 문구에 인계 경로: $rl_out"
# 13-2) stalled 판정도 resolve-launch 경로가 그대로 공유한다 (agent get 은 alive)
cat > "$STUB/herdr" <<'STUBEOF'
#!/usr/bin/env bash
case "$1 $2" in
  "agent get") echo '{"result":{"agent":{"cwd":"'"$PWD"'"},"type":"agent_info"}}' ;;
  "agent prompt") echo '{"error":{"code":"agent_prompt_stalled","message":"x"}}' >&2; exit 1 ;;
esac
STUBEOF
chmod +x "$STUB/herdr"
(cd "$TMP_RL" && project_root="$TMP_RL" bash -c 'source "'"$SCRIPT_DIR"'/../_task_common.sh" && tasks_index_upsert rl-alpha launch=unknown launch-handoff=unsent "launch-reason=테스트 사유 rc=1"') \
  || fail "13-2 fixture 되돌리기 실패"
rl_out="$(cd "$TMP_RL" && PATH="$STUB:$PATH" HERDR_ENV=1 project_root="$TMP_RL" bash -c '
  source "'"$SCRIPT_DIR"'/../_task_common.sh" || exit 1
  task_resolve_launch rl-alpha
  tasks_index_get rl-alpha launch
' 2>&1)" || true
# T10 — 기동 사유를 먼저 보이고, ok 로 확정한 뒤의 실패는 재실행이 아니라 탭에서 할 일을 안내한다(리뷰 턴 002 F2).
[[ "$rl_out" == *"자동 복구로 확인하지 못했습니다 — rl-alpha 탭 화면에서"* && "${rl_out##*$'\n'}" == "ok" ]] \
  && pass "resolve-launch: stalled → launch=ok 유지 + 탭 화면 확인 안내" || fail "13-2 stalled 공유: $rl_out"
[[ "$rl_out" == *"기동 때 기록한 사유 — 테스트 사유 rc=1"* ]] \
  && pass "resolve-launch: 색인의 기동 사유를 보인다" || fail "13-2 사유 표시 없음: $rl_out"
[[ "$rl_out" != *"rd task resolve-launch rl-alpha"* ]] \
  && pass "resolve-launch: 확정 뒤 실패에 실행할 수 없는 재실행 명령을 안내하지 않는다" || fail "13-2 재실행 안내: $rl_out"
[[ "$rl_out" == *"입력창이 비어 있고 작업도 없을 때만 아래 문구를 붙여 넣으십시오"* && "$rl_out" != *"직접 지시해 주십시오"* ]] \
  && pass "resolve-launch: 제출 여부를 모르면 직접 지시를 권하지 않고 조건부 붙여 넣기만 안내한다" || fail "13-2 무조건 직접 지시 안내: $rl_out"
# 13-3) 보내지 않았음이 확실하면(agent_blocked) 직접 지시 안내 + 수동 문구에 autopilot 줄(표식 check 0)
cat > "$STUB/herdr" <<'STUBEOF'
#!/usr/bin/env bash
case "$1 $2" in
  "agent get") echo '{"result":{"agent":{"cwd":"'"$PWD"'"},"type":"agent_info"}}' ;;
  "agent prompt") echo '{"error":{"code":"agent_blocked","message":"x"}}' >&2; exit 1 ;;
esac
STUBEOF
chmod +x "$STUB/herdr"
mkdir -p "$TMP_RL/rd-workflow/scripts"
printf '#!/usr/bin/env bash\nexit 0\n' > "$TMP_RL/rd-workflow/scripts/autopilot_driver.sh"
(cd "$TMP_RL" && project_root="$TMP_RL" bash -c 'source "'"$SCRIPT_DIR"'/../_task_common.sh" && tasks_index_upsert rl-alpha launch=unknown launch-handoff=unsent') \
  || fail "13-3 fixture 되돌리기 실패"
rl_out="$(cd "$TMP_RL" && PATH="$STUB:$PATH" HERDR_ENV=1 project_root="$TMP_RL" bash -c '
  source "'"$SCRIPT_DIR"'/../_task_common.sh" || exit 1
  task_resolve_launch rl-alpha
' 2>&1)" || true
[[ "$rl_out" == *"직접 지시해 주십시오"* && "$rl_out" != *"이미 입력됐을 수 있습니다"* ]] \
  && pass "resolve-launch: 보내지 않았음이 확실하면 직접 지시를 안내한다" || fail "13-3 agent_blocked 안내: $rl_out"
# T10d — resolve-launch 안의 agent_blocked 는 재실행이 아니라 탭에서 승인한 뒤 붙여 넣기를 안내한다(리뷰 턴 004 F2).
[[ "$rl_out" == *"rl-alpha 탭에서 승인한 뒤 아래 인계 문구를 붙여 넣으십시오"* && "$rl_out" != *"rd task resolve-launch rl-alpha"* ]] \
  && pass "resolve-launch: agent_blocked 는 재실행 명령 없이 탭 승인 뒤 붙여 넣기를 안내한다" || fail "13-3 agent_blocked 재실행 안내: $rl_out"
[[ "$rl_out" == *"autopilot: 이 작업은 autopilot 으로 진행합니다."* ]] \
  && pass "resolve-launch 수동 문구에 autopilot 줄(표식 check 0)" || fail "13-3 수동 문구 autopilot 줄 없음: $rl_out"
printf '#!/usr/bin/env bash\nexit 1\n' > "$TMP_RL/rd-workflow/scripts/autopilot_driver.sh"
(cd "$TMP_RL" && project_root="$TMP_RL" bash -c 'source "'"$SCRIPT_DIR"'/../_task_common.sh" && tasks_index_upsert rl-alpha launch=unknown launch-handoff=unsent') \
  || fail "13-3 fixture 되돌리기 실패(2)"
rl_out="$(cd "$TMP_RL" && PATH="$STUB:$PATH" HERDR_ENV=1 project_root="$TMP_RL" bash -c '
  source "'"$SCRIPT_DIR"'/../_task_common.sh" || exit 1
  task_resolve_launch rl-alpha
' 2>&1)" || true
[[ "$rl_out" != *"autopilot: 이 작업은"* ]] \
  && pass "resolve-launch 수동 문구에 autopilot 줄 없음(표식 check 1)" || fail "13-3 check 1 인데 autopilot 줄: $rl_out"

# T10b·T10c·T10e) resolve-launch 의 재전달 모드 선택 — A8 의 가짜 herdr(make_rstub)를 쓴다.
_rl_fix() { (cd "$TMP_RL" && project_root="$TMP_RL" bash -c 'source "'"$SCRIPT_DIR"'/../_task_common.sh" && tasks_index_upsert rl-alpha "$@"' _ "$@") || fail "T10 fixture 실패: $*"; }
_rl_run() {
  (cd "$TMP_RL" && RS_CWD="$TMP_RL" PATH="$RS:$PATH" HERDR_ENV=1 project_root="$TMP_RL" bash -c '
    source "'"$SCRIPT_DIR"'/../_task_common.sh" || exit 1
    task_resolve_launch rl-alpha
    printf "INDEX %s %s\n" "$(tasks_index_get rl-alpha launch)" "$(tasks_index_get rl-alpha launch-handoff)"
  ' 2>&1) || true
}
# T10b — 제출 여부를 몰랐던 행(uncertain): idle·빈 입력창·기록 없음이면 보내지 않는다.
make_rstub 0 "" idle "$TMP/scr-empty.txt"
_rl_fix launch=unknown launch-handoff=uncertain
rl_out="$(_rl_run)"
[[ "$(_rn 'agent prompt')" == 0 && "$rl_out" == *"INDEX ok uncertain"* ]] \
  && pass "T10b resolve-launch: uncertain 행은 인계를 다시 보내지 않는다" || fail "T10b: $rl_out / $(cat "$RS/calls.log")"
# T10f — 결함 보고의 경로: 기동 때 제출을 확인하지 못한 행(uncertain)의 입력창에 문구가 남아 있으면
#   resolve-launch 가 문구를 다시 보내지 않고 Enter 만 한 번 보낸다(final diff review 턴 002 F1).
make_rstub 0 "" idle "$TMP/scr-paste.txt" "$TMP/scr-empty.txt"
_rl_fix launch=unknown launch-handoff=uncertain
rl_out="$(_rl_run)"
_renter1 rl-alpha && [[ "$(_rn 'agent prompt')" == 0 && "$rl_out" == *"Enter 로 제출했습니다"* \
  && "$rl_out" == *"인계를 전달했습니다"* && "$rl_out" == *"INDEX ok uncertain"* ]] \
  && pass "T10f resolve-launch: uncertain 행의 남은 문구에 Enter 만 보내 제출한다" || fail "T10f: $rl_out / $(cat "$RS/calls.log")"
# T10c — 결과 기록 전에 멈춘 행(launching, 예약 pid 없음)에 남은 unsent 는 믿지 않는다.
{ printf '❯ 작업(FR): rl-alpha\n  REQUEST: /r\n'; cat "$TMP/scr-empty.txt"; } > "$TMP/hist-sent-rl.txt"
make_rstub 0 "" idle "$TMP/scr-empty.txt" "" 0 0 working 0 "$TMP/hist-sent-rl.txt"
_rl_fix launch=launching launch-handoff=unsent launch-token=t-999999999
rl_out="$(_rl_run)"
[[ "$(_rn 'agent prompt')" == 0 && "$rl_out" == *"이미 제출됐습니다"* ]] \
  && pass "T10c resolve-launch: launching 행은 확인만 하고 기록의 제출 흔적을 받아들인다" || fail "T10c: $rl_out / $(cat "$RS/calls.log")"
# T10e — 신뢰 승인 뒤(unsent): 인계를 보내고, 보내는 순간의 색인은 ok·uncertain 이다(리뷰 턴 006 F6·008 F8).
make_rstub 0 "" idle "$TMP/scr-empty.txt"
cat > "$RS/hook.sh" <<HOOKEOF
#!/usr/bin/env bash
cd "$TMP_RL" && project_root="$TMP_RL" bash -c 'source "$SCRIPT_DIR/../_task_common.sh" && printf "%s %s" "\$(tasks_index_get rl-alpha launch)" "\$(tasks_index_get rl-alpha launch-handoff)"' > "$RS/at-prompt"
HOOKEOF
chmod +x "$RS/hook.sh"
_rl_fix launch=unknown launch-handoff=unsent
rl_out="$(RS_PROMPT_HOOK="$RS/hook.sh" _rl_run)"
[[ "$(_rn 'agent prompt')" == 1 && "$rl_out" == *"인계를 전달했습니다"* ]] \
  && pass "T10e resolve-launch: unsent 행은 인계를 보낸다" || fail "T10e: $rl_out / $(cat "$RS/calls.log")"
[[ "$(cat "$RS/at-prompt" 2>/dev/null)" == "ok uncertain" ]] \
  && pass "T10e 인계를 보내는 순간 색인은 ok·uncertain 이다" || fail "T10e 보낼 때 색인: $(cat "$RS/at-prompt" 2>/dev/null)"
rm -rf "$TMP_RL" "$TMP_RL2"

# 13-4) resolve-launch 의 failed 갈래 — 손으로 띄운 세션(이름이 slug 가 아님)을 cwd 관측으로 확정한다.
#   관측 경계(herdr·ps·lsof)를 stub 으로 고정해 이 맥의 실제 herdr·claude 프로세스를 보지 않는다.
RF="$TMP/rf-repo"; mkdir -p "$RF"; RF="$(cd -P "$RF" && pwd -P)"
git -C "$RF" init -q
mkdir -p "$RF/rd-workflow-workspace/.lifecycle"
RF_BIN="$TMP/rf-bin"; mkdir -p "$RF_BIN"
cat > "$RF_BIN/herdr" <<STUBEOF
#!/usr/bin/env bash
case "\$1 \$2" in
  "agent get") echo '{"error":{"code":"agent_not_found","message":"x"}}' >&2; exit 1 ;;
  "agent list") cat "$RF_BIN/list.data" ;;
  "agent prompt") printf '%s\n' "\$*" >> "$RF_BIN/prompt.log"; exit 0 ;;
esac
STUBEOF
printf '#!/usr/bin/env bash\ncat "%s/ps.data"\n' "$RF_BIN" > "$RF_BIN/ps"
printf '#!/usr/bin/env bash\ncat "%s/lsof.data"\n' "$RF_BIN" > "$RF_BIN/lsof"
chmod +x "$RF_BIN/herdr" "$RF_BIN/ps" "$RF_BIN/lsof"
# rf_case <agent-list-json> <ps 출력> <lsof 출력> — 관측 데이터와 색인(launch=failed)을 초기화한다
rf_case() {
  printf '%s\n' "$1" > "$RF_BIN/list.data"
  printf '%s' "$2" > "$RF_BIN/ps.data"
  printf '%s' "$3" > "$RF_BIN/lsof.data"
  : > "$RF_BIN/prompt.log"
  (cd "$RF" && project_root="$RF" bash -c 'source "'"$SCRIPT_DIR"'/../_task_common.sh" && tasks_index_upsert rf-x launch=failed launch-backend=herdr worktree-path="'"$RF"'"') \
    || fail "13-4 fixture 준비 실패"
}
# rf_run <env 인자...> -- <resolve-launch 추가 인자...> — 출력 끝 두 줄은 rc=<n> 과 색인 launch 값
rf_run() {
  local envs=() args=()
  while [[ $# -gt 0 && "$1" != "--" ]]; do envs+=("$1"); shift; done
  [[ $# -gt 0 ]] && shift
  args=("$@")
  (cd "$RF" && env ${envs[@]+"${envs[@]}"} PATH="$RF_BIN:$PATH" project_root="$RF" bash -c '
    source "'"$SCRIPT_DIR"'/../_task_common.sh" || exit 9
    task_resolve_launch rf-x "$@"; echo "rc=$?"
    tasks_index_get rf-x launch
  ' _ ${args[@]+"${args[@]}"} 2>&1) || true
}
rf_case '{"result":{"agents":[{"cwd":"'"$RF"'"}]}}' '' ''
rf_out="$(rf_run -u HC_TERMINAL_ID HERDR_ENV=1 --)"
[[ "$rf_out" == *$'\nrc=0\nok' && "$rf_out" == *"launch=ok 로 확정"* && ! -s "$RF_BIN/prompt.log" ]] \
  && pass "resolve-launch failed: herdr 에이전트 cwd 로 살아 있으면 ok" \
  || fail "resolve-launch failed: herdr 에이전트 cwd 로 살아 있으면 ok: $rf_out / prompt=$(cat "$RF_BIN/prompt.log")"
rf_case '{"result":{"agents":[]}}' $'4242 claude\n' "p4242"$'\n'"n$RF"$'\n'
rf_out="$(rf_run -u HERDR_ENV -u HC_TERMINAL_ID --)"
[[ "$rf_out" == *$'\nrc=0\nok' && "$rf_out" == *"claude·codex 프로세스 cwd 일치"* ]] \
  && pass "resolve-launch failed: herdr 밖에서 claude 프로세스 cwd 로 살아 있으면 ok" \
  || fail "resolve-launch failed: herdr 밖에서 claude 프로세스 cwd 로 살아 있으면 ok: $rf_out"
rf_case '{"result":{"agents":[]}}' '' ''
rf_out="$(rf_run -u HC_TERMINAL_ID HERDR_ENV=1 --)"
[[ "$rf_out" == *$'\nrc=1\nfailed' && "$rf_out" == *"failed 를 유지"* && "$rf_out" == *"수동 기동: cd "* ]] \
  && pass "resolve-launch failed: 확인 못하면 failed 유지" \
  || fail "resolve-launch failed: 확인 못하면 failed 유지: $rf_out"
rf_case '{"result":{"agents":[{"cwd":"'"$RF"'"}]}}' '' ''
rf_out="$(rf_run -u HC_TERMINAL_ID HERDR_ENV=1 -- --assume-ended)"
[[ "$rf_out" == *$'\nrc=1\nfailed' && "$rf_out" == *"이미 기동 실패(failed)"* ]] \
  && pass "resolve-launch failed --assume-ended 거부" \
  || fail "resolve-launch failed --assume-ended 거부: $rf_out"

# 14) 모델 값 판정 — 별칭·구체 id 는 허용, 형식 밖 값은 anchored 검증으로 거부한다 (ms_classify claude model)
_cm() { ms_classify claude model "$1"; }
[[ "$(_cm opus)" == alias ]] && pass "별칭 opus 허용" || fail "별칭 opus 거부됨"
[[ "$(_cm claude-sonnet-5)" == pinned ]] && pass "구체 id 허용" || fail "구체 id 거부됨"
[[ "$(_cm not-a-model)" == invalid ]] && pass "허용 범위 밖 값 거부" || fail "허용 범위 밖 값이 통과함"
[[ "$(_cm 'claude-x invalid value')" == invalid ]] && pass "공백 섞인 값 거부" || fail "공백 섞인 값이 통과함(F5 재발)"
[[ "$(_cm 'claude-x/garbage')" == invalid ]] && pass "슬래시 섞인 값 거부" || fail "슬래시 섞인 값이 통과함(F5 재발)"
[[ "$(_cm 'fable-')" == invalid ]] && pass "빈 접미부 거부" || fail "빈 접미부(fable-)가 통과함(F5 재발)"

# ---- 작업 세션 선택 하네스 (spec 2026-11-22-1010 D4~D8) ----
# 설정 루트(호출 체크아웃)는 $ROOT, 대상 worktree 는 $TMP/wt 로 따로 둔다. 가짜 claude 는 PATH 앞에 둔다.
ROOT="$TMP/root"; mkdir -p "$ROOT/rd-workflow/config" "$TMP/home"
RCFG="$ROOT/rd-workflow/config"
CB="$TMP/cb"; CB_OK="$CB/ok"; CB_NOEFF="$CB/noeff"; CB_SLOW="$CB/slow"; mkdir -p "$CB_OK" "$CB_NOEFF" "$CB_SLOW"
for _cbn in ok noeff slow; do : > "$CB/$_cbn.log"; done
cat > "$CB_OK/claude" <<STUBEOF
#!/usr/bin/env bash
echo "\$*" >> "$CB/ok.log"
if [[ "\${1-}" == --help ]]; then echo "  --model <model>  Model"; echo "  --effort <level>  Effort level"; fi
exit 0
STUBEOF
cat > "$CB_NOEFF/claude" <<STUBEOF
#!/usr/bin/env bash
echo "\$*" >> "$CB/noeff.log"
if [[ "\${1-}" == --help ]]; then echo "  --model <model>  Model"; fi
exit 0
STUBEOF
cat > "$CB_SLOW/claude" <<STUBEOF
#!/usr/bin/env bash
echo "\$*" >> "$CB/slow.log"
sleep 5
if [[ "\${1-}" == --help ]]; then echo "  --model <model>"; echo "  --effort <level>"; fi
exit 0
STUBEOF
chmod +x "$CB_OK/claude" "$CB_NOEFF/claude" "$CB_SLOW/claude"

_base_env() {
  export RD_SESSION_MODEL= RD_SESSION_EFFORT= RD_MODELS_CONFIG= CLAUDE_CODE_SESSION_ID= CLAUDE_CONFIG_DIR=
  export HOME="$TMP/home" project_root="$ROOT" PATH="$CB_OK:$PATH"
}
_run() {  # _run [VAR=값 ...] -- <명령...> — 기본 환경(설정·세션 변수 비움) 위에서 서브셸로 실행한다
  ( _base_env
    while [[ "$1" != "--" ]]; do export "$1"; shift; done
    shift
    "$@" )
}
_sel_core() {
  session_launch_selection 2>"$TMP/sl.err"
  printf '%s|%s|%s|%s' "$SL_MODEL" "$SL_EFFORT" "$SL_MODEL_LABEL" "$SL_EFFORT_LABEL"
}
_sel() { _run "$@" -- _sel_core; }   # _sel [VAR=값 ...] → "모델|effort|모델 표기|effort 표기"
_cd_and() { cd "$1"; shift; "$@"; }
_split() { IFS='|' read -r S_M S_E S_ML S_EL <<<"$1" || true; }
_mj() { printf '%s' "$1" > "$RCFG/models.json"; }
_legacy() { printf '%s' "$1" > "$RCFG/model-strategy.json"; }
_cfg_clear() { rm -f "$RCFG/models.json" "$RCFG/model-strategy.json"; }
sl_err_has() { [[ "$(cat "$TMP/sl.err")" == *"$2"* ]] && pass "$1" || fail "$1: stderr=[$(cat "$TMP/sl.err")]"; }
sl_err_lacks() { [[ "$(cat "$TMP/sl.err")" != *"$2"* ]] && pass "$1" || fail "$1: stderr=[$(cat "$TMP/sl.err")]"; }
LEG="model-strategy.json(옛 키)"; UNSET_L="미지정 — CLI 기본값"; INH="현재 세션 상속"

# 15) 모델 우선순위 — env > models.json > 세션 상속 > 미지정, 무효·default 는 상속하지 않는다. 옛 키는 읽지 않는다(AC3)
_cfg_clear
_legacy '{"version": 1, "subagent": "sonnet", "session_model": "haiku"}'
out="$(_sel)"; _split "$out"
[[ -z "$S_M" && "$S_ML" == "$UNSET_L" ]] && pass "옛 키 session_model 은 적용하지 않는다(미지정)" || fail "옛 키 미적용: $out"
sl_err_has "옛 키가 있으면 옮기라는 경고를 낸다" "session_model 는 읽지 않습니다"
sl_err_has "옮길 칸 안내" "session.claude.model 으로 옮기십시오"
out="$(_sel RD_SESSION_MODEL=opus)"; _split "$out"
[[ "$S_M|$S_ML" == "opus|RD_SESSION_MODEL" ]] && pass "env 값 채택" || fail "env: $out"
out="$(_sel RD_SESSION_MODEL=bogus)"; _split "$out"
[[ -z "$S_M" && "$S_ML" == "$UNSET_L" ]] && pass "env 값이 허용 범위 밖이면 미지정" || fail "env 무효 처리: $out"
_mj '{"session":{"claude":{"model":"opus"}}}'
out="$(_sel)"; _split "$out"
[[ "$S_M|$S_ML" == "opus|models.json" ]] && pass "새 칸(models.json)이 있으면 그 값" || fail "새 칸: $out"
sl_err_has "새 칸 값을 적용해도 값이 남은 옛 키는 옮기라고 경고" "session.claude.model 으로 옮기십시오"

_cfg_clear
out="$(_sel)"; _split "$out"
[[ -z "$S_M" && ! -s "$TMP/sl.err" ]] && pass "설정 파일 없으면 미지정(경고 없음)" || fail "파일 없음 처리: $out err=$(cat "$TMP/sl.err")"

printf '{not valid json' > "$RCFG/models.json"
out="$(_sel)"; _split "$out"
[[ -z "$S_M" && -s "$TMP/sl.err" ]] && pass "손상된 models.json 은 경고 후 미지정" || fail "손상 처리: out=$out err=$(cat "$TMP/sl.err")"
_cfg_clear

# 15b) 세션 상속 — 설정이 없을 때만, transcript 의 마지막 유효 값을 칸마다 따로 집는다
_mk_transcript() {  # <session-id> <줄...> — $TMP/home 아래 가짜 transcript 를 만든다
  local sid="$1"; shift
  local dir="$TMP/home/.claude/projects/p"
  mkdir -p "$dir"
  : > "$dir/$sid.jsonl"
  local l
  for l in "$@"; do printf '%s\n' "$l" >> "$dir/$sid.jsonl"; done
}
_isel() { _sel CLAUDE_CODE_SESSION_ID="$1" "${@:2}"; }   # _isel <세션 id> [VAR=값 ...]
_cfg_clear; rm -rf "$TMP/home/.claude"
_mk_transcript sid-a \
  '{"type":"assistant","message":{"model":"claude-sonnet-5"},"effort":"low"}' \
  '{"type":"user","message":{"role":"user"}}' \
  '{"type":"assistant","message":{"model":"claude-opus-5"},"effort":"medium"}'
out="$(_isel sid-a)"; _split "$out"
[[ "$S_M|$S_ML|$S_E|$S_EL" == "claude-opus-5|$INH|medium|$INH" ]] \
  && pass "설정이 없으면 transcript 의 마지막 모델·effort 를 상속한다" || fail "상속 실패: $out"
out="$(_isel sid-a RD_SESSION_MODEL=haiku)"; _split "$out"
[[ "$S_M|$S_ML" == "haiku|RD_SESSION_MODEL" ]] && pass "env 가 상속보다 우선" || fail "env 우선(상속): $out"
_legacy '{"session_model":"fable"}'
out="$(_isel sid-a)"; _split "$out"
[[ "$S_M|$S_ML" == "claude-opus-5|$INH" ]] && pass "옛 키가 있어도 상속한다(옛 키 미적용, AC3)" || fail "옛 키 상속: $out"
sl_err_has "상속할 때도 옛 키 경고" "session.claude.model 으로 옮기십시오"
_cfg_clear

# `<synthetic>` 은 모든 세션에 1건씩 섞여 있다 — 탈락해야 한다 (T2-2b)
_mk_transcript sid-b '{"type":"assistant","message":{"model":"<synthetic>"}}'
out="$(_isel sid-b)"; _split "$out"
[[ -z "$S_M" && "$S_ML" == "$UNSET_L" ]] && pass "<synthetic> 만 있으면 상속하지 않는다" || fail "<synthetic> 채택됨: $out"
_mk_transcript sid-b2 \
  '{"type":"assistant","message":{"model":"claude-opus-5-5"}}' \
  '{"type":"assistant","message":{"model":"<synthetic>"}}'
out="$(_isel sid-b2)"; _split "$out"
[[ "$S_M" == "claude-opus-5-5" ]] && pass "T2-2b 마지막이 <synthetic> 이면 그 앞의 유효 모델을 쓴다" || fail "T2-2b: $out"

# subagent 행이 섞여 들어와도(방어적) 부모 값을 덮지 않는다
_mk_transcript sid-c \
  '{"type":"assistant","message":{"model":"claude-opus-5"},"effort":"high"}' \
  '{"type":"assistant","isSidechain":true,"message":{"model":"claude-haiku-4-5-20251001"},"effort":"max"}'
out="$(_isel sid-c)"; _split "$out"
[[ "$S_M|$S_E" == "claude-opus-5|high" ]] && pass "T2-4 sidechain 행은 모델·effort 상속 대상에서 제외한다" || fail "sidechain 채택됨: $out"

# 쓰이는 중이라 잘린 마지막 줄은 건너뛰고 그 앞의 유효 값을 쓴다. type 이 assistant 가 아닌 기록은 effort 를 덮지 않는다.
_mk_transcript sid-d \
  '{"type":"assistant","message":{"model":"claude-opus-5"},"effort":"high"}' \
  '{"type":"user","effort":"low"}' \
  '{"type":"assistant","effort":"hi'
out="$(_isel sid-d)"; _split "$out"
[[ "$S_M|$S_E" == "claude-opus-5|high" ]] && pass "T2-4 잘린 마지막 줄은 건너뛰고 user 기록의 effort 는 쓰지 않는다" || fail "잘린 줄·type 처리: $out"
_mk_transcript sid-e '{"type":"assistant","message":{"model":"claude-opus-5"}}'
out="$(_isel sid-e)"; _split "$out"
[[ "$S_M" == "claude-opus-5" && -z "$S_E" && "$S_EL" == "$UNSET_L" ]] \
  && pass "T2-4 effort 필드가 없으면 effort 는 미지정이다(값을 채우지 않는다)" || fail "effort 부재 처리: $out"

out="$(_sel CLAUDE_CODE_SESSION_ID=)"; _split "$out"
[[ -z "$S_M" && -z "$S_E" ]] && pass "세션 식별자가 없으면 상속하지 않는다" || fail "식별자 없음: $out"
out="$(_isel sid-none)"; _split "$out"
[[ -z "$S_M" && -z "$S_E" ]] && pass "transcript 가 없으면 상속하지 않는다" || fail "글롭 0건: $out"
mkdir -p "$TMP/home/.claude/projects/q"
cp "$TMP/home/.claude/projects/p/sid-a.jsonl" "$TMP/home/.claude/projects/q/sid-a.jsonl"
out="$(_isel sid-a)"; _split "$out"
[[ -z "$S_M" && -z "$S_E" ]] && pass "transcript 가 2건이면 상속하지 않는다" || fail "글롭 2건: $out"
rm -f "$TMP/home/.claude/projects/q/sid-a.jsonl"

# T2-2) 상속 모델이 고정 ID 여도 고정 경고를 내지 않고, models.json 은 칸마다 상속을 막는다
_mk_transcript sid-t2 \
  '{"type":"assistant","message":{"model":"claude-sonnet-5-5"},"effort":"low"}' \
  '{"type":"assistant","message":{"model":"claude-opus-5-5"},"effort":"xhigh"}' \
  '{"type":"user","effort":"low"}'
out="$(_isel sid-t2)"; _split "$out"
[[ "$S_M|$S_ML|$S_E|$S_EL" == "claude-opus-5-5|$INH|xhigh|$INH" ]] \
  && pass "T2-2 설정이 없으면 모델·effort 모두 부모를 상속한다(user 기록의 low 에 덮이지 않는다)" || fail "T2-2 상속: $out"
sl_err_lacks "T2-2 상속한 고정 ID 에는 고정 경고가 없다" "고정됨"
_mj '{"session":{"claude":{"model":"sonnet"}}}'
out="$(_isel sid-t2)"; _split "$out"
[[ "$S_M|$S_ML|$S_E|$S_EL" == "sonnet|models.json|xhigh|$INH" ]] \
  && pass "T2-2 모델만 models.json 이면 effort 는 상속한다" || fail "T2-2 칸별 상속: $out"
_cfg_clear

# T2-3) default·무효는 상속하지 않는다
out="$(_isel sid-t2 RD_SESSION_EFFORT=default)"; _split "$out"
[[ -z "$S_E" && "$S_EL" == "default 지정 — CLI 기본값" ]] \
  && pass "T2-3 effort default 는 상속하지 않고 넘기지 않는다" || fail "T2-3 effort default: $out"
out="$(_isel sid-t2 RD_SESSION_MODEL=bogus)"; _split "$out"
[[ -z "$S_M" && "$S_ML" == "$UNSET_L" ]] \
  && pass "T2-3 env 무효 모델은 상속하지 않는다(미지정)" || fail "T2-3 무효 모델: $out"

# T2-5) session·session.claude 를 읽지 못하면 상속하지 않고 미지정 (F6)
_mj '{"session":{"claude":"x"}}'
out="$(_isel sid-t2)"; _split "$out"
[[ -z "$S_M" && "$S_ML" == "$UNSET_L" && -z "$S_E" && "$S_EL" == "$UNSET_L" ]] \
  && pass "T2-5 session.claude 비객체 → transcript 가 있어도 두 칸 모두 상속하지 않음" || fail "T2-5 비객체: $out"
sl_err_has "T2-5 비객체 경고" "session.claude 이 객체가 아닙니다"
_cfg_clear

# 16) 수동 기동 명령에 모델이 반영된다(인자 없이 호출 — 자체 계산 경로)
_mj '{"session":{"claude":{"model":"opus"}}}'
cmd="$(_run -- session_launch_command "$TMP/wt" alpha 2>/dev/null)"
[[ "$cmd" == *"--model opus"* ]] && pass "수동 명령에 --model 반영(자체 계산)" || fail "수동 명령 모델: $cmd"
_cfg_clear
cmd="$(_run -- session_launch_command "$TMP/wt" alpha 2>/dev/null)" || true
[[ "$cmd" != *"--model"* ]] && pass "미지정이면 --model 을 붙이지 않는다" || fail "미지정인데 --model 붙음: $cmd"

# 17) 3번째 인자로 모델을 직접 넘기면 재계산하지 않는다(F3 — 호출자 우선)
cmd="$(_run -- session_launch_command "$TMP/wt" alpha haiku)"
[[ "$cmd" == *"--model haiku"* ]] && pass "3번째 인자로 넘긴 모델을 그대로 쓴다" || fail "인자 전달: $cmd"

# 18) 자동 기동(herdr)도 같은 모델을 agent start 인자에 싣는다
_mj '{"session":{"claude":{"model":"haiku"}}}'
make_stub 0 0 0
: "$(_run PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= -- session_launch "$TMP/wt" alpha REQUEST.md 2>/dev/null)"
start_call="$(grep '^agent start' "$STUB/calls.log" || true)"
[[ "$start_call" == *"-- --model haiku"* ]] \
  && pass "자동 기동 agent start 에 -- --model 반영(자체 계산)" || fail "자동 기동 모델: $start_call"
_cfg_clear

# 19) session_launch 에 모델을 4번째 인자로 직접 넘기면 재계산하지 않는다(F3)
make_stub 0 0 0
: "$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch "$TMP/wt" alpha REQUEST.md opus 2>/dev/null)"
start_call="$(grep '^agent start' "$STUB/calls.log" || true)"
[[ "$start_call" == *"-- --model opus"* ]] \
  && pass "session_launch 4번째 인자로 넘긴 모델을 그대로 쓴다(설정 파일 없어도)" || fail "인자 전달: $start_call"

# 20) 경고가 stderr 로 그대로 나온다(2>/dev/null 로 버리지 않는다 — F3)
_mj '{"session":{"claude":{"model":"bad value"}}}'
err="$(_run -- session_launch_command "$TMP/wt" alpha 2>&1 >/dev/null)" || true
[[ -n "$err" ]] && pass "session_launch_command 가 잘못된 설정 경고를 stderr 로 낸다" || fail "경고가 사라짐"
_cfg_clear

# ---- T2 새 절: models.json 세션 칸, effort 전달, CLI 지원 확인, 설정 위치 ----
# T2-1) models.json 세션 칸 opus/high 가 수동 명령·herdr 인자에 실린다
_mj '{"session":{"claude":{"model":"opus","effort":"high"}}}'
cmd="$(_run -- session_launch_command "$TMP/wt" alpha 2>/dev/null)"
[[ "$cmd" == "cd $(printf '%q' "$TMP/wt") && claude --model opus --effort high" ]] \
  && pass "T2-1 수동 명령에 --model opus --effort high" || fail "T2-1 수동 명령: $cmd"
make_stub 0 0 0
: "$(_run PATH="$STUB:$CB_OK:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= -- session_launch "$TMP/wt" alpha REQUEST.md 2>/dev/null)"
start_call="$(grep '^agent start' "$STUB/calls.log" || true)"
[[ "$start_call" == *"-- --model opus --effort high" ]] \
  && pass "T2-1 herdr agent start 에 -- --model opus --effort high" || fail "T2-1 herdr 인자: $start_call"

# T2-7) 설정 루트는 호출 체크아웃이다 — 대상 worktree 의 파일을 읽지 않는다
mkdir -p "$TMP/wt/rd-workflow/config"
printf '%s' '{"session":{"claude":{"model":"haiku"}}}' > "$TMP/wt/rd-workflow/config/models.json"
_mj '{"session":{"claude":{"model":"opus"}}}'
cmd="$(_run -- session_launch_command "$TMP/wt" alpha 2>/dev/null)"
[[ "$cmd" == *"--model opus"* && "$cmd" != *haiku* ]] && pass "T2-7 수동 명령은 호출 체크아웃 설정(opus)" || fail "T2-7 수동 명령: $cmd"
make_stub 0 0 0
: "$(_run PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= -- session_launch "$TMP/wt" alpha REQUEST.md 2>/dev/null)"
start_call="$(grep '^agent start' "$STUB/calls.log" || true)"
[[ "$start_call" == *"-- --model opus"* ]] && pass "T2-7 herdr 인자도 호출 체크아웃 설정" || fail "T2-7 herdr 인자: $start_call"
rm -rf "$TMP/wt/rd-workflow"; _cfg_clear

# T2-8) 상대 RD_MODELS_CONFIG 는 현재 디렉터리가 아니라 호출 체크아웃 기준이다
mkdir -p "$ROOT/sub" "$TMP/elsewhere/sub"
printf '%s' '{"session":{"claude":{"model":"opus"}}}' > "$ROOT/sub/m.json"
printf '%s' '{"session":{"claude":{"model":"haiku"}}}' > "$TMP/elsewhere/sub/m.json"
cmd="$(_run RD_MODELS_CONFIG=sub/m.json -- _cd_and "$TMP/elsewhere" session_launch_command "$TMP/wt" alpha 2>/dev/null)"
[[ "$cmd" == *"--model opus"* ]] && pass "T2-8 다른 디렉터리에서도 상대 경로는 호출 체크아웃 기준" || fail "T2-8: $cmd"

# T2-9) jq 없는 PATH — 경고 후 파일 칸을 쓰지 않고 상속도 하지 않는다 (AC8)
NJ="$TMP/nojq-bin"; mkdir -p "$NJ"
for _c in python3 bash cat grep sed awk printf dirname basename mktemp rm sleep date head tr; do
  _p="$(command -v "$_c" 2>/dev/null || true)"; [[ -n "$_p" && -x "$_p" ]] && ln -sf "$_p" "$NJ/$_c"
done
cp "$CB_OK/claude" "$NJ/claude"
_mj '{"session":{"claude":{"model":"sonnet","effort":"medium"}}}'
_mk_transcript sid-nj '{"type":"assistant","message":{"model":"claude-opus-5"},"effort":"high"}'
cmd="$(_run PATH="$NJ" CLAUDE_CODE_SESSION_ID=sid-nj -- session_launch_command "$TMP/wt" alpha 2>"$TMP/sl.err")"
[[ "$cmd" == "cd $(printf '%q' "$TMP/wt") && claude" ]] && pass "T2-9 jq 없으면 수동 명령에 --model·--effort 가 없다(상속도 하지 않음)" || fail "T2-9 수동 명령: $cmd"
sl_err_has "T2-9 jq 경고" "jq 가 없어"
_sl_line_core() { session_launch_selection 2>/dev/null; printf '%s' "$SL_LINE"; }
_cfg_clear

# D8) 표시 한 줄 — 값·출처 모양
_mj '{"session":{"claude":{"model":"sonnet","effort":"xhigh"}}}'
line="$(_run -- _sl_line_core)"
[[ "$line" == "다음 기동에 사용할 모델 — sonnet (출처: models.json) · effort — xhigh (출처: models.json)" ]] \
  && pass "D8 SL_LINE 은 모델·effort 와 각 출처를 담는다" || fail "D8 SL_LINE: $line"
_cfg_clear

# T2-10) 기동 실패 경로의 수동 안내에 받은 모델·effort 를 그대로 싣는다
make_stub 1 0 0
err="$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch "$TMP/wt" alpha REQUEST.md opus herdr high 2>&1 >/dev/null)"
[[ "$err" == *"--model opus --effort high"* ]] \
  && pass "T2-10 실패 경로 수동 안내에 --model opus --effort high" || fail "T2-10: $err"

# T2-12) bash 3.2 set -u — 두 칸이 미지정·default 여도 빈 배열 펼침이 터지지 않고 인자가 붙지 않는다
make_stub 0 0 0
_t12() {  # <env 대입...> — /bin/bash(3.2) 에서 session_launch 와 session_launch_command 를 돌려 두 결과를 낸다
  env -i HOME="$TMP/home" PATH="$STUB:/usr/bin:/bin:/usr/sbin:/sbin" HERDR_ENV=1 HC_TERMINAL_ID= project_root="$ROOT" "$@" \
    /bin/bash -c 'set -euo pipefail; source "$1/session_launch.sh"; session_launch "$2" alpha REQUEST.md >/dev/null; session_launch_command "$2" alpha; printf END' _ "$SCRIPT_DIR" "$TMP/wt" 2>"$TMP/t12.err"
}
cmd="$(_t12 RD_SESSION_MODEL= RD_SESSION_EFFORT=)" || true
start_call="$(grep '^agent start' "$STUB/calls.log" || true)"
[[ -n "$start_call" && "$start_call" != *" -- "* ]] && pass "T2-12 두 칸 미지정이면 agent start 에 -- 가 없다" || fail "T2-12 agent start: [$start_call] err=$(cat "$TMP/t12.err")"
[[ "$cmd" == "cd $(printf '%q' "$TMP/wt") && claude"$'\n'"END" ]] && pass "T2-12 두 칸 미지정이면 수동 명령이 cd <wt> && claude (끝까지 실행됨)" || fail "T2-12 수동 명령: [$cmd] err=$(cat "$TMP/t12.err")"
make_stub 0 0 0
cmd="$(_t12 RD_SESSION_MODEL=default RD_SESSION_EFFORT=default)" || true
start_call="$(grep '^agent start' "$STUB/calls.log" || true)"
[[ -n "$start_call" && "$start_call" != *" -- "* && "$cmd" == "cd $(printf '%q' "$TMP/wt") && claude"$'\n'"END" ]] \
  && pass "T2-12 두 칸 default 도 같다" || fail "T2-12 default: [$start_call] [$cmd]"

# 8-1) session_probe 판정표 (spec D3) — 실제 herdr 응답 스키마(2026-10-29 실측)로 검사한다.
#      성공은 stdout 의 단수 `result.agent`, 실패는 stderr 의 `{"error":{"code":..}}` + rc=1 이다.
probe_case() {  # <이름> <기대> <rc> <stdout> <stderr> [<worktree>]
  local _name="$1" _want="$2" _rc="$3" _so="$4" _se="$5" _wt="${6-}"
  printf '%s' "$_so" > "$STUB/get.out"; printf '%s' "$_se" > "$STUB/get.err"
  cat > "$STUB/herdr" <<STUBEOF
#!/usr/bin/env bash
[[ "\$1 \$2" == "agent get" ]] || exit 0
cat "$STUB/get.out"; cat "$STUB/get.err" >&2; exit $_rc
STUBEOF
  chmod +x "$STUB/herdr"
  local _got; _got="$(PATH="$STUB:$PATH" HERDR_ENV=1 session_probe alpha $_wt 2>/dev/null)"
  [[ "$_got" == "$_want" ]] && pass "probe: $_name → $_want" || fail "probe: $_name — 기대 $_want, 실제 $_got"
}
OKJ='{"id":"x","result":{"agent":{"agent":"claude","cwd":"/w/a","foreground_cwd":"/zz"},"type":"agent_info"}}'
probe_case "A1 cwd 일치" alive 0 "$OKJ" "" /w/a
probe_case "A2 worktree 생략(유효 응답)" alive 0 "$OKJ" ""
probe_case "A3 cwd 불일치" dead 0 "$OKJ" "" /w/other
probe_case "A4 구조화 agent_not_found" dead 1 "" '{"error":{"code":"agent_not_found","message":"m"},"id":"x"}'
probe_case "A5 다른 오류 코드" unknown 1 "" '{"error":{"code":"internal_error","message":"agent_not_found?"}}'
probe_case "(a) 잘린 JSON(정상 패턴 잔존)" unknown 0 '{"result":{"agent":{"cwd":"/w/a"}' "" /w/a
probe_case "(b) 다른 위치의 agent" unknown 0 '{"result":{"agent":null},"metadata":{"agent":{"cwd":"/w/a"}}}' "" /w/a
probe_case "(c) cwd 가 숫자" unknown 0 '{"result":{"agent":{"cwd":7}}}' "" /w/a
probe_case "(d) worktree 있는데 cwd 누락" unknown 0 '{"result":{"agent":{"name":"x"}}}' "" /w/a
probe_case "(e) 잘린 오류 JSON" unknown 1 "" '{"error":{"code":"agent_not_found"'
probe_case "(f) error.code 가 객체" unknown 1 "" '{"error":{"code":{"agent_not_found":1}}}'
probe_case "agents 배열(옛 스키마)은 알 수 없는 응답" unknown 0 '{"result":{"agents":[{"cwd":"/w/a"}]}}' "" /w/a
# P) python3 가 없으면 유효 응답도 확정하지 않는다
(
  command() { if [[ "${1-}" == "-v" && "${2-}" == "python3" ]]; then return 1; fi; builtin command "$@"; }
  printf '%s' "$OKJ" > "$STUB/get.out"; : > "$STUB/get.err"
  got="$(PATH="$STUB:$PATH" HERDR_ENV=1 session_probe alpha /w/a 2>/dev/null)"
  [[ "$got" == "unknown" ]] && exit 0 || { echo "python3 부재 판정: $got" >&2; exit 1; }
) && pass "probe: P python3 부재 → unknown" || fail "probe: P python3 부재는 unknown 이어야 한다"

# 8-2) agent start 의 오류 JSON 은 stderr 로 나온다(실측). stderr-only 여도 판정이 같아야 한다.
mk_start_stub() {  # <stderr-json> <rc>
  printf '%s' "$1" > "$STUB/start.err"
  : > "$STUB/calls.log"
  cat > "$STUB/herdr" <<STUBEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$STUB/calls.log"
case "\$1 \$2" in
  "tab create") echo '{"result":{"root_pane":{"pane_id":"wX:p9","tab_id":"wX:t9"},"tab":{"tab_id":"wX:t9"}}}' ;;
  "agent start") cat "$STUB/start.err" >&2; exit $2 ;;
  "agent prompt") exit 0 ;;
  "tab close") exit 0 ;;
esac
STUBEOF
  chmod +x "$STUB/herdr"
}
mk_start_stub '{"error":{"code":"agent_not_ready","message":"blocked"}}' 1
out="$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md 2>/dev/null)"
[[ "$out" == "unknown" ]] && pass "start: S1 stderr 로만 낸 agent_not_ready 는 unknown" || fail "start: S1 판정: $out"
grep -q '^tab close' "$STUB/calls.log" && fail "start: S1 blocked 세션의 tab 을 닫았다" || pass "start: S1 blocked 세션의 tab 은 닫지 않는다"
mk_start_stub '{"error":{"code":"agent_pane_not_found","message":"pane gone"}}' 1
err="$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md 2>&1 >"$TMP/launch.out")"
out="$(cat "$TMP/launch.out")"
[[ "$out" == "failed" ]] && pass "start: S2 다른 오류 코드(rc=1)는 failed" || fail "start: S2 판정: $out"
[[ "$err" == *"agent start 응답(rc=1)"*"agent_pane_not_found"* ]] \
  && pass "start: S3 실패 응답 본문을 stderr 로 남긴다" || fail "start: S3 진단 출력 없음: $err"
[[ "$(grep -c '^agent start' "$STUB/calls.log")" -eq 1 ]] \
  && pass "start: S2 busy 가 아닌 오류는 다시 부르지 않는다" || fail "start: S2 agent start 호출 수: $(grep -c '^agent start' "$STUB/calls.log")"

# 8-3) `agent_pane_busy` 재시도 (promote-launch-race). 새 tab 셸이 시작 스크립트의 자식 프로세스를
#      포그라운드로 돌리는 순간 herdr 가 이 코드로 거부한다(2026-11-06 실측). 같은 pane 으로 다시 부른다.
#   mk_seq_stub <spec>... — agent start 를 부를 때마다 다음 spec 을 쓴다(마지막 spec 은 반복).
#   busy=stderr busy+rc1, busyout=stdout busy+rc1, ok=rc0, notready=stderr agent_not_ready+rc1,
#   timeout=rc124, busy124=stderr busy+rc124,
#   slowok=마지막 busy 응답 시각 + 창($STUB/win 초) + 1초가 지난 뒤 rc0 — 창은 그 busy 응답 전에 시작했으므로
#   이 시도는 부하와 관계없이 창이 지난 뒤 끝난다.
mk_seq_stub() {
  : > "$STUB/calls.log"; printf '0' > "$STUB/seq.n"; printf '%s\n' "$@" > "$STUB/seq.list"
  rm -f "$STUB/busy.at"
  cat > "$STUB/herdr" <<STUBEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$STUB/calls.log"
busy='{"error":{"code":"agent_pane_busy","message":"agent target pane wX:p9 is not an available shell"}}'
case "\$1 \$2" in
  "tab create") echo '{"result":{"root_pane":{"pane_id":"wX:p9","tab_id":"wX:t9"},"tab":{"tab_id":"wX:t9"}}}' ;;
  "agent start")
    n=\$(cat "$STUB/seq.n"); printf '%s' "\$((n + 1))" > "$STUB/seq.n"
    total=\$(wc -l < "$STUB/seq.list"); idx=\$((n + 1)); (( idx > total )) && idx=\$total
    case "\$(sed -n "\${idx}p" "$STUB/seq.list")" in
      busy) date +%s > "$STUB/busy.at"; printf '%s' "\$busy" >&2; exit 1 ;;
      busyout) printf '%s' "\$busy"; exit 1 ;;
      ok) exit 0 ;;
      notready) echo '{"error":{"code":"agent_not_ready","message":"blocked"}}' >&2; exit 1 ;;
      timeout) exit 124 ;;
      busy124) printf '%s' "\$busy" >&2; exit 124 ;;
      slowok) until=\$(( \$(cat "$STUB/busy.at") + \$(cat "$STUB/win") + 1 ))
              while (( \$(date +%s) < until )); do sleep 0.2; done; exit 0 ;;
    esac ;;
  "agent prompt") exit 0 ;;
  "tab close") exit 0 ;;
esac
STUBEOF
  chmod +x "$STUB/herdr"
}
_bl() { PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md 2>"$TMP/b.err"; }
_nstart() { grep -c '^agent start' "$STUB/calls.log" || true; }
unset RD_LAUNCH_BUSY_RETRY_SECS

mk_seq_stub busy busy ok
out="$(_bl)"; err="$(cat "$TMP/b.err")"
[[ "$out" == "ok" ]] && pass "busy: B1 busy 2회 뒤 성공이면 ok" || fail "busy: B1 판정: $out"
[[ "$(_nstart)" -eq 3 && "$(grep '^agent start' "$STUB/calls.log" | sort -u | wc -l | tr -d ' ')" -eq 1 ]] \
  && pass "busy: B1 같은 인자로 3회 부른다" || fail "busy: B1 호출: $(grep '^agent start' "$STUB/calls.log")"
[[ "$(_nclose)" -eq 0 ]] && pass "busy: B1 tab 을 닫지 않는다" || fail "busy: B1 tab close $(_nclose)회"
[[ "$err" == *"최대 30초 동안 다시 시도합니다"* ]] && pass "busy: B1 재시도 시작 줄" || fail "busy: B1 시작 줄 없음: $err"
[[ "$err" == *"2회 다시 시도했습니다"* ]] && pass "busy: B1 재시도 요약 줄" || fail "busy: B1 요약 줄 없음: $err"

# bgalive <PID>: 이 셸이 띄워 아직 도는 자식인가. 끝난 자식의 PID 는 다른 시험이 새로 받을 수 있고 kill -0 은 그것과 구별하지 못해, 셸의 작업표로 가린다.
bgalive() { [ -n "$1" ] || return 1; case $'\n'"$(jobs -pr)"$'\n' in *$'\n'"$1"$'\n'*) return 0 ;; esac; return 1; }
# B2 상한 도달 — 무한 재시도는 테스트 안의 제한(120초)으로 FAIL 시킨다. 제한은 끝나지 않는 것을 거르는 장치라 정상이면 닿지 않는다.
mk_seq_stub busy
# 백그라운드 서브셸은 이 파일의 set -e 를 이어받아 첫 rc≠0 에서 끝나므로 끈다(명령 치환은 이어받지 않는다).
( set +e; RD_LAUNCH_BUSY_RETRY_SECS=1 _bl > "$TMP/b2.out" ) &
_b2pid=$!; _b2i=0
while bgalive "$_b2pid" && (( _b2i < 600 )); do sleep 0.2; _b2i=$((_b2i + 1)); done
if bgalive "$_b2pid"; then
  kill -9 "$_b2pid" 2>/dev/null || true; wait "$_b2pid" 2>/dev/null || true
  fail "busy: B2 상한 안에 끝나지 않음(120초)"
else
  wait "$_b2pid" 2>/dev/null || true
  pass "busy: B2 상한(1초) 뒤 끝난다"
fi
out="$(cat "$TMP/b2.out")"; err="$(cat "$TMP/b.err")"
# 준 창(1초)을 지켰는지는 시도 횟수로 본다. 시도 사이에 0.5초를 쉬므로 1초 창에서는 많아야 3~4회이고 부하는 횟수를 줄이기만 한다.
# 창을 무시하고 기본 30초를 쓰면 수십 회가 된다.
[[ "$(_nstart)" -le 5 ]] && pass "busy: B2 준 창(1초)만큼만 다시 시도한다" || fail "busy: B2 agent start $(_nstart)회 (1초 창에서 5회 이하 기대)"
[[ "$out" == "failed" && "$(_nclose)" -eq 1 && "$err" == *"agent_pane_busy"* ]] \
  && pass "busy: B2 상한 도달은 failed·tab 닫기·마지막 응답 기록" || fail "busy: B2 out=$out close=$(_nclose) err=$err"

# 재시도 창이 걸리는지 보지 않는 사례(B3·B5)는 창을 최대로 둔다. 첫 시도가 부하로 창을 넘기면 재시도가 시작되지 않는다.
mk_seq_stub busy notready
out="$(RD_LAUNCH_BUSY_RETRY_SECS=120 _bl)"; err="$(cat "$TMP/b.err")"
[[ "$out" == "unknown" && "$(_nstart)" -eq 2 && "$(_nclose)" -eq 0 && "$err" == *"1회 다시 시도했습니다"* ]] \
  && pass "busy: B3 busy 뒤 agent_not_ready 는 unknown·tab 보존" || fail "busy: B3 out=$out start=$(_nstart) close=$(_nclose) err=$err"

mk_seq_stub busy ok
out="$(RD_LAUNCH_BUSY_RETRY_SECS=0 _bl)"; err="$(cat "$TMP/b.err")"
[[ "$out" == "failed" && "$(_nstart)" -eq 1 && "$err" != *"다시 시도합니다"* ]] \
  && pass "busy: B4 RD_LAUNCH_BUSY_RETRY_SECS=0 이면 재시도하지 않는다" || fail "busy: B4 out=$out start=$(_nstart) err=$err"

mk_seq_stub busy timeout
out="$(RD_LAUNCH_BUSY_RETRY_SECS=120 _bl)"; err="$(cat "$TMP/b.err")"
[[ "$out" == "unknown" && "$(_nstart)" -eq 2 && "$(_nclose)" -eq 0 && "$err" == *"1회 다시 시도했습니다"* ]] \
  && pass "busy: B5 busy 뒤 타임아웃은 unknown·tab 보존" || fail "busy: B5 out=$out start=$(_nstart) close=$(_nclose) err=$err"

mk_seq_stub busyout ok
out="$(RD_LAUNCH_BUSY_RETRY_SECS=120 _bl)"
[[ "$out" == "ok" && "$(_nstart)" -eq 2 ]] \
  && pass "busy: B6 stdout 으로 온 busy 도 재시도한다" || fail "busy: B6 out=$out start=$(_nstart)"

_b7() { _session_launch_timeout_secs RD_LAUNCH_BUSY_RETRY_SECS 30 0 120; }
_v="$(RD_LAUNCH_BUSY_RETRY_SECS=abc _b7 2>"$TMP/b7.err")"
[[ "$_v" == 30 && "$(cat "$TMP/b7.err")" == *"허용 범위(0~120초)"* ]] \
  && pass "busy: B7 정수 아닌 값은 경고 후 30" || fail "busy: B7 abc → $_v / $(cat "$TMP/b7.err")"
_v="$(RD_LAUNCH_BUSY_RETRY_SECS=121 _b7 2>"$TMP/b7.err")"
[[ "$_v" == 30 && "$(cat "$TMP/b7.err")" == *"허용 범위(0~120초)"* ]] \
  && pass "busy: B7 121 은 경고 후 30" || fail "busy: B7 121 → $_v / $(cat "$TMP/b7.err")"
_v="$(RD_LAUNCH_BUSY_RETRY_SECS=0 _b7 2>"$TMP/b7.err")"
[[ "$_v" == 0 && ! -s "$TMP/b7.err" ]] \
  && pass "busy: B7 0 은 경고 없이 0" || fail "busy: B7 0 → $_v / $(cat "$TMP/b7.err")"

# B8 전제는 「두 번째 시도가 창 안에서 시작한다」 이다. 부하가 큰 머신에서는 첫 시도 자체가 창을 넘겨
# 재시도가 시작되지 않는다(제품은 설계대로 failed). 그때는 전제가 서지 않은 것이므로 창을 두 배로 늘려
# 다시 돈다(3→6→12초). 세 번 모두 시작되지 않으면 FAIL 로 남겨 「재시도 누락」 퇴행을 숨기지 않는다.
for _b8w in 3 6 12; do
  mk_seq_stub busy slowok; printf '%s' "$_b8w" > "$STUB/win"
  out="$(RD_LAUNCH_BUSY_RETRY_SECS=$_b8w _bl)"
  [[ "$(_nstart)" -eq 1 ]] || break
done
[[ "$out" == "ok" && "$(_nstart)" -eq 2 && "$(_nclose)" -eq 0 ]] \
  && pass "busy: B8 창이 지난 뒤 끝난 시도의 결과(ok)를 따른다" || fail "busy: B8 out=$out start=$(_nstart) close=$(_nclose) 창=${_b8w}초"

mk_seq_stub busy124
out="$(_bl)"
[[ "$out" == "unknown" && "$(_nstart)" -eq 1 && "$(_nclose)" -eq 0 ]] \
  && pass "busy: B9 busy 본문이 있어도 rc=124 는 재시도 없이 unknown" || fail "busy: B9 out=$out start=$(_nstart) close=$(_nclose)"

# 9) 종료 판정용 이름·경로 경계 (resume-name Task 1)
_sl_long="abcdefghij-abcdefghij-abcdefghij-abcdefg"
[[ "$(session_agent_name "$_sl_long")" == "$(_session_launch_agent_name "$_sl_long")" && "$(session_agent_name "$_sl_long")" == "abcdefghij-abcdefghij-abcdefghij" ]] \
  && pass "session_agent_name: 40자 slug 는 기존 규칙으로 줄인다" || fail "session_agent_name: 기대 이름 불일치: $(session_agent_name "$_sl_long" 2>&1)"
_sl_in() { _session_path_in_worktree "$1" /x/wt/a /x/wt/a; }
_sl_in /x/wt/a && pass "path_in_worktree: 같은 경로는 안" || fail "path_in_worktree: 같은 경로"
_sl_in /x/wt/a/sub && pass "path_in_worktree: 하위 경로는 안" || fail "path_in_worktree: 하위 경로"
_sl_in /x/wt/ab && fail "path_in_worktree: /x/wt/ab 가 안으로 판정됨" || pass "path_in_worktree: 접두만 같은 /x/wt/ab 는 밖"
_sl_in "" && fail "path_in_worktree: 빈 경로가 안으로 판정됨" || pass "path_in_worktree: 빈 경로는 밖"

# 10) 종료 판정: 관측 상태 인자가 ok·unknown<TAB>… 가 아니면 ended 로 보지 않는다 (fail-closed)
make_stub 0 0 0
_sl_out="$(PATH="$STUB:$PATH" HERDR_ENV=1 session_ended_judge alpha "$TMP" "" "$TMP/none-a" ok "$TMP/none-p" 2>/dev/null)"
[[ "$_sl_out" == $'unknown\t관측 상태 이상' ]] \
  && pass "ended_judge: 빈 에이전트 상태는 판정 불가(관측 상태 이상)" || fail "ended_judge: 빈 에이전트 상태: $_sl_out"
_sl_out="$(PATH="$STUB:$PATH" HERDR_ENV=1 session_ended_judge alpha "$TMP" ok "$TMP/none-a" "" "$TMP/none-p" 2>/dev/null)"
[[ "$_sl_out" == $'unknown\t관측 상태 이상' ]] \
  && pass "ended_judge: 빈 프로세스 상태는 판정 불가(관측 상태 이상)" || fail "ended_judge: 빈 프로세스 상태: $_sl_out"

_sl_out="$(session_observe_name() { :; }; session_ended_judge alpha "$TMP" ok "$TMP/none-a" ok "$TMP/none-p" 2>/dev/null)"
[[ "$_sl_out" == $'unknown\t관측 상태 이상' ]] \
  && pass "ended_judge: 이름 조회 결과가 비면 판정 불가(관측 상태 이상)" || fail "ended_judge: 빈 이름 조회 결과: $_sl_out"
# 9) herdr app(hc) 백엔드 — 판정·생존 조회·인계 판정. 실제 hc 는 부르지 않고 PATH 대역만 쓴다.
#    HC_TERMINAL_ID 는 케이스마다 인라인으로 준다(이 테스트가 herdr app 안에서 돌아도 격리되게).
make_hc_stub() {  # <scenario> — `hc get` 응답은 시나리오표(spec M1~M6 실측 스키마)
  local out rc=0
  case "$1" in
    live-same)    out='{"state":"live","cwd":"/tmp/wt","turn":1,"status":{"state":"done"}}' ;;
    live-turn0)   out='{"state":"live","cwd":"/tmp/wt","turn":0,"status":null}' ;;
    live-blocked) out='{"state":"live","cwd":"/tmp/wt","turn":0,"status":{"state":"blocked"}}' ;;
    finished)     out='{"state":"finished","cwd":"/tmp/wt","turn":1,"exit_code":0}' ;;
    notfound)     out='{"error":{"kind":"not_found","message":"x"}}'; rc=3 ;;  # 실제 hc 는 오류 JSON 을 stderr 로 냄(2026-11-03 실측)
    other-cwd)    out='{"state":"live","cwd":"/tmp/other","turn":1}' ;;
    broken)       out='not json'; rc=1 ;;
  esac
  : > "$STUB/hc.log"
  printf '%s' "$out" > "$STUB/hc.out"
  cat > "$STUB/hc" <<STUBEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$STUB/hc.log"
if [[ $rc -eq 0 ]]; then cat "$STUB/hc.out"; else cat "$STUB/hc.out" >&2; fi
exit $rc
STUBEOF
  chmod +x "$STUB/hc"
}

# T1) 백엔드 판정 — herdr 가 먼저, hc 는 명령이 있을 때만
make_hc_stub live-same; make_stub 0 0 0
[[ "$(HERDR_ENV= HC_TERMINAL_ID=t6 PATH="$STUB:$PATH" session_launch_backend)" == "hc" ]] \
  && pass "T1: hc 변수만 있으면 hc" || fail "backend 판정: hc 변수만"
b="$(HERDR_ENV=1 HC_TERMINAL_ID=t6 PATH="$STUB:$PATH" session_launch_backend)"
[[ "$b" == "herdr" ]] && pass "T1: 둘 다 설정 → herdr" || fail "backend 판정: $b"
b="$(HERDR_ENV= HC_TERMINAL_ID= PATH="$STUB:$PATH" session_launch_backend)"
[[ "$b" == "none" ]] && pass "T1: 둘 다 없음 → none" || fail "backend 판정: $b"
b="$(HERDR_ENV= HC_TERMINAL_ID=t6 PATH=/usr/bin:/bin session_launch_backend)"
[[ "$b" == "none" ]] && pass "T1: hc 명령 없음 → none" || fail "backend 판정: $b"

# 대역 orca — `$1/orca.scn` 의 `<하위명령 두 단어>\t<rc>\t<응답 파일>` 행으로 응답을 고르고, 모든 호출 인자를 `$1/orca.log` 에 한 줄씩 남긴다.
make_orca_stub() {  # <dir>
  local d="$1"; mkdir -p "$d"; : > "$d/orca.log"; [[ -f "$d/orca.scn" ]] || : > "$d/orca.scn"
  cat > "$d/orca" <<STUBEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$d/orca.log"
key="\$1 \$2"
while IFS=\$'\t' read -r k rc resp; do
  if [[ "\$k" == "\$key" ]]; then
    [[ -n "\$resp" && -f "\$resp" ]] && cat "\$resp"
    exit "\$rc"
  fi
done < "$d/orca.scn"
exit 2
STUBEOF
  chmod +x "$d/orca"
}
orca_scn() {  # <dir> <두 단어> <rc> <응답 본문>
  local n; n="$(wc -l < "$1/orca.scn" | tr -d ' ')"
  printf '%s' "$4" > "$1/resp.$n"
  printf '%s\t%s\t%s\n' "$2" "$3" "$1/resp.$n" >> "$1/orca.scn"
}

# T1-orca) 백엔드 판정 — herdr → hc → orca (spec D1)
OST="$TMP/orca1"; make_orca_stub "$OST"; make_hc_stub live-same; make_stub 0 0 0
b="$(ORCA_AGENT_SESSION_ID=x HERDR_ENV= HC_TERMINAL_ID= PATH="$OST:$PATH" session_launch_backend)"
[[ "$b" == "orca" ]] && pass "T1-orca: ORCA_AGENT_SESSION_ID + orca 명령 → orca" || fail "orca 판정(세션 id): $b"
b="$(ORCA_TERMINAL_HANDLE=term_x HERDR_ENV= HC_TERMINAL_ID= PATH="$OST:$PATH" session_launch_backend)"
[[ "$b" == "orca" ]] && pass "T1-orca: ORCA_TERMINAL_HANDLE + orca 명령 → orca" || fail "orca 판정(handle): $b"
# 조상 프로세스 대역 — `ps -o command= -p <pid>` / `ps -o ppid= -p <pid>` 를 표로 답합니다.
#   표 줄: <pid> <ppid> <command>. 표에 없는 pid(테스트 셸 자신)는 START 줄로 답합니다.
make_ps_stub() {  # <dir> — 표는 <dir>/ps.tbl
  mkdir -p "$1"
  cat > "$1/ps" <<'PSEOF'
#!/usr/bin/env bash
tbl="$(dirname "$0")/ps.tbl"; field=""; pid=""
while [[ $# -gt 0 ]]; do case "$1" in -o) field="$2"; shift 2 ;; -p) pid="$2"; shift 2 ;; *) shift ;; esac; done
line="$(awk -v p="$pid" '$1==p' "$tbl")"; [[ -n "$line" ]] || line="$(awk '$1=="START"' "$tbl")"
[[ -n "$line" ]] || exit 1
case "$field" in
  ppid=) printf '%s\n' "$(printf '%s' "$line" | awk '{print $2}')" ;;
  command=) printf '%s\n' "$(printf '%s' "$line" | cut -d' ' -f3-)" ;;
esac
PSEOF
  chmod +x "$1/ps"
}
PST="$TMP/psstub"; make_ps_stub "$PST"
printf 'START 900 -zsh\n900 800 /Users/u/Library/Application Support/orca/daemon-host/macos/terminal-host-1 --x\n800 1 /usr/libexec/launchd\n' > "$PST/ps.tbl.orca"
printf 'START 700 -zsh\n700 650 /Users/u/.local/bin/herdr server\n650 600 -zsh\n600 1 /Users/u/Library/Application Support/orca/daemon-host/macos/terminal-host-1 --x\n' > "$PST/ps.tbl.herdr"
printf 'START 500 -zsh\n500 1 /usr/bin/login -fp u\n' > "$PST/ps.tbl.none"
cp "$PST/ps.tbl.herdr" "$PST/ps.tbl"
b="$(ORCA_AGENT_SESSION_ID=x HERDR_ENV=1 HC_TERMINAL_ID= PATH="$PST:$STUB:$OST:$PATH" session_launch_backend)"
[[ "$b" == "herdr" ]] && pass "T1-orca: 조상에 herdr server 가 먼저 → herdr" || fail "herdr 우선(조상 herdr): $b"
# Orca 데몬이 herdr pane 에서 시작돼 HERDR_* 가 모든 Orca 터미널로 새는 환경(2026-11-24 실측) — 조상이 Orca 면 orca.
cp "$PST/ps.tbl.orca" "$PST/ps.tbl"
b="$(ORCA_TERMINAL_HANDLE=term_x HERDR_ENV=1 HERDR_PANE_ID=wF:p1 HC_TERMINAL_ID= PATH="$PST:$STUB:$OST:$PATH" session_launch_backend)"
[[ "$b" == "orca" ]] && pass "T1-orca: HERDR_ENV 가 새어도 조상이 Orca 면 orca" || fail "새는 HERDR_ENV(조상 orca): $b"
cp "$PST/ps.tbl.none" "$PST/ps.tbl"
b="$(ORCA_AGENT_SESSION_ID=x HERDR_ENV=1 HC_TERMINAL_ID= PATH="$PST:$STUB:$OST:$PATH" session_launch_backend)"
[[ "$b" == "herdr" ]] && pass "T1-orca: 조상으로 가릴 수 없으면 변수 순서(herdr)" || fail "조상 판정 불가: $b"
b="$(ORCA_AGENT_SESSION_ID=x HERDR_ENV= HC_TERMINAL_ID=t PATH="$STUB:$OST:$PATH" session_launch_backend)"
[[ "$b" == "hc" ]] && pass "T1-orca: hc 가 orca 보다 먼저" || fail "hc 우선: $b"
b="$(ORCA_AGENT_SESSION_ID=x HERDR_ENV= HC_TERMINAL_ID= PATH=/usr/bin:/bin session_launch_backend)"
[[ "$b" == "none" ]] && pass "T1-orca: orca 명령 없음 → none" || fail "orca 명령 없음: $b"
b="$(ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE= HERDR_ENV= HC_TERMINAL_ID= PATH="$OST:$PATH" session_launch_backend)"
[[ "$b" == "none" ]] && pass "T1-orca: orca 변수 없음 → none" || fail "orca 변수 없음: $b"

# T1-orca-alive) session_caller_alive orca (spec D2)
orca_alive_case() {  # <label> <id> <two-words> <rc> <body> <expected-rc>
  local d="$TMP/oa.$1"; rm -rf "$d"; make_orca_stub "$d"; orca_scn "$d" "$3" "$4" "$5"
  local got=0; PATH="$d:$PATH" session_caller_alive orca "$2" >/dev/null 2>&1 || got=$?
  [[ "$got" == "$6" ]] && pass "T1-orca-alive: $1 → rc $6" || fail "orca alive $1: rc=$got (기대 $6)"
}
orca_alive_case term-connected term_a "terminal show" 0 '{"id":"x","ok":true,"result":{"terminal":{"handle":"term_a","connected":true,"worktreePath":"/w"}},"_meta":{}}' 0
orca_alive_case term-closed term_a "terminal show" 0 '{"id":"x","ok":true,"result":{"terminal":{"handle":"term_a","connected":false,"exitCause":{"kind":"operator_close"}}},"_meta":{}}' 1
orca_alive_case term-stale term_a "terminal show" 1 '{"id":"x","ok":false,"error":{"code":"terminal_handle_stale","message":"m"},"_meta":{}}' 2
orca_alive_case term-empty term_a "terminal show" 0 '' 2
orca_alive_case agent-places sess1 "agent show" 0 '{"ok":true,"result":{"orcaSessionId":"o","kind":"chat","places":[{"worktreeId":"r::/w"}]}}' 0
orca_alive_case agent-noplaces sess1 "agent show" 0 '{"ok":true,"result":{"orcaSessionId":"o","kind":"chat","places":[]}}' 1
orca_alive_case agent-unknown sess1 "agent show" 1 '{"id":"x","ok":false,"error":{"code":"agent_unknown","message":"m"},"_meta":{}}' 1
orca_alive_case agent-empty sess1 "agent show" 0 '' 2

# T2-orca) 기동·인계 처리 판정 (spec D3·D4, Task 2 의 2a~2g) — 응답은 spec M5·M6·M7 실측 모양
OWT="$TMP/owt"; mkdir -p "$OWT"
O_CHAT='{"id":"1","ok":true,"result":{"outcome":{"kind":"structured","sessionId":"s1","handle":"structured-agent-session-s1","tabId":"structured-agent-session-s1"},"worktreeId":"r::/w","prompt":{"delivery":"submit","outcome":"journaled","messageId":"m"},"operationId":"op1"},"_meta":{}}'
O_TERM='{"id":"1","ok":true,"result":{"outcome":{"kind":"terminal","handle":"term_t1","paneKey":"p:1"},"worktreeId":"r::/w","prompt":{"delivery":"submit","outcome":"handed-to-terminal"},"operationId":"op1"},"_meta":{}}'
O_READ_DONE='{"ok":true,"result":{"orcaSessionId":"s1","kind":"chat","entries":[{"kind":"message","role":"user","text":"u"},{"kind":"message","role":"assistant","text":"a"}],"state":"working"}}'
O_READ_WAIT='{"ok":true,"result":{"orcaSessionId":"s1","kind":"chat","entries":[{"kind":"message","role":"user","text":"u"}],"state":"waiting"}}'
O_LIST_P1='{"ok":true,"result":{"agents":[{"orcaSessionId":"o1","kind":"terminal","state":"done","paneKey":"p:1","lastAssistantMessage":"a"}]}}'
# orca_launch <dir> <model> <effort> — 대역 orca 로 session_launch 를 부른다. OL_OUT(stdout)·OL_ERR(stderr)·OL_META(메타 파일 내용)
#   OL_SECS 는 처리 확인 상한(초, 기본 300 — 응답이 오는 사례가 부하로 끊기지 않게). 상한에 닿는 것을 보는 2c 만 짧게 준다.
orca_launch() {
  local d="$1" meta="$1/meta"; : > "$meta"
  OL_OUT="$(ORCA_AGENT_SESSION_ID=x HERDR_ENV= HC_TERMINAL_ID= RD_CHILD_SESSION= RD_LAUNCH_META_FILE="$meta" RD_LAUNCH_PROMPT_TIMEOUT="${OL_SECS:-300}" \
    PATH="$d:$PATH" session_launch "$OWT" alpha "$OWT/REQUEST.md" "$2" orca "$3" 2>"$d/err")"
  OL_ERR="$(cat "$d/err")"; OL_META="$(cat "$meta")"
}
orca_count() { grep -c -- "$2" "$1/orca.log" || true; }   # <dir> <grep 패턴> — orca.log 에서 패턴이 있는 줄 수

# 2a 채팅 정상 — 처리 확인까지 ok, 기동 호출 1회·--prompt 1회·--surface/--focus 없음
d="$TMP/o2a"; make_orca_stub "$d"; orca_scn "$d" "agent launch" 0 "$O_CHAT"; orca_scn "$d" "agent read" 0 "$O_READ_DONE"
orca_launch "$d" sonnet high
[[ "$OL_OUT" == "ok" ]] && pass "2a orca 채팅 정상 → ok" || fail "2a: out=$OL_OUT err=$OL_ERR"
[[ "$(orca_count "$d" '^agent launch ')" == 1 && "$(grep -o -- '--prompt' "$d/orca.log" | wc -l | tr -d ' ')" == 1 ]] \
  && pass "2a agent launch 1회, --prompt 1회" || fail "2a 호출 횟수: $(cat "$d/orca.log")"
! grep -qE -- '--surface|--focus' "$d/orca.log" && pass "2a --surface·--focus 없음" || fail "2a --surface/--focus 있음: $(cat "$d/orca.log")"
grep -q -- "--worktree path:$OWT " "$d/orca.log" && grep -q -- '--model sonnet --effort high' "$d/orca.log" \
  && pass "2a --worktree path:<wt>, --model·--effort 전달" || fail "2a 인자: $(head -1 "$d/orca.log")"
[[ "$OL_META" == *"launch-tab=structured-agent-session-s1"* && "$OL_META" != *launch-pane* ]] \
  && pass "2a 메타에 launch-tab=structured-agent-session-s1 (launch-pane 없음)" || fail "2a 메타: $OL_META"
[[ "$OL_ERR" == *"Orca 세션 기동: alpha — 기동 응답을 최대 65초 기다립니다."* && "$OL_ERR" == *"시작 프롬프트 처리 확인: alpha — 첫 턴 시작을 최대 300초 기다립니다."* ]] \
  && pass "2a 진행 표시 두 줄" || fail "2a 진행 표시: $OL_ERR"

# 2b 터미널 정상 — agent list 의 paneKey 항목으로 처리 확인
d="$TMP/o2b"; make_orca_stub "$d"; orca_scn "$d" "agent launch" 0 "$O_TERM"; orca_scn "$d" "agent list" 0 "$O_LIST_P1"
orca_launch "$d" "" ""
[[ "$OL_OUT" == "ok" && "$OL_META" == *"launch-tab=term_t1"* && "$OL_META" == *"launch-pane=p:1"* ]] \
  && pass "2b orca 터미널 정상 → ok, 메타에 launch-tab·launch-pane" || fail "2b: out=$OL_OUT meta=$OL_META err=$OL_ERR"

# 2c 도착했으나 미처리 — unknown, 붙여 넣지 말라는 안내, 재기동 없음
d="$TMP/o2c"; make_orca_stub "$d"; orca_scn "$d" "agent launch" 0 "$O_CHAT"; orca_scn "$d" "agent read" 0 "$O_READ_WAIT"
OL_SECS=6 orca_launch "$d" "" ""
[[ "$OL_OUT" == "unknown" && "$OL_ERR" == *"문구를 붙여 넣지 마십시오"* ]] \
  && pass "2c 미처리 → unknown + 붙여 넣지 말라는 안내" || fail "2c: out=$OL_OUT err=$OL_ERR"
[[ "$(orca_count "$d" '^agent launch ')" == 1 ]] && pass "2c agent launch 정확히 1회" || fail "2c agent launch 횟수: $(orca_count "$d" '^agent launch ')"
# 2c-2 prompt.outcome 이 없거나 낯선 값 — unknown, 사이드바 확인 먼저
d="$TMP/o2c2"; make_orca_stub "$d"; orca_scn "$d" "agent launch" 0 '{"ok":true,"result":{"outcome":{"kind":"structured","handle":"structured-agent-session-s1"},"prompt":{"outcome":"dropped"}}}'
orca_launch "$d" "" ""
[[ "$OL_OUT" == "unknown" && "$OL_ERR" == *"인계 도착을 확인하지 못했습니다"* && "$OL_META" == *"launch-tab=structured-agent-session-s1"* ]] \
  && pass "2c-2 prompt.outcome 낯선 값 → unknown, 메타는 남김" || fail "2c-2: out=$OL_OUT err=$OL_ERR meta=$OL_META"

# 2d ok:false·operationId 없음 → failed + 수동 기동 명령
d="$TMP/o2d"; make_orca_stub "$d"; orca_scn "$d" "agent launch" 1 '{"id":"1","ok":false,"error":{"code":"worktree_not_found","message":"no wt"}}'
orca_launch "$d" "" ""
[[ "$OL_OUT" == "failed" && "$OL_ERR" == *"worktree_not_found"* && "$OL_ERR" == *"cd $OWT && claude"* ]] \
  && pass "2d ok:false → failed + 수동 기동 명령" || fail "2d: out=$OL_OUT err=$OL_ERR"
[[ "$(orca_count "$d" '^agent launch ')" == 1 ]] && pass "2d 재생 없음(agent launch 1회)" || fail "2d agent launch 횟수"

# 2e 응답 시간 초과(rc 124 — 실제 잠들기는 최소 상한 11초라 대역이 124 를 낸다) → unknown
d="$TMP/o2e"; make_orca_stub "$d"; orca_scn "$d" "agent launch" 124 ''
orca_launch "$d" "" ""
[[ "$OL_OUT" == "unknown" && "$OL_ERR" == *"시간 안에 오지 않았습니다"* && "$OL_ERR" == *"resolve-launch alpha"* ]] \
  && pass "2e 시간 초과 → unknown + 안내" || fail "2e: out=$OL_OUT err=$OL_ERR"

# 2f rc 1 + operationId → --retry-launch 로 정확히 한 번 재생, 재생도 실패하면 unknown
d="$TMP/o2f"; make_orca_stub "$d"; orca_scn "$d" "agent launch" 1 '{"ok":false,"error":{"code":"timeout","message":"m"},"result":{"operationId":"op1"}}'
orca_launch "$d" "" ""
[[ "$OL_OUT" == "unknown" && "$(orca_count "$d" '--retry-launch op1')" == 1 && "$(orca_count "$d" '^agent launch ')" == 2 ]] \
  && pass "2f operationId 재생 정확히 1회, 재생도 실패 → unknown" || fail "2f: out=$OL_OUT launch=$(orca_count "$d" '^agent launch ') retry=$(orca_count "$d" '--retry-launch op1') err=$OL_ERR"

# 2g 모델 없이 effort 만 → --effort 를 넘기지 않고 한 줄 알림
d="$TMP/o2g"; make_orca_stub "$d"; orca_scn "$d" "agent launch" 0 "$O_CHAT"; orca_scn "$d" "agent read" 0 "$O_READ_DONE"
orca_launch "$d" "" high
[[ "$OL_OUT" == "ok" ]] && ! grep -q -- '--effort' "$d/orca.log" && [[ "$OL_ERR" == *"effort(high)를 넘기지 않습니다"* ]] \
  && pass "2g 모델 없이 effort → --effort 없음 + 안내" || fail "2g: out=$OL_OUT err=$OL_ERR log=$(head -1 "$d/orca.log")"

# 2h' 인계 판정 단독 — 사용 불가 백엔드면 session_handoff_deliver 는 1(보내지 않음)
d="$TMP/o2h"; make_orca_stub "$d"
rc=0; ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE= PATH="$d:$PATH" session_handoff_deliver alpha "$OWT" "$OWT/REQUEST.md" orca >/dev/null 2>&1 || rc=$?
[[ "$rc" == 1 && ! -s "$d/orca.log" ]] && pass "2h' orca 사용 불가 셸 → deliver rc 1, orca 호출 없음" || fail "2h': rc=$rc log=$(cat "$d/orca.log")"

# T3-orca) 생존 조회·종료 판정 (spec D5, Task 3 의 3a~3e) — 색인 대신 tasks_index_get 대역으로 launch-tab·launch-pane 을 준다.
#   응답은 실측 모양: terminal show = result.terminal{handle,connected,worktreePath}, agent show = result.places[].worktreeId(`<repoId>::<경로>`).
tasks_index_get() { case "$2" in launch-tab) printf '%s' "${OT_TAB-}" ;; launch-pane) printf '%s' "${OT_PANE-}" ;; esac; }
OWT_LINK="$TMP/owt-link"; ln -s "$OWT" "$OWT_LINK"
o_places() { printf '{"ok":true,"result":{"orcaSessionId":"s1","kind":"chat","places":[%s]}}' "$1"; }
o_term() { printf '{"ok":true,"result":{"terminal":{"handle":"term_t1","connected":%s,"worktreePath":"%s"}}}' "$1" "$2"; }
O_STALE='{"id":"x","ok":false,"error":{"code":"terminal_handle_stale","message":"m"},"_meta":{}}'
O_UNKNOWN='{"id":"x","ok":false,"error":{"code":"agent_unknown","message":"m"},"_meta":{}}'
# orca_probe_case <label> <launch-tab> <two-words> <rc> <body> <기대 probe>
orca_probe_case() {
  OPN=$((${OPN:-0}+1)); local d="$TMP/op.$OPN" got; rm -rf "$d"; make_orca_stub "$d"; [[ -z "$3" ]] || orca_scn "$d" "$3" "$4" "$5"
  got="$(OT_TAB="$2" OT_PANE= ORCA_AGENT_SESSION_ID=x HERDR_ENV= HC_TERMINAL_ID= PATH="$d:$PATH" session_probe alpha "${7-$OWT}" orca 2>/dev/null)"
  [[ "$got" == "$6" ]] && pass "$1 → $6" || fail "$1: probe=$got (기대 $6)"
}
CS=structured-agent-session-s1
orca_probe_case "3a 채팅 places 에 그 worktree" "$CS" "agent show" 0 "$(o_places "{\"worktreeId\":\"r::$OWT\"}")" alive
orca_probe_case "3a 채팅 places: []" "$CS" "agent show" 0 "$(o_places "")" dead
orca_probe_case "3a 채팅 agent_unknown" "$CS" "agent show" 1 "$O_UNKNOWN" dead
orca_probe_case "3a 채팅 다른 worktree 만" "$CS" "agent show" 0 "$(o_places '{"worktreeId":"r::/nowhere/else"}')" dead
orca_probe_case "3a 채팅 빈 출력" "$CS" "agent show" 0 "" unknown
orca_probe_case "3a 채팅 symlink 경로 worktreeId" "$CS" "agent show" 0 "$(o_places "{\"worktreeId\":\"r::$OWT_LINK\"}")" alive
orca_probe_case "3b 터미널 connected:true·같은 worktreePath" term_t1 "terminal show" 0 "$(o_term true "$OWT")" alive
orca_probe_case "3b 터미널 connected:false" term_t1 "terminal show" 0 "$(o_term false "$OWT")" dead
orca_probe_case "3b 터미널 connected:true·다른 worktreePath" term_t1 "terminal show" 0 "$(o_term true /nowhere/else)" dead
orca_probe_case "3b 터미널 worktreePath 가 symlink 경로(같은 worktree)" term_t1 "terminal show" 0 "$(o_term true "$OWT_LINK")" alive
orca_probe_case "3c launch-tab 빈 값" "" "" 0 "" unknown
orca_probe_case "3c launch-tab 낯선 접두" zzz "" 0 "" unknown
# 3i worktree 경로가 빈 값(Orca 에서 workspace 를 지워 worktree 가 사라짐 — 2026-11-24 실측): 세션 없음은 dead, 있으면 unknown
orca_probe_case "3i 빈 worktree·채팅 places: []" "$CS" "agent show" 0 "$(o_places "")" dead ""
orca_probe_case "3i 빈 worktree·채팅 places 있음" "$CS" "agent show" 0 "$(o_places "{\"worktreeId\":\"r::$OWT\"}")" unknown ""
orca_probe_case "3i 빈 worktree·터미널 connected:false" term_t1 "terminal show" 0 "$(o_term false "$OWT")" dead ""
orca_probe_case "3i 빈 worktree·터미널 connected:true" term_t1 "terminal show" 0 "$(o_term true "$OWT")" unknown ""
# 3d stale handle 은 agent list 가 비어 있어도(=같은 서버에 그 세션이 없어 보여도) 언제나 unknown
d="$TMP/op.3d"; make_orca_stub "$d"; orca_scn "$d" "terminal show" 1 "$O_STALE"; orca_scn "$d" "agent list" 0 '{"ok":true,"result":{"agents":[]}}'
got="$(OT_TAB=term_t1 OT_PANE=p:1 ORCA_AGENT_SESSION_ID=x HERDR_ENV= HC_TERMINAL_ID= PATH="$d:$PATH" session_probe alpha "$OWT" orca 2>/dev/null)"
[[ "$got" == "unknown" ]] && pass "3d terminal_handle_stale → unknown(agent list 가 비어도)" || fail "3d: probe=$got"
# 3d' 사용 불가 셸(Orca 변수 없음)이면 조회하지 않고 unknown
d="$TMP/op.3d2"; make_orca_stub "$d"; orca_scn "$d" "agent show" 0 "$(o_places "")"
got="$(OT_TAB="$CS" ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE= HERDR_ENV= HC_TERMINAL_ID= PATH="$d:$PATH" session_probe alpha "$OWT" orca 2>/dev/null)"
[[ "$got" == "unknown" && ! -s "$d/orca.log" ]] && pass "3d' orca 사용 불가 셸 → unknown, orca 호출 없음" || fail "3d': probe=$got log=$(cat "$d/orca.log")"

# 3e session_ended_judge ... orca — probe 의 dead 를 종료(ended)로, alive 를 생존으로, unknown 을 판정 불가로 낸다.
#    herdr 목록 관측(ast)이 불완전해도 orca 세션은 herdr 목록에 나타나지 않으므로 판정을 막지 않는다(hc 와 같음).
: > "$TMP/j.agents"; : > "$TMP/j.procs"
# orca_judge_case <label> <launch-tab> <two-words> <rc> <body> <기대 접두>
orca_judge_case() {
  OPN=$((${OPN:-0}+1)); local d="$TMP/oj.$OPN" got; rm -rf "$d"; make_orca_stub "$d"; orca_scn "$d" "$3" "$4" "$5"
  got="$(OT_TAB="$2" ORCA_AGENT_SESSION_ID=x HERDR_ENV= HC_TERMINAL_ID= PATH="$d:$PATH" session_ended_judge alpha "$OWT" $'unknown\therdr 사용 불가' "$TMP/j.agents" ok "$TMP/j.procs" orca 2>/dev/null)"
  [[ "$got" == "$6" || "$got" == "$6"$'\t'* ]] && pass "3e judge $1 → $6" || fail "3e judge $1: $got (기대 $6)"
}
orca_judge_case "채팅 places: []" "$CS" "agent show" 0 "$(o_places "")" ended
orca_judge_case "채팅 agent_unknown" "$CS" "agent show" 1 "$O_UNKNOWN" ended
orca_judge_case "터미널 connected:false" term_t1 "terminal show" 0 "$(o_term false "$OWT")" ended
orca_judge_case "채팅 alive" "$CS" "agent show" 0 "$(o_places "{\"worktreeId\":\"r::$OWT\"}")" alive
orca_judge_case "터미널 alive" term_t1 "terminal show" 0 "$(o_term true "$OWT")" alive
orca_judge_case "터미널 stale" term_t1 "terminal show" 1 "$O_STALE" unknown
d="$TMP/oj.unusable"; make_orca_stub "$d"
got="$(OT_TAB="$CS" ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE= HERDR_ENV= HC_TERMINAL_ID= PATH="$d:$PATH" session_ended_judge alpha "$OWT" ok "$TMP/j.agents" ok "$TMP/j.procs" orca 2>/dev/null)"
[[ "$got" == unknown$'\t'* && ! -s "$d/orca.log" ]] && pass "3e judge orca 사용 불가 셸 → unknown, orca 호출 없음" || fail "3e judge 사용 불가: $got"
# 3e' session_observe_name_orca 단독 — absent|alive|unknown 계약
d="$TMP/oj.obs"; make_orca_stub "$d"; orca_scn "$d" "agent show" 0 "$(o_places "")"
got="$(OT_TAB="$CS" ORCA_AGENT_SESSION_ID=x HERDR_ENV= HC_TERMINAL_ID= PATH="$d:$PATH" session_observe_name_orca alpha "$OWT" "$OWT" 2>/dev/null)"
[[ "$got" == absent ]] && pass "3e' observe orca: dead → absent" || fail "3e' observe dead: $got"
d="$TMP/oj.obs2"; make_orca_stub "$d"; orca_scn "$d" "terminal show" 0 "$(o_term true "$OWT_LINK")"
got="$(OT_TAB=term_t1 ORCA_AGENT_SESSION_ID=x HERDR_ENV= HC_TERMINAL_ID= PATH="$d:$PATH" session_observe_name_orca alpha "$OWT" "$OWT" 2>/dev/null)"
[[ "$got" == alive$'\t'* ]] && pass "3e' observe orca: symlink 경로 터미널 → alive" || fail "3e' observe alive: $got"
d="$TMP/oj.obs3"; make_orca_stub "$d"; orca_scn "$d" "terminal show" 1 "$O_STALE"
got="$(OT_TAB=term_t1 ORCA_AGENT_SESSION_ID=x HERDR_ENV= HC_TERMINAL_ID= PATH="$d:$PATH" session_observe_name_orca alpha "$OWT" "$OWT" 2>/dev/null)"
[[ "$got" == unknown$'\t'* ]] && pass "3e' observe orca: stale → unknown" || fail "3e' observe stale: $got"
unset -f tasks_index_get

# T7) hc 생존 조회 매핑 (spec D4)
hc_probe_case() {  # <scenario> <expected>
  make_hc_stub "$1"
  local got; got="$(HERDR_ENV= HC_TERMINAL_ID=t6 PATH="$STUB:$PATH" session_probe alpha /tmp/wt hc 2>/dev/null)"
  [[ "$got" == "$2" ]] && pass "T7: hc probe $1 → $2" || fail "hc probe $1: $got"
}
hc_probe_case live-same alive
hc_probe_case finished dead
hc_probe_case notfound dead
hc_probe_case other-cwd dead
hc_probe_case broken unknown

# T8) 기록된 백엔드를 쓸 수 없으면 다른 백엔드로 조회하지 않고 unknown
make_hc_stub live-same; make_stub 0 0 0
got="$(HC_TERMINAL_ID= HERDR_ENV=1 PATH="$STUB:$PATH" session_probe alpha /tmp/wt hc 2>/dev/null)"
[[ "$got" == "unknown" && ! -s "$STUB/calls.log" && ! -s "$STUB/hc.log" ]] \
  && pass "T8: hc 를 쓸 수 없으면 unknown 이고 아무것도 부르지 않는다" || fail "다른 백엔드 조회: $got / $(cat "$STUB/calls.log" "$STUB/hc.log")"
# 백엔드 인자를 생략하면 herdr 를 부른다
make_stub 0 0 0
PATH="$STUB:$PATH" HERDR_ENV=1 HC_TERMINAL_ID=t6 session_probe alpha /tmp/wt >/dev/null 2>&1 || true
grep -q '^agent get' "$STUB/calls.log" && pass "T8: 백엔드 생략은 herdr" || fail "백엔드 생략 시 herdr 미호출"

# T9) hc 인계 판정 — 보내지 않고 처리 여부만 본다 (spec D5)
hc_deliver_case() {  # <scenario> <expected-rc> <fail-label>
  make_hc_stub "$1"
  local rc=0
  HERDR_ENV= HC_TERMINAL_ID=t6 PATH="$STUB:$PATH" session_handoff_deliver alpha /tmp/wt /tmp/wt/REQUEST.md hc >/dev/null 2>"$STUB/deliver.err" || rc=$?
  [[ "$rc" == "$2" ]] && pass "T9: hc deliver $1 → rc $2" || fail "$3 (rc=$rc)"
  # 승인·확인 안내는 tab 이름 붙이기 성패와 무관하게 찾을 수 있는 hc attach 를 담는다(final diff review F2).
  if [[ "$1" != live-same ]]; then
    grep -q 'hc attach alpha' "$STUB/deliver.err" && pass "T9: hc deliver $1 안내에 hc attach" || fail "hc attach 안내 없음 ($1): $(cat "$STUB/deliver.err")"
  fi
  grep -q 'send' "$STUB/hc.log" && fail "hc send 호출됨 ($1)" || pass "T9: hc send 미호출 ($1)"
}
hc_deliver_case live-same 0 "처리된 인계를 미전달로 판정"
hc_deliver_case live-blocked 0 "확인 대기를 미전달로 판정"
hc_deliver_case live-turn0 2 "미처리 인계를 전달됨으로 판정"
hc_deliver_case broken 2 "조회 실패를 전달됨으로 판정"

# T2~T6) hc 기동 (spec D3). 대역은 시나리오 이름 하나로 `hc run`·`hc get`·`herdr-app` 응답을 정한다.
#   hc.log = hc 호출 인자, app.log = herdr-app 호출 인자, order.log = `hc get <이름>`·`tab.rename` 호출 순서.
make_hc_launch_stub() {  # <scenario: ok|wait|exit|run-error|run-hang|rename-fail|nospace>
  : > "$STUB/hc.log"; : > "$STUB/app.log"; : > "$STUB/order.log"
  printf '%s' "$1" > "$STUB/scn"
  cat > "$STUB/hc" <<STUBEOF
#!/usr/bin/env bash
scn="\$(cat "$STUB/scn")"
printf '%s\n' "\$*" >> "$STUB/hc.log"
case "\$1" in
  get)
    printf 'hc get %s\n' "\$2" >> "$STUB/order.log"
    if [[ "\$2" == t6 ]]; then
      if [[ "\$scn" == nospace ]]; then printf '{"labels":{}}'; else printf '{"labels":{"herdr.space":"spX"}}'; fi
      exit 0
    fi
    case "\$scn" in
      wait)  printf '{"state":"live","cwd":"/tmp/wt","turn":0,"status":null}' ;;
      exit)  printf '{"state":"finished","cwd":"/tmp/wt","turn":0,"exit_code":1}' ;;
      *)     printf '{"state":"live","cwd":"/tmp/wt","turn":1,"status":{"state":"done"}}' ;;
    esac ;;
  run)
    case "\$scn" in
      run-error) printf '{"error":{"kind":"spawn_failed","message":"x"}}' >&2; exit 3 ;;
      run-name-taken) printf '{"error":{"kind":"name_taken","message":"x"}}' >&2; exit 1 ;;
      run-hang)  sleep 4 ;;
      run-addr-rc1) printf '{"address":"t9","name":"alpha","state":"live","turn":0}'; exit 1 ;;
    esac
    printf '{"address":"t9","name":"x","state":"live","turn":0}' ;;
esac
STUBEOF
  cat > "$STUB/herdr-app" <<STUBEOF
#!/usr/bin/env bash
scn="\$(cat "$STUB/scn")"
printf '%s\n' "\$*" >> "$STUB/app.log"
case "\$1" in
  ls) # 실제 herdr-app ls 는 인자를 받지 않음 — 붙이면 사용법 오류 rc=2 (2026-11-03 실측)
    [[ \$# -eq 1 ]] || { echo 'herdr-app: usage: herdr-app ls' >&2; exit 2; }
    printf '{"spaces":[{"id":"spX","tabs":[{"id":"tbZ","terminals":[{"terminal":"t9"}]}]}]}' ;;
  do)
    printf 'tab.rename\n' >> "$STUB/order.log"
    if [[ "\$scn" == rename-fail ]]; then printf '{"error":"x"}'; exit 1; fi
    printf '{"ok":true}' ;;
esac
STUBEOF
  chmod +x "$STUB/hc" "$STUB/herdr-app"
}
hc_launch() {  # <slug> [<extra env assignments...>] → stdout=결과, stderr→$STUB/err.log
  local slug="$1"; shift
  env HERDR_ENV= HC_TERMINAL_ID=t6 RD_CHILD_SESSION= PATH="$STUB:$PATH" "$@" \
    bash -c 'source "$1"; session_launch /tmp/wt "$2" /tmp/wt/REQUEST.md claude-test' _ "$SCRIPT_DIR/session_launch.sh" "$slug" 2>"$STUB/err.log"
}

make_hc_launch_stub ok
got="$(hc_launch alpha)"; runline="$(grep '^run' "$STUB/hc.log" || true)"
[[ "$got" == ok ]] && pass "T2: hc 기동 ok" || fail "hc 기동: $got"
[[ "$runline" == *"--outlive-parent"* && "$runline" == *"--cwd /tmp/wt"* && "$runline" == *"--name alpha"* \
  && "$runline" == *"--label herdr.space=spX"* && "$runline" == *"env RD_CHILD_SESSION=1 claude --model claude-test"* \
  && "$runline" == *"작업(FR): alpha"* ]] \
  && pass "T2: run 인자" || fail "hc run 인자: $runline"
grep -q -- '--id tbZ --name alpha' "$STUB/app.log" && pass "T2: tab.rename 인자" || fail "rename 인자: $(cat "$STUB/app.log")"

# T2-1) hc 갈래도 선택한 모델·effort 를 claude 인자로 넘긴다
_mj '{"session":{"claude":{"model":"opus","effort":"high"}}}'
make_hc_launch_stub ok
_hc_sel_core() { session_launch_selection 2>/dev/null; HERDR_ENV= HC_TERMINAL_ID=t6 RD_CHILD_SESSION= PATH="$STUB:$PATH" \
  session_launch /tmp/wt alpha /tmp/wt/REQUEST.md "$SL_MODEL" hc "$SL_EFFORT" 2>/dev/null; }
: "$(_run -- _hc_sel_core)"
runline="$(grep '^run' "$STUB/hc.log" || true)"
[[ "$runline" == *"env RD_CHILD_SESSION=1 claude --model opus --effort high "* ]] \
  && pass "T2-1 hc run 인자에 claude --model opus --effort high" || fail "T2-1 hc run 인자: $runline"
_cfg_clear

long="$(printf 'a%.0s' $(seq 1 33))"
make_hc_launch_stub ok; hc_launch "$long" >/dev/null
runline="$(grep '^run' "$STUB/hc.log" || true)"; ren="$(grep 'tab.rename' "$STUB/app.log" || true)"
[[ "$runline" == *"--name $(printf 'a%.0s' $(seq 1 32)) "* && "$runline" != *"--name $long"* && "$ren" == *"--name $long" ]] \
  && pass "RF3: 에이전트 이름 32자, tab 이름 slug 전체" || fail "긴 slug 이름: $runline / $ren"

make_hc_launch_stub run-error; got="$(hc_launch alpha)"
[[ "$got" == failed && "$(cat "$STUB/err.log")" == *spawn_failed* ]] \
  && pass "T3: 구조화된 run 오류는 failed" || fail "run-error: $got"
make_hc_launch_stub run-name-taken; got="$(hc_launch alpha)"
[[ "$got" == unknown && "$(cat "$STUB/err.log")" == *"hc attach"* ]] \
  && pass "T3b: 같은 이름의 live 세션(name_taken)은 unknown 과 확인 안내" || fail "name_taken: $got / $(cat "$STUB/err.log")"

# 대역의 4초는 준 상한(1초)보다 길고 기본 상한(5초)보다 짧다 — 준 값을 무시하고 기본값으로 끊는 퇴행은 늘 ok 가 되어 걸린다.
# 부하로 상한 판정이 4초보다 늦어지면 대역이 먼저 끝나므로 세 번까지 다시 돈다.
for _rf4 in 1 2 3; do
  make_hc_launch_stub run-hang; got="$(hc_launch alpha RD_LAUNCH_TIMEOUT=1)"
  [[ "$got" != unknown ]] || break
done
[[ "$got" == unknown ]] && pass "RF4: run 무응답은 unknown" || fail "run-hang: $got"

make_hc_launch_stub run-addr-rc1; got="$(hc_launch alpha)"
[[ "$got" == unknown && "$(cat "$STUB/err.log")" == *"resolve-launch alpha"* ]] \
  && pass "run rc≠0 이고 address 만 있으면 unknown" || fail "run-addr-rc1: $got"

make_hc_launch_stub wait; got="$(hc_launch alpha RD_LAUNCH_START_TIMEOUT=6)"; err="$(cat "$STUB/err.log")"
[[ "$got" == unknown && "$err" == *"최대 6초"* && "$err" == *"resolve-launch alpha"* ]] \
  && pass "T4: 대기 상한은 unknown 과 안내" || fail "대기 상한: $got / $err"
[[ "$(grep -n 'tab.rename' "$STUB/order.log" | head -1 | cut -d: -f1)" -lt "$(grep -n '^hc get alpha' "$STUB/order.log" | head -1 | cut -d: -f1)" ]] \
  && pass "T4: rename 이 대기보다 앞선다" || fail "rename 순서: $(cat "$STUB/order.log")"

# T4b) 조회가 느려도(40초) 안내한 상한(60초)을 넘겨 기다리지 않는다. 고치기 전에는 조회마다 상한
#      전체(RD_LAUNCH_TIMEOUT)를 써서 대기 구간이 상한을 넘었다. 실제로 기다리지 않도록 처리 조회와
#      1초 쉬기(_sl_nap)를 가짜 시계(SECONDS 증가)로 바꾼다 — 조회는 min(40초, 그 조회의 상한)만큼 흐르고,
#      상한보다 짧으면 시간 초과(124)다. 실행 약 5초(대부분 JSON 해석) — 안내와 실제 대기가 어긋나는
#      회귀를 잡는 유일한 케이스.
#      대기 길이는 가짜 시계가 더한 초(F)만 센다. SECONDS 차이로 재면 실제 경과(부하에서 JSON 해석이
#      몇 초씩 늘어남)가 섞여 간헐 FAIL 했다(FR selftest-load-sensitive-asserts-residual). 실제 경과는
#      제품의 마감 계산에도 들어가 대기를 줄이기만 하므로 F 를 늘리지 않는다. 가짜 시계 폭을 수십 초로
#      잡는 것은 실제 경과 몇 초가 회귀(두 번째 조회가 상한 전체를 씀)를 가리지 않게 하려는 것이다.
make_hc_launch_stub wait
got="$(env HERDR_ENV= HC_TERMINAL_ID=t6 RD_CHILD_SESSION= PATH="$STUB:$PATH" RD_LAUNCH_START_TIMEOUT=60 RD_LAUNCH_TIMEOUT=50 \
  bash -c 'source "$1"
    eval "_t4b_orig$(declare -f _session_launch_hc_call)"
    F=0
    _sl_nap() { if [[ "$1" == 1 ]]; then SECONDS=$(( SECONDS + 1 )); [[ -n "${W0:-}" ]] && F=$(( F + 1 )); else sleep "$@"; fi; }
    _session_launch_hc_call() {
      if [[ "$3" == get && "$4" == alpha ]]; then
        [[ -n "${W0:-}" ]] || W0=$SECONDS
        local d=40; (( $1 < d )) && d=$1; SECONDS=$(( SECONDS + d )); F=$(( F + d ))
        if (( $1 < 40 )); then : > "$2"; return 124; fi
        printf "{\"state\":\"live\",\"cwd\":\"/tmp/wt\",\"turn\":0,\"status\":null}" > "$2"; return 0
      fi
      _t4b_orig_session_launch_hc_call "$@"
    }
    session_launch /tmp/wt alpha /tmp/wt/REQUEST.md claude-test >"$2/t4b.out" 2>/dev/null
    printf "%s %s\n" "$(cat "$2/t4b.out")" "$F"' _ "$SCRIPT_DIR/session_launch.sh" "$STUB")"
[[ "${got% *}" == unknown && "${got#* }" -le 61 ]] \
  && pass "T4b: 느린 조회에서도 대기 상한(60초)을 지킨다" || fail "느린 조회 대기: $got"

make_hc_launch_stub exit; got="$(hc_launch alpha)"
[[ "$got" == failed ]] && pass "T5: 즉시 종료는 failed" || fail "exit: $got"

make_hc_launch_stub rename-fail; got="$(hc_launch alpha)"
[[ "$got" == ok && "$(cat "$STUB/err.log")" == *"hc attach alpha"* ]] \
  && pass "T6: rename 실패는 ok 와 경고" || fail "rename-fail: $got / $(cat "$STUB/err.log")"

make_hc_launch_stub nospace; got="$(hc_launch alpha)"
[[ "$got" == ok && "$(grep '^run' "$STUB/hc.log" || true)" != *"--label"* && "$(cat "$STUB/err.log")" == *"hc attach"* ]] \
  && pass "RF2: space 없으면 라벨 없이 ok 와 경고" || fail "nospace: $got / $(grep '^run' "$STUB/hc.log")"

make_hc_launch_stub ok
got="$(HERDR_ENV= HC_TERMINAL_ID=t6 RD_CHILD_SESSION=1 PATH="$STUB:$PATH" session_launch /tmp/wt alpha /tmp/wt/REQUEST.md claude-test 2>/dev/null)"
[[ "$got" == none && ! -s "$STUB/hc.log" ]] && pass "깊이 1: hc 를 부르지 않는다" || fail "자식 세션 hc 호출: $got"
got="$(HERDR_ENV= HC_TERMINAL_ID=t6 RD_CHILD_SESSION= PATH="$STUB:$PATH" session_launch /tmp/wt alpha /tmp/wt/REQUEST.md "" none 2>/dev/null)"
[[ "$got" == none && ! -s "$STUB/hc.log" ]] && pass "5번째 인자가 판정을 대신한다" || fail "넘긴 백엔드 무시: $got"

# ---- 탭 id 메타 출력·탭 닫기 판정·호출 세션 생존 (publish-queue-tab-close Task 2) ----
#   임시 저장소의 색인만 쓴다(project_root 로 고정). 가짜 herdr 는 $TQ 의 파일로 응답을 정하고 호출을 남긴다.
source "$SCRIPT_DIR/_tasks_index.sh"
QREPO="$TMP/qrepo"; mkdir -p "$QREPO"; git -C "$QREPO" init -q; QREPO="$(cd "$QREPO" && pwd -P)"
project_root="$QREPO"
[[ "$(tasks_index_path)" == "$QREPO"/.git/rd-workflow/tasks.local ]] || { fail "색인이 임시 저장소를 가리키지 않음: $(tasks_index_path)"; exit 1; }
TQ="$TMP/tq"; mkdir -p "$TQ/bin"
make_tq_stub() {  # 응답 파일을 비우고 가짜 herdr 를 만든다. pane read 기본 응답은 빈 입력 상자 화면이다.
  rm -f "${TQ:?}"/*.out "${TQ:?}"/*.err "${TQ:?}"/*.rc "$TQ"/*.cnt "$TQ"/calls.log; : > "$TQ/calls.log"
  cat > "$TQ/bin/herdr" <<TQEOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$TQ/calls.log"
case "\$1 \$2" in
  "tab get")
    n=\$(( \$(cat "$TQ/tabget.cnt" 2>/dev/null || echo 0) + 1 )); echo \$n > "$TQ/tabget.cnt"
    if [[ -f "$TQ/tabget.err" ]]; then cat "$TQ/tabget.err" >&2; exit 1; fi
    f="$TQ/tabget.\$n.out"; [[ -f "\$f" ]] || f="$TQ/tabget.out"
    cat "\$f" ;;
  "agent list")
    n=\$(( \$(cat "$TQ/list.cnt" 2>/dev/null || echo 0) + 1 )); echo \$n > "$TQ/list.cnt"
    f="$TQ/list.\$n.out"; [[ -f "\$f" ]] || f="$TQ/list.out"
    cat "\$f"; exit \$(cat "$TQ/list.rc" 2>/dev/null || echo 0) ;;
  "pane read")
    n=\$(( \$(cat "$TQ/screen.cnt" 2>/dev/null || echo 0) + 1 )); echo \$n > "$TQ/screen.cnt"
    if [[ -f "$TQ/screen.rc" ]]; then exit \$(cat "$TQ/screen.rc"); fi
    f="$TQ/screen.\$n.out"; [[ -f "\$f" ]] || f="$TQ/screen.out"
    cat "\$f" ;;
  "tab close") exit \$(cat "$TQ/close.rc" 2>/dev/null || echo 0) ;;
esac
TQEOF
  chmod +x "$TQ/bin/herdr"
  tq_screen "응답 끝" "" "$TQ_B" "$TQ_P" "$TQ_B" "  상태 1" "  상태 2" "  상태 3"
}
# 화면 조각 — 2026-12-05 대기 세션 실측 모양: 경계는 회색 색 코드 + `─`, 입력줄은 `❯` + U+00A0, 추천 입력어는 흐린 글씨.
TQ_RULE="$(printf '─%.0s' $(seq 1 40))"
TQ_B=$'\e[0m\e[38;2;136;136;136m'"$TQ_RULE"$'\e[0m'   # 경계(색 코드 있음)
TQ_PB="$TQ_RULE"                                       # 색 코드 없는 같은 길이의 `─` 줄
TQ_P="❯"$'\xc2\xa0'                                    # 입력 기호(❯ + U+00A0)
tq_screen() { printf '%s\n' "$@" > "${TQ_SCREEN_FILE:-$TQ/screen.out}"; }  # 줄마다 인자 하나
tq_label() {  # <label> [pane_count, - 면 키 없음] [파일]
  local pc="${2-1}" extra=""
  [[ "$pc" == - ]] || extra=",\"pane_count\":$pc"
  printf '{"id":"cli:tab:get","result":{"tab":{"label":"%s","tab_id":"wX:t9"%s},"type":"tab_info"}}' "$1" "$extra" > "${3:-$TQ/tabget.out}"
}
tq_agents() { printf '{"id":"cli:agent:list","result":{"agents":[%s]}}' "$1" > "${2:-$TQ/list.out}"; }
tq_agent() {  # <pane> <tab> [status, 생략하면 working, - 면 키 없음]
  local st="${3-working}"
  if [[ "$st" == - ]]; then printf '{"pane_id":"%s","tab_id":"%s","name":"n"}' "$1" "$2"
  else printf '{"pane_id":"%s","tab_id":"%s","name":"n","agent_status":"%s"}' "$1" "$2" "$st"; fi
}
tq_index() { tasks_index_upsert publish-x launch-backend="${1:-herdr}" launch-tab="${2-wX:t9}"; }
tq_close() {  # → TQ_RC, TQ_OUT, 호출 기록은 calls.log
  TQ_RC=0; TQ_OUT="$(PATH="$TQ/bin:$PATH" session_tab_close_if_ended "${1:-publish-x}")" || TQ_RC=$?
}
tq_closed() { grep -q '^tab close' "$TQ/calls.log"; }

# test_meta_file_written: tab create 의 tab_id 가 메타 파일 첫 줄에 남고 stdout 계약은 그대로다.
#   인계 전달에 성공하면 launch-handoff=sent 줄이 뒤에 붙는다(launch-handoff-enter-recovery D4).
make_stub 0 0 0
MF="$TMP/meta"; rm -f "$MF"
out="$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= RD_LAUNCH_META_FILE="$MF" session_launch /tmp/wt alpha REQUEST.md 2>/dev/null)"
[[ "$out" == ok && "$(cat "$MF" 2>/dev/null)" == $'launch-tab=wX:t9\nlaunch-handoff=sent' ]] \
  && pass "메타 파일에 launch-tab 과 launch-handoff=sent 를 쓴다(stdout 은 ok)" || fail "메타 파일: out=$out meta=$(cat "$MF" 2>/dev/null)"
rm -f "$MF"

# test_tab_close_states: 탭 안 에이전트 상태별 판정 — idle·done 은 닫고, working·blocked·판정 불가는 닫지 않는다
for st in idle done; do
  make_tq_stub; tq_index; tq_label publish-x; tq_agents "$(tq_agent wX:p1 wX:t9 "$st")"
  tq_close
  [[ "$TQ_RC" == 0 ]] && tq_closed && pass "상태 $st(입력 대기)이면 닫는다" || fail "state $st: rc=$TQ_RC out=$TQ_OUT"
done
while IFS='|' read -r st want; do
  make_tq_stub; tq_index; tq_label publish-x; tq_agents "$(tq_agent wX:p1 wX:t9 "$st")"
  tq_close
  [[ "$TQ_RC" == 1 && "$TQ_OUT" == *"$want"* ]] && ! tq_closed \
    && pass "상태 $st 이면 닫지 않는다($want)" || fail "state $st: rc=$TQ_RC out=$TQ_OUT"
done <<'TQSTATES'
working|세션이 작업 중
blocked|세션이 승인·질문 창을 띄움
unknown|세션 상태를 판정하지 못함(unknown)
-|세션 상태를 판정하지 못함(상태값 없음)
TQSTATES
# 같은 탭에 idle 과 working 이 함께 있으면 닫지 않는다(첫 항목만 보지 않음)
make_tq_stub; tq_index; tq_label publish-x; tq_agents "$(tq_agent wX:p1 wX:t9 idle),$(tq_agent wX:p2 wX:t9 working)"
tq_close
[[ "$TQ_RC" == 1 && "$TQ_OUT" == *"작업 중"* ]] && ! tq_closed \
  && pass "같은 탭에 idle 과 working 이 있으면 닫지 않는다" || fail "mixed: rc=$TQ_RC out=$TQ_OUT"
# 다른 탭의 에이전트는 영향이 없다
make_tq_stub; tq_index; tq_label publish-x; tq_agents "$(tq_agent wX:p2 wX:t7 working)"
tq_close
[[ "$TQ_RC" == 0 ]] && tq_closed && pass "다른 탭의 에이전트만 있으면 닫는다" || fail "other_tab: rc=$TQ_RC out=$TQ_OUT"

# test_tab_close_input: 입력 대기 세션의 입력 상자 판독 — 보내지 않은 글이 있거나 판독할 수 없으면 닫지 않는다.
#   각 사례는 한 가지 검사만 결과를 가르도록 나머지는 정상 화면과 같게 둔다.
tq_input_case() {  # <기대 rc 0|1> <기대 사유(rc 0 이면 -)> <설명> <화면 줄>...
  local want="$1" why="$2" desc="$3"; shift 3
  make_tq_stub; tq_index; tq_label publish-x; tq_agents "$(tq_agent wX:p1 wX:t9 idle)"; tq_screen "$@"
  tq_close
  if [[ "$want" == 0 ]]; then
    [[ "$TQ_RC" == 0 ]] && tq_closed && pass "$desc" || fail "$desc: rc=$TQ_RC out=$TQ_OUT"
  else
    [[ "$TQ_RC" == 1 && "$TQ_OUT" == *"$why"* ]] && ! tq_closed && pass "$desc" || fail "$desc: rc=$TQ_RC out=$TQ_OUT"
  fi
}
TQ_S=("  상태 1" "  상태 2" "  상태 3")
TQ_DRAFT=(); for _i in $(seq 1 13); do TQ_DRAFT+=("  초안 줄"); done
TQ_TYPED="입력창에 보내지 않은 글이 있음"; TQ_UNK="입력줄을 확인하지 못함"
tq_input_case 0 - "빈 입력 상자면 닫는다" "$TQ_B" "$TQ_P" "$TQ_B" "${TQ_S[@]}"
grep -qxF 'pane read wX:p1 --source visible --lines 20 --format ansi' "$TQ/calls.log" \
  && pass "입력 상자는 그 에이전트 pane 의 보이는 화면 20줄을 ANSI 로 읽는다" || fail "pane read 인자: $(grep '^pane read' "$TQ/calls.log")"
# 위 경계에 세션 제목(claude -n)이 든 화면 — 넓은 글자를 2칸으로 세면 아래 경계와 너비(40)가 같다.
TQ_TB=$'\e[0m\e[38;2;136;136;136m──── \e[38;2;200;200;200m개요: 작업 요약 … (fr/x)\e[38;2;136;136;136m ──────────\e[0m'
tq_input_case 0 - "위 경계에 세션 제목이 있어도 빈 입력 상자면 닫는다" "$TQ_TB" "$TQ_P" "$TQ_B" "${TQ_S[@]}"
tq_input_case 0 - "추천 입력어(흐린 글씨)만 있으면 닫는다" \
  "$TQ_B" "$TQ_P"$'\e[0m\e[2m추천 문장\e[0m' "$TQ_B" "${TQ_S[@]}"
tq_input_case 1 "$TQ_TYPED" "친 글이 있으면 닫지 않는다" "$TQ_B" "${TQ_P}보내지 않은 글" "$TQ_B" "${TQ_S[@]}"
tq_input_case 1 "$TQ_TYPED" "여러 줄 초안의 첫 줄이 비어도 닫지 않는다" \
  "$TQ_B" "$TQ_P" "  보내지 않은 글" "$TQ_B" "${TQ_S[@]}"
tq_input_case 1 "$TQ_TYPED" "초안 줄의 맨 앞 ❯ 는 글로 센다" "$TQ_B" "$TQ_P" "❯" "$TQ_B" "${TQ_S[@]}"
tq_input_case 1 "$TQ_TYPED" "입력 상자 안의 들여쓴 ─── 는 글이다" "$TQ_B" "$TQ_P" "  ───" "$TQ_B" "${TQ_S[@]}"
tq_input_case 1 "$TQ_TYPED" "입력 상자 안의 맨 앞 짧은 ─── 는 글이다" "$TQ_B" "$TQ_P" "───" "$TQ_B" "${TQ_S[@]}"
tq_input_case 1 "$TQ_UNK" "위 경계가 잘린 초안의 색 없는 같은 길이 ─ 줄은 경계가 아니다(색 비교만 가름)" \
  "${TQ_DRAFT[@]}" "$TQ_PB" "$TQ_P" "$TQ_B" "${TQ_S[@]}"
tq_input_case 1 "$TQ_UNK" "입력줄이 ❯ 뒤 U+00A0 없이 시작하면 판정하지 않는다(U+00A0 만 가름)" \
  "$TQ_B" "❯" "$TQ_B" "${TQ_S[@]}"
tq_input_case 1 "$TQ_UNK" "위 경계가 잘린 초안(들여쓴 ───·단독 ❯)은 판정하지 않는다" \
  "${TQ_DRAFT[@]}" "  ───" "❯" "$TQ_B" "${TQ_S[@]}"
tq_input_case 1 "$TQ_UNK" "아래 경계에 색 코드가 없으면 판정하지 않는다" "$TQ_PB" "$TQ_P" "$TQ_PB" "${TQ_S[@]}"
tq_input_case 1 "$TQ_UNK" "첫 경계 아래가 입력 기호가 아니면 판정하지 않는다" "$TQ_B" "대화 글" "$TQ_B" "${TQ_S[@]}"
tq_input_case 1 "$TQ_UNK" "같은 경계가 셋이면 판정하지 않는다" \
  "대화 글" "$TQ_B" "대화 글" "$TQ_B" "$TQ_P" "$TQ_B" "${TQ_S[@]}"
tq_input_case 1 "$TQ_UNK" "경계가 하나뿐이면 판정하지 않는다" "대화 글" "$TQ_B" "${TQ_S[@]}"
tq_input_case 1 "$TQ_UNK" "경계·입력 기호가 없으면 판정하지 않는다" "대화 글" "${TQ_S[@]}"
# 선택 창(AskUserQuestion)이 입력 상자 자리에 떠 있으면 판독 불가가 아니라 승인·질문 창으로 알린다 — herdr 가 idle 로 보아도 같다.
#   모양은 herdr 의 claude 판정 규칙(live_blocked_form)이 보는 하단 안내 줄(Enter to select · … · Esc to cancel)을 따른다.
tq_input_case 1 "세션이 승인·질문 창을 띄움" "입력 상자 대신 선택 창이 떠 있으면 사유를 승인·질문 창으로 낸다" \
  "대화 글" "$TQ_B" " ☐ 정리 후보" "" "정리 후보를 FR 로 등록할까요?" "" "❯ 1. 등록 (권장)" "     설명" "  2. 등록하지 않음" \
  "$TQ_B" "  3. Chat about this" "" "Enter to select · ↑/↓ to navigate · Esc to cancel"
make_tq_stub; tq_index; tq_label publish-x; tq_agents "$(tq_agent wX:p1 wX:t9 idle)"; echo 1 > "$TQ/screen.rc"
tq_close
[[ "$TQ_RC" == 1 && "$TQ_OUT" == *"$TQ_UNK"* ]] && ! tq_closed \
  && pass "pane read 가 실패하면 닫지 않는다" || fail "pane read fail: rc=$TQ_RC out=$TQ_OUT"

# test_tab_close_panes: pane 이 여럿이거나 pane 수를 모르면 닫지 않는다
make_tq_stub; tq_index; tq_label publish-x 2; tq_agents "$(tq_agent wX:p1 wX:t9 idle)"
tq_close
[[ "$TQ_RC" == 1 && "$TQ_OUT" == *"pane 이 2개"* ]] && ! tq_closed \
  && pass "pane 이 2개면 닫지 않는다" || fail "pane 2: rc=$TQ_RC out=$TQ_OUT"
make_tq_stub; tq_index; tq_label publish-x -; tq_agents "$(tq_agent wX:p1 wX:t9 idle)"
tq_close
[[ "$TQ_RC" == 1 && "$TQ_OUT" == *"pane 수를 확인하지 못함"* ]] && ! tq_closed \
  && pass "pane_count 가 없으면 닫지 않는다" || fail "pane none: rc=$TQ_RC out=$TQ_OUT"

# test_tab_close_label_variants: 번호 접두는 있어도 없어도 일치, 다른 slug 의 접두 일치는 불일치
for lb in "publish-x" "[12] publish-x"; do
  make_tq_stub; tq_index; tq_label "$lb"; tq_agents ""
  tq_close
  [[ "$TQ_RC" == 0 ]] && tq_closed && pass "라벨 '$lb' 는 일치로 보고 닫는다" || fail "label '$lb': rc=$TQ_RC out=$TQ_OUT"
done
make_tq_stub; tq_index; tq_label "[1] publish-x-2"; tq_agents ""
tq_close
[[ "$TQ_RC" == 1 ]] && ! tq_closed && pass "라벨 '[1] publish-x-2' 는 불일치(rc 1)" || fail "label mismatch: rc=$TQ_RC out=$TQ_OUT"

# test_tab_close_list_fail: agent list 가 rc 1 이면(정상 형식 빈 목록이어도) 닫지 않는다
make_tq_stub; tq_index; tq_label publish-x; tq_agents ""; echo 1 > "$TQ/list.rc"
tq_close
[[ "$TQ_RC" == 1 ]] && ! tq_closed && pass "agent list 실패는 rc 1, 닫지 않음" || fail "list_fail: rc=$TQ_RC out=$TQ_OUT"

# test_tab_close_bad_shape: result.agents 배열이 없으면 닫지 않는다
make_tq_stub; tq_index; tq_label publish-x; echo '{"result":{}}' > "$TQ/list.out"
tq_close
[[ "$TQ_RC" == 1 ]] && ! tq_closed && pass "agents 배열이 없으면 rc 1, 닫지 않음" || fail "bad_shape: rc=$TQ_RC out=$TQ_OUT"
# test_tab_close_bad_item: 항목 하나라도 판정할 수 없으면(tab_id 누락·빈 값·객체 아님) 닫지 않는다
for item in '{"pane_id":"wX:p1","agent_status":"working"}' '{"pane_id":"wX:p1","tab_id":""}' '{"pane_id":"wX:p1","tab_id":7}' '"wX:t9"'; do
  make_tq_stub; tq_index; tq_label publish-x; tq_agents "$item"
  tq_close
  [[ "$TQ_RC" == 1 ]] && ! tq_closed && pass "판정할 수 없는 항목($item)이면 rc 1, 닫지 않음" || fail "bad_item $item: rc=$TQ_RC out=$TQ_OUT"
done

# test_tab_close_recheck: 닫기 직전 재판정 — 에이전트 상태·pane 수·입력 상자를 모두 다시 본다
make_tq_stub; tq_index; tq_label publish-x
tq_agents "$(tq_agent wX:p1 wX:t9 idle)" "$TQ/list.1.out"; tq_agents "$(tq_agent wX:p1 wX:t9 working)" "$TQ/list.2.out"
tq_close
[[ "$TQ_RC" == 1 && "$TQ_OUT" == *"작업 중"* ]] && ! tq_closed \
  && pass "재판정에서 working 이 되면 닫지 않는다" || fail "recheck agent: rc=$TQ_RC out=$TQ_OUT"
make_tq_stub; tq_index; tq_label publish-x 1 "$TQ/tabget.1.out"; tq_label publish-x 2 "$TQ/tabget.2.out"
tq_agents "$(tq_agent wX:p1 wX:t9 idle)"
tq_close
[[ "$TQ_RC" == 1 && "$TQ_OUT" == *"pane 이 2개"* ]] && ! tq_closed \
  && pass "재판정에서 pane 이 늘면 닫지 않는다" || fail "recheck pane: rc=$TQ_RC out=$TQ_OUT"
# 재판정의 tab get 뒤(에이전트 목록·화면 조회 중)에 탭을 나눠도 닫지 않는다 — 닫기 바로 앞의 셋째 tab get 이 본다
make_tq_stub; tq_index; tq_label publish-x 1 "$TQ/tabget.1.out"; tq_label publish-x 1 "$TQ/tabget.2.out"; tq_label publish-x 2 "$TQ/tabget.3.out"
tq_agents "$(tq_agent wX:p1 wX:t9 idle)"
tq_close
[[ "$TQ_RC" == 1 && "$TQ_OUT" == *"pane 이 2개"* ]] && ! tq_closed \
  && pass "재판정 뒤 닫기 바로 앞에서 pane 이 늘면 닫지 않는다" || fail "pre-close pane: rc=$TQ_RC out=$TQ_OUT"
# 재판정 뒤(닫기 바로 앞의 tab get 중)에 붙여넣은 초안도 닫지 않는다 — 닫기 바로 앞에서 입력 상자를 다시 읽는다
make_tq_stub; tq_index; tq_label publish-x; tq_agents "$(tq_agent wX:p1 wX:t9 idle)"
TQ_SCREEN_FILE="$TQ/screen.1.out" tq_screen "$TQ_B" "$TQ_P" "$TQ_B" "${TQ_S[@]}"
TQ_SCREEN_FILE="$TQ/screen.2.out" tq_screen "$TQ_B" "$TQ_P" "$TQ_B" "${TQ_S[@]}"
TQ_SCREEN_FILE="$TQ/screen.3.out" tq_screen "$TQ_B" "${TQ_P}붙여넣은 글" "  둘째 줄" "$TQ_B" "${TQ_S[@]}"
tq_close
[[ "$TQ_RC" == 1 && "$TQ_OUT" == *"$TQ_TYPED"* ]] && ! tq_closed \
  && pass "재판정 뒤 닫기 바로 앞에서 붙여넣은 초안이 있으면 닫지 않는다" || fail "pre-close input: rc=$TQ_RC out=$TQ_OUT"
make_tq_stub; tq_index; tq_label publish-x; tq_agents "$(tq_agent wX:p1 wX:t9 idle)"
TQ_SCREEN_FILE="$TQ/screen.1.out" tq_screen "$TQ_B" "$TQ_P" "$TQ_B" "${TQ_S[@]}"
TQ_SCREEN_FILE="$TQ/screen.2.out" tq_screen "$TQ_B" "${TQ_P}보내지 않은 글" "$TQ_B" "${TQ_S[@]}"
tq_close
[[ "$TQ_RC" == 1 && "$TQ_OUT" == *"$TQ_TYPED"* ]] && ! tq_closed \
  && pass "재판정에서 글을 쓰기 시작했으면 닫지 않는다" || fail "recheck input: rc=$TQ_RC out=$TQ_OUT"

# test_tab_close_not_found: tab get 이 tab_not_found 면 2, 그 밖의 오류는 1
make_tq_stub; tq_index; echo '{"error":{"code":"tab_not_found","message":"x"},"id":"cli:tab:get"}' > "$TQ/tabget.err"
tq_close
[[ "$TQ_RC" == 2 ]] && ! tq_closed && pass "tab_not_found 는 rc 2" || fail "not_found: rc=$TQ_RC out=$TQ_OUT"
echo '{"error":{"code":"internal","message":"x"}}' > "$TQ/tabget.err"
tq_close
[[ "$TQ_RC" == 1 ]] && pass "그 밖의 tab get 실패는 rc 1" || fail "tab get 기타 실패: rc=$TQ_RC"

# test_tab_close_no_id: launch-tab 이 비면 1 과 안내
make_tq_stub; tq_index herdr ""
tq_close
[[ "$TQ_RC" == 1 && "$TQ_OUT" == *"탭 식별자 없음"* ]] && ! grep -q . "$TQ/calls.log" \
  && pass "launch-tab 이 비면 rc 1, herdr 를 부르지 않음" || fail "no_id: rc=$TQ_RC out=$TQ_OUT"

# 백엔드가 herdr 가 아니면 1, tab close 실패면 1
make_tq_stub; tq_index hc wX:t9; tq_label publish-x; tq_agents ""
tq_close
[[ "$TQ_RC" == 1 ]] && ! grep -q . "$TQ/calls.log" && pass "백엔드가 hc 면 rc 1" || fail "backend hc: rc=$TQ_RC"
make_tq_stub; tq_index; tq_label publish-x; tq_agents ""; echo 1 > "$TQ/close.rc"
tq_close
[[ "$TQ_RC" == 1 && "$TQ_OUT" == *"탭 닫기 실패"* ]] && pass "tab close 실패는 rc 1" || fail "close fail: rc=$TQ_RC out=$TQ_OUT"

# test_caller_alive_herdr: pane 있음 0 / 없음 1 / list 실패 2
make_tq_stub; tq_agents "$(tq_agent wX:p1 wX:t1),$(tq_agent wX:p2 wX:t2)"
rc=0; PATH="$TQ/bin:$PATH" session_caller_alive herdr wX:p2 || rc=$?
[[ "$rc" == 0 ]] && pass "caller_alive: pane 이 있으면 0" || fail "caller_alive 있음: $rc"
rc=0; PATH="$TQ/bin:$PATH" session_caller_alive herdr wX:p9 || rc=$?
[[ "$rc" == 1 ]] && pass "caller_alive: pane 이 없으면 1" || fail "caller_alive 없음: $rc"
echo 1 > "$TQ/list.rc"
rc=0; PATH="$TQ/bin:$PATH" session_caller_alive herdr wX:p2 || rc=$?
[[ "$rc" == 2 ]] && pass "caller_alive: list 실패는 2(소실로 보지 않음)" || fail "caller_alive 실패: $rc"
make_tq_stub; tq_agents "$(tq_agent wX:p1 wX:t1),{\"tab_id\":\"wX:t2\"}"
rc=0; PATH="$TQ/bin:$PATH" session_caller_alive herdr wX:p2 || rc=$?
[[ "$rc" == 2 ]] && pass "caller_alive: pane_id 없는 항목이 있으면 2(소실로 보지 않음)" || fail "caller_alive 불완전 항목: $rc"

# hc: live 0 / finished 1 / not_found 1 / 그 밖 2
cat > "$TQ/bin/hc" <<'HCEOF'
#!/usr/bin/env bash
case "$(cat "$(dirname "$0")/../hc.mode")" in
  live) echo '{"state":"live"}' ;;
  finished) echo '{"state":"finished"}' ;;
  notfound) echo '{"error":{"kind":"not_found"}}' >&2; exit 3 ;;
  *) exit 1 ;;
esac
HCEOF
chmod +x "$TQ/bin/hc"
for pair in live:0 finished:1 notfound:1 broken:2; do
  echo "${pair%%:*}" > "$TQ/hc.mode"
  rc=0; PATH="$TQ/bin:$PATH" session_caller_alive hc t6 || rc=$?
  [[ "$rc" == "${pair##*:}" ]] && pass "caller_alive hc ${pair%%:*} → ${pair##*:}" || fail "caller_alive hc ${pair%%:*}: $rc"
done

# F1) hc 응답 다중 필드 읽기 — 앞 경로가 null·없음·줄바꿈 값이어도 뒤 경로의 값이 제자리에 온다.
#     줄이 당겨지면 state 자리에 turn 이 들어가 생존·처리 판정이 틀어진다.
printf '%s' '{"state":"live","status":{"state":null},"turn":3,"labels":{"herdr.space":"s1"},"cwd":"a\nb","address":"x"}' > "$TMP/f1.json"
f1_a=; f1_b=; f1_c=; f1_d=; f1_e=; f1_f=; f1_g=
_session_launch_hc_read "$TMP/f1.json" state status.state nope turn labels.herdr.space cwd address \
  -- f1_a f1_b f1_c f1_d f1_e f1_f f1_g
[[ "$f1_a|$f1_b|$f1_c|$f1_d|$f1_e|$f1_f|$f1_g" == "live|||3|s1||x" ]] \
  && pass "hc 다중 필드: 빈 값 자리를 지키고 뒤 값을 제자리에 담는다" || fail "hc 다중 필드: [$f1_a|$f1_b|$f1_c|$f1_d|$f1_e|$f1_f|$f1_g]"
printf 'not json' > "$TMP/f1b.json"
f1_out="$(_session_launch_hc_fields "$TMP/f1b.json" state turn; printf 'end')"
[[ "$f1_out" == $'\n\nend' ]] && pass "hc 다중 필드: 깨진 JSON 도 경로마다 빈 줄을 낸다" || fail "hc 다중 필드 깨진 JSON: [$f1_out]"
# 대기 루프는 같은 변수를 바퀴마다 다시 읽는다. 읽지 못한 바퀴에 앞 바퀴 값이 남으면 처리 완료로 오판한다.
(
  command() { if [[ "${1-}" == "-v" && "${2-}" == "python3" ]]; then return 1; fi; builtin command "$@"; }
  f1_a=old; f1_b=old
  _session_launch_hc_read "$TMP/f1.json" state turn -- f1_a f1_b
  [[ -z "$f1_a$f1_b" ]] || { echo "[$f1_a|$f1_b]" >&2; exit 1; }
) && pass "hc 다중 필드: 읽지 못하면 앞 값을 지우고 빈 값으로 둔다" || fail "hc 다중 필드: 읽지 못한 변수에 앞 값이 남는다"

# F2) promote — 앞 32자가 같은 다른 작업이 색인에 있으면 착수 전에 거부한다(세션 이름 충돌).
#     같은 slug 재실행은 거부하지 않는다. promote 를 세 번 띄우므로 약 3~5초가 걸린다 — 거부가 브랜치·색인을
#     만들기 전인지는 실제 promote 로만 확인할 수 있다.
F2="$(mktemp -d)" || { echo "test_session_launch.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$F2" && -d "$F2" ]] || { echo "test_session_launch.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
F2="$(cd -P "$F2" && pwd -P)"
mkdir -p "$F2/rd-workflow"
cp -R "$SCRIPT_DIR/.." "$F2/rd-workflow/scripts"
git -C "$F2" init -q -b main
git -C "$F2" config user.email t@t && git -C "$F2" config user.name t
mkdir -p "$F2/rd-workflow-workspace/.lifecycle" "$F2/rd-workflow-workspace/backlog/items"
printf '.worktrees/\n' > "$F2/.gitignore"
( source "$SCRIPT_DIR/_lifecycle_common.sh" && emit_current_task_baseline ) > "$F2/CURRENT_TASK.md"
printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=null\n' \
  > "$F2/rd-workflow-workspace/.lifecycle/task-state"
printf '# Change Request\n\n## Source FR\n-\n' > "$F2/REQUEST.md"
git -C "$F2" add -A && git -C "$F2" commit -q -m seed
F2_A="abcdefghij-abcdefghij-abcdefghij-first"
F2_B="abcdefghij-abcdefghij-abcdefghij-second"
f2_promote() { ( cd "$F2" && env HERDR_ENV= HC_TERMINAL_ID= RD_CHILD_SESSION=1 \
  bash "$F2/rd-workflow/scripts/lifecycle/promote.sh" --short-title "$1" --size large --source-fr - 2>&1 ); }
f2_rc=0; f2_out="$(f2_promote "$F2_A")" || f2_rc=$?
[[ "$f2_rc" -eq 0 ]] || fail "F2 준비: 첫 promote 실패(rc=$f2_rc): $f2_out"
f2_out="$(f2_promote "$F2_A")" || true
[[ "$f2_out" != *"세션 이름("* ]] && pass "F2 같은 slug 재실행은 이름 충돌로 거부하지 않는다" || fail "F2 같은 slug 재실행이 거부됨: $f2_out"
f2_rc=0; f2_out="$(f2_promote "$F2_B")" || f2_rc=$?
f2_idx="$(cd "$F2" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_all_slugs')"
if [[ "$f2_rc" -ne 0 && "$f2_out" == *"진행 중인 작업 '$F2_A'"* ]] \
   && ! git -C "$F2" rev-parse --verify --quiet "refs/heads/fr/$F2_B" >/dev/null \
   && [[ "$f2_idx" != *"$F2_B"* ]]; then
  pass "F2 앞 32자가 같은 다른 작업이 있으면 브랜치·색인 행 없이 거부한다"
else
  fail "F2 이름 충돌 거부: rc=$f2_rc idx=[$f2_idx] out=$f2_out"
fi
# 짧은 slug 를 나중에 착수해도 먼저 착수한 긴 slug 의 잘린 이름과 같으면 거부한다.
F2_C="abcdefghij-abcdefghij-abcdefghij"
f2_rc=0; f2_out="$(f2_promote "$F2_C")" || f2_rc=$?
if [[ "$f2_rc" -ne 0 && "$f2_out" == *"진행 중인 작업 '$F2_A'"* ]] \
   && ! git -C "$F2" rev-parse --verify --quiet "refs/heads/fr/$F2_C" >/dev/null; then
  pass "F2 32자 이하 slug 도 먼저 착수한 긴 slug 와 이름이 같으면 거부한다"
else
  fail "F2 짧은 slug 이름 충돌 거부: rc=$f2_rc out=$f2_out"
fi
rm -rf "$F2"

# ms_resolve_session — 칸 읽기 공용화(spec D2·D3). model_select.sh 를 직접 source 한다.
source "$SCRIPT_DIR/../model_select.sh"
SS="$TMP/ss"; mkdir -p "$SS/rd-workflow/config" "$SS/sub" "$TMP/ss-cwd/sub"
SSF="$SS/rd-workflow/config/models.json"
# 출력: 모델 상태|모델 ARG|effort 상태|effort ARG, stderr 는 $TMP/ss.err
ss_run() { # ss_run [env 대입...] — 서브셸에서 env 를 주고 결과를 stdout, 경고를 $TMP/ss.err 에 낸다
  ( env "$@" bash -c '
      source "$1/model_select.sh"; shift
      ms_resolve_session "$1"
      printf "%s|%s|%s|%s" "$MS_SS_MODEL_STATE" "$MS_SS_MODEL_ARG" "$MS_SS_EFFORT_STATE" "$MS_SS_EFFORT_ARG"' _ "$SCRIPT_DIR/.." "$SS" 2>"$TMP/ss.err" )
}
ss_expect() { # ss_expect <이름> <기대> <실제>
  [[ "$3" == "$2" ]] && pass "$1" || fail "$1: 기대=[$2] 실제=[$3] stderr=[$(cat "$TMP/ss.err")]"
}
ss_err_has() { [[ "$(cat "$TMP/ss.err")" == *"$2"* ]] && pass "$1" || fail "$1: stderr=[$(cat "$TMP/ss.err")]"; }
ss_err_empty() { [[ ! -s "$TMP/ss.err" ]] && pass "$1" || fail "$1: stderr=[$(cat "$TMP/ss.err")]"; }

printf '{"session":{"claude":{"model":"sonnet","effort":"high"}}}' >"$SSF"
# T1-1
ss_expect "T1-1 파일 값" "value|sonnet|value|high" "$(ss_run RD_MODELS_CONFIG= RD_SESSION_MODEL= RD_SESSION_EFFORT=)"
# SRC 확인 (전역은 서브셸 안이라 한 번 더 직접 호출)
( RD_MODELS_CONFIG= RD_SESSION_MODEL= RD_SESSION_EFFORT= ms_resolve_session "$SS" 2>/dev/null
  [[ "$MS_SS_MODEL_SRC" == file && "$MS_SS_EFFORT_SRC" == file ]] ) && pass "T1-1 SRC 둘 다 file" || fail "T1-1 SRC"
# T1-2
ss_expect "T1-2 env 모델 + 파일 effort" "value|opus|value|high" "$(ss_run RD_MODELS_CONFIG= RD_SESSION_MODEL=opus RD_SESSION_EFFORT=)"
( RD_MODELS_CONFIG= RD_SESSION_MODEL=opus RD_SESSION_EFFORT= ms_resolve_session "$SS" 2>/dev/null
  [[ "$MS_SS_MODEL_SRC" == env && "$MS_SS_EFFORT_SRC" == file ]] ) && pass "T1-2 SRC env/file" || fail "T1-2 SRC"
# T1-3
printf '{"session":{"claude":{"effort":"ultra"}}}' >"$SSF"
ss_expect "T1-3 ultra → max" "unset||value|max" "$(ss_run RD_MODELS_CONFIG= RD_SESSION_MODEL= RD_SESSION_EFFORT=)"
[[ "$(cat "$TMP/ss.err")" == *ultra* && "$(cat "$TMP/ss.err")" == *max* ]] && pass "T1-3 stderr 에 ultra·max" || fail "T1-3 stderr=[$(cat "$TMP/ss.err")]"
# T1-4
printf '{"session":{"claude":{"model":"claude-opus-5-5"}}}' >"$SSF"
ss_expect "T1-4 고정 ID value" "value|claude-opus-5-5|unset|" "$(ss_run RD_MODELS_CONFIG= RD_SESSION_MODEL= RD_SESSION_EFFORT=)"
ss_err_empty "T1-4 고정 ID 는 경고하지 않음"
printf '{"session":{"claude":{"model":"default"}}}' >"$SSF"
ss_expect "T1-4 default" "default||unset|" "$(ss_run RD_MODELS_CONFIG= RD_SESSION_MODEL= RD_SESSION_EFFORT=)"
printf '{"session":{"claude":{"model":"bad value"}}}' >"$SSF"
ss_expect "T1-4 invalid" "invalid||unset|" "$(ss_run RD_MODELS_CONFIG= RD_SESSION_MODEL= RD_SESSION_EFFORT=)"
ss_err_has "T1-4 invalid 경고" "올바르지 않습니다"
# T1-5 / T1-6: 파일 읽기 여부는 래퍼로 직접 관찰한다
printf '{not json' >"$SSF"
ss_observe() { # ss_observe <env 대입...> → "<출력>#<읽기 횟수>"
  rm -f "$TMP/read.calls"
  local o
  o="$( env READ_CALLS="$TMP/read.calls" "$@" bash -c '
      source "$1/model_select.sh"
      eval "$(declare -f ms_load | sed "1s/ms_load/_orig_ms_load/")"
      ms_load() { echo x >>"$READ_CALLS"; _orig_ms_load "$@"; }
      ms_resolve_session "$2"
      printf "%s|%s|%s|%s" "$MS_SS_MODEL_STATE" "$MS_SS_MODEL_ARG" "$MS_SS_EFFORT_STATE" "$MS_SS_EFFORT_ARG"' _ "$SCRIPT_DIR/.." "$SS" 2>"$TMP/ss.err" )"
  local n=0; [[ -f "$TMP/read.calls" ]] && n="$(wc -l <"$TMP/read.calls" | tr -d ' ')"
  printf '%s#%s' "$o" "$n"
}
ss_expect "T1-5 env 모델 + 손상 파일" "value|haiku|invalid|#1" "$(ss_observe RD_MODELS_CONFIG= RD_SESSION_MODEL=haiku RD_SESSION_EFFORT=)"
[[ "$(wc -l <"$TMP/ss.err" | tr -d ' ')" == 1 ]] && pass "T1-5 stderr 경고 1줄" || fail "T1-5 stderr=[$(cat "$TMP/ss.err")]"
ss_expect "T1-6 두 칸 env 면 파일을 읽지 않음" "value|haiku|value|low#0" "$(ss_observe RD_MODELS_CONFIG= RD_SESSION_MODEL=haiku RD_SESSION_EFFORT=low)"
ss_err_empty "T1-6 stderr 비어 있음"
# T1-7
rm -f "$SSF"
ss_expect "T1-7 파일 없음" "unset||unset|" "$(ss_run RD_MODELS_CONFIG= RD_SESSION_MODEL= RD_SESSION_EFFORT=)"
ss_err_empty "T1-7 stderr 비어 있음"
# T1-8 상대 RD_MODELS_CONFIG 는 config-root 기준
printf '{"session":{"claude":{"model":"sonnet"}}}' >"$SS/sub/m.json"
printf '{"session":{"claude":{"model":"opus"}}}' >"$TMP/ss-cwd/sub/m.json"
ss_expect "T1-8 상대 경로는 config-root 기준" "value|sonnet|unset|" "$(cd "$TMP/ss-cwd" && ss_run RD_MODELS_CONFIG=sub/m.json RD_SESSION_MODEL= RD_SESSION_EFFORT=)"
# T1-9 jq 없는 PATH — 경고 후 파일 칸은 invalid(상속하지 않음) (AC8)
SSBIN="$TMP/ss-nojq-bin"; mkdir -p "$SSBIN"
for _c in bash cat grep sed awk printf dirname basename; do
  _p="$(command -v "$_c" 2>/dev/null || true)"; [[ -n "$_p" && -x "$_p" ]] && ln -sf "$_p" "$SSBIN/$_c"
done
printf '{"session":{"claude":{"model":"sonnet","effort":"high"}}}' >"$SSF"
ss_expect "T1-9 jq 없으면 파일 칸은 invalid" "invalid||invalid|" "$(ss_run PATH="$SSBIN" RD_MODELS_CONFIG= RD_SESSION_MODEL= RD_SESSION_EFFORT=)"
ss_err_has "T1-9 jq 경고" "jq 가 없어"
# T1-9b 제어 문자가 섞인 값은 무효(TSV 에서 잘려 유효 값으로 바뀌지 않는다)
printf '{"session":{"claude":{"model":"opus\\n","effort":"high\\t"}}}' >"$SSF"
ss_expect "T1-9b 제어 문자 값은 무효" "invalid||invalid|" "$(ss_run RD_MODELS_CONFIG= RD_SESSION_MODEL= RD_SESSION_EFFORT=)"
printf '{"session":{"claude":{"model":"sonnet","effort":"high"}}}' >"$SSF"
# T1-11 기본 경로는 config-root 의 파일(스크립트 체크아웃 파일이 아님)
ss_expect "T1-11 기본 경로는 config-root 기준" "value|sonnet|value|high" "$(ss_run RD_MODELS_CONFIG= RD_SESSION_MODEL= RD_SESSION_EFFORT=)"

# T7) 줄기 실행 AI(spec D1) — codex 세션의 명령 생성. 기본값(claude)은 지금 명령 그대로다.
[[ "$(session_launch_command /tmp/wt alpha "" "")" == "cd /tmp/wt && claude" ]] \
  && pass "T7-1 실행 AI 를 고르지 않으면 수동 명령은 지금과 같다" || fail "T7-1: $(session_launch_command /tmp/wt alpha "" "")"
[[ "$(session_launch_command /tmp/wt alpha gpt-5 high codex)" == "cd /tmp/wt && RD_AGENT=codex codex -m gpt-5 -c model_reasoning_effort=high -c check_for_update_on_startup=false" ]] \
  && pass "T7-2 codex 수동 명령은 -m·-c 와 업데이트 확인 끄기를 쓰고 RD_AGENT 를 넘긴다" || fail "T7-2: $(session_launch_command /tmp/wt alpha gpt-5 high codex)"

make_stub 0 0 0
: "$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md claude-test herdr "" 2>/dev/null)"
[[ "$(grep '^tab create' "$STUB/calls.log")" != *RD_AGENT* && "$(grep '^agent start' "$STUB/calls.log")" == *"--kind claude"* ]] \
  && pass "T7-3 herdr 기본값은 RD_AGENT 없이 --kind claude" || fail "T7-3: $(cat "$STUB/calls.log")"
make_stub 0 0 0
: "$(CODEX_HOME="$TMP/cxh-none" PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md gpt-5 herdr high codex 2>"$TMP/t74.err")"
[[ "$(grep '^tab create' "$STUB/calls.log")" == *"--env RD_AGENT=codex"* \
  && "$(grep '^agent start' "$STUB/calls.log")" == *"--kind codex"*"-- -m gpt-5 -c model_reasoning_effort=high -c check_for_update_on_startup=false" ]] \
  && pass "T7-4 herdr codex: --kind codex, -m·-c 인자, RD_AGENT 전달" || fail "T7-4: $(cat "$STUB/calls.log")"
grep -qF '폴더 신뢰 창(Trust this folder?)' "$TMP/t74.err" \
  && pass "T7-5 신뢰 기록이 없는 codex 세션은 폴더 신뢰 창 안내를 낸다" || fail "T7-5: $(cat "$TMP/t74.err")"

make_hc_launch_stub ok
: "$(env HERDR_ENV= HC_TERMINAL_ID=t6 RD_CHILD_SESSION= PATH="$STUB:$PATH" \
  bash -c 'source "$1"; session_launch /tmp/wt alpha /tmp/wt/REQUEST.md gpt-5 hc high codex' _ "$SCRIPT_DIR/session_launch.sh" 2>/dev/null)"
[[ "$(grep '^run' "$STUB/hc.log")" == *"env RD_CHILD_SESSION=1 RD_AGENT=codex codex -m gpt-5 -c model_reasoning_effort=high -c check_for_update_on_startup=false 작업(FR): alpha"* ]] \
  && pass "T7-6 hc codex: RD_AGENT 와 codex 인자, 인계문은 첫 위치 인자" || fail "T7-6: $(grep '^run' "$STUB/hc.log")"

d="$TMP/o7"; make_orca_stub "$d"; orca_scn "$d" "agent launch" 0 "$O_CHAT"; orca_scn "$d" "agent read" 0 "$O_READ_DONE"
: "$(ORCA_AGENT_SESSION_ID=x HERDR_ENV= HC_TERMINAL_ID= RD_CHILD_SESSION= PATH="$d:$PATH" \
  session_launch "$OWT" alpha "$OWT/REQUEST.md" gpt-5 orca high codex 2>/dev/null)"
[[ "$(grep '^agent launch' "$d/orca.log")" == *"--agent codex "* ]] \
  && pass "T7-7 orca codex: --agent codex" || fail "T7-7: $(cat "$d/orca.log")"

# 화면 전용 판정은 codex 에 쓰지 않는다 — recheck 는 화면을 읽지 않고 직접 확인을 안내한다.
make_stub 0 0 0
rc=0; PATH="$STUB:$PATH" session_handoff_deliver alpha /tmp/wt REQUEST.md herdr recheck codex 2>"$TMP/t78.err" || rc=$?
[[ "$rc" == 2 && ! -s "$STUB/calls.log" ]] && grep -qF '화면을 직접 확인하십시오' "$TMP/t78.err" \
  && pass "T7-8 codex recheck 는 herdr 를 부르지 않고 직접 확인을 안내한다" || fail "T7-8: rc=$rc calls=$(cat "$STUB/calls.log") err=$(cat "$TMP/t78.err")"

# 값 판정 — 플래그, 모르는 값 거부
_agent_core() { local r=0; session_launch_selection --agent "$1" 2>"$TMP/t79.err" || r=$?; echo "rc=$r|$SL_AGENT|$SL_AGENT_LINE"; }
[[ "$(_run -- _agent_core codex)" == "rc=0|codex|다음 기동에 사용할 실행 AI — codex (출처: flag)" ]] \
  && pass "T7-9 --agent codex 는 codex 로 정해지고 출처 줄을 낸다" || fail "T7-9: $(_run -- _agent_core codex)"
[[ "$(_run -- _agent_core "")" == "rc=0|claude|" ]] \
  && pass "T7-10 고르지 않으면 claude 이고 출처 줄은 비어 있다" || fail "T7-10: $(_run -- _agent_core "")"
[[ "$(_run -- _agent_core gemini)" == rc=1* ]] \
  && pass "T7-11 gemini 는 거부한다" || fail "T7-11: $(_run -- _agent_core gemini)"

# T7-12) codex 쓰기 허용 경로(2026-12-14 실측) — linked worktree 는 기본 체크아웃·공통 git 폴더·그 worktree 의 git 폴더를,
#   기본 체크아웃은 .git 만 넘기고, RD_CODEX_ADD_DIRS=0 이면 넘기지 않는다. 셋 중 하나라도 빠지면 Codex 샌드박스가 커밋을 막는다.
_ar="$TMP/addrepo"; mkdir -p "$_ar"
git -C "$_ar" init -q -b main && git -C "$_ar" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init \
  && git -C "$_ar" worktree add -q "$_ar/.worktrees/w1" -b fr/w1
_arp="$(cd "$_ar" && pwd -P)"
_args() { sl_agent_argv codex "" "" "$1"; printf '%s ' "${_SL_ARGS[@]}"; }
[[ "$(_args "$_ar/.worktrees/w1")" == "-c check_for_update_on_startup=false --add-dir $_arp --add-dir $_arp/.git --add-dir $_arp/.git/worktrees/w1 " ]] \
  && pass "T7-12 linked worktree 는 기본 체크아웃·.git·그 worktree 의 git 폴더를 쓰기 허용으로 넘긴다" || fail "T7-12: $(_args "$_ar/.worktrees/w1")"
[[ "$(_args "$_ar")" == "-c check_for_update_on_startup=false --add-dir $_arp/.git " ]] \
  && pass "T7-13 기본 체크아웃에서는 .git 만 넘긴다" || fail "T7-13: $(_args "$_ar")"
[[ "$(RD_CODEX_ADD_DIRS=0 _args "$_ar/.worktrees/w1")" == "-c check_for_update_on_startup=false " ]] \
  && pass "T7-14 RD_CODEX_ADD_DIRS=0 이면 쓰기 허용 경로를 넘기지 않는다" || fail "T7-14: $(RD_CODEX_ADD_DIRS=0 _args "$_ar/.worktrees/w1")"
# T7-18) --separate-git-dir 저장소는 git 폴더의 부모가 체크아웃이 아니다 — 그 부모(저장소와 무관한 폴더)를 쓰기 허용으로 넘기지 않는다.
_sg="$TMP/sgrepo"; mkdir -p "$_sg/shared"
git init -q -b main --separate-git-dir="$_sg/shared/p.git" "$_sg/work" && git -C "$_sg/work" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init \
  && git -C "$_sg/work" worktree add -q "$_sg/wt" -b fr/sg
_sgp="$(cd "$_sg" && pwd -P)"
[[ "$(_args "$_sg/wt")" == "-c check_for_update_on_startup=false --add-dir $_sgp/shared/p.git --add-dir $_sgp/shared/p.git/worktrees/wt " ]] \
  && pass "T7-18 별도 git 폴더 저장소는 git 폴더의 부모를 넘기지 않고 git 폴더와 worktree 의 git 폴더만 넘긴다" || fail "T7-18: $(_args "$_sg/wt")"

# T7-15) 기동 전 안내 — <Codex 홈>/config.toml 을 읽기만 하고, 기본 체크아웃 신뢰 항목과 hook 신뢰 기록이 있으면 아무것도 내지 않는다.
mkdir -p "$_ar/.worktrees/w1/.codex"; : > "$_ar/.worktrees/w1/.codex/hooks.json"
_cx="$TMP/cxh"; mkdir -p "$_cx"; : > "$_cx/config.toml"
_note() { CODEX_HOME="$_cx" _session_launch_codex_trust_notice "$_ar/.worktrees/w1" 2>&1; }
[[ "$(_note)" == *"폴더 신뢰 창"*"hook 검토 창"* ]] \
  && pass "T7-15 신뢰 기록이 없으면 폴더 신뢰 창과 hook 검토 창을 알린다" || fail "T7-15: $(_note)"
printf '[projects."%s"]\ntrust_level = "trusted"\n' "$_arp" > "$_cx/config.toml"
[[ "$(_note)" != *"폴더 신뢰 창"* && "$(_note)" == *"hook 검토 창"* ]] \
  && pass "T7-16 기본 체크아웃이 신뢰돼 있으면 worktree 도 신뢰로 보고 hook 검토 창만 알린다" || fail "T7-16: $(_note)"
printf '\n[hooks.state."%s/.codex/hooks.json:session_start:0:0"]\ntrusted_hash = "sha256:x"\n' "$_arp" >> "$_cx/config.toml"
_before="$(cksum < "$_cx/config.toml")"
[[ -z "$(_note)" && "$(cksum < "$_cx/config.toml")" == "$_before" ]] \
  && pass "T7-17 둘 다 신뢰돼 있으면 아무것도 내지 않고 config.toml 은 그대로다" || fail "T7-17: $(_note)"

# T8) agy 줄기 기동(compete spec 2026-12-15-2005 D7·D8) — 인자·RD_AGENT·신뢰 기록에 따른 인계 보류·herdr 밖 거부·재전달 안내 명령.
[[ "$(session_launch_command /tmp/wt alpha m1 high agy)" == "cd /tmp/wt && RD_AGENT=agy agy --model m1 --effort high" \
   && "$(session_launch_command /tmp/wt alpha "" "" agy)" == "cd /tmp/wt && RD_AGENT=agy agy" ]] \
  && pass "T8-1 agy 수동 명령은 --model·--effort(값이 있을 때만)와 RD_AGENT=agy" || fail "T8-1: $(session_launch_command /tmp/wt alpha m1 high agy)"
_agw="$TMP/agywt"; mkdir -p "$_agw" "$TMP/agyh" "$TMP/agyh-parent"
printf '{"trustedWorkspaces":["%s"]}' "$_agw" > "$TMP/agyh/settings.json"
printf '{"trustedWorkspaces":["%s"]}' "$TMP" > "$TMP/agyh-parent/settings.json"
make_stub 0 0 0
: > "$TMP/meta82"
out="$(RD_AGY_HOME="$TMP/agyh" RD_LAUNCH_META_FILE="$TMP/meta82" PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch "$_agw" alpha REQUEST.md m1 herdr high agy 2>/dev/null)"
[[ "$out" == ok && "$(grep '^tab create' "$STUB/calls.log")" == *"--env RD_AGENT=agy"* \
   && "$(grep '^agent start' "$STUB/calls.log")" == *"--kind agy"*"-- --model m1 --effort high" \
   && "$(grep -c '^agent prompt' "$STUB/calls.log")" == 1 ]] \
  && pass "T8-2 신뢰 기록에 worktree 가 있으면 --kind agy 로 띄우고 인계를 보낸다" || fail "T8-2: out=$out calls=$(cat "$STUB/calls.log")"
# 상위 폴더만 신뢰 기록에 있으면 신뢰로 보지 않는다 — 하위 적용은 실측하지 않았고, 틀리면 신뢰 창에 인계 문구가 입력된다.
make_stub 0 0 0
: > "$TMP/meta83"
out="$(RD_AGY_HOME="$TMP/agyh-parent" RD_LAUNCH_RESUME_CMD=XRESUME RD_LAUNCH_META_FILE="$TMP/meta83" PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= \
  session_launch "$_agw" alpha REQUEST.md m1 herdr high agy 2>"$TMP/t83.err")"
[[ "$out" == unknown && "$(grep -c '^agent prompt' "$STUB/calls.log")" == 0 && "$(grep -c '^agent start' "$STUB/calls.log")" == 1 ]] \
   && grep -qx 'launch-handoff=unsent' "$TMP/meta83" && grep -qF '신뢰 창' "$TMP/t83.err" \
   && grep -qF '승인 뒤 인계 전달: XRESUME' "$TMP/t83.err" && ! grep -qF 'resolve-launch' "$TMP/t83.err" \
  && pass "T8-3 신뢰 기록이 정확히 없으면 띄우기만 하고 인계를 보내지 않으며 재전달 명령(RD_LAUNCH_RESUME_CMD)을 안내한다" \
  || fail "T8-3: out=$out calls=$(cat "$STUB/calls.log") meta=$(cat "$TMP/meta83") err=$(cat "$TMP/t83.err")"
make_hc_launch_stub ok
out="$(env HERDR_ENV= HC_TERMINAL_ID=t6 RD_CHILD_SESSION= PATH="$STUB:$PATH" \
  bash -c 'source "$1"; session_launch /tmp/wt alpha /tmp/wt/REQUEST.md m1 hc high agy' _ "$SCRIPT_DIR/session_launch.sh" 2>"$TMP/t84.err")"
d="$TMP/o8"; make_orca_stub "$d"
out2="$(ORCA_AGENT_SESSION_ID=x HERDR_ENV= HC_TERMINAL_ID= RD_CHILD_SESSION= PATH="$d:$PATH" session_launch "$OWT" alpha "$OWT/REQUEST.md" m1 orca high agy 2>/dev/null)"
[[ "$out" == none && "$out2" == none && ! -s "$STUB/hc.log" && ! -s "$d/orca.log" ]] && grep -qF 'RD_AGENT=agy agy --model m1 --effort high' "$TMP/t84.err" \
  && pass "T8-4 hc·orca 에서는 agy 를 띄우지 않고 수동 명령과 none" || fail "T8-4: hc=$out orca=$out2 hclog=$(cat "$STUB/hc.log") orcalog=$(cat "$d/orca.log")"
make_stub 0 0 0
rc=0; PATH="$STUB:$PATH" session_handoff_deliver alpha /tmp/wt REQUEST.md herdr recheck agy 2>"$TMP/t85.err" || rc=$?
[[ "$rc" == 2 && ! -s "$STUB/calls.log" ]] && grep -qF 'agy 세션은 인계가 제출됐는지 화면으로 판정하지 않습니다' "$TMP/t85.err" \
  && pass "T8-5 agy recheck 는 claude 화면 판정을 쓰지 않고 직접 확인을 안내한다" || fail "T8-5: rc=$rc calls=$(cat "$STUB/calls.log") err=$(cat "$TMP/t85.err")"
make_stub 0 1 0 '{"error":{"code":"agent_not_ready","message":"blocked during startup"}}'
: "$(PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md 2>"$TMP/t86a.err")"
make_stub 0 1 0 '{"error":{"code":"agent_not_ready","message":"blocked during startup"}}'
: "$(RD_LAUNCH_RESUME_CMD=XRESUME PATH="$STUB:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= session_launch /tmp/wt alpha REQUEST.md 2>"$TMP/t86b.err")"
grep -qF '승인 뒤 인계 전달: bash rd-workflow/scripts/rd task resolve-launch alpha' "$TMP/t86a.err" \
   && grep -qF '승인 뒤 인계 전달: XRESUME' "$TMP/t86b.err" \
  && pass "T8-6 재전달 안내는 기본이 rd task resolve-launch 이고 RD_LAUNCH_RESUME_CMD 로 바뀐다" || fail "T8-6: a=$(cat "$TMP/t86a.err") b=$(cat "$TMP/t86b.err")"

# T9) herdr 응답을 기다리다 TERM 으로 끊겨도 임시 파일이 남지 않는다(하위 셸의 EXIT trap — _sl_tmp_guard).
#   기동은 agent start 에서, 인계는 agent prompt 에서 가짜 herdr 가 멈춘다. 인계는 부른 셸에 SL_* 를 남기는 함수라 따로 본다.
#   macOS 의 템플릿 없는 mktemp 는 TMPDIR 을 따르지 않으므로 대역 mktemp 가 사례 폴더에 만든다.
for _w in "agent start" "agent prompt"; do
  d="$TMP/int-${_w#agent }"; mkdir -p "$d/bin" "$d/tmp"
  printf '#!/bin/sh\n[ $# -eq 0 ] || exec "%s" "$@"\nexec "%s" "%s/tmp/t.XXXXXX"\n' "$(command -v mktemp)" "$(command -v mktemp)" "$d" > "$d/bin/mktemp"
  printf '#!/bin/sh\ncase "$1 $2" in\n  "%s") echo $$ > "%s/mark"; exec sleep 600 ;;\n  "tab create") echo '\''{"result":{"tab":{"tab_id":"t1"},"pane":{"pane_id":"p1"}}}'\'' ;;\nesac\n' "$_w" "$d" > "$d/bin/herdr"
  chmod +x "$d/bin"/*
  set -m
  PATH="$d/bin:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= bash -c 'source "$1"
    if [[ "$2" == "agent start" ]]; then session_launch /tmp/wt alpha REQUEST.md m1 herdr "" claude; else session_handoff_deliver alpha /tmp/wt REQUEST.md herdr first claude; fi; :' \
    _ "$SCRIPT_DIR/session_launch.sh" "$_w" >/dev/null 2>&1 &
  _bp=$!
  set +m
  for ((_i = 0; _i < 1200; _i++)); do [[ ! -s "$d/mark" ]] || break; sleep 0.1; done
  kill -TERM -- "-$_bp" 2>/dev/null || true; wait "$_bp" 2>/dev/null || true
  for ((_i = 0; _i < 600; _i++)); do kill -0 -- "-$_bp" 2>/dev/null || break; sleep 0.1; done
  [[ -s "$d/mark" && -z "$(ls -A "$d/tmp")" ]] \
    && pass "T9 $_w 대기 중 TERM: 임시 파일이 남지 않는다" || fail "T9 $_w: 멈춤=$(cat "$d/mark" 2>/dev/null) 남음=$(ls -A "$d/tmp" | tr '\n' ' ')"
done

# T10) 응답을 기다리다 Ctrl-C 로 끊으면 기다리던 명령도 함께 끝난다. 없으면 새는 실수: 뒤에서 띄운 명령은 INT 를 무시하므로 보이지 않게 남고,
#   hc send 처럼 기다렸다가 글을 넣는 명령이면 끊은 뒤에 글이 들어간다. hc attach --observe 는 스스로 끝나지 않는다.
#   herdr agent wait 는 정리를 걸지 않은 셸에서 실행기를 바로 부르는 경우다(compete send 와 같은 모양) — trap 없는 셸의 wait 는 INT 를 받고도 다음 줄로 간다.
#   이 시험이 INT 가 무시된 채 떠도 되도록 perl 로 기본 처리로 되돌려 띄운다.
for _w in "herdr agent prompt" "herdr agent wait" "hc attach --observe"; do
  d="$TMP/ctrlc-${_w// /-}"; mkdir -p "$d/bin" "$d/tmp"
  printf '#!/bin/sh\n[ $# -eq 0 ] || exec "%s" "$@"\nexec "%s" "%s/tmp/t.XXXXXX"\n' "$(command -v mktemp)" "$(command -v mktemp)" "$d" > "$d/bin/mktemp"
  printf '#!/bin/sh\ncase "${0##*/} $1 $2" in "%s") echo $$ > "%s/mark"; exec sleep 600 ;; esac\n' "$_w" "$d" > "$d/bin/${_w%% *}"
  chmod +x "$d/bin"/*
  set -m
  PATH="$d/bin:$PATH" HERDR_ENV=1 RD_CHILD_SESSION= perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' bash -c 'source "$1"
    case "$2" in
      *prompt) session_handoff_deliver alpha /tmp/wt REQUEST.md herdr first claude ;;
      *wait) _session_launch_run_with_timeout 60 /dev/null herdr agent wait alpha ;;
      *) sb_hc_paint t7 5 ;;
    esac; : > "$3/next"' \
    _ "$SCRIPT_DIR/session_launch.sh" "$_w" "$d" >/dev/null 2>&1 &
  _bp=$!
  set +m
  for ((_i = 0; _i < 1200; _i++)); do [[ ! -s "$d/mark" ]] && kill -0 "$_bp" 2>/dev/null || break; sleep 0.1; done
  kill -INT -- "-$_bp" 2>/dev/null || true; _rc=0; wait "$_bp" 2>/dev/null || _rc=$?
  for ((_i = 0; _i < 300; _i++)); do kill -0 -- "-$_bp" 2>/dev/null || break; sleep 0.1; done
  # 남았는지는 kill -0 으로 보고, ps 를 쓸 수 있으면 번호를 새로 받은 남의 프로세스를 거른다.
  _left=""
  if kill -0 "$(cat "$d/mark" 2>/dev/null)" 2>/dev/null; then _left="$(ps -o command= -p "$(cat "$d/mark")" 2>/dev/null)" || _left="sleep 600"; fi
  [[ -s "$d/mark" && "$_rc" == 130 && "$_left" != "sleep 600" && ! -e "$d/next" && -z "$(ls -A "$d/tmp")" ]] \
    && pass "T10 $_w 대기 중 Ctrl-C: 기다리던 명령까지 끝나고 다음으로 가지 않는다" || fail "T10 $_w: rc=$_rc 남은 명령=$_left 다음=$(ls "$d" | grep next) 임시=$(ls -A "$d/tmp" | tr '\n' ' ')"
  [[ "$_left" != "sleep 600" ]] || kill -KILL -- "-$_bp" 2>/dev/null || true
done

printf 'session_launch: PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
