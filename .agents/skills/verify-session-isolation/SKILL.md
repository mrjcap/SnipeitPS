---
name: verify-session-isolation
description: >-
  Formally verifies multi-tenant session pinning (Origins x Keys), legacy
  URL/API-key override scoping, SnipeitCache concurrent generation fencing, and
  Save-SnipeitApiFile explicit -ApiKey download safety in SnipeitPS using 3
  tracked TLA+ models under spec/ (checked with pinned TLC v1.7.4 including
  WF_vars liveness and rendered with /pstack:statechart) paired with 9 real-code
  guard conformance checks. Use whenever editing Connect-SnipeitPS,
  Enter/Exit-SnipeitLegacyOverride, Resolve-SnipeitSessionEndpoint,
  Resolve-SnipeitPinnedSession, Invoke-SnipeitMethod, Invoke-SnipeitHttpRequest,
  SnipeitCache, SnipeitCompleters, Save-SnipeitApiFile, Save-SnipeitFile,
  Get-SnipeitFile, Save-SnipeitBackup, or Sync-SnipeitAsset.
---

# Verify SnipeitPS Formal Specifications (TLA+)

All canonical TLA+ specifications, TLC configurations, and `/pstack:statechart` views live in version-controlled [`spec/`](../../../spec/README.md) so they travel with the repository and gate pull requests in [`.github/workflows/verification.yml`](../../../.github/workflows/verification.yml):

1. [`spec/SnipeitSessionIsolation.tla`](../../../spec/SnipeitSessionIsolation.tla) — Multi-tenant session pinning with distinct `Origins × Keys` (both shared-origin multi-token `H1/K1`, `H1/K2` and cross-origin `H2/K3`), observable wire log `sent`, uniform guard-abort handling, `OpReset`, and `WF_vars` liveness (`PinnedOpTerminates`, `RecoveryToIdle`).
2. [`spec/SnipeitCacheFencing.tla`](../../../spec/SnipeitCacheFencing.tla) — `SnipeitCache::GetOrAdd` lock-free fetch + generation fencing across `Clear()`, `Remove()`, `Connect-SnipeitPS`, and same-origin multi-token completer scopes (`NoCrossTenantCacheBleed`, `NoStalePostClearPoisoning`, `WorkerResultMatchesPinnedTenant`, `WorkersComplete`, `WorkersRecoverToIdle`).
3. [`spec/SnipeitFileDownload.tla`](../../../spec/SnipeitFileDownload.tla) — `Save-SnipeitApiFile` (`-Session` and explicit `-ApiKey`), `Save-SnipeitFile`, `Get-SnipeitFile -AsByteArray`, and `Save-SnipeitBackup` origin/base-path validation, redirect suppression (`MaximumRedirection = 0`), HTTP 200 error-envelope rejection, no-clobber, atomic replace, and temp-file cleanup (`NoCrossOriginOrBasePathKeyLeak`, `NoDestinationClobberOnError`, `NoOverwriteWithoutForce`, `NoOrphanTempFiles`, `DownloadTerminates`, `DownloadRecoversToIdle`).

Always read TLA+ results with `/pstack:statechart` using the `.tla`, `.cfg`, and `.view.mjs` files under `spec/` into a fresh scratch output directory outside the repo.

## Run the Check

```bash
# Full formal suite: drift check, 9 real-code guards, 3 counterexample replays, and TLC v1.7.4 on all 3 specs
./spec/check-formal-verification --all

# Equivalent skill wrapper
.agents/skills/verify-session-isolation/scripts/check-session-isolation --all
```

Subcommands: `--drift`, `--verify-code`, `--replay-bug`, `--tlc`, `--all`.

## Telling a Real Bug from a Modeling Error

1. **Replay every new TLC counterexample against real PowerShell code**, one step per action (as `--replay-bug` does for all 3 historical bugs: split-lock pagination tear, same-origin single-step token swap, and explicit `-ApiKey` origin bypass).
   - If the counterexample reproduces in `pwsh`, it is a **real bug** — fix the code, add a Pester regression test, and keep the invariant strict.
   - If the counterexample cannot occur because real code already holds that lock/guard, tighten the model step to match the real lock boundary and re-verify with `--verify-code` and `/pstack:statechart`.
2. If `--verify-code` fails while TLC passes, the **code drifted from the model** — update the model to confirm TLC catches the broken guard, then restore the guard in code.
