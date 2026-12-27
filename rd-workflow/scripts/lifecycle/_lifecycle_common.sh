#!/usr/bin/env bash
# Lifecycle 공통 함수 — git 상태 / remote 검출 / metadata I/O / branch ref helpers
# v2 Phase 2b: metadata_* 함수는 task-state(_state_common.sh)를 대상으로 동작.
# LIFECYCLE_METADATA_PATH 변수 폐지 — TASK_STATE_PATH 경유 (env override는 TASK_STATE_PATH 사용).

# _state_common.sh 로드 — task-state 단일 상태 파일 I/O 제공
source "$(dirname "${BASH_SOURCE[0]}")/../_state_common.sh"

# detect_remote_mode: stdout = "remote" | "local-only"
detect_remote_mode() {
  if [[ -n "${RD_LIFECYCLE_NO_REMOTE:-}" ]]; then printf 'local-only\n'; return 0; fi
  if git remote get-url origin >/dev/null 2>&1; then printf 'remote\n'; else printf 'local-only\n'; fi
}

# ensure_worktree_clean: exit 0 if clean, 1 if dirty
ensure_worktree_clean() {
  if [[ -z "$(git status --porcelain 2>/dev/null)" ]]; then return 0; fi
  return 1
}

# archive_untracked_overlap <보호 경로 목록> <미추적 경로 목록> — 두 목록 모두 줄 단위.
#   stdout: 보호 경로와 겹치는 미추적 경로(줄 단위, 받은 표기 그대로). 겹침은 같은 경로이거나 한쪽이 다른 쪽의
#   상위 폴더인 경우다 — git merge 는 미추적 파일 자리에 파일·폴더를 만들어야 하면 병합을 거부하고, 정리 커밋은
#   보호 경로를 git add 하므로 같은 경로의 미추적 파일을 커밋에 담는다.
#   보호 목록의 `*` 줄은 「판정 불가 — 모든 미추적 파일이 겹침」 이다. git 이 따옴표로 감싼 경로(특수 문자 포함)는
#   비교할 수 없으므로 겹침으로 본다. 목록은 ENVIRON 으로 넘긴다(awk -v 는 역슬래시를 해석해 경로를 바꾼다).
#   LC_ALL=C: macOS awk 는 en_US.UTF-8 에서 한글을 빼고 비교해 `한글*` 같은 경로를 `*` 표식과 같다고 한다.
archive_untracked_overlap() {
  [[ -n "$2" ]] || return 0
  _RD_PROT="$1" LC_ALL=C awk '
    function parent(x) { if (match(x, "/[^/]*$")) return substr(x, 1, RSTART - 1); return "" }
    BEGIN {
      n = split(ENVIRON["_RD_PROT"], p, "\n")
      for (i = 1; i <= n; i++) {
        x = p[i]; sub("/$", "", x)
        if (x == "") continue
        if (x == "*") all = 1
        P[x] = 1
        for (d = parent(x); d != ""; d = parent(d)) D[d] = 1
      }
    }
    {
      u = $0; sub("/$", "", u)
      if (u == "") next
      if (all || substr(u, 1, 1) == "\"" || (u in P) || (u in D)) { print $0; next }
      for (a = parent(u); a != ""; a = parent(a)) if (a in P) { print $0; next }
    }' <<<"$2"
}

# _archive_clean_list <줄 목록> — 앞 10줄을 「archive:   」 접두로 stderr 에 내고, 나머지는 개수만 낸다.
#   pipefail 아래에서 head 가 먼저 닫아 생기는 SIGPIPE 실패가 없도록 awk 하나로 끝까지 읽는다.
_archive_clean_list() {
  printf '%s\n' "$1" | awk 'length($0) { c++; if (c <= 10) print "archive:   " $0 }
    END { if (c > 10) printf "archive:   … 외 %d개\n", c - 10 }' >&2
}

# archive_clean_wait <보호 경로 목록> <최대 초> <간격 초> — archive.sh Step 0 의 기본 체크아웃 검사.
#   다른 세션이 기본 체크아웃에 잠깐 남기는 중간 상태(/fr add 의 캡처·상세 파일과 인덱스 행)로 발행이 실패하지
#   않게 한다 (FR archive-clean-check-transient-untracked).
#   - 미추적 파일이 보호 경로와 겹치면(archive_untracked_overlap) 기다리지 않고 rc 1.
#   - 추적 파일 변경(git status 의 `??` 밖 줄 — 수정·삭제·staged·submodule)이 있으면 간격마다 다시 보고,
#     최대 초가 지나도 남으면 rc 1. 최대 0 이면 기다리지 않는다. 남은 시간이 간격보다 짧으면 남은 시간만 자고 상한 시점에
#     다시 본다 — 상한을 넘겨 기다리거나 상한 뒤에 사라진 변경을 통과시키지 않는다.
#   - 겹치지 않는 미추적 파일만 남으면 경고와 목록을 stderr 로 내고 rc 0. 정리 커밋은 경로를 지정하므로 이 파일들은
#     커밋되지 않는다.
#   - git 조회가 실패하면 rc 1 (판정할 수 없으면 발행하지 않는다).
#   멈출 때는 목록을 먼저, 요약을 마지막 줄에 낸다 — 발행 큐가 archive 출력의 마지막 줄을 실패 사유로 기록한다.
#   요약에는 변경이 있는 체크아웃 경로를 넣는다 — 작업 worktree 에서 부르면 기본 체크아웃으로 재실행되므로 호출 위치와 다르다.
#   그 체크아웃을 다른 세션이 쓰고 있을 수 있어 직접 정리하기 전에 주인을 확인하게 한다. task-state 가 다른 작업을 가리키는
#   경우(--no-worktree 작업의 점유)는 archive.sh 의 override 불일치 검사가 이 검사보다 먼저 멈춘다
#   (FR archive-dirty-guard-other-session-guidance).
archive_clean_wait() {
  local prot="$1" max="$2" step="$3"
  local start="$SECONDS" announced=0 top st untr overlap tracked left
  # ls-files --others 는 현재 폴더 아래만, 현재 폴더 기준 경로로 낸다 — 보호 경로(저장소 최상위 기준)와 맞추려고 최상위에서 본다.
  top="$(git rev-parse --show-toplevel 2>/dev/null)" \
    || { printf 'archive: 저장소 최상위를 찾지 못해 기본 체크아웃 상태를 판정할 수 없습니다 — 발행하지 않습니다\n' >&2; return 1; }
  while :; do
    st="$(git -C "$top" status --porcelain 2>/dev/null)" \
      || { printf 'archive: git status 실패 — 기본 체크아웃 상태를 판정할 수 없어 발행하지 않습니다\n' >&2; return 1; }
    untr="$(git -C "$top" -c core.quotepath=false ls-files --others --exclude-standard 2>/dev/null)" \
      || { printf 'archive: 미추적 파일 조회(git ls-files) 실패 — 기본 체크아웃 상태를 판정할 수 없어 발행하지 않습니다\n' >&2; return 1; }
    overlap="$(archive_untracked_overlap "$prot" "$untr")"
    if [[ -n "$overlap" ]]; then
      _archive_clean_list "$overlap"
      printf 'archive: worktree dirty — 발행 위치인 기본 체크아웃(%s)의 위 미추적 파일이 이번 발행이 쓰는 경로(병합이 들여오는 파일·정리 커밋 경로)와 겹칩니다. 다른 세션이 그 체크아웃에서 만든 파일일 수 있으니 git -C %q status 로 확인하고, 그 세션의 파일이면 그 세션이 마친 뒤, 주인 없는 파일이면 옮기거나 지운 뒤 재실행하십시오\n' "$top" "$top" >&2
      return 1
    fi
    tracked="$(printf '%s\n' "$st" | awk 'length($0) && substr($0, 1, 3) != "?? "')"
    if [[ -z "$tracked" ]]; then
      if [[ -n "$untr" ]]; then
        printf 'archive: 경고 — 미추적 파일 %s개가 있지만 이번 발행과 경로가 겹치지 않아 그대로 두고 진행합니다(커밋에 넣지 않습니다):\n' \
          "$(printf '%s\n' "$untr" | awk 'length($0) { c++ } END { print c + 0 }')" >&2
        _archive_clean_list "$untr"
      fi
      return 0
    fi
    if (( SECONDS - start >= max )); then
      _archive_clean_list "$tracked"
      if (( max > 0 )); then
        printf 'archive: worktree dirty — 발행 위치인 기본 체크아웃(%s)의 위 추적 파일 변경이 %s초를 기다린 뒤에도 남아 있습니다. 다른 세션이 그 체크아웃에서 작업 중일 수 있으니 git -C %q status 로 확인하고, 그 세션의 변경이면 그 세션이 커밋하거나 마친 뒤, 주인 없는 변경이면 커밋하거나 stash 한 뒤 재실행하십시오\n' "$top" "$max" "$top" >&2
      else
        printf 'archive: worktree dirty — 발행 위치인 기본 체크아웃(%s)에 위 추적 파일 변경이 있습니다. 다른 세션이 그 체크아웃에서 작업 중일 수 있으니 git -C %q status 로 확인하고, 그 세션의 변경이면 그 세션이 커밋하거나 마친 뒤, 주인 없는 변경이면 커밋하거나 stash 한 뒤 재실행하십시오\n' "$top" "$top" >&2
      fi
      return 1
    fi
    if (( announced == 0 )); then
      printf 'archive: 기본 체크아웃에 커밋하지 않은 추적 파일 변경이 있습니다 — 다른 세션이 기록하는 중일 수 있어 %s초 간격으로 최대 %s초 다시 확인합니다:\n' "$step" "$max" >&2
      _archive_clean_list "$tracked"
      announced=1
    fi
    left=$(( max - (SECONDS - start) ))
    sleep "$(( step < left ? step : left ))"
  done
}

# resolve_unique_ref <kind=branch|tag> <base>: 충돌 시 -N suffix 적용한 ref 반환
resolve_unique_ref() {
  local kind="$1" base="$2"
  local ref_prefix
  case "$kind" in
    branch) ref_prefix="refs/heads/" ;;
    tag) ref_prefix="refs/tags/" ;;
    *) printf 'resolve_unique_ref: unknown kind: %s\n' "$kind" >&2; return 1 ;;
  esac
  local candidate="$base"
  local n=2
  # cap at base-100 to prevent runaway loops (Nit N2)
  while git rev-parse --verify "${ref_prefix}${candidate}" >/dev/null 2>&1; do
    [[ $n -gt 100 ]] && { printf 'resolve_unique_ref: too many collisions for %s\n' "$base" >&2; return 1; }
    candidate="${base}-${n}"
    n=$((n+1))
  done
  printf '%s\n' "$candidate"
}

# 전제: 원격 추적은 origin remote 기준 (refs/remotes/origin/HEAD 조회·origin/ strip).
# origin 외 remote(upstream 등)만 있는 구성은 미지원 — workflow.json "default_branch" 설정으로 우회.
# 기본 브랜치 결정 — config(default_branch) → origin/HEAD → main/master 유일 매치 → 에러
# 빈 config 값("")은 미설정으로 간주하고 다음 체인으로 진행한다.
# stdout: 브랜치명 1줄. 실패/모호 시 stderr 안내 + return 1.
# get_repo_default_branch — 저장소 기본 브랜치 자체(목표 루프 문맥과 무관). 승인 정책 읽기처럼 저장소 기본 브랜치를
#   뜻하는 곳만 직접 부른다. 작업의 기준 브랜치가 필요한 곳은 아래 get_default_branch 를 부른다.
get_repo_default_branch() {
  local cfg="${project_root:-$PWD}/rd-workflow/config/workflow.json"
  local b=""
  if [[ -f "$cfg" ]]; then
    b="$(sed -n 's/.*"default_branch"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$cfg" | head -1)"
  fi
  if [[ -n "$b" ]]; then printf '%s\n' "$b"; return 0; fi
  b="$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)"
  b="${b#origin/}"
  if [[ -n "$b" ]]; then printf '%s\n' "$b"; return 0; fi
  local has_main=0 has_master=0
  if git show-ref --verify --quiet refs/heads/main 2>/dev/null; then has_main=1; fi
  if git show-ref --verify --quiet refs/heads/master 2>/dev/null; then has_master=1; fi
  if (( has_main + has_master == 1 )); then
    if (( has_main )); then printf 'main\n'; else printf 'master\n'; fi
    return 0
  fi
  printf 'get_default_branch: 기본 브랜치를 결정할 수 없습니다 — rd-workflow/config/workflow.json 에 "default_branch" 를 설정하세요\n' >&2
  return 1
}

