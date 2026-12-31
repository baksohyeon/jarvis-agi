import glob, json, os, socket, subprocess, sys, threading, time, urllib.request
import jarvis_desk

HOME = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
DATA = os.path.expanduser("~/.local/share/jarvis-tts")
ENGINE = DATA + "/muse/bin/muse-inference"
CACHE = os.path.expanduser(os.environ.get("HF_HUB_CACHE") or os.path.join(os.environ.get("HF_HOME") or "~/.cache/huggingface", "hub"))
MODEL = CACHE + "/models--meta-models--Muse-Glimmer-1.5-30B-ExecuTorch/snapshots/*/metal-int4-text/model.pte"
SERVE = """exec 3<&0
"$0" serve --model "$2" --host 127.0.0.1 --port "$1" --context 8192 </dev/null 3<&- & engine=$!
(cat <&3 >/dev/null; kill $engine) 2>/dev/null &
exec 3<&-
wait $engine"""
PORT = 18471
START_SECONDS = 120
IDLE_SECONDS = 600
TRUST_SECONDS = 3
ONLINE_SECONDS = 1.5
RETRY_SECONDS = 5
MAX_TURNS = 4
MAX_MESSAGES = 13
WAKING = "The internet is gone, boss. I am waking the spare brain, which can take a minute.\nKO: 인터넷이 끊겼습니다, 보스. 예비 두뇌를 깨우는 중이고, 길면 1분쯤 걸립니다."
FAILED = "The internet is gone, boss, and the spare brain would not answer.\nKO: 인터넷이 끊겼는데 예비 두뇌도 답하지 않습니다, 보스."
TIME_UP = "Time is up, boss.\nKO: 시간이 다 됐습니다, 보스."
OFFLINE = ("The internet is gone. You are the spare brain and run on this Mac alone. You have only the tools given here. "
           "Mail, web, calendar changes, other agents and files are out of reach until the internet is back; say so plainly when asked for them and never pretend.")
TOOLS = [
    {"type": "function", "function": {"name": "open_app", "description": "Open a Mac application.", "parameters": {
        "type": "object", "properties": {"name": {"type": "string", "description": "English name, such as Safari"}}, "required": ["name"]}}},
    {"type": "function", "function": {"name": "timer", "description": "Start a countdown timer.", "parameters": {
        "type": "object", "properties": {"minutes": {"type": "number"}}, "required": ["minutes"]}}},
]

ERRAND_TOOLS = {tool.name: tool for tool in jarvis_desk.errand_tools("spare", True)}
TOOLS += [{"type": "function", "function": {"name": t.name, "description": t.about, "parameters": t.listed()["inputSchema"]}} for t in ERRAND_TOOLS.values()]


def reachable(timeout=ONLINE_SECONDS):
    began = time.time()
    try:
        socket.create_connection(("api.anthropic.com", 443), timeout).close()
        return True
    except OSError as error:
        missed("%s after %.1f s" % (error, time.time() - began))
        return False


def missed(why):
    try:
        with open(DATA + "/offline.log", "a", encoding="utf-8") as f:
            f.write("%s %s\n" % (time.strftime("%F %T"), why))
    except OSError:
        pass


def online(waits=(ONLINE_SECONDS, RETRY_SECONDS)):
    for wait in waits:
        seen = []
        probe = threading.Thread(target=lambda: seen.append(reachable(wait)), daemon=True)
        probe.start()
        probe.join(wait + .5)
        if any(seen):
            return True
        if not seen:
            missed("no answer in %.1f s" % (wait + .5))
    return False


def model():
    return next((path for path in sorted(glob.glob(MODEL)) if os.path.isfile(path)), "")


def installed():
    return os.path.exists(ENGINE) and bool(model())


def today():
    try:
        with open(DATA + "/today.json", encoding="utf-8") as f:
            return ", ".join("%s %s" % (m["at"], m["title"]) for m in json.load(f)) or "none"
    except (OSError, ValueError, KeyError, TypeError):
        return "unknown"


