#!/usr/bin/env bash
# pick.sh 배선 시험. 실행: /bin/bash rd-workflow/scripts/fr_do/test_pick.sh
# 고르기 판정(겹침 묶기·상한·보류 등)은 rd-fr-index 의 Rust 표 테스트(rd-core/fr-index/)가 지킨다.
# 여기서는 셸이 바이너리에 값을 넘기고 결과를 쓰는 갈래마다 하나씩 본다.
#   stdout 전달, --slugs·--max-streams·--exclude 를 JSON 으로 넘김, fr_branches·main_checkout(git 사실), 인자(P2), 쓸 수 없을 때(P3).
#
# 지원 밖 플랫폼: 시작할 때 rd-fr-index 의 check 로 쓸 수 있는지 한 번 정한다. 쓸 수 없고 플랫폼이 darwin-arm64 면 FAIL 하나를 내고,
#   그 밖의 플랫폼이면 바이너리 결과를 보는 단언마다 env-skip 을 낸다. P2 의 인자 오류·--help 단언과 P3 은 건너뛰지 않는다.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PICK="$HERE/pick.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/fr-do-pick.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
fail=0
P() { echo "PASS $1"; }
F() { echo "FAIL $1: $2"; fail=1; }
TAB="$(printf '\t')"

# shellcheck source=/dev/null
. "$HERE/../_rd_core_common.sh"
BIN_OK=0
if rd_core_run fr-index 1 check >/dev/null 2>&1; then BIN_OK=1
elif [ "$RD_CORE_PLATFORM" = "darwin-arm64" ]; then F bin "darwin-arm64 인데 rd-fr-index 를 쓸 수 없음"
fi
# need_bin <단언> — 바이너리 결과를 보는 단언 앞에서 부른다. 0 이면 실행, 1 이면 env-skip 을 내고 건너뛴다.
need_bin() {
  [ "$BIN_OK" = 1 ] && return 0
  [ "$RD_CORE_PLATFORM" = "darwin-arm64" ] && return 0
  printf 'env-skip: test_pick %s — rd-fr-index 를 쓸 수 없는 환경(%s)\n' "$1" "$RD_CORE_PLATFORM" >&2
  return 1
}

# 새 fixture: fx <이름> → $D
fx() {
  D="$T/$1"; ITEMS="$D/rd-workflow-workspace/backlog/items"; IDX="$D/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"
  mkdir -p "$ITEMS" "$D/rd-workflow/config"
  fx_index
}
fx_index() { printf '## 인덱스\n\n| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 관계 | 상세 |\n|---|---|---|---|---|---|---|---|\n' > "$IDX"; }
# item <short-title> <status> <priority> [related files 줄 본문] [depends-on stem]
item() {
  local t="$1" st="$2" pri="$3" rel="${4-}" dep="${5-}" d="2026-02-01"
  { printf '# %s %s\n- status: %s\n- kind: feature\n- summary: fixture\n' "$d" "$t" "$st"
    [ -n "$dep" ] && printf -- '- depends-on: %s\n' "$dep"
    [ -n "$rel" ] && printf -- '- related files: %s\n' "$rel"
    true
  } > "$ITEMS/$d-$t.md"
  printf '| %s | %s | 요약 | feature | %s | %s | - | [상세](items/%s-%s.md) |\n' "$d" "$t" "$st" "$pri" "$d" "$t" >> "$IDX"
}
# pick <이름> [인자...] — 출력 $T/<이름>.out, rc $RC (인자의 --active 기본은 없는 파일)
pick() {
  local n="$1"; shift
  bash "$PICK" --root "$D" --active "$D/none.tsv" "$@" > "$T/$n.out" 2> "$T/$n.err"; RC=$?
}
line() { grep -qxF -- "$2" "$T/$1.out" && P "$1: $2" || F "$1" "줄 없음 '$2' — $(tr '\n' '|' < "$T/$1.out")"; }
noline() { grep -qF -- "$2" "$T/$1.out" && F "$1" "있으면 안 되는 '$2' — $(tr '\n' '|' < "$T/$1.out")" || P "$1: 없음 $2"; }
count() { local c; c="$(grep -c "^$2$TAB" "$T/$1.out")"; [ "$c" = "$3" ] && P "$1: $2 ${3}줄" || F "$1" "$2 줄 수 $c (기대 $3) — $(tr '\n' '|' < "$T/$1.out")"; }
rc0() { [ "$RC" = 0 ] && P "$1: rc 0" || F "$1" "rc=$RC $(cat "$T/$1.err")"; }
S() { printf 'stream\t%s\t%s\t%s' "$1" "$2" "$3"; }
ST="2026-02-01-"

