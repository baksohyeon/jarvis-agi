# 자비스 상태 머신

감사 기준: 커밋 `979eb2c` (2026-12-28).

상태 (2026-12-29): 재현한 결함 14건과 실제 사용 중에 드러난 E1, 리뷰에서 나온 F1~F3, 무음 실주행에서 나온 G1~G4, 실제 사용에서 나온 G5를 모두 고쳤다.

확인: `~/.local/share/jarvis-tts/bin/python -W ignore test/statemachine_test.py`

사건 순서 전수 탐색: `/usr/bin/python3 test/statemachine_orders.py 9` (옛 코드는 `JARVIS_BIN=폴더`로 가리킨다)

코드 지문: `29f057921e4a26ac`

이 파일들이 바뀌면 위 시험이 실패한다. 상태와 전이가 그대로인지 보고, 달라졌으면 문서를 고친 뒤 시험이 알려 주는 새 지문을 적는다.

## 범위

- 안: `bin/jarvis`, `jarvis_talk.py`, `jarvis_approve.py`, `jarvis_world.py`, `jarvis_acp.py`, `converse`, `voice`
- 닿는 자리만: `duplex.swift`, `hologram.swift`, `lab`, `speak`, `guard`, `ipad-follow`, Claude Code, tmux, Rex, Orca
- 보지 않음: `lab.swift`와 `world.swift`의 그리기, `briefing`, `squad`, `verify`

## 상태가 사는 곳

| 상태 | 쓰는 곳 | 재시작 뒤 |
|---|---|---|
| `Talk.mode` (명시적) | 메인, engine events, start, watch 스레드 | 사라짐 |
| `Talk.engine`, `resting`, `restarts` | start, stop, engine_died | 사라짐 |
| `Talk.run` (끌 때마다 1 늘어남), `power` 잠금 | toggle, stop, start_engine, engine_died | 사라짐 |
| `Talk.asked`, `watches`, `pending`, `stopped`, `spoke`, `said_early` (암시적) | watch, reply, heard, written, click | 사라짐 |
| `Brain.block`, `recording`, `typed`, `mark` | open, dictate, take, drop, follow | 사라짐 |
| `Mind.running`, `last`, `stopped`, `left`, `part`, `held`, `desk`, `own` (`bin/jarvis_acp.py`, `brain.json`이 있을 때 `Brain` 대신 앉는다) | ask, serve, hear, expel, interrupt, close | 사라짐. 남의 도구를 부른 두뇌는 `brain.stopped`에 남아, 두뇌를 다시 고를 때까지 앉지 않는다. 방과 로그인 규칙은 `bin/jarvis_seal.py`에 있다 |
| 두뇌 화면의 글자 (암시적: `waiting`, `dictating`, `prompt`를 여기서 읽는다) | Claude Code | tmux 서버와 함께 |
| tmux 소켓 `jarvis`, 세션 `brain` | `jarvis.lock`을 쥔 자비스 하나 | 남음. 다음 `open()`이 지운다 |
| `~/.local/share/jarvis-tts/jarvis.lock` (flock) | `only_one` | 프로세스가 죽으면 시스템이 푼다 |
| `Desk.now` | Monitor 스레드(look), 클릭 스레드(answer) | 사라짐 |
| 홀로그램의 `approve` 글과 번호(`Light.ticket`) | `Talk.draw`만 쓴다. 순서는 두뇌의 창, 두뇌의 요청, 다른 에이전트의 창 | 화면만 다시 켜지면 다시 그린다 |
| `Gate.waiting`, `Gate.licences`, `Gate.held`, `Gate.outcomes` | 훅의 요청, 사용자의 답 | 사라짐. 허가도 함께 없어진다 |
| `Conversation.todo`, `now`, `hold`, `turn`, `deserted`, `audio` | speaker, listener, commands, hear 스레드 | 사라짐 |
| Whisper 모델 선택 (기본 turbo, `JARVIS_WHISPER=large`면 large-v3) | 환경 변수 | 엔진을 시작할 때 정해진다 |
| `today.json` | 두뇌 | 남음 |
| `errands.md` (남은 부탁) | 두뇌. 끝났다는 증거를 본 뒤에만 지운다 | 남음. 남은 줄이 있으면 점검이 3시간에서 30분으로 준다 |

