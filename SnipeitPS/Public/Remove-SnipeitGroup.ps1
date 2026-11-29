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

    begin{
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
}

    process {
        foreach($group_id in $id) {
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/groups/$group_id"
                Method = 'Delete'
                Session = $Session
            }

            if ($PSCmdlet.ShouldProcess("Group ID $group_id", $MyInvocation.MyCommand.Name)) {
                if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                    $trashedMembers = Invoke-SnipeitMethod -Api "$script:SnipeitApiPrefix/users" -Method GET -GetParameters @{ group_id = $group_id; deleted = 'true'; limit = 1 } -PreserveResponse -Session $Session
                    $trashedTotal = if ($null -ne $trashedMembers -and $trashedMembers.PSObject.Properties['total'] -and $null -ne $trashedMembers.total) { [int]$trashedMembers.total } else { 0 }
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
