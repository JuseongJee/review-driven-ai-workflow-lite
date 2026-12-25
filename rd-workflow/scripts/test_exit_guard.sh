#!/usr/bin/env bash
# test_exit_guard.sh — EXIT trap 을 건 뒤 미정의 변수로 죽은 시험·리뷰 스크립트가 0 이 아닌 코드로 끝나는지 검증한다
#   (selftest-review-exit-zero-on-crash).
# 없으면 새는 실수: macOS 기본 bash 3.2 는 set -e + EXIT trap 에서 미정의 변수로 죽을 때 종료 코드를 0 으로 둔다 —
#   시험을 하나도 돌리지 않은 self_test 가 통과로, 턴을 쓰지 못한 리뷰가 성공으로 보인다.
# 정상 종료(0)는 리뷰 턴·claude·codex 어댑터를 끝까지 부르는 다른 테스트가 본다. 보는 곳이 없는 agy 어댑터와
#   self_test 의 dry-run 만 여기서 본다 — 완료 표시를 빠뜨리면 정상 리뷰가 모두 실패로 끝난다.
set -u

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FAIL=0
ck() { # $1=이름 $2=실제 $3=기대
  if [ "$2" = "$3" ]; then printf 'PASS %s\n' "$1"; else printf 'FAIL %s — 실제 [%s] 기대 [%s]\n' "$1" "$2" "$3"; FAIL=1; fi
}
guide() { if [[ "$1" == *"중간에 멈췄습니다"* ]]; then echo 안내; else echo 안내없음; fi; }
TMP="$(mktemp -d)" || { echo "test_exit_guard.sh: 임시 디렉터리 생성 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMP" && -d "$TMP" ]] || { echo "test_exit_guard.sh: 임시 디렉터리 경로 검증 실패" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT

BIN="$TMP/bin"
mkdir -p "$BIN"
cp "${script_dir}/review_common.sh" "${script_dir}/review_wait.sh" "${script_dir}/model_select.sh" "$BIN/"
printf '{"default_priority":["codex"],"tools":{"codex":{"bin":"bash"}}}' > "$BIN/tools.json"

mk_session() { # $1=디렉터리 — run_review_turn.sh 가 trap 까지 가는 데 필요한 최소 세션
  mkdir -p "$1/turns"
  printf '# Review Session\n\n## Session ID\nexit-guard\n\n## Review Type\nspec-plan-review\n\n## Review Target\nREQUEST.md\n\n## Review Goal\n종료 코드\n\n## Status\nawaiting-reviewer\n\n## Current Owner\nReviewer\n\n## Turn Limit\n20 total turns in `turns/*.md`\n\n## Branch Context\n- fr-branch: null\n- worktree-path: null\n- short-title: exit-guard\n- lifecycle-stage: spec-review\n- remote-mode: local-only\n\n## Review Scope\n- execution-path: other\n' > "$1/SESSION.md"
  printf '# Review Checkpoint\n\n## Open Issues\n- 없음\n\n## Suggested Next Owner\nReviewer\n' > "$1/CHECKPOINT.md"
  : > "$1/USER_ACTION.md"
  printf '# Turn 001 — Author\n' > "$1/turns/001_author.md"
}

# EXIT trap 을 거는 줄 바로 뒤에서 미정의 변수를 읽는 사본을 만들어 돌린다.
die_after_trap() { # $1=스크립트 이름, 나머지=인자
  local sh="$1" s="$TMP/s-$1" out rc=0; shift
  mk_session "$s"
  awk '{ print } !d && /^ *trap .* EXIT$/ { print ": \"$rdt_undefined\""; d = 1 }' "${script_dir}/$sh" > "$BIN/$sh"
  [ "$#" -gt 0 ] || set -- "$s"
  out="$(cd "$TMP" && SESSION_PATH="$s" PROJECT_ROOT="$TMP" PROMPT_FILE="$s/SESSION.md" TOOL_BIN=bash \
    EXPECTED_TURN_FILE="$s/turns/002_reviewer.md" bash "$BIN/$sh" "$@" 2>&1 </dev/null)" || rc=$?
  case "$out" in
    *"rdt_undefined: unbound variable"*) ;;
    *) ck "$sh: 주입한 자리까지 감" "rc=$rc out=$out" "rdt_undefined: unbound variable"; return 0 ;;
  esac
  ck "$sh: 미정의 변수로 죽으면 rc 1 + 안내" "$rc|$(guide "$out")" "1|안내"
}
for f in adapter_claude.sh adapter_codex.sh adapter_agy.sh run_review_turn.sh; do die_after_trap "$f"; done
die_after_trap self_test.sh test_exit_guard.sh

# 턴 파일을 쓰고 0 으로 끝나는 가짜 agy. 어댑터는 ps 로 리뷰 도구의 종료를 확인해야 0 으로 끝난다.
if ps -o pid= -p $$ >/dev/null 2>&1; then
  s="$TMP/s-agy-ok"; mk_session "$s"
  printf '#!/usr/bin/env bash\necho done > "$EXPECTED_TURN_FILE"\n' > "$TMP/agy"; chmod +x "$TMP/agy"
  rc=0; out="$(SESSION_PATH="$s" PROJECT_ROOT="$TMP" PROMPT_FILE="$s/SESSION.md" TOOL_BIN="$TMP/agy" \
    EXPECTED_TURN_FILE="$s/turns/002_reviewer.md" bash "${script_dir}/adapter_agy.sh" 2>&1 </dev/null)" || rc=$?
  ck "adapter_agy.sh: 정상 종료는 rc 0, 안내 없음" "$rc|$(guide "$out")" "0|안내없음"
else
  echo "env-skip: adapter_agy.sh 정상 종료 — ps 를 쓸 수 없음" >&2
fi

rc=0; out="$(RD_SELFTEST_DRYRUN=1 bash "${script_dir}/self_test.sh" test_exit_guard.sh 2>&1)" || rc=$?
ck "self_test.sh: dry-run 정상 종료는 rc 0, 안내 없음" "$rc|$(guide "$out")" "0|안내없음"

if [ "$FAIL" -eq 0 ]; then echo "ALL PASS"; else echo "SOME FAIL"; fi
exit "$FAIL"