Time, simple numeric timers, and Rex agent listings are handled locally without an ACP turn. Other requests use a session system prompt when supported, or include the persona with the first request. The hologram can display the final answer before speech synthesis completes.

## Talk.mode 전이표

| 지금 | 사건 | 다음 |
|---|---|---|
| `""` | toggle | `waking` |
| `waking` | engine `ready` | `standby` |
| `standby` | 이름이 든 `heard` | `listening` (이름만) 또는 `thinking` |
| `standby` | `speech`, `ignored`, `stranger`, 이름 없는 `heard` | `standby` (버린다). 다른 사람이 이름을 불렀으면(`stranger`의 `named`) 구체가 잠깐 어두워진다 |
| `standby` | 홀로그램 클릭 | `listening` |
| `standby`, `listening` 등 | `speaking` | `speaking` |
| `listening`, `thinking`, `speaking` | `speech` | `hearing` |
| `hearing` | `heard` | `thinking`, 또는 멈춤·동작 명령이면 `listening` |
| `hearing`, `speaking` | `ignored`, `stranger`, `quiet` | 답을 기다리면(`pending`) `thinking`, 아니면 `listening`. 다른 목소리면 구체가 잠깐 어두워지고, 못 알아들었으면 "Pardon, boss?"라고 한다 |
| `listening` | 두뇌가 말을 했지만 일이 남음 (`reply`, `more`) | `thinking`, 다시 지켜본다 |
| `hearing` | 90초 동안 아무 사건 없음 (`tick`) | `standby` |
| `listening`, `thinking` | 45초 조용함 (`tick`) | `standby` |
| `listening`, `hearing`, `thinking`, `speaking` | 클릭 | `standby` |
| 켜진 모든 상태 | 엔진 종료 | `waking`, 10분에 5번을 넘으면 `""` |
| 켜진 모든 상태 | toggle | `""`. 시작 중이던 엔진은 뜨지 않는다 |
| `standby`, `listening` 등 켜진 상태 | 글로 쓴 말 (`typed`) | 말로 한 `heard`와 같다. `(typed)`로 두뇌에 간다 |
| `""` | 글로 쓴 말 | `""` 그대로. 마이크는 켜지지 않고, 답을 기다리는 동안만 홀로그램이 `thinking`으로 보인다(`look`) |
| 켜진 모든 상태 | `deaf` 켜짐/풀림 | 그대로. `standby`와 `listening`일 때만 홀로그램이 `deaf`로 보인다 |
| `""` | 엔진의 모든 사건 | `""` (버린다) |

## 승인 요청 (`bin/jarvis_gate.py`)

두뇌가 되돌리기 어려운 호출을 하면 훅이 막고 요청으로 남긴다. 두뇌의 차례는 끝나므로 대화는 이어진다.

| 지금 | 사건 | 다음 |
|---|---|---|
| 없음 | 두뇌가 호출 | 대기. 카드에 보이고 호출은 거절된다 |
| 대기 | 같은 호출 | 대기. 번호는 그대로이고 카드를 다시 그린다 |
| 대기 | 보고 있는 카드에 "승인" 또는 버튼 | 허가 1개, 300초. 두뇌에 알린다 |
| 대기 | "거절" 또는 버튼 | 없음. 두뇌에 알린다 |
| 대기(자비스의 도구 책상, `Gate.hold`) | 보고 있는 카드에 "승인" 또는 버튼 | 자비스가 카드에 적힌 그대로 한 번 하고, 결과를 두뇌에 알린다. 허가는 남지 않는다. 기다리는 요청은 3개까지다 |
| 대기 | 30분 뒤 다음 요청 | 없음 |
| 허가 | 정확히 같은 호출 | 없음. 한 번 실행된다 |
| 허가 | 다른 호출, 300초 지남 | 다시 대기 |
| 모두 | 앱이 없거나 훅이 실패 | 실행하지 않는다 |

