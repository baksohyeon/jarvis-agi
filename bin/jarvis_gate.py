#!/usr/bin/env python3
import errno, hashlib, json, os, re, shlex, socket, subprocess, sys, tempfile, threading, time
from typing import Callable, NamedTuple

SOCKET = os.environ.get("JARVIS_GATE") or os.path.expanduser("~/.local/share/jarvis-tts/gate.sock")
LICENCE_SECONDS, REQUEST_SECONDS, ANSWER_SECONDS, HELD_MOST, REBIND_SECONDS = 300, 1800, 5, 3, 2
GATED_TOOLS = {
    "slack_send_message", "slack_schedule_message", "share_file", "trash_file", "notion-delete-pages", "notion-delete-databases",
    "trash_note", "delete_attachment", "delete_tag", "executeDestructive"}
BREAK, COMMAND_FOLLOWS = re.compile(r"[();<>|&]+"), {
    "then", "do", "else", "elif", "if", "while", "until", "!", "{", "sudo", "env", "xargs", "time", "nohup", "command", "exec", "-exec", "-execdir"}
LOOKS = {
    "[", "cat", "cd", "cut", "echo", "egrep", "fgrep", "file", "grep", "head", "ls", "lsof", "pgrep", "printf", "ps", "pwd", "rg", "sleep", "stat",
    "tail", "test", "tr", "true", "wc"}
RISKY = re.compile(r"\brm\b|\bpush\b|\bsend\b|\bsend-key\b|\bclean\s+-|\brepo\s+delete\b")
YES = re.compile(r"((네|응|그래|yes)[\s,]+)?((모두|전부|다|싹 다)\s*)?(승인|허용|허락)\s*(해|해줘|해 줘|해주세요|하세요|할게|할게요|한다|합니다)?|((네|니|너)가\s*)?(그냥\s*)?((모두|전부|다)\s*)?(승인\s*)?(버튼\s*)?눌러\s*(줘|주세요)?|(yes[\s,]+)?(approve|approved|allow)( (it|that|all|the question|the request))?( please)?", re.I)
NO = re.compile(r"((아니|아니요|no)[\s,]+)?((모두|전부|다)\s*)?(거절|거부|반려|불허)\s*(해|해줘|해 줘|해주세요|하세요|할게|할게요|한다|합니다)?|(no[\s,]+)?(deny|denied|reject)( (it|that|all|the question|the request))?( please)?", re.I)
ALL = re.compile(r"모두|전부|(^|\s)다\s|\ball\b", re.I)


def split(command):
    lexer = shlex.shlex(command.replace("\\\n", " ").replace("\n", " ; "), posix=True, punctuation_chars=True)
    lexer.whitespace_split, lexer.commenters = True, ""
    return list(lexer)


def commands(words):
    at_start, current = True, []
    for word in words + [";"]:
        if BREAK.fullmatch(word):
            if current:
                yield current
            at_start, current = True, []
        elif current and word not in ("-exec", "-execdir") and current[0] != "xargs":
            current.append(word)
        elif word in COMMAND_FOLLOWS or at_start and re.fullmatch(r"\w+=.*", word, re.S):
            if current and word in ("-exec", "-execdir"):
                yield current
            at_start, current = True, []
        else:
            current.append(word)


def after_options(words, with_value):
    i = 0
    while i < len(words) and words[i].startswith("-"):
        i += 2 if words[i] in with_value else 1
    return words[i:]


def is_words(text):
    return len(text.strip()) > 2 and not re.match(r"[\d$`\\\x00-\x1f]", text.strip())


def held(words):
    name, rest = os.path.basename(words[0]), words[1:]
    if name == "rm":
        return any(re.fullmatch(r"-[a-zA-Z]*[rR][a-zA-Z]*|--recursive", w) for w in rest)
    if name == "find":
        return "-delete" in rest
    if name == "git":
        rest = after_options(rest, ("-C", "-c", "--git-dir", "--work-tree"))
        if rest[:1] == ["clean"]:
            flags = "".join(w[1:] for w in rest[1:] if re.fullmatch(r"-[a-zA-Z]+", w))
            return ("f" in flags or "--force" in rest) and "n" not in flags and "--dry-run" not in rest
        return rest[:1] == ["push"] and any(re.match(r"-[a-zA-Z]*[fd]|--force|--delete|--mirror|--prune|[+:]", w) for w in rest[1:])
    if "--help" in rest:
        return False
    if name == "gh":
        return rest[:2] == ["repo", "delete"]
    if name == "orca" and rest[:2] == ["terminal", "send"]:
        texts = [w[7:] for w in rest if w.startswith("--text=")] + [b for a, b in zip(rest, rest[1:]) if a == "--text"]
        return not texts or not all(map(is_words, texts))
    if name == "rex":
        rest = after_options(rest, ("-S", "-s"))
        if rest[:1] == ["send-key"]:
            return True
        return rest[:1] == ["send"] and not is_words(" ".join(after_options(rest[1:], ("-b", "-s", "-S"))))
    return False


