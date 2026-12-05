"""apply 하위 명령 — 저장한 계획대로 복사·삭제하고, 배포 파일 목록과 VERSION 을 마지막에 갱신한다 (spec 4.5)."""
from __future__ import annotations

import os
import shutil

from _tpl_classify import (
    NOTE_REMOVED, PLAN_NAME, TEMPLATE_FILES, TEMPLATE_FILES_HEAD, _overwrite_prefixes, _read_text, classify,
    parse_template_files, read_plan, symlink_ancestor,
)
from _tpl_common import TplError, atomic_write, git_path, out, read_version, require_clone

VERSION_PATH = "rd-workflow/VERSION"
STALE = "오류: 분류 뒤 프로젝트가 바뀌었습니다 — classify 부터 다시"


def _parse(argv: list) -> tuple:
    delete = False
    excludes: list[str] = []
    it = iter(argv)
    for a in it:
        if a == "--delete":
            delete = True
        elif a == "--exclude":
            v = next(it, None)
            if v is None:
                raise TplError(2, "오류: --exclude 에 경로가 필요합니다")
            excludes.append(v)
        else:
            raise TplError(2, "오류: apply 의 알 수 없는 인자: %s" % a)
    return delete, excludes


def _key(e) -> tuple:
    return (e.cls, e.path, e.proj_fp, e.clone_fp)  # 근거 칸은 비교하지 않는다


def _why(old, new) -> str:
    """분류가 같은데 멈춘 경우, 어느 쪽 내용이 바뀌었는지 덧붙인다."""
    if old is None or new is None or old[0] != new[0]:
        return ""
    why = []
    if old[2] != new[2]:
        why.append("프로젝트 내용 바뀜")
    if old[3] != new[3]:
        why.append("clone 내용 바뀜")
    return " (%s)" % ", ".join(why) if why else ""


def _copy(clone: str, project: str, path: str) -> None:
    dst = os.path.join(project, path)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    src = os.path.join(clone, path)
    shutil.copyfile(src, dst)
    shutil.copymode(src, dst)


def _prune_empty_dirs(project: str, path: str) -> None:
    """지운 파일의 상위 디렉터리 중 비게 된 것을 덮어쓰기 prefix 루트 아래까지만 지운다."""
    roots = _overwrite_prefixes()
    parent = os.path.dirname(path)
    while parent:
        if not any(parent.startswith(r) for r in roots):  # prefix 루트 자신은 남긴다
            break
        try:
            os.rmdir(os.path.join(project, parent))
        except OSError:
            break
        parent = os.path.dirname(parent)


def _install_template_files(clone: str, project: str, drop: set, keep_deleted: set) -> None:
    """프로젝트 배포 파일 목록 = clone 목록 − drop + keep_deleted. 내용이 같으면 쓰지 않는다.

    drop: 이번 apply 가 템플릿 내용으로 맞추지 않은 경로(--exclude 한 update·add, ask).
    keep_deleted: 지우지 않은 삭제 후보. 목록에 남겨야 다음 갱신에도 삭제 후보로 나온다(삭제를 미룬 것은 소유권 이전이 아님).
      근거가 원본 이력뿐인 후보(NOTE_REMOVED)는 넣지 않는다. 넣으면 다음 갱신이 「템플릿에 없음」 으로 배포를 단정한다.
      넣지 않아도 다음 갱신에 clone 의 예전 배포 경로 목록으로 같은 근거가 다시 나온다.
    """
    text = _read_text(os.path.join(clone, TEMPLATE_FILES))
    if text is None:
        raise OSError("clone 의 배포 파일 목록을 읽지 못했습니다: %s" % TEMPLATE_FILES)
    paths = (set(parse_template_files(text)) - drop) | keep_deleted
    data = ("\n".join([TEMPLATE_FILES_HEAD] + sorted(paths, key=os.fsencode)) + "\n").encode("utf-8", "surrogateescape")
    dst = os.path.join(project, TEMPLATE_FILES)
    # 분류기는 상위 경로가 symlink 인 update·add 를 ask 로 돌리지만 same 은 그대로 둔다. 같은 목록이라도 drop·keep_deleted 로
    # 내용이 달라지면 여기서 쓰게 되므로, 같은 경로 경계를 지켜 링크 너머의 파일을 바꾸지 않는다.
    anc = symlink_ancestor(project, TEMPLATE_FILES)
    if anc is not None:
        out("skipped", TEMPLATE_FILES, "ask")
        return
    existed = os.path.lexists(dst)
    if existed:
        try:
            with open(dst, "rb") as f:
                if f.read() == data:
                    return
        except OSError:
            pass
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    atomic_write(dst, data)
    out("copied" if existed else "added", TEMPLATE_FILES)


