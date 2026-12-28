#!/usr/bin/env bash
# test_light_solo.sh — rd light 의 standard 줄기(--tier standard)의 시작·검증·리뷰·마감·PR·정리.
#   임시 저장소와 로컬 bare 원격으로 실제 스크립트를 돌린다. 세션 기동·리뷰 도구·gh 만 대역이다. 저장소가 다른 묶음은 동시에 돈다.
set -uo pipefail
# macOS awk 는 en_US.UTF-8 에서만 서로 다른 한글을 == 로 같다고 한다. 그런 환경이면 이 파일을 그 로캘로 돌려
# 한글 이름을 비교하는 제품 awk 에서 LC_ALL=C 가 빠지는 회귀를 잡는다.
if LC_ALL=en_US.UTF-8 awk 'BEGIN{exit !("상세"=="제목")}' 2>/dev/null; then export LC_ALL=en_US.UTF-8; fi
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "$SCRIPT_DIR/.." && pwd)"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e.com
unset project_root RD_AGENT RD_CHILD_SESSION RD_AUTOPILOT HC_TERMINAL_ID ORCA_TERMINAL_HANDLE ORCA_AGENT_SESSION_ID REVIEW_TURN_LIMIT 2>/dev/null
# HERDR_PANE_ID 가 있으면 호출 세션이 띄운 줄기로 기록돼 publish_approval=caller 에서 묻지 않는다.
export HERDR_ENV=1 HERDR_PANE_ID=p0 CLAUDE_CODE_ENTRYPOINT=cli
# 감시 데몬: 이 파일을 직접 불러도 임시 저장소를 실제 사용자 데몬에 등록하지 않게 끈다(self_test.sh 를 거치면 이미 꺼져 있다).
export RD_WATCHD_DISABLE=1
T="$(mktemp -d)" || { echo "test_light_solo.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$T" && -d "$T" ]] || { echo "test_light_solo.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
T="$(cd "$T" && pwd -P)"
trap 'rm -rf "$T"' EXIT
FAIL=0
ok() { local m="$1"; shift; if "$@"; then echo "  PASS: $m"; else echo "  FAIL: $m — rc=${RC:-} out=${OUT:-}"; fi; }

# ---- 대역
mkdir -p "$T/bin" "$T/seed"
printf '#!/usr/bin/env bash\nexit 1\n' > "$T/bin/herdr"
printf '#!/usr/bin/env bash\necho ok\n' > "$T/bin/launch"
# 가짜 gh: 부른 인자를 $GH_DIR/log 에 남기고, 열린 PR 은 $GH_DIR/url, 조회 결과는 $GH_DIR/view 에 둔다.
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_DIR/log"
case "$1 $2" in
  "pr list") if [[ -s "$GH_DIR/url" ]]; then printf '[{"url":"%s","state":"OPEN","baseRefName":"main"}]' "$(cat "$GH_DIR/url")"; else echo '[]'; fi ;;
  "pr create") while [[ $# -gt 0 ]]; do [[ "$1" != --body-file ]] || cp "$2" "$GH_DIR/body"; shift; done; echo https://gh.example/o/r/pull/7 | tee "$GH_DIR/url" ;;
  "pr edit") cp "$5" "$GH_DIR/body" ;;
  "pr view") cat "$GH_DIR/view" ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH" RD_LAUNCH_STUB="$T/bin/launch"
source "$SCRIPT_DIR/_test_fake_ps.sh"
rd_test_write_own_ps "$T/bin" || exit 1   # 점유 판정이 바깥 프로세스를 대조하지 않게 한다
printf '{"default_priority":["codex"],"tools":{"codex":{"bin":"bash"}}}' > "$T/tools.json"; echo '{}' > "$T/models.json"
export REVIEW_TOOLS_CONFIG="$T/tools.json" RD_MODELS_CONFIG="$T/models.json"

