import hashlib, json, os, re, sys, tempfile, time, unittest.mock

import jarvis_talk

STATE = os.path.expanduser("~/.local/share/jarvis-tts/thought.json")
THRESHOLD, NIGHT_THRESHOLD, GAP_SECONDS, KEY_SECONDS = .6, .85, 8 * 60, 90 * 60
WAIT_MINUTES, STALE_MINUTES, MEETING_MINUTES, MEETING_LEAD, NIGHT = 15, 45, 20, 11, (23, 7)
QUIET_MODES = ("", "standby")


def plain(name):
    return " ".join(re.findall(r"[A-Za-z0-9]+", str(name))) or "one of your sessions"


def night(at):
    hour = time.localtime(at).tm_hour
    return hour >= NIGHT[0] or hour < NIGHT[1]


def stamp(agents, meetings, at):
    rows = sorted((str(b), str(n), str(s), str(t)) for b, (n, s, t) in agents.items())
    day = sorted((str(m.get("at")), str(m.get("title"))) for m in meetings)
    return hashlib.sha1(repr((rows, day, int(at // 60))).encode()).hexdigest()


class Thought:
    def __init__(self, path=STATE):
        self.path, self.on, self.kept, self.seen, self.said, self.last, self.mark, self.subtitle = path, False, False, {}, {}, 0, "", ""
        self.load()

    def load(self):
        try:
            with open(self.path, encoding="utf-8") as f:
                known = json.load(f)
        except (OSError, ValueError):
            known = {}
        known = known if isinstance(known, dict) else {}
        said = known.get("said") if isinstance(known.get("said"), dict) else {}
        self.heed(known)
        self.said = {str(k): float(v) for k, v in said.items() if isinstance(v, (int, float))}
        self.last = float(known["last"]) if isinstance(known.get("last"), (int, float)) else 0

    def heed(self, known=None):
        if known is None:
            try:
                with open(self.path, encoding="utf-8") as f:
                    known = json.load(f)
            except (OSError, ValueError):
                known = {}
        self.kept = bool(known.get("on")) if isinstance(known, dict) else False
        self.on = self.kept or os.environ.get("JARVIS_THOUGHTS") == "1"

    def save(self):
        os.makedirs(os.path.dirname(self.path), exist_ok=True)
        with open(self.path + ".part", "w", encoding="utf-8") as f:
            json.dump({"on": self.kept, "last": self.last, "said": self.said}, f)
        os.chmod(self.path + ".part", 0o600)
        os.replace(self.path + ".part", self.path)

    def toggle(self, on=None):
        self.kept = not self.on if on is None else bool(on)
        self.on = self.kept or os.environ.get("JARVIS_THOUGHTS") == "1"
        self.save()
        return self.on

    def observe(self, agents, at):
        seen = {}
        for block, (name, state, text) in agents.items():
            before = self.seen.get(block)
            seen[block] = [state, text, before[2] if before and before[:2] == [state, text] else at]
        self.seen = seen

    @staticmethod
    def left(meeting, at):
        day = time.strftime("%Y-%m-%d ", time.localtime(at))
        try:
            return (time.mktime(time.strptime(day + str(meeting["at"]), "%Y-%m-%d %H:%M")) - at) / 60
        except (ValueError, TypeError, KeyError):
            return None

    def candidates(self, agents, meetings, at):
        found = []
        for block, (name, state, text) in agents.items():
            since = self.seen.get(block, [state, text, at])[2]
            mins, who = int((at - since) // 60), plain(name)
            if state in ("blocked", "error") and mins >= WAIT_MINUTES:
                stuck = state == "error"
                found.append(("wait:%s:%s" % (block, state), (.66 if stuck else .6) + min(mins - WAIT_MINUTES, 40) / 130,
                              "Boss, %s has been %s for %d minutes." % (who, "on an error" if stuck else "waiting", mins),
                              "보스, %s가 %d분째 %s 있습니다." % (who, mins, "오류에 막혀" if stuck else "기다리고")))
            elif state == "working" and mins >= STALE_MINUTES:
                found.append(("stale:%s" % block, .52 + min(mins - STALE_MINUTES, 80) / 300,
                              "Boss, %s has been on the same step for %d minutes." % (who, mins),
                              "보스, %s가 %d분째 같은 단계에 머물러 있습니다." % (who, mins)))
        for m in meetings:
            left = self.left(m, at)
            if left is not None and MEETING_LEAD < left <= MEETING_MINUTES:
                found.append(("meeting:%s:%s" % (m.get("at"), m.get("title")), .62 + (MEETING_MINUTES - left) / 120,
                              "Boss, your %s meeting is %d minutes away." % (m["at"], int(left)),
                              "보스, %s 일정이 %d분 남았습니다." % (m["at"], int(left))))
        busy = sorted(n for n, s, _ in agents.values() if s == "working")
        if night(at) and busy:
            clock = time.strftime("%H:%M", time.localtime(at))
            found.append(("night:%s" % time.strftime("%Y-%m-%d", time.localtime(at)), .9,
                          "Boss, it is %s. %d agent%s still at work." % (clock, len(busy), "" if len(busy) == 1 else "s"),
                          "보스, 지금 %s입니다. 에이전트 %d개가 아직 작업 중입니다." % (clock, len(busy))))
        return sorted(found, key=lambda c: (-c[1], c[0]))

    def due(self, agents, meetings, at, mode="", muted=False, hush=0, away=None):
        self.heed()
        if not self.on:
            return []
        mark = stamp(agents, meetings, at)
        if mark == self.mark:
            return []
        self.mark = mark
        self.observe(agents, at)
        if muted or hush > at or mode not in QUIET_MODES:
            return []
        floor = NIGHT_THRESHOLD if night(at) else THRESHOLD
        ready = [c for c in self.candidates(agents, meetings, at)
                 if c[1] >= floor and at - self.said.get(c[0], 0) >= KEY_SECONDS and at - self.last >= GAP_SECONDS]
        if not ready:
            return []
        if (jarvis_talk.seconds_away() if away is None else away) > jarvis_talk.AWAY_SECONDS:
            return []
        key, _, say, ko = ready[0]
        jarvis_talk.KOREAN.pop(self.subtitle, None)
        jarvis_talk.KOREAN[say], self.subtitle = ko, say
        self.said = {k: v for k, v in self.said.items() if at - v < KEY_SECONDS}
        self.said[key], self.last = at, at
        self.save()
        return [say]


def main_switch(path, on):
    Thought(path).toggle(on)


def test():
    root = time.mktime(time.strptime("2026-12-29 14:00", "%Y-%m-%d %H:%M"))
    os.environ.pop("JARVIS_THOUGHTS", None)
    with tempfile.TemporaryDirectory() as folder, unittest.mock.patch.object(jarvis_talk, "seconds_away", lambda: 0):
        path = os.path.join(folder, "thought.json")
        t = Thought(path)
        assert not t.on and t.due({"a": ("rex", "blocked", "")}, [], root) == [] and not os.path.exists(path), "off by default and silent"
        assert t.toggle(True) and json.load(open(path, encoding="utf-8"))["on"], "the switch is remembered"
        assert t.due({"a": ("rex", "blocked", "")}, [], root) == [], "nothing to say at the first look"
        said = t.due({"a": ("rex", "blocked", "")}, [], root + 16 * 60)
        assert said == ["Boss, rex has been waiting for 16 minutes."], said
        assert jarvis_talk.KOREAN[said[0]] == "보스, rex가 16분째 기다리고 있습니다."
        assert t.due({"a": ("rex", "blocked", "")}, [], root + 16 * 60 + 1) == [], "nothing changed, nothing to say"
        assert Thought(path).due({"a": ("rex", "blocked", "")}, [], root + 17 * 60) == [], "no repeat after a restart"
        both = {"a": ("rex", "blocked", ""), "b": ("deploy", "blocked", "")}
        assert t.due(both, [], root + 18 * 60) == [], "one remark at a time"
        assert t.due(both, [], root + 18 * 60 + GAP_SECONDS) == [], "and never within the cooldown"
        assert t.due(both, [], root + 18 * 60 + GAP_SECONDS + 16 * 60) == [
            "Boss, deploy has been waiting for 24 minutes."], "the next one waits its turn"
        late = root + 40 * 60
        for why, more in (("muted", {"muted": True}), ("talking", {"mode": "listening"}), ("hush", {"hush": late + 9000}),
                          ("away", {"away": jarvis_talk.AWAY_SECONDS + 1})):
            assert t.due({"c": ("x", "blocked", "")}, [], late, **more) == [], why
        assert t.due({"c": ("x", "blocked", "")}, [], late + 1) == [], "a new wait is young"
        assert t.due({"c": ("x", "blocked", "")}, [], late + 1 + 16 * 60) == [
            "Boss, x has been waiting for 16 minutes."], "and spoken once the rules allow"
        meetings = [{"at": "15:20", "title": "주간 회의"}]
        m = Thought(os.path.join(folder, "meeting.json"))
        m.toggle(True)
        assert m.due({}, meetings, root + 59 * 60, away=0) == [], "not before twenty minutes"
        assert m.due({}, meetings, root + 60 * 60, away=0) == ["Boss, your 15:20 meeting is 20 minutes away."], "twenty minutes ahead"
        assert m.due({}, meetings, root + 71 * 60, away=0) == [], "the last ten minutes belong to the calendar step"
        assert m.due({}, meetings, root + 90 * 60, away=0) == [], "and it is said once"
        assert t.due({"d": ("build", "working", "make")}, [], root + 90 * 60, away=0) == [], "half an hour of work is quiet"
        assert t.due({"d": ("build", "working", "make")}, [], root + 106 * 60, away=0) == [], "a long step is not worth a remark in the day"
        dusk = time.mktime(time.strptime("2026-12-29 23:30", "%Y-%m-%d %H:%M"))
        assert t.due({"d": ("build", "working", "make")}, [], dusk, away=0) == [
            "Boss, it is 23:30. 1 agent still at work."], "late work is worth it"
        assert t.due({"d": ("build", "working", "make")}, [], dusk, away=jarvis_talk.AWAY_SECONDS + 1) == [], "never to an empty chair"
        assert t.due({"e": ("x", "error", "")}, [], dusk + 7200, away=0) == [], "the night only allows the dearest remark"
        assert sorted(os.listdir(folder)) == ["meeting.json", "thought.json"], os.listdir(folder)
        assert t.toggle(False) is False and json.load(open(path, encoding="utf-8"))["on"] is False
        assert t.due({"f": ("y", "blocked", "")}, [], dusk + 20000, away=0) == []
        assert len(t.said) <= 2, "the list of said remarks stays short"
    os.environ.pop("JARVIS_THOUGHTS", None)
    with tempfile.TemporaryDirectory() as folder, unittest.mock.patch.object(jarvis_talk, "seconds_away", lambda: 0):
        path = os.path.join(folder, "thought.json")
        with open(path, "w", encoding="utf-8") as f:
            f.write('{"on": true, "last": "x", "said": {}}')
        assert Thought(path).on, "a damaged number does not stop the start"
        t = Thought(path)
        t.due({"a": ("rex", "blocked", "")}, [], root)
        main_switch(path, False)
        assert t.due({"a": ("rex", "blocked", "")}, [], root + 16 * 60) == [], "switched off from outside, it stays quiet"
        t.due({"a": ("rex", "blocked", "")}, [], root + 17 * 60)
        assert not json.load(open(path, encoding="utf-8"))["on"], "and it does not switch itself back on"
        main_switch(path, True)
        assert t.due({"a": ("rex", "blocked", "")}, [], root + 40 * 60), "switched on from outside, it speaks without a restart"
        os.environ["JARVIS_THOUGHTS"] = "1"
        try:
            main_switch(path, False)
            forced = Thought(path)
            forced.due({"b": ("lab", "blocked", "")}, [], root + 60 * 60)
            assert forced.due({"b": ("lab", "blocked", "")}, [], root + 120 * 60) and not json.load(open(path, encoding="utf-8"))["on"], "the environment does not rewrite the switch"
        finally:
            os.environ.pop("JARVIS_THOUGHTS", None)
    print("ok thought")


if __name__ == "__main__":
    what = sys.argv[1] if len(sys.argv) > 1 else "status"
    if what == "--test":
        test()
    elif what in ("on", "off", "status"):
        if what != "status":
            main_switch(STATE, what == "on")
        t = Thought()
        print("생각 말하기: %s" % ("켬" if t.on else "끔"))
    else:
        sys.exit("jarvis_thought.py [on | off | status | --test]")
