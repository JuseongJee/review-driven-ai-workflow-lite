#!/usr/bin/env bash
# _light_solo.sh — 혼자 하는 standard 작업의 가벼운 경로(rd light 의 --tier standard). light_stream.sh 가 source 합니다.
#   기록 한 장(작업 중: 줄기 worktree 의 rd-workflow-workspace/.lifecycle/handoff.md)이 인계·완료 기준·마감 보고를 겸합니다.
#   추적 파일은 마감 커밋에만 들어갑니다. 상태는 light.local, 시각은 light-events.tsv, 리뷰 세션은 .lifecycle/light-review/ 에 둡니다.
#   마감 방식(kind): merge = 기본 브랜치에 커밋 하나 / pr = 직접 설치 PR(archive_publish=pr) / team = submodule 의 팀 저장소 PR.
#   Spec: rd-workflow-workspace/specs/changes/2026-12-23-0747-light-path-for-standard-change-spec.md
# 종료 코드(추가): 5 크기 기준 초과(review) / 10 사용자 승인 필요(finish)
source "$SCRIPT_DIR/../review_common.sh"
set +e   # review_common.sh 가 켠 errexit 를 light_stream.sh 의 설정으로 되돌립니다. 켜 두면 락 해제 실패 같은 비0 에서 안내 없이 끝납니다.

SOLO_REC_REL="rd-workflow-workspace/.lifecycle/handoff.md"
SOLO_REVIEW_REL="rd-workflow-workspace/.lifecycle/light-review"
SOLO_TURN_MARK="<!-- rd light review 가 씀 -->"
# 크기 기준(spec D5) — WORKFLOW.md 판정 신호표의 full 신호를 셀 수 있는 값으로 옮긴 것입니다.
SOLO_MAX_MODULES=2; SOLO_MAX_FILES=15; SOLO_MAX_LINES=600

solo_only() { [[ "$TIER" == standard ]] || die "standard 줄기에서만 쓰는 명령입니다. light 줄기는 커밋 1개를 만들고 $RD light finish 로 마감합니다."; }
solo_agent() { local a="${RD_AGENT:-}"; [[ -n "$a" ]] || a="$(row "$SLUG" agent)"; printf '%s' "${a:-claude}"; }
cgit() { git -C "$CODE" "$@"; }
solo_tree() { cgit rev-parse -q --verify "$1^{tree}" 2>/dev/null; }

# PR 조회·생성에 쓰는 기존 함수. 병합 방식만 쓰는 명령에는 싣지 않습니다.
solo_load_pr() {
  declare -F tp_pr_body_from_turns >/dev/null 2>&1 && return 0
  source "$SCRIPT_DIR/_team_publish_common.sh" && source "$SCRIPT_DIR/team_publish.sh" && source "$SCRIPT_DIR/_direct_pr_common.sh" \
    || die "PR 반영 함수를 읽지 못했습니다."
  TASKS_INDEX_NAME=light.local
}

# ---------------------------------------------------------------- 시각

solo_events() { printf '%s/light-events.tsv' "$(tasks_shared_dir)"; }
ev() { printf '%s\t%s\t%s\n' "$SLUG" "$1" "$(date +%s)" >> "$(solo_events)" 2>/dev/null || err "시각 기록을 쓰지 못했습니다(진행에는 영향 없음)."; }
# 걸린 시간 — 경계는 stage_metrics.tsv 의 전이와 같습니다. 같은 이름을 다시 쓴 작업은 마지막 start 부터 셉니다.
solo_times() {
  awk -F'\t' -v s="$SLUG" -v now="$(date +%s)" '
    function fmt(a, b,  d) { if (a == "" || b == "" || b < a) return "-"; d = b - a; return (d >= 60 ? int(d / 60) "분 " : "") (d % 60) "초" }
    $1 != s { next }
    $2 == "start" { st = $3; v = ""; r = ""; rd = "" }
    $2 == "verify" && v == "" { v = $3 }
    $2 == "review" && r == "" { r = $3 }
    $2 == "reviewed" { rd = $3 }
    END {
      print "- 구현(시작 → 첫 검증): " fmt(st, v)
      print "- 검증(첫 검증 → 첫 리뷰): " fmt(v, r)
      print "- 리뷰(첫 리뷰 → 마지막 종결): " fmt(r, rd)
      print "- 마감(종결 → 이 기록을 만든 때): " fmt(rd, now)
    }' "$(solo_events)" 2>/dev/null
}

# ---------------------------------------------------------------- 기록 한 장

# 절에 주석·빈 줄·내용 없는 목록 기호 말고 내용이 있는가
rec_filled() { extract_section "$1" "$2" | _strip_html_comments | awk 'NF && $0 !~ /^[[:space:]]*-[[:space:]]*$/ { f = 1 } END { exit !f }'; }
rec_missing() {  # <파일> <절…> → 비었거나 없는 절 이름
  local f="$1" s out=""; shift
  for s in "$@"; do rec_filled "$f" "$s" || out="${out:+$out, }「${s}」"; done
  printf '%s' "$out"
}
rec_title() { sed -n '1s/^# *//p' "$1"; }
# 기록의 - FR: 줄(여러 줄 가능). 절이 시작하기 전만 봅니다.
rec_frs() { awk '/^## / { exit } /^- FR:/ { sub(/^- FR:[ \t]*/, ""); sub(/[ \t]+$/, ""); gsub(/`/, ""); if ($0 != "" && $0 != "-") print }' "$1"; }
rec_fr_slug() { local n="${1##*/}"; n="${n%.md}"; printf '%s' "${n#[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-}"; }
rec_drop() {  # <파일> <절> → 그 절을 뺀 본문
  # LC_ALL=C: macOS awk 는 en_US.UTF-8 에서 서로 다른 한글 제목을 == 로 같다고 해 다른 절까지 지운다.
  LC_ALL=C awk -v t="## $2" '$0 == t { s = 1; next } s && /^## / { s = 0 } !s { print }' "$1"
}
rec_add_line() {  # <절> <줄> — 절 끝에 한 줄을 더합니다(없으면 파일 끝에 절을 만듭니다)
  local f="$WT/$SOLO_REC_REL" body
  body="$(extract_section "$f" "$1" | trim_blank_lines)"
  { rec_drop "$f" "$1" | awk '{ l[NR] = $0 } NF { e = NR } END { for (i = 1; i <= e; i++) print l[i] }'
    printf '\n## %s\n' "$1"; [[ -z "$body" ]] || printf '%s\n' "$body"; printf '%s\n' "$2"; } > "$_TMP/rec.new" \
    && cp "$_TMP/rec.new" "$f" || die "기록에 쓰지 못했습니다: $f"
}

# ---------------------------------------------------------------- 시작

solo_remote_default() {  # <저장소> → 팀 원격의 기본 브랜치
  local b
  b="$(git -C "$1" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)" || b=""
  if [[ -z "$b" ]]; then
    git -C "$1" remote set-head origin --auto >/dev/null 2>&1 || rd_int_rc $? || true
    b="$(git -C "$1" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)" || b=""
  fi
  printf '%s' "${b#origin/}"
}
# 올릴 이름이 PR 대상이나 원격 기본 브랜치면 PR 이 아니라 직접 push 가 됩니다. rc 1 거부
solo_name_ok() {  # <저장소> <올릴 이름> <대상>
  [[ "$2" != "$3" && "$2" != "$(solo_remote_default "$1")" ]] && git check-ref-format "refs/heads/$2"
}

# PR 로 마감하는 작업은 원격 없이 시작하거나 마감할 수 없습니다. 원격을 조회하기 전에 부릅니다.
solo_need_remote() { [[ -z "${RD_LIFECYCLE_NO_REMOTE:-}" ]] || die "로컬 전용 모드(RD_LIFECYCLE_NO_REMOTE)에서는 PR 로 마감하는 작업을 시작하거나 올리지 않습니다. 그 설정 없이 다시 실행하십시오."; }

