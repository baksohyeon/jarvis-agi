#!/usr/bin/env python3
"""Regression tests for reports/statemachine.md. No tmux, Rex, sound, model or log is touched.

  test/statemachine_test.py [-v] [TEST...]      JARVIS_BIN=DIR tests another copy of bin/
"""
import atexit, collections, contextlib, http.client, json, importlib.machinery, importlib.util, io, itertools, os, queue, re, subprocess, sys, tempfile, threading, time, types, unittest, unittest.mock, shutil
sys.dont_write_bytecode = True
BIN = os.environ.get("JARVIS_BIN") or os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(__file__))), "bin")
sys.path.insert(0, BIN)
import jarvis_approve as approve
import jarvis_talk as talk
import jarvis_world as world

SANDBOX = tempfile.mkdtemp(dir="/tmp")
atexit.register(shutil.rmtree, SANDBOX, True)
talk.jarvis_gate.SOCKET = os.path.join(SANDBOX, "g")


def load(name):
    loader = importlib.machinery.SourceFileLoader(name + "_script", os.path.join(BIN, name))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
    loader.exec_module(module)
    return module


ASK = "────────────────\n Bash command\n\n   rm -r build\n\n Do you want to proceed?\n ❯ 1. Yes\n   2. No\n"


def untouchable(*a, **k):
    raise AssertionError("a test reached a live resource: %r" % (a,))


class Engine:
    def __init__(self):
        self.stdin, self.stdout, self.ended = types.SimpleNamespace(write=lambda s: None, flush=lambda: None), (), False

    def terminate(self):
        self.ended = True


TMUX_COMMAND_BYTES = 16000


class Terminal:
    """A stand-in for tmux: one server, panes by session name, every key recorded with its pane."""

    def __init__(self, screen="❯ "):
        self.pane, self.screen, self.keys, self.calls, self.on_key = 0, screen, [], [], lambda key: None

    def __call__(self, *args, check=True):
        self.calls.append(args[0])
        if args[0] == "kill-server":
            self.pane = 0
        elif args[0] == "new-session":
            if sum(len(a.encode()) + 1 for a in args) > TMUX_COMMAND_BYTES:
                raise subprocess.CalledProcessError(1, args, stderr="command too long")
            self.pane, self.opened = self.calls.count("new-session"), args
        elif args[0] == "list-panes":
            return "0\n" if self.pane else ""
        elif args[0] == "capture-pane":
            return self.screen
        elif args[0] == "send-keys":
            self.keys.append((self.pane, args[-1]))
            self.on_key(args[-1])
        return ""


class Case(unittest.TestCase):
    def setUp(self):
        self.saved = [(m, k, getattr(m, k)) for m, k in ((talk, "tmux"), (talk, "PERSONA"), (talk, "subprocess"), (talk, "time"), (talk, "open_log"), (talk.Light, "show"), (talk.jarvis_spare.Spare, "needed"), (talk.jarvis_desk, "memories"))]
        self.terminal, self.shown, self.notes, self.engines = Terminal(), [], [], []
        talk.tmux, talk.PERSONA = self.terminal, os.path.join(SANDBOX, "persona.md")
        talk.jarvis_spare.Spare.needed = lambda self: False
        talk.jarvis_desk.memories = lambda store=None: {}
        talk.subprocess = types.SimpleNamespace(run=untouchable, PIPE=-1, SubprocessError=subprocess.SubprocessError, TimeoutExpired=subprocess.TimeoutExpired,
                                                Popen=lambda *a, **k: self.engines.append(Engine()) or self.engines[-1])
        talk.open_log = lambda: open(os.devnull, "a")
        shown = self.shown
        talk.Light.show = lambda self, **what: shown.append(what)

    def tearDown(self):
        for module, name, value in self.saved:
            setattr(module, name, value)

    def talk(self):
        t = talk.Talk(self.notes.append)
        t.knows_owner = True
        t.brain.drop = t.brain.dictate = t.brain.interrupt = lambda: None
        t.brain.early, t.brain.alive, t.brain.question, t.brain.open = lambda: "", lambda: True, lambda: None, lambda: None
        t.events, t.beat, t.gate.open = lambda engine: None, lambda: None, lambda: None
        return t

    def brain(self):
        b = talk.Brain(lambda text: None, self.notes.append)
        b.follow = lambda *a: None
        return b

    def clock(self):
        now = [0.0]
        talk.time = types.SimpleNamespace(time=lambda: now[0], strftime=time.strftime, sleep=lambda s: now.__setitem__(0, now[0] + s))


class Approvals(Case):
    def test_click_answers_only_the_question_on_the_hologram(self):
        t, pressed = self.talk(), []
        desk = approve.Desk(t.show_other, lambda agent: approve.Dialog("rm -r x"), lambda agent, yes, yes_key: pressed.append(agent) or approve.Pressed(yes))
        t.behind, t.on_answer = lambda work: work(), desk.answer
        t.brain.answer = lambda asked, yes: pressed.append("brain") or True
        desk.look({"a": "Alpha"})
        t.asked = "send a Slack message"
        t.light.shown_at -= 5
        t.click("approve %d" % t.light.ticket)
        self.assertEqual(pressed, ["a"])

    def test_a_click_does_not_approve_a_card_that_has_only_just_appeared(self):
        t, pressed = self.talk(), []
        desk = approve.Desk(t.show_other, lambda agent: approve.Dialog("rm -r x"), lambda agent, yes, yes_key: pressed.append(agent) or approve.Pressed(yes))
        t.behind, t.on_answer = lambda work: work(), desk.answer
        desk.look({"a": "Alpha"})
        t.light.shown_at = talk.time.time()
        t.click("approve %d" % t.light.ticket)
        self.assertEqual(pressed, [])
        self.assertIn("rm -r x", self.shown[-1]["approve"])
        t.light.shown_at -= talk.SEEN_SECONDS
        t.click("approve %d" % t.light.ticket)
        self.assertEqual(pressed, ["a"])

    def test_question_of_the_brain_ends_with_its_watcher(self):
        t = self.talk()
        t.brain.question, t.mode, t.heard_at = lambda: "rm -r x", "thinking", time.time()
        watcher = threading.Thread(target=t.watch)
        watcher.start()
        while not t.asked:
            time.sleep(.01)
        t.brain.question, t.mode = lambda: None, "standby"
        watcher.join(5)
        self.assertFalse(t.asked, "approvals of other agents stay hidden for good")

    def test_one_slow_answer_does_not_end_the_watch(self):
        t, calls = self.talk(), []
        def question():
            calls.append(1)
            if len(calls) == 1:
                raise subprocess.TimeoutExpired("tmux", 20)
            if len(calls) > 2:
                t.mode = ""
            return "rm -r x"
        t.brain.question, t.mode, t.heard_at = question, "thinking", time.time()
        t.watch()
        self.assertIn({"approve": "rm -r x"}, self.shown)

    def test_a_dead_terminal_ends_the_watch(self):
        t, calls = self.talk(), []
        def question():
            calls.append(1)
            raise subprocess.TimeoutExpired("tmux", 20)
        t.brain.question, t.mode, t.heard_at = question, "thinking", time.time()
        self.assertRaises(subprocess.TimeoutExpired, t.watch)
        self.assertLess(len(calls), 10)

    def test_no_enter_into_an_open_approval(self):
        b, term = self.brain(), self.terminal
        b.block, term.pane = "brain", 1
        def on_key(key):
            if key == "Enter":
                term.screen = "Do you want to proceed?\n❯ 1. Yes\n  2. No\n"
        term.on_key = on_key
        self.clock()
        b.ask("hello")
        self.assertEqual([k for _, k in term.keys].count("Enter"), 1)

    def test_dictation_stays_off_unless_asked_for(self):
        b, term = self.brain(), self.terminal
        b.block, term.pane, term.screen = "brain", 1, "❯ \n"
        b.dictate()
        self.assertEqual(term.keys, [])

    def test_words_in_an_answer_are_not_dictation(self):
        b, term = self.brain(), self.terminal
        b.block, term.pane = "brain", 1
        term.screen = "⏺ Bash(npm start)\n  Listening on port 3000\n✻ Working (esc to interrupt)\n❯ \n"
        b.drop()
        self.assertEqual(term.keys, [], "Escape would stop the work")
        term.screen = "⏺ Hello, boss. I'm listening, in Korean or English.\n❯ \n"
        self.assertFalse(b.dictating(), "his own greeting of 2026-12-28")
        for screen in ("⏺ Hi\n❯ ▂\n", "⏺ Hi\n❯ 오늘 일정\n────\n  ● REC · tap to send\n", "❯ ▂"):
            term.screen = screen
            self.assertTrue(b.dictating(), screen)


class Others(Case):
    def awake(self, mode="listening"):
        t, did = self.talk(), []
        t.behind = lambda work: work()
        t.captions = t.watch = lambda: None
        t.order = lambda **what: True
        t.brain.forget, t.brain.dictate = lambda: did.append("forget"), lambda: did.append("dictate")
        t.mode, t.heard_at = mode, time.time() - 10
        return t, did

    def test_after_an_announcement_he_stays_up_but_listens_on_this_mac_only(self):
        t, did = self.awake("standby")
        t.event({"event": "speaking", "text": "Boss, x is done."})
        t.event({"event": "quiet"})
        t.dictate()
        self.assertEqual((t.mode, did), ("listening", []))

    def test_cutting_into_an_announcement_keeps_the_microphone_on_this_mac(self):
        for words, allowed in (("tell me more about that", False), ("그만", False), ("자비스, 더 말해 줘", True)):
            with self.subTest(words):
                t, did = self.awake("standby")
                t.event({"event": "speaking", "text": "Boss, x is done."})
                t.event({"event": "speech", "over": True})
                t.event({"event": "heard", "text": words, "cut": "Boss, x"})
                t.dictate()
                self.assertEqual("dictate" in did, allowed)

    def test_an_announced_card_can_be_answered(self):
        t, did = self.awake("standby")
        t.card = talk.Request("rm -r build")
        t.event({"event": "speaking", "text": "Boss, x is waiting for you."})
        t.event({"event": "quiet"})
        self.assertEqual((t.mode, did), ("listening", []))

    def test_another_voice_ends_dictation_and_does_not_keep_him_awake(self):
        t, did = self.awake()
        before = t.heard_at
        for event in ({"event": "speech", "over": False}, {"event": "other"}, {"event": "stranger"}):
            t.event(event)
        self.assertEqual((set(did), t.heard_at, t.mode), ({"forget"}, before, "listening"))
        t.dictate()
        self.assertNotIn("dictate", did)

    def test_his_name_brings_dictation_back(self):
        t, did = self.awake("standby")
        t.company = True
        t.event({"event": "heard", "text": "자비스", "cut": ""})
        self.assertEqual(did, ["dictate"])

    def test_his_name_brings_dictation_back_while_awake(self):
        t, did = self.awake()
        t.company = True
        t.event({"event": "heard", "text": "자비스", "cut": ""})
        self.assertEqual(did, ["dictate"])

    def test_waking_him_by_hand_after_an_announcement_keeps_him_awake(self):
        for wake in (lambda t: t.click(), lambda t: t.typed("안녕")):
            t, did = self.awake("standby")
            t.brain.ask = lambda text, how="voice": True
            t.event({"event": "speaking", "text": "Boss, x is done."})
            t.event({"event": "quiet"})
            t.mode = "standby"
            wake(t)
            t.pending = False
            t.event({"event": "ignored", "text": "x"})
            self.assertEqual(t.mode, "listening")

    def test_a_click_to_standby_and_back_brings_dictation_back(self):
        t, did = self.awake()
        t.event({"event": "stranger"})
        t.click()
        t.click()
        self.assertEqual((t.mode, did[-1]), ("listening", "dictate"))

    def test_a_stranger_noticed_while_dictation_waits_its_turn_stops_it(self):
        t, did = self.awake()
        with t.brain.hands:
            late = threading.Thread(target=t.dictate)
            late.start()
            time.sleep(.05)
            t.company = True
        late.join()
        self.assertEqual(did, [])

    def test_a_question_by_hand_is_not_aged_by_a_stranger_who_spoke_before(self):
        for wake in (lambda t: t.click(), lambda t: t.typed("안녕")):
            t, did = self.awake("standby")
            t.brain.ask = lambda text, how="voice": True
            t.heard_at = t.before_speech = time.time() - 1600
            t.event({"event": "speech", "over": False})
            wake(t)
            t.event({"event": "stranger"})
            self.assertLess(time.time() - t.heard_at, 5)

    def test_ending_the_talk_goes_to_standby(self):
        for words, mode in (("종료", "standby"), ("그래, 이제 종료해 줘", "standby"), ("자비스 잘 자", "standby"), ("Good night.", "standby"),
                            ("그만", "listening"), ("종료 버튼이 어디 있어", "listening")):
            with self.subTest(words):
                t, did = self.awake("hearing")
                t.brain.ask = lambda *a: True
                t.brain.take = t.brain.interrupt = t.brain.drop = lambda: None
                t.event({"event": "heard", "text": words, "cut": ""})
                self.assertEqual(t.mode == "standby", mode == "standby", t.mode)

    def test_words_are_shown_only_when_the_voice_is_known(self):
        t, did = self.awake()
        t.event({"event": "speech", "over": False})
        self.assertFalse(t.sure)
        t.event({"event": "mine"})
        self.assertTrue(t.sure)


    def test_the_engine_s_words_are_shown_over_a_stale_dictation(self):
        t, did = self.awake()
        shown = []
        t.light.show = lambda **what: shown.append(what.get("text"))
        t.event({"event": "speech", "over": False})
        t.brain.hearing = lambda: "stale"    # dictation stopped by itself, or has not been vouched for
        t.event({"event": "words", "text": "내가 말하는 게"})
        t.order = lambda **what: setattr(t, "mode", "listening") or True
        t.sure = True
        talk.Talk.captions(t)
        self.assertEqual([s for s in shown if s], ["내가 말하는 게"])


