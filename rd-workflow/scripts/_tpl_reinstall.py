"""sync_template reinstall — 7단계 skill 재설치.

프로젝트 파일만 읽는다(clone 의 스크립트로 실행해도, 프로젝트의 스크립트로 실행해도 같다).
"""
from __future__ import annotations

import os
import re
import subprocess

from _tpl_common import TplError, out


# ---------------------------------------------------------------- 7단계
def _install_skills(project: str) -> list[list[str]]:
    script = os.path.join(project, "rd-workflow/scripts/install_claude_skills.sh")
    if not os.path.isfile(script):
        raise TplError(1, "FAIL\tskills\tinstall_claude_skills.sh 가 없습니다")
    r = subprocess.run(
        ["bash", script, "project"], cwd=project,
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    )
    text = os.fsdecode(r.stdout)
    err = os.fsdecode(r.stderr)
    if r.returncode != 0:
        tail = (err.strip().splitlines() or text.strip().splitlines() or [""])[-1]
        raise TplError(1, "FAIL\tskills\tinstall_claude_skills.sh 실패 (exit %d): %s" % (r.returncode, tail))
    counts = {}
    for ln in text.splitlines():
        m = re.match(r"(installed|refreshed|skipped): (\d+)$", ln)
        if m:
            counts[m.group(1)] = m.group(2)
    rows: list[list[str]] = []
    if len(counts) == 3:
        rows.append(["skills"] + ["%s=%s" % (k, counts[k]) for k in ("installed", "refreshed", "skipped")])
    else:
        rows.append(["skills", (text.strip().splitlines() or [""])[-1]])
    for ln in text.splitlines():
        if ln.startswith("refreshed") and not re.match(r"refreshed: \d+$", ln):
            rows.append(["note", "skill 갱신: " + ln])
        elif ln.startswith("removed retired skill link: "):
            rows.append(["note", "폐지된 skill 링크 정리: " + ln[len("removed retired skill link: "):]])
    if "settings.json conflict" in err:
        rows.append(["note", "settings.json 충돌 — 수동 머지가 필요합니다"])
    return rows



# ---------------------------------------------------------------- main
def main(sub: str, clone: str, project: str, argv: list) -> int:
    if argv:
        raise TplError(2, "사용법: reinstall")
    for r in _install_skills(project):  # 실패하면 TplError(1) — 진입 모듈이 stderr·exit 1 로 바꾼다
        out(*r)
    return 0
