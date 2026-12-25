#!/usr/bin/env python3
"""줄기 인계 파일을 만들고, --launch 면 promote.sh 로 줄기를 띄웁니다.

사용: python3 rd-workflow/scripts/fr_do/handoff.py <spec.json> [--launch]

spec.json 예:
{
  "wave": "2026-11-08-p1",
  "why": "주성님 지시 「착수 가능한 것들 띄워」 로 띄웠습니다.",
  "context": "(선택) 모든 줄기에 공통인 배경 한두 문장",
  "streams": [
    {"slug": "task-common", "title": "작업 상태 공통 스크립트 결함 3건",
     "frs": ["2026-11-07-fr-index-awk-locale-collation"],
     "owns": "`rd-workflow/scripts/_task_common.sh`, 그 테스트",
     "owns_paths": ["rd-workflow/scripts/_task_common.sh"],
     "notes": "- 알아 둘 것 불릿들(마크다운)\\n- 검증: 프로젝트 규칙의 검증 절차",
     "model": "fable", "effort": "high", "impl_model": "opus"}
  ],
  "design_qa": true
}
design_qa 는 (선택) 사용자가 이 회차에 「설계 문답」 을 골랐으면 true 입니다. true 면 인계 파일에 「설계 문답」 절을 붙이고, 없거나 false 면 붙이지 않습니다.
frs 는 items/ 파일 이름에서 .md 를 뗀 stem 입니다.
model·effort 는 (선택) 그 줄기 작업 세션의 모델·effort 입니다. 호출 세션이 do.md 의 기준표·우선순위로 정한 값을 적습니다.
값이 있는 칸만 --launch 가 promote 환경에 RD_SESSION_MODEL·RD_SESSION_EFFORT 로 넣습니다. 칸이 없거나 빈 문자열이면
호출 세션의 환경을 그대로 넘겨 세션 기동의 기본 순서(환경 변수 → models.json 세션 칸 → 부모 세션 따라가기)를 따릅니다.
허용 값은 세션 칸과 같고 model_select.sh 의 분류기로 판정합니다. 하나라도 어긋나면 인계 파일을 쓰거나 줄기를 띄우기 전에 rc 2 로 끝납니다.
impl_model 은 (선택) 구현 세션 모델입니다. 값이 있고 model 과 다르면 인계 파일에 「설계 뒤 구현 세션 전환」 절과 표시 줄
`<!-- rd-relaunch: model=<impl_model> effort=<effort> -->` 을 넣습니다. 그 줄기는 spec/plan 리뷰를 마치면 구현하지 않고 전환 요청 보고를 쓰고,
호출 세션이 fr_do/relaunch.sh 로 설계 탭을 닫고 같은 worktree 에 이 모델로 다시 띄웁니다(do.md 「감시 이벤트 처리」). 허용 값은 model 과 같습니다.
owns 는 인계 파일에 보이는 사람용 문자열이고, owns_paths 는 --launch 성공 시 active.tsv 에 쓰는 경로 배열입니다.
active.tsv 한 줄은 `<slug>\t<owns_paths 를 ; 로 이음>\t<frs 를 ; 로 이음>` 입니다(pick.sh 가 3번째 칸의 FR 을 재선정에서 보류).
인계 파일은 <상태 폴더>/waves/<wave>/handoff-<slug>.md 에 씁니다. waves/<wave>/ 가 이미 있으면 rc 2 로 멈춥니다(wave 이름은 회차 식별자).
상태 폴더는 <기준 체크아웃>/rd-workflow-workspace/.lifecycle/fr-do/ 입니다. 기준 체크아웃은 평소에는 기본 체크아웃이고,
목표 루프의 루프 체크아웃에 놓인 사본으로 부르면 그 루프 체크아웃입니다(그때 promote 에 --target-branch 를 붙입니다).
"""
import json
import os
import pathlib
import re
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent

# 사용자가 줄기 탭에서 직접 답하는 질문 파일의 첫 줄. do.md 「감시 이벤트 처리」 가 이 줄로 대신 답하지 않을 질문을 가립니다.
USER_QA_MARKER = "사용자 직접 답변 — 호출 세션은 답하지 않음"
# 답을 받은 뒤의 첫 줄. 감시가 같은 파일을 다시 알려도 대기로 보지 않게 합니다.
USER_QA_DONE = "사용자 직접 답변 — 답변 완료"


