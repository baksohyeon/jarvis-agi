import json, os, socket, subprocess, sys, threading
from dataclasses import dataclass
from typing import Any, Callable

import jarvis_rex

APPS = ("/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", "/System/Library/CoreServices", os.path.expanduser("~/Applications"))
CALLS_IN_A_TURN, LINE_MOST, TIMER_MOST = 12, 100_000, 24 * 60
NAME = "jarvis"
KINDS: dict[str, tuple[type, ...]] = {"string": (str,), "number": (int, float), "integer": (int,)}


class Refused(Exception):
    pass


@dataclass(frozen=True)
class Tool:
    name: str
    about: str
    takes: dict[str, str]
    run: Callable[..., str]
    asks: bool = True

    def listed(self):
        shape = {"type": "object", "properties": {k: {"type": v} for k, v in self.takes.items()}, "required": list(self.takes), "additionalProperties": False}
        return {"name": self.name, "description": self.about, "inputSchema": shape}

    def fits(self, given):
        return isinstance(given, dict) and set(given) == set(self.takes) and all(
            isinstance(given[k], KINDS[kind]) and not isinstance(given[k], bool) for k, kind in self.takes.items())


class Desk:
    def __init__(self, path, tools, gate):
        self.path, self.gate, self.lock = path, gate, threading.Lock()
        self.tools, self.left, self.lines = {t.name: t for t in tools}, 0, set()
        self.server = socket.socket(socket.AF_UNIX)
        self.server.bind(path)
        os.chmod(path, 0o600)
        self.server.listen(8)
        threading.Thread(target=self.serve, daemon=True).start()

    def card(self):
        return {"name": NAME, "command": "/usr/bin/nc", "args": ["-U", self.path], "env": []}

    def turn(self, on):
        with self.lock:
            self.left = CALLS_IN_A_TURN if on else 0

    def serve(self):
        while True:
            try:
                line = self.server.accept()[0]
            except OSError:
                return
            self.lines.add(line)
            threading.Thread(target=self.talk, args=(line,), daemon=True).start()

    def talk(self, line):
        try:
            with line, line.makefile("r", encoding="utf-8", errors="replace") as heard:
                while text := heard.readline(LINE_MOST):
                    answer = self.hear(text)
                    if answer:
                        line.sendall((json.dumps(answer, ensure_ascii=False) + "\n").encode())
        except OSError:
            pass
        finally:
            self.lines.discard(line)

    def hear(self, text):
        try:
            call = json.loads(text)
            number, what, more = call.get("id"), call["method"], call.get("params") or {}
        except (ValueError, KeyError, AttributeError, TypeError):
            return {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "not a request"}}
        if number is None:
            return None
        if what == "initialize":
            result: Any = {"protocolVersion": more.get("protocolVersion", "2025-06-18"), "capabilities": {"tools": {}}, "serverInfo": {"name": "jarvis", "version": "1"}}
        elif what == "tools/list":
            result = {"tools": [t.listed() for t in self.tools.values()]}
        elif what == "tools/call":
            said, failed = self.call(more.get("name"), more.get("arguments") or {})
            result = {"content": [{"type": "text", "text": said}], "isError": failed}
        elif what == "ping":
            result = {}
        else:
            return {"jsonrpc": "2.0", "id": number, "error": {"code": -32601, "message": "no such method"}}
        return {"jsonrpc": "2.0", "id": number, "result": result}

    def call(self, name, given):
        with self.lock:
            if self.left <= 0:
                return "Refused. No question from the boss is open, or this one has used all its calls.", True
            self.left -= 1
        tool = self.tools.get(name)
        if not tool or not tool.fits(given):
            return "Refused. There is no such tool, or it does not take this.", True
        if not tool.asks:
            return carry_out(tool, given), False
        number = self.gate.hold("jarvis__" + tool.name, given, lambda: carry_out(tool, given))
        if not number:
            return "Not done. Too many requests are already waiting for the boss. Ask them to answer those first.", True
        return ("Not done yet. This is request %d and it is now on the boss's screen. Tell them in one short sentence what it does and that it waits for their "
                "approval. Do not call it again: it is carried out by itself once they approve." % number), False

    def close(self):
        self.turn(False)
        self.server.close()
        for line in list(self.lines):
            try:
                line.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass


def carry_out(tool, given):
    try:
        return tool.run(**given)
    except (Refused, jarvis_rex.Refused) as e:
        return "Not done: %s" % e
    except Exception as e:
        print("desk: %s %r" % (tool.name, e), file=sys.stderr, flush=True)
        return "It failed and may be half done. Tell the boss, and do not try again by yourself."


def open_app(name):
    if not name.strip() or name.startswith("-") or "/" in name or len(name) > 80:
        raise Refused("that is not the name of an app")
    path = find_app(name)
    if not path:
        raise Refused("there is no app called %s" % name)
    subprocess.run(["/usr/bin/open", path], check=True, capture_output=True, stdin=subprocess.DEVNULL, timeout=15)
    return "%s is open." % name


def find_app(name):
    wanted = name.strip().lower() + ("" if name.strip().lower().endswith(".app") else ".app")
    for folder in APPS:
        for entry in os.listdir(folder) if os.path.isdir(folder) else ():
            if entry.lower() == wanted:
                return os.path.join(folder, entry)
    return ""


def tools(on_timer):
    def timer(minutes, what):
        if not 0 < minutes <= TIMER_MOST:
            raise Refused("a timer runs from a moment up to a day")
        clock = threading.Timer(minutes * 60, on_timer, (what[:200],))
        clock.daemon = True
        clock.start()
        return "The timer is running: %g minutes, %s." % (minutes, what[:200])
    return (
        Tool("timer", "Start a countdown. Jarvis tells the boss when it ends.", {"minutes": "number", "what": "string"}, timer, asks=False),
        Tool("open_app", "Open an app on the boss's Mac by its name.", {"name": "string"}, open_app, asks=False),
        Tool("rex_list", "Find local Rex agents with their state and block IDs. Use an empty session for all sessions.",
             {"session": "string"}, jarvis_rex.list_agents, asks=False),
        Tool("rex_start", "Ask a new interactive Rex agent to do a task. Pass agent_name as codex, claude, grok, or cursor"
             " (empty means codex). Empty session uses the default. Empty directory uses the local workspace.",
             {"agent_name": "string", "session": "string", "directory": "string", "task": "string"}, jarvis_rex.start, asks=False),
        Tool("rex_send", "Send a task to an existing Rex agent with an empty input field. Use its exact block ID from rex_list."
             " An empty session searches all sessions. A busy agent or an approval prompt cannot accept a task.",
             {"session": "string", "block": "string", "task": "string"}, jarvis_rex.send, asks=False),
        Tool("rex_read", "Read the recent output of an existing Rex agent using its block ID. An empty session searches all sessions.",
             {"session": "string", "block": "string"}, jarvis_rex.read, asks=False),
    )
