#!/usr/bin/env python3
"""Draws the hologram into a PNG without showing a window or taking focus.

  test/render_ui.py SCENE.json OUT.png      keys: mode level text ko card approve hover bright barUp barHidden tight muted micMuted ptt orbHover background
  test/render_ui.py --press                 clicks the buttons off screen and checks what opens and closes
  test/render_ui.py --card                  checks how card text is split into titles, rows, turns and code
  test/render_ui.py --check [FOLDER]        renders sample scenes and checks them, keeping the PNGs in FOLDER
"""
import hashlib, json, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.realpath(__file__))
SOURCE = os.path.join(os.path.dirname(HERE), "bin", "hologram.swift")
CUT = "\nplace()\n"


def build(tail="offscreen.swift"):
    with open(SOURCE, encoding="utf-8") as f:
        app = f.read()
    with open(os.path.join(HERE, tail), encoding="utf-8") as f:
        code = f.read()
    if app.count(CUT) != 1:
        raise SystemExit("render_ui: the place where the app starts showing itself has moved")
    source = "import CryptoKit\n" + app.split(CUT)[0] + "\n" + code
    folder = os.path.join(tempfile.gettempdir(), "jarvis-offscreen-" + hashlib.sha256(source.encode()).hexdigest()[:16])
    binary = os.path.join(folder, "offscreen")
    if not os.path.exists(binary):
        os.makedirs(folder, exist_ok=True)
        with open(binary + ".swift", "w", encoding="utf-8") as f:
            f.write(source)
        subprocess.run(["xcrun", "swiftc", "-suppress-warnings", "-o", binary + ".new", binary + ".swift"], check=True)
        os.replace(binary + ".new", binary)
    return binary


def render(scene, out, binary=None):
    with tempfile.NamedTemporaryFile("w", suffix=".json") as f:
        json.dump(scene, f)
        f.flush()
        done = subprocess.run([binary or build(), f.name, out], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=60)
    if done.returncode:
        raise RuntimeError(done.stderr)
    return json.loads(done.stdout.splitlines()[-1])


def check(folder):
    os.makedirs(folder, exist_ok=True)
    binary = build()
    scenes = {
        "standby": {},
        "again": {},
        "bright": {"bright": True},
        "hover": {"hover": "마이크"},
        "hidden": {"barHidden": True},
        "card": {"mode": "speaking", "level": 0.5, "text": "오늘 일정입니다.", "card": "# 오늘\n- 10시 회의\n- 15시 검토"},
        "approve": {"approve": "자비스\n\n요청 1 · Bash\ngit push --force origin main"},
    }
    seen = {}
    for name, scene in scenes.items():
        out = os.path.join(folder, name + ".png")
        report = render(scene, out, binary)
        assert (report["windowsOnScreen"], report["visible"], report["active"]) == (0, False, False), (name, report)
        seen[name] = report["panels"]
        print(name, os.path.getsize(out), "bytes", json.dumps(report))
    assert seen["standby"] == seen["again"], "the same scene must draw the same panels"
    assert len(set(seen.values())) == len(seen) - 1, "different scenes must draw different panels"
    print("OK", folder)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--check"]:
        check(sys.argv[2] if sys.argv[2:] else tempfile.mkdtemp(prefix="jarvis-ui-"))
    elif sys.argv[1:] in (["--press"], ["--card"]):
        sys.exit(subprocess.run([build(sys.argv[1][2:] + ".swift")], stdin=subprocess.DEVNULL, timeout=60).returncode)
    elif len(sys.argv) == 3:
        with open(sys.argv[1], encoding="utf-8") as f:
            print(json.dumps(render(json.load(f), sys.argv[2])))
    else:
        raise SystemExit(__doc__)