def quiet(words):
    kept, i = [], 0
    while i < len(words):
        word, after = words[i], words[i + 1:i + 2]
        if word in (">", ">>", "&>") and after == ["/dev/null"] or word == ">&" and after in (["1"], ["2"]):
            if kept[-1:] in (["1"], ["2"]):
                kept.pop()
            i += 2
        else:
            kept.append(word)
            i += 1
    return kept


def only_looks(command):
    if "$(" in command or "`" in command:
        return False
    try:
        words = quiet(split(command))
    except ValueError:
        return False
    if any(BREAK.fullmatch(w) and set(w) & set("<>") or re.match(r"[A-Za-z_]\w*\+?=|--pre\b|--hostname-bin", w) for w in words):
        return False
    return all(c[0] in LOOKS for c in commands(words))


def held_part(command):
    if "gate.sock" in command:
        return "" if only_looks(command) else "gate.sock"
    try:
        words = split(command)
    except ValueError:
        found = RISKY.search(command)
        return command[found.start():].split("\n")[0] if found else ""
    inner = [b for a, b in zip(words, words[1:]) if re.fullmatch(r"-[a-z]*c", a) or a == "eval"]
    inner += [part for w in words for part in re.findall(r"\$\((.*)\)|`([^`]*)`", w, re.S) for part in part if part]
    here = (" ".join(c) for c in commands(words) if held(c))
    return next(here, "") or next(filter(None, (held_part(part) for part in inner if part != command)), "")


def gated(tool, given):
    return tool.startswith("mcp__") and tool.rsplit("__", 1)[-1] in GATED_TOOLS or tool == "Bash" and bool(held_part(given.get("command", "")))


def verdict(text):
    if text.rstrip().endswith("?"):
        return None
    words = re.sub(r"^(자비스|jarvis)[\s,.!]*", "", text.strip(), flags=re.I).strip(" .,!~")
    choices = {"approve" if YES.fullmatch(w) else "deny" if NO.fullmatch(w) else None for w in re.split(r"[.!]\s+", words)}
    return choices.pop() if len(choices) == 1 else None


def key(tool, given):
    exact = {k: v for k, v in given.items() if k != "description"}
    return hashlib.sha256(json.dumps([tool, exact], sort_keys=True).encode()).hexdigest()


def describe(tool, given):
    if tool != "Bash":
        return tool.split("__")[-1] + "\n" + json.dumps(given, ensure_ascii=False, indent=1)
    extra = {k: v for k, v in given.items() if k not in ("command", "description")}
    part = held_part(given["command"])
    return "\n".join(x for x in ("Bash", "승인할 부분: " + part if part.strip() != given["command"].strip() else "", given["command"], json.dumps(extra, ensure_ascii=False) if extra else "", given.get("description", "")) if x)


class Asked(NamedTuple):
    number: int
    text: str
    at: float


class OwnHeld(NamedTuple):
    number: int
    text: str
    at: float
    run: Callable


class Licensed(NamedTuple):
    until: float


