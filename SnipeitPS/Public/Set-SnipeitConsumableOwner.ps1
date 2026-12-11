<#
    .SYNOPSIS
    Checkout a consumable to a user in Snipe-IT

    .PARAMETER id
    Unique IDs for consumables to checkout

    .PARAMETER assigned_to
    The user ID to checkout the consumable to

    .PARAMETER checkout_qty
    Quantity of the consumable to checkout

    .PARAMETER note
    Notes about checkout

    .PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS

    System.Management.Automation.PSCustomObject


    .EXAMPLE
    Set-SnipeitConsumableOwner -id 1 -assigned_to 100
#>
function Set-SnipeitConsumableOwner() {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = "Medium"
    )]
    [OutputType([PSCustomObject])]

    Param(
        [parameter(mandatory = $true,ValueFromPipelineByPropertyName)]
        [int[]]$id,

        [parameter(mandatory = $true)]
        [int]$assigned_to,

        [ValidateRange(1, [int]::MaxValue)]
        [int]$checkout_qty,

        [string]$note,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        $Values = Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters
    }

    process {

        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
        foreach ($consumable_id in $id) {
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/consumables/$consumable_id/checkout"
                Method = 'POST'
                Session = $effectiveSession
                Body   = $Values
            }

            if ($PSCmdlet.ShouldProcess("Consumable ID $consumable_id", $MyInvocation.MyCommand.Name)) {
                if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                    $current = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/consumables/{id}" -PathParameter @{ id = $consumable_id } -Method GET -Session $effectiveSession -ErrorAction Stop
                    if ($null -eq $current) {
                        throw [System.InvalidOperationException]::new("Could not read consumable $consumable_id during checkout pre-flight verification. Set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
                    }
                    $isArchived = if ($current -is [System.Collections.IDictionary]) {
                        if ($current.Contains('archived')) { $current['archived'] } else { $null }
                    }
                    elseif ($null -ne $current.PSObject.Properties['archived']) {
                        $current.archived
                    }
                    else {
                        $null
                    }
                    if ($isArchived -is [bool] -and $isArchived) {
                        throw [System.InvalidOperationException]::new("Consumable ID $consumable_id is archived and cannot be checked out. Unarchive it first or set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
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