class Decided(Case):
    def waiting(self, source, mode, pending):
        t = self.talk()
        t.mode, t.pending, t.card = mode, pending, source("rm -r build")
        t.seen = t.light.ticket
        t.watch, t.behind = lambda: None, lambda work: work()
        t.brain.ask, t.brain.answer, t.gate.answer = lambda *a: True, lambda *a: True, lambda *a: [1]
        return t

    def test_a_spoken_approval_shows_that_the_work_goes_on(self):
        for source, pending in ((talk.Request, True), (talk.Request, False), (talk.BrainQuestion, True)):
            with self.subTest(source=source, pending=pending):
                t = self.waiting(source, "hearing", pending)
                t.event({"event": "heard", "text": "승인", "cut": ""})
                self.assertEqual((t.pending, t.mode), (True, "thinking"))

    def test_the_brain_hears_that_an_approved_request_is_already_done(self):
        for yes, outcomes, expected in ((True, {1: "100% sent"}, "already been carried out"), (True, {}, "exactly the same call again"), (False, {1: None}, "Leave it")):
            with self.subTest(yes=yes, outcomes=outcomes):
                t, told = self.waiting(talk.Request, "listening", False), []
                t.gate.outcomes = dict(outcomes)
                t.brain.alive, t.brain.ask = lambda: True, lambda words, *_: told.append(words) or True
                t.licence(yes, "rm -r build")
                self.assertIn(expected, told[0])
                self.assertEqual(("100% sent" in told[0], t.gate.outcomes), (yes and bool(outcomes), {}))

    def test_a_late_approval_shows_it_too(self):
        t, later = self.waiting(talk.Request, "hearing", False), []
        t.behind = later.append
        t.event({"event": "heard", "text": "승인", "cut": ""})
        self.assertEqual(t.mode, "listening")
        later[0]()
        self.assertEqual((t.pending, t.mode), (True, "thinking"))

    def test_an_approval_that_does_not_arrive_leaves_him_listening(self):
        t = self.waiting(talk.Request, "hearing", False)
        t.brain.ask = lambda *a: False
        t.event({"event": "heard", "text": "승인", "cut": ""})
        self.assertEqual((t.pending, t.mode), (False, "listening"))

    def test_a_refused_question_ends_the_wait(self):
        t = self.waiting(talk.BrainQuestion, "hearing", True)
        t.event({"event": "heard", "text": "거절", "cut": ""})
        self.assertEqual((t.pending, t.mode), (False, "listening"))

    def test_a_written_approval_does_not_switch_him_on(self):
        for source, mode in itertools.product((talk.Request, talk.BrainQuestion), ("", "waking")):
            with self.subTest(source=source, mode=mode):
                t = self.waiting(source, mode, False)
                t.light.shown_at = 0
                t.typed("승인")
                self.assertEqual((t.mode, t.engine), (mode, None))


class UnknownVoice(Case):
    def asked(self, text, how="voice", known=False):
        t, pressed = self.talk(), []
        t.knows_owner, t.mode, t.order, t.click = known, "listening", lambda **what: True, pressed.append
        t.card = talk.Request("rm -r build")
        t.light.ticket = t.seen = 7
        self.assertTrue(t.decided(text, how == "typed"))
        return pressed

    def test_a_spoken_approval_from_an_unknown_voice_is_refused(self):
        self.assertEqual(self.asked("승인"), [])

    def test_a_refusal_counts_from_anyone(self):
        self.assertEqual(self.asked("거절"), ["deny 7"])

    def test_typing_or_a_known_voice_approves(self):
        self.assertEqual(self.asked("승인", "typed"), ["approve 7"])
        self.assertEqual(self.asked("승인", known=True), ["approve 7"])

    def test_a_voice_is_known_only_with_both_files(self):
        with tempfile.TemporaryDirectory() as folder:
            for name in ("owner.npy", "speaker.onnx"):
                self.assertFalse(talk.enrolled(folder))
                open(os.path.join(folder, name), "w").close()
            self.assertTrue(talk.enrolled(folder))


class Lifecycle(Case):
    def test_off_while_starting_stays_off(self):
        t, inside, go = self.talk(), threading.Event(), threading.Event()
        def slow_log():
            inside.set()
            go.wait(5)
            return open(os.devnull, "a")
        talk.open_log = slow_log
        t.toggle()
        inside.wait(5)
        t.toggle()
        go.set()
        time.sleep(.2)
        t.event({"event": "ready"})
        self.assertEqual((t.mode, [e for e in self.engines if not e.ended]), ("", []), "the microphone is on after the user turned it off")

    def test_turning_on_leaves_the_approval_socket_alone(self):
        t, opened = self.talk(), threading.Event()
        t.brain.open = opened.set
        t.toggle()
        self.assertTrue(opened.wait(5))
        self.assertNotEqual(talk.jarvis_gate.SOCKET, os.path.expanduser("~/.local/share/jarvis-tts/gate.sock"))
        self.assertFalse(os.path.exists(talk.jarvis_gate.SOCKET))

    def test_one_engine_after_a_crash_and_a_restart_by_hand(self):
        t, asleep, go = self.talk(), threading.Event(), threading.Event()
        talk.time = types.SimpleNamespace(time=time.time, strftime=time.strftime, sleep=lambda s: (asleep.set(), go.wait(5)) if s == 1 else None)
        t.mode, t.engine = "standby", Engine()
        crash = threading.Thread(target=t.engine_died)
        crash.start()
        asleep.wait(5)
        t.toggle()
        t.toggle()
        while not self.engines:
            time.sleep(.01)
        go.set()
        crash.join(5)
        self.assertEqual(len([e for e in self.engines if not e.ended]), 1)

    def test_brain_is_opened_once(self):
        b, term, together = self.brain(), self.terminal, threading.Barrier(2)
        alive = b.alive
        def at_once():
            seen = alive()
            try:
                together.wait(.5)
            except threading.BrokenBarrierError:
                pass
            return seen
        b.alive = at_once
        both = [threading.Thread(target=b.open), threading.Thread(target=b.ask, args=("hello",))]
        [x.start() for x in both]
        [x.join(20) for x in both]
        self.assertEqual(term.calls.count("new-session"), 1)

    def test_brain_opens_with_a_persona_longer_than_tmux_takes(self):
        b, long = self.brain(), "가" * TMUX_COMMAND_BYTES
        with unittest.mock.patch.object(talk.jarvis_desk, "recalled", lambda *a: long):
            b.open()
            given = self.terminal.opened[self.terminal.opened.index("--append-system-prompt-file") + 1]
            with open(given, encoding="utf-8") as f:
                self.assertTrue(f.read().endswith(long))
            self.assertEqual(os.stat(given).st_mode & 0o777, 0o600)

    def test_memories_reach_the_brain_at_every_start_and_a_failed_read_is_said(self):
        def persona():
            b.block = None
            b.open()
            with open(talk.PERSONA, encoding="utf-8") as f:
                return f.read()

        def broken(store=None):
            raise RuntimeError("no database")
        b = self.brain()
        with unittest.mock.patch.object(talk, "PERSONA_BYTES", 10 ** 9):
            self.assertIn("none yet", persona())
            talk.jarvis_desk.memories = lambda store=None: {"orca-terminal": "term_new"}
            self.assertIn("- orca-terminal: term_new\n", persona())
            self.assertEqual(self.notes, [])
            talk.jarvis_desk.memories = broken
            self.assertIn("COULD NOT BE READ", persona())
        self.assertEqual(len(self.notes), 1)
        self.assertIn("no database", self.notes[0])

    def test_a_tidied_conversation_is_told_the_memories_again(self):
        hook = json.loads(talk.SETTINGS)["hooks"]["SessionStart"][0]
        self.assertEqual(hook["matcher"], "compact")
        self.assertTrue(os.access(hook["hooks"][0]["command"].strip("'"), os.X_OK))

    def test_a_persona_over_its_budget_is_said_aloud(self):
        b = self.brain()
        with unittest.mock.patch.object(talk.jarvis_desk, "recalled", lambda *a: ""), unittest.mock.patch.object(talk, "PERSONA_BYTES", 10 ** 9):
            b.open()
            self.assertEqual(self.notes, [])
        with unittest.mock.patch.object(talk.jarvis_desk, "recalled", lambda *a: "x" * talk.PERSONA_BYTES):
            b.block = None
            b.open()
        self.assertEqual(len(self.notes), 1)
        self.assertIn(str(talk.PERSONA_BYTES), self.notes[0])

    def test_second_jarvis_does_not_start(self):
        jarvis = load("jarvis")
        started = []
        jarvis.Monitor = lambda: started.append(1) or untouchable()
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "lock")
            real = getattr(jarvis, "only_one", lambda *a: None)
            jarvis.only_one = lambda: real(path, 0)
            first = real(path, 0)
            for way in (jarvis.alone, jarvis.main):
                with contextlib.redirect_stdout(io.StringIO()), self.assertRaises(SystemExit) as end:
                    way()
                self.assertFalse(end.exception.code, "the launcher would start it again")
            self.assertEqual(started, [])
            first.close()
            real(path, 0).close()

    def test_a_killed_jarvis_leaves_no_lock(self):
        jarvis = load("jarvis")
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "lock")
            code = "import sys, time, importlib.machinery as m, importlib.util as u; sys.dont_write_bytecode = True; sys.path.insert(0, %r); l = m.SourceFileLoader('j', %r); j = u.module_from_spec(u.spec_from_loader('j', l)); l.exec_module(j); held = j.only_one(%r, 0); print('held', flush=True); time.sleep(30)" % (BIN, os.path.join(BIN, "jarvis"), path)
            child = subprocess.Popen([sys.executable, "-c", code], stdout=subprocess.PIPE, text=True)
            self.assertEqual(child.stdout.readline(), "held\n")
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertRaises(SystemExit, jarvis.only_one, path, 0)
            child.kill()
            child.wait()
            child.stdout.close()
            jarvis.only_one(path, 0).close()

    def test_hearing_ends_without_a_word_from_the_engine(self):
        t = self.talk()
        t.mode, t.heard_at = "hearing", time.time() - 3600
        t.behind = lambda work: None
        t.tick()
        self.assertEqual(t.mode, "standby")


class Delivery(Case):
    def test_ask_reports_words_that_were_never_accepted(self):
        b, term = self.brain(), self.terminal
        b.block, term.pane, term.screen = "brain", 1, "❯ hello"
        self.clock()
        self.assertFalse(b.ask("hello"))

    def test_dictation_that_never_ends_is_not_taken_as_sent(self):
        b, term = self.brain(), self.terminal
        b.block, term.pane, b.recording, term.screen = "brain", 1, True, "❯ ▂\n"
        self.clock()
        self.assertIsNone(b.take())
        self.assertEqual(term.keys[-1], (1, "Escape"), "or it would be sent later as well")

    def test_words_left_in_the_line_while_he_works_are_sent_once(self):
        b, term = self.brain(), self.terminal
        b.block, term.pane, b.recording, term.screen = "brain", 1, True, "❯ ▂\n"
        def on_key(key):
            if key == " ":
                term.screen = "✻ Working (esc to interrupt)\n❯ 오늘 일정\n"
        term.on_key = on_key
        self.clock()
        self.assertEqual(b.take(), "오늘 일정")
        self.assertEqual([k for _, k in term.keys].count("Enter"), 1)

    BUSY = "❯ (voice) build it\n⏺ Bash(sleep 14)\n  ⎿  Running…\n%s✽ Pollinating… (2s)\n────\n❯ %s\n────\n  manual mode on · esc to interrupt\n"
    HINT = "Press up to edit queued messages"

    def test_words_queued_while_he_works_were_accepted(self):
        b, term = self.brain(), self.terminal
        b.block, term.pane, term.screen = "brain", 1, self.BUSY % ("", "")
        def on_key(key):
            if key == "Enter":
                term.screen = self.BUSY % ("❯ (voice) and say hello too\n  ⎿  Queued · ctrl+x ctrl+s to send now\n", self.HINT)
        term.on_key = on_key
        self.clock()
        self.assertTrue(b.ask("and say hello too"))
        self.assertEqual([k for _, k in term.keys].count("Enter"), 1, "another Enter would send it at once")

    def test_dictation_queued_while_he_works_is_taken(self):
        b, term = self.brain(), self.terminal
        b.block, term.pane, b.recording, term.screen = "brain", 1, True, "❯ ▂\n"
        def on_key(key):
            if key == " ":
                term.screen = self.BUSY % ("❯ 인사도 해 줘\n  ⎿  Queued · ctrl+x ctrl+s to send now\n", self.HINT)
        term.on_key = on_key
        self.clock()
        self.assertEqual(b.take(), "인사도 해 줘")
        self.assertNotIn("Enter", [k for _, k in term.keys])

    def test_a_slow_terminal_is_not_a_loss(self):
        b, term = self.brain(), self.terminal
        b.block, term.pane, term.screen = "brain", 1, "❯ hello\n"
        self.clock()
        real = b.screen
        b.screen = lambda: "❯ \n" if talk.time.time() > 3 else real()
        self.assertTrue(b.ask("hello"))

    def test_off_while_sending_stays_off(self):
        t = self.talk()
        t.behind = lambda work: None
        t.mode, t.muted = "listening", True
        t.brain.take, t.brain.waiting = lambda: (t.stop(), "")[1], lambda: False
        t.event({"event": "heard", "text": "오늘 일정 뭐야", "cut": ""})
        self.assertEqual(t.mode, "")

    def test_lost_words_are_admitted(self):
        for better in (None, ""):
            t, said = self.talk(), []
            t.behind, t.order = lambda work: None, lambda **what: said.append(what.get("say")) or True
            t.brain.take, t.brain.ask, t.brain.waiting = lambda: better, lambda text: False, lambda: False
            t.mode = "listening"
            t.event({"event": "heard", "text": "오늘 일정 뭐야", "cut": ""})
            self.assertIn("I may have missed that, boss.", said)
            self.assertFalse(t.pending)


