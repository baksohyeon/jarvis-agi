import calendar, contextlib, importlib.machinery, importlib.util, io, json, os, re, shutil, subprocess, sys, tempfile, threading, time, unittest
from unittest.mock import patch

BIN = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "bin")
sys.path.insert(0, BIN)
import jarvis_desk as desk, jarvis_crew, jarvis_gate, jarvis_seal as seal


class AtTheDesk(unittest.TestCase):
    def setUp(self):
        self.sent, self.rang, self.gate = [], [], jarvis_gate.Gate()
        self.folder = tempfile.TemporaryDirectory(dir="/tmp")
        send = desk.Tool("send", "Send a message.", {"to": "string", "text": "string"}, lambda to, text: self.sent.append((to, text)) or "sent to " + to)
        self.desk = desk.Desk(self.folder.name + "/desk", (send, *desk.tools(self.rang.append)), self.gate)
        self.desk.turn(True)

    def tearDown(self):
        self.desk.close()
        self.folder.cleanup()

    def ask(self, name="send", /, **given):
        said = self.desk.hear(json.dumps({"id": 1, "method": "tools/call", "params": {"name": name, "arguments": given}}))["result"]
        return said["content"][0]["text"], said["isError"]

    def test_nothing_is_sent_before_the_boss_says_yes_and_then_only_once(self):
        self.assertIn("Not done yet", self.ask(to="Kim", text="hi")[0])
        self.ask(to="Kim", text="hi")
        self.assertEqual(self.sent, [])
        shown = self.gate.text()
        self.assertTrue("Kim" in shown and "hi" in shown, "the card shows what will really be sent")
        hands = [threading.Thread(target=self.gate.answer, args=(True, shown)) for _ in range(8)]
        [h.start() for h in hands]
        [h.join() for h in hands]
        self.assertEqual((self.sent, self.gate.outcomes, self.gate.text()), ([("Kim", "hi")], {1: "sent to Kim"}, ""))
        self.assertEqual(self.gate.licences, {}, "no permit is left behind")

    def test_a_no_sends_nothing_and_a_yes_is_not_a_licence_for_more(self):
        self.ask(to="Kim", text="hi")
        self.gate.answer(False, self.gate.text())
        self.assertEqual(self.sent, [])
        self.ask(to="Kim", text="hi")
        self.gate.answer(True, self.gate.text())
        self.ask(to="Kim", text="hi")
        self.assertEqual((len(self.sent), bool(self.gate.text())), (1, True))

    def test_a_call_outside_a_question_is_refused(self):
        self.desk.turn(False)
        self.assertTrue(self.ask("timer", minutes=0.001, what="late")[1] and self.ask(to="Kim", text="late")[1])
        time.sleep(.2)
        self.assertEqual((self.rang, self.gate.text()), ([], ""))

    def test_a_flood_does_not_reach_the_boss(self):
        said = [self.ask(to="Kim", text=str(n)) for n in range(desk.CALLS_IN_A_TURN + 5)]
        self.assertEqual((sum(not failed for _, failed in said), len(self.gate.waiting)), (jarvis_gate.HELD_MOST, jarvis_gate.HELD_MOST))
        self.assertIn("used all its calls", said[-1][0])

    def test_wrong_words_are_refused(self):
        for name, given in (("send", {"to": "Kim"}), ("send", {"to": "Kim", "text": "x", "more": 1}), ("send", {"to": 1, "text": "x"}), ("nothing", {}), ("timer", {"minutes": True, "what": "x"})):
            self.assertTrue(self.ask(name, **given)[1], (name, given))
        for name in ("../x", "/bin/sh", "-n", ""):
            self.assertIn("Not done", self.ask("open_app", name=name)[0])
        for text in ("", "[]", "{", "1", '{"id":1}', '{"id":1,"method":"other"}'):
            self.assertIn("error", self.desk.hear(text), text)

    def test_secrets_on_an_agents_screen_are_masked_and_the_rest_is_kept(self):
        fake = "abcd1234" * 4
        for line in ("Authorization: Bearer " + fake, "GITHUB_TOKEN=gh" + "p_" + fake, "AWS_SECRET_ACCESS_KEY=" + fake,
                     "using s" + "k-proj-" + fake, '"password": "' + fake + '"', "api key: " + fake):
            self.assertNotIn(fake, jarvis_crew.masked(line), line)
            self.assertIn("[redacted]", jarvis_crew.masked(line), line)
        plain = "Used 1200 tokens: 900 in\nPassword:\nAll 61 tests passed in task-list-for-the-new-release-notes"
        self.assertEqual(jarvis_crew.masked(plain), plain)

    def test_only_the_listed_tools_skip_reconfirmation(self):
        self.assertEqual({t.name for t in desk.tools(print) if not t.asks},
                         {"timer", "open_app", "agent_list", "agent_read", "agent_start", "agent_send"})
        self.assertTrue(desk.Tool("new", "", {}, str).asks)

    def test_an_app_planted_by_a_brain_is_not_found(self):
        planted = os.path.join(self.folder.name, "Planted.app")
        os.mkdir(planted)
        self.assertEqual((desk.find_app("Planted"), desk.find_app("calculator")), ("", "/System/Applications/Calculator.app"))

    def test_a_timer_tells_the_boss(self):
        self.assertIn("running", self.ask("timer", minutes=0.001, what="tea")[0])
        time.sleep(.3)
        self.assertEqual(self.rang, ["tea"])


