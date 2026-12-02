#!/usr/bin/env bash
# test_fr_relations.sh — fr_relations.sh 진입점의 셸 배선 테스트.
# 판정 규칙은 rd-fr-index 바이너리의 Rust 표 테스트(rd-core/fr-index/)가 지킨다. 여기서는 셸이 결과를 쓰는 갈래마다 하나씩 본다.
#   rc 0·1·3 의 stdout·stderr 전달, `--slugs` 를 JSON 으로 넘김, 쓸 수 없을 때(W1~W3), in-progress, add.md 명령, _fr_status.sh.
# 케이스마다 fixture 를 리셋한다. 오류를 누적하면 어느 검사가 걸렸는지 가려진다.
# 실제 backlog 는 보지 않는다 (그쪽은 self_test 의 validate 스텝이 본다).
#
# 지원 밖 플랫폼: 시작할 때 rd-fr-index 의 check 로 쓸 수 있는지 한 번 정한다. 쓸 수 없고 플랫폼이 darwin-arm64 면 FAIL 하나를 내고,
#   그 밖의 플랫폼이면 바이너리 결과를 보는 단언마다 env-skip 을 낸다. W1~W3·in-progress·add.md·_fr_status.sh 단언은 건너뛰지 않는다.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="${SCRIPT_DIR}/fr_relations.sh"
FAIL=0
fx=""
cleanup() { [ -n "$fx" ] && rm -rf "$fx"; return 0; }
trap cleanup EXIT

# shellcheck source=/dev/null
. "${SCRIPT_DIR}/_rd_core_common.sh"
BIN_OK=0
if rd_core_run fr-index 1 check >/dev/null 2>&1; then BIN_OK=1
elif [ "$RD_CORE_PLATFORM" = "darwin-arm64" ]; then
  echo "  FAIL: darwin-arm64 인데 rd-fr-index 를 쓸 수 없음" >&2; FAIL=1
fi
# need_bin <단언> — 바이너리 결과를 보는 단언 앞에서 부른다. 0 이면 실행, 1 이면 env-skip 을 내고 건너뛴다.
need_bin() {
  [ "$BIN_OK" = 1 ] && return 0
  [ "$RD_CORE_PLATFORM" = "darwin-arm64" ] && return 0
  printf 'env-skip: test_fr_relations %s — rd-fr-index 를 쓸 수 없는 환경(%s)\n' "$1" "$RD_CORE_PLATFORM" >&2
  return 1
}

