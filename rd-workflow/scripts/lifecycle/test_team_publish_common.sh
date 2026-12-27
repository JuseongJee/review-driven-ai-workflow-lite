#!/usr/bin/env bash
# test_team_publish_common.sh — _team_publish_common.sh 의 설정·대상·기록·판정·light-check·승인·gh 해석 시험.
# 임시 저장소(+로컬 bare 원격)와 PATH 앞의 가짜 gh 만 쓴다. 실제 GitHub 에 접근하지 않는다.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
# 자동 유지보수를 끕니다. commit 뒤 백그라운드로 뜨는 repack 이 root.tpl 복사(cp -R) 도중 느슨한 객체를 지우면
# 복사가 실패하거나 객체가 빠진 사본으로 뒤 케이스가 엉뚱하게 FAIL 합니다. gc.auto=0 은 gc --auto 를 직접 부르는 옛 git 용입니다.
export GIT_CONFIG_COUNT=3 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always \
  GIT_CONFIG_KEY_1=maintenance.auto GIT_CONFIG_VALUE_1=false GIT_CONFIG_KEY_2=gc.auto GIT_CONFIG_VALUE_2=0
PASS=0; FAIL=0
pass() { PASS=$((PASS + 1)); printf '  PASS: %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL: %s\n' "$1" >&2; }
eq() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (기대 [$3] / 실제 [$2])"; fi; }

TMP="$(mktemp -d)" || exit 1
[[ -n "$TMP" && -d "$TMP" ]] || exit 1
trap 'rm -rf "${TMP:?}"' EXIT
TMP="$(cd "$TMP" && pwd -P)"

# 쓰는 순서: _lifecycle_common.sh → ../_state_common.sh → ../_submodule_common.sh → _tasks_index.sh → 공용 파일
project_root="$TMP/root"
export project_root
source "$SCRIPT_DIR/_lifecycle_common.sh"
source "$SCRIPT_DIR/../_state_common.sh"
source "$SCRIPT_DIR/../_submodule_common.sh"
source "$SCRIPT_DIR/_tasks_index.sh"
source "$SCRIPT_DIR/_team_publish_common.sh"

G() { git -C "$1" -c user.name=t -c user.email=t@example.invalid "${@:2}"; }

# 세계: team.git(bare) + 상위 저장소 root(submodule `sub` 포함).
mk_world() {
  rm -rf "${TMP:?}/root" "${TMP:?}/team.git" "${TMP:?}/teamwc"
  git init -q --bare -b main "$TMP/team.git"
  git clone -q "$TMP/team.git" "$TMP/teamwc" 2>/dev/null
  printf 'a\n' >"$TMP/teamwc/f"; G "$TMP/teamwc" add -A; G "$TMP/teamwc" commit -q -m a
  G "$TMP/teamwc" branch -M main; G "$TMP/teamwc" push -q origin main 2>/dev/null
  git init -q -b main "$TMP/root"
  mkdir -p "$TMP/root/rd-workflow/config" "$TMP/root/rd-workflow-workspace/.lifecycle"
  printf 'x\n' >"$TMP/root/README"
  G "$TMP/root" add -A; G "$TMP/root" commit -q -m init
  G "$TMP/root" submodule add -q "$TMP/team.git" sub 2>/dev/null
  G "$TMP/root" commit -q -m "add sub"
  BASE="$(git -C "$TMP/root" rev-parse HEAD)"
  printf 'b\n' >"$TMP/teamwc/f"; G "$TMP/teamwc" commit -q -am b
  NEWOID="$(git -C "$TMP/teamwc" rev-parse HEAD)"
  G "$TMP/teamwc" push -q origin main 2>/dev/null
  git -C "$TMP/root/sub" fetch -q origin 2>/dev/null
}
cfg() { printf '%s\n' "$1" >"$TMP/root/rd-workflow/config/workflow.json"; }

echo "== 설정 =="

t_config_defaults() {
  mk_world; cfg '{"x": 1}'
  tp_config_present "$TMP/root"; eq "team_publish 키 없음 → rc 1" "$?" "1"
  eq "기본 mode" "$(tp_config "$TMP/root" "" mode)" "pr"
  eq "기본 light" "$(tp_config "$TMP/root" "" light)" "pr"
  eq "기본 base 는 빈 값" "$(tp_config "$TMP/root" "" base)" ""
  eq "기본 branch_prefix 는 빈 값" "$(tp_config "$TMP/root" "" branch_prefix)" ""
  _TP_NOTICED=""
  tp_notice_default "$TMP/root" 2>"$TMP/n1"; tp_notice_default "$TMP/root" 2>"$TMP/n2"
  eq "안내는 첫 호출에만 한 줄" "$(wc -l <"$TMP/n1" | tr -d ' ')/$(wc -l <"$TMP/n2" | tr -d ' ')" "1/0"
  eq "안내 문구" "$(cat "$TMP/n1")" "이번부터 마감 때 팀 저장소에 PR 을 올립니다(기본 반영 방식 pr). 이전 방식은 rd-workflow/config/workflow.json 의 team_publish.mode 를 manual 로 설정하십시오."
  cfg '{"team_publish": {}}'; _TP_NOTICED=""
  tp_config_present "$TMP/root"; eq "team_publish 키 있음 → rc 0" "$?" "0"
  tp_notice_default "$TMP/root" 2>"$TMP/n3"; eq "키가 있으면 안내 없음" "$(wc -c <"$TMP/n3" | tr -d ' ')" "0"
  cfg '{not json'; _TP_NOTICED=""
  tp_notice_default "$TMP/root" 2>"$TMP/n4"; eq "파싱 실패면 안내 없음" "$(wc -c <"$TMP/n4" | tr -d ' ')" "0"
  rm -f "$TMP/root/rd-workflow/config/workflow.json"
  tp_config_present "$TMP/root"; eq "설정 파일 없음 → rc 1" "$?" "1"
  eq "설정 파일 없어도 기본 mode" "$(tp_config "$TMP/root" "" mode)" "pr"
}
t_config_defaults

t_config_override() {
  mk_world
  cfg '{"team_publish": {"mode":"push","base":"develop","branch_prefix":"feat/","light":"merge","submodules":{"sub":{"mode":"manual","base":"rel"}}}}'
  eq "전역 mode" "$(tp_config "$TMP/root" "" mode)" "push"
  eq "submodule mode 덮어씀" "$(tp_config "$TMP/root" sub mode)" "manual"
  eq "submodule base 덮어씀" "$(tp_config "$TMP/root" sub base)" "rel"
  eq "덮어쓰지 않은 키는 전역" "$(tp_config "$TMP/root" sub branch_prefix)" "feat/"
  eq "다른 경로는 전역" "$(tp_config "$TMP/root" other mode)" "push"
  eq "light 전역" "$(tp_config "$TMP/root" "" light)" "merge"
}
t_config_override

t_config_invalid() {
  mk_world
  local rc
  cfg '{"team_publish": {"mode":"bogus"}}'
  tp_config "$TMP/root" "" mode >/dev/null 2>&1; rc=$?; eq "알 수 없는 mode → rc 2" "$rc" "2"
  cfg '{"team_publish": {"light":"x"}}'
  tp_config "$TMP/root" "" light >/dev/null 2>&1; rc=$?; eq "알 수 없는 light → rc 2" "$rc" "2"
  cfg '{"team_publish": {"submodules":{"sub":{"mode":"nope"}}}}'
  tp_config "$TMP/root" sub mode >/dev/null 2>&1; rc=$?; eq "submodule 의 잘못된 mode → rc 2" "$rc" "2"
  cfg '{not json'
  tp_config "$TMP/root" "" mode >/dev/null 2>&1; rc=$?; eq "파싱 실패 → rc 2" "$rc" "2"
  cfg '{"team_publish": {}}'
  tp_config "$TMP/root" "" nokey >/dev/null 2>&1; rc=$?; eq "알 수 없는 key → rc 2" "$rc" "2"
}
t_config_invalid

echo "== 대상 · 기록 =="

t_targets_changed_only() {
  mk_world
  printf 'm\n' >"$TMP/root/other"; G "$TMP/root" add -A; G "$TMP/root" commit -q -m other
  git -C "$TMP/root/sub" checkout -q "$NEWOID" 2>/dev/null
  G "$TMP/root" add sub; G "$TMP/root" commit -q -m "bump sub"
  local tip out old
  tip="$(git -C "$TMP/root" rev-parse HEAD)"; old="$(git -C "$TMP/root" rev-parse "$BASE:sub")"
  out="$(tp_targets "$TMP/root" "$BASE" "$tip")"
  eq "gitlink 만 path<TAB>old<TAB>new" "$out" "$(printf 'sub\t%s\t%s' "$old" "$NEWOID")"
  eq "바뀌지 않으면 출력 없음" "$(tp_targets "$TMP/root" "$tip" "$tip")" ""
  tp_targets "$TMP/root" "0000000000000000000000000000000000000001" "$tip" >/dev/null 2>&1
  eq "판정 불가 rc 2" "$?" "2"
}
t_targets_changed_only

