function Resolve-SnipeitPatchPreservation {
    <#
    .SYNOPSIS
    Preserves existing company_id and validates quantity floors before PATCH updates.

    .DESCRIPTION
    Performs a pre-flight GET when PATCH omits company_id so unpatched Snipe-IT servers
    do not clear company_id to null via Company::getIdForCurrentUser(null). When the
    caller also supplies qty for quantity-tracked inventory, validates qty against the
    currently checked-out count (qty - remaining) before PATCH to avoid non-atomic
    metadata writes followed by HTTP 422.

    .PARAMETER Route
    Resource route template with placeholder (for example /api/v1/accessories/{id}).

    .PARAMETER PathParameter
    Hashtable of route token names to values for URI escaping.

    .PARAMETER EntityName
    Human-readable entity name used in error messages.

    .PARAMETER EntityId
    Numeric identifier of the target record.

    .PARAMETER Body
    Mutable per-record request body hashtable to enrich with preserved company_id.

    .PARAMETER RequestType
    HTTP method for the write operation (Patch or Put).

    .PARAMETER CompanyIdBound
    Indicates whether the caller explicitly supplied -company_id.

    .PARAMETER QtyBound
    Indicates whether the caller explicitly supplied -qty.

    .PARAMETER RequestedQty
    Requested absolute stock quantity when QtyBound is true.

    .PARAMETER SkipPreFlight
    Skips the pre-flight GET when specified.

    .PARAMETER Session
    Optional custom SnipeitSession instance.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Route,

        [Parameter(Mandatory = $true)]
        [hashtable]$PathParameter,

        [Parameter(Mandatory = $true)]
        [string]$EntityName,

        [Parameter(Mandatory = $true)]
        [int]$EntityId,

        [Parameter(Mandatory = $true)]
        [hashtable]$Body,

        [Parameter(Mandatory = $true)]
        [string]$RequestType,

        [Parameter(Mandatory = $true)]
        [bool]$CompanyIdBound,

        [Parameter(Mandatory = $false)]
        [bool]$QtyBound = $false,

        [Parameter(Mandatory = $false)]
        [Nullable[int]]$RequestedQty,

        [Parameter(Mandatory = $false)]
        [switch]$SkipPreFlight,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session
    )

    if ($SkipPreFlight -or $RequestType -ne 'Patch' -or ($CompanyIdBound -and -not $QtyBound)) {
        return $true
    }

    $rows = @()
    try {
        $rows = @(Invoke-SnipeitMethod -Route $Route -PathParameter $PathParameter -Method GET -Session $Session -ErrorAction Stop)
    } catch {
        $errRecord = if ($_.Exception -is [System.Management.Automation.ActionPreferenceStopException]) { $_.Exception.ErrorRecord } else { $_ }
        $PSCmdlet.WriteError($errRecord)
        return $false
    }
    if ($rows.Count -ne 1 -or $null -eq $rows[0]) {
        $msg = "Cannot preserve company_id for $EntityName ID ${EntityId}: pre-flight lookup failed. Pass -company_id explicitly or use -SkipPreFlight to bypass."
        $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new($msg),
            'SnipeitPreFlightLookupFailed',
            [System.Management.Automation.ErrorCategory]::InvalidResult,
            $EntityId
        ))
        return $false
    }

    $current = $rows[0]
    $currentId = 0L
    $rawId = if ($current -is [System.Collections.IDictionary]) {
        if ($current.Contains('id')) { $current['id'] } else { $null }
    } elseif ($null -ne $current.PSObject.Properties['id']) {
        $current.id
    } else {
        $null
    }

    if ($null -eq $rawId -or -not [long]::TryParse([string]$rawId, [ref]$currentId) -or $currentId -ne $EntityId) {
        $msg = "Cannot preserve company_id for $EntityName ID ${EntityId}: pre-flight lookup did not return matching ID $EntityId. Pass -company_id explicitly or use -SkipPreFlight to bypass."
        $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new($msg),
            'SnipeitPreFlightIdMismatch',
            [System.Management.Automation.ErrorCategory]::InvalidData,
            $EntityId
        ))
        return $false
    }

    $companyObj = if ($current -is [System.Collections.IDictionary]) {
        if ($current.Contains('company')) { $current['company'] } else { $null }
    } elseif ($null -ne $current.PSObject.Properties['company']) {
        $current.company
    } else {
        $null
    }

    if (-not $CompanyIdBound -and $null -ne $companyObj) {
        $rawCompanyId = if ($companyObj -is [System.Collections.IDictionary]) {
            if ($companyObj.Contains('id')) { $companyObj['id'] } else { $null }
        } elseif ($null -ne $companyObj.PSObject.Properties['id']) {
            $companyObj.id
        } else {
            $null
        }

        $parsedCompanyId = 0
        if ($null -ne $rawCompanyId -and [int]::TryParse([string]$rawCompanyId, [ref]$parsedCompanyId) -and $parsedCompanyId -gt 0) {
            $Body['company_id'] = $parsedCompanyId
        }
    }

    if ($QtyBound -and $null -ne $RequestedQty) {
        $rawQty = if ($current -is [System.Collections.IDictionary]) {
            if ($current.Contains('qty')) { $current['qty'] } else { $null }
        } elseif ($null -ne $current.PSObject.Properties['qty']) {
            $current.qty
        } else {
            $null
        }
        $rawRemaining = if ($current -is [System.Collections.IDictionary]) {
            if ($current.Contains('remaining') -and $null -ne $current['remaining']) { $current['remaining'] }
            elseif ($current.Contains('remaining_qty')) { $current['remaining_qty'] }
            else { $null }
        } elseif ($null -ne $current.PSObject.Properties['remaining'] -and $null -ne $current.remaining) {
            $current.remaining
        } elseif ($null -ne $current.PSObject.Properties['remaining_qty']) {
            $current.remaining_qty
        } else {
            $null
        }

        $parsedQty = 0
        $parsedRemaining = 0
        if ($null -ne $rawQty -and $null -ne $rawRemaining -and
            [int]::TryParse([string]$rawQty, [ref]$parsedQty) -and
            [int]::TryParse([string]$rawRemaining, [ref]$parsedRemaining)) {
            $checkedOut = $parsedQty - $parsedRemaining
            if ($checkedOut -gt 0 -and $RequestedQty -lt $checkedOut) {
                $msg = "$EntityName ID $EntityId has $checkedOut unit(s) currently checked out; qty cannot be reduced to $RequestedQty. Use -SkipPreFlight to bypass client validation."
                $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new($msg),
                    'SnipeitQuantityBelowCheckedOut',
                    [System.Management.Automation.ErrorCategory]::InvalidOperation,
                    $EntityId
                ))
                return $false
            }
        }
    }

    return $true
}