# 아무것도 만들기 전의 검사와 값 정하기 → S_KIND S_REC S_BASE S_BASEREF S_PRBR
solo_start_prepare() {  # <slug> <기록> <submodule|"">
  local slug="$1" f="$2" repo="$3" miss t b
  miss="$(rec_missing "$f" "목표" "완료 기준" "결정")"
  [[ -z "$miss" ]] || die "기록의 필수 절이 비어 있어 줄기를 만들지 않았습니다: $miss. 채운 뒤 다시 실행하십시오: $f"
  t="$(risk_tier_from_request "$f")"
  case "$t" in
    standard|absent) ;;
    *) die "기록의 「Risk Tier」 가 standard 가 아닙니다($t). full 은 FR 로 등록해 기존 절차로 진행하십시오." ;;
  esac
  S_REC="$_TMP/record.md"; cp "$f" "$S_REC" || die "기록을 읽지 못했습니다: $f"
  [[ -z "$(tail -c 1 "$S_REC")" ]] || printf '\n' >> "$S_REC"
  [[ "$t" == standard ]] || printf '\n## Risk Tier\n- 최종 등급: standard\n' >> "$S_REC"
  grep -qx '## 변경 내용' "$S_REC" || printf '\n## 변경 내용\n' >> "$S_REC"
  S_KIND=merge; S_BASEREF="refs/heads/$DEFAULT_BRANCH"; S_PRBR=""
  solo_start_kind "$slug" "$repo"
  # FR 완료 처리는 마감 커밋에 들어가므로(팀 작업은 제외) FR 상세가 시작점에 있어야 합니다.
  while IFS= read -r b; do
    [[ -n "$b" ]] || continue
    case "$b" in rd-workflow-workspace/backlog/items/*.md) ;; *) die "기록의 FR 줄에는 rd-workflow-workspace/backlog/items/ 아래의 상세 경로나 - 를 적습니다: $b. 만든 것은 없습니다." ;; esac
    if [[ "$S_KIND" == team ]]; then [[ -f "$MAIN_WT/$b" ]]; else git -C "$MAIN_WT" cat-file -e "$S_BASE:$b" 2>/dev/null; fi \
      || die "기록에 적은 FR 상세가 시작점(${S_BASEREF#refs/*/})에 없어 줄기를 만들지 않았습니다: $b. 경로를 고치거나, FR 등록 커밋을 그 브랜치에 먼저 올리십시오."
  done < <(rec_frs "$S_REC")
}
solo_start_kind() {  # <slug> <submodule|""> — 마감 방식과 시작점
  local slug="$1" repo="$2" t dir="$MAIN_WT" b
  solo_load_pr
  if [[ -n "$repo" ]]; then
    solo_need_remote; S_KIND=team; dir="$MAIN_WT/$repo"
    [[ "$(git -C "$MAIN_WT" ls-files -s -- ":(literal)$repo" | awk '{ print $1; exit }')" == 160000 ]] && _rd_is_repo_root "$dir" \
      || die "--repo 는 초기화된 submodule 의 경로여야 합니다: $repo"
    t="$(tp_config "$MAIN_WT" "$repo" mode)" || die "팀 저장소 반영 설정을 읽지 못했습니다."
    [[ "$t" == pr ]] || die "반영 방식이 $t 인 submodule 은 이 경로를 쓸 수 없습니다. 기존 standard 절차로 진행하십시오(/small-task-implement)."
    git -C "$dir" fetch -q origin 2>/dev/null || die "팀 원격을 조회하지 못해 줄기를 만들지 않았습니다: $repo"
    b="$(tp_config "$MAIN_WT" "$repo" base)" || die "팀 저장소 반영 설정을 읽지 못했습니다."
    [[ -n "$b" ]] || b="$(solo_remote_default "$dir")"
    [[ -n "$b" ]] || die "팀 원격의 기본 브랜치를 알 수 없습니다. workflow.json 의 team_publish.base 를 정하십시오."
    t="$(tp_config "$MAIN_WT" "$repo" branch_prefix)" || die "팀 저장소 반영 설정을 읽지 못했습니다."
    S_PRBR="$t$slug"
  else
    t="$(dpr_archive_mode "$MAIN_WT" "refs/heads/$DEFAULT_BRANCH")" || die "발행 방식(archive_publish)을 판정하지 못했습니다."
    if [[ "$t" == push ]]; then S_BASE="$(git rev-parse "$S_BASEREF")"; return 0; fi
    solo_need_remote; S_KIND=pr; b="$DEFAULT_BRANCH"; S_PRBR="light/$slug"
    git -C "$dir" fetch -q origin 2>/dev/null || die "원격을 조회하지 못해 줄기를 만들지 않았습니다."
  fi
  solo_name_ok "$dir" "$S_PRBR" "$b" || die "원격에 올릴 브랜치 이름($S_PRBR)이 PR 대상($b)이나 원격 기본 브랜치와 같거나 쓸 수 없는 이름입니다. 작업 이름이나 team_publish.branch_prefix 를 바꾸십시오. 만든 것은 없습니다."
  S_BASEREF="refs/remotes/origin/$b"
  S_BASE="$(git -C "$dir" rev-parse -q --verify "$S_BASEREF^{commit}")" || die "원격의 대상 브랜치를 찾지 못했습니다: $b"
}

# worktree 를 만듭니다. 실패하면 만든 것을 되돌리고 rc 1
solo_make_wt() {  # <wt> <브랜치> <submodule|"">
  if [[ "$S_KIND" != team ]]; then git worktree add -q --no-track -b "$2" "$1" "$S_BASE"; return; fi
  git worktree add -q --detach "$1" "refs/heads/$DEFAULT_BRANCH" || return 1
  git -C "$MAIN_WT/$3" worktree add -q --no-track -b "$2" "$1/$3" "$S_BASE" && return 0
  solo_undo_wt "$1" "$2" "$3"; return 1
}
# 기록·사본의 이름. 같은 분에 같은 이름을 다시 써도 앞 작업의 기록을 덮지 않습니다.
solo_keep_name() {  # <slug>
  local k n=1 b; b="$(date '+%Y-%m-%d-%H%M')-$1"; k="$b"
  while [[ -e "$MAIN_WT/rd-workflow-workspace/.lifecycle/light/$k" ]] || git -C "$MAIN_WT" cat-file -e "refs/heads/$DEFAULT_BRANCH:rd-workflow-workspace/records/$k.md" 2>/dev/null; do
    n=$((n + 1)); k="$b-$n"
  done
  printf '%s' "$k"
}
solo_undo_wt() {
  if [[ -n "$3" ]]; then
    git -C "$MAIN_WT/$3" worktree remove --force "$1/$3" >/dev/null 2>&1; git -C "$MAIN_WT/$3" branch -q -D "$2" >/dev/null 2>&1; mkdir -p "$1/$3"
  fi
  git worktree remove --force "$1" >/dev/null 2>&1
  [[ -n "$3" ]] || git branch -q -D "$2" >/dev/null 2>&1
}

# ---------------------------------------------------------------- 확인

