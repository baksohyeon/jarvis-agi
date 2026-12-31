---------------------------- MODULE Grab ----------------------------
\* bin/grab.swift (92b2f83) 의 상호작용을 그대로 옮긴 모델. 동작을 바꾸자는 안이 아니라 현재 동작이다.
\* 시간은 단계로, 좌표는 "화면 번호"와 "순간이동 여부"로만 추상화한다. 문턱값은 design/grab-spec.md 에 있다.
EXTENDS Naturals, Sequences

VARIABLES
  app,      \* "off" | "noperm" | "running"
  camera,   \* 카메라 켜짐
  frames,   \* 카메라 프레임이 오는가
  hand,     \* 조작 손: "none" | "engaging" | "locked"
  seen,     \* "now" | "grace"(<=0.35s) | "gone"(0.35~1s, 잠금만 남음)
  pinch,    \* 엔진이 핀치로 보는가
  win,      \* "none" | "finding" | "held" | "flying"
  zone,     \* 스냅 미리보기
  helper,   \* 보조 손: "none" | "idle" | "resize" | "cancelHold" | "fist"
  push,     \* 화면 가장자리를 밀고 있음
  calib,    \* 영점/범위 요청 대기
  screen,   \* 포인터가 있는 화면
  jump,     \* 직전 전이가 포인터를 손 이동 없이 옮겼는가
  end       \* 마지막으로 창을 놓은 이유

vars == <<app, camera, frames, hand, seen, pinch, win, zone, helper, push, calib, screen, jump, end>>
Screens == 1..3

Init ==
  /\ app = "off" /\ camera = FALSE /\ frames = FALSE
  /\ hand = "none" /\ seen = "gone" /\ pinch = FALSE /\ win = "none"
  /\ zone = FALSE /\ helper = "none" /\ push = FALSE /\ calib = FALSE
  /\ screen = 1 /\ jump = FALSE /\ end = "none"

Running == app = "running"
Live == Running /\ frames

----------------------------------------------------------------------------
\* 시작과 종료
Start(trusted) ==
  /\ app = "off"
  /\ app' = IF trusted THEN "running" ELSE "noperm"
  /\ camera' = trusted /\ frames' = trusted /\ jump' = FALSE
  /\ UNCHANGED <<hand, seen, pinch, win, zone, helper, push, calib, screen, end>>
Grant ==
  /\ app = "noperm" /\ app' = "running" /\ camera' = TRUE /\ frames' = TRUE /\ jump' = FALSE
  /\ UNCHANGED <<hand, seen, pinch, win, zone, helper, push, calib, screen, end>>
\* bin/grab stop, Esc(권한이 있을 때): 든 창은 놓고, 던지던 창은 도착시키고, 카메라를 끈다
Quit ==
  /\ app # "off"
  /\ app' = "off" /\ camera' = FALSE /\ frames' = FALSE /\ hand' = "none" /\ seen' = "gone"
  /\ pinch' = FALSE /\ win' = "none" /\ zone' = FALSE /\ helper' = "none" /\ push' = FALSE /\ calib' = FALSE
  /\ end' = IF win = "held" THEN "quit" ELSE end
  /\ jump' = FALSE /\ UNCHANGED screen

----------------------------------------------------------------------------
\* 손 참여: 고른 손을 편 채 가장자리를 피해 0.5s
SeeOpen ==
  /\ Live /\ hand = "none" /\ hand' = "engaging" /\ seen' = "now" /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, pinch, win, zone, helper, push, calib, screen, end>>
AbortEngage ==
  /\ Live /\ hand = "engaging" /\ hand' = "none" /\ seen' = "gone" /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, pinch, win, zone, helper, push, calib, screen, end>>
\* 잠그는 순간 포인터는 마우스가 있는 곳으로 간다
Engage(s) ==
  /\ Live /\ hand = "engaging" /\ hand' = "locked" /\ screen' = s /\ jump' = TRUE
  /\ UNCHANGED <<app, camera, frames, seen, pinch, win, zone, helper, push, calib, end>>

\* 놓기. why: 손가락 폄(open), 추적 상실(lost), 프레임 정지(stall)
Release(why, outcome) ==
  /\ win = "held"
  /\ outcome \in {"placed", "snapped", "thrown"}
  /\ outcome = "snapped" => zone
  /\ win' = IF outcome = "thrown" THEN "flying" ELSE "none"
  /\ end' = IF why = "open" THEN outcome ELSE why \o "-" \o outcome
  /\ zone' = FALSE

----------------------------------------------------------------------------
\* 추적 상실
Lose ==
  /\ Live /\ hand = "locked" /\ seen = "now" /\ seen' = "grace" /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, hand, pinch, win, zone, helper, push, calib, screen, end>>
