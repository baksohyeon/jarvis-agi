# Jarvis state machines

This file describes the code as it is now: where state lives, which moves are allowed, what must always hold, and what is still wrong. It keeps no history. For how a rule came about, read `git log` on this file and on the test named beside the rule.

## How to check

| What | Command |
|---|---|
| Regression tests for this file | `~/.local/share/jarvis-tts/bin/python -W ignore test/statemachine_test.py` |
| Handing work to agents | `/usr/bin/python3 test/crew_test.py` |
| Every order of events up to length 9 | `/usr/bin/python3 test/statemachine_orders.py 9` |
| Scripts with their own tests | `bin/jarvis --test`, `bin/jarvis_gate.py --test`, `bin/jarvis_thought.py --test`, `bin/jarvis_interrupt.py --test`, `bin/jarvis_memory.py --test`, `bin/jarvis-latency --test` |
| Result types handled everywhere | `test/types` |

Code stamp: `f4c009dc0db12e2c`

The stamp is a hash of the files in `Document.FILES` in `test/statemachine_test.py`. When one of them changes, the test fails. Check that the tables below still match the code, correct them, then write the value the test prints.

## Scope

- Covered: `launcher.swift`, `bin/jarvis`, `jarvis_talk.py`, `jarvis_approve.py`, `jarvis_gate.py`, `jarvis_world.py`, `jarvis_spare.py`, `jarvis_acp.py`, `jarvis_crew.py`, `jarvis_rex.py`, `jarvis_orca.py`, `jarvis_quick.py`, `jarvis_desk.py`, `jarvis_memory.py`, `jarvis_thought.py`, `jarvis_interrupt.py`, `converse`, `voice`, and the window state of `hologram.swift`.
- Only where they touch the above: `duplex.swift`, `lab`, `speak`, `bin/brain`, `bin/setup`, Claude Code, tmux, Rex, Orca.
- Not covered: drawing in `hologram.swift`, `lab.swift` and `world.swift`.

## Where state lives

### In the running app

| State | Written by | After a restart |
|---|---|---|
| `Talk.mode` | main thread, engine events, start, watch | gone |
| `Talk.input` (`voice`, `ptt`), `mic_muted` | `set_mic`, `wake` | kept in `mic.json` |
| `Talk.held` (talk key down) | press, release, `set_mic`, stop | gone |
| `Talk.muted` (sound off), `Monitor.muted` | menu, `m` key | gone |
| `Talk.engine`, `resting`, `restarts` | start, stop, `engine_died` | gone |
| `Talk.run` (rises at every switch-off), the `power` lock | toggle, stop, `start_engine`, `engine_died` | gone |
| `Talk.asked`, `watches`, `pending`, `stopped`, `spoke`, `said_early` | watch, reply, heard, written, click | gone |
| `Talk.company`, `called_out` (dictation withheld) | voice check, own announcements | gone |
| `Brain.block`, `recording`, `typed`, `mark`, `owed` | open, dictate, take, drop, follow | gone |
| `Mind.running`, `last`, `stopped`, `left`, `part`, `held`, `desk`, `own`, `spare` (`jarvis_acp.py`, seated in place of `Brain` when `brain.json` exists) | ask, serve, hear, expel, interrupt, close | gone, except a brain that reached for a foreign tool: `brain.stopped` keeps it unseated until the brain is chosen again |
| `Spare.turn`, `busy`, `messages`, `process` | ask, stop, think, close, the 10 minute timer | gone. The engine ends with Jarvis because its standard input closes |
| `Crew.doubts` (work whose arrival is unknown, one per agent or app), `Crew.looked`, `Crew.lock` | `agent_send`, `agent_start`, `agent_read` | gone. The same work handed over again counts as new |
| `Light.approving`, `shown_at`, `ticket`, `mode`, `world`, `mic`, `sound_off`, `broken` | `Talk.draw`, `Light.show` | gone. A new window gets all of them in its first line |
| `Desk.now` | Monitor thread (look), click thread (answer) | gone |
| `Gate.waiting`, `licences`, `held`, `outcomes` | hook requests, the user's answers | gone, licences too |
| `Monitor.warned` (the same warning at most every 10 minutes) | alarm | gone |
| `Manners.waiting`, `done` | `news` | kept in `announced.json` |
| `Conversation.todo`, `now`, `hold`, `turn`, `deserted`, `audio`, `mic`, `device_off`, `lost`, `deaf`, `trouble`, `resting`, `words`, `guess`, `finished`, `failures`, `plain` | speaker, listener, commands and hear threads in `converse` | gone |
| `Thought.on`, `kept`, `said`, `last` | `due`, toggle | kept in `thought.json`. The switch is read again before every remark |

