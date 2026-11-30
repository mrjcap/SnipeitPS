<#
.SYNOPSIS
Blocks assigning an archived or undeployable status label to checked-out assets.

.DESCRIPTION
Fetches the target status label via GET /api/v1/statuslabels/{id}. When the label type
is archived or undeployable, inspects each target asset via GET /api/v1/hardware/{id}
and throws if any asset has a non-null assigned_to target or if a lookup fails.

.PARAMETER StatusId
Numeric ID of the target status label.

.PARAMETER AssetIds
One or more asset IDs being moved to StatusId.

.PARAMETER Session
Optional custom SnipeitSession instance.
#>
function Assert-SnipeitAssetUnassignedForStatus {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [int]$StatusId,

        [Parameter(Mandatory = $true)]
        [int[]]$AssetIds,

        [Parameter(Mandatory = $false)]
        [object]$Session
    )

    $status = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/statuslabels/{id}" -PathParameter @{ id = $StatusId } -Method GET -Session $Session -ErrorAction Stop
    if ($null -eq $status) {
        throw [System.InvalidOperationException]::new("Could not read status label $StatusId during pre-flight verification. Set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
    }

    $statusType = if ($status -is [System.Collections.IDictionary]) {
        if ($status.Contains('type')) { [string]$status['type'] } else { $null }
    } elseif ($null -ne $status.PSObject.Properties['type']) {
        [string]$status.type
    } else {
        $null
    }

    if ($statusType -notin @('archived', 'undeployable')) {
        return
    }

    foreach ($assetId in $AssetIds) {
        $asset = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/hardware/{id}" -PathParameter @{ id = $assetId } -Method GET -Session $Session -ErrorAction Stop
        if ($null -eq $asset) {
            throw [System.InvalidOperationException]::new("Could not read asset $assetId during status pre-flight verification. Set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
        }
        $assignedTo = if ($asset -is [System.Collections.IDictionary]) {
            if ($asset.Contains('assigned_to')) { $asset['assigned_to'] } else { $null }
        } elseif ($null -ne $asset.PSObject.Properties['assigned_to']) {
            $asset.assigned_to
        } else {
            $null
        }
        if ($null -ne $assignedTo) {
            throw [System.InvalidOperationException]::new("Asset ID $assetId is currently checked out and cannot be assigned '$statusType' status label ID $StatusId. Check the asset in first or set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
        }
    }
}
