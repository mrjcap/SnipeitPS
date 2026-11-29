<#
.SYNOPSIS
Removes a depreciation schedule from Snipe-IT.

.DESCRIPTION
Deletes an existing depreciation schedule from Snipe-IT. Note that depreciations currently
associated with one or more models or licenses cannot be safely deleted until those associations are removed.
Confirmation impact is High.

.PARAMETER id
The ID(s) of the depreciation schedule(s) to remove.

.PARAMETER Session
Optional custom SnipeitSession instance.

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
        [SnipeitSession]$Session
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
    }

    process {
        foreach ($dep_id in $id) {
            if ($PSCmdlet.ShouldProcess("Depreciation ID $dep_id", "Remove depreciation")) {
                if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                    $current = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/depreciations/{id}" -PathParameter @{ id = $dep_id } -Method GET -Session $Session -ErrorAction Stop
                    if ($null -eq $current) {
                        throw [System.InvalidOperationException]::new("Cannot verify depreciation $dep_id before deletion because its pre-flight lookup returned no record.")
                    }
                    $licenseCount = $null
                    if ($current.PSObject.Properties['licenses_count'] -and $null -ne $current.licenses_count) {
                        $licenseCount = [int]$current.licenses_count
                    } else {
                        $licensePage = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/licenses" -Method GET -GetParameters @{ depreciation_id = $dep_id; limit = 1 } -PreserveResponse -Session $Session -ErrorAction Stop
                        if ($null -eq $licensePage -or -not $licensePage.PSObject.Properties['total'] -or $null -eq $licensePage.total) {
                            throw [System.InvalidOperationException]::new("Cannot verify license references for depreciation $dep_id because neither licenses_count nor license query total was returned. Set SNIPEITPS_SKIP_PREFLIGHT=1 to override.")
                        }
                        $licenseCount = [int]$licensePage.total
                    }
                    if ($licenseCount -gt 0) {
                        throw [System.InvalidOperationException]::new("Depreciation $dep_id is referenced by $licenseCount license(s); upstream Snipe-IT omits licenses_count on DELETE and would hard-delete it. Remove license references first or set SNIPEITPS_SKIP_PREFLIGHT=1.")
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