class SoundEngine(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.converse = load("converse")

    def setUp(self):
        self.events, self.emit = [], self.converse.emit
        self.converse.emit = lambda event, **more: self.events.append(event)

    def tearDown(self):
        self.converse.emit = self.emit

    def test_dropped_sentence_ends_quietly(self):
        v = self.converse.Voice.__new__(self.converse.Voice)
        v.jobs, v.count, v.worker = {1: queue.Queue()}, 1, None
        v.jobs[1].put("a.wav")
        parts = v.parts(1)
        next(parts)
        v.drop()
        self.assertEqual(list(parts), [])

    def test_turn_ends_when_the_microphone_goes_away(self):
        converse, np = self.converse, self.converse.np
        c = converse.Conversation("/nonexistent")
        left = [np.full(converse.FRAME, 9000, np.int16).tobytes()] * 12
        device = types.SimpleNamespace(stdin=io.BytesIO(), stdout=types.SimpleNamespace(read=lambda n: left.pop() if left else b""), stderr=(),
                                       wait=lambda: 3, returncode=3)
        class Enough(Exception):
            pass
        def stop(seconds):
            raise Enough
        saved = {k: getattr(converse, k) for k in ("Detector", "Owner", "subprocess", "time")}
        converse.Detector, converse.Owner = lambda: lambda frame: .9, lambda: None
        converse.subprocess = types.SimpleNamespace(Popen=lambda *a, **k: device, PIPE=-1)
        converse.time = types.SimpleNamespace(time=time.time, sleep=stop)
        try:
            self.assertRaises(Enough, c.hear)
        finally:
            for name, value in saved.items():
                setattr(converse, name, value)
        self.assertEqual([e for e in self.events if e in ("speech", "ignored")], ["speech", "ignored"])
        self.assertFalse(c.hold)

    def turns(self, drafts, pause):
        converse, np = self.converse, self.converse.np
        c = converse.Conversation("/nonexistent")
        seconds = lambda s: int(s * 16000 / converse.FRAME)
        voice = [.99] * seconds(1) + [0] * seconds(pause) + [.99] * seconds(1) + [0] * seconds(2.5)
        frames, left, whole = iter(voice), [len(voice)], []

        class Sounds:
            def put(self, sound):
                if sound[2]:
                    whole.append(sound)
                elif drafts:
                    c.guess = (sound[5], drafts[min(len(whole), len(drafts) - 1)])

        def read(n):
            left[0] -= 1
            return np.full(converse.FRAME, 900, np.int16).tobytes() if left[0] >= 0 else b""
        saved = {k: getattr(converse, k) for k in ("Detector", "Owner")}
        converse.Detector, converse.Owner = lambda: lambda frame: next(frames), lambda: None
        c.sounds = Sounds()
        try:
            c.frames(types.SimpleNamespace(read=read))
        finally:
            for name, value in saved.items():
                setattr(converse, name, value)
        return len(whole)

    def test_a_muted_microphone_is_told_and_kept(self):
        converse, np = self.converse, self.converse.np
        told, tried, saved = [], [], {k: getattr(converse, k) for k in ("Detector", "Owner", "subprocess", "time")}
        converse.emit = lambda event, **more: told.append((event, more.get("on"))) if event != "level" else None
        c = converse.Conversation("/nonexistent")
        quiet, noise = [np.full(converse.FRAME, v, np.int16).tobytes() for v in (0, 40)]
        sound = iter([noise] * 10 + [quiet] * 400 + [noise] * 10 + [quiet] * 100 + [noise] * 5)
        device = types.SimpleNamespace(stdin=io.BytesIO(), stdout=types.SimpleNamespace(read=lambda n: next(sound, b"")), stderr=(), wait=lambda: 3, returncode=3,
                                       kill=lambda: self.fail("a muted microphone is not swapped for another"))

        class Enough(Exception):
            pass

        def stop(seconds):
            raise Enough
        converse.Detector, converse.Owner = lambda: lambda frame: 0, lambda: None
        converse.subprocess = types.SimpleNamespace(Popen=lambda *a, **k: tried.append(k["env"].get("JARVIS_SKIP_USB")) or device, PIPE=-1)
        converse.time = types.SimpleNamespace(time=time.time, sleep=stop)
        try:
            self.assertRaises(Enough, c.hear)
        finally:
            for name, value in saved.items():
                setattr(converse, name, value)
        self.assertEqual((told, tried), ([("deaf", True), ("deaf", False)], [None]))

    def test_silence_sent_while_he_speaks_is_not_a_muted_microphone(self):
        converse, np = self.converse, self.converse.np
        told, saved = [], {k: getattr(converse, k) for k in ("Detector", "Owner", "emit")}
        quiet, noise = [np.full(converse.FRAME, v, np.int16).tobytes() for v in (0, 40)]
        for now, want in (("A long answer.", []), ("", [True, False])):
            told.clear()
            c = converse.Conversation("/nonexistent")
            c.now, sound = now, iter([noise] * 5 + [quiet] * 400 + [noise] * 5)
            converse.emit = lambda event, **more: told.append(more["on"]) if event == "deaf" else None
            converse.Detector, converse.Owner = lambda: lambda frame: 0, lambda: None
            try:
                c.frames(types.SimpleNamespace(read=lambda n: next(sound, b"")))
            finally:
                for name, value in saved.items():
                    setattr(converse, name, value)
            self.assertEqual(told, want)

    def test_whisper_words_also_decide_when_a_sentence_is_over(self):
        self.assertEqual(self.turns(["모델 터보 말고 그냥", "원래대로 돌리자"], 1.0), 1)
        self.assertEqual(self.turns(["오늘 일정 알려줘"], 1.0), 2)
        self.assertEqual(self.turns(["모델 터보 말고 그냥"], 1.8), 2, "nobody is waited for without end")
        self.assertEqual(self.turns([], 1.8), 2, "a draft that never comes does not hold the turn")


class Microphone(Case):
    """The microphone is a matter apart from being awake."""

    def awake(self, mode="listening", input="voice"):
        t, told, did = self.talk(), [], []
        t.behind = lambda work: work()
        t.captions = t.watch = lambda: None
        t.order = lambda **what: told.append(what) or True
        t.brain.drop, t.brain.dictate = lambda: did.append("drop"), lambda: did.append("dictate")
        t.brain.take, t.brain.ask = lambda: None, lambda *a: did.append("ask %s" % a[0]) or True
        t.input, t.mode, t.heard_at = input, mode, time.time()
        del told[:]
        return t, told, did

    def mics(self, told):
        return [o["mic"] for o in told if "mic" in o]

    def test_mute_while_listening_leaves_him_awake(self):
        for mode, pending, after in (("listening", False, "listening"), ("hearing", False, "listening"), ("hearing", True, "thinking"),
                                     ("thinking", True, "thinking"), ("speaking", False, "speaking"), ("standby", False, "standby")):
            with self.subTest(mode=mode, pending=pending):
                t, told, did = self.awake(mode)
                t.pending = pending
                t.set_mic(muted=True)
                t.dictate()
                self.assertEqual((t.mode, self.mics(told), did), (after, ["closed"], ["drop"]))
                self.assertFalse([o for o in told if "hush" in o], "what he is saying goes on")
                t.event({"event": "speech", "over": False})
                self.assertEqual(t.mode, after, "a turn that was on its way changes nothing")

    def test_muted_he_still_takes_typing_and_speaks(self):
        t, told, did = self.awake("standby")
        t.set_mic(muted=True)
        t.typed("내일 일정 알려줘")
        t.reply("Nothing tomorrow, boss.")
        self.assertIn("ask 내일 일정 알려줘", did)
        self.assertIn({"say": "Nothing tomorrow, boss."}, told)
        self.assertNotIn("dictate", did)

    def test_the_key_talks_only_in_push_to_talk_and_unmuted(self):
        for input, muted, told_mic in (("voice", False, []), ("ptt", True, []), ("ptt", False, ["held", "released"])):
            t, told, _ = self.awake("standby", input)
            t.mic_muted = muted
            t.click("talk")
            t.click("talk")
            t.click("release")
            self.assertEqual(self.mics(told), told_mic, (input, muted))
            self.assertEqual(t.mode, "listening" if told_mic else "standby")

    def test_release_during_recognition(self):
        t, told, did = self.awake("standby", "ptt")
        t.press()
        t.event({"event": "speech", "over": False})
        t.release()
        self.assertEqual(t.mode, "hearing", "the words are still being read")
        t.event({"event": "heard", "text": "오늘 일정 뭐야", "cut": ""})
        self.assertEqual((t.mode, t.pending, "ask 오늘 일정 뭐야" in did), ("thinking", True, True))
        self.assertNotIn("dictate", did, "dictation would record with the key up")

    def test_a_tap_with_nothing_in_it_is_forgotten(self):
        t, _, did = self.awake("standby", "ptt")
        t.press()
        t.event({"event": "speech", "over": False})
        t.release()
        t.event({"event": "nothing"})
        self.assertEqual((t.mode, did), ("listening", []))

    def test_mute_or_sleep_lets_go_of_the_key(self):
        for end in (lambda t: t.set_mic(muted=True), lambda t: t.stop(), lambda t: t.set_mic(input="voice")):
            t, _, _ = self.awake("listening", "ptt")
            t.press()
            end(t)
            self.assertFalse(t.held)

    def test_the_engine_starts_with_the_microphone_as_it_was_left(self):
        started = []
        talk.subprocess.Popen = lambda *a, **k: started.append(k["env"]["JARVIS_MICROPHONE"]) or Engine()
        for input, muted in (("voice", False), ("ptt", False), ("ptt", True)):
            t = self.talk()
            t.input, t.mic_muted = input, muted
            t.start_engine(t.run)
        self.assertEqual(started, ["open", "released", "closed"])

    def test_settings_outlive_a_restart_and_never_put_him_to_sleep(self):
        jarvis = load("jarvis")
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "mic.json")
            def fresh():
                t = self.talk()
                t.start = lambda run: None
                jarvis.wake(t, path)
                return t
            t = fresh()
            self.assertEqual((t.mode, t.input, t.mic_muted), ("waking", "voice", False))
            jarvis.mic(t, "ptt", path)
            jarvis.mic(t, "mute", path)
            t = fresh()
            self.assertEqual((t.mode, t.input, t.mic_muted), ("waking", "ptt", True))
            os.remove(path)
            open(os.path.join(folder, "mic-off"), "w").close()
            self.assertEqual((fresh().mic_muted, fresh().mode), (True, "waking"), "the old marker now means muted")

    def test_the_microphone_button_wakes_him(self):
        jarvis = load("jarvis")
        with tempfile.TemporaryDirectory() as folder:
            t = self.talk()
            t.start, t.mic_muted = lambda run: None, True
            jarvis.mic(t, "mute", os.path.join(folder, "mic.json"))
            self.assertEqual((t.mode, t.mic_muted), ("waking", False))


