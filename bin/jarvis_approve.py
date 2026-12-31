import json, re, subprocess, sys, threading, time
from typing import Callable, Dict, List, NamedTuple, NoReturn, Optional, Tuple, Union

READ_TRIES, READ_PAUSE = 6, .5

YES_NO = re.compile(r"(?m)^[ │]*❯?\s*1\.\s+Yes\b")
ASKS = re.compile(r"Do you want to|Would you like to")
RULE = re.compile(r"^\s*[╭─━]{8}")


def ready_for_words(screen: str) -> bool:
    lines = [l for l in screen.splitlines() if l.strip()]
    rules = [i for i, l in enumerate(lines) if RULE.match(l)]
    if len(rules) < 2 or len(lines) - rules[-1] > 6:
        return False
    first = lines[rules[-2] + 1]
    return first.startswith("❯") and not re.match(r"❯\s*\d\.\s", first)


CODEX_ASKS = re.compile(r"(?m)^ *Would you like to .*\?\s*$")
CODEX_CHOICES = re.compile(r"(?m)^› 1\. (Yes\b.*)\n(?:.*\n)*? +[2-9]\. No\b.*\n\s*Press enter to confirm or esc to cancel\s*\Z")


def codex_dialog(screen: str) -> Optional[str]:
    choices = CODEX_CHOICES.search(screen.rstrip() + "\n")
    if not choices:
        return None
    asks = list(CODEX_ASKS.finditer(screen[:choices.start()]))
    if not asks:
        return None
    return "\n".join(l.strip() for l in screen[asks[-1].start():choices.start()].splitlines() if l.strip())


def dialog(screen: str) -> Optional[str]:
    if codex := codex_dialog(screen):
        return codex
    if ready_for_words(screen):
        return None
    choices = list(YES_NO.finditer(screen))
    if not choices:
        return None
    above = screen[:choices[-1].start()].splitlines()
    tail = screen[choices[-1].start():]
    below = [l for l in tail.splitlines() if l.strip()]
    if any(RULE.match(a) and re.match(r"❯(?!\s*\d\.)", b) for a, b in zip(below, below[1:])):
        return None
    if "❯" not in tail or not re.search(r"(?m)^[ │❯]*[2-9]\.\s+(No\b|Tell Claude)", tail) or not any(ASKS.search(l) for l in above[-4:]):
        return None
    rules = [i for i, l in enumerate(above) if RULE.match(l)]
    lines = [l.strip(" │╭╰╮╯") for l in above[(rules[-1] + 1 if rules else -20):]]
    text = "\n".join(l for l in lines if l.strip("╌─ ") and not l.startswith(("Rule ", "/permissions", "Do you want to proceed")))
    first = re.sub(r"^[ │❯]*1\.\s+|[ │]+$", "", tail.splitlines()[0])
    return (text + ("" if first == "Yes" or not text else "\n승인하면: " + first)) or None


class Unreadable(NamedTuple):
    why: str


class Dialog(NamedTuple):
    question: str
    yes_key: str = "1"


class NoDialog(NamedTuple):
    pass


class Pressed(NamedTuple):
    yes: bool


class Changed(NamedTuple):
    shown: str
    seen: Union[Dialog, NoDialog]


class NotDelivered(NamedTuple):
    why: str


class NothingAsked(NamedTuple):
    pass


Pane = Union[Unreadable, Dialog, NoDialog]
Outcome = Union[Pressed, Changed, Unreadable, NotDelivered, NothingAsked]


class Waiting(NamedTuple):
    agent: str
    name: str
    question: str


def run(*args: str) -> "subprocess.CompletedProcess[str]":
    return subprocess.run(args, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=15)


def lines_of_orca(out: str) -> Union[Unreadable, List[str]]:
    try:
        reply = json.loads(out)
        if not reply.get("ok", True):
            return Unreadable(str((reply.get("error") or {}).get("code")))
        read = reply["result"].get("terminal", reply["result"])
        lines = read.get("tail") or read.get("lines") or []
        source = read.get("source")
    except (ValueError, KeyError, TypeError, AttributeError) as e:
        return Unreadable("orca: %r" % e)
    return lines if any(lines) and source != "screen-unavailable" else Unreadable(source or "empty")


