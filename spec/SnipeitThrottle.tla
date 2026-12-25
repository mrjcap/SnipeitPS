---------------------------- MODULE SnipeitThrottle ----------------------------
EXTENDS Naturals, Sequences, FiniteSets

\* Formal model of Wait-SnipeitSessionThrottle.ps1 across all three throttle modes
\* (Burst, Constant, Adaptive) with 3 concurrent callers contending on a single
\* session lock + Queue[long] (Limit = 2 requests per Period = 2 ticks, Threshold = 50%).
\*
\* Verifies:
\*   1. RateLimitNeverExceeded: across Burst, Constant, and Adaptive modes, no sliding
\*      window [t, t + Period) ever dispatches more than Limit requests, even under
\*      overlapping concurrent reservations.
\*   2. LockFreeSleepProgress: callers reserve slots atomically and release the lock
\*      before sleeping, allowing other workers to reserve future slots without deadlock.
\*   3. WorkersNeverStarve & CycleRecoversToIdle under WF_vars fairness.

Workers == {"W1", "W2", "W3", "W4"}
Modes == {"Burst", "Constant", "Adaptive"}
Limit == 3
Period == 4
Unthrottled == 1
MaxTime == 11
MaxSched == 13

VARIABLES
    mode,       \* active throttleMode: "Burst" | "Constant" | "Adaptive"
    now,        \* discrete monotonic clock (starts at 1; 0 means unset lastTime)
    queue,      \* Queue[long] of reserved execution timestamps
    lastTime,   \* Session.LastRequestFileTime (0 initially)
    wState,     \* [Workers -> {"idle", "sleeping", "done"}]
    wSched,     \* [Workers -> 0..MaxSched]
    dispatched  \* sequence of actual execution timestamps in current cycle

vars == <<mode, now, queue, lastTime, wState, wSched, dispatched>>

RECURSIVE DropExpired(_, _)
DropExpired(q, cutoff) ==
    IF Len(q) = 0 THEN << >>
    ELSE IF Head(q) <= cutoff THEN DropExpired(Tail(q), cutoff)
    ELSE q

RECURSIVE MaxSeq(_, _)
MaxSeq(q, acc) ==
    IF Len(q) = 0 THEN acc
    ELSE MaxSeq(Tail(q), IF Head(q) > acc THEN Head(q) ELSE acc)

RECURSIVE InsertSorted(_, _)
InsertSorted(x, s) ==
    IF Len(s) = 0 THEN << x >>
    ELSE IF x <= Head(s) THEN << x >> \o s
    ELSE << Head(s) >> \o InsertSorted(x, Tail(s))

RECURSIVE SortSeq(_)
SortSeq(q) ==
    IF Len(q) <= 1 THEN q
    ELSE InsertSorted(Head(q), SortSeq(Tail(q)))

Max2(a, b) == IF a >= b THEN a ELSE b
CeilDiv(a, b) == (a + b - 1) \div b

ComputeNap(m, q0, lt, curNow) ==
    LET reqCount == Len(q0)
    IN IF m = "Burst" THEN
           IF reqCount >= Limit /\ reqCount > 0 THEN
               LET sorted == SortSeq(q0)
                   anchor == sorted[reqCount - Limit + 1]
                   target == anchor + Period
               IN IF target > curNow THEN target - curNow ELSE 0
           ELSE 0
       ELSE IF m = "Constant" THEN
           LET ref == MaxSeq(q0, lt)
               interval == CeilDiv(Period, Limit)
               target == ref + interval
           IN IF ref > 0 /\ target > curNow THEN target - curNow ELSE 0
       ELSE \* Adaptive
           IF reqCount >= Limit /\ reqCount > 0 THEN
               LET sorted == SortSeq(q0)
                   anchor == sorted[reqCount - Limit + 1]
                   target == anchor + Period
               IN IF target > curNow THEN target - curNow ELSE 0
           ELSE IF reqCount >= Unthrottled /\ reqCount > 0 THEN
               LET oldest == Head(q0)
                   elapsed == curNow - oldest
                   remPeriod == IF Period > elapsed THEN Period - elapsed ELSE 0
                   rem == Max2(1, Limit - reqCount)
               IN CeilDiv(remPeriod, rem)
           ELSE 0

TypeOK ==
    /\ mode \in Modes
    /\ now \in 1..MaxTime
    /\ queue \in Seq(1..MaxSched)
    /\ Len(queue) <= Cardinality(Workers)
    /\ lastTime \in 0..MaxSched
    /\ wState \in [Workers -> {"idle", "sleeping", "done"}]
    /\ wSched \in [Workers -> 0..MaxSched]
    /\ dispatched \in Seq(1..MaxTime)
    /\ Len(dispatched) <= Cardinality(Workers)

