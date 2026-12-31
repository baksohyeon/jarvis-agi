import json, os, re, sys, tempfile
sys.dont_write_bytecode = True

CONFIG = "~/.local/share/jarvis-tts/interrupt"
LEDGER = "~/.local/share/jarvis-tts/announced.json"
LEVELS = ("quiet", "normal", "eager")
DEFAULT = "normal"
PATIENCE = 12
SUMMARY_SECONDS = 60
WAITING = "Boss, %s is waiting for you."
TROUBLE = "Boss, there is a problem in %s."
FINISHED = "%s is done."
SUMMARY = "Boss, %d session%s finished: %s."


def configured(path=CONFIG):
    try:
        with open(os.path.expanduser(path), encoding="utf-8") as f:
            named = f.readline().strip()
    except (OSError, ValueError):
        named = ""
    named = (os.environ.get("JARVIS_INTERRUPT") or named or DEFAULT).strip().lower()
    return named if named in LEVELS else DEFAULT


def spoken(name):
    words = " ".join(re.findall(r"[A-Za-z0-9]+", name))
    return words or "one of your sessions"


class Ledger:
    def __init__(self, path=None, on_error=lambda text: None):
        self.on_error = on_error
        self.path = os.path.expanduser(path or os.environ.get("JARVIS_ANNOUNCED") or LEDGER)
        self.rows = {"waiting": {}, "done": {}}
        try:
            with open(self.path, encoding="utf-8") as f:
                found = json.load(f)
            for kind in self.rows:
                for block, row in (found.get(kind) or {}).items():
                    if isinstance(row, list) and len(row) == 2 and isinstance(row[0], (int, float)) and isinstance(row[1], bool):
                        self.rows[kind][block] = row
        except (OSError, ValueError, AttributeError, TypeError):
            pass
        self.written = json.dumps(self.rows, sort_keys=True)

    def save(self):
        body = json.dumps(self.rows, sort_keys=True)
        if body == self.written:
            return
        try:
            os.makedirs(os.path.dirname(self.path), mode=0o700, exist_ok=True)
            with open(self.path + ".part", "w", encoding="utf-8") as f:
                f.write(body)
            os.chmod(self.path + ".part", 0o600)
            os.replace(self.path + ".part", self.path)
            self.written = body
        except OSError as e:
            self.on_error("알린 일을 적지 못했습니다. 다시 켜면 같은 알림을 또 할 수 있습니다: %s" % e)


class Manners:
    def __init__(self, ledger=None, level=None):
        self.level = level or configured()
        self.ledger, self.restored = ledger, ledger is not None
        self.waiting = dict(ledger.rows["waiting"]) if ledger else {}
        self.done = dict(ledger.rows["done"]) if ledger else {}
        self.before = {}
        self.patience = 0 if self.level == "eager" else PATIENCE

    def news(self, agents, now, busy):
        if self.restored:
            self.restored = False
            self.waiting = {b: [now, r[1]] for b, r in self.waiting.items() if r[1]}
            self.done = {b: r for b, r in self.done.items() if not r[1] and now - r[0] < SUMMARY_SECONDS}
        captions, aloud = [], []
        for block in list(self.waiting):
            if agents.get(block, ("", "", ""))[1] not in ("blocked", "error"):
                del self.waiting[block]
        for block in list(self.done):
            if agents.get(block, ("", "", ""))[1] != "done":
                del self.done[block]
        for block, (name, state, _) in agents.items():
            if state == "done":
                if self.before.get(block) == "working" and block not in self.done:
                    self.done[block] = [now, False]
                continue
            if state not in ("blocked", "error"):
                continue
            row = self.waiting.setdefault(block, [now, False])
            if row[1]:
                continue
            line = (WAITING if state == "blocked" else TROUBLE) % spoken(name)
            if self.level == "quiet":
                row[1] = True
                captions.append(line)
            elif not busy and now - row[0] >= self.patience:
                row[1] = True
                aloud.append(line)
        fresh = [block for block, row in self.done.items() if not row[1]]
        if fresh and self.level != "eager":
            for block in fresh:
                self.done[block][1] = True
                captions.append(FINISHED % spoken(agents[block][0]))
        elif fresh and now - min(self.done[b][0] for b in fresh) >= SUMMARY_SECONDS:
            names = list(dict.fromkeys(spoken(agents[b][0]) for b in fresh))
            for block in fresh:
                self.done[block][1] = True
            line = SUMMARY % (len(fresh), "" if len(fresh) == 1 else "s", ", ".join(names))
            aloud.append(line)
        self.before = {block: a[1] for block, a in agents.items()}
        if self.ledger:
            self.ledger.rows = {"waiting": self.waiting, "done": self.done}
            self.ledger.save()
        return list(dict.fromkeys(captions)), list(dict.fromkeys(aloud))


