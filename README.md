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

Your own coding agent is Jarvis's brain. Claude Code is the default and the one used every day. Codex and Grok can sit in too, as experiments. Pick with `bin/brain`, and your agent sorts out the rest from `brains.json`.
당신의 코딩 에이전트가 자비스의 두뇌가 됩니다. 기본은 매일 쓰는 Claude Code이고, Codex와 Grok도 실험으로 앉힐 수 있습니다. `bin/brain`으로 고르면 나머지는 에이전트가 `brains.json`을 보고 맞춥니다.

| Brain / 두뇌 | Account / 계정 | What it can reach / 닿는 것 | What leaves your Mac / Mac 밖으로 가는 것 |
|---|---|---|---|
| Claude Code (default / 기본) | Claude | Commands, files, your connected services / 명령, 파일, 연결된 서비스 | Your voice and text, to Anthropic / 목소리와 글자가 Anthropic으로 |
| Another agent (experimental / 실험 중) | That agent's, with no apps connected / 그 에이전트의 계정, 연결된 앱 없이 | Talk, timers, opening apps, working with agents in Rex / 대화, 타이머, 앱 열기, Rex 에이전트에게 일 맡기기 | Text only, to that agent's company / 글자만 그 회사로 |

## Good to know / 알아 두세요

- It listens for its name on your Mac. Once you call it, click it or type to it, what you say goes to the company behind the brain you picked, under your account. With Claude Code that is the sound your microphone picks up, including other people nearby, and the text. With any other brain, speech is turned into text on your Mac and only that text and the time are sent. Your notes, meetings and errands go to Anthropic with Claude Code. With any other brain they are sent only if you turn that on.
  이름은 이 Mac 안에서만 듣습니다. 부르거나 클릭하거나 글로 써서 깨우면, 한 말이 내가 고른 두뇌의 회사로 내 계정을 통해 갑니다. Claude Code면 옆 사람 말을 포함해 마이크에 들린 소리와 글자가 갑니다. 다른 두뇌면 이 Mac 안에서 글자로 바꾸고, 그 글자와 지금 시각만 보냅니다. 메모, 회의, 심부름은 Claude Code면 Anthropic으로 가고, 다른 두뇌면 켰을 때만 보냅니다.
- When it speaks up by itself while on standby, such as with a reminder, it then listens for a while without its name. Speech is turned into text on your Mac then, and only the text is sent.
  대기 중에 알림처럼 스스로 말한 뒤에는 이름을 부르지 않아도 잠시 듣습니다. 이때는 이 Mac 안에서 글자로 바꾸고, 글자만 보냅니다.
- The conversation is kept as text on your Mac, in `~/.local/share/jarvis-tts/conversation.log`.
  대화는 이 Mac의 위 파일에 글로 남습니다.
- With Claude Code it is not a sandbox. It runs commands and uses your connected services by itself, in that agent's auto mode, and may change or delete things without asking.
  Claude Code를 쓰면 격리된 환경이 아닙니다. 에이전트의 auto 모드로 명령과 연결된 서비스를 직접 쓰고, 묻지 않고 바꾸거나 지울 수도 있습니다.
- A short list always waits for your approval by voice or click, such as `rm -r`, forced pushes, and some Slack, Google Drive, Notion and Bear actions. Plain `rm FILE`, scripts and sending mail are not on it. The list is in `bin/jarvis_gate.py`.
  `rm -r`, 강제 push, 일부 Slack·Google Drive·Notion·Bear 작업처럼 정해 둔 몇 가지만 말이나 클릭으로 승인할 때까지 기다립니다. `rm 파일`, 스크립트, 메일 보내기는 막지 않습니다.
- The settings you made for that agent, including deny rules and hooks, are not loaded.
  그 에이전트에 내가 해 둔 설정, 거절 규칙과 훅은 적용되지 않습니다.
- Enrol your voice. Until you do, anyone it hears can give orders, and approval works only by click or typing.
  목소리를 등록하세요. 등록하기 전에는 누구의 말이든 따르고, 승인은 클릭이나 글로만 받습니다.

## At rest / 쉬는 동안

The sphere shows what is going on. With your calendar connected, a ring closes during the last hour before a meeting. With Rex or Orca, lights in orbit are agents at work and a gold light is one waiting for you. With Orca, stars on the sphere are resident bots.
구체가 지금 상황을 보여 줍니다. 캘린더를 연결하면 회의 한 시간 전부터 고리가 점점 닫힙니다. Rex나 Orca를 쓰면 도는 빛은 일하는 에이전트, 금색 빛은 나를 기다리는 에이전트입니다. Orca를 쓰면 구체 위의 별이 상주 봇입니다.

## Looks / 시안

Three other designs, and how to have your agent draw new ones: [looks](looks/README.md)
다른 시안 세 개와, 에이전트에게 새 시안을 맡기는 방법이 있습니다.

## Contributing / 기여하기

Bugs, ideas and pull requests are welcome in English or Korean: [CONTRIBUTING](CONTRIBUTING.md)
버그, 제안, PR 모두 환영합니다. 한국어로 써도 됩니다.

## Licence

[GPL-3.0](LICENSE). The default voice is downloaded from [jgkawell/jarvis](https://huggingface.co/jgkawell/jarvis), which is published under MIT. That licence covers the files, not the actor's voice or the character, so use another voice for anything public or commercial. This is a personal fan project, not connected with Marvel or Disney.
