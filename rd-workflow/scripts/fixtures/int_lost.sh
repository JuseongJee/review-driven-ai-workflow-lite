# int_lost.sh — Ctrl-C 를 셸이 잃는 경합을 늘 만드는 대역 (source 전용). test_team_publish.sh·test_direct_pr.sh·test_issue_queue.sh·test_lifecycle.sh·test_light_stream.sh·test_light_solo.sh 가 씁니다.
#   bash 3.2 는 앞에서 돌던 명령이 INT 로 죽을 때 자기가 받은 INT 를 드물게 잃거나 다음 명령 뒤에야 처리합니다.
#   대역은 고른 명령 하나만 INT 로 죽이고 스크립트의 셸에는 보내지 않습니다. trap 만 건 스크립트는 여기서 다음 단계로 넘어갑니다.

# int_lost_run <명령 조각> <land|wait|self|-> <명령…> — 명령줄(`git …`·`gh …`·`bash …`)에 조각이 든 첫 호출을 INT 로 죽입니다.
#   land 면 그 일을 마친 뒤에 죽입니다(원격에는 반영됨). IL_RC·IL_OUT(stdout+stderr)을 채웁니다. 조각에 닿지 않으면 IL_RC=미도달.
#   gh 와 시간 상한을 둔 git 은 자기 프로세스 그룹에서 돌아 Ctrl-C 가 닿지 않으므로, 대신 그 명령을 기다리는 하위 셸을 죽입니다(git 은 wait).
#   self 는 시간 상한 없이 바로 부른 gh 입니다(issue_queue.sh). gh 자신만 죽입니다.
#   시험이 INT 를 무시한 채 떴을 수 있어(`&`) perl 로 기본 처리로 되돌려 띄웁니다.
int_lost_run() {
  local hit="$1" land="$2" d="$TMP/int-lost" n; shift 2
  if [[ ! -d "$d" ]]; then
    mkdir -p "$d/bin"
    cat >"$d/bin/git" <<'IL_EOF'
#!/bin/bash
me="${0##*/}"; self="$(dirname "$0")"; PATH="${PATH#"$self":}"
if [[ " $me $* " == *"$IL_HIT"* && ! -e "$self/../on" ]]; then
  : >"$self/../on"
  [[ "$IL_LAND" != land ]] || "$me" "$@" || exit 1
  if [[ "$me" == gh && "$IL_LAND" != self || "$IL_LAND" == wait ]]; then kill -INT "$PPID"; exit 0; fi
  kill -INT $$
fi
PATH="$self:$PATH" exec "$(command -v "$me")" "$@"
IL_EOF
    chmod +x "$d/bin/git"; for n in gh bash; do cp "$d/bin/git" "$d/bin/$n"; done
  fi
  rm -f "$d/on"; IL_RC=0
  ( IL_HIT="$hit" IL_LAND="$land" PATH="$d/bin:$PATH" exec perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' "$@" ) >"$d/out" 2>&1 || IL_RC=$?
  IL_OUT="$(cat "$d/out")"
  [[ -e "$d/on" ]] || IL_RC=미도달
}
