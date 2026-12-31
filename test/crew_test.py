import itertools, json, os, sys, threading, time, unittest
from typing import Any, List, Optional
from unittest.mock import patch

HERE = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "bin"))
import jarvis_crew as crew
import jarvis_orca
import jarvis_quick
import jarvis_rex

TASK = "Report the test result."
PROMPT = crew.instruction(TASK)
with open(os.path.join(HERE, "agent_screens.json"), encoding="utf-8") as f:
    SCREENS = json.load(f)


class Clock:
    def __init__(self) -> None:
        self.now = 1.0

    def monotonic(self) -> float:
        self.now += .01
        return self.now

    def sleep(self, seconds: float) -> None:
        self.now += seconds


class World:
    name = "rex"

    def __init__(self, faults=(), event=None, at=-1, stays=False, late=0, tells=True, box="", menu=False, state="idle"):
        self.faults, self.event, self.at = list(faults), event, at
        self.stays, self.late, self.tells = stays, late, tells
        self.box, self.menu, self.state = box, menu, state
        self.got: List[str] = []
        self.approved = self.steps = self.stamp = 0
        self.last = self.gap = ""
        self.screens = [self.frame()]

    def frame(self) -> Any:
        kind = crew.Box.HIDDEN if self.menu else crew.Box.EMPTY if not self.box else crew.Box.OURS if self.box == PROMPT else crew.Box.DRAFT
        return kind, len(self.got)

    def step(self, name: str) -> str:
        if self.steps == self.at:
            self.gap = "gap" if self.last == "look" and name != "look" else "early"
            if self.event == "types":
                self.box += "my words "
            elif self.event == "menu":
                self.menu = True
        self.steps, self.last = self.steps + 1, name
        fault = self.faults.pop(0) if self.faults else ""
        if fault == "before":
            raise crew.Lost("no answer")
        return fault

    def press(self) -> None:
        if self.menu:
            self.approved, self.menu = self.approved + 1, False
        elif self.box:
            self.got.append(self.box)
            self.box, self.state, self.stamp = "", "working", self.stamp + 1

    def ends(self, fault: str) -> None:
        self.screens.append(self.frame())
        if fault == "after":
            raise crew.Lost("no answer")

    def look(self, prompt: str) -> crew.Look:
        fault = self.step("look")
        self.screens.append(self.frame())
        kind, seen = self.screens[max(0, len(self.screens) - 1 - self.late)]
        look = crew.Look(kind, seen, self.state if self.tells else "unknown", str(self.stamp) if self.tells else "")
        if fault == "after":
            raise crew.Lost("no answer")
        return look

    def paste(self, prompt: str, ticket: str) -> None:
        fault = self.step("paste")
        self.box += prompt
        if self.menu or not self.stays:
            self.press()
        self.ends(fault)

    def enter(self) -> None:
        fault = self.step("enter")
        self.press()
        self.ends(fault)

    def send(self, rest: str, prompt: str) -> None:
        crew.deliver(self, prompt, "")

    def settle(self, rest: str, doubt: crew.Doubt, again: bool) -> None:
        crew.settle(self, doubt)


class Timed(unittest.TestCase):
    def setUp(self) -> None:
        clock = patch.object(crew, "time", Clock())
        clock.start()
        self.addCleanup(clock.stop)


def ask(team: crew.Crew, task: str = TASK) -> str:
    try:
        said = team.send("rex:one", task)
    except crew.Refused as e:
        return "unsure" if "not certain" in str(e) else "not sent"
    return "arrived" if "arrived at" in said or "already arrived" in said else "unsure"


