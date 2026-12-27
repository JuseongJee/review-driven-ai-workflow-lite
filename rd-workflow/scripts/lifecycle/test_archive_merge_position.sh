#!/usr/bin/env bash
# test_archive_merge_position.sh — seal 뒤 main 병합 위치 변경(change spec D2~D5)의 archive 경로 통합 테스트.
# 케이스(T2·T3+T4·T4s·T3c·T8·T8b·T8c·T9·T10)는 promote → 실제 리뷰 세션 → seal → archive.sh 를 그대로 거친다.
# 발행 게이트 자체를 검증하므로 단위 테스트로 대신할 수 없다.
# 시간: promote → 리뷰 세션 → seal 까지 마친 저장소 틀은 한 번만 만들고, 케이스마다 같은 절대 경로($C)에 복사해 쓴다
# (task-state 의 worktree-path·origin URL·worktree 연결이 절대 경로라 다른 경로로는 옮길 수 없다).
# 케이스마다 드는 것은 복사(APFS clone)와 archive.sh 한 번이다. T9 만 seal 앞 상태의 틀(TPL_PRE)에서 seal 을 따로 한다.
# 남는 시간은 대부분 archive.sh 실행(통과 4번·거부 4번)이라, 케이스를 고르지 않으면 두 묶음을 자식 프로세스로 동시에 돌린다
# (아래 「병렬 실행」. 틀은 묶음마다 따로 만든다). 직렬로 보려면 AMP_SERIAL=1, 케이스를 고르려면 AMP_CASES="t2 t9".
set -euo pipefail
trap 'ec=$?; echo "  FAIL: 스위트가 line ${LINENO} 에서 rc=${ec} 로 중단됐습니다 (조용한 중단)" >&2' ERR
DONE=0
_cleanup=()
_suite_on_exit() {
  local _ec=$? _d
  for _d in ${_cleanup[@]+"${_cleanup[@]}"}; do [[ -z "$_d" ]] || rm -rf "$_d"; done
  [[ "$DONE" == 1 ]] || echo "  FAIL: 스위트가 결과줄 없이 rc=${_ec} 로 중단됐습니다 (조용한 중단 — 마지막 PASS 줄 다음을 보십시오)" >&2
}
trap _suite_on_exit EXIT

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RDW_SRC="$(cd "$SCRIPT_DIR/../.." && pwd)"          # rd-workflow 디렉터리
# 템플릿 .gitignore — 호스트 프로젝트 루트의 .gitignore 가 아니라 빌드가 함께 내보낸 사본을 씁니다(Issue 62, _template_gitignore.sh).
source "$SCRIPT_DIR/../_template_gitignore.sh"
GITIGNORE_SRC="$(rd_template_gitignore "$SCRIPT_DIR/..")" || GITIGNORE_SRC=""
# seal 은 리뷰어 턴 실행 기록을 대조하므로 종결 helper 가 제품 함수로 기록을 남깁니다.
source "$RDW_SRC/scripts/fixtures/review_run_fixture.sh"

# 실제 herdr 호출 차단 — promote.sh 가 session_launch 를 부른다 (test_archive_worktree.sh 와 같은 사유).
export HERDR_ENV=
export HC_TERMINAL_ID=
export ORCA_AGENT_SESSION_ID= ORCA_TERMINAL_HANDLE=
export RD_CHILD_SESSION=1
# 바깥 셸의 값을 물려받으면 fixture 가 아니라 바깥 저장소를 고친다 (2026-10-29 사고).
unset project_root TASK_STATE_PATH

# macOS awk·sort -u 는 en_US.UTF-8 에서 서로 다른 한글을 같다고 한다. 그런 환경이면 이 파일을 그 로캘로 돌려
# 한글 이름을 다루는 제품 awk·sort 에서 LC_ALL=C 가 빠지는 회귀를 잡는다.
if LC_ALL=en_US.UTF-8 awk 'BEGIN{exit !("상세"=="제목")}' 2>/dev/null; then export LC_ALL=en_US.UTF-8; fi

PASS=0; FAIL=0
pass() { PASS=$((PASS+1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL+1)); echo "  FAIL: $1" >&2; }

