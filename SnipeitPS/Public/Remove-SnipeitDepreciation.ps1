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

        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
        foreach ($dep_id in $id) {
            if ($PSCmdlet.ShouldProcess("Depreciation ID $dep_id", "Remove depreciation")) {
                if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                    $current = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/depreciations/{id}" -PathParameter @{ id = $dep_id } -Method GET -Session $effectiveSession -ErrorAction Stop
                    if ($null -eq $current) {
                        throw [System.InvalidOperationException]::new("Cannot verify depreciation $dep_id before deletion because its pre-flight lookup returned no record.")
                    }
                    $hasCount = $false
                    $rawCount = $null
                    if ($current -is [System.Collections.IDictionary]) {
                        $hasKey = if ($null -ne $current.PSObject.Methods['ContainsKey']) { $current.ContainsKey('licenses_count') } else { $current.Contains('licenses_count') }
                        if ($hasKey -and $null -ne $current['licenses_count']) {
                            $hasCount = $true
                            $rawCount = $current['licenses_count']
                        }
                    }
                    elseif ($current.PSObject.Properties['licenses_count'] -and $null -ne $current.licenses_count) {
                        $hasCount = $true
                        $rawCount = $current.licenses_count
                    }
                    if (-not $hasCount) {
                        $licensePage = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/licenses" -Method GET -GetParameters @{ depreciation_id = $dep_id; limit = 1 } -PreserveResponse -Session $effectiveSession -ErrorAction Stop
                        if ($null -ne $licensePage) {
                            if ($licensePage -is [System.Collections.IDictionary]) {
                                $hasTotal = if ($null -ne $licensePage.PSObject.Methods['ContainsKey']) { $licensePage.ContainsKey('total') } else { $licensePage.Contains('total') }
                                if ($hasTotal -and $null -ne $licensePage['total']) {
                                    $hasCount = $true
                                    $rawCount = $licensePage['total']
                                }
                            }
                            elseif ($licensePage.PSObject.Properties['total'] -and $null -ne $licensePage.total) {
                                $hasCount = $true
                                $rawCount = $licensePage.total
                            }
                        }
                    }
                    $licenseCount = -1
                    $validCount = $false
                    if ($hasCount -and $null -ne $rawCount -and $rawCount -isnot [bool]) {
                        $countText = [System.Convert]::ToString($rawCount, [System.Globalization.CultureInfo]::InvariantCulture)
                        if ($null -ne $countText) {
                            $trimmedCount = $countText.Trim()
                            if ($trimmedCount -match '\A\d+\z' -and
                                [int]::TryParse($trimmedCount, [System.Globalization.NumberStyles]::None, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$licenseCount) -and
                                $licenseCount -ge 0) {
                                $validCount = $true
                            }
                        }
                    }
                    if (-not $validCount) {
                        throw [System.InvalidOperationException]::new("Cannot verify license references for depreciation $dep_id because neither licenses_count nor license query total yielded a valid non-negative integer. Set SNIPEITPS_SKIP_PREFLIGHT=1 to override.")
                    }
                    if ($licenseCount -ne 0) {
                        throw [System.InvalidOperationException]::new("Depreciation $dep_id is referenced by $licenseCount license(s); upstream Snipe-IT omits licenses_count on DELETE and would hard-delete it. Remove license references first or set SNIPEITPS_SKIP_PREFLIGHT=1.")
                    }
                }
                $params = @{
                    Route   = "/api/v1/depreciations/$dep_id"
                    Method  = 'DELETE'
                    Session = $effectiveSession
                }
                Invoke-SnipeitMethod @params
            }
        }
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