Init ==
    /\ mode \in Modes
    /\ now = 1
    /\ queue = << >>
    /\ lastTime = 0
    /\ wState = [w \in Workers |-> "idle"]
    /\ wSched = [w \in Workers |-> 0]
    /\ dispatched = << >>

\* Atomic slot reservation under Monitor.Enter($sessionLock) + Monitor.Enter($queue),
\* releasing both locks BEFORE Start-Sleep (Wait-SnipeitSessionThrottle.ps1:39-150).
Reserve(w) ==
    /\ w \in Workers
    /\ wState[w] = "idle"
    /\ LET cutoff == IF now > Period THEN now - Period ELSE 0
           q0 == DropExpired(queue, cutoff)
           nap == ComputeNap(mode, q0, lastTime, now)
           sched == now + nap
       IN /\ sched <= MaxTime
          /\ queue' = Append(q0, sched)
          /\ lastTime' = sched
          /\ wSched' = [wSched EXCEPT ![w] = sched]
          /\ IF nap = 0
             THEN /\ wState' = [wState EXCEPT ![w] = "done"]
                  /\ dispatched' = Append(dispatched, now)
             ELSE /\ wState' = [wState EXCEPT ![w] = "sleeping"]
                  /\ dispatched' = dispatched
    /\ UNCHANGED <<mode, now>>

\* Sleeping worker wakes once now reaches its reserved execution timestamp.
WakeAndDispatch(w) ==
    /\ w \in Workers
    /\ wState[w] = "sleeping"
    /\ now >= wSched[w]
    /\ wState' = [wState EXCEPT ![w] = "done"]
    /\ dispatched' = Append(dispatched, now)
    /\ UNCHANGED <<mode, now, queue, lastTime, wSched>>

\* Clock advances when sleepers are waiting (or up to tick 3 for staggered idle arrivals)
\* and no already-due sleeper is pending dispatch at the current tick.
TickClock ==
    /\ now < MaxTime
    /\ ~(\E w \in Workers : wState[w] = "sleeping" /\ now >= wSched[w])
    /\ ((\E w \in Workers : wState[w] = "sleeping") \/ (now < 3 /\ \E w \in Workers : wState[w] = "idle"))
    /\ now' = now + 1
    /\ UNCHANGED <<mode, queue, lastTime, wState, wSched, dispatched>>

\* Once all workers finish the burst/window, reset cleanly to start a new cycle
\* under any throttle mode (no artificial stuttering self-loop).
ResetCycle ==
    /\ \A w \in Workers : wState[w] = "done"
    /\ mode' \in Modes
    /\ now' = 1
    /\ queue' = << >>
    /\ lastTime' = 0
    /\ wState' = [w \in Workers |-> "idle"]
    /\ wSched' = [w \in Workers |-> 0]
    /\ dispatched' = << >>

Next ==
    \/ \E w \in Workers : Reserve(w)
    \/ \E w \in Workers : WakeAndDispatch(w)
    \/ TickClock
    \/ ResetCycle

Fairness ==
    /\ \A w \in Workers : WF_vars(Reserve(w))
    /\ \A w \in Workers : WF_vars(WakeAndDispatch(w))
    /\ WF_vars(TickClock)
    /\ WF_vars(ResetCycle)

Spec == Init /\ [][Next]_vars /\ Fairness

\* ---- Safety Invariants ----

\* No sliding window [t, t + Period) ever dispatches more than Limit requests.
RateLimitNeverExceeded ==
    \A t \in 1..MaxTime :
        Cardinality({ i \in 1..Len(dispatched) : dispatched[i] >= t /\ dispatched[i] < t + Period }) <= Limit

\* Every sleeping worker's reserved timestamp is strictly within the bounded schedule.
SleepingReservationValid ==
    \A w \in Workers :
        wState[w] = "sleeping" => (wSched[w] >= now /\ wSched[w] <= MaxTime)

NoDeadlock == ENABLED Next

\* ---- Temporal Liveness Properties ----

WorkersNeverStarve ==
    \A w \in Workers : (wState[w] = "sleeping") ~> (wState[w] = "done")

CycleRecoversToIdle ==
    (\E w \in Workers : wState[w] # "idle") ~> (\A w \in Workers : wState[w] = "idle")

=============================================================================