def read_pane(agent: str) -> Pane:
    try:
        if agent.startswith("orca:"):
            lines = lines_of_orca(run("orca", "terminal", "read", "--terminal", agent[5:], "--screen", "--json").stdout)
            if isinstance(lines, Unreadable):
                return lines
            screen = "\n".join(lines)
        else:
            done = run("rex", "capture", "-b", agent)
            screen = done.stdout
            if done.returncode or not screen.strip():
                return Unreadable("rex: %d %s" % (done.returncode, done.stderr.strip()[:80]))
    except (OSError, subprocess.SubprocessError) as e:
        return Unreadable(repr(e)[:120])
    return open_dialog(screen) or NoDialog()


CURSOR_ASKS = re.compile(r"(?m)^ *Run this command\?\s*\n(?:.*\n){0,4}? *→ Run \(once\) \(y\)\s*\n(?:.*\n)*? *Skip & tell the agent .*\(esc or n\)\s*\Z")


def cursor_dialog(screen: str) -> Optional[str]:
    asks = CURSOR_ASKS.search(screen.rstrip() + "\n")
    if not asks:
        return None
    above = screen[:asks.start()].splitlines()
    rules = [i for i, l in enumerate(above) if RULE.match(l)]
    return "\n".join(l.strip() for l in above[rules[-1] + 1:] if l.strip()) if rules else None


def open_dialog(screen: str) -> Optional[Dialog]:
    if cursor := cursor_dialog(screen):
        return Dialog(cursor, "y")
    question = dialog(screen)
    return Dialog(question) if question else None


def press(agent: str, yes: bool, yes_key: str) -> Union[Pressed, NotDelivered]:
    try:
        if agent.startswith("orca:"):
            done = run("orca", "terminal", "send", "--terminal", agent[5:], "--text", yes_key if yes else "\x1b", "--json")
        else:
            done = run("rex", *(("send", "-b", agent, yes_key) if yes else ("send-key", "-b", agent, "escape")))
    except (OSError, subprocess.SubprocessError) as e:
        return NotDelivered(repr(e)[:120])
    return NotDelivered((done.stderr or done.stdout).strip()[:120]) if done.returncode else Pressed(yes)


CLOCK = re.compile(r"^\s*[✻✽✶✳✢·*]\s+[A-Z][\w-]*…(\s+\([^()]*\))?\s*$")


def same(one: str, other: str) -> bool:
    still = lambda text: " ".join(" ".join(l for l in text.splitlines() if not CLOCK.match(l)).split())
    return still(one) == still(other)


def never(value: NoReturn) -> NoReturn:
    raise AssertionError("not handled: %r" % (value,))


def sentence(name: str, outcome: Outcome) -> str:
    if isinstance(outcome, Pressed):
        return "%s: %s했습니다" % (name, "승인" if outcome.yes else "거절")
    if isinstance(outcome, Unreadable):
        return "%s: 창을 읽을 수 없어 누르지 못했습니다. 그 창을 한 번 열어 주세요 (%s)" % (name, outcome.why)
    if isinstance(outcome, NotDelivered):
        return "%s: 전달하지 못했습니다. 그 창에서 직접 눌러 주세요 (%s)" % (name, outcome.why)
    if isinstance(outcome, Changed):
        return "%s: %s" % (name, "다른 질문으로 바뀌어 누르지 않았습니다" if isinstance(outcome.seen, Dialog) else "이미 답한 질문이라 누르지 않았습니다")
    if isinstance(outcome, NothingAsked):
        return "승인할 내용이 없습니다"
    never(outcome)


def card_of(waiting: Waiting) -> str:
    return "%s\n\n%s" % (waiting.name, waiting.question)


