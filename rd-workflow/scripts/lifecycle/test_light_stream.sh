#!/usr/bin/env bash
# test_light_stream.sh — light 줄기(light_stream.sh)의 시작·마감·상향·정리.
#   임시 저장소와 로컬 bare 원격으로 실제 git 을 돌린다. 세션 기동은 RD_LAUNCH_STUB 대역이다.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(cd "$SCRIPT_DIR/.." && pwd)"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e.com
# 부르는 세션의 환경(자식 표식·백엔드·루트)이 판정에 섞이지 않게 한다.
unset project_root RD_CHILD_SESSION RD_AUTOPILOT HERDR_PANE_ID HC_TERMINAL_ID ORCA_TERMINAL_HANDLE ORCA_AGENT_SESSION_ID 2>/dev/null
export HERDR_ENV=1 CLAUDE_CODE_ENTRYPOINT=cli
# start 는 호출 세션을 공유 감시 데몬에 등록한다. 이 테스트가 실제 데몬에 등록하지 않게 끄고, 등록 시험만 대역으로 켠다.
export RD_WATCHD_DISABLE=1
T="$(mktemp -d)" || { echo "test_light_stream.sh: 임시 디렉터리 생성 실패 (mktemp rc≠0, TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$T" && -d "$T" ]] || { echo "test_light_stream.sh: 임시 디렉터리 경로 검증 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
T="$(cd "$T" && pwd -P)"
HOLD=""
# bgalive <PID>: 이 셸이 띄워 아직 도는 자식인가. 끝난 자식의 PID 는 다른 시험이 새로 받을 수 있고 kill -0 은 그것과 구별하지 못해, 셸의 작업표로 가린다.
bgalive() { [ -n "$1" ] || return 1; case $'\n'"$(jobs -pr)"$'\n' in *$'\n'"$1"$'\n'*) return 0 ;; esac; return 1; }
trap '! bgalive "$HOLD" || kill "$HOLD" 2>/dev/null; rm -rf "$T"' EXIT
PASS=0; FAIL=0
pass() { PASS=$((PASS+1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL+1)); echo "  FAIL: $1" >&2; }
ok() { local m="$1"; shift; if "$@"; then pass "$m"; else fail "$m — rc=${RC:-} out=${OUT:-}"; fi; }
LOG=rd-workflow-workspace/reports/tier-log.md

# ---- 대역과 저장소 원본
mkdir -p "$T/bin" "$T/seed"
printf '#!/usr/bin/env bash\nexit 1\n' > "$T/bin/herdr"
printf '#!/usr/bin/env bash\nprintf "launch-tab=wX:t9\\n" >> "$RD_LAUNCH_META_FILE"; echo ok\n' > "$T/bin/launch"
chmod +x "$T/bin/herdr" "$T/bin/launch"
export PATH="$T/bin:$PATH" RD_LAUNCH_STUB="$T/bin/launch"
# 점유 판정이 시험 셸과 점유 대역(hold)만 대조하게 하는 대역 ps 를 둔다(_test_fake_ps.sh). $T/bin 은 이미 PATH 앞에 있다.
source "$SCRIPT_DIR/_test_fake_ps.sh"
rd_test_write_own_ps "$T/bin" || exit 1
S="$T/seed"
# 정리 함수가 워크플로 파일(인계 파일 등)과 사용자 무시 파일을 가르는 기준. 배포본은 fixtures 사본, 정본 트리는 _ROOT_FILES/.gitignore 다.
IGN="$SCRIPTS/fixtures/template.gitignore"; [[ -f "$IGN" ]] || IGN="$SCRIPTS/../../.gitignore"
( cd "$S" && git init -q -b main \
  && mkdir -p rd-workflow/config rd-workflow-workspace/.lifecycle rd-workflow-workspace/reports rd-workflow-workspace/backlog/items \
  && rsync -a --exclude 'test_*' --exclude fixtures "$SCRIPTS/" rd-workflow/scripts/ \
  && printf '{\n  "team_publish": { "mode": "manual", "light": "pr" }\n}\n' > rd-workflow/config/workflow.json \
  && cp "$IGN" .gitignore && mkdir -p rd-workflow/scripts/fixtures && cp "$IGN" rd-workflow/scripts/fixtures/template.gitignore \
  && source rd-workflow/scripts/lifecycle/_lifecycle_common.sh && emit_current_task_baseline > CURRENT_TASK.md \
  && printf '# Change Request\n\n## Source FR\n-\n' > REQUEST.md \
  && printf 'schema=1\nshort-title=-\nstatus=대기 중\nfr-branch=null\nworktree-path=null\nsource-fr=-\nreview-session=null\n' > rd-workflow-workspace/.lifecycle/task-state \
  && printf '# FR\n\n## 인덱스\n\n| 날짜 | 제목 | 요약 | 종류 | 상태 | 우선순위 | 상세 |\n|---|---|---|---|---|---|---|\n' > rd-workflow-workspace/backlog/FUTURE_REQUESTS.md \
  && printf '| 날짜 | 요약 |\n|---|---|\n' > "$LOG" && echo a > a.txt && echo b > b.txt \
  && git add -A && git commit -q -m init ) || { echo "seed 준비 실패" >&2; exit 1; }
printf '# 인계 — 줄기 `one` (오탈자 수정)\n\n## 확정 결정\n\n- 사용자 원문: 「a.txt 오탈자 고쳐줘」\n- Source FR: -\n' > "$T/handoff.md"

