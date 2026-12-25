#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
VERIFY_BIN="$REPO_ROOT/.agents/skills/verify-snipeitps/scripts/snipeit-verify"

EVIDENCE_DIR=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --evidence-dir)
      EVIDENCE_DIR="$2"
      shift 2
      ;;
    -h|--help)
      echo "Usage: run-verify-snipeitps.sh [--evidence-dir DIR]"
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [ -z "$EVIDENCE_DIR" ]; then
  EVIDENCE_DIR="$(mktemp -d /tmp/snipeit-verify-evidence.XXXXXX)"
else
  mkdir -p "$EVIDENCE_DIR"
fi

RUN_DIR="$(mktemp -d /tmp/snipeit-verify-live.XXXXXX)"
TMP_OUT="$(mktemp -d /tmp/snipeit-verify-tmp.XXXXXX)"
cleanup() {
  if [ -d "$RUN_DIR" ]; then
    "$VERIFY_BIN" cleanup --run-dir "$RUN_DIR" >/dev/null 2>&1 || true
  fi
  rm -rf "$TMP_OUT"
}
trap cleanup EXIT

cd "$REPO_ROOT"

echo "=== 0. Launch + Doctor ==="
"$VERIFY_BIN" launch --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/launch.json"
PID="$(jq -r '.pid' "$EVIDENCE_DIR/launch.json")"
URL="$(jq -r '.url' "$EVIDENCE_DIR/launch.json")"
BIN_SHA="$(jq -r '.binary_fixture_sha256' "$RUN_DIR/meta.json")"
BK_SHA="$(jq -r '.backup_fixture_sha256' "$RUN_DIR/meta.json")"
echo "Launched PID=$PID URL=$URL"
"$VERIFY_BIN" doctor --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/doctor.json"
jq -e '.healthy == true and .checks.module_probe.exported_functions >= 194' "$EVIDENCE_DIR/doctor.json" >/dev/null
echo "PASS Doctor (healthy=true, exported=$(jq -r '.checks.module_probe.exported_functions' "$EVIDENCE_DIR/doctor.json"))"

echo "=== Feature 1: connect-and-multitenant ==="
REQ_BEFORE="$("$VERIFY_BIN" requests --run-dir "$RUN_DIR" | jq 'length')"
"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature connect-https-guard --evidence "$EVIDENCE_DIR/connect-http-reject.json" --command 'Import-Module $env:SNIPEIT_MODULE_PATH -Force; $s = ConvertTo-SecureString "x" -AsPlainText -Force; $m1 = try { Connect-SnipeitPS -url "http://127.0.0.1:8080" -apiKey "x"; throw "UNEXPECTED" } catch { $_.Exception.Message }; $m2 = try { Connect-SnipeitPS -siteCred ([pscredential]::new("http://127.0.0.1:8080", $s)); throw "UNEXPECTED" } catch { $_.Exception.Message }; [pscustomobject]@{ urlErr=$m1; credErr=$m2 } | ConvertTo-Json -Compress' > "$TMP_OUT/f1_http.json"
jq -e '(.urlErr | test("HTTPS"; "i")) and (.credErr | test("HTTPS"; "i"))' "$TMP_OUT/f1_http.json" >/dev/null
"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --since "$REQ_BEFORE" | jq -e 'length == 0' >/dev/null

"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature connect-auth-modes --evidence "$EVIDENCE_DIR/connect-bad-token.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN; $err = try { Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey "wrong-token"; throw "UNEXPECTED" } catch { $_.Exception.Message }; $kept = (Get-SnipeitAsset -asset_tag "AST-SEED-001").asset_tag; [pscustomobject]@{ err=$err; kept=$kept } | ConvertTo-Json -Compress' > "$TMP_OUT/f1_bad.json"
jq -e '(.err | test("401")) and .kept == "AST-SEED-001"' "$TMP_OUT/f1_bad.json" >/dev/null

