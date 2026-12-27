#!/usr/bin/env bash
# _team_publish_common.sh — overlay 마감 때 submodule 의 팀 저장소 PR 반영에 쓰는 공용 함수.
#   rd pr open · rd pr check · archive 게이트 · rd task list 가 이 이름 그대로 부릅니다.
#   Spec: rd-workflow-workspace/specs/changes/2026-11-16-1330-publish-via-pull-request-change-spec.md (D1·D2·D4·D8·D9·D14)
#
# 이 파일은 source 되기만 합니다. 부르는 쪽이 먼저 아래 순서로 source 해야 합니다.
#   1. lifecycle/_lifecycle_common.sh   (→ _state_common.sh 를 함께 source)
#   2. _state_common.sh                 (RD_TEAM_PR_RECORD · rd_team_pr_preserved)
#   3. _submodule_common.sh             (_rd_run_limited)
#   4. lifecycle/_tasks_index.sh        (tasks_index_get)
#   5. lifecycle/_team_publish_common.sh
#
# 종료 코드: 성공 0, 실패 1, 사용법·판정 불가 2, light-check 상향 3, 사용자 승인 필요 10 (호출부가 씀)
# 환경 변수: RD_PR_CHECK_TIMEOUT (gh 조회 상한 초, 기본 15)
#
# bash 3.2 호환: 연관 배열·${var,,} 를 쓰지 않는다.

_TP_NOTICED="${_TP_NOTICED:-}"
_TP_RECORD_FIELDS="path repo branch base url head-oid state merged-oid commits"

_tp_cfg_file() { printf '%s/rd-workflow/config/workflow.json\n' "${1%/}"; }

# tp_config_present <root> — workflow.json 에 team_publish 키가 있으면 rc 0, 없거나 읽을 수 없으면 rc 1.
tp_config_present() {
  local f; f="$(_tp_cfg_file "${1:?root}")"
  [[ -f "$f" ]] || return 1
  python3 -I - "$f" <<'PY' 2>/dev/null
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    sys.exit(1)
sys.exit(0 if isinstance(d, dict) and "team_publish" in d else 1)
PY
}

# tp_config <root> <submodule-path|""> <key> — key ∈ mode|base|branch_prefix|light.
# 우선순위: submodules.<경로> → 전역 → 기본값(mode=pr, base="", branch_prefix="", light=pr).
# 잘못된 값(mode ∉ pr|push|manual, light ∉ pr|merge)·파싱 실패·알 수 없는 key 는 rc 2 (조용히 manual 로 흡수하지 않음).
tp_config() {
  local root="${1:?root}" sub="${2-}" key="${3:?key}" f out rc
  f="$(_tp_cfg_file "$root")"
  case "$key" in mode|base|branch_prefix|light) ;; *) printf 'tp_config: 알 수 없는 key: %s\n' "$key" >&2; return 2 ;; esac
  out="$(python3 -I - "$f" "$sub" "$key" <<'PY'
import json, os, sys
f, sub, key = sys.argv[1], sys.argv[2], sys.argv[3]
defaults = {"mode": "pr", "base": "", "branch_prefix": "", "light": "pr"}
allowed = {"mode": ("pr", "push", "manual"), "light": ("pr", "merge")}
def bad(msg):
    sys.stderr.write("team_publish 설정 오류: %s\n" % msg); sys.exit(2)
if not os.path.exists(f):
    print(defaults[key]); sys.exit(0)
try:
    d = json.load(open(f, encoding="utf-8"))
except Exception:
    bad("workflow.json 을 읽을 수 없습니다")
if not isinstance(d, dict):
    bad("workflow.json 최상위가 객체가 아닙니다")
tp = d.get("team_publish", {})
if not isinstance(tp, dict):
    bad("team_publish 가 객체가 아닙니다")
def check(k, v, where):
    if k in allowed:
        if v not in allowed[k]:
            bad("%s.%s 값 %r 은 허용 값 %s 이 아닙니다" % (where, k, v, "|".join(allowed[k])))
    elif not isinstance(v, str):
        bad("%s.%s 는 문자열이어야 합니다" % (where, k))
for k in defaults:
    if k in tp:
        check(k, tp[k], "team_publish")
subs = tp.get("submodules", {})
if not isinstance(subs, dict):
    bad("team_publish.submodules 가 객체가 아닙니다")
sv = subs.get(sub) if sub else None
if sub and sv is not None:
    if not isinstance(sv, dict):
        bad("team_publish.submodules.%s 가 객체가 아닙니다" % sub)
    for k in defaults:
        if k in sv:
            check(k, sv[k], "team_publish.submodules.%s" % sub)
if isinstance(sv, dict) and key in sv:
    print(sv[key])
elif key in tp:
    print(tp[key])
else:
    print(defaults[key])
PY
)"; rc=$?
  [[ "$rc" == 0 ]] || return 2
  printf '%s\n' "$out"
}

# tp_notice_default <root> — team_publish 키가 없으면 D8 안내를 stderr 로 프로세스당 한 번 냅니다.
# (명령 치환 안에서 부르면 부모 셸의 표시가 남지 않으므로, 부르는 쪽은 치환 밖에서 부릅니다.)
tp_notice_default() {
  [[ -n "$_TP_NOTICED" ]] && return 0
  # 설정 파일을 읽을 수 없거나 값이 잘못되면(tp_config rc 2) 안내하지 않습니다 — 호출부가 tp_config 의 오류로 멈춥니다.
  tp_config "${1:?root}" "" mode >/dev/null 2>&1 || return 0
  tp_config_present "$1" && return 0
  _TP_NOTICED=1
  printf '%s\n' '이번부터 마감 때 팀 저장소에 PR 을 올립니다(기본 반영 방식 pr). 이전 방식은 rd-workflow/config/workflow.json 의 team_publish.mode 를 manual 로 설정하십시오.' >&2
}