# --- 목표 루프 문맥 (goal-loop spec D1) ---
# 루프 기록: <공유 git 디렉터리>/rd-workflow/goal-loop/<이름>/ (state·criteria.tsv·frs.tsv …). 어느 브랜치에도 들어가지 않는다.
# rd_goal_root [<dir>] — 루프 기록들의 부모 폴더 경로(만들지 않음). rc 1: 공유 git 디렉터리를 찾지 못함.
rd_goal_root() {
  local d="${1:-${project_root:-$PWD}}" c
  c="$(git -C "$d" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  [[ "$c" == /* ]] || return 1
  printf '%s/rd-workflow/goal-loop\n' "$c"
}
# rd_goal_dir <이름> [<dir>] — 그 루프의 기록 폴더 경로(만들지 않음).
rd_goal_dir() {
  local r
  r="$(rd_goal_root "${2:-}")" || return 1
  printf '%s/%s\n' "$r" "$1"
}
# rd_goal_ctx_fill [<dir>] — <dir>(없으면 ${project_root:-$PWD})의 문맥을 판정해 RD_GOAL_KIND·RD_GOAL_NAME·RD_GOAL_BRANCH 를 채운다.
#   1. task-state 에 target-branch=<b> 가 있으면 루프 작업 worktree: RD_GOAL_KIND=task, 브랜치 <b>.
#      <b> 가 goal/<이름> 꼴이 아니거나, 그 루프 기록이 없거나, 로컬 브랜치가 없으면 rc 1(기본 브랜치로 넘어가지 않는다).
#   2. 아니고 현재 브랜치가 goal/<이름> 이며 그 루프 기록이 있으면 루프 체크아웃: RD_GOAL_KIND=checkout.
#      기록의 branch 값이 현재 브랜치와 다르면 rc 1.
#   3. 그 밖은 세 변수 모두 빈 값, rc 0. 루프 문맥이 아닐 때 드는 비용은 task-state 한 번 읽기와 git symbolic-ref 한 번이다.
rd_goal_ctx_fill() {
  local d="${1:-${project_root:-$PWD}}" ts line t="" b name gd st
  RD_GOAL_KIND=""; RD_GOAL_NAME=""; RD_GOAL_BRANCH=""
  ts="$d/rd-workflow-workspace/.lifecycle/task-state"
  if [[ -f "$ts" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      case "$line" in target-branch=*) t="${line#target-branch=}"; break ;; esac
    done <"$ts"
  fi
  if [[ -n "$t" && "$t" != null ]]; then
    case "$t" in
      goal/?*) name="${t#goal/}" ;;
      *) printf '대상 브랜치 판정 실패: task-state 의 target-branch(%s)가 루프 브랜치(goal/<이름>) 꼴이 아닙니다 (%s)\n' "$t" "$ts" >&2; return 1 ;;
    esac
    gd="$(rd_goal_dir "$name" "$d")" || { printf '대상 브랜치 판정 실패: 공유 git 디렉터리를 찾지 못했습니다 (%s)\n' "$d" >&2; return 1; }
    [[ -f "$gd/state" ]] || { printf '대상 브랜치 판정 실패: task-state 의 target-branch 는 %s 인데 그 루프의 기록이 없습니다 (%s)\n' "$t" "$gd" >&2; return 1; }
    git -C "$d" show-ref --verify --quiet "refs/heads/$t" 2>/dev/null \
      || { printf '대상 브랜치 판정 실패: 로컬 브랜치 %s 가 없습니다\n' "$t" >&2; return 1; }
    RD_GOAL_KIND=task; RD_GOAL_NAME="$name"; RD_GOAL_BRANCH="$t"
    return 0
  fi
  b="$(git -C "$d" symbolic-ref -q --short HEAD 2>/dev/null)" || b=""
  case "$b" in goal/?*) ;; *) return 0 ;; esac
  name="${b#goal/}"
  gd="$(rd_goal_dir "$name" "$d")" || return 0
  [[ -f "$gd/state" ]] || return 0
  st="$(sed -n 's/^branch=//p' "$gd/state" | head -1)"
  [[ "$st" == "$b" ]] || { printf '대상 브랜치 판정 실패: 루프 기록의 branch(%s)가 현재 브랜치(%s)와 다릅니다 (%s)\n' "$st" "$b" "$gd/state" >&2; return 1; }
  RD_GOAL_KIND=checkout; RD_GOAL_NAME="$name"; RD_GOAL_BRANCH="$b"
  return 0
}

# get_default_branch — 이 문맥의 기준 브랜치(작업이 갈라져 나오고 병합·push 되는 브랜치).
#   목표 루프 문맥(rd_goal_ctx_fill)이면 루프 브랜치, 아니면 저장소 기본 브랜치다. 문맥 판정이 실패하면 rc 1 이다.
get_default_branch() {
  rd_goal_ctx_fill || return 1
  if [[ -n "$RD_GOAL_BRANCH" ]]; then printf '%s\n' "$RD_GOAL_BRANCH"; return 0; fi
  get_repo_default_branch
}

