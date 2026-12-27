#!/usr/bin/env bash
# light_stream.sh — light 작업을 별도 worktree·세션(light 줄기)에서 하는 전용 경로. rd light <check|start|finish|upgrade> 가 부른다.
#   promote.sh·archive.sh 를 거치지 않으므로 REQUEST·리뷰·아카이브·태그가 없다.
#   기록: <git common dir>/rd-workflow/light.local (형식·함수는 작업 색인과 같다. 파일을 나눈 이유는 _tasks_index.sh 머리).
#   행의 칸: fr-branch=light/<slug> worktree-path start-oid state(없음|landing|landed) source-oid(C) landed-oid(L) push(pending|held|done|none) launch*
#   마감은 줄기 worktree 를 rebase 하지 않는다. 기본 브랜치 B 위에 올릴 커밋 L 을 merge-tree·commit-tree 로 따로 만든다.
#   Spec: rd-workflow-workspace/specs/changes/2026-12-09-0815-light-ask-new-stream-change-spec.md
#   standard 줄기(start --tier standard)의 기록·검증·리뷰·마감 확인·PR 은 _light_solo.sh 에 있다.
#     더하는 칸: tier kind(merge|pr|team) repo base-ref keep verify-oid verify-cmd size-ok review-session reviewed-oid pr-branch pr-next pr-next-source pr-head pr-url issue approved(승인을 거친 landed-oid)
# 종료 코드: 0 성공 / 1 멈춤(사유와 다음 행동은 stderr) / 2 사용법 / 4 새 줄기를 열 수 없는 환경(start) / 5 크기 기준 초과(review) / 10 사용자 승인 필요(finish)
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "${project_root:-}" ]]; then
  project_root="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
fi
export project_root
cd "$project_root" || exit 1
source "$SCRIPT_DIR/slug.sh"
source "$SCRIPT_DIR/_lifecycle_common.sh"
source "$SCRIPT_DIR/_tasks_index.sh"
source "$SCRIPT_DIR/session_launch.sh"
source "$SCRIPT_DIR/../_submodule_common.sh"
TASKS_INDEX_NAME=light.local

RD="bash rd-workflow/scripts/rd"
TIER_LOG="rd-workflow-workspace/reports/tier-log.md"
_TMP="$(mktemp -d "${TMPDIR:-/tmp}/rd-light.XXXXXX")" || { echo "rd light: 임시 디렉터리를 만들지 못했습니다." >&2; exit 1; }
# macOS bash 3.2 는 산술식(`(( ))`·`$(( ))`·`[[ -eq ]]`·배열 첨자)의 미정의 변수로 죽을 때 종료 코드를 직전 값(대개 0)으로 둔다.
#   그래서 끝까지 갔다는 표시(_DONE) 없이 0 으로 끝나면 실패로 바꾼다. 정상 종료는 leave 로 한다.
_DONE=0
leave() { local rc=$?; _DONE=1; exit "$rc"; }
_light_exit() {
  local rc=$?
  tasks_lock_release   # 이 셸이 쥔 락만 푼다
  rm -rf "$_TMP"
  if [[ "$_INT" -eq 1 ]] || [[ "$rc" -eq 0 && "$_DONE" -eq 0 ]]; then
    echo "light: 명령이 중간에 멈췄습니다(위에 오류가 있으면 그 오류, 없으면 종료 신호 때문입니다). 끝나지 않은 것으로 보십시오." >&2; rc=1
  fi
  exit "$rc"
}
trap _light_exit EXIT
# Ctrl-C 를 받으면 다음 단계(병합·push·삭제)로 가지 않고 INT 로 끝낸다(이유는 archive.sh 의 같은 trap).
_INT=0
trap '_INT=1; trap - INT; kill -INT $$' INT

say() { printf 'light: %s\n' "$*"; }
err() { printf 'light: %s\n' "$*" >&2; }
die() { err "$@"; exit 1; }
short() { printf '%s' "${1:0:9}"; }

usage() {
  cat <<'EOF'
사용법: bash rd-workflow/scripts/rd light <subcommand>
  check                                  새 줄기를 열 수 있는지 판정합니다. new 또는 here<TAB><사유> (아무것도 바꾸지 않음)
  start <slug> --handoff <파일> [--agent claude|codex] [--tier standard [--repo <submodule>]]
                                         light/<slug> worktree 를 만들고 새 세션을 띄웁니다 (열 수 없는 환경이면 종료 코드 4)
                                         --tier standard 의 파일은 기록 한 장입니다. --repo 는 팀 저장소 submodule 의 작업이고 마감 때 PR 을 엽니다
  finish [--adopt-ahead <커밋>]          줄기 worktree 안에서 실행합니다. 커밋 1개를 기본 브랜치에 반영하고 push 합니다. 멈추면 같은 명령으로 이어 갑니다
         [--approved] [-m <제목>]        standard 줄기 전용. 리뷰한 코드인지 대조한 뒤 커밋 하나로 반영하거나 PR 을 엽니다. 종료 코드 10 이면 사용자 승인을 받고 --approved 로 다시 실행합니다
  verify -- <명령…>                      standard 줄기 전용. 검증 명령을 돌려 통과한 커밋을 기록합니다
  review [--keep-standard <이유>] [--decision <결정>|--override <결정>] [--extend-turns <N>]
                                         standard 줄기 전용. 변경 크기를 확인하고(기준을 넘으면 종료 코드 5) 다른 모델의 최종 리뷰를 끝까지 돌립니다
  upgrade --to <standard|full> [--source-fr <경로|->] [--adopt-ahead <커밋>]
                                         줄기 worktree 안에서 실행합니다. 같은 worktree·탭에서 standard·full 작업으로 바꿉니다
  --agent: 줄기 실행 AI. 없으면 RD_SESSION_AGENT > models.json 의 session.agent > claude 순서로 정합니다(promote 와 같음)
  --adopt-ahead: 사용자가 발행을 채택한 커밋. 그 커밋과 조상만 허용합니다
EOF
}

# ---------------------------------------------------------------- 공통

MAIN_WT="$(dirname "$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)")"
MAIN_WT="$(cd "$MAIN_WT" 2>/dev/null && pwd -P)" || die "git 저장소가 아닙니다."
DEFAULT_BRANCH="$(get_default_branch 2>/dev/null)" || DEFAULT_BRANCH=""
REMOTE_MODE="$(detect_remote_mode 2>/dev/null)" || REMOTE_MODE="local-only"
UPSTREAM=""
[[ -z "$DEFAULT_BRANCH" ]] || UPSTREAM="$(git rev-parse --symbolic-full-name "${DEFAULT_BRANCH}@{upstream}" 2>/dev/null)" || UPSTREAM=""

need_default() { [[ -n "$DEFAULT_BRANCH" ]] && git show-ref --verify --quiet "refs/heads/$DEFAULT_BRANCH" || die "기본 브랜치를 판정할 수 없습니다."; }

# 공유 락 — 작업 색인과 같은 tasks.lock. 다른 명령이 잠깐 쥔 경우만 최대 약 20초 기다린다.
lock() {
  local i rc=1 msg=""
  for ((i = 0; i < 80; i++)); do
    rc=0; msg="$(tasks_lock_acquire rd-light "$1" 2>&1 >/dev/null)" || rc=$?
    # 명령 치환 안에서 잡아도 락 소유자는 $$(이 스크립트)다.
    [[ "$rc" -eq 1 ]] || break
    sleep 0.25
  done
  if [[ "$rc" -ne 0 ]]; then
    [[ -z "$msg" ]] || printf '%s\n' "$msg" >&2
    die "${LOCK_FAIL:-작업 락을 얻지 못했습니다(바꾼 것 없음). 잠시 뒤 같은 명령을 다시 실행하십시오.}"
  fi
}
unlock() { tasks_lock_release; }

row() { tasks_index_get "$1" "$2" 2>/dev/null || true; }
put() { tasks_index_upsert "$@" || die "light 줄기 기록을 쓰지 못했습니다($(tasks_index_path)). 같은 명령을 다시 실행하십시오."; }
# 락 밖(push 단계)에서 기록할 때 쓴다. 기록은 파일 전체를 다시 쓰므로, 락 없이 쓰면 그사이 다른 줄기가 넣은 행을 지운다.
putl() { lock "$1"; put "$@"; unlock; }

is_anc() { git merge-base --is-ancestor "$1" "$2" 2>/dev/null; }

fetch_up() {  # 원격 모드에서 upstream 원격을 받는다. rc 1 실패
  [[ "$REMOTE_MODE" == remote && -n "$UPSTREAM" ]] || return 0
  local r; r="$(git config "branch.${DEFAULT_BRANCH}.remote" 2>/dev/null)" || r=origin
  git fetch -q "$r" >/dev/null 2>&1
}

