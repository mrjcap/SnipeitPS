<#
.SYNOPSIS
Marks an asset maintenance record as completed.

.DESCRIPTION
Posts to /api/v1/maintenances/{id}/complete. Inside ShouldProcess, performs a pre-flight
GET /api/v1/maintenances/{id} unless -SkipPreFlight is set to prevent mutating maintenances
belonging to soft-deleted assets, re-completing already-completed records, or completing
maintenances whose start_date is in the future.

.PARAMETER id
Positive maintenance ID or array of IDs.

.PARAMETER note
Optional completion note.

.PARAMETER Session
Optional custom SnipeitSession instance.

.PARAMETER SkipPreFlight
Skips the pre-flight GET /api/v1/maintenances/{id} safety check. Use for least-privilege accounts lacking assets.view permission or against patched servers.

.OUTPUTS
System.Management.Automation.PSCustomObject

.EXAMPLE
Complete-SnipeitAssetMaintenance -id 2 -note 'Done'
#>
function Complete-SnipeitAssetMaintenance {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
        [ValidateRange(1, [int]::MaxValue)]
        [int[]]$id,

        [AllowNull()]
        [string]$note,

        [SnipeitSession]$Session,

        [switch]$SkipPreFlight
    )
    process {
        $body = @{}
        if ($PSBoundParameters.ContainsKey('note')) { $body.note = $PSBoundParameters['note'] }
        foreach ($itemId in $id) {
            if ($PSCmdlet.ShouldProcess("maintenances/$itemId/complete", $MyInvocation.MyCommand.Name)) {
                if (-not $SkipPreFlight) {
                    $current = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/maintenances/{id}" -PathParameter @{ id = $itemId } -Method GET -Session $Session -ErrorAction Stop
                    if ($null -ne $current) {
                        $assetObj = if ($current -is [System.Collections.IDictionary]) {
                            if ($current.Contains('asset')) { $current['asset'] } else { $null }
                        } elseif ($null -ne $current.PSObject.Properties['asset']) {
                            $current.asset
                        } else {
                            $null
                        }
                        $deletedAt = if ($null -ne $assetObj) {
                            if ($assetObj -is [System.Collections.IDictionary]) {
                                if ($assetObj.Contains('deleted_at')) { $assetObj['deleted_at'] } else { $null }
                            } elseif ($null -ne $assetObj.PSObject.Properties['deleted_at']) {
                                $assetObj.deleted_at
                            } else {
                                $null
                            }
                        } else {
                            $null
                        }
                        if ($null -ne $deletedAt) {
                            throw [System.InvalidOperationException]::new("Maintenance ID $itemId belongs to a soft-deleted asset and cannot be completed. Use -SkipPreFlight to bypass.")
                        }

                        $completedAt = if ($current -is [System.Collections.IDictionary]) {
                            if ($current.Contains('completed_at')) { $current['completed_at'] } else { $null }
                        } elseif ($null -ne $current.PSObject.Properties['completed_at']) {
                            $current.completed_at
                        } else {
                            $null
                        }
                        if ($null -ne $completedAt) {
                            throw [System.InvalidOperationException]::new("Maintenance ID $itemId is already completed. Use -SkipPreFlight to bypass.")
                        }

                        $rawStart = if ($current -is [System.Collections.IDictionary]) {
                            if ($current.Contains('start_date')) { $current['start_date'] } else { $null }
                        } elseif ($null -ne $current.PSObject.Properties['start_date']) {
                            $current.start_date
                        } else {
                            $null
                        }
                        if ($null -ne $rawStart) {
                            $dateText = if ($rawStart -is [System.Collections.IDictionary] -and $rawStart.Contains('date')) {
                                [string]$rawStart['date']
                            } elseif ($null -ne $rawStart.PSObject.Properties['date']) {
                                [string]$rawStart.date
                            } else {
                                [string]$rawStart
                            }
                            $parsedStart = [datetime]::MinValue
                            if (-not [string]::IsNullOrWhiteSpace($dateText) -and [datetime]::TryParse($dateText, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$parsedStart)) {
                                $maxServerDate = [System.DateTimeOffset]::UtcNow.AddHours(14).Date
                                if ($parsedStart.Date -gt $maxServerDate) {
                                    throw [System.InvalidOperationException]::new("Maintenance ID $itemId has a future start_date ($($parsedStart.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture))); completing it now would set completed_at before start_date. Use -SkipPreFlight to bypass.")
                                }
                            }
                        }
                    }
                }
                Invoke-SnipeitMethod -Api "$script:SnipeitApiPrefix/maintenances/$itemId/complete" -Method POST -Body $body -Session $Session
            }
        }
    }
}
