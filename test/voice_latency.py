"""Voice latency, measured offline through the real engine code (bin/converse) and the real models.

Korean speech is synthesized to a file (`say -o`) and fed to the engine at the speed of speech. No sound device
is opened and nothing is played: the sound program (duplex) is replaced by a recorder that notes when each order
would have been given. Nothing is written under ~/.local/share/jarvis-tts. Not part of test/run.

    ~/.local/share/jarvis-tts/bin/python test/voice_latency.py                 # all stages
    ... test/voice_latency.py --only stt --repeat 3 --json /path/out.json
    ... test/voice_latency.py --only stt --wav take1.wav take2.wav             # real recordings, 16 kHz mono 16-bit
    ... test/voice_latency.py --check                                          # exit 1 over a limit

Not measured here: microphone and speaker buffers, echo cancelling, the hologram's drawing, and the brain
(for that, --laps summarises the live ~/.local/share/jarvis-tts/latency.jsonl, read only).
"""
import argparse, hashlib, importlib.machinery, importlib.util, json, os, statistics, subprocess, sys, tempfile
import threading, time, wave

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RATE = 16000
# Proposed limits in seconds, judged on the worst run. Sources and reasons: reports/voice-harness-2027-01-02.md
LIMITS = {"first_partial": 1.0, "partial_gap": 1.0, "partial_lag": 1.0, "final_after_speech": 1.0,
          "reply_to_audio": 1.0, "audio_subtitle_gap": 0.1, "barge_in_stop": 0.5, "voice_stall": 0.05}

# No full stops inside, so that one utterance stays one turn.
CLAUSES = ["지금 내가 말을 하고 있는데", "화면에 자막이 바로바로 떠야 하고", "말이 길어져도 늦어지면 안 되고",
           "오늘 오후에 회의가 두 개 잡혀 있는데", "첫 번째 회의 자료는 아직 덜 만들었고", "두 번째 회의는 시간을 옮길 수 있는지 물어봐야 하고",
           "그리고 저녁에는 친구를 만나기로 했으니까", "여섯 시 전에는 작업을 마무리해야 해서", "남은 일을 순서대로 정리해 주면 좋겠고",
           "급한 메일이 왔는지도 같이 확인해 주고", "내일 아침에 비가 온다고 하면", "우산을 챙기라고 알려 주면서",
           "이번 주에 밀린 일들도 한 번 훑어보고"]
UTTERANCES = {"short": "오늘 일정 알려줘", "medium": " ".join(CLAUSES[:3]) + " 말이 끝나면 곧바로 알아들어야 해",
              "long": " ".join(CLAUSES[:8]) + " 전부 정리해 줘", "xlong": " ".join(CLAUSES) + " 전부 정리해 줘"}
REPLIES = {"short": "Right away, boss.",
           "medium": "You have two meetings this afternoon, and the first one still needs its slides.",
           "long": "I looked through the calendar and the inbox, and there are three things that want your attention before six this evening, beginning with the slides for the first meeting."}


def load_engine():
    sys.path.insert(0, REPO + "/bin")
    sys.dont_write_bytecode = True
    loader = importlib.machinery.SourceFileLoader("converse", REPO + "/bin/converse")
    converse = importlib.util.module_from_spec(importlib.util.spec_from_loader("converse", loader))
    loader.exec_module(converse)
    converse.keep = lambda *a, **k: False    # never keeps sound

    class Owner(converse.Owner):
        """The voice check costs what it costs; a synthesized voice is then taken for the owner's."""
        def is_speaking(self, sound):
            super().is_speaking(sound)
            self.seconds = len(sound) / RATE
            return True
    converse.Owner = Owner
    return converse


def trim(pcm, longest_pause=.2):
    """Cut leading and trailing silence and shorten inner pauses, so speech onset and end are known exactly."""
    import numpy as np
    sound = np.frombuffer(pcm, np.int16)
    step = RATE // 100
    blocks = [sound[i:i + step] for i in range(0, len(sound), step)]
    loud = [int(np.abs(b.astype(np.int32)).max()) > 500 for b in blocks]
    first, last = loud.index(True), len(loud) - 1 - loud[::-1].index(True)
    kept, quiet = [], 0
    for block, voiced in zip(blocks[first:last + 1], loud[first:last + 1]):
        quiet = 0 if voiced else quiet + 1
        if quiet <= longest_pause * 100:
            kept.append(block)
    return np.concatenate(kept).tobytes()


def read_wav(path):
    with wave.open(path) as f:
        assert (f.getframerate(), f.getnchannels(), f.getsampwidth()) == (RATE, 1, 2), path + ": 16 kHz mono 16-bit WAV only"
        return trim(f.readframes(f.getnframes()))


def synthesize(text, folder, name):
    path = os.path.join(folder, name + ".wav")
    subprocess.run(["say", "-v", "Yuna", "-o", path, "--data-format=LEI16@16000", text], check=True, stdin=subprocess.DEVNULL)
    return read_wav(path)


