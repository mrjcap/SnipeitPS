function Invoke-SnipeitHttpRequest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Request,

        [Parameter(Mandatory = $false)]
        [object]$Session,

        [switch]$LegacyErrors
    )

    $activeSession = if ($null -ne $Session) { $Session } else { $script:SnipeitPSSession }

    $sessUrl = $null
    $sessApiKey = $null
    if ($activeSession -is [System.Collections.IDictionary]) {
        $hasLegacyUrl = $activeSession.Contains('legacyUrl') -and -not [string]::IsNullOrWhiteSpace([string]$activeSession['legacyUrl'])
        $hasLegacyApiKey = $activeSession.Contains('legacyApiKey') -and $null -ne $activeSession['legacyApiKey'] -and (
            ($activeSession['legacyApiKey'] -is [System.Security.SecureString] -and $activeSession['legacyApiKey'].Length -gt 0) -or
            ($activeSession['legacyApiKey'] -isnot [System.Security.SecureString] -and -not [string]::IsNullOrWhiteSpace([string]$activeSession['legacyApiKey']))
        )
        $sessUrl = if ($hasLegacyUrl) { $activeSession['legacyUrl'] } else { $activeSession['url'] }
        if ($hasLegacyApiKey) {
            $sessApiKey = $activeSession['legacyApiKey']
        } elseif ($hasLegacyUrl) {
            $baseUrlText = if ($activeSession.Contains('url') -and $null -ne $activeSession['url']) { [string]$activeSession['url'] } else { '' }
            $legacyUri = $null
            $baseUri = $null
            $matchesBaseUrl = [System.Uri]::TryCreate(([string]$activeSession['legacyUrl']).Trim(), [System.UriKind]::Absolute, [ref]$legacyUri) -and
                [System.Uri]::TryCreate($baseUrlText.Trim(), [System.UriKind]::Absolute, [ref]$baseUri) -and
                [string]::Equals($legacyUri.Scheme, 'https', [System.StringComparison]::OrdinalIgnoreCase) -and
                [string]::Equals($baseUri.Scheme, 'https', [System.StringComparison]::OrdinalIgnoreCase) -and
                [string]::IsNullOrEmpty($legacyUri.UserInfo) -and
                [string]::IsNullOrEmpty($baseUri.UserInfo) -and
                [string]::IsNullOrEmpty($legacyUri.Query) -and
                [string]::IsNullOrEmpty($legacyUri.Fragment) -and
                [string]::IsNullOrEmpty($baseUri.Query) -and
                [string]::IsNullOrEmpty($baseUri.Fragment) -and
                $legacyUri.GetComponents([System.UriComponents]::SchemeAndServer, [System.UriFormat]::Unescaped).Equals(
                    $baseUri.GetComponents([System.UriComponents]::SchemeAndServer, [System.UriFormat]::Unescaped),
                    [System.StringComparison]::OrdinalIgnoreCase
                ) -and
                $legacyUri.AbsolutePath.TrimEnd('/').Equals(
                    $baseUri.AbsolutePath.TrimEnd('/'),
                    [System.StringComparison]::Ordinal
                )
            if ($matchesBaseUrl) {
                $sessApiKey = $activeSession['apiKey']
            } elseif ($activeSession.Contains('apiKey') -and $null -ne $activeSession['apiKey']) {
                throw [System.InvalidOperationException]::new('Legacy -url override targeting a different host or base path requires -apiKey to prevent sending the active session API key to another application.')
            }
        } else {
            $sessApiKey = $activeSession['apiKey']
        }
    } elseif ($null -ne $activeSession) {
        $sessUrl = $activeSession.Url
        $sessApiKey = $activeSession.ApiKey
    }

    if ($null -ne $sessUrl -and -not [string]::IsNullOrWhiteSpace([string]$sessUrl) -and $null -ne $sessApiKey) {
        $parsedUrl = $null
        if (-not [System.Uri]::TryCreate(([string]$sessUrl).Trim(), [System.UriKind]::Absolute, [ref]$parsedUrl) -or
            -not [string]::Equals($parsedUrl.Scheme, 'https', [System.StringComparison]::OrdinalIgnoreCase)) {
            throw [System.ArgumentException]::new('Snipe-IT URL must be an absolute HTTPS URL.', 'Session.Url')
        }
        if (-not [string]::IsNullOrEmpty($parsedUrl.UserInfo)) {
            throw [System.ArgumentException]::new('Snipe-IT URL must not include embedded credentials.', 'Session.Url')
        }
        if (-not [string]::IsNullOrEmpty($parsedUrl.Query) -or -not [string]::IsNullOrEmpty($parsedUrl.Fragment)) {
            throw [System.ArgumentException]::new('Snipe-IT base URL must not include a query string or fragment.', 'Session.Url')
        }

        $reqUri = [string]$Request['Uri']
        $parsedReqUri = $null
        if (-not [System.Uri]::TryCreate($reqUri.Trim(), [System.UriKind]::Absolute, [ref]$parsedReqUri) -or
            -not [string]::Equals($parsedReqUri.Scheme, 'https', [System.StringComparison]::OrdinalIgnoreCase)) {
            throw [System.ArgumentException]::new('Request URI must be an absolute HTTPS URL.', 'Request.Uri')
        }
        if (-not [string]::IsNullOrEmpty($parsedReqUri.UserInfo)) {
            throw [System.ArgumentException]::new('Request URI must not include embedded credentials.', 'Request.Uri')
        }
        $sessionOrigin = $parsedUrl.GetComponents([System.UriComponents]::SchemeAndServer, [System.UriFormat]::Unescaped)
        $requestOrigin = $parsedReqUri.GetComponents([System.UriComponents]::SchemeAndServer, [System.UriFormat]::Unescaped)
        if (-not $requestOrigin.Equals($sessionOrigin, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw [System.InvalidOperationException]::new("Request URI origin '$requestOrigin' does not match active session origin '$sessionOrigin'; aborting to avoid sending bearer credentials to a mismatched host.")
        }
        $sessionBasePath = $parsedUrl.AbsolutePath.TrimEnd('/')
        $requestPath = $parsedReqUri.AbsolutePath
        if (-not [string]::IsNullOrEmpty($sessionBasePath) -and
            -not $requestPath.Equals($sessionBasePath, [System.StringComparison]::Ordinal) -and
            -not $requestPath.StartsWith("$sessionBasePath/", [System.StringComparison]::Ordinal)) {
            throw [System.InvalidOperationException]::new("Request URI path '$requestPath' does not fall under active session base path '$sessionBasePath'; aborting to avoid sending bearer credentials to another application on the same host.")
        }

        if ($sessApiKey -is [System.Security.SecureString]) {
            if ($script:IsPowerShell7) {
                $Token = ConvertFrom-SecureString -SecureString $sessApiKey -AsPlainText
            } else {
                $Token = (New-Object System.Management.Automation.PSCredential("user", $sessApiKey)).GetNetworkCredential().Password
            }
        } else {
            $Token = [string]$sessApiKey
        }
    } else {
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

    $splatParameters = @{
        Uri                = $reqUri
        Method             = $reqMethod
        Headers            = $_headers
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
    } elseif ($Request.ContainsKey('Body') -and $null -ne $Request['Body']) {
        $bodyVal = $Request['Body']
        if ($bodyVal -is [byte[]] -or $bodyVal -is [System.IO.Stream]) {
            $splatParameters['Body'] = $bodyVal
        } elseif ($bodyVal -is [string]) {
            $splatParameters['Body'] = [System.Text.Encoding]::UTF8.GetBytes($bodyVal)
        } else {
            $splatParameters['Body'] = [System.Text.Encoding]::UTF8.GetBytes(($bodyVal | ConvertTo-Json -Depth 10 -Compress))
        }
    }

    Wait-SnipeitSessionThrottle -Session $activeSession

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
        Write-Debug "Invoke-SnipeitHttpRequest: $($debugSplat | Out-String)"
    }

    $webResponse = $null
    $statusCode = $null
    try {
        $webResponse = Invoke-RestMethod @splatParameters
        return $webResponse
    }
    catch {
        $httpError = $_
        $responseBody = $null

        try {
            if ($null -ne $httpError.Exception.Response) {
                $statusCode = [int]$httpError.Exception.Response.StatusCode
            }
        } catch {
            Write-Debug "Failed to extract HTTP status code: $_"
        }

        if ($script:IsPowerShell7) {
            if ($httpError.ErrorDetails -and $httpError.ErrorDetails.Message) {
                $responseBody = $httpError.ErrorDetails.Message
            }
        } else {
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
            } catch {
                Write-Debug "Could not read error response stream: $_"
            } finally {
                if ($null -ne $reader) { $reader.Dispose() }
                if ($null -ne $stream) { $stream.Dispose() }
            }
        }

        if ($responseBody -match '(?si)<html.*?>.*?<title>(.*?)</title>') {
            $htmlTitle = $matches[1].Trim()
            $responseBody = "Server returned HTML error ($htmlTitle). Please check reverse proxy / server logs."
        } elseif ($responseBody -match '(?si)<html') {
            $responseBody = "Server returned HTML error response instead of JSON. Please check server availability."
        }

        $codeDisplay = if ($statusCode) { "HTTP $statusCode " } else { "" }
        $category = [System.Management.Automation.ErrorCategory]::ConnectionError
        $errorId = 'SnipeitTransportError'

        if ($statusCode -eq 429) {
            $category = [System.Management.Automation.ErrorCategory]::ResourceUnavailable
            $errorId = 'SnipeitRateLimitError'
        } elseif ($statusCode -in @(401, 403)) {
            $category = [System.Management.Automation.ErrorCategory]::AuthenticationError
            $errorId = 'SnipeitAuthError'
        } elseif ($statusCode -eq 422) {
            $category = [System.Management.Automation.ErrorCategory]::InvalidData
            $errorId = 'SnipeitValidationError'
        }

        $jsonObj = $null
        $responseParsed = $false
        if ($responseBody) {
            try {
                $jsonObj = $responseBody | ConvertFrom-Json -ErrorAction Stop
                $responseParsed = $true
            } catch { Write-Debug "Response body is not valid JSON: $_" }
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
        } elseif ($null -ne $jsonObj -and ($jsonObj.status -eq 'import-errors' -or $jsonObj.status -eq 'error')) {
            $jsonObj
        } else {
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
        } elseif ($targetPayload -is [System.Management.Automation.PSCustomObject]) {
            $targetPayload = $targetPayload.PSObject.Copy()
            foreach ($k in @('password', 'password_confirmation', 'ldaptest_password', 'apiKey', 'api_key', 'token', 'secret')) {
                if ($null -ne $targetPayload.PSObject.Properties[$k]) { $targetPayload.$k = '[REDACTED]' }
            }
        }

        $errMessage = if ($responseBody) {
            "${codeDisplay}error from Snipe-IT API: $responseBody"
        } else {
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
}