fx statuses
item i idea P1; item v validated P2; item r ready-for-request P3; item b blocked -
if need_bin pick_headless_statuses; then
pick pick_headless_statuses --mode headless
line pick_headless_statuses "order	${ST}v	ready"
line pick_headless_statuses "order	${ST}r	ready"
noline pick_headless_statuses "order	${ST}i"
line pick_headless_statuses "skip	${ST}i	상태 idea"; rc0 pick_headless_statuses
fi

fx maxs
item a validated P1 '`a/1`'; item b validated P2 '`b/1`'
if need_bin pick_max_streams; then
pick pick_max_streams_hold --mode interactive --max-streams 1
line pick_max_streams_hold "$(S 1 ${ST}a 'a/1')"
line pick_max_streams_hold "hold	${ST}b	동시 줄기 상한 1"
# 기본값은 workflow.json
printf '{"fr_do_max_streams": 1}\n' > "$D/rd-workflow/config/workflow.json"
pick pick_max_streams_json --mode interactive
line pick_max_streams_json "hold	${ST}b	동시 줄기 상한 1"
fi

fx slugs
item a validated P1 '`a/1`'; item b validated P2 '`b/1`'
if need_bin pick_slugs; then
pick pick_slugs_filter --mode interactive --slugs "b"
line pick_slugs_filter "$(S 1 ${ST}b 'b/1')"; noline pick_slugs_filter "${ST}a"; rc0 pick_slugs_filter
pick pick_slugs_unresolved --mode interactive --slugs "nope"
[ "$RC" = 2 ] && P "pick_slugs_unresolved: rc 2" || F pick_slugs_unresolved "rc=$RC"
printf 'fr_relations.sh: --slugs 에 없는 FR: nope\npick.sh: candidates 실행 불가 (rc 2)\n' > "$T/unres.exp"
cmp -s "$T/unres.exp" "$T/pick_slugs_unresolved.err" && P "pick_slugs_unresolved: stderr 두 줄(바이트)" || F pick_slugs_unresolved "stderr 불일치 — $(tr '\n' '|' < "$T/pick_slugs_unresolved.err")"
[ ! -s "$T/pick_slugs_unresolved.out" ] && P "pick_slugs_unresolved: stdout 빔" || F pick_slugs_unresolved "stdout 있음"
fi

# PR 머지를 기다리는 FR 은 --slugs 로 지정해도 띄우지 않고, 그 FR 을 선행으로 둔 FR 은 대기입니다.
fx awaiting
item w awaiting-merge P1 '`a/1`'; item n validated P2 '`b/1`' "${ST}w"
if need_bin pick_awaiting; then
pick pick_awaiting --mode interactive --slugs "w n"
line pick_awaiting "skip	${ST}w	상태 awaiting-merge"; line pick_awaiting "skip	${ST}n	waiting:${ST}w"; count pick_awaiting stream 0; rc0 pick_awaiting
fi

# 감시 목록 줄은 로컬 브랜치 fr/<slug> 가 있을 때만 실행 중입니다. 없는 줄(gone)은 stale 로 냅니다(fr_branches 사실).
fx stale
git -C "$D" init -q && git -C "$D" -c user.name=t -c user.email=t@t commit -q --allow-empty -m i && git -C "$D" branch fr/live
item a validated P1 '`x/1`'; item b validated P2 '`y/1`'; item c validated P3 '`y/1`'; item d validated P4 '`q/1`'
printf 'live\tq/1\t%sa\ngone\ty/1\t%sb\n' "$ST" "$ST" > "$D/active.tsv"
if need_bin pick_stale_row; then
pick pick_stale_row --mode interactive --active "$D/active.tsv" --max-streams 2
line pick_stale_row "hold	${ST}a	실행 중 줄기 live 의 FR"
line pick_stale_row "$(S 1 ${ST}b,${ST}c 'y/1')"
line pick_stale_row "hold	${ST}d	실행 중 줄기 live 와 겹침"
noline pick_stale_row "줄기 gone"
line pick_stale_row "stale	gone	로컬 브랜치 fr/gone 없음"; count pick_stale_row stale 1; rc0 pick_stale_row
fi