| 번호 | 불변량 | 막는 시험 |
|---|---|---|
| G1 | 말을 시작할 때, 또는 누를 때 보이던 카드만 승인된다 | `jarvis_talk.test_gate` |
| G2 | 허가는 똑같은 호출 하나를 한 번만 연다. 동시에 8번 눌러도, 8번 불러도 하나다 | `jarvis_gate.test` |
| G3 | "모두 승인"은 그때 카드에 있던 요청까지만이다 | `jarvis_gate.test`, `test_gate` |
| G4 | 두뇌의 요청은 다른 에이전트의 창에 가려지지 않고, 그 창은 뒤에 다시 나온다 | `test_gate` |
| G5 | 앱에 닿지 못하면 막는다 | `jarvis_gate.test` |
| G6 | 물음("승인?")은 승인이 아니다 | `jarvis_gate.test` |

실제 사고 (2026-12-29): `Brain.waiting`이 지난 출력의 `❯ 1.`을 열린 창으로 읽어 사용자의 말 6개를 버렸다. `jarvis_approve.ready_for_words`가 입력 줄을 직접 확인하게 고쳤다.

막는 도구는 서버 이름이 아니라 도구 이름의 끝으로 가린다. 같은 Slack이 `claude_ai_Slack`으로 붙어도 `plugin_engineering_slack`으로 붙어도 막힌다.

한계: 명령 판별은 흔한 형태만 읽는다. 스크립트 파일 안에 숨긴 명령은 잡지 못한다.

실제 사고 (2026-12-29): 다른 에이전트의 카드에서 승인을 8번 눌렀지만 매번 "내용이 바뀌었다"며 누르지 않았다. 그 뒤 재 보니 Orca가 그 창에 `screen-unavailable`과 빈 줄을 주고 있었다. 사고 순간의 화면은 남지 않아 같은 원인이라는 것은 추정이다. 이제 읽지 못한 창은 다시 읽고, 그래도 안 되면 카드를 남기고 이유를 말한다 (`jarvis_approve.test`).

### 다른 사람의 말

보스가 아닌 목소리의 말은 받아쓰기로 내보내지 않는다. 말이 시작되면 0.4초마다 세 번까지 목소리를 확인한다(`mine`, `other`). 세 번 다 아니면 받아쓰기를 끄고 두뇌의 입력 줄을 비우며, 다시 이름을 부르거나 구체를 누를 때까지 이 Mac의 Whisper만 쓴다(`Talk.company`). 대기로 돌아가도 풀리지 않아, 그 뒤 글로 질문해도 받아쓰기는 켜지지 않는다. 소리가 덜 나가는 쪽이라 그대로 둔다. 자막은 `mine` 뒤에만 보인다. 다른 목소리는 깨어 있는 시간을 늘리지 않는다. 대기 중에 스스로 알린 말이 끝나면 깨어 있지만 받아쓰기는 켜지 않고 이 Mac의 Whisper만 쓴다(`Talk.called_out`). 남는 한계: 보스와 이야기하는 동안에는 받아쓰기가 켜져 있어, 옆 사람의 첫 1.5초쯤과 아주 작은 말소리는 나갈 수 있다.

### 등록되지 않은 목소리

음성 엔진을 켤 때 `owner.npy`와 `speaker.onnx`가 모두 있어야 주인 목소리를 안다고 본다(`Talk.knows_owner`). 모르면 말로 한 승인은 받지 않고 눌러 달라고 한다. 말로 한 거절, 글로 쓴 승인, 클릭은 그대로 받는다.

### 다른 에이전트의 창 (`bin/jarvis_approve.py`)

창을 읽은 결과는 셋 중 하나다: `Unreadable(why)`, `Dialog(question)`, `NoDialog`. 답한 결과는 다섯 중 하나다: `Pressed`, `Changed(shown, seen)`, `Unreadable`, `NotDelivered`, `NothingAsked`. 화면 글자는 `read_pane`만 해석한다. 처리하지 않은 결과가 있으면 `test/types`(mypy)가 실패한다.

