# Tab completion and cache isolation

Pressing Tab on ID parameters (`-model_id`, `-status_id`, `-location_id`, etc.) of completer-equipped cmdlets such as `Get-SnipeitAsset`, `Sync-SnipeitAsset`, and `Update-SnipeitAssetBulk` resolves partial names to numeric IDs with descriptive tooltips, caches lookups per tenant for 5 minutes in `SnipeitCache`, fails closed when disconnected, and invalidates on `Clear-SnipeitCache` or `Connect-SnipeitPS`.

## Sub-features

- `tab-fail-closed` returns zero completions and makes zero HTTP calls when no active or bound session is present.
- `tab-resolve` completes `-model_id` and `-status_id` via `TabExpansion2`, returning numeric `CompletionText`, `"<id> (<label>)"` `ListItemText`, and `"<label> (ID: <id>)"` `ToolTip`.
- `tab-cache-hit` serves repeat completions for the same tenant from in-memory `SnipeitCache` with zero additional HTTP requests.
- `tab-tenant-scope` isolates concurrent in-process completions for two explicit `[SnipeitSession]` tenants under distinct cache keys (`<urlScope>|<sha256(token)>|<entityKey>`).
- `tab-clear-cache` invalidates cached lookups on `Clear-SnipeitCache` and on `Connect-SnipeitPS` reconnect so subsequent completions re-query the server.

## How to get to it (user POV)

- Type `Get-SnipeitAsset -model_id Think<TAB>`, `Get-SnipeitAsset -status_id Ready<TAB>`, or `Sync-SnipeitAsset -location_id Ath<TAB>` in PowerShell (with optional `-Session $sess`).
- Invoke PowerShell's `TabExpansion2 -inputScript <cmd> -cursorColumn <len>` directly (the entry point PSReadLine calls).
- Run `Clear-SnipeitCache` to invalidate cached lookups without reconnecting.

## Driving it with snipeit-verify

Preconditions:

- `$VERIFY_BIN doctor --run-dir "$RUN_DIR"` reports `"healthy": true`.
- Primary tenant has model `10` (`ThinkPad X1 Carbon`) and status `1` (`Ready to Deploy` / `deployable`); secondary tenant has model `50` (`Secondary Model`) and status `1` (`Secondary Ready` / `deployable`).

- **Drive fail-closed, concurrent multi-tenant cache isolation, -status_id tooltips, Clear-SnipeitCache, and reconnect flush in one process.** Capture `BEFORE=$("$VERIFY_BIN" requests --run-dir "$RUN_DIR" | jq 'length')`, then run:
  ```bash
  "$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" \
    --feature tab-completion-and-cache \
    --evidence "$EVIDENCE_DIR/tab-completion.json" \
    --command '
      $ErrorActionPreference = "Stop"
      Import-Module $env:SNIPEIT_MODULE_PATH -Force
      $cmdM = "Get-SnipeitAsset -model_id Think"
      $disc = @((TabExpansion2 -inputScript $cmdM -cursorColumn $cmdM.Length).CompletionMatches).Count
      $s1 = [SnipeitSession]::new($env:SNIPEIT_VERIFY_URL, (ConvertTo-SecureString $env:SNIPEIT_VERIFY_TOKEN -AsPlainText -Force))
      $s2 = [SnipeitSession]::new($env:SNIPEIT_VERIFY_URL, (ConvertTo-SecureString $env:SNIPEIT_VERIFY_TOKEN_SECONDARY -AsPlainText -Force))
      $c1m = "Get-SnipeitAsset -Session `$s1 -model_id Think"
      $c2t = "Get-SnipeitAsset -Session `$s2 -model_id Think"
      $c2s = "Get-SnipeitAsset -Session `$s2 -model_id Sec"
      $s1First = @((TabExpansion2 -inputScript $c1m -cursorColumn $c1m.Length).CompletionMatches | Select-Object CompletionText, ListItemText, ToolTip)
      $s2Think = @((TabExpansion2 -inputScript $c2t -cursorColumn $c2t.Length).CompletionMatches | ForEach-Object CompletionText)
      $s2Sec   = @((TabExpansion2 -inputScript $c2s -cursorColumn $c2s.Length).CompletionMatches | ForEach-Object CompletionText)
      $s1Hit   = @((TabExpansion2 -inputScript $c1m -cursorColumn $c1m.Length).CompletionMatches | ForEach-Object CompletionText)
      Clear-SnipeitCache
      $s2AfterClear = @((TabExpansion2 -inputScript $c2s -cursorColumn $c2s.Length).CompletionMatches | ForEach-Object CompletionText)
      Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN
      $cmdS = "Get-SnipeitAsset -status_id Ready"
      $st1 = @((TabExpansion2 -inputScript $cmdS -cursorColumn $cmdS.Length).CompletionMatches | Select-Object CompletionText, ListItemText, ToolTip)
      $st2 = @((TabExpansion2 -inputScript $cmdS -cursorColumn $cmdS.Length).CompletionMatches | ForEach-Object CompletionText)
      Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN_SECONDARY
      $stSec = @((TabExpansion2 -inputScript $cmdS -cursorColumn $cmdS.Length).CompletionMatches | Select-Object CompletionText, ListItemText, ToolTip)
      [pscustomobject]@{
        disconnected=$disc; s1_model=$s1First; s2_think=$s2Think; s2_sec=$s2Sec;
        s1_cache_hit=$s1Hit; s2_after_clear=$s2AfterClear;
        primary_status=$st1; primary_status_hit=$st2; secondary_status=$stSec
      } | ConvertTo-Json -Depth 4 -Compress
    '
  ```
  Exit code `0`; `disconnected` is `0`; `s1_model` has `CompletionText: "10"`, `ListItemText: "10 (ThinkPad X1 Carbon)"`, `ToolTip: "ThinkPad X1 Carbon (ID: 10)"`; `s2_think` is `[]`; `s2_sec`, `s2_after_clear` are `["50"]`; `s1_cache_hit` is `["10"]`; `primary_status` has `CompletionText: "1"`, `ListItemText: "1 (Ready to Deploy [deployable])"`, `ToolTip: "Ready to Deploy [deployable] (ID: 1)"`; `primary_status_hit` is `["1"]`; `secondary_status` has `ListItemText: "1 (Secondary Ready [deployable])"`.
- **Proof via request delta.** Capture `"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --since "$BEFORE" --evidence "$EVIDENCE_DIR/tab-requests.json"`. The log shows exactly **1** `GET /api/v1/models` for `primary` (proving `$s1Hit` served from cache after `$s2` fetched), **2** `GET /api/v1/models` for `secondary` (initial + post-`Clear-SnipeitCache`), and **1** `GET /api/v1/statuslabels` (non-`limit=1`) per tenant (proving `$st2` cache hit and `Connect-SnipeitPS` reconnect flush).

## Gotchas

- `New-SnipeitAsset` and `Set-SnipeitAsset` do **not** declare `[ArgumentCompleter(...)]` attributes in source (even though the top-level README shows `New-SnipeitAsset -model_id <TAB>`). Drive tab completion against completer-equipped cmdlets (`Get-SnipeitAsset`, `Sync-SnipeitAsset`, `Update-SnipeitAssetBulk`, etc.).
- Calling `Connect-SnipeitPS` unconditionally clears `[SnipeitCache]::Clear()`; to prove concurrent multi-tenant cache isolation (not just reconnect flushing), bind explicit `-Session $s1` / `-Session $s2` within a single `pwsh` process.
- `SnipeitCache` lives in-process; cache-hit and invalidation assertions must run inside one `pwsh` invocation and compare `requests --since "$BEFORE"`.