# _tp_gitlink_changes <root> <a> <b> [<mode>] — a 와 b 사이에 gitlink 가 바뀐 경로를 `path<TAB>old-oid<TAB>new-oid` 로.
# .gitmodules 의 ignore 설정과 무관하게 셉니다(--ignore-submodules=none). -z 출력은 NUL 경계 그대로 읽습니다 —
# 개행으로 바꾸면 경로 안의 개행이 메타데이터와 경로의 짝을 어긋나게 합니다. 비교 실패는 rc 2.
# <mode>:
#   (없음) 모든 gitlink 변경을 냅니다.
#   paths  출력 없이 바뀐 gitlink 경로를 배열 _TP_GL_SET 에 더합니다(경로 그대로 — 표현 검사 없음).
#   only   _TP_GL_SET 에 있는 경로의 변경만 냅니다.
# 내는 경로에 탭·개행이 있으면 출력 형식으로 나타낼 수 없어 원인 한 줄(stderr)과 rc 2(출력 없음)입니다. 내지 않는 경로는 검사하지 않습니다.
_tp_gitlink_changes() {
  local root="$1" a="$2" b="$3" mode="${4-}" tmpf meta path o n m1 m2 rest rc=0 i hit out=""
  tmpf="$(mktemp "${TMPDIR:-/tmp}/rd-tpdt.XXXXXX")" || return 2
  # 임시 파일은 열자마자 지우고 fd 로만 씁니다 — 도중에 신호로 끝나도 남지 않습니다(_tp_run_bounded 의 설명).
  {
    rm -f "$tmpf"
    git -C "$root" diff-tree -r -z --no-renames --ignore-submodules=none "$a" "$b" >&6 2>/dev/null || return 2
    while IFS= read -r -d '' meta && IFS= read -r -d '' path; do
      [[ "$meta" == :* ]] || continue
      # :oldmode newmode oldoid newoid status
      m1="${meta%% *}"; rest="${meta#* }"; m2="${rest%% *}"; rest="${rest#* }"
      o="${rest%% *}"; rest="${rest#* }"; n="${rest%% *}"
      [[ "$m1" == ":160000" || "$m2" == "160000" ]] || continue
      if [[ "$mode" == paths ]]; then
        _TP_GL_SET[${#_TP_GL_SET[@]}]="$path"; continue
      fi
      if [[ "$mode" == only ]]; then
        hit=0
        for ((i = 0; i < ${#_TP_GL_SET[@]}; i++)); do
          [[ "${_TP_GL_SET[$i]}" == "$path" ]] && { hit=1; break; }
        done
        [[ "$hit" == 1 ]] || continue
      fi
      case "$path" in
        *$'\n'*|*$'\t'*)
          printf 'tp_targets: gitlink 경로에 탭·개행이 있어 반영 대상을 판정할 수 없습니다: %q\n' "$path" >&2
          rc=2; break ;;
      esac
      # 한쪽만 gitlink 인 형식 변경(submodule ↔ 일반 파일·심볼릭 링크)은 gitlink 가 아닌 쪽을 「없음」(0)으로 봅니다.
      # 그 쪽 OID 는 blob 이라 반영할 포인터가 아닙니다.
      [[ "$m1" == ":160000" ]] || o="${o//?/0}"
      [[ "$m2" == "160000" ]] || n="${n//?/0}"
      out="${out}${path}"$'\t'"${o}"$'\t'"${n}"$'\n'
    done <&7
    :
  } 6>"$tmpf" 7<"$tmpf" || { rm -f "$tmpf"; return 2; }
  # 판정 불가면 앞서 모은 줄도 내지 않습니다(일부만 보이면 빈 대상과 같은 오판을 부릅니다).
  [[ "$rc" != 0 ]] || printf '%s' "$out"
  return "$rc"
}

# tp_targets <root> <base-commit> <tip> [<reviewed-head>] — gitlink 가 바뀐 최상위 submodule 을 `path<TAB>old-oid<TAB>new-oid` 로.
# 추가·삭제·변경 모두 셉니다(없는 쪽과 gitlink 가 아닌 쪽은 0 으로 채운 OID). 판정 불가(커밋을 못 읽음)는 rc 2.
# <reviewed-head>(tp_reviewed_head 의 값)가 있으면 대상 「경로」는 리뷰한 범위(base..reviewed-head)에서 gitlink 가 바뀐
# 경로로 한정하고, 「포인터 값」은 base..tip 에서 읽습니다(old 는 기준점, new 는 tip 의 값 — rd pr check --apply 가 옮긴
# 포인터를 archive 가 확인할 수 있게). 리뷰 뒤 병합으로 들어온 다른 submodule 변경은 대상이 아닙니다.
# 범위는 경로 그대로(NUL 경계) 먼저 한정하고 탭·개행 검사는 실제 대상 경로에만 합니다 — 범위 밖 경로가 정상 대상을 막지 않습니다.
# tip 의 값이 기준점과 같아진 경로는 내지 않습니다(반영할 변경 없음).
tp_targets() {
  local root="${1:?root}" base="${2:?base}" tip="${3:?tip}" rh="${4-}"
  local -a _TP_GL_SET=()
  git -C "$root" rev-parse --verify -q "${base}^{commit}" >/dev/null 2>&1 || return 2
  git -C "$root" rev-parse --verify -q "${tip}^{commit}" >/dev/null 2>&1 || return 2
  if [[ -z "$rh" ]]; then
    _tp_gitlink_changes "$root" "$base" "$tip" || return 2
    return 0
  fi
  git -C "$root" rev-parse --verify -q "${rh}^{commit}" >/dev/null 2>&1 || return 2
  _tp_gitlink_changes "$root" "$base" "$rh" paths || return 2
  [[ "${#_TP_GL_SET[@]}" -gt 0 ]] || return 0
  _tp_gitlink_changes "$root" "$base" "$tip" only || return 2
  return 0
}

# 판정 기준(rd pr open·check·archive 게이트·rd task list 공통): 대상은 tp_target_base 가 정한 기준점부터 tip 까지이고
# (seal 마커로 정했으면 경로는 리뷰한 끝 커밋까지 바뀐 것만 — tp_reviewed_head),
# 설정은 tip 의 rd-workflow/config/workflow.json 입니다. 기준점은 리뷰한 범위입니다 — tip 의 seal 마커 기준점(review-base,
# 없으면 tip 의 SESSION.md review-base-oid), 마커가 없거나 기준점이 없는 옛 마커면 fr 은 merge-base(기본 브랜치, tip),
# 그다음 tip 의 task-state base-commit 순입니다. 모두 tip 커밋에서 읽고 작업 worktree 의 파일은 보지 않습니다.

# _tp_tip_file <root> <tip> <path> — tip 커밋의 파일 본문(없으면 빈 값, rc 1).
_tp_tip_file() { git -C "$1" show "${2}:${3}" 2>/dev/null; }

# _tp_kv <key> — stdin 의 `key=value` 줄에서 첫 값.
_tp_kv() { awk -F= -v k="$1" '$1==k{sub(/^[^=]+=/,""); print; exit}'; }

# _tp_valid_base <root> <oid> <tip> — oid 가 커밋이고 tip 의 조상이면 rc 0 과 전체 OID. 커밋 아님 rc 1, 조상 아님 rc 3.
_tp_valid_base() {
  local full
  full="$(git -C "$1" rev-parse --verify -q "${2}^{commit}" 2>/dev/null)" || return 1
  git -C "$1" merge-base --is-ancestor "$full" "$3" 2>/dev/null || return 3
  printf '%s\n' "$full"
}

# _tp_tip_default_branch <root> <tip> — 기본 브랜치를 작업 트리 설정 없이 정합니다(spec D2-1 2순위).
# tip 의 workflow.json default_branch → 비면 설정 파일 없이 get_default_branch 의 나머지 체인(origin/HEAD → main/master 유일).
_tp_tip_default_branch() {
  local root="$1" tip="$2" b rc=0
  b="$(_tp_tip_file "$root" "$tip" rd-workflow/config/workflow.json \
    | sed -n 's/.*"default_branch"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1 || true)"
  if [[ -n "$b" ]]; then printf '%s\n' "$b"; return 0; fi
  # /dev/null 아래에는 파일이 있을 수 없어 설정 파일·작업 상태가 없는 폴더로 읽힙니다.
  b="$(cd "$root" && project_root=/dev/null get_default_branch 2>/dev/null)" || rc=1
  [[ "$rc" == 0 && -n "$b" ]] || return 1
  printf '%s\n' "$b"
}

# tp_target_base <root> <tip> <fr-branch 값> — 반영 대상 기준점(spec D2-1). stdout 기준 커밋 OID, rc 0.
# 정하지 못하면 rc 2 와 stderr 의 원인·다음 행동. 순위:
#   1. (두 모드) tip 의 task-state review-session S 와 seal 마커 S.seal 이 있으면 마커 review-base → tip 의 SESSION.md
#      review-base-oid. 기록된 값이 커밋이 아니거나 tip 의 조상이 아니면 rc 2(아래 순위로 내려가지 않음).
#      이 순위로 정하면 마커의 리뷰한 끝 커밋(review-head=, 없는 옛 마커는 head=)도 같은 조건을 거칩니다(어기면 rc 2).
#      대상 경로는 기준점..리뷰한 끝으로 한정합니다(tp_reviewed_head → tp_targets 넷째 인자). 끝 정보가 없는 마커는 한정하지 않습니다.
#      둘 다 없으면(옛 마커) 경고 한 줄을 내고 2·3순위로 갑니다.
#   2. (fr) merge-base <기본 브랜치> <tip>
#   3. tip 의 task-state base-commit
# 각 후보는 커밋이고 tip 의 조상이어야 합니다.
_TP_NEW_SESSION_HINT='tip 의 조상 중 리뷰할 범위의 기준 커밋 <ref> 로 새 세션을 여십시오: bash rd-workflow/scripts/prepare_review_pipeline.sh diff --base <ref> — 종결한 뒤 bash rd-workflow/scripts/rd review seal <새 세션 경로> 를 실행하고, task-state(review-session)와 새 마커를 커밋한 뒤 다시 실행하십시오'

# _tp_seal_range <root> <tip> — tip 의 task-state review-session S 의 seal 마커를 읽어 _TP_MS(S)·_TP_MRB(리뷰 기준점: 마커
# review-base → tip 의 SESSION.md review-base-oid)·_TP_MHEAD(리뷰한 끝 커밋: 마커 review-head= → 옛 마커는 head=)에 둡니다. 마커가 있으면 rc 0, 없으면 rc 1.
# tp_target_base 와 tp_reviewed_head 가 같은 마커 판정을 쓰도록 한 곳에 둡니다. 명령 치환 밖에서 부릅니다.
_TP_MS=""; _TP_MRB=""; _TP_MHEAD=""
_tp_seal_range() {
  local root="$1" tip="$2" s marker
  _TP_MS=""; _TP_MRB=""; _TP_MHEAD=""
  s="$(_tp_tip_file "$root" "$tip" rd-workflow-workspace/.lifecycle/task-state | _tp_kv review-session || true)"
  case "$s" in ""|null|*/*|*..*) return 1 ;; esac
  git -C "$root" cat-file -e "${tip}:rd-workflow-workspace/.lifecycle/review-seals/${s}.seal" 2>/dev/null || return 1
  marker="$(_tp_tip_file "$root" "$tip" "rd-workflow-workspace/.lifecycle/review-seals/${s}.seal" || true)"
  _TP_MS="$s"
  _TP_MRB="$(printf '%s\n' "$marker" | _tp_kv review-base)"
  # 리뷰한 끝은 마커 review-head=(seal 이 검증한 세션의 review-head-oid)를 먼저 씁니다. head= 는 seal 시점 HEAD 라
  # 리뷰 대상을 고정한 뒤 seal 전에 병합한 커밋까지 담습니다. review-head= 가 없는 옛 마커만 head= 를 씁니다.
  _TP_MHEAD="$(printf '%s\n' "$marker" | _tp_kv review-head)"
  [[ -n "$_TP_MHEAD" ]] || _TP_MHEAD="$(printf '%s\n' "$marker" | _tp_kv head)"
  if [[ -z "$_TP_MRB" ]]; then
    _TP_MRB="$(_tp_tip_file "$root" "$tip" "rd-workflow-workspace/handoffs/review_pipeline/${s}/SESSION.md" \
      | awk 'index($0, "- review-base-oid:") == 1 { sub(/^[^:]*:[ \t]*/, ""); sub(/[ \t]+$/, ""); print; exit }' || true)"
  fi
  return 0
}

# tp_reviewed_head <root> <tip> — 반영 대상 경로를 한정할 리뷰한 끝 커밋(tp_targets 의 넷째 인자). tp_target_base 가 1순위
# (seal 마커의 리뷰 기준점)로 기준점을 정했으면 그 마커의 리뷰한 끝(review-head=, 없으면 head=) 전체 OID 를, 아니면(마커 없음·옛 마커·끝 정보 없는 마커)
# 빈 값을 냅니다(rc 0, 경로를 한정하지 않음 — 종전 대상). head 가 커밋이 아니거나 tip 의 조상이 아니면 rc 2 —
# tp_target_base 가 같은 경우를 원인과 함께 먼저 거부합니다.
tp_reviewed_head() {
  local root="${1:?root}" tip="${2:?tip}"
  _tp_seal_range "$root" "$tip" || return 0
  [[ -n "$_TP_MRB" && -n "$_TP_MHEAD" ]] || return 0
  _tp_valid_base "$root" "$_TP_MHEAD" "$tip" || return 2
}

tp_target_base() {
  local root="${1:?root}" tip="${2:?tip}" frb="${3-}" s rb label v full rc db hrc
  if [[ "$frb" == "null" || -z "$frb" ]]; then label=base-commit; else label=merge-base; fi
  if _tp_seal_range "$root" "$tip"; then
    s="$_TP_MS"; rb="$_TP_MRB"
    if [[ -n "$rb" ]]; then
      rc=0; full="$(_tp_valid_base "$root" "$rb" "$tip")" || rc=$?
      if [[ "$rc" == 0 ]]; then
        # 리뷰한 끝(마커 review-head=, 옛 마커는 head=)도 같은 조건을 거칩니다 — 대상 경로를 그 범위로 한정하기 때문입니다(tp_reviewed_head).
        hrc=0
        # review-head=·head= 가 모두 없는 마커(rd review seal 이 만들지 않는 형식 — 리뷰 검사 우회로만 남음)는 경로를 한정하지 않습니다.
        [[ -z "$_TP_MHEAD" ]] || _tp_valid_base "$root" "$_TP_MHEAD" "$tip" >/dev/null || hrc=$?
        if [[ "$hrc" == 0 ]]; then printf '%s\n' "$full"; return 0; fi
        if [[ "$hrc" == 1 ]]; then v="커밋이 아닙니다"; else v="tip 의 조상이 아닙니다(이력이 다시 쓰였을 수 있습니다)"; fi
        printf 'tp_target_base: seal 마커 %s 의 리뷰한 끝 커밋 %s 를 쓸 수 없습니다 — %s\n' "$s" "${_TP_MHEAD:0:7}" "$v" >&2
        printf '%s\n' "$_TP_NEW_SESSION_HINT" >&2
        return 2
      fi
      if [[ "$rc" == 1 ]]; then v="커밋이 아닙니다"; else v="tip 의 조상이 아닙니다(이력이 다시 쓰였을 수 있습니다)"; fi
      printf 'tp_target_base: seal 마커 %s 의 리뷰 기준점 %s 를 쓸 수 없습니다 — %s\n' "$s" "${rb:0:7}" "$v" >&2
      printf '%s\n' "$_TP_NEW_SESSION_HINT" >&2
      return 2
    fi
    printf 'tp_target_base: seal 마커 %s 에 리뷰 기준점이 없어 종전 기준(%s)으로 판정합니다\n' "$s" "$label" >&2
  fi
  if [[ "$label" == merge-base ]] && db="$(_tp_tip_default_branch "$root" "$tip")"; then
    if v="$(git -C "$root" merge-base "$db" "$tip" 2>/dev/null)" && full="$(_tp_valid_base "$root" "$v" "$tip")"; then
      printf '%s\n' "$full"; return 0
    fi
  fi
  v="$(tp_tip_base_commit "$root" "$tip" || true)"
  if [[ -n "$v" && "$v" != null ]] && full="$(_tp_valid_base "$root" "$v" "$tip")"; then
    printf '%s\n' "$full"; return 0
  fi
  printf 'tp_target_base: 반영 대상 기준점을 정할 수 없습니다 — tip 에 리뷰 기준점이 있는 seal 마커가 없고, %s 를 쓸 수 없습니다\n' \
    "$([[ "$label" == merge-base ]] && echo 'merge-base 와 task-state 의 base-commit' || echo 'task-state 의 base-commit')" >&2
  return 2
}

# tp_base_fail_line <stderr 파일> — tp_target_base 실패의 stderr 를 조회 표의 한 줄 「원인 / 복구: 명령」 으로 만듭니다.
# rd pr check·rd task list 가 씁니다. 같은 경우 rd pr check --apply 는 rc 2 로 멈추므로 조회는 --apply 대신 이 줄을 보입니다.
tp_base_fail_line() {
  local c h=""
  c="$(grep -m1 -e '^tp_target_base: .*쓸 수 없습니다' -e '^tp_target_base: .*정할 수 없습니다' "$1" 2>/dev/null)"
  c="${c#tp_target_base: }"
  [[ -n "$c" ]] || c="반영 대상 기준점을 정할 수 없습니다"
  if grep -qxF -e "$_TP_NEW_SESSION_HINT" "$1" 2>/dev/null; then
    h="$_TP_NEW_SESSION_HINT"
  elif [[ "$c" == "반영 대상 기준점을 정할 수 없습니다"* ]]; then
    h="bash rd-workflow/scripts/rd task set-base <ref> 로 리뷰한 diff 의 기준 커밋을 정하고 task-state 를 커밋한 뒤 다시 실행하십시오"
  fi
  printf '%s%s\n' "$c" "${h:+ / 복구: $h}"
}

# tp_tip_base_commit <root> <tip> — tip 커밋의 task-state 에서 base-commit (없으면 빈 값). tp_target_base 의 3순위.
tp_tip_base_commit() {
  git -C "$1" show "${2}:rd-workflow-workspace/.lifecycle/task-state" 2>/dev/null \
    | awk -F= '$1=="base-commit"{sub(/^[^=]+=/,""); print; exit}'
}

# tp_tip_config_root <root> <tip> <dest> — tip 의 workflow.json 을 <dest>/rd-workflow/config/ 에 풉니다(tip 에 없으면
# 파일을 두지 않아 tp_config 가 기본값을 냅니다). 그 뒤 tp_config <dest> ... 로 읽습니다. 읽기 실패 rc 1.
tp_tip_config_root() {
  local root="$1" tip="$2" dest="$3"
  rm -f "$dest/rd-workflow/config/workflow.json"
  git -C "$root" cat-file -e "${tip}:rd-workflow/config/workflow.json" 2>/dev/null || return 0
  mkdir -p "$dest/rd-workflow/config" || return 1
  git -C "$root" show "${tip}:rd-workflow/config/workflow.json" >"$dest/rd-workflow/config/workflow.json" 2>/dev/null
}

_tp_record_file() { printf '%s/%s\n' "${1%/}" "$RD_TEAM_PR_RECORD"; }

# tp_record_get <root> <path> <field> — 기록 한 칸을 stdout 으로. 줄 없음·파일 없음 rc 1, 알 수 없는 field rc 2.
tp_record_get() {
  local root="${1:?root}" p="${2:?path}" field="${3:?field}" f idx=0 i n out
  f="$(_tp_record_file "$root")"
  n=0
  for i in $_TP_RECORD_FIELDS; do n=$((n + 1)); [[ "$i" == "$field" ]] && idx=$n; done
  [[ "$idx" -gt 0 ]] || return 2
  [[ -f "$f" ]] || return 1
  # LC_ALL=C: macOS awk 는 en_US.UTF-8 에서 한글만 다른 경로를 == 로 같다고 한다(아래 upsert 도 같다).
  out="$(LC_ALL=C awk -F'\t' -v p="$p" -v n="$idx" 'NR == 1 && $1 == "path" && $2 == "repo" { next } $1 == p { print $n; found = 1; exit } END { exit found ? 0 : 1 }' "$f")" || return 1
  printf '%s\n' "$out"
}

# tp_record_upsert <root> <path> <repo> <branch> <base> <url> <head-oid> <state> <merged-oid> <commits>
# 한 path 에 한 줄. 있으면 그 자리의 줄을 바꾸고 없으면 덧붙입니다. 헤더 줄 하나를 둡니다. 탭·개행이 든 값은 rc 2.
tp_record_upsert() {
  local root="${1:?root}" p="${2:?path}" f tmp v i
  [[ "$#" -eq 10 ]] || { printf 'tp_record_upsert: 인자는 10개입니다\n' >&2; return 2; }
  for v in "$@"; do
    case "$v" in *$'\t'*|*$'\n'*) printf 'tp_record_upsert: 값에 탭·개행을 쓸 수 없습니다\n' >&2; return 2 ;; esac
  done
  case "$8" in open|merged|pushed|closed) ;; *) printf 'tp_record_upsert: state 는 open|merged|pushed|closed 입니다\n' >&2; return 2 ;; esac
  f="$(_tp_record_file "$root")"
  mkdir -p "$(dirname "$f")" || return 1
  tmp="$(mktemp "${f}.XXXXXX")" || return 1
  local newline
  newline="$(printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s' "${@:2}")"
  {
    printf 'path\trepo\tbranch\tbase\turl\thead-oid\tstate\tmerged-oid\tcommits\n'
    if [[ -f "$f" ]]; then
      LC_ALL=C awk -F'\t' -v p="$p" -v nl="$newline" '
        NR == 1 && $1 == "path" && $2 == "repo" { next }
        $0 == "" { next }
        $1 == p { if (!done) { print nl; done = 1 } ; next }
        { print }
        END { if (!done) print nl }' "$f"
    else
      printf '%s\n' "$newline"
    fi
  } >"$tmp" || { rm -f "$tmp"; return 1; }
  mv -f "$tmp" "$f" || { rm -f "$tmp"; return 1; }
}

