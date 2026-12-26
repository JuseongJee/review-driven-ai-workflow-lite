# _test_fake_ps.sh — 점유 판정 시험용 대역 ps (테스트가 source 하는 보조 함수, 직접 실행하지 않음)
#
# 시험이 띄운 프로세스만 대조하게 해, 결과가 바깥 프로세스에 흔들리지 않는다.
# 대역 디렉터리의 위치·정리와 PATH 넣기는 테스트마다 달라 호출 쪽이 맡는다.

# rd_test_write_own_ps <디렉터리> — <디렉터리>/ps 에 대역 ps 를 쓴다(디렉터리는 있어야 한다).
#   tasks_path_occupied 의 스냅샷(`ps -U <uid> -o pid=,uid=,stat=`)에 이 시험 셸과 RD_TEST_HOLD_PIDS 의 PID 만 낸다.
#   실제 목록을 쓰면 이 컴퓨터의 다른 프로세스 하나가 잠깐 CWD 를 읽히지 않아도 판정불가로 보류돼, 정리를 기대하는 사례가
#   실패한다(2026-12-25 전수). 점유는 실제 lsof 출력으로 잡으므로 가려지지 않는다.
#   worktree 를 CWD 로 잡는 점유 대역을 띄우는 테스트는 그 PID 를 RD_TEST_HOLD_PIDS(공백 구분, export)에 넣는다. 목록을 lsof 로
#   만들지 않으므로 점유 대역의 CWD 를 못 읽으면 실제 ps 를 쓸 수 없는 환경(Codex 샌드박스)에서도 판정불가다.
#   끝난 PID 는 제품이 kill -0 으로 거른다. 그 밖의 형식은 지금 PATH 의 ps 에 넘긴다.
rd_test_write_own_ps() {
  {
    printf '#!/usr/bin/env bash\nreal_ps=%q\ntest_pid=%q\n' "$(command -v ps)" "$$"
    cat <<'PS_OWN_EOF'
[[ "$#" -eq 4 && "$1" == "-U" && "$3" == "-o" && "$4" == "pid=,uid=,stat=" ]] || exec "$real_ps" "$@"
for p in $test_pid ${RD_TEST_HOLD_PIDS:-}; do printf '%s %s S\n' "$p" "$2"; done
PS_OWN_EOF
  } > "$1/ps" && chmod +x "$1/ps" || { echo "rd_test_write_own_ps: 대역 ps 를 쓰지 못했습니다: $1/ps" >&2; return 1; }
}