"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature connect-auth-modes --evidence "$EVIDENCE_DIR/connect-auth-modes.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; $sec = ConvertTo-SecureString $env:SNIPEIT_VERIFY_TOKEN -AsPlainText -Force; Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN; $plain = (Get-SnipeitAsset -asset_tag "AST-SEED-001").asset_tag; Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -secureApiKey $sec; $secure = (Get-SnipeitAsset -asset_tag "AST-SEED-001").asset_tag; Connect-SnipeitPS -siteCred ([pscredential]::new($env:SNIPEIT_VERIFY_URL, $sec)); $cred = (Get-SnipeitAsset -asset_tag "AST-SEED-001").asset_tag; Set-SnipeitInfo -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN -WarningVariable w -WarningAction SilentlyContinue; $compat = (Get-SnipeitAsset -asset_tag "AST-SEED-001").asset_tag; [pscustomobject]@{ plain=$plain; secure=$secure; cred=$cred; compat=$compat; warned=($w.Count -ge 1) } | ConvertTo-Json -Compress' > "$TMP_OUT/f1_modes.json"
jq -e '.plain == "AST-SEED-001" and .secure == "AST-SEED-001" and .cred == "AST-SEED-001" and .compat == "AST-SEED-001" and .warned == true' "$TMP_OUT/f1_modes.json" >/dev/null

"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature connect-multitenant --evidence "$EVIDENCE_DIR/connect-multitenant.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; $k1 = ConvertTo-SecureString $env:SNIPEIT_VERIFY_TOKEN -AsPlainText -Force; $k2 = ConvertTo-SecureString $env:SNIPEIT_VERIFY_TOKEN_SECONDARY -AsPlainText -Force; $s1 = [SnipeitSession]::new($env:SNIPEIT_VERIFY_URL, $k1); $s2 = [SnipeitSession]::new($env:SNIPEIT_VERIFY_URL, $k2); $t1 = @((Get-SnipeitAsset -Session $s1).asset_tag); $t2 = @((Get-SnipeitAsset -Session $s2).asset_tag); $s2.Clear(); [pscustomobject]@{ tenant1=$t1; tenant2=$t2; clearedUrl=([string]::IsNullOrEmpty($s2.Url)) } | ConvertTo-Json -Compress' > "$TMP_OUT/f1_mt.json"
jq -e '.tenant1 == ["AST-SEED-001"] and .tenant2 == ["BETA-001"] and .clearedUrl == true' "$TMP_OUT/f1_mt.json" >/dev/null

"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature connect-help --evidence "$EVIDENCE_DIR/connect-help.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; $h = Get-Help Connect-SnipeitPS; $about = Get-Help about_SnipeitPS; [pscustomobject]@{ name=$h.Name; synopsis=$h.Synopsis.Trim(); aboutLen=([string]$about).Length } | ConvertTo-Json -Compress' > "$TMP_OUT/f1_help.json"
jq -e '.name == "Connect-SnipeitPS" and (.synopsis | length > 0) and (.aboutLen > 0)' "$TMP_OUT/f1_help.json" >/dev/null

"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --evidence "$EVIDENCE_DIR/connect-requests.json" > "$TMP_OUT/f1_reqs.json"
jq -e 'any(.[]; .tenant == "primary") and any(.[]; .tenant == "secondary") and any(.[]; .tenant == "unauthorized" and .status == 401)' "$TMP_OUT/f1_reqs.json" >/dev/null
echo "PASS Feature 1: connect-and-multitenant"

echo "=== Feature 2: asset-lifecycle-and-sync ==="
"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature asset-format --evidence "$EVIDENCE_DIR/asset-format.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN; $a = Get-SnipeitAsset -asset_tag "AST-SEED-001"; [pscustomobject]@{ type=$a.PSTypeNames[0]; table=($a | Format-Table | Out-String).Trim() } | ConvertTo-Json -Compress' > "$TMP_OUT/f2_fmt.json"
jq -e '.type == "SnipeitPS.Asset" and (.table | contains("AssetTag")) and (.table | contains("Model")) and (.table | contains("ThinkPad X1 Carbon")) and (.table | contains("Ready to Deploy"))' "$TMP_OUT/f2_fmt.json" >/dev/null

