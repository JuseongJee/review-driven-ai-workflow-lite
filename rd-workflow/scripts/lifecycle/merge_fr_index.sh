#!/usr/bin/env bash
# merge_fr_index.sh <base> <ours> <theirs> — FUTURE_REQUESTS.md 행 집합 3-way 병합.
#   인덱스는 제목(두 번째 컬럼)을 키로 하는 행 집합이다. git 의 줄 병합은 양쪽이 표 끝에 서로 다른
#   행을 append 하면 반드시 충돌하므로(등록 커밋이 기본 브랜치에 먼저 쌓이는 구조에서 흔함),
#   archive.sh 가 인덱스 단독 충돌을 이 규칙으로 해결한다 (spec D7).
#   허용 문법(세 입력 모두 검증, 하나라도 어긋나면 fail-closed rc 1): 서문(| 로 시작하는 줄 없음) → 헤더 1줄 → 구분선 1줄(| - : 공백만)
#   → 행들(헤더와 같은 컬럼 수, 제목 비어 있지 않고 파일 안에서 고유) → 꼬리(행들이 끝난 뒤의 모든 줄).
#   꼬리에 빈 줄이 아닌 내용(완료 항목 절 등)이 있으면 세 판이 파일 끝 개행까지 바이트로 같아야 하고, 그대로 출력한다. 하나라도
#   다르면(한쪽만 바뀐 것 포함) 충돌이다. 꼬리 안의 표는 빈 줄이 아닌 글이 먼저 나온 뒤에만 허용한다 — 빈 줄만
#   사이에 둔 `|` 줄은 인덱스가 빈 줄로 끊긴 것과 구별할 수 없어 거부한다. 꼬리의 표는 병합·검증하지 않는다.
#   행들 사이에는 한 줄 HTML 주석(`<!-- … -->` 가 한 줄에서 끝나는 줄)을 둘 수 있다. 주석은 「줄 전체 + 같은 글의
#   출현 순번」 을 키로 하는 집합 원소이며 행과 같은 3-way 규칙을 받는다(값이 곧 키라 상이 수정 충돌이 없다).
#   칸 수 검사·칸 단위 재판정·제목 중복 검사는 주석에 적용하지 않는다. 여러 줄 주석은 꼬리의 시작으로 본다.
#   컬럼 분해는 GFM 과 같게 **이스케이프되지 않은 `|` 로만** 나눈다 — 셀 본문의 `\|` 는 코드 스팬 안이든
#   밖이든 구분자가 아니고, `\\|` 는 「본문 역슬래시 + 구분자」다. 이스케이프되지 않은 생 `|` 는 GFM 에서도
#   셀이 쪼개지므로 계속 거부하며, 이때 구분자로 센 `|` 를 표시한 행을 함께 낸다(그 거부가 잡던
#   실수는 test_merge_fr_index.sh 8~12).
#   규칙: 서문·헤더·구분선·빈 줄뿐인 꼬리 = 한쪽만 바뀌면 그쪽, 양쪽 다르면 충돌 / 행 = 키별 (b,o,t): o==t→o, o==b→t, t==b→o, 그 외 충돌.
#   기존 행이 이 규칙으로 충돌하면 칸 단위로 같은 규칙을 다시 적용한다(cellpick) — 한쪽은 우선순위만,
#   다른 쪽은 상태만 바꾼 행이 합쳐진다. 행 삭제 대 수정, 세 판 헤더 줄 불일치(칸 의미가 다를 수 있음)는
#   칸 단위로 풀지 않고 충돌이다. 같은 칸을 양쪽이 다르게 바꾸면 충돌 칸 이름을 헤더 순서대로 알린다.
#   순서: base 순서 → ours 신규(ours 순서) → theirs 신규(theirs 순서). 새 행은 끝에 붙고, 새 주석은 그쪽 파일에서
#   앞에 있는 원소 중 결과에 있는 가장 가까운 원소 바로 뒤(없으면 표 본문 맨 앞)에 들어간다. 꼬리가 빈 줄뿐이면 출력 끝은 개행 하나로 정규화된다.
#   awk 는 LC_ALL=C 로 돌린다: macOS awk 는 en_US.UTF-8 같은 로캘에서 서로 다른 한글 문자열을 == 로 같다고
#   판정해, 달라진 행·꼬리를 같다고 보고 잃는다. 구분자가 모두 ASCII 라 바이트 단위로 나눠도 본문은 보존된다.
#   stdout = 병합 결과 (rc 0). 충돌·malformed = stderr 한 줄 + rc 1 (stdout 없음).
set -uo pipefail
[[ $# -eq 3 ]] || { echo "usage: merge_fr_index.sh <base> <ours> <theirs>" >&2; exit 2; }
for f in "$1" "$2" "$3"; do [[ -f "$f" ]] || { echo "merge_fr_index: 파일 없음: $f" >&2; exit 2; }; done
# NUL 이 있으면 awk 가 그 줄의 뒤를 버리므로 병합하지 않는다.
for f in "$1" "$2" "$3"; do LC_ALL=C tr -d '\000' < "$f" | cmp -s - "$f" || { echo "merge_fr_index: NUL 문자가 있어 병합하지 않습니다: $f" >&2; exit 1; }; done
# awk 는 마지막 줄에 개행이 있었는지 알려 주지 않으므로 판마다 따로 넘긴다(1 있음 / 0 없음).
nl=""; for f in "$1" "$2" "$3"; do if [[ -z "$(tail -c 1 "$f")" ]]; then nl="${nl}1"; else nl="${nl}0"; fi; done
# 끝의 x 는 명령 치환이 출력 끝의 개행을 지우지 않게 하는 표식이다.
out="$(LC_ALL=C awk -v nl="$nl" '
# 이스케이프를 아는 컬럼 분해기. `\` 를 만나면 다음 한 글자를 본문으로 함께 먹으므로
# `\|` 는 본문이 되고 `\\|` 는 「본문 역슬래시 + 구분자」가 된다 (GFM 과 동일).
# arr 은 추가 인자여서 호출마다 지역·빈 배열이다.
function xsplit(l, arr,   i, n, c, cur) {
  n = 1; cur = ""
  for (i = 1; i <= length(l); i++) {
    c = substr(l, i, 1)
    if (c == "\\" && i < length(l)) { cur = cur c substr(l, i + 1, 1); i++; continue }
    if (c == "|") { arr[n] = cur; n++; cur = ""; continue }
    cur = cur c
  }
  arr[n] = cur
  return n
}
function xn(l,   a) { return xsplit(l, a) }
function role(i) { return (i == 1 ? "base" : (i == 2 ? "ours" : "theirs")) }
function key(l,   a, s) { xsplit(l, a); s = a[3]; gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
function bad(msg) { ABORT = 1; print "merge_fr_index: " msg > "/dev/stderr"; exit 1 }
function pick(b, o, t) { if (o == t) return o; if (o == b) return t; if (t == b) return o; CONF = 1; return "" }
# 칸 단위 재판정. 결과 종류는 CELLST 하나로 알린다(ok / conf / skip) — 칸 이름 문자열로 판정하지 않으므로
# 이름이 비거나 "-" 여도 충돌 행이 조용히 빠지지 않는다. conf 면 CELLNAMES 에 충돌 칸 이름을 헤더 순서대로 담는다.
# 각 입력의 행은 자기 헤더와 칸 수가 같으므로(본문 검증) 세 헤더가 같으면 세 행의 칸 수도 같다.
function cellpick(b, o, t,   ab, ao, at, ah, n, i, r, out, nm) {
  CELLNAMES = ""
  if (o == "" || t == "" || hdr[1] != hdr[2] || hdr[1] != hdr[3]) { CELLST = "skip"; return "" }
  n = xsplit(b, ab); xsplit(o, ao); xsplit(t, at); xsplit(hdr[1], ah)
  out = ""
  for (i = 1; i <= n; i++) {
    CONF = 0; r = pick(ab[i], ao[i], at[i])
    if (CONF) {
      nm = ah[i]; gsub(/^[ \t]+|[ \t]+$/, "", nm); if (nm == "") nm = (i - 1) "번째 칸"
      CELLNAMES = CELLNAMES (CELLNAMES == "" ? "" : ", ") nm
    }
    out = out (i > 1 ? "|" : "") r
  }
  CONF = 0
  if (CELLNAMES != "") { CELLST = "conf"; return "" }
  CELLST = "ok"; return out
}
# 컬럼 수가 어긋난 행의 사유 설명. 어느 `|` 가 여분인지는 도구가 알 수 없다(무엇이 본문이고
# 무엇이 칸 경계인지는 쓴 사람의 의도다). 그래서 지목을 추측하지 않고 **구분자로 센 `|` 를 전부
# >|< 로 표시한 행**을 보여 준다 — 사람이 본문이어야 할 것을 바로 짚을 수 있고, 코드 스팬 문법을
# 해석하지 않으므로 틀린 곳을 가리키는 일이 없다.
function mark(l,   i, L, c, o) {
  o = ""; L = length(l)
  for (i = 1; i <= L; i++) {
    c = substr(l, i, 1)
    if (c == "\\" && i < L) { o = o c substr(l, i + 1, 1); i++; continue }
    o = o (c == "|" ? ">|<" : c)
  }
  return o
}
function why(l, got, want) {
  if (got < want) return "칸이 모자랍니다. 구분자로 센 위치: " mark(l)
  return "여분 파이프 " (got - want) "개 — 본문의 `|` 는 코드 스팬 안이라도 `\\|` 로 이스케이프해야 합니다." \
         " 구분자로 센 위치: " mark(l)
}
# 결과 배열 res/rk 의 p 번째 원소 뒤(p=0 이면 맨 앞)에 원소 하나를 끼워 넣는다. inres 는 결과 키 집합이다.
function ins(p, line, k,   i) {
  for (i = n; i > p; i--) { res[i + 1] = res[i]; rk[i + 1] = rk[i] }
  res[p + 1] = line; rk[p + 1] = k; inres[k] = 1; n++
}
function add(line, k) { res[++n] = line; rk[n] = k; inres[k] = 1 }
# 파일 f 의 i 번째 원소(새 주석)를 그 앞 원소 중 결과에 있는 가장 가까운 원소 뒤에 넣는다.
function addc(f, i,   j, p, k) {
  k = ord[f, i]; p = 0
  for (j = i - 1; j >= 1 && p == 0; j--) if (ord[f, j] in inres) for (p = n; rk[p] != ord[f, j]; p--) ;
  ins(p, row[f, k], k)
}
# 꼬리 줄 하나를 모은다. tl 은 꼬리의 줄, tn 은 줄 수, t0 은 꼬리 첫 줄의 행 번호다.
function tail(l) { if (!tn[fi]) t0[fi] = FNR; tl[fi, ++tn[fi]] = l; post[fi] = post[fi] l "\n" }
# 꼬리가 base 와 다른 판에서 처음 다른 줄을 알리고 거부한다.
function badtail(f,   j) {
  for (j = 1; j <= tn[1] && j <= tn[f] && (tl[1, j] "") == (tl[f, j] ""); j++) ;
  if (j > tn[1] && j > tn[f]) bad(role(f) " — 표 뒤 내용이 base 와 다릅니다(세 판이 같아야 합니다): 파일 끝의 개행")
  if (j > tn[f]) bad(role(f) " — 표 뒤 내용이 base 와 다릅니다(세 판이 같아야 합니다). base " (t0[1] + j - 1) "행이 없습니다: " tl[1, j])
  bad(role(f) " " (t0[f] + j - 1) "행 — 표 뒤 내용이 base 와 다릅니다(세 판이 같아야 합니다): " tl[f, j])
}
FNR == 1 { fi++ }
{
  if (st[fi] == 0) { if ($0 ~ /^\|/) { hdr[fi] = $0; ncol[fi] = xn($0); st[fi] = 1 } else pre[fi] = pre[fi] $0 "\n"; next }
  if (st[fi] == 1) { if ($0 !~ /^\|[-: |]+\|$/ || xn($0) != ncol[fi]) bad(role(fi) " " FNR "행 구분선이 잘못됐습니다(형식 또는 컬럼 수): " $0); sep[fi] = $0; st[fi] = 2; next }
  if (st[fi] == 2 && $0 ~ /^[ \t]*<!--.*-->[ \t]*$/) {
    k = "\001" $0 "\001" (++ccnt[fi, $0])
    row[fi, k] = $0; isc[fi, k] = 1; ord[fi, ++cnt[fi]] = k; next
  }
  if (st[fi] == 4) { tail($0); next }
  if ($0 ~ /^\|/) {
    if (st[fi] == 3) bad(role(fi) " " FNR "행 — 표가 둘 이상 있습니다")
    nc = xn($0)
    if (nc != ncol[fi]) bad(role(fi) " " FNR "행 컬럼 " nc "개(헤더는 " ncol[fi] "개). " why($0, nc, ncol[fi]))
    k = key($0)
    if (k == "") bad(role(fi) " " FNR "행 — 제목이 비어 있습니다: " $0)
    if ((fi, k) in row) bad(role(fi) " " FNR "행 — 파일 안 제목 중복: " k)
    row[fi, k] = $0; ord[fi, ++cnt[fi]] = k; next
  }
  st[fi] = ($0 ~ /^[ \t]*$/) ? 3 : 4; tail($0)
}
END {
  if (ABORT) exit 1
  if (fi != 3) bad("입력 3개 필요")
  for (i = 1; i <= 3; i++) if (st[i] < 2) bad(role(i) " 에 인덱스 표(헤더+구분선)가 없습니다")
  text = (st[1] == 4 || st[2] == 4 || st[3] == 4)
  if (text) {
    for (f = 1; f <= 3; f++) if (substr(nl, f, 1) == "0") sub(/\n$/, "", post[f])
    for (f = 2; f <= 3; f++) if (post[f] != post[1]) badtail(f)
  }
  CONF = 0
  P = pick(pre[1], pre[2], pre[3]); H = pick(hdr[1], hdr[2], hdr[3]); S = pick(sep[1], sep[2], sep[3]); Q = pick(post[1], post[2], post[3])
  if (CONF) bad("서문·헤더·구분선·꼬리가 양쪽에서 다르게 바뀌었습니다")
  n = 0
  for (i = 1; i <= cnt[1]; i++) {
    k = ord[1, i]
    b = row[1, k]; o = ((2, k) in row) ? row[2, k] : ""; t = ((3, k) in row) ? row[3, k] : ""
    r = pick(b, o, t)
    if (CONF) {
      CONF = 0; r = cellpick(b, o, t)
      if (CELLST == "skip") bad("행 충돌(양쪽 상이 수정): " k)
      if (CELLST == "conf") bad("행 충돌(같은 칸을 양쪽이 다르게 수정): " k " — 칸: " CELLNAMES)
    }
    if (r != "") add(r, k)
  }
  for (f = 2; f <= 3; f++)
    for (i = 1; i <= cnt[f]; i++) {
      k = ord[f, i]; if ((1, k) in row || k in inres) continue
      if (isc[f, k]) { addc(f, i); continue }
      o = row[f, k]; t = (f == 2 && (3, k) in row) ? row[3, k] : ""
      if (t != "" && t != o) bad("신규 행 충돌(양쪽 상이 추가): " k)
      add(o, k)
    }
  hc = xn(H)
  for (i = 1; i <= n; i++) { if (substr(rk[i], 1, 1) == "\001") continue; rc = xn(res[i]); if (rc != hc) bad("병합 결과의 행 컬럼 " rc "개(헤더는 " hc "개) — 스키마 변경과 행 변경이 함께 있습니다: " res[i]) }
  printf "%s", P; print H; print S
  for (i = 1; i <= n; i++) print res[i]
  if (!text) { sub(/\n+$/, "", Q); if (Q != "") Q = Q "\n" }
  printf "%s", Q
}' "$1" "$2" "$3" && printf x)" || exit 1
printf '%s' "${out%x}"