# rd_base_checkout [<dir>] — 기준 브랜치를 체크아웃한 worktree 경로. 루프 문맥이면 루프 체크아웃(없으면 rc 1),
#   아니면 기본 체크아웃(공유 git 디렉터리의 부모)이다.
rd_base_checkout() {
  local d="${1:-${project_root:-$PWD}}" c p
  rd_goal_ctx_fill "$d" || return 1
  if [[ -z "$RD_GOAL_BRANCH" ]]; then
    c="$(git -C "$d" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
    [[ "$c" == /* ]] || return 1
    dirname "$c"
    return 0
  fi
  # LC_ALL=C: macOS awk 는 en_US.UTF-8 에서 이름의 한글만 다른 브랜치를 == 로 같다고 한다(get_main_worktree_path 도 같다).
  p="$(git -C "$d" worktree list --porcelain 2>/dev/null | LC_ALL=C awk -v ref="branch refs/heads/$RD_GOAL_BRANCH" '
    /^worktree /{p=$0; sub(/^worktree /,"",p); next}
    $0==ref{print p; exit}')"
  [[ -n "$p" ]] || { printf '기준 체크아웃 판정 실패: 루프 브랜치 %s 를 체크아웃한 worktree 가 없습니다\n' "$RD_GOAL_BRANCH" >&2; return 1; }
  printf '%s\n' "$p"
}

# rd_publish_queue_subdir [<dir>] — 발행 큐 폴더 이름(<공유 git 디렉터리>/rd-workflow/ 아래). 루프 문맥이면 대상별 큐다.
rd_publish_queue_subdir() {
  rd_goal_ctx_fill "${1:-}" || return 1
  if [[ -n "$RD_GOAL_NAME" ]]; then printf 'publish-queue-goal/%s\n' "$RD_GOAL_NAME"; else printf 'publish-queue\n'; fi
}

# --- 발행 승인 주체 (publish_approval) — publish-auto-defect-record spec D1 ---
# _rd_pa_value — stdin 의 workflow.json 내용에서 publish_approval 을 읽어 caller|user|auto|ERR 한 줄.
#   파일 없음은 부르는 쪽이 caller 로 정하고 이 함수를 부르지 않는다. 있는 파일의 빈 내용은 파싱 실패(ERR)다.
#   키 없음은 caller, 허용 밖 값·파싱 실패는 ERR.
_rd_pa_value() {
  python3 -I -c '
import json, sys
t = sys.stdin.read()
try:
    d = json.loads(t)
except Exception:
    print("ERR"); sys.exit(0)
if not isinstance(d, dict):
    print("ERR"); sys.exit(0)
if "publish_approval" not in d:
    print("caller"); sys.exit(0)
v = d["publish_approval"]
print(v if v in ("caller", "user", "auto") else "ERR")
' 2>/dev/null || echo ERR
}

# _rd_cfg_default_branch — stdin 의 workflow.json 내용에서 default_branch 문자열(없거나 읽을 수 없으면 빈 줄).
_rd_cfg_default_branch() {
  python3 -I -c '
import json, sys
try:
    d = json.loads(sys.stdin.read())
    v = d.get("default_branch", "") if isinstance(d, dict) else ""
except Exception:
    v = ""
print(v if isinstance(v, str) else "")
' 2>/dev/null || echo
}

# rd_publish_approval_mode <root> [--approval [--fetch] [--work <커밋>] [--published <커밋>]]
#   stdout: caller | user | auto. 허용 밖 값·파싱 실패는 user + stderr 경고.
#   작업 쪽 값: --work 가 있으면 그 커밋의 rd-workflow/config/workflow.json 만(없으면 「파일 없음」=caller),
#     없으면 <root> 의 작업 트리 파일.
#   --approval(승인 진입점 — rd publish request·wait, rd pr open, archive.sh --auto-publish): 작업 쪽이 auto 이면
#     발행이 향하는 기본 브랜치의 공개된 끝도 auto 여야 auto 다. 발행 대상 작업이 스스로 auto 를 켤 수 없게 하기
#     위해서다. 공개된 끝은 --published 커밋, 없으면 원격 모드는 refs/remotes/origin/<기본 브랜치>(--fetch 면
#     origin 을 받은 뒤 git ls-remote 로 확인한 OID — 확인하지 못하면 user), 로컬 전용은 refs/heads/<기본 브랜치>.
#     아니면 그 커밋의 값(읽을 수 없으면 caller)을 쓰고 경고한다.
#     작업 쪽 default_branch 가 공개된 끝의 default_branch 와 다르면(작업이 승인을 읽을 브랜치를 바꿈) user + 경고.
#     원격 확인이 Ctrl-C 로 끊기면 판정하지 않고 rc 130 이다. 부르는 쪽은 `|| rd_int_rc $?` 로 받는다.
#   --approval 없음(안내 전용 — promote 의 감시 안내): 작업 쪽 값만 본다. 승인에 쓰지 않는다.
rd_publish_approval_mode() {
  local root="${1:?root}"; shift
  local approval=0 fetch=0 work="" pub="" w def oid ref p rc=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --approval) approval=1; shift ;;
      --fetch) fetch=1; shift ;;
      --work) work="${2-}"; shift 2 ;;
      --published) pub="${2-}"; shift 2 ;;
      *) shift ;;
    esac
  done
  if [[ -n "$work" ]]; then
    if git -C "$root" cat-file -e "${work}:rd-workflow/config/workflow.json" 2>/dev/null; then
      w="$(git -C "$root" show "${work}:rd-workflow/config/workflow.json" 2>/dev/null | _rd_pa_value)"
    else
      w=caller
    fi
  elif [[ -f "$root/rd-workflow/config/workflow.json" ]]; then
    w="$(_rd_pa_value < "$root/rd-workflow/config/workflow.json")"
  else
    w=caller
  fi
  if [[ "$w" == ERR ]]; then
    printf '경고: workflow.json 의 publish_approval 을 읽을 수 없거나 허용 값(caller|user|auto)이 아닙니다 — user 로 처리합니다\n' >&2
    printf 'user\n'; return 0
  fi
  if [[ "$w" != auto || "$approval" -ne 1 ]]; then printf '%s\n' "$w"; return 0; fi
  if [[ -n "$pub" ]]; then
    ref="$pub"
  else
    def="$( cd "$root" && project_root="$root" get_repo_default_branch 2>/dev/null )" || def=""
    if [[ -z "$def" ]]; then
      printf '경고: publish_approval=auto 를 기본 브랜치에서 확인할 수 없습니다(기본 브랜치를 정할 수 없음) — caller 로 판정합니다\n' >&2
      printf 'caller\n'; return 0
    fi
    if [[ "$( cd "$root" && detect_remote_mode )" == remote ]]; then
      if [[ "$fetch" -eq 1 ]]; then
        oid=""
        GIT_TERMINAL_PROMPT=0 git -C "$root" fetch -q origin "$def" >/dev/null 2>&1 || rc=$?
        if [[ "$rc" -eq 0 ]]; then
          oid="$(GIT_TERMINAL_PROMPT=0 git -C "$root" ls-remote origin "refs/heads/$def" 2>/dev/null)" || { rc=$?; oid=""; }
          oid="${oid%%[[:space:]]*}"
        fi
        [[ "$rc" -ne 130 ]] || return 130
        if [[ -z "$oid" ]] || ! git -C "$root" cat-file -e "${oid}^{commit}" 2>/dev/null; then
          # --fetch 는 승인 진입점이 원격에서 확인하겠다는 뜻이다. 확인하지 못하면 caller 로 떨어뜨리지 않고
          # 사용자 승인으로 돌린다 — caller 는 호출 세션이 있으면 승인을 건너뛴다(spec D4).
          printf '경고: publish_approval=auto 를 origin/%s 에서 확인할 수 없습니다(원격 조회 실패 또는 브랜치 없음) — user 로 판정합니다(사용자 승인)\n' "$def" >&2
          printf 'user\n'; return 0
        fi
        ref="$oid"
      else
        ref="refs/remotes/origin/$def"
      fi
    else
      ref="refs/heads/$def"
    fi
  fi
  if ! git -C "$root" rev-parse -q --verify "${ref}^{commit}" >/dev/null 2>&1; then
    printf '경고: publish_approval=auto 를 %s 에서 확인할 수 없습니다 — caller 로 판정합니다\n' "$ref" >&2
    printf 'caller\n'; return 0
  fi
  if git -C "$root" cat-file -e "${ref}:rd-workflow/config/workflow.json" 2>/dev/null; then
    p="$(git -C "$root" show "${ref}:rd-workflow/config/workflow.json" 2>/dev/null | _rd_pa_value)"
  else
    p=caller
  fi
  [[ "$p" == ERR ]] && p=user
  if [[ "$p" == auto ]]; then
    # 승인을 읽을 브랜치(<기본 브랜치>)는 작업 쪽 default_branch 가 고른다. 작업이 그 값을 바꿨으면 공개된 끝의 값과
    # 달라지므로 그 판정을 쓰지 않는다 — 작업이 승인 출처를 고를 수 없게 한다(spec D0·D1).
    local dw dp
    if [[ -n "$work" ]]; then
      dw="$(git -C "$root" show "${work}:rd-workflow/config/workflow.json" 2>/dev/null | _rd_cfg_default_branch)"
    else
      dw="$(_rd_cfg_default_branch < "$root/rd-workflow/config/workflow.json" 2>/dev/null)"
    fi
    dp="$(git -C "$root" show "${ref}:rd-workflow/config/workflow.json" 2>/dev/null | _rd_cfg_default_branch)"
    if [[ "$dw" != "$dp" ]]; then
      printf '경고: 작업의 default_branch(%s)가 %s 의 값(%s)과 달라 publish_approval=auto 를 쓰지 않습니다 — user 로 판정합니다(사용자 승인)\n' "${dw:-<없음>}" "$ref" "${dp:-<없음>}" >&2
      printf 'user\n'; return 0
    fi
    # 작업과 독립된 기준: 기본 체크아웃(첫 worktree)의 설정 파일. fr 작업은 이 파일을 바꾸지 않는다. 다른 공개 브랜치가
    # 자기 이름을 default_branch 로 둔 auto 정책을 가져도, 작업이 그쪽으로 바꾸면 여기와 달라 쓰지 않는다.
    local mw dm
    mw="$(git -C "$root" worktree list --porcelain 2>/dev/null | awk '/^worktree /{sub(/^worktree /,""); print; exit}')"
    if [[ -n "$mw" && -f "$mw/rd-workflow/config/workflow.json" ]]; then
      dm="$(_rd_cfg_default_branch < "$mw/rd-workflow/config/workflow.json" 2>/dev/null)"
    else
      dm="<읽을 수 없음>"
    fi
    if [[ "$dw" != "$dm" ]]; then
      printf '경고: 작업의 default_branch(%s)가 기본 체크아웃(%s)의 값(%s)과 달라 publish_approval=auto 를 쓰지 않습니다 — user 로 판정합니다(사용자 승인)\n' "${dw:-<없음>}" "${mw:-<알 수 없음>}" "${dm:-<없음>}" >&2
      printf 'user\n'; return 0
    fi
  fi
  if [[ "$p" != auto ]]; then
    printf '경고: publish_approval=auto 가 %s 에 없습니다 — %s 로 판정합니다\n' "$ref" "$p" >&2
  fi
  printf '%s\n' "$p"
}

# rd_auto_publish_scope_check <root> <fr|no-fr> <기본 브랜치> [<review-base>] [<원격 OID>] [<로컬 끝 OID>]
#   묻지 않고 발행할 때 기본 브랜치에 리뷰가 보지 않은 미push 커밋이 없는가 (spec D2a 3).
#   rc 0 통과(로컬 전용은 늘 통과) / rc 1 미달 — stdout 에 사유 한 줄.
#   기준은 실제 push 대상 원격 끝: <원격 OID>, 없으면 refs/remotes/origin/<기본 브랜치>. fetch 하지 않는다.
#   로컬 쪽은 <로컬 끝 OID>(부르는 쪽이 고정한 값), 없으면 refs/heads/<기본 브랜치>.
#   범위: fr 은 <원격>..refs/heads/<기본 브랜치>, no-fr 은 <원격>..<review-base>(그 뒤는 리뷰가 본 작업).
#   이 범위의 커밋이 모두 FR 등록 커밋 형태(registration_commit_shape)면 통과.
rd_auto_publish_scope_check() {
  local root="${1:?root}" mode="${2:?mode}" def="${3:?default}" rb="${4-}" up="${5-}" loc="${6-}" end n sha
  ( cd "$root" || exit 1
    [[ -n "$loc" ]] || loc="refs/heads/${def}"
    project_root="$root"
    [[ "$(detect_remote_mode)" == remote ]] || exit 0
    if [[ -z "$up" ]]; then
      up="$(git rev-parse -q --verify "refs/remotes/origin/${def}^{commit}" 2>/dev/null)" || up=""
    fi
    if [[ -z "$up" ]] || ! git cat-file -e "${up}^{commit}" 2>/dev/null; then
      printf '원격 기본 브랜치(origin/%s)를 확인할 수 없습니다\n' "$def"; exit 1
    fi
    n="$(git rev-list --count "${loc}..${up}" 2>/dev/null)" || { printf '기본 브랜치(%s)를 원격과 비교할 수 없습니다\n' "$def"; exit 1; }
    if [[ "$n" -gt 0 ]]; then
      printf '기본 브랜치(%s)가 origin/%s 보다 %s개 뒤처졌거나 갈라졌습니다\n' "$def" "$def" "$n"; exit 1
    fi
    if [[ "$mode" == no-fr ]]; then
      if [[ -z "$rb" ]] || ! git cat-file -e "${rb}^{commit}" 2>/dev/null; then
        printf '봉인 마커에 리뷰 시작 커밋(review-base)이 없어 이 작업 밖의 커밋을 가를 수 없습니다\n'; exit 1
      fi
      end="$rb"
    else
      end="$loc"
    fi
    while IFS= read -r sha; do
      [[ -n "$sha" ]] || continue
      if ! registration_commit_shape "$sha" >/dev/null 2>&1; then
        printf '기본 브랜치에 리뷰가 보지 않은 미push 커밋이 있습니다(%s %s)\n' "$(git rev-parse --short "$sha")" "$(git show -s --format=%s "$sha" 2>/dev/null)"
        exit 1
      fi
    done <<EOF
$(git rev-list "${up}..${end}" 2>/dev/null)
EOF
    exit 0 )
}

# main(기본 브랜치) worktree path 검출 — whitespace-safe full-line extraction
get_main_worktree_path() {
  local b p
  b="$(get_default_branch)" || return 1
  p="$(git worktree list --porcelain | LC_ALL=C awk -v ref="branch refs/heads/$b" '
    /^worktree /{p=$0; sub(/^worktree /,"",p); next}
    $0==ref{print p; exit}
  ')"
  if [[ -z "$p" ]]; then
    printf 'get_main_worktree_path: no worktree on refs/heads/%s\n' "$b" >&2
    return 1
  fi
  printf '%s\n' "$p"
}

# Lifecycle metadata I/O — task-state 대상 (v2 Phase 2b, 시그니처 불변)

# metadata_read_field <key>: task-state에서 값 읽기 (파일/키 부재 시 빈 출력)
# task-state 부재 시에만 legacy active-fr 파일에서 같은 키를 읽는 read-only fallback 적용.
# task-state 존재 시 절대 legacy를 읽지 않음 (guard hook fallback 원칙).
metadata_read_field() {
  local key="$1"
  if state_file_exists; then
    state_read_field "$key"
  else
    local _legacy_afr="${project_root:-$PWD}/rd-workflow-workspace/.lifecycle/active-fr"
    if [[ -f "$_legacy_afr" ]]; then
      awk -F'=' -v k="$key" '$1==k{sub(/^[^=]+=/,""); print; exit}' "$_legacy_afr"
    fi
  fi
}

# metadata_write <fr-branch> <short-title> <worktree-path> [source-fr]: task-state에 4필드 + created-at 기록
# 4번째 인자는 optional (기본 '-') — 기존 3인자 호출과 호환 (trailing optional 확장만 허용)
metadata_write() {
  local fr_branch="$1" short_title="$2" worktree_path="$3" source_fr="${4:--}"
  if [[ "$fr_branch" == *$'\n'* || "$short_title" == *$'\n'* || "$worktree_path" == *$'\n'* || "$source_fr" == *$'\n'* ]]; then
    printf 'metadata_write: values must not contain newlines\n' >&2; return 1
  fi
  state_write_fields \
    "fr-branch=$fr_branch" \
    "short-title=$short_title" \
    "worktree-path=${worktree_path:-null}" \
    "source-fr=${source_fr:--}" \
    "created-at=$(date +%Y-%m-%d-%H%M)"
}

# lifecycle_metadata_paths — archive 가 소유하는 경로 목록 (repo-relative, 개행 구분).
#
# **단일 출처입니다.** archive.sh Step 4 의 커밋 경로와 얹힌 커밋 검사의 허용 집합이
# 모두 여기서 나옵니다. 두 벌로 두면 Step 4 가 경로를 늘렸을 때 검사가 그것을 침입으로
# 오판하고, 그 어긋남이 조용히 발생합니다 (test_lifecycle.sh 가 배선을 고정합니다).
# 예외 하나: PR 기록 파일(RD_TEAM_PR_RECORD)은 archive.sh Step 4 가 존재할 때만 지우므로 이 목록에 없고,
# archive_extra_commits_check 가 허용 집합에 따로 더합니다.
lifecycle_metadata_paths() {
  cat <<'PATHS'
rd-workflow-workspace/.lifecycle/task-state
CURRENT_TASK.md
rd-workflow-workspace/.lifecycle/active-fr
rd-workflow-workspace/.lifecycle/stage_metrics.tsv
PATHS
}

# lifecycle_owned_state_keys — archive 가 task-state 에서 바꾸는 키 (공백 구분 한 줄).
#
# **단일 출처입니다.** metadata_clear 는 fr-branch·worktree-path·source-fr·base-commit·
# review-session 을 재설정하고 created-at 을 제거하며, archive.sh Step 4 는 short-title·
# status 를 씁니다. 이 여덟이 전부입니다.
#
# 발행 직전 내용 검증이 "기준선 대비 이 키들 밖에서 불변인가" 를 판정하므로, 실제 쓰기
# 범위를 늘리면서 이 목록을 갱신하지 않으면 **정상 아카이브가 차단됩니다.**
# base-commit·review-session 이 여기 있는 이유가 정확히 그것입니다 — metadata_clear 가
# 두 값을 baseline 으로 되돌리는데 목록에 없으면 그 차이가 "리뷰되지 않은 내용" 으로
# 판정됩니다 (change spec §5.3).
lifecycle_owned_state_keys() {
  printf '%s\n' 'fr-branch worktree-path source-fr short-title status created-at base-commit review-session target-branch'
}

# archive_baseline_commit <repo_root> <fr_ref> <head_oid>
#   얹힌 커밋 검사의 기준선 OID 를 stdout 에 낸다.
#   rc 0 = 성공, 1 = 차단(기준선 판정 불가), 2 = git 실행 오류
#
# 규칙 (change spec D2):
#   HEAD 의 first-parent 체인에서 **부모가 정확히 2개이고 두 번째 부모가 fr tip 인**
#   가장 가까운 커밋이 기준선이다.
#
#   **부모가 3개 이상인 merge(octopus)는 인정하지 않는다.** 기준선은 baseline..head
#   검사에서 제외되므로, octopus 를 기준선으로 삼으면 그 merge 가 fr tip 과 **함께**
#   들여온 다른 부모의 내용이 "기준선 이전" 으로 취급되어 L1·L2 양쪽의 검사 밖에
#   놓인다. 실측: 얹힌 커밋 0건이고 리뷰되지 않은 side.txt 가 발행 트리에 존재했다.
#   이 변경이 막으려는 것의 직접 우회이므로, 놓쳐서 차단하는 쪽을 택한다.
#   archive.sh 가 만드는 merge 는 항상 `git merge --no-ff "$FR_BRANCH"` 로 2-parent
#   이므로 이 제한은 정상 경로를 좁히지 않는다.
#
#   못 찾으면 fr tip 이 first-parent 체인에 **실제로 존재하는지 확인한 뒤에만**
#   fr tip 을 기준선으로 삼는다(fast-forward 로 합쳐진 경우). "merge 를 못 찾음"
#   을 무조건 fast-forward 로 해석하면 비표준·손상 그래프가 같은 분기로 들어온다.
#
#   fr tip 기준선을 무조건 쓰면 안 되는 이유: fr 분기 이후 기본 브랜치가 전진한
#   커밋이 first-parent 체인에 남아 오탐된다(실측).
archive_baseline_commit() {
  local root="$1" fr_ref="$2" head_oid="$3"
  local fr_tip rev_out line sha parents p chain c n p1 p2

  fr_tip="$(git -C "$root" rev-parse --verify --quiet "${fr_ref}^{commit}" 2>/dev/null)" || return 2
  [[ -n "$fr_tip" ]] || return 2

  rev_out="$(git -C "$root" rev-list --first-parent --parents "$head_oid" 2>/dev/null)" || return 2
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    sha="${line%% *}"
    parents="${line#* }"
    # 부모가 없는 root commit 은 "sha" 한 필드뿐이라 위 치환이 원문을 그대로 남긴다
    [[ "$parents" == "$line" ]] && continue
    # 부모 개수를 센다 — 정확히 2개일 때만 후보다
    n=0; p1=""; p2=""
    for p in $parents; do
      n=$((n+1))
      [[ "$n" -eq 1 ]] && p1="$p"
      [[ "$n" -eq 2 ]] && p2="$p"
    done
    if [[ "$n" -eq 2 && "$p2" == "$fr_tip" ]]; then
      printf '%s\n' "$sha"
      return 0
    fi
  done <<EOF
$rev_out
EOF

  # fallback — fr tip 이 first-parent 체인에 실재할 때만
  chain="$(git -C "$root" rev-list --first-parent "$head_oid" 2>/dev/null)" || return 2
  while IFS= read -r c; do
    [[ -n "$c" ]] || continue
    if [[ "$c" == "$fr_tip" ]]; then
      printf '%s\n' "$fr_tip"
      return 0
    fi
  done <<EOF
$chain
EOF

  return 1
}

# archive_extra_commits_check <repo_root> <baseline_oid> <head_oid> [<제외 커밋 목록>]
#   기준선 이후 얹힌 커밋이 허용 경로 안의 변경만 담고 있는지 본다.
#   제외 커밋 목록(줄 구분 전체 OID)은 판정하지 않는다 — 호출부가 「원격 기본 브랜치에 이미 있는 변경만 들여온 병합」 으로
#   확인한 커밋이다(FR archive-upstream-merge-blocked). 그 병합이 들여온 내용은 이미 원격에 있어 이번 발행으로 새로 나가지 않는다.
#   rc 0 = 통과, 1 = 차단, 2 = git 실행 오류
#
# **이 판정은 근사다** (change spec D1). 커밋의 출처를 구분하지 못하므로 단독으로는
# "리뷰되지 않은 내용이 없다" 를 증명하지 못한다. 최종 판단은 archive_publish_content_check
# 가 내린다. 이 함수를 두는 이유는 오직 **빠른 실패** — 약 6분짜리 검증을 기다린 뒤에야
# 차단되면 사용자 비용이 크다.
#
# 경로 산출에 `git show --name-only` 를 쓰지 않는다. merge 커밋에서 빈 결과를 내고,
# 빈 집합은 모든 집합의 부분집합이라 **사람이 만든 merge 가 통과한다**(실측).
# 첫 부모와 명시 비교(`<sha>^1 <sha>`)해야 그 merge 가 들여온 변경이 드러난다.
#
# NUL 구분 출력을 명령 치환으로 받지 않는다 — bash 가 NUL 을 제거해 경로가 이어붙는다.
# 프로세스 치환도 쓰지 않는다 — git 종료 코드를 잃어 "명령 실행 오류" 를 판정할 수 없다.
archive_extra_commits_check() {
  local root="$1" baseline="$2" head_oid="$3" exempt="${4:-}"
  local allowed_set="" rel commits sha subj tmp p n blocked=0 hit

  # 목록을 **먼저 캡처하고 helper 의 rc 를 따로 본다.** heredoc 안 명령 치환
  # (`<<EOF` + `$(lifecycle_metadata_paths)`) 은 그 함수의 종료 코드를 소거하므로,
  # "한 줄 출력 후 실패" 가 정상 목록으로 취급된다 — 축소된 허용 집합으로 판정이
  # 계속되면 fail-closed 계약이 깨진다 (final diff review Turn 002 F3).
  # 여기서는 판정 자체가 불가능한 상태이므로 rc 2 로 낸다 (호출부의 "판정 불능" 안내).
  local paths_out paths_rc
  paths_out="$(lifecycle_metadata_paths)" && paths_rc=0 || paths_rc=$?
  if [[ "$paths_rc" -ne 0 ]]; then
    printf 'archive:   허용 경로 목록 생성이 실패했습니다 (lifecycle_metadata_paths rc %s)\n' "$paths_rc" >&2
    return 2
  fi

  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    allowed_set="${allowed_set}|${rel}"
  done <<EOF
$paths_out
EOF
  # Step 4 가 PR 기록 파일(team-prs.tsv)을 지우는 커밋을 만들기 때문에 허용합니다. lifecycle_metadata_paths 에는 두지 않습니다(없는 작업이 대부분이고 archive.sh 가 존재할 때만 다룹니다).
  # RD_TEAM_PR_RECORD 는 이 파일이 맨 위에서 source 하는 _state_common.sh 가 항상 정의합니다(비면 `||` 로 빈 경로가 허용되므로 비었을 때는 더하지 않습니다).
  [[ -z "${RD_TEAM_PR_RECORD:-}" ]] || allowed_set="${allowed_set}|${RD_TEAM_PR_RECORD}"
  allowed_set="${allowed_set}|"

  commits="$(git -C "$root" rev-list --first-parent "${baseline}..${head_oid}" 2>/dev/null)" || return 2

  while IFS= read -r sha; do
    [[ -n "$sha" ]] || continue
    subj="$(git -C "$root" log -1 --pretty=%s "$sha" 2>/dev/null)" || return 2
    # 넷째 인자의 커밋(원격 기본 브랜치에 이미 있는 변경만 들여온 병합 — archive.sh _archive_upstream_merges)은 보지 않는다.
    case $'\n'"$exempt"$'\n' in *$'\n'"$sha"$'\n'*) continue ;; esac

    if ! git -C "$root" rev-parse --verify --quiet "${sha}^1" >/dev/null 2>&1; then
      printf 'archive:   %s %s — 부모가 없는 커밋\n' "${sha:0:8}" "$subj" >&2
      blocked=1
      continue
    fi

    tmp="$(mktemp)" || return 2
    if ! git -C "$root" diff-tree --no-commit-id -r -z --name-only "${sha}^1" "$sha" > "$tmp" 2>/dev/null; then
      rm -f "$tmp"
      return 2
    fi

    n=0; hit=""
    while IFS= read -r -d '' p; do
      n=$((n+1))
      case "$allowed_set" in
        *"|${p}|"*) ;;
        *) hit="${hit}${hit:+, }${p}" ;;
      esac
    done < "$tmp"
    rm -f "$tmp"

    if [[ "$n" -eq 0 ]]; then
      printf 'archive:   %s %s — 변경 경로가 없는 커밋\n' "${sha:0:8}" "$subj" >&2
      blocked=1
    elif [[ -n "$hit" ]]; then
      printf 'archive:   %s %s\n' "${sha:0:8}" "$subj" >&2
      printf 'archive:     허용 경로 밖 변경: %s\n' "$hit" >&2
      blocked=1
    fi
  done <<EOF
$commits
EOF

  [[ "$blocked" -eq 0 ]] || return 1
  return 0
}

# _archive_regular_text <file> — rc 0 = 정규 텍스트, 1 = 그 밖
#   정규 텍스트 = ① 비어 있지 않음 ② NUL 을 포함하지 않음 ③ 마지막 바이트가 LF
#
# **행 단위 필터에 넣기 전에 반드시 통과해야 한다.** `while IFS= read -r line` 은 마지막
# 행에 LF 가 없으면 그 행을 **버린다**(read 가 내용을 채우고도 EOF 로 nonzero 를 내
# loop body 가 실행되지 않는다). 그래서 소유 키 밖 행을 **마지막 LF 없이** 붙이면 필터
# 결과가 기준선과 같아지고 L2 가 rc 0 으로 통과한다 — 실증했다 (Turn 006 F1).
#
# ```
# 기준선:   schema=1 / extensions.foo.bar=리뷰된 값 (LF 종단)
# 발행후보: 같은 내용 + "evil.key=주입" (LF 없음)
# → 두 필터 결과가 cmp 일치 = FAIL-OPEN
# ```
#
# `read … || [[ -n "$line" ]]` 로 행을 잡는 방향은 택하지 않았다. 행은 살리지만
# `printf '%s\n'` 이 종단 상태를 정규화해, "LF 없음" 과 "LF 있음" 이 같은 결과로
# 뭉개진다 — 검사가 byte 단위라는 계약이 다시 흐려진다.
#
# `task-state` 는 `state_write_fields` 가 항상 LF 종단으로 쓴다. 그렇지 않은 blob 은
# 정규 형식이 아니므로 **판정 결과로서 차단**한다(rc 1). 이는 git 실행 오류(rc 2)와
# 다른 갈래다.
_archive_regular_text() {
  local f="$1" sz nul_sz last
  sz="$(wc -c < "$f" 2>/dev/null)" || return 1
  sz="${sz//[^0-9]/}"
  # ① 비어 있지 않음 — 빈 파일은 조건 ③(마지막 바이트 = LF)에도 걸린다
  # (tail -c 1 이 빈 출력을 내 last="" != "10"). 이 검사는 그 사실을 조기에
  # 드러내는 의도 문서화이며 독립된 하중은 없다.
  [ "${sz:-0}" -gt 0 ] || return 1

  # ② NUL 이 있으면 정규 텍스트가 아니다.
  #
  # bash 의 `read` 는 NUL 을 조용히 삼켜 그 행을 잃게 만들고, 명령 치환도 NUL 을
  # 보존하지 못한다. 그래서 NUL 을 허용하면 "마지막 바이트 검사" 를 어떻게 고쳐도
  # 중간 NUL 로 행을 가리는 경로가 남는다. 텍스트 파일이 아닌 것을 텍스트로 다루지
  # 않는 것이 근본이다 (Turn 008 F1).
  nul_sz="$(LC_ALL=C tr -d '\000' < "$f" 2>/dev/null | wc -c)" || return 1
  nul_sz="${nul_sz//[^0-9]/}"
  [ "$nul_sz" = "$sz" ] || return 1

  # ③ 마지막 바이트의 **값**으로 판정한다.
  #
  # `[ -z "$(tail -c 1 "$f")" ]` 는 안 된다 — 명령 치환이 NUL 을 버려 **NUL 종단을
  # LF 종단으로 오인**한다. macOS `/bin/bash` 3.2.57 에서 실측했고, 그 상태에서
  # `evil.key=주입<NUL>` 을 붙이면 종단 검사는 통과하고 행 필터가 그 행을 버려
  # Turn 006 F1 과 같은 우회가 성립했다.
  #
  # sentinel 을 덧붙여 비교하는 방법도 있지만, "왜 x 를 붙이는가" 가 코드에 드러나지
  # 않는다. `od` 로 바이트 값을 직접 보는 편이 의도가 그대로 읽힌다.
  last="$(tail -c 1 "$f" 2>/dev/null | od -An -tu1 2>/dev/null | tr -d ' \n')" || return 1
  [ "$last" = "10" ] || return 1
  return 0
}

# _archive_strip_owned — stdin 의 task-state 내용에서 archive 소유 키 행을 제거해 낸다.
# 소유 키 밖의 행만 남으므로, 기준선과 발행 후보의 결과가 같으면 "리뷰된 내용 그대로" 다.
# **호출 전에 `_archive_regular_text` 로 입력을 검증한다** — 위 주석 참조.
#
# **`=` 가 없는 행은 key 를 빈 문자열로 둔다.** `${line%%=*}` 를 `=` 유무 확인 없이 그대로
# 쓰면 `=` 가 없는 행에서 **행 전체**가 key 가 된다. `status`·`fr-branch` 처럼 소유 키
# "이름" 만 있고 값이 없는 행이 발행 후보에만 얹혀도 그 행 전체가 owned 목록의 한
# key(`status` 등)와 우연히 문자열 일치해 필터가 조용히 버리고, 그 결과 기준선·발행
# 후보의 필터 결과가 같아져 `cmp` 가 일치 — L2 가 rc 0 을 낸다 (다섯 번째 fail-open,
# final review Critical 1). 그 행은 `state_write_fields` 의 "나열하지 않은 행 보존"
# 계약 때문에 이후 실행에서도 지워지지 않고 영구히 남고, `_archive_regular_text` 의
# 세 조건(비어 있지 않음·NUL 없음·LF 종단)은 이 행을 정규 텍스트로 보아 걸러내지
# 못한다. 빈 key 는 `" $owned "` 의 어떤 " key "  패턴과도 매치되지 않으므로 행이
# 보존되어 아래 cmp 가 어긋나 정상적으로 차단된다.
_archive_strip_owned() {
  local owned line key
  owned=" $(lifecycle_owned_state_keys) "
  while IFS= read -r line; do
    case "$line" in *=*) key="${line%%=*}" ;; *) key="" ;; esac
    case "$owned" in *" ${key} "*) continue ;; esac
    printf '%s\n' "$line"
  done
}

# _archive_strip_comment_lines — stdin에서 "완결된 단일 주석 줄"만 제거한다.
# 완결 기준(mirror-comments-lost-in-promote-baseline REQUEST Change Description 3항):
# 앞뒤 공백을 뺀 줄이 `<!--`로 시작해 `-->`로 끝나고, 그 사이(마지막 `-->` 앞부분)에
# `-->`가 다시 나타나지 않아야 한다. 두 번째 조건이 없으면 "<!-- a --> 본문 <!-- b -->"
# 같은 혼합 줄도 탐욕 매칭으로 통째로 제거돼, 주석 뒤에 몰래 붙인 본문까지 비교에서
# 빠져나간다(REQUEST review Turn 004 R1).
_archive_strip_comment_lines() {
  local line trimmed mid
  while IFS= read -r line; do
    trimmed="${line#"${line%%[![:space:]]*}"}"
    trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"
    if [[ "$trimmed" == "<!--"*"-->" ]]; then
      mid="${trimmed#<!--}"
      mid="${mid%-->}"
      if [[ "$mid" != *"-->"* ]]; then
        continue
      fi
    fi
    printf '%s\n' "$line"
  done
}

# _archive_blob_oid <repo_root> <rev> <path> — stdout = blob OID
#   rc 0 = 존재, 1 = **경로 부재**(정상적인 발견 실패), 2 = **git 실행 오류**
#
# 부재와 실행 오류를 분리하는 것이 이 helper 의 존재 이유다 (D9).
# `cat-file -e` 는 둘을 같은 nonzero 로 내므로 쓰지 않는다. 호출 전에 baseline·publish
# 커밋의 실재를 확인해 두므로, 여기서 남은 rc 1 은 "그 커밋에 그 경로가 없다" 로 읽어도
# 안전하다. 128 등 그 밖의 rc 는 오류이며 통과로 소거하지 않는다.
_archive_blob_oid() {
  local out rc
  out="$(git -C "$1" rev-parse --verify --quiet "${2}:${3}" 2>/dev/null)"; rc=$?
  if [[ "$rc" -eq 0 ]]; then printf '%s\n' "$out"; return 0; fi
  [[ "$rc" -eq 1 ]] && return 1
  return 2
}

# _archive_tree_entry_mode <repo_root> <rev> <path> — stdout = tree entry mode (예 100644)
#   rc 0 = 존재, 1 = **경로 부재**(정상적인 발견 실패), 2 = **git 실행 오류**
#
# **blob OID 비교만으로는 mode·type 변경을 잡지 못합니다.** git 은 같은 blob OID 를
# 서로 다른 mode 로 참조할 수 있어(`100644` 정규 파일 / `100755` 실행 비트 /
# `120000` symlink), 기준선과 같은 bytes 를 symlink entry 로 커밋하면 L1 은 허용
# 경로라 통과하고 L2 의 blob 비교도 통과합니다. 그러나 발행 트리에서는 그 경로가
# 더 이상 정규 파일이 아니어서 checkout 후 파일 해석이 달라집니다 — 표현 차이가
# 아니라 tree 수준의 내용 변화입니다 (final diff review Turn 002 F2).
#
# `ls-tree` 는 판정 전용이며 fail-closed 입니다. 출력이 비면 rc 1(부재)로, git 실패는
# rc 2 로 갈라 기존 rc 규약(부재 != 실행 오류)을 그대로 지킵니다. 첫 필드만 읽으므로
# 경로에 공백·탭이 있어도 mode 판정은 영향을 받지 않습니다.
_archive_tree_entry_mode() {
  local out rc
  out="$(git -C "$1" ls-tree --full-tree "$2" -- "$3" 2>/dev/null)" && rc=0 || rc=$?
  [[ "$rc" -eq 0 ]] || return 2
  [[ -n "$out" ]] || return 1
  printf '%s\n' "${out%% *}"
  return 0
}

# _archive_assert_regular_mode <repo_root> <rev> <path> — rc 0 = 정규 파일(100644)
#   rc 1 = 부재이거나 정규 파일이 아님(차단), 2 = git 실행 오류
# 차단 사유는 이 함수가 stderr 로 낸다 — 호출부가 rc 만 보고 blocked 를 세우면 된다.
_archive_assert_regular_mode() {
  local mode rc
  mode="$(_archive_tree_entry_mode "$1" "$2" "$3")" && rc=0 || rc=$?
  if [[ "$rc" -eq 2 ]]; then return 2; fi
  if [[ "$rc" -eq 1 ]]; then
    printf 'archive:   발행 후보에 %s 의 tree entry 가 없습니다\n' "$3" >&2
    return 1
  fi
  if [[ "$mode" != "100644" ]]; then
    printf 'archive:   %s 의 발행 tree entry mode 가 정규 파일이 아닙니다 (%s != 100644)\n' "$3" "$mode" >&2
    printf 'archive:     실행 비트(100755)·symlink(120000)·submodule(160000) 은 같은 blob 이어도 차단합니다\n' >&2
    return 1
  fi
  return 0
}

# _archive_cat_blob <repo_root> <blob_oid> <outfile> — rc 0 = 성공, 2 = git 실행 오류
# 내용을 **raw 파일로 먼저 받는다.** filter 를 파이프로 잇지 않는 이유는 아래 주석에 있다.
_archive_cat_blob() {
  git -C "$1" cat-file blob "$2" > "$3" 2>/dev/null || return 2
  return 0
}

# archive_publish_content_check <repo_root> <baseline_oid> <publish_oid>
#   발행 후보의 허용 경로 파일 **최종 내용**을 확인한다.
#   rc 0 = 통과, 1 = 내용 불일치 차단, 2 = 판정 불능 (git 실행 오류·허용 경로 목록 실패)
#
# **git 명령을 filter 에 파이프로 잇지 않는다.** `if ! git show ... | _archive_strip_owned;`
# 형태는 조건이 파이프라인의 **마지막** 명령 rc 만 보므로(pipefail 을 이 파일이 켜지 않는다)
# `git show` 실패가 filter 의 정상 종료로 소거된다. 기준선과 발행 후보에서 task-state 를
# 모두 읽지 못하면 빈 파일끼리 cmp 하여 검사가 통과할 수도 있다 — fail-open 이다.
# 그래서 blob OID 조회 → raw 파일 수신 → filter 를 각 단계 rc 를 확인하며 분리한다
# (spec/plan review Turn 004 F1).
#
# 경로 판정(archive_extra_commits_check)은 커밋의 출처를 구분하지 못하는 근사다.
# "허용 경로는 Step 4 가 결정적으로 덮어쓰므로 안전하다" 는 전제는 CURRENT_TASK.md 에는
# 참이지만(emit_current_task_baseline 이 완전 재작성) **task-state 에는 거짓**이다 —
# metadata_clear 는 3개 키만, Step 4 는 2개 키만 바꾸고 state_write_fields 는 나열하지
# 않은 행을 보존한다. Step 4 자체도 metadata_exists 조건부다.
# 그래서 여기서 최종 내용을 직접 본다.
archive_publish_content_check() {
  local root="$1" baseline="$2" publish="$3"
  local rel blocked=0 want got td rc=0 b_oid p_oid n_paths=0

  # 기준선·발행 후보가 실재하는 커밋인지 먼저 확인한다 — 이후 show 실패를 "파일 부재" 와 구분한다
  git -C "$root" rev-parse --verify --quiet "${baseline}^{commit}" >/dev/null 2>&1 || return 2
  git -C "$root" rev-parse --verify --quiet "${publish}^{commit}" >/dev/null 2>&1 || return 2

  # 목록을 **먼저 캡처하고 helper 의 rc 를 따로 본다** — 아래 `n_paths` 가드는 "빈 출력"
  # 만 막고 "일부 출력 후 실패" 를 놓친다. 한 경로만 출력하고 nonzero 로 끝나면 그 한
  # 경로만 검사하고 rc 0 을 낼 수 있어, 변조된 task-state 나 남은 active-fr 이 조용히
  # 검사에서 빠진다 (final diff review Turn 002 F3).
  #
  # **rc 는 1(내용 불일치) 이 아니라 2(판정 불능) 다.** 검사 목록을 만들 수 없다는 것은
  # 파일 내용에 대한 판정이 아니므로, rc 1 로 내면 호출부가 content 차단으로 해석해
  # "파일을 baseline 상태로 되돌리십시오" 라는 잘못된 절차를 낸다 — 되돌려도 해결되지
  # 않는다. 같은 실패를 L1(archive_extra_commits_check)도 rc 2 로 내므로 두 층의 처리가
  # 일치한다 (final diff review Turn 004 F6).
  local paths_out paths_rc
  paths_out="$(lifecycle_metadata_paths)" && paths_rc=0 || paths_rc=$?
  if [[ "$paths_rc" -ne 0 ]]; then
    printf 'archive:   허용 경로 목록 생성이 실패했습니다 (lifecycle_metadata_paths rc %s) — 부분 출력도 신뢰하지 않습니다\n' "$paths_rc" >&2
    return 2
  fi

  td="$(mktemp -d)" || { echo "archive_publish_content_check: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 2; }
  [[ -n "$td" && -d "$td" ]] || { echo "archive_publish_content_check: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; return 2; }
  _ARCHIVE_TMPS+=("$td")  # 도중에 끊기면 archive.sh 의 EXIT trap 이 지웁니다

  # 이 함수 안의 `rm -rf "$td"` 정리 지점들에는 빈 값 방어를 따로 붙이지 않습니다 —
  # 생성 가드가 여기 한 곳이고 모든 정리가 같은 함수 안이므로, 가드를 통과하지 않고
  # 정리에 도달하는 경로가 없습니다.

  # **허용 경로 목록을 순회한다** — 목록이 구동원이다.
  # 대응 규칙이 없는 경로를 만나면 fail-closed 로 막는다. 그러지 않으면 목록에 항목을
  # 더했을 때 그 경로가 검사 없이 조용히 통과한다.
  #
  # `lifecycle_metadata_paths` 가 빈 출력이나 실패를 내는 경우도 여기서 함께 막는다.
  # 명령 치환(`$(lifecycle_metadata_paths)`) 은 그 함수의 rc 를 소거하므로, "목록 생성
  # 실패" 와 "검사할 경로가 원래 없음" 을 여기서는 구분할 수 없다. 하지만 한 건도
  # 처리하지 못했다면 이 함수는 아무것도 검사하지 못한 채 rc 0 을 내게 되어, "검사
  # 규칙이 없는 경로는 fail-closed" 라는 위 원칙과 정면으로 어긋난다. 그래서 처리
  # 건수를 세어 0 건이면 차단한다 (spec/plan review Turn 004 Finding I1).
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    n_paths=$((n_paths + 1))
    case "$rel" in

      CURRENT_TASK.md)
        # **주석 줄 제외 비교다.** `emit_current_task_baseline` 에 안내 주석(Status·
        # Source FR)을 추가하면서, 구 baseline(주석 없음)으로 이미 promote 된 진행
        # 중 브랜치가 이 게이트에서 막히지 않도록 주석 줄만 비교에서 제외한다
        # (mirror-comments-lost-in-promote-baseline REQUEST — 2026-09-24 batch 준비
        # 사용자 확정 결정). 주석 아닌 줄은 여전히 byte 단위로 비교한다 — fail-closed
        # 원칙은 유지된다.
        #
        # raw 파일로 먼저 받고 각 단계 rc 를 확인한다(task-state 케이스와 동일 이유) —
        # `git show ... | filter` 형태로 파이프를 이으면 pipefail 미설정 상태에서
        # git 실패가 filter 의 정상 종료로 소거된다.
        #
        # 이 호출은 emit_current_task_baseline 이 **정적 heredoc** 이라는 전제에 기대고
        # 있다 — $root 를 인자로 넘기지 않는다. 이후 이 함수가 repo 상태를 읽도록 바뀌면
        # 기대값이 호출자의 cwd 를 따라가는 잠재 결함이 되므로, 그때는 $root 기준으로
        # 다시 설계해야 한다 (Minor M4).
        #
        # **이전 초기본도 통과시킨다.** 2026-11-13 에 초기본을 배포 템플릿과 같게 바꿨다.
        # 그 전 초기본(`## Request` 링크·`## Branch / Worktree` 의 `main`·`## Output Files` 절)으로
        # 쓰인 발행 후보를 막지 않도록, 현재 초기본과 다르면 `emit_current_task_baseline_legacy` 와
        # 한 번 더 비교한다. 두 기대값 모두 정적 heredoc 이므로 위 「$root 를 넘기지 않는다」 전제가
        # 그대로 성립한다.
        emit_current_task_baseline > "$td/want.raw" || { rm -rf "$td"; return 2; }
        emit_current_task_baseline_legacy > "$td/legacy.raw" || { rm -rf "$td"; return 2; }
        p_oid="$(_archive_blob_oid "$root" "$publish" "$rel")"; rc=$?
        if [[ "$rc" -eq 2 ]]; then rm -rf "$td"; return 2; fi
        if [[ "$rc" -eq 1 ]]; then
          printf 'archive:   발행 후보에 %s 가 없습니다\n' "$rel" >&2
          blocked=1
        else
          # blob 이 같아도 mode 가 다를 수 있다 — tree entry mode 를 따로 본다 (F2)
          _archive_assert_regular_mode "$root" "$publish" "$rel"; rc=$?
          if [[ "$rc" -eq 2 ]]; then rm -rf "$td"; return 2; fi
          if [[ "$rc" -ne 0 ]]; then
            blocked=1
          else
            _archive_cat_blob "$root" "$p_oid" "$td/pub.raw" || { rm -rf "$td"; return 2; }
            if ! _archive_regular_text "$td/want.raw"; then
              printf 'archive:   baseline 생성 결과가 정규 텍스트가 아닙니다 — 대조할 수 없습니다 (emit_current_task_baseline 결함 의심)\n' >&2
              rm -rf "$td"; return 2
            fi
            if ! _archive_regular_text "$td/pub.raw"; then
              printf 'archive:   발행 후보의 %s 가 정규 텍스트가 아닙니다 (빈 파일·NUL 포함·LF 미종단)\n' "$rel" >&2
              blocked=1
            else
              _archive_strip_comment_lines < "$td/want.raw" > "$td/want" || { rm -rf "$td"; return 2; }
              _archive_strip_comment_lines < "$td/pub.raw" > "$td/pub" || { rm -rf "$td"; return 2; }
              _archive_strip_comment_lines < "$td/legacy.raw" > "$td/legacy" || { rm -rf "$td"; return 2; }
              if ! cmp -s "$td/want" "$td/pub" && ! cmp -s "$td/legacy" "$td/pub"; then
                printf 'archive:   %s 가 baseline 상태가 아닙니다 (주석 줄 제외 비교)\n' "$rel" >&2
                diff "$td/want" "$td/pub" 2>/dev/null | sed 's/^/archive:     /' >&2
                blocked=1
              fi
            fi
          fi
        fi
        ;;

      */active-fr)
        # 부재(rc 1)는 정상이고 존재(rc 0)는 차단이며, 실행 오류(rc 2)는 통과가 아니다.
        _archive_blob_oid "$root" "$publish" "$rel" >/dev/null; rc=$?
        case "$rc" in
          0)
            printf 'archive:   legacy %s 가 발행 후보에 남아 있습니다\n' "$rel" >&2
            blocked=1
            ;;
          1) : ;;
          *) rm -rf "$td"; return 2 ;;
        esac
        ;;

      */task-state)
        # 소유 키 행을 제거한 결과를 파일로 만들어 cmp 로 byte 비교한다.
        # 단계마다 rc 를 확인한다 — 파이프 한 줄로 줄이면 git 실패가 소거된다.
        b_oid="$(_archive_blob_oid "$root" "$baseline" "$rel")"; rc=$?
        if [[ "$rc" -eq 2 ]]; then rm -rf "$td"; return 2; fi
        if [[ "$rc" -eq 1 ]]; then
          printf 'archive:   기준선 커밋에 %s 가 없습니다 — 대조할 수 없습니다\n' "$rel" >&2
          blocked=1
          continue
        fi
        p_oid="$(_archive_blob_oid "$root" "$publish" "$rel")"; rc=$?
        if [[ "$rc" -eq 2 ]]; then rm -rf "$td"; return 2; fi
        if [[ "$rc" -eq 1 ]]; then
          printf 'archive:   발행 후보에 %s 가 없습니다\n' "$rel" >&2
          blocked=1
          continue
        fi
        # blob 이 같아도 mode 가 다를 수 있다 — tree entry mode 를 따로 본다 (F2)
        _archive_assert_regular_mode "$root" "$publish" "$rel"; rc=$?
        if [[ "$rc" -eq 2 ]]; then rm -rf "$td"; return 2; fi
        if [[ "$rc" -ne 0 ]]; then blocked=1; continue; fi
        _archive_cat_blob "$root" "$b_oid" "$td/base.raw" || { rm -rf "$td"; return 2; }
        _archive_cat_blob "$root" "$p_oid" "$td/pub.raw" || { rm -rf "$td"; return 2; }
        # 행 필터에 넣기 전 종단 상태를 검증한다 — 마지막 LF 없는 행은 필터가 버린다
        if ! _archive_regular_text "$td/base.raw"; then
          printf 'archive:   기준선의 %s 가 정규 텍스트가 아닙니다 (빈 파일·NUL 포함·LF 미종단) — 대조할 수 없습니다\n' "$rel" >&2
          blocked=1
          continue
        fi
        if ! _archive_regular_text "$td/pub.raw"; then
          printf 'archive:   발행 후보의 %s 가 정규 텍스트가 아닙니다 (빈 파일·NUL 포함·LF 미종단)\n' "$rel" >&2
          printf 'archive:     행 단위 비교가 마지막 행을 놓치므로 통과시키지 않습니다\n' >&2
          blocked=1
          continue
        fi
        _archive_strip_owned < "$td/base.raw" > "$td/base" || { rm -rf "$td"; return 2; }
        _archive_strip_owned < "$td/pub.raw" > "$td/pub" || { rm -rf "$td"; return 2; }
        if ! cmp -s "$td/base" "$td/pub"; then
          printf 'archive:   %s 가 archive 소유 키 밖에서 달라졌습니다\n' "$rel" >&2
          printf 'archive:     소유 키: %s\n' "$(lifecycle_owned_state_keys)" >&2
          diff "$td/base" "$td/pub" 2>/dev/null | sed 's/^/archive:     /' >&2
          blocked=1
        fi
        ;;

      */stage_metrics.tsv)
        # append-only 불변식 — 기준선(baseline) 내용은 발행 후보(publish) 내용의
        # 접두(prefix)여야 한다(기존 바이트는 손대지 않고 뒤에만 추가). task-state 의
        # "소유 키만 바뀜" 검사도, CURRENT_TASK.md 의 "완전히 같음" 검사도 이 파일에는
        # 맞지 않는다 — 이 파일은 매 라운드 새 행이 늘어나는 것이 정상이기 때문이다.
        #
        # F7(spec/plan review Turn 004 신규) — baseline 부재는 "접두 비교를 생략"하는
        # 조건일 뿐, "mode 검사를 생략"하는 조건이 아니다. 최초 회차(baseline 에 이
        # 파일이 없음)에서도 발행 후보가 symlink·실행 파일이면 차단해야 한다.
        b_oid="$(_archive_blob_oid "$root" "$baseline" "$rel")"; rc=$?
        if [[ "$rc" -eq 2 ]]; then rm -rf "$td"; return 2; fi
        _sm_base_missing=0
        [[ "$rc" -eq 1 ]] && _sm_base_missing=1
        p_oid="$(_archive_blob_oid "$root" "$publish" "$rel")"; rc=$?
        if [[ "$rc" -eq 2 ]]; then rm -rf "$td"; return 2; fi
        if [[ "$rc" -eq 1 ]]; then
          if [[ "$_sm_base_missing" -eq 0 ]]; then
            printf 'archive:   %s 가 발행 후보에서 사라졌습니다(append-only 로그는 삭제될 수 없습니다)\n' "$rel" >&2
            blocked=1
          fi
          # baseline 도 publish 도 없음 — 로그가 아직 한 번도 안 남은 best-effort
          # 상태다. 검사할 것이 없으므로 통과.
          continue
        fi
        # 발행 후보에 파일이 있으면 baseline 유무와 무관하게 mode 를 검사한다(F7).
        _archive_assert_regular_mode "$root" "$publish" "$rel"; rc=$?
        if [[ "$rc" -eq 2 ]]; then rm -rf "$td"; return 2; fi
        if [[ "$rc" -ne 0 ]]; then blocked=1; continue; fi
        if [[ "$_sm_base_missing" -eq 1 ]]; then
          # 기준선에 없음(최초 로그) — 접두 비교할 불변식이 없으므로 통과.
          continue
        fi
        _archive_cat_blob "$root" "$b_oid" "$td/sm_base.raw" || { rm -rf "$td"; return 2; }
        _archive_cat_blob "$root" "$p_oid" "$td/sm_pub.raw" || { rm -rf "$td"; return 2; }
        _sm_base_bytes="$(wc -c < "$td/sm_base.raw" | tr -d ' ')"
        if ! head -c "$_sm_base_bytes" "$td/sm_pub.raw" | cmp -s - "$td/sm_base.raw"; then
          printf 'archive:   %s 가 append-only 불변식을 위반했습니다(기존 내용이 바뀌거나 삭제됨)\n' "$rel" >&2
          blocked=1
        fi
        ;;

      *)
        printf 'archive:   허용 경로 %s 에 대응하는 검사 규칙이 없습니다 — 안전하게 중단합니다\n' "$rel" >&2
        printf 'archive:     lifecycle_metadata_paths 에 항목을 더했다면 이 함수에 규칙도 함께 더하십시오\n' >&2
        blocked=1
        ;;

    esac
  done <<EOF