"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature asset-crud-pipeline-bulk --evidence "$EVIDENCE_DIR/asset-crud-bulk.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN; $created = New-SnipeitAsset -asset_tag "VERIFY-CRUD-01" -name "Edge Router" -model_id 11 -status_id 1 -rtd_location_id 20 -notes "v1" -Confirm:$false; $updated = Get-SnipeitAsset -asset_tag "VERIFY-CRUD-01" | Set-SnipeitAsset -notes "v2" -Confirm:$false; $null = Set-SnipeitAssetOwner -id $created.id -assigned_id 100 -checkout_to_type user -Confirm:$false; $piped = @(Get-SnipeitUser -username "alovelace" | Get-SnipeitAsset); $bulkRes = $piped | Update-SnipeitAssetBulk -notes "bulk-v3" -Confirm:$false; $afterBulk = Get-SnipeitAsset -asset_tag "VERIFY-CRUD-01"; $null = Reset-SnipeitAssetOwner -id $created.id -Confirm:$false; $delRes = Get-SnipeitAsset -asset_tag "VERIFY-CRUD-01" | Remove-SnipeitAssetBulk -Confirm:$false; [pscustomobject]@{ id=$created.id; updatedNotes=$updated.notes; pipedTags=@($piped.asset_tag); bulkStatus=$bulkRes.status; notesAfterBulk=$afterBulk.notes; delStatus=$delRes.status; delType=$delRes.PSTypeNames[0] } | ConvertTo-Json -Compress' > "$TMP_OUT/f2_crud.json"
jq -e '.updatedNotes == "v2" and .pipedTags == ["VERIFY-CRUD-01"] and .bulkStatus == "success" and .notesAfterBulk == "bulk-v3" and .delStatus == "success" and .delType == "SnipeitPS.AssetBulkDeleteResult"' "$TMP_OUT/f2_crud.json" >/dev/null

BEFORE_WI="$("$VERIFY_BIN" requests --run-dir "$RUN_DIR" | jq 'length')"
"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature asset-sync-whatif --evidence "$EVIDENCE_DIR/asset-sync-whatif.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN; Sync-SnipeitAsset -asset_tag "VERIFY-SYNC-01" -name "Core Switch" -model_id 11 -status_id 1 -location_id 20 -Ensure Present -WhatIf' | grep -q "What if:"
"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --since "$BEFORE_WI" | jq -e '[.[] | select(.method != "GET")] | length == 0' >/dev/null

"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature asset-sync-present --evidence "$EVIDENCE_DIR/asset-sync-create.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN; Sync-SnipeitAsset -asset_tag "VERIFY-SYNC-01" -name "Core Switch" -model_id 11 -status_id 1 -location_id 20 -notes "Initial" -Ensure Present -Confirm:$false | Select-Object id, asset_tag, name, notes | ConvertTo-Json -Compress' > "$TMP_OUT/f2_create.json"
jq -e '.asset_tag == "VERIFY-SYNC-01" and .name == "Core Switch" and (.id > 0)' "$TMP_OUT/f2_create.json" >/dev/null

BEFORE_NOOP="$("$VERIFY_BIN" requests --run-dir "$RUN_DIR" | jq 'length')"
"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature asset-sync-present --evidence "$EVIDENCE_DIR/asset-sync-noop.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN; Sync-SnipeitAsset -asset_tag "VERIFY-SYNC-01" -name "Core Switch" -model_id 11 -status_id 1 -location_id 20 -notes "Initial" -Ensure Present -Confirm:$false | Select-Object id, asset_tag, name, notes | ConvertTo-Json -Compress' > "$TMP_OUT/f2_noop.json"
"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --since "$BEFORE_NOOP" | jq -e 'length == 2 and ([.[] | select(.method != "GET")] | length == 0) and any(.[]; .path == "/api/v1/statuslabels") and any(.[]; .path == "/api/v1/hardware/bytag/VERIFY-SYNC-01")' >/dev/null