# 기본 브랜치를 체크아웃한 worktree 경로(없으면 빈 값)
default_wt() {
  # LC_ALL=C: macOS awk 는 en_US.UTF-8 에서 한글만 다른 브랜치 이름을 == 로 같다고 한다.
  git worktree list --porcelain | LC_ALL=C awk -v b="branch refs/heads/$DEFAULT_BRANCH" '/^worktree /{p=substr($0,10)} $0==b{print p; exit}'
}

# 발행을 막는 커밋 — 원격에 없는 <끝>의 커밋 가운데 허용되지 않는 것을 줄 단위로 낸다(끝에 가까운 것부터).
#   허용: 제외로 넘긴 커밋(이 줄기의 커밋), FR 등록 커밋, 반영됐고 push 대기 중인 다른 줄기의 L, 채택한 커밋과 그 조상.
blockers() {  # <끝> <제외 커밋(공백으로 여럿)|-> [<채택 커밋>]
  local tip="$1" own=" $2 " adopt="${3:-}" c s pend=" "
  while IFS= read -r s; do
    [[ -n "$s" && "$(row "$s" state)" == landed && "$(row "$s" push)" == pending ]] && pend="${pend}$(row "$s" landed-oid) "
  done < <(tasks_index_all_slugs)
  while IFS= read -r c; do
    [[ -n "$c" && "$own" != *" $c "* ]] || continue
    case "$pend" in *" $c "*) continue ;; esac
    [[ -z "$adopt" ]] || ! is_anc "$c" "$adopt" || continue
    ! registration_commit_shape "$c" >/dev/null 2>&1 || continue
    printf '%s\n' "$c"
  done < <(git rev-list --topo-order "$tip" "^$UPSTREAM")
}
show_blockers() {  # <커밋 목록> <채택을 붙일 명령>
  local c
  err "원격에 없는 커밋 가운데 이 줄기의 것이 아닌 커밋이 있습니다. 사용자가 발행을 채택해야 올라갑니다:"
  while IFS= read -r c; do [[ -z "$c" ]] || printf '  %s\n' "$(git log -1 --format='%h %s' "$c")" >&2; done <<< "$1"
  err "채택하면: $2 --adopt-ahead $(printf '%s\n' "$1" | head -n 1)"
  err "채택하지 않으면 그 커밋이 원격에 올라간 뒤 같은 명령을 다시 실행하십시오: $2"
}
resolve_adopt() {  # <값> → ADOPT
  ADOPT=""
  [[ -n "$1" ]] || return 0
  ADOPT="$(git rev-parse -q --verify "$1^{commit}" 2>/dev/null)" || die "--adopt-ahead 값을 커밋으로 해석할 수 없습니다: $1"
}

# <worktree 실제 경로> 의 줄기 이름. 팀 저장소 작업의 바깥 worktree 에는 브랜치가 없으므로 경로로 찾는다.
stream_of() {
  local s
  while IFS= read -r s; do
    [[ -n "$s" && "$(cd "$(row "$s" worktree-path)" 2>/dev/null && pwd -P)" == "$1" ]] && { printf '%s' "$s"; return 0; }
  done < <(tasks_index_all_slugs)
  return 1
}
# 지금 worktree 의 줄기 → SLUG·WT·BR·TIER·KIND·REPO·BASEREF·CODE(커밋이 쌓이는 저장소)
current_stream() {
  WT="$(cd "$(git rev-parse --show-toplevel)" && pwd -P)"
  SLUG="$(stream_of "$WT")" || die "light 줄기 worktree 안에서 실행하십시오(이 폴더의 줄기 기록이 없습니다: $WT). 확인: $RD task list"
  TIER="$(row "$SLUG" tier)"; TIER="${TIER:-light}"; KIND="$(row "$SLUG" kind)"; KIND="${KIND:-merge}"
  REPO="$(row "$SLUG" repo)"; CODE="$WT${REPO:+/$REPO}"; BASEREF="$(row "$SLUG" base-ref)"; BASEREF="${BASEREF:-refs/heads/$DEFAULT_BRANCH}"
  BR="$(git -C "$CODE" symbolic-ref -q --short HEAD)" || die "브랜치가 체크아웃돼 있지 않습니다. 진행 중인 rebase 가 있으면 끝내거나 취소한 뒤 다시 실행하십시오."
  case "$BR" in
    "light/$SLUG"|"fr/$SLUG") ;;
    *) die "'$SLUG' 줄기의 브랜치가 아닙니다(지금 브랜치: $BR). git switch light/$SLUG 뒤 다시 실행하십시오." ;;
  esac
}

# ---------------------------------------------------------------- submodule

# <저장소> 의 <트리 A> 와 <트리 B> 사이에서 바뀐 gitlink 를 "<상태>\t<새 커밋>\t<경로>" 줄로 낸다.
changed_subs() {
  local meta path st
  while IFS= read -r -d '' meta && IFS= read -r -d '' path; do
    case "$meta" in :160000\ *|:??????\ 160000\ *) ;; *) continue ;; esac
    set -- $meta; st="$5"
    printf '%s\t%s\t%s\n' "$st" "$4" "$path"
  done < <(git -C "$1" diff-tree -r -z --no-renames --ignore-submodules=none "$2" "$3")
}
# <커밋> 의 gitlink 를 "<커밋>\t<경로>" 줄로 낸다.
tree_subs() {
  local rec
  # 큰 저장소에서 파일마다 bash 로 읽지 않도록 gitlink 항목만 걸러 받는다.
  while IFS= read -r -d '' rec; do
    rec="${rec#160000 commit }"; printf '%s\t%s\n' "${rec%%$'\t'*}" "${rec#*$'\t'}"
  done < <(git -C "$1" ls-tree -r -z "$2" | perl -0ne 'print if /^160000 commit /')
}

# <대상 저장소> 에 <커밋> 이 없으면 <원천 저장소> 에서 로컬 fetch 로 받는다. 팀 원격은 조회하지 않는다.
sub_fetch() {  # <대상> <커밋> <원천>
  git -C "$1" cat-file -e "$2^{commit}" 2>/dev/null && return 0
  _rd_is_repo_root "$3" && git -C "$3" cat-file -e "$2^{commit}" 2>/dev/null || return 1
  git -c protocol.file.allow=always -C "$1" fetch -q --no-tags --no-recurse-submodules "$(git -C "$3" rev-parse --absolute-git-dir)" "$2" >/dev/null 2>&1
  git -C "$1" cat-file -e "$2^{commit}" 2>/dev/null
}

# <대상> 과 초기화된 중첩 submodule 에 커밋을 받아 두고, 어떤 ref 로도 닿지 않는 커밋은 브랜치로 남긴다.
#   rc 1 이면 SUB_WHY 에 사유.
sub_carry() {  # <대상> <커밋> <원천> <표시 경로> <브랜치 이름>
  local g p b
  sub_fetch "$1" "$2" "$3" || { SUB_WHY="$4: 커밋 $(short "$2") 을 이 컴퓨터의 다른 체크아웃에서 받지 못했습니다"; return 1; }
  if [[ -n "$5" && -n "$(git -C "$1" rev-list -n 1 "$2" --not --branches --tags --remotes 2>/dev/null || echo x)" ]]; then
    for b in "$5" "$5-${2:0:7}"; do git -C "$1" update-ref "refs/heads/$b" "$2" "" 2>/dev/null && break; b=""; done
    [[ -n "$b" ]] || { SUB_WHY="$4: 커밋 $(short "$2") 을 브랜치 $5 로 남기지 못했습니다"; return 1; }
    say "submodule $4 의 커밋 $(short "$2") 을 기본 체크아웃 쪽에 브랜치 $b 로 남겼습니다. 팀 저장소 반영은 직접 하십시오: git -C $(printf '%q' "$1") push origin $b"
  fi
  while IFS=$'\t' read -r g p; do
    [[ -n "$p" ]] && _rd_is_repo_root "$1/$p" || continue
    sub_carry "$1/$p" "$g" "$3/$p" "$4/$p" "$5" || return 1
  done < <(tree_subs "$1" "$2")
}

