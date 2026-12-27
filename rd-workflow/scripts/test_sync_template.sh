#!/usr/bin/env bash
# test_sync_template.sh — sync_template.sh 타입 가드·버전 가드 단위 테스트 (self_test.sh가 실행)
# fixture: mktemp에 원격 대역 git repo와 프로젝트 구조를 구성 — 네트워크 불필요
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FAIL=0
WORK="$(mktemp -d)" || { echo "test_sync_template.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$WORK" && -d "$WORK" ]] || { echo "test_sync_template.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
trap 'rm -rf "$WORK"' EXIT

FULL_OLD="2026-07-01-120000"
FULL_NEW="2026-07-08-120000"
LITE_OLD="lite-2026-07-01-120000"
LITE_NEW="lite-2026-07-08-120000"

make_remote() { # make_remote <dir> <version값|-> ; '-'는 VERSION 파일 없음
  local dir="$1" ver="$2"
  mkdir -p "$dir/rd-workflow"
  [[ "$ver" != "-" ]] && printf '%s\n' "$ver" > "$dir/rd-workflow/VERSION"
  git -C "$dir" init --quiet
  git -C "$dir" -c user.email=t@t.t -c user.name=t add -A
  git -C "$dir" -c user.email=t@t.t -c user.name=t commit --quiet --allow-empty -m fixture
}

make_project() { # make_project <dir> <version값|->
  local dir="$1" ver="$2"
  mkdir -p "$dir/rd-workflow/scripts"
  cp "$SCRIPT_DIR/sync_template.sh" "$dir/rd-workflow/scripts/"
  [[ "$ver" != "-" ]] && printf '%s\n' "$ver" > "$dir/rd-workflow/VERSION"
}

run_sync() { # run_sync <proj> <remote> [flags...] — 결과를 $OUT/$RC에 저장
  local proj="$1" remote="$2"; shift 2
  OUT="$(bash "$proj/rd-workflow/scripts/sync_template.sh" "$remote" "$@" 2>&1)"; RC=$?
  if [[ "$RC" == "0" ]]; then
    # 통과 시 마지막 줄이 임시 clone 경로 — 테스트에서는 즉시 정리
    local clone_path
    clone_path="$(printf '%s\n' "$OUT" | tail -1)"
    [[ -d "$clone_path" ]] && rm -rf "$(dirname "$clone_path")"
  fi
}

expect() { # expect <설명> <기대RC> <포함문자열|-> [비포함문자열]
  local desc="$1" want_rc="$2" want_sub="$3" not_sub="${4:-}"
  local ok=1
  [[ "$RC" != "$want_rc" ]] && { echo "FAIL: $desc (exit $RC != $want_rc)"; ok=0; }
  if [[ "$want_sub" != "-" && "$OUT" != *"$want_sub"* ]]; then
    echo "FAIL: $desc (출력에 '$want_sub' 없음)"; ok=0
  fi
  if [[ -n "$not_sub" && "$OUT" == *"$not_sub"* ]]; then
    echo "FAIL: $desc (출력에 '$not_sub' 있음)"; ok=0
  fi
  if [[ "$ok" == "1" ]]; then echo "ok: $desc"; else FAIL=1; fi
}

# fixture 준비 -------------------------------------------------------------
make_remote "$WORK/r_lite" "$LITE_NEW"
make_remote "$WORK/r_lite_old" "$LITE_OLD"
make_remote "$WORK/r_full_new" "$FULL_NEW"
make_remote "$WORK/r_full_old" "$FULL_OLD"
make_remote "$WORK/r_bad" "v1.2.3"
make_project "$WORK/p_full_old" "$FULL_OLD"
make_project "$WORK/p_full_new" "$FULL_NEW"
make_project "$WORK/p_lite" "$LITE_NEW"
make_project "$WORK/p_novers" "-"

# 1. full 프로젝트 + lite 원격 → 타입 불일치 차단 (AC 1)
run_sync "$WORK/p_full_old" "$WORK/r_lite"
expect "full+lite 교차 차단" 1 "템플릿 타입 불일치"

# 2. lite 프로젝트 + full 원격 → 타입 불일치 차단, 다운그레이드 오진 없음 (AC 2)
run_sync "$WORK/p_lite" "$WORK/r_full_new"
expect "lite+full 교차 차단 (오진 메시지 없음)" 1 "템플릿 타입 불일치" "오래되었습니다"

# 3. full↔full 업그레이드 → 통과 (AC 3)
run_sync "$WORK/p_full_old" "$WORK/r_full_new"
expect "같은 타입 업그레이드 통과" 0 "버전 확인 통과"

# 4. full↔full 다운그레이드 → 차단 후 --force 통과 (AC 3)
run_sync "$WORK/p_full_new" "$WORK/r_full_old"
expect "같은 타입 다운그레이드 차단" 1 "오래되었습니다"
run_sync "$WORK/p_full_new" "$WORK/r_full_old" --force
expect "같은 타입 다운그레이드 --force 통과" 0 "-"

# 5. 로컬 VERSION 부재 → 타입 미확정 차단 (AC 4)
run_sync "$WORK/p_novers" "$WORK/r_full_new"
expect "로컬 VERSION 부재 차단" 1 "템플릿 타입을 확정할 수 없습니다"

# 6. 원격 VERSION 형식 불일치 → 타입 미확정 차단 (AC 4)
run_sync "$WORK/p_full_old" "$WORK/r_bad"
expect "형식 불일치 VERSION 차단" 1 "템플릿 타입을 확정할 수 없습니다"

# 7. 교차 + --allow-type-mismatch → 경고와 함께 통과 (AC 5 복구 경로)
run_sync "$WORK/p_full_old" "$WORK/r_lite" --allow-type-mismatch
expect "--allow-type-mismatch 우회 통과" 0 "경고: --allow-type-mismatch"

# 8. 교차 + --force만 → 여전히 차단 (--force 비우회, AC 5)
run_sync "$WORK/p_full_old" "$WORK/r_lite" --force
expect "--force는 타입 불일치 비우회" 1 "템플릿 타입 불일치"

# 9. same-type 다운그레이드 + --allow-type-mismatch → 여전히 차단 (플래그가 same-type 버전 가드 비우회)
run_sync "$WORK/p_full_new" "$WORK/r_full_old" --allow-type-mismatch
expect "same-type 다운그레이드는 --allow-type-mismatch 비우회" 1 "오래되었습니다"

# 10. lite↔lite 다운그레이드 → 차단 (같은 타입 내 lite 사전순 비교 정상 동작)
run_sync "$WORK/p_lite" "$WORK/r_lite_old"
expect "lite 같은 타입 다운그레이드 차단" 1 "오래되었습니다"

# --print-upstream ----------------------------------------------------------
# 순수 변환 경로 — 기존 run_sync/expect 픽스처와 무관하게 SCRIPT_UNDER_TEST 를 직접 호출한다.
SCRIPT_UNDER_TEST="$SCRIPT_DIR/sync_template.sh"
ok()    { printf '  ok   %s\n' "$1"; }
nok()   { FAIL=1; printf '  FAIL %s\n' "$1"; }
check() { if [[ "$2" == "$3" ]]; then ok "$1"; else nok "$1 (기대='$3' 실제='$2')"; fi; }

echo "== --print-upstream: URL 유도 행렬 =="
PU() { bash "$SCRIPT_UNDER_TEST" --print-upstream "$1" 2>/dev/null; }

check "https 기본"        "$(PU 'https://github.com/JuseongJee/review-driven-ai-workflow')"      "JuseongJee/review-driven-ai-workflow"
check "https .git"        "$(PU 'https://github.com/JuseongJee/review-driven-ai-workflow.git')"  "JuseongJee/review-driven-ai-workflow"
check "https trailing /"  "$(PU 'https://github.com/JuseongJee/review-driven-ai-workflow/')"     "JuseongJee/review-driven-ai-workflow"
check "https .git 및 /"   "$(PU 'https://github.com/JuseongJee/review-driven-ai-workflow.git/')" "JuseongJee/review-driven-ai-workflow"
check "ssh scp .git"      "$(PU 'git@github.com:JuseongJee/review-driven-ai-workflow.git')"      "JuseongJee/review-driven-ai-workflow"
check "ssh scp bare"      "$(PU 'git@github.com:JuseongJee/review-driven-ai-workflow')"          "JuseongJee/review-driven-ai-workflow"
check "lite https"        "$(PU 'https://github.com/JuseongJee/review-driven-ai-workflow-lite.git')" "JuseongJee/review-driven-ai-workflow-lite"
check "GHE https"         "$(PU 'https://ghe.example.com/example-org/review-driven-ai-workflow.git')"  "ghe.example.com/example-org/review-driven-ai-workflow"
check "GHE ssh"           "$(PU 'git@ghe.example.com:example-org/review-driven-ai-workflow.git')"      "ghe.example.com/example-org/review-driven-ai-workflow"
check "GHE lite ssh"      "$(PU 'git@ghe.example.com:example-org/review-driven-ai-workflow-lite.git')" "ghe.example.com/example-org/review-driven-ai-workflow-lite"

echo "== --print-upstream: credential 제거 =="
out="$(PU 'https://someuser:ghp_secrettoken@github.com/O/R.git')"
check "credential 제거"   "$out" "O/R"
case "$out" in *ghp_secret*) nok "토큰 유출";; *) ok "토큰 미유출";; esac

echo "== --print-upstream: 미지원 입력은 보류 =="
for bad in \
  'http://github.com/O/R' \
  'ftp://github.com/O/R' \
  'git://github.com/O/R' \
  'not-a-url' \
  '' \
  'https://github.com/OnlyOne' \
  'https://github.com/a/b/c' \
  'https://github.com/O/R?tab=readme' \
  'https://github.com/O/R#frag' \
  'https://github.com/O /R'
do
  out="$(PU "$bad")"; rc=$?
  if [[ -z "$out" && "$rc" -ne 0 ]]; then ok "미지원 보류: '${bad:-<빈값>}'"
  else nok "미지원 보류: '${bad:-<빈값>}' (출력='$out' rc=$rc)"; fi
done

