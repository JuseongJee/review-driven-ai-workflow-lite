#!/usr/bin/env bash
# publish_queue.sh — 발행 요청 큐 (rd publish).
#   promote 가 띄운 작업 세션이 파일 큐로 발행 허가를 받아 한 번에 하나씩 발행한다.
#   큐 위치: <git-common-dir>/rd-workflow/publish-queue/ (추적하지 않음)
#     <slug>.req  요청 파일(key=value 줄)   ACTIVE  허가 슬롯(slug 한 줄)   .lock/  큐 락(mkdir)
#     done/       끝난 요청의 보관본(<slug>/<번호>.req) — 지우지 않는다(잘못된 발행을 나중에 조사할 수 있게 남긴다).
#                 끝난(done) 요청은 감시가 알릴 수 있게 끝난 뒤 한 시간 큐 폴더에 두고, 그 뒤 옮겨 큐를 훑는 반복문에서 뺀다.
#     WATCH       호출 세션 감시의 생존 표시(who·at 줄. 감시가 도는 동안 갱신)
#   이 스크립트는 herdr agent prompt · herdr pane send-text · hc send 를 부르지 않는다.
#   Spec: rd-workflow-workspace/specs/changes/2026-11-04-0917-publish-queue-tab-close-change-spec.md
#
# 종료 코드: 0 성공, 1 거부, 2 사용 오류, 3 판정 불가, 4 대기 시간 초과,
#           5 호출 세션의 감시 없음(wait — 요청은 큐에 그대로), 10 사용자 승인 대상, 11 호출 세션 소실,
#           12 묻지 않고 발행(publish_approval=auto — 다음 행동은 archive.sh --auto-publish)
#
# scan·scan-commit 종료 코드: scan 0 남은 일 있음 / 3 없음 / 1 상태 판정 불가 / 6 묶음 폴더 쓰기 실패, scan-commit 0 / 1
#   큐 폴더의 watchd-since·watchd-seen: 공유 감시 데몬이 보관본을 전달하는 기준 시각과 전달·제외한 보관본 목록(scan·scan-commit)
#   큐 폴더의 tidy-due: 데몬이 성공을 전달했고 호출 세션이 아직 rd publish tidy 를 부르지 않은 작업(scan·scan-commit)
#   큐 폴더의 tidy-called: 작업마다 탭 정리를 마지막으로 부른 시각(tidy·watch 가 쓰고 scan·scan-commit 이 읽음)
# 환경 변수: RD_WATCHD_DISABLE(1 이면 request·cancel·approve·run 뒤 감시 데몬 찌르기 생략), RD_PQ_POLL(폴링 간격 초, 기본 2), RD_PQ_LOCK_TRIES(락 재시도 횟수, 기본 50),
#           RD_PQ_CALLER_CHECK(wait 의 호출 세션 생존 확인 간격 초, 기본 60),
#           RD_PQ_WATCH_STALE(감시 생존 표시가 낡았다고 보는 초, 기본 300),
#           RD_PQ_TIDY_REMIND(데몬이 성공을 전달한 뒤 탭 정리를 다시 알리기까지의 초, 기본 300)
#
# bash 3.2 호환: 연관 배열·${var,,}·BASHPID 를 쓰지 않는다.

# Ctrl-C 를 받으면 다음 단계로 가지 않고 INT 로 끝낸다(이유는 archive.sh 의 같은 trap). trap 은 파일 끝에서 직접 실행할 때만 건다.
#   run 은 요청을 running 으로 바꾼 때부터 결과를 큐에 적을 때까지 곧바로 끝나지 않는다. 받은 INT 를 세어 두고(_PQ_INT) 큐를 정리한 뒤 끝낸다.
#   run 이 띄운 발행은 별도 프로세스 그룹(_PQ_RUN_PG)이라 터미널의 INT 가 닿지 않으므로 그 그룹에 넘긴다.
_PQ_RUN_PG=""; _PQ_INT=0
_pq_die_int() {
  trap - INT
  # 큐 락을 쥔 채 끝나지 않는다. 락을 쥔 도중이면 어디까지 됐는지 볼 방법도 알린다.
  pq_unlock 2>/dev/null && printf 'rd publish: 명령이 중간에 멈췄습니다 — 요청 상태는 rd publish status 로 확인하십시오\n' >&2
  kill -INT $$
}
_pq_on_int() {
  [[ -n "$_PQ_RUN_PG" ]] || _pq_die_int
  _PQ_INT=$((_PQ_INT + 1))
  # `-` 는 넘길 그룹이 없는 구간(발행을 띄우기 전, 끝난 뒤 결과 기록)이다. 표시만 남긴다 — 끝난 그룹 번호는 남의 것일 수 있다.
  [[ "$_PQ_RUN_PG" == - ]] || kill -INT -- "-$_PQ_RUN_PG" 2>/dev/null
  return 0
}
# _pq_shield <명령…> — 큐 기록과 발행 증거 조회를 INT 가 끊지 못하는 하위 셸에서 돌린다. 터미널의 INT 는 자식(awk·mv·git)에게도 가므로,
#   부모만 견디면 요청 파일이 깨지거나 끝난 발행을 실패로 적는다. 부모는 하위 셸이 끝난 뒤 INT 를 센다.
#   하위 셸이 INT 를 무시하기 전에 끊기면(rc 130, 아직 아무것도 하지 않음) 다시 돌린다.
_pq_shield() {
  local n rc
  while :; do
    n="$_PQ_INT"; rc=0
    ( trap '' INT; "$@" ) || rc=$?
    [[ "$rc" -eq 130 && "$_PQ_INT" -gt "$n" ]] || return "$rc"
  done
}

# _pq_commit <slug> <set|clear|keep> <k=v…> — 큐 락을 쥔 채 요청 상태와 허가 슬롯을 함께 바꾸고 락을 푼다. clear 는 슬롯이 그 slug 의 것일 때만 푼다.
#   둘 사이에서 끊기면 「허가됨인데 슬롯 없음」·「취소됨인데 슬롯을 쥠」 으로 남아 다음 발행이 막힌다. 그래서 쓰는 동안 받은 INT 는 세어만 두고,
#   부른 명령이 결과를 알리고 돌아온 뒤 파일 끝에서 INT 로 끝낸다. 이 함수를 부른 명령은 곧 끝나야 한다(기다리는 반복문 안에서 쓰지 않는다).
_pq_commit() { _PQ_RUN_PG=-; _pq_shield _pq_commit_in "$@"; }
_pq_commit_in() {
  local slug="$1" slot="$2"
  shift 2
  pq_set "$slug" "$@"
  case "$slot" in
    set) pq_slot_set "$slug" ;;
    clear) [[ "$(pq_slot_get)" != "$slug" ]] || pq_slot_clear ;;
  esac
  pq_unlock
}

_PQ_SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_root="${project_root:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
export project_root
source "$_PQ_SELF_DIR/_lifecycle_common.sh"
source "$_PQ_SELF_DIR/_tasks_index.sh"
source "$_PQ_SELF_DIR/session_launch.sh"
source "$_PQ_SELF_DIR/_merge_precheck.sh"
source "$_PQ_SELF_DIR/_dup_guard.sh"
[[ -f "$_PQ_SELF_DIR/../_rd_core_common.sh" ]] && source "$_PQ_SELF_DIR/../_rd_core_common.sh"
RD_PUBLISH_ACTION_ABI=1

# 큐 상태 값 (허용 목록). 이 밖의 값은 손상으로 본다.
PQ_STATES="requested user-approval granted running partial done failed cancelled"

# ---------------------------------------------------------------- 설정 (D1)

# 승인 주체 판정. stdout: caller | user | auto. 허용 밖 값·파싱 실패는 user + stderr 경고.
#   판정은 _lifecycle_common.sh 의 rd_publish_approval_mode 한 곳이 한다. 여기는 승인 진입점이므로 --approval 로
#   부른다 — 작업 쪽 auto 는 발행 대상 기본 브랜치의 공개된 끝(origin/<기본 브랜치>)도 auto 일 때만 auto 다.
#   --fetch: 공개된 끝을 추적 ref 가 아니라 이번에 받은 원격 끝으로 읽는다. 큐 허가 뒤의 archive.sh 는 승인 모드를
#   다시 보지 않으므로, 소유자가 원격에서 auto 를 끈 것을 여기서 놓치면 그 요청이 큐로 들어간다. 원격을 확인하지
#   못하면 user(사용자 승인)다. 작업 쪽이 auto 가 아니면 fetch 하지 않는다.
pq_approval_mode() {
  rd_publish_approval_mode "${project_root:-$PWD}" --approval --fetch
}

# ---------------------------------------------------------------- 저장소 · 락 (D3)

# 큐 디렉터리 절대 경로 (없으면 만든다).
#   _pq_dir_fill 은 그 경로를 현재 셸의 _PQ_DIR_VAL 에 채운다. 공유 위치는 _tasks_shared_dir_fill 의 캐시를 쓰고 폴더가
#   없을 때만 mkdir 하므로, 서브셸도 외부 프로세스도 만들지 않는다 — 요청 파일마다 부르는 경로(pq_get·_pq_state_of)라서다.
#   큐는 대상별이다(goal-loop spec D4): 목표 루프 문맥이면 publish-queue-goal/<이름>, 아니면 publish-queue. 폴더 이름은
#   source 시점에 한 번 판정해 둔다(_PQ_SUBDIR_VAL). 그때 판정하지 못했으면(대상 기록은 있는데 루프 기록이 없음) 쓸 때
#   다시 판정해 사유를 내고 실패한다 — 저장소 기본 브랜치의 큐로 넘어가지 않는다.
_PQ_DIR_VAL=""
_PQ_SUBDIR_VAL="$(rd_publish_queue_subdir "${project_root:-$PWD}" 2>/dev/null)" || _PQ_SUBDIR_VAL=""
_pq_dir_fill() {
  _tasks_shared_dir_fill || { _PQ_DIR_VAL=""; return 1; }
  if [[ -z "$_PQ_SUBDIR_VAL" ]]; then
    _PQ_SUBDIR_VAL="$(rd_publish_queue_subdir "${project_root:-$PWD}")" || { _PQ_SUBDIR_VAL=""; _PQ_DIR_VAL=""; return 1; }
  fi
  _PQ_DIR_VAL="$_TASKS_SD_VAL/$_PQ_SUBDIR_VAL"
  [[ -d "$_PQ_DIR_VAL" ]] || mkdir -p "$_PQ_DIR_VAL" || { _PQ_DIR_VAL=""; return 1; }
}
pq_dir() {
  _pq_dir_fill || return 1
  printf '%s\n' "$_PQ_DIR_VAL"
}

_pq_pid_alive() {
  local p="$1"
  case "$p" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$p" 2>/dev/null
}

# 경로의 mtime 이 <초> 보다 오래됐는지. GNU stat(-c) → BSD stat(-f) 순으로 시도한다.
_pq_older_than() {  # <path> <sec>
  local m now
  m="$(stat -c %Y "$1" 2>/dev/null)" || m="$(stat -f %m "$1" 2>/dev/null)" || return 1
  case "$m" in ''|*[!0-9]*) return 1 ;; esac
  now="$(date +%s)"
  (( now - m > $2 ))
}

# 낡은 락 회수. 호출부가 읽은 pid(<expected>, 빈 값이면 pid 파일 없음)를 회수 가드 안에서 다시 읽어
# 여전히 같은 죽은 pid(또는 10초 넘게 pid 가 없는 락)일 때만 지운다. rc 0 회수 / 1 회수하지 않음.
# 회수 가드 `.lock.reclaim` 이 회수를 직렬화하므로, 그 사이 다른 프로세스가 새로 잡은 락을 빼앗지 않는다.
# 가드가 남은 경우(보유자 사망)는 가드 안 pid 가 죽었거나 pid 없이 10초가 지났을 때 치우고 다음 시도에 맡긴다.
_pq_lock_reclaim() {  # <queue-dir> <expected-pid>
  local d="$1" expect="$2" lock guard cur gpid
  lock="$d/.lock"; guard="$d/.lock.reclaim"
  if ! mkdir "$guard" 2>/dev/null; then
    gpid=""
    [[ -f "$guard/pid" ]] && gpid="$(cat "$guard/pid" 2>/dev/null)"
    if [[ -n "$gpid" ]]; then
      _pq_pid_alive "$gpid" || rm -rf "$guard"
    elif _pq_older_than "$guard" 10; then
      rm -rf "$guard"
    fi
    return 1
  fi
  printf '%s\n' "$$" >"$guard/pid"
  cur=""
  [[ -f "$lock/pid" ]] && cur="$(cat "$lock/pid" 2>/dev/null)"
  if [[ -d "$lock" && "$cur" == "$expect" ]]; then
    if [[ -n "$cur" ]]; then
      if ! _pq_pid_alive "$cur"; then rm -rf "$lock"; rm -rf "$guard"; return 0; fi
    elif _pq_older_than "$lock" 10; then
      rm -rf "$lock"; rm -rf "$guard"; return 0
    fi
  fi
  rm -rf "$guard"
  return 1
}

# 큐 락 획득. rc 0 획득, 1 실패. 점유 pid 가 죽었으면 회수한다(_pq_lock_reclaim).
pq_lock() {
  local d lock tries="${RD_PQ_LOCK_TRIES:-50}" n=0 pid
  case "$tries" in ''|*[!0-9]*) tries=50 ;; esac
  d="$(pq_dir)" || return 1
  lock="$d/.lock"
  while :; do
    # 폴더를 만들고 pid 를 적는 사이에 INT 로 끊기면 주인 없는 락이 남는다 — 그 사이는 INT 를 무시하는 하위 셸에서 한다.
    if ( trap '' INT; mkdir "$lock" 2>/dev/null || exit 1; printf '%s\n' "$$" >"$lock/pid"; exit 0 ); then return 0; fi
    pid=""
    [[ -f "$lock/pid" ]] && pid="$(cat "$lock/pid" 2>/dev/null)"
    if [[ -z "$pid" ]] || ! _pq_pid_alive "$pid"; then
      ( trap '' INT; _pq_lock_reclaim "$d" "$pid" ) && continue
    fi
    n=$((n+1))
    (( n >= tries )) && return 1
    sleep 0.2
  done
}

# 큐 락 해제. 내 pid 의 락만 지운다.
pq_unlock() {
  local d lock
  d="$(pq_dir)" || return 1
  lock="$d/.lock"
  if [[ -f "$lock/pid" && "$(cat "$lock/pid" 2>/dev/null)" == "$$" ]]; then
    rm -rf "$lock"
    return 0
  fi
  return 1
}

_pq_slug_ok() {
  case "$1" in ''|.*|*[!A-Za-z0-9._-]*) return 1 ;; esac
  return 0
}

_pq_req_path() { _pq_dir_fill || return 1; printf '%s/%s.req\n' "$_PQ_DIR_VAL" "$1"; }

# 읽을 요청 파일 경로를 _PQ_REQ_FILE 에 채운다. 큐 폴더에 없으면 보관본(done/<slug>/ 의 가장 최근 파일)을 찾는다.
#   보관한 끝난 요청도 status <slug>·run·wait·cancel 이 지금처럼 「성공」 으로 읽게 하려는 것이다(「요청 없음 —
#   먼저 request」 로 읽으면 이미 끝난 발행을 다시 요청하게 된다). 모두 없으면 rc 1.
_pq_req_file() {  # <slug>
  local a
  _pq_dir_fill || return 1
  _PQ_REQ_FILE="$_PQ_DIR_VAL/$1.req"
  # 이 변경 전 코드의 감시가 남긴 조각(_pq_is_stray)은 요청이 아니다 — 보관본을 읽는다(다음 정리가 조각을 옮긴다).
  if [[ -f "$_PQ_REQ_FILE" ]]; then
    _pq_file_fields "$_PQ_REQ_FILE" && _pq_is_stray "$1" || return 0
  fi
  # 보관본 이름은 보관한 순서의 번호라 글롭 순서의 마지막이 가장 최근이다(_pq_archive_file).
  _PQ_REQ_FILE=""
  for a in "$_PQ_DIR_VAL/done/$1"/*.req; do [[ -f "$a" ]] && _PQ_REQ_FILE="$a"; done
  [[ -n "$_PQ_REQ_FILE" ]]
}

# 요청 파일의 키 값. 파일 없음 rc 1.
pq_get() {
  _pq_req_file "$1" || return 1
  awk -v k="$2" 'index($0, k "=") == 1 { sub(/^[^=]*=/, ""); print; exit }' "$_PQ_REQ_FILE"
}

# 요청 파일에 k=v 를 키 단위로 병합한다 (mktemp + mv). updated-at 은 자동 갱신. state=done 을 쓰면 끝난 시각(done-at)도 쓴다
#   — 끝난 요청을 보관하는 시점은 그 뒤의 기록(감시의 notified 등)과 상관없이 끝난 시각으로 센다(_pq_done_age_base).
#   쓰는 곳은 언제나 큐 폴더다. 보관본(done/)은 고치지 않는다 — 같은 slug 를 다시 요청하면 새 요청 파일을 만들고 지난 결과는
#   보관본으로 남는다.
pq_set() {
  local slug="$1" f tmp pair k v now da=""
  shift
  _pq_dir_fill || return 1
  f="$_PQ_DIR_VAL/$slug.req"
  tmp="$(mktemp "$_PQ_DIR_VAL/.req.XXXXXX")" || return 1
  now="$(date +%s)"
  {
    [[ -f "$f" ]] && cat "$f"
    :
  } >"$tmp"
  for pair in "$@"; do [[ "$pair" == state=done ]] && da="done-at=$now"; done
  for pair in "slug=$slug" "$@" ${da:+"$da"} "updated-at=$now"; do
    k="${pair%%=*}"
    v="${pair#*=}"
    v="${v//$'\n'/ }"
    awk -v k="$k" 'index($0, k "=") != 1' "$tmp" >"$tmp.n" && mv "$tmp.n" "$tmp"
    printf '%s=%s\n' "$k" "$v" >>"$tmp"
  done
  mv "$tmp" "$f"
}

# 끝난 요청 파일을 보관한다(done/<slug>/<번호>.req). 지우지 않는다 — 잘못된 발행을 나중에 조사할 수 있게 남긴다.
#   번호는 그 slug 폴더의 마지막 번호 다음(10자리)이라 글롭 순서가 보관한 순서다. 있는 이름은 덮어쓰지 않는다.
#   요청 seq 로 이름을 짓지 않는 것은 seq 가 큐 폴더의 요청만 보고 정해져, 앞 요청이 보관된 뒤 같은 slug 를 같은 초에
#   다시 요청하면 같은 값이 나올 수 있어서다. 큐 락 안에서 부른다. 옮기지 못하면 rc 1(파일은 그 자리에 남는다).
_pq_archive_file() {  # <file> <slug>
  local f="$1" dd a last="" n=0 name
  _pq_dir_fill || return 1
  dd="$_PQ_DIR_VAL/done/$2"
  [[ -d "$dd" ]] || mkdir -p "$dd" 2>/dev/null || return 1
  for a in "$dd"/*.req; do [[ -f "$a" ]] && last="${a##*/}"; done
  last="${last%.req}"
  case "$last" in ''|*[!0-9]*) ;; *) n=$((10#$last)) ;; esac
  while :; do
    n=$((n+1))
    printf -v name '%010d' "$n"
    [[ -e "$dd/$name.req" ]] || break
  done
  mv "$f" "$dd/$name.req" 2>/dev/null
}

# 파일 하나의 state·seq·notified·updated-at·done-at 값(각 키가 처음 나온 줄의 값, pq_get 과 같음)을 _PQ_FS·_PQ_FQ·_PQ_FN·
#   _PQ_FU·_PQ_FD 에, state 줄이 있었는지를 _PQ_FHS(1/0)에 채운다. 프로세스를 만들지 않는다(bash 내장 read).
#   읽지 못하면(사이에 사라진 파일) rc 1.
_pq_file_fields() {  # <file>
  local line hs=0 hq=0 hn=0 hu=0 hd=0
  _PQ_FS=""; _PQ_FQ=""; _PQ_FN=""; _PQ_FU=""; _PQ_FD=""; _PQ_FHS=0
  # 읽기 실패만 그룹을 실패로 끝낸다 — 본문의 마지막 명령은 언제나 0 이다.
  { while IFS= read -r line || [[ -n "$line" ]]; do
      case "$line" in
        state=*) [[ "$hs" == 1 ]] || { _PQ_FS="${line#state=}"; hs=1; _PQ_FHS=1; } ;;
        seq=*) [[ "$hq" == 1 ]] || { _PQ_FQ="${line#seq=}"; hq=1; } ;;
        notified=*) [[ "$hn" == 1 ]] || { _PQ_FN="${line#notified=}"; hn=1; } ;;
        updated-at=*) [[ "$hu" == 1 ]] || { _PQ_FU="${line#updated-at=}"; hu=1; } ;;
        done-at=*) [[ "$hd" == 1 ]] || { _PQ_FD="${line#done-at=}"; hd=1; } ;;
      esac
    done <"$1"; } 2>/dev/null
}

# 감시가 읽은 결과를 이 감시가 알릴지 큐 락 안에서 정한다. 큐 폴더의 요청 파일이 읽은 요청 그대로(같은 state·seq)이고
#   아직 그 상태를 알리지 않았을 때만 notified 를 기록하고 rc 0 — 감시가 둘 겹쳐도, 읽은 뒤 요청이 바뀌거나 보관돼도
#   한 번만 알리고, 없는 요청 파일을 새로 만들지 않는다. 알린 done 도 바로 옮기지 않는다(_pq_prune_done 이 옮긴다).
#   끝난 지 _PQ_DONE_KEEP 이 지난 done 은 알리지 않는다 — 감시가 없던 사이에 끝난 지난 결과다. 정리가 락을 얻지 못했거나
#   보관 경로가 막혀 아직 큐 폴더에 있어도 그대로 두고 다음 정리가 옮긴다. 시각은 락을 쥔 뒤 여기서 읽는다(락을 기다리는
#   사이에 한 시간이 지나도 알리지 않게).
_pq_claim_result() {  # <slug> <state> <seq>
  local f now
  _pq_dir_fill || return 1
  f="$_PQ_DIR_VAL/$1.req"
  _pq_file_fields "$f" || return 1
  [[ "$_PQ_FS" == "$2" && "$_PQ_FQ" == "$3" && "$_PQ_FN" != "$2" ]] || return 1
  if [[ "$2" == done ]]; then
    now="$(date +%s)" || return 1
    _pq_done_age_base "$_PQ_FD" "$_PQ_FU"
    (( now - _PQ_DONE_AT >= _PQ_DONE_KEEP )) && return 1
  fi
  # done-at 이 없는 done(이 변경 전에 끝난 요청)은 지금 updated-at 이 끝난 시각이다 — notified 기록이 그 값을 바꾸기 전에 남긴다.
  if [[ "$2" == done && -z "$_PQ_FD" && -n "$_PQ_FU" ]]; then
    pq_set "$1" "notified=$2" "done-at=$_PQ_FU"
  else
    pq_set "$1" "notified=$2"
  fi
}

# 끝난 요청을 큐 폴더에 두는 시간(초). 그동안 감시(이 변경 전 코드로 도는 감시 포함)가 결과를 알릴 수 있다 — 알리기 전에
#   옮기면 큐 폴더 바로 아래만 보는 감시가 결과를 놓치고, 그 감시가 읽은 뒤 옮겨지면 notified 를 쓰며 state 없는 파일을
#   만든다. 돌고 있는 감시는 몇 초 안에 알리므로 넉넉히 둔다. 지나면 알렸든 아니든 옮긴다 — /fr do 의 감시처럼 결과를
#   알리지 않는 흐름에서도 쌓이지 않게.
_PQ_DONE_KEEP=3600

# 끝난 시각을 _PQ_DONE_AT 에 채운다 — done-at, 없으면(이 변경 전에 끝난 요청) updated-at, 숫자가 아니면 0.
#   인자는 _pq_file_fields 가 채운 값 두 개(done-at, updated-at).
_pq_done_age_base() {  # <done-at> <updated-at>
  _PQ_DONE_AT="$1"
  [[ -n "$_PQ_DONE_AT" ]] || _PQ_DONE_AT="$2"
  case "$_PQ_DONE_AT" in ''|*[!0-9]*) _PQ_DONE_AT=0 ;; esac
}

# 끝난 지 _PQ_DONE_KEEP 이 지난 done 요청 파일을 보관 폴더로 옮긴다. 큐 락 안에서 부르고, 큐 폴더의 요청 파일이 읽은
#   요청 그대로(state=done·같은 seq)이고 끝난 시각(done-at)이 그만큼 지났을 때만 옮긴다 — 읽은 뒤 같은 slug 가
#   다시 요청됐으면 그 파일은 다른 요청이다. 옮기면 rc 0.
_pq_keep_done() {  # <slug> <seq> <지금 epoch>
  local f
  _pq_dir_fill || return 1
  f="$_PQ_DIR_VAL/$1.req"
  _pq_file_fields "$f" || return 1
  [[ "$_PQ_FS" == done && "$_PQ_FQ" == "$2" ]] || return 1
  _pq_done_age_base "$_PQ_FD" "$_PQ_FU"
  (( $3 - _PQ_DONE_AT >= _PQ_DONE_KEEP )) || return 1
  _pq_archive_file "$f" "$1"
}

