# SnipeitPS Formal Specifications (TLA+)

This directory holds the version-controlled TLA+ models and conformance runner for `SnipeitPS`'s security- and concurrency-critical subsystems.

## Models

| Model | Scope | Safety Invariants | Temporal Liveness (`WF_vars`) |
| --- | --- | --- | --- |
| [`SnipeitSessionIsolation.tla`](./SnipeitSessionIsolation.tla) | Multi-tenant session pinning (`Origins × Keys` with shared-origin tenants `H1/K1`, `H1/K2` and cross-origin `H2/K3`), legacy overrides, single-step, paginated, and pre-pinned HTTP dispatch | `TypeOK`, `NoCrossTenantTokenLeak`, `DispatchMatchesStartTenant`, `PinnedStepsSameTenant`, `PinnedUriMatchesPinnedSession` | `PinnedOpTerminates`, `RecoveryToIdle` |
| [`SnipeitCacheFencing.tla`](./SnipeitCacheFencing.tla) | `SnipeitCache::GetOrAdd` lock-free fetch + generation fencing across `Clear()`, `Remove()`, `Connect-SnipeitPS`, and same-origin multi-token completer scopes | `TypeOK`, `NoCrossTenantCacheBleed`, `NoStalePostClearPoisoning`, `WorkerResultMatchesPinnedTenant` | `WorkersComplete`, `WorkersRecoverToIdle` |
| [`SnipeitFileDownload.tla`](./SnipeitFileDownload.tla) | `Save-SnipeitApiFile` (`-Session` and explicit `-ApiKey`), `Save-SnipeitFile`, `Get-SnipeitFile -AsByteArray`, and `Save-SnipeitBackup` origin/base-path validation, redirect suppression, HTTP 200 error-envelope rejection, no-clobber, and temp-file cleanup | `TypeOK`, `NoCrossOriginOrBasePathKeyLeak`, `NoDestinationClobberOnError`, `NoOverwriteWithoutForce`, `NoOrphanTempFiles` | `DownloadTerminates`, `DownloadRecoversToIdle` |
| [`SnipeitWebSessionPool.tla`](./SnipeitWebSessionPool.tla) | Per-thread `WebRequestSession` pooling (`Get-SnipeitWebSession`, `Get-SnipeitFastRuntime`, `Clear-SnipeitWebSessionState`) across `(Origin, BasePath, Sha256(Token))` scopes, capacity eviction, and `finally`-block header/cookie cleanup | `TypeOK`, `PoolCapacityBounded`, `NoCrossScopeSessionReuse`, `NoLeakedCookiesOrHeadersOnDispatch`, `CleanPoolWhenIdle`, `NoDeadlock` | `RequestTerminatesAndCleansUp` |
| [`SnipeitThrottle.tla`](./SnipeitThrottle.tla) | `Wait-SnipeitSessionThrottle` lock-free sleep slot reservation across `Burst`, `Constant`, and `Adaptive` modes with 4 concurrent callers (`Limit = 3`, `Period = 4`) | `TypeOK`, `RateLimitNeverExceeded`, `SleepingReservationValid`, `NoDeadlock` | `WorkersNeverStarve`, `CycleRecoversToIdle` |

## Running Locally

```bash
./spec/check-formal-verification --all
```

Subcommands:

- `--drift`: Checks whether any of the 21 formally covered PowerShell source files changed since `SYNC_COMMIT`.
- `--verify-code`: Executes 11 real-code guard conformance checks in `pwsh` against `SnipeitPS`.
- `--replay-bug`: Replays all 3 historical TLA+ counterexamples (split-lock pagination tear, same-origin single-step token swap, and explicit `-ApiKey` origin bypass) against real `SnipeitPS` code.
- `--tlc`: Verifies pinned `tla2tools.jar` `v1.7.4` SHA-256 and runs deterministic TLC (`-workers 1 -fp 0 -lncheck final`) on all 5 models.