class EngineMicrophone(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.converse = load("converse")

    def run_frames(self, script, device_off=False, saying=()):
        """script: what the microphone is set to before each frame is read."""
        converse, np = self.converse, self.converse.np
        events, left = [], list(script)
        c = converse.Conversation("/nonexistent")
        c.device_off = device_off
        c.todo.extend(saying)
        c.order = lambda line: None
        loud = np.full(converse.FRAME, 9000, np.int16).tobytes()

        def read(n):
            if not left:
                return b""
            c.mic = left.pop(0)
            return loud
        with unittest.mock.patch.multiple(converse, emit=lambda event, **more: events.append(event), Detector=lambda: lambda frame: 0.0,
                                          Owner=lambda: types.SimpleNamespace(is_speaking=lambda sound: True)):
            swap = c.frames(types.SimpleNamespace(read=read))
        turns = []
        while not c.sounds.empty():
            turns.append(c.sounds.get())
        return [e for e in events if e != "level"], turns, swap, c

    def test_words_so_far_are_captioned_before_the_voice_is_known(self):
        converse, np, events = self.converse, self.converse.np, []

        class Stop(Exception):
            pass
        c = converse.Conversation("/nonexistent")
        c.resting = False
        queued = [(np.zeros(16000, np.float32), "", False, (), {}, None)]

        def get():
            if not queued:
                raise Stop
            return queued.pop()
        c.sounds = types.SimpleNamespace(get=get, queue=collections.deque())
        heard = {"segments": [{"text": " 내가 말하는 게", "avg_logprob": -.2, "no_speech_prob": 0}]}
        asked = []
        whisper = types.SimpleNamespace(transcribe=lambda sound, **more: asked.append(more["path_or_hf_repo"]) or heard)
        stranger = types.SimpleNamespace(is_speaking=lambda sound: False)
        with unittest.mock.patch.dict(sys.modules, mlx_whisper=whisper), unittest.mock.patch.multiple(
                converse, Owner=lambda: stranger, Name=lambda: lambda sound: 0,
                emit=lambda event, **more: events.append((event, more))), self.assertRaises(Stop):
            c.listener()
        self.assertIn(("words", {"text": "내가 말하는 게"}), events)
        self.assertEqual(asked[-1], converse.NAME_MODEL, "captions use the fast model")

    def test_a_quiet_frame_does_not_lose_a_caption(self):
        converse, np = self.converse, self.converse.np
        c = converse.Conversation("/nonexistent")
        c.hold, c.resting = True, False
        turns = converse.Turns()
        turns.kept, sent = [], 0
        for n in range(1, 101):
            turns.kept.append(np.zeros(converse.FRAME, np.float32))
            if n % converse.PARTIAL_FRAMES:    # every 25th frame is a quiet one, where no caption is asked for
                c.partial(turns, "")
            while not c.sounds.empty():
                c.sounds.get()
                sent += 1
        self.assertEqual(sent, 3)

    def test_a_voice_turn_says_when_the_owner_stopped(self):
        converse, np = self.converse, self.converse.np
        c = converse.Conversation("/nonexistent")
        c.order = lambda line: None
        sure = [.9] * 20 + [0] * 60
        frames = [np.zeros(converse.FRAME, np.int16).tobytes()] * len(sure)
        with unittest.mock.patch.multiple(converse, emit=lambda event, **more: None, Detector=lambda: lambda frame: sure.pop(0),
                                          Owner=lambda: types.SimpleNamespace(is_speaking=lambda sound: True)):
            c.frames(types.SimpleNamespace(read=lambda n: frames.pop() if frames else b""))
        self.assertAlmostEqual(time.time() - c.ended_at, converse.LONG_FRAMES * converse.FRAME / 16000, delta=.2)

    def test_the_owner_known_late_still_interrupts_him(self):
        converse, np, events = self.converse, self.converse.np, []
        c = converse.Conversation("/nonexistent")
        c.todo.append("A long answer.")
        c.now = "A long answer."
        c.order = lambda line: None
        frames = [np.zeros(converse.FRAME, np.int16).tobytes()] * 230    # 7 s of speech over him
        with unittest.mock.patch.multiple(converse, emit=lambda event, **more: events.append(event), Detector=lambda: lambda frame: .9,
                                          Owner=lambda: types.SimpleNamespace(is_speaking=lambda sound: len(sound) > 6 * 16000)):
            c.frames(types.SimpleNamespace(read=lambda n: frames.pop() if frames else b""))
        self.assertIn("speech", events)
        self.assertTrue(c.hold)

    def over_him(self, frames, alike, mine=lambda sound: False, sure=lambda: .9):
        converse, np, events, orders = self.converse, self.converse.np, [], []
        c = converse.Conversation("/nonexistent")
        c.todo.append("A long answer.")
        c.now = "A long answer."
        c.order = lambda line: orders.append((frames - len(left), line))
        left = [np.zeros(converse.FRAME, np.int16).tobytes()] * frames
        owner = types.SimpleNamespace(is_speaking=mine, alike=alike)
        with unittest.mock.patch.multiple(converse, emit=lambda event, **more: events.append(event),
                                          Detector=lambda: lambda frame: sure(), Owner=lambda: owner):
            c.frames(types.SimpleNamespace(read=lambda n: left.pop() if left else b""))
        return c, [e for e in events if e != "level"], orders

    def test_a_voice_over_him_pauses_at_once(self):
        c, events, orders = self.over_him(12, .4)
        self.assertEqual((orders, events), ([(converse_start := self.converse.START_BARGE, "pause")], []), "before any voice check")

    def test_a_voice_unlike_the_owner_s_lets_him_go_on(self):
        c, events, orders = self.over_him(80, .1)
        self.assertEqual(([line for _, line in orders], events, c.hold), (["pause", "resume"], [], False))

    def test_a_pause_for_someone_else_ends_without_a_word(self):
        c, events, orders = self.over_him(12, .4)
        with unittest.mock.patch.object(self.converse, "emit", lambda event, **more: events.append(event)):
            c.settle("", "A long answer.", False)
        self.assertEqual((events, c.hold, orders[-1][1]), ([], False, "resume"))

    def test_one_weaker_frame_does_not_start_the_count_again(self):
        turns, frame = self.converse.Turns(), self.converse.np.zeros(self.converse.FRAME)
        found = [turns.feed(frame, sure, True) for sure in (.9, .9, .9, .55, .9, .9, .9, .9)]
        self.assertEqual(found[-1], "start")

    def test_letting_go_of_the_key_sends_what_was_said(self):
        events, turns, _, c = self.run_frames(["held"] * 20 + ["released"] * 5)
        self.assertEqual(events, ["speech"])
        self.assertEqual([(len(t[0]) // self.converse.FRAME, t[2]) for t in turns], [(20, True)], "nothing after the release is taken")
        self.assertFalse(c.hold and not turns)

    def test_a_tap_sends_nothing(self):
        events, turns, _, c = self.run_frames(["held"] * 3 + ["released"] * 3)
        self.assertEqual((events, turns, c.hold), (["speech", "nothing"], [], False))

    def test_muting_throws_the_unfinished_turn_away(self):
        events, turns, swap, c = self.run_frames(["held"] * 20 + ["closed"] * 5)
        self.assertEqual((events, turns, c.hold, swap), (["speech", "nothing"], [], False, True))

    def test_the_device_is_opened_and_closed_between_sentences_only(self):
        self.assertTrue(self.run_frames(["closed"])[2])
        self.assertTrue(self.run_frames(["open"], device_off=True)[2])
        self.assertFalse(self.run_frames(["closed"] * 3, device_off=True)[2])
        self.assertFalse(self.run_frames(["released"] * 3)[2])
        self.assertFalse(self.run_frames(["closed"] * 3, saying=["Still talking."])[2])

    def test_words_without_a_sound_device_are_not_lost_in_silence(self):
        c, told = self.converse.Conversation("/tmp"), []
        with unittest.mock.patch.object(self.converse, "emit", lambda event, **more: told.append((event, more["text"]))):
            c.deserted = True
            c.say("Two meetings, boss.")
        self.assertEqual([event for event, _ in told], ["error"])
        self.assertIn("Two meetings, boss.", told[0][1])

    def test_without_a_usable_microphone_he_can_still_speak(self):
        converse, launched, events = self.converse, [], []

        class Enough(Exception):
            pass

        def duplex(*a, **k):
            launched.append(k["env"].get("JARVIS_NOMIC", ""))
            if launched[-1]:
                raise Enough
            return types.SimpleNamespace(stdin=io.BytesIO(), stdout=None, stderr=(), wait=lambda: 1, terminate=lambda: None)
        c = converse.Conversation("/nonexistent")
        c.frames = lambda stream: None
        with unittest.mock.patch.object(converse.subprocess, "Popen", duplex), unittest.mock.patch.object(converse.time, "sleep", lambda s: None), \
                unittest.mock.patch.object(converse, "emit", lambda event, **more: events.append(event)):
            self.assertRaises(Enough, c.hear)
        self.assertEqual(launched, [""] * converse.GIVE_UP_AFTER + ["1"])
        self.assertEqual((events, c.deserted), (["error", "deaf"], False))


class Silence(Case):
    """The owner can always see why no answer comes."""

    def awake(self):
        t = self.talk()
        t.behind = lambda work: self.later.append(work)
        t.order = lambda **what: self.said.append(what) or True
        self.later, self.said = [], []
        t.mode = "listening"
        del self.shown[:], self.said[:]
        return t

    def passed(self):
        return sum("pass" in e for e in self.shown)

    def test_a_strange_voice_is_seen_to_be_ignored(self):
        t = self.awake()
        for event in ({"event": "speech", "over": False}, {"event": "stranger"}):
            t.event(event)
        self.assertEqual((t.mode, self.passed(), self.said), ("listening", 1, []))

    def test_at_rest_only_a_strange_voice_that_calls_him_is_told(self):
        for named, shown in ((False, 0), (True, 1)):
            t = self.awake()
            t.mode = "standby"
            t.event({"event": "stranger", "named": named})
            self.assertEqual((t.mode, self.passed()), ("standby", shown))

    def test_a_strange_voice_does_not_cover_the_owner_s_question(self):
        t = self.awake()
        t.pending = True
        t.event({"event": "stranger"})
        self.assertEqual((t.mode, self.passed()), ("thinking", 0))

    def test_words_not_understood_are_told(self):
        t = self.awake()
        t.event({"event": "speech", "over": False})
        t.event({"event": "ignored", "text": ""})
        self.assertEqual(self.said, [{"say": talk.PARDON}])
        t = self.awake()
        t.mode = "speaking"
        t.event({"event": "ignored", "text": "응"})
        self.assertEqual(self.said, [], "a nod while he speaks is not a question")

    def test_a_muted_microphone_is_seen(self):
        t = self.awake()
        modes = lambda: [e["mode"] for e in self.shown if "mode" in e]
        t.event({"event": "deaf", "on": True})
        self.assertEqual((modes()[-1], self.said), ("deaf", []))
        t.event({"event": "speaking"})
        self.assertEqual(modes()[-1], "speaking", "he can still speak")
        t.event({"event": "quiet"})
        self.assertEqual((t.mode, modes()[-1]), ("listening", "deaf"))
        t.event({"event": "deaf", "on": False})
        self.assertEqual(modes()[-1], "listening")

    def typing(self, mode, deaf=False, muted=False):
        t, asked = self.awake(), []
        t.mode, t.deaf, t.muted = mode, deaf, muted
        t.brain.ask = lambda text, kind="voice": asked.append((kind, text)) or True
        t.brain.take = lambda: None
        t.behind = lambda work: work() if work.__name__ == "<lambda>" else None
        del self.shown[:], self.said[:]
        t.click("type 오늘 회의 몇 개야?")
        return t, asked

    def test_typed_words_reach_the_brain_in_every_state(self):
        for mode, deaf in (("standby", False), ("standby", True), ("listening", True), ("", False)):
            t, asked = self.typing(mode, deaf)
            self.assertEqual(asked, [("typed", "오늘 회의 몇 개야?")], mode)
            self.assertTrue(t.pending)
            self.assertEqual([e["mode"] for e in self.shown if "mode" in e][-1], "thinking")
            self.assertEqual(bool(t.mode), bool(mode), "typing does not switch the microphone on")

    def test_a_pasted_picture_reaches_the_brain_as_a_path_and_never_approves(self):
        for mode, words in (("listening", "승인"), ("", "승인"), ("standby", "")):
            t, asked, pressed = self.talk(), [], []
            t.behind, t.order, t.watch = lambda work: work(), lambda **what: True, lambda: None
            t.brain.ask = lambda text, kind="voice": asked.append((kind, text)) or True
            t.brain.drop = t.brain.dictate = lambda: None
            t.brain.take = lambda: self.fail("dictation must not replace a message with a picture")
            t.mode, t.on_answer = mode, lambda yes, card: pressed.append(yes)
            t.card = talk.Request("rm -r build")
            t.light.ticket, t.light.shown_at = 7, 0
            for line in ("seen 7", "image /tmp/a b.png", "type " + words):
                t.click(line.strip())
            self.assertEqual(asked, [("typed", (words + " [image: /tmp/a b.png]").strip())], mode)
            self.assertEqual((pressed, t.seen, t.image), ([], 0, ""), mode)

    def test_a_typed_question_is_answered_on_screen_when_the_sound_is_off(self):
        for mode in ("standby", ""):
            t, _ = self.typing(mode, muted=True)
            t.brain.more = False
            t.reply("Two, boss.\nKO: 두 개입니다, 보스.")
            self.assertIn({"who": "jarvis", "text": "Two, boss.", "ko": "두 개입니다, 보스."}, self.shown)
            self.assertFalse(t.pending)
            self.assertNotEqual([e["mode"] for e in self.shown if "mode" in e][-1], "thinking")

    def test_an_answer_while_switched_off_keeps_him_in_sight(self):
        t, _ = self.typing("")
        t.aloud = lambda text: None
        t.brain.more = False
        t.pending = False
        t.speak_up("Two, boss.", "두 개입니다, 보스.")
        self.assertEqual([e["mode"] for e in self.shown if "mode" in e][-2:], ["speaking", "off"])

    def test_empty_typing_does_nothing(self):
        t, asked = self.typing("standby")
        del asked[:]
        t.click("type   ")
        self.assertEqual(asked, [])

    def test_work_after_the_first_words_still_counts_as_thinking(self):
        t = self.awake()
        t.pending, t.mode, t.watches = True, "thinking", 1
        t.brain.early = lambda: "Let me check, boss."
        t.speak_early(1)
        t.event({"event": "speaking"})
        t.event({"event": "quiet"})
        self.assertEqual((t.mode, t.pending), ("thinking", True), "the transcript has not said that the answer is complete")
        t.brain.more = True
        t.reply("Let me check, boss.")
        self.assertEqual((t.mode, t.pending), ("thinking", True))
        t.brain.more = False
        t.reply("All clear, boss.")
        self.assertFalse(t.pending)

    def test_an_answer_that_goes_on_is_watched_again(self):
        t = self.awake()
        t.brain.more = True
        t.reply("Let me check, boss.")
        self.assertTrue(t.pending)
        self.assertEqual(t.mode, "thinking", "waiting for an answer is never shown as listening")
        self.assertIn(t.watch, self.later)

    def test_a_pending_answer_survives_what_shows_listening(self):
        def press(t):
            t.input, t.mode = "ptt", "standby"
            t.press()
        ways = {"name": lambda t: t.heard("자비스", ""), "screen action": lambda t: t.heard("크게", ""),
                "recorded question": lambda t: t.written(talk.Written.DIRECT), "talk key": press}
        lab, talk.lab = talk.lab, lambda order: True
        self.addCleanup(setattr, talk, "lab", lab)
        for way, act in ways.items():
            with self.subTest(way):
                t, told = self.awake(), []
                t.alarm, t.brain.working = told.append, lambda: False
                t.pending = way != "recorded question"
                act(t)
                self.assertEqual((t.mode, t.pending), ("thinking", True))
                self.assertIn(t.watch, self.later)
                t.heard_at -= talk.FOLLOW_SECONDS + 1
                t.tick()
                self.assertEqual((t.mode, len(told)), ("standby", 1), "giving up is told")


class SpareBrain(Case):
    really_needed = staticmethod(talk.jarvis_spare.Spare.needed)

    def offline(self, screen="❯ "):
        b = self.brain()
        talk.tmux.screen, talk.tmux.pane, b.block = screen, 1, "brain"
        b.said, b.asked = [], []
        b.on_reply = lambda text: b.said.append((text, b.more, b.beating, b.working()))
        b.spare.needed = lambda: True
        b.spare.ask = lambda text, since: b.asked.append(text)
        return b

    def test_a_question_without_internet_goes_to_the_spare_brain_only(self):
        b = self.offline()
        self.assertTrue(b.ask("오늘 일정 뭐야"))
        self.assertEqual(b.asked, ["오늘 일정 뭐야"])
        self.assertNotIn("(voice) 오늘 일정 뭐야", str(talk.tmux.keys))

    def test_dictation_without_internet_leaves_the_question_to_ask(self):
        b = self.offline()
        b.recording = True
        self.assertIsNone(b.take())
        self.assertFalse(b.recording)

    def test_a_heartbeat_without_internet_is_dropped(self):
        b = self.offline()
        self.assertTrue(b.ask("It is noon.", "heartbeat"))
        self.assertEqual(b.asked, [])

    def test_claude_is_stopped_so_that_one_question_gets_one_answer(self):
        b = self.offline("✻ Working… (esc to interrupt)\n❯ ")
        b.ask("다른 질문")
        self.assertIn("Escape", str(talk.tmux.keys))

    def test_stopping_waits_for_the_hand_on_the_keys(self):
        b = self.offline("✻ Working… (esc to interrupt)\n❯ ")
        with b.hands:
            stopping = threading.Thread(target=b.halt)
            stopping.start()
            stopping.join(.2)
            self.assertNotIn("Escape", str(talk.tmux.keys))
        stopping.join(5)
        self.assertIn("Escape", str(talk.tmux.keys))

    def test_a_slow_errand_store_does_not_hold_the_clock(self):
        go, kept = threading.Event(), []
        talk.errands_seen.clear()
        self.addCleanup(talk.errands_seen.clear)
        slow = types.SimpleNamespace(run=lambda *a, **k: go.wait(5) and types.SimpleNamespace(stdout="[1]"), DEVNULL=None, SubprocessError=subprocess.SubprocessError)
        with unittest.mock.patch.object(talk, "subprocess", slow), unittest.mock.patch.object(talk.jarvis_desk, "back_up", kept.append):
            self.assertEqual([talk.beat_seconds("x"), talk.beat_seconds("x"), kept], [talk.BEAT_SECONDS, talk.BEAT_SECONDS, []])
            go.set()
            with talk.errands_reading:
                self.assertEqual((kept, talk.errands_seen["x"][1]), (["x"], talk.ERRAND_BEAT_SECONDS))

    def test_the_last_answer_ends_the_waiting(self):
        b = self.offline()
        b.beating, asked = True, b.spare.take("안녕")
        b.spare.tell("One moment.", asked, True)
        b.spare.tell("Hello, boss.", asked, False)
        self.assertEqual(b.said, [("One moment.", True, False, True), ("Hello, boss.", False, False, False)])

    def test_stop_silences_a_local_answer(self):
        b = self.offline()
        asked = b.spare.take("안녕")
        b.interrupt()
        b.spare.tell("late", asked, False)
        self.assertEqual((b.said, b.working()), ([], False))

    def test_two_questions_without_internet_get_two_answers(self):
        said, first = [], threading.Event()
        spare = talk.jarvis_spare.Spare(lambda text, more: said.append((text, more, spare.busy)), self.fail, None)
        spare.up, spare.rest_later, spare.system = lambda: True, lambda: None, lambda: ""
        spare.post = lambda messages: first.wait(5) and {"content": "to " + messages[-1]["content"].split("\n")[0]}
        spare.ask("one")
        while not spare.lock.locked():
            time.sleep(.001)
        spare.ask("two")
        first.set()
        end = time.time() + 5
        while len(said) < 2 and time.time() < end:
            time.sleep(.01)
        self.assertEqual(said, [("to one", True, True), ("to two", False, False)])

    def test_an_answer_of_the_spare_brain_that_breaks_off_is_told(self):
        for fault in (http.client.IncompleteRead(b"{"), AttributeError("no message")):
            said, wrong = [], []
            spare = talk.jarvis_spare.Spare(lambda text, more: said.append(text), wrong.append, None)
            spare.up, spare.rest_later, spare.system = lambda: True, lambda: None, lambda: ""
            spare.post = unittest.mock.Mock(side_effect=fault)
            spare.answer_now("안녕")
            self.assertEqual((said, len(wrong), spare.busy), ([talk.jarvis_spare.FAILED], 1, False))

    def test_a_timer_rings_without_ending_the_waiting_for_an_answer(self):
        for stopped in (False, True):
            t, rung = self.talk(), []
            t.aloud, t.mode, t.pending, t.stopped = rung.append, "thinking", True, stopped
            t.quiet_until = time.time() + 60
            t.brain.more = True
            before = t.mode, t.pending, t.stopped, t.brain.more
            t.brain.spare.on_bell(talk.jarvis_spare.TIME_UP)
            self.assertEqual((len(rung), (t.mode, t.pending, t.stopped, t.brain.more)), (1, before))
            self.assertNotIn("KO:", rung[0])

    def test_a_ringing_timer_uses_the_bell_and_not_the_answer(self):
        rung, said = [], []
        spare = talk.jarvis_spare.Spare(lambda text, more: said.append(text), said.append, rung.append)
        spare.use({"name": "timer", "arguments": '{"minutes": 0.0005}'})
        time.sleep(.2)
        self.assertEqual((rung, said), ([talk.jarvis_spare.TIME_UP], []))

    def spare(self):
        return talk.jarvis_spare.Spare(lambda text, more: None, lambda text: None, lambda text: None)

    def test_an_app_is_opened_by_name_and_never_by_path(self):
        with unittest.mock.patch.object(talk.jarvis_spare.subprocess, "run") as run:
            for name in ("/tmp/x.command", "file:///tmp/x.command", "../x.command"):
                self.assertIn("not a path", self.spare().use({"name": "open_app", "arguments": '{"name": "%s"}' % name}))
            run.assert_not_called()

    def test_an_engine_that_dies_is_noticed_at_once(self):
        spare, began = self.spare(), time.time()
        with tempfile.TemporaryDirectory() as folder, unittest.mock.patch.multiple(talk.jarvis_spare, ENGINE="/usr/bin/false", DATA=folder):
            spare.ready = lambda: False
            with self.assertRaises(RuntimeError):
                spare.start()
        self.assertLess(time.time() - began, 5)

    def test_the_engine_ends_with_jarvis(self):
        with tempfile.TemporaryDirectory() as folder:
            engine = os.path.join(folder, "engine")
            with open(engine, "w") as f:
                f.write("#!/bin/sh\necho $$ > %s/pid\nexec sleep 30\n" % folder)
            os.chmod(engine, 0o755)
            spare = self.spare()
            with unittest.mock.patch.multiple(talk.jarvis_spare, ENGINE=engine, DATA=folder):
                spare.ready = lambda: os.path.exists(folder + "/pid") and os.path.getsize(folder + "/pid") > 0
                spare.start()
            self.assertIsNone(spare.process.poll())
            pid = int(open(folder + "/pid").read())
            spare.close()
            with self.assertRaises(ProcessLookupError):
                os.kill(pid, 0)

    def test_a_slow_check_is_trusted_from_its_end(self):
        needed, spare, checks = self.really_needed, self.spare(), []
        with unittest.mock.patch.multiple(talk.jarvis_spare, TRUST_SECONDS=.2, installed=lambda: True, online=lambda: checks.append(time.sleep(.3))):
            self.assertTrue(needed(spare) and needed(spare))
        self.assertEqual(len(checks), 1)

    def test_the_model_rests_after_a_stopped_answer(self):
        spare = talk.jarvis_spare.Spare(lambda text, more: None, lambda text: None, lambda text: None)
        spare.up = lambda: True
        spare.post = lambda messages: spare.stop() or {"content": "late"}
        spare.answer_now("x")
        self.assertTrue(spare.sleep and spare.sleep.is_alive())
        spare.sleep.cancel()

    def test_an_old_approval_is_not_shown_during_a_local_answer(self):
        b = self.offline(ASK)
        self.assertIsNotNone(b.question())
        b.spare.take("안녕")
        self.assertIsNone(b.question())


class Sessions(unittest.TestCase):
    def test_jarvis_is_not_tied_to_the_pane_that_started_it(self):
        with unittest.mock.patch.dict(os.environ, {"REX_BLOCK": "block:x", "REX_SESSION": "session:x"}):
            load("jarvis").see_every_session()
            self.assertNotIn("REX_BLOCK", os.environ)
            self.assertNotIn("REX_SESSION", os.environ)


class Types(unittest.TestCase):
    @unittest.skipUnless(shutil.which("uvx"), "uvx is not installed")
    def test_every_outcome_is_handled(self):
        done = subprocess.run([os.path.join(os.path.dirname(os.path.realpath(__file__)), "types")], capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)


class Silent(Case):
    """Failures that used to end a thread or a feature without a word."""

    def told(self):
        t, alarms = self.talk(), []
        t.alarm = alarms.append
        return t, alarms

    def test_one_bad_entry_does_not_stop_the_answers(self):
        t, alarms = self.told()
        said = []

        def reply(text):
            if text == "end":
                t.brain.session = None
            said.append(text)
        t.brain.on_reply, t.brain.session = reply, "brain"
        wrote = lambda text: json.dumps({"type": "assistant", "message": {"content": [{"type": "text", "text": text}]}})
        with tempfile.NamedTemporaryFile("wb", suffix=".jsonl") as f:
            f.write(b'[1]\n\xff\xfe\n' + (wrote("end") + "\n").encode())
            f.flush()
            talk.Brain.follow(t.brain, f.name, "brain")
        self.assertEqual(said, ["end"])
        self.assertTrue(alarms)

    def test_a_surprising_event_does_not_deafen_him(self):
        t, alarms = self.told()
        engine = Engine()
        engine.stdout = ['{"no": "event"}\n', '{"event": "ready"}\n']
        t.mode, t.engine, heard = "waking", engine, []
        t.engine_died = lambda *a: heard.append(t.mode)
        talk.Talk.events(t, engine)
        self.assertEqual(heard, ["standby"])
        self.assertTrue(alarms)

    def test_work_in_the_background_that_breaks_is_told(self):
        t, alarms = self.told()
        t.behind(lambda: {}["gone"])
        for _ in range(100):
            if alarms:
                break
            time.sleep(.01)
        self.assertIn("gone", "".join(alarms))

    def test_an_engine_that_cannot_come_back_is_off_and_told(self):
        t, alarms = self.told()
        self.clock()
        t.mode, t.engine = "standby", Engine()

        def gone(run):
            raise FileNotFoundError("converse")
        t.start_engine = gone
        t.engine_died()
        self.assertEqual(t.mode, "")
        self.assertIn("converse", "".join(alarms))

    def test_an_answer_that_never_came_is_told(self):
        t, alarms = self.told()
        t.brain.working = lambda: False
        t.mode, t.pending, t.heard_at = "thinking", True, time.time() - talk.FOLLOW_SECONDS - 1
        t.tick()
        self.assertEqual((t.mode, len(alarms)), ("standby", 1))

    def test_one_failed_button_leaves_the_others_working(self):
        pressed, failed = [], []

        def click(what):
            if what == "log":
                raise subprocess.TimeoutExpired("lab", 20)
            pressed.append(what)
        talk.Light(click, failed.append).clicks(types.SimpleNamespace(stdout=["log\n", "mute\n"]))
        self.assertEqual((pressed, len(failed)), (["mute", "release"], 1))

    def test_a_hologram_that_cannot_start_is_told_once(self):
        def gone(*a, **k):
            raise FileNotFoundError("hologram")
        talk.subprocess.Popen = gone
        failed = []
        light = talk.Light(on_fail=failed.append)
        light.on_fail = lambda text: failed.append(text) or show(light, text=text)
        show = next(value for module, name, value in self.saved if name == "show")
        show(light, mode="standby")
        show(light, level=1)
        self.assertEqual(len(failed), 1)

    def test_the_first_show_of_the_microphone_does_not_crash(self):
        sent = []
        pipe = types.SimpleNamespace(write=sent.append)
        talk.subprocess.Popen = lambda *a, **k: types.SimpleNamespace(stdin=pipe, stdout=[], poll=lambda: None)
        show = next(value for module, name, value in self.saved if name == "show")
        light = talk.Light()
        light.stays = True
        show(light, mic={"input": "voice", "muted": False})
        show(light, mic={"input": "ptt", "muted": False})
        self.assertEqual(json.loads(sent[-1])["mic"]["input"], "ptt")

    def test_a_backup_that_fails_does_not_keep_the_brain_shut(self):
        b = self.brain()

        def full():
            raise OSError("disk full")
        b.keep_notes = full
        with unittest.mock.patch.object(talk.Brain, "notes_ready", lambda self: None):
            b.open()
        self.assertEqual(b.block, "brain")
        self.assertIn("disk full", "".join(self.notes))

    def monitor(self):
        jarvis = load("jarvis")
        m = jarvis.Monitor.__new__(jarvis.Monitor)
        m.warned, m.log, m.agents, self.alarms = {}, [], {}, []
        m.note = self.notes.append
        m.talk = types.SimpleNamespace(light=types.SimpleNamespace(show=lambda **what: self.alarms.append(what.get("text"))))
        return jarvis, m

    def test_a_hung_ioreg_does_not_end_the_watch_over_agents(self):
        jarvis, m = self.monitor()

        def hung():
            raise subprocess.TimeoutExpired("ioreg", 8)
        with unittest.mock.patch.object(jarvis.jarvis_talk, "seconds_away", hung), unittest.mock.patch.object(jarvis.time, "sleep", lambda s: None):
            m.pause()

    def test_with_the_sound_off_a_waiting_agent_is_shown_instead_of_lost(self):
        jarvis, m = self.monitor()
        m.manners, m.muted, m.speak = jarvis.Manners(), True, lambda line: self.fail("spoke with the sound off")
        m.talk.mode = "standby"
        stuck = {"a": ("z", "blocked", "")}
        with unittest.mock.patch.object(jarvis.time, "time", lambda: 0):
            m.announce(stuck)
        with unittest.mock.patch.object(jarvis.time, "time", lambda: jarvis.PATIENCE_SECONDS + 1):
            m.announce(stuck)
        self.assertEqual(self.alarms, ["Boss, z is waiting for you."])

    def test_one_failing_check_does_not_skip_the_rest_and_is_told_once(self):
        jarvis, m = self.monitor()
        ran = []
        m.talk.brain, m.talk.mode = types.SimpleNamespace(block=None), ""

        def broken(*a):
            raise KeyError("x")
        m.screen, m.announce, m.say, m.pause = False, broken, lambda lines: None, lambda: None
        m.desk = types.SimpleNamespace(look=lambda found: ran.append("desk"))
        m.meetings = types.SimpleNamespace(due=lambda *a: ran.append("meetings") or [])
        with unittest.mock.patch.object(jarvis.jarvis_world, "orca", dict), unittest.mock.patch.object(jarvis, "agents", dict), \
                unittest.mock.patch.object(jarvis.jarvis_world, "tell_brain", lambda new: None), unittest.mock.patch.object(jarvis.jarvis_world, "blind", lambda: False):
            m.look(False)
            m.look(False)
        self.assertEqual(ran, ["desk", "meetings"] * 2)
        self.assertEqual(len(self.notes), 1)

    def test_a_thread_that_dies_is_told(self):
        jarvis, m = self.monitor()
        before = threading.excepthook
        try:
            threading.excepthook = lambda fault: None
            jarvis.tell_of_dead_threads(m)
            thread = threading.Thread(target=lambda: {}["gone"])
            thread.start()
            thread.join()
        finally:
            threading.excepthook = before
        self.assertIn("KeyError", "".join(self.notes))

    def test_orca_gone_quiet_is_not_an_empty_desk(self):
        with unittest.mock.patch.object(world, "last_good", [{}, 0]):
            self.assertFalse(world.blind(), "a Mac without Orca is not a failure")
            world.last_good[1] = time.time() - world.KEEP_SECONDS - 1
            self.assertTrue(world.blind())

    def test_a_voice_that_cannot_start_is_told(self):
        converse, told = load("converse"), []

        def gone(*a, **k):
            raise FileNotFoundError("voice/bin/python")
        voice = converse.Voice.__new__(converse.Voice)
        voice.folder = ""
        with tempfile.TemporaryDirectory() as home:
            os.mkdir(os.path.join(home, "voice"))
            with unittest.mock.patch.object(converse, "HOME", home), unittest.mock.patch.object(converse, "emit", lambda event, **more: told.append(event)), \
                    unittest.mock.patch.object(converse.subprocess, "Popen", gone), contextlib.redirect_stderr(io.StringIO()):
                voice.run()
        self.assertEqual(told, ["error"])


class Typing(Case):
    def card_up(self):
        t, pressed, asked = self.talk(), [], []
        t.mode, t.order, t.behind = "listening", lambda **what: True, lambda work: work()
        t.heard = lambda text, heard, kind, image="": asked.append(text)
        real = t.click
        t.click = lambda what="click": pressed.append(what) if what.partition(" ")[0] in ("approve", "deny") else real(what)
        t.card = talk.Request("rm -r build")
        t.light.ticket, t.light.shown_at = 7, talk.time.time() - 5
        return t, pressed, asked

    def test_words_that_real_keys_did_not_type_cannot_approve(self):
        t, pressed, asked = self.card_up()
        t.click("seen 7")
        t.click("foreign 승인")
        self.assertEqual((pressed, asked), ([], []))
        self.assertTrue(any("실제 키" in line for line in self.notes), self.notes)
        self.assertEqual(self.shown[-1].get("text"), talk.PRESS)

    def test_other_words_typed_that_way_still_reach_the_brain(self):
        t, pressed, asked = self.card_up()
        t.click("foreign 오늘 회의 몇 개야?")
        self.assertEqual((pressed, asked), ([], ["오늘 회의 몇 개야?"]))
        self.assertEqual(t.seen, 0)

    def test_words_begun_under_another_card_cannot_approve_this_one(self):
        t, pressed, asked = self.card_up()
        t.click("seen 6")
        t.click("type 승인")
        self.assertEqual((pressed, asked), ([], []))
        self.assertTrue(any("바뀌어" in line for line in self.notes), self.notes)
        self.assertEqual(self.shown[-1].get("text"), talk.PRESS)
        t.click("seen 7")
        t.click("type 승인")
        self.assertEqual(t.seen, 7)

    def test_a_press_that_did_not_take_brings_the_card_back(self):
        for answer in (lambda asked, yes: False, lambda asked, yes: (_ for _ in ()).throw(OSError("tmux is gone"))):
            t = self.talk()
            t.behind, t.brain.answer = lambda work: None, answer
            t.asked, t.card = "rm -r build", talk.BrainQuestion("rm -r build")
            t.light.ticket, t.light.shown_at = 7, talk.time.time() - 5
            del self.shown[:]
            t.click("approve 7")
            self.assertEqual([what.get("approve") for what in self.shown if "approve" in what], ["rm -r build"])

    def test_words_typed_with_real_keys_see_the_card(self):
        t, pressed, asked = self.card_up()
        t.click("seen 7")
        t.click("type 승인")
        self.assertEqual(t.seen, 7)
        t.click("type 승인")
        self.assertEqual(asked, ["승인"], "without word of which card was up, typing approves nothing")


class Laps(Case):
    def test_a_spoken_turn_is_split_into_its_stages(self):
        lap = {"speech": 100.0, "heard": 104.0, "wait": 1.5, "sent": 104.4, "answer": 107.4}
        self.assertEqual(talk.lap_record(lap, 108.0), {"at": 108, "kind": "voice", "talk": 2.5, "recognise": 1.5, "deliver": 0.4, "brain": 3.0, "voice": 0.6, "felt": 5.5})

    def test_a_typed_turn_has_no_listening_stages(self):
        lap = {"typed": 200.0, "sent": 200.2, "answer": 202.2, "filler": 201.0}
        self.assertEqual(talk.lap_record(lap, 203.0), {"at": 203, "kind": "typed", "deliver": 0.2, "brain": 2.0, "voice": 0.8, "felt": 3.0, "filler": 0.8})

    def test_a_turn_with_a_missing_stage_is_not_recorded(self):
        self.assertIsNone(talk.lap_record({"speech": 1.0, "heard": 2.0, "wait": 0.5}, 9.0))
        self.assertIsNone(talk.lap_record({}, 9.0))

    def test_an_answer_of_several_sentences_is_recorded_when_its_first_is_spoken(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "latency.jsonl")
            with unittest.mock.patch.object(talk, "LAPS", path):
                t = self.talk()
                t.mode, t.behind, t.order = "listening", lambda work: None, lambda **what: True
                t.brain.take, t.brain.ask = lambda: None, lambda *a: True
                t.event({"event": "speech", "over": False})
                t.event({"event": "heard", "text": "오늘 회의 몇 개야?", "cut": "", "wait": 0.5})
                t.reply("**Two**, boss. The first is at noon.")
                t.event({"event": "saying", "text": "Two, boss."})
            self.assertTrue(os.path.exists(path))

    def test_a_whole_turn_writes_one_line_without_any_words(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "latency.jsonl")
            with unittest.mock.patch.object(talk, "LAPS", path):
                t = self.talk()
                t.mode, t.behind, t.order = "listening", lambda work: None, lambda **what: True
                t.brain.take, t.brain.ask = lambda: None, lambda *a: True
                t.event({"event": "speech", "over": False})
                t.event({"event": "heard", "text": "오늘 회의 몇 개야?", "cut": "", "wait": 0.5})
                t.reply("Two, boss.")
                t.event({"event": "saying", "text": "Something older."})
                self.assertFalse(os.path.exists(path), "words that are not the answer do not end the turn")
                t.event({"event": "saying", "text": "Two, boss."})
                t.event({"event": "saying", "text": "Two, boss."})
            with open(path, encoding="utf-8") as f:
                lines = f.read().splitlines()
        self.assertEqual(len(lines), 1)
        self.assertEqual(sorted(json.loads(lines[0])), ["at", "brain", "deliver", "felt", "kind", "recognise", "talk", "voice"])
        self.assertNotIn("회의", lines[0])


class EngineWait(unittest.TestCase):
    def test_heard_says_how_long_the_words_took_after_the_owner_stopped(self):
        converse, told = load("converse"), []
        c = converse.Conversation("/nonexistent")
        c.order = lambda line: None
        with unittest.mock.patch.object(converse, "emit", lambda event, **more: told.append((event, more))):
            c.settle("오늘 회의 몇 개야", "", True)
            c.ended_at = converse.time.time() - 2
            c.settle("오늘 회의 몇 개야", "", True)
        waits = [more["wait"] for event, more in told if event == "heard"]
        self.assertEqual(waits[0], 0)
        self.assertTrue(1.9 <= waits[1] <= 2.5, waits)


class Hang(Case):
    def awake(self):
        t = self.talk()
        engine = Engine()
        engine.kill = engine.terminate
        t.mode, t.engine, t.engine_at, t.started_at = "standby", engine, talk.time.time(), talk.time.time()
        return t, engine

    def test_an_engine_that_never_gets_ready_is_ended_and_told(self):
        t, engine = self.awake()
        t.mode = "waking"
        t.tick()
        self.assertFalse(engine.ended)
        t.started_at -= talk.WAKING_SECONDS + 1
        t.tick()
        self.assertTrue(engine.ended)
        self.assertTrue(any("음성 엔진" in line for line in self.notes), self.notes)

    def test_an_engine_whose_sound_stops_coming_is_ended_and_told(self):
        for mode in ("standby", "speaking", "listening"):
            t, engine = self.awake()
            t.event({"event": "level", "v": 0})
            t.mode = mode
            t.engine_at -= talk.STALL_SECONDS + 1
            t.tick()
            self.assertTrue(engine.ended, mode)
            self.assertTrue(any("음성 엔진" in line for line in self.notes), self.notes)

    def test_an_engine_waiting_for_a_device_is_left_alone(self):
        t, engine = self.awake()
        t.event({"event": "level", "v": 0})
        t.event({"event": "error", "text": "no device"})
        t.engine_at -= talk.STALL_SECONDS + 1
        t.tick()
        self.assertFalse(engine.ended)
        t, engine = self.awake()
        t.engine_at -= talk.STALL_SECONDS + 1
        t.tick()
        self.assertFalse(engine.ended, "before any sound came, silence is not a stall")

    def test_a_handler_that_takes_long_is_not_a_silent_engine(self):
        for slow in (True, False):
            with self.subTest(slow=slow):
                t, engine = self.awake()
                now = [time.time()]
                talk.time = types.SimpleNamespace(time=lambda: now[0], sleep=time.sleep, strftime=time.strftime)
                t.flowing, t.engine_died = True, lambda *a: None
                def event(e):
                    now[0] += talk.STALL_SECONDS + 5
                    t.tick()
                t.event = event if slow else lambda e: None
                engine.stdout = ["{}\n"]
                talk.Talk.events(t, engine)
                t.tick()
                self.assertFalse(engine.ended)
                now[0] += talk.STALL_SECONDS + 1
                t.tick()
                self.assertTrue(engine.ended, "silence after that is a stall again")

    def test_a_stalled_engine_is_ended_once(self):
        t, engine = self.awake()
        ends = []
        engine.kill = lambda: ends.append(1)
        t.event({"event": "level", "v": 0})
        t.engine_at -= talk.STALL_SECONDS + 1
        t.tick()
        t.tick()
        self.assertEqual(ends, [1])


class Races(Case):
    def awake(self, mode="listening"):
        t, engine = self.talk(), Engine()
        t.behind, t.order = lambda work: work(), lambda **what: True
        t.captions = t.watch = lambda: None
        t.mode, t.engine, t.heard_at = mode, engine, time.time()
        return t, engine

    def test_an_answer_for_the_card_on_screen_never_reaches_the_card_being_drawn(self):
        for by_voice in (False, True):
            t, pressed, gone = self.talk(), [], []
            t.behind, t.order, t.mode = lambda work: work(), lambda **what: True, "listening"
            t.on_answer = lambda yes, card: pressed.append("agent")
            t.brain.answer = lambda asked, yes: pressed.append(asked) or True
            t.watch = lambda: None
            light, sent = t.light, []
            light.process = types.SimpleNamespace(stdin=types.SimpleNamespace(write=sent.append), poll=lambda: None)
            clicker = []
            def show(**what):
                if "rm -r x" in what.get("approve", "") and not clicker:
                    old = light.ticket
                    answer = (lambda: t.decided("승인")) if by_voice else (lambda: t.click("approve %d" % old))
                    clicker.append(threading.Thread(target=answer))
                    clicker[0].start()
                    clicker[0].join(.3)
                talk.Light._show(light, what)
            light.show = show
            t.show_other("Alpha\n\nBash command")
            light.shown_at -= 5
            t.seen = light.ticket
            t.asked = "rm -r x"
            t.draw()
            clicker[0].join(5)
            self.assertEqual(pressed, [], "voice" if by_voice else "click")

    def test_a_double_click_presses_the_brain_dialog_once(self):
        t, pressed = self.talk(), []
        t.behind = lambda work: None
        t.brain.answer = lambda asked, yes: pressed.append(yes) or True
        t.asked = "rm -r x"
        t.draw()
        t.light.shown_at -= 5
        for _ in range(2):
            t.click("approve %d" % t.light.ticket)
        self.assertEqual(pressed, [True])

    def test_a_question_that_is_gone_does_not_keep_the_card(self):
        t, calls = self.talk(), []
        t.behind = lambda work: work() if work.__name__ == "watch" else None
        t.mode, t.heard_at = "thinking", time.time()
        def question():
            calls.append(1)
            if len(calls) == 2:
                t.stop()
            return "rm -r x" if len(calls) < 4 else None
        t.brain.question, t.brain.answer = question, lambda asked, yes: False
        t.watch()
        t.gate.request("Bash", {"command": "rm -r y"})
        t.light.shown_at -= 5
        for _ in range(2):
            t.click("approve %d" % t.light.ticket)
            if not isinstance(t.card, talk.BrainQuestion):
                break
        self.assertEqual((t.asked, type(t.card)), (None, talk.Request))

    def test_a_question_left_open_stays_watched_until_it_is_answered(self):
        t, calls = self.talk(), []
        self.clock()
        t.mode, t.heard_at = "listening", 0
        def question():
            calls.append(1)
            return "rm -r x" if len(calls) < 2000 else None
        t.brain.question = question
        t.watch()
        self.assertGreaterEqual(len(calls), 2000)
        self.assertIsNone(t.asked)

    def test_a_failing_event_does_not_wake_him(self):
        t, engine = self.awake("standby")
        engine.stdout = ['{"no": "event"}\n']
        t.engine_died = lambda *a: None
        talk.Talk.events(t, engine)
        self.assertEqual(t.mode, "standby")

    def test_the_death_of_an_old_engine_leaves_the_new_one(self):
        t, old = self.awake("standby")
        real, new = t.engine_died, Engine()
        def late(*given):
            t.stop()
            t.mode, t.engine = "standby", new
            real(*given)
        t.engine_died = late
        talk.Talk.events(t, old)
        self.assertEqual((t.engine, t.mode, t.restarts, len(self.engines)), (new, "standby", [], 0))

    def test_an_old_start_that_fails_leaves_the_new_run(self):
        t = self.talk()
        t.behind = lambda work: None
        t.mode = "waking"
        def fails(run):
            t.stop()
            t.mode = "waking"
            raise OSError("no engine")
        t.start_engine = fails
        t.start(t.run)
        self.assertEqual(t.mode, "waking")

    def test_a_key_pressed_while_muting_does_not_open_the_microphone(self):
        t, engine = self.awake()
        sent, muting = [], []
        t.input = "ptt"
        def order(**what):
            if what.get("mic") == "held" and not muting:
                muting.append(threading.Thread(target=t.set_mic, kwargs={"muted": True}))
                muting[0].start()
                muting[0].join(.3)
            sent.append(what.get("mic"))
            return True
        t.order = order
        t.press()
        muting[0].join(5)
        self.assertEqual(([mic for mic in sent if mic][-1], t.held), ("closed", False))

    def test_a_click_that_sends_him_away_cannot_wake_a_stopped_assistant(self):
        t, engine = self.awake("listening")
        t.order = lambda **what: what.get("hush") and t.stop() or True
        t.click()
        self.assertEqual((t.mode, t.engine), ("", None))

    def test_an_answer_that_lands_as_he_falls_quiet_leaves_nothing_thinking(self):
        t, engine = self.awake("speaking")
        t.pending, replies = True, []
        def reply():
            replies.append(threading.Thread(target=t.reply, args=("---",)))
            replies[0].start()
            replies[0].join(.3)
        state = talk.jarvis_state
        step = state.step
        def slow(before, event, given=None):
            if event == "attend" and not replies:
                reply()
            return step(before, event, given)
        with unittest.mock.patch.object(state, "step", slow):
            t.event({"event": "quiet"})
        replies[0].join(5)
        self.assertEqual((t.mode, t.pending), ("listening", False))


class Unanswered(Case):
    def waiting(self, mode):
        t, told = self.talk(), []
        t.alarm, t.behind, t.watch, t.brain.working = told.append, lambda work: work(), lambda: None, lambda: False
        t.mode, t.heard_at = mode, time.time()
        return t, told

    def test_a_question_nobody_answers_is_given_up_aloud_in_every_state(self):
        for mode, look in (("", "off"), ("waking", "waking"), ("standby", "standby")):
            with self.subTest(mode):
                t, told = self.waiting(mode)
                t.brain.ask = lambda *a: True
                t.pending = True
                t.brain.working = lambda: True
                t.heard_at -= talk.FOLLOW_SECONDS + 1
                t.tick()
                self.assertEqual((t.pending, told), (True, []), "he is still at it")
                t.brain.working = lambda: False
                t.heard_at -= talk.FOLLOW_SECONDS + 1
                t.tick()
                t.tick()
                self.assertEqual((t.mode, t.look(), t.pending, told), (mode, look, False, [talk.NO_ANSWER]))

    def test_words_that_cannot_be_handed_over_end_the_waiting_and_are_told(self):
        def gone(*a):
            raise RuntimeError("the terminal is gone")
        for how in ("typed", "approval"):
            with self.subTest(how):
                t, told = self.waiting("" if how == "typed" else "listening")
                t.brain.ask = gone
                if how == "typed":
                    t.click("type 안녕")
                else:
                    t.gate.request("Bash", {"command": "rm -r x"})
                    t.light.shown_at -= 5
                    t.click("approve %d" % t.light.ticket)
                self.assertEqual((t.pending, t.look()), (False, "off" if how == "typed" else "listening"))
                self.assertIn("the terminal is gone", told[0])

    def test_an_approval_late_in_the_listening_has_its_own_time_to_be_answered(self):
        t, told = self.waiting("listening")
        t.heard_at -= talk.FOLLOW_SECONDS - .1
        t.gate.request("Bash", {"command": "rm -r x"})
        t.light.shown_at -= 5
        t.brain.ask = lambda *a: time.sleep(.2) or t.tick() or True
        t.click("approve %d" % t.light.ticket)
        self.assertEqual((t.mode, t.pending, told), ("thinking", True, []))

    def test_words_of_his_own_never_undo_being_sent_away(self):
        for entry, undone in ((talk.Written.SENT, False), (talk.Written.HEARTBEAT, False), (talk.Written.DIRECT, True)):
            with self.subTest(entry):
                t, told = self.waiting("thinking")
                t.order, t.pending = lambda **what: True, True
                t.click()
                t.written(entry)
                self.assertEqual((t.pending, t.stopped), (undone, not undone))

    def test_watching_before_the_brain_has_a_window_is_not_an_error(self):
        b = self.brain()
        talk.tmux = untouchable
        self.assertEqual((b.question(), b.early(), b.waiting()), (None, "", False))

    def test_only_the_newest_session_is_read(self):
        b, reading = talk.Brain(lambda text: None, self.notes.append), []
        real = b.follow
        def follow(*given):
            reading.append(given)
            real(*given)
            reading.remove(given)
        b.follow = follow
        for _ in range(3):
            b._open()
        end = time.time() + 5
        while len(reading) > 1 and time.time() < end:
            time.sleep(.01)
        self.assertEqual([session for _, session in reading], [b.session])
        b.close()


class Shown(Case):
    def test_a_click_presses_only_the_agent_question_it_was_made_on(self):
        for how in ("click", "word"):
            with self.subTest(how):
                t, pressed, looking, go = self.talk(), [], threading.Event(), threading.Event()
                screens = {"a": "rm -r x"}
                def read(agent):
                    if "b" in screens and agent == "a":
                        looking.set()
                        go.wait(5)
                        return approve.NoDialog()
                    return approve.Dialog(screens[agent])
                desk = approve.Desk(t.show_other, read, lambda agent, yes, key: pressed.append(agent) or approve.Pressed(yes))
                answers = queue.Queue()
                t.on_answer, t.mode = lambda *given: answers.put(desk.answer(*given)), "listening"
                desk.look({"a": "Alpha"})
                t.light.shown_at -= 5
                screens["b"], t.seen = "push --force", t.light.ticket
                looker = threading.Thread(target=desk.look, args=({"a": "Alpha", "b": "Beta"},))
                looker.start()
                looking.wait(5)
                t.click("approve %d" % t.light.ticket) if how == "click" else t.decided("승인")
                time.sleep(.05)
                go.set()
                looker.join(5)
                name, outcome = answers.get(timeout=5)
                self.assertEqual((pressed, name, type(outcome)), ([], "Alpha", approve.Changed))
                self.assertEqual(t.card, talk.AgentQuestion("Beta\n\npush --force"), "the new question waits for its own answer")

    def test_the_same_words_from_two_sources_are_two_cards(self):
        kinds = [talk.jarvis_state.card(*("rm" if at == n else "" for n in range(3))) for at in range(4)]
        self.assertEqual([type(kind) for kind in kinds], [talk.BrainQuestion, talk.Request, talk.AgentQuestion, talk.NoCard])
        self.assertEqual(len(set(kinds)), 4)


class Overwritten(unittest.TestCase):
    def test_announcements_that_cannot_be_written_down_are_told(self):
        import jarvis_interrupt as interrupt
        told = []
        ledger = interrupt.Ledger("/dev/null/announced.json", told.append)
        manners = interrupt.Manners(ledger, "eager")
        self.assertEqual(manners.news({"a": ("rex", "blocked", "")}, 1, False)[1], ["Boss, rex is waiting for you."])
        self.assertEqual(len(told), 1)


class Table(unittest.TestCase):
    def test_the_written_table_is_what_the_code_does(self):
        st = talk.jarvis_state
        with open(os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(__file__))), "reports", "statemachine.md"), encoding="utf-8") as f:
            text = f.read()
        table = text[text.index("## 전이 테이블"):text.index("## 타입으로 옮기지 않은")]
        rows = [[cell.strip() for cell in line.strip("|").split("|")] for line in table.splitlines() if line.startswith("| `")]
        modes = ["off", "waking", "standby", "listening", "hearing", "thinking", "speaking"]
        turns = {"예": [st.Turn.AWAITING], "아니오": [st.Turn.IDLE, st.Turn.DISMISSED], "무관": list(st.Turn)}
        covered = {}
        for row in rows:
            event, awaiting, cells = row[0].strip("`"), row[2], row[3:]
            for turn in turns[awaiting]:
                covered.setdefault(event, []).append(turn)
                for mode, cell in zip(modes, cells):
                    state = st.Off(turn) if mode == "off" else st.Waking(turn) if mode == "waking" else st.Awake(st.At(mode), turn)
                    after = st.step(state, event, {"engine": "engine", "deaf": True}.get(event))
                    got = "—" if after is None else st.mode(after) or "off"
                    self.assertEqual(got, cell, (event, mode, turn.name))
        for event, seen in covered.items():
            self.assertEqual(sorted(t.value for t in seen), [t.value for t in st.Turn], event)
        with open(os.path.join(BIN, "jarvis_talk.py"), encoding="utf-8") as f:
            used = set(re.findall(r'self\.(?:go|change)\("(\w+)"', f.read())) - {"turn"}
        self.assertEqual(used - set(covered), set(), "an event the table does not list")


class Look(unittest.TestCase):
    def test_the_screen_keeps_its_sizes_in_one_place(self):
        with open(os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(__file__))), "bin", "hologram.swift"), encoding="utf-8") as f:
            source = f.read()
        start = source.index("enum Look {")
        rest = source[:start] + source[source.index("\n}\n", start):]
        loose = [m.group(0) for m in re.finditer(r"(?<![A-Za-z])(?:size|ofSize): [0-9][0-9.]*|(?:cornerRadius|Pane\(radius): [0-9]+|opacity\(0\.24\)", rest)]
        self.assertEqual(loose, [], "give the number a name in Look and use the name")