mk() {  # <이름> <remote|local> — R 에 저장소 경로
  R="$T/$1"; cp -R "$S" "$R"
  [[ "$2" == remote ]] || return 0
  git init -q --bare -b main "$T/$1.git"
  git -C "$R" remote add origin "$T/$1.git"; git -C "$R" push -q -u origin main
}
rd() { local d="$1"; shift; OUT="$(cd "$d" && bash rd-workflow/scripts/rd "$@" 2>&1)"; RC=$?; }
start() { rd "$R" light start "$1" --handoff "$T/handoff.md"; W="$R/.worktrees/light-$1"; }
work() {  # <줄기> <파일> <내용> — tier-log 행과 함께 커밋 1개
  printf '%s\n' "$3" > "$1/$2"; printf '| d | %s |\n' "$2-$3" >> "$1/$LOG"
  git -C "$1" add -A; git -C "$1" commit -q -m "docs: $2 $3"
}
commit() { printf '%s\n' "$3" > "$1/$2"; git -C "$1" add -A -- "$2"; git -C "$1" commit -q -m "$4"; }
lrow() { sed -n "s/^slug=$1	.*	$2=\([^	]*\).*/\1/p" "$R/.git/rd-workflow/light.local" 2>/dev/null; }
oid() { git -C "$R" rev-parse "$1"; }
rmain() { git -C "$R" ls-remote origin refs/heads/main | cut -f1; }
on_remote() { local s; s="$(git -C "$T/$(basename "$R").git" log --format=%s "${2:-main}" 2>/dev/null)"; grep -qxF "$1" <<< "$s"; }
gone() { [[ ! -e "$1" ]] && ! git -C "$R" show-ref --verify --quiet "refs/heads/$2" && [[ -z "$(lrow "${2#light/}" fr-branch)" ]]; }

echo "== check"
mk chk local
rd "$R" light check; ok "대화 세션은 new" [ "$OUT" = new ]
for e in RD_CHILD_SESSION=1 RD_AUTOPILOT=1 CLAUDE_CODE_ENTRYPOINT=sdk-cli HERDR_ENV=; do
  OUT="$(cd "$R" && env "$e" bash rd-workflow/scripts/rd light check 2>&1)"
  ok "$e 이면 here 와 사유" [ "${OUT%%$'\t'*}" = here -a "${#OUT}" -gt 6 ]
done
OUT="$(cd "$R" && RD_CHILD_SESSION=1 bash rd-workflow/scripts/rd light start x --handoff "$T/handoff.md" 2>&1)"; RC=$?
t() { [[ "$RC" == 4 && ! -e "$R/.worktrees" && ! -e "$R/.git/rd-workflow/light.local" ]] && ! git -C "$R" show-ref -q light/x; }
ok "here 이면 start 는 종료 코드 4 이고 아무것도 만들지 않는다" t

echo "== 로컬 전용: 시작 → 마감 → 정리"
echo mine > "$R/b.txt"; h0="$(oid HEAD)"
start one
t() { [[ "$RC" == 0 && "$(cat "$R/b.txt")" == mine && "$(oid HEAD)" == "$h0" && "$(git -C "$R" symbolic-ref --short HEAD)" == main && "$(git -C "$W" symbolic-ref --short HEAD)" == light/one ]]; }
ok "기본 체크아웃이 dirty 여도 그 파일·브랜치를 두고 줄기를 만든다" t
TXT="$(cd "$R" && source rd-workflow/scripts/lifecycle/session_launch.sh && session_handoff_text one "$W/REQUEST.md" "$W" "$W/rd-workflow-workspace/.lifecycle/handoff.md")"
t() { grep -qF '「a.txt 오탈자 고쳐줘」' "$W/rd-workflow-workspace/.lifecycle/handoff.md" && [[ "$TXT" == *"작업: "*"오탈자 수정"* && "$TXT" == *"/handoff.md"* && "$TXT" == *"rd light finish"* && "$TXT" != *"REQUEST:"* ]]; }
ok "인계 파일에 요청 원문이 있고 인계 문구가 그 파일과 light 절차를 가리킨다" t
[[ "$(lrow one launch)" == ok && "$(lrow one launch-tab)" == wX:t9 ]] && pass "기동 결과를 기록한다" || fail "기동 기록: $(cat "$R/.git/rd-workflow/light.local")"
t() { [[ ! -e "$R/.git/rd-workflow/tasks.local" ]] && ( project_root="$R"; source "$R/rd-workflow/scripts/_task_common.sh"; [[ "$(task_resolve_target write)" == "$R" ]] ); }
ok "light 줄기가 있어도 작업 대상 자동 선택이 같다" t
rd "$R" task list
t() { [[ "$OUT" == *"light 줄기"*"진행 중"* && "$OUT" != *"진행 중인 작업이 없습니다"* && -d "$W" ]]; }; ok "목록에 보이고 반영 전에는 지우지 않는다(작업 없음 안내 없이)" t
work "$W" a.txt fixed; c="$(git -C "$W" rev-parse HEAD)"
rd "$W" light finish
t() { [[ "$RC" == 0 && "$(cat "$R/a.txt")" == fixed && "$(cat "$R/b.txt")" == mine && "$(lrow one state)" == landed && "$(lrow one push)" == none && "$(git -C "$W" rev-parse HEAD)" == "$c" ]]; }
ok "로컬 전용에서 반영하고 push=none 을 기록한다. 사용자 변경과 줄기는 그대로다" t
rd "$R" task list; t() { gone "$W" light/one && [[ "$OUT" == *"진행 중인 작업이 없습니다"* ]]; }; ok "끝난 줄기의 worktree·브랜치·기록을 지우고 작업 없음을 알린다" t

start det; work "$W" a.txt det; rd "$W" light finish
git -C "$W" checkout -q --detach; commit "$W" b.txt lost "fix: 브랜치 밖 커밋"; x="$(git -C "$W" rev-parse HEAD)"
rd "$R" task list
t() { [[ -d "$W" && "$(git -C "$W" rev-parse HEAD)" == "$x" && "$OUT" == *"정리 보류: det"*"어느 브랜치에도 없는 커밋"*"branch <이름>"* ]]; }
ok "어느 브랜치에도 없는 커밋이 체크아웃돼 있으면 지우지 않고 남기는 명령을 보인다" t
git -C "$W" branch kept; rd "$R" task list
t() { gone "$W" light/det && [[ "$(oid kept)" == "$x" ]]; }; ok "브랜치로 남긴 뒤에는 정리하고 그 커밋이 남는다" t

echo "== 중간에 죽은 명령의 종료 코드"
# macOS bash 3.2 는 산술식의 미정의 변수로 죽을 때 종료 코드를 직전 값(0)으로 둔다.
perl -pi -e 's/^cmd_check\(\) \{$/cmd_check() {\n  true; (( rd_light_unset_var > 0 ))/' "$R/rd-workflow/scripts/lifecycle/light_stream.sh"
rd "$R" light check
t() { [[ "$RC" != 0 && "$OUT" == *"rd_light_unset_var"* && "$OUT" != new ]]; }; ok "산술식의 미정의 변수로 중간에 죽으면 종료 코드가 0 이 아니다" t

echo "== 시작할 때 감시 등록"
mk watch local
W0="$R/rd-workflow/scripts/watchd/watchd.py"
printf 'import os, sys\nopen(os.environ["WCALLS"], "a").write(" ".join(sys.argv[1:]) + "\\n")\nprint("감시: 대역 등록")\nsys.exit(int(os.environ.get("WRC", "0")))\n' > "$W0"
export WCALLS="$T/watch.calls"
wstart() {  # <줄기> <등록 종료 코드> [환경...]
  local s="$1" rc="$2"; shift 2; : > "$WCALLS"
  OUT="$(cd "$R" && env RD_WATCHD_DISABLE= WRC="$rc" "$@" bash rd-workflow/scripts/rd light start "$s" --handoff "$T/handoff.md" 2>&1)"; RC=$?
}
wstart w1 0
t() { [[ "$RC" == 0 && "$(cat "$WCALLS")" == "register --launcher"* && "$OUT" == *"감시: 대역 등록"* && "$OUT" != *"알림이 오지 않습니다"* ]]; }
ok "기동에 성공하면 호출 세션을 감시에 등록한다" t
wstart w2 5
t() { [[ "$RC" == 0 && "$OUT" == *"감시: 대역 등록"*"알림이 오지 않습니다"*"rd watch register --launcher"* ]]; }
ok "등록하지 못하면 알림이 오지 않는다는 것과 다시 등록하는 명령을 알리고, 시작은 성공이다" t
mkdir -p "$T/orcabin"; printf '#!/usr/bin/env bash\nexit 1\n' > "$T/orcabin/orca"; chmod +x "$T/orcabin/orca"
wstart w3 0 HERDR_ENV= ORCA_TERMINAL_HANDLE=term_x PATH="$T/orcabin:$PATH"
t() { [[ "$RC" == 0 && -s "$WCALLS" && "$OUT" == *"Orca"*"알림이 오지 않습니다"* ]]; }
ok "Orca 로 띄우면 등록해도 이 작업의 알림이 오지 않는다고 알린다" t
wstart w4 0 RD_WATCHD_DISABLE=1
t() { [[ "$RC" == 0 && ! -s "$WCALLS" && "$OUT" == *"알림이 오지 않습니다"* ]]; }
ok "RD_WATCHD_DISABLE=1 이면 등록을 부르지 않고 알림이 오지 않는다고 알린다" t

echo "== task-state 를 추적하지 않는 저장소"
mk nots local
git -C "$R" rm -q --cached rd-workflow-workspace/.lifecycle/task-state; rm "$R/rd-workflow-workspace/.lifecycle/task-state"; git -C "$R" commit -q -m "chore: task-state 없음"
start ns; work "$W" a.txt ns
OUT="$(cd "$W" && bash rd-workflow/scripts/rd pr light-check "$(git merge-base HEAD main)" 2>&1)"
t() { [[ ! -e "$W/rd-workflow-workspace/.lifecycle/task-state" && -z "$(git -C "$W" status --porcelain)" ]]; }
ok "줄기에서 rd pr light-check 를 불러도 task-state 를 만들지 않는다" t
rd "$W" light finish
t() { [[ "$RC" == 0 && "$(git -C "$R" diff --name-only main^ main | tr '\n' ' ')" == "a.txt $LOG " ]]; }
ok "그 줄기가 마감되고 반영 커밋에 작업 파일만 들어간다" t

echo "== 원격: 두 줄기"
mk two remote
start x; X="$W"; start y; Y="$W"
work "$X" a.txt ax; work "$Y" b.txt by
rd "$X" light finish; ok "첫 줄기를 반영하고 push 한다" on_remote "docs: a.txt ax"
rd "$Y" light finish
t() { [[ "$RC" == 0 && "$(grep -c '^| d |' "$R/$LOG")" == 2 && -z "$(git -C "$R" rev-list --merges main)" ]] && on_remote "docs: b.txt by"; }
ok "둘째 줄기도 tier-log 두 행을 남기고 병합 커밋 없이 끝난다" t
t() { [[ "$(git -C "$R" log -1 --format='%an %s')" == "t docs: b.txt by" && "$(oid main)" == "$(git -C "$T/two.git" rev-parse main)" ]]; }
ok "커밋 메시지와 작성자가 줄기 커밋과 같다" t
rd "$R" task list; t() { gone "$X" light/x && gone "$Y" light/y; }; ok "push 까지 끝난 두 줄기를 정리한다" t

echo "== 충돌과 사용자 파일"
start conf; work "$W" a.txt stream; commit "$R" a.txt other "docs: other"; git -C "$R" push -q
c="$(git -C "$W" rev-parse HEAD)"; h0="$(oid main)"
rd "$W" light finish
t() { [[ "$RC" == 1 && "$OUT" == *"a.txt"*"git rebase --onto main"* && "$(oid main)" == "$h0" && "$(git -C "$W" rev-parse HEAD)" == "$c" && -z "$(git -C "$W" status --porcelain)" ]]; }
ok "충돌하면 아무것도 바꾸지 않고 푸는 순서를 알린다" t
git -C "$W" rebase -q --onto main "$c^" >/dev/null 2>&1; echo merged > "$W/a.txt"; git -C "$W" add -A; GIT_EDITOR=true git -C "$W" rebase --continue >/dev/null 2>&1
echo mine > "$R/a.txt"
rd "$W" light finish
t() { [[ "$RC" == 1 && "$(cat "$R/a.txt")" == mine && "$(oid main)" == "$h0" ]]; }; ok "겹치는 미커밋 변경이 있으면 멈추고 파일과 기본 브랜치를 둔다" t
git -C "$R" checkout -q -- a.txt
rd "$W" light finish
t() { [[ "$RC" == 0 && "$(cat "$R/a.txt")" == merged ]] && on_remote "docs: a.txt stream"; }; ok "해소한 뒤 같은 명령으로 끝난다" t
git -C "$R" config merge.autostash true
start as; work "$W" a.txt incoming; echo "local unsaved" > "$R/a.txt"; h0="$(oid main)"; r0="$(rmain)"
rd "$W" light finish
t() { [[ "$RC" == 1 && "$(cat "$R/a.txt")" == "local unsaved" && "$(oid main)" == "$h0" && -n "$r0" && "$(rmain)" == "$r0" && -z "$(git -C "$R" stash list)" && "$(git -C "$R" status --porcelain)" == " M a.txt" && "$OUT" == *"a.txt"* && "$OUT" == *"rd light finish"* ]]; }
ok "merge.autostash 가 켜져 있어도 겹치는 수정을 stash 하지 않고 멈춘다" t
git -C "$R" checkout -q -- a.txt; git -C "$R" config --unset merge.autostash; rd "$W" light finish; ok "되돌린 뒤 마감된다" [ "$RC" = 0 ]
start ign; echo local.conf >> "$R/.git/info/exclude"
echo tracked > "$W/local.conf"; git -C "$W" add -f local.conf; git -C "$W" commit -q -m "docs: conf"
echo mine > "$R/local.conf"; h0="$(oid main)"
rd "$W" light finish
t() { [[ "$RC" == 1 && "$(cat "$R/local.conf")" == mine && "$(oid main)" == "$h0" ]]; }; ok "겹치는 무시 파일을 덮어쓰지 않는다" t
rm "$R/local.conf"; rd "$W" light finish
t() { [[ "$RC" == 0 && "$(cat "$R/local.conf")" == tracked ]]; }; ok "무시 파일을 치우면 끝난다" t
start sw; work "$W" a.txt sw; git -C "$R" switch -q -c side; s0="$(oid side)"
git -C "$R" switch -q main; git -C "$R" switch -q side
rd "$W" light finish
t() { [[ "$(oid side)" == "$s0" && "$(git -C "$R" symbolic-ref --short HEAD)" == side && "$RC" == 0 && "$(git -C "$R" show main:a.txt)" == sw ]]; }
ok "기본 체크아웃이 다른 브랜치이면 그 브랜치를 두고 기본 브랜치만 옮긴다" t
git -C "$R" switch -q main

echo "== push 판정"
mk push remote
commit "$R" u.txt u "feat: unadopted"; U="$(oid main)"
start h; work "$W" a.txt h1
rd "$W" light finish
t() { [[ "$RC" == 0 && "$(lrow h push)" == held && "$OUT" == *"--adopt-ahead $U"* ]] && ! on_remote "feat: unadopted" && ! on_remote "docs: a.txt h1"; }
ok "미push 일반 커밋이 있으면 반영만 하고 보류한다" t
rd "$R" task list; t() { [[ -d "$W" && "$OUT" == *"보류"* ]]; }; ok "push 전 줄기는 지우지 않는다" t
git -C "$R" push -q origin "$U:main"; commit "$R" later.txt l "feat: later"
rd "$W" light finish
t() { [[ "$RC" == 0 && "$(lrow h push)" == done ]] && on_remote "docs: a.txt h1" && ! on_remote "feat: later"; }
ok "그 커밋이 올라간 뒤에는 채택 없이 push 하고 뒤에 생긴 커밋은 올리지 않는다" t
git -C "$R" push -q
commit "$R" v.txt v "feat: v"; V="$(oid main)"; commit "$R" w.txt w "feat: w"
start ad; work "$W" a.txt ad
rd "$W" light finish --adopt-ahead "$V"
t() { [[ "$(lrow ad push)" == held ]] && ! on_remote "feat: v" && ! on_remote "feat: w"; }; ok "채택은 지정한 커밋과 그 조상까지만이다" t
rd "$W" light finish --adopt-ahead "$(oid 'main^')"
t() { [[ "$(lrow ad push)" == done ]] && on_remote "feat: w" && on_remote "docs: a.txt ad"; }; ok "모두 채택하면 push 한다" t
start pa; A="$W"; start pb; B="$W"; work "$A" a.txt pa; work "$B" b.txt pb
git -C "$R" remote set-url --push origin "$T/none.git"
rd "$A" light finish; t() { [[ "$RC" == 1 && "$(lrow pa state)" == landed && "$(lrow pa push)" == pending ]]; }; ok "push 가 실패하면 반영됨·대기로 남는다" t
git -C "$R" remote set-url --push origin "$T/push.git"
rd "$B" light finish; t() { [[ "$RC" == 0 && "$(lrow pb push)" == done ]] && on_remote "docs: a.txt pa"; }; ok "push 대기 중인 다른 줄기의 커밋은 보류 사유가 아니다" t
n="$(git -C "$R" rev-list --count main)"; rd "$A" light finish
t() { [[ "$RC" == 0 && "$(lrow pa push)" == done && "$(git -C "$R" rev-list --count main)" == "$n" ]]; }; ok "다시 실행하면 중복 반영 없이 push 만 끝낸다" t

echo "== 마감 중 기준 이동"
# 사용자 정의 merge driver 는 merge-tree 가 L 을 만들 때(B 를 읽은 뒤) 실행된다. 그 안에서 기본 브랜치를 한 번 바꾼다.
drv() {  # <한 번 실행할 명령>
  printf '#!/usr/bin/env bash\nunset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE\nif [[ ! -e "%s/drv.done" ]]; then : > "%s/drv.done"; %s; fi\ngit merge-file -q --union "$1" "$2" "$3"\n' "$T" "$T" "$1" > "$T/bin/drv"
  chmod +x "$T/bin/drv"; rm -f "$T/drv.done"
  git -C "$R" config merge.mv.driver "$T/bin/drv %A %O %B"; mkdir -p "$R/.git/info"; echo 'm.txt merge=mv' > "$R/.git/info/attributes"
}
mk move remote
commit "$R" m.txt base "docs: m"; git -C "$R" push -q
commit "$R" u2.txt u "feat: dropped"
start rv; work "$W" m.txt stream; commit "$R" m.txt other "docs: m other"
drv "git -C $R reset -q --keep main~2"
rd "$W" light finish
t() { [[ -e "$T/drv.done" && ! -e "$R/u2.txt" ]] && ! git -C "$R" log --format=%s main | grep -q "feat: dropped" && ! on_remote "feat: dropped"; }
ok "마감 중 기준 커밋을 되돌리면 재시도를 거쳐도 뺀 커밋과 파일이 돌아오지 않는다" t
mk move2 remote
commit "$R" m.txt base "docs: m"; git -C "$R" push -q
start mv; work "$W" m.txt stream; commit "$R" m.txt other "docs: m other"; AD="$(oid main)"
drv "echo n > $R/n.txt; git -C $R add n.txt; git -C $R commit -q -m 'feat: new'"
rd "$W" light finish --adopt-ahead "$AD"
t() { [[ -e "$T/drv.done" && "$RC" == 0 && "$(lrow mv state)" == landed && "$(lrow mv push)" == held ]] && ! on_remote "feat: new" && [[ "$(git -C "$R" log --format=%s main | head -2 | tail -1)" == "feat: new" ]]; }
ok "채택한 실행이라도 판정 뒤 생긴 커밋은 올리지 않는다" t

echo "== submodule"
git init -q -b main "$T/lib"; ( cd "$T/lib" && echo s0 > f && echo conf > .gitignore && git add -A && git commit -q -m S0 )
git clone -q --bare "$T/lib" "$T/lib.git"
mksub() {
  mk "$1" remote
  ( cd "$R" && git submodule --quiet add "$T/lib.git" lib && git commit -q -m "chore: lib" && git push -q )
}
subc() { printf '%s\n' "$3" > "$1/lib/$2"; git -C "$1/lib" add -f "$2"; git -C "$1/lib" commit -q -m "lib $3"; git -C "$1" add lib; }
mksub sub
start s1; subc "$W" f s1; work "$W" a.txt s1; s1="$(git -C "$W/lib" rev-parse HEAD)"
echo wip > "$R/lib/f"; h0="$(oid main)"
rd "$W" light finish; t() { [[ "$RC" == 1 && "$(cat "$R/lib/f")" == wip && "$(oid main)" == "$h0" ]]; }; ok "submodule 안의 수정이 있으면 기본 브랜치를 옮기지 않는다" t
git -C "$R/lib" checkout -q -- f
rd "$W" light finish
t() { [[ "$RC" == 0 && "$(git -C "$R/lib" rev-parse HEAD)" == "$s1" && "$(git -C "$R/lib" rev-parse rd-light/s1)" == "$s1" && -z "$(git -C "$R" status --porcelain)" ]]; }
ok "submodule 커밋을 기본 체크아웃에 브랜치로 남기고 체크아웃을 맞춘다" t
rd "$R" task list; t() { gone "$W" light/s1 && git -C "$R/lib" cat-file -e "$s1"; }; ok "정리한 뒤에도 submodule 커밋이 있다" t
start sg; subc "$W" f sg1; work "$W" a.txt sg; subc "$W" f sg2; h0="$(oid main)"
rd "$W" light finish; t() { [[ "$RC" == 1 && "$OUT" == *"stage 한 변경"* && "$(oid main)" == "$h0" ]]; }; ok "stage 한 submodule 포인터가 있으면 반영하지 않는다" t
git -C "$W" restore --staged lib; git -C "$W/lib" checkout -q HEAD~1; rd "$W" light finish; ok "포인터를 내리면 마감된다" [ "$RC" = 0 ]
start ci; subc "$W" conf team; work "$W" a.txt ci; echo mine > "$R/lib/conf"; h0="$(oid main)"
rd "$W" light finish; t() { [[ "$RC" == 1 && "$(cat "$R/lib/conf")" == mine && "$(oid main)" == "$h0" ]]; }; ok "submodule 안의 겹치는 무시 파일을 덮어쓰지 않는다" t
# 반영 직후 중단: 기본 브랜치는 L 을 담았고 기록은 landing 인 상태를 만든다.
rm "$R/lib/conf"; rd "$W" light finish; L="$(lrow ci landed-oid)"; lib0="$s1"
git -C "$R/lib" checkout -q "$lib0"; sed -i.bak "s/state=landed/state=landing/" "$R/.git/rd-workflow/light.local"; echo mine > "$R/lib/conf"
rd "$W" light finish; t() { [[ "$RC" == 1 && "$(cat "$R/lib/conf")" == mine && "$(lrow ci state)" == landing ]]; }; ok "중단 뒤 생긴 무시 파일도 재실행이 덮어쓰지 않고 landing 에 남긴다" t
rm "$R/lib/conf"; git -C "$R/lib" checkout -q -B later "$(git -C "$R" rev-parse "$L:lib")"; subc "$R" f newer; git -C "$R" commit -q -m "chore: lib newer"; nw="$(git -C "$R/lib" rev-parse HEAD)"; n="$(git -C "$R" rev-list --count main)"
git -C "$R/lib" checkout -q "$lib0"
rd "$W" light finish
t() { [[ "$(lrow ci state)" == landed && "$(git -C "$R/lib" rev-parse HEAD)" == "$nw" && -z "$(git -C "$R" status --porcelain)" && "$(git -C "$R" rev-list --count main)" == "$n" ]]; }
ok "그 사이 다른 작업이 옮긴 submodule 커밋을 따르고 중복 반영하지 않는다" t

mksub nest
git init -q -b main "$T/inner"; ( cd "$T/inner" && echo i0 > f && git add -A && git commit -q -m I0 ); git clone -q --bare "$T/inner" "$T/inner.git"
( cd "$R/lib" && git checkout -q -B nest && git submodule --quiet add "$T/inner.git" inner && git commit -q -m "lib: inner" ) && git -C "$R" add lib && git -C "$R" commit -q -m "chore: 중첩 submodule" && git -C "$R" push -q
start ns2; git -C "$W" submodule -q update --init --recursive; work "$W" a.txt ns2; echo dirty > "$W/lib/inner/f"; h0="$(oid main)"; r0="$(rmain)"
rd "$W" light finish; t() { [[ "$RC" == 1 && "$OUT" == *"lib/inner"* && "$(oid main)" == "$h0" && -n "$r0" && "$(rmain)" == "$r0" ]]; }; ok "중첩 submodule 에 미커밋 변경이 있으면 반영하지 않는다" t
git -C "$W/lib/inner" checkout -q -- f; rd "$W" light finish; ok "치운 뒤 마감된다" [ "$RC" = 0 ]

mksub doc
start d1; D1="$W"; start d2; D2="$W"
work "$D1" a.txt d1; work "$D2" b.txt d2; echo mine > "$D1/lib/conf"; echo mine > "$D2/lib/conf"
subc "$R" conf team; sed -i.bak 's/"manual"/"pr"/' "$R/rd-workflow/config/workflow.json"; rm "$R/rd-workflow/config/workflow.json.bak"
commit "$R" b.txt other "chore: lib 포인터와 b"; git -C "$R" commit -q -am cfg; git -C "$R" push -q
git -C "$D1/lib" remote set-url origin "$T/none.git"; git -C "$D2/lib" remote set-url origin "$T/none.git"
rd "$D1" light finish
t() { [[ "$RC" == 0 && "$(cat "$D1/lib/conf")" == mine && "$(git -C "$R" diff --name-only main^ main | tr '\n' ' ')" == "a.txt $LOG " ]]; }
ok "다른 작업이 submodule 을 옮겼어도 문서 줄기가 팀 원격 없이 light 로 끝난다" t
rm "$D1/lib/conf"; rd "$R" task list; ok "그 줄기를 정리한다" gone "$D1" light/d1
rd "$D2" light finish; c="$(git -C "$D2" rev-parse HEAD)"; [[ "$RC" == 1 ]] || fail "d2 충돌이 나지 않음: $OUT"
git -C "$D2" rebase -q --onto main "$c^" >/dev/null 2>&1; echo both > "$D2/b.txt"; git -C "$D2" checkout -q --theirs -- "$LOG" 2>/dev/null
grep -v '^[<=>]' "$D2/$LOG" > "$T/log"; cp "$T/log" "$D2/$LOG"; git -C "$D2" add b.txt "$LOG"; GIT_EDITOR=true git -C "$D2" rebase --continue >/dev/null 2>&1
rd "$D2" light finish
t() { [[ "$RC" == 0 && "$(lrow d2 state)" == landed && "$(cat "$D2/lib/conf")" == mine && "$OUT" == *"rd light finish"* ]]; }
ok "직접 rebase 해 충돌을 풀면 마감되고 줄기 submodule 의 무시 파일은 남는다" t
rd "$R" task list; t() { [[ -d "$D2" && "$OUT" == *"정리 보류: d2"*"rd light finish"* ]]; }; ok "submodule 이 어긋난 줄기는 남기고 명령을 보인다" t
rm "$D2/lib/conf"; rd "$D2" light finish; rd "$R" task list; ok "파일을 치우고 그 명령을 실행하면 정리된다" gone "$D2" light/d2

echo "== 탭 정리"
mk tab local
# 수명은 하루로 둔다. 짧으면 느린 기계에서 탭을 닫기 전에 끝나, 그 번호를 새로 받은 다른 프로세스가 herdr 대역의 신호를 맞는다.
hold() { ( cd "$1" && exec sleep 86400 ) & HOLD=$!; export RD_TEST_HOLD_PIDS="$HOLD"; sleep 0.3; }
tabs() {  # <slug> — 입력 대기 세션 하나가 있는 탭을 흉내낸다. 닫으면 점유 프로세스를 끝낸다.
  cat > "$T/bin/herdr" <<EOF
#!/usr/bin/env bash
case "\$1 \$2" in
  "tab get") echo '{"result":{"tab":{"label":"$1","pane_count":1}}}' ;;
  "agent list") echo '{"result":{"agents":[{"tab_id":"wX:t9","agent_status":"idle","pane_id":"p1"}]}}' ;;
  "pane read") b=\$'\e[0m\e[38;2;136;136;136m────────\e[0m'; printf '%s\n❯\xc2\xa0\n%s\n' "\$b" "\$b" ;;
  "tab close") kill $HOLD; echo closed >> "$T/closed" ;;
  *) exit 1 ;;
