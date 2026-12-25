#!/usr/bin/env bash
set -euo pipefail

# 판정이 필요 없는 입력은 라이브러리를 source 하기 전에 끝낸다 (도구 호출 대기 감소).
# commit_target_roots 의 1단 필터와 같은 통과 집합이다(JSON 표기 기준) — 과탐은 그 함수가 판정한다.
# 문자를 지우는 `${s//패턴/}` 는 bash 3.2 에서 입력 길이의 제곱으로 느려 정규식 하나로 찾는다.
_hook_input="$(cat)"; _hook_input_read=1
_g='([\'"'"'"]|\\\\\\n)*'                 # 글자 사이 틈: 따옴표, 또는 JSON 의 `\\\n`(원 명령의 백슬래시+개행)
_re="c${_g}o${_g}m${_g}m${_g}i${_g}t"
_lc_set="${LC_ALL+1}"; _lc_val="${LC_ALL-}"; LC_ALL=C   # 바이트 단위로 비교(로캘별 해석 차이 제거)
if [[ $_hook_input =~ $_re || "$_hook_input" == *\$\'* || "$_hook_input" == *\\u* ]]; then _probe_hit=1; else _probe_hit=0; fi
if [[ -n "$_lc_set" ]]; then LC_ALL="$_lc_val"; else unset LC_ALL; fi
[[ "$_probe_hit" == 1 ]] || exit 0

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(cd "${script_dir}/../../.." && pwd)"
source "${script_dir}/_guard_common.sh"

read_hook_input
cmd="$(extract_json_field "command")"

# command가 비어있으면 통과
[[ -z "$cmd" ]] && exit 0

# 판정할 커밋 루트 계산 (인용·heredoc·명령 치환 인식 — _guard_common.sh). 0줄이면 통과.
# 1단 필터는 commit_target_roots 가 단일 소유자로 갖는다. 커밋 위치의 worktree 마다 따로 판정한다.
roots="$(commit_target_roots "$cmd" "archive_gate")" || commit_scan_off_exit "$?"
[[ -z "$roots" ]] && exit 0

# chained_command_notice — 명령에서 커밋 앞에 다른 단계가 이어져 있으면, 이 판정이 그 단계를
# 실행하기 전 상태로 이뤄졌음을 알린다 (FR archive-gate-chained-command-precheck).
# hook 은 Bash 명령 전체가 실행되기 전에 한 번 돈다. 그래서 `rd task set-status … && git commit` 이나
# `prepare_review_pipeline.sh … && git commit` 의 앞 단계(상태 전이·리뷰 세션 생성·fr-done)는 판정에
# 반영되지 않는다. 앞 단계 뒤 상태를 흉내 내 판정하지 않는 것이 결정이다 — 앞 단계가 실패하거나
# 흉내 낼 수 없는 단계(세션 생성)가 있어 통과 구멍이 생긴다. 판정은 그대로 두고 안내만 덧붙인다.
# 첫 `commit` 앞부분만 본다 — 커밋 메시지 안의 `;`·`&&` 에는 붙지 않게 하기 위해서다.
# `cd x && git commit` 처럼 상태와 무관한 앞 단계에도 붙지만 안내 두 줄이 더 나올 뿐이다.
chained_command_notice() {
  local pre="${cmd%%commit*}"
  case "$pre" in
    *'&&'*|*';'*|*'|'*|*$'\n'*) ;;
    *) return 0 ;;
  esac
  echo "[guard] 이 판정은 명령을 실행하기 전의 상태(Status·리뷰 세션·Source FR)로 했습니다. 커밋 앞에 &&·; 등으로 이어 붙인 단계(상태 전이·리뷰 세션 생성·fr-done 등)는 아직 반영되지 않았습니다." >&2
  echo "[guard] 앞 단계를 먼저 따로 실행한 뒤 커밋을 다시 실행하세요." >&2
}