# <저장소> 의 체크아웃을 <커밋> 으로 옮겨도 사용자 것을 잃지 않는지 본다(중첩 포함). rc 1 이면 SUB_WHY 에 사유.
sub_ready() {  # <저장소> <커밋> <표시 경로>
  local head p q g
  head="$(git -C "$1" rev-parse -q --verify HEAD 2>/dev/null)" || { SUB_WHY="$3: 체크아웃한 커밋을 읽지 못했습니다"; return 1; }
  if [[ "$head" != "$2" ]]; then
    if _rd_repo_has_changes "$1"; then SUB_WHY="$3: 커밋하지 않은 변경이 있습니다 (확인: git -C $(printf '%q' "$1") status --short)"; return 1; fi
    if [[ -z "$(git -C "$1" for-each-ref --count=1 --contains "$head" 2>/dev/null)" ]]; then
      SUB_WHY="$3: 체크아웃한 커밋 $(short "$head") 이 어떤 브랜치·태그에도 없습니다 (남기려면: git -C $(printf '%q' "$1") branch <이름>)"; return 1
    fi
    # 새로 생기는 경로에 이미 파일이 있으면(무시 파일 포함) 덮어쓰게 된다. 상위 폴더 자리에 파일이 있는 경우도 같다.
    while IFS= read -r -d '' p; do
      q="$p"
      if [[ -e "$1/$q" || -L "$1/$q" ]]; then SUB_WHY="$3/$p: 이미 있는 파일과 겹칩니다"; return 1; fi
      while [[ "$q" == */* ]]; do
        q="${q%/*}"
        if [[ -e "$1/$q" || -L "$1/$q" ]] && [[ ! -d "$1/$q" ]] && ! git -C "$1" ls-files --error-unmatch -- "$q" >/dev/null 2>&1; then
          SUB_WHY="$3/$q: 이미 있는 파일과 겹칩니다"; return 1
        fi
      done
    done < <(git -C "$1" diff --no-renames --name-only --diff-filter=A --ignore-submodules=none -z "$head" "$2")
  fi
  while IFS=$'\t' read -r g p; do
    [[ -n "$p" ]] && _rd_is_repo_root "$1/$p" || continue
    sub_ready "$1/$p" "$g" "$3/$p" || return 1
  done < <(tree_subs "$1" "$2")
}

# <저장소> 와 초기화된 중첩 submodule 에 미커밋 변경이 없는지 본다. rc 1 이면 SUB_WHY 에 걸린 저장소의 표시 경로.
sub_clean_rec() {  # <저장소> <표시 경로>
  local g p
  if _rd_repo_has_changes "$1"; then SUB_WHY="$2"; return 1; fi
  while IFS=$'\t' read -r g p; do
    [[ -n "$p" ]] && _rd_is_repo_root "$1/$p" || continue
    sub_clean_rec "$1/$p" "$2/$p" || return 1
  done < <(tree_subs "$1" HEAD)
}

# 체크아웃을 <커밋> 으로 맞춘다. 커밋은 미리 받아 둔 상태여야 한다.
sub_checkout() {  # <저장소> <커밋> <표시 경로>
  local g p out
  sub_ready "$1" "$2" "$3" || return 1
  if [[ "$(git -C "$1" rev-parse HEAD)" != "$2" ]]; then
    out="$(git -C "$1" -c submodule.recurse=false checkout -q --no-overwrite-ignore --detach "$2" 2>&1)" || { SUB_WHY="$3: ${out%%$'\n'*}"; return 1; }
  fi
  while IFS=$'\t' read -r g p; do
    [[ -n "$p" ]] && _rd_is_repo_root "$1/$p" || continue
    sub_checkout "$1/$p" "$g" "$3/$p" || return 1
  done < <(tree_subs "$1" "$2")
}

# 사용자가 충돌을 풀려고 줄기를 직접 rebase 하면 C 가 바꾸지 않은 submodule 의 체크아웃만 옛 커밋에 남는다. 그것을 맞춘다.
#   맞추지 못해도 마감은 계속한다(정리만 늦어진다).
heal_stream_subs() {  # <C> <줄기가 바꾸기 전 커밋>
  local g p own=$'\n' st
  while IFS=$'\t' read -r st g p; do own="${own}${p}"$'\n'; done < <(changed_subs "$WT" "$2" "$1")
  while IFS=$'\t' read -r g p; do
    [[ -n "$p" ]] && _rd_is_repo_root "$WT/$p" || continue
    case "$own" in *$'\n'"$p"$'\n'*) continue ;; esac
    [[ "$(git -C "$WT/$p" rev-parse HEAD 2>/dev/null)" != "$g" ]] || continue
    if sub_carry "$WT/$p" "$g" "$MAIN_WT/$p" "$p" "" && sub_checkout "$WT/$p" "$g" "$p"; then
      say "줄기의 submodule $p 체크아웃을 $(short "$g") 로 맞췄습니다."
    else
      err "줄기의 submodule 을 맞추지 못했습니다 — $SUB_WHY"
      err "마감은 계속합니다. 파일을 치운 뒤 이 worktree 에서 다시 실행하면 맞추고 정리할 수 있습니다: $RD light finish"
    fi
  done < <(tree_subs "$WT" "$1")
}

source "$SCRIPT_DIR/_light_solo.sh"

# ---------------------------------------------------------------- check

# 새 줄기를 열 수 없는 사유 한 줄. 열 수 있으면 빈 값.
here_reason() {
  local b v
  if [[ -n "${RD_CHILD_SESSION:-}" ]] || session_is_orca_child; then echo "이미 줄기로 띄운 세션입니다"; return 0; fi
  b="$(git symbolic-ref -q --short HEAD 2>/dev/null)" || b=""
  case "$b" in fr/*|light/*) echo "이미 작업 줄기($b) 안입니다"; return 0 ;; esac
  if [[ -z "$b" ]] && b="$(stream_of "$(cd "$(git rev-parse --show-toplevel)" && pwd -P)")"; then echo "이미 작업 줄기($b) 안입니다"; return 0; fi
  if [[ -n "${RD_AUTOPILOT:-}" || -f "$project_root/.autopilot_active" ]]; then echo "autopilot 실행 중입니다"; return 0; fi
  # claude -p 같은 무인 실행은 질문에 답할 사람이 없다.
  case "${CLAUDE_CODE_ENTRYPOINT:-}" in sdk-*) echo "무인 실행입니다"; return 0 ;; esac
  if [[ "$(session_launch_backend)" == none ]]; then echo "새 세션을 자동으로 띄울 수 없는 환경입니다"; return 0; fi
  v="$(git version | sed -n 's/^git version \([0-9]*\)\.\([0-9]*\).*/\1 \2/p')"; set -- ${v:-0 0}
  if (( $1 < 2 || ($1 == 2 && $2 < 40) )); then echo "git 2.40 이상이 필요합니다"; return 0; fi
  return 0
}
cmd_check() {
  local why; why="$(here_reason)"
  if [[ -n "$why" ]]; then printf 'here\t%s\n' "$why"; else printf 'new\n'; fi
}

# ---------------------------------------------------------------- start

# 띄운 작업의 멈춤·답 대기·대화 길이를 받도록 호출 세션을 공유 감시 데몬에 등록한다.
#   등록하지 못해도 줄기는 이미 떴으므로 시작은 성공이다. 알림이 오지 않는다는 것만 알린다.
watch_register() {  # <백엔드>
  local out rc=1
  if [[ "${RD_WATCHD_DISABLE:-}" != 1 && -f "$SCRIPT_DIR/../watchd/watchd.py" && -f "$SCRIPT_DIR/../rd" ]]; then
    rc=0; out="$(bash "$SCRIPT_DIR/../rd" watch register --launcher 2>&1)" || rc=$?
    [[ -z "$out" ]] || printf '%s\n' "$out"
  fi
  if [[ "$rc" -ne 0 ]]; then
    say "감시에 등록하지 못했습니다 — 이 작업이 멈추거나 답을 기다려도 이 세션에 알림이 오지 않습니다. 다시 등록: $RD watch register --launcher"
  elif [[ "$1" == orca ]]; then
    say "Orca 로 띄운 작업의 멈춤·답 대기·대화 길이는 알림이 오지 않습니다 — Orca 화면에서 확인하십시오."
  fi
}

cmd_start() {
  local slug="" handoff="" agent_flag="" agent_kv=() why out rc=0 base wt br hf token backend caller=() cid meta result reason tier=light repo="" solo_kv=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --handoff) [[ -n "${2:-}" ]] || { usage >&2; exit 2; }; handoff="$2"; shift 2 ;;
      --agent) [[ -n "${2:-}" ]] || { usage >&2; exit 2; }; agent_flag="$2"; shift 2 ;;
      --tier) case "${2:-}" in light|standard) tier="$2" ;; *) usage >&2; exit 2 ;; esac; shift 2 ;;
      --repo) [[ -n "${2:-}" ]] || { usage >&2; exit 2; }; repo="${2%/}"; shift 2 ;;
      -*) usage >&2; exit 2 ;;
      *) [[ -z "$slug" ]] || { usage >&2; exit 2; }; slug="$1"; shift ;;
    esac
  done
  [[ -n "$slug" && -n "$handoff" ]] || { usage >&2; exit 2; }
  [[ -z "$repo" || "$tier" == standard ]] || die "--repo 는 --tier standard 와 함께만 씁니다."
  slug="$(normalize_slug "$slug")" && [[ -n "$slug" ]] || die "작업 이름을 쓸 수 없습니다."
  [[ -f "$handoff" && -s "$handoff" ]] || die "인계 파일이 없거나 비어 있습니다: $handoff"
  why="$(here_reason)"
  if [[ -n "$why" ]]; then err "새 줄기를 열지 않습니다 — $why. 이 세션에서 진행하십시오."; exit 4; fi
  need_default
  # 줄기 실행 AI — promote 와 같은 순서(플래그 > RD_SESSION_AGENT > models.json session.agent > claude). 잘못된 값은 아무것도 만들기 전에 거부한다.
  ms_resolve_session_agent "$agent_flag" "$project_root" || die "줄기를 만들지 않았습니다. 실행 AI 값을 고친 뒤 다시 실행하십시오."
  [[ "$MS_SAG_AGENT" == claude ]] || agent_kv=(agent="$MS_SAG_AGENT")
  S_KIND=merge
  if [[ "$tier" == standard ]]; then solo_start_prepare "$slug" "$handoff" "$repo"; handoff="$S_REC"; fi

  # PR 로 올리는 작업은 원격의 대상 브랜치에서 시작하므로 로컬 기본 브랜치의 ahead·behind 를 보지 않는다.
  if [[ "$S_KIND" == merge ]]; then
    out="$(bash "$SCRIPT_DIR/start_preflight.sh" 2>&1)" || rc=$?
    printf '%s\n' "$out"
    case "$rc:$out" in
      0:*) ;;
      10:*decision=handover-ahead*) say "원격에 없는 일반 커밋이 있어 마감 때 push 를 보류합니다." ;;
      *) die "시작 계약을 채우지 못해 줄기를 만들지 않았습니다. 위 사유를 해소한 뒤 다시 실행하십시오." ;;
    esac
  fi

  br="light/$slug"; wt="$MAIN_WT/.worktrees/light-$slug"
  lock "$slug"
  if [[ -n "$(row "$slug" slug)" ]] || ( TASKS_INDEX_NAME=tasks.local; tasks_index_get "$slug" slug >/dev/null 2>&1 ) \
     || git show-ref --verify --quiet "refs/heads/$br" || git show-ref --verify --quiet "refs/heads/fr/$slug" || [[ -e "$wt" ]] \
     || { [[ -n "$repo" ]] && git -C "$MAIN_WT/$repo" show-ref --verify --quiet "refs/heads/$br"; }; then
    die "같은 이름의 작업이나 브랜치·worktree 가 있습니다: $slug. 다른 이름으로 다시 실행하십시오(확인: $RD task list)."
  fi
  if [[ "$tier" == standard ]]; then
    base="$S_BASE"
    solo_make_wt "$wt" "$br" "$repo" || die "worktree 를 만들지 못했습니다: $wt"
    solo_kv=(tier=standard kind="$S_KIND" base-ref="$S_BASEREF" keep="$(solo_keep_name "$slug")")
    [[ -z "$repo" ]] || solo_kv+=(repo="$repo")
    [[ -z "$S_PRBR" ]] || solo_kv+=(pr-branch="$S_PRBR")
  else
    base="$(git rev-parse "refs/heads/$DEFAULT_BRANCH")"
    git worktree add -q -b "$br" "$wt" "$base" || die "worktree 를 만들지 못했습니다: $wt"
  fi
  hf="$(session_handoff_file_path "$wt")"
  if ! { mkdir -p "$(dirname "$hf")" && cp "$handoff" "$hf" && cmp -s "$handoff" "$hf"; }; then
    solo_undo_wt "$wt" "$br" "$repo"
    die "인계 파일을 worktree 에 쓰지 못해 줄기를 만들지 않았습니다."
  fi
  token="$(date -u '+%Y-%m-%d-%H%M')-$$"; backend="$(session_launch_backend)"; cid=""
  case "$backend" in
    herdr) cid="${HERDR_PANE_ID:-}" ;;
    hc) cid="${HC_TERMINAL_ID:-}" ;;
    orca) cid="${ORCA_TERMINAL_HANDLE:-${ORCA_AGENT_SESSION_ID:-}}" ;;
  esac
  [[ -z "$cid" ]] || caller=(caller-backend="$backend" caller-id="$cid")
  put "$slug" fr-branch="$br" worktree-path="$wt" start-oid="$base" launch=launching launch-token="$token" launch-backend="$backend" ${caller[@]+"${caller[@]}"} ${agent_kv[@]+"${agent_kv[@]}"} ${solo_kv[@]+"${solo_kv[@]}"}
  unlock
  [[ "$tier" != standard ]] || { SLUG="$slug"; ev start; }
  say "worktree $wt 생성 ($br, 시작 $(short "$base"))"
  if [[ -f "$wt/.gitmodules" ]]; then
    RD_SUBMODULE_REMOTE_BUDGET="${RD_SUBMODULE_REMOTE_TIMEOUT:-120}" rd_submodule_fill "$wt" "$MAIN_WT" main-only >/dev/null \
      || err "submodule 준비에 실패했습니다. 줄기는 계속합니다. 복구: cd $(printf '%q' "$wt") && $RD submodule init"
  fi

  session_launch_selection --agent "$agent_flag" || session_launch_selection
  [[ -z "$SL_AGENT_LINE" ]] || say "$SL_AGENT_LINE"
  say "$SL_LINE"
  meta="$_TMP/meta"; : > "$meta"
  result="$(RD_LAUNCH_META_FILE="$meta" session_launch "$wt" "$slug" "$wt/REQUEST.md" "$SL_MODEL" "$backend" "$SL_EFFORT" "$SL_AGENT")"
  reason="$(sed -n 's/^launch-reason=//p' "$meta" | tail -n 1)"
  lock "$slug"
  if [[ "$(row "$slug" launch-token)" == "$token" ]]; then
    put "$slug" launch="$result" launch-tab="$(sed -n 's/^launch-tab=//p' "$meta" | head -n 1)" launch-pane="$(sed -n 's/^launch-pane=//p' "$meta" | head -n 1)" \
      launch-reason="$reason" launch-handoff="$(sed -n 's/^launch-handoff=//p' "$meta" | tail -n 1)"
  fi
  unlock
  case "$result" in
    ok) say "세션 기동 — ok. 이 작업은 $slug 탭이 진행합니다. 이 세션은 다른 일을 할 수 있습니다."; watch_register "$backend" ;;
    unknown) say "세션 기동 — 확인 필요${reason:+ ($reason)}. 확인: $RD task resolve-launch $slug" ;;
    *) say "세션 기동 — $result. 직접 여십시오: $(session_launch_command "$wt" "$slug" "$SL_MODEL" "$SL_EFFORT" "$SL_AGENT")" ;;
  esac
}