esac
EOF
}
start t1; work "$W" a.txt t1; rd "$W" light finish; hold "$W"; tabs t1
rd "$R" task list; t() { [[ -s "$T/closed" ]] && gone "$W" light/t1; }; ok "herdr: 입력 대기 탭을 닫고 정리한다" t
! bgalive "$HOLD" || kill "$HOLD"; wait "$HOLD" 2>/dev/null; HOLD=""; RD_TEST_HOLD_PIDS=""
printf '#!/usr/bin/env bash\nexit 1\n' > "$T/bin/hc"; chmod +x "$T/bin/hc"
for b in hc orca; do
  start "t-$b"; work "$W" a.txt "$b"; rd "$W" light finish; sed -i.bak "s/launch-backend=herdr/launch-backend=$b/" "$R/.git/rd-workflow/light.local"; hold "$W"
  rd "$R" task list; t() { [[ -d "$W" && "$OUT" == *"정리 보류: t-$b — 세션이 열려 있음"* ]] && { [[ "$b" != orca ]] || [[ "$OUT" == *"light/t-orca"* ]]; } && { [[ "$b" != hc ]] || [[ "$OUT" == *"hc attach t-hc"* ]]; }; }
  ok "$b: 세션이 있는 동안 남기고 직접 닫으라고 알린다" t
  ! bgalive "$HOLD" || kill "$HOLD"; wait "$HOLD" 2>/dev/null; HOLD=""; RD_TEST_HOLD_PIDS=""
  rd "$R" task list; ok "$b: 닫은 뒤 정리한다" gone "$W" "light/t-$b"