# pending_out_of_records_report — `PR 검토 중`·`아카이브 보류` 판정에서 걸린 파일을 보입니다(표시용 — 판정은 rd_commit_scope_all_records 가 합니다). 대상도 판정과 같은
# index ∪ 워킹트리(추적 파일)이고, rename 은 --no-renames 로 옛·새 경로를 따로 받아 양쪽을 봅니다.
pending_out_of_records_report() {
  local root list
  root="$(rd_repo_root 2>/dev/null)" || return 0
  list="$( { git -C "$root" diff --cached -z --no-renames --name-only; git -C "$root" diff -z --no-renames --name-only; } 2>/dev/null \
    | while IFS= read -r -d '' p; do rd_path_is_record "$p" || printf '%s\n' "$p"; done | LC_ALL=C sort -u )" || list=""
  _rd_paths_report "[guard]   " "$list"
}

_judge_root() {
# --- 이 게이트의 실제 적용 범위 (spec §2.5.3, 리뷰 F2 — 정직한 기술) ---
# 이 게이트는 REQUEST 가 없거나 Source FR 이 비면 통과하고, `아카이브 보류` 상태의
# 기록 전용 커밋도 통과한다. 정규 마감은 이 두 경로를 지나므로 **이 게이트는 마감
# 누락의 최종 보장이 아니다.** 실제로 막는 것은 「Source FR 이 남아 있는 REQUEST 로
# 아카이브 커밋을 시도하는 경우」 하나이며, 이 변경의 값은 그 범위 안에서 1건만
# 보던 것을 전부 보게 하는 것이다. 최종 보장은 절차(`rd task fr-done` 호출)와
# 발행 후 보고에 있다.
# 판정 파일(`_fr_status.sh`)은 모든 조기 통과 경로를 지난 뒤, Source FR status 판정 직전에만
# 로드한다. 로드 실패는 그 시점의 차단 사유다.

# REQUEST.md에서 Source FR 추출
request_file="${project_root}/REQUEST.md"
[[ ! -f "$request_file" ]] && return 0

# Source FR 추출·해석 — _state_common.sh 단일 구현에 위임한다 (복수 표현 지원).
#   from_request_list 가 '## Source FR' 절의 원문을 전부(줄 단위) 반환하고
#   ('- ' 리스트 접두는 벗기지 않은 채 — 접두 제거는 resolve 단계 0 의 책임),
#   resolve_list 가 각 줄을 canonical path 로 정규화한다.
raw_source_fr_list="$(source_fr_from_request_list "$request_file")"

# 값이 없으면 아카이브 불필요 → 통과
[[ -z "$raw_source_fr_list" ]] && return 0

# diff review가 통과했는지 확인
review_dir="$(get_latest_diff_review_dir)"
[[ -z "$review_dir" ]] && return 0

# diff review 가 미종결이면 통과시킨다 — 이 시점은 아직 archive 단계가 아니다
# (구현 중 iteration commit 등). 발행 자체의 차단은 `archive.sh` 가 부르는
# `archive_review_precheck` 가 종결 마커로 수행한다.
#   여기를 fail-closed 로 막지 않는 것이 계약이다. `archive.sh
#   --force-skip-review-check` 로 사유를 남기고 발행하는 예외 종결 경로에는 종결
#   마커가 없다. 커밋 단계에서 막으면 그 경로가 `archive.sh` 에 도달하지 못해,
#   예외 종결의 사유를 audit log 에 남길 방법이 사라진다.
#   단, 판정 프로그램 자체가 없어 판정하지 못한 경우는 조용히 지나가지 않는다.
#   그 상태는 「아직 archive 단계가 아니다」가 아니라 「검사를 할 수 없었다」이고,
#   여기서 exit 0 로 빠지면 아래 Source FR 검사가 통째로 생략된 사실이 아무 데도
#   남지 않는다. 통과 정책은 그대로 두고 사실만 알린다.
if ! is_review_session_resolved "$review_dir"; then
  case "${RD_REVIEW_UNRESOLVED_REASON-}" in
    parser-missing:*)
      printf '[guard] 경고: 리뷰 종결 판정 프로그램이 없어 이 커밋의 Source FR 검사를 건너뜁니다.\n' >&2
      printf '[guard]   찾은 경로: %s\n' "${RD_REVIEW_UNRESOLVED_REASON#parser-missing:}" >&2
      printf '[guard]   rd-workflow 배치가 불완전합니다 — hooks 디렉터리에 _open_issues.awk 가 있는지 확인하세요.\n' >&2
      ;;
  esac
  return 0
fi

