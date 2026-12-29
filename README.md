# jarvis-agi

![Jarvis](docs/hologram.png)

A voice assistant for your Mac. Say "Jarvis" or "자비스" and talk to it. It answers aloud in English, shows English and Korean subtitles under a hologram, and does the work with Claude Code.

이름을 부르면 깨어나는 Mac 음성 비서입니다. 영어로 말하고, 홀로그램 아래에 영어와 한국어 자막을 함께 띄웁니다. 일은 Claude Code가 합니다.

## What it does

- Listens for its name on your Mac. You can interrupt it while it speaks.
- Obeys only your voice once you enrol it. Until then it obeys anyone.
- Asks before risky actions. You approve by voice or by clicking the card.
- Shows approval requests from coding agents in Rex and Orca, if you use them.
- Remembers what you tell it in `jarvis-notes.md`, which stays on your Mac and out of git.
- Opens a full-screen workspace that builds 3D models from a spoken request.

Speech recognition and the voice run on your Mac. What you say after the name is sent as text to Claude, under your own account.

## What you need

- A Mac with Apple silicon. It used about 9 GB of memory on an M4 Max, so 32 GB is comfortable.
- [Claude Code](https://claude.com/claude-code), signed in.
- `brew install uv ffmpeg tmux` and `xcode-select --install`
- About 10 GB of disk space for models and packages.

## Install

Give this folder to your coding agent and say "read AGENTS.md and install this", or run:

```
bin/setup
bin/jarvis --app
```

`bin/setup --check` lists what is missing. It is safe to run `bin/setup` again.

## Make it yours

| What | Where |
|---|---|
| Character and rules | `jarvis.md` |
| What it knows about you | `jarvis-notes.md`, made on first start |
| Its voice | `bin/setup --voice sample.wav "the words in the sample"`, or `bin/setup --voice jarvis` for the default |
| Another hologram | `xcrun swiftc -O -o ~/.local/share/jarvis-tts/hologram looks/ironman1.swift` |
| Whose voice it obeys | `bin/converse --enroll one.wav two.wav` (16 kHz, mono, 16 bit) |

## The voice

No voice is stored in this repository. `bin/setup` downloads [jgkawell/jarvis](https://huggingface.co/jgkawell/jarvis) from Hugging Face and makes a short sample that the speech model follows. Its author published the files under MIT and describes them as emulating JARVIS from the Marvel films. That licence covers the files. It does not give you rights to the actor's voice or the character, so choose another voice before you publish recordings or sell anything.

## Licence

[GPL-3.0](LICENSE). You may use, change, share and sell it. If you distribute a changed version, share its source under the same licence. This is a personal fan project. It is not connected with Marvel or Disney.
