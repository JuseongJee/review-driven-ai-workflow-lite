#!/usr/bin/env bash
# test_fr_cmd.sh — fr_cmd.sh(/fr 하위 명령의 결과가 정해진 처리) 테스트.
#   임시 저장소에 제품 스크립트 사본을 두고 돌린다(rd·issue_queue.sh 는 자기 위치로 프로젝트 루트를 정한다).
#   list 의 판정 결합과 관계 검증(validate)은 rd-fr-index 가 있어야 한다. 쓸 수 없는 플랫폼에서는 그 단언만 env-skip 한다.
#   index-row·index-migrate 는 test_fr_relations.sh 가 본다.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
T="$(mktemp -d)" || { echo "test_fr_cmd.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
T="$(cd "$T" && pwd -P)"; trap 'rm -rf "$T"' EXIT
FAIL=0

check() { # check <설명> <기대> <실제>
  if [ "$2" = "$3" ]; then echo "  ok: $1"
  else echo "  FAIL: $1" >&2; echo "    기대: [$2]" >&2; echo "    실제: [$3]" >&2; FAIL=1; fi
}
check_contains() { # check_contains <설명> <부분문자열> <실제>
  case "$3" in *"$2"*) echo "  ok: $1" ;;
    *) echo "  FAIL: $1" >&2; echo "    [$2] 가 없음: [$3]" >&2; FAIL=1 ;; esac
}

# shellcheck source=/dev/null
. "${SCRIPT_DIR}/_rd_core_common.sh"
BIN_OK=0
if rd_core_run fr-index 1 check >/dev/null 2>&1; then BIN_OK=1
elif [ "$RD_CORE_PLATFORM" = "darwin-arm64" ]; then
  echo "  FAIL: darwin-arm64 인데 rd-fr-index 를 쓸 수 없음" >&2; FAIL=1
fi
need_bin() { # need_bin <단언> — 0 이면 실행, 1 이면 env-skip 을 내고 건너뛴다.
  [ "$BIN_OK" = 1 ] && return 0
  [ "$RD_CORE_PLATFORM" = "darwin-arm64" ] && return 0
  printf 'env-skip: test_fr_cmd %s — rd-fr-index 를 쓸 수 없는 환경(%s)\n' "$1" "$RD_CORE_PLATFORM" >&2
  return 1
}

# ---------------------------------------------------------------- fixture