class Delivery(Timed):
    def test_every_order_of_faults_delivers_at_most_once(self) -> None:
        runs = 0
        for faults in itertools.product(("", "before", "after"), repeat=5):
            for stays, late, tells, state, reads in itertools.product((False, True), (0, 2), (False, True), ("idle", "done"), (False, True)):
                world = World(faults, stays=stays, late=late, tells=tells, state=state)
                world.read = lambda rest: ("codex", "idle", "")  # type: ignore[attr-defined]
                team, heard = crew.Crew((world,)), []
                for _ in range(3):
                    heard.append(ask(team))
                    if heard[-1] == "arrived":
                        break
                    self.assertLessEqual(len(world.got), 1)
                    if reads:
                        team.read("rex:one")
                    if heard[-1] == "not sent":
                        self.assertEqual(world.got, [], (faults, stays, late, tells, heard))
                runs += 1
                self.assertLessEqual(len(world.got), 1, (faults, stays, late, tells, heard))
                if "arrived" in heard:
                    self.assertEqual(world.got, [PROMPT], (faults, stays, late, tells, heard))
        self.assertEqual(runs, 7776)

    def test_a_person_in_the_pane_is_only_missed_between_the_last_look_and_the_key(self) -> None:
        missed = set()
        for event, at, stays, tells in itertools.product(("types", "menu"), range(7), (False, True), (False, True)):
            world = World(event=event, at=at, stays=stays, tells=tells)
            ask(crew.Crew((world,)))
            mixed = any("my words" in text and PROMPT in text for text in world.got)
            if world.approved or mixed:
                self.assertEqual(world.gap, "gap", (event, at, stays, tells))
                missed.add(event)
        self.assertEqual(missed, {"types", "menu"}, "this gap is written down in reports/statemachine.md")

    def test_a_draft_a_menu_or_a_busy_agent_is_left_alone(self) -> None:
        for setting in ({"box": "Ask John about it"}, {"menu": True}, {"state": "working"}, {"state": "blocked"}):
            world = World(**setting)
            self.assertEqual(ask(crew.Crew((world,))), "not sent")
            self.assertEqual((world.got, world.approved, world.box), ([], 0, setting.get("box", "")))

    def test_words_that_stay_in_the_input_are_submitted_by_one_more_key(self) -> None:
        world = World(stays=True, tells=False)
        self.assertEqual(ask(crew.Crew((world,))), "arrived")
        self.assertEqual(world.got, [PROMPT])

    def test_a_different_task_waits_until_the_unsure_one_is_known(self) -> None:
        world = World(("", "before", *[""] * 9), tells=False)
        team = crew.Crew((world,))
        self.assertEqual(ask(team), "unsure")
        self.assertIn("This task was not sent", team.send("rex:one", "Something else."))
        self.assertEqual(world.got, [])

    def test_a_task_that_shows_up_late_is_not_sent_again_after_reading(self) -> None:
        world = World(late=70, tells=False)
        world.read = lambda rest: ("codex", "idle", "nothing yet")  # type: ignore[attr-defined]
        team = crew.Crew((world,))
        self.assertEqual(ask(team), "unsure")
        team.read("rex:one")
        self.assertEqual(ask(team), "arrived")
        self.assertEqual(world.got, [PROMPT])

    def test_after_reading_a_different_task_goes_at_once(self) -> None:
        world = World(("", "before"), tells=False)
        world.read = lambda rest: ("codex", "idle", "nothing yet")  # type: ignore[attr-defined]
        team = crew.Crew((world,))
        self.assertEqual(ask(team), "unsure")
        team.read("rex:one")
        before = world.steps
        self.assertEqual(ask(team, "Something else."), "arrived")
        self.assertLess(world.steps - before, 6)

    def test_reading_the_agent_settles_the_doubt(self) -> None:
        world = World(("", "before"), tells=False)
        world.read = lambda rest: ("codex", "idle", "nothing yet")  # type: ignore[attr-defined]
        team = crew.Crew((world,))
        self.assertEqual(ask(team), "unsure")
        team.read("rex:one")
        self.assertEqual(ask(team), "arrived")
        self.assertEqual(world.got, [PROMPT])


class Folded(World):
    def look(self, prompt: str) -> crew.Look:
        look = super().look(prompt)
        return crew.Look(crew.Box.FOLDED, look.seen, look.state, look.stamp) if self.box else look