| 지금 | 사건 | 다음 |
|---|---|---|
| 카드 없음 | `Dialog` | 카드 |
| 카드 | `Unreadable` | 카드 그대로 |
| 카드 | `NoDialog` | 카드 없음 |
| 카드 | 답함, 같은 `Dialog` | 키를 한 번 누르고 카드 없음 |
| 카드 | 답함, 다른 `Dialog` 또는 `NoDialog` | 누르지 않고 카드 없음. 두 글을 `jarvis.log`에 남긴다 |
| 카드 | 답함, 3초 동안 `Unreadable` | 누르지 않고 카드 그대로, 이유를 말한다 |
| 카드 뒤에 자비스가 말함 | "승인" | 누르지 않고 한 번 묻는다. 다시 "승인"이면 누른다. "눌러"는 바로 카드를 뜻한다 |

잰 것 (2026-12-29, Claude Code, 각 1회): 열린 승인 창에 글과 Enter를 보내면 승인되지 않았다. Enter만 보내면 승인됐다. 그래서 `jarvis_gate`는 Enter만 보내는 호출을 막는다.

### 받아쓴 말의 장부 (`Brain.owed`)

`take()`가 화면에서 읽어 돌려준 말은 기록 파일에 나중에 적힌다. 그 말을 `owed`에 적어 두고, 늦게 적힌 항목은 새 말로 세지 않는다. 전에는 늦은 항목이 다음 말로 여겨져, 다음 말이 두뇌에 전해지지 않았다 (2026-12-29에 두 번).

### 긴 작업

보스의 질문에 두뇌가 아직 일하는 동안(화면에 `esc to interrupt`)에는 `thinking`이 쉬는 상태로 넘어가지 않는다. 진행 알림은 침묵이 12초, 12초, 45초, 그 뒤로는 90초 이어질 때마다 나온다. 그 사이 조용한 동안에는 작은 소리(`cue`)가 4, 6, 9, 14초, 그 뒤로는 20초 간격으로 난다(`test_hint`). `thinking`이면 구체가 빨라지며 숨 쉬듯 밝아진다.

### 홀로그램의 그리기

macOS가 그리기 신호를 끊어도 창과 프로그램은 살아 있어 겉으로는 정상이다 (2026-12-29에 잼: 2초 동안 0장, 원인은 모름). 0.5초 동안 한 장도 그리지 않으면 홀로그램이 자기 시계로 초당 60번 그린다. 새로 켜진 홀로그램은 첫 줄에서 지금 `mode`를 받는다.

### 빠진 파일

음성 엔진은 켜질 때 빠진 파일을 말한다(`gaps`). 말소리 모델이 없으면 끝난다. 화자 모델이나 등록된 목소리가 없으면 아무 목소리에나 반응하며, 목소리 파일이 없으면 macOS의 Daniel로 말한다. `jarvis-notes.md`가 없으면 `jarvis-notes.template.md`에서 만들고, 있는 메모는 덮어쓰지 않는다.

### 두뇌의 계정

`~/.local/share/jarvis-tts/claude`에서 로그인과 폴더 신뢰가 모두 끝났으면 두뇌는 그 계정으로 켜진다(`account`). 하나라도 빠지면 보스와 같은 계정을 쓴다.

### Rex 세션

자비스는 시작할 때 `REX_BLOCK`과 `REX_SESSION`을 버린다. 이 값이 있으면 `rex capture`는 그 창이 속한 세션만 읽어서, 다른 세션의 승인 창이 모두 `Unreadable`이 된다 (2026-12-29에 잼).

### 질문 비교

두 질문을 비교할 때 `✻ Working… (12s)` 같은 시계 줄은 뺀다(`same`). 카드에는 그대로 보인다. 전에는 질문 위에 가로줄이 없으면 시계가 질문에 섞여, 승인이 매번 "바뀌었다"로 거절될 수 있었다. 위의 거절 8번이 이것이었는지는 화면이 남지 않아 확정하지 못했다.

