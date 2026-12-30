<#
.SYNOPSIS
Lists pending checkout requests visible to an administrator.
.DESCRIPTION
Queries GET /api/v1/requests. Results respect server permissions and company scoping.
Rows expose request_id instead of id. Nested requestable IDs remain unchanged.
This queue contains pending requests only. There is no admin approval,
fulfillment, or cancellation API in this server revision.
Use PreserveResponse for the unmodified response envelope. It takes precedence over all.
.PARAMETER user_id
Positive requesting user ID to filter by.
.PARAMETER requestable_type
Resource class to filter by. Sends the corresponding App\Models class name.
.PARAMETER search
Server-side search text.
.PARAMETER sort
Sort column. Defaults to requested_at. Also accepts start_date, end_date,
quantity, or requestable.remaining. On unpatched servers, superuser requests
sorted by requestable.remaining can return HTTP 500 when soft-deleted
requestables exist; unless -PreserveResponse is specified, this cmdlet catches
HTTP 500, retries with requested_at, and sorts client-side by requestable.remaining.
.PARAMETER order
Sort direction. Defaults to desc.
.PARAMETER limit
Records per page, from 1 to 500. Defaults to 50.
.PARAMETER offset
Nonnegative row offset.
.PARAMETER all
Streams rows across pages until the total is reached or an empty page is returned.
.PARAMETER PreserveResponse
Returns the first complete response without row normalization.
.PARAMETER Session
Optional custom SnipeitSession instance.
.EXAMPLE
Get-SnipeitCheckoutRequest -Session $session
#>
function Get-SnipeitCheckoutRequest {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [ValidateRange(1, [int]::MaxValue)]
        [int]$user_id,
        [ValidateSet('Asset', 'AssetModel', 'Accessory', 'Consumable', 'Component', 'License')]
        [string]$requestable_type,
        [string]$search,
        [ValidateSet('requested_at', 'start_date', 'end_date', 'quantity', 'requestable.remaining')]
        [string]$sort = 'requested_at',
        [ValidateSet('asc', 'desc')]
        [string]$order = 'desc',
        [ValidateRange(1, 500)]
        [int]$limit = 50,
        [ValidateRange(0, [int]::MaxValue)]
        [int]$offset = 0,
        [switch]$all,
        [switch]$PreserveResponse,
        [SnipeitSession]$Session
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
    }

    process {

        $effectiveLimit = if ($all -and -not $PSBoundParameters.ContainsKey('limit')) { 500 } else { $limit }
        $query = @{ limit = $effectiveLimit; offset = $offset }
        if ($PSBoundParameters.ContainsKey('requestable_type')) { $query['requestable_type'] = "App\Models\$requestable_type" }
        $query['sort'] = $sort
        $query['order'] = $order
        if ($PSBoundParameters.ContainsKey('user_id')) { $query['user_id'] = $user_id }
        if ($PSBoundParameters.ContainsKey('search')) { $query['search'] = $search }
        if ($sort -eq 'requestable.remaining' -and -not $PreserveResponse) {
            $caughtError = $null
            $streamErrors = [System.Collections.Generic.List[System.Management.Automation.ErrorRecord]]::new()
            $streamState = @{ EmittedAny = $false }
            try {
                Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/requests" -Method Get -GetParameters $query -Session $effectiveSession -Paginate:$all -ErrorAction Continue 2>&1 | ForEach-Object {
                    if ($_ -is [System.Management.Automation.ErrorRecord]) {
                        $streamErrors.Add($_)
                    }
                    else {
                        $streamState['EmittedAny'] = $true
                        $_
                    }
                }
            }
            catch {
                $caughtError = $_
            }
            $errRecord = if ($null -ne $caughtError) {
                if ($caughtError.Exception -is [System.Management.Automation.ActionPreferenceStopException]) { $caughtError.Exception.ErrorRecord } else { $caughtError }
            }
            elseif ($streamErrors.Count -gt 0) {
                $streamErrors[0]
            }
            else {
                $null
            }
            if ($null -ne $errRecord) {
                $errMsg = [string]$errRecord.Exception.Message
                $targetObj = $errRecord.TargetObject
                $targetStatusCode = $null
                if ($targetObj -is [System.Collections.IDictionary] -and $targetObj.Contains('StatusCode')) {
                    $targetStatusCode = $targetObj['StatusCode']
                }
                elseif ($null -ne $targetObj -and $null -ne $targetObj.PSObject.Properties['StatusCode']) {
                    $targetStatusCode = $targetObj.StatusCode
                }
                $isServerError = if ($null -ne $targetStatusCode) {
                    $targetStatusCode -eq 500
                }
                else {
                    $errMsg -match '(?i)^HTTP 500\b'
                }
                if (-not $streamState['EmittedAny'] -and $isServerError) {
                    Write-Warning "GET /api/v1/requests with -sort 'requestable.remaining' returned HTTP 500 (known unpatched server bug when soft-deleted requestables exist). Retrying with -sort 'requested_at' and sorting client-side."
                    $fallbackQuery = $query.Clone()
                    $fallbackQuery['sort'] = 'requested_at'
                    $fallbackQuery['offset'] = 0
                    $fallbackQuery['limit'] = 500
                    $rows = @(Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/requests" -Method Get -GetParameters $fallbackQuery -Session $effectiveSession -Paginate -ErrorAction Stop)
                    $sortedRows = @($rows | Sort-Object -Property {
                            $reqObj = if ($_ -is [System.Collections.IDictionary] -and $_.Contains('requestable')) { $_['requestable'] }
                            elseif ($null -ne $_ -and $null -ne $_.PSObject.Properties['requestable']) { $_.requestable }
                            else { $null }
                            $rem = if ($reqObj -is [System.Collections.IDictionary] -and $reqObj.Contains('remaining')) { $reqObj['remaining'] }
                            elseif ($null -ne $reqObj -and $null -ne $reqObj.PSObject.Properties['remaining']) { $reqObj.remaining }
                            else { $null }
                            $num = 0L
                            if ($null -ne $rem -and [long]::TryParse([string]$rem, [ref]$num)) {
                                $num
                            }
                            elseif ($order -eq 'desc') {
                                [long]::MinValue
                            }
                            else {
                                [long]::MaxValue
                            }
                        } -Descending:($order -eq 'desc'))
                    if ($all) {
                        if ($offset -gt 0) {
                            $sortedRows = @($sortedRows | Select-Object -Skip $offset)
                        }
                    }
                    else {
                        $sortedRows = @($sortedRows | Select-Object -Skip $offset -First $limit)
                    }
                    $sortedRows
                }
                elseif ($null -ne $caughtError) {
                    throw $caughtError
                }
                else {
                    foreach ($nonFatal in $streamErrors) {
                        $PSCmdlet.WriteError($nonFatal)
                    }
                }
            }
        }
        else {
            Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/requests" -Method Get -GetParameters $query -Session $effectiveSession -Paginate:$all -PreserveResponse:$PreserveResponse
        }
    }
}
