"""sync_template migrate M025 — 지시 파일 나누기.

CLAUDE.md 의 프로젝트 절을 AGENTS.md(모든 AI 의 공통 본문)로 옮기고, CLAUDE.md 는 첫 줄 @AGENTS.md 와 rd-workflow 규칙
목차 절만 남긴다. 절 경계와 「M013 이 정리하지 않은 절」 판정은 M013 분류기(claudemd_rules_migrate.sh)를 다시 쓴다.
"""
from __future__ import annotations

import hashlib
import os
import re
import shutil
import subprocess
import tempfile
from typing import List, Optional, Tuple

from _tpl_common import atomic_write
from _tpl_m013 import CLASSIFIER, INDEX_HEADING, PREAMBLE, _is_heading, _join, _read, _section, _split

GUIDE_HEADING = "Claude Code 가 아닌 AI 가 읽을 것"
GUIDE_MARK = b".claude/rules/rd-workflow"  # M023 이 rd 안내 줄을 찾는 문자열과 같다
TEMPLATE_TITLE = b"# Claude Project Rules"
FENCE_FILL = b"rd-fence"
PENDING_CLASSES = ("template", "modified", "ambiguous")
# 나누기 전 템플릿 AGENTS.md 2개 판(개발 저장소 커밋 8a985eea0·109fa24f4)의 정규화 SHA-256.
# 나눈 뒤의 판은 CLAUDE.md 에 import 가 있어 여기까지 오지 않으므로 이 목록은 더 늘지 않는다.
OLD_TEMPLATE_AGENTS = frozenset((
    "44d9854d7257adbf94b57eaa8ad0d80a73eac3ed25222f28bf92f89246ae7d68",
    "8b9856c1363169920ca779576aecc3b6da1bc3310a0c7da3bd3e602e5cbddd41",
))
OLD_INDEX_TAILS = (
    "규칙을 다르게 하려면 위 `## 프로젝트 규칙` 에 대체할 규칙을 이름으로 적는다.",
    "규칙을 다르게 하려면 이 파일의 `## 프로젝트 규칙` 절(없으면 만든다)에 대체할 규칙을 이름으로 적는다.",
)
NEW_INDEX_TAIL = "규칙을 다르게 하려면 `AGENTS.md` 의 `## 프로젝트 규칙` 절(없으면 만든다)에 대체할 규칙을 이름으로 적는다."
NEXT_LINE = ("next\tgit diff -- AGENTS.md CLAUDE.md 로 확인하십시오. "
             "Claude Code 에만 해당하는 절이 옮겨졌으면 CLAUDE.md 의 @AGENTS.md 아래로 되돌립니다")

_FENCE = re.compile(rb"^ {0,3}(`{3,}|~{3,})")
_CODE_SPAN = re.compile(rb"`[^`]*`")
_IMPORTS = (b"@AGENTS.md", b"@./AGENTS.md")


class _Fail(Exception):
    pass


def _blank(line: bytes) -> bool:
    return line.rstrip(b" \t\r") == b""


def _strip(lines: List[bytes]) -> List[bytes]:
    """앞뒤 빈 줄을 뗀 사본."""
    s, e = 0, len(lines)
    while s < e and _blank(lines[s]):
        s += 1
    while e > s and _blank(lines[e - 1]):
        e -= 1
    return lines[s:e]


def _fence_mask(lines: List[bytes]) -> List[bool]:
    """줄마다 code fence 안(여는 줄·닫는 줄 포함)인지. 닫히지 않은 fence 는 파일 끝까지다."""
    mask: List[bool] = []
    ch, n = b"", 0
    for ln in lines:
        t = ln.rstrip(b" \t\r")
        m = _FENCE.match(t)
        if not ch:
            if m:
                ch, n = m.group(1)[:1], len(m.group(1))
            mask.append(bool(m))
            continue
        mask.append(True)
        if m and m.group(1)[:1] == ch and len(m.group(1)) >= n and t[m.end():] == b"":
            ch, n = b"", 0
    return mask


