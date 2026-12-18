#!/usr/bin/env bash
# /fr do 재기동: 설계(spec·plan 작성과 spec/plan 리뷰)를 마친 줄기의 탭을 닫고 같은 worktree 에 구현 모델 세션을 다시 띄웁니다.
# 호출 세션이 줄기의 전환 요청 보고(<상태 폴더>/reports/<slug>-relaunch.md)를 받으면 기준 체크아웃에서 부릅니다.
#   절차와 결과별 행동: claude_skills/fr/do.md 「감시 이벤트 처리」 의 전환 요청 처리.
# 사용: bash rd-workflow/scripts/fr_do/relaunch.sh <slug>
# 기동은 새로 만들지 않고 promote 를 같은 slug·같은 worktree 인계 파일로 다시 부릅니다(promote 의 handoff_retry —
#   브랜치·worktree·task-state 는 그대로 두고 기동 예약·기동·색인 기록만 합니다. 세션이 살아 있으면 기동하지 않습니다).
# 구현 모델·effort 는 worktree 인계 파일의 표시 줄 `<!-- rd-relaunch: model=<값> effort=<값> -->`(fr_do/handoff.py 가 씀)에서 읽어
#   RD_SESSION_MODEL·RD_SESSION_EFFORT 로 넘깁니다(effort 가 비면 넘기지 않음). 사용자 설정 파일은 건드리지 않습니다.
# 마지막 줄(하나):
#   RELAUNCHED <slug>                          새 세션을 띄움(rc 0). 보고 보관
#   RELAUNCH-UNCONFIRMED <slug>                기동 결과 미확정 — rd task resolve-launch <slug> 로 확인(rc 0). 보고 보관
#   RELAUNCH-RETRY <slug> (<사유>)             설계 탭을 닫지 않음(작업 중·입력창에 글·승인 창·탭 모양). 보고를 남김(rc 1)
#   NOT-RELAUNCHED <slug> (<사유>)             전제가 어긋나 탭·promote 를 건드리지 않음. 설계 세션이 이어서 구현(rc 1). 보고 보관
#   RELAUNCH-FAILED <slug> (<사유>)            설계 탭은 닫았거나 없는데 새 세션이 뜨지 않음. 앞 줄에 복구 정보(rc 1). 보고 보관
#   RELAUNCH-NOOP <slug> (전환 요청 보고 없음)  할 일 없음(rc 0)
# 보고 보관은 close.sh 와 같은 규칙입니다: waves/closed/<slug>-<YYYYMMDD-HHMM>-relaunch.md(겹치면 -2, -3 …).
# promote 출력은 <상태 폴더>/relaunch.log 에 덧붙입니다.
# env: RD_FR_DO_RELAUNCH_WAIT(60) — 설계 세션이 작업 중이면 기다리는 상한(초, 0 이면 기다리지 않음).
set -u
if [[ $# -ne 1 || -z "${1:-}" ]]; then
  echo "사용: bash rd-workflow/scripts/fr_do/relaunch.sh <slug>" >&2; exit 2
fi
slug="$1"
if [[ ! "$slug" =~ ^[A-Za-z0-9._-]+$ || "$slug" == . || "$slug" == .. ]]; then
  echo "relaunch: slug 값이 올바르지 않습니다(영문·숫자·._- 만, . 와 .. 제외): $slug" >&2; exit 2
fi
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/_state.sh"
ROOT="$(fr_do_main_root)" || exit 1
cd "$ROOT" || exit 1
# 줄기의 세션은 그 줄기를 띄운 백엔드(작업 색인의 launch-backend, 빈 값은 herdr)의 동작으로 다룹니다(docs/guides/session-backends.md).
project_root="$ROOT"
source "$HERE/../lifecycle/_lifecycle_common.sh"
source "$HERE/../lifecycle/_tasks_index.sh"
source "$HERE/../lifecycle/session_launch.sh"
STATE="$(fr_do_state_dir)" || exit 1
REPORT="$STATE/reports/$slug-relaunch.md"
LOG="$STATE/relaunch.log"

archive_report() {
  local stamp dst n=2
  [[ -f "$REPORT" ]] || return 0
  mkdir -p "$STATE/waves/closed" || return 0
  stamp="$(date +%Y%m%d-%H%M)"
  dst="$STATE/waves/closed/$slug-$stamp-relaunch.md"
  while [[ -e "$dst" ]]; do dst="$STATE/waves/closed/$slug-$stamp-relaunch-$n.md"; n=$((n + 1)); done
  mv "$REPORT" "$dst" && echo "보고 보관: $dst"
}
# 전제가 어긋남 — 탭·promote 를 건드리지 않았습니다. 보고를 보관해 같은 요청을 다시 처리하지 않게 합니다.
not_relaunched() { archive_report; echo "NOT-RELAUNCHED $slug ($1)"; exit 1; }
one_line() { printf '%s' "$1" | tr '\n\t' '  '; }

# 2. 전환 요청 보고
if [[ ! -f "$REPORT" || ! -s "$REPORT" ]]; then
  echo "RELAUNCH-NOOP $slug (전환 요청 보고 없음)"; exit 0
fi

# 3. 전제 — 탭을 닫은 뒤에는 되돌릴 수 없으므로 promote 를 멈추게 할 조건을 여기서 모두 가립니다.
LIST="$STATE/active.tsv"
# 문자열로 비교합니다. awk 는 숫자 모양 값끼리 숫자로 비교해 01 과 1 을 같게 봅니다.
awk -F'\t' -v s="$slug" '($1 "") == (s "") { f = 1 } END { exit f ? 0 : 1 }' "$LIST" 2>/dev/null \
  || not_relaunched "감시 목록(active.tsv)에 없는 줄기"
wt="$(fr_do_worktree_of "$slug" 2>/dev/null)" || wt=""
[[ -n "$wt" && -d "$wt" ]] || not_relaunched "브랜치 fr/$slug 의 worktree 없음"
ts="$wt/rd-workflow-workspace/.lifecycle/task-state"
st="$(awk -F'=' '$1=="status"{sub(/^[^=]+=/,""); print; exit}' "$ts" 2>/dev/null)" || st=""
[[ "$st" == "구현 대기" ]] || not_relaunched "작업 상태가 구현 대기가 아님: ${st:-읽지 못함}"
dirty="$(git -C "$wt" status --porcelain -- rd-workflow-workspace/.lifecycle/task-state 2>/dev/null)" \
  || not_relaunched "worktree 의 git 상태를 읽지 못함"
[[ -z "$dirty" ]] || not_relaunched "task-state 에 커밋하지 않은 변경이 있음"
agent="$(tasks_index_get "$slug" agent 2>/dev/null)" || agent=""
case "$agent" in ""|claude) ;; *) not_relaunched "실행 AI 가 Claude 가 아님: $agent" ;; esac
hf="$(session_handoff_file_path "$wt")"
mark="$(grep -m1 -E '^<!-- rd-relaunch: model=[^ ]+ effort=[^ ]* -->$' "$hf" 2>/dev/null)" || mark=""
[[ -n "$mark" ]] || not_relaunched "인계 파일에 구현 모델 표시 줄 없음: $hf"
model="${mark#<!-- rd-relaunch: model=}"; model="${model%% *}"
effort="${mark#* effort=}"; effort="${effort% -->}"
launch="$(tasks_index_get "$slug" launch 2>/dev/null)" || launch=""
[[ "$launch" == ok ]] || not_relaunched "기동 결과가 ok 가 아님(${launch:-없음}) — 확인: bash rd-workflow/scripts/rd task resolve-launch $slug"
be="$(tasks_index_get "$slug" launch-backend 2>/dev/null)" || be=""
[[ -n "$be" ]] || be=herdr
case "$be" in herdr|hc) ;; *) not_relaunched "백엔드 $be 는 설계 탭을 닫지 않음" ;; esac
session_backend_usable "$be" || not_relaunched "이 셸에서 $be 를 쓸 수 없음"