# ---- 저장소 원본
S="$T/seed"; IT=rd-workflow-workspace/backlog/items; FR="$IT/2026-01-02-fix-a.md"; IDX=rd-workflow-workspace/backlog/FUTURE_REQUESTS.md
IGN="$SCRIPTS/fixtures/template.gitignore"; [[ -f "$IGN" ]] || IGN="$SCRIPTS/../../.gitignore"
mkdir -p "$S/$IT" "$S/rd-workflow/config" "$S/rd-workflow-workspace/.lifecycle"
# 리뷰 실행기 안에서 돌면 바깥 저장소의 PROJECT_ROOT 를 물려받는다. 그 값으로 submodule 을 찾지 않는지 전체를 이 상태로 확인한다.
export PROJECT_ROOT="$S"
rsync -a --exclude 'test_*' --exclude fixtures "$SCRIPTS/" "$S/rd-workflow/scripts/"
# 가짜 리뷰 도구: $REV_MODE 파일의 내용이 obj 면 이의 하나, 아니면 이의 없음.
cat > "$S/rd-workflow/scripts/adapter_codex.sh" <<'EOF'
#!/usr/bin/env bash
cp "$PROMPT_FILE" "$REV_MODE.prompt"
if [[ "$(cat "$REV_MODE" 2>/dev/null)" == obj ]]; then
  printf '# Reviewer\n## Findings\n- F1 값이 틀림\n  - 근거: x\n' > "$EXPECTED_TURN_FILE"
  printf '# C\n\n## Open Issues\n- F1 (턴 002) — 값이 틀림 | 해소 조건: 고침 | 상태: 열림\n' > "$SESSION_PATH/CHECKPOINT.md"; s=awaiting-author; o=Author
else
  printf '# Reviewer\n## Summary\n범위 밖: b.txt — 드문 환경\n## Findings\n- 없음\n' > "$EXPECTED_TURN_FILE"
  printf '# C\n\n## Open Issues\n- 없음\n' > "$SESSION_PATH/CHECKPOINT.md"; s=awaiting-user; o=User
fi
sed -i.bak -e "s/^awaiting-reviewer$/$s/" -e "s/^Reviewer$/$o/" "$SESSION_PATH/SESSION.md"; rm -f "$SESSION_PATH/SESSION.md.bak"
EOF
( cd "$S" && git init -q -b main && cp "$IGN" .gitignore && mkdir -p rd-workflow/scripts/fixtures && cp "$IGN" rd-workflow/scripts/fixtures/template.gitignore \
  && source rd-workflow/scripts/lifecycle/_lifecycle_common.sh && emit_current_task_baseline > CURRENT_TASK.md && echo '{}' > rd-workflow/config/workflow.json \
  && printf '# Change Request\n\n## Source FR\n-\n' > REQUEST.md \
  && printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nreview-session=null\n' > rd-workflow-workspace/.lifecycle/task-state \
  && printf '# FR\n\n## 인덱스\n\n| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |\n|---|---|---|---|---|---|---|\n| 2026-01-02 | fix-a | a 고침 | bug | validated | - | [상세](items/2026-01-02-fix-a.md) |\n' > "$IDX" \
  && printf '# 2026-01-02 fix-a\n\n- status: validated\n- summary: a 고침\n- github-issue: -\n' > "$FR" \
  && mkdir -p db/migrations gen/migrations && echo m > db/migrations/1.js && echo g > gen/migrations/1.js && echo 'migrations/** linguist-generated' > gen/.gitattributes && echo a > a.txt && echo b > b.txt && git add -A && git commit -q -m init ) || { echo "seed 준비 실패" >&2; exit 1; }