# tp_gh <timeout-sec> <args...> — gh 를 시간 상한 안에서 부릅니다. stdout·stderr·rc 를 그대로 돌려줍니다.
# gh 없음 rc 127, 시간 초과 rc 124. 오류를 받는 임시 파일은 열자마자 지우고 fd 로만 씁니다 — 조회 도중 신호로 끝나도 남지 않습니다.
# 명령 치환 안이면 Ctrl-C 에 130 으로 끝냅니다. bash 3.2 의 하위 셸은 wait 도중의 INT 에 129 로 끝나, 부른 쪽(rd_int_rc)이 gh 의 실패와 가리지 못합니다.
tp_gh() {
  local lim="${1:?timeout}" errf rc=0
  shift
  [[ "$BASH_SUBSHELL" -eq 0 ]] || trap 'exit 130' INT
  command -v gh >/dev/null 2>&1 || { printf 'gh 를 찾을 수 없습니다\n' >&2; return 127; }
  errf="$(mktemp "${TMPDIR:-/tmp}/rd-tpgh.XXXXXX")" || return 1
  {
    rm -f "$errf"
    _rd_run_limited "$lim" "&4" gh "$@" || rc=$?
    cat <&5 >&2
    :
  } 4>"$errf" 5<"$errf" || { rm -f "$errf"; return 1; }
  return "$rc"
}

