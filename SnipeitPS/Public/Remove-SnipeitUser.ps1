<#
    .SYNOPSIS
    Removes User from Snipe-IT asset system
    .DESCRIPTION
    Removes user or users from Snipe-IT asset system
    .PARAMETER ID
    Unique ID for user to be removed

    .PARAMETER Session
Optional custom SnipeitSession instance.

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
        [SnipeitSession]$Session
    )

    begin {
        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
        Test-SnipeitAlias -invocationName $MyInvocation.InvocationName -commandName $MyInvocation.MyCommand.Name
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
    }

    process {

        foreach ($user_id in $id) {
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/users/$user_id"
                Method = 'Delete'
                Session = $effectiveSession
            }

            if ($PSCmdlet.ShouldProcess("User ID $user_id", $MyInvocation.MyCommand.Name)) {
                if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                    $currentUser = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/users/{id}" -PathParameter @{ id = $user_id } -Method GET -Session $effectiveSession -ErrorAction Stop
                    if ($null -eq $currentUser) {
                        throw [System.InvalidOperationException]::new("Could not read user $user_id during delete pre-flight verification. Set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
                    }
                    $rawConsumables = if ($currentUser -is [System.Collections.IDictionary]) {
                        if ($currentUser.Contains('consumables_count')) { $currentUser['consumables_count'] } else { $null }
                    }
                    elseif ($null -ne $currentUser.PSObject.Properties['consumables_count']) {
                        $currentUser.consumables_count
                    }
                    else {
                        $null
                    }
                    $consumablesCount = 0
                    if ($null -eq $rawConsumables -or -not [int]::TryParse([string]$rawConsumables, [ref]$consumablesCount) -or $consumablesCount -lt 0) {
                        throw [System.InvalidOperationException]::new("User ID $user_id pre-flight lookup did not return a readable consumables_count; aborting delete. Set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
                    }
                    if ($consumablesCount -gt 0) {
                        throw [System.InvalidOperationException]::new("User ID $user_id still has $consumablesCount assigned consumable(s) and should not be deleted. Set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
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
