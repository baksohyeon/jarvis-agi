---- MODULE Reply ----
EXTENDS Naturals
CONSTANT Fixed
VARIABLES brain, follower, events, mode, answer, told, bad
vars == <<brain, follower, events, mode, answer, told, bad>>

Init == /\ brain = "up" /\ follower = "reading" /\ events = "reading"
        /\ mode = "listening" /\ answer = "none" /\ told = FALSE /\ bad = 0

\* The owner speaks. Only a live events thread hears the engine.
Ask == /\ events = "reading" /\ mode = "listening" /\ answer = "none"
       /\ mode' = "thinking" /\ answer' = "owed" /\ UNCHANGED <<brain, follower, events, told, bad>>

Deliver == /\ brain = "up" /\ follower = "reading" /\ answer = "owed"
           /\ answer' = "none" /\ mode' = "listening" /\ told' = FALSE /\ UNCHANGED <<brain, follower, events, bad>>

\* A transcript line or an engine event that the code did not expect.
FollowerSurprise == /\ follower = "reading" /\ bad = 0 /\ bad' = 1
                    /\ follower' = IF Fixed THEN "reading" ELSE "dead"
                    /\ told' = (told \/ Fixed)
                    /\ UNCHANGED <<brain, events, mode, answer>>

EventsSurprise == /\ events = "reading" /\ bad = 0 /\ bad' = 1
                  /\ events' = IF Fixed THEN "reading" ELSE "dead"
                  /\ told' = (told \/ Fixed)
                  /\ UNCHANGED <<brain, follower, mode, answer>>

BrainDies == /\ brain = "up" /\ brain' = "dead" /\ UNCHANGED <<follower, events, mode, answer, told, bad>>

\* 45 quiet seconds and the brain is not at work.
Timeout == /\ mode = "thinking" /\ (brain = "dead" \/ follower = "dead")
           /\ mode' = "standby" /\ answer' = "lost" /\ told' = Fixed
           /\ UNCHANGED <<brain, follower, events, bad>>

Done == UNCHANGED vars
Next == Ask \/ Deliver \/ FollowerSurprise \/ EventsSurprise \/ BrainDies \/ Timeout \/ Done

Spec == Init /\ [][Next]_vars /\ WF_vars(Deliver) /\ WF_vars(Timeout)

NoSilentLoss == answer = "lost" => told
NoDeafThread == events = "reading"
NoMuteBrain == follower = "reading"
EveryQuestionEnds == (answer = "owed") ~> (answer \in {"none", "lost"})
====
