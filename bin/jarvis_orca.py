import json, uuid
from typing import Any, Dict, List, Tuple

import jarvis_crew as crew

DROP = ("ORCA_PANE_KEY", "ORCA_TERMINAL_HANDLE")
STATES = {"waiting": "blocked"}
SAID = {"agent_prompt_blocked": "That agent is waiting for an answer to a question on its own screen. The task was not sent.",
        "selector_not_found": "Orca does not know that folder yet. Add it in Orca, or use Rex."}


def orca(*args: str, seconds: float = 12) -> Any:
    done = crew.run(["orca", *args, "--json"], seconds, DROP)
    try:
        said = json.loads(done.stdout)
    except ValueError as e:
        raise crew.Lost("Orca gave an answer that could not be read.") from e
    if said.get("ok"):
        return said["result"]
    error = said.get("error") or {}
    code, data = error.get("code") or "", error.get("data") or {}
    if code == "runtime_unavailable" and data.get("requestSent") is not True:
        raise crew.Absent("Orca is not running.")
    if data.get("effectsApplied") is False or data.get("requestSent") is False or code.endswith(("not_found", "invalid_argument")):
        raise crew.Refused(SAID.get(code) or crew.masked(str(error.get("message") or code))[:280])
    raise crew.Lost(code or "Orca did not say what happened.")


class Pane:
    def __init__(self, handle: str, kind: str, address: str):
        self.handle, self.kind, self.address = handle, kind, address

    def look(self, prompt: str) -> crew.Look:
        row = next((r for r in rows() if r["address"] == self.address), {})
        shown = orca("terminal", "read", "--terminal", self.handle, "--screen")["terminal"]
        if shown.get("source") != "screen":
            return crew.Look(crew.Box.HIDDEN, 0, row.get("state") or "unknown", str(row.get("stamp") or ""))
        box, seen = crew.read_box("\n".join(shown.get("tail") or []), prompt, self.kind)
        if box in (crew.Box.EMPTY, crew.Box.OURS) and shown.get("draft"):
            box = crew.Box.OURS if crew.squash(str(shown["draft"])) == crew.squash(prompt) else crew.Box.DRAFT
        return crew.Look(box, seen, row.get("state") or "unknown", str(row.get("stamp") or ""))

    def paste(self, prompt: str, ticket: str) -> None:
        orca("terminal", "send", "--terminal", self.handle, "--text", prompt, "--enter", "--retry-request", ticket)

    def enter(self) -> None:
        orca("terminal", "send", "--terminal", self.handle, "--enter")


class Chat:
    def __init__(self, row: Dict[str, Any]):
        self.row = row

    def look(self, prompt: str) -> crew.Look:
        said = orca("agent", "read", "--id", self.row["id"], "--limit", "100")["entries"]
        seen = sum(e.get("role") == "user" and crew.squash(prompt) in crew.squash(str(e.get("text") or "")) for e in said)
        return crew.Look(crew.Box.HIDDEN, seen, "unknown", "")


def rows() -> List[Dict[str, Any]]:
    found: List[Dict[str, Any]] = []
    for a in orca("agent", "list")["agents"]:
        kind, chat, handle = crew.known(a.get("agent") or ""), a.get("kind") == "chat", a.get("terminalHandle") or ""
        if not kind or not (chat or handle):
            continue
        state = a.get("state") or "unknown"
        found.append({"address": "orca:" + (handle or a["orcaSessionId"]), "kind": kind, "chat": chat, "handle": handle, "id": a.get("orcaSessionId") or "",
                      "state": STATES.get(state, state), "stamp": a.get("updatedAt"), "title": a.get("workspace") or a.get("title") or ""})
    held = {row["handle"] for row in found}
    for t in orca("terminal", "list")["terminals"]:
        kind = crew.known(t.get("agentIdentity") or "")
        if kind and t["handle"] not in held and t.get("verdict") == "live":
            found.append({"address": "orca:" + t["handle"], "kind": kind, "chat": False, "handle": t["handle"], "id": "", "state": "unknown", "stamp": "", "title": t.get("title") or ""})
    return found


class Orca:
    name = "orca"

    def up(self) -> bool:
        try:
            orca("status")
            rows()
            return True
        except (crew.Refused, crew.Lost):
            return False

    def agents(self) -> List[crew.Agent]:
        return [crew.Agent(row["address"], row["kind"], row["state"], row["title"], row["chat"]) for row in rows()]

    def row(self, wanted: str) -> Dict[str, Any]:
        found = [row for row in rows() if row["address"] == "orca:" + wanted]
        if not found:
            raise crew.Refused("That Orca agent is gone. Look with agent_list.")
        return found[0]

    def send(self, wanted: str, prompt: str) -> None:
        row = self.row(wanted)
        if not row["chat"]:
            crew.deliver(Pane(row["handle"], row["kind"], row["address"]), prompt, str(uuid.uuid4()))
            return
        if row["state"] == "blocked":
            raise crew.Refused(SAID["agent_prompt_blocked"])
        chat = Chat(row)
        before = chat.look(prompt)
        try:
            orca("agent", "send", "--id", row["id"], "--text", prompt)
        except crew.Lost:
            crew.settle(chat, crew.Doubt(prompt, before, ""))

    def settle(self, wanted: str, doubt: crew.Doubt, again: bool) -> None:
        row = self.row(wanted)
        if row["chat"]:
            crew.settle(Chat(row), doubt)
            return
        pane = Pane(row["handle"], row["kind"], row["address"])
        try:
            now = pane.look(doubt.prompt)
            if again and doubt.before.box is now.box is crew.Box.EMPTY and now.state in crew.READY and not crew.arrived(now, doubt.before):
                pane.paste(doubt.prompt, doubt.ticket)
        except crew.Lost:
            pass
        crew.settle(pane, doubt)

    def start(self, kind: str, path: str, prompt: str) -> crew.Agent:
        if not path:
            raise crew.Refused("Say which project folder. In Orca the agent works in a folder that Orca already knows.")
        before = [row["address"] for row in rows()]
        name = {"agy": "antigravity"}.get(kind, kind)
        try:
            made = orca("agent", "launch", "--agent", name, "--worktree", "path:" + path, "--prompt", prompt, seconds=30)["outcome"]
        except crew.Lost as e:
            try:
                found = self.find((kind, before))
            except (crew.Lost, crew.Refused):
                found = None
            if not found:
                raise crew.Unsure((kind, before)) from e
            return found
        address = made["handle"] if made.get("kind") == "terminal" else made["sessionId"]
        try:
            row = next((r for r in rows() if address in (r["handle"], r["id"])), {})
        except (crew.Lost, crew.Refused):
            row = {}
        return crew.Agent(row.get("address") or "orca:" + address, kind, row.get("state") or "unknown", row.get("title") or "")

    def find(self, doubt: Any) -> Any:
        kind, before = doubt
        fresh = [row for row in rows() if row["address"] not in before and row["kind"] == kind]
        return crew.Agent(fresh[0]["address"], kind, fresh[0]["state"], fresh[0]["title"]) if fresh else None

    def read(self, wanted: str) -> Tuple[str, str, str]:
        row = self.row(wanted)
        if row["id"]:
            try:
                return row["kind"], row["state"], json.dumps(crew.covered(orca("agent", "read", "--id", row["id"], "--limit", "6")), ensure_ascii=False)
            except crew.Refused:
                if row["chat"]:
                    raise
        tail = orca("terminal", "read", "--terminal", row["handle"], "--screen")["terminal"].get("tail") or []
        return row["kind"], row["state"], "\n".join(tail[-32:])
