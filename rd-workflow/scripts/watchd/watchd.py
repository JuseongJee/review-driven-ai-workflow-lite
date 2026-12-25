#!/usr/bin/env python3
# watchd.py — 줄기 감시 공유 데몬과 클라이언트 (파일 하나, python3 표준 라이브러리만).
#
# 사용법: python3 -I watchd.py <register|unregister|poke|status|stop|daemon> [옵션]
#   register [--launcher] [--channel <이름>] [--address <값>] [--herdr-pane <ID>] [--hc-terminal <주소>]
#       이 저장소와 이 세션을 데몬에 등록합니다. 줄기 판정·herdr pane·herdr app 터미널 판정은 호출하는 래퍼(rd watch)가 먼저 합니다.
#       종료 코드: 0 등록됨 / 4 쓸 통로 없음 / 5 데몬을 띄우거나 접속하지 못함 / 6 이 저장소에 scan.sh 없음 / 7 수신 설정 없음
#   unregister [--id <id>]   이 저장소에서 받는 세션을 뺍니다.
#   poke                     등록된 저장소가 있을 때만 데몬을 깨워 이 저장소를 바로 훑게 합니다.
#   status                   데몬·저장소·받는 세션 상태. 데몬이 없으면 종료 코드 1 (데몬을 띄우지 않습니다).
#   stop                     데몬을 끝냅니다.
#   daemon                   (내부) 데몬 본체.
#
# 데몬 홈: ${RD_WATCHD_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}/rd-watchd}  (sock, lock, registry.json, daemon.log)
# 환경 변수(시험용): RD_WATCHD_HOME, RD_WATCHD_INTERVAL(기본 30초), RD_WATCHD_IDLE_EXIT(기본 600초), RD_WATCHD_DISABLE,
#   RD_WATCHD_MANAGED_DIR, RD_WATCHD_MANAGED_PREFS_DIR (관리 설정 폴더 위치를 바꿈).
# 데몬은 사건 줄을 파일로 보관하지 않습니다. 전달하지 못한 사건은 저장소 상태에 남습니다(scan.sh 의 임시 자리).

import fcntl
import glob
import json
import os
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import threading
import time

PROTO = 1
SCRIPT = os.path.abspath(__file__)
CHANNELS = ("claude-socket", "herdr-prompt", "hc-prompt")
SOCK_PATH_MAX = 100
def _scan_timeout():
    v = os.environ.get("RD_WATCHD_SCAN_TIMEOUT", "")
    return int(v) if v.isdigit() and int(v) > 0 else 60


SCAN_TIMEOUT = _scan_timeout()
HEADER_TAIL = ("처리 절차는 rd-workflow/docs/flows/PUBLISH.md 「호출 세션의 몫」, "
               "/fr do 줄기는 fr/do.md 「감시 이벤트 처리」")
INELIGIBLE_AFTER_START = "관리 설정이 세션 시작 뒤에 바뀌었습니다 — 세션을 다시 시작하면 다시 등록됩니다"
MSG_NO_ACCEPT = ('감시: 이 세션은 공유 데몬의 알림을 받도록 설정돼 있지 않습니다 — ~/.claude/settings.json 에 '
                 '"crossSessionInbound": "accept" 를 넣고 bash rd-workflow/scripts/rd watch register 를 다시 실행하십시오. '
                 '그때까지는 bash rd-workflow/scripts/rd publish watch 를 백그라운드로 실행하십시오')


def home_dir():
    h = os.environ.get("RD_WATCHD_HOME")
    if h:
        return h
    base = os.environ.get("XDG_STATE_HOME") or os.path.join(os.path.expanduser("~"), ".local", "state")
    return os.path.join(base, "rd-watchd")


def sock_path(home):
    return os.path.join(home, "sock")


def check_home(home):
    """기존 데몬 홈을 만들지 않고 검사합니다. (상태, 사유) — 상태는 missing | ok | bad."""
    try:
        st = os.lstat(home)
    except FileNotFoundError:
        return "missing", ""
    except OSError as e:
        return "bad", "데몬 홈을 읽을 수 없습니다 (%s)" % e
    if not stat.S_ISDIR(st.st_mode):
        return "bad", "데몬 홈이 폴더가 아닙니다 (%s)" % home
    if st.st_uid != os.getuid():
        return "bad", "데몬 홈의 소유자가 다릅니다 (%s)" % home
    if st.st_mode & 0o077:
        return "bad", "데몬 홈 권한이 열려 있습니다 — 0700 이어야 합니다 (%s)" % home
    return "ok", ""


def ensure_home(home):
    """데몬 홈이 내 소유이고 0700 인지 확인하고 없으면 만듭니다. (ok, 사유)"""
    state, reason = check_home(home)
    if state == "missing":
        try:
            os.makedirs(home, mode=0o700, exist_ok=True)
            os.chmod(home, 0o700)
            return True, ""
        except OSError as e:
            return False, "데몬 홈을 만들 수 없습니다 (%s)" % e
    return state == "ok", reason


def log(msg):
    sys.stdout.write("%s %s\n" % (time.strftime("%Y-%m-%d %H:%M:%S"), msg))
    sys.stdout.flush()


# ---------------------------------------------------------------- 수신 자격 (D6·D8)

