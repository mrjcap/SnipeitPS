---------------------- MODULE SnipeitSessionIsolation ----------------------
EXTENDS Sequences, Naturals

\* Formal model of multi-tenant session pinning, legacy overrides, and
\* origin-guarded HTTP dispatch in SnipeitPS.
\*
\* Design improvements (Lamport review revisions):
\*   1. Origins and Keys are separate sorts so same-origin multi-token tenants
\*      (H1/K1 and H1/K2, matching snipeit-verify) and cross-origin tenants
\*      (H2/K3) are both exhaustively checked.
\*   2. Sticky boolean history latches are replaced by an observable bounded
\*      wire log `sent` (sequence of [origin, key] records per operation).
\*   3. All three start actions (single, paginate, prepinned) uniformly pin
\*      under a single lock and uniformly transition to "aborted" when
\*      EndpointAllowed is false.
\*   4. OpReset replaces the artificial stuttering self-loop OpFinish so
\*      back-to-back operations are verified without masking deadlocks.
\*   5. SPECIFICATION Spec with weak fairness (WF_vars) verifies temporal
\*      liveness properties OpTerminates and RecoveryToIdle.
\*
\* Code correspondence (target revision on feat/lamport-verification-revisions):
\*   - ConnectSwitch:            SnipeitPS/Public/Connect-SnipeitPS.ps1:171-189
\*   - EnterLegacyBoth:          Direct legacyUrl/legacyApiKey dict state (wrappers removed; Connect-SnipeitPS clears)
\*   - EnterLegacyUrlOnly:       Direct legacyUrl-only dict state (wrapper removed)
\*   - ExitLegacy:               Direct legacyUrl/legacyApiKey clear (Connect-SnipeitPS clears on switch)
\*   - EndpointAllowed/Eff*:     SnipeitPS/Private/Resolve-SnipeitSessionEndpoint.ps1:66-155
\*   - PinSession:               SnipeitPS/Private/Resolve-SnipeitPinnedSession.ps1:45-145
\*   - SingleStart/PaginateStart: SnipeitPS/Private/Invoke-SnipeitMethod.ps1:108-120
\*   - PrePinnedStart:           SnipeitPS/Public/Sync-SnipeitAsset.ps1:94
\*   - Dispatch actions:         SnipeitPS/Private/Invoke-SnipeitHttpRequest.ps1:14-105

Origins == {"H1", "H2"}
Keys    == {"K1", "K2", "K3"}
OptOrigins == Origins \cup {"NONE"}
OptKeys    == Keys \cup {"NONE"}

\* Three tenants across two origins:
\*   (H1, K1) and (H1, K2) share origin H1 with distinct bearer tokens.
\*   (H2, K3) resides on distinct origin H2 with its own bearer token.
Tenants == {
    [origin |-> "H1", key |-> "K1"],
    [origin |-> "H1", key |-> "K2"],
    [origin |-> "H2", key |-> "K3"]
}

VARIABLES
    sessOrigin,     \* $script:SnipeitPSSession['url'] origin
    sessKey,        \* $script:SnipeitPSSession['apiKey'] token
    legOrigin,      \* $script:SnipeitPSSession['legacyUrl'] origin or "NONE"
    legKey,         \* $script:SnipeitPSSession['legacyApiKey'] token or "NONE"
    opKind,         \* "none" | "single" | "paginate" | "prepinned"
    opPhase,        \* "idle" | "pinned" | "step1" | "done" | "aborted"
    opOrigin,       \* URI origin built in BEGIN ($apiUri)
    opIntentKey,    \* Effective bearer key active when the operation started
    pinOrigin,      \* Pinned [SnipeitSession].Url origin
    pinKey,         \* Pinned [SnipeitSession].ApiKey token
    sent            \* Wire HTTP sends for current operation: seq of [origin |-> o, key |-> k]

vars == <<
    sessOrigin, sessKey, legOrigin, legKey,
    opKind, opPhase, opOrigin, opIntentKey,
    pinOrigin, pinKey, sent
>>

\* Exact mirror of Resolve-SnipeitSessionEndpoint.ps1 lines 85-155 (-RequireCredentials).
HasLegOrigin == legOrigin # "NONE"
HasLegKey    == legKey # "NONE"
EffOrigin    == IF HasLegOrigin THEN legOrigin ELSE sessOrigin
MatchesBase  == HasLegOrigin /\ (legOrigin = sessOrigin)

\* Cross-host/basePath URL-only legacy override throws InvalidOperationException.
EndpointAllowed ==
    HasLegKey \/ (~HasLegOrigin) \/ MatchesBase

EffKey ==
    IF HasLegKey THEN legKey ELSE sessKey

Init ==
    /\ sessOrigin = "H1"
    /\ sessKey = "K1"
    /\ legOrigin = "NONE"
    /\ legKey = "NONE"
    /\ opKind = "none"
    /\ opPhase = "idle"
    /\ opOrigin = "NONE"
    /\ opIntentKey = "NONE"
    /\ pinOrigin = "NONE"
    /\ pinKey = "NONE"
    /\ sent = <<>>

