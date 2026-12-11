<#
.SYNOPSIS
Removes a group from Snipe-IT

.PARAMETER id
Unique ID of the group to be removed

.PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS

System.Management.Automation.PSCustomObject


.EXAMPLE
Remove-SnipeitGroup -id 1

#>

function Remove-SnipeitGroup () {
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
        foreach ($group_id in $id) {
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/groups/$group_id"
                Method = 'Delete'
                Session = $effectiveSession
            }

            if ($PSCmdlet.ShouldProcess("Group ID $group_id", $MyInvocation.MyCommand.Name)) {
                if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                    $trashedMembers = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/users" -Method GET -GetParameters @{ group_id = $group_id; deleted = 'true'; limit = 1 } -PreserveResponse -Session $effectiveSession -ErrorAction Stop
                    if ($null -eq $trashedMembers -or -not $trashedMembers.PSObject.Properties['total'] -or $null -eq $trashedMembers.total) {
                        throw [System.InvalidOperationException]::new("Cannot verify soft-deleted members for group $group_id before deletion because the pre-flight member lookup returned no total count.")
                    }
                    $trashedTotal = [int]$trashedMembers.total
                    if ($trashedTotal -gt 0) {
                        throw [System.InvalidOperationException]::new("Group $group_id still has $trashedTotal soft-deleted member(s); deleting the group detaches trashed users permanently on Snipe-IT. Set SNIPEITPS_SKIP_PREFLIGHT=1 to override.")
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
