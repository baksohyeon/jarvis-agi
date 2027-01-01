import ast, json, os, random, re, shlex, subprocess, sys, tempfile, threading, time, uuid, difflib, unicodedata, shutil
import jarvis_acp, jarvis_approve, jarvis_desk, jarvis_gate, jarvis_seal, jarvis_spare, jarvis_state
from jarvis_state import AgentQuestion, BrainQuestion, NoCard, Request, Turn, Written

HERE = os.path.dirname(os.path.realpath(__file__))
HOME = os.path.dirname(HERE)
CONVERSE = os.path.join(HERE, "converse")
OWN_ACCOUNT = os.path.expanduser("~/.local/share/jarvis-tts/claude")


def account(folder=OWN_ACCOUNT, project=HOME):
    try:
        with open(os.path.join(folder, ".claude.json"), encoding="utf-8") as f:
            known = json.load(f)
        return folder if known.get("oauthAccount") and known["projects"][project]["hasTrustDialogAccepted"] else None
    except (OSError, ValueError, KeyError, TypeError):
        return None


def sessions(folder):
    return os.path.join(folder or os.path.expanduser("~/.claude"), "projects", re.sub(r"[^A-Za-z0-9]", "-", HOME))


HOLOGRAM = os.path.expanduser("~/.local/share/jarvis-tts/hologram")
LOG = os.path.expanduser("~/Library/Logs/jarvis.log")
LAPS = os.path.expanduser("~/.local/share/jarvis-tts/latency.jsonl")
MAX_LOG_BYTES = 1000000
MAX_RESTARTS = 5
RESTART_SECONDS = 600
TMUX_SECONDS = 20
SLOW_SECONDS = 3
MAX_WATCH_FAULTS = 3
HELPER_SILENT_SECONDS, HELPER_TRAIL_SECONDS = 1800, 10
BEAT_SECONDS, ERRAND_BEAT_SECONDS = 3 * 3600, 1800
PERSONA_BYTES = 16000
PERSONA = os.path.expanduser("~/.local/share/jarvis-tts/persona.md")
ERRANDS = os.path.expanduser("~/.local/share/jarvis-tts/beads")
errands_seen, errands_reading = {}, threading.Lock()
AWAY_SECONDS = 600
LAB = os.path.join(HOME, "bin", "lab")
SETTINGS = json.dumps({
    "hooks": {"UserPromptSubmit": [{"hooks": [{"type": "command", "command": shlex.quote(os.path.join(HERE, "jarvis-now")), "timeout": 3}]}],
              "SessionStart": [{"matcher": "compact", "hooks": [{"type": "command", "command": shlex.quote(os.path.join(HERE, "jarvis-facts")), "timeout": 15}]}],
              "PreToolUse": [{"matcher": "Bash|mcp__.*", "hooks": [{"type": "command", "command": "%s || exit 2" % shlex.quote(os.path.join(HERE, "jarvis_gate.py")), "timeout": 60}]}]},
    "promptSuggestionEnabled": False,
    "voice": {"enabled": True, "mode": "tap"}, "language": "korean",
    "permissions": {"allow": ["Bash(bin/look:*)", "Bash(bin/lab:*)", "Bash(%s:*)" % LAB]}})
SEEN_SECONDS = 1
KOREAN = {
    "Pardon, boss?": "다시 말씀해 주시겠습니까, 보스?",
    "Do you mean the agent on the card, boss?": "카드에 있는 에이전트 말씀이십니까, 보스?", "Say it once more.": "한 번 더 말씀해 주세요.",
    "Yes, boss?": "네, 보스?", "At your service.": "대령했습니다.", "I'm here, boss.": "여기 있습니다, 보스.", "Go ahead, boss.": "말씀하세요, 보스.",
    "Checking your calendar, boss.": "일정을 확인하고 있습니다.", "Looking through Slack, boss.": "슬랙을 살펴보고 있습니다.", "Checking Jira, boss.": "지라를 확인하고 있습니다.",
    "Looking in Notion, boss.": "노션을 찾아보고 있습니다.", "Searching the web, boss.": "웹에서 찾고 있습니다.", "One moment, boss.": "잠시만요, 보스.",
    "I need your word on this one, boss.": "이건 보스의 승인이 필요합니다.", "Say approve or deny.": "승인이나 거절이라고 말씀해 주세요.",
    "One of my own approvals is still open, boss.": "제 승인 요청이 아직 열려 있습니다, 보스.",
    "Let me see, boss.": "어디 보겠습니다, 보스.", "Bear with me, boss.": "조금만 참아 주십시오, 보스.",
    "Allow me a moment.": "잠시 시간을 주십시오.", "Let me think, boss.": "생각 좀 해 보겠습니다, 보스.",
    "Still on it, boss.": "아직 처리 중입니다, 보스.", "Still digging, boss.": "아직 파고드는 중입니다, 보스.",
    "A little longer, if you please.": "조금만 더 시간을 주십시오.", "The wheels are still turning, boss.": "바퀴는 아직 돌아가고 있습니다, 보스.",
}
STRANGER = "I do not know your voice yet, boss. Please click to approve."
LOST = "I may have missed that, boss."
KOREAN[STRANGER] = "아직 보스 목소리를 모릅니다. 승인은 눌러 주세요."
PRESS = "Please click to approve, boss."
KOREAN[PRESS] = "승인은 눌러 주세요, 보스."
KOREAN[LOST] = "방금 말씀을 놓쳤을 수 있습니다, 보스."
BRIDGES = (("calendar", "Checking your calendar, boss."), ("Slack", "Looking through Slack, boss."), ("Atlassian", "Checking Jira, boss."),
           ("Notion", "Looking in Notion, boss."), ("Web", "Searching the web, boss."), ("", "One moment, boss."))
FILLERS = ("Let me see, boss.", "Bear with me, boss.", "Allow me a moment.", "Let me think, boss.")
FILLER_SECONDS = 2.2
PROGRESS = ("Still on it, boss.", "Still digging, boss.", "A little longer, if you please.", "The wheels are still turning, boss.")
PROGRESS_SECONDS = (12, 12, 45, 90)
HINT_SECONDS = (4, 6, 9, 14, 20)
PARDON = "Pardon, boss?"
NO_ANSWER = "답을 받지 못했습니다. 다시 말씀해 주세요"
MUTED_MICROPHONE = "마이크가 꺼져 있습니다. 켜면 다시 듣습니다"
FOLLOW_SECONDS = 45
RESTING = ("", "waking", "standby")
HEARING_SECONDS = 90
WAKING_SECONDS = 180
STALL_SECONDS = 20
WAKE = re.compile(r"(헤이|저기|야|hey|okay|ok)?[ ,]*((?<![가-힣])|(?<=야))([자차짜쟈챠재제저져][ ]?[비삐피빗뷔]|잡이|짭이)[ ]?[스쓰수쑤즈슈]+(야|님|아|씨)?(?![가-힣])[ ,.!?~]*"
                  r"|((hey|okay|ok)[ ,]*)?\b(jarvis|jervis|javis|jarvus)\b[ ,.!?~]*", re.I)
QUIET_SECONDS = 60
BEAR = json.dumps({"mcpServers": {"bear": {"command": "/Applications/Bear.app/Contents/MacOS/bearcli", "args": ["mcp-server"]}}} if os.path.exists("/Applications/Bear.app/Contents/MacOS/bearcli") else {"mcpServers": {}})
STOP = re.compile(r"^(자비스[ ,]*)?(그만\s*(해|해줘|해 줘|하세요|좀)?|멈춰\s*(줘)?|스톱|조용|조용히 해|닥쳐|됐어|stop|stop it|quiet|be quiet|shut up|cancel)[ .!]*$", re.I)

# Ending the talk puts him in standby; STOP only silences him and he stays listening.
FAREWELL = re.compile(r"^((자비스|그래|이제|오케이|okay|ok)[ ,.]*)*((대화\s*)?(종료|끝)\s*(해|해줘|해 줘|하자|할게)?|잘\s*자|대기\s*(해|해줘|모드)|good\s*night|good\s*bye|bye|go to sleep|stand\s*by)[ .!~]*$", re.I)


# Claude Code's dictation sends the microphone to a cloud recogniser, without the echo canceller. This Mac's
# own recogniser does the captions and the text; JARVIS_DICTATION=1 brings dictation back.
DICTATION = os.environ.get("JARVIS_DICTATION") == "1"


def korean_part(text):
    found = re.search(r"(?ms)^\s*KO:\s*(.+?)(?=^\s*---+\s*$|\Z)", text)
    return " ".join(found[1].split()) if found else ""


def open_question(screen):
    return bool(QUESTION.search(screen)) and not jarvis_approve.ready_for_words(screen)


def read_errands(errands):
    env = dict({k: v for k, v in os.environ.items() if k != "BEADS_DIR"}, **jarvis_desk.BD_ENV)

    def some(*args):
        return json.loads(subprocess.run(["bd", "-C", errands, *args, "--json", "--limit", "1"], capture_output=True, text=True, env=env, stdin=subprocess.DEVNULL, timeout=10, check=True).stdout)

    seconds = BEAT_SECONDS
    try:
        if some("ready") or some("list", "--status", "in_progress"):
            seconds = ERRAND_BEAT_SECONDS
        errands_seen[errands] = (time.time(), seconds)
        jarvis_desk.back_up(errands)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"errands unreadable: {error}", file=sys.stderr, flush=True)
    finally:
        errands_seen[errands] = (time.time(), seconds)
        errands_reading.release()


def beat_seconds(errands):
    at, seconds = errands_seen.get(errands, (0, BEAT_SECONDS))
    if time.time() - at > 60 and errands_reading.acquire(blocking=False):
        threading.Thread(target=read_errands, args=(errands,), daemon=True).start()
    return seconds


def early_part(screen):
    rules = [m.start() for m in re.finditer(r"(?m)^─{20,}", screen)]
    talk = screen[:rules[-2]] if len(rules) > 1 else screen
    asked = max([m.start() for m in re.finditer(r"(?m)^❯ \S", talk)] or [0])
    found = re.search(r"(?ms)^⏺ (?!\S+\()(.+?)^\s*KO:", talk[asked:])
    return " ".join(found[1].split()) if found and "⏺" not in found[1] else ""


def early_korean(screen):
    """The KO: line of the reply still being written, once it has as many sentences as the English before it."""
    english = early_part(screen)
    found = english and re.search(r"(?ms)^\s*KO:[ \t]*(.+?)(?=^\s*$|^\s*---|^\s*[─✻]|\Z)", screen[screen.rfind("\n⏺ "):])
    korean = " ".join(found[1].split()) if found else ""
    count = lambda text: len(re.findall(r"[.!?](?=\s|$)", text))
    return korean if korean.endswith((".", "!", "?")) and count(korean) >= count(spoken_part(english)) else ""


def recording(screen):
    prompt = screen[max(screen.rfind("\n❯"), 0):]
    return bool(re.search(r"\A\n?❯.*[▁▂▃▄▅▆▇█]|● ?REC\b|tap (again )?to (stop|send)", prompt))


def queued(screen):
    return [" ".join(m[1].split()) for m in re.finditer(r"(?m)^❯ (.+(?:\n(?!❯|\s*⎿).+)*)\n\s*⎿\s+Queued", screen)]


def spoken_part(text):
    text = re.split(r"(?m)^\s*(?:---+\s*$|KO:)", text)[0]
    text = "\n".join(l for l in text.splitlines() if re.search(r"[A-Za-z]", l) or not re.search(r"[가-힣]", l))
    return re.sub(r"[ \t]+", " ", re.sub(r"[ㄱ-ㆎ가-힣]+", "", text)).strip()


IRON_MAN = re.compile(r"i\s*(am|'?m)\s*iron\s*man|아이\s*[엠앰]\s*아이언\s*맨|(나는|난|내가)\s*아이언\s*맨", re.I)


