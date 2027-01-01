import hashlib, json, os, re, shutil, subprocess, sys, tarfile, tempfile, unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "bin"))
import jarvis_seal
import manifest

SIGNIN = '#!/bin/sh\n[ -e "$HOME/refuse" ] && exit 1\nprintf "{}" > "$NOBODY_HOME/auth.json"\n'


class Choosing(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp()
        self.bin = os.path.join(self.home, "tools")
        os.mkdir(self.bin)
        for name, text in (("node", "#!/bin/sh\n"), ("signin", SIGNIN)):
            path = os.path.join(self.bin, name)
            with open(path, "w") as f:
                f.write(text)
            os.chmod(path, 0o755)
        source = os.path.join(self.home, "package")
        os.mkdir(source)
        with open(source + "/x.js", "w") as f:
            f.write("x")
        self.archive = os.path.join(self.home, "a.tgz")
        with tarfile.open(self.archive, "w:gz") as tar:
            tar.add(source, "package")
        self.pins = os.path.join(self.home, "manifest.json")
        self.pin(manifest.digest(self.archive))
        self.brains = os.path.join(self.home, "brains.json")
        with open(self.brains, "w") as f:
            json.dump({"nobody": {"company": "Nobody", "account": "Nobody", "size": "1MB", "packages": [{"name": "a", "into": "a", "strip": 1}], "signin": [self.bin + "/signin"], "seat": {
                "company": "Nobody", "command": ["{node}", "{program}/a/x.js"], "program": "{program}", "login": "{login}/auth.json",
                "settings": "NOBODY_HOME", "hosts": ["example.com"]}}}, f)
        self.data = os.path.join(self.home, ".local/share/jarvis-tts")

    def pin(self, sha256):
        with open(self.pins, "w") as f:
            json.dump({"files": {"a": {"url": "file://" + self.archive, "sha256": sha256}}}, f)

    def tearDown(self):
        shutil.rmtree(self.home)

    def brain(self, *given):
        env = {"HOME": self.home, "PATH": self.bin + ":/usr/bin:/bin", "JARVIS_BRAINS": self.brains, "JARVIS_MANIFEST": self.pins}
        return subprocess.run(["/usr/bin/python3", os.path.join(ROOT, "bin", "brain"), *given], env=env, capture_output=True, text=True, stdin=subprocess.DEVNULL)

    def seat(self):
        with open(self.data + "/brain.json", encoding="utf-8") as f:
            return json.load(f)

    def test_choosing_installs_signs_in_and_writes_a_seat(self):
        done = self.brain("nobody")
        self.assertEqual(done.returncode, 0, done.stderr)
        program, login = self.data + "/brains/nobody", self.data + "/logins/nobody"
        seat = self.seat()
        self.assertEqual((seat["program"], seat["login"]), (program, login + "/auth.json"))
        self.assertEqual(seat["command"], [os.path.realpath(self.bin + "/node"), program + "/a/x.js"])
        self.assertEqual(os.stat(login).st_mode & 0o777, 0o700)
        self.assertEqual(os.stat(login + "/auth.json").st_mode & 0o777, 0o600)
        self.assertTrue(os.path.isfile(program + "/a/x.js"))
        self.assertEqual(sorted(os.listdir(program)), ["a", "installed.json"])
        self.assertEqual(self.brain("--check").returncode, 0)

    def test_doing_it_again_neither_installs_nor_asks_to_sign_in(self):
        self.brain("nobody")
        os.remove(self.archive)
        open(self.home + "/refuse", "w").close()
        self.assertEqual(self.brain("nobody").returncode, 0)

    def test_a_download_that_differs_from_the_manifest_is_not_unpacked(self):
        self.pin("0" * 64)
        done = self.brain("nobody")
        self.assertNotEqual(done.returncode, 0)
        self.assertIn("manifest.json", done.stderr)
        self.assertFalse(os.path.exists(self.data + "/brains/nobody/a"))
        self.assertFalse(os.path.exists(self.data + "/brain.json"))

    def test_without_a_sign_in_the_brain_is_not_chosen(self):
        open(self.home + "/refuse", "w").close()
        done = self.brain("nobody")
        self.assertNotEqual(done.returncode, 0)
        self.assertIn("로그인", done.stderr)
        self.assertFalse(os.path.exists(self.data + "/brain.json"))

    def test_notes_are_shared_only_when_asked_for_and_the_choice_is_said(self):
        done = self.brain("nobody")
        self.assertIs(self.seat()["personal"], False)
        self.assertIn("보내지 않습니다", done.stdout)
        done = self.brain("nobody", "--share-notes")
        self.assertIs(self.seat()["personal"], True)
        self.assertRegex(done.stdout, "메모.*회의.*심부름.*보냅니다")

    def test_the_need_for_an_account_without_connectors_is_said_before_the_sign_in(self):
        with open(self.home + "/tools/signin", "w") as f:
            f.write(SIGNIN.replace("printf", "echo BROWSER\nprintf"))
        said = self.brain("nobody").stdout
        self.assertIn("연결된 앱이 없는", said)
        self.assertLess(said.index("연결된 앱이 없는"), said.index("BROWSER"))

    def test_picking_again_lifts_a_stop(self):
        os.makedirs(self.data)
        with open(self.data + "/brain.stopped", "w") as f:
            f.write("mail: send")
        self.brain("nobody")
        self.assertFalse(os.path.exists(self.data + "/brain.stopped"))
        with open(self.data + "/brain.stopped", "w") as f:
            f.write("mail: send")
        done = self.brain("--check")
        self.assertEqual((done.returncode, "mail: send" in done.stdout), (1, True))

    def test_going_back_keeps_the_sign_in(self):
        self.brain("nobody")
        self.assertEqual(self.brain("claude").returncode, 0)
        self.assertFalse(os.path.exists(self.data + "/brain.json"))
        self.assertTrue(os.path.exists(self.data + "/logins/nobody/auth.json"))

    def test_the_direct_brain_needs_a_trusted_folder(self):
        for name in ("tmux", "claude"):
            os.symlink(self.bin + "/node", os.path.join(self.bin, name))
        done = self.brain("--check")
        self.assertEqual((done.returncode, "신뢰" in done.stdout), (1, True))
        with open(self.home + "/.claude.json", "w") as f:
            json.dump({"oauthAccount": {"a": 1}, "projects": {os.path.realpath(ROOT): {"hasTrustDialogAccepted": True}}}, f)
        self.assertEqual(self.brain("--check").returncode, 0)

    def test_an_unknown_brain_lists_the_known_ones(self):
        done = self.brain("someone")
        self.assertNotEqual(done.returncode, 0)
        self.assertIn("claude, nobody", done.stderr)

    def test_the_check_tells_what_is_missing(self):
        self.brain("nobody")
        os.remove(self.data + "/logins/nobody/auth.json")
        done = self.brain("--check")
        self.assertEqual(done.returncode, 1)
        self.assertIn("로그인", done.stdout)


class Shipped(unittest.TestCase):
    def test_every_shipped_brain_makes_a_valid_seat(self):
        with open(os.path.join(ROOT, "brains.json"), encoding="utf-8") as f:
            brains = json.load(f)
        for name, brain in brains.items():
            with self.subTest(name):
                words = {"{node}": "/usr/bin/true", "{program}": "/usr/local/brain", "{login}": os.path.join(jarvis_seal.LOGINS, name)}
                text = json.dumps(brain["seat"])
                for word, given in words.items():
                    text = text.replace(word, given)
                self.assertNotIn("{node}", text)
                self.assertTrue(jarvis_seal.Seat.read(json.loads(text)).hosts)
                self.assertTrue(brain["seat"]["proof"]["shows"], "a shipped brain proves that its connectors are off")
                for package in brain["packages"]:
                    self.assertEqual(manifest.read()["files"][package["name"]]["group"], "brain")


class Downloads(unittest.TestCase):
    def test_every_download_names_a_fixed_version_and_its_sha256(self):
        pins = manifest.read()
        entries = list(pins["files"].values()) + [dict(f, license=m["license"]) for m in pins["models"].values() for f in m["files"]]
        for entry in entries:
            with self.subTest(entry["url"]):
                self.assertRegex(entry["url"], r"^https://")
                self.assertRegex(entry["sha256"], r"^[0-9a-f]{64}$")
                self.assertGreater(entry["size"], 0)
                self.assertTrue(entry["license"])
                self.assertNotRegex(entry["url"], r"/(main|master|latest)/")
                self.assertRegex(entry["url"], r"[0-9a-f]{40}|[-/]v?\d+\.\d+\.\d+|/releases/download/")
        for name, model in pins["models"].items():
            self.assertRegex(model["revision"], r"^[0-9a-f]{40}$")
            self.assertTrue(all("/%s/resolve/%s/" % (name, model["revision"]) in f["url"] for f in model["files"]))
        for path in pins["python"].values():
            with open(os.path.join(ROOT, path), encoding="utf-8") as f:
                self.assertIn("--hash=sha256:", f.read())

    def test_no_download_is_written_outside_the_manifest(self):
        for name in sorted(os.listdir(os.path.join(ROOT, "bin"))) + ["../brains.json"]:
            path = os.path.join(ROOT, "bin", name)
            if os.path.isfile(path):
                with open(path, encoding="utf-8", errors="ignore") as f:
                    text = f.read()
                with self.subTest(name):
                    self.assertEqual(re.findall(r"https?://(?!127\.0\.0\.1|localhost|%s|www\.apple\.com/DTDs)[^\s\"']+", text), [], "put the download in manifest.json")
                    self.assertNotRegex(text, r"npm (install|ci)|\bnpx |uv pip install(?!.*--require-hashes)")

    def test_every_model_the_code_names_is_in_the_manifest(self):
        for name in ("converse", "voice", "jarvis_spare.py"):
            with open(os.path.join(ROOT, "bin", name), encoding="utf-8") as f:
                for repo in re.findall(r"(?:mlx-community|meta-models)(?:/|--)([A-Za-z0-9._-]+)", f.read()):
                    with self.subTest(repo):
                        self.assertTrue(any(k.endswith("/" + repo) for k in manifest.read()["models"]))


if __name__ == "__main__":
    unittest.main()