# 4. 설계 세션이 작업 중이면 기다립니다(close.sh 와 같은 규칙).
name="$(fr_do_agent_name "$slug")"
sst=""
if session_backend_has "$be" status; then
  sst="$(session_backend_call "$be" status "$name" </dev/null 2>/dev/null)" || sst=""
  sst="${sst%%$'\t'*}"
fi
if [[ "$sst" == working ]]; then
  wait_s="${RD_FR_DO_RELAUNCH_WAIT:-60}"
  [[ "$wait_s" =~ ^[0-9]+$ ]] && wait_s=$((10#$wait_s)) || wait_s=60
  if [[ "$wait_s" -eq 0 ]]; then
    echo "세션을 기다리지 않음: $slug — 세션이 작업 중 (RD_FR_DO_RELAUNCH_WAIT=0)"
  else
    echo "세션을 기다림: $slug — 세션이 작업 중 (최대 ${wait_s}초)"
    wrc=0; session_backend_call "$be" wait "$name" "$wait_s" </dev/null >/dev/null 2>&1 || wrc=$?
    [[ "$wrc" -eq 0 ]] || echo "세션을 더 기다리지 않음: $slug — 종료 코드 $wrc (최대 ${wait_s}초)"
  fi
fi

# 5. 설계 탭 닫기 — 판정 규칙은 session_tab_close_if_ended 그대로입니다. 일시 조회 실패를 흡수하려고 세 번까지 시도합니다.
try=1
while :; do
  crc=0; why="$(session_tab_close_if_ended "$slug" </dev/null 2>/dev/null)" || crc=$?
  case "$crc" in
    0) echo "설계 탭 닫음: $slug"; break ;;
    2) echo "설계 탭 이미 없음: $slug"; break ;;
  esac
  if [[ "$try" -ge 3 ]]; then
    why="$(one_line "${why:-탭을 닫지 않음}")"
    echo "RELAUNCH-RETRY $slug ($why)"; exit 1
  fi
  try=$((try + 1)); sleep 2
