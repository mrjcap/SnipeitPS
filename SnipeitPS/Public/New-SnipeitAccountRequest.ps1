<#
.SYNOPSIS
Submits a self-service checkout request for inventory.

.DESCRIPTION
Requests an asset, consumable, component or license on behalf of the current user.
The server fixes the requested quantity to 1 and takes no request body, custom notes
or reservation dates. IDs refer to inventory, not checkout-request rows. Accessory
and model request mutations are not exposed by this API.

.PARAMETER asset_id
Unique ID of the requestable asset to request.

.PARAMETER consumable_id
Positive consumable inventory ID.

.PARAMETER component_id
Positive component inventory ID.

.PARAMETER license_id
Positive license inventory ID.

.PARAMETER Session
Optional custom SnipeitSession instance.

.PARAMETER SkipPreFlight
Skips pre-flight self-assignment lookup against GET /api/v1/account/assets when requesting an asset and best-effort active-license lookup against GET /api/v1/licenses/{id} when requesting a license.

.OUTPUTS
System.Management.Automation.PSCustomObject

.EXAMPLE
New-SnipeitAccountRequest -asset_id 101

.EXAMPLE
Get-SnipeitRequestableAsset | Select-Object -First 1 | New-SnipeitAccountRequest
#>
function New-SnipeitAccountRequest {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = 'Medium',
        DefaultParameterSetName = 'Asset'
    )]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $true, Position = 0, ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'Asset')]
        [ValidateRange(1, [int]::MaxValue)]
        [Alias('id', 'asset')]
        [int]$asset_id,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [Parameter(Mandatory = $true, Position = 0, ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'Consumable')]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$consumable_id,

        [Parameter(Mandatory = $true, Position = 0, ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'Component')]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$component_id,

        [Parameter(Mandatory = $true, Position = 0, ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true, ParameterSetName = 'License')]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$license_id,

        [switch]$SkipPreFlight
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
    }

    process {
        $requestType = $PSCmdlet.ParameterSetName.ToLowerInvariant()
        $requestId = $PSBoundParameters["${requestType}_id"]
        $verifiedNotSelfAssigned = $false
        if ($requestType -eq 'asset' -and $null -ne $PSItem) {
            $assignedToSelf = $null
            if ($PSItem -is [System.Collections.IDictionary] -and $PSItem.Contains('assigned_to_self')) {
                $assignedToSelf = $PSItem['assigned_to_self']
            } elseif ($null -ne $PSItem.PSObject.Properties['assigned_to_self']) {
                $assignedToSelf = $PSItem.assigned_to_self
            }
            if ($assignedToSelf -is [bool]) {
                if ($assignedToSelf) {
                    throw [System.InvalidOperationException]::new("Asset ID $requestId is already assigned to the current user and cannot be requested.")
                }
                $verifiedNotSelfAssigned = $true
            }
        }
        $route = if ($requestType -eq 'asset') {
            "$script:SnipeitApiPrefix/account/request/{asset}"
        } else {
            "$script:SnipeitApiPrefix/account/request/$requestType/{$requestType}"
        }
        $tokens = @{}
        $tokens[$requestType] = $requestId
        if ($PSCmdlet.ShouldProcess("$($PSCmdlet.ParameterSetName) ID $requestId", $MyInvocation.MyCommand.Name)) {
            if ($requestType -eq 'asset' -and -not $SkipPreFlight -and -not $verifiedNotSelfAssigned) {
                $myAssets = @()
                try {
                    $myAssets = @(Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/account/assets" -Method Get -Paginate -Session $Session -ErrorAction Stop)
                } catch {
                    $errRecord = if ($_.Exception -is [System.Management.Automation.ActionPreferenceStopException]) { $_.Exception.ErrorRecord } else { $_ }
                    $errText = [string]$errRecord.Exception.Message
                    $targetObj = $errRecord.TargetObject
                    $targetStatusCode = $null
                    if ($targetObj -is [System.Collections.IDictionary] -and $targetObj.Contains('StatusCode')) {
                        $targetStatusCode = $targetObj['StatusCode']
                    } elseif ($null -ne $targetObj -and $null -ne $targetObj.PSObject.Properties['StatusCode']) {
                        $targetStatusCode = $targetObj.StatusCode
                    }
                    $isUnsupportedEndpoint = if ($null -ne $targetStatusCode) {
                        $targetStatusCode -in @(404, 405)
                    } else {
                        $errText -match '(?i)^HTTP (404|405)\b|not found|method not allowed'
                    }
                    if ($isUnsupportedEndpoint) {
                        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Skipping self-assignment pre-flight because GET /api/v1/account/assets is not supported on this server: $errText"
                    } else {
                        throw
                    }
                }
                foreach ($myAsset in $myAssets) {
                    if ($null -eq $myAsset) { continue }
                    $rawId = if ($myAsset -is [System.Collections.IDictionary]) {
                        if ($myAsset.Contains('id')) { $myAsset['id'] } else { $null }
                    } elseif ($null -ne $myAsset.PSObject.Properties['id']) {
                        $myAsset.id
                    } else {
                        $null
                    }
                    $parsedId = 0
                    if ($null -ne $rawId -and [int]::TryParse([string]$rawId, [ref]$parsedId) -and $parsedId -eq $requestId) {
                        throw [System.InvalidOperationException]::new("Asset ID $requestId is already assigned to the current user and cannot be requested. Use -SkipPreFlight to bypass.")
                    }
                }
            }
            if ($requestType -eq 'license' -and -not $SkipPreFlight) {
                $licenseDisabled = $false
                try {
                    $licenseInfo = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/licenses/{id}" -PathParameter @{ id = $requestId } -Method GET -Session $Session -ErrorAction Stop
                    if ($null -ne $licenseInfo) {
                        $isDisabled = if ($licenseInfo -is [System.Collections.IDictionary] -and $licenseInfo.Contains('disabled')) { $licenseInfo['disabled'] }
                        elseif ($null -ne $licenseInfo.PSObject.Properties['disabled']) { $licenseInfo.disabled }
                        else { $null }
                        if ($isDisabled -eq $true) {
                            $licenseDisabled = $true
                        }
                    }
                } catch {
                    $errRecord = if ($_.Exception -is [System.Management.Automation.ActionPreferenceStopException]) { $_.Exception.ErrorRecord } else { $_ }
                    $errText = [string]$errRecord.Exception.Message
                    $fqid = [string]$errRecord.FullyQualifiedErrorId
                    $targetObj = $errRecord.TargetObject
                    $targetStatusCode = $null
                    if ($targetObj -is [System.Collections.IDictionary] -and $targetObj.Contains('StatusCode')) {
                        $targetStatusCode = $targetObj['StatusCode']
                    } elseif ($null -ne $targetObj -and $null -ne $targetObj.PSObject.Properties['StatusCode']) {
                        $targetStatusCode = $targetObj.StatusCode
                    }
                    $isAuthError = ($targetStatusCode -in @(401, 403)) -or
                        ($fqid -like '*SnipeitAuthError*') -or
                        ($errText -match '(?i)^HTTP (401|403)\b|forbidden|unauthorized|insufficient permissions')
                    if ($isAuthError) {
                        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Skipping inactive license pre-flight for license ID $requestId (insufficient view permission): $errText"
                    } else {
                        throw
                    }
                }
                if ($licenseDisabled) {
                    throw [System.InvalidOperationException]::new("License ID $requestId is inactive (disabled) and cannot be requested. Use -SkipPreFlight to bypass.")
                }
            }
            $Parameters = @{
                Route       = $route
                RouteTokens = $tokens
                Method      = 'Post'
                Session     = $Session
                Body        = @{}
            }

            $res = Invoke-SnipeitMethod @Parameters
            $res
        }
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