record() {  # <파일> <FR|-> [<완료 기준>]
  printf '# a 를 고칩니다\n\n- FR: %s\n\n## 목표\n- a 의 값을 바로잡습니다\n\n## 완료 기준\n%s\n\n## 결정\n- b 는 두기로 함\n\n## 범위 밖\n- b.txt\n\n## 변경 내용\n- a 의 값을 고쳤습니다. 맞닿은 곳: 없음\n' "$2" "${3-- a.txt 가 a2}" > "$1"
}
mk() {  # <이름> — R 에 원격이 있는 저장소
  R="$T/$1"; J="$T/$1.d"; mkdir -p "$J"; cp -R "$S" "$R"; export REV_MODE="$J/mode" GH_DIR="$J"
  git init -q --bare -b main "$T/$1.git"; git -C "$R" remote add origin "$T/$1.git"; git -C "$R" push -q -u origin main
}
rd() { local d="$1"; shift; OUT="$(cd "$d" && bash rd-workflow/scripts/rd "$@" 2>&1)"; RC=$?; }
start() { local s="$1" fr="$2"; shift 2; record "$J/rec.md" "$fr"; rd "$R" light start "$s" --tier standard --handoff "$J/rec.md" "$@"; W="$R/.worktrees/light-$s"; }
commit() { printf '%s\n' "$3" > "$1/$2"; git -C "$1" add -A -- "$2"; git -C "$1" commit -q -m "$4"; }
lrow() { sed -n "s/^slug=$1	.*	$2=\([^	]*\).*/\1/p" "$R/.git/rd-workflow/light.local" 2>/dev/null; }
oid() { git -C "$R" rev-parse "$1"; }
verify() { rd "$W" light verify -- true; }
keepd() { echo "$R/rd-workflow-workspace/.lifecycle/light/$1"; }

job_start() {
echo "== 시작: 필수 절이 빈 기록"
mk st; record "$J/rec.md" - "-"
rd "$R" light start e --tier standard --handoff "$J/rec.md"
t() { [[ "$RC" == 1 && "$OUT" == *"「완료 기준」"* && ! -e "$R/.worktrees" && -z "$(lrow e fr-branch)" ]] && ! git -C "$R" show-ref -q light/e; }
ok "완료 기준이 비면 worktree·브랜치·기록을 만들지 않는다" t
start nofr "$IT/2026-01-09-none.md"; t() { [[ "$RC" == 1 && "$OUT" == *"2026-01-09-none.md"* && ! -e "$W" ]]; }
ok "기록의 FR 이 시작점에 없으면 만들지 않는다" t

echo "== 크기 기준과 등급 올리기"
start sz -; mkdir -p "$W/x" "$W/y"
for f in a.txt x/1.sh y/1.sh; do echo n > "$W/$f"; done; git -C "$W" add -A; git -C "$W" commit -q -m "fix: 세 폴더"; rd "$W" light review
t() { [[ "$RC" == 5 && "$OUT" == *"바뀐 폴더 3개(기준 2개까지)"* && "$OUT" != *"데이터 형식"* && -z "$(lrow sz review-session)" ]]; }
ok "마이그레이션 없이 폴더 셋만 바꿔도 리뷰를 시작하지 않는다" t
git -C "$W" mv db/migrations/1.js old.js; git -C "$W" mv gen gen2; echo 'db/migrations/** linguist-generated' > "$W/.gitattributes"; git -C "$W" add -A; git -C "$W" commit -q -m "fix: 여러 곳"
verify; rd "$W" light review
t() { [[ "$RC" == 5 && "$OUT" != *gen/migrations* && "$OUT" != *gen2/migrations* && "$OUT" == *"db/migrations/1.js"*"upgrade --to full"*"--keep-standard"* && -z "$(lrow sz review-session)" ]]; }
ok "옮겨서 없앤 마이그레이션이 있으면 리뷰를 시작하지 않고 두 길을 보인다(생성 여부는 옮기기 전후 각 커밋의 속성으로 봄)" t
rd "$W" light review --keep-standard "한 기능의 세 파일"
t() { [[ "$RC" == 0 ]] && grep -q '한 기능의 세 파일' "$W/rd-workflow-workspace/.lifecycle/handoff.md"; }
ok "이유를 적으면 이어 가고 이유가 기록에 남는다" t
k="$(lrow sz keep)"; ss="$(lrow sz review-session)"
rd "$W" light upgrade --to full
t() { [[ "$RC" == 0 && "$(git -C "$W" symbolic-ref --short HEAD)" == fr/sz && -s "$(keepd "$k")/record.md" && -s "$(keepd "$k")/review/$ss/turns/002_reviewer.md" ]]; }
ok "커밋이 있는 줄기를 채택 질문 없이 올리고, 기록과 리뷰 턴의 사본을 남긴다" t
}

