#!/usr/bin/env bash
# test_sync_template_apply.sh — sync_template.sh apply 시험 (C4: 재분류 비교, 쓰기 순서, exclude·delete)
# fixture 는 mktemp -d 아래에만 만든다. 네트워크·실제 프로젝트 접근 없음.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FAIL=0
WORK="$(mktemp -d)" || { echo "test_sync_template_apply.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$WORK" && -d "$WORK" ]] || { echo "test_sync_template_apply.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
trap 'chmod -R u+rwX "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
# shellcheck source=_tpl_test_common.sh
source "$SCRIPT_DIR/_tpl_test_common.sh"

TAB=$'\t'
FR=rd-workflow-workspace/backlog/FUTURE_REQUESTS.md

TF=rd-workflow/TEMPLATE_FILES
list_of() { # list_of <경로>... — 배포 파일 목록 본문(머리 줄 + LC_ALL=C 정렬)
  printf '%s\n' '# rd-workflow template files v1'
  printf '%s\n' "$@" | LC_ALL=C sort
}
# clone 의 배포 파일 목록에 적는 경로 (clone 스크립트 사본은 판정에 쓰이지 않아 적지 않는다)
CL=(rd-workflow/VERSION rd-workflow/docs/linked.md rd-workflow/docs/sub/y.md rd-workflow/docs/x.md rd-workflow/scripts/a.sh "$FR")
without() { # without <뺄 경로> -- <경로>... — 뺀 나머지
  local x="$1" a; shift 2
  for a in "$@"; do [[ "$a" == "$x" ]] || printf '%s\n' "$a"; done
}

fixture() { # fixture <clone> <project> [nolist] — classify 시험 C1 의 입력에 FUTURE_REQUESTS.md(구분선만 → update)를 더한다.
  # clone 에 배포 파일 목록(CL)을 두고, nolist 가 아니면 프로젝트에 이전 목록(VERSION·a.sh·old.sh·old2.sh)을 둔다.
  local clone="$1" proj="$2" nolist="${3:-}"
  tpl_make_clone "$clone" full
  tpl_put "$clone" rd-workflow/scripts/a.sh 'echo new'
  tpl_put "$clone" rd-workflow/docs/x.md 'x'
  tpl_put "$clone" rd-workflow/docs/linked.md 'linked'
  tpl_put "$clone" rd-workflow/docs/sub/y.md 'y'
  tpl_put "$clone" "$FR" $'# FR\n\n| 제목 |\n| --- |'
  tpl_make_project "$proj" "$clone"
  printf '%s\n' "2026-11-01-000000" > "$proj/rd-workflow/VERSION"
  tpl_put "$proj" rd-workflow/scripts/a.sh 'echo old'
  tpl_put "$proj" rd-workflow/scripts/old.sh 'old'
  tpl_put "$proj" "$FR" '| --- |'
  mkdir -p "$proj/rd-workflow/docs" "$WORK/outside"
  rm -f "$WORK/outside_file"; printf 'o\n' > "$WORK/outside_file"
  ln -s "$WORK/outside_file" "$proj/rd-workflow/docs/linked.md"
  ln -s "$WORK/outside" "$proj/rd-workflow/docs/sub"
  list_of "${CL[@]}" > "$clone/$TF"
  [[ "$nolist" == "nolist" ]] || list_of rd-workflow/VERSION rd-workflow/scripts/a.sh rd-workflow/scripts/old.sh rd-workflow/scripts/old2.sh > "$proj/$TF"
}

tree_fp() { # tree_fp <디렉터리> — 파일 목록 + 내용 cksum
  (cd "$1" && find . -path ./.git -prune -o \( -type f -o -type l \) -print | LC_ALL=C sort | while read -r f; do
    if [[ -L "$f" ]]; then echo "L $f $(readlink "$f")"; else echo "F $f $(cksum < "$f")"; fi
  done)
}

stop_case() { # stop_case <이름> <분류 뒤 프로젝트 변경 명령(함수)>
  local name="$1" mutate="$2" d="$WORK/stop_$1"
  fixture "$d/clone" "$d/proj"
  tpl_run "$d/proj" "$d/clone" classify
  "$mutate" "$d/proj"
  local before after
  before="$(tree_fp "$d/proj")"
  tpl_run "$d/proj" "$d/clone" apply
  after="$(tree_fp "$d/proj")"
  tpl_check "C4 $name 종료 코드" "$TPL_RC" "1"
  tpl_check "C4 $name 안내 문구" "$(printf '%s\n%s\n' "$TPL_OUT" "$TPL_ERR" | grep -c 'classify 부터 다시' | sed 's/^[1-9].*/found/')" "found"
  tpl_check "C4 $name 트리 무변경" "$after" "$before"
}

m_add()    { tpl_put "$1" rd-workflow/scripts/new.sh 'n'; }
m_edit()   { tpl_put "$1" rd-workflow/scripts/a.sh 'echo other'; }

echo "== C4: 분류 뒤 프로젝트가 바뀌면 멈춤 =="
stop_case path_added m_add
stop_case content_changed m_edit
tpl_check "C4 content_changed 멈춤 줄에 바뀐 쪽" "$(printf '%s\n' "$TPL_OUT" | grep -F 'scripts/a.sh')" "changed${TAB}rd-workflow/scripts/a.sh${TAB}계획: update${TAB}지금: update (프로젝트 내용 바뀜)"

echo "== C4: M009 흉내 (계획 갱신 뒤 통과) =="
d="$WORK/m009"
fixture "$d/clone" "$d/proj"
tpl_run "$d/proj" "$d/clone" classify
bfp="$(python3 -c '
import sys; sys.dont_write_bytecode=True; sys.path.insert(0, sys.argv[1])
import _tpl_classify as c; print(c.fingerprint(sys.argv[2]))' "$d/clone/rd-workflow/scripts" "$d/proj/$FR")"
printf '추가 설명\n' >> "$d/proj/$FR"
python3 -c '
import sys; sys.dont_write_bytecode=True; sys.path.insert(0, sys.argv[1])
import _tpl_classify as c; c.plan_refresh(sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5])' \
  "$d/clone/rd-workflow/scripts" "$d/clone" "$d/proj" "$FR" "$bfp"