echo "== --print-upstream: 부작용 없음 (격리 디렉토리 내용 fingerprint 비교) =="
ISO="$(mktemp -d)" || { echo "test_sync_template.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$ISO" && -d "$ISO" ]] || { echo "test_sync_template.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
( cd "$ISO" && mkdir -p sub && echo seed > sub/seed.txt )
# 크기만 비교하면 같은 길이로 내용이 바뀌는 부작용을 놓친다.
# cksum 은 macOS/Linux 공통이며 파일명 없이 "체크섬 크기" 를 낸다.
snap() { (cd "$1" && find . -type f | LC_ALL=C sort | while read -r f; do
           printf '%s %s\n' "$f" "$(cksum < "$f")"; done); }
before="$(snap "$ISO")"
( cd "$ISO" && PU 'https://github.com/O/R.git' >/dev/null )
after="$(snap "$ISO")"
check "작업 디렉토리 불변 (목록+내용)" "$after" "$before"

# 검사 자체가 변화를 잡는지 확인한다 — 같은 크기로 내용만 바꿔 본다.
printf 'SEED\n' > "$ISO/sub/seed.txt"
[[ "$(snap "$ISO")" != "$before" ]] && ok "fingerprint 가 동일 크기 변경을 잡음" \
                                    || nok "fingerprint 가 동일 크기 변경을 놓침"
rm -rf "$ISO"

# =============================================================================
# M008 hook 경로 표기 정규화 (AC 7 / spec §8) — `sync_template.sh migrate M008` 로 실행
# =============================================================================
# 마이그레이션 로직은 clone 의 스크립트(_tpl_migrate.py)가 정본입니다. 시험은 그 하위 명령을 부릅니다.
# source 한 fixture 함수(_tpl_test_common.sh)는 clone·프로젝트 만들기와 스크립트 복사를 맡습니다.
# shellcheck source=_tpl_test_common.sh
source "$SCRIPT_DIR/_tpl_test_common.sh"
echo "-- M008 hook 표기 정규화 --"
M8_DIR="$WORK/m008"; mkdir -p "$M8_DIR"
M8_CLONE="$M8_DIR/clone"
tpl_make_clone "$M8_CLONE" full
mig() { # mig <프로젝트> <clone> <인자...> — clone 의 스크립트를 프로젝트 cwd 로 실행 (stdout+stderr)
  local proj="$1" clone="$2"; shift 2
  ( cd "$proj" && bash "$clone/rd-workflow/scripts/sync_template.sh" migrate "$@" 2>&1 )
}
mig_detail() { # 세부 줄만, 앞 두 칸을 뗀다
  mig "$@" | sed -n 's/^  //p'
}

if true; then
  OLDP='bash rd-workflow/scripts/hooks/'
  NEWP='bash "${CLAUDE_PROJECT_DIR:-.}"/rd-workflow/scripts/hooks/'
  m8_mk() { mkdir -p "$M8_DIR/$1/.claude"; git -C "$M8_DIR/$1" init -q; cat > "$M8_DIR/$1/.claude/settings.json"; }
  m8_run() { mig "$M8_DIR/$1" "$M8_CLONE" M008; }
  m8_count() { grep -c -- "$2" "$M8_DIR/$1/.claude/settings.json" 2>/dev/null || true; }
  m8_items() { python3 -c "
import json,sys
h=json.load(open(sys.argv[1]))['hooks']
print(sum(len(g.get('hooks',[])) for gs in h.values() for g in gs))" "$M8_DIR/$1/.claude/settings.json"; }

  # F1 — 구 표기만 → 신 표기로, 건수 불변
  m8_mk F1 <<'J'
{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/session_start.sh"}]}],"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/pre_commit_archive_gate.sh"}]},{"matcher":"Edit","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/implementation_gate.sh"}]},{"matcher":"Write","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/implementation_gate.sh"}]}]}}
J
  m8_run F1 >/dev/null 2>&1 && rc=0 || rc=1
  check "F1 rc" "$rc" "0"
  check "F1 구 표기 잔존 0" "$(m8_count F1 '"command": "bash rd-workflow/')" "0"
  check "F1 항목 수 불변 (4)" "$(m8_items F1)" "4"
  # 정상 템플릿 구성(Edit·Write 에 같은 스크립트)은 중복이 아니므로 알림이 나오면 안 됩니다.
  if m8_run F1 2>&1 | grep -qF "알림"; then nok "F1 재실행에서 오탐 알림"; else ok "F1 정상 구성에 오탐 알림 없음"; fi

  # F2 — 신 표기만 → 무변경, **파일 재작성 없음**(mtime 불변)
  m8_mk F2 <<'J'
{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"bash \"${CLAUDE_PROJECT_DIR:-.}\"/rd-workflow/scripts/hooks/session_start.sh"}]}]}}
J
  m8_before="$(shasum -a 256 < "$M8_DIR/F2/.claude/settings.json")"
  m8_run F2 >/dev/null 2>&1 && rc=0 || rc=1
  check "F2 rc" "$rc" "0"
  check "F2 내용 무변경 (멱등)" "$(shasum -a 256 < "$M8_DIR/F2/.claude/settings.json")" "$m8_before"

  # F3 — 구+신 동시(이미 중복) → 하나로 접힘
  m8_mk F3 <<'J'
{"hooks":{"PreToolUse":[{"matcher":"Edit","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/implementation_gate.sh"},{"type":"command","command":"bash \"${CLAUDE_PROJECT_DIR:-.}\"/rd-workflow/scripts/hooks/implementation_gate.sh"}]}]}}
J
  m8_run F3 >/dev/null 2>&1
  check "F3 중복이 하나로 접힘" "$(m8_items F3)" "1"

  # F4 — 부가 필드가 다른 동일 triple → first-wins (처음 항목 전체가 살아남음)
  m8_mk F4 <<'J'
{"hooks":{"PreToolUse":[{"matcher":"Edit","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/implementation_gate.sh","timeout":11},{"type":"command","command":"bash \"${CLAUDE_PROJECT_DIR:-.}\"/rd-workflow/scripts/hooks/implementation_gate.sh","timeout":22}]}]}}
J
  m8_run F4 >/dev/null 2>&1
  check "F4 first-wins: 처음 항목의 timeout 생존" \
    "$(python3 -c "import json;print(json.load(open('$M8_DIR/F4/.claude/settings.json'))['hooks']['PreToolUse'][0]['hooks'][0].get('timeout'))")" "11"

  # F5 — 프로젝트 고유 hook 은 내용·순서 모두 보존
  m8_mk F5 <<'J'
{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash scripts/my_own_zzfx.sh"},{"type":"command","command":"bash rd-workflow/scripts/hooks/pre_commit_archive_gate.sh"}]}]}}
J
  m8_run F5 >/dev/null 2>&1
  check "F5 고유 hook 이 첫 자리에 그대로" \
    "$(python3 -c "import json;print(json.load(open('$M8_DIR/F5/.claude/settings.json'))['hooks']['PreToolUse'][0]['hooks'][0]['command'])")" \
    "bash scripts/my_own_zzfx.sh"
  check "F5 항목 수 불변 (2)" "$(m8_items F5)" "2"

  # F5b — **`command` 가 없는 프로젝트 고유 item 이 보존돼야 합니다.**
  # 이 item 들은 모두 key=null 로 접혀 같은 group 의 두 번째부터 조용히 삭제됐습니다
  # (사용자 hook 이 사라지는 데이터 손실).
  m8_mk F5b <<'J'
{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/pre_commit_archive_gate.sh"},{"type":"prompt","prompt":"A"},{"type":"agent","prompt":"B"}]}]}}
J
  m8_run F5b >/dev/null 2>&1 && rc=0 || rc=1
  check "F5b rc" "$rc" "0"
  check "F5b 항목 수 보존 (3)" "$(m8_items F5b)" "3"
  check "F5b 비-command item 이 순서·내용 그대로" \
    "$(python3 -c "
import json
h=json.load(open('$M8_DIR/F5b/.claude/settings.json'))['hooks']['PreToolUse'][0]['hooks']
print('|'.join('%s:%s' % (i.get('type'), i.get('prompt','-')) for i in h[1:]))")" \
    "prompt:A|agent:B"
  check "F5b command item 은 정규화됨" \
    "$(python3 -c "
import json
h=json.load(open('$M8_DIR/F5b/.claude/settings.json'))['hooks']['PreToolUse'][0]['hooks']
print('yes' if 'CLAUDE_PROJECT_DIR' in h[0]['command'] else 'no')")" "yes"
  # 비-command item 이 **여럿이어도** 하나도 사라지지 않아야 합니다 (key 충돌 회귀).
  m8_mk F5c <<'J'
{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"prompt","prompt":"A"},{"type":"prompt","prompt":"B"},{"type":"prompt","prompt":"C"}]}]}}
J
  m8_before="$(shasum -a 256 < "$M8_DIR/F5c/.claude/settings.json")"
  m8_run F5c >/dev/null 2>&1 && rc=0 || rc=1
  check "F5c rc" "$rc" "0"
  check "F5c 비-command item 3개 전부 보존" "$(m8_items F5c)" "3"
  check "F5c 무변경이므로 재작성 없음" "$(shasum -a 256 < "$M8_DIR/F5c/.claude/settings.json")" "$m8_before"

  # F6 — 빈 hooks / hooks 키 부재 → 무변경, rc=0
  m8_mk F6a <<'J'
{"hooks":{}}
J
  m8_run F6a >/dev/null 2>&1 && rc=0 || rc=1; check "F6a 빈 hooks rc" "$rc" "0"
  m8_mk F6b <<'J'
{"permissions":{"allow":[]}}
J
  m8_run F6b >/dev/null 2>&1 && rc=0 || rc=1; check "F6b hooks 키 부재 rc" "$rc" "0"

  # F7 — 유효 JSON 이지만 hooks 타입 이상 → **원본 불변 + 실패** (write-before-validate 방지)
  m8_mk F7 <<'J'
{"hooks":"oops"}
J
  m8_before="$(shasum -a 256 < "$M8_DIR/F7/.claude/settings.json")"
  m8_run F7 >/dev/null 2>&1 && rc=0 || rc=1
  check "F7 타입 이상 → 실패" "$rc" "1"
  check "F7 원본 byte 불변" "$(shasum -a 256 < "$M8_DIR/F7/.claude/settings.json")" "$m8_before"

  # F8 — 정상 변환 후 **쓰기·교체 실패 주입** → rc≠0 + 원본 불변 + 임시 파일 잔존 없음.
  # F7 과 다른 것을 봅니다: F7 은 "검증 전에 쓰지 않는가", F8 은 "쓰다 실패해도 원본이 남는가".
  m8_mk F8 <<'J'
{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/session_start.sh"}]}]}}
J
  m8_before="$(shasum -a 256 < "$M8_DIR/F8/.claude/settings.json")"
  chmod 500 "$M8_DIR/F8/.claude"
  m8_run F8 >/dev/null 2>&1 && rc=0 || rc=1
  check "F8 교체 실패 → rc≠0" "$rc" "1"
  check "F8 원본 byte 불변" "$(shasum -a 256 < "$M8_DIR/F8/.claude/settings.json")" "$m8_before"
  check "F8 임시 파일 잔존 없음" "$(ls -A "$M8_DIR/F8/.claude" | grep -c 'm008' || true)" "0"
  chmod 700 "$M8_DIR/F8/.claude"

  # 같은 matcher 에 group 이 여럿이면 접지 않고 **알림만** 냅니다 (group 경계 보존).
  m8_mk FG <<'J'
{"hooks":{"PreToolUse":[{"matcher":"Edit","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/implementation_gate.sh"}]},{"matcher":"Edit","hooks":[{"type":"command","command":"bash \"${CLAUDE_PROJECT_DIR:-.}\"/rd-workflow/scripts/hooks/implementation_gate.sh"}]}]}}
J
  if m8_run FG 2>&1 | grep -qF "알림"; then ok "같은 matcher 다중 group → 알림"; else nok "같은 matcher 다중 group 인데 알림이 없습니다"; fi
  check "같은 matcher 다중 group 은 접지 않음 (2건 유지)" "$(m8_items FG)" "2"

  # --- 종단: 정규화 → M003 --------------------------------------------------
  # 정규화 단독 결과만 보면 M003 이 뒤에서 다시 중복을 만드는지 알 수 없습니다.
  # 유일성 축은 command 가 아니라 **(event, matcher, command) triple** 입니다 — 템플릿은
  # `implementation_gate.sh` 를 Edit·Write 두 matcher 에 등록하므로 command 축으로 보면
  # 정상 구성이 중복으로 잡힙니다.
  M8_TPL="${SCRIPT_DIR}/../../.claude/settings.json"
  # 템플릿 정본 저장소에서는 루트 settings.json 이 루트 전용 hook 을 더 가져 소비 프로젝트의
  # 구성과 다릅니다. 소비 프로젝트가 받는 정본(_ROOT_FILES)이 있으면 그쪽을 기준으로 합니다.
  [[ -f "${SCRIPT_DIR}/../../_ROOT_FILES/.claude/settings.json" ]] && M8_TPL="${SCRIPT_DIR}/../../_ROOT_FILES/.claude/settings.json"
  if [[ ! -f "$M8_TPL" ]]; then
    ok "템플릿 settings.json 없음 — 종단 검증 건너뜀 (설치본)"
  else
    mkdir -p "$M8_CLONE/.claude"; cp "$M8_TPL" "$M8_CLONE/.claude/settings.json"
    # 기대값은 템플릿 settings 에서 계산합니다. 템플릿에 hook 을 더할 때마다 숫자를 손으로 고치지 않게
    # 하려는 것입니다(FR sync-test-gate-count-derived). 분류는 m8_end 와 같습니다.
    # M8_NG = 템플릿 gate hook triple 수, M8_NS = 템플릿 감시 항목 수. fixture 의 gate triple 은 5건 고정입니다.
    read -r M8_NG M8_NS < <(M8F="$M8_TPL" python3 -c "
import json,os
h=json.load(open(os.environ['M8F']))['hooks']
cmds=[it.get('command','') for gs in h.values() for g in gs for it in g.get('hooks',[])]
sen=[c for c in cmds if c.startswith(': rd-hook-sentinel')]
print(sum(1 for c in cmds if not c.startswith(': rd-hook-sentinel') and 'rd-workflow/scripts/hooks/' in c), len(sen))") \
      || nok "템플릿 settings 의 hook 개수 계산 실패"
    m8_end() { # m8_end <케이스> — stdout: "<gate 추가> <감시 추가> <gate hook 수> <triple 유일> <고유 hook 수>"
      # 감시 항목 = command 가 ": rd-hook-sentinel" 로 시작. gate 집계에서 뺍니다.
      local c="$1" added before after
      before="$(M8F="$M8_DIR/$c/.claude/settings.json" python3 -c "
import json,os
h=json.load(open(os.environ['M8F']))['hooks']
print(sum(1 for gs in h.values() for g in gs for it in g.get('hooks',[]) if it.get('command','').startswith(': rd-hook-sentinel')))")"
      added="$(mig "$M8_DIR/$c" "$M8_CLONE" M003 | sed -n 's/^  M003: added //p')"
      added="${added:-0}"
      python3 -c "
import json,collections,sys
h=json.load(open('$M8_DIR/$c/.claude/settings.json'))['hooks']
tri=[(ev,json.dumps(g.get('matcher')),it['command']) for ev,gs in h.items() for g in gs for it in g.get('hooks',[])]
sen=[t for t in tri if t[2].startswith(': rd-hook-sentinel')]
rest=[t for t in tri if not t[2].startswith(': rd-hook-sentinel')]
tpl=[t for t in rest if 'rd-workflow/scripts/hooks/' in t[2]]
own=[t for t in rest if 'rd-workflow/scripts/hooks/' not in t[2]]
old=[t for t in tpl if t[2].startswith('bash rd-workflow/')]
uniq=all(v==1 for v in collections.Counter(tpl).values()) and not old
sadd=len(sen)-$before
print($added-sadd, sadd, len(tpl), 'yes' if uniq else 'no', len(own))"
    }
    m8_mk E1 <<'J'
{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/session_start.sh"}]}],"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/pre_commit_archive_gate.sh"},{"type":"command","command":"bash rd-workflow/scripts/hooks/headless_background_gate.sh"}]},{"matcher":"Edit","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/implementation_gate.sh"}]},{"matcher":"Write","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/implementation_gate.sh"}]}]}}
J
    m8_run E1 >/dev/null 2>&1
    check "종단 E1 (구 표기 5건, 템플릿 gate ${M8_NG}건·감시 ${M8_NS}건): gate 추가 $((M8_NG - 5)) / 감시 추가 ${M8_NS} / gate hook ${M8_NG} / triple 유일 / 고유 0" "$(m8_end E1)" "$((M8_NG - 5)) ${M8_NS} ${M8_NG} yes 0"

    # 재실행 무변경(AC4): 같은 JSON 의미를 indent=4 로 다시 써서 무조건 재쓰기를 해시로 드러냅니다.
    M8F="$M8_DIR/E1/.claude/settings.json" python3 -c 'import json,os;p=os.environ["M8F"];d=json.load(open(p));json.dump(d,open(p,"w"),indent=4,ensure_ascii=False)'
    m8_h1="$(shasum -a 256 < "$M8_DIR/E1/.claude/settings.json")"
    check "종단 E1 2회차 → M003 해당 없음" "$(mig_detail "$M8_DIR/E1" "$M8_CLONE" M003 | head -1)" "M003: 해당 없음"
    check "종단 E1 2회차 파일 불변" "$(shasum -a 256 < "$M8_DIR/E1/.claude/settings.json")" "$m8_h1"

    # 실패 시 무변경: 앞 event 는 추가 대상이 있고 뒤 event 가 잘못된 형식이라 부분 쓰기를 잡습니다.
    m8_mk EF <<'J'
{"hooks":{"SessionStart":[{"hooks":[]}],"Stop":[{"hooks":"oops"}]}}
J
    m8_before="$(shasum -a 256 < "$M8_DIR/EF/.claude/settings.json")"
    m8_out="$(mig "$M8_DIR/EF" "$M8_CLONE" M003)" && m8_rc=0 || m8_rc=1
    check "M003 형식 오류 → 실패" "$m8_rc" "1"
    check "M003 형식 오류 → 실패 안내" "$(printf '%s\n' "$m8_out" | grep -c '^  M003 실패')" "1"
    check "M003 형식 오류 → 원본 byte 불변" "$(shasum -a 256 < "$M8_DIR/EF/.claude/settings.json")" "$m8_before"

    m8_mk E2 <<'J'
{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/session_start.sh"},{"type":"command","command":"bash \"${CLAUDE_PROJECT_DIR:-.}\"/rd-workflow/scripts/hooks/session_start.sh"}]}],"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash scripts/my_own_zzfx.sh"},{"type":"command","command":"bash rd-workflow/scripts/hooks/pre_commit_archive_gate.sh"},{"type":"command","command":"bash \"${CLAUDE_PROJECT_DIR:-.}\"/rd-workflow/scripts/hooks/pre_commit_archive_gate.sh"},{"type":"command","command":"bash rd-workflow/scripts/hooks/headless_background_gate.sh"}]},{"matcher":"Edit","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/implementation_gate.sh"}]},{"matcher":"Write","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/implementation_gate.sh"}]}]}}
J
    m8_run E2 >/dev/null 2>&1
    check "종단 E2 (이미 중복 8건 + 고유 hook, 템플릿 gate ${M8_NG}건·감시 ${M8_NS}건): gate 추가 $((M8_NG - 5)) / 감시 추가 ${M8_NS} / gate hook ${M8_NG} / triple 유일 / 고유 1" "$(m8_end E2)" "$((M8_NG - 5)) ${M8_NS} ${M8_NG} yes 1"

    # **대조군 — 정규화를 건너뛰면 M003 이 실제로 중복을 만듭니다.** 이 케이스가 없으면
    # 위 두 단언이 "M003 은 원래 아무것도 안 한다" 와 구분되지 않습니다.
    m8_mk E3 <<'J'
{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/session_start.sh"}]}],"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/pre_commit_archive_gate.sh"},{"type":"command","command":"bash rd-workflow/scripts/hooks/headless_background_gate.sh"}]},{"matcher":"Edit","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/implementation_gate.sh"}]},{"matcher":"Write","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/implementation_gate.sh"}]}]}}
J
    check "대조군 E3 (정규화 없이 M003, 템플릿 gate ${M8_NG}건·감시 ${M8_NS}건): gate 추가 ${M8_NG} / 감시 추가 ${M8_NS} / gate hook $((M8_NG + 5)) / triple 유일 아님" "$(m8_end E3)" "${M8_NG} ${M8_NS} $((M8_NG + 5)) no 0"
  fi
fi

# --- M009: 보존 파일 정의 문구 마이그레이션 --------------------------------
# `migrate M009` 를 fixture 에 실제로 실행한다.
# 정적 문구 검사로 대체하지 않는다 (spec D1).
M9_DIR="$(mktemp -d)" || { echo "test_sync_template.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$M9_DIR" && -d "$M9_DIR" ]] || { echo "test_sync_template.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }


# 구형 FUTURE_REQUESTS.md (blocked 없음, 인덱스 항목 1건)
m9_fixture() { # $1=케이스명
  local d="$M9_DIR/$1/rd-workflow-workspace/backlog"
  mkdir -p "$d"; git -C "$M9_DIR/$1" init -q
  cat > "$d/FUTURE_REQUESTS.md" <<'FR'
# FUTURE_REQUESTS

## 상태 값

- `idea`: 아직 검증 안 됨
- `validated`: 필요성 확인, 우선순위 아님
- `ready-for-request`: REQUEST.md로 바로 올릴 수 있음
- `parked`: 검토 완료, 지금은 안 함
- `done` / `dropped`: 인덱스에서 삭제

## 파일 분리

- **이 파일**: 활성 항목(idea, validated, ready-for-request)
- **`FUTURE_REQUESTS_PARKED.md`**: 보류 항목 (parked)
- **`items/`**: 상세 파일

## 인덱스

| 날짜 | 제목 |
|------|------|
| 2026-01-01 | sample-item |
FR
}

m9_run() { mig "$M9_DIR/$1" "$M8_CLONE" M009; }
m9_fr() { echo "$M9_DIR/$1/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md" ; }

echo "== M009: 정상 변환 =="
m9_fixture N1
m9_run N1 > "$M9_DIR/n1.out" 2>&1
check "N1 1회차 종료코드 0" "$?" "0"
check "N1 상태 값에 blocked" \
  "$(grep -c '^- `blocked`:' "$(m9_fr N1)")" "1"
check "N1 blocked 가 done 앞" \
  "$(awk '/^- `blocked`:/{b=NR} /^- `done`/{d=NR} END{print (b<d)?"yes":"no"}' "$(m9_fr N1)")" "yes"
check "N1 파일 분리에 canonical 행" \
  "$(grep -c '^- \*\*`blocked` 항목\*\*:' "$(m9_fr N1)")" "1"
check "N1 파일 분리 grep -A4 판정 통과 (test_fr_blocked_status 기준)" \
  "$(grep -A4 '## 파일 분리' "$(m9_fr N1)" | grep -c 'blocked')" "1"
check "N1 인덱스 행 보존" \
  "$(grep -c '^| 2026-01-01 | sample-item |' "$(m9_fr N1)")" "1"
check "N1 임시 파일 잔여 없음" \
  "$(find "$M9_DIR/N1/rd-workflow-workspace/backlog" -name '.FUTURE_REQUESTS.md.m009.*' | wc -l | tr -d ' ')" "0"

# 섹션에 "blocked" 를 언급하는 **메모만** 있고 정식 항목이 없는 경우 — 삽입해야 한다.
# substring 판정이면 여기서 건너뛰어 거짓 성공이 된다.
m9_fixture N2
python3 - "$(m9_fr N2)" <<'M9N2'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace("- `parked`: 검토 완료, 지금은 안 함",
              "- `parked`: 검토 완료, 지금은 안 함\n- (메모) blocked 는 아직 미지원")
s = s.replace("- **`items/`**: 상세 파일",
              "- **`items/`**: 상세 파일\n- (메모) blocked 관련 정리 필요")
open(p, "w", encoding="utf-8").write(s)
M9N2
m9_run N2 > "$M9_DIR/n2.out" 2>&1
check "N2 메모만 있어도 종료코드 0" "$?" "0"
check "N2 상태 값에 canonical 행 삽입" \
  "$(grep -c '^- `blocked`:' "$(m9_fr N2)")" "1"
check "N2 파일 분리에 canonical 행 삽입" \
  "$(grep -c '^- \*\*`blocked` 항목\*\*:' "$(m9_fr N2)")" "1"
check "N2 기존 메모 보존" \
  "$(grep -c '(메모) blocked 는 아직 미지원' "$(m9_fr N2)")" "1"

echo "== M009: 멱등 (2회차 무변경) =="
cp "$(m9_fr N1)" "$M9_DIR/n1.after1"
m9_run N1 > "$M9_DIR/n1.out2" 2>&1
check "N1 2회차 종료코드 0" "$?" "0"
check "N1 2회차 전체 diff 공백" \
  "$(diff "$M9_DIR/n1.after1" "$(m9_fr N1)" | wc -l | tr -d ' ')" "0"

echo "== M009: 배포본 형태 인정·옛 인덱스의 「파일 분리」 보충 =="
# 배포본 「파일 분리」 는 「이 파일」 행 본문에 blocked 서술을 품는다. 이 인덱스에 전용 행을 더하면 서술이 두 번 남는다
# (배포본 문구를 손으로 옮긴 뒤 다시 돌린 경우와 신규 부트스트랩 인덱스).
DIST_SPLIT='- **이 파일**: 활성 항목(idea, validated, ready-for-request) + set-aside 된 `blocked` 항목. `blocked` 은 인덱스에 **잔류**하되 auto-pick·`/fr pri`·`/fr push` 대상에서 제외되고 `/fr list` 에는 set-aside 요약으로만 표기된다 (parked 처럼 별도 파일로 이동하지 않음)'
m9_fixture D1
DIST_SPLIT="$DIST_SPLIT" python3 - "$(m9_fr D1)" <<'M9D1'
import os, sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = s.replace("- **이 파일**: 활성 항목(idea, validated, ready-for-request)", os.environ["DIST_SPLIT"])
s = s.replace("- `done` / `dropped`", "- `blocked`: 무인 드레인(ralph)이 중단조건에 걸려 set-aside 한 항목.\n- `done` / `dropped`")
open(p, "w", encoding="utf-8").write(s)
M9D1
cp "$(m9_fr D1)" "$M9_DIR/d1.before"
m9_run D1 > "$M9_DIR/d1.out" 2>&1
check "D1 배포본 형태 → 종료코드 0" "$?" "0"
check "D1 배포본 형태 → 파일 무변경" "$(diff "$M9_DIR/d1.before" "$(m9_fr D1)" | wc -l | tr -d ' ')" "0"
check "D1 해당 없음 출력" "$(grep -q '^  M009: 두 섹션에 이미 blocked 서술' "$M9_DIR/d1.out" && echo yes || echo no)" "yes"

# 옛 인덱스 — 「## 파일 분리」 절 자체가 없다. 배포본 절을 옮겨 넣고, 전용 행은 더하지 않는다.
M9_CLONE="$M9_DIR/clone-with-fr"
cp -R "$M8_CLONE" "$M9_CLONE"
mkdir -p "$M9_CLONE/rd-workflow-workspace/backlog"
cat > "$M9_CLONE/rd-workflow-workspace/backlog/FUTURE_REQUESTS.md" <<FR
# FUTURE_REQUESTS

## 상태 값

- \`idea\`: 아직 검증 안 됨

## 파일 분리

$DIST_SPLIT
- **\`FUTURE_REQUESTS_PARKED.md\`**: 보류 항목 (parked)

## 항목 템플릿

## 인덱스
FR
m9_fixture D2
python3 - "$(m9_fr D2)" <<'M9D2'
import re, sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
s = re.sub(r"## 파일 분리\n.*?(?=## 인덱스)", "", s, flags=re.S)
open(p, "w", encoding="utf-8").write(s)
M9D2
check "D2 전제: 파일 분리 절 없음" "$(grep -c '^## 파일 분리' "$(m9_fr D2)")" "0"
mig "$M9_DIR/D2" "$M9_CLONE" M009 > "$M9_DIR/d2.out" 2>&1
check "D2 옛 인덱스 → 종료코드 0" "$?" "0"
check "D2 파일 분리 절 1개" "$(grep -c '^## 파일 분리$' "$(m9_fr D2)")" "1"
check "D2 파일 분리가 인덱스 앞" \
  "$(awk '/^## 파일 분리$/{a=NR} /^## 인덱스$/{b=NR} END{print (a&&a<b)?"yes":"no"}' "$(m9_fr D2)")" "yes"
check "D2 blocked 서술 한 번 (배포본 행)" "$(grep -c '인덱스에 \*\*잔류\*\*' "$(m9_fr D2)")" "1"
check "D2 전용 행 더하지 않음" "$(grep -c '^- \*\*`blocked` 항목\*\*:' "$(m9_fr D2)")" "0"
check "D2 상태 값 blocked 삽입" "$(grep -c '^- `blocked`:' "$(m9_fr D2)")" "1"
cp "$(m9_fr D2)" "$M9_DIR/d2.after1"
mig "$M9_DIR/D2" "$M9_CLONE" M009 > /dev/null 2>&1
check "D2 2회차 무변경" "$(diff "$M9_DIR/d2.after1" "$(m9_fr D2)" | wc -l | tr -d ' ')" "0"

echo "== M009: fail-safe =="
# 헤딩 부재 — sed -i 를 쓰지 않는다 (spec D9: 신규 코드에 BSD 비호환 구문 금지)
m9_fixture F1
python3 - "$(m9_fr F1)" <<'M9F1'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read().replace("## 파일 분리", "## 파일 분리 (프로젝트 변형)")
open(p, "w", encoding="utf-8").write(s)
M9F1
cp "$(m9_fr F1)" "$M9_DIR/f1.before"
m9_run F1 > "$M9_DIR/f1.out" 2>&1
check "F1 헤딩 부재 → 종료코드 1" "$?" "1"
check "F1 파일 무변경" \
  "$(diff "$M9_DIR/f1.before" "$(m9_fr F1)" | wc -l | tr -d ' ')" "0"
check "F1 원인 출력" "$(grep -c '헤딩이 0개' "$M9_DIR/f1.out")" "1"
check "F1 조치 출력" "$(grep -c '조치:' "$M9_DIR/f1.out")" "1"

# 헤딩 중복
m9_fixture F2
printf '\n## 상태 값\n\n- 중복 섹션\n' >> "$(m9_fr F2)"
cp "$(m9_fr F2)" "$M9_DIR/f2.before"
m9_run F2 > "$M9_DIR/f2.out" 2>&1
check "F2 헤딩 중복 → 종료코드 1" "$?" "1"
check "F2 파일 무변경" \
  "$(diff "$M9_DIR/f2.before" "$(m9_fr F2)" | wc -l | tr -d ' ')" "0"

# 대상 파일 부재 — 해당 없음으로 성공 종료
mkdir -p "$M9_DIR/F3"; git -C "$M9_DIR/F3" init -q
mig "$M9_DIR/F3" "$M8_CLONE" M009 > "$M9_DIR/f3.out" 2>&1
check "F3 대상 파일 부재 → 종료코드 0" "$?" "0"
check "F3 해당 없음 출력" "$(grep -c '^  M009: .*해당 없음' "$M9_DIR/f3.out")" "1"

rm -rf "$M9_DIR"

# --- M015: 템플릿 permissions.allow 부재 규칙 추가 -------------------------
# `migrate M015` 를 fixture 에 실제로 실행한다 (M009 와 같은 방식).
M15_DIR="$(mktemp -d)" || { echo "test_sync_template.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$M15_DIR" && -d "$M15_DIR" ]] || { echo "test_sync_template.sh: 임시 디렉터리 경로 검증 실패" >&2; exit 1; }
M15_TPL="$SCRIPT_DIR/../../.claude/settings.json"
[[ -f "$SCRIPT_DIR/../../_ROOT_FILES/.claude/settings.json" ]] && M15_TPL="$SCRIPT_DIR/../../_ROOT_FILES/.claude/settings.json"
if [[ ! -f "$M15_TPL" ]]; then
  ok "템플릿 settings 없음 — M015 검증 건너뜀"
else

echo "== M015: permissions.allow 부재 규칙 추가 =="
m15_mk() { mkdir -p "$M15_DIR/$1/.claude"; git -C "$M15_DIR/$1" init -q; cat > "$M15_DIR/$1/.claude/settings.json"; }
M15_CLONE="$M15_DIR/clone"; tpl_make_clone "$M15_CLONE" full; mkdir -p "$M15_CLONE/.claude"; cp "$M15_TPL" "$M15_CLONE/.claude/settings.json"
m15_run() { mig_detail "$M15_DIR/$1" "$M15_CLONE" M015; }
m15_f() { echo "$M15_DIR/$1/.claude/settings.json"; }
m15_get() { python3 -c "
import json,sys
d=json.load(open(sys.argv[1]))
for k in sys.argv[3:]: d=d.get(k) if isinstance(d,dict) else None
print(json.dumps(d,sort_keys=True))" "$(m15_f "$1")" x "${@:2}"; }
m15_tpl_allow="$(python3 -c "
import json,sys
print(json.dumps(json.load(open(sys.argv[1]))['permissions']['allow']))" "$M15_TPL")"

m15_mk K1 <<'J'
{"hooks":{}}
J
check "K1 키 부재 → added 10" "$(m15_run K1 | head -1)" "M015: added 10"
check "K1 allow = 템플릿 10건(순서 동일)" "$(m15_get K1 permissions allow)" "$m15_tpl_allow"
check "K1 hooks 불변" "$(m15_get K1 hooks)" "{}"

m15_mk K2 <<'J'
{"permissions":{"deny":["Bash(rm:*)"],"ask":["Bash(git push:*)"]},"hooks":{}}
J
check "K2 allow 만 없음 → added 10" "$(m15_run K2 | head -1)" "M015: added 10"
check "K2 deny 불변" "$(m15_get K2 permissions deny)" '["Bash(rm:*)"]'
check "K2 ask 불변" "$(m15_get K2 permissions ask)" '["Bash(git push:*)"]'

m15_mk P1 <<'J'
{"permissions":{"allow":["Bash(npm test)","Bash(bash rd-workflow/scripts/self_test.sh:*)"],"deny":["Bash(bash rd-workflow/scripts/build.sh:*)"],"ask":["Bash(git push:*)"],"defaultMode":"default"},"hooks":{}}
J
check "P1 기존 2건 중 1건 겹침 → added 9" "$(m15_run P1 | head -1)" "M015: added 9"
check "P1 allow = 기존 2건 + 나머지 9건(템플릿 순서)" "$(m15_get P1 permissions allow)" \
  "$(python3 -c "
import json,sys
t=json.loads(sys.argv[1]); ex=['Bash(npm test)','Bash(bash rd-workflow/scripts/self_test.sh:*)']
print(json.dumps(ex+[r for r in t if r not in ex]))" "$m15_tpl_allow")"
check "P1 deny 불변" "$(m15_get P1 permissions deny)" '["Bash(bash rd-workflow/scripts/build.sh:*)"]'
check "P1 ask 불변" "$(m15_get P1 permissions ask)" '["Bash(git push:*)"]'
check "P1 defaultMode 불변" "$(m15_get P1 permissions defaultMode)" '"default"'

for c in K1 K2 P1; do
  cp "$(m15_f $c)" "$M15_DIR/$c.after1"
  check "$c 2회차 → 해당 없음" "$(m15_run $c | head -1)" "M015: 해당 없음"
  check "$c 2회차 바이트 동일" "$(cmp -s "$M15_DIR/$c.after1" "$(m15_f $c)" && echo same || echo diff)" "same"
done

m15_mk T1 <<'J'
{"permissions":null,"hooks":{}}
J
m15_mk T2 <<'J'
{"permissions":{"allow":{}},"hooks":{}}
J
for c in T1 T2; do
  cp "$(m15_f $c)" "$M15_DIR/$c.before"
  check "$c 타입 이상 → M015 실패 출력" "$(m15_run $c | grep -c 'M015 실패')" "1"
  check "$c 바이트 불변" "$(cmp -s "$M15_DIR/$c.before" "$(m15_f $c)" && echo same || echo diff)" "same"
done
if [[ "$(id -u)" == "0" ]]; then
  ok "root 실행 — 저장 실패 케이스 건너뜀"
else
  m15_mk W15 <<'J'
{"hooks":{}}
J
  m15_sha_before="$(shasum -a 256 "$(m15_f W15)" | cut -d' ' -f1)"
  chmod 555 "$M15_DIR/W15/.claude"
  m15_w_out="$(mig "$M15_DIR/W15" "$M15_CLONE" M015)"; m15_w_rc=$?
  chmod 755 "$M15_DIR/W15/.claude"
  check "W15 저장 실패 → exit 1" "$m15_w_rc" "1"
  check "W15 저장 실패 → M015 실패 출력" "$(printf '%s\n' "$m15_w_out" | grep -c '^  M015 실패:')" "1"
  check "W15 저장 실패 → settings byte 불변" "$(shasum -a 256 "$(m15_f W15)" | cut -d' ' -f1)" "$m15_sha_before"
fi
# 심링크된 settings.json — 링크를 지키고 링크 대상을 고쳐야 공유 설정이 끊기지 않습니다.
mkdir -p "$M15_DIR/L15/.claude"; git -C "$M15_DIR/L15" init -q
printf '%s\n' '{"hooks":{}}' > "$M15_DIR/L15/shared.json"
chmod 644 "$M15_DIR/L15/shared.json"
ln -s ../shared.json "$M15_DIR/L15/.claude/settings.json"
check "L15 심링크 → added 10" "$(m15_run L15 | head -1)" "M015: added 10"
check "L15 settings.json 은 여전히 심링크" "$([[ -L "$(m15_f L15)" ]] && echo link || echo file)" "link"
check "L15 링크 대상에 allow 10건" "$(python3 -c "import json,sys; print(len(json.load(open(sys.argv[1]))['permissions']['allow']))" "$M15_DIR/L15/shared.json")" "10"
check "L15 링크 대상 권한 유지(644)" "$(python3 -c "import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))" "$M15_DIR/L15/shared.json")" "0o644"
fi
trash "$M15_DIR" 2>/dev/null || true

# --- M005: 템플릿 유래 stale hook 제거 + 저장 실패 -----------------------

M5_DIR="$(mktemp -d)" || { echo "test_sync_template.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$M5_DIR" && -d "$M5_DIR" ]] || { echo "test_sync_template.sh: 임시 디렉터리 경로 검증 실패" >&2; exit 1; }
if true; then
echo "== M005: stale hook 제거 =="

tpl_make_clone "$M5_DIR/clone" full
mkdir -p "$M5_DIR/clone/.claude" "$M5_DIR/clone/rd-workflow/scripts/hooks"
echo '{"hooks":{}}' > "$M5_DIR/clone/.claude/settings.json"
m5_mk() { mkdir -p "$M5_DIR/$1/.claude"; git -C "$M5_DIR/$1" init -q; cat > "$M5_DIR/$1/.claude/settings.json"; }
m5_run() { mig "$M5_DIR/$1" "$M5_DIR/clone" M005; }
m5_json='{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/zzfx_gone.sh"},{"type":"command","command":"bash scripts/own_hook.sh"}]}]}}'
printf '%s\n' "$m5_json" | m5_mk R1
check "M005 R1 → removed 1줄" "$(m5_run R1 | grep -c '^  removed: PreToolUse')" "1"
check "M005 R1 프로젝트 고유 hook 유지" "$(python3 -c "
import json,sys
d=json.load(open(sys.argv[1]))
print(json.dumps([h['command'] for g in d['hooks']['PreToolUse'] for h in g['hooks']]))" "$M5_DIR/R1/.claude/settings.json")" '["bash scripts/own_hook.sh"]'

if [[ "$(id -u)" == "0" ]]; then
  ok "root 실행 — 저장 실패 케이스 건너뜀"
else
  printf '%s\n' "$m5_json" | m5_mk W5
  m5_sha_before="$(shasum -a 256 "$M5_DIR/W5/.claude/settings.json" | cut -d' ' -f1)"
  chmod 555 "$M5_DIR/W5/.claude"
  m5_w_out="$(m5_run W5)"; m5_w_rc=$?
  chmod 755 "$M5_DIR/W5/.claude"
  check "W5 저장 실패 → exit 1" "$m5_w_rc" "1"
  check "W5 저장 실패 → M005 실패 출력" "$(printf '%s\n' "$m5_w_out" | grep -c '^  M005 실패:')" "1"
  check "W5 저장 실패 → settings byte 불변" "$(shasum -a 256 "$M5_DIR/W5/.claude/settings.json" | cut -d' ' -f1)" "$m5_sha_before"

  # M003: settings 는 바꾸고 .gitignore 쓰기가 실패하면 요약과 세부 줄이 실제 상태를 말해야 한다
  tpl_make_clone "$M5_DIR/clone3" full
  mkdir -p "$M5_DIR/clone3/.claude"
  echo '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash x.sh"}]}]}}' > "$M5_DIR/clone3/.claude/settings.json"
  echo 'zz_ignore' > "$M5_DIR/clone3/.gitignore"
  mkdir -p "$M5_DIR/G3/.claude"; git -C "$M5_DIR/G3" init -q; echo '{}' > "$M5_DIR/G3/.claude/settings.json"
  chmod 555 "$M5_DIR/G3"
  m3_out="$(mig "$M5_DIR/G3" "$M5_DIR/clone3" M003)"
  chmod 755 "$M5_DIR/G3"
  check "M003 gitignore 실패 → 요약이 settings 적용을 말함" "$(printf '%s\n' "$m3_out" | head -1)" "M003"$'\t'"FAIL"$'\t'"hooks 1건 추가 적용 후 .gitignore 실패 (.gitignore 는 바꾸지 않았습니다)"
  check "M003 gitignore 실패 → settings 세부 줄 유지" "$(printf '%s\n' "$m3_out" | grep -c '^  M003: added 1')" "1"
fi
# 심링크된 settings.json — 링크를 지키고 링크 대상을 고쳐야 공유 설정이 끊기지 않습니다.
mkdir -p "$M5_DIR/L5/.claude"; git -C "$M5_DIR/L5" init -q
printf '%s\n' "$m5_json" > "$M5_DIR/L5/shared.json"
ln -s ../shared.json "$M5_DIR/L5/.claude/settings.json"
check "L5 심링크 → removed 1줄" "$(m5_run L5 | grep -c '^  removed: PreToolUse')" "1"
check "L5 settings.json 은 여전히 심링크" "$([[ -L "$M5_DIR/L5/.claude/settings.json" ]] && echo link || echo file)" "link"
check "L5 링크 대상에서 stale hook 제거" "$(grep -c zzfx_gone "$M5_DIR/L5/shared.json")" "0"
fi
trash "$M5_DIR" 2>/dev/null || true


# =============================================================================
# C7: migrate 감지·안내·미등록·구조 대기·멱등, 계획 파일 갱신 (migrate 하위 명령)
# =============================================================================
echo "== C7: migrate 안내·미등록·구조 대기 =="
C7_DIR="$WORK/c7"; mkdir -p "$C7_DIR"
TAB=$'\t'
c7_tpl_settings='{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash \"${CLAUDE_PROJECT_DIR:-.}\"/rd-workflow/scripts/hooks/a.sh"}]}]},"permissions":{"allow":["Bash(ls)","Bash(pwd)"]}}'
C7_CLONE="$C7_DIR/clone"
tpl_make_clone "$C7_CLONE" full
tpl_put "$C7_CLONE" .claude/settings.json "$c7_tpl_settings"
tpl_put "$C7_CLONE" rd-workflow/MIGRATIONS.md '## M000: a

## M099: 시험'
c7_proj() { # c7_proj <이름> [prev VERSION|-] — 빈 git 프로젝트
  local d="$C7_DIR/$1"; mkdir -p "$d"; git -C "$d" init -q
  if [[ "${2:--}" != "-" ]]; then printf '%s\n' "$2" > "$(git -C "$d" rev-parse --absolute-git-dir)/rd-tpl-prev-version"; fi
}
c7_has() { printf '%s\n' "$TPL_OUT" | grep -c -- "^$1"; }

c7_proj V1 2026-11-07-120000
tpl_run "$C7_DIR/V1" "$C7_CLONE" migrate post
check "M099 미등록 → ASK" "$(c7_has "M099${TAB}ASK${TAB}스크립트에 없는 항목 — MIGRATIONS.md 를 읽고 처리하십시오")" "1"
check "이전 VERSION 2026-11-07 → M017 NOTICE" "$(c7_has "M017${TAB}NOTICE")" "1"
check "이전 VERSION 2026-11-07 → M016 NOTICE (같은 날 포함)" "$(c7_has "M016${TAB}NOTICE")" "1"
check "이전 VERSION 2026-11-07 → M006 NOTICE 없음" "$(c7_has "M006${TAB}NOTICE")" "0"
check "이전 VERSION 을 알면 모름 안내 없음" "$(c7_has "NOTICE${TAB}-")" "0"

c7_proj V2
tpl_run "$C7_DIR/V2" "$C7_CLONE" migrate post
check "이전 VERSION 없음 → M006 NOTICE" "$(c7_has "M006${TAB}NOTICE")" "1"
check "이전 VERSION 없음 → M017 NOTICE" "$(c7_has "M017${TAB}NOTICE")" "1"
check "이전 VERSION 없음 → 모름 안내" "$(c7_has "NOTICE${TAB}-${TAB}이전 VERSION 을 몰라 안내를 모두 보였습니다")" "1"

# 실제 MIGRATIONS.md 의 항목이 모두 레지스트리에 있다 — 절을 쓰고 등록을 빠뜨리면 「스크립트에 없는 항목」 ASK 가 나옵니다.
C7R_CLONE="$C7_DIR/clone-real"
tpl_make_clone "$C7R_CLONE" full
tpl_put "$C7R_CLONE" .claude/settings.json "$c7_tpl_settings"
cp "$SCRIPT_DIR/../MIGRATIONS.md" "$C7R_CLONE/rd-workflow/MIGRATIONS.md"
c7_proj V3 2026-11-27-002331
tpl_run "$C7_DIR/V3" "$C7R_CLONE" migrate post
check "실제 MIGRATIONS.md — 미등록 항목 없음" "$(c7_has "M[0-9]*${TAB}ASK${TAB}스크립트에 없는 항목")" "0"
check "실제 MIGRATIONS.md — 이전 VERSION 2026-11-27 → M020 NOTICE" "$(c7_has "M020${TAB}NOTICE")" "1"
check "실제 MIGRATIONS.md — 이전 VERSION 2026-11-27 → M026 NOTICE" "$(c7_has "M026${TAB}NOTICE")" "1"
check "기본 체크아웃에서 갱신 → M020 ASK 없음" "$(c7_has "M020${TAB}ASK")" "0"
# 작업 worktree 에서 이 버전을 들여오면 그 자리에서 발행 순서를 ASK 로 보인다 — 기본 체크아웃의 옛 archive·무인 발행이
#   그 작업의 리뷰 턴 파일을 지우는 경로를 새 코드가 막을 수 없기 때문입니다(MIGRATIONS.md M020, final diff review 턴 004 F1).
#   없으면 새는 실수: 들여오는 작업을 무인 발행해 그 작업의 턴 파일을 잃음.
git -C "$C7_DIR/V3" -c user.email=t@t -c user.name=t commit -q --allow-empty -m seed
git -C "$C7_DIR/V3" worktree add -q -b fr/wt "$C7_DIR/V3wt"
printf '%s\n' 2026-11-27-002331 > "$(git -C "$C7_DIR/V3wt" rev-parse --absolute-git-dir)/rd-tpl-prev-version"
tpl_run "$C7_DIR/V3wt" "$C7R_CLONE" migrate post
check "작업 worktree 에서 갱신 → M020 ASK" "$(c7_has "M020${TAB}ASK${TAB}작업 worktree 에서")" "1"
check "작업 worktree 에서 갱신 → 발행 순서 세부 줄" "$(printf '%s\n' "$TPL_OUT" | grep -c "이 작업 worktree 안에서 bash rd-workflow/scripts/lifecycle/archive.sh")" "1"
# 그 worktree 를 턴 파일 보존 잠금으로 잠가, 기본 체크아웃의 옛 정리 함수가 지우지 못하게 한다(무인 발행 대비).
check "작업 worktree 에서 갱신 → 그 worktree 를 rd-turns-carry 이유로 잠금" \
  "$(git -C "$C7_DIR/V3" worktree list --porcelain | awk -v p="worktree $(cd "$C7_DIR/V3wt" && pwd -P)" '$0 == p { f = 1; next } /^worktree / { f = 0 } f && index($0, "locked rd-turns-carry:") == 1 { n++ } END { print n + 0 }')" "1"

# M021: PROJECT_CONTEXT.md 에만 남은 auto_completion_report 를 감지만 한다(MIGRATIONS.md M021). 대상 두 파일은 바꾸지 않는다.
#   없으면 새는 실수: 옮길 프로젝트를 놓침(A·B) / workflow.json 이 있으면 값과 무관하게 NOTICE(B) / 이미 옮긴 프로젝트에 매번 ASK(C) /
#   줄 없는 프로젝트에 소음(D) / 두 파일을 다시 씀(A~C 바이트 비교).
c7_m21() { # c7_m21 <이름> <PROJECT_CONTEXT 본문> [workflow.json 본문]
  c7_proj "$1" 2026-12-05-150417
  printf '%s\n' "$2" > "$C7_DIR/$1/PROJECT_CONTEXT.md"
  if [[ -n "${3:-}" ]]; then mkdir -p "$C7_DIR/$1/rd-workflow/config"; printf '%s\n' "$3" > "$C7_DIR/$1/rd-workflow/config/workflow.json"; fi
  M21_PC="$(shasum -a 256 "$C7_DIR/$1/PROJECT_CONTEXT.md" | cut -d' ' -f1)"
  M21_WF="$( [[ -f "$C7_DIR/$1/rd-workflow/config/workflow.json" ]] && shasum -a 256 "$C7_DIR/$1/rd-workflow/config/workflow.json" | cut -d' ' -f1 || echo none)"
  tpl_run "$C7_DIR/$1" "$C7R_CLONE" migrate post
}
c7_m21_same() { # 실행 전후 대상 두 파일이 같은지
  local wf; wf="$( [[ -f "$C7_DIR/$1/rd-workflow/config/workflow.json" ]] && shasum -a 256 "$C7_DIR/$1/rd-workflow/config/workflow.json" | cut -d' ' -f1 || echo none)"
  [[ "$(shasum -a 256 "$C7_DIR/$1/PROJECT_CONTEXT.md" | cut -d' ' -f1)" == "$M21_PC" && "$wf" == "$M21_WF" ]] && echo same || echo changed
}
M21_PCTXT=$'# Project Context\n\n## Workflow Settings\n- auto_completion_report: true\n\n## Avoid\n- x'
c7_m21 M21A "$M21_PCTXT"
check "M021 A: true·workflow.json 없음 → ASK" "$(c7_has "M021${TAB}ASK")" "1"
check "M021 A: 지금 상태 = 파일 없음" "$(printf '%s\n' "$TPL_OUT" | grep -c '(지금: 파일 없음)')" "1"
check "M021 A: 대상 파일 불변(workflow.json 안 만듦)" "$(c7_m21_same M21A)" "same"
c7_m21 M21B "$M21_PCTXT" $'{\n  "auto_completion_report": false,\n  "default_branch": "main"\n}'
check "M021 B: true·workflow.json false → ASK" "$(c7_has "M021${TAB}ASK")" "1"
check "M021 B: 지금 상태 = false" "$(printf '%s\n' "$TPL_OUT" | grep -c '(지금: false)')" "1"
check "M021 B: 대상 파일 불변" "$(c7_m21_same M21B)" "same"
c7_m21 M21C "$M21_PCTXT" $'{\n  "auto_completion_report": true,\n  "default_branch": "main"\n}'
check "M021 C: 이미 옮김 → ASK 없음" "$(c7_has "M021${TAB}ASK")" "0"
check "M021 C: 이미 옮김 → NOTICE" "$(c7_has "M021${TAB}NOTICE")" "1"
check "M021 C: 대상 파일 불변" "$(c7_m21_same M21C)" "same"
c7_m21 M21D $'# Project Context\n\n## Avoid\n- x'
check "M021 D: 줄 없음 → ASK·NOTICE 없음" "$(( $(c7_has "M021${TAB}ASK") + $(c7_has "M021${TAB}NOTICE") ))" "0"

mkdir -p "$C7_DIR/S1/ai"; git -C "$C7_DIR/S1" init -q
tpl_run "$C7_DIR/S1" "$C7_CLONE" migrate pre
check "ai/ 프로젝트 migrate pre → exit 3" "$TPL_RC" "3"
check "ai/ 프로젝트 → M001 ASK" "$(c7_has "M001${TAB}ASK")" "1"

c7_proj P1
tpl_put "$C7_DIR/P1" .claude/settings.json '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash rd-workflow/scripts/hooks/zz_gone.sh"}]}]}}'
tpl_run "$C7_DIR/P1" "$C7_CLONE" migrate pre
check "settings fixture 1회차 pre → exit 0" "$TPL_RC" "0"
check "1회차 M005 APPLIED (stale hook 제거)" "$(c7_has "M005${TAB}APPLIED")" "1"
check "1회차 M003 APPLIED" "$(c7_has "M003${TAB}APPLIED")" "1"
check "1회차 M015 APPLIED" "$(c7_has "M015${TAB}APPLIED")" "1"
tpl_run "$C7_DIR/P1" "$C7_CLONE" migrate pre
for m in M003 M005 M008 M015 M022; do
  check "2회차 $m NOOP" "$(c7_has "${m}${TAB}NOOP")" "1"
done

echo "== C7: 계획 파일 갱신 (M009) =="
c7_fr() { # c7_fr <이름> — FUTURE_REQUESTS.md 가 clone·프로젝트에 모두 있는 fixture
  c7_proj "$1"
  tpl_put "$C7_DIR/$1" rd-workflow-workspace/backlog/FUTURE_REQUESTS.md '# FUTURE_REQUESTS

## 상태 값

- `parked`: 보류
- `done` / `dropped`: 삭제

## 파일 분리

- **이 파일**: 활성 항목

## 인덱스

| 날짜 | 제목 |
|------|------|
| 2026-01-01 | sample |'
}
C7_FRP="rd-workflow-workspace/backlog/FUTURE_REQUESTS.md"
tpl_put "$C7_CLONE" "$C7_FRP" '# FUTURE_REQUESTS

| 날짜 | 제목 |
|------|------|'
c7_plan_fp() { awk -F'\t' -v p="$C7_FRP" '$2==p{print $3}' "$(git -C "$C7_DIR/$1" rev-parse --absolute-git-dir)/rd-tpl-plan.tsv"; }
c7_sha() { echo "file:$(shasum -a 256 "$C7_DIR/$1/$C7_FRP" | cut -d' ' -f1)"; }

c7_fr R1
tpl_run "$C7_DIR/R1" "$C7_CLONE" classify
tpl_run "$C7_DIR/R1" "$C7_CLONE" migrate M009
check "R1 M009 APPLIED" "$(c7_has "M009${TAB}APPLIED")" "1"
check "계획 지문 = 바뀐 파일 sha" "$(c7_plan_fp R1)" "$(c7_sha R1)"

c7_fr R2
tpl_run "$C7_DIR/R2" "$C7_CLONE" classify
c7_fp_before="$(c7_plan_fp R2)"
printf '%s\n' '사용자가 확인 뒤 고친 줄' >> "$C7_DIR/R2/$C7_FRP"
tpl_run "$C7_DIR/R2" "$C7_CLONE" migrate M009
check "R2 M009 는 적용됨" "$(c7_has "M009${TAB}APPLIED")" "1"
check "사용자 편집 뒤 계획 지문 그대로" "$(c7_plan_fp R2)" "$c7_fp_before"

# =============================================================================
# M022: .codex/hooks.json 을 템플릿에 맞춰 병합 — /tpl update 의 classify → migrate pre → apply 순서로 실행한다.
#   없으면 새는 실수: 이미 있는 Codex hook 등록이 옛 판에 머묾(K1) / 프로젝트 고유 hook 을 지움(K1) / 같은 등록을 두 번 더함(K1 2회차) /
#   전파 정책과 마이그레이션이 어긋나 apply 가 「분류 뒤 바뀜」 으로 멈춤(K1·K2) / 없는 파일을 만들지 않음(K2) / 깨진 파일을 덮어씀(K3).
# =============================================================================
echo "== M022: .codex/hooks.json 병합 =="
K_DIR="$WORK/m22"; mkdir -p "$K_DIR"
K_CLONE="$K_DIR/clone"
tpl_make_clone "$K_CLONE" full
tpl_put "$K_CLONE" .claude/settings.json "$c7_tpl_settings"
tpl_put "$K_CLONE" rd-workflow/scripts/hooks/a.sh ':'
tpl_put "$K_CLONE" rd-workflow/scripts/hooks/b.sh ':'
K_A='bash "$(git rev-parse --show-toplevel 2>/dev/null || pwd)"/rd-workflow/scripts/hooks/a.sh'
K_B='bash "$(git rev-parse --show-toplevel 2>/dev/null || pwd)"/rd-workflow/scripts/hooks/b.sh'
K_GONE='bash "$(git rev-parse --show-toplevel 2>/dev/null || pwd)"/rd-workflow/scripts/hooks/zz_gone.sh'
K_OWN='bash scripts/own_hook.sh'
k_json() { # k_json <파일> <command>... — PreToolUse/Bash 한 group 의 hooks.json 을 쓴다
  local f="$1"; shift; mkdir -p "$(dirname "$f")"
  python3 -c 'import json,sys; print(json.dumps({"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":c} for c in sys.argv[1:]]}]}}, indent=2))' "$@" > "$f"
}
k_cmds() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("\n".join(sorted(h["command"] for gs in d["hooks"].values() for g in gs for h in g["hooks"])))' "$1"; }
k_flow() { # k_flow <이름> — 3단계 확인을 뺀 /tpl update 2·4·5단계. migrate pre 출력은 K_PRE 에 둔다
  tpl_run "$K_DIR/$1" "$K_CLONE" classify
  tpl_run "$K_DIR/$1" "$K_CLONE" migrate pre; K_PRE="$TPL_OUT"
  tpl_run "$K_DIR/$1" "$K_CLONE" apply
}
k_json "$K_CLONE/.codex/hooks.json" "$K_A" "$K_B"

mkdir -p "$K_DIR/K1"; git -C "$K_DIR/K1" init -q
k_json "$K_DIR/K1/.codex/hooks.json" "$K_A" "$K_GONE" "$K_OWN"
k_flow K1
check "K1 옛 판 → M022 APPLIED" "$(printf '%s\n' "$K_PRE" | grep -c "^M022${TAB}APPLIED")" "1"
check "K1 apply exit 0 (분류 뒤 바뀜으로 멈추지 않음)" "$TPL_RC" "0"
check "K1 빠진 등록 추가 · 사라진 등록 제거 · 고유 hook 유지" "$(k_cmds "$K_DIR/K1/.codex/hooks.json")" "$(printf '%s\n' "$K_A" "$K_B" "$K_OWN" | LC_ALL=C sort)"
tpl_run "$K_DIR/K1" "$K_CLONE" migrate pre
check "K1 2회차 → M022 NOOP" "$(c7_has "M022${TAB}NOOP")" "1"

mkdir -p "$K_DIR/K2"; git -C "$K_DIR/K2" init -q
k_flow K2
check "K2 없음 → apply exit 0" "$TPL_RC" "0"
check "K2 없음 → 템플릿 판과 같은 바이트" "$(cmp -s "$K_CLONE/.codex/hooks.json" "$K_DIR/K2/.codex/hooks.json" && echo same || echo diff)" "same"

mkdir -p "$K_DIR/K3/.codex"; git -C "$K_DIR/K3" init -q
printf '{"hooks": ' > "$K_DIR/K3/.codex/hooks.json"
k3_before="$(shasum -a 256 < "$K_DIR/K3/.codex/hooks.json")"
tpl_run "$K_DIR/K3" "$K_CLONE" migrate pre
check "K3 깨진 파일 → M022 FAIL" "$(c7_has "M022${TAB}FAIL")" "1"
check "K3 깨진 파일 → 바이트 불변" "$(shasum -a 256 < "$K_DIR/K3/.codex/hooks.json")" "$k3_before"

# M023: 이미 있던 AGENTS.md 에 rd 안내 줄이 없으면 migrate post 가 알린다. AGENTS.md 는 프로젝트 소유라 쓰지 않는다.
#   없으면 새는 실수: rd 안내가 빠진 AGENTS.md 를 갱신이 알리지 않음(A1) / 프로젝트 파일을 고쳐 씀(A1) / 안내가 있는데도 매번 물음(A2).
echo "== M023: rd 안내 줄이 없는 AGENTS.md =="
c7_proj A1; printf '# 우리 팀 규칙\n\n- 테스트를 먼저 씁니다.\n' > "$C7_DIR/A1/AGENTS.md"
a1_before="$(shasum -a 256 < "$C7_DIR/A1/AGENTS.md")"
tpl_run "$C7_DIR/A1" "$C7R_CLONE" migrate post
check "A1 안내 줄 없음 → M023 ASK" "$(c7_has "M023${TAB}ASK")" "1"
check "A1 AGENTS.md 불변" "$(shasum -a 256 < "$C7_DIR/A1/AGENTS.md")" "$a1_before"
c7_proj A2; printf '# AGENTS.md\n\n1. `CLAUDE.md`\n2. `.claude/rules/rd-workflow/*.md`\n' > "$C7_DIR/A2/AGENTS.md"
tpl_run "$C7_DIR/A2" "$C7R_CLONE" migrate post
check "A2 안내 줄 있음 → M023 ASK 없음" "$(c7_has "M023${TAB}ASK")" "0"

# M024: /fr do 마감 자동 처리 설정 3개 가운데 정하지 않은 키를 migrate post 가 묻게 한다. workflow.json 은 쓰지 않는다.
#   없으면 새는 실수: 키 없는 프로젝트에 묻지 않음(W1) / workflow.json 을 고쳐 씀(W1) / 이미 답한 프로젝트에 매번 물음(W2) /
#   문자열 "true" 를 켜짐으로 오인해 묻지 않음, 정한 키까지 다시 물음(W3).
echo "== M024: /fr do 마감 자동 처리 설정 =="
c7_m24() { # c7_m24 <이름> <workflow.json 본문>
  c7_proj "$1"; mkdir -p "$C7_DIR/$1/rd-workflow/config"; printf '%s\n' "$2" > "$C7_DIR/$1/rd-workflow/config/workflow.json"
  M24_BEFORE="$(shasum -a 256 < "$C7_DIR/$1/rd-workflow/config/workflow.json")"
  tpl_run "$C7_DIR/$1" "$C7R_CLONE" migrate post
}
c7_m24 W1 '{"default_branch": "main"}'
check "W1 키 없음 → M024 ASK" "$(c7_has "M024${TAB}ASK")" "1"
for k in fr_do_auto_register fr_do_auto_push defect_report_auto_publish; do
  check "W1 $k 설명 줄" "$(printf '%s\n' "$TPL_OUT" | grep -c "^  $k (키 없음): ")" "1"
done
check "W1 workflow.json 불변" "$(shasum -a 256 < "$C7_DIR/W1/rd-workflow/config/workflow.json")" "$M24_BEFORE"
c7_m24 W2 '{"fr_do_auto_register": true, "fr_do_auto_push": false, "defect_report_auto_publish": false}'
check "W2 세 키 정함 → M024 ASK 없음" "$(c7_has "M024${TAB}ASK")" "0"
check "W2 세 키 정함 → M024 NOOP" "$(c7_has "M024${TAB}NOOP")" "1"
c7_m24 W3 '{"fr_do_auto_register": false, "fr_do_auto_push": "true", "defect_report_auto_publish": true}'
check "W3 문자열 값 → M024 ASK" "$(c7_has "M024${TAB}ASK")" "1"
check "W3 그 키만 설명 줄" "$(printf '%s\n' "$TPL_OUT" | grep -c '^  fr_do_auto_push (값이 true·false 가 아님: "true"): ')" "1"
check "W3 정한 키는 묻지 않음" "$(printf '%s\n' "$TPL_OUT" | grep -cE '^  (fr_do_auto_register|defect_report_auto_publish) \(')" "0"

# .lifecycle/ 기본 무시 + 기록 예외 — 템플릿 .gitignore 가 M003 으로 옛 규칙을 가진 프로젝트에 붙은 뒤의 판정.
#   없으면 새는 실수: .lifecycle/ 아래 새 런타임 폴더·파일이 미추적으로 잡혀 발행 큐(git status --porcelain)를 막음 /
#   커밋하는 기록이 무시돼 git add 가 거부됨 / M003 이 줄을 파일 끝에 더할 때 `!` 줄이 `/*` 줄 앞에 놓여 예외가 꺼짐.
echo "== .lifecycle/ 기본 무시 + 기록 예외 (템플릿 .gitignore → M003) =="
# shellcheck source=_template_gitignore.sh
source "$SCRIPT_DIR/_template_gitignore.sh"
if LC_TPL="$(rd_template_gitignore "$SCRIPT_DIR" 2>/dev/null)"; then
  LC_CLONE="$WORK/lc/clone"; LC_P="$WORK/lc/P1"; LC_L="rd-workflow-workspace/.lifecycle"
  tpl_make_clone "$LC_CLONE" full
  tpl_put "$LC_CLONE" .claude/settings.json '{"hooks":{}}'
  cp "$LC_TPL" "$LC_CLONE/.gitignore"
  mkdir -p "$LC_P/.claude" "$LC_P/$LC_L/new-dir" "$LC_P/$LC_L/review-seals"; git -C "$LC_P" init -q
  printf '{}\n' > "$LC_P/.claude/settings.json"
  printf '%s\n' "$LC_L/handoff.md" "$LC_L/fr-do/" > "$LC_P/.gitignore"
  mig "$LC_P" "$LC_CLONE" M003 > /dev/null
  lc_st() { git -c core.excludesFile=/dev/null -C "$LC_P" status --porcelain --untracked-files=all -- "$LC_L" | LC_ALL=C sort; }
  : > "$LC_P/$LC_L/new-runtime.json"; : > "$LC_P/$LC_L/new-dir/run.log"; : > "$LC_P/$LC_L/handoff.md"
  check "M003 뒤 새 런타임 파일·폴더는 git status 에 잡히지 않음" "$(lc_st)" ""
  lc_rec=(active-fr review-seals/verify-evidence review-seals/x.seal stage_metrics.tsv task-state team-prs.tsv)
  for f in "${lc_rec[@]}"; do : > "$LC_P/$LC_L/$f"; done
  check "M003 뒤 커밋하는 기록은 모두 잡힘" "$(lc_st)" "$(printf "?? $LC_L/%s\n" "${lc_rec[@]}")"
else
  ok "템플릿 .gitignore 없음 — 건너뜀"
fi

echo "--- acceptance_sync_once.sh: 임시 clone 폐기 가능 판정 (재귀 삭제 방어) ---"
# 그 스크립트는 `set -e` 없이 진단을 모아 내는 방식이라, `mktemp` 가 실패해 경로가 비거나
# 예상 밖 값이 와도 스스로 멈추지 않는다. 그대로 가면 `/proj`·`/remote` 에 파일을 만들고
# `$(dirname "$CLONE")` 을 재귀 삭제한다. 그 판정을 `--check-clone` 으로 직접 고정한다.
# (`mktemp` 실패 자체를 유도해 시험하지는 않는다 — macOS `mktemp` 는 TMPDIR 이 없어도
#  `/var/folders/...` 로 폴백해 실패하지 않으므로 플랫폼마다 결과가 갈린다.)
ACC_SH="${SCRIPT_DIR}/acceptance_sync_once.sh"
if [[ -f "$ACC_SH" ]]; then
  acc_guard() { bash "$ACC_SH" --check-clone "$1" >/dev/null 2>&1 && echo ok || echo reject; }

  ACC_OK="$WORK/acc_ok"
  mkdir -p "$ACC_OK/tmp.zzfx/template"
  check "정상: tmp.*/template → 수용" "$(acc_guard "$ACC_OK/tmp.zzfx/template")" "ok"

  check "빈 경로 → 거부" "$(acc_guard "")" "reject"
  check "루트 → 거부" "$(acc_guard "/")" "reject"
  check "홈 디렉터리 → 거부" "$(acc_guard "$HOME")" "reject"

  mkdir -p "$WORK/acc_noname/tmp.zzfx/other"
  check "이름이 template 이 아님 → 거부" "$(acc_guard "$WORK/acc_noname/tmp.zzfx/other")" "reject"

  mkdir -p "$WORK/acc_noparent/notmp/template"
  check "부모가 mktemp 산출물이 아님 → 거부" \
    "$(acc_guard "$WORK/acc_noparent/notmp/template")" "reject"

  # 부모에 다른 항목이 있으면 남의 디렉터리일 수 있다 — 재귀 삭제 대상으로 삼지 않는다
  touch "$ACC_OK/tmp.zzfx/stranger"
  check "부모에 다른 항목 존재 → 거부" "$(acc_guard "$ACC_OK/tmp.zzfx/template")" "reject"

  check "존재하지 않는 경로 → 거부" "$(acc_guard "$WORK/acc_absent/tmp.zzfx/template")" "reject"
else
  echo "  skip  acceptance_sync_once.sh 없음"
fi

# 하위 명령별 시험 파일 (test_sync_template_<하위 명령>.sh) — 있는 것만 돌리고 종료 코드를 합친다
for sub_test in "$SCRIPT_DIR"/test_sync_template_*.sh; do
  [[ -e "$sub_test" ]] || continue
  echo "== $(basename "$sub_test") =="
  bash "$sub_test" || FAIL=1
done

if [[ "$FAIL" == "0" ]]; then
  echo "test_sync_template: 전체 통과"
else
  echo "test_sync_template: 실패 있음" >&2
  exit 1
fi
