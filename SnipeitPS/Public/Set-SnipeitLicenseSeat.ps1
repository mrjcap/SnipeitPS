<#
    .SYNOPSIS
    Set license seat or checkout license seat
    .DESCRIPTION
    Checkout a specific license seat to a user or asset, or clear assignments with explicit nulls.

    .PARAMETER ID
    Unique ID for license to checkout or array of IDs

    .PARAMETER seat_id
    ID of the license seat

    .PARAMETER assigned_to
    ID of target user

    .PARAMETER asset_id
    ID of target asset

    .PARAMETER note
    Notes about checkout

    .PARAMETER RequestType
    HTTP request type to send to Snipe-IT system. Defaults to Patch. You could use Put if needed.

    .PARAMETER Session
Optional custom SnipeitSession instance.

    .PARAMETER SkipPreFlight
Skips the pre-flight GET /licenses/{id}/seats/{seat_id} check used to guard against disabled seats, non-reassignable overwrites, and cross-kind switches.

.OUTPUTS

    System.Management.Automation.PSCustomObject


    .EXAMPLE
    Set-SnipeitLicenseSeat -ID 1 -seat_id 1 -assigned_id 3
    Checkout license to user ID 3

    .EXAMPLE
    Set-SnipeitLicenseSeat -ID 1 -seat_id 1 -asset_id 3
    Checkout license to asset ID 3

    .EXAMPLE
    Set-SnipeitLicenseSeat -ID 1 -seat_id 1 -asset_id $null -assigned_id $null
    Checkin license seat ID 1 of license ID 1

#>
function Set-SnipeitLicenseSeat() {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = "Medium"
    )]
    [OutputType([PSCustomObject])]

    Param(
        [parameter(mandatory = $true,ValueFromPipelineByPropertyName)]
        [int[]]$id,

        [parameter(mandatory = $true)]
        [int]$seat_id,

        [Alias('assigned_id')]

        [Nullable[System.Int32]]$assigned_to,


        [Nullable[System.Int32]]$asset_id,

        [string]$note,

        [ValidateSet("Put","Patch")]
        [string]$RequestType = "Patch",

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [switch]$SkipPreFlight
    )

    begin{
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
$Values = Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters
        $Values.Remove('seat_id')
        if ($null -ne $assigned_to -and $null -ne $asset_id) {
            throw 'Specify only one non-null assignment target: assigned_to or asset_id.'
        }
        if ($PSBoundParameters.ContainsKey('note')) {
            $Values['notes'] = $note
            $Values.Remove('note')
        }
    }

    process{
        foreach($license_id in $id) {
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/licenses/$license_id/seats/$seat_id"
                Method = $RequestType
                Session = $Session
                Body   = $Values
            }

            if ($PSCmdlet.ShouldProcess("License ID $license_id seat $seat_id", $MyInvocation.MyCommand.Name)) {
                if (-not $SkipPreFlight -and ($null -ne $assigned_to -or $null -ne $asset_id)) {
                    $currentSeat = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/licenses/{id}/seats/{seat_id}" -PathParameter @{ id = $license_id; seat_id = $seat_id } -Method GET -Session $Session -ErrorAction Stop
                    if ($null -ne $currentSeat) {
                        $isDisabled = if ($currentSeat -is [System.Collections.IDictionary]) {
                            if ($currentSeat.Contains('disabled')) { $currentSeat['disabled'] } else { $null }
                        } elseif ($null -ne $currentSeat.PSObject.Properties['disabled']) {
                            $currentSeat.disabled
                        } else {
                            $null
                        }
                        if ($isDisabled -is [bool] -and $isDisabled) {
                            throw [System.InvalidOperationException]::new("License seat $seat_id on license $license_id is disabled (expired, terminated, or retired) and cannot be checked out. Use -SkipPreFlight to bypass.")
                        }

                        $assignedUser = if ($currentSeat -is [System.Collections.IDictionary]) {
                            if ($currentSeat.Contains('assigned_user')) { $currentSeat['assigned_user'] } else { $null }
                        } elseif ($null -ne $currentSeat.PSObject.Properties['assigned_user']) {
                            $currentSeat.assigned_user
                        } else {
                            $null
                        }
                        $assignedAsset = if ($currentSeat -is [System.Collections.IDictionary]) {
                            if ($currentSeat.Contains('assigned_asset')) { $currentSeat['assigned_asset'] } else { $null }
                        } elseif ($null -ne $currentSeat.PSObject.Properties['assigned_asset']) {
                            $currentSeat.assigned_asset
                        } else {
                            $null
                        }
                        $reassignableProp = if ($currentSeat -is [System.Collections.IDictionary]) {
                            if ($currentSeat.Contains('reassignable')) { $currentSeat['reassignable'] } else { $null }
                        } elseif ($null -ne $currentSeat.PSObject.Properties['reassignable']) {
                            $currentSeat.reassignable
                        } else {
                            $null
                        }

                        $currentUserId = $null
                        if ($null -ne $assignedUser) {
                            $rawCurUser = if ($assignedUser -is [System.Collections.IDictionary] -and $assignedUser.Contains('id')) { $assignedUser['id'] }
                            elseif ($null -ne $assignedUser.PSObject.Properties['id']) { $assignedUser.id }
                            else { $assignedUser }
                            $parsedCurUser = 0
                            if ($null -ne $rawCurUser -and [int]::TryParse([string]$rawCurUser, [ref]$parsedCurUser)) {
                                $currentUserId = $parsedCurUser
                            }
                        }
                        $currentAssetId = $null
                        if ($null -ne $assignedAsset) {
                            $rawCurAsset = if ($assignedAsset -is [System.Collections.IDictionary] -and $assignedAsset.Contains('id')) { $assignedAsset['id'] }
                            elseif ($null -ne $assignedAsset.PSObject.Properties['id']) { $assignedAsset.id }
                            else { $assignedAsset }
                            $parsedCurAsset = 0
                            if ($null -ne $rawCurAsset -and [int]::TryParse([string]$rawCurAsset, [ref]$parsedCurAsset)) {
                                $currentAssetId = $parsedCurAsset
                            }
                        }
                        $sameTarget = ($null -ne $assigned_to -and $null -eq $assignedAsset -and $null -ne $currentUserId -and $currentUserId -eq $assigned_to) -or
                            ($null -ne $asset_id -and $null -eq $assignedUser -and $null -ne $currentAssetId -and $currentAssetId -eq $asset_id)

                        if (($null -ne $assignedUser -or $null -ne $assignedAsset) -and $reassignableProp -is [bool] -and -not $reassignableProp -and -not $sameTarget) {
                            throw [System.InvalidOperationException]::new("License $license_id is not reassignable and seat $seat_id is already occupied. Use -SkipPreFlight to bypass.")
                        }

                        if (($null -ne $asset_id -and $null -ne $assignedUser) -or ($null -ne $assigned_to -and $null -ne $assignedAsset)) {
                            throw [System.InvalidOperationException]::new("Cross-kind reassignment (user <-> asset) on Set-SnipeitLicenseSeat corrupts dual targets or fails on unpatched servers. Use Set-SnipeitLicenseOwner -id $license_id -seat_id $seat_id -reassign instead, or pass -SkipPreFlight to bypass.")
                        }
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