BEFORE_DRIFT="$("$VERIFY_BIN" requests --run-dir "$RUN_DIR" | jq 'length')"
"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature asset-sync-present --evidence "$EVIDENCE_DIR/asset-sync-drift.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN; Sync-SnipeitAsset -asset_tag "VERIFY-SYNC-01" -name "Core Switch v2" -model_id 11 -status_id 1 -location_id 20 -notes "Drifted" -Ensure Present -Confirm:$false | Select-Object id, asset_tag, name, notes | ConvertTo-Json -Compress' > "$TMP_OUT/f2_drift.json"
"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --since "$BEFORE_DRIFT" | jq -e 'any(.[]; .method == "PATCH" and (.path | test("^/api/v1/hardware/[0-9]+$")) and ((.body_keys | sort) == ["name", "notes"]))' >/dev/null
"$VERIFY_BIN" state --run-dir "$RUN_DIR" --tenant primary --evidence "$EVIDENCE_DIR/asset-state-after-drift.json" | jq -e 'any(.hardware[]; .asset_tag == "VERIFY-SYNC-01" and .name == "Core Switch v2" and .notes == "Drifted")' >/dev/null

BEFORE_ABS="$("$VERIFY_BIN" requests --run-dir "$RUN_DIR" | jq 'length')"
"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature asset-sync-absent --evidence "$EVIDENCE_DIR/asset-sync-absent.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN; $a = Get-SnipeitAsset -asset_tag "VERIFY-SYNC-01"; $null = Set-SnipeitAssetOwner -id $a.id -assigned_id 100 -checkout_to_type user -Confirm:$false; Sync-SnipeitAsset -asset_tag "VERIFY-SYNC-01" -Ensure Absent -Confirm:$false' >/dev/null
BEFORE_ABS2="$("$VERIFY_BIN" requests --run-dir "$RUN_DIR" | jq 'length')"
"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" --feature asset-sync-absent --evidence "$EVIDENCE_DIR/asset-sync-absent-noop.json" --command '$ErrorActionPreference="Stop"; Import-Module $env:SNIPEIT_MODULE_PATH -Force; Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN; Sync-SnipeitAsset -asset_tag "VERIFY-SYNC-01" -Ensure Absent -Confirm:$false' >/dev/null
"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --since "$BEFORE_ABS" --evidence "$EVIDENCE_DIR/asset-absent-requests.json" > "$TMP_OUT/f2_abs_reqs.json"
"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --since "$BEFORE_ABS2" | jq -e '[.[] | select(.method == "DELETE")] | length == 0' >/dev/null
jq -e 'any(.[]; .method == "POST" and (.path | endswith("/checkin"))) and any(.[]; .method == "GET" and (.path | test("^/api/v1/hardware/[0-9]+$")) and (.query | contains("components=true"))) and any(.[]; .method == "DELETE" and (.path | test("^/api/v1/hardware/[0-9]+$")))' "$TMP_OUT/f2_abs_reqs.json" >/dev/null
"$VERIFY_BIN" state --run-dir "$RUN_DIR" --tenant primary --evidence "$EVIDENCE_DIR/asset-state-after-delete.json" | jq -e '[.hardware[].asset_tag] == ["AST-SEED-001"]' >/dev/null
echo "PASS Feature 2: asset-lifecycle-and-sync"