def actions_section():
    """모든 인계 파일에 넣는 절: 기동 안내(session_launch.sh 의 session_handoff_text)가 이름으로 가리키는 행동 범위.
    방법과 값은 다른 절이 정본이므로 여기서는 절 이름만 가리킵니다."""
    return """## 해도 되는 행동

방법과 한계는 괄호 안의 절이 정합니다. 「알아 둘 것」 이 더 좁게 정한 것은 그쪽을 따릅니다.

- 맡은 FR 을 rd-workflow 절차대로 진행하기: 조사·재현, 등급 판정, REQUEST·spec·plan 작성, 구현, 검증, 리뷰, seal·보관, 작업 상태 기록, 이 작업 브랜치에 커밋 (「실행 규칙」)
- 파일 수정: 이 줄기의 소유 파일, 그리고 맡은 FR 에 필요하고 다른 줄기가 소유하지 않은 파일 (「파일 소유」)
- 발행 요청과 허가 뒤의 발행, 발행 충돌을 풀려는 기본 브랜치 병합 (「발행 방법」)
- 사용자에게 직접 묻기 (「사용자에게 직접 묻는 질문」), 호출 세션에 묻기와 마감 보고 쓰기 (「호출 세션에 보내는 질문과 마감 보고」)
- 새로 발견한 결함과 범위 밖 항목을 마감 보고에 FR 후보로 적기 (「실행 규칙」)
- 이 작업에 필요한 탭·세션을 띄우고 닫기 (「호출 세션에 보내는 질문과 마감 보고」)
- 그 밖에 이 인계의 다른 절이 시킨 행동과, 사용자가 이 탭에서 직접 시키거나 승인한 행동

## 하지 않는 행동

사용자가 이 탭에서 직접 시킨 것은 예외입니다.

- 다른 줄기의 소유 파일과 `.claude/rules/rd-workflow/*.md` 수정
- 맡은 FR 밖의 결함 수정, FR 등록, 연결된 Issue 를 따로 닫기
- 「발행 방법」 절을 거치지 않은 기본 브랜치 병합·push
- 사용자 승인 없는 외부 발행과 되돌리기 어려운 선택 (대상은 「사용자에게 직접 묻는 질문」)
- `rd task list` 실행, 이 작업의 worktree·로컬 브랜치·작업 탭 정리 (호출 세션이 합니다)
- 호출 세션의 입력창에 글 보내기, 다른 세션이 만든 임시 파일·디렉터리·프로세스를 지우거나 멈추기

"""


