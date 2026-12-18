#!/usr/bin/env bash
# test_sync_template_m025.sh — migrate M025 시험 (지시 파일 나누기: 자동 적용·프로젝트가 쓴 AGENTS.md 의 ASK 와 --apply·M013 미결 보류·끊긴 뒤 재실행)
# fixture 는 mktemp -d 아래에만 만든다. 네트워크·실제 프로젝트 접근 없음.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FAIL=0
WORK="$(mktemp -d)" || { echo "test_sync_template_m025.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$WORK" && -d "$WORK" ]] || { echo "test_sync_template_m025.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
WORK="$(cd -P "$WORK" && pwd)"
trap 'rm -rf "$WORK"' EXIT
# shellcheck source=_tpl_test_common.sh
source "$SCRIPT_DIR/_tpl_test_common.sh"

TAB=$'\t'
m25() { local proj="$1" clone="$2"; shift 2; tpl_run "$proj" "$clone" migrate M025 "$@"; }   # m25 <프로젝트> <clone> [--apply]
out_has() { printf '%s\n' "$TPL_OUT" | grep -c -- "^$1"; }
sha() { shasum -a 256 < "$1" | cut -d' ' -f1; }
contains() { # contains <파일> <조각 파일> — 조각의 바이트가 파일 안에 그대로 있으면 in
  python3 -c 'import sys; print("in" if open(sys.argv[2],"rb").read() in open(sys.argv[1],"rb").read() else "out")' "$1" "$2"
}

# 지시 파일을 나눈 템플릿 꼴의 작은 clone (git 저장소). 안내 절 제목과 rd 안내 줄(.claude/rules/rd-workflow)은 실제 템플릿과 같다.
mk_clone() {
  local c="$1"
  tpl_make_clone "$c"
  tpl_put "$c" CLAUDE.md '@AGENTS.md

# CLAUDE.md

템플릿 서두

## rd-workflow 규칙

- core.md

규칙을 다르게 하려면 `AGENTS.md` 의 `## 프로젝트 규칙` 절(없으면 만든다)에 대체할 규칙을 이름으로 적는다.'
  tpl_put "$c" AGENTS.md '# AGENTS.md

템플릿 머리

## Claude Code 가 아닌 AI 가 읽을 것

1. `.claude/rules/rd-workflow/*.md`

## 언어

## 프로젝트 규칙

<!-- 자리 -->'
  tpl_put "$c" .claude/rules/rd-workflow/core.md '## Intake 규칙

본문 A'
  git -C "$c" init -q
  tpl_commit "$c"
}

# 나누기 전 템플릿이 깔던 AGENTS.md (개발 저장소 커밋 109fa24f4 의 _ROOT_FILES/AGENTS.md 원문). M025 가 해시로 알아보는 판이다.
old_agents() { cat <<'OLD_AGENTS'
# AGENTS.md

이 파일은 프로젝트 소유입니다. 템플릿 sync 가 덮어쓰지 않으므로 프로젝트에 맞게 고쳐도 됩니다.
Codex 등 Claude 가 아닌 AI 를 위한 안내입니다. rd-workflow 의 규칙 본문은 Claude 와 같은 파일을 씁니다.

## 작업을 시작할 때

다음 파일을 이 순서로 읽고 따릅니다.

1. `CLAUDE.md` — 프로젝트 규칙
2. `.claude/rules/rd-workflow/*.md` — rd-workflow 의 워크플로 규칙
3. `rd-workflow/docs/AGENTS.md` — rd-workflow 문서 안내

## Claude 전용 도구 대응표

skill 본문은 「선택 질문 도구(Claude Code 의 AskUserQuestion)」 처럼 도구를 하는 일로 부르고, 그 도구가 없을 때 할 일을 그 자리에 적어 두었습니다. 그 자리에 적힌 행동이 있으면 그것을 따르고, 없으면 아래 표처럼 바꿔 읽습니다.

| 본문의 표현 | 이 AI 에서 하는 일 |
|---|---|
| `AskUserQuestion` | 글로 묻고 턴을 끝냅니다 |
| `Agent`·subagent | 직접 수행합니다 |
| `Skill` 도구 | `.agents/skills/<이름>/SKILL.md` 를 읽고 따릅니다 |
| 백그라운드 실행(Bash 도구의 `run_in_background`) | 명령을 그 자리에서 실행하고 같은 턴 안에서 끝날 때까지 기다립니다. 명령이 실행 중인 채 도구가 돌아오면 그 실행을 계속 기다리고, 새로 실행하지 않습니다. `&`·`nohup` 으로 떼어 놓지 않습니다(도구 호출이 끝나면 함께 끝납니다) |
| 백그라운드 감시(`Monitor`) | 출력 줄마다 세션을 깨우는 도구가 없습니다. 감시 명령을 위 행처럼 끝날 때까지 기다린 뒤 출력을 처리합니다. 호출 세션의 발행 감시는 `rd-workflow/docs/flows/PUBLISH.md` 「Claude Code 가 아닌 호출 세션」 을 따릅니다 |
OLD_AGENTS
}

MOVED='## 언어

한국어로 답한다.

## 프로젝트 규칙

- 테스트를 먼저 쓴다.

```bash
## 가짜 제목
npm test
```

## 배포

- 배포 전에 묻는다.'
INDEX_OLD='## rd-workflow 규칙

- core.md

규칙을 다르게 하려면 위 `## 프로젝트 규칙` 에 대체할 규칙을 이름으로 적는다.'

CL="$WORK/clone"; mk_clone "$CL"

# V1: 옛 배치 CLAUDE.md(프로젝트가 고친 첫 제목 줄, fence 안에 `## ` 줄, 옛 끝 문장의 목차 절) + 옛 템플릿 본 AGENTS.md.
#   없으면 새는 실수: 절이나 프로젝트 제목 줄을 잃거나 고쳐 옮김 / fence 안의 줄에서 절을 자름 / 재실행이 두 번 옮김 /
#   나눈 뒤에도 M023 이 rd 안내 줄이 없다고 물음.
echo "== V1: 옛 배치 + 옛 템플릿 본 AGENTS.md → 자동 적용 =="
P1="$WORK/p1"; tpl_make_project "$P1" "$CL"
printf '# 우리 프로젝트 지시\n\n%s\n\n%s\n' "$MOVED" "$INDEX_OLD" > "$P1/CLAUDE.md"
old_agents > "$P1/AGENTS.md"
tpl_commit "$P1"
cp -p "$P1/CLAUDE.md" "$WORK/p1-claude-before.md"
printf '%s' "$MOVED" > "$WORK/moved.txt"
tpl_run "$P1" "$CL" migrate post
tpl_check "V1 M025 APPLIED" "$(out_has "M025${TAB}APPLIED")" "1"
tpl_check "V1 CLAUDE.md 첫 줄이 import" "$(head -1 "$P1/CLAUDE.md")" "@AGENTS.md"
tpl_check "V1 CLAUDE.md 의 ## 절은 목차 하나" "$(grep '^## ' "$P1/CLAUDE.md")" "## rd-workflow 규칙"
tpl_check "V1 프로젝트 제목 줄이 AGENTS.md 첫 줄" "$(head -1 "$P1/AGENTS.md")" "# 우리 프로젝트 지시"
tpl_check "V1 title 세부 줄" "$(out_has "  title${TAB}# 우리 프로젝트 지시")" "1"
tpl_check "V1 옮긴 절이 AGENTS.md 에 같은 바이트로 있음 (fence 안의 ## 줄 포함)" "$(contains "$P1/AGENTS.md" "$WORK/moved.txt")" "in"
tpl_check "V1 moved 세부 줄이 절마다" "$(printf '%s\n' "$TPL_OUT" | grep '^  moved' | cut -f2 | tr '\n' ',')" "언어,프로젝트 규칙,배포,"
tpl_check "V1 목차 끝 문장이 AGENTS.md 를 가리킴" \
  "$(grep -c '`AGENTS.md` 의 `## 프로젝트 규칙` 절(없으면 만든다)' "$P1/CLAUDE.md"):$(grep -c '위 `## 프로젝트 규칙` 에' "$P1/CLAUDE.md")" "1:0"
tpl_check "V1 안내 절이 AGENTS.md 에 있음" "$(grep -c '^## Claude Code 가 아닌 AI 가 읽을 것$' "$P1/AGENTS.md")" "1"
tpl_check "V1 같은 실행의 M023 은 묻지 않음" "$(out_has "M023${TAB}ASK"):$(out_has "M023${TAB}NOOP")" "0:1"
cp -p "$P1/AGENTS.md" "$WORK/p1-agents-after.md"; cp -p "$P1/CLAUDE.md" "$WORK/p1-claude-after.md"
tpl_run "$P1" "$CL" migrate post
tpl_check "V1 재실행 NOOP" "$(out_has "M025${TAB}NOOP")" "1"
tpl_check "V1 재실행은 두 파일을 바꾸지 않음" \
  "$(cmp -s "$P1/AGENTS.md" "$WORK/p1-agents-after.md" && cmp -s "$P1/CLAUDE.md" "$WORK/p1-claude-after.md" && echo same || echo diff)" "same"

# V2: AGENTS.md 에 프로젝트가 쓴 내용. 묻지 않고 덮으면 프로젝트 지시를 잃는다.
#   없으면 새는 실수: 프로젝트가 쓴 AGENTS.md 를 묻지 않고 덮음 / 템플릿 제목 줄까지 옮김 / AGENTS.md 만 쓰고 끊긴 뒤 --apply 가 절을 두 번 넣음.
echo "== V2: 프로젝트가 쓴 AGENTS.md → ASK, --apply 로 덧붙임 =="
P2="$WORK/p2"; tpl_make_project "$P2" "$CL"
printf '# Claude Project Rules\n\n## 언어\n\n한국어로 답한다.\n\n%s\n' "$INDEX_OLD" > "$P2/CLAUDE.md"
printf '# 우리 팀 규칙\n\n- 테스트를 먼저 씁니다.\n' > "$P2/AGENTS.md"
tpl_commit "$P2"
cp -p "$P2/AGENTS.md" "$WORK/p2-agents-before.md"; cp -p "$P2/CLAUDE.md" "$WORK/p2-claude-before.md"
b2="$(sha "$P2/AGENTS.md"):$(sha "$P2/CLAUDE.md")"
m25 "$P2" "$CL"
tpl_check "V2 ASK" "$(out_has "M025${TAB}ASK")" "1"
tpl_check "V2 pending 세부 줄" "$(out_has "  pending${TAB}언어")" "1"
tpl_check "V2 ASK 는 두 파일을 바꾸지 않음" "$(sha "$P2/AGENTS.md"):$(sha "$P2/CLAUDE.md")" "$b2"
m25 "$P2" "$CL" --apply
tpl_check "V2 --apply APPLIED" "$(out_has "M025${TAB}APPLIED")" "1"
n2="$(wc -c < "$WORK/p2-agents-before.md" | tr -d ' ')"
tpl_check "V2 AGENTS.md 가 기존 내용으로 시작" "$(head -c "$n2" "$P2/AGENTS.md" | cmp -s - "$WORK/p2-agents-before.md" && echo same || echo diff)" "same"
tpl_check "V2 옮긴 절과 안내 절이 뒤에 있음" "$(grep -c -e '^## 언어$' -e '^## Claude Code 가 아닌 AI 가 읽을 것$' "$P2/AGENTS.md")" "2"
tpl_check "V2 템플릿 제목 줄은 옮기지 않음" "$(grep -c '^# Claude Project Rules$' "$P2/AGENTS.md")" "0"
tpl_check "V2 CLAUDE.md 첫 줄이 import" "$(head -1 "$P2/CLAUDE.md")" "@AGENTS.md"
a2="$(sha "$P2/AGENTS.md")"
cp -p "$WORK/p2-claude-before.md" "$P2/CLAUDE.md"   # AGENTS.md 만 쓰고 끊긴 상태
m25 "$P2" "$CL" --apply
tpl_check "V2 끊긴 뒤 --apply 재실행은 다시 덧붙이지 않음" "$(sha "$P2/AGENTS.md"):$(head -1 "$P2/CLAUDE.md")" "$a2:@AGENTS.md"

# V3: M013 이 정리하지 않은 템플릿 규칙 절(본문을 고친 `## Intake 규칙`)이 남아 있음.
#   없으면 새는 실수: 결정이 남은 템플릿 규칙 절이 AGENTS.md 로 옮겨져 M013 이 다시 보지 못함.
echo "== V3: M013 미결 절 → 나누지 않고 알림 =="
P3="$WORK/p3"; tpl_make_project "$P3" "$CL"
printf '# Claude Project Rules\n\n## Intake 규칙\n\n프로젝트가 고친 본문\n\n%s\n' "$INDEX_OLD" > "$P3/CLAUDE.md"
tpl_commit "$P3"
b3="$(sha "$P3/CLAUDE.md")"
m25 "$P3" "$CL"
tpl_check "V3 NOTICE" "$(out_has "M025${TAB}NOTICE")" "1"
tpl_check "V3 blocked 세부 줄" "$(out_has "  blocked${TAB}Intake 규칙${TAB}modified")" "1"
tpl_check "V3 CLAUDE.md 불변, AGENTS.md 를 만들지 않음" "$(sha "$P3/CLAUDE.md"):$([[ -e "$P3/AGENTS.md" ]] && echo yes || echo no)" "$b3:no"

# V4: 자동 적용이 AGENTS.md 만 쓰고 끊긴 상태(V1 의 결과 AGENTS.md + 옛 CLAUDE.md).
#   없으면 새는 실수: 끊긴 프로젝트가 「프로젝트가 쓴 AGENTS.md」 로 판정돼 ASK 로 떨어지고, --apply 가 절을 두 번 넣음.
echo "== V4: AGENTS.md 만 쓰고 끊긴 상태 → 다시 실행하면 CLAUDE.md 만 씀 =="
P4="$WORK/p4"; tpl_make_project "$P4" "$CL"
cp -p "$WORK/p1-claude-before.md" "$P4/CLAUDE.md"; cp -p "$WORK/p1-agents-after.md" "$P4/AGENTS.md"
tpl_commit "$P4"
m25 "$P4" "$CL"
tpl_check "V4 APPLIED" "$(out_has "M025${TAB}APPLIED")" "1"
tpl_check "V4 두 파일이 V1 결과와 같음" \
  "$(cmp -s "$P4/AGENTS.md" "$WORK/p1-agents-after.md" && cmp -s "$P4/CLAUDE.md" "$WORK/p1-claude-after.md" && echo same || echo diff)" "same"

[[ "$FAIL" -eq 0 ]] && echo "== M025 시험 통과 ==" || echo "== M025 시험 실패 =="
exit "$FAIL"
