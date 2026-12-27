#!/usr/bin/env bash
# _guard_common.sh — source 전용, 직접 실행 불가
# 워크플로 guard hook 공통 함수

[[ -z "${project_root:-}" ]] && { echo "[guard] project_root가 설정되지 않았습니다" >&2; exit 1; }

# 판정 루트 재바인딩용 기록 — source 시점 값을 보관한다 (gate_rebind_root·gate_root_notice·resolve_target_root).
hook_root_default="$project_root"
# 물리 경로 사본 — gate_root_notice 가 재바인딩된 project_root(물리 경로)와 같은 형태로 비교한다.
# (macOS 임시 폴더는 /var/… 논리 경로와 /private/var/… 물리 경로가 달라 문자열 비교가 같은 루트를 다른 루트로 본다.)
hook_root_default_phys="$(cd -P "$project_root" 2>/dev/null && pwd -P)" || hook_root_default_phys="$project_root"
# TASK_STATE_PATH·STATE_MIGRATION_BACKUP_DIR 이 env 로 들어왔으면 재바인딩해도 그 값을 유지한다.
_rd_task_state_from_env=0; [[ -n "${TASK_STATE_PATH:-}" ]] && _rd_task_state_from_env=1
_rd_backup_dir_from_env=0; [[ -n "${STATE_MIGRATION_BACKUP_DIR:-}" ]] && _rd_backup_dir_from_env=1

# --- task-state I/O (v2 2b) ---
# _state_common.sh는 project_root 검증 직후 source — $PWD fallback 불사용, project_root 보장 후 진입
# RD_GUARD_DIR: 이 파일과 같은 디렉터리의 awk 프로그램을 찾기 위한 절대 경로. archive.sh 가 락을 쥔 채 이 파일을 source 하므로 그 인자에
#   치환을 바로 쓰지 않는다 — 그 순간 Ctrl-C 로 끊기면 락 해제가 빠진다(archive.sh 의 INT trap 주석).
RD_GUARD_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$RD_GUARD_DIR/../_state_common.sh"

# is_review_session_resolved 가 실패 사유를 남기는 자리. 반환값 계약은 0/1 그대로이고
# 호출자는 메시지를 만들 때만 이 값을 읽는다 (bash 3.2 — declare -g 를 쓰지 않는다).
RD_REVIEW_UNRESOLVED_REASON=""
# is_review_session_resolved 가 읽은 세션 Status. 호출부가 같은 절을 다시 파싱하지 않고 이 값을 씁니다.
RD_REVIEW_SESSION_STATUS=""

# --- autopilot ---

is_autopilot_active() {
  [[ -f "${project_root}/.autopilot_active" ]]
}

# --- CURRENT_TASK.md 파싱 ---

_extract_task_section() {
  local file="${project_root}/CURRENT_TASK.md"
  local section="$1"
  [[ ! -f "$file" ]] && return
  awk -v target="## ${section}" '
    $0 == target { in_section = 1; next }
    in_section && /^## / { exit }
    in_section { gsub(/^[[:space:]]+|[[:space:]]+$/, ""); if (NF) { print; exit } }
  ' "$file"
}

# 판정 소스 단일화 (v2 2b): task-state 존재 시 task-state만 읽는다.
# 부재(마이그레이션 전)에만 legacy 산문 파싱 fallback — 어느 시점에도 소스는 정확히 하나.
get_task_status() {
  if state_file_exists; then state_read_field "status"; return 0; fi
  _extract_task_section "Status"
}

# --- diff-review 세션 (fr-scope 인식 + 종결성) ---

# 현재 작업 short-title.
# task-state 존재 시 task-state만 읽는다 (v2 2b).
# 부재 시 legacy 체인(CURRENT_TASK.md → active-fr fallback)을 기존 구현 그대로 보존
# — pre-migration 세계에서 "CURRENT_TASK.md + active-fr 조합"이 하나의 단위이며,
#   task-state 생성 이후에는 이 체인 전체가 도달 불가가 됨.
get_current_short_title() {
  if state_file_exists; then state_read_field "short-title"; return 0; fi
  local st
  st="$(_extract_task_section "Short Title")"
  if [[ -z "$st" || "$st" == "-" ]]; then
    local meta="${project_root}/rd-workflow-workspace/.lifecycle/active-fr"
    [[ -f "$meta" ]] && st="$(awk -F'=' '$1=="short-title"{sub(/^[^=]+=/,"");print;exit}' "$meta")"
  fi
  printf '%s' "$st"
}

# 세션 SESSION.md의 Branch Context short-title 파싱
_session_short_title() {
  local sf="${1}/SESSION.md"
  [[ -f "$sf" ]] || return 0
  awk '/^## Branch Context/{f=1} f&&/^- short-title:/{sub(/^- short-title:[ \t]*/,"");sub(/[ \t]+$/,"");print;exit}' "$sf"
}

# 세션 SESSION.md의 Branch Context fr-branch 파싱
_session_fr_branch() {
  local sf="${1}/SESSION.md"
  [[ -f "$sf" ]] || return 0
  awk '/^## Branch Context/{f=1} f&&/^- fr-branch:/{sub(/^- fr-branch:[ \t]*/,"");sub(/[ \t]+$/,"");print;exit}' "$sf"
}

# 현재 fr 범위의 최신 final-diff-review 세션. 없으면 빈 값.
# short-title 미상(매칭 불가) 세션은 fr-scope 판정 불가로 후보에서 제외(unscoped 통과).
get_latest_diff_review_dir() {
  local base="${1:-${project_root}/rd-workflow-workspace/handoffs/review_pipeline}"
  [[ ! -d "$base" ]] && return
  local want; want="$(get_current_short_title)"
  [[ -z "$want" || "$want" == "-" ]] && return
  local latest="" dir
  for dir in "${base}/"*_final-diff-review; do
    [[ -d "$dir" ]] || continue
    [[ "$(_session_short_title "$dir")" == "$want" ]] || continue
    latest="$dir"
  done
  # 빈 값이어도 return 0 (호출부 review_dir="$(...)" 가 set -e 하에서 죽지 않도록)
  printf '%s' "$latest"
}

# 리뷰 세션이 종결됐는지 판정한다. 0=종결, 1=미종결.
# 루프 진행 중(awaiting-author/reviewer/claude)=미종결. 루프 종료(awaiting-user/closed)
# + Open Issues 에 미해결 리스트 항목 없음=종결.
# SESSION/CHECKPOINT/Open Issues 섹션 부재=malformed=미종결(fail-closed).
# 실패 사유는 RD_REVIEW_UNRESOLVED_REASON 에 남긴다 — 호출자가 사람에게 무엇이
# 걸렸는지 보여주기 위한 것이며 판정에는 쓰이지 않는다.
# Open Issues 절의 판정 규칙은 _open_issues.awk 한 곳에만 둔다.
is_review_session_resolved() {
  local sf="${1}/SESSION.md" cp="${1}/CHECKPOINT.md" status="" verdict=""
  RD_REVIEW_UNRESOLVED_REASON=""
  RD_REVIEW_SESSION_STATUS=""
  [[ -f "$sf" ]] || { RD_REVIEW_UNRESOLVED_REASON="session-missing"; return 1; }
  status="$(awk '$0=="## Status"{f=1;next} f&&/^## /{exit} f&&NF{sub(/^[ \t]+/,"");sub(/[ \t]+$/,"");print;exit}' "$sf")"
  RD_REVIEW_SESSION_STATUS="$status"
  case "$status" in
    awaiting-user|closed) ;;
    *) RD_REVIEW_UNRESOLVED_REASON="status:${status}"; return 1 ;;
  esac
  [[ -f "$cp" ]] || { RD_REVIEW_UNRESOLVED_REASON="checkpoint-missing"; return 1; }
  # 판정 프로그램 자체의 부재를 "미해결 이슈가 있다" 와 구별한다. 둘 다 미종결(1)이지만
  # 원인이 전혀 다르다 — 후자는 문서를 고치면 되고, 전자는 배치가 깨진 것이다.
  # 이 구별이 없으면 스크립트를 임시 디렉터리로 복사해 돌리는 테스트 fixture 에서 이
  # 파일을 빠뜨렸을 때, 판정이 조용히 미종결로 떨어져 「미종결이면 통과」인 게이트가
  # 검사 없이 지나간다. 실제로 구현 중 fixture 3곳에서 이 형태가 나왔다.
  [[ -f "${RD_GUARD_DIR}/_open_issues.awk" ]] \
    || { RD_REVIEW_UNRESOLVED_REASON="parser-missing:${RD_GUARD_DIR}/_open_issues.awk"; return 1; }
  verdict="$(awk -f "${RD_GUARD_DIR}/_open_issues.awk" "$cp")"
  [[ "$verdict" == "ok" ]] && return 0
  RD_REVIEW_UNRESOLVED_REASON="${verdict:-open-issues-missing}"
  return 1
}

# ---------------------------------------------------------------------------
# 종결 마커 strict 검증 (change-spec §3.1·§3.3) — canonical 단일 출처
# ---------------------------------------------------------------------------
# 검증 규칙을 여기 한 곳에만 둡니다. `rd` 는 `_task_common.sh` 를 통해 이 파일을 source 해
# 같은 함수를 부르고, 자체 구현을 두지 않습니다 — 규칙이 두 곳에 있으면 「`rd task status`
# 는 발행 가능이라는데 `archive.sh` 가 막는」 어긋난 상태가 생깁니다 (spec §4.4).
#
# 판정 헬퍼는 `_state_common.sh` 의 T1 함수(`rd_repo_root`·`rd_resolve_commit_oid`·
# `rd_protected_tree_hash`·`rd_branch_mode`·`state_read_review_session`) 를 재사용하며
# 같은 판정을 다시 구현하지 않습니다.

RD_SEAL_SCHEMA="1"
# 마커 필수 필드 (§3.1). 공백 구분 — bash 3.2 라 연관배열을 쓰지 않습니다.
RD_SEAL_REQUIRED_FIELDS="schema session-id review-type tree-hash head branch-mode fr-branch rd-version verified sealed-at"
RD_SEAL_REL_DIR="rd-workflow-workspace/.lifecycle/review-seals"
RD_SEAL_REL_STATE="rd-workflow-workspace/.lifecycle/task-state"
RD_SEAL_AUDIT_REL="rd-workflow-workspace/.lifecycle/review-skip-audit.log"

_rd_seal_dir() { printf '%s\n' "${project_root}/${RD_SEAL_REL_DIR}"; }

# _rd_kv_get <file> <key> — key=value 파일에서 첫 값 출력 (부재 시 빈 출력)
_rd_kv_get() {
  [[ -f "$1" ]] || return 0
  awk -F'=' -v k="$2" '$1==k{sub(/^[^=]+=/,""); print; exit}' "$1"
}

# _rd_version — rd-workflow VERSION (§8 self-modification 경고용). 부재 시 unknown.
_rd_version() {
  local f="${project_root}/rd-workflow/VERSION" v=""
  [[ -f "$f" ]] && v="$(head -n 1 "$f" | tr -d '[:space:]')"
  printf '%s\n' "${v:-unknown}"
}

# 검증 결과 전역 (§4.4 의 복구 안내가 사유마다 다르므로 kind 를 합치지 않습니다)
#   RD_SEAL_FAIL_KIND — missing | hash-mismatch | pointer-missing | malformed | hash-error
#   RD_SEAL_FAIL_MSG  — §3.3 표의 문구 그대로
#   RD_SEAL_VERIFIED  — 성공 시 yes | legacy-unverified
#   RD_SEAL_SESSION_ID — 포인터가 해석된 경우의 session-id (audit 기록용)
RD_SEAL_FAIL_KIND=""
RD_SEAL_FAIL_MSG=""
RD_SEAL_VERIFIED=""
RD_SEAL_SESSION_ID=""
# 검증이 통과한 **보호 트리 해시**입니다. 발행 직전 재결속(archive.sh Step 4.6) 이 이 값을
# 소비하므로, 성공했을 때만 채우고 실패·미실행 시에는 빈 값으로 남깁니다.
RD_SEAL_TREE_HASH=""
# hash-mismatch 일 때 seal 때 커밋(마커 head)과 판정 대상 커밋 사이에서 바뀐 보호 경로입니다(한 줄에 하나).
# 거부 안내에 보이는 표시용이며 판정에 쓰지 않습니다. 구하지 못했거나 다른 사유면 빈 값입니다.
RD_SEAL_CHANGED_PATHS=""
# 위 목록의 비교 기준인 seal 때 커밋(마커 head)입니다. hash-mismatch 일 때만 채웁니다(목록을 못 구해도 채움).
RD_SEAL_CHANGED_FROM=""

_rd_seal_fail() {
  RD_SEAL_FAIL_KIND="$1"
  RD_SEAL_FAIL_MSG="$2"
  return 1
}

