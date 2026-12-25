---
name: verify-snipeitps
description: >-
  End-to-end verification harness for SnipeitPS across its PowerShell module
  (194 exported cmdlets, tab completion, multi-tenant sessions, file downloads,
  compiled MAML help) and stdio JSON-RPC MCP server (mcp/SnipeitMcpServer.ps1)
  against an isolated local HTTPS Snipe-IT v1 server, plus the offline Pester
  and optional live integration suites. Use whenever proving user-visible
  behavior or verifying changes to SnipeitPS before committing or opening a PR.
---

# Verify SnipeitPS

Drive the real `SnipeitPS` PowerShell module and `mcp/SnipeitMcpServer.ps1` over real TLS/HTTPS against a disposable, per-run Snipe-IT v1 test-double server. No internal PowerShell functions are mocked; every command exercises `Import-Module`, TLS validation (`SSL_CERT_FILE`), `Connect-SnipeitPS`, bearer auth, HTTP transport, formatting, tab completion, and stdio JSON-RPC end to end.

Read [`features/README.md`](./features/README.md) first, then pick the matching feature recipe under [`features/`](./features/).

## Launch

Two instances can run side by side as long as each uses a unique `--run-dir` and ephemeral port (`--port 0`, default). Never share a `--run-dir` between runs.

```bash
export RUN_ID="verify-$(date +%s)-$$"
export VERIFY_BIN=".agents/skills/verify-snipeitps/scripts/snipeit-verify"
export RUN_DIR="/tmp/snipeitps-verify-$RUN_ID"
export EVIDENCE_DIR="/tmp/snipeitps-evidence-$RUN_ID"
mkdir -p "$EVIDENCE_DIR"

"$VERIFY_BIN" launch --run-dir "$RUN_DIR"
```

`launch` generates an ephemeral loopback TLS certificate (`127.0.0.1`), starts a stateful HTTPS Snipe-IT v1 server on an ephemeral port, seeds two isolated tenants (`primary` and `secondary`) with baseline status labels, models, locations, companies, users, hardware assets (`AST-SEED-001` and `BETA-001`), a backup archive (`snipe-it-verify-2026-12-25.zip`), hardware checkout/checkin and bulk-PATCH routes, and binary/error/redirect download fixtures, and blocks until an authenticated HTTPS `GET /api/v1/statuslabels?limit=1` returns the seeded status label. It prints JSON containing `status: "ready"`, `pid`, `url`, `cert`, and `run_dir`.

To test against a real external Snipe-IT server instead of the local HTTPS test double, run the repo's integration runner directly (requires `SNIPEIT_TEST_URL` and `SNIPEIT_TEST_KEY` configured out-of-band):

```bash
pwsh -NoProfile -NonInteractive -File ./run-integration-tests.ps1
```

## Doctor

Run this read-only check before driving any feature, and whenever anything looks off:

```bash
"$VERIFY_BIN" doctor --run-dir "$RUN_DIR"
```

`doctor` verifies all of the following and exits `0` only if every check passes:

- The server PID recorded in `$RUN_DIR/meta.json` is alive.
- An authenticated HTTPS probe against `/api/v1/statuslabels?limit=1` succeeds with the run's TLS certificate.
- `pwsh` is on `PATH`, imports `./SnipeitPS/SnipeitPS.psd1` cleanly (reporting module version and `>= 194` exported functions), connects with `Connect-SnipeitPS`, and reads seeded asset `AST-SEED-001`.

## Drive

Every drive runs in a fresh `pwsh -NoProfile -NonInteractive` child process with `SSL_CERT_FILE`, `SNIPEIT_VERIFY_URL`, `SNIPEIT_VERIFY_TOKEN`, `SNIPEIT_VERIFY_TOKEN_SECONDARY`, and `SNIPEIT_MODULE_PATH` injected by `snipeit-verify`.

### PowerShell module surface

```bash
"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" \
  --feature "asset-lifecycle-and-sync" \
  --evidence "$EVIDENCE_DIR/asset-get.json" \
  --command '
    $ErrorActionPreference = "Stop"
    Import-Module $env:SNIPEIT_MODULE_PATH -Force
    Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN
    Get-SnipeitAsset -asset_tag "AST-SEED-001" | Select-Object id, asset_tag, name | ConvertTo-Json -Compress
  '
```

### Stdio MCP server surface (`mcp/SnipeitMcpServer.ps1`)

```bash
"$VERIFY_BIN" mcp --run-dir "$RUN_DIR" \
  --feature "mcp-stdio-server" \
  --evidence "$EVIDENCE_DIR/mcp-readonly.json" \
  --message '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
  --message '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
  --message '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"snipeit_get_asset","arguments":{"asset_tag":"AST-SEED-001"}}}'
```

Pass `--enable-writes` to set `SNIPEIT_MCP_ENABLE_WRITES=true`, and `--tenant secondary` to bind the MCP server to the secondary tenant token.