# submodule ↔ 일반 파일·심볼릭 링크 형식 변경은 gitlink 가 아닌 쪽 OID(blob)를 0 으로 냅니다.
# 0 이 아니면 소비처(archive 게이트·rd pr open)가 blob 을 반영할 포인터로 보고 발행을 막습니다.
t_targets_type_change() {
  mk_world
  local old z f l
  old="$(git -C "$TMP/root" rev-parse "$BASE:sub")"; z="${old//?/0}"
  G "$TMP/root" rm -q --cached sub; mv "$TMP/root/sub" "$TMP/sub.away"
  printf 'replacement\n' >"$TMP/root/sub"; G "$TMP/root" add sub; G "$TMP/root" commit -q -m "sub to file"
  f="$(git -C "$TMP/root" rev-parse HEAD)"
  eq "submodule → 일반 파일: new 는 0" "$(tp_targets "$TMP/root" "$BASE" "$f")" "$(printf 'sub\t%s\t%s' "$old" "$z")"
  eq "일반 파일 → submodule: old 는 0" "$(tp_targets "$TMP/root" "$f" "$BASE")" "$(printf 'sub\t%s\t%s' "$z" "$old")"
  G "$TMP/root" rm -q sub; ln -s elsewhere "$TMP/root/sub"; G "$TMP/root" add sub; G "$TMP/root" commit -q -m "sub to link"
  l="$(git -C "$TMP/root" rev-parse HEAD)"
  eq "submodule → 심볼릭 링크: new 는 0" "$(tp_targets "$TMP/root" "$BASE" "$l")" "$(printf 'sub\t%s\t%s' "$old" "$z")"
  rm -rf "${TMP:?}/sub.away"
}
t_targets_type_change

# 일반 파일 경로의 개행과 .gitmodules 의 ignore=all 이 gitlink 변경을 가리지 않습니다. 가리면 no-fr 게시 게이트가
# 원격 검사를 건너뛰어 다른 체크아웃이 초기화할 수 없는 포인터를 발행합니다.
t_targets_newline_path_and_ignore_all() {
  mk_world
  local old tip b0
  old="$(git -C "$TMP/root" rev-parse "$BASE:sub")"
  printf 'n\n' >"$TMP/root/aaa"$'\n'"extra"
  git -C "$TMP/root/sub" checkout -q "$NEWOID" 2>/dev/null
  G "$TMP/root" add -A; G "$TMP/root" commit -q -m "newline path + bump sub"
  tip="$(git -C "$TMP/root" rev-parse HEAD)"
  eq "개행 경로와 함께 바뀐 gitlink 가 대상에 나옴" "$(tp_targets "$TMP/root" "$BASE" "$tip")" "$(printf 'sub\t%s\t%s' "$old" "$NEWOID")"
  git -C "$TMP/root" config -f .gitmodules submodule.sub.ignore all
  G "$TMP/root" add .gitmodules; G "$TMP/root" commit -q -m "ignore=all"
  b0="$(git -C "$TMP/root" rev-parse HEAD)"
  git -C "$TMP/root/sub" checkout -q "$old" 2>/dev/null
  G "$TMP/root" add -f sub; G "$TMP/root" commit -q -m "sub back (ignore=all)"
  tip="$(git -C "$TMP/root" rev-parse HEAD)"
  eq ".gitmodules ignore=all 인 gitlink 변경이 대상에 나옴" "$(tp_targets "$TMP/root" "$b0" "$tip")" "$(printf 'sub\t%s\t%s' "$NEWOID" "$old")"
}
t_targets_newline_path_and_ignore_all

echo "== 반영 대상 기준점 =="

# 세계 + submodule `other`(같은 팀 저장소). main 이 other 를, fr/x 가 sub 를 NEWOID 로 바꾸고 fr/x 가 main 을 병합합니다.
# M0 = 분기점, M1 = main 의 other 변경, TIP = fr/x 의 main 병합 커밋. 작업 트리의 workflow.json 은 커밋하지 않습니다.
LC=rd-workflow-workspace/.lifecycle
put() { mkdir -p "$(dirname "$TMP/root/$1")"; printf '%s\n' "$2" >"$TMP/root/$1"; G "$TMP/root" add -f "$1"; }
mk_world_other() {
  mk_world
  G "$TMP/root" submodule add -q "$TMP/team.git" other 2>/dev/null
  git -C "$TMP/root/other" checkout -q "$(git -C "$TMP/root" rev-parse "$BASE:sub")" 2>/dev/null
  G "$TMP/root" add other; G "$TMP/root" commit -q -m "add other"
  M0="$(git -C "$TMP/root" rev-parse HEAD)"
  G "$TMP/root" checkout -q -b fr/x
  git -C "$TMP/root/sub" checkout -q "$NEWOID" 2>/dev/null
  put "$LC/task-state" "$(printf 'fr-branch=fr/x\nbase-commit=%s' "$M0")"
  G "$TMP/root" add sub; G "$TMP/root" commit -q -m "bump sub"
  G "$TMP/root" checkout -q main 2>/dev/null
  git -C "$TMP/root/other" checkout -q "$NEWOID" 2>/dev/null
  G "$TMP/root" add other; G "$TMP/root" commit -q -m "bump other"
  M1="$(git -C "$TMP/root" rev-parse HEAD)"
  G "$TMP/root" checkout -q fr/x 2>/dev/null
  G "$TMP/root" merge -q --no-edit main >/dev/null 2>&1
  TIP="$(git -C "$TMP/root" rev-parse HEAD)"
}
# mk_world_other 는 한 번만 만들고(약 2초) 케이스마다 사본으로 복원합니다. submodule 의 gitdir 은 상대 경로라 사본에서도 유지됩니다.
# 이 사본은 다음 mk_world 전(team.git 을 다시 만들기 전)까지만 씁니다.
mk_world_other
rm -rf "${TMP:?}/root.tpl"; cp -R "$TMP/root" "$TMP/root.tpl"
use_tpl() { rm -rf "${TMP:?}/root"; cp -R "$TMP/root.tpl" "$TMP/root"; }
# tb <tip> <fr-branch> — OUT(stdout)·ERR(stderr 파일 본문)·RC
tb() { OUT="$(tp_target_base "$TMP/root" "$1" "$2" 2>"$TMP/tb.err")"; RC=$?; ERR="$(cat "$TMP/tb.err")"; }
seal() { put "$LC/review-seals/$1.seal" "$(printf 'schema=1\nsession-id=%s\n%shead=%s' "$1" "${2:+review-base=$2
}" "$(git -C "$TMP/root" rev-parse HEAD)")"; }

t_target_base_fr_merge() {
  use_tpl
  tb "$TIP" fr/x
  eq "fr main 병합 뒤 기준점은 merge-base(M1)" "$RC/$OUT" "0/$M1"
  eq "AC3 main 병합 뒤 대상은 sub 만" "$(tp_targets "$TMP/root" "$OUT" "$TIP" | cut -f1)" "sub"
  # AC9: tip 에는 default_branch 가 없고 작업 트리 설정에만 nosuch 가 있어도 결과가 같습니다.
  cfg '{"default_branch": "nosuch"}'
  tb "$TIP" fr/x
  eq "AC9 작업 트리 default_branch 를 읽지 않음" "$RC/$OUT" "0/$M1"
  rm -f "$TMP/root/rd-workflow/config/workflow.json"
}
t_target_base_fr_merge

t_target_base_marker() {
  use_tpl
  local tip2
  put "$LC/task-state" "$(printf 'fr-branch=fr/x\nbase-commit=%s\nreview-session=S1' "$M0")"
  seal S1 "$M0"; G "$TMP/root" commit -q -m "seal S1"
  tip2="$(git -C "$TMP/root" rev-parse HEAD)"
  tb "$tip2" fr/x
  eq "AC3 마커 review-base 가 merge-base 보다 앞섬" "$RC/$OUT" "0/$M0"
  G "$TMP/root" checkout -q main 2>/dev/null; G "$TMP/root" merge -q --no-ff --no-edit fr/x >/dev/null 2>&1
  tb "$(git -C "$TMP/root" rev-parse HEAD)" fr/x
  eq "AC3 기본 브랜치 병합 뒤에도 마커 기준점" "$RC/$OUT" "0/$M0"
}
t_target_base_marker

# seal 뒤 다른 submodule(other) 포인터를 바꾼 main 을 병합해도 대상 경로는 리뷰한 범위(기준점..마커 head)의 sub 만입니다.
# 포인터 값(new)은 tip 에서 읽습니다.
t_targets_reviewed_range() {
  use_tpl
  local tip rh
  G "$TMP/root" checkout -q -B fr/y "${TIP}^1" 2>/dev/null
  put "$LC/task-state" "$(printf 'fr-branch=fr/y\nbase-commit=%s\nreview-session=S6' "$M0")"
  seal S6 "$M0"; G "$TMP/root" commit -q -m "seal S6"
  G "$TMP/root" merge -q --no-edit main >/dev/null 2>&1
  tip="$(git -C "$TMP/root" rev-parse HEAD)"
  [[ "$(git -C "$TMP/root" rev-parse "$tip:other")" == "$NEWOID" ]] || { fail "준비 실패: F1 병합 뒤 other 가 바뀌지 않음"; return; }
  tb "$tip" fr/y
  rh="$(tp_reviewed_head "$TMP/root" "$tip")"
  eq "seal 뒤 main 병합 — 대상은 리뷰한 sub 만, new 는 tip 포인터" "$(tp_targets "$TMP/root" "$OUT" "$tip" "$rh" | cut -f1,3)" "$(printf 'sub\t%s' "$NEWOID")"
}
t_targets_reviewed_range

