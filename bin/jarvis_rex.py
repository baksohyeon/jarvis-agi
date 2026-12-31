import json, os, re, shlex, shutil, time
from concurrent import futures
from typing import Any, Dict, List, Optional, Tuple

import jarvis_crew as crew

DROP = ("REX_SERVER", "REX_SESSION", "REX_BLOCK", "REX_CLIENT")
MISSING = ("no rex server", "no such file", "connection refused", "not running", "failed to connect", "cannot connect", "could not connect")
START_SECONDS = 3.0
BLOCK = re.compile(r"block:[0-9a-f-]{36}")
WORKSPACE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.realpath(__file__))))


def rex(*args: str) -> str:
    done = crew.run(["rex", "--autostart=false", "--timeout", "5s", *args], 8, DROP)
    if done.returncode:
        detail = crew.masked((done.stderr.strip().splitlines() or [""])[0])[:280]
        if any(words in detail.casefold() for words in MISSING):
            raise crew.Absent("Rex is not running.")
        if "timeout" in detail.casefold() or "deadline" in detail.casefold():
            raise crew.Lost(detail)
        raise crew.Refused(detail or "Rex did not complete the operation.")
    return done.stdout


def result(*args: str) -> Any:
    try:
        return json.loads(rex(*args))
    except ValueError as e:
        raise crew.Lost("Rex gave an answer that could not be read.") from e


def at(block: Dict[str, Any]) -> Tuple[str, ...]:
    return ("-s", block["session_id"], "-b", block["block_id"])


def blocks() -> List[Dict[str, Any]]:
    found = []
    for session in result("ls", "--json")["sessions"]:
        try:
            rows = result("block", "ls", "-s", session["session_id"], "--short=false", "--json")["blocks"]
        except crew.Refused:
            continue
        found += [dict(row, session_id=session["session_id"], session=session.get("label") or "") for row in rows
                  if (row.get("flavor") or "").startswith("com.superlogical.terminal.")]
    return found


def told(block: Dict[str, Any]) -> Dict[str, Any]:
    records = result("block", "call", *at(block), "program_status").get("records") or []
    return next((record for record in records if crew.known(record.get("effective_app") or "")), {})


def kind_of(block: Dict[str, Any], record: Dict[str, Any]) -> str:
    front = result("block", "call", *at(block), "process").get("foreground") or {}
    if not front:
        return ""
    if (record.get("owner") or {}).get("pid") == front.get("pid"):
        return crew.known(record["effective_app"])
    named = next(filter(None, (crew.known(front.get(key) or "") for key in ("argv0", "invoked_path", "name"))), "")
    if named or front.get("name") != "node":
        return named
    line = crew.run(["/bin/ps", "-o", "command=", "-p", str(front["pid"])], 3).stdout
    try:
        words = shlex.split(line)[:3]
    except ValueError:
        words = line.split()[:3]
    return next(filter(None, map(crew.known, words)), "")


def seen(block: Dict[str, Any]) -> Optional[crew.Agent]:
    try:
        record = told(block)
        kind = kind_of(block, record)
    except crew.Refused:
        return None
    return crew.Agent("rex:" + block["block_id"], kind, record.get("state") or "unknown", block.get("label") or block["session"]) if kind else None


class Pane:
    def __init__(self, block: Dict[str, Any], kind: str):
        self.block, self.kind = block, kind

    def look(self, prompt: str) -> crew.Look:
        record = told(self.block)
        box, seen = crew.read_box(rex("capture", *at(self.block), "--trim", "--format", "vt")[-60000:], prompt, self.kind)
        return crew.Look(box, seen, record.get("state") or "unknown", record.get("updated_at") or "")

    def paste(self, prompt: str, ticket: str) -> None:
        rex("send", *at(self.block), "--", "\x1b[200~" + prompt + "\x1b[201~\r")

    def enter(self) -> None:
        rex("send-key", *at(self.block), "enter")


class Rex:
    name = "rex"

    def up(self) -> bool:
        try:
            rex("ls", "--json")
            return True
        except (crew.Refused, crew.Lost):
            return False

    def agents(self) -> List[crew.Agent]:
        with futures.ThreadPoolExecutor(8) as pool:
            return [agent for agent in pool.map(seen, blocks()) if agent]

    def block(self, wanted: str) -> Dict[str, Any]:
        found = [block for block in blocks() if block["block_id"] == wanted]
        if not found:
            raise crew.Refused("That Rex pane is gone. Look with agent_list.")
        return found[0]

    def pane(self, wanted: str) -> Pane:
        block = self.block(wanted)
        kind = kind_of(block, told(block))
        if not kind:
            raise crew.Refused("No agent is running in that Rex pane now.")
        return Pane(block, kind)

    def send(self, wanted: str, prompt: str) -> None:
        crew.deliver(self.pane(wanted), prompt, "")

    def settle(self, wanted: str, doubt: crew.Doubt, again: bool) -> None:
        crew.settle(self.pane(wanted), doubt)

    def start(self, kind: str, path: str, prompt: str) -> crew.Agent:
        program = shutil.which(crew.PROGRAMS.get(kind, kind))
        if not program:
            raise crew.Refused("%s is not installed on this Mac." % kind)
        label = "Jarvis " + kind
        before = ["rex:" + block["block_id"] for block in blocks()]
        sessions = result("ls", "--json")["sessions"]
        home = next((s for s in sessions if s.get("label") == "Jarvis"), sessions[0] if len(sessions) == 1 else None)
        launch = ("--cwd", path or WORKSPACE, "--keep-open", "--shell=none", "--json", "--", program, *crew.KINDS[kind], prompt)
        made: List[str] = []
        try:
            if home:
                said = rex("run", "-s", home["session_id"], "--focus=false", "--label", label, *launch)
            else:
                said = rex("new", "Jarvis", "--window", label, *launch)
            made = BLOCK.findall(said)
        except crew.Lost:
            pass
        doubt = crew.Unseen(kind, before, made)
        agent = self.find(doubt)
        if not agent:
            raise crew.Unsure(doubt)
        return agent

    def find(self, doubt: Any) -> Any:
        kind = doubt.kind
        until = time.monotonic() + START_SECONDS
        made = None
        while True:
            try:
                fresh = [block for block in blocks() if (block["block_id"] in doubt.made if doubt.made else "rex:" + block["block_id"] not in doubt.before
                         and (block.get("label") == "Jarvis " + kind or block["session"] == "Jarvis"))]
                for block in fresh:
                    record = told(block)
                    state = (record.get("state") or "unknown") if kind_of(block, record) == kind else "ended"
                    made = crew.Agent("rex:" + block["block_id"], kind, state, block.get("label") or "")
            except (crew.Lost, crew.Refused):
                pass
            if (made and made.state not in ("unknown", "ended")) or time.monotonic() >= until:
                return made
            time.sleep(.2)

    def read(self, wanted: str) -> Tuple[str, str, str]:
        block = self.block(wanted)
        record = told(block)
        kind = kind_of(block, record) or crew.known(record.get("effective_app") or "") or crew.known((block.get("label") or "").removeprefix("Jarvis "))
        if not kind:
            raise crew.Refused("No agent has run in that Rex pane.")
        tail = rex("capture", *at(block), "--trim", "--unwrap")[-12000:].splitlines()[-32:]
        return kind, record.get("state") or "unknown", "\n".join(tail)