def user_question_section(slug, reports):
    """모든 인계 파일에 넣는 절: 호출 세션이 대신 답할 수 없는 질문을 이 탭에서 사용자에게 직접 묻는 방법."""
    return f"""## 사용자에게 직접 묻는 질문

호출 세션이 대신 답할 수 없는 질문은 호출 세션을 거치지 않고 이 탭에서 사용자에게 직접 묻습니다.

- 대상: 되돌리기 어려운 선택(merge·폐기, 데이터 삭제, 요구사항이 바뀌는 범위 변경, 제품 방향), 외부 발행 승인(작업 산출물을 외부 서비스에 올리기 — 예: PR 코멘트·리뷰 올리기, 메시지 보내기), 해결에 원격 변경(원격 브랜치 강제 push·삭제)이 필요한 발행 충돌, 훅·권한 설정이 막아 사용자가 직접 실행해야 하는 명령의 부탁(실행할 명령 전문과 실행할 폴더를 적습니다), 아래 「설계 문답」 절이 있으면 그 설계 질문입니다. 작업 발행(`rd publish`)의 승인은 「발행 방법」 절을 따릅니다.
- 아래 순서로 묻습니다.
  1. 묻기 전에 같은 질문을 `{reports}/{slug}-question.md` 에 씁니다. 첫 줄은 「{USER_QA_MARKER}」 입니다. 묻는 방법(선택 창·대화 글)과 상관없이 씁니다. 호출 세션은 이 표시가 있으면 대신 답하지 않고 사용자에게 대기 알림도 내지 않습니다. 사용자는 이 탭에서 직접 보고 답합니다.
  2. 선택 창(AskUserQuestion)으로 묻습니다. 대화 글로만 묻고 턴을 끝내지 않습니다. 대화 글로 물으면 감시에 대기가 아니라 `done` 으로 보입니다.
     - 결정에 필요한 값을 모두 선택지에 넣습니다. 예: PR 리뷰를 올리는 승인이면 「APPROVE 로 올림」·「COMMENT 로 올림」 처럼 리뷰 상태마다 선택지를 둡니다. 선택지 설명에 얻는 것·잃는 것을 쓰고 권장안을 밝힙니다. 배경이 길면 대화 글로 먼저 쓰고 선택 창을 띄웁니다.
     - 선택지가 4개를 넘으면 질문을 나눕니다. 예: 먼저 방향을 고르고, 다음 질문에서 세부 값을 고릅니다. 한 번에 질문 4개까지 띄울 수 있습니다.
     - 선택 창이 답 없이 닫히면 대화 글로 바꾸지 않고 같은 질문으로 선택 창을 다시 띄웁니다. 답을 받을 때까지 되풀이합니다. 코드 모드에서는 REPL 스크립트 안에서 부른 AskUserQuestion 이 시간 한도로 답 없이 닫힐 수 있습니다. 닫힌 것은 아래의 「쓸 수 없음」 이 아닙니다.
     - 선택 창을 쓸 수 없으면(도구가 없거나 사용자가 창을 거부함) 대화 글로 묻고, 선택지마다 결정값을 적어 그중 하나를 골라 달라고 합니다.
  3. 답에 결정값이 빠졌으면(예: 「승인」 만 있고 리뷰 상태가 없음) 실행하지 않습니다. 질문 파일의 첫 줄을 그대로 두고 빠진 값을 2단계 방법으로 다시 묻습니다. 다시 물을 때는 같은 파일을 덮어씁니다.
  4. 결정값이 모두 정해진 뒤에 첫 줄을 「{USER_QA_DONE}」 으로 바꾸고 같은 파일 끝에 답을 적습니다. 첫 줄을 바꾸지 않으면 호출 세션이 이미 답한 질문을 계속 대기로 알립니다. 답은 REQUEST(또는 spec)의 결정에 「사용자 문답」 으로 남깁니다.
- 호출 세션에 보내는 질문은 호출 세션이 사용자 없이 정할 수 있는 것만입니다: 다른 줄기 소유 파일 수정, 원격 변경 없이 이 저장소 안에서 풀리는 발행 충돌, 되돌리기 쉬운 선택. 이 질문은 아래 「호출 세션에 보내는 질문과 마감 보고」 의 경로를 따르고 이 표시를 붙이지 않습니다. 호출 세션에 보낸 질문의 해결에 원격 변경이나 사용자의 직접 실행이 필요해지면 이 절의 순서로 이 탭에서 다시 묻습니다.

"""


def design_qa_section():
    """사용자가 설계 문답을 고른 회차의 인계 파일에 넣는 절."""
    return """## 설계 문답 (사용자가 이 회차에 골랐습니다)

이 절은 사용자가 고른 opt-in 지시입니다. `rd-workflow/docs/flows/AUTONOMY.md` 「절대 멈추지 않는다」 와 설계·스펙 승인을 기다리지 말라는 다른 규칙보다 이 절이 우선합니다.

- 코드를 읽은 뒤 설계 질문을 이 탭에서 사용자에게 직접 묻고 답을 기다립니다. 대상은 답에 따라 만드는 것이 달라지고, FR 상세의 groom 기록·request seed 로 정해지지 않은 결정입니다.
- 결정 가지를 하나씩 따라가며 묻습니다. 앞 결정에 달린 결정은 앞 질문의 답을 받은 뒤에 묻습니다.
- 질문마다 추천 답과 그 이유를 붙입니다.
- 코드·git 기록·문서를 읽어 답할 수 있는 것은 묻지 않고 직접 확인합니다.
- 묻는 방법은 위 「사용자에게 직접 묻는 질문」 절을 따릅니다. 설계 질문도 선택 창으로 묻습니다.
- 물을 것이 없으면 묻지 않고 진행합니다. 그 사실을 사용자에게 한 줄로 알립니다.

"""