# 리뷰한 끝 뒤에 표준 git submodule add 로 탭이 든 경로를 더해도 리뷰한 범위의 sub 는 대상으로 남습니다.
# 없으면 새는 실수: 범위 밖 경로의 표현 검사가 정상 대상까지 rc 2 로 막아 rd pr open·check·archive 가 판정 불가가 됩니다.
t_targets_out_of_range_tab_path() {
  use_tpl
  local tip rh out rc p
  G "$TMP/root" checkout -q -B fr/z "${TIP}^1" 2>/dev/null
  put "$LC/task-state" "$(printf 'fr-branch=fr/z\nbase-commit=%s\nreview-session=S7' "$M0")"
  seal S7 "$M0"; G "$TMP/root" commit -q -m "seal S7"
  p="$(printf 'z\tother')"
  G "$TMP/root" submodule add -q "$TMP/team.git" "$p" >/dev/null 2>&1
  G "$TMP/root" commit -q -m "add tab path"
  tip="$(git -C "$TMP/root" rev-parse HEAD)"
  [[ "$(git -C "$TMP/root" ls-tree -z "$tip" -- "$p" | cut -c1-6)" == 160000 ]] || { fail "준비 실패: 탭 경로 gitlink 가 없음"; return; }
  rh="$(tp_reviewed_head "$TMP/root" "$tip")"
  out="$(tp_targets "$TMP/root" "$M0" "$tip" "$rh" 2>"$TMP/tt.err")"; rc=$?
  eq "리뷰한 끝 뒤 탭 경로 추가 — rc 0, 대상은 sub, 원인 줄 없음" "$rc|$(printf '%s' "$out" | cut -f1)|$(cat "$TMP/tt.err")" "0|sub|"
}
t_targets_out_of_range_tab_path

t_target_base_old_marker() {
  use_tpl
  put "$LC/task-state" "$(printf 'fr-branch=fr/x\nbase-commit=%s\nreview-session=S2' "$M0")"
  seal S2 ""; G "$TMP/root" commit -q -m "old seal"
  tb "$(git -C "$TMP/root" rev-parse HEAD)" fr/x
  eq "AC3 옛 마커(fr) → merge-base" "$RC/$OUT" "0/$M1"
  eq "AC3 옛 마커(fr) 경고 한 줄" "$ERR" "tp_target_base: seal 마커 S2 에 리뷰 기준점이 없어 종전 기준(merge-base)으로 판정합니다"
  G "$TMP/root" checkout -q main 2>/dev/null
  put "$LC/task-state" "$(printf 'fr-branch=null\nbase-commit=%s\nreview-session=S3' "$M0")"
  seal S3 ""; G "$TMP/root" commit -q -m "old seal no-fr"
  tb "$(git -C "$TMP/root" rev-parse HEAD)" null
  eq "AC3 옛 마커(no-fr) → base-commit" "$RC/$OUT" "0/$M0"
  eq "AC3 옛 마커(no-fr) 경고 한 줄" "$ERR" "tp_target_base: seal 마커 S3 에 리뷰 기준점이 없어 종전 기준(base-commit)으로 판정합니다"
}
t_target_base_old_marker

# 아래 두 케이스는 other·병합이 필요 없어 mk_world 만 씁니다(기준 커밋은 BASE).
t_target_base_bad_recorded() {
  mk_world
  local side
  side="$(G "$TMP/root" commit-tree -p "$BASE" -m side "$BASE^{tree}")"
  put "$LC/task-state" "$(printf 'fr-branch=fr/x\nbase-commit=%s\nreview-session=S4' "$BASE")"
  seal S4 "$side"; G "$TMP/root" commit -q -m "seal side"
  tb "$(git -C "$TMP/root" rev-parse HEAD)" fr/x
  eq "AC3 조상 아닌 기록 기준점 → rc 2, stdout 비어 있음" "$RC/$OUT" "2/"
  local k
  for k in "쓸 수 없습니다" "prepare_review_pipeline.sh diff --base" "rd review seal <새 세션 경로>" "커밋한 뒤 다시 실행"; do
    eq "AC3 기록 기준점 안내: $k" "$(printf '%s' "$ERR" | grep -cF -- "$k")" "1"
  done
}
t_target_base_bad_recorded

t_target_base_nofr_session() {
  mk_world
  put "$LC/task-state" "$(printf 'fr-branch=null\nbase-commit=null\nreview-session=S5')"
  seal S5 ""
  put "rd-workflow-workspace/handoffs/review_pipeline/S5/SESSION.md" "$(printf '# S\n\n## Branch Context\n\n- review-base-oid: %s' "$BASE")"
  G "$TMP/root" commit -q -m "seal S5"
  tb "$(git -C "$TMP/root" rev-parse HEAD)" null
  eq "AC4 no-fr 기준점은 SESSION.md review-base-oid" "$RC/$OUT" "0/$BASE"
  G "$TMP/root" rm -q -r "$LC/review-seals" rd-workflow-workspace/handoffs; G "$TMP/root" commit -q -m "drop"
  tb "$(git -C "$TMP/root" rev-parse HEAD)" null
  eq "AC4 기준점 없음(no-fr, base-commit=null) → rc 2" "$RC/$OUT" "2/"
}
t_target_base_nofr_session

t_record_upsert_replaces() {
  mk_world
  local f="$TMP/root/$RD_TEAM_PR_RECORD" o1 o2="2222222222222222222222222222222222222222"
  o1="1111111111111111111111111111111111111111"
  tp_record_upsert "$TMP/root" sub R br "" https://x/pr/1 "$o1" open "" ""
  tp_record_upsert "$TMP/root" lib R2 br2 main https://x/pr/2 "$o1" open "" ""
  tp_record_upsert "$TMP/root" sub R br main https://x/pr/1 "$o1" merged "$o2" 3
  eq "헤더 한 줄" "$(head -1 "$f")" "$(printf 'path\trepo\tbranch\tbase\turl\thead-oid\tstate\tmerged-oid\tcommits')"
  eq "한 path 에 한 줄" "$(grep -c '^sub	' "$f")" "1"
  eq "총 줄 수(헤더+2)" "$(wc -l <"$f" | tr -d ' ')" "3"
  eq "state 가 바뀜" "$(tp_record_get "$TMP/root" sub state)" "merged"
  eq "merged-oid" "$(tp_record_get "$TMP/root" sub merged-oid)" "$o2"
  eq "commits" "$(tp_record_get "$TMP/root" sub commits)" "3"
  eq "다른 path 는 그대로" "$(tp_record_get "$TMP/root" lib state)" "open"
  eq "빈 칸은 빈 값" "$(tp_record_get "$TMP/root" lib merged-oid)" ""
  tp_record_get "$TMP/root" none state >/dev/null 2>&1; eq "없는 path → rc 1" "$?" "1"
  tp_record_get "$TMP/root" sub bogus >/dev/null 2>&1; eq "없는 field → rc 2" "$?" "2"
  tp_record_upsert "$TMP/root" sub R br main "u	x" "$o1" open "" "" 2>/dev/null; eq "탭이 든 값 거부 rc 2" "$?" "2"
  rm -f "$f"; tp_record_get "$TMP/root" sub state >/dev/null 2>&1; eq "파일 없음 → rc 1" "$?" "1"
}
t_record_upsert_replaces

t_preserved_head_mismatch() {
  local a="1111111111111111111111111111111111111111" b="2222222222222222222222222222222222222222" out rc
  out="$(tp_preserved "$TMP" "$b" "$a" "$b" 1)"; rc=$?
  eq "head 가 다르면 rc 1" "$rc" "1"
  eq "head 가 다르면 head-mismatch" "$out" "head-mismatch"
  out="$(tp_preserved "$TMP/nonexistent" "$b" "$a" "$a" 1)"; rc=$?
  eq "head 가 같으면 rd_team_pr_preserved 로 넘김(판정 불가 rc 2)" "$rc/$out" "2/objects-missing"
}
t_preserved_head_mismatch

echo "== light-check =="

lc() { OUT="$(tp_light_check "$TMP/root" "$BASE" 2>&1)"; RC=$?; }

t_light_check_gitlink() {
  mk_world; cfg '{"team_publish": {"mode":"pr","light":"pr"}}'
  git -C "$TMP/root/sub" checkout -q "$NEWOID" 2>/dev/null; G "$TMP/root" add sub
  lc; eq "gitlink 변경 → rc 3" "$RC" "3"
  eq "상향 문구" "$OUT" "standard 로 상향 — sub (반영 방식 pr, team_publish.light=pr)"
}
t_light_check_gitlink
t_light_check_inner_commit() {
  mk_world; cfg '{"team_publish": {"mode":"pr","light":"pr"}}'
  printf 'z\n' >"$TMP/root/sub/g"; G "$TMP/root/sub" add -A; G "$TMP/root/sub" commit -q -m inner
  lc; eq "안쪽 커밋(상위 미반영) → rc 3" "$RC" "3"
}
t_light_check_inner_commit
t_light_check_inner_dirty() {
  mk_world; cfg '{"team_publish": {"mode":"pr","light":"pr"}}'
  printf 'z\n' >"$TMP/root/sub/untracked"
  lc; eq "안쪽 untracked 만 → rc 3" "$RC" "3"
}
t_light_check_inner_dirty
t_light_check_merge() {
  mk_world; cfg '{"team_publish": {"mode":"pr","light":"merge"}}'
  printf 'z\n' >"$TMP/root/sub/untracked"
  lc; eq "light=merge → rc 0" "$RC" "0"
  eq "light 유지 문구" "$OUT" "light 유지 — team_publish.light=merge"
}
t_light_check_merge
t_light_check_manual_only() {
  mk_world; cfg '{"team_publish": {"mode":"pr","light":"pr","submodules":{"sub":{"mode":"manual"}}}}'
  printf 'z\n' >"$TMP/root/sub/untracked"
  lc; eq "manual submodule 안쪽 변경만 → rc 0" "$RC" "0"
  eq "반영 대상 없음" "$OUT" "반영 대상 없음"
  mk_world; cfg '{"team_publish": {}}'
  lc; eq "바뀐 것 없음 → 반영 대상 없음" "$OUT/$RC" "반영 대상 없음/0"
}
t_light_check_manual_only

