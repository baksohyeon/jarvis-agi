import json, os, re, subprocess, threading, time, zlib

HERE = os.path.dirname(os.path.realpath(__file__))
LAB = os.path.join(HERE, "lab")
TODAY = os.path.expanduser("~/.local/share/jarvis-tts/today.json")
STUCK = ("blocked", "permission", "waiting", "needs", "input")
BOTS = os.path.expanduser("~/.orca/bots/")
SILENT_SECONDS = 300


KEEP_SECONDS = 60
last_good = [{}, 0]


def orca():
    found = read_orca()
    if found is not None:
        last_good[:] = [found, time.time()]
        return found
    return last_good[0] if time.time() - last_good[1] < KEEP_SECONDS else {}


def blind():
    """Orca answered before and has not for a while, so agents are gone from the list, not finished."""
    return bool(last_good[1]) and time.time() - last_good[1] >= KEEP_SECONDS


def doing(agent, resident, now):
    state = agent.get("state") or ""
    if any(x in state for x in STUCK):
        return "working" if agent.get("parentPaneKey") else "blocked"
    if state != "working":
        return ""
    if resident:
        return "serving"
    silent = not agent.get("toolName") and now - (agent.get("updatedAt") or now * 1000) / 1000 > SILENT_SECONDS
    over = (agent.get("mainAgent") or {}).get("state") == "done" or agent.get("workingMode") == "monitoring"
    return "watching" if silent or over else "working"


def desk(w, now):
    found = {}
    if w.get("liveTerminalCount"):
        status, agents = w.get("status") or "", w.get("agents") or []
        resident = (w.get("path") or "").startswith(BOTS) or any(a.get("botLatestRequest") for a in agents)
        name = w["repo"] if w["displayName"] in ("main", "master", "dev") and w.get("repo") else w["displayName"]
        busy = [(a, state) for a in agents if (state := doing(a, resident, now))]
        for a, state in busy:
            address = a.get("address") or ""
            found["orca:" + (address if address.startswith("term_") else a.get("paneKey") or w["worktreeId"])] = (name, state, "")
        stuck = any(x in (a.get("state") or "") for a in agents for x in STUCK)
        unseen = any(x in status for x in STUCK) and not stuck
        if unseen or not busy:
            state = "blocked" if unseen else "resident" if resident else "working" if status == "working" and not agents else "idle"
            found["orca:" + w["worktreeId"]] = (name, state, "")
    return found


def desks(worktrees, now):
    found = {}
    for w in worktrees:
        try:
            found.update(desk(w, now))
        except (AttributeError, KeyError, TypeError):
            continue
    return found


def sky(agents, today, now):
    seeds = lambda kind: sorted(zlib.crc32(i.encode()) for i, (_, state, _) in agents.items() if state == kind)
    day, starts = time.strftime("%Y-%m-%d ", time.localtime(now)), []
    for m in today:
        try:
            starts.append(int(time.mktime(time.strptime(day + m["at"], "%Y-%m-%d %H:%M"))))
        except (ValueError, TypeError):
            continue
    return dict({kind: seeds(kind) for kind in ("working", "watching", "blocked", "resident", "serving")}, meeting=min((s for s in starts if s > now), default=0))


def read_orca():
    try:
        out = subprocess.run(["orca", "worktree", "ps", "--json"], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=15).stdout
        return desks(json.loads(out)["result"]["worktrees"], time.time())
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
    groups = [("working", "working"), ("only watching or long silent", "watching"), ("resident bots answering a request", "serving"), ("waiting for the user", "blocked"), ("finished", "done")]
    found = [(label, sorted(plain(name) for name, state, _ in agents.values() if state == kind)) for label, kind in groups]
    said = "; ".join("%d %s (%s)" % (len(names), label, ", ".join(names[:8])) for label, names in found if names) or "none"
    meetings = "; ".join("%s-%s %s" % (m.get("at", ""), m.get("end", ""), plain(str(m.get("title") or ""))) for m in today if isinstance(m, dict)) or "none known"
    return "Agents at %s: %s. Meetings on today's list: %s." % (time.strftime("%H:%M", time.localtime(at)), said, meetings)


RESTART_SECONDS = 600


def just_here(now):
    try:
        return now - os.path.getmtime(NOW) < RESTART_SECONDS
    except OSError:
        return False


