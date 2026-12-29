# jarvis-agi

![Jarvis](docs/hologram.png)

Say "Jarvis" and talk to your Mac. It answers aloud, shows English and Korean subtitles under a hologram, and gets the work done.

"자비스"라고 부르고 말하면 됩니다. 소리로 대답하고, 홀로그램 아래에 영어와 한국어 자막을 띄우고, 부탁한 일을 직접 합니다.

## Install / 설치

Paste this into Claude Code. 아래 문장을 Claude Code에 붙여 넣으세요.

```
Install https://github.com/baksohyeon/jarvis-agi for me. Read llms.txt in that repository and follow it.
```

You need a Mac with Apple silicon and a Claude account. Your agent does the rest.
Apple 칩 Mac과 Claude 계정만 있으면 나머지는 에이전트가 합니다.

## Good to know / 알아 두세요

- It listens for its name on your Mac. Once awake, it uses Claude Code dictation: the sound your microphone picks up, including other people nearby, and the text go to Anthropic under your Claude account.
  이름은 이 Mac 안에서만 듣습니다. 깨어난 뒤에는 Claude Code 받아쓰기를 써서, 옆 사람 말을 포함해 마이크에 들린 소리와 글자가 내 Claude 계정으로 Anthropic에 갑니다.
- The conversation is kept as text on your Mac, in `~/.local/share/jarvis-tts/conversation.log`.
  대화는 이 Mac의 위 파일에 글로 남습니다.
- It asks before risky actions, and you approve by voice or click.
  위험한 일은 먼저 묻고, 말이나 클릭으로 승인합니다.

## Licence

[GPL-3.0](LICENSE). The default voice is downloaded from [jgkawell/jarvis](https://huggingface.co/jgkawell/jarvis), which is published under MIT. That licence covers the files, not the actor's voice or the character, so use another voice for anything public or commercial. This is a personal fan project, not connected with Marvel or Disney.