tpl_run "$d/proj" "$d/clone" apply
tpl_check "C4 M009 흉내 뒤 apply 종료 코드" "$TPL_RC" "0"

echo "== C4: 중간 쓰기 실패 — VERSION 은 마지막 =="
d="$WORK/fail"
if [[ "$(id -u)" == "0" ]]; then
  echo "skip: root 는 쓰기 권한 검사가 통하지 않아 중간 쓰기 실패 시험을 건너뜁니다"
else
  fixture "$d/clone" "$d/proj"
  tpl_run "$d/proj" "$d/clone" classify
  cp -p "$d/proj/$TF" "$WORK/fail_list_before"
  chmod 555 "$d/proj/rd-workflow/docs"
  tpl_run "$d/proj" "$d/clone" apply
  chmod 755 "$d/proj/rd-workflow/docs"
  tpl_check "C4 쓰기 실패 종료 코드" "$TPL_RC" "1"
  tpl_check "C4 쓰기 실패 뒤 배포 목록 옛 내용" "$(cmp -s "$WORK/fail_list_before" "$d/proj/$TF" && echo same || echo diff)" "same"
  tpl_check "C4 쓰기 실패 뒤 VERSION 옛 값" "$(cat "$d/proj/rd-workflow/VERSION")" "2026-11-01-000000"
  tpl_check "C4 쓰기 실패 출력에 version 줄 없음" "$(printf '%s\n' "$TPL_OUT" | grep -c '^version	' | sed 's/^0$/none/')" "none"
fi