### Outside the app

| State | Owner | After a restart |
|---|---|---|
| The brain's screen text, read as `waiting`, `dictating`, `prompt` | Claude Code | lives with the tmux server |
| tmux socket `jarvis`, session `brain` | the one Jarvis holding `jarvis.lock` | stays. The next `Brain.open()` clears it |
| `~/.local/share/jarvis-tts/jarvis.lock` (flock) | `only_one` | released by the system when the process dies |
| `brain.json` (the seated brain, a copy of its entry in `brains.json`), `brain.stopped`, logins | `bin/brain` | stay |
| `interrupt` (announcement level), `memory.json`, `memory.md` | their scripts | stay |
| `today.json`, `errands.md` | the brain. An errand is removed only after proof that it is done | stay. Open errands shorten the check from 3 hours to 30 minutes |
| `latency.jsonl`: one line of numbers per turn answered aloud (talk, recognise, deliver, brain, voice, felt). No words | `Talk.keep_lap`. Read with `bin/jarvis-latency` | stays and grows |
| An agent's status (`idle`, `working`, `blocked`, `done`, `error`) and its time | the agent's hooks, through Rex `program_status` or Orca `agent list` | with Rex and Orca |
| An agent's input box: empty, our text, or a person's text | the person, Jarvis, the agent | with that pane |
| Whisper model (large-v3, or turbo with `JARVIS_WHISPER=turbo`) | environment | fixed when the engine starts |

### In the hologram window (`bin/hologram.swift`)

| Group | Values | Moved by | Must never happen |
|---|---|---|---|
| `mode` | before the first line, off, standby, listening, hearing, thinking, speaking, waking, deaf | standard input only | shown awake while Python is off |
| `approve`, `ticket` | none, or a card with number N | standard input. A button press clears the card in the window first | Python holds a card that the window does not show |
| `card`, `text`, `who` | shown, hidden | standard input, fade timers, taps | gone before it could be seen |
| Input field | closed, open. A draft stays in the field while it is closed | orb click; the input button opens it and a second press closes it; menu; Esc clears the draft and closes; a click elsewhere closes | synthetic input that approves; a draft lost by closing; a reopened draft that is selected, so that one key replaces it |
| `muted` (sound) | on, off | the window's button, and `muted` on standard input | differs from `Monitor.muted` |
| `micMuted`, `ptt`, `holding` | | `mic` on standard input, the talk key | |
| `barHidden` | shown, hidden | right-click menu. Kept in UserDefaults as `jarvis.hologram.barHidden` | Hidden means no bar, no clicks on it, and panels sit closer to the orb |
| `hover`, `barUp`, `tight`, `bright` | layout and looks | a 0.05 second timer; `bright` follows the Mac's light or dark appearance, read every 2 seconds. The window does not read the screen | |

If macOS stops asking for frames, the window draws by its own clock at 60 a second after 0.5 seconds without a frame.

## Talk.mode