### Codex의 승인 창 (2026-12-29, codex-cli 0.180.0에서 잼)

커서는 `›`, 질문은 묶음의 첫 줄, 맨 아래 줄은 `Press enter to confirm or esc to cancel`이다. `1` 하나로 승인되고 Esc로 거절된다(각 1회).

### Cursor의 승인 창 (2026-12-29, v2026.12.23에서 잼)

`y`로 승인되고 Esc로 거절된다. `1`은 아무 일도 하지 않는다(각 1회). 그래서 `Dialog`는 질문과 함께 승인 키 `yes_key`를 갖는다.

### 물러난 뒤의 침묵 (`bin/jarvis_talk.py`)

클릭으로 물리거나 "그만"이라고 하면 `stopped`가 참이고 `quiet_until`이 60초 뒤로 정해진다. 둘 다 유효한 동안 늦게 온 답은 기록만 하고 말하지 않는다. 새 질문, 새 승인, 다시 깨우기가 이 침묵을 끝낸다. 60초 뒤의 보고(긴 작업의 끝)와 시계가 시킨 말은 막지 않는다.

### 기다리는 에이전트의 알림 (`bin/jarvis`, `bin/jarvis_world.py`)

터미널마다 항목이 하나다. 항목이 사라지면 알린 기록도 지우므로, 같은 터미널의 다음 기다림을 다시 알린다. 다른 에이전트가 띄운 워커(`parentPaneKey`가 있음)의 기다림은 마스터의 일이라 알리지도 카드로 띄우지도 않고 '일하는 중'으로 센다. `orca`를 읽지 못하면 마지막으로 읽은 목록을 60초까지 쓴다.

### 말할 답의 줄 (`bin/converse`)

| 지금 | 보스가 말을 마침 | 다음 |
|---|---|---|
| 답을 말하는 중 | 새 말 | 남은 답을 버린다 |
| 답이 준비됐지만 아직 시작하지 않음 | 새 말 | 답을 지키고 이어서 말한다 |
| 어느 쪽이든 | "그만" | 모두 버린다 |

음성 엔진의 어느 스레드든 처리하지 못한 오류로 끝나면 엔진 전체가 끝나고, 앱이 다시 켠다.

## 음성 엔진의 한 차례

`frames`: 조용함 → `start` → `draft`(9프레임 침묵) → 끝(`sounds`에 넣음) → `settle`(`heard`·`ignored`·`stranger` 중 하나).
자비스가 말하는 중이면 주인 목소리로 확인된 뒤에야 `pause`하고 `speech`를 알린다. 버리지 않을 말이면 `resume`으로 멈춘 자리에서 이어 간다.
장치가 사라지면 `hear`가 `duplex`를 다시 띄운다. 그때 `hold`였으면 `ignored`로 차례를 끝낸다. 다섯 번 잇달아 실패하면 `deserted`가 되어 마이크를 기다린다.

## 불변량과 위반 (모두 고침)

가면 안 되는 상태:

| 번호 | 불변량 | 위반 |
|---|---|---|
| N1 | 사용자가 보고 누른 바로 그 질문에만 키가 들어간다 | A1, A2 |
| N2 | 끄면 마이크도 꺼지고, 다시 켤 때까지 꺼져 있다. 주인이 끈 마이크 대신 다른 마이크를 열지 않는다 | B1, G5 |
| N3 | 엔진과 두뇌는 하나씩이다 | B2, B3, B4 |
| N5 | 받아들여진 말은 다시 보내거나 놓쳤다고 하지 않는다 | F1, F2 |
| N4 | 자비스가 하던 일을 사용자 말 없이 멈추지 않는다 | A5 |

반드시 일어나야 하는 일:

| 번호 | 불변량 | 위반 |
|---|---|---|
| M1 | 승인 대기는 화면에 나타난다 | A3, A4 |
| M2 | 들은 말은 전달되거나, 전달하지 못했다고 알린다 | C1, C2, E1 |
| M3 | 시작된 차례는 끝난다 | B5, D1 |
| M4 | 버린 문장은 조용히 끝난다 | D2 |
| M5 | 답을 기다리는 동안은 `thinking`으로 보이고 `watch`가 지켜본다 | G1 |
| M6 | 듣지 못하거나 들은 말을 넘기면 까닭이 보인다 | G2, G3, G5 |

