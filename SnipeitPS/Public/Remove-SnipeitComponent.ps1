<#
    .SYNOPSIS
    Removes component from Snipe-IT asset system
    .DESCRIPTION
    Removes component or multiple components from Snipe-IT asset system
    .PARAMETER id
    Unique ID for component to be removed
    .PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS

    System.Management.Automation.PSCustomObject


    .EXAMPLE
    Remove-SnipeitComponent -ID 44

    .EXAMPLE
    Get-SnipeitComponent -search 123456789 | Remove-SnipeitComponent
#>

function Remove-SnipeitComponent () {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = "High"
    )]
    [OutputType([PSCustomObject])]

    Param(
        [parameter(mandatory = $true,ValueFromPipelineByPropertyName)]
        [int[]]$id,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
    }

    process {

        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
        foreach ($component_id in $id) {
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/components/$component_id"
                Method = 'Delete'
                Session = $effectiveSession
            }

            if ($PSCmdlet.ShouldProcess("Component ID $component_id", $MyInvocation.MyCommand.Name)) {
                $skipPreflight = ($env:SNIPEITPS_SKIP_PREFLIGHT -eq '1')
                if (-not $skipPreflight) {
                    $current = Get-SnipeitPreservedRecord -Api $Parameters.Api -ResourceLabel "Component $component_id" -Session $effectiveSession
                    if ($current.PSObject.Properties['qty'] -and $null -ne $current.qty -and [int]$current.qty -lt 1) {
                        throw [System.InvalidOperationException]::new("Component $component_id has qty $($current.qty); deleting a component at stock 0 permanently blocks REST restore on Snipe-IT. Increase stock to at least 1 via Invoke-SnipeitQuantityAdjustment first, or set SNIPEITPS_SKIP_PREFLIGHT=1.")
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
