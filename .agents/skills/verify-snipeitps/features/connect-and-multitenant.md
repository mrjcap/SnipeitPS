# Connect and multi-tenant sessions

Users connect to a Snipe-IT server over HTTPS using a plaintext token, `SecureString`, `PSCredential`, or the deprecated `Set-SnipeitInfo` wrapper, and can query multiple Snipe-IT tenants in one PowerShell session via explicit `[SnipeitSession]` instances without cross-tenant data bleed.

## Sub-features

- `connect-https-guard` rejects non-HTTPS (`http://`) URLs via `-url` and `-siteCred` before sending any HTTP request.
- `connect-auth-modes` authenticates with `-apiKey`, `-secureApiKey`, `-siteCred`, and deprecated `Set-SnipeitInfo` (emitting a deprecation warning), and rejects bad bearer tokens with HTTP 401 while keeping any prior valid session intact.
- `connect-multitenant` queries two `[SnipeitSession]` instances (constructed with `[SecureString]` tokens) in one session and keeps each tenant's inventory isolated.
- `connect-help` renders offline help for `Connect-SnipeitPS` and `about_SnipeitPS` via `Get-Help`.

## How to get to it (user POV)

- Run `Connect-SnipeitPS -url <https-url> -apiKey <token>` (plus optional `-throttleLimit`, `-throttlePeriod`, `-throttleThreshold`, `-throttleMode`).
- Run `Connect-SnipeitPS -url <https-url> -secureApiKey <SecureString>`.
- Run `Connect-SnipeitPS -siteCred <PSCredential>` (username is the HTTPS URL, password is the API key).
- Run `Set-SnipeitInfo -url <https-url> -apiKey <token>` (or legacy alias `Set-Info`).
- Construct `[SnipeitSession]::new(<https-url>, <SecureString>)` and pass `-Session <session>` to any of the 190 networking cmdlets (all exported commands except `Connect-SnipeitPS`, `Set-SnipeitInfo`, `Clear-SnipeitCache`, and `Update-SnipeitAlias`), and clear with `$session.Clear()`.
- Run `Get-Help Connect-SnipeitPS -Full` or `Get-Help about_SnipeitPS`.

## Driving it with snipeit-verify

Preconditions:

- `$VERIFY_BIN doctor --run-dir "$RUN_DIR"` reports `"healthy": true`.
- Primary tenant has asset `AST-SEED-001` and secondary tenant has asset `BETA-001`.