# 이 변경 전 코드로 도는 감시가 남긴 조각인지. 그 감시는 읽은 상태를 락 안에서 다시 확인하지 않고 notified 를 쓰므로,
#   읽은 직후 그 요청이 보관되면 state 줄 없이 slug·notified·updated-at 만 있는 파일을 큐 폴더에 새로 만든다. 그 파일이
#   남으면 next 가 손상으로 보고 모든 허가를 막는다. state 줄이 없고 notified 가 있으며 그 slug 의 보관본이 있으면 조각으로
#   본다(rc 0). _pq_file_fields 를 부른 직후 그 값으로 판정한다.
_pq_is_stray() {  # <slug>
  local a
  [[ "$_PQ_FHS" == 0 && -n "$_PQ_FN" ]] || return 1
  for a in "$_PQ_DIR_VAL/done/$1"/*.req; do [[ -f "$a" ]] && return 0; done
  return 1
}

# 조각을 그 slug 의 보관 폴더로 옮긴다(<번호>.stray — 요청 보관본(*.req)으로 읽히지 않게). 지우지 않는다. 큐 락 안에서 부른다.
_pq_park_stray() {  # <slug>
  local f n=1 name
  _pq_dir_fill || return 1
  f="$_PQ_DIR_VAL/$1.req"
  _pq_file_fields "$f" || return 1
  _pq_is_stray "$1" || return 1
  while :; do
    printf -v name '%010d.stray' "$n"
    [[ -e "$_PQ_DIR_VAL/done/$1/$name" ]] || break
    n=$((n+1))
  done
  mv "$f" "$_PQ_DIR_VAL/done/$1/$name" 2>/dev/null
}

# ---------------------------------------------------------------- 슬롯 (D3)

pq_slot_get() {
  local f
  f="$(pq_dir)/ACTIVE" || return 0
  [[ -f "$f" ]] && head -1 "$f" 2>/dev/null
  return 0
}
pq_slot_set() { printf '%s\n' "$1" >"$(pq_dir)/ACTIVE"; }
pq_slot_clear() { rm -f "$(pq_dir)/ACTIVE"; }

# ---------------------------------------------------------------- 표시

pq_label() {
  case "$1" in
    requested) printf '요청됨\n' ;;
    user-approval) printf '사용자 승인 대상\n' ;;
    granted) printf '허가됨\n' ;;
    running) printf '발행 중\n' ;;
    partial) printf '부분 완료\n' ;;
    done) printf '성공\n' ;;
    failed) printf '실패\n' ;;
    cancelled) printf '취소\n' ;;
    *) printf '판정 불가\n' ;;
  esac
}

_pq_state_valid() {
  local s
  for s in $PQ_STATES; do [[ "$1" == "$s" ]] && return 0; done
  return 1
}

# 다음 행동 한 줄. 문구는 rd-publish-action 바이너리가 정하고 셸은 사실만 모은다(_pq_action_facts).
#   문구 규칙은 rd-core/publish-action/src/action.rs 와 규약 문서(rd-core-contract.md)를 따른다.
#   바이너리를 쓸 수 없으면 「다음 행동 판정 불가 — <사유>」 를 낸다. 언제나 rc 0, 개행 없는 한 줄.
#   status·next·wait·watch·cancel·recover 와 rd task list 의 지연 정리 보류 줄(tasks_list.sh)이 모두 이 함수를 쓴다.
_pq_next_action() {  # <slug> <state>
  local res out err rc n why
  if ! declare -F rd_core_run >/dev/null; then
    printf '다음 행동 판정 불가 — rd-core 셸 헬퍼가 없습니다: %s' "$_PQ_SELF_DIR/../_rd_core_common.sh"; return 0
  fi
  # 한 번 실행에서 stdout(fd 3 → 바깥 치환)·종료 코드·stderr(안쪽 치환)를 받는다. 다시 부르지 않는다(spec D5 2).
  # 끝에 <stderr>\037<stderr 길이>\037<종료 코드> 를 붙이고 오른쪽부터 숫자 두 칸을 떼어 길이로 나눈다.
  res="$( { err="$(_pq_action_facts "$1" "$2" | rd_core_run publish-action "$RD_PUBLISH_ACTION_ABI" next 2>&1 >&3 3>&-)"; n=$?; printf '%s\037%s\037%s' "$err" "${#err}" "$n"; } 3>&1 )"
  rc="${res##*$'\037'}"; res="${res%$'\037'*}"
  n="${res##*$'\037'}"; res="${res%$'\037'*}"
  if [[ "$n" -gt 0 ]]; then err="${res: -$n}"; out="${res:0:${#res}-$n}"; else err=""; out="$res"; fi
  if [[ "$rc" == 0 ]]; then printf '%s' "$out"; return 0; fi
  # 실패: stdout 은 버린다. <첫 줄> 은 stderr 첫 줄에서 끝 마침표 하나를 뗀 것이다.
  why="${err%%$'\n'*}"
  why="${why%.}"
  case "$rc" in
    65|69|78) [[ -n "$why" ]] || why="rd-publish-action next 가 비정상 종료했습니다 (종료 코드 $rc)" ;;
    *)
      n="$why"
      why="rd-publish-action next 가 비정상 종료했습니다 (종료 코드 $rc)"
      [[ -z "$n" ]] || why="$why: $n" ;;
  esac
  printf '다음 행동 판정 불가 — %s' "$why"
  return 0
}

# 다음 행동 판정 입력(spec D2)의 JSON 한 줄을 끝 개행 없이 stdout 에 낸다. 조회 오류는 버린다. 항상 0.
#   채우는 때: worktree·fr_branch·wt_gone 은 granted·partial, wt_title·wt_branch 는 wt_gone 이 false,
#   main_checkout·blocking_registration·path_blocked 는 granted 이고 wt_gone 이 true. 그 밖은 null.
#   wt_title·wt_branch 는 이관 전보다 넓게(제목이 달라도 브랜치까지) 조회한다 — 조건을 바이너리 한 곳에 두기 위함이다(spec D2·D7 3).
_pq_action_facts() {  # <slug> <state>
  local slug="$1" st="$2" wt="" frb="" gone="null" title="" wbr="" main="" reg="" blocked="null"
  case "$st" in
    granted|partial)
      wt="$(pq_get "$slug" worktree 2>/dev/null)"
      frb="$(_pq_req_branch "$slug" 2>/dev/null)"
      if _pq_wt_gone "$slug" 2>/dev/null; then gone=true; else gone=false; fi
      if [[ "$gone" == false ]]; then
        title="$(_pq_wt_title "$wt" 2>/dev/null)"
        wbr="$(git -C "$wt" rev-parse --abbrev-ref HEAD 2>/dev/null)"
      elif [[ "$st" == granted ]]; then
        main="$(_pq_main_checkout 2>/dev/null)" || main=""
        [[ -n "$main" ]] && reg="$(_pq_blocking_registration "$wt" "$frb" "$main" 2>/dev/null)"
        if _pq_path_blocked "$wt" 2>/dev/null; then blocked=true; else blocked=false; fi
      fi ;;
  esac
  printf '{"slug":'; rd_json_str "$slug"; printf ',"state":'; rd_json_str "$st"
  printf ',"worktree":'; _pq_json_nstr "$wt"; printf ',"fr_branch":'; _pq_json_nstr "$frb"
  printf ',"wt_gone":%s,"wt_title":' "$gone"; _pq_json_nstr "$title"; printf ',"wt_branch":'; _pq_json_nstr "$wbr"
  printf ',"main_checkout":'; _pq_json_nstr "$main"; printf ',"blocking_registration":'; _pq_json_nstr "$reg"
  printf ',"path_blocked":%s}' "$blocked"
  return 0
}

# <worktree> 체크아웃의 task-state short-title — rd publish run 이 slug 를 정하는 값(_pq_current_slug)이다.
_pq_wt_title() {  # <worktree>
  [[ -n "$1" ]] || return 0
  awk -F'=' '$1 == "short-title" { sub(/^[^=]+=/, ""); print; exit }' "$1/rd-workflow-workspace/.lifecycle/task-state" 2>/dev/null
}

# 요청한 작업의 fr 브랜치. 요청의 fr-branch 는 요청 때의 git rev-parse --abbrev-ref HEAD 라 detached 에서 요청했으면
#   브랜치가 아닌 `HEAD` 다. 그때는 요청 커밋(head)의 task-state fr-branch(archive.sh 가 발행할 브랜치를 정하는 값)를 읽는다.
#   둘 다 없으면 빈 값.
_pq_req_branch() {  # <slug>
  local b head
  b="$(pq_get "$1" fr-branch 2>/dev/null)"
  if [[ -n "$b" && "$b" != HEAD ]]; then printf '%s' "$b"; return 0; fi
  head="$(pq_get "$1" head 2>/dev/null)"
  [[ -n "$head" ]] || return 0
  b="$(git -C "${project_root:-$PWD}" show "${head}:rd-workflow-workspace/.lifecycle/task-state" 2>/dev/null \
    | awk -F'=' '$1 == "fr-branch" { sub(/^[^=]+=/, ""); print; exit }')"
  [[ -n "$b" && "$b" != null ]] && printf '%s' "$b"
  return 0
}

# 막는 git 등록의 경로 한 줄. 없으면 빈 값. 작업 worktree 가 없는 허가됨에서 worktree add 가 거부하는 이유를 찾는다.
#   add 는 그 경로의 등록(브랜치와 상관없이)과 그 fr 브랜치를 쓰는 등록(경로와 상관없이)을 모두 거부하므로 둘 다 찾는다.
#   요청은 심볼릭 링크 경로를 적을 수 있고 git 은 등록을 실제 경로로 적으므로, 경로는 실제 경로로 풀어 대조한다 —
#   디렉터리가 없으니 남아 있는 가장 가까운 상위 디렉터리를 풀고 나머지 이름을 붙인다.
#   경로는 awk -v 로 넘기지 않는다 — -v 는 \t 같은 이스케이프를 풀어 백슬래시가 든 경로가 달라진다(ENVIRON 으로 넘김).
#   LC_ALL=C: macOS awk 는 en_US.UTF-8 에서 이름의 한글만 다른 경로·브랜치를 == 로 같다고 한다.
#   등록을 prune 하라고 하지 않는다 — prune 은 다른 worktree 의 등록도 지운다.
_pq_blocking_registration() {  # <worktree> <fr-branch> <기본 체크아웃>
  local wt="$1" frb="$2" main="$3" rp rest base
  rp="$wt"; rest=""
  while [[ "$rp" == /?* && ! -d "$rp" ]]; do rest="/${rp##*/}$rest"; rp="${rp%/*}"; done
  if base="$(cd "${rp:-/}" 2>/dev/null && pwd -P)"; then rp="${base%/}$rest"; else rp="$wt"; fi
  git -C "$main" worktree list --porcelain 2>/dev/null | PQ_W="worktree $rp" PQ_B="branch refs/heads/$frb" LC_ALL=C awk '
    /^worktree /{ if (m && !d) { print p; d = 1 } p = substr($0, 10); m = ($0 == ENVIRON["PQ_W"]); next }
    $0 == ENVIRON["PQ_B"] { m = 1 }
    END { if (m && !d) print p }'
  return 0
}

# <worktree> 경로가 git worktree add 를 막는지. rc 0 이면 막음.
#   등록이 없어도 그 경로에 파일이 남았으면(git 연결만 끊긴 디렉터리) add 가 거부한다(빈 디렉터리는 받는다).
#   항목은 glob 로 센다 — ls 출력을 명령 치환으로 받으면 개행뿐인 파일 이름이 사라지고,
#   점으로 시작하는 파일(.DS_Store)도 add 를 막는다.
_pq_path_blocked() {  # <worktree>
  local wt="$1" ents _dg _ng
  [[ -n "$wt" ]] || return 1
  [[ -e "$wt" || -L "$wt" ]] || return 1
  ents=()
  if [[ -d "$wt" ]]; then
    _dg="$(shopt -p dotglob)"; _ng="$(shopt -p nullglob)"
    shopt -s dotglob nullglob; ents=("$wt"/*); eval "$_dg"; eval "$_ng"
    [[ ${#ents[@]} -eq 0 ]] && return 1
  fi
  return 0
}

# JSON 문자열 리터럴 또는 null (빈 값이면 null).
_pq_json_nstr() {  # <값>
  if [[ -n "$1" ]]; then rd_json_str "$1"; else printf 'null'; fi
}

# 요청 파일의 사유. 다음 행동은 _pq_next_action 이 worktree 유무로 따로 안내하므로, 이전 판이 사유 끝에 붙여 저장한
#   고정 안내(「— rd publish run 으로 복구」·「— 원인을 해소한 뒤 rd publish run」)는 떼고 낸다 — worktree 가 없어진 뒤
#   같은 줄에 실행할 수 없는 run 과 recover 가 함께 나오지 않게 한다.
_pq_reason() {  # <slug>
  local v
  v="$(pq_get "$1" reason 2>/dev/null)"
  v="${v% — rd publish run 으로 복구}"
  v="${v% — 원인을 해소한 뒤 rd publish run}"
  printf '%s' "$v"
}

# 요청의 작업 worktree 가 없어졌는지. 요청 파일의 worktree 값이 비었거나, 그 경로가 자기 작업 트리의
#   최상위가 아니면 rc 0. 등록이 빠진 채 기본 체크아웃 안(.worktrees/<slug>)에 남은 디렉터리는 바깥 저장소의
#   작업 트리로 읽히므로 최상위 경로를 대조한다. worktree 가 없으면 run(작업 worktree 에서만 실행)으로 이어 갈 수
#   없다 — recover 판정·cancel 로 푼다.
_pq_wt_gone() {  # <slug>
  local wt top real
  wt="$(pq_get "$1" worktree 2>/dev/null)"
  [[ -n "$wt" ]] || return 0
  top="$(git -C "$wt" rev-parse --show-toplevel 2>/dev/null)" || return 0
  real="$(cd "$wt" 2>/dev/null && pwd -P)" || return 0
  top="$(cd "$top" 2>/dev/null && pwd -P)" || return 0
  [[ "$top" != "$real" ]]
}

# 현재 worktree 의 task-state short-title. 없으면 빈 값 rc 1.
_pq_current_slug() {
  local s
  s="$(state_read_field short-title 2>/dev/null)"
  [[ -n "$s" && "$s" != "-" ]] || return 1
  printf '%s\n' "$s"
}

# 요청 한 건의 상태 판정. stdout 상태. 파일 없음 rc 1, 손상 rc 3(사유는 stderr).
_pq_state_of() {
  local f st
  _pq_req_file "$1" || return 1
  f="$_PQ_REQ_FILE"
  st="$(pq_get "$1" state)"
  if [[ -z "$st" ]]; then
    printf '요청 파일 %s 의 state 가 비었습니다 — 판정 불가. 파일을 직접 고치거나 삭제하십시오\n' "$f" >&2
    return 3
  fi
  if ! _pq_state_valid "$st"; then
    printf '요청 파일 %s 의 state 가 허용 값이 아닙니다 (%s) — 판정 불가. 파일을 직접 고치거나 삭제하십시오\n' "$f" "$st" >&2
    return 3
  fi
  printf '%s\n' "$st"
}

# 큐 폴더의 요청 파일을 모두 한 번씩 읽는다. 프로세스를 만들지 않는다(bash 내장 read) — 끝난 요청이 쌓여도 큐를 훑는
#   비용이 요청 파일 수만큼의 프로세스 생성으로 늘지 않게 하려는 것이다. 큐를 훑는 반복문은 모두 이 함수를 쓴다.
#   결과: _PQ_RN(건수)과, 같은 순번끼리 한 요청인 배열 _PQ_RSLUG _PQ_RSTATE _PQ_RSEQ _PQ_RNOTIFIED _PQ_RUPD _PQ_RDONE
#   _PQ_RHS(state 줄이 있었는지 1/0). 순서는 글롭 순서다.
#   키 값은 그 키가 처음 나온 줄의 값이다(pq_get 과 같음). 글롭과 읽기 사이에 사라진 파일은 빠진다.
#   읽지 못했는데 파일이 남아 있으면(읽기 권한 없음 등) 결과 배열에서 빼고 그 경로를 _PQ_RUNREAD 에 담는다 — 순서를 정하는
#   호출부(next)가 순번을 모르는 요청을 건너뛰고 뒤 요청을 고르지 않게 하려는 것이다.
#   상태 값은 검사하지 않는다 — 손상(빈 값·허용 밖 값) 판정은 호출부가 _pq_state_valid 로 한다(_pq_state_of 와 같은 기준).
_PQ_RN=0
_pq_scan_reqs() {  # <큐 폴더>
  local f n=0
  _PQ_RN=0; _PQ_RSLUG=(); _PQ_RSTATE=(); _PQ_RSEQ=(); _PQ_RNOTIFIED=(); _PQ_RUPD=(); _PQ_RDONE=(); _PQ_RHS=(); _PQ_RUNREAD=()
  for f in "$1"/*.req; do
    [[ -f "$f" ]] || continue
    if ! _pq_file_fields "$f"; then
      [[ -e "$f" ]] && _PQ_RUNREAD+=("$f")
      continue
    fi
    f="${f##*/}"
    _PQ_RSLUG[n]="${f%.req}"; _PQ_RSTATE[n]="$_PQ_FS"; _PQ_RSEQ[n]="$_PQ_FQ"; _PQ_RNOTIFIED[n]="$_PQ_FN"; _PQ_RUPD[n]="$_PQ_FU"; _PQ_RDONE[n]="$_PQ_FD"; _PQ_RHS[n]="$_PQ_FHS"
    n=$((n+1))
  done
  _PQ_RN=$n
}

# ACTIVE 슬롯 점검. 슬롯이 없으면 rc 0 + 빈 stdout, 정상이면 rc 0 + slug,
# 손상(빈 값·요청 파일 없음·요청이 granted|running|partial 이 아님)이면 rc 3 + stderr 사유.
_pq_slot_check() {
  local f slot st rc=0
  f="$(pq_dir)/ACTIVE"
  [[ -f "$f" ]] || return 0
  slot="$(pq_slot_get)"
  if [[ -z "$slot" ]]; then
    printf '허가 슬롯(ACTIVE)이 비어 있습니다 — 판정 불가. %s 를 삭제하면 슬롯이 풀립니다 (사용자 확인 필요)\n' "$f" >&2
    return 3
  fi
  st="$(_pq_state_of "$slot" 2>/dev/null)" || rc=$?
  case "$st" in
    granted|running|partial) printf '%s\n' "$slot"; return 0 ;;
  esac
  printf '허가 슬롯(ACTIVE)이 가리키는 요청 %s 가 슬롯을 쥘 수 없는 상태입니다 (%s) — 판정 불가. %s 를 삭제하면 슬롯이 풀립니다 (사용자 확인 필요)\n' "$slot" "${st:-요청 파일 없음·손상}" "$f" >&2
  return 3
}

# 큐 폴더에서 끝난 지 _PQ_DONE_KEEP 이 지난 done 요청을 보관 폴더(done/)로 옮긴다. 지우지 않는다. 이 변경 전 코드의 감시가
#   남긴 조각(_pq_is_stray)도 그 slug 의 보관 폴더로 옮긴다. status·request·next·watch 가 부른다. 시각은 옮길 후보를 고를 때
#   한 번만 읽고(date), 옮길 것이 있을 때만 큐 락을 한 번 잡아 모두 옮긴다. 큐 락을 쥐고 부르면 held 를 준다.
_pq_prune_done() {  # [held]
  local i now got=0 stray=0
  _pq_dir_fill || return 0
  _pq_scan_reqs "$_PQ_DIR_VAL"
  i=0
  while (( i < _PQ_RN )); do
    [[ "${_PQ_RSTATE[i]}" == done ]] && got=1
    [[ "${_PQ_RHS[i]}" == 0 && -n "${_PQ_RNOTIFIED[i]}" ]] && stray=1
    i=$((i+1))
  done
  [[ "$got" -eq 1 || "$stray" -eq 1 ]] || return 0
  if [[ "$got" -eq 1 ]]; then
    now="$(date +%s)" || return 0
    got=0; i=0
    while (( i < _PQ_RN )); do
      if [[ "${_PQ_RSTATE[i]}" == done ]]; then
        _pq_done_age_base "${_PQ_RDONE[i]}" "${_PQ_RUPD[i]}"
        (( now - _PQ_DONE_AT >= _PQ_DONE_KEEP )) && { got=1; break; }
      fi
      i=$((i+1))
    done
  fi
  [[ "$got" -eq 1 || "$stray" -eq 1 ]] || return 0
  if [[ "${1:-}" != held ]]; then pq_lock || return 0; fi
  i=0
  while (( i < _PQ_RN )); do
    if [[ "$got" -eq 1 && "${_PQ_RSTATE[i]}" == done ]]; then _pq_keep_done "${_PQ_RSLUG[i]}" "${_PQ_RSEQ[i]}" "$now" || :; fi
    if [[ "$stray" -eq 1 && "${_PQ_RHS[i]}" == 0 && -n "${_PQ_RNOTIFIED[i]}" ]]; then _pq_park_stray "${_PQ_RSLUG[i]}" || :; fi
    i=$((i+1))
  done
  [[ "${1:-}" == held ]] || pq_unlock
  return 0
}

# ---------------------------------------------------------------- status (D4)

_pq_status_line() {
  local slug="$1" st rc=0 reason bp
  st="$(_pq_state_of "$slug")" || rc=$?
  if [[ "$rc" -eq 3 ]]; then
    printf '%s  판정 불가  요청 파일 손상(%s)  → 파일을 직접 고치거나 삭제하십시오 (rd publish cancel 로 정리할 수 없음)\n' "$slug" "$(_pq_req_path "$slug")"
    return 3
  elif [[ "$rc" -ne 0 ]]; then
    printf '%s  요청 없음\n' "$slug"
    return 1
  fi
  reason="$(_pq_reason "$slug")"
  local action wait=""
  # 대기 사유가 있으면 그 다음 행동이 줄을 차지하므로, 기본 판정(바이너리 실행)은 대기 사유가 없을 때만 부른다.
  if [[ "$st" == requested ]] && wait="$(_pq_wait_reason "$slug")" && [[ -n "$wait" ]]; then
    reason="${reason:+$reason · }${wait%%$'\t'*}"
    action="${wait#*$'\t'}"
  else
    action="$(_pq_next_action "$slug" "$st")"
  fi
  bp="$(_pq_bypass_text "$slug")"
  printf '%s  %s  %s%s  → %s\n' "$slug" "$(pq_label "$st")" "${reason:--}" "${bp:+  $bp}" "$action"
}

# 요청됨 상태가 지금 허가될 수 없는 이유 (next 의 거부 조건과 같은 순서). stdout `사유<TAB>다음 행동`.
#   허가될 수 있으면 아무것도 내지 않는다. 기본 체크아웃 확인은 한 번만 하고 결과를 재사용한다.
_PQ_MAIN_BLOCK=""
_pq_wait_reason() {  # <slug>
  local slug="$1" slot sst main common
  slot="$(pq_slot_get)"
  if [[ -n "$slot" && "$slot" != "$slug" ]]; then
    sst="$(_pq_state_of "$slot" 2>/dev/null)" || sst=""
    if [[ "$sst" == partial ]]; then
      printf '앞 요청 %s 가 %s\t%s — 풀린 뒤 호출 세션이 rd publish next 로 허가\n' "$slot" "$(pq_label partial)" "$(_pq_next_action "$slot" partial)"
      return 0
    fi
    printf '앞 요청 %s 가 %s\t앞 발행이 끝나면 호출 세션이 rd publish next 로 허가\n' "$slot" "$(pq_label "${sst:-?}")"
    return 0
  fi
  if [[ -z "$_PQ_MAIN_BLOCK" ]]; then
    _PQ_MAIN_BLOCK="-"
    if main="$(_pq_main_checkout)" && common="$(_pq_base_gitdir)"; then
      if [[ -f "$common/MERGE_HEAD" ]]; then
        _PQ_MAIN_BLOCK=$'기본 체크아웃에 병합이 진행 중\t병합을 마친 뒤 호출 세션이 rd publish next 로 허가'
      elif [[ -n "$(git -C "$main" status --porcelain 2>/dev/null)" ]]; then
        _PQ_MAIN_BLOCK=$'기본 체크아웃에 미커밋 변경\t기본 체크아웃을 커밋·정리한 뒤 호출 세션이 rd publish next 로 허가'
      fi
    fi
  fi
  [[ "$_PQ_MAIN_BLOCK" == "-" ]] || printf '%s\n' "$_PQ_MAIN_BLOCK"
  return 0
}

pq_cmd_status() {
  local slug="${1:-}" d rc=0 r i
  d="$(pq_dir)" || return 1
  _pq_prune_done
  if [[ -n "$slug" ]]; then
    _pq_slug_ok "$slug" || { printf '올바르지 않은 slug: %s\n' "$slug" >&2; return 2; }
    _pq_status_line "$slug" || rc=$?
    return "$rc"
  fi
  local lines="" s now=""
  _pq_scan_reqs "$d"
  i=0
  while (( i < _PQ_RN )); do
    # 끝난 지 _PQ_DONE_KEEP 이 지난 done 은 보관을 기다리는 것이라(정리가 락을 얻지 못했거나 보관 경로가 막힘) 목록에
    #   내지 않는다 — status <slug> 로는 보인다.
    if [[ "${_PQ_RSTATE[i]}" == done ]]; then
      [[ -n "$now" ]] || now="$(date +%s)" || now=0
      _pq_done_age_base "${_PQ_RDONE[i]}" "${_PQ_RUPD[i]}"
      if (( now - _PQ_DONE_AT >= _PQ_DONE_KEEP )); then i=$((i+1)); continue; fi
    fi
    r="${_PQ_RSEQ[i]}"
    lines="${lines}${r:-0} ${_PQ_RSLUG[i]}"$'\n'
    i=$((i+1))
  done
  if [[ -n "$lines" ]]; then
    while read -r _ s; do
      [[ -n "$s" ]] || continue
      r=0
      _pq_status_line "$s" || r=$?
      [[ "$r" -eq 3 ]] && rc=3
    done < <(printf '%s' "$lines" | sort -n -k1,1)
  else
    printf '발행 큐 비어 있음\n'
  fi
  _pq_slot_check >/dev/null || rc=3
  return "$rc"
}

