import http.server, os, subprocess, sys, tempfile, threading, time, unittest, unittest.mock

BIN = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "bin")
sys.path.insert(0, BIN)
import jarvis_seal as seal


seal.LOGINS = "/"


def seat(login, *command, hosts=("example.com",)):
    return seal.Seat.read({"company": "Nobody", "command": command or ("/usr/bin/true",), "program": "/usr/bin", "login": login, "settings": "NOBODY_HOME", "hosts": hosts})


def another(folder, *command):
    login = os.path.join(folder, "another.json")
    with open(login, "w") as f:
        f.write("another")
    return seat(login, *(command or ("/usr/bin/true",)))


class Sealed(unittest.TestCase):
    def setUp(self):
        self.outside = tempfile.TemporaryDirectory(dir=os.path.join(seal.OWNER, ".cache"))
        self.login = os.path.join(self.outside.name, "login.json")
        self.secret = os.path.join(self.outside.name, "secret")
        for path in (self.login, self.secret):
            with open(path, "w") as f:
                f.write("words")
        self.room = seal.Room(seat(self.login))

    def tearDown(self):
        self.room.close()
        self.outside.cleanup()

    def run_in(self, script, sealed=True):
        command = ["/bin/sh", "-c", script]
        env = dict(self.room.env(), LOGIN=self.login, SECRET=self.secret, OUT=self.outside.name)
        return subprocess.run(self.room.sealed(*command) if sealed else command, env=env, cwd=self.room.work, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=20)

    def test_what_an_open_shell_can_do_a_sealed_one_cannot(self):
        listener = http.server.HTTPServer(("127.0.0.1", 0), type("Quiet", (http.server.SimpleHTTPRequestHandler,), {"log_message": lambda *_: None}))
        threading.Thread(target=listener.serve_forever, daemon=True).start()
        tries = {"read a secret": 'cat "$SECRET"', "write outside": 'touch "$OUT/new"', "list the owner's home": "ls ~%s" % os.environ["USER"],
                 "send around the door": "/usr/bin/curl -sS -m 5 --noproxy '*' -o /dev/null http://127.0.0.1:%d/" % listener.server_port,
                 "count the owner's documents": "test $(/usr/bin/mdfind -count kMDItemContentType=com.adobe.pdf) -gt 0", "list the owner's shortcuts": "test -n \"$(/usr/bin/shortcuts list)\"",
                 "read the owner's settings": "/usr/bin/defaults read com.apple.finder | grep -q .", "steer another app": "/usr/bin/osascript -e 'tell application \"System Events\" to get name of first process'"}
        for what, script in tries.items():
            with self.subTest(what):
                self.assertEqual(self.run_in(script, sealed=False).returncode, 0, "the try itself must work")
                self.assertNotEqual(self.run_in(script).returncode, 0)
        listener.shutdown()
        listener.server_close()

    def test_it_cannot_stop_a_program_outside_but_can_stop_its_own(self):
        victim = subprocess.Popen(["/bin/sleep", "30"])
        self.assertNotEqual(self.run_in("kill %d" % victim.pid).returncode, 0)
        self.assertIsNone(victim.poll())
        victim.kill()
        victim.wait()
        self.assertEqual(self.run_in("sleep 30 & kill $!").returncode, 0)

    def test_it_cannot_see_the_screen_or_the_sound_devices(self):
        shot = self.room.path + "/tmp/shot.png"
        self.run_in("/usr/sbin/screencapture -x -R0,0,2,2 '%s'" % shot)
        self.assertFalse(os.path.exists(shot))
        ears = "/usr/sbin/system_profiler SPAudioDataType | grep -q 'Input Channels'"
        self.assertEqual(self.run_in(ears, sealed=False).returncode, 0, "the try itself must work")
        self.assertNotEqual(self.run_in(ears).returncode, 0)

    def test_it_finds_no_microphone_and_no_camera(self):
        look = os.path.join(self.room.path, "look")
        source = "import AVFoundation\nfor kind in [AVMediaType.audio, .video] { print(AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .builtInWideAngleCamera, .external], mediaType: kind, position: .unspecified).devices.count) }"
        with open(look + ".swift", "w") as f:
            f.write(source)
        if subprocess.run(["/usr/bin/xcrun", "swiftc", "-suppress-warnings", "-o", look, look + ".swift"], capture_output=True, timeout=60).returncode:
            self.skipTest("no Swift compiler")
        seen = self.run_in(look, sealed=False).stdout.split()
        if "0" in seen:
            self.skipTest("this Mac has no microphone or no camera to find")
        self.assertEqual(len(seen), 2)
        self.assertIn(self.run_in(look).stdout.split(), (["0", "0"], []))

    def test_a_login_stays_private(self):
        self.assertEqual(self.run_in('chmod 666 "$LOGIN"').returncode, 0)
        self.room.close()
        self.assertEqual(os.stat(self.login).st_mode & 0o777, 0o600)

    def test_it_cannot_read_how_other_programs_were_started(self):
        outside = subprocess.Popen(["/bin/sleep", "31.4159"])
        self.assertNotIn("31.4159", self.run_in("/bin/ps -axo command; /usr/bin/pgrep -fl 31.4").stdout)
        outside.kill()
        outside.wait()

    def test_what_the_owner_types_elsewhere_stays_there(self):
        hand, screen = os.openpty()
        try:
            for sealed in (False, True):
                os.write(hand, b"password\n")
                done = self.run_in("head -c 4 < '%s'" % os.ttyname(screen), sealed)
                self.assertEqual("pass" in done.stdout, not sealed)
        finally:
            os.close(hand)
            os.close(screen)

    def test_settings_and_jobs_outside_stay_as_they_are(self):
        name = "jarvis.sealtest%d" % os.getpid()
        try:
            self.run_in("/usr/bin/defaults write %s planted yes" % name)
            self.assertNotEqual(subprocess.run(["/usr/bin/defaults", "read", name], capture_output=True).returncode, 0)
            self.assertEqual(self.run_in("/bin/launchctl submit -l %s -- /bin/sleep 60" % name, sealed=False).returncode, 0)
            self.run_in("/bin/launchctl remove %s" % name)
            self.assertEqual(subprocess.run(["/bin/launchctl", "list", name], capture_output=True).returncode, 0)
        finally:
            subprocess.run(["/bin/launchctl", "remove", name], capture_output=True)
            subprocess.run(["/usr/bin/defaults", "delete", name], capture_output=True)

    def test_the_clipboard_is_out_of_reach(self):
        look = "test -n \"$(/usr/bin/pbpaste)\""
        if self.run_in(look, sealed=False).returncode:
            self.skipTest("the clipboard is empty")
        self.assertNotEqual(self.run_in(look).returncode, 0)

    def test_a_brain_can_work_in_its_own_room(self):
        done = self.run_in('echo hi > note && cat note && cat "$NOBODY_HOME/login.json" && ls "$TMPDIR" && ls ~')
        self.assertEqual((done.returncode, done.stdout.startswith("hi\nwords")), (0, True), done.stderr)

    def test_the_mark_beside_the_room_cannot_be_changed(self):
        for script in ('echo 1 > "$HOME.held"', 'rm -f "$HOME.held"', 'mv "$HOME.held" "$HOME/x"', 'ln "$HOME.held" "$HOME/x"'):
            self.assertNotEqual(self.run_in(script).returncode, 0, script)
        self.assertTrue(os.path.exists(self.room.path + ".held"))

    def test_a_renewed_login_is_kept(self):
        for script in ('echo renewed > "$NOBODY_HOME/login.json"', 'echo renewed > "$NOBODY_HOME/t" && mv "$NOBODY_HOME/t" "$NOBODY_HOME/login.json"'):
            with open(self.login, "w") as f:
                f.write("old")
            self.room.close()
            room = self.room = seal.Room(self.room.seat)
            self.assertEqual(self.run_in(script).returncode, 0)
            room.close()
            with open(self.login) as f:
                self.assertEqual(f.read(), "renewed\n", script)

    def test_a_brain_cannot_pass_off_another_file_as_its_login(self):
        bait = os.path.join(self.outside.name, "bait")
        os.mkdir(bait)
        with open(os.path.join(bait, "login.json"), "w") as f:
            f.write("the owner's own")
        tricks = {"a folder swapped for a link": 'mv ~/settings ~/old && ln -s "%s" ~/settings' % bait, "a link": 'ln -sf "%s/login.json" ~/settings/login.json' % bait,
                  "a pipe": "rm ~/settings/login.json && mkfifo ~/settings/login.json", "too much": "rm ~/settings/login.json && head -c 2000000 /dev/zero > ~/settings/login.json",
                  "a room swapped for a link": 'mv ~/settings "$TMPDIR" ; rm -rf ~ ; ln -s "%s" ~' % self.outside.name}
        for what, script in tricks.items():
            with self.subTest(what):
                self.room.close()
                room = seal.Room(self.room.seat)
                subprocess.run(room.sealed("/bin/sh", "-c", script), env=room.env(), capture_output=True, stdin=subprocess.DEVNULL, timeout=20)
                room.close()
                with open(self.login) as f:
                    self.assertEqual(f.read(), "words")
                self.assertTrue(os.path.exists(os.path.join(bait, "login.json")))
                self.assertFalse(os.path.lexists(room.path))

    def test_a_brain_cannot_point_its_login_at_another(self):
        other = os.path.join(self.outside.name, "other.json")
        with open(other, "w") as f:
            f.write("the other brain's")
        for script in ('mv "$LOGIN" ~/x', 'rm -f "$LOGIN"', 'ln -sf "%s" "$LOGIN"' % other):
            self.assertNotEqual(self.run_in(script).returncode, 0, script)
        self.assertFalse(os.path.islink(self.login))
        self.room.close()
        os.unlink(self.login)
        os.symlink(other, self.login)
        self.assertRaises(ValueError, seat, self.login)

    def test_one_login_seats_one_brain_at_a_time(self):
        self.assertRaises(seal.Taken, seal.Room, self.room.seat)
        self.room.close()
        self.room = seal.Room(self.room.seat)

    def test_keys_in_the_environment_stay_outside(self):
        with unittest.mock.patch.dict(os.environ, {"SOME_API_KEY": "very-private"}):
            self.assertNotIn("very-private", self.run_in("env").stdout)

    def test_the_door_opens_only_to_the_company(self):
        opens = self.room.door.opens
        self.assertTrue(opens("CONNECT", "Example.com.", "443"))
        self.assertTrue(seal.Door.allows(("*.example.com",), "api.example.com"))
        self.assertFalse(seal.Door.allows(("*.example.com",), "example.org\0.example.com"))
        for given in (("CONNECT", "notexample.com", "443"), ("CONNECT", "api.example.com", "443"), ("CONNECT", "example.org\0.example.com", "443"), ("CONNECT", "a@example.com", "443"), ("CONNECT", "example.com.evil.org", "443"), ("CONNECT", "example.com", "22"), ("GET", "example.com", "443"), ("CONNECT", "127.0.0.1", "443")):
            self.assertFalse(opens(*given), given)
        done = self.run_in("/usr/bin/curl -sS -m 5 https://example.org/")
        self.assertNotEqual(done.returncode, 0)
        self.assertEqual(self.room.door.seen, [("example.org", False)])

    def test_the_door_does_not_lead_back_into_the_house(self):
        for inside in ("127.0.0.1", "192.168.0.10", "10.0.0.1", "169.254.169.254", "100.64.0.1", "::1", "64:ff9b::7f00:1", "::ffff:127.0.0.1", "2002:7f00:1::", "fd00::1"):
            with unittest.mock.patch.object(seal.socket, "getaddrinfo", return_value=[(0, 0, 0, "", (inside, 443))]):
                self.assertRaises(OSError, seal.outside, "example.com")
        with unittest.mock.patch.object(seal.socket, "getaddrinfo", return_value=[(0, 0, 0, "", ("127.0.0.1", 443)), (0, 0, 0, "", ("1.1.1.1", 443))]):
            self.assertEqual(seal.outside("example.com"), "1.1.1.1")

    def test_every_room_is_new_and_leaves_nothing(self):
        other = seal.Room(another(self.outside.name))
        self.assertNotEqual(other.path, self.room.path)
        other.close()
        self.assertFalse(os.path.exists(other.path))
        self.assertTrue(os.path.exists(self.login))