echo "== 승인 =="

t_approval_required() {
  mk_world
  cfg '{"publish_approval":"user"}'
  tasks_index_upsert s1 launch=ok caller-id=wX:p1 >/dev/null
  tp_approval_required "$TMP/root" s1 2>/dev/null; eq "user → 승인 필요(rc 0)" "$?" "0"
  cfg '{"publish_approval":"caller"}'
  tp_approval_required "$TMP/root" s1 2>/dev/null; eq "caller + caller-id + launch=ok → 불필요(rc 1)" "$?" "1"
  tasks_index_upsert s2 launch=ok >/dev/null
  tp_approval_required "$TMP/root" s2 2>/dev/null; eq "caller-id 없음 → 승인 필요(rc 0)" "$?" "0"
  tasks_index_upsert s3 caller-id=wX:p2 launch=launching >/dev/null
  tp_approval_required "$TMP/root" s3 2>/dev/null; eq "launch != ok → 승인 필요(rc 0)" "$?" "0"
  rm -f "$TMP/root/rd-workflow/config/workflow.json"
  tp_approval_required "$TMP/root" s1 2>/dev/null; eq "설정 파일 없음은 caller → 불필요(rc 1)" "$?" "1"
  cfg '{"publish_approval":"weird"}'
  tp_approval_required "$TMP/root" s1 2>/dev/null; eq "허용 밖 값은 user → 필요(rc 0)" "$?" "0"
}
t_approval_required

# t_approval_auto — tp_approval_required 의 판정(publish-auto-defect-record spec D1·D4). 판정은 rd_publish_approval_mode
# 한 곳이라 복사본 대조 대신 모드·호출 세션별 결과를 직접 단언한다. rc 0 = 사용자 승인 필요.
# 없으면 새는 실수: auto 에서 pr 반영을 여전히 묻거나, 작업 쪽에만 넣은 auto 로 팀 PR 을 묻지 않고 올립니다.
ap() { tp_approval_required "$TMP/root" "$1" 2>/dev/null; echo $?; }
t_approval_auto() {
  mk_world
  tasks_index_upsert pp launch=ok caller-id=wX:p1 >/dev/null
  tasks_index_upsert pn launch=ok >/dev/null
  cfg '{"publish_approval":"user"}'; eq "user → 승인 필요(호출 세션 있음)" "$(ap pp)" "0"
  cfg '{"publish_approval":"caller"}'; eq "caller·호출 세션 있음 → 불필요" "$(ap pp)" "1"; eq "caller·호출 세션 없음 → 필요" "$(ap pn)" "0"
  cfg '{"x":1}'; eq "키 없음(caller)·호출 세션 없음 → 필요" "$(ap pn)" "0"
  cfg '{"publish_approval":"weird"}'; eq "허용 밖 값(user) → 필요" "$(ap pp)" "0"
  # 있는 파일의 빈 내용은 「파일 없음」(caller)이 아니라 파싱 실패(user)다 — caller 면 호출 세션이 있을 때 묻지 않습니다.
  printf '  \n' >"$TMP/root/rd-workflow/config/workflow.json"; eq "빈 설정 파일(파싱 실패 → user)·호출 세션 있음 → 필요" "$(ap pp)" "0"
  cfg '{"publish_approval":"auto"}'
  eq "auto 가 작업 쪽에만 있음(기본 브랜치 커밋에 없음) → 필요" "$(ap pn)" "0"
  G "$TMP/root" add -A; G "$TMP/root" commit -q -m auto
  # 로컬 전용·기본 브랜치에서 한 작업(no-fr): 승인 기준이 곧 작업 커밋이라 독립된 사전 승인이 아니다 → 팀 PR 은 승인 필요.
  eq "로컬 전용·기본 브랜치 작업의 auto·호출 세션 없음 → 필요" "$(ap pn)" "0"
  eq "로컬 전용·기본 브랜치 작업의 auto·호출 세션 있음 → 필요" "$(ap pp)" "0"
  # 로컬 전용·fr 작업: 기준(로컬 기본 브랜치 끝)은 작업 커밋과 별개다 → 불필요.
  G "$TMP/root" worktree add -q -b fr/la "$TMP/wtla" main
  eq "로컬 전용·fr 작업, 기본 브랜치에 auto → 불필요" "$(tp_approval_required "$TMP/wtla" pn 2>/dev/null; echo $?)" "1"
  G "$TMP/root" worktree remove --force "$TMP/wtla"; G "$TMP/root" branch -q -D fr/la
  # 원격 모드: 로컬 추적 ref 는 auto 로 낡았고 원격 끝은 user → --fetch 로 받은 원격 기준이라 승인 필요(spec D4).
  git init -q --bare -b main "$TMP/up.git"
  G "$TMP/root" remote add origin "$TMP/up.git"; G "$TMP/root" push -q origin main
  G "$TMP/root" fetch -q origin
  eq "원격 모드·origin/main 도 auto → 불필요" "$(ap pn)" "1"
  # 원격 확인이 Ctrl-C 로 끊기면(130) 승인 요청으로 바꾸지 않고 멈춥니다.
  local cut
  for cut in "fetch -q origin main" "ls-remote origin"; do
    eq "원격 확인($cut) 도중 Ctrl-C → 멈춤" "$( ( git() { [[ "$*" != *"$cut"* ]] || return 130; command git "$@"; }; rd_int_rc() { exit "$1"; }; ap pn ) )" ""
  done
  # 작업이 default_branch 를 바꿔 auto 가 있는 다른 원격 브랜치를 승인 출처로 고르면 쓰지 않는다(spec D0·D1).
  G "$TMP/root" push -q origin main:main2
  cfg '{"publish_approval":"auto","default_branch":"main2"}'
  eq "작업이 default_branch 를 바꿈(auto 인 main2 를 고름)·호출 세션 있음 → 승인 필요" "$(ap pp)" "0"
  cfg '{"publish_approval":"auto"}'
  # main2 가 자기 이름을 default_branch 로 둔 auto 정책이면 작업 값과 main2 의 값이 같아진다 — 작업과 독립된 기본 체크아웃의
  # 값으로 막는다. 작업 worktree 에서 판정한다(기본 체크아웃은 $TMP/root).
  G "$TMP/root" checkout -q -b m2src
  cfg '{"publish_approval":"auto","default_branch":"main2"}'; G "$TMP/root" commit -qam m2
  G "$TMP/root" push -q -f origin m2src:main2; G "$TMP/root" checkout -q main
  G "$TMP/root" worktree add -q -b fr/m2 "$TMP/wtm2" main
  printf '{"publish_approval":"auto","default_branch":"main2"}\n' >"$TMP/wtm2/rd-workflow/config/workflow.json"
  eq "작업이 자기 이름 default_branch 의 auto 브랜치(main2)로 바꿈 → 기본 체크아웃 값과 달라 user" \
    "$(project_root="$TMP/wtm2" rd_publish_approval_mode "$TMP/wtm2" --approval --fetch 2>/dev/null)" "user"
  G "$TMP/root" worktree remove --force "$TMP/wtm2"; G "$TMP/root" branch -q -D fr/m2 m2src
  git clone -q "$TMP/up.git" "$TMP/upwc" 2>/dev/null
  printf '{"publish_approval":"user"}\n' >"$TMP/upwc/rd-workflow/config/workflow.json"
  G "$TMP/upwc" -c user.name=t -c user.email=t@t commit -qam user; G "$TMP/upwc" push -q origin main
  eq "준비: 로컬 추적 ref 는 아직 auto" "$(git -C "$TMP/root" show refs/remotes/origin/main:rd-workflow/config/workflow.json | tr -d '\n')" '{"publish_approval":"auto"}'
  eq "로컬 추적 ref 는 auto·원격 끝은 user → 승인 필요(--fetch)" "$(ap pn)" "0"
  # 원격을 확인하지 못하면 caller 로 떨어뜨리지 않는다 — caller 는 호출 세션이 있으면 승인을 건너뜁니다(spec D4).
  G "$TMP/root" remote set-url origin "$TMP/gone.git"
  eq "원격 확인 실패·호출 세션 있음 → 승인 필요" "$(ap pp)" "0"
  rm -rf "${TMP:?}/up.git" "${TMP:?}/upwc"
}
t_approval_auto

echo "== gh =="

setup_fake_gh() {
  mkdir -p "$TMP/fakebin"
  cat >"$TMP/fakebin/gh" <<'FAKE'
#!/usr/bin/env bash
case "${FAKE_GH_MODE:-ok}" in
  hang) sleep 30 ;;
  fail) printf '%s\n' "${FAKE_GH_ERR:-boom}" "second line" >&2; exit 1 ;;
  *)    cat "$FAKE_GH_JSON" ;;
esac
FAKE
  chmod +x "$TMP/fakebin/gh"
}
setup_fake_gh

st() { OUT="$(PATH="$TMP/fakebin:$PATH" RD_PR_CHECK_TIMEOUT="${TO:-300}" tp_pr_state https://example.invalid/o/r/pull/1)"; RC=$?; }
mkjson() { printf '%s\n' "$1" >"$TMP/pr.json"; export FAKE_GH_JSON="$TMP/pr.json"; }

