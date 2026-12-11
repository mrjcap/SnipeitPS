function Complete-SnipeitAssetMaintenance {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
        [ValidateRange(1, [int]::MaxValue)]
        [int[]]$id,

        [AllowNull()]
        [string]$note,

        [SnipeitSession]$Session
    )
    begin {
        $seenIds = [System.Collections.Generic.HashSet[int]]::new()
    }
    process {
        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
        $body = @{}
        if ($PSBoundParameters.ContainsKey('note')) { $body.note = $PSBoundParameters['note'] }
        foreach ($itemId in $id) {
            if (-not $seenIds.Add($itemId)) { continue }
            if ($PSCmdlet.ShouldProcess("maintenances/$itemId/complete", $MyInvocation.MyCommand.Name)) {
                $skipPreflight = ($env:SNIPEITPS_SKIP_PREFLIGHT -eq '1')
                if (-not $skipPreflight) {
                    $current = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/maintenances/{id}" -PathParameter @{ id = $itemId } -Method GET -Session $effectiveSession
                    if ($null -eq $current) {
                        Write-Error "Cannot verify maintenance $itemId before completion because its pre-flight lookup failed."
                        continue
                    }
                    $assetDeleted = ($current.PSObject.Properties['asset'] -and $null -ne $current.asset -and $current.asset.PSObject.Properties['deleted_at'] -and $null -ne $current.asset.deleted_at)
                    $updateBlocked = ($current.PSObject.Properties['available_actions'] -and $null -ne $current.available_actions -and $current.available_actions.PSObject.Properties['update'] -and $current.available_actions.update -eq $false)
                    if ($assetDeleted -or $updateBlocked) {
                        throw [System.InvalidOperationException]::new("Maintenance $itemId belongs to a soft-deleted asset and cannot be completed.")
                    }
                    $startRaw = $null
                    if ($current.PSObject.Properties['start_date'] -and $null -ne $current.start_date) {
                        if ($current.start_date -is [string]) { $startRaw = $current.start_date }
                        elseif ($current.start_date.PSObject.Properties['date']) { $startRaw = [string]$current.start_date.date }
                    }
                    $parsedStart = [datetime]::MinValue
                    if (-not [string]::IsNullOrWhiteSpace($startRaw) -and
                        [datetime]::TryParseExact($startRaw.Trim(), 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$parsedStart) -and
                        $parsedStart.Date -gt [datetime]::UtcNow.Date) {
                        throw [System.InvalidOperationException]::new("Maintenance $itemId has future start_date '$startRaw'; completing before start_date bypasses server validation via saveQuietly() and breaks future edits. Set SNIPEITPS_SKIP_PREFLIGHT=1 to override.")
                    }
                }
                Invoke-SnipeitMethod -Api "$script:SnipeitApiPrefix/maintenances/$itemId/complete" -Method POST -Body $body -Session $effectiveSession
            }
        }
    }
}
