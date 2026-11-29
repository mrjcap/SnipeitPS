<#
    .SYNOPSIS
    Removes User from Snipe-IT asset system
    .DESCRIPTION
    Removes user or users from Snipe-IT asset system
    .PARAMETER ID
    Unique ID for user to be removed

    .PARAMETER Session
Optional custom SnipeitSession instance.

    .PARAMETER SkipPreFlight
Skips the pre-flight GET /api/v1/users/{id} check verifying the user has zero assigned consumables before deletion.

.OUTPUTS

    System.Management.Automation.PSCustomObject


    .EXAMPLE
    Remove-SnipeitUser -ID 44 -Verbose
#>

function Remove-SnipeitUser () {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = "High"
    )]
    [OutputType([PSCustomObject])]

    Param(
        [parameter(mandatory = $true,ValueFromPipelineByPropertyName)]
        [ValidateRange(1, [int]::MaxValue)]
        [int[]]$id,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [switch]$SkipPreFlight
    )

    begin{
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
}

    process {
        foreach($user_id in $id) {
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/users/$user_id"
                Method = 'Delete'
                Session = $Session
            }

            if ($PSCmdlet.ShouldProcess("User ID $user_id", $MyInvocation.MyCommand.Name)) {
                if (-not $SkipPreFlight) {
                    $currentUser = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/users/{id}" -PathParameter @{ id = $user_id } -Method GET -Session $Session -ErrorAction Stop
                    $rawConsumables = if ($null -ne $currentUser) {
                        if ($currentUser -is [System.Collections.IDictionary]) {
                            if ($currentUser.Contains('consumables_count')) { $currentUser['consumables_count'] } else { $null }
                        } elseif ($null -ne $currentUser.PSObject.Properties['consumables_count']) {
                            $currentUser.consumables_count
                        } else {
                            $null
                        }
                    } else {
                        $null
                    }
                    $consumablesCount = 0
                    if ($null -ne $rawConsumables -and [int]::TryParse([string]$rawConsumables, [ref]$consumablesCount) -and $consumablesCount -gt 0) {
                        throw [System.InvalidOperationException]::new("User ID $user_id still has $consumablesCount assigned consumable(s) and should not be deleted. Use -SkipPreFlight to bypass.")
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
