import contextlib, json, os, queue, sys, tempfile, threading, time, types, unittest, unittest.mock

BIN = os.environ.get("JARVIS_BIN") or os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "bin")
sys.dont_write_bytecode = True
sys.path.insert(0, BIN)
import jarvis_acp as acp, jarvis_talk as talk

FAR = 10 ** 9
TRACED = ("jarvis_acp.py", "jarvis_spare.py", "jarvis_talk.py")
TOOL = {"tool_calls": [{"id": n, "function": {"name": "timer", "arguments": "{}"}} for n in "12"]}


class Cut:
    def __init__(self, at, work):
        self.at, self.work, self.lines, self.armed, self.hand, self.count = at, work, 0, False, None, threading.Lock()

    def trace(self, frame, event, given):
        if os.path.basename(frame.f_code.co_filename) not in TRACED:
            return None
        if event == "line" and self.now():
            self.hand.join(.03)
        return self.trace

    def now(self):
        with self.count:
            self.lines += self.armed
            if not self.armed or self.lines != self.at:
                return False
            self.hand = threading.Thread(target=self.work, daemon=True)
            self.hand.start()
            return True

    @contextlib.contextmanager
    def threads(self):
        threading.settrace(self.trace)
        try:
            yield
        finally:
            threading.settrace(None)

    def run(self, work):
        def traced():
            sys.settrace(self.trace)
            work()
        others = set(threading.enumerate())
        with self.threads():
            hand = threading.Thread(target=traced, daemon=True)
            hand.start()
            hand.join(5)
        until(lambda: set(threading.enumerate()) <= others)
        self.finish()

    def finish(self):
        with self.count:
            self.armed = False
        if self.hand:
            self.hand.join(5)


def until(true):
    end = time.time() + 5
    while not true():
        if time.time() > end:
            raise AssertionError("it never came to rest")
        time.sleep(.0005)


class Process:
    def __init__(self, log):
        self.log, self.lines, self.stdin, self.stdout, self.ended = log, queue.Queue(), self, self, None

    def write(self, line):
        said = json.loads(line)
        number, method = said.get("id"), said["method"]
        if method == "session/prompt":
            self.log.append("prompt")
            self.lines.put({"method": "session/update", "params": {"update": {"sessionUpdate": "agent_message_chunk", "content": {"text": "Yes, boss."}}}})
        if number:
            self.lines.put({"id": number, "result": {"initialize": {}, "session/new": {"sessionId": "s"}}.get(method, {"stopReason": "end_turn"})})

    def __enter__(self): return self
    def __exit__(self, *given): pass
    def __iter__(self): return iter(lambda: json.dumps(self.lines.get()), "null")
    def flush(self): pass
    def close(self): self.lines.put(None)
    def poll(self): return self.ended


class Desk:
    def __init__(self, log): self.log = log
    def turn(self, on): self.log.append("desk on" if on else "desk off")
    def card(self): return {}
    def close(self): pass


class Room:
    def __init__(self, folder, log):
        self.work, self.desk, self.process, self.log = folder, "", None, log
        self.seat = types.SimpleNamespace(login=os.path.join(folder, "login"), company="x")

    def open(self, **pipes):
        self.process = Process(self.log)
        return self.process

    def close(self):
        if self.process:
            self.process.ended = 0
            self.process.close()