# --- 여기서부터가 archive 커밋 경로다 ---
# 값이 있는데 해석에 실패하면 차단한다 (fail-closed).
#   종전에는 파일을 못 찾으면 검증을 건너뛰고 통과시켰다. 그 결과 표기가 어긋난
#   REQUEST 에서는 이 게이트가 통째로 꺼져, promote 의 '-' 기록과 함께 안전장치가
#   둘 다 무력화됐다.
#   이 판정을 review 종결 확인보다 **뒤**에 두는 것이 계약이다. 앞에 두면 세션이
#   없거나 미종결인 상태의 커밋(구현 중 iteration commit 등)까지 막혀, 게이트가
#   'archive 커밋 차단' 이라는 적용 범위를 벗어난다.
#   해석 실패 항목은 첫 건에서 멈추지 않고 전부 열거한다(사람이 한 번에 고쳐야
#   한다) — 실패 메시지는 source_fr_resolve_list 가 이미 stderr 에 낸다.
if ! source_fr_list="$(source_fr_resolve_list "$raw_source_fr_list" "$project_root")"; then
  echo "[guard] 위 Source FR 항목을 해석할 수 없어 아카이브 커밋을 막습니다." >&2
  echo "[guard] REQUEST.md 의 ## Source FR 을 다음 형식으로 고치세요:" >&2
  echo "[guard]   rd-workflow-workspace/backlog/items/<파일>.md" >&2
  chained_command_notice
  gate_root_notice --cd-hint
  # reason: Source FR 항목을 canonical path 로 해석할 수 없어 아카이브 커밋을 막은 분기.
  guard_deny "pre_commit_archive_gate.unresolved-source-fr"
fi
[[ -z "$source_fr_list" ]] && return 0

# --- 리뷰 종결 뒤 작업이 다시 열린 Status (구현 중·검증 중) ---
# 정규 아카이브 기록 커밋은 seal 직후 `아카이브 보류` 에서만 일어난다 (PUBLISH.md 「`아카이브
# 보류` — 리뷰 종결과 발행 사이」 절의 순서). `구현 중`·`검증 중` 의 커밋은 아카이브 커밋이 아니므로 Source FR 미완료
# 판정으로 막지 않는다 — 외부 검증 대기 중 작업물 보존과 리뷰 후 재작업을 위해서다.
# 허용은 두 값의 **명시적 열거(정확 일치)** 다. 부정 비교를 쓰지 않으며, 그 밖의 값(빈 값·
# 알 수 없는 값 포함)은 아무것도 하지 않고 아래 기존 판정으로 떨어진다 (fail-closed 유지).
# 이 게이트는 마감 누락의 최종 보장이 아니다 (파일 머리 주석) — 그 성격은 바뀌지 않는다.
case "$(state_read_field "status")" in
  "구현 중"|"검증 중")
    echo "[guard] Status '$(state_read_field "status")' — 리뷰 종결 뒤 작업이 다시 열린 상태라 이 커밋을 허용합니다. 보호 트리를 바꾸면 재리뷰·재seal 이 필요합니다." >&2
    return 0
    ;;
esac

# --- PR 검토 중 상태 (spec D11) ---
# 팀 PR 검토를 기다리는 동안은 `아카이브 보류` 와 같은 모양으로 판정합니다: 커밋 변경이 전부
# 기록 경로이면 허용, 그 밖(판정 불가 rc 2 포함)은 차단입니다. 경로 판정은 기록 경로 목록을
# 소유한 rd_commit_scope_all_records 에 위임합니다. 이 분기도 `done|dropped` 조기 통과보다 앞입니다.
if [[ "$(state_read_field "status")" == "PR 검토 중" ]]; then
  if rd_commit_scope_all_records; then
    pr_rc=0
  else
    pr_rc=$?
  fi
  if [[ "$pr_rc" == 0 ]]; then
    return 0
  fi
  if [[ "$pr_rc" == 1 ]]; then
    echo "[guard] PR 검토 중이지만 커밋 대상 변경에 기록 경로 밖의 파일이 있습니다." >&2
    pending_out_of_records_report
  else
    echo "[guard] 커밋 대상 변경이 기록 경로 안인지 판정할 수 없어 차단합니다." >&2
  fi
  echo "[guard] PR 검토 중에는 코드를 바꾸지 않습니다. 고치려면 bash rd-workflow/scripts/rd task set-status \"구현 중\"" >&2
  chained_command_notice
  gate_root_notice --cd-hint
  # reason: PR 검토 중 상태에서 기록 경로 밖 변경(또는 판정 불가)을 커밋하려 해 막은 분기.
  guard_deny "pre_commit_archive_gate.pr-review-out-of-scope"