## 이슈 (영향 순)

"결과"는 고치기 전 코드의 시험 출력이다. 끼어드는 순서는 가짜 tmux와 가짜 시계로 **강제했다**. 승인 결함(A1~A5)이 실제로 일어난 기록은 없다: 감사 때 `conversation.log` 75줄에 승인 요청과 승인 결과가 0건이었다. D2는 실제로 일어났다: 로그에 `KeyError: 4`가 남았다.

### 이슈 1. 승인

고침: A1과 A2는 `52d37a3`, A3은 같은 커밋에서 `asked`를 `watch`가 정리. A4는 `watch`가 tmux 오류를 두 번까지 견딘다. A5는 `recording()`이 입력 줄과 바닥글만 본다. A5는 실제 인사말 "I'm listening, in Korean or English"에서도 걸렸다.

| | 결함 | 시험 | 결과 |
|---|---|---|---|
| A1 | 화면에는 다른 에이전트의 질문이 있는데 두뇌의 질문이 승인된다 (`Talk.click`) | `test_click_answers_only_the_question_on_the_hologram` | `['brain']` |
| A2 | 첫 Enter 뒤 승인 창이 열리면 재시도 Enter가 그 창에 들어간다 (`Brain._ask`) | `test_no_enter_into_an_open_approval` | Enter 4번 |
| A3 | `watch`가 끝나도 `asked`가 남아 다른 에이전트의 승인이 계속 숨는다 | `test_question_of_the_brain_ends_with_its_watcher` | `asked='rm -r x'` |
| A4 | tmux 시간 초과 한 번이면 `watching`이 참으로 남아 `watch`가 다시 돌지 않는다 | `test_one_slow_answer_does_not_end_the_watch` | `TimeoutExpired` |
| A5 | 화면의 "Listening on port" 같은 글을 받아쓰기로 보고 Escape를 누른다 (`dictating`) | `test_words_in_an_answer_are_not_dictation` | `Escape` |

### 이슈 2. 켜고 끄기, 하나만 띄우기

고침: `power` 잠금과 `run` 번호, `Brain.open`을 `hands` 안으로, `only_one`의 파일 잠금, `HEARING_SECONDS`.

| | 결함 | 시험 | 결과 |
|---|---|---|---|
| B1 | 켜지는 도중에 끄면 엔진이 남고 `ready`가 `standby`로 되돌린다 | `test_off_while_starting_stays_off` | `standby`, 엔진 1개 |
| B2 | `start`의 `open`에 잠금이 없어 `ask`와 겹치면 두뇌를 두 번 띄운다 | `test_brain_is_opened_once` | 2번 |
| B3 | 두 번째 자비스가 `kill-server`로 첫 번째의 두뇌를 죽인다 | `test_second_jarvis_does_not_start` | 그대로 시작함 |
| B4 | 엔진이 죽은 뒤 1초 안에 손으로 껐다 켜면 엔진이 둘이 된다 | `test_one_engine_after_a_crash_and_a_restart_by_hand` | 2개 |
| B5 | `hearing`에 시간 제한이 없다 | `test_hearing_ends_without_a_word_from_the_engine` | `hearing` |

### 이슈 3. 말이 사라짐

고침: `take`는 취소하거나 보낸 뒤 그 결과를 돌려주고, `ask`는 받아들여지지 않으면 `False`를 준다. `heard`는 놓쳤을 수 있다고 말한다.

| | 결함 | 시험 | 결과 |
|---|---|---|---|
| C1 | 받아쓰기가 12초 안에 안 끝나면 `take`가 `""`를 주고 `heard`는 보낸 것으로 친다 | `test_dictation_that_never_ends_is_not_taken_as_sent` | `''` |
| C2 | 글이 입력 줄에 남아 있어도 `ask`가 `True`를 준다 | `test_ask_reports_words_that_were_never_accepted` | `True` |