# _rd_seal_pointer_check <값> — review-session 값 계약 (경로 이탈 거부, §3.3)
#   0 = 유효 / 1 = 미설정 / 2 = 경로 이탈
_rd_seal_pointer_check() {
  local v="${1-}"
  case "$v" in
    ""|null|-) return 1 ;;
    */*|*\\*|.|..) return 2 ;;
  esac
  return 0
}

# rd_fr_changes_hash <commit> [<기본 쪽 commit>] — fr 이 바꾼 경로와 그 결과 내용의 한정 해시 (spec D2)
#
# 기본 쪽 commit 과 대상 commit 의 merge-base 를 기준으로 `diff-tree` 가 낸 변경 목록만 해시합니다.
# 기본 쪽을 생략하면 `refs/heads/<기본 브랜치>` 입니다(원격 추적 ref 불사용).
# **fail-closed**: 기본 브랜치 결정·merge-base(정확히 1개)·diff-tree·임시 파일·hash-object 중 하나라도
# 실패하면 nonzero 입니다. 빈 목록(바꾼 경로 없음)은 실패가 아니며 머리만 해시합니다.
# 해시 입력은 머리 `rd-fr-changes 1\0` 뒤에 `_rd_fr_changes_records` 의 레코드를 이은 바이트입니다.
# 이 바이트가 바뀌면 이미 만든 종결 마커가 모두 무효가 되므로 머리와 레코드 형식을 바꾸지 않습니다.
rd_fr_changes_hash() {
  local root out hash rc
  root="$(rd_repo_root)" || { echo "rd_fr_changes_hash: repo root 를 찾을 수 없습니다 — 판정 불가." >&2; return 1; }
  out="$(mktemp "${TMPDIR:-/tmp}/rd-frc-out.XXXXXX")" \
    || { echo "rd_fr_changes_hash: mktemp 실패 — 판정 불가." >&2; return 1; }
  { printf 'rd-fr-changes 1\0'; _rd_fr_changes_records "$@"; } > "$out"
  rc=$?
  if [[ "$rc" != "0" ]]; then
    rm -f "$out"
    return 1
  fi
  hash="$(git -C "$root" hash-object --stdin < "$out" 2>/dev/null)"
  rc=$?
  rm -f "$out"
  if [[ "$rc" != "0" || -z "$hash" ]]; then
    echo "rd_fr_changes_hash: git hash-object 실패 — 판정 불가로 차단합니다." >&2
    return 1
  fi
  printf '%s\n' "$hash"
}

# _rd_fr_changes_records <commit> [<기본 쪽 commit>] — 한정 해시의 레코드를 NUL 구분으로 stdout 에 냅니다(머리 제외).
#
# 레코드는 `<신모드> <신객체>\t<경로>`·`000000 deleted\t<경로>`·`160000 content <내용 id>\t<경로>` 이고,
# 기록 경로(rd_path_is_record)와 내용이 같은 gitlink 는 뺍니다. 실패하면 nonzero 이며 그때까지 낸 출력은
# 쓰지 않아야 합니다. 쓰는 곳: rd_fr_changes_hash(해시), _rd_seal_changed_paths(seal 뒤 바뀐 경로 표시).
_rd_fr_changes_records() {
  local ref="${1-}" base_in="${2-}" root cdir oid base_oid bname mbs mb_n mb
  local raw meta path rc bad=0 om nm oo no st
  if [[ -z "$ref" ]]; then
    echo "rd_fr_changes_hash: 대상 commit 이 지정되지 않았습니다 — 판정 불가." >&2
    return 1
  fi
  root="$(rd_repo_root)" || { echo "rd_fr_changes_hash: repo root 를 찾을 수 없습니다 — 판정 불가." >&2; return 1; }
  cdir="$(_rd_git_common_dir "$root" 2>/dev/null)" || cdir=""
  oid="$(rd_resolve_commit_oid "$ref" "$root")" \
    || { echo "rd_fr_changes_hash: '${ref}' 를 commit 으로 해석할 수 없습니다 — 판정 불가." >&2; return 1; }
  if [[ -n "$base_in" ]]; then
    base_oid="$(rd_resolve_commit_oid "$base_in" "$root")" \
      || { echo "rd_fr_changes_hash: 기본 쪽 '${base_in}' 를 commit 으로 해석할 수 없습니다 — 판정 불가." >&2; return 1; }
  else
    # get_default_branch 는 현재 셸의 전역을 덮지 않도록 서브셸에서 구합니다.
    if declare -f get_default_branch >/dev/null 2>&1; then
      bname="$(cd "$root" && get_default_branch 2>/dev/null)" || bname=""
    else
      bname="$( source "${RD_GUARD_DIR}/../lifecycle/_lifecycle_common.sh" 2>/dev/null \
                && cd "$root" && get_default_branch 2>/dev/null )" || bname=""
    fi
    if [[ -z "$bname" ]]; then
      echo "rd_fr_changes_hash: 기본 브랜치를 결정할 수 없습니다 — 판정 불가." >&2
      return 1
    fi
    base_oid="$(rd_resolve_commit_oid "refs/heads/${bname}" "$root")" \
      || { echo "rd_fr_changes_hash: 기본 브랜치 'refs/heads/${bname}' 를 commit 으로 해석할 수 없습니다 — 판정 불가." >&2; return 1; }
  fi
  mbs="$(git -C "$root" merge-base --all "$base_oid" "$oid" 2>/dev/null)" \
    || { echo "rd_fr_changes_hash: merge-base 를 구할 수 없습니다 — 판정 불가." >&2; return 1; }
  mb_n=0; mb=""
  while IFS= read -r path; do
    [[ -n "$path" ]] || continue
    mb_n=$((mb_n+1)); mb="$path"
  done <<EOT
$mbs
EOT
  if [[ "$mb_n" != "1" ]]; then
    echo "rd_fr_changes_hash: merge-base 가 ${mb_n}개입니다 (정확히 1개여야 합니다) — 판정 불가." >&2
    return 1
  fi
  raw="$(mktemp "${TMPDIR:-/tmp}/rd-frc-raw.XXXXXX")" \
    || { echo "rd_fr_changes_hash: mktemp 실패 — 판정 불가." >&2; return 1; }
  # --ignore-submodules=none: `.gitmodules`·config 의 submodule.<이름>.ignore=all 이 gitlink 변경을
  # 목록에서 빼지 못하게 합니다 (_submodule_common.sh 와 같은 이유).
  git -C "$root" diff-tree -r -z --no-renames --ignore-submodules=none "$mb" "$oid" > "$raw" 2>/dev/null
  rc=$?
  if [[ "$rc" != "0" ]]; then
    rm -f "$raw"
    echo "rd_fr_changes_hash: git diff-tree 실패 (exit ${rc}) — 판정 불가로 차단합니다." >&2
    return 1
  fi
  (
    # 레코드: ":<구모드> <신모드> <구객체> <신객체> <상태>" NUL "<경로>" NUL
    while IFS= read -r -d '' meta; do
      if ! IFS= read -r -d '' path || [[ "$meta" != :* ]]; then bad=1; break; fi
      rd_path_is_record "$path" && continue
      set -- ${meta#:}
      om="$1"; nm="$2"; oo="$3"; no="$4"; st="${5-}"
      if [[ -z "$st" ]]; then bad=1; break; fi
      if [[ "$om" == "160000" && "$nm" == "160000" ]]; then
        local ida idb
        # 셀 커밋은 그 커밋 기준으로 정합니다 — old 는 merge-base 의 기록, new 는 대상 커밋의 기록 (spec 3.1).
        ida="$(rd_gitlink_content_id "${root}/${path}" "$(rd_gitlink_seal_oid "$root" "$mb" "$path" "$oo" "$cdir")" "$cdir")" || { bad=1; break; }
        idb="$(rd_gitlink_content_id "${root}/${path}" "$(rd_gitlink_seal_oid "$root" "$oid" "$path" "$no" "$cdir")" "$cdir")" || { bad=1; break; }
        [[ "$ida" == "$idb" ]] && continue
      fi
      if [[ "$nm" == "000000" ]]; then
        printf '000000 deleted\t%s\0' "$path"
      elif [[ "$nm" == "160000" ]]; then
        local idn
        idn="$(rd_gitlink_content_id "${root}/${path}" "$(rd_gitlink_seal_oid "$root" "$oid" "$path" "$no" "$cdir")" "$cdir")" || { bad=1; break; }
        printf '160000 content %s\t%s\0' "$idn" "$path"
      else
        printf '%s %s\t%s\0' "$nm" "$no" "$path"
      fi
    done < "$raw"
    [[ "$bad" == "0" ]] || exit 9
  )
  rc=$?
  rm -f "$raw"
  if [[ "$rc" != "0" ]]; then
    echo "rd_fr_changes_hash: diff-tree 출력 처리 실패 — 판정 불가로 차단합니다." >&2
    return 1
  fi
  return 0
}

# _rd_seal_changed_paths <frc|tree> <seal 때 commit> <판정 대상 commit> [<기본 쪽 commit>]
#   — seal 뒤 바뀐 보호 경로를 한 줄에 하나씩(경로 순) 냅니다. 발행 거부 안내에 보이는 표시용이며 판정에 쓰지 않습니다.
#   frc : 한정 해시 마커. 두 commit 의 fr 변경 레코드 중 한쪽에만 있는 레코드의 경로입니다 — 기본 브랜치 병합으로
#         들어온 경로는 레코드에 없으므로 나오지 않습니다.
#   tree: 전체 해시 마커. 두 commit 사이 diff 에서 기록 경로를 뺀 경로입니다.
#   실패하면 nonzero 입니다(seal 때 commit 이 저장소에 없는 경우 등).
_rd_seal_changed_paths() {
  local kind="${1-}" from="${2-}" to="${3-}" base="${4-}" root a b rc p
  root="$(rd_repo_root)" || return 1
  if [[ "$kind" == "tree" ]]; then
    a="$(mktemp "${TMPDIR:-/tmp}/rd-seal-chg.XXXXXX")" || return 1
    git -C "$root" diff-tree -r -z --no-renames --name-only --ignore-submodules=none "$from" "$to" > "$a" 2>/dev/null
    rc=$?
    if [[ "$rc" != "0" ]]; then rm -f "$a"; return 1; fi
    while IFS= read -r -d '' p; do
      rd_path_is_record "$p" || printf '%s\n' "$p"
    done < "$a"
    rm -f "$a"
    return 0
  fi
  a="$(mktemp "${TMPDIR:-/tmp}/rd-seal-chg.XXXXXX")" || return 1
  b="$(mktemp "${TMPDIR:-/tmp}/rd-seal-chg.XXXXXX")" || { rm -f "$a"; return 1; }
  if ! _rd_fr_changes_records "$from" ${base:+"$base"} > "$a" 2>/dev/null \
     || ! _rd_fr_changes_records "$to" ${base:+"$base"} > "$b" 2>/dev/null; then
    rm -f "$a" "$b"
    return 1
  fi
  # 한 목록 안에서 경로는 한 번씩만 나오므로, 두 목록을 합쳐 한 번만 나온 레코드가 곧 한쪽에만 있는 레코드입니다.
  # 레코드의 경로는 첫 탭 뒤입니다(모드·객체 칸에는 탭이 없음).
  { tr '\0' '\n' < "$a"; tr '\0' '\n' < "$b"; } | LC_ALL=C sort | LC_ALL=C uniq -u \
    | awk '{ i = index($0, "\t"); print substr($0, i + 1) }' | LC_ALL=C sort -u
  rc=$?
  rm -f "$a" "$b"
  return "$rc"
}

# _rd_seal_hash_before_late <해시 함수> <인자…> — 기록 경로로 늦게 들어온 항목(RD_RECORD_PATHS_LATE)을
# 보호 대상으로 되돌린 옛 목록으로 같은 해시를 계산합니다. 템플릿 갱신 전 목록으로 만든 종결 마커를 받아 주는
# 대조에만 씁니다(publish-auto-defect-record spec D9). 하위 셸이라 호출자의 환경을 바꾸지 않습니다.
_rd_seal_hash_before_late() {
  ( RD_RECORD_PATHS_BEFORE_LATE=1 "$@" )
}

_rd_seal_before_late_warning() {
  echo "경고: 종결 마커가 결함 보고 폴더(rd-workflow-workspace/reports/workflow-defects/)를 기록 경로로 넣기 전 목록으로 만들어졌습니다 — 그 목록으로 대조해 일치했습니다." >&2
}

# rd_seal_verify <worktree|commit> [판정 대상 commit] [fr-branch 값] [기본 쪽 commit|none]
#
#   네 번째 인자는 한정 해시(`fr-changes-hash`) 검증에만 씁니다. `none` 은 「기준 없음」 입니다.
#   필드 없는 마커는 네 번째 인자를 보지 않고 전체 보호 트리 해시로 검증합니다.
#
#   return 0 — 유효. `RD_SEAL_VERIFIED` 에 verified 값(yes|legacy-unverified) 을,
#              `RD_SEAL_TREE_HASH` 에 마커의 tree-hash 값을 담습니다. 필드 없는 마커는 이 값을
#              검증했지만, 한정 해시 마커는 tree-hash 를 검증하지 않습니다 — 이 값은 no-fr
#              재결속만 씁니다(한정 해시 마커는 no-fr 일 수 없음).
#   return 1 — 무효. `RD_SEAL_FAIL_KIND`·`RD_SEAL_FAIL_MSG` 를 채웁니다.
#
# **source 인자 분리가 계약입니다 (§4.4).** 게이트(`archive_review_precheck`)는 언제나
# `commit` 으로 §3.3.1 의 판정 대상 commit 을 읽고, `rd task status` 만 워킹트리를 추가로
# 봅니다. 워킹트리를 게이트 판정에 넣으면 「fr 브랜치에 커밋 → 기본 브랜치로 switch →
# archive.sh」 표준 흐름이 깨집니다.
#
# fr-branch 값은 **판정 입력이 아니라 판정 대상을 찾는 값**이므로(§3.3.1 의 유일한 예외)
# 호출자가 넘깁니다. 생략하면 워킹트리 task-state 에서 읽습니다.
rd_seal_verify() {
  local src="${1-}" target="${2-}" fr_in="${3-}" base_in="${4-}"
  RD_SEAL_FAIL_KIND=""; RD_SEAL_FAIL_MSG=""; RD_SEAL_VERIFIED=""; RD_SEAL_SESSION_ID=""
  RD_SEAL_TREE_HASH=""; RD_SEAL_CHANGED_PATHS=""; RD_SEAL_CHANGED_FROM=""
  local root sid tmp rc content_ok=0
  root="$(rd_repo_root)" || { _rd_seal_fail "hash-error" "repo root 를 찾을 수 없습니다 — 판정 불가"; return 1; }

  # --- 1) review-session 포인터 (§3.3 — 디렉터리 탐색 금지, 이 값 하나만 씁니다) ---
  if [[ "$src" == "commit" ]]; then
    tmp="$(mktemp "${TMPDIR:-/tmp}/rd-seal-state.XXXXXX")" \
      || { _rd_seal_fail "hash-error" "mktemp 실패 — 판정 불가"; return 1; }
    if ! git -C "$root" show "${target}:${RD_SEAL_REL_STATE}" > "$tmp" 2>/dev/null; then
      rm -f "$tmp"
      { _rd_seal_fail "pointer-missing" \
        "final diff review 세션이 지정되지 않았습니다 — prepare_review_pipeline.sh diff 로 세션을 만드십시오"; return 1; }
    fi
    sid="$(_rd_kv_get "$tmp" "review-session")"
    rm -f "$tmp"
    _rd_seal_pointer_check "$sid"; rc=$?
  else
    sid="$(state_read_review_session 2>/dev/null)"; rc=$?
  fi
  if [[ "$rc" == "2" ]]; then
    { _rd_seal_fail "malformed" "review-session 값에 경로 구분자나 '..' 가 있습니다: '${sid}'"; return 1; }
  fi
  if [[ "$rc" != "0" || -z "$sid" ]]; then
    { _rd_seal_fail "pointer-missing" \
      "final diff review 세션이 지정되지 않았습니다 — prepare_review_pipeline.sh diff 로 세션을 만드십시오"; return 1; }
  fi
  RD_SEAL_SESSION_ID="$sid"

  # --- 2) 마커 파일 존재 (handoffs/ 를 보지 않습니다 — 마커 하나만 읽습니다) ---
  tmp="$(mktemp "${TMPDIR:-/tmp}/rd-seal-marker.XXXXXX")" \
    || { _rd_seal_fail "hash-error" "mktemp 실패 — 판정 불가"; return 1; }
  if [[ "$src" == "commit" ]]; then
    git -C "$root" show "${target}:${RD_SEAL_REL_DIR}/${sid}.seal" > "$tmp" 2>/dev/null && content_ok=1
  else
    [[ -f "$(_rd_seal_dir)/${sid}.seal" ]] && cat "$(_rd_seal_dir)/${sid}.seal" > "$tmp" 2>/dev/null && content_ok=1
  fi
  if [[ "$content_ok" != "1" ]]; then
    rm -f "$tmp"
    { _rd_seal_fail "missing" "마커 없음 — rd review seal <세션> 을 먼저 실행하세요"; return 1; }
  fi

  # --- 3) schema / 필수 필드 / session-id / review-type / branch / verified ---
  local schema missing="" f v m_sid m_type m_mode m_fr m_hash m_verified m_version m_frc m_head
  schema="$(_rd_kv_get "$tmp" "schema")"
  if [[ "$schema" != "$RD_SEAL_SCHEMA" ]]; then
    rm -f "$tmp"
    { _rd_seal_fail "malformed" "마커 schema 미지원 (파일=${schema:-<없음>}, 지원=${RD_SEAL_SCHEMA})"; return 1; }
  fi
  for f in $RD_SEAL_REQUIRED_FIELDS; do
    v="$(_rd_kv_get "$tmp" "$f")"
    [[ -z "$v" ]] && missing="${missing:+${missing}, }${f}"
  done
  if [[ -n "$missing" ]]; then
    rm -f "$tmp"
    { _rd_seal_fail "malformed" "마커 형식 오류 — 누락 필드: ${missing}"; return 1; }
  fi
  m_sid="$(_rd_kv_get "$tmp" "session-id")"
  m_type="$(_rd_kv_get "$tmp" "review-type")"
  m_mode="$(_rd_kv_get "$tmp" "branch-mode")"
  m_fr="$(_rd_kv_get "$tmp" "fr-branch")"
  m_hash="$(_rd_kv_get "$tmp" "tree-hash")"
  m_verified="$(_rd_kv_get "$tmp" "verified")"
  m_version="$(_rd_kv_get "$tmp" "rd-version")"
  m_frc="$(_rd_kv_get "$tmp" "fr-changes-hash")"
  m_head="$(_rd_kv_get "$tmp" "head")"
  # 값이 빈 `fr-changes-hash=` 줄은 「필드 없음」 과 구별해 형식 오류로 봅니다 — 빈 값을 옛 마커로
  # 읽으면 전체 해시 검증으로 조용히 넘어갑니다.
  local m_frc_line=0
  grep -q '^fr-changes-hash=' "$tmp" 2>/dev/null && m_frc_line=1
  rm -f "$tmp"

  # 파일명(<session-id>.seal) 과 내부 session-id 일치 — 복사·개명 탐지.
  if [[ "$m_sid" != "$sid" ]]; then
    { _rd_seal_fail "malformed" "마커 세션 불일치 — 복사되었거나 이름이 잘못되었습니다"; return 1; }
  fi
  # 내부 session-id 와 task-state `review-session` 포인터 일치 (§3.3 의 별도 항목).
  # 마커 경로를 포인터로 조립하므로 위 검사가 통과하면 이 검사도 통과합니다 — 두 사유가
  # 실제로는 겹칩니다. 포인터를 쓰지 않는 경로가 생겼을 때 조용히 통과하지 않도록
  # 검사와 문구를 그대로 남겨 둡니다 (§3.3 표의 10종 중 한 줄).
  if [[ "$m_sid" != "$RD_SEAL_SESSION_ID" ]]; then
    { _rd_seal_fail "malformed" "마커가 현재 작업의 세션이 아닙니다"; return 1; }
  fi
  if [[ "$m_type" != "diff-review" ]]; then
    { _rd_seal_fail "malformed" "마커가 final diff review 의 것이 아닙니다 (review-type=${m_type})"; return 1; }
  fi
  # branch-mode·fr-branch 는 현재 task 와 일치해야 합니다 (§3.2.2 표기).
  local cur_fr cur_mode cur_fr_field
  cur_fr="$fr_in"
  [[ -z "$cur_fr" ]] && cur_fr="$(state_read_field "fr-branch")"
  cur_mode="$(rd_branch_mode "$cur_fr" 2>/dev/null)" \
    || { _rd_seal_fail "malformed" "task-state fr-branch 값이 canonical 이 아닙니다: '${cur_fr}'"; return 1; }
  if [[ "$cur_mode" == "no-fr" ]]; then cur_fr_field="null"; else cur_fr_field="$cur_fr"; fi
  if [[ "$m_mode" != "$cur_mode" || "$m_fr" != "$cur_fr_field" ]]; then
    { _rd_seal_fail "malformed" "마커 branch 모드 불일치"; return 1; }
  fi
  # verified 는 2값만 허용합니다 (§3.3).
  case "$m_verified" in
    yes|legacy-unverified) ;;
    *) { _rd_seal_fail "malformed" "마커 verified 값이 올바르지 않습니다: ${m_verified}"; return 1; } ;;
  esac
  # fr-changes-hash 는 선택 필드입니다 (spec D1). 있으면 소문자 16진 40자 또는 64자여야 하고,
  # no-fr 마커에는 있을 수 없습니다.
  if [[ -n "$m_frc" || "$m_frc_line" == "1" ]]; then
    if [[ "$cur_mode" == "no-fr" ]]; then
      { _rd_seal_fail "malformed" "no-fr 마커에 fr-changes-hash 가 있습니다"; return 1; }
    fi
    case "$m_frc" in
      ''|*[!0-9a-f]*) { _rd_seal_fail "malformed" "마커 fr-changes-hash 형식 오류: ${m_frc}"; return 1; } ;;
    esac
    if [[ ${#m_frc} -ne 40 && ${#m_frc} -ne 64 ]]; then
      { _rd_seal_fail "malformed" "마커 fr-changes-hash 형식 오류: ${m_frc}"; return 1; }
    fi
  fi

  # --- 4) 보호 트리 해시 일치 (§2.2 fail-closed — 계산 실패는 통과가 아닙니다) ---
  local cur_hash ref
  if [[ "$src" == "commit" ]]; then ref="$target"; else ref="HEAD"; fi
  if [[ -n "$m_frc" ]]; then
    # 한정 해시 마커 — 전체 해시(tree-hash)는 비교하지 않습니다 (spec D1).
    if [[ "$base_in" == "none" ]]; then
      { _rd_seal_fail "hash-error" \
        "fast-forward 로 합쳐진 병합에서는 리뷰 범위를 정할 수 없습니다 — main 의 병합을 되돌리고 archive.sh 가 병합하게 하십시오"; return 1; }
    fi
    cur_hash="$(rd_fr_changes_hash "$ref" ${base_in:+"$base_in"} 2>/dev/null)" \
      || { _rd_seal_fail "hash-error" "fr 변경 해시를 계산할 수 없습니다 — 판정 불가로 차단합니다"; return 1; }
    if [[ "$m_frc" != "$cur_hash" ]]; then
      if [[ "$m_frc" == "$(_rd_seal_hash_before_late rd_fr_changes_hash "$ref" ${base_in:+"$base_in"} 2>/dev/null)" ]]; then
        _rd_seal_before_late_warning
      else
        RD_SEAL_CHANGED_FROM="$m_head"
        RD_SEAL_CHANGED_PATHS="$(_rd_seal_changed_paths frc "$m_head" "$ref" ${base_in:+"$base_in"} 2>/dev/null)" \
          || RD_SEAL_CHANGED_PATHS=""
        { _rd_seal_fail "hash-mismatch" \
          "리뷰 대상 불일치 — 종결 후 보호 경로가 변경되었습니다. 재리뷰 후 seal 을 다시 실행하세요"; return 1; }
      fi
    fi
  else
    cur_hash="$(rd_protected_tree_hash "$ref" 2>/dev/null)" \
      || { _rd_seal_fail "hash-error" "보호 트리 해시를 계산할 수 없습니다 — 판정 불가로 차단합니다"; return 1; }
    if [[ "$m_hash" != "$cur_hash" ]]; then
      if [[ "$m_hash" == "$(_rd_seal_hash_before_late rd_protected_tree_hash "$ref" 2>/dev/null)" ]]; then
        _rd_seal_before_late_warning
      else
        RD_SEAL_CHANGED_FROM="$m_head"
        RD_SEAL_CHANGED_PATHS="$(_rd_seal_changed_paths tree "$m_head" "$ref" 2>/dev/null)" || RD_SEAL_CHANGED_PATHS=""
        { _rd_seal_fail "hash-mismatch" \
          "리뷰 대상 불일치 — 종결 후 보호 경로가 변경되었습니다. 재리뷰 후 seal 을 다시 실행하세요"; return 1; }
      fi
    fi
  fi

  # rd-version 불일치는 경고만 합니다 (§8) — 버전이 오른 것 자체는 정상이며, 차단하면
  # 업그레이드가 곧 발행 불가가 됩니다.
  if [[ "$m_version" != "$(_rd_version)" ]]; then
    echo "경고: 마커의 rd-version(${m_version}) 이 현재 VERSION($(_rd_version)) 과 다릅니다." >&2
  fi
  RD_SEAL_VERIFIED="$m_verified"
  # 마커의 tree-hash 를 남깁니다. 필드 없는 마커는 이 시점에 `m_hash` 와 `cur_hash` 가 같습니다.
  # 한정 해시 마커는 tree-hash 를 검증하지 않았으므로 이 값을 판정에 쓰지 않습니다 — 소비자는
  # no-fr 재결속뿐이고, 한정 해시 마커는 no-fr 일 수 없습니다.
  RD_SEAL_TREE_HASH="$m_hash"
  return 0
}

# rd_seal_evidence_check <cur_tree_hash> — seal 직전 새 검증 증거 검사 (verify_record.sh 가 쓴 파일).
#
#   return 0 — 증거가 통과(exit-code=0)이고 tree-hash 가 현재 보호 트리 해시와 같음.
#   return 1 — 거부. `RD_EVIDENCE_FAIL_KIND`(missing|malformed|not-pass|hash-mismatch) 와
#              `RD_EVIDENCE_FAIL_MSG`(다음에 칠 명령을 포함한 안내문) 를 채웁니다. fail-closed:
#              파일이 깨졌거나 키가 하나라도 없으면 통과가 아닙니다.
# 환경변수 우회 경로는 없습니다. 증거를 못 만드는 변경은 archive.sh --force-skip-review-check 로 갑니다.
RD_EVIDENCE_REL="rd-workflow-workspace/.lifecycle/review-seals/verify-evidence"
RD_EVIDENCE_FAIL_KIND=""
RD_EVIDENCE_FAIL_MSG=""
rd_seal_evidence_check() {
  local cur="${1-}" f="${project_root}/${RD_EVIDENCE_REL}" k v e_cmd e_exit e_hash
  RD_EVIDENCE_FAIL_KIND=""; RD_EVIDENCE_FAIL_MSG=""
  local hint="bash rd-workflow/scripts/verify_record.sh -- <검증 명령>"
  if [[ -z "$cur" ]]; then
    RD_EVIDENCE_FAIL_KIND="malformed"
    RD_EVIDENCE_FAIL_MSG="review seal: 현재 트리 해시가 비어 있어 증거를 대조할 수 없습니다 — 판정 불가로 차단합니다."
    return 1
  fi
  if [[ ! -f "$f" ]]; then
    RD_EVIDENCE_FAIL_KIND="missing"
    RD_EVIDENCE_FAIL_MSG="review seal: 이 트리의 검증 증거가 없습니다 — \`${hint}\` 으로 검증을 돌린 뒤 다시 seal 하십시오 (이 저장소는 \`self_test.sh <그룹>\`)."
    return 1
  fi
  for k in schema command exit-code tree-hash head recorded-at; do
    v="$(_rd_kv_get "$f" "$k")"
    if [[ -z "$v" ]]; then
      RD_EVIDENCE_FAIL_KIND="malformed"
      RD_EVIDENCE_FAIL_MSG="review seal: 검증 증거 파일이 손상되었습니다 (필수 키 '${k}' 없음) — \`${hint}\` 으로 다시 돌린 뒤 seal 하십시오."
      return 1
    fi
  done
  if [[ "$(_rd_kv_get "$f" schema)" != "1" ]]; then
    RD_EVIDENCE_FAIL_KIND="malformed"
    RD_EVIDENCE_FAIL_MSG="review seal: 검증 증거의 schema 를 알 수 없습니다 — \`${hint}\` 으로 다시 돌린 뒤 seal 하십시오."
    return 1
  fi
  e_cmd="$(_rd_kv_get "$f" command)"
  e_exit="$(_rd_kv_get "$f" exit-code)"
  e_hash="$(_rd_kv_get "$f" tree-hash)"
  if [[ "$e_exit" != "0" ]]; then
    RD_EVIDENCE_FAIL_KIND="not-pass"
    RD_EVIDENCE_FAIL_MSG="review seal: 이 트리의 검증 증거가 통과가 아닙니다 (exit-code=${e_exit}) — \`${hint}\` 으로 검증을 통과시킨 뒤 다시 seal 하십시오."
    return 1
  fi
  if [[ "$e_hash" != "$cur" ]]; then
    RD_EVIDENCE_FAIL_KIND="hash-mismatch"
    RD_EVIDENCE_FAIL_MSG="review seal: 검증 증거가 현재 트리와 다릅니다 (증거 ${e_hash:0:8} ≠ 현재 ${cur:0:8}) — 리뷰 중 코드가 바뀌었습니다. 검증을 다시 돌리십시오: \`bash rd-workflow/scripts/verify_record.sh -- ${e_cmd}\`"
    return 1
  fi
  return 0
}

# _rd_paths_report <줄 머리> <경로 목록> — 한 줄에 하나인 경로 목록을 20줄까지 stderr 로 보이고 나머지는 개수만 적습니다.
# 목록이 비면 아무것도 내지 않습니다. 쓰는 곳: _rd_seal_changed_paths_report, 아카이브 보류 커밋 게이트의 걸린 파일 표시.
_rd_paths_report() {
  local pre="${1-}" list="${2-}" n p shown=0 max=20
  [[ -n "$list" ]] || return 0
  n="$(printf '%s\n' "$list" | wc -l | tr -d ' ')"
  while IFS= read -r p; do
    shown=$((shown+1))
    if [[ "$shown" -gt "$max" ]]; then break; fi
    printf '%s%s\n' "$pre" "$p" >&2
  done <<EOF
$list
EOF
  if [[ "$n" -gt "$max" ]]; then
    printf '%s… 외 %s개\n' "$pre" "$((n - max))" >&2
  fi
  return 0
}

# _rd_seal_changed_paths_report [<줄 머리>] [<무엇>] [<기준 커밋 이름>] — 리뷰·seal 뒤 바뀐 보호 경로(RD_SEAL_CHANGED_PATHS,
# 비교 기준 RD_SEAL_CHANGED_FROM)를 보입니다. 문서만 바꿨는지 코드를 바꿨는지 사용자가 보고 재리뷰를 정하게 하려는 것입니다.
# 인자를 빼면 archive 출력(`archive: `·`seal`·`seal 때 커밋`)입니다. rd task status·rd review seal 이 자기 줄 머리로 부릅니다.
_rd_seal_changed_paths_report() {
  local pre="${1-archive: }" what="${2-seal}" base="${3-seal 때 커밋}" n from="${RD_SEAL_CHANGED_FROM:0:12}"
  if [[ -z "$RD_SEAL_CHANGED_PATHS" ]]; then
    printf '%s  %s 뒤 바뀐 보호 경로를 구하지 못했습니다 — %s(%s)과 판정 대상 커밋을 git diff 로 견주어 보십시오.\n' \
      "$pre" "$what" "$base" "${from:-마커의 head}" >&2
    return 0
  fi
  n="$(printf '%s\n' "$RD_SEAL_CHANGED_PATHS" | wc -l | tr -d ' ')"
  printf '%s  %s 뒤 바뀐 보호 경로 (%s개, %s %s 기준):\n' "$pre" "$what" "$n" "$base" "$from" >&2
  _rd_paths_report "${pre}    " "$RD_SEAL_CHANGED_PATHS"
}

# _rd_seal_legacy_warning — legacy 마커 지속 고지.
# 통과할 때마다 냅니다 — 생성 시점 1회 고지로는 나중에 실행하는 사람이 알 수 없습니다.
_rd_seal_legacy_warning() {
  echo "경고: 이 마커는 검증되지 않은 legacy 전환입니다 (verified=legacy-unverified)." >&2
  echo "      리뷰 당시 트리를 증명하지 않습니다. 사유: ${RD_SEAL_AUDIT_REL}" >&2
}

# archive review precheck — 발행 직전 종결 마커 strict 검증 (change-spec §3.3·§3.3.1).
#
# **`handoffs/` 를 읽지 않습니다.** 종전에는 fr tip 의 `review_pipeline` 서브트리를 통째로
# 추출해 세션 종결성을 다시 판정했으나, 이제는 §3.1 의 마커 한 파일만 읽습니다 (AC 11).
# 세션 본문을 커밋하지 않는 프로젝트도 마커만 커밋하면 통과합니다.
#
# 판정 입력은 전부 **하나의 판정 대상 commit** 에서 읽습니다 (§3.3.1).
#   fr    — `<fr-branch>^{commit}` (fr tip). 기존 main-worktree 비의존 계약을 보존합니다.
#   no-fr — 현재 `HEAD^{commit}` (Step 0 clean 검사 통과 후).
# 워킹트리 파일을 읽으면 「fr 브랜치에 커밋 → 기본 브랜치로 switch → archive.sh」 표준
# 흐름에서 마커를 못 보거나 기본 브랜치의 stale 한 상태를 읽습니다.
#
# fr 브랜치 **이름만** 예외입니다 — 판정 입력이 아니라 판정 대상을 찾는 값이므로 인자
# (`archive.sh` 의 `FR_BRANCH`) 또는 워킹트리 task-state 에서 옵니다. 모드 판정은
# `rd_branch_mode` 한 곳에서만 합니다.
#
# **승인한 보호 트리 해시를 밖으로 남깁니다 (`RD_ARCHIVE_REVIEWED_TREE_HASH`).** 이 검증은
# 발행 대상이 확정되기 **전**의 commit 을 보므로, 그 뒤 HEAD 가 전진하면 검증한 트리와
# 발행하는 트리가 갈라질 수 있습니다. 그 창을 닫으려면 호출자가 발행 직전에 같은 해시로
# 다시 대조해야 하고, cleanup 이 `review-session` 을 baseline 으로 되돌리므로 그 시점에
# `rd_seal_verify` 를 다시 부르는 방식은 성립하지 않습니다 — 그래서 해시를 값으로 넘깁니다.
# 우회(`--force-skip-review-check`) 로 통과한 경우에는 승인한 해시가 없으므로 빈 값입니다.
#
# **승인한 커밋 OID 도 함께 남깁니다 (`RD_ARCHIVE_REVIEWED_OID`, change spec 2026-11-18-0900 D3-3).**
# `rd_seal_verify` 가 승인한 `target` 커밋입니다. no-fr 발행 직전 재대조(`archive_publish_rebind_check`)가
# 이 커밋의 PR 기록으로 보호 트리 해시를 셉니다(정리 커밋은 PR 기록을 지우므로). 해시와 같은 규칙으로
# 첫머리에서 비우고 승인에 성공한 경로에서만 채우므로, 우회·실패에서는 빈 값입니다.
#
# 사용: archive_review_precheck <force_skip 0|1> <reason> <slug> <audit_log> [fr_branch]
#       return 0=진행, 1=차단. 인자 형태는 종전과 같습니다.
RD_ARCHIVE_REVIEWED_TREE_HASH=""
RD_ARCHIVE_REVIEWED_OID=""
archive_review_precheck() {
  local force_skip="$1" reason="$2" slug="$3" audit_log="$4" fr_ref="${5:-}"
  local mode="" target="" audit_ref="" ok=1 fail_msg="" show_changed=0
  RD_ARCHIVE_REVIEWED_TREE_HASH=""
  RD_ARCHIVE_REVIEWED_OID=""

  if [[ -z "$fr_ref" ]]; then
    fr_ref="$(state_read_field "fr-branch")"
  fi
  if ! mode="$(rd_branch_mode "$fr_ref" 2>/dev/null)"; then
    fail_msg="fr-branch 값이 canonical 이 아닙니다 ('${fr_ref}') — 'fr/<slug>' 또는 'null' 이어야 합니다"
  elif [[ "$mode" == "fr" ]]; then
    if ! target="$(rd_resolve_commit_oid "$fr_ref" 2>/dev/null)"; then
      target=""
      fail_msg="fr 브랜치 '${fr_ref}' 의 commit 을 찾을 수 없습니다 — 판정 대상이 없습니다"
    fi
  else
    if ! target="$(rd_resolve_commit_oid "HEAD" 2>/dev/null)"; then
      target=""
      fail_msg="HEAD 를 commit 으로 해석할 수 없습니다 — 판정 불가"
    fi
  fi

  # 판정하는 체크아웃이 fr 브랜치 자신이면(--no-worktree 작업의 기본 체크아웃) 병합할 기본 브랜치가 없습니다. 그대로 두면
  # 아래 「이미 병합된 재실행」 판정이 fr 끝을 HEAD 의 조상으로 보아 fast-forward 병합으로 오판하고, 우회하면 병합 없이 fr 끝이
  # 그대로 발행됩니다. 리뷰 판정과 우회보다 먼저 막고 바른 마감 순서를 알립니다 (FR no-worktree-publish-run-ff-misjudge).
  if [[ -z "$fail_msg" && "$mode" == "fr" ]]; then
    local cur_branch="" def_branch="" chk_root=""
    chk_root="$(rd_repo_root 2>/dev/null)" || chk_root="."
    cur_branch="$(git -C "$chk_root" symbolic-ref -q --short HEAD 2>/dev/null)" || cur_branch=""
    if [[ -n "$cur_branch" && "$cur_branch" == "$fr_ref" ]]; then
      if declare -f get_default_branch >/dev/null 2>&1; then
        def_branch="$(cd "$chk_root" && get_default_branch 2>/dev/null)" || def_branch=""
      else
        def_branch="$( source "${RD_GUARD_DIR}/../lifecycle/_lifecycle_common.sh" 2>/dev/null \
                       && cd "$chk_root" && get_default_branch 2>/dev/null )" || def_branch=""
      fi
      printf 'archive: 기본 체크아웃이 작업 브랜치(%s)를 체크아웃하고 있습니다(--no-worktree 작업) — 병합할 기본 브랜치에 있지 않아 발행하지 않습니다\n' "$fr_ref" >&2
      printf 'archive:   기본 브랜치로 돌아간 뒤(git switch %s) 같은 archive.sh 명령에 --task %s 를 붙여 다시 실행하십시오. 발행 큐로 허가받은 작업이면 이 체크아웃에서 rd publish run 이 이 순서를 대신합니다.\n' \
        "${def_branch:-<기본 브랜치>}" "${fr_ref#fr/}" >&2
      return 1
    fi
  fi

  if [[ -z "$fail_msg" ]]; then
    # 한정 해시 검증의 기본 쪽 기준점 (spec D2 1번) — fr 이 이미 HEAD 에 병합된 재실행 경로만 해당합니다.
    # 필드 없는 마커는 이 값을 보지 않으므로 여기서 기준선 실패로 막지 않습니다.
    local -a verify_extra=()
    if [[ "$mode" == "fr" ]] && git merge-base --is-ancestor "$target" HEAD 2>/dev/null; then
      local bl_oid="" head_oid="" bl_p1="" bl_p2="" bl_p3=""
      verify_extra=("none")
      if declare -f archive_baseline_commit >/dev/null 2>&1; then
        head_oid="$(git rev-parse HEAD 2>/dev/null)" || head_oid=""
        if [[ -n "$head_oid" ]] && bl_oid="$(archive_baseline_commit "$project_root" "$fr_ref" "$head_oid" 2>/dev/null)" \
           && [[ -n "$bl_oid" && "$bl_oid" != "$target" ]]; then
          read -r bl_p1 bl_p2 bl_p3 < <(git rev-list --parents -n 1 "$bl_oid" 2>/dev/null | cut -d' ' -f2-4) || true
          if [[ -n "$bl_p1" && "$bl_p2" == "$target" && -z "$bl_p3" ]]; then
            verify_extra=("$bl_p1")
          fi
        fi
      fi
    fi
    if rd_seal_verify "commit" "$target" "$fr_ref" ${verify_extra[@]+"${verify_extra[@]}"}; then
      ok=0
    else
      fail_msg="$RD_SEAL_FAIL_MSG"
      if [[ "$RD_SEAL_FAIL_KIND" == "hash-mismatch" ]]; then show_changed=1; fi
    fi
  fi
  # audit 은 temp 경로가 아니라 repo-상대 마커 경로로 남깁니다.
  [[ -n "$RD_SEAL_SESSION_ID" ]] && audit_ref="${RD_SEAL_REL_DIR}/${RD_SEAL_SESSION_ID}.seal"

  if [[ "$ok" -eq 0 ]]; then
    RD_ARCHIVE_REVIEWED_TREE_HASH="$RD_SEAL_TREE_HASH"
    RD_ARCHIVE_REVIEWED_OID="$target"
    [[ "$RD_SEAL_VERIFIED" == "legacy-unverified" ]] && _rd_seal_legacy_warning
    return 0
  fi

  if [[ "$force_skip" != "1" ]]; then
    printf 'archive: 종결 마커 검증 실패 — %s\n' "$fail_msg" >&2
    [[ "$show_changed" == "1" ]] && _rd_seal_changed_paths_report
    printf 'archive:   다음 행동: final diff review 를 종결하고(seal 뒤 코드가 바뀌었으면 재리뷰) bash rd-workflow/scripts/rd review seal <세션> → 마커 커밋 뒤 다시 실행하십시오.\n' >&2
    printf 'archive: review 미종결 (마커 없음 또는 무효) — 위 순서로 재리뷰·재seal 하십시오. 검사를 건너뛸지는 사람이 정합니다: --force-skip-review-check "<사유>" (audit 기록).\n' >&2
    return 1
  fi
  if [[ -z "$reason" ]]; then
    printf 'archive: 종결 마커 검증 실패 — %s\n' "$fail_msg" >&2
    [[ "$show_changed" == "1" ]] && _rd_seal_changed_paths_report
    printf 'archive: --force-skip-review-check 사유 필수\n' >&2
    return 1
  fi
  # audit 기록은 이 우회 경로의 **유일한 흔적**입니다. `mkdir -p` 와 append 의 종료 상태를
  # 확인하지 않으면 기록이 통째로 사라진 채 "audit log 기록" 이라고 잘못 알리고 발행이
  # 계속됩니다. 실패는 차단으로 전파합니다 —
  # 리뷰 검증을 명시적으로 우회하면서 사유조차 남지 않는 발행은 허용하지 않습니다.
  local audit_dir
  audit_dir="$(dirname "$audit_log")"
  if ! mkdir -p "$audit_dir" 2>/dev/null; then
    printf 'archive: 종결 마커 검증 실패 — %s\n' "$fail_msg" >&2
    printf 'archive: audit 디렉터리를 만들 수 없습니다 (%s) — 우회 사유를 남길 수 없어 차단합니다.\n' "$audit_dir" >&2
    return 1
  fi
  if ! printf '%s | %s | %s | %s\n' "$(date '+%Y-%m-%d %H:%M')" "$slug" "$reason" "${audit_ref:-<세션없음>}" >> "$audit_log" 2>/dev/null; then
    printf 'archive: 종결 마커 검증 실패 — %s\n' "$fail_msg" >&2
    printf 'archive: audit log 기록에 실패했습니다 (%s) — 우회 사유를 남길 수 없어 차단합니다.\n' "$audit_log" >&2
    return 1
  fi
  printf 'archive: WARNING — review 검증 우회 (사유: %s; 종결 마커 상태: %s). audit log 기록.\n' "$reason" "$fail_msg" >&2
  [[ "$show_changed" == "1" ]] && _rd_seal_changed_paths_report
  return 0
}

# archive_status_precheck <allow 0|1> <reason> <slug> <audit_log> [fr_ref]
#
# 발행 대상 커밋의 task-state `status` 가 `아카이브 보류` 인지 검사합니다. 외부 검증을
# 기다리는 작업(`검증 중` 등)이나 리뷰를 마치지 않은 작업이 seal 우회와 겹쳐 발행되는 것을
# push 전에 막는 게이트입니다. `archive_review_precheck`(seal 검사)와 **서로 독립**입니다 —
# 한쪽 우회 플래그가 다른 쪽 판정을 바꾸지 않고, 각각 fail-closed 입니다.
#
# 판독 대상은 `archive_review_precheck` 와 같습니다: fr 모드는 fr tip, no-fr 은 HEAD.
# 워킹트리를 읽지 않습니다(「fr 에 커밋 → 기본 브랜치로 switch → archive.sh」 표준 흐름).
# 허용값은 `아카이브 보류` 정확 일치뿐이고, 판독 불가(파일·키 없음, 대상 커밋 없음)는 차단입니다.
# 우회(allow=1)는 사유가 필수이고 audit 로그에 `[status:<값>]` 로 남깁니다. 기록(mkdir·append)
# 실패는 차단입니다 — 사유가 남지 않는 우회 발행은 허용하지 않습니다.
#
# return 0=진행, 1=차단.
RD_ARCHIVE_STATUS_OK="아카이브 보류"
archive_status_precheck() {
  local allow="$1" reason="$2" slug="$3" audit_log="$4" fr_ref="${5:-}"
  local mode="" target="" status="" root="" tmp="" shown=""

  if [[ -z "$fr_ref" ]]; then
    fr_ref="$(state_read_field "fr-branch")"
  fi
  if mode="$(rd_branch_mode "$fr_ref" 2>/dev/null)"; then
    if [[ "$mode" == "fr" ]]; then
      target="$(rd_resolve_commit_oid "$fr_ref" 2>/dev/null)" || target=""
    else
      target="$(rd_resolve_commit_oid "HEAD" 2>/dev/null)" || target=""
    fi
  fi
  if [[ -n "$target" ]] && root="$(rd_repo_root)"; then
    tmp="$(mktemp "${TMPDIR:-/tmp}/rd-status-state.XXXXXX")" || tmp=""  # 실패하면 status 가 비어 판독 불가로 차단된다
    if [[ -n "$tmp" ]]; then
      if git -C "$root" show "${target}:${RD_SEAL_REL_STATE}" > "$tmp" 2>/dev/null; then
        status="$(_rd_kv_get "$tmp" "status")"
      fi
      rm -f "$tmp"
    fi
  fi

  [[ "$status" == "$RD_ARCHIVE_STATUS_OK" ]] && return 0

  shown="${status:-<판독 불가>}"
  if [[ "$allow" != "1" ]]; then
    if [[ "$mode" == "no-fr" && "$status" == "대기 중" ]]; then
      # no-fr 의 metadata cleanup 커밋은 Status 를 `대기 중` 으로 되돌립니다. 이 상태의
      # 재실행은 push 실패 같은 부분 성공 뒤의 복구입니다.
      printf "archive: HEAD 는 이미 cleanup 이후 상태('대기 중')입니다 — 부분 성공 뒤 재실행으로 보입니다.\n" >&2
      printf 'archive: 앞선 실행이 멈춘 원인(push 거부·네트워크 등)을 먼저 확인해 해결하십시오.\n' >&2
      # 최초 발행인데 Status 를 아직 옮기지 않은 경우도 같은 값이므로 일반 전이 순서를 함께 안내한다.
      printf 'archive: 최초 발행인데 Status 가 아직 옮겨지지 않은 것이라면 다음 순서로 옮기십시오:\n' >&2
      printf 'archive:   1. rd task set-status 로 구현 중 → 검증 중 까지 옮기고 검증을 마친 뒤 rd task set-status "diff review 대기" (이미 지난 단계는 건너뜀)\n' >&2
      printf 'archive:   2. final diff review 종결 → rd review seal <세션>\n' >&2
      printf 'archive:   3. rd task set-status "아카이브 보류" 후 task-state 를 커밋\n' >&2
      printf 'archive: 리뷰를 마친 커밋의 발행을 이어 갈지는 사람이 정합니다: --force-skip-review-check "<사유>" 와 --allow-status-mismatch "<사유>" 를 함께 줍니다 (각각 audit 기록).\n' >&2
    else
      printf "archive: Status 검사 실패 — 발행 대상 커밋의 Status 는 '%s' 입니다 ('%s' 만 발행할 수 있습니다).\n" "$shown" "$RD_ARCHIVE_STATUS_OK" >&2
      printf 'archive: 외부 검증 대기·미완료 작업의 발행을 막기 위한 검사입니다. 다음 순서로 옮기십시오:\n' >&2
      printf 'archive:   1. rd task set-status 로 구현 중 → 검증 중 까지 옮기고 검증을 마친 뒤 rd task set-status "diff review 대기" (이미 지난 단계는 건너뜀)\n' >&2
      printf 'archive:   2. final diff review 종결 → rd review seal <세션>\n' >&2
      printf 'archive:   3. rd task set-status "아카이브 보류" 후 task-state 를 커밋\n' >&2
      printf 'archive: 이 검사를 건너뛸지는 사람이 정합니다: --allow-status-mismatch "<사유>" (audit 기록)\n' >&2
    fi
    return 1
  fi
  if [[ -z "$reason" ]]; then
    printf "archive: Status 검사 실패 — 발행 대상 커밋의 Status 는 '%s' 입니다.\n" "$shown" >&2
    printf 'archive: --allow-status-mismatch 사유 필수\n' >&2
    return 1
  fi
  local audit_dir
  audit_dir="$(dirname "$audit_log")"
  if ! mkdir -p "$audit_dir" 2>/dev/null; then
    printf "archive: Status 검사 실패 — 발행 대상 커밋의 Status 는 '%s' 입니다.\n" "$shown" >&2
    printf 'archive: audit 디렉터리를 만들 수 없습니다 (%s) — 우회 사유를 남길 수 없어 차단합니다.\n' "$audit_dir" >&2
    return 1
  fi
  if ! printf '%s | %s | [status:%s] %s | %s\n' "$(date '+%Y-%m-%d %H:%M')" "$slug" "$shown" "$reason" "<세션없음>" >> "$audit_log" 2>/dev/null; then
    printf "archive: Status 검사 실패 — 발행 대상 커밋의 Status 는 '%s' 입니다.\n" "$shown" >&2
    printf 'archive: audit log 기록에 실패했습니다 (%s) — 우회 사유를 남길 수 없어 차단합니다.\n' "$audit_log" >&2
    return 1
  fi
  printf "archive: WARNING — Status 검사 우회 (사유: %s; 발행 대상 Status: %s). audit log 기록.\n" "$reason" "$shown" >&2
  return 0
}

# archive_publish_rebind_check <승인된 보호 트리 해시> <발행 대상 commit> [기록 커밋]
#
# precheck 가 승인한 트리와 **실제로 발행할 commit** 의 트리를 다시 결속합니다 (§2.2·§3.3.1).
#
# precheck 는 metadata cleanup commit 이전의 commit 을 봅니다. 그 뒤 cleanup commit 이 붙고
# 발행 대상 OID 가 확정되는데, 그 사이에 보호 경로를 바꾼 커밋이 HEAD 를 전진시키면 검증한
# 트리와 발행하는 트리가 갈라집니다. cleanup 이 `review-session` 포인터를 baseline 으로
# 되돌리므로 이 시점에 `rd_seal_verify` 를 다시 부를 수는 없습니다 — 그래서 승인 시점의
# 해시를 값으로 받아 대조합니다.
#
# 기록 커밋(셋째 인자, change spec 2026-11-18-0900 D3-3): 해시를 셀 때 PR 기록을 읽을 커밋입니다
# (`rd_protected_tree_hash <발행 대상> <기록 커밋>`). no-fr 은 리뷰 검사가 승인한 정리 전 커밋
# (`RD_ARCHIVE_REVIEWED_OID`)을 넘깁니다 — 정리 커밋은 PR 기록을 지우므로, 발행 대상에서 다시 읽으면
# PR merge 로 옮긴 포인터가 merged 커밋의 실제 내용으로 세어집니다. 인자가 둘이면 종전과 같습니다(발행
# 대상의 기록). 인자를 셋 넘겼는데 빈 값이고 승인 해시가 있으면 승인한 커밋을 모르는 것이므로 판정 불가로 막습니다.
#
#   return 0 — 일치. 발행해도 됩니다.
#   return 1 — 불일치. 미검토 코드가 섞였거나, 기록 커밋 인자가 빈 값입니다.
#   return 2 — 판정 불가 (인자 누락 또는 해시 계산 실패). fail-closed 라 통과가 아닙니다.
archive_publish_rebind_check() {
  local reviewed="${1-}" publish_oid="${2-}" rec="" cur=""
  if [[ "$#" -ge 3 ]]; then
    rec="${3-}"
    if [[ -z "$rec" && -n "$reviewed" ]]; then
      echo "archive: 승인한 커밋을 알 수 없어 발행 대상을 판정할 수 없습니다 — 리뷰 검사가 승인한 커밋(기록 커밋)이 비어 있습니다." >&2
      return 1
    fi
  fi
  if [[ -z "$reviewed" || -z "$publish_oid" ]]; then
    echo "archive: 발행 재대조에 필요한 값이 없습니다 (승인 해시 또는 발행 대상) — 판정 불가로 차단합니다." >&2
    return 2
  fi
  cur="$(rd_protected_tree_hash "$publish_oid" "$rec" 2>/dev/null)" || {
    echo "archive: 발행 대상의 보호 트리 해시를 계산할 수 없습니다 — 판정 불가로 차단합니다." >&2
    return 2
  }
  # 옛 목록(결함 보고 폴더가 기록 경로가 되기 전)으로 만든 마커의 승인 해시면 옛 목록으로 한 번 더 셉니다.
  # 경고는 내지 않습니다 — 이 승인 해시는 rd_seal_verify 가 옛 목록으로 맞춰 이미 경고한 마커 값입니다.
  if [[ "$cur" != "$reviewed" ]] \
     && [[ "$(_rd_seal_hash_before_late rd_protected_tree_hash "$publish_oid" "$rec" 2>/dev/null)" == "$reviewed" ]]; then
    cur="$reviewed"
  fi
  if [[ "$cur" != "$reviewed" ]]; then
    echo "archive: 발행 대상이 리뷰된 트리와 다릅니다 — 종결 마커 검증 이후 보호 경로가 바뀌었습니다." >&2
    echo "archive:   리뷰된 해시=${reviewed}" >&2
    echo "archive:   발행 대상(${publish_oid}) 해시=${cur}" >&2
    return 1
  fi
  return 0
}

# normalize_lexical_path <path>
# 경로를 lexical 규칙으로 정규화해 출력한다. 이 함수 자체는 파일시스템에 접근하지 않으므로
# symlink 를 해석하지 않는다. 실파일 동일성 판정은 호출측 is_shared_state_file 이 -ef 로
# 별도 수행한다 (change spec §4.2).
#
# 왜 세그먼트 스택인가: 단계별 문자열 처리(중복 '/' 압축 → 선두 './' 제거 → 'x/..' 축약)는
# 단계 간 순서에 의존하고, 한 단계가 만든 새 별칭을 앞 단계로 되돌리지 못한다. 실제로
# 'docs/./..' 는 '.' 제거와 '..' 축약이 서로를 만들어 내서 한 방향 주행으로는 잡히지 않고,
# 연속 선두 '../..' 는 일반 세그먼트처럼 지워져 프로젝트 밖 경로를 오탐 차단한다.
# '/'·'.'·'..' 를 한 번의 주행에서 함께 처리하면 이 계열의 누락이 구조적으로 생기지 않는다.
#
# 절대/상대 처리가 다르다:
#   절대 경로 — 루트 위로 올라갈 수 없다 ('/..' == '/'). 남는 '..' 는 버린다.
#   상대 경로 — 소진할 수 없는 선두 '..' 는 보존한다. 지우면 프로젝트 밖을 가리키는 표현이
#              프로젝트 안 경로로 바뀌어 오탐이 된다.
#
# bash 3.2 제약: 배열 push/pop 대신 '/' 로 join 한 문자열을 스택으로 쓴다.
normalize_lexical_path() {
  local path="$1"
  local abs=0
  case "$path" in /*) abs=1 ;; esac
  local stack="" lead="" seg rest="$path"
  while [[ -n "$rest" ]]; do
    seg="${rest%%/*}"
    if [[ "$seg" == "$rest" ]]; then rest=""; else rest="${rest#*/}"; fi
    case "$seg" in
      ''|.)
        # 빈 세그먼트(중복 '/')와 '.' 는 버린다
        ;;
      ..)
        if [[ -n "$stack" ]]; then
          if [[ "$stack" == */* ]]; then stack="${stack%/*}"; else stack=""; fi
        elif [[ $abs -eq 1 ]]; then
          : # 루트 위로는 올라갈 수 없다
        else
          if [[ -n "$lead" ]]; then lead="${lead}/.."; else lead=".."; fi
        fi
        ;;
      *)
        if [[ -n "$stack" ]]; then stack="${stack}/${seg}"; else stack="$seg"; fi
        ;;
    esac
  done
  if [[ $abs -eq 1 ]]; then
    printf '/%s' "$stack"
  elif [[ -n "$lead" && -n "$stack" ]]; then
    printf '%s/%s' "$lead" "$stack"
  elif [[ -n "$lead" ]]; then
    printf '%s' "$lead"
  else
    printf '%s' "$stack"
  fi
}

# is_shared_state_file <filepath>
# orchestrator(메인 세션) 전용 공유 진행 상태 파일인지 판정합니다. return 0 = 그렇습니다.
# 이 hook 에 남은 유일한 판정 집합입니다 — "주체 게이트에서 막을 파일".
# 집합을 진행 상태 3종으로 좁게 유지합니다. spec/plan/report 는 단일 작성자 산출물이라
# 경합 대상이 아니고, SESSION.md/CHECKPOINT.md/turns 는 외부 CLI 프로세스가 작성해
# 최상위 판별 필드(agent_type, 없으면 agent_id)가 없으므로 넣어도 무효입니다.
#
# 왜 정규화가 필요한가: 원시 문자열 매칭은 '<root>/../<basename>/x' 처럼 벗어난 뒤
# 되돌아오는 경로를 놓친다(2026-08-17). 이 판정은 블랙리스트라 미매칭이 "통과" 이므로,
# 아래 ② 의 -ef 보조 판정으로 lexical 정규화가 놓치는 별칭까지 함께 막는다.
# 대상 경로와 project_root 를 **둘 다** 정규화한다 — project_root 쪽만 원시 문자열로 두면
# '<root>/../<basename>/x' 처럼 벗어난 뒤 되돌아오는 경로를 놓친다.
# 판정 대상은 이름이 아니라 파일이다 — 정규화 문자열 일치(①)와 실파일 동일성(②) 둘 다
# return 0 이다. 비지원으로 남는 것은 ② 의 대상이 아직 존재하지 않는 경우다.
is_shared_state_file() {
  local rel norm root_norm cand
  norm="$(normalize_lexical_path "$1")"
  case "$norm" in
    /*)
      root_norm="$(normalize_lexical_path "$project_root")"
      if [[ "$norm" == "${root_norm}/"* ]]; then
        rel="${norm#"${root_norm}/"}"
      else
        # 프로젝트 밖 절대 경로 — 이 게이트의 대상이 아니다
        return 1
      fi
      ;;
    *)
      # 상대 경로. 선두 '..' 가 보존되어 있으면 아래 case 에 매칭되지 않아 통과한다.
      rel="$norm"
      ;;
  esac

  # ① lexical 정확 일치. 파일이 아직 없어도(생성 전) 판정된다.
  case "$rel" in
    CURRENT_TASK.md|REQUEST.md) return 0 ;;
    rd-workflow-workspace/.lifecycle/task-state) return 0 ;;
  esac

  # ② 실파일 동일성 보조 판정.
  # macOS 기본 볼륨은 대소문자를 구분하지 않으므로 'current_task.md' 가 정본과 **같은 실파일**
  # 을 가리킨다(실측 확인). ① 의 정확 문자열 비교로는 통과하므로 여기서 잡는다.
  # -ef 는 device+inode 비교이며 bash builtin 이라 외부 명령이 늘지 않는다.
  # "그 볼륨에서 실제로 같은 파일일 때만" 차단하므로 case-sensitive 볼륨에서는
  # 소문자 파일이 별개이거나 부재여서 오탐이 생기지 않는다 — 모든 플랫폼에서 세 이름을
  # case-insensitive 예약하는 방식보다 오탐이 없다(change spec §4.2).
  # 부수 효과: 차단 집합 3종을 가리키는 symlink·hardlink 도 함께 잡힌다.
  # 한계: 양쪽 경로가 실제로 존재할 때만 참이다. task-state 가 아직 없는 마이그레이션 전
  #       상태에서는 그 파일의 case alias 를 잡지 못한다(정본 이름은 ① 이 계속 잡는다).
  #       또 절대 경로가 project_root 접두와 불일치하면 ② 에 도달하기 전에 return 1 이므로,
  #       루트를 심링크 경유 절대 경로로 지칭하면(예: /tmp/proj-link/CURRENT_TASK.md)
  #       같은 실파일이어도 차단되지 않는다. 기존 :33 의 밖 경로 통과와 같은 경계다.
  for cand in CURRENT_TASK.md REQUEST.md rd-workflow-workspace/.lifecycle/task-state; do
    if [[ "${project_root}/${rel}" -ef "${project_root}/${cand}" ]]; then
      return 0
    fi
  done
  return 1
}

# --- 차단 계측 (guard-block-instrumentation) ---
#
# 가드가 실제로 무엇을 막았는지 한 줄씩 남긴다. 목적은 나중에 사람이 「이 가드가 실수를
# 잡았나, 정당한 작업만 막았나」를 판정하는 것이다 — 가드는 늘기만 하고 은퇴하지 않는데
# 은퇴를 판정할 데이터가 없었다.
#
# **왜 EXIT trap 이 아닌가.** 처음엔 이 파일에 EXIT trap 을 하나 달아 모든 가드를 자동으로
# 덮으려 했다. 폐기했다 — 이 파일을 source 하는 곳은 hooks 만이 아니고
# `lifecycle/archive.sh`·`lifecycle/test_lifecycle.sh` 도 포함되며, `test_lifecycle.sh` 는
# **조용한 중단 센티넬 EXIT trap** 을 먼저 걸고 나중에 이 파일을 source 한다. bash 는 EXIT
# trap 을 하나만 가지므로 나중에 건 쪽이 앞의 것을 말없이 지운다 — 계측이 그 센티넬을
# 무력화했다(`self_test.sh lifecycle` 이 검출). 반대로 소비자가 나중에 trap 을 걸면 계측이
# 조용히 꺼진다. **동작하는 것처럼 보이면서 꺼지는 것이 잊을 수 있는 것보다 나쁘다.**
#
# 그래서 차단 지점마다 `guard_deny` 를 부른다. 「새 가드가 계측을 빠뜨릴 수 있다」는 약점은
# `self_test.sh` 의 구조 검사(`guard_deny_convention_check`)가 대신 막는다. 그 검사는 텍스트
# 기반이므로 모든 셸 표현을 증명하지는 못한다 — 규약 위반을 흔한 형태에서 잡는 장치다.
#
# **통과는 기록하지 않는다.** 모든 Bash·Edit·Write 호출마다 한 줄씩 쌓이면 로그가 무의미해
# 지고 저장소가 부풀어 오른다. 알고 싶은 것은 "무엇을 막았나" 다.
#
# **로그가 자라는 것을 회전으로 감추지 않는다.** 차단은 드물어야 정상이므로, 로그가 빠르게
# 자란다면 그 자체가 「이 가드가 정당한 작업을 막고 있다」는 신호다. 조용히 버리지 않는다.
#
# **경로는 env 로 override 할 수 있다.** 편의가 아니라 오염 방지다 — 차단 가드의 테스트는
# **실제 hook** 을 부르고 hook 은 자기 위치에서 project_root 를 도출하므로, 그냥 두면 검증이
# 운영 감사 로그에 쓴다(실측: `self_test.sh hooks` 한 번에 28줄). 그러면 로그가 테스트
# 잡음으로 채워져 「이 가드가 무엇을 막았나」를 볼 수 없다. `self_test.sh` 와 **실제 hook 을
# 부르는 개별 테스트가 각각** 이 변수를 임시 경로로 돌린다(둘 다 필요하다 — self_test 만
# 격리하면 테스트를 직접 실행하는 정상적인 개발 경로가 여전히 오염시킨다).
RD_GUARD_BLOCK_LOG="${RD_GUARD_BLOCK_LOG:-${project_root}/rd-workflow-workspace/.lifecycle/guard-block-audit.log}"

# _rd_guard_sanitize <문자열> — 한 차단 = 한 줄을 보장한다.
#
# **외부 바이너리를 쓰지 않는다.** 초판은 `tr`·`cut` 을 썼는데, 그것들이 없는 제한된 PATH
# (테스트의 격리 환경, 최소 컨테이너)에서 127 로 죽어 **차단(2)이 127 로 나갔다.** 차단이
# 차단으로 보이지 않게 되는 실제 버그였다. 제어문자 치환과 길이 제한을 bash 3.2 의 패턴
# 치환·부분문자열로만 한다. 필드 구분자(`|`)도 공백으로 바꿔 열이 밀리지 않게 한다.
_rd_guard_sanitize() {
  local v="${1-}"
  v="${v//[[:cntrl:]]/ }"
  v="${v//|/ }"
  printf '%s' "${v:0:200}"
}

# _rd_guard_cmd_summary <명령 원문> — **인자를 버리고 프로그램 이름만 남긴다.**
#
# **원문 명령을 기록하면 안 된다.** headless 차단은 임의의 Bash 명령에 걸리므로 토큰이 담긴
# `curl -H "Authorization: Bearer …"` 나 환경변수 대입이 그대로 들어온다. 감사 목적에는
# 「어떤 종류의 명령을 막았나」가 충분하고, 인자는 필요 없다. 로그를 추적 제외로 두는 것과
# 별개로 내용 자체를 줄인다 — 두 방어를 함께 둔다.
#
# **첫 토큰을 그대로 믿으면 안 된다.** 초판은 공백까지 잘라 프로그램 이름으로 봤는데, bash
# 의 리다이렉션·here-string 연산자는 **공백 없이 붙을 수 있다** — `cat<<<SECRET` 이나
# `printf>/secret/path` 는 첫 토큰 자체에 비밀을 담는다(리뷰에서 실측). 선행 환경변수 대입
# (`TOKEN=abc curl …`)도 같은 부류다.
#
# 그래서 **화이트리스트로 판정한다.** 첫 토큰이 프로그램 이름으로 안전하다고 확신할 수 있는
# 문자만으로 되어 있을 때에만 그 값을 남기고, 그 밖에는 고정 표식으로 축약한다. 셸 연산자·
# 인용·확장이 섞이면 안전한 이름을 확신할 수 없으므로 보수적으로 버린다. 입력을 실행하거나
# 셸에 평가시키지 않는다.
_rd_guard_cmd_summary() {
  local c="${1-}" first
  c="${c#"${c%%[![:space:]]*}"}"          # 앞 공백 제거
  first="${c%%[[:space:]]*}"
  [[ -n "$first" ]] || { printf '%s' '-'; return 0; }
  case "$first" in
    *=*) printf '%s' '<env-assign>'; return 0 ;;   # 값이 비밀일 수 있다
  esac
  # 허용: 영숫자 · _ . - + / (경로 포함 실행 파일 이름). 그 밖의 문자가 하나라도 있으면 버린다.
  case "$first" in
    *[!A-Za-z0-9_.+/-]*) printf '%s' '<unparsed>'; return 0 ;;
  esac
  printf '%s' "${first##*/}"                        # 경로가 붙어 있으면 이름만
}

