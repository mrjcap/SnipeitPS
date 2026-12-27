---------------------------- MODULE SnipeitWebSessionPool ----------------------------
EXTENDS Naturals, FiniteSets

\* Formal model of SnipeitPS per-thread WebRequestSession pooling and finally-block
\* header/cookie cleanup across Get-SnipeitWebSession.ps1, Get-SnipeitFastRuntime.ps1,
\* Clear-SnipeitWebSessionState.ps1, Invoke-SnipeitHttpRequest.ps1, and
\* Save-SnipeitApiFile.ps1.
\*
\* Verifies:
\*   1. Scope isolation across (Origin, BasePath, CredentialFingerprint): same-origin
\*      distinct tokens (E1 vs E2) and same-origin distinct base paths (E1 vs E3) never
\*      share a pooled WebRequestSession.
\*   2. Pool capacity bound (MaxPool = 2 abstracting real limit 16) with clean Clear().
\*   3. Zero header or Set-Cookie leakage across sequential requests (including after
\*      HTTP failures) via Clear-SnipeitWebSessionState in finally + Headers.Clear() on checkout.
\*   4. Liveness under WF_vars: every checked-out or failed request cleans up and returns to idle.

E1 == [origin |-> "H1", basePath |-> "/a", key |-> "K1"]
E2 == [origin |-> "H1", basePath |-> "/a", key |-> "K2"]
E3 == [origin |-> "H1", basePath |-> "/b", key |-> "K1"]
NoEp == [origin |-> "NONE", basePath |-> "NONE", key |-> "NONE"]

Endpoints == {E1, E2, E3}
OptEndpoints == Endpoints \cup {NoEp}
MaxPool == 2

Phases == {"idle", "checked_out", "in_flight", "response_ok", "response_err"}
NoWire == [ep |-> NoEp, sentCookies |-> FALSE, sentDirtyHeaders |-> FALSE, ownerMatch |-> TRUE]

VARIABLES
    pool,       \* [Endpoints -> [present, headersDirty, liveCookies, owner]]
    reqPhase,   \* current request lifecycle on this thread
    reqEp,      \* active endpoint being called
    lastWire    \* observable wire properties of most recent HTTP dispatch

vars == <<pool, reqPhase, reqEp, lastWire>>

EmptySlot == [present |-> FALSE, headersDirty |-> FALSE, liveCookies |-> FALSE, owner |-> NoEp]

PoolPresentSet == {ep \in Endpoints : pool[ep].present}
PoolSize == Cardinality(PoolPresentSet)

TypeOK ==
    /\ pool \in [Endpoints -> [present : BOOLEAN, headersDirty : BOOLEAN, liveCookies : BOOLEAN, owner : OptEndpoints]]
    /\ reqPhase \in Phases
    /\ reqEp \in OptEndpoints
    /\ lastWire \in [ep : OptEndpoints, sentCookies : BOOLEAN, sentDirtyHeaders : BOOLEAN, ownerMatch : BOOLEAN]

Init ==
    /\ pool = [ep \in Endpoints |-> EmptySlot]
    /\ reqPhase = "idle"
    /\ reqEp = NoEp
    /\ lastWire = NoWire

\* Get-SnipeitWebSession.ps1:22-70
\* Looks up pool[ep] by Origin|BasePath|Sha256(Token). If missing and Count >= MaxPool,
\* clears the thread-local dictionary first. Always calls $webSession.Headers.Clear().
Checkout(ep) ==
    /\ reqPhase = "idle"
    /\ ep \in Endpoints
    /\ IF pool[ep].present
       THEN pool' = [pool EXCEPT ![ep].headersDirty = FALSE]
       ELSE LET cleared == IF PoolSize >= MaxPool
                           THEN [e \in Endpoints |-> EmptySlot]
                           ELSE pool
            IN pool' = [cleared EXCEPT ![ep] = [
                   present |-> TRUE,
                   headersDirty |-> FALSE,
                   liveCookies |-> FALSE,
                   owner |-> ep
               ]]
    /\ reqPhase' = "checked_out"
    /\ reqEp' = ep
    /\ lastWire' = lastWire

\* Invoke-RestMethod / Invoke-WebRequest dispatches with the checked-out WebSession.
Dispatch ==
    /\ reqPhase = "checked_out"
    /\ reqEp \in Endpoints
    /\ pool[reqEp].present
    /\ lastWire' = [
           ep |-> reqEp,
           sentCookies |-> pool[reqEp].liveCookies,
           sentDirtyHeaders |-> pool[reqEp].headersDirty,
           ownerMatch |-> (pool[reqEp].owner = reqEp)
       ]
    /\ reqPhase' = "in_flight"
    /\ UNCHANGED <<pool, reqEp>>

\* Server response (success or HTTP error) may inject Set-Cookie or mutate session headers.
ReceiveOutcome(ok, setsCookie, setsHeader) ==
    /\ reqPhase = "in_flight"
    /\ reqEp \in Endpoints
    /\ pool' = [pool EXCEPT
           ![reqEp].liveCookies = (@ \/ setsCookie),
           ![reqEp].headersDirty = (@ \/ setsHeader)
       ]
    /\ reqPhase' = IF ok THEN "response_ok" ELSE "response_err"
    /\ UNCHANGED <<reqEp, lastWire>>

\* Clear-SnipeitWebSessionState.ps1:14-30 invoked in finally block of both
\* Invoke-SnipeitHttpRequest.ps1:331 and Save-SnipeitApiFile.ps1:338.
FinallyClear ==
    /\ reqPhase \in {"response_ok", "response_err"}
    /\ reqEp \in Endpoints
    /\ pool' = [pool EXCEPT
           ![reqEp].headersDirty = FALSE,
           ![reqEp].liveCookies = FALSE
       ]
    /\ reqPhase' = "idle"
    /\ reqEp' = NoEp
    /\ UNCHANGED lastWire

Next ==
    \/ \E ep \in Endpoints : Checkout(ep)
    \/ Dispatch
    \/ \E ok \in BOOLEAN, c \in BOOLEAN, h \in BOOLEAN : ReceiveOutcome(ok, c, h)
    \/ FinallyClear

Fairness ==
    /\ WF_vars(Dispatch)
    /\ WF_vars(\E ok \in BOOLEAN, c \in BOOLEAN, h \in BOOLEAN : ReceiveOutcome(ok, c, h))
    /\ WF_vars(FinallyClear)

Spec == Init /\ [][Next]_vars /\ Fairness

\* ---- Safety Invariants ----

PoolCapacityBounded ==
    PoolSize <= MaxPool

NoCrossScopeSessionReuse ==
    lastWire.ep # NoEp => lastWire.ownerMatch

NoLeakedCookiesOrHeadersOnDispatch ==
    lastWire.ep # NoEp => (~lastWire.sentCookies /\ ~lastWire.sentDirtyHeaders)

CleanPoolWhenIdle ==
    reqPhase = "idle" =>
        \A ep \in Endpoints :
            pool[ep].present => (~pool[ep].liveCookies /\ ~pool[ep].headersDirty /\ pool[ep].owner = ep)

NoDeadlock == ENABLED Next

\* ---- Temporal Liveness Properties ----

RequestTerminatesAndCleansUp ==
    (reqPhase # "idle") ~> (reqPhase = "idle")

=============================================================================