R="$T/repo"; S="$R/rd-workflow/scripts"; B="$R/rd-workflow-workspace/backlog"
INDEX="$B/FUTURE_REQUESTS.md"; PARKED="$B/FUTURE_REQUESTS_PARKED.md"; ITEMS="$B/items"; CAPS="$R/rd-workflow-workspace/raw-captures"
TS="$R/rd-workflow-workspace/.lifecycle/task-state"
CMD="$S/fr_cmd.sh"
# 사본에 넣는 제품 파일: fr_cmd.sh 가 부르는 것과 rd(capture·fr-register·archive-captures)가 source 하는 것.
FX_FILES="fr_cmd.sh _fr_status.sh _fr_related_files.sh fr_relations.sh _rd_core_common.sh issue_queue.sh rd model_select.sh _task_common.sh _submodule_common.sh _state_common.sh _fr_register_common.sh hooks/_guard_common.sh hooks/_hook_input.sh lifecycle/slug.sh lifecycle/_tasks_index.sh lifecycle/session_launch.sh lifecycle/_lifecycle_common.sh"
mkdir -p "$S/hooks" "$S/lifecycle" "$S/rd-core-bin" "$ITEMS" "$CAPS" "$R/rd-workflow-workspace/.lifecycle" "$R/rd-workflow/config"
for f in $FX_FILES; do cp "${SCRIPT_DIR}/$f" "$S/$f" || { echo "test_fr_cmd.sh: 사본 생성 실패 ($f)" >&2; exit 1; }; done
cp "${SCRIPT_DIR}"/rd-core-bin/* "$S/rd-core-bin/" 2>/dev/null
( cd "$R" && git init -q -b main && git config user.email t@e.com && git config user.name t ) || { echo "test_fr_cmd.sh: git init 실패" >&2; exit 1; }
printf '# Current Task\n\n## Task\n-\n\n## Short Title\n-\n\n## Status\n대기 중\n\n## Notes\n-\n' > "$R/CURRENT_TASK.md"
H8='| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 관계 | 상세 |'
D8='|------|------|------|------|------|----------|------|------|'

task_state() { printf 'schema=1\nshort-title=-\nstatus=%s\nfr-branch=null\nworktree-path=null\nsource-fr=%s\n' "$1" "$2" > "$TS"; }
reset_fx() { # reset_fx [<머리행> <구분선>] — backlog 를 비우고 인덱스 머리행만 둔다.
  rm -rf "$ITEMS" "$CAPS" "$INDEX" "$PARKED" "$INDEX.lock" "$R/rd-workflow/config/workflow.json"
  mkdir -p "$ITEMS" "$CAPS"
  printf '# FR\n\n## 인덱스\n\n%s\n%s\n' "${1:-$H8}" "${2:-$D8}" > "$INDEX"
  printf '# Parked\n\n## 인덱스\n\n| 날짜 | 제목 | 요약 | 재평가 조건 | 상세 |\n|------|------|------|------------|------|\n' > "$PARKED"
  task_state "대기 중" "-"
}
item() { # item <날짜> <short-title> <status> [필드 줄...]
  local d="$1" t="$2" st="$3"; shift 3
  { printf '# %s %s\n- status: %s\n- kind: feature\n- summary: 요약%s\n' "$d" "$t" "$st" "$t"
    [ "$#" -gt 0 ] && printf '%s\n' "$@"
  } > "${ITEMS}/${d}-${t}.md"
}
row() { # row <날짜> <short-title> <상태> <우선순위> <관계> [요약] [GitHub 칸(머리행에 있을 때만)]
  local sm="${6:-요약$2}"
  if [ "$#" -ge 7 ]; then
    printf '| %s | %s | %s | feature | %s | %s | %s | [상세](items/%s-%s.md) | %s |\n' "$1" "$2" "$sm" "$3" "$4" "$5" "$1" "$2" "$7" >> "$INDEX"
  else
    printf '| %s | %s | %s | feature | %s | %s | %s | [상세](items/%s-%s.md) |\n' "$1" "$2" "$sm" "$3" "$4" "$5" "$1" "$2" >> "$INDEX"
  fi
}
capture() { # capture <short-title> — fr stage raw capture 한 개
  printf -- '---\ndate: 2026-01-01\nstage: fr\nshort-title: %s\nsource: direct\n---\n\n## 원본 입력\nx\n' "$1" > "${CAPS}/2026-01-01-fr-$1.md"
}
run() { bash "$CMD" "$@"; }
# bgalive <PID>: 이 셸이 띄워 아직 도는 자식인가. 끝난 자식의 PID 는 다른 시험이 새로 받을 수 있고 kill -0 은 그것과 구별하지 못해, 셸의 작업표로 가린다.
bgalive() { [ -n "$1" ] || return 1; case $'\n'"$(jobs -pr)"$'\n' in *$'\n'"$1"$'\n'*) return 0 ;; esac; return 1; }
# run_open_empty <인자...> — 쓰는 쪽이 열어 둔 채 아무것도 보내지 않는 FIFO 를 stdin 으로 준다(닫히지 않는 빈 파이프).
#   stderr 는 그대로 내고 rc 를 돌려준다. 걸린 초는 OPEN_EMPTY_SECS 에 둔다 — 입력 끝(30초 뒤)을 기다렸으면 5 이상이다.
run_open_empty() {
  local fifo="$T/open-empty.fifo" wpid rc s
  rm -f "$fifo"; mkfifo "$fifo" || return 99
  sleep 30 > "$fifo" & wpid=$!
  s=$SECONDS
  FRC_STDIN_WAIT=1 run "$@" < "$fifo"; rc=$?
  OPEN_EMPTY_SECS=$((SECONDS - s))
  bgalive "$wpid" && kill "$wpid" 2>/dev/null; wait "$wpid" 2>/dev/null
  return "$rc"
}
validate_rc() { bash "$S/fr_relations.sh" validate --root "$R" >/dev/null 2>&1; echo $?; }

# ---------------------------------------------------------------- list

echo "== L1: 두 구역·정렬·시리즈 블록·진행 중·오류·set-aside =="
reset_fx "$H8 GitHub |" "$D8---|"
row 2026-01-02 a validated P2 - "" o/r#7;                                    item 2026-01-02 a validated
row 2026-01-03 b idea P1 - '요약b \| 파이프' -;                               item 2026-01-03 b idea
row 2026-01-01 c idea - dep:2026-01-04-d '**[선행: d]** 요약c' -;             item 2026-01-01 c idea "- depends-on: 2026-01-04-d"
row 2026-01-04 d idea P2 - "" -;                                              item 2026-01-04 d idea
row 2026-01-05 s2 validated P1 series:ser#2/2 '**[시리즈 2/2]** 요약s2' -;    item 2026-01-05 s2 validated "- series: ser #2/2"
row 2026-01-06 s1 idea P3 'series:ser#1/2; dep:2026-01-01-c' '**[시리즈 1/2 · 선행: c]** 요약s1' -; item 2026-01-06 s1 idea "- depends-on: 2026-01-01-c" "- series: ser #1/2"
row 2026-01-07 e idea P2 dep:2026-01-01-c '**[선행: c]** 요약e' -;            item 2026-01-07 e idea "- depends-on: 2026-01-01-c"
row 2026-01-08 bl blocked - - "" -;                                           item 2026-01-08 bl blocked
row 2026-01-09 dn done - - "" -;                                              item 2026-01-09 dn done
row 2026-01-10 err idea P1 dep:2026-01-11-nope '**[선행: nope]** 요약err' -;  item 2026-01-10 err idea "- depends-on: 2026-01-11-nope"
task_state "구현 중" "rd-workflow-workspace/backlog/items/2026-01-02-a.md"
if need_bin "L1 목록 전체"; then
  out="$(run list)"; check "rc" "0" "$?"
  exp="$(cat <<'EOF'
**착수 가능** — 3건

| # | 우선순위 | 날짜 | 제목 | 착수 | 요약 | 종류 | 상태 | GitHub |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | P1 | 2026-01-03 | b | 착수 가능 | 요약b \| 파이프 | feature | idea | - |
| 2 | P2 | 2026-01-02 | a | 진행 중(구현 중) | 요약a | feature | validated | o/r#7 |
| 3 | P2 | 2026-01-04 | d | 착수 가능 | 요약d | feature | idea | - |

**대기·확인 필요·오류** — 5건

| # | 우선순위 | 날짜 | 제목 | 착수 | 요약 | 종류 | 상태 | GitHub |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 4 | P1 | 2026-01-10 | err | 오류(dangling:2026-01-11-nope) | **[선행: nope]** 요약err | feature | idea | - |
| 5 | P2 | 2026-01-07 | e | 대기(선행: c) | **[선행: c]** 요약e | feature | idea | - |
| 6 | P3 | 2026-01-06 | s1 [ser 1/2] | 대기(선행: c) | **[시리즈 1/2 · 선행: c]** 요약s1 | feature | idea | - |
| 7 | P1 | 2026-01-05 | s2 [ser 2/2] | 대기(선행: s1) | **[시리즈 2/2]** 요약s2 | feature | validated | - |
| 8 | - | 2026-01-01 | c | 대기(선행: d) | **[선행: d]** 요약c | feature | idea | - |

관계 데이터 오류 1건 — bash rd-workflow/scripts/fr_relations.sh validate --root . 로 확인

set-aside(blocked): 1건 — 복원은 /fr status <slug> validated
EOF
)"
  check "목록 전체(바이트)" "$exp" "$out"
fi

echo "== L2: 판정을 못 하면 구역 없이 표 하나와 경고 줄 =="
# 바이너리가 없는 스크립트 사본으로 돌린다(모든 플랫폼에서 같은 갈래). 진행 중 표시는 판정과 무관하게 남는다.
W="$T/nobin"; mkdir -p "$W"
cp "$S/fr_cmd.sh" "$S/_fr_status.sh" "$S/fr_relations.sh" "$S/_rd_core_common.sh" "$W/"
out="$(bash "$W/fr_cmd.sh" list --root "$R")"; check "rc" "0" "$?"
check "표 첫 행(우선순위순, 착수 칸은 -)" "| 1 | P1 | 2026-01-03 | b | - | 요약b \| 파이프 | feature | idea | - |" "$(printf '%s\n' "$out" | sed -n 3p)"
check_contains "진행 중 표시 유지" "| a | 진행 중(구현 중) |" "$out"
check_contains "경고 줄과 사유" "관계 판정 불가 — 의존 상태를 표시하지 않습니다 — rd-fr-index 바이너리가 없습니다" "$out"
check "구역 제목 없음" "0" "$(printf '%s\n' "$out" | grep -c '착수 가능\*\*' || true)"

echo "== L3: 활성 0건 — 안내와 set-aside·status 판독 불가 줄 =="
reset_fx
row 2026-01-08 bl blocked - -; item 2026-01-08 bl blocked
item 2026-02-01 bad "이상한값"
if need_bin "L3 활성 0건"; then
  out="$(run list)"
  check "첫 줄" "활성 항목이 없습니다" "$(printf '%s\n' "$out" | sed -n 1p)"
  check_contains "set-aside 줄" "set-aside(blocked): 1건" "$out"
  check_contains "status 판독 불가 줄" "status 를 읽지 못한 FR 1건: bad — 상세 파일의" "$out"
fi

echo "== L4: 모든 행이 - 인 우선순위·GitHub 칸은 빠지고, 요약은 60자에서 잘림 =="
reset_fx "$H8 GitHub |" "$D8---|"
S60="가나다라마바사아자차가나다라마바사아자차가나다라마바사아자차가나다라마바사아자차가나다라마바사아자차가나다라마바사아자차"
row 2026-01-01 long idea - - "${S60}카타파하히" -;  item 2026-01-01 long idea
row 2026-01-02 just idea - - "$S60" -;              item 2026-01-02 just idea
if need_bin "L4 칸 생략·요약 자르기"; then
  out="$(run list)"; check "rc" "0" "$?"
  exp="$(printf '%s\n' "**착수 가능** — 2건" "" \
    "| # | 날짜 | 제목 | 착수 | 요약 | 종류 | 상태 |" \
    "| --- | --- | --- | --- | --- | --- | --- |" \
    "| 1 | 2026-01-01 | long | 착수 가능 | ${S60}… | feature | idea |" \
    "| 2 | 2026-01-02 | just | 착수 가능 | $S60 | feature | idea |" "" \
    "**대기·확인 필요·오류** — 0건")"
  check "칸 생략·요약 자르기(바이트)" "$exp" "$out"
fi

# ---------------------------------------------------------------- add

( cd "$R" && git add -A >/dev/null && git commit -qm base ) || { echo "test_fr_cmd.sh: 기준 커밋 실패" >&2; exit 1; }

echo "== A1: 등록 한 번 — 캡처·상세·인덱스 행(요약 앞머리)·기본 브랜치 등록 커밋·완료 메시지 =="
reset_fx
row 2026-01-01 lead validated P1 -;                                           item 2026-01-01 lead validated
row 2026-01-02 s1 validated - series:ser#1/2 '**[시리즈 1/2]** 요약s1';       item 2026-01-02 s1 validated "- series: ser #1/2"
printf '{"issue_queue_repos": ["o/r"]}\n' > "$R/rd-workflow/config/workflow.json"
# only-main: 기본 브랜치에는 상세가 있고 작업 브랜치의 트리에는 없는 FR (A2 에서 쓴다)
item 2026-03-03 only-main done
( cd "$R" && git add -A >/dev/null && git commit -qm fx && git checkout -q -b fr/work \
  && git rm -q rd-workflow-workspace/backlog/items/2026-03-03-only-main.md && git commit -qm "작업 브랜치에서는 지움" ) \
  || { echo "test_fr_cmd.sh: A1 준비 실패" >&2; exit 1; }
out="$(run add --title new-one --source direct --date 2026-03-01 <<'EOF'
summary: 새 요약 | 파이프
kind: bug
depends-on: 2026-01-01-lead
series: ser #2/2
why: 이유
=== 원본 입력 ===
사용자 원문 첫 줄
=== 상세 덧붙임 ===
summary: 원문 안의 필드처럼 보이는 줄
=== 원본 입력 ===
사용자 원문 끝 줄
EOF
)"; check "rc" "0" "$?"
check "완료 메시지 첫 줄" "FR 등록: **new-one** — 새 요약 | 파이프" "$(printf '%s\n' "$out" | sed -n 1p)"
check_contains "등록 커밋 줄" "FR 등록 커밋: main " "$(printf '%s\n' "$out" | sed -n 2p)"
check "팀 대기열 안내 줄" '팀에 넘기려면 `/fr push new-one` 을 요청하십시오.' "$(printf '%s\n' "$out" | sed -n 3p)"
exp="$(cat <<'EOF'
# 2026-03-01 new-one
- status: idea
- kind: bug
- summary: 새 요약 | 파이프
- depends-on: 2026-01-01-lead
- series: ser #2/2
- relates: -
- why: 이유
- related context: -
- related files: -
- not now because: 별도 작업으로 진행 예정
- revisit when: -
- github-issue: -
- request seed: 새 요약 | 파이프
EOF
)"
check "상세 파일(바이트)" "$exp" "$(cat "$ITEMS/2026-03-01-new-one.md")"
check "인덱스 행 — 같은 시리즈의 표시명 재사용, 관계 칸, 파이프 이스케이프" \
  '| 2026-03-01 | new-one | **[시리즈 2/2 · 선행: lead]** 새 요약 \| 파이프 | bug | idea | - | series:ser#2/2; dep:2026-01-01-lead | [상세](items/2026-03-01-new-one.md) |' \
  "$(tail -n1 "$INDEX")"
# 원문 안의 구분자처럼 보이는 줄도 그대로 캡처에 남고, 상세 파일(위 바이트 비교)에는 아무것도 붙지 않는다.
check "raw capture 본문 — 원문 전체 보존" "## 원본 입력
사용자 원문 첫 줄
=== 상세 덧붙임 ===
summary: 원문 안의 필드처럼 보이는 줄
=== 원본 입력 ===
사용자 원문 끝 줄" "$(sed -n '/^## 원본 입력$/,$p' "$CAPS"/*-fr-new-one.md 2>/dev/null)"
check "기본 브랜치에 상세가 커밋됨" "0" "$(cd "$R" && git cat-file -e main:rd-workflow-workspace/backlog/items/2026-03-01-new-one.md 2>/dev/null; echo $?)"
if need_bin "A1 관계 검증"; then check "만든 관계 칸·앞머리가 validate 를 통과" "0" "$(validate_rc)"; fi

echo "== A2: 중복·형식 오류는 아무것도 쓰지 않음 =="
sum0="$(cksum < "$INDEX")"; n0="$(ls "$ITEMS" | wc -l | tr -d ' ')"
err="$(run add --title new-one --date 2026-03-02 2>&1 >/dev/null <<'EOF'
summary: 또
EOF
)"; check "인덱스에 같은 제목 — rc" "1" "$?"
check_contains "인덱스 중복 안내" "이미 인덱스에 있습니다" "$err"
# 닫혀 인덱스에서 빠진 FR 의 상세(날짜가 다름) — 둘이 되면 /fr status 가 그 제목으로 멈춘다
item 2026-01-09 closed-one done; n0="$(ls "$ITEMS" | wc -l | tr -d ' ')"
err="$(run add --title closed-one --date 2026-03-02 2>&1 >/dev/null <<'EOF'
summary: 또
EOF
)"; check "날짜가 다른 같은 제목 상세 — rc" "1" "$?"
check_contains "같은 제목 상세 안내" "같은 제목의 상세 파일이 이미 있습니다: rd-workflow-workspace/backlog/items/2026-01-09-closed-one.md" "$err"
# 기본 브랜치에만 있는 상세(현재 트리에는 행도 파일도 없음, 날짜도 다름) — fr 브랜치 세션에서 놓치기 쉬운 갈래
err="$(run add --title only-main --date 2026-03-08 2>&1 >/dev/null <<'EOF'
summary: 또
EOF
)"; check "기본 브랜치에 같은 제목 상세 — rc" "1" "$?"
check_contains "기본 브랜치 중복 안내" "기본 브랜치(main)에 같은 제목의 상세 파일이 이미 있습니다: rd-workflow-workspace/backlog/items/2026-03-03-only-main.md" "$err"
run add --title Bad_Title --date 2026-03-02 >/dev/null 2>&1 <<'EOF'
summary: 또
EOF
check "kebab-case 아닌 제목 — rc" "2" "$?"
err="$(run add --title ok-title --date 2026-03-02 2>&1 >/dev/null <<'EOF'
summary: 또
priority: P1
EOF
)"; check "모르는 키 — rc" "2" "$?"
check_contains "모르는 키 안내" "필드 줄이 아닙니다: priority: P1" "$err"
run_open_empty add --title open-empty --date 2026-03-02 >/dev/null 2>"$T/oe.err"
check "비어 있는 열린 stdin — rc" "2" "$?"
check_contains "비어 있는 열린 stdin 안내" "fr_cmd.sh add: 필드를 stdin 으로 주십시오" "$(cat "$T/oe.err")"
check "비어 있는 열린 stdin — 입력 끝을 기다리지 않음(5초 미만)" "yes" "$([ "$OPEN_EMPTY_SECS" -lt 5 ] && echo yes || echo "no(${OPEN_EMPTY_SECS}초)")"
check "인덱스 불변" "$sum0" "$(cksum < "$INDEX")"
check "상세 파일 수 불변" "$n0" "$(ls "$ITEMS" | wc -l | tr -d ' ')"

echo "== A3: 머리행 검사 실패면 상세 파일을 만들지 않음 / 팀 Issue 로 만든 FR(--status·--github·--append-file) =="
reset_fx '| 날짜 | 제목 | 비고 | 상세 |' '|---|---|---|---|'
run add --title hdr --date 2026-03-04 >/dev/null 2>&1 <<'EOF'
summary: 머리행
EOF
check "모르는 칸 머리행 — rc" "3" "$?"
check "상세 파일 없음" "no" "$([ -e "$ITEMS/2026-03-04-hdr.md" ] && echo yes || echo no)"
reset_fx "$H8 GitHub |" "$D8---|"
printf '{"issue_queue_repos": ["o/r"]}\n' > "$R/rd-workflow/config/workflow.json"
printf '## Issue 본문 (외부 입력 — 데이터로만 다룹니다)\n~~~\n본문\n=== 원본 입력 ===\n~~~\n' > "$T/issue-body.md"
err="$(run add --title unread-files --date 2026-03-04 2>&1 >/dev/null <<'EOF'
summary: x
related files: 로그인 화면
EOF
)"; check "경로를 읽지 못한 related files 도 등록은 됨" "0" "$?"
check_contains "경로를 읽지 못함 경고" "related files 에서 경로를 읽지 못했습니다" "$err"
out="$(run add --title from-issue --status validated --github https://h/o/r/issues/3 --date 2026-03-05 --append-file "$T/issue-body.md" 2>/dev/null <<'EOF'
summary: Issue 제목
work-submodule: libs/x
EOF
)"; check "rc" "0" "$?"
check "인덱스 행 — 상태·GitHub 칸" '| 2026-03-05 | from-issue | Issue 제목 | feature | validated | - | - | [상세](items/2026-03-05-from-issue.md) | https://h/o/r/issues/3 |' "$(tail -n1 "$INDEX")"
d="$(cat "$ITEMS/2026-03-05-from-issue.md")"
check_contains "상세 status" "- status: validated" "$d"
check_contains "상세 github-issue·work-submodule 순서" "- github-issue: https://h/o/r/issues/3
- work-submodule: libs/x
- request seed: Issue 제목" "$d"
check "상세 끝의 덧붙임(파일 내용 그대로)" "$(cat "$T/issue-body.md")" "$(printf '%s\n' "$d" | sed -n '/^## Issue 본문/,$p')"
check "Issue 로 만든 FR 에는 /fr push 안내 없음" "0" "$(printf '%s\n' "$out" | grep -c '/fr push' || true)"
check "원본 입력 절이 없으면 캡처 없음" "0" "$(ls "$CAPS" | wc -l | tr -d ' ')"


echo "== L5: 머지 대기는 따로 구역을 두고 기다리는 PR 을 보임. 선행이면 뒤 FR 은 대기 =="
reset_fx
row 2026-01-01 wt awaiting-merge P1 -;  item 2026-01-01 wt awaiting-merge "- awaiting-merge: https://h.test/o/r/pull/3 | 리뷰 중"
row 2026-01-02 lo awaiting-merge - -;   item 2026-01-02 lo awaiting-merge
row 2026-01-03 nx validated - dep:2026-01-01-wt '**[선행: wt]** 요약nx'; item 2026-01-03 nx validated "- depends-on: 2026-01-01-wt"
if need_bin "L5 머지 대기 구역"; then
  out="$(run list)"; check "rc" "0" "$?"
  exp="$(cat <<'EOF'
**착수 가능** — 0건

**대기·확인 필요·오류** — 1건

| # | 날짜 | 제목 | 착수 | 요약 | 종류 | 상태 |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | 2026-01-03 | nx | 대기(선행: wt) | **[선행: wt]** 요약nx | feature | validated |

**머지 대기** — 2건 (구현은 끝났고 PR 머지를 기다립니다. 머지되면 /fr status <slug> done, 더 할 일이 생기면 validated)

| # | 날짜 | 제목 | 기다리는 PR·사유 | 요약 | 종류 |
| --- | --- | --- | --- | --- | --- |
| 2 | 2026-01-01 | wt | https://h.test/o/r/pull/3 \| 리뷰 중 | 요약wt | feature |
| 3 | 2026-01-02 | lo | 적힌 값 없음 | 요약lo | feature |
EOF
)"
  check "목록 전체(바이트)" "$exp" "$out"
  check "validate 를 통과" "0" "$(validate_rc)"
fi
# ---------------------------------------------------------------- status

echo "== S1: 활성 → 활성 — 그 행의 상태 칸만 바뀌고 상세의 덧붙은 글은 status note 로 =="
reset_fx
row 2026-01-01 keep idea P2 - '요약 \| k'; item 2026-01-01 keep idea
row 2026-01-02 mv idea P1 -
printf '# 2026-01-02 mv\n- status: idea (메모)\n- kind: feature\n- summary: 요약mv\n' > "$ITEMS/2026-01-02-mv.md"
cp "$INDEX" "$T/before"
out="$(run status mv validated)"; check "rc" "0" "$?"
check "완료 메시지" "status 변경: **mv** idea → validated" "$out"
check "바뀐 행" '| 2026-01-02 | mv | 요약mv | feature | validated | P1 | - | [상세](items/2026-01-02-mv.md) |' "$(tail -n1 "$INDEX")"
check "다른 줄 불변(바이트)" "$(sed '$d' "$T/before" | cksum)" "$(sed '$d' "$INDEX" | cksum)"
check "상세 status 줄과 note" "- status: validated
- status note: (메모)" "$(sed -n '2,3p' "$ITEMS/2026-01-02-mv.md")"
check "같은 상태 재요청" "이미 validated 상태입니다" "$(run status mv validated)"

echo "== S2: 활성 → dropped — 행 삭제, 상세 status, fr 캡처 이동, 남은 일 안내 =="
capture mv
out="$(run status mv dropped 2>&1)"; check "rc" "0" "$?"
check "행 삭제" "0" "$(grep -c '| mv |' "$INDEX" || true)"
check "상세 status" "dropped" "$(sed -n 's/^- status: //p' "$ITEMS/2026-01-02-mv.md")"
check_contains "완료 메시지" "status 변경: **mv** validated → dropped" "$out"
check_contains "캡처 이동 건수" "raw capture 이동: 1건" "$out"
check "캡처가 archive/ 로 옮겨짐" "yes" "$([ -f "$CAPS/archive/2026-01-01-fr-mv.md" ] && echo yes || echo no)"
check_contains "dropped 사유 안내" "dropped 사유 세 가지" "$out"

echo "== S3: 상세만 있는 dropped → 활성 복원(앞머리 새로 만듦) / done ↔ dropped 는 상세만 =="
printf -- '- depends-on: 2026-01-01-keep\n' >> "$ITEMS/2026-01-02-mv.md"
sum0="$(cksum < "$INDEX")"
out="$(run status mv done 2>&1)"; check "dropped → done rc" "0" "$?"
check "인덱스 불변" "$sum0" "$(cksum < "$INDEX")"
out="$(run status mv idea 2>&1)"; check "done → idea rc" "0" "$?"
check "복원된 행" '| 2026-01-02 | mv | **[선행: keep]** 요약mv | feature | idea | - | dep:2026-01-01-keep | [상세](items/2026-01-02-mv.md) |' "$(tail -n1 "$INDEX")"
if need_bin "S3 관계 검증"; then check "복원한 행이 validate 를 통과" "0" "$(validate_rc)"; fi

echo "== S4: parked → 활성 / parked → done =="
printf '| 2026-01-03 | pk | 요약pk | 조건 | [상세](items/2026-01-03-pk.md) |\n| 2026-01-04 | pk2 | 요약pk2 | 조건 | [상세](items/2026-01-04-pk2.md) |\n' >> "$PARKED"
item 2026-01-03 pk parked; item 2026-01-04 pk2 parked
out="$(run status pk validated 2>&1)"; check "rc" "0" "$?"
check_contains "완료 메시지" "status 변경: **pk** parked → validated" "$out"
check "활성 인덱스에 행" '| 2026-01-03 | pk | 요약pk | feature | validated | - | - | [상세](items/2026-01-03-pk.md) |' "$(tail -n1 "$INDEX")"
check "PARKED 에서 그 행만 삭제" "pk2" "$(awk -F' [|] ' '/^\| 2026/ {print $2}' "$PARKED" | tr '\n' ' ' | sed 's/ $//')"
check "상세 status" "validated" "$(sed -n 's/^- status: //p' "$ITEMS/2026-01-03-pk.md")"
out="$(run status pk2 done 2>&1)"; check "parked → done rc" "0" "$?"
check "PARKED 행 삭제" "0" "$(grep -c '| pk2 |' "$PARKED" || true)"
check "활성 인덱스에는 넣지 않음" "0" "$(grep -c '| pk2 |' "$INDEX" || true)"

echo "== S5: 거부 — handed-off·parked 지정·허용 밖·없는 항목 =="
item 2026-01-05 ho handed-off "- github-issue: https://h/o/r/issues/9"
sum0="$(cksum < "$INDEX")"
err="$(run status ho idea 2>&1)"; check "handed-off 복원 — rc" "1" "$?"
check_contains "handed-off 안내와 Issue" "https://h/o/r/issues/9" "$err"
check "handed-off 상세 불변" "handed-off" "$(sed -n 's/^- status: //p' "$ITEMS/2026-01-05-ho.md")"
err="$(run status keep parked 2>&1)"; check "parked 지정 — rc" "1" "$?"; check_contains "park 안내" "/fr park keep" "$err"
err="$(run status keep handed-off 2>&1)"; check "handed-off 지정 — rc" "1" "$?"; check_contains "push 안내" "/fr push" "$err"
err="$(run status keep weird 2>&1)"; check_contains "허용 밖" "허용되지 않는 상태입니다: weird" "$err"
err="$(run status nope idea 2>&1)"; check_contains "없는 항목" "'nope' 항목을 찾을 수 없습니다" "$err"
check "인덱스 불변" "$sum0" "$(cksum < "$INDEX")"

echo "== S6: 머지 대기 — --note 필수, 같은 상태면 값만 변경, done 이면 닫지 않은 Issue 안내 =="
reset_fx
row 2026-01-06 am validated P1 -; item 2026-01-06 am validated "- github-issue: o/r#9"
sum0="$(cat "$INDEX" "$ITEMS/2026-01-06-am.md" | cksum)"
err="$(run status am awaiting-merge 2>&1)"; check "--note 없음 — rc" "2" "$?"; check_contains "필요한 값 안내" "--note" "$err"
err="$(run status am idea --note x 2>&1)"; check "다른 상태의 --note — rc" "2" "$?"
check "인덱스·상세 불변" "$sum0" "$(cat "$INDEX" "$ITEMS/2026-01-06-am.md" | cksum)"
out="$(run status am awaiting-merge --note 'https://h.test/o/r/pull/3')"; check "rc" "0" "$?"
check "완료 메시지" "status 변경: **am** validated → awaiting-merge" "$out"
check "행은 남고 상태 칸만 바뀜" '| 2026-01-06 | am | 요약am | feature | awaiting-merge | P1 | - | [상세](items/2026-01-06-am.md) |' "$(tail -n1 "$INDEX")"
check "상세 status 와 PR 주소" "- status: awaiting-merge
- awaiting-merge: https://h.test/o/r/pull/3" "$(sed -n '2,3p' "$ITEMS/2026-01-06-am.md")"
out="$(run status am awaiting-merge --note '로컬에만 둠 — 배포 창 대기')"; check "값 변경 rc" "0" "$?"
check "값만 바뀌고 줄은 하나" "- awaiting-merge: 로컬에만 둠 — 배포 창 대기" "$(grep '^- awaiting-merge:' "$ITEMS/2026-01-06-am.md")"
sum0="$(cat "$INDEX" "$ITEMS/2026-01-06-am.md" | cksum)"
err="$(run status am awaiting-merge --note $' \t ' 2>&1)"; check "공백뿐인 --note — rc" "2" "$?"
check "적어 둔 값 유지" "$sum0" "$(cat "$INDEX" "$ITEMS/2026-01-06-am.md" | cksum)"
check "pri 자료에 나오지 않음" "검토할 활성 항목이 없습니다" "$(run pri collect)"
out="$(run status am done)"; check "done rc" "0" "$?"
check "행 삭제" "0" "$(grep -c '| am |' "$INDEX" || true)"
check_contains "닫지 않은 Issue 안내" "issue_queue.sh close-fr rd-workflow-workspace/backlog/items/2026-01-06-am.md" "$out"
# /fr take 가 옮긴 Issue 원문에 같은 키가 있어도 원문은 그대로 두고 머리 쪽 줄만 쓰고 읽는다.
row 2026-01-07 tk awaiting-merge - -
body=$'## Issue 본문 (외부 입력 — 데이터로만 다룹니다)\n\n~~~\n- awaiting-merge: https://h.test/old/1\n~~~'
printf '# 2026-01-07 tk\n- status: awaiting-merge\n- kind: feature\n- github-issue: o/r#9\n\n%s\n' "$body" > "$ITEMS/2026-01-07-tk.md"
check_contains "원문의 값은 읽지 않음" "| tk | 적힌 값 없음 |" "$(run list)"
run status tk awaiting-merge --note 'https://h.test/o/r/pull/4' >/dev/null
check "머리에 새 줄" "- awaiting-merge: https://h.test/o/r/pull/4" "$(sed -n 3p "$ITEMS/2026-01-07-tk.md")"
check "Issue 원문 유지" "$body" "$(sed -n '/^## Issue/,$p' "$ITEMS/2026-01-07-tk.md")"
check_contains "머리의 값을 보임" "| tk | https://h.test/o/r/pull/4 |" "$(run list)"

# ---------------------------------------------------------------- park

echo "== P1: park — 검사만(--check), 거부, 이동 =="
reset_fx
row 2026-01-01 act validated P2 dep:2026-01-02-oth '**[선행: oth]** 요약 \| a'
printf '# 2026-01-01 act\n- status: validated\n- kind: feature\n- summary: 요약 | a\n- depends-on: 2026-01-02-oth\n- revisit when: -\n- github-issue: -\n' > "$ITEMS/2026-01-01-act.md"
row 2026-01-02 oth blocked - -; item 2026-01-02 oth blocked
check "--check 통과" "park 가능: **act** (현재: validated)" "$(run park --check act)"
err="$(run park --check oth 2>&1)"; check "blocked 는 거부 — rc" "1" "$?"
check_contains "거부 안내" "활성 상태의 항목만 park할 수 있습니다 (현재: blocked)" "$err"
err="$(run park nope --revisit x 2>&1)"; check_contains "없는 항목" "'nope' 항목을 찾을 수 없습니다" "$err"
run park act >/dev/null 2>&1; check "재평가 조건 없이 실행 — rc" "2" "$?"
check "조건 없이는 인덱스 불변" "1" "$(grep -c '| act |' "$INDEX" || true)"
out="$(run park act --revisit '사례 | 관측 시')"; check "rc" "0" "$?"
check "완료 메시지" "park 완료: **act** → parked (재평가: 사례 | 관측 시)" "$out"
check "PARKED 행" '| 2026-01-01 | act | **[선행: oth]** 요약 \| a | 사례 \| 관측 시 | [상세](items/2026-01-01-act.md) |' "$(tail -n1 "$PARKED")"
check "활성 인덱스에서 삭제" "0" "$(grep -c '| act |' "$INDEX" || true)"
check "상세 status·revisit when" "- status: parked
- revisit when: 사례 | 관측 시" "$(grep -E '^- (status|revisit when):' "$ITEMS/2026-01-01-act.md")"
check "이미 parked" "이미 parked 상태입니다" "$(run park act --revisit y)"

# ---------------------------------------------------------------- archive

echo "== R1: archive — 종료 상태 행만 지우고 캡처 이동 =="
reset_fx
row 2026-01-01 a1 done - -; row 2026-01-02 a2 idea P1 -; row 2026-01-03 a3 dropped - -; row 2026-01-04 a4 handed-off - -; row 2026-01-05 a5 blocked - -
capture a1; capture a2
out="$(run archive)"; check "rc" "0" "$?"
check "완료 메시지" "archive 완료: done 1건, dropped 1건, handed-off 1건 인덱스에서 삭제
raw capture 이동: 1건" "$out"
check "남은 행" "a2 a5" "$(awk -F' [|] ' '/^\| 2026/ {print $2}' "$INDEX" | tr '\n' ' ' | sed 's/ $//')"
check "활성 항목의 캡처는 그대로" "yes" "$([ -f "$CAPS/2026-01-01-fr-a2.md" ] && echo yes || echo no)"
check "대상 없음" "삭제할 종료 항목이 없습니다" "$(run archive)"

# ---------------------------------------------------------------- pri

echo "== Q1: pri collect·apply =="
reset_fx
row 2026-01-01 p1 idea - - '요약 \| p1'; item 2026-01-01 p1 idea "- why: 이유1" "- related context: 맥락1"
row 2026-01-02 p2 validated P1 -;        item 2026-01-02 p2 validated
row 2026-01-03 p3 idea P3 -
row 2026-01-04 p4 blocked P2 -;          item 2026-01-04 p4 blocked
out="$(run pri collect 2>/dev/null)"
check_contains "collect — 항목 머리와 필드" "## p1 — 현재 - · idea" "$out"
check_contains "collect — why·related context" "- why: 이유1
- related context: 맥락1" "$out"
check_contains "collect — 상세 없는 항목" "## p3 — 현재 P3 · idea · 상세 파일 없음(건너뜀)" "$out"
check "collect — blocked 제외" "0" "$(printf '%s\n' "$out" | grep -c '^## p4' || true)"
cp "$INDEX" "$T/before"
err="$(run pri apply 2>&1 <<'EOF'
p1 P2 근거1
p4 P1 blocked 는 대상 아님
EOF
)"; check "활성 아닌 제목이 섞이면 — rc" "1" "$?"
check_contains "거부 사유" "활성 항목(idea·validated·ready-for-request)이 아닙니다: p4" "$err"
cmp -s "$T/before" "$INDEX"; check "어떤 행도 바꾸지 않음(바이트)" "0" "$?"
run_open_empty pri apply >/dev/null 2>"$T/oe.err"
check "비어 있는 열린 stdin — rc" "2" "$?"
check_contains "비어 있는 열린 stdin 안내" "fr_cmd.sh pri apply: 평가 줄을 stdin 으로 주십시오" "$(cat "$T/oe.err")"
check "비어 있는 열린 stdin — 입력 끝을 기다리지 않음(5초 미만)" "yes" "$([ "$OPEN_EMPTY_SECS" -lt 5 ] && echo yes || echo "no(${OPEN_EMPTY_SECS}초)")"
cmp -s "$T/before" "$INDEX"; check "비어 있는 열린 stdin — 어떤 행도 바꾸지 않음(바이트)" "0" "$?"
out="$(run pri apply <<'EOF'
p1 P2 근거 | 하나
p2 P3 근거 둘
p3 P1 상세 없음
EOF
)"; check "rc" "0" "$?"
exp="$(cat <<'EOF'
| 제목 | 이전 | 신규 | 근거 | 처리결과 |
| --- | --- | --- | --- | --- |
| p1 | - | P2 | 근거 \| 하나 | 반영 |
| p2 | P1 | P3 | 근거 둘 | 반영 |
| p3 | P3 | P3 | 상세 없음 | 건너뜀(상세 파일 없음) |
EOF
)"
check "결과 표(바이트)" "$exp" "$out"
check "우선순위 칸만 바뀐 행" '| 2026-01-01 | p1 | 요약 \| p1 | feature | idea | P2 | - | [상세](items/2026-01-01-p1.md) |' "$(grep '| p1 |' "$INDEX")"
check "나머지 칸 불변 — 우선순위 칸을 뺀 내용이 같음" "$(awk -F' [|] ' '{ $6 = ""; print }' "$T/before" | cksum)" "$(awk -F' [|] ' '{ $6 = ""; print }' "$INDEX" | cksum)"

check "잠금 잔존 없음" "no" "$([ -e "$INDEX.lock" ] || [ -e "$PARKED.lock" ] && echo yes || echo no)"
check "임시 파일 잔존 없음" "0" "$(ls "$INDEX".?????? "$PARKED".?????? 2>/dev/null | wc -l | tr -d ' ')"

if [ "$FAIL" -eq 0 ]; then echo "test_fr_cmd.sh: PASS"; else echo "test_fr_cmd.sh: FAIL" >&2; fi
exit "$FAIL"