class Doubtful(Timed):
    def test_folded_text_is_entered_only_right_after_our_own_paste(self) -> None:
        mine = Folded(stays=True, tells=False)
        self.assertEqual((ask(crew.Crew((mine,))), mine.got), ("arrived", [PROMPT]))
        theirs = Folded(("", "before"), tells=False)
        team = crew.Crew((theirs,))
        self.assertEqual(ask(team), "unsure")
        theirs.box = "a long text the boss pasted"
        self.assertEqual((ask(team), theirs.got), ("unsure", []))

    def test_folded_text_that_comes_after_ours_went_away_is_not_entered(self) -> None:
        pressed: List[int] = []
        shown = [crew.Box.EMPTY, crew.Box.FOLDED, crew.Box.EMPTY] + [crew.Box.FOLDED] * 99
        pane = type("Pane", (), {"look": lambda self, prompt: crew.Look(shown.pop(0), 0, "unknown", ""), "paste": lambda self, prompt, ticket: None,
                                 "enter": lambda self: pressed.append(1)})()
        with self.assertRaises(crew.Unsure):
            crew.deliver(pane, PROMPT, "")
        self.assertEqual(pressed, [])

    def test_a_pane_that_refuses_to_show_itself_after_the_paste_is_unsure(self) -> None:
        world, look = World(), World.look

        def gone(prompt: str) -> crew.Look:
            if world.got:
                raise crew.Refused("stream response failed")
            return look(world, prompt)
        world.look = gone  # type: ignore[method-assign]
        team = crew.Crew((world,))
        self.assertEqual((ask(team), ask(team), world.got), ("unsure", "unsure", [PROMPT]))

    def test_only_reading_that_began_after_the_task_counts(self) -> None:
        world = World(("", "before"), tells=False)
        team = crew.Crew((world,))

        def read(rest: str) -> Any:
            self.assertEqual(ask(team), "unsure")
            return "codex", "idle", "an older screen"
        world.read = read  # type: ignore[attr-defined]
        team.read("rex:one")
        self.assertEqual((ask(team), world.got), ("unsure", []))


class Together(unittest.TestCase):
    def test_deliveries_do_not_overlap(self) -> None:
        inside, most = [0], [0]

        class Slow:
            name = "rex"

            def send(self, rest: str, prompt: str) -> None:
                inside[0] += 1
                most[0] = max(most[0], inside[0])
                time.sleep(.02)
                inside[0] -= 1
        team = crew.Crew((Slow(),))
        workers = [threading.Thread(target=team.send, args=("rex:one", "Task %d." % n)) for n in range(6)]
        for worker in workers:
            worker.start()
        for worker in workers:
            worker.join()
        self.assertEqual(most[0], 1)


class Input(unittest.TestCase):
    def test_the_input_of_every_real_agent_is_read(self) -> None:
        self.assertEqual(set(SCREENS), set(crew.KINDS))
        for kind, screens in SCREENS.items():
            for name, want in (("empty", {crew.Box.EMPTY}), ("draft", {crew.Box.DRAFT}), ("menu", {crew.Box.DRAFT, crew.Box.HIDDEN})):
                if name in screens:
                    with self.subTest(kind=kind, screen=name):
                        self.assertIn(crew.read_box(screens[name], PROMPT, kind)[0], want)

    def test_a_draft_that_looks_like_a_hint_is_a_draft(self) -> None:
        for draft in ("Ask John about the release", 'Try "the other one"', "Ask Codex to do anything"):
            self.assertIs(crew.read_box("\x1b[1m›\x1b[0m " + draft, PROMPT, "codex")[0], crew.Box.DRAFT)

    def test_a_draft_below_the_first_row_is_still_a_draft(self) -> None:
        rule = "\x1b[0m" + "─" * 40
        for written in ("", PROMPT):
            for below in ("  private draft", "\n  private draft"):
                self.assertIs(crew.read_box("%s\n❯ %s\n%s\n%s" % (rule, written, below, rule), PROMPT, "claude")[0], crew.Box.DRAFT, (written, below))

    def test_an_empty_first_row_without_a_hint_or_a_rule_is_a_draft(self) -> None:
        self.assertIs(crew.read_box("\x1b[0m\n  → \n\n  private draft\n", PROMPT, "cursor")[0], crew.Box.DRAFT)

    def test_a_marked_choice_beside_dim_ones_is_not_an_empty_input(self) -> None:
        rule = "\x1b[0m" + "─" * 40
        self.assertIsNot(crew.read_box("%s\n❯ \x1b[7mYes, run it\x1b[0m\n  \x1b[2mNo\x1b[0m\n%s" % (rule, rule), PROMPT, "claude")[0], crew.Box.EMPTY)

    def test_a_choice_that_opens_below_the_input_hides_it(self) -> None:
        self.assertIsNot(crew.read_box(SCREENS["cursor"]["empty"] + "\n" + SCREENS["cursor"]["menu"], PROMPT, "cursor")[0], crew.Box.EMPTY)

    def test_a_long_task_that_fills_the_input_has_not_arrived(self) -> None:
        long = crew.instruction("check " * 420)
        rows = [long[n:n + 72] for n in range(0, len(long), 72)]
        self.assertGreater(len(rows), crew.SCREEN_LINES)
        for below in ("─" * 72, "─" * 72 + "\n  model · ctx 2%"):
            self.assertEqual(crew.read_box("\x1b[0m❯ " + "\n  ".join(rows) + "\n" + below, long, "claude"), (crew.Box.OURS, 0))
        self.assertEqual(crew.read_box("\x1b[0m❯ " + "\n  ".join(rows) + " and more\n" + "─" * 72, long, "claude"), (crew.Box.DRAFT, 0))
        self.assertEqual(crew.read_box("\x1b[0m│ ❯ " + "│\n│   ".join(rows) + "│\n╰" + "─" * 72, long, "grok"), (crew.Box.OURS, 0))

    def test_our_words_are_known_when_wrapped_and_without_blank_rows(self) -> None:
        self.assertEqual(crew.read_box("› %s\n  %s\n  fake model" % (PROMPT[:31], PROMPT[31:]), PROMPT, "codex"), (crew.Box.OURS, 0))
        self.assertEqual(crew.read_box("› %s\n• OK\n› Ask Codex to do anything\n  fake model" % PROMPT, PROMPT, "codex"), (crew.Box.EMPTY, 1))

    def test_agents_are_known_by_the_names_they_really_use(self) -> None:
        for name, kind in (("claude-code", "claude"), ("/x/bin/claude", "claude"), ("grok-1.0.122-macos-aarch64", "grok"), ("muse-bin-1.5.5-R11585.1", "muse"),
                           ("antigravity", "agy"), ("cursor-agent", "cursor"), ("node", ""), ("2.1.358", ""), ("grokking", ""), ("zsh", "")):
            self.assertEqual(crew.known(name), kind, name)


