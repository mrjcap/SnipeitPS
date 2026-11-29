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

    $sourceSet = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($srcId in $SourceAssetIds) {
        [void]$sourceSet.Add($srcId)
    }

    if ($sourceSet.Contains($TargetAssetId)) {
        throw [System.InvalidOperationException]::new("Cannot check out asset $TargetAssetId to itself.")
    }

    $visited = [System.Collections.Generic.HashSet[int]]::new()
    $cursorId = $TargetAssetId
    $maxDepth = 100
    $depth = 0
    $terminated = $false

    while ($cursorId -gt 0 -and $depth -lt $maxDepth) {
        if (-not $visited.Add($cursorId)) {
            throw [System.InvalidOperationException]::new("Detected an existing circular asset assignment chain involving asset $cursorId.")
        }
        $targetAsset = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/hardware/{id}" -PathParameter @{ id = $cursorId } -Method GET -Session $Session -ErrorAction Stop
        if ($null -eq $targetAsset) {
            throw [System.InvalidOperationException]::new("Could not read asset $cursorId while checking the assignment chain.")
        }
        if (-not $targetAsset.PSObject.Properties['assigned_to'] -or $null -eq $targetAsset.assigned_to) {
            $terminated = $true
            break
        }
        $assigned = $targetAsset.assigned_to
        $assignedType = if ($assigned.PSObject.Properties['type']) { [string]$assigned.type } else { '' }
        if ($assignedType -ne 'asset' -or -not $assigned.PSObject.Properties['id'] -or $null -eq $assigned.id) {
            $terminated = $true
            break
        }
        $parentId = [int]$assigned.id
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