# tp_pr_state <url> — stdout `<판정><TAB><merge-oid><TAB><head-oid><TAB><commits><TAB><요약>`.
# 판정 ∈ MERGED|CHANGES_REQUESTED|CLOSED|OPEN|ERROR. 요약은 CHANGES_REQUESTED 면 최근 검토 의견 3건(`작성자: 첫 줄`, ` / ` 로 이음),
# ERROR 면 오류 첫 줄. 항상 rc 0(판정은 첫 칸에 있음).
tp_pr_state() {
  local url="${1:?url}" lim="${RD_PR_CHECK_TIMEOUT:-15}" out errf rc=0 msg=""
  errf="$(mktemp "${TMPDIR:-/tmp}/rd-tpst.XXXXXX")" || { printf 'ERROR\t\t\t\t임시 파일을 만들 수 없습니다\n'; return 0; }
  {
    rm -f "$errf"
    out="$(tp_gh "$lim" pr view "$url" --json state,mergeCommit,reviewDecision,headRefOid,commits,latestReviews 2>&7)" || rd_int_rc $? || rc=$?
    [[ "$rc" == 0 ]] || msg="$(head -1 <&8 | tr '\t\r' '  ')"
    :
  } 7>"$errf" 8<"$errf" || { rm -f "$errf"; printf 'ERROR\t\t\t\t임시 파일을 열 수 없습니다\n'; return 0; }
  if [[ "$rc" != 0 ]]; then
    case "$rc" in
      124) msg="gh 조회가 ${lim}초 안에 끝나지 않았습니다 (시간 초과)" ;;
      127) msg="gh 를 찾을 수 없습니다" ;;
      *)   [[ -n "$msg" ]] || msg="gh 가 종료 코드 ${rc} 로 실패했습니다" ;;
    esac
    printf 'ERROR\t\t\t\t%s\n' "$msg"
    return 0
  fi
  printf '%s' "$out" | python3 -I -c '