done
printf '#!/usr/bin/env bash\nexit 1\n' > "$T/bin/herdr"

echo "== 줄기 실행 AI (--agent)"
# 없으면 새는 실수: light 줄기가 늘 Claude 로 뜸(플래그·models.json 무시) / 잘못된 값에 worktree·브랜치·기록을 남김 /
#   상향 뒤 작업 색인이 실행 AI 를 잃어 리뷰어 순환이 작업 AI 계열을 빼지 못함.
mk agent local
rd "$R" light start ac --handoff "$T/handoff.md" --agent codex; W="$R/.worktrees/light-ac"
t() { [[ "$RC" == 0 && "$(lrow ac agent)" == codex && "$OUT" == *"실행 AI — codex"* ]]; }; ok "--agent codex 를 기록에 남기고 실행 AI 줄을 낸다" t
echo w > "$W/b.txt"; rd "$W" light upgrade --to standard --source-fr -
t() { [[ "$RC" == 0 ]] && grep -q $'slug=ac\t.*agent=codex' "$R/.git/rd-workflow/tasks.local"; }; ok "상향하면 작업 색인 행에 실행 AI 가 남는다" t
rd "$R" light start bad --handoff "$T/handoff.md" --agent gemini
t() { [[ "$RC" != 0 && ! -e "$R/.worktrees/light-bad" && -z "$(lrow bad fr-branch)" ]] && ! git -C "$R" show-ref -q --verify refs/heads/light/bad; }
ok "잘못된 실행 AI 값이면 worktree·브랜치·기록을 만들지 않는다" t
mkdir -p "$R/rd-workflow/config"; printf '{\n  "version": 1,\n  "session": { "agent": "codex" }\n}\n' > "$R/rd-workflow/config/models.json"
git -C "$R" add -A; git -C "$R" commit -q -m "chore: models"
rd "$R" light start am --handoff "$T/handoff.md"
t() { [[ "$RC" == 0 && "$(lrow am agent)" == codex ]]; }; ok "models.json 의 session.agent 가 codex 면 플래그 없이도 codex 로 남긴다" t
rd "$R" task resolve-launch am --assume-ended
t() { [[ "$OUT" == *"수동 기동: "*"RD_AGENT=codex codex"* ]]; }; ok "Codex 줄기의 resolve-launch 수동 기동 안내가 codex 를 띄운다" t

