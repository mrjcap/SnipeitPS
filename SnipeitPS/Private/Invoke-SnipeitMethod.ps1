<#
    .SYNOPSIS
    Make an API request to Snipe-IT

    .PARAMETER Api
    API part of URL. prefix with slash ie. "$script:SnipeitApiPrefix/hardware"
    Legacy parameter retained for backward compatibility.

    .PARAMETER Route
    Route template with {token} placeholders (e.g. "/api/v1/hardware/bytag/{tag}").
    Tokens are automatically escaped via [System.Uri]::EscapeDataString().

    .PARAMETER PathParameter
    Hashtable of token names to values for Route template resolution.

    .PARAMETER Method
    Method of the invocation, one of the following: "GET", "POST", "PUT", "PATCH" or "DELETE"

    .PARAMETER Body
    Request body as hashtable. Needed for post, put and patch

    .PARAMETER ImageFieldName
    Wire field for the image upload. User endpoints require avatar; other endpoints use image.

    .PARAMETER GetParameters
    Get-Parameters as hashtable.

    .PARAMETER Paginate
    When set, automatically fetches all pages by incrementing offset and streaming
    each record to the pipeline as it arrives.

    .PARAMETER PreserveResponse
    Returns the original success response envelope instead of extracting payload or rows.
    Business errors still use the error stream, with the response in TargetObject.
    Bulk responses always preserve status, messages, and results, independent of this switch.

    .PARAMETER Session
    Optional SnipeitSession instance or session hashtable. Defaults to global session if omitted.
#>