reset_fx() {
  # 케이스마다 mktemp 를 부르면 fork 비용이 쌓인다. 디렉터리는 한 번만 만들고
  # 내용(주입 마커 포함)을 전부 지워 같은 격리를 유지한다.
  if [ -z "$fx" ]; then
    fx="$(mktemp -d)" || { echo "test_fr_relations.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
  else
    rm -rf "${fx:?}"/* "${fx:?}"/.rows
  fi
  ITEMS="${fx}/rd-workflow-workspace/backlog/items"
  INDEX="${fx}/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"
  mkdir -p "$ITEMS"
  : > "${fx}/.rows"
  printf '## 인덱스\n\n' > "$INDEX"
  printf '| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 관계 | 상세 |\n' >> "$INDEX"
  printf '|------|------|------|------|------|----------|------|------|\n' >> "$INDEX"
}

item() { # item <날짜> <short-title> <status> [필드 줄...]
  local d="$1" t="$2" st="$3"; shift 3
  { printf '# %s %s\n- status: %s\n- kind: feature\n- summary: fixture\n' "$d" "$t" "$st"
    [ "$#" -gt 0 ] && printf '%s\n' "$@"
  } > "${ITEMS}/${d}-${t}.md"
}

row() { # row <날짜> <short-title> <상태> <우선순위> <관계> [요약]
  local sm="${6:-요약}"
  printf '| %s | %s | %s | feature | %s | %s | %s | [상세](items/%s-%s.md) |\n' \
    "$1" "$2" "$sm" "$3" "$4" "$5" "$1" "$2" >> "$INDEX"
}

check() { # check <설명> <기대> <실제>
  if [ "$2" = "$3" ]; then echo "  ok: $1"
  else echo "  FAIL: $1" >&2; echo "    기대: [$2]" >&2; echo "    실제: [$3]" >&2; FAIL=1; fi
}

check_contains() { # check_contains <설명> <부분문자열> <실제>
  case "$3" in *"$2"*) echo "  ok: $1" ;;
    *) echo "  FAIL: $1" >&2; echo "    [$2] 가 없음: [$3]" >&2; FAIL=1 ;; esac
}

readiness_of() { bash "$TARGET" readiness --root "$fx" 2>/dev/null | awk -v s="$1" -F'\t' '$1==s {print $2}'; }
validate_out() { bash "$TARGET" validate --root "$fx" 2>&1; echo "rc=$?"; }

echo "== 케이스 1: 정상 관계 fixture 는 validate rc=0, readiness stdout 바이트 =="
reset_fx
item 2026-01-01 lead done
item 2026-01-01 follow validated "- depends-on: 2026-01-01-lead"
item 2026-01-01 s1 validated "- series: demo #1/2"
item 2026-01-01 s2 validated "- series: demo #2/2"
row 2026-01-01 follow validated P2 'dep:2026-01-01-lead' '**[선행: lead]** 요약'
row 2026-01-01 s1 validated P2 'series:demo#1/2' '**[demo 1/2]** 요약'
row 2026-01-01 s2 validated P2 'series:demo#2/2' '**[demo 2/2]** 요약'
if need_bin "케이스 1"; then
  check "정상 fixture 는 위반 없음" "rc=0" "$(validate_out)"
  # lead 는 done 이라 인덱스 행이 없다. 상세 파일로 찾아 충족으로 봐야 한다.
  check "done 선행은 인덱스에 없어도 충족" "ready" "$(readiness_of 2026-01-01-follow)"
  # 명령 치환은 끝 개행을 지우므로 파일로 받아 바이트를 대조한다.
  bash "$TARGET" readiness --root "$fx" > "${fx}/.out" 2>/dev/null
  printf '2026-01-01-follow\tready\n2026-01-01-s1\tready\n2026-01-01-s2\twaiting:2026-01-01-s1\n' > "${fx}/.exp"
  cmp -s "${fx}/.exp" "${fx}/.out"; check "readiness stdout 바이트(끝 개행 포함)" "0" "$?"
fi

echo "== 케이스 7: dangling → error + validate rc=1 와 위반 줄 =="
reset_fx
item 2026-01-07 bad validated "- depends-on: 2026-01-07-nope"
row 2026-01-07 bad validated P3 'dep:2026-01-07-nope' '**[선행: nope]** 요약'
if need_bin "케이스 7"; then
  check "없는 stem 참조는 error" "error:dangling:2026-01-07-nope" "$(readiness_of 2026-01-07-bad)"
  out="$(validate_out)"; check_contains "validate 가 dangling 검출" "dangling" "$out"
  check_contains "dangling 은 비-0" "rc=1" "$out"
fi

echo "== 케이스 14: candidates 정렬 (priority → 등록일) =="
reset_fx
item 2026-02-05 p2 validated
item 2026-02-01 none validated
item 2026-02-09 p1late validated
item 2026-02-03 p1early validated
row 2026-02-05 p2 validated P2 -
row 2026-02-01 none validated - -
row 2026-02-09 p1late validated P1 -
row 2026-02-03 p1early validated P1 -
if need_bin "케이스 14"; then
  check "P1(이른 날짜) → P1(늦은 날짜) → P2 → -" \
    "2026-02-03-p1early 2026-02-09-p1late 2026-02-05-p2 2026-02-01-none" \
    "$(bash "$TARGET" candidates --root "$fx" | cut -f1 | tr '\n' ' ' | sed 's/ $//')"
  check "한 줄 4칸(stem status priority 판정)" \
    "2026-02-03-p1early	validated	P1	ready" \
    "$(bash "$TARGET" candidates --root "$fx" | head -n1)"
fi

echo "== 케이스 15: candidates --slugs 필터 =="
reset_fx
item 2026-02-01 a validated
item 2026-02-01 b validated
item 2026-02-01 c validated
row 2026-02-01 a validated P1 -
row 2026-02-01 b validated P2 -
row 2026-02-01 c validated P3 -
if need_bin "케이스 15"; then
  check "--slugs \"b c\" 는 b·c 줄만" "2026-02-01-b 2026-02-01-c" \
    "$(bash "$TARGET" candidates --root "$fx" --slugs "b c" | cut -f1 | tr '\n' ' ' | sed 's/ $//')"
fi

echo "== 케이스 16: candidates --slugs 미해결은 rc=2, stderr 한 줄 =="
if need_bin "케이스 16"; then
  out="$(bash "$TARGET" candidates --root "$fx" --slugs "nope" 2>&1; echo "rc=$?")"
  check_contains "stderr 에 미해결 slug" "--slugs 에 없는 FR: nope" "$out"
  check_contains "rc=2" "rc=2" "$out"
  # 끝 개행까지 바이트로 대조한다(진입점이 stderr 끝 개행을 다시 붙인다).
  bash "$TARGET" candidates --root "$fx" --slugs "nope" >/dev/null 2> "${fx}/.err"
  printf 'fr_relations.sh: --slugs 에 없는 FR: nope\n' > "${fx}/.exp"
  cmp -s "${fx}/.exp" "${fx}/.err"; check "stderr 바이트(한 줄·끝 개행)" "0" "$?"
fi

echo "== 케이스 18: auto-pick 은 priority 순 첫 건을 고른다 =="
reset_fx
item 2026-01-22 win validated
item 2026-01-22 lose validated
row 2026-01-22 lose validated P3 -
row 2026-01-22 win validated P1 -
if need_bin "케이스 18"; then
  check "선택은 priority 순 첫 건" "$(printf 'select\t2026-01-22-win')" "$(bash "$TARGET" auto-pick --root "$fx" | head -n1)"
fi

echo "== 케이스 20: 인덱스가 없으면 auto-pick 은 unavailable 블록과 rc=2 =="
reset_fx
# items 는 읽히지만 인덱스가 없다 — 바이너리가 rc 3 으로 끝나고 진입점이 2 로 바꿔 낸다.
item 2026-01-25 solo validated
rm -f "$INDEX"
if need_bin "케이스 20"; then
  # stdout·stderr·rc 를 한 번의 실행에서 받는다. 따로 부르면 서로 다른 실행을 검사한다.
  ap_out="$(bash "$TARGET" auto-pick --root "$fx" 2>"${fx}/.err")"; ap_rc=$?
  ap_err="$(cat "${fx}/.err")"
  check "첫 줄은 unavailable" "unavailable" "$(printf '%s\n' "$ap_out" | head -n1)"
  check "rc 는 2" "2" "$ap_rc"
  detail="$(printf '%s\n' "$ap_out" | awk 'NR>1')"
  if [ -n "$detail" ]; then echo "  ok: 둘째 줄에 진단이 있다"
  else echo "  FAIL: 진단 행이 없다 (stderr: $ap_err)" >&2; FAIL=1; fi
  check_contains "진단에 원인이 담긴다" "FUTURE_REQUESTS" "$detail"
  case "$ap_out" in *select*) echo "  FAIL: 부분 결과로 select 를 냈다" >&2; FAIL=1 ;;
    *) echo "  ok: select 를 내지 않는다" ;; esac
fi

# ---------------------------------------------------------------- status 판정

echo "== 케이스 28b: fr_status_scan — 개행 없는 마지막 줄·CRLF·탭 구분 =="
reset_fx
printf '# x\n- 상태: done' > "${ITEMS}/2026-03-01-nonl.md"
printf '# x\r\n- status: done\r\n' > "${ITEMS}/2026-03-01-crlf2.md"
printf '# x\n- status:\tdone\t(설명)\n' > "${ITEMS}/2026-03-01-tab.md"
# shellcheck source=/dev/null
. "${SCRIPT_DIR}/_fr_status.sh"
scan="$(fr_status_scan "${ITEMS}/2026-03-01-nonl.md" "${ITEMS}/2026-03-01-crlf2.md" "${ITEMS}/2026-03-01-tab.md")"
check "fr_status_scan 개행 없음 레코드" $'0\034done\034inactive' "$(printf '%s\n' "$scan" | sed -n 1p)"
check "fr_status_scan CRLF 레코드" $'0\034done\034inactive' "$(printf '%s\n' "$scan" | sed -n 2p)"
check "fr_status_scan 탭 레코드" $'0\034done\034inactive' "$(printf '%s\n' "$scan" | sed -n 3p)"
check "fr_status_scan 파일 수" $'#N\0343' "$(printf '%s\n' "$scan" | sed -n 4p)"


# ---------------------------------------------------------------- add.md 인덱스 행 추가 명령

row_cmd() { # add.md 의 fr-index-row 블록을 뽑아 실행한다. 환경 변수는 호출자가 넘긴다.
  local blk
  blk="$(awk '/fr-index-row:begin/{f=1} f&&/^ *```bash/{g=1;next} g&&/^ *```/{exit} g{print}' "${SCRIPT_DIR}/../claude_skills/fr/add.md" | sed 's/^   //')"
  if [ -z "$blk" ]; then echo "  FAIL: 명령 블록 없음" >&2; FAIL=1; return 9; fi
  bash -c "$blk"
}

echo "== 케이스 32: 종류 없는 머리행에 칸 이름대로 행 추가 =="   # R1
reset_fx
printf '## 인덱스\n\n| 날짜 | 제목 | 요약 | 상태 | 우선순위 | 관계 | GitHub | 상세 |\n|---|---|---|---|---|---|---|---|\n|2026-01-01|  a  | 요약 |idea| P2 | - | o/r#1 | [상세](items/2026-01-01-a.md) |\n\n## 다른 절\n\n| x | y |\n' > "$INDEX"
cp "$INDEX" "${fx}/before"
FR_DATE=2026-04-01 FR_TITLE=new FR_SUMMARY=요약새 FR_KIND=bug FR_STATUS=idea FR_PRIORITY=- FR_RELATION=- FR_GITHUB=o/r#9 INDEX="$INDEX" row_cmd; check "rc" "0" "$?"
check "새 행" "| 2026-04-01 | new | 요약새 | idea | - | - | o/r#9 | [상세](items/2026-04-01-new.md) |" "$(sed -n 6p "$INDEX")"
sed '6d' "$INDEX" > "${fx}/after-minus-new"
cmp -s "${fx}/before" "${fx}/after-minus-new"; check "기존 줄 불변 (바이트)" "0" "$?"

echo "== 케이스 33: 모르는 칸이면 쓰지 않고 멈춤 =="   # R2
reset_fx
printf '## 인덱스\n\n| 날짜 | 제목 | 비고 | 상세 |\n|---|---|---|---|\n\n## 다른 절\n' > "$INDEX"; cp "$INDEX" "${fx}/before"
err="$(FR_MODE=check INDEX="$INDEX" row_cmd 2>&1 >/dev/null)"; check "check rc" "3" "$?"
check_contains "문제 칸 안내" "비고" "$err"
check_contains "다음 조치 안내" "다음 조치:" "$err"
err="$(FR_DATE=2026-04-02 FR_TITLE=z INDEX="$INDEX" row_cmd 2>&1 >/dev/null)"; check "쓰기 rc" "3" "$?"
cmp -s "${fx}/before" "$INDEX"; check "파일 불변 (바이트)" "0" "$?"

echo "== 케이스 34: 파이프 이스케이프 =="   # R3
reset_fx
FR_DATE=2026-04-03 FR_TITLE=p FR_SUMMARY='a | b \| c' FR_KIND=bug FR_STATUS=idea INDEX="$INDEX" row_cmd
check_contains "이스케이프" "| a \| b \| c |" "$(tail -n1 "$INDEX")"
check "칸 수 유지" "$(sed -n 3p "$INDEX" | awk -F' [|] ' '{print NF}')" "$(tail -n1 "$INDEX" | sed 's/\\|/X/g' | awk -F' [|] ' '{print NF}')"

# ---------------------------------------------------------------- add.md 6-a 이관 명령

migrate_cmd() { # add.md 의 fr-index-migrate 블록을 뽑아 실행한다.
  local blk
  blk="$(awk '/fr-index-migrate:begin/{f=1} f&&/^ *```bash/{g=1;next} g&&/^ *```/{exit} g{print}' "${SCRIPT_DIR}/../claude_skills/fr/add.md" | sed 's/^   //')"
  if [ -z "$blk" ]; then echo "  FAIL: 이관 명령 블록 없음" >&2; FAIL=1; return 9; fi
  bash -c "$blk"
}

echo "== 케이스 35: 6-a 이관 — 옛 머리행 변환, 재실행 불변, 잔존물 없음 =="
reset_fx
printf '## 인덱스\n\n| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |\n|---|---|---|---|---|---|---|\n| 2026-01-01 | a | 요약 | bug | idea | P2 | [상세](items/2026-01-01-a.md) |\n' > "$INDEX"
INDEX="$INDEX" migrate_cmd; check "이관 rc" "0" "$?"
printf '## 인덱스\n\n| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 관계 | 상세 |\n|---|---|---|---|---|---|------|---|\n| 2026-01-01 | a | 요약 | bug | idea | P2 | - | [상세](items/2026-01-01-a.md) |\n' > "${fx}/expect"
cmp -s "${fx}/expect" "$INDEX"; check "이관 결과 텍스트" "0" "$?"
sum1="$(cksum < "$INDEX")"
INDEX="$INDEX" migrate_cmd; check "재실행 rc" "0" "$?"
check "이미 이관된 인덱스 불변" "$sum1" "$(cksum < "$INDEX")"
check "잠금 잔존 없음" "no" "$([ -e "$INDEX.lock" ] && echo yes || echo no)"
check "임시 파일 잔존 없음" "0" "$(ls "$INDEX".?????? 2>/dev/null | wc -l | tr -d ' ')"


echo "== 케이스 37: in-progress — 체크아웃·비체크아웃 fr 브랜치·active.tsv 에서 진행 중 FR 과 단계 =="
reset_fx
ip_ts() { # ip_ts <파일> <status> <source-fr>
  mkdir -p "$(dirname "$1")"
  printf 'schema=1\nstatus=%s\nsource-fr=%s\n' "$2" "$3" > "$1"
}
ip_commit() { git -C "$fx" add -A >/dev/null && git -C "$fx" -c user.name=t -c user.email=t@t commit -qm "$1" >/dev/null; }
TS=rd-workflow-workspace/.lifecycle/task-state
I=rd-workflow-workspace/backlog/items
git -C "$fx" init -q -b main >/dev/null
ip_ts "$fx/$TS" "대기 중" "$I/2026-04-01-idle.md"
ip_commit base
# 비체크아웃 fr 브랜치 둘: PR 검토 중(진행 중) / 완료(제외)
git -C "$fx" checkout -q -b fr/pr; ip_ts "$fx/$TS" "PR 검토 중" "$I/2026-04-01-pr.md"; ip_commit pr
git -C "$fx" checkout -q main -b fr/done; ip_ts "$fx/$TS" "완료" "$I/2026-04-01-done.md"; ip_commit done
git -C "$fx" checkout -q main
# 체크아웃된 작업 worktree: 커밋된 값(대기 중)이 아니라 파일 값(구현 중)을 읽어야 한다. FR 2건(| 구분).
git -C "$fx" worktree add -q -b fr/wt "$fx/wt" >/dev/null 2>&1
ip_ts "$fx/wt/$TS" "구현 중" "$I/2026-04-01-wa.md|$I/2026-04-01-wb.md"
# active.tsv: 2번째 칸이 빈 줄, 이미 나온 stem(wa) 은 task-state 단계를 유지.
# 로컬 브랜치 fr/gone 이 없는 줄은 낡은 줄이라 내지 않는다(pick.sh 의 stale 기준).
# 낡은 줄이 같은 FR(solo)을 맡은 살아 있는 줄보다 앞에 있어도 stem 을 차지하지 않아 살아 있는 줄(s9)로 나온다.
# fr/s9 는 tip task-state 가 대기 중이라 ② 에서는 나오지 않고 ③ 으로만 나온다.
git -C "$fx" branch fr/s9
mkdir -p "$fx/rd-workflow-workspace/.lifecycle/fr-do"
printf 'gone\t\t2026-04-01-gone;2026-04-01-solo\ns9\t\t2026-04-01-solo\nwt\trd/x.sh\t2026-04-01-wa;2026-04-01-pr\n' > "$fx/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"
ip_out="$(bash "$TARGET" in-progress --root "$fx" 2>&1 | LC_ALL=C sort)"
ip_exp="$(printf '2026-04-01-pr\tPR 검토 중\n2026-04-01-solo\t/fr do 줄기 s9\n2026-04-01-wa\t구현 중\n2026-04-01-wb\t구현 중\n' | LC_ALL=C sort)"
check "in-progress 출력" "$ip_exp" "$ip_out"
git -C "$fx" worktree remove --force "$fx/wt" >/dev/null 2>&1
rm -rf "${fx:?}"/.git

# ---------------------------------------------------------------- 바이너리를 쓸 수 없을 때 (W1~W3)
# 스크립트 사본과 헬퍼만 임시 scripts/ 에 둔다. 바이너리 자리를 비우거나 대역으로 바꿔 쓸 수 없는 갈래를 만든다.
# 이 단언은 모든 플랫폼에서 돈다(실제 바이너리를 쓰지 않는다).
reset_fx
item 2026-05-01 a validated
W="$(mktemp -d)" || { echo "test_fr_relations.sh: 임시 디렉터리 생성 실패" >&2; exit 1; }
trap 'cleanup; rm -rf "$W"' EXIT
mkdir -p "$W/scripts"
cp "$TARGET" "${SCRIPT_DIR}/_rd_core_common.sh" "$W/scripts/"
WT="$W/scripts/fr_relations.sh"
PLAT="$(bash -c '. "$1"; printf %s "$RD_CORE_PLATFORM"' _ "$W/scripts/_rd_core_common.sh")"

echo "== W1: 바이너리가 없으면 readiness 는 stdout 없이 stderr 사유와 rc=2 =="
w_out="$(bash "$WT" readiness --root "$fx" 2>"$W/err")"; w_rc=$?
check "stdout 비어 있음" "" "$w_out"
check "rc 는 2" "2" "$w_rc"
check_contains "stderr 첫 줄" "fr_relations.sh: rd-fr-index 바이너리가 없습니다" "$(head -n1 "$W/err")"

echo "== W2: 바이너리가 없으면 auto-pick 은 stdout 블록과 stderr 사유를 같은 문구로 낸다 =="
w_out="$(bash "$WT" auto-pick --root "$fx" 2>"$W/err")"; w_rc=$?
check "stdout 첫 줄" "unavailable" "$(printf '%s\n' "$w_out" | sed -n 1p)"
check "rc 는 2" "2" "$w_rc"
w_col2="$(printf '%s\n' "$w_out" | sed -n 2p | awk -F'\t' '{print $2}')"
check_contains "stdout 둘째 줄 사유 칸" "rd-fr-index 바이너리가 없습니다" "$w_col2"
check "stdout 둘째 줄 안내 칸" "템플릿 sync 를 다시 하거나 지원 환경(macOS Apple Silicon)에서 실행" "$(printf '%s\n' "$w_out" | sed -n 2p | awk -F'\t' '{print $3}')"
w_err1="$(head -n1 "$W/err")"
check_contains "stderr 첫 줄" "fr_relations.sh: rd-fr-index 바이너리가 없습니다" "$w_err1"
check "사유가 두 채널에서 바이트로 같음" "$w_col2" "${w_err1#fr_relations.sh: }"

echo "== W3: 비정상 종료(134)한 대역의 stdout 은 버리고 사유를 낸다 =="
mkdir -p "$W/scripts/rd-core-bin"
printf '#!/bin/sh\nprintf X\necho boom >&2\nexit 134\n' > "$W/scripts/rd-core-bin/rd-fr-index-$PLAT"
chmod +x "$W/scripts/rd-core-bin/rd-fr-index-$PLAT"
bash "$WT" readiness --root "$fx" > "$W/out" 2> "$W/err"; w_rc=$?
check "readiness stdout 비어 있음(대역의 X 가 나오지 않음)" "0" "$(wc -c < "$W/out" | tr -d ' ')"
printf 'fr_relations.sh: rd-fr-index readiness 이 비정상 종료했습니다 (종료 코드 134): boom\n' > "$W/exp"
cmp -s "$W/exp" "$W/err"; check "readiness stderr 한 줄(바이트)" "0" "$?"
check "readiness rc 는 2" "2" "$w_rc"
w_out="$(bash "$WT" auto-pick --root "$fx" 2>/dev/null)"
check "auto-pick stdout 첫 줄(앞에 X 없음)" "unavailable" "$(printf '%s\n' "$w_out" | sed -n 1p)"

if [ "$FAIL" -eq 0 ]; then echo "test_fr_relations.sh: PASS"; else echo "test_fr_relations.sh: FAIL" >&2; fi
exit "$FAIL"