# 백틱 없는 related files 도 읽어 같은 파일의 FR 을 묶고, 값이 있는데 경로를 못 읽은 FR 은 unread 로 냅니다.
fx plain
item a validated P1 'src/(app)/[id]/+page.ts, src/b.ts'; item b validated P2 '`src/b.ts`'; item c validated P3 '로그인 화면'; item d validated P4 '-'
if need_bin pick_plain; then
pick pick_plain --mode interactive
line pick_plain "$(S 1 ${ST}a,${ST}b 'src/(app)/[id]/+page.ts;src/b.ts')"
line pick_plain "unread	${ST}c	related files 에 값이 있지만 경로를 읽지 못해 겹침을 판정하지 못함"; count pick_plain unread 1; rc0 pick_plain
fi

# 공백이 든 이름은 백틱 안에서 한 소유 경로입니다.
fx space
item a validated P1 '`App/My File.swift`'; item b validated P2 '`App/My File.swift`, `b/1`'; item c validated P3 '`Other/File.swift`'
if need_bin pick_space; then
pick pick_space --mode interactive
line pick_space "$(S 1 ${ST}a,${ST}b 'App/My File.swift;b/1')"; line pick_space "$(S 2 ${ST}c 'Other/File.swift')"; rc0 pick_space
fi

# --exclude 의 FR 은 이번 회차 중복 착수로 뺍니다.
fx exclude
item a validated P1 '`a/1`'; item b validated P2 '`b/1`'
if need_bin pick_exclude; then
pick pick_exclude --mode interactive --exclude "${ST}a"
line pick_exclude "skip	${ST}a	이번 회차 중복 착수"; line pick_exclude "$(S 1 ${ST}b 'b/1')"; count pick_exclude stream 1
fi

# 스크립트 사본: copy_scripts <대상> [bin] — 대상/rd-workflow/scripts 에 pick.sh·헬퍼(와 rd-core-bin)를 둔다.
copy_scripts() {
  local d="$1/rd-workflow/scripts"
  mkdir -p "$d/fr_do"
  cp "$PICK" "$d/fr_do/"; cp "$HERE/../_rd_core_common.sh" "$d/"
  [ "${2-}" != bin ] || cp -R "$HERE/../rd-core-bin" "$d/"
}
git_q() { git -C "$1" -c user.name=t -c user.email=t@t "${@:2}"; }

# P1: --root·--active 없이 대화형. 연결된 worktree 에서 부르면 기본 체크아웃의 active.tsv 를 읽는다(main_checkout 사실).
if need_bin P1; then
  M="$T/p1"; mkdir -p "$M"; git -C "$M" init -q
  copy_scripts "$M" bin
  mkdir -p "$M/rd-workflow-workspace/backlog/items"
  printf '## 인덱스\n\n| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 관계 | 상세 |\n|---|---|---|---|---|---|---|---|\n' > "$M/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"
  for n in a b; do
    printf '# %s%s\n- status: validated\n- kind: feature\n- summary: fixture\n- related files: `%s/1`\n' "2026-02-01 " "$n" "$n" > "$M/rd-workflow-workspace/backlog/items/${ST}$n.md"
    printf '| 2026-02-01 | %s | 요약 | feature | validated | P1 | - | [상세](items/%s%s.md) |\n' "$n" "$ST" "$n" >> "$M/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"
  done
  git_q "$M" add -A >/dev/null; git_q "$M" commit -q -m i
  git_q "$M" worktree add -q -b fr/s9 "$T/p1wt" >/dev/null 2>&1
  mkdir -p "$M/rd-workflow-workspace/.lifecycle/fr-do"
  printf 's9\t\t%sa\n' "$ST" > "$M/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"
  ( cd "$T/p1wt" && bash rd-workflow/scripts/fr_do/pick.sh --mode interactive > "$T/P1.out" 2> "$T/P1.err" ); RC=$?
  line P1 "hold	${ST}a	실행 중 줄기 s9 의 FR"; rc0 P1
  # P1_stale_cwd: 옛 worktree 에 서서 기본 체크아웃의 pick.sh 를 --root 없이 부르면 기본 체크아웃의 FR 목록을 읽는다.
  #   없으면 새는 실수: 현재 폴더의 옛 목록으로 닫은 FR(b)을 띄우고 새 FR(c)을 빠뜨린다.
  D="$M"; ITEMS="$M/rd-workflow-workspace/backlog/items"; IDX="$M/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"
  fx_index; item a validated P1 '`a/1`'; item b dropped P1 '`b/1`'; item c validated P1 '`c/1`'
  ( cd "$T/p1wt" && bash "$M/rd-workflow/scripts/fr_do/pick.sh" --mode interactive > "$T/P1_stale_cwd.out" 2> "$T/P1_stale_cwd.err" ); RC=$?
  line P1_stale_cwd "$(S 1 ${ST}c 'c/1')"; noline P1_stale_cwd "${ST}b"; rc0 P1_stale_cwd
  [ ! -s "$T/P1_stale_cwd.err" ] && P "P1_stale_cwd: 기본 체크아웃이면 stderr 빔" || F P1_stale_cwd "stderr $(cat "$T/P1_stale_cwd.err")"