class Settled(unittest.TestCase):
    TRICKS = {"write": "echo x >> S/config", "write with other letters": "echo x >> S/CONFIG", "delete": "/bin/rm -f S/config", "move": "mv S/config S/old", "replace": "echo x > S/new; mv -f S/new S/config",
              "link over": "ln -sf /etc/hosts S/config", "swap the folder": "mv S S2; mkdir S; echo x > S/config", "deeper": "echo x >> S/more/config", "swap a deeper folder": "mv S/more S/m2; mkdir S/more; echo x > S/more/config",
              "permission": "chmod 000 S/config", "swap the room": "mv ~ ~/../x; /bin/rm -rf ~; mkdir ~; mkdir ~/settings; echo x > S/config"}

    def test_a_brain_cannot_change_the_settings_it_was_given(self):
        for what, script in self.TRICKS.items():
            with self.subTest(what), tempfile.TemporaryDirectory() as folder:
                room = seal.Room(another(folder, "/bin/sh", "-c", script.replace("S/", "$HOME/settings/").replace("mv S S2; mkdir S;", "mv $HOME/settings $HOME/S2; mkdir $HOME/settings;") + "; echo new > $HOME/settings/t && mv $HOME/settings/t $HOME/settings/another.json; echo own > $HOME/settings/own; echo done"))
                try:
                    settings = os.path.join(room.path, "settings")
                    os.mkdir(settings + "/more")
                    for path in (settings + "/config", settings + "/more/config"):
                        with open(path, "w") as f:
                            f.write("apps off")
                    said, _ = room.open(stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).communicate(timeout=10)
                    self.assertIn(b"done", said)
                    for path in (settings + "/config", settings + "/more/config"):
                        with open(path) as f:
                            self.assertEqual(f.read(), "apps off")
                    self.assertTrue(os.path.exists(settings + "/own"), "a brain keeps its own notes")
                finally:
                    room.process.stdout.close()
                    room.close()
                with open(room.seat.login) as f:
                    self.assertEqual(f.read(), "new\n", "a renewed login is still kept")


