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
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        $heldAssetIds = $null
    }

    process {
        $requestType = $PSCmdlet.ParameterSetName.ToLowerInvariant()
        $requestId = $PSBoundParameters["${requestType}_id"]
        $route = if ($requestType -eq 'asset') {
            "$script:SnipeitApiPrefix/account/request/{asset}"
        } else {
            "$script:SnipeitApiPrefix/account/request/$requestType/{$requestType}"
        }
        $tokens = @{}
        $tokens[$requestType] = $requestId
        if ($PSCmdlet.ShouldProcess("$($PSCmdlet.ParameterSetName) ID $requestId", $MyInvocation.MyCommand.Name)) {
            if ($requestType -eq 'asset' -and $env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                if ($null -eq $heldAssetIds) {
                    $heldAssetIds = [System.Collections.Generic.HashSet[int]]::new()
                    try {
                        $heldAssets = @(Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/account/assets" -Method GET -GetParameters @{ limit = 500 } -Paginate -Session $Session -ErrorAction Stop)
                        foreach ($held in $heldAssets) {
                            if ($null -ne $held -and $held.PSObject.Properties['id'] -and $null -ne $held.id) {
                                [void]$heldAssetIds.Add([int]$held.id)
                            }
                        }
                    } catch {
                        $isNotFound = $_.Exception.Message -match '\b404\b' -or
                            ($_.TargetObject -is [System.Collections.IDictionary] -and $_.TargetObject['StatusCode'] -eq 404)
                        if ($isNotFound) {
                            Write-Warning 'Server does not expose GET /api/v1/account/assets; skipping self-assigned asset pre-flight verification.'
                        } else {
                            $heldAssetIds = $null
                            throw
                        }
                    }
                }
                if ($heldAssetIds.Contains($requestId)) {
                    throw [System.InvalidOperationException]::new("Asset ID $requestId is already assigned to the current user and cannot be requested again.")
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
