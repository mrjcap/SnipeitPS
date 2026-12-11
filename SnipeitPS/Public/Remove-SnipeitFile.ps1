<#
.SYNOPSIS
Removes a file attachment from an entity in Snipe-IT.

.DESCRIPTION
Deletes a file attachment from an allowlisted Snipe-IT entity. Note that audits files cannot be deleted
by the API and audits is excluded from the allowed entity types.

.PARAMETER EntityType
The type of object to remove the file from. Supported types:
accessories, assets, components, consumables, hardware, licenses, locations,
maintenances, models, suppliers, users, companies, departments.

.PARAMETER id
ID(s) of the parent entity. Accepts pipeline input by property name.

.PARAMETER file_id
ID(s) of the file to remove. Accepts pipeline input by property name.

.PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS
System.Management.Automation.PSCustomObject

.EXAMPLE
Remove-SnipeitFile -EntityType 'hardware' -id 1 -file_id 10
#>
function Remove-SnipeitFile {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [ValidateSet('accessories', 'assets', 'components', 'consumables', 'hardware', 'licenses', 'locations', 'maintenances', 'models', 'suppliers', 'users', 'companies', 'departments')]
        [string]$EntityType,

        [Parameter(Mandatory = $true, Position = 1, ValueFromPipelineByPropertyName = $true)]
        [int[]]$id,

        [Parameter(Mandatory = $true, Position = 2, ValueFromPipelineByPropertyName = $true)]
        [int[]]$file_id,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session
    )

    begin {

        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        $seenPairs = [System.Collections.Generic.HashSet[string]]::new()
    }

    process {
        $canonicalEntityType = $EntityType.ToLowerInvariant()
        foreach ($singleId in $id) {
            $activeFiles = $null
            $loadedActiveFiles = $false
            foreach ($singleFileId in $file_id) {
                $pairKey = "$canonicalEntityType|$singleId|$singleFileId"
                if (-not $seenPairs.Add($pairKey)) { continue }
                if ($PSCmdlet.ShouldProcess("Remove file $singleFileId from $canonicalEntityType $singleId", "Remove file")) {
                    if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                        if (-not $loadedActiveFiles) {
                            $activeFiles = @(Invoke-SnipeitMethod -Route '/api/v1/{object_type}/{id}/files' -PathParameter @{ object_type = $canonicalEntityType; id = $singleId } -Method GET -Paginate -Session $effectiveSession)
                            $loadedActiveFiles = $true
                        }
                        $matchedRow = $activeFiles | Where-Object { $null -ne $_ -and $_.PSObject.Properties['id'] -and [int]$_.id -eq $singleFileId } | Select-Object -First 1
                        if ($null -eq $matchedRow) {
                            throw [System.InvalidOperationException]::new("File ID $singleFileId is not an active attachment on $canonicalEntityType $singleId; aborting delete to prevent duplicate upload-deleted logs.")
                        }
                        if ($canonicalEntityType -in @('assets', 'hardware') -and $matchedRow.PSObject.Properties['filename'] -and [string]$matchedRow.filename -match '^audits-\d+-') {
                            throw [System.InvalidOperationException]::new("File ID $singleFileId ('$($matchedRow.filename)') is an audit upload; deleting it via '$canonicalEntityType' leaves bytes orphaned under private_uploads/audits on Snipe-IT.")
                        }
                    }
                    $params = @{
                        Route         = '/api/v1/{object_type}/{id}/files/{file_id}/delete'
                        PathParameter = @{
                            object_type = $canonicalEntityType
                            id          = $singleId
                            file_id     = $singleFileId
                        }
                        Method        = 'DELETE'
                        Session       = $effectiveSession
                    }
                    Invoke-SnipeitMethod @params
                }
            }
        }
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