# 커밋하지 않은 것이 없는지. 있으면 멈춥니다.
solo_clean() {
  local g p
  if [[ "$KIND" == team ]]; then
    [[ -z "$(git status --porcelain --ignore-submodules=all)" ]] && git diff --cached --quiet --ignore-submodules=none \
      || die "$REPO 밖에 커밋하지 않은 변경이 있습니다. 이 작업은 $REPO 의 커밋만 PR 로 올립니다. 옮기거나 치운 뒤 다시 실행하십시오. 확인: git status --short"
    [[ -n "$(git for-each-ref --count=1 --contains HEAD refs/heads refs/remotes)" ]] \
      || die "바깥 저장소(overlay)에 커밋이 있습니다. 이 작업은 바깥 저장소에 커밋하지 않습니다. 확인: git log --oneline -3"
  else
    git diff --cached --quiet --ignore-submodules=none || die "stage 한 변경이 있습니다(submodule 포인터 포함). 커밋한 뒤 다시 실행하십시오."
  fi
  ! _rd_repo_has_changes "$CODE" || die "커밋하지 않은 변경이 있습니다. 커밋한 뒤 다시 실행하십시오. 확인: git -C $(printf '%q' "$CODE") status --short"
  while IFS=$'\t' read -r g p; do
    [[ -n "$p" ]] && _rd_is_repo_root "$CODE/$p" || continue
    sub_clean_rec "$CODE/$p" "$p" || die "submodule $SUB_WHY 안에 커밋하지 않은 변경이 있습니다."
  done < <(tree_subs "$CODE" HEAD)
}

# 기본 브랜치에 실제로 들어갔는가. 반영하려다 멈춘 시도(landing)는 기록을 지워 처음부터 다시 하게 합니다.
solo_landed() {
  local l
  case "$(row "$SLUG" state)" in
    landed) return 0 ;;
    landing) l="$(row "$SLUG" landed-oid)"; [[ -n "$l" ]] && is_anc "$l" "refs/heads/$DEFAULT_BRANCH" && return 0
      putl "$SLUG" state= landed-oid= ;;
  esac
  return 1
}

solo_base() {  # <커밋> → 지금 분기점
  cgit merge-base "$BASEREF" "$1" 2>/dev/null
}

cmd_verify() {
  [[ "${1:-}" == -- ]] && shift
  [[ $# -gt 0 ]] || { usage >&2; exit 2; }
  local c rc=0
  current_stream; solo_only; solo_clean
  c="$(cgit rev-parse HEAD)"
  putl "$SLUG" verify-oid=
  ev verify
  ( cd "$CODE" && env -u project_root "$@" ) || rc=$?
  [[ "$rc" -eq 0 ]] || { err "검증이 실패했습니다(종료 코드 $rc). 고쳐 커밋한 뒤 다시 실행하십시오."; exit 1; }
  if [[ "$(cgit rev-parse HEAD)" != "$c" ]] || _rd_repo_has_changes "$CODE"; then
    die "검증하는 동안 커밋이나 파일이 바뀌어 통과로 기록하지 않았습니다. 확인: git -C $(printf '%q' "$CODE") status --short"
  fi
  # 명령의 인자는 남기지 않습니다. 비밀값이 섞이면 리뷰어 글과 PR 본문까지 퍼지기 때문입니다.
  putl "$SLUG" verify-oid="$c"
  say "검증 통과를 기록했습니다($(short "$c")). 다음: 기록의 「변경 내용」 을 채우고(무엇을 검증했는지 포함) $RD light review"
}

# ---------------------------------------------------------------- 크기 확인

# <base> <커밋> → "<항목>\t<설명>" 줄(기준을 넘은 것만). 세지 못하면 rc 1
solo_size() {
  local rec a d p q gen=$'\n' nf=0 nl=0 mods=$'\n' nm=0 schema="" m base test x v seen
  cgit diff --numstat -z -M "$1" "$2" > "$_TMP/num" 2>/dev/null || return 1
  # 사라진 경로(이름을 바꾼 파일의 옛 경로 포함)는 기준 커밋의 속성으로, 남은 경로는 리뷰할 커밋의 속성으로 봅니다. .gitattributes 도 함께 옮겨질 수 있습니다.
  { cgit diff --name-only --no-renames --diff-filter=D -z "$1" "$2" | cgit check-attr --source="$1" -z --stdin linguist-generated \
    && cgit diff --name-only --no-renames --diff-filter=d -z "$1" "$2" | cgit check-attr --source="$2" -z --stdin linguist-generated; } > "$_TMP/gen" 2>/dev/null || return 1
  while IFS= read -r -d '' p && IFS= read -r -d '' x && IFS= read -r -d '' v; do
    case "$v" in set|true) gen="$gen$p"$'\n' ;; esac
  done < "$_TMP/gen"
  while IFS= read -r -d '' rec; do
    a="${rec%%$'\t'*}"; rec="${rec#*$'\t'}"; d="${rec%%$'\t'*}"; p="${rec#*$'\t'}"
    [[ "$a" =~ ^[0-9]+$ ]] || a=0; [[ "$d" =~ ^[0-9]+$ ]] || d=0
    # 이름을 바꾼 파일은 옛 이름과 새 이름이 다음 두 칸에 옵니다. 옮겨서 사라지는 자리도 바뀐 곳이므로 둘 다 봅니다.
    x=""; if [[ -z "$p" ]]; then IFS= read -r -d '' x; IFS= read -r -d '' p; fi
    seen=0; test=1
    for q in "$p" ${x:+"$x"}; do
      base="${q##*/}"
      case "$q" in rd-workflow-workspace/*) continue ;; esac
      case "$base" in *.lock|package-lock.json|npm-shrinkwrap.json|pnpm-lock.yaml|go.sum|bun.lockb|*.min.*|*.map|*.snap) continue ;; esac
      case "$gen" in *$'\n'"$q"$'\n'*) continue ;; esac
      seen=1
      case "/$q" in */migrations/*) schema="${schema:+$schema, }$q" ;; *)
        case "$base" in *.sql|*.prisma|schema.*|*.proto|*.graphql|openapi*|swagger*) schema="${schema:+$schema, }$q" ;; esac ;; esac
      case "/$q" in */test/*|*/tests/*|*/__tests__/*|*/spec/*|*/e2e/*|*/fixtures/*|*Tests/*) continue ;; esac
      case "$base" in test_*|*_test.*|*.test.*|*.spec.*|*_spec.*|*Test.*|*Tests.*) continue ;; esac
      test=0
      [[ "$base" != *.md ]] || continue
      case "$q" in */*/*) m="${q#*/}"; m="${q%%/*}/${m%%/*}" ;; */*) m="${q%%/*}" ;; *) m=. ;; esac
      case "$mods" in *$'\n'"$m"$'\n'*) ;; *) mods="$mods$m"$'\n'; nm=$((nm + 1)) ;; esac
    done
    nf=$((nf + seen)); [[ "$test" == 1 ]] || nl=$((nl + a + d))
  done < "$_TMP/num"
  [[ "$nm" -le "$SOLO_MAX_MODULES" ]] || printf 'modules\t바뀐 폴더 %s개(기준 %s개까지): %s\n' "$nm" "$SOLO_MAX_MODULES" "$(printf '%s' "$mods" | sed '/^$/d' | tr '\n' ' ')"
  [[ "$nf" -le "$SOLO_MAX_FILES" ]] || printf 'files\t바뀐 파일 %s개(기준 %s개까지)\n' "$nf" "$SOLO_MAX_FILES"
  [[ "$nl" -le "$SOLO_MAX_LINES" ]] || printf 'lines\t바뀐 줄 %s줄(기준 %s줄까지, 테스트 제외)\n' "$nl" "$SOLO_MAX_LINES"
  [[ -z "$schema" ]] || printf 'schema\t데이터 형식·공개 인터페이스 파일: %s\n' "$schema"
}

