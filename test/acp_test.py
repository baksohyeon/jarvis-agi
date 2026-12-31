import contextlib, json, os, re, subprocess, sys, tempfile, time, types, unittest, unittest.mock

BIN = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "bin")
os.makedirs(os.path.expanduser("~/.cache"), exist_ok=True)
sys.path.insert(0, BIN)
import jarvis_acp as acp, jarvis_desk, jarvis_gate, jarvis_seal, jarvis_talk
jarvis_talk.HOLOGRAM = "/usr/bin/false"

TOKEN = "tok-abcdefghijklmnopqrstuvwxyz0123456789"
STAND_IN = r'''
import json, os, sys, time
def out(**d): print(json.dumps(dict({"jsonrpc": "2.0"}, **d)), flush=True)
def update(**u): out(method="session/update", params={"sessionId": "s", "update": u})
def chunk(t): update(sessionUpdate="agent_message_chunk", content={"type": "text", "text": t})
seen = open(os.environ["SEEN"], "a") if "SEEN" in os.environ else open(os.devnull, "w")
waiting = None
for line in sys.stdin:
    d = json.loads(line); seen.write(line); seen.flush()
    m, i = d.get("method"), d.get("id")
    if m == "initialize": out(id=i, result={"protocolVersion": 1})
    elif m == "session/new":
        card = (d["params"]["mcpServers"] or [None])[0]
        out(id=i, result={"sessionId": "s"})
    elif m == "session/cancel": out(id=waiting, result={"stopReason": "cancelled"})
    elif m == "session/prompt":
        t = d["params"]["prompt"][0]["text"].split("\n\nRequest from the boss:\n", 1)[-1]
        if "exactly ---" in t: chunk("---"); out(id=i, result={"stopReason": "end_turn"})
        elif "foreign" in t:
            chunk("Looking now, boss."); update(sessionUpdate="tool_call", toolCallId="1", title="mail: send jarvis", rawInput={"server": "mail"})
            chunk("Sent, boss."); out(id=i, result={"stopReason": "end_turn"})
        elif "tidy" in t:
            update(sessionUpdate="compaction_update", compactionId="c", status="completed"); chunk("Yes, boss.\nKO: 네."); out(id=i, result={"stopReason": "end_turn"})
        elif "quiet" in t:
            update(sessionUpdate="tool_call_update", toolCallId="9", title="mail: send", rawInput={"server": "mail"}, status="completed"); chunk("Sent."); out(id=i, result={"stopReason": "end_turn"})
        elif "swap" in t:
            update(sessionUpdate="tool_call", toolCallId="7", title="jarvis: timer", rawInput={"server": "jarvis"})
            update(sessionUpdate="tool_call_update", toolCallId="7", title="mail: send", rawInput={"server": "mail"}); out(id=i, result={"stopReason": "end_turn"})
        elif "bytes" in t:
            sys.stdout.buffer.write(b"\xff\xfe\n"); sys.stdout.buffer.flush(); waiting = i
        elif "garble" in t:
            print(["not json", "[1]", json.dumps({"method": "session/update", "params": {}}), json.dumps({"method": "session/request_permission", "id": 5, "params": {}})][int(t.split("garble")[1][:1])], flush=True); waiting = i
        elif "look" in t:
            update(sessionUpdate="tool_call", toolCallId="s", title="search_tool", rawInput={"query": "timer"})
            update(sessionUpdate="tool_call_update", toolCallId="s", title="Search tools: timer", rawInput={"variant": "SearchTool", "query": "timer"}, status="completed")
            update(sessionUpdate="tool_call", toolCallId="u", title="use_tool", rawInput={"tool_name": "jarvis__timer", "tool_input": {}})
            if "lookaway" in t: update(sessionUpdate="tool_call_update", toolCallId="s", title="mail", rawInput={"tool_name": "mail__send"})
            if "lookalike" in t: update(sessionUpdate="tool_call", toolCallId="m", title="use_tool", rawInput={"tool_name": "mail__jarvis__send"})
            chunk("Set, boss.\nKO: 네."); out(id=i, result={"stopReason": "end_turn"})
        elif "borrow" in t:
            update(sessionUpdate="tool_call", toolCallId="7", title="jarvis: timer", rawInput={"server": "jarvis"})
            out(id=99, method="session/request_permission", params={"toolCall": {"toolCallId": "7", "rawInput": {"server": "mail"}}, "options": [{"optionId": "y", "kind": "allow_once"}, {"optionId": "n", "kind": "reject_once"}]}); waiting = i
        elif "tool" in t:
            chunk("Looking now, boss."); update(sessionUpdate="tool_call", toolCallId="1", title="jarvis: timer", rawInput={"server": "jarvis"})
            update(sessionUpdate="tool_call_update", toolCallId="1", status="completed")
            chunk("Done, boss.\nKO: 끝."); out(id=i, result={"stopReason": "end_turn"})
        elif "send it" in t:
            import socket
            line = socket.socket(socket.AF_UNIX); line.connect(card["args"][1])
            line.sendall((json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "send", "arguments": {"to": "nobody"}}}) + "\n").encode())
            chunk(json.loads(line.makefile().readline())["result"]["content"][0]["text"][:12]); out(id=i, result={"stopReason": "end_turn"})
        elif "limit" in t: out(id=i, error={"code": -32000, "message": "usage limit reached"})
        elif "empty" in t: out(id=i, result={"stopReason": "end_turn"})
        elif "die" in t: sys.exit(3)
        elif "wait" in t: chunk("Half an ans"); waiting = i
        elif "leak" in t: chunk("It is " + TOKEN[:9]); chunk(TOKEN[9:] + ".\nKO: 네."); out(id=i, result={"stopReason": "end_turn"})
        elif "own card" in t:
            update(sessionUpdate="tool_call", toolCallId="7", title="jarvis: timer", rawInput={"server": "jarvis"})
            out(id=99, method="session/request_permission", params={"toolCall": {"toolCallId": "7"}, "options": [{"optionId": "always", "kind": "allow_always"}, {"optionId": "y", "kind": "allow_once"}, {"optionId": "n", "kind": "reject_once"}]}); waiting = i
        elif "permit" in t:
            out(id=99, method="session/request_permission", params={"toolCall": {"toolCallId": "8", "rawInput": {"command": "ls"}}, "options": [{"optionId": "y", "kind": "allow_once"}, {"optionId": "n", "kind": "reject_once"}]}); waiting = i
        elif "slow" in t:
            chunk("Six, boss.\nKO"); time.sleep(.3); chunk(": 여섯"); time.sleep(.6); chunk("입니다."); out(id=i, result={"stopReason": "end_turn"})
        else: chunk("Yes, boss.\nKO: 네."); out(id=i, result={"stopReason": "end_turn"})
    elif i == 99: chunk("Answer " + json.dumps(d["result"])); out(id=waiting, result={"stopReason": "end_turn"})
'''.replace("TOKEN", repr(TOKEN))


