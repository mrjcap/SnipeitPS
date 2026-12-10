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
        [int]$license_id
    )

    begin {

        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        $heldAssetIds = $null
    }

    process {
        $requestType = $PSCmdlet.ParameterSetName.ToLowerInvariant()
        $requestId = $PSBoundParameters["${requestType}_id"]
        $verifiedNotSelfAssigned = $false
        if ($requestType -eq 'asset' -and $null -ne $PSItem) {
            $assignedToSelf = $null
            if ($PSItem -is [System.Collections.IDictionary] -and $PSItem.Contains('assigned_to_self')) {
                $assignedToSelf = $PSItem['assigned_to_self']
            }
            elseif ($null -ne $PSItem.PSObject.Properties['assigned_to_self']) {
                $assignedToSelf = $PSItem.assigned_to_self
            }
            if ($assignedToSelf -is [bool]) {
                if ($assignedToSelf) {
                    throw [System.InvalidOperationException]::new("Asset ID $requestId is already assigned to the current user and cannot be requested again.")
                }
                $verifiedNotSelfAssigned = $true
            }
        }
        $route = if ($requestType -eq 'asset') {
            "$script:SnipeitApiPrefix/account/request/{asset}"
        }
        else {
            "$script:SnipeitApiPrefix/account/request/$requestType/{$requestType}"
        }
        $tokens = @{}
        $tokens[$requestType] = $requestId
        if ($PSCmdlet.ShouldProcess("$($PSCmdlet.ParameterSetName) ID $requestId", $MyInvocation.MyCommand.Name)) {
            if ($requestType -eq 'asset' -and $env:SNIPEITPS_SKIP_PREFLIGHT -ne '1' -and -not $verifiedNotSelfAssigned) {
                if ($null -eq $heldAssetIds) {
                    $heldAssetIds = [System.Collections.Generic.HashSet[int]]::new()
                    try {
                        $heldAssets = @(Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/account/assets" -Method GET -GetParameters @{ limit = 500 } -Paginate -Session $effectiveSession -ErrorAction Stop)
                        foreach ($held in $heldAssets) {
                            if ($null -ne $held -and $held.PSObject.Properties['id'] -and $null -ne $held.id) {
                                [void]$heldAssetIds.Add([int]$held.id)
                            }
                        }
                    }
                    catch {
                        $errRecord = if ($_.Exception -is [System.Management.Automation.ActionPreferenceStopException]) { $_.Exception.ErrorRecord } else { $_ }
                        $targetStatusCode = $null
                        if ($errRecord.TargetObject -is [System.Collections.IDictionary]) {
                            $hasStatusKey = if ($null -ne $errRecord.TargetObject.PSObject.Methods['ContainsKey']) {
                                $errRecord.TargetObject.ContainsKey('StatusCode')
                            }
                            else {
                                $errRecord.TargetObject.Contains('StatusCode')
                            }
                            if ($hasStatusKey) {
                                $targetStatusCode = $errRecord.TargetObject['StatusCode']
                            }
                        }
                        elseif ($null -ne $errRecord.TargetObject -and $null -ne $errRecord.TargetObject.PSObject.Properties['StatusCode']) {
                            $targetStatusCode = $errRecord.TargetObject.StatusCode
                        }
                        elseif ($null -ne $errRecord.Exception -and $null -ne $errRecord.Exception.PSObject.Properties['Response'] -and
                            $null -ne $errRecord.Exception.Response -and $null -ne $errRecord.Exception.Response.PSObject.Properties['StatusCode']) {
                            $targetStatusCode = $errRecord.Exception.Response.StatusCode
                        }
                        elseif ($null -ne $errRecord.Exception -and $null -ne $errRecord.Exception.InnerException -and
                            $null -ne $errRecord.Exception.InnerException.PSObject.Properties['Response'] -and
                            $null -ne $errRecord.Exception.InnerException.Response -and
                            $null -ne $errRecord.Exception.InnerException.Response.PSObject.Properties['StatusCode']) {
                            $targetStatusCode = $errRecord.Exception.InnerException.Response.StatusCode
                        }
                        $parsedStatusCode = 0
                        $hasNumericStatus = $false
                        if ($targetStatusCode -is [System.Net.HttpStatusCode]) {
                            $parsedStatusCode = [int]$targetStatusCode
                            $hasNumericStatus = $true
                        }
                        elseif ($null -ne $targetStatusCode -and $targetStatusCode -isnot [bool] -and
                            [int]::TryParse([string]$targetStatusCode, [ref]$parsedStatusCode)) {
                            $hasNumericStatus = $true
                        }
                        $isUnsupported = $hasNumericStatus -and ($parsedStatusCode -in @(404, 405))
                        if ($isUnsupported) {
                            Write-Warning 'Server does not expose GET /api/v1/account/assets; skipping self-assigned asset pre-flight verification.'
                        }
                        else {
                            $heldAssetIds = $null
                            throw
                        }
                    }
                }
                if ($heldAssetIds.Contains($requestId)) {
                    throw [System.InvalidOperationException]::new("Asset ID $requestId is already assigned to the current user and cannot be requested again.")
                }
            }
            if ($requestType -eq 'license' -and $env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                $licenseDisabled = $false
                try {
                    $licenseInfo = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/licenses/{id}" -PathParameter @{ id = $requestId } -Method GET -Session $effectiveSession -ErrorAction Stop
                    if ($null -ne $licenseInfo) {
                        $isDisabled = if ($licenseInfo -is [System.Collections.IDictionary] -and $licenseInfo.Contains('disabled')) { $licenseInfo['disabled'] }
                        elseif ($null -ne $licenseInfo.PSObject.Properties['disabled']) { $licenseInfo.disabled }
                        else { $null }
                        if ($isDisabled -eq $true) {
                            $licenseDisabled = $true
                        }
                    }
                }
                catch {
                    $errRecord = if ($_.Exception -is [System.Management.Automation.ActionPreferenceStopException]) { $_.Exception.ErrorRecord } else { $_ }
                    $errText = [string]$errRecord.Exception.Message
                    $fqid = [string]$errRecord.FullyQualifiedErrorId
                    $targetObj = $errRecord.TargetObject
                    $targetStatusCode = $null
                    if ($targetObj -is [System.Collections.IDictionary] -and $targetObj.Contains('StatusCode')) {
                        $targetStatusCode = $targetObj['StatusCode']
                    }
                    elseif ($null -ne $targetObj -and $null -ne $targetObj.PSObject.Properties['StatusCode']) {
                        $targetStatusCode = $targetObj.StatusCode
                    }
                    elseif ($errText -match '(?i)\bHTTP\s+(\d{3})\b') {
                        $targetStatusCode = [int]$Matches[1]
                    }
                    $isAuthError = if ($null -ne $targetStatusCode) {
                        ($targetStatusCode -in @(401, 403)) -or ($fqid -like '*SnipeitAuthError*')
                    }
                    else {
                        ($fqid -like '*SnipeitAuthError*') -or
                        ($errText -match '(?i)^HTTP (401|403)\b|forbidden|unauthorized|insufficient permissions')
                    }
                    if ($isAuthError) {
                        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Skipping inactive license pre-flight for license ID $requestId (insufficient view permission): $errText"
                    }
                    else {
                        throw
                    }
                }
                if ($licenseDisabled) {
                    throw [System.InvalidOperationException]::new("License ID $requestId is inactive (disabled) and cannot be requested. Set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
                }
            }
            $Parameters = @{
                Route       = $route
                RouteTokens = $tokens
                Method      = 'Post'
                Session     = $effectiveSession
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