def read_json_obj(path):
    """(객체|None, 오류). 파일이 없으면 (None, None)."""
    try:
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f)
    except FileNotFoundError:
        return None, None
    except (OSError, ValueError) as e:
        return None, "읽을 수 없습니다 (%s: %s)" % (path, e)
    if not isinstance(data, dict):
        return None, "JSON 객체가 아닙니다 (%s)" % path
    return data, None


def managed_dir():
    d = os.environ.get("RD_WATCHD_MANAGED_DIR")
    if d:
        return d
    if sys.platform == "darwin":
        return "/Library/Application Support/ClaudeCode"
    return "/etc/claude-code"


def managed_prefs_dir():
    d = os.environ.get("RD_WATCHD_MANAGED_PREFS_DIR")
    if d:
        return d
    return "/Library/Managed Preferences" if sys.platform == "darwin" else None


def default_config_dir():
    return os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(os.path.expanduser("~"), ".claude")


def system_managed_mtimes(mdir):
    """시스템 관리 설정 쪽에서 수정 시각을 볼 경로들의 mtime. 폴더가 없으면 상위 폴더."""
    paths = []
    if os.path.isdir(mdir):
        paths.append(mdir)
        for p in (os.path.join(mdir, "managed-settings.json"), os.path.join(mdir, "managed-settings.d")):
            if os.path.exists(p):
                paths.append(p)
        paths.extend(sorted(glob.glob(os.path.join(mdir, "managed-settings.d", "*"))))
    else:
        paths.append(os.path.dirname(os.path.normpath(mdir)))
    out = []
    for p in paths:
        try:
            out.append(os.stat(p).st_mtime)
        except OSError:
            pass
    return out


def managed_absent_since(mdir, start):
    """관리 설정 폴더가 지금 없고 상위 폴더가 start 뒤에 바뀌지 않았으면 참.
    상위 폴더의 항목이 start 뒤로 바뀌지 않았으므로 start 때도 폴더가 없었다는 증거입니다."""
    if os.path.isdir(mdir):
        return False
    try:
        return int(os.stat(os.path.dirname(os.path.normpath(mdir))).st_mtime) <= int(start)
    except OSError:
        return False


def eligibility(repo, rec):
    """claude-socket 세션이 지금 받을 자격이 있는지 파일로 판정합니다. (참거짓, 사유)"""
    if rec.get("channel") == "hc-prompt":
        st = hc_state(rec.get("address") or "")
        if st == "silent":
            return False, "터미널이 AI 상태를 알리지 않습니다 — 확인 창이 떠 있거나 AI 가 끝났습니다"
        return st == "ready", "" if st == "ready" else "터미널 상태를 조회하지 못했습니다 (hc get)"
    if rec.get("channel") != "claude-socket":
        return True, ""
    cfg = rec.get("config_dir") or default_config_dir()
    user, err = read_json_obj(os.path.join(cfg, "settings.json"))
    if err:
        return False, "사용자 설정 " + err
    if not user or user.get("crossSessionInbound") != "accept":
        return False, '사용자 설정에 "crossSessionInbound": "accept" 가 없습니다'
    for name in ("settings.json", "settings.local.json"):
        p = os.path.join(repo, ".claude", name)
        obj, err = read_json_obj(p)
        if err:
            return False, "저장소 설정 " + err
        if obj and "crossSessionInbound" in obj and obj["crossSessionInbound"] != "accept":
            return False, "저장소 설정이 crossSessionInbound 를 다른 값으로 정합니다 (%s)" % p
    mdir = managed_dir()
    sources = [os.path.join(mdir, "managed-settings.json")]
    sources += sorted(glob.glob(os.path.join(mdir, "managed-settings.d", "*.json")))
    sources.append(os.path.join(cfg, "remote-settings.json"))
    for p in sources:
        obj, err = read_json_obj(p)
        if err:
            return False, "관리 설정 " + err
        if obj and ("crossSessionInbound" in obj or "policyHelper" in obj):
            return False, "관리 설정이 crossSessionInbound 나 policyHelper 를 정합니다 (%s)" % p
    prefs = managed_prefs_dir()
    if prefs and os.path.isdir(prefs):
        hits = glob.glob(os.path.join(prefs, "com.anthropic.claudecode*"))
        hits += glob.glob(os.path.join(prefs, "*", "com.anthropic.claudecode*"))
        if hits:
            return False, "관리 프로파일이 있습니다 (%s)" % hits[0]
    start = rec.get("claude_start")
    # 등록 때 「세션 시작 때 관리 설정 폴더가 없었음」 을 확인했고 지금도 없으면, 세션이 읽은 관리 설정도
    # 지금 있는 관리 설정도 없습니다. 이때는 다른 프로그램도 고치는 상위 폴더의 수정 시각을 보지 않습니다.
    if start is not None and not (rec.get("managed_absent_at_start") and not os.path.isdir(mdir)):
        for mt in system_managed_mtimes(mdir):
            if int(mt) > int(start):
                return False, INELIGIBLE_AFTER_START
    return True, ""


