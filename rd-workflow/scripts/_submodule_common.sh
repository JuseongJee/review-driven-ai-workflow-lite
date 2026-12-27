#!/usr/bin/env bash
# _submodule_common.sh — 리뷰 입력에 submodule 안쪽 코드를 펼치고 완전성을 검사하는 함수. source 전용.
# 설계: spec 2.2 D5~D6 (submodule-archive-seal).
# 전제: 이 파일은 다른 파일을 source 하지 않습니다. `_rd_is_repo_root` 를 쓰므로 호출 스크립트가
# `_state_common.sh` 를 먼저 source 해야 합니다(`_rd_is_repo_root`·`rd_gitlink_content_id` 는 그 파일에 있습니다).

# ---------------------------------------------------------------------------
# 리뷰 입력 (spec 2.2 D5~D6) — submodule 포인터가 바뀐 구간에서 안쪽 코드를 리뷰 입력에 펼친다.
# ---------------------------------------------------------------------------

# _rd_range_has_gitlink <base> <head> — 0: 구간에 옛·새 mode 중 160000 이 있음 / 1: 없음 / 2: 판정 불가.
# `git diff --raw` 는 diff.ignoreSubmodules·submodule.<이름>.ignore 를 따라 gitlink 변경을 숨깁니다.
# `diff-tree` 는 diff.ignoreSubmodules 는 읽지 않지만 .gitmodules 의 `submodule.<이름>.ignore` 는 읽는다는 것이
# 실측(git 2.56.0)이라, `--ignore-submodules=none` 으로 두 설정을 모두 끄고 감지합니다.
# mktemp·diff-tree 가 실패하면 2(판정 불가)입니다 — 호출부가 fail-closed 로 다룹니다.
_rd_range_has_gitlink() {
  local base="$1" head="$2" raw meta path om nm found=1
  raw="$(mktemp "${TMPDIR:-/tmp}/rd-rt-raw.XXXXXX")" || return 2
  if git diff-tree -r --no-renames --ignore-submodules=none -z "$base" "$head" > "$raw" 2>/dev/null; then
    while IFS= read -r -d '' meta && IFS= read -r -d '' path; do
      set -- $meta
      om="${1#:}"; nm="$2"
      if [[ "$om" == "160000" || "$nm" == "160000" ]]; then found=0; break; fi
    done < "$raw"
  else
    found=2
  fi
  rm -f "$raw"
  return "$found"
}

# rd_review_diff_target <base> <head> — 리뷰 대상 명령 문자열을 stdout 으로. 항상 return 0.
# gitlink 변경이 없으면 종전과 글자 그대로 같은 `git diff <base>..<head>` 입니다(pinned 세션 대조가 의존).
# submodule 형식에는 출력 고정 옵션(--no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/)을 넣습니다.
# rd_review_input_check 는 이 문자열을 그대로 실행하므로, 검사한 명령과 리뷰어가 실행하는 명령이 같습니다.
# (diff.external 이 켜진 저장소에서 검사만 통과하고 리뷰 출력이 0바이트가 되는 일을 막습니다.)
rd_review_diff_target() {
  local base="$1" head="$2" hg=0
  _rd_range_has_gitlink "$base" "$head" || hg=$?
  # 판정 불가(2)도 submodule 형식입니다 — 안쪽 코드를 펼치는 쪽이 안전한 쪽입니다.
  if [[ "$hg" != "1" ]]; then
    printf 'git -c diff.ignoreSubmodules=none diff --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ --submodule=diff --ignore-submodules=none %s..%s\n' "$base" "$head"
  else
    printf 'git diff %s..%s\n' "$base" "$head"
  fi
  return 0
}

# _rd_have_commit <dir> <oid> — dir 이 독립 저장소 루트이고 그 안에 oid 커밋 객체가 있으면 0.
_rd_have_commit() {
  _rd_is_repo_root "$1" && git -C "$1" cat-file -e "${2}^{commit}" 2>/dev/null
}

# _rd_exp_oneline <path> — 기대 파일은 줄 단위라, 경로의 개행은 글자 `\n` 으로 바꿉니다(대조가 맞지 않아 차단됨).
_rd_exp_path() { local p="$1"; printf '%s' "${p//$'\n'/\\n}"; }