fi

# --- 아카이브 보류 상태의 기록 커밋 예외 (spec §4.3) ---
# task-state status 가 `아카이브 보류` 이면, 커밋에 들어갈 수 있는 변경이 전부 제외 경로(§2.1)
# 안일 때만 통과시킵니다. 그래야 §4.2 정상 경로(seal → 상태 전이 → 기록 커밋)가 성립합니다.
#
# **이 분기는 아래 `done|dropped` 조기 통과보다 반드시 앞에 있어야 합니다.** 정상 archive
# content commit 은 바로 그 커밋에서 FR status 를 `done` 으로 바꾸므로, 순서가 뒤바뀌면
# 워킹트리의 `done` 표기 하나로 이 제한이 통째로 우회됩니다.
#
# 상태는 워킹트리의 task-state 파일에서 읽습니다(index도 HEAD 도 아님) — 전이가 커밋 없이
# 즉시 반영되어야 순환이 생기지 않기 때문입니다.
# 경로 판정은 rd_commit_scope_all_records 한 곳에 위임합니다 — 허용 목록(RD_RECORD_PATHS)을
# 여기에 다시 적지 않습니다. 두 곳이 어긋나면 "커밋은 되는데 발행에서 막히는" 상태가 생깁니다.
# 환경변수로 이 게이트를 우회하는 경로는 만들지 않는 것이 계약입니다(AC 26).
pending_block=0
if [[ "$(state_read_field "status")" == "아카이브 보류" ]]; then
  # 3값 반환: 0=전부 기록 경로, 1=밖에 있는 것 존재, 2=판정 불가.
  # 2 는 통과가 아니라 차단입니다(fail-closed).
  if rd_commit_scope_all_records; then
    records_rc=0
  else
    records_rc=$?
  fi
  case "$records_rc" in
    0)
      return 0
      ;;
    1)
      echo "[guard] 아카이브 보류 상태이지만 커밋 대상 변경에 기록 경로 밖의 파일이 있습니다." >&2
      pending_out_of_records_report
      pending_block=1
      ;;
    *)
      echo "[guard] 커밋 대상 변경이 기록 경로 안인지 판정할 수 없어 차단합니다." >&2
      pending_block=1
      ;;
  esac
fi

# `아카이브 보류` 에서 기록 경로 밖의 변경을 커밋하려 할 때의 안내. Source FR 이 전부 done 인
# 경로와 미완료인 경로가 같은 안내를 내도록 한 곳에 둔다 — 외부 검증 대기 중에는 Source FR 이
# 아직 미완료이므로 미완료 경로가 이 기능의 주된 시나리오다.
pending_out_of_scope_guidance() {
  echo "[guard] 아카이브 보류 상태에서는 기록 경로 밖의 변경을 커밋할 수 없습니다." >&2
  echo "[guard] 코드 변경이 필요하면 상태를 '구현 중' 으로 되돌리고 리뷰를 다시 받으세요:" >&2
  echo "[guard]   bash rd-workflow/scripts/rd task set-status \"구현 중\"" >&2
  echo "[guard] 외부 검증 대기라 작업물만 보존하려면 'rd task set-status \"검증 중\"' 후 커밋하세요:" >&2
  echo "[guard]   bash rd-workflow/scripts/rd task set-status \"검증 중\"" >&2
}