$paths_out
EOF

  if [[ "$n_paths" -eq 0 ]]; then
    printf 'archive:   검사할 허용 경로 목록을 얻지 못했습니다 (lifecycle_metadata_paths 빈 출력 또는 실패)\n' >&2
    blocked=1
  fi

  rm -rf "$td"
  [[ "$blocked" -eq 0 ]] || return 1
  return 0
}

# archive_block_notice <fr_ref> <repo_root> [kind]
#   차단 시 공통 안내. 무엇이 막혔는지(개별 사유)는 호출 전에 각 판정 helper 가 이미
#   stderr 로 냈다. 여기서는 "그래서 무엇을 해야 하는가" 만 낸다.
#
#   kind = commit  (기본) 얹힌 커밋을 특정했다(L1 차단) — 복구 절차는 fr 브랜치에서
#                  다시 만들고 diff review 후 기본 브랜치를 merge 이전으로 되돌리는 것
#        = unknown        판정 자체가 불가능했다 (git 실행 오류, 기대 밖 커밋 그래프)
#        = content        허용 경로 파일의 내용이 baseline 이 아니다(L2 차단) — 커밋의
#                  출처 문제가 아니므로 기본 브랜치를 되돌릴 필요가 없고, 그 파일을
#                  baseline 으로 되돌린 뒤 재실행하는 것이 복구 절차다 (Task 5 리뷰 조치 2)
#
# **사전 발행 실패 경로는 모두 이 함수를 지난다.** 안전하게 막힌 경우에도 사용자는
# 발행 여부·변경 보존 여부·다음 조치를 알아야 한다. 안전장치의 결과가 사용자에게
# 보이지 않으면 그 자리가 그대로 공백이 된다 (Turn 004 F5).
#
# 문구는 **특정 커밋의 존재에 의존하지 않는다.** git 오류로 막힌 경우에는 "위 커밋" 이
# 없을 수 있으므로 kind 에 따라 다르게 쓴다.
#
# **"보존" 의 의미와 "현재 이력 상태" 를 분리해서 쓴다** (Turn 006 F2). 이 함수는 merge 를
# 만든 뒤의 L1 오류에서도, Step 4 가 metadata 커밋을 만든 뒤의 후행 검증 오류에서도
# 호출된다. 그러므로 "기본 브랜치의 커밋을 아무것도 바꾸지 않았다" 는 문구는 **거짓**이다 —
# 이번 실행이 이미 HEAD 를 전진시켰을 수 있다. 보존이 뜻하는 것은 "차단 처리에서
# reset·rewrite·삭제를 하지 않았다" 이며, 실행 전 상태로 되돌아갔다는 뜻이 아니다.
# 현재 이력은 사용자가 상태 확인 명령으로 직접 보게 한다.
#
# 명령은 **실행 위치에 결속**한다. FR promote-advice-not-target-bound 가 기록한 결함을
# 반복하지 않는다 — 위치를 지정하지 않은 안내는 사용자가 다른 워킹트리에서 실행해
# 엉뚱한 대상을 바꾸게 만든다.
# archive_record_added <root> <fr_ref> <slug> <기본 브랜치> — fr 브랜치에 기록 커밋(REQUEST 보관본 추가)이 있는지 본다.
#   rc 0 있음 / 1 없음(이 작업의 커밋이 REQUEST.md 를 바꿈 — 보관할 내용이 있다) / 3 없음(REQUEST.md 를 바꾸지 않아 보관할
#   내용이 없다) / 2 판정 불가(기준 이력 없음·git 실패). rc 0·1·3 이면 판정에 쓴 기준 커밋을 stdout 으로 낸다.
#   멈춤은 rc 1 만이다 — 기록 없이 발행해 기본 브랜치에 남는 것은 이 작업이 쓴 REQUEST.md 이고, 바꾸지 않은 템플릿의 보관본을
#   만들게 하지 않는다. rc 3 은 호출부가 경고만 낸다.
#   archive.sh Step 2 와 rd publish request 가 같이 쓴다(FR archive-missing-record-commit-warn-only).
#   범위는 이 작업의 착수 커밋(dup_start_commit) 앞부터 fr 끝까지의 first-parent 커밋이다. 그래서 발행 뒤 더한 커밋만 다시
#   발행할 때도 앞서 발행한 기록 커밋을 센다(FR publish-followup-record-commit-rejected). 착수 커밋을 못 구하면 기본 브랜치와의
#   병합 기준부터 본다. 병합 커밋의 변경은 세지 않는다(--diff-merges=off) — fr 에 기본 브랜치를 합쳐도 다른 작업의 보관본이
#   이 작업의 기록으로 세어지지 않는다. 출력을 변수에 모은 뒤 끝까지 소비하는 grep 으로 판정한다(grep -q 의 SIGPIPE 회피).
archive_record_added() {
  local root="$1" fr_ref="$2" slug="$3" def="${4:-}" s="" from="" added touched
  declare -F dup_start_commit >/dev/null 2>&1 || source "$(dirname "${BASH_SOURCE[0]}")/_dup_guard.sh" >/dev/null 2>&1 || true
  if declare -F dup_start_commit >/dev/null 2>&1; then
    s="$(dup_start_commit "$root" "$slug" 2>/dev/null)" || s=""
  fi
  if [[ -n "$s" ]]; then
    from="$(git -C "$root" rev-parse -q --verify "${s}^1" 2>/dev/null)" || from=""
  fi
  if [[ -z "$from" && -n "$def" ]]; then
    from="$(git -C "$root" merge-base "$def" "$fr_ref" 2>/dev/null)" || from=""
  fi
  [[ -n "$from" ]] || return 2
  added="$(git -C "$root" log --first-parent --diff-merges=off --diff-filter=A --name-only --pretty=format: "${from}..${fr_ref}" 2>/dev/null)" || return 2
  touched="$(git -C "$root" log --first-parent --diff-merges=off --format=%H "${from}..${fr_ref}" -- REQUEST.md 2>/dev/null)" || return 2
  printf '%s\n' "$from"
  if grep -E '^rd-workflow-workspace/backlog/request-archive/[^/]+\.md$' <<<"$added" | grep -v '/README\.md$' >/dev/null; then
    return 0
  fi
  [[ -n "$touched" ]] && return 1
  return 3
}