class Screen(unittest.TestCase):
    @unittest.skipUnless(shutil.which("xcrun"), "needs the Swift compiler")
    def test_card_text_is_split_without_losing_lines(self):
        here = os.path.dirname(os.path.realpath(__file__))
        done = subprocess.run([sys.executable, os.path.join(here, "render_ui.py"), "--card"], capture_output=True, text=True, timeout=240)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)


class Restart(unittest.TestCase):
    def test_the_hologram_starts_with_the_microphone_it_was_just_told_about(self):
        light, sent = talk.Light(), []
        pipe = unittest.mock.Mock(**{"write.side_effect": lambda line: sent.append(json.loads(line))})
        light.stays, muted = True, {"input": "voice", "muted": True}
        with unittest.mock.patch.object(talk.subprocess, "Popen", return_value=unittest.mock.Mock(stdin=pipe, stdout=[], **{"poll.return_value": 1})):
            light.show(mic={"input": "voice", "muted": False})
            light.show(mic=muted)
            light.show(mode="standby")
        self.assertEqual([line["mic"] for line in sent], [{"input": "voice", "muted": False}, muted, muted])

    def test_a_new_hologram_is_told_that_the_sound_is_off(self):
        light, sent = talk.Light(), []
        pipe = unittest.mock.Mock(**{"write.side_effect": lambda line: sent.append(json.loads(line))})
        light.stays = True
        with unittest.mock.patch.object(talk.subprocess, "Popen", return_value=unittest.mock.Mock(stdin=pipe, stdout=[], **{"poll.return_value": 1})):
            light.show(muted=True)
            light.show(mode="standby")
            light.show(muted=False)
            light.show(mode="listening")
        self.assertEqual([line.get("muted") for line in sent], [True, True, False, False])

    def test_the_hologram_hears_of_the_agents_once_and_again_after_a_restart(self):
        light, sent = talk.Light(), []
        pipe = unittest.mock.Mock(**{"write.side_effect": lambda line: sent.append(json.loads(line))})
        light.process = unittest.mock.Mock(stdin=pipe, **{"poll.return_value": None})
        light.show(mode="standby", world={"working": [1]})
        light.show(world={"working": [1]})
        self.assertEqual(sent, [{"mode": "standby", "world": {"working": [1]}}])
        light.process.poll.return_value = 1
        with unittest.mock.patch.object(talk.subprocess, "Popen", return_value=unittest.mock.Mock(stdin=pipe, stdout=[])):
            light.show(level=0)
        self.assertEqual(sent[-1]["world"], {"working": [1]})

    def test_a_new_hologram_is_told_of_the_card_that_is_waiting(self):
        light, sent = talk.Light(), []
        pipe = unittest.mock.Mock(**{"write.side_effect": lambda line: sent.append(json.loads(line))})
        with unittest.mock.patch.object(talk.subprocess, "Popen", return_value=unittest.mock.Mock(stdin=pipe, stdout=[], **{"poll.return_value": 1})):
            light.show(approve="rm -r x", mode="thinking")
            light.show(level=0)
        self.assertEqual([(line["approve"], line["ticket"], line["mode"]) for line in sent], [("rm -r x", 1, "thinking")] * 2)

    def test_only_a_fresh_start_is_greeted_aloud(self):
        with tempfile.NamedTemporaryFile() as f, unittest.mock.patch.object(world, "NOW", f.name):
            self.assertTrue(world.just_here(time.time()))
            self.assertFalse(world.just_here(time.time() + world.RESTART_SECONDS + 1))
        with unittest.mock.patch.object(world, "NOW", "/nowhere"):
            self.assertFalse(world.just_here(time.time()))

