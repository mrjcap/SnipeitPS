<#
.SYNOPSIS
Removes a depreciation schedule from Snipe-IT.

.DESCRIPTION
Deletes an existing depreciation schedule from Snipe-IT. Note that depreciations currently
associated with one or more models cannot be deleted until those associations are removed.
Confirmation impact is High.

.PARAMETER id
The ID(s) of the depreciation schedule(s) to remove.

.PARAMETER Session
Optional custom SnipeitSession instance.

.PARAMETER SkipPreFlight
Skips pre-flight active and inactive license lookups verifying no license references this depreciation schedule.

.OUTPUTS
System.Management.Automation.PSCustomObject

.EXAMPLE
Remove-SnipeitDepreciation -id 5

.EXAMPLE
Get-SnipeitDepreciation -search "Old Schedule" | Remove-SnipeitDepreciation
#>
function Remove-SnipeitDepreciation {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $true, Position = 0, ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true)]
        [int[]]$id,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [switch]$SkipPreFlight
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
    }

    process {
        foreach ($dep_id in $id) {
            if ($PSCmdlet.ShouldProcess("Depreciation ID $dep_id", "Remove depreciation")) {
                if (-not $SkipPreFlight) {
                    $activeLicenses = @(Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/licenses" -Method GET -GetParameters @{ depreciation_id = $dep_id; limit = 1 } -Session $Session -ErrorAction Stop)
                    $inactiveLicenses = @(Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/licenses" -Method GET -GetParameters @{ depreciation_id = $dep_id; status = 'inactive'; limit = 1 } -Session $Session -ErrorAction Stop)
                    if ($activeLicenses.Count -gt 0 -or $inactiveLicenses.Count -gt 0) {
                        throw [System.InvalidOperationException]::new("Depreciation ID $dep_id is still referenced by one or more licenses and should not be deleted. Reassign or clear depreciation_id on those licenses first, or pass -SkipPreFlight to bypass.")
                    }
                }
                $params = @{
                    Route   = "/api/v1/depreciations/$dep_id"
                    Method  = 'DELETE'
                    Session = $Session
                }
                Invoke-SnipeitMethod @params
            }
        }
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