function Invoke-SnipeitMethod {
    [CmdletBinding()]
    [OutputType(
        [PSObject]
    )]

    param (

        [Parameter(Mandatory = $false)]
        [string]$Api,

        [Parameter(Mandatory = $false)]
        [string]$Route,

        [Parameter(Mandatory = $false)]
        [Alias('PathParameters', 'RouteTokens')]
        [Hashtable]$PathParameter,

        [ValidateSet("GET", "POST", "PUT", "PATCH", "DELETE")]
        [string]$Method = "GET",

        [Hashtable]$Body,

        [ValidateSet('image', 'avatar')]
        [string]$ImageFieldName = 'image',

        [Hashtable]$GetParameters,

        [switch]$Paginate,

        [switch]$PreserveResponse,

        [bool]$NormalizeIdentity = $true,

        [Parameter(Mandatory = $false)]
        [object]$Session,

        [switch]$PaginationContinuation
    )

    BEGIN {
        if (($Method -in ("POST", "PUT", "PATCH")) -and (-not $Body)) {
            $message = "The following parameters are required when using the ${Method} parameter: Body."
            throw [System.ArgumentException]::new($message)
        }

        if (-not $Api -and -not $Route) {
            throw [System.ArgumentException]::new("Either -Api or -Route must be specified.")
        }

        $resolvedRoute = $null
        if ($Route) {
            $resolvedRoute = $Route
            if ($PathParameter) {
                foreach ($key in $PathParameter.Keys) {
                    $rawValue = [string]$PathParameter[$key]
                    $unescaped = try { [System.Uri]::UnescapeDataString($rawValue) } catch { $rawValue }
                    if ($rawValue -match '\.\.' -or $unescaped -match '\.\.') {
                        throw [System.ArgumentException]::new("Path parameter '$key' contains invalid traversal sequence: '$rawValue'")
                    }
                    $escapedValue = [System.Uri]::EscapeDataString($rawValue)
                    $escapedKey = [System.Text.RegularExpressions.Regex]::Escape($key)
                    $resolvedRoute = $resolvedRoute -replace "\{$escapedKey\}", $escapedValue
                }
            }
        }

        if ($Paginate) {
            $activeSession = Resolve-SnipeitPinnedSession -Session $Session -RequireCredentials
            if ($activeSession -is [System.Collections.IDictionary]) {
                $endpoint = Resolve-SnipeitSessionEndpoint -Session $activeSession -RequireCredentials
                [string]$Url = ([string]$endpoint.Url).Trim().TrimEnd('/')
            }
            else {
                [string]$Url = ([string]$activeSession.Url).Trim().TrimEnd('/')
            }
        }
        else {
            $endpoint = Resolve-SnipeitSessionEndpoint -Session $Session -RequireCredentials
            $activeSession = $endpoint.Session
            [string]$Url = ([string]$endpoint.Url).Trim().TrimEnd('/')
        }

        if ($Route) {
            $normalizedRoute = if ($resolvedRoute.StartsWith('/')) { $resolvedRoute } else { "/$resolvedRoute" }
            $apiUri = "$Url$normalizedRoute"
        }
        else {
            $normalizedApi = if ($Api.StartsWith('/')) { $Api } else { "/$Api" }
            $apiUri = "$Url$normalizedApi"
        }
    }

    PROCESS {
        $isReadOnlyPost = ($Method -eq 'POST' -and $resolvedRoute -match '(?i)/fieldsets/\{?[^/]+\}?/fields')
        if ($WhatIfPreference -and ($Method -in ("POST", "PUT", "PATCH", "DELETE")) -and -not $isReadOnlyPost) {
            Write-Verbose "[$($MyInvocation.MyCommand.Name)] WhatIf active: skipping $Method to $apiUri"
            return
        }

        $GetParameters_Original = if ($GetParameters) { $GetParameters.Clone() } else { $null }

        if ($GetParameters) {
            if ($DebugPreference -ne 'SilentlyContinue') {
                Write-Debug "Using `$GetParameters: $($GetParameters | Out-String)"
            }
            $querySuffix = ConvertTo-GetParameter $GetParameters
            if ($querySuffix) {
                if ($apiUri -like "*[?]*") {
                    $uriParts = $apiUri -split '\?', 2
                    $existingPairs = @($uriParts[1] -split '&' | Where-Object {
                            if ([string]::IsNullOrEmpty($_)) { return $false }
                            $pairKey = [System.Net.WebUtility]::UrlDecode(($_ -split '=', 2)[0])
                            -not $GetParameters.ContainsKey($pairKey)
                        })
                    $newQuery = $querySuffix.TrimStart('?')
                    $combinedQuery = if ($existingPairs.Count -gt 0) {
                        ($existingPairs -join '&') + '&' + $newQuery
                    }
                    else {
                        $newQuery
                    }
                    [string]$apiUri = "$($uriParts[0])?$combinedQuery"
                }
                else {
                    [string]$apiUri = $apiUri + $querySuffix
                }
            }
            $GetParameters = $null
        }

        $splatParameters = @{
            Uri    = $apiUri
            Method = $Method
        }

        $effectiveBody = if ($null -ne $Body) { $Body.Clone() } else { $null }

        if ($null -ne $effectiveBody -and $effectiveBody.ContainsKey('image')) {
            try {
                if ($script:IsPowerShell7) {
                    $effectiveBody['image'] = Get-Item $effectiveBody['image'] -ErrorAction Stop
                    $effectiveBody['_method'] = $Method
                    $splatParameters["Method"] = 'POST'
                    $splatParameters["Form"] = $effectiveBody
                }
                else {
                    $mimetype = 'application/octet-stream'
                    try {
                        Add-Type -AssemblyName "System.Web"
                        $mimetype = [System.Web.MimeMapping]::GetMimeMapping($effectiveBody['image'])
                    }
                    catch {
                        Write-Debug "MimeMapping resolution failed for '$($effectiveBody['image'])', defaulting to $($mimetype). Error: $_"
                    }
                    $effectiveBody['image'] = 'data:' + $mimetype + ';base64,' + [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($effectiveBody['image']))
                }
                if ($ImageFieldName -ne 'image') {
                    $effectiveBody[$ImageFieldName] = $effectiveBody['image']
                    $effectiveBody.Remove('image')
                }
            }
            catch {
                Write-Error "Failed to process image file '$($effectiveBody['image'])': $_"
                return
            }
        }

        $useMultipartUpload = $false
        $multipartFiles = $null
        $multipartFields = $null
        if ($null -ne $effectiveBody -and $effectiveBody.ContainsKey('file')) {
            try {
                $fileCandidate = $effectiveBody['file']
                $resolvedUploadPath = if ($fileCandidate -is [System.IO.FileInfo]) { $fileCandidate.FullName } else { [string]$fileCandidate }
                if ([string]::IsNullOrWhiteSpace($resolvedUploadPath) -or -not (Test-Path -LiteralPath $resolvedUploadPath -PathType Leaf)) {
                    throw [System.IO.FileNotFoundException]::new("Cannot find file '$resolvedUploadPath'.", $resolvedUploadPath)
                }
                $multipartFiles = @((Resolve-Path -LiteralPath $resolvedUploadPath).Path)
                $multipartFields = @{}
                foreach ($entry in $effectiveBody.GetEnumerator()) {
                    if ([string]$entry.Key -ine 'file') {
                        $multipartFields[$entry.Key] = $entry.Value
                    }
                }
                if (-not [string]::Equals($Method, 'POST', [System.StringComparison]::OrdinalIgnoreCase)) {
                    $multipartFields['_method'] = $Method
                }
                $useMultipartUpload = $true
            }
            catch {
                Write-Error "Failed to process file '$($effectiveBody['file'])': $_"
                return
            }
        }

        if ($effectiveBody -and -not $splatParameters.ContainsKey('Form') -and -not $useMultipartUpload) {
            $splatParameters["Body"] = [System.Text.Encoding]::UTF8.GetBytes(($effectiveBody | ConvertTo-Json -Depth 10 -Compress))
        }

        if ($DebugPreference -ne 'SilentlyContinue' -and $null -ne $effectiveBody) {
            $debugBody = $effectiveBody.Clone()
            foreach ($key in @('password', 'password_confirmation', 'ldaptest_password', 'apiKey', 'api_key', 'token', 'secret')) {
                if ($debugBody.ContainsKey($key)) {
                    $debugBody[$key] = '[REDACTED]'
                }
            }
            Write-Debug "$($debugBody | ConvertTo-Json -Depth 4)"
        }

        if ($VerbosePreference -ne 'SilentlyContinue') {
            Write-Verbose "[$($MyInvocation.MyCommand.Name)] Invoking method $Method to URI $apiUri"
        }
        if ($useMultipartUpload) {
            $webResponse = Send-SnipeitMultipart -Uri $apiUri -Files $multipartFiles -Fields $multipartFields -FileFieldName 'file[]' -Method 'POST' -Session $activeSession -PreserveResponse -LegacyErrors
        }
        else {
            $webResponse = Invoke-SnipeitHttpRequest -Request $splatParameters -Session $activeSession -LegacyErrors -PaginationContinuation:$PaginationContinuation
        }

        if ($DebugPreference -ne 'SilentlyContinue') {
            Write-Debug "[$($MyInvocation.MyCommand.Name)] Executed WebRequest."
        }

        if ($webResponse) {
            try {
                $isRespDict = $webResponse -is [System.Collections.IDictionary]
                if ($isRespDict) {
                    $statusVal = $webResponse['status']
                    $messagesVal = $webResponse['messages']
                    $statusCodeVal = $webResponse['StatusCode']
                    $hasPayload = $webResponse.Contains('payload')
                    $hasRows = $webResponse.Contains('rows')
                    $hasTotal = $webResponse.Contains('total')
                }
                else {
                    $respProps = $webResponse.PSObject.Properties
                    $pStatus = $respProps['status']
                    $pMessages = $respProps['messages']
                    $pStatusCode = $respProps['StatusCode']
                    $statusVal = if ($null -ne $pStatus) { $pStatus.Value } else { $null }
                    $messagesVal = if ($null -ne $pMessages) { $pMessages.Value } else { $null }
                    $statusCodeVal = if ($null -ne $pStatusCode) { $pStatusCode.Value } else { $null }
                    $hasPayload = $null -ne $respProps['payload']
                    $hasRows = $null -ne $respProps['rows']
                    $hasTotal = $null -ne $respProps['total']
                }

                $targetRoute = if ($Route) { $Route } else { $Api }
                $routeMeta = $null
                $routeMetaCached = (-not [string]::IsNullOrEmpty($targetRoute)) -and
                    ($null -ne $script:SnipeitRouteMetadataCache) -and
                    $script:SnipeitRouteMetadataCache.TryGetValue($targetRoute, [ref]$routeMeta)
                if ($routeMetaCached) {
                    $targetTypeName = $routeMeta.TypeName
                    $needsIdentity = $routeMeta.NeedsIdentity
                }
                else {
                    $targetTypeName = $null
                    if ($targetRoute -match '(?i)/dashboard/categories(?:\?|$)') { $targetTypeName = 'SnipeitPS.DashboardCategorySummary' }
                    elseif ($targetRoute -match '(?i)/dashboard/companies(?:\?|$)') { $targetTypeName = 'SnipeitPS.DashboardCompanySummary' }
                    elseif ($targetRoute -match '(?i)/dashboard/locations(?:\?|$)') { $targetTypeName = 'SnipeitPS.DashboardLocationSummary' }
                    elseif ($targetRoute -match '(?i)/models/[^/]+/assets(?:\?|$)') { $targetTypeName = 'SnipeitPS.Asset' }
                    elseif ($targetRoute -match '(?i)/users/[^/]+/consumables(?:\?|$)') { $targetTypeName = 'SnipeitPS.Consumable' }
                    elseif ($targetRoute -match '(?i)/low-stock(?:\?|$)') { $targetTypeName = 'SnipeitPS.LowStockItem' }
                    elseif ($targetRoute -match '(?i)/api/v1/requests(?:\?|$)') { $targetTypeName = 'SnipeitPS.CheckoutRequest' }
                    elseif ($targetRoute -match '(?i)/selectlist') { $targetTypeName = 'SnipeitPS.SelectListItem' }
                    elseif ($targetRoute -match '(?i)/history') { $targetTypeName = 'SnipeitPS.HistoryEntry' }
                    elseif ($targetRoute -match '(?i)/account/personal-access-tokens') { $targetTypeName = 'SnipeitPS.PersonalAccessToken' }
                    elseif ($targetRoute -match '(?i)/account/requests') { $targetTypeName = 'SnipeitPS.AccountRequest' }
                    elseif ($targetRoute -match '(?i)/account/eulas') { $targetTypeName = 'SnipeitPS.AccountEula' }
                    elseif ($targetRoute -match '(?i)/account/requestable/hardware') { $targetTypeName = 'SnipeitPS.Asset' }
                    elseif ($targetRoute -match '(?i)/hardware/[^/]+/assigned/accessories') { $targetTypeName = 'SnipeitPS.AssetAssignedAccessory' }
                    elseif ($targetRoute -match '(?i)/hardware/[^/]+/assigned/components') { $targetTypeName = 'SnipeitPS.AssetAssignedComponent' }
                    elseif ($targetRoute -match '(?i)/locations/[^/]+/assigned/accessories') { $targetTypeName = 'SnipeitPS.LocationAssignedAccessory' }
                    elseif ($targetRoute -match '(?i)/hardware/[^/]+/assigned/assets|/locations/[^/]+/assigned/assets|/locations/[^/]+/assets') { $targetTypeName = 'SnipeitPS.Asset' }
                    elseif ($targetRoute -match '(?i)/hardware|/audit') { $targetTypeName = 'SnipeitPS.Asset' }
                    elseif ($targetRoute -match '(?i)/users/ldapsync') { $targetTypeName = 'SnipeitPS.LdapSyncResult' }
                    elseif ($targetRoute -match '(?i)/users/[^/]+/email') { $targetTypeName = 'SnipeitPS.UserInventoryEmailResult' }
                    elseif ($targetRoute -match '(?i)/users') { $targetTypeName = 'SnipeitPS.User' }
                    elseif ($targetRoute -match '(?i)/licenses') { $targetTypeName = 'SnipeitPS.License' }
                    elseif ($targetRoute -match '(?i)/models') { $targetTypeName = 'SnipeitPS.Model' }
                    elseif ($targetRoute -match '(?i)/categories') { $targetTypeName = 'SnipeitPS.Category' }
                    elseif ($targetRoute -match '(?i)/locations') { $targetTypeName = 'SnipeitPS.Location' }
                    elseif ($targetRoute -match '(?i)/statuslabels/assets/') { $targetTypeName = 'SnipeitPS.StatusCount' }
                    elseif ($targetRoute -match '(?i)/statuslabels|/status') { $targetTypeName = 'SnipeitPS.Status' }
                    elseif ($targetRoute -match '(?i)/companies') { $targetTypeName = 'SnipeitPS.Company' }
                    elseif ($targetRoute -match '(?i)/suppliers') { $targetTypeName = 'SnipeitPS.Supplier' }
                    elseif ($targetRoute -match '(?i)/departments') { $targetTypeName = 'SnipeitPS.Department' }
                    elseif ($targetRoute -match '(?i)/accessories') { $targetTypeName = 'SnipeitPS.Accessory' }
                    elseif ($targetRoute -match '(?i)/consumables') { $targetTypeName = 'SnipeitPS.Consumable' }
                    elseif ($targetRoute -match '(?i)/components') { $targetTypeName = 'SnipeitPS.Component' }
                    elseif ($targetRoute -match '(?i)/groups') { $targetTypeName = 'SnipeitPS.Group' }
                    elseif ($targetRoute -match '(?i)/fields(?:/|$)|/customfields(?:/|$)') { $targetTypeName = 'SnipeitPS.CustomField' }
                    elseif ($targetRoute -match '(?i)/fieldsets') { $targetTypeName = 'SnipeitPS.Fieldset' }
                    elseif ($targetRoute -match '(?i)/maintenances') { $targetTypeName = 'SnipeitPS.AssetMaintenance' }
                    elseif ($targetRoute -match '(?i)/activity') { $targetTypeName = 'SnipeitPS.Activity' }
                    elseif ($targetRoute -match '(?i)/kits(?:$|/|\?)') { $targetTypeName = 'SnipeitPS.Kit' }
                    elseif ($targetRoute -match '(?i)/reports/depreciation(?:$|/|\?)') { $targetTypeName = 'SnipeitPS.DepreciationReportEntry' }
                    elseif ($targetRoute -match '(?i)/reports/activity/chart') { $targetTypeName = 'SnipeitPS.ActivityChart' }
                    elseif ($targetRoute -match '(?i)/depreciations(?:$|/|\?)') { $targetTypeName = 'SnipeitPS.Depreciation' }
                    elseif ($targetRoute -match '(?i)/labels(?:$|/|\?)') { $targetTypeName = 'SnipeitPS.LabelDefinition' }
                    elseif ($targetRoute -match '(?i)/notes(?:$|/|\?)') { $targetTypeName = 'SnipeitPS.AssetNote' }
                    elseif ($targetRoute -match '(?i)/settings/login-attempts') { $targetTypeName = 'SnipeitPS.LoginAttempt' }
                    elseif ($targetRoute -match '(?i)/settings/ldaptestlogin') { $targetTypeName = 'SnipeitPS.LdapLoginTestResult' }
                    elseif ($targetRoute -match '(?i)/settings/ldaptest') { $targetTypeName = 'SnipeitPS.LdapTestResult' }
                    elseif ($targetRoute -match '(?i)/settings/mailtest') { $targetTypeName = 'SnipeitPS.MailTestResult' }
                    elseif ($targetRoute -match '(?i)/settings/purge_barcodes') { $targetTypeName = 'SnipeitPS.PurgeBarcodesResult' }

                    $needsIdentity = ($targetRoute -match '/users/[^/]+/(accessories|licenses|consumables)(?:\?|$)') -or
                        ($targetRoute -match '/account/requestable/(models|accessories|consumables|components|licenses)(?:\?|$)') -or
                        ($targetRoute -match '/(?:account/)?requests(?:\?|$)')

                    if (-not [string]::IsNullOrEmpty($targetRoute) -and $null -ne $script:SnipeitRouteMetadataCache) {
                        $maxRouteEntries = if ($script:SnipeitRouteMetadataCacheMax -gt 0) { $script:SnipeitRouteMetadataCacheMax } else { 512 }
                        if ($script:SnipeitRouteMetadataCache.Count -ge $maxRouteEntries) {
                            $script:SnipeitRouteMetadataCache.Clear()
                        }
                        [void]$script:SnipeitRouteMetadataCache.TryAdd($targetRoute, [pscustomobject]@{
                            TypeName      = $targetTypeName
                            NeedsIdentity = $needsIdentity
                        })
                    }
                }

                if ($statusVal -eq "error") {
                    Write-Verbose "[$($MyInvocation.MyCommand.Name)] An error response was received ... resolving"
                    if ($messagesVal -is [System.Management.Automation.PSCustomObject] -or $messagesVal -is [System.Collections.IDictionary]) {
                        $formattedParts = [System.Collections.Generic.List[string]]::new()
                        $msgProps = if ($messagesVal -is [System.Collections.IDictionary]) {
                            $messagesVal.GetEnumerator()
                        }
                        else {
                            $messagesVal.PSObject.Properties
                        }
                        foreach ($prop in $msgProps) {
                            $fieldName = if ($null -ne $prop.Key) { $prop.Key } elseif ($null -ne $prop.Name) { $prop.Name } else { "$prop" }
                            $fieldErrors = $prop.Value
                            if ($fieldErrors -is [System.Collections.IEnumerable] -and $fieldErrors -isnot [string]) {
                                foreach ($msg in $fieldErrors) {
                                    $formattedParts.Add("Validation failed for '$fieldName': $msg")
                                }
                            }
                            else {
                                $formattedParts.Add("Validation failed for '$fieldName': $fieldErrors")
                            }
                        }
                        $errMsg = $formattedParts -join [System.Environment]::NewLine
                    }
                    else {
                        $payloadString = if ($hasPayload -and $webResponse -is [System.Collections.IDictionary]) { $webResponse['payload'] } elseif ($hasPayload) { $webResponse.payload } else { $null }
                        if ($messagesVal) {
                            $errMsg = ($messagesVal | Out-String).Trim()
                        }
                        elseif ($payloadString -is [string] -and -not [string]::IsNullOrWhiteSpace($payloadString)) {
                            $errMsg = $payloadString.Trim()
                        }
                        else {
                            $errMsg = "Snipe-IT API returned error status."
                        }
                    }
                    $targetPayload = if ($webResponse -is [System.Management.Automation.PSCustomObject]) {
                        $webResponse.PSObject.Copy()
                    }
                    else {
                        $webResponse
                    }
                    if ($null -ne $targetPayload -and $targetPayload.PSObject.Properties['payload']) {
                        $payloadCopy = if ($targetPayload.payload -is [System.Management.Automation.PSCustomObject]) {
                            $targetPayload.payload.PSObject.Copy()
                        }
                        else {
                            $targetPayload.payload
                        }
                        foreach ($k in @('password', 'password_confirmation', 'apiKey', 'api_key', 'token', 'secret')) {
                            if ($null -ne $payloadCopy -and $payloadCopy.PSObject.Properties[$k]) {
                                $payloadCopy.$k = '[REDACTED]'
                            }
                        }
                        $targetPayload.payload = $payloadCopy
                    }
                    $errRecord = [System.Management.Automation.ErrorRecord]::new(
                        [System.Exception]::new($errMsg),
                        'SnipeitApiError',
                        [System.Management.Automation.ErrorCategory]::InvalidData,
                        $targetPayload
                    )
                    Write-Error -ErrorRecord $errRecord
                }
                elseif ($statusCodeVal -eq 'Unauthorized' -or $statusCodeVal -eq 401) {
                    Write-Verbose "[$($MyInvocation.MyCommand.Name)] An Unauthorized response was received"
                    Write-Error "Cannot connect to Snipe-IT: Unauthorized."
                    return
                }
                else {
                    if ($VerbosePreference -ne 'SilentlyContinue') {
                        Write-Verbose "Status: $statusVal"
                        Write-Verbose "Messages: $messagesVal"
                    }

                    $hasResults = if ($isRespDict) {
                        $webResponse.Contains('results')
                    }
                    else {
                        $null -ne $respProps['results']
                    }
                    if ($hasResults -or $PreserveResponse) {
                        $webResponse
                    }
                    elseif ($Paginate -and $hasRows -and $hasTotal) {
                        $totalRecords = if ($webResponse -is [System.Collections.IDictionary]) { [int]$webResponse['total'] } else { [int]$webResponse.total }
                        [array]$pageRows = if ($webResponse -is [System.Collections.IDictionary]) { $webResponse['rows'] } else { $webResponse.rows }
                        $pageLimit = if ($GetParameters_Original -and $GetParameters_Original.ContainsKey('limit')) {
                            [int]$GetParameters_Original['limit']
                        }
                        else { 50 }

                        if ($null -ne $pageRows -and $pageRows.Count -gt 0) {
                            if ($targetTypeName) {
                                $fastRuntime = if ($script:SnipeitAcceleratorEnabled) { $script:SnipeitFastRuntimeType } else { $null }
                                if ($null -eq $fastRuntime -and $script:SnipeitAcceleratorEnabled -and -not $script:SnipeitFastRuntimeFailed) {
                                    $fastRuntime = Get-SnipeitFastRuntime -ItemCount $pageRows.Count
                                }
                                if ($null -ne $fastRuntime) {
                                    $fastRuntime::TagRows($pageRows, $targetTypeName)
                                }
                                else {
                                    foreach ($row in $pageRows) {
                                        if ($row -is [System.Management.Automation.PSObject] -and -not $row.PSObject.TypeNames.Contains($targetTypeName)) {
                                            $row.PSObject.TypeNames.Insert(0, $targetTypeName)
                                        }
                                    }
                                }
                            }
                            if ($needsIdentity) {
                                for ($rowIdx = 0; $rowIdx -lt $pageRows.Count; $rowIdx++) {
                                    ConvertTo-SnipeitResourceIdentity -InputObject $pageRows[$rowIdx] -Route $targetRoute -NormalizeIdentity:$NormalizeIdentity
                                }
                            }
                            else {
                                $PSCmdlet.WriteObject($pageRows, $true)
                            }
                        }

                        $offset = if ($GetParameters_Original -and $GetParameters_Original.ContainsKey('offset')) {
                            [int]$GetParameters_Original['offset'] + $pageRows.Count
                        }
                        else { $pageRows.Count }
                        $maxOffset = [Math]::Min($totalRecords, 10000000)

                        if ($offset -lt $maxOffset -and $pageRows.Count -gt 0) {
                            $nextPath = if ($Route) { $resolvedRoute } else { $Api }
                            $normalizedNextPath = if ($nextPath.StartsWith('/')) { $nextPath } else { "/$nextPath" }
                            $rawNextBaseUri = "$Url$normalizedNextPath"
                            $nextBasePrefix = $rawNextBaseUri
                            $preservedQueryPrefix = ''
                            $nextParams = if ($GetParameters_Original) { $GetParameters_Original.Clone() } else { @{} }
                            if (-not $nextParams.ContainsKey('limit')) { $nextParams['limit'] = $pageLimit }
                            if ($rawNextBaseUri -like '*[?]*') {
                                $nextUriParts = $rawNextBaseUri -split '\?', 2
                                $nextBasePrefix = $nextUriParts[0]
                                $preservedPairs = @($nextUriParts[1] -split '&' | Where-Object {
                                        if ([string]::IsNullOrEmpty($_)) { return $false }
                                        $pairKey = [System.Net.WebUtility]::UrlDecode(($_ -split '=', 2)[0])
                                        -not $nextParams.ContainsKey($pairKey) -and
                                        -not [string]::Equals($pairKey, 'offset', [System.StringComparison]::OrdinalIgnoreCase) -and
                                        -not [string]::Equals($pairKey, 'limit', [System.StringComparison]::OrdinalIgnoreCase)
                                    })
                                if ($preservedPairs.Count -gt 0) {
                                    $preservedQueryPrefix = ($preservedPairs -join '&') + '&'
                                }
                            }
                            $staticParams = @{}
                            foreach ($entry in $nextParams.GetEnumerator()) {
                                if (-not [string]::Equals([string]$entry.Key, 'offset', [System.StringComparison]::OrdinalIgnoreCase)) {
                                    $staticParams[$entry.Key] = $entry.Value
                                }
                            }
                            $staticQuery = (ConvertTo-GetParameter $staticParams).TrimStart('?')
                            $nextUriBaseWithQuery = if (-not [string]::IsNullOrEmpty($preservedQueryPrefix) -and -not [string]::IsNullOrEmpty($staticQuery)) {
                                "$nextBasePrefix`?$preservedQueryPrefix$staticQuery&offset="
                            }
                            elseif (-not [string]::IsNullOrEmpty($preservedQueryPrefix)) {
                                "$nextBasePrefix`?$($preservedQueryPrefix)offset="
                            }
                            elseif (-not [string]::IsNullOrEmpty($staticQuery)) {
                                "$nextBasePrefix`?$staticQuery&offset="
                            }
                            else {
                                "$nextBasePrefix`?offset="
                            }
                        }

                        while ($offset -lt $maxOffset -and $pageRows.Count -gt 0) {
                            if ($VerbosePreference -ne 'SilentlyContinue') {
                                Write-Verbose "[$($MyInvocation.MyCommand.Name)] Paginating: offset=$offset / total=$totalRecords"
                            }

                            $nextUri = "$nextUriBaseWithQuery$offset"
                            $nextHttpRequest = @{
                                Uri    = $nextUri
                                Method = $Method
                            }
                            if ($splatParameters.ContainsKey('Body')) {
                                $nextHttpRequest['Body'] = $splatParameters['Body']
                            }
                            elseif ($splatParameters.ContainsKey('Form')) {
                                $nextHttpRequest['Form'] = $splatParameters['Form']
                            }

                            try {
                                $nextResponse = Invoke-SnipeitHttpRequest -Request $nextHttpRequest -Session $activeSession -PaginationContinuation -ErrorAction Stop
                                if ($null -eq $nextResponse) {
                                    throw [System.IO.InvalidDataException]::new('Continuation response was null.')
                                }
                                if ($nextResponse -is [System.Collections.IDictionary]) {
                                    $nextStatusVal = $nextResponse['status']
                                    $nextMessagesVal = $nextResponse['messages']
                                    $nextStatusCodeVal = $nextResponse['StatusCode']
                                    $nextRows = $nextResponse['rows']
                                }
                                elseif ($nextResponse -is [System.Management.Automation.PSCustomObject]) {
                                    $nextStatusVal = $nextResponse.status
                                    $nextMessagesVal = $nextResponse.messages
                                    $nextStatusCodeVal = $nextResponse.StatusCode
                                    $nextRows = $nextResponse.rows
                                }
                                else {
                                    $nextStatusVal = $null
                                    $nextMessagesVal = $null
                                    $nextStatusCodeVal = $null
                                    $nextRows = $null
                                }
                                if ($nextStatusVal -eq 'error') {
                                    if ($nextMessagesVal -is [System.Management.Automation.PSCustomObject] -or $nextMessagesVal -is [System.Collections.IDictionary]) {
                                        $nextParts = [System.Collections.Generic.List[string]]::new()
                                        $nextMsgProps = if ($nextMessagesVal -is [System.Collections.IDictionary]) {
                                            $nextMessagesVal.GetEnumerator()
                                        }
                                        else {
                                            $nextMessagesVal.PSObject.Properties
                                        }
                                        foreach ($prop in $nextMsgProps) {
                                            $fieldName = if ($null -ne $prop.Key) { $prop.Key } elseif ($null -ne $prop.Name) { $prop.Name } else { "$prop" }
                                            $fieldErrors = $prop.Value
                                            if ($fieldErrors -is [System.Collections.IEnumerable] -and $fieldErrors -isnot [string]) {
                                                foreach ($msg in $fieldErrors) {
                                                    $nextParts.Add("Validation failed for '$fieldName': $msg")
                                                }
                                            }
                                            else {
                                                $nextParts.Add("Validation failed for '$fieldName': $fieldErrors")
                                            }
                                        }
                                        $nextErrMsg = $nextParts -join [System.Environment]::NewLine
                                    }
                                    elseif ($nextMessagesVal) {
                                        $nextErrMsg = ($nextMessagesVal | Out-String).Trim()
                                    }
                                    else {
                                        $nextErrMsg = 'Snipe-IT API returned error status.'
                                    }
                                    throw [System.InvalidOperationException]::new($nextErrMsg)
                                }
                                if ($nextStatusCodeVal -eq 'Unauthorized' -or $nextStatusCodeVal -eq 401) {
                                    throw [System.UnauthorizedAccessException]::new('Cannot connect to Snipe-IT: Unauthorized.')
                                }
                                if ($null -eq $nextRows) {
                                    throw [System.IO.InvalidDataException]::new('Continuation response is missing a non-null rows value.')
                                }
                                [array]$pageRows = $nextRows
                                $fastRuntimeCont = if ($script:SnipeitAcceleratorEnabled) { $script:SnipeitFastRuntimeType } else { $null }
                                if ($null -eq $fastRuntimeCont -and $script:SnipeitAcceleratorEnabled -and -not $script:SnipeitFastRuntimeFailed) {
                                    $fastRuntimeCont = Get-SnipeitFastRuntime -ItemCount $pageRows.Count
                                }
                                if ($null -ne $fastRuntimeCont) {
                                    if (-not $fastRuntimeCont::AllRowsAreObjects($pageRows)) {
                                        throw [System.IO.InvalidDataException]::new('Continuation response contains a row that is not an object.')
                                    }
                                }
                                else {
                                    foreach ($row in $pageRows) {
                                        if ($row -isnot [System.Collections.IDictionary] -and $row -isnot [System.Management.Automation.PSCustomObject]) {
                                            throw [System.IO.InvalidDataException]::new('Continuation response contains a row that is not an object.')
                                        }
                                    }
                                }
                            }
                            catch {
                                $paginationError = [System.Management.Automation.ErrorRecord]::new(
                                    $_.Exception,
                                    'SnipeitPaginationError',
                                    [System.Management.Automation.ErrorCategory]::ConnectionError,
                                    @{ Offset = $offset; TotalRecords = $totalRecords; Uri = $nextUri }
                                )
                                $PSCmdlet.ThrowTerminatingError($paginationError)
                            }

                            if ($pageRows.Count -gt 0) {
                                if ($targetTypeName) {
                                    $fastRuntimePage = if ($script:SnipeitAcceleratorEnabled) { $script:SnipeitFastRuntimeType } else { $null }
                                    if ($null -eq $fastRuntimePage -and $script:SnipeitAcceleratorEnabled -and -not $script:SnipeitFastRuntimeFailed) {
                                        $fastRuntimePage = Get-SnipeitFastRuntime -ItemCount $pageRows.Count
                                    }
                                    if ($null -ne $fastRuntimePage) {
                                        $fastRuntimePage::TagRows($pageRows, $targetTypeName)
                                    }
                                    else {
                                        foreach ($row in $pageRows) {
                                            if ($row -is [System.Management.Automation.PSObject] -and -not $row.PSObject.TypeNames.Contains($targetTypeName)) {
                                                $row.PSObject.TypeNames.Insert(0, $targetTypeName)
                                            }
                                        }
                                    }
                                }
                                if ($needsIdentity) {
                                    for ($rowIdx = 0; $rowIdx -lt $pageRows.Count; $rowIdx++) {
                                        ConvertTo-SnipeitResourceIdentity -InputObject $pageRows[$rowIdx] -Route $targetRoute -NormalizeIdentity:$NormalizeIdentity
                                    }
                                }
                                else {
                                    $PSCmdlet.WriteObject($pageRows, $true)
                                }
                                $offset += $pageRows.Count
                            }
                            else {
                                break
                            }
                        }
                    }
                    else {
                        if ($hasPayload) {
                            $result = if ($webResponse -is [System.Collections.IDictionary]) { $webResponse['payload'] } else { $webResponse.payload }
                        }
                        elseif ($hasRows) {
                            $rows = if ($webResponse -is [System.Collections.IDictionary]) { $webResponse['rows'] } else { $webResponse.rows }
                            if ($null -eq $rows -or ($rows -is [System.Collections.ICollection] -and $rows.Count -eq 0)) {
                                $result = @()
                            }
                            else {
                                $result = $rows
                            }
                        }
                        elseif ($statusVal -eq 'success' -and $messagesVal) {
                            $result = if ($webResponse -is [System.Collections.IDictionary]) { $webResponse['payload'] } else { $webResponse.payload }
                        }
                        elseif ($hasTotal -and ($(if ($webResponse -is [System.Collections.IDictionary]) { $webResponse['total'] } else { $webResponse.total }) -eq 0)) {
                            $result = @()
                        }
                        else {
                            $result = $webResponse
                        }

                        if ($result -is [System.Collections.IEnumerable] -and $result -isnot [string] -and $result -isnot [System.Collections.IDictionary]) {
                            $itemList = if ($result -is [System.Collections.IList]) { $result } else { @($result) }
                            if ($itemList.Count -gt 0) {
                                if ($targetTypeName) {
                                    $fastRuntimeRes = if ($script:SnipeitAcceleratorEnabled) { $script:SnipeitFastRuntimeType } else { $null }
                                    if ($null -eq $fastRuntimeRes -and $script:SnipeitAcceleratorEnabled -and -not $script:SnipeitFastRuntimeFailed) {
                                        $fastRuntimeRes = Get-SnipeitFastRuntime -ItemCount $itemList.Count
                                    }
                                    if ($null -ne $fastRuntimeRes) {
                                        if ($itemList -is [object[]]) {
                                            $fastRuntimeRes::TagRows($itemList, $targetTypeName)
                                        }
                                        else {
                                            $fastRuntimeRes::TagRowsList($itemList, $targetTypeName)
                                        }
                                    }
                                    else {
                                        foreach ($item in $itemList) {
                                            if ($item -is [System.Management.Automation.PSObject] -and -not $item.PSObject.TypeNames.Contains($targetTypeName)) {
                                                $item.PSObject.TypeNames.Insert(0, $targetTypeName)
                                            }
                                        }
                                    }
                                }
                                if ($needsIdentity) {
                                    for ($itemIdx = 0; $itemIdx -lt $itemList.Count; $itemIdx++) {
                                        ConvertTo-SnipeitResourceIdentity -InputObject $itemList[$itemIdx] -Route $targetRoute -NormalizeIdentity:$NormalizeIdentity
                                    }
                                }
                                else {
                                    $PSCmdlet.WriteObject($itemList, $true)
                                }
                            }
                        }
                        else {
                            if ($targetTypeName -and $result -is [System.Management.Automation.PSObject] -and -not $result.PSObject.TypeNames.Contains($targetTypeName)) {
                                $result.PSObject.TypeNames.Insert(0, $targetTypeName)
                            }
                            if ($needsIdentity) {
                                ConvertTo-SnipeitResourceIdentity -InputObject $result -Route $targetRoute -NormalizeIdentity:$NormalizeIdentity
                            }
                            else {
                                $result
                            }
                        }
                    }
                }
            }
            catch {
                if ($_.FullyQualifiedErrorId -like '*SnipeitPaginationError*' -or
                    $_.FullyQualifiedErrorId -like '*SnipeitApiError*' -or
                    $_.FullyQualifiedErrorId -like '*SnipeitResourceIdentityError*' -or
                    $_.Exception -is [System.Management.Automation.ActionPreferenceStopException]) {
                    throw
                }
                $parseError = [System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new("Cannot parse server response: $($_.Exception.Message)", $_.Exception),
                    'SnipeitParseError',
                    [System.Management.Automation.ErrorCategory]::InvalidData,
                    $webResponse
                )
                $PSCmdlet.WriteError($parseError)
            }
        }
    }

    END {
        if ($VerbosePreference -ne 'SilentlyContinue') {
            Write-Verbose "[$($MyInvocation.MyCommand.Name)] Function ended"
        }
    }
}