class Every(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(dir="/tmp")
        self.addCleanup(folder.cleanup)
        self.folder = folder.name
        open(os.path.join(self.folder, "login"), "w").close()

    def mind(self, log, offline, *given, **more):
        mind = acp.Mind(*given, **more, gate=object(), room=lambda: Room(self.folder, log), log=os.devnull, ban=os.path.join(self.folder, "ban"), tools=lambda ring: ())
        self.local(mind.spare, log, offline)
        return mind

    @staticmethod
    def local(local, log, offline):
        posts = [TOOL]
        local.needed, local.up, local.rest_later, local.system = lambda: offline, lambda: True, lambda: None, lambda: ""
        local.post = lambda messages: posts.pop() if posts else {"content": "Yes, boss."}
        local.use = lambda call: log.append("tool") or "ok"

    def points(self, play):
        lines, wrong = play(FAR)[0], []
        self.assertGreater(lines, 5)
        for at in range(1, lines + 1):
            trouble = play(at)[1]
            if trouble:
                wrong.append((at, trouble))
        return lines, wrong

    @staticmethod
    def steps(after):
        late = [entry for entry in after if entry in ("desk on", "prompt", "tool")]
        return [] if late == ["tool"] else late

    def seat(self, offline):
        def play(at):
            log = []
            cut = Cut(at, lambda: (mind.interrupt(), log.append("stopped")))
            with cut.threads(), unittest.mock.patch.object(acp.jarvis_desk, "Desk", lambda *given: Desk(log)), unittest.mock.patch.object(acp, "persona", lambda *given: "persona"):
                mind = self.mind(log, offline, lambda text: log.append("said"), log.append)
                cut.armed = True
                mind.ask("hello there")
                until(lambda: not mind.working())
                cut.finish()
                after = log[log.index("stopped"):] if "stopped" in log else []
                late = self.steps(after)
                del log[:]
                mind.ask("hello again")
                until(lambda: not mind.working())
            answered = log.count("said")
            mind.close()
            return cut.lines, late or (["the next question got %d answers" % answered] if answered != 1 else [])
        return play

    def terminal(self, offline):
        def play(at):
            log, claude = [], {"line": "", "busy": False}

            def tmux(*given, check=True):
                if given[0] == "list-panes":
                    return "0\n"
                if given[0] == "capture-pane":
                    return ("✻ Working… (esc to interrupt)\n" if claude["busy"] else "") + "❯ " + claude["line"]
                if given[-1] == "Enter":
                    claude.update(line="", busy=bool(claude["line"]))
                elif given[-1] == "Escape":
                    claude["busy"] = False
                else:
                    claude["line"] = "" if given[-1] == "C-u" else claude["line"] + given[-1]
                return ""
            with unittest.mock.patch.object(talk, "tmux", tmux):
                brain = talk.Brain(lambda text: log.append("said"), log.append)
                brain.block = "brain"
                self.local(brain.spare, log, offline)
                cut = Cut(at, lambda: (brain.interrupt(), log.append("stopped")))
                cut.armed = True
                cut.run(lambda: brain.ask("hello there"))
            after = log[log.index("stopped"):] if "stopped" in log else []
            return cut.lines, [] if at == 1 else self.steps(after) + (["he works on"] if claude["busy"] and at != FAR else [])
        return play

    def dismissed(self, offline, how):
        def play(at):
            log = []
            cut = Cut(at, lambda: (t.click() if how == "click" else t.heard("그만", ""), log.append("dismissed")))
            with cut.threads(), unittest.mock.patch.object(acp.jarvis_desk, "Desk", lambda *given: Desk(log)), unittest.mock.patch.object(acp, "persona", lambda *given: "persona"):
                t = talk.Talk(lambda text: None, mind=lambda *given, **more: self.mind(log, offline, *given))
                t.light.show, t.watch, t.keep_lap = lambda **what: None, lambda: None, lambda said: None
                t.order = lambda **what: log.append("said") or True if "say" in what else True
                t.mode, t.pending, t.heard_at = "listening", True, time.time()
                t.go("await")
                cut.armed = True
                t.brain.ask("hello there")
                until(lambda: not t.brain.working())
                cut.finish()
            after = log[log.index("dismissed"):] if "dismissed" in log else []
            t.brain.close()
            return cut.lines, (["said"] if "said" in after else []) + (["waits for an answer"] if t.pending and at != FAR else [])
        return play

    def expiring(self, event):
        def play(at):
            told, quiet = [], []
            t = talk.Talk(lambda text: None)
            t.alarm, t.light.show, t.order = told.append, lambda **what: None, lambda **what: True
            t.behind, t.captions, t.brain.drop, t.brain.working = lambda work: None, lambda: None, lambda: None, lambda: False
            t.mode, t.pending, t.heard_at = "thinking", True, time.time() - talk.FOLLOW_SECONDS - 1

            def happens():
                with t.guard:
                    in_time = t.mode == "thinking" and t.pending
                if in_time:
                    quiet.append(1)
                    t.event({"event": "speech"}) if event == "speech" else t.reply("Two meetings, boss.")
            cut = Cut(at, happens)
            cut.armed = True
            cut.run(t.tick)
            if not quiet:
                return cut.lines, []
            if event == "speech":
                return cut.lines, [] if t.mode == "hearing" else ["his words go to one who is %s" % t.mode]
            return cut.lines, ["called missing"] * bool(told) + ["sent to rest before he spoke"] * (t.mode == "standby")
        return play

    def test_nothing_goes_on_after_a_stop_wherever_it_lands(self):
        for name, play in (("seat", self.seat(False)), ("seat, no internet", self.seat(True)), ("terminal", self.terminal(False)), ("terminal, no internet", self.terminal(True))):
            with self.subTest(name):
                self.assertEqual(self.points(play)[1], [])

    def test_no_old_answer_is_spoken_after_he_is_sent_away(self):
        for offline in (False, True):
            for how in ("click", "word"):
                with self.subTest(offline=offline, how=how):
                    self.assertEqual(self.points(self.dismissed(offline, how))[1], [])

    def test_giving_up_never_overtakes_what_has_just_happened(self):
        for event in ("speech", "answer"):
            with self.subTest(event):
                self.assertEqual(self.points(self.expiring(event))[1], [])


if __name__ == "__main__":
    unittest.main()