echo "== 상향"
mk up remote
commit "$R" a.txt a1 "docs: base"; git -C "$R" push -q
start st; base="$(lrow st start-oid)"; echo wip > "$W/b.txt"
commit "$R" z.txt z "docs: z"; git -C "$R" push -q
rd "$W" light upgrade --to standard --source-fr -
TSF="$W/rd-workflow-workspace/.lifecycle/task-state"
t() { [[ "$RC" == 0 && "$(cat "$W/b.txt")" == wip && "$(git -C "$W" symbolic-ref --short HEAD)" == fr/st && "$OUT" == *"최초 등급: light"*"$base"* ]] \
  && grep -qx 'status=구현 중' "$TSF" && grep -qx "base-commit=$base" "$TSF" && grep -qx 'source-fr=-' "$TSF" && cmp -s "$T/handoff.md" "$W/rd-workflow-workspace/.lifecycle/handoff.md" \
  && grep -q 'slug=st	.*launch-tab=wX:t9' "$R/.git/rd-workflow/tasks.local" && [[ -z "$(lrow st fr-branch)" ]]; }
ok "standard: 같은 worktree 에 변경·인계·시작 커밋·기동 정보가 남는다" t
rd "$R" task list; t() { [[ -d "$W" ]] && git -C "$R" show-ref -q --verify refs/heads/fr/st; }; ok "상향 직후 목록을 봐도 지우지 않는다" t
start fu; rd "$W" light upgrade --to full
t() { [[ "$RC" == 0 ]] && grep -qx 'status=대기 중' "$W/rd-workflow-workspace/.lifecycle/task-state"; }; ok "full: Status 가 대기 중이다" t
blocked() { [[ "$RC" == 1 && "$(git -C "$W" symbolic-ref --short HEAD)" == "light/$1" ]] && ! on_remote "$2" && ! on_remote "$2" "fr/$1"; }
g0="$(oid main)"; commit "$R" q.txt q "feat: q"
start u1; echo w > "$W/b.txt"; rd "$W" light upgrade --to standard; ok "시작 때부터 있던 미채택 커밋이 있으면 멈춘다" blocked u1 "feat: q"
git -C "$R" reset -q --keep "$g0"; rd "$W" light upgrade --to standard; ok "그 커밋을 기본 브랜치에서 뺀 뒤에도 멈춘다" blocked u1 "feat: q"
start u2; work "$W" b.txt u2; commit "$R" r.txt r "feat: r"; git -C "$W" rebase -q main
rd "$W" light upgrade --to standard; ok "시작 뒤 rebase 로 들어온 미채택 커밋이 있으면 멈춘다" blocked u2 "feat: r"