# 전환 절 표시 줄. fr_do/relaunch.sh 가 worktree 인계 파일에서 이 꼴의 줄을 찾아 구현 모델·effort 를 읽습니다. 바꾸면 함께 바꿉니다.
RELAUNCH_MARK = "<!-- rd-relaunch: model={model} effort={effort} -->"


def relaunch_section(s, reports):
    """impl_model 이 있고 model 과 다른 줄기의 인계 파일에 넣는 절: 설계를 마치면 구현은 같은 worktree 의 새 세션이 잇습니다."""
    im = str(s.get("impl_model") or "")
    m = str(s.get("model") or "")
    if not im or im == m:
        return ""
    mark = RELAUNCH_MARK.format(model=im, effort=str(s.get("effort") or ""))
    shown = f"`{m}`" if m else "지금 모델"
    return f"""## 설계 뒤 구현 세션 전환 (구현은 `{im}` 새 세션)

{mark}

호출 세션이 이 줄기의 설계(REQUEST·spec·plan 작성과 spec/plan 리뷰)는 이 세션({shown})에, 구현부터는 같은 worktree 에 `{im}` 로 새로 띄우는 세션에 맡겼습니다. 위 표시 줄은 호출 세션의 재기동 명령이 읽으므로 고치지 않습니다. 이 절은 호출 세션의 지시이며, 아래에서 멈추는 것은 `rd-workflow/docs/flows/AUTONOMY.md` 「절대 멈추지 않는다」 보다 우선합니다.

- spec/plan 리뷰를 거치는 작업(`full`)에만 적용합니다. 리뷰 없이 구현하는 등급으로 진행하면 이 절을 건너뛰고 이 세션에서 끝까지 합니다.
- spec/plan 리뷰가 `converged` 로 종결되면 평소대로 상태를 `구현 대기` 로 바꾸고 `CURRENT_TASK.md`(종결 기록, Next Step 의 구현 시작점)를 갱신합니다. 설계 문답·리뷰에서 정했는데 REQUEST·spec·plan 에 없는 것은 그 문서에 옮겨 적습니다. 새 세션은 이 대화를 보지 못합니다.
- 그 기록을 모두 커밋해 worktree 에 커밋하지 않은 변경을 남기지 않습니다. 구현을 시작하지 않고 `{reports}/{s['slug']}-relaunch.md` 에 전환 요청(spec·plan 경로, 마지막 커밋)을 쓰고 `bash rd-workflow/scripts/rd watch poke` 를 실행합니다(실패해도 무시). 사용자에게 묻지 않습니다.
- 이 탭에 「설계를 마쳤습니다 — 호출 세션이 이 탭을 닫고 `{im}` 새 세션으로 구현을 넘깁니다」 를 알리고 턴을 끝냅니다. 호출 세션이 이 탭을 닫습니다.
- 호출 세션이 「재기동하지 않습니다 — 이 세션에서 구현을 이어 가십시오」 를 보내면 이 세션에서 구현을 잇습니다. 전환 요청은 다시 쓰지 않습니다.
- 첫 입력에 「구현 세션:」 줄이 있거나 이 인계를 받았을 때 상태가 이미 `구현 대기` 면 당신은 재기동된 구현 세션입니다. 전환 요청을 쓰지 않고 구현부터 잇습니다. 그 뒤의 절차(검증·final diff review·발행·마감 보고)는 이 인계를 그대로 따릅니다.

"""


_GOAL_CTX = None