# ---------------------------------------------------------------- cancel (D10)

pq_cmd_cancel() {
  local slug="${1:-}" st rc=0
  if [[ -z "$slug" ]]; then
    slug="$(_pq_current_slug)" || { printf 'slug 를 정할 수 없습니다 — rd publish cancel <slug>\n' >&2; return 2; }
  fi
  _pq_slug_ok "$slug" || { printf '올바르지 않은 slug: %s\n' "$slug" >&2; return 2; }
  pq_lock || { printf '큐 락 획득 실패 — 잠시 뒤 다시 시도하십시오\n' >&2; return 1; }
  st="$(_pq_state_of "$slug")" || rc=$?
  if [[ "$rc" -eq 3 ]]; then pq_unlock; return 3; fi
  if [[ "$rc" -ne 0 ]]; then pq_unlock; printf '취소할 요청 없음: %s\n' "$slug"; return 1; fi
  case "$st" in
    requested|user-approval) _pq_commit "$slug" keep state=cancelled "reason=사용자 취소" ;;
    granted) _pq_commit "$slug" clear state=cancelled "reason=사용자 취소" ;;
    partial)
      if ! _pq_wt_gone "$slug"; then
        pq_unlock
        printf '%s 는 %s 상태이고 작업 worktree 가 있습니다 — %s\n' "$slug" "$(pq_label "$st")" "$(_pq_next_action "$slug" partial)"
        return 1
      fi
      # worktree 가 없으면 run 으로 이어 갈 수 없다 — 사람이 버리기로 한 요청을 취소하고 슬롯을 푼다.
      # 단, 이 요청의 작업이 기본 브랜치에 병합된 채 push 되지 않았으면 슬롯을 풀지 않는다 — 풀면 다음 발행이
      # 그 병합까지 원격에 보낸다. 사용자가 push 할지 되돌릴지 정해 그 병합이 처리된 뒤에 취소된다.
      if _pq_unpushed_merge "$slug"; then
        pq_unlock
        printf '취소하지 않았습니다 — %s 의 작업이 기본 브랜치(%s)에 병합된 채 origin 으로 push 되지 않았습니다. 지금 허가 슬롯을 풀면 다음 발행이 이 병합까지 push 합니다\n' "$slug" "$_PQ_UM_DEF"
        _pq_unpushed_report
        printf '다음 행동: 발행을 마칠지 버릴지 사용자에게 물으십시오 (force push 금지)\n'
        _pq_resume_hint "$slug"
        # reset 은 목록 전체를 되돌리므로, 목록을 다 보인 경우(20개 이하)에만 그 명령을 안내한다.
        if [[ "$_PQ_UM_N" -le 20 ]]; then
          printf '  - 버리기로 했으면 기본 체크아웃(%s)에서 이 병합을 되돌린 뒤 rd publish cancel %s 를 다시 실행합니다 — 위 목록이 모두 이 작업의 커밋이면 git -C %s reset --keep %s 로 되돌릴 수 있습니다\n' \
            "$_PQ_UM_MAIN" "$slug" "$(_pq_shq "$_PQ_UM_MAIN")" "$(_pq_shq "origin/$_PQ_UM_DEF")"
        else
          printf '  - 버리기로 했으면 기본 체크아웃(%s)에서 이 병합을 되돌린 뒤 rd publish cancel %s 를 다시 실행합니다 — 목록이 길어 되돌릴 범위를 git -C %s log --oneline 으로 직접 확인하십시오\n' \
            "$_PQ_UM_MAIN" "$slug" "$(_pq_shq "$_PQ_UM_MAIN")"
        fi
        return 1
      fi
      _pq_commit "$slug" clear state=cancelled "reason=worktree 없는 부분 완료를 사용자가 취소"
      printf '취소했습니다: %s (worktree 없는 부분 완료)\n' "$slug"
      return 0
      ;;
    running)
      pq_unlock
      printf '%s 는 %s 상태입니다 — rd publish recover 로 판정하십시오\n' "$slug" "$(pq_label "$st")"
      return 1
      ;;
    *)
      pq_unlock
      printf '취소할 요청 없음: %s (%s)\n' "$slug" "$(pq_label "$st")"
      return 1
      ;;
  esac
  printf '취소했습니다: %s\n' "$slug"
  return 0
}

# 원격 모드에서 이 요청의 작업 커밋(head)이 로컬 기본 브랜치에는 있고 origin 기본 브랜치에는 없는지(로컬에만 있는 병합).
#   rc 0 이면 그렇다. 결과: _PQ_UM_DEF(기본 브랜치) _PQ_UM_MAIN(기본 체크아웃).
#   판정할 수 없으면 rc 1 — 막지 않는다(로컬 전용 모드·원격 추적 ref 없음).
_PQ_UM_DEF=""; _PQ_UM_MAIN=""
_pq_unpushed_merge() {  # <slug>
  local head
  [[ "$(cd "${project_root:-$PWD}" && detect_remote_mode 2>/dev/null)" == remote ]] || return 1
  head="$(pq_get "$1" head 2>/dev/null)"
  [[ -n "$head" ]] || return 1
  _PQ_UM_DEF="$(_pq_default_branch)" || return 1
  [[ -n "$_PQ_UM_DEF" ]] || return 1
  _PQ_UM_MAIN="$(_pq_main_checkout)" || return 1
  git -C "$_PQ_UM_MAIN" rev-parse -q --verify "refs/remotes/origin/$_PQ_UM_DEF" >/dev/null 2>&1 || return 1
  git -C "$_PQ_UM_MAIN" merge-base --is-ancestor "$head" "refs/heads/$_PQ_UM_DEF" 2>/dev/null || return 1
  ! git -C "$_PQ_UM_MAIN" merge-base --is-ancestor "$head" "refs/remotes/origin/$_PQ_UM_DEF" 2>/dev/null
}

# 발행을 마치기로 했을 때의 안내 한 줄. fr 브랜치가 남아 있으면 요청의 worktree 를 다시 만들어 rd publish run 으로
#   이어 가게 한다 — 남은 병합·tag·push 는 archive.sh 가 마친다(이미 병합됐으면 병합을 건너뛰고, 태그는 확인한 OID 로
#   push 하며, 원격 기본 브랜치가 갈라졌으면 push 를 멈추고 안내한다). 큐가 push 명령을 따로 만들지 않는다.
#   붙여 넣는 명령이라 경로·브랜치를 셸 인용한다.
_pq_resume_hint() {  # <slug>
  local slug="$1" wt frb main
  wt="$(pq_get "$slug" worktree 2>/dev/null)"
  frb="$(pq_get "$slug" fr-branch 2>/dev/null)"
  main="$(_pq_main_checkout)" || return 0
  if [[ -n "$wt" && -n "$frb" ]] && git -C "$main" rev-parse -q --verify "refs/heads/$frb" >/dev/null 2>&1; then
    # 디렉터리만 지워지고 git 에 등록이 남았으면 worktree add 가 거부한다. 등록 정리 명령은 내지 않는다 — remove 는
    #   안내 뒤 되살아난 디렉터리의 git 무시 파일을, prune 은 잠시 옮겨 둔 다른 worktree 의 등록·인덱스를 지운다
    #   (리뷰 F13·F15). 실행 시점의 디렉터리 상태를 큐가 알 수 없으니 사람이 확인해 정리하고 recover 를 다시 부른다.
    if git -C "$main" worktree list --porcelain 2>/dev/null | grep -qxF "worktree $wt"; then
      printf '  - 발행을 마치기로 했으면 worktree 를 다시 만들어 그 worktree 에서 rd publish run 으로 이어 갑니다. 다만 그 경로(%s)가 아직 git 에 worktree 로 등록돼 있어 지금은 다시 만들 수 없습니다 — git -C %s worktree list 로 그 경로의 상태를 확인해 등록을 정리한 뒤 rd publish recover %s 를 다시 실행하십시오(정리 방법은 그 경로와 다른 worktree 의 상태에 따라 달라 큐가 명령을 내지 않습니다)\n' \
        "$wt" "$(_pq_shq "$main")" "$slug"
    else
      printf '  - 발행을 마치기로 했으면 worktree 를 다시 만들고 그 worktree 에서 rd publish run 으로 이어 갑니다(남은 병합·tag·push 는 archive.sh 가 마칩니다): git -C %s worktree add %s %s\n' \
        "$(_pq_shq "$main")" "$(_pq_shq "$wt")" "$(_pq_shq "$frb")"
    fi
  else
    printf '  - 이 작업의 fr 브랜치(%s)가 없어 worktree 를 다시 만들 수 없습니다 — 발행을 이어 갈 수 없으니 되돌리기를 고르십시오\n' "${frb:-기록 없음}"
  fi
}

# 마지막 _pq_unpushed_merge 의 기본 브랜치가 origin 보다 앞선 커밋을 최대 20줄 낸다.
_PQ_UM_N=0
_pq_unpushed_report() {
  local ahead n
  _PQ_UM_N=0
  ahead="$(git -C "$_PQ_UM_MAIN" log --oneline "refs/remotes/origin/$_PQ_UM_DEF..refs/heads/$_PQ_UM_DEF" 2>/dev/null)" || return 0
  [[ -n "$ahead" ]] || return 0
  n="$(printf '%s\n' "$ahead" | wc -l | tr -d ' ')"
  _PQ_UM_N="$n"
  printf 'origin 으로 push 되지 않은 기본 브랜치 커밋 %s개:\n' "$n"
  printf '%s\n' "$ahead" | head -20 | sed 's/^/  /'
  if (( n > 20 )); then printf '  … 외 %s개\n' "$(( n - 20 ))"; fi
  return 0
}

# ---------------------------------------------------------------- 사전 확인 (D6·D12)

# 기준 체크아웃 = 이 문맥의 기준 브랜치를 체크아웃한 worktree (goal-loop spec D4). 평소에는 공유 git 디렉터리의 부모
#   (기본 체크아웃)이고, 목표 루프 문맥에서는 루프 체크아웃이다. 병합은 여기서 일어나므로 병합 진행·미커밋 검사도 여기를 본다.
_pq_common_dir() { git -C "${project_root:-$PWD}" rev-parse --path-format=absolute --git-common-dir 2>/dev/null; }
_pq_main_checkout() { rd_base_checkout "${project_root:-$PWD}" 2>/dev/null; }
# 기준 체크아웃의 git 디렉터리(MERGE_HEAD 가 생기는 곳). 기본 체크아웃이면 공유 git 디렉터리와 같다.
_pq_base_gitdir() { local m; m="$(_pq_main_checkout)" || return 1; git -C "$m" rev-parse --absolute-git-dir 2>/dev/null; }

_pq_default_branch() { (cd "${project_root:-$PWD}" && get_default_branch 2>/dev/null); }

# 병합 충돌 사전 확인 (D12). 판정은 공용 rd_merge_conflicts(_merge_precheck.sh)가 한다.
#   자동 해소 경로를 뺀 충돌 파일이 남으면 stdout 에 한 줄씩 내고 rc 1. rc 0 통과 / 1 충돌 / 3 판정 불가
#   gitlink 충돌 자동 해소(--gitlink-auto)는 발행 대상 커밋의 archive_publish 가 push 일 때만 켠다 — pr(직접 설치 PR)
#   발행은 로컬 병합·자동 해소를 거치지 않고 archive 의 P4 가 자동 해소 없이 판정하므로, 같은 판정을 쓴다.
#   archive_publish 를 판정할 수 없으면(설정 오류) 원인 한 줄과 판정 불가(rc 3).
pq_merge_check() {  # <default-branch> <head>
  local mode
  mode="$(pq_archive_mode "${2:-}")" || return 3
  if [[ "$mode" == push ]]; then
    rd_merge_conflicts "${project_root:-$PWD}" "${1:-}" "${2:-}" --gitlink-auto
  else
    rd_merge_conflicts "${project_root:-$PWD}" "${1:-}" "${2:-}"
  fi
}

# 발행 큐의 충돌 관문 (spec D9). pq_merge_check 와 같은 반환 계약(rc 0 통과 / 1 충돌, stdout 경로 / 그 밖 판정 불가).
#   충돌(rc 1)이고 발행 대상 커밋의 archive_publish 가 pr 일 때만, 원격 fr 끝이 「이전 발행이 push 뒤 끊긴 head」
#   (dpr_resume_head)인지 원격에서 확인해 맞으면 통과시킨다 — 재개 발행은 archive 의 P4 가 충돌로 멈추지 않고 PR 뒤에 경고만 낸다.
#   충돌이 없으면 원격을 조회하지 않는다. 확인이 실패하거나 재개가 아니면 처음 판정(rc 1·충돌 경로)을 그대로 돌려준다.
pq_conflict_gate() {  # <slug> <default-branch> <head>
  local conflicts rc mode
  conflicts="$(pq_merge_check "${2:-}" "${3:-}")"; rc=$?
  if [[ "$rc" -eq 1 ]] && mode="$(pq_archive_mode "${3:-}" 2>/dev/null)" && [[ "$mode" == pr ]] \
     && _pq_resume_remote "${1:-}" "${3:-}"; then
    return 0
  fi
  [[ -z "$conflicts" ]] || printf '%s\n' "$conflicts"
  return "$rc"
}

# _pq_resume_remote <slug> <head> — 원격 fr 끝을 시간 상한 아래에서 조회·fetch 하고 dpr_resume_head 로 재개 상태인지 판정한다.
#   rc 0 재개(stderr 「재개:」 줄) / rc 1 아님·조회 실패·시간 초과(실패는 stderr 사유 한 줄). 하위 셸에서 source 한다.
_pq_resume_remote() {  # <slug> <head>
  ( set +e +u
    root="${project_root:-$PWD}"
    cd "$root" || exit 1
    project_root="$root"; export project_root
    if ! { source "$_PQ_SELF_DIR/_team_publish_common.sh" >/dev/null 2>&1 \
           && source "$_PQ_SELF_DIR/_direct_pr_common.sh" >/dev/null 2>&1; }; then
      printf '재개 여부를 판정할 수 없습니다: _direct_pr_common.sh 를 불러올 수 없습니다\n' >&2; exit 1
    fi
    fr="$(dpr_fr_branch "$1")"
    lim="${RD_MERGE_FETCH_TIMEOUT:-60}"
    [[ "$lim" =~ ^[0-9]+$ && "$lim" -gt 0 ]] || lim=60
    printf '재개 여부를 원격에서 확인합니다 (최대 %s초)\n' "$lim" >&2
    _RD_TMP=""; trap '[[ -z "$_RD_TMP" ]] || rm -rf "$_RD_TMP"' EXIT; trap 'exit 143' TERM; trap 'exit 129' HUP
    _RD_TMP="$(mktemp "${TMPDIR:-/tmp}/rd-pq-resume.XXXXXX")" && errf="$_RD_TMP" || errf=/dev/null
    _why() {  # <rc> <무엇>
      if [[ "$1" -eq 124 ]]; then
        printf '재개 여부 확인 실패: %s 가 %s초 안에 끝나지 않아 중단했습니다\n' "$2" "$lim" >&2
      else
        printf '재개 여부 확인 실패: %s 실패 — %s\n' "$2" "$(sed -n 1p "$errf" 2>/dev/null)" >&2
      fi
    }
    rd_git_noprompt_env "$root"
    frc=0; line="$(_rd_run_limited "$lim" "$errf" "${RD_GIT_NOPROMPT_ENV[@]}" git -C "$root" ls-remote origin "refs/heads/$fr")" || frc=$?
    [[ "$frc" -eq 0 ]] || { _why "$frc" "git ls-remote origin"; exit 1; }
    r="${line%%[[:space:]]*}"
    [[ -n "$r" ]] || exit 1
    frc=0; _rd_run_limited "$lim" "$errf" "${RD_GIT_NOPROMPT_ENV[@]}" git -C "$root" fetch -q origin "+refs/heads/$fr:refs/remotes/origin/$fr" >/dev/null || frc=$?
    [[ "$frc" -eq 0 ]] || { _why "$frc" "원격 $fr 가져오기(git fetch)"; exit 1; }
    # ls-remote 와 fetch 사이에 원격이 전진했을 수 있으므로, 판정은 fetch 가 가져온 끝으로 합니다.
    r="$(git -C "$root" rev-parse -q --verify "refs/remotes/origin/$fr^{commit}" 2>/dev/null)" || exit 1
    git -C "$root" merge-base --is-ancestor "$r" "$2" 2>/dev/null && exit 1
    dpr_resume_head "$root" "$1" "$fr" "$2" "$r" || exit 1
    printf '재개: 원격 %s 끝(%s)이 이 작업의 발행 head 입니다 — 기본 브랜치 충돌 사전 확인을 건너뜁니다\n' \
      "$fr" "$(git -C "$root" rev-parse --short "$r" 2>/dev/null || printf '%s' "$r")" >&2
    exit 0 )
}

# pq_archive_mode <commit> — 그 커밋의 archive_publish(push|pr). dpr_archive_mode 를 하위 셸에서 부른다
#   (큐의 셸 옵션·함수를 오염시키지 않음). 판정 오류는 stderr 원인 한 줄과 rc 2.
pq_archive_mode() {
  ( set +e +u
    source "$_PQ_SELF_DIR/_direct_pr_common.sh" >/dev/null 2>&1 || { printf 'archive_publish 설정 오류: _direct_pr_common.sh 를 불러올 수 없습니다\n' >&2; exit 2; }
    dpr_archive_mode "${project_root:-$PWD}" "$1" || exit 2 )
}