class Desk:
    def __init__(self, show: Callable[[str], None], read: Callable[[str], Pane] = read_pane,
                 press: Callable[[str, bool, str], Union[Pressed, NotDelivered]] = press) -> None:
        self.show, self.read, self.press = show, read, press
        self.now: Optional[Waiting] = None
        self.one_at_a_time = threading.Lock()

    def look(self, blocked: Dict[str, str]) -> None:
        with self.one_at_a_time:
            self._look(blocked)

    def _look(self, blocked: Dict[str, str]) -> None:
        now, found = self.now, None
        for agent in ([now.agent] if now and now.agent in blocked else []) + sorted(blocked):
            pane = self.read(agent)
            if isinstance(pane, Dialog):
                found = Waiting(agent, blocked[agent], pane.question)
                break
            if isinstance(pane, Unreadable) and now and now.agent == agent:
                found = now
        if found and now and found.agent == now.agent and same(found.question, now.question):
            found = now
        if found != self.now:
            self.now = found
            self.show(card_of(found) if found else "")

    def again(self, agent: str) -> Pane:
        pane = self.read(agent)
        for _ in range(READ_TRIES):
            if not isinstance(pane, Unreadable):
                break
            time.sleep(READ_PAUSE)
            pane = self.read(agent)
        return pane

    def answer(self, yes: bool, card: str) -> Tuple[str, Outcome]:
        with self.one_at_a_time:
            return self._answer(yes, card)

    def _answer(self, yes: bool, card: str) -> Tuple[str, Outcome]:
        shown = self.now
        if not shown:
            return "", NothingAsked()
        if card != card_of(shown):
            return card.split("\n")[0], Changed(card, Dialog(shown.question))
        pane = self.again(shown.agent)
        if isinstance(pane, Unreadable):
            self.show(card)
            return shown.name, pane
        self.now = None
        self.show("")
        if not isinstance(pane, Dialog) or not same(pane.question, shown.question):
            print("approval changed: shown %r, seen %r" % (shown.question, pane), file=sys.stderr, flush=True)
            return shown.name, Changed(shown.question, pane)
        return shown.name, self.press(shown.agent, yes, pane.yes_key)