mk claim remote
start cl; echo w > "$W/b.txt"
printf '#!/bin/sh\nwhile read o n r; do case "$r" in refs/heads/fr/*) exit 1;; esac; done\n' > "$T/claim.git/hooks/pre-receive"; chmod +x "$T/claim.git/hooks/pre-receive"
rd "$W" light upgrade --to standard
t() { [[ "$RC" == 0 && "$OUT" == *"다른 clone 은 이 작업이 시작된 것을 모릅니다"* && "$OUT" == *"promote.sh --short-title cl --size small"* ]] && ! git -C "$T/claim.git" show-ref -q refs/heads/fr/cl; }
ok "상향 때 원격 착수 표시가 실패하면 그 사실과 복구 명령을 보인다" t
rm "$T/claim.git/hooks/pre-receive"
( cd "$R" && RD_CHILD_SESSION=1 bash rd-workflow/scripts/lifecycle/promote.sh --short-title cl --size small --source-fr - >/dev/null 2>&1 )
ok "안내한 명령으로 착수 표시가 올라간다" git -C "$T/claim.git" show-ref -q refs/heads/fr/cl

echo "== 마감과 새 줄기 시작이 겹침"
# A 가 push=done 을 쓰는 순간(기록 파일 교체 직전)을 멈추고, 그사이 B 를 시작한다. 기록을 락 없이 쓰면 A 의 교체가 B 행을 지운다.
mk race remote
start ra; A="$W"; work "$A" a.txt ra
mkdir -p "$T/mvbin"; MVREAL="$(command -v mv)"
cat > "$T/mvbin/mv" <<EOF
#!/usr/bin/env bash
if [[ "\$*" == *light.local* ]] && grep -q 'slug=ra.*push=done' "\$2" 2>/dev/null; then : > "$T/mv.waiting"; while [[ ! -e "$T/mv.go" ]]; do sleep 0.1; done; fi
exec "$MVREAL" "\$@"
EOF
chmod +x "$T/mvbin/mv"
( cd "$A" && PATH="$T/mvbin:$PATH" bash rd-workflow/scripts/rd light finish > "$T/ra.out" 2>&1; echo $? > "$T/ra.rc" ) &
for i in $(seq 1 600); do [[ -e "$T/mv.waiting" || -e "$T/ra.rc" ]] && break; sleep 0.1; done
( sleep 2; : > "$T/mv.go" ) &
start rb; B="$W"; wait
t() { [[ -e "$T/mv.waiting" && "$(cat "$T/ra.rc")" == 0 && "$RC" == 0 && "$(lrow ra push)" == done && "$(lrow rb launch)" == ok ]]; }
ok "마감 중인 줄기의 기록 쓰기와 새 줄기 시작이 겹쳐도 두 기록이 남는다" t
work "$B" b.txt rb; rd "$B" light finish; ok "그 새 줄기가 마감된다" [ "$RC" = 0 ]

