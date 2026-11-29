function Test-SnipeitActiveFileForDelete {
    <#
    .SYNOPSIS
    Validates that a file attachment is active and safe to delete through the given route.

    .DESCRIPTION
    Queries active attachments for the parent entity via Get-SnipeitFile -All. Fails if FileId
    is not active (preventing duplicate upload-deleted audit rows) or if an assets/hardware
    route attempts to delete an audits-{id}-* file (which would orphan bytes in private_uploads/audits/).

    .PARAMETER EntityType
    Snipe-IT entity route segment (for example hardware, assets, models).

    .PARAMETER ParentId
    Numeric identifier of the parent entity.

    .PARAMETER FileId
    Numeric identifier of the file attachment to delete.

    .PARAMETER CachedFiles
    Optional pre-fetched active file list for ParentId to avoid repeated GET calls across multiple file IDs.

    .PARAMETER Session
    Optional custom SnipeitSession instance.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$EntityType,

        [Parameter(Mandatory = $true)]
        [int]$ParentId,

        [Parameter(Mandatory = $true)]
        [int]$FileId,

        [Parameter(Mandatory = $false)]
        [object[]]$CachedFiles,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session
    )

    $activeFiles = if ($PSBoundParameters.ContainsKey('CachedFiles')) {
        @($CachedFiles)
    } else {
        @(Get-SnipeitFile -EntityType $EntityType -id $ParentId -All -Session $Session -ErrorAction Stop)
    }

    $matched = $null
    foreach ($fileRow in $activeFiles) {
        if ($null -eq $fileRow) { continue }
        $rawId = if ($fileRow -is [System.Collections.IDictionary]) {
            if ($fileRow.Contains('id')) { $fileRow['id'] } else { $null }
        } elseif ($null -ne $fileRow.PSObject.Properties['id']) {
            $fileRow.id
        } else {
            $null
        }
        $parsedId = 0
        if ($null -ne $rawId -and [int]::TryParse([string]$rawId, [ref]$parsedId) -and $parsedId -eq $FileId) {
            $matched = $fileRow
            break
        }
    }

    if ($null -eq $matched) {
        throw [System.InvalidOperationException]::new("File ID $FileId is not an active upload on $EntityType $ParentId (already deleted or invalid). Use -SkipPreFlight to bypass.")
    }

    if ($EntityType -in @('assets', 'hardware')) {
        $fileName = if ($matched -is [System.Collections.IDictionary]) {
            if ($matched.Contains('filename')) { [string]$matched['filename'] } else { $null }
        } elseif ($null -ne $matched.PSObject.Properties['filename']) {
            [string]$matched.filename
        } else {
            $null
        }

        if (-not [string]::IsNullOrWhiteSpace($fileName) -and $fileName -like "audits-$ParentId-*") {
            throw [System.InvalidOperationException]::new("File ID $FileId ('$fileName') is an audit upload stored under private_uploads/audits/; deleting it via the $EntityType route leaves orphaned bytes on disk on unpatched servers. Use -SkipPreFlight to bypass.")
        }
    }
}