\* 0.35s 안에 돌아오면 그대로 이어진다
BackSoon ==
  /\ Live /\ seen = "grace" /\ seen' = "now" /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, hand, pinch, win, zone, helper, push, calib, screen, end>>
\* 0.35s 초과: 들고 있으면 놓는다. 직전 속도가 빠르면 던지고, 스냅이 떠 있으면 스냅한다(현재 동작)
GraceOver ==
  /\ Live /\ seen = "grace" /\ seen' = "gone"
  /\ IF win = "held"
       THEN \E o \in {"placed", "snapped", "thrown"} :
              /\ Release("lost", o)
              /\ IF o = "thrown" THEN \E s \in Screens \ {screen} : screen' = s /\ jump' = TRUE
                                 ELSE UNCHANGED screen /\ jump' = FALSE
       ELSE /\ win' = IF win = "finding" THEN "none" ELSE win
            /\ zone' = FALSE /\ jump' = FALSE /\ UNCHANGED <<end, screen>>
  /\ pinch' = FALSE /\ helper' = "none" /\ push' = FALSE
  /\ UNCHANGED <<app, camera, frames, hand, calib>>
\* 1s 안에 돌아오면 재참여 동작 없이 잠금 유지, 단 포인터는 다시 마우스 위치로
Reacquire(s) ==
  /\ Live /\ hand = "locked" /\ seen = "gone" /\ seen' = "now" /\ screen' = s /\ jump' = TRUE
  /\ UNCHANGED <<app, camera, frames, hand, pinch, win, zone, helper, push, calib, end>>
Unlock ==
  /\ Live /\ hand = "locked" /\ seen = "gone" /\ hand' = "none" /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, seen, pinch, win, zone, helper, push, calib, screen, end>>

----------------------------------------------------------------------------
\* 집기 (2프레임, 비율 < 0.45). 창 찾기는 비동기
Pinch ==
  /\ Live /\ hand = "locked" /\ seen = "now" /\ ~pinch
  /\ pinch' = TRUE /\ win' = "finding" /\ push' = FALSE /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, hand, seen, zone, helper, calib, screen, end>>
Found(ok) ==
  /\ Running /\ win = "finding" /\ pinch
  /\ win' = (IF ok THEN "held" ELSE "none") /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, hand, seen, pinch, zone, helper, push, calib, screen, end>>
\* 벌리기 (2프레임, 비율 > 0.65)
Open ==
  /\ Live /\ hand = "locked" /\ seen = "now" /\ pinch /\ pinch' = FALSE
  /\ IF win = "held"
       THEN \E o \in {"placed", "snapped", "thrown"} :
              /\ Release("open", o)
              /\ IF o = "thrown" THEN \E s \in Screens \ {screen} : screen' = s /\ jump' = TRUE
                                 ELSE UNCHANGED screen /\ jump' = FALSE
       ELSE /\ win' = IF win = "finding" THEN "none" ELSE win
            /\ jump' = FALSE /\ UNCHANGED <<zone, end, screen>>
  /\ push' = FALSE
  /\ UNCHANGED <<app, camera, frames, hand, seen, helper, calib>>
Landed ==
  /\ Running /\ win = "flying" /\ win' = "none" /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, hand, seen, pinch, zone, helper, push, calib, screen, end>>

\* 스냅 미리보기: 느린 손(<0.8)이 가장자리 36pt 에 0.18s
ZoneToggle ==
  /\ Live /\ win = "held" /\ seen = "now" /\ helper # "resize" /\ zone' = ~zone /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, hand, seen, pinch, win, helper, push, calib, screen, end>>

\* 가장자리 넘기: 0.09 손단위 넘게 0.25s. 포인터(와 든 창)는 다음 화면 한가운데로 간다
PushEdge ==
  /\ Live /\ hand = "locked" /\ seen = "now" /\ push' = ~push /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, hand, seen, pinch, win, zone, helper, calib, screen, end>>
Cross(s) ==
  /\ Live /\ push /\ seen = "now" /\ s # screen /\ screen' = s /\ push' = FALSE /\ jump' = TRUE
  /\ UNCHANGED <<app, camera, frames, hand, seen, pinch, win, zone, helper, calib, end>>

----------------------------------------------------------------------------
\* 보조 손: 조작 손이 잠겨 있을 때만, 반대 손을 0.5s 펴서 참여
HelperJoin ==
  /\ Live /\ hand = "locked" /\ seen = "now" /\ helper = "none" /\ ~calib /\ helper' = "idle" /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, hand, seen, pinch, win, zone, push, calib, screen, end>>