# archive 우회 옵션 파싱 (rd publish request). 결과는 전역 PQ_BP_GITLINK·PQ_BP_REVIEW·PQ_BP_BASIS.
#   오류면 stderr 한 줄과 rc 2. 우회 옵션이 있으면 --basis 필수, 없으면 --basis 거부.
PQ_BP_GITLINK=""; PQ_BP_REVIEW=""; PQ_BP_BASIS=""
_pq_bp_value() {  # <옵션> <값...> — 사유·근거 값 규칙 검사. 통과하면 값을 stdout 으로 낸다.
  local opt="$1" v="${2-}"   # 값 토큰이 없으면 빈 값으로 보고 아래 빈 값 검사가 거부한다
  case "$v" in -*) printf '%s 의 값이 -로 시작합니다: %s\n' "$opt" "$v" >&2; return 2 ;; esac
  if [[ -z "$v" || "$v" =~ ^[[:space:]]+$ ]]; then printf '%s 의 값이 없거나 공백뿐입니다\n' "$opt" >&2; return 2; fi
  case "$v" in *$'\n'*|*$'\r'*) printf '%s 의 값에 줄바꿈이 있습니다\n' "$opt" >&2; return 2 ;; esac
  printf '%s' "$v"
}
_pq_parse_bypass() {
  local g=0 r=0 b=0 v
  PQ_BP_GITLINK=""; PQ_BP_REVIEW=""; PQ_BP_BASIS=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --allow-gitlink-drop)
        if [[ "$g" -eq 1 ]]; then printf '%s 를 두 번 줄 수 없습니다\n' "$1" >&2; return 2; fi
        v="$(_pq_bp_value "$@")" || return 2
        PQ_BP_GITLINK="$v"; g=1 ;;
      --force-skip-review-check)
        if [[ "$r" -eq 1 ]]; then printf '%s 를 두 번 줄 수 없습니다\n' "$1" >&2; return 2; fi
        v="$(_pq_bp_value "$@")" || return 2
        PQ_BP_REVIEW="$v"; r=1 ;;
      --basis)
        if [[ "$b" -eq 1 ]]; then printf '%s 를 두 번 줄 수 없습니다\n' "$1" >&2; return 2; fi
        v="$(_pq_bp_value "$@")" || return 2
        PQ_BP_BASIS="$v"; b=1 ;;
      --allow-status-mismatch)
        printf '큐는 Status 아카이브 보류에서만 발행하므로 이 우회를 받지 않습니다 — 사용자 승인 뒤 archive.sh --allow-status-mismatch "<사유>" 를 직접 실행하십시오\n' >&2
        return 2 ;;
      *)
        printf '알 수 없는 인자: %s — 사용법: rd publish request [--allow-gitlink-drop <사유>] [--force-skip-review-check <사유>] --basis <근거>\n' "$1" >&2
        return 2 ;;
    esac
    shift
    [[ $# -gt 0 ]] && shift
  done
  if [[ $((g + r)) -gt 0 && "$b" -eq 0 ]]; then
    printf '우회 옵션에는 --basis "<날짜> <결정한 사람> — <한 말>" 이 필요합니다\n' >&2; return 2
  fi
  if [[ $((g + r)) -eq 0 && "$b" -eq 1 ]]; then
    printf -- '--basis 는 우회 옵션(--allow-gitlink-drop·--force-skip-review-check)과 함께만 줄 수 있습니다\n' >&2; return 2
  fi
  return 0
}

# 요청 파일의 우회 기록을 한 줄 조각으로 낸다. 우회가 없으면 빈 출력.
_pq_bypass_text() {  # <slug>
  local slug="$1" gl rv ba out=""
  gl="$(pq_get "$slug" bypass-gitlink 2>/dev/null)"; rv="$(pq_get "$slug" bypass-review 2>/dev/null)"
  ba="$(pq_get "$slug" bypass-basis 2>/dev/null)"
  [[ -n "$gl" ]] && out="--allow-gitlink-drop (사유: $gl)"
  [[ -n "$rv" ]] && out="${out:+$out, }--force-skip-review-check (사유: $rv)"
  [[ -n "$out" ]] || return 0
  printf '우회: %s · 근거: %s\n' "$out" "$ba"
}

# 인자를 작은따옴표로 감싼다(내부의 ' 는 '\'' 로). UTF-8 을 그대로 두고 복사해 실행해도 원문으로 복원된다.
_pq_shq() {
  local q="'\\''"
  printf "'%s'" "${1//\'/$q}"
}

# archive.sh 에 넘길 인자 배열 PQ_BP_ARGS. 사유는 "<사유> (근거: <근거>)" 로 합친다.
_pq_bypass_args() {  # <slug>
  local slug="$1" gl rv ba
  PQ_BP_ARGS=()
  gl="$(pq_get "$slug" bypass-gitlink 2>/dev/null)"; rv="$(pq_get "$slug" bypass-review 2>/dev/null)"
  ba="$(pq_get "$slug" bypass-basis 2>/dev/null)"
  [[ -n "$gl" ]] && PQ_BP_ARGS+=(--allow-gitlink-drop "$gl (근거: $ba)")
  [[ -n "$rv" ]] && PQ_BP_ARGS+=(--force-skip-review-check "$rv (근거: $ba)")
  return 0
}

# 요청 파일을 새로 쓴다. 같은 slug 의 이전 실행 흔적(run-*·result-*)은 비운다. 큐 락 안에서 부른다.
_pq_write_request() {  # <slug> <state> <reason> <backend> <caller-id> <fr-branch> <head>
  local slug="$1" state="$2" reason="$3" now maxseq=0 s seq i a last
  now="$(date +%s)"
  _PQ_RN=0
  _pq_dir_fill && _pq_scan_reqs "$_PQ_DIR_VAL"
  i=0
  while (( i < _PQ_RN )); do
    s="${_PQ_RSEQ[i]}"
    i=$((i+1))
    case "$s" in ''|*[!0-9]*) continue ;; esac
    (( s > maxseq )) && maxseq="$s"
  done
  # 같은 slug 의 가장 최근 보관본 번호도 본다 — 끝난 요청을 보관한 뒤 같은 초에 다시 요청하면 큐 폴더만 보고는 앞 번호가
  #   다시 나와, slug·번호로 결과를 가리는 감시 데몬과 호출 세션이 두 요청을 같은 것으로 읽는다. 보관 순서가 번호 순서라
  #   마지막 보관본 하나만 읽는다.
  last=""
  for a in "$_PQ_DIR_VAL/done/$slug"/*.req; do [[ -f "$a" ]] && last="$a"; done
  if [[ -n "$last" ]] && _pq_file_fields "$last"; then
    s="$_PQ_FQ"
    case "$s" in ''|*[!0-9]*) ;; *) (( s > maxseq )) && maxseq="$s" ;; esac
  fi
  seq=$(( now * 1000 ))
  (( seq <= maxseq )) && seq=$(( maxseq + 1 ))
  # 대상 브랜치(목표 루프 작업이면 루프 브랜치, 아니면 빈 값)를 요청에 남긴다 — run 이 발행 직전에 다시 견준다(goal-loop spec D4).
  local tb=""
  rd_goal_ctx_fill "${project_root:-$PWD}" 2>/dev/null && tb="$RD_GOAL_BRANCH"
  pq_set "$slug" "state=$state" "notified=" "seq=$seq" "requested-at=$now" "target-branch=$tb" \
    "worktree=${project_root:-$PWD}" "fr-branch=$6" "head=$7" \
    "caller-backend=$4" "caller-id=$5" "reason=$reason" \
    "bypass-gitlink=$PQ_BP_GITLINK" "bypass-review=$PQ_BP_REVIEW" "bypass-basis=$PQ_BP_BASIS" \
    "run-pid=" "run-token=" "archive-pgid=" "result-main=" "result-tag=" "watch-warned=" \
    "dup-unverified=${_PQ_DUP_UNVERIFIED:-}"
}

# ---------------------------------------------------------------- request (D5)

# ---------------------------------------------------------------- 감시 생존 표시

# 큐 감시(rd publish watch, fr_do/watch.sh)가 도는 동안 부른다. 같은 폴더의 임시 파일을 mv 해 반쯤 쓴 파일을 읽지 않게 한다.
pq_beat() {  # <감시 이름>
  local d who="${1:-watch}"
  case "$who" in ''|*[!a-z0-9-]*) printf '올바르지 않은 감시 이름: %s\n' "$who" >&2; return 2 ;; esac
  d="$(pq_dir)" || return 1
  printf 'who=%s\nat=%s\n' "$who" "$(date +%s)" >"$d/WATCH.$$" && mv -f "$d/WATCH.$$" "$d/WATCH"
}

# 감시 생존 판정. WATCH 를 한 번만 읽어 생존 여부·공백 식별값·경고 문구를 같은 스냅숏으로 정한다
# (여러 번 읽으면 그 사이 감시가 갱신돼, 알린 공백과 기록한 공백이 달라진다).
# 결과: _PQ_WS_AT(마지막 at, 표시 없으면 none) _PQ_WS_AGE(지난 초, 표시 없으면 빈 값). rc 0 살아 있음 / 1 표시 없음·낡음.
pq_watch_snapshot() {
  local d at lim
  _PQ_WS_AT=none; _PQ_WS_AGE=""
  lim="${RD_PQ_WATCH_STALE:-300}"
  case "$lim" in ''|*[!0-9]*) lim=300 ;; esac
  d="$(pq_dir)" || return 1
  at="$(sed -n 's/^at=//p' "$d/WATCH" 2>/dev/null | head -1)"
  case "$at" in ''|*[!0-9]*) return 1 ;; esac
  _PQ_WS_AT="$at"
  _PQ_WS_AGE=$(( $(date +%s) - at ))
  (( _PQ_WS_AGE <= lim ))
}

# 마지막 pq_watch_snapshot 의 공백에 대한 경고 줄.
_pq_watch_warning_text() {
  local since
  if [[ -n "$_PQ_WS_AGE" ]]; then since="마지막 생존 표시 $(( _PQ_WS_AGE / 60 ))분 전"; else since="생존 표시 없음"; fi
  printf '경고: 호출 세션의 감시가 없습니다 (%s) — 호출 세션이 이 발행 요청을 모를 수 있습니다. 사용자에게 알리십시오: 호출 세션에서 rd watch register 로 공유 데몬에 등록하거나 rd publish watch 또는 /fr do 감시를 다시 띄워야 허가가 납니다\n' "$since"
}

# _pq_dup_follow_rebase <slug> — dup_scan 이 원격 fr/<slug> 를 rebase 전 자기 착수로 판정했으면(DUP_REMOTE_SLUG_REBASED)
#   그 끝을 rebase 된 커밋으로 lease 교체한다(spec 2026-12-11-1630-promote-rebase-duplicate-publish-block D3).
#   그대로 두면 직접 발행의 원격 fr 정리(archive.sh Step 9)와 PR 발행의 fr push 가 「조상 아님」 으로 막힌다.
#   rc 0 계속(교체함·해당 없음·교체 실패 경고) / rc 1 거절(확인 뒤 원격이 바뀌어 lease 거부, 출력은 stdout).
_pq_dup_follow_rebase() {
  local slug="$1" root="${project_root:-$PWD}" new="$DUP_REMOTE_SLUG_REBASED" old="$DUP_REMOTE_SLUG_OID" prc=0 why
  [[ -n "$new" && -n "$old" ]] || return 0
  why="$(dup_claim_push "$root" "$slug" "$new" "$old" 2>&1 >/dev/null)" || prc=$?
  case "$prc" in
    0)
      printf '착수 표시 갱신: 원격 fr/%s 의 rebase 전 커밋(%s)을 같은 작업의 rebase 된 커밋(%s)으로 바꿨습니다\n' "$slug" "${old:0:7}" "${new:0:7}" ;;
    1)
      printf '요청할 수 없습니다 — 원격 fr/%s 가 확인 뒤 바뀌었습니다(확인한 끝 %s)\n' "$slug" "${old:0:7}"
      printf '다음 행동: 같은 명령을 다시 실행하면 원격을 다시 확인합니다. 확인: git ls-remote origin refs/heads/fr/%s\n' "$slug"
      return 1 ;;
    *)
      printf '경고: 원격 착수 표시를 rebase 된 커밋으로 바꾸지 못했습니다(%s) — 확인 없이 요청합니다. 발행 끝의 원격 fr 정리가 남거나 PR 발행의 fr push 가 거부될 수 있습니다. 같은 명령을 다시 실행하면 다시 시도합니다\n' "$why"
      dup_timeout_hint "$why" ;;
  esac
  return 0
}

# _pq_dup_unverified_warn <사유> — 원격 중복 확인을 끝내 하지 못한 채 요청을 이어 갈 때 사유를 _PQ_DUP_UNVERIFIED 에 두고
#   경고합니다. _pq_write_request 가 이 값을 요청 파일 dup-unverified 로 남기고, 큐 경유 archive.sh 가 그 요청을 발행 때
#   다시 확인합니다(FR publish-request-remote-dup-check-timeout spec D2·D4). 빈 값은 「확인함」 으로 읽히므로 사유가 비면 채웁니다.
_pq_dup_unverified_warn() {
  _PQ_DUP_UNVERIFIED="${1:-사유를 읽지 못함}"
  printf '경고: 원격 중복 확인을 하지 못했습니다(%s) — 확인 없이 요청합니다. 발행 때 archive.sh 가 다시 확인합니다\n' "$_PQ_DUP_UNVERIFIED"
}

# _pq_dup_unverified_note <slug> — 허가·승인한 요청이 원격 중복 확인을 하지 못한 채 들어왔으면 경고 한 줄을 냅니다(spec D3).
_pq_dup_unverified_note() {
  local v
  v="$(pq_get "$1" dup-unverified 2>/dev/null)" || v=""
  [[ -n "$v" ]] && printf '경고: 원격 중복 확인을 하지 못한 요청입니다(%s) — 발행 때 archive.sh 가 다시 확인합니다\n' "$v"
  return 0
}

# _pq_dup_scan <root> <slug> <stems> — dup_scan(publish) 결과를 _PQ_DUP_FOUND·_PQ_DUP_WHY(stderr 첫 줄)에 담는다. rc 는 dup_scan 과 같다.
#   같은 셸에서 부른다 — 명령 치환으로 부르면 dup_scan 이 남긴 전역(DUP_REMOTE_SLUG_REBASED 등)이 서브셸에 갇힌다.
#   임시 파일은 열자마자 지우고 fd 로만 쓴다 — 원격 조회 도중 신호로 끝나도 남지 않는다.
_pq_dup_scan() {
  local errf outf rc=0
  _PQ_DUP_FOUND=""; _PQ_DUP_WHY='임시 파일을 만들지 못함'
  errf="$(mktemp "${TMPDIR:-/tmp}/rd-pq-dup.XXXXXX")" || return 3
  outf="$(mktemp "${TMPDIR:-/tmp}/rd-pq-dupo.XXXXXX")" || { rm -f "$errf"; return 3; }
  {
    rm -f "$errf" "$outf"
    dup_scan "$1" "$2" "$3" publish >&6 2>&8 || rc=$?
    _PQ_DUP_FOUND="$(cat <&7)"
    _PQ_DUP_WHY="$(head -1 <&9)"
    :
  } 6>"$outf" 7<"$outf" 8>"$errf" 9<"$errf" || { rm -f "$errf" "$outf"; return 3; }
  return "$rc"
}

# 발행 요청 전 중복 확인(spec D5). rc 0 계속(발견 없음·경고만·조사 실패) / rc 1 거절(출력은 stdout).
#   조사가 시간 상한에 걸리면 한 번 다시 시도합니다. 일시적인 원격 지연이 원인이기 때문입니다(평소 2~3초인 ls-remote 가
#   30초를 넘긴 사례). 그 밖의 조사 실패(인증·주소 오류 등)는 다시 해도 같아 다시 시도하지 않습니다.
#   끝내 확인하지 못하면 _pq_dup_unverified_warn 이 사유를 남깁니다(FR publish-request-remote-dup-check-timeout spec D1·D2).
_pq_dup_check() {
  local slug="$1" root="${project_root:-$PWD}" stems found rc=0 kind msg pub="" cl="" fr="" why
  _PQ_DUP_UNVERIFIED=""
  [[ "$(detect_remote_mode 2>/dev/null)" == remote ]] || return 0
  stems="$(dup_stems_from_source_fr "$(state_read_field source-fr 2>/dev/null)")"
  _pq_dup_scan "$root" "$slug" "$stems" || rc=$?
  why="$_PQ_DUP_WHY"
  # 시간 초과 판정은 dup_timeout_hint 와 같은 문구 기준입니다(ls-remote·객체 받기 fetch 둘 다). dup_scan 은 부를 때마다
  #   전역과 출력을 새로 쓰므로 두 번째 결과로 아래 판정을 그대로 합니다.
  if [[ "$rc" -eq 3 && "$why" == *"초 안에 끝나지 않았습니다"* ]]; then
    printf '원격 중복 확인이 시간 상한에 걸려 한 번 다시 시도합니다(%s)\n' "$why"
    rc=0
    _pq_dup_scan "$root" "$slug" "$stems" || rc=$?
    why="$_PQ_DUP_WHY"
  fi
  found="$_PQ_DUP_FOUND"
  if [[ "$rc" -eq 3 ]]; then
    _pq_dup_unverified_warn "$why"
    dup_timeout_hint "$why"
    return 0
  fi
  # 이 작업이 앞서 발행했고 그 뒤 커밋이 더해졌으면 알린다(발견이 아니다 — 아래 판정을 바꾸지 않는다).
  while IFS=$'\t' read -r kind msg; do
    [[ "$kind" == own-published ]] && printf '%s\n' "$msg"
  done <<EOF4
$found
EOF4
  if [[ "$rc" -ne 1 ]]; then
    _pq_dup_follow_rebase "$slug" || return 1
    return 0
  fi
  while IFS=$'\t' read -r kind msg; do
    [[ -n "$kind" ]] || continue
    case "$kind" in
      published) pub="${pub}  - ${msg}
" ;;
      claimed) cl="${cl}  - ${msg}
" ;;
      claimed-fr) fr="${fr}  - ${msg}
" ;;
    esac
  done <<EOF3
$found
EOF3
  if [[ -n "$pub$cl" ]]; then
    printf '요청할 수 없습니다 — 같은 작업의 다른 구현이 있습니다:\n%s%s' "$pub" "$cl"
    printf '다음 행동: 이 작업을 버릴지 사용자에게 물으십시오. 버리면 기본 체크아웃에서 bash rd-workflow/scripts/lifecycle/promote_rollback.sh --task %s 를 실행합니다.\n' "$slug"
    [[ -n "$cl" ]] && printf '같은 이름의 원격 브랜치가 다른 이력입니다 — 확인: git ls-remote origin refs/heads/fr/%s\n' "$slug"
    return 1
  fi
  _pq_dup_follow_rebase "$slug" || return 1
  printf '경고: 다른 clone 에서 같은 FR 이 진행 중입니다 — 먼저 발행하는 쪽이 이기고, 늦은 쪽은 발행 요청 때 멈춥니다:\n%s' "$fr"
  return 0
}

# _pq_record_check <slug> — fr 작업이 REQUEST.md 를 바꿨는데 기록 커밋(REQUEST 보관본 추가)이 없으면 거부한다
#   (FR archive-missing-record-commit-warn-only). archive.sh Step 2 와 같은 판정(archive_record_added)이다. REQUEST.md 를 바꾸지
#   않았으면 경고만 하고, no-fr 작업과 판정 불가는 통과시킨다(archive.sh 가 다시 본다).
_pq_record_check() {  # <slug>
  local slug="$1" root="${project_root:-$PWD}" frb def from rc=0
  frb="$(state_read_field fr-branch 2>/dev/null)"
  case "$frb" in ''|null|-) return 0 ;; esac
  def="$(_pq_default_branch)" || def=""
  from="$(archive_record_added "$root" "$frb" "$slug" "$def")" || rc=$?
  if [[ "$rc" -eq 3 ]]; then
    printf '경고: %s 에 기록 커밋(request-archive/*.md 보관본 추가)이 없습니다 — 이 작업이 REQUEST.md 를 바꾸지 않아 보관할 내용이 없으므로 계속합니다\n' "$frb"
    return 0
  fi
  [[ "$rc" -eq 1 ]] || return 0
  printf '요청할 수 없습니다 — %s 에 기록 커밋(rd-workflow-workspace/backlog/request-archive/*.md 보관본 추가)이 없습니다\n' "$frb"
  archive_record_missing_guide '' "$root" "$slug" "$from"
  return 1
}

# _pq_request_reset_check <slug> — 기록 커밋이 REQUEST.md 를 빈 템플릿으로 되돌렸는지 본다(FR archive-request-reset-custom-template).
#   archive.sh Step 2b 와 같은 판정(rd_request_reset_check)을 허가 전에 해, 허가한 뒤에야 멈추지 않게 한다.
#   대상도 archive.sh 와 같다: fr 작업은 fr 브랜치와 기본 브랜치의 병합 기준, no-fr 작업은 HEAD 와 그 부모. archive.sh 가 no-fr 에서
#   정리 커밋을 거슬러 올라가는 것은 발행 재실행 때뿐이고, 요청 때는 아직 정리 커밋이 없다.
_pq_request_reset_check() {  # <slug>
  local root="${project_root:-$PWD}" frb def tip base="" v label where
  frb="$(state_read_field fr-branch 2>/dev/null)"
  case "$frb" in
    ''|-) return 0 ;;
    null)
      tip="$(git -C "$root" rev-parse -q --verify HEAD 2>/dev/null)" || return 0
      base="$(git -C "$root" rev-parse -q --verify "${tip}^1" 2>/dev/null)" || base=""
      label="$(git -C "$root" rev-parse --short "$tip" 2>/dev/null)" || label="$tip"
      where="기본 체크아웃($root)" ;;
    *)
      tip="$frb"; label="$frb"; where="작업 worktree($root)"
      def="$(_pq_default_branch)" || def=""
      if [[ -n "$def" ]]; then base="$(git -C "$root" merge-base "$def" "$frb" 2>/dev/null)" || base=""; fi ;;
  esac
  v="$(rd_request_reset_check "$root" "$tip" "$base")"
  case "$v" in blank|content) ;; *) return 0 ;; esac
  printf '요청할 수 없습니다 — %s 의 %s\n' "$label" "$(rd_request_reset_reason "$v")"
  rd_request_reset_guide '' "$root" "$tip" "$base" "$where" '다시 요청하십시오'
  return 1
}

# ---------------------------------------------------------------- 묻지 않고 발행 (publish_approval=auto)
# publish-auto-defect-record spec D2·D2a. 자격을 통과하면 큐에 쓰지 않고 archive.sh --auto-publish 로 보낸다(종료 코드 12).
# 발행 때 archive.sh --auto-publish 가 발행 락 안에서 같은 자격을 다시 본다(spec D2b).

_pq_marker_field() {  # <마커 내용> <키>
  printf '%s\n' "$1" | awk -v k="$2" 'index($0, k "=")==1 { sub(/^[^=]*=/, ""); print; exit }'
}

# _pq_auto_eligible — spec D2a 1~3. rc 0 통과 / rc 1 미달(stdout 사유 한 줄).
_pq_auto_eligible() {  # <slug>
  local slug="$1" root="${project_root:-$PWD}" sid marker frb mode rb slot sst def why
  sid="$(state_read_field review-session 2>/dev/null)"
  case "$sid" in ''|null|-|*/*) printf '종결 마커를 찾을 수 없습니다(review-session 없음)\n'; return 1 ;; esac
  marker="$(git -C "$root" show "HEAD:rd-workflow-workspace/.lifecycle/review-seals/${sid}.seal" 2>/dev/null)" || marker=""
  if [[ -z "$marker" ]]; then printf '종결 마커를 읽을 수 없습니다(%s)\n' "$sid"; return 1; fi
  if [[ "$(_pq_marker_field "$marker" verified)" != yes ]]; then
    printf '종결 마커가 검증된 마커가 아닙니다(verified=%s)\n' "$(_pq_marker_field "$marker" verified)"; return 1
  fi
  if [[ "$(_pq_marker_field "$marker" closure-reason)" != reviewer-no-objection ]]; then
    printf '리뷰가 이의 없음으로 끝나지 않았습니다(closure-reason=%s)\n' "$(_pq_marker_field "$marker" closure-reason)"; return 1
  fi
  slot="$(pq_slot_get)"
  if [[ -n "$slot" && "$slot" != "$slug" ]]; then
    sst="$(_pq_state_of "$slot" 2>/dev/null)" || sst=""
    printf '앞 요청 %s(%s)이 허가 슬롯을 쥐고 있습니다\n' "$slot" "$(pq_label "${sst:-?}")"; return 1
  fi
  frb="$(state_read_field fr-branch 2>/dev/null)"
  if [[ "$frb" == null ]]; then mode=no-fr; rb="$(_pq_marker_field "$marker" review-base)"; else mode=fr; rb=""; fi
  def="$(_pq_default_branch)" || { printf '기본 브랜치를 정할 수 없습니다\n'; return 1; }
  why="$(rd_auto_publish_scope_check "$root" "$mode" "$def" "$rb")" || { printf '%s\n' "$why"; return 1; }
  return 0
}

# _pq_auto_notice <사유> — 12 의 출력(발행 전 예고, spec D2).
_pq_auto_notice() {
  local why="$1" root="${project_root:-$PWD}" def frb am rm n
  def="$(_pq_default_branch)" || def="<기본 브랜치>"
  frb="$(state_read_field fr-branch 2>/dev/null)"
  am="$(pq_archive_mode HEAD 2>/dev/null)" || am=push
  rm="$(cd "$root" && detect_remote_mode)"
  printf '묻지 않고 발행합니다 — publish_approval=auto (발행 대상 기본 브랜치에 프로젝트가 켜 둔 사전 승인), 사유: %s\n' "$why"
  if [[ "$am" == pr ]]; then
    printf '발행 방식: PR 발행(archive_publish=pr — 기본 브랜치·tag 는 건드리지 않음)\n'
    printf 'merge: merge 없음(PR 로 올림)\n'
  else
    if [[ "$rm" == remote ]]; then printf '발행 방식: 기본 브랜치 병합·push\n'; else printf '발행 방식: 기본 브랜치 병합(로컬 전용, push 없음)\n'; fi
    if [[ "$frb" == null ]]; then printf 'merge: merge 없음(no-fr — 작업 커밋이 이미 기본 브랜치에 있음)\n'; else printf 'merge: %s → %s\n' "$frb" "$def"; fi
    if [[ "$rm" == remote ]]; then
      n="$(git -C "$root" rev-list --count "refs/remotes/origin/${def}..refs/heads/${def}" 2>/dev/null)" || n="셀 수 없음"
      [[ "$n" =~ ^[0-9]+$ ]] && n="${n}개"
      printf '함께 올라갈 기본 브랜치 미push 커밋(지금 로컬 기준): %s\n' "$n"
    fi
  fi
  printf '다음 행동: bash rd-workflow/scripts/lifecycle/archive.sh --auto-publish 를 실행하고, 마친 뒤 결과를 보고하십시오\n'
}

# _pq_stored_bypass <slug> — 이번 호출에 우회 인자가 없으면 같은 작업의 기존 요청에 저장된 우회를 PQ_BP_* 로 읽는다.
_pq_stored_bypass() {
  local slug="$1" g r b
  [[ -z "$PQ_BP_GITLINK$PQ_BP_REVIEW" ]] || return 0
  [[ -f "$(_pq_req_path "$slug")" ]] || return 0
  g="$(pq_get "$slug" bypass-gitlink 2>/dev/null)"; r="$(pq_get "$slug" bypass-review 2>/dev/null)"; b="$(pq_get "$slug" bypass-basis 2>/dev/null)"
  if [[ -n "$g$r" ]]; then PQ_BP_GITLINK="$g"; PQ_BP_REVIEW="$r"; PQ_BP_BASIS="$b"; fi
  return 0
}

pq_cmd_request() {
  local slug mode backend cid launch st dirty def head frb conflicts rc lost=0 cur p bp wm="" nocaller=0 why autowhy="" keepfail=0
  _pq_parse_bypass "$@" || return 2
  slug="$(_pq_current_slug)" || { printf 'slug 를 정할 수 없습니다 — 작업 worktree 에서 실행하십시오\n' >&2; return 2; }
  _pq_slug_ok "$slug" || { printf '올바르지 않은 slug: %s\n' "$slug" >&2; return 2; }
  # 큐 폴더의 끝난 지 오래된 요청은 어느 경로로 끝나든(사용자 승인·묻지 않고 발행·거절 포함) 먼저 옮긴다.
  #   큐를 쓰지 않는 저장소에 빈 큐 폴더를 만들지 않도록 폴더가 있을 때만 부른다.
  if _tasks_shared_dir_fill && [[ -d "$_TASKS_SD_VAL/publish-queue" ]]; then _pq_prune_done; fi
  # 같은 작업의 다른 구현 확인(원격 모드만). 사용자 승인 경로(rc 10)보다 앞에 두어 거절 사유를 먼저 보이게 한다.
  _pq_dup_check "$slug" || return 1
  # 기록 커밋(REQUEST 보관본 추가) 확인 — 없으면 발행이 기본 브랜치에 REQUEST.md 를 남기므로 받지 않는다.
  _pq_record_check "$slug" || return 1
  # 되돌린 REQUEST.md 확인 — 내용이 남았으면 archive.sh 가 멈추므로 허가 전에 알린다.
  _pq_request_reset_check "$slug" || return 1
  mode="$(pq_approval_mode)" || rd_int_rc $?
  cid="$(tasks_index_get "$slug" caller-id 2>/dev/null || true)"
  launch="$(tasks_index_get "$slug" launch 2>/dev/null || true)"
  [[ -z "$cid" || "$launch" != ok ]] && nocaller=1
  # publish_approval=auto 는 저장된 우회(같은 작업의 기존 요청)도 우회로 본다 — 우회는 사람만 정한다(spec D2).
  [[ "$mode" == auto ]] && _pq_stored_bypass "$slug"
  # auto 이고 호출 세션이 없고 우회가 없으면 10 으로 빠지지 않고 아래 전제 확인을 거쳐 묻지 않고 발행(12)으로 간다.
  if [[ "$mode" == user ]] || { [[ "$nocaller" -eq 1 ]] && { [[ "$mode" != auto ]] || [[ -n "$PQ_BP_GITLINK$PQ_BP_REVIEW" ]]; }; }; then
    printf '사용자 승인 대상 — 발행 전에 사용자에게 승인을 받은 뒤 archive.sh 를 실행하십시오\n'
    if [[ -n "$PQ_BP_GITLINK$PQ_BP_REVIEW" ]]; then
      local a=""
      [[ -n "$PQ_BP_GITLINK" ]] && a="$a --allow-gitlink-drop $(_pq_shq "$PQ_BP_GITLINK (근거: $PQ_BP_BASIS)")"
      [[ -n "$PQ_BP_REVIEW" ]] && a="$a --force-skip-review-check $(_pq_shq "$PQ_BP_REVIEW (근거: $PQ_BP_BASIS)")"
      printf '승인 뒤 실행할 명령: bash rd-workflow/scripts/lifecycle/archive.sh%s\n' "$a"
    fi
    return 10
  fi
  backend="$(tasks_index_get "$slug" caller-backend 2>/dev/null || true)"

  st="$(cd "${project_root:-$PWD}" && bash rd-workflow/scripts/rd task status 2>/dev/null | head -1)"
  if [[ -z "$st" ]]; then printf 'Status 를 읽을 수 없습니다 — 판정 불가\n' >&2; return 3; fi
  if [[ "$st" != "아카이브 보류" ]]; then
    printf '요청할 수 없습니다 — Status 가 %s 입니다 (아카이브 보류 필요)\n' "$st"
    return 1
  fi
  dirty="$(git -C "${project_root:-$PWD}" status --porcelain 2>/dev/null)" || { printf '작업 worktree 상태를 읽을 수 없습니다 — 판정 불가\n' >&2; return 3; }
  if [[ -n "$dirty" ]]; then
    printf '요청할 수 없습니다 — 작업 worktree 에 미커밋 변경이 있습니다:\n%s\n' "$dirty"
    return 1
  fi
  def="$(_pq_default_branch)" || { printf '기본 브랜치를 정할 수 없습니다 — 판정 불가\n' >&2; return 3; }
  head="$(git -C "${project_root:-$PWD}" rev-parse HEAD 2>/dev/null)" || return 3
  frb="$(git -C "${project_root:-$PWD}" rev-parse --abbrev-ref HEAD 2>/dev/null)"
  conflicts="$(pq_conflict_gate "$slug" "$def" "$head")"; rc=$?
  if [[ "$rc" -eq 1 ]]; then
    printf '요청할 수 없습니다 — 기본 브랜치(%s)와 병합 충돌하는 파일이 있습니다:\n' "$def"
    while IFS= read -r p; do [[ -n "$p" ]] && printf '  - %s\n' "$p"; done <<EOF2
$conflicts
EOF2
    rd_merge_conflict_guide '' "$frb" "$def" "${project_root:-$PWD}"
    return 1
  elif [[ "$rc" -ne 0 ]]; then
    printf '병합 충돌 사전 확인을 판정할 수 없습니다\n' >&2
    return 3
  fi

  # publish_approval=auto · 호출 세션 없음 · 우회 없음 — 자격(spec D2a)을 보고 묻지 않고 발행(12) 또는 사용자 승인(10).
  if [[ "$nocaller" -eq 1 ]]; then
    pq_lock || { printf '큐 락 획득 실패 — 잠시 뒤 다시 시도하십시오\n' >&2; return 1; }
    rc=0
    cur="$(_pq_state_of "$slug")" || rc=$?
    if [[ "$rc" -eq 3 ]]; then pq_unlock; return 3; fi
    if [[ "$rc" -eq 0 ]]; then
      case "$cur" in
        granted|running|partial)
          pq_unlock
          printf '이미 %s 상태의 요청이 있습니다 — 중복 요청하지 않습니다\n' "$(pq_label "$cur")"
          return 1 ;;
      esac
    fi
    why="$(_pq_auto_eligible "$slug")"; rc=$?
    pq_unlock
    if [[ "$rc" -ne 0 ]]; then
      printf '자동 발행하지 않습니다 — %s\n' "$why"
      printf '사용자 승인 대상 — 발행 전에 사용자에게 승인을 받은 뒤 archive.sh 를 실행하십시오\n'
      return 10
    fi
    _pq_auto_notice "호출 세션 없음"
    return 12
  fi

  rc=0
  session_caller_alive "$backend" "$cid" || rc=$?
  case "$rc" in
    0) ;;
    1) lost=1 ;;
    *) printf '경고: 호출 세션 생존을 판정할 수 없습니다 — 그대로 큐에 넣습니다\n' >&2 ;;
  esac

  pq_lock || { printf '큐 락 획득 실패 — 잠시 뒤 다시 시도하십시오\n' >&2; return 1; }
  _pq_dir_fill || { pq_unlock; return 1; }
  # 같은 slug 의 끝난 요청이 큐 폴더에 있으면 새 요청을 쓰기 전에 보관한다(알리지 않았어도 — 전에도 다시 요청하면 덮어써
  #   알리지 않았다). 이 변경 전 코드의 감시가 처음 정리 뒤에 남긴 조각(_pq_is_stray)도 여기서 옮긴다. 옮기지 못하면 지난
  #   기록을 덮어쓰지 않도록 요청을 받지 않는다. 현재 요청은 큐 폴더의 것만 본다.
  if _pq_file_fields "$_PQ_DIR_VAL/$slug.req"; then
    if [[ "$_PQ_FS" == done ]]; then
      _pq_archive_file "$_PQ_DIR_VAL/$slug.req" "$slug" || keepfail=1
    elif _pq_is_stray "$slug"; then
      _pq_park_stray "$slug" || keepfail=1
    fi
    if [[ "$keepfail" -eq 1 ]]; then
      pq_unlock
      printf '요청하지 않았습니다 — 같은 slug 의 지난 기록(%s)을 보관 폴더(%s)로 옮기지 못했습니다. 쓰기 권한을 확인한 뒤 다시 요청하십시오\n' "$_PQ_DIR_VAL/$slug.req" "$_PQ_DIR_VAL/done/$slug" >&2
      return 1
    fi
  fi
  rc=0
  if [[ -f "$_PQ_DIR_VAL/$slug.req" ]]; then cur="$(_pq_state_of "$slug")" || rc=$?; else rc=1; fi
  if [[ "$rc" -eq 3 ]]; then pq_unlock; return 3; fi
  if [[ "$rc" -eq 0 ]]; then
    case "$cur" in
      granted|running|partial)
        pq_unlock
        printf '이미 %s 상태의 요청이 있습니다 — 중복 요청하지 않습니다\n' "$(pq_label "$cur")"
        return 1 ;;
    esac
  fi
  if [[ "$lost" -eq 1 ]]; then
    if [[ "$mode" == auto && -z "$PQ_BP_GITLINK$PQ_BP_REVIEW" ]]; then
      if why="$(_pq_auto_eligible "$slug")"; then
        [[ "$rc" -eq 0 ]] && pq_set "$slug" state=cancelled "reason=호출 세션 소실 — publish_approval=auto 라 큐를 거치지 않고 발행"
        pq_unlock
        _pq_auto_notice "호출 세션 소실"
        return 12
      fi
      autowhy="$why"
    fi
    _pq_write_request "$slug" user-approval "호출 세션 소실" "$backend" "$cid" "$frb" "$head"
    pq_unlock
    [[ -n "$autowhy" ]] && printf '자동 발행하지 않습니다 — %s\n' "$autowhy"
    printf '호출 세션이 사라졌습니다 — 사용자에게 승인을 물으십시오. 승인되면 rd publish approve %s 뒤 rd publish run 을 실행합니다\n' "$slug"
    bp="$(_pq_bypass_text "$slug")"
    [[ -n "$bp" ]] && printf '%s\n' "$bp"
    return 11
  fi
  _pq_write_request "$slug" requested "" "$backend" "$cid" "$frb" "$head"
  # 요청 때 알린 감시 공백은 기록해 두어, 같은 공백으로 wait 가 곧바로 다시 끝나지 않게 한다.
  if ! pq_watch_snapshot; then
    wm="$(_pq_watch_warning_text)"
    pq_set "$slug" "watch-warned=$_PQ_WS_AT"
  fi
  pq_unlock
  printf '요청했습니다: %s\n' "$slug"
  bp="$(_pq_bypass_text "$slug")"
  [[ -n "$bp" ]] && printf '%s\n' "$bp"
  [[ -n "$wm" ]] && printf '%s\n' "$wm"
  printf '다음 행동: rd publish wait 를 백그라운드로 실행해 허가를 기다리십시오\n'
  return 0
}