import json, sys
def err(m):
    print("ERROR\t\t\t\t" + m); sys.exit(0)
try:
    d = json.load(sys.stdin)
    assert isinstance(d, dict)
except Exception:
    err("gh 응답을 해석할 수 없습니다")
def clean(s):
    return str(s).replace("\t", " ").replace("\r", " ").replace("\n", " ")
st = d.get("state") or ""
mc = d.get("mergeCommit") or {}
mo = mc.get("oid", "") if isinstance(mc, dict) else ""
head = d.get("headRefOid") or ""
cm = d.get("commits")
n = len(cm) if isinstance(cm, list) else 0
rd = d.get("reviewDecision") or ""
summary = ""
if st == "MERGED":
    verdict = "MERGED"
elif st == "CLOSED":
    verdict = "CLOSED"
elif rd == "CHANGES_REQUESTED":
    verdict = "CHANGES_REQUESTED"
    revs = d.get("latestReviews") or []
    revs = [r for r in revs if isinstance(r, dict)]
    revs.sort(key=lambda r: r.get("submittedAt") or "", reverse=True)
    parts = []
    for r in revs[:3]:
        a = (r.get("author") or {}).get("login", "?") if isinstance(r.get("author"), dict) else "?"
        body = (r.get("body") or "").strip()
        first = body.splitlines()[0].strip() if body else ""
        parts.append("%s: %s" % (clean(a), clean(first) if first else "(본문 없음)"))
    summary = " / ".join(parts)
elif st == "OPEN":
    verdict = "OPEN"
else:
    err("알 수 없는 PR state: " + clean(st))
print("\t".join([verdict, clean(mo), clean(head), str(n), summary]))
'
  return 0
}

# tp_preserved <repo-dir> <merged-oid> <recorded-head> <gh-head> <commits>
# (가) gh 의 headRefOid 가 기록의 head-oid 와 같아야 합니다. 다르면 rc 1, stdout `head-mismatch`.
# 그 밖은 rd_team_pr_preserved 의 결과(rc 0 보존 / 1 미보존 / 2 판정 불가, stdout 원인)를 그대로 돌려줍니다.
tp_preserved() {
  local repo="${1-}" m="${2-}" rec="${3-}" gh="${4-}" k="${5-}"
  if [[ "$gh" != "$rec" ]]; then
    echo "head-mismatch"; return 1
  fi
  rd_team_pr_preserved "$repo" "$m" "$rec" "$k"
}

# tp_approval_required <root> <slug> — rc 0 이면 사용자 승인이 필요합니다.
# publish_queue.sh 의 pq_cmd_request 와 같은 규칙: publish_approval=user, 또는 색인의 caller-id 가 비었거나 launch != ok.
# 단 publish_approval=auto 면 호출 세션 유무와 관계없이 승인이 필요 없습니다(publish-auto-defect-record spec D4).
# 판정은 _lifecycle_common.sh 의 rd_publish_approval_mode 한 곳이 합니다(복사본 없음). rd pr open 뒤에는 자격을
# 다시 보는 단계가 없으므로 --fetch 로 origin 을 받은 뒤 ls-remote 로 확인한 원격 끝을 기준으로 씁니다.
tp_approval_required() {
  local root="${1:?root}" slug="${2:?slug}" mode cid launch
  mode="$(project_root="$root" rd_publish_approval_mode "$root" --approval --fetch)" || rd_int_rc $?
  if [[ "$mode" == auto ]]; then
    # 로컬 전용 저장소에서 기본 브랜치에 직접 한 작업(no-fr)은 승인 기준(로컬 기본 브랜치 끝)이 곧 작업 커밋이라
    # 작업과 독립된 사전 승인을 확인할 수 없다. 팀 PR 은 원격으로 나가므로 사용자 승인으로 돌린다(spec D1 의 예외는
    # 원격 동작이 없는 archive 에만 해당).
    local def cur
    if [[ "$( cd "$root" && project_root="$root" detect_remote_mode )" != remote ]]; then
      def="$( cd "$root" && project_root="$root" get_default_branch 2>/dev/null )" || def=""
      cur="$(git -C "$root" symbolic-ref -q --short HEAD 2>/dev/null)" || cur=""
      if [[ -z "$def" || "$cur" == "$def" ]]; then
        printf '경고: 로컬 전용 저장소의 기본 브랜치 작업이라 publish_approval=auto 를 작업과 독립적으로 확인할 수 없습니다 — 팀 PR 은 사용자 승인으로 진행합니다\n' >&2
        return 0
      fi
    fi
    return 1
  fi
  cid="$(project_root="$root" tasks_index_get "$slug" caller-id 2>/dev/null || true)"
  launch="$(project_root="$root" tasks_index_get "$slug" launch 2>/dev/null || true)"
  if [[ "$mode" == user || -z "$cid" || "$launch" != ok ]]; then
    return 0
  fi
  return 1
}