class Gate:
    def __init__(self, on_change=lambda: None, now=time.time):
        self.on_change, self.now, self.lock, self.server = on_change, now, threading.Lock(), None
        self.calls, self.count, self.outcomes = {}, 0, {}
        self.owning, self.closed, self.bound = threading.Lock(), None, None

    @property
    def waiting(self):
        return {which: call for which, call in self.calls.items() if not isinstance(call, Licensed)}

    @property
    def licences(self):
        return {which: call for which, call in self.calls.items() if isinstance(call, Licensed)}

    def expire(self, now):
        self.calls = {which: call for which, call in self.calls.items() if isinstance(call, Licensed) or now - call.at < REQUEST_SECONDS}

    def hold(self, tool, given, run):
        with self.lock:
            now, which = self.now(), key(tool, given)
            self.expire(now)
            if which not in self.waiting:
                if sum(isinstance(call, OwnHeld) for call in self.calls.values()) >= HELD_MOST:
                    return 0
                self.count += 1
                self.calls[which] = OwnHeld(self.count, describe(tool, given), now, run)
            number = self.calls[which].number
        self.on_change()
        return number

    def request(self, tool, given):
        with self.lock:
            now, which = self.now(), key(tool, given)
            self.expire(now)
            call = self.calls.get(which)
            if isinstance(call, Licensed):
                del self.calls[which]
                if call.until > now:
                    return {"allow": True}
                call = None
            if call is None:
                self.count += 1
                call = self.calls[which] = Asked(self.count, describe(tool, given), now)
        self.on_change()
        return {"allow": False, "number": call.number}

    def card(self):
        requests = sorted((call.number, call.text) for call in self.waiting.values())
        return "자비스\n\n" + "\n\n".join("요청 %d · %s" % r for r in requests) if requests else ""

    def text(self):
        with self.lock:
            return self.card()

    def answer(self, yes, shown, every=False):
        with self.lock:
            if not shown or shown != self.card():
                return []
            chosen = sorted(self.waiting.items(), key=lambda item: item[1].number)[:None if every else 1]
            for which, call in chosen:
                del self.calls[which]
                if yes and isinstance(call, Asked):
                    self.calls[which] = Licensed(self.now() + LICENCE_SECONDS)
        self.outcomes.update({call.number: call.run() if yes else None for _, call in chosen if isinstance(call, OwnHeld)})
        self.on_change()
        return [call.number for _, call in chosen]

    def open(self):
        with self.owning:
            if self.closed:
                return
            self.closed = threading.Event()
        threading.Thread(target=self.keep, args=(self.closed,), daemon=True).start()
        self.claim(self.closed)

    def keep(self, closed):
        while not closed.wait(REBIND_SECONDS):
            try:
                self.claim(closed)
            except OSError as e:
                print("gate: %r" % e, file=sys.stderr, flush=True)

    def claim(self, closed):
        with self.owning:
            if closed.is_set() or self.server and inode(SOCKET) == self.bound or answered(SOCKET):
                return
            if os.path.exists(SOCKET):
                os.unlink(SOCKET)
            server = socket.socket(socket.AF_UNIX)
            server.bind(SOCKET)
            os.chmod(SOCKET, 0o600)
            server.listen(8)
            old, self.server, self.bound = self.server, server, inode(SOCKET)
            if old:
                old.close()
            threading.Thread(target=self.serve, args=(server,), daemon=True).start()

    def serve(self, server):
        while True:
            try:
                caller = server.accept()[0]
            except OSError:
                return
            threading.Thread(target=self.talk, args=(caller,), daemon=True).start()

    def talk(self, caller):
        with caller:
            try:
                caller.settimeout(ANSWER_SECONDS)
                line = caller.makefile("r", encoding="utf-8").readline()
                if not line:
                    return
                call = json.loads(line)
                caller.sendall((json.dumps(self.request(call["tool"], call["given"])) + "\n").encode())
            except (OSError, ValueError, KeyError, TypeError, AttributeError) as e:
                print("gate: %r" % e, file=sys.stderr, flush=True)

    def close(self):
        with self.owning:
            if self.closed:
                self.closed.set()
            if self.server:
                self.server.close()
            self.server = self.closed = None


def inode(path):
    try:
        return os.stat(path).st_ino
    except FileNotFoundError:
        return None


def answered(path):
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(ANSWER_SECONDS)
        try:
            s.connect(path)
        except (ConnectionRefusedError, FileNotFoundError):
            return False
        except OSError as e:
            return e.errno != errno.ENOTSOCK
    return True


def decide(call):
    tool, given = call["tool_name"], call["tool_input"]
    if not gated(tool, given):
        return None
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(ANSWER_SECONDS)
        s.connect(SOCKET)
        s.sendall((json.dumps({"tool": tool, "given": given}) + "\n").encode())
        answer = json.loads(s.makefile("r", encoding="utf-8").readline())
    if answer["allow"] is True:
        return "allow", "The boss approved exactly this call."
    return "deny", ("Not run yet. This is request %d and it is now on the boss's screen. Tell them in one short sentence what it does and "
                    "that they can say approve or deny, then end your turn or go on with other work. Do not try another way. "
                    "When they approve, a message starting with (app) tells you to make exactly the same call again." % answer["number"])


def main():
    try:
        found = decide(json.load(sys.stdin))
    except (OSError, ValueError, KeyError, TypeError) as e:
        print("Not run: this call needs the boss's approval, but the Jarvis approval socket gave no answer (%s), so restart Jarvis and try again." % type(e).__name__, file=sys.stderr)
        sys.exit(2)
    if found:
        print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": found[0], "permissionDecisionReason": found[1]}}))


