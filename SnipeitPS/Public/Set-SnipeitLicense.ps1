<#
    .SYNOPSIS
    Updates a license

    .DESCRIPTION
    Updates license on Snipe-IT system

    .PARAMETER id
    ID number of license or array of license IDs

    .PARAMETER name
    Name of license

    .PARAMETER seats
    Number of license seats owned.

    .PARAMETER category_id
    ID number of license category

    .PARAMETER company_id
    ID number of company the license belongs to

    .PARAMETER expiration_date
    Date of license expiration

    .PARAMETER license_email
    Email address associated with license

    .PARAMETER license_name
    Name of license contact person

    .PARAMETER maintained
    Maintained status of license

    .PARAMETER manufacturer_id
    ID number of manufacturer of license.

    .PARAMETER notes
    License Notes

    .PARAMETER order_number
    Order number of license purchase

    .PARAMETER purchase_cost
    Cost of license

    .PARAMETER purchase_date
    Date of license purchase

    .PARAMETER reassignable
    Is license reassignable?

    .PARAMETER serial
    Serial number of license

    .PARAMETER supplier_id
    ID number of license supplier

    .PARAMETER termination_date
    Termination date for license.

    .PARAMETER RequestType
    HTTP request type to send to Snipe-IT system. Defaults to Patch. You could use Put if needed.

    .PARAMETER depreciation_id
ID of the depreciation schedule. Pass $null to clear it.

.PARAMETER purchase_order
Purchase order reference for the license.

.PARAMETER min_amt
Minimum seat quantity used for inventory alerts.

.PARAMETER requestable
Whether users can request this license. Accepts true, false, or null.
Omit to leave the stored value unchanged.

.PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS

    System.Management.Automation.PSCustomObject


    .EXAMPLE
    Set-SnipeitLicense -id 1 -name "License" -seats 3 -company_id 1

#>

