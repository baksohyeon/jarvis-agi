import collections, os, sys, time, types

BIN = os.environ.get("JARVIS_BIN") or os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(__file__))), "bin")
sys.dont_write_bytecode = True
sys.path.insert(0, BIN)
import jarvis_talk as talk

now = [1000.0]
talk.time = types.SimpleNamespace(time=lambda: now[0], strftime=time.strftime, sleep=lambda seconds: None)


def fresh():
    t = talk.Talk(lambda text: None)
    t.light.show, t.order = lambda **what: None, lambda **what: True
    b = t.brain
    b.ask, b.take, b.early, b.question = lambda *a: True, lambda: None, lambda: "", lambda: None
    b.drop = b.dictate = b.interrupt = lambda: None
    b.working = b.alive = lambda: True
    t.world = {"watched": False, "speaking": False, "turn": False, "due": False, "unsure": False, "dictating": False, "company": False}

    def behind(work):
        if work == t.watch:
            t.world["watched"] = True
        elif work == t.dictate:
            t.world["dictating"] = not t.company
        elif work in (b.forget, b.drop):
            t.world["dictating"] = False
    b.forget = lambda: None
    t.behind = behind
    t.mode = "listening"
    return t


def event(kind, **world):
    def act(t):
        t.world.update(world)
        t.event(dict({"event": kind}, **({"over": t.world["speaking"]} if kind == "speech" else {})))
    return act


def heard(text, due, **world):
    def act(t):
        t.world.update(world, turn=False, unsure=False, due=due, speaking=False)
        t.event({"event": "heard", "text": text, "cut": ""})
    return act


def early(t):
    t.brain.early = lambda: "One."
    t.speak_early(t.watches)
    t.brain.early = lambda: ""


def reply(text, more):
    def act(t):
        t.brain.more = more
        t.reply(text)
        t.world["due"] = more
    return act


EVENTS = {
    "speech": (lambda t, w: not w["turn"], event("speech", turn=True, unsure=True)),
    "mine": (lambda t, w: w["unsure"], event("mine", unsure=False)),
    "other": (lambda t, w: w["unsure"], event("other", unsure=False, company=True)),
    "name": (lambda t, w: w["turn"] and not t.pending, heard("자비스", False, company=False)),
    "heard": (lambda t, w: w["turn"], heard("오늘 일정 뭐야", True)),
    "stop": (lambda t, w: w["turn"], heard("그만", False)),
    "stranger": (lambda t, w: w["turn"], event("stranger", turn=False, unsure=False, company=True)),
    "speaking": (lambda t, w: not w["speaking"] and not w["turn"] and t.said_at, event("speaking", speaking=True)),
    "quiet": (lambda t, w: w["speaking"] and not w["turn"], event("quiet", speaking=False)),
    "early": (lambda t, w: w["due"] and w["watched"], early),
    "part": (lambda t, w: w["due"], reply("One.", True)),
    "answer": (lambda t, w: w["due"], reply("Two.", False)),
    "written": (lambda t, w: w["due"], lambda t: t.written(talk.Written.SENT)),
}


def play(order):
    t = fresh()
    for name in order:
        possible, act = EVENTS[name]
        if not possible(t, t.world):
            return None
        act(t)
        now[0] += 1
        if t.mode in ("listening", "standby") and not t.pending:
            t.world["watched"] = False
    return t


def wrong(t):
    if t.pending and t.mode == "listening":
        return "an answer is due but he is shown as listening"
    if t.pending and not t.world["watched"]:
        return "an answer is due but nobody watches"
    if t.world["company"] and t.world["dictating"]:
        return "somebody else is speaking and dictation is on"


def main(longest):
    found, first, tried, orders = collections.Counter(), {}, 0, [()]
    for _ in range(longest):
        longer = []
        for order in (o + (name,) for o in orders for name in EVENTS):
            t = play(order)
            if not t:
                continue
            tried += 1
            longer.append(order)
            fault = wrong(t)
            if fault:
                found[fault] += 1
                first.setdefault(fault, order)
        orders = longer
    print(tried, "orders,", sum(found.values()), "wrong")
    for fault in first:
        print(" ", found[fault], fault, "e.g.", " > ".join(first[fault]))
    return bool(found)


if __name__ == "__main__":
    sys.exit(main(int(sys.argv[1]) if len(sys.argv) > 1 else 8))