# ---------------------------------------------------------------- next (D6)

pq_cmd_next() {
  local main common slot best="" bestseq="" s seq st rc corrupt=0 d bp i why
  # --expect <slug> [--head <커밋>]: 가장 앞 요청이 그 slug(와 그 head)일 때만 허가한다(goal-loop spec D4 — 독립 검증을
  #   통과한 요청에만 허가가 적용되게 한다). 옵션이 없으면 종전과 같다.
  local expect="" exhead="" bhead
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --expect) [[ $# -ge 2 && -n "$2" ]] || { printf 'next: --expect 에 slug 가 필요합니다\n' >&2; return 2; }; expect="$2"; shift 2 ;;
      --head) [[ $# -ge 2 && -n "$2" ]] || { printf 'next: --head 에 커밋이 필요합니다\n' >&2; return 2; }; exhead="$2"; shift 2 ;;
      *) printf 'next: 알 수 없는 인자 %s (사용법: rd publish next [--expect <slug> [--head <커밋>]])\n' "$1" >&2; return 2 ;;
    esac
  done
  [[ -z "$exhead" || -n "$expect" ]] || { printf 'next: --head 는 --expect 와 함께 씁니다\n' >&2; return 2; }
  main="$(_pq_main_checkout)" || { printf '기본 체크아웃을 찾을 수 없습니다 — 판정 불가\n' >&2; return 3; }
  common="$(_pq_base_gitdir)"
  if [[ -f "$common/MERGE_HEAD" ]]; then
    printf '허가하지 않습니다 — 기본 체크아웃에 병합이 진행 중입니다 (MERGE_HEAD)\n'
    return 1
  fi
  if [[ -n "$(git -C "$main" status --porcelain 2>/dev/null)" ]]; then
    printf '허가하지 않습니다 — 기본 체크아웃에 미커밋 변경이 있습니다\n'
    return 1
  fi
  d="$(pq_dir)" || return 1
  pq_lock || { printf '큐 락 획득 실패 — 잠시 뒤 다시 시도하십시오\n' >&2; return 1; }
  # 오래된 done 과 이 변경 전 코드의 감시가 남긴 조각을 먼저 옮긴다 — 조각이 손상으로 읽혀 허가를 막지 않게.
  _pq_prune_done held
  if [[ -f "$d/ACTIVE" ]]; then
    rc=0
    slot="$(_pq_slot_check)" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
      pq_unlock
      return 3
    fi
    st="$(_pq_state_of "$slot" 2>/dev/null)"
    pq_unlock
    # 허가됨·부분 완료는 그 요청의 run 이 슬롯을 풀어야 하므로, 어디서 무엇을 하면 풀리는지(_pq_next_action)를 붙인다.
    if [[ "$st" == partial || "$st" == granted ]]; then
      printf '허가하지 않습니다 — 앞 요청 %s 가 %s 입니다 (%s)\n' "$slot" "$(pq_label "$st")" "$(_pq_next_action "$slot" "$st")"
    else
      printf '허가하지 않습니다 — 앞 요청 %s 가 %s 입니다\n' "$slot" "$(pq_label "$st")"
    fi
    return 1
  fi
  _pq_scan_reqs "$d"
  i=0
  while (( i < _PQ_RN )); do
    s="${_PQ_RSLUG[i]}"; st="${_PQ_RSTATE[i]}"; seq="${_PQ_RSEQ[i]}"
    i=$((i+1))
    # 손상 판정은 _pq_state_of 와 같은 기준이다. 사유 문구(stderr)는 그 함수가 낸다.
    if ! _pq_state_valid "$st"; then corrupt=1; _pq_state_of "$s" >/dev/null; continue; fi
    [[ "$st" == requested ]] || continue
    case "$seq" in ''|*[!0-9]*) seq=0 ;; esac
    if [[ -z "$best" ]] || (( seq < bestseq )); then best="$s"; bestseq="$seq"; fi
  done
  # 읽지 못한 요청 파일은 순번을 알 수 없다 — 건너뛰고 뒤 요청을 허가하면 발행 순서가 알림 없이 바뀌므로 손상과 같이 멈춘다.
  i=0
  while (( i < ${#_PQ_RUNREAD[@]} )); do
    printf '요청 파일 %s 의 내용을 읽을 수 없습니다 — 판정 불가. 읽기 권한을 고치거나 파일을 삭제하십시오\n' "${_PQ_RUNREAD[i]}" >&2
    i=$((i+1))
  done
  if [[ "$corrupt" -eq 1 || "$i" -gt 0 ]]; then
    pq_unlock
    if [[ "$corrupt" -eq 1 && "$i" -gt 0 ]]; then why="손상되었거나 읽을 수 없는"
    elif [[ "$i" -gt 0 ]]; then why="읽을 수 없는"
    else why="손상된"; fi
    printf '허가하지 않습니다 — %s 요청 파일이 있어 순서를 보장할 수 없습니다 (판정 불가). 위 파일을 직접 고치거나 삭제하십시오\n' "$why"
    return 3
  fi
  if [[ -z "$best" ]]; then
    pq_unlock
    printf '허가할 요청 없음\n'
    return 1
  fi
  if [[ -n "$expect" ]]; then
    bhead="$(pq_get "$best" head || true)"
    if [[ "$best" != "$expect" ]]; then
      pq_unlock
      printf '허가하지 않습니다 — 가장 앞의 요청은 %s (head %s) 입니다. 기대한 요청 %s 이 아닙니다\n' "$best" "${bhead:0:7}" "$expect"
      return 1
    fi
    if [[ -n "$exhead" && "$bhead" != "$exhead" ]]; then
      pq_unlock
      printf '허가하지 않습니다 — 요청 %s 의 head 가 %s 입니다. 기대한 커밋 %s 이 아닙니다(요청이 바뀌었습니다)\n' "$best" "${bhead:0:7}" "${exhead:0:7}"
      return 1
    fi
  fi
  _pq_commit "$best" set state=granted reason=
  bp="$(_pq_bypass_text "$best")"
  printf '허가했습니다: %s%s\n' "$best" "${bp:+ — $bp}"
  _pq_dup_unverified_note "$best"
  return 0
}

# ---------------------------------------------------------------- approve (D4·D13)

pq_cmd_approve() {
  local slug="${1:-}" st rc=0 d slot bp
  if [[ -z "$slug" ]]; then
    slug="$(_pq_current_slug)" || { printf 'slug 를 정할 수 없습니다 — rd publish approve <slug>\n' >&2; return 2; }
  fi
  _pq_slug_ok "$slug" || { printf '올바르지 않은 slug: %s\n' "$slug" >&2; return 2; }
  d="$(pq_dir)" || return 1
  pq_lock || { printf '큐 락 획득 실패 — 잠시 뒤 다시 시도하십시오\n' >&2; return 1; }
  st="$(_pq_state_of "$slug")" || rc=$?
  if [[ "$rc" -eq 3 ]]; then pq_unlock; return 3; fi
  if [[ "$rc" -ne 0 ]]; then pq_unlock; printf '승인할 요청 없음: %s\n' "$slug"; return 1; fi
  if [[ "$st" != user-approval ]]; then
    pq_unlock
    printf '승인할 수 없습니다 — %s 는 %s 상태입니다 (사용자 승인 대상만 승인)\n' "$slug" "$(pq_label "$st")"
    return 1
  fi
  if [[ -f "$d/ACTIVE" ]]; then
    slot="$(pq_slot_get)"
    pq_unlock
    printf '승인할 수 없습니다 — 앞 요청 %s 가 허가 슬롯을 쥐고 있습니다\n' "${slot:-손상된 슬롯}"
    return 1
  fi
  _pq_commit "$slug" set state=granted reason=
  printf '승인했습니다: %s — rd publish run 을 실행하십시오\n' "$slug"
  bp="$(_pq_bypass_text "$slug")"
  [[ -n "$bp" ]] && printf '%s\n' "$bp"
  _pq_dup_unverified_note "$slug"
  return 0
}

# ---------------------------------------------------------------- run (D8)

# 재검증 (AC14). <mode> granted 면 a~e, partial 이면 a·b·d. 실패 사유 한 줄을 stdout 에 내고 rc 1.
_pq_reverify() {  # <slug> <mode> <head>
  local slug="$1" mode="$2" head="$3" st dirty def now_head main common conflicts rc wtp
  st="$(cd "${project_root:-$PWD}" && bash rd-workflow/scripts/rd task status 2>/dev/null | head -1)"
  if [[ "$st" != "아카이브 보류" ]]; then printf 'Status 가 %s 입니다 (아카이브 보류 필요)\n' "${st:-읽을 수 없음}"; return 1; fi
  dirty="$(git -C "${project_root:-$PWD}" status --porcelain 2>/dev/null)" || { printf '작업 worktree 상태를 읽을 수 없습니다\n'; return 1; }
  [[ -z "$dirty" ]] || { printf '작업 worktree 에 미커밋 변경이 있습니다\n'; return 1; }
  if [[ "$mode" == granted ]]; then
    now_head="$(git -C "${project_root:-$PWD}" rev-parse HEAD 2>/dev/null)"
    [[ -n "$head" && "$now_head" == "$head" ]] || { printf '작업 브랜치 HEAD 가 요청 때와 다릅니다 — 다시 요청하십시오\n'; return 1; }
  fi
  # 대상 브랜치: 요청에 적은 값과 지금 작업 worktree 의 값이 같아야 한다(goal-loop spec D4).
  local req_tb
  req_tb="$(pq_get "$slug" target-branch || true)"
  rd_goal_ctx_fill "${project_root:-$PWD}" 2>/dev/null || { printf '대상 브랜치를 판정할 수 없습니다 (task-state 의 target-branch 와 루프 기록을 확인하십시오)\n'; return 1; }
  [[ "$req_tb" == "$RD_GOAL_BRANCH" ]] || { printf '대상 브랜치 불일치 — 요청은 %s, 지금 작업 worktree 는 %s 입니다. 다시 요청하십시오\n' "${req_tb:-저장소 기본 브랜치}" "${RD_GOAL_BRANCH:-저장소 기본 브랜치}"; return 1; }
  main="$(_pq_main_checkout)" || { printf '기본 체크아웃을 찾을 수 없습니다\n'; return 1; }
  common="$(_pq_base_gitdir)"
  [[ ! -f "$common/MERGE_HEAD" ]] || { printf '기본 체크아웃에 병합이 진행 중입니다 (MERGE_HEAD)\n'; return 1; }
  [[ -z "$(git -C "$main" status --porcelain 2>/dev/null)" ]] || { printf '기본 체크아웃에 미커밋 변경이 있습니다\n'; return 1; }
  if [[ "$mode" == granted ]]; then
    def="$(_pq_default_branch)" || { printf '기본 브랜치를 정할 수 없습니다\n'; return 1; }
    conflicts="$(pq_conflict_gate "$slug" "$def" "$head")"; rc=$?
    if [[ "$rc" -eq 1 ]]; then
      printf '기본 브랜치(%s)와 병합 충돌: %s\n' "$def" "$(printf '%s' "$conflicts" | tr '\n' ' ')"
      wtp="$(pq_get "$slug" worktree || true)"
      rd_merge_conflict_guide '' "$(pq_get "$slug" fr-branch || true)" "$def" "${wtp:-${project_root:-$PWD}}"
      return 1
    elif [[ "$rc" -ne 0 ]]; then printf '병합 충돌 사전 확인을 판정할 수 없습니다\n'; return 1; fi
  fi
  return 0
}

# 발행 증거 판정 (작업 worktree 의 저장소 기준). stdout: in-progress|needs-verify|cleanup-pending, 실패 rc 3.
_pq_evidence() {  # <slug>
  local head def mode
  head="$(pq_get "$1" head)"
  [[ -n "$head" ]] || return 3
  git -C "${project_root:-$PWD}" cat-file -e "${head}^{commit}" 2>/dev/null || return 3
  def="$(_pq_default_branch)" || return 3
  [[ -n "$def" ]] || return 3
  mode="$(cd "${project_root:-$PWD}" && detect_remote_mode 2>/dev/null)" || mode=local-only
  (cd "${project_root:-$PWD}" && tasks_publish_evidence "$1" "$head" "$def" "$mode") || return 3
}

# PR 방식(archive_publish: pr) 발행이 PR 을 올린 직후인가 (spec D3a). 색인 pr-head 가 fr 끝과 같고, pr-url 이 있고,
# pr-sent(P9 가 성공한 발행의 head)가 pr-head 와 같을 때만 참이다. pr-head 는 정리 커밋을 만든 P7 에서 push·P9 보다
# 먼저 기록되므로 P8·P9 실패·중단 뒤에도 남고, 재발행이면 이전 발행의 pr-url 도 남는다 — 그래서 pr-sent 로 이번 발행의
# P9 성공을 확인한다. 이 판정은 tasks_publish_evidence 가 in-progress 를 낸 경우에만 부른다.
# 하위 셸에서 source 하므로 큐의 셸 옵션·함수를 오염시키지 않는다.
_pq_pr_waiting() {  # <slug>
  (
    set +e +u
    cd "${project_root:-$PWD}" || exit 1
    project_root="$PWD"; export project_root
    source "$_PQ_SELF_DIR/_team_publish_common.sh" >/dev/null 2>&1 \
      && source "$_PQ_SELF_DIR/_direct_pr_common.sh" >/dev/null 2>&1 || exit 1
    dpr_pr_waiting "$1" "fr/$1" || exit 1
    # 이번 발행의 P9(PR 생성·갱신)가 성공했어야 합니다 — pr-head 는 P7 에서 push·P9 보다 먼저 바뀝니다.
    [[ -n "$(dpr_index_get "$1" pr-url 2>/dev/null)" ]] || exit 1
    [[ "$(dpr_index_get "$1" pr-sent 2>/dev/null)" == "$(dpr_index_get "$1" pr-head 2>/dev/null)" ]]
  ) 2>/dev/null
}

# --no-worktree 배치 (FR no-worktree-publish-run-ff-misjudge). 작업 worktree 가 기본 체크아웃 자신이고 그 체크아웃이 이 작업의
#   fr 브랜치(fr/<slug>)이면 그 브랜치를 stdout 에 내고 rc 0. archive.sh 는 기본 체크아웃이 병합할 기본 브랜치에 있어야 하므로
#   run 이 기본 브랜치로 바꾼 뒤 --task 로 부른다(PROMOTE.md 「--no-worktree 작업의 마감 경로」). 아니면 rc 1.
_pq_nowt_branch() {  # <slug>
  local wt="${project_root:-$PWD}" frb main cur
  frb="$(state_read_field fr-branch 2>/dev/null)"
  [[ "$frb" == "fr/$1" ]] || return 1
  main="$(_pq_main_checkout)" || return 1
  [[ "$(cd "$wt" 2>/dev/null && pwd -P)" == "$(cd "$main" 2>/dev/null && pwd -P)" ]] || return 1
  cur="$(git -C "$wt" symbolic-ref -q --short HEAD 2>/dev/null)" || return 1
  [[ "$cur" == "$frb" ]] || return 1
  printf '%s\n' "$frb"
}

# --no-worktree 배치에서 발행이 끝나지 않았을 때(실패·부분 완료) 기본 체크아웃을 fr 브랜치로 되돌린다. 그 자리의 다음
#   rd publish request·run 이 task-state 로 작업을 정하게 하려는 것이다. 병합이 진행 중이거나 미커밋 변경이 있으면 되돌리지 않고 안내만 한다.
_pq_nowt_restore() {  # <worktree> <fr-branch>
  local wt="$1" frb="$2" gd cur
  cur="$(git -C "$wt" symbolic-ref -q --short HEAD 2>/dev/null)" || cur="detached HEAD"
  [[ "$cur" == "$frb" ]] && return 0
  gd="$(git -C "$wt" rev-parse --absolute-git-dir 2>/dev/null)" || gd=""
  if [[ -n "$gd" && ! -f "$gd/MERGE_HEAD" && -z "$(git -C "$wt" status --porcelain 2>/dev/null)" ]] \
     && git -C "$wt" switch -q "$frb" >/dev/null 2>&1; then
    printf '기본 체크아웃(%s)을 작업 브랜치(%s)로 되돌렸습니다\n' "$wt" "$frb"
    return 0
  fi
  printf '기본 체크아웃(%s)이 %s 에 남아 있습니다 — 진행 중인 병합·미커밋 변경을 정리한 뒤 작업 브랜치로 되돌리고(git -C %s switch %s) 이어 가십시오\n' \
    "$wt" "$cur" "$(_pq_shq "$wt")" "$frb"
  return 0
}

pq_cmd_run() {
  local slug st rc=0 from token mypid wt why arc_rc nowt_fr=""
  slug="$(_pq_current_slug)" || { printf 'slug 를 정할 수 없습니다 — 작업 worktree 에서 실행하십시오\n' >&2; return 2; }
  _pq_slug_ok "$slug" || { printf '올바르지 않은 slug: %s\n' "$slug" >&2; return 2; }
  pq_lock || { printf '큐 락 획득 실패 — 잠시 뒤 다시 시도하십시오\n' >&2; return 1; }
  st="$(_pq_state_of "$slug")" || rc=$?
  if [[ "$rc" -eq 3 ]]; then pq_unlock; return 3; fi
  if [[ "$rc" -ne 0 ]]; then pq_unlock; printf '발행 요청이 없습니다: %s — 먼저 rd publish request\n' "$slug"; return 1; fi
  case "$st" in
    granted|partial)
      if [[ "$(pq_slot_get)" != "$slug" ]]; then
        pq_unlock; printf '발행할 수 없습니다 — 허가 슬롯이 %s 의 것이 아닙니다\n' "$slug"; return 1
      fi ;;
    running)
      mypid="$(pq_get "$slug" run-pid)"
      pq_unlock; printf '이미 발행 중입니다 (pid %s)\n' "${mypid:-?}"; return 1 ;;
    cancelled) pq_unlock; printf '취소된 요청입니다 — 필요하면 rd publish request\n'; return 1 ;;
    *) pq_unlock; printf '발행할 수 없습니다 — %s 는 %s 상태입니다\n' "$slug" "$(pq_label "$st")"; return 1 ;;
  esac
  from="$st"
  token="$(date +%s)-$$-$RANDOM"
  _PQ_RUN_PG=-
  _pq_shield pq_set "$slug" state=running "run-pid=$$" "run-token=$token" "archive-pgid=" "run-from=$from" reason= notified=
  _pq_shield pq_unlock

  why="$(_pq_reverify "$slug" "$from" "$(pq_get "$slug" head)")" || { _pq_shield _pq_run_unstarted "$slug" "$from" "$why"; return 1; }

  wt="${project_root:-$PWD}"
  # --no-worktree 배치면 _exec 가 기본 체크아웃을 기본 브랜치로 바꾼 뒤 archive.sh --task 로 발행한다(재검증은 fr 브랜치에서 마쳤다).
  #   전환은 _exec 가 이 파일을 다 읽은 뒤에 한다. 여기서 바꾸면 _exec 가 기본 브랜치 판의 이 파일을 읽어, 그 판이 --task 를
  #   모르면 대상 없이 archive.sh 를 부른다.
  nowt_fr="$(_pq_nowt_branch "$slug")" || nowt_fr=""
  : >"$(pq_dir)/$slug.log"
  [[ "$_PQ_INT" -eq 0 ]] || { _pq_shield _pq_run_unstarted "$slug" "$from" ""; return 1; }
  set -m
  bash "${BASH_SOURCE[0]}" _exec "$slug" "$token" ${nowt_fr:+--task} &
  local epid=$! n_int
  _PQ_RUN_PG="$epid"
  set +m
  [[ "$_PQ_INT" -eq 0 ]] || kill -INT -- "-$epid" 2>/dev/null
  # INT 를 받으면 wait 가 발행보다 먼저 돌아온다 — 발행이 끝날 때까지 다시 기다린다.
  while :; do
    n_int="$_PQ_INT"
    wait "$epid"; arc_rc=$?
    [[ "$_PQ_INT" -gt "$n_int" ]] || break
  done
  _PQ_RUN_PG=-
  _pq_shield _pq_run_finish "$slug" "$arc_rc" "$wt" "$nowt_fr"
}