| Now | Event | Next |
|---|---|---|
| `""` | toggle (at start, microphone button, talk key) | `waking` |
| `waking` | engine `ready` | `standby` |
| `standby` | `heard` with the name | `listening` (name only) or `thinking` |
| `standby` | `speech`, `ignored`, `stranger`, `heard` without the name | `standby`, dropped. If a stranger said the name, the orb dims briefly |
| `standby` | click on the hologram | `listening` |
| `standby`, `listening` and others | `speaking` | `speaking` |
| `listening`, `thinking`, `speaking` | `speech` | `hearing` |
| `hearing` | `heard` | `thinking`, or `listening` for a stop or action command |
| `hearing`, `speaking` | `ignored`, `stranger`, `quiet` | `thinking` if an answer is awaited (`pending`), else `listening`. Another voice dims the orb. Words not understood get "Pardon, boss?" |
| `listening` | the brain spoke but work remains (`reply` with `more`) | `thinking`, watched again |
| `hearing` | 90 seconds without an event (`tick`) | `standby` |
| `listening`, `thinking` | 45 quiet seconds (`tick`) | `standby`. If an answer was awaited, "no answer came" is shown |
| `listening`, `hearing`, `thinking`, `speaking` | click | `standby` |
| any awake state | engine exit | `waking`. More than 5 exits in 10 minutes, or a failed restart: `""`, with the reason on screen |
| `waking` | 180 seconds without `ready` (`tick`) | the engine is ended and the reason shown; then as for an engine exit |
| any awake state | sound had been coming and no engine event for 20 seconds (`tick`) | the same. An engine that reported an error and waits for a device is left alone |
| any awake state | toggle | `""`. An engine still starting does not come up |
| any awake state | typed words | same as spoken `heard`, sent to the brain as `(typed)` |
| `""` | typed words | stays `""`. The microphone stays off; the hologram shows `thinking` only while the answer is awaited |
| any awake state | `deaf` on or off | unchanged. The hologram shows `deaf` only in `standby` and `listening` |
| `""` | any engine event | `""`, dropped |

While the brain is still working on a question (`esc to interrupt` on its screen), `thinking` does not time out. Progress is told after 12, 12, 45 and then every 90 seconds of silence; a soft cue sounds at 4, 6, 9, 14 and then every 20 seconds.

After a click away or "stop", `stopped` is true and `quiet_until` is 60 seconds ahead. While both hold, a late answer is logged and not spoken. A new question, a new approval or waking again ends the silence.

## Microphone

Being awake and listening are separate. The engine is told `Talk.microphone()` at start through `JARVIS_MICROPHONE` and on change through `{"mic": …}`. Sound off (`muted`) is independent of it.

| Value | When | Engine (`bin/converse`) |
|---|---|---|
| `open` | voice detection, not muted | listens as usual |
| `held` | push to talk, key down | records everything as one turn without judging speech. Its own speech stops |
| `released` | push to talk, key up | device open, input dropped. A turn in progress is transcribed; under 0.3 seconds is `nothing` |
| `closed` | muted | drops the turn and, once speech ends, restarts `duplex` for playback only (`JARVIS_NOMIC`) |

| Now | Event | Next |
|---|---|---|
| `standby`, `listening` (push to talk) | key down | `listening`, then `hearing` on `speech` |
| `hearing` | key up | stays `hearing`; `thinking` once transcribed |
| `hearing` | `nothing`, or mute | `thinking` if `pending`, else `listening` |
| `""` | microphone button, talk key | `waking` |

Dictation by Claude Code (`Brain.dictate`) records by itself, so it runs only when the value is `open`. With push to talk, Whisper's text is sent. Without a usable microphone the engine runs for playback only and tries the microphone again every 30 seconds when nothing is being said.

## Voice engine, one turn

`frames`: silence, then `start`, then `draft` (9 silent frames), then the end (put into `sounds`), then `settle` as one of `heard`, `ignored`, `stranger`.

- While Jarvis speaks, he pauses and reports `speech` only after the voice is confirmed as the owner's. If the words are kept, `resume` continues from where he stopped.
- If the device disappears, `hear` restarts `duplex`. A turn held at that moment ends as `ignored`.
- When the owner finishes speaking: an answer already being spoken is dropped; an answer that is ready but not started is kept and spoken next; "stop" drops everything.
- An unhandled error in any engine thread ends the whole engine, and the app starts it again.
- Missing files are named at start (`gaps`). Without the speech model the engine ends. Without the speaker model or an enrolled voice it reacts to any voice. Without the voice file it speaks with the macOS voice Daniel.

## Voices