class Paced:
    """A microphone that gives the samples no sooner than they would have been spoken."""
    def __init__(self, sound):
        self.sound, self.at, self.began = sound, 0, None

    def read(self, size):
        self.began = self.began or time.time()
        piece, self.at = self.sound[self.at:self.at + size], self.at + size
        time.sleep(max(0, self.began + self.at / (2 * RATE) - time.time()))
        return piece


class Rig:
    """One Conversation with the real listener thread, and every event and order timed."""
    def __init__(self, converse, folder):
        self.converse, self.events, self.orders, self.jobs = converse, [], [], []
        self.ready = threading.Event()
        self.talk = converse.Conversation(folder)
        self.talk.resting = False
        self.talk.order = lambda line: self.orders.append((time.time(), line))
        put = self.talk.sounds.put

        def noted(item):
            if item[0] is not None and item[5] is None:    # words-so-far job: when, and how much sound
                self.jobs.append((time.time(), len(item[0]) / RATE))
            put(item)
        self.talk.sounds.put = noted
        converse.emit = self.emit
        threading.Thread(target=self.talk.listener, daemon=True).start()
        assert self.ready.wait(300), "the speech models did not load"

    def emit(self, event, **more):
        if event == "ready":
            self.ready.set()
        elif event != "level":
            self.events.append((time.time(), event, more))

    def hear(self, speech, lead=1.0, tail=6.0, speaking=""):
        talk = self.talk
        time.sleep(.5)
        while not talk.sounds.empty():
            time.sleep(.2)
        self.events.clear()
        self.orders.clear()
        self.jobs.clear()
        talk.hold, talk.words, talk.guess, talk.captioned = False, "", (0, ""), 0
        talk.todo.clear()
        talk.now = speaking
        if speaking:    # he is in the middle of a long reply
            talk.todo.append(speaking)
            talk.shape, talk.began = [0.0] * 4000, time.time()
        mic = Paced(bytes(int(RATE * lead) * 2) + speech + bytes(int(RATE * tail) * 2))
        talk.frames(mic)
        time.sleep(2)
        talk.now = ""
        talk.todo.clear()
        return mic.began + lead, len(speech) / (2 * RATE)


def measure_utterance(rig, speech):
    onset, length = rig.hear(speech)
    words = [(at - onset, e["text"]) for at, name, e in rig.events if name == "words"]
    heard = [(at - onset, e["text"]) for at, name, e in rig.events if name == "heard"]
    live = [at for at, _ in words if at <= length]
    # Recognition time of each caption: from the moment its sound was handed over to the words coming out.
    lags, pending = [], list(rig.jobs)
    for at, name, _ in rig.events:
        before = [j for j in pending if j[0] <= at]
        if name == "words" and before:
            lags.append({"sound_s": round(before[-1][1], 2), "lag_s": round(at - before[-1][0], 3)})
            pending = [j for j in pending if j[0] > at]
    gaps = [round(b - a, 3) for a, b in zip(live, live[1:])]
    return {"speech_s": round(length, 2), "captions": len(live), "turns": len(heard),
            "first_partial": round(live[0], 3) if live else None,
            "partial_gap": max(gaps) if gaps else None,
            "partial_gap_median": round(statistics.median(gaps), 3) if gaps else None,
            "partial_lag": max((x["lag_s"] for x in lags), default=None),
            "final_after_speech": round(heard[-1][0] - length, 3) if heard else None,
            "caption_stale_at_end": round(length - max(live), 3) if live else None,
            "lags": lags, "final_text": heard[-1][1] if heard else None}


def measure_barge_in(rig, speech):
    onset, _ = rig.hear(speech, speaking="The build is done and everything is ready for you to look at, boss.")
    first = lambda order: next((round(at - onset, 3) for at, line in rig.orders if line == order), None)
    return {"barge_in_stop": first("pause"), "barge_in_drop": first("stop")}


def measure_reply(converse, folder, repeat):
    """Reply text handed to Conversation.say, through the real speaker thread and voice, to the first play order."""
    made, real = [], converse.Voice

    class Voice(real):
        def __init__(self, where):
            super().__init__(where)
            made.append(self)
    converse.Voice = Voice
    events, orders, done = [], [], []
    talk = converse.Conversation(folder)
    talk.refine = lambda *a: None    # would write the owner's phrase cache
    talk.audio = object()

    def order(line):
        orders.append((time.time(), line))
        if line == "end":
            done.append(time.time())
            talk.finished.set()
    talk.order = order
    converse.emit = lambda event, **more: events.append((time.time(), event, more))
    threading.Thread(target=talk.speaker, daemon=True).start()
    until = time.time() + 240
    while not (made and made[0].worker):
        assert time.time() < until, "the voice did not load"
        time.sleep(.2)
    results = []
    for n in range(repeat):
        for name, text in REPLIES.items():
            time.sleep(.5)
            events.clear()
            orders.clear()
            done.clear()
            jobs_before = made[0].count
            began = time.time()
            talk.say(text)
            while not done:
                assert time.time() - began < 90, "no end of speech"
                time.sleep(.01)
            plays = [(at, line[5:]) for at, line in orders if line.startswith("play ")]
            saying = next(at for at, e, _ in events if e == "saying")
            # Had the pieces been played as they arrived: how long the speaker would have waited for the next one.
            ends, stall, total = plays[0][0], 0.0, 0.0
            for at, path in plays:
                with wave.open(path) as f:
                    seconds = f.getnframes() / f.getframerate()
                stall += max(0, at - ends)
                ends, total = max(at, ends) + seconds, total + seconds
            cloned = made[0].count > jobs_before and os.path.basename(plays[0][1]).startswith("voice")
            results.append({"reply": name, "chars": len(text), "run": n, "pieces": len(plays),
                            "reply_to_audio": round(plays[0][0] - began, 3),
                            "audio_subtitle_gap": round(abs(plays[0][0] - saying), 4),
                            "voice_stall": round(stall, 3), "audio_s": round(total, 2),
                            "synthesis_s": round(plays[-1][0] - began, 2), "engine": "cloned" if cloned else "spare"})
    if made[0].worker:
        made[0].worker.terminate()
    return results


