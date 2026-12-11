<#
    .SYNOPSIS
    Set license seat or checkout license seat
    .DESCRIPTION
    Checkout a specific license seat to a user or asset, or clear assignments with explicit nulls.
    Prefer Set-SnipeitLicenseOwner and Reset-SnipeitLicenseOwner for standard checkout and checkin workflows because
    Snipe-IT's seat PATCH endpoint bypasses checkout/checkin events, acceptance workflows, and transformer PII redaction.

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
        [SnipeitSession]$Session
    )

    begin {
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

    process {

        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
        foreach ($license_id in $id) {
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/licenses/$license_id/seats/$seat_id"
                Method = $RequestType
                Session = $effectiveSession
                Body   = $Values.Clone()
            }

            if ($PSCmdlet.ShouldProcess("License ID $license_id seat $seat_id", $MyInvocation.MyCommand.Name)) {
                $skipPreflight = ($env:SNIPEITPS_SKIP_PREFLIGHT -eq '1')
                if (-not $skipPreflight -and ($null -ne $assigned_to -or $null -ne $asset_id)) {
                    $seat = Invoke-SnipeitMethod -Api $Parameters.Api -Method GET -Session $effectiveSession
                    if ($null -eq $seat) {
                        Write-Error "Cannot verify license $license_id seat $seat_id before update because its pre-flight lookup failed."
                        continue
                    }
                    if ($seat.PSObject.Properties['disabled'] -and $seat.disabled -eq $true) {
                        throw [System.InvalidOperationException]::new("License $license_id seat $seat_id is disabled (license expired/terminated or seat retired) and cannot be checked out.")
                    }
                    $existingUserId = if ($seat.PSObject.Properties['assigned_user'] -and $null -ne $seat.assigned_user -and $seat.assigned_user.PSObject.Properties['id']) { $seat.assigned_user.id } else { $null }
                    $existingAssetId = if ($seat.PSObject.Properties['assigned_asset'] -and $null -ne $seat.assigned_asset -and $seat.assigned_asset.PSObject.Properties['id']) { $seat.assigned_asset.id } else { $null }
                    if ($seat.PSObject.Properties['reassignable'] -and $seat.reassignable -eq $false) {
                        $userConflict = ($null -ne $existingUserId) -and ($null -ne $asset_id -or [int]$existingUserId -ne [int]$assigned_to)
                        $assetConflict = ($null -ne $existingAssetId) -and ($null -ne $assigned_to -or [int]$existingAssetId -ne [int]$asset_id)
                        if ($userConflict -or $assetConflict) {
                            throw [System.InvalidOperationException]::new("License $license_id is not reassignable; occupied seat $seat_id cannot be overwritten directly.")
                        }
                    }
                    if ($null -ne $asset_id -and $null -ne $existingUserId -and -not $Parameters.Body.ContainsKey('assigned_to')) {
                        $Parameters.Body['assigned_to'] = $null
                    }
                    if ($null -ne $assigned_to -and $null -ne $existingAssetId) {
                        throw [System.InvalidOperationException]::new("Cannot switch license $license_id seat $seat_id directly from asset $existingAssetId to user $assigned_to via PATCH (upstream Snipe-IT either leaves both targets populated or aborts with 'Target not found'). Use Set-SnipeitLicenseOwner -id $license_id -seat_id $seat_id -assigned_to $assigned_to -reassign or call Reset-SnipeitLicenseOwner first.")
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
