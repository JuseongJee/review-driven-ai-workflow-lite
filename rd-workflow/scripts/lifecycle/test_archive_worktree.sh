#!/usr/bin/env bash
# test_archive_worktree.sh — archive.sh 를 작업 worktree/제3 worktree 에서 호출하는
# 경로(Task 6, spec D5·D8·D13)를 검증한다.
set -euo pipefail
trap 'ec=$?; echo "  FAIL: 스위트가 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
DONE=0
_ast_cleanup=()
_suite_on_exit() {
  local _ec=$? _d
  for _d in ${_ast_cleanup[@]+"${_ast_cleanup[@]}"}; do [[ -z "$_d" ]] || rm -rf "$_d"; done
  [[ "$DONE" == 1 ]] || echo "  FAIL: 스위트가 결과줄 없이 rc=${_ec} 로 중단됐습니다 (조용한 중단 — 마지막 PASS 줄 다음을 보십시오)" >&2
}
trap _suite_on_exit EXIT

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# 템플릿 .gitignore — 호스트 프로젝트 루트의 .gitignore 가 아니라 빌드가 함께 내보낸 사본을 씁니다(Issue 62, _template_gitignore.sh).
source "$SCRIPT_DIR/../_template_gitignore.sh"
TEMPLATE_GITIGNORE="$(rd_template_gitignore "$SCRIPT_DIR/..")" || exit 1

# **실제 herdr 호출 차단 (파일 전체 적용).** 이 스위트는 promote.sh 를 여러 번 호출하고,
# 재설계된 promote.sh 는 session_launch 를 호출한다. 이 세션 자체가 herdr pane 안에서
# 돌면 HERDR_ENV=1 이 하위 프로세스로 상속되어, 임시 fixture 에서 promote 를 실행하는
# 것만으로 실제 herdr pane split/agent start 가 발생한다(2026-09-15 실측 사고).
# 첫 테스트 케이스보다 앞에서 export 한다 — 서브셸은 export 된 값을 그대로 물려받으므로
# 이 파일의 모든 케이스에 적용된다.
# herdr app(HC_TERMINAL_ID)도 같은 이유로 비운다.
export HERDR_ENV=
export HC_TERMINAL_ID=
export ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE=
export RD_CHILD_SESSION=1
# 바깥 셸의 project_root·TASK_STATE_PATH 를 물려받지 않는다. promote.sh·_state_common.sh 는
# 두 값이 있으면 그 값을 루트·상태 파일로 쓰므로, 상속되면 fixture 가 아니라 바깥 저장소를
# 고친다(2026-10-29 실제 저장소에 fr/alpha·fr/beta·fr/delta 가 생긴 사고).
unset project_root TASK_STATE_PATH

# 점유 판정이 시험 셸과 점유 대역만 대조하게 하는 대역 ps 를 PATH 앞에 둔다(_test_fake_ps.sh).
# 대역 디렉터리는 fixture 저장소 밖에 둔다(기본 체크아웃 미커밋 판정에 섞이지 않게).
source "$SCRIPT_DIR/_test_fake_ps.sh"
PS_STUB_DIR="$(mktemp -d)" || { echo "$(basename "$0"): 대역 ps 디렉터리 생성 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_ast_cleanup+=("$PS_STUB_DIR")
rd_test_write_own_ps "$PS_STUB_DIR" || exit 1
export PATH="$PS_STUB_DIR:$PATH"

# **실제 gh 호출 차단 (파일 전체 적용).** archive.sh 는 원격 발행 뒤 Source FR 에 연결된 Issue 를 issue_queue.sh 로
# 닫는다. issue_queue.sh 는 gh 를 RD_GH 로 정하므로, 첫 사례보다 앞에서 가짜 gh 를 export 한다(실제 GitHub 에 쓰지 않는다).
# 가짜 gh 는 호출마다 인자 전체를 gh.log 에 한 줄로 남긴다. 키: `api repos/o/r/issues/N` → api_repos_o_r_issues_N,
# `issue <sub> N` → issue_<sub>_N. fail/<키> 가 있으면 실패(rc 1), resp/<키> 가 있으면 그 내용을 낸다.
GHF="$(mktemp -d)" || { echo "test_archive_worktree.sh: 가짜 gh 디렉터리 생성 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_ast_cleanup+=("$GHF")
mkdir -p "$GHF/resp" "$GHF/fail"
: > "$GHF/gh.log"
cat > "$GHF/gh" <<'FAKE_GH_EOF'
#!/usr/bin/env bash
D="${FAKE_GH_DIR:?}"
printf '%s\n' "$*" >> "$D/gh.log"
cmd="${1:-}"
case "$cmd" in
  api)
    shift; p=""
    while [ $# -gt 0 ]; do
      case "$1" in --hostname|--jq) shift 2 ;; -*) shift ;; *) [ -z "$p" ] && p="$1"; shift ;; esac
    done
    k="api_${p//[^A-Za-z0-9.]/_}" ;;
  issue) k="issue_${2:-}_${3:-}" ;;
  *) k="other" ;;
