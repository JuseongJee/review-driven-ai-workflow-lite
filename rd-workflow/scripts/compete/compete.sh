#!/usr/bin/env bash
# compete.sh — /compete(여러 AI 경쟁·수렴)의 기계적 단계 도우미입니다.
#   판단(지시 파일 쓰기·댓글 읽기·투표 집계·결정·PR 본문 정리)은 진행 세션이
#   rd-workflow/claude_skills/compete/SKILL.md 를 따라 합니다.
#   spec: rd-workflow-workspace/specs/base/2026-12-15-2005-multi-ai-compete-converge-spec.md (D2~D8)
#   사용: bash rd-workflow/scripts/compete/compete.sh <명령> <이름> [옵션…]   (인자 없이 실행하면 명령 목록)
#   상태 폴더: <기본 체크아웃>/rd-workflow-workspace/.lifecycle/compete/<이름>/ (git 무시)
#     meta(key=value) · streams.tsv(AI 슬러그 브랜치 worktree 에이전트 모델 effort 기동 인계 탭 — 빈 칸은 -)
#     task.md · rounds/ · measure/<라벨>/ · mutate/
#   env: RD_COMPETE_WAIT_POLL(초, 기본 10 — wait 명령은 15) RD_COMPETE_WAIT_MAX(초, 기본 3600, 0 은 상한 없음)
#        RD_COMPETE_LOAD_INTERVAL(초, 기본 30) RD_COMPETE_PROMPT_TIMEOUT(초, 기본 15) RD_AGY_HOME(session_launch.sh)
#        RD_COMPETE_BUSY_PATTERN(측정·변이가 끝나기를 기다릴 프로세스 명령 문자열, 기본 self_test.sh — 무거운 테스트 실행기 이름)
set -uo pipefail

CP_HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CP_SELF="bash rd-workflow/scripts/compete/compete.sh"
CP_AIS_ALL="claude codex agy"

cp_err() { printf 'compete: %s\n' "$*" >&2; }

cp_usage() {
  cat >&2 <<'EOF'
사용법: bash rd-workflow/scripts/compete/compete.sh <명령> <이름> [옵션…]
  start   <이름> --ai <claude,codex,agy 중 둘 이상> --task-file <파일> [--cmd <비교 명령>] [--setup <준비 명령>]
          [--pass-regex <ERE>] [--scope pr|table] [--model <ai>=<값>]… [--effort <ai>=<값>]…
  status  <이름>
  wait    <이름> [--interval <초>] [--max <초>]
  send    <이름> <지시 파일> [--to <ai,…>]
  resend  <이름> <ai>
  measure <이름> [--targets base,<ai>…,merged] [--label <라벨>]
  mutate  <이름> --id <id> --target <base|ai|merged> --patch <파일> [--cmd <명령>] [--control] [--skip-precheck]
  merged  <이름> --from <ai>
  close   <이름>
종료 코드: 0 성공 / 1 실패·사전 검사 실패 / 2 인자 오류 / 3 blocked 줄기(wait) / 4 사라진 줄기(wait) / 5 대기 상한
EOF
}

# ---- 공통: 기본 체크아웃·상태 폴더·worktree 루트 -------------------------------------------