class Quiet(Timed):
    def test_looking_never_starts_rex(self) -> None:
        sent: List[List[str]] = []

        def answered(command: List[str], *_: Any) -> Any:
            sent.append(command)
            return type("Done", (), {"returncode": 0, "stdout": "", "stderr": ""})
        with patch.object(crew, "run", answered):
            jarvis_rex.rex("ls")
        self.assertIn("--autostart=false", sent[0])

    def test_a_host_that_does_not_answer_is_said_and_never_raised(self) -> None:
        def slow(*_: Any, **__: Any) -> Any:
            raise crew.Lost("slow")
        with patch.object(crew, "run", slow):
            team = crew.Crew((jarvis_rex.Rex(), jarvis_orca.Orca()))
            for host in ("rex", "orca"):
                for call in (lambda: team.send(host + ":x", TASK), lambda: team.read(host + ":x"), lambda: team.start("codex", host, HERE, TASK)):
                    with self.assertRaises(crew.Refused) as caught:
                        call()
                    self.assertIn("did not answer in time", str(caught.exception))


class Starter:
    name = "rex"

    def __init__(self, found: Optional[crew.Agent]):
        self.found, self.started = found, 0

    def up(self) -> bool:
        return True

    def start(self, kind: str, path: str, prompt: str) -> crew.Agent:
        self.started += 1
        if self.started == 1:
            raise crew.Unsure(crew.Unseen("codex", [], []))
        return crew.Agent("rex:two", kind, "working", "")

    def find(self, doubt: Any) -> Optional[crew.Agent]:
        return self.found