# archive_record_missing_guide <줄 머리> <작업 worktree|빈 값> <slug> <기준 커밋> — 기록 커밋이 없을 때 할 일을 stdout 으로 낸다.
#   순서는 WORKFLOW.md 「REQUEST 아카이브」 와 PUBLISH.md 「seal 직후 — 묻지 않고 하는 단계」 의 기록 커밋이다.
archive_record_missing_guide() {
  local p="$1" wt="$2" slug="$3" from="$4" ts
  ts="$(date +%Y-%m-%d-%H%M)"
  printf '%s  기록 없이 발행하면 기본 브랜치에 이 작업의 REQUEST.md 가 남고 Source FR 이 done 이 되지 않습니다.\n' "$p"
  printf '%s  작업 worktree(%s 를 체크아웃한 곳)에서 기록 커밋을 만든 뒤 다시 실행하십시오(절차: rd-workflow/docs/flows/WORKFLOW.md 「REQUEST 아카이브」):\n' "$p" "fr/$slug"
  [[ -z "$wt" ]] || printf '%s    cd "%s"\n' "$p" "$wt"
  printf '%s    1. REQUEST 보관: cp REQUEST.md rd-workflow-workspace/backlog/request-archive/%s-%s.md\n' "$p" "$ts" "$slug"
  printf '%s       그다음 REQUEST.md 를 빈 템플릿으로 되돌립니다(착수 전 내용: git checkout %s -- REQUEST.md)\n' "$p" "${from:0:9}"
  printf '%s    2. FR done(Source FR 이 - 가 아닐 때): bash rd-workflow/scripts/rd task fr-done\n' "$p"
  printf '%s    3. 완료 보고(workflow.json 의 auto_completion_report): rd-workflow-workspace/reports/completions/%s-%s.md\n' "$p" "$ts" "$slug"
  printf '%s    4. 바뀐 파일을 한 커밋으로 커밋합니다: git add -A && git commit -m "docs: %s 기록"\n' "$p" "$slug"
}

