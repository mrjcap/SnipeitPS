# File download safety

`Save-SnipeitFile`, `Get-SnipeitFile -AsByteArray`, and `Save-SnipeitBackup` download binary attachments and server backup archives over HTTPS into staging temp files with redirect suppression (`MaximumRedirection = 0`), preserving exact bytes, refusing overwrite without `-Force`, atomically replacing with `-Force`, and rejecting HTTP 200 JSON error envelopes without corrupting existing destination files.

## Sub-features

- `download-binary` saves binary attachment bytes unchanged via `Save-SnipeitFile` (with `-inline` query forwarding) and `Get-SnipeitFile -AsByteArray` with zero leftover `.tmp_*` staging files.
- `download-no-clobber-and-force` refuses to overwrite an existing file without `-Force` (sending zero HTTP requests and leaving original bytes intact), overwrites atomically with `-Force`, and skips disk/HTTP work under `-WhatIf`.
- `download-error-and-redirect` rejects HTTP 200 `{"status":"error"}` envelopes (`FullyQualifiedErrorId` starting with `SnipeitApiError,`) without clobbering existing files and refuses HTTP 302 redirects (`MaximumRedirection = 0`).
- `download-backup` downloads server backups via `Save-SnipeitBackup -Latest` (including `GET /api/v1/settings/backups` preflight) and `-filename` with byte-for-byte SHA-256 parity.

## How to get to it (user POV)

- Run `Save-SnipeitFile -EntityType <type> -id <id> -file_id <fileId> -OutFile <path> [-Force] [-inline] [-WhatIf] [-Session <session>]`.
- Run `Get-SnipeitFile -EntityType <type> -id <id> -file_id <fileId> -AsByteArray [-inline] [-Session <session>]` (or `Get-SnipeitAssetFile` / `Get-SnipeitModelFile -AsByteArray`).
- Run `Save-SnipeitBackup -Latest -path <dir> [-OutFileName <name>]` or `Save-SnipeitBackup -filename <name> -path <dir>`.

## Driving it with snipeit-verify

Preconditions:

- `$VERIFY_BIN doctor --run-dir "$RUN_DIR"` reports `"healthy": true`.
- Primary tenant exposes binary attachment `{hardware/1001,models/10}/files/5`, HTTP 200 error envelope `hardware/1001/files/999`, HTTP 302 redirect `hardware/1001/files/302`, and backup archive `snipe-it-verify-2026-12-25.zip`.