### 이슈 4. 음성 엔진

고침: D1은 `hear`가 끊긴 차례를 `ignored`로 끝낸다. D2는 `52d37a3`.

| | 결함 | 시험 | 결과 |
|---|---|---|---|
| D1 | 말하는 중에 마이크가 바뀌면 `speech`만 나가고 끝이 없다. B5와 겹치면 `hearing`에 갇힌다 | `test_turn_ends_when_the_microphone_goes_away` | 끝 사건 없음 |
| D2 | `drop` 뒤 `parts`가 `KeyError`를 낸다. `refine`에서 나면 그 스레드가 끝난다 | `test_dropped_sentence_ends_quietly` | `KeyError: 1` |

### 이슈 5. 화면 글자를 잘못 읽음

| | 결함 | 증거 | 고침 |
|---|---|---|---|
| E1 | 지난 출력에 있는 `❯ 1.`을 열린 승인으로 읽어 말을 버린다 | 실제 사용: 2026-12-29에 여섯 문장이 버려졌다 | `52d37a3`, 두 파일의 `test()` |
| F1 | 일하는 중에 보낸 말이 대기열에 들어가면 입력 줄에 뜨는 안내문을 남은 말로 읽는다. Enter를 세 번 더 누른다 | Claude Code 2.1.358 화면에서 직접 확인: `❯ Press up to edit queued messages` | `prompt`, `queued`. `test_words_queued_while_he_works_were_accepted`, `test_dictation_queued_while_he_works_is_taken` |
| F2 | 터미널이 1.6초 넘게 늦으면 전달된 말을 놓쳤다고 한다 | `test_a_slow_terminal_is_not_a_loss` | `SLOW_SECONDS` 더 기다린 뒤 입력 줄을 비운다 |
| F3 | 보내는 중에 끄면 `listening`으로 돌아온다 | `test_off_while_sending_stays_off` | `mode`가 있을 때만 바꾼다 |
| F4 | 말로 승인하면 그 일을 하는 동안에도 `listening`으로 보이고, 진행 안내도 나오지 않는다 | `test_a_spoken_approval_shows_that_the_work_goes_on`, `test_a_late_approval_shows_it_too` | `await_answer`: 답을 기다리면 `thinking` |
| F5 | 꺼져 있거나 켜지는 중에 글로 승인하면 음성 엔진 없이 `listening`이 된다 | `test_a_written_approval_does_not_switch_him_on` | 꺼짐과 `waking`은 바꾸지 않는다 |

### 이슈 6. 왜 답이 없는지 알 수 없음

애플 음성을 가짜 마이크로 넣고 실제 엔진, Whisper, 두뇌까지 소리 없이 돌려 찾았다 (2026-12-29).

| | 결함 | 증거 | 고침 |
|---|---|---|---|
| G1 | 첫마디를 미리 말하면 `pending`이 꺼진다. 두뇌가 일을 계속해도 `listening`으로 보이고, 표시와 소리가 없고, `watch`가 끝나 두뇌 창의 승인도 안 보인다 | 실주행: "Let me check, boss." 뒤 12초 동안 표시 없음. 순서 163,942가지 중 1,532가지가 이 상태. 고친 뒤 166,016가지 중 0 | `speak_early`는 `pending`을 끄지 않는다. 끝났는지는 기록(`more`)만 정한다. `reply`가 `listening`을 `thinking`으로 되돌린다 |
| G2 | 다른 사람 목소리로 판단해 넘겨도 화면에 아무 말이 없다 | 실제 사용 중인 자비스에서 두 번 `other`로 넘겼지만 화면은 그대로 | 구체가 잠깐 어두워지며 작아진다. 쉬는 중에는 이름을 불렀을 때만 |
| G3 | 주인의 말을 글자로 옮기지 못해도 아무 말이 없다 | 시험 `test_words_not_understood_are_told` | "Pardon, boss?"라고 한다 |
| G4 | Claude Code 받아쓰기 글자가 없으면 말이 끝났는지 보지 않고 0.64초에 끊는다 | 실주행: 1초 쉰 한 문장이 둘로 갈라졌다 | 받아쓰기 글자가 없으면 Whisper 초안으로 판단한다. 초안은 1.4초까지만 기다린다 |
| G5 | 주인이 마이크 본체를 끄면 다른 마이크를 열려 하고, 실패가 이어지면 말과 자막까지 멈춘다. 까닭은 로그에만 남는다 | 실제 사용에서 되풀이. 다른 마이크 열기는 오류 -10868로 실패해 들은 것은 없다 | 마이크를 바꾸지 않는다. 4.8초 동안 소리가 완전히 0이면 `deaf`: 홀로그램이 어두워진다. 말과 자막은 계속되고, 소리가 들어오면 바로 풀린다 |