t_pr_state_parse() {
  local o="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" h="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  export FAKE_GH_MODE=ok
  mkjson '{"state":"MERGED","mergeCommit":{"oid":"'$o'"},"reviewDecision":"APPROVED","headRefOid":"'$h'","commits":[{"oid":"1"},{"oid":"2"}],"latestReviews":[]}'
  st; eq "MERGED" "$OUT" "$(printf 'MERGED\t%s\t%s\t2\t' "$o" "$h")"
  mkjson '{"state":"OPEN","mergeCommit":null,"reviewDecision":"CHANGES_REQUESTED","headRefOid":"'$h'","commits":[{"oid":"1"}],"latestReviews":[{"author":{"login":"ann"},"body":"고쳐 주세요\n둘째 줄","state":"CHANGES_REQUESTED","submittedAt":"2026-11-01T00:00:00Z"},{"author":{"login":"bob"},"body":"nit","state":"COMMENTED","submittedAt":"2026-11-02T00:00:00Z"},{"author":{"login":"cy"},"body":"","state":"COMMENTED","submittedAt":"2026-11-03T00:00:00Z"},{"author":{"login":"di"},"body":"old","state":"COMMENTED","submittedAt":"2026-10-01T00:00:00Z"}]}'
  st
  eq "CHANGES_REQUESTED 판정·빈 merge" "$(printf '%s' "$OUT" | cut -f1,2,3,4)" "$(printf 'CHANGES_REQUESTED\t\t%s\t1' "$h")"
  eq "요약 최근 3건, 첫 줄만" "$(printf '%s' "$OUT" | cut -f5)" "cy: (본문 없음) / bob: nit / ann: 고쳐 주세요"
  mkjson '{"state":"CLOSED","mergeCommit":null,"reviewDecision":"","headRefOid":"'$h'","commits":[],"latestReviews":[]}'
  st; eq "CLOSED" "$(printf '%s' "$OUT" | cut -f1,3,4)" "$(printf 'CLOSED\t%s\t0' "$h")"
  mkjson '{"state":"OPEN","mergeCommit":null,"reviewDecision":"REVIEW_REQUIRED","headRefOid":"'$h'","commits":[{"oid":"1"}],"latestReviews":[]}'
  st; eq "OPEN" "$(printf '%s' "$OUT" | cut -f1)" "OPEN"
  export FAKE_GH_MODE=fail FAKE_GH_ERR="HTTP 502 bad gateway"
  st; eq "gh 실패 → ERROR + 오류 첫 줄" "$(printf '%s' "$OUT" | cut -f1,5)" "$(printf 'ERROR\tHTTP 502 bad gateway')"
  mkjson 'not json'; export FAKE_GH_MODE=ok
  st; eq "해석 불가 → ERROR" "$(printf '%s' "$OUT" | cut -f1)" "ERROR"
  export FAKE_GH_MODE=hang
  TO=1 st; eq "시간 초과 → ERROR" "$(printf '%s' "$OUT" | cut -f1)" "ERROR"
  eq "시간 초과 요약에 시간 초과" "$(printf '%s' "$OUT" | cut -f5 | grep -c '시간 초과')" "1"
  unset FAKE_GH_MODE
  PATH="/usr/bin:/bin" tp_gh 5 pr view x >/dev/null 2>&1; eq "gh 없음 rc 127" "$?" "127"
}
t_pr_state_parse

# pids_gone <초> <pid 또는 -그룹>... — 모두 끝날 때까지 기다립니다(상한 안에 끝나면 rc 0). 회수를 보는 사례는 남으면 안 되는 프로세스를
#   이 상한보다 오래 살게 띄웁니다. 그래야 회수가 늦은 기계는 통과하고, 회수하지 않는 구현은 스스로 끝난 것과 섞이지 않고 잡힙니다.
pids_gone() {
  local end=$((SECONDS + $1)) p left; shift
  while :; do
    left=0; for p in "$@"; do ! kill -0 -- "$p" 2>/dev/null || left=1; done
    [[ "$left" == 1 ]] || return 0
    [[ "$SECONDS" -lt "$end" ]] || return 1
    sleep 0.1
  done
}

# 원격 대역이 띄우는 전송 하위 프로세스의 수명(약 600초). 소수부가 실행마다 달라, 명령줄만 보고도 이 실행의 대역인지 가립니다.
LAG_SLEEP="600.$(printf '%05d%05d' "$(( $$ % 100000 ))" "$RANDOM")"
# kill_lag_child <pid>: 남은 전송 하위 프로세스를 끝냅니다. 그 번호를 새로 받은 다른 프로세스면 보내지 않습니다. 비교를 돌린 그룹에
#   남은 상한 감시·타이머(길어야 600초)는 스스로 끝나고 다른 그룹과 구별할 수 없어 신호를 보내지 않습니다.
kill_lag_child() { [[ "$(ps -o command= -p "$1" 2>/dev/null)" != "sleep $LAG_SLEEP" ]] || kill -KILL "$1" 2>/dev/null; }

# 시한 안에 끝난 _rd_run_limited 는 감시 sleep 을 남기지 않습니다. 남으면 호출부 프로세스 그룹이 시한(여기 120초)까지
# 비지 않아, 큐 발행이 archive 출력 기다리기 상한(30초)까지 멈춥니다. 호출을 자기 그룹으로 띄워 반환 뒤 그룹이 비는지 봅니다.
# TERM 을 무시하는 호출 셸(`trap '' TERM`)에서도 정상 종료가 시한까지 지연되지 않아야 합니다.
t_run_limited_no_leftover() {
  local mode p alive t0 el
  for mode in normal ignore-term; do
    alive=1; t0=$SECONDS
    set -m
    bash -c '[[ "$2" == ignore-term ]] && trap "" TERM; source "$1"; _rd_run_limited 120 /dev/null true >/dev/null' \
      _ "$SCRIPT_DIR/../_submodule_common.sh" "$mode" &
    p=$!
    set +m
    wait "$p"
    el=$((SECONDS - t0))
    pids_gone 60 "-$p" && alive=0
    eq "_rd_run_limited 정상 종료 뒤 프로세스 그룹이 빔 ($mode)" "$alive" "0"
    eq "_rd_run_limited 정상 종료가 시한을 기다리지 않음 ($mode)" "$([[ "$el" -lt 60 ]] && echo yes || echo "no ${el}초")" "yes"
    # 남은 감시(최대 120초)는 스스로 끝나므로 신호를 보내지 않습니다. 그 그룹 번호를 새로 받은 다른 프로세스와 구별할 수 없습니다.
  done
}
t_run_limited_no_leftover