class Start(unittest.TestCase):
    def begin(self, answered: bool) -> str:
        def pane(name: str, label: str, session: str) -> Any:
            return {"block_id": name, "label": label, "session": session, "session_id": "s"}
        old, theirs, ours = pane("block:0", "shell", "Work"), pane("block:9", "codex", "Work"), pane("block:" + "a" * 36, "shell", "Jarvis")
        started: List[int] = []

        def rex(*args: str) -> str:
            if args[0] == "ls":
                return json.dumps({"sessions": [{"session_id": "a", "label": "Work"}, {"session_id": "b", "label": "Other"}]})
            started.append(1)
            if not answered:
                raise crew.Lost("slow")
            return json.dumps({"initial_windows": [{"block_ids": [ours["block_id"]]}]})
        with patch.object(jarvis_rex, "rex", rex), patch.object(jarvis_rex, "blocks", lambda: [old, ours, theirs] if started else [old]), \
             patch.object(jarvis_rex, "told", lambda block: {"state": "working"}), patch.object(jarvis_rex, "kind_of", lambda block, record: "codex"), \
             patch.object(jarvis_rex.shutil, "which", lambda name: "/bin/" + name), patch.object(jarvis_rex, "time", Clock()):
            return jarvis_rex.Rex().start("codex", HERE, PROMPT).address

    def test_an_agent_the_boss_opens_meanwhile_is_not_taken_for_ours(self) -> None:
        for answered in (True, False):
            self.assertEqual(self.begin(answered), "rex:block:" + "a" * 36)

    def test_orca_may_open_a_chat_or_a_terminal(self) -> None:
        rows = [{"address": "orca:t1", "kind": "codex", "chat": False, "handle": "t1", "id": "x", "state": "working", "stamp": "", "title": ""},
                {"address": "orca:c1", "kind": "claude", "chat": True, "handle": "", "id": "c1", "state": "working", "stamp": "", "title": ""}]
        for outcome, address in (({"kind": "terminal", "handle": "t1"}, "orca:t1"), ({"kind": "structured", "sessionId": "c1", "handle": "structured-agent-session-c1"}, "orca:c1")):
            with patch.object(jarvis_orca, "orca", lambda *_, **__: {"outcome": outcome}), patch.object(jarvis_orca, "rows", lambda: rows):
                self.assertEqual(jarvis_orca.Orca().start("codex", HERE, PROMPT).address, address)

    def test_a_start_that_was_not_seen_is_found_and_not_repeated(self) -> None:
        for found, started in ((crew.Agent("rex:one", "codex", "working", ""), 1), (None, 2)):
            host = Starter(found)
            team = crew.Crew((host,))
            self.assertIn("could not see", team.start("codex", "rex", HERE, TASK))
            self.assertIn("Started codex", team.start("codex", "rex", HERE, TASK))
            self.assertEqual(host.started, started)

    def test_another_kind_or_folder_is_another_start(self) -> None:
        for kind, folder in (("claude", HERE), ("codex", os.path.dirname(HERE))):
            team = crew.Crew((Starter(crew.Agent("rex:one", "codex", "working", "")),))
            team.start("codex", "rex", HERE, TASK)
            self.assertIn("rex:two", team.start(kind, "rex", folder, TASK))

    def test_an_agent_that_closed_is_not_reported_as_started(self) -> None:
        team = crew.Crew((Starter(crew.Agent("rex:one", "codex", "ended", "")),))
        team.start("codex", "rex", HERE, TASK)
        with self.assertRaises(crew.Refused) as caught:
            team.start("codex", "rex", HERE, TASK)
        self.assertIn("closed at once", str(caught.exception))

    def test_orca_started_it_even_if_the_list_is_slow_afterwards(self) -> None:
        for lost, want in ((False, "Started codex in Orca as orca:t1"), (True, "could not see")):
            launched: List[int] = []

            def orca(*args: str, **_: Any) -> Any:
                launched.append(1)
                if lost:
                    raise crew.Lost("slow")
                return {"outcome": {"kind": "terminal", "handle": "t1"}}

            def rows() -> Any:
                if launched:
                    raise crew.Lost("slow")
                return []
            with patch.object(jarvis_orca, "orca", orca), patch.object(jarvis_orca, "rows", rows):
                self.assertIn(want, crew.Crew((jarvis_orca.Orca(),)).start("codex", "orca", HERE, TASK))

    def test_a_different_start_is_a_new_agent(self) -> None:
        host = Starter(crew.Agent("rex:one", "codex", "working", ""))
        team = crew.Crew((host,))
        team.start("codex", "rex", HERE, TASK)
        self.assertIn("rex:two", team.start("codex", "rex", HERE, "Another task."))
        doubt, = team.unseen.values()
        self.assertEqual(doubt.before, ["rex:two"], "an agent that is known is never taken for the one in doubt")

    def test_another_start_in_between_does_not_forget_the_one_in_doubt(self) -> None:
        host = Starter(crew.Agent("rex:one", "codex", "working", ""))
        team = crew.Crew((host,))
        for task in (TASK, "Another task."):
            team.start("codex", "rex", HERE, task)
        self.assertIn("rex:one", team.start("codex", "rex", HERE, TASK))
        self.assertEqual(host.started, 2)