# archive 를 띄우지 않고 끝내는 run 의 상태를 적는다. INT 로 멈췄으면 허가(또는 부분 완료)와 슬롯을 그대로 돌려놓는다.
_pq_run_unstarted() {  # <slug> <from> <재검증 실패 사유>
  local slug="$1" from="$2" why="$3"
  pq_lock || { printf '큐 락 획득 실패 — 상태가 running 으로 남았습니다. rd publish recover %s\n' "$slug" >&2; return 1; }
  if [[ "$_PQ_INT" -gt 0 ]]; then
    pq_set "$slug" "state=$from" "run-token=" "reason=발행을 시작하기 전에 Ctrl-C 로 멈춤"
    pq_unlock
    printf '발행을 시작하지 않고 멈췄습니다 — 요청은 %s 상태 그대로입니다. 이어 가려면 rd publish run\n' "$(pq_label "$from")"
    return 1
  fi
  if [[ "$from" == partial ]]; then
    pq_set "$slug" state=partial "run-token=" "reason=재검증 실패: $why"
  else
    pq_set "$slug" state=failed "run-token=" "reason=재검증 실패: $why"
    [[ "$(pq_slot_get)" == "$slug" ]] && pq_slot_clear
  fi
  pq_unlock
  printf '발행하지 않았습니다 — 재검증 실패: %s\n' "$why"
  return 1
}

# archive 가 끝난 뒤 발행 증거로 결과를 정해 큐에 적는다.
_pq_run_finish() {  # <slug> <archive 종료 코드> <작업 worktree> <--no-worktree 배치의 fr 브랜치>
  local slug="$1" arc_rc="$2" wt="$3" nowt_fr="$4" ev lastline hint
  # 출력 로그를 나르는 tee 가 마저 비울 때까지 기다린다. archive 가 끝나면 그 프로세스 그룹에는 tee 만
  # 남으므로 그룹이 비는 시점이 곧 tee 종료다. 부하가 높으면 tee 가 2초 가까이 걸려(실측) 상한은
  # 넉넉히 30초로 두고, 상한은 출력을 쥔 채 남은 프로세스 때문에 발행이 끝없이 멈추지 않게 하는 용도다.
  local pgw pgn=0 drained=1 logf
  logf="$(pq_dir)/$slug.log"
  pgw="$(pq_get "$slug" archive-pgid)"
  case "$pgw" in ''|*[!0-9]*) ;; *)
    while kill -0 -- "-$pgw" 2>/dev/null; do
      (( pgn < 300 )) || { drained=0; break; }
      # 2초를 넘기면 멈춘 것으로 보이지 않게 한 번 알린다 (stderr — archive 출력 로그에는 섞이지 않는다).
      (( pgn == 20 )) && printf 'archive 출력 기록이 끝나기를 기다립니다 (최대 30초) — 전체 출력: %s\n' "$logf" >&2
      sleep 0.1; pgn=$((pgn+1))
    done ;;
  esac
  lastline="$(grep -v '^[[:space:]]*$' "$logf" 2>/dev/null | tail -1)"
  # 상한에 닿으면 마지막 줄이 실제 마지막이 아닐 수 있다 — 전체 출력 위치를 함께 알린다.
  [[ "$drained" -eq 1 ]] || lastline="${lastline:+$lastline }(출력 기록이 끝나지 않았습니다 — 전체 출력: $logf)"

  ev="$(_pq_evidence "$slug")" || ev=""
  [[ "$ev" == in-progress ]] && _pq_pr_waiting "$slug" && ev=pr-waiting
  pq_lock || { printf '큐 락 획득 실패 — 상태가 running 으로 남았습니다. rd publish recover %s\n' "$slug" >&2; return 1; }
  case "$ev" in
    pr-waiting)
      pq_set "$slug" state=done "run-token=" reason=
      [[ "$(pq_slot_get)" == "$slug" ]] && pq_slot_clear
      pq_unlock; printf 'PR 발행 완료: %s — merge 뒤 bash rd-workflow/scripts/rd pr check --task %s --apply\n' "$slug" "$slug"; return 0 ;;
    cleanup-pending)
      pq_set "$slug" state=done "run-token=" "result-main=$(git -C "$wt" rev-parse "refs/heads/$(_pq_default_branch)" 2>/dev/null)" \
        "result-tag=$(git -C "$wt" tag --list "fr/*/${slug}" 2>/dev/null | sort | tail -1)" reason=
      [[ "$(pq_slot_get)" == "$slug" ]] && pq_slot_clear
      pq_unlock; printf '발행 완료: %s\n' "$slug"; return 0 ;;
    needs-verify)
      pq_set "$slug" state=partial "run-token=" "reason=병합됐으나 tag·push 미확인"
      pq_unlock; printf '부분 완료: 병합됐으나 tag·push 미확인 — rd publish run 으로 복구하십시오\n'
      [[ -z "$nowt_fr" ]] || _pq_nowt_restore "$wt" "$nowt_fr"
      return 1 ;;
    *)
      pq_set "$slug" state=failed "run-token=" "reason=archive.sh 종료 코드 ${arc_rc}${lastline:+ — $lastline}"
      [[ "$(pq_slot_get)" == "$slug" ]] && pq_slot_clear
      pq_unlock; printf '발행 실패: archive.sh 종료 코드 %s%s\n' "$arc_rc" "${lastline:+ — $lastline}"
      hint=""
      grep -q -e '--allow-gitlink-drop' "$(pq_dir)/$slug.log" 2>/dev/null && hint="$hint --allow-gitlink-drop \"<사유>\""
      grep -q -e '--force-skip-review-check' "$(pq_dir)/$slug.log" 2>/dev/null && hint="$hint --force-skip-review-check \"<사유>\""
      [[ -n "$hint" ]] && printf '큐 경로에서는 사람의 결정을 받은 뒤 rd publish request%s --basis "<날짜> <결정한 사람> — <한 말>" 로 다시 요청하십시오\n' "$hint"
      [[ -z "$nowt_fr" ]] || _pq_nowt_restore "$wt" "$nowt_fr"
      return 1 ;;
  esac
}

# 중간 실행기 (D8-3). 큐 락 안에서 running·토큰 확인 → archive-pgid 기록 → 락 해제 → archive 로 exec.
pq_cmd_exec() {  # <slug> <token> [--task]
  local slug="${1:-}" token="${2:-}" task_opt="${3:-}" st pg cmd
  PQ_BP_ARGS=()
  [[ -n "$slug" && -n "$token" ]] || return 1
  _pq_slug_ok "$slug" || return 1
  pq_lock || return 1
  st="$(_pq_state_of "$slug" 2>/dev/null)" || st=""
  if [[ "$st" != running || "$(pq_get "$slug" run-token)" != "$token" ]]; then
    pq_unlock
    printf '발행 진입을 거부합니다 — 요청 상태가 달라졌습니다 (rd publish status)\n' >&2
    return 1
  fi
  pg="$(ps -o pgid= -p $$ 2>/dev/null | tr -d ' ')"
  # 전용 프로세스 그룹을 기록하지 못하면 recover 가 실행 중인 발행을 알아보지 못한다 — 진입하지 않는다.
  case "$pg" in
    ''|*[!0-9]*)
      pq_unlock
      printf '발행 진입을 거부합니다 — 프로세스 그룹을 확인하지 못했습니다 (ps 실패)\n' >&2
      return 1 ;;
  esac
  pq_set "$slug" "archive-pgid=$pg"
  _pq_bypass_args "$slug"
  # --no-worktree 배치(run 이 기본 브랜치로 바꿈)는 그 체크아웃의 task-state 가 이 작업의 것이 아니므로 대상을 --task 로 정한다.
  [[ "$task_opt" == --task ]] && PQ_BP_ARGS=(--task "$slug" ${PQ_BP_ARGS[@]+"${PQ_BP_ARGS[@]}"})
  pq_unlock
  cd "${project_root:-$PWD}" || return 1
  # 출력은 터미널과 로그 파일 둘 다로 보낸다 (run 이 실패 사유에 마지막 줄을 남긴다).
  #   tee 는 INT 를 무시한다 — Ctrl-C 뒤 archive 가 내는 정리·안내까지 나른다.
  exec > >(trap '' INT; exec tee -a "$(pq_dir)/$slug.log") 2>&1
  # --no-worktree 배치: 이 파일을 다 읽은 지금 기본 체크아웃을 기본 브랜치로 바꾼다(run 이 재검증을 마쳤다). 못 바꾸면 archive 에 들어가지 않는다.
  if [[ "$task_opt" == --task ]]; then
    local def from_br sw=""
    from_br="$(git symbolic-ref -q --short HEAD 2>/dev/null)" || from_br="detached HEAD"
    def="$(_pq_default_branch)" || def=""
    if [[ -z "$def" ]] || ! sw="$(git switch -q "$def" 2>&1)"; then
      printf '발행하지 않았습니다 — 기본 체크아웃을 기본 브랜치(%s)로 바꾸지 못했습니다%s\n' "${def:-판정 불가}" "${sw:+: ${sw//$'\n'/ }}"
      return 1
    fi
    printf '%s\n' "--no-worktree 작업입니다 — 기본 체크아웃($PWD)을 작업 브랜치(${from_br})에서 기본 브랜치(${def})로 바꾸고 archive.sh --task ${slug} 로 발행합니다"
  fi
  if [[ -n "${RD_PQ_ARCHIVE:-}" ]]; then
    exec env -u project_root -u TASK_STATE_PATH "$RD_PQ_ARCHIVE" ${PQ_BP_ARGS[@]+"${PQ_BP_ARGS[@]}"}
  fi
  exec env -u project_root -u TASK_STATE_PATH bash rd-workflow/scripts/lifecycle/archive.sh ${PQ_BP_ARGS[@]+"${PQ_BP_ARGS[@]}"}
}

# ---------------------------------------------------------------- recover (D11)

# 부분 완료 요청의 판정 (큐 락 밖에서 부른다). 작업 worktree 가 있으면 run 으로 이어 가게 하고 상태를 바꾸지 않는다.
# worktree 가 없으면 발행 증거를 지금 체크아웃 기준으로 다시 판정한다 — 원격 조회가 늦어도 다른 큐 명령이 락을 기다리지
# 않게 판정은 락 밖에서 하고, 성공으로 바꿀 때만 락을 잡아 판정 전과 같은 요청(state·updated-at)인지 확인한다.
# 발행됐으면 성공으로 바꾸고 슬롯을 푼다.
# 발행되지 않았거나 확인하지 못했으면 상태·슬롯을 그대로 두고 cancel 을 안내한다(버리는 결정은 사람이 cancel 로 내린다).
# rc 0 성공으로 바꿈 / 1 바꾸지 않음 / 3 판정 불가.
_pq_recover_partial() {  # <slug>
  local slug="$1" ev rc=0 desc def wt u0 rmain rtag
  u0="$(pq_get "$slug" updated-at)"
  if ! _pq_wt_gone "$slug"; then
    printf '%s 는 %s 상태이고 작업 worktree 가 있습니다 — %s\n' "$slug" "$(pq_label partial)" "$(_pq_next_action "$slug" partial)"
    return 1
  fi
  ev="$(_pq_evidence "$slug")" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    printf '판정 불가 — %s 의 발행 증거를 확인할 수 없습니다 (작업 커밋 %s). 발행하지 않기로 했으면 rd publish cancel %s\n' \
      "$slug" "$(pq_get "$slug" head)" "$slug" >&2
    return 3
  fi
  [[ "$ev" == in-progress ]] && _pq_pr_waiting "$slug" && ev=pr-waiting
  case "$ev" in
    pr-waiting|cleanup-pending)
      def="$(_pq_default_branch)"
      wt="${project_root:-$PWD}"
      rmain=""; rtag=""
      if [[ "$ev" == cleanup-pending ]]; then
        rmain="$(git -C "$wt" rev-parse "refs/heads/$def" 2>/dev/null)"
        rtag="$(git -C "$wt" tag --list "fr/*/${slug}" 2>/dev/null | sort | tail -1)"
      fi
      pq_lock || { printf '큐 락 획득 실패 — 상태를 바꾸지 않았습니다. 잠시 뒤 rd publish recover %s\n' "$slug" >&2; return 1; }
      if [[ "$(_pq_state_of "$slug" 2>/dev/null)" != partial || "$(pq_get "$slug" updated-at)" != "$u0" ]]; then
        pq_unlock
        printf '판정하는 동안 요청이 바뀌었습니다 — 상태를 바꾸지 않았습니다. rd publish status %s 로 확인하십시오\n' "$slug"
        return 1
      fi
      _pq_commit "$slug" clear state=done "run-token=" reason= ${rmain:+"result-main=$rmain"} ${rtag:+"result-tag=$rtag"}
      if [[ "$ev" == pr-waiting ]]; then
        printf '복구: PR 발행이 이미 끝났습니다 — merge 뒤 bash rd-workflow/scripts/rd pr check --task %s --apply\n' "$slug"
      else
        printf '복구: 발행이 이미 끝났습니다 (성공) — worktree 없는 부분 완료를 성공으로 바꾸고 허가 슬롯을 풀었습니다\n'
      fi
      return 0 ;;
    # 원격이 응답하지 않아 확인하지 못한 경우도 여기로 온다 — 발행되지 않았다고 단정하지 않는다.
    needs-verify) desc='발행됐는지 확인하지 못했습니다 (병합됐으나 tag·push 미확인)' ;;
    *) desc='발행되지 않았습니다 (기본 브랜치에 병합되지 않음)' ;;
  esac
  printf '%s — 작업 worktree 가 없어 rd publish run 으로 이어 갈 수 없습니다\n' "$desc"
  printf '다음 행동: 원격에 발행됐을 수 있으면 git fetch origin 뒤 rd publish recover %s 로 다시 판정합니다. 아니면 발행을 마칠지 버릴지 사용자에게 묻습니다 — 버리기로 했으면 rd publish cancel %s\n' "$slug" "$slug"
  # 발행을 마저 하는 길도 알린다(worktree 를 다시 만들어 run).
  _pq_resume_hint "$slug"
  return 1
}

pq_cmd_recover() {
  local slug="${1:-}" st rc=0 pid pg err owner own_pid own_cmd own_slug lockf ev cmd
  if [[ -z "$slug" ]]; then
    slug="$(_pq_current_slug)" || { printf 'slug 를 정할 수 없습니다 — rd publish recover <slug>\n' >&2; return 2; }
  fi
  _pq_slug_ok "$slug" || { printf '올바르지 않은 slug: %s\n' "$slug" >&2; return 2; }
  pq_lock || { printf '큐 락 획득 실패 — 잠시 뒤 다시 시도하십시오\n' >&2; return 1; }
  st="$(_pq_state_of "$slug")" || rc=$?
  if [[ "$rc" -eq 3 ]]; then pq_unlock; return 3; fi
  if [[ "$rc" -ne 0 ]]; then pq_unlock; printf '복구할 요청 없음: %s\n' "$slug"; return 1; fi
  if [[ "$st" == partial ]]; then
    # 발행 증거 판정은 원격을 조회할 수 있으므로(태그 ls-remote) 큐 락을 놓고 한다 — 판정 뒤 다시 잡아 바뀌지 않았는지 본다.
    pq_unlock
    rc=0
    _pq_recover_partial "$slug" || rc=$?
    return "$rc"
  fi
  if [[ "$st" != running ]]; then
    pq_unlock
    printf '복구 대상이 아닙니다 — %s 는 %s 상태입니다 (복구 대상은 발행 중·부분 완료)\n' "$slug" "$(pq_label "$st")"
    return 1
  fi
  pid="$(pq_get "$slug" run-pid)"
  if _pq_pid_alive "$pid"; then
    # 살아 있는 pid 의 명령을 읽지 못하면 실행 종료의 증거가 아니다 — 슬롯을 그대로 둔다.
    if ! cmd="$(ps -o command= -p "$pid" 2>/dev/null)"; then
      pq_unlock; printf 'pid %s 가 살아 있으나 명령을 확인하지 못했습니다 — 판정 불가, 복구하지 않습니다\n' "$pid" >&2; return 3
    fi
    if [[ "$cmd" == *publish_queue.sh* ]]; then
      pq_unlock; printf '발행 명령이 실행 중입니다 (pid %s) — 복구하지 않습니다\n' "$pid"; return 1
    fi
  fi
  pg="$(pq_get "$slug" archive-pgid)"
  case "$pg" in
    '') ;;
    *[!0-9]*) pq_unlock; printf 'archive-pgid 값이 올바르지 않습니다 (%s) — 판정 불가\n' "$pg" >&2; return 3 ;;
    *)
      rc=0; err="$(kill -0 -- "-$pg" 2>&1)" || rc=$?
      if [[ "$rc" -eq 0 ]]; then
        pq_unlock; printf '발행 명령이 실행 중입니다 (archive 프로세스 그룹 %s) — 복구하지 않습니다\n' "$pg"; return 1
      elif [[ "$err" != *"No such process"* ]]; then
        pq_unlock; printf '프로세스 그룹 %s 확인 실패 (%s) — 판정 불가\n' "$pg" "$err" >&2; return 3
      fi ;;
  esac
  lockf="$(tasks_shared_dir)/tasks.lock/owner"
  if [[ -f "$lockf" ]]; then
    own_pid="$(_tasks_lock_owner_field "$lockf" pid || true)"
    own_cmd="$(_tasks_lock_owner_field "$lockf" cmd || true)"
    own_slug="$(_tasks_lock_owner_field "$lockf" slug || true)"
    if [[ "$own_cmd" == archive && "$own_slug" == "$slug" ]] && _pq_pid_alive "$own_pid"; then
      pq_unlock; printf '발행 명령이 실행 중입니다 (tasks 락 보유 pid %s) — 복구하지 않습니다\n' "$own_pid"; return 1
    fi
  fi
  rc=0
  ev="$(_pq_evidence "$slug")" || rc=$?
  if [[ "$rc" -ne 0 ]]; then pq_unlock; printf '판정 불가 — 발행 증거를 확인할 수 없습니다. 사용자 확인 필요\n' >&2; return 3; fi
  [[ "$ev" == in-progress ]] && _pq_pr_waiting "$slug" && ev=pr-waiting
  case "$ev" in
    pr-waiting)
      _pq_commit "$slug" clear state=done "run-token=" reason=
      printf '복구: PR 발행이 이미 끝났습니다 — merge 뒤 bash rd-workflow/scripts/rd pr check --task %s --apply\n' "$slug" ;;
    cleanup-pending)
      _pq_commit "$slug" clear state=done "run-token=" reason=
      printf '복구: 발행이 이미 끝났습니다 (성공)\n' ;;
    needs-verify)
      _pq_commit "$slug" keep state=partial "run-token=" "reason=병합됐으나 tag·push 미확인"
      printf '복구: 부분 완료 — %s\n' "$(_pq_next_action "$slug" partial)" ;;
    in-progress)
      _pq_commit "$slug" clear state=requested "run-token=" "reason=발행 전 중단 — 다시 허가 필요"
      printf '복구: 발행 전에 중단됐습니다 — 요청됨으로 되돌렸습니다 (다시 허가 필요)\n' ;;
    *) pq_unlock; printf '판정 불가\n' >&2; return 3 ;;
  esac
  return 0
}

# ---------------------------------------------------------------- wait · watch (D9·D13)

# 소수 초 간격 값 검증. 비었거나 숫자가 아니면 기본값.
_pq_num() {  # <값> <기본>
  case "$1" in ''|*[!0-9.]*|*.*.*|.) printf '%s\n' "$2" ;; *) printf '%s\n' "$1" ;; esac
}

# --timeout 인자 파싱. stdout 초(정수). 기본값이 빈 값이면 --timeout 이 없을 때 빈 값(시한 없음)을 낸다.
_pq_timeout_arg() {  # <기본값> <args...>
  local t="$1"; shift
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --timeout) shift; t="${1:-}"; case "$t" in ''|*[!0-9]*) return 2 ;; esac ;;
      *) return 2 ;;
    esac
    shift
  done
  printf '%s\n' "$t"
}

# wait 가 요청의 새 상태를 보고한다.
_pq_wait_report() {  # <slug> <state>
  local slug="$1" st="$2" reason
  reason="$(_pq_reason "$slug")"
  case "$st" in
    # wait 가 기다리는 동안 worktree 의 체크아웃이 바뀌었을 수 있으므로 위치·체크아웃을 다시 보는 안내를 쓴다.
    granted) printf '허가됨: %s — %s\n' "$slug" "$(_pq_next_action "$slug" granted)" ;;
    user-approval) printf '사용자 승인 대상: %s%s — 사용자에게 승인을 받은 뒤 rd publish approve → rd publish run\n' "$slug" "${reason:+ ($reason)}" ;;
    *) printf '%s: %s%s → %s\n' "$slug" "$(pq_label "$st")" "${reason:+ ($reason)}" "$(_pq_next_action "$slug" "$st")" ;;
  esac
}

pq_cmd_wait() {
  local slug timeout poll chk since=0 st rc backend cid start alive why autowhy amode awarn
  timeout="$(_pq_timeout_arg 3600 "$@")" || { printf '사용법: rd publish wait [--timeout 초]\n' >&2; return 2; }
  slug="$(_pq_current_slug)" || { printf 'slug 를 정할 수 없습니다 — 작업 worktree 에서 실행하십시오\n' >&2; return 2; }
  _pq_slug_ok "$slug" || { printf '올바르지 않은 slug: %s\n' "$slug" >&2; return 2; }
  poll="$(_pq_num "${RD_PQ_POLL:-}" 2)"
  chk="$(_pq_num "${RD_PQ_CALLER_CHECK:-}" 60)"
  backend="$(tasks_index_get "$slug" caller-backend 2>/dev/null || true)"
  cid="$(tasks_index_get "$slug" caller-id 2>/dev/null || true)"
  start=$SECONDS
  while :; do
    rc=0
    st="$(_pq_state_of "$slug")" || rc=$?
    if [[ "$rc" -eq 3 ]]; then _pq_state_of "$slug" >/dev/null; return 3; fi
    if [[ "$rc" -ne 0 ]]; then printf '발행 요청이 없습니다: %s — 먼저 rd publish request\n' "$slug"; return 1; fi
    if [[ "$st" != requested ]]; then
      _pq_wait_report "$slug" "$st"
      return 0
    fi
    # 감시 생존은 처음과 호출 세션 확인 간격마다 본다. 감시가 없으면 그 공백을 아직 알리지 않았을 때만
    # 종료 코드 5 로 끝난다(요청 상태는 그대로). 이미 알린 공백이면 다시 띄운 wait 는 그대로 기다린다.
    if [[ "$since" == 0 ]] && ! pq_watch_snapshot; then
      if [[ "$(pq_get "$slug" watch-warned)" != "$_PQ_WS_AT" ]] && pq_lock; then
        if [[ "$(_pq_state_of "$slug" 2>/dev/null)" == requested ]]; then
          pq_set "$slug" "watch-warned=$_PQ_WS_AT"
          pq_unlock
          _pq_watch_warning_text
          printf '요청은 큐에 그대로 있습니다. 사용자에게 알린 뒤 rd publish wait 를 다시 백그라운드로 실행하십시오\n'
          return 5
        fi
        pq_unlock
        continue
      fi
    fi
    if (( SECONDS - start >= timeout )); then
      printf '대기 시간 초과 (%s초) — 호출 세션에 큐 확인을 요청하거나 사용자에게 알리십시오\n' "$timeout"
      return 4
    fi
    sleep "$poll"
    since="$(awk -v a="$since" -v b="$poll" 'BEGIN{print a+b}')"
    if awk -v a="$since" -v b="$chk" 'BEGIN{exit !(a>=b)}'; then
      since=0
      alive=0
      session_caller_alive "$backend" "$cid" || alive=$?
      if [[ "$alive" -eq 1 ]]; then
        pq_lock || { printf '큐 락 획득 실패 — 호출 세션 소실을 기록하지 못했습니다\n' >&2; return 1; }
        st="$(_pq_state_of "$slug" 2>/dev/null)" || st=""
        if [[ "$st" == requested ]]; then
          # publish_approval=auto · 저장된 우회 없음 — 작업 worktree 가 요청 때 그대로이고 자격(spec D2a)을 통과하면
          # 요청을 취소로 바꾸고 묻지 않고 발행(12)으로 보낸다. 아니면 지금처럼 사용자 승인 대상(11)과 사유.
          autowhy=""
          # 판정 경고(원격에서 auto 를 끈 경우 등)는 사용자 승인으로 넘어갈 때 함께 보인다 — 승인이 필요한 사유다.
          #   경고 줄이 먼저, 판정 값이 마지막 줄로 나온다.
          amode="$(pq_approval_mode 2>&1)" || rd_int_rc $?
          awarn="${amode%"${amode##*$'\n'}"}"; amode="${amode##*$'\n'}"
          if [[ "$amode" == auto && -z "$(pq_get "$slug" bypass-gitlink)$(pq_get "$slug" bypass-review)" ]]; then
            if [[ -n "$(git -C "${project_root:-$PWD}" status --porcelain 2>/dev/null)" ]]; then
              autowhy="작업 worktree 에 미커밋 변경이 있습니다"
            elif [[ "$(git -C "${project_root:-$PWD}" rev-parse HEAD 2>/dev/null)" != "$(pq_get "$slug" head)" ]]; then
              autowhy="작업 브랜치 HEAD 가 요청 때와 다릅니다"
            elif why="$(_pq_auto_eligible "$slug")"; then
              _pq_commit "$slug" clear state=cancelled "reason=호출 세션 소실 — publish_approval=auto 라 큐를 거치지 않고 발행"
              _pq_auto_notice "호출 세션 소실"
              return 12
            else
              autowhy="$why"
            fi
          fi
          _pq_commit "$slug" clear state=user-approval "reason=호출 세션 소실"
          [[ "$amode" != auto && -n "$awarn" ]] && printf '%s' "$awarn"
          [[ -n "$autowhy" ]] && printf '자동 발행하지 않습니다 — %s\n' "$autowhy"
          printf '호출 세션이 사라졌습니다 — 사용자에게 승인을 받은 뒤 rd publish approve %s → rd publish run\n' "$slug"
          _pq_bypass_text "$slug"
          return 11
        fi
        pq_unlock
      fi
    fi
  done
}

# 호출 세션용 사건 수집. stdout 에 사건 줄, 결과 사건은 큐 락 안에서 notified 기록.
# rc 0 사건 있음 / 1 없음.
_pq_watch_scan() {
  local d s st n sq got=0 slot nreq=0 first="" reason bp i action c1 tidy
  d="$(pq_dir)" || return 1
  # 오래된 done 은 알리지 않고 먼저 옮긴다(_PQ_DONE_KEEP) — 감시가 없던 사이에 끝난 지난 결과를 새삼 알리지 않는다.
  _pq_prune_done
  _pq_scan_reqs "$d"
  i=0
  while (( i < _PQ_RN )); do
    s="${_PQ_RSLUG[i]}"; st="${_PQ_RSTATE[i]}"; n="${_PQ_RNOTIFIED[i]}"; sq="${_PQ_RSEQ[i]}"
    i=$((i+1))
    _pq_state_valid "$st" || continue
    case "$st" in
      done|partial|failed|user-approval)
        if [[ "$n" != "$st" ]]; then
          # 사유·다음 행동·우회 안내를 읽기 전과 큐 락 안에서 요청 파일 체크섬을 비교한다 — 같은 번호 안에서도 재시도로
          #   사유가 바뀌므로, 바뀌었으면 지난 문구를 내지 않고 알림도 확정하지 않는다(다음 감시·훑기가 새 사유로 낸다).
          c1="$(cksum <"$d/$s.req" 2>/dev/null)" || continue
          reason="$(_pq_reason "$s")"
          bp=""; [[ "$st" == user-approval ]] && bp="$(_pq_bypass_text "$s")"
          # 이 감시가 알릴지는 큐 락 안에서 다시 확인해 정한다 — 다른 감시가 먼저 알렸거나 읽은 뒤 요청이 바뀌었으면
          #   알리지 않는다(_pq_claim_result).
          action="$(_pq_next_action "$s" "$st")"
          # 발행을 마친 탭 정리 대상 작업은 알림을 확정하는 같은 락 안에서 탭 정리 대기(tidy)에 올린다 — 아래 「탭 정리」 절.
          tidy=0; [[ "$st" == done ]] && _pq_tidy_eligible "$s" && tidy=1
          pq_lock || continue
          if [[ "$(cksum <"$d/$s.req" 2>/dev/null)" != "$c1" ]] || ! _pq_claim_result "$s" "$st" "$sq"; then pq_unlock; continue; fi
          [[ "$tidy" -eq 1 ]] && { _pq_tidy_add "$s" || tidy=0; }
          pq_unlock
          printf '발행 결과 %s: %s%s → %s\n' "$s" "$(pq_label "$st")" "${reason:+ ($reason)}" "$action"
          [[ -n "$bp" ]] && printf '  %s\n' "$bp"
          [[ "$tidy" -eq 1 ]] && printf '  탭 정리: 작업 세션이 입력 대기가 되면 다시 띄운 감시가 rd task list --close-tab-only %s 를 부릅니다\n' "$s"
          got=1
        fi ;;
      requested) nreq=$((nreq+1)); [[ -n "$first" ]] || first="$s" ;;
    esac
  done
  slot="$(pq_slot_get)"
  if [[ -z "$slot" && "$nreq" -gt 0 ]]; then
    # 첫 반복 뒤에 허가된 요청을 안내하지 않도록 지금 상태를 다시 읽는다.
    _pq_scan_reqs "$d"
    i=0
    while (( i < _PQ_RN )); do
      s="${_PQ_RSLUG[i]}"; st="${_PQ_RSTATE[i]}"
      i=$((i+1))
      [[ "$st" == requested ]] && { bp="$(_pq_bypass_text "$s")"; printf '발행 요청 %s%s — rd publish next 로 허가\n' "$s" "${bp:+ — $bp}"; }
    done
    got=1
  fi
  [[ "$got" -eq 1 ]]
}