def test():
    working, blocked, done = ("rex", "working", ""), ("rex", "blocked", ""), ("rex", "done", "")
    with tempfile.TemporaryDirectory() as folder:
        conf = os.path.join(folder, "interrupt")
        assert configured(conf) == DEFAULT, "no setting means today's manners"
        with open(conf, "w", encoding="utf-8") as f:
            f.write("EAGER\n")
        assert configured(conf) == "eager"
        with open(conf, "w", encoding="utf-8") as f:
            f.write("sometimes\n")
        assert configured(conf) == DEFAULT, "a word he made up changes nothing"
        real = os.environ.pop("JARVIS_INTERRUPT", None)
        try:
            os.environ["JARVIS_INTERRUPT"] = "quiet"
            assert configured(conf) == "quiet", "the environment wins over the file"
        finally:
            os.environ.pop("JARVIS_INTERRUPT", None)
            if real is not None:
                os.environ["JARVIS_INTERRUPT"] = real
    m = Manners(level="normal")
    assert m.news({"a": working}, 0, False) == ([], [])
    assert m.news({"a": blocked}, 1, False) == ([], [])
    assert m.news({"a": blocked}, PATIENCE, False) == ([], []), "not before twelve seconds"
    assert m.news({"a": blocked}, 1 + PATIENCE, False)[1] == [WAITING % "rex"]
    assert m.news({"a": blocked}, 99, False) == ([], []), "said once"
    m = Manners(level="normal")
    m.news({"a": working}, 0, False)
    assert m.news({"a": done}, 1, False) == (["rex is done."], []), "finished is a caption, as today"
    m = Manners(level="eager")
    assert m.news({"a": blocked}, 0, False)[1] == [WAITING % "rex"], "waiting is said at once"
    assert m.news({"a": blocked}, 0, False) == ([], [])
    assert m.news({"a": blocked}, 0, True) == ([], [])
    m = Manners(level="eager")
    assert m.news({"a": blocked}, 0, True) == ([], []), "never over a conversation"
    assert m.news({"a": blocked}, 1, False)[1] == [WAITING % "rex"]
    m = Manners(level="eager")
    m.news({"a": working, "b": working}, 0, False)
    assert m.news({"a": done, "b": done}, 1, False) == ([], []), "the summary comes later"
    line = SUMMARY % (2, "s", "rex")
    assert m.news({"a": done, "b": done}, 1 + SUMMARY_SECONDS, False) == ([], [line]), "one summary for both"
    assert m.news({"a": done, "b": done}, 999, False) == ([], []), "said once"
    m = Manners(level="quiet")
    m.news({"a": working}, 0, False)
    assert m.news({"a": blocked, "b": working}, 1, False) == ([WAITING % "rex"], []), "quiet only writes"
    assert m.news({"a": blocked, "b": done}, 2, False) == (["rex is done."], []), "nothing is said aloud"
    m = Manners(level="quiet")
    m.news({"b": working}, 0, False)
    assert m.news({"b": done}, 1, False) == (["rex is done."], [])
    with tempfile.TemporaryDirectory() as folder:
        path = os.path.join(folder, "announced.json")
        first = Manners(Ledger(path), level="normal")
        first.news({"a": blocked}, 0, False)
        assert first.news({"a": blocked}, PATIENCE + 1, False)[1] == [WAITING % "rex"]
        assert Ledger(path).rows["waiting"]["a"] == [0, True], "the wait is written down"
        again = Manners(Ledger(path), level="normal")
        assert again.news({"a": blocked}, PATIENCE + 2, False) == ([], []), "not said again after a restart"
        again.news({"a": working}, PATIENCE + 3, False)
        assert again.news({"a": blocked}, PATIENCE + 4, False) == ([], []), "a new wait starts its own clock"
        assert again.news({"a": blocked}, 2 * PATIENCE + 5, False)[1] == [WAITING % "rex"], "and is said once"
        path = os.path.join(folder, "done.json")
        one = Manners(Ledger(path), level="eager")
        one.news({"a": working}, 0, False)
        one.news({"a": done}, 1, False)
        two = Manners(Ledger(path), level="eager")
        assert two.news({"a": done}, 2, False) == ([], []), "the summary outlives the restart"
        assert two.news({"a": done}, 1 + SUMMARY_SECONDS, False)[1] == [SUMMARY % (1, "", "rex")]
        assert not os.path.exists(path + ".part"), "no half-written ledger is left behind"
        stale = os.path.join(folder, "stale.json")
        old = Ledger(stale)
        old.rows["done"]["z"] = [0, False]
        old.save()
        assert Manners(Ledger(stale), level="eager").news({"z": done}, 10 * SUMMARY_SECONDS, False) == ([], []), "old news is not read out"
    assert spoken("fix-login 수정") == "fix login" and spoken("한글 탭") == "one of your sessions"
    with tempfile.TemporaryDirectory() as folder:
        conf = os.path.join(folder, "interrupt")
        with open(conf, "wb") as f:
            f.write(b"\xff\xfequiet\n")
        assert configured(conf) == DEFAULT, "an unreadable setting means today's manners, not a crash"
    print("ok")


def main(what):
    if what == "--test":
        return test()
    if what in LEVELS:
        path = os.path.expanduser(CONFIG)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write(what + "\n")
    elif what != "status":
        sys.exit("jarvis_interrupt.py [%s | status | --test]" % " | ".join(LEVELS))
    print(configured())


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "status")
