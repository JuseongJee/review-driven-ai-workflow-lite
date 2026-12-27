#!/usr/bin/env bash
# goal_loop.sh — 목표 루프의 상태·검사 명령 (rd goal).
#   Spec: rd-workflow-workspace/specs/base/2026-12-13-2355-goal-loop-spec.md
#   루프 기록: <공유 git 디렉터리>/rd-workflow/goal-loop/<이름>/ (어느 브랜치에도 들어가지 않는다)
#     state(key=value)  criteria.tsv(잠근 완료 기준)  checks.tsv(검사 기록)  rounds.tsv(바퀴 기록)
#     frs.tsv(FR 사건)  decisions.md(루프가 대신 정한 결정)  logs/(기준 명령 출력)  judge/(판정 지시문·답)  report.md(정리 보고)
#   종료 코드: 0 성공·계속 / 1 실패(검사 실패·GATE-FAIL·거부·판정 미완료) / 2 사용·환경 오류 / 3 멈춤·기준 잠금 위반 / 10 판정 단계로
#   테스트 대역(환경 변수): RD_GOAL_JUDGE_CMD(<지시문 파일> <답 파일> 을 받아 답을 쓰는 명령), RD_GOAL_JUDGE_PRIORITY(판정 도구 후보, 공백 구분)
# bash 3.2 호환: 연관 배열·mapfile·소문자 변환 전개를 쓰지 않는다.
set -u
GL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_root="${project_root:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
export project_root
source "$GL_DIR/lifecycle/_lifecycle_common.sh"
# 시간 상한 실행기 _rd_run_limited (함수 정의만 있는 파일).
declare -F _rd_run_limited >/dev/null 2>&1 || source "$GL_DIR/_submodule_common.sh"

GL_NAME=""; GL_D=""; GL_NAME_OPT=""
GL_MET=0; GL_TOTAL=0; GL_GPASS=0; GL_GTOTAL=0; GL_FAILED=""

gl_usage() {
  cat <<'EOF'
사용법: bash rd-workflow/scripts/rd goal <subcommand> [--name <이름>] [args...]
  start <이름> --criteria <파일> [--topic "<주제>"] [--setup "<명령>"] [--max-rounds <n>] [--max-minutes <분>] [--fr-retries <n>]
                                   기본 체크아웃에서 루프 브랜치 goal/<이름>·루프 체크아웃·루프 기록을 만든다
  launch <이름>                    터미널 herdr 에서 루프 체크아웃에 루프 탭을 띄운다 (LAUNCH ok|none|failed)
  status [<이름>] [--stop-check]   루프 상태. 이름이 없고 루프 문맥이 아니면 루프 목록. --stop-check: 시간 상한이면 종료 코드 3
  check [--ref <커밋>] [--record <라벨>]   잠근 기준 명령을 깨끗한 체크아웃에서 돌린다 (모두 통과 0 / 실패 1 / 기준 변경 3)
  gate <slug>                      발행 허가 전 독립 검증 (GATE-OK 0 / GATE-FAIL 1 / 판정 불가 2)
  round begin | round end [--no-runnable]   바퀴 시작·끝 (계속 0 / 멈춤 3 / 판정 단계로 10)
  judge                            목표 완료 판정 (완료 0 / 미완료 1 / 답을 읽지 못함 2 / 판정자 없음 3)
  fr <slug> <blocked|failed|closed> [<상세>] | fr <slug> failures   FR 사건 기록·실패 횟수
  note "<결정 한 줄>"              루프가 사람 대신 정한 결정 기록
  finish [--reason <사유>]         정리 보고를 쓰고 루프 브랜치의 남은 커밋을 올린다
  base-branch | base-checkout      이 문맥의 기준 브랜치·기준 체크아웃
이름을 주지 않으면 현재 체크아웃의 루프 문맥에서 잡는다.
EOF
}

gl_die() { printf 'rd goal: %s\n' "$*" >&2; exit 2; }
gl_now() { date +%s; }
gl_name_ok() { [[ "$1" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]]; }
gl_short() { git -C "$project_root" rev-parse --short "$1" 2>/dev/null || printf '%s' "${1:0:7}"; }
gl_sha() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | awk '{print $1}'
  else python3 -I -c 'import hashlib,sys;print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$1"
  fi
}
# herdr 에이전트 이름: 32자 이하면 그대로, 길면 앞 32자에서 끝의 - 를 뗀다(fr_do/_state.sh 의 fr_do_agent_name 과 같은 규칙).
gl_agent_name() { local s="$1"; if [[ "${#s}" -le 32 ]]; then printf '%s\n' "$s"; else s="${s:0:32}"; printf '%s\n' "${s%-}"; fi; }

# gl_resolve [<이름>] — 이름을 주면 그 루프, 없으면 현재 체크아웃 문맥의 루프. GL_NAME·GL_D 를 채운다.
gl_resolve() {
  local n="${1:-}"
  if [[ -z "$n" ]]; then
    rd_goal_ctx_fill "$project_root" || exit 2
    n="$RD_GOAL_NAME"
    [[ -n "$n" ]] || gl_die "루프 이름이 필요합니다 — 루프 체크아웃 밖에서는 --name <이름> 을 붙이십시오 (목록: rd goal status)"
  fi
  gl_name_ok "$n" || gl_die "루프 이름이 올바르지 않습니다: $n"
  GL_D="$(rd_goal_dir "$n" "$project_root")" || gl_die "공유 git 디렉터리를 찾지 못했습니다 (${project_root})"
  [[ -f "$GL_D/state" ]] || gl_die "루프 기록이 없습니다: $n (${GL_D})"
  GL_NAME="$n"
}
gl_get() { sed -n "s/^$1=//p" "$GL_D/state" | head -1; }
# gl_set <key=value>... — 나열한 키만 바꾸거나 더한다(임시 파일 뒤 mv).
gl_set() {
  local tmp kv
  tmp="$(mktemp "$GL_D/.state.XXXXXX")" || return 1
  cp "$GL_D/state" "$tmp" 2>/dev/null || : >"$tmp"
  for kv in "$@"; do
    GL_K="${kv%%=*}" GL_LINE="$kv" awk 'BEGIN{k=ENVIRON["GL_K"] "="; line=ENVIRON["GL_LINE"]; done=0}
      { if (index($0, k)==1) { if (!done) { print line; done=1 } } else print }
      END{ if (!done) print line }' "$tmp" >"$tmp.n" && mv "$tmp.n" "$tmp" || { rm -f "$tmp" "$tmp.n"; return 1; }
  done
  mv "$tmp" "$GL_D/state"
}
gl_append() { printf '%s\n' "$2" >>"$GL_D/$1"; }
gl_event() { gl_append frs.tsv "$(gl_now)"$'\t'"$1"$'\t'"$2"$'\t'"${3:-}"; }
gl_elapsed_min() { local c; c="$(gl_get created-at)"; case "$c" in ''|*[!0-9]*) c="$(gl_now)" ;; esac; echo $(( ( $(gl_now) - c ) / 60 )); }
gl_tip() { git -C "$project_root" rev-parse --verify -q "refs/heads/$(gl_get branch)^{commit}"; }
gl_stop() { gl_set "phase=stopped" "stop-reason=$1"; }

# gl_criteria_check <파일> — 완료 기준 파일 형식 검사. 문제마다 한 줄을 내고 rc 1.
gl_criteria_check() {
  [[ -f "$1" ]] || { printf '완료 기준 파일이 없습니다: %s\n' "$1"; return 1; }
  awk 'BEGIN{FS="\t"; goal=0; bad=0}
    /^[[:space:]]*$/ {next}
    /^#/ {next}
    { if (NF < 5) { printf "줄 %d: 칸이 5개보다 적습니다 (id kind expect timeout command [description], 탭 구분)\n", NR; bad=1; next }
      if ($1 !~ /^C[0-9]+$/) { printf "줄 %d: id 는 C<숫자> 여야 합니다 (%s)\n", NR, $1; bad=1 }
      if ($1 in seen) { printf "줄 %d: id 가 겹칩니다 (%s)\n", NR, $1; bad=1 }
      seen[$1]=1
      if ($2 != "goal" && $2 != "guard") { printf "줄 %d: kind 는 goal 또는 guard 입니다 (%s)\n", NR, $2; bad=1 }
      if ($3 !~ /^exit:[0-9]+$/ && $3 !~ /^grep:.+/) { printf "줄 %d: expect 는 exit:<n> 또는 grep:<정규식> 입니다 (%s)\n", NR, $3; bad=1 }
      if ($4 !~ /^[0-9]+$/ || $4 + 0 < 1) { printf "줄 %d: timeout 은 1 이상의 초입니다 (%s)\n", NR, $4; bad=1 }
      if ($5 == "") { printf "줄 %d: command 가 비었습니다\n", NR; bad=1 }
      if ($2 == "goal") goal++ }
    END{ if (goal == 0) { print "goal 기준이 하나도 없습니다"; bad=1 }; exit bad }' "$1"
}
# 기준 잠금: criteria.tsv 의 해시가 state 와 다르면 rc 3.
gl_lock_check() {
  local now want
  want="$(gl_get criteria-sha)"; now="$(gl_sha "$GL_D/criteria.tsv" 2>/dev/null)"
  [[ -n "$want" && "$now" == "$want" ]] && return 0
  printf 'rd goal: 완료 기준 파일이 잠근 뒤 바뀌었습니다 — 검사하지 않습니다 (%s)\n' "$GL_D/criteria.tsv" >&2
  printf '  잠근 해시 %s / 지금 %s. 기준은 시작 문답에서 사람이 정한 것입니다. 바꾸려면 사용자에게 확인하십시오.\n' "${want:-없음}" "${now:-읽지 못함}" >&2
  return 3
}

