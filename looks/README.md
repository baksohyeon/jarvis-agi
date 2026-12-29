# Looks / 시안

Three designs that three agents drew at the same time from one brief. The owner compared them side by side, liked the first, dropped the third, and in the end went back to the original sphere. All three stay here so that you can use them or start from them.

에이전트 셋이 같은 지시문으로 동시에 그린 시안입니다. 나란히 놓고 비교해 1번을 고르고 3번을 뺐다가, 결국 원래 구체로 돌아갔습니다. 가져다 쓰거나 출발점으로 삼으세요.

Each sheet shows, from the top left: standby, listening, thinking, speaking softly, speaking loudly, and listening over a light window.
그림 순서는 왼쪽 위부터 대기, 듣기, 생각, 작게 말하기, 크게 말하기, 밝은 창 위에서 듣기입니다.

## 1. Rings

Hair-thin rings at different depths, mostly empty space. Source: [ironman1.swift](ironman1.swift)

![Rings](ironman1.jpg)

## 2. Atom

A sphere of nested shells, points and fine threads. Source: [atom.swift](atom.swift)

![Atom](atom.jpg)

## 3. Gimbal

A point-cloud core inside wide rings, with the voice drawn around its equator. Source: [gimbal.swift](gimbal.swift)

![Gimbal](gimbal.jpg)

All three are studies from an earlier version. Do not run them in place of the hologram: clicking to approve does not work with them. To use one, move its shader and shapes into `bin/hologram.swift`.

셋 다 이전 버전으로 만든 시안입니다. 홀로그램 대신 바로 실행하지 마세요. 클릭으로 승인할 수 없습니다. 쓰려면 셰이더와 모양을 `bin/hologram.swift`로 옮기세요.

Draw a sheet yourself, without opening a window:

```
xcrun swiftc -O -o /tmp/atom looks/atom.swift && /tmp/atom --photo /tmp/atom.png
```

## Make your own with your agent / 내 에이전트로 시안 뽑기

Paste this into your agent and change the parts in capitals.
아래 글을 에이전트에 붙여 넣고 대문자 부분만 바꾸세요.

```
Design three new looks for the Jarvis hologram. Read looks/README.md first.
Start three agents at the same time. Give all three the same goal and rules, and each a different art direction:
  A: DIRECTION ONE   B: DIRECTION TWO   C: A AND B JOINED
What I dislike about the current look: SAY IT IN YOUR OWN WORDS.
Colours allowed: COLOURS. Never: COLOURS OR SHAPES.
Each agent works on its own copy of bin/hologram.swift and never touches the running one.
Show me the three sheets side by side, numbered, before you change anything.
```

What made it work, for the agent:

1. **Give each agent a scene, not an adjective.** "Hair-thin rings at different depths, mostly empty space" can be drawn. "Futuristic" cannot.
2. **Write down what is forbidden.** Colours, shapes, thick glow and fake text. Pass on the owner's own complaint.
3. **Lock everything except the look.** Replace the shader, `anatomy()` and `Renderer`. Keep the input lines, subtitles, cards, window and click areas.
4. **Add a hidden `--photo OUT.png` mode.** It draws into an offscreen texture and exits before a window opens, so nobody's screen is disturbed.
5. **Use the same six pictures for every design.** One pretty frame hides a weak standby or an unreadable light background.
6. **Look at your own picture and improve it at least three times.** Open the PNG, criticise it as an art director, change it, and draw it again. An agent that cannot see images should ask one that can.
7. **Measure it.** Average the GPU time of 60 frames of 920 x 920 pixels. The limit was 3 ms.
8. **Ask for the flaws, not only the result.** Each agent lists what still looks wrong.
9. **Judge it moving and at its real size.** The winner on paper lost once it ran on the desktop. Show a short film, then keep the old look ready to put back.
