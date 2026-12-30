function New-SnipeitAssetMaintenanceNote {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
        [ValidateRange(1, [int]::MaxValue)]
        [int[]]$id,

        [Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
        [ValidateNotNullOrEmpty()]
        [ValidateScript({ -not [string]::IsNullOrWhiteSpace($_) })]
        [string]$note,

        [SnipeitSession]$Session
    )
    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
    }

    process {
        $body = @{ note = $note }
        foreach ($itemId in $id) {
            if ($PSCmdlet.ShouldProcess("maintenances/$itemId/notes", $MyInvocation.MyCommand.Name)) {
                $skipPreflight = ($env:SNIPEITPS_SKIP_PREFLIGHT -eq '1')
                if (-not $skipPreflight) {
                    $current = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/maintenances/{id}" -PathParameter @{ id = $itemId } -Method GET -Session $effectiveSession
                    if ($null -eq $current) {
                        Write-Error "Cannot verify maintenance $itemId before posting a note because its pre-flight lookup failed."
                        continue
                    }
                    $assetDeleted = ($current.PSObject.Properties['asset'] -and $null -ne $current.asset -and $current.asset.PSObject.Properties['deleted_at'] -and $null -ne $current.asset.deleted_at)
                    $updateBlocked = ($current.PSObject.Properties['available_actions'] -and $null -ne $current.available_actions -and $current.available_actions.PSObject.Properties['update'] -and $current.available_actions.update -eq $false)
                    if ($assetDeleted -or $updateBlocked) {
                        throw [System.InvalidOperationException]::new("Maintenance $itemId belongs to a soft-deleted asset and cannot accept notes.")
                    }
                }
                Invoke-SnipeitMethod -Api "$script:SnipeitApiPrefix/maintenances/$itemId/notes" -Method POST -Body $body -Session $effectiveSession
            }
        }
    }
}