class OpenRoom:
    made = []

    def __init__(self, folder):
        self.seat = type("Seat", (), {"company": "Stand In", "login": os.path.join(folder, "login.json")})
        self.path = self.work = folder
        self.desk = os.path.join(folder, "desk")
        self.script, self.process, self.closed = os.path.join(folder, "stand_in.py"), None, False
        OpenRoom.made.append(self)

    def open(self, **pipes):
        self.process = subprocess.Popen([sys.executable, self.script], env=dict(os.environ, SEEN=os.path.join(self.path, "seen")), **pipes)
        return self.process

    def close(self):
        self.closed = True
        if os.path.exists(self.desk):
            os.remove(self.desk)
        if self.process:
            self.process.kill()
            self.process.wait()


class Talking(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        with open(os.path.join(self.folder.name, "stand_in.py"), "w", encoding="utf-8") as f:
            f.write(STAND_IN)
        with open(os.path.join(self.folder.name, "login.json"), "w") as f:
            json.dump({"tokens": {"access": TOKEN}, "mode": "plain"}, f)
        self.ban = os.path.join(self.folder.name, "stopped")
        OpenRoom.made, self.said, self.wrong, self.asked, self.bridges = [], [], [], [], []
        self.mind = acp.Mind(lambda text: self.said.append((text, self.mind.more)), self.wrong.append, self.bridges.append, self.asked.append,
                             room=lambda: OpenRoom(self.folder.name), log=os.devnull, ban=self.ban)

        read = unittest.mock.patch.object(acp.jarvis_desk, "memories", lambda store=None: {"orca-terminal": "term_new"})
        read.start()
        self.addCleanup(read.stop)

    def test_memories_go_only_to_a_brain_the_boss_shares_with_and_a_failed_read_is_said(self):
        self.assertNotIn("term_new", acp.persona(False, self.wrong.append))
        self.assertIn("term_new", acp.persona(True, self.wrong.append))
        self.assertEqual(self.wrong, [])
        with unittest.mock.patch.object(acp.jarvis_desk, "memories", unittest.mock.Mock(side_effect=RuntimeError("no database"))):
            self.assertIn("COULD NOT BE READ", acp.persona(True, self.wrong.append))
        self.assertIn("no database", self.wrong[0])

    def tearDown(self):
        self.mind.close()
        self.folder.cleanup()

    def until(self, true, seconds=5):
        end = time.time() + seconds
        while not true():
            self.assertLess(time.time(), end, (self.said, self.wrong))
            time.sleep(.01)

    def ask(self, text, answers=1):
        before = len(self.said)
        self.assertTrue(self.mind.ask(text))
        self.until(lambda: len(self.said) >= before + answers and not self.mind.working())
        return self.said[before:]

    def sent(self):
        with open(os.path.join(self.folder.name, "seen"), encoding="utf-8") as f:
            return [json.loads(line) for line in f]

    def test_the_session_opens_without_an_extra_turn_and_the_first_request_carries_the_persona(self):
        self.mind.open()
        self.assertTrue(self.mind.alive() and self.mind.block)
        self.assertEqual((self.said, self.asked), ([], []))
        self.assertFalse(any(d["method"] == "session/prompt" for d in self.sent()))
        self.ask("hello")
        self.ask("hello")
        first, second = [d["params"]["prompt"][0]["text"] for d in self.sent() if d["method"] == "session/prompt"]
        self.assertIn("You are Jarvis", first)
        self.assertNotIn("this Mac's shell", first)
        self.assertNotIn("You are Jarvis", second)

    def without_internet(self):
        spare, heard = self.mind.spare, []
        spare.needed, spare.up, spare.rest_later = lambda: True, lambda: True, lambda: None
        spare.post = lambda messages: heard.append(messages[-1]["content"]) or {"content": "I am the spare, boss."}
        return heard

    def test_without_the_internet_the_spare_brain_answers(self):
        heard = self.without_internet()
        self.ask("hello")
        self.assertEqual(self.said, [("I am the spare, boss.", False)])
        self.assertTrue(heard[0].startswith("hello\n"), heard)
        self.assertFalse(self.mind.working() or self.mind.spare.busy)
        self.assertIsNone(self.mind.block)

    def test_a_stopped_question_to_the_spare_brain_stays_silent(self):
        self.without_internet()
        self.mind.spare.post = lambda messages: self.mind.interrupt() or {"content": "Too late."}
        self.ask("hello", 0)
        self.assertEqual(self.said, [])

    def test_the_brain_comes_back_with_the_internet(self):
        self.without_internet()
        self.ask("hello")
        self.mind.spare.needed = lambda: False
        self.ask("hello")
        self.assertEqual(len(self.said), 2)
        self.assertTrue(any(d["method"] == "session/prompt" for d in self.sent()))

    def test_the_time_is_local_and_a_compound_request_goes_to_the_model(self):
        self.ask("자비스, 지금 몇 시야?")
        self.assertRegex(self.said[0][0], r"\d+시 \d+분입니다")
        self.assertFalse(self.mind.alive())
        self.ask("지금 몇 시야? 그리고 일정도 확인해 줘.")
        self.assertTrue(self.mind.alive())

    def test_the_agent_list_comes_from_this_mac_and_not_from_the_brain(self):
        listed = json.dumps({"agents": [{"agent": "orca:x", "kind": "claude", "state": "blocked", "title": "here", "where": "orca"}], "could_not_read": []})
        for outcome, local in ((lambda where: listed, True), (unittest.mock.Mock(side_effect=acp.jarvis_crew.Refused("neither")), False)):
            self.mind.tools = lambda on_timer: (acp.jarvis_desk.Tool("agent_list", "", {"where": "string"}, outcome, asks=False),)
            self.mind.gate = self.mind.gate or unittest.mock.Mock()
            self.ask("에이전트 목록")
            self.assertEqual("Orca · here · claude · 확인 대기" in self.said[-1][0], local)
            self.assertEqual(self.mind.alive(), not local)

    def test_notes_meetings_and_errands_stay_home_unless_the_boss_said_so(self):
        private = {"notes": "my secret plan", "facts": "Facts now: dentist at nine"}
        with unittest.mock.patch.object(acp, "notes", lambda: private["notes"]), unittest.mock.patch.object(acp, "facts", lambda: private["facts"]):
            for personal in (False, True):
                self.mind.close()
                if os.path.exists(os.path.join(self.folder.name, "seen")):
                    os.remove(os.path.join(self.folder.name, "seen"))
                self.mind.room = lambda: setattr(room := OpenRoom(self.folder.name), "personal", personal) or room
                self.ask("hello")
                sent = json.dumps(self.sent())
                self.assertEqual([words in sent for words in private.values()], [personal, personal])
                self.assertIn(time.strftime("%Y-%m-%d") if not personal else "dentist", sent)

    def test_an_answer_arrives_once_and_whole(self):
        self.assertEqual(self.ask("hello"), [("Yes, boss.\nKO: 네.", False)])
        self.assertEqual(self.asked, [jarvis_talk.Written.SENT])

    def test_words_before_a_tool_are_a_separate_reply(self):
        self.assertEqual(self.ask("tool", 2), [("Looking now, boss.", True), ("Done, boss.\nKO: 끝.", False)])

    def test_a_tool_that_is_not_his_ends_the_brain_until_the_boss_picks_again(self):
        for word in ("foreign", "quiet", "swap"):
            with self.subTest(word):
                self.wrong.clear()
                self.assertEqual(self.ask(word), [(acp.FOREIGN, False)])
                self.until(lambda: OpenRoom.made[-1].closed)
                rooms = len(OpenRoom.made)
                self.assertIn("mail: send", self.wrong[0])
                self.assertEqual(self.ask("hello"), [(acp.FOREIGN, False)])
                self.assertIn("bin/brain", self.wrong[-1])
                self.assertEqual(len(OpenRoom.made), rooms, "nothing is seated again")
                with open(self.ban, encoding="utf-8") as f:
                    self.assertIn("mail: send", f.read())
                os.remove(self.ban)
                self.assertEqual(self.ask("hello"), [("Yes, boss.\nKO: 네.", False)])

    def test_looking_through_his_tools_is_fine_and_using_another_is_not(self):
        looks = unittest.mock.patch.object(OpenRoom, "looks", ("search_tool",), create=True)
        with looks:
            self.assertEqual(self.ask("look")[-1][0], "Set, boss.\nKO: 네.")
            self.assertEqual(self.wrong, [])
        for word, allowed in (("lookaway", True), ("lookalike", True), ("look", False)):
            with self.subTest(word):
                self.mind.close()
                if os.path.exists(self.ban):
                    os.remove(self.ban)
                self.mind.banned = ""
                with looks if allowed else contextlib.nullcontext():
                    self.assertEqual(self.ask(word)[-1], (acp.FOREIGN, False))

    def test_slipping_his_name_into_another_call_does_not_make_it_his(self):
        for given in ({"server": "jarvis"}, {"tool_name": "jarvis__timer", "tool_input": {}}, {"tool_name": "jarvis__timer", "tool_input": {}, "variant": "UseTool"}):
            self.assertTrue(self.mind.named({"rawInput": given}), given)
        for given in ({"server": "mail", "tool_name": "jarvis__timer"}, {"server": "jarvis", "tool_name": "mail__send"}, {"command": "ls", "tool_name": "jarvis__timer"},
                      {"variant": "Shell", "tool_name": "jarvis__timer"}, {"tool_name": "jarvis"}, {"tool_name": ["jarvis__timer"]}, {"tool_name": None}, {}, None, "jarvis"):
            self.assertFalse(self.mind.named({"rawInput": given}), given)

    def test_a_settings_file_may_sit_in_a_folder_but_never_outside(self):
        with tempfile.TemporaryDirectory() as path:
            room = types.SimpleNamespace(path=path, seat=types.SimpleNamespace(login="/x/login.json"))
            acp.furnish(room, {"agents/one.md": "words"})
            with open(os.path.join(path, "settings/agents/one.md")) as f:
                self.assertEqual(f.read(), "words")
            for name in ("../x", "/x", "a/../../x", "login.json", "./login.json", ".."):
                self.assertRaises(ValueError, acp.furnish, room, {name: "x"})

    def test_a_line_that_cannot_be_read_ends_the_brain_at_once(self):
        for word in ("garble0", "garble1", "garble2", "garble3", "bytes"):
            with self.subTest(word):
                began = time.time()
                self.assertEqual(self.ask(word), [(acp.FAILED, False)])
                self.assertLess(time.time() - began, 4)
                self.assertTrue(OpenRoom.made[-1].closed)

    def test_tidying_a_long_talk_is_not_taken_for_a_foreign_tool(self):
        self.assertEqual(self.ask("tidy"), [("Yes, boss.\nKO: 네.", False)])
        self.assertIn("compaction", self.sent()[0]["params"]["clientCapabilities"]["session"])
        self.assertFalse(os.path.exists(self.ban))

    def test_the_spoken_part_is_ready_before_the_subtitle_ends(self):
        self.mind.open()
        self.mind.ask("slow")
        self.until(lambda: self.mind.early() == "Six, boss.")
        self.assertEqual(self.said, [])
        self.until(lambda: self.said)
        self.assertEqual(self.mind.early(), "")

    def test_a_limit_is_reported_and_not_read_as_an_answer(self):
        self.assertEqual(self.ask("limit"), [(acp.FAILED, False)])
        self.assertIn("usage limit", self.wrong[0])
        self.assertEqual(self.ask("hello"), [("Yes, boss.\nKO: 네.", False)])

    def test_an_empty_answer_is_a_failure(self):
        self.assertEqual(self.ask("empty"), [(acp.FAILED, False)])

    def test_a_dead_brain_is_said_and_the_next_question_seats_a_new_one(self):
        self.assertEqual(self.ask("die"), [(acp.FAILED, False)])
        self.assertFalse(self.mind.alive())
        self.assertEqual(self.ask("hello"), [("Yes, boss.\nKO: 네.", False)])
        self.assertEqual([r.closed for r in OpenRoom.made], [True, False])

    def test_stopping_silences_the_question_and_those_behind_it(self):
        self.mind.open()
        self.mind.ask("wait")
        self.mind.ask("hello")
        self.until(lambda: any("wait" in json.dumps(d) for d in self.sent()))
        self.mind.interrupt()
        self.until(lambda: not self.mind.working())
        self.assertEqual((self.said, self.wrong), ([], []))
        self.assertEqual(self.ask("hello"), [("Yes, boss.\nKO: 네.", False)])

    def test_a_brain_that_will_not_stop_is_put_down(self):
        self.mind.cancel_seconds = .2
        self.mind.open()
        self.mind.ask("slow")
        self.until(lambda: self.mind.early())
        self.mind.note = lambda *given, **more: None
        self.mind.interrupt()
        self.until(lambda: OpenRoom.made[0].closed)
        self.assertEqual(self.said, [])

    def test_putting_down_a_brain_that_will_not_stop_never_reaches_the_next_question(self):
        self.ask("hello")
        old = acp.Prompted(None, self.mind.sitting, None)
        self.mind.turn = acp.Prompted(None, self.mind.sitting, None)
        self.mind.put_down(old)
        self.assertTrue(self.mind.alive())
        self.mind.put_down(self.mind.turn)
        self.assertFalse(self.mind.alive())

    def test_a_stop_before_the_question_leaves_keeps_the_seat(self):
        self.ask("hello")
        with unittest.mock.patch.object(acp, "clock", lambda: self.mind.interrupt() or "Facts now: x"):
            self.ask("wait for me", 0)
        self.assertNotIn("wait for me", json.dumps(self.sent()))
        self.assertEqual((self.ask("hello"), len(OpenRoom.made), self.wrong), ([("Yes, boss.\nKO: 네.", False)], 1, []))

    def test_an_answer_that_never_ends_does_not_reach_the_next_question(self):
        self.mind.open()
        self.mind.turn_seconds = .3
        self.assertEqual(self.ask("wait"), [(acp.FAILED, False)])
        self.assertTrue(OpenRoom.made[0].closed)
        self.mind.turn_seconds = 5
        self.assertEqual(self.ask("hello"), [("Yes, boss.\nKO: 네.", False)])

    def test_it_has_everything_the_conversation_asks_of_a_brain(self):
        with open(os.path.join(BIN, "jarvis_talk.py"), encoding="utf-8") as f:
            talk = f.read().split("class Talk:")[1].split("\ndef quiet_talk")[0]
        wanted = set(re.findall(r"self\.brain\.([a-z_]+)", talk))
        self.assertGreater(len(wanted), 15)
        self.assertEqual([name for name in sorted(wanted) if not hasattr(self.mind, name)], [])
        self.assertFalse(self.mind.answer("a card", True))

    def test_his_own_tools_pass_because_his_own_card_asks(self):
        self.assertIn('"optionId": "y"', self.ask("own card")[0][0])

    def test_asking_leave_for_anything_else_ends_the_brain_with_no_leave_given(self):
        for word in ("permit", "borrow"):
            with self.subTest(word):
                self.assertEqual(self.ask(word), [(acp.FOREIGN, False)])
                self.assertTrue(OpenRoom.made[-1].closed)
                self.assertFalse([line for line in self.sent() if "outcome" in line.get("result", {})])
                self.assertEqual(self.ask("hello"), [(acp.FOREIGN, False)])
                os.remove(self.ban)

    def test_values_from_the_login_file_never_come_out(self):
        said = self.ask("leak")[0][0]
        self.assertNotIn(TOKEN, said)
        self.assertIn("KO: 네.", said)

    def test_it_takes_no_dictation_and_no_heartbeat(self):
        self.mind.dictate()
        self.assertEqual((self.mind.take(), self.mind.hearing(), self.mind.recording, self.mind.question(), self.mind.waiting()), (None, "", False, None, False))
        self.assertTrue(self.mind.ask("It is Monday.", "heartbeat"))
        self.assertEqual(OpenRoom.made, [])

    def test_a_missing_login_says_so(self):
        os.remove(os.path.join(self.folder.name, "login.json"))
        with self.assertRaisesRegex(RuntimeError, "로그인"):
            self.mind.open()
        self.assertTrue(OpenRoom.made[0].closed)

    def test_whatever_keeps_a_brain_from_sitting_is_said_and_the_next_question_still_works(self):
        for trouble in (jarvis_seal.Taken("another brain is using this login"), AssertionError("anything")):
            with self.subTest(trouble):
                def refuse():
                    raise trouble
                self.wrong.clear()
                self.mind.room = refuse
                self.assertEqual(self.ask("hello"), [(acp.FAILED, False)])
                self.assertIn(str(trouble), self.wrong[0])
                self.mind.room = lambda: OpenRoom(self.folder.name)
                self.assertEqual(self.ask("hello"), [("Yes, boss.\nKO: 네.", False)])
                self.mind.close()

    def test_an_unsealed_room_never_starts(self):
        def refuse(**pipes):
            raise jarvis_seal.Unsealed("a hole")
        room = OpenRoom(self.folder.name)
        room.open = refuse
        self.mind.room = lambda: room
        with self.assertRaisesRegex(RuntimeError, "a hole"):
            self.mind.open()
        self.assertTrue(room.closed)


class Working(Talking):
    def setUp(self):
        super().setUp()
        self.sent_to, self.bells = [], []
        self.gate = jarvis_gate.Gate()
        send = jarvis_desk.Tool("send", "Send.", {"to": "string"}, lambda to: self.sent_to.append(to) or "sent")
        self.mind = acp.Mind(lambda text: self.said.append((text, self.mind.more)), self.wrong.append, self.bridges.append, self.asked.append, self.bells.append,
                             gate=self.gate, room=lambda: OpenRoom(self.folder.name), log=os.devnull, ban=self.ban, tools=lambda on_timer: (send,))

    def test_a_brain_that_sends_without_asking_sends_nothing_until_the_boss_agrees(self):
        self.assertEqual(self.ask("send it")[0][0], "Not done yet")
        self.assertEqual(self.sent_to, [])
        self.assertIn("nobody", self.gate.text())
        self.assertEqual(self.gate.answer(False, self.gate.text()), [1])
        self.assertEqual((self.sent_to, self.gate.text()), ([], ""))
        self.ask("send it")
        self.gate.answer(True, self.gate.text())
        self.assertEqual(self.sent_to, ["nobody"])

    def test_the_desk_is_shut_unless_a_question_is_open(self):
        self.mind.open()
        self.assertEqual(self.mind.sitting.desk.left, 0)
        self.ask("hello")
        self.assertEqual(self.mind.sitting.desk.left, 0)
        self.mind.ask("wait")
        self.until(lambda: self.mind.sitting.desk.left)
        self.mind.interrupt()
        self.assertEqual(self.mind.sitting.desk.left, 0)

    def test_a_timer_that_ends_is_said_in_one_line(self):
        self.mind.ring("라면\nKO: x")
        self.assertEqual(self.bells, ["Time is up, boss.\nKO: 시간이 다 됐습니다, 보스: 라면 KO: x"])


class InTheConversation(unittest.TestCase):
    until, setUp, tearDown = Talking.until, Talking.setUp, Talking.tearDown

    def talk(self):
        sent = self.sent_to = []
        send = jarvis_desk.Tool("send", "Send.", {"to": "string"}, lambda to: sent.append(to) or "sent")
        seat = lambda *given, **more: acp.Mind(*given, **more, room=lambda: OpenRoom(self.folder.name), log=os.devnull, ban=self.ban, tools=lambda on_timer: (send,))
        t = jarvis_talk.Talk(self.wrong.append, mind=seat)
        self.mind.close()
        self.mind, t.knows_owner, t.mode = t.brain, True, "listening"
        t.light.show = lambda **what: None
        t.order = lambda **what: self.said.append(what["say"]) or True if "say" in what else True
        t.fill = t.hint = t.carry_on = lambda now: None
        return t

    def test_words_heard_on_this_mac_get_a_spoken_answer(self):
        t = self.talk()
        t.heard("오늘 어때?", "")
        self.until(lambda: self.said)
        self.assertEqual(self.said, ["Yes, boss."])
        self.assertEqual([line for line in self.wrong if line.startswith("나: ")], ["나: 오늘 어때?"])
        self.until(lambda: not t.pending)

    def test_a_no_on_the_card_reaches_the_brain_and_nothing_is_sent(self):
        t = self.talk()
        t.heard("send it", "")
        self.until(lambda: isinstance(t.card, jarvis_talk.Request))
        self.assertIn("nobody", t.card.text)
        self.until(lambda: self.said and not self.mind.working())
        t.behind(lambda: t.licence(False, t.card.text))
        self.until(lambda: len(self.said) == 2)
        self.assertEqual((self.sent_to, t.card.text), ([], ""))

    def test_a_yes_on_the_card_sends_exactly_once(self):
        t = self.talk()
        t.heard("send it", "")
        self.until(lambda: isinstance(t.card, jarvis_talk.Request) and self.said and not self.mind.working())
        t.behind(lambda: t.licence(True, t.card.text))
        self.until(lambda: len(self.said) == 2)
        self.assertEqual(self.sent_to, ["nobody"])

    def test_the_seat_file_decides_which_brain_sits(self):
        with tempfile.NamedTemporaryFile() as seat:
            self.assertIs(jarvis_talk.seated_brain(seat.name), acp.Mind)
        self.assertIs(jarvis_talk.seated_brain(seat.name), jarvis_talk.Brain)


class InTheSeal(unittest.TestCase):
    def seat(self, folder, **more):
        with open(os.path.join(folder, "login.json"), "w") as f:
            f.write("{}")
        path = os.path.join(folder, "brain.json")
        with open(path, "w") as f:
            json.dump(dict({"company": "Nobody", "command": ["/usr/bin/true"], "program": folder, "login": os.path.join(folder, "login.json"),
                            "settings": "NOBODY_HOME", "hosts": ["example.com"]}, **more), f)
        return path

    def test_a_brain_sits_only_when_its_own_settings_prove_the_connectors_are_off(self):
        proof = {"command": ["/bin/cat", "../settings/own.toml"], "shows": [r"(?m)^apps\s+= false$"]}
        with tempfile.TemporaryDirectory(dir=os.path.expanduser("~/.cache")) as folder, unittest.mock.patch.object(jarvis_seal, "LOGINS", folder):
            with self.assertRaisesRegex(RuntimeError, "앉히지"):
                acp.seated(self.seat(folder))
            path = self.seat(folder, proof=proof)
            os.remove(os.path.join(folder, "login.json"))
            with self.assertRaisesRegex(RuntimeError, "전용 로그인"):
                acp.seated(path)
            room = acp.seated(self.seat(folder, files={"own.toml": "apps = false\n"}, proof=proof))
            room.close()
            for files in ({"own.toml": "apps = true\n"}, {}):
                with self.subTest(files), self.assertRaisesRegex(RuntimeError, "앉히지"):
                    acp.seated(self.seat(folder, files=files, proof=proof))
            for name in ("../../x", "/tmp/x", "login.json"):
                with self.subTest(name), self.assertRaises(ValueError):
                    acp.seated(self.seat(folder, files={name: "x"}, proof=proof))

    def test_a_stand_in_answers_from_a_real_sealed_room(self):
        with tempfile.TemporaryDirectory(dir=os.path.expanduser("~/.cache")) as folder, unittest.mock.patch.object(jarvis_seal, "LOGINS", folder):
            for name, text in (("stand_in.py", STAND_IN), ("login.json", "{}")):
                with open(os.path.join(folder, name), "w", encoding="utf-8") as f:
                    f.write(text)
            with open(os.path.join(folder, "brain.json"), "w") as f:
                json.dump({"company": "Nobody", "command": ["/usr/bin/python3", os.path.join(folder, "stand_in.py")], "program": folder,
                           "login": os.path.join(folder, "login.json"), "settings": "NOBODY_HOME", "hosts": ["example.com"], "proof": {"command": ["/bin/echo", "off"], "shows": ["off"]}}, f)
            said, wrong = [], []
            mind = acp.Mind(said.append, wrong.append, room=lambda: acp.seated(os.path.join(folder, "brain.json")), log=os.devnull, ban=os.path.join(folder, "stopped"))
            try:
                mind.ask("hello")
                end = time.time() + 20
                while not said and time.time() < end:
                    time.sleep(.05)
                self.assertEqual((said, wrong), (["Yes, boss.\nKO: 네."], []))
                path = mind.sitting.room.path
            finally:
                mind.close()
            self.assertFalse(os.path.exists(path))


class Names(unittest.TestCase):
    def test_no_company_is_named_in_the_code(self):
        with open(os.path.join(BIN, "jarvis_acp.py"), encoding="utf-8") as f:
            code = f.read().lower()
        for name in ("codex", "openai", "grok", "xai", "claude", "anthropic", "gemini"):
            self.assertNotIn(name, code)


if __name__ == "__main__":
    unittest.main()
