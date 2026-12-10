<#
    .SYNOPSIS
    Checkout a component to an asset in Snipe-IT

    .PARAMETER id
    Unique IDs for components to checkout

    .PARAMETER assigned_to
    The asset ID to checkout the component to

    .PARAMETER assigned_qty
    Quantity of the component to checkout

    .PARAMETER note
    Notes about checkout

    .PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS

    System.Management.Automation.PSCustomObject


    .EXAMPLE
    Set-SnipeitComponentOwner -id 1 -assigned_to 100 -assigned_qty 2
#>
function Set-SnipeitComponentOwner() {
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

        [parameter(mandatory = $true)]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$assigned_qty,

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
        foreach ($component_id in $id) {
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/components/$component_id/checkout"
                Method = 'POST'
                Session = $effectiveSession
                Body   = $Values
            }

            if ($PSCmdlet.ShouldProcess("Component ID $component_id", $MyInvocation.MyCommand.Name)) {
                if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                    $current = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/components/{id}" -PathParameter @{ id = $component_id } -Method GET -Session $effectiveSession -ErrorAction Stop
                    if ($null -eq $current) {
                        throw [System.InvalidOperationException]::new("Could not read component $component_id during checkout pre-flight verification. Set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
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
                        throw [System.InvalidOperationException]::new("Component ID $component_id is archived and cannot be checked out. Unarchive it first or set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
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
