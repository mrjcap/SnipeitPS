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

.OUTPUTS

System.Management.Automation.PSCustomObject


.EXAMPLE
Remove-SnipeitAssetBulk -id @(101, 102, 103)
#>
function Remove-SnipeitAssetBulk {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = "High")]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $true, ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true)]
        [Alias('ids', 'asset_id')]
        [int[]]$id,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session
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
                if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                    $existing = Invoke-SnipeitMethod -Api "$script:SnipeitApiPrefix/hardware/$assetId" -Method GET -GetParameters @{ components = 'true' } -Session $Session
                    if ($null -ne $existing) {
                        if ($existing.PSObject.Properties['assigned_to'] -and $null -ne $existing.assigned_to) {
                            $msg = "Asset $assetId is currently checked out; check in via Reset-SnipeitAssetOwner before deleting (or set SNIPEITPS_SKIP_PREFLIGHT=1)."
                            Write-Error $msg
                            [pscustomobject]@{ id = $assetId; status = 'error'; messages = $msg; payload = $null }
                            continue
                        }
                        if ($existing.PSObject.Properties['components'] -and @($existing.components).Count -gt 0) {
                            $msg = "Asset $assetId has $(@($existing.components).Count) installed component assignment(s); check in components before deleting (or set SNIPEITPS_SKIP_PREFLIGHT=1)."
                            Write-Error $msg
                            [pscustomobject]@{ id = $assetId; status = 'error'; messages = $msg; payload = $null }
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
                        id = $assetId
                        status = $result.status
                        messages = $result.messages
                        payload = $result.payload
                    }
                } elseif ($requestErrors.Count -gt 0) {
                    $failure = $requestErrors[-1]
                    $response = $failure.TargetObject
                    $isApiError = $failure.FullyQualifiedErrorId -like 'SnipeitApiError*'
                    [pscustomobject]@{
                        id = $assetId
                        status = 'error'
                        messages = if ($isApiError) { $response.messages } else { $failure.Exception.Message }
                        payload = if ($isApiError) { $response.payload } else { $response }
                    }
                }
            }
        }
    }
}