# 정상 종료 뒤 실제 감시 sleep 이 남지 않습니다. 감시는 자기 프로세스 그룹에 있어 위 사례(호출 셸 그룹 확인)로는 보이지 않습니다.
#   명령이 감시의 `sleep 4271` 을 pgrep 으로 찾아 PID 를 남기고, 반환 뒤 그 PID 가 죽었는지 봅니다(옛 test_publish_queue.sh G4b(1)).
#   같은 머신의 다른 검증이 띄운 `sleep 4271` 을 잡지 않게, 실행기 셸($PPID)의 자식(감시 서브셸) 아래 sleep 만 찾고
#   정확히 1개일 때만 기록합니다. 그 밖이면 명령이 rc 1 로 끝나 첫 단언이 FAIL 합니다.
#   정상 종료 경로가 더 기다리지 않는지는 벽시계가 아니라 실행기가 부른 sleep 의 기록(감시의 4271 하나뿐)으로 봅니다.
#   pgrep 이 프로세스 목록을 얻지 못하는 환경(macOS 기본 PATH 의 「Cannot get process list」)에서는 건너뛰고 표식을 냅니다.
t_run_limited_watchdog_reaped() {
  local wf="$TMP/rlwd.pid" sl="$TMP/rlwd.sleeps" res
  if ! pgrep -f . >/dev/null 2>&1; then
    printf 'env-skip: test_team_publish_common t_run_limited_watchdog_reaped — pgrep 으로 프로세스 목록을 얻을 수 없는 환경(감시 sleep 관측 불가)\n' >&2
    return 0
  fi
  res="$(bash -c 'source "$1"; sl="$3"; rc=0
    sleep() { echo "$1" >>"$sl"; command sleep "$@"; }
    _rd_run_limited 4271 /dev/null bash -c '"'"'f="$1"; t0=$SECONDS
      while :; do
        p=""; for w in $(pgrep -P "$PPID"); do [[ "$w" == "$$" ]] || p="$p $(pgrep -P "$w" -x sleep)"; done
        set -- $p; [[ $# -eq 0 ]] || break
        [[ $((SECONDS - t0)) -lt 120 ]] || exit 1; sleep 0.05
      done
      [[ $# -eq 1 ]] || exit 1; echo "$1" > "$f"'"'"' _ "$2" >/dev/null || rc=$?
    printf "rc=%s\n" "$rc"' _ "$SCRIPT_DIR/../_submodule_common.sh" "$wf" "$sl" 2>/dev/null)"
  eq "_rd_run_limited 감시 sleep 관측 뒤 정상 종료 → rc 0, 더 기다리지 않음" "$res sleep=$(tr '\n' ' ' <"$sl")" "rc=0 sleep=4271 "
  eq "_rd_run_limited 정상 종료 뒤 감시 sleep 이 남지 않음" \
    "$([[ -s "$wf" ]] && pids_gone 60 "$(cat "$wf")" && echo yes || echo "no pid=$(cat "$wf" 2>/dev/null)")" "yes"
}
t_run_limited_watchdog_reaped

# 시간 초과: 부모는 TERM 으로 끝나고 자식만 TERM 을 무시해도 그룹 KILL 로 rc 124 로 돌아오고 둘 다 남지 않습니다.
#   상한 시계(`sleep 1`)는 가짜 명령이 pid 두 개를 남긴 뒤에 시작하게 합니다. 부하가 크면 가짜 명령이
#   뜨기 전에 상한이 먼저 끝나 pid 가 비기 때문입니다. 기다리는 횟수는 끝이 있어, 명령이 끝내 뜨지 않으면 pid 단언이 실패합니다.
#   「상한 + 4초」 는 벽시계가 아니라 실행기가 요청한 sleep 의 합(상한 1 + 유예 2 + 0.1초씩 최대 20번)으로 봅니다. 벽시계는 120초를 사는
#   자식이 스스로 끝나기를 기다리지 않았는지(60초 미만)와 유예 2초를 줬는지(상한 1 을 더해 3초 이상)만 가립니다. 합의 하한은 두지 않습니다 —
#   부하가 크면 0.1초 잠이 길어져 20번을 채우기 전에 실행기가 벽시계로 유예를 끝내므로 합이 3 보다 작아집니다.
#   호출부 stderr 는 비어 있어야 합니다(옛 rd_run_limited 의 `wait 2>/dev/null` 을 합치며 들였습니다).
#   (옛 test_publish_queue.sh G4b(2). _merge_precheck.sh 의 실행기를 _rd_run_limited 로 합치며 옮겼습니다.)
t_run_limited_timeout() {
  local pp="$TMP/rlto.ppid" cp="$TMP/rlto.cpid" ef="$TMP/rlto.err" sf="$TMP/rlto.start" sl="$TMP/rlto.sleeps" res el req
  res="$(bash -c 'source "$1"; cp="$3" sf="$4" sl="$5"; rc=0
    sleep() {
      local i=0
      echo "$1" >>"$sl"
      if [[ "$1" == 1 ]]; then
        while [[ ! -s "$cp" && "$i" -lt 1200 ]]; do command sleep 0.1; i=$((i + 1)); done
        date +%s > "$sf"
      fi
      command sleep "$@"
    }
    _rd_run_limited 1 /dev/null bash -c '"'"'echo $$ > "$1"; (trap "" TERM; exec sleep 120) & echo $! > "$2"; wait'"'"' _ "$2" "$3" >/dev/null || rc=$?
    printf "rc=%s el=%s\n" "$rc" "$(($(date +%s) - $(cat "$sf")))"' _ "$SCRIPT_DIR/../_submodule_common.sh" "$pp" "$cp" "$sf" "$sl" 2>"$ef")"
  el="${res##*el=}"; req="$(awk '{t += $1} END {print (t <= 5.01) ? "ok" : t}' "$sl")"
  eq "_rd_run_limited TERM 무시 자식 → rc 124, 유예 2초, 기다림 요청 5초 안" "$([[ "$res" == "rc=124 el="* && "$el" -ge 3 && "$el" -lt 60 && "$req" == ok ]] && echo yes || echo "no $res sleep 합=$req")" "yes"
  eq "_rd_run_limited 시간 초과 뒤 부모·자식 모두 종료" \
    "$([[ -s "$pp" && -s "$cp" ]] && pids_gone 30 "$(cat "$pp")" "$(cat "$cp")" && echo yes || echo "no parent=$(cat "$pp" 2>/dev/null) child=$(cat "$cp" 2>/dev/null)")" "yes"
  # 시간 초과 안내는 호출부가 냅니다. 셸의 작업 알림(「Terminated」·「Killed」)이 호출부 stderr 에 섞이지 않아야 합니다.
  eq "_rd_run_limited 시간 초과가 호출부 stderr 에 셸 작업 알림을 남기지 않음" "$(cat "$ef")" ""
}
t_run_limited_timeout

# 시간 초과로 명령 그룹이 모두 끝났으면 마지막 KILL 을 보내지 않습니다. 빈 그룹의 번호는 다른 프로그램이 새로 받을 수 있습니다.
#   이미 없는 대상에 보낸 신호만 적습니다.
t_run_limited_no_dead_signal() {
  local df="$TMP/rlds.dead" res
  : >"$df"
  # 둘째 명령은 TERM 을 무시해 감시가 KILL 로 끝냅니다. 그 KILL 로 깨어난 부모가 막 끝난 감시에 신호를 보내던 자리입니다.
  # 겹침이 매번 드러나게 작업표를 읽은 뒤 0.5초 멈춥니다.
  res="$(bash -c 'source "$1"; dead="$2"; rc=0
    kill() { [[ "$1" == -0 ]] || builtin kill -0 -- "${@: -1}" 2>/dev/null || echo "$*" >>"$dead"; builtin kill "$@"; }
    jobs() { builtin jobs "$@"; sleep 0.5; }
    _rd_run_limited 1 /dev/null sleep 30 || rc=$?
    printf "rc=%s" "$rc"; rc=0
    _rd_run_limited 1 /dev/null sh -c "trap \"\" TERM; exec sleep 30" || rc=$?
    printf ",%s" "$rc"' _ "$SCRIPT_DIR/../_submodule_common.sh" "$df" 2>/dev/null)"
  eq "_rd_run_limited 시간 초과로 끝난 그룹과 감시에 신호를 더 보내지 않음" "$res dead=$(tr '\n' ' ' <"$df")" "rc=124,124 dead="
}
t_run_limited_no_dead_signal

# 부른 셸이 중단되면 감시만 시한까지 남습니다. 그사이 명령의 번호를 새로 받은 프로그램은 감시보다 나중에 떴으므로 대상이 아닙니다.
#   번호 재사용은 만들 수 없어, 감시 서브셸에서 먼저 뜬 그룹과 나중에 뜬 그룹을 물어봅니다. ps 의 표시 단위가 1초라 3초를 벌립니다.
t_lim_target_younger() {
  local of="$TMP/lt.out" older younger w
  if ! ps -eo pid,etime >/dev/null 2>&1; then
    printf 'env-skip: test_team_publish_common t_lim_target_younger — ps 를 쓸 수 없는 환경\n' >&2
    return 0
  fi
  set -m
  sleep 120 & older=$!
  ( while [[ ! -s "$of.pid" ]]; do sleep 0.1; done
    _rd_lim_target "$older"; printf 'older=%s ' "$?"; _rd_lim_target "$(cat "$of.pid")"; printf 'younger=%s' "$?" ) >"$of" 2>/dev/null & w=$!
  sleep 3
  sleep 120 & younger=$!
  set +m
  echo "$younger" >"$of.tmp" && mv "$of.tmp" "$of.pid"
  wait "$w"
  eq "_rd_lim_target 은 감시보다 나중에 뜬 프로세스를 대상으로 보지 않음" "$(cat "$of")" "older=0 younger=1"
  { kill "$older" "$younger"; wait "$older" "$younger"; } 2>/dev/null
}
t_lim_target_younger

echo "== manual gitlink 와 팀 기본 브랜치 비교 (tp_manual_lag) =="
# 원격 조회의 제품 상한(기본 20초)은 시간 초과를 보는 사례만 줄여 씁니다. 나머지는 부하에서 상한이 먼저 걸리지 않게 늘립니다.
export RD_TP_LAG_TIMEOUT=300

# 세계: sub 의 gitlink(BASE 시점 = 팀 main 의 첫 커밋 a)와 팀 main 끝(b), 팀 dev 브랜치에만 있는 커밋.
t_manual_lag() {
  local a res rc dev
  mk_world
  a="$(git -C "$TMP/root" ls-tree HEAD sub | awk '{print $3}')"
  eq "끝과 같음 → same" "$(tp_manual_lag "$TMP/root/sub" "$NEWOID")" "same	main	$NEWOID	0"
  eq "기본 브랜치 이력 안 → behind 1" "$(tp_manual_lag "$TMP/root/sub" "$a")" "behind	main	$NEWOID	1"
  G "$TMP/teamwc" switch -q -c dev; printf 'd\n' >"$TMP/teamwc/f"; G "$TMP/teamwc" commit -q -am d
  dev="$(git -C "$TMP/teamwc" rev-parse HEAD)"; G "$TMP/teamwc" push -q origin dev 2>/dev/null
  git -C "$TMP/root/sub" fetch -q origin 2>/dev/null
  res="$(tp_manual_lag "$TMP/root/sub" "$dev")"
  eq "기본 브랜치 밖 커밋 → outside" "${res%%	*}" "outside"
  eq "대상 브랜치를 주면 그 브랜치와 견줌" "$(tp_manual_lag "$TMP/root/sub" "$dev" dev)" "same	dev	$dev	0"
  # 끝 커밋 객체가 로컬에 없으면 그 브랜치를 받아 셉니다.
  G "$TMP/teamwc" switch -q main; printf 'c\n' >"$TMP/teamwc/f"; G "$TMP/teamwc" commit -q -am c
  G "$TMP/teamwc" tag t-c; G "$TMP/teamwc" push -q origin main t-c 2>/dev/null
  # 받기의 쓰기 범위: 다른 fetch 매핑(backup)과 FETCH_HEAD 는 건드리지 않습니다.
  git -C "$TMP/root/sub" config --add remote.origin.fetch '+refs/heads/main:refs/remotes/backup/main'
  local fh0; fh0="$(cat "$(git -C "$TMP/root/sub" rev-parse --git-path FETCH_HEAD)" 2>/dev/null)"
  # 명령 치환 없이 불러 결과를 _TP_LAG_RESULT 로 받습니다(호출부와 같은 방식).
  tp_manual_lag "$TMP/root/sub" "$a" >/dev/null
  eq "끝 객체가 없으면 받아서 판정 → behind 2" "$(cut -f1,4 <<<"$_TP_LAG_RESULT")" "behind	2"
  eq "받기는 태그를 따라 받지 않음" "$(git -C "$TMP/root/sub" tag -l)" ""
  eq "받기는 다른 fetch 매핑을 갱신하지 않음" "$(git -C "$TMP/root/sub" for-each-ref refs/remotes/backup)" ""
  eq "받기는 FETCH_HEAD 를 덮지 않음" "$(cat "$(git -C "$TMP/root/sub" rev-parse --git-path FETCH_HEAD)" 2>/dev/null)" "$fh0"
  # 얕은 복제: 지난 커밋과 main 끝을 모두 가졌어도 사이 이력이 잘려 있으면 기본 브랜치 밖이라고 단정하지 않습니다.
  G "$TMP/teamwc" push -q origin "$a:refs/heads/picked" 2>/dev/null
  git clone -q --depth=1 --no-single-branch "file://$TMP/team.git" "$TMP/shallow" 2>/dev/null
  rc=0; tp_manual_lag "$TMP/shallow" "$a" >/dev/null 2>&1 || rc=$?
  eq "얕은 복제에서 조상 아님 → 판정 불가 rc 1" "$rc" "1"
  eq "얕은 복제 원인 안내" "$([[ "$_TP_LAG_CAUSE" == *"얕은 복제라"*"fetch --unshallow origin"* ]] && echo yes || echo "no [$_TP_LAG_CAUSE]")" "yes"
  # 조회가 Ctrl-C 로 끊기면(130) 비교하지 못했다고 하지 않고 멈춥니다.
  for rc in "" main; do
    eq "조회 도중 Ctrl-C(대상 브랜치 [$rc]) → 멈춤" \
      "$( ( _tp_run_bounded() { return 130; }; rd_int_rc() { exit "$1"; }; tp_manual_lag "$TMP/root/sub" "$a" "$rc" >/dev/null; exit 7 ); echo $? )" "130"
  done
  # 원격 조회 실패 → rc 1, 원인 있음, 출력 없음.
  #   원인은 git 의 오류 첫 줄입니다(명령 stderr 가 _tp_run_bounded 의 오류 파일로 감). 호출부 stderr 에는 아무것도 남지 않습니다.
  git -C "$TMP/root/sub" remote set-url origin "$TMP/missing.git"
  rc=0; res="$(tp_manual_lag "$TMP/root/sub" "$a" 2>"$TMP/lag.err")" || rc=$?
  eq "원격 조회 실패 → rc 1, 출력 없음" "$rc/$res" "1/"
  eq "원격 조회 실패가 호출부 stderr 에 남기는 것 없음" "$(cat "$TMP/lag.err")" ""
  tp_manual_lag "$TMP/root/sub" "$a" >/dev/null 2>&1 || true
  eq "원격 조회 실패 원인은 git 오류 첫 줄" "$([[ "$_TP_LAG_CAUSE" == *missing.git* ]] && echo yes || echo "no [$_TP_LAG_CAUSE]")" "yes"
}
t_manual_lag

# 안내가 가리킬 설정 키: 경로별 mode 가 있으면 그 키, 없으면 전역 키.
t_config_key() {
  mk_world
  cfg '{"team_publish": {"mode": "pr", "submodules": {"sub": {"mode": "manual"}}}}'
  eq "경로별 mode 가 있으면 경로별 키" "$(tp_config_key "$TMP/root" sub mode)" "team_publish.submodules.sub.mode"
  cfg '{"team_publish": {"mode": "manual", "submodules": {"sub": {"base": "dev"}}}}'
  eq "경로별 mode 가 없으면 전역 키" "$(tp_config_key "$TMP/root" sub mode)" "team_publish.mode"
}
t_config_key

# 부른 쪽 프로세스 그룹이 회수되면 비교 fetch 도 함께 끝나 반환 뒤 원격 추적 ref 를 쓰지 않습니다(무인 발행의 시간 상한·신호).
#   팀 원격의 upload-pack 을 두 번째 호출(fetch)에서만 멈춰 두고, fetch 가 시작되면 비교를 돌리는 그룹에 TERM 을 보냅니다.
#   TERM 은 무인 발행의 그룹 회수, INT 는 터미널 Ctrl-C 입니다. 늦은 ref 쓰기가 없는지는 정해 둔 시간 뒤가 아니라 fetch 의 프로세스
#   그룹이 빈 뒤에 봅니다 — 쓸 프로세스가 남지 않았으므로 그때 값이 끝 값입니다. 회수하지 않는 구현이면 멈춰 둔 자식을 이 시험이 끝낸
#   뒤 upload-pack·fetch 가 이어져 ref 를 쓰고 끝납니다.
#   SIGINT 를 무시한 채 시작한 셸(`&` 로 띄운 비대화형 셸 아래 — self_test.sh 가 스텝을 띄울 때)에서는 bash 가 INT trap 을 걸지
#   못합니다. 그래서 INT 사례는 perl 로 SIGINT 를 기본 처리로 되돌린 뒤 비교를 exec 합니다. 그래도 trap 을 걸 수 없으면(perl 없음 등)
#   건너뛰고 표식을 냅니다.
#   비교의 상한은 600초로 늘립니다. 기본값(20초)이면 신호로 회수하지 않는 구현도 아래에서 기다리는 60초 안에 상한 감시가 대신 끝내
#   통과합니다.
t_manual_lag_reaped() {
  local sig="$1" a before bp i ch pg left launch=(env)
  if [[ "$sig" == INT ]]; then
    launch=(perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV')
    if ! "${launch[@]}" bash -c 'trap "exit 0" INT; kill -INT $$; exit 1' 2>/dev/null; then
      printf 'env-skip: test_team_publish_common t_manual_lag_reaped INT — SIGINT 을 기본 처리로 되돌려 띄울 수 없는 환경(INT trap 을 걸 수 없음)\n' >&2
      return 0
    fi
  fi
  mk_world
  a="$(git -C "$TMP/root" ls-tree HEAD sub | awk '{print $3}')"
  printf 'c\n' >"$TMP/teamwc/f"; G "$TMP/teamwc" commit -q -am c; G "$TMP/teamwc" push -q origin main 2>/dev/null
  cat >"$TMP/slow-up.sh" <<EOF_UP
#!/bin/sh
n=\$(cat "$TMP/up.count" 2>/dev/null || echo 0); n=\$((n + 1)); echo "\$n" >"$TMP/up.count"
if [ "\$n" -ge 2 ]; then python3 -I -c 'import os; print(os.getpgrp())' >"$TMP/up.pgid"; sleep $LAG_SLEEP & echo \$! >"$TMP/up.child"; wait; fi
exec git upload-pack "\$@"
EOF_UP
  chmod +x "$TMP/slow-up.sh"; rm -f "$TMP/up.count" "$TMP/up.pgid" "$TMP/up.child"
  git -C "$TMP/root/sub" config remote.origin.uploadpack "$TMP/slow-up.sh"
  before="$(git -C "$TMP/root/sub" rev-parse refs/remotes/origin/main)"
  # archive·promote 와 같은 조건(job control 없는 새 bash)에서 부르고, 그 프로세스를 자기 그룹으로 띄워 그룹째 신호를 보냅니다.
  #   비교의 임시 파일만 보도록 TMPDIR 을 따로 줍니다.
  rm -rf "${TMP:?}/lag-tmp"; mkdir "$TMP/lag-tmp"
  set -m
  TMPDIR="$TMP/lag-tmp" "${launch[@]}" bash -c 'project_root="$1"; source "$2/_lifecycle_common.sh"; source "$2/../_state_common.sh"; source "$2/../_submodule_common.sh"
    source "$2/_tasks_index.sh"; source "$2/_team_publish_common.sh"; RD_TP_LAG_TIMEOUT=600 tp_manual_lag "$3" "$4" >/dev/null 2>&1' \
    _ "$TMP/root" "$SCRIPT_DIR" "$TMP/root/sub" "$a" &
  bp=$!
  set +m
  # 전송 하위 프로세스가 생기자마자 신호를 보냅니다(fetch 시작 직후의 Ctrl-C 도 덮습니다).
  #   비교가 늦게 시작해도 기다립니다(상한 약 120초). 비교가 먼저 끝나면 바로 그만두고 아래 단언이 실패합니다.
  for ((i = 0; i < 1200; i++)); do [[ ! -s "$TMP/up.child" ]] && kill -0 "$bp" 2>/dev/null || break; sleep 0.1; done
  ! jobs -pr | grep -qx "$bp" || kill "-$sig" -- "-$bp" 2>/dev/null; wait "$bp" 2>/dev/null
  ch="$(cat "$TMP/up.child" 2>/dev/null)"; pg="$(cat "$TMP/up.pgid" 2>/dev/null)"
  left="$([[ -n "$ch" ]] && pids_gone 60 "$ch" && echo yes || echo "no child=$ch")"
  eq "$sig: 전송 하위 프로세스가 남지 않음" "$left" "yes"
  eq "$sig: 비교의 임시 파일이 남지 않음" "$(ls -A "$TMP/lag-tmp")" ""
  eq "$sig: 회수 시점의 원격 추적 ref 는 그대로" "$(git -C "$TMP/root/sub" rev-parse refs/remotes/origin/main)" "$before"
  [[ "$left" == yes || -z "$ch" ]] || kill_lag_child "$ch"
  left="$([[ -n "$pg" ]] && pids_gone 60 "-$pg" && echo yes || echo "no pgid=$pg")"
  eq "$sig: 늦춘 upload-pack 과 fetch 가 남지 않음" "$left" "yes"
  eq "$sig: 회수 뒤 늦은 ref 쓰기 없음" "$(git -C "$TMP/root/sub" rev-parse refs/remotes/origin/main)" "$before"
}
t_manual_lag_reaped TERM
t_manual_lag_reaped INT

# 비교 자체가 상한에 걸리면 git 이 띄운 전송 하위 프로세스까지 끝냅니다 — 남으면 발행 큐가 archive 그룹이 빌 때까지 기다립니다.
#   upload-pack 대역이 TERM 을 무시하는 600초짜리 하위 프로세스를 띄우고 기다립니다. 상한 1초로 비교한 뒤 그 하위 프로세스와 비교를
#   돌린 그룹이 모두 끝났는지 봅니다(TERM 뒤 KILL 까지 가야 끝납니다).
#   상한 시계(`sleep 1`)는 하위 프로세스가 뜬 뒤에 시작합니다 — 부하에서 원격이 뜨기 전에 상한이 끝나면 볼 것이 없습니다. 유예
#   타이머(`sleep 2`)는 120초로 늘립니다. 반환할 때 타이머를 끝내지 않는 구현이면 그룹에 남아 잡힙니다. git 은 TERM 에 바로 끝나므로
#   맞는 구현은 유예를 다 기다리지 않습니다.
t_manual_lag_timeout_reaped() {
  local a bp el ch
  mk_world
  a="$(git -C "$TMP/root" ls-tree HEAD sub | awk '{print $3}')"
  cat >"$TMP/hang-up.sh" <<EOF_UP
#!/bin/sh
( trap "" TERM; exec sleep $LAG_SLEEP ) &
echo \$! >"$TMP/hang-child.pid"
wait
EOF_UP
  chmod +x "$TMP/hang-up.sh"; rm -f "$TMP/hang-child.pid" "$TMP/hang.rc"
  git -C "$TMP/root/sub" config remote.origin.uploadpack "$TMP/hang-up.sh"
  # 발행 실행과 같이 비교를 돌리는 bash 를 자기 그룹으로 띄우고, 반환한 뒤 그 그룹이 바로 비는지 봅니다(발행 큐가 기다리는 조건).
  set -m
  bash -c 'project_root="$1"; source "$2/_lifecycle_common.sh"; source "$2/../_state_common.sh"; source "$2/../_submodule_common.sh"
    source "$2/_tasks_index.sh"; source "$2/_team_publish_common.sh"; cp="$6"
    # 제품은 이 sleep 을 `&` 로 띄우고 그 pid 를 KILL 한다. exec 로 바꿔야 KILL 이 실제 sleep 에 닿는다.
    #   기다리는 동안은 env 로 부른다. bash 3.2 는 `&` 로 띄운 함수 안의 `command sleep` 을 fork 없이 exec 해 첫 바퀴에서 끝난다.
    sleep() {
      local i=0
      case "$1" in
        1) while [[ ! -s "$cp" && "$i" -lt 1200 ]]; do env sleep 0.1; i=$((i + 1)); done ;;
        2) set -- 120 ;;
      esac
      exec sleep "$@"
    }
    rc=0; RD_TP_LAG_TIMEOUT=1 tp_manual_lag "$3" "$4" >/dev/null 2>&1 || rc=$?; printf "%s/%s\n" "$rc" "$_TP_LAG_CAUSE" >"$5"' \
    _ "$TMP/root" "$SCRIPT_DIR" "$TMP/root/sub" "$a" "$TMP/hang.rc" "$TMP/hang-child.pid" &
  bp=$!
  set +m
  wait "$bp" 2>/dev/null
  # 유예 타이머·감시·전송 하위 프로세스가 남지 않아 그룹이 비어야 합니다. 남은 것은 120초 이상 살므로 60초까지 기다려도 가려집니다.
  el="$(pids_gone 60 "-$bp" && echo 빔 || echo 남음)"
  eq "비교 상한 → rc 1, 원인 시간 초과" "$(cat "$TMP/hang.rc" 2>/dev/null)" "1/1초 안에 끝나지 않았습니다"
  eq "비교 상한 뒤 부른 쪽 그룹이 빔" "$el" "빔"
  ch="$([[ -s "$TMP/hang-child.pid" ]] && pids_gone 60 "$(cat "$TMP/hang-child.pid")" && echo yes || echo no)"
  eq "비교 상한 뒤 전송 하위 프로세스가 남지 않음" "$ch" "yes"
  [[ "$ch" == yes || ! -s "$TMP/hang-child.pid" ]] || kill_lag_child "$(cat "$TMP/hang-child.pid")"
}
t_manual_lag_timeout_reaped

# GitHub 조회와 발행·착수의 팀 원격 비교 도중 신호로 끝나도 임시 파일이 남지 않습니다(실행기 _rd_run_limited 의 파일 포함).
#   archive.sh·promote.sh 는 비교를 부르는 함수만 꺼내 부르고, 원격 조회(tp_manual_lag)는 멈춘 대역으로 바꿉니다.
#   가짜 gh 는 자기 그룹에 있어 TERM 이 닿지 않습니다. 감시의 상한 sleep 을 끝내면 감시가 gh 를 끝내고 스스로 끝납니다.
#   원격 중복 확인(dup_scan)은 ls-remote 에서, 보호 트리 해시(rd_protected_tree_hash)는 hash-object 에서 가짜 git 이 멈춥니다.
#   뒤의 것은 하위 셸의 EXIT trap 으로 지우는 방식이라, 경로를 local 에 두면 TERM 때 읽지 못해 남습니다.
t_interrupted_lookup_tmp() {
  local what bp i d
  mk_world; cfg '{"team_publish": {"mode": "manual"}}'
  for what in tp_pr_state dup_scan rd_protected_tree_hash archive_manual_gitlink_notice _promote_manual_lag_notice; do
    d="$TMP/int-$what"; mkdir -p "$d/bin" "$d/tmp"
    printf '#!/bin/sh\necho $$ >"%s"\nexec sleep 600\n' "$d/mark" >"$d/bin/gh"; chmod +x "$d/bin/gh"
    printf '#!/bin/sh\ncase " $* " in\n  *" ls-remote "*) ;;\n  *" hash-object "*) echo 1 >"%s" ;;\n  *) exec "%s" "$@" ;;\nesac\necho $$ >"%s"\nexec sleep 600\n' \
      "$d/lim" "$(command -v git)" "$d/mark" >"$d/bin/git"
    case "$what" in dup_scan|rd_protected_tree_hash) chmod +x "$d/bin/git" ;; esac
    set -m
    TMPDIR="$d/tmp" PATH="$d/bin:$PATH" bash -c 'project_root="$1"; source "$2/_lifecycle_common.sh"; source "$2/../_state_common.sh"
      source "$2/../_submodule_common.sh"; source "$2/_tasks_index.sh"; source "$2/_team_publish_common.sh"; d="$4" SLUG=t
      sleep() { sh -c '"'"'echo $$ >>"$1"; exec sleep "$2"'"'"' _ "$d/lim" "$1"; }
      if [[ "$3" == tp_pr_state ]]; then RD_PR_CHECK_TIMEOUT=600 tp_pr_state https://example.invalid/pull/1; exit; fi
      if [[ "$3" == dup_scan ]]; then source "$2/_dup_guard.sh"; RD_DUP_CHECK_TIMEOUT=600 dup_scan "$1" t "" start; exit; fi
      if [[ "$3" == rd_protected_tree_hash ]]; then cd "$1" && rd_protected_tree_hash HEAD; exit; fi
      eval "$(cat "$2/archive.sh" "$2/promote.sh" | awk -v h="$3() {" '"'"'$0 == h { p = 1 } p { print } p && $0 == "}" { exit }'"'"')"
      tp_manual_lag() { echo 1 >"$d/lim"; echo 1 >"$d/mark"; command sleep 600; }
      "$3" "$1" HEAD' _ "$TMP/root" "$SCRIPT_DIR" "$what" "$d" >/dev/null 2>&1 &
    bp=$!
    set +m
    for ((i = 0; i < 1200; i++)); do [[ ! -s "$d/mark" || ! -s "$d/lim" ]] && kill -0 "$bp" 2>/dev/null || break; sleep 0.1; done
    kill -TERM -- "-$bp" 2>/dev/null; wait "$bp" 2>/dev/null
    [[ "$what" != rd_protected_tree_hash ]] || pids_gone 60 "-$bp" || true
    eq "$what 조회 도중 TERM: 임시 파일이 남지 않음" "$([[ -s "$d/mark" ]] && echo 조회함) $(ls -A "$d/tmp")" "조회함 "
    if [[ "$what" == tp_pr_state || "$what" == dup_scan ]] && [[ -s "$d/mark" && -s "$d/lim" ]]; then
      kill -KILL "$(head -1 "$d/lim")" 2>/dev/null
      eq "$what: 멈춘 조회 명령을 감시가 끝냄" "$(pids_gone 60 "$(cat "$d/mark")" && echo yes || echo no)" "yes"
    fi
  done
}
t_interrupted_lookup_tmp

printf '\n== 합계 ==\nPASS=%s FAIL=%s\n' "$PASS" "$FAIL"
[[ "$FAIL" == 0 ]]