BEFORE = r"(?:(?:자비스야?|이거|이걸|그거|그걸|저거|화면|모델|좀|조금|더|다|다시|한번|전부|모두|천천히|빨리|please|now|make|just|can you|the model|it)[\s,]*)*"
AFTER = r"(?:\s*(?:해|줘|봐|보자|보여|주세요|놔|돌려|it|that|this|the model|bigger|smaller|around|please|now|a bit))*[\s.!~]*"


def lap_record(lap, said):
    if not {"sent", "answer"} <= lap.keys() or not ("typed" in lap or {"speech", "heard"} <= lap.keys()):
        return None
    began = lap["typed"] if "typed" in lap else lap["heard"] - lap.get("wait", 0)
    found = {"at": int(said), "kind": "typed" if "typed" in lap else "voice"}
    if "typed" not in lap:
        found.update(talk=began - lap["speech"], recognise=lap.get("wait", 0))
    found.update(deliver=lap["sent"] - lap.get("heard", began), brain=lap["answer"] - lap["sent"], voice=said - lap["answer"], felt=said - began)
    if "filler" in lap:
        found["filler"] = lap["filler"] - lap["sent"]
    return {key: value if isinstance(value, (int, str)) else round(value, 2) for key, value in found.items()}


def order_of(words):
    return re.compile(BEFORE + "(?:" + words + ")" + AFTER, re.I)


GESTURES = (
    (order_of(r"분해|펼쳐|벌려|explode|take it apart|break it down"), {"explode": 1.3}),
    (order_of(r"합쳐|조립|원래대로|다시 모아|put it (?:back )?together|assemble"), {"explode": 0, "restore": True}),
    (order_of(r"크게|확대|키워|bigger|enlarge|zoom in"), {"scale": 1.6}),
    (order_of(r"작게|축소|줄여|smaller|shrink|zoom out"), {"scale": .62}),
    (order_of(r"돌려|회전|spin|rotate"), {"spin": 1.6}),
    (order_of(r"손으로 (?:할래?|만질래?|움직일래?|할게|만질게)|손 인식 켜|hand control|use my hands"), {"hands": True}),
    (order_of(r"손 인식 꺼|카메라 꺼|hands off"), {"hands": False}),
    (order_of(r"(?:작업실|홀로그램|화면|워크스페이스|이거|다)?\s*(?:닫아|치워|꺼 ?줘)|close (?:it|the lab|the workspace)|clear (?:it|the (?:lab|table))"), {"close": True}),
)
WAKE_UP = re.compile(r"(아빠|아버지|주인님?) ?(왔|왓|집)|(일어나|기상)|daddy'?s home|wake up", re.I)


def gesture(text):
    return next((order for words, order in GESTURES if words.fullmatch(text.strip())), None)


def lab(order):
    if subprocess.run(["pgrep", "-f", "Jarvis Lab.app/Contents/MacOS/lab"], capture_output=True).returncode:
        return False
    return subprocess.run([LAB, json.dumps(order)], capture_output=True, stdin=subprocess.DEVNULL, timeout=10).returncode == 0


def named(text):
    first, _, rest = text.partition(" ")
    letters = lambda word: unicodedata.normalize("NFD", word)
    alike = difflib.SequenceMatcher(None, letters(first.rstrip("야아.,!?")), letters("자비스")).ratio()
    return "자비스 " + (rest if alike >= .6 else text)


def called(text):
    found = WAKE.search(text)
    if not found:
        return None
    return " ".join((text[:found.start()] + " " + text[found.end():]).split())


def replies(entry):
    if entry.get("type") != "assistant" or entry.get("isSidechain"):
        return []
    content = entry.get("message", {}).get("content") or []
    return [c["text"] for c in content if isinstance(c, dict) and c.get("type") == "text" and c["text"].strip()]


def asked(entry):
    queued = entry.get("attachment") or {}
    if queued.get("type") == "queued_command":
        source, said = queued, queued.get("prompt")
    elif entry.get("type") == "user" and not any(entry.get(k) for k in ("isMeta", "isSidechain", "isCompactSummary")):
        source, said = entry, entry.get("message", {}).get("content")
    else:
        return None
    human = (source.get("origin") or {}).get("kind", "human") == "human"
    return said if human and isinstance(said, str) and not said.startswith(("<", "[")) else None


def squash(text):
    return "".join(text.split())


def bridge(entry):
    content = entry.get("message", {}).get("content") if entry.get("type") == "assistant" and not entry.get("isSidechain") else None
    names = [c["name"] for c in content or [] if isinstance(c, dict) and c.get("type") == "tool_use" and c["name"] != "ToolSearch"]
    return next(line for key, line in BRIDGES if key in names[0]) if names else None


def pictured(text, image):
    return ("%s [image: %s]" % (text, image)).strip() if image else text


def noted(text, image):
    return (text + " (이미지)").strip() if image else text


def tmux(*args, check=True):
    return subprocess.run(("tmux", "-L", "jarvis", "-f", "/dev/null") + args, capture_output=True, text=True, timeout=TMUX_SECONDS,
                          stdin=subprocess.DEVNULL, check=check).stdout


QUESTION = re.compile(r"Do you want to|❯\s*1\.|Enter to (select|confirm)")


