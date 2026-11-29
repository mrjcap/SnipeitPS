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

    begin{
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
    }

    process {
        foreach($license_id in $id) {
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/licenses/$license_id"
                Method = $RequestType
                Session = $Session
                Body   = $Values.Clone()
            }

            if ($PSCmdlet.ShouldProcess("License ID $license_id", $MyInvocation.MyCommand.Name)) {
                $skipPreflight = ($env:SNIPEITPS_SKIP_PREFLIGHT -eq '1')
                $needCompany = -not $PSBoundParameters.ContainsKey('company_id')
                $flipReassignableOn = ($PSBoundParameters.ContainsKey('reassignable') -and $reassignable -eq $true)
                $changingSeats = $PSBoundParameters.ContainsKey('seats')
                if (-not $skipPreflight -and ($needCompany -or $flipReassignableOn -or $changingSeats)) {
                    $current = Invoke-SnipeitMethod -Api $Parameters.Api -Method GET -Session $Session
                    if ($null -eq $current) {
                        Write-Error "Cannot preserve settings for License $license_id because its pre-flight lookup failed."
                        continue
                    }
                    if ($needCompany) {
                        if (-not $current.PSObject.Properties['company']) {
                            Write-Error "License $license_id response is missing 'company'; update cancelled to avoid clearing company_id."
                            continue
                        }
                        $Parameters.Body['company_id'] = if ($null -ne $current.company -and $null -ne $current.company.id) { [int]$current.company.id } else { $null }
                    }
                    $retiredCount = 0
                    if ($current.PSObject.Properties['reassignable'] -and $current.reassignable -eq $false -and
                        $current.PSObject.Properties['remaining'] -and $current.PSObject.Properties['free_seats_count'] -and
                        $null -ne $current.remaining -and $null -ne $current.free_seats_count) {
                        $retiredCount = [int]$current.remaining - [int]$current.free_seats_count
                    }
                    if ($flipReassignableOn -and $retiredCount -gt 0) {
                        throw [System.InvalidOperationException]::new("License $license_id has $retiredCount retired non-reassignable seat(s); enabling reassignable causes Snipe-IT to misreport retired seats as free while blocking checkout. Set SNIPEITPS_SKIP_PREFLIGHT=1 to override.")
                    }
                    if ($changingSeats -and $current.PSObject.Properties['seats'] -and $null -ne $current.seats -and $seats -lt [int]$current.seats -and $retiredCount -gt 0) {
                        throw [System.InvalidOperationException]::new("License $license_id has $retiredCount retired seat(s); reducing seats from $($current.seats) to $seats deletes retired seats and allows laundering them back into free seats on Snipe-IT. Set SNIPEITPS_SKIP_PREFLIGHT=1 to override.")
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