class Helpers(Case):
    def test_my_subagents_work_until_they_end_and_wake_when_they_write_again(self):
        b = self.brain()
        b.block, b.side, b.alive = "brain", tempfile.mkdtemp(dir=SANDBOX), lambda: True
        now, side = time.time(), os.path.join(b.side, "agent-a1.jsonl")
        def wrote(at):
            open(side, "a").close()
            os.utime(side, (at, at))
        def note(status, operation="enqueue"):
            b.count({"type": "queue-operation", "operation": operation, "content": "<task-notification>\n<task-id>a1</task-id>\n%s</task-notification>" % status})
        b.count({"type": "user", "toolUseResult": {"status": "async_launched", "agentId": "a1", "description": "Fix the gate"}})
        working = {"sub:a1": ("Fix the gate", "working", "")}
        self.assertEqual(b.helpers(), working, "before its first word")
        wrote(now)
        note("")
        note("<status>completed</status>", "remove")
        self.assertEqual(b.helpers(), working, "a progress note or a late copy is not an end")
        note("<status>killed</status>")
        self.assertEqual(b.helpers(), {})
        wrote(time.time() + talk.HELPER_TRAIL_SECONDS + 1)
        self.assertEqual(b.helpers(), working, "woken")
        note("<status>completed</status>")
        wrote(now)
        self.assertEqual(b.helpers(), {})
        b.subs["a1"][2] = None
        wrote(now - talk.HELPER_SILENT_SECONDS - 1)
        self.assertEqual(b.helpers(), {}, "never stuck: long silent is gone")
        wrote(now)
        b.alive = lambda: False
        self.assertEqual(b.helpers(), {}, "they die with the brain")