def alive_check(rec):
    ch = rec.get("channel")
    addr = rec.get("address") or ""
    if ch == "claude-socket":
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(2)
        try:
            s.connect(addr)
            return True
        except OSError:
            return False
        finally:
            s.close()
    if ch == "herdr-prompt":
        try:
            r = subprocess.run(["herdr", "agent", "get", addr], stdin=subprocess.DEVNULL,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
            return r.returncode == 0
        except (OSError, subprocess.SubprocessError):
            return False
    if ch == "hc-prompt":
        # 상태가 비었거나 조회에 실패한 것은 끝난 증거가 아닙니다. 등록은 두고 eligibility 가 전달만 미룹니다.
        return hc_state(addr) != "gone"
    return False


def hc_state(addr):
    """herdr app 터미널의 상태: gone(끝났거나 없음) | ready(AI 가 상태를 알림) | silent(상태 없음) | error(조회 실패).
    silent 는 신뢰·훅 확인 창이 떠 있거나 AI 가 끝나고 셸로 돌아온 터미널입니다. 셸에 보내면 사건 글이 명령으로 실행되므로 보내지 않습니다."""
    try:
        r = subprocess.run(["hc", "get", addr, "--json"], stdin=subprocess.DEVNULL, env=hc_env(),
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=10)
        # 오류 응답({"error":{"kind":…}})은 stderr 로 옵니다.
        t = json.loads((r.stdout.strip() or r.stderr).decode("utf-8"))
        if t.get("state") == "finished" or (t.get("error") or {}).get("kind") == "not_found":
            return "gone"
        if r.returncode != 0 or t.get("state") != "live":
            return "error"
        return "ready" if t.get("status") else "silent"
    except (OSError, subprocess.SubprocessError, ValueError, AttributeError):
        return "error"


# ---------------------------------------------------------------- 통로 (D6)

def hc_env():
    """hc 를 부를 환경. 데몬을 띄운 세션의 HC_TERMINAL_ID 가 남아 있으면 hc 가 그 세션이 보낸 글로 보고 글을 태그로 감쌉니다."""
    return {k: v for k, v in os.environ.items() if k != "HC_TERMINAL_ID"}


def send_claude_socket(addr, text):
    payload = json.dumps({"type": "user", "message": {"role": "user", "content": text}}, ensure_ascii=False) + "\n"
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(5)
    try:
        s.connect(addr)
        # 받는 쪽이 이미 연결을 닫았으면(쓰기 전에 닫음) 전달 실패로 본다.
        s.settimeout(0.1)
        try:
            if s.recv(1) == b"":
                raise OSError("상대가 연결을 닫았습니다")
        except socket.timeout:
            pass
        s.settimeout(5)
        s.sendall(payload.encode("utf-8"))
        s.shutdown(socket.SHUT_WR)
        s.settimeout(0.3)
        try:
            s.recv(4096)
        except socket.timeout:
            pass
    finally:
        s.close()


def send_herdr_prompt(addr, text):
    one = " ; ".join(x for x in text.split("\n") if x)
    r = subprocess.run(["herdr", "agent", "prompt", addr, one], stdin=subprocess.DEVNULL,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
    if r.returncode != 0:
        raise OSError("herdr agent prompt 종료 코드 %d" % r.returncode)


def send_hc_prompt(addr, text):
    """herdr app 터미널에 한 줄로 보냅니다. 승인·질문 창이 떠 있으면 hc 가 거부하고, 사람이 치던 글이 있으면 hc 가 기다립니다.
    기다리는 중에 시간 상한으로 끊으면 그 글은 나중에도 들어가지 않으므로, 실패로 보고 다음에 다시 보내도 두 번 들어가지 않습니다."""
    one = " ; ".join(x for x in text.split("\n") if x)
    r = subprocess.run(["hc", "send", "--json", "--", addr, one], stdin=subprocess.DEVNULL, env=hc_env(),
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
    if r.returncode != 0:
        raise OSError("hc send 종료 코드 %d" % r.returncode)


CHANNEL_SEND = {"claude-socket": send_claude_socket, "herdr-prompt": send_herdr_prompt, "hc-prompt": send_hc_prompt}


# ---------------------------------------------------------------- 데몬

class Daemon:
    def __init__(self, home):
        self.home = home
        self.mu = threading.RLock()
        self.repos = {}      # repo -> {"recipients": [...]}
        self.stats = {}      # repo -> 마지막 훑기·전달 기록 (메모리만)
        self.running = {}
        self.pending = {}
        self.poked = {}      # repo -> 훑는 동안 명시적 찌르기가 들어왔는지(주기 예약과 구분)
        self.last_eval = {}  # repo -> {id: (살아 있음, 자격, 사유)} 마지막 판정
        self.children = set()
        self.stop = threading.Event()
        self.started = time.time()
        self.interval = float(os.environ.get("RD_WATCHD_INTERVAL") or 30)
        self.idle_exit = float(os.environ.get("RD_WATCHD_IDLE_EXIT") or 600)
        self.empty_since = time.time()

    # -- 등록 목록
    def load(self):
        try:
            with open(os.path.join(self.home, "registry.json"), "r", encoding="utf-8") as f:
                data = json.load(f)
            repos = data.get("repos", {})
            if isinstance(repos, dict):
                self.repos = repos
        except FileNotFoundError:
            pass
        except (OSError, ValueError) as e:
            log("registry.json 을 읽지 못했습니다: %s" % e)

    def save(self):
        with self.mu:
            fd, tmp = tempfile.mkstemp(prefix="registry.", dir=self.home)
            try:
                with os.fdopen(fd, "w", encoding="utf-8") as f:
                    json.dump({"repos": self.repos}, f, ensure_ascii=False)
                os.chmod(tmp, 0o600)
                os.replace(tmp, os.path.join(self.home, "registry.json"))
            except OSError as e:
                log("registry.json 을 쓰지 못했습니다: %s" % e)
                try:
                    os.unlink(tmp)
                except OSError:
                    pass

    def stat_of(self, repo):
        return self.stats.setdefault(repo, {"scan_ts": None, "scan_rc": None, "deliver_ts": None,
                                            "deliver_ok": None, "fail": 0, "idle3": 0})

    # -- 받는 세션 판정
    def evaluate(self, repo, drop):
        with self.mu:
            recs = [dict(r) for r in self.repos.get(repo, {}).get("recipients", [])]
        out = []
        dead = []
        for r in recs:
            if not alive_check(r):
                dead.append((r["id"], r.get("registered_at")))
                out.append((r, False, False, ""))
                continue
            ok, reason = eligibility(repo, r)
            out.append((r, True, ok, reason))
        with self.mu:
            # status 는 생존 확인을 다시 하지 않고 이 결과를 보입니다(느린 확인이 응답을 막지 않게 함).
            self.last_eval[repo] = {r["id"]: (alive, ok, reason) for (r, alive, ok, reason) in out}
        if drop and dead:
            with self.mu:
                ent = self.repos.get(repo)
                if ent:
                    keep = []
                    for r in ent["recipients"]:
                        if (r["id"], r.get("registered_at")) in dead:
                            log("생존 확인 실패로 세션을 뺍니다: %s %s" % (repo, r["id"]))
                            continue
                        keep.append(r)
                    ent["recipients"] = keep
                    if not keep:
                        del self.repos[repo]
                    self.save()
        return out

    @staticmethod
    def choose(evals):
        cands = [r for (r, alive, ok, _) in evals if alive and ok]
        if not cands:
            return None
        launchers = [r for r in cands if r.get("launcher")]
        pool = launchers or cands
        return max(pool, key=lambda r: r.get("registered_at") or 0)

    # -- 훑기 한 바퀴 (D3)
    def run_cmd(self, argv, repo, timeout):
        # 데몬은 처음 띄운 저장소의 환경을 물려받으므로, 저장소를 가리키는 project_root 는 그 저장소로 덮어씁니다.
        env = dict(os.environ)
        env["project_root"] = repo
        p = subprocess.Popen(argv, cwd=repo, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                             stderr=subprocess.PIPE, start_new_session=True)
        with self.mu:
            self.children.add(p)
        try:
            try:
                out, err = p.communicate(timeout=timeout)
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(p.pid, signal.SIGKILL)
                except OSError:
                    pass
                p.communicate()
                return None, "", "시한 %d초 초과" % timeout
            return p.returncode, out.decode("utf-8", "replace"), err.decode("utf-8", "replace")
        finally:
            with self.mu:
                self.children.discard(p)

    def run_repo(self, repo):
        st = self.stat_of(repo)
        evals = self.evaluate(repo, True)
        if self.choose(evals) is None:
            return
        scan = os.path.join(repo, "rd-workflow", "scripts", "watchd", "scan.sh")
        fd, gen_out = tempfile.mkstemp(prefix="gen.", dir=self.home)
        os.close(fd)
        try:
            rc, out, err = self.run_cmd(["bash", scan, "--gen-out", gen_out], repo, SCAN_TIMEOUT)
            st["scan_ts"] = time.time()
            st["scan_rc"] = rc
            try:
                with open(gen_out, "r", encoding="utf-8") as f:
                    gen = f.read().strip()
            except OSError:
                gen = ""
        finally:
            try:
                os.unlink(gen_out)
            except OSError:
                pass
        if rc != 3:
            # 빈 훑기 두 번은 이어져야 합니다. 실패·사건 있음은 연속을 끊습니다.
            st["idle3"] = 0
        if rc not in (0, 3, 4):
            log("훑기 실패 %s rc=%s %s" % (repo, rc, err.strip()[:300]))
            return
        if not gen:
            log("훑기가 세대를 남기지 않았습니다 %s rc=%s" % (repo, rc))
            return
        lines = [x for x in out.split("\n") if x.strip()]
        # 훑기가 끝난 뒤 받을 자격이 있는 세션이 지금도 있는지 다시 본다.
        target = self.choose(self.evaluate(repo, True))
        if target is None:
            return
        if lines:
            text = "[rd-watch] %s 감시 사건 %d건 — %s\n%s" % (repo, len(lines), HEADER_TAIL, "\n".join(lines))
            st["deliver_ts"] = time.time()
            if not self.deliver(repo, target, text):
                st["deliver_ok"] = False
                st["fail"] += 1
                return
            st["deliver_ok"] = True
            st["fail"] = 0
        crc, _, cerr = self.run_cmd(["bash", scan, "--commit", gen], repo, SCAN_TIMEOUT)
        if crc != 0:
            log("commit 실패 %s rc=%s %s" % (repo, crc, cerr.strip()[:300]))
        elif rc != 4:
            beat = os.path.join(repo, "rd-workflow", "scripts", "lifecycle", "publish_queue.sh")
            brc, _, berr = self.run_cmd(["bash", beat, "_beat", "watchd"], repo, 30)
            if brc != 0:
                log("생존 표시 실패 %s rc=%s %s" % (repo, brc, berr.strip()[:200]))
        if rc == 3:
            st["idle3"] += 1
            if st["idle3"] >= 2:
                with self.mu:
                    # 그사이 들어온 찌르기가 있으면 빼지 않습니다. 찌르기를 버리면 그 사건이 전달되지 않습니다.
                    if self.poked.get(repo):
                        st["idle3"] = 0
                    elif repo in self.repos:
                        del self.repos[repo]
                        self.save()
                        log("남은 일이 없어 저장소를 목록에서 뺍니다: %s" % repo)
        else:
            st["idle3"] = 0

    def deliver(self, repo, rec, text):
        ok, reason = eligibility(repo, rec)
        if not ok:
            log("전달 직전 자격 없음 %s %s: %s" % (repo, rec["id"], reason))
            return False
        try:
            CHANNEL_SEND[rec["channel"]](rec["address"], text)
            return True
        except (OSError, subprocess.SubprocessError) as e:
            log("전달 실패 %s %s (%s): %s" % (repo, rec["id"], rec["channel"], e))
            return False

    def trigger(self, repo, explicit=False):
        with self.mu:
            if repo not in self.repos:
                return
            if self.running.get(repo):
                self.pending[repo] = True
                if explicit:
                    self.poked[repo] = True
                return
            self.running[repo] = True
            self.pending[repo] = False
        threading.Thread(target=self.worker, args=(repo,), daemon=True).start()

    def worker(self, repo):
        while True:
            with self.mu:
                # 이번 훑기가 그 찌르기 뒤의 상태를 봅니다.
                self.poked[repo] = False
            try:
                self.run_repo(repo)
            except Exception as e:  # 한 저장소의 오류가 데몬을 끝내지 않게 한다
                log("훑기 중 예외 %s: %r" % (repo, e))
            with self.mu:
                if self.pending.get(repo) and repo in self.repos:
                    self.pending[repo] = False
                    continue
                self.running[repo] = False
                return

    # -- 제어 소켓
    def handle(self, c):
        try:
            c.settimeout(5)
            buf = b""
            while b"\n" not in buf and len(buf) < (1 << 20):
                d = c.recv(65536)
                if not d:
                    break
                buf += d
            try:
                req = json.loads(buf.decode("utf-8"))
                if not isinstance(req, dict):
                    raise ValueError("객체가 아닙니다")
                resp = self.dispatch(req)
            except (ValueError, KeyError, TypeError) as e:
                resp = {"ok": False, "error": "요청이 올바르지 않습니다: %s" % e}
            c.sendall((json.dumps(resp, ensure_ascii=False) + "\n").encode("utf-8"))
        except OSError:
            pass
        finally:
            c.close()
        if self.stop.is_set():
            return

    def dispatch(self, req):
        op = req.get("op")
        if op == "register":
            repo = req["repo"]
            rec = dict(req["recipient"])
            if rec.get("channel") not in CHANNELS or not rec.get("id") or not rec.get("address"):
                return {"ok": False, "error": "recipient 가 올바르지 않습니다"}
            rec["registered_at"] = time.time()
            rec["launcher"] = bool(rec.get("launcher"))
            with self.mu:
                ent = self.repos.setdefault(repo, {"recipients": []})
                for i, old in enumerate(ent["recipients"]):
                    if old["id"] == rec["id"]:
                        rec["launcher"] = rec["launcher"] or bool(old.get("launcher"))
                        ent["recipients"][i] = rec
                        break
                else:
                    ent["recipients"].append(rec)
                self.stat_of(repo)["idle3"] = 0
                self.save()
            return {"ok": True, "proto": PROTO}
        if op == "unregister":
            repo = req["repo"]
            with self.mu:
                ent = self.repos.get(repo)
                if ent:
                    ent["recipients"] = [r for r in ent["recipients"] if r["id"] != req.get("id")]
                    if not ent["recipients"]:
                        del self.repos[repo]
                    self.save()
            return {"ok": True, "proto": PROTO}
        if op == "poke":
            self.trigger(req["repo"], explicit=True)
            return {"ok": True, "proto": PROTO}
        if op == "ping":
            return {"ok": True, "proto": PROTO, "pid": os.getpid()}
        if op == "status":
            return self.status()
        if op == "stop":
            self.stop.set()
            return {"ok": True, "proto": PROTO}
        return {"ok": False, "error": "모르는 op 입니다: %s" % op}

    def status(self):
        with self.mu:
            repos = list(self.repos.keys())
        out = []
        for repo in repos:
            st = dict(self.stat_of(repo))
            recs = []
            with self.mu:
                cur = [dict(r) for r in self.repos.get(repo, {}).get("recipients", [])]
                cache = dict(self.last_eval.get(repo, {}))
            for r in cur:
                alive, ok, reason = cache.get(r["id"], (None, None, ""))
                recs.append({"id": r["id"], "channel": r["channel"], "address": r["address"],
                             "launcher": bool(r.get("launcher")), "alive": alive,
                             "eligible": ok, "reason": reason})
            out.append({"repo": repo, "last_scan_ts": st["scan_ts"], "last_scan_rc": st["scan_rc"],
                        "last_deliver_ts": st["deliver_ts"], "last_deliver_ok": st["deliver_ok"],
                        "deliver_failures": st["fail"], "recipients": recs})
        return {"ok": True, "proto": PROTO, "pid": os.getpid(), "started": self.started, "repos": out}

    def serve(self, srv):
        next_tick = time.time()
        while not self.stop.is_set():
            try:
                c, _ = srv.accept()
                threading.Thread(target=self.handle, args=(c,), daemon=True).start()
            except socket.timeout:
                pass
            except OSError:
                break
            now = time.time()
            if now >= next_tick:
                next_tick = now + self.interval
                with self.mu:
                    repos = list(self.repos.keys())
                for repo in repos:
                    self.trigger(repo)
            with self.mu:
                n = len(self.repos)
            if n:
                self.empty_since = now
            elif now - self.empty_since >= self.idle_exit:
                log("등록된 저장소가 없어 끝납니다")
                break
        time.sleep(0.05)
        with self.mu:
            kids = list(self.children)
        for p in kids:
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except OSError:
                pass


def cmd_daemon():
    home = home_dir()
    ok, reason = ensure_home(home)
    if not ok:
        log(reason)
        return 5
    lockf = open(os.path.join(home, "lock"), "a+")
    try:
        fcntl.flock(lockf, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return 0  # 이미 다른 데몬이 쥐고 있습니다
    os.chmod(os.path.join(home, "lock"), 0o600)
    sp = sock_path(home)
    if len(sp.encode()) > SOCK_PATH_MAX:
        log("제어 소켓 경로가 너무 깁니다: %s" % sp)
        return 5
    try:
        os.unlink(sp)
    except FileNotFoundError:
        pass
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    old = os.umask(0o177)
    try:
        srv.bind(sp)
    finally:
        os.umask(old)
    os.chmod(sp, 0o600)
    srv.listen(16)
    srv.settimeout(0.2)
    d = Daemon(home)
    d.load()
    signal.signal(signal.SIGTERM, lambda *a: d.stop.set())
    signal.signal(signal.SIGINT, lambda *a: d.stop.set())
    log("데몬 시작 pid=%d proto=%d" % (os.getpid(), PROTO))
    try:
        d.serve(srv)
    finally:
        try:
            os.unlink(sp)
        except OSError:
            pass
        log("데몬 끝")
    return 0


# ---------------------------------------------------------------- 클라이언트

def ctl(home, req, timeout=5):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(timeout)
    try:
        s.connect(sock_path(home))
        req = dict(req)
        req["v"] = 1
        s.sendall((json.dumps(req, ensure_ascii=False) + "\n").encode("utf-8"))
        buf = b""
        while b"\n" not in buf:
            d = s.recv(65536)
            if not d:
                break
            buf += d
        return json.loads(buf.decode("utf-8"))
    finally:
        s.close()


def spawn_daemon(home):
    pid = os.fork()
    if pid == 0:
        try:
            os.setsid()
            if os.fork():
                os._exit(0)
            os.chdir(os.path.expanduser("~") if os.path.isdir(os.path.expanduser("~")) else "/")
            null = os.open(os.devnull, os.O_RDONLY)
            logfd = os.open(os.path.join(home, "daemon.log"), os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
            os.dup2(null, 0)
            os.dup2(logfd, 1)
            os.dup2(logfd, 2)
            os.closerange(3, 256)
            os.execv(sys.executable, [sys.executable, "-I", SCRIPT, "daemon"])
        finally:
            os._exit(1)
    os.waitpid(pid, 0)


def wait_status(home, seconds):
    end = time.time() + seconds
    while time.time() < end:
        try:
            r = ctl(home, {"op": "ping"}, timeout=2)
            if r.get("ok"):
                return r
        except (OSError, ValueError):
            pass
        time.sleep(0.05)
    return None


def ensure_daemon(home):
    """응답하는 데몬을 보장합니다. 실패하면 RuntimeError(사유)."""
    ok, reason = ensure_home(home)
    if not ok:
        raise RuntimeError(reason)
    if len(sock_path(home).encode()) > SOCK_PATH_MAX:
        raise RuntimeError("제어 소켓 경로가 너무 깁니다 (%s)" % sock_path(home))
    try:
        r = ctl(home, {"op": "ping"}, timeout=3)
    except (OSError, ValueError):
        r = None
    # ping 을 모르는 옛 데몬은 ok=false 로 답합니다. 옛 판으로 보고 끝낸 뒤 다시 띄웁니다.
    if r and not r.get("ok") and "모르는 op" in str(r.get("error", "")):
        r = {"ok": True, "proto": 0}
    if r and r.get("ok"):
        if (r.get("proto") or 0) >= PROTO:
            return r
        try:
            ctl(home, {"op": "stop"}, timeout=3)
        except (OSError, ValueError):
            pass
        end = time.time() + 3
        while time.time() < end and os.path.exists(sock_path(home)):
            time.sleep(0.05)
    # 데몬은 뜨자마자 홈의 daemon.log 를 엽니다. 여기서 열 수 없으면(명령을 샌드박스 안에서 실행해 홈 쓰기가 막힌 세션 등)
    # 띄워도 곧 죽으므로, 5초를 기다리지 않고 그 사유를 냅니다.
    try:
        os.close(os.open(os.path.join(home, "daemon.log"), os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600))
    except OSError as e:
        raise RuntimeError("데몬 홈에 쓸 수 없어 데몬을 띄우지 못했습니다 (%s) — 명령을 샌드박스 안에서 실행했다면 "
                           "샌드박스 밖에서 다시 실행하십시오" % e)
    try:
        spawn_daemon(home)
    except OSError as e:
        raise RuntimeError("데몬을 띄우지 못했습니다 (%s)" % e)
    r = wait_status(home, 5)
    if not r:
        raise RuntimeError("데몬이 5초 안에 답하지 않습니다 (%s 를 보십시오)" % os.path.join(home, "daemon.log"))
    return r


def default_repo():
    try:
        out = subprocess.run(["git", "worktree", "list", "--porcelain"], stdout=subprocess.PIPE,
                             stderr=subprocess.DEVNULL, check=True).stdout.decode("utf-8", "replace")
    except (OSError, subprocess.SubprocessError):
        return None
    for line in out.splitlines():
        if line.startswith("worktree "):
            return os.path.realpath(line[len("worktree "):])
    return None


def ps_field(field, pid):
    env = dict(os.environ)
    env["LC_ALL"] = "C"
    try:
        r = subprocess.run(["ps", "-o", field + "=", "-p", str(pid)], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env, timeout=5)
    except (OSError, subprocess.SubprocessError):
        return None
    if r.returncode != 0:
        return None
    v = r.stdout.decode("utf-8", "replace").strip()
    return v or None


def is_claude_cmd(cmd):
    toks = cmd.split()
    if not toks:
        return False
    if os.path.basename(toks[0]) == "claude":
        return True
    if os.path.basename(toks[0]) in ("node", "bun") and len(toks) > 1:
        return os.path.basename(toks[1]) in ("claude", "claude.js")
    return False


def find_claude():
    """등록 명령의 조상 가운데 처음 만나는 claude 프로세스. (pid, 명령줄) 또는 None."""
    pid = os.getppid()
    for _ in range(64):
        if pid <= 1:
            return None
        cmd = ps_field("command", pid)
        if cmd is None:
            return None
        if is_claude_cmd(cmd):
            return pid, cmd
        pp = ps_field("ppid", pid)
        try:
            pid = int(pp)
        except (TypeError, ValueError):
            return None
    return None


def parse_lstart(s):
    try:
        return int(time.mktime(time.strptime(s, "%a %b %d %H:%M:%S %Y")))
    except (ValueError, OverflowError):
        return None


def parse_args(argv, flags, valued):
    opts = {}
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in flags:
            opts[a] = True
        elif a in valued and i + 1 < len(argv):
            opts[a] = argv[i + 1]
            i += 1
        else:
            raise ValueError("알 수 없는 인자: %s" % a)
        i += 1
    return opts


def cmd_register(argv):
    try:
        o = parse_args(argv, ("--launcher",), ("--channel", "--address", "--herdr-pane", "--hc-terminal"))
    except ValueError as e:
        print("감시: %s" % e)
        return 2
    repo = default_repo()
    if not repo or not os.path.isfile(os.path.join(repo, "rd-workflow", "scripts", "watchd", "scan.sh")):
        print("감시: 이 저장소에 rd-workflow/scripts/watchd/scan.sh 가 없어 공유 데몬을 쓸 수 없습니다")
        return 6
    sock_env = os.environ.get("CLAUDE_CODE_MESSAGING_SOCKET")
    channel = o.get("--channel")
    address = o.get("--address")
    if not channel:
        if sock_env and os.path.exists(sock_env):
            channel, address = "claude-socket", address or sock_env
        elif o.get("--herdr-pane"):
            channel, address = "herdr-prompt", address or o["--herdr-pane"]
        elif o.get("--hc-terminal"):
            channel, address = "hc-prompt", address or o["--hc-terminal"]
    elif channel == "claude-socket":
        address = address or sock_env
    elif channel == "herdr-prompt":
        address = address or o.get("--herdr-pane")
    elif channel == "hc-prompt":
        address = address or o.get("--hc-terminal")
    if channel not in CHANNELS or not address:
        print("감시: 쓸 수 있는 알림 통로가 없습니다 (세션 소켓도 herdr pane 도 herdr app 터미널도 찾지 못했습니다)")
        return 4
    rec = {"id": address, "channel": channel, "address": address, "launcher": bool(o.get("--launcher"))}
    if channel == "claude-socket":
        rec["config_dir"] = default_config_dir()
        found = find_claude()
        if not found:
            print(MSG_NO_ACCEPT)
            return 7
        cpid, cmd = found
        for t in cmd.split():
            if t in ("--settings", "--setting-sources") or t.startswith(("--settings=", "--setting-sources=")):
                print(MSG_NO_ACCEPT)
                return 7
        start = parse_lstart(ps_field("lstart", cpid) or "")
        if start is None:
            print(MSG_NO_ACCEPT)
            return 7
        rec["claude_pid"] = cpid
        rec["claude_start"] = start
        if managed_absent_since(managed_dir(), start):
            rec["managed_absent_at_start"] = True
        ok, _ = eligibility(repo, rec)
        if not ok:
            print(MSG_NO_ACCEPT)
            return 7
    home = home_dir()
    try:
        ensure_daemon(home)
        r = ctl(home, {"op": "register", "repo": repo, "recipient": rec})
        if not r.get("ok"):
            raise RuntimeError(r.get("error") or "등록이 거절됐습니다")
    except (RuntimeError, OSError, ValueError) as e:
        print("감시: 공유 데몬에 연결하지 못했습니다 — %s" % e)
        return 5
    print("감시: 공유 데몬에 등록했습니다 (%s) — 이 저장소의 발행 요청·결과와, 여기서 띄운 작업의 멈춤·답 대기·대화 길이를 이 세션에 알립니다" % channel)
    return 0


def cmd_unregister(argv):
    try:
        o = parse_args(argv, (), ("--id", "--herdr-pane", "--hc-terminal"))
    except ValueError as e:
        print("감시: %s" % e)
        return 2
    rid = o.get("--id") or os.environ.get("CLAUDE_CODE_MESSAGING_SOCKET") or o.get("--herdr-pane") or o.get("--hc-terminal")
    repo = default_repo()
    if not rid or not repo:
        print("감시: 뺄 세션 id 를 알 수 없습니다")
        return 4
    home = home_dir()
    state, reason = check_home(home)
    if state == "missing":
        return 0  # 데몬 홈이 없으면 뺄 것도 없습니다
    if state == "bad":
        print("감시: %s" % reason)
        return 5
    try:
        r = ctl(home, {"op": "unregister", "repo": repo, "id": rid})
    except (OSError, ValueError):
        return 0  # 데몬이 없으면 뺄 것도 없습니다
    return 0 if r.get("ok") else 5


def cmd_poke():
    home = home_dir()
    repo = default_repo()
    if not repo:
        return 0
    state, reason = check_home(home)
    if state == "missing":
        return 0
    if state == "bad":
        print("감시: poke 실패 — %s" % reason)
        return 5
    try:
        with open(os.path.join(home, "registry.json"), "r", encoding="utf-8") as f:
            has = bool(json.load(f).get("repos"))
    except (OSError, ValueError):
        has = False
    if not has:
        return 0
    try:
        ensure_daemon(home)
        r = ctl(home, {"op": "poke", "repo": repo})
        if not r.get("ok"):
            raise RuntimeError(r.get("error") or "poke 가 거절됐습니다")
    except (RuntimeError, OSError, ValueError) as e:
        print("감시: poke 실패 — %s" % e)
        return 5
    return 0


def fmt_ts(ts):
    return time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(ts)) if ts else "없음"


def cmd_status():
    home = home_dir()
    state, reason = check_home(home)
    if state == "bad":
        print("감시: %s" % reason)
        return 5
    if state == "missing":
        print("감시 데몬이 떠 있지 않습니다")
        return 1
    try:
        r = ctl(home, {"op": "status"}, timeout=10)
    except (OSError, ValueError):
        r = None
    if not r or not r.get("ok"):
        print("감시 데몬이 떠 있지 않습니다")
        return 1
    print("감시 데몬: PID %s, 시작 %s, proto %s" % (r.get("pid"), fmt_ts(r.get("started")), r.get("proto")))
    if not r.get("repos"):
        print("등록된 저장소가 없습니다")
    for rp in r.get("repos", []):
        print("저장소 %s" % rp["repo"])
        rc = rp.get("last_scan_rc")
        print("  마지막 훑기: %s, 종료 코드 %s" % (fmt_ts(rp.get("last_scan_ts")), "없음" if rc is None else rc))
        okv = rp.get("last_deliver_ok")
        print("  마지막 전달: %s, %s, 이어진 전달 실패 %d회" % (
            fmt_ts(rp.get("last_deliver_ts")), "전달한 적 없음" if okv is None else ("성공" if okv else "실패"),
            rp.get("deliver_failures", 0)))
        for s in rp.get("recipients", []):
            if s["alive"] is None:
                bits = ["확인 전"]
            else:
                bits = ["살아 있음" if s["alive"] else "죽음"]
            if s["alive"]:
                bits.append("받을 자격 있음" if s["eligible"] else "받을 자격 없음 (사유: %s)" % s["reason"])
            if s["launcher"]:
                bits.append("띄운 세션")
            print("  받는 세션: %s %s — %s" % (s["channel"], s["address"], ", ".join(bits)))
    return 0


def cmd_stop():
    home = home_dir()
    state, reason = check_home(home)
    if state == "bad":
        print("감시: %s" % reason)
        return 5
    if state == "missing":
        print("감시 데몬이 떠 있지 않습니다")
        return 0
    try:
        ctl(home, {"op": "stop"})
    except (OSError, ValueError):
        print("감시 데몬이 떠 있지 않습니다")
        return 0
    end = time.time() + 3
    while time.time() < end and os.path.exists(sock_path(home)):
        time.sleep(0.05)
    print("감시 데몬을 끝냈습니다")
    return 0


def main(argv):
    if not argv:
        print("사용법: watchd.py <register|unregister|poke|status|stop> [옵션]")
        return 2
    cmd, rest = argv[0], argv[1:]
    if cmd == "daemon":
        return cmd_daemon()
    if cmd == "register":
        return cmd_register(rest)
    if cmd == "unregister":
        return cmd_unregister(rest)
    if cmd == "poke":
        return cmd_poke()
    if cmd == "status":
        return cmd_status()
    if cmd == "stop":
        return cmd_stop()
    print("감시: 모르는 명령입니다: %s" % cmd)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