# guard_deny — 차단을 기록하고 exit 2 로 끝낸다. **가드의 마지막 줄에서 `exit 2` 대신 쓴다.**
#
# **기록 실패가 차단을 바꾸면 안 된다.** 로그를 못 써도 차단은 차단이다. 그래서 외부
# 바이너리에 의존하지 않고(`date` 만 예외이며 실패해도 `||` 로 흡수), 쓰기 실패를 흡수한 뒤
# 반드시 `exit 2` 한다.
#
# **다만 실패를 숨기지는 않는다.** 초판은 모든 실패를 무음으로 흡수했는데, 이 기능은 사람이
# 로그를 보고 가드를 평가하는 것이므로 누락을 모르면 「차단한 적 없음」이라는 반대 결론으로
# 이어진다. 셸의 원시 오류(차단 안내를 오염시킨다)는 막고, 대신 **우리가 만든 한 줄 경고와
# 로그 경로**를 보여준다. 원래 차단 안내와 exit 2 는 그대로다.
#
# **리다이렉션 실패는 명령이 아니라 셸이 보고한다.** `printf ... >> f 2>/dev/null` 은 `>>`
# 자체가 실패할 때 메시지를 막지 못하므로(실측), 블록으로 감싼다.
#
# **`reason` 인자(선택, guard-block-reason-identifier)** — 한 가드 안에 판정 분기가 여럿일 때
# 로그 한 줄만으로 어느 분기였는지 구별하기 위한 짧은 고정 식별자다. 형식은
# `<가드 파일명(접미사 제외)>.<분기 토큰>` (예: `pre_commit_archive_gate.incomplete-source-fr`).
# **자유 텍스트를 넣지 않는다** — 고정 토큰만 허용해야 원문 인자 미기록(F1) 방향과 양립한다.
# **필수 인자가 아니다.** 소비 프로젝트의 vendored 사본·extension 가드가 인자 없이
# `guard_deny`를 호출해도 깨지지 않아야 한다(하위호환) — 그래서 인자를 생략하면 `reason=`
# 필드 자체를 붙이지 않는다(빈 값 강제가 아니라 필드 누락으로 하위호환한다). 이 저장소 안의
# 호출부(스캔 범위: `rd-workflow/scripts/hooks/*.sh` + `_ROOT_FILES` 사본, `test_*` 제외)는
# `self_test.sh`의 `guard_deny_convention_check`가 식별자 누락을 강제한다.
guard_deny() {
  local reason="${1-}"
  local guard tool target sid ts line dir src cmd
  src="${BASH_SOURCE[1]:-${BASH_SOURCE[0]}}"
  guard="${src##*/}"
  [[ -n "$guard" ]] || guard="unknown"

  tool=""; target=""; sid=""
  if [[ -n "${_hook_input:-}" ]]; then
    tool="$(_rd_guard_json_get '.tool_name' 'tool_name')"
    sid="$(_rd_guard_json_get '.session_id' 'session_id')"
    cmd="$(_rd_guard_json_get '.tool_input.command' 'tool_input.command')"
    if [[ -n "$cmd" ]]; then
      target="$(_rd_guard_cmd_summary "$cmd")"
    else
      # Edit·Write 는 file_path 가 실질 대상이다. 인자가 아니라 경로이므로 그대로 남긴다.
      target="$(_rd_guard_json_get '.tool_input.file_path' 'tool_input.file_path')"
    fi
  fi

  ts="$(date '+%Y-%m-%dT%H:%M:%S%z' 2>/dev/null)" || ts=""
  [[ -n "$ts" ]] || ts="unknown-time"

  line="${ts} | $(_rd_guard_sanitize "$guard")"
  line="${line} | rc=2"
  line="${line} | tool=$(_rd_guard_sanitize "${tool:--}")"
  line="${line} | target=$(_rd_guard_sanitize "${target:--}")"
  line="${line} | session=$(_rd_guard_sanitize "${sid:--}")"
  # **필드는 항상 끝에 추가한다.** 기존 필드 순서를 바꾸지 않아야 기존 소비 도구(수동
  # grep·test_guard_block_log.sh)의 파싱 가정이 깨지지 않는다. 인자가 없으면 이 필드
  # 자체를 붙이지 않는다 — 무인자 호출 시 로그 줄이 이 변경 이전과 바이트 동일하다.
  if [[ -n "$reason" ]]; then
    line="${line} | reason=$(_rd_guard_sanitize "$reason")"
  fi

  # **슬래시가 없으면 부모는 현재 디렉터리다.** `${v%/*}` 는 슬래시 없는 값을 그대로
  # 돌려주므로, `RD_GUARD_BLOCK_LOG=audit.log` 같은 상대 파일명에서는 `mkdir -p audit.log` 가
  # **로그 파일 자리에 디렉터리를 만들고** 이후 모든 append 가 영구 실패한다(리뷰에서 실측 —
  # 경고는 권한 문제라고 안내하지만 권한을 고쳐도 기록되지 않는다).
  case "$RD_GUARD_BLOCK_LOG" in
    */*) dir="${RD_GUARD_BLOCK_LOG%/*}" ;;
    *)   dir="." ;;
  esac
  { mkdir -p "$dir"; } 2>/dev/null || true
  if ! { printf '%s\n' "$line" >> "$RD_GUARD_BLOCK_LOG"; } 2>/dev/null; then
    printf '[guard] 차단은 적용됐으나 감사 로그 기록에 실패했습니다 — %s\n' \
      "$RD_GUARD_BLOCK_LOG" >&2
    printf '[guard] 이 차단은 은퇴 심사 데이터에 남지 않습니다. 경로 쓰기 권한을 확인하십시오.\n' >&2
  fi
  exit 2
}

# --- JSON 파싱 ---
# hook 입력 읽기(read_hook_input·extract_json_field·read_hook_agent_id·hook_input_cwd·
# hook_input_bool_true·_rd_guard_json_get)는 rd-hook-input 바이너리를 부르는 _hook_input.sh 에 있다.
# 이 파일만 source 하던 hook·사용자 hook 이 그대로 쓰도록 여기서 source 한다.
_gc_d="."
case "${BASH_SOURCE[0]}" in */*) _gc_d="${BASH_SOURCE[0]%/*}" ;; esac
source "${_gc_d}/_hook_input.sh"
unset _gc_d