# ---------------------------------------------------------------- 재분류

# 커밋 C 가 바꾼 submodule 만 보고 팀 저장소 반영 대상인지 판정한다(rd pr light-check 와 같은 규칙).
#   light-check 는 작업 트리의 submodule 체크아웃도 보므로, 직접 rebase 뒤 맞추지 못한 남의 포인터를 이 줄기의 변경으로 센다.
#   마감은 위 확인에서 C 가 바꾼 submodule 의 체크아웃과 미커밋 변경을 이미 봤으므로 커밋 내용만 본다.
light_check() {  # <C> <줄기가 바꾸기 전 커밋>
  local st g p mode light hit=""
  source "$SCRIPT_DIR/_team_publish_common.sh" || die "팀 저장소 반영 설정을 읽지 못했습니다."
  while IFS=$'\t' read -r st g p; do
    [[ -n "$p" ]] || continue
    mode="$(tp_config "$WT" "$p" mode)" || die "팀 저장소 반영 설정을 판정하지 못했습니다(submodule $p)."
    if [[ "$mode" == pr || "$mode" == push ]]; then hit="$p ($mode)"; break; fi
  done < <(changed_subs "$WT" "$2" "$1")
  if [[ -z "$hit" ]]; then say "반영 대상 없음"; return 0; fi
  [[ "$TIER" != standard ]] || die "팀 저장소에 올릴 submodule 변경이 있습니다($hit). 이 경로에서는 start --repo 로 시작한 작업만 올립니다. 기존 standard 로 바꾸십시오: $RD light upgrade --to standard"
  light="$(tp_config "$WT" "" light)" || die "팀 저장소 반영 설정을 판정하지 못했습니다."
  if [[ "$light" == merge ]]; then say "light 유지 — team_publish.light=merge"; return 0; fi
  say "standard 로 상향 — $hit, team_publish.light=pr"
  die "등급이 올라갑니다. 상향하십시오: $RD light upgrade --to standard"
}

