#!/usr/bin/env bash
# 병렬 줄기 감시. 상태가 바뀔 때만 한 줄씩 출력합니다(Monitor 이벤트용). bash 3.2 호환.
#   STREAM <slug> <idle|done|blocked|error|gone>   세션 상태 변화
#     blocked 는 두 관측이 모두 blocked 여도 그 사이 백엔드의 변화 표지(herdr 는 state_change_seq, herdr app 은 status_ms)가
#     바뀌었으면 다시 냅니다(질문 선택 창에 답한 직후 감시 주기 안에 권한 창이 새로 뜸). 변화 표지를 주지 않는 백엔드에서는 상태 변화만 냅니다.
#     세션은 줄기를 띄운 백엔드(작업 색인의 launch-backend, 빈 값은 herdr)의 동작으로 읽습니다(docs/guides/session-backends.md).
#     상태를 읽는 동작이 없는 백엔드(orca)의 줄기와, 그 주기에 판정하지 못한 줄기(조회 시간 초과 등)는 건너뜁니다.
#   CTX <slug> <N>% <idle|done|working> @<구간>       세션의 컨텍스트가 문턱(기본 85) 이상
#   CTX <slug> <N>% <idle|done|working> 긴급 @<구간>  세션의 컨텍스트가 긴급 문턱(기본 100) 이상
#     구간은 문턱을 넘은 때부터 문턱 아래로 내려갈 때까지이고, <구간> 은 그 시작 시각(epoch 초)입니다. 같은 구간의 두 줄은 같은 <구간> 을 씁니다.
#     줄기마다 구간의 문턱 줄 한 번, 긴급 줄 한 번을 냅니다. 상태가 바뀌거나 감시를 다시 걸어도 다시 내지 않습니다.
#     긴급 줄은 같은 구간의 문턱 줄을 낸 뒤에만 냅니다(문턱을 거치지 않고 긴급 문턱을 넘으면 문턱 줄·긴급 줄 순서로 함께 냄).
#   QUEUE <발행 큐 줄;...>                    발행 큐에 처리할 요청이 생김
#   QUEUE 조회 실패 (rc=N): <오류 첫 줄>       발행 큐를 읽지 못함(그동안 생존 표시를 남기지 않음). 회복하면 처리할 큐 줄을 QUEUE 로 다시 냄
#   REPORT <절대 경로>                        줄기가 질문(-question.md)·마감 보고(-closing.md)·구현 세션 전환 요청(-relaunch.md)을 새로 씀
#     같은 체크아웃에서 감시가 여럿 돌면 담당 감시 하나만 CTX 를 냅니다. 담당은 살아 있는 동안 바뀌지 않습니다.
#   호출 세션이 할 일 없는 사건은 내지 않습니다(do.md 「감시 이벤트 처리」). 질문 파일 첫 줄로 판정합니다:
#     첫 줄이 「호출 세션은 답하지 않음」·「답변 완료」 인 질문의 REPORT(보고 기록은 남김),
#     「호출 세션은 답하지 않음」 질문이 있는 줄기의 STREAM blocked·idle·done(상태 기억은 바꿈. 그 blocked 는 사용자에게 띄운 창입니다).
#   전환 요청 보고(reports/<slug>-relaunch.md)가 있는 줄기의 STREAM gone 도 내지 않습니다(상태 기억은 바꿈). 재기동(fr_do/relaunch.sh)이
#     설계 탭을 닫고 새 세션을 띄우는 동안이며, 재기동은 끝나면 그 보고를 waves/closed/ 로 옮깁니다.
#     비어 있는 보고 파일은 쓰는 중으로 보고 판정을 미룹니다(보고 기록도 남기지 않아 다음 훑기가 다시 판정).
# 줄기 목록: <상태 폴더>/active.tsv 첫 열(/fr do 줄기)과 fr_do_index_streams(_state.sh — promote·rd light start 로 띄운 진행 중 줄기)를 합친 것.
#   같은 slug 는 한 번만 봅니다. 색인의 진행 중 행이 먼저입니다(그 행이 실제 브랜치를 압니다). 줄기의 로컬 브랜치(fr/<slug>, light 줄기는 light/<slug>)가 없는 낡은 줄은 건너뜁니다.
# 보고 폴더: <상태 폴더>/reports/. 컨텍스트 알림 기록: <상태 폴더>/watch-ctx/<slug>.1·.2
# CTX 담당 감시 기록: <상태 폴더>/watch-owner/owner.<세대>(내용: 그 세대 담당 감시의 PID). 가장 큰 세대가 지금 담당입니다.
# 발행 큐를 읽은 반복마다 큐에 감시 생존 표시를 남깁니다(작업 세션의 rd publish request·wait 가 감시 없음을 경고하는 근거).
# 큐를 읽지 못한 반복은 표시를 남기지 않으므로, 조회 실패가 5분 넘게 이어지면 작업 세션도 경고합니다.
# 큐 명령은 rd 를 거치지 않습니다(rd 는 하위 명령 전에 기본 체크아웃의 작업 상태를 점검하며, 그 실패가 큐 조회를 막지 않게 함).
# env: RD_FR_DO_WATCH_INTERVAL(30) RD_FR_DO_CTX_LIMIT(85) RD_FR_DO_CTX_URGENT(100)
#      RD_FR_DO_QUEUE_CMD(bash rd-workflow/scripts/lifecycle/publish_queue.sh status)
#      RD_FR_DO_BEAT_CMD(bash rd-workflow/scripts/lifecycle/publish_queue.sh _beat fr-do)
# 기억의 위치: 줄기 상태(prev.<slug>·rep.<slug>·seq.<slug>·pane.<slug>)와 큐(prevq·prevqe)는 루프 방식에서 프로세스 안(임시 폴더)에만 있고,
#   --once 방식에서는 <상태 폴더>/watch-state/<키> 파일입니다. 보고 기록(watch-seen.tsv)과 컨텍스트 기록(watch-ctx/)은 두 방식이 같은 파일을 씁니다.
# 한 번만 훑기(공유 데몬의 scan.sh 가 부름): 줄은 stdout 이 아니라 묶음 폴더에 쌓습니다.
#   --once --stage-dir <묶음 폴더>    실제 기록을 고치지 않습니다. 실제 기록 위에 <묶음 폴더>/watch/ 를 덮어 읽어 판정하고,
#                                     바뀔 기억은 <묶음 폴더>/watch/ 에(watch-state/<키>, watch-seen.tsv 에 덧붙일 줄, watch-ctx/<이름>.
#                                     watch-ctx 의 빈 파일은 「기록 지움」), 낸 줄은 <묶음 폴더>/lines 에 덧붙입니다. stdout 에는 아무것도 내지 않고
#                                     생존 표시(_beat)도 남기지 않습니다. 묶음 폴더에 쓰지 못하면 종료 코드 6, 큐 조회가 실패했으면 4(그 줄은 lines 에 남음).
#                                     같은 묶음 폴더로 다시 부르면 앞 기억 위에서 이어 판정하므로 같은 줄을 두 번 더하지 않습니다.
#                                     살아 있는 루프 감시가 CTX 담당이면 CTX 판단을 건너뛰고, 없으면 직접 판단합니다(담당 세대 파일은 만들지 않음).
#   --commit --stage-dir <묶음 폴더>  <묶음 폴더>/watch/ 의 내용을 watch-state/·watch-seen.tsv·watch-ctx/ 에 파일마다 임시 파일 + mv 로 반영하고 watch/ 를 지웁니다.
#   두 방식 모두 watch-stage/current 를 고치지 않습니다(공개와 정리는 scan.sh 의 몫).
# 실행: bash rd-workflow/scripts/fr_do/watch.sh [--once --stage-dir <폴더> | --commit --stage-dir <폴더>]
MODE=loop; SD=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --once) MODE=once ;;
    --commit) MODE=commit ;;
    --stage-dir) SD="${2:-}"; [[ $# -ge 2 ]] && shift ;;
    *) echo "watch.sh: 알 수 없는 인자 $1" >&2; exit 2 ;;
  esac
  shift
done
ONCE=""; [[ "$MODE" == once ]] && ONCE=1
if [[ "$MODE" != loop ]]; then
  [[ -n "$SD" && -d "$SD" ]] || { echo "watch.sh: --stage-dir 로 받은 묶음 폴더가 없습니다" >&2; exit 2; }
  SD="$(cd "$SD" && pwd)" || exit 2
  SDW="$SD/watch"; SWS="$SDW/watch-state"; SCX="$SDW/watch-ctx"
fi
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/_state.sh"
ROOT="$(fr_do_main_root)" || exit 1
cd "$ROOT" || exit 1
# 줄기의 세션은 그 줄기를 띄운 백엔드(작업 색인의 launch-backend, 빈 값은 herdr)의 동작으로 읽습니다.
#   동작 표: docs/guides/session-backends.md. 색인은 기준 체크아웃의 저장소 것을 읽습니다(project_root).
project_root="$ROOT"
source "$HERE/../lifecycle/_lifecycle_common.sh"
source "$HERE/../lifecycle/_tasks_index.sh"
source "$HERE/../lifecycle/session_launch.sh"
STATE="$(fr_do_state_dir)" || exit 1
LIST="$STATE/active.tsv"
REPORTS="$STATE/reports"
# 이 체크아웃이 목표 루프의 것이면 그 루프 브랜치. 색인은 저장소 전체가 함께 쓰므로 자기 대상의 작업만 골라 봅니다.
GOAL="$(rd_goal_ctx_fill "$ROOT" >/dev/null 2>&1 && printf '%s' "$RD_GOAL_BRANCH")"
CTX_LIMIT="${RD_FR_DO_CTX_LIMIT:-85}"
CTX_URGENT="${RD_FR_DO_CTX_URGENT:-100}"
QUEUE_CMD="${RD_FR_DO_QUEUE_CMD:-bash rd-workflow/scripts/lifecycle/publish_queue.sh status}"
BEAT_CMD="${RD_FR_DO_BEAT_CMD:-bash rd-workflow/scripts/lifecycle/publish_queue.sh _beat fr-do}"
CTXD="$STATE/watch-ctx"
# 담당 파일은 알림 기록과 다른 폴더에 둡니다. 같은 폴더면 slug 가 owner 인 줄기의 기록(owner.1·.2)과 이름이 겹칩니다(턴 024 F12).
OWND="$STATE/watch-owner"
OWNF="$OWND/owner"   # 세대 파일 이름 앞부분(owner.<세대>)
[[ "$MODE" == loop ]] && { mkdir -p "$REPORTS" "$CTXD" "$OWND" || exit 1; }
# 키별 상태는 임시 디렉터리의 파일로 둡니다(bash 3.2 에는 연관 배열이 없음).
ST="$(mktemp -d "${TMPDIR:-/tmp}/fr-do-watch.XXXXXX")" || exit 1
trap 'rm -rf "$ST"; rm -f "$OWNF.tmp.$$" "$OWND/rec.tmp.$$"' EXIT
trap 'exit 0' INT TERM
# --once 에서 seen.<이름> 은 프로세스 안 기억이고(시작할 때 실제·묶음 폴더의 watch-seen.tsv 로 채움), 나머지 키는 파일입니다(묶음 폴더 우선).
# 묶음 폴더에 쓰지 못하면 --once 는 실패 코드 6 으로 끝납니다. 루프 방식은 지금처럼 쓰기 결과를 보지 않습니다.
wfail() { [[ -n "$ONCE" ]] && exit 6; return 0; }
get() {
  if [[ -n "$ONCE" && "$1" != seen.* ]]; then
    if [[ -f "$SWS/$1" ]]; then cat "$SWS/$1" 2>/dev/null; else cat "$STATE/watch-state/$1" 2>/dev/null; fi
  else cat "$ST/$1" 2>/dev/null; fi
}
put() {
  if [[ -n "$ONCE" && "$1" != seen.* ]]; then printf '%s' "$2" > "$SWS/$1" || wfail
  else printf '%s' "$2" > "$ST/$1"; fi
}
# 사건 줄: 루프 방식은 stdout, --once 는 묶음 폴더의 lines 에 덧붙입니다.
out() {
  if [[ -n "$ONCE" ]]; then printf '%s\n' "$1" >> "$SD/lines" || exit 6; else echo "$1"; fi
}
# 컨텍스트 알림 기록은 상태 폴더에 둡니다. Monitor 만료로 감시를 다시 걸어도 같은 구간을 다시 알리지 않습니다.
# 단계마다 파일 하나입니다: <slug>.1(문턱 알림)·<slug>.2(긴급 알림), 내용 "<구간> <pane> <출력>".
# <출력> 은 기록을 만들 때 0 이고 그 줄을 낸 뒤 1 로 바꿉니다. 기록을 만든 뒤 줄을 내기 전에 감시가 끝나면 0 으로 남으므로,
# 다음 담당이 그 줄을 같은 구간 ID 로 냅니다(턴 024 F13). 줄을 낸 직후 1 로 바꾸기 전에 끝나면 같은 줄이 한 번 더 나갈 수 있고,
# 호출 세션은 같은 구간 ID 의 처리 기록으로 그 줄을 알아봅니다(do.md).
# 기록은 담당 감시 하나만 씁니다. 임시 파일에 다 쓴 뒤 mv 로 한 번에 바꾸므로, 쓰는 도중에 감시가 끝나도 기록이 빈 채로 남지 않습니다(턴 026 F14).
# 임시 파일은 같은 상태 폴더 아래(watch-owner/)에 둡니다. 다른 파일 시스템이면 mv 가 한 번에 바뀌지 않습니다.
cread() {
  if [[ -n "$ONCE" && -f "$SCX/$1" ]]; then cat "$SCX/$1" 2>/dev/null; else cat "$CTXD/$1" 2>/dev/null; fi
}
cset() {
  if [[ -n "$ONCE" ]]; then printf '%s' "$2" > "$SCX/$1" || exit 6; return 0; fi
  printf '%s' "$2" > "$OWND/rec.tmp.$$" && mv -f "$OWND/rec.tmp.$$" "$CTXD/$1"
}
# --once 의 기록 지움은 묶음 폴더에 빈 파일로 남깁니다(--commit 이 실제 기록을 지움). 지울 기록이 없으면 아무것도 쓰지 않습니다.
cclear() {
  local k
  if [[ -n "$ONCE" ]]; then
    for k in "$1.1" "$1.2"; do [[ -n "$(cread "$k")" ]] && { : > "$SCX/$k" || exit 6; }; done
    return 0
  fi
  rm -f "$CTXD/$1.1" "$CTXD/$1.2"
}
# CTX 는 담당 감시 하나만 판단합니다. 감시마다 판단하면 기록을 읽고 쓰는 사이에 다른 감시가 끼어들어 같은 구간을 두 번 알리거나
# 긴급 줄이 문턱 줄을 앞지릅니다(final diff review 턴 014~022). 담당은 가장 큰 세대 파일(watch-owner/owner.<세대>)에 PID 를 적은 감시입니다.
# 담당이 살아 있는 동안에는 다른 감시가 더 큰 세대를 만들지 않으므로 담당이 바뀌지 않습니다.
# 담당 파일이 없거나 담당이 죽었으면 다음 세대 파일을 만들어 이어받습니다. 다 쓴 임시 파일을 하드 링크로 걸므로(이미 있으면 실패)
# 같은 세대는 한 감시만 가집니다. 이어받을 때 남의 파일을 옮기거나 지우지 않으므로 지금 담당의 파일이 잠시라도 사라지지 않습니다.
# 살아 있는지는 kill -0 로 보고, 그 PID 가 이 감시 스크립트인지 ps 로 확인합니다. ps 를 쓸 수 없는 환경이면 kill -0 결과만 씁니다.
alive_watch() {
  [[ "$1" == "$$" ]] && return 0
  kill -0 "$1" 2>/dev/null || return 1
  local c
  c="$(ps -p "$1" -o command= 2>/dev/null)" || return 0
  [[ "$c" == *fr_do/watch.sh* ]]
}
# 세대 번호 목록과 가장 큰 세대. 끝난 담당의 파일은 남겨 둡니다. 지우면 가장 큰 세대가 작아져, 그 순간 낮은 세대로 담당이 된 감시와
# 오래 멈췄다 깨어나 높은 세대를 만든 감시가 겹칠 수 있습니다. 남은 파일은 PID 가 죽었으므로 다음 감시가 이어받고 그 감시가 지웁니다.
owner_gens() { local f n; for f in "$OWNF".*; do n="${f##*/owner.}"; [[ "$n" =~ ^[0-9]+$ ]] && echo "$n"; done; }
owner_gen() { owner_gens | sort -n | tail -1; }
ctx_owner() {
  local g o r k
  g="$(owner_gen)"
  if [[ -n "$g" ]]; then
    o="$(cat "$OWNF.$g" 2>/dev/null)"
    [[ "$o" == "$$" ]] && return 0
    alive_watch "$o" && return 1
  else
    g=0
  fi
  printf '%s' "$$" > "$OWNF.tmp.$$"
  ln "$OWNF.tmp.$$" "$OWNF.$((g + 1))" 2>/dev/null; r=$?
  rm -f "$OWNF.tmp.$$"
  [[ $r -eq 0 ]] || return 1
  # 오래 멈췄다 깨어난 감시는 이미 정리된 낮은 세대를 만들 수 있습니다. 만든 세대가 가장 큰 세대가 아니면 물러납니다.
  if [[ "$(owner_gen)" != "$((g + 1))" ]]; then rm -f "$OWNF.$((g + 1))"; return 1; fi
  # 지난 세대 파일은 지웁니다. 담당 판정은 가장 큰 세대만 보므로 작은 세대를 지워도 판정이 바뀌지 않습니다.
  for k in $(owner_gens); do
    [[ "$k" -lt "$((g + 1))" ]] && rm -f "$OWNF.$k"
  done
  return 0
}
# reports/*.md 의 "<이름><TAB><mtime><TAB><크기>" 줄. 어느 OS 에서나 같게 python 으로 읽습니다(date -r 은 BSD 전용).
# mtime 과 크기는 한 번의 stat 에서 읽습니다. 따로 읽으면 그 사이에 빈 파일이 채워질 때 빈 때의 mtime 을 기록하고 채운 내용으로
#   REPORT 를 내므로, 다음 훑기가 바뀐 mtime 을 보고 같은 보고를 다시 냅니다.
report_mtimes() {
  python3 -I -c 'import os,sys
d=sys.argv[1]
for n in sorted(os.listdir(d)):
    p=os.path.join(d,n)
    if n.endswith(".md") and os.path.isfile(p):
        s=os.stat(p)
        print(n+"\t"+repr(s.st_mtime)+"\t"+str(s.st_size))' "$REPORTS" 2>/dev/null
}
# 알린 보고는 상태 폴더의 watch-seen.tsv("<이름><TAB><mtime>")에 남깁니다. 감시를 다시 걸면 이 기록과 비교하므로
# 이미 알린 보고는 다시 알리지 않고, 감시가 꺼져 있던 동안(첫 기동 전·Monitor 재등록 사이) 쓰인 보고는 알립니다.
# 질문 파일 첫 줄 표시. handoff.py 의 USER_QA_MARKER·USER_QA_DONE 과 같은 문구입니다 — 바꾸면 함께 바꿉니다.
QA_WAIT="사용자 직접 답변 — 호출 세션은 답하지 않음"
QA_DONE="사용자 직접 답변 — 답변 완료"
# qa_first <slug> — reports/<slug>-question.md 의 첫 줄(줄 끝 공백·CR 제외). 파일이 없으면 빈 값입니다.
qa_first() { [[ -f "$REPORTS/$1-question.md" ]] && head -n 1 "$REPORTS/$1-question.md" 2>/dev/null | sed 's/[[:space:]]*$//'; return 0; }
SEEN="$STATE/watch-seen.tsv"
SEEN_W="$SEEN"   # 새로 알린 보고를 덧붙이는 파일(--once 는 묶음 폴더의 것)
[[ -n "$ONCE" ]] && SEEN_W="$SDW/watch-seen.tsv"
for f in "$SEEN" "${ONCE:+$SDW/watch-seen.tsv}"; do
  if [[ -n "$f" && -f "$f" ]]; then
    while IFS=$'\t' read -r n m; do
      [[ -n "$n" ]] && put "seen.$n" "$m"
    done < "$f"
  fi
done
QFAIL=0
# --commit: 묶음 폴더의 watch/ 를 실제 기록에 반영하고 지웁니다. 파일마다 같은 폴더의 임시 파일 + mv 입니다.
commit_stage() {
  local w="$SDW" f n t d
  [[ -d "$w" ]] || return 0
  d="$STATE/watch-state"
  if [[ -d "$w/watch-state" ]]; then
    mkdir -p "$d" || return 1
    for f in "$w/watch-state"/*; do
      [[ -f "$f" ]] || continue; n="${f##*/}"; t="$d/.tmp.$$"
      cp "$f" "$t" && mv -f "$t" "$d/$n" || { rm -f "$t"; return 1; }
    done
  fi
  if [[ -s "$w/watch-seen.tsv" ]]; then
    t="$STATE/.watch-seen.tmp.$$"
    { [[ -f "$SEEN" ]] && cat "$SEEN"; cat "$w/watch-seen.tsv"; } > "$t" && mv -f "$t" "$SEEN" || { rm -f "$t"; return 1; }
  fi
  if [[ -d "$w/watch-ctx" ]]; then
    mkdir -p "$CTXD" || return 1
    for f in "$w/watch-ctx"/*; do
      [[ -f "$f" ]] || continue; n="${f##*/}"
      if [[ -s "$f" ]]; then
        t="$CTXD/.tmp.$$"
        cp "$f" "$t" && mv -f "$t" "$CTXD/$n" || { rm -f "$t"; return 1; }
      else
        rm -f "$CTXD/$n" || return 1
      fi
    done
  fi
  rm -rf "$w"
}
if [[ "$MODE" == commit ]]; then commit_stage; exit $?; fi
# 볼 줄기: 한 줄 <slug>⇥<브랜치>⇥<submodule|->⇥<백엔드|->. 백엔드가 - 이면 색인에서 찾습니다.
#   색인 행을 먼저 둡니다. active.tsv 에 남은 끝난 줄기의 이름을 light 작업이 다시 쓰면 fr/<slug> 가 없어 가려지기 때문입니다.
#   active.tsv 의 줄기는 색인이 정리 대기·기동 미확인이어도 봅니다. /fr do 는 마감(close.sh)이 줄을 지울 때까지 사건을 받습니다(do.md).
stream_rows() {
  { fr_do_index_streams "$GOAL"
    [[ -f "$LIST" ]] && awk -F'\t' '$1 != "" { print $1 "\tfr/" $1 "\t-\t-" }' "$LIST"; } | awk -F'\t' '!seen[$1]++'
}
scan_body() {
  if [[ -n "$ONCE" ]]; then
    # CTX 담당: 살아 있는 루프 감시가 담당이면 건너뜁니다. 담당 파일은 만들지도 고치지도 않습니다.
    own=1; g="$(owner_gen)"
    if [[ -n "$g" ]]; then o="$(cat "$OWNF.$g" 2>/dev/null)"; alive_watch "$o" && own=""; fi
  else
    own=""; ctx_owner && own=1
  fi
  while IFS=$'\t' read -r s br repo be <&3; do
    [[ -z "$s" ]] && continue
    # 줄기의 로컬 브랜치가 없다고 git 이 답한(rc 1) 줄은 끝난 줄기의 낡은 줄입니다(pick.sh·중복 착수 확인과 같은 기준).
    #   세션을 읽지 않고 건너뜁니다. 같은 slug 로 다시 뜨면 처음부터 알리도록 이전 상태 기억을 지웁니다. git 실패는 건너뛰지 않습니다.
    [[ "$repo" == - ]] && repo=.
    grc=0; git -C "$repo" show-ref --verify --quiet "refs/heads/$br" 2>/dev/null || grc=$?
    if [[ "$grc" -eq 1 ]]; then put "prev.$s" ""; put "rep.$s" ""; put "seq.$s" ""; continue; fi
    # 에이전트 이름은 slug 와 다를 수 있습니다(32자 초과면 잘림). 이벤트 줄은 slug 를 씁니다.
    [[ "$be" != - ]] || be="$(fr_do_stream_backend "$s")"
    # 상태를 읽는 동작이 없는 백엔드와 이번 주기에 판정하지 못한 줄기(rc 1)는 건너뜁니다. 이전 상태 기억·컨텍스트 기록을
    #   바꾸지 않으므로 다음 주기가 이어서 판정합니다(조회가 잠깐 실패한 주기에 gone 을 내지 않음).
    session_backend_has "$be" status || continue
    info="$(session_backend_call "$be" status "$(fr_do_agent_name "$s")" </dev/null 2>/dev/null)" || continue
    # 한 줄 <상태>⇥<변화 표지>⇥<화면 ID>. 빈 칸이 있을 수 있어 read 로 나누지 않습니다(탭은 이어진 구분자를 하나로 읽음).
    st="${info%%$'\t'*}"; rest="${info#*$'\t'}"; sq="${rest%%$'\t'*}"; pn="${rest#*$'\t'}"
    [[ -z "$st" ]] && st=gone
    # 화면 ID 가 바뀌었으면 같은 slug 로 새로 띄운 줄기입니다. 이전 줄기의 상태 기억이 새 줄기의 첫 사건을 막지 않게 지웁니다(아래 컨텍스트 기록과 같은 기준).
    if [[ -n "$pn" && "$pn" != "$(get "pane.$s")" ]]; then
      [[ -z "$(get "pane.$s")" ]] || { put "prev.$s" ""; put "rep.$s" ""; put "seq.$s" ""; }
      put "pane.$s" "$pn"
    fi
    # working 중에도 읽습니다. subagent 를 오래 기다리는 턴은 working 이 이어지는 동안 문턱을 넘습니다(2026-11-22 107%).
    if [[ -n "$own" ]] && [[ "$st" == idle || "$st" == done || "$st" == working ]]; then
      scr="$(session_backend_call "$be" screen "$pn" 8 </dev/null 2>/dev/null)"
      # 상태줄은 입력줄(❯) 아래에 있습니다. 마지막 입력줄 아래에서만 찾아, 작업 출력에 보인 같은 형식의 수치를 읽지 않습니다.
      # 입력줄이 안 보이면(스크롤 등) 상태줄인지 확인할 수 없으므로 읽지 않습니다. 컨텍스트 표시를 끈 세션은 아무것도 찾지 않습니다.
      # self_compact.sh 의 컨텍스트 판독과 같은 식 — 바꾸면 함께 바꿉니다.
      pct="$(printf '%s\n' "$scr" | awk '/^❯/ { f = 1; b = ""; next } f { b = b $0 "\n" } END { printf "%s", b }' | grep -o '[0-9]*% [0-9]*k/' | tail -1 | cut -d% -f1)"
      # 알림 기록은 상태와 무관하게 줄기마다 하나입니다. 문턱 알림 파일(<slug>.1)이 있으면 이번 구간의 문턱 줄을 정했습니다.
      bid=""; bpn=""; bok=""; read -r bid bpn bok <<EOT
$(cread "$s.1")
EOT
      # 화면 ID(herdr 는 pane, herdr app 은 터미널 주소)가 다르면 같은 slug 로 새로 띄운 줄기이므로 이전 줄기의 기록을 지웁니다(감시를 다시 걸면 pane 은 그대로).
      if [[ -n "$bid" && "$bpn" != "$pn" ]]; then cclear "$s"; bid=""; fi
      if [[ -n "$pct" && "$pct" -ge "$CTX_LIMIT" ]]; then
        if [[ -z "$bid" ]]; then
          bid="$(date +%s)"; bok=0; cset "$s.1" "$bid $pn 0"
        fi
        # 문턱 줄을 먼저 냅니다. 출력 표시가 0 이면 아직 내지 않은 줄이므로 같은 구간 ID 로 냅니다.
        if [[ -n "$bid" && "$bok" == 0 ]]; then out "CTX $s $pct% $st @$bid"; cset "$s.1" "$bid $pn 1"; fi
        if [[ -n "$bid" ]]; then
          ubid=""; upn=""; uok=""; read -r ubid upn uok <<EOT
$(cread "$s.2")
EOT
          if [[ -z "$ubid" && "$pct" -ge "$CTX_URGENT" ]]; then ubid="$bid"; uok=0; cset "$s.2" "$bid $pn 0"; fi
          if [[ -n "$ubid" && "$uok" == 0 ]]; then out "CTX $s $pct% $st 긴급 @$ubid"; cset "$s.2" "$ubid $pn 1"; fi
        fi
      fi
      [[ -n "$pct" && "$pct" -lt "$CTX_LIMIT" ]] && cclear "$s"
    fi
    if [[ "$(get "prev.$s")" != "$st" ]]; then
      case "$st" in
        # 줄기가 사용자 답을 기다리는 중(질문 파일 대기 표시)이면 blocked 는 사용자에게 띄운 창이라 내지 않습니다.
        blocked) [[ "$(qa_first "$s")" != "$QA_WAIT" ]] && out "STREAM $s $st"; put "rep.$s" "$st" ;;
        # 전환 요청 보고가 있는 동안의 gone 은 재기동이 설계 탭을 닫은 것이라 내지 않습니다(do.md 「감시 이벤트 처리」).
        gone|error) [[ "$st" == gone && -f "$REPORTS/$s-relaunch.md" ]] || out "STREAM $s $st"; put "rep.$s" "$st" ;;
        # 줄기가 사용자 답을 기다리는 중(질문 파일 대기 표시)이면 호출 세션이 할 일이 없으므로 내지 않습니다.
        idle|done) [[ "$(get "rep.$s")" != rest && "$(qa_first "$s")" != "$QA_WAIT" ]] && out "STREAM $s $st"; put "rep.$s" rest ;;
        # 다시 일하기 시작하면 휴지 표시를 지워, 일을 마치고 다시 멈출 때 알립니다(idle·done 사이 전환만 억제).
        *) put "rep.$s" "" ;;
      esac
      put "prev.$s" "$st"
    elif [[ "$st" == blocked && -n "$sq" && -n "$(get "seq.$s")" && "$sq" != "$(get "seq.$s")" ]]; then
      # blocked 가 이어지지만 그 사이 상태가 바뀌었다 돌아왔습니다. 떠 있는 창이 앞 창과 다를 수 있으므로 다시 알립니다(사용자 답 대기 중이면 내지 않음).
      [[ "$(qa_first "$s")" != "$QA_WAIT" ]] && out "STREAM $s blocked"
    fi
    put "seq.$s" "$sq"
  done 3< <(stream_rows)
  mt="$(report_mtimes)"
  while IFS=$'\t' read -r n m sz; do
    [[ -n "$n" ]] || continue
    if [[ "$(get "seen.$n")" != "$m" ]]; then
      # 비어 있으면 쓰는 중(파일을 비운 뒤 쓰는 도구)입니다. 표시 줄을 읽기 전이므로 내지도 기록하지도 않고 다음 훑기에 다시 봅니다.
      #   비었는지는 mtime 과 같은 stat 의 크기로 봅니다(report_mtimes).
      [[ "$sz" != 0 ]] || continue
      # 사용자가 줄기 탭에서 직접 답하는 질문은 대기 중이든 답을 마쳤든 호출 세션이 할 일이 없으므로 내지 않고, 다시 세지 않도록 기록만 남깁니다.
      #   두 표시 줄 모두 거르므로 줄기가 답을 덧붙이는 것과 첫 줄을 바꾸는 것의 순서와 상관없이 내지 않습니다.
      q1=""; [[ "$n" == *-question.md ]] && q1="$(qa_first "${n%-question.md}")"
      [[ "$q1" == "$QA_WAIT" || "$q1" == "$QA_DONE" ]] || out "REPORT $REPORTS/$n"
      put "seen.$n" "$m"; printf '%s\t%s\n' "$n" "$m" >> "$SEEN_W" || wfail
    fi
  done <<EOT
