<#
.SYNOPSIS
Tests connectivity and authentication against the configured Snipe-IT API endpoint.

.DESCRIPTION
Queries GET /api/v1/statuslabels?limit=1 with -PreserveResponse and verifies that the
server returns a structured Snipe-IT listing envelope containing a non-negative integer
total and an enumerable rows collection, rejecting HTML login pages, non-JSON strings,
and error envelopes while accepting valid empty instances with zero status labels.

.PARAMETER Session
Optional SnipeitSession or session dictionary to probe instead of the module session.
#>
function Test-SnipeitPSConnection {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $false)]
        [object]$Session
    )

    $Parameters = @{
        Api              = "$script:SnipeitApiPrefix/statuslabels"
        Method           = 'Get'
        GetParameters    = @{ 'limit' = 1 }
        PreserveResponse = $true
    }
    $probeUrl = if ($null -ne $Session) {
        if ($Session -is [System.Collections.IDictionary]) { $Session['url'] } else { $Session.Url }
    }
    else {
        $SnipeitPSSession.url
    }
    if ($PSBoundParameters.ContainsKey('Session') -and $null -ne $Session) {
        $Parameters['Session'] = $Session
    }
    Write-Verbose "Testing connection to $probeUrl."

    $result = Invoke-SnipeitMethod @Parameters
    if ($null -eq $result -or $result -is [string] -or $result -is [ValueType]) {
        return $false
    }

    $hasStatus = $false
    $statusVal = $null
    $hasTotal = $false
    $totalVal = $null
    $hasRows = $false
    $rowsVal = $null

    if ($result -is [System.Collections.IDictionary]) {
        $hasStatus = $result.Contains('status')
        if ($hasStatus) { $statusVal = $result['status'] }
        $hasTotal = $result.Contains('total')
        if ($hasTotal) { $totalVal = $result['total'] }
        $hasRows = $result.Contains('rows')
        if ($hasRows) { $rowsVal = $result['rows'] }
    } else {
        if ($null -ne $result.PSObject.Properties['status']) {
            $hasStatus = $true
            $statusVal = $result.status
        }
        if ($null -ne $result.PSObject.Properties['total']) {
            $hasTotal = $true
            $totalVal = $result.total
        }
        if ($null -ne $result.PSObject.Properties['rows']) {
            $hasRows = $true
            $rowsVal = $result.rows
        }
    }

    if ($hasStatus -and [string]$statusVal -eq 'error') {
        return $false
    }

    if (-not $hasTotal -or -not $hasRows -or $null -eq $totalVal -or $totalVal -is [bool]) {
        return $false
    }

    $parsedTotal = 0L
    $totalText = [System.Convert]::ToString($totalVal, [System.Globalization.CultureInfo]::InvariantCulture)
    if (-not [long]::TryParse($totalText, [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsedTotal) -or
        $parsedTotal -lt 0) {
        return $false
    }

    if ($null -eq $rowsVal -or $rowsVal -is [string] -or $rowsVal -is [System.Collections.IDictionary] -or $rowsVal -isnot [System.Collections.IEnumerable]) {
        return $false
    }

    Write-Verbose "Connection to $probeUrl tested successfully."
    return $true
}