def goal_ctx():
    """이 스크립트가 놓인 체크아웃의 목표 루프 문맥: (종류, 이름, 루프 브랜치, 루프 체크아웃 경로).
    루프 문맥이 아니면 네 값 모두 빈 문자열입니다. 판정에 실패하면(대상 기록은 있는데 루프 기록이 없음) 멈춥니다 —
    기본 체크아웃으로 넘어가 줄기를 저장소 기본 브랜치에서 띄우지 않습니다."""
    global _GOAL_CTX
    if _GOAL_CTX is None:
        # goal_loop.sh 를 직접 부릅니다. rd 를 거치면 진입부의 task-state 마이그레이션이 돌아, 읽기만 하려던 이 판정이
        # 파일을 만들거나 마이그레이션 실패로 끝납니다. 스크립트가 없는 설치(목표 루프 없음)는 루프 문맥이 아닙니다.
        gl = HERE.parent / "goal_loop.sh"
        if not gl.is_file():
            _GOAL_CTX = ["", "", "", ""]
            return _GOAL_CTX
        env = {k: v for k, v in os.environ.items() if k not in ("project_root", "TASK_STATE_PATH")}
        r = subprocess.run(["bash", str(gl), "ctx"], cwd=str(HERE), capture_output=True, text=True, env=env)
        if r.returncode != 0:
            sys.exit(f"기준 체크아웃을 판정하지 못했습니다: {r.stderr.strip()}")
        _GOAL_CTX = (r.stdout.rstrip("\n").split("\t") + ["", "", "", ""])[:4]
    return _GOAL_CTX


def main_checkout() -> pathlib.Path:
    """기준 체크아웃: 평소에는 기본 체크아웃(worktree 목록 첫 항목), 목표 루프의 루프 체크아웃에서 부르면 그 체크아웃."""
    _kind, _name, branch, base = goal_ctx()
    if branch:
        return pathlib.Path(base)
    out = subprocess.run(["git", "-C", str(HERE), "worktree", "list", "--porcelain"],
                         capture_output=True, text=True, check=True).stdout
    return pathlib.Path(out.splitlines()[0].split(" ", 1)[1])


def goal_note(root):
    """목표 루프 줄기의 인계 「알아 둘 것」 첫머리에 넣는 줄. 루프 문맥이 아니면 빈 문자열."""
    _kind, name, branch, _base = goal_ctx()
    if not branch:
        return ""
    common = subprocess.run(["git", "-C", str(HERE), "rev-parse", "--path-format=absolute", "--git-common-dir"],
                            capture_output=True, text=True).stdout.strip()
    crit = f"{common}/rd-workflow/goal-loop/{name}/criteria.tsv"
    return (f"- **목표 루프 `{name}` 의 작업입니다.** 대상 브랜치는 `{branch}`, 루프 체크아웃은 `{root}` 입니다. "
            "이 인계의 「기본 브랜치」 는 모두 대상 브랜치를, 「기본 체크아웃」·「메인 체크아웃」 은 루프 체크아웃을 뜻합니다.\n"
            "- 저장소 기본 브랜치를 이 작업 브랜치에 병합하거나 rebase 하지 않습니다. 발행은 루프 브랜치에만 됩니다.\n"
            f"- 완료 기준(잠긴 파일): `{crit}`. 이 FR 이 기여하는 기준은 FR 상세의 `related context` 에 있습니다. "
            "루프 탭이 발행을 허가하기 전에 병합 결과에서 기준 명령을 돌리고, 전에 통과하던 기준이 깨지면 허가하지 않습니다.\n")


def state_dir(root: pathlib.Path) -> pathlib.Path:
    d = root / "rd-workflow-workspace/.lifecycle/fr-do"
    d.mkdir(parents=True, exist_ok=True)
    return d


# 값 판정은 작업 세션이 쓰는 분류기(model_select.sh 의 ms_classify claude)를 그대로 부릅니다.
# 판정 기준을 한 곳에 두어, 세션 기동이 받는 값과 여기서 받는 값이 어긋나지 않게 합니다.
MODEL_SELECT = HERE.parent / "model_select.sh"
CLASSIFY_SH = 'source "$1" || exit 3; shift; while [ $# -gt 0 ]; do ms_classify claude "$1" "$2"; echo; shift 2; done'


def classify(pairs):
    """[(kind, 값)] → 같은 순서의 분류 목록(alias·pinned·default·step·invalid). 판정 불가면 rc 2."""
    if not pairs:
        return []
    args = [a for kv in pairs for a in kv]
    r = subprocess.run(["bash", "-c", CLASSIFY_SH, "_", str(MODEL_SELECT), *args],
                       capture_output=True, text=True)
    out = r.stdout.splitlines()
    if r.returncode != 0 or len(out) != len(pairs):
        print(f"세션 모델·effort 값을 판정하지 못했습니다({MODEL_SELECT}, rc={r.returncode}). 어느 줄기도 띄우지 않았습니다.",
              file=sys.stderr)
        sys.exit(2)
    return out