# cp_init <이름> — CP_MAIN·CP_STATE·CP_WTROOT 를 정하고 공용 스크립트를 읽습니다. 실패하면 종료합니다.
cp_init() {
  CP_NAME="$1"
  local cdir top n cfg ov
  cdir="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || { cp_err "git 저장소 안에서 실행하십시오"; exit 1; }
  CP_MAIN="$(dirname "$cdir")"
  top="$(git -C "$CP_MAIN" rev-parse --show-toplevel 2>/dev/null)" || top=""
  if [[ -z "$top" || "$(cd "$top" 2>/dev/null && pwd -P)" != "$(cd "$CP_MAIN" 2>/dev/null && pwd -P)" ]]; then
    cp_err "기본 체크아웃을 찾지 못했습니다(공통 git 폴더의 부모가 체크아웃이 아님: $CP_MAIN)"; exit 1
  fi
  project_root="$CP_MAIN"
  # shellcheck source=/dev/null
  source "$CP_HERE/../lifecycle/slug.sh" || exit 1
  # shellcheck source=/dev/null
  source "$CP_HERE/../lifecycle/_lifecycle_common.sh" || exit 1
  # shellcheck source=/dev/null
  source "$CP_HERE/../lifecycle/session_launch.sh" || exit 1
  n="$(normalize_slug "$CP_NAME" 2>/dev/null)" || n=""
  if [[ -z "$n" || "$n" != "$CP_NAME" ]]; then
    cp_err "이름은 소문자·숫자·- 로 적으십시오(받은 값: $CP_NAME${n:+, 예: $n})"; exit 2
  fi
  CP_STATE_ROOT="$CP_MAIN/rd-workflow-workspace/.lifecycle/compete"
  CP_STATE="$CP_STATE_ROOT/$CP_NAME"
  # worktree 루트 — promote.sh 와 같은 판정(workflow.json 의 worktree_root, 없으면 <기본 체크아웃>/.worktrees)
  cfg="$CP_MAIN/rd-workflow/config/workflow.json"; ov=""
  [[ -f "$cfg" ]] && ov="$(sed -n 's/.*"worktree_root"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$cfg" | head -1)"
  case "$ov" in
    "~") ov="$HOME" ;;
    "~/"*) ov="${HOME}/${ov#"~/"}" ;;
  esac
  if [[ -z "$ov" ]]; then CP_WTROOT="$CP_MAIN/.worktrees"
  elif [[ "$ov" == /* ]]; then CP_WTROOT="$ov"
  else CP_WTROOT="$CP_MAIN/$ov"; fi
}

cp_need_state() {
  [[ -f "$CP_STATE/meta" && -f "$CP_STATE/streams.tsv" ]] || { cp_err "'$CP_NAME' 의 상태 폴더가 없습니다 — 먼저 start 를 실행하십시오 ($CP_STATE)"; exit 1; }
  CP_HOST="$(cp_meta_get host)"; CP_REPO="$(cp_meta_get repo)"
}

cp_meta_get() {  # <key>
  [[ -f "$CP_STATE/meta" ]] || return 0
  awk -v k="$1" 'index($0, k "=") == 1 { print substr($0, length(k) + 2); exit }' "$CP_STATE/meta"
}

cp_meta_set() {  # <key> <value> — 임시 파일 뒤 mv
  local f="$CP_STATE/meta" tmp
  tmp="$(mktemp "$CP_STATE/.meta.XXXXXX")" || { cp_err "임시 파일을 만들지 못했습니다($CP_STATE)"; return 1; }
  if [[ -f "$f" ]]; then awk -v k="$1" 'index($0, k "=") != 1' "$f" > "$tmp"; fi
  printf '%s=%s\n' "$1" "$2" >> "$tmp"
  mv "$tmp" "$f"
}

# 줄기 표 — 열: 1 AI 2 슬러그 3 브랜치 4 worktree 5 에이전트 6 모델 7 effort 8 기동 9 인계 10 탭
cp_stream_get() {  # <ai> <열>
  awk -F'\t' -v a="$1" -v c="$2" '$1 == a { print $c; exit }' "$CP_STATE/streams.tsv"
}
cp_stream_set() {  # <ai> <열> <값>
  local tmp
  tmp="$(mktemp "$CP_STATE/.streams.XXXXXX")" || { cp_err "임시 파일을 만들지 못했습니다($CP_STATE)"; return 1; }
  awk -F'\t' -v OFS='\t' -v a="$1" -v c="$2" -v v="${3:--}" '$1 == a { $c = v } { print }' "$CP_STATE/streams.tsv" > "$tmp"
  mv "$tmp" "$CP_STATE/streams.tsv"
}
cp_stream_ais() { awk -F'\t' '{ print $1 }' "$CP_STATE/streams.tsv"; }
cp_dash() { if [[ -n "${1:-}" ]]; then printf '%s' "$1"; else printf -- '-'; fi; }

cp_ai_label() {
  case "$1" in claude) printf 'Claude' ;; codex) printf 'Codex' ;; agy) printf 'Antigravity' ;; *) printf '%s' "$1" ;; esac
}

# 원격 주소 → CP_HOST·CP_REPO(owner/repo). git@host:o/r(.git) · ssh://[user@]host[:port]/o/r(.git) · https://host/o/r(.git)
cp_remote_parse() {  # <url>
  local u="$1" rest=""
  CP_HOST=""; CP_REPO=""
  case "$u" in
    ssh://*) rest="${u#ssh://}"; rest="${rest#*@}"; CP_HOST="${rest%%/*}"; rest="${rest#*/}" ;;
    https://*|http://*) rest="${u#*://}"; rest="${rest#*@}"; CP_HOST="${rest%%/*}"; rest="${rest#*/}" ;;
    *@*:*) rest="${u#*@}"; CP_HOST="${rest%%:*}"; rest="${rest#*:}" ;;
    *) return 1 ;;
  esac
  CP_HOST="${CP_HOST%%:*}"
  rest="${rest%/}"; rest="${rest%.git}"
  [[ -n "$CP_HOST" && "$rest" == */* && "$rest" != */*/* ]] || return 1
  CP_REPO="$rest"
}

# gh 는 원격 호스트로 부릅니다 — 셸의 기본 호스트가 다르면 맞는 저장소로 가지 않습니다(test-diet 의 함정).
cp_gh() { GH_HOST="$CP_HOST" gh "$@"; }

# 대상 이름 → 커밋(stdout). base 는 시작 때 기록한 기준 커밋, merged 는 도출안 브랜치, 그 밖은 줄기 브랜치.
cp_target_commit() {  # <대상>
  local t="$1" br
  case "$t" in
    base) cp_meta_get base-commit; return 0 ;;
    merged) br="exp/$CP_NAME-merged" ;;
    *) br="$(cp_stream_get "$t" 3)"; [[ -n "$br" ]] || return 1 ;;
  esac
  git -C "$CP_MAIN" rev-parse --verify --quiet "refs/heads/$br^{commit}"
}

# ---- herdr 상태 --------------------------------------------------------------------------

# cp_agents_snapshot <출력 파일> — herdr agent list 의 이름별 상태를 「이름<TAB>상태」 줄로. 조회 실패면 rc 1.
cp_agents_snapshot() {
  local raw rc=0
  raw="$(mktemp "${TMPDIR:-/tmp}/rd-compete-agents.XXXXXX")" || { cp_err "임시 파일을 만들지 못했습니다"; return 1; }
  _session_launch_run_with_timeout "${RD_LAUNCH_TIMEOUT:-5}" "$raw" herdr agent list || rc=$?
  if [[ "$rc" -ne 0 ]]; then rm -f "$raw"; return 1; fi
  if ! python3 -I - "$raw" > "$1" 2>/dev/null <<'PYEOF'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    d = json.load(f)
for a in d["result"]["agents"]:
    n, s = a.get("name"), a.get("agent_status")
    if isinstance(n, str) and n and isinstance(s, str) and s and "\t" not in n + s and "\n" not in n + s:
        print(n + "\t" + s)
PYEOF
  then rm -f "$raw"; return 1; fi
  rm -f "$raw"
}

cp_status_of() {  # <스냅샷 파일> <에이전트 이름> → 상태(없으면 gone)
  local s
  s="$(awk -F'\t' -v n="$2" '$1 == n { print $2; exit }' "$1")"
  printf '%s' "${s:-gone}"
}

# ---- 대기·잠금·load -----------------------------------------------------------------------

cp_ancestors() {
  local p=$$ out="$$" i
  for ((i = 0; i < 40; i++)); do
    p="$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')"
    [[ "$p" =~ ^[0-9]+$ ]] && (( p > 1 )) || break
    out="$out $p"
  done
  printf '%s' "$out"
}

# 자기 조상과 자기 후손을 뺀 프로세스 가운데 명령에 RD_COMPETE_BUSY_PATTERN(기본 self_test.sh)이나 비교 명령 문자열이
#   든 것(「pid 명령 앞 80자」 줄). 후손도 뺍니다 — $(…) 하위 셸은 이 스크립트와 명령줄이 같아(--cmd 값 포함) 자기를 기다리게 되고,
#   bash 3.2 의 $$ 는 하위 셸에서도 최상위 pid 라 조상 목록만으로는 그 하위 셸을 가리지 못합니다.
#   ps 를 읽지 못하면(샌드박스 등) rc 3 입니다 — 기다릴지 판정할 수 없습니다.
cp_busy_procs() {  # <비교 명령>
  local anc out
  anc="$(cp_ancestors)"
  out="$(ps -A -o pid=,ppid=,command= 2>/dev/null)" || out=""
  [[ -n "$out" ]] || return 3
  printf '%s\n' "$out" | CP_ANC=" $anc " CP_ME="$$" CP_PAT="$1" CP_BUSY="${RD_COMPETE_BUSY_PATTERN:-self_test.sh}" awk '
    { c = $0; sub(/^[[:space:]]*[0-9]+[[:space:]]+[0-9]+[[:space:]]+/, "", c); P[$1] = $2; C[$1] = c; O[++n] = $1 }
    END {
      for (i = 1; i <= n; i++) {
        p = O[i]
        if (index(ENVIRON["CP_ANC"], " " p " ")) continue
        q = p; mine = 0
        for (k = 0; k < 64 && q != "" && q > 1; k++) { if (q == ENVIRON["CP_ME"]) { mine = 1; break }; q = P[q] }
        if (mine) continue
        c = C[p]
        if ((ENVIRON["CP_BUSY"] != "" && index(c, ENVIRON["CP_BUSY"])) || (ENVIRON["CP_PAT"] != "" && index(c, ENVIRON["CP_PAT"]))) print p " " substr(c, 1, 80)
      }
    }'
}

CP_PS_WARNED=""
cp_wait_others() {  # <비교 명령> — rc 0 비었음(또는 판정 불가 — CP_PS_WARNED) / 5 상한 초과
  local start=$SECONDS max="${RD_COMPETE_WAIT_MAX:-3600}" poll="${RD_COMPETE_WAIT_POLL:-10}" last=-1000 found brc
  while :; do
    brc=0; found="$(cp_busy_procs "$1")" || brc=$?
    if [[ "$brc" -eq 3 ]]; then
      [[ -n "$CP_PS_WARNED" ]] || cp_err "프로세스 목록(ps)을 읽지 못해 다른 테스트가 끝나기를 기다리지 않고 진행합니다 — 샌드박스 밖에서 실행하면 기다립니다"
      CP_PS_WARNED=1; return 0
    fi
    [[ -z "$found" ]] && return 0
    if (( SECONDS - last >= 60 )); then
      printf 'compete: 다른 테스트가 도는 중이라 기다립니다 — %s\n' "$(printf '%s\n' "$found" | head -1)" >&2
      last=$SECONDS
    fi
    if (( max > 0 && SECONDS - start >= max )); then
      cp_err "${max}초를 기다려도 다른 테스트가 끝나지 않아 멈춥니다 — $(printf '%s\n' "$found" | head -1)"; return 5
    fi
    sleep "$poll"
  done
}

# 측정·변이 잠금(같은 기본 체크아웃의 모든 이름 공통). 죽은 pid 의 잠금은 넘겨받습니다.
CP_LOCK_HELD=""
cp_lock_acquire() {
  local lock="$CP_STATE_ROOT/.measure.lock" start=$SECONDS max="${RD_COMPETE_WAIT_MAX:-3600}" poll="${RD_COMPETE_WAIT_POLL:-10}" pid last=-1000
  mkdir -p "$CP_STATE_ROOT"
  while ! mkdir "$lock" 2>/dev/null; do
    pid="$(cat "$lock/pid" 2>/dev/null)"
    if [[ "$pid" =~ ^[0-9]+$ ]] && ! kill -0 "$pid" 2>/dev/null; then
      rm -f "$lock/pid"; rmdir "$lock" 2>/dev/null; continue
    fi
    if (( SECONDS - last >= 60 )); then printf 'compete: 다른 측정·변이(pid %s)가 끝나기를 기다립니다\n' "${pid:-?}" >&2; last=$SECONDS; fi
    if (( max > 0 && SECONDS - start >= max )); then cp_err "${max}초를 기다려도 다른 측정·변이가 끝나지 않았습니다"; return 5; fi
    sleep "$poll"
  done
  printf '%s\n' "$$" > "$lock/pid"
  CP_LOCK_HELD="$lock"
}
cp_lock_release() {
  [[ -n "$CP_LOCK_HELD" ]] || return 0
  rm -f "$CP_LOCK_HELD/pid"; rmdir "$CP_LOCK_HELD" 2>/dev/null
  CP_LOCK_HELD=""
}

cp_load_now() {
  local v=""
  v="$(sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | awk '{ print $1 }')"
  [[ -z "$v" && -r /proc/loadavg ]] && v="$(awk '{ print $1 }' /proc/loadavg)"
  [[ -z "$v" ]] && v="$(uptime 2>/dev/null | sed -n 's/.*load averages*: *\([0-9.]*\).*/\1/p')"
  printf '%s' "$v"
}

CP_SAMPLER=""
cp_sampler_start() {  # <표본 파일>
  local iv="${RD_COMPETE_LOAD_INTERVAL:-30}"
  : > "$1"
  ( while :; do cp_load_now; printf '\n'; sleep "$iv"; done ) >> "$1" 2>/dev/null &
  CP_SAMPLER=$!
}
cp_sampler_stop() {
  [[ -n "$CP_SAMPLER" ]] || return 0
  kill "$CP_SAMPLER" 2>/dev/null; wait "$CP_SAMPLER" 2>/dev/null
  CP_SAMPLER=""
}
cp_load_stats() {  # <표본 파일> → 「평균<TAB>최대」
  awk '$1 ~ /^[0-9.]+$/ { s += $1; n++; if ($1 > m) m = $1 } END { if (n) printf "%.1f\t%.1f", s / n, m; else printf "-\t-" }' "$1"
}

# 임시 detached worktree — 측정·변이가 끝나면(중단 포함) 지웁니다. 만든 worktree 의 git 관리 폴더에 표식(rd-compete-tmp)을
#   남기고, 그 자리에 이미 무엇이 있으면 표식이 있을 때(앞 실행이 중단돼 남은 것)만 지웁니다. 표식이 없으면 사용자의 worktree·폴더일
#   수 있으므로 지우지 않고 rc 2 로 멈춥니다(미커밋 변경을 잃지 않게).
#   rc 0 만듦 / 1 만들지 못함 / 2 도우미가 만들지 않은 것이 그 자리에 있음
CP_TMPWT=""
cp_tmpwt_add() {  # <경로> <커밋>
  local adm="" top=""
  if [[ -e "$1" ]]; then
    top="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" || top=""
    adm="$(git -C "$1" rev-parse --path-format=absolute --git-dir 2>/dev/null)" || adm=""
    if [[ -z "$top" || -z "$adm" || "$(cd "$top" 2>/dev/null && pwd -P)" != "$(cd "$1" 2>/dev/null && pwd -P)" || ! -f "$adm/rd-compete-tmp" ]]; then
      cp_err "임시 worktree 자리에 이 도우미가 만들지 않은 것이 있어 멈춥니다(지우지 않았습니다) — 확인 뒤 옮기거나 치우십시오: $1"; return 2
    fi
    git -C "$CP_MAIN" worktree remove --force "$1" >/dev/null 2>&1 || { cp_err "남아 있던 임시 worktree 를 지우지 못했습니다: $1"; return 1; }
  fi
  git -C "$CP_MAIN" worktree add -q --detach "$1" "$2" >/dev/null 2>&1 || { cp_err "임시 worktree 를 만들지 못했습니다: $1 ($2)"; return 1; }
  CP_TMPWT="$1"
  adm="$(git -C "$1" rev-parse --path-format=absolute --git-dir 2>/dev/null)" && : > "$adm/rd-compete-tmp"
  return 0
}
cp_tmpwt_remove() {
  [[ -n "$CP_TMPWT" ]] || return 0
  git -C "$CP_MAIN" worktree remove --force "$CP_TMPWT" >/dev/null 2>&1 || cp_err "임시 worktree 를 지우지 못했습니다: $CP_TMPWT"
  CP_TMPWT=""
}

cp_cleanup() { cp_sampler_stop; cp_tmpwt_remove; cp_lock_release; }

# 통과 판정 — 종료 코드 0 이고, 정규식이 있으면 로그에서 찾았을 때.
cp_passed() {  # <rc> <로그> <정규식|빈 값>
  [[ "$1" -eq 0 ]] || return 1
  [[ -z "$3" ]] && return 0
  grep -Eq -- "$3" "$2"
}

# ---- start --------------------------------------------------------------------------------

cp_opt_lookup() {  # <ai> <「ai=값」 줄 목록> → 값(없으면 rc 1)
  local line
  while IFS= read -r line; do
    [[ "$line" == "$1="* ]] && { printf '%s' "${line#*=}"; return 0; }
  done <<< "$2"
  return 1
}

cp_handoff_write() {  # <ai> <slug> <브랜치> <worktree> <기본 브랜치>
  local ai="$1" slug="$2" br="$3" wt="$4" def="$5" label f
  label="$(cp_ai_label "$ai")"
  f="$(session_handoff_file_path "$wt")"
  mkdir -p "$(dirname "$f")" || return 1
  cat > "$f" <<EOF
# 인계 — 줄기 \`$slug\` (/compete $CP_NAME — $label 안)

작성: /compete 진행 세션, $(date '+%Y-%m-%d %H:%M')
받는 세션: 이 worktree 의 $label 세션(탭 \`$slug\`)

## 이 줄기가 하는 일

같은 작업을 여러 AI 가 따로 풉니다. 이 줄기는 그 가운데 $label 안을 만듭니다. 작업 내용은 \`$CP_STATE/task.md\` 에 있습니다.

1. \`$CP_STATE/task.md\` 를 읽고 이 worktree(\`$wt\`, 브랜치 \`$br\`)에서 구현합니다.
2. 프로젝트 규칙(\`AGENTS.md\`, 옛 배치면 \`CLAUDE.md\` 의 검증 규칙)이 정한 방법으로 고친 영역을 확인합니다.
3. 프로젝트 커밋 규칙대로 커밋한 뒤 자기 브랜치를 올리고 PR 을 엽니다.
   - \`git push -u origin $br\`
   - \`GH_HOST=$CP_HOST gh pr create --repo $CP_REPO --base $def --head $br --title "[$ai] <한 줄 요약>" --body-file <본문 파일>\`
4. PR 본문의 첫 줄은 \`작성: $slug ($label)\` 입니다. 여러 줄기가 같은 gh 로그인으로 PR·댓글을 쓰므로 작성자를 이 줄과 제목 접두어 \`[$ai]\` 로 구분합니다. 본문에는 아래 세 절을 둡니다.
   - (가) 바꾼 파일과 기법
   - (나) 지우거나 줄인 것마다 그 근거(다른 무엇이 대신 잡는지)
   - (다) 이 줄기가 잰 값 — 여러 줄기가 같은 기계에서 동시에 돌린 값이라 참고용임을 적습니다
5. PR 주소를 화면에 남기고 턴을 끝냅니다. 그 뒤 진행 세션이 바퀴마다 지시 파일 경로를 한 문장으로 보냅니다. 받으면 그 파일을 읽고 그대로 합니다.

이 줄기는 rd 작업이 아닙니다. 이 worktree 의 \`REQUEST.md\`·\`CURRENT_TASK.md\` 는 기본 브랜치의 것이라 이 작업과 상관없습니다.

## 해도 되는 행동

- 작업 대상 worktree 안의 파일 수정·테스트·커밋
- 작업 대상 브랜치 push, 그 브랜치의 PR 열기·본문 고치기
- 진행 세션의 지시 파일이 시킨 PR 댓글
- 작업 대상은 처음에는 이 worktree·브랜치입니다. 진행 세션의 지시 파일이 「작업 대상」 절로 다른 worktree·브랜치(도출안)를 지정하면 그 지시를 마칠 때까지 그곳이 작업 대상이고, 그동안 원래 worktree·브랜치는 고치지 않습니다.

## 하지 않는 행동

- rd 작업 절차: 등급 판정·FR 등록·promote·REQUEST·spec·plan·리뷰·seal·archive·\`rd publish\`
- 다른 줄기의 브랜치·PR 본문 수정, 어느 PR 이든 merge·close
- 기본 브랜치 checkout·push, 작업 대상이 아닌 worktree 수정
- 진행 세션이 테스트 금지를 알린 동안 테스트 실행(같은 기계에서 시간을 재고 있습니다)
- 새 에이전트·탭 띄우기
- 비밀값(토큰·비밀번호)을 PR·댓글에 넣기
EOF
}

cmd_start() {
  local name="${1:-}"; [[ -n "$name" && "$name" != -* ]] || { cp_usage; exit 2; }
  shift
  local ais_csv="" task="" cmd="" setup="" pass="" scope="pr" models="" efforts=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --ai) ais_csv="${2:-}"; shift 2 ;;
      --task-file) task="${2:-}"; shift 2 ;;
      --cmd) cmd="${2:-}"; shift 2 ;;
      --setup) setup="${2:-}"; shift 2 ;;
      --pass-regex) pass="${2:-}"; shift 2 ;;
      --scope) scope="${2:-}"; shift 2 ;;
      --model) models="$models${2:-}"$'\n'; shift 2 ;;
      --effort) efforts="$efforts${2:-}"$'\n'; shift 2 ;;
      *) cp_err "알 수 없는 인자: $1"; cp_usage; exit 2 ;;
    esac
  done
  case "$scope" in pr|table) ;; *) cp_err "--scope 는 pr 또는 table 입니다(받은 값: $scope)"; exit 2 ;; esac
  local v
  for v in "$cmd" "$setup" "$pass"; do
    [[ "$v" != *$'\n'* ]] || { cp_err "--cmd·--setup·--pass-regex 에는 줄바꿈을 넣을 수 없습니다"; exit 2; }
  done
  [[ -n "$task" && -f "$task" && -r "$task" ]] || { cp_err "--task-file 로 읽을 수 있는 작업 파일을 주십시오(받은 값: ${task:-없음})"; exit 2; }
  cp_init "$name"

  # ---- 사전 검사(spec D3-1) — 하나라도 실패하면 아무것도 만들지 않습니다
  local -a errs=() ais=() _cp_list=()
  local ai seen=" " def="" base="" url="" slug br wt grc
  [[ ! -e "$CP_STATE" ]] || errs+=("이미 있는 이름입니다 — 상태 폴더: $CP_STATE")
  IFS=',' read -r -a _cp_list <<< "$ais_csv"
  for ai in ${_cp_list[@]+"${_cp_list[@]}"}; do
    [[ -n "$ai" ]] || continue
    case " $CP_AIS_ALL " in *" $ai "*) ;; *) errs+=("모르는 AI: $ai (claude·codex·agy 중에서 고르십시오)"); continue ;; esac
    case "$seen" in *" $ai "*) continue ;; esac
    seen="$seen$ai "; ais+=("$ai")
  done
  [[ ${#ais[@]} -ge 2 ]] || errs+=("줄기 AI 를 둘 이상 고르십시오(--ai claude,codex,agy)")
  for ai in ${ais[@]+"${ais[@]}"}; do
    normalize_slug "$CP_NAME-$ai" >/dev/null 2>&1 || errs+=("이름이 너무 깁니다 — '$CP_NAME-$ai' 가 60자를 넘습니다")
  done
  [[ -z "${RD_CHILD_SESSION:-}" ]] || errs+=("자식 세션에서는 줄기를 띄우지 않습니다(깊이 1) — 기본 체크아웃의 진행 세션에서 실행하십시오")
  if [[ "$(session_launch_backend)" != herdr ]] || ! session_backend_usable herdr; then
    errs+=("터미널 herdr 안에서 진행 세션을 여십시오 — /compete 는 herdr 탭으로 줄기를 띄웁니다(HERDR_ENV·herdr 명령 필요)")
  fi
  for ai in ${ais[@]+"${ais[@]}"}; do
    command -v "$ai" >/dev/null 2>&1 || errs+=("$(cp_ai_label "$ai") CLI($ai)를 찾지 못했습니다 — 설치하거나 --ai 에서 빼십시오")
  done
  if ! command -v gh >/dev/null 2>&1; then
    errs+=("gh CLI 를 찾지 못했습니다 — 줄기 PR·댓글에 씁니다")
  else
    # 설정값 그대로 읽습니다(remote get-url 은 insteadOf 를 펼칩니다). gh 가 쓸 호스트는 사용자가 적은 원격 주소의 호스트입니다.
    url="$(git -C "$CP_MAIN" config --get remote.origin.url 2>/dev/null)" || url=""
    if ! cp_remote_parse "$url"; then
      errs+=("origin 원격을 <호스트>/<owner>/<repo> 로 읽지 못했습니다(받은 값: ${url:-없음}) — PR 을 열 GitHub 원격이 필요합니다")
    elif ! GH_HOST="$CP_HOST" gh auth status --hostname "$CP_HOST" >/dev/null 2>&1; then
      errs+=("gh 가 $CP_HOST 에 로그인돼 있지 않습니다 — gh auth login --hostname $CP_HOST")
    fi
  fi
  def="$(cd "$CP_MAIN" && get_repo_default_branch 2>/dev/null)" || def=""
  if [[ -z "$def" ]]; then
    errs+=("기본 브랜치를 정하지 못했습니다 — rd-workflow/config/workflow.json 에 default_branch 를 적으십시오")
  elif ! git -C "$CP_MAIN" fetch -q origin "$def" >/dev/null 2>&1; then
    errs+=("git fetch origin $def 에 실패했습니다")
  else
    base="$(git -C "$CP_MAIN" rev-parse --verify --quiet "refs/remotes/origin/$def^{commit}")" || base=""
    [[ -n "$base" ]] || errs+=("origin/$def 를 찾지 못했습니다")
  fi
  for ai in ${ais[@]+"${ais[@]}"}; do
    br="exp/$CP_NAME-$ai"; wt="$CP_WTROOT/$CP_NAME-$ai"
    git -C "$CP_MAIN" show-ref --verify --quiet "refs/heads/$br" && errs+=("브랜치 $br 가 이미 있습니다")
    grc=0; git -C "$CP_MAIN" ls-remote --exit-code --heads origin "$br" >/dev/null 2>&1 || grc=$?
    [[ "$grc" -eq 0 ]] && errs+=("원격에 브랜치 $br 가 이미 있습니다")
    [[ "$grc" -eq 0 || "$grc" -eq 2 ]] || errs+=("원격 브랜치 확인(git ls-remote)에 실패했습니다(rc=$grc)")
    [[ ! -e "$wt" ]] || errs+=("worktree 자리가 비어 있지 않습니다: $wt")
  done
  if [[ ${#errs[@]} -gt 0 ]]; then
    cp_err "시작하지 않았습니다(아무것도 만들지 않음):"
    for v in "${errs[@]}"; do printf '  - %s\n' "$v" >&2; done
    exit 1
  fi

  # ---- 만들기
  mkdir -p "$CP_STATE/rounds" "$CP_STATE/measure" "$CP_STATE/mutate" || { cp_err "상태 폴더를 만들지 못했습니다: $CP_STATE"; exit 1; }
  cp "$task" "$CP_STATE/task.md" || { cp_err "작업 파일을 옮기지 못했습니다"; exit 1; }
  : > "$CP_STATE/streams.tsv"
  cp_meta_set name "$CP_NAME"; cp_meta_set default-branch "$def"; cp_meta_set base-commit "$base"
  cp_meta_set host "$CP_HOST"; cp_meta_set repo "$CP_REPO"; cp_meta_set cmd "$cmd"; cp_meta_set setup "$setup"
  cp_meta_set pass-regex "$pass"; cp_meta_set scope "$scope"; cp_meta_set ais "${ais[*]}"; cp_meta_set created-at "$(date '+%Y-%m-%d %H:%M')"
  local m e mf out tab handoff agent
  for ai in "${ais[@]}"; do
    slug="$CP_NAME-$ai"; br="exp/$slug"; wt="$CP_WTROOT/$slug"
    if ! git -C "$CP_MAIN" worktree add -q -b "$br" "$wt" "$base" >/dev/null 2>&1; then
      cp_err "$ai 줄기의 worktree 를 만들지 못해 멈춥니다: $wt — 이미 만든 줄기는 지우지 않았습니다"
      cmd_status_print; exit 1
    fi
    cp_handoff_write "$ai" "$slug" "$br" "$wt" "$def" || { cp_err "$ai 줄기의 인계 파일을 쓰지 못했습니다"; exit 1; }
    m=""; e=""
    if ! m="$(cp_opt_lookup "$ai" "$models")" || ! e="$(cp_opt_lookup "$ai" "$efforts")"; then
      case "$ai" in
        claude) session_launch_selection 2>/dev/null ;;
        codex) session_launch_selection --agent codex 2>/dev/null || session_launch_selection 2>/dev/null ;;
        *) SL_MODEL=""; SL_EFFORT="" ;;
      esac
      m="$(cp_opt_lookup "$ai" "$models")" || m="$SL_MODEL"
      e="$(cp_opt_lookup "$ai" "$efforts")" || e="$SL_EFFORT"
    fi
    agent="$(session_agent_name "$slug")"
    mf="$(mktemp "${TMPDIR:-/tmp}/rd-compete-meta.XXXXXX")" || { cp_err "임시 파일을 만들지 못했습니다"; exit 1; }
    printf 'compete: %s 줄기를 띄웁니다 — 탭 %s, 모델 %s, effort %s\n' "$ai" "$slug" "${m:-CLI 기본값}" "${e:-CLI 기본값}" >&2
    out="$(cd "$CP_MAIN" && RD_LAUNCH_META_FILE="$mf" RD_LAUNCH_RESUME_CMD="$CP_SELF resend $CP_NAME $ai" \
      session_launch "$wt" "$slug" "$CP_STATE/task.md" "$m" herdr "$e" "$ai")" || out="failed"
    tab="$(sed -n 's/^launch-tab=//p' "$mf" | head -1)"
    handoff="$(sed -n 's/^launch-handoff=//p' "$mf" | tail -1)"
    rm -f "$mf"
    if [[ -z "$handoff" ]]; then if [[ "$out" == ok ]]; then handoff=sent; else handoff=unsent; fi; fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$ai" "$slug" "$br" "$wt" "$agent" "$(cp_dash "$m")" "$(cp_dash "$e")" \
      "$(cp_dash "$out")" "$(cp_dash "$handoff")" "$(cp_dash "$tab")" >> "$CP_STATE/streams.tsv"
  done
  cmd_status_print
  printf '\n상태 폴더: %s\n' "$CP_STATE"
  awk -F'\t' '$9 != "sent" { print $1 }' "$CP_STATE/streams.tsv" | while IFS= read -r ai; do
    printf '인계를 보내지 못한 줄기: %s — 그 탭에서 확인 창을 승인한 뒤 %s resend %s %s\n' "$ai" "$CP_SELF" "$CP_NAME" "$ai"
  done
}

# ---- status·wait -------------------------------------------------------------------------

cmd_status_print() {  # 상태 표(stdout). herdr 조회가 실패하면 상태 칸은 「조회 실패」.
  local snap ok=1 ai slug br wt agent m e launch handoff tab st head pr
  snap="$(mktemp "${TMPDIR:-/tmp}/rd-compete-snap.XXXXXX")" || { cp_err "임시 파일을 만들지 못했습니다"; return 1; }
  cp_agents_snapshot "$snap" || ok=0
  printf '| AI | 탭 | 모델 | herdr 상태 | 인계 | 브랜치 끝 | PR |\n| --- | --- | --- | --- | --- | --- | --- |\n'
  while IFS=$'\t' read -r ai slug br wt agent m e launch handoff tab; do
    [[ -n "$ai" ]] || continue
    if [[ "$ok" -eq 1 ]]; then st="$(cp_status_of "$snap" "$agent")"; else st="조회 실패"; fi
    head="$(git -C "$CP_MAIN" rev-parse --short "refs/heads/$br" 2>/dev/null)" || head="-"
    pr="-"
    if command -v gh >/dev/null 2>&1 && [[ -n "${CP_HOST:-}" ]]; then
      pr="$(cp_gh pr list --repo "$CP_REPO" --head "$br" --state all --json url,state --jq '.[0] | select(.) | .url + " (" + .state + ")"' 2>/dev/null)" || pr="조회 실패"
      [[ -n "$pr" ]] || pr="-"
    fi
    printf '| %s | %s | %s | %s | %s | %s | %s |\n' "$ai" "$slug" "$m" "$st" "$handoff" "$head" "$pr"
  done < "$CP_STATE/streams.tsv"
  rm -f "$snap"
}

cmd_status() { cp_init "$1"; cp_need_state; cmd_status_print; }

cmd_wait() {
  local name="${1:-}"; [[ -n "$name" ]] || { cp_usage; exit 2; }
  shift
  local interval="${RD_COMPETE_WAIT_POLL:-15}" max=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --interval) interval="${2:-}"; shift 2 ;;
      --max) max="${2:-}"; shift 2 ;;
      *) cp_err "알 수 없는 인자: $1"; exit 2 ;;
    esac
  done
  [[ "$interval" =~ ^[0-9]+$ && "$max" =~ ^[0-9]+$ ]] || { cp_err "--interval·--max 는 초 단위 정수입니다"; exit 2; }
  cp_init "$name"; cp_need_state
  local start=$SECONDS prev="" cur ai slug br wt agent rest st all blocked gone warned=""
  CP_SNAP="$(mktemp "${TMPDIR:-/tmp}/rd-compete-snap.XXXXXX")" || { cp_err "임시 파일을 만들지 못했습니다"; exit 1; }
  trap 'rm -f "$CP_SNAP"' EXIT
  local snap="$CP_SNAP"
  while :; do
    if cp_agents_snapshot "$snap"; then
      cur=""; all=1; blocked=""; gone=""
      while IFS=$'\t' read -r ai slug br wt agent rest; do
        [[ -n "$ai" ]] || continue
        st="$(cp_status_of "$snap" "$agent")"
        cur="$cur$ai=$st "
        case "$st" in
          idle|done) ;;
          blocked) blocked="$blocked $ai"; all=0 ;;
          gone) gone="$gone $ai"; all=0 ;;
          *) all=0 ;;
        esac
      done < "$CP_STATE/streams.tsv"
      if [[ "$cur" != "$prev" ]]; then
        for st in $cur; do case " $prev " in *" $st "*) ;; *) printf 'STREAM %s %s\n' "${st%%=*}" "${st#*=}" ;; esac; done
        prev="$cur"
      fi
      if [[ -n "$blocked" ]]; then printf '확인 창을 기다리는 줄기:%s — 그 탭에서 사용자가 답합니다\n' "$blocked"; exit 3; fi
      if [[ -n "$gone" ]]; then printf 'herdr 목록에 없는 줄기:%s\n' "$gone"; exit 4; fi
      if [[ "$all" -eq 1 ]]; then printf '모든 줄기가 쉬고 있습니다 — 화면을 읽어 끝났는지 확인하십시오(herdr agent read <에이전트> --source recent-unwrapped)\n'; exit 0; fi
    elif [[ -z "$warned" ]]; then
      cp_err "herdr agent list 조회에 실패했습니다 — 다시 봅니다"; warned=1
    fi
    if (( max > 0 && SECONDS - start >= max )); then cp_err "${max}초 안에 끝나지 않았습니다"; exit 5; fi
    sleep "$interval"
  done
}

# ---- send·resend --------------------------------------------------------------------------

cmd_send() {
  local name="${1:-}" file="${2:-}"; [[ -n "$name" && -n "$file" ]] || { cp_usage; exit 2; }
  shift 2
  local to=""
  while [[ $# -gt 0 ]]; do
    case "$1" in --to) to="${2:-}"; shift 2 ;; *) cp_err "알 수 없는 인자: $1"; exit 2 ;; esac
  done
  cp_init "$name"; cp_need_state
  local abs dir sroot
  [[ -f "$file" ]] || { cp_err "지시 파일이 없습니다: $file"; exit 2; }
  dir="$(cd "$(dirname "$file")" && pwd -P)" || exit 2
  abs="$dir/$(basename "$file")"
  sroot="$(cd "$CP_STATE" && pwd -P)"
  [[ "$abs" == "$sroot"/* ]] || { cp_err "지시 파일은 상태 폴더 안에 두십시오($CP_STATE/rounds/): $abs"; exit 2; }
  local snap rc=0 ai slug br wt agent rest st msg psecs prc out
  snap="$(mktemp "${TMPDIR:-/tmp}/rd-compete-snap.XXXXXX")" || { cp_err "임시 파일을 만들지 못했습니다"; exit 1; }
  if ! cp_agents_snapshot "$snap"; then rm -f "$snap"; cp_err "herdr agent list 조회에 실패해 보내지 않았습니다"; exit 1; fi
  msg="진행 세션의 지시입니다. $abs 를 읽고 그대로 진행해 주십시오."
  psecs="${RD_COMPETE_PROMPT_TIMEOUT:-15}"
  while IFS=$'\t' read -r ai slug br wt agent rest; do
    [[ -n "$ai" ]] || continue
    if [[ -n "$to" ]]; then case ",$to," in *",$ai,"*) ;; *) continue ;; esac; fi
    st="$(cp_status_of "$snap" "$agent")"
    case "$st" in
      idle|done)
        out="$(mktemp "${TMPDIR:-/tmp}/rd-compete-prompt.XXXXXX")" || { cp_err "임시 파일을 만들지 못했습니다"; rc=1; continue; }
        prc=0
        _session_launch_run_with_timeout "$((psecs + 5))" "$out" herdr agent prompt "$agent" "$msg" \
          --wait --until working --until blocked --timeout "$((psecs * 1000))" || prc=$?
        rm -f "$out"
        if [[ "$prc" -eq 0 ]]; then printf '%s: 보냄\n' "$ai"; else printf '%s: 보냈는지 확인하지 못함(rc=%s) — %s 탭 화면을 확인하십시오\n' "$ai" "$prc" "$slug"; rc=1; fi ;;
      blocked) printf '%s: 확인 창을 기다리는 중(blocked) — 보내지 않음\n' "$ai"; rc=1 ;;
      working) printf '%s: 작업 중 — 보내지 않음(끝난 뒤 다시 보내십시오)\n' "$ai"; rc=1 ;;
      *) printf '%s: 상태가 %s — 보내지 않음\n' "$ai" "$st"; rc=1 ;;
    esac
  done < "$CP_STATE/streams.tsv"
  rm -f "$snap"
  exit "$rc"
}

cmd_resend() {
  local name="${1:-}" ai="${2:-}"; [[ -n "$name" && -n "$ai" ]] || { cp_usage; exit 2; }
  cp_init "$name"; cp_need_state
  local slug wt h mode rc=0
  slug="$(cp_stream_get "$ai" 2)"; [[ -n "$slug" ]] || { cp_err "'$ai' 줄기가 없습니다"; exit 2; }
  wt="$(cp_stream_get "$ai" 4)"; h="$(cp_stream_get "$ai" 9)"
  if [[ "$h" == unsent ]]; then mode=send; else mode=recheck; fi
  RD_LAUNCH_RESUME_CMD="$CP_SELF resend $CP_NAME $ai" session_handoff_deliver "$slug" "$wt" "$CP_STATE/task.md" herdr "$mode" "$ai" || rc=$?
  cp_stream_set "$ai" 9 "${SL_DELIVER_HANDOFF:-uncertain}"
  printf '%s: 인계 %s (%s)\n' "$ai" "${SL_DELIVER_HANDOFF:-uncertain}" "$mode"
  exit "$rc"
}

# ---- measure ------------------------------------------------------------------------------

cmd_measure() {
  local name="${1:-}"; [[ -n "$name" ]] || { cp_usage; exit 2; }
  shift
  local targets="" label=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --targets) targets="${2:-}"; shift 2 ;;
      --label) label="${2:-}"; shift 2 ;;
      *) cp_err "알 수 없는 인자: $1"; exit 2 ;;
    esac
  done
  cp_init "$name"; cp_need_state
  local cmd setup pass
  cmd="$(cp_meta_get cmd)"; setup="$(cp_meta_get setup)"; pass="$(cp_meta_get pass-regex)"
  if [[ -z "$cmd" ]]; then printf '측정 생략 — 비교 명령 없음\n'; exit 0; fi
  if [[ -z "$targets" ]]; then
    targets="base,$(cp_stream_ais | paste -sd, -)"
    git -C "$CP_MAIN" show-ref --verify --quiet "refs/heads/exp/$CP_NAME-merged" && targets="$targets,merged"
  fi
  [[ -n "$label" ]] || label="$(date '+%Y%m%d-%H%M%S')"
  [[ "$label" =~ ^[A-Za-z0-9._-]+$ ]] || { cp_err "--label 은 영숫자·. _ - 로 적으십시오"; exit 2; }
  local dir="$CP_STATE/measure/$label" t commit wt lf sf rc s0 s1 secs ld pf all=0 trc
  local -a _cp_t=()
  mkdir -p "$dir" || exit 1
  trap cp_cleanup EXIT
  cp_lock_acquire || exit 5
  printf '대상\t커밋\t초\t종료 코드\t통과\tload 평균\tload 최대\t로그\n' > "$dir/summary.tsv"
  IFS=',' read -r -a _cp_t <<< "$targets"
  for t in ${_cp_t[@]+"${_cp_t[@]}"}; do
    [[ -n "$t" ]] || continue
    lf="$dir/$t.log"; sf="$dir/$t.load"
    if ! commit="$(cp_target_commit "$t")" || [[ -z "$commit" ]]; then
      printf '%s\t-\t-\t-\t커밋 없음\t-\t-\t-\n' "$t" >> "$dir/summary.tsv"; all=1; continue
    fi
    cp_wait_others "$cmd" || exit 5
    wt="$CP_WTROOT/$CP_NAME-measure"
    trc=0; cp_tmpwt_add "$wt" "$commit" || trc=$?
    [[ "$trc" -ne 2 ]] || exit 1
    if [[ "$trc" -ne 0 ]]; then
      printf '%s\t%s\t-\t-\t준비 실패\t-\t-\t-\n' "$t" "${commit:0:9}" >> "$dir/summary.tsv"; all=1; continue
    fi
    if [[ -n "$setup" ]] && ! (cd "$wt" && bash -c "$setup") > "$dir/$t.setup.log" 2>&1; then
      printf '%s\t%s\t-\t-\t준비 실패\t-\t-\t%s\n' "$t" "${commit:0:9}" "$dir/$t.setup.log" >> "$dir/summary.tsv"
      printf 'measure: %s 준비 실패 — %s\n' "$t" "$dir/$t.setup.log" >&2
      cp_tmpwt_remove; all=1; continue
    fi
    printf 'measure: %s(%s) 시작\n' "$t" "${commit:0:9}" >&2
    cp_sampler_start "$sf"
    s0=$(date +%s); rc=0
    (cd "$wt" && bash -c "$cmd") > "$lf" 2>&1 || rc=$?
    s1=$(date +%s); secs=$((s1 - s0))
    cp_sampler_stop
    ld="$(cp_load_stats "$sf")"
    if cp_passed "$rc" "$lf" "$pass"; then pf="통과"; else pf="실패"; all=1; fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$t" "${commit:0:9}" "$secs" "$rc" "$pf" "$ld" "$lf" >> "$dir/summary.tsv"
    printf 'measure: %s 끝 — %s초, 종료 코드 %s, %s\n' "$t" "$secs" "$rc" "$pf" >&2
    cp_tmpwt_remove
  done
  cp_lock_release
  { printf '같은 조건 측정 — 비교 명령: `%s`, 라벨 %s, 대상마다 차례로 실행\n\n' "$cmd" "$label"
    printf '| 대상 | 커밋 | 초 | 종료 코드 | 통과 | load 평균 | load 최대 |\n| --- | --- | ---: | ---: | --- | ---: | ---: |\n'
    awk -F'\t' 'NR > 1 { printf "| %s | %s | %s | %s | %s | %s | %s |\n", $1, $2, $3, $4, $5, $6, $7 }' "$dir/summary.tsv"
    [[ -z "$CP_PS_WARNED" ]] || printf '\n주의: 프로세스 목록(ps)을 읽지 못해 다른 테스트가 끝나기를 기다리지 않고 쟀습니다. 흔들림은 load 칸으로 보십시오.\n'
    printf '\n로그: %s\n' "$dir"
  } | tee "$dir/summary.md"
  exit "$all"
}

# ---- mutate -------------------------------------------------------------------------------

# cp_mut_run <대상> <커밋> <명령> <정규식> <건너뛸지(1/빈 값)> <로그 접두> → 결과(stdout)
cp_mut_run() {
  local t="$1" commit="$2" cmd="$3" pass="$4" skip="$5" lp="$6" setup wt rc trc=0
  setup="$(cp_meta_get setup)"
  cp_wait_others "$cmd" >&2 || return 5
  wt="$CP_WTROOT/$CP_NAME-mut-$CP_MUT_ID"
  cp_tmpwt_add "$wt" "$commit" || trc=$?
  [[ "$trc" -ne 2 ]] || return 2
  [[ "$trc" -eq 0 ]] || { printf '준비 실패'; return 0; }
  if [[ -n "$setup" ]] && ! (cd "$wt" && bash -c "$setup") > "$lp.setup.log" 2>&1; then
    cp_tmpwt_remove; printf '준비 실패'; return 0
  fi
  if [[ -z "$skip" ]]; then
    rc=0; (cd "$wt" && bash -c "$cmd") > "$lp.before.log" 2>&1 || rc=$?
    if ! cp_passed "$rc" "$lp.before.log" "$pass"; then cp_tmpwt_remove; printf '변이 전 실패'; return 0; fi
  fi
  if ! git -C "$wt" apply --check "$CP_MUT_PATCH" > "$lp.apply.log" 2>&1; then
    cp_tmpwt_remove; printf '적용 실패'; return 0
  fi
  git -C "$wt" apply "$CP_MUT_PATCH" >> "$lp.apply.log" 2>&1 || { cp_tmpwt_remove; printf '적용 실패'; return 0; }
  rc=0; (cd "$wt" && bash -c "$cmd") > "$lp.after.log" 2>&1 || rc=$?
  cp_tmpwt_remove
  if cp_passed "$rc" "$lp.after.log" "$pass"; then printf '샘'; else printf '잡힘'; fi
  [[ -z "$skip" ]] || printf ' (변이 전 실행 생략)'
  return 0
}

cmd_mutate() {
  local name="${1:-}"; [[ -n "$name" ]] || { cp_usage; exit 2; }
  shift
  local id="" target="" patch="" mcmd="" control="" skip=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --id) id="${2:-}"; shift 2 ;;
      --target) target="${2:-}"; shift 2 ;;
      --patch) patch="${2:-}"; shift 2 ;;
      --cmd) mcmd="${2:-}"; shift 2 ;;
      --control) control=1; shift ;;
      --skip-precheck) skip=1; shift ;;
      *) cp_err "알 수 없는 인자: $1"; exit 2 ;;
    esac
  done
  [[ "$id" =~ ^[A-Za-z0-9._-]+$ ]] || { cp_err "--id 는 영숫자·. _ - 로 적으십시오"; exit 2; }
  [[ -n "$target" ]] || { cp_err "--target 을 주십시오(base·<ai>·merged)"; exit 2; }
  [[ -n "$patch" && -f "$patch" ]] || { cp_err "--patch 로 변이 patch 파일을 주십시오"; exit 2; }
  cp_init "$name"; cp_need_state
  CP_MUT_ID="$id"
  CP_MUT_PATCH="$(cd "$(dirname "$patch")" && pwd -P)/$(basename "$patch")"
  local cmd pass commit bcommit dir res cres="-"
  # 통과 정규식은 비교 명령에 붙은 조건이라, 명령을 따로 주면 종료 코드만 봅니다.
  if [[ -n "$mcmd" ]]; then cmd="$mcmd"; pass=""; else cmd="$(cp_meta_get cmd)"; pass="$(cp_meta_get pass-regex)"; fi
  [[ -n "$cmd" ]] || { cp_err "명령이 없습니다 — --cmd 로 변이를 확인할 명령을 주십시오"; exit 2; }
  commit="$(cp_target_commit "$target")" || commit=""
  [[ -n "$commit" ]] || { cp_err "대상 '$target' 의 커밋을 찾지 못했습니다"; exit 2; }
  dir="$CP_STATE/mutate/$id"; mkdir -p "$dir" || exit 1
  trap cp_cleanup EXIT
  cp_lock_acquire || exit 5
  local mrc=0
  res="$(cp_mut_run "$target" "$commit" "$cmd" "$pass" "$skip" "$dir/$target")" || mrc=$?
  if [[ "$mrc" -eq 5 ]]; then exit 5; elif [[ "$mrc" -ne 0 ]]; then exit 1; fi
  if [[ -n "$control" ]]; then
    bcommit="$(cp_meta_get base-commit)"
    cres="$(cp_mut_run base "$bcommit" "$cmd" "$pass" "$skip" "$dir/base")" || mrc=$?
    if [[ "$mrc" -eq 5 ]]; then exit 5; elif [[ "$mrc" -ne 0 ]]; then exit 1; fi
  fi
  cp_lock_release
  [[ -f "$CP_STATE/mutate/summary.tsv" ]] || printf 'id\t대상\t커밋\t결과\t기준 대조\tpatch\t로그\n' > "$CP_STATE/mutate/summary.tsv"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$target" "${commit:0:9}" "$res" "$cres" "$CP_MUT_PATCH" "$dir" >> "$CP_STATE/mutate/summary.tsv"
  printf '변이 %s — %s(%s): %s / 기준 대조: %s\n' "$id" "$target" "${commit:0:9}" "$res" "$cres"
}

# ---- merged·close -------------------------------------------------------------------------

cmd_merged() {
  local name="${1:-}"; [[ -n "$name" ]] || { cp_usage; exit 2; }
  shift
  local from=""
  while [[ $# -gt 0 ]]; do case "$1" in --from) from="${2:-}"; shift 2 ;; *) cp_err "알 수 없는 인자: $1"; exit 2 ;; esac; done
  cp_init "$name"; cp_need_state
  local sbr="" br="exp/$CP_NAME-merged" wt="$CP_WTROOT/$CP_NAME-merged" grc=0
  [[ -n "$from" ]] && sbr="$(cp_stream_get "$from" 3)"
  [[ -n "$sbr" ]] || { cp_err "--from 으로 줄기 AI 를 주십시오(받은 값: ${from:-없음})"; exit 2; }
  if git -C "$CP_MAIN" show-ref --verify --quiet "refs/heads/$br"; then cp_err "브랜치 $br 가 이미 있습니다"; exit 1; fi
  git -C "$CP_MAIN" ls-remote --exit-code --heads origin "$br" >/dev/null 2>&1 || grc=$?
  [[ "$grc" -eq 2 ]] || { cp_err "원격에 $br 가 이미 있거나 확인하지 못했습니다(rc=$grc)"; exit 1; }
  [[ ! -e "$wt" ]] || { cp_err "worktree 자리가 비어 있지 않습니다: $wt"; exit 1; }
  git -C "$CP_MAIN" worktree add -q -b "$br" "$wt" "refs/heads/$sbr" >/dev/null 2>&1 || { cp_err "도출안 worktree 를 만들지 못했습니다: $wt"; exit 1; }
  cp_meta_set merged-from "$from"; cp_meta_set merged-branch "$br"; cp_meta_set merged-worktree "$wt"
  printf '도출안 작업 대상 — worktree %s, 브랜치 %s (%s 줄기 브랜치 끝에서 만듦)\n' "$wt" "$br" "$from"
}

cmd_close() {
  cp_init "$1"; cp_need_state
  local snap ok=1 rc=0 ai slug br wt agent m e launch handoff tab st
  snap="$(mktemp "${TMPDIR:-/tmp}/rd-compete-snap.XXXXXX")" || { cp_err "임시 파일을 만들지 못했습니다"; exit 1; }
  cp_agents_snapshot "$snap" || ok=0
  while IFS=$'\t' read -r ai slug br wt agent m e launch handoff tab; do
    [[ -n "$ai" ]] || continue
    st="$(cp_status_of "$snap" "$agent")"
    if [[ "$ok" -ne 1 ]]; then printf '%s: herdr 조회 실패 — 닫지 않음\n' "$ai"; rc=1
    elif [[ "$tab" == - ]]; then printf '%s: 탭 id 를 모름 — 닫지 않음\n' "$ai"; rc=1
    elif [[ "$st" != idle && "$st" != done ]]; then printf '%s: %s — 닫지 않음\n' "$ai" "$st"; rc=1
    elif [[ -n "$(git -C "$wt" status --porcelain 2>/dev/null)" ]]; then printf '%s: worktree 에 미커밋 변경이 있음 — 닫지 않음\n' "$ai"; rc=1
    elif herdr tab close "$tab" >/dev/null 2>&1; then printf '%s: 탭을 닫음\n' "$ai"
    else printf '%s: 탭 닫기 실패\n' "$ai"; rc=1; fi
  done < "$CP_STATE/streams.tsv"
  rm -f "$snap"
  printf '\n남은 worktree·브랜치(지우지 않았습니다):\n'
  awk -F'\t' '{ printf "- %s (%s)\n", $4, $3 }' "$CP_STATE/streams.tsv"
  [[ -z "$(cp_meta_get merged-worktree)" ]] || printf -- '- %s (%s)\n' "$(cp_meta_get merged-worktree)" "$(cp_meta_get merged-branch)"
  exit "$rc"
}

# ---- 진입 ---------------------------------------------------------------------------------

[[ $# -ge 1 ]] || { cp_usage; exit 2; }
_cp_cmd="$1"; shift
case "$_cp_cmd" in
  start) cmd_start "$@" ;;
  status) [[ $# -ge 1 ]] || { cp_usage; exit 2; }; cmd_status "$@" ;;
  wait) cmd_wait "$@" ;;
  send) cmd_send "$@" ;;
  resend) cmd_resend "$@" ;;
  measure) cmd_measure "$@" ;;
  mutate) cmd_mutate "$@" ;;
  merged) cmd_merged "$@" ;;
  close) [[ $# -ge 1 ]] || { cp_usage; exit 2; }; cmd_close "$@" ;;
  -h|--help|help) cp_usage; exit 0 ;;
  *) cp_err "알 수 없는 명령: $_cp_cmd"; cp_usage; exit 2 ;;
esac