job_merge() {
echo "== 병합 마감"
mk mg; start fix "$FR"
TXT="$(cd "$R" && source rd-workflow/scripts/lifecycle/session_launch.sh && session_handoff_text fix "$W/REQUEST.md" "$W" "$W/rd-workflow-workspace/.lifecycle/handoff.md")"
t() { [[ "$RC" == 0 && "$TXT" == *"a 를 고칩니다"*"standard 줄기 체크리스트"* ]]; }; ok "새 세션의 인계 문구가 기록과 standard 절차를 가리킨다" t
commit "$W" a.txt a1 "fix: a 를 고침"; commit "$W" n.txt n "fix: 보탬"; verify; h0="$(oid main)"
rd "$W" light finish; t() { [[ "$RC" == 1 && "$OUT" == *"아직 리뷰하지 않아"* && "$(oid main)" == "$h0" ]]; }; ok "리뷰하지 않은 코드는 반영하지 않는다" t
echo obj > "$REV_MODE"; rd "$W" light review
t() { [[ "$RC" == 1 && "$OUT" == *"003_author.md"*"값이 틀림"* ]]; }; ok "이의가 남으면 답을 쓸 파일과 이의를 보인다" t
rd "$W" light finish; t() { [[ "$RC" == 1 && "$OUT" == *"리뷰가 끝나지 않아"* && "$(oid main)" == "$h0" ]]; }; ok "이의가 남은 코드는 반영하지 않는다" t
commit "$W" a.txt a2 "fix: 이의 반영"; verify; sd="$W/rd-workflow-workspace/.lifecycle/light-review/$(lrow fix review-session)"
printf '# Author\n- F1 — 수용. a2 로 고쳤습니다\n' > "$sd/turns/003_author.md"; echo ok > "$REV_MODE"
rd "$W" light review
t() { [[ "$RC" == 0 && "$(lrow fix reviewed-oid)" == "$(git -C "$W" rev-parse HEAD)" ]] && grep -q '^Task record .*: rd-workflow-workspace/.lifecycle/handoff.md$' "$REV_MODE.prompt" && [[ -z "$(git -C "$W" status --porcelain)" ]]; }
ok "답을 쓰고 다시 부르면 끝나고, 리뷰는 기록을 완료 기준으로 읽으며 추적 파일을 바꾸지 않는다" t
rd "$R" task list; ok "목록에 리뷰 끝으로 보인다" grep -q '리뷰 끝' <<< "$OUT"
# 기본 브랜치에 충돌 없는 커밋과 다른 FR 행이 더해진다
printf '| 2026-01-03 | other | 다른 일 | bug | idea | - | [상세](items/2026-01-03-other.md) |\n' >> "$R/$IDX"; echo c > "$R/c.txt"; git -C "$R" add -A; git -C "$R" commit -q -m "docs: other"; git -C "$R" push -q; h1="$(oid main)"; k="$(lrow fix keep)"
rd "$W" light finish
t() { [[ "$RC" == 0 && "$(oid main^)" == "$h1" && "$(git -C "$R" log -1 --format=%s)" == "fix: a 를 고침" && "$(git -C "$T/mg.git" rev-parse main)" == "$(oid main)" ]]; }
ok "기본 브랜치가 충돌 없이 움직였으면 재리뷰 없이 커밋 하나로 반영하고 push 한다" t
t() { [[ "$(git -C "$R" show main:a.txt)" == a2 ]] && git -C "$R" show "main:$FR" | grep -qx -- '- status: done' && ! git -C "$R" show "main:$IDX" | grep -q fix-a && git -C "$R" show "main:$IDX" | grep -q other \
  && git -C "$R" show "main:rd-workflow-workspace/records/$k.md" > "$J/r" && grep -q 'F1 값이 틀림 → 수용' "$J/r" && grep -q '범위 밖: b.txt' "$J/r" && grep -q '^- 구현(시작' "$J/r" && [[ -z "$(git -C "$R" status --porcelain)" ]]; }
ok "그 커밋에 코드·기록(지적의 결말·범위 밖·걸린 시간)·FR 완료가 함께 있고 다른 FR 행은 남는다" t

echo "== 리뷰 뒤 바뀐 코드"
start cf -; commit "$W" a.txt s1 "fix: s"; verify; rd "$W" light review; commit "$W" a.txt s2 "fix: 한 줄 더"; verify; h0="$(oid main)"
rd "$W" light finish; t() { [[ "$RC" == 1 && "$OUT" == *"리뷰 뒤 코드가 바뀌었습니다"* && "$(oid main)" == "$h0" ]]; }; ok "리뷰 뒤 한 줄이라도 고치면 반영하지 않는다" t
rd "$W" light review; ok "같은 명령으로 바뀐 부분을 다시 리뷰한다" [ "$RC" = 0 ]
# 기본 체크아웃의 미커밋 변경과 겹쳐 한 번 멈춘 뒤, 그 변경이 커밋돼 충돌로 바뀐다. 아래에서 다시 리뷰하고 마감할 수 있어야 한다.
echo other > "$R/a.txt"; rd "$W" light finish; t() { [[ "$RC" == 1 && "$(cat "$R/a.txt")" == other ]]; }; ok "겹치는 미커밋 변경이 있으면 덮지 않고 멈춘다" t
commit "$R" a.txt other "docs: a other"; git -C "$R" push -q; h0="$(oid main)"
rd "$W" light finish; t() { [[ "$RC" == 1 && "$OUT" == *"a.txt"*"merge main"* && "$(oid main)" == "$h0" ]]; }; ok "충돌하면 바꾸지 않고 푸는 순서를 보인다" t
git -C "$W" merge -q main >/dev/null 2>&1; echo both > "$W/a.txt"; git -C "$W" commit -q -am "merge: main"; verify
rd "$W" light finish; t() { [[ "$RC" == 1 && "$OUT" == *"다시 리뷰"* && "$(oid main)" == "$h0" ]]; }; ok "충돌을 푼 코드는 다시 리뷰하기 전에 반영하지 않는다" t
rd "$W" light review; rd "$W" light finish; k="$(lrow cf keep)"
t() { [[ "$RC" == 0 && "$(git -C "$R" show main:a.txt)" == both && "$(oid main^)" == "$h0" && -z "$(git -C "$R" rev-list --merges main)" ]]; }; ok "다시 리뷰하면 커밋 하나로 마감된다" t
echo "- 뒤에 적은 결정" >> "$W/rd-workflow-workspace/.lifecycle/handoff.md"; rd "$R" task list
t() { [[ -d "$W" && "$OUT" == *"정리 보류: cf"* ]]; }; ok "마감 뒤 기록에 더 적은 것이 있으면 지우지 않는다" t
cp "$W/rd-workflow-workspace/.lifecycle/handoff.md" "$(keepd "$k")/handoff.md"; rd "$R" task list
t() { [[ ! -e "$W" && -z "$(lrow cf fr-branch)" && "$(find "$(keepd "$k")/review" -name '002_reviewer.md' | wc -l | tr -d ' ')" == 2 && -s "$(keepd "$k")/record.md" ]]; }
ok "정리한 뒤에도 두 리뷰 세션의 턴과 기록이 기본 체크아웃에 남는다" t

echo "== 발행 승인"
( unset HERDR_PANE_ID; start ap -; printf '%s\n' "$W" > "$J/w" ); W="$(cat "$J/w")"
commit "$W" b.txt b2 "fix: b"; verify; rd "$W" light review; h0="$(oid main)"
rd "$W" light finish; t() { [[ "$RC" == 10 && "$OUT" == *"--approved"* && "$(oid main)" == "$h0" ]]; }; ok "승인이 필요한 줄기는 묻기 전에 반영하지 않는다" t
OUT="$(cd "$W" && RD_LIFECYCLE_NO_REMOTE=1 bash rd-workflow/scripts/rd light finish -m "fix: 제목 바꿈" 2>&1)"; r0="$(git -C "$T/mg.git" rev-parse main)"
rd "$W" light finish; t() { [[ "$RC" == 10 && "$(oid main)" != "$h0" && "$(git -C "$T/mg.git" rev-parse main)" == "$r0" ]]; }; ok "로컬 전용으로 반영한 뒤 이어 갈 때도 승인 전에는 push 하지 않는다" t
rd "$W" light finish --approved; t() { [[ "$(git -C "$T/mg.git" rev-parse main)" == "$(oid main)" ]] && [[ "$RC" == 0 && "$(git -C "$R" log -1 --format=%s)" == "fix: 제목 바꿈" ]]; }; ok "승인을 받으면 이어 간다" t
}