# _rd_exp_expand <repo_dir> <prefix> <commit> <exp> <bad> — 새 submodule 커밋의 파일 전체를 기대 경로로.
# 임시 파일은 <exp> 와 같은 폴더에 둡니다(_rd_exp_walk 도 같음). 도중에 끊기면 rd_review_input_check 가 그 폴더를 지웁니다.
_rd_exp_expand() {
  local rd="$1" pfx="$2" c="$3" exp="$4" bad="$5" raw rec meta path oid
  raw="$(mktemp "${exp%/*}/ls.XXXXXX")" || { printf 'C\t%s\n' "$pfx" >> "$bad"; return 0; }
  if ! git -C "$rd" ls-tree -r -z --full-tree "$c" > "$raw" 2>/dev/null; then
    printf 'C\t%s\n' "$pfx" >> "$bad"; rm -f "$raw"; return 0
  fi
  while IFS= read -r -d '' rec; do
    [[ "$rec" == *$'\t'* ]] || continue
    meta="${rec%%$'\t'*}"; path="${rec#*$'\t'}"
    if [[ "$meta" == "160000 "* ]]; then
      oid="${meta##* }"
      if _rd_have_commit "$rd/$path" "$oid"; then
        _rd_exp_expand "$rd/$path" "${pfx}${path}/" "$oid" "$exp" "$bad"
      else
        printf 'O\t%s\n' "$(_rd_exp_path "${pfx}${path}")" >> "$bad"
      fi
    else
      printf 'P\t%s\n' "$(_rd_exp_path "${pfx}${path}")" >> "$exp"
    fi
  done < "$raw"
  rm -f "$raw"
  return 0
}

# _rd_exp_walk <repo_dir> <prefix> <base> <head> <exp> <bad> — spec D6 표대로 기대 목록을 만든다.
# exp 줄: `P<TAB>경로`(diff --git 머리줄에 있어야 함, 최상위 기준) / `D<TAB>경로`(submodule deleted 머리줄에 있어야 함, 그 단계 기준).
# bad 줄: `O<TAB>경로`(객체 부재) / `C<TAB>경로`(명령 실패).
_rd_exp_walk() {
  local rd="$1" pfx="$2" b="$3" h="$4" exp="$5" bad="$6" raw meta path om nm oo no full
  raw="$(mktemp "${exp%/*}/dt.XXXXXX")" || { printf 'C\t%s\n' "$pfx" >> "$bad"; return 0; }
  if ! git -C "$rd" diff-tree -r --no-renames --ignore-submodules=none -z "$b" "$h" > "$raw" 2>/dev/null; then
    printf 'C\t%s\n' "${pfx:-.}" >> "$bad"; rm -f "$raw"; return 0
  fi
  while IFS= read -r -d '' meta && IFS= read -r -d '' path; do
    set -- $meta
    om="${1#:}"; nm="$2"; oo="$3"; no="$4"
    full="$(_rd_exp_path "${pfx}${path}")"
    if [[ "$om" == "160000" && "$nm" == "160000" ]]; then
      if _rd_have_commit "$rd/$path" "$oo" && _rd_have_commit "$rd/$path" "$no"; then
        _rd_exp_walk "$rd/$path" "${pfx}${path}/" "$oo" "$no" "$exp" "$bad"
      else
        printf 'O\t%s\n' "$full" >> "$bad"
      fi
    elif [[ "$nm" == "160000" ]]; then
      [[ "$om" == "000000" ]] || printf 'P\t%s\n' "$full" >> "$exp"
      if _rd_have_commit "$rd/$path" "$no"; then
        _rd_exp_expand "$rd/$path" "${pfx}${path}/" "$no" "$exp" "$bad"
      else
        printf 'O\t%s\n' "$full" >> "$bad"
      fi
    elif [[ "$om" == "160000" ]]; then
      # 삭제 머리줄의 경로는 접두 없이 그 단계 저장소 기준입니다(실측: 중첩 단계 삭제는 `Submodule inner ...` 로 나옴).
      printf 'D\t%s\n' "$(_rd_exp_path "$path")" >> "$exp"
      [[ "$nm" == "000000" ]] || printf 'P\t%s\n' "$full" >> "$exp"
    else
      printf 'P\t%s\n' "$full" >> "$exp"
    fi
  done < "$raw"
  rm -f "$raw"
  return 0
}

# rd_review_input_check <base> <head> — 리뷰 대상 출력이 기대 경로를 모두 담는지 검사 (spec D6).
# 기본 형식 구간은 즉시 0. 차단(1)이면 stderr 에 원인 분류(객체 부재/명령 실패/출력 누락)·빠진 경로·복구 명령.
# 몸통이 하위 셸이라 도중에 신호로 끝나도 그 셸의 EXIT trap 이 임시 파일을 지웁니다(부른 셸의 trap 은 그대로입니다).
# 경로는 local 이 아닌 _RD_TMP 에 둡니다 — 신호 trap 의 exit 때는 local 이 먼저 풀려 EXIT trap 이 읽지 못합니다.
rd_review_input_check() (
  local base="$1" head="$2" top target cmd d="" exp bad out missing rc=0 tag p n_o=0 n_c=0 n_m=0
  local hg=0
  _rd_range_has_gitlink "$base" "$head" || hg=$?
  [[ "$hg" != "1" ]] || return 0
  if [[ "$hg" == "2" ]]; then
    {
      echo "review input: submodule 변경 여부를 판정할 수 없습니다 (${base}..${head})."
      echo "  원인: 명령 실패 — git diff-tree 또는 임시 파일 생성이 실패했습니다. 판정 불가이므로 차단합니다."
    } >&2
    return 1
  fi
  top="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "review input: 저장소 루트를 찾을 수 없습니다 — 판정 불가로 차단합니다." >&2; return 1; }
  _RD_TMP=""; trap '[[ -z "$_RD_TMP" ]] || rm -rf "$_RD_TMP"' EXIT; trap 'exit 143' TERM; trap 'exit 129' HUP
  _RD_TMP="$(mktemp -d "${TMPDIR:-/tmp}/rd-rt.XXXXXX")" || return 1
  d="$_RD_TMP"
  exp="$d/exp"; bad="$d/bad"; out="$d/out"; missing="$d/missing"
  : >"$exp" && : >"$bad" || return 1
  _rd_exp_walk "$top" "" "$base" "$head" "$exp" "$bad"
  if [[ ! -s "$bad" ]]; then
    target="$(rd_review_diff_target "$base" "$head")"
    # 리뷰 대상 문자열을 그대로 실행합니다(출력 고정 옵션은 문자열 안에 있습니다). 더하는 것은 경로 인용을 끄는 -c 하나뿐입니다.
    cmd="${target/#git /git -c core.quotePath=false }"
    # shellcheck disable=SC2086
    if ! ( cd "$top" && $cmd ) > "$out" 2>/dev/null; then
      printf 'C\t(리뷰 대상 명령 종료 코드 ≠ 0)\n' >> "$bad"
    else
      if ! LC_ALL=C awk '
        NR == FNR { kind[NR] = substr($0, 1, 1); path[NR] = substr($0, 3); n = NR; next }
        /^diff --git a\// {
          line = substr($0, 14); i = 1
          while ((j = index(substr(line, i), " b/")) > 0) {
            pos = i + j - 1; A[substr(line, 1, pos - 1)] = 1; B[substr(line, pos + 3)] = 1; i = pos + 1
          }
        }
        /^Submodule / && /\(submodule deleted\)$/ {
          dp = substr($0, 11)
          sub(/ [0-9a-f]+\.\.\.[0-9a-f]+ \(submodule deleted\)$/, "", dp)
          dcnt[dp]++
        }
        END {
          for (k = 1; k <= n; k++) {
            p = path[k]
            if (kind[k] == "P") { if (!(p in A) && !(p in B)) print p }
            else ecnt[p]++
          }
          for (p in ecnt) if (ecnt[p] > dcnt[p]) print p " (submodule deleted 머리줄)"
        }' "$exp" "$out" > "$missing.raw"; then
        printf 'C\t(출력 대조 awk 실패)\n' >> "$bad"
      elif ! LC_ALL=C sort -u "$missing.raw" > "$missing"; then
        printf 'C\t(출력 대조 정렬 실패)\n' >> "$bad"
      elif [[ -s "$missing" ]]; then
        while IFS= read -r p; do printf 'M\t%s\n' "$p" >> "$bad"; done < "$missing"
      fi
    fi
  fi
  if [[ -s "$bad" ]]; then
    rc=1
    n_o="$(grep -c '^O	' "$bad" || true)"; n_c="$(grep -c '^C	' "$bad" || true)"; n_m="$(grep -c '^M	' "$bad" || true)"
    {
      echo "review input: submodule 안쪽 코드를 리뷰 입력에 펼칠 수 없습니다 (${base}..${head})."
      for tag in O C M; do
        case "$tag" in
          O) [[ "$n_o" != "0" ]] && echo "  원인: 객체 부재 — submodule 커밋 객체를 읽을 수 없습니다 (${n_o}개)" ;;
          C) [[ "$n_c" != "0" ]] && echo "  원인: 명령 실패 — git 명령이 실패했습니다 (${n_c}개)" ;;
          M) [[ "$n_m" != "0" ]] && echo "  원인: 출력 누락 — 리뷰 대상 출력에 없는 경로가 있습니다 (${n_m}개)" ;;
        esac
        { grep "^${tag}	" "$bad" || true; } | head -20 | sed 's/^[A-Z]	/    - /'
      done
      echo "  복구: submodule 이 비어 있으면: bash rd-workflow/scripts/rd submodule init"
      echo "        원격 객체가 없으면: git -C <submodule 경로> fetch"
      echo "        출력 누락이면: git -C <상위 저장소> config -f .gitmodules --get-regexp 'submodule\\..*\\.ignore' 로 원인 설정을 찾아 해제"
    } >&2
  fi
  return "$rc"
)

# ---------------------------------------------------------------------------
# submodule 받기 (change-spec promote-submodule-lazy-local-init D1~D11)
# ---------------------------------------------------------------------------
# promote 와 `rd submodule init` 이 함께 씁니다. 메인 체크아웃(원천)에서 초기화된 submodule 은 원천을 로컬 복제해
# 원격 없이 받고, 그렇지 않은 submodule 은 모드에 따라 비워 두거나 원격에서 받습니다.
# 전역: _RD_SUB_PREFIX(최상위 기준 접두 경로, 최상위는 빈 값) · _RD_SUB_BUDGET0(원래 원격 예산, 빈 값 = 상한 없음) ·
#       _RD_SUB_LEFT(남은 원격 예산 초) · _RD_SUB_NOSRC_REASON(원천 없는 원격 받기의 안내 사유).

# _rd_sub_list <super> — <super>/.gitmodules 의 `submodule.<name>.path` 를 `.gitmodules` 순서로 NUL 구분 레코드(`키\n값`)로 냅니다.
_rd_sub_list() {
  git -C "$1" config -f .gitmodules -z --get-regexp '^submodule\..*\.path$' 2>/dev/null || true
}

# _rd_sub_is_gitlink <super> <경로> — index 에 그 경로의 gitlink(160000)가 있으면 0. gitlink 없는 `.gitmodules` 항목은 git 도 무시합니다.
_rd_sub_is_gitlink() {
  local x
  x="$(GIT_LITERAL_PATHSPECS=1 git -C "$1" ls-files -s -- "$2" 2>/dev/null | head -n 1)"
  [[ "${x%% *}" == "160000" ]]
}

# _rd_sub_resolve <super> <경로> — 경로가 submodule 이거나, 앞부분이 초기화된 submodule 이고 나머지가 그 안의 submodule 이면 0.
_rd_sub_resolve() {
  local super="$1" a="$2" rec p
  while IFS= read -r -d '' rec; do
    p="${rec#*$'\n'}"
    if [[ "$a" == "$p" ]]; then _rd_sub_is_gitlink "$super" "$p" && return 0; continue; fi
    if [[ "$a" == "$p"/* ]] && _rd_is_repo_root "$super/$p"; then
      _rd_sub_resolve "$super/$p" "${a#"$p"/}" && return 0
    fi
  done < <(_rd_sub_list "$super")
  return 1
}

# _rd_sub_run <시간 상한> <명령…> — 받기 명령 하나를 실행합니다. 명령의 stdout 은 stderr 로 보내고 stderr 는 _RD_SUB_ERR 에 그대로 담습니다.
# 상한이 있으면 `_rd_run_limited` 로 실행하고 빈 값이면 바로 실행합니다. 반환은 명령의 종료 코드입니다.
# 임시 파일은 열자마자 지우고 fd 로만 씁니다 — 받는 도중 신호로 끝나도 남지 않습니다(_rd_run_limited 의 설명).
_RD_SUB_ERR=""
_rd_sub_run() {
  local lim="$1" errf rc=0
  shift
  _RD_SUB_ERR=$'임시 파일을 만들 수 없습니다\n'
  errf="$(mktemp "${TMPDIR:-/tmp}/rd-sub-err.XXXXXX")" || return 1
  {
    rm -f "$errf"
    if [[ -n "$lim" ]]; then _rd_run_limited "$lim" "&4" "$@" >&2 || rc=$?
    else
      "$@" >&2 2>&4 4>&- 5<&- || rd_int_rc $? || rc=$?
      # Ctrl-C 면 원격 받기로 넘어가지 않습니다. 명령 치환 안에서 부른 경우이고, 스크립트 본체면 rd_int_rc 가 이미 끝냈습니다.
      [[ "$rc" -ne 130 ]] || exit 130
    fi
    # 끝 표지를 붙여 받고 떼어 냅니다(명령 치환이 끝 개행을 지우지 않게).
    _RD_SUB_ERR="$(cat <&5; printf x)"; _RD_SUB_ERR="${_RD_SUB_ERR%x}"
    :
  } 4>"$errf" 5<"$errf" || { rm -f "$errf"; return 1; }
  return "$rc"
}

# _rd_sub_remote <명령…> — 원격에 닿는 명령 하나를 `_rd_sub_run` 으로 실행합니다.
# 예산(_RD_SUB_BUDGET0)이 있으면 `_rd_run_limited` 로 남은 초 안에서 실행하고 그 명령의 경과 초만 남은 예산에서 뺍니다.
# 반환: 명령의 종료 코드 / 124 시간 초과 / 125 예산 소진으로 실행하지 않음. 124·125 는 _RD_SUB_ERR 에 원인 한 줄을 담습니다.
_rd_sub_remote() {
  local rc=0 t0 b="${_RD_SUB_BUDGET0:-}"
  if [[ -z "$b" ]]; then
    _rd_sub_run "" "$@" || rc=$?
    return "$rc"
  fi
  if (( ${_RD_SUB_LEFT:-0} <= 0 )); then
    _RD_SUB_ERR="원격 대기 상한(${b}초)을 다 써서 시도하지 않았습니다"$'\n'
    return 125
  fi
  t0=$SECONDS
  _rd_sub_run "$_RD_SUB_LEFT" env GIT_TERMINAL_PROMPT=0 "$@" || rc=$?
  _RD_SUB_LEFT=$(( _RD_SUB_LEFT - (SECONDS - t0) ))
  if [[ "$rc" == 124 ]]; then
    _RD_SUB_ERR="시간 초과(${b}초) — 원격이 응답하지 않습니다"$'\n'
  fi
  return "$rc"
}

# _rd_sub_fail <표시 경로> — 실패 안내(원인 3줄 이내와 재시도 명령)를 stderr 로 냅니다.
_rd_sub_fail() {
  local disp="$1"
  {
    printf 'submodule 받기 실패: %s\n' "$disp"
    printf '%s' "$_RD_SUB_ERR" | tail -n 3 | sed 's/^/  /'
    printf '  재시도: bash rd-workflow/scripts/rd submodule init %q\n' "$disp"
  } >&2
}

# _rd_sub_not_ready <super> <경로> <name> — 받기 명령이 성공해도 그 경로가 체크아웃된 submodule 저장소가
# 아니면(git 이 submodule.<name>.update=none 등으로 받기를 건너뜀) 원인을 _RD_SUB_ERR 에 담고 0 을 돌려줍니다.
# 저장소가 없는 경우와, 받기 실패로 남은 index 없는 저장소가 그대로인 경우를 모두 잡습니다.
# 빈 디렉터리에서 git 명령을 부르면 상위 저장소에 적용되므로, origin 을 바꾸기 전에 이 확인을 거칩니다.
_rd_sub_not_ready() {
  local idx=""
  if _rd_is_repo_root "$1/$2"; then
    idx="$(git -C "$1/$2" rev-parse --path-format=absolute --git-path index 2>/dev/null)" || idx=""
    [[ -n "$idx" && -e "$idx" ]] && return 1
  fi
  _RD_SUB_ERR="git 이 받기를 건너뛰어 submodule 이 체크아웃되지 않았습니다. submodule.${3}.update=none 이면 그 설정을 지운 뒤 다시 받으십시오"$'\n'
  return 0
}

# rd_submodule_fill <super> <src> <mode> [<경로>...] — mode: main-only | all.
# stdout: 비워 둔 경로(최상위 기준) 줄 단위 / stderr: 안내 / 반환 0 또는 1(하나 이상 실패, 잘못된 경로 인자).
# <src> 가 빈 값이면 원천 없음입니다. 환경 RD_SUBMODULE_REMOTE_BUDGET(초, 빈 값 = 상한 없음)이 원격 명령 시간의 합을 제한합니다.
rd_submodule_fill() {
  local super="$1" src="$2" mode="$3" top=0 rc=0 i p name disp a bad=0 direct target
  local st c st_src src_init kind idx orig oid x reason rec key ok
  local -a sm_paths=() sm_names=() args=() subs=() flags=()
  shift 3
  if [[ -z "${_RD_SUB_PREFIX:-}" ]]; then
    top=1
    _RD_SUB_BUDGET0="${RD_SUBMODULE_REMOTE_BUDGET:-}"
    _RD_SUB_LEFT="$_RD_SUB_BUDGET0"
    for a in "$@"; do
      a="${a#./}"; a="${a%/}"
      args+=("$a")
      if ! _rd_sub_resolve "$super" "$a"; then
        echo "submodule 이 아닙니다: $a" >&2
        bad=1
      fi
    done
    [[ "$bad" == 0 ]] || return 1
  elif [[ $# -gt 0 ]]; then
    args=("$@")
  fi
  while IFS= read -r -d '' rec; do
    p="${rec#*$'\n'}"
    # gitlink 가 없는 .gitmodules 항목은 후보에서 조용히 뺍니다.
    _rd_sub_is_gitlink "$super" "$p" || continue
    sm_paths+=("$p")
    key="${rec%%$'\n'*}"; key="${key#submodule.}"
    sm_names+=("${key%.path}")
  done < <(_rd_sub_list "$super")

  for ((i = 0; i < ${#sm_paths[@]}; i++)); do
    p="${sm_paths[i]}"; name="${sm_names[i]}"; disp="${_RD_SUB_PREFIX:-}${p}"
    direct=0; target=1; subs=()
    if (( ${#args[@]} > 0 )); then
      for a in "${args[@]}"; do
        if [[ "$a" == "$p" ]]; then direct=1
        elif [[ "$a" == "$p"/* ]]; then subs+=("${a#"$p"/}"); fi
      done
      # 경로를 직접 지정하면 그 아래는 전부 대상입니다.
      (( direct == 1 )) && subs=()
      (( direct == 0 && ${#subs[@]} == 0 )) && continue
      (( direct == 1 )) || target=0
    fi
    st="$(git -C "$super" submodule status -- "$p" 2>/dev/null | head -n 1)" || true
    if [[ -z "$st" ]]; then
      echo "submodule 받기 실패: $disp" >&2
      echo "  submodule 상태를 읽을 수 없습니다" >&2
      rc=1; continue
    fi
    c="${st:0:1}"
    # kind: empty(비어 있음) / noindex(복제만 되고 체크아웃한 적 없음) / ready(초기화됨)
    kind=ready
    if [[ "$c" == "-" ]]; then
      kind=empty
    elif _rd_is_repo_root "$super/$p"; then
      idx="$(git -C "$super/$p" rev-parse --path-format=absolute --git-path index 2>/dev/null)" || idx=""
      [[ -n "$idx" && ! -e "$idx" ]] && kind=noindex
    fi
    src_init=0
    if [[ -n "$src" ]]; then
      st_src="$(git -C "$src" submodule status -- "$p" 2>/dev/null | head -n 1)" || true
      [[ -n "$st_src" && "${st_src:0:1}" != "-" ]] && _rd_is_repo_root "$src/$p" && src_init=1
    fi
    ok=0
    if [[ "$kind" == ready ]]; then
      (( direct == 1 )) && echo "이미 받았습니다: $disp" >&2
      ok=1
    elif (( target == 1 )); then
      if (( src_init == 0 )) && [[ "$mode" == main-only ]]; then
        printf '%s\n' "$disp"
        continue
      fi
      x="$(GIT_LITERAL_PATHSPECS=1 git -C "$super" ls-files -s -- "$p" 2>/dev/null | head -n 1)"
      x="${x#* }"; oid="${x%% *}"; oid="${oid:0:7}"
      flags=()
      if (( src_init == 0 )); then
        reason="${_RD_SUB_NOSRC_REASON:-메인 체크아웃에서 초기화하지 않았습니다}"
        if [[ "$kind" == empty ]]; then flags=(--init --recursive); fi
      else
        reason="커밋 ${oid} 이 메인 체크아웃에 없습니다"
        git -C "$super" submodule init -- "$p" >&2 2>/dev/null || true
      fi
      orig="$(git -C "$super" config "submodule.${name}.url" 2>/dev/null)" || orig=""
      if (( src_init == 1 )) && [[ "$kind" == empty ]]; then
        # D2 3~4: 메인 체크아웃을 원천으로 로컬 복제. 이 명령에만 protocol.file.allow 를 줍니다.
        echo "submodule ${disp}: 메인 체크아웃에서 받습니다" >&2
        if _rd_sub_run "" git -C "$super" -c protocol.file.allow=always -c "submodule.${name}.url=${src}/${p}" \
             submodule update -- "$p"; then
          if _rd_sub_not_ready "$super" "$p" "$name"; then
            _rd_sub_fail "$disp"; rc=1; continue
          fi
          if [[ -n "$orig" ]]; then
            _rd_sub_run "" git -C "$super/$p" remote set-url origin "$orig" || {
              _rd_sub_fail "$disp"; rc=1; continue; }
          fi
          ok=1
        elif ! _rd_is_repo_root "$super/$p"; then
          reason="메인 체크아웃에서 받지 못했습니다"
        fi
      fi
      if (( ok == 0 )); then
        # D2 5~6, D1 표 3행: 원격에서 받습니다. 복제가 남아 있으면 origin 을 원래 URL 로 먼저 되돌립니다.
        if _rd_is_repo_root "$super/$p" && [[ -n "$orig" ]]; then
          git -C "$super/$p" remote set-url origin "$orig" >&2 2>/dev/null || true
        fi
        printf '원격 접근이 필요합니다: %s — %s\n' "$disp" "$reason" >&2
        if _rd_sub_remote git -C "$super" submodule update ${flags[@]+"${flags[@]}"} -- "$p"; then
          printf '%s' "$_RD_SUB_ERR" >&2
          if _rd_sub_not_ready "$super" "$p" "$name"; then
            _rd_sub_fail "$disp"; rc=1; continue
          fi
          ok=1
        else
          _rd_sub_fail "$disp"; rc=1; continue
        fi
      fi
    fi
    # D4: 초기화된 경로 아래 중첩으로 한 단계 내려갑니다. 원천도 같은 경로로 내려갑니다.
    if (( ok == 1 )) && _rd_is_repo_root "$super/$p"; then
      local saved="${_RD_SUB_PREFIX:-}" nsrc=""
      (( src_init == 1 )) && nsrc="$src/$p"
      _RD_SUB_PREFIX="${saved}${p}/"
      rd_submodule_fill "$super/$p" "$nsrc" "$mode" ${subs[@]+"${subs[@]}"} || rc=1
      _RD_SUB_PREFIX="$saved"
    fi
  done
  return "$rc"
}

# ---------------------------------------------------------------------------
# worktree 정리 (spec 2.4 D15~D16) — submodule 을 품은 worktree 는 `git worktree remove` 가 거부한다.
# ---------------------------------------------------------------------------

# _rd_child_running <PID> — 이 셸이 백그라운드로 띄워 아직 도는 자식이면 0. 신호를 보내기 직전에 부릅니다.
#   bash 는 끝난 자식을 wait 전에도 거두므로 그 번호를 다른 프로그램이 새로 받을 수 있고, kill -0 은 그것과 구별하지 못합니다.
_rd_child_running() {
  local live
  [[ -n "${1:-}" ]] || return 1
  # 작업표를 읽지 못하면(명령 치환이 신호로 끊김) kill -0 으로 봅니다. 도는 자식을 끝난 것으로 보면 뒤따르는 wait 가 막힙니다.
  live="$(jobs -pr)" || { kill -0 "$1" 2>/dev/null; return; }
  case $'\n'"$live"$'\n' in *$'\n'"$1"$'\n'*) kill -0 "$1" 2>/dev/null; return ;; esac   # 작업표를 읽는 사이에 끝났을 수 있습니다
  return 1
}

# rd_int_rc <종료 코드> — 앞 명령이 INT 로 죽었으면(130) 이 스크립트에 INT 를 다시 보내 지금 걸린 trap 을 돌리고, 받은 종료 코드를 돌려줍니다.
#   trap 만으로는 모자랍니다. bash 3.2 는 앞에서 돌던 명령이 INT 로 죽을 때 자기가 받은 INT 를 잃거나 다음 명령을 돌린 뒤에야 처리합니다.
#   그러면 Ctrl-C 를 그 명령의 실패로 보고 다음 push 로 넘어갑니다. 원격을 읽거나 바꾸는 명령과 gh 호출은 이 함수를 거칩니다.
#   뒤에 띄워 wait 로 기다리면 잃지 않지만 명령과 그 자손(훅·ssh)이 INT 를 무시한 채 남습니다.
#   명령을 감싸지 않고 `명령 >… 2>… || rd_int_rc $?` 로 부릅니다. 감싸면 함수에 건 리다이렉션이 trap 의 안내까지 버립니다.
#   종료 코드를 받을 때는 `명령 || rd_int_rc $? || rc=$?` 입니다. 명령 치환 안에서 불러도 INT 는 스크립트 본체($$)로 갑니다.
rd_int_rc() {
  [[ "$1" -ne 130 ]] || kill -INT $$
  :   # 밀린 trap 은 다음 단순 명령 앞에서 돕니다
  return "$1"
}

# _rd_lim_target <명령 PID> — _rd_run_limited 의 감시가 신호를 보내기 직전에 그 그룹이 아직 우리 명령의 것인지 봅니다. 맞으면 0.
#   부른 셸이 중단되면 감시만 시한까지 남습니다. 그사이 끝난 명령의 번호는 다른 프로그램이 새로 받을 수 있는데, 감시는 명령의 부모가
#   아니라 작업표로 가릴 수 없습니다. 명령은 감시보다 먼저 떴으므로, 감시보다 나중에 뜬 프로세스면 남의 것입니다(표시 오차 1초는 봐줍니다).
#   명령은 끝나고 자손만 남은 그룹은 우리 것입니다(구성원이 있는 그룹의 번호는 새 프로세스에 가지 않습니다). ps 를 쓸 수 없으면 우리 것으로 봅니다.
_rd_lim_target() {
  local me
  kill -0 -- "-$1" 2>/dev/null || return 1
  kill -0 "$1" 2>/dev/null || return 0
  me="$(exec sh -c 'echo $PPID')"   # 감시 서브셸 자신의 PID (bash 3.2 에는 BASHPID 가 없습니다)
  { ps -eo pid,etime 2>/dev/null || true; } | awk -v p="$1" -v me="$me" '
    function sec(t,  n, a, i, s) { n = split(t, a, /[-:]/); s = 0; for (i = 1; i <= n; i++) s = s * (n - i == 2 ? 24 : 60) + a[i]; return s }
    $1 == p { x = sec($2); fp = 1 } $1 == me { y = sec($2); fm = 1 }
    END { exit (fm && (!fp || x < y - 1)) }' || return 1
  kill -0 -- "-$1" 2>/dev/null   # ps 를 읽는 사이에 끝났을 수 있습니다
}

# _rd_run_limited <초> <stderr 파일> <명령…> — 명령의 stdout 을 내고 종료 코드를 돌려줍니다.
# <초> 안에 끝나지 않으면 TERM 을 보내고, 2초 유예 뒤에도 살아 있으면 KILL 합니다. 이때 124 를 돌려줍니다.
# TERM 을 무시하는 실행(호출 셸의 `trap '' TERM` 상속)에서도 유한 시간에 돌아오게 하기 위해서입니다.
# macOS 기본 환경에 timeout 명령이 없어 bash 로 감시합니다. 명령의 stdout 은 임시 파일로 받습니다 — 멈춘 명령의
# 자식이 살아남아도 호출부 명령 치환의 파이프를 붙잡지 않게 합니다. 감시 프로세스의 출력도 /dev/null 입니다.
# 명령은 자기 프로세스 그룹(set -m)으로 띄우고 신호를 그룹에 보냅니다. git 이 띄운 fetch·ssh·submodule helper 가
# 살아남아 반환 뒤에 submodule 을 체크아웃하면, 사용자의 재시도·작업과 경쟁하기 때문입니다.
# 시간 초과면 그룹이 모두 사라진 뒤(유예 2초, 그 뒤 KILL) 돌아옵니다.
# <stderr 파일> 자리에 `&N` 을 주면 부른 쪽이 열어 둔 fd N 으로 보냅니다. 6~9 는 이 함수가 쓰므로 N 은 그 밖의 번호입니다.
# 임시 파일은 열자마자 지우고 fd 로만 씁니다. 도중에 신호(Ctrl-C·TERM·KILL)로 끝나도 남지 않고, 신호 trap 을 걸지 않아 종료 상태도 그대로입니다.
_rd_run_limited() {
  local lim="$1" errf="$2" pid wd rc=0 flag outf had_m=0 i=0 to=""
  shift 2
  flag="$(mktemp "${TMPDIR:-/tmp}/rd-lim.XXXXXX")" || return 1
  outf="$(mktemp "${TMPDIR:-/tmp}/rd-lim-out.XXXXXX")" || { rm -f "$flag"; return 1; }
  [[ "$-" == *m* ]] && had_m=1
  # fd 6·7 은 시간 초과 표시의 쓰기·읽기, 8·9 는 명령 stdout 의 쓰기·읽기입니다.
  # 블록이 끝나면 bash 가 부른 쪽의 같은 번호 fd 를 되돌립니다.
  {
    rm -f "$flag" "$outf"
    set -m
    # 두 fork 는 stderr 를 /dev/null 로 둔 채 합니다. job control 에서는 부모와 자식이 함께 setpgid(자식, 자식)을 부르고,
    # 두 호출이 겹치면 macOS 는 자식 쪽에 EPERM 을 돌려줍니다. 이때 bash 는 명령의 redirection 을 적용하기 전에
    # 물려받은 stderr(호출부)로 「child setpgid (N to N): Operation not permitted」 를 찍습니다. 부모 쪽 호출은 성공해
    # 명령은 자기 그룹을 갖습니다. 아래 명령·감시의 redirection 은 fork 뒤에 적용되므로 그대로 둡니다.
    {
      if [[ "$errf" == "&"* ]]; then
        "$@" </dev/null >&8 2>&"${errf#&}" 6>&- 7<&- 8>&- 9<&- &
      else
        "$@" </dev/null >&8 2>"$errf" 6>&- 7<&- 8>&- 9<&- &
      fi
      pid=$!
      # 감시도 자기 프로세스 그룹으로 띄우고 끝낼 때 그룹째 끝냅니다. 서브셸만 끝내면 그 안의 sleep 이 시한까지 남고,
      # 호출부 프로세스 그룹에 들어 있으면 그 그룹을 붙잡습니다(큐 발행은 archive 그룹이 빌 때까지 기다립니다).
      ( sleep "$lim"
        if kill -0 "$pid" 2>/dev/null && _rd_lim_target "$pid"; then
          echo 1 >&6; kill -TERM -- "-$pid" 2>/dev/null
          # 유예 약 2초. 그룹이 먼저 비면 바로 끝납니다(부모가 이 감시를 기다립니다).
          i=0; SECONDS=0
          while [[ "$i" -lt 20 && "$SECONDS" -lt 3 ]] && kill -0 -- "-$pid" 2>/dev/null; do sleep 0.1; i=$((i + 1)); done
          if _rd_lim_target "$pid"; then kill -KILL -- "-$pid" 2>/dev/null; fi
        fi ) >/dev/null 2>&1 7<&- 8>&- 9<&- &
      wd=$!
    } 2>/dev/null
    [[ "$had_m" == 1 ]] || set +m
    # 신호로 끝난 작업의 셸 알림(「Terminated: 15 …」·「Killed: 9 …」)이 호출부 stderr 에 섞이지 않게 막습니다.
    wait "$pid" 2>/dev/null || rc=$?
    # 끝낸 감시를 여기서 거둡니다. 거두지 않으면 bash 가 나중에 「Terminated」 를 호출부 stderr 에 찍습니다.
    # KILL 로 끝냅니다. 호출 셸이 TERM 을 무시하면 감시도 이를 상속해, TERM 으로는 아래 wait 가 시한까지 막힙니다.
    # 시간 초과를 집행한 감시(표시를 남김)에는 보내지 않습니다. 명령을 KILL 하자마자 스스로 끝나므로, 그 KILL 로 깨어난 여기서
    # 보내면 방금 사라진 번호로 갑니다.
    IFS= read -r to <&7 || true
    if [[ -z "$to" ]] && _rd_child_running "$wd"; then kill -KILL -- "-$wd" 2>/dev/null || true; fi
    wait "$wd" 2>/dev/null || true
    [[ -n "$to" ]] || IFS= read -r to <&7 || true
    if [[ -n "$to" ]]; then
      rc=124
      # 그룹이 남아 있을 때만 KILL 합니다. 구성원이 남은 그룹의 번호는 새 프로세스에 가지 않으므로, 거둔 명령의 번호에
      # 프로세스가 있으면 우리 그룹은 이미 비었고 그 번호는 남의 것입니다.
      while { _rd_child_running "$pid" || ! kill -0 "$pid" 2>/dev/null; } && kill -0 -- "-$pid" 2>/dev/null; do
        if [[ "$i" -ge 20 ]]; then kill -KILL -- "-$pid" 2>/dev/null || true; break; fi
        sleep 0.1; i=$((i + 1))
      done
    fi
    [[ "$rc" == 124 ]] || cat <&9
    :
  } 6>"$flag" 7<"$flag" 8>"$outf" 9<"$outf" || { rm -f "$flag" "$outf"; return 1; }
  return "$rc"
}

# _rd_keeper_borrows <keeper 저장소> — <keeper> 가 objects/info/alternates 파일로 다른 저장소의 객체를 빌려 쓰면 0, 아니면 1.
#   빌린 객체는 원래 저장소가 지워지면 읽을 수 없다. 그 원래 저장소가 정리하려는 작업 worktree 의 submodule 이면, keeper 의
#   브랜치가 가리키는 커밋을 worktree 와 함께 잃는다. alternates 가 어디를 가리키는지는 해석하지 않고(상대 경로·중첩 alternates),
#   빌려 쓰는 keeper 는 보존 근거로 쓰지 않는다. 경로를 구하지 못해도 빌려 쓰는 쪽(0)으로 본다.
_rd_keeper_borrows() {
  local af
  af="$(git -C "$1" rev-parse --git-path objects/info/alternates 2>/dev/null)" || return 0
  [[ -n "$af" ]] || return 0
  [[ "$af" == /* ]] || af="$1/$af"
  [[ -s "$af" ]]
}

# _rd_keeper_drop <keeper 저장소> — stdin 의 커밋 OID 목록에서 <keeper> 의 로컬 브랜치·태그로 닿는 커밋을 빼고 나머지를 낸다.
#   <keeper> 에 객체만 있거나 원격 추적 ref·FETCH_HEAD·HEAD 로만 닿는 커밋은 빼지 않는다 — gc·체크아웃 이동으로 잃을 수 있고,
#   원격 추적 ref 는 원격 브랜치가 지워진 뒤 `fetch --prune` 으로 사라진다. 원격에 있는지는 호출부(_rd_unpushed_commits)가
#   작업 쪽 저장소의 원격 추적 ref 와 원격 tag 조회로 따로 본다.
#   판정 명령이 실패하면 아무것도 빼지 않는다(미push 로 남기는 안전한 쪽). 호출부는 이 함수가 실패하면 판정 실패(return 1)로 본다.
#   환경 변수 GIT_ALTERNATE_OBJECT_DIRECTORIES 는 빼고 조회한다. 파일 alternates 를 쓰는 keeper 는 호출부가 넘기지 않는다
#   (_rd_keeper_borrows).
_rd_keeper_drop() {
  local keeper="$1" list have unreach res
  list="$(cat)"
  [[ -n "$list" ]] || return 0
  # 목록은 인자·환경 변수·임시 파일이 아니라 pipe 로 넘긴다 — 미push 이력이 길면(수천~수만 커밋) OS 의 인자 크기 상한(ARG_MAX)을
  #   넘어 awk·git 실행 자체가 실패하고, 임시 파일은 디스크·할당량이 차면 일부만 쓰인다. 어느 쪽이든 빈 출력이나 빠진 판정이
  #   「모두 보존됨」 으로 읽혀 worktree 를 지운다.
  have="$(printf '%s\n' "$list" | env -u GIT_ALTERNATE_OBJECT_DIRECTORIES git -C "$keeper" cat-file --batch-check='%(objectname) %(objecttype)' 2>/dev/null \
    | awk '$2 == "commit" { print $1 }')" || have=""
  if [[ -z "$have" ]]; then printf '%s\n' "$list"; return 0; fi
  if ! unreach="$(printf '%s\n' "$have" | env -u GIT_ALTERNATE_OBJECT_DIRECTORIES git -C "$keeper" rev-list --stdin --not --branches --tags 2>/dev/null)"; then
    printf '%s\n' "$list"; return 0
  fi
  # 세 목록을 구획 표시(#H·#U·#L)와 함께 한 흐름으로 넘기고(printf 는 셸 내장이라 인자 크기 상한이 없다), 끝 표시 #E 까지 읽었을
  #   때만 결과를 낸다. 흐름이 중간에 끊기면 awk 가 실패로 끝나고 원래 목록을 그대로 낸다.
  if ! res="$(printf '%s\n' '#H' "$have" '#U' "$unreach" '#L' "$list" '#E' | awk '
      /^#/ { sec = $0; next }
      $0 == "" { next }
      sec == "#H" { has[$0] = 1; next }
      sec == "#U" { un[$0] = 1; next }
      sec == "#L" { out[++n] = $0 }
      END { if (sec != "#E") exit 3
            for (i = 1; i <= n; i++) if (!(out[i] in has) || (out[i] in un)) print out[i] }')"; then
    printf '%s\n' "$list"; return 0
  fi
  [[ -z "$res" ]] || printf '%s\n' "$res"
}

# _rd_unpushed_commits <repo> [표시 경로] [keeper 저장소] — 원격 브랜치에도 원격 tag 에도 없는 커밋을 stdout 으로. 명령 실패는 return 1.
# <keeper> 를 주면(작업 worktree 의 submodule 에 대응하는 기본 체크아웃의 같은 경로 submodule 저장소) 그 저장소의 로컬 브랜치·태그로
# 닿는 커밋도 뺍니다 — 발행(archive_submodule_carry)이 작업 커밋을 그 저장소로 옮겨 브랜치로 남기면 worktree 를 지워도 잃지
# 않습니다(FR archive-carry-worktree-submodule-commits). keeper 의 원격 추적 ref 는 근거로 쓰지 않습니다 — 원격 브랜치가 지워진 뒤
# `fetch --prune` 하면 사라져, 지운 worktree 의 커밋을 붙잡는 ref 가 남지 않습니다.
# keeper 가 objects/info/alternates 로 다른 저장소의 객체를 빌려 쓰면 keeper 를 쓰지 않습니다(_rd_keeper_borrows, 안내 줄은 stderr).
# 원격 tracking ref 만 보면 원격에 push 한 tag 로만 닿는 커밋을 미push 로 셉니다. 그래서 후보가 있을 때만
# 원격마다 `ls-remote --tags` 를 묻고, 로컬에 있는 tag 객체를 제외 기준에 더해 다시 셉니다.
# ls-remote 가 실패한 원격(네트워크·인증)은 제외 기준에 넣지 않습니다 — 미push 로 남기는 안전한 쪽입니다.
# 조회 시작과 실패 원인은 stderr 로 알립니다(stdout 은 판정 결과 전용). 전송 설정(core.sshCommand·GIT_SSH 등)은
# 사용자 것을 그대로 쓰고, https 자격 증명 프롬프트만 끕니다.
# 조회마다 대기 상한(RD_LSREMOTE_TIMEOUT 초, 기본 20)을 둡니다. 이 함수는 `rd task list` 의 공유 락 안에서도
# 불리므로, 응답하지 않는 원격이 목록과 다른 작업의 promote·archive 를 붙잡지 않게 합니다. 초과는 조회 실패와 같습니다.
_rd_unpushed_commits() {
  local repo="$1" disp="${2:-$1}" keeper="${3:-}" out remote refs oid name err why rc lim="${RD_LSREMOTE_TIMEOUT:-20}"
  local -a excl=()
  out="$(git -C "$repo" rev-list --all --not --remotes 2>/dev/null)" || return 1
  if [[ -n "$out" && -n "$keeper" ]] && _rd_keeper_borrows "$keeper"; then
    echo "submodule ${disp}: 기본 체크아웃 submodule 이 다른 저장소의 객체를 빌려 써(objects/info/alternates) 그 브랜치·태그를 보존 근거로 쓰지 않습니다" >&2
    keeper=""
  fi
  [[ -z "$out" || -z "$keeper" ]] || out="$(printf '%s\n' "$out" | _rd_keeper_drop "$keeper")" || return 1
  [[ -n "$out" ]] || return 0
  while IFS= read -r remote; do
    [[ -n "$remote" ]] || continue
    echo "submodule ${disp}: 원격 브랜치에 없는 커밋이 있어 원격 ${remote} 의 tag 를 조회합니다 (git ls-remote --tags, 최대 ${lim}초)" >&2
    rc=0; refs=""; why=""
    err="$(mktemp "${TMPDIR:-/tmp}/rd-lsr-err.XXXXXX")" || err=/dev/null
    # 임시 파일은 열자마자 지우고 fd 로만 씁니다 — 조회 도중 신호로 끝나도 남지 않습니다(_rd_run_limited 의 설명).
    {
      [[ "$err" == /dev/null ]] || rm -f "$err"
      refs="$(trap 'exit 130' INT; _rd_run_limited "$lim" "&4" env GIT_TERMINAL_PROMPT=0 git -C "$repo" ls-remote --tags "$remote")" || rd_int_rc $? || rc=$?
      [[ "$rc" == 0 ]] || why="$(head -1 <&5)"
      :
    } 4>"$err" 5<"$err" || { [[ "$err" == /dev/null ]] || rm -f "$err"; rc=1; }
    if [[ "$rc" != 0 ]]; then
      if [[ "$rc" == 124 ]]; then
        echo "submodule ${disp}: 원격 ${remote} tag 조회가 ${lim}초 안에 끝나지 않아 멈췄습니다 — 이 원격의 tag 는 push 근거로 쓰지 않습니다" >&2
      else
        echo "submodule ${disp}: 원격 ${remote} tag 조회 실패 — 이 원격의 tag 는 push 근거로 쓰지 않습니다 (${why})" >&2
      fi
      continue
    fi
    while IFS=$'\t' read -r oid name; do
      [[ -n "$oid" ]] || continue
      git -C "$repo" cat-file -e "${oid}^{commit}" 2>/dev/null && excl+=("$oid")
    done <<<"$refs"
  done < <(git -C "$repo" remote 2>/dev/null)
  [[ "${#excl[@]}" -gt 0 ]] || { printf '%s\n' "$out"; return 0; }
  out="$(git -C "$repo" rev-list --all --not --remotes "${excl[@]}" 2>/dev/null)" || return 1
  [[ -z "$out" || -z "$keeper" ]] || out="$(printf '%s\n' "$out" | _rd_keeper_drop "$keeper")" || return 1
  [[ -z "$out" ]] || printf '%s\n' "$out"
}

# rd_submodule_tree_clean <path> [--require-pushed] — 최상위와 초기화된 모든 깊이의 submodule 을 검사한다.
# 0: clean / 1: dirty — stdout 한 줄 `<원인>\t<경로>`, 원인 ∈ changes · unrecorded-commit · unpushed.
# 판정 불가(명령 실패)도 1 이며 `changes` 로 보고한다.
# 몸통이 하위 셸이라 도중에 신호로 끝나도 그 셸의 EXIT trap 이 임시 파일을 지웁니다(부른 셸의 trap 은 그대로입니다).
# 경로는 local 이 아닌 _RD_TMP 에 둡니다 — 신호 trap 의 exit 때는 local 이 먼저 풀려 EXIT trap 이 읽지 못합니다.
rd_submodule_tree_clean() (
  local wt="$1" req="${2:-}" list="" tl smp disp head idx st repo main="" keeper
  _RD_TMP=""; trap '[[ -z "$_RD_TMP" ]] || rm -rf "$_RD_TMP"' EXIT; trap 'exit 143' TERM; trap 'exit 129' HUP
  _RD_TMP="$(mktemp "${TMPDIR:-/tmp}/rd-wt-sub.XXXXXX")" && list="$_RD_TMP" || { printf 'changes\t.\n'; return 1; }
  # 한 레코드 = toplevel \0 sm_path \0 displaypath \0 HEAD \0 (경로의 개행·탭에 안전하도록 NUL 구분)
  # 미push 판정에서 커밋을 이미 보존한 곳으로 볼 기본 체크아웃(주 worktree). <wt> 자신이면 쓰지 않는다.
  if [[ "$req" == "--require-pushed" ]]; then
    main="$(git -C "$wt" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')" || main=""
    if [[ -n "$main" ]] && [[ "$(cd "$main" 2>/dev/null && pwd -P)" == "$(cd "$wt" 2>/dev/null && pwd -P)" ]]; then main=""; fi
  fi
  if ! git -C "$wt" submodule foreach --recursive --quiet \
        'printf "%s\0%s\0%s\0%s\0" "$toplevel" "$sm_path" "$displaypath" "$(git rev-parse HEAD)"' > "$list" 2>/dev/null; then
    printf 'changes\t.\n'; return 1
  fi
  # 최상위 저장소의 수정·미추적 파일, 그리고 스테이징만 된 gitlink 변경(--ignore-submodules=all 이 숨김)
  if ! st="$(git -C "$wt" status --porcelain --untracked-files=normal --ignore-submodules=all 2>/dev/null)" || [[ -n "$st" ]] \
     || ! git -C "$wt" diff --cached --quiet --ignore-submodules=none 2>/dev/null; then
    printf 'changes\t.\n'; return 1
  fi
  while IFS= read -r -d '' tl && IFS= read -r -d '' smp && IFS= read -r -d '' disp && IFS= read -r -d '' head; do
    repo="$wt/$disp"
    if ! st="$(git -C "$repo" status --porcelain --untracked-files=normal --ignore-submodules=all 2>/dev/null)" || [[ -n "$st" ]] \
       || ! git -C "$repo" diff --cached --quiet --ignore-submodules=none 2>/dev/null; then
      printf 'changes\t%s\n' "$disp"; return 1
    fi
    # 체크아웃 HEAD 대 상위 인덱스 gitlink
    if ! idx="$(GIT_LITERAL_PATHSPECS=1 git -C "$tl" ls-files -s -- "$smp" 2>/dev/null)"; then
      printf 'changes\t%s\n' "$disp"; return 1
    fi
    idx="${idx#* }"; idx="${idx%% *}"
    if [[ -z "$idx" || "$idx" != "$head" ]]; then
      printf 'unrecorded-commit\t%s\n' "$disp"; return 1
    fi
    if [[ "$req" == "--require-pushed" ]]; then
      # 기본 체크아웃의 같은 경로가 초기화된 submodule 저장소일 때만 keeper 로 쓴다(빈 디렉터리면 상위 저장소를 잡으므로 최상위 대조).
      keeper=""
      if [[ -n "$main" ]] && _rd_is_repo_root "$main/$disp"; then keeper="$main/$disp"; fi
      if ! st="$(_rd_unpushed_commits "$repo" "$disp" "$keeper")"; then
        printf 'changes\t%s\n' "$disp"; return 1
      fi
      if [[ -n "$st" ]]; then
        printf 'unpushed\t%s\n' "$disp"; return 1
      fi
    fi
  done < "$list"
  return 0
)

# rd_worktree_has_submodule <path> — 0: 초기화된 submodule 이 있음 / 1: 없음.
# 조회 자체가 실패하면 0(있음으로 간주)입니다 — 있음 쪽이 더 많은 검사를 거치는 안전한 쪽입니다.
rd_worktree_has_submodule() {
  local out line
  out="$(git -C "$1" submodule status --recursive 2>/dev/null)" || return 0
  while IFS= read -r line; do
    [[ -n "$line" && "${line:0:1}" != "-" ]] && return 0
  done <<EOF
$out
EOF
  return 1
}

# ---------------------------------------------------------------------------
# 리뷰 턴 파일 보존 — 턴 파일(`review_pipeline/<세션>/turns/`)은 커밋하지 않는 로컬 기록입니다(.gitignore).
# `git worktree remove` 는 무시 파일을 확인 없이 지우므로, worktree 를 지우기 전에 기본 체크아웃의
# 같은 경로로 복사합니다. 복사하지 못하면 지우지 않습니다.
# ---------------------------------------------------------------------------
RD_TURNS_PREFIX="rd-workflow-workspace/handoffs/review_pipeline/"
# 턴 파일 보존용 worktree 잠금의 이유 머리. 이 기능을 들여오는 작업 worktree 를 `migrate post`(M020)가 이 이유로 잠가,
# 기본 체크아웃의 옛 정리 함수(복사 없이 `git worktree remove [--force]`)가 지우지 못하게 합니다. git 은 잠긴 worktree 를
# `--force` 한 번으로도 지우지 않습니다. 새 정리 함수는 턴 파일을 복사한 뒤에만 이 이유의 잠금을 풉니다.
RD_TURNS_LOCK_REASON="rd-turns-carry"
# 이 파일을 source 한 실제 경로. 정리를 보류할 때 사람에게 안내하는 확인 명령이 같은 파일을 다시 source 합니다.
_RD_SUBMODULE_COMMON_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P)/$(basename "${BASH_SOURCE[0]}")"

# _rd_main_checkout <wt> — 기본 체크아웃(worktree 목록의 첫 항목)의 실제 경로를 stdout 으로. bare 거나 못 구하면 rc 1.
_rd_main_checkout() {
  local out first="" bare=0 line
  out="$(git -C "$1" worktree list --porcelain 2>/dev/null)" || return 1
  while IFS= read -r line; do
    if [[ -z "$first" ]]; then
      [[ "$line" == "worktree "* ]] || return 1
      first="${line#worktree }"; continue
    fi
    [[ -z "$line" ]] && break
    [[ "$line" == "bare" ]] && bare=1
  done <<EOF
$out
EOF
  [[ -n "$first" && "$bare" -eq 0 ]] || return 1
  _rd_realdir "$first"
}

# _rd_carry_fail <상대 경로> <사유> — 실패 한 줄(review-turns<TAB>경로<TAB>사유)을 stdout 에 냅니다. TAB·개행은 공백으로.
_rd_carry_fail() {
  local p="${1//[$'\t\n']/ }" r="${2//[$'\t\n']/ }"
  printf 'review-turns\t%s\t%s\n' "$p" "$r"
}

# _rd_realdir <폴더> — 폴더의 실제 경로(pwd -P)를 stdout 으로 바이트 그대로 냅니다. 명령 치환이 끝 개행을 지우지 않도록
# 끝 표지를 붙여 받고 떼어 냅니다(경로가 개행으로 끝나도 같은 경로를 가리키게). 열 수 없으면 rc 1.
_rd_realdir() {
  local r
  r="$(cd "$1" 2>/dev/null && pwd -P && printf x)" || return 1
  r="${r%$'\n'x}"
  printf '%s' "$r"
}

# rd_worktree_carry_review_turns <wt> — <wt> 의 추적되지 않은 턴 파일을 기본 체크아웃의 같은 경로로 복사합니다.
#   0: 복사함(또는 할 일 없음). 복사한 파일이 있으면 stderr 에 한 줄을 냅니다.
#   1: 복사하지 못함. stdout 에 `review-turns<TAB><상대 경로><TAB><사유>` 한 줄. 이미 복사한 파일은 그대로 둡니다
#      (원본과 같은 내용이라 다음 시도에서 건너뜁니다). 기본 체크아웃의 기존 파일은 덮어쓰지 않습니다.
# 대상: `ls-files --others`(무시된 파일 포함, --exclude-standard 없음) 중 `<세션>/turns/` 아래 경로.
# 설치는 같은 폴더 임시 파일 → cmp → 하드 링크(`ln`, 대상이 있으면 실패)이고, 끝에 정확한 대상 경로가
# 링크가 아닌 일반 파일이며 원본과 같은지 다시 봅니다 — macOS `ln` 은 대상이 디렉터리면 그 안에 링크하고 0 을 돌려줍니다.
# 몸통이 하위 셸이라 도중에 신호로 끝나도 그 셸의 EXIT trap 이 임시 파일을 지웁니다(부른 셸의 trap 은 그대로입니다).
# 경로는 local 이 아닌 _RD_TMP 에 둡니다 — 신호 trap 의 exit 때는 local 이 먼저 풀려 EXIT trap 이 읽지 못합니다.
rd_worktree_carry_review_turns() (
  local wt="$1" main wtr list="" rel src dst dir rdir tmp="" name n=0
  wtr="$(_rd_realdir "$wt" && printf x)" && wtr="${wtr%x}" || { _rd_carry_fail "." "worktree 경로를 열 수 없음"; return 1; }
  main="$(_rd_main_checkout "$wtr" && printf x)" && main="${main%x}" || { _rd_carry_fail "." "기본 체크아웃을 찾지 못함"; return 1; }
  [[ "$main" == "$wtr" ]] && return 0
  _RD_TMP="" _RD_TMP2=""; trap '[[ -z "$_RD_TMP$_RD_TMP2" ]] || rm -f ${_RD_TMP:+"$_RD_TMP"} ${_RD_TMP2:+"$_RD_TMP2"}' EXIT; trap 'exit 143' TERM; trap 'exit 129' HUP
  _RD_TMP="$(mktemp "${TMPDIR:-/tmp}/rd-turns.XXXXXX")" && list="$_RD_TMP" || { _rd_carry_fail "." "임시 파일을 만들지 못함"; return 1; }
  if ! git -C "$wtr" ls-files -z --others -- "$RD_TURNS_PREFIX" > "$list" 2>/dev/null; then
    _rd_carry_fail "." "추적되지 않은 파일 목록을 읽지 못함"; return 1
  fi
  while IFS= read -r -d '' rel; do
    [[ "$rel" == "$RD_TURNS_PREFIX"* ]] || continue
    [[ "${rel#"$RD_TURNS_PREFIX"}" =~ ^[^/]+/turns/ ]] || continue
    src="$wtr/$rel"; dst="$main/$rel"
    if [[ -L "$src" || ! -f "$src" ]]; then
      _rd_carry_fail "$rel" "원본이 일반 파일이 아님"; return 1
    fi
    # 경로 조각은 명령 치환(`basename`·`dirname`) 없이 매개변수 확장으로 나눕니다 — 명령 치환은 이름 끝 개행을 지웁니다.
    name="${rel##*/}"; dir="$main/${rel%/*}"
    if ! mkdir -p "$dir" 2>/dev/null || ! rdir="$(_rd_realdir "$dir" && printf x)"; then
      _rd_carry_fail "$rel" "대상 폴더를 만들 수 없음"; return 1
    fi
    rdir="${rdir%x}"
    if [[ "$rdir/" != "$main/"* || "$rdir/" == "$wtr/"* ]]; then
      _rd_carry_fail "$rel" "대상 폴더가 기본 체크아웃 밖이나 지울 worktree 를 가리킴(${rdir})"; return 1
    fi
    dst="$rdir/$name"
    if [[ -e "$dst" || -L "$dst" ]]; then
      if [[ ! -L "$dst" && -f "$dst" ]] && cmp -s "$src" "$dst"; then continue; fi
      _rd_carry_fail "$rel" "기본 체크아웃에 다른 내용이 있어 덮어쓰지 않음"; return 1
    fi
    _RD_TMP2="$(mktemp "$rdir/.rd-turn.XXXXXX" 2>/dev/null)" && tmp="$_RD_TMP2" || { _rd_carry_fail "$rel" "임시 파일을 만들 수 없음"; return 1; }
    if ! cp -p "$src" "$tmp" 2>/dev/null || ! cmp -s "$src" "$tmp"; then
      _rd_carry_fail "$rel" "복사 실패"; return 1
    fi
    ln "$tmp" "$dst" 2>/dev/null || true
    # 대상이 그사이 디렉터리로 생겼으면 ln 이 안쪽에 임시 이름으로 링크를 만듭니다 — 그 링크를 지웁니다.
    [[ -d "$dst" && ! -L "$dst" && -f "$dst/${tmp##*/}" ]] && rm -f "$dst/${tmp##*/}"
    rm -f "$tmp"
    if [[ -L "$dst" || ! -f "$dst" ]] || ! cmp -s "$src" "$dst"; then
      _rd_carry_fail "$rel" "기본 체크아웃에 다른 내용이 있어 덮어쓰지 않음"; return 1
    fi
    n=$((n + 1))
  done < "$list"
  [[ "$n" -gt 0 ]] && printf '리뷰 턴 파일 %d개를 기본 체크아웃(%s)으로 옮겼습니다\n' "$n" "$main" >&2
  return 0
)

# _rd_turns_unlock <wt> — <wt> 가 턴 파일 보존 잠금(이유 머리 RD_TURNS_LOCK_REASON)으로 잠겼으면 풉니다.
#   0: 풀었거나 그 잠금이 아님(다른 이유의 잠금은 건드리지 않고 git 이 제거를 거부하게 둡니다) / 1: 풀지 못함.
#   git 은 ASCII 가 아닌 이유를 porcelain 에서 따옴표로 감싸므로(`locked "…"`) 앞 따옴표를 떼고 봅니다.
_rd_turns_unlock() {
  local wt="$1" wtr out reason
  wtr="$(_rd_realdir "$wt" && printf x)" && wtr="${wtr%x}" || return 1
  out="$(git -C "$wtr" worktree list --porcelain 2>/dev/null)" || return 1
  reason="$(printf '%s\n' "$out" | WT="$wtr" LC_ALL=C awk '
    BEGIN { RS = ""; FS = "\n" }
    { p = ""; r = ""
      for (i = 1; i <= NF; i++) {
        if ($i ~ /^worktree /) p = substr($i, 10)
        else if ($i ~ /^locked /) { r = substr($i, 8); if (substr(r, 1, 1) == "\"") r = substr(r, 2) }
      }
      if (p == ENVIRON["WT"]) { print r; exit } }')"
  [[ "$reason" == "${RD_TURNS_LOCK_REASON}:"* ]] || return 0
  git -C "$wtr" worktree unlock "$wtr" >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# 사용자 무시 파일 — `git worktree remove` 는 git 무시 파일을 확인 없이 지웁니다. worktree 에만 둔 `.env.local` 같은 파일은
# 되살릴 수 없으므로, 아래 기준의 「사용자 무시 파일」 이 있으면 지우지 않습니다(change spec 2026-12-03-1953 D1·D2).
# 막지 않는 것: 무시 패턴에 통째로 맞은 폴더(`node_modules/`), 템플릿 .gitignore 의 `rd-workflow-workspace/` 줄로 무시된
# 워크플로 파일, `.DS_Store`·`Thumbs.db`, 최상위 `.claude/scheduled_tasks.lock`, 기본 체크아웃에 삭제 뒤에도 남는 같은 내용의 사본.
# ---------------------------------------------------------------------------

# _rd_ign_workflow_patterns — 템플릿 .gitignore 에서 `rd-workflow-workspace/` 로 시작하는 줄을 stdout 으로. 사본을 못 찾으면 출력 없음.
# 템플릿 사본은 빌드가 내보내는 fixtures/template.gitignore 이고, 빌드 전 정본 트리에서는 _ROOT_FILES/.gitignore 입니다.
_rd_ign_workflow_patterns() {
  local sd tpl
  sd="${_RD_SUBMODULE_COMMON_SRC%/*}"
  [[ -f "$sd/_template_gitignore.sh" ]] || return 0
  # shellcheck source=/dev/null
  source "$sd/_template_gitignore.sh" 2>/dev/null || return 0
  tpl="$(rd_template_gitignore "$sd" 2>/dev/null)" || return 0
  grep -E '^rd-workflow-workspace/' "$tpl" 2>/dev/null || true
}

# _rd_ign_live_copy <wt 실제 경로> <기본 체크아웃> <상대 경로> — 0: 기본 체크아웃에 지운 뒤에도 남는 같은 내용의 사본이 있음.
# 양쪽 모두 링크가 아닌 일반 파일이고, 기본 체크아웃 쪽 폴더의 실제 경로가 기본 체크아웃 안·지울 worktree 밖이어야 합니다.
_rd_ign_live_copy() {
  local wtr="$1" main="$2" rel="$3" src dst d rd
  [[ -n "$main" ]] || return 1
  src="$wtr/$rel"; dst="$main/$rel"
  [[ -f "$src" && ! -L "$src" && -f "$dst" && ! -L "$dst" ]] || return 1
  d="$main"; [[ "$rel" == */* ]] && d="$main/${rel%/*}"
  rd="$(_rd_realdir "$d" && printf x)" || return 1
  rd="${rd%x}"
  [[ "$rd/" == "$main/"* && "$rd/" != "$wtr/"* ]] || return 1
  cmp -s "$src" "$dst"
}

# _rd_ign_collect <wt> <출력 파일> — 사용자 무시 파일의 상대 경로를 NUL 구분으로 <출력 파일> 에 씁니다(최상위 먼저, 저장소마다 git 순서).
#   0: 조회함(없으면 빈 파일) / 1: 조회 실패(stdout: 사유). <wt> 가 기본 체크아웃 자신이면 빈 파일로 0.
#   임시 파일 쓰기가 하나라도 실패하면 목록이 빠졌을 수 있으므로 조회 실패로 봅니다(빈 목록이면 worktree 를 지우기 때문입니다).
# 몸통이 하위 셸이라 도중에 신호로 끝나도 그 셸의 EXIT trap 이 임시 파일을 지웁니다(부른 셸의 trap 은 그대로입니다).
# 경로는 local 이 아닌 _RD_TMP 에 둡니다 — 신호 trap 의 exit 때는 local 이 먼저 풀려 EXIT trap 이 읽지 못합니다.
_rd_ign_collect() (
  local wt="$1" out="$2" wtr main d="" subs st top chk disp repo ent rel name pats src_ ln_ pat path rc=0 we=0 skip ntop=0 nrec=0
  : > "$out" || { printf '임시 파일을 쓸 수 없음'; return 1; }
  wtr="$(_rd_realdir "$wt" && printf x)" && wtr="${wtr%x}" || { printf 'worktree 경로를 열 수 없음'; return 1; }
  main="$(_rd_main_checkout "$wtr" && printf x)" && main="${main%x}" || main=""
  [[ -n "$main" && "$main" == "$wtr" ]] && return 0
  _RD_TMP=""; trap '[[ -z "$_RD_TMP" ]] || rm -rf "$_RD_TMP"' EXIT; trap 'exit 143' TERM; trap 'exit 129' HUP
  _RD_TMP="$(mktemp -d "${TMPDIR:-/tmp}/rd-ign.XXXXXX")" || { printf '임시 파일을 만들 수 없음'; return 1; }
  d="$_RD_TMP"
  subs="$d/subs"; st="$d/st"; top="$d/top"; chk="$d/chk"
  : > "$top" && : > "$chk" || { printf '임시 파일을 만들 수 없음'; return 1; }
  printf '.\0' > "$subs" || we=1
  if ! git -C "$wtr" submodule foreach --recursive --quiet 'printf "%s\0" "$displaypath"' >> "$subs" 2>/dev/null; then
    printf 'submodule 목록을 읽지 못함'; return 1
  fi
  while IFS= read -r -d '' disp; do
    repo="$wtr"; [[ "$disp" != "." ]] && repo="$wtr/$disp"
    # matching: 패턴에 직접 맞은 파일은 파일로, 패턴에 통째로 맞은 폴더는 `/` 로 끝나는 한 줄로 나옵니다.
    if ! git -C "$repo" status --porcelain -z --ignored=matching --untracked-files=normal --ignore-submodules=all > "$st" 2>/dev/null; then
      rc=1; break
    fi
    skip=0
    while IFS= read -r -d '' ent; do
      # 이름 변경·복사 레코드(XY 의 X 나 Y 가 R·C)는 다음 NUL 필드가 원래 경로입니다 — 상태 레코드로 읽지 않습니다.
      if [[ "$skip" -eq 1 ]]; then skip=0; continue; fi
      case "${ent:0:2}" in R?|C?|?R|?C) skip=1; continue ;; esac
      [[ "$ent" == '!! '* ]] || continue
      rel="${ent:3}"
      [[ "$rel" == */ ]] && continue
      name="${rel##*/}"
      [[ "$name" == ".DS_Store" || "$name" == "Thumbs.db" ]] && continue
      if [[ "$disp" == "." ]]; then
        [[ "$rel" == ".claude/scheduled_tasks.lock" ]] && continue
        # 원인 패턴 판정은 아래에서 한 번에. check-ignore 는 입력을 pathspec 으로 읽어 `:/…` 같은 이름을 다른 경로로 바꾸므로
        # `./` 를 붙여 실제 경로 그대로 판정하게 합니다(출력 경로에도 붙어 나오므로 읽을 때 뗍니다).
        printf './%s\0' "$rel" >> "$top" || we=1
        ntop=$((ntop + 1))
        continue
      fi
      rel="$disp/$rel"
      _rd_ign_live_copy "$wtr" "$main" "$rel" && continue
      printf '%s\0' "$rel" >> "$chk" || we=1
    done < "$st"
  done < "$subs"
  if [[ "$rc" -ne 0 ]]; then
    printf '무시 파일 목록을 읽지 못함'; return 1
  fi
  if [[ "$we" -ne 0 ]]; then
    printf '무시 파일 목록을 임시 파일에 쓰지 못함'; return 1
  fi
  if [[ -s "$top" ]]; then
    # -n: 모든 입력에 레코드(출처·줄·패턴·경로)를 내서 칸 정렬이 어긋나지 않게 합니다.
    if ! git -C "$wtr" check-ignore -v -n -z --stdin < "$top" > "$st" 2>/dev/null; then
      printf '무시 원인 패턴을 읽지 못함'; return 1
    fi
    pats="$(_rd_ign_workflow_patterns)"
    while IFS= read -r -d '' src_ && IFS= read -r -d '' ln_ && IFS= read -r -d '' pat && IFS= read -r -d '' path; do
      nrec=$((nrec + 1))
      path="${path#./}"
      if [[ -n "$pat" && -n "$pats" ]]; then
        case $'\n'"$pats"$'\n' in *$'\n'"$pat"$'\n'*) continue ;; esac
      fi
      _rd_ign_live_copy "$wtr" "$main" "$path" && continue
      printf '%s\0' "$path" >> "$out" || we=1
    done < "$st"
  fi
  cat "$chk" >> "$out" || we=1
  # check-ignore 가 입력 경로마다 레코드 하나를 내지 않았으면(-n) 일부를 판정하지 않은 것입니다.
  [[ "$nrec" -eq "$ntop" ]] || { printf '무시 원인 패턴을 모두 읽지 못함'; return 1; }
  [[ "$we" -eq 0 ]] || { printf '무시 파일 목록을 임시 파일에 쓰지 못함'; return 1; }
  return 0
)

# rd_worktree_user_ignored [--list] <wt> — <wt> 에 사용자 무시 파일이 있는지 봅니다.
#   판정: 0 없음 / 1 있음 또는 조회 실패(stdout 한 줄: `ignored<TAB><개수><TAB><앞 5개 경로, …[ 외 N개]>`, 조회 실패면 개수 `-`).
#   --list: 사용자 무시 파일 전부를 한 줄에 하나씩(0 없음 / 1 있음 / 2 조회 실패, stderr 한 줄). 사람이 보류 사유를 확인할 때 씁니다.
#   경로의 TAB·개행은 공백으로 바꿔 한 줄을 지킵니다.
# 몸통이 하위 셸이라 도중에 신호로 끝나도 그 셸의 EXIT trap 이 임시 파일을 지웁니다(부른 셸의 trap 은 그대로입니다).
# 경로는 local 이 아닌 _RD_TMP 에 둡니다 — 신호 trap 의 exit 때는 local 이 먼저 풀려 EXIT trap 이 읽지 못합니다.
rd_worktree_user_ignored() (
  local list=0 f="" why rc=0 n=0 rel shown preview=""
  if [[ "${1:-}" == "--list" ]]; then list=1; shift; fi
  _RD_TMP=""; trap '[[ -z "$_RD_TMP" ]] || rm -rf "$_RD_TMP"' EXIT; trap 'exit 143' TERM; trap 'exit 129' HUP
  _RD_TMP="$(mktemp "${TMPDIR:-/tmp}/rd-ign.XXXXXX")" && f="$_RD_TMP" || {
    if [[ "$list" -eq 1 ]]; then echo "rd_worktree_user_ignored: 임시 파일을 만들 수 없음" >&2; return 2; fi
    printf 'ignored\t-\t임시 파일을 만들 수 없음\n'; return 1; }
  why="$(_rd_ign_collect "$1" "$f")" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    if [[ "$list" -eq 1 ]]; then echo "rd_worktree_user_ignored: ${why}" >&2; return 2; fi
    printf 'ignored\t-\t%s\n' "${why//[$'\t\n']/ }"; return 1
  fi
  while IFS= read -r -d '' rel; do
    n=$((n + 1))
    shown="${rel//[$'\t\n']/ }"
    if [[ "$list" -eq 1 ]]; then
      printf '%s\n' "$shown"
    elif [[ "$n" -le 5 ]]; then
      preview="${preview:+${preview}, }${shown}"
    fi
  done < "$f"
  [[ "$n" -eq 0 ]] && return 0
  [[ "$list" -eq 1 ]] && return 1
  [[ "$n" -gt 5 ]] && preview="${preview} 외 $((n - 5))개"
  printf 'ignored\t%d\t%s\n' "$n" "$preview"
  return 1
)

# rd_worktree_prepare_remove <wt> — worktree 를 지우기 전 단계. 사용자 무시 파일이 있으면 아무것도 하지 않고 멈춥니다(턴 파일 복사·
# 잠금 해제도 하지 않음 — 보류할 worktree 의 잠금을 풀어 두면 옛 정리 함수가 지울 수 있습니다). 없으면 턴 파일을 기본 체크아웃으로
# 복사하고, 복사 뒤 무시 파일을 한 번 더 본 다음 턴 파일 보존 잠금(RD_TURNS_LOCK_REASON)만 풉니다.
# 0: 지워도 됨 / 1: 지우지 않음(stdout: `ignored…` 또는 `review-turns…` 한 줄) / 2: 잠금을 풀지 못함.
rd_worktree_prepare_remove() {
  rd_worktree_user_ignored "$1" || return 1
  rd_worktree_carry_review_turns "$1" || return 1
  # 턴 파일을 복사하는 동안 worktree 밖의 프로세스가 쓴 무시 파일도 지우지 않습니다 — 잠금을 풀기 전에 다시 봅니다.
  rd_worktree_user_ignored "$1" || return 1
  _rd_turns_unlock "$1" || { printf '턴 파일 보존 잠금을 풀지 못했습니다\n'; return 2; }
}

# rd_worktree_prepare_remove_report <wt> — 사람이 실행하는 rd_worktree_prepare_remove. 반환 코드는 그대로이고, 지우지 않을 때
# 기계용 줄 대신 사유 한 줄과 `확인: <명령>` 한 줄을 stderr 로 냅니다(change spec 2026-12-03-1953 D3).
rd_worktree_prepare_remove_report() {
  local out rc=0 info
  out="$(rd_worktree_prepare_remove "$1")" || rc=$?
  [[ "$rc" -eq 0 ]] && return 0
  if [[ "$rc" -eq 1 ]]; then
    info="$(rd_worktree_hold_info "${out%%$'\t'*}" "${out#*$'\t'}" "$1")"
    printf 'worktree 를 지우지 않았습니다 — %s\n확인: %s\n' "${info%%$'\t'*}" "${info#*$'\t'}" >&2
  else
    printf '%s\n' "$out" >&2
  fi
  return "$rc"
}

# rd_worktree_remove_cmd <저장소> <wt> — 사람이 붙여 실행할 「제거 전 단계(사용자 무시 파일 검사·턴 파일 복사·보존 잠금 해제)
# && worktree 제거」 한 줄을 stdout 으로. 전 단계가 멈추면 `&&` 로 제거가 돌지 않고, 사유와 확인 명령이 stderr 에 나옵니다.
rd_worktree_remove_cmd() {
  local root="$1" wt="$2"
  printf "bash -c 'source \"\$1\" && rd_worktree_prepare_remove_report \"\$2\"' _ %q %q && git -C %q worktree remove %q" \
    "${root}/rd-workflow/scripts/_submodule_common.sh" "$wt" "$root" "$wt"
}

# rd_worktree_remove_safe <path> — 0: 제거함 / 1: 지우지 않음(stdout: rd_submodule_tree_clean 한 줄, 사용자 무시 파일
# `ignored<TAB>개수<TAB>경로 목록`, 또는 턴 파일 복사 실패 `review-turns<TAB>경로<TAB>사유`) / 2: git 실패(stdout: git 출력 첫 줄).
# submodule 이 없으면 종전과 같은 `git worktree remove <path>` 입니다.
# submodule 이 있으면 `--require-pushed` 검사를 통과한 경우에만 `--force` 로 지웁니다.
# 어느 쪽이든 지우기 직전에 리뷰 턴 파일을 기본 체크아웃으로 복사하고, 복사하지 못하면 지우지 않습니다.
# 복사한 뒤 턴 파일 보존 잠금(RD_TURNS_LOCK_REASON)만 풉니다. 다른 이유의 잠금이면 git 이 제거를 거부합니다(rc 2).
rd_worktree_remove_safe() {
  local wt="$1" out rc
  if rd_worktree_has_submodule "$wt"; then
    if out="$(rd_submodule_tree_clean "$wt" --require-pushed)"; then
      rc=0; out="$(rd_worktree_prepare_remove "$wt")" || rc=$?
      [[ "$rc" -eq 0 ]] || { printf '%s\n' "$out"; return "$rc"; }
      if out="$(git worktree remove --force "$wt" 2>&1)"; then return 0; fi
      printf '%s\n' "${out%%$'\n'*}"; return 2
    fi
    printf '%s\n' "$out"; return 1
  fi
  rc=0; out="$(rd_worktree_prepare_remove "$wt")" || rc=$?
  [[ "$rc" -eq 0 ]] || { printf '%s\n' "$out"; return "$rc"; }
  if out="$(git worktree remove "$wt" 2>&1)"; then return 0; fi
  printf '%s\n' "${out%%$'\n'*}"; return 2
}

# rd_worktree_hold_info <원인> <submodule 경로> <worktree 경로> — spec D17 표의 사유와 복구 명령을 `사유<TAB>명령` 한 줄로 낸다.
# 원인은 rd_submodule_tree_clean 이 낸 값(changes · unrecorded-commit · unpushed)입니다. 명령은 쉘 인용을 거칩니다.
rd_worktree_hold_info() {
  local cause="$1" sub="$2" wt="$3" lbl
  # 사유 문구에 넣는 경로의 TAB·개행은 사유<TAB>명령 형식을 깨므로 공백으로 바꿉니다. 명령 쪽 %q 는 원래 경로를 씁니다.
  lbl="${sub//[$'\t\n']/ }"
  case "$cause" in
    ignored)
      # sub 는 `<개수><TAB><경로 목록>` 입니다(rd_worktree_user_ignored). 확인 명령은 판정과 같은 기준의 전체 목록입니다.
      local cnt="${sub%%$'\t'*}" lst="" icmd
      [[ "$sub" == *$'\t'* ]] && lst="${sub#*$'\t'}"
      icmd="$(printf "bash -c 'source \"\$1\" && rd_worktree_user_ignored --list \"\$2\"' _ %q %q" "$_RD_SUBMODULE_COMMON_SRC" "$wt")"
      if [[ "$cnt" == "-" ]]; then
        printf 'worktree 의 git 무시 파일을 확인하지 못해 지우지 않았습니다 (%s)\t%s\n' "${lst//[$'\t\n']/ }" "$icmd"
      else
        printf 'worktree 에 git 이 무시하는 파일이 %s개 있어 지우지 않았습니다 (%s). 지우면 되살릴 수 없습니다. 필요한 파일을 옮기거나 지운 뒤 다시 정리하십시오\t%s\n' \
          "$cnt" "${lst//[$'\t\n']/ }" "$icmd"
      fi ;;
    review-turns)
      # sub 는 `<상대 경로><TAB><사유>` 입니다(rd_worktree_carry_review_turns).
      local rel="${sub%%$'\t'*}" why="" main
      [[ "$sub" == *$'\t'* ]] && why="${sub#*$'\t'}"
      main="$(_rd_main_checkout "$wt")" || main="<기본 체크아웃>"
      printf '리뷰 턴 파일을 기본 체크아웃으로 옮기지 못해 worktree 를 지우지 않았습니다 (%s: %s). 지우면 그 턴 기록을 잃습니다. 두 파일을 비교해 남길 쪽을 정리한 뒤 다시 정리하십시오\tcmp %q %q\n' \
        "${rel//[$'\t\n']/ }" "${why//[$'\t\n']/ }" "$wt/$rel" "$main/$rel" ;;
    unrecorded-commit)
      printf 'submodule %s 에 gitlink 로 올리지 않은 커밋이 체크아웃되어 있어 지우지 않았습니다\tgit -C %q log --oneline -1\n' "$lbl" "$wt/$sub" ;;
    unpushed)
      printf 'submodule %s 에 원격에 없는 커밋(기본 체크아웃 submodule 의 브랜치·태그에도 없음)이 있어 지우지 않았습니다. 지우면 그 커밋을 잃습니다. 원격에 이미 있다면 git -C %q fetch 뒤 다시 실행하십시오\tgit -C %q log --oneline --all --not --remotes\n' "$lbl" "$wt/$sub" "$wt/$sub" ;;
    *)
      if [[ "$sub" != "." ]]; then
        printf 'worktree 또는 그 submodule 에 미커밋 변경이 있어 지우지 않았습니다 (submodule 경로: %s)\tgit -C %q status --short\n' "$lbl" "$wt/$sub"
      else
        printf 'worktree 또는 그 submodule 에 미커밋 변경이 있어 지우지 않았습니다 (submodule 경로: %s)\tgit -C %q status --short\n' "$lbl" "$wt"
      fi ;;
  esac
}

