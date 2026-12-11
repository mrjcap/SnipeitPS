<#
.SYNOPSIS
Blocks assigning an archived or undeployable status label to checked-out assets.

.DESCRIPTION
Fetches the target status label via GET /api/v1/statuslabels/{id}. When the label type
is archived or undeployable, immediately rejects requests that assign or check out assets
in the same operation (-AssigningInRequest), or inspects each target asset via
GET /api/v1/hardware/{id} and throws if any asset has a non-null assigned_to target or
if a lookup fails.

.PARAMETER StatusId
Numeric ID of the target status label.

.PARAMETER AssetIds
One or more asset IDs being moved to StatusId when not checking out in the same request.

.PARAMETER AssigningInRequest
Indicates the same request is checking out or assigning asset(s), making archived or
undeployable status labels unconditionally forbidden even for currently unassigned assets.

.PARAMETER Session
Optional custom SnipeitSession instance.
#>
function Assert-SnipeitAssetUnassignedForStatus {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [int]$StatusId,

        [Parameter(Mandatory = $false)]
        [int[]]$AssetIds = @(),

        [Parameter(Mandatory = $false)]
        [switch]$AssigningInRequest,

        [Parameter(Mandatory = $false)]
        [object]$Session
    )

    if ($StatusId -lt 1) {
        throw [System.ArgumentOutOfRangeException]::new('StatusId', 'StatusId must be a positive integer.')
    }

    $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
    $status = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/statuslabels/{id}" -PathParameter @{ id = $StatusId } -Method GET -Session $effectiveSession -ErrorAction Stop
    if ($null -eq $status) {
        throw [System.InvalidOperationException]::new("Could not read status label $StatusId during pre-flight verification. Set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
    }

    $statusType = if ($status -is [System.Collections.IDictionary]) {
        if ($status.Contains('type')) { [string]$status['type'] } else { $null }
    }
    elseif ($null -ne $status.PSObject.Properties['type']) {
        [string]$status.type
    }
    else {
        $null
    }

    if ($statusType -notin @('archived', 'undeployable')) {
        return
    }

    if ($AssigningInRequest) {
        throw [System.InvalidOperationException]::new("Cannot check out or assign asset(s) while setting '$statusType' status label ID $StatusId. Use a deployable status label or set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
    }

    foreach ($assetId in $AssetIds) {
        $asset = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/hardware/{id}" -PathParameter @{ id = $assetId } -Method GET -Session $effectiveSession -ErrorAction Stop
        if ($null -eq $asset) {
            throw [System.InvalidOperationException]::new("Could not read asset $assetId during status pre-flight verification. Set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
        }
        $assignedTo = if ($asset -is [System.Collections.IDictionary]) {
            if ($asset.Contains('assigned_to')) { $asset['assigned_to'] } else { $null }
        }
        elseif ($null -ne $asset.PSObject.Properties['assigned_to']) {
            $asset.assigned_to
        }
        else {
            $null
        }
        if ($null -ne $assignedTo) {
            throw [System.InvalidOperationException]::new("Asset ID $assetId is currently checked out and cannot be assigned '$statusType' status label ID $StatusId. Check the asset in first or set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
        }
    }
}