# tp_light_check <root> <base-ref> — D9. 최상위 submodule 마다 "바뀜" 을 판정합니다.
# 바뀜은 (1) <base-ref> 의 gitlink 와 index·워킹트리(submodule HEAD)의 gitlink 가 다름,
#        (2) submodule HEAD 가 상위 index 의 gitlink 와 다름(안쪽 커밋),
#        (3) 안쪽 `status --porcelain` 이 비어 있지 않음(staged·unstaged·untracked).
# 바뀐 submodule 중 반영 방식이 pr·push 인 것이 있으면 team_publish.light 에 따라 상향(rc 3) 또는 light 유지(rc 0).
# stdout 한 줄. 설정 오류는 rc 2.
tp_light_check() {
  local root="${1:?root}" base="${2:?base-ref}" line mode path idx_oid base_oid head_oid changed hit="" hitmode="" light
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    # ls-files -s: "<mode> <oid> <stage>\t<path>"
    path="${line#*$'\t'}"; idx_oid="$(printf '%s' "${line%%$'\t'*}" | awk '{print $2}')"
    changed=""
    base_oid="$(git -C "$root" ls-tree "$base" -- "$path" 2>/dev/null | awk '$1 == "160000" {print $3}')"
    if [[ -e "$root/$path/.git" ]]; then
      head_oid="$(git -C "$root/$path" rev-parse HEAD 2>/dev/null || true)"
      [[ -n "$head_oid" && "$head_oid" != "$idx_oid" ]] && changed=1
      [[ -n "$head_oid" && "$head_oid" != "$base_oid" ]] && changed=1
      [[ -n "$(git -C "$root/$path" status --porcelain 2>/dev/null)" ]] && changed=1
    fi
    [[ "$idx_oid" != "$base_oid" ]] && changed=1
    [[ -n "$changed" ]] || continue
    mode="$(tp_config "$root" "$path" mode)" || return 2
    if [[ "$mode" == pr || "$mode" == push ]]; then
      [[ -n "$hit" ]] || { hit="$path"; hitmode="$mode"; }
    fi
  done <<EOF_LC
$(git -C "$root" ls-files -s 2>/dev/null | awk '$1 == "160000"')
EOF_LC
  if [[ -z "$hit" ]]; then
    printf '반영 대상 없음\n'; return 0
  fi
  light="$(tp_config "$root" "" light)" || return 2
  if [[ "$light" == merge ]]; then
    printf 'light 유지 — team_publish.light=merge\n'; return 0
  fi
  printf 'standard 로 상향 — %s (반영 방식 %s, team_publish.light=pr)\n' "$hit" "$hitmode"
  return 3
}

