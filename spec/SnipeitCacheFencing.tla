---------------------- MODULE SnipeitCacheFencing ----------------------
EXTENDS Naturals

\* Formal model of SnipeitCache concurrent generation fencing and
\* tenant-scoped completer caching in SnipeitPS.
\*
\* Code correspondence:
\*   - SnipeitCache::GetOrAdd:      SnipeitPS/Classes/SnipeitCache.ps1:110-197
\*   - SnipeitCache::Remove:        SnipeitPS/Classes/SnipeitCache.ps1:199-208
\*   - SnipeitCache::Clear:         SnipeitPS/Classes/SnipeitCache.ps1:210-221
\*   - SnipeitCompleterHelper:      SnipeitPS/Classes/SnipeitCompleters.ps1:276-320
\*   - Connect-SnipeitPS Clear:     SnipeitPS/Public/Connect-SnipeitPS.ps1:171-191

\* Two tenants sharing the SAME origin with distinct bearer tokens (keyed by
\* "<urlScope>|<sha256(token)>|<entityKey>"), plus two concurrent completer workers.
Tenants  == {"T1", "T2"}
Workers  == {1, 2}
Versions == {1, 2}
MaxGen   == 1

NoVal    == [src |-> "NONE", ver |-> 0]
CacheVal == [src : Tenants, ver : Versions]
OptVal   == CacheVal \cup {NoVal}
OptTen   == Tenants \cup {"NONE"}

VARIABLES
    sessTenant,       \* Active global session tenant
    srvVer,           \* Server-side data version per tenant (1 -> 2 mutation)
    gen,              \* [SnipeitCache]::Generation (monotonic fence counter)
    store,            \* [SnipeitCache]::Store keyed by tenant scope
    clearedAfterV2,   \* TRUE for tenant t once Clear/Remove ran after srvVer[t] = 2
    wPhase,           \* Per-worker phase: "idle" | "pinned" | "fetched" | "done"
    wTenant,          \* Per-worker pinned tenant from Resolve-SnipeitPinnedSession
    wStartGen,        \* Per-worker $startGeneration captured in Lock 1
    wFetched          \* Per-worker value returned by unlocked $factory HTTP fetch

vars == <<
    sessTenant, srvVer, gen, store, clearedAfterV2,
    wPhase, wTenant, wStartGen, wFetched
>>

Init ==
    /\ sessTenant = "T1"
    /\ srvVer = [t \in Tenants |-> 1]
    /\ gen = 0
    /\ store = [t \in Tenants |-> NoVal]
    /\ clearedAfterV2 = [t \in Tenants |-> FALSE]
    /\ wPhase = [w \in Workers |-> "idle"]
    /\ wTenant = [w \in Workers |-> "NONE"]
    /\ wStartGen = [w \in Workers |-> 0]
    /\ wFetched = [w \in Workers |-> NoVal]

\* Authoritative server inventory for tenant t mutates from v1 to v2.
ServerMutate(t) ==
    /\ t \in Tenants
    /\ srvVer[t] = 1
    /\ srvVer' = [srvVer EXCEPT ![t] = 2]
    /\ UNCHANGED <<sessTenant, gen, store, clearedAfterV2, wPhase, wTenant, wStartGen, wFetched>>

\* Connect-SnipeitPS swaps global session and calls [SnipeitCache]::Clear().
ConnectSwitchAndClear(t) ==
    /\ t \in Tenants
    /\ t # sessTenant
    /\ gen < MaxGen
    /\ sessTenant' = t
    /\ gen' = gen + 1
    /\ store' = [x \in Tenants |-> NoVal]
    /\ clearedAfterV2' = [x \in Tenants |-> clearedAfterV2[x] \/ (srvVer[x] = 2)]
    /\ UNCHANGED <<srvVer, wPhase, wTenant, wStartGen, wFetched>>