class Spare:
    def __init__(self, on_reply, on_error, on_bell):
        self.on_reply, self.on_error, self.on_bell = on_reply, on_error, on_bell
        self.process, self.messages, self.turn, self.busy, self.sleep = None, [], 0, False, None
        self.lock, self.checked = threading.Lock(), (0, True)

    def needed(self):
        if time.time() - self.checked[0] > TRUST_SECONDS:
            fine = not installed() or online()
            self.checked = (time.time(), fine)
        return not self.checked[1]

    def ask(self, text):
        self.turn += 1
        self.busy = True
        threading.Thread(target=self.think, args=(text, self.turn), daemon=True).start()

    def answer_now(self, text):
        self.turn += 1
        self.busy = True
        self.think(text, self.turn)

    def stop(self):
        self.turn += 1
        self.busy = False

    def think(self, text, turn):
        try:
            with self.lock:
                if turn != self.turn:
                    return
                if self.sleep:
                    self.sleep.cancel()
                try:
                    if not self.up():
                        self.tell(WAKING, turn, True)
                        self.start()
                    answer = self.answer(text, turn)
                finally:
                    self.rest_later()
            self.tell(answer, turn, False)
        except (OSError, ValueError, KeyError, IndexError, RuntimeError) as e:
            self.on_error("예비 두뇌: %r" % e)
            self.tell(FAILED, turn, False)
        finally:
            if turn == self.turn:
                self.busy = False

    def tell(self, text, turn, more):
        if turn == self.turn:
            self.busy = more
            self.on_reply(text, more)

    def rest_later(self):
        if self.sleep:
            self.sleep.cancel()
        self.sleep = threading.Timer(IDLE_SECONDS, self.rest)
        self.sleep.daemon = True
        self.sleep.start()

    def rest(self):
        with self.lock:
            self.close()

    def up(self):
        return bool(self.process) and self.process.poll() is None and self.ready()

    def ready(self):
        try:
            with urllib.request.urlopen("http://127.0.0.1:%d/v1/models" % PORT, timeout=2) as f:
                return f.status == 200
        except OSError:
            return False

    def start(self):
        self.close()
        with open(DATA + "/spare.log", "w") as log:
            self.process = subprocess.Popen(["/bin/sh", "-c", SERVE, ENGINE, str(PORT), model()],
                                            stdin=subprocess.PIPE, stdout=log, stderr=log, env=dict(os.environ, HF_HUB_OFFLINE="1"))
        end = time.time() + START_SECONDS
        while not self.ready():
            if time.time() > end or self.process.poll() is not None:
                self.close()
                raise RuntimeError("the engine did not start, see spare.log")
            time.sleep(.3)

    def close(self):
        process, self.process = self.process, None
        if process:
            process.stdin.close()
            try:
                process.wait(10)
            except subprocess.TimeoutExpired:
                process.terminate()

    def system(self):
        with open(os.path.join(HOME, "jarvis.md"), encoding="utf-8") as f:
            return f.read().split("Seeing and doing")[0] + "\n" + OFFLINE + "\n" + jarvis_desk.recalled(self.on_error)

    def answer(self, text, turn):
        facts = "Facts now: %s. Meetings today: %s." % (time.strftime("%A %Y-%m-%d %H:%M"), today())
        before = self.messages[-(MAX_MESSAGES - 1):] + [{"role": "user", "content": "%s\n(%s)" % (text, facts)}]
        turns = [{"role": "system", "content": self.system()}] + before
        for _ in range(MAX_TURNS):
            said = self.post(turns)
            calls = said.get("tool_calls") or []
            if turn != self.turn:
                return ""
            if not calls:
                answer = (said.get("content") or "").strip()
                if not answer:
                    raise RuntimeError("empty answer")
                self.messages = before + [{"role": "assistant", "content": answer}]
                return answer
            turns.append({"role": "assistant", "content": said.get("content") or "", "tool_calls": calls})
            turns += [{"role": "tool", "tool_call_id": c["id"], "content": self.use(c["function"])} for c in calls]
        raise RuntimeError("too many tool calls")

    def post(self, messages):
        body = {"model": "glimmer_1_5", "messages": messages, "tools": TOOLS, "max_tokens": 2500, "temperature": .7, "reasoning_effort": "low"}
        ask = urllib.request.Request("http://127.0.0.1:%d/v1/chat/completions" % PORT, json.dumps(body).encode(), {"Content-Type": "application/json"})
        with urllib.request.urlopen(ask, timeout=120) as f:
            return json.load(f)["choices"][0]["message"]

    def use(self, call):
        try:
            given = json.loads(call["arguments"] or "{}")
            if call["name"] == "open_app":
                if "/" in str(given["name"]):
                    return "give the app's name, not a path"
                done = subprocess.run(["open", "-a", str(given["name"])], capture_output=True, text=True, timeout=15, stdin=subprocess.DEVNULL)
                return "opened" if done.returncode == 0 else "no such app: " + done.stderr.strip()[:200]
            if call["name"] == "timer":
                minutes = float(given["minutes"])
                if not 0 < minutes <= 1440:
                    return "minutes must be between 0 and 1440"
                bell = threading.Timer(minutes * 60, self.on_bell, (TIME_UP,))
                bell.daemon = True
                bell.start()
                return "started. It is lost if you are restarted, so promise no more than that"
            tool = ERRAND_TOOLS.get(call["name"])
            if tool and tool.fits(given):
                return jarvis_desk.carry_out(tool, given)
            return "unknown tool"
        except (ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError) as e:
            return "failed: %r" % e