# tp_manual_lag <submodule 디렉터리> <gitlink OID> [<대상 브랜치>] — gitlink 를 팀 원격(origin)의 대상 브랜치 끝과 견줍니다.
#   반영 방식 manual 인 submodule 은 팀 반영을 사용자가 하므로 gitlink 가 작업 커밋에 남습니다. promote 알림과 archive 안내가 씁니다.
#   대상 브랜치가 비면 `git ls-remote --symref origin HEAD` 가 가리키는 브랜치입니다(호출부가 team_publish.base 를 넘깁니다).
#   끝 커밋 객체가 로컬에 없을 때만 그 브랜치를 refs/remotes/origin/<브랜치> 로 받습니다.
#   원격 조회는 RD_TP_LAG_TIMEOUT 초(기본 20) 상한이고 _tp_run_bounded 로 부른 쪽 프로세스 그룹 안에서 돕니다. 입력을 묻지 않습니다(rd_git_noprompt_env — 부르는 쪽이 _merge_precheck.sh 를
#   싣지 않았으면 처음 부를 때 싣습니다. _dup_guard.sh 와 같은 방식입니다).
#   결과 한 줄 `<상태><TAB><브랜치><TAB><끝 OID><TAB><뒤 커밋 수>` 를 _TP_LAG_RESULT 에 두고 stdout 으로도 내며 rc 0 입니다.
#   호출부는 명령 치환 없이 부르고(`tp_manual_lag … >/dev/null`) _TP_LAG_RESULT·_TP_LAG_CAUSE 를 읽습니다 — 명령 치환은 하위 셸이라
#   실패 원인(_TP_LAG_CAUSE)이 호출부로 돌아오지 않습니다. 상태는
#     same     gitlink 가 끝과 같음 (뒤 커밋 수 0)
#     behind   gitlink 가 브랜치 이력 안에 있고 끝보다 뒤 커밋 수만큼 뒤짐
#     outside  gitlink 가 브랜치 이력에 없음 (작업 커밋·확인용 브랜치 커밋 등, 뒤 커밋 수 -)
#   판정하지 못하면(초기화 안 됨·origin 없음·조회 실패·시간 초과·객체 없음·얕은 복제라 조상 판정 불가) 출력 없이 rc 1 입니다.
#   원인 한 줄은 _TP_LAG_CAUSE 에 둡니다.
#   fetch 는 대상 브랜치의 원격 추적 ref 하나만 갱신합니다 — --no-tags(태그를 따라 받지 않음), --no-write-fetch-head(FETCH_HEAD 를
#   덮지 않음), --no-recurse-submodules(fetch.recurseSubmodules 설정이 있어도 중첩 submodule 을 받지 않음),
#   --refmap=(remote.origin.fetch 의 다른 매핑을 함께 갱신하지 않음).
# _tp_run_bounded <상한 초> <명령…> — 명령을 상한 안에서 돌리고 stdout 을 냅니다. 시간 초과는 rc 124(stdout 없음).
#   명령 stderr 의 첫 줄은 _TP_RB_ERR 에 둡니다. 명령 치환으로 부르면 하위 셸이라 돌아오지 않습니다.
#   원격 명령은 자기 프로세스 그룹으로 띄웁니다. git 이 띄운 전송 하위 프로세스(ssh·upload-pack·remote helper)는 부모가 먼저
#   끝나 init 으로 옮겨져도 그 그룹에 남으므로, 그룹째 끝내면 ps 로 트리를 찾지 않아도 모두 끝납니다.
#   감시는 부른 쪽 그룹에 두고(job control 을 끄고 띄움) 다음 경우 원격 명령 그룹을 끝냅니다.
#     (1) 상한에 닿음 → TERM, 2초 뒤 KILL. 그사이 git 이 먼저 끝나 호출부가 감시에 TERM 을 보내면 (3)처럼 바로 KILL 합니다.
#     (2) 부른 쪽 그룹이 회수됨(무인 발행의 시간 상한·신호가 archive 그룹에 보내는 TERM) → 감시가 TERM 을 받아 바로 TERM·KILL.
#         유예가 짧아(1초) 감시가 곧 KILL 되어도 그 전에 끝냅니다.
#     (3) 원격 명령이 먼저 끝남 → 호출부가 감시에 TERM, 감시가 남은 하위 프로세스가 있으면 끝냅니다.
#   터미널의 Ctrl-C 는 부른 쪽 그룹에만 닿습니다. 실행 중에만 INT trap 을 걸어 감시와 원격 명령 그룹을 끝내고 130 으로 끝냅니다.
#   정상 반환이면 부른 쪽의 INT trap 을 되돌립니다.
#   명령 출력을 받는 임시 파일은 열자마자 지우고 fd 로만 씁니다. 신호(KILL 포함)로 끝나도 남지 않고, 정리하려고 TERM trap 을
#   걸어 종료 상태를 바꾸지 않아도 됩니다. 만들고 지우는 사이의 짧은 순간에 끊기면 남을 수 있습니다.
#   _rd_run_limited 는 감시도 새 그룹으로 띄워 (2)·Ctrl-C 가 닿지 않으므로 여기서 쓰지 않습니다.
_TP_RB_PID=""; _TP_RB_WD=""; _TP_RB_ERR=""; _TP_RB_TDONE=""   # TDONE: 감시가 끝까지 기다려 이미 끝난 타이머의 pid
# _tp_rb_end_group <KILL 전 대기 초> — 원격 명령 그룹에 TERM, 대기 뒤 KILL. 그룹이 비었으면 아무것도 하지 않습니다.
#   유예 타이머는 감시가 마지막으로 띄운 작업이라, 유예 중 감시가 TERM 을 받으면 trap 이 `$!` 로 그 타이머를 끝냅니다.
#   그래야 부른 쪽 그룹에 sleep 이 남아 발행 큐의 그룹 대기를 붙잡지 않습니다.
#   TERM 만으로 그룹이 비는 일이 흔하므로 KILL 앞에서 다시 봅니다 — 끝난 번호는 다른 프로세스가 새로 받을 수 있습니다.
#   확인과 신호 사이에 끝나 신호가 실패해도 `|| true` 로 넘깁니다. set -e 인 셸이면 여기서 1 로 끝나 130·124 가 사라집니다.
_tp_rb_end_group() {
  local w
  [[ -n "$_TP_RB_PID" ]] || return 0
  kill -0 -- "-$_TP_RB_PID" 2>/dev/null || return 0
  kill -TERM -- "-$_TP_RB_PID" 2>/dev/null || true
  if [[ "$1" != 0 ]]; then sleep "$1" & w=$!; wait "$w" || true; _TP_RB_TDONE="$w"; fi
  ! kill -0 -- "-$_TP_RB_PID" 2>/dev/null || kill -KILL -- "-$_TP_RB_PID" 2>/dev/null || true
  return 0
}
# _tp_rb_end_wd — 감시에 TERM 을 보냅니다. 이미 끝났으면 보내지 않습니다(이 셸의 작업표로 가립니다 — 감시는 이 셸의 자식입니다).
_tp_rb_end_wd() {
  [[ -n "$_TP_RB_WD" ]] || return 0
  case $'\n'"$(jobs -pr)"$'\n' in *$'\n'"$_TP_RB_WD"$'\n'*) kill -TERM "$_TP_RB_WD" 2>/dev/null || true ;; esac
  return 0
}
_tp_rb_on_int() {
  _tp_rb_end_wd
  _tp_rb_end_group 0
  trap - INT
  # 원래대로라면 INT 로 끝났을 셸을 130(128+SIGINT)으로 끝냅니다. 부른 쪽의 EXIT trap(락 해제 등)은 그대로 돕니다.
  #   INT 를 다시 받아 끝내지 않는 이유: bash 3.2 에는 $BASHPID 가 없어 하위 셸에서 지금 셸의 pid 를 확실히 구할 수 없습니다.
  exit 130
}
_tp_run_bounded() {
  local lim="$1" rc=0 wrc=0 d had_m=0 old_int
  shift
  _TP_RB_ERR="임시 파일을 만들 수 없습니다"
  d="$(mktemp -d "${TMPDIR:-/tmp}/rd-tpb.XXXXXX")" || return 1
  [[ "$-" == *m* ]] && had_m=1
  # fd 6·7 은 명령의 stdout·stderr 쓰기, 8·9 는 그 읽기입니다. 블록이 끝나면 bash 가 부른 쪽의 같은 번호 fd 를 되돌립니다.
  {
    rm -rf "${d:?}"
    _TP_RB_ERR=""
    old_int="$(trap -p INT)"
    set -m
    # fork 는 stderr 를 /dev/null 로 둔 채 합니다. 부모·자식의 setpgid 가 겹치면 bash 가 redirection 적용 전에 호출부
    #   stderr 로 「child setpgid … Operation not permitted」 를 찍습니다(부모 쪽 호출은 성공 — _rd_run_limited 의 설명).
    { "$@" </dev/null >&6 2>&7 6>&- 7>&- 8<&- 9<&- & } 2>/dev/null
    _TP_RB_PID=$!
    set +m
    ( s=""; to=0
      # 끝낼 타이머는 `$!`(마지막으로 띄운 sleep — 시한 sleep 또는 유예 타이머)로 고르고 KILL 로 끝냅니다. 띄운 직후 TERM 이
      #   오면 trap 이 pid 를 변수에 담기 전에 돌 수 있고, exec 전의 자식은 물려받은 trap 처리기로 TERM 을 삼킵니다.
      #   아직 아무것도 띄우지 않았으면 `$!` 는 물려받은 원격 명령 pid 라 건드리지 않습니다(그룹은 아래 _tp_rb_end_group 이 끝냅니다).
      #   이미 끝난 타이머(_TP_RB_TDONE)에도 보내지 않습니다.
      # 상한에 닿았는지는 종료 코드(124)로 알립니다. 유예 중에 TERM 을 받아 끝나도 같습니다.
      trap '[[ "$!" == "$_TP_RB_PID" || "$!" == "$_TP_RB_TDONE" ]] || kill -KILL "$!" 2>/dev/null || true; _tp_rb_end_group 0; exit "$to"' TERM
      sleep "$lim" & s=$!
      wait "$s" || true
      _TP_RB_TDONE="$s"
      if kill -0 "$_TP_RB_PID" 2>/dev/null; then
        to=124
        _tp_rb_end_group 2
      fi
      exit "$to" ) >/dev/null 2>&1 &
    _TP_RB_WD=$!
    [[ "$had_m" == 1 ]] && set -m
    trap '_tp_rb_on_int' INT
    wait "$_TP_RB_PID" 2>/dev/null || rc=$?
    # 감시를 끝냅니다 — 감시의 TERM trap 이 남은 하위 프로세스(상한 뒤 TERM 을 무시한 것 포함)를 그룹째 KILL 합니다.
    _tp_rb_end_wd
    wait "$_TP_RB_WD" 2>/dev/null || wrc=$?
    if [[ -n "$old_int" ]]; then eval "$old_int"; else trap - INT; fi
    _TP_RB_PID=""; _TP_RB_WD=""
    [[ "$wrc" == 124 ]] && rc=124
    IFS= read -r _TP_RB_ERR <&9 || true
    [[ "$rc" == 124 ]] || cat <&8
    :
  } 6>"$d/out" 7>"$d/err" 8<"$d/out" 9<"$d/err" || { rm -rf "${d:?}"; return 1; }
  return "$rc"
}

