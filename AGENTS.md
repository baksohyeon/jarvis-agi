# Installing jarvis-agi for a user

1. Run `bin/setup --check` and read what is missing.
2. Install missing tools with the commands it prints. Ask the user before installing Homebrew or the Xcode tools.
3. Run `bin/setup`. It downloads about 8 GB, so tell the user first. The default voice comes from https://huggingface.co/jgkawell/jarvis and is not stored in this repository. If that download fails, setup continues with the macOS voice Daniel, and `bin/setup --voice jarvis` tries again later.
4. Play the sample with `afplay ~/.local/share/jarvis-tts/voice/ref.wav` and ask the user whether they like it. For another voice, get a clean 5 to 15 second recording and its exact words, then run `bin/setup --voice FILE "WORDS"`.
5. Run `bin/jarvis --app`. macOS asks for the microphone. Only the user can allow it.
6. Ask the user how to address them, their languages and their projects, then fill in `jarvis-notes.md`. Put no secrets in it.
7. Offer to enrol their voice: record five short clips with `ffmpeg -f avfoundation -i ":default" -ac 1 -ar 16000 -t 4 clip1.wav`, then run `bin/converse --enroll clip*.wav`. Without this step Jarvis obeys anyone.
8. Ask the user to say "Jarvis, what time is it?" and check `~/.local/share/jarvis-tts/conversation.log`.

Keep the approval gate on. `bin/jarvis_gate.py` holds risky actions until the user approves them.

## Changing the code

- Write code without comments.
- Run `bin/jarvis --test`, `bin/converse --test`, `python3 bin/jarvis_gate.py --test`, `test/types`, and `~/.local/share/jarvis-tts/bin/python test/statemachine_test.py`.
- `reports/statemachine.md` describes the states. Its fingerprint must match the code, and a test checks that.