# ---------------------------------------------------------------- finish

# 기본 브랜치를 B 에서 L 로 옮긴다. rc 0 옮김 / 1 사용자 파일과 겹침 등으로 멈춤(안내 출력) / 2 기준이 움직임
land() {  # <B> <L>
  local w out st g p
  w="$(default_wt)"
  if [[ -z "$w" ]]; then git update-ref -m "rd light finish" "refs/heads/$DEFAULT_BRANCH" "$2" "$1" 2>/dev/null && return 0; return 2; fi
  while IFS=$'\t' read -r st g p; do
    [[ -n "$p" ]] || continue
    sub_ready "$w/$p" "$g" "$p" || { err "기본 체크아웃의 submodule 을 맞출 수 없어 반영하지 않았습니다 — $SUB_WHY"; return 1; }
  done < <(changed_subs "$w" "$1" "$2")
  [[ "$(git -C "$w" symbolic-ref -q HEAD)" == "refs/heads/$DEFAULT_BRANCH" && "$(git -C "$w" rev-parse HEAD)" == "$1" ]] || return 2
  if ! out="$(git -C "$w" -c submodule.recurse=false merge --ff-only --no-overwrite-ignore --no-autostash -q "$2" 2>&1)"; then
    [[ "$(git rev-parse "refs/heads/$DEFAULT_BRANCH")" == "$1" ]] || return 2
    err "기본 체크아웃($w)의 파일과 겹쳐 반영하지 않았습니다. 사용자 파일은 그대로입니다:"
    printf '%s\n' "$out" >&2
    return 1
  fi
  [[ "$(git rev-parse "refs/heads/$DEFAULT_BRANCH")" == "$2" ]] && return 0
  err "반영 뒤 기본 브랜치가 예상한 커밋이 아닙니다. 확인: git -C $(printf '%q' "$w") log --oneline -5"
  return 1
}

# 줄기 커밋 C 를 B 위로 옮긴 커밋 L 을 만든다(줄기 worktree 는 바꾸지 않는다). 결과는 LAND_OID. rc 1 충돌
make_landed() {  # <B> <C>
  local tree files sign=()
  printf '%s merge=union\n' "$TIER_LOG" > "$_TMP/attr"
  if ! git -c core.attributesFile="$_TMP/attr" merge-tree --write-tree --name-only --no-messages --merge-base="$2^" "$1" "$2" > "$_TMP/tree" 2> "$_TMP/tree.err"; then
    files="$(sed 1d "$_TMP/tree")"
    if [[ -z "$files" ]]; then err "병합 결과를 만들지 못했습니다: $(head -n 1 "$_TMP/tree.err")"; return 1; fi
    err "기본 브랜치의 새 변경과 충돌합니다. 바뀐 것은 없습니다. 충돌 파일:"
    printf '%s\n' "$files" | sed 's/^/  /' >&2
    err "푸는 순서: 이 worktree 에서 git rebase --onto $DEFAULT_BRANCH $2^ → 충돌을 고치고 git add, git rebase --continue → 고친 영역 검증 → $RD light finish"
    err "submodule 포인터가 충돌하면 그 submodule 안에서 두 커밋을 모두 담은 커밋을 만든 뒤 그 포인터를 git add 하십시오."
    return 1
  fi
  tree="$(head -n 1 "$_TMP/tree")"
  if [[ "$tree" == "$(git rev-parse "$1^{tree}")" ]]; then err "이 커밋의 내용이 이미 기본 브랜치에 있어 반영할 것이 없습니다."; return 1; fi
  [[ "$(git config --type=bool commit.gpgsign 2>/dev/null)" != true ]] || sign=(-S)
  LAND_OID="$(git log -1 --format=%B "$2" | GIT_AUTHOR_NAME="$(git log -1 --format=%an "$2")" GIT_AUTHOR_EMAIL="$(git log -1 --format=%ae "$2")" \
    GIT_AUTHOR_DATE="$(git log -1 --format=%aI "$2")" git commit-tree ${sign[@]+"${sign[@]}"} -p "$1" "$tree")" && [[ -n "$LAND_OID" ]] \
    || { err "반영할 커밋을 만들지 못했습니다."; return 1; }
}

# 반영 뒤 기본 체크아웃의 submodule(L 이 바꾼 것만)을 지금 index 의 gitlink 에 맞추고 landed 를 기록한다. 락을 쥔 채 부른다.
settle() {  # <L>
  local w st g p now blk push=none
  w="$(default_wt)"
  if [[ -n "$w" ]]; then
    while IFS=$'\t' read -r st g p; do
      [[ -n "$p" ]] || continue
      # 중단된 사이 다른 작업이 같은 submodule 을 더 옮겼을 수 있으므로 L 이 아니라 지금 index 를 따른다.
      now="$(git -C "$w" ls-files -s -- ":(literal)$p" | awk '$1=="160000"{print $2; exit}')"
      [[ -n "$now" ]] && _rd_is_repo_root "$w/$p" || continue
      if ! { sub_carry "$w/$p" "$now" "$WT/$p" "$p" "rd-light/$SLUG" && sub_checkout "$w/$p" "$now" "$p"; }; then
        err "기본 브랜치에는 반영했지만 기본 체크아웃의 submodule 을 맞추지 못했습니다 — $SUB_WHY"
        err "해소한 뒤 이 worktree 에서 다시 실행하십시오: $RD light finish"
        return 1
      fi
    done < <(changed_subs "$WT" "$1^" "$1")
  fi
  if [[ "$REMOTE_MODE" == remote ]]; then
    push=pending; blk="$(blockers "$1" "$1" "$ADOPT")"; [[ -z "$blk" ]] || push=held
  fi
  put "$SLUG" state=landed push="$push"
}

# push 판정과 push. 실행할 때마다 새로 판정한다.
publish() {  # <L>
  # 이 함수의 기록(putl)이 락을 못 얻으면 기본 브랜치 반영은 이미 끝난 뒤다. 「바꾼 것 없음」 이 아니라 반영된 커밋과 재실행 방법을 알린다.
  # 다시 실행할 명령은 줄기 worktree 경로와 이번에 받은 채택값을 담는다(채택을 빠뜨리면 재실행이 다시 보류된다).
  local again="cd $(printf '%q' "$WT") && $RD light finish${ADOPT:+ --adopt-ahead $ADOPT}"
  LOCK_FAIL="기본 브랜치 $DEFAULT_BRANCH 에는 이미 반영했습니다(커밋 $(short "$1")). 다른 작업이 락을 쓰는 중이라 push 결과를 기록하지 못했습니다. 잠시 뒤 같은 명령을 다시 실행하면 원격을 확인해 이어서 기록합니다: $again"
  local blk r ref out cmd="$RD light finish"
  if [[ "$REMOTE_MODE" != remote ]]; then putl "$SLUG" push=none; say "로컬 전용 저장소라 push 는 없습니다."; return 0; fi
  fetch_up || { err "원격을 조회하지 못해 push 하지 않았습니다. 기본 브랜치에는 반영됐습니다. 다시 실행: $again"; return 1; }
  if is_anc "$1" "$UPSTREAM"; then putl "$SLUG" push=done; say "push — 완료 (원격에 $(short "$1") 이 있습니다)"; return 0; fi
  blk="$(blockers "$1" "$1" "$ADOPT")"
  if [[ -n "$blk" ]]; then
    putl "$SLUG" push=held
    say "push — 보류. 기본 브랜치에는 반영됐습니다."
    show_blockers "$blk" "$cmd"
    return 0
  fi
  putl "$SLUG" push=pending
  r="$(git config "branch.${DEFAULT_BRANCH}.remote")" || r=origin
  ref="$(git config "branch.${DEFAULT_BRANCH}.merge")" || ref="refs/heads/$DEFAULT_BRANCH"
  if ! { out="$(git push -q --no-follow-tags --recurse-submodules=no "$r" "$1:$ref" 2>&1)" || rd_int_rc $?; }; then
    # 그 사이 다른 줄기의 push 가 이 커밋까지 올렸을 수 있다.
    if fetch_up && is_anc "$1" "$UPSTREAM"; then putl "$SLUG" push=done; say "push — 완료 (다른 작업이 함께 올렸습니다)"; return 0; fi
    err "push 하지 못했습니다. 기본 브랜치에는 반영됐습니다:"; printf '%s\n' "$out" >&2
    err "원인을 해소한 뒤 다시 실행하십시오: $again"
    return 1
  fi
  LOCK_FAIL="push 까지 끝났습니다(기본 브랜치 $DEFAULT_BRANCH 와 원격 모두 커밋 $(short "$1")). 다른 작업이 락을 쓰는 중이라 결과를 기록하지 못했을 뿐입니다. 잠시 뒤 같은 명령을 다시 실행하면 원격을 확인해 기록합니다: $again"
  putl "$SLUG" push=done
  say "push — 완료"
}

