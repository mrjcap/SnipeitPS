# Stdio MCP server

`mcp/SnipeitMcpServer.ps1` exposes Snipe-IT tools over newline-delimited stdio JSON-RPC (`2024-11-05`) for AI clients, advertising only read tools by default (`snipeit_get_asset`, `snipeit_get_user`), refusing both write tools (`snipeit_create_asset`, `snipeit_sync_asset`) unless `SNIPEIT_MCP_ENABLE_WRITES=true`, enforcing fail-stop error semantics (`$ErrorActionPreference = 'Stop'` and `-ErrorAction Stop`) so API errors return JSON-RPC `isError: true`, and persisting mutations when writes are explicitly enabled.

## Sub-features

- `mcp-init-readonly` completes `initialize`, `notifications/initialized`, and `tools/list` exposing only `snipeit_get_asset` and `snipeit_get_user` when `SNIPEIT_MCP_ENABLE_WRITES` is unset.
- `mcp-write-gate` returns `isError: true` and sends zero mutating HTTP calls when either `snipeit_create_asset` or `snipeit_sync_asset` is called without `SNIPEIT_MCP_ENABLE_WRITES=true`.
- `mcp-read-tools` resolves seeded asset `AST-SEED-001` and user `alovelace` over real HTTPS.
- `mcp-failstop-errors` returns JSON-RPC `isError: true` (with descriptive message) on non-terminating Snipe-IT API errors such as missing asset tags (`MCP-MISSING-999`) or duplicate `asset_tag` creation (`AST-SEED-001`).
- `mcp-write-enabled` exposes all 4 tools and persists/removes assets via `snipeit_create_asset` and `snipeit_sync_asset` when `SNIPEIT_MCP_ENABLE_WRITES=true`.

## How to get to it (user POV)

- Configure an MCP client to launch `pwsh -NoProfile -NonInteractive -File ./mcp/SnipeitMcpServer.ps1 [-ModulePath <path>]` with `SNIPEIT_MCP_URL` and `SNIPEIT_MCP_API_KEY` (and optionally `SNIPEIT_MCP_ENABLE_WRITES=true`), speaking newline-delimited JSON-RPC 2.0 over stdin/stdout.

## Driving it with snipeit-verify

Preconditions:

- `$VERIFY_BIN doctor --run-dir "$RUN_DIR"` reports `"healthy": true`.
- Primary tenant has asset `AST-SEED-001`, user `alovelace`, and no assets tagged `MCP-BLOCKED-*`, `MCP-MISSING-999`, `MCP-CREATE-01`, or `MCP-VERIFY-01`.

- **Handshake, read-only tool list, reads, fail-stop read error, and both write tools gated.** Record `BEFORE=$("$VERIFY_BIN" requests --run-dir "$RUN_DIR" | jq 'length')`, then run:
  ```bash
  "$VERIFY_BIN" mcp --run-dir "$RUN_DIR" \
    --feature mcp-stdio-server \
    --evidence "$EVIDENCE_DIR/mcp-readonly.json" \
    --message '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
    --message '{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}' \
    --message '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
    --message '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"snipeit_get_asset","arguments":{"asset_tag":"AST-SEED-001"}}}' \
    --message '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"snipeit_get_user","arguments":{"username":"alovelace"}}}' \
    --message '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"snipeit_create_asset","arguments":{"asset_tag":"MCP-BLOCKED-01","name":"Should Fail","model_id":10,"status_id":1}}}' \
    --message '{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"snipeit_sync_asset","arguments":{"asset_tag":"MCP-BLOCKED-02","name":"Should Fail","model_id":10,"status_id":1,"Ensure":"Present"}}}' \
    --message '{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"snipeit_get_asset","arguments":{"asset_tag":"MCP-MISSING-999"}}}'
  ```
  Exit code `0`; `id: 1` returns `serverInfo.name = "SnipeitPS-MCP-Server"`; `id: 2` lists exactly `["snipeit_get_asset", "snipeit_get_user"]`; `id: 3` returns `AST-SEED-001`; `id: 4` returns `alovelace`; `id: 5` and `id: 6` return `isError: true` (`disabled`); `id: 7` returns `isError: true` (`Asset does not exist`); and `"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --since "$BEFORE" --evidence "$EVIDENCE_DIR/mcp-readonly-requests.json"` contains only `GET` requests (zero `POST`/`PATCH`/`PUT`/`DELETE`).
- **Enable writes and exercise snipeit_create_asset, duplicate-tag fail-stop error, and snipeit_sync_asset.** Run:
  ```bash
  "$VERIFY_BIN" mcp --run-dir "$RUN_DIR" \
    --enable-writes \
    --feature mcp-write-enabled \
    --evidence "$EVIDENCE_DIR/mcp-writes.json" \
    --message '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}' \
    --message '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"snipeit_create_asset","arguments":{"asset_tag":"MCP-CREATE-01","name":"MCP Direct Asset","model_id":10,"status_id":1}}}' \
    --message '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"snipeit_sync_asset","arguments":{"asset_tag":"MCP-VERIFY-01","name":"MCP Synced Asset","model_id":10,"status_id":1,"Ensure":"Present"}}}' \
    --message '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"snipeit_get_asset","arguments":{"asset_tag":"MCP-VERIFY-01"}}}' \
    --message '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"snipeit_create_asset","arguments":{"asset_tag":"AST-SEED-001","name":"Duplicate Fail","model_id":10,"status_id":1}}}'
  ```
  Exit code `0`; `id: 1` lists all 4 tools; `id: 2` and `id: 3` succeed (`isError: false`); `id: 4` reads back `MCP-VERIFY-01`; `id: 5` returns `isError: true` (`already been taken`); and `"$VERIFY_BIN" state --run-dir "$RUN_DIR" --tenant primary --evidence "$EVIDENCE_DIR/mcp-state-created.json"` contains `MCP-CREATE-01` and `MCP-VERIFY-01` (and neither `MCP-BLOCKED-*`).
- **Clean up created assets via literal MCP Absent calls and verify state.** Run:
  ```bash
  "$VERIFY_BIN" mcp --run-dir "$RUN_DIR" \
    --enable-writes \
    --feature mcp-write-enabled \
    --evidence "$EVIDENCE_DIR/mcp-cleanup.json" \
    --message '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"snipeit_sync_asset","arguments":{"asset_tag":"MCP-CREATE-01","Ensure":"Absent"}}}' \
    --message '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"snipeit_sync_asset","arguments":{"asset_tag":"MCP-VERIFY-01","Ensure":"Absent"}}}'
  ```
  Capture `"$VERIFY_BIN" state --run-dir "$RUN_DIR" --tenant primary --evidence "$EVIDENCE_DIR/mcp-state-cleaned.json"`. Both `MCP-CREATE-01` and `MCP-VERIFY-01` are removed and only `AST-SEED-001` remains.

## Gotchas

- `mcp/SnipeitMcpServer.ps1` throws on startup if `SNIPEIT_MCP_URL` is not an absolute `https://` URL or if `SNIPEIT_MCP_API_KEY` is missing; `snipeit-verify mcp` always supplies a valid URL and token, so startup-rejection paths are covered by `Tests/Policy-Https-Mcp-CI.Tests.ps1`.
- `Connect-SnipeitPS` runs lazily on the first permitted `tools/call` — blocked write calls short-circuit before `Initialize-McpConnection`, whereas unknown tool names connect first and then return `isError: true`.
- Write tools execute with `-Confirm:$false` inside the MCP server; always verify default read-only gating and `requests --since` before testing `--enable-writes`.
