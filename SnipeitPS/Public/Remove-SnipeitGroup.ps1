<#
.SYNOPSIS
Removes a group from Snipe-IT

.PARAMETER id
Unique ID of the group to be removed

.PARAMETER Session
Optional custom SnipeitSession instance.

.PARAMETER SkipPreFlight
Skips the pre-flight Get-SnipeitUser -deleted $true check verifying no soft-deleted user belongs to this group.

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
        [SnipeitSession]$Session,

        [switch]$SkipPreFlight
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
                if (-not $SkipPreFlight) {
                    $trashedMembers = @(Get-SnipeitUser -deleted $true -group_id $group_id -limit 1 -Session $Session -ErrorAction Stop)
                    if ($trashedMembers.Count -gt 0) {
                        throw [System.InvalidOperationException]::new("Group ID $group_id still has soft-deleted member(s); deleting it would detach trashed users on unpatched servers. Purge or reassign those users first, or pass -SkipPreFlight to bypass.")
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