echo "=== Feature 3: tab-completion-and-cache ==="
BEFORE_TAB="$("$VERIFY_BIN" requests --run-dir "$RUN_DIR" | jq 'length')"
"$VERIFY_BIN" pwsh --run-dir "$RUN_DIR" \
  --feature tab-completion-and-cache \
  --evidence "$EVIDENCE_DIR/tab-completion.json" \
  --command '
    $ErrorActionPreference = "Stop"
    Import-Module $env:SNIPEIT_MODULE_PATH -Force
    $cmdM = "New-SnipeitAsset -name Workstation-01 -model_id Think"
    $disc = @((TabExpansion2 -inputScript $cmdM -cursorColumn $cmdM.Length).CompletionMatches).Count
    $s1 = [SnipeitSession]::new($env:SNIPEIT_VERIFY_URL, (ConvertTo-SecureString $env:SNIPEIT_VERIFY_TOKEN -AsPlainText -Force))
    $s2 = [SnipeitSession]::new($env:SNIPEIT_VERIFY_URL, (ConvertTo-SecureString $env:SNIPEIT_VERIFY_TOKEN_SECONDARY -AsPlainText -Force))
    $c1m = "New-SnipeitAsset -Session `$s1 -model_id Think"
    $c2t = "Get-SnipeitAsset -Session `$s2 -model_id Think"
    $c2s = "Set-SnipeitAsset -Session `$s2 -id 1 -model_id Sec"
    $s1First = @((TabExpansion2 -inputScript $c1m -cursorColumn $c1m.Length).CompletionMatches | Select-Object CompletionText, ListItemText, ToolTip)
    $s2Think = @((TabExpansion2 -inputScript $c2t -cursorColumn $c2t.Length).CompletionMatches | ForEach-Object CompletionText)
    $s2Sec   = @((TabExpansion2 -inputScript $c2s -cursorColumn $c2s.Length).CompletionMatches | ForEach-Object CompletionText)
    $s1Hit   = @((TabExpansion2 -inputScript $c1m -cursorColumn $c1m.Length).CompletionMatches | ForEach-Object CompletionText)
    Clear-SnipeitCache
    $s2AfterClear = @((TabExpansion2 -inputScript $c2s -cursorColumn $c2s.Length).CompletionMatches | ForEach-Object CompletionText)
    Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN
    $cmdS = "Set-SnipeitAsset -id 1 -status_id Ready"
    $st1 = @((TabExpansion2 -inputScript $cmdS -cursorColumn $cmdS.Length).CompletionMatches | Select-Object CompletionText, ListItemText, ToolTip)
    $st2 = @((TabExpansion2 -inputScript $cmdS -cursorColumn $cmdS.Length).CompletionMatches | ForEach-Object CompletionText)
    Connect-SnipeitPS -url $env:SNIPEIT_VERIFY_URL -apiKey $env:SNIPEIT_VERIFY_TOKEN_SECONDARY
    $stSec = @((TabExpansion2 -inputScript $cmdS -cursorColumn $cmdS.Length).CompletionMatches | Select-Object CompletionText, ListItemText, ToolTip)
    [pscustomobject]@{
      disconnected=$disc; s1_model=$s1First; s2_think=$s2Think; s2_sec=$s2Sec;
      s1_cache_hit=$s1Hit; s2_after_clear=$s2AfterClear;
      primary_status=$st1; primary_status_hit=$st2; secondary_status=$stSec
    } | ConvertTo-Json -Depth 4 -Compress
  ' > "$TMP_OUT/f3.json"
"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --since "$BEFORE_TAB" --evidence "$EVIDENCE_DIR/tab-requests.json" > "$TMP_OUT/f3_reqs.json"
jq -e '
  .disconnected == 0
  and .s1_model[0].CompletionText == "10"
  and .s1_model[0].ListItemText == "10 (ThinkPad X1 Carbon)"
  and .s1_model[0].ToolTip == "ThinkPad X1 Carbon (ID: 10)"
  and .s2_think == []
  and .s2_sec == ["50"]
  and .s1_cache_hit == ["10"]
  and .s2_after_clear == ["50"]
  and .primary_status[0].CompletionText == "1"
  and .primary_status[0].ListItemText == "1 (Ready to Deploy [deployable])"
  and .primary_status[0].ToolTip == "Ready to Deploy [deployable] (ID: 1)"
  and .primary_status_hit == ["1"]
  and .secondary_status[0].ListItemText == "1 (Secondary Ready [deployable])"