def laps():
    path = os.path.expanduser("~/.local/share/jarvis-tts/latency.jsonl")
    with open(path, encoding="utf-8") as f:
        rows = [json.loads(line) for line in f if line.strip()][-200:]
    out = {"turns": len(rows)}
    for key in ("recognise", "deliver", "brain", "voice", "felt"):
        values = sorted(r[key] for r in rows if key in r)
        if values:
            out[key] = {"p50": round(statistics.median(values), 2), "p90": round(values[int(.9 * (len(values) - 1))], 2)}
    return out


def summary(found):
    out = {}
    for key, limit in LIMITS.items():
        values = [r[key] for rows in found.values() if isinstance(rows, list) for r in rows if r.get(key) is not None]
        if values:
            out[key] = {"n": len(values), "median": round(statistics.median(values), 3), "worst": round(max(values), 3),
                        "limit": limit, "ok": max(values) <= limit}
    return out


def identity():
    def sha(path):
        with open(os.path.join(REPO, path), "rb") as f:
            return hashlib.sha1(f.read()).hexdigest()[:10]
    head = subprocess.run(["git", "-C", REPO, "rev-parse", "--short", "HEAD"], capture_output=True, text=True).stdout.strip()
    return {"head": head, "sha1": {p: sha(p) for p in ("bin/converse", "bin/jarvis_talk.py", "bin/voice")},
            "load_1m": round(os.getloadavg()[0], 2), "date": time.strftime("%Y-%m-%d %H:%M")}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--only", choices=("stt", "barge", "tts"), action="append")
    parser.add_argument("--repeat", type=int, default=3)
    parser.add_argument("--lengths", nargs="+", choices=tuple(UTTERANCES), default=list(UTTERANCES))
    parser.add_argument("--wav", nargs="+")
    parser.add_argument("--json")
    parser.add_argument("--laps", action="store_true")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    stages = args.only or ["stt", "barge", "tts"]
    found = {"identity": identity()}
    converse = load_engine()
    with tempfile.TemporaryDirectory() as folder:
        if "stt" in stages or "barge" in stages:
            rig = Rig(converse, folder)
        if "stt" in stages:
            sounds = {os.path.basename(p): read_wav(p) for p in args.wav} if args.wav else {
                name: synthesize(UTTERANCES[name], folder, name) for name in args.lengths}
            found["stt"] = []
            for n in range(args.repeat):
                for name, speech in sounds.items():
                    row = dict(measure_utterance(rig, speech), utterance=name, run=n)
                    found["stt"].append(row)
                    print("stt", json.dumps({k: v for k, v in row.items() if k not in ("lags", "final_text")}), flush=True)
        if "barge" in stages:
            speech = synthesize("잠깐만 그거 말고 다른 걸 먼저 해 줘", folder, "barge")
            found["barge"] = []
            for n in range(args.repeat):
                found["barge"].append(measure_barge_in(rig, speech))
                print("barge", json.dumps(found["barge"][-1]), flush=True)
        if "tts" in stages:
            found["tts"] = measure_reply(converse, folder, args.repeat)
            for row in found["tts"]:
                print("tts", json.dumps(row), flush=True)
        if args.laps:
            found["live_laps"] = laps()
            print("live", json.dumps(found["live_laps"]))
        found["summary"] = summary(found)
        for key, s in found["summary"].items():
            print("%-20s n=%-3d median %-7s worst %-7s limit %-5s %s" % (key, s["n"], s["median"], s["worst"], s["limit"], "ok" if s["ok"] else "OVER"))
        print(json.dumps(found["identity"]))
        if args.json:
            with open(args.json, "w", encoding="utf-8") as f:
                json.dump(found, f, ensure_ascii=False, indent=1)
    sys.stdout.flush()
    os._exit(1 if args.check and not all(s["ok"] for s in found["summary"].values()) else 0)    # model threads do not stop by themselves


if __name__ == "__main__":
    main()
