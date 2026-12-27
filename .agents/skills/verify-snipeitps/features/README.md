# SnipeitPS verification map

This directory is the maintained source for verifying the user-facing behavior of `SnipeitPS`. Read this index before driving the module or MCP server, then follow the matching feature recipe.

## Baseline preconditions

- Launch an isolated verification server via `.agents/skills/verify-snipeitps/scripts/snipeit-verify launch --run-dir "/tmp/snipeitps-verify-$RUN_ID"`.
- Store all proof files in a separate directory: `export EVIDENCE_DIR="/tmp/snipeitps-evidence-$RUN_ID"` (`mkdir -p "$EVIDENCE_DIR"`).
- Require `snipeit-verify doctor --run-dir "$RUN_DIR"` to report `"healthy": true` with `>= 194` exported functions and seeded asset `AST-SEED-001`.
- Baseline seeded state includes:
  - **Primary tenant (`verify-token-primary`)**: status labels `1` (`Ready to Deploy`) and `2` (`Archived`), models `10` (`ThinkPad X1 Carbon`) and `11` (`PowerEdge R750`), locations `20` (`Athens HQ`) and `21` (`Remote`), company `30` (`Acme Corp`), user `100` (`Ada Lovelace` / `alovelace`), hardware asset `1001` (`AST-SEED-001`), backup archive `snipe-it-verify-2026-12-25.zip`, binary attachment `{hardware/1001,models/10}/files/5`, HTTP 200 error-envelope endpoint `hardware/1001/files/999`, and HTTP 302 redirect fixture `hardware/1001/files/302`.
  - **Secondary tenant (`verify-token-secondary`)**: status label `1` (`Secondary Ready`), model `50` (`Secondary Model`), location `60` (`Secondary DC`), company `70` (`Beta Tenant`), user `200` (`Grace Hopper` / `ghopper`), and hardware asset `2001` (`BETA-001`).
- Never drive a live production Snipe-IT server with these recipes. Use `./run-integration-tests.ps1` only against a dedicated test Snipe-IT instance.

## Driving conventions

- Start every recipe from the baseline seeded state unless its preconditions say otherwise.
- Run PowerShell user journeys through `snipeit-verify pwsh --run-dir "$RUN_DIR"`.
- Run MCP user journeys through `snipeit-verify mcp --run-dir "$RUN_DIR"`.
- Inspect server-side persistence and recorded HTTP calls via `snipeit-verify state` and `snipeit-verify requests`.
- Treat every command as literal and keep quoted asset tags, tokens, and parameter names unchanged.
- Always run `snipeit-verify cleanup --run-dir "$RUN_DIR"` after finishing (or failing) a run. Never delete `$EVIDENCE_DIR` during cleanup.

## Proof and skip reporting

- Capture both the user action (command or JSON-RPC message, stdout/responses, stderr, exit code) and the resulting state (a fresh read-only lookup plus server-side `state`/`requests` evidence).
- For dry-run (`-WhatIf`) and read-only gating, inspect `requests --since` before and after to prove zero mutating HTTP calls were sent.
- Record the feature ID and entry point used with every evidence artifact.
- Report an unreachable path with the attempted command and unmet precondition. Do not claim a skipped entry point is verified through a different path.
- State clearly when proof used the local HTTPS Snipe-IT test double rather than a live Snipe-IT server.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the user-visible behavior. It then uses exactly four H2 sections in this order:

1. `Sub-features` lists short IDs with one line for each behavior.
2. `How to get to it (user POV)` lists every user entry point.
3. `Driving it with snipeit-verify` starts with `Preconditions:` and uses labeled bullets pairing each user action with an exact command and observable result.
4. `Gotchas` lists traps that can waste or invalidate a verification run.

Keep implementation details out of the map. Name only user paths, stable handles, required state, commands, and observable proof.

## Features

- [Connect and multi-tenant sessions](./connect-and-multitenant.md) covers HTTPS enforcement, `Connect-SnipeitPS` and `Set-SnipeitInfo` auth modes, auth rejection preserving prior sessions, isolated `[SnipeitSession]` queries, and offline help.
- [Asset lifecycle and desired-state sync](./asset-lifecycle-and-sync.md) covers default table formatting, direct CRUD, pipeline binding, bulk update/delete, `-WhatIf`, and `Sync-SnipeitAsset` create/idempotent/drift/auto-checkin/absent transitions.
- [Tab completion and cache isolation](./tab-completion-and-cache.md) covers `TabExpansion2` ID resolution on completer-equipped cmdlets, disconnected fail-closed behavior, concurrent multi-tenant cache isolation, and `Clear-SnipeitCache`.
- [File download safety](./file-download-safety.md) covers `Save-SnipeitFile`, `Get-SnipeitFile -AsByteArray`, and `Save-SnipeitBackup` binary preservation, `-inline`, overwrite refusal, `-Force` replacement, redirect refusal, and HTTP 200 error-envelope rejection.
- [Stdio MCP server](./mcp-stdio-server.md) covers `mcp/SnipeitMcpServer.ps1` initialization, default read-only gating for both write tools, read tool queries, and opt-in write tool mutations with request-log proof.