def test():
    ask = "⏺ Bash(x)\n────────────────\n Bash command\n\n   rm -r build\n   Delete the build\n\n Do you want to proceed?\n ❯ 1. Yes\n   2. Yes, and don't ask again\n   3. No, tell Claude what to do\n"
    box = "─" * 60 + "\n❯ %s\n" + "─" * 60 + "\n  ⏵⏵ auto mode on\n"
    quoted = "⏺ Bash(grep -q '❯ 1. 병합 승인')\n Do you want to proceed?\n ❯ 1. Yes\n   2. No\n⏺ Approved, boss.\n"
    assert ready_for_words(quoted + box % "") and ready_for_words(quoted + box % "다음 질문")
    assert dialog(quoted + box % "") is None
    assert dialog(ask).startswith("Bash command\nrm -r build") and dialog("hello\n❯ ") is None
    assert dialog("Which colour do you want?\n❯ 1. Red\n  2. Blue\n") is None, "a choice is not a yes or no"
    codex = ("• I'll ask.\n\n  Would you like to run the following command?\n\n  Environment: local\n\n  Reason: Do you approve?\n\n  $ touch a.txt\n\n"
             "› 1. Yes, proceed (y)\n  2. Yes, and don't ask again for commands that start with `touch\n     a.txt` (p)\n  3. No, and tell Codex what to do differently (esc)\n\n  Press enter to confirm or esc to cancel\n")
    assert (dialog(codex) or "").endswith("$ touch a.txt") and (dialog(codex) or "").startswith("Would you like to run"), "Codex asks in its own shape"
    assert dialog(codex + "\n" + "─" * 20 + "\n» Ask Codex to do anything\n" + "─" * 20 + "\n") is None, "an answered question of Codex is not open"
    cursor = ("  $ touch a.txt Waiting for approval...\n" + "─" * 20 + "\n $  touch a.txt in .\n Run this command?\n Not in allowlist: touch\n  → Run (once) (y)\n"
              "    Add Shell(touch) to allowlist? (tab)\n    Run Everything (shift+tab)\n    Skip & tell the agent what to do instead (esc or n)\n")
    assert open_dialog(cursor) == Dialog("$  touch a.txt in .", "y"), "Cursor takes y, not 1"
    assert open_dialog(cursor + "  Done.\n  → Add a follow-up\n") is None and open_dialog(codex) == Dialog(dialog(codex) or "")
    footer = "".join("  line %d\n" % i for i in range(9))
    assert dialog(ask + box % "" + footer) is None, "a dialog quoted above the input box is not open"
    assert "START" in (dialog(ask.replace("rm -r build", "START " + "x" * 4000)) or ""), "the start of a long command is never cut"
    plan = "─" * 20 + "\n The plan\n\n Would you like to proceed?\n ❯ 1. Yes, and auto-accept edits\n   2. Yes, manually approve edits\n   3. Yes, other\n   4. No, keep planning\n"
    assert (dialog(plan) or "").endswith("승인하면: Yes, and auto-accept edits"), "the card says what a yes means"
    assert dialog("1. Yes\nnotes\n2. No\n") is None, "words in a text are not a question"
    for out, wanted in (('{"ok": false, "error": {"code": "terminal_handle_stale"}}', "terminal_handle_stale"),
                        ('{"ok": true, "result": {"terminal": {"tail": [], "source": "screen-unavailable"}}}', "screen-unavailable"),
                        ('{"ok": true, "result": {"terminal": {"tail": []}}}', "empty")):
        assert lines_of_orca(out) == Unreadable(wanted), out
    assert isinstance(lines_of_orca("not json"), Unreadable)
    assert lines_of_orca('{"ok": true, "result": {"terminal": {"tail": ["a"], "source": "screen"}}}') == ["a"]

    global run, READ_PAUSE
    real_run, real_pause, READ_PAUSE = run, READ_PAUSE, 0
    try:
        run = lambda *args: subprocess.CompletedProcess(args, 3, "", "Error: block target not found")
        assert isinstance(read_pane("block:gone"), Unreadable), "a failed read is not an empty window"
        assert isinstance(press("block:gone", True, "1"), NotDelivered)
        run = lambda *args: subprocess.CompletedProcess(args, 0, ask, "")
        assert isinstance(read_pane("block:here"), Dialog)
        run = real_run

        first, other, panes, shown, pressed = Dialog("rm -r build"), Dialog("rm -r home"), {}, [], []

        def read(agent):
            queue = panes[agent]
            return queue.pop(0) if len(queue) > 1 else queue[0]
        desk = Desk(shown.append, read, lambda agent, yes, yes_key: pressed.append((agent, yes)) or Pressed(yes))
        both, answer = {"a": "Alpha", "b": "Beta"}, lambda yes: desk.answer(yes, shown[-1])
        panes.update(a=[first], b=[first])
        desk.look(both)
        desk.look(both)
        assert shown == ["Alpha\n\nrm -r build"] and not pressed, "shown once, never pressed by itself"
        assert answer(True) == ("Alpha", Pressed(True)) and pressed == [("a", True)] and shown[-1] == ""
        assert answer(True)[1] == NothingAsked() and len(pressed) == 1, "a second click presses nothing"
        desk.look({"b": "Beta"})
        panes["b"] = [Unreadable("x"), Unreadable("x"), first]
        assert answer(True) == ("Beta", Pressed(True)), "a window that cannot be read for a moment is read again"
        panes["b"] = [first]
        desk.look({"b": "Beta"})
        panes["b"] = [Unreadable("gone")]
        assert answer(True) == ("Beta", Unreadable("gone")) and len(pressed) == 2 and desk.now
        desk.look({"b": "Beta"})
        assert desk.now and shown[-1].startswith("Beta"), "the card stays while the window cannot be read"
        panes["b"] = [other]
        assert answer(True) == ("Beta", Changed("rm -r build", other)) and len(pressed) == 2
        panes["b"] = [first]
        desk.look({"b": "Beta"})
        panes["b"] = [NoDialog()]
        assert answer(True) == ("Beta", Changed("rm -r build", NoDialog())) and len(pressed) == 2
        panes["b"] = [Dialog("rm  -r\nbuild")]
        desk.look({"b": "Beta"})
        panes["b"] = [first]
        assert answer(False) == ("Beta", Pressed(False)), "the same words wrapped another way are the same question"
        clock = "✻ Working… (%ds · ↓ 1.2k tokens)\n Bash command\n\n   %s\n\n Do you want to proceed?\n ❯ 1. Yes\n   2. No\n"
        at = lambda seconds, command="touch a": Dialog(dialog(clock % (seconds, command)) or "")
        panes["b"] = [at(1)]
        desk.look({"b": "Beta"})
        cards = len(shown)
        panes["b"] = [at(2)]
        desk.look({"b": "Beta"})
        assert len(shown) == cards, "a ticking clock is not a new card"
        panes["b"] = [at(3)]
        assert answer(True) == ("Beta", Pressed(True)), "a ticking clock does not refuse the owner"
        panes["b"] = [at(4)]
        desk.look({"b": "Beta"})
        panes["b"] = [at(4, "touch b")]
        assert isinstance(answer(True)[1], Changed), "another command is another question"
        gone = Desk(shown.append, read, lambda agent, yes, yes_key: Pressed(yes))
        panes.update(a=[first], b=[other])
        gone.look({"a": "Alpha"})
        panes["a"] = [Unreadable("x")]
        gone.look(both)
        assert gone.now and gone.now.agent == "b", "one window that cannot be read does not hide the others"
        for outcome in (Pressed(True), first and Changed("x", other), Unreadable("x"), NotDelivered("x"), NothingAsked()):
            assert sentence("Alpha", outcome)
    finally:
        run, READ_PAUSE = real_run, real_pause


if __name__ == "__main__":
    test()
