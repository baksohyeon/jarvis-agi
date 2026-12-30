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

Jarvis is vendor neutral. The coding agent you already use becomes its brain: Codex, Grok, Claude Code or another. To connect or switch one, just ask your agent.
자비스는 벤더 중립입니다. Codex, Grok, Claude Code 등 이미 쓰고 있는 코딩 에이전트가 두뇌가 됩니다. 연결하거나 바꾸고 싶으면 에이전트에게 시키세요.

| Brain / 두뇌 | Account / 계정 | What it can reach / 닿는 것 |
|---|---|---|
| Codex, Grok and others / Codex, Grok 등 | ChatGPT, Grok or that agent's, with no apps connected / ChatGPT, Grok 또는 그 에이전트의 계정, 연결된 앱 없이 | Talk, timers, opening apps, and handing work to agents in Rex, from inside a sandbox / 대화, 타이머, 앱 열기, Rex 에이전트에게 일 맡기기. 샌드박스 안에서 |
| Claude Code | Claude | Commands, files, your connected services / 명령, 파일, 연결된 서비스 |

## Good to know / 알아 두세요

- No telemetry. Jarvis hears its name on your Mac, and what you say after that goes to the agent you picked. For how it is handled there, see the terms of the company behind that agent.
  텔레메트리는 없습니다. 이름은 이 Mac 안에서만 듣고, 그다음에 한 말은 고른 에이전트로 갑니다. 그 뒤의 처리는 그 에이전트 회사의 약관을 참고하세요.
- When it speaks up by itself while on standby, such as with a reminder, it then listens for a while without its name.
  대기 중에 알림처럼 스스로 말한 뒤에는 이름을 부르지 않아도 잠시 듣습니다.
- The conversation is kept as text on your Mac, in `~/.local/share/jarvis-tts/conversation.log`.
  대화는 이 Mac의 위 파일에 글로 남습니다.
- A short list always waits for your approval by voice or click, such as `rm -r`, forced pushes, and some Slack, Google Drive, Notion and Bear actions. Plain `rm FILE`, scripts and sending mail are not on it. The list is in `bin/jarvis_gate.py`.
  `rm -r`, 강제 push, 일부 Slack·Google Drive·Notion·Bear 작업처럼 정해 둔 몇 가지만 말이나 클릭으로 승인할 때까지 기다립니다. `rm 파일`, 스크립트, 메일 보내기는 막지 않습니다.
- The settings you made for your agent, including deny rules and hooks, are not loaded.
  내 에이전트에 해 둔 설정, 거절 규칙과 훅은 적용되지 않습니다.
- Enrol your voice. Until you do, anyone it hears can give orders, and approval works only by click or typing.
  목소리를 등록하세요. 등록하기 전에는 누구의 말이든 따르고, 승인은 클릭이나 글로만 받습니다.

## At rest / 쉬는 동안

The sphere shows what is going on. With your calendar connected, a ring closes during the last hour before a meeting. With Rex or Orca, lights in orbit are agents at work and a gold light is one waiting for you. With Orca, stars on the sphere are resident bots.
구체가 지금 상황을 보여 줍니다. 캘린더를 연결하면 회의 한 시간 전부터 고리가 점점 닫힙니다. Rex나 Orca를 쓰면 도는 빛은 일하는 에이전트, 금색 빛은 나를 기다리는 에이전트입니다. Orca를 쓰면 구체 위의 별이 상주 봇입니다.

## Looks / 시안

Three other designs, and how to have your agent draw new ones: [looks](looks/README.md)
다른 시안 세 개와, 에이전트에게 새 시안을 맡기는 방법이 있습니다.

## Contributing / 기여하기

Bugs, ideas and pull requests are welcome, written in English and Korean side by side: [CONTRIBUTING](CONTRIBUTING.md)
버그, 제안, PR 모두 환영합니다. 한영 병기로 써 주세요.

## Licence

[GPL-3.0](LICENSE). The default voice is downloaded from [jgkawell/jarvis](https://huggingface.co/jgkawell/jarvis), which is published under MIT. That licence covers the files, not the actor's voice or the character, so use another voice for anything public or commercial. This is a personal fan project, not connected with Marvel or Disney.