HelperPose(p) ==
  /\ Live /\ helper # "none" /\ seen = "now"
  /\ p \in {"idle", "resize", "cancelHold", "fist"}
  /\ p \in {"resize", "cancelHold"} => win = "held"
  /\ helper' = p /\ zone' = (IF p = "resize" THEN FALSE ELSE zone) /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, hand, seen, pinch, win, push, calib, screen, end>>
HelperLeave ==
  /\ Live /\ helper # "none" /\ helper' = "none" /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, hand, seen, pinch, win, zone, push, calib, screen, end>>
\* 편 손 1s 정지: 되돌리고 놓는다. 핀치는 남아 있어 다시 벌려야 집을 수 있다
Cancel ==
  /\ Live /\ helper = "cancelHold" /\ win = "held"
  /\ win' = "none" /\ zone' = FALSE /\ end' = "cancelled" /\ helper' = "idle" /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, hand, seen, pinch, push, calib, screen>>

----------------------------------------------------------------------------
\* 영점/범위: bin/grab zero|calibrate. 잠금을 풀고 다시 참여해야 한다
AskCalib ==
  /\ Running /\ ~calib /\ calib' = TRUE /\ hand' = "none" /\ seen' = IF hand = "none" THEN seen ELSE "grace"
  /\ helper' = "none" /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, pinch, win, zone, push, screen, end>>
\* 30s 만료 또는 완료. 완료하면 포인터는 화면 가운데로
CalibDone(moved) ==
  /\ Running /\ calib /\ calib' = FALSE /\ jump' = moved
  /\ moved => (hand = "locked" /\ win # "held")
  /\ UNCHANGED <<app, camera, frames, hand, seen, pinch, win, zone, helper, push, screen, end>>

\* 카메라가 멈추면 0.5s 타이머가 1s 뒤 놓는다
Stall ==
  /\ Live /\ frames' = FALSE /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, hand, seen, pinch, win, zone, helper, push, calib, screen, end>>
Watchdog ==
  /\ Running /\ ~frames /\ win = "held" /\ Release("stall", "placed") /\ pinch' = FALSE /\ jump' = FALSE
  /\ UNCHANGED <<app, camera, frames, hand, seen, helper, push, calib, screen>>

----------------------------------------------------------------------------
Exits == Open \/ Cancel \/ GraceOver \/ Watchdog \/ Quit

Next ==
  \/ \E t \in BOOLEAN : Start(t)
  \/ Grant \/ Quit \/ SeeOpen \/ AbortEngage \/ \E s \in Screens : Engage(s) \/ Reacquire(s) \/ Cross(s)
  \/ Lose \/ BackSoon \/ GraceOver \/ Unlock
  \/ Pinch \/ \E ok \in BOOLEAN : Found(ok)
  \/ Open \/ Landed \/ ZoneToggle \/ PushEdge
  \/ HelperJoin \/ \E p \in {"idle", "resize", "cancelHold", "fist"} : HelperPose(p)
  \/ HelperLeave \/ Cancel \/ AskCalib \/ \E m \in BOOLEAN : CalibDone(m)
  \/ Stall \/ Watchdog

Spec == Init /\ [][Next]_vars /\ WF_vars(Watchdog)

----------------------------------------------------------------------------
TypeOK ==
  /\ app \in {"off", "noperm", "running"} /\ hand \in {"none", "engaging", "locked"}
  /\ seen \in {"now", "grace", "gone"} /\ win \in {"none", "finding", "held", "flying"}
  /\ helper \in {"none", "idle", "resize", "cancelHold", "fist"} /\ screen \in Screens

\* 꺼져 있거나 권한이 없으면 카메라는 꺼져 있다
CameraOff == app # "running" => ~camera
\* 꺼진 뒤에 든 창이 남지 않는다
NothingLeftHeld == app = "off" => win = "none"
\* 든 창에는 늘 빠져나갈 길이 있다
HoldHasExit == win = "held" => ENABLED Exits
\* 핀치가 아니면 들고 있지 않다
HeldMeansPinched == win = "held" => pinch
\* 보조 손은 조작 손 없이 존재하지 않는다 (조작 손은 하나)
OneControl == helper # "none" => hand = "locked"
\* 카메라가 죽어도 결국 놓는다
StallLetsGo == (win = "held" /\ ~frames) ~> (win # "held")

----------------------------------------------------------------------------
\* 아래 둘은 현재 동작에서 깨진다 (GrabFindings*.cfg 로 반례를 본다)
\* 포인터는 손 이동 없이 옮겨지지 않는다
NoJump == ~jump
\* 적어도 창을 들고 있는 동안에는 옮겨지지 않는다
NoJumpWhileHolding == ~(jump /\ win = "held")
\* 추적을 잃었다고 창을 던지거나 스냅하지 않는다
LossOnlyPlaces == end \notin {"lost-thrown", "lost-snapped"}
=============================================================================