# 검사를 끊었을 때의 정리. 기준 명령은 자기 프로세스 그룹에서 돌아(_rd_run_limited) 터미널의 Ctrl-C 가 닿지 않습니다. 그대로 두면 검사가 뒤에서
#   계속 돌고, 끊긴 기준이 「실패」 로 기록되고, 임시 worktree 가 저장소에 등록된 채 남습니다.
#   그래서 기준 명령을 뒤에서 띄워 wait 로 기다리고, 신호를 받으면 그 그룹을 끝낸 뒤 이 검사가 만든 worktree 와 임시 폴더(_GL_TMP)만 지우고
#   같은 신호로 끝납니다. 신호 trap 은 검사하는 동안에만 겁니다.
_GL_TMP=""
_gl_check_trap() {
  local s
  for s in INT TERM HUP; do trap "_gl_check_abort $s" "$s"; done
}
_gl_check_untrap() { trap - TERM HUP; _gl_int_trap; }
# Ctrl-C 를 받으면 다음 단계로 가지 않고 INT 로 끝냅니다. bash 는 앞에서 돌던 명령이 신호로 죽지 않고 끝나면 그사이 받은 INT 를 버려, trap 이
#   없으면 finish 가 fetch 뒤의 push 로 넘어갑니다. exit 130 이 아니라 INT 로 다시 죽는 이유와 싣기 뒤에 거는 까닭은 archive.sh 의 같은 trap.
#   trap 이 있으면 `명령 "$(치환)"` 의 치환이 끊겨도 그 내장·외부 명령 하나는 빈 값으로 돕니다. 기록·병합·push·삭제 명령은 치환을 변수에 먼저 받습니다.
_gl_int_trap() { trap 'trap - INT; kill -INT $$' INT; }
_gl_check_abort() {  # <신호>
  local p
  trap '' INT TERM HUP
  echo "rd goal: 검사를 멈춥니다 — 돌던 기준 명령을 끝내고(최대 20초) 임시 체크아웃을 지웁니다. 이번 검사의 결과는 기록하지 않습니다." >&2
  # 이 스크립트가 뒤에서 띄우는 것은 _gl_check_cmd 뿐입니다. 이미 끝난 pid 는 남의 것일 수 있어 작업표에서 아직 도는 것만 봅니다.
  for p in $(jobs -pr); do kill -TERM "$p" 2>/dev/null; wait "$p" 2>/dev/null; done
  _gl_check_clean
  trap - "$1"; kill "-$1" $$
}
# 이 검사가 만든 worktree 등록과 임시 폴더만 지웁니다. 만드는 도중 끊긴 worktree 는 잠겨 있거나 git 이 worktree 로 보지 않을 수 있어
#   -f 를 두 번 주고, 그래도 남은 등록은 gitdir 가 이 체크아웃의 전체 경로(_GL_TMP 는 심볼릭 링크를 푼 경로)와 같은 것만 지웁니다.
_gl_check_clean() {
  local common g
  [[ -n "$_GL_TMP" ]] || return 0
  git -C "$project_root" worktree remove -f -f "$_GL_TMP/co" >/dev/null 2>&1 || rd_int_rc $? || true
  common="$(git -C "$project_root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || common=""
  for g in "$common"/worktrees/*/gitdir; do
    [[ -n "$common" && -f "$g" && "$(cat "$g")" == "$_GL_TMP/co/.git" ]] || continue
    rm -rf "${g%/gitdir}"
  done
  rm -rf "$_GL_TMP" || rd_int_rc $?
  _GL_TMP=""
}
# _gl_check_cmd <초> <명령> <로그> — 검사용 체크아웃에서 명령 하나를 돌리고 종료 코드를 돌려줍니다.
#   하위 셸은 TERM 을 받으면 명령의 그룹에 TERM 을 보내고, 정리할 시간을 20초까지 준 뒤 KILL 합니다(self_test.sh 처럼 끊기면 정리하는 시험이 있음).
#   하위 셸은 job control 을 켜고 띄웁니다. 끄고 띄우면 기준 명령까지 INT 를 무시해, INT 로 끝나야 할 시험이 계속 돌아 통과로 적힙니다(bash 3.2).
#   그래서 터미널의 INT 는 하위 셸에 닿지 않고, 이 셸의 _gl_check_abort 가 TERM 으로 넘깁니다.
_gl_check_cmd() {
  local rc=0
  set -m
  { ( _gl_job_stop() {
      local p ps end=$((SECONDS + 20))
      trap '' INT TERM HUP
      ps="$(jobs -pr)"
      for p in $ps; do kill -TERM -- "-$p" 2>/dev/null; done
      for p in $ps; do
        while kill -0 -- "-$p" 2>/dev/null && [[ "$SECONDS" -lt "$end" ]]; do sleep 0.1; done
        kill -KILL -- "-$p" 2>/dev/null
      done
      exit 143
    }
    trap _gl_job_stop TERM
    set +m
    exec 2>&4 4>&-
    cd "$_GL_TMP/co" && unset project_root TASK_STATE_PATH && export RD_GOAL_NAME="$GL_NAME" RD_GOAL_CHECK=1 \
      && _rd_run_limited "$1" "$_GL_TMP/err" bash -c "exec 2>&1
$2" ) >"$3" & } 4>&2 2>/dev/null   # fork 하는 동안만 stderr 를 막는 이유는 _rd_run_limited 의 주석과 같습니다
  set +m
  wait "$!" || rc=$?
  return "$rc"
}

# gl_run_checks <커밋> <라벨|""> — 그 커밋을 임시 worktree 에 풀고 기준 명령을 돌린다. 표와 요약을 stdout 에 낸다.
#   GL_MET·GL_TOTAL(goal)·GL_GPASS·GL_GTOTAL(guard)·GL_FAILED(실패 id) 를 채운다.
#   검사 기록은 기준을 모두 검사하고 신호 trap 을 푼 뒤 한 번에 적는다. 하나씩 적으면 도중에 끊긴 기록을 완성된 기준선으로 읽어 남은 기준을 검사하지
#   않고, trap 을 풀기 전에 적으면 정리하는 도중 끊었을 때 「기록하지 않습니다」 라고 알린 결과가 남는다.
#   rc 0 모두 통과 / 1 실패 있음 / 2 환경 오류.
gl_run_checks() {
  local commit="$1" label="$2" tmp co setup setup_ok=1 id kind expect to cmd desc res detail crc log tag now re rows=""
  GL_MET=0; GL_TOTAL=0; GL_GPASS=0; GL_GTOTAL=0; GL_FAILED=""
  _gl_check_trap
  _GL_TMP="$(mktemp -d "${TMPDIR:-/tmp}/rd-goal-check.XXXXXX")" || { _GL_TMP=""; _gl_check_untrap; echo "rd goal: 임시 디렉터리 생성 실패 (TMPDIR='${TMPDIR:-}')" >&2; return 2; }
  _GL_TMP="$(cd "$_GL_TMP" && pwd -P)"
  tmp="$_GL_TMP"; co="$tmp/co"
  if ! { git -C "$project_root" worktree add -q --detach "$co" "$commit" >/dev/null 2>"$tmp/wt.err" || rd_int_rc $?; }; then
    echo "rd goal: 검사용 체크아웃을 만들지 못했습니다 — $(head -1 "$tmp/wt.err")" >&2
    _gl_check_clean; _gl_check_untrap; return 2
  fi
  mkdir -p "$GL_D/logs"
  tag="${label:-adhoc}"; tag="${tag//[:\/ ]/-}"
  now="$(gl_now)"
  setup="$(gl_get setup-cmd)"
  if [[ -n "$setup" ]]; then
    _gl_check_cmd 1800 "$setup" "$GL_D/logs/${tag}-setup.log" || setup_ok=0
  fi
  printf '검사 대상: %s%s\n' "$(gl_short "$commit")" "${label:+ (기록: $label)}"
  while IFS=$'\t' read -r id kind expect to cmd desc || [[ -n "${id:-}" ]]; do
    case "${id:-}" in ''|'#'*) continue ;; esac
    log="$GL_D/logs/${tag}-${id}.log"; res=fail; detail=""
    if [[ "$setup_ok" -eq 0 ]]; then
      detail="setup-failed"; : >"$log"
    else
      crc=0
      _gl_check_cmd "$to" "$cmd" "$log" || crc=$?
      if [[ "$crc" -eq 124 ]]; then detail="timeout(${to}s)"
      else
        case "$expect" in
          exit:*) if [[ "$crc" -eq "${expect#exit:}" ]]; then res=pass; else detail="exit=${crc}"; fi ;;
          grep:*) re="${expect#grep:}"
                  if [[ "$crc" -ne 0 ]]; then detail="exit=${crc}"
                  elif grep -Eq -- "$re" "$log"; then res=pass
                  else detail="출력이 정규식에 맞지 않음"; fi ;;
        esac
      fi
    fi
    if [[ "$kind" == goal ]]; then GL_TOTAL=$((GL_TOTAL + 1)); [[ "$res" == pass ]] && GL_MET=$((GL_MET + 1))
    else GL_GTOTAL=$((GL_GTOTAL + 1)); [[ "$res" == pass ]] && GL_GPASS=$((GL_GPASS + 1)); fi
    [[ "$res" == pass ]] || GL_FAILED="${GL_FAILED}${GL_FAILED:+ }${id}"
    printf '  %-5s %-5s %-4s %s%s\n' "$id" "$kind" "$res" "${desc:-}" "${detail:+ — $detail (로그: $log)}"
    rows="${rows}${rows:+$'\n'}${now}"$'\t'"${label}"$'\t'"${commit}"$'\t'"${id}"$'\t'"${res}"$'\t'"${detail}"
  done <"$GL_D/criteria.tsv"
  _gl_check_clean
  git -C "$project_root" worktree prune >/dev/null 2>&1 || rd_int_rc $? || true
  _gl_check_untrap
  [[ -z "$label" || -z "$rows" ]] || gl_append checks.tsv "$rows"
  if [[ "$GL_GTOTAL" -gt 0 ]]; then
    printf '기준 %d개 중 %d개 충족 (보호 검사 %d개 중 %d개 통과)\n' "$GL_TOTAL" "$GL_MET" "$GL_GTOTAL" "$GL_GPASS"
  else
    printf '기준 %d개 중 %d개 충족\n' "$GL_TOTAL" "$GL_MET"
  fi
  [[ -z "$GL_FAILED" ]]
}
# checks.tsv 의 결과 칸은 두 종류다: 기계 검사(pass·fail)와 판정자 답(judge-pass·judge-fail — rd goal judge 가 같은 라벨·커밋으로 적는다).
#   기계 검사 결과를 읽는 곳(독립 검증의 기준선, 충족 수, 상태의 마지막 검사)은 pass·fail 행만 본다. 판정자 답이 섞이면
#   통과하던 기준의 기준선이 judge-fail 로 덮여 회귀를 놓친다.
# gl_results_of <커밋> — checks.tsv 에서 그 커밋의 id 별 마지막 기계 검사 결과: "<id> <결과>" 줄들.
gl_results_of() {
  [[ -f "$GL_D/checks.tsv" ]] || return 0
  awk -F'\t' -v c="$1" '$3==c && ($5=="pass" || $5=="fail") { r[$4]=$5; if (!($4 in o)) { o[$4]=++n; ids[n]=$4 } } END{ for (i=1;i<=n;i++) print ids[i], r[ids[i]] }' "$GL_D/checks.tsv"
}
gl_has_label() { [[ -f "$GL_D/checks.tsv" ]] && awk -F'\t' -v l="$1" '$2==l{f=1} END{exit f?0:1}' "$GL_D/checks.tsv"; }
# gl_goal_met_of_label <라벨> — 그 라벨 검사에서 통과한 goal 기준 수.
gl_goal_met_of_label() {
  [[ -f "$GL_D/checks.tsv" ]] || { echo 0; return 0; }
  awk -F'\t' -v l="$1" -v crit="$GL_D/criteria.tsv" 'BEGIN{ while ((getline x < crit) > 0) { split(x, a, "\t"); if (a[2]=="goal") g[a[1]]=1 } }
    $2==l && ($5=="pass" || $5=="fail") { r[$4]=$5 } END{ n=0; for (i in r) if ((i in g) && r[i]=="pass") n++; print n }' "$GL_D/checks.tsv"
}

# ------------------------------------------------------------------ start
gl_worktree_root() {  # <기본 체크아웃> — promote.sh 와 같은 worktree_root 해석
  local main="$1" cfg ov=""
  cfg="$main/rd-workflow/config/workflow.json"
  [[ -f "$cfg" ]] && ov="$(sed -n 's/.*"worktree_root"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$cfg" | head -1)"
  case "$ov" in "~") ov="$HOME" ;; "~/"*) ov="${HOME}/${ov#"~/"}" ;; esac
  if [[ -z "$ov" ]]; then printf '%s/.worktrees\n' "$main"
  elif [[ "$ov" == /* ]]; then printf '%s\n' "$ov"
  else printf '%s/%s\n' "$main" "$ov"; fi
}
gl_start_fail() { printf 'rd goal start: 시작하지 않았습니다 — %s\n' "$1" >&2; exit 1; }
gl_cmd_start() {
  local name="" crit="" topic="" setup="" maxr=5 maxm=480 retries=2
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --criteria) crit="${2-}"; shift 2 ;;
      --topic) topic="${2-}"; shift 2 ;;
      --setup) setup="${2-}"; shift 2 ;;
      --max-rounds) maxr="${2-}"; shift 2 ;;
      --max-minutes) maxm="${2-}"; shift 2 ;;
      --fr-retries) retries="${2-}"; shift 2 ;;
      -*) gl_die "알 수 없는 옵션: $1" ;;
      *) [[ -z "$name" ]] || gl_die "이름은 하나만 줍니다"; name="$1"; shift ;;
    esac
  done
  [[ -n "$name" && -n "$crit" ]] || gl_die "사용법: rd goal start <이름> --criteria <파일> [...]"
  local v
  for v in "$maxr" "$maxm" "$retries"; do case "$v" in ''|*[!0-9]*) gl_die "상한 값은 0 이상의 정수입니다: $v" ;; esac; done
  [[ "$topic$setup" != *$'\n'* ]] || gl_die "--topic·--setup 에 줄바꿈을 쓸 수 없습니다"
  local root="$project_root" common main def cur gd wt start why="" am arc=0
  common="$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || gl_die "git 저장소가 아닙니다 (${root})"
  main="$(dirname "$common")"
  [[ "$(cd "$root" && pwd -P)" == "$(cd "$main" && pwd -P)" ]] || gl_start_fail "기본 체크아웃(${main})에서 실행하십시오"
  gl_name_ok "$name" || gl_start_fail "이름은 영문 소문자·숫자·하이픈(kebab-case)이어야 합니다: ${name}"
  def="$(cd "$root" && get_repo_default_branch 2>/dev/null)" || gl_start_fail "저장소 기본 브랜치를 정할 수 없습니다"
  cur="$(git -C "$root" symbolic-ref -q --short HEAD 2>/dev/null)" || cur=""
  [[ "$cur" == "$def" ]] || gl_start_fail "현재 브랜치(${cur:-detached})가 저장소 기본 브랜치(${def})가 아닙니다"
  [[ ! -e "$common/MERGE_HEAD" ]] || gl_start_fail "기본 체크아웃에 병합이 진행 중입니다 (MERGE_HEAD)"
  ! git -C "$root" show-ref --verify --quiet "refs/heads/goal/$name" || gl_start_fail "브랜치 goal/${name} 이 이미 있습니다"
  gd="$(rd_goal_dir "$name" "$root")" || gl_start_fail "공유 git 디렉터리를 찾지 못했습니다"
  [[ ! -e "$gd" ]] || gl_start_fail "루프 기록이 이미 있습니다 (${gd})"
  wt="$(gl_worktree_root "$main")/goal-$name"
  [[ ! -e "$wt" ]] || gl_start_fail "루프 체크아웃 경로가 이미 있습니다 (${wt})"
  v="$(rd_publish_approval_mode "$root" 2>/dev/null)" || v=""
  [[ "$v" == caller ]] || gl_start_fail "publish_approval 이 ${v:-읽을 수 없음} 입니다 — 목표 루프는 caller(호출 세션 허가)인 저장소에서만 돕니다"
  am="$( source "$GL_DIR/lifecycle/_direct_pr_common.sh" >/dev/null 2>&1 || exit 2; dpr_archive_mode "$root" HEAD 2>/dev/null )" || arc=$?
  [[ "$arc" -eq 0 ]] || gl_start_fail "archive_publish 설정을 읽을 수 없습니다"
  [[ "$am" != pr ]] || gl_start_fail "archive_publish 가 pr 입니다 — 목표 루프는 push 발행 저장소에서만 돕니다"
  if ( source "$GL_DIR/lifecycle/_team_publish_common.sh" >/dev/null 2>&1 && tp_config_present "$root" ); then
    gl_start_fail "workflow.json 에 team_publish 설정이 있습니다 — 팀 저장소 반영이 있는 overlay 는 지원하지 않습니다"
  fi
  git -C "$root" merge-tree --write-tree HEAD HEAD >/dev/null 2>&1 || gl_start_fail "git 2.38 이상이 필요합니다 (git merge-tree --write-tree)"
  why="$(gl_criteria_check "$crit")" || gl_start_fail "완료 기준 파일 형식 오류:
${why}"
  start="$(git -C "$root" rev-parse --verify -q "refs/heads/$def^{commit}")" || gl_start_fail "기본 브랜치(${def}) 끝 커밋을 읽지 못했습니다"
  mkdir -p "$(dirname "$gd")" "$(dirname "$wt")" || gl_start_fail "루프 기록·체크아웃의 부모 폴더를 만들지 못했습니다"

  # 여기부터 실패하거나 끊기면 이번 시작이 만든 것만 되돌린다. 기록과 브랜치는 이미 있으면 실패하는 명령(mkdir·git branch)으로 만들고 made_* 로 가린다.
  #   신호를 무시하는 하위 셸에서 만들어 「만들어졌는데 표시가 없는」 틈을 없앤다. 체크아웃은 이번 시작만 아는 잠금 사유(tok)를 달아 만들고
  #   지우기 직전에 그 사유로 가린다. 폴더나 브랜치로 가리면 그사이 같은 경로에 등록한 다른 worktree 를 지운다. 만들다 끊긴 폴더와 등록은 git 이 스스로 지운다.
  # 신호는 적어만 두고 단계 사이의 gl_start_step 이 처리한다. 터미널의 Ctrl-C 는 돌던 git 에도 닿으므로 오래 걸리는 push 도 바로 끝난다.
  local tok="rd goal start 진행 중 ($$-${RANDOM}${RANDOM}-$(date +%s))" made_gd=0 made_br=0 pushing=0 sig="" remote_line="원격: 없음(로컬 전용) — push 하지 않습니다"
  gl_start_undo() {
    trap '' INT TERM HUP
    [[ "$(cat "$(git -C "$wt" rev-parse --path-format=absolute --git-path locked 2>/dev/null)" 2>/dev/null)" != "$tok" ]] || git -C "$root" worktree remove -f -f "$wt" >/dev/null 2>&1
    [[ ! -e "$wt" ]] || printf 'rd goal start: 체크아웃 경로에 이번 시작이 만든 것으로 확인되지 않는 폴더가 있어 지우지 않았습니다 — %s\n' "$wt" >&2
    [[ "$made_br" -eq 0 ]] || git -C "$root" branch -D "goal/$name" >/dev/null 2>&1 || printf 'rd goal start: 루프 브랜치를 지우지 못했습니다 — git branch -D goal/%s\n' "$name" >&2
    [[ "$made_gd" -eq 0 ]] || rm -rf "$gd"
  }
  gl_start_step() {  # [<실패 사유>] — 끊겼으면 되돌리고 같은 신호로 끝낸다. 사유를 주면 되돌리고 실패로 끝낸다.
    local rc=$?
    [[ "$rc" -ne 130 ]] || sig="${sig:-INT}"   # 앞 명령이 INT 로 죽음 — 이 셸은 INT 를 잃었을 수 있다(rd_int_rc 주석)
    :   # 밀린 trap 을 먼저 돌린다
    if [[ -n "$sig" ]]; then
      echo "rd goal start: 시작을 멈춥니다 — 이번 시작이 만든 루프 브랜치·체크아웃·기록을 되돌립니다." >&2
      gl_start_undo
      [[ "$pushing" -eq 0 ]] || printf '  원격 origin 에 goal/%s 가 올라갔을 수 있습니다. 원격 브랜치는 지우지 않았고, 남아 있어도 같은 이름으로 다시 시작할 수 있습니다.\n  확인: git ls-remote origin refs/heads/goal/%s\n' "$name" "$name" >&2
      trap - "$sig"; kill "-$sig" $$
    fi
    [[ $# -gt 0 ]] || return 0
    gl_start_undo; gl_start_fail "$1"
  }
  for v in INT TERM HUP; do trap "sig=$v" "$v"; done
  ( trap '' INT TERM HUP; mkdir "$gd" ) 2>/dev/null && made_gd=1 || gl_start_step "루프 기록 폴더를 만들지 못했습니다 (${gd})"
  gl_start_step
  ( trap '' INT TERM HUP; git -C "$root" branch "goal/$name" "$start" ) >/dev/null 2>&1 && made_br=1 || gl_start_step "루프 브랜치 goal/${name} 를 만들지 못했습니다"
  gl_start_step
  v="$(git -C "$root" worktree add -q --lock --reason "$tok" "$wt" "goal/$name" 2>&1)" || gl_start_step "루프 체크아웃을 만들지 못했습니다. git worktree list 로 같은 경로의 등록을 확인하십시오.
  git: ${v}"
  gl_start_step
  { mkdir -p "$gd/logs" "$gd/judge" && cp "$crit" "$gd/criteria.tsv"; } || gl_start_step "루프 기록을 쓰지 못했습니다 (${gd})"
  {
    printf 'schema=1\nname=%s\nbranch=goal/%s\ncheckout=%s\ndefault-branch=%s\nstart-commit=%s\ncreated-at=%s\n' \
      "$name" "$name" "$wt" "$def" "$start" "$(gl_now)"
    printf 'topic=%s\ncriteria-sha=%s\nsetup-cmd=%s\nmax-rounds=%s\nmax-minutes=%s\nfr-retries=%s\n' \
      "$topic" "$(gl_sha "$gd/criteria.tsv")" "$setup" "$maxr" "$maxm" "$retries"
    printf 'round=0\nphase=started\nstall=0\nlast-met=\njudge-rejects=0\nstop-reason=\nfinished-at=\n'
  } >"$gd/state" || gl_start_step "루프 기록을 쓰지 못했습니다 (${gd}/state)"
  gl_start_step
  cur="$(gl_short "$start")"
  if [[ "$(cd "$root" && detect_remote_mode)" == remote ]]; then
    gl_start_step
    pushing=1
    if ! v="$(git -C "$wt" push -u origin "goal/$name" 2>&1 || rd_int_rc $?)"; then
      gl_start_step
      printf '%s\n' "$v" | sed 's/^/  git: /' >&2
      gl_start_step "루프 브랜치를 원격에 올리지 못했습니다 — 만든 브랜치·체크아웃·기록을 되돌렸습니다"
    fi
    remote_line="원격: origin/goal/${name} 를 만들었습니다 (시작 커밋 ${cur})"
  fi
  # 마지막 확인. 이 뒤에 온 신호는 이미 시작한 루프를 되돌리지 않는다 — 시작했다는 안내가 나왔으면 루프는 있다.
  gl_start_step
  git -C "$root" worktree unlock "$wt" || printf 'rd goal start: 루프 체크아웃의 잠금을 풀지 못했습니다 — git worktree unlock %s\n' "$wt" >&2
  printf '%s\n목표 루프 %s 를 시작했습니다\n  루프 브랜치: goal/%s (시작 커밋 %s, 기준 %s)\n  루프 체크아웃: %s\n  루프 기록: %s\n  상한: 바퀴 %s회 · %s분 · FR 재시도 %s회\n' \
    "$remote_line" "$name" "$name" "$cur" "$def" "$wt" "$gd" "$maxr" "$maxm" "$retries"
}

# ------------------------------------------------------------------ check · gate
gl_cmd_check() {
  local ref="" label="" commit rc=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --ref) ref="${2-}"; shift 2 ;;
      --record) label="${2-}"; shift 2 ;;
      *) gl_die "알 수 없는 인자: $1" ;;
    esac
  done
  gl_resolve "$GL_NAME_OPT"
  gl_lock_check || exit 3
  [[ -n "$ref" ]] || ref="refs/heads/$(gl_get branch)"
  commit="$(git -C "$project_root" rev-parse --verify -q "${ref}^{commit}")" || gl_die "커밋을 읽지 못했습니다: $ref"
  [[ "$label" != *$'\t'* ]] || gl_die "라벨에 탭을 쓸 수 없습니다"
  gl_run_checks "$commit" "$label" || rc=$?
  exit "$rc"
}
gl_cmd_gate() {
  local slug="${1:-}" L F target req st head tree trc=0 trial base_r trial_r reg="" newp="" id r b line common crc
  [[ -n "$slug" ]] || gl_die "사용법: rd goal gate <slug>"
  gl_resolve "$GL_NAME_OPT"
  gl_lock_check || exit 3
  L="$(gl_tip)" || gl_die "루프 브랜치 끝을 읽지 못했습니다"
  F="$(git -C "$project_root" rev-parse --verify -q "refs/heads/fr/$slug^{commit}")" || gl_die "작업 브랜치 fr/${slug} 가 없습니다"
  target="$F"
  common="$(git -C "$project_root" rev-parse --path-format=absolute --git-common-dir)"
  req="$common/rd-workflow/publish-queue-goal/$GL_NAME/$slug.req"
  if [[ -f "$req" ]]; then
    st="$(sed -n 's/^state=//p' "$req" | head -1)"; head="$(sed -n 's/^head=//p' "$req" | head -1)"
    if [[ "$st" == requested && -n "$head" && "$head" != "$F" ]]; then
      printf 'rd goal gate: 발행 요청의 head(%s)와 작업 브랜치 fr/%s 의 끝(%s)이 다릅니다 — 요청 뒤 브랜치가 움직였습니다. 줄기의 다음 요청에서 다시 검사하십시오\n' \
        "${head:0:7}" "$slug" "${F:0:7}" >&2
      exit 2
    fi
  fi
  if [[ -z "$(gl_results_of "$L")" ]]; then
    printf '기준선: 루프 브랜치 끝 %s 의 검사 기록이 없어 먼저 검사합니다\n' "$(gl_short "$L")"
    crc=0; gl_run_checks "$L" "tip" >/dev/null || crc=$?
    [[ "$crc" -ne 2 ]] || exit 2
  fi
  tree="$( source "$GL_DIR/lifecycle/_direct_pr_common.sh" >/dev/null 2>&1 || exit 3; dpr_sync_tree "$project_root" "$target" "$L" )" || trc=$?
  if [[ "$trc" -eq 1 ]]; then
    printf 'GATE-FAIL %s\n  - 자동 해소 대상이 아닌 병합 충돌: %s\n' "$slug" "$(printf '%s' "$tree" | tr '\n' ' ')"
    gl_event "$slug" gate-fail "conflict ${target}"
    exit 1
  elif [[ "$trc" -ne 0 ]]; then
    printf 'rd goal gate: 시험 병합을 만들 수 없습니다 — 허가하지 않습니다 (위 사유 참조. merge.* 설정이나 merge 속성이 있는 저장소는 독립 검증을 지원하지 않습니다)\n' >&2
    exit 2
  fi
  trial="$(git -C "$project_root" -c user.name=rd-goal -c user.email=rd-goal@localhost commit-tree "$tree" -p "$L" -p "$target" -m "goal gate: $slug" 2>/dev/null)" \
    || gl_die "시험 병합 커밋을 만들지 못했습니다"
  printf '독립 검증: fr/%s (%s) 를 루프 브랜치 끝 %s 에 병합한 결과\n' "$slug" "$(gl_short "$target")" "$(gl_short "$L")"
  crc=0; gl_run_checks "$trial" "gate:$slug" || crc=$?
  [[ "$crc" -ne 2 ]] || exit 2
  base_r="$(gl_results_of "$L")"; trial_r="$(gl_results_of "$trial")"
  while IFS=' ' read -r id r; do
    [[ -n "$id" ]] || continue
    b="$(printf '%s\n' "$base_r" | awk -v i="$id" '$1==i{print $2; exit}')"
    if [[ "$b" == pass && "$r" != pass ]]; then reg="${reg}${reg:+ }${id}"
    elif [[ "$b" != pass && "$r" == pass ]]; then newp="${newp}${newp:+ }${id}"; fi
  done <<EOF_GATE
$trial_r
EOF_GATE
  if [[ -n "$reg" ]]; then
    printf 'GATE-FAIL %s\n' "$slug"
    for id in $reg; do
      line="$(awk -F'\t' -v i="$id" '$1==i{print $6; exit}' "$GL_D/criteria.tsv")"
      printf '  - 회귀: %s — %s (로그: %s)\n' "$id" "$line" "$GL_D/logs/gate-${slug}-${id}.log"
    done
    gl_event "$slug" gate-fail "$target"
    exit 1
  fi
  printf 'GATE-OK %s %s\n' "$slug" "$target"
  printf '  새로 통과한 기준: %s\n' "${newp:-없음}"
  gl_event "$slug" gate-pass "$target"
}

# ------------------------------------------------------------------ round
gl_cmd_round() {
  local sub="${1:-}" norun=0 phase round maxr maxm el L met last stall rej begin merged decision rc allpass=0 crc
  [[ $# -gt 0 ]] && shift
  if [[ "${1:-}" == --no-runnable ]]; then norun=1; fi
  gl_resolve "$GL_NAME_OPT"
  phase="$(gl_get phase)"; round="$(gl_get round)"; maxr="$(gl_get max-rounds)"; maxm="$(gl_get max-minutes)"
  case "$round" in ''|*[!0-9]*) round=0 ;; esac
  case "$maxr" in ''|*[!0-9]*) maxr=0 ;; esac
  case "$maxm" in ''|*[!0-9]*) maxm=0 ;; esac
  case "$sub" in
    begin)
      case "$phase" in
        round) printf '목표 루프 %s — 바퀴 %s 진행 중입니다 (이어 가기)\n' "$GL_NAME" "$round"; exit 0 ;;
        started|between) ;;
        judge) printf '목표 루프 %s — 판정 단계입니다. rd goal judge 를 실행하십시오\n' "$GL_NAME"; exit 10 ;;
        *) printf '목표 루프 %s — 이미 끝났습니다 (단계 %s, 사유 %s)\n' "$GL_NAME" "$phase" "$(gl_get stop-reason)"; exit 3 ;;
      esac
      gl_lock_check || exit 3
      if ! gl_has_label "round:0"; then
        L="$(gl_tip)" || gl_die "루프 브랜치 끝을 읽지 못했습니다"
        printf '기준선 검사(시작 시점):\n'
        crc=0; gl_run_checks "$L" "round:0" || crc=$?
        [[ "$crc" -ne 2 ]] || exit 2
      fi
      [[ -n "$(gl_get last-met)" ]] || gl_set "last-met=$(gl_goal_met_of_label "round:0")"
      el="$(gl_elapsed_min)"
      if [[ "$maxm" -gt 0 && "$el" -ge "$maxm" ]]; then gl_stop time-cap; printf '목표 루프 %s — 멈춤(time-cap): 경과 %s분이 시간 상한 %s분에 닿았습니다\n' "$GL_NAME" "$el" "$maxm"; exit 3; fi
      if [[ "$maxr" -gt 0 && "$round" -ge "$maxr" ]]; then gl_stop round-cap; printf '목표 루프 %s — 멈춤(round-cap): 바퀴 수 상한 %s회에 닿았습니다\n' "$GL_NAME" "$maxr"; exit 3; fi
      round=$((round + 1))
      gl_set "round=$round" "phase=round" "round-begin=$(gl_now)"
      printf '목표 루프 %s — 바퀴 %s 시작 (상한 %s회, 경과 %s분/%s분)\n' "$GL_NAME" "$round" "$maxr" "$el" "$maxm"
      ;;
    end)
      [[ "$phase" == round ]] || gl_die "바퀴가 진행 중이 아닙니다 (단계 ${phase}) — rd goal round begin 이 먼저입니다"
      gl_lock_check || exit 3
      L="$(gl_tip)" || gl_die "루프 브랜치 끝을 읽지 못했습니다"
      crc=0; gl_run_checks "$L" "round:$round" || crc=$?
      [[ "$crc" -ne 2 ]] || exit 2
      [[ "$crc" -ne 0 ]] || allpass=1
      met="$GL_MET"; last="$(gl_get last-met)"; stall="$(gl_get stall)"; rej="$(gl_get judge-rejects)"
      case "$last" in ''|*[!0-9]*) last=0 ;; esac
      case "$stall" in ''|*[!0-9]*) stall=0 ;; esac
      case "$rej" in ''|*[!0-9]*) rej=0 ;; esac
      if [[ "$met" -gt "$last" ]]; then stall=0; rej=0; else stall=$((stall + 1)); fi
      begin="$(gl_get round-begin)"; case "$begin" in ''|*[!0-9]*) begin=0 ;; esac
      merged=0
      [[ ! -f "$GL_D/frs.tsv" ]] || merged="$(awk -F'\t' -v b="$begin" '$3=="merged" && $1+0>=b+0 {n++} END{print n+0}' "$GL_D/frs.tsv")"
      el="$(gl_elapsed_min)"
      rc=0
      # 판정자가 두 번 거절한 뒤에도 충족 수가 늘지 않으면 같은 판정을 되풀이하지 않고 진전 없음으로 멈춘다.
      if [[ "$allpass" -eq 1 && "$rej" -lt 2 ]]; then decision="판정"; gl_set "phase=judge"; rc=10
      elif [[ "$allpass" -eq 1 ]]; then decision="멈춤(no-progress)"; gl_stop no-progress; rc=3
      elif [[ "$norun" -eq 1 ]]; then decision="멈춤(no-runnable-fr)"; gl_stop no-runnable-fr; rc=3
      elif [[ "$stall" -ge 2 ]]; then decision="멈춤(no-progress)"; gl_stop no-progress; rc=3
      elif [[ "$maxr" -gt 0 && "$round" -ge "$maxr" ]]; then decision="멈춤(round-cap)"; gl_stop round-cap; rc=3
      elif [[ "$maxm" -gt 0 && "$el" -ge "$maxm" ]]; then decision="멈춤(time-cap)"; gl_stop time-cap; rc=3
      else decision="계속"; gl_set "phase=between"; fi
      gl_set "last-met=$met" "stall=$stall" "judge-rejects=$rej"
      gl_append rounds.tsv "${round}"$'\t'"${begin}"$'\t'"$(gl_now)"$'\t'"${met}"$'\t'"${GL_TOTAL}"$'\t'"${merged}"$'\t'"${decision}"
      printf '목표 루프 %s — 바퀴 %s: 기준 %s개 중 %s개 충족, 이번 바퀴 FR %s개 완료 → %s\n' "$GL_NAME" "$round" "$GL_TOTAL" "$met" "$merged" "$decision"
      exit "$rc"
      ;;
    *) gl_die "사용법: rd goal round begin | rd goal round end [--no-runnable]" ;;
  esac
}

# ------------------------------------------------------------------ judge
# gl_judge_tool — 판정 도구를 고른다: 리뷰어 도구 우선순위에서 작업 도구와 다르고 실행 파일이 있는 첫 후보.
#   stdout "<도구>\t<실행 파일 경로|빈 값>". 없으면 rc 1. 실행 파일은 review-tools.json 의 tools.<도구>.bin, 없으면 도구 이름이다.
gl_judge_tool() {
  local work="${RD_AGENT:-claude}" prio t cfg bin
  cfg="$(gl_get checkout)/rd-workflow/config/review-tools.json"
  prio="${RD_GOAL_JUDGE_PRIORITY:-}"
  if [[ -z "$prio" ]]; then
    [[ ! -f "$cfg" ]] || prio="$(python3 -I -c 'import json,sys
try:
    print(" ".join(str(x) for x in json.load(open(sys.argv[1])).get("default_priority", [])))
except Exception:
    pass' "$cfg" 2>/dev/null)"
    [[ -n "$prio" ]] || prio="codex claude"
  fi
  for t in $prio; do
    [[ "$t" != "$work" ]] || continue
    bin=""
    [[ ! -f "$cfg" ]] || bin="$(python3 -I -c 'import json,sys
try:
    v = json.load(open(sys.argv[1])).get("tools", {}).get(sys.argv[2], {}).get("bin", "")
    print(v if isinstance(v, str) else "")
except Exception:
    pass' "$cfg" "$t" 2>/dev/null)"
    if [[ -n "$bin" ]]; then
      [[ -x "$bin" ]] || command -v "$bin" >/dev/null 2>&1 || continue
    else
      command -v "$t" >/dev/null 2>&1 || continue
    fi
    printf '%s\t%s\n' "$t" "$bin"; return 0
  done
  return 1
}
gl_cmd_judge() {
  gl_resolve "$GL_NAME_OPT"
  local phase n L rc tool tbin prompt verdict wt ids id v ok=1 unmet="" rej final
  phase="$(gl_get phase)"
  [[ "$phase" == judge ]] || gl_die "판정 단계가 아닙니다 (단계 ${phase}) — 모든 기준이 통과한 바퀴 끝에서만 판정합니다"
  gl_lock_check || exit 3
  n="$(gl_get round)"; L="$(gl_tip)" || gl_die "루프 브랜치 끝을 읽지 못했습니다"
  rc=0; gl_run_checks "$L" "judge:$n" || rc=$?
  [[ "$rc" -ne 2 ]] || exit 2
  if [[ "$rc" -ne 0 ]]; then
    gl_set "phase=between"
    printf '목표 완료 판정: 미완료 — 기계 검사에서 실패한 기준이 있습니다 (%s)\n' "$GL_FAILED"
    exit 1
  fi
  if tool="$(gl_judge_tool)"; then tbin="${tool#*$'\t'}"; tool="${tool%%$'\t'*}"; else
    gl_stop judge-unavailable
    printf '목표 완료 판정: 판정자 없음 — 기준은 기계 검사로 모두 통과했지만, 작업 도구(%s)와 다른 판정 도구를 찾지 못해 완료를 선언하지 않습니다\n' "${RD_AGENT:-claude}"
    exit 3
  fi
  mkdir -p "$GL_D/judge"
  prompt="$GL_D/judge/${n}-prompt.md"; verdict="$GL_D/judge/${n}-verdict.md"; wt="$(gl_get checkout)"
  rm -f "$verdict"
  {
    printf '# 목표 완료 판정 요청\n\n'
    printf '당신은 이 목표를 구현한 세션과 독립된 판정자입니다. 파일을 고치지 않습니다. 마지막 답만 판정으로 저장됩니다.\n\n'
    printf -- '- 주제: %s\n- 저장소: %s\n- 루프 브랜치: %s (시작 커밋 %s, 지금 끝 %s)\n\n' "$(gl_get topic)" "$wt" "$(gl_get branch)" "$(gl_get start-commit)" "$L"
    printf '## 완료 기준 (id / kind / expect / command / 설명)\n\n'
    awk -F'\t' '!/^#/ && NF>=5 { printf "- %s / %s / %s / %s / %s\n", $1, $2, $3, $5, $6 }' "$GL_D/criteria.tsv"
    printf '\n## 이번 기계 검사 결과 (모두 통과)\n\n기준 명령의 출력은 %s/logs/judge-%s-<id>.log 에 있습니다.\n\n' "$GL_D" "$n"
    printf '## 시작 커밋부터의 변경 (파일 통계)\n\n'
    git -C "$wt" diff --stat "$(gl_get start-commit)" "$L" 2>/dev/null | tail -40 | sed 's/^/    /'
    printf '\n## 판정 방법\n\n'
    printf '1. goal 기준마다 명령과 그 명령이 읽는 코드·테스트를 직접 확인합니다. 필요하면 명령을 다시 돌립니다.\n'
    printf '2. 시작 커밋 이후 변경 가운데 검사를 약하게 만든 것(테스트 삭제·건너뛰기, 기준 명령이 부르는 스크립트의 판정 완화)이 있는지 봅니다.\n'
    printf '3. 기준의 설명이 말하는 결과가 실제로 있는지 봅니다. 명령만 통과하고 설명한 결과가 없으면 미충족입니다.\n\n'
    printf '## 답 형식 (그대로)\n\n    ## Verdicts\n    - C1 — 충족 | 근거: <한 줄>\n    - C2 — 미충족 | 근거: <한 줄>\n\n    판정: 완료\n\n'
    printf 'goal 기준을 모두 한 줄씩 적고, 마지막 줄은 모든 goal 기준이 충족이면 「판정: 완료」, 아니면 「판정: 미완료」 입니다. 줄 앞에 들여쓰기를 넣지 않습니다.\n'
  } >"$prompt"
  printf '판정 도구: %s (작업 도구 %s 와 다른 도구) — 지시문 %s\n' "$tool" "${RD_AGENT:-claude}" "$prompt"
  if [[ -n "${RD_GOAL_JUDGE_CMD:-}" ]]; then
    "$RD_GOAL_JUDGE_CMD" "$prompt" "$verdict" >/dev/null 2>&1 || rd_int_rc $? || true
  else
    env -u TOOL_MODEL -u TOOL_EFFORT -u EFFORT_SOURCE SESSION_PATH="$GL_D/judge" PROMPT_FILE="$prompt" EXPECTED_TURN_FILE="$verdict" \
      TOOL_BIN="$tbin" PROJECT_ROOT="$wt" TOOL_ANSWER_ONLY=1 bash "$GL_DIR/adapter_${tool}.sh" >"$GL_D/judge/${n}-adapter.log" 2>&1 || rd_int_rc $? || true
  fi
  if [[ ! -s "$verdict" ]] || ! grep -Eq '^판정: (완료|미완료)[[:space:]]*$' "$verdict"; then
    printf '목표 완료 판정: 답을 읽지 못했습니다 (%s) — 단계는 그대로입니다. rd goal judge 를 다시 실행할 수 있습니다\n' "$verdict" >&2
    exit 2
  fi
  ids="$(awk -F'\t' '!/^#/ && $2=="goal"{print $1}' "$GL_D/criteria.tsv")"
  for id in $ids; do
    v="$(sed -E -n "s/^- ${id} — (충족|미충족).*/\1/p" "$verdict" | tail -1)"
    # 판정자 답은 기준마다 남긴다(충족도). 정리 보고는 기준별 마지막 답을 쓰므로, 앞선 판정의 미충족이 다음 판정의 충족으로 풀린다.
    if [[ "$v" == 충족 ]]; then
      gl_append checks.tsv "$(gl_now)"$'\t'"judge:${n}"$'\t'"${L}"$'\t'"${id}"$'\t'"judge-pass"$'\t'"충족"
    else
      ok=0; unmet="${unmet}${unmet:+ }${id}"
      gl_append checks.tsv "$(gl_now)"$'\t'"judge:${n}"$'\t'"${L}"$'\t'"${id}"$'\t'"judge-fail"$'\t'"${v:-답 없음}"
    fi
  done
  final="$(grep -E '^판정: (완료|미완료)[[:space:]]*$' "$verdict" | tail -1)"
  if [[ "$ok" -eq 1 && "$final" == "판정: 완료"* ]]; then
    gl_set "phase=complete" "stop-reason=complete"
    printf '목표 완료 판정: 완료 (%s, 답 %s)\n' "$tool" "$verdict"
    exit 0
  fi
  rej="$(gl_get judge-rejects)"; case "$rej" in ''|*[!0-9]*) rej=0 ;; esac
  gl_set "phase=between" "judge-rejects=$((rej + 1))"
  printf '목표 완료 판정: 미완료 — 판정자가 충족으로 보지 않은 기준: %s (답 %s)\n' "${unmet:-없음(마지막 줄이 미완료)}" "$verdict"
  exit 1
}