def _imports_agents(lines: List[bytes], mask: List[bool]) -> bool:
    """fence 와 인라인 코드 밖에 @AGENTS.md 토큰이 있는가 (Claude Code 의 import 판정과 같은 범위)."""
    for ln, fenced in zip(lines, mask):
        if fenced:
            continue
        if any(tok in _IMPORTS for tok in _CODE_SPAN.sub(b" ", ln).split()):
            return True
    return False


def _norm_hash(data: bytes) -> str:
    lines = _strip([ln.rstrip(b" \t\r") for ln in data.split(b"\n")])
    return hashlib.sha256(b"\n".join(lines)).hexdigest()


def _classify(clone: str, project: str, lines: List[bytes], mask: List[bool]) -> List[Tuple[str, int, int, str]]:
    """fence 를 중화한 사본을 M013 분류기에 넘긴다. 줄 수가 같아 start·end 는 원본 줄 번호다."""
    work = tempfile.mkdtemp(prefix="rd-tpl-m025-")
    try:
        copy = os.path.join(work, "CLAUDE.md")
        with open(copy, "wb") as f:
            f.write(_join([FENCE_FILL if fenced else ln for ln, fenced in zip(lines, mask)], True))
        try:
            r = subprocess.run(
                ["bash", os.path.join(clone, CLASSIFIER), "classify", copy, clone], cwd=project,
                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            )
        except OSError as e:
            raise _Fail("분류기를 실행할 수 없습니다: %s" % e)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    if r.returncode != 0:
        msg = os.fsdecode(r.stderr).strip().splitlines()
        raise _Fail("분류기 종료코드 %d: %s" % (r.returncode, msg[-1] if msg else "-"))
    rows: List[Tuple[str, int, int, str]] = []
    for ln in r.stdout.decode("utf-8", "replace").splitlines():
        f = ln.split("\t")
        if f[0] == "abort":
            raise _Fail("분류기가 중화한 사본을 분류하지 못했습니다: %s" % (f[1] if len(f) > 1 else ""))
        if f[0] != "index" and len(f) >= 5:
            rows.append((f[0], int(f[1]), int(f[2]), f[3]))
    return rows


def _head(lines: List[bytes]) -> List[bytes]:
    """첫 `##` 제목 앞까지 (템플릿 파일용 — fence 없음)."""
    for i, ln in enumerate(lines):
        if _is_heading(ln):
            return lines[:i]
    return lines


def _headings(lines: List[bytes]) -> List[str]:
    mask = _fence_mask(lines)
    out: List[str] = []
    for ln, fenced in zip(lines, mask):
        if not fenced and _is_heading(ln):
            out.append(ln.rstrip(b" \t\r")[2:].strip().decode("utf-8", "replace"))
    return out


def _blocks(*blocks: List[bytes]) -> bytes:
    """빈 덩어리를 빼고 덩어리 사이에 빈 줄 하나를 둔다. 파일 끝은 개행 하나."""
    out: List[bytes] = []
    for b in blocks:
        b = _strip(b)
        if not b:
            continue
        if out:
            out.append(b"")
        out.extend(b)
    return _join(out, True)