# --- 판정 루트 해석 (gate-hook-root-from-cwd) ---
# gate 는 판정 루트(project_root)를 hook 파일 위치로 정한다. 세션이 다른 worktree 를 건드리면
# 건드린 대상이 속한 worktree 로 판정 루트를 옮긴다.

# _git_common_dir <디렉터리> — git 공용 디렉터리의 물리 경로. git 밖이면 빈 문자열.
_git_common_dir() {
  local g
  g="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
  [[ -n "$g" && -d "$g" ]] || return 0
  (cd -P "$g" 2>/dev/null && pwd -P) || true
}

# _nearest_existing_dir <경로> — 경로 자신(디렉터리)이거나 가장 가까운 존재하는 상위 디렉터리.
_nearest_existing_dir() {
  local d="$1"
  [[ "$d" == /* ]] || d="${hook_root_default}/${d}"
  while [[ ! -d "$d" && "$d" != "/" && -n "$d" ]]; do d="$(dirname "$d")"; done
  printf '%s' "$d"
}

# resolve_target_root <경로> — 한 줄을 출력한다. 항상 rc 0.
#   same <물리 경로 최상위> : 같은 git 저장소(공용 디렉터리 동일)
#   other                  : git 저장소지만 공용 디렉터리가 다름
#   none                   : git 밖이거나 hook_root_default 가 git 밖이라 비교할 수 없음
resolve_target_root() {
  local d top common mine
  d="$(_nearest_existing_dir "$1")"
  top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || top=""
  if [[ -z "$top" ]]; then echo none; return 0; fi
  mine="$(_git_common_dir "$hook_root_default")"
  if [[ -z "$mine" ]]; then echo none; return 0; fi
  common="$(_git_common_dir "$d")"
  if [[ -z "$common" ]]; then echo none; return 0; fi
  if [[ "$common" == "$mine" ]]; then
    printf 'same %s\n' "$(cd -P "$top" 2>/dev/null && pwd -P || printf '%s' "$top")"
  else
    echo other
  fi
  return 0
}

# gate_rebind_root <루트> — project_root 를 옮긴다. env 로 받지 않은 task-state 경로는 새 루트로 다시 계산한다.
# 차단 감사 로그 경로(RD_GUARD_BLOCK_LOG)는 바꾸지 않는다 — 로그는 hook 을 실행한 체크아웃에 남긴다.
gate_rebind_root() {
  project_root="$1"
  if [[ "$_rd_task_state_from_env" != 1 ]]; then
    TASK_STATE_PATH="${project_root}/rd-workflow-workspace/.lifecycle/task-state"
  fi
  if [[ "$_rd_backup_dir_from_env" != 1 ]]; then
    STATE_MIGRATION_BACKUP_DIR="${project_root}/rd-workflow-workspace/.lifecycle/migration-backup"
  fi
}

# gate_root_notice [--cd-hint] — 판정 루트가 hook 파일 위치와 다를 때만 어느 worktree 로 판정했는지 stderr 에 알린다.
#   --cd-hint: 차단 안내에 실행할 명령이 있는 gate 가 준다. 안내 명령은 상대 경로라 판정 루트 최상위에서
#   실행해야 하므로, 셸 위치(hook 입력 cwd)가 판정 루트와 다르면 붙여 넣을 수 있는 cd 줄을 더한다.
#   차단된 명령 안의 `cd X &&` 는 실행되지 않았으므로 셸 위치는 입력 cwd 그대로다.
#   cwd 가 없으면 위 판정 기준 줄과 같은 조건(hook 파일 위치와 다를 때)으로 붙인다.
#   경로는 %q 로 셸 리터럴 인자 하나로 인용한다 — 붙여 넣어도 경로의 공백·$·백틱을 셸 구문으로 평가하지 않는다.
gate_root_notice() {
  local cur cwd cwd_phys show_cd=0
  cur="$(cd -P "$project_root" 2>/dev/null && pwd -P)" || cur="$project_root"
  if [[ "$cur" != "$hook_root_default_phys" ]]; then
    echo "[guard] 판정 기준 worktree: ${project_root}" >&2
  fi
  if [[ "${1:-}" == "--cd-hint" ]]; then
    cwd="$(hook_input_cwd)"
    if [[ -n "$cwd" ]]; then
      cwd_phys="$(cd -P "$cwd" 2>/dev/null && pwd -P)" || cwd_phys="$cwd"
      [[ "$cwd_phys" != "$cur" ]] && show_cd=1
    elif [[ "$cur" != "$hook_root_default_phys" ]]; then
      show_cd=1
    fi
    if [[ "$show_cd" == 1 ]]; then
      printf '[guard] 위 안내의 명령은 판정한 worktree 최상위에서 실행하세요: cd %q\n' "$cur" >&2
    fi
  fi
  return 0
}

# --- commit scan 계약 (guard-hook-commit-target-scope) ---
# 이 아래는 커밋 판정 해석기(rd-commit-scan 바이너리)의 bash 계약이다. 위쪽 기존 함수와 독립적이다.
# 이 마커는 지우지 말 것.

# 이 파일과 바이너리 사이의 규약 번호. 바이너리의 `--abi` 와 다르면 바이너리가 78 로 거절한다.
RD_COMMIT_SCAN_ABI=1

# commit_target_roots 의 1단 필터 정규식. `commit` 글자 사이에 `\`·`'`·`"` 한 글자 또는 `\`+개행(줄 이음)이 몇 번 끼어도 찾는다.
_rd_cp_g='([\'"'"'"]|\\'$'\n'')*'
_RD_COMMIT_PROBE_RE="c${_rd_cp_g}o${_rd_cp_g}m${_rd_cp_g}m${_rd_cp_g}i${_rd_cp_g}t"

# _commit_scan_run <명령> <시작> — 바이너리로 판정하고 결과를 _cs_* 변수에 담는다(공개 계약 아님, 내부 함수).
#   _cs_gate·_cs_uncertain·_cs_ncand·_cs_cand_<i>·_cs_npath·_cs_path_<i>
# 반환: 0 판정 / 1 판정 불가(바이너리 1·65) / 그 밖 = 쓸 수 없음(rd_core_run 의 69 또는 바이너리의 원래 코드, 2 포함)
# 입력(사실 JSON 한 줄 + 명령 원문)은 변수에 담지 않고 파이프로 바로 넘긴다(명령 치환 하나에 약 0.6ms).
# cdpath 는 CDPATH 가 내보낸 변수이고 비어 있지 않을 때만 넘긴다(awk 는 ENVIRON 만 읽었다).
# stderr 는 버린다. 사유는 알릴 때 commit_scan_check 로 다시 얻는다.
_commit_scan_run() {
  local cmd="$1" start="$2" out rc
  _cs_gate=0; _cs_uncertain=0; _cs_ncand=0; _cs_npath=0
  _hook_input_core 2>/dev/null || return 69
  if out="$( { printf '{"start_dir":'; rd_json_str "$start"; printf ',"cdpath":'
               if compgen -e -X '!CDPATH' CDPATH >/dev/null 2>&1 && [[ -n "${CDPATH-}" ]]; then rd_json_str "$CDPATH"; else printf null; fi
               printf '}\n'; printf '%s' "$cmd"; } | rd_core_run commit-scan "$RD_COMMIT_SCAN_ABI" scan 2>/dev/null)"; then
    rc=0
  else
    rc=$?
  fi
  case "$rc" in
    0) eval "$out"; return 0 ;;
    1|65) return 1 ;;
    *) return "$rc" ;;
  esac
}

# commit_scan_check — 바이너리를 쓸 수 있는지(규약 번호 일치 포함) 확인한다. 종료 코드를 돌려주고 stderr 를 그대로 낸다.
commit_scan_check() {
  _hook_input_core || return $?
  rd_core_run commit-scan "$RD_COMMIT_SCAN_ABI" check
}

# commit_scan_off_exit [<종료 코드> [<명령>]] — 커밋 판정 가드가 꺼졌음을 알리고 hook 을 0 으로 끝낸다(통과).
# 사유는 commit_scan_check 의 stderr 첫 줄(끝 마침표 뗌). check 가 성공하면 <명령>(기본 scan)이 비정상 종료한 것이다.
commit_scan_off_exit() {
  local code="${1:-?}" sub="${2:-scan}" reason="" rc=0
  if reason="$(commit_scan_check 2>&1 >/dev/null)"; then rc=0; else rc=$?; fi
  reason="${reason%%$'\n'*}"
  if [[ "$rc" == 0 ]]; then
    reason="rd-commit-scan ${sub} 이 비정상 종료했습니다 (종료 코드 ${code})"
  elif [[ -z "$reason" ]]; then
    reason="rd-commit-scan check 가 비정상 종료했습니다 (종료 코드 ${rc})"
  fi
  reason="${reason%.}"
  rd_core_off_notice "커밋 판정 가드가" "$reason"
  exit 0
}

# 실행 위치의 git commit 호출을 **모두** 집계한다.
# 인자 : $1=명령 문자열, $2=시작 디렉토리(생략 시 project_root)
# stdout: 1행  gate=<0|1> uncertain=<0|1> ncand=<N>
#         2..N+1행  차단 후보 커밋의 실행 위치 절대경로
# 반환  : 0 판정 성공 / 2 판정 불가 또는 바이너리를 쓸 수 없음(호출측이 현행 문자열 판정으로 폴백)
#
# 명령 하나에 커밋이 여러 개일 수 있다. 첫 커밋만 보면
# `git -C <밖> commit; git commit` 의 두 번째 커밋이 통과해버리므로 끝까지 집계한다.
scan_command_commit() {
  local cmd="$1" start="${2:-${project_root}}" i=1
  _commit_scan_run "$cmd" "$start" || return 2
  printf 'gate=%s uncertain=%s ncand=%s\n' "$_cs_gate" "$_cs_uncertain" "$_cs_ncand"
  while [[ $i -le $_cs_ncand ]]; do
    eval "printf '%s\\n' \"\${_cs_cand_$i}\""
    i=$((i + 1))
  done
  return 0
}

# 현행(폴백) 문자열 판정 — 스캐너가 판정 불가(바이너리 종료 코드 1·65)를 낼 때만 사용한다.
# 바이너리를 쓸 수 없으면(없음·규약 번호 불일치 등) 이 판정으로 폴백하지 않고 커밋 판정 가드를 끈 뒤 알린다(commit_scan_off_exit).
# 제거된 fr_branch_gate 가 자기 경계 정규식을 폴백으로 쓰던 자리라 이 함수는 쓰지 않습니다.
_legacy_commit_glob() {
  local cmd="$1"
  [[ "$cmd" == *git\ *commit* || "$cmd" == *git$'\t'*commit* || "$cmd" == git\ commit* ]]
}

# target 이 세션 프로젝트 밖임이 **보장**되는가 (0 = 밖 확정 → 그 커밋은 판정 생략 가능)
# 조건: 리터럴 확정 + 실재하는 디렉토리 + 물리 경로 해석 후에도 프로젝트 밖
commit_target_is_outside() {
  local t="$1" phys pr
  [[ -n "$t" && "$t" != "?" && "$t" != "-" ]] || return 1
  [[ -d "$t" ]] || return 1
  phys="$(cd -P "$t" 2>/dev/null && pwd -P)" || return 1
  pr="$(cd -P "${project_root}" 2>/dev/null && pwd -P)" || return 1
  [[ "${phys}/" == "${pr}/"* ]] && return 1
  return 0
}

# _git_dir_owner <경로> — 경로가 git 디렉터리(`GIT_DIR=<x>/.git` 같은 값) 안이면 그 index 를 쓰는 worktree 를, 아니면 경로를 그대로 출력한다.
#   git 디렉터리 안에서는 rev-parse --show-toplevel 이 실패해 저장소를 알 수 없기 때문이다.
#   <x>/.git/worktrees/<이름> 은 linked worktree 의 git 디렉터리다 — 그 안의 gitdir 파일(절대 또는 그 파일 위치 기준 상대 경로)이 가리키는 worktree 로 푼다.
_git_dir_owner() {
  local p="$1" g w
  if [[ "$p" =~ ^(.*/\.git/worktrees/[^/]+)(/|$) && -f "${BASH_REMATCH[1]}/gitdir" ]]; then
    w="${BASH_REMATCH[1]}"
    g="$(head -n 1 "${w}/gitdir" 2>/dev/null)"
    # `git worktree add --relative-paths` 는 gitdir 에 그 파일 위치 기준의 상대 경로를 쓴다.
    [[ -n "$g" && "$g" != /* ]] && g="${w}/${g}"
    [[ -n "$g" ]] && { printf '%s\n' "$(dirname "$g")"; return 0; }
  fi
  if [[ "$p" =~ ^(.*)/\.git(/|$) ]]; then printf '%s\n' "${BASH_REMATCH[1]:-/}"; return 0; fi
  printf '%s\n' "$p"
}

# commit_target_roots <명령> <hook 이름> — 커밋 gate 용. 판정할 루트를 한 줄에 하나씩(중복 제거, 물리 경로) 출력한다.
# 0줄 = 판정할 커밋 없음. 반환 0, 또는 바이너리를 쓸 수 없을 때 그 종료 코드(호출부가 commit_scan_off_exit 로 알리고 통과).
# 1단 필터 — 정규식 하나(_RD_COMMIT_PROBE_RE)로 `commit` 을 찾는다. 글자 사이의 따옴표·`\`+개행(줄 이음)은 건너뛴다.
# archive gate 의 1단 필터와 같은 통과 집합이다(그쪽은 JSON 표기 기준).
# 비교는 LC_ALL=C 에서 하고 원래 상태로 되돌린다.
# `$'…'`(ANSI-C 인용)는 escape 로 문자를 만들 수 있어 있으면 무조건 스캐너로 보낸다.
# 여기서의 과탐은 무해하다(최종 판정은 스캐너가 한다).
# 진단: 후보가 모두 밖이면 「판정 생략」, 위치가 불확실하면 「대상 디렉토리를 확정할 수 없어」 를 stderr 에 낸다.
# 스캐너 출발점은 hook 입력 cwd 그대로다(cd ..·git -C ../x 를 실제 위치에서 계산). cwd 가 없거나 git 밖이면 hook_root_default.
commit_target_roots() {
  local cmd="$1" hook="${2:-guard}" _lc_set _lc_val _hit start start_res start_root gate unc ncand t res r rc i
  local roots="" inside=0 seen=0
  _lc_set="${LC_ALL+1}"; _lc_val="${LC_ALL-}"; LC_ALL=C
  if [[ $cmd =~ $_RD_COMMIT_PROBE_RE || "$cmd" == *\$\'* ]]; then _hit=1; else _hit=0; fi
  if [[ -n "$_lc_set" ]]; then LC_ALL="$_lc_val"; else unset LC_ALL; fi
  [[ "$_hit" == 1 ]] || return 0
  start="$(hook_input_cwd)"; start_res=none
  [[ -n "$start" ]] && start_res="$(resolve_target_root "$start")"
  case "$start_res" in
    same\ *) start_root="${start_res#same }" ;;
    other)    start_root="$hook_root_default" ;;
    *)        start_root="$hook_root_default"; start="$hook_root_default" ;;
  esac
  _roots_add() {
    case $'\n'"$roots"$'\n' in *$'\n'"$1"$'\n'*) ;; *) roots="${roots:+${roots}$'\n'}$1" ;; esac
  }
  # set -e 아래에서도 끝나지 않게 if 로 받는다.
  if _commit_scan_run "$cmd" "$start"; then rc=0; else rc=$?; fi
  case "$rc" in
    0) ;;
    1)
      printf '[%s] 스캐너 폴백(scan-unavailable) — 문자열 판정으로 처리합니다.\n' "$hook" >&2
      _legacy_commit_glob "$cmd" && printf '%s\n' "$start_root"
      return 0
      ;;
    *) return "$rc" ;;
  esac
  gate="$_cs_gate"; unc="$_cs_uncertain"; ncand="$_cs_ncand"
  [[ "$gate" == 1 ]] || return 0
  if [[ "$unc" == 1 ]]; then
    # 위치를 모르면 넓게 검사한다. 셸 문법을 더 해석하지 않고 명령 문자열의 절대 경로 토큰을 모두 모아
    # 같은 저장소(공용 git 디렉터리가 같은 worktree)의 루트를 판정 루트에 더한다. 다른 저장소·git 밖 경로는 버린다.
    # 커밋 메시지 안의 경로처럼 위치가 아닌 경로도 세므로 검사가 늘 수 있다(사용자 결정 — 놓치는 것보다 낫다).
    _roots_add "$start_root"
    local extra=0 before
    i=1
    while [[ $i -le $_cs_npath ]]; do
      eval "t=\${_cs_path_$i}"
      i=$((i + 1))
      [[ -n "$t" ]] || continue
      res="$(resolve_target_root "$(_git_dir_owner "$t")")"
      case "$res" in
        same\ *) before="$roots"; _roots_add "${res#same }"; [[ "$roots" != "$before" ]] && extra=$((extra + 1)) ;;
      esac
    done
    if [[ $extra -gt 0 ]]; then
      printf '[%s] 대상 디렉토리를 확정할 수 없어 세션 프로젝트와 명령에 나온 같은 저장소의 worktree %d곳을 함께 판정합니다.\n' "$hook" "$extra" >&2
    else
      printf '[%s] 대상 디렉토리를 확정할 수 없어 세션 프로젝트 기준으로 판정합니다.\n' "$hook" >&2
    fi
  fi
  if [[ "$ncand" -gt 0 ]]; then
    i=1
    while [[ $i -le $ncand ]]; do
      eval "t=\${_cs_cand_$i}"
      i=$((i + 1))
      [[ -n "$t" ]] || continue
      seen=$((seen + 1))
      if [[ "$t" == "?" || "$t" == "-" ]]; then
        _roots_add "$start_root"; inside=1; continue
      fi
      res="$(resolve_target_root "$t")"
      if [[ -d "$t" ]]; then
        case "$res" in
          same\ *) r="${res#same }" ;;
          other)    continue ;;
          *)        commit_target_is_outside "$t" && continue; r="$hook_root_default" ;;
        esac
      else
        case "$res" in same\ *) r="${res#same }" ;; *) r="$start_root" ;; esac
      fi
      inside=1; _roots_add "$r"
    done
  else
    _roots_add "$start_root"   # gate=1 인데 후보 목록이 비면 fail-closed
  fi
  if [[ "$unc" != 1 && $inside -eq 0 && $seen -eq "$ncand" && "$ncand" -gt 0 ]]; then
    printf '[%s] 판정 생략 — 커밋 %d건 모두 세션 프로젝트 밖입니다. 이 커밋들은 이 프로젝트의 gate 로 검사되지 않습니다.\n' \
      "$hook" "$ncand" >&2
  fi
  [[ -n "$roots" ]] && printf '%s\n' "$roots"
  return 0
}