' "$TMP_OUT/f3.json" >/dev/null
jq -e '
  ([.[] | select(.path == "/api/v1/models" and .tenant == "primary")] | length == 1)
  and ([.[] | select(.path == "/api/v1/models" and .tenant == "secondary")] | length == 2)
  and ([.[] | select(.path == "/api/v1/statuslabels" and (.query | contains("limit=1") | not) and .tenant == "primary")] | length == 1)
  and ([.[] | select(.path == "/api/v1/statuslabels" and (.query | contains("limit=1") | not) and .tenant == "secondary")] | length == 1)
' "$TMP_OUT/f3_reqs.json" >/dev/null
echo "PASS Feature 3: tab-completion-and-cache"

echo "=== Feature 4: file-download-safety ==="
BEFORE_DL="$("$VERIFY_BIN" requests --run-dir "$RUN_DIR" | jq 'length')"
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
  ' > "$TMP_OUT/f4.out"
grep -q "^What if:" "$TMP_OUT/f4.out"
tail -n 1 "$TMP_OUT/f4.out" > "$TMP_OUT/f4.json"
"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --since "$BEFORE_DL" --evidence "$EVIDENCE_DIR/download-requests.json" > "$TMP_OUT/f4_reqs.json"
jq -e --arg bin "$BIN_SHA" --arg bk "$BK_SHA" '
  .sha1 == $bin and .sha2 == $bin and .sha_bytes == $bin
  and .bk_latest_sha == $bk and .bk_named_sha == $bk
  and .no_clobber_err == "IOException" and .kept_no_force == "KEEP_ME"
  and (.envelope_err_id | startswith("SnipeitApiError,")) and .kept_envelope == "SAFE_ORIGINAL"
  and .redir_blocked == true and .whatif_exists == false and .leftover_temps == 0
' "$TMP_OUT/f4.json" >/dev/null
jq -e '
  ([.[] | select(.path == "/api/v1/hardware/1001/files/5")] | length == 2)
  and any(.[]; .path == "/api/v1/hardware/1001/files/5" and (.query | contains("inline=true")))
  and any(.[]; .path == "/api/v1/hardware/1001/files/999" and .status == 200)
  and any(.[]; .path == "/api/v1/hardware/1001/files/302" and .status == 302)
  and any(.[]; .path == "/api/v1/models/10/files/5" and .status == 200)
  and any(.[]; .path == "/api/v1/settings/backups" and .status == 200)
  and any(.[]; .path == "/api/v1/settings/backups/download/latest" and .status == 200)
  and any(.[]; .path == "/api/v1/settings/backups/download/snipe-it-verify-2026-12-25.zip" and .status == 200)
' "$TMP_OUT/f4_reqs.json" >/dev/null
echo "PASS Feature 4: file-download-safety"

echo "=== Feature 5: mcp-stdio-server (including fail-stop error semantics) ==="
BEFORE_MCP="$("$VERIFY_BIN" requests --run-dir "$RUN_DIR" | jq 'length')"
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
  --message '{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"snipeit_get_asset","arguments":{"asset_tag":"MCP-MISSING-999"}}}' \
  > "$TMP_OUT/f5_ro.json"
"$VERIFY_BIN" requests --run-dir "$RUN_DIR" --since "$BEFORE_MCP" --evidence "$EVIDENCE_DIR/mcp-readonly-requests.json" > "$TMP_OUT/f5_ro_reqs.json"
jq -e '
  (.responses[] | select(.id == 1) | .result.serverInfo.name == "SnipeitPS-MCP-Server")
  and (.responses[] | select(.id == 2) | [.result.tools[].name] == ["snipeit_get_asset", "snipeit_get_user"])
  and (.responses[] | select(.id == 3) | .result.isError == false and (.result.content[0].text | contains("AST-SEED-001")))
  and (.responses[] | select(.id == 4) | .result.isError == false and (.result.content[0].text | contains("alovelace")))
  and (.responses[] | select(.id == 5) | .result.isError == true and (.result.content[0].text | contains("disabled")))
  and (.responses[] | select(.id == 6) | .result.isError == true and (.result.content[0].text | contains("disabled")))
  and (.responses[] | select(.id == 7) | .result.isError == true and (.result.content[0].text | contains("Asset does not exist")))