$mt
EOT
  qraw="$(bash -c "$QUEUE_CMD" </dev/null 2>"$ST/qerr")"; qrc=$?
  if [[ "$qrc" -ne 0 ]]; then
    qe="QUEUE 조회 실패 (rc=$qrc): $(grep -m1 . "$ST/qerr" 2>/dev/null)"
    [[ "$qe" != "$(get prevqe)" ]] && out "$qe"
    put prevqe "$qe"
    # 회복하면 처리할 큐 줄을 다시 내도록 비웁니다(실패 전과 같은 내용이어도 회복 신호가 됩니다).
    put prevq ""
    QFAIL=4
  else
    put prevqe ""
    # --once 는 생존 표시를 남기지 않습니다(데몬이 전달 뒤에 남김).
    [[ -z "$ONCE" ]] && { bash -c "$BEAT_CMD" </dev/null >/dev/null 2>&1 || :; }
    # 상태 단어는 「  → 」 앞(slug·상태·사유)에서만 찾습니다. 뒤의 다음 행동에는 작업 worktree 경로가 들어가므로,
    #   경로에 든 단어(…/승인-…, …/진행중/…)로 허가됨·부분 완료 줄이 걸리지 않게 합니다. 걸린 줄은 통째로 냅니다.
    q="$(printf '%s\n' "$qraw" | grep -v "성공  -  → 없음" | awk '{ h = $0; i = index(h, "  → "); if (i) h = substr(h, 1, i - 1) } h ~ /요청됨|실패|충돌|승인|진행/' || true)"
    if [[ "$q" != "$(get prevq)" && -n "$q" ]]; then
      out "QUEUE $(printf '%s' "$q" | tr '\n' ';')"
    fi
    put prevq "$q"
  fi
}
if [[ -n "$ONCE" ]]; then
  # 묶음 폴더에 쓸 수 있는지 먼저 확인합니다. 쓰지 못하면 실제 기록을 건드리기 전에 끝납니다.
  mkdir -p "$SWS" "$SCX" || exit 6
  for f in "$SD/.w.$$" "$SDW/.w.$$"; do : > "$f" && rm -f "$f" || exit 6; done
  : >> "$SD/lines" || exit 6
  scan_body
  exit "$QFAIL"
fi
while true; do
  scan_body
  sleep "${RD_FR_DO_WATCH_INTERVAL:-30}"
done
