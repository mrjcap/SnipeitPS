<#
.SYNOPSIS
Deletes multiple hardware assets with individual requests.

.DESCRIPTION
Sends DELETE /api/v1/hardware/{id} for each unique asset ID after confirmation.
Returns id, status, messages, and payload for each response. Failed requests also emit errors.

.PARAMETER id
Array of asset IDs to delete.

.PARAMETER Session
Optional custom SnipeitSession instance.

.PARAMETER CheckinFirst
When specified, checks in any currently assigned asset via Reset-SnipeitAssetOwner before deleting so future restores succeed cleanly on unpatched Snipe-IT servers.

.PARAMETER Force
Allows deleting currently assigned assets without checking them in first (warns that unpatched servers leave assigned_type populated and prevent restore).

.PARAMETER SkipPreFlight
Skips the pre-flight GET used to check whether each asset is currently assigned. Use for least-privilege accounts lacking assets.view permission or against patched servers.

.OUTPUTS

SnipeitPS.AssetBulkDeleteResult


.EXAMPLE
Remove-SnipeitAssetBulk -id @(101, 102, 103)
#>
function Remove-SnipeitAssetBulk {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = "High")]
    [OutputType('SnipeitPS.AssetBulkDeleteResult')]
    param(
        [Parameter(Mandatory = $true, ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true)]
        [Alias('ids', 'asset_id')]
        [int[]]$id,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [switch]$CheckinFirst,

        [switch]$Force,

        [switch]$SkipPreFlight
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        $accumulatedIds = [System.Collections.Generic.List[int]]::new()
        $seenIds = [System.Collections.Generic.HashSet[int]]::new()
    }

    process {
        foreach ($singleId in $id) {
            if ($singleId -gt 0 -and $seenIds.Add($singleId)) {
                $accumulatedIds.Add($singleId)
            }
        }
    }

    end {
        if ($accumulatedIds.Count -eq 0) {
            Write-Verbose "[$($MyInvocation.MyCommand.Name)] No IDs provided for bulk deletion"
            return
        }

        $totalSummary = "$($accumulatedIds.Count) assets (IDs: $($accumulatedIds -join ', '))"
        if ($PSCmdlet.ShouldProcess($totalSummary, "Bulk Delete Hardware Assets")) {
            foreach ($assetId in $accumulatedIds) {
                if (-not $SkipPreFlight) {
                    $preflightErrors = @()
                    $current = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/hardware/{id}" -PathParameter @{ id = $assetId } -Method GET -Session $Session -ErrorVariable preflightErrors
                    if ($preflightErrors.Count -gt 0) {
                        $failure = $preflightErrors[-1]
                        [pscustomobject]@{
                            PSTypeName = 'SnipeitPS.AssetBulkDeleteResult'
                            id         = $assetId
                            status     = 'error'
                            messages   = $failure.Exception.Message
                            payload    = $null
                        }
                        continue
                    }
                    $assignedTo = if ($null -ne $current) {
                        if ($current -is [System.Collections.IDictionary]) {
                            if ($current.Contains('assigned_to')) { $current['assigned_to'] } else { $null }
                        } elseif ($null -ne $current.PSObject.Properties['assigned_to']) {
                            $current.assigned_to
                        } else {
                            $null
                        }
                    } else {
                        $null
                    }
                    if ($null -ne $assignedTo) {
                        if ($CheckinFirst) {
                            $checkinErrors = @()
                            $null = Reset-SnipeitAssetOwner -id $assetId -Session $Session -Confirm:$false -ErrorVariable checkinErrors
                            if ($checkinErrors.Count -gt 0) {
                                [pscustomobject]@{
                                    PSTypeName = 'SnipeitPS.AssetBulkDeleteResult'
                                    id         = $assetId
                                    status     = 'error'
                                    messages   = $checkinErrors[-1].Exception.Message
                                    payload    = $null
                                }
                                continue
                            }
                        } elseif ($Force) {
                            Write-Warning "Deleting checked-out asset ID $assetId without checking it in first leaves assigned_type populated and blocks restore on unpatched Snipe-IT servers."
                        } else {
                            $msg = "Asset ID $assetId is currently checked out. Check it in first with Reset-SnipeitAssetOwner, pass -CheckinFirst, pass -Force to override, or use -SkipPreFlight."
                            Write-Error $msg
                            [pscustomobject]@{
                                PSTypeName = 'SnipeitPS.AssetBulkDeleteResult'
                                id         = $assetId
                                status     = 'error'
                                messages   = $msg
                                payload    = $null
                            }
                            continue
                        }
                    }
                }
                $params = @{
                    Api              = "$script:SnipeitApiPrefix/hardware/$assetId"
                    Method           = 'DELETE'
                    Session          = $Session
                    PreserveResponse = $true
                }
                $requestErrors = @()
                $result = Invoke-SnipeitMethod @params -ErrorVariable requestErrors
                if ($null -ne $result) {
                    [pscustomobject]@{
                        PSTypeName = 'SnipeitPS.AssetBulkDeleteResult'
                        id         = $assetId
                        status     = $result.status
                        messages   = $result.messages
                        payload    = $result.payload
                    }
                } elseif ($requestErrors.Count -gt 0) {
                    $failure = $requestErrors[-1]
                    $response = $failure.TargetObject
                    $isApiError = $failure.FullyQualifiedErrorId -like 'SnipeitApiError*'
                    [pscustomobject]@{
                        PSTypeName = 'SnipeitPS.AssetBulkDeleteResult'
                        id         = $assetId
                        status     = 'error'
                        messages   = if ($isApiError) { $response.messages } else { $failure.Exception.Message }
                        payload    = if ($isApiError) { $response.payload } else { $response }
                    }
                }
            }
        }
    }
}