# ------------------------------------------------------------------ fr · note · status · finish
gl_fr_failures() {
  [[ -f "$GL_D/frs.tsv" ]] || { echo 0; return 0; }
  awk -F'\t' -v s="$1" '$2==s && ($3=="gate-fail" || $3=="failed"){n++} END{print n+0}' "$GL_D/frs.tsv"
}
gl_cmd_fr() {
  local slug="${1:-}" ev="${2:-}" detail="${3:-}"
  [[ -n "$slug" && -n "$ev" ]] || gl_die "사용법: rd goal fr <slug> <blocked|failed|closed> [<상세>] | rd goal fr <slug> failures"
  gl_resolve "$GL_NAME_OPT"
  case "$ev" in
    failures) gl_fr_failures "$slug" ;;
    blocked|failed|closed)
      [[ "$slug$detail" != *$'\t'* && "$slug$detail" != *$'\n'* ]] || gl_die "slug·상세에 탭·줄바꿈을 쓸 수 없습니다"
      gl_event "$slug" "$ev" "$detail"; printf '기록: %s %s\n' "$slug" "$ev" ;;
    *) gl_die "사건은 blocked·failed·closed 중 하나입니다: $ev" ;;
  esac
}
# 내부 명령: _event <루프 브랜치 goal/<이름>> <slug> <promoted|merged|rolled-back> [<상세>] — promote·archive·promote_rollback 이 부른다.
#   루프 기록이 없으면 경고만 내고 rc 0 (부른 쪽의 본 작업을 막지 않는다).
gl_cmd_event() {
  local br="${1:-}" slug="${2:-}" ev="${3:-}" detail="${4:-}" n
  case "$br" in goal/?*) n="${br#goal/}" ;; *) return 0 ;; esac
  GL_D="$(rd_goal_dir "$n" "$project_root")" || return 0
  [[ -f "$GL_D/state" ]] || { printf 'rd goal: 루프 기록이 없어 %s 사건을 남기지 못했습니다 (%s)\n' "$ev" "$GL_D" >&2; return 0; }
  # 발행 재실행(부분 완료 복구)이 같은 merged 를 두 번 남기지 않게 한다.
  if [[ "$ev" == merged && -f "$GL_D/frs.tsv" ]]; then
    n="$(awk -F'\t' -v s="$slug" '$2==s && ($3=="promoted" || $3=="rolled-back" || $3=="merged"){e=$3} END{print e}' "$GL_D/frs.tsv")"
    [[ "$n" != merged ]] || return 0
  fi
  gl_event "$slug" "$ev" "$detail"
}
gl_cmd_note() {
  local text="${1:-}" at
  [[ -n "$text" ]] || gl_die '사용법: rd goal note "<결정 한 줄>"'
  gl_resolve "$GL_NAME_OPT"
  at="$(date '+%Y-%m-%d %H:%M')"
  printf -- '- %s %s\n' "$at" "${text//$'\n'/ }" >>"$GL_D/decisions.md"
  printf '결정 기록: %s\n' "$GL_D/decisions.md"
}
gl_last_check_line() {
  [[ -f "$GL_D/checks.tsv" ]] || { printf '없음'; return 0; }
  awk -F'\t' '$5!="pass" && $5!="fail" { next }
             { if ($2 != l || $3 != c) { l=$2; c=$3; met=0; tot=0; fail="" }
               if ($5=="pass") met++; else fail=fail " " $4; tot++ }
       END{ if (l=="") printf "없음"; else printf "%s @%s — %d개 중 %d개 통과%s", l, substr(c,1,7), tot, met, (fail=="" ? "" : " (실패:" fail ")") }' "$GL_D/checks.tsv"
}
gl_fr_table() {
  [[ -f "$GL_D/frs.tsv" ]] || return 0
  awk -F'\t' '{ if (!($2 in o)) { o[$2]=++n; s[n]=$2 } last[$2]=$3; if ($3=="gate-fail" || $3=="failed") f[$2]++ }
       END{ for (i=1;i<=n;i++) printf "%s\t%s\t%d\n", s[i], last[s[i]], f[s[i]]+0 }' "$GL_D/frs.tsv"
}
gl_active_streams() {
  local f; f="$(gl_get checkout)/rd-workflow-workspace/.lifecycle/fr-do/active.tsv"
  [[ -f "$f" ]] || return 0
  cut -f1 "$f" | tr '\n' ' '
}
gl_cmd_status() {
  local name="" stopchk=0 root d n el maxm act sr
  while [[ $# -gt 0 ]]; do
    case "$1" in --stop-check) stopchk=1; shift ;; -*) gl_die "알 수 없는 옵션: $1" ;; *) name="$1"; shift ;; esac
  done
  [[ -n "$name" ]] || name="$GL_NAME_OPT"
  if [[ -z "$name" ]]; then
    rd_goal_ctx_fill "$project_root" || exit 2
    name="$RD_GOAL_NAME"
  fi
  if [[ -z "$name" ]]; then
    root="$(rd_goal_root "$project_root")" || gl_die "git 저장소가 아닙니다"
    n=0
    for d in "$root"/*/; do
      [[ -f "${d}state" ]] || continue
      n=$((n + 1))
      printf '%s\t%s\t바퀴 %s\t%s\n' "$(sed -n 's/^name=//p' "${d}state" | head -1)" "$(sed -n 's/^phase=//p' "${d}state" | head -1)" \
        "$(sed -n 's/^round=//p' "${d}state" | head -1)" "$(sed -n 's/^checkout=//p' "${d}state" | head -1)"
    done
    [[ "$n" -gt 0 ]] || printf '목표 루프 없음\n'
    return 0
  fi
  gl_resolve "$name"
  el="$(gl_elapsed_min)"; maxm="$(gl_get max-minutes)"; case "$maxm" in ''|*[!0-9]*) maxm=0 ;; esac
  if [[ "$stopchk" -eq 1 ]]; then
    case "$(gl_get phase)" in
      complete|stopped) printf '멈춤: 루프가 이미 끝났습니다 (%s)\n' "$(gl_get stop-reason)"; exit 3 ;;
    esac
    if [[ "$maxm" -gt 0 && "$el" -ge "$maxm" ]]; then
      printf '멈춤(time-cap): 경과 %s분이 시간 상한 %s분에 닿았습니다 — 새 줄기를 띄우지 않고 발행 요청을 더 허가하지 않습니다\n' "$el" "$maxm"; exit 3
    fi
    printf '계속: 경과 %s분/%s분\n' "$el" "$maxm"
    return 0
  fi
  act="$(gl_active_streams)"; sr="$(gl_get stop-reason)"
  printf '목표 루프 %s\n' "$GL_NAME"
  printf '  주제: %s\n' "$(gl_get topic)"
  printf '  브랜치: %s (시작 커밋 %s, 기준 %s)\n' "$(gl_get branch)" "$(gl_short "$(gl_get start-commit)")" "$(gl_get default-branch)"
  printf '  체크아웃: %s\n' "$(gl_get checkout)"
  printf '  단계: %s%s\n' "$(gl_get phase)" "${sr:+ ($sr)}"
  printf '  바퀴: %s/%s · 경과: %s분/%s분 · 정체: %s · 판정 거절: %s · FR 재시도 한도: %s\n' \
    "$(gl_get round)" "$(gl_get max-rounds)" "$el" "$maxm" "$(gl_get stall)" "$(gl_get judge-rejects)" "$(gl_get fr-retries)"
  printf '  마지막 검사: %s\n' "$(gl_last_check_line)"
  printf '  진행 중 줄기: %s\n' "${act:-없음}"
  printf '  FR (slug / 마지막 사건 / 실패 횟수):\n'
  gl_fr_table | awk -F'\t' '{ printf "    %s / %s / %s\n", $1, $2, $3 } END{ if (NR==0) print "    없음" }'
  printf '  기록: %s\n' "$GL_D"
}
gl_cmd_finish() {
  local reason="" phase L first fslug created br wt push_line="" v ro result tipres="" tipnote=""
  while [[ $# -gt 0 ]]; do
    case "$1" in --reason) reason="${2-}"; shift 2 ;; *) gl_die "알 수 없는 인자: $1" ;; esac
  done
  gl_resolve "$GL_NAME_OPT"
  phase="$(gl_get phase)"
  case "$phase" in
    complete|stopped) ;;
    *) [[ -n "$reason" ]] || gl_die "루프가 아직 끝나지 않았습니다 (단계 ${phase}) — 멈추려면 --reason <사유> 를 붙이십시오"
       gl_stop "${reason//$'\n'/ }"; phase=stopped ;;
  esac
  br="$(gl_get branch)"; wt="$(gl_get checkout)"; L="$(gl_tip)" || L=""
  if [[ -d "$wt" && -n "$L" && "$(cd "$wt" && detect_remote_mode)" == remote ]]; then
    git -C "$wt" fetch -q origin "$br" >/dev/null 2>&1 || rd_int_rc $? || true
    ro="$(git -C "$wt" rev-parse -q --verify "refs/remotes/origin/$br" 2>/dev/null)" || ro=""
    if [[ "$ro" == "$L" ]]; then push_line="원격 origin/${br} 는 로컬과 같습니다 (${L:0:7})"
    elif [[ -n "$ro" ]] && git -C "$wt" merge-base --is-ancestor "$ro" "$L" 2>/dev/null; then
      if v="$(git -C "$wt" push --no-follow-tags origin "${L}:refs/heads/${br}" 2>&1 || rd_int_rc $?)"; then push_line="루프 브랜치 push 완료 — origin/${br} ${ro:0:7}..${L:0:7}"
      else push_line="루프 브랜치 push 실패(미push) — ${v%%$'\n'*}"; fi
    else push_line="루프 브랜치를 올리지 않았습니다(미push) — 원격 origin/${br}(${ro:-없음}) 가 로컬(${L:0:7})의 조상이 아닙니다. 강제 push 는 하지 않습니다"
    fi
  else
    push_line="원격 없음(로컬 전용) — push 하지 않았습니다"
  fi
  # 기준 표의 검사 결과는 루프 브랜치 끝 커밋의 것이다. checks.tsv 의 마지막 행은 병합하지 않은 시험 병합(gate)이나 다른 커밋
  # (check --ref)의 결과일 수 있다. 끝 커밋의 검사 기록이 없으면(바퀴 도중 멈춤, 마지막 검사 뒤 브랜치가 움직임) 지금 검사한다.
  if [[ -n "$L" ]]; then
    tipres="$(gl_results_of "$L")"
    if [[ -z "$tipres" ]]; then
      if gl_lock_check 2>/dev/null; then
        printf '루프 브랜치 끝 %s 의 검사 기록이 없어 정리 보고에 쓸 검사를 지금 돌립니다\n' "$(gl_short "$L")"
        gl_run_checks "$L" "finish" >/dev/null || true
        tipres="$(gl_results_of "$L")"
      else
        tipnote="완료 기준 파일이 잠근 뒤 바뀌어 루프 브랜치 끝을 검사하지 못했습니다. 위 표의 검사 칸이 「검사 없음」 인 것은 그 때문입니다."
      fi
    fi
  fi
  gl_set "finished-at=$(gl_now)"
  created="$(gl_get created-at)"; case "$created" in ''|*[!0-9]*) created="" ;; esac
  first=""; fslug=""
  if [[ -f "$GL_D/frs.tsv" ]]; then
    first="$(awk -F'\t' '$3=="merged"{print $1; exit}' "$GL_D/frs.tsv")"
    fslug="$(awk -F'\t' '$3=="merged"{print $2; exit}' "$GL_D/frs.tsv")"
  fi
  if [[ "$phase" == complete ]]; then result="완료"; else result="멈춤 — $(gl_get stop-reason)"; fi
  {
    printf '# 목표 루프 정리 보고 — %s\n\n' "$GL_NAME"
    printf -- '- 주제: %s\n- 결과: %s\n- 바퀴: %s회 (상한 %s회) · 경과: %s분 (상한 %s분)\n- 루프 브랜치: %s (시작 커밋 %s, 끝 %s)\n- 루프 체크아웃: %s\n\n' \
      "$(gl_get topic)" "$result" "$(gl_get round)" "$(gl_get max-rounds)" "$(gl_elapsed_min)" "$(gl_get max-minutes)" \
      "$br" "$(gl_short "$(gl_get start-commit)")" "${L:0:7}" "$wt"
    printf '## 완료 기준\n\n| id | kind | 끝 커밋 검사 | 판정자 | 설명 |\n| --- | --- | --- | --- | --- |\n'
    TIPRES="$tipres" awk -F'\t' -v chk="$GL_D/checks.tsv" 'BEGIN{
           m=split(ENVIRON["TIPRES"], t, "\n"); for (i=1;i<=m;i++) { split(t[i], p, " "); if (p[1]!="") r[p[1]]=p[2] }
           while ((getline x < chk) > 0) { split(x, a, "\t"); if (a[5]=="judge-fail") j[a[4]]="미충족"; else if (a[5]=="judge-pass") j[a[4]]="충족" } }
         !/^#/ && NF>=5 { printf "| %s | %s | %s | %s | %s |\n", $1, $2, (($1 in r) ? r[$1] : "검사 없음"), (($1 in j) ? j[$1] : "-"), $6 }' "$GL_D/criteria.tsv"
    [[ -z "$tipnote" ]] || printf '\n%s\n' "$tipnote"
    printf '\n남은 기준(루프 브랜치 끝 %s 의 검사에서 통과하지 못했거나 판정자의 마지막 답이 미충족인 goal 기준): ' "${L:0:7}"
    TIPRES="$tipres" awk -F'\t' -v chk="$GL_D/checks.tsv" 'BEGIN{
           m=split(ENVIRON["TIPRES"], t, "\n"); for (i=1;i<=m;i++) { split(t[i], p, " "); if (p[1]!="") r[p[1]]=p[2] }
           while ((getline x < chk) > 0) { split(x, a, "\t"); if (a[5]=="judge-fail") j[a[4]]=1; else if (a[5]=="judge-pass") j[a[4]]=0 } }
         !/^#/ && $2=="goal" { if (r[$1]!="pass" || j[$1]==1) { printf "%s%s", (n++ ? ", " : ""), $1 } } END{ if (!n) printf "없음"; printf "\n" }' "$GL_D/criteria.tsv"
    printf '\n## FR\n\n| slug | 마지막 사건 | 실패 횟수 |\n| --- | --- | --- |\n'
    gl_fr_table | awk -F'\t' '{ printf "| %s | %s | %s |\n", $1, $2, $3 } END{ if (NR==0) print "| 없음 | - | - |" }'
    printf '\n## 루프가 대신 정한 결정\n\n'
    if [[ -s "$GL_D/decisions.md" ]]; then cat "$GL_D/decisions.md"; else printf -- '- 없음\n'; fi
    printf '\n## 시간\n\n'
    if [[ -n "$first" && -n "$created" ]]; then
      printf -- '- 첫 FR(%s)이 루프 브랜치에 들어가기까지: %s분\n' "$fslug" "$(( (first - created) / 60 ))"
      git -C "$project_root" show "${br}:rd-workflow-workspace/.lifecycle/stage_metrics.tsv" 2>/dev/null \
        | LC_ALL=C awk -F'\t' -v s="$fslug" '$1==s { if (prev != "") { d=$4-prev; if ($2=="구현 중") impl+=d; else proc+=d; seen=1 } prev=$4 }
            END{ if (seen) printf "- 그 FR 의 단계별 시간: 구현 %d분 · 그 밖의 절차(spec·리뷰·검증·발행 대기) %d분\n", impl/60, proc/60;
                 else print "- 그 FR 의 단계별 시간: 기록 없음" }'
    else
      printf -- '- 루프 브랜치에 들어간 FR 이 없습니다\n'
    fi
    printf '\n## 다음 행동\n\n'
    printf -- '- %s\n' "$push_line"
    printf -- '- 기본 브랜치(%s) 반영은 이 루프가 하지 않습니다. 반영할지와 방법(병합·PR)은 따로 정합니다.\n' "$(gl_get default-branch)"
    v="$(gl_active_streams)"
    printf -- '- 진행 중이던 줄기: %s\n' "${v:-없음}"
    printf -- '- 루프 기록: %s\n' "$GL_D"
  } >"$GL_D/report.md"
  printf '%s\n정리 보고: %s\n' "$push_line" "$GL_D/report.md"
}

# ------------------------------------------------------------------ launch
gl_launch_manual() { printf '루프 탭을 여는 명령: cd %q && claude\n입력할 말: %s\n' "$1" "$2"; }
gl_cmd_launch() {
  local name="${1:-$GL_NAME_OPT}" wt an say out err pane tab rc=0 deadline
  gl_resolve "$name"
  wt="$(gl_get checkout)"; an="$(gl_agent_name "goal-$GL_NAME")"
  say="goal-loop skill 로 목표 루프 ${GL_NAME} 을 이어서 진행해 주십시오"
  if [[ -z "${HERDR_ENV:-}" ]] || ! command -v herdr >/dev/null 2>&1; then
    printf '터미널 herdr 가 아니라 루프 탭을 자동으로 띄우지 않습니다.\n'; gl_launch_manual "$wt" "$say"; printf 'LAUNCH none\n'; return 0
  fi
  if [[ -n "${RD_CHILD_SESSION:-}" ]]; then
    printf '이 세션은 다른 세션이 띄운 자식 세션이라 루프 탭을 띄우지 않습니다.\n'; gl_launch_manual "$wt" "$say"; printf 'LAUNCH none\n'; return 0
  fi
  # herdr 응답을 기다리다 끊겨도 남지 않게 이 스크립트의 종료 trap 이 지웁니다(이 명령 뒤에는 바로 끝납니다).
  _RD_TMP=""; trap '[[ -z "$_RD_TMP" ]] || rm -f "$_RD_TMP" "$_RD_TMP.err"' EXIT
  _RD_TMP="$(mktemp "${TMPDIR:-/tmp}/rd-goal-launch.XXXXXX")" || gl_die "임시 파일 생성 실패"
  out="$_RD_TMP"; err="$out.err"
  # 루프 탭은 줄기를 띄워야 하므로 promote 의 기동과 달리 RD_CHILD_SESSION 을 넘기지 않는다(spec D10).
  _rd_run_limited "${RD_LAUNCH_TIMEOUT:-10}" "$err" herdr tab create --workspace "${HERDR_WORKSPACE_ID:-}" --no-focus \
    --cwd "$wt" --label "goal-$GL_NAME" >"$out" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    printf '루프 탭을 만들지 못했습니다 (herdr tab create rc=%s: %s)\n' "$rc" "$(head -1 "$err" 2>/dev/null)"; gl_launch_manual "$wt" "$say"
    printf 'LAUNCH failed tab-create\n'; return 1
  fi
  pane="$(grep -o '"pane_id":"[^"]*"' "$out" 2>/dev/null | head -1 | sed -E 's/.*"pane_id":"([^"]*)".*/\1/')"
  tab="$(grep -o '"tab_id":"[^"]*"' "$out" 2>/dev/null | head -1 | sed -E 's/.*"tab_id":"([^"]*)".*/\1/')"
  if [[ -z "$pane" ]]; then
    [[ -z "$tab" ]] || _rd_run_limited 5 "$err" herdr tab close "$tab" >/dev/null || true
    printf '루프 탭의 pane 을 응답에서 찾지 못했습니다.\n'; gl_launch_manual "$wt" "$say"
    printf 'LAUNCH failed pane\n'; return 1
  fi
  deadline=$((SECONDS + 30))
  while :; do
    rc=0
    _rd_run_limited 65 "$err" herdr agent start "$an" --kind claude --pane "$pane" --timeout 60000 >"$out" || rc=$?
    [[ "$rc" -ne 0 && "$rc" -ne 124 ]] || break
    grep -q 'agent_pane_busy' "$out" "$err" 2>/dev/null || break
    [[ "$SECONDS" -lt "$deadline" ]] || break
    sleep 0.5
  done
  if [[ "$rc" -ne 0 ]]; then
    if [[ "$rc" -eq 124 ]] || grep -q 'agent_not_ready' "$out" "$err" 2>/dev/null; then
      printf '루프 탭(goal-%s)이 떴지만 시작 단계에서 확인을 기다립니다 — herdr 화면에서 승인한 뒤 아래 말을 그 탭에 입력하십시오.\n입력할 말: %s\n' "$GL_NAME" "$say"
      printf 'LAUNCH failed agent-not-ready\n'; return 1
    fi
    [[ -z "$tab" ]] || _rd_run_limited 5 "$err" herdr tab close "$tab" >/dev/null || true
    printf '루프 탭의 세션을 시작하지 못했습니다 (herdr agent start rc=%s)\n' "$rc"; gl_launch_manual "$wt" "$say"
    printf 'LAUNCH failed agent-start\n'; return 1
  fi
  rc=0
  _rd_run_limited 20 "$err" herdr agent prompt "$an" "$say" >/dev/null || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    printf '루프 탭(%s)은 떴지만 첫 입력을 보내지 못했습니다 — 그 탭에 아래 말을 입력하십시오.\n입력할 말: %s\n' "$an" "$say"
    printf 'LAUNCH failed prompt\n'; return 1
  fi
  printf '루프 탭을 띄웠습니다: %s (%s)\nLAUNCH ok %s\n' "$an" "$wt" "$an"
}