class Hosts(unittest.TestCase):
    def host(self, name: str, outcome: Any) -> Any:
        def agents() -> List[crew.Agent]:
            if isinstance(outcome, Exception):
                raise outcome
            return outcome
        return type("Host", (), {"name": name, "agents": staticmethod(agents)})()

    def test_one_silent_or_missing_host_does_not_hide_the_other(self) -> None:
        one = [crew.Agent("orca:x", "claude", "idle", "here")]
        for broken, silent in ((crew.Absent("no"), []), (crew.Lost("slow"), ["rex"]), (json.JSONDecodeError("bad", "", 0), ["rex"])):
            told = json.loads(crew.Crew((self.host("rex", broken), self.host("orca", one))).list(""))
            self.assertEqual(([a["agent"] for a in told["agents"]], told["could_not_read"]), (["orca:x"], silent))
        with self.assertRaises(crew.Refused):
            crew.Crew((self.host("rex", crew.Absent("no")), self.host("orca", crew.Absent("no")))).list("")

    def answered(self, code: int, out: str, err: str = "") -> Any:
        return patch.object(crew, "run", return_value=type("Done", (), {"returncode": code, "stdout": out, "stderr": err})())

    def test_rex_errors_are_sorted_into_absent_lost_and_refused(self) -> None:
        for err, kind in (("Error: no Rex server is running at /x, and autostart is disabled", crew.Absent), ("Error: context deadline exceeded", crew.Lost),
                          ("Error: stream response failed: input/output error", crew.Refused)):
            with self.answered(1, "", err), self.assertRaises(kind) as caught:
                jarvis_rex.rex("ls")
            self.assertIs(type(caught.exception), kind)
        with self.answered(0, "garbage"), self.assertRaises(crew.Lost):
            jarvis_rex.result("ls")

    def test_orca_errors_are_sorted_into_absent_lost_and_refused(self) -> None:
        for error, kind in (({"code": "runtime_unavailable", "data": {"requestSent": False}}, crew.Absent), ({"code": "agent_prompt_blocked", "data": {"effectsApplied": False}}, crew.Refused),
                            ({"code": "selector_not_found"}, crew.Refused), ({"code": "timeout"}, crew.Lost), ({"code": "runtime_unavailable", "data": {"requestSent": True}}, crew.Lost)):
            with self.answered(1, json.dumps({"ok": False, "error": error})), self.assertRaises(kind) as caught:
                jarvis_orca.orca("status")
            self.assertIs(type(caught.exception), kind)
        with self.answered(0, "garbage"), self.assertRaises(crew.Lost):
            jarvis_orca.orca("status")

    def test_orca_does_not_repeat_into_a_busy_agent_or_for_another_task(self) -> None:
        for state, task in (("working", TASK), ("idle", "Something else.")):
            row = {"address": "orca:t", "kind": "codex", "chat": False, "handle": "t", "id": "x", "state": "unknown", "stamp": "", "title": ""}
            sent: List[Any] = []

            def orca(*args: str, **_: Any) -> Any:
                if args[:2] == ("terminal", "send"):
                    sent.append(args)
                    raise crew.Lost("slow")
                return {"terminal": {"source": "screen", "tail": ["› Ask Codex to do anything"]}}
            with patch.object(jarvis_orca, "orca", orca), patch.object(jarvis_orca, "rows", lambda: [row]), patch.object(crew, "time", Clock()):
                team = crew.Crew((jarvis_orca.Orca(),))
                team.send("orca:t", TASK)
                row["state"] = state
                team.send("orca:t", task)
            self.assertEqual(len(sent), 1, (state, task))

    def test_our_words_waiting_in_orca_are_entered_and_not_written_twice(self) -> None:
        row = {"address": "orca:t", "kind": "codex", "chat": False, "handle": "t", "id": "x", "state": "idle", "stamp": "", "title": ""}
        for draft, want in ((PROMPT, crew.Box.OURS), ("my words", crew.Box.DRAFT), (None, crew.Box.EMPTY)):
            shown = {"terminal": {"source": "screen", "tail": ["› Ask Codex to do anything"], "draft": draft}}
            with patch.object(jarvis_orca, "orca", lambda *_, **__: shown), patch.object(jarvis_orca, "rows", lambda: [row]):
                self.assertIs(jarvis_orca.Pane("t", "codex", "orca:t").look(PROMPT).box, want)

    def test_a_password_in_what_an_orca_agent_said_is_covered(self) -> None:
        row = {"address": "orca:c", "kind": "claude", "chat": True, "handle": "", "id": "c", "state": "idle", "stamp": "", "title": ""}
        for text in ('{"password": "hunter2hunter2"}', json.dumps(json.dumps({"api_key": "hunter2hunter2"})), "line\nghp_" + "a1" * 12, '{"password": "correct hunter2 horse"}', "password: 'correct hunter2 horse'", '{"secret": "a\\\\"b hunter2"}'):
            with patch.object(jarvis_orca, "orca", lambda *_, **__: {"entries": [{"role": "assistant", "text": text}]}), patch.object(jarvis_orca, "rows", lambda: [row]):
                said = crew.Crew((jarvis_orca.Orca(),)).read("orca:c")
            self.assertNotRegex(said, "hunter2|ghp_a1")

    def test_orca_repeats_an_unsure_task_under_the_same_number(self) -> None:
        sent: List[Any] = []
        row = {"address": "orca:t", "kind": "codex", "chat": False, "handle": "t", "id": "", "state": "unknown", "stamp": "", "title": ""}

        def orca(*args: str, **_: Any) -> Any:
            if args[:2] == ("terminal", "send"):
                sent.append(args[args.index("--retry-request") + 1] if "--retry-request" in args else "")
                raise crew.Lost("slow")
            return {"terminal": {"source": "screen", "tail": ["› Ask Codex to do anything"]}}
        with patch.object(jarvis_orca, "orca", orca), patch.object(jarvis_orca, "rows", lambda: [row]), patch.object(crew, "time", Clock()):
            team = crew.Crew((jarvis_orca.Orca(),))
            for _ in range(2):
                self.assertIn("could not see", team.send("orca:t", TASK))
        self.assertEqual(len(sent), 2)
        self.assertTrue(sent[0])
        self.assertEqual(sent[0], sent[1])


