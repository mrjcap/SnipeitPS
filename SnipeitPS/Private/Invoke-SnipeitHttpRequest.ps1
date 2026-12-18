function Invoke-SnipeitHttpRequest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Request,

        [Parameter(Mandatory = $false)]
        [object]$Session,

        [switch]$LegacyErrors,
        [switch]$PaginationContinuation
    )

    $endpoint = Resolve-SnipeitSessionEndpoint -Session $Session -RequireCredentials
    $activeSession = $endpoint.Session
    $sessUrl = $endpoint.Url
    $sessApiKey = $endpoint.ApiKey
    $reqUri = ([string]$Request['Uri']).Trim()

    if ($null -ne $sessUrl -and -not [string]::IsNullOrWhiteSpace([string]$sessUrl) -and $null -ne $sessApiKey) {
        $validatedSession = Resolve-SnipeitValidatedBaseUrl -Url $sessUrl -ParameterName 'Session.Url'

        $parsedReqUri = $null
        if ([string]::IsNullOrWhiteSpace($reqUri) -or
            -not [System.Uri]::TryCreate($reqUri, [System.UriKind]::Absolute, [ref]$parsedReqUri) -or
            -not [string]::Equals($parsedReqUri.Scheme, 'https', [System.StringComparison]::OrdinalIgnoreCase)) {
            throw [System.ArgumentException]::new('Request URI must be an absolute HTTPS URL.', 'Request.Uri')
        }
        $reqSchemeSep = $reqUri.IndexOf('://', [System.StringComparison]::Ordinal)
        if ($reqSchemeSep -lt 0) {
            throw [System.ArgumentException]::new('Request URI must be an absolute HTTPS URL.', 'Request.Uri')
        }
        $reqAfterScheme = $reqUri.Substring($reqSchemeSep + 3)
        $reqDelim = $reqAfterScheme.IndexOfAny([char[]]@('/', '\', '?', '#'))
        $reqAuthority = if ($reqDelim -ge 0) { $reqAfterScheme.Substring(0, $reqDelim) } else { $reqAfterScheme }
        $reqRest = if ($reqDelim -ge 0) { $reqAfterScheme.Substring($reqDelim) } else { '' }
        $reqQueryOrFrag = $reqRest.IndexOfAny([char[]]@('?', '#'))
        $rawReqPath = if ($reqQueryOrFrag -ge 0) { $reqRest.Substring(0, $reqQueryOrFrag) } else { $reqRest }

        if (-not [string]::IsNullOrEmpty($parsedReqUri.UserInfo) -or $reqAuthority.Contains('@')) {
            throw [System.ArgumentException]::new('Request URI must not include embedded credentials.', 'Request.Uri')
        }
        if (-not [string]::IsNullOrEmpty($rawReqPath) -and $rawReqPath.IndexOfAny($script:SnipeitSuspiciousPathChars) -ge 0) {
            $decodedReqPath = $rawReqPath
            for ($decodePass = 0; $decodePass -lt 4; $decodePass++) {
                if ($decodedReqPath.Contains('\')) {
                    throw [System.ArgumentException]::new('Request URI path must not contain backslashes.', 'Request.Uri')
                }
                if (-not [string]::IsNullOrEmpty($decodedReqPath)) {
                    foreach ($segment in ($decodedReqPath -split '/')) {
                        if ($segment -eq '.' -or $segment -eq '..') {
                            throw [System.ArgumentException]::new('Request URI path must not contain dot-segment traversal.', 'Request.Uri')
                        }
                    }
                }
                $nextDecoded = [System.Uri]::UnescapeDataString($decodedReqPath)
                if ($nextDecoded.Equals($decodedReqPath, [System.StringComparison]::Ordinal)) {
                    break
                }
                $decodedReqPath = $nextDecoded
            }
            if ($decodedReqPath.Contains('\')) {
                throw [System.ArgumentException]::new('Request URI path must not contain backslashes.', 'Request.Uri')
            }
            if (-not [string]::IsNullOrEmpty($decodedReqPath)) {
                foreach ($segment in ($decodedReqPath -split '/')) {
                    if ($segment -eq '.' -or $segment -eq '..') {
                        throw [System.ArgumentException]::new('Request URI path must not contain dot-segment traversal.', 'Request.Uri')
                    }
                }
            }
        }

        $sessionOrigin = $validatedSession.Origin
        $requestOrigin = $parsedReqUri.GetComponents([System.UriComponents]::SchemeAndServer, [System.UriFormat]::Unescaped)
        if (-not $requestOrigin.Equals($sessionOrigin, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw [System.InvalidOperationException]::new("Request URI origin '$requestOrigin' does not match active session origin '$sessionOrigin'; aborting to avoid sending bearer credentials to a mismatched host.")
        }
        $sessionBasePath = $validatedSession.BasePath
        $requestPath = $parsedReqUri.AbsolutePath
        if (-not [string]::IsNullOrEmpty($sessionBasePath) -and
            -not $requestPath.Equals($sessionBasePath, [System.StringComparison]::Ordinal) -and
            -not $requestPath.StartsWith("$sessionBasePath/", [System.StringComparison]::Ordinal)) {
            throw [System.InvalidOperationException]::new("Request URI path '$requestPath' does not fall under active session base path '$sessionBasePath'; aborting to avoid sending bearer credentials to another application on the same host.")
        }

        if ($sessApiKey -is [System.Security.SecureString]) {
            $bstr = [System.IntPtr]::Zero
            try {
                $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($sessApiKey)
                $Token = [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
            }
            finally {
                if ($bstr -ne [System.IntPtr]::Zero) {
                    [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
                }
            }
        }
        else {
            $Token = [string]$sessApiKey
        }
    }
    else {
        throw "Please use Connect-SnipeitPS to set up a connection before any other commands."
    }

    $reqMethod = if ($Request.ContainsKey('Method') -and $Request['Method']) { [string]$Request['Method'] } else { 'GET' }

    $_headers = @{
        'Authorization' = "Bearer $Token"
        'Content-Type'  = 'application/json; charset=utf-8'
        'Accept'        = 'application/json'
        'User-Agent'    = "SnipeitPS/$script:SnipeitModuleVersion"
    }
    if ($Request.ContainsKey('Headers') -and $Request['Headers'] -is [System.Collections.IDictionary]) {
        foreach ($hk in $Request['Headers'].Keys) {
            $_headers[$hk] = $Request['Headers'][$hk]
        }
    }

    $webSession = Get-SnipeitWebSession -Origin $sessionOrigin -BasePath $sessionBasePath -Token $Token

    $splatParameters = @{
        Uri                = $reqUri
        Method             = $reqMethod
        Headers            = $_headers
        WebSession         = $webSession
        UseBasicParsing    = $true
        MaximumRedirection = 0
        ErrorAction        = 'Stop'
    }

    if ($Request.ContainsKey('TimeoutSec')) {
        $splatParameters['TimeoutSec'] = [int]$Request['TimeoutSec']
    }

    if ($Request.ContainsKey('Form') -and $null -ne $Request['Form']) {
        $splatParameters['Form'] = $Request['Form']
        $_headers.Remove('Content-Type')
    }
    elseif ($Request.ContainsKey('Body') -and $null -ne $Request['Body']) {
        $bodyVal = $Request['Body']
        if ($bodyVal -is [byte[]] -or $bodyVal -is [System.IO.Stream]) {
            $splatParameters['Body'] = $bodyVal
        }
        elseif ($bodyVal -is [string]) {
            $splatParameters['Body'] = [System.Text.Encoding]::UTF8.GetBytes($bodyVal)
        }
        else {
            $splatParameters['Body'] = [System.Text.Encoding]::UTF8.GetBytes(($bodyVal | ConvertTo-Json -Depth 10 -Compress))
        }
    }

    if ($endpoint.ShareThrottle) {
        Wait-SnipeitSessionThrottle -Session $activeSession
    }

    if ($DebugPreference -ne 'SilentlyContinue') {
        $debugSplat = $splatParameters.Clone()
        if ($debugSplat.ContainsKey('Headers') -and $debugSplat['Headers'].ContainsKey('Authorization')) {
            $debugSplat['Headers'] = $debugSplat['Headers'].Clone()
            $debugSplat['Headers']['Authorization'] = 'Bearer [REDACTED]'
        }
        $redactKeys = @('password', 'password_confirmation', 'ldaptest_password', 'apiKey', 'api_key', 'token', 'secret')
        if ($debugSplat.ContainsKey('Form') -and $debugSplat['Form'] -is [System.Collections.IDictionary]) {
            $sanitizedForm = $debugSplat['Form'].Clone()
            foreach ($k in $redactKeys) {
                if ($sanitizedForm.ContainsKey($k)) { $sanitizedForm[$k] = '[REDACTED]' }
            }
            $debugSplat['Form'] = $sanitizedForm
        }
        if ($debugSplat.ContainsKey('Body') -and
            ($debugSplat['Body'] -is [byte[]] -or $debugSplat['Body'] -is [System.IO.Stream])) {
            $debugSplat['Body'] = '[BINARY_BODY]'
        }
        if ($debugSplat.ContainsKey('WebSession')) {
            $debugSplat['WebSession'] = '[WebRequestSession]'
        }
        Write-Debug "Invoke-SnipeitHttpRequest: $($debugSplat | Out-String)"
    }

    $webResponse = $null
    $statusCode = $null
    try {
        $webResponse = Invoke-RestMethod @splatParameters
    }
    catch {
        $httpError = $_
        $responseBody = $null

        try {
            if ($null -ne $httpError.Exception.Response) {
                $statusCode = [int]$httpError.Exception.Response.StatusCode
            }
        }
        catch {
            Write-Debug "Failed to extract HTTP status code: $_"
        }

        if ($script:IsPowerShell7) {
            if ($httpError.ErrorDetails -and $httpError.ErrorDetails.Message) {
                $responseBody = $httpError.ErrorDetails.Message
            }
        }
        else {
            $stream = $null
            $reader = $null
            try {
                $errResponse = $httpError.Exception.Response
                if ($null -ne $errResponse) {
                    $stream = $errResponse.GetResponseStream()
                    if ($null -ne $stream) {
                        $reader = [System.IO.StreamReader]::new($stream)
                        $responseBody = $reader.ReadToEnd()
                    }
                }
            }
            catch {
                Write-Debug "Could not read error response stream: $_"
            }
            finally {
                if ($null -ne $reader) { $reader.Dispose() }
                if ($null -ne $stream) { $stream.Dispose() }
            }
        }

        if ($responseBody -match '(?si)<html.*?>.*?<title>(.*?)</title>') {
            $htmlTitle = $matches[1].Trim()
            $responseBody = "Server returned HTML error ($htmlTitle). Please check reverse proxy / server logs."
        }
        elseif ($responseBody -match '(?si)<html') {
            $responseBody = "Server returned HTML error response instead of JSON. Please check server availability."
        }

        $codeDisplay = if ($statusCode) { "HTTP $statusCode " } else { "" }
        $category = [System.Management.Automation.ErrorCategory]::ConnectionError
        $errorId = 'SnipeitTransportError'

        if ($statusCode -eq 429) {
            $category = [System.Management.Automation.ErrorCategory]::ResourceUnavailable
            $errorId = 'SnipeitRateLimitError'
        }
        elseif ($statusCode -in @(401, 403)) {
            $category = [System.Management.Automation.ErrorCategory]::AuthenticationError
            $errorId = 'SnipeitAuthError'
        }
        elseif ($statusCode -eq 422) {
            $category = [System.Management.Automation.ErrorCategory]::InvalidData
            $errorId = 'SnipeitValidationError'
        }

        $jsonObj = $null
        $responseParsed = $false
        if ($responseBody) {
            try {
                $jsonObj = $responseBody | ConvertFrom-Json -ErrorAction Stop
                $responseParsed = $true
            }
            catch { Write-Debug "Response body is not valid JSON: $_" }
        }

        if ($null -ne $jsonObj -and $jsonObj.status -in @('error', 'import-errors')) {
            $jsonObj = $jsonObj.PSObject.Copy()
            $jsonObj | Add-Member -NotePropertyName StatusCode -NotePropertyValue $statusCode -Force
        }

        if ($LegacyErrors) {
            if ($responseBody -and -not $responseParsed) {
                Write-Error "${codeDisplay}error from Snipe-IT API: $responseBody"
                return
            }
            if ($null -ne $jsonObj -and $jsonObj.status -eq 'error' -and $statusCode -notin @(401, 429)) { return $jsonObj }
            if (-not $responseBody) {
                $category = [System.Management.Automation.ErrorCategory]::ConnectionError
                $errorId = 'SnipeitTransportError'
            }
        }

        if (-not $LegacyErrors -and $null -ne $jsonObj -and ($jsonObj.status -eq 'import-errors' -or $jsonObj.status -eq 'error') -and $statusCode -notin @(401, 429)) {
            $category = [System.Management.Automation.ErrorCategory]::InvalidData
            $errorId = 'SnipeitApiError'
        }

        $targetPayload = if ($LegacyErrors) {
            $reqUri
        }
        elseif ($null -ne $jsonObj -and ($jsonObj.status -eq 'import-errors' -or $jsonObj.status -eq 'error')) {
            $jsonObj
        }
        else {
            [pscustomobject]@{
                Uri        = $reqUri
                Method     = $reqMethod
                StatusCode = $statusCode
            }
        }
        if ($targetPayload -is [System.Collections.IDictionary]) {
            $targetPayload = $targetPayload.Clone()
            foreach ($k in @('password', 'password_confirmation', 'ldaptest_password', 'apiKey', 'api_key', 'token', 'secret')) {
                if ($targetPayload.ContainsKey($k)) { $targetPayload[$k] = '[REDACTED]' }
            }
        }
        elseif ($targetPayload -is [System.Management.Automation.PSCustomObject]) {
            $targetPayload = $targetPayload.PSObject.Copy()
            foreach ($k in @('password', 'password_confirmation', 'ldaptest_password', 'apiKey', 'api_key', 'token', 'secret')) {
                if ($null -ne $targetPayload.PSObject.Properties[$k]) { $targetPayload.$k = '[REDACTED]' }
            }
        }

        $errMessage = if ($responseBody) {
            "${codeDisplay}error from Snipe-IT API: $responseBody"
        }
        else {
            "${codeDisplay}error from Snipe-IT API with no response body: $($httpError.Exception.Message)"
        }

        $errRecord = [System.Management.Automation.ErrorRecord]::new(
            [System.Exception]::new($errMessage, $httpError.Exception),
            $errorId,
            $category,
            $targetPayload
        )

        if ($LegacyErrors) {
            $PSCmdlet.WriteError($errRecord)
            return
        }
        $PSCmdlet.ThrowTerminatingError($errRecord)
    }
    finally {
        Clear-SnipeitWebSessionState -WebSession $webSession -RequestUri $parsedReqUri -Origin $sessionOrigin
    }

    if ($PaginationContinuation -and $webResponse -is [array]) {
        throw [System.IO.InvalidDataException]::new('Continuation response must be a page object, not an array.')
    }
    return $webResponse
}