echo "== push 뒤 기록 락을 얻지 못함"
# pre-push hook 이 공유 락을 점유자 정보가 죽은 프로세스인 상태로 만든다(락 함수는 이 상태를 기다리지 않고 바로 실패를 돌려준다).
start pl; work "$W" a.txt pl
LOCKD="$(git -C "$R" rev-parse --path-format=absolute --git-common-dir)/rd-workflow/tasks.lock"
printf '#!/bin/sh\nmkdir -p "%s" && printf "pid=999999\\ncmd=archive\\nslug=other\\n" > "%s/owner"\nexit 0\n' "$LOCKD" "$LOCKD" > "$R/.git/hooks/pre-push"; chmod +x "$R/.git/hooks/pre-push"
rd "$W" light finish
t() { [[ "$RC" == 1 && "$OUT" == *"push 까지 끝났습니다"* && "$OUT" == *"cd $(printf '%q' "$W") && bash rd-workflow/scripts/rd light finish"* && "$OUT" != *"바꾼 것 없음"* && "$(rmain)" == "$(oid main)" && "$(lrow pl push)" == pending ]]; }
ok "push 뒤 기록 락을 얻지 못하면 push 가 끝났다고 알리고 재실행을 안내한다" t
rm -f "$R/.git/hooks/pre-push"; rm -rf "$LOCKD"
# 안내에 나온 명령을 그대로 실행한다(다른 폴더에서).
cmdl="$(printf '%s\n' "$OUT" | grep -o "cd .* && bash rd-workflow/scripts/rd light finish" | head -n 1)"
OUT="$(cd "$T" && bash -c "$cmdl" 2>&1)"; RC=$?
t() { [[ -n "$cmdl" && "$RC" == 0 && "$(lrow pl push)" == done ]]; }; ok "락이 풀린 뒤 안내한 명령을 그대로 실행하면 원격을 확인해 기록한다" t

