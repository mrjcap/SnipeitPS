<#
    .SYNOPSIS
    Removes Asset from Snipe-IT asset system
    .DESCRIPTION
    Removes asset or multiple assets from Snipe-IT asset system
    .PARAMETER ID
    Unique ID for asset to be removed

    .PARAMETER Session
    Optional custom SnipeitSession instance.

    .PARAMETER CheckinFirst
    When specified, checks in a currently assigned asset via Reset-SnipeitAssetOwner before deleting so future restores succeed cleanly on unpatched Snipe-IT servers.

    .PARAMETER Force
    Allows deleting a currently assigned asset without checking it in first (warns that unpatched servers leave assigned_type populated and prevent restore).

    .PARAMETER SkipPreFlight
    Skips the pre-flight GET used to check whether the asset is currently assigned. Use for least-privilege accounts lacking assets.view permission or against patched servers.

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
        [SnipeitSession]$Session,

        [switch]$CheckinFirst,

        [switch]$Force,

        [switch]$SkipPreFlight
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
}

    process {
        foreach($asset_id in $id) {
            $Parameters = @{
                Api     = "$script:SnipeitApiPrefix/hardware/$asset_id"
                Method  = 'Delete'
                Session = $Session
            }

            if ($PSCmdlet.ShouldProcess("Asset ID $asset_id", $MyInvocation.MyCommand.Name)) {
                if (-not $SkipPreFlight) {
                    $current = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/hardware/{id}" -PathParameter @{ id = $asset_id } -Method GET -Session $Session -ErrorAction Stop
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
                            $null = Reset-SnipeitAssetOwner -id $asset_id -Session $Session -Confirm:$false -ErrorAction Stop
                        } elseif ($Force) {
                            Write-Warning "Deleting checked-out asset ID $asset_id without checking it in first leaves assigned_type populated and blocks restore on unpatched Snipe-IT servers."
                        } else {
                            throw [System.InvalidOperationException]::new("Asset ID $asset_id is currently checked out. Check it in first with Reset-SnipeitAssetOwner, pass -CheckinFirst, pass -Force to override, or use -SkipPreFlight.")
                        }
                    }
                }
                $result = Invoke-SnipeitMethod @Parameters
                $result
            }
        }
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