def test():
    from unittest.mock import patch
    read = patch.object(jarvis_desk, "memories", lambda store=None: {"orca-terminal": "term_new"})
    read.start()
    said, wrong, rests = [], [], []
    s = Spare(lambda text, more: said.append((text, more)), wrong.append, lambda text: None)
    s.up, s.start, s.rest_later = lambda: bool(s.process), lambda: setattr(s, "process", True), lambda: rests.append(1)
    posts = [{"tool_calls": [{"id": "1", "function": {"name": "timer", "arguments": "{\"minutes\": -1}"}}]}, {"content": "Hello, boss."}]
    s.post = lambda messages: posts.pop(0)
    s.turn, s.busy = 1, True
    s.think("안녕", 1)
    assert said == [(WAKING, True), ("Hello, boss.", False)] and not s.busy and not wrong, (said, wrong)
    s.think("늦은 답", 0)
    assert len(said) == 2, "a stopped question stays silent"
    s.think("또", 1)
    assert said[-1] == (FAILED, False) and wrong and not s.busy, "a failure is said aloud"
    s.post = lambda messages: s.stop() or {"tool_calls": [{"id": "1", "function": {"name": "timer", "arguments": "{\"minutes\": 1}"}}]}
    s.use, use = lambda call: wrong.append("used"), s.use
    rests.clear()
    s.think("그만둘 질문", 1)
    assert rests, "a stopped answer still lets the model rest"
    assert len(said) == 3 and "used" not in wrong, "a stopped question does nothing more"
    s.turn, s.use = 1, use
    assert "between" in s.use({"name": "timer", "arguments": "{\"minutes\": 0}"}) and s.use({"name": "x", "arguments": ""}) == "unknown tool"
    s.post = lambda messages: {"content": "ok"}
    assert "term_new" in s.system(), "the spare brain is given the memories"
    for _ in range(20):
        s.answer("x", 1)
    assert len(s.messages) <= MAX_MESSAGES + 1 and s.messages[0]["role"] == "user", s.messages[0]
    read.stop()


if __name__ == "__main__" and "--test" in sys.argv:
    test()
    print("ok")