def _plan(clone: str, project: str, lines: List[bytes], rows) -> dict:
    """옮길 것과 새 CLAUDE.md 를 정한다. 파일은 쓰지 않는다."""
    synthetic = [r for r in rows if r[3] == PREAMBLE and not _is_heading(lines[r[1] - 1])]
    pre_row = synthetic[0] if synthetic else None
    index_rows = [r for r in rows if r[3] == INDEX_HEADING]
    moved_rows = [r for r in rows if r is not pre_row and r[3] != INDEX_HEADING]
    first = min([r[1] for r in rows] or [len(lines) + 1])
    titles = [ln for ln in lines[:first - 1] if not _blank(ln) and ln.rstrip(b" \t\r") != TEMPLATE_TITLE]
    pre = lines[pre_row[1] - 1:pre_row[2]] if pre_row else []
    sections: List[bytes] = []
    for _c, s, e, _h in moved_rows:
        sections.extend(lines[s - 1:e])

    clone_claude = _split(_read(os.path.join(clone, "CLAUDE.md")))[0]
    head = _head(clone_claude)
    if not _imports_agents(head, [False] * len(head)):
        raise _Fail("clone CLAUDE.md 의 머리에 @AGENTS.md import 가 없습니다")
    index: List[bytes] = []
    for _c, s, e, _h in index_rows:
        index.extend(lines[s - 1:e])
    index_fixed = False
    if index:
        for old in OLD_INDEX_TAILS:
            ob, nb = old.encode("utf-8"), NEW_INDEX_TAIL.encode("utf-8")
            if any(ob in ln for ln in index):
                index = [ln.replace(ob, nb) for ln in index]
                index_fixed = True
    else:
        index = _section(clone_claude, INDEX_HEADING)
        if not index:
            raise _Fail("clone CLAUDE.md 에 `## %s` 절이 없습니다" % INDEX_HEADING)
    names = ([PREAMBLE] if pre_row else []) + [r[3] for r in moved_rows]
    return {"titles": titles, "pre": pre, "sections": sections, "names": names,
            "claude": _blocks(head, index), "index_fixed": index_fixed}


def _template_agents(clone: str) -> Tuple[List[bytes], List[bytes], List[bytes], bytes]:
    """clone AGENTS.md 의 (머리, 안내 절, 나머지 절, 원문)."""
    data = _read(os.path.join(clone, "AGENTS.md"))
    lines = _split(data)[0]
    head = _head(lines)
    guide = _section(lines, GUIDE_HEADING)
    if not guide:
        raise _Fail("clone AGENTS.md 에 `## %s` 절이 없습니다" % GUIDE_HEADING)
    rest: List[bytes] = []
    on = True
    for ln in lines[len(head):]:
        if _is_heading(ln):
            on = ln.rstrip(b" \t\r") != ("## " + GUIDE_HEADING).encode("utf-8")
        if on:
            rest.append(ln)
    return head, guide, rest, data


def _with_titles(head: List[bytes], titles: List[bytes]) -> List[bytes]:
    """프로젝트 제목 줄이 있으면 템플릿 머리의 맨 앞 제목 줄 자리에 대신 둔다."""
    if not titles:
        return head
    i = 0
    while i < len(head) and (_blank(head[i]) or head[i].startswith(b"# ") or head[i].rstrip(b" \t\r") == b"#"):
        i += 1
    return titles + [b""] + head[i:]