echo "== C4: 정상 (exclude, delete 미확인, ask 보존) =="
d="$WORK/ok"
fixture "$d/clone" "$d/proj"
tpl_run "$d/proj" "$d/clone" classify
tpl_run "$d/proj" "$d/clone" apply --exclude no/such
tpl_check "--exclude no/such 종료 코드" "$TPL_RC" "2"
tpl_run "$d/proj" "$d/clone" apply --exclude rd-workflow/docs/x.md
tpl_check "정상 종료 코드" "$TPL_RC" "0"
tpl_check "a.sh 가 clone 과 같음" "$(cmp -s "$d/proj/rd-workflow/scripts/a.sh" "$d/clone/rd-workflow/scripts/a.sh" && echo same || echo diff)" "same"
tpl_check "x.md 없음(exclude)" "$([[ -e "$d/proj/rd-workflow/docs/x.md" ]] && echo exists || echo none)" "none"
tpl_check "old.sh 남음" "$([[ -e "$d/proj/rd-workflow/scripts/old.sh" ]] && echo exists || echo none)" "exists"
tpl_check "exclude 줄" "$(printf '%s\n' "$TPL_OUT" | grep -F "rd-workflow/docs/x.md")" "skipped${TAB}rd-workflow/docs/x.md${TAB}exclude"
tpl_check "delete-not-confirmed 줄" "$(printf '%s\n' "$TPL_OUT" | grep -F "scripts/old.sh")" "skipped${TAB}rd-workflow/scripts/old.sh${TAB}delete-not-confirmed"
tpl_check "ask 줄" "$(printf '%s\n' "$TPL_OUT" | grep -F "docs/sub/y.md")" "skipped${TAB}rd-workflow/docs/sub/y.md${TAB}ask"
tpl_check "copied 줄" "$(printf '%s\n' "$TPL_OUT" | grep -F "scripts/a.sh")" "copied${TAB}rd-workflow/scripts/a.sh"
tpl_check "outside 비어 있음" "$(ls -A "$WORK/outside" | wc -l | tr -d ' ')" "0"
tpl_check "linked.md symlink 유지" "$([[ -L "$d/proj/rd-workflow/docs/linked.md" ]] && echo link || echo notlink)" "link"
tpl_check "마지막 줄 version" "$(printf '%s\n' "$TPL_OUT" | tail -1)" "version${TAB}2026-11-01-000000${TAB}2026-11-13-000000"
tpl_check "VERSION 갱신" "$(cat "$d/proj/rd-workflow/VERSION")" "2026-11-13-000000"
# 설치 목록 = clone 목록 − exclude 한 add(x.md) − ask(linked.md·sub/y.md) + 지우지 않은 삭제 후보(old.sh). 전체 내용으로 비교한다.
tpl_check "설치 목록 = clone − 적용 안 한 경로 + 삭제 미확인" "$(cat "$d/proj/$TF")" "$(list_of rd-workflow/VERSION rd-workflow/scripts/a.sh "$FR" rd-workflow/scripts/old.sh)"
tpl_check "목록 줄은 version 줄 바로 앞" "$(printf '%s\n' "$TPL_OUT" | tail -2 | head -1)" "copied${TAB}$TF"
tpl_run "$d/proj" "$d/clone" classify --no-save
tpl_check "삭제를 미룬 old.sh 는 다음 분류에도 delete" "$(printf '%s\n' "$TPL_OUT" | grep -F "scripts/old.sh")" "delete${TAB}rd-workflow/scripts/old.sh${TAB}템플릿에 없음"
ino_before="$(ls -i "$d/proj/$TF" | awk '{print $1}')"
tpl_run "$d/proj" "$d/clone" classify
tpl_run "$d/proj" "$d/clone" apply --exclude rd-workflow/docs/x.md
tpl_check "같은 조건 재적용 종료 코드" "$TPL_RC" "0"
tpl_check "같은 목록이면 다시 쓰지 않음 (inode)" "$(ls -i "$d/proj/$TF" | awk '{print $1}')" "$ino_before"
tpl_check "같은 목록이면 목록 줄 없음" "$(printf '%s\n' "$TPL_OUT" | grep -c "${TAB}$TF\$" | sed 's/^0$/none/')" "none"

