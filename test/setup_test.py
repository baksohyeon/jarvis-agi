import json, os, re, subprocess, sys, tempfile, unittest

BIN = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "bin")
sys.path.insert(0, BIN)
import jarvis_desk as desk


class SettingUpTheErrands(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.TemporaryDirectory()
        self.addCleanup(self.home.cleanup)
        self.folder = os.path.join(self.home.name, ".local/share/jarvis-tts")
        os.makedirs(self.folder)
        self.store, self.kept = os.path.join(self.folder, "beads"), os.path.join(self.folder, "beads-backup")
        self.env = dict({k: v for k, v in os.environ.items() if k != "BEADS_DIR"}, HOME=self.home.name, **desk.BD_ENV)
        with open(os.path.join(BIN, "setup")) as f:
            text = f.read()
        self.steps = text[text.index("\nSTORE="):text.index("\nok()")] + "\n" + re.search(r"(?m)^die\(\).*$", text)[0]

    def setup(self):
        script = "set -euo pipefail\nHERE=bin\nHOME_TTS=$HOME/.local/share/jarvis-tts\n" + self.steps + "\nerrands_store\nerrands_backup\n"
        return subprocess.run(["/bin/bash", "-c", script], env=self.env, cwd=self.home.name, capture_output=True, text=True)

    def bd(self, *args):
        return subprocess.run(["bd", *args], env=dict(self.env, BEADS_DIR=os.path.join(self.store, ".beads")), cwd=self.home.name, capture_output=True, text=True, check=True).stdout

    def titles(self):
        return [row["title"] for row in json.loads(self.bd("list", "--json"))]

    def test_a_lost_store_comes_back_from_the_backup(self):
        self.assertEqual(self.setup().returncode, 0)
        self.bd("create", "--title", "keep me")
        desk.remember("orca-terminal", "term_1", self.store)
        self.assertTrue(desk.back_up(self.store))
        os.rename(self.store, self.store + ".lost")
        done = self.setup()
        self.assertEqual((done.returncode, self.titles(), desk.memories(self.store)), (0, ["keep me"], {"orca-terminal": "term_1"}), done.stderr)
        self.bd("create", "--title", "after")
        self.assertEqual((self.setup().returncode, sorted(self.titles())), (0, ["after", "keep me"]))
        os.rename(self.store, self.store + ".lost2")
        self.setup()
        self.assertEqual(sorted(self.titles()), ["after", "keep me"], "the restored store is backed up in turn")

    def test_a_backup_is_never_written_over_by_a_store_it_does_not_belong_to(self):
        self.setup()
        self.bd("create", "--title", "keep me")
        self.assertTrue(desk.back_up(self.store))
        os.rename(self.store, self.store + ".lost")
        os.mkdir(self.store)
        subprocess.run(["bd", "init", "--prefix", "errand", "--non-interactive", "--skip-agents", "--skip-hooks"], env=self.env, cwd=self.store, capture_output=True, check=True)
        self.assertEqual(self.setup().returncode, 0)
        aside = [name for name in os.listdir(self.folder) if name.startswith("beads-backup.old-")]
        self.assertEqual((len(aside), self.titles()), (1, []))
        self.bd("backup", "restore", os.path.join(self.folder, aside[0]), "--force")
        self.assertEqual(self.titles(), ["keep me"])

    def test_a_store_or_backup_that_cannot_be_read_is_left_alone(self):
        self.setup()
        self.bd("create", "--title", "keep me")
        self.assertTrue(desk.back_up(self.store))
        data = os.path.join(self.store, ".beads", "embeddeddolt")
        os.rename(data, data + ".gone")
        self.assertEqual((self.setup().returncode, os.path.exists(data)), (1, False), "no empty store is made in its place")
        os.rename(self.store, self.store + ".lost")
        manifest = os.path.join(self.kept, "manifest")
        os.rename(manifest, manifest + ".gone")
        for _ in range(2):
            self.assertEqual((self.setup().returncode, os.path.exists(self.store)), (1, False), "a failed restore leaves no empty store to back up next time")
        os.rename(manifest + ".gone", manifest)
        self.assertEqual((self.setup().returncode, self.titles()), (0, ["keep me"]))

    def test_an_older_errands_file_is_moved_in_once_and_joins_a_restored_store(self):
        old, lines = os.path.join(self.folder, "errands.md"), "# Errands\n- 2026-01-02 | ring the bank | open\n- water the plants"
        with open(old, "w") as f:
            f.write(lines)
        done = self.setup()
        self.assertEqual((done.returncode, sorted(self.titles())), (0, ["ring the bank", "water the plants"]), done.stderr)
        with open(old + ".moved") as f:
            self.assertEqual((f.read(), os.path.exists(old)), (lines, False))
        self.assertEqual((self.setup().returncode, len(self.titles())), (0, 2))
        os.rename(self.store, self.store + ".lost")
        with open(old, "w") as f:
            f.write("- late one\n")
        self.assertEqual((self.setup().returncode, sorted(self.titles())), (0, ["late one", "ring the bank", "water the plants"]))

    def test_an_older_errands_file_waits_while_the_store_cannot_be_read(self):
        self.setup()
        data, old = os.path.join(self.store, ".beads", "embeddeddolt"), os.path.join(self.folder, "errands.md")
        os.rename(data, data + ".gone")
        with open(old, "w") as f:
            f.write("- keep me\n")
        self.assertEqual((self.setup().returncode, os.path.exists(old), os.path.exists(old + ".moved")), (1, True, False))


if __name__ == "__main__":
    unittest.main()