class Errands(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        empty = tempfile.TemporaryDirectory()
        cls.addClassCleanup(empty.cleanup)
        cls.empty = os.path.join(empty.name, "beads")
        os.mkdir(cls.empty)
        env = dict({k: v for k, v in os.environ.items() if k != "BEADS_DIR"}, HOME=empty.name, **desk.BD_ENV)
        subprocess.run(["bd", "init", "--prefix", "t", "--non-interactive", "--skip-agents", "--skip-hooks"], cwd=cls.empty, env=env, capture_output=True, check=True)

    def setUp(self):
        self.home = tempfile.TemporaryDirectory()
        self.store, self.kept = os.path.join(self.home.name, "beads"), os.path.join(self.home.name, "kept")
        shutil.copytree(self.empty, self.store)
        self.env = dict({k: v for k, v in os.environ.items() if k != "BEADS_DIR"}, HOME=self.home.name, **desk.BD_ENV)
        self.bd("backup", "init", self.kept)
        patched = patch.dict(os.environ, HOME=self.home.name)
        patched.start()
        self.addCleanup(self.home.cleanup)
        self.addCleanup(patched.stop)

    def bd(self, *args):
        return subprocess.run(["bd", *args], cwd=self.store, env=self.env, capture_output=True, text=True, check=True).stdout

    def tools(self, company="Two", everything=True):
        return {t.name: t.run for t in desk.errand_tools(company, everything, self.store)}

    def test_every_company_writes_and_reads_and_sees_the_rest_only_when_shared(self):
        one, other, shared = self.tools("One Co", False), self.tools("Two", False), self.tools()
        one["errand_add"]("--call", "ring at nine", "they answered", "")
        number = json.loads(one["errand_list"]())[0]["id"]
        self.assertEqual(json.loads(one["errand_list"]()), [{"id": number, "title": "--call"}])
        self.assertEqual(json.loads(other["errand_list"]()), [])
        for act in ("errand_note", "errand_close", "errand_due", "errand_defer"):
            self.assertRaises(desk.Refused, other[act], number, "x")
        self.assertRaises(desk.Refused, other["errand_resume"], number)
        shared["errand_note"](number, "try again")
        self.assertIn("try again", shared["errand_list"]())
        one["errand_defer"](number, "")
        self.assertEqual(json.loads(other["errand_list"]()), [], "another company does not learn that something waits")
        one["errand_close"](number, "answered")
        self.assertEqual(json.loads(shared["errand_list"]()), [])

    def test_an_errand_put_off_or_blocked_leaves_the_ones_to_do_now_and_stays_in_sight(self):
        mine = self.tools()
        first, second, third = (mine["errand_add"](title, "start", "done", "").split()[2].rstrip(".") for title in ("first", "second", "third"))
        later = time.strftime(desk.WHEN, time.localtime(time.time() + 86400))
        self.assertIn(later, mine["errand_defer"](first, later))
        self.bd("dep", "add", second, third)
        listed = [(row["title"], row.get("not_now")) for row in json.loads(mine["errand_list"]())]
        self.assertEqual((listed[0], sorted(listed[1:])), (("third", None), [("first", "deferred until " + later), ("second", "blocked by another errand")]))
        mine["errand_defer"](third, "")
        self.assertEqual([row.get("not_now") for row in json.loads(mine["errand_list"]())].count(None), 0)
        mine["errand_resume"](first)
        mine["errand_resume"](third)
        mine["errand_close"](third, "seen")
        self.assertEqual([row.get("not_now") for row in json.loads(mine["errand_list"]())], [None, None])
        self.assertRaises(desk.Refused, mine["errand_defer"], first, "2020-01-01 09:00")

    def test_a_deadline_is_kept_to_the_minute_it_was_given_for(self):
        mine, coming = self.tools(), time.strftime(desk.WHEN, time.localtime(time.time() + 5 * 86400))
        self.assertIn("due " + coming, mine["errand_add"]("report", "draft", "sent", coming))
        row = json.loads(mine["errand_list"]())[0]
        self.assertEqual((row["due"], "overdue" in row), (coming, False))
        stored = json.loads(self.bd("list", "--json"))[0]["due_at"]
        self.assertEqual(time.strftime(desk.WHEN, time.localtime(calendar.timegm(time.strptime(stored, "%Y-%m-%dT%H:%M:%SZ")))), coming)
        mine["errand_due"](row["id"], "2020-01-02 09:30")
        self.assertEqual([(r["due"], r["overdue"]) for r in json.loads(mine["errand_list"]())], [("2020-01-02 09:30", True)])
        self.assertIn("no deadline", mine["errand_due"](row["id"], ""))
        self.assertNotIn("due", json.loads(mine["errand_list"]())[0])
        for wrong in ("tomorrow", coming[:10], coming.replace(" ", "T"), coming[11:], "2027-13-04 09:30"):
            self.assertRaises(desk.Refused, mine["errand_due"], row["id"], wrong)
            self.assertRaises(desk.Refused, mine["errand_add"], "x", "y", "z", wrong)
        self.assertEqual(len(json.loads(mine["errand_list"]())), 1, "a refused time keeps nothing")

    def test_the_store_itself_misreads_a_time_without_seconds(self):
        coming = time.strftime(desk.WHEN, time.localtime(time.time() + 5 * 86400))
        row = json.loads(self.bd("create", "--title", "x", "--due", coming, "--json"))
        self.assertNotEqual(desk.instant(row["due_at"]).strftime(desk.WHEN), coming, "bd reads it right now: the strict format may be relaxed")

    def test_every_write_is_backed_up_and_a_failed_backup_is_said(self):
        mine, marker = self.tools(), os.path.join(self.store, desk.BACKUP_FAILED)
        self.assertNotIn("backup", mine["errand_add"]("keep me", "start", "done", ""))
        self.bd("backup", "remove")
        self.assertIn("backup of the errands failed", mine["errand_note"](json.loads(mine["errand_list"]())[0]["id"], "again"))
        self.assertTrue(os.path.exists(marker))
        self.bd("backup", "init", self.kept)
        self.assertTrue(desk.back_up(self.store))
        self.assertFalse(os.path.exists(marker))

    def test_a_started_errand_is_still_one_to_do(self):
        mine = self.tools()
        number = mine["errand_add"]("started", "go on", "done", "").split()[2].rstrip(".")
        self.bd("update", number, "--status", "in_progress")
        row = json.loads(mine["errand_list"]())[0]
        self.assertEqual((row.get("in_progress"), "not_now" in row), (True, False))
        self.bd("update", number, "--defer", "2099-01-01T09:00:00")
        self.assertIn("deferred until 2099", json.loads(mine["errand_list"]())[0]["not_now"])

    def test_a_new_value_replaces_the_old_one_and_reads_back(self):
        mine, wrong = self.tools(), []
        self.assertIn("none yet", desk.recalled(wrong.append, self.store))
        mine["memory_set"]("orca-terminal", "term_old")
        self.assertNotIn("backup", mine["memory_set"]("orca-terminal", "--term new\n한글"))
        self.assertEqual(json.loads(mine["memory_list"]()), {"orca-terminal": "--term new 한글"})
        said = desk.recalled(wrong.append, self.store)
        self.assertTrue(said.endswith("- orca-terminal: --term new 한글\n") and "term_old" not in said, said)
        for key, text in (("Orca", "x"), ("schema_version", "x"), ("--force", "x"), ("a", " "), ("a", "x" * (desk.WORDS_MOST + 1))):
            self.assertRaises(desk.Refused, mine["memory_set"], key, text)
        mine["memory_forget"]("orca-terminal")
        self.assertRaises(desk.Refused, mine["memory_forget"], "orca-terminal")
        self.assertEqual((desk.memories(self.store), wrong), ({}, []))
        self.assertFalse([name for name in self.tools("Other", False) if name.startswith("memory")], "a brain the boss does not share with has no memories")

    def test_memories_that_cannot_be_read_are_never_taken_for_none(self):
        wrong = []
        os.rename(os.path.join(self.store, ".beads", "embeddeddolt"), os.path.join(self.store, "gone"))
        said = desk.recalled(wrong.append, self.store)
        self.assertTrue("COULD NOT BE READ" in said and "none yet" not in said, said)
        self.assertEqual(len(wrong), 1)

    def test_a_note_moves_into_a_memory_once_and_leaves_a_copy(self):
        data = os.path.join(self.home.name, ".local/share/jarvis-tts")
        os.makedirs(data)
        os.rename(self.store, os.path.join(data, "beads"))
        here = os.path.join(self.home.name, "rex")
        shutil.copytree(BIN, os.path.join(here, "bin"), ignore=lambda folder, names: [n for n in names if not n.startswith("jarvis") or n == "__pycache__"])
        notes, before = os.path.join(here, "jarvis-notes.md"), "# Notes\n- likes tea\n- Orca terminal is term_1\n- likes rain\n"
        with open(notes, "w") as f:
            f.write(before)

        def run(*args):
            return subprocess.run([os.path.join(here, "bin", "jarvis-facts"), *args], env=self.env, capture_output=True, text=True)
        self.assertTrue(run("move", "tastes", "likes").returncode, "two lines hold the word")
        self.assertTrue(run("move", "tastes", "").returncode)
        done = run("move", "orca-terminal", "term_1")
        self.assertEqual((done.returncode, done.stderr), (0, ""))
        self.assertTrue(run("move", "orca-terminal", "likes tea").returncode, "a memory is never written over by a move")
        with open(notes) as f:
            self.assertEqual(f.read(), "# Notes\n- likes tea\n- likes rain\n")
        kept = os.path.join(data, "notes-backup")
        with open(os.path.join(kept, os.listdir(kept)[0])) as f:
            self.assertEqual((len(os.listdir(kept)), f.read()), (1, before))
        self.assertIn("- orca-terminal: Orca terminal is term_1\n", run().stdout)

    def moving(self, during=lambda notes: None, **known):
        loader = importlib.machinery.SourceFileLoader("facts_script", os.path.join(BIN, "jarvis-facts"))
        facts = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
        loader.exec_module(facts)
        notes, kept = os.path.join(self.home.name, "notes.md"), os.path.join(self.home.name, "kept")
        with open(notes, "w") as f:
            f.write("- one\n- Orca terminal is term_1\n- three\n")
        os.chmod(notes, 0o600)

        def remember(key, text):
            known[key] = text
            during(notes)

        def move(*given):
            with patch.multiple(desk, memories=lambda: known, remember=remember, back_up=lambda store: True), contextlib.redirect_stdout(io.StringIO()):
                facts.move(*given, notes, kept)
            with open(notes) as f:
                return f.read()
        return move, known, notes, kept

    def test_what_is_written_during_a_move_stays(self):
        def write(notes):
            with open(notes, "a") as f:
                f.write("- four\n")
        move, _, notes, kept = self.moving(write)
        self.assertEqual(move("orca-terminal", "term_1"), "- one\n- three\n- four\n")
        self.assertEqual((os.stat(notes).st_mode & 0o777, [name for name in os.listdir(self.home.name) if "notes.md" in name]), (0o600, ["notes.md"]))

    def test_a_move_that_broke_off_is_finished_by_doing_it_again(self):
        move, known, *_ = self.moving(**{"orca-terminal": "Orca terminal is term_1"})
        self.assertEqual(move("orca-terminal", "term_1"), "- one\n- three\n")
        self.assertEqual(known, {"orca-terminal": "Orca terminal is term_1"})
        self.assertRaises(desk.Refused, move, "orca-terminal", "three")

    def test_two_moves_in_one_second_keep_two_copies(self):
        move, _, _, kept = self.moving()
        move("orca-terminal", "term_1")
        move("third", "three")
        copies = []
        for name in sorted(os.listdir(kept)):
            with open(os.path.join(kept, name)) as f:
                copies.append(f.read())
        self.assertEqual([("term_1" in copy, "three" in copy) for copy in copies], [(True, True), (False, True)])

    def test_a_slow_store_does_not_cost_the_facts(self):
        fake = os.path.join(self.home.name, "slow")
        os.mkdir(fake)
        row = '[{"id":"t-1","title":"ring","status":"open"}]'
        for case, said in (("*) exec sleep 9;;", "UNREADABLE"), ("*ready*) sleep 1; echo '%s';; *) exec sleep 9;;" % row, "1 to do now (bd show ID for details): t-1 ring; the ones in progress, put off or blocked could not be read")):
            with open(os.path.join(fake, "bd"), "w") as f:
                f.write('#!/bin/sh\ncase "$*" in %s esac\n' % case)
            os.chmod(os.path.join(fake, "bd"), 0o755)
            began = time.monotonic()
            with patch.dict(os.environ, PATH=fake + ":" + os.environ["PATH"], JARVIS_ERRANDS=self.store):
                out = subprocess.run([os.path.join(BIN, "jarvis-now")], input="{}", capture_output=True, text=True).stdout
            self.assertLess(time.monotonic() - began, 2.8)
            self.assertIn(said, json.loads(out)["hookSpecificOutput"]["additionalContext"])

    def test_an_unchanged_store_is_not_read_again_and_a_changed_one_is_at_once(self):
        quick = os.path.join(self.home.name, "quick")
        seen, broken, ready, listed = (os.path.join(quick, name) for name in ("seen", "broken", "ready", "list"))
        os.mkdir(quick)
        with open(os.path.join(quick, "bd"), "w") as f:
            f.write('#!/bin/sh\necho "$*" >> "%s"\n[ -e "%s" ] && exit 1\ncase "$*" in *ready*) cat "%s";; *) cat "%s";; esac\n' % (seen, broken, ready, listed))
        os.chmod(os.path.join(quick, "bd"), 0o755)

        def write(*args):
            self.bd(*args)
            for path in (ready, listed):
                with open(path, "w") as f:
                    f.write(self.bd(os.path.basename(path), "--json", "--limit", "0"))

        def facts():
            open(seen, "w").close()
            env = dict(os.environ, PATH=quick + ":" + os.environ["PATH"], JARVIS_ERRANDS=self.store)
            out = subprocess.run([os.path.join(BIN, "jarvis-now")], input="{}", capture_output=True, text=True, env=env).stdout
            with open(seen) as f:
                return json.loads(out)["hookSpecificOutput"]["additionalContext"].split("Open errands: ")[1], len(f.readlines())

        write("create", "--title", "first")
        said, calls = facts()
        self.assertEqual(("first" in said, calls), (True, 2))
        self.assertEqual([facts() for _ in range(3)], [(said, 0)] * 3)
        self.bd("list")
        self.assertEqual(facts(), (said, 0), "somebody else reading the store changes nothing")
        write("create", "--title", "second")
        said, calls = facts()
        self.assertEqual(("second" in said, calls), (True, 2))

        with open(listed) as f:
            number = next(row["id"] for row in json.load(f) if row["title"] == "first")
        write("update", number, "--title", "third")
        open(broken, "w").close()
        self.assertEqual([facts()[0] for _ in range(2)], ["UNREADABLE (bd failed)"] * 2, "a list from before the change is never passed off as the current one")
        os.remove(broken)
        said, _ = facts()
        self.assertTrue("third" in said and "first" not in said, said)
        with open(self.store + ".read", "w") as f:
            f.write("{")
        self.assertEqual(facts(), (said, 2))

        with open(ready) as f:
            both = f.read()
        write("defer", number, "--until", "2099-01-01T09:00:00")
        said, calls = facts()
        self.assertEqual(("1 to do now" in said, calls, facts()), (True, 2, (said, 0)))
        with open(listed) as f:
            rows = json.load(f)
        wakes = int(time.time()) + 2
        for row in rows:
            if row.get("defer_until"):
                row["defer_until"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(wakes))
        with open(listed, "w") as f:
            json.dump(rows, f)
        os.remove(self.store + ".read")
        self.assertIn("1 to do now", facts()[0])
        with open(ready, "w") as f:
            f.write(both)
        time.sleep(max(wakes + 0.1 - time.time(), 0))
        self.assertIn("2 to do now", facts()[0], "an errand put off comes back on time though nobody wrote to the store")

        os.rename(os.path.join(self.store, ".beads", "embeddeddolt"), os.path.join(self.store, "gone"))
        open(broken, "w").close()
        self.assertIn("UNREADABLE", facts()[0])

    def test_every_call_to_the_store_is_local_only_and_unmetered(self):
        seen = os.path.join(self.home.name, "seen")
        fake = os.path.join(self.home.name, "fake")
        os.mkdir(fake)
        with open(os.path.join(fake, "bd"), "w") as f:
            f.write('#!/bin/sh\necho "$BD_DOLT_LOCAL_ONLY$BD_DISABLE_METRICS $*" >> "%s"\necho "[]"\n' % seen)
        os.chmod(os.path.join(fake, "bd"), 0o755)
        with patch.dict(os.environ, PATH=fake + ":" + os.environ["PATH"], JARVIS_ERRANDS=self.store):
            json.loads(self.tools()["errand_list"]())
            desk.back_up(self.store)
            desk.recalled(print, self.store)
            subprocess.run([os.path.join(BIN, "jarvis-now")], input="{}", capture_output=True, text=True, check=True)
        with open(seen) as f:
            calls = f.read().splitlines()
        self.assertEqual(len(calls), 6)
        self.assertEqual([call for call in calls if not call.startswith("11 ")], [])
        with open(os.path.join(BIN, "setup")) as f:
            bare = [line for line in f if re.search(r"(^|[ (|]) *bd [a-z-]", line) and "errand_bd()" not in line and "BD_DOLT_LOCAL_ONLY=1" not in line]
        self.assertEqual(bare, [])


class ThroughTheSeal(unittest.TestCase):
    def test_a_sealed_program_reaches_the_desk_and_no_other_desk(self):
        logins = seal.LOGINS
        seal.LOGINS = "/"
        with tempfile.NamedTemporaryFile() as one, tempfile.NamedTemporaryFile() as two:
            seats = [seal.Seat.read({"company": "Nobody", "command": ["/usr/bin/true"], "program": "/usr/bin", "login": login.name, "settings": "X", "hosts": ["x"]}) for login in (one, two)]
            rooms = [seal.Room(seat) for seat in seats]
            desks = [desk.Desk(room.desk, desk.tools(print), jarvis_gate.Gate()) for room in rooms]
            try:
                line = json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/list"})
                for path, reached in ((rooms[0].desk, True), (rooms[1].desk, False), (jarvis_gate.SOCKET, False)):
                    done = subprocess.run(rooms[0].sealed("/bin/sh", "-c", "(echo '%s'; sleep 1) | /usr/bin/nc -w 2 -U '%s'" % (line, path)), env=rooms[0].env(), capture_output=True, text=True, timeout=10)
                    self.assertEqual("open_app" in done.stdout, reached, (path, done.stderr))
            finally:
                [d.close() for d in desks]
                [r.close() for r in rooms]
                seal.LOGINS = logins


if __name__ == "__main__":
    unittest.main()
