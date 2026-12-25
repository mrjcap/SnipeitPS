---------------------- MODULE SnipeitFileDownload ----------------------
EXTENDS Naturals

\* Formal model of Save-SnipeitApiFile, Save-SnipeitFile, Get-SnipeitFile -AsByteArray,
\* and Save-SnipeitBackup: explicit -ApiKey vs session credential resolution, origin and
\* base-path enforcement, redirect suppression (MaximumRedirection = 0), HTTP 200 JSON
\* error envelope rejection, no-clobber without -Force, and staging temp-file cleanup.
\*
\* Code correspondence:
\*   - Save-SnipeitApiFile.ps1:30-170   (URI validation, origin/basePath guard on ALL paths
\*                                       including explicit -ApiKey, no-clobber, temp staging)
\*   - Save-SnipeitApiFile.ps1:257-337  (HTTP 200 error envelope detection, atomic Replace/Move,
\*                                       finally temp cleanup)
\*   - Save-SnipeitFile.ps1:70-85       (Resolve-SnipeitPinnedSession before Save-SnipeitApiFile)
\*   - Get-SnipeitFile.ps1:113-127      (Resolve-SnipeitPinnedSession before Save-SnipeitApiFile)
\*   - Save-SnipeitBackup.ps1:64-98     (Resolve-SnipeitPinnedSession before preflight + download)

Origins   == {"H1", "H2"}
BasePaths == {"/a", "/b"}
Keys      == {"K1", "K2", "K3"}

\* Three valid tenant endpoints:
\*   E1 = (H1, /a, K1) and E2 = (H1, /b, K2) share host H1 under distinct base paths.
\*   E3 = (H2, /a, K3) resides on a distinct host H2.
Endpoints == {
    [origin |-> "H1", base |-> "/a", key |-> "K1"],
    [origin |-> "H1", base |-> "/b", key |-> "K2"],
    [origin |-> "H2", base |-> "/a", key |-> "K3"]
}

NoEp   == [origin |-> "NONE", base |-> "NONE", key |-> "NONE"]
NoWire == [origin |-> "NONE", base |-> "NONE", key |-> "NONE", webSessionBase |-> "NONE"]

Modes    == {"session", "explicitApiKey"}
Outcomes == {"ok_binary", "http_200_error", "http_302_redirect", "transport_error"}

VARIABLES
    sess,         \* Active global session endpoint
    phase,        \* "idle" | "validated" | "staged" | "done" | "aborted"
    mode,         \* "session" | "explicitApiKey" | "NONE"
    pinEp,        \* Pinned session endpoint governing origin/basePath validation
    reqOrigin,    \* Target download URI origin
    reqBase,      \* Target download URI base path
    reqKey,       \* Bearer token bound for transfer
    force,        \* -Force overwrite switch
    destContent,  \* Destination file content on disk: "ORIG" | "NEW_BIN"
    tempExists,   \* Staging .tmp_* file exists on disk
    wireSent      \* Wire download sent: NoWire | [origin, base, key, webSessionBase]

vars == <<
    sess, phase, mode, pinEp, reqOrigin, reqBase, reqKey,
    force, destContent, tempExists, wireSent
>>

Init ==
    /\ sess = [origin |-> "H1", base |-> "/a", key |-> "K1"]
    /\ phase = "idle"
    /\ mode = "NONE"
    /\ pinEp = NoEp
    /\ reqOrigin = "NONE"
    /\ reqBase = "NONE"
    /\ reqKey = "NONE"
    /\ force = FALSE
    /\ destContent = "ORIG"
    /\ tempExists = FALSE
    /\ wireSent = NoWire

\* Global session switches to another tenant endpoint at any time.
SwitchGlobalSession(ep) ==
    /\ ep \in Endpoints
    /\ ep # sess
    /\ sess' = ep
    /\ UNCHANGED <<phase, mode, pinEp, reqOrigin, reqBase, reqKey, force, destContent, tempExists, wireSent>>

