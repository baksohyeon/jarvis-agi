import json, os, subprocess, sys, tempfile, threading, time, unittest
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
    def test_every_company_writes_and_reads_and_sees_the_rest_only_when_shared(self):
        with tempfile.TemporaryDirectory() as home:
            store = os.path.join(home, "beads")
            os.mkdir(store)
            env = dict({k: v for k, v in os.environ.items() if k != "BEADS_DIR"}, HOME=home, BD_DISABLE_METRICS="1")
            subprocess.run(["bd", "init", "--prefix", "t", "--non-interactive", "--skip-agents", "--skip-hooks"], cwd=store, env=env, capture_output=True, check=True)
            with patch.dict(os.environ, HOME=home):
                one, other, shared = ({t.name: t.run for t in desk.errand_tools(company, everything, store)} for company, everything in (("One Co", False), ("Two", False), ("Two", True)))
                one["errand_add"]("--call", "ring at nine", "they answered")
                number = json.loads(one["errand_list"]())[0]["id"]
                self.assertEqual(json.loads(one["errand_list"]()), [{"id": number, "title": "--call"}])
                self.assertEqual(json.loads(other["errand_list"]()), [])
                for act in ("errand_note", "errand_close"):
                    self.assertRaises(desk.Refused, other[act], number, "x")
                shared["errand_note"](number, "try again")
                self.assertIn("try again", shared["errand_list"]())
                one["errand_close"](number, "answered")
                self.assertEqual(json.loads(shared["errand_list"]()), [])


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