\* Connect-SnipeitPS.ps1:171-189 — atomically swaps (url, apiKey) and clears legacy overrides.
ConnectSwitch(t) ==
    /\ t \in Tenants
    /\ (t.origin # sessOrigin \/ t.key # sessKey \/ legOrigin # "NONE" \/ legKey # "NONE")
    /\ sessOrigin' = t.origin
    /\ sessKey' = t.key
    /\ legOrigin' = "NONE"
    /\ legKey' = "NONE"
    /\ UNCHANGED <<opKind, opPhase, opOrigin, opIntentKey, pinOrigin, pinKey, sent>>

\* Legacy override state transition (direct dict state; wrappers removed).
EnterLegacyBoth(t) ==
    /\ t \in Tenants
    /\ (legOrigin # t.origin \/ legKey # t.key)
    /\ legOrigin' = t.origin
    /\ legKey' = t.key
    /\ UNCHANGED <<sessOrigin, sessKey, opKind, opPhase, opOrigin, opIntentKey, pinOrigin, pinKey, sent>>

\* Legacy URL-only override state transition (direct dict state; wrapper removed).
EnterLegacyUrlOnly(o) ==
    /\ o \in Origins
    /\ legKey = "NONE"
    /\ legOrigin # o
    /\ legOrigin' = o
    /\ UNCHANGED <<sessOrigin, sessKey, legKey, opKind, opPhase, opOrigin, opIntentKey, pinOrigin, pinKey, sent>>

\* Legacy override clear transition (direct dict state / Connect-SnipeitPS switch).
ExitLegacy ==
    /\ (legOrigin # "NONE" \/ legKey # "NONE")
    /\ legOrigin' = "NONE"
    /\ legKey' = "NONE"
    /\ UNCHANGED <<sessOrigin, sessKey, opKind, opPhase, opOrigin, opIntentKey, pinOrigin, pinKey, sent>>

\* Uniform single-lock start helper for single, paginate, and prepinned operations.
StartPinnedOp(kind) ==
    /\ opPhase = "idle"
    /\ IF EndpointAllowed
       THEN /\ opKind' = kind
            /\ opPhase' = "pinned"
            /\ opOrigin' = EffOrigin
            /\ opIntentKey' = EffKey
            /\ pinOrigin' = EffOrigin
            /\ pinKey' = EffKey
            /\ sent' = <<>>
       ELSE /\ opKind' = "none"
            /\ opPhase' = "aborted"
            /\ UNCHANGED <<opOrigin, opIntentKey, pinOrigin, pinKey, sent>>
    /\ UNCHANGED <<sessOrigin, sessKey, legOrigin, legKey>>

\* --- Operation 1: Single-step Invoke-SnipeitMethod (non-paginated, single-lock pinned) ---
SingleStart ==
    StartPinnedOp("single")

SingleDispatch ==
    /\ opKind = "single"
    /\ opPhase = "pinned"
    /\ IF opOrigin = pinOrigin
       THEN /\ opPhase' = "done"
            /\ sent' = Append(sent, [origin |-> opOrigin, key |-> pinKey])
       ELSE /\ opPhase' = "aborted"
            /\ UNCHANGED sent
    /\ UNCHANGED <<sessOrigin, sessKey, legOrigin, legKey, opKind, opOrigin, opIntentKey, pinOrigin, pinKey>>

\* --- Operation 2: Paginated Invoke-SnipeitMethod -Paginate (single-lock pinned) ---
PaginateStart ==
    StartPinnedOp("paginate")

PaginateDispatchPage1 ==
    /\ opKind = "paginate"
    /\ opPhase = "pinned"
    /\ IF opOrigin = pinOrigin
       THEN /\ opPhase' = "step1"
            /\ sent' = Append(sent, [origin |-> opOrigin, key |-> pinKey])
       ELSE /\ opPhase' = "aborted"
            /\ UNCHANGED sent
    /\ UNCHANGED <<sessOrigin, sessKey, legOrigin, legKey, opKind, opOrigin, opIntentKey, pinOrigin, pinKey>>

PaginateDispatchPage2 ==
    /\ opKind = "paginate"
    /\ opPhase = "step1"
    /\ IF opOrigin = pinOrigin
       THEN /\ opPhase' = "done"
            /\ sent' = Append(sent, [origin |-> opOrigin, key |-> pinKey])
       ELSE /\ opPhase' = "aborted"
            /\ UNCHANGED sent
    /\ UNCHANGED <<sessOrigin, sessKey, legOrigin, legKey, opKind, opOrigin, opIntentKey, pinOrigin, pinKey>>

\* --- Operation 3: Pre-pinned multi-step cmdlet (e.g. Sync-SnipeitAsset.ps1:94) ---
PrePinnedStart ==
    StartPinnedOp("prepinned")

PrePinnedStep1 ==
    /\ opKind = "prepinned"
    /\ opPhase = "pinned"
    /\ IF opOrigin = pinOrigin
       THEN /\ opPhase' = "step1"
            /\ sent' = Append(sent, [origin |-> opOrigin, key |-> pinKey])
       ELSE /\ opPhase' = "aborted"
            /\ UNCHANGED sent
    /\ UNCHANGED <<sessOrigin, sessKey, legOrigin, legKey, opKind, opOrigin, opIntentKey, pinOrigin, pinKey>>

PrePinnedStep2 ==
    /\ opKind = "prepinned"
    /\ opPhase = "step1"
    /\ IF opOrigin = pinOrigin
       THEN /\ opPhase' = "done"
            /\ sent' = Append(sent, [origin |-> opOrigin, key |-> pinKey])
       ELSE /\ opPhase' = "aborted"
            /\ UNCHANGED sent
    /\ UNCHANGED <<sessOrigin, sessKey, legOrigin, legKey, opKind, opOrigin, opIntentKey, pinOrigin, pinKey>>

\* Clean transition back to idle after completion or guarded abort (enables back-to-back calls).
OpReset ==
    /\ opPhase \in {"done", "aborted"}
    /\ opKind' = "none"
    /\ opPhase' = "idle"
    /\ opOrigin' = "NONE"
    /\ opIntentKey' = "NONE"
    /\ pinOrigin' = "NONE"
    /\ pinKey' = "NONE"
    /\ sent' = <<>>
    /\ UNCHANGED <<sessOrigin, sessKey, legOrigin, legKey>>

Next ==
    \/ \E t \in Tenants : ConnectSwitch(t)
    \/ \E t \in Tenants : EnterLegacyBoth(t)
    \/ \E o \in Origins : EnterLegacyUrlOnly(o)
    \/ ExitLegacy
    \/ SingleStart
    \/ SingleDispatch
    \/ PaginateStart
    \/ PaginateDispatchPage1
    \/ PaginateDispatchPage2
    \/ PrePinnedStart
    \/ PrePinnedStep1
    \/ PrePinnedStep2
    \/ OpReset

Fairness ==
    /\ WF_vars(SingleDispatch)
    /\ WF_vars(PaginateDispatchPage1)
    /\ WF_vars(PaginateDispatchPage2)
    /\ WF_vars(PrePinnedStep1)
    /\ WF_vars(PrePinnedStep2)
    /\ WF_vars(OpReset)

Spec == Init /\ [][Next]_vars /\ Fairness

\* --- Safety Invariants ---

WireRecs == [origin : Origins, key : Keys]

TypeOK ==
    /\ sessOrigin \in Origins
    /\ sessKey \in Keys
    /\ [origin |-> sessOrigin, key |-> sessKey] \in Tenants
    /\ legOrigin \in OptOrigins
    /\ legKey \in OptKeys
    /\ opKind \in {"none", "single", "paginate", "prepinned"}
    /\ opPhase \in {"idle", "pinned", "step1", "done", "aborted"}
    /\ opOrigin \in OptOrigins
    /\ opIntentKey \in OptKeys
    /\ pinOrigin \in OptOrigins
    /\ pinKey \in OptKeys
    /\ Len(sent) \in 0..2
    /\ \A i \in 1..Len(sent) : sent[i] \in WireRecs

\* Security invariant 1: No HTTP send ever pairs one tenant's bearer token with another origin.
NoCrossTenantTokenLeak ==
    \A i \in 1..Len(sent) : [origin |-> sent[i].origin, key |-> sent[i].key] \in Tenants

\* Security invariant 2: Every HTTP send (including on shared origin H1) uses the exact
\* (origin, key) pair active when the operation started (prevents same-origin token swap).
DispatchMatchesStartTenant ==
    \A i \in 1..Len(sent) : sent[i].origin = opOrigin /\ sent[i].key = opIntentKey

\* Multi-step consistency invariant: Step/page 1 and step/page 2 hit the exact same (origin, key).
PinnedStepsSameTenant ==
    (Len(sent) = 2) => (sent[1] = sent[2])

\* BEGIN-block atomicity invariant: Once pinned, URI origin and intent key match pinned session.
PinnedUriMatchesPinnedSession ==
    (opPhase = "pinned") => (opOrigin = pinOrigin /\ opIntentKey = pinKey)

\* --- Temporal Liveness Properties ---

\* Every pinned operation eventually completes (cannot be starved by ConnectSwitch or legacy overrides).
PinnedOpTerminates ==
    []((opPhase \in {"pinned", "step1"}) => <>(opPhase = "done"))

\* Every completed or guarded-abort operation recovers cleanly to idle.
RecoveryToIdle ==
    []((opPhase \in {"done", "aborted"}) => <>(opPhase = "idle"))

=============================================================================
