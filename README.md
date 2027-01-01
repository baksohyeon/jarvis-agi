# jarvis-agi

![Jarvis](docs/hologram.png)

Say "Jarvis" and talk to your Mac. It answers aloud, shows English and Korean subtitles under a hologram, and gets the work done.

"자비스"라고 부르고 말하면 됩니다. 소리로 대답하고, 홀로그램 아래에 영어와 한국어 자막을 띄우고, 부탁한 일을 직접 합니다.

## Install / 설치

Paste this into your agent. 아래 문장을 당신의 에이전트에 붙여 넣으세요.

```
Install https://github.com/baksohyeon/jarvis-agi for me. Read llms.txt in that repository and follow it.
```

You need a Mac with Apple silicon. Your agent does the rest.
Apple 칩 Mac만 있으면 나머지는 에이전트가 합니다.

Jarvis is vendor neutral. The coding agent you already use becomes its brain. To connect or switch one, just ask your agent.
자비스는 벤더 중립입니다. 이미 쓰고 있는 코딩 에이전트가 두뇌가 됩니다. 연결하거나 바꾸고 싶으면 에이전트에게 시키세요.

| Brain / 두뇌 | Account / 계정 | What it can reach / 닿는 것 |
|---|---|---|
| Your coding agent / 쓰는 코딩 에이전트 | Your own account with that agent / 그 에이전트에 쓰는 내 계정 | Talk, errands, timers and opening apps. Some agents also reach commands, files and connected services, when their own setup allows it / 대화, 할 일, 타이머, 앱 열기. 에이전트 설정이 허용하면 명령, 파일, 연결된 서비스까지 |

## Good to know / 알아 두세요

- No telemetry. Jarvis hears its name on your Mac, and what you say after that goes to the agent you picked. For how it is handled there, see the terms of the company behind that agent.
  텔레메트리는 없습니다. 이름은 이 Mac 안에서만 듣고, 그다음에 한 말은 고른 에이전트로 갑니다. 그 뒤의 처리는 그 에이전트 회사의 약관을 참고하세요.
- When it speaks up by itself while on standby, such as with a reminder, it then listens for a while without its name.
  대기 중에 알림처럼 스스로 말한 뒤에는 이름을 부르지 않아도 잠시 듣습니다.
- To hide the bar under the hologram, right-click the hologram. The other settings are there too.
  홀로그램 아래 막대는 홀로그램을 오른쪽 클릭하면 숨길 수 있습니다. 다른 설정도 거기에 있습니다.