esac
[ -f "$D/fail/$k" ] && { echo "fake gh: $k 실패" >&2; exit 1; }
if [ -f "$D/resp/$k" ]; then cat "$D/resp/$k"
elif [ "$cmd" = api ]; then echo "fake gh: 응답 없음 $k" >&2; exit 1
fi
exit 0
FAKE_GH_EOF
chmod +x "$GHF/gh"
export RD_GH="$GHF/gh" FAKE_GH_DIR="$GHF" RD_ISSUE_LEDGER="$GHF/ledger.tsv"
gh_reset() {  # 호출 로그·실패 표식을 비운다
  local f
  : > "$GHF/gh.log"
  for f in "$GHF"/fail/*; do [[ -e "$f" ]] && rm -f "$f"; done
  return 0
}
gh_issue() { printf '{"state":"%s","assignees":[]}\n' "$2" > "$GHF/resp/api_repos_o_r_issues_$1"; }  # gh_issue <N> <open|closed>
gh_fail() { : > "$GHF/fail/$1"; }
gh_count() { grep -cF -e "$1" "$GHF/gh.log" || true; }  # gh_count <고정 문자열> — 그 문자열이 든 호출 줄 수

PASS=0; FAIL=0
pass() { PASS=$((PASS+1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL+1)); echo "  FAIL: $1" >&2; }
# sed_inplace <sed 식> <파일> — `sed -i '식' 파일` 은 macOS 기본 sed 에서 실패하므로 임시 파일을 거쳐 바꾼다.
sed_inplace() { sed -e "$1" "$2" > "$2.sedtmp" && mv "$2.sedtmp" "$2"; }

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

# 구간 나눠 실행 — self_test.sh 가 이 파일을 구간마다 따로 스텝으로 등록해 동시에 돌린다(`--part <번호>`).
# 인자가 없으면 모든 구간을 차례로 돈다. 구간끼리는 상태를 나누지 않으며, 여러 구간이 쓰는 도우미 함수·라이브러리는 게이트 밖에 둔다.
# 모르는 구간 번호는 단언 0건으로 PASS 하지 않게 실패로 끝낸다.
RD_TEST_PARTS="1 2 3 4"
RD_TEST_PART=""
if [[ "${1:-}" == --part ]]; then
  RD_TEST_PART="${2:-}"
  case " $RD_TEST_PARTS " in
    *" $RD_TEST_PART "*) [[ -n "$RD_TEST_PART" ]] || { echo "test_archive_worktree.sh: --part 에 구간 번호가 없습니다 (구간: $RD_TEST_PARTS)" >&2; exit 2; } ;;
    *) echo "test_archive_worktree.sh: 알 수 없는 구간입니다: '$RD_TEST_PART' (구간: $RD_TEST_PARTS)" >&2; exit 2 ;;
  esac
elif [[ $# -gt 0 ]]; then
  echo "test_archive_worktree.sh: 알 수 없는 인자입니다: $* (사용법: test_archive_worktree.sh [--part <번호>])" >&2; exit 2
fi
_in_part() { [[ -z "$RD_TEST_PART" || "$RD_TEST_PART" == "$1" ]]; }

# ── 여러 구간이 쓰는 도우미 ──
# aw_entries <출력> — archive 의 정리 잔여 블록을 항목마다 「종류<TAB>사유<TAB>복구」 한 줄로 낸다.
aw_entries() {
  printf '%s\n' "$1" | awk '
    /^archive:   \[[a-z-]+\] / { k = $2; gsub(/[][]/, "", k); r = ""; next }
    k != "" && /^archive:     사유: / { r = $0; sub(/^archive:     사유: /, "", r); next }
    k != "" && /^archive:     복구: / { c = $0; sub(/^archive:     복구: /, "", c); print k "\t" r "\t" c; k = ""; next }'
}
# aw_deferred_only <출력> <라벨> — 남은 worktree 가 지연 정리 대상뿐이면 정리 잔여는 worktree·local-branch 순서로 2건이고,
# 항목마다 사유가 정리 주체를 밝히고 수동 정리를 요구하지 않으며 복구가 기본 체크아웃의 rd task list 다. 없으면 새는 실수: 브랜치 등록 잔존 항목이
# 「locked·경로 이상」 으로 원인을 잘못 짚거나 local-branch 항목이 수동 정리를 요구하거나 한 항목에 정리 주체가 빠져,
# 작업 세션이 그 안내를 사용자에게 옮긴다.
#   <기본 체크아웃> 은 그 fixture 의 기본 체크아웃 — 복구 명령 전체를 그 경로의 cd 로 비교한다(작업 worktree 로 cd 하면
#   rd task list 가 기본 체크아웃에서 실행하라며 정리하지 않는다).
aw_deferred_only() {  # aw_deferred_only <출력> <라벨> <기본 체크아웃>
  local l="$2" want_c e k r c n=0 kinds="" ok=1
  want_c="cd $(printf '%q' "$3") && bash rd-workflow/scripts/rd task list"
  e="$(aw_entries "$1")"
  while IFS=$'\t' read -r k r c; do
    [[ -z "$k" ]] && continue
    n=$((n + 1)); kinds="${kinds}${k},"
    [[ "$r" == *"호출 세션(호출 세션이 없으면 사용자)이 기본 체크아웃에서 실행하는 rd task list 가 worktree 와 로컬 브랜치를 함께 정리합니다"* \
      && "$r" != *"수동으로 정리하십시오"* \
      && "$c" == "$want_c" ]] || ok=0
  done <<<"$e"
  [[ "$n" -eq 2 && "$kinds" == "worktree,local-branch," && "$ok" -eq 1 ]] \
    && pass "$l: 정리 잔여는 지연 정리 worktree·브랜치 2건이고 항목마다 정리 주체와 rd task list 를 밝히며 수동 정리를 요구하지 않는다" \
    || fail "$l: 지연 정리 잔여 — $e"
}
# ap_repo <dir> <기준 short-title> — T8 과 같은 모양의 기준 저장소를 만든다(커밋 1개, 원격 없음).
ap_repo() {
  local d="$1" st="$2"
  mkdir -p "$d/rd-workflow"
  cp -R "$SCRIPT_DIR/.." "$d/rd-workflow/scripts"
  git -C "$d" init -q -b main
  git -C "$d" config user.email t@t && git -C "$d" config user.name t
  mkdir -p "$d/rd-workflow-workspace/.lifecycle" "$d/rd-workflow-workspace/backlog/items"
  cp "$TEMPLATE_GITIGNORE" "$d/.gitignore"
  bash -c "source '$SCRIPT_DIR/_lifecycle_common.sh'; emit_current_task_baseline" > "$d/CURRENT_TASK.md"
  printf 'schema=1\nshort-title=%s\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=null\n' "$st" \
    > "$d/rd-workflow-workspace/.lifecycle/task-state"
  printf '# Change Request\n\n## Source FR\n-\n' > "$d/REQUEST.md"
  git -C "$d" add -A && git -C "$d" commit -q -m seed
}
ap_item() {  # ap_item <저장소> <이름> <github-issue 값> — FR 상세 파일을 만든다(커밋은 호출부)
  printf '# %s\n\n- status: idea\n- github-issue: %s\n' "$2" "$3" > "$1/rd-workflow-workspace/backlog/items/$2.md"
}
ap_promote() {  # ap_promote <저장소> <slug> — worktree 작업을 만들고 작업 커밋을 하나 얹는다
  ( cd "$1" && bash rd-workflow/scripts/lifecycle/promote.sh --short-title "$2" --size large --source-fr - ) >/dev/null 2>&1
  printf 'work-%s\n' "$2" > "$1/.worktrees/$2/src-$2.txt"
  git -C "$1/.worktrees/$2" add -A
  git -C "$1/.worktrees/$2" commit -q -m "구현: $2"
}
ap_set_field() {  # ap_set_field <worktree> <key> <value> — 작업 worktree 의 task-state 한 칸을 바꿔 커밋한다
  local f="$1/rd-workflow-workspace/.lifecycle/task-state"
  awk -F'=' -v k="$2" -v v="$3" 'BEGIN{OFS="="} $1==k{print k "=" v; next} {print}' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  git -C "$1" add -A
  git -C "$1" commit -q -m "progress: $2"
}
ap_archive() {  # ap_archive <cwd> [추가 인자...] — 출력은 ap_out, 종료코드는 ap_rc
  local d="$1"; shift
  ap_rc=0
  ap_out="$( cd "$d" && bash rd-workflow/scripts/lifecycle/archive.sh "$@" --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )" || ap_rc=$?
}

# ── 구간 1: 기본 저장소 하나(alpha·beta·delta)를 이어 쓰는 archive 시나리오 ──
if _in_part 1; then
REPO="$(mktemp -d)" || { echo "test_archive_worktree.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$REPO" && -d "$REPO" ]] || { echo "test_archive_worktree.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
# macOS /var → /private/var 심링크 때문에 mktemp 경로와 git 절대경로의 표현이 다르다.
# 문자열 비교를 하는 케이스가 있으므로 정규화해 둔다.
REPO="$(cd "$REPO" && pwd -P)"
_ast_cleanup+=("$REPO")

ARCHIVE_SH="$REPO/rd-workflow/scripts/lifecycle/archive.sh"

# 실배포와 같은 진입점(archive.sh · rd-workflow/scripts/rd · promote.sh)을 그대로
# 호출해야 하므로, $REPO 는 이 dev repo 의 scripts/ 트리를 그대로 복사해 갖는다.
mkdir -p "$REPO/rd-workflow"
cp -R "$SCRIPT_DIR/.." "$REPO/rd-workflow/scripts"
git -C "$REPO" init -q -b main
git -C "$REPO" config user.email t@t && git -C "$REPO" config user.name t
mkdir -p "$REPO/rd-workflow-workspace/.lifecycle" "$REPO/rd-workflow-workspace/backlog/items"
# 실배포 .gitignore 를 그대로 쓴다(로컬 우회를 만들지 않는다) — `.worktrees/` 와
# `rd-workflow-workspace/.lifecycle/review-skip-audit.log` 둘 다 이미 실배포
# `_ROOT_FILES/.gitignore` 에 있다. 후자가 없으면 --force-skip-review-check 로 archive
# 를 여러 번 연속 호출할 때(이 스위트의 핵심 시나리오) 그 로그가 untracked 로 쌓여
# 다음 archive 호출의 clean 검증(Step 0)을 방해한다 — fixture 를 손으로 고치는 대신
# 실배포 .gitignore 자체를 고쳤다.
cp "$TEMPLATE_GITIGNORE" "$REPO/.gitignore"
bash -c "source '$SCRIPT_DIR/_lifecycle_common.sh'; emit_current_task_baseline" > "$REPO/CURRENT_TASK.md"
printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=null\n' \
  > "$REPO/rd-workflow-workspace/.lifecycle/task-state"
printf '# Change Request\n\n## Source FR\n-\n' > "$REPO/REQUEST.md"
git -C "$REPO" add -A && git -C "$REPO" commit -q -m seed

PROMOTE_SH="$REPO/rd-workflow/scripts/lifecycle/promote.sh"
RD_SH="$REPO/rd-workflow/scripts/rd"

# alpha·beta·delta 를 병렬 worktree 로 착수한다.
bash "$PROMOTE_SH" --short-title alpha --size large --source-fr -
bash "$PROMOTE_SH" --short-title beta --size large --source-fr -
bash "$PROMOTE_SH" --short-title delta --size large --source-fr -
# --no-worktree 작업(D13 재현)은 여기서 바로 착수하지 않는다 — --no-worktree 는 기본
# worktree($REPO) 자신의 체크아웃을 fr/nw 로 옮겨 그 metadata 를 active 로 만들어
# 버려서, 아래 alpha/beta/delta archive 테스트가 "기본 worktree = baseline" 전제를
# 잃는다. D13 절 직전에 착수한다.

# 각 fr worktree 에 실제 작업 커밋을 하나씩 얹는다 (archive 의 "archive content 미감지"
# 경고와 무관하게, merge 대상에 실질 변경이 있어야 한다). 파일명을 slug 별로 분리한다 —
# 공통 base 에 없던 같은 파일을 여러 branch 가 독립적으로 새로 만들면(추가/추가) 충돌이
# 나고, 뒤이은 merge 가 이 스위트가 검증하려는 것과 무관한 이유로 실패한다.
for slug in alpha beta delta; do
  printf 'work-%s\n' "$slug" >> "$REPO/.worktrees/$slug/src-$slug.txt"
  git -C "$REPO/.worktrees/$slug" add -A
  git -C "$REPO/.worktrees/$slug" commit -q -m "구현: $slug"
done

# beta 를 "검증 중" 으로 만들어 둔다 — alpha archive 이후 beta 보존을 이 값으로 검증한다.
sed_inplace 's/^status=.*/status=검증 중/' "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state"
git -C "$REPO/.worktrees/beta" add rd-workflow-workspace/.lifecycle/task-state
git -C "$REPO/.worktrees/beta" commit -q -m "progress: 검증 중"

echo "== archive.sh — 작업 worktree 호출(재실행) =="

alpha_idx_before="$(git -C "$REPO/.worktrees/alpha" ls-files --stage)"

# 작업 worktree 안에서 호출해도 merge·tag 가 기본 브랜치에 이뤄진다.
if out="$( cd "$REPO/.worktrees/alpha" && bash "$ARCHIVE_SH" --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )"; then
  pass "작업 worktree 에서 호출한 archive 가 rc=0 으로 끝난다"
else
  fail "작업 worktree 호출 archive — 실패: $out"
fi
git -C "$REPO" merge-base --is-ancestor fr/alpha main \
  && pass "작업 worktree 에서 호출한 archive 가 기본 브랜치에 merge 한다" || fail "worktree 호출 archive — merge 누락"

# 자기 worktree 는 제거하지 않고 정리 명령을 낸다 (skipped-self).
[[ -d "$REPO/.worktrees/alpha" ]] && pass "실행 중 worktree(alpha)를 지우지 않는다" || fail "self 제거됨"

aw_deferred_only "$out" "skipped-self" "$REPO"

# 다른 작업(beta)은 상태·branch 모두 보존된다.
if [[ -n "$(git -C "$REPO" rev-parse --verify fr/beta 2>/dev/null)" ]] \
  && [[ "$(grep '^status=' "$REPO/.worktrees/beta/rd-workflow-workspace/.lifecycle/task-state")" == "status=검증 중" ]]; then
  pass "A(alpha) archive 후 B(beta) 상태 보존"
else
  fail "B(beta) 보존 실패"
fi

# baseline 초기화가 기본 worktree 에 이뤄지고, 호출한 작업 worktree 는 바뀌지 않았다.
if [[ "$(sed -n '/^## Short Title/{n;p;q;}' "$REPO/CURRENT_TASK.md")" == "-" ]]; then
  pass "기본 worktree(CURRENT_TASK.md)가 baseline 이 되었다"
else
  fail "baseline 위치 — 기본 worktree 미초기화"
fi

# T6(mirror-comments-lost-in-promote-baseline, 필수) — archive.sh 가 실제로 재작성한
# 기본 worktree의 CURRENT_TASK.md 파일을 emit_current_task_baseline 재호출 비교가
# 아니라 독립 기대 문자열과 직접 비교한다. emitter 자체가 맞아도 이후 재작성 경로에서
# 주석이 사라지는 회귀를 이 assertion 만이 잡는다.
if awk '
  BEGIN{state=0}
  /^## Status$/{state=1; next}
  state==1 && /^<!-- 허용 상태값은 \.claude\/rules\/rd-workflow\/task-tracking\.md 참조\. 변경은 rd task set-status 경유 -->$/{state=2; next}
  state==1 {next}
  state==2 && /^$/{state=3; next}
  state==3 && /^## Request$/{found=1}
  END{exit(found?0:1)}
' "$REPO/CURRENT_TASK.md"; then
  pass "T6: archive.sh 재작성 CURRENT_TASK.md의 Status 안내 주석 독립 검증"
else
  fail "T6: archive.sh 재작성 CURRENT_TASK.md의 Status 안내 주석 누락"
fi
if awk '
  BEGIN{state=0}
  /^## Source FR$/{state=1; next}
  state==1 && /^<!-- 권위는 rd-workflow-workspace\/\.lifecycle\/task-state\. 변경은 rd task set-source-fr 경유 -->$/{state=2; next}
  state==1 {next}
  state==2 && /^<!-- 복수\(묶은 작업\)이면 미러 쓰기가 자동으로 한 줄에 1건씩 나열합니다 — 여기 직접 목록을 적지 않습니다 -->$/{state=3; next}
  state==3 && /^$/{state=4; next}
  state==4 && /^## Spec$/{found=1}
  END{exit(found?0:1)}
' "$REPO/CURRENT_TASK.md"; then
  pass "T6: archive.sh 재작성 CURRENT_TASK.md의 Source FR 안내 주석 독립 검증"
else
  fail "T6: archive.sh 재작성 CURRENT_TASK.md의 Source FR 안내 주석 누락"
fi
if [[ -z "$(git -C "$REPO/.worktrees/alpha" status --porcelain)" ]] \
  && [[ "$(git -C "$REPO/.worktrees/alpha" ls-files --stage)" == "$alpha_idx_before" ]]; then
  pass "호출 worktree(alpha)가 archive 로 더럽혀지지 않았다"
else
  fail "호출 worktree(alpha) 오염됨"
fi

# archive 가 실제로 state=cleanup-pending 을 색인에 기록했는지 직접 증명한다. 목록 출력만으로는
# 증명되지 않는다 — alpha 는 merge+tag 가 이미 끝나 tasks_publish_evidence 의 동적 판정만으로도
# 같은 "정리 대기" 문구가 나오기 때문이다. 지연 정리가 행을 지우기 전에 읽는다.
alpha_state="$( cd "$REPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get alpha state' 2>/dev/null )" || alpha_state=""
alpha_publish_tag="$( cd "$REPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get alpha publish-tag' 2>/dev/null )" || alpha_publish_tag=""
if [[ "$alpha_state" == "cleanup-pending" && -n "$alpha_publish_tag" ]]; then
  pass "archive 가 색인에 state=cleanup-pending·publish-tag 를 직접 기록했다"
else
  fail "색인 기록 증명 실패 — state='$alpha_state' publish-tag='$alpha_publish_tag'"
fi

# 호출자 worktree 에 미커밋 변경이 있으면 지연 정리는 보류하고, 발행 완료 작업은 rebuild 해도
# '진행 중' 으로 되살아나지 않고 정리 대기로 유지된다.
: > "$REPO/.worktrees/alpha/dirty.tmp"
out="$( cd "$REPO" && bash "$RD_SH" task list --rebuild 2>&1 )"
if [[ "$out" == *"정리 대기"* && "$out" == *"alpha"* && "$out" == *"정리 보류: alpha"* && -d "$REPO/.worktrees/alpha" ]]; then
  pass "발행 완료(alpha)는 미커밋 변경이 있으면 정리 대기로 유지되고 지연 정리는 보류된다"
else
  fail "정리 대기 유지·보류 실패 — 목록: $out"
fi

# 변경을 치우면 기본 체크아웃의 rd task list 가 호출자 worktree·로컬 브랜치·색인 행을 정리한다.
rm -f "$REPO/.worktrees/alpha/dirty.tmp"
out="$( cd "$REPO" && bash "$RD_SH" task list 2>&1 )"
if [[ "$out" == *"정리됨: alpha"* && ! -d "$REPO/.worktrees/alpha" ]] \
  && ! git -C "$REPO" rev-parse --verify --quiet fr/alpha >/dev/null \
  && [[ -z "$( cd "$REPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get alpha state' 2>/dev/null )" ]]; then
  pass "호출자 worktree(alpha)는 변경이 없어지면 rd task list 가 worktree·브랜치·색인 행을 지연 정리한다"
elif aw_hold="$(printf '%s\n' "$out" | grep -m1 '정리 보류: alpha — 점유 판정불가')" && ! occ_env_judgeable \
  && [[ -d "$REPO/.worktrees/alpha" ]] && git -C "$REPO" rev-parse --verify --quiet fr/alpha >/dev/null; then
  # 점유 판정을 할 수 없는 환경(ps·lsof 불가 샌드박스)에서는 제품이 정리를 보류하는 것이 맞다 — 그 환경을 따로 확인했고
  # worktree·브랜치가 그대로 남았을 때만 env-skip 으로 센다. 판정 가능한 환경의 판정불가는 아래 FAIL 이다.
  printf 'env-skip: test_archive_worktree 호출자 worktree 지연 정리 — 점유 판정을 할 수 없는 환경(%s)\n' "${aw_hold#*정리 보류: alpha — }" >&2
else
  fail "호출자 worktree 지연 정리 실패 — 목록: $out"
fi

echo "== archive.sh — 제3 worktree에서 --task 로 대상 지정 =="

# delta 는 beta 와 달리 이 archive 호출의 caller(=beta)의 worktree 가 아니므로 정상
# 정리되어 fr/delta ref 자체가 삭제된다 — merge 확인은 ref 가 아니라 archive 호출 전에
# 캡처해 둔 commit OID 의 main 조상 여부로 한다(ref 삭제와 무관하게 유효하다).
delta_tip_before="$(git -C "$REPO" rev-parse fr/delta)"
before_caller="$(git -C "$REPO/.worktrees/beta" ls-files --stage)"
if out="$( cd "$REPO/.worktrees/beta" && bash "$ARCHIVE_SH" --task delta --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )"; then
  pass "beta(호출자)에서 --task delta 호출이 rc=0 으로 끝난다"
else
  fail "beta→delta 호출 실패: $out"
fi
git -C "$REPO" merge-base --is-ancestor "$delta_tip_before" main \
  && pass "--task 로 지정한 delta 가 기본 브랜치에 merge 된다" || fail "--task delta merge 누락"
if [[ "$(git -C "$REPO/.worktrees/beta" ls-files --stage)" == "$before_caller" ]]; then
  pass "제3 worktree(beta) 호출이 호출자를 더럽히지 않는다"
else
  fail "재실행 경로 바인딩 실패 — beta index 변경됨"
fi

echo "== archive.sh — D13: --no-worktree 작업을 기본 브랜치로 되돌린 뒤 --task 로 마감 =="

# --no-worktree 작업(D13 재현) — 별도 worktree 없이 기본 체크아웃을 옮겨 쓴다. 이 시점
# 이후 $REPO 자신의 체크아웃이 fr/nw 로 바뀌므로, 그 전의 alpha/beta/delta 테스트는
# 이미 모두 끝나 있어야 한다.
bash "$PROMOTE_SH" --short-title nw --size large --source-fr - --no-worktree
( cd "$REPO" && git switch -q fr/nw )
printf 'work-nw\n' > "$REPO/src-nw.txt"
git -C "$REPO" add -A
git -C "$REPO" commit -q -m "구현: nw"
( cd "$REPO" && bash "$RD_SH" task set-status "아카이브 보류" --force )
# set-status 는 task-state/CURRENT_TASK.md 를 파일로만 바꾼다(커밋하지 않는다) — 커밋해
# 두지 않으면 main 으로 되돌아갈 때 두 branch 의 파일 내용이 갈려 checkout 이 거부된다.
( cd "$REPO" && git add -A && git commit -q -m "진행: 아카이브 보류" )
nw_tip_before="$(git -C "$REPO" rev-parse fr/nw)"
( cd "$REPO" && git switch -q main )
if out="$( cd "$REPO" && bash "$ARCHIVE_SH" --task nw --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )"; then
  pass "D13 — --task nw 호출이 rc=0 으로 끝난다"
else
  fail "D13 — --task nw 호출 실패: $out"
fi
# nw 는 별도 worktree 가 없어(--no-worktree) 정상 정리되면 fr/nw ref 자체가 삭제된다 —
# merge 확인은 archive 호출 전에 캡처해 둔 commit OID 기준으로 한다.
git -C "$REPO" merge-base --is-ancestor "$nw_tip_before" main \
  && pass "D13 — 비체크아웃 작업을 fr tip 권위로 마감한다" || fail "D13 마감 경로 실패"

echo "== archive.sh — 살아 있는 세션의 worktree 보호 (O1 점유, O2 판정 불가) =="

# 작업 worktree 를 준비한다: promote → 구현 커밋 하나.
o_prepare() {  # o_prepare <slug> [worktree 경로 — 없으면 promote 기본 경로]
  local w="${2:-$REPO/.worktrees/$1}"
  bash "$PROMOTE_SH" --short-title "$1" --size large --source-fr - ${2:+--worktree-path "$2"}
  printf 'work-%s\n' "$1" >> "$w/src-$1.txt"
  git -C "$w" add -A
  git -C "$w" commit -q -m "구현: $1"
}

# O1 — worktree 안에 CWD 를 둔 프로세스(세션 대역)가 살아 있으면 archive 가 지우지 않는다.
o_prepare occ
OCC_PID=""
_occ_kill() { [[ -z "$OCC_PID" ]] || { if jobs -pr | grep -qx "$OCC_PID"; then kill "$OCC_PID" 2>/dev/null || true; fi; wait "$OCC_PID" 2>/dev/null || true; OCC_PID=""; RD_TEST_HOLD_PIDS=""; }; }
trap '_occ_kill; _suite_on_exit' EXIT
( cd "$REPO/.worktrees/occ" && exec sleep 300 ) &
OCC_PID=$!
export RD_TEST_HOLD_PIDS="$OCC_PID"   # 대역 ps 의 대조 목록
sleep 0.5
o1_tip="$(git -C "$REPO" rev-parse fr/occ)"
o1_rc=0; o1_out="$( cd "$REPO" && bash "$ARCHIVE_SH" --task occ --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )" || o1_rc=$?
[[ "$o1_rc" -eq 0 ]] && pass "O1: 점유 중인 작업의 발행이 rc=0 으로 끝난다" || fail "O1: rc=$o1_rc — $o1_out"
git -C "$REPO" merge-base --is-ancestor "$o1_tip" main \
  && pass "O1: 기본 브랜치에 병합된다" || fail "O1: 병합 누락"
[[ -d "$REPO/.worktrees/occ" ]] \
  && pass "O1: 세션이 있는 worktree 디렉터리를 지우지 않는다" || fail "O1: worktree 가 지워졌다"
git -C "$REPO" rev-parse --verify -q refs/heads/fr/occ >/dev/null \
  && pass "O1: fr/occ 로컬 브랜치를 지우지 않는다" || fail "O1: 로컬 브랜치가 지워졌다"
[[ "$o1_out" == *"사유: 세션이 이 worktree 안에 있어"* ]] \
  && pass "O1: 정리 잔여에 점유 사유가 있다" || fail "O1: 점유 사유 누락 — $o1_out"
[[ "$o1_out" == *"복구: cd "*"&& bash rd-workflow/scripts/rd task list"* ]] \
  && pass "O1: 출력에 rd task list 후속 명령이 있다" || fail "O1: 후속 명령 누락 — $o1_out"
aw_deferred_only "$o1_out" "O1" "$REPO"
_occ_kill
o1b_out="$( cd "$REPO" && bash rd-workflow/scripts/rd task list 2>&1 )" || true
[[ ! -d "$REPO/.worktrees/occ" ]] \
  && pass "O1: 세션 종료 뒤 rd task list 가 worktree 를 정리한다" || fail "O1: 지연 정리 뒤에도 worktree 가 남았다 — $o1b_out"
git -C "$REPO" rev-parse --verify -q refs/heads/fr/occ >/dev/null \
  && fail "O1: 지연 정리 뒤에도 fr/occ 브랜치가 남았다 — $o1b_out" || pass "O1: 세션 종료 뒤 rd task list 가 로컬 브랜치를 정리한다"

# O2 — 점유를 판정할 수 없으면(lsof 실패) 지우지 않는다. 잠금이 없으면 지연 정리 대상이다.
o_prepare unk
LSOF_STUB_DIR="$(mktemp -d)" || { echo "대역 lsof 디렉터리 생성 실패" >&2; exit 1; }
_ast_cleanup+=("$LSOF_STUB_DIR")
printf '#!/usr/bin/env bash\nexit 1\n' > "$LSOF_STUB_DIR/lsof"
chmod +x "$LSOF_STUB_DIR/lsof"
o2_tip="$(git -C "$REPO" rev-parse fr/unk)"
# 이름의 한글만 다른 잠긴 worktree 를 이 작업의 것으로 보지 않는다(macOS awk 는 en_US.UTF-8 에서 둘을 == 로 같다고 한다).
git -C "$REPO" worktree add -q --lock -b fr/unk가 "$REPO/.worktrees/unk가" main
o2_loc=(); if LC_ALL=en_US.UTF-8 awk 'BEGIN{exit !("상세"=="제목")}' 2>/dev/null; then o2_loc=(LC_ALL=en_US.UTF-8); fi
o2_rc=0; o2_out="$( cd "$REPO" && env ${o2_loc[@]+"${o2_loc[@]}"} PATH="$LSOF_STUB_DIR:$PATH" bash "$ARCHIVE_SH" --task unk --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )" || o2_rc=$?
[[ "$o2_rc" -eq 0 ]] && pass "O2: 판정 불가여도 발행이 rc=0 으로 끝난다" || fail "O2: rc=$o2_rc — $o2_out"
git -C "$REPO" merge-base --is-ancestor "$o2_tip" main \
  && pass "O2: 기본 브랜치에 병합된다" || fail "O2: 병합 누락"
[[ -d "$REPO/.worktrees/unk" ]] \
  && pass "O2: 판정 불가 worktree 디렉터리를 지우지 않는다" || fail "O2: worktree 가 지워졌다"
git -C "$REPO" rev-parse --verify -q refs/heads/fr/unk >/dev/null \
  && pass "O2: fr/unk 로컬 브랜치를 지우지 않는다" || fail "O2: 로컬 브랜치가 지워졌다"
[[ "$o2_out" == *"세션이 있는지 확인하지 못해"* && "$o2_out" == *"조회 실패"* ]] \
  && pass "O2: 출력에 판정 불가 문구와 사유가 있다" || fail "O2: 판정 불가 문구·사유 누락 — $o2_out"
aw_deferred_only "$o2_out" "O2" "$REPO"
git -C "$REPO" worktree remove -f -f "$REPO/.worktrees/unk가"; git -C "$REPO" branch -q -D fr/unk가

# O2L — 점유 판정 불가에 사람이 건 잠금이 겹친 작업. 잠긴 worktree 는 rd task list 도 잠금을 풀 때까지 보류하므로
# 지연 정리로 세지 않고 등록 잔존·브랜치 수동 확인 항목을 지금처럼 낸다. 없으면 새는 실수: 잠긴 worktree 를 지연 정리로
# 세어 「rd task list 가 정리합니다」 만 남고 수동 확인 안내가 사라진다. worktree 이름에는 문자 그대로의 역슬래시(\t)를
# 넣는다 — 잠금 판정이 경로를 이스케이프로 해석하면(awk -v) git 이 그대로 내는 경로와 어긋나 잠금을 놓친다.
# 발행 뒤 잠금을 풀어 뒤 시험에 남기지 않는다.
O2L_WT="$REPO/.worktrees/unkl\\tname"
o_prepare unkl "$O2L_WT"
git -C "$REPO" worktree lock --reason "사용자 잠금 시험" "$O2L_WT"
o2l_rc=0; o2l_out="$( cd "$REPO" && PATH="$LSOF_STUB_DIR:$PATH" bash "$ARCHIVE_SH" --task unkl --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )" || o2l_rc=$?
git -C "$REPO" worktree unlock "$O2L_WT" || true
o2l_e="$(aw_entries "$o2l_out")"
[[ "$o2l_rc" -eq 0 && "$(printf '%s\n' "$o2l_e" | cut -f1 | tr '\n' ,)" == "worktree,worktree,local-branch," \
  && "$o2l_e" == *"잠겨 있어(git worktree lock) rd task list 도 잠금을 풀 때까지 정리를 보류합니다"* \
  && "$o2l_e" != *"함께 정리합니다"* && "$o2l_e" == *"수동으로 정리하십시오"* ]] \
  && pass "O2L: 사람이 건 잠금이 겹치면 지연 정리로 세지 않고 등록 잔존·브랜치 수동 확인 항목을 낸다" \
  || fail "O2L: 잠금 겹침 정리 잔여 (rc=$o2l_rc) — $o2l_e"

echo "== archive.sh — launching 예약은 발행하지 않는다 (spec D7·plan 1076행) =="

# gamma 를 착수한 뒤, promote 의 실제 기동 경로를 타지 않고(RD_CHILD_SESSION=1 이 이미
# launch=none 으로 귀결시킨다) 색인을 직접 조작해 "예약됐지만 아직 확인되지 않은" 상태를
# 재현한다 — 기존 test_lifecycle.sh 의 race 케이스와 같은 기법이다.
bash "$PROMOTE_SH" --short-title gamma --size large --source-fr -
printf 'work-gamma\n' >> "$REPO/.worktrees/gamma/src-gamma.txt"
git -C "$REPO/.worktrees/gamma" add -A
git -C "$REPO/.worktrees/gamma" commit -q -m "구현: gamma"
( cd "$REPO" && bash -c '
    source rd-workflow/scripts/lifecycle/_tasks_index.sh
    tasks_lock_acquire test-launching gamma
    tasks_index_upsert gamma launch=launching launch-token="$(date -u +%Y-%m-%d-%H%M)-99999"
    tasks_lock_release
  ' )

gamma_fr_before="$(git -C "$REPO" rev-parse --verify fr/gamma)"
gamma_idx_before="$(git -C "$REPO/.worktrees/gamma" ls-files --stage)"
gamma_launch_before="$( cd "$REPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get gamma launch' )"

gamma_rc=0
gamma_out="$( cd "$REPO/.worktrees/gamma" && bash "$ARCHIVE_SH" --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )" || gamma_rc=$?
if [[ "$gamma_rc" -ne 0 ]]; then
  pass "launching 예약 중인 작업은 archive 가 nonzero 로 거부한다"
else
  fail "launching 예약인데 archive 가 성공(rc=0)했다 — 출력: $gamma_out"
fi
[[ "$gamma_out" == *"resolve-launch"* ]] && pass "launching 거부 시 resolve-launch 확인 방법을 안내한다" \
  || fail "resolve-launch 안내 누락 — 출력: $gamma_out"

# 상태 보존 — merge 되지 않았고, 대상 worktree 의 파일·index 도 그대로다.
gamma_fr_after="$(git -C "$REPO" rev-parse --verify fr/gamma)"
[[ "$gamma_fr_before" == "$gamma_fr_after" ]] && pass "launching 거부 후 fr/gamma ref 불변" || fail "launching 거부인데 fr/gamma ref 변경됨"
git -C "$REPO" merge-base --is-ancestor fr/gamma main 2>/dev/null \
  && fail "launching 거부인데 fr/gamma 가 main 에 merge 됐다" \
  || pass "launching 거부 — fr/gamma 가 merge 되지 않았다"
if [[ -z "$(git -C "$REPO/.worktrees/gamma" status --porcelain)" ]] \
  && [[ "$(git -C "$REPO/.worktrees/gamma" ls-files --stage)" == "$gamma_idx_before" ]]; then
  pass "launching 거부 — 대상 worktree(gamma) 파일·index 보존"
else
  fail "launching 거부인데 gamma worktree 가 오염됐다"
fi
gamma_launch_after="$( cd "$REPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get gamma launch' )"
[[ "$gamma_launch_before" == "$gamma_launch_after" && "$gamma_launch_after" == "launching" ]] \
  && pass "launching 거부 — 색인의 launch 값도 보존됨" || fail "launching 거부인데 색인 launch 값이 바뀜: $gamma_launch_after"

# 정리 — gamma 는 이후 케이스에 영향 없도록 예약을 풀어 둔다(색인만 정리, 실제 세션 없음).
( cd "$REPO" && bash -c '
    source rd-workflow/scripts/lifecycle/_tasks_index.sh
    tasks_lock_acquire test-launching-cleanup gamma
    tasks_index_upsert gamma launch=none
    tasks_lock_release
  ' ) || true

echo "== archive.sh — A 의 seal 로 B 를 발행할 수 없다 (AC 17) =="

# --task 도입으로 "어느 작업의 seal 을 보는가" 가 인자에 좌우되므로, 종결 마커의
# branch-mode·fr-branch 일치 검사가 실제로 교차 작업 재사용을 막는지 회귀 테스트한다.
# --force-skip-review-check 를 쓰지 않고 **진짜 seal 검증 경로** 를 태운다.
bash "$PROMOTE_SH" --short-title eps --size large --source-fr -
bash "$PROMOTE_SH" --short-title zeta --size large --source-fr -
printf 'work-eps\n' > "$REPO/.worktrees/eps/src-eps.txt"
git -C "$REPO/.worktrees/eps" add -A
git -C "$REPO/.worktrees/eps" commit -q -m "구현: eps"
printf 'work-zeta\n' > "$REPO/.worktrees/zeta/src-zeta.txt"
git -C "$REPO/.worktrees/zeta" add -A
git -C "$REPO/.worktrees/zeta" commit -q -m "구현: zeta"

# eps 자신의(진짜) 종결 마커를 만든다. tree-hash 대상 경로(task-state·review-seals/)는
# 보호 트리 해시에서 제외되므로(_state_common.sh RD_RECORD_PATHS), 이 커밋 전에 재도
# 후에 재도 같은 해시가 나온다 — 순서는 무관하다.
eps_head="$(git -C "$REPO" rev-parse fr/eps)"
eps_hash="$( cd "$REPO/.worktrees/eps" && bash -c 'source rd-workflow/scripts/_state_common.sh; rd_protected_tree_hash fr/eps' )"
EPS_SID="eps-review-001"
mkdir -p "$REPO/.worktrees/eps/rd-workflow-workspace/.lifecycle/review-seals"
cat > "$REPO/.worktrees/eps/rd-workflow-workspace/.lifecycle/review-seals/${EPS_SID}.seal" <<SEAL
schema=1
session-id=${EPS_SID}
review-type=diff-review
tree-hash=${eps_hash}
head=${eps_head}
branch-mode=fr
fr-branch=fr/eps
rd-version=unknown
verified=yes
sealed-at=2026-09-16-0000
SEAL
# sed -i.bak + rm 은 BSD(macOS)·GNU 양립 형태다(spec D9 — 신규 코드는 BSD 비호환 금지,
# test_task_cli.sh:1014-1016 와 같은 관례). `sed -i '...' f` 는 macOS stock sed 에서 실패한다.
sed -i.bak -e "s/^review-session=.*/review-session=${EPS_SID}/" -e 's/^status=.*/status=아카이브 보류/' "$REPO/.worktrees/eps/rd-workflow-workspace/.lifecycle/task-state"
rm -f "$REPO/.worktrees/eps/rd-workflow-workspace/.lifecycle/task-state.bak"
git -C "$REPO/.worktrees/eps" add -A
git -C "$REPO/.worktrees/eps" commit -q -m "review: eps seal"

# eps 자신의 archive 가 이 seal 을 소비(fr branch 삭제 등)하기 전에 내용을 캡처해 둔다.
EPS_SEAL_CONTENT="$(cat "$REPO/.worktrees/eps/rd-workflow-workspace/.lifecycle/review-seals/${EPS_SID}.seal")"

# 통제군 — 위조한 seal 이 진짜 포맷과 같다면 eps 자신은 --force-skip-review-check 없이도
# 발행된다. 이 통제군이 없으면 아래 zeta 거부가 "아무 seal 이나 거부해서" 인지 "다른
# 작업의 seal 이라서" 인지 구분되지 않는다.
eps_ctrl_rc=0
eps_ctrl_out="$( cd "$REPO/.worktrees/eps" && bash "$ARCHIVE_SH" 2>&1 )" || eps_ctrl_rc=$?
if [[ "$eps_ctrl_rc" -eq 0 ]]; then
  pass "통제군 — 진짜 seal 로 eps 자신은 우회 없이 발행된다"
else
  fail "통제군 실패 — 위조한 seal 포맷이 실제 검증을 통과하지 못했다: $eps_ctrl_out"
fi

# zeta 에 eps 의 seal 을 그대로 심는다 — 파일명·세션 id 는 유지한다(복사 탐지가 아니라
# branch-mode·fr-branch 불일치 검사가 막는지를 보기 위함이다).
mkdir -p "$REPO/.worktrees/zeta/rd-workflow-workspace/.lifecycle/review-seals"
printf '%s\n' "$EPS_SEAL_CONTENT" > "$REPO/.worktrees/zeta/rd-workflow-workspace/.lifecycle/review-seals/${EPS_SID}.seal"
sed -i.bak -e "s/^review-session=.*/review-session=${EPS_SID}/" -e 's/^status=.*/status=아카이브 보류/' "$REPO/.worktrees/zeta/rd-workflow-workspace/.lifecycle/task-state"
rm -f "$REPO/.worktrees/zeta/rd-workflow-workspace/.lifecycle/task-state.bak"
git -C "$REPO/.worktrees/zeta" add -A
git -C "$REPO/.worktrees/zeta" commit -q -m "review: eps seal 도용 시도(테스트)"

zeta_fr_before="$(git -C "$REPO" rev-parse fr/zeta)"
zeta_idx_before="$(git -C "$REPO/.worktrees/zeta" ls-files --stage)"
zeta_status_before="$(grep '^status=' "$REPO/.worktrees/zeta/rd-workflow-workspace/.lifecycle/task-state")"

zeta_rc=0
zeta_out="$( cd "$REPO/.worktrees/zeta" && bash "$ARCHIVE_SH" 2>&1 )" || zeta_rc=$?
if [[ "$zeta_rc" -ne 0 ]]; then
  pass "AC17 — A(eps) 의 seal 로 B(zeta) 를 발행할 수 없다(nonzero)"
else
  fail "AC17 실패 — eps 의 seal 로 zeta 가 발행됐다(rc=0): $zeta_out"
fi
# "리뷰 대상 불일치"(hash-mismatch) 에도 같은 부분문자열이 있어 느슨한 매칭은 branch
# 모드 검사를 제거해도 통과한다 — 정확한 사유 문구로 좁힌다.
[[ "$zeta_out" == *"마커 branch 모드 불일치"* ]] && pass "AC17 — 거부 사유가 branch 모드 불일치를 정확히 가리킨다" \
  || fail "AC17 — 거부 사유가 예상과 다르다: $zeta_out"

# 상태 보존 — merge 되지 않았고, zeta worktree 의 파일·index·status 도 그대로다.
zeta_fr_after="$(git -C "$REPO" rev-parse fr/zeta)"
[[ "$zeta_fr_before" == "$zeta_fr_after" ]] && pass "AC17 — 거부 후 fr/zeta ref 불변" || fail "AC17 — 거부인데 fr/zeta ref 변경됨"
git -C "$REPO" merge-base --is-ancestor fr/zeta main 2>/dev/null \
  && fail "AC17 — 거부인데 zeta 가 main 에 merge 됐다" \
  || pass "AC17 — zeta 가 merge 되지 않았다"
zeta_status_after="$(grep '^status=' "$REPO/.worktrees/zeta/rd-workflow-workspace/.lifecycle/task-state")"
if [[ -z "$(git -C "$REPO/.worktrees/zeta" status --porcelain)" ]] \
  && [[ "$(git -C "$REPO/.worktrees/zeta" ls-files --stage)" == "$zeta_idx_before" ]] \
  && [[ "$zeta_status_before" == "$zeta_status_after" ]]; then
  pass "AC17 — zeta worktree 파일·index·status 보존"
else
  fail "AC17 — 거부인데 zeta 상태가 오염됨"
fi

echo "== archive.sh — D3 발행 대상 Status 검사 (T7) =="

# fr tip Status 가 '구현 중' 인 작업 — 실제 작업 커밋이 있어 merge 가 기본 브랜치 HEAD 를
# 전진시킨다(Status 검사가 merge 뒤로 밀리면 「HEAD 불변」 단언이 잡는다).
# 모든 호출에 --force-skip-review-check 를 줘서 seal 게이트가 먼저 막지 않게 한다 —
# 아래 케이스가 보는 것은 Status 게이트 하나다.
bash "$PROMOTE_SH" --short-title stg --size large --source-fr -
printf 'work-stg\n' > "$REPO/.worktrees/stg/src-stg.txt"
git -C "$REPO/.worktrees/stg" add -A
git -C "$REPO/.worktrees/stg" commit -q -m "구현: stg"
stg_tip_status="$(git -C "$REPO" show fr/stg:rd-workflow-workspace/.lifecycle/task-state | sed -n 's/^status=//p')"
[[ "$stg_tip_status" != "아카이브 보류" ]] && pass "T7: fixture 의 fr tip Status 는 '$stg_tip_status' 이다(아카이브 보류 아님)" \
  || fail "T7: fixture 가 이미 아카이브 보류다 — 시험이 성립하지 않는다"
stg_main_before="$(git -C "$REPO" rev-parse main)"

stg_rc=0; stg_out="$( cd "$REPO/.worktrees/stg" && bash "$ARCHIVE_SH" --no-remote --force-skip-review-check "테스트" 2>&1 )" || stg_rc=$?
[[ "$stg_rc" -ne 0 ]] && pass "T7: Status=구현 중 + force 만 → rc≠0" || fail "T7: Status 검사 없이 발행됨 — $stg_out"
[[ "$stg_out" == *"Status 검사 실패"* && "$stg_out" == *"rd task set-status"* ]] \
  && pass "T7: 거부 안내에 'Status 검사 실패' 와 rd task set-status 순서가 있다" || fail "T7: 거부 안내 누락 — $stg_out"
[[ "$stg_out" == *"'$stg_tip_status'"* ]] && pass "T7: 안내가 대상 Status 값을 보여준다" || fail "T7: Status 값 누락 — $stg_out"
[[ "$(git -C "$REPO" rev-parse main)" == "$stg_main_before" ]] \
  && pass "T7: 거부 후 기본 브랜치 HEAD 불변(merge 전 차단)" || fail "T7: 거부인데 기본 브랜치 HEAD 가 전진했다"
git -C "$REPO" merge-base --is-ancestor fr/stg main 2>/dev/null \
  && fail "T7: 거부인데 fr/stg 가 merge 됐다" || pass "T7: 거부 후 fr/stg 미merge"

# 독립성 — --allow-status-mismatch 만으로는 seal 검사를 우회하지 못한다.
stg_rc=0; stg_out="$( cd "$REPO/.worktrees/stg" && bash "$ARCHIVE_SH" --no-remote --allow-status-mismatch "테스트" 2>&1 )" || stg_rc=$?
[[ "$stg_rc" -ne 0 && "$stg_out" == *"종결 마커 검증 실패"* && "$stg_out" == *"--force-skip-review-check"* ]] \
  && pass "T7: allow 만 → Status 는 통과하고 seal 검사가 거부한다(독립성)" || fail "T7: 독립성 위반 rc=$stg_rc — $stg_out"
[[ "$stg_out" != *"Status 검사 실패"* ]] && pass "T7: allow 만 → Status 거부 문구 없음" || fail "T7: allow 를 줬는데 Status 가 거부했다 — $stg_out"
[[ "$(git -C "$REPO" rev-parse main)" == "$stg_main_before" ]] && pass "T7: seal 거부 후에도 HEAD 불변" || fail "T7: HEAD 전진"

# 사유 없는 --allow-status-mismatch 는 거부
stg_rc=0; stg_out="$( cd "$REPO/.worktrees/stg" && bash "$ARCHIVE_SH" --no-remote --force-skip-review-check "테스트" --allow-status-mismatch 2>&1 )" || stg_rc=$?
[[ "$stg_rc" -ne 0 && "$stg_out" == *"--allow-status-mismatch 사유 필수"* ]] \
  && pass "T7: 사유 없는 --allow-status-mismatch → 거부" || fail "T7: 사유 없는 우회가 통과/오문구 rc=$stg_rc — $stg_out"
[[ "$(git -C "$REPO" rev-parse main)" == "$stg_main_before" ]] && pass "T7: 사유 없음 거부 후 HEAD 불변" || fail "T7: HEAD 전진"

# 두 플래그가 모두 있으면 통과하고 audit 에 [status:<값>] 가 남는다
stg_rc=0; stg_out="$( cd "$REPO/.worktrees/stg" && bash "$ARCHIVE_SH" --no-remote --force-skip-review-check "테스트" --allow-status-mismatch "상태검사 우회 테스트" 2>&1 )" || stg_rc=$?
[[ "$stg_rc" -eq 0 ]] && pass "T7: 두 플래그 → 발행 통과" || fail "T7: 두 플래그인데 실패 rc=$stg_rc — $stg_out"
git -C "$REPO" merge-base --is-ancestor fr/stg main 2>/dev/null && pass "T7: 두 플래그 → fr/stg 가 main 에 merge 됐다" || fail "T7: merge 누락"
grep -qF "[status:$stg_tip_status] 상태검사 우회 테스트" "$REPO/rd-workflow-workspace/.lifecycle/review-skip-audit.log" \
  && pass "T7: audit 에 [status:$stg_tip_status] 와 사유가 남는다" || fail "T7: audit 줄 누락"

echo "== archive.sh — 인자 없이 호출해도 재실행 경로가 죽지 않는다 (bash 3.2 빈 배열) =="

# 이 Task 의 대표 사용 경로는 인자 0개 호출이다(CLAUDE.md·claude_skills 안내가 일관되게
# 이 형태를 쓴다). bash 3.2 + set -u 에서 빈 배열의 "${arr[@]}" 는 unbound variable 로
# 죽는다 — 재실행 직전의 `_reexec_args=("${ORIG_ARGS[@]}")` 에 가드가 없으면 인자 0개
# 호출이 항상 이 경로로 죽는다. 진짜 seal 을 만들지 않아 review
# precheck 는 정상적으로 거부하지만, **그 거부 메시지까지 도달한다는 것 자체가** 재실행
# 경로(파싱→대상 확정→cd→재실행→자식의 인자 파싱)가 안 죽고 끝까지 갔다는 증거다.
bash "$PROMOTE_SH" --short-title noarg --size large --source-fr -
printf 'work-noarg\n' > "$REPO/.worktrees/noarg/src-noarg.txt"
git -C "$REPO/.worktrees/noarg" add -A
git -C "$REPO/.worktrees/noarg" commit -q -m "구현: noarg"
# Status 게이트가 seal 검사 앞에 있으므로, review precheck 까지 가려면 fr tip Status 가 보류여야 한다.
sed -i.bak 's/^status=.*/status=아카이브 보류/' "$REPO/.worktrees/noarg/rd-workflow-workspace/.lifecycle/task-state"
rm -f "$REPO/.worktrees/noarg/rd-workflow-workspace/.lifecycle/task-state.bak"
git -C "$REPO/.worktrees/noarg" add -A
git -C "$REPO/.worktrees/noarg" commit -q -m "status: 아카이브 보류(noarg)"

noarg_rc=0
noarg_out="$( cd "$REPO/.worktrees/noarg" && bash "$ARCHIVE_SH" 2>&1 )" || noarg_rc=$?
if [[ "$noarg_out" == *"unbound variable"* ]]; then
  fail "인자 0개 호출이 bash 3.2 unbound variable 로 죽었다: $noarg_out"
else
  pass "인자 0개 호출이 unbound variable 로 죽지 않는다"
fi
if [[ "$noarg_rc" -ne 0 && "$noarg_out" == *"종결 마커 검증 실패"* ]]; then
  pass "인자 0개 호출이 재실행을 끝까지 마치고 review precheck 에 정상 도달한다"
else
  fail "인자 0개 호출이 예상 경로(review precheck 거부)에 도달하지 못했다 — rc=$noarg_rc out=$noarg_out"
fi

echo "== archive.sh — origin 이 있는데 --no-remote 로 마감하면 '발행 확인 필요' 가 남는다 (D8 재확인 REMOTE_MODE 회귀) =="

# 지금까지는 $REPO 에 origin 이 없어 REMOTE_MODE 가 항상 local-only 였다 — 그래서
# 재확인이 --no-remote 로 덮어쓴 값을 실수로 넘겨도 detect_remote_mode() 의 결과와
# 우연히 같아 리뷰가 지적한 사고(정적 cleanup-pending 이 needs-verify 를 지움)가
# 드러나지 않는다. 여기서만 origin(bare remote)을 붙여 그 조건을 재현한다.
git init -q --bare "$REPO.git"
_ast_cleanup+=("$REPO.git")
git -C "$REPO" remote add origin "$REPO.git"
git -C "$REPO" push -q origin main

bash "$PROMOTE_SH" --short-title remotecheck --size large --source-fr -
printf 'work-remotecheck\n' > "$REPO/.worktrees/remotecheck/src-remotecheck.txt"
git -C "$REPO/.worktrees/remotecheck" add -A
git -C "$REPO/.worktrees/remotecheck" commit -q -m "구현: remotecheck"

if out="$( cd "$REPO/.worktrees/remotecheck" && bash "$ARCHIVE_SH" --no-remote --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )"; then
  pass "origin 있음 + --no-remote 마감이 rc=0 으로 끝난다"
else
  fail "origin 있음 + --no-remote 마감 실패: $out"
fi
# 로컬 merge+tag 는 끝났지만 원격에는 아무것도 나가지 않았다 — tasks_list.sh 는
# --no-remote 를 모르고 항상 detect_remote_mode()(=remote)로 판정하므로 "⚠ 발행 확인
# 필요" 로 보여야 하고, 정적 "정리 대기" 기록이 이를 덮으면 안 된다.
# **"발행 확인 필요" 부분문자열만 보면 안 된다** — 그 문구는 tasks_list.sh 의 공유
# 섹션 헤더("정리 대기 / 발행 확인 필요 ...")에도 나와, remotecheck 행이 실제로는
# "정리 대기" 여도 헤더 때문에 이 assert 가 우연히 통과한다(실측 확인 — 회귀를 되살려
# 이 실수를 직접 재현했다). remotecheck 행 자체를 grep 해 그 행의 내용을 본다.
rc_list_out="$( cd "$REPO" && bash "$RD_SH" task list --rebuild 2>&1 )"
rc_row="$(printf '%s\n' "$rc_list_out" | grep -E '^remotecheck[[:space:]]')"
if [[ "$rc_row" == *"발행 확인 필요"* && "$rc_row" != *"정리 대기"* ]]; then
  pass "origin 있음 + --no-remote 는 '⚠ 발행 확인 필요' 로 남는다"
else
  fail "origin 있음 + --no-remote 인데 발행 확인 필요가 사라졌다 — remotecheck 행: '$rc_row' / 전체: $rc_list_out"
fi
rc_state="$( cd "$REPO" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_get remotecheck state' 2>/dev/null )" || rc_state=""
if [[ "$rc_state" != "cleanup-pending" ]]; then
  pass "origin 있음 + --no-remote 는 정적 state=cleanup-pending 을 기록하지 않는다"
else
  fail "origin 있음 + --no-remote 인데 state=cleanup-pending 이 잘못 기록됐다"
fi

echo "== archive.sh — 발행 구간 전체가 공유 락 안에 있다 (final diff review F7) =="

# 타이밍 경쟁을 재현하지 않는다(프로젝트 규칙 — 불안정하다). 대신 **락을 미리 잡아 둔**
# 결정론적 상태에서 archive 가 ① 자기 변경 없이 거부되고 ② 점유자 정보와 재시도 방법을
# 내는지 본다. 예전에는 기동 상태 조회에서만 잠깐 잡고 놓아, 그 검사를 통과한 뒤의
# merge → cleanup → publish 가 전부 락 밖이었다 (AC 13·AC 14).
LOCK_DIR="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)/rd-workflow/tasks.lock"

bash "$PROMOTE_SH" --short-title lockcase --size large --source-fr -
printf 'work-lockcase\n' > "$REPO/.worktrees/lockcase/src-lockcase.txt"
git -C "$REPO/.worktrees/lockcase" add -A
git -C "$REPO/.worktrees/lockcase" commit -q -m "구현: lockcase"

lock_main_before="$(git -C "$REPO" rev-parse main)"
lock_fr_before="$(git -C "$REPO" rev-parse fr/lockcase)"
lock_tags_before="$(git -C "$REPO" tag --list | sort)"

# 점유자를 **살아 있는 별도 프로세스**로 둔다 — owner pid 가 죽어 있으면 acquire 가
# rc 2(불확실)로 갈라져 우리가 보려는 rc 1(정상 점유) 경로를 타지 않는다.
# `exec` 로 owner pid($$)와 sleep pid 를 같게 해, 정리 kill 이 고아 sleep 을 남기지 않는다
# (2026-11-01 관찰: 고아 sleep 60 이 stderr 를 쥐어 스텝 종료가 8초 늦음).
# 서브셸도 `exec` 로 바꿔 $! 까지 같은 pid 로 둔다 — 정리가 신호를 한 번만, 아직 도는 자식에게만 보낸다.
LOCK_HOLDER_PIDFILE="$(mktemp)" || { echo "test_archive_worktree.sh: 임시 파일 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$LOCK_HOLDER_PIDFILE" && -e "$LOCK_HOLDER_PIDFILE" ]] || { echo "test_archive_worktree.sh: 임시 파일 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
_ast_cleanup+=("$LOCK_HOLDER_PIDFILE")
( cd "$REPO" && exec bash -c '
    source rd-workflow/scripts/lifecycle/_tasks_index.sh
    tasks_lock_acquire promote otherslug || exit 1
    echo $$ > "$1"
    exec sleep 300
  ' _ "$LOCK_HOLDER_PIDFILE" ) &
LOCK_HOLDER_PID=$!
# 점유자가 락을 쥘 때까지 기다린다(최대 120초, 점유자가 먼저 끝나면 그만둔다). 쥐지 못했으면 아래 단언은 다른 상황을 보므로 준비 실패를 따로 알린다.
lock_t0=$SECONDS
while [[ ! -s "$LOCK_HOLDER_PIDFILE" ]] && (( SECONDS - lock_t0 < 120 )) && jobs -pr | grep -qx "$LOCK_HOLDER_PID"; do sleep 0.1; done
[[ -s "$LOCK_HOLDER_PIDFILE" && -d "$LOCK_DIR" ]] || fail "F7 준비: 점유자가 락을 쥐지 못함"

lock_rc=0
lock_out="$( cd "$REPO/.worktrees/lockcase" && bash "$ARCHIVE_SH" --no-remote --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )" || lock_rc=$?
if jobs -pr | grep -qx "$LOCK_HOLDER_PID"; then kill "$LOCK_HOLDER_PID" 2>/dev/null || true; fi
wait "$LOCK_HOLDER_PID" 2>/dev/null || true
# 죽은 점유자의 락은 자동 회수되지 않는다(설계) — 테스트가 직접 치운다.
rm -f "$LOCK_DIR/owner"; rmdir "$LOCK_DIR" 2>/dev/null || true

[[ "$lock_rc" -ne 0 ]] && pass "락 점유 중에는 archive 가 nonzero 로 거부한다 (F7)" \
  || fail "락 점유 중인데 archive 가 성공했다 — 출력: $lock_out"
if [[ "$(git -C "$REPO" rev-parse main)" == "$lock_main_before" ]] \
  && [[ "$(git -C "$REPO" rev-parse fr/lockcase)" == "$lock_fr_before" ]] \
  && [[ "$(git -C "$REPO" tag --list | sort)" == "$lock_tags_before" ]] \
  && [[ -d "$REPO/.worktrees/lockcase" ]]; then
  pass "점유 실패 호출은 merge·tag·worktree 어느 것도 바꾸지 않는다 (AC 14)"
else
  fail "점유 실패인데 공유 상태가 바뀌었다 — 출력: $lock_out"
fi
[[ "$lock_out" == *"cmd=promote"* && "$lock_out" == *"slug=otherslug"* && "$lock_out" == *"started-at="* ]] \
  && pass "점유자(cmd·slug·started-at)를 출력한다 (AC 14)" || fail "점유자 정보 누락: $lock_out"
[[ "$lock_out" == *"재시도"* ]] \
  && pass "재시도 방법을 안내한다 (AC 14)" || fail "재시도 안내 누락: $lock_out"

# 정상 경로에서 락이 끝까지 해제되는지 — 남으면 다음 lifecycle 명령이 전부 막힌다.
if out="$( cd "$REPO/.worktrees/lockcase" && bash "$ARCHIVE_SH" --no-remote --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )"; then
  [[ ! -d "$LOCK_DIR" ]] && pass "정상 마감 뒤 락이 남지 않는다 (F7)" || fail "마감 뒤 tasks.lock 잔존"
else
  fail "락 회수 뒤 재시도한 마감이 실패했다: $out"
fi

# 실패 경로에서도 해제된다 — 여기서는 대상 브랜치가 없어 조기 중단하는 호출을 쓴다.
( cd "$REPO" && bash "$ARCHIVE_SH" --task nosuchtask --no-remote --force-skip-review-check "테스트" --allow-status-mismatch "테스트" >/dev/null 2>&1 ) || true
[[ ! -d "$LOCK_DIR" ]] && pass "중단 경로에서도 락이 해제된다 (F7)" || fail "중단 경로에서 tasks.lock 잔존"

echo "== archive content 감지 =="

# Step 2 의 archive content 감지는 「기본 브랜치 이후 커밋 전체에 request-archive/*.md 추가가 있는가」 를
# 본다. 마지막 커밋만 보면 아카이브 사본 뒤의 정리 커밋 때문에 거짓 경고가 나고,
# REQUEST.md·CURRENT_TASK.md 변경을 신호로 치면 경고가 영영 나지 않는다.
cd_archive_dir="rd-workflow-workspace/backlog/request-archive"
cd_commit() {  # <slug> <파일> <내용> <메시지> — fr worktree 에 파일 하나를 커밋한다
  mkdir -p "$(dirname "$REPO/.worktrees/$1/$2")"
  printf '%s\n' "$3" >> "$REPO/.worktrees/$1/$2"
  git -C "$REPO/.worktrees/$1" add -A
  git -C "$REPO/.worktrees/$1" commit -q -m "$4"
}

# ok1: 작업 → 아카이브 사본 추가 → 사본과 무관한 후속 커밋 (AC1)
bash "$PROMOTE_SH" --short-title ok1 --size large --source-fr -
cd_commit ok1 src-ok1.txt work "구현: ok1"
cd_commit ok1 "$cd_archive_dir/2026-10-29-0000-ok1.md" archived "archive: ok1"
cd_commit ok1 src-ok1.txt followup "정리: ok1"
ok1_out="$( cd "$REPO/.worktrees/ok1" && bash "$ARCHIVE_SH" --no-remote --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )" || true
[[ "$ok1_out" != *"미감지"* ]] \
  && pass "ok1 미감지 없음 — 아카이브 사본 뒤 후속 커밋이 있어도 거짓 경고가 없다" \
  || fail "ok1 미감지 경고가 났다: $ok1_out"

# ok1 재실행: fr 브랜치가 이미 기본 브랜치에 병합된 상태 — 빈 범위를 신호 없음으로 읽지 않는다
ok1b_out="$( cd "$REPO/.worktrees/ok1" && bash "$ARCHIVE_SH" --no-remote --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )" || true
[[ "$ok1b_out" == *"감지를 건너뜁니다 (fr 브랜치가 이미 기본 브랜치에 병합됨)"* ]] \
  && pass "ok1 재실행 건너뜁니다 있음" || fail "ok1 재실행 — 건너뜀 문구 없음: $ok1b_out"
[[ "$ok1b_out" != *"미감지"* ]] \
  && pass "ok1 재실행 미감지 없음" || fail "ok1 재실행 — 거짓 미감지 경고: $ok1b_out"

# miss1: REQUEST.md·CURRENT_TASK.md 만 바뀐 커밋 — 기록 커밋 누락이므로 발행 전에 멈춘다 (FR archive-missing-record-commit-warn-only)
#   없으면 새는 실수: 기록 없이 발행해 기본 브랜치에 REQUEST.md 가 남고 FR 이 done 이 되지 않는 것(2026-12-10·12-16 관측).
bash "$PROMOTE_SH" --short-title miss1 --size large --source-fr -
cd_commit miss1 src-miss1.txt work "구현: miss1"
cd_commit miss1 REQUEST.md edited "request: miss1"
cd_commit miss1 CURRENT_TASK.md edited "task: miss1"
miss1_rc=0
miss1_out="$( cd "$REPO/.worktrees/miss1" && bash "$ARCHIVE_SH" --no-remote --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )" || miss1_rc=$?
if [[ "$miss1_rc" -ne 0 && "$miss1_out" == *"fr/miss1 에 기록 커밋"*"없습니다 (상태 변경 없음)"* \
      && "$miss1_out" == *"request-archive/"*"-miss1.md"* && "$miss1_out" == *"rd task fr-done"* ]] \
   && ! git -C "$REPO" merge-base --is-ancestor fr/miss1 main && [[ -z "$(git -C "$REPO" tag --list 'fr/*/miss1')" ]]; then
  pass "miss1 기록 커밋 없음 → 발행 전에 멈춤(병합·태그 없음), 기록 커밋 순서 안내"
else
  fail "miss1 기록 커밋 누락인데 멈추지 않았다: rc=$miss1_rc out=$miss1_out"
fi

# 우회가 성립한 발행은 실패 줄을 먼저 내지 않고, 한 줄에 사유와 마커 상태를 함께 알린다 (AC3·AC4)
for _bp in ok1 miss1; do
  eval "_bp_out=\$${_bp}_out"
  [[ "$_bp_out" != *"종결 마커 검증 실패"* ]] \
    && pass "$_bp 우회 성립 — 종결 마커 검증 실패 줄 없음" || fail "$_bp 우회 성립인데 실패 줄이 났다: $_bp_out"
  [[ "$_bp_out" == *"검증 우회 (사유: 테스트; 종결 마커 상태:"* ]] \
    && pass "$_bp 우회 경고에 종결 마커 상태 포함" || fail "$_bp 우회 경고 문구 누락: $_bp_out"
done

# nobase1: 기본 브랜치 설정이 없는 이름이면 마지막 커밋 판정으로 돌아가 발행하지 않는다 (AC2b). 설정한 기본 브랜치와 기본 체크아웃의
#   브랜치(main)가 어긋나므로 병합 전에 멈춘다 (FR archive-merge-into-other-fr-branch — 그대로 병합하면 main 위 결과를 없는 이름으로 발행한다).
bash "$PROMOTE_SH" --short-title nobase1 --size large --source-fr -
cd_commit nobase1 src-nobase1.txt work "구현: nobase1"
# archive.sh 는 기본 체크아웃으로 재실행되므로 기본 브랜치 설정은 기본 체크아웃(main)에 둔다.
# promote 가 끝난 뒤에 넣는다 — promote 도 get_default_branch 를 쓴다.
mkdir -p "$REPO/rd-workflow/config"
printf '{"default_branch": "no-such-branch"}\n' > "$REPO/rd-workflow/config/workflow.json"
git -C "$REPO" add rd-workflow/config/workflow.json
git -C "$REPO" commit -q -m "config: nobase1 기본 브랜치를 없는 이름으로"
nobase1_rc=0
nobase1_out="$( cd "$REPO/.worktrees/nobase1" && bash "$ARCHIVE_SH" --no-remote --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )" || nobase1_rc=$?
[[ "$nobase1_rc" -ne 0 && "$nobase1_out" == *"기본 브랜치(no-such-branch)가 아니라 main 에 있습니다"* ]] \
  && ! git -C "$REPO" merge-base --is-ancestor fr/nobase1 main \
  && pass "nobase1 기본 브랜치 설정과 기본 체크아웃이 어긋나면 병합 전에 멈춤" || fail "nobase1 — 병합 전 멈춤 안내 누락: rc=$nobase1_rc $nobase1_out"
[[ "$nobase1_out" != *"미감지"* ]] \
  && pass "nobase1 미감지 없음" || fail "nobase1 — 판정 불가인데 미감지 경고: $nobase1_out"

# --- merge output ---
echo "== archive.sh — git merge 출력: 성공은 보존, 자동 해소 성공은 보류, 해소 불가는 노출 =="

# 앞 구획(nobase1)이 기본 브랜치를 없는 이름으로 바꿔 두었으므로 되돌린다.
printf '{"default_branch": "main"}\n' > "$REPO/rd-workflow/config/workflow.json"
git -C "$REPO" add rd-workflow/config/workflow.json
git -C "$REPO" commit -q -m "config: 기본 브랜치 복구"

mo_sm="rd-workflow-workspace/.lifecycle/stage_metrics.tsv"
mo_hdr=$'# short_title\tfrom_status\tto_status\tepoch'
# 충돌 시나리오가 쓰는 stage_metrics.tsv 를 형식이 맞는 기준 상태로 맞춘다 (3-way 에 공통 조상이 필요).
printf '%s\nmo-base\t대기 중\t구현 중\t100\n' "$mo_hdr" > "$REPO/$mo_sm"
printf 'base\n' > "$REPO/x.txt"
git -C "$REPO" add -A
git -C "$REPO" commit -q -m "mo: 기준 stage_metrics"

# mo_diverge <slug> <main-sm-row> [x]  — fr 와 main 이 stage_metrics.tsv 끝에 서로 다른 행을 추가한다.
#   세 번째 인자 x 가 있으면 x.txt 도 양쪽에서 다르게 바꿔 함께 충돌시킨다.
mo_diverge() {
  local slug="$1" mrow="$2" withx="${3:-}"
  bash "$PROMOTE_SH" --short-title "$slug" --size large --source-fr - >/dev/null 2>&1
  printf '%s\t대기 중\t구현 중\t200\n' "$slug" >> "$REPO/.worktrees/$slug/$mo_sm"
  [[ -z "$withx" ]] || printf 'fr-side\n' > "$REPO/.worktrees/$slug/x.txt"
  printf 'work-%s\n' "$slug" > "$REPO/.worktrees/$slug/src-$slug.txt"
  git -C "$REPO/.worktrees/$slug" add -A
  git -C "$REPO/.worktrees/$slug" commit -q -m "구현: $slug"
  printf '%b' "$mrow" >> "$REPO/$mo_sm"
  [[ -z "$withx" ]] || printf 'main-side\n' > "$REPO/x.txt"
  git -C "$REPO" add -A
  git -C "$REPO" commit -q -m "main 쪽 추가: $slug"
}
mo_archive() {  # <slug> — 출력은 mo_out, 종료코드는 mo_rc
  mo_rc=0
  mo_out="$( cd "$REPO/.worktrees/$1" && bash "$ARCHIVE_SH" --no-remote --force-skip-review-check "테스트" --allow-status-mismatch "테스트" 2>&1 )" || mo_rc=$?
}

# 케이스 1 — 충돌 없는 merge 는 git 이 낸 출력이 그대로 보존된다.
bash "$PROMOTE_SH" --short-title mo1 --size large --source-fr - >/dev/null 2>&1
printf 'work-mo1\n' > "$REPO/.worktrees/mo1/src-mo1.txt"
git -C "$REPO/.worktrees/mo1" add -A
git -C "$REPO/.worktrees/mo1" commit -q -m "구현: mo1"
mo_clone="$(mktemp -d)" || { echo "mktemp 실패" >&2; exit 1; }
[[ -n "$mo_clone" && -d "$mo_clone" ]] || { echo "mktemp 경로 검증 실패" >&2; exit 1; }
_ast_cleanup+=("$mo_clone")
git clone -q "$REPO" "$mo_clone/c" 2>/dev/null
git -C "$mo_clone/c" config user.email t@t && git -C "$mo_clone/c" config user.name t
mo_expect="$(git -C "$mo_clone/c" merge --no-ff -m x origin/fr/mo1 2>&1)"
mo_expect="${mo_expect%%$'\n'*}"   # 첫 줄 (파이프+head 는 pipefail 에서 SIGPIPE 를 낸다)
mo_archive mo1
if [[ "$mo_rc" -eq 0 && -n "$mo_expect" && "$mo_out" == *"$mo_expect"* ]]; then
  pass "mo1: 충돌 없는 merge 의 git 출력('$mo_expect')이 보존된다"
else
  fail "mo1: git merge 출력 누락 — rc=$mo_rc expect='$mo_expect' out: $mo_out"
fi

# 케이스 2 — stage_metrics.tsv 단독 충돌의 자동 해소 성공은 git 의 실패 출력을 내지 않는다.
mo_diverge mo2 'mo2-main\t대기 중\t구현 중\t300\n'
mo_archive mo2
[[ "$mo_rc" -eq 0 ]] && pass "mo2: 자동 해소 발행이 rc=0 이다" || fail "mo2: rc=$mo_rc — $mo_out"
[[ "$mo_out" == *"줄 합집합으로 해결했습니다"* ]] \
  && pass "mo2: 해소 안내가 있다" || fail "mo2: 해소 안내 누락 — $mo_out"
if [[ "$mo_out" != *"Automatic merge failed"* && "$mo_out" != *"자동 병합이 실패했습니다"* && "$mo_out" != *"CONFLICT"* ]]; then
  pass "mo2: 해소 성공 출력에 git 실패 문구가 없다"
else
  fail "mo2: git 실패 문구가 새어 나왔다 — $mo_out"
fi

# 케이스 3 — stage_metrics.tsv 와 x.txt 동시 충돌은 멈추고 git 출력(CONFLICT)을 낸다.
mo_diverge mo3 'mo3-main\t대기 중\t구현 중\t300\n' x
mo_archive mo3
[[ "$mo_rc" -ne 0 ]] && pass "mo3: 해소 불가 충돌은 rc≠0 이다" || fail "mo3: rc=0 — $mo_out"
# 로케일을 건드리지 않으므로 git 출력의 언어에 의존하지 않고, git 만 내는 충돌 파일명 줄(x.txt)로 본다.
[[ "$mo_out" == *"x.txt"* ]] \
  && pass "mo3: 해소 불가 시 git 의 충돌 출력(x.txt 줄)을 낸다" || fail "mo3: git 충돌 출력 누락 — $mo_out"
git -C "$REPO" merge --abort >/dev/null 2>&1 || true

# 케이스 3b — stage_metrics.tsv 형식 오류(_sm_stop 경로)도 git 출력을 낸다.
mo_diverge mo3b 'mo3b-main\t대기 중\t300\n'
mo_archive mo3b
[[ "$mo_rc" -ne 0 ]] && pass "mo3b: 형식 오류 충돌은 rc≠0 이다" || fail "mo3b: rc=0 — $mo_out"
# archive 자신의 문구는 경로 없이 "stage_metrics.tsv" 만 쓰므로, 전체 경로 줄은 git 출력에서만 온다.
[[ "$mo_out" == *"$mo_sm"* && "$mo_out" == *"형식 오류"* ]] \
  && pass "mo3b: _sm_stop 경로가 사유와 git 출력을 함께 낸다" || fail "mo3b: git 출력/사유 누락 — $mo_out"
git -C "$REPO" merge --abort >/dev/null 2>&1 || true

# 케이스 4 — 기본 브랜치에 stage_metrics.tsv 가 없을 때 띄운 줄기와 기본 브랜치가 각자 파일을 만든 add/add 충돌을 푼다
#   (FR stage-metrics-add-add-auto-resolve). 헤더는 한 번, 기본 브랜치 행 뒤에 줄기의 새 행, 같은 행은 어느 쪽에서 왔든 한 번이다
#   (기본 쪽 안의 중복 mo4-main 포함).
git -C "$REPO" rm -q -- "$mo_sm"
git -C "$REPO" commit -q -m "main: stage_metrics 없음 (mo4)"
bash "$PROMOTE_SH" --short-title mo4 --size large --source-fr - >/dev/null 2>&1
mo4_wt="$REPO/.worktrees/mo4"
[[ -f "$mo4_wt/$mo_sm" ]] || printf '%s\n' "$mo_hdr" > "$mo4_wt/$mo_sm"
printf 'mo4-dup\t대기 중\t구현 중\t150\nmo4\t구현 중\t검증 중\t200\n' >> "$mo4_wt/$mo_sm"
printf 'work-mo4\n' > "$mo4_wt/src-mo4.txt"
git -C "$mo4_wt" add -A
git -C "$mo4_wt" commit -q -m "구현: mo4"
printf '%s\nmo4-main\t대기 중\t구현 중\t300\nmo4-dup\t대기 중\t구현 중\t150\nmo4-main\t대기 중\t구현 중\t300\n' "$mo_hdr" > "$REPO/$mo_sm"
git -C "$REPO" add -A
git -C "$REPO" commit -q -m "main: stage_metrics 새로 만듦 (mo4)"
mo_archive mo4
mo4_sm="$(git -C "$REPO" show "main:$mo_sm" 2>/dev/null || true)"
if [[ "$mo_rc" -eq 0 && "$mo_out" == *"stage_metrics.tsv 충돌을 줄 합집합으로 해결했습니다 (공통 조상에 파일 없음"* \
   && "$(sed -n 1p <<<"$mo4_sm")" == "$mo_hdr" && "$(grep -c '^# ' <<<"$mo4_sm")" == 1 \
   && "$(grep -c $'^mo4-dup\t' <<<"$mo4_sm")" == 1 && "$(grep -c $'^mo4-main\t' <<<"$mo4_sm")" == 1 \
   && "$(grep -n $'^mo4-main\t' <<<"$mo4_sm" | cut -d: -f1)" == 2 \
   && "$(grep -n $'^mo4\t구현 중\t검증 중\t200$' <<<"$mo4_sm" | cut -d: -f1)" -gt 2 ]]; then
  pass "mo4: add/add 발행 rc=0, 헤더 1번, 기본 브랜치 행 뒤에 줄기 행, 같은 행 1번"
else
  fail "mo4: rc=$mo_rc stage_metrics=[$mo4_sm] — $mo_out"
fi
git -C "$REPO" merge --abort >/dev/null 2>&1 || true

# 케이스 4h — add/add 에서 작업 쪽 헤더만 기준과 다르면 자동 해소하지 않는다(AC6). 작업 쪽 첫 줄은 합칠 때 버려지므로
#   결과 형식 검증으로는 잡히지 않는다 — 해소 함수를 직접 불러 본다(발행 한 번을 아낀다).
mo4h_d="$(mktemp -d)" || { echo "test_archive_worktree.sh: mo4h 임시 디렉터리 생성 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
printf '%s\nm\t대기 중\t구현 중\t1\n' "$mo_hdr" > "$mo4h_d/ours"
printf '# short_title\tfrom\tto\tepoch\nw\t구현 중\t검증 중\t2\n' > "$mo4h_d/theirs"
mo4h_rc=0; mo4h_why="$( source "$SCRIPT_DIR/_merge_precheck.sh" && RD_MERGE_RESOLVE_QUIET=1 \
  rd_merge_resolve_record "$mo_sm" "" "$mo4h_d/ours" "$mo4h_d/theirs" "$mo4h_d/out" && exit 0
  r=$?; printf '%s' "$RD_MERGE_RESOLVE_WHY"; exit "$r" )" || mo4h_rc=$?
if [[ "$mo4h_rc" == 1 && "$mo4h_why" == *"두 판의 헤더가 기준 헤더와 달라 자동 해소하지 않습니다"* ]]; then
  pass "mo4h: add/add 작업 쪽 헤더만 다르면 rc=1, 사유 줄"
else
  fail "mo4h: rc=$mo4h_rc why=[$mo4h_why]"
fi
rm -rf "$mo4h_d"

# CURRENT_TASK.md 충돌 (FR publish-path-interruptions D1) — fr 는 `대기 중` 줄을 `아카이브 보류` 로, main 은 같은 줄을 `구현 중` 으로 바꾼다.
# mo_ct_diverge <slug> [sm|x|ve|vedel|veonly]  — 케이스 사이에 main 의 CURRENT_TASK.md 를 `대기 중` 기준으로 되돌려 둔 뒤 시작한다.
#   ve     : sm + FUTURE_REQUESTS.md + verify-evidence 를 양쪽에서 다르게 바꾼다 (2026-11-01 실사례 네 파일 조합).
#   vedel  : fr 는 verify-evidence 를 지우고 main 은 바꾼다 (stage 3 없음).
#   veonly : verify-evidence 만 양쪽에서 다르게 바꾼다 — CURRENT_TASK.md 는 건드리지 않는다 (단독 충돌).
mo_ve="rd-workflow-workspace/.lifecycle/review-seals/verify-evidence"
mo_idx="rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"
mo_ev() {  # mo_ev <command 값> <파일> — 6키 증거 파일을 쓴다
  mkdir -p "$(dirname "$2")"
  printf 'schema=1\ncommand=%s\nexit-code=0\ntree-hash=0\nhead=0\nrecorded-at=0\n' "$1" > "$2"
}
mo_ct_diverge() {
  local slug="$1" extra="${2:-}" ct=1
  [[ "$extra" != veonly ]] || ct=0
  if ! grep -qx '대기 중' "$REPO/CURRENT_TASK.md"; then
    sed_inplace 's/^구현 중$/대기 중/' "$REPO/CURRENT_TASK.md"
    git -C "$REPO" add -A
    git -C "$REPO" commit -q -m "main: CURRENT_TASK 기준 복구 ($slug)"
  fi
  if [[ "$extra" == sm || "$extra" == ve ]]; then  # 앞 케이스(mo3b)가 main 에 남긴 형식 오류 행을 기준 상태로 되돌린다
    printf '%s\nmo-base\t대기 중\t구현 중\t100\n' "$mo_hdr" > "$REPO/$mo_sm"
    git -C "$REPO" add -A
    git -C "$REPO" commit -q -m "main: stage_metrics 기준 복구 ($slug)" || true
  fi
  case "$extra" in ve|vedel|veonly)  # 증거(·인덱스) 공통 조상
    mo_ev base "$REPO/$mo_ve"
    [[ "$extra" != ve ]] || printf '# FR\n\n## 인덱스\n\n| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |\n|---|---|---|---|---|---|---|\n' > "$REPO/$mo_idx"
    git -C "$REPO" add -A
    git -C "$REPO" commit -q -m "main: 증거 기준 ($slug)" || true ;;
  esac
  bash "$PROMOTE_SH" --short-title "$slug" --size large --source-fr - >/dev/null 2>&1
  (( ct )) && sed_inplace 's/^대기 중$/아카이브 보류/' "$REPO/.worktrees/$slug/CURRENT_TASK.md"
  printf 'work-%s\n' "$slug" > "$REPO/.worktrees/$slug/src-$slug.txt"
  [[ "$extra" != sm && "$extra" != ve ]] || printf '%s\t대기 중\t구현 중\t200\n' "$slug" >> "$REPO/.worktrees/$slug/$mo_sm"
  [[ "$extra" != x ]] || printf 'fr-side-%s\n' "$slug" > "$REPO/.worktrees/$slug/x.txt"
  case "$extra" in
    ve|veonly) mo_ev "fr-$slug" "$REPO/.worktrees/$slug/$mo_ve" ;;
    vedel) git -C "$REPO/.worktrees/$slug" rm -q -- "$mo_ve" ;;
  esac
  [[ "$extra" != ve ]] || printf '| 2026-02-02 | fr-%s | s | tooling | idea | - | [상세](items/fr-%s.md) |\n' "$slug" "$slug" >> "$REPO/.worktrees/$slug/$mo_idx"
  git -C "$REPO/.worktrees/$slug" add -A
  git -C "$REPO/.worktrees/$slug" commit -q -m "구현: $slug"
  (( ct )) && sed_inplace 's/^대기 중$/구현 중/' "$REPO/CURRENT_TASK.md"
  [[ "$extra" != sm && "$extra" != ve ]] || printf '%s-main\t대기 중\t구현 중\t300\n' "$slug" >> "$REPO/$mo_sm"
  [[ "$extra" != x ]] || printf 'main-side-%s\n' "$slug" > "$REPO/x.txt"
  case "$extra" in ve|vedel|veonly) mo_ev "main-$slug" "$REPO/$mo_ve" ;; esac
  [[ "$extra" != ve ]] || printf '| 2026-02-03 | main-%s | s | tooling | idea | - | [상세](items/main-%s.md) |\n' "$slug" "$slug" >> "$REPO/$mo_idx"
  git -C "$REPO" add -A
  git -C "$REPO" commit -q -m "main: $slug"
}

# T1 — CURRENT_TASK.md 단독 충돌은 main 쪽으로 해소된다.
mo_ct_diverge ct1
mo_archive ct1
[[ "$mo_rc" -eq 0 ]] && pass "T1: CURRENT_TASK.md 단독 충돌 발행이 rc=0 이다" || fail "T1: rc=$mo_rc — $mo_out"
[[ "$mo_out" == *"CURRENT_TASK.md 충돌을 main 쪽으로 해결했습니다"* ]] \
  && pass "T1: 해소 안내가 있다" || fail "T1: 해소 안내 누락 — $mo_out"
grep -qx '대기 중' "$REPO/CURRENT_TASK.md" \
  && pass "T1: 발행 뒤 main 의 CURRENT_TASK.md 가 기준 상태(대기 중)다" || fail "T1: CURRENT_TASK.md 에 '대기 중' 줄 없음"

# T2 — stage_metrics.tsv 충돌과 함께여도 둘 다 해소된다.
mo_ct_diverge ct2 sm
mo_archive ct2
[[ "$mo_rc" -eq 0 ]] && pass "T2: CURRENT_TASK.md + stage_metrics.tsv 충돌 발행이 rc=0 이다" || fail "T2: rc=$mo_rc — $mo_out"
[[ "$mo_out" == *"CURRENT_TASK.md 충돌을 main 쪽"* && "$mo_out" == *"stage_metrics.tsv 충돌을 줄 합집합으로 해결했습니다"* ]] \
  && pass "T2: 두 해소 안내가 모두 있다" || fail "T2: 해소 안내 누락 — $mo_out"

# T3 — 허용 집합 밖 파일(x.txt)이 함께 충돌하면 멈춘다.
mo_ct_diverge ct3 x
mo_archive ct3
[[ "$mo_rc" -ne 0 ]] && pass "T3: 허용 밖 파일이 섞인 충돌은 rc≠0 이다" || fail "T3: rc=0 — $mo_out"
[[ "$mo_out" == *"x.txt"* ]] \
  && pass "T3: git 충돌 출력(x.txt 줄)을 낸다" || fail "T3: git 충돌 출력 누락 — $mo_out"
[[ "$mo_out" != *"충돌은 해결했으나"* && "$mo_out" != *"병합 결과 반영 실패"* && "$mo_out" != *"해결했습니다"* ]] \
  && pass "T3: 자동 해소 분기에 들어가지 않는다" || fail "T3: 허용 밖 파일이 섞였는데 자동 해소를 시도했다 — $mo_out"
git -C "$REPO" merge --abort >/dev/null 2>&1 || true

# T4 — CURRENT_TASK.md·stage_metrics.tsv·FUTURE_REQUESTS.md·verify-evidence 네 파일 동시 충돌(2026-11-01 실사례 조합)이 모두 해소된다.
mo_ct_diverge ct4 ve
# merge-tree 는 충돌이 있으면 exit 1 이다 — 충돌이 기대값이므로 그 exit 는 받아 둔다.
mo_conf="$( { git -C "$REPO" merge-tree --write-tree --name-only main fr/ct4 || true; } | sed -n '2,/^$/p' | sed '/^$/d' | LC_ALL=C sort)"
mo_conf_want="$(printf '%s\n' CURRENT_TASK.md "$mo_sm" "$mo_idx" "$mo_ve" | LC_ALL=C sort)"
[[ "$mo_conf" == "$mo_conf_want" ]] \
  && pass "T4: 충돌 집합이 실사례와 같은 네 파일이다" || fail "T4: 충돌 집합이 다르다 — $mo_conf"
mo_ve_fr="$(git -C "$REPO" show fr/ct4:"$mo_ve")"
mo_archive ct4
[[ "$mo_rc" -eq 0 ]] && pass "T4: 네 파일 동시 충돌 발행이 rc=0 이다" || fail "T4: rc=$mo_rc — $mo_out"
[[ "$mo_out" == *"verify-evidence 충돌을 발행 줄기 쪽으로 해결했습니다"* && "$mo_out" == *"CURRENT_TASK.md 충돌을 main 쪽"* \
   && "$mo_out" == *"stage_metrics.tsv 충돌을 줄 합집합으로 해결했습니다"* && "$mo_out" == *"FUTURE_REQUESTS.md 충돌을 행 집합 병합으로 해결했습니다"* ]] \
  && pass "T4: 네 해소 안내가 모두 있다" || fail "T4: 해소 안내 누락 — $mo_out"
[[ "$(git -C "$REPO" show main:"$mo_ve")" == "$mo_ve_fr" ]] \
  && pass "T4: main 의 verify-evidence 가 발행 줄기 쪽 내용이다" || fail "T4: verify-evidence 가 fr 쪽 내용이 아니다"
git -C "$REPO" show main:"$mo_idx" | grep -q '| fr-ct4 |' && git -C "$REPO" show main:"$mo_idx" | grep -q '| main-ct4 |' \
  && pass "T4: 인덱스에 양쪽 신규 행이 남는다" || fail "T4: 인덱스 행 누락"
[[ "$mo_out" != *"Automatic merge failed"* && "$mo_out" != *"자동 병합이 실패했습니다"* && "$mo_out" != *"CONFLICT"* ]] \
  && pass "T4: 해소 성공 출력에 git 실패 문구가 없다" || fail "T4: git 실패 문구가 새어 나왔다 — $mo_out"
git -C "$REPO" merge --abort >/dev/null 2>&1 || true  # 실패했을 때 다음 케이스로 번지지 않게 한다

# T5 — fr 쪽이 verify-evidence 를 지운 충돌(stage 3 없음)은 멈춘다.
mo_ct_diverge ct5 vedel
mo_archive ct5
[[ "$mo_rc" -ne 0 ]] && pass "T5: 발행 줄기 쪽 증거가 없는 충돌은 rc≠0 이다" || fail "T5: rc=0 — $mo_out"
[[ "$mo_out" == *"verify-evidence 발행 줄기 쪽 버전이 없어"* && "$mo_out" != *"해결했습니다"* ]] \
  && pass "T5: 사유를 내고 자동 해소하지 않는다" || fail "T5: 자동 해소를 시도했거나 사유 누락 — $mo_out"
git -C "$REPO" merge --abort >/dev/null 2>&1 || true

# T6 — verify-evidence 단독 충돌도 자동 해소 분기에 들어간다 (change spec 2026-11-02-0740 D2 의 새 진입 항).
mo_ct_diverge ct6 veonly
mo_ve_fr="$(git -C "$REPO" show fr/ct6:"$mo_ve")"
mo_archive ct6
[[ "$mo_rc" -eq 0 && "$mo_out" == *"verify-evidence 충돌을 발행 줄기 쪽으로 해결했습니다"* ]] \
  && pass "T6: verify-evidence 단독 충돌이 자동 해소된다" || fail "T6: rc=$mo_rc — $mo_out"
[[ "$(git -C "$REPO" show main:"$mo_ve")" == "$mo_ve_fr" ]] \
  && pass "T6: main 의 verify-evidence 가 발행 줄기 쪽 내용이다" || fail "T6: verify-evidence 가 fr 쪽 내용이 아니다"
git -C "$REPO" merge --abort >/dev/null 2>&1 || true

# T1b — main 이 CURRENT_TASK.md 를 삭제하고 fr 이 수정한 delete/modify 충돌은 stage 2 가 없어 멈춘다.
if ! grep -qx '대기 중' "$REPO/CURRENT_TASK.md" 2>/dev/null; then
  git -C "$REPO" checkout -q HEAD -- CURRENT_TASK.md 2>/dev/null || true
  sed_inplace 's/^구현 중$/대기 중/' "$REPO/CURRENT_TASK.md"
  git -C "$REPO" add -A
  git -C "$REPO" commit -q -m "main: CURRENT_TASK 기준 복구 (ct1b)" || true
fi
bash "$PROMOTE_SH" --short-title ct1b --size large --source-fr - >/dev/null 2>&1
sed_inplace 's/^대기 중$/아카이브 보류/' "$REPO/.worktrees/ct1b/CURRENT_TASK.md"
printf 'work-ct1b\n' > "$REPO/.worktrees/ct1b/src-ct1b.txt"
git -C "$REPO/.worktrees/ct1b" add -A
git -C "$REPO/.worktrees/ct1b" commit -q -m "구현: ct1b"
git -C "$REPO" rm -q CURRENT_TASK.md
git -C "$REPO" commit -q -m "main: CURRENT_TASK 삭제 (ct1b)"
mo_archive ct1b
[[ "$mo_rc" -ne 0 ]] && pass "T1b: main 이 삭제한 CURRENT_TASK.md 충돌은 rc≠0 이다" || fail "T1b: rc=0 — $mo_out"
[[ "$mo_out" == *"CURRENT_TASK.md main 쪽 버전이 없어"* ]] \
  && pass "T1b: stage 2 부재 사유로 멈춘다" || fail "T1b: 멈춤 사유 누락 — $mo_out"
git -C "$REPO" merge --abort >/dev/null 2>&1 || true

# T8 — no-fr 에서 cleanup 커밋 이후 push 가 실패한 뒤의 재실행 (D3)
#
# cleanup 커밋은 Status 를 '대기 중' 으로, short-title 을 '-' 로 되돌린다. 재실행은 두
# 게이트(Status·seal)를 각각 자기 플래그로만 우회할 수 있어야 하고, 한 플래그만으로는
# 완료되지 않아야 한다. 최초 실패를 cleanup 이후로 만들기 위해 로컬 bare 원격의
# pre-receive hook 이 push 를 거부한다.
echo "== archive.sh — D3 no-fr cleanup 이후 재실행 (T8) =="
NF="$(mktemp -d)" || { echo "mktemp 실패" >&2; exit 1; }
NF="$(cd "$NF" && pwd -P)"
_ast_cleanup+=("$NF")
NFR="$NF/w"; NFO="$NF/o.git"
mkdir -p "$NFR/rd-workflow"
cp -R "$SCRIPT_DIR/.." "$NFR/rd-workflow/scripts"
git -C "$NFR" init -q -b main
git -C "$NFR" config user.email t@t && git -C "$NFR" config user.name t
mkdir -p "$NFR/rd-workflow-workspace/.lifecycle" "$NFR/rd-workflow-workspace/backlog/items"
cp "$TEMPLATE_GITIGNORE" "$NFR/.gitignore"
bash -c "source '$SCRIPT_DIR/_lifecycle_common.sh'; emit_current_task_baseline" > "$NFR/CURRENT_TASK.md"
printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=null\n' \
  > "$NFR/rd-workflow-workspace/.lifecycle/task-state"
printf '# Change Request\n\n## Source FR\n-\n' > "$NFR/REQUEST.md"
git -C "$NFR" add -A && git -C "$NFR" commit -q -m seed
git init -q --bare "$NFO"
git -C "$NFR" remote add origin "$NFO"
git -C "$NFR" push -q origin main
( cd "$NFR" && bash rd-workflow/scripts/rd task set-title nofr \
  && bash rd-workflow/scripts/rd task set-base HEAD \
  && bash rd-workflow/scripts/rd task set-status "구현 중" ) >/dev/null 2>&1
printf 'code\n' > "$NFR/src.txt"
git -C "$NFR" add -A && git -C "$NFR" commit -q -m "구현"
nf_archive() {  # <인자...> — 출력은 nf_out, 종료코드는 nf_rc
  nf_rc=0
  nf_out="$( cd "$NFR" && bash rd-workflow/scripts/lifecycle/archive.sh "$@" 2>&1 )" || nf_rc=$?
}
nf_task_field() { sed -n "s/^$1=//p" "$NFR/rd-workflow-workspace/.lifecycle/task-state"; }

printf '#!/bin/sh\necho "pre-receive 거부(테스트)" >&2\nexit 1\n' > "$NFO/hooks/pre-receive"
chmod +x "$NFO/hooks/pre-receive"

# 최초 발행: 유효 seal 도 보류 Status 도 없는 fixture 라 두 플래그가 모두 필요하다.
nf_archive --force-skip-review-check "테스트" --allow-status-mismatch "테스트"
[[ "$nf_rc" -ne 0 && "$nf_out" == *"main push 실패"* && "$nf_out" == *"pre-receive 거부(테스트)"* ]] \
  && pass "T8: 최초 발행이 push 거부(pre-receive)로 실패한다" || fail "T8: 최초 실패 양상이 다르다 rc=$nf_rc — $nf_out"
[[ "$(git -C "$NFR" log -1 --format=%s)" == *"archive nofr metadata 정리"* && "$(nf_task_field status)" == "대기 중" && "$(nf_task_field short-title)" == "-" ]] \
  && pass "T8: 실패 시점에 cleanup 커밋이 이미 있다(Status=대기 중, short-title=-)" || fail "T8: cleanup 이후 실패가 아니다 — $(git -C "$NFR" log -1 --format=%s)"
[[ "$(git -C "$NFO" rev-parse main)" != "$(git -C "$NFR" rev-parse main)" ]] \
  && pass "T8: 원격 main 은 아직 cleanup 커밋을 받지 못했다" || fail "T8: 원격이 이미 따라왔다"

# 재실행 — short-title 이 '-' 이면 slug 단계가 먼저 set-title 을 요구한다. 이 단계는 이 줄기의 변경이 아니다.
nf_archive
[[ "$nf_rc" -ne 0 && "$nf_out" == *"rd task set-title"* ]] \
  && pass "T8: cleanup 직후(short-title=-) 재실행은 set-title 안내로 멈춘다(기존 동작)" || fail "T8: 예상 밖 rc=$nf_rc — $nf_out"
( cd "$NFR" && bash rd-workflow/scripts/rd task set-title nofr ) >/dev/null 2>&1

# 미커밋 상태(HEAD 의 short-title 은 '-')로도 같은 안내에 닿는다 — 판독은 워킹트리가 아니라 HEAD.
nf_archive --force-dirty
[[ "$nf_rc" -ne 0 && "$nf_out" == *"cleanup 이후 상태"* ]] \
  && pass "T8: HEAD(short-title=-, 대기 중) 재실행 → cleanup 이후 안내" || fail "T8: cleanup 안내 누락 rc=$nf_rc — $nf_out"

git -C "$NFR" add -A && git -C "$NFR" commit -q -m "chore: set-title 복구"
nf_head_before="$(git -C "$NFR" rev-parse HEAD)"

nf_archive
[[ "$nf_rc" -ne 0 && "$nf_out" == *"cleanup 이후 상태"* && "$nf_out" == *"--force-skip-review-check"* && "$nf_out" == *"--allow-status-mismatch"* ]] \
  && pass "T8: 플래그 없음 → cleanup 이후 안내와 두 플래그 이름" || fail "T8: 플래그 없음 안내 누락 rc=$nf_rc — $nf_out"
nf_archive --force-skip-review-check "테스트"
[[ "$nf_rc" -ne 0 && "$nf_out" == *"cleanup 이후 상태"* && "$nf_out" != *"종결 마커 검증 실패"* ]] \
  && pass "T8: force 만 → 같은 cleanup 안내로 거부(seal 우회가 Status 를 우회하지 않는다)" || fail "T8: force 만 — rc=$nf_rc — $nf_out"
nf_archive --allow-status-mismatch "테스트"
[[ "$nf_rc" -ne 0 && "$nf_out" == *"종결 마커 검증 실패"* && "$nf_out" != *"cleanup 이후 상태"* ]] \
  && pass "T8: allow 만 → Status 통과 후 seal 검사 문구로 거부" || fail "T8: allow 만 — rc=$nf_rc — $nf_out"
[[ "$(git -C "$NFR" rev-parse HEAD)" == "$nf_head_before" ]] \
  && pass "T8: 거부된 재실행은 HEAD 를 바꾸지 않는다" || fail "T8: 거부인데 HEAD 가 바뀌었다"

rm -f "$NFO/hooks/pre-receive"
nf_archive --force-skip-review-check "테스트" --allow-status-mismatch "테스트"
[[ "$nf_rc" -eq 0 ]] && pass "T8: 두 플래그(hook 제거) → 재실행이 완료된다" || fail "T8: 두 플래그인데 실패 rc=$nf_rc — $nf_out"
[[ "$(git -C "$NFO" rev-parse main)" == "$(git -C "$NFR" rev-parse main)" ]] \
  && pass "T8: 원격 main 이 로컬 main 을 따라왔다" || fail "T8: push 되지 않았다"

fi
# ── 구간 2: 병렬 발행 충돌·Issue 닫기 (사례마다 ap_repo 로 새 저장소) ──
if _in_part 2; then
# ---------------------------------------------------------------------------
# 병렬 발행의 task-state 충돌 해소와 발행 뒤 Issue 닫기 (change spec 2026-11-17-1710 D1·D3·D4)
# ---------------------------------------------------------------------------
echo "== archive.sh — 병렬 발행의 task-state 충돌 해소 (A1) =="
AT="$(mktemp -d)" || { echo "mktemp 실패" >&2; exit 1; }
AT="$(cd "$AT" && pwd -P)"
_ast_cleanup+=("$AT")
ATR="$AT/w"
ap_repo "$ATR" prev
ap_promote "$ATR" ts1
ap_promote "$ATR" ts2
ap_set_field "$ATR/.worktrees/ts2" status "아카이브 보류"
ap_archive "$ATR/.worktrees/ts1"
[[ "$ap_rc" -eq 0 ]] && pass "A1: 먼저 나간 줄기(ts1) 발행이 rc=0 이다" || fail "A1: ts1 발행 실패 rc=$ap_rc — $ap_out"
ap_archive "$ATR/.worktrees/ts2"
[[ "$ap_rc" -eq 0 ]] && pass "A1: task-state 가 충돌하는 늦은 줄기(ts2) 발행이 rc=0 이다" || fail "A1: ts2 rc=$ap_rc — $ap_out"
[[ "$ap_out" == *"archive: task-state 충돌을 발행 줄기 쪽으로 해결했습니다 (정리 단계가 기준 상태로 되돌립니다)"* ]] \
  && pass "A1: task-state 해소 안내가 있다" || fail "A1: 해소 안내 누락 — $ap_out"
a1_ts="$(git -C "$ATR" show main:rd-workflow-workspace/.lifecycle/task-state)"
[[ "$a1_ts" == *$'\nstatus=대기 중\n'* && "$a1_ts" == *$'\nfr-branch=null\n'* ]] \
  && pass "A1: 발행 뒤 main 의 task-state 가 기준 상태(대기 중·fr-branch=null)다" || fail "A1: task-state 가 기준 상태가 아니다 — $a1_ts"
[[ "$(git -C "$ATR" show main:CURRENT_TASK.md)" == "$(bash -c "source '$SCRIPT_DIR/_lifecycle_common.sh'; emit_current_task_baseline")" ]] \
  && pass "A1: 발행 뒤 main 의 CURRENT_TASK.md 가 baseline 이다" || fail "A1: CURRENT_TASK.md 가 baseline 이 아니다"
git -C "$ATR" show main:rd-workflow-workspace/.lifecycle/stage_metrics.tsv | grep -q $'^ts2\t아카이브 보류\t대기 중\t' \
  && pass "A1: stage_metrics 에 늦은 줄기의 「아카이브 보류→대기 중」 전이 행이 있다" || fail "A1: ts2 전이 행 누락 — $(git -C "$ATR" show main:rd-workflow-workspace/.lifecycle/stage_metrics.tsv 2>&1)"
[[ "$(git -C "$ATR" log -1 --format=%s main)" == "chore(lifecycle): archive ts2 metadata 정리" ]] \
  && pass "A1: 늦은 줄기의 정리 커밋이 main 끝에 있다" || fail "A1: 정리 커밋 누락 — $(git -C "$ATR" log -3 --format=%s main)"

echo "== archive.sh — 인덱스 병합기가 거부하는 충돌은 병합 전에 멈춘다 (A2) =="
a2_idx="rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"
printf '# FR\n\n## 인덱스\n\n| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |\n|---|---|---|---|---|---|---|\n| 2026-01-01 | base | s | tooling | idea | - | [상세](items/base.md) |\n<!-- 여러 줄\n주석 -->\n' > "$ATR/$a2_idx"
git -C "$ATR" add -A
git -C "$ATR" commit -q -m "main: 여러 줄 주석 인덱스"
ap_promote "$ATR" ix1
ap_promote "$ATR" ix2
for _a2 in ix1 ix2; do
  printf '| 2026-02-02 | fr-%s | s | tooling | idea | - | [상세](items/fr-%s.md) |\n' "$_a2" "$_a2" >> "$ATR/.worktrees/$_a2/$a2_idx"
  git -C "$ATR/.worktrees/$_a2" add -A
  git -C "$ATR/.worktrees/$_a2" commit -q -m "등록: $_a2"
done
ap_archive "$ATR/.worktrees/ix1"
[[ "$ap_rc" -eq 0 ]] && pass "A2: 먼저 나간 줄기(ix1) 발행이 rc=0 이다" || fail "A2: ix1 rc=$ap_rc — $ap_out"
a2_head="$(git -C "$ATR" rev-parse HEAD)"
ap_archive "$ATR/.worktrees/ix2"
[[ "$ap_rc" -ne 0 ]] && pass "A2: 병합기가 거부하는 인덱스 충돌은 rc≠0 이다" || fail "A2: rc=0 — $ap_out"
# --git-path 는 저장소 기준 상대 경로를 내므로 절대 경로로 받는다(상대 경로면 이 셸의 cwd 기준으로 읽혀 늘 「없음」이 된다).
a2_mh="$(git -C "$ATR" rev-parse --path-format=absolute --git-path MERGE_HEAD)"
[[ -n "$a2_mh" && ! -e "$a2_mh" && -z "$(git -C "$ATR" ls-files -u)" ]] \
  && pass "A2: 기본 체크아웃에 MERGE_HEAD·충돌 항목이 없다(병합을 시작하지 않았다)" || fail "A2: 병합이 시작됐다(MERGE_HEAD='$a2_mh') — $ap_out"
[[ "$(git -C "$ATR" rev-parse HEAD)" == "$a2_head" ]] \
  && pass "A2: 기본 체크아웃 HEAD 가 바뀌지 않았다" || fail "A2: HEAD 가 바뀌었다"
git -C "$ATR" merge --abort >/dev/null 2>&1 || true

echo "== archive.sh — 원격 발행 뒤 Source FR 의 Issue 닫기 (A3·A4·A5·A6) =="
# 원격: origin URL 은 https://github.com/o/r.git 이고 url.<bare>.insteadOf 로 로컬 bare 에 잇는다.
#   `git remote get-url` 은 insteadOf 를 적용한 값을 내므로, bare 디렉터리 이름을 `gh@github.com:o/r.git` 로 두어
#   issue_queue.sh commit-url 이 그 값을 `o/r` 로 읽게 한다(git 은 콜론 앞에 / 가 있어 로컬 경로로 다룬다).
AP="$(mktemp -d)" || { echo "mktemp 실패" >&2; exit 1; }
AP="$(cd "$AP" && pwd -P)"
_ast_cleanup+=("$AP")
APR="$AP/w"; APO="$AP/gh@github.com:o/r.git"
ap_repo "$APR" -
ap_item "$APR" i1 'o/r#1'; ap_item "$APR" i2 'o/r#2'; ap_item "$APR" i3 '-'
ap_item "$APR" i5 'o/r#5'; ap_item "$APR" i6 'o/r#6'; ap_item "$APR" i7 'o/r#7'
ap_item "$APR" i15 'https://github.com/o/r/issues/15'
ap_item "$APR" i16 'https://github.com/o/r/issues/16, o/r#17'; ap_item "$APR" i18 'o/r#18'
ap_item "$APR" i19 'o/r#19'   # 장부의 html_url 키 행이 다른 FR 에 연결돼 있어 close-fr 가 남기는 행(AC2)
# 특수 문자 경로: glob 문자 `a[1]` 와 그 패턴에 맞는 다른 FR `a1`, 공백, 셸 메타문자 `;`.
ap_item "$APR" 'a[1]' 'o/r#10'; ap_item "$APR" a1 'o/r#11'
ap_item "$APR" 'space name' 'o/r#13'; ap_item "$APR" 'semi;printf INJECTED;' 'o/r#14'
git -C "$APR" add -A && git -C "$APR" commit -q -m "FR 상세"
git init -q --bare "$APO"
git -C "$APR" remote add origin https://github.com/o/r.git
git -C "$APR" config "url.$APO.insteadOf" https://github.com/o/r.git
git -C "$APR" push -q origin main
ap_it="rd-workflow-workspace/backlog/items"

# A3 — 한 실행에 FR 일곱 개: 열림·닫힘·연결 없음·상세 없음·댓글 실패·조회 실패·닫기 실패(조회 실패 #7 을 #6 앞에 둔다).
#   여기에 특수 문자 경로 셋을 얹는다: `a[1]`(#10 — glob 으로 `a1`(#11) 을 고르면 안 됨), 공백(#13)·`;`(#14) 경로는 닫기 실패로
#   재실행 줄을 내게 한다.
ap_promote "$APR" ia
ap_set_field "$APR/.worktrees/ia" source-fr "$ap_it/i15.md|$ap_it/i16.md|$ap_it/i18.md|$ap_it/i1.md|$ap_it/i2.md|$ap_it/i3.md|$ap_it/gone.md|$ap_it/i5.md|$ap_it/i7.md|$ap_it/i6.md|$ap_it/a[1].md|$ap_it/space name.md|$ap_it/semi;printf INJECTED;.md|$ap_it/i19.md"
gh_reset
gh_issue 1 open; gh_issue 2 closed; gh_issue 5 open; gh_issue 6 open
gh_issue 10 open; gh_issue 11 open; gh_issue 13 open; gh_issue 14 open
# #15 는 URL 값이고 장부에는 호스트 없이 선점한 행이 있다 — 지우지 않고 남은 사실과 forget 명령을 보여야 한다.
printf '{"state":"open","assignees":[]}\n' > "$GHF/resp/api_repos_o_r_issues_15"
printf 'o/r\t15\thttps://github.com/o/r/issues/15\t-\t2026-11-16T00:00:00Z\n' > "$RD_ISSUE_LEDGER"
# #16·#17 은 한 FR 이다 — #17 조회가 실패해도 닫은 #16 의 남은 행 안내가 나와야 한다.
gh_issue 16 open; gh_fail api_repos_o_r_issues_17
printf 'o/r\t16\thttps://github.com/o/r/issues/16\t-\t2026-11-16T00:00:00Z\n' >> "$RD_ISSUE_LEDGER"
# #18 은 닫은 뒤 장부 잠금이 잡혀 정리만 실패한다 — forget 줄을 내고 close-fr 재실행은 안내하지 않아야 한다.
gh_issue 18 open
printf 'o/r\t18\thttps://github.com/o/r/issues/18\t-\t2026-11-16T00:00:00Z\n' >> "$RD_ISSUE_LEDGER"
# #19 는 html_url 키(github.com/o/r)의 행이 다른 FR(2026-11-21-public)에 연결돼 있다 — close-fr 가 그 행을 남기고, 발행 출력이 그 사실을 알려야 한다.
printf '{"state":"open","assignees":[],"html_url":"https://github.com/o/r/issues/19"}\n' > "$GHF/resp/api_repos_o_r_issues_19"
printf 'github.com/o/r\t19\thttps://github.com/o/r/issues/19\t2026-11-21-public\t2026-11-16T00:00:00Z\n' >> "$RD_ISSUE_LEDGER"
mkdir "$RD_ISSUE_LEDGER.lock"; export RD_ISSUE_LOCK_WAIT=0.2
gh_fail issue_comment_5; gh_fail issue_close_6; gh_fail api_repos_o_r_issues_7
gh_fail issue_close_13; gh_fail issue_close_14
ap_archive "$APR/.worktrees/ia"
a3_out="$ap_out"
rmdir "$RD_ISSUE_LEDGER.lock"; unset RD_ISSUE_LOCK_WAIT
a3_pub="$(git -C "$APO" rev-parse main)"
[[ "$ap_rc" -eq 0 ]] && pass "A3: Issue 닫기 실패가 섞여도 발행은 rc=0 이다" || fail "A3: rc=$ap_rc — $a3_out"
[[ "$a3_pub" == "$(git -C "$APR" rev-parse main)" ]] && pass "A3: 원격 main 이 발행 커밋이다" || fail "A3: 원격 main 이 로컬과 다르다"
[[ "$a3_out" == *"archive: Issue 를 닫았습니다: https://github.com/o/r/issues/1"* ]] \
  && pass "A3: 열린 #1 을 닫았다고 알린다" || fail "A3: #1 닫음 줄 누락 — $a3_out"
[[ "$a3_out" == *"archive: Issue 가 이미 닫혀 있어 건너뜁니다: https://github.com/o/r/issues/2"* ]] \
  && pass "A3: 닫힌 #2 는 건너뛴다고 알린다" || fail "A3: #2 건너뜀 줄 누락 — $a3_out"
[[ "$a3_out" == *"archive: Issue 를 닫았습니다: https://github.com/o/r/issues/15"* && "$a3_out" == *"archive: 장부에 호스트 없는 선점 행 o/r#15 이 남았습니다 — 같은 Issue 면 bash rd-workflow/scripts/issue_queue.sh forget o/r 15 로 장부 행만 지우십시오"* ]] \
  && pass "A3: URL 값 #15 를 닫고 남은 호스트 없는 선점 행과 forget 명령을 알린다" || fail "A3: #15 닫음·장부 안내 누락 — $a3_out"
[[ "$a3_out" == *"archive: Issue 를 닫았습니다: https://github.com/o/r/issues/16"* && "$a3_out" == *"선점 행 o/r#16 이 남았습니다 — 같은 Issue 면 bash rd-workflow/scripts/issue_queue.sh forget o/r 16 로"* && "$a3_out" == *"archive: WARNING — Issue 닫기 실패 ($ap_it/i16.md)"* ]] \
  && pass "A3: 같은 FR 의 #17 이 실패해도 닫은 #16 과 남은 선점 행 안내를 보인다" || fail "A3: #16 부분 실패 안내 누락 — $a3_out"
[[ "$a3_out" == *"archive: WARNING — Issue 닫기 실패 ($ap_it/i18.md)"* && "$a3_out" == *"archive:   장부 정리: bash rd-workflow/scripts/issue_queue.sh forget o/r 18"* && "$a3_out" != *"close-fr $ap_it/i18.md"* ]] \
  && pass "A3: 장부 정리만 실패한 #18 은 forget 줄을 내고 close-fr 재실행 줄은 내지 않는다" || fail "A3: #18 안내 — $a3_out"
[[ "$a3_out" == *"archive: 다른 FR(2026-11-21-public)에 연결된 선점 행 github.com/o/r#19 은 남겼습니다 — 그 FR 의 선점입니다"* ]] \
  && pass "A3-i19-notice: 다른 FR 의 선점 행을 남겼다고 발행 출력에 알린다" || fail "A3-i19-notice: 안내 누락 — $a3_out"
[[ "$a3_out" != *"WARNING — Issue 닫기 실패 ($ap_it/i19.md)"* ]] \
  && pass "A3-i19-nowarn: 다른 FR 의 선점 행은 닫기 실패 경고로 보이지 않는다" || fail "A3-i19-nowarn: 경고가 있다 — $a3_out"
[[ "$(gh_count 'issue close 1 --repo o/r')" == 1 ]] && pass "A3: #1 닫기 호출 1회" || fail "A3: #1 닫기 호출 수 $(gh_count 'issue close 1 --repo o/r') — $(<"$GHF/gh.log")"
[[ "$(gh_count 'issue comment 2 ')" == 0 && "$(gh_count 'issue close 2 ')" == 0 ]] \
  && pass "A3: 닫힌 #2 에 댓글·닫기 호출이 없다" || fail "A3: #2 호출 — $(<"$GHF/gh.log")"
[[ "$(gh_count 'issue close 5 ')" == 0 ]] && pass "A3: 댓글이 실패한 #5 는 닫지 않는다" || fail "A3: #5 닫기 호출 — $(<"$GHF/gh.log")"
[[ "$(gh_count 'issue comment 6 ')" == 1 ]] && pass "A3: 앞 FR 의 실패 뒤에도 #6 을 처리한다(댓글 1회)" || fail "A3: #6 댓글 호출 수 $(gh_count 'issue comment 6 ') — $(<"$GHF/gh.log")"
[[ "$(gh_count 'issue comment 7 ')" == 0 && "$(gh_count 'issue close 7 ')" == 0 ]] \
  && pass "A3: 조회 실패한 #7 에 댓글·닫기 호출이 없다" || fail "A3: #7 호출 — $(<"$GHF/gh.log")"
a3_rerun() { printf 'archive:   재실행: bash rd-workflow/scripts/issue_queue.sh close-fr %s/%s.md --skip-closed --commit-url https://github.com/o/r/commit/%s' "$ap_it" "$1" "$a3_pub"; }
[[ "$a3_out" == *"archive: WARNING — Issue 닫기 실패 ($ap_it/i7.md): Issue 를 조회하지 못했습니다"* && "$a3_out" == *"$(a3_rerun i7)"* ]] \
  && pass "A3: #7 조회 실패 경고와 재실행 줄이 있다" || fail "A3: #7 경고·재실행 누락 — $a3_out"
[[ "$a3_out" == *"archive: WARNING — Issue 닫기 실패 ($ap_it/gone.md)"* && "$a3_out" == *"archive:   수동 조치: 발행 커밋에 이 FR 상세가 없어 연결된 Issue 를 알 수 없습니다. 상세 파일의 github-issue 를 확인해 Issue 를 직접 닫으십시오."* ]] \
  && pass "A3: 상세 없는 FR 은 경고와 수동 조치 줄을 낸다" || fail "A3: 상세 없음 경고·수동 조치 누락 — $a3_out"
[[ "$a3_out" != *"close-fr $ap_it/gone.md"* ]] \
  && pass "A3: 상세 없는 FR 에는 재실행 줄이 없다" || fail "A3: 상세 없는 FR 에 재실행 줄이 있다 — $a3_out"
[[ "$a3_out" == *"archive: WARNING — Issue 닫기 실패 ($ap_it/i5.md):"* && "$a3_out" == *"$(a3_rerun i5)"* ]] \
  && pass "A3: #5 댓글 실패 경고와 재실행 줄이 있다" || fail "A3: #5 경고·재실행 누락 — $a3_out"
a3_w6="$(printf '%s\n' "$a3_out" | grep -F "archive: WARNING — Issue 닫기 실패 ($ap_it/i6.md):" || true)"
[[ "$a3_w6" == *"(댓글은 달렸습니다)" && "$a3_out" == *"$(a3_rerun i6)"* ]] \
  && pass "A3: #6 닫기 실패 경고 끝에 「(댓글은 달렸습니다)」 와 재실행 줄이 있다" || fail "A3: #6 경고 — '$a3_w6' — $a3_out"
[[ "$a3_out" != *"close-fr $ap_it/i3.md"* && "$a3_out" != *"($ap_it/i3.md)"* ]] \
  && pass "A3: 연결 없는 FR 은 경고·재실행 줄이 없다" || fail "A3: 연결 없는 FR 에 줄이 있다 — $a3_out"
[[ "$(gh_count 'issue close 10 --repo o/r')" == 1 && "$(gh_count 'issues/11')" == 0 && "$(gh_count ' 11 --repo')" == 0 ]] \
  && pass "A3: glob 문자 경로 a[1] 은 그 FR(#10)만 닫고 패턴에 맞는 다른 FR(#11)은 부르지 않는다" || fail "A3: a[1] 선택 — $(<"$GHF/gh.log")"
# 공백·셸 메타문자 경로의 재실행 줄을 기본 체크아웃에서 그대로 실행한다 — 한 인자로 전달돼 닫히고, `;` 뒤가 명령으로 실행되지 않아야 한다.
a3_sp="$(printf '%s\n' "$a3_out" | sed -n 's/^archive:   재실행: //p' | grep -F 'items/space' || true)"
a3_semi="$(printf '%s\n' "$a3_out" | sed -n 's/^archive:   재실행: //p' | grep -F 'items/semi' || true)"
rm -f "$GHF/fail/issue_close_13" "$GHF/fail/issue_close_14"; : > "$GHF/gh.log"
a3_sp_rc=0; a3_sp_out="$( cd "$APR" && eval "$a3_sp" 2>&1 )" || a3_sp_rc=$?
[[ -n "$a3_sp" && "$a3_sp_rc" -eq 0 && "$(gh_count 'issue close 13 --repo o/r')" == 1 ]] \
  && pass "A3: 공백 경로의 재실행 줄이 상세 경로를 한 인자로 넘겨 Issue 를 닫는다" || fail "A3: 공백 경로 재실행 rc=$a3_sp_rc cmd='$a3_sp' out='$a3_sp_out' — $(<"$GHF/gh.log")"
a3_semi_rc=0; a3_semi_out="$( cd "$APR" && eval "$a3_semi" 2>&1 )" || a3_semi_rc=$?
[[ -n "$a3_semi" && "$a3_semi_rc" -eq 0 && "$a3_semi_out" != *INJECTED* && "$(gh_count 'issue close 14 --repo o/r')" == 1 ]] \
  && pass "A3: 셸 메타문자 경로의 재실행 줄이 다른 명령을 실행하지 않고 Issue 를 닫는다" || fail "A3: ; 경로 재실행 rc=$a3_semi_rc cmd='$a3_semi' out='$a3_semi_out' — $(<"$GHF/gh.log")"
# 재실행 실효성 — #5 의 실패 표식을 지우고 출력된 명령을 기본 체크아웃에서 그대로 실행한다.
a3_cmd="$(printf '%s\n' "$a3_out" | sed -n 's/^archive:   재실행: //p' | grep -F "$ap_it/i5.md" || true)"
rm -f "$GHF/fail/issue_comment_5"; : > "$GHF/gh.log"
a3_rc=0; ( cd "$APR" && eval "$a3_cmd" ) >/dev/null 2>&1 || a3_rc=$?
[[ -n "$a3_cmd" && "$a3_rc" -eq 0 && "$(gh_count 'issue close 5 --repo o/r')" == 1 ]] \
  && pass "A3: 출력된 #5 재실행 명령이 기본 체크아웃에서 Issue 를 닫는다" || fail "A3: 재실행 실효성 rc=$a3_rc cmd='$a3_cmd' — $(<"$GHF/gh.log")"

# A5 — 로컬 전용 모드(--no-remote)는 연결된 FR 이 있어도 gh 를 부르지 않는다.
ap_promote "$APR" ie
ap_set_field "$APR/.worktrees/ie" source-fr "$ap_it/i1.md"
gh_reset; gh_issue 1 open
ap_archive "$APR/.worktrees/ie" --no-remote
[[ "$ap_rc" -eq 0 && ! -s "$GHF/gh.log" ]] \
  && pass "A5: 로컬 전용 발행은 gh 를 부르지 않는다" || fail "A5: rc=$ap_rc gh.log='$(<"$GHF/gh.log")' — $ap_out"
git -C "$APR" push -q origin main   # 다음 사례의 원격을 로컬에 맞춘다

# A4 — origin 을 해석할 수 없는 로컬 경로로 두면 커밋 URL 을 만들지 못한다 → 경고·재실행 줄, gh 0회.
APP="$AP/plain.git"
git init -q --bare "$APP"
git -C "$APR" remote set-url origin "$APP"
git -C "$APR" push -q origin main
ap_promote "$APR" ic
ap_set_field "$APR/.worktrees/ic" source-fr "$ap_it/i1.md"
gh_reset; gh_issue 1 open
ap_archive "$APR/.worktrees/ic"
a4_pub="$(git -C "$APP" rev-parse main)"
[[ "$ap_rc" -eq 0 ]] && pass "A4: 커밋 URL 을 못 만들어도 발행은 rc=0 이다" || fail "A4: rc=$ap_rc — $ap_out"
[[ "$ap_out" == *"archive: WARNING — Issue 닫기 실패 ($ap_it/i1.md):"* ]] \
  && pass "A4: 경고 첫 줄이 있다" || fail "A4: 경고 누락 — $ap_out"
[[ "$ap_out" == *"archive:   재실행: bash rd-workflow/scripts/issue_queue.sh close-fr $ap_it/i1.md --skip-closed --commit-url \"\$(bash rd-workflow/scripts/issue_queue.sh commit-url $a4_pub)\""* ]] \
  && pass "A4: 재실행 줄이 commit-url 명령 치환을 담는다" || fail "A4: 재실행 줄 누락 — $ap_out"
[[ ! -s "$GHF/gh.log" ]] && pass "A4: gh 를 부르지 않는다" || fail "A4: gh 호출 — $(<"$GHF/gh.log")"

# A6 — 기본 브랜치 push 가 실패하면 Issue 를 닫지 않는다.
#   origin 을 해석 가능한 URL(https + insteadOf)로 되돌린다 — 해석 불가 origin 이면 push 앞에서 닫더라도 커밋 URL 단계에서
#   gh 를 부르지 않아 이 단언이 순서 결함을 잡지 못한다.
git -C "$APR" remote set-url origin https://github.com/o/r.git
git -C "$APR" push -q origin main
ap_promote "$APR" id
ap_set_field "$APR/.worktrees/id" source-fr "$ap_it/i1.md"
printf '#!/bin/sh\necho "pre-receive 거부(테스트)" >&2\nexit 1\n' > "$APO/hooks/pre-receive"
chmod +x "$APO/hooks/pre-receive"
gh_reset; gh_issue 1 open
ap_archive "$APR/.worktrees/id"
[[ "$ap_rc" -ne 0 && "$ap_out" == *"main push 실패"* ]] && pass "A6: push 거부로 발행이 rc≠0 이다" || fail "A6: rc=$ap_rc — $ap_out"
[[ ! -s "$GHF/gh.log" ]] && pass "A6: push 실패 시 gh 를 부르지 않는다" || fail "A6: gh 호출 — $(<"$GHF/gh.log")"
rm -f "$APO/hooks/pre-receive"

echo "== archive.sh — no-fr 발행의 Issue 닫기 보류 기록 (A7) =="
A7="$(mktemp -d)" || { echo "mktemp 실패" >&2; exit 1; }
A7="$(cd "$A7" && pwd -P)"
_ast_cleanup+=("$A7")
A7R="$A7/w"; A7O="$A7/gh@github.com:o/r.git"
ap_repo "$A7R" -
for _a7 in 1 3 4 5 8; do ap_item "$A7R" "i$_a7" "o/r#$_a7"; done
ap_item "$A7R" 'pipe|name' 'o/r#1'   # 파일 이름에 `|` 가 든 단일 Source FR — A7a 가 쓴다
git -C "$A7R" add -A && git -C "$A7R" commit -q -m "FR 상세"
git init -q --bare "$A7O"
git -C "$A7R" remote add origin https://github.com/o/r.git
git -C "$A7R" config "url.$A7O.insteadOf" https://github.com/o/r.git
git -C "$A7R" push -q origin main
a7_rec="$A7R/.git/rd-archive-issues"
a7_work() {  # a7_work <source-fr 경로|-> — no-fr 작업 `repeat` 를 기본 체크아웃에 커밋한다
  ( cd "$A7R" && bash rd-workflow/scripts/rd task set-title repeat \
    && bash rd-workflow/scripts/rd task set-base HEAD \
    && bash rd-workflow/scripts/rd task set-status "구현 중" ) >/dev/null 2>&1
  [[ "$1" == "-" ]] || ( cd "$A7R" && bash rd-workflow/scripts/rd task set-source-fr "$1" ) >/dev/null 2>&1
  printf 'code-%s\n' "$RANDOM" >> "$A7R/src.txt"
  git -C "$A7R" add -A && git -C "$A7R" commit -q -m "구현: repeat"
}
a7_hook() { printf '#!/bin/sh\necho "pre-receive 거부(테스트)" >&2\nexit 1\n' > "$A7O/hooks/pre-receive"; chmod +x "$A7O/hooks/pre-receive"; }
a7_recs() { ls "$a7_rec" 2>/dev/null | LC_ALL=C sort | tr '\n' ' '; }
# a7_plain [인자...] — 두 감사 옵션 없이 기본 체크아웃에서 archive.sh 를 부른다(출력 ap_out, 종료코드 ap_rc).
a7_plain() { ap_rc=0; ap_out="$( cd "$A7R" && bash rd-workflow/scripts/lifecycle/archive.sh "$@" 2>&1 )" || ap_rc=$?; }
# a7_other_up — 색인에 다른 진행 중 작업 other(fr/other worktree, tip 이 main 에서 닿지 않음)를 만든다. a7_other_down 이 치운다.
#   없으면 새는 실수: 대상 없는 archive·rollback 이 색인의 다른 작업을 골라 발행하거나 지움.
a7_other_up() {
  a7_ow="$A7/wt-other"
  a7_idx="$(cd "$A7R" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_path')"
  a7_idx_had=0; [[ -f "$a7_idx" ]] && a7_idx_had=1
  git -C "$A7R" worktree add -q -b fr/other "$a7_ow" HEAD
  printf 'other-%s\n' "$RANDOM" > "$a7_ow/other-work.txt"
  git -C "$a7_ow" add other-work.txt && git -C "$a7_ow" commit -q -m "구현: other"
  printf 'schema=1\nshort-title=other\nstatus=구현 중\nfr-branch=fr/other\nworktree-path=%s\nsource-fr=-\nbase-commit=null\nreview-session=null\n' "$a7_ow" \
    > "$a7_ow/rd-workflow-workspace/.lifecycle/task-state"
  # task-state 를 커밋해 worktree 를 깨끗하게 둔다 — 잘못 고르면 other 가 실제로 병합·tag 되게 하는 조건이다(더러우면 발행이 먼저 멈춰 결함이 가려진다).
  git -C "$a7_ow" add -A && git -C "$a7_ow" commit -q -m "progress: other task-state"
  ( cd "$A7R" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert other fr-branch=fr/other worktree-path="$1"' _ "$a7_ow" )
  if git -C "$A7R" merge-base --is-ancestor fr/other main; then fail "a7_other_up: fr/other 가 main 의 조상이다(사전 조건)"; fi
}
a7_other_down() {
  git -C "$A7R" worktree remove --force "$a7_ow" >/dev/null 2>&1 || true
  git -C "$A7R" branch -D fr/other >/dev/null 2>&1 || true
  ( cd "$A7R" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_remove other' ) || true
  [[ "$a7_idx_had" == 1 ]] || rm -f "$a7_idx"
  return 0
}
# a7_fns <이름...> — archive.sh 에서 그 이름의 함수 정의만 꺼낸다(test_archive_submodule.sh 의 arch_fns 와 같은 방식).
a7_fns() {
  awk -v names=" $* " '
    /^[A-Za-z_][A-Za-z0-9_]*\(\) *\{/ { n = $0; sub(/\(.*/, "", n); on = (index(names, " " n " ") > 0) }
    on { print; if ($0 ~ /^\}/ || ($0 ~ /^[A-Za-z_][A-Za-z0-9_]*\(\) *\{.*\}[[:space:]]*$/)) on = 0 }' "$SCRIPT_DIR/archive.sh"
}
a7_call() {  # a7_call <SLUG> <함수 [인자...]> — 기본 체크아웃에서 archive.sh 의 함수를 서브셸로 부른다
  local _slug="$1"; shift
  ( cd "$A7R" && source "$SCRIPT_DIR/slug.sh" && source "$SCRIPT_DIR/_lifecycle_common.sh" && source "$SCRIPT_DIR/_team_publish_common.sh" \
    && source "$SCRIPT_DIR/_direct_pr_common.sh" \
    && eval "$(a7_fns _archive_nofr_gate_tip _archive_nofr_retry_commit _archive_nofr_name_hint _archive_field_at _archive_status_at _archive_only_lifecycle_paths)" \
    && SLUG="$_slug" BRANCH_MODE=no-fr && "$@" ) 2>&1
}

# A7a — 첫 실행 성공: push 뒤 원격 추적 ref 가 발행 커밋과 같아도 #1 을 닫고, 끝나면 기록이 없다.
#   Source FR 은 이름에 `|` 가 든 단일 경로다 — 두 FR 로 찢으면 상세를 찾지 못해 #1 을 닫지 못한다.
a7_work "$ap_it/pipe|name.md"
# t_A7a_with_index — 색인에 다른 진행 중 작업(other, fr/other worktree)이 있어도 기본 체크아웃에서 대상 없이 부른 archive 는
# 기본 체크아웃 작업(no-fr)을 발행하고 other 를 건드리지 않는다. 끝에서 other 를 지워 A7b 이후가 종전 상태에서 돈다.
# 없으면 새는 실수: 대상 판정 결과를 받는 archive.sh 가 색인 작업의 fr 브랜치를 발행함.
a7_ow="$A7/wt-other"
a7_idx="$(cd "$A7R" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_path')"
a7_idx_had=0; [[ -f "$a7_idx" ]] && a7_idx_had=1
git -C "$A7R" worktree add -q -b fr/other "$a7_ow" HEAD
# other 의 task-state 는 fr 작업으로 둔다 — 브랜치에 커밋된 기본 체크아웃 task-state(fr-branch=null)를 그대로 두면 archive 가
# other 를 골라도 no-fr 발행으로 흘러 결함이 보이지 않는다.
printf 'schema=1\nshort-title=other\nstatus=구현 중\nfr-branch=fr/other\nworktree-path=%s\nsource-fr=-\nbase-commit=null\nreview-session=null\n' "$a7_ow" \
  > "$a7_ow/rd-workflow-workspace/.lifecycle/task-state"
( cd "$A7R" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert other fr-branch=fr/other worktree-path="$1"' _ "$a7_ow" )
a7_head="$(git -C "$A7R" rev-parse HEAD)"
a7_tags0="$(git -C "$A7R" tag --list | LC_ALL=C sort | tr '\n' ' ')"
gh_reset; gh_issue 1 open
ap_archive "$A7R"
a7_newtags="$(git -C "$A7R" tag --list | LC_ALL=C sort | tr '\n' ' ')"
git -C "$A7O" merge-base --is-ancestor "$a7_head" main 2>/dev/null \
  && pass "t_A7a_with_index: 원격 main 에 기본 체크아웃 작업 커밋이 발행됐다" || fail "t_A7a_with_index: 원격 main 에 작업 커밋이 없다 — $ap_out"
[[ "$a7_newtags" != "$a7_tags0" && "$a7_newtags" == *"/repeat "* && "$a7_newtags" != *"/other "* ]] \
  && pass "t_A7a_with_index: 기본 체크아웃 작업(repeat)의 태그만 생겼다" || fail "t_A7a_with_index: 태그 전 [$a7_tags0] 후 [$a7_newtags]"
( cd "$A7R" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_slugs' ) | grep -qx other \
  && pass "t_A7a_with_index: 색인 other 행이 진행 중으로 남았다" || fail "t_A7a_with_index: 색인 other 행이 사라지거나 정리 대기가 됐다"
git -C "$A7R" rev-parse -q --verify refs/heads/fr/other >/dev/null && [[ -d "$a7_ow" ]] \
  && pass "t_A7a_with_index: fr/other 브랜치와 worktree 가 그대로다" || fail "t_A7a_with_index: fr/other 브랜치 또는 worktree 가 사라졌다"
git -C "$A7R" worktree remove --force "$a7_ow" >/dev/null 2>&1 || true
git -C "$A7R" branch -D fr/other >/dev/null 2>&1 || true
( cd "$A7R" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_remove other' ) || true
# 색인 파일이 원래 없었으면 지운다 — 남으면 색인을 써 본 저장소로 판정돼 A7b 의 기본 체크아웃 set-status 가 막힌다.
[[ "$a7_idx_had" == 1 ]] || rm -f "$a7_idx"
[[ "$ap_rc" -eq 0 ]] && pass "A7a: no-fr 발행이 rc=0 이다" || fail "A7a: rc=$ap_rc — $ap_out"
[[ "$(git -C "$A7R" rev-parse refs/remotes/origin/main)" == "$(git -C "$A7O" rev-parse main)" ]] \
  && pass "A7a: push 뒤 원격 추적 ref 가 발행 커밋과 같다" || fail "A7a: 원격 추적 ref 가 다르다"
[[ "$(gh_count 'issue close 1 --repo o/r')" == 1 ]] && pass "A7a: #1 을 닫는다(이름에 | 가 든 단일 Source FR)" || fail "A7a: #1 닫기 호출 수 $(gh_count 'issue close 1 --repo o/r') — $ap_out"
[[ -z "$(a7_recs)" ]] && pass "A7a: 끝난 뒤 보류 기록이 없다" || fail "A7a: 기록이 남았다 — $(a7_recs)"

# A7b — 같은 이름·Source FR 없음: #1 을 다시 고르지 않는다.
a7_work -
gh_reset
ap_archive "$A7R"
[[ "$ap_rc" -eq 0 && ! -s "$GHF/gh.log" ]] && pass "A7b: Source FR 없는 같은 이름 작업은 gh 를 부르지 않는다" || fail "A7b: rc=$ap_rc gh.log='$(<"$GHF/gh.log")' — $ap_out"

# A7c — 발행 커밋의 조상이 아닌 작업 커밋 이름의 기록(#8)은 쓰지 않고 남겨 둔다.
a7_orphan="$(git -C "$A7R" commit-tree "HEAD^{tree}" -p HEAD -m "버려진 작업")"
mkdir -p "$a7_rec"
printf 'source-fr=%s/i8.md\n' "$ap_it" > "$a7_rec/$a7_orphan"
a7_work -
gh_reset; gh_issue 8 open
ap_archive "$A7R"
[[ "$ap_rc" -eq 0 && "$(gh_count 'issues/8')" == 0 && "$(gh_count ' 8 --repo')" == 0 ]] \
  && pass "A7c: 조상이 아닌 기록의 #8 을 부르지 않는다" || fail "A7c: rc=$ap_rc gh.log='$(<"$GHF/gh.log")'"
[[ -f "$a7_rec/$a7_orphan" ]] && pass "A7c: 조상이 아닌 기록은 남는다" || fail "A7c: 조상이 아닌 기록이 지워졌다"

# A7e — 같은 이름 이어 발행: push 실패로 남은 #4 기록과 새 작업의 #5 를 함께 닫는다.
a7_work "$ap_it/i4.md"
a7_hook
gh_reset
ap_archive "$A7R"
[[ "$ap_rc" -ne 0 && ! -s "$GHF/gh.log" ]] && pass "A7e: #4 작업이 push 실패로 멈추고 gh 를 부르지 않는다" || fail "A7e: 첫 실행 rc=$ap_rc — $ap_out"
a7_work "$ap_it/i5.md"
rm -f "$A7O/hooks/pre-receive"
gh_reset; gh_issue 4 open; gh_issue 5 open
ap_archive "$A7R"
[[ "$ap_rc" -eq 0 ]] && pass "A7e: 이어 발행이 rc=0 이다" || fail "A7e: rc=$ap_rc — $ap_out"
[[ "$(gh_count 'issue close 4 --repo o/r')" == 1 && "$(gh_count 'issue close 5 --repo o/r')" == 1 ]] \
  && pass "A7e: #4·#5 를 각각 한 번 닫는다" || fail "A7e: 닫기 호출 — $(<"$GHF/gh.log")"
[[ "$(a7_recs)" == "$a7_orphan " ]] && pass "A7e: 두 기록은 지워지고 비조상 기록만 남는다" || fail "A7e: 남은 기록 '$(a7_recs)' (기대 '$a7_orphan ')"

# A7d — 정리 뒤 push 실패 → set-title 복구 커밋 → 재실행: 첫 실행의 기록(#3)을 재정리 커밋 기준으로 고른다.
#   AC3·AC4: 색인에 다른 진행 중 작업(other)이 있어도 기본 체크아웃 작업의 재시도는 그 작업이고 other 를 건드리지 않는다.
#   첫 정리 커밋의 부모는 Status `아카이브 보류` 여야 사슬의 C1 이 된다(실제 발행 대기 상태).
a7_work "$ap_it/i3.md"
ap_set_field "$A7R" status "아카이브 보류"
[[ "$(_a7s="$(git -C "$A7R" show HEAD:rd-workflow-workspace/.lifecycle/task-state)"; printf '%s\n' "$_a7s" | sed -n 's/^status=//p')" == "아카이브 보류" ]] \
  && pass "A7d(사전 조건): HEAD task-state Status 가 아카이브 보류다" || fail "A7d(사전 조건): Status 가 아카이브 보류가 아니다"
a7_w3="$(git -C "$A7R" rev-parse HEAD)"
a7_other_up
a7_hook
gh_reset
ap_archive "$A7R"
[[ "$ap_rc" -ne 0 && -f "$a7_rec/$a7_w3" ]] && pass "A7d: push 실패 뒤 작업 커밋 이름의 보류 기록이 남는다" || fail "A7d: rc=$ap_rc 기록='$(a7_recs)' — $ap_out"
# AC3a — 작업 이름이 `-` 인 정리 직후, 옵션 없이 부르면 기본 체크아웃 작업의 재시도로 보고 set-title 안내로 멈춘다.
a7_plain
[[ "$ap_rc" -ne 0 && "$ap_out" == *"발행 재시도로 봅니다"* && "$ap_out" == *"rd task set-title"* ]] \
  && pass "AC3a: 정리 직후 옵션 없는 재실행은 재시도로 보고 set-title 안내로 멈춘다" || fail "AC3a: rc=$ap_rc — $ap_out"
( cd "$A7R" && bash rd-workflow/scripts/rd task set-title repeat ) >/dev/null 2>&1
git -C "$A7R" add -A && git -C "$A7R" commit -q -m "chore: set-title 복구"
# AC3b — 복구 뒤 옵션 없이: 재시도로 보고 「cleanup 이후 상태」 안내와 두 옵션 이름으로 멈추고 HEAD 를 바꾸지 않는다.
a7d_head="$(git -C "$A7R" rev-parse HEAD)"
a7_plain
[[ "$ap_rc" -ne 0 && "$ap_out" == *"발행 재시도로 봅니다"* && "$ap_out" == *"cleanup 이후 상태"* && "$ap_out" == *"--force-skip-review-check"* && "$ap_out" == *"--allow-status-mismatch"* \
   && "$(git -C "$A7R" rev-parse HEAD)" == "$a7d_head" ]] \
  && pass "AC3b: 복구 뒤 옵션 없는 재실행은 재시도 안내와 두 옵션 이름으로 멈추고 HEAD 가 그대로다" || fail "AC3b: rc=$ap_rc — $ap_out"
# AC4 취소 — 재시도 상태(작업 없음)에서 대상 없이 부른 rollback 은 other 를 고르지 않는다.
a7_ref0="$(git -C "$A7R" rev-parse fr/other)"
a7_rb_rc=0
a7_rb_out="$( cd "$A7R" && bash rd-workflow/scripts/lifecycle/promote_rollback.sh 2>&1 )" || a7_rb_rc=$?
[[ "$a7_rb_rc" -ne 0 && "$a7_rb_out" == *"자동으로 고르지 않습니다"* && "$a7_rb_out" == *"- other"* && "$a7_rb_out" == *"--task"* \
   && "$(git -C "$A7R" rev-parse fr/other)" == "$a7_ref0" && -d "$a7_ow" ]] \
  && pass "AC4: 재시도 상태의 대상 없는 rollback 은 other 를 고르지 않고 목록·--task 로 멈춘다" || fail "AC4: rc=$a7_rb_rc — $a7_rb_out"
# AC3c — 두 감사 옵션으로 재실행하면 기본 체크아웃 작업(repeat)만 발행되고 other 는 병합·tag 되지 않는다.
a7_other_oid="$(git -C "$A7R" rev-parse fr/other)"
rm -f "$A7O/hooks/pre-receive"
gh_reset; gh_issue 3 open
ap_archive "$A7R"
a7d_pub="$(git -C "$A7O" rev-parse main)"
[[ "$ap_rc" -eq 0 ]] && pass "A7d: 재실행이 rc=0 이다" || fail "A7d: rc=$ap_rc — $ap_out"
[[ "$(gh_count 'issue close 3 --repo o/r')" == 1 ]] && pass "A7d: 재실행이 #3 을 닫는다" || fail "A7d: #3 닫기 호출 — $(<"$GHF/gh.log") — $ap_out"
[[ "$(gh_count "issue comment 3 --repo o/r --body 반영 커밋: https://github.com/o/r/commit/$a7d_pub")" == 1 ]] \
  && pass "A7d: 댓글의 커밋 URL 이 재실행의 발행 커밋이다" || fail "A7d: 댓글 URL — $(<"$GHF/gh.log") (발행 $a7d_pub)"
a7d_tags="$( { git -C "$A7R" tag --list; git -C "$A7O" tag --list; } )"
a7d_ptags="$(git -C "$A7O" tag --points-at main)"
[[ "$(git -C "$A7O" rev-parse main)" == "$(git -C "$A7R" rev-parse main)" ]] \
  && ! git -C "$A7R" merge-base --is-ancestor "$a7_other_oid" main \
  && ! printf '%s\n' "$a7d_tags" | grep -Eq '^fr/.*/other(-[0-9]+)?$' \
  && printf '%s\n' "$a7d_ptags" | grep -Eq '^fr/.*/repeat(-[0-9]+)?$' \
  && pass "AC3c: 기본 체크아웃 작업(repeat)만 발행·tag 되고 other 는 병합·tag 되지 않았다" \
  || fail "AC3c: other oid 병합 여부·tag 가 어긋남 — tags=[$a7d_tags] points-at=[$a7d_ptags] — $ap_out"
a7_other_down

# A7f — 로컬 전용(--no-remote) no-fr 발행은 보류 기록을 쓰지 않고 gh 도 부르지 않는다.
a7_recs_before="$(a7_recs)"
a7_work "$ap_it/i1.md"
a7_wf="$(git -C "$A7R" rev-parse HEAD)"
gh_reset; gh_issue 1 open
ap_archive "$A7R" --no-remote
[[ "$ap_rc" -eq 0 && ! -e "$a7_rec/$a7_wf" && "$(a7_recs)" == "$a7_recs_before" ]] \
  && pass "A7f: 로컬 전용 no-fr 발행은 보류 기록을 쓰지 않는다" || fail "A7f: rc=$ap_rc 기록='$(a7_recs)' (전 '$a7_recs_before') — $ap_out"
[[ ! -s "$GHF/gh.log" ]] && pass "A7f: 로컬 전용 no-fr 발행은 gh 를 부르지 않는다" || fail "A7f: gh 호출 — $(<"$GHF/gh.log")"

# A7g — push 가 두 번 실패한 사슬(C1→R1→C2→R2): 정리 커밋이 HEAD 에서 멀어도 기본 체크아웃 작업의 재시도로 보고,
#   팀 저장소 반영 게이트 대상은 C1 의 부모이며, 작업 이름 안내가 복구 커밋을 안내한다(D3·D8·D9).
#   없으면 새는 실수: 두 번째 실패 뒤 옵션 없는 재실행이 재시도로 보이지 않아 색인 작업으로 흘러가거나 「진행 중인 작업이 없습니다」 로 멈춤.
a7_work -
ap_set_field "$A7R" status "아카이브 보류"
a7_hook
gh_reset
ap_archive "$A7R"
a7g_c1="$(git -C "$A7R" rev-parse HEAD)"
a7g_c1p="$(git -C "$A7R" rev-parse "${a7g_c1}^1")"
[[ "$ap_rc" -ne 0 ]] && pass "A7g: 첫 발행이 push 에서 실패한다(C1 생성)" || fail "A7g: 첫 실행 rc=$ap_rc — $ap_out"
# 진행 중 0건인 색인 파일(행을 넣었다 지움)을 남긴다 — 색인이 있어도 재시도로 봐야 한다.
a7g_idx="$(cd "$A7R" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_path')"
a7g_idx_had=0; [[ -f "$a7g_idx" ]] && a7g_idx_had=1
( cd "$A7R" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_index_upsert gtmp fr-branch=fr/gtmp worktree-path=/nonexistent; tasks_index_remove gtmp' )
( cd "$A7R" && bash rd-workflow/scripts/rd task set-title repeat ) >/dev/null 2>&1
git -C "$A7R" add -A && git -C "$A7R" commit -q -m "chore: set-title 복구"
a7g_r1="$(git -C "$A7R" rev-parse HEAD)"
ap_archive "$A7R"
[[ "$ap_rc" -ne 0 && "$(git -C "$A7R" log -1 --format=%s)" == "chore(lifecycle): archive repeat metadata 정리" && "$(git -C "$A7R" rev-parse HEAD^)" == "$a7g_r1" ]] \
  && pass "A7g: 두 번째 발행도 push 에서 실패하고 C2 가 R1 위에 생긴다" || fail "A7g: 두 번째 실행 rc=$ap_rc HEAD='$(git -C "$A7R" log -1 --format=%s)' — $ap_out"
( cd "$A7R" && bash rd-workflow/scripts/rd task set-title repeat ) >/dev/null 2>&1
git -C "$A7R" add -A && git -C "$A7R" commit -q -m "chore: set-title 복구"
a7g_head="$(git -C "$A7R" rev-parse HEAD)"
a7g_hint="$(a7_call renamed _archive_nofr_name_hint)"
a7g_recov='archive:   다시 실행: bash rd-workflow/scripts/rd task set-title repeat --force (복구 전용) → git commit -m "chore(lifecycle): repeat 작업 이름 복구" -- rd-workflow-workspace/.lifecycle/task-state CURRENT_TASK.md → archive.sh 재실행'
[[ "$a7g_hint" == *"원인 후보: 첫 실행의 작업 이름은 repeat 인데 이번 실행은 renamed 입니다"* && "$a7g_hint" == *"$a7g_recov"* \
   && "$(printf '%s\n' "$a7g_hint" | grep -cF '다시 실행:')" == 1 ]] \
  && pass "A7g-hint: 두 번 실패한 사슬에서도 작업 이름 복구 줄을 안내한다" || fail "A7g-hint: 안내 누락 — $a7g_hint"
a7_plain
[[ "$ap_rc" -ne 0 && "$ap_out" == *"발행 재시도로 봅니다"* && "$ap_out" == *"cleanup 이후 상태"* && "$ap_out" == *"--force-skip-review-check"* && "$ap_out" == *"--allow-status-mismatch"* \
   && "$ap_out" != *"진행 중인 작업이 없습니다"* && "$(git -C "$A7R" rev-parse HEAD)" == "$a7g_head" ]] \
  && pass "A7g-1: 두 번 실패한 사슬의 옵션 없는 재실행은 재시도 안내로 멈추고 HEAD 가 그대로다" || fail "A7g-1: rc=$ap_rc — $ap_out"
a7g_tip="$(a7_call repeat _archive_nofr_gate_tip)"
[[ "$a7g_tip" == "$a7g_c1p" ]] \
  && pass "A7g-gate: 팀 저장소 반영 게이트 대상이 C1 의 부모다" || fail "A7g-gate: tip=[$a7g_tip] 기대 [$a7g_c1p]"
rm -f "$A7O/hooks/pre-receive"
gh_reset
ap_archive "$A7R"
a7g_ptags="$(git -C "$A7O" tag --points-at main)"
[[ "$ap_rc" -eq 0 && "$(git -C "$A7O" rev-parse main)" == "$(git -C "$A7R" rev-parse main)" && "$ap_out" != *"진행 중인 작업이 없습니다"* ]] \
  && printf '%s\n' "$a7g_ptags" | grep -Eq '^fr/.*/repeat(-[0-9]+)?$' \
  && pass "A7g-2: 두 감사 옵션 재실행이 발행하고 repeat tag 가 원격 main 을 가리킨다" || fail "A7g-2: rc=$ap_rc tags=[$a7g_ptags] — $ap_out"
[[ "$a7g_idx_had" == 1 ]] || rm -f "$a7g_idx"

# A7h — 발행을 모두 마친 뒤(HEAD 가 정리 커밋, 작업 이름 `-`)·사슬이 끊긴 뒤·--fr-branch 명시·fr 작업의 정리 커밋 모양(D3·D5).
#   없으면 새는 실수: 대상 없는 archive 가 색인 작업(other)을 골라 발행함.
a7_other_up
a7h_other_oid="$(git -C "$A7R" rev-parse fr/other)"
a7_plain
[[ "$ap_rc" -ne 0 && "$ap_out" == *"발행 재시도로 봅니다"* && "$ap_out" == *"rd task set-title"* ]] \
  && ! git -C "$A7R" merge-base --is-ancestor "$a7h_other_oid" main \
  && pass "A7h-1: 발행을 모두 마친 뒤 옵션 없는 호출은 기본 체크아웃 작업으로 보고 set-title 안내로 멈추며 other 를 건드리지 않는다" || fail "A7h-1: rc=$ap_rc — $ap_out"
# 사슬을 끊는다 — 일반 작업 커밋 하나. 이 뒤에는 기본 체크아웃에 작업이 없고 색인에 other 만 진행 중이다.
printf 'chain-break-%s\n' "$RANDOM" >> "$A7R/src.txt"
git -C "$A7R" add -A && git -C "$A7R" commit -q -m "chore: 사슬 끊기"
a7h_snap() {
  printf '%s|%s|%s|%s|%s' "$(git -C "$A7R" rev-parse main)" "$(git -C "$A7R" rev-parse fr/other)" \
    "$(tr '\n' ',' < "$a7_ow/rd-workflow-workspace/.lifecycle/task-state")" "$(tr '\n' ',' < "$a7_idx")" "$(git -C "$A7R" tag --list | LC_ALL=C sort | tr '\n' ' ')"
}
a7h_before="$(a7h_snap)"
a7_plain
[[ "$ap_rc" -ne 0 && "$ap_out" == *"자동으로 고르지 않습니다"* && "$ap_out" == *"- other"* && "$ap_out" == *"--task"* && "$(a7h_snap)" == "$a7h_before" ]] \
  && pass "A7h-2: 사슬이 끊긴 뒤 대상 없는 호출은 other 를 고르지 않고 목록·--task 로 멈추며 아무것도 바꾸지 않는다" || fail "A7h-2: rc=$ap_rc — $ap_out"
a7_plain --dry-run --fr-branch fr/other
[[ "$ap_rc" -eq 0 && "$ap_out" == *"would archive: branch=fr/other"* && "$ap_out" != *"자동으로 고르지 않습니다"* ]] \
  && pass "A7h-3: --fr-branch 만 준 호출은 대상 판정 없이 그 브랜치로 진행한다" || fail "A7h-3: rc=$ap_rc — $ap_out"
# A7h-4 — fr 작업의 정리 커밋 모양(첫 부모가 병합 커밋, fr-branch=fr/x)은 재시도 사슬이 아니다.
a7h_base="$(git -C "$A7R" rev-parse HEAD)"
git -C "$A7R" checkout -q -b fr/x
printf 'schema=1\nshort-title=x\nstatus=아카이브 보류\nfr-branch=fr/x\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=null\n' \
  > "$A7R/rd-workflow-workspace/.lifecycle/task-state"
printf 'x-work\n' > "$A7R/x-work.txt"
git -C "$A7R" add -A && git -C "$A7R" commit -q -m "구현: x"
git -C "$A7R" checkout -q main
git -C "$A7R" merge -q --no-ff fr/x -m "merge: fr/x"
printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=null\n' \
  > "$A7R/rd-workflow-workspace/.lifecycle/task-state"
git -C "$A7R" add -A && git -C "$A7R" commit -q -m "chore(lifecycle): archive x metadata 정리"
a7_plain
[[ "$ap_rc" -ne 0 && "$ap_out" != *"발행 재시도로 봅니다"* && "$ap_out" == *"자동으로 고르지 않습니다"* ]] \
  && pass "A7h-4: fr 작업의 정리 커밋 모양은 재시도로 보지 않는다" || fail "A7h-4: rc=$ap_rc — $ap_out"
git -C "$A7R" reset -q --hard "$a7h_base"
git -C "$A7R" branch -D fr/x >/dev/null 2>&1 || true
a7_other_down

fi
# ── 구간 3: 재실행 판 경고·중복 발행·followTags (사례마다 새 저장소) ──
if _in_part 3; then
# ---------------------------------------------------------------------------
# 재실행 판 비교 경고 (change spec 2026-11-19-1430 D1)
# ---------------------------------------------------------------------------
echo "== archive.sh — 재실행이 발행 대상과 다른 스크립트 판으로 돌면 알림 (D1) =="
rv_has() {  # rv_has <출력> <고정 문자열> <라벨> — 없으면 fail
  [[ "$1" == *"$2"* ]] && return 0
  fail "$3 — 없음: [$2] — 출력: $1"; return 1
}
rv_fixture() {  # rv_fixture — 작업 worktree 하나(rvw)가 있는 저장소를 만든다. 경로는 rv_repo.
  local d
  d="$(mktemp -d)" || { echo "mktemp 실패" >&2; exit 1; }
  d="$(cd "$d" && pwd -P)"
  _ast_cleanup+=("$d")
  rv_repo="$d/w"
  ap_repo "$rv_repo" prev
  ap_promote "$rv_repo" rvw
}
rv_script_commit() {  # 작업 worktree 의 lifecycle 스크립트 하나에 주석 한 줄을 더해 커밋한다
  printf '# D1 테스트용 주석\n' >> "$rv_repo/.worktrees/rvw/rd-workflow/scripts/lifecycle/promote.sh"
  git -C "$rv_repo/.worktrees/rvw" add -A
  git -C "$rv_repo/.worktrees/rvw" commit -q -m "fix: D1 테스트용 스크립트 변경"
}

# t_reexec_version_quiet — 스크립트를 바꾸지 않은 발행에는 경고가 없다.
rv_fixture
ap_archive "$rv_repo/.worktrees/rvw"
[[ "$ap_rc" -eq 0 ]] && pass "t_reexec_version_quiet: 발행이 rc=0 이다" || fail "t_reexec_version_quiet: rc=$ap_rc — $ap_out"
[[ "$ap_out" != *"WARNING — 이번 발행은"* ]] \
  && pass "t_reexec_version_quiet: 스크립트가 같으면 경고가 없다" || fail "t_reexec_version_quiet: 있으면 안 됨: [WARNING — 이번 발행은] — 출력: $ap_out"

# t_reexec_version_warn — 대상에만 있는 스크립트 커밋이 있으면 제목과 함께 알린다.
rv_fixture
rv_script_commit
ap_archive "$rv_repo/.worktrees/rvw"
[[ "$ap_rc" -eq 0 ]] && pass "t_reexec_version_warn: 발행이 rc=0 이다(알림만 한다)" || fail "t_reexec_version_warn: rc=$ap_rc — $ap_out"
rv_has "$ap_out" "이번 발행은 기본 체크아웃의 rd-workflow/scripts 로 돕니다" "t_reexec_version_warn: 경고 줄" \
  && rv_has "$ap_out" "fix: D1 테스트용 스크립트 변경" "t_reexec_version_warn: 커밋 제목" \
  && rv_has "$ap_out" "이번 발행에 쓰이지 않는 변경:" "t_reexec_version_warn: 커밋 머리" \
  && pass "t_reexec_version_warn: 경고와 커밋 제목을 낸다"

# t_reexec_version_mixed — 기본 체크아웃에만 있는 미커밋 스크립트 차이도 함께 낸다.
rv_fixture
rv_script_commit
printf '# 기본 체크아웃 미커밋\n' >> "$rv_repo/rd-workflow/scripts/_task_common.sh"
ap_archive "$rv_repo/.worktrees/rvw"
rv_has "$ap_out" "fix: D1 테스트용 스크립트 변경" "t_reexec_version_mixed: 커밋 제목" \
  && rv_has "$ap_out" "기본 체크아웃에만 있는 차이 파일:" "t_reexec_version_mixed: 차이 파일 머리" \
  && rv_has "$ap_out" "rd-workflow/scripts/_task_common.sh" "t_reexec_version_mixed: 차이 파일 경로" \
  && pass "t_reexec_version_mixed: 커밋 제목과 기본 체크아웃 차이 파일을 함께 낸다"

# t_reexec_version_default_ahead — fr 을 딴 뒤 기본 브랜치에만 스크립트 커밋이 들어오고 대상은 스크립트를
# 바꾸지 않았으면, 재실행 판과 merge 결과 판이 같으므로 경고하지 않는다.
rv_fixture
printf '# 기본 브랜치에만 있는 변경\n' >> "$rv_repo/rd-workflow/scripts/_task_common.sh"
git -C "$rv_repo" add -A
git -C "$rv_repo" commit -q -m "fix: 기본 브랜치 스크립트 변경"
ap_archive "$rv_repo/.worktrees/rvw"
[[ "$ap_rc" -eq 0 ]] && pass "t_reexec_version_default_ahead: 발행이 rc=0 이다" || fail "t_reexec_version_default_ahead: rc=$ap_rc — $ap_out"
[[ "$ap_out" != *"WARNING — 이번 발행은"* ]] \
  && pass "t_reexec_version_default_ahead: 기본 쪽 커밋만으로는 경고하지 않는다" || fail "t_reexec_version_default_ahead: 있으면 안 됨: [WARNING — 이번 발행은] — 출력: $ap_out"

# ---------------------------------------------------------------------------
# 직접 실행의 중복 발행 확인 (FR archive-direct-dup-recheck)
# ---------------------------------------------------------------------------
echo "== archive.sh — 큐를 거치지 않은 발행도 같은 FR 의 다른 발행을 확인 (DD1~DD5) =="
DD="$(mktemp -d)" || { echo "mktemp 실패" >&2; exit 1; }
DD="$(cd "$DD" && pwd -P)"
_ast_cleanup+=("$DD")
DDR="$DD/w"; DDO="$DD/o.git"; dd_it="rd-workflow-workspace/backlog/items"
ap_repo "$DDR" prev
# dda 의 FR 파일 이름에는 `|` 가 있다 — 중복 확인이 그 단일 경로를 찢지 않고 원격 상세를 읽는지 호출부까지 본다(source_fr_split 계약).
ap_item "$DDR" '2026-11-01-dd|a' '-'; ap_item "$DDR" 2026-11-01-ddb '-'
git -C "$DDR" add -A && git -C "$DDR" commit -q -m "FR 상세"
git init -q --bare -b main "$DDO"
git -C "$DDR" remote add origin "$DDO"
git -C "$DDR" push -q origin main
dd_fra="$dd_it/2026-11-01-dd|a.md"; dd_frb="$dd_it/2026-11-01-ddb.md"
( cd "$DDR" && bash rd-workflow/scripts/lifecycle/promote.sh --short-title dda --size large --source-fr - ) >/dev/null 2>&1
( cd "$DDR/.worktrees/dda" && bash rd-workflow/scripts/rd task set-source-fr "$dd_fra" ) >/dev/null 2>&1
( cd "$DDR" && bash rd-workflow/scripts/lifecycle/promote.sh --short-title ddb --size large --source-fr "$dd_frb" ) >/dev/null 2>&1
for _dd in a b; do
  printf 'work\n' > "$DDR/.worktrees/dd$_dd/src-dd$_dd.txt"
  git -C "$DDR/.worktrees/dd$_dd" add -A && git -C "$DDR/.worktrees/dd$_dd" commit -q -m "구현: dd$_dd"
done
[[ "$(sed -n 's/^source-fr=//p' "$DDR/.worktrees/dda/rd-workflow-workspace/.lifecycle/task-state")" == "$dd_fra" ]] \
  || fail "DD 준비: dda 의 source-fr 이 \`|\` 단일 경로가 아니다"
# ddc: FR 없는 작업. promote 가 원격 fr/ddc 에 착수 표시를 올린다(DD4 가 이것을 다른 이력으로 바꾼다).
( cd "$DDR" && bash rd-workflow/scripts/lifecycle/promote.sh --short-title ddc --size large --source-fr - ) >/dev/null 2>&1
printf 'work\n' > "$DDR/.worktrees/ddc/src-ddc.txt"
git -C "$DDR/.worktrees/ddc" add -A && git -C "$DDR/.worktrees/ddc" commit -q -m "구현: ddc"
# 다른 clone 이 두 FR 을 먼저 발행했다(원격 main 에서 done). 이 clone 의 main 도 그 끝까지 받는다 — 발행 push 가 앞서 거부되지 않게.
git clone -q "$DDO" "$DD/other" 2>/dev/null
git -C "$DD/other" config user.email o@o && git -C "$DD/other" config user.name o
for _dd in "$dd_fra" "$dd_frb"; do sed_inplace 's/^- status: idea$/- status: done/' "$DD/other/$_dd"; done
git -C "$DD/other" commit -q -am "다른 구현 발행" && git -C "$DD/other" push -q origin main
git -C "$DDR" pull -q --ff-only origin main
dd_audit="$DDR/rd-workflow-workspace/.lifecycle/review-skip-audit.log"

dd_head="$(git -C "$DDR" rev-parse HEAD)"
ap_archive "$DDR/.worktrees/dda"
[[ "$ap_rc" -ne 0 && "$ap_out" == *"같은 작업의 다른 구현이 있습니다"* && "$ap_out" == *"FR 2026-11-01-dd|a 이 done"* && "$ap_out" == *"--allow-duplicate-publish"* ]] \
  && pass "DD1: 원격 main 에서 같은 FR 이 done 이면 직접 실행도 멈춘다" || fail "DD1: rc=$ap_rc — $ap_out"
[[ "$(git -C "$DDR" rev-parse HEAD)" == "$dd_head" ]] && pass "DD1: 기본 체크아웃 HEAD 가 바뀌지 않았다" || fail "DD1: HEAD 가 바뀌었다"

ap_archive "$DDR/.worktrees/dda" --allow-duplicate-publish "DD2 두 구현 유지"
[[ "$ap_rc" -eq 0 ]] && pass "DD2: --allow-duplicate-publish 로 발행이 끝난다" || fail "DD2: rc=$ap_rc — $ap_out"
grep -qF "| dda | [dup-publish] DD2 두 구현 유지 |" "$dd_audit" 2>/dev/null \
  && pass "DD2: audit log 에 [dup-publish] 사유가 남는다" || fail "DD2: audit 줄 없음 — $(cat "$dd_audit" 2>&1)"

# 큐 경유: 큐는 archive 로 exec 하기 전에 요청 파일에 state=running 과 archive-pgid 를 쓴다. archive 는 이 셸의 프로세스 그룹에서 돈다.
if dd_pg="$(ps -o pgid= -p $$ 2>/dev/null | tr -d ' ')" && [[ -n "$dd_pg" ]]; then
  dd_q="$(cd "$DDR" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_shared_dir')/publish-queue"
  mkdir -p "$dd_q"
  # 요청 때 원격 중복 확인을 하지 못한 요청(dup-unverified)은 큐 경유여도 다시 확인한다(FR publish-request-remote-dup-check-timeout D4).
  #   ddb 의 FR 은 원격 main 에서 done 이므로 멈춘다. 이어지는 DD3 는 값 없는 요청 파일로 같은 작업을 발행한다.
  printf 'state=running\narchive-pgid=%s\ndup-unverified=%s\n' "$dd_pg" '원격 조회가 30초 안에 끝나지 않았습니다(ls-remote)' > "$dd_q/ddb.req"
  ap_archive "$DDR/.worktrees/ddb"
  [[ "$ap_rc" -ne 0 && "$ap_out" == *"발행 요청 때 원격 중복 확인을 하지 못했습니다"*"지금 다시 확인합니다"* && "$ap_out" == *"같은 작업의 다른 구현이 있습니다"* ]] \
    && pass "DD3b: 확인하지 못한 요청은 큐 경유여도 다시 확인해 멈춘다" || fail "DD3b: rc=$ap_rc — $ap_out"
  printf 'state=running\narchive-pgid=%s\n' "$dd_pg" > "$dd_q/ddb.req"
  ap_archive "$DDR/.worktrees/ddb"
  [[ "$ap_rc" -eq 0 && "$ap_out" != *"같은 작업의 다른 구현"* ]] \
    && pass "DD3: 큐 경유 실행은 중복 확인을 다시 돌리지 않는다" || fail "DD3: rc=$ap_rc — $ap_out"
else
  echo "  SKIP: DD3 — ps 로 프로세스 그룹을 읽을 수 없는 환경"
fi

# 같은 이름(fr/ddc)으로 다른 clone 이 먼저 착수했다 — 원격 착수 표시를 지우고 다른 이력을 올린다. FR 은 어디에서도 done 이 아니다.
git --git-dir="$DDO" update-ref -d refs/heads/fr/ddc
git -C "$DD/other" fetch -q origin
git -C "$DD/other" checkout -q -b fr/ddc origin/main
printf 'other\n' > "$DD/other/other-ddc.txt"
git -C "$DD/other" add -A && git -C "$DD/other" commit -q -m "다른 clone 의 ddc" && git -C "$DD/other" push -q origin fr/ddc
dd_head="$(git -C "$DDR" rev-parse HEAD)"
ap_archive "$DDR/.worktrees/ddc"
[[ "$ap_rc" -ne 0 && "$ap_out" == *"같은 작업의 다른 구현이 있습니다"* && "$ap_out" == *"같은 이름의 원격 브랜치가 다른 이력입니다"* ]] \
  && pass "DD4: 같은 이름의 원격 착수가 다른 이력이면 직접 실행이 멈춘다" || fail "DD4: rc=$ap_rc — $ap_out"
[[ "$(git -C "$DDR" rev-parse HEAD)" == "$dd_head" ]] && pass "DD4: 기본 체크아웃 HEAD 가 바뀌지 않았다" || fail "DD4: HEAD 가 바뀌었다"

# 파일 이름에 `|` 가 든 단일 Source FR 은 커밋 트리에 그 경로가 있으면 찢지 않는다(source_fr_split 과 같은 계약).
dd_p="$DD/pipe"; git init -q -b main "$dd_p"
mkdir -p "$dd_p/$dd_it"; : > "$dd_p/$dd_it/2026-11-01-p|q.md"
git -C "$dd_p" add -A && git -C "$dd_p" -c user.email=t@t -c user.name=t commit -q -m pipe
dd_s="$( source "$DDR/rd-workflow/scripts/lifecycle/_dup_guard.sh"; dup_stems_from_source_fr "$dd_it/2026-11-01-p|q.md" "$dd_p" HEAD )"
[[ "$dd_s" == "2026-11-01-p|q" ]] && pass "DD5: 트리에 있는 \`|\` 단일 경로는 stem 하나" || fail "DD5: stem=[$dd_s]"
dd_s="$( source "$DDR/rd-workflow/scripts/lifecycle/_dup_guard.sh"; dup_stems_from_source_fr "$dd_it/2026-11-01-a.md|$dd_it/2026-11-01-b.md" "$dd_p" HEAD | paste -sd, - )"
[[ "$dd_s" == "2026-11-01-a,2026-11-01-b" ]] && pass "DD5: 트리에 없는 값은 \`|\` 로 나눈다" || fail "DD5: stems=[$dd_s]"

echo "== archive.sh — push.followTags=true 여도 발행 push 는 지정한 ref 만 올린다 (FT1) =="
# 원격에 없는 옛 annotated 태그가 이미 원격에 있는 커밋을 가리킨다. followTags 는 기본 브랜치 push·태그 push·원격 fr 브랜치
# 삭제 push 어느 것에서든 이 태그를 함께 올린다(실측). 세 push 가운데 하나라도 --no-follow-tags 가 빠지면 이 단언이 깨진다.
FT="$(mktemp -d)" || { echo "mktemp 실패" >&2; exit 1; }
FT="$(cd "$FT" && pwd -P)"
_ast_cleanup+=("$FT")
FTR="$FT/w"; FTO="$FT/o.git"
ap_repo "$FTR" prev
git init -q --bare -b main "$FTO"
git -C "$FTR" remote add origin "$FTO"
git -C "$FTR" push -q origin main
git -C "$FTR" tag -a ft-old -m "원격에 없는 옛 태그" HEAD
git -C "$FTR" config push.followTags true
ap_promote "$FTR" ftg
[[ -n "$(git --git-dir="$FTO" for-each-ref refs/heads/fr/ftg)" ]] || fail "FT1 준비: promote 가 원격 fr/ftg 착수 표시를 올리지 않았다"
# 원격이 push 한 번마다 받은 ref 를 한 줄로 남긴다(hook 의 cwd 는 bare 저장소 디렉터리). 개발자 전역 core.hooksPath 가 가리지 않게 고정한다.
mkdir -p "$FTO/hooks"
cat > "$FTO/hooks/post-receive" <<'HOOK'
#!/bin/sh
refs=""
while read old new ref; do refs="${refs:+$refs }$ref"; done
echo "$refs" >> recv.log
HOOK
chmod +x "$FTO/hooks/post-receive"
git --git-dir="$FTO" config --local core.hooksPath "$FTO/hooks"
ap_archive "$FTR/.worktrees/ftg"
[[ "$ap_rc" -eq 0 ]] && pass "FT1: followTags 저장소의 원격 발행이 rc=0 이다" || fail "FT1: rc=$ap_rc — $ap_out"
ft_tags="$(git --git-dir="$FTO" for-each-ref --format='%(refname)' refs/tags)"
[[ "$ft_tags" == refs/tags/fr/*/ftg && "$ft_tags" != *$'\n'* ]] \
  && pass "FT1: 원격 태그는 이번 발행 태그 하나뿐이다(옛 로컬 태그가 따라가지 않았다)" || fail "FT1: 원격 태그 — [$ft_tags]"
[[ -z "$(git --git-dir="$FTO" for-each-ref refs/heads/fr/ftg)" ]] \
  && pass "FT1: 원격 fr/ftg 삭제 push 가 돌았다" || fail "FT1: 원격 fr/ftg 가 남았다 — $ap_out"
ft_pub="$(git -C "$FTR" for-each-ref --format='%(refname)' 'refs/tags/fr/*/ftg')"
ft_want="$(printf '%s\n%s\n%s' refs/heads/main "$ft_pub" refs/heads/fr/ftg)"
ft_recv="$(cat "$FTO/recv.log" 2>/dev/null || echo 없음)"
[[ "$ft_recv" == "$ft_want" ]] \
  && pass "FT1: 원격이 받은 push 는 기본 브랜치 → 발행 태그 → fr 삭제 순서의 세 번이고 각각 ref 하나" \
  || fail "FT1: 수신 기록 $FTO/recv.log — [$ft_recv] (기대 [$ft_want])"

fi
# ── 구간 4: 턴 파일 보존·무시 파일·자동 발행·발행 엔진 (사례마다 새 저장소) ──
if _in_part 4; then
# ---------------------------------------------------------------------------
# 리뷰 턴 파일 보존 (change spec 2026-12-02-0415 review-turns-out-of-git D2·D3·D3a)
# 턴 파일(`<세션>/turns/`)은 .gitignore 로 추적하지 않습니다. worktree 를 지울 때 기본 체크아웃으로 복사하지
# 않으면 `git worktree remove` 가 무시 파일째 지워 기록을 잃습니다(대조 실행으로 확인). 충돌하면 지우지 않습니다.
# 시간 비용: promote 2회·archive 2회·rd task list 2회로 약 8~10초. 손실은 archive Step 7 과 rd task list 의
# 실제 정리 경로를 지날 때만 드러나므로 함수 단위 호출로 대체하지 않습니다(plan Task 3).
# ---------------------------------------------------------------------------
RT_SES="rd-workflow-workspace/handoffs/review_pipeline/s-rt"
# rt_session <worktree> — 세션의 SESSION.md 는 커밋하고 턴 파일 두 개는 커밋하지 않는다(무시됨).
rt_session() {
  mkdir -p "$1/$RT_SES/turns"
  printf '# session %s\n' "$1" > "$1/$RT_SES/SESSION.md"
  printf 'author-%s\n' "$RANDOM" > "$1/$RT_SES/turns/001_author.md"
  printf 'reviewer-%s\n' "$RANDOM" > "$1/$RT_SES/turns/002_reviewer.md"
  git -C "$1" add -A && git -C "$1" commit -q -m "리뷰 세션"
}
# rt_occ_skip <출력> <라벨> — 점유 판정을 할 수 없는 환경(샌드박스)의 보류면 env-skip 으로 세고 0.
rt_occ_skip() {
  if grep -q '세션이 있는지 확인하지 못해\|점유 판정불가' <<<"$1" && ! occ_env_judgeable; then
    printf 'env-skip: test_archive_worktree %s — 점유 판정을 할 수 없는 환경\n' "$2" >&2
    return 0
  fi
  return 1
}

echo "== RT1: archive 가 worktree 를 지우기 전에 무시된 턴 파일을 기본 체크아웃으로 복사한다 =="
RTD="$(mktemp -d)" || { echo "mktemp 실패" >&2; exit 1; }
RTD="$(cd "$RTD" && pwd -P)"
_ast_cleanup+=("$RTD")
RTR="$RTD/w"
ap_repo "$RTR" prev
ap_promote "$RTR" rt1
rt_session "$RTR/.worktrees/rt1"
cp -R "$RTR/.worktrees/rt1/$RT_SES/turns" "$RTD/rt1-turns"
ap_archive "$RTR" --task rt1 --no-remote
if rt_occ_skip "$ap_out" RT1; then :; else
  [[ "$ap_rc" -eq 0 && ! -d "$RTR/.worktrees/rt1" ]] && pass "RT1: rc=0, worktree 를 지웠다" || fail "RT1: rc=$ap_rc — $ap_out"
  cmp -s "$RTD/rt1-turns/001_author.md" "$RTR/$RT_SES/turns/001_author.md" \
    && cmp -s "$RTD/rt1-turns/002_reviewer.md" "$RTR/$RT_SES/turns/002_reviewer.md" \
    && pass "RT1: 기본 체크아웃의 턴 파일 두 개가 원본과 같은 내용이다" || fail "RT1: 턴 파일 없음·불일치 — $(ls "$RTR/$RT_SES/turns" 2>&1)"
  [[ "$ap_out" == *"리뷰 턴 파일 2개를 기본 체크아웃"* ]] && pass "RT1: 복사 안내 한 줄이 나온다" || fail "RT1: 복사 안내 없음 — $ap_out"
  [[ -z "$(git -C "$RTR" ls-files -- "$RT_SES/turns")" && -n "$(git -C "$RTR" ls-files -- "$RT_SES/SESSION.md")" && -z "$(git -C "$RTR" status --porcelain)" ]] \
    && pass "RT1: 턴 파일은 추적하지 않고 SESSION.md 는 추적하며 status 가 깨끗하다" || fail "RT1: 추적 상태 — $(git -C "$RTR" status --porcelain)"
fi

echo "== RT2: 기본 체크아웃에 다른 내용이 있으면 덮어쓰지 않고 worktree 를 남긴다 =="
ap_promote "$RTR" rt2
rt_session "$RTR/.worktrees/rt2"
RT2W="$RTR/.worktrees/rt2"
RT2REL="$RT_SES/turns/002_reviewer.md"
# rt1 이 같은 세션 경로에 남긴 파일을 치우고, 충돌할 파일 하나만 둔다(무시 파일이라 archive 의 clean 검사를 막지 않는다).
rm -f "$RTR/$RT_SES/turns/001_author.md" "$RTR/$RT_SES/turns/002_reviewer.md"
printf 'mine\n' > "$RTR/$RT2REL"
cp -R "$RT2W/$RT_SES/turns" "$RTD/rt2-turns"
ap_archive "$RTR" --task rt2 --no-remote
if rt_occ_skip "$ap_out" RT2; then :; else
  [[ "$ap_rc" -eq 0 && -d "$RT2W" ]] && git -C "$RTR" rev-parse --verify --quiet refs/heads/fr/rt2 >/dev/null \
    && pass "RT2: 발행 rc=0, worktree 와 로컬 fr/rt2 가 남았다" || fail "RT2: rc=$ap_rc worktree=$([[ -d "$RT2W" ]] && echo 있음 || echo 없음) — $ap_out"
  [[ "$ap_out" == *"리뷰 턴 파일을 기본 체크아웃으로 옮기지 못해"*"$RT2REL"* && "$ap_out" == *"cmp $RT2W/$RT2REL $RTR/$RT2REL"* ]] \
    && pass "RT2: 정리 잔여에 사유·경로와 cmp 확인 명령이 나온다" || fail "RT2: 정리 잔여 안내 — $ap_out"
  [[ "$(cat "$RTR/$RT2REL")" == mine && -f "$RT2W/$RT2REL" ]] \
    && pass "RT2: 기본 체크아웃의 파일을 덮지 않았고 worktree 의 턴 파일도 그대로다" || fail "RT2: 파일 내용 — $(cat "$RTR/$RT2REL")"

  echo "== RT3: 대상 경로가 디렉터리면 복사하지 않고 실패한다 =="
  # 세션 이름 a-rt3 은 s-rt 보다 앞에 정렬돼, RT2 의 충돌 파일보다 먼저 이 경로를 판정한다.
  RT3REL="rd-workflow-workspace/handoffs/review_pipeline/a-rt3/turns/001_author.md"
  mkdir -p "$(dirname "$RT2W/$RT3REL")"; printf 'third\n' > "$RT2W/$RT3REL"
  mkdir -p "$RTR/$RT3REL"
  rt3_rc=0; rt3_out="$(bash -c 'source "$1" && rd_worktree_carry_review_turns "$2"' _ "$SCRIPT_DIR/../_submodule_common.sh" "$RT2W" 2>/dev/null)" || rt3_rc=$?
  [[ "$rt3_rc" -eq 1 && "$rt3_out" == "review-turns"$'\t'"$RT3REL"$'\t'* && -z "$(ls -A "$RTR/$RT3REL")" && -d "$RT2W" ]] \
    && pass "RT3: rc=1, 그 경로의 사유 줄, 디렉터리 비어 있음, worktree 남음" || fail "RT3: rc=$rt3_rc — [$rt3_out] $(ls -A "$RTR/$RT3REL" 2>&1)"
  rmdir "$RTR/$RT3REL"; rm -f "$RT2W/$RT3REL"

  echo "== RT2b: rd task list 지연 정리 — 충돌 중에는 보류, 충돌을 치우면 복사하고 지운다 =="
  rt_tl="$( cd "$RTR" && bash rd-workflow/scripts/rd task list 2>&1 )" || true
  if rt_occ_skip "$rt_tl" RT2b; then :; else
    [[ "$rt_tl" == *"리뷰 턴 파일을 기본 체크아웃으로 옮기지 못해"*"$RT2REL"* && "$rt_tl" == *"cmp $RT2W/$RT2REL $RTR/$RT2REL"* && -d "$RT2W" ]] \
      && pass "RT2b: 충돌 중 rd task list 는 사유·경로·cmp 명령과 함께 보류한다" || fail "RT2b: 보류 안내 — $rt_tl"
    mv "$RTR/$RT2REL" "$RTR/$RT2REL.mine"
    rt_tl="$( cd "$RTR" && bash rd-workflow/scripts/rd task list 2>&1 )" || true
    cp_ok=0
    cmp -s "$RTD/rt2-turns/001_author.md" "$RTR/$RT_SES/turns/001_author.md" && cmp -s "$RTD/rt2-turns/002_reviewer.md" "$RTR/$RT2REL" \
      && [[ "$(cat "$RTR/$RT2REL.mine")" == mine ]] && cp_ok=1
    [[ ! -d "$RT2W" && "$cp_ok" -eq 1 && "$rt_tl" == *"리뷰 턴 파일 1개를 기본 체크아웃"* ]] \
      && pass "RT2b: 충돌을 치우면 남은 턴 파일을 복사하고 worktree 를 지운다(옆 이름의 파일은 그대로)" || fail "RT2b: 재정리 — $rt_tl $(ls "$RTR/$RT_SES/turns")"
  fi
fi

echo "== RT4: 턴 파일 보존 잠금이 걸린 작업 — worktree 안에서 발행하고 기본 체크아웃 rd task list 가 복사·잠금 해제·삭제한다 =="
# 이 기능을 들여오는 작업은 migrate(M020)가 작업 worktree 를 rd-turns-carry 이유로 잠급니다. 옛 정리 함수는 잠긴 worktree 를
#   지우지 못하고, 새 정리는 턴 파일을 복사한 뒤 그 잠금만 풀어야 합니다. 없으면 새는 실수: rd task list 가 이 잠금을 일반 잠금처럼
#   보류해 영영 정리하지 못하거나, 복사 전에 잠금을 풀거나, 다른 이유의 잠금까지 푸는 것.
ap_promote "$RTR" rt4
RT4W="$RTR/.worktrees/rt4"
RT4SES="rd-workflow-workspace/handoffs/review_pipeline/s-rt4"
mkdir -p "$RT4W/$RT4SES/turns"; printf '# s %s\n' rt4 > "$RT4W/$RT4SES/SESSION.md"
printf 'rt4-%s\n' "$RANDOM" > "$RT4W/$RT4SES/turns/001_author.md"
git -C "$RT4W" add -A && git -C "$RT4W" commit -q -m "리뷰 세션"
cp "$RT4W/$RT4SES/turns/001_author.md" "$RTD/rt4-turn"
git -C "$RTR" worktree lock --reason "rd-turns-carry: 시험" "$RT4W"
ap_archive "$RT4W"
if rt_occ_skip "$ap_out" RT4; then :; else
  [[ "$ap_rc" -eq 0 && -d "$RT4W" ]] && pass "RT4: 작업 worktree 안의 발행은 rc=0 이고 worktree 를 남긴다" || fail "RT4: 발행 rc=$ap_rc — $ap_out"
  # 턴 파일 보존 잠금은 rd task list 가 스스로 푸므로 사람이 건 잠금(O2)과 달리 지연 정리로 센다.
  aw_deferred_only "$ap_out" "RT4" "$RTR"
  rt_tl="$( cd "$RTR" && bash rd-workflow/scripts/rd task list 2>&1 )" || true
  if rt_occ_skip "$rt_tl" RT4-list; then :; else
    [[ ! -d "$RT4W" ]] && cmp -s "$RTD/rt4-turn" "$RTR/$RT4SES/turns/001_author.md" \
      && ! git -C "$RTR" worktree list --porcelain | grep -q 'locked rd-turns-carry' \
      && pass "RT4: rd task list 가 턴 파일을 복사하고 잠금을 풀어 worktree 를 지웠다" || fail "RT4: 지연 정리 — $rt_tl"
  fi
fi

# ---------------------------------------------------------------------------
# 사용자 무시 파일 보존 (change spec 2026-12-03-1953 worktree-cleanup-ignored-files D1~D4)
# `git worktree remove` 는 무시 파일만 남은 worktree 를 확인 없이 지웁니다. 지우기 전 단계(rd_worktree_prepare_remove)가
# 사용자 무시 파일을 찾으면 지우지 않습니다. archive·rd task list 가 rc 1 을 사유 줄로 바꾸는 연결은 원인과 무관한 같은 코드라
# RT2·RT2b 가 보므로, 여기서는 함수를 직접 부르고 사람용 제거 명령만 실제로 실행합니다. 시간: git init 1회·worktree add 2회로 약 1초.
# ---------------------------------------------------------------------------
IG_LIB="$SCRIPT_DIR/../_submodule_common.sh"
IGD="$(mktemp -d)" || { echo "mktemp 실패" >&2; exit 1; }
IGD="$(cd "$IGD" && pwd -P)"
_ast_cleanup+=("$IGD")
IGM="$IGD/main"
git init -q "$IGM"
# `!! notes` 는 IG1 에서 이름을 바꿔, porcelain 의 원래 경로 필드를 무시 레코드로 읽지 않는지 봅니다.
printf 'n\n' > "$IGM/!! notes"; git -C "$IGM" add -- '!! notes'
git -C "$IGM" -c user.email=t@t -c user.name=t commit -q -m init
# 미추적 파일을 숨기는 사용자 설정에서도 무시 파일을 읽어야 합니다(`--ignored` 는 이 설정과 함께 쓰면 git 이 거부합니다).
git -C "$IGM" config status.showUntrackedFiles no
mkdir -p "$IGM/.git/info"
printf '%s\n' '*.local' '/rd-workflow-workspace/private.env' 'node_modules/' '.DS_Store' '.claude/scheduled_tasks.lock' \
  'rd-workflow-workspace/.lifecycle/handoff.md' 'rd-workflow-workspace/handoffs/review_pipeline/*/turns/' \
  '/:/rd-workflow-workspace/.lifecycle/handoff.md' >> "$IGM/.git/info/exclude"
# 사람용 제거 명령은 <기본 체크아웃>/rd-workflow/scripts/_submodule_common.sh 를 source 합니다 — 실제 스크립트 폴더로 잇습니다.
mkdir -p "$IGM/rd-workflow" && ln -s "$(cd "$SCRIPT_DIR/.." && pwd -P)" "$IGM/rd-workflow/scripts"

echo "== IG1: 사용자 무시 파일이 있으면 지우지 않고, 턴 파일 복사·잠금 해제도 하지 않으며, 확인 명령이 전부를 보인다 =="
# 없으면 새는 실수: 검사 누락(무시 파일째 삭제), 같은 경로·다른 내용을 사본으로 봄, 미추적 폴더 안 파일을 접어 놓침, 기본 체크아웃
#   폴더나 파일이 worktree 를 가리키는 링크인데 사본으로 봄, 워크플로 폴더 안 사용자 패턴 파일을 워크플로 파일로 봄, 보류하면서
#   잠금을 풀어 둠, 미리보기·목록 형식, 사람용 명령이 옛 함수를 불러 확인 명령을 주지 않음, worktree 쪽 파일이 링크인데
#   사본으로 봄, 이름 변경 레코드의 원래 경로를 무시 파일로 셈, `:/` 로 시작하는 경로를 원인 패턴 조회가 다른 경로로 읽음.
IGW="$IGD/wt1"
git -C "$IGM" worktree add -q -b fr/ig1 "$IGW"
printf 'wt\n' > "$IGW/.env.local"; printf 'main\n' > "$IGM/.env.local"
mkdir -p "$IGW/config/local" "$IGW/linked" "$IGW/rd-workflow-workspace"
printf 'c\n' > "$IGW/config/local/.env.local"
printf 'l\n' > "$IGW/linked/.env.local"; ln -s "$IGW/linked" "$IGM/linked"
printf 'u\n' > "$IGW/rd-workflow-workspace/.env.local"; printf 'p\n' > "$IGW/rd-workflow-workspace/private.env"
printf 'f\n' > "$IGW/fl.local"; ln -s "$IGW/fl.local" "$IGM/fl.local"
printf 'e\n' > "$IGW/extra"$'\n'"line.local"
printf 's\n' > "$IGM/wl.local"; ln -s "$IGM/wl.local" "$IGW/wl.local"
git -C "$IGW" mv -- '!! notes' moved
mkdir -p "$IGW/:/rd-workflow-workspace/.lifecycle"; printf 'q\n' > "$IGW/:/rd-workflow-workspace/.lifecycle/handoff.md"
IG_TURN="rd-workflow-workspace/handoffs/review_pipeline/s-ig/turns/001_author.md"
mkdir -p "$IGW/${IG_TURN%/*}"; printf 't\n' > "$IGW/$IG_TURN"
git -C "$IGM" worktree lock --reason "rd-turns-carry: 시험" "$IGW"
IG_PREVIEW='.env.local, :/rd-workflow-workspace/.lifecycle/handoff.md, config/local/.env.local, extra line.local, fl.local 외 4개'
IG_LIST="$(printf '%s\n' .env.local :/rd-workflow-workspace/.lifecycle/handoff.md config/local/.env.local 'extra line.local' fl.local linked/.env.local \
  rd-workflow-workspace/.env.local rd-workflow-workspace/private.env wl.local)"
ig_rc=0; ig_out="$( cd "$IGM" && bash -c 'source "$1" && rd_worktree_remove_safe "$2"' _ "$IG_LIB" "$IGW" 2>/dev/null )" || ig_rc=$?
[[ "$ig_rc" -eq 1 && "$ig_out" == "ignored"$'\t'"9"$'\t'"$IG_PREVIEW" && -d "$IGW" ]] \
  && pass "IG1: rc=1, 사용자 무시 파일 9개와 미리보기 다섯 경로, worktree 남음" || fail "IG1: rc=$ig_rc — [$ig_out]"
git -C "$IGM" worktree list --porcelain | grep -q 'rd-turns-carry' && [[ ! -e "$IGM/$IG_TURN" ]] \
  && pass "IG1: 턴 파일 보존 잠금이 남고 턴 파일을 복사하지 않았다" || fail "IG1: 잠금·턴 파일 — $(git -C "$IGM" worktree list --porcelain | grep locked) $(ls "$IGM/${IG_TURN%/*}" 2>&1)"
ig_info="$(bash -c 'source "$1" && rd_worktree_hold_info "$2" "$3" "$4"' _ "$IG_LIB" "${ig_out%%$'\t'*}" "${ig_out#*$'\t'}" "$IGW")"
ig_list="$(eval "${ig_info#*$'\t'}" 2>&1)" || true
[[ "${ig_info%%$'\t'*}" == *"9개"*"($IG_PREVIEW)"* && "$ig_list" == "$IG_LIST" ]] \
  && pass "IG1: 보류 사유에 개수·미리보기가 있고 확인 명령이 아홉 경로를 한 줄씩 보인다" || fail "IG1: 사유·확인 — [$ig_info] [$ig_list]"
ig_hc="$(bash -c 'source "$1" && rd_worktree_remove_cmd "$2" "$3"' _ "$IG_LIB" "$IGM" "$IGW")"
ig_hrc=0; ig_herr="$( cd "$IGM" && bash -c "$ig_hc" 2>&1 >/dev/null )" || ig_hrc=$?
ig_hlist="$(eval "$(printf '%s\n' "$ig_herr" | sed -n 's/^확인: //p')" 2>&1)" || true
[[ "$ig_hrc" -eq 1 && -d "$IGW" && "$ig_herr" == "worktree 를 지우지 않았습니다 — "*"9개"* && "$ig_hlist" == "$IG_LIST" ]] \
  && pass "IG1: 사람용 제거 명령은 rc=1 로 멈추고 사유와 확인 명령을 내며 그 명령이 아홉 경로를 보인다" \
  || fail "IG1: 사람용 명령 rc=$ig_hrc — [$ig_herr] [$ig_hlist]"
git -C "$IGM" worktree unlock "$IGW" 2>/dev/null || true

echo "== IG2: 통째 무시 폴더·워크플로 패턴 파일·OS 부산물·기본 체크아웃과 같은 내용의 파일만 있으면 지운다 =="
# 없으면 새는 실수: 제외 규칙이 빠져 모든 작업 worktree 정리가 멈춤.
IGW2="$IGD/wt2"
git -C "$IGM" worktree add -q -b fr/ig2 "$IGW2"
mkdir -p "$IGW2/node_modules/a" "$IGW2/rd-workflow-workspace/.lifecycle" "$IGW2/.claude"
printf 'x\n' > "$IGW2/node_modules/a/i.js"; printf 'h\n' > "$IGW2/rd-workflow-workspace/.lifecycle/handoff.md"
printf 'd\n' > "$IGW2/.DS_Store"; printf 'k\n' > "$IGW2/.claude/scheduled_tasks.lock"; printf 'main\n' > "$IGW2/.env.local"
ig2_rc=0; ig2_out="$( cd "$IGM" && bash -c 'source "$1" && rd_worktree_remove_safe "$2"' _ "$IG_LIB" "$IGW2" 2>&1 )" || ig2_rc=$?
[[ "$ig2_rc" -eq 0 && ! -d "$IGW2" ]] && pass "IG2: rc=0, worktree 를 지웠다" || fail "IG2: rc=$ig2_rc — [$ig2_out]"

echo "== archive.sh --auto-publish — 묻지 않고 발행의 자격 재검사와 push 결과 줄 (publish-auto-defect-record spec D2b) =="
# 없으면 새는 실수: 자격 검사가 발행 락 밖에 남아 그사이 바뀐 마커·설정·대상 브랜치·사라진 원격을 놓쳐 사람 모르게
# 발행하거나, lease 가 빠져 지워진 원격 브랜치를 다시 만들거나, 보고 근거 줄이 틀리거나 태그 실패 때 빠집니다.
# 봉인 검증(archive_review_precheck)은 fixture 의 _guard_common.sh 끝에 대역을 붙여 「검증을 통과한 마커」 값만 넘깁니다.
# 실제 봉인 검증은 다른 테스트가 맡고, 여기서는 그 값을 소비하는 재검사만 봅니다.
AU="$(mktemp -d)" || { echo "mktemp 실패" >&2; exit 1; }
AU="$(cd "$AU" && pwd -P)"
_ast_cleanup+=("$AU")
AU_SID="20261203_000000_final-diff-review"
AU_REALGIT="$(command -v git)"
au_cfg() { mkdir -p "$1/rd-workflow/config"; printf '%s\n' "$2" > "$1/rd-workflow/config/workflow.json"; }
au_seal() {  # <저장소> <closure-reason> [review-base] — 마커·task-state(아카이브 보류) 를 커밋
  local r="$1"
  mkdir -p "$r/rd-workflow-workspace/.lifecycle/review-seals"
  printf 'schema=1\nsession-id=%s\nreview-type=diff-review\nverified=yes\nclosure-reason=%s\n%s' "$AU_SID" "$2" "${3:+review-base=$3
}" > "$r/rd-workflow-workspace/.lifecycle/review-seals/$AU_SID.seal"
  local f="$r/rd-workflow-workspace/.lifecycle/task-state"
  awk -v s="$AU_SID" 'index($0,"review-session=")==1{print "review-session=" s; next} index($0,"status=")==1{print "status=아카이브 보류"; next} {print}' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  git -C "$r" add -A && { git -C "$r" commit -q -m "seal ${2}" || true; }
}
au_repo() {  # <이름> <slug> — origin(bare)·auto 설정·봉인 대역을 둔 저장소와 seal 된 fr 작업. 전역 AUR·AUW·AUB
  AUR="$AU/$1"; AUB="$AU/$1.git"
  ap_repo "$AUR" prev
  au_cfg "$AUR" '{"publish_approval":"auto"}'
  cat >> "$AUR/rd-workflow/scripts/hooks/_guard_common.sh" <<'STUB'
# --- 테스트 대역: 봉인 검증 통과 값만 넘깁니다 (test_archive_worktree.sh --auto-publish 블록) ---
archive_review_precheck() {
  RD_SEAL_SESSION_ID="20261203_000000_final-diff-review"
  if [[ -n "${5:-}" && "${5:-}" != null ]]; then RD_ARCHIVE_REVIEWED_OID="$(git rev-parse "refs/heads/$5")"; else RD_ARCHIVE_REVIEWED_OID="$(git rev-parse HEAD)"; fi
  [[ -n "${AU_TARGET_OVERRIDE:-}" ]] && RD_ARCHIVE_REVIEWED_OID="$AU_TARGET_OVERRIDE"
  RD_ARCHIVE_REVIEWED_TREE_HASH="$(rd_protected_tree_hash "$RD_ARCHIVE_REVIEWED_OID")"; RD_SEAL_TREE_HASH="$RD_ARCHIVE_REVIEWED_TREE_HASH"; RD_SEAL_VERIFIED=yes
  return 0
}
STUB
  git -C "$AUR" add -A && git -C "$AUR" commit -q -m "auto·대역"
  git init -q --bare -b main "$AUB"
  git -C "$AUR" remote add origin "$AUB" && git -C "$AUR" push -q origin main 2>/dev/null && git -C "$AUR" fetch -q origin 2>/dev/null
  if [[ -n "${2:-}" ]]; then
    ap_promote "$AUR" "$2"; AUW="$AUR/.worktrees/$2"
    au_seal "$AUW" reviewer-no-objection
  fi
}
au_run() {  # <cwd> — archive.sh --auto-publish. 출력 au_out, 종료코드 au_rc
  au_rc=0; au_out="$( cd "$1" && bash rd-workflow/scripts/lifecycle/archive.sh --auto-publish 2>&1 )" || au_rc=$?
}
au_rmain() { "$AU_REALGIT" --git-dir="$AUB" rev-parse -q --verify refs/heads/main 2>/dev/null || echo none; }
au_rtags() { "$AU_REALGIT" --git-dir="$AUB" tag --list | wc -l | tr -d ' '; }
au_unchanged() {  # <사례> <원격 main 이전 값> <로컬 main 이전 값>
  [[ "$au_rc" -eq 1 && "$au_out" == *"자동 발행 자격이 없습니다"* && "$(au_rmain)" == "$2" && "$(git -C "$AUR" rev-parse main)" == "$3" && "$(au_rtags)" == 0 ]] \
    && pass "AU $1: 자격 없음 → rc 1, 로컬·원격 main·tag 그대로" || fail "AU $1: rc=$au_rc out=$au_out"
}

# 한 fixture 에서 자격 미달을 하나씩 만들고 되돌립니다(자격 미달은 병합 전에 멈추므로 상태가 남지 않음).
au_repo f1 au1; R0="$(au_rmain)"; L0="$(git -C "$AUR" rev-parse main)"
printf 'left\n' > "$AUR/leftover.txt"; git -C "$AUR" add -A; git -C "$AUR" commit -q -m "남은 병합 모양 커밋"
L1="$(git -C "$AUR" rev-parse main)"
au_run "$AUW"; au_unchanged "(a) 기본 브랜치에 리뷰가 보지 않은 미push 커밋" "$R0" "$L1"
git -C "$AUR" reset -q --hard "$L0"
git clone -q "$AUB" "$AU/f1c" 2>/dev/null; git -C "$AU/f1c" config user.email t@t; git -C "$AU/f1c" config user.name t
au_cfg "$AU/f1c" '{"publish_approval":"user"}'; git -C "$AU/f1c" commit -qam user; git -C "$AU/f1c" push -q origin main 2>/dev/null
R1="$(au_rmain)"
au_run "$AUW"; au_unchanged "(b) origin/main 설정이 user" "$R1" "$L0"
git -C "$AU/f1c" reset -q --hard "$R0"; git -C "$AU/f1c" push -q -f origin main 2>/dev/null
W0="$(git -C "$AUW" rev-parse HEAD)"
au_seal "$AUW" user-override
au_run "$AUW"; au_unchanged "(c) 12 뒤 user-override 로 다시 봉인" "$R0" "$L0"
git -C "$AUW" reset -q --hard "$W0"
au_cfg "$AUW" '{"publish_approval":"auto","default_branch":"main2"}'; git -C "$AUW" commit -qam "default_branch 바꿈"
au_run "$AUW"; au_unchanged "(d) fr 이 default_branch 를 바꿈" "$R0" "$L0"
git -C "$AUW" reset -q --hard "$W0"
au_cfg "$AUW" '{"publish_approval":"user"}'; git -C "$AUW" commit -qam "작업 쪽 user"; au_seal "$AUW" reviewer-no-objection
au_run "$AUW"; au_unchanged "(e) 12 뒤 작업 쪽만 user 로 바꿔 다시 봉인" "$R0" "$L0"
git -C "$AUW" reset -q --hard "$W0"
git -C "$AUW" rm -q rd-workflow/config/workflow.json; git -C "$AUW" commit -qm "설정 삭제"
au_run "$AUW"; au_unchanged "(f2) 발행 대상 fr 커밋에서 workflow.json 삭제" "$R0" "$L0"
git -C "$AUW" reset -q --hard "$W0"
"$AU_REALGIT" --git-dir="$AUB" update-ref -d refs/heads/main
au_run "$AUW"
[[ "$au_rc" -eq 1 && "$au_out" == *"원격에 main 가 없습니다"* && "$(au_rmain)" == none ]] \
  && pass "AU (f) 원격 main 삭제(추적 ref 는 옛 auto) → rc 1, 원격 main 다시 생기지 않음" || fail "AU (f): rc=$au_rc rmain=$(au_rmain) out=$au_out"

# (h) 정상 — push 결과 줄의 범위·수가 실제 원격 이동과 같음.
au_repo f2 au2; R0="$(au_rmain)"
au_run "$AUW"; R1="$(au_rmain)"
au_n="$("$AU_REALGIT" --git-dir="$AUB" rev-list --count "$R0..$R1" 2>/dev/null)"
[[ "$au_rc" -eq 0 && "$au_out" == *"archive: push 완료 — origin/main ${R0:0:7}..${R1:0:7} (커밋 ${au_n}개)"* && "$(au_rtags)" == 1 ]] \
  && pass "AU (h) 정상 → 발행 완료, push 결과 줄 ${R0:0:7}..${R1:0:7} (커밋 ${au_n}개), tag 1개" || fail "AU (h): rc=$au_rc out=$au_out"

# (k) 발행 방식을 앞서 읽은 커밋(push)과 봉인 검사가 넘긴 커밋(archive_publish=pr)이 다름 — 병합·PR 전에 멈춥니다.
#   없으면 새는 실수: 봉인한 커밋은 PR 방식인데 앞서 읽은 push 분기로 기본 브랜치를 병합·push 합니다. 봉인 대역에
#   대상 커밋을 직접 넘겨(AU_TARGET_OVERRIDE) 실행 타이밍에 기대지 않습니다.
au_repo fk auk; R0="$(au_rmain)"; L0="$(git -C "$AUR" rev-parse main)"
au_a="$(git -C "$AUW" rev-parse HEAD)"
au_cfg "$AUW" '{"publish_approval":"auto","archive_publish":"pr"}'; git -C "$AUW" commit -qam "pr 방식"; au_b="$(git -C "$AUW" rev-parse HEAD)"
git -C "$AUW" reset -q --hard "$au_a"
au_rc=0; au_out="$( cd "$AUW" && AU_TARGET_OVERRIDE="$au_b" bash rd-workflow/scripts/lifecycle/archive.sh --auto-publish 2>&1 )" || au_rc=$?
[[ "$au_rc" -eq 1 && "$au_out" == *"발행 방식이 봉인한 커밋(pr)과 앞서 읽은 값(push)이 다릅니다"* \
   && "$(au_rmain)" == "$R0" && "$(git -C "$AUR" rev-parse main)" == "$L0" && "$(au_rtags)" == 0 ]] \
  && pass "AU (k) 봉인한 커밋의 발행 방식이 앞서 읽은 값과 다름 → rc 1, 로컬·원격 main·tag 그대로" || fail "AU (k): rc=$au_rc out=$au_out"

# (g) 원격이 태그만 거부 — 기본 브랜치 push 결과 줄은 태그 실패 전에 나옵니다.
au_repo f3 au3; R0="$(au_rmain)"
printf '#!/bin/sh\nwhile read o n r; do case "$r" in refs/tags/*) echo "tag 거부"; exit 1 ;; esac; done\nexit 0\n' > "$AUB/hooks/pre-receive"; chmod +x "$AUB/hooks/pre-receive"
au_run "$AUW"
[[ "$au_rc" -eq 1 && "$(au_rmain)" != "$R0" && "$(au_rtags)" == 0 && "$au_out" == *"archive: push 완료 — origin/main"* && "$au_out" == *"tag push 실패"* ]] \
  && pass "AU (g) 태그만 거부 → rc 1, 원격 main 옮겨짐, 원격 tag 없음, push 완료 줄과 태그 실패 줄" || fail "AU (g): rc=$au_rc out=$au_out"

# (i)·(j) — PATH 앞의 git 대역이 기본 브랜치 push 를 실제 git 에 넘기기 직전(첫 호출 한 번)에 원격 main 을 바꿉니다.
#   (i) 지움: lease 가 있으면 stale info 로 거부, 빠지면 일반 push 가 브랜치를 다시 만들어 이 사례가 FAIL 합니다.
#   (j) 발행 커밋으로 먼저 옮김: up to date 라 발행 완료, 「올린 커밋 0개」.
au_wrap() {  # <del|set> — git 대역 디렉터리를 만들어 경로를 낸다
  local d="$AU/wrap-$1"; mkdir -p "$d"
  cat > "$d/git" <<WRAP
#!/bin/bash
if [[ "\$1" == push && ! -e "$d/done" ]]; then
  for a in "\$@"; do
    case "\$a" in *:refs/heads/main)
      : > "$d/done"
      if [[ "$1" == del ]]; then "$AU_REALGIT" --git-dir="$AUB" update-ref -d refs/heads/main
      else "$AU_REALGIT" push -q --no-follow-tags origin "\$a" >/dev/null 2>&1; fi ;;
    esac
  done
fi
exec "$AU_REALGIT" "\$@"
WRAP
  chmod +x "$d/git"; printf '%s' "$d"
}
au_repo f4 au4
AUWRAP="$(au_wrap del)"
au_rc=0; au_out="$( cd "$AUW" && PATH="$AUWRAP:$PATH" bash rd-workflow/scripts/lifecycle/archive.sh --auto-publish 2>&1 )" || au_rc=$?
[[ "$au_rc" -eq 1 && "$(au_rmain)" == none && "$(au_rtags)" == 0 && "$au_out" == *"stale info"* ]] \
  && pass "AU (i) 자격 확인 뒤·push 직전 원격 main 삭제 → lease 로 거부 rc 1, 원격 main 미생성, tag 없음" || fail "AU (i): rc=$au_rc rmain=$(au_rmain) out=$au_out"
au_repo f5 au5
AUWRAP="$(au_wrap set)"
au_rc=0; au_out="$( cd "$AUW" && PATH="$AUWRAP:$PATH" bash rd-workflow/scripts/lifecycle/archive.sh --auto-publish 2>&1 )" || au_rc=$?
[[ "$au_rc" -eq 0 && "$(au_rtags)" == 1 && "$au_out" == *"(올린 커밋 0개)"* ]] \
  && pass "AU (j) push 직전 원격이 이미 발행 커밋 → 발행 완료, tag, 「올린 커밋 0개」" || fail "AU (j): rc=$au_rc out=$au_out"

# no-fr — 기본 체크아웃에서 직접 한 작업. review-base 뒤는 이 작업, 그 앞 미push 커밋은 이 작업 밖.
au_nofr() {  # <이름> [foreign|reg]
  au_repo "$1" ""
  [[ "${2:-}" == foreign ]] && { printf 'x\n' > "$AUR/foreign.txt"; git -C "$AUR" add -A; git -C "$AUR" commit -q -m "이 작업 밖 커밋"; }
  if [[ "${2:-}" == reg ]]; then  # push 한 FR 인덱스 위에 아직 push 하지 않은 FR 등록 커밋 하나
    local idx="$AUR/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"
    printf '# FR\n\n## 인덱스\n\n| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |\n|---|---|---|---|---|---|---|\n' > "$idx"
    git -C "$AUR" add -A; git -C "$AUR" commit -q -m "FR 인덱스"; git -C "$AUR" push -q origin main 2>/dev/null
    printf '| 2026-02-02 | nfreg | s | tooling | idea | - | [상세](items/2026-02-02-nfreg.md) |\n' >> "$idx"
    printf '# nfreg\n- status: idea\n' > "$AUR/rd-workflow-workspace/backlog/items/2026-02-02-nfreg.md"
    git -C "$AUR" add -A; git -C "$AUR" commit -q -m "docs: FR 등록 — nfreg"
  fi
  local rb; rb="$(git -C "$AUR" rev-parse HEAD)"
  printf 'work\n' > "$AUR/src-nofr.txt"; git -C "$AUR" add -A; git -C "$AUR" commit -q -m "no-fr 작업"
  awk -v t="$1" 'index($0,"short-title=")==1{print "short-title=" t; next}{print}' "$AUR/rd-workflow-workspace/.lifecycle/task-state" > "$AU/st.tmp" && mv "$AU/st.tmp" "$AUR/rd-workflow-workspace/.lifecycle/task-state"
  au_seal "$AUR" reviewer-no-objection "$rb"
}
au_nofr nf1; R0="$(au_rmain)"
au_run "$AUR"
[[ "$au_rc" -eq 0 && "$(au_rmain)" != "$R0" && "$au_out" == *"archive: push 완료"* ]] \
  && pass "AU no-fr: review-base 뒤 작업 커밋만 미push → 발행 완료, push 결과 줄" || fail "AU no-fr: rc=$au_rc out=$au_out"
au_nofr nf2 foreign; R0="$(au_rmain)"; L0="$(git -C "$AUR" rev-parse main)"
au_run "$AUR"; au_unchanged "no-fr review-base 이전 등록 커밋 아닌 미push" "$R0" "$L0"
# review-base 이전의 미push 커밋이 FR 등록 커밋뿐이면 발행합니다(spec D2a 3 의 예외). 없으면 새는 실수: 예외가 빠져
# 등록 커밋 하나 때문에 자동 발행이 늘 사용자 승인으로 떨어지는 것.
au_nofr nf3 reg; R0="$(au_rmain)"
au_run "$AUR"
[[ "$au_rc" -eq 0 && "$(au_rmain)" != "$R0" && "$("$AU_REALGIT" --git-dir="$AUB" log --format=%s main | grep -c 'FR 등록 — nfreg')" == 1 ]] \
  && pass "AU no-fr: review-base 이전 미push 가 FR 등록 커밋뿐 → 발행 완료(등록 커밋 함께 push)" || fail "AU no-fr 등록 커밋: rc=$au_rc out=$au_out"

echo "== 발행 엔진: 자기 발행 뒤 커밋·원격 병합 뒤 재발행 (FR publish-followup-record-commit-rejected·archive-upstream-merge-blocked) =="

# pg_repo <slug> — origin(로컬 bare)을 둔 새 저장소에 작업 <slug> 를 착수하고 구현 커밋까지 만든다. 전역 PGR·PGW·PGB.
pg_repo() {
  local d
  d="$(mktemp -d)" || { echo "test_archive_worktree.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
  d="$(cd "$d" && pwd -P)"; _ast_cleanup+=("$d")
  PGR="$d/repo"; PGB="$d/origin.git"
  mkdir -p "$PGR/rd-workflow"; cp -R "$SCRIPT_DIR/.." "$PGR/rd-workflow/scripts"
  git -C "$PGR" init -q -b main; git -C "$PGR" config user.email t@t; git -C "$PGR" config user.name t
  git -C "$PGR" config core.hooksPath /dev/null
  mkdir -p "$PGR/rd-workflow-workspace/.lifecycle" "$PGR/rd-workflow-workspace/backlog/items" "$PGR/rd-workflow-workspace/backlog/request-archive"
  cp "$TEMPLATE_GITIGNORE" "$PGR/.gitignore"
  bash -c "source '$SCRIPT_DIR/_lifecycle_common.sh'; emit_current_task_baseline" > "$PGR/CURRENT_TASK.md"
  printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=null\n' \
    > "$PGR/rd-workflow-workspace/.lifecycle/task-state"
  printf '# Change Request\n\n## Source FR\n-\n' > "$PGR/REQUEST.md"
  git -C "$PGR" add -A; git -C "$PGR" commit -q -m seed
  git init -q --bare -b main "$PGB"; git -C "$PGR" remote add origin "$PGB"; git -C "$PGR" push -q -u origin main
  bash "$PGR/rd-workflow/scripts/lifecycle/promote.sh" --short-title "$1" --size small --source-fr - >/dev/null 2>&1
  PGW="$PGR/.worktrees/$1"
  printf 'work\n' > "$PGW/src.txt"; git -C "$PGW" add -A; git -C "$PGW" commit -q -m "구현: $1"
  mkdir -p "$PGW/rd-workflow-workspace/backlog/request-archive"
  cp "$PGW/REQUEST.md" "$PGW/rd-workflow-workspace/backlog/request-archive/2026-12-16-0000-$1.md"
  git -C "$PGW" add -A; git -C "$PGW" commit -q -m "docs: $1 기록"
}
pg_archive() { pg_rc=0; pg_out="$( cd "$PGW" && bash rd-workflow/scripts/lifecycle/archive.sh --force-skip-review-check 테스트 --allow-status-mismatch 테스트 2>&1 )" || pg_rc=$?; }
pg_evidence() {  # <slug> — 지금 fr 끝의 발행 증거
  ( cd "$PGR" && bash -c 'source rd-workflow/scripts/lifecycle/_tasks_index.sh; tasks_publish_evidence "$1" "$(git rev-parse "fr/$1")" main remote' _ "$1" )
}

# (1) 발행 뒤 fr 브랜치에 커밋을 더하면 작업 worktree 에서 이어서 발행한다. 없으면 새는 실수: 자기 발행 태그를 다른 구현으로
#   보고 폐기를 안내하거나(2026-12-16 관측), 정리 대기라며 대상을 정하지 못하거나, 같은 분에 만든 두 번째 태그를 증거가
#   보지 못해 정리되지 않는 것.
pg_repo fu
pg_archive
[[ "$pg_rc" -eq 0 && -n "$(git -C "$PGR" tag --list 'fr/*/fu')" ]] || fail "fu 전제: 첫 발행 실패 rc=$pg_rc out=$pg_out"
printf 'note\n' > "$PGW/rd-workflow-workspace/backlog/note.md"; git -C "$PGW" add -A; git -C "$PGW" commit -q -m "docs: 발행 뒤 기록 보충"
fu_list="$( cd "$PGR" && bash rd-workflow/scripts/rd task list 2>&1 )" || true
[[ "$fu_list" == *"더한 커밋 1개가 기본 브랜치에 없어"* && "$fu_list" == *"rd publish request 로 이어서 발행"* ]] \
  && pass "fu rd task list: 발행 뒤 커밋을 이어서 발행하라고 안내" || fail "fu rd task list 안내 없음: $fu_list"
pg_archive
if [[ "$pg_rc" -eq 0 && "$pg_out" == *"이미 발행한 작업입니다"* && "$pg_out" != *"다른 구현"* \
      && "$(git -C "$PGR" tag --list 'fr/*/fu' | wc -l | tr -d ' ')" == 2 ]] \
   && git --git-dir="$PGB" merge-base --is-ancestor "$(git -C "$PGR" rev-parse fr/fu)" main \
   && [[ "$(pg_evidence fu)" == cleanup-pending ]]; then
  pass "fu 발행 뒤 커밋 → 자기 발행으로 알고 이어서 발행, 두 번째 태그도 fr/*/fu, 발행 증거 정리 대기"
else
  fail "fu 이어서 발행 실패: rc=$pg_rc tags=$(git -C "$PGR" tag --list 'fr/*/fu' | tr '\n' ' ') ev=$(pg_evidence fu) out=$pg_out"
fi

# (2) push 가 원격에 밀려 거부되면 이어 가는 명령을 안내하고, 그대로 원격 기본 브랜치를 합친 뒤 다시 발행하면 끝난다.
#   원격에 없는 커밋을 합친 병합·손으로 고친 병합은 계속 막는다. 없으면 새는 실수: 원격에 이미 있는 변경을 리뷰 안 된 변경으로
#   막아 사람이 스크립트 밖에서 push 하는 것(2026-12-12·12-15 관측), 또는 예외가 넓어 리뷰 안 된 커밋이 발행되는 것.
pg_repo up
pg_o="$PGR.other"; git clone -q "$PGB" "$pg_o"; git -C "$pg_o" config user.email o@o; git -C "$pg_o" config user.name o
printf 'x\n' > "$pg_o/other.txt"; git -C "$pg_o" add -A; git -C "$pg_o" commit -q -m "다른 clone 커밋"; git -C "$pg_o" push -q origin main
pg_archive
[[ "$pg_rc" -ne 0 && "$pg_out" == *"git fetch origin && git merge --no-edit origin/main"* ]] \
  && pass "up push 거부 → 원격 기본 브랜치를 합쳐 이어 가는 명령 안내" || fail "up push 거부 안내: rc=$pg_rc out=$pg_out"
up_main0="$(git -C "$PGR" rev-parse main)"
git -C "$PGR" checkout -q -b side; printf 'y\n' > "$PGR/y.txt"; git -C "$PGR" add y.txt; git -C "$PGR" commit -q -m "원격에 없는 커밋"
git -C "$PGR" checkout -q main; git -C "$PGR" merge -q --no-edit side
pg_archive
[[ "$pg_rc" -ne 0 && "$pg_out" == *"허용 경로 밖 변경: y.txt"* ]] \
  && pass "up 원격에 없는 커밋을 합친 병합 → 계속 막음" || fail "up 원격에 없는 병합: rc=$pg_rc out=$pg_out"
git -C "$PGR" reset -q --keep "$up_main0"
git -C "$PGR" fetch -q origin; git -C "$PGR" merge -q --no-commit origin/main; printf 'h\n' > "$PGR/hand.txt"; git -C "$PGR" add hand.txt
git -C "$PGR" commit -q --no-edit
pg_archive
[[ "$pg_rc" -ne 0 && "$pg_out" == *"hand.txt"* ]] \
  && pass "up 원격 병합에 손으로 더한 파일 → 계속 막음" || fail "up 손으로 고친 원격 병합: rc=$pg_rc out=$pg_out"
git -C "$PGR" reset -q --keep "$up_main0"
git -C "$PGR" merge -q --no-edit origin/main
pg_archive
if [[ "$pg_rc" -eq 0 && "$pg_out" == *"원격 기본 브랜치에 이미 있는 변경만 들여온 병합이라 리뷰 검사에서 뺍니다"* ]] \
   && git --git-dir="$PGB" merge-base --is-ancestor "$(git -C "$PGR" rev-parse fr/up)" main \
   && [[ "$(pg_evidence up)" == cleanup-pending ]]; then
  pass "up 원격 기본 브랜치를 합친 뒤 재발행 → 발행 완료, 발행 증거 정리 대기"
else
  fail "up 원격 병합 뒤 재발행 실패: rc=$pg_rc ev=$(pg_evidence up) out=$pg_out"
fi

fi

echo "== 결과: PASS=$PASS FAIL=$FAIL =="
DONE=1
[[ $FAIL -eq 0 ]]
