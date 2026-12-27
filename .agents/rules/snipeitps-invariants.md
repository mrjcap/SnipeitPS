---
description: Non-negotiable SnipeitPS engineering, formal-verification, and documentation invariants.
trigger: always_on
---

# SnipeitPS Repository Invariants

1. **Zero non-help code comments in PowerShell**: Every `.ps1`, `.psm1`, and `.psd1` under `SnipeitPS/`, `Tests/`, `mcp/`, `Tools/`, and repo root is enforced at ceiling `0` by `Measure-NoCodeComment` (`.comment-ratchet.json`). Only `#Requires` and comment-based help blocks (`<# .SYNOPSIS ... #>`) are permitted.
2. **Fail-stop error semantics**: Never rely on PowerShell's ambient `Continue` preference in MCP handlers (`mcp/SnipeitMcpServer.ps1`) or verification scripts. Set `$ErrorActionPreference = 'Stop'` and pass `-ErrorAction Stop` on Snipe-IT cmdlet invocations so API errors never return empty/null success payloads.
3. **Formal specification synchronization (`spec/`)**: Whenever editing any of the 21 `COVERED_FILES` listed in `spec/check-formal-verification`, run `./spec/check-formal-verification --all`, replay any TLC counterexample 1-step-per-action in real `pwsh` (never weaken an invariant or `WF_vars` fairness to hide a code bug), and advance `SYNC_COMMIT` once conformance is verified.
4. **MAML & markdown help parity**: After editing public cmdlet help or `docs/*.md`, rebuild compiled MAML help via `./build-docs.ps1` (which preserves UTF-8 BOM + CRLF on `SnipeitPS/en-US/SnipeitPS-help.xml`) and pass `./run-tests.ps1 -Path ./Tests/Documentation.Tests.ps1`.
5. **`.gitignore` allowlist discipline**: `.gitignore` ignores `.agents/skills/*/*` and `.agents/rules/*.md` by default; whenever adding a tracked workspace skill or rule, add explicit `!` allowlist entries and verify with `git check-ignore`.