def run(clone: str, project: str, apply: bool) -> Tuple[str, str, List[str]]:
    claude_p = os.path.join(project, "CLAUDE.md")
    agents_p = os.path.join(project, "AGENTS.md")
    if not os.path.isfile(claude_p):
        return "NOOP", "해당 없음 (CLAUDE.md 없음)", []
    if os.path.exists(agents_p) and os.path.realpath(claude_p) == os.path.realpath(agents_p):
        return "NOOP", "CLAUDE.md 와 AGENTS.md 가 같은 파일입니다", []
    lines = _split(_read(claude_p))[0]
    mask = _fence_mask(lines)
    if _imports_agents(lines, mask):
        return "NOOP", "이미 나뉘어 있습니다", []

    written: List[str] = []
    try:
        rows = _classify(clone, project, lines, mask)
        blocked = [r for r in rows if r[0] in PENDING_CLASSES]
        if blocked:
            det = ["blocked\t%s\t%s" % (r[3], r[0]) for r in blocked]
            det.append("how\tM013 의 결정을 끝낸 뒤 다시 실행하십시오. CLAUDE.md 에 code fence 가 있어 M013 이 멈춘 파일이면 "
                       "그 절을 지우거나 제목 다음 줄에 <!-- rd-workflow:project-override --> 표식을 넣은 뒤 다시 실행합니다")
            return "NOTICE", "CLAUDE.md 절 정리(M013)가 끝나지 않아 지시 파일을 나누지 않았습니다", det

        plan = _plan(clone, project, lines, rows)
        head, guide, rest, tpl_data = _template_agents(clone)
        auto = _blocks(_with_titles(head, plan["titles"]), plan["pre"], guide, plan["sections"] or rest)
        det = ["moved\t%s" % n for n in plan["names"]]
        det += ["title\t%s" % t.decode("utf-8", "replace").rstrip() for t in plan["titles"]]

        cur: Optional[bytes] = _read(agents_p) if os.path.lexists(agents_p) else None
        if cur is None:
            new_agents, how = auto, "새로 만듦"
        elif cur == auto:
            new_agents, how = None, "이미 공통 본문임(앞선 실행이 씀)"
        elif _norm_hash(cur) in OLD_TEMPLATE_AGENTS or _norm_hash(cur) == _norm_hash(tpl_data):
            new_agents, how = auto, "템플릿 본을 공통 본문으로 바꿈"
        else:
            if not apply:
                ask = ["pending\t%s" % n for n in plan["names"]]
                ask += ["pending\t(제목 줄) %s" % t.decode("utf-8", "replace").rstrip() for t in plan["titles"]]
                ask.append("how\t사용자에게 위 절 목록을 보이고 승인받으면 migrate M025 --apply 를 실행하십시오. "
                           "위 절을 AGENTS.md 끝에 덧붙이고 CLAUDE.md 첫 줄에 @AGENTS.md 를 넣습니다")
                return "ASK", "AGENTS.md 에 프로젝트가 쓴 내용이 있어 자동으로 나누지 않았습니다", ask
            cur_lines = _split(cur)[0]
            body = _join(_strip(cur_lines), True) if _strip(cur_lines) else b""
            # 덧붙일 것: 옮길 내용, 그리고 rd 안내 줄이 없으면 안내 절. 앞선 실행이 이미 덧붙였으면(안내 절 포함·제외 두 꼴) 건너뛴다.
            core = _blocks(plan["titles"], plan["pre"], plan["sections"])
            full = _blocks(plan["titles"], plan["pre"], plan["sections"], guide)
            tail = core if GUIDE_MARK in cur else full
            done = any(t and (body == t or body.endswith(b"\n" + t)) for t in (core, full))
            if not tail or done:
                new_agents, how = None, "이미 덧붙어 있음(앞선 실행이 씀)"
            else:
                new_agents, how = (body + b"\n" if body else b"") + tail, "기존 내용 뒤에 덧붙임"
            have = set(_headings(cur_lines))
            det += ["dup\t%s\tAGENTS.md 에 같은 제목의 절이 이미 있습니다" % n for n in plan["names"] if n in have]

        if new_agents is not None:
            atomic_write(agents_p, new_agents)
            written.append("AGENTS.md")
        atomic_write(claude_p, plan["claude"])
        written.append("CLAUDE.md")
    except _Fail as e:
        return "FAIL", "실패", ["fail\t%s" % e]
    except OSError as e:
        det = ["fail\t파일 입출력 실패: %s — 원인을 고친 뒤 migrate M025 를 다시 실행하십시오" % (e.strerror or e)]
        return "FAIL", "실패", det + ["written\t%s" % w for w in written]

    det.append("agents\t%s" % how)
    if plan["index_fixed"]:
        det.append("index\t목차 절(## rd-workflow 규칙)의 끝 문장이 AGENTS.md 의 ## 프로젝트 규칙 을 가리키게 고쳤습니다")
    det.append(NEXT_LINE)
    return "APPLIED", "지시 파일을 나눴습니다 — CLAUDE.md 의 절 %d개를 AGENTS.md 로 옮김" % len(plan["names"]), det
