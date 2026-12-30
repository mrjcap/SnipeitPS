<#
    .SYNOPSIS
    Removes Asset from Snipe-IT asset system
    .DESCRIPTION
    Removes asset or multiple assets from Snipe-IT asset system
    .PARAMETER ID
    Unique ID for asset to be removed
    .OUTPUTS

    System.Management.Automation.PSCustomObject


    .EXAMPLE
    Remove-SnipeitAsset -ID 44 -Verbose

    .EXAMPLE
    Get-SnipeitAsset -serial 123456789 | Remove-SnipeitAsset
#>

function Remove-SnipeitAsset () {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = "High"
    )]
    [OutputType([PSCustomObject])]

    Param(
        [parameter(mandatory = $true,ValueFromPipelineByPropertyName)]
        [int[]]$id,

        [parameter(mandatory = $false)]
        [SnipeitSession]$Session
    )

    begin {
        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
        Test-SnipeitAlias -invocationName $MyInvocation.InvocationName -commandName $MyInvocation.MyCommand.Name
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
    }

    process {

        foreach ($asset_id in $id) {
            $Parameters = @{
                Api     = "$script:SnipeitApiPrefix/hardware/$asset_id"
                Method  = 'Delete'
                Session = $effectiveSession
            }

            if ($PSCmdlet.ShouldProcess("Asset ID $asset_id", $MyInvocation.MyCommand.Name)) {
                if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                    $existing = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/hardware/{id}" -PathParameter @{ id = $asset_id } -Method GET -GetParameters @{ components = 'true' } -Session $effectiveSession -ErrorAction Stop
                    if ($null -eq $existing) {
                        throw [System.InvalidOperationException]::new("Cannot verify asset $asset_id before deletion because its pre-flight lookup returned no record.")
                    }
                    if ($existing.PSObject.Properties['assigned_to'] -and $null -ne $existing.assigned_to) {
                        throw [System.InvalidOperationException]::new("Asset $asset_id is currently checked out; deleting a checked-out asset leaves assigned_type populated and blocks REST restore on upstream Snipe-IT. Call Reset-SnipeitAssetOwner -id $asset_id first, or set SNIPEITPS_SKIP_PREFLIGHT=1.")
                    }
                    if ($existing.PSObject.Properties['components'] -and @($existing.components).Count -gt 0) {
                        throw [System.InvalidOperationException]::new("Asset $asset_id has $(@($existing.components).Count) installed component assignment(s); deleting the host hides component stock on upstream Snipe-IT. Check in components via Reset-SnipeitComponentOwner first, or set SNIPEITPS_SKIP_PREFLIGHT=1.")
                    }
                }
                Invoke-SnipeitMethod @Parameters
            }
        }
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