# --- Source FR 전부의 status 확인 (AC C-16) ---
# 실존은 source_fr_resolve_list 가 이미 보장하므로 여기서 다시 확인하지 않는다.
# done/dropped/awaiting-merge(PR 머지 대기 — 구현은 끝났고 작업 기록은 마감한다) 가 아닌 FR 이 하나라도 있으면 첫 건에서 멈추지 않고 전부 모은다 —
# 사람이 REQUEST 아카이브 전에 한 번에 고칠 수 있어야 한다.
# 판정 규칙은 공용 `_fr_status.sh` 가 소유한다 (값 = 첫 `- status:` 줄의 첫 토큰, 없으면
# `- 상태:` 보충). 이 로드를 위쪽 조기 통과 경로보다 앞에 두지 않는 것이 계약이다 — 앞에
# 두면 REQUEST·세션이 없는 iteration commit 까지 판정 파일 부재로 막힌다. 여기서는
# 이미 archive 커밋 경로이므로, 판정 파일을 못 읽으면 통과시키지 않고 차단한다.
fr_status_lib="${script_dir}/../_fr_status.sh"
# shellcheck disable=SC1090
# 없는 파일을 바로 source 하면 set -e 아래에서 bash 3.2 가 `if !` 안에서도 셸을 끝내므로
# 읽을 수 있는지를 먼저 본다.
if ! { [[ -r "$fr_status_lib" ]] && source "$fr_status_lib" 2>/dev/null; } || [[ -z "${FR_STATUS_AWK:-}" ]]; then
  echo "[guard] FR status 판정 파일을 읽지 못해 아카이브 커밋을 막습니다: ${fr_status_lib}" >&2
  echo "[guard] rd-workflow 배치가 불완전합니다 — rd-workflow/scripts/_fr_status.sh 가 있는지 확인하세요." >&2
  chained_command_notice
  gate_root_notice --cd-hint
  # reason: FR status 판정 파일(_fr_status.sh)을 읽지 못해 아카이브 커밋을 막은 분기.
  guard_deny "pre_commit_archive_gate.fr-status-lib-missing"
fi
fr_status_awk_vars

incomplete=""
while IFS= read -r fr; do
  [[ -z "$fr" ]] && continue
  fr_file="${project_root}/${fr}"
  frs_out=""
  if [[ -r "$fr_file" ]] && frs_out="$(awk "${FR_STATUS_AWK_ARGS[@]}" "$FR_STATUS_AWK"'
      BEGIN { frs_init(); frs_reset() }
      { frs_feed($0, NR) }
      END { printf "%s\034%s\n", frs_value(), frs_src_raw() }
    ' "$fr_file")"; then
    frs_v="${frs_out%%$'\034'*}"
    frs_raw="${frs_out#*$'\034'}"
    if [[ "$frs_v" == "done" || "$frs_v" == "dropped" || "$frs_v" == "awaiting-merge" ]]; then
      continue
    fi
    if [[ -z "$frs_v" ]]; then
      frs_shown="(값 없음)"
    elif [[ "$frs_raw" != "$frs_v" ]]; then
      frs_shown="'${frs_v}' (원문: '${frs_raw}')"
    else
      frs_shown="'${frs_v}'"
    fi
  else
    frs_shown="(읽기 실패)"
  fi
  incomplete="${incomplete:+${incomplete}$'\n'}${fr}"$'\t'"${frs_shown}"
done <<< "$source_fr_list"

if [[ -z "$incomplete" ]]; then
  # 보류 분기에서 이미 차단이 확정된 경우에만 여기로 옵니다.
  # 종전에는 이 조기 통과가 보류 분기보다 앞에 있어 제한이 사실상 죽어 있었습니다.
  if [[ "$pending_block" == "0" ]]; then
    return 0
  fi
  pending_out_of_scope_guidance
  chained_command_notice
  gate_root_notice --cd-hint
  # reason: `아카이브 보류` 상태에서 기록 경로 밖의 변경을 커밋하려 한 분기.
  guard_deny "pre_commit_archive_gate.pending-out-of-scope"
fi

echo "[guard] diff review가 통과했지만 REQUEST 아카이브가 완료되지 않았습니다." >&2
while IFS=$'\t' read -r fr fr_status; do
  [[ -z "$fr" ]] && continue
  echo "[guard] Source FR '${fr}'의 status가 ${fr_status}입니다 (done/dropped 필요, PR 머지를 기다리면 awaiting-merge)." >&2
done <<< "$incomplete"
if [[ "$pending_block" == "1" ]]; then
  # 아카이브 보류 + 기록 경로 밖 변경: 지금 아카이브하라는 안내는 틀린 다음 행동이다 (외부 검증이
  # 끝나기 전에 발행하게 된다). 보류 상태의 복구 경로를 안내한다.
  pending_out_of_scope_guidance