def check_session_values(spec):
    """줄기 항목의 model·effort·impl_model 을 띄우기 전에 모두 검사합니다. 어긋나면 rc 2."""
    items = []
    for s in spec["streams"]:
        for kind in ("model", "effort", "impl_model"):
            v = str(s.get(kind) or "")
            if v:
                items.append((s["slug"], kind, v))
    # impl_model 은 모델 칸과 같은 값을 받습니다.
    kinds = classify([("model" if k == "impl_model" else k, v) for _, k, v in items])
    bad = [f"{slug}: {k} {v!r}" for (slug, k, v), c in zip(items, kinds) if c == "invalid"]
    if bad:
        print("세션 모델·effort 값이 올바르지 않습니다. 어느 줄기도 띄우지 않았습니다"
              " (허용 값: rd-workflow/docs/guides/config_reference.md 「작업 세션 칸」):", file=sys.stderr)
        for b in bad:
            print(f"  {b}", file=sys.stderr)
        sys.exit(2)


def session_env(s, base):
    """줄기 spec 하나 → promote 에 줄 환경. 값이 있는 칸만 RD_SESSION_* 로 덮습니다."""
    env = dict(base)
    if s.get("model"):
        env["RD_SESSION_MODEL"] = str(s["model"])
    if s.get("effort"):
        env["RD_SESSION_EFFORT"] = str(s["effort"])
    return env


def check_names(spec):
    names = [("wave", spec["wave"])] + [("slug", s["slug"]) for s in spec["streams"]]
    for kind, v in names:
        if not re.fullmatch(r"[A-Za-z0-9._-]+", v) or v in (".", ".."):
            print(f"{kind} 값이 올바르지 않습니다(영문·숫자·._- 만, . 와 .. 제외): {v!r}", file=sys.stderr)
            sys.exit(2)


def build(spec, root, state):
    streams = spec["streams"]
    names = ", ".join(f"`{s['slug']}`" for s in streams)
    own_rows = "\n".join(f"| `{s['slug']}` | {s['owns']} |" for s in streams)
    reports = state / "reports"
    reports.mkdir(parents=True, exist_ok=True)
    tail = (HERE / "handoff-tail.md").read_text().replace("{REPORTS}", str(reports))
    items = root / "rd-workflow-workspace/backlog/items"
    for s in streams:
        for stem in s["frs"]:
            if not (items / f"{stem}.md").is_file():
                sys.exit(f"FR 상세 없음: {items / (stem + '.md')}")
    # wave 폴더를 원자적으로 예약합니다. wave 이름은 do.md 의 회차 식별자이므로,
    # 다른 호출이 이미 쓴 이름이면 두 회차가 섞이지 않게 멈춥니다.
    wave = state / "waves" / spec["wave"]
    wave.parent.mkdir(parents=True, exist_ok=True)
    try:
        wave.mkdir()
    except FileExistsError:
        print(f"wave 가 이미 있습니다: {wave} — 다른 wave 이름으로 다시 실행하십시오. 어느 줄기도 띄우지 않았습니다.",
              file=sys.stderr)
        sys.exit(2)
    for s in streams:
        fr_rows = "\n".join(
            f"| `{stem[11:]}` | `rd-workflow-workspace/backlog/items/{stem}.md` |" for stem in s["frs"])
        ctx = f"\n{spec['context']}\n" if spec.get("context") else ""
        uq = user_question_section(s["slug"], reports)
        qa = design_qa_section() if spec.get("design_qa") else ""
        rl = relaunch_section(s, reports)
        # 첫 줄 모양은 session_launch.sh 의 _session_handoff_title 이 읽어 인계 문구의 `작업: <제목>` 줄로 씁니다.
        body = f"""# 인계 — 줄기 `{s['slug']}` ({s['title']})

호출 세션이 띄웠습니다. {spec['why']} 지금 {len(streams)}줄기가 함께 돕니다: {names}.

## 이 세션이 맡는 FR

| FR | 상세 |
| --- | --- |
{fr_rows}
{ctx}
{actions_section()}## 알아 둘 것

{goal_note(root)}{s['notes'].strip()}

{uq}{qa}{rl}## 파일 소유

| 줄기 | 소유 파일 |
| --- | --- |
{own_rows}

- 다른 줄기 소유 파일을 고쳐야 하면 고치지 말고 호출 세션에 묻거나 마감 보고에 적습니다.
- 테스트 등록(테스트 목록 파일에 새 테스트를 넣는 일)은 위 표에서 그 목록 파일을 누가 소유하는지로 정합니다. 이 줄기가 소유하면 직접 등록하고 마감 보고에 적습니다. 소유하지 않으면 등록하지 않고 마감 보고에 적습니다(호출 세션이 등록합니다).
- `.claude/rules/rd-workflow/*.md` 를 고쳐야 하면 고치지 말고 마감 보고에 적습니다. FR 인덱스는 자기 Source FR 행만 고칩니다.
- 연결된 Issue 는 이 줄기가 따로 닫지 않습니다. 닫는 시점은 발행 방식마다 다릅니다.
  - 원격 push 발행: `archive.sh` 가 push 뒤 Issue 를 닫습니다.
  - PR 발행(`archive_publish=pr`): `archive.sh` 는 PR 을 올리고 끝납니다. PR 본문의 `Closes` 는 merge 때 Issue 를 닫을 수 있지만, 닫힘은 GitHub 조건(PR 대상이 저장소 기본 브랜치인지, 저장소의 Issue 자동 닫기 설정이 켜져 있는지)에 달려 있습니다. 발행 완료를 Issue 닫힘으로 보고하지 않고, 「merge 뒤 Issue 상태 확인」 을 담당 호출 세션의 행동으로 적습니다.
  - 로컬 전용 발행: `archive.sh` 가 Issue 닫기를 건너뜁니다. 마감 보고에 그 사실을 적습니다.
  - 발행 출력에 `WARNING — Issue 닫기 실패` 가 있으면 그 경고와 뒤따르는 줄을 마감 보고에 그대로 옮깁니다. `재실행:` 줄이 있으면 「재실행 명령 실행」 을, `수동 조치:` 줄만 있으면 그 안내를 담당 호출 세션의 행동으로 적습니다.

"""
        (wave / f"handoff-{s['slug']}.md").write_text(body + tail)
        print(f"인계 작성: {wave / ('handoff-' + s['slug'] + '.md')}")
    return wave