echo "== C4: 목록이 같아도 덮어쓰기를 뺀 경로는 목록에서 뺌 =="
d="$WORK/same"
fixture "$d/clone" "$d/proj"
cp -p "$d/clone/$TF" "$d/proj/$TF"
tpl_run "$d/proj" "$d/clone" classify
tpl_check "목록 같음 분류 (same 은 줄 없음)" "$(printf '%s\n' "$TPL_OUT" | grep -c "${TAB}$TF${TAB}" | sed 's/^0$/none/')" "none"
tpl_run "$d/proj" "$d/clone" apply --exclude rd-workflow/scripts/a.sh
tpl_check "목록 같음 apply 종료 코드" "$TPL_RC" "0"
tpl_check "설치 목록 = clone − a.sh − ask" "$(cat "$d/proj/$TF")" "$(list_of rd-workflow/VERSION rd-workflow/docs/x.md "$FR")"

echo "== C4: rd-workflow/ 가 외부 폴더 symlink — 같은 목록이라도 링크 너머의 목록을 다시 쓰지 않음 =="
d="$WORK/linked_rw"
fixture "$d/clone" "$d/proj"
cp -p "$d/clone/$TF" "$d/proj/$TF"
mv "$d/proj/rd-workflow" "$d/ext_rw"
ln -s "$d/ext_rw" "$d/proj/rd-workflow"
tpl_run "$d/proj" "$d/clone" classify
tpl_run "$d/proj" "$d/clone" apply --exclude rd-workflow/scripts/a.sh
tpl_check "상위 symlink apply 종료 코드" "$TPL_RC" "0"
tpl_check "상위 symlink 목록 ask 줄" "$(printf '%s\n' "$TPL_OUT" | grep -F "$TF")" "skipped${TAB}$TF${TAB}ask"
tpl_check "상위 symlink 링크 너머 목록 보존" "$(cmp -s "$d/clone/$TF" "$d/ext_rw/TEMPLATE_FILES" && echo same || echo diff)" "same"

echo "== C4: 첫 갱신 (이전 목록 없음) — --delete 여도 목록 밖 파일은 ask 로 남김 =="
d="$WORK/first"
fixture "$d/clone" "$d/proj" nolist
tpl_put "$d/proj" rd-workflow/scripts/e2e.sh 'mine'
tpl_run "$d/proj" "$d/clone" classify
tpl_run "$d/proj" "$d/clone" apply --delete
tpl_check "첫 갱신 종료 코드" "$TPL_RC" "0"
tpl_check "첫 갱신 e2e.sh 남음" "$(cat "$d/proj/rd-workflow/scripts/e2e.sh")" "mine"
tpl_check "첫 갱신 e2e.sh ask 줄" "$(printf '%s\n' "$TPL_OUT" | grep -F "scripts/e2e.sh")" "skipped${TAB}rd-workflow/scripts/e2e.sh${TAB}ask"
tpl_check "첫 갱신 목록 설치" "$(cat "$d/proj/$TF")" "$(list_of rd-workflow/VERSION rd-workflow/docs/x.md rd-workflow/scripts/a.sh "$FR")"
tpl_check "첫 갱신 목록 added 줄" "$(printf '%s\n' "$TPL_OUT" | grep -F "$TF")" "added${TAB}$TF"