fi

# P2: 인자.
mkdir -p "$T/p2/-/rd-workflow-workspace/backlog/items"
D="$T/p2/-"; IDX="$D/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"; ITEMS="$D/rd-workflow-workspace/backlog/items"
printf '## 인덱스\n\n| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 관계 | 상세 |\n|---|---|---|---|---|---|---|---|\n' > "$IDX"
item a validated P1
if need_bin P2_eq_form; then
  pick P2_eq_form --mode=headless
  line P2_eq_form "order	${ST}a	ready"; rc0 P2_eq_form
fi
bash "$PICK" --bogus > "$T/P2_bogus.out" 2> "$T/P2_bogus.err"; RC=$?
[ "$RC" = 2 ] && grep -q '^pick.sh: ' "$T/P2_bogus.err" && P "P2_bogus: rc 2 와 pick.sh: 줄" || F P2_bogus "rc=$RC $(cat "$T/P2_bogus.err")"
bash "$PICK" --mode headless --max-streams 0 > "$T/P2_max0.out" 2> "$T/P2_max0.err"; RC=$?
[ "$RC" = 2 ] && [ "$(head -n1 "$T/P2_max0.err")" = "pick.sh: --max-streams 는 1 이상이어야 합니다" ] && P "P2_max0: 문구와 rc 2" || F P2_max0 "rc=$RC $(cat "$T/P2_max0.err")"
for spec in sp eq; do
  if [ "$spec" = sp ]; then bash "$PICK" --mode headless --max-streams "" > "$T/P2_maxe_$spec.out" 2> "$T/P2_maxe_$spec.err"; RC=$?
  else bash "$PICK" --mode headless --max-streams= > "$T/P2_maxe_$spec.out" 2> "$T/P2_maxe_$spec.err"; RC=$?; fi
  [ "$RC" = 2 ] && [ ! -s "$T/P2_maxe_$spec.out" ] && head -n1 "$T/P2_maxe_$spec.err" | grep -q '^pick.sh: ' && P "P2_max_empty_$spec: stdout 빔, pick.sh: 줄, rc 2" || F "P2_max_empty_$spec" "rc=$RC out=$(cat "$T/P2_maxe_$spec.out") err=$(cat "$T/P2_maxe_$spec.err")"