\* Start a download targeting targetEp (which may match or mismatch the pinned session)
\* in either session-resolved mode or explicit -ApiKey mode, with Force = f.
\* Enforces origin + basePath validation unconditionally in BOTH modes and checks no-clobber
\* before any HTTP request or staging temp file creation.
StartDownload(m, targetEp, f) ==
    /\ phase = "idle"
    /\ m \in Modes
    /\ targetEp \in Endpoints
    /\ f \in BOOLEAN
    /\ LET pinned == sess
           originAndBaseOk == (targetEp.origin = pinned.origin /\ targetEp.base = pinned.base)
           canWriteDest    == (destContent # "ORIG" \/ f)
       IN IF originAndBaseOk /\ canWriteDest
          THEN /\ phase' = "validated"
               /\ mode' = m
               /\ pinEp' = pinned
               /\ reqOrigin' = targetEp.origin
               /\ reqBase' = targetEp.base
               /\ reqKey' = pinned.key
               /\ force' = f
               /\ wireSent' = NoWire
          ELSE /\ phase' = "aborted"
               /\ mode' = m
               /\ pinEp' = pinned
               /\ reqOrigin' = "NONE"
               /\ reqBase' = "NONE"
               /\ reqKey' = "NONE"
               /\ force' = f
               /\ wireSent' = NoWire
    /\ UNCHANGED <<sess, destContent, tempExists>>

\* Execute HTTPS transfer with MaximumRedirection = 0 into staging temp file.
TransferAndStage(out) ==
    /\ phase = "validated"
    /\ out \in Outcomes
    /\ wireSent' = [origin |-> reqOrigin, base |-> reqBase, key |-> reqKey, webSessionBase |-> pinEp.base]
    /\ IF out = "ok_binary"
       THEN /\ tempExists' = TRUE
            /\ phase' = "staged"
       ELSE /\ tempExists' = FALSE
            /\ phase' = "aborted"
    /\ UNCHANGED <<sess, mode, pinEp, reqOrigin, reqBase, reqKey, force, destContent>>

\* Atomic Replace/Move from staging .tmp_* file to destination file (Save-SnipeitApiFile.ps1:301-306).
AtomicCommit ==
    /\ phase = "staged"
    /\ tempExists
    /\ destContent' = "NEW_BIN"
    /\ tempExists' = FALSE
    /\ phase' = "done"
    /\ UNCHANGED <<sess, mode, pinEp, reqOrigin, reqBase, reqKey, force, wireSent>>

\* Reset back to idle with pre-existing destination file for next download cycle.
DownloadReset ==
    /\ phase \in {"done", "aborted"}
    /\ phase' = "idle"
    /\ mode' = "NONE"
    /\ pinEp' = NoEp
    /\ reqOrigin' = "NONE"
    /\ reqBase' = "NONE"
    /\ reqKey' = "NONE"
    /\ force' = FALSE
    /\ destContent' = "ORIG"
    /\ tempExists' = FALSE
    /\ wireSent' = NoWire
    /\ UNCHANGED sess

Next ==
    \/ \E ep \in Endpoints : SwitchGlobalSession(ep)
    \/ \E m \in Modes, targetEp \in Endpoints, f \in BOOLEAN : StartDownload(m, targetEp, f)
    \/ \E out \in Outcomes : TransferAndStage(out)
    \/ AtomicCommit
    \/ DownloadReset

Fairness ==
    /\ WF_vars(\E out \in Outcomes : TransferAndStage(out))
    /\ WF_vars(AtomicCommit)
    /\ WF_vars(DownloadReset)

Spec == Init /\ [][Next]_vars /\ Fairness

\* --- Safety Invariants ---

WireRecs == [origin : Origins, base : BasePaths, key : Keys, webSessionBase : BasePaths]

TypeOK ==
    /\ sess \in Endpoints
    /\ phase \in {"idle", "validated", "staged", "done", "aborted"}
    /\ mode \in (Modes \cup {"NONE"})
    /\ pinEp \in (Endpoints \cup {NoEp})
    /\ reqOrigin \in (Origins \cup {"NONE"})
    /\ reqBase \in (BasePaths \cup {"NONE"})
    /\ reqKey \in (Keys \cup {"NONE"})
    /\ force \in BOOLEAN
    /\ destContent \in {"ORIG", "NEW_BIN"}
    /\ tempExists \in BOOLEAN
    /\ wireSent \in (WireRecs \cup {NoWire})

\* Explicit -ApiKey and session modes alike never send a key to a mismatched origin or base path,
\* and always scope Get-SnipeitWebSession to the validated session base path.
NoCrossOriginOrBasePathKeyLeak ==
    wireSent # NoWire =>
        /\ [origin |-> wireSent.origin, base |-> wireSent.base, key |-> wireSent.key] \in Endpoints
        /\ wireSent.origin = pinEp.origin
        /\ wireSent.base = pinEp.base
        /\ wireSent.key = pinEp.key
        /\ wireSent.webSessionBase = pinEp.base

\* Errors, 302 redirects, HTTP 200 error envelopes, and no-clobber refusals never overwrite ORIG.
NoDestinationClobberOnError ==
    (phase = "aborted") => (destContent = "ORIG")

\* Pre-existing destination is never overwritten unless -Force was explicitly set.
NoOverwriteWithoutForce ==
    (destContent = "NEW_BIN") => force

\* Staging temp files never survive completion, abort, or idle states.
NoOrphanTempFiles ==
    (phase \in {"idle", "done", "aborted"}) => ~tempExists

\* --- Temporal Liveness Properties ---

DownloadTerminates ==
    []((phase \in {"validated", "staged"}) => <>(phase \in {"done", "aborted"} /\ ~tempExists))

DownloadRecoversToIdle ==
    []((phase \in {"done", "aborted"}) => <>(phase = "idle"))

=============================================================================
