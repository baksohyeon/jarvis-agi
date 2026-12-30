import json
import re
import time

ADDRESS = re.compile(r"^(?:(?:hey[, ]+)?jarvis|자비스(?:야|님)?)[, ]+", re.I)
TIME = re.compile(
    r"(?:지금\s*(?:몇\s*시(?:야|예요|인가요)?|시간(?:이|은)?\s*(?:언제야|뭐야|어떻게\s*돼|알려\s*줘))"
    r"|몇\s*시(?:야|예요|인가요)|what(?:\s+is|'s)\s+the\s+time(?:\s+now)?|what\s+time\s+is\s+it(?:\s+now)?)",
    re.I,
)
TIMER = re.compile(
    r"(?:(?:타이머\s*)?(?P<ko>\d{1,5})\s*(?P<ko_unit>초|분|시간)\s*(?:타이머\s*)?(?:맞춰|설정해|켜)\s*(?:줘|주세요)?"
    r"|(?:set|start)(?:\s+me)?\s+(?:a\s+)?(?P<en>\d{1,5})[ -]+(?P<en_unit>second|minute|hour)s?\s+timer)",
    re.I,
)
AGENTS = re.compile(r"(?:(?:(?P<ko>rex|렉스|orca|오르카)\s*(?:에이전트\s*)?|에이전트\s*)(?:상태|목록)(?:\s*(?:알려\s*줘|보여\s*줘))?"
                    r"|(?:list|show)\s+(?:the\s+)?(?:(?P<en>rex|orca)\s+)?agents)", re.I)
PLACES = {"rex": "rex", "렉스": "rex", "orca": "orca", "오르카": "orca"}
STATES = {"working": "작업 중", "idle": "대기", "done": "완료", "blocked": "확인 대기", "error": "오류", "unknown": "상태 모름"}
UNITS = {"초": (1, "second"), "분": (60, "minute"), "시간": (3600, "hour"),
         "second": (1, "second"), "minute": (60, "minute"), "hour": (3600, "hour")}


def answer(request, call, now=time.localtime):
    text = re.sub(r"^\((?:voice|typed|text)\)\s+", "", request).strip().rstrip(" .?!。")
    text = ADDRESS.sub("", text).strip()
    if TIME.fullmatch(text):
        current = now()
        hour, minutes = current.tm_hour % 12 or 12, current.tm_min
        period, period_ko = ("a.m.", "오전") if current.tm_hour < 12 else ("p.m.", "오후")
        return f"It's {hour}:{minutes:02d} {period}, boss.\nKO: {period_ko} {hour}시 {minutes}분입니다, 보스."
    timer = TIMER.fullmatch(text)
    if timer:
        value = int(timer["ko"] or timer["en"])
        count, unit = UNITS[timer["ko_unit"] or timer["en_unit"].lower()]
        seconds = value * count
        if 0 < seconds <= 86400 and call("timer", minutes=seconds / 60, what="타이머"):
            plural = "" if value == 1 else "s"
            korean = {"second": "초", "minute": "분", "hour": "시간"}[unit]
            return f"I've started a timer for {value} {unit}{plural}, boss.\nKO: {value}{korean} 타이머를 시작했습니다, 보스."
    asked = AGENTS.fullmatch(text)
    if asked and (found := call("agent_list", where=PLACES.get((asked["ko"] or asked["en"] or "").lower(), ""))) is not None:
        told = json.loads(found)
        entries, missed = told["agents"], [name.capitalize() for name in told["could_not_read"]]
        gap = (" I could not read %s." % " or ".join(missed), " %s는 읽지 못했습니다." % ", ".join(missed)) if missed else ("", "")
        if missed and not entries:
            return f"I could not read {' or '.join(missed)}, boss.\nKO: {', '.join(missed)}를 읽지 못했습니다, 보스."
        if not entries:
            return f"There are no active agents, boss.{gap[0]}\nKO: 실행 중인 에이전트가 없습니다, 보스.{gap[1]}"
        panel = "\n".join(f"- {entry['where'].capitalize()} · {entry['title']} · {entry['kind']} · {STATES.get(entry['state'], entry['state'])}" for entry in entries)
        plural = "" if len(entries) == 1 else "s"
        return f"I found {len(entries)} agent{plural}, boss.{gap[0]}\nKO: 에이전트 {len(entries)}개를 찾았습니다, 보스.{gap[1]}\n---\n{panel}"
    return None
