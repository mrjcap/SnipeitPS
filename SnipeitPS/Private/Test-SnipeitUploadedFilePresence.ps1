function Test-SnipeitUploadedFilePresence {
    <#
    .SYNOPSIS
    Checks uploaded file responses for server-reported missing files on disk.

    .DESCRIPTION
    Inspects rows returned from Snipe-IT upload endpoints and emits a warning if any row
    explicitly reports exists_on_disk as false, indicating storage write failure despite
    an uploaded action log entry.

    .PARAMETER Response
    Response object or envelope returned by Send-SnipeitMultipart or Invoke-SnipeitMethod.

    .PARAMETER EntityType
    Snipe-IT entity route segment associated with the upload.

    .PARAMETER EntityId
    Numeric identifier of the parent entity.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [object]$Response,

        [Parameter(Mandatory = $true)]
        [string]$EntityType,

        [Parameter(Mandatory = $true)]
        [int]$EntityId
    )

    if ($null -eq $Response) {
        return
    }

    $rows = $null
    if ($Response -is [System.Collections.IDictionary]) {
        if ($Response.Contains('payload') -and $null -ne $Response['payload']) {
            $payload = $Response['payload']
            if ($payload -is [System.Collections.IDictionary] -and $payload.Contains('rows')) {
                $rows = $payload['rows']
            } elseif ($null -ne $payload.PSObject.Properties['rows']) {
                $rows = $payload.rows
            } else {
                $rows = $payload
            }
        } elseif ($Response.Contains('rows')) {
            $rows = $Response['rows']
        } else {
            $rows = $Response
        }
    } elseif ($null -ne $Response.PSObject.Properties['payload'] -and $null -ne $Response.payload) {
        $payload = $Response.payload
        if ($payload -is [System.Collections.IDictionary] -and $payload.Contains('rows')) {
            $rows = $payload['rows']
        } elseif ($null -ne $payload.PSObject.Properties['rows']) {
            $rows = $payload.rows
        } else {
            $rows = $payload
        }
    } elseif ($null -ne $Response.PSObject.Properties['rows']) {
        $rows = $Response.rows
    } else {
        $rows = $Response
    }

    foreach ($row in @($rows)) {
        if ($null -eq $row) {
            continue
        }

        $hasFlag = $false
        $existsOnDisk = $null
        $fileName = $null
        $fileId = $null

        if ($row -is [System.Collections.IDictionary]) {
            if ($row.Contains('exists_on_disk')) {
                $hasFlag = $true
                $existsOnDisk = $row['exists_on_disk']
            }
            if ($row.Contains('filename')) { $fileName = $row['filename'] }
            if ($row.Contains('id')) { $fileId = $row['id'] }
        } elseif ($null -ne $row.PSObject.Properties['exists_on_disk']) {
            $hasFlag = $true
            $existsOnDisk = $row.exists_on_disk
            if ($null -ne $row.PSObject.Properties['filename']) { $fileName = $row.filename }
            if ($null -ne $row.PSObject.Properties['id']) { $fileId = $row.id }
        }

        if ($hasFlag -and $existsOnDisk -is [bool] -and -not $existsOnDisk) {
            $label = if (-not [string]::IsNullOrWhiteSpace([string]$fileName)) {
                [string]$fileName
            } elseif ($null -ne $fileId) {
                "ID $fileId"
            } else {
                'unknown file'
            }
            Write-Warning "Server logged uploaded file '$label' on $EntityType $EntityId, but reported exists_on_disk = false. Storage write may have failed."
        }
    }
}