view() { printf '{"state":"%s","mergeCommit":null,"reviewDecision":"","headRefOid":"%s","commits":[],"latestReviews":[]}' "$1" "$2" > "$GH_DIR/view"; }
job_team() {
echo "== 팀 저장소 PR"
mk tm; git init -q -b main "$T/lib"; ( cd "$T/lib" && echo s0 > f && git add -A && git commit -q -m S0 ); git clone -q --bare "$T/lib" "$T/lib.git"
( cd "$R" && git submodule --quiet add "$T/lib.git" lib && echo '{"team_publish":{"mode":"pr","branch_prefix":"me/"}}' > rd-workflow/config/workflow.json && git add -A && git commit -q -m "chore: lib" && git push -q )
L="$T/lib.git"; m0="$(git -C "$L" rev-parse main)"; o0="$(oid main)"
start fx "$FR" --repo lib
commit "$W/lib" f s1 "fix: 비밀 실수"; commit "$W/lib" f s2 "fix: 되돌림"; rd "$W" light verify -- env TOKEN=CANARY true; rd "$W" light review; ok "submodule 의 커밋을 리뷰한다" [ "$RC" = 0 ]
rd "$W" light finish
t() { [[ "$RC" == 0 && "$(git -C "$L" rev-parse me/fx^)" == "$m0" && "$(git -C "$L" show me/fx:f)" == s2 && "$(git -C "$L" rev-parse main)" == "$m0" && "$(oid main)" == "$o0" && -z "$(git -C "$R" status --porcelain)" ]] && grep -q '^pr create .*--base main --head me/fx' "$GH_DIR/log" && grep -q 'a 의 값을 고쳤습니다' "$GH_DIR/body" && ! grep -rq CANARY "$GH_DIR/body" "$W/rd-workflow-workspace/.lifecycle" "$R/.git/rd-workflow"; }
ok "팀 기본 브랜치를 병합하지 않고, 중간 커밋 없이 커밋 하나로 PR 을 연다. 바깥 저장소에는 커밋하지 않고 검증 인자도 남기지 않는다" t
p1="$(git -C "$L" rev-parse me/fx)"; view OPEN "$p1"
commit "$W/lib" f s3 "fix: 수정 요청"; rd "$R" task list; ok "PR 뒤 새 커밋이 있으면 검토 중이 아니라 진행 중과 PR 주소를 보인다" grep -q '진행 중(수정).*pull/7' <<< "$OUT"
verify; rd "$W" light review; rd "$W" light finish
t() { [[ "$RC" == 0 && "$(git -C "$L" rev-parse me/fx^)" == "$p1" && "$(git -C "$L" show me/fx:f)" == s3 && "$(git -C "$L" rev-parse main)" == "$m0" && "$(grep -c '^pr create' "$GH_DIR/log")" == 1 ]] && grep -q '^pr edit' "$GH_DIR/log"; }
ok "수정한 뒤에는 앞 커밋 위에 하나를 더해 같은 PR 을 갱신한다(강제 push 없음)" t
view MERGED "$p1"; rd "$R" task list; t() { [[ -d "$W/lib" && "$OUT" == *"정리 보류: fx"* ]]; }; ok "병합된 PR 의 끝이 올린 커밋과 다르면 지우지 않는다" t
view MERGED "$(git -C "$L" rev-parse me/fx)"; commit "$W/lib" f s4 "fix: 아직 올리지 않음"
rd "$R" task list; t() { [[ -d "$W/lib" && "$OUT" == *"올리지 않은 커밋"* ]]; }; ok "올리지 않은 커밋이 있으면 병합된 뒤에도 지우지 않는다" t
git -C "$W/lib" checkout -q --detach HEAD^ && git -C "$W/lib" branch -f light/fx HEAD && git -C "$W/lib" checkout -q light/fx
commit "$W" draft.txt x "docs: 바깥 커밋"; rd "$R" task list; t() { [[ -d "$W/lib" && "$OUT" == *"어느 브랜치에도 없는 커밋"* ]]; }; ok "바깥 worktree 에만 있는 커밋이 있으면 지우지 않는다" t
git -C "$W" checkout -q --detach HEAD^
git -C "$W/lib" checkout -q --detach; commit "$W/lib" f s5 "fix: 브랜치 밖 커밋"; rd "$R" task list; t() { [[ -d "$W/lib" && "$OUT" == *"어느 브랜치에도 없는 커밋"* ]]; }; ok "팀 worktree 에만 있는 커밋이 있어도 지우지 않는다" t
git -C "$W/lib" checkout -q light/fx; k="$(lrow fx keep)"
rd "$R" task list
t() { [[ ! -e "$W" && "$OUT" == *"fr_cmd.sh status fix-a done"* && "$(git -C "$R/lib" worktree list | wc -l | tr -d ' ')" == 1 ]] && ! git -C "$R/lib" show-ref -q --verify refs/heads/light/fx; }
ok "모두 올라갔으면 두 worktree 와 브랜치를 지우고 FR 완료 명령을 알린다" t
mkdir -p "$J/dbin"; printf '#!/usr/bin/env bash\necho "%s"\n' "${k%-fx}" > "$J/dbin/date"; chmod +x "$J/dbin/date"
PATH="$J/dbin:$PATH" start fx - --repo lib; t() { [[ "$RC" == 0 && "$(lrow fx keep)" == "$k-2" ]]; }; ok "같은 분에 같은 이름을 다시 써도 앞 작업의 기록 자리를 쓰지 않는다" t
OUT="$(cd "$R" && RD_LIFECYCLE_NO_REMOTE=1 bash rd-workflow/scripts/rd light start nr --tier standard --handoff "$J/rec.md" --repo lib 2>&1)"; RC=$?
t() { [[ "$RC" == 1 && "$OUT" == *"로컬 전용 모드"* && ! -e "$R/.worktrees/light-nr" ]]; }; ok "로컬 전용 모드에서는 팀 작업을 시작하지 않는다" t
echo '{"team_publish":{"mode":"pr"}}' > "$R/rd-workflow/config/workflow.json"
start main - --repo lib; t() { [[ "$RC" == 1 && "$OUT" == *"PR 대상"* && ! -e "$W" ]] && ! git -C "$R/lib" show-ref -q --verify refs/heads/light/main; }
ok "올릴 이름이 대상 브랜치와 같으면 아무것도 만들지 않는다" t
}

