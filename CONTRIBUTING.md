# Contributing / 기여하기

Fixes, ideas and new looks are welcome. Code written with an agent is fine; have it read [llms.txt](llms.txt) first.
수정, 제안, 새 디자인 모두 환영합니다. 에이전트로 짠 코드도 좋습니다. 먼저 [llms.txt](llms.txt)를 읽게 해 주세요.

## Write in both languages / 한영 병기로 쓰기

Write pull requests, issues, review comments and docs in English and Korean side by side: the English line first, the same thing in Korean right under it. Your agent can write the other language for you.
PR, 이슈, 리뷰 댓글, 문서는 한영 병기로 써 주세요. 영어 한 줄을 먼저 쓰고, 바로 아래에 같은 내용을 한국어로 씁니다. 모르는 쪽 언어는 에이전트에게 맡기면 됩니다.

```md
- The timer now rings when the screen is locked.
  화면이 잠겨 있어도 타이머가 울립니다.
```

Titles, commit messages and code stay in English.
제목, 커밋 메시지, 코드는 영어로 씁니다.

## Before a pull request / PR을 올리기 전에

Run these on a Mac with Jarvis installed. If you cannot run one, say so in the pull request.
자비스를 설치한 맥에서 아래를 돌려 주세요. 돌릴 수 없는 것이 있으면 PR에 적어 주시면 됩니다.

```sh
bin/jarvis --test
bin/converse --test
python3 bin/jarvis_gate.py --test
python3 test/acp_test.py
python3 test/brain_test.py
python3 test/desk_test.py
python3 test/seal_test.py
test/types
~/.local/share/jarvis-tts/bin/python test/statemachine_test.py
```

- Write code without comments.
  코드에 주석을 쓰지 않습니다.
- If the state-machine test reports a new fingerprint, check that `reports/statemachine.md` still describes the code, then put the new fingerprint there.
  상태 기계 시험이 새 지문을 알려 주면, `reports/statemachine.md`의 설명이 코드와 맞는지 보고 지문을 바꿔 주세요.
- Write what you tried and what you did not.
  해 본 것과 해 보지 않은 것을 적어 주세요.

Your contribution is published under [GPL-3.0](LICENSE), like the rest of the project.
기여한 내용은 이 프로젝트와 같은 [GPL-3.0](LICENSE)으로 공개됩니다.
