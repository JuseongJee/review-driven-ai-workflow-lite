#!/bin/bash
# test_session_start_skill_version.sh — 설치된 skill 과 프로젝트 rd-workflow 의 판 대조
# (session_start.sh _skill_version_check + install_claude_skills.sh 의 .rd-version 기록).
# 자기 위치 기준으로 rd-workflow/scripts 를 임시 프로젝트에 복사해 실제 hook·설치 스크립트를 실행한다.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BASH_BIN="${BASH_BIN:-bash}"

T="$(mktemp -d)" || { echo "test_session_start_skill_version.sh: mktemp 실패" >&2; exit 1; }
[[ -n "$T" && -d "$T" ]] || exit 1
trap 'rm -rf "$T"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

FAILS=0
ok() { echo "ok: $1"; }
fail() { echo "FAIL: $1${2:+ — $2}"; FAILS=$((FAILS + 1)); }

V_PROJ="2026-01-01-000000"
V_OTHER="2099-01-01-000000"
NOTICE='[rd-workflow] skill 버전 불일치'

# mk_tree <root> <VERSION> — rd-workflow/scripts 와 skill 하나(demo)를 가진 트리
mk_tree() {
  mkdir -p "$1/rd-workflow/claude_skills/demo"
  cp -R "$SCRIPTS_DIR" "$1/rd-workflow/scripts"
  printf '%s\n' "$2" > "$1/rd-workflow/VERSION"
  printf -- '---\nname: demo\n---\n' > "$1/rd-workflow/claude_skills/demo/SKILL.md"
}
P="$T/proj"; SRC="$T/other"; H="$T/home"
mk_tree "$P" "$V_PROJ"
mk_tree "$SRC" "$V_OTHER"
mkdir -p "$H"
printf '# Current Task\n\n## Task\n-\n\n## Status\n대기 중\n\n## Next Step\n-\n' > "$P/CURRENT_TASK.md"
git -C "$P" init -q 2>/dev/null

# hook <json> — stdout+stderr 는 $OUT
hook() { OUT="$(cd "$P" && printf '%s' "$1" | HOME="$H" "$BASH_BIN" rd-workflow/scripts/hooks/session_start.sh 2>&1)"; }
install() { (cd "$1" && HOME="$H" "$BASH_BIN" rd-workflow/scripts/install_claude_skills.sh "${@:2}" >/dev/null 2>&1); }

# S1 같은 판 project link — 안내 없음
install "$P" project link demo
hook '{"source":"startup"}'
[[ "$OUT" != *"$NOTICE"* ]] && ok "S1 같은 판 project link 안내 없음" || fail "S1" "$OUT"

# S2 다른 판 원본 personal copy — .rd-version 기록, 안내에 경로와 판
install "$SRC" personal copy demo
v="$(cat "$H/.claude/skills/demo/.rd-version" 2>/dev/null)"
[[ "$v" == "$V_OTHER" ]] && ok "S2 personal copy 가 .rd-version 기록" || fail "S2 .rd-version" "got=[$v]"
hook '{"source":"startup"}'
[[ "$OUT" == *"$NOTICE"* && "$OUT" == *"$H/.claude/skills/demo (skill 판: $V_OTHER)"* ]] \
  && ok "S2 다른 판 personal copy 안내" || fail "S2 안내" "$OUT"

# S3 같은 세션의 압축·재개 — 다시 내지 않음
hook '{"source":"compact"}'; o1="$OUT"
hook '{"source":"resume"}'
[[ "$o1" != *"$NOTICE"* && "$OUT" != *"$NOTICE"* ]] && ok "S3 compact·resume 에서 안내 없음" || fail "S3" "$o1 / $OUT"

# S4 같은 판으로 personal copy 재설치 — 내용이 같으면 백업·교체 없이 .rd-version 만 갱신, 안내 사라짐
iout="$(cd "$P" && HOME="$H" "$BASH_BIN" rd-workflow/scripts/install_claude_skills.sh personal copy demo 2>&1)"; irc=$?
v="$(cat "$H/.claude/skills/demo/.rd-version" 2>/dev/null)"
hook '{"source":"startup"}'
[[ "$irc" -eq 0 && "$iout" == *"already up to date (copy): demo"* && "$v" == "$V_PROJ" && "$OUT" != *"$NOTICE"* ]] \
  && ok "S4 같은 내용 재설치는 갱신 없이 판만 바꿈" || fail "S4" "rc=$irc v=[$v] $iout $OUT"

# S5 다른 판 원본 personal link, 프로젝트에 없는 이름 — 링크 원본 VERSION 으로 안내
mv "$SRC/rd-workflow/claude_skills/demo" "$SRC/rd-workflow/claude_skills/only-other"
install "$SRC" personal link only-other
hook '{"source":"startup"}'
[[ "$OUT" == *"$H/.claude/skills/only-other (skill 판: $V_OTHER)"* ]] \
  && ok "S5 프로젝트에 없는 다른 판 personal link 안내" || fail "S5" "$OUT"

# S6 project copy — .rd-version 을 쓰지 않음(소비 프로젝트 작업 트리에 파일을 남기지 않음)
rm -rf "$P/.claude/skills/demo"
install "$P" project copy demo
[[ -d "$P/.claude/skills/demo" && ! -e "$P/.claude/skills/demo/.rd-version" ]] \
  && ok "S6 project copy 는 .rd-version 없음" || fail "S6" "$(ls -A "$P/.claude/skills/demo" 2>&1)"

# S7 personal copy 에 설치기가 쓰지 않은 같은 이름 파일 — 재설치가 지우거나 덮지 않음
printf 'user note\n' > "$H/.claude/skills/demo/.rd-version"
install "$P" personal copy demo
[[ "$(cat "$H/.claude/skills/demo/.rd-version" 2>/dev/null)" == "user note" ]] \
  && ok "S7 사용자 파일 보존" || fail "S7" "$(cat "$H/.claude/skills/demo/.rd-version" 2>&1)"

[[ "$FAILS" -eq 0 ]] && { echo "ALL PASS"; exit 0; }
echo "FAIL ${FAILS}건"; exit 1