elif [[ "$(state_read_field "status")" == "diff review 대기" ]]; then
  # 종결된 세션이 최신인데 `diff review 대기` 로 커밋하는 경우는 둘이다: seal 을 빠뜨렸거나,
  # 종결 뒤 고친 내용을 재확인받으려는 중이다. 어느 쪽도 「아카이브를 먼저」 가 다음 행동이 아니다.
  review_rel="${review_dir#${project_root}/}"
  # Status 는 위 종결 판정(is_review_session_resolved)이 읽은 값을 그대로 씁니다.
  review_status="${RD_REVIEW_SESSION_STATUS-}"
  review_head="$(awk '$0=="## Branch Context"{f=1;next} f&&/^## /{exit} f&&index($0,"- review-head-oid:")==1{sub(/^[^:]*:[ \t]*/,"");sub(/[ \t]+$/,"");print;exit}' "${review_dir}/SESSION.md" 2>/dev/null || true)"
  [[ -n "$review_head" ]] || review_head="<마지막으로 리뷰한 커밋>"
  # 종결에는 Reviewer 수렴과 사람의 --override 결정이 모두 있으므로 사유를 단정하지 않습니다.
  echo "[guard] 최신 final diff review 세션(${review_rel}, status=${review_status:-?})이 이미 종결됐습니다." >&2
  echo "[guard] 발행하려면 seal 뒤 기록 커밋을 하세요: rd review seal ${review_rel} → rd task set-status \"아카이브 보류\" → 커밋" >&2
  echo "[guard] 리뷰 뒤 코드를 고쳤다면 수정은 '구현 중' 에서 커밋합니다: bash rd-workflow/scripts/rd task set-status \"구현 중\"" >&2
  echo "[guard]   수정 커밋 뒤 bash rd-workflow/scripts/rd task set-status \"검증 중\" → verify_record.sh 로 검증 → bash rd-workflow/scripts/rd task set-status \"diff review 대기\"" >&2
  if [[ "$review_status" == "closed" ]]; then
    echo "[guard]   그다음 새 세션을 만들고 상태 파일을 커밋합니다 (종결 세션은 다시 열지 않습니다):" >&2
    echo "[guard]   bash rd-workflow/scripts/prepare_review_pipeline.sh diff --base ${review_head}" >&2
    # 종결 뒤 기본 브랜치를 병합했으면 위 --base 는 병합해 들어온 다른 작업의 변경까지 리뷰 대상에 넣습니다.
    echo "[guard]   종결 뒤 기본 브랜치를 병합했으면 --base 를 빼고 bash rd-workflow/scripts/prepare_review_pipeline.sh diff 로 엽니다 (--base ${review_head} 로 열면 병합해 들어온 다른 작업의 변경까지 리뷰합니다)." >&2
    echo "[guard]   그다음 새 세션의 turns/001_author.md 를 쓰고 run_review_turn.sh <새 세션> 을 실행합니다." >&2
  else
    echo "[guard]   이 상태 파일은 지금 커밋하지 않고 seal 뒤 기록 커밋에 함께 넣습니다. 바뀐 내용을 Author 턴으로 쓰고 재확인 턴을 받습니다:" >&2
    echo "[guard]   bash rd-workflow/scripts/run_review_turn.sh ${review_rel} --reopen \"<사유>\"" >&2
  fi
else
  echo "[guard] REQUEST 아카이브를 먼저 실행하세요." >&2
fi
chained_command_notice
gate_root_notice --cd-hint
# reason: diff review는 통과했지만 Source FR 중 done/dropped/awaiting-merge 가 아닌 항목이 남은 분기.
guard_deny "pre_commit_archive_gate.incomplete-source-fr"
}

while IFS= read -r _r; do
  [[ -n "$_r" ]] || continue
  # 서브셸을 `||`·`&&`·`if` 문맥 안에 두면 그 안의 set -e 가 무시된다. 바깥 -e 를 잠시 끄고
  # 서브셸 안에서 -e 를 다시 켠 채 단독 명령으로 실행한 뒤 rc 를 따로 받는다.
  set +e
  ( set -e; gate_rebind_root "$_r"; _judge_root )
  _rc=$?
  set -e
  [[ "$_rc" -eq 0 ]] || exit "$_rc"
done <<< "$roots"
exit 0