class Brain:
    def __init__(self, on_reply, on_error, on_bridge=lambda text: None, on_asked=lambda entry: None, on_bell=lambda text: None, gate=None):
        self.on_bridge, self.on_asked, self.beating = on_bridge, on_asked, False
        self.more = False
        self.block, self.session, self.on_reply, self.on_error = None, None, on_reply, on_error
        self.recording, self.typed, self.mark, self.hands = False, [], 0, threading.RLock()
        self.owed = []
        self.subs, self.side = {}, ""
        self.spare = jarvis_spare.Spare(self.spared, on_error, on_bell)

    def spared(self, text, more):
        self.more, self.beating = more, False
        self.on_reply(text)

    def alive(self):
        return bool(self.block) and tmux("list-panes", "-t", self.block, "-F", "#{pane_dead}", check=False).strip() == "0"

    def open(self):
        with self.hands:
            if not self.alive():
                self._open()

    @staticmethod
    def notes_ready():
        notes = os.path.join(HOME, "jarvis-notes.md")
        if not os.path.exists(notes):
            shutil.copyfile(os.path.join(HOME, "jarvis-notes.template.md"), notes)

    @staticmethod
    def keep_notes():
        with open(os.path.join(HOME, "jarvis-notes.md"), "rb") as f:
            now = f.read()
        folder = os.path.expanduser("~/.local/share/jarvis-tts/notes-backup")
        os.makedirs(folder, mode=0o700, exist_ok=True)
        kept = sorted(os.listdir(folder))
        if kept:
            with open(os.path.join(folder, kept[-1]), "rb") as f:
                if f.read() == now:
                    return
        with open(os.path.join(folder, time.strftime("%Y-%m-%d-%H%M%S.md")), "wb") as f:
            f.write(now)

    def _open(self):
        self.notes_ready()
        try:
            self.keep_notes()
        except OSError as e:    # a backup that fails must not keep the brain shut
            self.on_error("메모 백업에 실패했습니다: %s" % e)
        self.session = session = str(uuid.uuid4())
        persona = "".join(open(os.path.join(HOME, f), encoding="utf-8").read() + "\n" for f in ("jarvis.md", "jarvis-notes.md")) + jarvis_desk.recalled(self.on_error)
        size = len(persona.encode())
        if size > PERSONA_BYTES:
            self.on_error("인격 글과 메모와 기억이 %d바이트로 한도 %d바이트를 넘었습니다. 세션마다 통째로 실리니 jarvis-notes.md나 기억(bin/jarvis-facts)을 줄여 주세요" % (size, PERSONA_BYTES))
        with open(os.open(PERSONA, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
            f.write(persona)
        os.chmod(PERSONA, 0o600)
        tmux("kill-server", check=False)
        env = [x for k in ("REX_BLOCK", "REX_SERVER", "REX_SESSION", "CLAUDECODE", "BEADS_DIR") for x in ("-u", k)]
        own = account()
        env += ["CLAUDE_CONFIG_DIR=" + own] if own else []
        tmux("new-session", "-d", "-s", "brain", "-x", "220", "-y", "70", "-c", HOME, "env", *env, "CLAUDE_CODE_ENABLE_PROMPT_SUGGESTION=false", *("%s=%s" % pair for pair in jarvis_desk.BD_ENV.items()), "claude", "--model", "sonnet", "--effort", "low",
             "--setting-sources", "", "--disallowedTools", "AskUserQuestion", "--permission-mode", "auto", "--settings", SETTINGS, "--mcp-config", BEAR, "--session-id", session, "--append-system-prompt-file", PERSONA)
        self.block, self.recording = "brain", False
        threading.Thread(target=self.follow, args=(os.path.join(sessions(own), session + ".jsonl"), session), daemon=True).start()
        deadline = time.time() + 30
        while "❯" not in (shown := self.screen()) or "trust this folder" in shown.lower():
            if "trust this folder" in shown.lower():
                raise RuntimeError("두뇌가 이 폴더를 아직 신뢰하지 않습니다. 터미널에서 %s 폴더로 가서 두뇌를 한 번 실행하고 신뢰를 골라 주세요" % HOME)
            if time.time() > deadline:
                raise RuntimeError("두뇌가 준비되지 않았습니다. 터미널에서 tmux -L jarvis attach 로 확인해 주세요")
            time.sleep(.3)
        time.sleep(.5)

    def waiting(self):
        return open_question(self.screen())

    def early(self):
        return early_part(self.screen())

    def early_korean(self):
        return early_korean(self.screen())

    def question(self):
        return None if self.spare.busy else jarvis_approve.dialog(self.screen())

    def answer(self, asked, yes):
        with self.hands:
            if self.question() != asked:
                return False
            tmux("send-keys", "-t", self.block, *(("1",) if yes else ("Escape",)))
            return True

    def ask(self, text, kind="voice"):
        since = self.spare.span
        if self.spare.needed():
            if kind != "heartbeat":
                self.halt()
                self.spare.ask(text, since)
            return True
        with self.hands:
            return since is not self.spare.span or self._ask(text, kind)

    def _ask(self, text, kind):
        self.open()
        if self.waiting():
            return False
        if self.recording:
            self.drop()
            time.sleep(.3)
        if self.prompt():
            tmux("send-keys", "-t", self.block, "C-u")
        tmux("send-keys", "-t", self.block, "-l", "(%s) " % kind + " ".join(text.split()))
        self.until(lambda: self.prompt().startswith("(%s)" % kind), .5)
        for tries in range(4):
            if self.waiting():
                return tries > 0
            tmux("send-keys", "-t", self.block, "Enter")
            if self.until(lambda: self.waiting() or not self.prompt(), .4):
                return True
        if self.until(lambda: self.waiting() or not self.prompt(), SLOW_SECONDS):
            return True
        tmux("send-keys", "-t", self.block, "C-u")
        return False

    @staticmethod
    def until(true, seconds):
        end = time.time() + seconds
        while not true():
            if time.time() > end:
                return False
            time.sleep(.02)
        return True

    def prompt(self):
        lines = [l[1:].strip() for l in self.screen().splitlines() if l.startswith("❯")]
        return "" if not lines or lines[-1].startswith(("Try ", "Press up to edit queued")) else lines[-1].strip("▁▂▃▄▅▆▇█ ")

    def screen(self):
        return tmux("capture-pane", "-p", "-t", self.block, check=False) if self.block else ""

    def dictating(self):
        return recording(self.screen())

    def dictate(self):
        if not DICTATION:
            return
        with self.hands:
            if not self.alive() or self.waiting() or self.dictating():
                return
            if self.prompt():
                tmux("send-keys", "-t", self.block, "C-u")
            self.mark = len(self.typed)
            tmux("send-keys", "-t", self.block, "-l", " ")
            self.recording = True

    def hearing(self):
        """The words dictated so far, over as many lines of the input box as they fill."""
        shown = self.prompt() if self.recording else ""
        if not shown:
            return ""
        screen = self.screen()
        first, *rest = screen[max(screen.rfind("\n❯"), 0):].lstrip("\n")[1:].split("\n")
        for line in rest:
            if not line.startswith("  ") or line.lstrip().startswith("─"):
                break
            first += " " + line.strip()
        return " ".join(first.split()).strip("▁▂▃▄▅▆▇█ ") or shown

    def drop(self):
        with self.hands:
            started, self.recording = self.recording, False
            # The sign of a recording just started takes a moment to show; without the wait it would record on.
            if self.alive() and (self.dictating() or started and self.until(self.dictating, .5)):
                tmux("send-keys", "-t", self.block, "Escape", check=False)

    def forget(self):
        with self.hands:
            self.drop()
            if self.alive() and not self.waiting() and self.until(self.prompt, .5):
                tmux("send-keys", "-t", self.block, "C-u")

    def take(self):
        with self.hands:
            if not self.recording:
                return None
            if self.spare.needed():
                self.drop()
                return None
            self.recording = False
            if self.waiting():
                return None
            if len(self.typed) > self.mark:
                return self.typed[-1]
            if not self.dictating():
                return None
            before = queued(self.screen())
            tmux("send-keys", "-t", self.block, "-l", " ")
            deadline, seen, idle = time.time() + 12, "", 0
            while time.time() < deadline:
                if len(self.typed) > self.mark:
                    return self.typed[-1]
                waits = queued(self.screen())
                if waits and waits != before:
                    return self.owing(waits[-1])
                now, busy = self.prompt(), self.dictating() or "esc to interrupt" in self.screen()
                if now and now == seen and not busy and not self.waiting():
                    tmux("send-keys", "-t", self.block, "Enter")
                    return self.owing(now)
                idle = 0 if now or busy else idle + 1
                if idle >= 5:
                    return None
                seen = now
                time.sleep(.25)
            if self.waiting():
                return None
            if self.dictating():
                tmux("send-keys", "-t", self.block, "Escape")
                return None
            if now:
                tmux("send-keys", "-t", self.block, "Enter")
            return self.owing(now) if now else None

    def owing(self, text):
        self.owed = (self.owed + [squash(text)])[-4:]
        return text

    def paid(self, said):
        late = next((i for i, text in enumerate(self.owed) if text and squash(said).startswith(text)), None)
        if late is not None:
            self.owed = self.owed[late + 1:]
        return late is not None

    def working(self):
        try:
            return self.spare.busy or self.alive() and "esc to interrupt" in self.screen()
        except (OSError, subprocess.SubprocessError):
            return False

    def interrupt(self):
        self.spare.stop()
        self.halt()

    def halt(self):
        with self.hands:
            if self.alive() and not self.waiting() and "esc to interrupt" in self.screen():
                tmux("send-keys", "-t", self.block, "Escape")

    def close(self):
        self.spare.close()
        if self.alive():
            tmux("kill-server", check=False)
        self.block = self.session = None

    def follow(self, path, session):
        while not os.path.exists(path):
            if self.session != session:
                return
            time.sleep(.1)
        self.subs, self.side = {}, os.path.join(path[:-len(".jsonl")], "subagents")
        with open(path, encoding="utf-8", errors="replace") as f:
            rest, quiet = "", False
            while self.session == session:
                rest += f.readline()
                if not rest.endswith("\n"):
                    time.sleep(.05)
                    continue
                line, rest = rest, ""
                try:
                    quiet = self.read(json.loads(line), quiet)
                except Exception as e:    # this thread is the only way his answers arrive
                    self.on_error("답을 읽지 못했습니다: %s" % e)

    def count(self, entry):
        """My own subagents: the transcript says when one starts and when it ends."""
        result = entry.get("toolUseResult")
        if isinstance(result, dict) and result.get("status") == "async_launched" and result.get("agentId"):
            self.subs[result["agentId"]] = [result.get("description") or "subagent", time.time(), None]
        elif entry.get("type") == "queue-operation" and entry.get("operation") == "enqueue":
            note = str(entry.get("content"))
            ended = re.match(r"<task-notification>\s*<task-id>([^<]+)</task-id>.*?<status>", note, re.S)
            if ended and ended[1] in self.subs:
                self.subs[ended[1]][2] = time.time()

    def helpers(self):
        """An agent that writes again after its end was woken. One silent for long is gone without saying so."""
        if not self.alive():
            return {}
        found, now = {}, time.time()
        for agent, (name, launched, ended) in list(self.subs.items()):
            try:
                wrote = os.path.getmtime(os.path.join(self.side, "agent-%s.jsonl" % agent))
            except OSError:
                wrote = launched
            if (ended is None or wrote > ended + HELPER_TRAIL_SECONDS) and now - wrote < HELPER_SILENT_SECONDS:
                found["sub:" + agent] = (name, "working", "")
        return found

    def read(self, entry, quiet):
        self.count(entry)
        said = asked(entry)
        if said is not None:
            self.beating = said.startswith("(heartbeat)")
            quiet = not self.beating
            sent = self.paid(said) or said.startswith("(")
            if not sent:
                self.typed.append(said)
            self.on_asked(Written.HEARTBEAT if self.beating else Written.SENT if sent else Written.DIRECT)
        for text in replies(entry):
            quiet = False
            self.more = entry["message"].get("stop_reason") == "tool_use"
            self.on_reply(text)
        if quiet and bridge(entry):
            quiet = False
            self.on_bridge(bridge(entry))
        return quiet


def seated_brain(seat=jarvis_acp.SEAT):
    if not os.path.exists(seat):
        return Brain
    jarvis_seal.sweep()
    return jarvis_acp.Mind


def enrolled(folder=os.path.dirname(HOLOGRAM)):
    return all(os.path.exists(os.path.join(folder, name)) for name in ("owner.npy", "speaker.onnx"))


def open_log():
    if os.path.exists(LOG) and os.path.getsize(LOG) > MAX_LOG_BYTES:
        os.replace(LOG, LOG + ".old")
    log = open(LOG, "a", encoding="utf-8")
    log.write(time.strftime("%Y-%m-%d %H:%M:%S engine start\n"))
    log.flush()
    return log


def seconds_away():
    out = subprocess.run(["ioreg", "-c", "IOHIDSystem", "-d", "4", "-r", "-k", "HIDIdleTime"], capture_output=True,
                         text=True, timeout=8, stdin=subprocess.DEVNULL).stdout
    found = re.search(r'"HIDIdleTime" = (\d+)', out)
    return int(found[1]) / 1e9 if found else 0


class Light:
    def __init__(self, on_click=lambda what: None, on_fail=lambda text: None):
        self.on_fail, self.broken = on_fail, False
        self.process, self.lock, self.on_click = None, threading.Lock(), on_click
        self.approving, self.shown_at, self.ticket, self.mode, self.world = "", 0, 0, "off", {}
        self.stays, self.mic, self.sound_off = False, {}, False

    def clicks(self, process):
        def press(what):
            try:
                self.on_click(what)
            except Exception as e:    # one failed button must not deafen all the others
                self.on_fail("화면에서 누른 것을 처리하지 못했습니다(%s): %r" % (what.partition(" ")[0], e))
        for line in process.stdout:
            press(line.strip())
        press("release")    # a hologram that is gone can no longer let go of the key

    def show(self, **what):
        failed = self._show(what)
        if failed and not self.broken:
            self.broken = True    # once: telling of it comes back here
            self.on_fail("홀로그램 화면을 띄우지 못했습니다: %s" % failed)

    def _show(self, what):
        with self.lock:
            if "approve" in what:
                if what["approve"] != self.approving:
                    self.approving, self.shown_at, self.ticket = what["approve"], time.time(), self.ticket + 1
                what["ticket"] = self.ticket
            self.mode = what.get("mode", self.mode)
            self.mic = what.get("mic", self.mic)
            self.sound_off = bool(what.get("muted", self.sound_off))
            if what.get("world", self.world) == self.world:
                what.pop("world", None)
            self.world = what.get("world", self.world)
            if not what:
                return
            try:
                if not self.process or self.process.poll() is not None:
                    if self.mode == "off" and not self.approving and not self.stays:
                        return
                    what = {"approve": self.approving, "ticket": self.ticket, "mode": self.mode, "world": self.world, "muted": self.sound_off, **({"mic": self.mic} if self.mic else {}), **what}
                    self.process = subprocess.Popen([HOLOGRAM], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                                    stderr=None, text=True, bufsize=1)
                    threading.Thread(target=self.clicks, args=(self.process,), daemon=True).start()
                self.process.stdin.write(json.dumps(what) + "\n")
                self.broken = False
            except (BrokenPipeError, ValueError):
                self.process = None
            except OSError as e:
                self.process = None
                return e

    def close(self):
        self.stays = False
        if self.process:
            self.process.terminate()


class Talk:
    def __init__(self, note, aloud=lambda text: None, mind=None):
        self.light, self.aloud, self.beat_at = Light(self.click, lambda text: self.fail(text)), aloud, 0
        self.started_at, self.engine_at, self.flowing, self.handling = 0, 0, False, None
        self.lap, self.speech_at, self.answer, self.begun, self.image = {}, 0, "", None, ""
        self.alarm = lambda text: None    # puts a failure where the owner sees it; the app sets it
        self.restarts, self.said_early, self.saying, self.asked = [], "", "", None
        self.korean, self.on_menu, self.on_answer = dict(KOREAN), lambda what: None, lambda yes, card: None
        self.state, self.mic, self.guard, self.publishing = jarvis_state.Off(), jarvis_state.Voice(), threading.RLock(), threading.RLock()
        self.resting = None
        self.voicing = False    # his own voice is on the speaker; dictation has no echo canceller
        self.knows_owner = self.company = self.sure = self.called_out = False
        self.before_speech, self.captioned = 0, False
        self.turn, self.spoke, self.filler, self.filler_at = threading.RLock(), False, "", 0
        self.hinted_at, self.hints = 0, 0
        self.quiet_until = 0
        self.power, self.run = threading.RLock(), 0
        self.said_at, self.reports, self.report = 0, 0, ""
        self.watches, self.answers, self.recent = 0, 0, []
        self.note, self.heard_at, self.muted = note, 0, False
        self.gate, self.lock = jarvis_gate.Gate(self.draw), threading.Lock()
        self.brain = (mind or Brain)(self.reply, self.fail, self.bridged, self.written, self.ring, gate=self.gate)
        self.other, self.drawing, self.pressed = "", threading.Lock(), (0, 0)
        self.micking = threading.Lock()
        self.card, self.seen, self.answered_at, self.confirming = NoCard(), 0, 0, 0
        self.publish()

    def fail(self, text):
        self.note(text)
        self.alarm(text)

    def look(self):
        if not self.mode:
            return "thinking" if self.pending else "off"
        return "deaf" if self.deaf and self.mode in ("standby", "listening") else self.mode

    def change(self, event, given=None):
        with self.guard:
            after = jarvis_state.step(self.state, event, given)
            if after is not None:
                self.state = after
        return after is not None

    def go(self, event, given=None):
        if not self.change(event, given):
            return False
        self.publish()
        return True

    def publish(self):
        with self.publishing:
            self.light.show(mode=self.look())
            if (rest := self.mode in RESTING) != self.resting and self.order(resting=rest):
                self.resting = rest

    @property
    def mode(self):
        return jarvis_state.mode(self.state)

    @mode.setter
    def mode(self, name):
        with self.guard:
            self.state = jarvis_state.forced(self.state, name)
        self.publish()

    @property
    def pending(self):
        return self.state.turn is Turn.AWAITING

    @pending.setter
    def pending(self, pending):
        with self.guard:
            self.change("turn", jarvis_state.with_pending(self.state.turn, pending))

    @property
    def stopped(self):
        return self.state.turn is Turn.DISMISSED

    @stopped.setter
    def stopped(self, stopped):
        with self.guard:
            self.change("turn", jarvis_state.with_stopped(self.state.turn, stopped))

    @property
    def deaf(self):
        return getattr(self.state, "deaf", False)

    @deaf.setter
    def deaf(self, deaf):
        self.change("deaf", deaf)

    @property
    def engine(self):
        return getattr(self.state, "engine", None)

    @engine.setter
    def engine(self, engine):
        self.change("engine", engine)

    @property
    def input(self):
        return jarvis_state.input_of(self.mic)

    @input.setter
    def input(self, kind):
        self.mic = jarvis_state.mic_for(kind, self.mic_muted)

    @property
    def mic_muted(self):
        return isinstance(self.mic, jarvis_state.Muted)

    @mic_muted.setter
    def mic_muted(self, muted):
        self.mic = jarvis_state.mic_for(self.input, muted)

    @property
    def held(self):
        return self.mic == jarvis_state.Ptt(True)

    @held.setter
    def held(self, held):
        if isinstance(self.mic, jarvis_state.Ptt):
            self.mic = jarvis_state.Ptt(held)

    def draw(self):
        with self.drawing:
            card = jarvis_state.card(self.asked, self.gate.text(), self.other)
            self.light.show(approve=card.text)
            self.card = card

    def on_screen(self):
        with self.drawing:
            return self.card, self.light.ticket

    def show_other(self, text):
        self.other = text
        self.draw()

    def licence(self, yes, shown, every=False):
        numbers = self.gate.answer(yes, shown, every)
        if not numbers:
            self.note("승인할 내용이 바뀌어 처리하지 않았습니다")
            self.draw()
            return
        which = ", ".join(map(str, numbers))
        self.note("자비스: 요청 %s번을 %s했습니다" % (which, "승인" if yes else "거절"))
        done = [self.gate.outcomes.pop(n) for n in numbers if n in self.gate.outcomes]
        if not yes:
            words = "The boss denied request %s. Leave it."
        elif len(done) == len(numbers):
            words = "The boss approved request %s and it has already been carried out, so do not call it again. Tell them the result in one short sentence: " + " ".join(map(str, done)).replace("%", "%%")
        else:
            words = "The boss approved request %s. Make exactly the same call again now."
        self.pending, self.stopped, self.spoke, self.heard_at = True, False, False, time.time()
        self.await_answer()
        if not self.deliver(words % which, "app"):
            self.pending = False
            self.rest()
            self.note("승인 결과를 두뇌에 전하지 못했습니다")
        self.watch()

    def deliver(self, text, *kind):
        try:
            return (kind != ("app",) or self.brain.alive()) and self.brain.ask(text, *kind)
        except (OSError, RuntimeError, subprocess.SubprocessError) as e:
            self.fail("두뇌에 말을 전하지 못했습니다: %s" % (getattr(e, "stderr", None) or e))
            return False

    def decided(self, text, typed=False):
        choice, (card, ticket) = jarvis_gate.verdict(text), self.on_screen()
        if not choice or not card.text or ticket != self.seen:
            return False
        self.note(("나: (typed) " if typed else "나: ") + text)
        self.brain.drop()
        if self.mode not in ("", "waking"):
            self.go("listening")
        if choice == "approve" and not (typed or self.knows_owner):
            self.note("등록된 목소리가 없어 말로 한 승인은 받지 않습니다")
            self.light.show(who="jarvis", text=STRANGER, ko=KOREAN[STRANGER])
            if not self.muted:
                self.order(say=STRANGER)
        elif isinstance(card, AgentQuestion) and self.answered_at > self.light.shown_at and self.confirming != ticket and "눌러" not in text:
            self.confirming = ticket
            self.note("카드에 있는 에이전트를 승인할지 한 번 더 묻습니다")
            if not self.muted:
                self.order(say="Do you mean the agent on the card, boss? Say it once more.")
        elif isinstance(card, Request) and jarvis_gate.ALL.search(text):
            self.behind(lambda: self.licence(choice == "approve", card.text, every=True))
        else:
            self.click("%s %d" % (choice, ticket))
        self.await_answer()
        return True

    def await_answer(self):
        self.go("await")

    def keep_waiting(self):
        if self.mode == "listening" and self.pending:
            self.await_answer()
            self.behind(self.watch)

    def click(self, what="click"):
        what, _, ticket = what.partition(" ")
        if what in ("talk", "release"):
            self.press() if what == "talk" else self.release()
            return
        card, shown = self.on_screen()
        if what in ("approve", "deny") and ticket != str(shown):
            self.note("화면의 내용이 바뀌어 누르지 않았습니다")
            self.draw()
            return
        if what == "approve" and time.time() - self.light.shown_at < SEEN_SECONDS:
            self.note("방금 뜬 내용이라 누르지 않았습니다")
            self.draw()
            return
        own = isinstance(card, BrainQuestion)
        if what == "deny" and own:
            self.pending, self.stopped, self.filler_at = False, True, 0
        if what in ("approve", "deny"):
            if isinstance(card, Request):
                self.behind(lambda: self.licence(what == "approve", card.text))
            elif not own:
                self.behind(lambda: self.on_answer(what == "approve", card.text))
            elif self.pressed[0] != shown or time.time() - self.pressed[1] >= SEEN_SECONDS:
                try:
                    pressed = self.brain.answer(card.text, what == "approve")
                except (OSError, subprocess.SubprocessError) as e:
                    pressed = False
                    self.fail("승인을 누르지 못했습니다: %s" % e)
                if pressed:
                    self.pressed = shown, time.time()
                else:
                    self.note("승인할 내용이 바뀌어 누르지 않았습니다")
                    self.draw()
                self.behind(self.watch)
            return
        if what == "seen":
            self.begun = int(ticket) if ticket.isdigit() else None
            return
        if what == "image":
            self.image = ticket
            return
        if what in ("type", "foreign"):
            image, self.image = self.image, ""
            self.behind(lambda: self.typed(ticket, what == "type", image))
            return
        if what != "click":
            self.on_menu(what)
            return
        with self.turn:
            self.pending, self.stopped, self.filler_at = False, True, 0
            self.called_out = self.company = False
            if self.mode == "standby":
                self.heard_at, self.quiet_until = time.time(), 0
                self.go("listening")
                self.before_speech = self.heard_at
                self.behind(self.dictate)
            elif self.mode in ("listening", "hearing", "thinking", "speaking"):
                self.quiet_until = time.time() + QUIET_SECONDS
                self.order(hush=True)
                self.go("standby")
                self.behind(self.brain.drop)

    def typed(self, text, real=True, image=""):
        text = " ".join(text.split())
        if not text and not image:
            return
        self.lap = {"typed": time.time()}
        begun, self.begun = self.begun, None
        moved = begun != self.light.ticket
        if not image and (not real or moved) and self.card.text and jarvis_gate.verdict(text) == "approve":
            self.note("글을 쓰는 동안 승인할 내용이 바뀌어 글로 한 승인은 받지 않습니다" if moved else "실제 키 입력이 아니라서 글로 한 승인은 받지 않습니다")
            self.light.show(who="jarvis", text=PRESS, ko=KOREAN[PRESS])
            return
        self.seen = self.light.ticket if real and not moved and not image and time.time() - self.light.shown_at >= SEEN_SECONDS else 0
        self.brain.drop()
        self.order(hush=True)
        self.quiet_until, self.heard_at, self.called_out = 0, time.time(), False
        self.before_speech = self.heard_at
        if self.mode not in ("", "waking"):
            self.heard(text, "", "typed", image)
        elif image or not self.decided(text, True):
            self.pending, self.stopped, self.spoke = True, False, False
            words = noted(text, image)
            self.note("나: (typed) " + words)
            self.light.show(who="you", text=words, mode=self.look())
            self.lap["sent"] = time.time()
            if not self.deliver(pictured(text, image), "typed"):
                self.pending = False
                self.note("말이 전해졌는지 확인하지 못했습니다")
                self.light.show(who="jarvis", text=LOST, mode=self.look())

    def microphone(self):
        """What the engine does with the microphone. It is a matter apart from being awake."""
        return jarvis_state.microphone(self.mic)

    def show_mic(self):
        self.light.show(mic={"input": self.input, "muted": self.mic_muted})

    def set_mic(self, input=None, muted=None):
        with self.micking:
            self.mic = jarvis_state.mic_for(input or self.input, self.mic_muted if muted is None else muted)
            how = self.microphone()
            self.order(mic=how)
        self.show_mic()
        if how != "open":
            self.behind(self.brain.drop)    # dictation records by itself, so it has to end as well
        if how != "closed":
            return
        self.deaf = False
        if not self.go("heard_out") and self.mode:
            self.light.show(mode=self.look())

    def press(self):
        if self.input != "ptt" or self.mic_muted or self.held or self.mode == "waking":
            return
        if not self.mode:
            self.toggle()
            return
        with self.micking:
            if not isinstance(self.mic, jarvis_state.Ptt):
                return
            self.held = True
            if self.mode == "standby":
                self.go("listening")    # the key is as good as his name
                self.keep_waiting()
            self.heard_at = self.before_speech = time.time()
            self.quiet_until, self.called_out, self.company = 0, False, False
            self.order(mic="held")

    def release(self):
        with self.micking:
            if self.held:
                self.held = False
                self.order(mic=self.microphone())

    def toggle(self):
        with self.power:
            if self.mode:
                self.stop()
            else:
                self.go("wake")
                threading.Thread(target=self.start, args=(self.run,), daemon=True).start()

    def start(self, run):
        try:
            if not self.start_engine(run):
                return
        except OSError as e:
            self.note("대화 실패: %s" % e)
            self.stop(run)
            return
        self.open_brain()

    def open_brain(self):
        """Everything typing needs; the microphone is not part of it."""
        try:
            self.gate.open()
            self.brain.open()
            self.beat()
        except (OSError, KeyError, ValueError, RuntimeError, subprocess.SubprocessError) as e:
            self.fail("두뇌를 켜지 못했습니다: %s" % (getattr(e, "stderr", None) or e))

    def start_engine(self, run):
        with open_log() as log, self.power:
            if run != self.run or self.engine:
                return False
            self.heard_at, self.resting, self.knows_owner = time.time(), None, enrolled()
            self.voicing = False
            self.started_at, self.engine_at, self.flowing = self.heard_at, self.heard_at, False
            engine = subprocess.Popen([CONVERSE], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=log, text=True, bufsize=1,
                                      env=dict(os.environ, JARVIS_MICROPHONE=self.microphone()))
            self.change("engine", engine)
            threading.Thread(target=self.events, args=(engine,), daemon=True).start()
            return True

    def engine_died(self, engine=None):
        engine = engine or self.engine
        with self.power:
            if engine is not self.engine:
                return
            run, now = self.run, time.time()
            self.restarts = [t for t in self.restarts if now - t < RESTART_SECONDS] + [now]
            hopeless = len(self.restarts) > MAX_RESTARTS
            if not hopeless and not self.go("lost"):
                return
        if hopeless:
            self.fail("음성 엔진이 계속 꺼집니다. %s 를 확인해 주세요" % LOG)
            self.stop(run)
            return
        self.note("음성 엔진이 꺼져서 다시 켭니다")
        self.behind(self.brain.drop)
        time.sleep(1)
        try:
            self.start_engine(run)
        except OSError as e:
            self.fail("음성 엔진을 다시 켜지 못했습니다: %s" % e)
            self.stop(run)

    def stop(self, run=None):
        with self.power:
            if run is not None and run != self.run:
                return
            self.pending, self.filler_at, self.held = False, 0, False
            engine, self.run = self.engine, self.run + 1
            self.go("off")
        self.behind(self.brain.drop)
        if engine:
            engine.terminate()

    def behind(self, work):
        def run():
            try:
                work()
            except Exception as e:
                self.fail("받아쓰기 실패: %s" % e)
        threading.Thread(target=run, daemon=True).start()

    def subtitle(self, said, ko):
        cut = lambda t: [x for x in re.split(r"(?<=[.!?])\s+", t.strip()) if x]
        english, korean = cut(said), cut(ko)
        n, m = len(english), len(korean)
        pairs = {e: " ".join(korean[i * m // n:max(i * m // n + 1, (i + 1) * m // n)]) for i, e in enumerate(english)}
        self.korean = {**dict(list(self.korean.items())[-40:]), **pairs}
        if self.saying in self.korean:
            self.light.show(who="jarvis", text=self.saying, ko=self.korean[self.saying])

    def watch(self):
        self.watches = mine = self.watches + 1
        faults = 0
        while mine == self.watches and self.mode not in ("", "waking") and (self.asked or time.time() - self.heard_at < 180):
            try:
                self.speak_early(mine)
                question, faults = self.brain.question(), 0
            except (OSError, subprocess.SubprocessError):
                faults += 1
                if faults >= MAX_WATCH_FAULTS:
                    raise
                time.sleep(.12)
                continue
            if mine != self.watches:
                return
            if question != self.asked:
                self.asked = question
                self.draw()
                if question and not self.muted:
                    self.spoke = True
                    self.say("I need your word on this one, boss. Say approve or deny.")
            self.fill(time.time())
            self.carry_on(time.time())
            self.hint(time.time())
            if self.mode in ("listening", "standby") and not question and not self.pending:
                break
            time.sleep(.12)
        if mine == self.watches:
            self.pending = False
            if self.asked:
                self.look_again()

    def look_again(self):
        try:
            question = self.brain.question()
        except (OSError, subprocess.SubprocessError):
            return
        if question != self.asked:
            self.asked = question
            self.draw()

    def subtitle_early(self, mine):
        """A card under the reply takes long to write; the subtitle does not wait for it."""
        first = re.split(r"(?<=[.!?])\s+", self.said_early)[0]
        if first in self.korean:
            return
        seen = self.answers
        korean = self.brain.early_korean()
        with self.turn:
            if korean and mine == self.watches and seen == self.answers and self.said_early:
                self.subtitle(self.said_early, korean)
                if self.saying != first:
                    self.caption(self.said_early)

    def speak_early(self, mine):
        if self.said_early and not self.brain.beating:
            self.subtitle_early(mine)
        if self.mode != "thinking" or self.said_early or self.muted or self.brain.beating:
            return
        seen = self.answers
        early = spoken_part(self.brain.early())
        with self.turn:
            if (early and mine == self.watches and seen == self.answers and not self.said_early
                    and squash(early) not in self.recent and self.say(early)):
                self.said_early, self.spoke = early, True
                self.caption(early)
                self.answering(early)
                self.remember(early)

    def fill(self, now):
        with self.turn:
            if not self.filler_at or now < self.filler_at:
                return
            self.filler_at = 0
            if self.pending and not self.spoke and not self.muted and self.mode == "thinking":
                self.filler = random.choice([f for f in FILLERS if f != self.filler])
                self.spoke = self.say(self.filler)
                if self.spoke:
                    self.lap.setdefault("filler", time.time())

    def carry_on(self, now):
        with self.turn:
            if (self.pending and not self.muted and not self.asked and self.mode == "thinking"
                    and now - self.said_at >= PROGRESS_SECONDS[min(self.reports, len(PROGRESS_SECONDS) - 1)]):
                line = random.choice([p for p in PROGRESS if p != self.report])
                if self.say(line):
                    self.report, self.reports = line, self.reports + 1

    def hint(self, now):
        with self.turn:
            if (self.pending and not self.muted and not self.asked and self.mode == "thinking"
                    and now - max(self.said_at, self.hinted_at) >= HINT_SECONDS[min(self.hints, len(HINT_SECONDS) - 1)] and self.order(cue=True)):
                self.hinted_at, self.hints = now, self.hints + 1

    def dismissed(self):
        return self.stopped and not self.brain.beating and time.time() < self.quiet_until

    def ring(self, text):
        said, ko = spoken_part(text), korean_part(text)
        self.note("JARVIS: " + said)
        self.korean[said] = ko
        if self.muted:
            self.light.show(who="jarvis", text=said, ko=ko)
        else:
            self.aloud(said)

    def bridged(self, line):
        with self.turn:
            if not self.muted and not self.dismissed() and not self.spoke:
                self.spoke = self.say(line)

    def written(self, entry):
        with self.turn:
            self.said_early = ""
            if entry is Written.HEARTBEAT or entry is Written.SENT and self.stopped:
                return
            if self.mode in RESTING:
                self.heard_at = time.time()
            if not self.pending:
                self.spoke, self.reports, self.hints = False, 0, 0
            self.pending, self.stopped = True, False
            self.keep_waiting()

    def remember(self, said):
        self.recent = (self.recent + [squash(said)])[-8:]

    def rest(self):
        self.go("rest")

    def order(self, **what):
        if what.get("hush"):
            self.voicing = False
        engine = self.engine
        if not engine:
            return False
        try:
            with self.lock:
                self.voicing = self.voicing or "say" in what
                engine.stdin.write(json.dumps(what) + "\n")
                engine.stdin.flush()
            return True
        except (OSError, ValueError):
            return False

    def keep_lap(self, said):
        found, self.lap = lap_record(self.lap, said), {}
        if not found:
            return
        try:
            with open(LAPS, "a", encoding="utf-8", opener=lambda path, flags: os.open(path, flags, 0o600)) as f:
                f.write(json.dumps(found) + "\n")
        except OSError as e:
            self.note("응답 시간을 적지 못했습니다: %s" % e)

    def caption(self, said):
        """The reply's first sentence, on screen before the voice has made it. Never over the user's words."""
        first = re.split(r"(?<=[.!?])\s+|\n+", re.sub(r"[*_`#]+", "", said).strip())[0]
        if first and self.mode != "hearing":
            self.light.show(who="jarvis", text=first, ko=self.korean.get(first) or KOREAN.get(first, ""))

    def answering(self, said):
        if said and "sent" in self.lap and "answer" not in self.lap:
            self.lap["answer"], self.answer = time.time(), said

    def say(self, text):
        said = self.mode not in ("", "waking") and self.order(say=text)
        if said:
            self.said_at = time.time()
        return said

    def mute(self, muted):
        self.muted = muted
        self.light.show(muted=muted)
        if muted:
            self.order(hush=True)

    def reply(self, text):
        with self.turn:
            said = spoken_part(text)
            ko, self.said_early, early = korean_part(text), "", self.said_early
            self.answers += 1
            if not self.brain.beating:
                self.pending = self.brain.more and not self.stopped
                if self.go("await"):
                    self.behind(self.watch)
            if ko:
                self.subtitle(said, ko)
            if not text.strip("- \n"):
                self.rest()
                return
            self.remember(said)
            if not self.brain.beating:
                self.answering(said)
            self.answered_at = time.time() if said else self.answered_at
            english = re.sub(r"(?ms)^\s*KO:.*?(?=^\s*---+\s*$|\Z)", "", text).strip()
            for line in filter(None, (english, ko)):
                self.note(line if english and line == ko else "JARVIS: " + line)
            shown = re.split(r"(?m)^\s*---+\s*$", text, maxsplit=1)[1:]
            if shown and shown[0].strip():
                self.light.show(card=shown[0].strip())
            if said and self.muted:
                self.light.show(who="jarvis", text=said, ko=ko)
            if said and self.mode in ("", "waking") and not self.muted:
                threading.Thread(target=self.speak_up, args=(said, ko), daemon=True).start()
            elif not self.mode:
                self.light.show(mode=self.look())
            elif self.muted:
                self.go("attend")
            elif not said or squash(said) == squash(early) or self.dismissed():
                self.rest()
            elif self.say(said):
                self.spoke = True
                if self.mode == "thinking" and not self.pending:
                    self.light.show(who="jarvis", text=said, ko=ko)
                else:
                    self.caption(said)
            elif self.mode:
                self.note("음성으로 말하지 못했습니다")
                self.alarm("음성으로 말하지 못했습니다: " + said)
                self.rest()

    def speak_up(self, text, ko=""):
        self.light.show(mode="speaking", level=.5, who="jarvis", text=text, ko=ko)
        self.aloud(text)
        self.light.show(mode=self.look(), level=0)

    def beat(self):
        self.beat_at = time.time()
        try:
            if not self.muted and seconds_away() < AWAY_SECONDS and self.brain.alive():
                self.brain.ask(time.strftime("It is %A %H:%M."), "heartbeat")
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as e:
            self.note("둘러보기 실패: %s" % e)

    def stalled(self):
        now = time.time()
        if self.mode == "waking":
            return "음성 엔진이 켜지지 않아 다시 켭니다" if now - self.started_at > WAKING_SECONDS else ""
        busy = self.handling is not None and self.handling is self.engine
        return "음성 엔진이 멈춰서 다시 켭니다" if self.mode and self.flowing and not busy and now - self.engine_at > STALL_SECONDS else ""

    def tick(self):
        engine, why = self.engine, self.stalled()
        if engine and why:
            self.flowing, self.started_at = False, time.time()
            self.fail(why)
            engine.kill()
        if self.brain.block and self.mode in ("", "standby", "listening") and time.time() - self.beat_at > beat_seconds(ERRANDS):
            self.beat_at = time.time()
            threading.Thread(target=self.beat, daemon=True).start()
        self.expire()

    def expire(self):
        state, heard_at, said_at, mode = self.state, self.heard_at, self.said_at, self.mode
        resting, waiting = mode in RESTING, self.pending and mode in (*RESTING, "thinking")
        quiet = HEARING_SECONDS if mode == "hearing" else FOLLOW_SECONDS if waiting or mode in ("listening", "thinking") else None
        if not quiet or time.time() - (heard_at if waiting else max(heard_at, said_at)) <= quiet:
            return
        if waiting and self.brain.working():
            self.heard_at = time.time()
            return
        with self.guard:
            if self.state is not state or (self.heard_at, self.said_at) != (heard_at, said_at):
                return
            self.pending = False
            if not resting:
                self.change("standby")
        self.publish()
        if waiting:
            self.alarm(NO_ANSWER)
        if not resting:
            self.behind(self.brain.drop)

    def events(self, engine):
        for line in engine.stdout:
            if engine is not self.engine:
                return
            self.handling = engine
            try:
                self.event(json.loads(line))
            except Exception as e:    # this thread is all that hears the engine
                self.fail("대화 실패: %s" % e)
                if engine is self.engine:
                    self.pending = False
                    self.go("rest") or self.go("heard_out")
            if self.handling is engine:
                self.engine_at, self.handling = time.time(), None
        if engine is self.engine:
            self.engine_died(engine)

    def event(self, e):
        kind = e["event"]
        self.engine_at = time.time()
        if kind in ("level", "error"):
            self.flowing = kind == "level"
        elif kind == "speech":
            self.speech_at = self.engine_at
        elif kind == "heard":
            self.lap = {"speech": self.speech_at or self.engine_at, "heard": self.engine_at, "wait": float(e.get("wait") or 0)}
        elif kind == "saying" and "answer" in self.lap and e.get("text") and re.sub(r"[*_`#]+", "", self.answer).strip().startswith(e["text"]):
            self.keep_lap(self.engine_at)
        if kind == "speech":
            self.seen = self.light.ticket if time.time() - self.light.shown_at >= SEEN_SECONDS else 0
        if e.get("text", "").startswith("\u0001"):
            text = e["text"][1:]
            e = dict(e, text=text if called(text) is not None else named(text))
        if kind == "level":
            self.light.show(level=e["v"])
            return
        if kind in ("speaking", "saying"):    # or dictation types his own words as the user's
            self.voicing = True
            self.behind(self.brain.drop)
        elif kind in ("quiet", "heard"):
            self.voicing = False
        if kind == "words":
            if self.mode == "hearing" and not self.mic_muted:
                self.captioned = True
                self.light.show(who="you", text=e["text"])
            return
        if kind == "deaf" and self.mode:
            self.go("deaf", e["on"])
            if self.deaf:
                self.note(MUTED_MICROPHONE)
            return
        if kind == "saying":
            self.saying = e["text"]
            self.light.show(who="jarvis", text=e["text"], ko=self.korean.get(e["text"]) or KOREAN.get(e["text"], ""))
            return
        if not self.mode or (self.mic_muted and kind in ("speech", "mine", "other")):
            return
        if kind == "nothing":
            self.go("heard_out")
            return
        if kind == "stranger" and not self.pending and (self.mode != "standby" or e.get("named")):
            self.light.show(**{"pass": True})
        if self.mode == "standby" and kind in ("speech", "ignored", "heard", "stranger"):
            if kind != "heard" or (called(e["text"]) is None and not IRON_MAN.search(e["text"])):
                return
        if kind in ("mine", "other"):
            self.sure = kind == "mine"
            if kind == "other" and self.mode == "hearing":
                self.leave_out()
            return
        if self.mode == "standby":
            self.called_out, self.company = kind == "speaking", False
        if kind == "speech":
            self.before_speech, self.sure, self.captioned = self.heard_at, bool(e.get("over")), False
        self.heard_at = time.time() if kind != "stranger" else self.before_speech
        if kind == "ready":
            self.go("standby")
        elif kind in ("speech", "speaking"):
            self.go({"speech": "hearing", "speaking": "speaking"}[kind])
            if kind == "speech":
                self.behind(self.captions)
        elif kind in ("quiet", "ignored", "stranger"):
            if kind == "quiet":
                self.said_at = time.time()
            if kind == "ignored" and self.mode == "hearing" and not self.pending and not e.get("text"):
                self.order(**({"cue": True} if self.muted else {"say": PARDON}))
            self.company = self.company or self.called_out
            self.go("attend")
            if kind == "stranger":
                self.leave_out()
            elif kind == "quiet" and self.mode in ("listening", "thinking"):
                self.behind(self.dictate)
        elif kind == "error":
            self.fail(e["text"])
        elif kind == "heard":
            self.company = (self.company or self.called_out) and called(e["text"]) is None
            self.called_out = False
            self.heard(e["text"], e["cut"])

    def leave_out(self):
        self.company = True
        self.behind(self.brain.forget)

    def dictate(self):
        with self.brain.hands:
            if not self.voicing and not self.company and self.microphone() == "open":
                self.brain.dictate()

    def captions(self):
        shown = ""
        while self.mode == "hearing":
            text = self.brain.hearing() if self.sure else ""
            if text and text != shown and self.mode == "hearing":
                if not self.captioned:    # the engine's words, once they come, are the caption
                    self.light.show(who="you", text=text)
                shown = text
                self.order(words=text)
            time.sleep(.15)

    def heard(self, text, cut, kind="voice", image=""):
        self.filler_at = 0
        if IRON_MAN.search(text):
            self.light.show(flare=True)
        asked = None if image else called(text)
        if asked == "":
            self.go("listening")
            self.light.show(who="you", text=text)
            answer = random.choice(("Yes, boss?", "At your service.", "I'm here, boss.", "Go ahead, boss."))
            self.note("JARVIS: " + answer)
            self.order(**({"say": answer} if not self.muted else {}))
            self.behind(self.dictate)
            self.keep_waiting()
            return
        words = noted(text, image)
        self.light.show(who="you", text=words)
        mark = "나: (typed) " if kind == "typed" else "나: "
        if not image and self.decided(asked or text, kind == "typed"):
            self.behind(self.dictate)
            return
        self.go("listening")
        if not image and FAREWELL.match((asked or text).strip()):
            with self.turn:
                self.pending, self.stopped, self.quiet_until = False, True, time.time() + QUIET_SECONDS
                self.order(hush=True)
            self.note(mark + text)
            self.go("standby")
            self.brain.drop()
            self.brain.interrupt()
            return
        if not image and STOP.match((asked or text).strip()):
            with self.turn:
                self.pending, self.stopped, self.quiet_until = False, True, time.time() + QUIET_SECONDS
                self.order(hush=True)
            self.note(mark + text)
            self.brain.drop()
            self.brain.interrupt()
            self.behind(self.dictate)
            return
        order = not image and gesture(text)
        if order and lab(order):
            self.note(mark + text)
            self.brain.drop()
            self.behind(self.dictate)
            self.keep_waiting()
            return
        sent = self.brain.recording and len(self.brain.typed) > self.brain.mark
        if not sent:
            self.pending, self.stopped, self.spoke, self.reports, self.hints = True, False, False, 0, 0
        self.go("attend")
        if asked and WAKE_UP.search(asked):
            self.light.show(flare=True)
        better = None if image else self.brain.take()
        self.behind(self.watch)
        self.note(mark + (better or words))
        if better is not None:
            self.light.show(who="you", text=better or text)
        if better or better is None and self.deliver((("(cut you off at: %s) " % cut[:200]) if cut else "") + pictured(text, image), *(("typed",) if kind == "typed" else ())):
            self.said_at = time.time()
            self.lap["sent"] = self.said_at
            self.filler_at = self.said_at + FILLER_SECONDS
        else:
            self.pending = False
            waiting = better is None and self.brain.waiting()
            self.note("승인을 기다려 말을 전하지 못했습니다: " + " ".join((self.brain.question() or "두뇌 화면의 질문").split())[:200] if waiting else "말이 전해졌는지 확인하지 못했습니다")
            if not self.muted:
                self.order(say="One of my own approvals is still open, boss. Say approve or deny." if waiting else LOST)
            elif self.mode:
                self.go("listening")
        self.behind(self.dictate)


def quiet_talk():
    said, notes = [], []
    t = Talk(notes.append)
    t.knows_owner = True
    t.light.show = lambda **what: None
    t.order = lambda **what: "resting" in what or said.append(what.get("say", what)) or True
    t.behind = lambda work: None
    b = t.brain
    b.ask, b.take, b.drop, b.dictate, b.interrupt = lambda text: True, lambda: None, lambda: None, lambda: None, lambda: None
    b.early, b.question = lambda: "", lambda: None
    t.mode = "listening"
    return t, said, notes


def heard(t, text="오늘 일정 뭐야"):
    t.event({"event": "heard", "text": text, "cut": ""})


def user(content, **more):
    return dict({"type": "user", "message": {"content": content}}, **more)


def wrote(*blocks, stop="end_turn"):
    return {"type": "assistant", "message": {"content": list(blocks), "stop_reason": stop}}


TOOL, END = {"type": "tool_use", "name": "Bash"}, {"type": "text", "text": "end"}


def follow(t, *entries):
    with tempfile.NamedTemporaryFile("w", suffix=".jsonl", encoding="utf-8") as f:
        f.write("".join(json.dumps(e) + "\n" for e in entries + (wrote(END),)))
        f.flush()
        t.brain.on_reply = lambda text: setattr(t.brain, "session", None) if text == "end" else t.reply(text)
        t.brain.session = "test"
        t.brain.follow(f.name, "test")


def watch(t, turns=0):
    real, left = t.brain.question, [turns]

    def question():
        left[0] -= 1
        if left[0] < 0:
            t.mode = ""
        return real()
    t.brain.question = question
    t.watch()
    t.brain.question = real


def test_one_bridge():
    t, said, _ = quiet_talk()
    heard(t)
    follow(t, user("(voice) 오늘 일정 뭐야"), wrote(TOOL), user("<task-notification>done</task-notification>"),
           user("another session says", isMeta=True, origin={"kind": "peer"}), user("This session is being continued", isCompactSummary=True),
           wrote(TOOL))
    assert said.count("One moment, boss.") == 1, said
    assert not t.brain.typed, "only the owner's own words count as typed"
    queued = {"type": "attachment", "attachment": {"type": "queued_command", "prompt": "하나 더", "origin": {"kind": "human"}}}
    assert asked(queued) == "하나 더" and asked(user("(voice) x", origin={"kind": "human"})) == "(voice) x"


def test_hint():
    t, said, _ = quiet_talk()
    heard(t)
    began, cues = t.said_at, []
    for tick in range(0, 600):
        before = len(said)
        t.hint(began + tick / 10)
        cues += [tick / 10] if len(said) > before else []
    assert cues == [4, 10, 19, 33, 53] and all(s == {"cue": True} for s in said), (cues, said)
    for attribute, value in (("muted", True), ("asked", "rm -r?"), ("mode", "speaking"), ("pending", False)):
        t, said, _ = quiet_talk()
        heard(t)
        setattr(t, attribute, value)
        del said[:]
        t.hint(t.said_at + 60)
        assert not said, attribute


def test_filler():
    t, said, _ = quiet_talk()
    heard(t)
    t.fill(time.time())
    assert not said, "not before 1.2 seconds"
    t.fill(time.time() + FILLER_SECONDS + 1)
    t.fill(time.time() + 3)
    assert len(said) == 1 and said[0] in FILLERS, said
    t.bridged("One moment, boss.")
    assert len(said) == 1, "no bridge line after a filler"
    follow(t, user("(voice) 오늘 일정 뭐야"), wrote(TOOL))
    assert len(said) == 1, "not even when the question is written late"
    used = [said[0]]
    for _ in range(20):
        heard(t)
        t.fill(time.time() + FILLER_SECONDS + 1)
        used.append(said[-1])
    assert all(a != b for a, b in zip(used, used[1:]))
    assert all(f in KOREAN and len(re.split(r"(?<=[.!?])\s+", f)) == 1 for f in FILLERS)
    for why in ("bridge", "answer", "muted", "heartbeat", "stop"):
        t, said, _ = quiet_talk()
        if why == "heartbeat":
            follow(t, user("(heartbeat) It is Monday."))
            t.mode = "thinking"
        else:
            t.muted = why == "muted"
            heard(t)
        if why == "bridge":
            t.bridged("One moment, boss.")
        elif why == "answer":
            t.reply("Nothing today, boss.")
        elif why == "stop":
            heard(t, "그만")
        before = list(said)
        t.fill(time.time() + FILLER_SECONDS + 1)
        assert said == before, why
    t, said, _ = quiet_talk()
    t.brain.recording, t.brain.typed = True, []
    t.brain.take = lambda: (t.written(Written.DIRECT), t.reply("Done."), "내 말")[2]
    t.brain.typed, t.brain.mark = ["내 말"], 0
    heard(t)
    t.fill(time.time() + FILLER_SECONDS + 1)
    assert said == ["Done."] and not t.pending, (said, t.mode, t.pending)    # answered; the engine's events move the mode on


def test_still_thinking_after_a_filler():
    t, said, _ = quiet_talk()
    heard(t)
    t.fill(time.time() + FILLER_SECONDS + 1)
    t.event({"event": "speaking"})
    t.event({"event": "quiet"})
    assert t.mode == "thinking", "the answer is still to come"
    t.brain.early = lambda: "Two meetings, boss."
    watch(t)
    assert said[-1] == "Two meetings, boss."
    t.mode = "speaking"
    t.event({"event": "quiet"})
    assert t.mode == "listening"
    t, said, _ = quiet_talk()
    heard(t)
    t.click()
    t.event({"event": "quiet"})
    assert t.mode == "listening", "a click ends the waiting"


def test_notes_without_ko():
    t, _, notes = quiet_talk()
    t.reply("All clear, boss.\nKO: 이상 없습니다.\n---\n표")
    assert notes == ["JARVIS: All clear, boss.\n---\n표", "이상 없습니다."], notes


def test_early_not_twice():
    t, said, _ = quiet_talk()
    heard(t)
    t.brain.early = lambda: (t.reply("All clear.\nKO: 이상 없습니다."), "All clear.")[1]
    watch(t)
    assert said == ["All clear."], said
    t, said, _ = quiet_talk()
    heard(t)
    t.reply("All clear.")
    t.brain.early = lambda: "All clear."
    watch(t)
    assert said == ["All clear."] and not t.said_early, said


def test_reply_not_lost():
    t, said, _ = quiet_talk()
    heard(t)
    order, t.order = t.order, lambda **what: False
    t.brain.early = lambda: "All clear."
    watch(t)
    t.order, t.mode = order, "thinking"
    t.reply("All clear.")
    assert said == ["All clear."], said
    t, said, _ = quiet_talk()
    t.said_early = "Done."
    follow(t, user("(voice) 다시"), wrote({"type": "text", "text": "Done."}))
    assert said == ["Done."], said
    t, said, _ = quiet_talk()
    spoken = threading.Event()
    t.aloud, t.mode = lambda text: spoken.set(), "waking"
    t.reply("Morning, boss.")
    assert spoken.wait(2), "said some other way"


def test_late_entry():
    global tmux
    real = tmux
    for path in ("enter", "queued"):
        screen, spoken = ["❯ ▁▂▃\n  tap to stop\n"], ["첫 번째 말"]

        def tmux(*args, check=True):
            if args[0] == "list-panes":
                return "0\n"
            if args[0] == "capture-pane":
                return screen[0]
            if args[-1] == " ":
                screen[0] = "❯ ▁▂▃\n  tap to stop\n" if "tap to stop" not in screen[0] else "❯ %s\n" % spoken[0] + ("" if path == "enter" else "  ⎿  Queued\n❯ \n")
            elif args[-1] == "Enter":
                screen[0] = "❯ \n"
            return ""
        try:
            b = Brain(lambda text: None, lambda text: None)
            b.block, b.recording, b.spare.needed = "brain", True, lambda: False
            assert b.take() == "첫 번째 말", path
            b.dictate()
            b.read(user("첫 번째 말") if path == "enter" else {"type": "attachment", "attachment": {"type": "queued_command", "prompt": "첫 번째 말", "origin": {"kind": "human"}}}, False)
            screen[0], spoken[0] = "❯ ▁▂▃\n  tap to stop\n", "다른 두 번째 말"
            assert b.take() == "다른 두 번째 말", "%s: a sentence written late never replaces the next one" % path
        finally:
            tmux = real


def test_watch_survives():
    for fault in ("died", "noise"):
        t, said, _ = quiet_talk()
        started = []
        t.behind = lambda work: started.append(work) if work == t.watch else None
        heard(t)
        if fault == "died":
            t.brain.question = lambda: (_ for _ in ()).throw(OSError("tmux is slow"))
            try:
                started.pop()()
            except OSError:
                pass
            heard(t)
            assert started, "the next question is watched again"
        else:
            t.brain.question = lambda: "rm -r?"
            t.mode = "hearing"
            watch(t)
            assert t.asked == "rm -r?", "the approval still reaches the hologram"


def test_not_stuck_thinking():
    t, _, _ = quiet_talk()
    heard(t)
    t.reply("---\n- 목록")
    assert t.mode == "listening", "a card alone ends the thinking"
    t, said, _ = quiet_talk()
    heard(t)
    t.brain.beating = True
    t.reply("---")
    assert t.mode == "thinking", "the owner still waits"


def test_long_job():
    t, said, _ = quiet_talk()
    heard(t)
    follow(t, user("(voice) 오늘 일정 뭐야"), wrote({"type": "text", "text": "Let me check."}, stop="tool_use"), wrote(TOOL, stop="tool_use"))
    t.event({"event": "quiet"})
    assert t.mode == "thinking", "the work goes on after his first words"
    del said[:]
    t.carry_on(t.said_at + 11)
    assert not said, "not before 12 seconds of silence"
    for _ in range(4):
        t.carry_on(t.said_at + 13)
        t.event({"event": "speaking"})
        t.event({"event": "quiet"})
    assert len(said) == 2 and said[0] != said[1] and set(said) <= set(PROGRESS), said
    assert all(p in KOREAN and len(re.split(r"(?<=[.!?])\s+", p)) == 1 for p in PROGRESS)
    t.carry_on(t.said_at + 46)
    assert len(said) == 3, "a long job is never silent for good"
    t.brain.working, t.heard_at = lambda: True, time.time() - FOLLOW_SECONDS - 1
    t.mode = "thinking"
    t.tick()
    assert t.mode == "thinking" and t.pending, "he does not go to rest in the middle of the work"
    last = said[-1]
    heard(t)
    t.carry_on(t.said_at + 13)
    assert said[-1] in PROGRESS and said[-1] != last, "a new question, and not the same line again"
    for why in ("answer", "muted", "heartbeat", "stop", "approval"):
        t, said, _ = quiet_talk()
        if why == "heartbeat":
            follow(t, user("(heartbeat) It is Monday."), wrote(TOOL, stop="tool_use"))
            t.mode = "thinking"
        else:
            t.muted = why == "muted"
            heard(t)
        if why == "answer":
            follow(t, wrote({"type": "text", "text": "Nothing today."}))
            t.mode = "thinking"
        elif why == "stop":
            heard(t, "그만")
        elif why == "approval":
            t.asked = "rm -r?"
            t.draw()
        before = list(said)
        t.carry_on(time.time() + 60)
        assert said == before, why


def test_waiting_ends():
    t, said, _ = quiet_talk()
    heard(t)
    t.fill(time.time() + FILLER_SECONDS + 1)
    for _ in range(2):
        t.carry_on(t.said_at + 13)
    for kind in ("speech", "ignored"):
        t.event({"event": kind})
    del said[:]
    t.bridged("One moment, boss.")
    t.carry_on(t.said_at + 13)
    assert not said, said
    for why in ("deny", "tick", "stop"):
        t, said, _ = quiet_talk()
        heard(t)
        if why == "deny":
            t.asked, t.brain.answer = "rm -r?", lambda asked, yes: True
            t.draw()
            t.click("deny %d" % t.light.ticket)
        elif why == "tick":
            t.heard_at = time.time() - FOLLOW_SECONDS - 1
            t.tick()
        else:
            heard(t, "그만")
            follow(t, wrote({"type": "text", "text": "Checking."}, stop="tool_use"))
        t.mode = "speaking"
        t.event({"event": "quiet"})
        assert t.mode == "listening", (why, t.mode)
        del said[:]
        t.carry_on(time.time() + 60)
        assert not said, why


TURNS = (test_waiting_ends, test_long_job, test_one_bridge, test_hint, test_filler, test_still_thinking_after_a_filler, test_notes_without_ko, test_early_not_twice,
         test_reply_not_lost, test_late_entry, test_watch_survives, test_not_stuck_thinking)


def test_gate():
    t, said, notes = quiet_talk()
    sent = []
    t.light.process = type("Screen", (), {"poll": lambda s: None, "stdin": type("Pipe", (), {"write": lambda s, line: sent.append(json.loads(line))})()})()
    t.light.show = lambda **what: Light.show(t.light, **what)
    asked, desk, watched = [], [], []
    t.brain.ask, t.brain.alive = lambda text, kind="voice": asked.append((kind, text)) or True, lambda: True
    t.behind, t.watch, t.on_answer = lambda work: work(), lambda: watched.append(1), lambda yes, card: desk.append(yes)
    t.captions = lambda: None

    def speak(text, waited=5):
        t.light.shown_at -= waited
        t.event({"event": "speech"})
        heard(t, text)

    remove, other = {"command": "rm -r x"}, {"command": "rm -r y"}
    assert not t.gate.request("Bash", remove)["allow"] and "rm -r x" in t.light.approving
    speak("승인", waited=0)
    assert t.gate.text(), "words spoken before the card could be read approve nothing"
    speak("무슨 승인인데?")
    assert asked[-1] == ("voice", "무슨 승인인데?") and t.gate.text(), "talk goes on while a request waits"
    speak("승인.")
    assert asked[-1][0] == "app" and "approved request 1" in asked[-1][1] and not t.light.approving
    assert t.gate.request("Bash", remove)["allow"] and not t.gate.request("Bash", remove)["allow"]
    speak("거절해")
    assert "denied" in asked[-1][1] and not t.gate.request("Bash", remove)["allow"]
    t.gate.request("Bash", other)
    speak("모두 승인")
    assert not t.gate.text() and len([a for a in asked if a[0] == "app"]) == 3
    t.gate.request("Bash", {"command": "rm -r late"})
    assert t.gate.text(), "approve all does not reach a later request"
    speak("거절")

    t.show_other("atlas\n\nBash command")
    t.light.shown_at, t.answered_at = time.time() - 9, time.time()
    before = len(asked)
    t.event({"event": "speech"})
    heard(t, "승인")
    assert not desk and len(asked) == before and "agent on the card" in said[-1], "after Jarvis spoke, a yes may be for him, so he asks once"
    heard(t, "승인")
    assert desk == [True], "the second yes is for the agent"
    desk.clear()
    t.light.shown_at -= 5
    t.event({"event": "speech"})
    old = t.light.ticket
    t.gate.request("Bash", {"command": "rm -r z"})
    heard(t, "승인")
    t.click("approve %d" % old)
    assert t.gate.text() and not desk, "a card that changed under the voice or the finger approves nothing"
    t.show_other("atlas\n\nAnother command")
    assert "rm -r z" in t.light.approving, "another agent never covers a request of Jarvis"
    t.click("deny %d" % t.light.ticket)
    assert "Another command" in t.light.approving, "the other card comes back"
    speak("니가 눌러")
    assert desk == [True], "press it means the card"
    t.asked = "old dialog"
    t.draw()
    t.brain.answer, before = lambda asked, yes: False, len(watched)
    t.light.shown_at -= 5
    t.click("approve %d" % t.light.ticket)
    assert len(watched) == before + 1, "after an own dialog the watcher looks again"
    t.asked, t.mode = None, ""
    t.gate.request("Bash", {"command": "rm -r off"})
    count = len(asked)
    t.light.shown_at -= 5
    t.click("approve %d" % t.light.ticket)
    assert len(asked) == count + 1, "an approval with the microphone off still reaches the brain"
    assert all("ticket" in s for s in sent if "approve" in s)


def test_light_comes_back():
    global subprocess
    real, sent = subprocess, []
    pipe = type("Pipe", (), {"write": lambda s, line: sent.append(json.loads(line))})
    screen = type("Screen", (), {"stdin": pipe(), "stdout": (), "poll": lambda s: None})
    subprocess = type("Fake", (), {"Popen": staticmethod(lambda *a, **k: screen()), "PIPE": None, "DEVNULL": None})
    try:
        light = Light()
        light.show(text="nobody is here")
        assert not sent, "nothing opens while he is off"
        light.show(mode="listening")
        light.process = None
        light.show(level=.3)
        assert sent[-1]["mode"] == "listening", "a new hologram learns the mode, or it stays invisible"
        light.process, light.stays = None, True
        light.show(mode="off")
        assert sent[-1]["mode"] == "off", "with the microphone left off there is still an orb to type at"
    finally:
        subprocess = real


def test_own_account():
    with tempfile.TemporaryDirectory() as folder:
        assert account(folder, "/x") is None, "no folder of his own, so he shares the owner's account"
        for known, ready in (({"oauthAccount": {"a": 1}}, False), ({"projects": {"/x": {"hasTrustDialogAccepted": True}}}, False),
                             ({"oauthAccount": {"a": 1}, "projects": {"/x": {"hasTrustDialogAccepted": True}}}, True)):
            with open(os.path.join(folder, ".claude.json"), "w", encoding="utf-8") as f:
                json.dump(known, f)
            assert bool(account(folder, "/x")) == ready, "half a login never stops the brain"
    assert sessions(None).startswith(os.path.expanduser("~/.claude/projects/-")) and sessions("/own").startswith("/own/projects/-")


def test_first_start():
    global HOME
    real = HOME
    with tempfile.TemporaryDirectory() as home:
        shutil.copy(os.path.join(real, "jarvis-notes.template.md"), home)
        HOME = home
        try:
            Brain.notes_ready()
            notes = os.path.join(home, "jarvis-notes.md")
            assert "not known yet" in open(notes, encoding="utf-8").read(), "a new owner starts with an empty form"
            with open(notes, "w", encoding="utf-8") as f:
                f.write("mine")
            Brain.notes_ready()
            assert open(notes, encoding="utf-8").read() == "mine", "the owner's notes are never written over"
        finally:
            HOME = real


def test_errands():
    from unittest.mock import patch
    with tempfile.TemporaryDirectory() as home, patch.dict(os.environ, HOME=home):
        store = os.path.join(home, "beads")
        os.mkdir(store)
        env = dict({k: v for k, v in os.environ.items() if k != "BEADS_DIR"}, **jarvis_desk.BD_ENV)

        def facts(hook="{}"):
            out = subprocess.run([os.path.join(HERE, "jarvis-now")], input=hook, capture_output=True, text=True, env=dict(os.environ, JARVIS_ERRANDS=store)).stdout
            return json.loads(out)["hookSpecificOutput"]["additionalContext"]

        def bd(*args):
            return subprocess.run(["bd", *args], cwd=store, env=env, capture_output=True, text=True, check=True).stdout

        def beat():
            errands_seen.clear()
            beat_seconds(store)
            with errands_reading:
                return errands_seen[store][1]

        assert "Open errands: UNREADABLE" in facts() and beat() == BEAT_SECONDS
        bd("init", "--prefix", "t", "--non-interactive", "--skip-agents", "--skip-hooks")
        assert beat() == BEAT_SECONDS
        assert "Open errands: none" in facts()
        assert "Errand backup FAILED" in facts(), "a store that is not backed up is said out loud"
        bd("backup", "init", os.path.join(home, "kept"))
        assert beat() == BEAT_SECONDS and "Errand backup" not in facts() and os.listdir(os.path.join(home, "kept")), "the heartbeat read backs the store up"
        bd("create", "--title", '"전화" \\ 확인')
        assert beat() == ERRAND_BEAT_SECONDS
        assert "전화  확인" in facts()

        transcript = os.path.join(store, "t.jsonl")
        open(transcript, "w").close()
        hook = json.dumps({"session_id": "s", "transcript_path": transcript})
        assert "전화" in facts(hook)
        assert "전화" not in facts(hook) and "same list" in facts(hook), "an unchanged list is named once"
        with open(transcript, "w") as f:
            f.write('{"isCompactSummary":true}\n')
        assert "전화" in facts(hook), "a compacted conversation is told again"
        assert "전화" not in facts(hook)
        assert [("전화" in facts(hook)) for _ in range(9)].count(True) == 1, "and again every tenth message"
        bd("create", "--title", "새 일")
        assert "새 일" in facts(hook), "a changed list is told at once"
        assert "새 일" in facts(hook.replace('"s"', '"other"')), "another conversation has not heard it"

        first, second = (row["id"] for row in json.loads(bd("list", "--json")))
        bd("defer", first)
        bd("dep", "add", second, first)
        said = facts()
        assert "Open errands: 0 to do now; not to do now: 1 blocked, 1 put off" in said and "none" not in said, "errands that wait are counted, never dropped: " + said
        assert beat() == BEAT_SECONDS, "nothing to do now, so no errand heartbeat"
        bd("undefer", first)
        bd("update", first, "--due", "2020-01-02T09:30:00")
        soon = time.localtime(time.time() + 3600)
        bd("create", "--title", "곧", "--due", time.strftime("%Y-%m-%dT%H:%M:%S", soon))
        said = facts()
        assert "2 to do now" in said and "OVERDUE since 01-02 09:30" in said and time.strftime("곧 due %m-%d %H:%M", soon) in said and "1 blocked" in said, said
        assert beat() == ERRAND_BEAT_SECONDS

        for row in json.loads(bd("list", "--json")):
            bd("defer", row["id"])
        bd("update", second, "--due", "2020-01-03T09:30:00")
        said = facts(hook)
        assert "0 to do now" in said and said.count("OVERDUE since") == 2 and "01-03 09:30 (put off)" in said, "a passed deadline is named even when the errand waits: " + said
        assert "OVERDUE" not in facts(hook) and beat() == BEAT_SECONDS, "and named once"
        bd("undefer", first)
        bd("update", first, "--status", "in_progress")
        said = facts()
        assert "1 to do now" in said and "01-02 09:30 (in progress)" in said, "a started errand is still to do: " + said
        assert beat() == ERRAND_BEAT_SECONDS, "a started errand keeps the errand heartbeat"


def test():
    global ERRANDS
    ERRANDS = os.path.join(tempfile.gettempdir(), "jarvis-test-has-no-errands")
    test_errands()
    test_first_start()
    test_own_account()
    test_light_comes_back()
    test_gate()
    for turn in TURNS:
        turn()
    assert spoken_part("Done, boss.\n---\n- 목록") == "Done, boss."
    assert spoken_part("The 빌드 is done.") == "The is done."
    assert spoken_part("10시 35분입니다, 보스.\nIt is 10:35, boss.") == "It is 10:35, boss.", "a Korean line is never read by the English voice"
    for words in ("자비스야 그만", "Jarvis, stop", "차비스 멈춰", "그만 해", "그만해줘"):
        t, said, notes = quiet_talk()
        heard(t, words)
        assert t.stopped and {"hush": True} in said, words
    assert named("지우지 마") == "자비스 지우지 마" and named("다비스 몇 시야") == "자비스 몇 시야", "only a word like the name is taken for the name"
    for words in ("빌드 다시 돌려", "그 PR 닫아", "회의 시간 줄여줘", "코드 분해해서 설명해줘"):
        assert gesture(words) is None, words
    for words in ("돌려봐", "더 크게 해줘", "확대해줘", "원래대로 돌려줘", "make it bigger", "이거 치워줘", "spin it"):
        assert gesture(words), words
    t, said, _ = quiet_talk()
    heard(t)
    t.click()
    del said[:]
    t.bridged("One moment, boss.")
    t.reply("Two meetings, boss.")
    assert not said, "after he is sent away he does not speak the old answer"
    t.quiet_until = 0
    t.reply("The long job is done, boss.")
    assert said == ["The long job is done, boss."], "a later report is spoken"
    t.subtitle("One. Two.", "하나. 둘. 셋. 넷.")
    t.subtitle("Three.", "다섯.")
    assert t.korean["One."] == "하나. 둘." and t.korean["Two."] == "셋. 넷." and t.korean["Three."] == "다섯.", t.korean
    assert STOP.match("자비스, 그만!") and STOP.match("Stop.") and not STOP.match("그만두지 말고 계속해")
    assert replies({"type": "assistant", "message": {"content": [{"type": "text", "text": "Hi"}, {"type": "tool_use"}]}}) == ["Hi"]
    assert replies({"type": "user", "message": {"content": "x"}}) == []
    assert replies({"type": "assistant", "isSidechain": True, "message": {"content": [{"type": "text", "text": "x"}]}}) == []
    assert called("자비스") == "" and called("헤이 자비스 오늘 일정 알려줘") == "오늘 일정 알려줘" and called("Hey Jarvis, what's next?") == "what's next?"
    assert called("서비스 신청은 내일까지") is None and called("자, 비스듬히 놓아 주세요") is None and called("자비스야 지금 몇 시야") == "지금 몇 시야"
    for name in ("자비스", "자비수", "차비스", "야차비스", "야 자비스!", "자비스야", "자 비스", "저비스.", "Jarvis?", "hey Jarvis"):
        assert called(name) == "", name
    assert called("자비스 오늘 일정 알려줘") == "오늘 일정 알려줘"
    assert not open_question("⏺ Bash(grep -q '❯ 1. 병합 승인')\n" + "─" * 60 + "\n❯ \n" + "─" * 60 + "\n  ⏵⏵ auto mode on\n")
    assert open_question("─" * 60 + "\n Bash command\n   rm -r x\n Do you want to proceed?\n ❯ 1. Yes\n   2. No\n\n Esc to cancel\n")
    box = "\n" + "─" * 40 + "\n❯ 다음 말\n" + "─" * 40 + "\n"
    assert early_part("❯ 옛 질문\n⏺ Old.\n  KO: 옛\n❯ 지금 몇 시야?\n⏺ Six, boss.\n  KO: 여섯" + box) == "Six, boss.", "dictated words have no (voice) in front"
    assert early_part("❯ (voice) 옛 질문\n⏺ Old.\n  KO: 옛\n❯ (voice) 새 질문\n⏺ Six, bo" + box) == "", "never the answer to an older question"
    for name in ("jarvis", "jarvis_talk.py", "jarvis_world.py", "jarvis_approve.py", "jarvis_gate.py", "converse", "voice"):
        for body in ast.walk(ast.parse(open(os.path.join(HERE, name), encoding="utf-8").read())):
            if isinstance(body, (ast.ClassDef, ast.Module)):
                names = [d.name for d in body.body if isinstance(d, ast.FunctionDef) and not d.decorator_list]
                assert len(names) == len(set(names)), "%s defines one name twice: %s" % (name, sorted(n for n in set(names) if names.count(n) > 1))
    answer = "All clear, boss. Nothing stuck.\nKO: 이상 없습니다, 보스. 막힌 것도 없습니다.\n---\n표"
    assert spoken_part(answer) == "All clear, boss. Nothing stuck." and korean_part(answer) == "이상 없습니다, 보스. 막힌 것도 없습니다."
    t0 = Talk(lambda text: None)
    t0.light = Light()
    t0.subtitle(spoken_part(answer), korean_part(answer))
    assert t0.korean["Nothing stuck."] == "막힌 것도 없습니다."
    assert gesture("분해해 봐") == {"explode": 1.3} and gesture("이거 닫아") == {"close": True} and gesture("오늘 일정 알려줘") is None
    assert gesture("고객사에 보낼 메일을 조금 더 크게 다듬어서 다시 정리해 줘") is None
    for other in ("서비스 점검", "자비로 냈어", "디자인 비슷해", "이 서비스는 별로야"):
        assert called(other) is None, other
    assert IRON_MAN.search("I am Iron Man.") and IRON_MAN.search("아이 엠 아이언맨") and not IRON_MAN.search("아이언맨 봤어?")
    use = lambda name: {"type": "assistant", "message": {"content": [{"type": "tool_use", "name": name}]}}
    assert bridge(use("mcp__claude_ai_Notion__notion-calendar-list-events")) == "Checking your calendar, boss."
    assert bridge(use("Bash")) == "One moment, boss." and bridge(use("ToolSearch")) is None and bridge({"type": "user"}) is None
    notes = []
    t = Talk(notes.append)
    t.knows_owner = True
    t.light.show = lambda **what: None
    t.brain.ask = lambda text: notes.append(text) or True
    t.brain.interrupt = lambda: notes.append("interrupt")
    t.behind = lambda work: None
    t.brain.drop, t.brain.take = lambda: None, lambda: None
    t.mode = "standby"
    t.event({"event": "heard", "text": "우리끼리 하는 얘기", "cut": ""})
    assert t.mode == "standby" and not notes, "talk not meant for Jarvis must go nowhere"
    t.event({"event": "heard", "text": "자비스", "cut": ""})
    assert t.mode == "listening" and len(notes) == 1 and notes.pop().startswith("JARVIS: ")
    t.event({"event": "heard", "text": "오늘 일정 뭐야", "cut": "The build"})
    assert notes[-1] == "(cut you off at: The build) 오늘 일정 뭐야" and t.mode == "thinking"
    t.event({"event": "heard", "text": "그만", "cut": ""})
    assert notes[-1] == "interrupt" and t.mode == "listening"
    t.brain.take = lambda: "아틀라스 마스터"
    t.event({"event": "heard", "text": "지지이 마스터", "cut": ""})
    assert notes[-1] == "나: 아틀라스 마스터", "dictation wins and nothing is sent twice"
    t.mode = "standby"
    t.click()
    assert t.mode == "listening"
    t.click()
    assert t.mode == "standby", "a second click sends him back to rest"
    said = []
    t.order = lambda **what: "resting" in what or said.append(what) or True
    t.quiet_until = 0
    t.reply("Hi")
    t.mute(True)
    t.reply("Hi")
    assert said == [{"say": "Hi"}, {"hush": True}]
    t.muted, before = False, len(notes)
    t.reply("---")
    assert len(said) == 2 and len(notes) == before
