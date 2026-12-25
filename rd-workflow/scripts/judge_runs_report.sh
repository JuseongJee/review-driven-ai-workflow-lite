#!/usr/bin/env bash
# judge_runs_report.sh — 여러 리뷰 세션의 judge_runs.tsv 를 모아 판정 분포와 판정 뒤 종결까지 걸린 턴 수를 보인다.
# 사용: bash rd-workflow/scripts/judge_runs_report.sh [<디렉터리>...]   (rd review judge-stats 로도 부른다)
#   <디렉터리>: 프로젝트 루트(rd-workflow-workspace/handoffs/review_pipeline 이 있는 곳), 세션들이 든 디렉터리,
#   세션 디렉터리(SESSION.md 가 있는 곳) 가운데 무엇이든. 없으면 현재 프로젝트 루트.
# 읽기만 한다. 판정 기록의 열은 review_common.sh 의 append_judge_run 이 정본이다.
set -uo pipefail

usage() {
  cat <<'EOF'
사용법: bash rd-workflow/scripts/judge_runs_report.sh [<디렉터리>...]
  여러 리뷰 세션의 judge_runs.tsv 를 모아 판정 도구·모델별 판정 분포와 판정 뒤 종결까지 걸린 턴 수를 보입니다.
  <디렉터리>: 프로젝트 루트, 세션들이 든 디렉터리(review_pipeline), 세션 디렉터리 가운데 무엇이든.
              여러 개를 줄 수 있습니다(예: ~/@privatecodes/* ~/@workcodes/*). 없으면 현재 프로젝트 루트.
  같은 세션 ID 가 여러 체크아웃에 있으면 턴이 더 많이 남은 사본 하나만 셉니다.
EOF
}

case "${1:-}" in -h|--help) usage; exit 0 ;; esac

PIPE_REL="rd-workflow-workspace/handoffs/review_pipeline"
if [[ $# -eq 0 ]]; then
  root="$(git rev-parse --show-toplevel 2>/dev/null)" || root="$(pwd)"
  set -- "$root"
fi

# 세션 디렉터리 목록을 모은다.
sessions=()
add_children() { local d; for d in "$1"/*/; do [[ -f "${d}SESSION.md" ]] && sessions+=("${d%/}"); done; return 0; }
for arg in "$@"; do
  arg="${arg%/}"
  if [[ -f "${arg}/SESSION.md" ]]; then sessions+=("$arg")
  elif [[ -d "${arg}/${PIPE_REL}" ]]; then add_children "${arg}/${PIPE_REL}"
  elif [[ -d "$arg" ]]; then
    before=${#sessions[@]}; add_children "$arg"
    if [[ ${#sessions[@]} -eq $before ]]; then echo "judge_runs_report: 리뷰 세션이 없어 건너뜁니다: ${arg}" >&2; fi
  else
    echo "judge_runs_report: 디렉터리가 아니어서 건너뜁니다: ${arg}" >&2
  fi
done

# 세션마다 한 번 awk 로 사실을 뽑는다.
#   S <idx> <sid> <status> <closure> <revs(쉼표)> <last>   — revs·last 는 turns/ 가 있으면 파일 이름, 없으면 turn_metrics.tsv
#   J <idx> <judge_runs.tsv 의 11 열>
collect() {
  local idx=0 d sid f n revs last files
  for d in "${sessions[@]+"${sessions[@]}"}"; do
    idx=$((idx + 1)); sid="$(basename "$d")"; revs=""; last=""
    for f in "$d"/turns/[0-9][0-9][0-9]_*.md; do
      [[ -f "$f" ]] || continue
      n="${f##*/}"; n="${n:0:3}"
      case "$f" in *_reviewer.md|*_codex.md) revs="${revs:+${revs},}$((10#$n))" ;; esac
      if [[ -z "$last" ]] || [[ $((10#$n)) -gt $last ]]; then last=$((10#$n)); fi
    done
    files=("$d/SESSION.md")
    [[ -f "$d/turn_metrics.tsv" ]] && files+=("$d/turn_metrics.tsv")
    [[ -f "$d/judge_runs.tsv" ]] && files+=("$d/judge_runs.tsv")
    awk -F'\t' -v idx="$idx" -v sid="$sid" -v revs="$revs" -v last="$last" '
      function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }
      FNR == 1 { kind = FILENAME; sub(/.*\//, "", kind) }
      kind == "SESSION.md" {
        if ($0 == "## Status") { sec = "st"; next }
        if ($0 == "## Closure Reason") { sec = "cr"; next }
        if ($0 ~ /^## /) { sec = ""; next }
        if (incom) { if (index($0, "-->")) incom = 0; next }
        if ($0 ~ /^[ \t]*<!--/) { if (!index($0, "-->")) incom = 1; next }
        if (sec == "st" && st == "" && NF) st = trim($0)
        if (sec == "cr" && cr == "" && NF) cr = trim($0)
        next
      }
      kind == "turn_metrics.tsv" {
        if ($1 ~ /^#/ || $1 !~ /^[0-9]+$/ || $2 == "judge") next
        t = $1 + 0
        if (!(t in seen)) { seen[t] = 1; mrevs = mrevs (mrevs == "" ? "" : ",") t; if (t > mlast) mlast = t }
        next
      }
      kind == "judge_runs.tsv" {
        if ($1 ~ /^#/ || NF < 10) next
        printf "J\t%s", idx; for (i = 1; i <= 11; i++) printf "\t%s", (i <= NF ? $i : ""); printf "\n"
        next
      }
      END {
        if (revs == "" && mrevs != "") { revs = mrevs; last = mlast }
        if (st == "") st = "-"
        if (cr == "") cr = "-"
        printf "S\t%s\t%s\t%s\t%s\t%s\t%s\n", idx, sid, st, cr, (revs == "" ? "-" : revs), (last == "" ? "-" : last)
      }' "${files[@]}" 2>/dev/null
  done
}

# LC_ALL=C — 판정 이름(한글)을 바이트로 비교한다. macOS awk 는 en_US.UTF-8 에서 서로 다른 한글을 == 로 같다고 한다.
collect | LC_ALL=C awk -F'\t' '
  function sortn(a, n,   i, j, v) { for (i = 2; i <= n; i++) { v = a[i]; j = i - 1; while (j >= 1 && a[j] > v) { a[j + 1] = a[j]; j-- } a[j + 1] = v } }
  function stats(a, n,   i, s, med) {
    if (n == 0) return "세션 0개"
    s = 0; for (i = 1; i <= n; i++) s += a[i]
    sortn(a, n)
    med = (n % 2) ? a[(n + 1) / 2] : (a[n / 2] + a[n / 2 + 1]) / 2
    return sprintf("세션 %d개, 평균 %.1f, 중앙값 %s", n, s / n, med)
  }
  function ended(s) { return s == "closed" || s == "awaiting-user" }
  $1 == "S" {
    i = $2; sid[i] = $3; st[i] = $4; cr[i] = $5; revs[i] = $6; last[i] = $7
    nrev[i] = ($6 == "-") ? 0 : split($6, tmp, ",")
    score = (last[i] == "-") ? -1 : last[i] + 0
    if (!($3 in best) || score > bscore[$3]) { best[$3] = i; bscore[$3] = score }
    next
  }
  $1 == "J" { nj++; J[nj] = $0; next }
  END {
    nsess = 0; for (s in best) { nsess++; keep[best[s]] = 1 }
    # 판정 실행(세션·턴·후보·모델 하나)과 이의별 판정
    for (k = 1; k <= nj; k++) {
      split(J[k], f, "\t")
      i = f[2]; if (!(i in keep)) continue
      turn = f[3] + 0; cand = f[6]; model = f[7]; id = f[8]; v = f[9]; cat = f[10]; status = f[12]
      g = cand "\t" model
      if (!(g in gseen)) { gseen[g] = 1; gorder[++ng] = g }
      run = i SUBSEP turn SUBSEP g
      if (!(run in rseen)) { rseen[run] = 1; runs[g]++; if (status == "ok") rok[g]++; else rbad[g]++ }
      nrows++
      jany[i] = 1
      if (status != "ok" || id == "-") continue
      obj[g]++; vc[g, v]++
      if (v != "판정 없음") {
        if (!(cat in cseen)) { cseen[cat] = 1; corder[++nc] = cat }
        cv[cat, v]++
      }
      if (!(i in jfirst) || turn < jfirst[i]) jfirst[i] = turn
      jt = i SUBSEP turn
      if (!(jt in jtseen)) { jtseen[jt] = 1; jcount[i]++ }
    }
    njs = 0; for (i in jfirst) njs++
    printf "판정 기록 집계 — 세션 %d개 (성공한 판정이 있는 세션 %d개, 판정 기록 %d줄)\n\n", nsess, njs, nrows

    print "1. 판정 도구·모델별 판정 분포 (판정 실행 = 한 세션의 한 턴에서 부른 판정, 이의 = 성공한 판정의 이의별 줄)"
    printf "후보\t모델\t판정 실행\t성공\t실패\t이의\t지금 고침\t알려진 한계\t걷어냄\t판정 없음\n"
    if (ng == 0) print "(판정 기록 없음)"
    for (k = 1; k <= ng; k++) {
      g = gorder[k]
      printf "%s\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\n", g, runs[g], rok[g], rbad[g], obj[g], vc[g, "지금 고침"], vc[g, "알려진 한계"], vc[g, "걷어냄"], vc[g, "판정 없음"]
    }

    print ""
    print "2. 범주별 판정 (성공한 판정의 이의, 판정 없음 제외)"
    printf "범주\t지금 고침\t알려진 한계\t걷어냄\n"
    if (nc == 0) print "(없음)"
    for (k = 1; k <= nc; k++) { c = corder[k]; printf "%s\t%d\t%d\t%d\n", c, cv[c, "지금 고침"], cv[c, "알려진 한계"], cv[c, "걷어냄"] }

    print ""
    print "3. 판정 뒤 종결까지 걸린 턴 (첫 성공 판정을 부른 Reviewer 턴부터 세션의 마지막 턴까지)"
    printf "세션\t첫 판정 턴\t판정 횟수\t마지막 턴\t판정 뒤 턴\t판정 뒤 Reviewer 턴\t상태\t종결 사유\n"
    n3 = 0; for (i in jfirst) order3[++n3] = i
    for (a = 2; a <= n3; a++) { v = order3[a]; b = a - 1; while (b >= 1 && sid[order3[b]] > sid[v]) { order3[b + 1] = order3[b]; b-- } order3[b + 1] = v }
    if (n3 == 0) print "(성공한 판정이 있는 세션 없음)"
    na = 0
    for (k = 1; k <= n3; k++) {
      i = order3[k]; t = jfirst[i]
      after = "-"; rafter = "-"
      if (last[i] != "-") {
        after = last[i] - t
        rafter = 0; m = split(revs[i], rv, ","); for (x = 1; x <= m; x++) if (rv[x] + 0 > t) rafter++
      }
      state = ended(st[i]) ? st[i] : st[i] " (진행 중)"
      printf "%s\t%03d\t%d\t%s\t%s\t%s\t%s\t%s\n", sid[i], t, jcount[i], (last[i] == "-" ? "-" : sprintf("%03d", last[i])), after, rafter, state, cr[i]
      if (ended(st[i]) && after != "-") { na++; A[na] = after; B[na] = rafter; D[na] = rafter }
    }
    print "끝난 세션(closed·awaiting-user)의 판정 뒤 턴: " stats(A, na)
    print "끝난 세션(closed·awaiting-user)의 판정 뒤 Reviewer 턴: " stats(B, na)

    print ""
    print "4. 비교 기준 — 판정 뒤 Reviewer 턴과, 판정 없이 Reviewer 턴이 5 이상인 끝난 세션의 4번째 Reviewer 턴 뒤 Reviewer 턴"
    nbase = 0; nunk = 0
    for (s in best) {
      i = best[s]
      if ((i in jany) || !ended(st[i])) continue
      if (revs[i] == "-") { nunk++; continue }
      if (nrev[i] >= 5) C[++nbase] = nrev[i] - 4
    }
    print "판정 있는 세션(첫 판정 뒤): " stats(D, na)
    print "판정 없는 세션(4번째 Reviewer 턴 뒤): " stats(C, nbase)
    if (nunk > 0) printf "턴 기록(turns/·turn_metrics.tsv)이 없어 비교에서 뺀 판정 없는 끝난 세션: %d개\n", nunk
    print "주의: 판정 없는 세션은 대부분 판정 기능 이전 세션이라 작업 성격·시기 차이가 섞입니다. 정기 판정은 4번째 Reviewer 턴부터 불리므로 그 지점 뒤를 비교합니다."
  }'