# 시한은 --timeout 을 줄 때만 있다. 없으면 사건이 있을 때만 끝난다.
#   탭 정리 대기(tidy)는 RD_PQ_TIDY_POLL 초(기본 10)마다 본다. 정리를 부른 결과도 사건이다.
pq_cmd_watch() {
  local timeout poll start tpoll tnext=0
  timeout="$(_pq_timeout_arg '' "$@")" || { printf '사용법: rd publish watch [--timeout 초]\n' >&2; return 2; }
  poll="$(_pq_num "${RD_PQ_POLL:-}" 2)"
  tpoll="$(_pq_int "${RD_PQ_TIDY_POLL:-}" 10)"
  start=$SECONDS
  while :; do
    pq_beat watch || :
    if _pq_watch_scan; then
      printf '처리한 뒤 rd publish watch 를 다시 백그라운드로 실행하십시오\n'
      return 0
    fi
    if (( SECONDS >= tnext )); then
      tnext=$((SECONDS + tpoll))
      if _pq_tidy_pass; then
        printf '처리한 뒤 rd publish watch 를 다시 백그라운드로 실행하십시오\n'
        return 0
      fi
    fi
    if [[ -n "$timeout" ]] && (( SECONDS - start >= timeout )); then
      printf '변화 없음 — 다시 대기\n'
      return 4
    fi
    sleep "$poll"
  done
}

# ---------------------------------------------------------------- 탭 정리 (publish-watch-close-finished-tab)
#   발행을 마친 작업의 탭·worktree·로컬 브랜치는 기본 체크아웃의 rd task list 가 지연 정리한다(tasks_list.sh). 감시가
#   발행 결과 「성공」 을 알린 작업을 큐 폴더의 tidy 파일(<slug><TAB><올린 시각> 한 줄씩)에 올리고, 그 뒤의 감시 반복이
#   작업 탭의 세션이 입력 대기가 된 때 기본 체크아웃의 rd task list --close-tab-only <slug> 를 한 번 부른다. 탭을 닫을지는
#   session_tab_close_if_ended 의 정리 규칙(pane 하나, 모두 입력 대기, 입력창이 빔)이 그대로 정한다. 공유 감시 데몬을 쓰는
#   호출 세션은 rd publish tidy <slug> 로 같은 정리를 부른다(PUBLISH.md 「호출 세션의 몫」).
#   줄기 백엔드가 탭 정리 판정 동작(tidy_target·tidy_state — docs/guides/session-backends.md)을 가진 작업만 올린다. 그 동작이 없는
#   백엔드는 세션 상태를 볼 수 없어 지금처럼 사람·호출 세션의 rd task list 가 정리한다.

# 정수 초 값 검증. 비었거나 정수가 아니면 기본값.
_pq_int() {  # <값> <기본>
  case "$1" in ''|*[!0-9]*) printf '%s\n' "$2" ;; *) printf '%s\n' "$1" ;; esac
}

# 탭 정리 대상인지: 줄기 백엔드(색인 launch-backend)의 tidy_target 이 참이면 rc 0. 색인만 보고 세션은 조회하지 않는다
#   (herdr 는 탭이 기록된 작업). 백엔드 기록이 없거나 그 동작이 없는 백엔드는 대상이 아니다.
_pq_tidy_eligible() {  # <slug>
  local be
  be="$(tasks_index_get "$1" launch-backend 2>/dev/null)" || be=""
  session_backend_has "$be" tidy_target && session_backend_call "$be" tidy_target "$1"
}

# tidy 파일에 그 작업의 줄이 있는지. <slug> 가 비면 아무 줄이나. rc 0 있음 / 1 없음.
_pq_tidy_has() {  # [<slug>]
  _pq_dir_fill || return 1
  [[ -s "$_PQ_DIR_VAL/tidy" ]] || return 1
  awk -F'\t' -v s="${1:-}" '$1 != "" && (s == "" || ($1 "") == (s "")) {found=1} END {exit !found}' "$_PQ_DIR_VAL/tidy" 2>/dev/null
}

# tidy 파일에 올린다. 이미 있으면 그대로 둔다(처음 올린 시각이 기다림 상한의 기준이다). 호출부가 큐 락을 쥔다.
_pq_tidy_add() {  # <slug>
  local now
  _pq_tidy_has "$1" && return 0
  now="$(date +%s)" || return 1
  { printf '%s\t%s\n' "$1" "$now" >>"$_PQ_DIR_VAL/tidy"; } 2>/dev/null
}

# tidy 파일에서 그 작업의 줄을 집는다(지운다). 큐 락 안에서 지우므로 감시 여럿이 같은 작업의 정리를 두 번 부르지 않는다.
#   rc 0 집음 / 1 이미 없음(다른 감시가 집음)·락·쓰기 실패
_pq_tidy_take() {  # <slug>
  local f rc=1
  pq_lock || return 1
  if _pq_tidy_has "$1"; then
    _pq_tidy_called_add "$1" || :
    f="$_PQ_DIR_VAL/tidy"
    awk -F'\t' -v s="$1" '($1 "") != (s "")' "$f" >"$f.$$" 2>/dev/null && mv -f "$f.$$" "$f" && rc=0
    rm -f "$f.$$"
  fi
  pq_unlock
  return "$rc"
}

# 작업 탭의 세션이 아직 입력 대기가 아닌지. 줄기 백엔드의 tidy_state 가 busy 면 rc 0(다음 반복에 다시 본다), 그 밖
#   (ready·none, 그 동작이 없는 백엔드)이면 rc 1 — 닫을지는 정리 규칙이 정한다. busy·ready 의 기준은 백엔드 파일에 있다.
_pq_tidy_busy() {  # <slug>
  local be
  be="$(tasks_index_get "$1" launch-backend 2>/dev/null)" || be=""
  session_backend_has "$be" tidy_state || return 1
  [[ "$(session_backend_call "$be" tidy_state "$1")" == busy ]]
}

# 기본 체크아웃에서 rd task list --close-tab-only <slug> 를 부른다. stdout 에 출력 전부, rc 는 그 명령의 종료 코드.
_pq_tidy_tasks_list() {  # <slug>
  local main
  main="$(_pq_main_checkout)" || { printf '기본 체크아웃을 찾을 수 없습니다\n'; return 1; }
  [[ -f "$main/rd-workflow/scripts/rd" ]] || { printf '기본 체크아웃에 rd-workflow/scripts/rd 가 없습니다: %s\n' "$main"; return 1; }
  (cd "$main" && unset TASK_STATE_PATH && project_root="$main" bash rd-workflow/scripts/rd task list --close-tab-only "$1" </dev/null 2>&1)
}

# 정리를 부르고 그 작업의 줄(탭 닫음·정리됨·정리 보류·정리 부분 실패)만 낸다. <기다린 초> 를 주면 기다림 상한이 지나
#   그때 상태로 부른 것이다.
_pq_tidy_report() {  # <slug> [<기다린 초>]
  local out rc=0 lines
  out="$(_pq_tidy_tasks_list "$1")" || rc=$?
  if [[ -n "${2:-}" ]]; then
    printf '탭 정리 %s (세션이 %s초 안에 입력 대기가 되지 않아 지금 상태로 정리):\n' "$1" "$2"
  else
    printf '탭 정리 %s:\n' "$1"
  fi
  # 접두 비교는 문자열로 한다 — slug 의 . 을 정규식으로 읽거나, 이름이 앞부분만 같은 다른 작업의 줄을 고르지 않게.
  lines="$(printf '%s\n' "$out" | awk -v s="$1" '
    { sub(/^[ \t]+/, "") }
    {
      n = split("탭 닫음|정리됨|정리 보류|정리 부분 실패", p, "|")
      for (i = 1; i <= n; i++) {
        h = p[i] ": " s
        if (index($0, h) == 1 && (length($0) == length(h) || substr($0, length(h) + 1, 1) == " ")) { print; next }
      }
    }')"
  [[ -n "$lines" ]] && printf '%s\n' "$lines" | sed 's/^/  /'
  # 승인·질문 창 때문에 탭을 닫지 못했으면 이 정리는 다시 판정하지 않으므로, 답한 뒤 다시 정리하는 명령을 붙인다.
  if [[ "$lines" == *"승인·질문 창을 띄움"* ]]; then
    printf '  질문 창에 답한 뒤 기본 체크아웃에서 rd task list 를 다시 실행하면 탭을 닫습니다 (입력 대기를 기다렸다 정리하려면 rd publish tidy %s)\n' "$1"
  fi
  if [[ "$rc" -ne 0 ]]; then
    printf '  rd task list 실패 (종료 코드 %s): %s — 기본 체크아웃에서 rd task list 를 다시 실행하십시오\n' "$rc" "$(printf '%s\n' "$out" | awk 'NF{l=$0} END{print l}')"
  elif [[ -z "$lines" ]]; then
    printf '  이 작업의 정리 줄이 없습니다 — 기본 체크아웃에서 rd task list 로 상태를 확인하십시오\n'
  fi
  return 0
}

# tidy 파일을 한 번 훑는다. <slug> 를 주면 그 작업만 본다. 정리를 부른 작업이 있으면 rc 0(출력 있음), 없으면 1.
#   색인에서 빠진 작업은 다른 정리(rd task list·/fr do 마감)가 이미 끝낸 것이므로 출력 없이 지운다.
#   기다림 상한(RD_PQ_TIDY_WAIT 초, 기본 1800)이 지나면 세션 상태와 상관없이 한 번 부르고 지운다(보류 사유가 나온다).
_pq_tidy_pass() {  # [<slug>]
  local now lim s t got=0 n=0 i=0 ss=() ts=()
  _pq_tidy_has "${1:-}" || return 1
  now="$(date +%s)" || return 1
  lim="$(_pq_int "${RD_PQ_TIDY_WAIT:-}" 1800)"
  # 줄을 먼저 다 읽는다 — 아래에서 집기가 파일을 바꾸고 정리가 자식 프로세스를 띄우므로 파일을 열어 둔 채 돌지 않는다.
  while IFS=$'\t' read -r s t || [[ -n "$s" ]]; do ss[n]="$s"; ts[n]="$t"; n=$((n+1)); done <"$_PQ_DIR_VAL/tidy"
  while (( i < n )); do
    s="${ss[i]}"; t="${ts[i]}"; i=$((i+1))
    _pq_slug_ok "$s" || continue
    [[ -z "${1:-}" || "$s" == "$1" ]] || continue
    case "$t" in ''|*[!0-9]*) t="$now" ;; esac
    if [[ -z "$(tasks_index_get "$s" slug 2>/dev/null)" ]]; then _pq_tidy_take "$s" || :; continue; fi
    if (( now - t < lim )); then
      _pq_tidy_busy "$s" && continue
      _pq_tidy_take "$s" || continue
      _pq_tidy_report "$s"
    else
      _pq_tidy_take "$s" || continue
      _pq_tidy_report "$s" "$lim"
    fi
    got=1
  done
  [[ "$got" -eq 1 ]]
}

# 공유 데몬 경로의 탭 정리 빠뜨림 알림 (publish-tidy-skipped-stop-hook)
#   데몬은 정리를 부르지 않고 호출 세션이 rd publish tidy 로 부른다. 그 단계를 빠뜨리면 알 수 있게 성공 줄에 할 일을 적고,
#   전달을 확정할 때(큐 락 안) 아직 부르지 않은 작업을 tidy-due(<slug><TAB><요청 번호><TAB><전달한 시각>)에 올린다.
#   RD_PQ_TIDY_REMIND 초 뒤에도 남아 있으면 훑기가 한 번 다시 알리고, 전달을 확정하며 지운다(되풀이하지 않음).
#   정리를 부른 시각은 tidy-called(<slug><TAB><시각>)에 남긴다. 결과를 전달하기 전이나 확정하기 전에 불렀고 정리가 보류돼
#   색인 행이 남은 작업도 부른 것으로 보기 위해서다.

# 호출 세션이 부를 탭 정리가 남았는지: 색인이 정리 대기(발행 확인됨)인 탭 정리 대상이고, 정리가 도는 중(tidy 파일)이
#   아니며, 그 요청 뒤에 부른 기록이 없고, /fr do 의 감시 목록에 없음(그 줄기는 close.sh 가 정리한다). 정리 대기를 보는 것은 같은 slug 로 새로 띄운 작업과
#   merge 를 기다리는 PR 발행 작업을 빼기 위해서다.
_pq_tidy_needed() {  # <slug> <요청 번호>
  local main
  [[ "$(tasks_index_get "$1" state 2>/dev/null)" == cleanup-pending ]] || return 1
  _pq_tidy_eligible "$1" || return 1
  _pq_tidy_has "$1" && return 1
  _pq_tidy_called "$1" "$2" && return 1
  main="$(_pq_main_checkout)" || return 1
  ! awk -F'\t' -v s="$1" '($1 "") == (s "") {f=1} END {exit !f}' "$main/rd-workflow-workspace/.lifecycle/fr-do/active.tsv" 2>/dev/null
}

# 정리를 부른 시각을 남긴다(작업마다 마지막 한 줄). 발행이 확인된 작업만 남긴다. 호출부가 큐 락을 쥔다.
_pq_tidy_called_add() {  # <slug>
  local f="$_PQ_DIR_VAL/tidy-called" now rc=0
  [[ "$(tasks_index_get "$1" state 2>/dev/null)" == cleanup-pending ]] || return 0
  now="$(date +%s)" || return 1
  { { [[ ! -f "$f" ]] || awk -F'\t' -v s="$1" '($1 "") != (s "")' "$f"; } >"$f.$$" && printf '%s\t%s\n' "$1" "$now" >>"$f.$$" && mv -f "$f.$$" "$f"; } 2>/dev/null || rc=1
  rm -f "$f.$$"
  return "$rc"
}

# 그 요청 뒤에 정리를 불렀는지. 요청 번호는 요청한 시각(초) × 1000 부터 매긴다(_pq_write_request).
_pq_tidy_called() {  # <slug> <요청 번호>
  awk -F'\t' -v s="$1" -v q="${2:-0}" '($1 "") == (s "") && q + 0 < ($2 + 1) * 1000 {f=1} END {exit !f}' "$_PQ_DIR_VAL/tidy-called" 2>/dev/null
}

_pq_tidy_action() {  # <slug>
  printf '호출 세션이 bash rd-workflow/scripts/rd publish tidy %s 를 백그라운드로 실행(작업 탭·worktree 정리)' "$1"
}

# tidy-due 에서 그 작업의 줄을 지운다. <요청 번호> 를 주면 그 번호의 줄만. 호출부가 큐 락을 쥔다.
_pq_due_drop() {  # <slug> [<요청 번호>]
  local f="$_PQ_DIR_VAL/tidy-due" rc=0
  [[ -s "$f" ]] || return 0
  { awk -F'\t' -v s="$1" -v q="${2:-}" '!(($1 "") == (s "") && (q == "" || ($2 "") == (q "")))' "$f" >"$f.$$" && mv -f "$f.$$" "$f"; } 2>/dev/null || rc=1
  rm -f "$f.$$"
  return "$rc"
}

# 성공을 전달한 작업의 탭 정리가 남았으면 tidy-due 에 전달한 시각과 함께 올린다. 호출부가 큐 락을 쥔다.
_pq_due_add() {  # <slug> <요청 번호>
  local now
  _pq_tidy_needed "$1" "$2" || return 0
  now="$(date +%s)" && _pq_due_drop "$1" || return 1
  { printf '%s\t%s\t%s\n' "$1" "$2" "$now" >>"$_PQ_DIR_VAL/tidy-due"; } 2>/dev/null
}

# 전달하지 못한 묶음에서 이어받은 줄의 탭 정리 안내를 지금 상태에 맞춘다. 그사이 정리됐거나 같은 slug 로 새 작업을 띄웠을 수 있다.
#   재알림은 열쇠와 함께 걷어낸다(_pq_due_stage 가 tidy-due 에서 다시 만든다). 성공 줄은 다시 만들 수 없는 때가 있어(보관된 뒤
#   watchd-since 보다 먼저 끝난 결과) 줄과 열쇠를 두고, 정리가 더 남지 않았으면 명령만 뺀다. 쓰기 실패는 rc 6.
_pq_stage_renew() {  # <묶음 폴더>
  local line s q act
  [[ -f "$1/lines" ]] && grep -q 'rd publish tidy ' "$1/lines" 2>/dev/null || return 0
  { while IFS= read -r line || [[ -n "$line" ]]; do
      case "$line" in
        "$_PQ_REMIND_HEAD"*) continue ;;
        "발행 결과 "*"rd publish tidy "*)
          s="${line#발행 결과 }"; s="${s%%:*}"; q="${line##*\[요청 }"; q="${q%\]}"
          act="$(_pq_tidy_action "$s")"
          if ! _pq_tidy_needed "$s" "$q"; then line=${line/" · $act"/}; line=${line/"$act"/없음}; fi ;;
      esac
      printf '%s\n' "$line"
    done <"$1/lines" >"$1/lines.n" && mv -f "$1/lines.n" "$1/lines"; } 2>/dev/null || return 6
  [[ -f "$1/queue" ]] || return 0
  { awk '$1 != "@remind"' "$1/queue" >"$1/queue.n" && mv -f "$1/queue.n" "$1/queue"; } 2>/dev/null || return 6
}

# tidy-due 를 훑어 묶음 폴더에 담는다. 정리가 더 남지 않은 작업은 줄 없이 열쇠만 담아 확정 때 지운다. 묶음 쓰기 실패는 rc 6.
_pq_due_stage() {  # <묶음 폴더> <지금 epoch>
  local s q t lim line
  [[ -s "$_PQ_DIR_VAL/tidy-due" ]] || return 0
  lim="$(_pq_int "${RD_PQ_TIDY_REMIND:-}" 300)"
  while IFS=$'\t' read -r s q t <&3; do
    _pq_slug_ok "$s" || continue
    case "$t" in ''|*[!0-9]*) t=0 ;; esac
    line=""
    if _pq_tidy_needed "$s" "$q"; then
      (( $2 - t >= lim )) || continue
      line="$_PQ_REMIND_HEAD$s: 발행 성공을 알린 지 $(( ($2 - t) / 60 ))분이 지났는데 rd publish tidy 를 실행한 기록이 없습니다 → $(_pq_tidy_action "$s") [요청 $q]"
    fi
    _pq_stage_put "$1" "$line" "@remind $s $q" || return 6
  done 3<"$_PQ_DIR_VAL/tidy-due"
  return 0
}
_PQ_REMIND_HEAD="탭 정리 안 됨 "

# rd publish tidy [<slug>] [--timeout 초] — 공유 감시 데몬을 쓰는 호출 세션이 발행 결과 「성공」 줄을 처리할 때 부른다.
#   <slug> 를 주면 그 작업을 tidy 파일에 올리고, 감시와 같은 판정으로 기다렸다가 정리를 한 번 부른다. 탭 정리 대상이
#   아닌 작업은 세션 상태를 볼 수 없으므로 기다리지 않고 바로 부른다. <slug> 가 없으면 tidy 파일에 남은 작업을 모두 처리한다.
#   rc 0 끝남 / 4 --timeout 초과(남은 작업은 tidy 파일에 그대로) / 2 사용 오류 / 1 큐 락 실패
pq_cmd_tidy() {
  local slug="" timeout="" tsleep start any=0 use='사용법: rd publish tidy [<slug>] [--timeout 초]'
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --timeout) shift; timeout="${1:-}"; case "$timeout" in ''|*[!0-9]*) printf '%s\n' "$use" >&2; return 2 ;; esac ;;
      -*) printf '%s\n' "$use" >&2; return 2 ;;
      *) [[ -z "$slug" ]] || { printf '%s\n' "$use" >&2; return 2; }; slug="$1" ;;
    esac
    shift
  done
  tsleep="$(_pq_int "${RD_PQ_TIDY_POLL:-}" 10)"
  [[ "$tsleep" -gt 0 ]] || tsleep="$(_pq_num "${RD_PQ_POLL:-}" 2)"
  if [[ -n "$slug" ]]; then
    _pq_slug_ok "$slug" || { printf '올바르지 않은 slug: %s\n' "$slug" >&2; return 2; }
    if [[ -z "$(tasks_index_get "$slug" slug 2>/dev/null)" ]]; then
      printf '탭 정리 %s: 작업 색인에 없습니다 — 이미 정리됐습니다\n' "$slug"
      return 0
    fi
    if ! _pq_tidy_eligible "$slug"; then
      _pq_tidy_report "$slug"
      return 0
    fi
    pq_lock || { printf '큐 락 획득 실패 — 잠시 뒤 다시 시도하십시오\n' >&2; return 1; }
    _pq_tidy_add "$slug" || { pq_unlock; printf '탭 정리 대기에 올리지 못했습니다: %s\n' "$slug" >&2; return 1; }
    pq_unlock
  fi
  start=$SECONDS
  while :; do
    _pq_tidy_pass "$slug" && any=1
    _pq_tidy_has "$slug" || break
    if [[ -n "$timeout" ]] && (( SECONDS - start >= timeout )); then
      printf '탭 정리 대기 시간 초과 (%s초) — 세션이 아직 입력 대기가 아닙니다(작업 중이거나 승인·질문 창이 떠 있음). rd publish tidy %s 를 다시 실행하십시오\n' "$timeout" "$slug"
      return 4
    fi
    sleep "$tsleep"
  done
  if [[ -n "$slug" && "$any" -eq 0 ]]; then
    printf '탭 정리 %s: 다른 감시가 이 작업의 정리를 먼저 불렀습니다 — 결과는 그 감시의 출력에 있습니다\n' "$slug"
  fi
  return 0
}