def main(sub: str, clone: str, project: str, argv: list) -> int:
    delete, excludes = _parse(argv)
    require_clone(clone, project)
    git_path(project, PLAN_NAME)
    plan_version, planned = read_plan(project)
    if plan_version != read_version(clone):
        raise TplError(1, "오류: 계획의 clone 버전이 지금 clone 과 다릅니다 — classify 부터 다시")
    planned_paths = {e.path for e in planned}
    for x in excludes:
        if x not in planned_paths:
            raise TplError(2, "오류: 계획에 없는 --exclude 경로: %s" % x)

    now = classify(clone, project)
    a = {e.path: _key(e) for e in planned}
    b = {e.path: _key(e) for e in now}
    if a != b:
        for p in sorted(set(a) | set(b), key=os.fsencode):
            if a.get(p) != b.get(p):
                out("changed", p, "계획: %s" % ("/".join(a[p][0:1]) if p in a else "없음"),
                    "지금: %s%s" % (b[p][0] if p in b else "없음", _why(a.get(p), b.get(p))))
        raise TplError(1, STALE)

    excluded = set(excludes)
    version_entry = None
    list_entry = None
    drop: set = set()          # 템플릿 내용으로 맞추지 않은 경로 — 설치 목록에서 뺀다
    keep_deleted: set = set()  # 지우지 않은 삭제 후보 — 설치 목록에 남긴다
    prev = read_version(project)
    try:
        for e in planned:
            if e.cls in ("update", "add") and e.path in excluded or e.cls == "ask":
                drop.add(e.path)
            if e.cls == "delete" and (e.path in excluded or not delete) and e.note != NOTE_REMOVED:
                keep_deleted.add(e.path)
            if e.path == VERSION_PATH:
                version_entry = e
                continue
            if e.path == TEMPLATE_FILES:
                list_entry = e
                continue
            if e.path in excluded:
                out("skipped", e.path, "exclude")
            elif e.cls in ("update", "add"):
                _copy(clone, project, e.path)
                out("copied" if e.cls == "update" else "added", e.path)
            elif e.cls == "delete":
                if not delete:
                    out("skipped", e.path, "delete-not-confirmed")
                else:
                    os.unlink(os.path.join(project, e.path))
                    out("deleted", e.path)
                    _prune_empty_dirs(project, e.path)
            elif e.cls == "ask":
                out("skipped", e.path, "ask")
        # 배포 파일 목록은 다른 파일을 모두 처리한 뒤, VERSION 바로 앞에서 갱신한다. 먼저 바꾸고 도중에 실패하면
        # 다음 classify 가 새 목록을 이전 목록으로 읽어, 템플릿이 지운 파일을 프로젝트 소유로 본다.
        if list_entry is not None:
            if TEMPLATE_FILES in excluded:
                out("skipped", TEMPLATE_FILES, "exclude")
            elif list_entry.cls == "ask":
                out("skipped", TEMPLATE_FILES, "ask")
            elif list_entry.cls in ("same", "update", "add"):
                _install_template_files(clone, project, drop, keep_deleted)
        if version_entry is not None:
            if VERSION_PATH in excluded:
                out("skipped", VERSION_PATH, "exclude")
            elif version_entry.cls == "ask":
                out("skipped", VERSION_PATH, "ask")
            elif version_entry.cls in ("update", "add"):
                _copy(clone, project, VERSION_PATH)
                out("version", prev, read_version(project))
    except OSError as err:
        raise TplError(1, "오류: 복사·삭제 중 실패: %s" % err)
    return 0