job_direct() {
echo "== 직접 설치 PR"
mk dp; echo '{"archive_publish":"pr"}' > "$R/rd-workflow/config/workflow.json"; git -C "$R" commit -q -am cfg; git -C "$R" push -q; m0="$(oid main)"
start d1 "$FR"; k="$(lrow d1 keep)"; commit "$W" a.txt a2 "fix: a"; verify; rd "$W" light review
OUT="$(cd "$W" && RD_LIFECYCLE_NO_REMOTE=1 bash rd-workflow/scripts/rd light finish 2>&1)"; RC=$?
t() { [[ "$RC" == 1 && "$OUT" == *"로컬 전용 모드"* ]] && ! git -C "$T/dp.git" show-ref -q --verify refs/heads/light/d1; }; ok "로컬 전용 모드에서는 승인 확인을 건너뛰고 올리지 않는다" t
rd "$W" light finish
t() { [[ "$RC" == 0 && "$(git -C "$T/dp.git" rev-parse light/d1^)" == "$m0" && "$(oid main)" == "$m0" && "$(git -C "$T/dp.git" rev-parse main)" == "$m0" \
  && "$(git -C "$T/dp.git" diff --name-only main light/d1 | tr '\n' ' ')" == "a.txt $IDX $FR rd-workflow-workspace/records/$k.md " ]]; }
ok "PR 커밋 하나에 코드·기록·FR 완료가 함께 있고 기본 브랜치는 그대로다" t
# 원격을 읽거나 바꾸는 도중의 Ctrl-C. 셸이 INT 를 잃어도 멈추는지 본다(fixtures/int_lost.sh). 없으면 새는 실수: 끊은 뒤에도 push 로 가거나, 올라간 것을 「하지 못했습니다」 로 알린다.
source "$SCRIPTS/fixtures/int_lost.sh"; rm -f "$GH_DIR/url"
start ic -; commit "$W" b.txt b2 "fix: b"; verify; rd "$W" light review
git -C "$R" config remote.origin.followRemoteHEAD never; git -C "$R" remote set-head origin -d   # fetch 가 origin/HEAD 를 만들지 않는 옛 git 과 같게 한다
intr() { cd "$W"; TMP="$J" int_lost_run "$@" bash rd-workflow/scripts/rd light finish; RC=$IL_RC; OUT="$IL_OUT"; cd "$T"; }
intr "remote set-head" -; t() { [[ "$RC" == 130 ]] && ! git -C "$T/dp.git" show-ref -q --verify refs/heads/light/ic; }; ok "원격 기본 브랜치를 묻다 끊으면 push 하지 않는다" t
intr "push -q --no-follow-tags" land; t() { [[ "$RC" == 130 && "$OUT" != *"못했습니다"* ]] && git -C "$T/dp.git" show-ref -q --verify refs/heads/light/ic; }; ok "올라간 직후 끊으면 INT 로 멈추고 실패로 알리지 않는다" t
intr "gh pr create" land; t() { [[ "$RC" == 130 && "$OUT" != *"못했습니다"* && -s "$GH_DIR/url" ]]; }; ok "PR 을 만든 직후 끊어도 같다" t
n="$(grep -c '^pr create' "$GH_DIR/log")"; rd "$W" light finish; t() { [[ "$RC" == 0 && -n "$(lrow ic pr-url)" && "$(grep -c '^pr create' "$GH_DIR/log")" == "$n" && "$(git -C "$T/dp.git" rev-list --count main..light/ic)" == 1 ]]; }; ok "다시 실행하면 커밋을 더 올리지 않고 같은 PR 로 이어서 끝난다" t
}

JOBS="job_start job_merge job_team job_direct"
for j in $JOBS; do ( "$j" > "$T/$j.out" 2>&1; echo done >> "$T/$j.out" ) & done; wait
for j in $JOBS; do
  sed '$d' "$T/$j.out"
  ! grep -q '^  FAIL: ' "$T/$j.out" || FAIL=1
  [[ "$(tail -n 1 "$T/$j.out")" == done ]] || { echo "  FAIL: 묶음 $j 이 끝까지 돌지 못했습니다"; FAIL=1; }
done
echo "light_solo: PASS=$(cat "$T"/job_*.out | grep -c '^  PASS: ') FAIL=$(cat "$T"/job_*.out | grep -c '^  FAIL: ')"
[[ "$FAIL" == 0 ]]