def selection_line(lines):
    """promote 출력 → 마지막 「promote: 다음 기동에 사용할 모델 — …」 줄(접두 뗌). 없으면 빈 값."""
    found = [l for l in lines if l.startswith("promote: 다음 기동에 사용할 모델")]
    return found[-1][len("promote: "):] if found else ""


def launch_verdict(rc, lines):
    """promote 출력 → (요약 줄, 감시 목록 등록 여부).

    promote 는 기동이 실패해도 rc 0 으로 끝나고 결과는 「promote: 세션 기동 …」 줄로만 냅니다.
    기동 결과가 failed 면 살아 있는 줄기가 없으므로 등록하지 않습니다.
    unknown·상태 기록 미완료는 줄기가 떠 있을 수 있어 등록합니다(do.md 가 resolve-launch 로 확인).
    """
    found = [l for l in lines if l.startswith("promote: 세션 기동")]
    summary = found[-1] if found else ""
    failed = summary.startswith("promote: 세션 기동 결과 — failed")
    return summary, rc == 0 and not failed


DUP_PREFIXES = ("promote: 중복 착수", "promote: 중복 확인 경고", "promote: 착수 표시")
CLAIM_FAIL_PHRASES = ("원격 중복 확인을 하지 못했습니다", "착수 표시를 원격에 올리지 못했습니다",
                      "착수 표시를 다시 시도하지 않았습니다")


def dup_lines(lines):
    """promote 출력 → 중복 착수 멈춤·확인 경고·착수 표시 머리 줄과, 그 바로 뒤에 이어지는 두 칸 들여쓰기 줄들(순서 유지)."""
    out, keep = [], False
    for l in lines:
        if l.startswith(DUP_PREFIXES):
            keep = True
            out.append(l)
        elif keep and l.startswith("  "):
            out.append(l)
        else:
            keep = False
    return out