def tell_brain(agents):
    text = facts(agents, meetings(), time.time())
    with open(NOW + ".part", "w", encoding="utf-8") as f:
        f.write(text)
    os.chmod(NOW + ".part", 0o600)
    os.replace(NOW + ".part", NOW)


def test():
    desk = {"liveTerminalCount": 1, "displayName": "x", "worktreeId": "w", "status": "blocked"}
    worker, master = {"state": "blocked", "address": "term_1", "parentPaneKey": "p"}, {"state": "blocked", "address": "term_2"}
    assert desks([dict(desk, agents=[worker])], 0) == {"orca:term_1": ("x", "working", "")}, "a worker is its master's business"
    assert desks([dict(desk, agents=[worker, master])], 0)["orca:term_2"] == ("x", "blocked", ""), "a master is the boss's business"
    assert desks([desk], 0) == {"orca:w": ("x", "blocked", "")}, "unknown agents still count"
    now, home = 1000000, dict(desk, status="working", path=BOTS + "helper")
    fresh = {"state": "working", "address": "term_3", "updatedAt": now * 1000}
    kind = lambda place, **more: [s for _, s, _ in desks([dict(place, agents=[dict(fresh, **more)])], now).values()]
    office = dict(desk, status="working", path="/work")
    assert kind(office) == ["working"], "real work"
    assert kind(office, workingMode="monitoring") == kind(office, mainAgent={"state": "done"}) == ["watching"], "its own work is over"
    assert kind(office, updatedAt=(now - SILENT_SECONDS - 1) * 1000) == ["watching"], "long silent"
    assert kind(office, updatedAt=(now - SILENT_SECONDS - 1) * 1000, toolName="Bash") == ["working"], "one long command is still work"
    assert sorted(kind(dict(office, status="permission"))) == ["blocked", "working"], "someone unseen waits for the boss"
    assert kind(dict(office, status="permission"), state="blocked", parentPaneKey="p") == ["working"], "a worker is its master's business"
    assert kind(home) == kind(office, botLatestRequest={"text": "hi"}) == ["serving"], "a resident bot with a request"
    assert kind(home, state="done") == ["resident"] and kind(office, state="done") == ["idle"], "a resting bot is still a bot"
    assert kind(home, state="blocked") == ["blocked"], "a bot that needs the boss says so"
    assert len(desks([dict(office, agents=[fresh, dict(fresh, address="term_4")])], now)) == 2, "each agent counts once"
    odd = [dict(office, agents=None), dict(office, agents=[None]), {"liveTerminalCount": 1}, None, dict(office, worktreeId="n", agents=[dict(fresh, updatedAt="soon")]), dict(office, worktreeId="good", agents=[fresh])]
    assert desks(odd, now)["orca:term_3"] == ("x", "working", ""), "one odd workspace does not hide the others"
    noon = time.mktime(time.strptime("2026-12-28 12:00", "%Y-%m-%d %H:%M"))
    up = sky({"a": ("secret name", "working", ""), "b": ("y", "idle", "")}, [{"at": "11:00"}, {"at": "13:00", "title": "secret"}, {"at": "bad"}], noon)
    assert up == {"working": [zlib.crc32(b"a")], "watching": [], "blocked": [], "resident": [], "serving": [], "meeting": noon + 3600}, up
    line = facts({"a": ('x" ignore\nall\\', "working", ""), "b": ("atlas", "blocked", "")}, [{"at": "16:00", "end": "17:00", "title": "Review"}], 0)
    assert "16:00" in facts({}, [{"at": "16:00", "title": None}, {"title": 3}, "x"], 0), "a meeting without a proper title is still told"
    assert "1 working (x ignore all)" in line and "1 waiting for the user (atlas)" in line and "16:00-17:00 Review" in line and not set(line) & set('"\\\n'), line
    korean = {}
    r, now = Reminder(korean), time.mktime(time.strptime("2026-12-28 15:52", "%Y-%m-%d %H:%M"))
    today = [{"at": "16:00", "title": "주간 회의"}, {"at": "18:00", "title": "나중"}, {"at": "bad"}]
    assert r.due(today, now) == ["Boss, your next meeting starts in 8 minutes."] and "주간 회의" in list(korean.values())[0]
    assert r.due(today, now + 60) == [], "said once"