class Chat(Timed):
    def test_a_chat_is_believed_by_its_transcript_and_never_told_twice(self) -> None:
        row = {"address": "orca:c", "kind": "claude", "chat": True, "handle": "", "id": "c", "state": "working", "stamp": "", "title": ""}
        for reaches, want in ((True, "arrived"), (False, "unsure")):
            heard, sent = ["Something before."], []

            def orca(*args: str, **_: Any) -> Any:
                if args[1] == "read":
                    return {"entries": [{"role": "user", "text": text} for text in heard]}
                sent.append(args)
                if reaches:
                    heard.append(PROMPT)
                raise crew.Lost("slow")
            with patch.object(jarvis_orca, "orca", orca), patch.object(jarvis_orca, "rows", lambda: [row]):
                team = crew.Crew((jarvis_orca.Orca(),))
                said = [team.send("orca:c", TASK) for _ in range(1 if reaches else 2)]
            self.assertTrue(all(("could not see" in s) == (want == "unsure") for s in said), said)
            self.assertEqual(len(sent), 1)


class Asked(unittest.TestCase):
    def test_the_agent_list_is_answered_at_once_for_both_places(self) -> None:
        entry = {"agent": "orca:x", "kind": "claude", "state": "working", "title": "here", "where": "orca"}
        for words, where in (("에이전트 목록", ""), ("자비스, 렉스 상태 알려 줘", "rex"), ("오르카 에이전트 목록 보여줘", "orca"), ("list agents", ""), ("show the Orca agents", "orca")):
            asked: List[Any] = []

            def call(tool: str, **given: Any) -> str:
                asked.append((tool, given))
                return json.dumps({"agents": [entry], "could_not_read": ["rex"]})
            said = jarvis_quick.answer(words, call)
            self.assertEqual(asked, [("agent_list", {"where": where})])
            self.assertIn("I found 1 agent, boss. I could not read Rex.", said)
            self.assertIn("Orca · here · claude · 작업 중", said)
            self.assertNotIn("orca:x", said)

    def test_a_silent_host_is_not_an_empty_one(self) -> None:
        said = jarvis_quick.answer("에이전트 목록", lambda *_, **__: json.dumps({"agents": [], "could_not_read": ["rex"]}))
        self.assertTrue(said.startswith("I could not read Rex, boss."))

    def test_handing_over_work_is_for_the_brain(self) -> None:
        self.assertIsNone(jarvis_quick.answer("오르카에 있는 클로드한테 테스트 돌리라고 해", lambda *_, **__: self.fail("asked")))


if __name__ == "__main__":
    unittest.main()