## 멱등성

| 동작 | 두 번 하면 | 판정 |
|---|---|---|
| `Desk.answer` | 두 번째는 아무것도 누르지 않는다 (`jarvis_approve.test`) | 멱등 |
| `Reminder.due`, `Manners.news` | 같은 일은 한 번만 말한다 (기존 시험) | 멱등 |
| `Brain.open` | 차례로 불러도, 겹쳐도 한 번 띄운다 (B2) | 멱등 |
| `Brain._ask`의 Enter 재시도 | 승인 창이 열리거나 말이 대기열에 들어가면 멈춘다 (A2, F1) | 멱등 |
| `Talk.toggle` | 뒤집기라서 원래 멱등이 아니다. 겹쳐도 엔진은 하나를 넘지 않는다 (B1, B4) | 불변량 지킴 |
| `lab` 명령 | `explode 1.3`은 같은 결과, `scale 1.6`은 곱해진다 (문서 설명만 봄) | 확인하지 못함 |

## 가설 (재현하지 않음, 고치지 않음)

- 답이 나오려는 순간 옆 사람이 말하면, 그 말이 끝나고 목소리를 확인할 때까지 답이 미뤄진다. 실주행에서 약 2.5초였다. 주인이 끼어든 것인지 먼저 알 수 없어서 그대로 둔다.
- 엔진이 죽었다 살아나면 `standby`가 되어 다시 이름을 불러야 한다. 실주행에서 약 6.5초 걸렸다. 의도한 동작이다.

- 받아쓰기 뒤 Claude Code가 `Transcribing` 상태로 오래 있으면 `recording()`이 알아보지 못한다 (문자열만 확인).
- `take`가 `None`을 준 뒤 받아쓰기가 늦게 스스로 전송되면 같은 말이 두 번 간다.
- `converse`의 listener 스레드가 예외로 끝나면 프로세스는 살아 있어 다시 켜지지 않는다.
- 음소거 중에 막힌 에이전트는 `Manners.told`에 남아, 음소거를 풀어도 말로 알리지 않는다.
- 두뇌의 질문이 Monitor의 두 점검 사이에 열렸다 닫히면 홀로그램에서 `Desk`의 질문이 지워진 채 남는다.
- 두뇌가 시작한 자식 프로세스는 `kill-server`와 함께 죽는다 (확인하지 않음). 두뇌 프로세스만 강제로 끝내면 하던 명령은 끝까지 돈다.

## 실제 사고

| 때 | 일어난 일 | 원인 |
|---|---|---|
| 2026-12-28 | `converse`가 끝나고 자비스가 사라짐. 두뇌만 남음 | 모름. 크래시 기록 없음 |
| 2026-12-28 | `audio did not start` (-10875) 반복, 약 2분 뒤 "음성 엔진이 계속 꺼집니다"로 멈춤 | 내장이 아닌 마이크와 스피커를 함께 쓸 때 에코 제거가 시작되지 않은 것으로 보임. `duplex.swift`에서 고쳤다 |
| 2026-12-29 | 말한 여섯 문장이 전달되지 않음 | E1 |

launcher는 이제 자비스가 비정상으로 끝나면 3초 뒤 다시 띄우고, 까닭을 `jarvis.log`에 `launcher:`로 남긴다.