function Set-SnipeitLicense() {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = "Medium"
    )]
    [OutputType([PSCustomObject])]

    Param(
        [parameter(mandatory = $true, ValueFromPipelineByPropertyName)]
        [int[]]$id,

        [ValidateLength(3, 255)]
        [string]$name,

        [ValidateRange(1, [int]::MaxValue)]
        [int]$seats,

        [ValidateRange(1, [int]::MaxValue)]
        [ArgumentCompleter([SnipeitCategoryCompleter])]
        [int]$category_id,

        [ArgumentCompleter([SnipeitCompanyCompleter])]
        [Nullable[System.Int32]]$company_id,

        [Nullable[datetime]]$expiration_date,

        [string]$license_email,

        [ValidateLength(1, 100)]
        [string]$license_name,

        [Nullable[bool]]$maintained,

        [ArgumentCompleter([SnipeitManufacturerCompleter])]
        [Nullable[int]]$manufacturer_id,

        [string]$notes,

        [string]$order_number,

        [string]$purchase_cost,

        [Nullable[datetime]]$purchase_date,

        [Nullable[bool]]$reassignable,

        [string]$serial,

        [ArgumentCompleter([SnipeitSupplierCompleter])]
        [Nullable[System.Int32]]$supplier_id,

        [Nullable[datetime]]$termination_date,

        [ValidateSet("Put","Patch")]
        [string]$RequestType = "Patch",

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [Nullable[int]]$depreciation_id,

        [string]$purchase_order,

        [Nullable[int]]$min_amt,

        [Nullable[bool]]$requestable
    )

    begin {
        Test-SnipeitAlias -invocationName $MyInvocation.InvocationName -commandName $MyInvocation.MyCommand.Name
        if ($null -ne $manufacturer_id -and $manufacturer_id -lt 1) {
            throw [System.ArgumentOutOfRangeException]::new('manufacturer_id', 'Use a positive ID or null to clear the manufacturer.')
        }
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        $Values = Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters

        if ($Values['expiration_date']) {
            $Values['expiration_date'] = $Values['expiration_date'].ToString("yyyy-MM-dd")
        }

        if ($Values['purchase_date']) {
            $Values['purchase_date'] = $Values['purchase_date'].ToString("yyyy-MM-dd")
        }

        if ($Values['termination_date']) {
            $Values['termination_date'] = $Values['termination_date'].ToString("yyyy-MM-dd")
        }
        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
    }

    process {
        foreach ($license_id in $id) {
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/licenses/$license_id"
                Method = $RequestType
                Session = $effectiveSession
                Body   = $Values.Clone()
            }

            if ($PSCmdlet.ShouldProcess("License ID $license_id", $MyInvocation.MyCommand.Name)) {
                $skipPreflight = ($env:SNIPEITPS_SKIP_PREFLIGHT -eq '1')
                $skipSeatGuard = $skipPreflight -or ($env:SNIPEITPS_SKIP_LICENSE_SEAT_GUARD -eq '1')
                $needCompany = -not $PSBoundParameters.ContainsKey('company_id')
                $flipReassignableOn = ($PSBoundParameters.ContainsKey('reassignable') -and $reassignable -eq $true)
                $changingSeats = $PSBoundParameters.ContainsKey('seats')
                $needSeatGuard = (-not $skipSeatGuard) -and ($flipReassignableOn -or $changingSeats)

                if ($skipPreflight -and $needCompany) {
                    Write-Warning "SNIPEITPS_SKIP_PREFLIGHT=1 skips company_id hydration for License $license_id; omitting -company_id may clear the license company on Snipe-IT. Pass -company_id explicitly or use SNIPEITPS_SKIP_LICENSE_SEAT_GUARD=1 to bypass only the retired-seat guard."
                }

                if (-not $skipPreflight -and ($needCompany -or $needSeatGuard)) {
                    $current = Invoke-SnipeitMethod -Api $Parameters.Api -Method GET -Session $effectiveSession
                    if ($null -eq $current) {
                        Write-Error "Cannot preserve settings for License $license_id because its pre-flight lookup failed."
                        continue
                    }

                    $currentIsDict = $current -is [System.Collections.IDictionary]
                    if ($needCompany) {
                        $hasCompany = if ($currentIsDict) { $current.Contains('company') } else { $null -ne $current.PSObject.Properties['company'] }
                        if (-not $hasCompany) {
                            Write-Error "License $license_id response is missing 'company'; update cancelled to avoid clearing company_id."
                            continue
                        }
                        $companyObj = if ($currentIsDict) { $current['company'] } else { $current.company }
                        if ($null -eq $companyObj) {
                            $Parameters.Body['company_id'] = $null
                        }
                        else {
                            $companyIdRaw = if ($companyObj -is [System.Collections.IDictionary]) {
                                if ($companyObj.Contains('id')) { $companyObj['id'] } else { $null }
                            }
                            elseif ($null -ne $companyObj.PSObject.Properties['id']) {
                                $companyObj.id
                            }
                            else {
                                $null
                            }
                            $parsedCompanyId = 0
                            if ($null -eq $companyIdRaw -or $companyIdRaw -is [bool] -or
                                -not [int]::TryParse([System.Convert]::ToString($companyIdRaw, [System.Globalization.CultureInfo]::InvariantCulture), [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsedCompanyId) -or
                                $parsedCompanyId -lt 1) {
                                Write-Error "License $license_id response has a non-null 'company' without a valid numeric 'id'; update cancelled to avoid clearing company_id."
                                continue
                            }
                            $Parameters.Body['company_id'] = $parsedCompanyId
                        }
                    }

                    if ($needSeatGuard) {
                        $todayUtc = [datetime]::UtcNow.Date
                        $isInactive = $false
                        foreach ($dateProp in @('expiration_date', 'termination_date')) {
                            $hasDateProp = if ($currentIsDict) { $current.Contains($dateProp) } else { $null -ne $current.PSObject.Properties[$dateProp] }
                            if (-not $hasDateProp) { continue }
                            $rawDateVal = if ($currentIsDict) { $current[$dateProp] } else { $current.$dateProp }
                            if ($null -eq $rawDateVal) { continue }
                            if ($rawDateVal -is [datetime]) {
                                if ($rawDateVal.Date -le $todayUtc) { $isInactive = $true }
                                continue
                            }
                            $dateText = if ($rawDateVal -is [string]) {
                                $rawDateVal
                            }
                            elseif ($rawDateVal -is [System.Collections.IDictionary]) {
                                if ($rawDateVal.Contains('date') -and $null -ne $rawDateVal['date']) { [string]$rawDateVal['date'] }
                                elseif ($rawDateVal.Contains('datetime') -and $null -ne $rawDateVal['datetime']) { [string]$rawDateVal['datetime'] }
                                else { $null }
                            }
                            elseif ($null -ne $rawDateVal.PSObject.Properties['date'] -and $null -ne $rawDateVal.date) {
                                [string]$rawDateVal.date
                            }
                            elseif ($null -ne $rawDateVal.PSObject.Properties['datetime'] -and $null -ne $rawDateVal.datetime) {
                                [string]$rawDateVal.datetime
                            }
                            else {
                                $null
                            }
                            if (-not [string]::IsNullOrWhiteSpace($dateText)) {
                                $parsedDate = [datetime]::MinValue
                                if ([datetime]::TryParse($dateText, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$parsedDate) -and
                                    $parsedDate.Date -le $todayUtc) {
                                    $isInactive = $true
                                }
                            }
                        }

                        $hasReassignable = if ($currentIsDict) { $current.Contains('reassignable') } else { $null -ne $current.PSObject.Properties['reassignable'] }
                        $currentReassignable = if ($hasReassignable) { if ($currentIsDict) { $current['reassignable'] } else { $current.reassignable } } else { $null }
                        $hasSeats = if ($currentIsDict) { $current.Contains('seats') } else { $null -ne $current.PSObject.Properties['seats'] }
                        $currentSeats = if ($hasSeats) { if ($currentIsDict) { $current['seats'] } else { $current.seats } } else { $null }
                        $hasRemaining = if ($currentIsDict) { $current.Contains('remaining') } else { $null -ne $current.PSObject.Properties['remaining'] }
                        $currentRemaining = if ($hasRemaining) { if ($currentIsDict) { $current['remaining'] } else { $current.remaining } } else { $null }
                        $hasFreeSeats = if ($currentIsDict) { $current.Contains('free_seats_count') } else { $null -ne $current.PSObject.Properties['free_seats_count'] }
                        $currentFreeSeats = if ($hasFreeSeats) { if ($currentIsDict) { $current['free_seats_count'] } else { $current.free_seats_count } } else { $null }

                        $retiredCount = 0
                        if (-not $isInactive) {
                            if ($null -ne $currentRemaining -and $null -ne $currentFreeSeats) {
                                $counterDiff = [int]$currentRemaining - [int]$currentFreeSeats
                                if ($counterDiff -gt 0) {
                                    $retiredCount = $counterDiff
                                }
                            }
                            if ($changingSeats -and $null -ne $currentSeats -and $seats -lt [int]$currentSeats -and
                                $retiredCount -eq 0 -and $currentReassignable -eq $true) {
                                $seatRows = @(Get-SnipeitLicenseSeat -id $license_id -all -Session $effectiveSession -ErrorAction Stop)
                                foreach ($seatRow in $seatRows) {
                                    if ($null -eq $seatRow) { continue }
                                    $seatIsDict = $seatRow -is [System.Collections.IDictionary]
                                    $seatUser = if ($seatIsDict) { if ($seatRow.Contains('assigned_user')) { $seatRow['assigned_user'] } else { $null } } elseif ($null -ne $seatRow.PSObject.Properties['assigned_user']) { $seatRow.assigned_user } else { $null }
                                    $seatAsset = if ($seatIsDict) { if ($seatRow.Contains('assigned_asset')) { $seatRow['assigned_asset'] } else { $null } } elseif ($null -ne $seatRow.PSObject.Properties['assigned_asset']) { $seatRow.assigned_asset } else { $null }
                                    if ($null -ne $seatUser -or $null -ne $seatAsset) { continue }
                                    $seatDisabled = if ($seatIsDict) { if ($seatRow.Contains('disabled')) { $seatRow['disabled'] } else { $false } } elseif ($null -ne $seatRow.PSObject.Properties['disabled']) { $seatRow.disabled } else { $false }
                                    $hasCanCheckout = if ($seatIsDict) { $seatRow.Contains('user_can_checkout') } else { $null -ne $seatRow.PSObject.Properties['user_can_checkout'] }
                                    $seatCanCheckout = if ($hasCanCheckout) { if ($seatIsDict) { $seatRow['user_can_checkout'] } else { $seatRow.user_can_checkout } } else { $true }
                                    if ($seatDisabled -eq $true -or $seatCanCheckout -eq $false) {
                                        $retiredCount++
                                    }
                                }
                            }
                        }

                        if ($flipReassignableOn -and $currentReassignable -eq $false -and $retiredCount -gt 0) {
                            throw [System.InvalidOperationException]::new("License $license_id has $retiredCount retired non-reassignable seat(s); enabling reassignable causes Snipe-IT to misreport retired seats as free while blocking checkout. Set SNIPEITPS_SKIP_LICENSE_SEAT_GUARD=1 to override without disabling company_id preservation.")
                        }
                        if ($changingSeats -and $null -ne $currentSeats -and $seats -lt [int]$currentSeats -and $retiredCount -gt 0) {
                            throw [System.InvalidOperationException]::new("License $license_id has $retiredCount retired seat(s); reducing seats from $currentSeats to $seats deletes retired seats and allows laundering them back into free seats on Snipe-IT. Set SNIPEITPS_SKIP_LICENSE_SEAT_GUARD=1 to override without disabling company_id preservation.")
                        }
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