T0=$SECONDS
TMP="$(mktemp -d)" || { echo "test_archive_merge_position.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
[[ -n "$TMP" && -d "$TMP" ]] || { echo "test_archive_merge_position.sh: 임시 디렉터리 검증 실패" >&2; exit 1; }
TMP="$(cd "$TMP" && pwd -P)"
_cleanup+=("$TMP")

# want <케이스> — AMP_CASES(공백 구분)가 비었거나 그 케이스를 담으면 실행한다. AMP_SKIP 에 든 케이스는 실행하지 않는다.
want() {
  [[ " ${AMP_SKIP:-} " == *" $1 "* ]] && return 1
  [[ -z "${AMP_CASES:-}" || " $AMP_CASES " == *" $1 "* ]]
}
# 케이스 이름은 아래 `want <케이스> && …` 줄에서 읽는다. DONE=1 은 의도한 종료를 「조용한 중단」 으로 알리지 않게 한다.
source "$RDW_SRC/scripts/fixtures/case_filter.sh"
rd_check_case_names AMP_CASES "$(sed -nE 's/^want (t[a-z0-9]+) && .*/\1/p' "$SCRIPT_DIR/test_archive_merge_position.sh")" || { DONE=1; exit 2; }

# 병렬 실행. 케이스 고르기(AMP_CASES·AMP_SKIP)도 AMP_SERIAL=1 도 없으면 이 파일을 두 묶음의 자식 프로세스로 동시에 돌리고
# 결과를 모은다. 첫 묶음은 적힌 케이스를, 둘째 묶음은 그 밖의 케이스를 모두 돌린다 — 새 케이스는 묶음에 넣지 않아도 빠지지 않는다.
# 자식의 stdout·stderr 는 따로 받아 그대로 돌려준다(self_test 가 stderr 에서 `command not found` 를 찾는다).
if [[ -z "${AMP_CASES:-}${AMP_SKIP:-}${AMP_SERIAL:-}" ]]; then
  AMP_FIRST="t2 t34 t8"
  AMP_CASES="$AMP_FIRST" bash "$SCRIPT_DIR/test_archive_merge_position.sh" >"$TMP/group-1.out" 2>"$TMP/group-1.err" &
  amp_pid1=$!
  AMP_SKIP="$AMP_FIRST" bash "$SCRIPT_DIR/test_archive_merge_position.sh" >"$TMP/group-2.out" 2>"$TMP/group-2.err" &
  amp_pid2=$!
  echo "병렬 2묶음 시작 — 묶음 출력은 모두 끝난 뒤 차례로 보입니다. 실행 중 로그: $TMP/group-<번호>.out·.err"
  amp_rc=0
  for amp_i in 1 2; do
    if [[ "$amp_i" == 1 ]]; then wait "$amp_pid1" || amp_rc=1; else wait "$amp_pid2" || amp_rc=1; fi
    echo "== 묶음 ${amp_i}/2 =="
    cat "$TMP/group-${amp_i}.out"
    cat "$TMP/group-${amp_i}.err" >&2
    amp_line="$(grep '^결과: PASS=' "$TMP/group-${amp_i}.out" | tail -1)" || amp_line=""
    if [[ -z "$amp_line" ]]; then fail "묶음 ${amp_i} 이 결과 줄 없이 끝났습니다"; continue; fi
    amp_p="${amp_line#*PASS=}"; amp_p="${amp_p%% *}"; amp_f="${amp_line#*FAIL=}"; amp_f="${amp_f%% *}"
    PASS=$((PASS + amp_p)); FAIL=$((FAIL + amp_f))
  done
  echo ""
  echo "총 실행 시간: $((SECONDS-T0))초 (병렬 2묶음)"
  echo "결과: PASS=${PASS} FAIL=${FAIL}"
  DONE=1
  [[ "$FAIL" -eq 0 && "$amp_rc" -eq 0 ]]
  exit
fi

# --- seed: promote 전 저장소. 틀과 케이스가 모두 같은 절대 경로 $C 를 쓴다 ---
C="$TMP/c"; R="$C/r"; B="$C/r.bare"; W="$R/.worktrees/t"
TPL_PRE="$TMP/tpl-pre"; TPL="$TMP/tpl"; TPL_OK=0
SEED="$R"
mkdir -p "$SEED/rd-workflow"
cp -R "$RDW_SRC/." "$SEED/rd-workflow/"
if [[ -f "$GITIGNORE_SRC" ]]; then
  cp "$GITIGNORE_SRC" "$SEED/.gitignore"
else
  printf '.worktrees/\nrd-workflow-workspace/.lifecycle/review-skip-audit.log\n' > "$SEED/.gitignore"
fi
git -C "$SEED" init -q -b main
git -C "$SEED" config user.email t@t; git -C "$SEED" config user.name t
mkdir -p "$SEED/rd-workflow-workspace/.lifecycle" "$SEED/rd-workflow-workspace/backlog/items" "$SEED/rd-workflow-workspace/backlog/request-archive"
bash -c "source '$SEED/rd-workflow/scripts/lifecycle/_lifecycle_common.sh'; emit_current_task_baseline" > "$SEED/CURRENT_TASK.md"
printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nbase-commit=null\nreview-session=null\n' \
  > "$SEED/rd-workflow-workspace/.lifecycle/task-state"
printf '# Change Request\n\n## Source FR\n-\n' > "$SEED/REQUEST.md"
printf 'line1\nline2\nline3\n' > "$SEED/shared.txt"
printf 'u1\n' > "$SEED/unrelated.txt"
mkdir -p "$SEED/d" && printf 'h1\n' > "$SEED/d/한글.md"; printf 'm1\n' > "$SEED/d/문서.md"
printf '# short_title\tfrom_status\tto_status\tepoch\n' > "$SEED/rd-workflow-workspace/.lifecycle/stage_metrics.tsv"
git -C "$SEED" add -A && git -C "$SEED" commit -q -m seed

close_session() {
  [ -n "$1" ] || { echo "close_session: 세션 경로가 비었습니다" >&2; return 1; }
  local t
  t="$(mktemp "$TMP/out.XXXXXXXX")" || return 1
  awk '/^## Status$/{print; getline; print "closed"; next} {print}' "$1/SESSION.md" > "$t" && cat "$t" > "$1/SESSION.md"
  t="$(mktemp "$TMP/out.XXXXXXXX")" || return 1
  awk '/^## Open Issues$/{s=1; print; next} s && /^## /{s=0} s && $0=="-"{print "- 없음"; next} {print}' "$1/CHECKPOINT.md" > "$t" && cat "$t" > "$1/CHECKPOINT.md"
  fixture_reviewer_turn "$1" "$RDW_SRC/scripts" || return 1
}

# snap <원본> <대상> — 디렉터리를 통째로 복사한다(APFS clone, 안 되면 일반 복사).
snap() {
  rm -rf "${2:?}"
  cp -cR "$1" "$2" 2>/dev/null || { rm -rf "${2:?}"; cp -R "$1" "$2"; }
}

# build_tpl — $C 에 bare 원격·promote·구현 커밋·리뷰 세션·seal·아카이브 보류까지 마친 저장소를 만들고 TPL 로 복사해 둔다.
#   fr 브랜치는 shared.txt·d/한글.md(T3 의 코드 충돌 대상)를 바꾸고, seal 앞에 stage_metrics.tsv 에 한 줄을 더한
#   기록 커밋을 둔다(T3c 의 기록 경로 충돌 대상 — 종전 T3c 훅과 같은 순서: 커밋 → verify_record → seal).
#   seal 앞(첫 verify_record 직후) 상태는 TPL_PRE 로 따로 남긴다(T9 가 다른 설정으로 seal 한다).
#   전역: SES SEAL_OUT SEAL_RC SEAL_FILE TPL_OK
build_tpl() {
  git init --bare -q -b main "$B" || { fail "틀: bare 원격 생성 실패"; return 1; }
  { git -C "$R" remote add origin "$B" && git -C "$R" push -q -u origin main; } || { fail "틀: origin push 실패"; return 1; }
  ( cd "$R" && bash rd-workflow/scripts/lifecycle/promote.sh --short-title t --size large --source-fr - ) >/dev/null 2>&1 || true
  [[ -d "$W" ]] || { fail "틀: promote 가 worktree 를 만들지 못했습니다"; return 1; }
  printf 'line1\nline2-FR\nline3\n' > "$W/shared.txt"
  printf 'fr-only\n' > "$W/fr.txt"
  printf 'h-FR\n' > "$W/d/한글.md"; printf 'm-FR\n' > "$W/d/문서.md"
  # 앞선 아카이브 사본(후속 없음)이 브랜치에 있어도 archive.sh 는 이번 마감의 사본을 읽어야 한다(T2 가 본다).
  mkdir -p "$W/rd-workflow-workspace/backlog/request-archive"
  printf '# Change Request\n\n## Source FR\n-\n' > "$W/rd-workflow-workspace/backlog/request-archive/2026-11-01-0000-older.md"
  { git -C "$W" add -A && git -C "$W" commit -q -m "구현"; } || { fail "틀: 구현 커밋 실패"; return 1; }
  ( cd "$W" && bash rd-workflow/scripts/prepare_review_pipeline.sh diff ) >/dev/null 2>&1 || true
  SES="$(ls -d "$W"/rd-workflow-workspace/handoffs/review_pipeline/*final-diff-review 2>/dev/null | tail -1)"
  [[ -n "$SES" ]] || { fail "틀: 리뷰 세션을 만들지 못했습니다"; return 1; }
  close_session "$SES" || { fail "틀: 리뷰 세션 종결 실패"; return 1; }
  ( cd "$W" && bash rd-workflow/scripts/verify_record.sh -- true ) >/dev/null 2>&1 || { fail "틀: verify_record 실패"; return 1; }
  snap "$C" "$TPL_PRE" || { fail "틀: seal 앞 상태 복사 실패"; return 1; }
  printf 't\t구현 중\t검증 중\t1790000001\n' >> "$W/rd-workflow-workspace/.lifecycle/stage_metrics.tsv"
  { git -C "$W" add -A && git -C "$W" commit -q -m "fr: metrics"; } || { fail "틀: metrics 커밋 실패"; return 1; }
  ( cd "$W" && bash rd-workflow/scripts/verify_record.sh -- true ) >/dev/null 2>&1 || { fail "틀: verify_record(metrics 뒤) 실패"; return 1; }
  SEAL_OUT="$( cd "$W" && bash rd-workflow/scripts/rd review seal "$SES" 2>&1 )" && SEAL_RC=0 || SEAL_RC=$?
  [[ "$SEAL_RC" -eq 0 ]] || { fail "틀: seal 실패 rc=${SEAL_RC}: ${SEAL_OUT}"; return 1; }
  # 전이를 하나씩 밟지 않고 --force 한 번으로 옮긴다(전이표는 이 시험의 대상이 아니다 — set-status 한 번이 2~3초).
  ( cd "$W" && bash rd-workflow/scripts/rd task set-status "아카이브 보류" --force ) >/dev/null 2>&1 || { fail "틀: set-status 아카이브 보류 실패"; return 1; }
  cp "$W/REQUEST.md" "$W/rd-workflow-workspace/backlog/request-archive/2026-11-04-0000-t.md"
  { git -C "$W" add -A && git -C "$W" commit -q -m "docs: REQUEST 아카이브 + seal"; } || { fail "틀: 기록 커밋 실패"; return 1; }
  SEAL_FILE="$(ls "$W"/rd-workflow-workspace/.lifecycle/review-seals/*.seal | head -1)"
  snap "$C" "$TPL" || { fail "틀: 복사 실패"; return 1; }
  TPL_OK=1
}

# use_tpl [틀 경로] — 틀을 $C 에 새로 복사한다(R·B·W·SES·SEAL_FILE 경로는 그대로). 틀을 만들지 못했으면 rc 1.
use_tpl() {
  [[ "$TPL_OK" == 1 ]] || return 1
  snap "${1:-$TPL}" "$C"
}

archive_main() {  # 출력은 AOUT, rc 는 ARC
  AOUT="$( cd "$R" && bash rd-workflow/scripts/lifecycle/archive.sh --task t 2>&1 )" && ARC=0 || ARC=$?
}
main_commit() {  # main_commit <msg> — 기본 체크아웃에서 커밋·push
  git -C "$R" add -A && git -C "$R" commit -q -m "$1" && git -C "$R" push -q origin main
}
mark() {  # mark <조건 rc> <라벨> [실패 시 출력]
  if [[ "$1" -eq 0 ]]; then pass "$2"; else fail "$2 ${3:+— $3}"; fi
}
has() { printf '%s' "$1" | grep -qF -- "$2"; }
state_hashes() {
  printf '%s|%s|%s' "$(git -C "$R" rev-parse HEAD)" \
    "$(git -C "$R" ls-files --stage -z | git hash-object --stdin)" \
    "$(git -C "$R" status --porcelain=v1 -z | git hash-object --stdin)"
}

echo "== 틀: promote → 리뷰 세션 → seal (한 번)"
build_tpl || true
echo "   틀 준비 $((SECONDS-T0))초"

want t2 && echo "== T2: main 무관 변경 → fr 에 main 병합 → archive 통과" && use_tpl && {
  tree_marker="$(grep '^tree-hash=' "$SEAL_FILE" | cut -d= -f2)"
  tree_full="$( cd "$R" && bash -c "source rd-workflow/scripts/_state_common.sh; rd_protected_tree_hash fr/t" )"
  [[ "$tree_marker" == "$tree_full" ]]; mark $? "T2-old: 마커 tree-hash 가 전체 보호 트리 해시와 같음" "marker=${tree_marker} full=${tree_full}"
  grep -q '^fr-changes-hash=' "$SEAL_FILE"; mark $? "T2: 한정 마커에 fr-changes-hash 가 있음"
  printf 'u2-main\n' >> "$R/unrelated.txt"; main_commit "main: 무관 변경"
  ( cd "$W" && git merge --no-edit main ) >/dev/null 2>&1
  archive_main
  [[ "$ARC" -eq 0 ]]; mark $? "T2: archive rc=0" "rc=${ARC}: ${AOUT}"
  [[ "$(git -C "$B" show main:shared.txt)" == $'line1\nline2-FR\nline3' ]]; mark $? "T2: 원격 main 의 shared.txt 가 fr 내용"
}

want t34 && echo "== T3+T4: 코드 충돌 사전 감지, 손 병합 거부" && use_tpl && {
  printf 'line1\nline2-MAIN\nline3\n' > "$R/shared.txt"; printf 'h-MAIN\n' > "$R/d/한글.md"; printf 'm-MAIN\n' > "$R/d/문서.md"; main_commit "main: shared 충돌 변경"
  before="$(state_hashes)"; origin_before="$(git -C "$B" rev-parse main)"
  archive_main
  after="$(state_hashes)"
  [[ "$ARC" -ne 0 ]]; mark $? "T3: archive rc≠0" "rc=${ARC}"
  rc=0; { has "$AOUT" "코드 충돌이 있습니다" && has "$AOUT" "archive:     - shared.txt" && has "$AOUT" 'set-status "구현 중"'; } || rc=1
  mark $rc "T3: 충돌 안내(첫 줄·경로·set-status 안내)" "$AOUT"
  rc=0; has "$AOUT" "archive:     - d/한글.md" || rc=1
  mark $rc "T3: 한글 경로가 인용 없이 출력됨" "$AOUT"
  [[ "$before" == "$after" && ! -e "$R/.git/MERGE_HEAD" ]]; mark $? "T3: main HEAD·인덱스·워킹트리 불변, MERGE_HEAD 없음" "before=${before} after=${after}"
  # T4: 기본 체크아웃이 손으로 병합 → 리뷰하지 않은 해결
  ( cd "$R" && git merge fr/t ) >/dev/null 2>&1 || true
  printf 'line1\nline2-UNREVIEWED\nline3\nsneaky\n' > "$R/shared.txt"; printf 'h-UNREVIEWED\n' > "$R/d/한글.md"; printf 'm-UNREVIEWED\n' > "$R/d/문서.md"
  git -C "$R" add shared.txt d/한글.md d/문서.md && git -C "$R" commit -q --no-edit
  m_oid="$(git -C "$R" rev-parse --short HEAD)"; m_p1="$(git -C "$R" rev-parse HEAD^1)"
  archive_main
  [[ "$ARC" -ne 0 ]]; mark $? "T4: archive rc≠0" "rc=${ARC}"
  rc=0; { has "$AOUT" "main 의 병합 커밋 ${m_oid} 에 리뷰하지 않은 변경이 있습니다" && has "$AOUT" "archive:     - shared.txt" && has "$AOUT" "archive:     - d/한글.md" && has "$AOUT" "archive:     - d/문서.md" \
    && has "$AOUT" "git reset --keep ${m_p1}"; } || rc=1
  mark $rc "T4: D5 안내(OID·경로·reset --keep)" "$AOUT"
  [[ "$(git -C "$B" rev-parse main)" == "$origin_before" ]]; mark $? "T4: 원격 main OID 불변"
}

want t4s && echo "== T4s: 손 병합이 ignore=all submodule 의 gitlink 만 바꿈 → 거부" && use_tpl && {
  printf '[submodule "s"]\n\tpath = s\n\turl = ../s.git\n\tignore = all\n' > "$R/.gitmodules"
  git -C "$R" update-index --add --cacheinfo "160000,1111111111111111111111111111111111111111,s"
  # main_commit 의 add -A 는 워킹트리에 없는 s 를 삭제로 올리므로 쓰지 않는다
  git -C "$R" add .gitmodules && git -C "$R" commit -q -m "main: ignore=all submodule 추가" && git -C "$R" push -q origin main
  ( cd "$W" && git merge --no-edit main ) >/dev/null 2>&1
  origin_before="$(git -C "$B" rev-parse main)"
  # 기본 체크아웃이 손으로 병합하면서 리뷰하지 않은 gitlink 이동을 섞는다
  ( cd "$R" && git merge --no-ff --no-commit fr/t ) >/dev/null 2>&1 || true
  git -C "$R" update-index --cacheinfo "160000,2222222222222222222222222222222222222222,s"
  git -C "$R" commit -q --no-edit
  m_oid="$(git -C "$R" rev-parse --short HEAD)"
  archive_main
  rc=0; { [[ "$ARC" -ne 0 ]] && has "$AOUT" "main 의 병합 커밋 ${m_oid} 에 리뷰하지 않은 변경이 있습니다" && has "$AOUT" "archive:     - s"; } || rc=1
  mark $rc "T4s: rc≠0 이고 D5 안내에 gitlink 경로 s" "rc=${ARC}: ${AOUT}"
  [[ "$(git -C "$B" rev-parse main)" == "$origin_before" ]]; mark $? "T4s: 원격 main OID 불변"
}

# fr 쪽 metrics 줄은 틀이 seal 앞에 커밋해 둔다(build_tpl).
want t3c && echo "== T3c: 기록 경로만 충돌 → 통과" && use_tpl && {
  printf 'm\t구현 중\t검증 중\t1790000002\n' >> "$R/rd-workflow-workspace/.lifecycle/stage_metrics.tsv"; main_commit "main: metrics"
  archive_main
  [[ "$ARC" -eq 0 ]]; mark $? "T3c: archive rc=0 (기록 경로 충돌은 D4 에 걸리지 않음)" "rc=${ARC}: ${AOUT}"
}

want t8 && echo "== T8: main 에 병합 커밋이 이미 있음(재실행 경로) → 통과" && use_tpl && {
  ( cd "$R" && git merge --no-ff fr/t -m "merge: t (archive)" ) >/dev/null 2>&1
  archive_main
  [[ "$ARC" -eq 0 ]]; mark $? "T8: archive rc=0" "rc=${ARC}: ${AOUT}"
}

want t8b && echo "== T8b: 옛 마커(필드 없음) + fast-forward → 통과" && use_tpl && {
  grep -v '^fr-changes-hash=' "$SEAL_FILE" > "$SEAL_FILE.new" && cat "$SEAL_FILE.new" > "$SEAL_FILE" && rm -f "$SEAL_FILE.new"
  git -C "$W" add -A && git -C "$W" commit -q -m "옛 마커로 되돌림"
  ( cd "$R" && git merge --ff-only fr/t ) >/dev/null 2>&1
  archive_main
  [[ "$ARC" -eq 0 ]]; mark $? "T8b: archive rc=0" "rc=${ARC}: ${AOUT}"
}

want t8c && echo "== T8c: 한정 마커 + fast-forward → 차단" && use_tpl && {
  ( cd "$R" && git merge --ff-only fr/t ) >/dev/null 2>&1
  archive_main
  rc=0; { [[ "$ARC" -ne 0 ]] && has "$AOUT" "fast-forward"; } || rc=1; mark $rc "T8c: rc≠0 이고 fast-forward 안내" "rc=${ARC}: ${AOUT}"
}

# seal 앞 상태의 틀에 설정을 바꿔 넣고 seal 한다. 이 상태에서 seal 이 통과해야 한다.
want t9 && echo "== T9: 기본 브랜치를 정할 수 없으면 전체 트리 기준 seal" && use_tpl "$TPL_PRE" && {
  printf '{\n  "default_branch": "nope"\n}\n' > "$W/rd-workflow/config/workflow.json"
  SEAL_OUT="$( cd "$W" && bash rd-workflow/scripts/rd review seal "$SES" 2>&1 )" && SEAL_RC=0 || SEAL_RC=$?
  if [[ "$SEAL_RC" -ne 0 ]]; then
    fail "T9: seal 실패 rc=${SEAL_RC}: ${SEAL_OUT}"
  else
    SEAL_FILE="$(ls "$W"/rd-workflow-workspace/.lifecycle/review-seals/*.seal | head -1)"
    ! grep -q '^fr-changes-hash=' "$SEAL_FILE"; mark $? "T9: 마커에 fr-changes-hash 없음"
    has "$SEAL_OUT" "전체 트리 기준"; mark $? "T9: 전체 트리 기준 봉인 안내" "$SEAL_OUT"
  fi
}

# 기본 체크아웃이 기본 브랜치가 아니면 병합 전에 멈춘다. 다른 브랜치면 그 브랜치의 리뷰 안 된 커밋이 함께 발행되고,
# detached HEAD 면 로컬 기본 브랜치가 발행을 따라가지 못한다. 작업 worktree 에서 부르는 실제 경로(기본 체크아웃 재실행)로 본다.
want t10 && echo "== T10: 기본 체크아웃이 다른 브랜치·detached HEAD → 병합하지 않고 멈춤" && use_tpl && {
  git -C "$R" switch -q -c other
  printf 'unreviewed\n' > "$R/other.txt"; git -C "$R" add other.txt && git -C "$R" commit -q -m "other: 리뷰 안 된 커밋"
  origin_before="$(git -C "$B" rev-parse main)"
  for t10_at in other detached; do
    [[ "$t10_at" == detached ]] && git -C "$R" switch -q --detach main
    before="$(state_hashes)"
    AOUT="$( cd "$W" && bash rd-workflow/scripts/lifecycle/archive.sh 2>&1 )" && ARC=0 || ARC=$?
    after="$(state_hashes)"
    [[ "$t10_at" == other ]] && t10_cur="other" || t10_cur="detached HEAD"
    rc=0; { [[ "$ARC" -ne 0 ]] && has "$AOUT" "기본 브랜치(main)가 아니라 ${t10_cur} 에 있습니다"; } || rc=1
    mark $rc "T10-${t10_at}: rc≠0 이고 현재 위치 안내" "rc=${ARC}: ${AOUT}"
    [[ "$before" == "$after" && "$(git -C "$B" rev-parse main)" == "$origin_before" ]]
    mark $? "T10-${t10_at}: 기본 체크아웃 HEAD·인덱스·워킹트리와 원격 main 불변" "before=${before} after=${after}"
  done
}

echo ""
echo "총 실행 시간: $((SECONDS-T0))초"
echo "결과: PASS=${PASS} FAIL=${FAIL}"
DONE=1
[[ "$FAIL" -eq 0 ]]