- **Reject HTTP URL via -url and -siteCred.** Capture request count first (`REQ_BEFORE=$("$VERIFY_BIN" requests --run-dir "$RUN_DIR" | jq 'length')`), then run `"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature connect-https-guard --evidence "$EVIDENCE_DIR/connect-http-reject.json" --command 'Import-Module $env:SNIPEIT_MODULE_PATH -Force; $s = ConvertTo-SecureString "x" -AsPlainText -Force; $m1 = try { Connect-SnipeitPS -url "http://127.0.0.1:8080" -apiKey "x"; throw "UNEXPECTED" } catch { $_.Exception.Message }; $m2 = try { Connect-SnipeitPS -siteCred ([pscredential]::new("http://127.0.0.1:8080", $s)); throw "UNEXPECTED" } catch { $_.Exception.Message }; [pscustomobject]@{ urlErr=$m1; credErr=$m2 } | ConvertTo-Json -Compress'`. Exit code `0`, both `urlErr` and `credErr` reject HTTP, and `"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --since "$REQ_BEFORE"` returns `[]`.
- **Reject invalid bearer token and preserve prior session.** Run `"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature connect-auth-modes --evidence "$EVIDENCE_DIR/connect-bad-token.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN; $err = try { Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey "wrong-token"; throw "UNEXPECTED" } catch { $_.Exception.Message }; $kept = (Get-SnipeitAsset -asset_tag "AST-SEED-001").asset_tag; [pscustomobject]@{ err=$err; kept=$kept } | ConvertTo-Json -Compress'`. Exit code `0`, `err` matches `HTTP 401*`, `kept` is `"AST-SEED-001"`, and `requests` logs `"tenant": "unauthorized", "status": 401`.
- **Connect via -apiKey, -secureApiKey, -siteCred, and Set-SnipeitInfo.** Run `"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature connect-auth-modes --evidence "$EVIDENCE_DIR/connect-auth-modes.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; $sec = ConvertTo-SecureString $env:SNIPEIT_VERIFY_TOKEN -AsPlainText -Force; Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN; $plain = (Get-SnipeitAsset -asset_tag "AST-SEED-001").asset_tag; Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -secureApiKey $sec; $secure = (Get-SnipeitAsset -asset_tag "AST-SEED-001").asset_tag; Connect-SnipeitPS -siteCred ([pscredential]::new($env:SNIPEIT_VERIFY_URL, $sec)); $cred = (Get-SnipeitAsset -asset_tag "AST-SEED-001").asset_tag; Set-SnipeitInfo -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN -WarningVariable w -WarningAction SilentlyContinue; $compat = (Get-SnipeitAsset -asset_tag "AST-SEED-001").asset_tag; [pscustomobject]@{ plain=$plain; secure=$secure; cred=$cred; compat=$compat; warned=($w.Count -ge 1) } | ConvertTo-Json -Compress'`. Exit code `0` and stdout shows all 4 modes returning `"AST-SEED-001"` with `"warned":true`.
- **Query two tenants in one session with [SnipeitSession].** Run `"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature connect-multitenant --evidence "$EVIDENCE_DIR/connect-multitenant.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; $k1 = ConvertTo-SecureString $env:SNIPEIT_VERIFY_TOKEN -AsPlainText -Force; $k2 = ConvertTo-SecureString $env:SNIPEIT_VERIFY_TOKEN_SECONDARY -AsPlainText -Force; $s1 = [SnipeitSession]::new($env:SNIPEIT_VERIFY_URL, $k1); $s2 = [SnipeitSession]::new($env:SNIPEIT_VERIFY_URL, $k2); $t1 = @((Get-SnipeitAsset -Session $s1).asset_tag); $t2 = @((Get-SnipeitAsset -Session $s2).asset_tag); $s2.Clear(); [pscustomobject]@{ tenant1=$t1; tenant2=$t2; clearedUrl=([string]::IsNullOrEmpty($s2.Url)) } | ConvertTo-Json -Compress'`. Exit code `0`, `tenant1` is `["AST-SEED-001"]`, `tenant2` is `["BETA-001"]`, and `clearedUrl` is `true`.
- **Verify offline help.** Run `"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature connect-help --evidence "$EVIDENCE_DIR/connect-help.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; $h = Get-Help Connect-SnipeitPS; $about = Get-Help about_SnipeitPS; [pscustomobject]@{ name=$h.Name; synopsis=$h.Synopsis.Trim(); aboutLen=([string]$about).Length } | ConvertTo-Json -Compress'`. Exit code `0`, `synopsis` is non-empty, and `aboutLen` is `> 0`.
- **Proof.** Capture `"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --evidence "$EVIDENCE_DIR/connect-requests.json"`. The request log shows `"tenant": "primary"`, `"tenant": "secondary"`, and `"tenant": "unauthorized"` (`401`) entries with zero plaintext bearer tokens.

## Gotchas

- `[SnipeitSession]::new($url, $apiKey)` requires `[System.Security.SecureString]` as its second argument; passing a plaintext `[string]` throws a constructor overload error.
- `Connect-SnipeitPS` probes `GET /api/v1/statuslabels?limit=1` with an isolated candidate session before committing state; a failed probe leaves any prior connection intact. With default `$ErrorActionPreference = 'Continue'`, HTTP 401 is written non-terminating to stderr and `Connect-SnipeitPS` throws a generic verification failure — set `$ErrorActionPreference = 'Stop'` to catch the `HTTP 401` exception directly.
- `-url` rejects `http://` at parameter validation (`ValidateScript`), whereas `-siteCred` is a valid parameter set without `-url` and rejects `http://` at runtime in `PROCESS`.
- `Connect-SnipeitPS` uses inline comment-based help, so `Get-Help Connect-SnipeitPS` proves comment help; run `./run-tests.ps1 -Path ./Tests/Documentation.Tests.ps1` to validate the compiled MAML XML (`SnipeitPS/en-US/SnipeitPS-help.xml`).
- `SSL_CERT_FILE` is required when targeting the local HTTPS verification server because `SnipeitPS` enforces valid TLS certificates and does not expose a skip-cert switch.
