"""How long after speaking the words reach the screen, with the real speech models on this Mac.

Not part of test/run: it needs the models and takes about a minute. It plays synthesized Korean into the
engine at the speed of speech, with a voice check that never matches, and fails over the limits below.
Run: ~/.local/share/jarvis-tts/bin/python test/caption_latency.py
"""
import importlib.machinery, importlib.util, os, subprocess, sys, tempfile, threading, time, types, wave

FIRST, GAP, HEARD = 3.0, 3.0, 3.0    # seconds: first words after speech begins, between captions, final text after speech ends
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SAID = "지금 내가 말을 하고 있는데 자막이 바로바로 떠야 해. 길게 말해도 늦어지면 안 되고, 말이 끝나면 곧바로 알아들어야 해."


def main():
    sys.path.insert(0, REPO + "/bin")
    sys.dont_write_bytecode = True
    loader = importlib.machinery.SourceFileLoader("converse", REPO + "/bin/converse")
    converse = importlib.util.module_from_spec(importlib.util.spec_from_loader("converse", loader))
    loader.exec_module(converse)
    converse.keep = lambda *a, **k: False
    with tempfile.TemporaryDirectory() as folder:
        subprocess.run(["say", "-v", "Yuna", "-o", folder + "/said.wav", "--data-format=LEI16@16000", SAID], check=True)
        with wave.open(folder + "/said.wav") as f:
            speech = f.readframes(f.getnframes())
        lead, began, events, ready = 1.0, [0.0], [], threading.Event()
        sound = bytes(int(32000 * lead)) + speech + bytes(32000 * 5)

        def emit(event, **more):
            if event == "ready":
                ready.set()
            elif event in ("words", "heard", "stranger", "ignored"):
                events.append((time.time() - began[0] - lead, event))

        def read(size, at=[0]):
            if not at[0]:
                began[0] = time.time()
            piece, at[0] = sound[at[0]:at[0] + size], at[0] + size
            time.sleep(max(0, began[0] + at[0] / 32000 - time.time()))
            return piece

        class Owner(converse.Owner):
            def is_speaking(self, heard):
                self.seconds = len(heard) / 16000
                return len(heard) == len(final[0]) if final else False

        # The last pass is recognised as the owner's, every check before it as someone else's.
        final = []
        converse.Owner = Owner
        talk = converse.Conversation(folder)
        talk.resting, talk.order = False, lambda line: None
        put = talk.sounds.put

        def keep_final(item):
            if item[2]:
                final.append(item[0] if item[0] is not None else last[0])
            else:
                last[:] = [item[0]]
            put(item)
        last = [b""]
        talk.sounds.put = keep_final
        converse.emit = emit
        threading.Thread(target=talk.listener, daemon=True).start()
        assert ready.wait(180), "the speech model did not load"
        talk.frames(types.SimpleNamespace(read=read))
        time.sleep(3)
        length = len(speech) / 32000
    words = [at for at, event in events if event == "words" and at <= length + 1]
    done = [at - length for at, event in events if event != "words"]
    assert words, "no words were captioned: %r" % events
    gap = max([b - a for a, b in zip(words, words[1:])], default=0)
    found = {"first": (words[0], FIRST), "gap": (gap, GAP), "heard": (done[0] if done else 99, HEARD)}
    print("%.1fs of speech, %d captions; " % (length, len(words)) + ", ".join("%s %.2fs (limit %.1f)" % (k, *v) for k, v in found.items()))
    sys.stdout.flush()
    os._exit(0 if all(value <= limit for value, limit in found.values()) else 1)


main()