solo_size_gate() {  # <base> <커밋> <이유|"">
  local over k d done_ new=""
  over="$(solo_size "$1" "$2")" || die "바뀐 파일을 세지 못해 리뷰를 시작하지 않았습니다."
  done_=",$(row "$SLUG" size-ok),"
  while IFS=$'\t' read -r k d; do
    [[ -n "$k" ]] || continue
    case "$done_" in *",$k,"*) continue ;; esac
    new="$new$k"$'\t'"$d"$'\n'
  done <<< "$over"
  [[ -n "$new" ]] || return 0
  if [[ -z "$3" ]]; then
    err "변경이 standard 기준보다 큽니다. 리뷰를 시작하지 않았습니다:"
    printf '%s' "$new" | cut -f2 | sed 's/^/  - /' >&2
    err "full 로 올리려면: $RD light upgrade --to full --source-fr <경로|->"
    err "standard 로 이어 가려면 이유를 적습니다(기록에 남고 리뷰어도 읽습니다): $RD light review --keep-standard \"<이유>\""
    exit 5
  fi
  done_="${done_#,}"; done_="${done_%,}"
  while IFS=$'\t' read -r k d; do
    [[ -n "$k" ]] || continue
    rec_add_line "크기 확인" "- $d — standard 유지: $3"; done_="${done_:+$done_,}$k"
  done <<< "$new"
  putl "$SLUG" size-ok="$done_"
}

# ---------------------------------------------------------------- 리뷰

solo_field() { awk -v k="- $2:" '$0 == "## Branch Context" { f = 1; next } f && /^## / { exit } f && index($0, k) == 1 { sub(/^[^:]*:[ \t]*/, ""); print; exit }' "$1/SESSION.md" 2>/dev/null; }
solo_status() { extract_section "$1/SESSION.md" "Status" | trim_blank_lines; }
solo_sess() {  # → SD(지금 세션 폴더의 상대 경로). 없으면 rc 1
  local s; s="$(row "$SLUG" review-session)"; SD="$SOLO_REVIEW_REL/$s"
  [[ -n "$s" && -f "$SD/SESSION.md" ]]
}
solo_converged() { CONV="$(RD_AGENT="$(solo_agent)" bash "$SCRIPT_DIR/../run_review_turn.sh" --converged "$SD" 2>&1)"; }
solo_open_ok() { [[ "$(awk -f "$SCRIPT_DIR/../hooks/_open_issues.awk" "$SD/CHECKPOINT.md" 2>/dev/null)" == ok ]]; }
solo_open() { extract_section "$SD/CHECKPOINT.md" "Open Issues" | _strip_html_comments | trim_blank_lines; }
solo_latest() { find "$SD/turns" -maxdepth 1 -name '*.md' | sort | tail -n 1; }
solo_next_author() { local l; l="$(solo_latest)"; l="${l##*/}"; printf '%s/turns/%03d_author.md' "$SD" "$(( 10#${l:0:3} + 1 ))"; }

# 리뷰한 변경(B0→R)을 지금 분기점 위로 옮긴 트리가 지금 커밋의 트리와 같은가 (spec D6 2번)
#   rc 0 같음 / 1 다름·판정 불가(사유 SAME_WHY)
solo_same() {  # <커밋>
  local b0 r b1 t
  SAME_WHY="리뷰 뒤 코드가 바뀌었습니다"
  b0="$(solo_field "$SD" review-base-oid)"; r="$(solo_field "$SD" review-head-oid)"
  [[ -n "$b0" && -n "$r" ]] && b1="$(solo_base "$1")" || { SAME_WHY="리뷰한 커밋과 지금 커밋을 견주지 못했습니다"; return 1; }
  t="$(cgit merge-tree --write-tree --no-messages --name-only --merge-base="$b0" "$b1" "$r" 2>/dev/null)" \
    || { SAME_WHY="리뷰한 변경과 기본 브랜치의 새 변경이 충돌해, 충돌을 푼 코드를 다시 리뷰해야 합니다"; return 1; }
  [[ "$t" == "$(solo_tree "$1")" ]]
}

# 첫 턴이나 재확인 턴의 Author 글. 이의에 답하는 턴은 작업 세션이 직접 씁니다.
solo_write_turn() {  # <파일> <앞 세션 폴더|""> <한 줄 설명>
  local rec="$WT/$SOLO_REC_REL" v
  v="$(row "$SLUG" verify-oid)"
  { printf '# Author\n%s\n\n## Summary\n%s\n\n완료 기준·결정·범위 밖은 기록 한 장(%s)에 있습니다.\n\n## PR 본문\n' "$SOLO_TURN_MARK" "$3" "$SOLO_REC_REL"
    extract_section "$rec" "변경 내용" | trim_blank_lines
    if [[ -n "$v" && "$(solo_tree "$v")" == "$(solo_tree HEAD)" ]]; then printf '\n## 검증 기록\n- 이 커밋의 검증이 통과했습니다(rd light verify, %s). 무엇을 돌렸는지는 PR 본문에 있습니다.\n' "$(short "$v")"
    else printf '\n## 검증 기록\n- 이 커밋의 통과 기록이 아직 없습니다. 마감 전에 다시 검증합니다.\n'; fi
    if [[ -n "$2" ]]; then
      printf '\n## 앞 리뷰 세션\n%s\n\n기준 커밋이 바뀌었거나 앞 세션이 닫혀 새 세션으로 이어 갑니다. 앞 세션에 남아 있던 이의:\n' "$2"
      ( SD="$2"; solo_open )
      session_out_of_scope "$2" | sed 's/^/- 앞 세션 /'
    fi; } > "$1" || die "Author 턴을 쓰지 못했습니다: $1"
}

solo_new_session() {  # <base> <앞 세션 폴더|"">
  local out s
  out="$(RD_AGENT="$(solo_agent)" RD_REVIEW_SESSION_PARENT="$SOLO_REVIEW_REL" bash "$SCRIPT_DIR/../prepare_review_pipeline.sh" diff --base "$1" \
    --request-file "$SOLO_REC_REL" ${REPO:+--repo "$REPO"} 2>"$_TMP/prep.err")" || { cat "$_TMP/prep.err" >&2; die "리뷰 세션을 만들지 못했습니다."; }
  grep -v '^review target' "$_TMP/prep.err" >&2 || true
  s="$(printf '%s\n' "$out" | awk '/^session path:/ { getline; print; exit }')"; s="${s##*/}"
  [[ -n "$s" && -f "$SOLO_REVIEW_REL/$s/SESSION.md" ]] || die "만든 리뷰 세션을 찾지 못했습니다."
  putl "$SLUG" review-session="$s" reviewed-oid=
  SD="$SOLO_REVIEW_REL/$s"
  solo_write_turn "$SD/turns/001_author.md" "$2" "「$(rec_title "$WT/$SOLO_REC_REL")」 작업의 최종 리뷰를 부탁드립니다."
}

solo_run() {  # [실행기 인자…] — 확인 턴이 남으면 같은 명령을 이어 돌립니다
  local i args=("$@")
  ev review
  for ((i = 0; i < 20; i++)); do
    RD_AGENT="$(solo_agent)" bash "$SCRIPT_DIR/../run_review_turn.sh" "$SD" ${args[@]+"${args[@]}"} || return 1
    args=()
    [[ "$(solo_status "$SD")" == awaiting-reviewer ]] || break
  done
}

