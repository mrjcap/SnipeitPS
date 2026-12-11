<#
    .SYNOPSIS
    Checkout accessory
    .DESCRIPTION
    Checkout accessory to user

    .PARAMETER id
    Unique ID for accessory or array of IDs to checkout

    .PARAMETER assigned_to
    ID of target user, asset, or location

    .PARAMETER checkout_to_type
    Checkout accessory to one of the following types: user, asset, or location

    .PARAMETER checkout_qty
    Number of accessories to check out. Must be positive. The server defaults to one when omitted.

    .PARAMETER note
    Notes about checkout

    .PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS
    System.Management.Automation.PSCustomObject

    .EXAMPLE
    Set-SnipeitAccessoryOwner -id 1 -assigned_to 1 -checkout_to_type user -note "testing check out to user"
#>
function Set-SnipeitAccessoryOwner() {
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

        [ValidateSet("user","asset","location")]
        [string]$checkout_to_type = "user",

        [string] $note,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [ValidateRange(1, [int]::MaxValue)]
        [int]$checkout_qty
    )
    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        $Values = Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters

        switch ($checkout_to_type) {
            'user' { $Values['assigned_user'] = $assigned_to }
            'asset' { $Values['assigned_asset'] = $assigned_to }
            'location' { $Values['assigned_location'] = $assigned_to }
        }

        if ($Values.ContainsKey('assigned_to')) { $Values.Remove('assigned_to') }
        if ($Values.ContainsKey('checkout_to_type')) { $Values.Remove('checkout_to_type') }
    }

    process {

        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
        foreach ($accessory_id in $id) {
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/accessories/$accessory_id/checkout"
                Method = 'POST'
                Session = $effectiveSession
                Body   = $Values
            }

            if ($PSCmdlet.ShouldProcess("Accessory ID $accessory_id", $MyInvocation.MyCommand.Name)) {
                if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                    $current = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/accessories/{id}" -PathParameter @{ id = $accessory_id } -Method GET -Session $effectiveSession -ErrorAction Stop
                    if ($null -eq $current) {
                        throw [System.InvalidOperationException]::new("Could not read accessory $accessory_id during checkout pre-flight verification. Set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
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
                        throw [System.InvalidOperationException]::new("Accessory ID $accessory_id is archived and cannot be checked out. Unarchive it first or set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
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
