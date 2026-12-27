#!/usr/bin/env bash
# test_self_test_stop.sh — self_test.sh 를 TERM·INT·HUP 으로 끊으면 돌던 시험 본체와 그 자손까지 끝나는지 검증한다
#   (self-test-stop-leaves-step-processes). 검사 함수가 만든 임시 폴더가 지워지는지도 본다(self-test-stop-cleanup-followups).
# 없으면 새는 실수: 스텝 하위 셸만 끝나고 시험 본체가 고아로 남아 끝까지 돈다. 전수를 끊어도 컴퓨터가 계속 느리다.
# self_test.sh 사본 옆에 같은 이름의 가짜 시험을 두고 신호를 보낸다. 사례는 서로 독립이라 동시에 돈다.
set -u

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP="$(mktemp -d)" || { echo "test_self_test_stop.sh: 임시 디렉터리 생성 실패 (TMPDIR='${TMPDIR:-}')" >&2; exit 1; }
[[ -n "$TMP" && -d "$TMP" ]] || { echo "test_self_test_stop.sh: 임시 디렉터리 경로 검증 실패" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT

# 가짜 시험은 2분쯤이면 스스로 끝난다 — 이 시험이 끊기거나 FAIL 해도 프로세스가 오래 남지 않는다.
# 시한을 줄이는 것은 강제 종료 사례뿐이다. 외부 명령마다 1초쯤 걸리는 느린 컴퓨터에서 정리가 줄인 시한을 넘긴다.
run_case() { # $1=이름 $2=동시 실행 수 $3=신호 $4=기대 rc $5=기다릴 PID 수 $6...=돌릴 시험
  local name="$1" jobs="$2" sig="$3" want="$4" need="$5" w="$TMP/$1" d p other k=0 rc=0 q left="" got limit=20 clean=함 force=0 dirs=""
  shift 5
  [[ "$name" != par-kill ]] || { limit=1; clean=안함; force=1; }
  d="$w/rd-workflow/scripts"; mkdir -p "$d"
  sed "s/^_SELFTEST_STOP_WAIT=.*/_SELFTEST_STOP_WAIT=$limit/" "$script_dir/self_test.sh" > "$d/self_test.sh"
  cp "$script_dir/_mktemp_scan.awk" "$d/"
  # 자기 정리를 하는 시험: EXIT trap 과 백그라운드 자식.
  printf '%s\n' "trap 'kill \$c; sleep 0.3; echo x > $w/cleaned' EXIT" "sleep 120 & c=\$!" "echo \$c >> $w/pids; echo \$\$ >> $w/pids" \
    'for i in {1..240}; do sleep 0.5; done' > "$d/test_exit_guard.sh"
  # 실행기가 검사 함수 안에서 부르는 시험. 함수가 만든 임시 폴더 안의 경로를 적는다.
  { echo "echo \"\$TMPDIR\" >> $w/dirs"; cat "$d/test_exit_guard.sh"; } > "$d/test_defect_reports.sh"
  { echo "echo \"\$0\" >> $w/dirs"; cat "$d/test_exit_guard.sh"; } > "$d/test_goal_loop.sh"
  case "$name" in *-func|*-layout)   # 개발 저장소 배치라야 소비 프로젝트 사본을 만든다
    mkdir -p "$w/scripts" "$d/fixtures"; : > "$w/scripts/build_template.sh"; : > "$d/fixtures/template.gitignore"
    cp "$script_dir/_template_gitignore.sh" "$d/" ;;
  esac
  # 정리가 없는 시험: 앞에서 도는 자식이 있다.
  printf '%s\n' "bash -c 'echo \$\$ >> $w/pids; for i in {1..240}; do sleep 0.5; done'" 'sleep 120' > "$d/test_state_common.sh"
  # TERM 을 받고도 계속 도는 시험: KILL 로 끝난다.
  printf '%s\n' "trap : TERM" "echo \$\$ >> $w/pids" 'for i in {1..240}; do sleep 0.5; done' > "$d/test_review_metrics.sh"
  mkdir "$w/bin"
  case "$name" in nops-*) printf '#!/bin/sh\nexit 1\n' > "$w/bin/ps"; chmod +x "$w/bin/ps" ;; esac
  sleep 120 & other=$!   # 같은 프로세스 그룹의 무관한 프로세스
  # 백그라운드 자식은 INT 를 무시한 채 시작하므로 기본값으로 되돌려 사람이 터미널에서 띄운 것과 같게 한다.
  perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' env PATH="$w/bin:$PATH" RD_SELFTEST_JOBS="$jobs" "$BASH" "$d/self_test.sh" "$@" > "$w/out" 2>&1 < /dev/null &
  p=$!
  while [[ "$(cat "$w/pids" 2>/dev/null | wc -l)" -lt "$need" && $k -lt 250 ]]; do sleep 0.1; k=$((k + 1)); done
  # 먼저 끝난 자식의 PID 는 다른 시험이 새로 받았을 수 있어, 셸의 작업표에 아직 있을 때만 보낸다.
  if jobs -pr | grep -qx "$p"; then kill -"$sig" "$p"; fi
  wait "$p" 2>/dev/null || rc=$?
  for q in $(cat "$w/pids"); do ! kill -0 "$q" 2>/dev/null || left="$left $q"; done
  if [[ -e "$w/dirs" ]]; then while IFS= read -r q; do [[ ! -e "$q" ]] || dirs="$dirs $q"; done < "$w/dirs"; fi
  got="rc=$rc pid수=$(wc -l < "$w/pids" | tr -d ' ') 남음=[$left] 정리=$([[ -e "$w/cleaned" ]] && echo 함 || echo 안함) 무관=$(kill -0 "$other" 2>/dev/null && echo 살아있음 || echo 죽음) 강제=$(grep -c '강제로 끝냅니다' "$w/out") 임시=[$dirs]"
  if jobs -pr | grep -qx "$other"; then kill "$other" 2>/dev/null; fi
  q="rc=$want pid수=$need 남음=[] 정리=$clean 무관=살아있음 강제=$force 임시=[]"
  if [[ "$got" == "$q" ]]; then echo "PASS $name"; else echo "FAIL $name — 실제 [$got] 기대 [$q]"; tail -n 5 "$w/out" | sed 's/^/  | /'; fi > "$w/result"
}
# ps 가 막힌 환경(Codex 샌드박스): 시험 본체에 신호가 닿고 자기 정리로 자식까지 끝난다.
run_case nops-par-term 8 TERM 143 2 test_exit_guard.sh 2>/dev/null &
run_case nops-serial-term 1 TERM 143 2 test_exit_guard.sh 2>/dev/null &
run_case nops-par-func 8 TERM 143 4 test_defect_reports.sh test_goal_loop.sh 2>/dev/null &
run_case nops-serial-func 1 TERM 143 2 test_defect_reports.sh 2>/dev/null &
run_case nops-serial-layout 1 TERM 143 2 test_goal_loop.sh 2>/dev/null &
n=5
if ps -A -o pid=,ppid=,stat=,lstart=,comm= >/dev/null 2>&1; then
n=10
run_case par-term 8 TERM 143 3 test_exit_guard.sh test_state_common.sh 2>/dev/null &
run_case par-kill 8 TERM 143 1 test_review_metrics.sh 2>/dev/null &
run_case par-int 8 INT 130 3 test_exit_guard.sh test_state_common.sh 2>/dev/null &
run_case par-hup 8 HUP 129 3 test_exit_guard.sh test_state_common.sh 2>/dev/null &
run_case serial-term 1 TERM 143 2 test_exit_guard.sh 2>/dev/null &
else
  echo "env-skip: self_test 중단의 자손 찾기 — ps 를 쓸 수 없음" >&2
fi
wait
cat "$TMP"/*/result
if [[ "$(grep -hc '^PASS' "$TMP"/*/result | grep -c '^1$')" -eq $n ]]; then echo "ALL PASS"; else echo "SOME FAIL"; exit 1; fi