# 세션 상태를 보고 끝났으면 기록하고(rc 0), 아니면 다음 행동을 보입니다(rc 1).
solo_report() {
  local st; st="$(solo_status "$SD")"
  if solo_converged; then
    putl "$SLUG" reviewed-oid="$(solo_field "$SD" review-head-oid)"; ev reviewed
    say "리뷰가 끝났습니다($(short "$(solo_field "$SD" review-head-oid)")). 다음: $RD light finish"
    return 0
  fi
  case "$st" in
    awaiting-author)
      err "이의가 남았습니다. 고쳐 커밋하고(또는 근거로 반박하고) 답을 쓴 뒤 같은 명령을 다시 실행하십시오: $RD light review"
      err "답을 쓸 파일: $(solo_next_author)"
      solo_open >&2 ;;
    awaiting-user)
      if solo_open_ok; then
        err "이의는 없지만 리뷰가 끝나지 않았습니다 — ${CONV#*$'\t'}"
        err "턴 한도에 닿았으면 사용자에게 늘릴 턴 수를 물은 뒤: $RD light review --extend-turns <N>"
      else
        err "사용자가 정할 이의가 남았습니다. 아래를 사용자에게 묻고, 결정을 반영한 답을 $(solo_next_author) 에 쓴 뒤 이어 가십시오:"
        solo_open >&2
        err "이어서 리뷰: $RD light review --decision \"<사용자 결정>\" [--extend-turns <N>]"
        err "사용자가 이의를 덮기로 했으면: $RD light review --override \"<결정한 사람> — <그 사람이 한 말>\""
      fi ;;
    *) err "리뷰가 끝나지 않았습니다($st) — ${CONV#*$'\t'}. 다시 실행: $RD light review" ;;
  esac
  return 1
}