# ---------------------------------------------------------------- scan (공유 감시 데몬용 발행 결과 수집, spec D5)
#   큐 폴더의 결과는 감시(_pq_watch_scan)와 같은 기준으로 고른다 — _pq_scan_reqs 로 읽고, 확정은 _pq_claim_result 로 한다.
#   끝난 지 _PQ_DONE_KEEP 이 지나 보관 폴더(done/<slug>/<번호>.req)로 옮긴 done 가운데 아직 알리지 않은 것도 전달한다
#   (사용자 결정 2026-12-10: 호출 세션이 한 시간 넘게 없어도 다음 세션이 받게). 보관본은 고치지 않으므로, 전달했거나
#   전달할 것이 아니라고 본 보관본은 큐 폴더의 watchd-seen(<slug>/<번호>.req 한 줄씩)에 남긴다. 데몬이 이 저장소를 처음
#   훑은 시각(watchd-since)보다 먼저 끝난 보관본은 전달하지 않는다 — 데몬을 쓰기 전의 지난 결과가 한꺼번에 오지 않게.

_PQ_UNSEEN=(); _PQ_UNSEEN_N=0
# 보관본 가운데 watchd-seen 에 없는 것의 상대 경로(<slug>/<번호>.req)를 글롭 순서로 _PQ_UNSEEN(건수 _PQ_UNSEEN_N)에 채운다.
#   watchd-seen 과의 대조는 awk 한 번(줄 전체가 같을 때만 같은 것)으로 한다 — 보관본마다 기록 전체를 한 문자열로 훑으면
#   보관본과 기록이 함께 쌓일수록 비용이 제곱으로 늘었다(5,000건에 scan --check 약 8초, 데몬의 훑기 약 17초).
#   watchd-seen 이 없거나 읽지 못하면 모두 기록에 없는 것으로 본다. 경로는 ENVIRON 으로 넘긴다(_pq_blocking_registration
#   과 같은 이유). 대조하지 못하면(awk 실패) rc 1 — 기록에 없는 보관본을 본 것으로 넘기지 않는다.
_pq_unseen_archives() {  # <큐 폴더>
  local d="$1" a n=0 out nf=0 rels
  rels=(); _PQ_UNSEEN=(); _PQ_UNSEEN_N=0
  for a in "$d"/done/*/*.req; do
    [[ -f "$a" ]] || continue
    rels[n]="${a#"$d"/done/}"; n=$((n+1))
  done
  [[ "$n" -gt 0 ]] || return 0
  out="$(printf '%s\n' "${rels[@]}" | PQ_SEEN="$d/watchd-seen" awk '
    BEGIN { f = ENVIRON["PQ_SEEN"]; while ((getline l < f) > 0) s[l] = 1 }
    !($0 in s)')" || return 1
  [[ -n "$out" ]] || return 0
  # 줄 단위로 나눈다. 글롭 확장은 잠시 끄고(set -f) 원래 상태로 돌린다.
  case "$-" in *f*) nf=1 ;; esac
  set -f
  local IFS=$'\n'
  _PQ_UNSEEN=($out)
  [[ "$nf" -eq 1 ]] || set +f
  _PQ_UNSEEN_N=${#_PQ_UNSEEN[@]}
}

# 알리지 않은 보관본을 하나씩 부른다: <콜백> <slug> <보관 파일 이름> <구분>. 구분은 deliver(전달할 결과) 또는
#   seen(전달하지 않을 것 — 알린 것·done 이 아닌 것·watchd-since 전에 끝난 것). watchd-seen 에 있는 것은 부르지 않는다.
#   watchd-since 가 없으면(데몬이 이 저장소를 훑은 적 없음) 아무것도 부르지 않는다. 콜백이 실패하면 그 rc, 기록과
#   대조하지 못하면 rc 1.
_pq_archive_each() {  # <큐 폴더> <콜백>
  local d="$1" since="" i rel slug
  [[ -f "$d/watchd-since" ]] || return 0
  { IFS= read -r since <"$d/watchd-since"; } 2>/dev/null
  case "$since" in ''|*[!0-9]*) return 0 ;; esac
  _pq_unseen_archives "$d" || return 1
  i=0
  while (( i < _PQ_UNSEEN_N )); do
    rel="${_PQ_UNSEEN[i]}"; i=$((i+1))
    slug="${rel%%/*}"
    _pq_file_fields "$d/done/$rel" || continue
    _pq_done_age_base "$_PQ_FD" "$_PQ_FU"
    if [[ "$_PQ_FS" == done && "$_PQ_FN" != done ]] && (( _PQ_DONE_AT >= since )); then
      "$2" "$slug" "${rel#*/}" deliver || return $?
    else
      "$2" "$slug" "${rel#*/}" seen || return $?
    fi
  done
  return 0
}

_pq_archive_any_cb() { [[ "$3" == deliver ]] && _PQ_ARCH_ANY=1; return 0; }

# 남은 일 판정: 큐 폴더에 done·cancelled 가 아닌 요청, 알리지 않은 done(보관 대기 포함), 알리지 않은 보관본이 있으면
#   rc 0, 없으면 3, 판정 불가 1. 읽기 전용 — 공유 폴더를 만드는 _tasks_shared_dir_fill 대신 경로만 센다.
#   옛 감시가 남긴 조각(state 줄 없이 notified 만 있는 파일)은 판정 불가로 보지 않고 건너뛴다.
_pq_scan_pending() {
  local d i
  [[ -n "${_TASKS_SD_COMMON:-}" ]] || return 3
  d="$_TASKS_SD_COMMON/rd-workflow/publish-queue"
  [[ -d "$d" ]] || return 3
  _pq_scan_reqs "$d"
  i=0
  while (( i < _PQ_RN )); do
    if ! _pq_state_valid "${_PQ_RSTATE[i]}"; then
      [[ "${_PQ_RHS[i]}" == 0 && -n "${_PQ_RNOTIFIED[i]}" ]] || return 1
      i=$((i+1)); continue
    fi
    case "${_PQ_RSTATE[i]}" in
      cancelled) ;;
      done) [[ "${_PQ_RNOTIFIED[i]}" == done ]] || return 0 ;;
      *) return 0 ;;
    esac
    i=$((i+1))
  done
  _PQ_ARCH_ANY=0
  _pq_archive_each "$d" _pq_archive_any_cb || return 1
  [[ "$_PQ_ARCH_ANY" -eq 1 ]] && return 0
  # 다시 알릴 탭 정리가 남았으면 데몬이 이 저장소를 목록에서 빼지 않게 한다.
  [[ -s "$d/tidy-due" ]] && return 0
  return 3
}

# 묶음 폴더에 결과 한 건을 쓴다: lines 먼저(줄이 있을 때), queue 나중. 실패하면 6.
_pq_stage_put() {  # <묶음 폴더> <줄> <열쇠>
  if [[ -n "$2" ]]; then { printf '%s\n' "$2" >>"$1/lines"; } 2>/dev/null || return 6; fi
  if [[ "${RD_WATCH_SCAN_RO_QUEUE:-}" == 1 ]]; then : >>"$1/queue" 2>/dev/null; chmod a-w "$1/queue" 2>/dev/null; fi
  { printf '%s\n' "$3" >>"$1/queue"; } 2>/dev/null || return 6
}

_pq_stage_has() {  # <묶음 폴더> <열쇠>
  [[ -f "$1/queue" ]] && grep -qxF -- "$2" "$1/queue" 2>/dev/null
}

_PQ_STAGE=""
_pq_archive_stage_cb() {  # <slug> <파일 이름> <구분>
  local key line reason tidy=""
  if [[ "$3" == seen ]]; then
    key="@seen $1/$2"
    _pq_stage_has "$_PQ_STAGE" "$key" && return 0
    _pq_stage_put "$_PQ_STAGE" "" "$key"
    return $?
  fi
  key="@archive $1/$2"
  _pq_stage_has "$_PQ_STAGE" "$key" && return 0
  # 보관 전에 같은 요청을 이 묶음에 담았으면(같은 slug·seq 의 done) 한 줄만 낸다 — 보관본은 표시만 한다.
  if [[ -f "$_PQ_STAGE/queue" ]] && grep -q "^$1 ${_PQ_FQ:-0} done " "$_PQ_STAGE/queue" 2>/dev/null; then
    _pq_stage_put "$_PQ_STAGE" "" "@seen $1/$2"
    return $?
  fi
  # 안내는 보관본 자체에서 만든다 — 같은 slug 를 다시 요청했으면 rd publish status <slug> 는 새 요청을 보이므로 쓰지 않는다.
  reason="$(awk 'index($0,"reason=")==1{sub(/^reason=/,""); print; exit}' "$_PQ_DIR_VAL/done/$1/$2" 2>/dev/null)"
  _pq_tidy_needed "$1" "${_PQ_FQ:-0}" && tidy=" · $(_pq_tidy_action "$1")"
  line="$(printf '발행 결과 %s: %s%s → 끝난 지 한 시간이 지나 보관된 결과입니다(보관본 %s)%s [요청 %s]' "$1" "$(pq_label done)" "${reason:+ ($reason)}" "$_PQ_DIR_VAL/done/$1/$2" "$tidy" "${_PQ_FQ:-?}")"
  _pq_stage_put "$_PQ_STAGE" "$line" "$key"
}

# scan --stage-dir <폴더> | scan --check
#   전달할 결과를 묶음 폴더의 lines(전달할 줄)와 queue(확정용 열쇠)에 덧붙인다. 큐 폴더 결과의 열쇠는
#   "<slug> <seq> <상태> <요청 파일 체크섬>", 보관본은 "@archive <slug>/<번호>.req"(전달)와 "@seen <slug>/<번호>.req"(전달하지 않고 표시만)다.
#   탭 정리를 다시 알리는 줄의 열쇠는 "@remind <slug> <seq>" 다(_pq_due_stage).
#   notified·watchd-seen 은 쓰지 않는다(scan-commit 이 쓴다). 처음 훑을 때 watchd-since 를 만든다. stdout 에는 아무것도 내지 않는다.
#   rc 0 남은 일 있음 / 3 없음 / 1 상태 판정 불가 / 2 사용 오류 / 6 묶음 폴더 쓰기 실패
pq_cmd_scan() {
  local stage="" check=0 d i s st n sq da ua key line bp reason action now rc c1 c2
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --stage-dir) [[ $# -ge 2 ]] || { printf '사용법: scan --stage-dir <폴더> | scan --check\n' >&2; return 2; }; stage="$2"; shift 2 ;;
      --check) check=1; shift ;;
      *) printf '사용법: scan --stage-dir <폴더> | scan --check\n' >&2; return 2 ;;
    esac
  done
  if [[ "$check" -eq 1 ]]; then
    _pq_scan_pending
    return $?
  fi
  [[ -n "$stage" && -d "$stage" ]] || { printf '묶음 폴더가 없습니다: %s\n' "$stage" >&2; return 2; }
  _pq_dir_fill || return 1
  d="$_PQ_DIR_VAL"
  now="$(date +%s)" || return 1
  if [[ ! -f "$d/watchd-since" ]]; then { printf '%s\n' "$now" >"$d/watchd-since"; } 2>/dev/null || return 1; fi
  _pq_stage_renew "$stage" || return 6
  # 오래된 done 은 먼저 보관한다 — 그 결과는 아래 보관본 경로로 전달한다.
  _pq_prune_done
  _pq_scan_reqs "$d"
  # 판정 불가 요청이 하나라도 있으면 아무것도 쓰기 전에 1 로 끝난다(건너뛰지 않음). 옛 감시가 남긴 조각은 판정 불가가 아니다.
  i=0
  while (( i < _PQ_RN )); do
    if ! _pq_state_valid "${_PQ_RSTATE[i]}" && ! [[ "${_PQ_RHS[i]}" == 0 && -n "${_PQ_RNOTIFIED[i]}" ]]; then
      _pq_state_of "${_PQ_RSLUG[i]}" >/dev/null
      return 1
    fi
    i=$((i+1))
  done
  i=0
  while (( i < _PQ_RN )); do
    s="${_PQ_RSLUG[i]}"; st="${_PQ_RSTATE[i]}"; n="${_PQ_RNOTIFIED[i]}"; sq="${_PQ_RSEQ[i]}"
    da="${_PQ_RDONE[i]}"; ua="${_PQ_RUPD[i]}"
    i=$((i+1))
    case "$st" in done|partial|failed|user-approval) ;; *) continue ;; esac
    [[ "$n" != "$st" ]] || continue
    # 보관을 기다리는 오래된 done 은 여기서 알리지 않는다(_pq_claim_result 가 거절한다) — 보관된 뒤 보관본으로 전달한다.
    if [[ "$st" == done ]]; then
      _pq_done_age_base "$da" "$ua"
      (( now - _PQ_DONE_AT >= _PQ_DONE_KEEP )) && continue
    fi
    # 요청 파일 내용의 체크섬을 줄을 만들기 전과 뒤에 비교한다 — 같은 번호 안에서도 상태·사유가 바뀌므로(승인, 부분 완료
    #   재시도 뒤 다시 실패) 번호만으로는 같은 결과인지 알 수 없다. 처음 체크섬을 잡은 뒤 상태·번호가 반복문이 읽은 값
    #   그대로인지 보고, 끝 체크섬이 같으면 그 사이의 읽기(사유·다음 행동·우회 안내)는 모두 같은 내용에서 나온 것이다.
    c1="$(cksum <"$d/$s.req" 2>/dev/null)" || continue
    _pq_file_fields "$d/$s.req" && [[ "$_PQ_FS" == "$st" && "$_PQ_FQ" == "$sq" && "$_PQ_FN" != "$st" ]] || continue
    key="$s ${sq:-0} $st ${c1// /_}"
    _pq_stage_has "$stage" "$key" && continue
    reason="$(_pq_reason "$s")"
    # 데몬이 전달하는 성공 줄에만 탭 정리를 적는다 — rd publish watch 는 정리를 스스로 부른다.
    if [[ "$st" == done ]] && _pq_tidy_needed "$s" "${sq:-0}"; then action="$(_pq_tidy_action "$s")"; else action="$(_pq_next_action "$s" "$st")"; fi
    line="$(printf '발행 결과 %s: %s%s → %s [요청 %s]' "$s" "$(pq_label "$st")" "${reason:+ ($reason)}" "$action" "${sq:-0}")"
    if [[ "$st" == user-approval ]]; then
      bp="$(_pq_bypass_text "$s")"
      [[ -n "$bp" ]] && line="$line"$'\n'"  $bp"
    fi
    # 그사이 요청이 바뀌었으면(같은 slug 재요청, 같은 요청의 상태·사유 변경) 다른 내용이 섞였으므로 이 줄은 버린다 —
    #   다음 훑기가 바뀐 내용으로 다시 고른다. 재요청이 보관한 앞선 결과는 아래 보관본 경로가 보관본 자체의 값으로 낸다.
    c2="$(cksum <"$d/$s.req" 2>/dev/null)" || continue
    [[ "$c1" == "$c2" ]] || continue
    _pq_stage_put "$stage" "$line" "$key" || return 6
  done
  _PQ_STAGE="$stage"
  # 콜백의 실패는 묶음 폴더 쓰기 실패(6), 기록과 대조하지 못한 것은 상태 판정 불가(1)다.
  rc=0; _pq_archive_each "$d" _pq_archive_stage_cb || rc=$?
  [[ "$rc" -eq 0 ]] || return "$rc"
  _pq_due_stage "$stage" "$now" || return 6
  _pq_scan_pending
}

# 전달한 결과를 _pq_claim_result 가 받지 않았을 때(큐 락 안). 훑기와 확정 사이에 한 시간이 지나 거절됐으면 나이와
#   상관없이 notified 를 기록하고, 그사이 보관됐으면 같은 seq 의 보관본을 watchd-seen 에 남긴다 — 이미 전달했으므로 다시
#   내지 않게. 다른 감시가 먼저 알렸거나 요청이 바뀌었으면 아무것도 하지 않는다. 쓰기 실패만 rc 1.
_pq_commit_late() {  # <slug> <state> <seq>
  local f a rel
  f="$_PQ_DIR_VAL/$1.req"
  # 큐 폴더의 요청이 훑은 그 요청(같은 seq)일 때만 거기에 기록한다. 같은 slug 의 새 요청이면 그 notified 는 건드리지 않고
  #   아래에서 훑은 요청의 보관본을 찾는다.
  if _pq_file_fields "$f" && [[ "$_PQ_FQ" == "$3" ]]; then
    [[ "$_PQ_FS" == "$2" && "$_PQ_FN" != "$2" ]] || return 0
    if [[ -z "$_PQ_FD" && -n "$_PQ_FU" && "$2" == done ]]; then
      pq_set "$1" "notified=$2" "done-at=$_PQ_FU" || return 1
    else
      pq_set "$1" "notified=$2" || return 1
    fi
    return 0
  fi
  [[ "$2" == done ]] || return 0
  for a in "$_PQ_DIR_VAL/done/$1"/*.req; do
    [[ -f "$a" ]] || continue
    _pq_file_fields "$a" || continue
    [[ "$_PQ_FS" == done && "$_PQ_FQ" == "$3" ]] || continue
    rel="$1/${a##*/}"
    { printf '%s\n' "$rel" >>"$_PQ_DIR_VAL/watchd-seen"; } 2>/dev/null || return 1
  done
  return 0
}

# scan-commit --stage-dir <폴더>: 그 폴더의 queue 를 큐 락 안에서 확정하고, 끝나면 queue 를 지운다.
#   큐 폴더 결과는 _pq_claim_result(읽은 요청 그대로이고 아직 알리지 않았을 때만 notified 기록)로, 보관본 열쇠는
#   watchd-seen 에 덧붙여 확정한다. rc 0 / 1 실패(queue 는 남김) / 2 사용 오류
pq_cmd_scan_commit() {
  local stage="" a b c rc=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --stage-dir) [[ $# -ge 2 ]] || { printf '사용법: scan-commit --stage-dir <폴더>\n' >&2; return 2; }; stage="$2"; shift 2 ;;
      *) printf '사용법: scan-commit --stage-dir <폴더>\n' >&2; return 2 ;;
    esac
  done
  [[ -n "$stage" && -d "$stage" ]] || { printf '묶음 폴더가 없습니다: %s\n' "$stage" >&2; return 2; }
  [[ -f "$stage/queue" ]] || return 0
  _pq_dir_fill || return 1
  pq_lock || { printf '큐 락 획득 실패 — 잠시 뒤 다시 시도하십시오\n' >&2; return 1; }
  while read -r a b c k; do
    case "$a" in
      @archive|@seen)
        [[ -n "$b" ]] || continue
        { printf '%s\n' "$b" >>"$_PQ_DIR_VAL/watchd-seen"; } 2>/dev/null || rc=1
        if [[ "$a" == @archive ]] && _pq_file_fields "$_PQ_DIR_VAL/done/$b"; then _pq_due_add "${b%%/*}" "${_PQ_FQ:-0}" || rc=1; fi ;;
      @remind) _pq_due_drop "$b" "$c" || rc=1 ;;
      *)
        [[ -n "$a" && -n "$c" ]] || continue
        _pq_slug_ok "$a" || continue
        # 다른 감시가 먼저 알렸거나 요청이 바뀌었으면 기록하지 않는다 — 그 결과는 이미 알렸거나 낡은 것이다.
        # 전달한 내용(체크섬 k)과 지금 내용이 같을 때만 그 결과를 알린 것으로 기록한다. 같은 요청이 그사이 바뀌었으면
        #   기록하지 않는다 — 바뀐 결과는 다음 훑기가 낸다. 파일이 없거나 같은 slug 의 새 요청이면 보관본을 확정한다.
        if [[ "$(cksum <"$_PQ_DIR_VAL/$a.req" 2>/dev/null | tr ' ' _)" == "$k" && -n "$k" ]]; then
          _pq_claim_result "$a" "$c" "$b" || _pq_commit_late "$a" "$c" "$b" || rc=1
          [[ "$c" != done ]] || _pq_due_add "$a" "$b" || rc=1
        elif _pq_file_fields "$_PQ_DIR_VAL/$a.req" && [[ "$_PQ_FQ" == "$b" ]]; then
          :
        else
          _pq_commit_late "$a" "$c" "$b" || rc=1
          [[ "$c" != done ]] || _pq_due_add "$a" "$b" || rc=1
        fi ;;
    esac
  done <"$stage/queue"
  pq_unlock
  [[ "$rc" -eq 0 ]] || return 1
  rm -f "$stage/queue" || return 1
  return 0
}

# ---------------------------------------------------------------- 찌르기 (spec D5)

# 큐 상태를 바꾼 뒤 공유 감시 데몬을 찌른다. 백그라운드, 시한 2초, 출력 버림, 실패는 무시 — 호출 명령의 종료 코드와 출력은 그대로다.
#   RD_WATCHD_DISABLE=1 이면 부르지 않는다. watchd.py 파일이 없으면 부르지 않는다.
_pq_poke() {
  [[ "${RD_WATCHD_DISABLE:-}" == 1 ]] && return 0
  local py="$_PQ_SELF_DIR/../watchd/watchd.py"
  [[ -f "$py" ]] || return 0
  (
    cd "${project_root:-$PWD}" 2>/dev/null || exit 0
    python3 -I "$py" poke </dev/null >/dev/null 2>&1 &
    p=$!
    i=0
    # 끝난 p 의 번호는 다른 프로그램이 새로 받을 수 있다 — 아직 도는 자식일 때만 끊는다(_rd_child_running 은 _submodule_common.sh).
    while _rd_child_running "$p"; do
      (( i < 20 )) || { kill "$p" 2>/dev/null; break; }
      sleep 0.1; i=$((i+1))
    done
    exit 0
  ) </dev/null >/dev/null 2>&1 &
  return 0
}

# ---------------------------------------------------------------- 디스패치

_pq_usage() {
  printf '사용법: rd publish <request|wait|next|approve|run|watch|tidy|status|cancel|recover|scan|scan-commit> [인자]\n  tidy [<slug>] [--timeout 초]: 발행을 마친 작업 탭의 세션이 입력 대기가 되면 rd task list --close-tab-only <slug>\n  request [--allow-gitlink-drop <사유>] [--force-skip-review-check <사유>] --basis <근거>\n  request·wait 종료 코드 12: 묻지 않고 발행(publish_approval=auto) — archive.sh --auto-publish\n' >&2
}

# _pq_check_args <하위 명령> <인자...> — 인자를 스스로 읽지 않는 명령(run)과 첫 인자만 slug 로 읽는 명령(status·cancel·approve·
#   recover)의 인자를 상태를 바꾸기 전에 본다(FR publish-run-ignores-unknown-args). 나머지 명령은 자기 파서가 모르는 인자를 거부한다.
#   rc 0 계속 / 1 -h·--help 라 사용법만 냄 / 2 모르는 인자.
_pq_check_args() {
  local sub="${1:-}" max use a n=0
  [[ $# -gt 0 ]] && shift
  case "$sub" in
    run) max=0; use='사용법: rd publish run (허가된 작업의 worktree 에서 인자 없이 실행하면 발행합니다)' ;;
    status|cancel|approve|recover) max=1; use="사용법: rd publish $sub [<slug>]" ;;
    *) return 0 ;;
  esac
  for a in ${1+"$@"}; do
    case "$a" in -h|--help) printf '%s\n' "$use"; return 1 ;; esac
  done
  for a in ${1+"$@"}; do
    n=$((n+1))
    if [[ "$n" -gt "$max" || "$a" == -* ]]; then
      printf '알 수 없는 인자: %s — 아무것도 하지 않았습니다. %s\n' "$a" "$use" >&2
      return 2
    fi
    # 빈 값도 거부한다 — 명령이 빈 slug 를 생략으로 읽어 지금 worktree 의 작업을 승인·취소하기 때문이다.
    if ! _pq_slug_ok "$a"; then
      printf '올바르지 않은 slug: %s — 아무것도 하지 않았습니다. %s\n' "${a:-(빈 값)}" "$use" >&2
      return 2
    fi
  done
  return 0
}

main() {
  local sub="${1:-}" rc=0
  [[ $# -gt 0 ]] && shift
  _pq_check_args "$sub" ${1+"$@"} || rc=$?
  case "$rc" in 0) ;; 1) return 0 ;; *) return "$rc" ;; esac
  case "$sub" in
    status) pq_cmd_status "$@" ;;
    cancel) pq_cmd_cancel "$@"; rc=$?; _pq_poke; return "$rc" ;;
    request) pq_cmd_request "$@"; rc=$?; _pq_poke; return "$rc" ;;
    next) pq_cmd_next "$@" ;;
    approve) pq_cmd_approve "$@"; rc=$?; _pq_poke; return "$rc" ;;
    run) pq_cmd_run "$@"; rc=$?; _pq_poke; return "$rc" ;;
    scan) pq_cmd_scan "$@" ;;
    scan-commit) pq_cmd_scan_commit "$@" ;;
    _exec) pq_cmd_exec "$@" ;;
    recover) pq_cmd_recover "$@" ;;
    wait) pq_cmd_wait "$@" ;;
    watch) pq_cmd_watch "$@" ;;
    tidy) pq_cmd_tidy "$@" ;;
    _beat) pq_beat "$@" ;;
    _check-args) _pq_check_args "$@" ;;   # rd 가 task-state 를 만들기 전에 부른다
    ''|-h|--help) _pq_usage; return 2 ;;
    *) printf '알 수 없는 하위 명령: %s\n' "$sub" >&2; _pq_usage; return 2 ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  trap _pq_on_int INT
  _pq_rc=0; main "$@" || _pq_rc=$?
  [[ "$_PQ_INT" -eq 0 ]] || _pq_die_int
  exit "$_pq_rc"
fi