def test():
    assert verdict("approve. Approve the question.") == "approve" and verdict("승인. 승인해줘") == "approve"
    assert verdict("승인. 거절") is None and verdict("승인. 그런데 이게 뭐야") is None
    morning = 'S=$(orca terminal read --terminal $T); if true; then orca terminal send --terminal $T --enter; fi'
    for command in (morning, "git push --force", "git -C x push origin +main", "git push origin :old", "rm -rf x", 'orca terminal send --terminal t --text "1"',
                    'orca terminal send --text "$X" --terminal t', "rex send-key -b x enter", "rm \\\n -rf build", "rm 'R&D' -r", "git -C 'R&D' push -f", "bash -c 'rm -r x'", 'echo "$(rm -r x)"', "find . -name x -exec rm -r {} +",
                    "ls | xargs rm -rf", "find build -delete", "X=1 rm -r x", "sudo rm -r x", "echo it's; rm -r x", "rm -f -r x", "cd a && rm --recursive b", "rex send -b x 1", "nc -U gate.sock",
                    "git clean -fdx", "git -C x clean -d --force", "gh repo delete me/x --yes", "cd a && gh repo delete", "echo it's; git clean -fd", "echo it's; gh repo delete me/x"):
        assert gated("Bash", {"command": command}), command
    for command in ("git push", "git -C x push origin main", 'orca terminal send --terminal t --text "오늘 출근했습니다" --enter',
                    "orca terminal send --help", "git stash push", "git commit -m 'fix push -f'", "git log --grep=push", "git rm -r --cached dist", "echo rm -r x",
                    "rex split --json -- claude 'fix the send button'", "orca worktree create --prompt 'then send 1'", "cat send.lua", "git push -u origin main", "rex send -b x 'please check the tests'", "git status", "orca terminal read --terminal x", "rm one.txt", "rex capture -b x", "ls -r",
                    "git clean -n", "git clean -ndf", "git clean --dry-run -f", "gh repo view me/x", "gh repo delete --help", "gh pr create --title 'repo delete'", "echo it's clean"):
        assert not gated("Bash", {"command": command}), command
    for command in ("lsof -U | grep gate.sock; grep -n SOCKET jarvis_gate.py | head -5; ps -axo pid,command | grep -E 'bin/jarvis --alone|converse'",
                    "pgrep -fl 'bin/jarvis --alone|converse'; ls -l ~/x/gate.sock; tail -n 20 conversation.log", "ls -l gate.sock 2>/dev/null",
                    "lsof -U 2>&1 | grep -c gate.sock", "stat gate.sock && echo 'rm -r x'"):
        assert not gated("Bash", {"command": command}), command
    for command in ("rm gate.sock", "mv x gate.sock", "echo y > gate.sock", "ls gate.sock | xargs rm", "F=gate.sock; nc -U $F", "nc -U $(ls gate.sock)",
                    "echo `nc -U gate.sock`", "echo '{}' | nc -U gate.sock", "find . -name gate.sock -delete", "python3 -c 'open(\"gate.sock\")'", "bash -c 'ls gate.sock'",
                    "ls gate.sock; rm -r x", "rg --pre sh gate.sock", "cat <(nc -U gate.sock)", "PATH=. ls gate.sock", "ls gate.sock 'unclosed"):
        assert gated("Bash", {"command": command}), command
    for server in ("claude_ai_Slack", "plugin_engineering_slack", "my__slack"):
        assert gated("mcp__%s__slack_send_message" % server, {}), server
        assert not gated("mcp__%s__slack_send_message_draft" % server, {}) and not gated("mcp__%s__slack_read_channel" % server, {}), server
    for tool in ("plugin_engineering_notion__notion-delete-pages", "claude_ai_Google_Drive__trash_file", "bear__trash_note", "atlassian__executeDestructive"):
        assert gated("mcp__" + tool, {}), tool
    assert not gated("mcp__atlassian__executeRead", {}) and not gated("trash_file", {})
    for words, wanted in (("승인.", "approve"), ("모두 승인", "approve"), ("자비스, 승인해 줘", "approve"), ("Approve it.", "approve"), ("거절해", "deny"),
                          ("승인 대기가 뭐야?", None), ("무슨 허용?", None), ("승인?", None), ("승인했어", None), ("승인했어?", None), ("Approve all?", None), ("네, 승인", "approve"), ("니가 눌러", "approve"), ("네가 승인 버튼 눌러.", "approve"), ("누르지 마", None), ("뭘 눌러?", None), ("승인하세요", "approve"), ("Yes, approve", "approve"), ("승인하지 마", None), ("그거 승인된 거야?", None), ("응", None)):
        assert verdict(words) == wanted, words
    long = describe("Bash", {"command": "echo a\n" * 30 + "git push --force origin main"})
    assert long.startswith("Bash\n승인할 부분: git push --force origin main\n"), "what is held comes first"
    clock, changes = [0], []
    g = Gate(lambda: changes.append(1), lambda: clock[0])
    push, other = {"command": "rm -r a", "description": "a"}, {"command": "rm -r b"}
    assert not g.request("Bash", push)["allow"] and not g.request("Bash", dict(push, description="b"))["allow"]
    assert len(g.waiting) == 1 and g.count == 1, "the same call asks once"
    assert not g.answer(True, "something else") and g.waiting, "only what is shown can be approved"
    assert g.answer(True, g.text()) == [1] and not g.text()
    assert not g.request("Bash", other)["allow"], "a licence is for one exact call"
    assert g.request("Bash", push)["allow"] and not g.request("Bash", push)["allow"], "a licence works once"
    g.answer(False, g.text())
    g.answer(True, g.text())
    clock[0] = LICENCE_SECONDS + 1
    assert not g.request("Bash", push)["allow"], "a licence runs out"
    g = Gate()
    g.request("Bash", push)
    results = []
    shown = g.text()
    hands = [threading.Thread(target=lambda: results.append(g.answer(True, shown))) for _ in range(8)]
    [h.start() for h in hands], [h.join() for h in hands]
    assert [r for r in results if r] == [[1]], "eight clicks at once are one approval"
    both = Gate()
    both.request("Bash", push)
    seen = both.text()
    both.request("Bash", other)
    assert not both.answer(True, seen, every=True) and len(both.waiting) == 2, "a request that came after the card is not approved with it"
    assert both.answer(True, both.text(), every=True) == [1, 2]
    calls = []
    hands = [threading.Thread(target=lambda: calls.append(g.request("Bash", push)["allow"])) for _ in range(8)]
    [h.start() for h in hands], [h.join() for h in hands]
    assert calls.count(True) == 1, "eight calls at once use one licence"
    global SOCKET, REBIND_SECONDS
    real, SOCKET = SOCKET, os.path.join(tempfile.mkdtemp(dir="/tmp"), "g")
    pause, REBIND_SECONDS = REBIND_SECONDS, .02

    def reaches(gate):
        before = gate.count
        for _ in range(200):
            try:
                decide({"tool_name": "Bash", "tool_input": {"command": "rm -r probe%d" % before}})
            except (OSError, ValueError):
                pass
            if gate.count > before:
                return True
            time.sleep(.02)
        return False

    def listener():
        s = socket.socket(socket.AF_UNIX)
        s.bind(SOCKET)
        s.listen(64)
        return s

    try:
        first, second = Gate(), Gate()
        with listener():
            pass
        first.open()
        assert reaches(first), "a socket nobody answers is taken over"
        mine = inode(SOCKET)
        second.open()
        time.sleep(.1)
        assert inode(SOCKET) == mine and not second.server and reaches(first), "a live socket is left alone"
        second.close()
        os.unlink(SOCKET)
        assert reaches(first), "a removed socket is made again"
        os.unlink(SOCKET)
        with listener():
            pass
        assert reaches(first), "a dead socket left in its place is replaced"
        os.unlink(SOCKET)
        with listener() as other:
            theirs = inode(SOCKET)
            time.sleep(.1)
            assert inode(SOCKET) == theirs, "another live server keeps its socket"
        assert reaches(first), "it is taken back once the other one ends"
        first.close()
        os.unlink(SOCKET)
        time.sleep(.1)
        assert not os.path.exists(SOCKET), "a closed gate stays closed"
        g = Gate()
        g.open()
        call = {"tool_name": "Bash", "tool_input": push}
        assert decide(call)[0] == "deny" and g.answer(True, g.text()) and decide(call)[0] == "allow"
        assert decide({"tool_name": "Bash", "tool_input": {"command": "ls"}}) is None
        g.close()
        os.unlink(SOCKET)
        os.rmdir(os.path.dirname(SOCKET))
        try:
            decide(call)
            raise AssertionError("no app means no permission")
        except OSError:
            pass
        done = subprocess.run([sys.executable, "-B", os.path.abspath(__file__)], input=json.dumps(call), capture_output=True, text=True, env=dict(os.environ, JARVIS_GATE=SOCKET), timeout=30)
        assert done.returncode == 2 and not done.stdout and len(done.stderr.splitlines()) == 1 and "Traceback" not in done.stderr, done.stderr
    finally:
        SOCKET, REBIND_SECONDS = real, pause


if __name__ == "__main__":
    test() if "--test" in sys.argv else main()