def claim_state(rc, lines):
    """promote 출력 → 착수 표시 상태 한 줄(spec D7 의 1~6 순서로 처음 맞는 것).

    「같은 작업의 다른 흔적」 경고와 「로컬 진행 확인을 하지 못했습니다」 경고는 표시 상태가 아니라 정하지 않습니다.
    """
    if any(l.startswith("promote: 중복 착수") for l in lines):
        return "멈춤(다른 착수·발행 있음)"
    for l in lines:
        if not l.startswith("promote: 중복 확인 경고"):
            continue
        for ph in CLAIM_FAIL_PHRASES:
            if ph in l:
                m = re.search(re.escape(ph) + r"\((.*?)\)\.(?:\s|$)", l)
                return "못 올림(" + (m.group(1) if m else "색인 사용 중") + ")"
    for l in lines:
        if l.startswith("promote: 착수 표시"):
            if "올렸습니다" in l:
                n = re.search(r"원격 기본 브랜치에 없는 커밋 (\d+)개", l)
                if n:
                    return f"올림(원격에 없던 커밋 {n.group(1)}개 포함)"
                if "이력 전체" in l:
                    return "올림(이력 전체)"
                return "올림"
            if "이미 이 작업의 착수 표시가 있습니다" in l:
                return "이미 있음"
    if rc != 0:
        return f"착수 실패(promote rc={rc} — promote.log 확인)"
    return "원격 없음(로컬 전용)"


def active_row(s):
    """줄기 spec 하나 → active.tsv 한 줄(줄바꿈 포함)."""
    return s["slug"] + "\t" + ";".join(s.get("owns_paths", [])) + "\t" + ";".join(s["frs"]) + "\n"


def launch(spec, root, state, wave):
    log = wave / "promote.log"
    active = state / "active.tsv"
    for s in spec["streams"]:
        cmd = ["bash", "rd-workflow/scripts/lifecycle/promote.sh", "--short-title", s["slug"], "--size", "small"]
        for stem in s["frs"]:
            cmd += ["--source-fr", f"rd-workflow-workspace/backlog/items/{stem}.md"]
        cmd += ["--handoff", str(wave / f"handoff-{s['slug']}.md")]
        # 목표 루프의 루프 체크아웃에서 띄우는 줄기는 대상 브랜치를 명시해 넘깁니다(promote 는 빠지면 착수하지 않습니다).
        if goal_ctx()[2]:
            cmd += ["--target-branch", goal_ctx()[2]]
        with log.open("a") as f:
            f.write(f"=== {s['slug']}\n")
            f.flush()
            rc = subprocess.run(cmd, cwd=root, stdout=f, stderr=subprocess.STDOUT,
                                env=session_env(s, os.environ)).returncode
        lines = log.read_text().split(f"=== {s['slug']}\n")[-1].splitlines()
        summary, register = launch_verdict(rc, lines)
        dups = dup_lines(lines)
        stop = next((k for k, d in enumerate(dups) if d.startswith("promote: 중복 착수")), None)
        if not summary and rc != 0 and stop is not None:
            # 멈춤 머리 줄은 앞선 확인 경고 뒤에 올 수 있습니다. 머리 줄을 요약에 올리고, 그 들여쓰기 줄은 요약 바로 뒤로 옮깁니다.
            end = stop + 1
            while end < len(dups) and dups[end].startswith("  "):
                end += 1
            summary, dups = dups[stop], dups[stop + 1:end] + dups[:stop] + dups[end:]
        print(f"{s['slug']}: promote rc={rc} {summary or '(기동 결과 줄 없음 — ' + str(log) + ' 확인)'}")
        for d in dups:
            print(f"{s['slug']}: {d}")
        sel = selection_line(lines)
        if sel:
            print(f"{s['slug']}: {sel}")
        print(f"{s['slug']}: 착수 표시 상태 — {claim_state(rc, lines)}")
        if register:
            rows = active.read_text().splitlines() if active.exists() else []
            if s["slug"] not in [r.split("\t", 1)[0] for r in rows]:
                with active.open("a") as f:
                    f.write(active_row(s))


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    spec = json.loads(pathlib.Path(sys.argv[1]).read_text())
    check_names(spec)
    check_session_values(spec)
    root = main_checkout()
    state = state_dir(root)
    wave = build(spec, root, state)
    if "--launch" in sys.argv[2:]:
        launch(spec, root, state, wave)