done

# 6. 설계 세션이 사라졌는지 봅니다. promote 는 살아 있거나 판정할 수 없는 세션 위에 새로 띄우지 않습니다.
i=0
while [[ "$i" -lt 10 ]]; do
  [[ "$(session_probe "$slug" "$wt" "$be" 2>/dev/null)" == dead ]] && break
  sleep 1; i=$((i + 1))
done

# 7. promote 재호출 — 색인 락이 잠깐 점유돼 있으면(다른 줄기의 발행·정리) 3초 뒤 다시, 모두 세 번까지.
tb="$(tasks_index_get "$slug" target-branch 2>/dev/null)" || tb=""
args=(--short-title "$slug" --size small --handoff "$hf")
[[ -n "$tb" ]] && args+=(--target-branch "$tb")
envs=(RD_SESSION_MODEL="$model")
[[ -n "$effort" ]] && envs+=(RD_SESSION_EFFORT="$effort")
try=1
while :; do
  printf '=== %s %s (시도 %s)\n' "$slug" "$(date '+%Y-%m-%d %H:%M:%S')" "$try" >> "$LOG"
  prc=0; out="$(env "${envs[@]}" bash rd-workflow/scripts/lifecycle/promote.sh "${args[@]}" </dev/null 2>&1)" || prc=$?
  printf '%s\n' "$out" >> "$LOG"
  summary="$(printf '%s\n' "$out" | grep '^promote: 세션 기동' | tail -n 1)"
  sel="$(printf '%s\n' "$out" | grep '^promote: 다음 기동에 사용할 모델' | tail -n 1)"
  echo "$slug: promote rc=$prc ${summary:-(기동 결과 줄 없음 — $LOG 확인)}"
  [[ -z "$sel" ]] || echo "$slug: ${sel#promote: }"
  if [[ "$prc" -eq 1 && "$out" == *"다른 작업이 색인을 쓰는 중입니다"* && "$try" -lt 3 ]]; then
    try=$((try + 1)); sleep 3; continue
  fi
  break
done

# 8. 결과
case "$summary" in
  "promote: 세션 기동 결과 — ok"*)
    if [[ "$prc" -eq 0 ]]; then archive_report; echo "RELAUNCHED $slug"; exit 0; fi ;;
esac
case "$summary" in
  "promote: 세션 기동 결과 — ok"*|"promote: 세션 기동 결과 — unknown"*|"promote: 세션 기동 성공 / 상태 기록 미완료"*)
    archive_report
    echo "확인: bash rd-workflow/scripts/rd task resolve-launch $slug"
    echo "RELAUNCH-UNCONFIRMED $slug"; exit 0 ;;
esac
why="$summary"
[[ -n "$why" ]] || why="$(printf '%s\n' "$out" | grep . | tail -n 1)"
why="$(one_line "${why:-promote 출력 없음}")"
archive_report
retry="cd $(printf '%q' "$ROOT") && $(printf '%q ' "${envs[@]}")bash rd-workflow/scripts/lifecycle/promote.sh$(printf ' %q' "${args[@]}")"
echo "다시 띄우기: ($retry)"
echo "직접 열기: $(session_launch_command "$wt" "$slug" "$model" "$effort" 2>/dev/null)"
echo "붙여 넣을 인계 문구:"
session_handoff_text "$slug" "$wt/REQUEST.md" "$wt" "$hf"
echo
echo "기록: $LOG"
echo "RELAUNCH-FAILED $slug ($why)"
exit 1