\* Clear-SnipeitCache -> [SnipeitCache]::Clear() bumps Generation and empties Store.
ClearCache ==
    /\ gen < MaxGen
    /\ (\E t \in Tenants : store[t] # NoVal \/ srvVer[t] = 2)
    /\ gen' = gen + 1
    /\ store' = [x \in Tenants |-> NoVal]
    /\ clearedAfterV2' = [x \in Tenants |-> clearedAfterV2[x] \/ (srvVer[x] = 2)]
    /\ UNCHANGED <<sessTenant, srvVer, wPhase, wTenant, wStartGen, wFetched>>

\* [SnipeitCache]::Remove(t) bumps Generation and removes key t.
RemoveKey(t) ==
    /\ t \in Tenants
    /\ gen < MaxGen
    /\ store[t] # NoVal
    /\ gen' = gen + 1
    /\ store' = [store EXCEPT ![t] = NoVal]
    /\ clearedAfterV2' = [clearedAfterV2 EXCEPT ![t] = clearedAfterV2[t] \/ (srvVer[t] = 2)]
    /\ UNCHANGED <<sessTenant, srvVer, wPhase, wTenant, wStartGen, wFetched>>

\* SnipeitCompleterHelper::Complete pins tenant (global or explicit -Session) + GetOrAdd Lock 1.
WorkerStart(w, t) ==
    /\ w \in Workers
    /\ t \in Tenants
    /\ wPhase[w] = "idle"
    /\ IF store[t] # NoVal
       THEN /\ wPhase' = [wPhase EXCEPT ![w] = "done"]
            /\ wTenant' = [wTenant EXCEPT ![w] = t]
            /\ wStartGen' = [wStartGen EXCEPT ![w] = gen]
            /\ wFetched' = [wFetched EXCEPT ![w] = store[t]]
       ELSE /\ wPhase' = [wPhase EXCEPT ![w] = "pinned"]
            /\ wTenant' = [wTenant EXCEPT ![w] = t]
            /\ wStartGen' = [wStartGen EXCEPT ![w] = gen]
            /\ wFetched' = [wFetched EXCEPT ![w] = NoVal]
    /\ UNCHANGED <<sessTenant, srvVer, gen, store, clearedAfterV2>>

\* Unlocked $factory execution fetches from pinned tenant wTenant[w].
WorkerFetch(w) ==
    /\ w \in Workers
    /\ wPhase[w] = "pinned"
    /\ wPhase' = [wPhase EXCEPT ![w] = "fetched"]
    /\ wFetched' = [wFetched EXCEPT ![w] = [src |-> wTenant[w], ver |-> srvVer[wTenant[w]]]]
    /\ UNCHANGED <<sessTenant, srvVer, gen, store, clearedAfterV2, wTenant, wStartGen>>

\* GetOrAdd Lock 2 (SnipeitCache.ps1:143-196): generation fence + live-winner preservation.
WorkerCommit(w) ==
    /\ w \in Workers
    /\ wPhase[w] = "fetched"
    /\ LET t == wTenant[w] IN
       /\ IF gen = wStartGen[w] /\ store[t] = NoVal
          THEN store' = [store EXCEPT ![t] = wFetched[w]]
          ELSE UNCHANGED store
       /\ wPhase' = [wPhase EXCEPT ![w] = "done"]
    /\ UNCHANGED <<sessTenant, srvVer, gen, clearedAfterV2, wTenant, wStartGen, wFetched>>

\* Completed worker resets to idle so back-to-back completions are checked.
WorkerReset(w) ==
    /\ w \in Workers
    /\ wPhase[w] = "done"
    /\ wPhase' = [wPhase EXCEPT ![w] = "idle"]
    /\ wTenant' = [wTenant EXCEPT ![w] = "NONE"]
    /\ wStartGen' = [wStartGen EXCEPT ![w] = 0]
    /\ wFetched' = [wFetched EXCEPT ![w] = NoVal]
    /\ UNCHANGED <<sessTenant, srvVer, gen, store, clearedAfterV2>>

Next ==
    \/ \E t \in Tenants : ServerMutate(t)
    \/ \E t \in Tenants : ConnectSwitchAndClear(t)
    \/ ClearCache
    \/ \E t \in Tenants : RemoveKey(t)
    \/ \E w \in Workers, t \in Tenants : WorkerStart(w, t)
    \/ \E w \in Workers : WorkerFetch(w)
    \/ \E w \in Workers : WorkerCommit(w)
    \/ \E w \in Workers : WorkerReset(w)

Fairness ==
    /\ \A w \in Workers : WF_vars(WorkerFetch(w))
    /\ \A w \in Workers : WF_vars(WorkerCommit(w))
    /\ \A w \in Workers : WF_vars(WorkerReset(w))

Spec == Init /\ [][Next]_vars /\ Fairness

\* --- Safety Invariants ---

TypeOK ==
    /\ sessTenant \in Tenants
    /\ srvVer \in [Tenants -> Versions]
    /\ gen \in 0..MaxGen
    /\ store \in [Tenants -> OptVal]
    /\ clearedAfterV2 \in [Tenants -> BOOLEAN]
    /\ wPhase \in [Workers -> {"idle", "pinned", "fetched", "done"}]
    /\ wTenant \in [Workers -> OptTen]
    /\ wStartGen \in [Workers -> 0..MaxGen]
    /\ wFetched \in [Workers -> OptVal]

\* Cache slot for tenant t can never hold data fetched from another tenant.
NoCrossTenantCacheBleed ==
    \A t \in Tenants : store[t] # NoVal => store[t].src = t

\* Once Clear/Remove ran after tenant t mutated to v2, stale v1 can never poison store[t].
NoStalePostClearPoisoning ==
    \A t \in Tenants : (clearedAfterV2[t] /\ store[t] # NoVal) => store[t].ver = 2

\* Completed worker returning a fetched or cached value always receives data from its pinned tenant.
WorkerResultMatchesPinnedTenant ==
    \A w \in Workers : (wPhase[w] \in {"fetched", "done"}) => (wFetched[w] # NoVal /\ wFetched[w].src = wTenant[w])

\* --- Temporal Liveness Properties ---

WorkersComplete ==
    \A w \in Workers : []((wPhase[w] \in {"pinned", "fetched"}) => <>(wPhase[w] = "done"))

WorkersRecoverToIdle ==
    \A w \in Workers : []((wPhase[w] = "done") => <>(wPhase[w] = "idle"))

=============================================================================