' "$TMP_OUT/f5_ro.json" >/dev/null
jq -e '[.[] | select(.method != "GET")] | length == 0' "$TMP_OUT/f5_ro_reqs.json" >/dev/null

"$VERIFY_BIN" mcp --run-dir "$RUN_DIR" \
  --enable-writes \
  --feature mcp-write-enabled \
  --evidence "$EVIDENCE_DIR/mcp-writes.json" \
  --message '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}' \
  --message '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"snipeit_create_asset","arguments":{"asset_tag":"MCP-CREATE-01","name":"MCP Direct Asset","model_id":10,"status_id":1}}}' \
  --message '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"snipeit_sync_asset","arguments":{"asset_tag":"MCP-VERIFY-01","name":"MCP Synced Asset","model_id":10,"status_id":1,"Ensure":"Present"}}}' \
  --message '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"snipeit_get_asset","arguments":{"asset_tag":"MCP-VERIFY-01"}}}' \
  --message '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"snipeit_create_asset","arguments":{"asset_tag":"AST-SEED-001","name":"Duplicate Fail","model_id":10,"status_id":1}}}' \
  > "$TMP_OUT/f5_rw.json"
"$VERIFY_BIN" state --run-dir "$RUN_DIR" --tenant primary --evidence "$EVIDENCE_DIR/mcp-state-created.json" > "$TMP_OUT/f5_state_created.json"
jq -e '
  (.responses[] | select(.id == 1) | [.result.tools[].name] | length == 4)
  and (.responses[] | select(.id == 2) | .result.isError == false)
  and (.responses[] | select(.id == 3) | .result.isError == false)
  and (.responses[] | select(.id == 4) | .result.isError == false and (.result.content[0].text | contains("MCP-VERIFY-01")))
  and (.responses[] | select(.id == 5) | .result.isError == true and (.result.content[0].text | contains("already been taken")))
' "$TMP_OUT/f5_rw.json" >/dev/null
jq -e '([.hardware[].asset_tag] | sort) == ["AST-SEED-001", "MCP-CREATE-01", "MCP-VERIFY-01"]' "$TMP_OUT/f5_state_created.json" >/dev/null

"$VERIFY_BIN" mcp --run-dir "$RUN_DIR" \
  --enable-writes \
  --feature mcp-write-enabled \
  --evidence "$EVIDENCE_DIR/mcp-cleanup.json" \
  --message '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"snipeit_sync_asset","arguments":{"asset_tag":"MCP-CREATE-01","Ensure":"Absent"}}}' \
  --message '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"snipeit_sync_asset","arguments":{"asset_tag":"MCP-VERIFY-01","Ensure":"Absent"}}}' \
  > "$TMP_OUT/f5_clean.json"
"$VERIFY_BIN" state --run-dir "$RUN_DIR" --tenant primary --evidence "$EVIDENCE_DIR/mcp-state-cleaned.json" > "$TMP_OUT/f5_state_cleaned.json"
jq -e '[.hardware[].asset_tag] == ["AST-SEED-001"]' "$TMP_OUT/f5_state_cleaned.json" >/dev/null
echo "PASS Feature 5: mcp-stdio-server"

echo "=== Final Cleanup & Post-Cleanup Invariant Verification ==="
"$VERIFY_BIN" cleanup --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/cleanup.json"
if kill -0 "$PID" 2>/dev/null; then
  echo "FAIL: server PID $PID still alive" >&2
  exit 1
fi
if [ -d "$RUN_DIR" ]; then
  echo "FAIL: RUN_DIR $RUN_DIR still exists" >&2
  exit 1
fi
EVIDENCE_COUNT="$(ls -1 "$EVIDENCE_DIR"/*.json | wc -l)"
echo "CLEANUP OK: PID $PID stopped, RUN_DIR deleted, $EVIDENCE_COUNT evidence artifacts preserved in $EVIDENCE_DIR"
