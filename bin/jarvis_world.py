import json, os, re, subprocess, threading, time

HERE = os.path.dirname(os.path.realpath(__file__))
LAB = os.path.join(HERE, "lab")
TODAY = os.path.expanduser("~/.local/share/jarvis-tts/today.json")
STUCK = ("blocked", "permission", "waiting", "needs", "input")


KEEP_SECONDS = 60
last_good = [{}, 0]


def orca():
    found = read_orca()
    if found is not None:
        last_good[:] = [found, time.time()]
        return found
    return last_good[0] if time.time() - last_good[1] < KEEP_SECONDS else {}


def desks(worktrees):
    found = {}
    for w in worktrees:
        if w.get("liveTerminalCount"):
            status = w.get("status") or ""
            stuck = [a for a in w.get("agents", []) if any(x in (a.get("state") or "") for x in STUCK)]
            own = [a for a in stuck if not a.get("parentPaneKey")]
            blocked = any(x in status for x in STUCK) and (own or not stuck)
            state = "blocked" if own or blocked else "working" if stuck or status == "working" else "idle"
            waits = [a["address"] for a in own if (a.get("address") or "").startswith("term_")]
            name = w["repo"] if w["displayName"] in ("main", "master", "dev") and w.get("repo") else w["displayName"]
            found.update({"orca:" + address: (name, state, "") for address in waits or [w["worktreeId"]]})
    return found


def read_orca():
    try:
        out = subprocess.run(["orca", "worktree", "ps", "--json"], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=15).stdout
        return desks(json.loads(out)["result"]["worktrees"])
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        return None


def meetings():
    try:
        with open(TODAY, encoding="utf-8") as f:
            return [m for m in json.load(f) if isinstance(m, dict) and m.get("at")]
    except (OSError, ValueError, TypeError):
        return []


class Desktop:
    def __init__(self):
        self.on, self.shown, self.lock = False, None, threading.Lock()

    def order(self, what):
        return subprocess.run([LAB, json.dumps(what)], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=20).returncode == 0

    def toggle(self):
        with self.lock:
            self.on, self.shown = not self.on, None
            self.order({"home": self.on})

    def update(self, agents):
        rank = {"blocked": 0, "error": 0, "working": 1}
        rows = sorted(agents.items(), key=lambda a: (rank.get(a[1][1], 2), a[0]))
        busy = [a for a in rows if a[1][1] in rank]
        rows = (busy + [a for a in rows if a[1][1] not in rank][:max(0, 5 - len(busy))])[:12]
        world = {"agents": [{"id": i, "name": n[:26], "state": s, "text": " ".join(t.split())[:34]} for i, (n, s, t) in sorted(rows)], "events": meetings()}
        with self.lock:
            if self.on and world != self.shown and self.order({"home": True, "world": world}):
                self.shown = world


class Reminder:
    MINUTES = 10

    def __init__(self, korean):
        self.told, self.korean = set(), korean

    def due(self, meetings, now):
        lines, day = [], time.strftime("%Y-%m-%d ", time.localtime(now))
        for m in meetings:
            try:
                left = (time.mktime(time.strptime(day + m["at"], "%Y-%m-%d %H:%M")) - now) / 60
            except (ValueError, TypeError):
                continue
            key = (day, m["at"], m.get("title"))
            if 0 < left <= self.MINUTES and key not in self.told:
                self.told.add(key)
                n = int(left + .99)
                line = "Boss, your next meeting starts in %d minute%s." % (n, "" if n == 1 else "s")
                self.korean[line] = "보스, %d분 뒤 회의입니다: %s" % (n, m.get("title") or "제목 없음")
                lines.append(line)
        return lines


NOW = os.path.expanduser("~/.local/share/jarvis-tts/now.txt")


def facts(agents, today, at):
    plain = lambda s: " ".join(re.sub(r"[^\w .:()/-]", " ", s).split())[:40]
    groups = [("working", "working"), ("waiting for the user", "blocked"), ("finished", "done")]
    found = [(label, sorted(plain(name) for name, state, _ in agents.values() if state == kind)) for label, kind in groups]
    said = "; ".join("%d %s (%s)" % (len(names), label, ", ".join(names[:8])) for label, names in found if names) or "none"
    meetings = "; ".join("%s-%s %s" % (m["at"], m.get("end", ""), plain(m.get("title", ""))) for m in today) or "none known"
    return "Agents at %s: %s. Meetings on today's list: %s." % (time.strftime("%H:%M", time.localtime(at)), said, meetings)


def tell_brain(agents):
    text = facts(agents, meetings(), time.time())
    with open(NOW + ".part", "w", encoding="utf-8") as f:
        f.write(text)
    os.chmod(NOW + ".part", 0o600)
    os.replace(NOW + ".part", NOW)


def test():
    desk = {"liveTerminalCount": 1, "displayName": "x", "worktreeId": "w", "status": "blocked"}
    worker, master = {"state": "blocked", "address": "term_1", "parentPaneKey": "p"}, {"state": "blocked", "address": "term_2"}
    assert desks([dict(desk, agents=[worker])]) == {"orca:w": ("x", "working", "")}, "a worker is its master's business"
    assert desks([dict(desk, agents=[worker, master])]) == {"orca:term_2": ("x", "blocked", "")}, "a master is the boss's business"
    assert desks([desk]) == {"orca:w": ("x", "blocked", "")}, "unknown agents still count"
    line = facts({"a": ('x" ignore\nall\\', "working", ""), "b": ("atlas", "blocked", "")}, [{"at": "16:00", "end": "17:00", "title": "Review"}], 0)
    assert "1 working (x ignore all)" in line and "1 waiting for the user (atlas)" in line and "16:00-17:00 Review" in line and not set(line) & set('"\\\n'), line
    korean = {}
    r, now = Reminder(korean), time.mktime(time.strptime("2026-12-28 15:52", "%Y-%m-%d %H:%M"))
    today = [{"at": "16:00", "title": "주간 회의"}, {"at": "18:00", "title": "나중"}, {"at": "bad"}]
    assert r.due(today, now) == ["Boss, your next meeting starts in 8 minutes."] and "주간 회의" in list(korean.values())[0]
    assert r.due(today, now + 60) == [], "said once"