cmd_finish() {
  local adopt="" try state c b n cls st g p rc l start approved=0 msg="" from
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --adopt-ahead) [[ -n "${2:-}" ]] || { usage >&2; exit 2; }; adopt="$2"; shift 2 ;;
      --approved) approved=1; shift ;;
      -m) [[ -n "${2:-}" ]] || { usage >&2; exit 2; }; msg="$2"; shift 2 ;;
      *) usage >&2; exit 2 ;;
    esac
  done
  need_default; current_stream; resolve_adopt "$adopt"
  [[ "$approved" == 0 && -z "$msg" ]] || solo_only
  [[ "$BR" == light/* ]] || die "이 줄기는 상향하는 중입니다. 같은 rd light upgrade 명령으로 이어 가십시오."
  start="$(row "$SLUG" start-oid)"
  if [[ "$TIER" == standard ]]; then
    case "$(row "$SLUG" state)" in landed) ;; *) ev finish ;; esac
    if [[ "$KIND" != merge ]]; then solo_finish_pr "$approved" "$msg"; return 0; fi
  fi

  for try in 1 2 3; do
    state="$(row "$SLUG" state)"; l="$(row "$SLUG" landed-oid)"
    if [[ "$state" == landed ]]; then
      c="$(row "$SLUG" source-oid)"; from="$c^"
      if [[ "$TIER" == standard ]]; then
        from="$start"
        [[ "$(git rev-parse HEAD)" == "$c" ]] || err "반영한 뒤 더한 커밋은 올리지 않습니다. 새 줄기로 시작해 옮기십시오. 확인: git log --oneline $(short "$c")..HEAD"
      fi
      heal_stream_subs "$c" "$from"; break
    fi
    if [[ "$state" == landing && -n "$l" ]] && is_anc "$l" "refs/heads/$DEFAULT_BRANCH"; then
      lock "$SLUG"; settle "$l" || exit 1; unlock; break
    fi

    # 1. 줄기 확인
    if [[ "$TIER" == standard ]]; then
      solo_clean; c="$(git rev-parse HEAD)"; solo_ready "$c"; from="$SOLO_B1"
      solo_approve "$approved" "${msg:-$(solo_subject "$from" "$c")} → $DEFAULT_BRANCH"
    else
    [[ -z "$(git status --porcelain --ignore-submodules=all)" ]] || die "커밋하지 않은 변경이 있습니다. 커밋 1개로 만든 뒤 다시 실행하십시오."
    # stage 한 submodule 포인터는 위 검사(--ignore-submodules=all)에 보이지 않는다. 반영하면 커밋에 없는 그 변경이 빠지므로 멈춘다.
    #   stage 하지 않은 체크아웃 불일치(직접 rebase 뒤 남는 것)는 아래 heal_stream_subs 가 맞춘다.
    git diff --cached --quiet --ignore-submodules=none || die "stage 한 변경이 있습니다(submodule 포인터 포함). 커밋에 넣거나 git restore --staged 로 내린 뒤 다시 실행하십시오. 확인: git diff --cached --stat"
    c="$(git rev-parse HEAD)"
    n="$(git rev-list --count "refs/heads/$DEFAULT_BRANCH..$c")"
    [[ "$n" == 1 ]] || die "기본 브랜치에 없는 커밋이 ${n}개입니다. light 줄기는 커밋 1개만 반영합니다. 확인: git log --oneline $DEFAULT_BRANCH..HEAD"
    [[ -z "$start" ]] || ! is_anc "$c" "$start" || die "반영할 커밋이 줄기를 시작하기 전부터 있던 커밋입니다. 이 줄기에서 커밋한 것이 없습니다."
    git rev-parse -q --verify "$c^2" >/dev/null && die "병합 커밋은 반영하지 않습니다. 커밋 1개로 다시 만드십시오."
    from="$c^"
    fi
    while IFS=$'\t' read -r st g p; do
      [[ -n "$p" ]] || continue
      [[ "$st" == M ]] || die "submodule 추가·삭제는 light 가 아닙니다: $p. 상향하십시오: $RD light upgrade --to standard"
      [[ "$(git -C "$WT/$p" rev-parse HEAD 2>/dev/null)" == "$g" ]] || die "submodule $p 의 체크아웃이 커밋한 포인터와 다릅니다. 포인터를 커밋에 맞춘 뒤 다시 실행하십시오."
    done < <(changed_subs "$WT" "$from" "$c")
    while IFS=$'\t' read -r g p; do
      [[ -n "$p" ]] && _rd_is_repo_root "$WT/$p" || continue
      sub_clean_rec "$WT/$p" "$p" || die "submodule $SUB_WHY 안에 커밋하지 않은 변경이 있습니다. 확인: git -C $(printf '%q' "$WT/$SUB_WHY") status --short"
    done < <(tree_subs "$WT" "$c")
    heal_stream_subs "$c" "$from"
    light_check "$c" "$from"

    # 2·3. 기준 B 와 원격 비교
    fetch_up || die "원격을 조회하지 못해 반영하지 않았습니다. 다시 실행하십시오: $RD light finish"
    lock "$SLUG"
    b="$(git rev-parse "refs/heads/$DEFAULT_BRANCH")"
    if [[ "$REMOTE_MODE" == remote ]]; then
      cls="$(classify_ahead_commits "$b" "$UPSTREAM")" || die "기본 브랜치와 원격을 비교하지 못했습니다."
      case "${cls##*decision=}" in
        handover-behind) die "기본 브랜치가 원격보다 뒤처져 반영하지 않았습니다. 기본 체크아웃을 최신으로 만든 뒤 다시 실행하십시오." ;;
        handover-diverged) die "기본 브랜치와 원격이 갈라져 반영하지 않았습니다. 정리한 뒤 다시 실행하십시오." ;;
        no-upstream) die "기본 브랜치에 upstream 이 없어 반영하지 않았습니다." ;;
      esac
    fi
    # 4·5. L 을 만들고 submodule 커밋을 옮긴 뒤 의도를 기록
    if [[ "$TIER" == standard ]]; then solo_make_landed "$b" "$c" "$msg"; else make_landed "$b" "$c" || exit 1; fi
    l="$LAND_OID"
    g="$(default_wt)"
    while IFS=$'\t' read -r st n p; do
      [[ -n "$p" ]] || continue
      _rd_is_repo_root "${g:-$MAIN_WT}/$p" || die "기본 체크아웃의 submodule $p 가 초기화되지 않아 커밋을 옮길 수 없습니다. 기본 체크아웃에서: $RD submodule init $p"
      sub_carry "${g:-$MAIN_WT}/$p" "$n" "$WT/$p" "$p" "rd-light/$SLUG" || die "submodule 커밋을 옮기지 못해 반영하지 않았습니다 — $SUB_WHY"
    done < <(changed_subs "$WT" "$b" "$l")
    put "$SLUG" state=landing source-oid="$c" landed-oid="$l"
    [[ "$TIER" != standard || "$REMOTE_MODE" != remote ]] || put "$SLUG" approved="$l"
    # 6. 반영
    rc=0; land "$b" "$l" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
      say "기본 브랜치 $DEFAULT_BRANCH 에 반영했습니다: $(git log -1 --format='%h %s' "$l")"
      settle "$l" || exit 1
      unlock; [[ "$TIER" != standard ]] || ev landed
      break
    fi
    unlock
    if [[ "$rc" -eq 1 ]]; then err "해소한 뒤 다시 실행하십시오: $RD light finish"; exit 1; fi
    [[ "$try" -lt 3 ]] || die "반영하는 동안 기본 체크아웃의 브랜치나 커밋이 계속 바뀌어 멈췄습니다. 기본 체크아웃이 $DEFAULT_BRANCH 인지 확인한 뒤 다시 실행하십시오."
    say "기본 체크아웃이 움직여 처음부터 다시 판정합니다."
  done

  l="$(row "$SLUG" landed-oid)"
  # 원격을 쓰지 않는 상태에서 반영했으면 발행 승인을 거치지 않았다. 원격에 올리기 전에 확인한다.
  if [[ "$TIER" == standard && "$REMOTE_MODE" == remote && "$(row "$SLUG" approved)" != "$l" && "$(row "$SLUG" push)" != done ]]; then
    solo_approve "$approved" "$(git log -1 --format=%s "$l") → $DEFAULT_BRANCH"; putl "$SLUG" approved="$l"
  fi
  publish "$l" || exit 1
  [[ "$TIER" != standard ]] || solo_close_issues "$l"
  say "커밋: $l"
  say "정리는 기본 체크아웃에서 $RD task list 를 실행할 때 합니다."
}

# ---------------------------------------------------------------- upgrade

cmd_upgrade() {
  local to="" sfr="-" adopt="" size mb n own="-" blk tip kv=() k v f start cmd ag
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --to) to="${2:-}"; shift 2 || { usage >&2; exit 2; } ;;
      --source-fr) sfr="${2:-}"; shift 2 || { usage >&2; exit 2; } ;;
      --adopt-ahead) adopt="${2:-}"; shift 2 || { usage >&2; exit 2; } ;;
      *) usage >&2; exit 2 ;;
    esac
  done
  case "$to" in standard) size=small ;; full) size=large ;; *) usage >&2; exit 2 ;; esac
  [[ -n "$sfr" ]] || { usage >&2; exit 2; }
  need_default; current_stream; resolve_adopt "$adopt"
  case "$(row "$SLUG" state)" in
    pr) die "이미 PR 을 열었습니다: $(row "$SLUG" pr-url). 범위를 키우려면 PR 을 어떻게 할지 사용자에게 먼저 물으십시오." ;;
    landing|landed) [[ "$TIER" == standard ]] && ! solo_landed || die "이미 기본 브랜치에 반영했거나 반영하는 중입니다. 반영한 커밋의 등급이 틀렸으면 WORKFLOW.md 의 「사후 발견」 절차를 따르십시오." ;;
  esac
  if [[ "$KIND" == team ]]; then
    say "팀 저장소 작업은 자동으로 올리지 않습니다. 바꾼 것은 없습니다."
    say "기록: $WT/$SOLO_REC_REL / 팀 저장소 브랜치: $BR ($CODE)"
    say "기본 체크아웃에서 새 작업으로 시작하고 이 브랜치의 커밋을 가져오십시오: cd $(printf '%q' "$MAIN_WT") && bash rd-workflow/scripts/lifecycle/promote.sh --short-title $SLUG-$to --size $size --source-fr $(printf '%q' "$sfr") --handoff $(printf '%q' "$WT/$SOLO_REC_REL")"
    exit 1
  fi
  # 올린 뒤의 정리는 .lifecycle/light-review 를 옮기지 않으므로, 아무것도 바꾸기 전에 사본을 만든다.
  if [[ "$TIER" == standard && "$BR" == light/* ]]; then solo_keep "$WT/$SOLO_REC_REL"; fi
  start="$(row "$SLUG" start-oid)"; tip="$(git rev-parse HEAD)"
  mb="$(git merge-base "$tip" "refs/heads/$DEFAULT_BRANCH")" || die "기본 브랜치와의 공통 조상을 찾지 못했습니다."
  cmd="$RD light upgrade --to $to --source-fr $(printf '%q' "$sfr")"

  if [[ "$BR" == light/* ]]; then
    # 착수 표시(원격 fr/<slug>)는 조상까지 올리므로, 채택하지 않은 커밋이 줄기에서 닿으면 아무것도 바꾸기 전에 멈춘다.
    if [[ "$REMOTE_MODE" == remote ]]; then
      [[ -n "$UPSTREAM" ]] || die "기본 브랜치에 upstream 이 없어 상향하지 않았습니다."
      fetch_up || die "원격을 조회하지 못해 상향하지 않았습니다. 다시 실행하십시오: $cmd"
      n="$(git rev-list --count "$mb..$tip")"
      if [[ "$TIER" == standard ]]; then
        # 줄기에 직접 쌓은 커밋: 시작 커밋부터 첫 부모만 따라간 것 가운데 다른 로컬 브랜치에 없는 것.
        own="$(git rev-list --first-parent "$start..$tip" | while IFS= read -r v; do
          [[ -n "$(git for-each-ref --contains "$v" --format='%(refname)' refs/heads | grep -vxF "refs/heads/$BR")" ]] || printf '%s ' "$v"; done)"
      elif [[ "$n" == 1 ]] && ! is_anc "$tip" "$start"; then own="$tip"; fi
      blk="$(blockers "$tip" "$own" "$ADOPT")"
      if [[ -n "$blk" ]]; then show_blockers "$blk" "$cmd"; die "상향하지 않았습니다. 줄기는 그대로입니다."; fi
    fi
    git branch -m "$BR" "fr/$SLUG" || die "브랜치 이름을 fr/$SLUG 로 바꾸지 못했습니다."
  fi
  f="$(session_handoff_file_path "$WT")"
  if [[ -s "$f" ]]; then cp "$f" "$_TMP/handoff.md"; else printf '# 인계 — light 줄기 %s 에서 상향\n' "$SLUG" > "$_TMP/handoff.md"; fi
  # 같은 세션이 이어 가므로 promote 가 새 세션을 띄우지 않게 한다. 실행 AI 도 이 줄기의 것을 넘긴다 — 넘기지 않으면 promote 가
  #   models.json 으로 다시 정해, 이어 가는 세션과 다른 값을 작업 색인에 남긴다(리뷰어 순환이 그 값으로 작업 AI 계열을 뺀다).
  ag="$(row "$SLUG" agent)"
  if ! ( cd "$MAIN_WT" && project_root="$MAIN_WT" RD_CHILD_SESSION=1 bash "$MAIN_WT/rd-workflow/scripts/lifecycle/promote.sh" \
           --short-title "$SLUG" --size "$size" --source-fr "$sfr" --handoff "$_TMP/handoff.md" --agent "${ag:-claude}" ) > "$_TMP/promote.out" 2>&1; then
    cat "$_TMP/promote.out" >&2
    die "작업 상태를 만들지 못했습니다. 변경은 이 worktree 에 그대로 있습니다. 원인을 해소한 뒤 같은 명령으로 이어 가십시오: $cmd"
  fi
  # promote 가 원격 착수 표시(fr/<slug>)를 올리지 못하면 경고만 내고 성공한다. 그 경고와 복구 명령을 사용자에게 보인다.
  if grep -q '착수 표시를 원격에 올리지 못했습니다\|원격 중복 확인을 하지 못했습니다' "$_TMP/promote.out"; then
    grep '^promote: 중복 확인 경고' "$_TMP/promote.out" >&2
    err "다른 clone 은 이 작업이 시작된 것을 모릅니다. 작업은 이 탭에서 이어 가도 됩니다."
    err "원인을 해소한 뒤 기본 체크아웃에서 실행하면 착수 표시를 다시 올립니다(이미 진행 중이라는 안내와 함께 끝나는 것이 정상입니다):"
    err "  cd $(printf '%q' "$MAIN_WT") && RD_CHILD_SESSION=1 bash rd-workflow/scripts/lifecycle/promote.sh --short-title $SLUG --size $size --source-fr $(printf '%q' "$sfr")"
  fi
  ( project_root="$WT" bash "$WT/rd-workflow/scripts/rd" task set-base "$mb" ) >/dev/null || die "작업 시작 커밋을 기록하지 못했습니다. 같은 명령으로 이어 가십시오: $cmd"
  lock "$SLUG"
  for k in launch launch-token launch-backend launch-tab launch-pane launch-reason launch-handoff caller-backend caller-id; do
    v="$(row "$SLUG" "$k")"; [[ -z "$v" ]] || kv+=("$k=$v")
  done
  ( TASKS_INDEX_NAME=tasks.local; tasks_index_upsert "$SLUG" ${kv[@]+"${kv[@]}"} ) && tasks_index_remove "$SLUG" \
    || die "기동 정보를 작업 색인으로 옮기지 못했습니다. 같은 명령으로 이어 가십시오: $cmd"
  unlock
  say "$TIER → $to 상향. 이 worktree 와 탭에서 이어 갑니다(fr/$SLUG)."
  say "최초 등급: $TIER / baseline HEAD: $start / Source FR: $sfr"
  if [[ "$to" == standard ]]; then
    say "다음: /small-task-implement 의 「light 줄기에서 상향한 작업」 이어받기"
  else
    say "다음: REQUEST.md 를 쓰고 /request-to-reviewed-plan. spec/plan review 가 끝날 때까지 구현을 더 하지 않습니다."
  fi
}

# ---------------------------------------------------------------- list (rd task list 가 부른다)

# 끝난 줄기 하나를 정리한다. 락을 쥔 채 부른다. 지우지 않으면 사유를 NOTE 에 둔다. rc 0 지움 / 1 남김
sweep_one() {  # <slug> <탭을 닫을 작업|빈 값>
  local s="$1" br wt c l orc why="" i rc=0 info repo
  NOTE=""; repo="$(row "$s" repo)"
  br="$(row "$s" fr-branch)"; wt="$(row "$s" worktree-path)"; c="$(row "$s" source-oid)"; l="$(row "$s" landed-oid)"
  if ! git -C "$MAIN_WT${repo:+/$repo}" show-ref --verify --quiet "refs/heads/$br" && [[ ! -d "$wt" ]]; then tasks_index_remove "$s"; return $?; fi
  if [[ "$(row "$s" state)" == pr ]]; then
    solo_sweep_ok "$s" || return 1
  else
  [[ "$(row "$s" state)" == landed && -n "$c" && -n "$l" ]] || return 1
  [[ "$(git rev-parse -q --verify "refs/heads/$br")" == "$c" ]] || { NOTE="반영한 뒤 브랜치 $br 가 바뀌어 지우지 않음"; return 1; }
  is_anc "$l" "refs/heads/$DEFAULT_BRANCH" || { NOTE="기본 브랜치에 반영한 커밋이 없어 지우지 않음"; return 1; }
  if [[ "$REMOTE_MODE" == remote ]]; then [[ -n "$UPSTREAM" ]] && is_anc "$l" "$UPSTREAM" || return 1; fi
  fi
  if [[ -d "$wt" && "$(row "$s" tier)" == standard ]] && ! solo_kept "$wt" "$(solo_keep_dir "$s")"; then
    NOTE="사본을 만든 뒤 바뀐 기록이나 리뷰 세션이 있어 지우지 않음. 사본을 맞춘 뒤 $RD task list 를 다시 실행: cp $(printf '%q' "$wt/$SOLO_REC_REL") $(printf '%q' "$(solo_keep_dir "$s")/handoff.md") && cp -R $(printf '%q' "$wt/$SOLO_REVIEW_REL/.") $(printf '%q' "$(solo_keep_dir "$s")/review/")"; return 1
  fi
  if [[ -d "$wt" ]]; then solo_heads_kept "$wt" "$repo" || return 1; fi
  if [[ -d "$wt" ]]; then
    if [[ -n "$(git -C "$wt" status --porcelain --ignore-submodules=all 2>/dev/null || echo x)" ]]; then NOTE="미커밋 변경이 있어 지우지 않음 ($wt)"; return 1; fi
    if [[ -z "$repo" && -n "$(git -C "$wt" status --porcelain 2>/dev/null)" ]]; then
      NOTE="submodule 체크아웃이 어긋나 지우지 않음. 실행: cd $(printf '%q' "$wt") && $RD light finish"; return 1
    fi
    orc=0; tasks_path_occupied "$wt" || orc=$?
    if [[ "$orc" -eq 0 ]]; then
      if [[ -n "$2" && "$2" != "$s" ]]; then NOTE="다른 작업의 마감 정리라 탭을 닫지 않음"; return 1; fi
      rc=0; why="$(session_tab_close_if_ended "$s")" || rc=$?
      # hc 탭을 닫지 못했으면 사유와 함께 닫을 곳(앱의 탭 이름, 보이지 않으면 hc attach 대상)을 알린다.
      [[ "$(row "$s" launch-backend)" != hc ]] || why="${why%% — *}. herdr app 의 $s 탭(보이지 않으면 hc attach $(_session_launch_agent_name "$s"))을 직접 닫아 주십시오"
      if [[ "$rc" -eq 1 ]]; then NOTE="세션이 열려 있음 — $why. 닫은 뒤 $RD task list 를 다시 실행"; return 1; fi
      for ((i = 0; i < 10; i++)); do sleep 0.5; orc=0; tasks_path_occupied "$wt" || orc=$?; [[ "$orc" -eq 0 ]] || break; done
    fi
    if [[ "$orc" -eq 0 ]]; then NOTE="세션이 $wt 안에 있음. 닫은 뒤 $RD task list 를 다시 실행"; return 1; fi
    [[ "$orc" -eq 1 ]] || { NOTE="세션이 있는지 판정하지 못함(${TASKS_OCCUPIED_REASON:-알 수 없음})"; return 1; }
    if [[ -n "$repo" ]]; then solo_sweep_team_wt "$s" "$wt" || return 1; fi
    rc=0; info="$(rd_worktree_remove_safe "$wt")" || rc=$?
    if [[ "$rc" -eq 1 ]]; then info="$(rd_worktree_hold_info "${info%%$'\t'*}" "${info#*$'\t'}" "$wt")"; NOTE="${info%%$'\t'*}. 확인: ${info#*$'\t'}"; return 1; fi
    [[ "$rc" -eq 0 ]] || { NOTE="worktree 제거 실패 (${info//$'\n'/ })"; return 1; }
  fi
  git -C "$MAIN_WT${repo:+/$repo}" update-ref -d "refs/heads/$br" "$c" 2>/dev/null || { NOTE="브랜치 $br 를 지우지 못함"; return 1; }
  tasks_index_remove "$s"
}

cmd_list() {
  local only="" s rows="" notes="" st push next here wt la todo rv tip url
  [[ "${1:-}" != --close-tab-only ]] || only="${2:-}"
  [[ -f "$(tasks_index_path)" && -n "$(tasks_index_all_slugs)" ]] || return 0
  here="$(pwd -P)"
  if [[ "$here" == "$MAIN_WT" && -n "$DEFAULT_BRANCH" ]]; then
    while IFS= read -r s; do
      [[ -n "$s" ]] || continue
      if ! tasks_lock_acquire rd-light-list "$s" 2>/dev/null; then notes="${notes}정리를 건너뜀: ${s} — 다른 명령이 작업 락을 쓰는 중"$'\n'; continue; fi
      todo=""; [[ "$(row "$s" kind)" != team ]] || todo="$(solo_fr_todo "$s")"
      if sweep_one "$s" "$only"; then notes="$notes${todo:+$todo$'\n'}"; notes="${notes}정리됨: ${s} — light 줄기의 worktree·브랜치·기록 제거"$'\n'
      elif [[ -n "$NOTE" ]]; then notes="${notes}정리 보류: ${s} — ${NOTE}"$'\n'; fi
      unlock
    done < <(tasks_index_all_slugs)
  fi
  while IFS= read -r s; do
    [[ -n "$s" ]] || continue
    wt="$(row "$s" worktree-path)"; push="$(row "$s" push)"; la="$(row "$s" launch)"; next="-"
    case "$(row "$s" state)" in
      landing) st="반영 중단"; next="$s 탭에서 $RD light finish" ;;
      landed) st="반영됨"
        case "$push" in
          pending|held) next="$s 탭에서 $RD light finish" ;;
          *) next="기본 체크아웃에서 $RD task list" ;;
        esac ;;
      *) st="진행 중"; rv="$(row "$s" reviewed-oid)"; tip="$(git -C "$wt/$(row "$s" repo)" rev-parse -q --verify HEAD 2>/dev/null)"; url="$(row "$s" pr-url)"
        if [[ -n "$rv" && "$rv" == "$tip" ]]; then st="리뷰 끝"; next="$s 탭에서 $RD light finish"; fi
        # PR 을 연 뒤 올리지 않은 새 커밋이 없을 때만 검토를 기다리는 것이다. 새 커밋이 있으면 위 상태에 PR 주소를 붙인다.
        if [[ -n "$url" && "$(row "$s" source-oid)" == "$tip" ]]; then st="PR 검토 중"; next="$url — 병합되면 기본 체크아웃에서 $RD task list, 고칠 것이 있으면 $s 탭"
        elif [[ -n "$url" ]]; then st="$st(수정)"; [[ "$next" == - ]] && next="$url" || next="$next — $url"; fi
        case "$la" in
          ok) ;;
          failed|none) next="$(session_launch_command "$wt" "$s" "" "" "$(row "$s" agent)")" ;;
          *) next="$RD task resolve-launch $s" ;;
        esac ;;
    esac
    case "$push" in pending) push="대기" ;; held) push="보류" ;; done) push="완료" ;; none) push="없음" ;; *) push="-" ;; esac
    rows="${rows}${s}"$'\t'"${st}"$'\t'"${wt}"$'\t'"$(task_launch_label "$la")"$'\t'"${push}"$'\t'"${next}"$'\n'
  done < <(tasks_index_all_slugs)
  if [[ -n "$rows" ]]; then
    printf '\nlight 줄기\n'
    { printf '작업\t상태\tworktree\t세션\tpush\t다음 행동\n'; printf '%s' "$rows"; } | { column -t -s $'\t' 2>/dev/null || cat; }
  fi
  [[ -z "$notes" ]] || printf '\n%s' "$notes"
}

case "${1:-}" in
  check) shift; cmd_check ;;
  start) shift; cmd_start "$@" ;;
  finish) shift; cmd_finish "$@" ;;
  verify) shift; cmd_verify "$@" ;;
  review) shift; cmd_review "$@" ;;
  upgrade) shift; cmd_upgrade "$@" ;;
  list) shift; cmd_list "$@" ;;
  -h|--help) usage ;;
  *) usage >&2; exit 2 ;;
esac
leave