- **Drive attachment downloads, no-clobber, -Force + -inline, error envelope, 302 redirect refusal, -WhatIf, -AsByteArray, and Save-SnipeitBackup.** Capture `BEFORE=$("$VERIFY_BIN" requests --run-dir "$RUN_DIR" | jq 'length')`, then run:
  ```bash
  "$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" \
    --feature file-download-safety \
    --evidence "$EVIDENCE_DIR/file-download-safety.json" \
    --command '
      $ErrorActionPreference = "Stop"
      Import-Module $env:SNIPEIT_MODULE_PATH -Force
      Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN
      $work = Join-Path ([IO.Path]::GetTempPath()) ("snipeit-dl-" + [guid]::NewGuid().ToString("N"))
      New-Item -ItemType Directory -Path $work -Force | Out-Null
      try {
        $out = Join-Path $work "attachment.bin"
        $dl = Save-SnipeitFile -EntityType hardware -id 1001 -file_id 5 -OutFile $out -Confirm:$false
        $sha1 = (Get-FileHash -LiteralPath $out -Algorithm SHA256).Hash.ToLowerInvariant()

        [IO.File]::WriteAllText($out, "KEEP_ME")
        $noClobberErr = try { Save-SnipeitFile -EntityType hardware -id 1001 -file_id 5 -OutFile $out -Confirm:$false; "NONE" } catch { $_.Exception.GetType().Name }
        $keptNoForce = [IO.File]::ReadAllText($out)

        $dl2 = Save-SnipeitFile -EntityType hardware -id 1001 -file_id 5 -OutFile $out -Force -inline -Confirm:$false
        $sha2 = (Get-FileHash -LiteralPath $out -Algorithm SHA256).Hash.ToLowerInvariant()

        $out2 = Join-Path $work "safe.bin"
        [IO.File]::WriteAllText($out2, "SAFE_ORIGINAL")
        $envErrId = try { Save-SnipeitFile -EntityType hardware -id 1001 -file_id 999 -OutFile $out2 -Force -Confirm:$false; "NONE" } catch { $_.FullyQualifiedErrorId }
        $keptEnv = [IO.File]::ReadAllText($out2)

        $out3 = Join-Path $work "redir.bin"
        $redirErr = try { Save-SnipeitFile -EntityType hardware -id 1001 -file_id 302 -OutFile $out3 -Confirm:$false; "NONE" } catch { $_.Exception.Message }

        $whatIfPath = Join-Path $work "whatif.bin"
        Save-SnipeitFile -EntityType hardware -id 1001 -file_id 5 -OutFile $whatIfPath -WhatIf

        $bytesRes = Get-SnipeitFile -EntityType models -id 10 -file_id 5 -AsByteArray
        $shaBytes = ([BitConverter]::ToString([Security.Cryptography.SHA256]::HashData($bytesRes.Content)).Replace("-", "")).ToLowerInvariant()

        $bkLatest = Save-SnipeitBackup -Latest -path $work -OutFileName "latest.zip" -Confirm:$false
        $shaBkLatest = (Get-FileHash -LiteralPath $bkLatest.path -Algorithm SHA256).Hash.ToLowerInvariant()
        $bkNamed = Save-SnipeitBackup -filename "snipe-it-verify-2026-12-25.zip" -path $work -Confirm:$false
        $shaBkNamed = (Get-FileHash -LiteralPath $bkNamed.path -Algorithm SHA256).Hash.ToLowerInvariant()

        $temps = @(Get-ChildItem -LiteralPath $work -Filter ".tmp_*" -Force).Count
        [pscustomobject]@{
          len=$dl.Length; sha1=$sha1; no_clobber_err=$noClobberErr; kept_no_force=$keptNoForce;
          force_inline_len=$dl2.Length; sha2=$sha2; envelope_err_id=$envErrId; kept_envelope=$keptEnv;
          redir_blocked=($redirErr -ne "NONE" -and -not (Test-Path -LiteralPath $out3));
          whatif_exists=(Test-Path -LiteralPath $whatIfPath); byte_len=$bytesRes.Length; sha_bytes=$shaBytes;
          bk_latest_sha=$shaBkLatest; bk_named_sha=$shaBkNamed; leftover_temps=$temps
        } | ConvertTo-Json -Compress
      } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
      }
    '
  ```
  Exit code `0`; stdout prints the `What if:` preview line followed by a JSON summary line where `sha1 == sha2 == sha_bytes == binary_fixture_sha256` and `bk_latest_sha == bk_named_sha == backup_fixture_sha256` (from `$RUN_DIR/meta.json`); `no_clobber_err` is `"IOException"` and `kept_no_force` is `"KEEP_ME"`; `envelope_err_id` starts with `"SnipeitApiError,"` and `kept_envelope` is `"SAFE_ORIGINAL"`; `redir_blocked` is `true`; `whatif_exists` is `false`; and `leftover_temps` is `0`.
- **Proof via request delta.** Capture `"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --since "$BEFORE" --evidence "$EVIDENCE_DIR/download-requests.json"`. The log shows `GET /api/v1/hardware/1001/files/5` (twice: once without query, once with `inline=true`), `files/999` (`200`), `files/302` (`302`), `GET /api/v1/models/10/files/5` (`200`), `GET /api/v1/settings/backups` (`200`), and both backup downloads (`latest` and `snipe-it-verify-2026-12-25.zip`), with zero requests for the no-clobber failure or `-WhatIf`.

## Gotchas

- `Save-SnipeitFile` and `Save-SnipeitBackup` both have `ConfirmImpact = "Medium"`; pass `-Confirm:$false` in non-interactive runs.
- `snipeit-verify pwsh` does **not** inject `EVIDENCE_DIR` into the child PowerShell environment; stage downloaded files inside `[IO.Path]::GetTempPath()` and remove them in `finally`.
- On HTTP 200 error envelopes, `$_.Exception` is `[System.InvalidOperationException]` while `$_.FullyQualifiedErrorId` begins with `SnipeitApiError,`.
- On Linux, POSIX `rename` allows replacing an open read-handle file whereas Windows locks it (`Tests/Save-SnipeitApiFile.Tests.ps1:92`); do not rely on open-read-handle lock errors to simulate commit failure on Linux.
