# _test_fake_ps.sh — 실제 ps 를 쓸 수 없는 환경용 대역 ps (테스트가 source 하는 보조 함수, 직접 실행하지 않음)
#
# Codex 샌드박스는 /bin/ps 실행과 프로세스 목록 조회를 막는다. 그 환경에서는 tasks_path_occupied 의 점유 판정이
# 늘 판정불가로 보류돼 정상 정리 흐름을 검증할 수 없으므로, 테스트는 그때만 lsof 가 본 pid 를 내는 대역 ps 를
# PATH 앞에 둔다. 대역 디렉터리의 위치·정리와 PATH 넣기는 테스트마다 달라 호출 쪽이 맡는다.
#
#   if rd_test_ps_unavailable; then
#     <디렉터리를 만든다>; rd_test_write_fake_ps "<디렉터리>" [--pin-lsof] || exit 1
#     export PATH="<디렉터리>:$PATH"
#   fi

# rd_test_ps_unavailable — 실제 ps 가 tasks_path_occupied 의 형식(`ps -U <uid> -o pid=,uid=,stat=`)에 답하지 못하면 0.
rd_test_ps_unavailable() {
  ! ps -U "$(id -u)" -o pid=,uid=,stat= >/dev/null 2>&1
}

# rd_test_write_fake_ps <디렉터리> [--pin-lsof] — <디렉터리>/ps 에 대역 ps 를 쓴다(디렉터리는 있어야 한다).
#   기본: 대역은 불릴 때마다 PATH 의 lsof 를 쓴다.
#   --pin-lsof: 지금 PATH 의 lsof 경로를 대역에 고정한다 — 케이스가 PATH 앞에 넣는 실패용 lsof 가
#   프로세스 열거까지 망가뜨리지 않게 한다(test_archive_worktree.sh O2). lsof 를 못 찾으면 `lsof` 를 쓴다.
rd_test_write_fake_ps() {
  local dir="$1" lsof_cmd=lsof
  if [[ "${2:-}" == --pin-lsof ]]; then
    lsof_cmd="$(command -v lsof || true)"
    [[ -n "$lsof_cmd" ]] || lsof_cmd=lsof
  fi
  {
    printf '#!/usr/bin/env bash\nlsof_cmd=%q\n' "$lsof_cmd"
    cat <<'PS_STUB_EOF'
# 대역 ps — tasks_path_occupied 의 `ps -U <uid> -o pid=,uid=,stat=` 호출에만 답한다.
# 그 밖의 형식은 샌드박스의 실제 ps 처럼 실패한다(publish_queue.sh·session_launch.sh 의 다른 ps 호출).
if [[ "$#" -ne 4 || "$1" != "-U" || "$3" != "-o" || "$4" != "pid=,uid=,stat=" ]]; then
  echo "ps(대역): 지원하지 않는 형식: $*" >&2; exit 1
fi
"$lsof_cmd" -a -u "$2" -d cwd -Fp 2>/dev/null | sed -n 's/^p//p' | awk -v u="$2" '{ print $1, u, "S" }'
PS_STUB_EOF
  } > "$dir/ps" || { echo "rd_test_write_fake_ps: 대역 ps 를 쓰지 못했습니다: $dir/ps" >&2; return 1; }
  chmod +x "$dir/ps"
}