# 기록 커밋이 되돌린 REQUEST.md 검사 — archive.sh Step 2b, rd publish request, fr_do/grant_check.sh 가 같이 쓴다
#   (FR record-commit-empties-request-md, archive-request-reset-custom-template). 허가 전 검사와 발행 때 검사가 갈리지 않게 한 곳에 둔다.
# rd_request_verdict <root> <blob> — REQUEST.md 내용 판정을 stdout 으로: blank(공백뿐) / empty(빈 템플릿) / content(보존할 내용) / unknown.
#   판정 함수는 _task_common.sh 에 있고, 부르는 쪽이 그 파일을 source 하지 않았을 수 있으므로 하위 셸에서 읽는다(부작용 격리).
rd_request_verdict() {
  local root="$1" body v
  body="$(git -C "$root" cat-file blob "$2" 2>/dev/null)" || { echo unknown; return 0; }
  [[ "$body" =~ [^[:space:]] ]] || { echo blank; return 0; }
  v="$( project_root="$root"; source "$(dirname "${BASH_SOURCE[0]}")/../_task_common.sh" >/dev/null 2>&1 || exit 0
        declare -F _task_request_is_empty_template >/dev/null || exit 0
        if _task_request_is_empty_template <(printf '%s\n' "$body"); then echo empty; else echo content; fi )" || v=""
  echo "${v:-unknown}"
}

# rd_request_same_text <root> <blob> <blob> — 줄 끝 공백과 파일 끝 줄바꿈만 다르면 rc 0. 읽지 못하면 rc 1(다름으로 본다).
rd_request_same_text() {
  local a b
  a="$(git -C "$1" cat-file blob "$2" 2>/dev/null)" || return 1
  b="$(git -C "$1" cat-file blob "$3" 2>/dev/null)" || return 1
  a="$(LC_ALL=C sed 's/[[:space:]]*$//' <<<"$a")"; b="$(LC_ALL=C sed 's/[[:space:]]*$//' <<<"$b")"
  [[ "$a" == "$b" ]]
}

# rd_request_archived <root> <발행 대상 커밋> <기준 커밋> — 그 구간에 더한 REQUEST 보관본 경로를 한 줄씩 낸다.
rd_request_archived() {
  git -C "$1" diff --name-only --diff-filter=A "$3" "$2" -- 'rd-workflow-workspace/backlog/request-archive/' 2>/dev/null \
    | grep -E '^rd-workflow-workspace/backlog/request-archive/[^/]+\.md$' | grep -v '/README\.md$' || true
}

# rd_request_reset_check <root> <발행 대상 커밋> <기준 커밋(없으면 빈 값)> — stdout: pass / blank / content / unknown.
#   - 기준 커밋과 같으면(줄 끝 공백·끝 줄바꿈 차이는 무시) pass. 기본 브랜치에 이미 있던 상태는 이 작업이 만든 것이 아니고,
#     프로젝트가 고친 템플릿을 그대로 되돌린 경우도 여기서 통과한다.
#   - 비어 있으면(공백뿐 포함) blank.
#   - 구간에 보관본 추가가 있는데(기록 커밋을 했는데) 보존할 내용이 남아 있으면 content. 보관본이 없으면 pass.
rd_request_reset_check() {
  local root="$1" tip="$2" base="$3" tip_oid base_oid="" v
  tip_oid="$(git -C "$root" rev-parse -q --verify "${tip}:REQUEST.md" 2>/dev/null)" || { echo pass; return 0; }
  if [[ -n "$base" ]]; then
    base_oid="$(git -C "$root" rev-parse -q --verify "${base}:REQUEST.md" 2>/dev/null)" || base_oid=""
  fi
  if [[ -n "$base_oid" ]]; then
    if [[ "$tip_oid" == "$base_oid" ]] || rd_request_same_text "$root" "$tip_oid" "$base_oid"; then echo pass; return 0; fi
  fi
  v="$(rd_request_verdict "$root" "$tip_oid")"
  case "$v" in
    empty) v=pass ;;
    content) [[ -n "$base" && -n "$(rd_request_archived "$root" "$tip" "$base")" ]] || v=pass ;;
  esac
  echo "$v"
}

# rd_request_reset_reason <blank|content> — 멈춘 사유 한 줄.
rd_request_reset_reason() {
  if [[ "$1" == blank ]]; then printf 'REQUEST.md 가 비어 있습니다\n'
  else printf 'REQUEST.md 가 빈 템플릿이 아닙니다. 기록 커밋으로 보관본을 만들었는데 내용이 남아 있습니다\n'; fi
}

