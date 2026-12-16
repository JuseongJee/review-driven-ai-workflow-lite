#!/usr/bin/env bash
# 발행을 마친 줄기 정리: 기본 체크아웃 갱신 → (줄기가 작업 중이면 기다림) → rd task list(작업 탭·worktree·브랜치 정리) → 판정 → CLOSED 면 감시 목록에서 빼기.
# CLOSED 면 reports/<slug>-question.md·<slug>-closing.md 를 waves/closed/<slug>-<YYYYMMDD-HHMM>-<종류>.md 로 옮깁니다(같은 slug 재사용 시 옛 보고 오판 방지).
# 사용: bash rd-workflow/scripts/fr_do/close.sh <slug> [--stale]
#   --stale: pick.sh 의 stale 줄(낡은 감시 목록 줄) 정리용. 로컬 브랜치 fr/<slug> 가 다시 있으면 낡은 줄이 아니므로
#            worktree·목록을 건드리지 않고 NOT-CLOSED 로 끝냅니다. 줄기 세션을 조회하거나 기다리지 않습니다. 에이전트 이름은
#            같은 이름을 쓰는 다른 줄기(다른 체크아웃 포함)의 것일 수 있고, 낡은 줄기의 세션은 이미 끝나 있습니다.
# 이 스크립트는 탭을 직접 닫지 않습니다. 이 줄기의 작업 탭은 rd task list --close-tab-only <slug> 의 지연 정리가 lifecycle/session_launch.sh 의
#   session_tab_close_if_ended 규칙으로 닫습니다 — 발행을 마친 작업의 탭이 pane 하나이고, 탭 안 세션이 모두 입력 대기(idle·done)이며,
#   입력창에 보내지 않은 글이 없을 때. 작업 중·승인·질문 창인 세션의 탭은 닫히지 않고 rd task list 의 보류 줄에 사유가 붙습니다.
# 마감 보고를 쓴 줄기가 아직 마지막 응답을 쓰는 중(working)이면 rd task list 전에 줄기 백엔드의 기다리기 동작으로 기다립니다
#   (herdr 는 herdr agent wait, herdr app 은 hc wait — docs/guides/session-backends.md). 백엔드는 작업 색인의 launch-backend(빈 값은 herdr)입니다.
#   상한은 RD_FR_DO_CLOSE_WAIT 초(기본 60, 0 이면 기다리지 않음). 에이전트 이름은 fr_do_agent_name <slug>(32자 초과 slug 는 잘린 이름).
set -u
slug="${1:?slug 필요}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/_state.sh"
ROOT="$(fr_do_main_root)" || exit 1
cd "$ROOT" || exit 1
# 줄기의 세션은 그 줄기를 띄운 백엔드(작업 색인의 launch-backend, 빈 값은 herdr)의 동작으로 읽습니다.
#   동작 표: docs/guides/session-backends.md. 색인은 기준 체크아웃의 저장소 것을 읽습니다(project_root).
project_root="$ROOT"
source "$HERE/../lifecycle/_lifecycle_common.sh"
source "$HERE/../lifecycle/_tasks_index.sh"
source "$HERE/../lifecycle/session_launch.sh"
STATE="$(fr_do_state_dir)" || exit 1
LIST="$STATE/active.tsv"
if [[ -n "$(git remote)" ]]; then
  git pull -q --ff-only || { echo "NOT-CLOSED $slug (git pull --ff-only 실패)"; exit 1; }
fi
# --stale 은 git pull 뒤, 목록·worktree 정리 전에 확인합니다. git pull 이 도는 동안 브랜치가 다시 생겨도 잡습니다.
if [[ "${2:-}" == --stale ]] && git show-ref --verify --quiet "refs/heads/fr/$slug"; then
  echo "NOT-CLOSED $slug (로컬 브랜치 fr/$slug 가 다시 있음 — 낡은 줄이 아니라 정리하지 않음)"; exit 1
fi
if [[ "${2:-}" == --stale ]]; then
  echo "탭 건드리지 않음: $slug (낡은 줄 정리)"