cmd_review() {
  local keep="" ext="" pass=() c base st prev="" lim n latest changed=0 conv=0 miss
  while [[ $# -gt 0 ]]; do
    [[ -n "${2:-}" ]] || { usage >&2; exit 2; }
    case "$1" in
      --keep-standard) keep="$2" ;;
      --extend-turns) ext="$2" ;;
      --decision|--override) [[ "${#pass[@]}" -eq 0 ]] || { usage >&2; exit 2; }; pass=("$1" "$2") ;;
      *) usage >&2; exit 2 ;;
    esac
    shift 2
  done
  need_default; current_stream; solo_only
  if solo_landed; then die "이미 기본 브랜치에 반영한 작업입니다. 남은 일: $RD light finish"; fi
  solo_clean
  miss="$(rec_missing "$WT/$SOLO_REC_REL" "목표" "완료 기준" "결정" "변경 내용")"
  [[ -z "$miss" ]] || die "기록의 빈 절을 채운 뒤 다시 실행하십시오: $miss — $WT/$SOLO_REC_REL"
  c="$(cgit rev-parse HEAD)"; base="$(solo_base "$c")" || die "기본 브랜치와의 분기점을 찾지 못했습니다."
  [[ "$(cgit rev-list --count "$base..$c")" -gt 0 ]] || die "이 줄기에서 커밋한 것이 없습니다."
  solo_size_gate "$base" "$c" "$keep"

  if ! solo_sess; then solo_new_session "$base" ""; solo_run || exit 1; solo_report; leave; fi
  if solo_converged; then
    conv=1
    if solo_same "$c"; then say "다시 리뷰하지 않아도 됩니다. 리뷰한 변경과 지금 코드가 같습니다."; solo_report; leave; fi
  fi
  st="$(solo_status "$SD")"
  if [[ "$(solo_field "$SD" review-base-oid)" != "$base" || "$st" == closed ]]; then
    solo_new_session "$base" "$SD"; solo_run || exit 1; solo_report; leave
  fi
  case "$st" in
    awaiting-author)
      latest="$(solo_latest)"
      case "$latest" in *_author.md) ;; "") solo_write_turn "$SD/turns/001_author.md" "" "「$(rec_title "$WT/$SOLO_REC_REL")」 작업의 최종 리뷰를 부탁드립니다." ;; *) solo_report; exit 1 ;; esac
      ;;
    awaiting-user)
      if [[ "${#pass[@]}" -eq 0 ]]; then
        solo_open_ok || { solo_report; exit 1; }
        [[ "$(solo_tree "$(solo_field "$SD" review-head-oid)")" == "$(solo_tree "$c")" ]] || changed=1
        latest="$(solo_latest)"
        [[ "$latest" == *_author.md ]] || latest="$(solo_next_author)"
        n="${latest##*/}"; n=$((10#${n:0:3} + 1)); lim="$(read_session_turn_limit "$SD/SESSION.md")"
        # 끝난 리뷰 뒤에 바뀐 코드를 한 번 확인하는 턴은 이의를 이어 가는 회전이 아니므로 필요한 만큼 스스로 늘립니다.
        if [[ -z "$ext" && "$changed" == 1 && "$conv" == 1 && "$n" -gt "$lim" ]]; then ext=$((n - lim)); fi
        if [[ -z "$ext" && ( "$changed" == 0 || "$n" -gt "$lim" ) ]]; then solo_report; exit 1; fi
        if [[ ! -s "$latest" ]] || grep -qF "$SOLO_TURN_MARK" "$latest"; then
          if [[ "$changed" == 1 ]]; then solo_write_turn "$latest" "" "앞 리뷰 뒤 커밋이 더해졌습니다: $(cgit log --no-merges --format='%h %s' "$(solo_field "$SD" review-head-oid)..$c" | tr '\n' ';' | cut -c1-600) 바뀐 부분을 다시 확인해 주십시오."
          else solo_write_turn "$latest" "" "턴 한도 때문에 남은 후보의 확인을 받지 못했습니다. 코드는 그대로입니다. 확인을 부탁드립니다."; fi
        fi
        if [[ "$changed" == 1 ]]; then pass=(--reopen "리뷰 뒤 바뀐 커밋 확인"); else pass=(--reopen "남은 후보 확인"); fi
      fi ;;
  esac
  [[ -z "$ext" ]] || pass+=(--extend-turns "$ext")
  putl "$SLUG" reviewed-oid=
  solo_run ${pass[@]+"${pass[@]}"} || exit 1
  solo_report; leave
}

# ---------------------------------------------------------------- 마감: 기록과 사본

solo_review_result() {  # 이 작업의 모든 세션을 요약합니다
  local d f id t t2 ans ov
  for d in "$WT/$SOLO_REVIEW_REL"/*/; do
    d="${d%/}"; [[ -f "$d/SESSION.md" ]] || continue
    printf -- '- 세션 %s: 리뷰한 커밋 %s, 턴 %s개\n' "${d##*/}" "$(short "$(solo_field "$d" review-head-oid)")" "$(find "$d/turns" -name '*.md' | wc -l | tr -d ' ')"
    [[ ! -f "$d/turn_metrics.tsv" ]] || awk -F'\t' '!/^#/ && $10 == "ok" { k = $3 " " $11 " (effort " $4 ")"; if (!(k in s)) { s[k] = 1; print "  - 리뷰어: " k } }' "$d/turn_metrics.tsv"
    ov="$(extract_section "$d/SESSION.md" "Closure Reason" | grep -m1 '^근거:' || true)"
    [[ -z "$ov" ]] || printf '  - 사용자 결정으로 종결 — %s\n' "$ov"
    while IFS=$'\t' read -r id t; do
      [[ -n "$id" ]] || continue
      ans=""
      for f in "$d"/turns/*_author.md; do [[ -f "$f" ]] && t2="$(sed -n "s/^[[:space:]]*- $id — //p" "$f" | tail -n 1)" && [[ -n "$t2" ]] && ans="$t2"; done
      printf '  - %s %s → %s\n' "$id" "$t" "${ans:-답 기록 없음}"
    done < <(for f in "$d"/turns/*_reviewer.md; do [[ -f "$f" ]] && extract_section "$f" "Findings"; done | awk 'match($0, /^- F[0-9]+/) { id = substr($0, 3, RLENGTH - 2); if (!(id in s)) { s[id] = 1; t = substr($0, RLENGTH + 1); sub(/^[ \t:—-]+/, "", t); print id "\t" t } }')
    session_out_of_scope "$d" | sed 's/^/  - /'
  done
}
solo_record_final() {  # → $_TMP/record-final.md
  local out="$_TMP/record-final.md"
  rec_drop "$WT/$SOLO_REC_REL" "리뷰 결과" > "$_TMP/r1" && rec_drop "$_TMP/r1" "걸린 시간" | awk '{ l[NR] = $0 } NF { e = NR } END { for (i = 1; i <= e; i++) print l[i] }' > "$out" \
    && { printf '\n## 리뷰 결과\n'; solo_review_result; printf '\n## 걸린 시간\n'; solo_times; } >> "$out" || die "마감 기록을 만들지 못했습니다."
}

solo_keep_dir() { printf '%s/rd-workflow-workspace/.lifecycle/light/%s' "$MAIN_WT" "$(row "$1" keep)"; }
# worktree 의 리뷰 세션 파일이 모두 사본에 있는가
solo_kept() {  # <worktree> <사본 폴더>
  local f src="$1/$SOLO_REVIEW_REL"
  [[ -s "$2/record.md" ]] || return 1
  # 사본을 만든 뒤 기록에 더 적은 것이 있으면 지우면 안 됩니다.
  [[ ! -f "$1/$SOLO_REC_REL" ]] || cmp -s "$1/$SOLO_REC_REL" "$2/handoff.md" || return 1
  [[ -d "$src" ]] || return 0
  while IFS= read -r -d '' f; do cmp -s "$f" "$2/review/${f#"$src"/}" || return 1; done < <(find "$src" -type f ! -name '.*' -print0)
}
# 기록과 모든 리뷰 세션을 기본 체크아웃의 추적하지 않는 폴더로 복사합니다. worktree 를 지우면 git 이 무시된 파일을 말없이 지우기 때문입니다.
solo_keep() {  # <기록 파일>
  local d; d="$(solo_keep_dir "$SLUG")"
  mkdir -p "$d/review" && cp "$1" "$d/record.md" && cp "$WT/$SOLO_REC_REL" "$d/handoff.md" \
    && { [[ ! -d "$WT/$SOLO_REVIEW_REL" ]] || cp -R "$WT/$SOLO_REVIEW_REL/." "$d/review/"; } && solo_kept "$WT" "$d" \
    || die "기록과 리뷰 세션의 사본을 만들지 못해 멈췄습니다(바꾼 것 없음): $d"
}

# ---------------------------------------------------------------- 마감: 확인과 커밋

solo_ready() {  # <커밋> → SOLO_B1
  local v miss
  SOLO_B1="$(solo_base "$1")" || die "기본 브랜치와의 분기점을 찾지 못했습니다."
  [[ "$(cgit rev-list --count "$SOLO_B1..$1")" -gt 0 ]] || die "이 줄기에서 커밋한 것이 없습니다."
  miss="$(rec_missing "$WT/$SOLO_REC_REL" "목표" "완료 기준" "결정" "변경 내용")"
  [[ -z "$miss" ]] || die "기록의 빈 절을 채운 뒤 다시 실행하십시오: $miss — $WT/$SOLO_REC_REL"
  solo_sess || die "아직 리뷰하지 않아 마감하지 않았습니다. 다음: $RD light review"
  solo_converged || die "리뷰가 끝나지 않아 마감하지 않았습니다 — ${CONV#*$'\t'}. 다음: $RD light review"
  solo_same "$1" || die "마감하지 않았습니다 — $SAME_WHY. 다음: $RD light verify -- <검증 명령> 뒤 $RD light review"
  v="$(row "$SLUG" verify-oid)"
  [[ -n "$v" && "$(solo_tree "$v")" == "$(solo_tree "$1")" ]] || die "지금 코드의 검증 통과 기록이 없어 마감하지 않았습니다. 다음: $RD light verify -- <검증 명령>"
}

solo_approve() {  # <승인 여부> <올릴 것 설명>
  # PR 방식은 늘 원격에 씁니다. 로컬 전용 판정으로 승인을 건너뛰지 않습니다.
  [[ "$1" != 1 ]] && [[ "$REMOTE_MODE" == remote || "$KIND" != merge ]] || return 0
  solo_load_pr
  tp_approval_required "$WT" "$SLUG" || return 0
  err "사용자 승인이 필요합니다(publish_approval 설정). 올릴 것: $2"
  err "사용자에게 물어 승인하면: $RD light finish --approved"
  exit 10
}

# 합친 트리에 기록과 FR 완료 처리를 얹습니다. 결과는 COMPOSED
solo_compose() {  # <트리> <기록 파일>
  local d="$_TMP/w" idx="$_TMP/idx" gd rel out p b frs back="rd-workflow-workspace/backlog" cap="rd-workflow-workspace/raw-captures"
  gd="$(git rev-parse --absolute-git-dir)"
  rm -rf "$d"; mkdir -p "$d/$back"
  GIT_INDEX_FILE="$idx" git read-tree "$1" || die "마감 커밋의 내용을 만들지 못했습니다."
  frs="$(rec_frs "$2")"
  if [[ -n "$frs" ]]; then
    # 다른 작업의 인덱스 변경과 충돌하지 않도록, 합친 트리의 backlog 를 임시 저장소에 꺼내 기존 명령으로 처리합니다.
    git init -q "$d" && GIT_INDEX_FILE="$idx" git ls-files -z -- "$back" "$cap" | GIT_INDEX_FILE="$idx" git checkout-index -z --stdin --prefix="$d/" \
      || die "FR 완료 처리를 준비하지 못했습니다."
    while IFS= read -r rel; do
      [[ -f "$d/$rel" ]] || die "FR 상세가 반영할 브랜치에 없어 완료 처리를 함께 넣을 수 없습니다. 올리지 않았습니다: $rel. FR 등록 커밋을 먼저 그 브랜치에 올려 받거나, 기록의 FR 줄을 - 로 바꾸고 따로 완료 처리하십시오."
      out="$(cd "$d" && project_root="$d" bash "$SCRIPT_DIR/../fr_cmd.sh" status "$(rec_fr_slug "$rel")" done --root "$d" 2>&1)" && [[ "$out" != *"이동 실패"* ]] && grep -qx -- '- status: done' "$d/$rel" \
        || { printf '%s\n' "$out" >&2; die "FR 완료 처리에 실패해 마감하지 않았습니다: $rel"; }
    done <<< "$frs"
    for p in "$back" "$cap"; do
      [[ -n "$(GIT_INDEX_FILE="$idx" git ls-files -- "$p" | head -n 1)" ]] || continue
      ( cd "$d" && GIT_DIR="$gd" GIT_WORK_TREE="$d" GIT_INDEX_FILE="$idx" git add -A -f -- "$p" ) || die "FR 완료 처리를 커밋에 담지 못했습니다."
    done
  fi
  p="rd-workflow-workspace/records/$(row "$SLUG" keep).md"
  b="$(git hash-object -w --no-filters "$2")" && GIT_INDEX_FILE="$idx" git update-index --add --cacheinfo "100644,$b,$p" \
    && COMPOSED="$(GIT_INDEX_FILE="$idx" git write-tree)" && [[ "$(git rev-parse -q --verify "$COMPOSED:$p")" == "$b" ]] \
    || die "마감 커밋에 기록이 들어가지 않아 멈췄습니다."
}

# 줄기의 변경을 <대상 끝> 위에 합친 트리 → MERGED. 충돌이면 푸는 순서를 보이고 멈춥니다.
solo_merge_tree() {  # <대상 끝> <커밋>
  local out ref="${BASEREF#refs/heads/}"; ref="${ref#refs/remotes/}"
  if ! out="$(cgit merge-tree --write-tree --name-only --no-messages --merge-base="$SOLO_B1" "$1" "$2" 2>/dev/null)"; then
    err "$ref 의 새 변경과 충돌합니다. 바뀐 것은 없습니다. 충돌 파일:"
    printf '%s\n' "$out" | sed 1d | sed 's/^/  /' >&2
    err "푸는 순서: git -C $(printf '%q' "$CODE") merge $ref → 충돌을 고쳐 커밋 → $RD light verify -- <검증 명령> → $RD light review → $RD light finish"
    exit 1
  fi
  MERGED="$out"
  [[ "$MERGED" != "$(solo_tree "$1")" ]] || die "이 줄기의 내용이 이미 $ref 에 있어 반영할 것이 없습니다."
}
solo_subject() {  # <시작> <커밋> — 줄기의 첫 커밋 제목
  cgit log --reverse --no-merges --first-parent --format=%s "$1..$2" | awk 'NR == 1'
}
solo_commit() {  # <트리> <제목> <부모…> → LAND_OID
  local tree="$1" msg="$2" first p args=() sign=(); shift 2
  first="$(cgit log --reverse --no-merges --first-parent --format=%H "$SOLO_B1..$(cgit rev-parse HEAD)" | awk 'NR == 1')"; [[ -n "$first" ]] || first=HEAD
  for p in "$@"; do args+=(-p "$p"); done
  [[ "$(cgit config --type=bool commit.gpgsign 2>/dev/null)" != true ]] || sign=(-S)
  LAND_OID="$(printf '%s\n' "$msg" | GIT_AUTHOR_NAME="$(cgit log -1 --format=%an "$first")" GIT_AUTHOR_EMAIL="$(cgit log -1 --format=%ae "$first")" \
    git -C "$CODE" commit-tree ${sign[@]+"${sign[@]}"} "${args[@]}" "$tree")" && [[ -n "$LAND_OID" ]] || die "반영할 커밋을 만들지 못했습니다."
}

# 기본 브랜치에 올릴 커밋 L (병합 방식). light 의 make_landed 자리에서 부릅니다.
solo_make_landed() {  # <B> <C> <제목|"">
  solo_merge_tree "$1" "$2"
  solo_record_final
  solo_compose "$MERGED" "$_TMP/record-final.md"
  solo_commit "$COMPOSED" "${3:-$(solo_subject "$SOLO_B1" "$2")}" "$1"
  solo_keep "$_TMP/record-final.md"
}

solo_close_issues() {  # <반영 커밋> — push 가 끝난 뒤 한 번
  local rel f url
  [[ "$(row "$SLUG" push)" == done && "$(row "$SLUG" issue)" != done ]] || return 0
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    f="$_TMP/${rel##*/}"; git show "$1:$rel" > "$f" 2>/dev/null || continue
    grep -q '^- github-issue: *[^ -]' "$f" || continue
    url="$(bash "$SCRIPT_DIR/../issue_queue.sh" commit-url "$1" 2>/dev/null)" && bash "$SCRIPT_DIR/../issue_queue.sh" close-fr "$f" --commit-url "$url" --skip-closed \
      || { err "연결된 Issue 를 닫지 못했습니다. 반영은 끝났습니다. 다시 실행하면 이어서 닫습니다: $RD light finish"; return 0; }
  done < <(rec_frs "$WT/$SOLO_REC_REL")
  putl "$SLUG" issue=done
}