class EchoAndCaptions(Case):
    REC = "❯ Let me see, boss.▄\n────\n  ● REC · tap to send\n"

    def listening(self, mode="listening"):
        t, did = self.talk(), []
        t.behind = lambda work: work()
        t.captions = t.watch = lambda: None
        t.brain.drop, t.brain.dictate = lambda: did.append("drop"), lambda: did.append("dictate")
        t.brain.hearing = lambda: ""
        t.mode, t.heard_at = mode, time.time()
        return t, did

    def test_dictation_does_not_record_while_he_speaks(self):
        for start in ("speaking", "saying"):
            t, did = self.listening("thinking")
            t.event({"event": start, "text": "Let me see, boss."})
            t.dictate()
            self.assertEqual(did, ["drop"], "dictation has no echo canceller")
            t.event({"event": "quiet"})
            self.assertEqual(did, ["drop", "dictate"])

    def test_cutting_him_off_lets_dictation_start_again(self):
        t, did = self.listening("speaking")
        t.event({"event": "speaking", "text": "A long answer."})
        t.event({"event": "speech", "over": True})
        t.order(hush=True)
        t.dictate()
        self.assertEqual(did[-1], "dictate")

    def test_a_recording_too_new_to_show_is_still_cancelled(self):
        b, term = self.brain(), self.terminal
        b.block, term.pane, b.recording, term.screen = "brain", 1, True, "❯ \n"
        now = [0.0]
        talk.time = types.SimpleNamespace(time=lambda: now[0], strftime=time.strftime,
                                          sleep=lambda s: (now.__setitem__(0, now[0] + s), setattr(term, "screen", self.REC)))
        b.drop()
        self.assertEqual([k for _, k in term.keys], ["Escape"])

    def test_words_are_captioned_while_the_owner_still_speaks(self):
        t, did = self.listening("hearing")
        t.event({"event": "words", "text": "내일 일정"})
        self.assertEqual(self.shown[-1], {"who": "you", "text": "내일 일정"})
        captions = lambda: [s["text"] for s in self.shown if "text" in s]
        t.brain.hearing = lambda: "내일 일정 알려"
        t.event({"event": "words", "text": "내일 일정 알려"})
        t.mode, t.brain.hearing = "thinking", lambda: ""
        t.event({"event": "words", "text": "늦게 온 말"})
        self.assertEqual(captions(), ["내일 일정", "내일 일정 알려"])

    def test_the_subtitle_does_not_wait_for_the_card(self):
        screen = ("❯ 차 알려 줘\n\n⏺ Tea wears many coats, boss.\n\n  KO: 차는 여러 옷을 입습니다,\n  보스.\n\n  ---\n\n"
                  "  1. 녹차\n✻ Working… (esc to interrupt)\n" + "─" * 40 + "\n❯ \n" + "─" * 40)
        t, did = self.listening("thinking")
        t.engine, t.pending = Engine(), True
        t.brain.screen, t.brain.early = lambda: screen, lambda: talk.early_part(screen)
        t.speak_early(t.watches)
        t.speak_early(t.watches)
        self.assertIn({"who": "jarvis", "text": "Tea wears many coats, boss.", "ko": "차는 여러 옷을 입습니다, 보스."}, self.shown)

    def test_half_a_subtitle_is_not_shown(self):
        screen = "❯ q\n\n⏺ One. Two.\n\n  KO: 하나입니다. 둘\n" + "─" * 40 + "\n❯ \n" + "─" * 40
        self.assertEqual(talk.early_korean(screen), "")
        self.assertEqual(talk.early_korean(screen.replace("둘", "둘입니다.")), "하나입니다. 둘입니다.")

    def test_a_reply_is_captioned_before_its_voice_is_ready(self):
        t, did = self.listening("speaking")
        t.engine = Engine()
        t.pending = False
        t.reply("Done, boss. The rest follows.\nKO: 됐습니다, 보스. 나머지는 곧.")
        self.assertIn({"who": "jarvis", "text": "Done, boss.", "ko": "됐습니다, 보스."}, self.shown)

    def test_a_long_dictation_is_read_over_all_its_lines(self):
        b, term = self.brain(), self.terminal
        b.block, term.pane, b.recording = "brain", 1, True
        term.screen = "⏺ Hi\n❯ 첫째 줄\n  둘째 줄▄\n────\n  ● REC · tap to send\n"
        self.assertEqual(b.hearing(), "첫째 줄 둘째 줄")


class PartialWords(unittest.TestCase):
    def test_a_long_sentence_is_sent_for_a_caption_as_it_goes(self):
        converse = load("converse")
        np = converse.np
        c = converse.Conversation("/nonexistent")
        turns = types.SimpleNamespace(kept=[np.zeros(converse.FRAME, np.float32)] * converse.PARTIAL_FRAMES, so_far=lambda: "sound")
        c.partial(turns, "")
        self.assertTrue(c.sounds.empty(), "not before it counts as speech")
        c.hold, c.resting = True, False
        c.partial(turns, "")
        c.partial(turns, "")
        self.assertEqual((c.sounds.qsize(), c.sounds.get()[-1]), (1, None))
        told, emit = [], converse.emit
        converse.emit = lambda event, **more: told.append((event, more))
        try:
            heard = [{"text": " 내일 일정", "avg_logprob": -.1, "no_speech_prob": .1}]
            c.caption(lambda sound, **more: {"segments": heard}, "sound")
        finally:
            converse.emit = emit
        self.assertEqual(told, [("words", {"text": "내일 일정"})])


if __name__ == "__main__":
    unittest.main()
