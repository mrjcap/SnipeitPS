<#
.SYNOPSIS
Validates uploaded file responses for silent server storage failures or hidden rows.

.DESCRIPTION
Inspects Snipe-IT upload responses for rows where exists_on_disk is explicitly false on
non-audit entity types, and warns when a successful upload returns zero visible rows.

.PARAMETER Result
Response object returned from an upload call.

.PARAMETER EntityType
Target entity type string (for example hardware, models, users, audits).

.PARAMETER ExpectedCount
Number of local files submitted in the upload request.
#>
function Test-SnipeitUploadResult {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [object]$Result,

        [Parameter(Mandatory = $true)]
        [string]$EntityType,

        [Parameter(Mandatory = $false)]
        [int]$ExpectedCount = 1
    )

    if ($null -eq $Result) {
        return
    }

    $getKey = {
        param([object]$obj, [string]$key)
        if ($null -eq $obj) { return $null }
        if ($obj -is [System.Collections.IDictionary]) {
            if ($null -ne $obj.PSObject.Methods['ContainsKey']) {
                if ($obj.ContainsKey($key)) { return @{ Found = $true; Value = $obj[$key] } }
            }
            elseif ($obj.Contains($key)) {
                return @{ Found = $true; Value = $obj[$key] }
            }
            return @{ Found = $false; Value = $null }
        }
        $prop = $obj.PSObject.Properties[$key]
        if ($null -ne $prop) { return @{ Found = $true; Value = $prop.Value } }
        return @{ Found = $false; Value = $null }
    }

    $statusInfo = & $getKey $Result 'status'
    $payloadInfo = & $getKey $Result 'payload'
    $status = $statusInfo.Value
    $payload = $payloadInfo.Value

    $rows = $null
    $total = $null
    $container = if ($null -ne $payload) { $payload } else { $Result }
    $rowsInfo = & $getKey $container 'rows'
    $totalInfo = & $getKey $container 'total'
    if ($rowsInfo.Found) { $rows = $rowsInfo.Value }
    if ($totalInfo.Found) { $total = $totalInfo.Value }

    if ($status -eq 'success' -and $ExpectedCount -gt 0 -and $null -ne $total -and [int]$total -eq 0) {
        Write-Warning "Snipe-IT reported upload success for '$EntityType' but returned 0 visible file rows (under FMCS, files uploaded to soft-deleted users are hidden from show/delete)."
    }

    if ($EntityType -eq 'audits') {
        return
    }

    $candidates = if ($null -ne $rows) {
        @($rows)
    }
    elseif ($payloadInfo.Found -and $null -ne $payload) {
        @($payload)
    }
    else {
        @($Result)
    }
    $missingDisk = [System.Collections.Generic.List[string]]::new()
    foreach ($row in $candidates) {
        if ($null -eq $row) { continue }
        $flagInfo = & $getKey $row 'exists_on_disk'
        if ($flagInfo.Found -and $flagInfo.Value -eq $false) {
            $idInfo = & $getKey $row 'id'
            $fileInfo = & $getKey $row 'filename'
            $rowId = if ($idInfo.Found) { $idInfo.Value } else { 'unknown' }
            $rowFile = if ($fileInfo.Found) { $fileInfo.Value } else { '' }
            $missingDisk.Add("id=$rowId ($rowFile)")
        }
    }

    if ($missingDisk.Count -gt 0) {
        $details = $missingDisk -join ', '
        $err = [System.Management.Automation.ErrorRecord]::new(
            [System.IO.IOException]::new("Snipe-IT logged the upload as successful, but exists_on_disk is false for: $details. Server disk or object storage write failed."),
            'SnipeitUploadStorageError',
            [System.Management.Automation.ErrorCategory]::InvalidResult,
            $Result
        )
        $PSCmdlet.ThrowTerminatingError($err)
    }
}
