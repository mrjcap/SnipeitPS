<#
.SYNOPSIS
Verifies that checking out source asset(s) to a target asset will not form an assignment cycle.

.DESCRIPTION
Walks the target asset's parent chain via GET /api/v1/hardware/{id} while assigned_to.type is 'asset'
and throws an InvalidOperationException if any source asset ID appears in the ancestry, if a lookup fails,
or if the chain exceeds the traversal depth limit.

.PARAMETER SourceAssetIds
Array of asset IDs being checked out.

.PARAMETER TargetAssetId
Destination parent asset ID.

.PARAMETER Session
Optional custom SnipeitSession instance.
#>
function Assert-SnipeitAssetNoCycle {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [int[]]$SourceAssetIds,

        [Parameter(Mandatory = $true)]
        [int]$TargetAssetId,

        [Parameter(Mandatory = $false)]
        [object]$Session
    )

    if ($TargetAssetId -lt 1) {
        throw [System.ArgumentOutOfRangeException]::new('TargetAssetId', 'TargetAssetId must be a positive integer.')
    }

    $sourceSet = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($srcId in $SourceAssetIds) {
        [void]$sourceSet.Add($srcId)
    }

    if ($sourceSet.Contains($TargetAssetId)) {
        throw [System.InvalidOperationException]::new("Cannot check out asset $TargetAssetId to itself.")
    }

    $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
    $visited = [System.Collections.Generic.HashSet[int]]::new()
    $cursorId = $TargetAssetId
    $maxDepth = 100
    $depth = 0
    $terminated = $false

    while ($cursorId -gt 0 -and $depth -lt $maxDepth) {
        if (-not $visited.Add($cursorId)) {
            throw [System.InvalidOperationException]::new("Detected an existing circular asset assignment chain involving asset $cursorId.")
        }
        $targetAsset = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/hardware/{id}" -PathParameter @{ id = $cursorId } -Method GET -Session $effectiveSession -ErrorAction Stop
        if ($null -eq $targetAsset) {
            throw [System.InvalidOperationException]::new("Could not read asset $cursorId while checking the assignment chain.")
        }
        $assigned = if ($targetAsset -is [System.Collections.IDictionary]) {
            if ($targetAsset.Contains('assigned_to')) { $targetAsset['assigned_to'] } else { $null }
        }
        elseif ($null -ne $targetAsset.PSObject.Properties['assigned_to']) {
            $targetAsset.assigned_to
        }
        else {
            $null
        }
        if ($null -eq $assigned) {
            $terminated = $true
            break
        }
        $assignedIsDict = $assigned -is [System.Collections.IDictionary]
        $assignedType = if ($assignedIsDict) {
            if ($assigned.Contains('type')) { [string]$assigned['type'] } else { '' }
        }
        elseif ($null -ne $assigned.PSObject.Properties['type']) {
            [string]$assigned.type
        }
        else {
            ''
        }
        $assignedIdRaw = if ($assignedIsDict) {
            if ($assigned.Contains('id')) { $assigned['id'] } else { $null }
        }
        elseif ($null -ne $assigned.PSObject.Properties['id']) {
            $assigned.id
        }
        else {
            $null
        }
        if ($assignedType -ne 'asset') {
            $terminated = $true
            break
        }
        $parentId = 0
        if ($null -eq $assignedIdRaw -or $assignedIdRaw -is [bool] -or
            -not [int]::TryParse([System.Convert]::ToString($assignedIdRaw, [System.Globalization.CultureInfo]::InvariantCulture), [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parentId) -or
            $parentId -lt 1) {
            throw [System.InvalidOperationException]::new("Asset $cursorId reported an asset assignment without a valid parent asset ID; aborting cycle verification.")
        }
        if ($sourceSet.Contains($parentId)) {
            throw [System.InvalidOperationException]::new("Checking out asset $parentId to asset $TargetAssetId would create a circular asset assignment loop.")
        }
        $cursorId = $parentId
        $depth++
    }

    if (-not $terminated) {
        throw [System.InvalidOperationException]::new("Asset assignment ancestry starting at asset $TargetAssetId exceeded the maximum traversal depth of $maxDepth; aborting to prevent an unverified cycle.")
    }
}
