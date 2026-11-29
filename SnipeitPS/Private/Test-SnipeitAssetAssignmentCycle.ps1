function Test-SnipeitAssetAssignmentCycle {
    <#
    .SYNOPSIS
    Detects circular asset-to-asset checkout chains before assignment.

    .DESCRIPTION
    Walks the assigned_to ancestor chain starting at TargetAssetId via GET /api/v1/hardware/{id}
    up to MaxDepth hops, tracking visited IDs. Throws an InvalidOperationException if any source
    asset ID or asset tag appears in the ancestor chain.

    .PARAMETER TargetAssetId
    Numeric ID of the target asset receiving the checkout.

    .PARAMETER SourceAssetIds
    Optional source asset IDs being checked out to TargetAssetId.

    .PARAMETER SourceAssetTags
    Optional source asset tags being checked out to TargetAssetId.

    .PARAMETER MaxDepth
    Maximum ancestor chain hops to inspect. Defaults to 32.

    .PARAMETER Session
    Optional custom SnipeitSession instance.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [int]$TargetAssetId,

        [Parameter(Mandatory = $false)]
        [int[]]$SourceAssetIds,

        [Parameter(Mandatory = $false)]
        [string[]]$SourceAssetTags,

        [Parameter(Mandatory = $false)]
        [ValidateRange(1, 256)]
        [int]$MaxDepth = 32,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session
    )

    $sourceIdSet = [System.Collections.Generic.HashSet[int]]::new()
    if ($null -ne $SourceAssetIds) {
        foreach ($sid in $SourceAssetIds) {
            [void]$sourceIdSet.Add($sid)
        }
    }

    $sourceTagSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    if ($null -ne $SourceAssetTags) {
        foreach ($stag in $SourceAssetTags) {
            if (-not [string]::IsNullOrWhiteSpace($stag)) {
                [void]$sourceTagSet.Add($stag)
            }
        }
    }

    $visited = [System.Collections.Generic.HashSet[int]]::new()
    $cursorId = $TargetAssetId
    $hops = 0
    $terminatedNormally = $false

    while ($hops -lt $MaxDepth -and $cursorId -gt 0) {
        if (-not $visited.Add($cursorId)) {
            $terminatedNormally = $true
            break
        }
        $hops++
        $asset = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/hardware/{id}" -PathParameter @{ id = $cursorId } -Method GET -Session $Session -ErrorAction Stop
        if ($null -eq $asset) {
            $terminatedNormally = $true
            break
        }

        $assetTag = if ($asset -is [System.Collections.IDictionary]) {
            if ($asset.Contains('asset_tag')) { [string]$asset['asset_tag'] } else { $null }
        } elseif ($null -ne $asset.PSObject.Properties['asset_tag']) {
            [string]$asset.asset_tag
        } else {
            $null
        }

        if (-not [string]::IsNullOrWhiteSpace($assetTag)) {
            $decodedTag = [System.Net.WebUtility]::HtmlDecode($assetTag)
            if ($sourceTagSet.Contains($decodedTag)) {
                throw [System.InvalidOperationException]::new("Assigning asset tag '$decodedTag' to asset ID $TargetAssetId would create a circular asset assignment chain. Use -SkipPreFlight to bypass.")
            }
        }

        $assignedTo = if ($asset -is [System.Collections.IDictionary]) {
            if ($asset.Contains('assigned_to')) { $asset['assigned_to'] } else { $null }
        } elseif ($null -ne $asset.PSObject.Properties['assigned_to']) {
            $asset.assigned_to
        } else {
            $null
        }

        if ($null -eq $assignedTo) {
            $terminatedNormally = $true
            break
        }

        $assignedType = if ($assignedTo -is [System.Collections.IDictionary]) {
            if ($assignedTo.Contains('type')) { [string]$assignedTo['type'] } else { $null }
        } elseif ($null -ne $assignedTo.PSObject.Properties['type']) {
            [string]$assignedTo.type
        } else {
            $null
        }

        if ($assignedType -ne 'asset') {
            $terminatedNormally = $true
            break
        }

        $rawNextId = if ($assignedTo -is [System.Collections.IDictionary]) {
            if ($assignedTo.Contains('id')) { $assignedTo['id'] } else { $null }
        } elseif ($null -ne $assignedTo.PSObject.Properties['id']) {
            $assignedTo.id
        } else {
            $null
        }

        $nextId = 0
        if ($null -eq $rawNextId -or -not [int]::TryParse([string]$rawNextId, [ref]$nextId) -or $nextId -lt 1) {
            $terminatedNormally = $true
            break
        }

        if ($sourceIdSet.Contains($nextId)) {
            throw [System.InvalidOperationException]::new("Assigning asset ID $nextId to asset ID $TargetAssetId would create a circular asset assignment chain. Use -SkipPreFlight to bypass.")
        }

        $cursorId = $nextId
    }

    if (-not $terminatedNormally -and $cursorId -gt 0 -and -not $visited.Contains($cursorId)) {
        throw [System.InvalidOperationException]::new("Asset assignment ancestor walk for target asset ID $TargetAssetId exceeded MaxDepth ($MaxDepth) with unexplored ancestors remaining. Inspect the assignment chain or use -SkipPreFlight to bypass.")
    }
}