### Server-side state and HTTP request audit

```bash
"$VERIFY_BIN" state --run-dir "$RUN_DIR" --tenant primary --evidence "$EVIDENCE_DIR/server-state.json"
"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --evidence "$EVIDENCE_DIR/server-requests.json"
```

### Offline Pester, PSScriptAnalyzer, and MAML help gates

```bash
# Style, PSScriptAnalyzer, and Measure-NoCodeComment ratchet (84 tests)
pwsh -NoProfile -NonInteractive -File ./run-tests.ps1 -Path ./Tests/SnipeitPS.Tests.ps1

# Compiled MAML XML help and markdown doc coverage
pwsh -NoProfile -NonInteractive -File ./run-tests.ps1 -Path ./Tests/Documentation.Tests.ps1

# Full offline suite (2,658 tests; note Save-SnipeitApiFile.Tests.ps1:92 expects Windows file locking on Linux)
pwsh -NoProfile -NonInteractive -File ./run-tests.ps1
```

## Evidence

Store all proof artifacts in `$EVIDENCE_DIR` (`/tmp/snipeitps-evidence-$RUN_ID`), strictly outside `$RUN_DIR` so teardown never deletes proof.

Proof standards:

- Exercise the real user entry point (`Import-Module`, `Connect-SnipeitPS`, exported cmdlets, `TabExpansion2`, `mcp/SnipeitMcpServer.ps1`), never private helpers or mocked HTTP cmdlets.
- Capture both the action (`pwsh` / `mcp` evidence JSON containing command/requests, stdout/responses, stderr, exit code) and the resulting state (an independent second read via a new `pwsh` process or `$VERIFY_BIN state` plus `$VERIFY_BIN requests`).
- For `-WhatIf` and read-only MCP gating, prove zero mutating HTTP requests were recorded by comparing `$VERIFY_BIN requests` before and after the call.
- For file downloads (`Save-SnipeitFile`), verify byte length and SHA-256 against the fixture hash in `$RUN_DIR/meta.json` and confirm no `.tmp_*` staging files remain.
- The local HTTPS server isolates only the external Snipe-IT backend at the real TLS/REST v1 network boundary; validate schema parity against a real Snipe-IT container periodically via `./Tools/Verification/verify-contract-parity.py --docker`, and note explicitly when a proof ran against the local HTTPS test double rather than a live Snipe-IT instance (`run-integration-tests.ps1`).

## Cleanup

Always run cleanup after every verification run — including failed attempts — so no background server or scratch directory is left behind:

```bash
"$VERIFY_BIN" cleanup --run-dir "$RUN_DIR"
```

`cleanup` stops **only** the exact PID stored in `$RUN_DIR/server.pid` (never kills by process name) and deletes `$RUN_DIR`. It never touches `$EVIDENCE_DIR`. Confirm your proof files still exist in `$EVIDENCE_DIR` after cleanup.

## Helpers

| Helper | Path | Subcommands |
| --- | --- | --- |
| `snipeit-verify` | [`.agents/skills/verify-snipeitps/scripts/snipeit-verify`](./scripts/snipeit-verify) | `launch --run-dir DIR [--port N]`, `doctor --run-dir DIR`, `pwsh --run-dir DIR (--command CODE \| --file PATH) [--feature ID] [--evidence FILE]`, `mcp --run-dir DIR --message JSON [--message JSON ...] [--tenant primary\|secondary] [--enable-writes] [--feature ID] [--evidence FILE]`, `state --run-dir DIR [--tenant primary\|secondary] [--evidence FILE]`, `requests --run-dir DIR [--since N] [--evidence FILE]`, `cleanup --run-dir DIR` |
| `run-verify-snipeitps.sh` | [`Tools/Verification/run-verify-snipeitps.sh`](../../../Tools/Verification/run-verify-snipeitps.sh) | One-command CI/local 5-feature live verification runner (`[--evidence-dir DIR]`) |
| `verify-contract-parity.py` | [`Tools/Verification/verify-contract-parity.py`](../../../Tools/Verification/verify-contract-parity.py) | Compares Snipe-IT v1 REST contracts between `snipeit-verify` and a real Snipe-IT Docker container (`--docker`) or external instance (`--real-url`/`--real-token`) |

## Feature Map

- [`features/README.md`](./features/README.md) — baseline preconditions, driving conventions, and index of user-facing feature recipes.
- [`features/connect-and-multitenant.md`](./features/connect-and-multitenant.md)
- [`features/asset-lifecycle-and-sync.md`](./features/asset-lifecycle-and-sync.md)
- [`features/tab-completion-and-cache.md`](./features/tab-completion-and-cache.md)
- [`features/file-download-safety.md`](./features/file-download-safety.md)
- [`features/mcp-stdio-server.md`](./features/mcp-stdio-server.md)