# rd_request_reset_guide <줄 머리> <root> <발행 대상 커밋> <기준 커밋> <고칠 위치> <커밋 뒤 할 일>
#   보관본, 기준 커밋과 다른 줄(10줄까지), 고치는 법을 stdout 으로 낸다.
#   기준 커밋의 파일로 되돌리면 이 검사를 통과하므로, 그 파일이 비어 있지 않으면 되돌리는 명령을 안내한다. 고친 템플릿은 빈
#   템플릿인지 판정할 수 없어 확인하라는 말을 붙인다. checkout 은 원본을 읽지 못하면 파일을 바꾸지 않는다
#   (`git show … > REQUEST.md` 는 실패해도 파일을 먼저 비운다).
rd_request_reset_guide() {
  local p="$1" root="$2" tip="$3" base="$4" where="$5" next="$6" base_oid="" bv="" bs="" added="" note=""
  if [[ -n "$base" ]]; then
    base_oid="$(git -C "$root" rev-parse -q --verify "${base}:REQUEST.md" 2>/dev/null)" || base_oid=""
    bs="$(git -C "$root" rev-parse --short "$base" 2>/dev/null)" || bs="$base"
    added="$(rd_request_archived "$root" "$tip" "$base")"
  fi
  [[ -z "$base_oid" ]] || bv="$(rd_request_verdict "$root" "$base_oid")"
  printf '%s  기록 커밋은 REQUEST.md 를 보관본으로 복사한 뒤 빈 템플릿으로 되돌립니다. 되돌린 결과가 빈 템플릿이 아닙니다.\n' "$p"
  if [[ -n "$added" ]]; then
    printf '%s  이번 발행의 보관본:\n' "$p"
    awk -v p="$p" 'NR<=10 { print p "    " $0 } END { if (NR>10) print p "    … 외 " NR-10 "개" }' <<<"$added"
  fi
  if [[ -n "$base_oid" ]]; then
    printf '%s  기준 커밋(%s)의 REQUEST.md 와 다른 줄(- 기준, + 지금):\n' "$p" "$bs"
    { git -C "$root" diff --no-color --no-ext-diff --no-textconv --ignore-space-at-eol -U0 "$base_oid" "${tip}:REQUEST.md" 2>/dev/null || true; } \
      | awk -v p="$p" '/^@@/ { h=1; next } !h || /^\\/ { next } { n++; if (n<=10) print p "    " $0 } END { if (n>10) print p "    … 외 " n-10 "줄" }'
  fi
  case "$bv" in
    ''|blank)
      printf '%s  고치는 법: REQUEST.md 를 rd-workflow 배포본의 빈 템플릿으로 되돌려 커밋한 뒤 %s (기준 커밋에 되돌릴 REQUEST.md 가 없어 명령을 안내하지 않습니다).\n' "$p" "$next"
      return 0 ;;
    empty) ;;
    *) note=" 기준 커밋의 REQUEST.md 는 배포본 템플릿과 다릅니다 — 프로젝트가 고쳐 쓴 빈 템플릿이 맞는지 git show ${bs}:REQUEST.md 로 확인한 뒤 되돌리십시오." ;;
  esac
  printf '%s  고치는 법: %s에서 git checkout %s -- REQUEST.md 로 착수 때의 빈 템플릿을 되돌리고, git commit -m "fix: 기록 커밋의 REQUEST.md 를 빈 템플릿으로 되돌림" -- REQUEST.md 로 커밋한 뒤 %s.%s\n' \
    "$p" "$where" "$bs" "$next" "$note"
}

archive_block_notice() {
  local fr_ref="$1" root="$2" kind="${3:-commit}"
  printf 'archive: tag 와 push 를 실행하지 않았습니다 — 리뷰를 거치지 않은 내용이 발행될 수 있습니다\n' >&2
  if [[ "$kind" == "unknown" ]]; then
    printf 'archive:   무엇이 얹혔는지 판정할 수 없었습니다 — 통과시키지 않고 막았습니다\n' >&2
    # unknown 갈래에는 "위에 보고된 변경" 이 없다 — 판정 자체가 불가능했으므로 특정할
    # 수 있는 대상이 없다. "위에 보고된 변경을 그대로 보존했다" 는 존재하지 않는
    # 것을 보존했다는 자기모순 문장이 되므로(final review Minor M2), 보존의 대상을
    # "차단 처리" 로 좁혀 쓴다. 보존의 의미(reset·rewrite·삭제를 하지 않았다)는
    # 그대로 유지한다.
    printf 'archive:   차단 처리가 이력을 **그대로 보존**했습니다 — reset·rewrite·삭제를 하지 않았습니다\n' >&2
  else
    # 보존의 의미: 차단 처리가 이력을 건드리지 않았다. 실행 전 상태라는 뜻이 아니다.
    printf 'archive:   위에 보고된 변경을 **그대로 보존**했습니다 — reset·rewrite·삭제를 하지 않았습니다\n' >&2
  fi
  printf 'archive:   단, 이번 실행이 만든 merge·metadata 커밋은 이력에 남아 있을 수 있습니다\n' >&2
  printf 'archive:     아래 상태 확인 명령으로 현재 이력을 직접 확인하십시오\n' >&2
  printf 'archive:   fr 브랜치: %s\n' "$fr_ref" >&2
  printf 'archive:   복구 절차 —\n' >&2
  if [[ "$kind" == "content" ]]; then
    # L2(내용 검증) 차단 전용 절차. "얹힌 커밋" 차단과 원인이 다르다 — 문제는 커밋의
    # 출처가 아니라 발행 후보에 남은 **허용 경로 파일의 내용**이므로, "기본 브랜치를
    # merge 이전으로 되돌리라" 는 지시는 원인과 무관한 훨씬 무거운 절차로 사용자를
    # 잘못 유도한다 (Task 5 리뷰 조치 2).
    printf 'archive:     0) 되돌리기 전에 — 위에 보고된 값이 실제로 리뷰가 필요한 변경인지 먼저 확인하십시오\n' >&2
    printf 'archive:     1) 위에 보고된 파일을 baseline 상태로 되돌리고 (CURRENT_TASK.md 는 대기 중 초기 상태, task-state 는 owned 키를 제외한 나머지가 baseline 과 일치해야 합니다)\n' >&2
    printf 'archive:     2) archive 를 다시 실행하십시오 — 기본 브랜치를 merge 이전으로 되돌릴 필요는 없습니다\n' >&2
  elif [[ "$kind" == "unknown" ]]; then
    # unknown 갈래는 "무엇이 얹혔는지 모르는" 상태이므로 "그 변경을 다시 만들라" 는
    # 지시가 성립하지 않는다(final review Minor M2). 먼저 아래 상태 확인 명령으로
    # 현재 이력을 파악하는 것을 첫 단계로 두고, 이후 절차는 commit 갈래와 같다.
    printf 'archive:     1) 아래 상태 확인 명령으로 지금 이력에 무엇이 있는지 먼저 확인하고\n' >&2
    printf 'archive:     2) 확인된 변경을 %s 에서 다시 만들고\n' "$fr_ref" >&2
    printf 'archive:     3) diff review 를 거친 뒤\n' >&2
    printf 'archive:     4) 기본 브랜치를 merge 이전으로 되돌리고 archive 를 다시 실행하십시오\n' >&2
  else
    printf 'archive:     1) 그 변경을 %s 에서 다시 만들고\n' "$fr_ref" >&2
    printf 'archive:     2) diff review 를 거친 뒤\n' >&2
    printf 'archive:     3) 기본 브랜치를 merge 이전으로 되돌리고 archive 를 다시 실행하십시오\n' >&2
    # 3) 은 선택적 정리가 아니라 **필수**입니다 — 되돌리지 않고 fr 브랜치에서만 고쳐
    # 재실행하면, 다음 merge 가 이 커밋을 기준선 밑으로 묻어 이번 검사가 그 커밋을
    # 다시는 보지 못합니다 (final review Important I1 — `Risks` 절 참고).
    printf 'archive:     3) 을 건너뛰면 다음 실행이 이 커밋을 다시 검사하지 못할 수 있습니다\n' >&2
  fi
  printf 'archive:   현재 상태 확인: (cd %s && git log --oneline --first-parent -10)\n' "$root" >&2
}

# metadata_clear: fr-branch=null, worktree-path=null, source-fr=-, base-commit=null,
# review-session=null reset + created-at 줄 제거 (파일 삭제 아님)
# legacy active-fr 파일이 잔존하면 함께 삭제 (merge 후 main에 남는 legacy 잔재 정리).
#
# **이 함수가 fr 관련 task-state 필드 reset 의 단일 출처입니다** (change spec §5.3).
# base-commit(작업 시작 커밋 OID)과 review-session(final diff review 세션 포인터)은 그
# 작업에만 의미가 있는 값이라, 여기서 되돌리지 않으면 다음 작업으로 stale 하게 넘어갑니다 —
# 다음 세션의 리뷰 base 가 지난 작업의 시작 커밋으로 잡히고, 발행 게이트가 지난 작업의
# seal 마커를 가리키게 됩니다. 미설정 sentinel 은 `null` 입니다
# (state_init_defaults 와 같은 표기 — 빈 값·`-` 를 쓰면 판정이 갈라집니다).
metadata_clear() {
  state_file_exists || return 0
  state_write_fields "fr-branch=null" "worktree-path=null" "source-fr=-" \
    "base-commit=null" "review-session=null"
  # created-at·target-branch 줄 제거 (fr 비활성 시 부재 계약. target-branch 가 남으면 그 체크아웃이 루프 작업으로 판정된다)
  local tmp
  tmp="$(mktemp "$(dirname "$TASK_STATE_PATH")/.task-state.XXXXXX")" || { echo "metadata_clear: 임시 파일 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  [[ -n "$tmp" && -f "$tmp" ]] || { echo "metadata_clear: 임시 파일 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  awk -F'=' '$1!="created-at" && $1!="target-branch"' "$TASK_STATE_PATH" > "$tmp" && mv "$tmp" "$TASK_STATE_PATH"
  # legacy active-fr 잔재 정리 (archive cleanup 커밋에 자연 포함)
  local _legacy_afr="${project_root:-$PWD}/rd-workflow-workspace/.lifecycle/active-fr"
  [[ -f "$_legacy_afr" ]] && rm -f "$_legacy_afr"
  return 0
}

# index_row_ncol: stdin 한 줄(FUTURE_REQUESTS.md 표 줄) 의 컬럼 수를 stdout 에 낸다.
#   GFM 과 같게 **이스케이프되지 않은 `|` 로만** 센다 — 셀 본문의 `\|` 는 구분자가 아니고
#   `\\|` 는 「본문 역슬래시 + 구분자」다. `/fr add` 규약(claude_skills/fr/add.md) 이 요약의 `|` 를
#   `\|` 로 쓰게 하므로, 이 규칙 없이 세면 정상 등록 커밋을 비등록으로 오판해 시작 계약의
#   자동 채택이 막힌다.
#   **lifecycle/merge_fr_index.sh 의 xsplit() 과 같은 계약이다** — 한쪽만 고치면 등록 커밋 판정과
#   인덱스 병합이 갈린다. 양쪽에 계약 테스트가 있다(test_lifecycle.sh / test_merge_fr_index.sh).
index_row_ncol() {
  awk '{ n = 1; L = length($0); for (i = 1; i <= L; i++) { c = substr($0, i, 1); if (c == "\\" && i < L) { i++; continue } if (c == "|") n++ } print n }'
}

# index_title_field <file|->: FUTURE_REQUESTS.md 표의 헤더에서 `제목` 칸의 필드 번호를 stdout 에 낸다.
#   셀 하나가 정확히 `제목`(앞뒤 공백 제거) 인 첫 `|` 행이 헤더다. 셀 본문의 `\|` 는 \001 로 치환한 뒤
#   `|` 로 나눈 필드 번호(맨 앞 `|` 앞의 빈 필드가 1번)이며, check_fr_index_detail_consistency.sh 와 같은 방식이다.
#   그런 행이 없으면 출력 없이 rc 1. 정본 7칸 인덱스(| 날짜 | 제목 | …)에서는 항상 3 이다.
index_title_field() {
  LC_ALL=C awk 'BEGIN { r = 1 }
    /^\|/ { l = $0; gsub(/\\\|/, "\001", l); n = split(l, a, "|")
      for (i = 1; i <= n; i++) { c = a[i]; gsub(/^[ \t]+|[ \t]+$/, "", c); if (c == "제목") { print i; r = 0; exit } } }
    END { exit r }' "$1"
}

# registration_commit_shape <commit>: FR 등록 커밋 형태 검증 (REQUEST CD (1)-9, 자동 채택 범위 A).
#   형태 = 부모 정확히 1개 + 그 부모 대비 raw diff 가 {인덱스 M(100644), items/<date>-<slug>.md A(100644, 직접 자식),
#   (선택) raw-captures/*-fr-<slug>[-N].md A(100644, 직접 자식)} 로만 구성 + slug 가 canonical kebab-case
#   + 인덱스 diff 가 '+' 1줄·'-' 0줄이고 그 줄이 헤더와 같은 컬럼 수의 표 행이며 제목 컬럼(헤더의 `제목` 칸 — index_title_field) == slug, [상세] 링크 == 추가된 상세 파일명.
#   통과 시 slug 를 stdout 에 내고 rc 0. 그 외 rc 1 (출력 없음). 커밋 메시지·작성자는 보지 않는다.
#   helper(rd task fr-register) 가 자기 커밋을 이 함수로 검증하고, 시작 계약이 ahead 커밋을 같은 함수로 분류한다.
#   helper 가 만드는 것보다 넓은 커밋(중첩 경로·symlink·표 아닌 줄·링크 불일치)을 자동 채택하지 않도록 좁게 본다.
registration_commit_shape() {
  local c="$1" idx="rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"
  local items="rd-workflow-workspace/backlog/items" caps="rd-workflow-workspace/raw-captures"
  local parents n raw meta path smode dmode ssha dsha status detail="" cap="" seen_idx=0 slug base line plus=0 minus=0 row="" title tfield link ncol_h ncol_r
  parents="$(git rev-list --parents -n 1 "$c" 2>/dev/null)" || return 1
  n="$(printf '%s\n' "$parents" | wc -w | tr -d ' ')"
  [[ "$n" -eq 2 ]] || return 1
  raw="$(git diff-tree --no-commit-id -r --raw "${c}^" "$c" 2>/dev/null)" || return 1
  [[ -n "$raw" ]] || return 1
  while IFS=$'\t' read -r meta path; do
    [[ -n "$meta" ]] || continue
    read -r smode dmode ssha dsha status <<<"${meta#:}"
    case "$status:$path" in
      "M:$idx") [[ "$dmode" == "100644" ]] || return 1; seen_idx=1 ;;
      "A:$items/"*.md) [[ "$dmode" == "100644" && -z "$detail" && "${path#"$items"/}" != */* ]] || return 1; detail="$path" ;;
      "A:$caps/"*-fr-*.md) [[ "$dmode" == "100644" && -z "$cap" && "${path#"$caps"/}" != */* ]] || return 1; cap="$path" ;;
      *) return 1 ;;
    esac
  done <<EOF
$raw
EOF
  [[ "$seen_idx" -eq 1 && -n "$detail" ]] || return 1
  base="$(basename "$detail" .md)"
  slug="${base#[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-}"
  [[ -n "$slug" && "$slug" != "$base" ]] || return 1
  case "$slug" in -*|*-|*[!a-z0-9-]*) return 1 ;; esac
  if [[ -n "$cap" ]]; then
    case "$cap" in *"-fr-${slug}.md"|*"-fr-${slug}-"[0-9]*.md) ;; *) return 1 ;; esac
  fi
  while IFS= read -r line; do
    case "$line" in
      +++*|---*|@@*) ;;
      +*) plus=$((plus+1)); row="${line#+}" ;;
      -*) minus=$((minus+1)) ;;
    esac
  done <<EOF