echo "== C4: 프로젝트 파일과 겹친 새 템플릿 경로를 뺀 뒤 템플릿이 그 경로를 지움 =="
d="$WORK/clash"
tpl_make_clone "$d/clone"
tpl_put "$d/clone" rd-workflow/scripts/e2e.sh 'template'
list_of rd-workflow/VERSION rd-workflow/scripts/e2e.sh > "$d/clone/$TF"
tpl_make_project "$d/proj" "$d/clone"
printf '%s\n' "2026-11-01-000000" > "$d/proj/rd-workflow/VERSION"
tpl_put "$d/proj" rd-workflow/scripts/e2e.sh 'mine'
list_of rd-workflow/VERSION > "$d/proj/$TF"
tpl_run "$d/proj" "$d/clone" classify
tpl_run "$d/proj" "$d/clone" apply --exclude rd-workflow/scripts/e2e.sh
tpl_check "겹침 apply 종료 코드" "$TPL_RC" "0"
tpl_check "겹침 뒤 설치 목록에 e2e.sh 없음" "$(cat "$d/proj/$TF")" "$(list_of rd-workflow/VERSION)"
tpl_make_clone "$d/clone3"
list_of rd-workflow/VERSION > "$d/clone3/$TF"
tpl_run "$d/proj" "$d/clone3" classify --no-save
tpl_check "템플릿이 지운 뒤 e2e.sh 는 프로젝트 소유" "$(printf '%s\n' "$TPL_OUT" | grep -F "scripts/e2e.sh")" "keep${TAB}rd-workflow/scripts/e2e.sh${TAB}템플릿이 배포하지 않은 파일(프로젝트 소유)"

echo "== C4: --delete (clone 을 다른 경로에 다시 만들어도 통과, VERSION 이 ask 면 skipped 줄) =="
d="$WORK/del"
fixture "$d/clone" "$d/proj"
mv "$d/proj/rd-workflow/VERSION" "$WORK/version_target"
ln -s "$WORK/version_target" "$d/proj/rd-workflow/VERSION"
tpl_put "$d/proj" rd-workflow/scripts/old2.sh 'old2'
tpl_run "$d/proj" "$d/clone" classify
cp -pR "$d/clone" "$d/clone2"
tpl_run "$d/proj" "$d/clone2" apply --delete --exclude rd-workflow/scripts/old2.sh
tpl_check "--delete 종료 코드 (clone 이동 뒤)" "$TPL_RC" "0"
tpl_check "old.sh 없음" "$([[ -e "$d/proj/rd-workflow/scripts/old.sh" ]] && echo exists || echo none)" "none"
tpl_check "개별 제외한 old2.sh 남음" "$([[ -e "$d/proj/rd-workflow/scripts/old2.sh" ]] && echo exists || echo none)" "exists"
# 설치 목록 = clone 목록 − ask(VERSION symlink·linked.md·sub/y.md) + 지우지 않은 삭제 후보(old2.sh). 지운 old.sh 가 없는 것도 이 비교가 본다.
tpl_check "--delete 뒤 설치 목록" "$(cat "$d/proj/$TF")" "$(list_of rd-workflow/docs/x.md rd-workflow/scripts/a.sh "$FR" rd-workflow/scripts/old2.sh)"
tpl_check "deleted 줄" "$(printf '%s\n' "$TPL_OUT" | grep -F "scripts/old.sh")" "deleted${TAB}rd-workflow/scripts/old.sh"
tpl_check "VERSION ask → skipped 줄" "$(printf '%s\n' "$TPL_OUT" | grep -F "rd-workflow/VERSION")" "skipped${TAB}rd-workflow/VERSION${TAB}ask"
tpl_check "VERSION ask → version 줄 없음" "$(printf '%s\n' "$TPL_OUT" | grep -c '^version	' | sed 's/^0$/none/')" "none"
tpl_run "$d/proj" "$d/clone2" classify --no-save
tpl_check "개별 제외한 old2.sh 는 다음 분류에도 delete" "$(printf '%s\n' "$TPL_OUT" | grep -F "scripts/old2.sh")" "delete${TAB}rd-workflow/scripts/old2.sh${TAB}템플릿에 없음"

if [[ "$FAIL" == "0" ]]; then
  echo "test_sync_template_apply: 전체 통과"
else
  echo "test_sync_template_apply: 실패 있음" >&2
  exit 1
fi