else
  name="$(fr_do_agent_name "$slug")"
  be="$(tasks_index_get "$slug" launch-backend 2>/dev/null)" || be=""
  [[ -n "$be" ]] || be=herdr
  # 상태를 읽지 못하면(동작이 없는 백엔드·판정 불가) 기다리지 않고 rd task list 로 넘어갑니다.
  st=""
  if session_backend_has "$be" status; then
    st="$(session_backend_call "$be" status "$name" </dev/null 2>/dev/null)" || st=""
    st="${st%%$'\t'*}"
  fi
  if [[ "$st" == working ]]; then
    wait_s="${RD_FR_DO_CLOSE_WAIT:-60}"
    [[ "$wait_s" =~ ^[0-9]+$ ]] && wait_s=$((10#$wait_s)) || wait_s=60
    if [[ "$wait_s" -eq 0 ]]; then
      echo "세션을 기다리지 않음: $slug — 세션이 작업 중 (RD_FR_DO_CLOSE_WAIT=0)"
    else
      echo "세션을 기다림: $slug — 세션이 작업 중 (최대 ${wait_s}초)"
      # 백엔드가 상태를 지켜보다 작업 중이 끝나면(idle·done·blocked) rc 0, 상한이 지나면 0 이 아닌 값으로 끝납니다
      #   (herdr agent wait 는 rc 1 과 오류 코드 timeout).
      wcmd="herdr agent wait"; [[ "$be" == hc ]] && wcmd="hc wait"
      wrc=0; session_backend_call "$be" wait "$name" "$wait_s" </dev/null >/dev/null 2>&1 || wrc=$?
      # 탭을 닫을지는 이어지는 rd task list 가 그때 상태로 정하고 그 출력으로 알립니다. 이 줄은 기다림이 어떻게 끝났는지만 알립니다.
      [[ "$wrc" -eq 0 ]] || echo "세션을 더 기다리지 않음: $slug — $wcmd 종료 코드 $wrc (최대 ${wait_s}초)"
    fi
  fi
fi
# rd task list 는 저장소 전체의 정리 대기 작업(worktree·브랜치)을 정리합니다. --close-tab-only 로 탭은 이 줄기의 것만 닫습니다
#   (사용자 결정 2026-12-05). 다른 작업의 세션이 worktree 를 잡고 있으면 그 작업은 「정리 보류 … (탭: 다른 작업의 마감 정리라 닫지 않음)」
#   으로 남고 다음 rd task list 가 닫습니다. 다른 작업의 정리·보류 줄도 넘깁니다.
bash rd-workflow/scripts/rd task list --close-tab-only "$slug" </dev/null 2>&1 | grep -E "정리|보류|진행 중|탭 닫음" || true
if [[ -z "$(fr_do_worktree_of "$slug" 2>/dev/null || true)" ]] && ! git show-ref --verify --quiet "refs/heads/fr/$slug"; then
  if [[ -f "$LIST" ]]; then
    # 문자열로 비교합니다. awk 는 숫자 모양 값끼리 숫자로 비교해 01 과 1 을 같게 봅니다.
    awk -F'\t' -v s="$slug" '($1 "") != (s "")' "$LIST" > "$LIST.tmp.$$" && mv "$LIST.tmp.$$" "$LIST"
  fi
  stamp="$(date +%Y%m%d-%H%M)"
  for kind in question closing; do
    src="$STATE/reports/$slug-$kind.md"
    [[ -f "$src" ]] || continue
    mkdir -p "$STATE/waves/closed"
    dst="$STATE/waves/closed/$slug-$stamp-$kind.md"; n=2
    while [[ -e "$dst" ]]; do dst="$STATE/waves/closed/$slug-$stamp-$kind-$n.md"; n=$((n + 1)); done
    mv "$src" "$dst" && echo "보고 보관: $dst"
  done
  echo "감시 중: $(cut -f1 "$LIST" 2>/dev/null | tr '\n' ' ')"
  echo "CLOSED $slug"
else
  echo "감시 중: $(cut -f1 "$LIST" 2>/dev/null | tr '\n' ' ')"
  echo "NOT-CLOSED $slug (worktree 또는 로컬 브랜치 fr/$slug 가 남음)"; exit 1
fi