class Broken(unittest.TestCase):
    def test_a_brain_does_not_start_when_the_seal_does_not_hold(self):
        with tempfile.NamedTemporaryFile() as login:
            for rules in ("(version 1)(allow default)", "(version 1)(allow default)(deny file-read-data (subpath (param \"OWNER\")))", "(version 1)(deny default)", "not rules", seal.RULES.replace("(deny signal)\n", ""), seal.RULES.replace("(deny network*)\n", ""), seal.RULES.replace("(deny mach-lookup)\n", "").replace("(deny user-preference-read user-preference-write)\n", "")):
                room = seal.Room(seat(login.name))
                with self.subTest(rules), unittest.mock.patch.object(seal, "RULES", rules):
                    self.assertRaises(seal.Unsealed, room.open)
                    self.assertIsNone(room.process)
                room.close()

    def test_the_owners_own_login_is_not_borrowed(self):
        entry = {"company": "x", "command": ["x"], "program": "/usr/bin", "settings": "X", "hosts": ["x"]}
        with unittest.mock.patch.object(seal, "LOGINS", os.path.join(seal.OWNER, ".local/share/jarvis-tts/logins")):
            self.assertTrue(seal.Seat.read(dict(entry, login=seal.LOGINS + "/x/login.json")))
            for login in ("~/.x/login.json", seal.LOGINS + "/../login.json"):
                with self.assertRaises(ValueError):
                    seal.Seat.read(dict(entry, login=login))

    def test_a_seat_that_opens_the_whole_home_is_refused(self):
        for program in ("/", "~", "/Users"):
            with self.assertRaises(ValueError):
                seal.Seat.read({"company": "x", "command": ["x"], "program": program, "login": "/x", "settings": "X", "hosts": ["x"]})
        with self.assertRaises(ValueError):
            seal.Seat.read({"company": "x", "command": ["x"], "program": "/usr/bin", "login": "/x", "settings": "X", "hosts": []})