_TP_LAG_CAUSE=""
_TP_LAG_RESULT=""
tp_manual_lag() {
  local dir="${1:?dir}" oid="${2:?oid}" br="${3-}" lim out rc=0 tip="" cnt
  _TP_LAG_CAUSE=""; _TP_LAG_RESULT=""
  declare -F rd_git_noprompt_env >/dev/null 2>&1 \
    || source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_merge_precheck.sh" \
    || { _TP_LAG_CAUSE="_merge_precheck.sh 를 싣지 못했습니다"; return 1; }
  lim="${RD_TP_LAG_TIMEOUT:-20}"
  [[ "$lim" =~ ^[1-9][0-9]*$ ]] || lim=20
  if ! _rd_is_repo_root "$dir"; then _TP_LAG_CAUSE="submodule 이 초기화되지 않았습니다"; return 1; fi
  if ! git -C "$dir" remote get-url origin >/dev/null 2>&1; then _TP_LAG_CAUSE="팀 원격 origin 이 없습니다"; return 1; fi
  if ! git -C "$dir" cat-file -e "${oid}^{commit}" 2>/dev/null; then _TP_LAG_CAUSE="gitlink 커밋 ${oid:0:7} 이 submodule 에 없습니다"; return 1; fi
  rd_git_noprompt_env "$dir"
  # 조회는 명령 치환(하위 셸) 안이라, 실패하면 stdout 대신 오류 첫 줄을 내어 out 으로 받습니다.
  if [[ -z "$br" ]]; then
    out="$(_tp_run_bounded "$lim" "${RD_GIT_NOPROMPT_ENV[@]}" git -C "$dir" ls-remote --symref origin HEAD || { rc=$?; printf '%s' "$_TP_RB_ERR"; exit "$rc"; })" || rd_int_rc $? || rc=$?
    if [[ "$rc" -eq 0 ]]; then
      br="$(printf '%s\n' "$out" | awk -F'\t' '$2 == "HEAD" && $1 ~ /^ref: refs\/heads\// { sub(/^ref: refs\/heads\//, "", $1); print $1; exit }')"
      tip="$(printf '%s\n' "$out" | awk -F'\t' '$2 == "HEAD" && $1 !~ /^ref:/ { print $1; exit }')"
    fi
  else
    out="$(_tp_run_bounded "$lim" "${RD_GIT_NOPROMPT_ENV[@]}" git -C "$dir" ls-remote origin "refs/heads/${br}" || { rc=$?; printf '%s' "$_TP_RB_ERR"; exit "$rc"; })" || rd_int_rc $? || rc=$?
    [[ "$rc" -ne 0 ]] || tip="$(printf '%s\n' "$out" | LC_ALL=C awk -F'\t' -v r="refs/heads/${br}" '$2 == r { print $1; exit }')"
  fi
  if [[ "$rc" -ne 0 ]]; then
    if [[ "$rc" -eq 124 ]]; then _TP_LAG_CAUSE="${lim}초 안에 끝나지 않았습니다"
    else _TP_LAG_CAUSE="$out"; [[ -n "$_TP_LAG_CAUSE" ]] || _TP_LAG_CAUSE="git 종료 코드 $rc"; fi
    return 1
  fi
  if [[ -z "$br" || -z "$tip" ]]; then
    _TP_LAG_CAUSE="팀 원격의 기본 브랜치${br:+ ${br}} 를 찾지 못했습니다"
    return 1
  fi
  if ! git -C "$dir" cat-file -e "${tip}^{commit}" 2>/dev/null; then
    rc=0
    _tp_run_bounded "$lim" "${RD_GIT_NOPROMPT_ENV[@]}" git -C "$dir" fetch -q --no-tags --no-write-fetch-head --no-recurse-submodules --refmap= origin "+refs/heads/${br}:refs/remotes/origin/${br}" >/dev/null || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      if [[ "$rc" -eq 124 ]]; then _TP_LAG_CAUSE="${lim}초 안에 끝나지 않았습니다"
      else _TP_LAG_CAUSE="$_TP_RB_ERR"; [[ -n "$_TP_LAG_CAUSE" ]] || _TP_LAG_CAUSE="git 종료 코드 $rc"; fi
      return 1
    fi
    # 조회와 받기 사이에 원격이 움직였으면 받은 끝을 씁니다.
    git -C "$dir" cat-file -e "${tip}^{commit}" 2>/dev/null \
      || tip="$(git -C "$dir" rev-parse -q --verify "refs/remotes/origin/${br}^{commit}" 2>/dev/null)" || tip=""
    if [[ -z "$tip" ]]; then _TP_LAG_CAUSE="origin/${br} 를 받았지만 끝 커밋을 읽지 못했습니다"; return 1; fi
  fi
  if [[ "$oid" == "$tip" ]]; then
    _TP_LAG_RESULT="same"$'\t'"$br"$'\t'"$tip"$'\t'"0"
  else
    rc=0; git -C "$dir" merge-base --is-ancestor "$oid" "$tip" 2>/dev/null || rc=$?
    case "$rc" in
      0) cnt="$(git -C "$dir" rev-list --count "${oid}..${tip}" 2>/dev/null)" || cnt="?"
         _TP_LAG_RESULT="behind"$'\t'"$br"$'\t'"$tip"$'\t'"$cnt" ;;
      1)
        # 얕은 복제는 잘린 이력 때문에 기본 브랜치 안의 커밋도 조상이 아니라고 답할 수 있습니다 — 기본 브랜치 밖이라고 단정하지 않습니다.
        if [[ "$(git -C "$dir" rev-parse --is-shallow-repository 2>/dev/null)" == true ]]; then
          _TP_LAG_CAUSE="얕은 복제라 기본 브랜치 이력에 있는지 판정할 수 없습니다 — git -C $(printf '%q' "$dir") fetch --unshallow origin 뒤 다시 확인하십시오"
          return 1
        fi
        _TP_LAG_RESULT="outside"$'\t'"$br"$'\t'"$tip"$'\t'"-" ;;
      *) _TP_LAG_CAUSE="조상 판정이 실패했습니다(git 종료 코드 $rc)"; return 1 ;;
    esac
  fi
  printf '%s\n' "$_TP_LAG_RESULT"
  return 0
}

# tp_config_key <root> <submodule-path> <key> — 그 경로의 <key> 값을 정하는 설정 키 이름을 냅니다(안내 문구용).
#   경로별 team_publish.submodules.<경로>.<key> 가 있으면 그 이름, 없으면 team_publish.<key> 입니다. 읽지 못해도 후자를 냅니다.
tp_config_key() {
  local root="${1:?root}" sub="${2:?sub}" key="${3:?key}" f
  f="$(_tp_cfg_file "$root")"
  if [[ -f "$f" ]] && python3 -I - "$f" "$sub" "$key" <<'PY' 2>/dev/null
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    sv = d["team_publish"]["submodules"][sys.argv[2]]
    sys.exit(0 if isinstance(sv, dict) and sys.argv[3] in sv else 1)
except Exception:
    sys.exit(1)
PY
  then
    printf 'team_publish.submodules.%s.%s\n' "$sub" "$key"
  else
    printf 'team_publish.%s\n' "$key"
  fi
}