# ---------------------------------------------------------------- 마감: PR

solo_gh_repo() {  # origin → gh 의 --repo 값([호스트/]소유자/저장소). 로컬 경로는 그대로
  local u h; u="$(cgit remote get-url origin)" || return 1
  h="$(_tp_url_host "$u")"; u="${u%/}"; u="${u%.git}"
  [[ -n "$h" ]] || { printf '%s' "$u"; return 0; }
  case "$u" in *://*) u="${u#*://}"; u="${u#*/}" ;; *) u="${u#*:}" ;; esac
  printf '%s/%s' "$h" "$u"
}

solo_pr_body() {  # → $_TMP/body
  local rel refs
  tp_pr_body_from_turns "$WT" "$WT/$SD/turns" > "$_TMP/body" && [[ -s "$_TMP/body" ]] || die "PR 본문을 찾지 못했습니다. 기록의 「변경 내용」 을 채우고 $RD light review 를 다시 실행하십시오."
  while IFS= read -r rel; do
    [[ -n "$rel" && -f "$WT/$rel" ]] || continue
    refs="$(bash "$SCRIPT_DIR/../issue_queue.sh" issue-refs "$WT/$rel" --closes 2>/dev/null </dev/null)" || { err "FR 의 github-issue 를 읽지 못해 PR 본문에 Closes 줄을 넣지 않았습니다: $rel"; continue; }
    [[ -z "$refs" ]] || printf '%s\n' "$refs" | sed 's/^/Closes /' >> "$_TMP/refs"
  done < <(rec_frs "$WT/$SOLO_REC_REL")
  [[ ! -s "$_TMP/refs" ]] || { printf '\n'; cat "$_TMP/refs"; } >> "$_TMP/body"
}