echo "== 채택한 마감이 push 전 기록 락을 얻지 못함"
# 반영 기록(state=landed)을 쓴 직후 공유 락의 점유자를 죽은 프로세스로 바꿔, push=pending 기록에서 락을 얻지 못하게 한다.
commit "$R" ad3.txt x "feat: adopt3"; AD3="$(oid main)"
start pa3; work "$W" a.txt pa3
cat > "$T/mvbin/mv" <<EOF
#!/usr/bin/env bash
"$MVREAL" "\$@" || exit
if [[ "\$*" == *light.local* ]] && grep -q 'slug=pa3.*state=landed' "$R/.git/rd-workflow/light.local" 2>/dev/null && [[ ! -e "$T/pa3.done" ]]; then : > "$T/pa3.done"; printf 'pid=999999\ncmd=archive\nslug=other\n' > "$LOCKD/owner"; fi
EOF
chmod +x "$T/mvbin/mv"
OUT="$(cd "$W" && PATH="$T/mvbin:$PATH" bash rd-workflow/scripts/rd light finish --adopt-ahead "$AD3" 2>&1)"; RC=$?
t() { [[ "$RC" == 1 && "$OUT" == *"cd $(printf '%q' "$W") && bash rd-workflow/scripts/rd light finish --adopt-ahead $AD3"* ]]; }
ok "채택한 마감이 push 전에 기록 락을 얻지 못하면 채택값을 담은 재실행 명령을 안내한다" t
rm -rf "$LOCKD"
cmdl="$(printf '%s\n' "$OUT" | grep -o "cd .* && bash rd-workflow/scripts/rd light finish --adopt-ahead [0-9a-f]*" | head -n 1)"
OUT="$(cd "$T" && bash -c "$cmdl" 2>&1)"; RC=$?
t() { [[ -n "$cmdl" && "$RC" == 0 && "$(lrow pa3 push)" == done ]] && on_remote "docs: a.txt pa3"; }; ok "그 명령을 그대로 실행하면 채택대로 push 된다" t

echo "== push 도중의 Ctrl-C"
# 셸이 INT 를 잃어도 멈추는지 본다(fixtures/int_lost.sh). 없으면 새는 실수: 끊은 뒤에도 다음 단계로 가고 종료 코드가 0 이다.
source "$SCRIPTS/fixtures/int_lost.sh"
mksub intr
start ic; work "$W" a.txt ic; cd "$W"
TMP="$T" int_lost_run "push -q --no-follow-tags" land bash rd-workflow/scripts/rd light finish; RC=$IL_RC; OUT="$IL_OUT"; cd "$T"
t() { [[ "$RC" == 130 && "$(rmain)" == "$(oid main)" && "$(lrow ic push)" == pending && "$OUT" != *"완료"* ]]; }; ok "올라간 직후 끊으면 INT 로 멈추고 끝났다고 알리지 않는다" t
rd "$W" light finish; t() { [[ "$RC" == 0 && "$(lrow ic push)" == done ]]; }; ok "다시 실행하면 이어서 끝난다" t
cd "$R"; TMP="$T" int_lost_run "submodule update -- lib" - bash rd-workflow/scripts/rd light start is --handoff "$T/handoff.md"; RC=$IL_RC; OUT="$IL_OUT"; cd "$T"
t() { [[ "$RC" == 130 && "$OUT" != *"원격 접근이 필요합니다"* && "$(lrow is launch)" == launching ]]; }; ok "submodule 을 받다 끊으면 원격 받기와 세션 기동으로 가지 않는다" t

echo "light_stream: PASS=$PASS FAIL=$FAIL"
[[ "$FAIL" == 0 ]]