- What it cannot finish right away, it keeps as errands in a to-do store of its own ([beads](https://github.com/gastownhall/beads)), whichever brain you use. After updating an older install, run `bin/setup` again.
  바로 끝내지 못한 부탁은 어느 두뇌를 쓰든 자비스만의 할 일 저장소([beads](https://github.com/gastownhall/beads))에 남깁니다. 예전에 설치했다면 업데이트 뒤 `bin/setup`을 다시 실행하세요.
- Jarvis can keep answering without the internet. Ask your agent to install the spare brain (16 GB).
  인터넷이 끊겨도 대답하게 할 수 있습니다. 에이전트에게 예비 두뇌를 설치해 달라고 하세요(16GB).
- Mute the microphone with the bar under the hologram or Ctrl+Option+M. To speak only while you hold a key, right-click the hologram, choose 눌러서 말하기, and hold Ctrl+Option+T.
  마이크는 홀로그램 아래 막대나 Ctrl+Option+M으로 끕니다. 키를 누르는 동안만 말하려면 홀로그램을 오른쪽 클릭해 "눌러서 말하기"를 고르고 Ctrl+Option+T를 누르고 있으세요.
- The conversation is kept as text on your Mac, in `~/.local/share/jarvis-tts/conversation.log`.
  대화는 이 Mac의 위 파일에 글로 남습니다.
- A short list always waits for your approval by voice or click, such as `rm -r`, forced pushes, and some Slack, Google Drive, Notion and Bear actions. Plain `rm FILE`, scripts and sending mail are not on it. The list is in `bin/jarvis_gate.py`.
  `rm -r`, 강제 push, 일부 Slack·Google Drive·Notion·Bear 작업처럼 정해 둔 몇 가지만 말이나 클릭으로 승인할 때까지 기다립니다. `rm 파일`, 스크립트, 메일 보내기는 막지 않습니다.
- The settings you made for your agent, including deny rules and hooks, are not loaded.
  내 에이전트에 해 둔 설정, 거절 규칙과 훅은 적용되지 않습니다.
- Enrol your voice. Until you do, anyone it hears can give orders, and approval works only by click or typing.
  목소리를 등록하세요. 등록하기 전에는 누구의 말이든 따르고, 승인은 클릭이나 글로만 받습니다.

## At rest / 쉬는 동안

The sphere shows what is going on. With your calendar connected, a ring closes during the last hour before a meeting.
구체가 지금 상황을 보여 줍니다. 캘린더를 연결하면 회의 한 시간 전부터 고리가 점점 닫힙니다.

## Works with / 함께 쓰면

Jarvis needs none of these. Everything above works without them.
아래 도구가 없어도 됩니다. 위에 적은 것은 전부 그대로 됩니다.

| With / 있으면 | You also get / 더 되는 것 |
|---|---|
| A terminal multiplexer or ADE. Built in today: [Rex](https://www.superlogical.com/rex) and [Orca](https://github.com/stablyai/orca) / 터미널 멀티플렉서나 ADE. 지금 들어 있는 것은 Rex와 Orca | Approval requests from your other coding agents show up in Jarvis. Lights around the sphere show which agents are working and which one is waiting for you. Ask Jarvis to list your agents, start one, hand a task to one, or read what it last wrote / 다른 코딩 에이전트의 승인 요청이 자비스에 뜹니다. 구체 둘레의 빛으로 일하는 에이전트와 나를 기다리는 에이전트가 보입니다. 말로 에이전트 목록 보기, 새로 띄우기, 일 맡기기, 최근 출력 읽기를 시킬 수 있습니다 |
| Orca, on top of that / Orca면 추가로 | Resident bots appear as stars on the sphere / 상주 봇이 구체 위의 별로 보입니다 |

Use Amp, T3 Code or another ADE? Ask your agent to connect it. The models are `bin/jarvis_approve.py` for approvals, `bin/jarvis_world.py` for the lights, and `bin/jarvis_rex.py` and `bin/jarvis_orca.py` for handing work over.
Amp, T3 Code 등 다른 ADE를 쓰나요? 에이전트에게 연결해 달라고 시키세요. 본보기는 승인의 `bin/jarvis_approve.py`, 빛의 `bin/jarvis_world.py`, 일 맡기기의 `bin/jarvis_rex.py`와 `bin/jarvis_orca.py`입니다.

## Tools / 도구

Small commands in `bin/` that work on their own. Run one without arguments, or ask your agent how to use it.
`bin/`에 따로 쓸 수 있는 작은 명령도 있습니다. 쓰는 법은 에이전트에게 물어보세요.

| Command / 명령 | What it does / 하는 일 | Needs / 필요한 것 |
|---|---|---|
| `bin/lab` | A full-screen hologram workspace: models you turn with the mouse or your hands, and a fair-ground to take apart / 전체 화면 홀로그램 작업실. 모형을 마우스나 손으로 돌리고, 박람회장을 분해해 봅니다 | |
| `bin/grab` | Moves windows with a pinch in front of the camera / 카메라 앞에서 손으로 집어 창을 옮깁니다 | Camera and Accessibility permission / 카메라와 손쉬운 사용 권한 |
| `bin/guard NAME COMMAND` | Restarts a server that dies and says so aloud / 서버가 죽으면 다시 켜고 말로 알립니다 | |
| `bin/safe-trash PATH` | Moves a folder to the Trash only when nobody is using it / 아무도 쓰지 않는 폴더만 휴지통으로 옮깁니다 | Orca, `trash` |
| `bin/fleet` | One line for each running agent / 돌고 있는 에이전트를 한 줄씩 보여 줍니다 | Rex or Orca / Rex나 Orca |
| `bin/verify COMMAND` | Runs a command in a new tab and tells pass, fail and timeout apart / 새 탭에서 실행하고 성공, 실패, 시간 초과를 구분합니다 | Rex, `jq` |
| `bin/squad --agent NAME "TASK" "TASK"` | Opens two to six of the agents you name in one tab, each in its own worktree / 고른 에이전트 2-6개를 한 탭에, 저마다 다른 작업 폴더로 띄웁니다 | Rex |
| `bin/briefing` | Reads today's calendar and Jira work aloud / 오늘 일정과 Jira 일을 읽어 줍니다 | `claude` with Notion and Atlassian connected / Notion과 Atlassian을 연결한 `claude` |
| `bin/ipad-follow` | Shows the tab that waits for an answer on an iPad / 답을 기다리는 탭을 iPad에 띄웁니다 | Rex, `jq` |

`init.lua` holds key bindings for Rex. It expects this folder at `~/.config/rex`.
`init.lua`는 Rex 단축키 설정입니다. 이 폴더가 `~/.config/rex`에 있을 때 동작합니다.

Write the command of your agent into `~/.config/rex/agent`; the key bindings open that one.
쓰는 에이전트의 명령을 `~/.config/rex/agent`에 적으면 단축키가 그 에이전트를 엽니다.

## Looks / 시안

Three other designs, and how to have your agent draw new ones: [looks](looks/README.md)
다른 시안 세 개와, 에이전트에게 새 시안을 맡기는 방법이 있습니다.

## Contributing / 기여하기

Bugs, ideas and pull requests are welcome, written in English and Korean side by side: [CONTRIBUTING](CONTRIBUTING.md)
버그, 제안, PR 모두 환영합니다. 한영 병기로 써 주세요.

## Licence

[GPL-3.0](LICENSE). The default voice is downloaded from [jgkawell/jarvis](https://huggingface.co/jgkawell/jarvis), which is published under MIT. That licence covers the files, not the actor's voice or the character, so use another voice for anything public or commercial. This is a personal fan project, not connected with Marvel or Disney.