solo_finish_pr() {  # <승인 여부> <제목|"">
  local c b base name old new next tip state url out title tree prev parents=() u st bb n=0
  solo_need_remote; solo_load_pr; solo_clean
  base="${BASEREF#refs/remotes/origin/}"; name="$(row "$SLUG" pr-branch)"
  cgit fetch -q origin 2>/dev/null || die "원격을 조회하지 못해 올리지 않았습니다. 다시 실행하십시오: $RD light finish"
  solo_name_ok "$CODE" "$name" "$base" || die "원격에 올릴 브랜치 이름($name)이 PR 대상이나 원격 기본 브랜치와 같아 올리지 않았습니다."
  url="$(row "$SLUG" pr-url)"
  if [[ -n "$url" ]]; then
    st="$(tp_pr_state "$url")"
    case "${st%%$'\t'*}" in
      MERGED)
        [[ "$(cgit rev-parse HEAD)" == "$(row "$SLUG" source-oid)" ]] || die "PR 이 이미 병합됐고($url), 그 뒤에 더한 커밋은 올리지 않았습니다. 새 줄기로 시작해 옮기십시오. 확인: git -C $(printf '%q' "$CODE") log --oneline $(short "$(row "$SLUG" source-oid)")..HEAD"
        say "PR 이 이미 병합됐습니다: $url. 정리는 기본 체크아웃에서 $RD task list 를 실행할 때 합니다."; return 0 ;;
      CLOSED) die "PR 이 병합 없이 닫혔습니다: $url. 다시 열지(gh pr reopen) 그만둘지 사용자에게 물으십시오." ;;
      ERROR) die "PR 상태를 조회하지 못했습니다($url): ${st##*$'\t'}" ;;
    esac
  fi
  c="$(cgit rev-parse HEAD)"; solo_ready "$c"
  b="$(cgit rev-parse "$BASEREF")"; old="$(row "$SLUG" pr-head)"; next="$(row "$SLUG" pr-next)"
  out="$(cgit ls-remote origin "refs/heads/$name" 2>/dev/null)" || die "원격의 작업 브랜치를 조회하지 못했습니다."
  tip="${out%%[[:space:]]*}"
  # push 뒤 기록 전에 끊겼으면 올리려던 커밋이 원격 끝입니다. 그 커밋을 만든 원본(prev)까지 되살려, 코드가 그대로면 다시 올리지 않고 이어 갑니다.
  if [[ -n "$tip" && "$tip" == "$next" && "$old" != "$next" ]]; then old="$next"; prev="$(row "$SLUG" pr-next-source)"; fi
  [[ "$tip" == "$old" ]] || die "원격 브랜치 $name 의 끝($(short "${tip:-없음}"))이 이 작업이 올린 커밋이 아닙니다. 강제로 올리지 않습니다. 확인: git -C $(printf '%q' "$CODE") log --oneline -5 origin/$name"
  title="$(rec_title "$WT/$SOLO_REC_REL")"; title="${title:-$SLUG}"
  solo_approve "$1" "$name → $base PR 「${title}」"
  solo_pr_body; solo_merge_tree "$b" "$c"; solo_record_final
  tree="$MERGED"
  prev="${prev:-$(row "$SLUG" source-oid)}"
  if [[ -n "$old" ]] && { [[ "$prev" == "$c" ]] && cgit merge-base --is-ancestor "$b" "$old" || [[ "$(solo_tree "$old")" == "$tree" ]]; }; then
    solo_keep "$_TMP/record-final.md"; new="$old"; putl "$SLUG" state=pr pr-head="$new" source-oid="$c"
    say "코드는 이미 올라가 있어 PR 본문만 맞춥니다."
  else
    if [[ "$KIND" == pr ]]; then solo_compose "$MERGED" "$_TMP/record-final.md"; tree="$COMPOSED"; fi
    if [[ -n "$old" ]]; then parents=("$old"); cgit merge-base --is-ancestor "$b" "$old" || parents+=("$b"); else parents=("$b"); fi
    u="$2"
    if [[ -z "$u" && -n "$prev" ]] && cgit merge-base --is-ancestor "$prev" "$c"; then u="$(solo_subject "$prev" "$c")"; fi
    solo_commit "$tree" "${u:-$(solo_subject "$SOLO_B1" "$c")}" "${parents[@]}"; new="$LAND_OID"
    solo_keep "$_TMP/record-final.md"
    putl "$SLUG" pr-next="$new" pr-next-source="$c"
    if ! { out="$(cgit push -q --no-follow-tags --recurse-submodules=no origin "$new:refs/heads/$name" 2>&1)" || rd_int_rc $?; }; then
      err "push 하지 못했습니다:"; printf '%s\n' "$out" >&2; die "원인을 해소한 뒤 다시 실행하십시오: $RD light finish"
    fi
    putl "$SLUG" state=pr pr-head="$new" source-oid="$c"
    say "push — 완료 (origin/$name $(short "$new"))"
  fi
  # 열린 PR 이 있으면 본문만 고치고, 없으면 만듭니다.
  tree="$(solo_gh_repo)" || die "origin 저장소를 알 수 없습니다."
  if [[ -z "$url" ]]; then
    out="$(tp_gh "$_TP_GH_LIMIT" pr list --repo "$tree" --head "$name" --state open --json url,state,baseRefName 2>"$_TMP/gh.err")" && out="$(printf '%s' "$out" | _tp_pr_list_parse)" \
      || die "PR 을 조회하지 못했습니다: $(head -n 1 "$_TMP/gh.err"). push 는 끝났습니다. 다시 실행하면 이어 갑니다: $RD light finish"
    while IFS=$'\t' read -r st u bb; do
      [[ "$st" == OPEN ]] || continue
      n=$((n + 1)); url="$u"
      [[ "$bb" == "$base" ]] || die "열린 PR 의 대상 브랜치($bb)가 $base 가 아닙니다: $u"
    done <<< "$out"
    [[ "$n" -le 1 ]] || die "브랜치 $name 에 열린 PR 이 둘 이상입니다. 하나만 남기고 다시 실행하십시오."
  fi
  if [[ -n "$url" ]]; then
    tp_gh "$_TP_GH_LIMIT" pr edit "$url" --body-file "$_TMP/body" >/dev/null 2>"$_TMP/gh.err" || die "PR 본문을 고치지 못했습니다($url): $(head -n 1 "$_TMP/gh.err"). 다시 실행하십시오: $RD light finish"
    say "PR 갱신 — $url"
  else
    { out="$(tp_gh "$_TP_GH_LIMIT" pr create --repo "$tree" --base "$base" --head "$name" --title "$title" --body-file "$_TMP/body" 2>"$_TMP/gh.err")" || rd_int_rc $?; } \
      && url="$(printf '%s\n' "$out" | grep -Eo 'https?://[^[:space:]]+' | tail -n 1)" && [[ -n "$url" ]] \
      || die "PR 을 만들지 못했습니다: $(head -n 1 "$_TMP/gh.err"). push 는 끝났습니다. 다시 실행하면 이어 갑니다: $RD light finish"
    say "PR 생성 — $url"
  fi
  putl "$SLUG" pr-url="$url"; ev pr
  say "수정 요청이 오면 이 탭에서 고쳐 커밋하고 verify·review·finish 를 다시 실행합니다. 병합된 뒤 정리는 기본 체크아웃의 $RD task list 가 합니다."
}

# ---------------------------------------------------------------- 정리(PR)

# PR 줄기를 지워도 되는가. rc 1 이면 NOTE 에 사유(검토 중이면 빈 값)
solo_sweep_ok() {  # <slug>
  local s="$1" st url
  local repo dir; repo="$(row "$s" repo)"; dir="$MAIN_WT${repo:+/$repo}"
  url="$(row "$s" pr-url)"; [[ -n "$url" ]] || return 1
  solo_load_pr
  st="$(tp_pr_state "$url")"
  case "${st%%$'\t'*}" in
    MERGED) ;;
    ERROR) NOTE="PR 상태를 조회하지 못해 지우지 않음 — ${st##*$'\t'}"; return 1 ;;
    CHANGES_REQUESTED) NOTE="PR 에 수정 요청이 있음 — $url"; return 1 ;;
    CLOSED) NOTE="PR 이 병합 없이 닫힘 — $url. 다시 열지 그만둘지 정하십시오"; return 1 ;;
    *) return 1 ;;
  esac
  [[ "$(printf '%s' "$st" | cut -f3)" == "$(row "$s" pr-head)" ]] || { NOTE="병합된 PR 의 끝이 이 작업이 올린 커밋과 달라 지우지 않음 — $url"; return 1; }
  [[ "$(git -C "$dir" rev-parse -q --verify "refs/heads/$(row "$s" fr-branch)")" == "$(row "$s" source-oid)" ]] || { NOTE="PR 에 올리지 않은 커밋이 있어 지우지 않음"; return 1; }
}
# 브랜치 없이(detached) 만든 커밋은 worktree 와 함께 사라집니다. 작업 worktree 와 팀 저장소 worktree 의 HEAD 가 모두 ref 에 있는지 봅니다. rc 1 이면 NOTE
solo_heads_kept() {  # <worktree> <submodule|"">
  local d
  for d in "$1" ${2:+"$1/$2"}; do
    [[ -e "$d/.git" ]] || continue
    [[ -n "$(git -C "$d" for-each-ref --count=1 --contains HEAD refs/heads refs/remotes refs/tags 2>/dev/null)" ]] \
      || { NOTE="어느 브랜치에도 없는 커밋이 체크아웃돼 있어 지우지 않음. 남기려면: git -C $(printf '%q' "$d") branch <이름>"; return 1; }
  done
}
# 팀 worktree 를 먼저 지웁니다. rc 1 이면 NOTE
solo_sweep_team_wt() {  # <slug> <overlay worktree>
  local repo rc=0 info; repo="$(row "$1" repo)"
  [[ -e "$2/$repo/.git" ]] || return 0
  info="$(cd "$MAIN_WT/$repo" && rd_worktree_remove_safe "$2/$repo")" || rc=$?
  if [[ "$rc" -eq 1 ]]; then info="$(rd_worktree_hold_info "${info%%$'\t'*}" "${info#*$'\t'}" "$2/$repo")"; NOTE="${info%%$'\t'*}. 확인: ${info#*$'\t'}"; return 1; fi
  [[ "$rc" -eq 0 ]] || { NOTE="팀 저장소 worktree 제거 실패 (${info//$'\n'/ })"; return 1; }
  mkdir -p "$2/$repo"
}
solo_fr_todo() {  # <slug> — 팀 작업의 FR 완료 처리 안내
  local rel
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    printf '남은 일: %s — PR 이 병합됐습니다. FR 완료 처리: bash rd-workflow/scripts/fr_cmd.sh status %s done (실행한 뒤 커밋)\n' "$1" "$(rec_fr_slug "$rel")"
  done < <(rec_frs "$(solo_keep_dir "$1")/record.md" 2>/dev/null)
}