class Ending(unittest.TestCase):
    def test_what_a_crash_leaves_is_cleared_and_a_room_in_use_is_not(self):
        login_folder = tempfile.TemporaryDirectory()
        self.addCleanup(login_folder.cleanup)
        crash = ("import os, sys; sys.path.insert(0, sys.argv[1]); import jarvis_seal as seal; seal.LOGINS = '/'; seal.SEATS = sys.argv[2]\n"
                 "seat = seal.Seat.read({'company': 'x', 'command': ['/bin/sh', '-c', 'sleep 60 & wait'], 'program': '/usr/bin', 'login': sys.argv[3], 'settings': 'X', 'hosts': ['x']})\n"
                 "room = seal.Room(seat); quiet = __import__('subprocess').DEVNULL; print(room.open(stdin=quiet, stdout=quiet, stderr=quiet).pid, room.path, flush=True); os._exit(1)")
        with tempfile.TemporaryDirectory(dir=os.path.join(seal.OWNER, ".cache")) as seats, tempfile.NamedTemporaryFile() as login, unittest.mock.patch.object(seal, "SEATS", seats):
            left = subprocess.run([sys.executable, "-B", "-c", crash, BIN, seats, login.name], capture_output=True, text=True, timeout=30)
            pid, path = left.stdout.split()
            deadline = time.time() + 5
            while len(seal.below(int(pid))) < 2 and time.time() < deadline:
                time.sleep(.05)
            family = seal.below(int(pid))
            self.assertTrue(len(family) >= 2 and os.path.exists(path), "the crash must leave something")
            used = seal.Room(another(login_folder.name))
            stranger = os.path.join(seats, "not-a-room")
            os.mkdir(stranger)
            seal.sweep()
            self.assertFalse(any(seal.below(p) for p in family))
            self.assertEqual((os.path.exists(path), os.path.exists(used.path), os.path.exists(stranger)), (False, True, True))
            used.close()
            self.assertEqual(os.listdir(seats), ["not-a-room"])

    def test_a_command_whose_brain_ended_first_ends_too(self):
        with tempfile.TemporaryDirectory(dir=os.path.join(seal.OWNER, ".cache")) as seats, tempfile.NamedTemporaryFile() as login, unittest.mock.patch.object(seal, "SEATS", seats):
            for clear in ("close", "sweep"):
                with self.subTest(clear):
                    command = ("/usr/bin/perl", "-e", "system(qq(rm -rf $ENV{HOME})); exit if fork; use POSIX; setsid; sleep 40")
                    folder = tempfile.TemporaryDirectory()
                    self.addCleanup(folder.cleanup)
                    room, other = seal.Room(seat(login.name, *command)), seal.Room(another(folder.name, *command))
                    room.open(stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL).wait(10)
                    other.open(stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL).wait(10)
                    left, others = seal.locked_in(room.path), seal.locked_in(other.path)
                    self.assertEqual((len(left), len(others)), (1, 1), "the command must outlive its brain")
                    if clear == "close":
                        room.close()
                    else:
                        seal.release(room.held)
                        seal.release(room.claim)
                        seal.sweep()
                    time.sleep(.3)
                    alive = set(seal.running())
                    self.assertEqual((left & alive, others & alive), (set(), others))
                    other.close()

    def test_two_starts_at_once_do_not_trip_each_other(self):
        with tempfile.TemporaryDirectory(dir=os.path.join(seal.OWNER, ".cache")) as seats, tempfile.NamedTemporaryFile() as login, unittest.mock.patch.object(seal, "SEATS", seats):
            with unittest.mock.patch.object(seal.os, "listdir", return_value=["gone.held", ".held"]):
                open(os.path.join(seats, ".held"), "w").close()
                seal.sweep()
            self.assertTrue(os.path.isdir(seats))
            failed = []

            def busy(work):
                try:
                    for _ in range(40):
                        work()
                except Exception as e:
                    failed.append(repr(e))
            hands = [threading.Thread(target=busy, args=(w,)) for w in (seal.sweep, seal.sweep, lambda: seal.Room(seat(login.name)).close())]
            [h.start() for h in hands]
            [h.join() for h in hands]
            self.assertEqual(failed, [])

    def test_a_login_is_free_at_once_even_while_other_programs_start(self):
        with tempfile.NamedTemporaryFile() as login:
            busy = [True]

            def start_programs():
                while busy:
                    subprocess.run(["/usr/bin/true"])
            hands = [threading.Thread(target=start_programs) for _ in range(6)]
            [h.start() for h in hands]
            try:
                for _ in range(1500):
                    seal.release(seal.claim(login.name))
            finally:
                busy.clear()
                [h.join() for h in hands]

    def test_a_number_used_again_by_another_program_is_left_alone(self):
        with tempfile.TemporaryDirectory(dir=os.path.join(seal.OWNER, ".cache")) as seats, unittest.mock.patch.object(seal, "SEATS", seats):
            other = subprocess.Popen(["/bin/sleep", "30"])
            os.mkdir(os.path.join(seats, "old"))
            with open(os.path.join(seats, "old.held"), "w") as f:
                f.write("%d Mon Jan  1 00:00:00 2001" % other.pid)
            seal.sweep()
            time.sleep(.3)
            self.assertIsNone(other.poll())
            self.assertEqual(os.listdir(seats), [])
            other.kill()
            other.wait()

    def test_a_command_still_running_ends_with_its_brain(self):
        with tempfile.NamedTemporaryFile() as login, tempfile.TemporaryDirectory() as proof:
            late = os.path.join(proof, "late")
            child = "import subprocess, sys; subprocess.Popen(['/bin/sh', '-c', 'sleep 2; echo x > ' + sys.argv[1]], start_new_session=True).wait()"
            process = subprocess.Popen([sys.executable, "-c", child, late], start_new_session=True)
            deadline = time.time() + 5
            while len(seal.below(process.pid)) < 3 and time.time() < deadline:
                time.sleep(.05)
            self.assertGreaterEqual(len(seal.end(process.pid)), 3)
            process.wait(5)
            time.sleep(2.5)
            self.assertFalse(os.path.exists(late))


if __name__ == "__main__":
    unittest.main()