# ---------------------------------------------------------------------------
# 발행 뒤 체크아웃 갱신 (spec 2.3 D11~D14) — 기본 worktree 의 submodule 체크아웃을 발행된 gitlink 에 맞춘다.
# ---------------------------------------------------------------------------

# _rd_repo_has_changes <repo> — 0: 수정·미추적·스테이징된 변경이 있음(판정 불가 포함) / 1: 없음.
# rd_submodule_tree_clean 과 달리 「체크아웃 HEAD ≠ 상위 gitlink」 는 보지 않습니다 — 그 상태가 이 단계가 고칠 대상입니다.
_rd_repo_has_changes() {
  local st
  st="$(git -C "$1" status --porcelain --untracked-files=normal --ignore-submodules=all 2>/dev/null)" || return 0
  [[ -z "$st" ]] || return 0
  git -C "$1" diff --cached --quiet --ignore-submodules=none 2>/dev/null || return 0
  return 1
}

# rd_submodule_checkout_sync <wt> <oid> — <oid> 의 직접 gitlink 마다 <wt> 의 체크아웃이 어긋나 있으면 맞춘다.
# stdout 은 NUL 구분 4필드 레코드 `kind \0 경로 \0 사유 \0 복구명령 \0` 입니다.
#   kind = ok(맞춤, 사유·명령 빈 값) / submodule(정리 잔여 항목: 갱신하지 않았거나 갱신 실패)
# 반환: 0 / 1 목록 조회 실패(레코드 없음). 초기화 안 된 경로(저장소 루트가 아님)와 불일치 없는 경로는 아무것도 내지 않습니다.
# 불일치는 `submodule status --recursive` 의 `+` 줄로 보므로 중첩 submodule 만 어긋나도 잡힙니다.
# 보존 검사(변경·ref 도달)는 불일치가 있는 최상위 항목 아래 초기화된 모든 깊이의 저장소(직접 submodule 자신 포함)에 합니다.
# 중첩 저장소의 `+` 는 지금 체크아웃된 부모 인덱스 기준이라, 부모가 옮겨지면 `+` 가 없던 중첩 HEAD 도 재귀 갱신으로 옮겨집니다.
rd_submodule_checkout_sync() {
  local wt="$1" oid="$2" raw rec path meta sline disp="" repo blocked mismatch reason cmd upd first
  local qwt qpath rc subs ent
  raw="$(mktemp "${TMPDIR:-/tmp}/rd-sync-ls.XXXXXX")" || return 1
  _ARCHIVE_TMPS+=("$raw")  # 도중에 끊기면 부른 archive.sh 의 EXIT trap 이 지웁니다(아래 subs 도 같음)
  git -C "$wt" ls-tree -r -z "$oid" > "$raw" 2>/dev/null || { rm -f "$raw"; return 1; }
  qwt="$(printf '%q' "$wt")"
  while IFS= read -r -d '' rec; do
    [[ "$rec" == "160000 "* && "$rec" == *$'\t'* ]] || continue
    path="${rec#*$'\t'}"
    qpath="$(printf '%q' "$path")"
    _rd_is_repo_root "$wt/$path" || continue
    blocked=""; mismatch=0; disp="$path"; upd=""
    if ! meta="$(git -C "$wt" submodule status --recursive -- "$path" 2>&1)"; then
      blocked="failed"; upd="${meta%%$'\n'*}"
    else
      while IFS= read -r sline; do
        if [[ "${sline:0:1}" == "+" ]]; then mismatch=1; break; fi
      done <<EOF2
$meta
EOF2
      [[ "$mismatch" == 1 ]] || continue
      # 갱신이 옮길 수 있는 저장소 목록: 직접 submodule 자신("") + 초기화된 모든 깊이의 중첩 저장소(NUL 구분 displaypath).
      subs="$(mktemp "${TMPDIR:-/tmp}/rd-sync-sub.XXXXXX")" || subs=""
      [[ -z "$subs" ]] || _ARCHIVE_TMPS+=("$subs" "$subs.err" "$subs.ferr")
      if [[ -z "$subs" ]]; then
        blocked="failed"; upd="임시 파일 생성 실패"
      elif ! git -C "$wt/$path" submodule foreach --recursive --quiet 'printf "%s\0" "$displaypath"' > "$subs" 2> "$subs.err"; then
        blocked="failed"; upd="$(head -1 "$subs.err" 2>/dev/null || true)"
      else
        while IFS= read -r -d '' ent; do
          if [[ -z "$ent" ]]; then disp="$path"; else disp="$path/$ent"; fi
          repo="$wt/$disp"
          if _rd_repo_has_changes "$repo"; then blocked="changes"; break; fi
          rc=0; first="$(git -C "$repo" for-each-ref --contains HEAD 2> "$subs.ferr")" || rc=$?
          if [[ "$rc" != 0 ]]; then
            # 판정에는 stdout 만 쓰고, stderr 는 실패 사유 문구에만 씁니다.
            blocked="failed"; upd="$(head -1 "$subs.ferr" 2>/dev/null || true)"; [[ -n "$upd" ]] || upd="rc=$rc"; break
          fi
          if [[ -z "$first" ]]; then blocked="unreachable"; break; fi
        done < <(printf '\0'; cat "$subs")
      fi
      [[ -z "$subs" ]] || rm -f "$subs" "$subs.err" "$subs.ferr"
      subs=""
    fi
    case "$blocked" in
      changes)
        reason="발행된 gitlink 와 다른 커밋이 체크아웃되어 있고 변경이 있어 갱신하지 않았습니다. 이 상태에서 git add -A 나 git commit -a 를 하면 발행을 되돌리는 커밋이 생깁니다. 변경을 정리한 뒤 git -C ${qwt} submodule update --init --recursive -- ${qpath}"
        cmd="git -C $(printf '%q' "$wt/$disp") status --short" ;;
      unreachable)
        reason="submodule ${disp} 의 체크아웃 커밋이 어떤 브랜치·태그에도 없어 갱신하지 않았습니다. 옮기면 그 커밋은 reflog 에만 남습니다. 커밋을 브랜치로 보존한 뒤(git -C $(printf '%q' "$wt/$disp") branch <이름>) git -C ${qwt} submodule update --init --recursive -- ${qpath}"
        cmd="git -C $(printf '%q' "$wt/$disp") log --oneline -1" ;;
      failed)
        reason="submodule ${disp} 판정 실패 (${upd})"
        cmd="git -C ${qwt} submodule status --recursive -- ${qpath}" ;;
      *)
        if upd="$(git -C "$wt" submodule update --init --recursive --checkout -- "$path" 2>&1)" || rd_int_rc $?; then
          # update=none·merge·rebase 설정이면 성공해도 체크아웃이 안 맞을 수 있다 — 다시 본다.
          if meta="$(git -C "$wt" submodule status --recursive -- "$path" 2>/dev/null)" && [[ "$meta" != *$'\n+'* && "${meta:0:1}" != "+" ]]; then
            printf 'ok\0%s\0\0\0' "$path"
            continue
          fi
          upd="갱신 뒤에도 체크아웃이 gitlink 와 다름"
        else
          upd="${upd%%$'\n'*}"
        fi
        reason="submodule 체크아웃 갱신 실패 (${upd})"
        cmd="git -C ${qwt} submodule update --init --recursive -- ${qpath}" ;;
    esac
    reason="${reason//$'\n'/ }"; reason="${reason//$'\t'/ }"
    printf 'submodule\0%s\0%s\0%s\0' "$path" "$reason" "$cmd"
  done < "$raw"
  rm -f "$raw"
  return 0
}
