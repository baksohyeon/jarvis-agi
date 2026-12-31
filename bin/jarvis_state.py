from dataclasses import dataclass
from enum import Enum
from typing import NamedTuple


class Turn(Enum):
    IDLE, AWAITING, DISMISSED = range(3)


class At(Enum):
    STANDBY, LISTENING, HEARING, THINKING, SPEAKING = "standby", "listening", "hearing", "thinking", "speaking"


class Written(Enum):
    HEARTBEAT, SENT, DIRECT = "heartbeat", "sent", "direct"


@dataclass(frozen=True)
class NoCard:
    text = ""


@dataclass(frozen=True)
class BrainQuestion:
    text: str


@dataclass(frozen=True)
class Request:
    text: str


@dataclass(frozen=True)
class AgentQuestion:
    text: str


def card(question, request, agent):
    return BrainQuestion(question) if question else Request(request) if request else AgentQuestion(agent) if agent else NoCard()


class Off(NamedTuple):
    turn: Turn = Turn.IDLE


class Waking(NamedTuple):
    turn: Turn = Turn.IDLE
    deaf: bool = False
    engine: object = None


class Awake(NamedTuple):
    at: At
    turn: Turn = Turn.IDLE
    deaf: bool = False
    engine: object = None


class Voice(NamedTuple):
    pass


class Ptt(NamedTuple):
    held: bool = False


class Muted(NamedTuple):
    then: str = "voice"


def mode(state):
    if isinstance(state, Off):
        return ""
    return "waking" if isinstance(state, Waking) else state.at.value


def attentive(state):
    return At.THINKING if state.turn is Turn.AWAITING else At.LISTENING


def awake(state, at):
    return Awake(at, state.turn, state.deaf, state.engine)


def step(state, event, given=None):
    if event == "turn":
        return state._replace(turn=given)
    if isinstance(state, Off):
        if event == "engine" and given:
            return Waking(state.turn, False, given)
        return Waking(state.turn) if event == "wake" else state if event == "off" else None
    if event == "off":
        return Off(state.turn)
    if event == "engine":
        return state._replace(engine=given)
    if event == "lost":
        return Waking(state.turn)
    if event == "deaf":
        return state._replace(deaf=given)
    if event == "attend":
        return awake(state, attentive(state))
    if event == "wake":
        return None
    if event in ("await", "rest", "heard_out"):
        if not isinstance(state, Awake):
            return None
        wanted = {"await": (At.LISTENING, state.turn is Turn.AWAITING), "rest": (At.THINKING, state.turn is not Turn.AWAITING),
                  "heard_out": (At.HEARING, True)}[event]
        return awake(state, attentive(state)) if state.at is wanted[0] and wanted[1] else None
    return awake(state, At(event))


def forced(state, name):
    if name == "":
        return Off(state.turn)
    deaf, engine = getattr(state, "deaf", False), getattr(state, "engine", None)
    return Waking(state.turn, deaf, engine) if name == "waking" else Awake(At(name), state.turn, deaf, engine)


def with_pending(turn, pending):
    return Turn.AWAITING if pending else Turn.IDLE if turn is Turn.AWAITING else turn


def with_stopped(turn, stopped):
    return Turn.DISMISSED if stopped else Turn.IDLE if turn is Turn.DISMISSED else turn


def microphone(mic):
    if isinstance(mic, Muted):
        return "closed"
    return "open" if isinstance(mic, Voice) else "held" if mic.held else "released"


def input_of(mic):
    return mic.then if isinstance(mic, Muted) else "ptt" if isinstance(mic, Ptt) else "voice"


def mic_for(kind, muted):
    return Muted(kind) if muted else Ptt() if kind == "ptt" else Voice()