- Words from a voice that is not the owner's are not sent to dictation. From the start of speech the voice is checked up to three times, 0.4 seconds apart. Three misses turn dictation off, clear the brain's input line and use only Whisper on this Mac until the name is called or the orb is clicked (`Talk.company`). It survives a return to standby.
- After Jarvis has spoken by himself while on standby, he stays awake but dictation stays off (`Talk.called_out`).
- The owner's voice counts as known only if `owner.npy` and `speaker.onnx` both exist at engine start (`Talk.knows_owner`). If not, a spoken approval is refused and a click is asked for. A spoken denial, a typed approval and a click are still taken.

## Approval

### Requests of the brain (`bin/jarvis_gate.py`)

When the brain makes a call that is hard to undo, the hook blocks it and keeps it as a request. The brain's turn ends, so the conversation goes on. Tools are matched by the end of their name, not by the server name.

| Now | Event | Next |
|---|---|---|
| none | the brain calls | waiting. Shown on the card; the call is refused |
| waiting | the same call | waiting. Same number, card redrawn |
| waiting | "approve" or the button, on the card being shown | one licence for 300 seconds. The brain is told |
| waiting | "deny" or the button | none. The brain is told |
| waiting (Jarvis's own tool desk, `Gate.hold`) | "approve" or the button | Jarvis does exactly what the card says, once, and tells the brain the result. No licence remains. At most 3 requests wait |
| waiting | the next request after 30 minutes | none |
| licensed | exactly the same call | none. It runs once |
| licensed | another call, or 300 seconds passed | waiting again |
| any | the app is missing or the hook fails | not run |

### What may approve

| Way | Rule |
|---|---|
| Voice | Only a card that had been up for 1 second when speech began, and only from a known owner's voice |
| Typing | Only a card that had been up for 1 second, only words typed with real keys, and only if the same card was up when the typing began (the window sends that ticket as `seen` before the words; without it typing approves nothing). The window sends words that did not come from real keys as `foreign`; such an "approve" is refused with "please click", and other words still go to the brain. The voice check does not apply |
| Click on approve | The ticket must match and the card must have been up for 1 second. The button also checks that the click is a real one |
| Click on deny | The ticket must match |
| A press that did not take | If the brain's dialog changed, the key could not be sent, or the request was gone, the card is drawn again, so the window never shows less than Python holds |
| Card order | the brain's own dialog, then the brain's request, then another agent's window. A lower one comes back after the higher one is answered |

### Another agent's window (`bin/jarvis_approve.py`)

Reading a pane gives one of `Unreadable(why)`, `Dialog(question)`, `NoDialog`. Answering gives one of `Pressed`, `Changed(shown, seen)`, `Unreadable`, `NotDelivered`, `NothingAsked`. Only `read_pane` interprets screen text. An unhandled result fails `test/types`.

| Now | Event | Next |
|---|---|---|
| no card | `Dialog` | card |
| card | `Unreadable` | card stays |
| card | `NoDialog` | no card |
| card | answered, same `Dialog` | one key press, no card |
| card | answered, different `Dialog` or `NoDialog` | no key press, no card. Both texts go to `jarvis.log` |
| card | answered, `Unreadable` for 3 seconds | no key press, card stays, the reason is told |
| card, and Jarvis has spoken since it appeared | "approve" | no key press; he asks once. A second "approve" presses. "Press it" means the card at once |

- Two questions are compared without clock lines such as `✻ Working… (12s)`.
- A `Dialog` carries its approve key (`yes_key`): Claude Code takes Enter, Codex takes `1`, Cursor takes `y`. Esc denies in all three.
- Text plus Enter sent into an open Claude Code approval does not approve; Enter alone does. So `jarvis_gate` blocks a call that sends Enter alone.
- Jarvis drops `REX_BLOCK` and `REX_SESSION` at start, or `rex capture` would read only its own session.
- A waiting worker started by another agent (`parentPaneKey`) is its master's business: no announcement, no card, counted as working.

## Announcements

- One entry per terminal. When the entry disappears, so does the record of having told it, so the next wait of the same terminal is told again.
- Level (`interrupt` file or `JARVIS_INTERRUPT`, read at start): `normal` speaks a wait after 12 seconds and shows a finish as a caption; `eager` speaks a wait at once and sums up finishes after 60 seconds; `quiet` shows captions only. An unreadable file means `normal`.
- With the sound off, what would be spoken is shown as a caption.
- If `orca` cannot be read, the last list is used for up to 60 seconds, then a warning is shown.
- Thoughts (`jarvis_thought.py`, off by default) are spoken only on standby or with the microphone off, never when muted, hushed or away, and at most one in 8 minutes.
- Memory (`jarvis_memory.py`, off by default) condenses `conversation.log` into `memory.md` when the log has been still for 10 minutes. The original is never changed. A Claude Code brain is told where the file is; an ACP brain is not.

## Brains

- **Claude Code** runs in tmux. `Brain.open` is the only place that starts it and holds a lock, so it starts once. With a login and folder trust under `~/.local/share/jarvis-tts/claude` it uses that account; if any piece is missing it uses the owner's account.
- **ACP brains** (`jarvis_acp.py`, class `Mind`) sit in a sandbox when `brain.json` exists. A brain that reaches for a tool that is not Jarvis's is switched off and stays off (`brain.stopped`) until it is chosen again. A session that takes a system prompt gets the persona there; another gets it with the first request only.
- **Answered on this Mac** without any brain: the time, numeric timers, and the list of Rex and Orca agents. The brain does not learn of these exchanges.
- **Spare brain** (`jarvis_spare.py`): needed only when it is installed and the internet is gone (checked twice, result reused for 3 seconds).
  - With Claude Code: `take` drops the dictation and returns `None`; `ask` stops Claude's work and hands the question to the local model. The answer returns through the same `on_reply`, so `Talk` moves as usual.
  - With an ACP brain: in `reply_to`, after the local quick answer, if `spare.needed()` the spare answers in the serve thread and the ACP brain is not opened. `interrupt()` also stops the spare, and a stopped answer stays silent.
  - "Stop" raises `Spare.turn`, which drops a late answer and remaining tool use. The engine gets ready to shut down 10 minutes after any answer.
  - While the spare works, old approval questions on Claude's screen are not shown. When the internet returns, the next question goes to the main brain, which knows nothing of what was said meanwhile.

## Handing work to agents

The brain has four tools: `agent_list`, `agent_start`, `agent_send`, `agent_read`. Handing over needs no approval. The rules are in `bin/jarvis_crew.py` alone; `jarvis_rex.py` and `jarvis_orca.py` only know how to look and write in their app. Another multiplexer or agent workspace is added in the same shape.

### The app (Rex, Orca)

| State | Known by | What Jarvis does |
|---|---|---|
| absent | no executable, or it says it is not running | leaves it out quietly. If both are absent, says so |
| not answering | timeout, unreadable answer | says it could not be read. Never shown as an empty list. The other app's list is still given |
| running | a normal answer | list, start, send, read |

Jarvis never starts the app. If none is named, Rex comes first among those running.

### The agent's input box

| Input box | Status | Sending |
|---|---|---|
| empty (hint text is recognised by its dim colour) | `idle`, `done`, `error`, none | sends |
| our text still there | same | presses Enter only |
| a person's text (even if the first line is empty or equals ours), a folded paste, a choice menu | any | does not send. The text is left alone |
| not visible | any | does not send |
| any | `working`, `blocked` | does not send and says why |

Orca's chat agents have no input box. Orca queues, so Jarvis sends even while `working`, and knows of arrival by our text appearing in the conversation.

### One delivery

| Now | Event | Next |
|---|---|---|
| checking | cannot send by the table above, or the app does not answer | **not sent**, with the reason |
| checking | can send | writes text and Enter in one go, then watches |
| watching | our text is one more in the conversation, or the status newly became `working`, `blocked`, `done`, `error` | **arrived** |
| watching | our text stays in the input box for 0.8 seconds (a folded paste only if it is surely ours) | one more Enter |
| watching | the app shows no screen | keeps watching. Never "not sent", because it was written |
| watching | 6 seconds without proof | **unknown**, noted in `Crew.doubts` |
| unknown | the same work again | no new write; watches. With proof: "already arrived" |
| unknown | other work | **not sent** until the earlier work is settled |
| unknown, and read by an `agent_read` that began after it became unknown | the same work again | watches once more, up to 6 seconds. Seen: "already arrived". Not seen: sends from the start |
| unknown, and read | other work | forgets the earlier work and sends |

A write that times out is not a failure; it may have gone in, so Jarvis watches. Orca has request numbers: the same work sent again to a resting terminal agent with an empty box reuses the number, and Orca drops the second (`replayed: true`). Chat refuses our number (`retry_not_replayable`), so there Jarvis only reads.

### Starting an agent

| Now | Event | Next |
|---|---|---|
| start command | an answer comes | found by the pane number in it. **Started**. The work goes along as an argument |
| start command | no answer, but a new pane with Jarvis's label or in the `Jarvis` session | **started**. A pane the owner opened meanwhile does not count |
| start command | the pane appeared and the agent ended at once | **failed**, with the pane address |
| start command | no answer and no new pane, or the list is unreadable | **unknown** |
| start command | an answer came, then the list is unreadable (Orca) | **started**, status unknown |
| unknown | the same kind, folder and work again | looks first. Returns the one found, or starts |
| started | a window asking whether to trust the folder | `blocked`. Jarvis says it waits and does not press |

### Agents tried

| Agent | Name Rex gives | Prompt mark | Status record | Text and Enter in one go |
|---|---|---|---|---|
| Codex 0.180.0 | `codex` | `»` | yes | goes in |
| Claude Code 2.1.358 | program `2.1.358`, app `claude-code` | `❯` | yes | goes in |
| Grok 1.0.122 | `grok-1.0.122-macos-aarch64` | `❯` in a box | yes | goes in |
| Antigravity (`agy`) 1.6.5 | app `antigravity` | `>` | yes | goes in |
| Muse 1.5.5 | `muse-bin-1.5.5-…` | `❯` | yes, not in the trust window | goes in |
| OpenClaude 0.23.0 | `node` | `❯` | **none** | **stays in the box**; one more Enter |
| Cursor 2026.12.23 | `node`, argument `cursor-agent` | `→` | **none** | **stays in the box**; one more Enter |

- Text and Enter sent into an open trust window approve it in Grok, Muse and `agy`. That is why nothing is sent while a choice is shown.
- Gemini and Cline are not in `KINDS`: neither could be measured here.
- Asking pane by pane takes 3.5 seconds for 33 panes; eight at a time takes 1.0.

### Limits

- **The gap between the last check and the write** is 0.04-0.14 seconds. Text a person types in it lands in front of ours; a choice that opens in it is approved by our Enter, and if that agent then starts working Jarvis says "arrived" though our work did not go in. Rex has no "write only if empty". Orca refuses the write when it knows of an approval window (`agent_prompt_blocked`). `test/crew_test.py` names this gap (`types`, `menu`).
- **Exactly once cannot be promised.** Rex has no request numbers. Without proof Jarvis says "unknown" and does not send again by himself. If the brain reads, does not find it and hands over again, and it shows up only after the second 6 seconds, it goes in twice. Starting is the same after 3 seconds.
- In Orca, if the start answer is lost, a new agent of the same kind that appeared meanwhile is taken for ours.
- Restarting Jarvis clears `doubts`; unknown work handed over afterwards may go in twice.
- "Arrived" means the text went in. A refusal for billing or limits shows only in `agent_read`.
- Orca's screen has no dim text. A person's draft that equals the hint text reads as an empty box.
- A delivery already begun is finished even if the owner says "stop".

## Invariants

### Must never happen

| No. | Invariant | Guarded by |
|---|---|---|
| N1 | A key goes only into the question the user saw and answered | `test_click_answers_only_the_question_on_the_hologram`, `test_no_enter_into_an_open_approval`, `test_a_click_does_not_approve_a_card_that_has_only_just_appeared`, class `Typing` |
| N2 | Off means the microphone is off until switched on again. A microphone the owner turned off is not replaced by another | `test_off_while_starting_stays_off` |
| N3 | One engine and one brain | `test_brain_is_opened_once`, `test_second_jarvis_does_not_start`, `test_one_engine_after_a_crash_and_a_restart_by_hand` |
| N4 | Jarvis does not stop his own work without a word from the user | `test_words_in_an_answer_are_not_dictation` |
| N5 | Words that were accepted are not sent again and not called lost | `test_words_queued_while_he_works_were_accepted`, `test_a_slow_terminal_is_not_a_loss` |
| N6 | Work handed over goes in at most once, except as listed under Limits | `test/crew_test.py` |
| N7 | Handing over does not touch a person's text or an open choice, except for the gap under Limits | `test/crew_test.py` |
| G1 | Only the card shown when speech began, or when the click came, is approved | `jarvis_talk.test_gate` |
| G2 | A licence opens one identical call once, even under 8 presses or 8 calls at once | `jarvis_gate.test` |
| G3 | "Approve all" covers only the requests on the card at that moment | `jarvis_gate.test`, `test_gate` |
| G4 | The brain's request is not covered by another agent's window, and that window comes back | `test_gate` |
| G5 | If the app cannot be reached, the call is blocked | `jarvis_gate.test` |
| G6 | A question ("approve?") is not an approval | `jarvis_gate.test` |
| G7 | A live approval socket is not taken over. A removed or dead socket file is reopened within 2 seconds | `jarvis_gate.test` |

### Must always happen

| No. | Invariant | Guarded by |
|---|---|---|
| M1 | A waiting approval appears on screen | `test_question_of_the_brain_ends_with_its_watcher`, `test_one_slow_answer_does_not_end_the_watch` |
| M2 | Words that were heard are delivered, or the user is told they were not | `test_dictation_that_never_ends_is_not_taken_as_sent`, `test_ask_reports_words_that_were_never_accepted` |
| M3 | A turn that began ends | `test_hearing_ends_without_a_word_from_the_engine`, `test_turn_ends_when_the_microphone_goes_away` |
| M4 | A dropped sentence ends quietly | `test_dropped_sentence_ends_quietly` |
| M5 | While an answer is awaited the mode shows `thinking` and `watch` runs | `test_a_spoken_approval_shows_that_the_work_goes_on`, `statemachine_orders.py` |
| M6 | When he cannot hear or passes over what he heard, the reason shows | `test_words_not_understood_are_told` |
| M7 | Handed work is reported as arrived, not sent (with a reason) or unknown | `test/crew_test.py` |
| M8 | Any agent running in Rex or Orca is seen and can take work, whatever its kind | `test/crew_test.py`, `test/agent_screens.json` |
| M9 | When work stops, it is written to `jarvis.log` and shown as a caption; the same line at most every 10 minutes | class `Silent` in `statemachine_test.py` |
| M10 | A waiting agent is told by voice or by caption | `test_with_the_sound_off_a_waiting_agent_is_shown_instead_of_lost` |
| M11 | A damaged file kept between runs does not stop the start | `jarvis_interrupt.py --test`, `jarvis_thought.py --test`, `jarvis --test` |
| M12 | A new window shows what Python holds: card, mode, agents, microphone, sound | class `Restart` in `statemachine_test.py` |
| M13 | An engine that never gets ready, or stops sending sound, is ended, started again and told | class `Hang` in `statemachine_test.py` |

## Repeating an action

| Action | Done twice | Verdict |
|---|---|---|
| `Desk.answer` | the second presses nothing | safe to repeat |
| `agent_send` | while unknown, only checks. After arrival it is new work | safe only while unknown |
| `agent_start` | while unknown, the same start looks first. After it started, a new agent | safe only while unknown |
| `agent_list`, `agent_read` | read only. `agent_read` leaves a mark that it was read | safe to repeat |
| `Reminder.due`, `Manners.news` | the same thing is told once | safe to repeat |
| `Brain.open` | one start, in sequence or overlapping | safe to repeat |
| Enter retry in `Brain._ask` | stops when an approval opens or the words are queued | safe to repeat |
| `Talk.toggle` | a flip, so not repeatable by nature. Never more than one engine | invariant holds |
| A second `bin/jarvis` | exits 0 without starting | safe, but silent |

## The reply path as a model (`test/Reply.tla`)

Run it with the statechart skill's script: `statechart test/Reply.tla --config test/Reply.cfg`.

With `Fixed = FALSE` the properties `NoSilentLoss`, `NoDeafThread` and `NoMuteBrain` break; the shortest path is ask, an unexpected line in the record, 45 quiet seconds, lost without a word. With `TRUE` all three hold along with `EveryQuestionEnds` (14 states). The model assumes the code catches every exception, which the `Silent` tests check. Several questions, cutting in and approval are not in the model.

```mermaid
stateDiagram-v2
  direction LR
  [*] --> Idle
  Idle --> Waiting: ask
  Waiting --> Idle: the answer comes
  Waiting --> Lost_and_told: the brain dies, 45 s
```

## Open problems

Not fixed. In order of harm. "Driven" means a sub-audit reached it with fakes; "read" means confirmed by reading the code; "guess" means neither. The numbers are fixed names; a gap means that problem was fixed.

| No. | Problem | Evidence |
|---|---|---|
| P2 | A frozen hologram freezes Jarvis: `Light.show` writes to its pipe while holding `Light.lock` | read |
| P3 | `brain.json` is a copy made when the brain is chosen. Changed hosts or lock settings in `brains.json` after `git pull` do not apply, and `bin/brain --check` says ok | driven, for `hosts` |
| P4 | An expired login still passes `--check`. `bin/brain NAME` skips sign-in when the login file exists, so it cannot repair it | read |
| P5 | Codex's stored command holds a versioned node path. After `brew upgrade node` the brain does not open, and `--check` says ok | driven, by removing the path |
| P6 | "No microphone" disappears while there is still none: muting and unmuting within 30 seconds leaves the window on standby | driven, in pieces |
| P7 | While off, if the window shows thinking or speaking, "turn the microphone off" wakes Jarvis | read |
| P8 | An approval card hides the caption and the card under it, and they expire unseen. The "please click" caption for an unknown voice is never visible | read |
| P10 | Speech past 60.8 seconds is dropped. With push to talk, `held` stays true | read |
| P11 | The fallback without echo cancelling sends zeros while speaking, so long answers log "the microphone is off" | driven, with zeros |
| P12 | A short key tap during an answer makes the window show listening while he keeps speaking | driven, on the `Talk` side |
| P13 | A person's words in the 0.04-0.14 second gap before a write, and exactly-once delivery, as under Limits | measured |
| P14 | With an ACP brain seated, a tmux server left by an earlier run is not cleared | read |
| P15 | `bin/setup`: a missing `ref.txt` alone overwrites a custom `ref.wav` | read |
| P16 | A session that takes no system prompt gets the persona only with the first request; shortening a long conversation may lose it | guess |
| P17 | `today.json` has no date, so yesterday's meetings may be told as today's | guess |
| P18 | If dictation stays in `Transcribing` for long, `recording()` does not see it; if `take` returned `None` and the dictation sends itself late, the words go twice | guess |
| P19 | A brain's question that opens and closes between two Monitor checks can leave the `Desk` question cleared on the hologram | guess |
| P20 | A failed write of `announced.json` is silent; after a restart the same wait is told again | read |
| P21 | The gate reads only common command shapes. A command hidden inside a script file is not caught | read |
| P22 | The time, timers and the agent list are answered on this Mac, so the brain does not know "that timer just now" | by design; the owner decides |
| P23 | The real-key check on typed words is not measured with a real keyboard or a real synthetic key; it is only type-checked. Text entered without keys (dictation, drag, the emoji picker) counts as not real and cannot approve | read |

Two behaviours are intended and stay: an answer is held back about 2.5 seconds when someone nearby speaks just as it starts, and after the engine dies and returns Jarvis is on standby and must be called by name again.