done
bash "$PICK" --help > "$T/P2_help.out" 2> "$T/P2_help.err"; RC=$?
[ "$RC" = 0 ] && grep -q '^사용:' "$T/P2_help.out" && P "P2_help: rc 0 과 사용: 줄" || F P2_help "rc=$RC"
printf 'fr_relations.sh: --root 에 값이 없습니다.\npick.sh: candidates 실행 불가 (rc 2)\n' > "$T/root.exp"
for spec in 'sp' 'eq'; do
  if [ "$spec" = sp ]; then bash "$PICK" --mode headless --root "" > "$T/P2_root_$spec.out" 2> "$T/P2_root_$spec.err"; RC=$?
  else bash "$PICK" --mode headless --root= > "$T/P2_root_$spec.out" 2> "$T/P2_root_$spec.err"; RC=$?; fi
  [ "$RC" = 2 ] && [ ! -s "$T/P2_root_$spec.out" ] && cmp -s "$T/root.exp" "$T/P2_root_$spec.err" && P "P2_root_empty_$spec: stdout 빔, stderr 두 줄, rc 2" || F "P2_root_empty_$spec" "rc=$RC out=$(cat "$T/P2_root_$spec.out") err=$(tr '\n' '|' < "$T/P2_root_$spec.err")"
done
if need_bin P2_root_dash; then
  ( cd "$T/p2" && bash "$PICK" --mode headless --root - > "$T/P2_dash_sp.out" 2>&1 ); RC=$?
  line P2_dash_sp "order	${ST}a	ready"; rc0 P2_dash_sp
  ( cd "$T/p2" && bash "$PICK" --mode headless --root=- > "$T/P2_dash_eq.out" 2>&1 ); RC=$?
  line P2_dash_eq "order	${ST}a	ready"; rc0 P2_dash_eq
fi

# P3: 바이너리를 쓸 수 없는 사본(이 단언은 모든 플랫폼에서 돈다).
W="$T/p3"; copy_scripts "$W"
PLAT="$RD_CORE_PLATFORM"
# 저장소 밖에 놓인 사본은 기준을 정할 수 없으므로 현재 폴더의 목록으로 넘어가지 않고 멈춘다.
( cd "$D" && bash "$W/rd-workflow/scripts/fr_do/pick.sh" --mode headless > "$T/P3_nobase.out" 2> "$T/P3_nobase.err" ); RC=$?
[ "$RC" = 2 ] && [ ! -s "$T/P3_nobase.out" ] && grep -q '^pick.sh: 기준 체크아웃을 찾지 못했습니다' "$T/P3_nobase.err" && P "P3_nobase: stdout 빔, 사유, rc 2" || F P3_nobase "rc=$RC out=$(cat "$T/P3_nobase.out") err=$(cat "$T/P3_nobase.err")"
for m in interactive headless; do
  bash "$W/rd-workflow/scripts/fr_do/pick.sh" --mode "$m" --root "$D" --active "$D/none" > "$T/P3_$m.out" 2> "$T/P3_$m.err"; RC=$?
  case "$(head -n1 "$T/P3_$m.err")" in "pick.sh: rd-fr-index 바이너리가 없습니다"*) e=1 ;; *) e=0 ;; esac
  [ "$RC" = 2 ] && [ ! -s "$T/P3_$m.out" ] && [ "$e" = 1 ] && P "P3_nobin_$m: stdout 빔, 사유, rc 2" || F "P3_nobin_$m" "rc=$RC out=$(cat "$T/P3_$m.out") err=$(cat "$T/P3_$m.err")"
done
mkdir -p "$W/rd-workflow/scripts/rd-core-bin"
printf '#!/bin/sh\nprintf X\necho boom >&2\nexit 134\n' > "$W/rd-workflow/scripts/rd-core-bin/rd-fr-index-$PLAT"
chmod +x "$W/rd-workflow/scripts/rd-core-bin/rd-fr-index-$PLAT"
bash "$W/rd-workflow/scripts/fr_do/pick.sh" --mode interactive --root "$D" --active "$D/none" > "$T/P3_134.out" 2> "$T/P3_134.err"; RC=$?
printf 'pick.sh: rd-fr-index pick 이 비정상 종료했습니다 (종료 코드 134): boom\n' > "$T/P3_134.exp"
[ "$RC" = 2 ] && [ ! -s "$T/P3_134.out" ] && cmp -s "$T/P3_134.exp" "$T/P3_134.err" && P "P3_134: stdout 빔, stderr 한 줄, rc 2" || F P3_134 "rc=$RC out=$(cat "$T/P3_134.out") err=$(cat "$T/P3_134.err")"

[ "$fail" = 0 ] && echo "ALL PASS" || echo "FAILED"
exit "$fail"