# ------------------------------------------------------------------ main
_gl_int_trap
# --name <이름> 은 어느 자리에 와도 받는다.
GL_ARGS=()
while [[ $# -gt 0 ]]; do
  if [[ "$1" == --name ]]; then [[ $# -ge 2 ]] || gl_die "--name 에 값이 없습니다"; GL_NAME_OPT="$2"; shift 2
  else GL_ARGS+=("$1"); shift; fi
done
set -- ${GL_ARGS[@]+"${GL_ARGS[@]}"}
cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "$cmd" in
  start) gl_cmd_start "$@" ;;
  launch) gl_cmd_launch "$@" ;;
  status) gl_cmd_status "$@" ;;
  check) gl_cmd_check "$@" ;;
  gate) gl_cmd_gate "$@" ;;
  round) gl_cmd_round "$@" ;;
  judge) gl_cmd_judge "$@" ;;
  fr) gl_cmd_fr "$@" ;;
  note) gl_cmd_note "$@" ;;
  finish) gl_cmd_finish "$@" ;;
  _event) gl_cmd_event "$@" ;;
  ctx)  # 내부 명령: 이 체크아웃의 루프 문맥 한 줄 — <종류>\t<이름>\t<루프 브랜치>\t<루프 체크아웃>. 루프 문맥이 아니면 빈 칸 넷.
    rd_goal_ctx_fill "$project_root" || exit 2
    if [[ -n "$RD_GOAL_BRANCH" ]]; then
      _k="$RD_GOAL_KIND"; _n="$RD_GOAL_NAME"; _b="$RD_GOAL_BRANCH"
      _c="$(rd_base_checkout "$project_root")" || exit 2
      printf '%s\t%s\t%s\t%s\n' "$_k" "$_n" "$_b" "$_c"
    else
      printf '\t\t\t\n'
    fi ;;
  base-branch) ( cd "$project_root" && get_default_branch ) ;;
  base-checkout) rd_base_checkout "$project_root" ;;
  ""|-h|--help|help) gl_usage ;;
  *) gl_usage >&2; exit 2 ;;
esac