$(git diff --unified=0 "${c}^" "$c" -- "$idx" 2>/dev/null)
EOF
  [[ "$plus" -eq 1 && "$minus" -eq 0 ]] || return 1
  case "$row" in \|*\|) ;; *) return 1 ;; esac
  ncol_h="$(git show "${c}:${idx}" 2>/dev/null | awk '/^\|/ { print; exit }' | index_row_ncol)"
  ncol_r="$(printf '%s\n' "$row" | index_row_ncol)"
  [[ -n "$ncol_h" && "$ncol_h" == "$ncol_r" ]] || return 1
  tfield="$(git show "${c}:${idx}" 2>/dev/null | index_title_field -)" || return 1
  [[ -n "$tfield" ]] || return 1
  title="$(printf '%s\n' "$row" | awk -v f="$tfield" '{ l = $0; gsub(/\\\|/, "\001", l); split(l, a, "|"); t = a[f]; gsub(/^[ \t]+|[ \t]+$/, "", t); print t }')"
  [[ "$title" == "$slug" ]] || return 1
  link="$(printf '%s\n' "$row" | sed -n 's/.*\[상세\](items\/\([^)]*\.md\)).*/\1/p')"
  [[ "$link" == "$(basename "$detail")" ]] || return 1
  printf '%s\n' "$slug"
}

# classify_ahead_commits <local-ref> <upstream-ref>: 시작 계약 4항 판정 (WORKFLOW.md).
#   stdout 한 줄: ahead=<N> behind=<K> registration=<M> decision=<...>
#   decision: synchronized | auto-adopt (K=0, N>0, 모든 ahead 커밋이 등록 커밋 형태) | handover-ahead |
#             handover-behind | handover-diverged | no-upstream. git 오류는 rc 2.
classify_ahead_commits() {
  local local_ref="$1" up="${2:-}" ahead behind reg=0 sha decision
  if [[ -z "$up" ]] || ! git rev-parse -q --verify "${up}^{commit}" >/dev/null 2>&1; then
    printf 'ahead=0 behind=0 registration=0 decision=no-upstream\n'; return 0
  fi
  ahead="$(git rev-list --count "${up}..${local_ref}" 2>/dev/null)" || return 2
  behind="$(git rev-list --count "${local_ref}..${up}" 2>/dev/null)" || return 2
  while IFS= read -r sha; do
    [[ -n "$sha" ]] || continue
    registration_commit_shape "$sha" >/dev/null 2>&1 && reg=$((reg+1))
  done <<EOF
$(git rev-list "${up}..${local_ref}" 2>/dev/null)
EOF
  if [[ "$ahead" -eq 0 && "$behind" -eq 0 ]]; then decision=synchronized
  elif [[ "$behind" -gt 0 && "$ahead" -gt 0 ]]; then decision=handover-diverged
  elif [[ "$behind" -gt 0 ]]; then decision=handover-behind
  elif [[ "$reg" -eq "$ahead" ]]; then decision=auto-adopt
  else decision=handover-ahead; fi
  printf 'ahead=%s behind=%s registration=%s decision=%s\n' "$ahead" "$behind" "$reg" "$decision"
}

# metadata_exists: fr-branch 값이 비어있지 않고 null이 아니면 참 (파일 존재 여부가 아님)
# 존재 판정도 읽기와 동일한 legacy fallback을 공유 — pre-migration repo의 active 작업 보호
metadata_exists() {
  local v; v="$(metadata_read_field "fr-branch")"
  [[ -n "$v" && "$v" != "null" ]]
}

# CURRENT_TASK.md baseline form (runtime accessible inline heredoc)
# emit_current_task_baseline — 빈 CURRENT_TASK.md. 배포 템플릿 `CURRENT_TASK.md` 와 byte 단위로
# 같아야 합니다(scripts/test_build_template.sh 가 대조합니다). 다르면 archive 를 거친 프로젝트의
# `/tpl update` A3 판정이 사용자가 쓰지 않은 줄 때문에 두 파일을 보존합니다.
emit_current_task_baseline() {
  cat <<'EOF'
# Current Task

## Task
-

## Short Title
-

## Status
대기 중
<!-- 허용 상태값은 .claude/rules/rd-workflow/task-tracking.md 참조. 변경은 rd task set-status 경유 -->

## Request
REQUEST.md

## Source FR
-
<!-- 권위는 rd-workflow-workspace/.lifecycle/task-state. 변경은 rd task set-source-fr 경유 -->
<!-- 복수(묶은 작업)이면 미러 쓰기가 자동으로 한 줄에 1건씩 나열합니다 — 여기 직접 목록을 적지 않습니다 -->

## Spec
-

## Plan
-

## Branch / Worktree
-

## Next Step
<!-- 요약만 담는다: 실행 모드 / 완료 단계 / 현재 위치(리뷰 단계·산출물 경로 등 Status 필드에 없는 정보만 — Status 문자열 반복 금지) / 다음 행동 / 인계 사항 / 핵심 산출물. 라운드별 Finding 상세·이력은 Notes로. -->
-

## Notes
-
EOF
}

# emit_current_task_baseline_legacy — 2026-11-13 까지 archive·promote 가 쓰던 이전 초기본.
# 정적 heredoc 이며 고치지 않습니다. 이 초기본으로 쓰인 발행 후보를 archive_publish_content_check
# 가 막지 않게 하는 데만 씁니다. `_tpl_classify.py` 의 `A3_LEGACY_BASELINE` 이 같은 내용입니다.
emit_current_task_baseline_legacy() {
  cat <<'EOF'
# Current Task

## Task
-

## Short Title
-

## Status
대기 중
<!-- 허용 상태값은 .claude/rules/rd-workflow/task-tracking.md 참조. 변경은 rd task set-status 경유 -->

## Request
[REQUEST.md](REQUEST.md)

## Source FR
-
<!-- 권위는 rd-workflow-workspace/.lifecycle/task-state. 변경은 rd task set-source-fr 경유 -->
<!-- 복수(묶은 작업)이면 미러 쓰기가 자동으로 한 줄에 1건씩 나열합니다 — 여기 직접 목록을 적지 않습니다 -->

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
-
EOF
}

# === loop-guard state (safeguard-autopilot-loop-detection) ===
LOOP_STATE_PATH="${LOOP_STATE_PATH:-rd-workflow-workspace/.lifecycle/loop-state}"

# 키 검증: [A-Za-z0-9_:./-]+ 만 허용 (개행 / '=' 금지)
_loop_state_valid_key() {
  case "$1" in
    "" ) return 1 ;;
    *[!A-Za-z0-9_:./-]* ) return 1 ;;
    * ) return 0 ;;
  esac
}

# loop_state_get <key> → stdout 정수 (미존재 0)
loop_state_get() {
  local key="$1" v
  [[ -f "$LOOP_STATE_PATH" ]] || { printf '0\n'; return 0; }
  v="$(awk -F'=' -v k="$key" '$1==k{print $2; exit}' "$LOOP_STATE_PATH")"
  if [[ "$v" =~ ^[0-9]+$ ]]; then printf '%s\n' "$v"; else printf '0\n'; fi
}

# loop_state_record <key> <incr|reset>
loop_state_record() {
  local key="$1" op="$2" cur new tmp
  if ! _loop_state_valid_key "$key"; then
    printf 'loop_state_record: invalid key: %s\n' "$key" >&2; return 1
  fi
  cur="$(loop_state_get "$key")"
  case "$op" in
    incr) new=$((cur + 1)) ;;
    reset) new=0 ;;
    *) printf 'loop_state_record: unknown op: %s\n' "$op" >&2; return 1 ;;
  esac
  mkdir -p "$(dirname "$LOOP_STATE_PATH")"
  tmp="$(mktemp "$(dirname "$LOOP_STATE_PATH")/.loop-state.XXXXXX")" || { echo "loop_state_record: 임시 파일 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  [[ -n "$tmp" && -f "$tmp" ]] || { echo "loop_state_record: 임시 파일 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  if [[ -f "$LOOP_STATE_PATH" ]]; then
    awk -F'=' -v k="$key" -v val="$new" '
      $1==k {print k"="val; found=1; next}
      {print}
      END{if(!found) print k"="val}
    ' "$LOOP_STATE_PATH" > "$tmp"
  else
    printf '%s=%s\n' "$key" "$new" > "$tmp"
  fi
  mv "$tmp" "$LOOP_STATE_PATH"
}

# within-attempt 키만 제거 (verify-fail::, reedit::). rollback:: 보존.
loop_state_clear_attempt() {
  local tmp
  [[ -f "$LOOP_STATE_PATH" ]] || return 0
  tmp="$(mktemp "$(dirname "$LOOP_STATE_PATH")/.loop-state.XXXXXX")" || { echo "loop_state_clear_attempt: 임시 파일 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  [[ -n "$tmp" && -f "$tmp" ]] || { echo "loop_state_clear_attempt: 임시 파일 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; return 1; }
  awk -F'=' '$1 !~ /^(verify-fail::|reedit::)/' "$LOOP_STATE_PATH" > "$tmp"
  mv "$tmp" "$LOOP_STATE_PATH"
}

# 전체 상태 제거 (FR 종결)
loop_state_clear_all() {
  [[ -f "$LOOP_STATE_PATH" ]] && rm -f "$LOOP_STATE_PATH"
  return 0
}

LOOP_GUARD_CONFIG="${LOOP_GUARD_CONFIG:-rd-workflow/config/loop-guard.json}"

# enabled (default true). enabled=false면 return 1
loop_guard_enabled() {
  local v
  if [[ -f "$LOOP_GUARD_CONFIG" ]] && command -v jq >/dev/null 2>&1; then
    v="$(jq -r '.enabled' "$LOOP_GUARD_CONFIG" 2>/dev/null || echo true)"
    [[ "$v" == "false" ]] && return 1
  fi
  return 0
}

# loop_guard_threshold <signal> → 정수 (기본 3)
loop_guard_threshold() {
  local signal="$1" v
  if [[ -f "$LOOP_GUARD_CONFIG" ]] && command -v jq >/dev/null 2>&1; then
    v="$(jq -r --arg s "$signal" '.thresholds[$s] // empty' "$LOOP_GUARD_CONFIG" 2>/dev/null || true)"
    if [[ "$v" =~ ^[0-9]+$ ]]; then printf '%s\n' "$v"; return 0; fi
  fi
  printf '3\n'
}

# loop_guard_check [slug] → 임계 초과 시 사유 stdout + return 1, 아니면 return 0
# slug 미지정 시 metadata short-title 사용. slug 없으면 판정 대상 없음 → return 0.
# 현재 slug 키만 판정한다 (FR scoping).
loop_guard_check() {
  loop_guard_enabled || return 0
  [[ -f "$LOOP_STATE_PATH" ]] || return 0
  local slug="${1:-}"
  [[ -z "$slug" ]] && slug="$(metadata_read_field short-title 2>/dev/null || true)"
  [[ -z "$slug" || "$slug" == "-" ]] && return 0
  local th_vf th_rb th_re half max_vf=0 reasons="" k v
  th_vf="$(loop_guard_threshold verify_fail)"
  th_rb="$(loop_guard_threshold rollback)"
  th_re="$(loop_guard_threshold reedit)"
  half=$(( (th_vf + 1) / 2 ))   # ceil(th_vf/2)
  local vf_pfx="verify-fail::${slug}::" re_pfx="reedit::${slug}::" rb_key="rollback::${slug}"
  # 1패스: 현재 slug 의 verify-fail / rollback
  while IFS='=' read -r k v; do
    [[ "$v" =~ ^[0-9]+$ ]] || continue
    case "$k" in
      "$vf_pfx"*)
        if (( v > max_vf )); then max_vf=$v; fi
        if (( v >= th_vf )); then reasons="${reasons}검증 연속 실패 ${k#"$vf_pfx"}=$v (임계 $th_vf)"$'\n'; fi
        ;;
      "$rb_key")
        if (( v >= th_rb )); then reasons="${reasons}반복 rollback ${slug}=$v (임계 $th_rb)"$'\n'; fi
        ;;
    esac
  done < "$LOOP_STATE_PATH"
  # 2패스: 현재 slug 의 reedit 결합 조건 (reedit≥임계 AND max verify-fail ≥ ceil(임계/2))
  while IFS='=' read -r k v; do
    [[ "$v" =~ ^[0-9]+$ ]] || continue
    case "$k" in
      "$re_pfx"*)
        if (( v >= th_re )) && (( max_vf >= half )); then
          reasons="${reasons}동일 파일 churn ${k#"$re_pfx"}=$v (임계 $th_re) + 검증 실패 동반"$'\n'
        fi
        ;;
    esac
  done < "$LOOP_STATE_PATH"
  if [[ -n "$reasons" ]]; then printf '%s' "$reasons"; return 1; fi
  return 0
}

# Claude Code 가 설치하는 .git/hooks/pre-commit 은 브랜치명이 main|master 일 때만 커밋을
# 차단합니다. trunk 등 커스텀 기본 브랜치에서는 차단되지 않으므로 --no-verify 를 붙일 이유가
# 없고, 붙이면 소비 프로젝트의 pre-commit·commit-msg 검증만 불필요하게 줄어듭니다.
lifecycle_needs_hook_bypass() {
  local b
  b="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
  [[ "$b" == "main" || "$b" == "master" ]]
}

# lifecycle 커밋은 git pre-commit·commit-msg hook 을 --no-verify 로 건너뛴다.
# 우회 사실과 그 범위를 사용자에게 알린다 — "pre-commit 우회" 같은 축약은 금지다.
# 사용자가 무엇이 실행되지 않았는지 읽어서 알 수 있어야 한다 (change spec 결정 4).
# 반드시 커밋 직후에 호출한다 — staged 잔여 건수가 커밋 후 index 기준이어야 정확하다.
# 실제로 우회한 경우에만 호출한다 — 우회하지 않았는데 이 안내를 내보내면 거짓이다.
# $1: 호출 스크립트 이름 (promote | promote_rollback | archive)
lifecycle_notify_hook_bypass() {
  local script="$1"
  printf '%s: pre-commit·commit-msg hook 을 건너뛰고 커밋했습니다 — 프로젝트 자체 lint·포맷 검사와 커밋 메시지 정책 검사가 실행되지 않았습니다.\n' "$script"
  local leftover
  leftover="$(git diff --cached --name-only 2>/dev/null | grep -c . || true)"
  if [[ "$leftover" -gt 0 ]]; then
    printf '  (staged 변경 %s건은 lifecycle 커밋에 포함하지 않았습니다 — 그대로 남아 있습니다.)\n' "$leftover"
  fi
}
