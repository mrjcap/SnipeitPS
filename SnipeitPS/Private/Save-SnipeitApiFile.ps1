function Save-SnipeitApiFile {
    [CmdletBinding()]
    [OutputType('SnipeitPS.FileDownload')]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Uri,

        [Parameter(Mandatory = $true)]
        [string]$OutFile,

        [Parameter(Mandatory = $false)]
        [string]$EntityType,

        [Parameter(Mandatory = $false)]
        [int]$Id,

        [Parameter(Mandatory = $false)]
        [int]$FileId,

        [Parameter(Mandatory = $false)]
        [switch]$Force,

        [Parameter(Mandatory = $false)]
        [object]$Session,

        [Parameter(Mandatory = $false)]
        [object]$ApiKey
    )

    $trimmedUri = ([string]$Uri).Trim()
    $parsedUri = $null
    if ([string]::IsNullOrWhiteSpace($trimmedUri) -or
        -not [System.Uri]::TryCreate($trimmedUri, [System.UriKind]::Absolute, [ref]$parsedUri) -or
        -not [string]::Equals($parsedUri.Scheme, 'https', [System.StringComparison]::OrdinalIgnoreCase)) {
        throw [System.ArgumentException]::new('Download URI must be an absolute HTTPS URL.', 'Uri')
    }
    $reqSchemeSep = $trimmedUri.IndexOf('://', [System.StringComparison]::Ordinal)
    if ($reqSchemeSep -lt 0) {
        throw [System.ArgumentException]::new('Download URI must be an absolute HTTPS URL.', 'Uri')
    }
    $reqAfterScheme = $trimmedUri.Substring($reqSchemeSep + 3)
    $reqDelim = $reqAfterScheme.IndexOfAny([char[]]@('/', '\', '?', '#'))
    $reqAuthority = if ($reqDelim -ge 0) { $reqAfterScheme.Substring(0, $reqDelim) } else { $reqAfterScheme }
    $reqRest = if ($reqDelim -ge 0) { $reqAfterScheme.Substring($reqDelim) } else { '' }
    $reqQueryOrFrag = $reqRest.IndexOfAny([char[]]@('?', '#'))
    $rawReqPath = if ($reqQueryOrFrag -ge 0) { $reqRest.Substring(0, $reqQueryOrFrag) } else { $reqRest }

    if (-not [string]::IsNullOrEmpty($parsedUri.UserInfo) -or $reqAuthority.Contains('@')) {
        throw [System.ArgumentException]::new('Download URI must not include embedded credentials.', 'Uri')
    }
    if (-not [string]::IsNullOrEmpty($rawReqPath) -and $rawReqPath.IndexOfAny($script:SnipeitSuspiciousPathChars) -ge 0) {
        $decodedReqPath = $rawReqPath
        for ($decodePass = 0; $decodePass -lt 4; $decodePass++) {
            if ($decodedReqPath.Contains('\')) {
                throw [System.ArgumentException]::new('Download URI path must not contain backslashes.', 'Uri')
            }
            if (-not [string]::IsNullOrEmpty($decodedReqPath)) {
                foreach ($segment in ($decodedReqPath -split '/')) {
                    if ($segment -eq '.' -or $segment -eq '..') {
                        throw [System.ArgumentException]::new('Download URI path must not contain dot-segment traversal.', 'Uri')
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
            throw [System.ArgumentException]::new('Download URI path must not contain backslashes.', 'Uri')
        }
        if (-not [string]::IsNullOrEmpty($decodedReqPath)) {
            foreach ($segment in ($decodedReqPath -split '/')) {
                if ($segment -eq '.' -or $segment -eq '..') {
                    throw [System.ArgumentException]::new('Download URI path must not contain dot-segment traversal.', 'Uri')
                }
            }
        }
    }

    $shouldThrottle = $true
    $downloadOrigin = $parsedUri.GetComponents([System.UriComponents]::SchemeAndServer, [System.UriFormat]::Unescaped)
    $downloadBasePath = ''
    if ($PSBoundParameters.ContainsKey('ApiKey')) {
        $activeSession = if ($null -ne $Session) { $Session } else { $script:SnipeitPSSession }
        $sessApiKey = $ApiKey
        if ($null -eq $sessApiKey -or
            ($sessApiKey -is [string] -and [string]::IsNullOrWhiteSpace($sessApiKey)) -or
            ($sessApiKey -is [System.Security.SecureString] -and $sessApiKey.Length -eq 0)) {
            throw "Please use Connect-SnipeitPS to set up a connection before any other commands."
        }
        $endpoint = Resolve-SnipeitSessionEndpoint -Session $activeSession
        $activeSession = $endpoint.Session
        $shouldThrottle = $endpoint.ShareThrottle
        if ([string]::IsNullOrWhiteSpace([string]$endpoint.Url)) {
            throw "Please use Connect-SnipeitPS to set up a connection before any other commands."
        }
    }
    else {
        $endpoint = Resolve-SnipeitSessionEndpoint -Session $Session -RequireCredentials
        $activeSession = $endpoint.Session
        $sessApiKey = $endpoint.ApiKey
        $shouldThrottle = $endpoint.ShareThrottle
    }

    $validatedSession = Resolve-SnipeitValidatedBaseUrl -Url $endpoint.Url -ParameterName 'Session.Url'
    $sessionOrigin = $validatedSession.Origin
    $requestOrigin = $parsedUri.GetComponents([System.UriComponents]::SchemeAndServer, [System.UriFormat]::Unescaped)
    if (-not $requestOrigin.Equals($sessionOrigin, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw [System.InvalidOperationException]::new("Download URI origin '$requestOrigin' does not match active session origin '$sessionOrigin'; aborting to avoid sending bearer credentials to a mismatched host.")
    }
    $sessionBasePath = $validatedSession.BasePath
    $requestPath = $parsedUri.AbsolutePath
    if (-not [string]::IsNullOrEmpty($sessionBasePath) -and
        -not $requestPath.Equals($sessionBasePath, [System.StringComparison]::Ordinal) -and
        -not $requestPath.StartsWith("$sessionBasePath/", [System.StringComparison]::Ordinal)) {
        throw [System.InvalidOperationException]::new("Download URI path '$requestPath' does not fall under active session base path '$sessionBasePath'; aborting to avoid sending bearer credentials to another application on the same host.")
    }
    $downloadOrigin = $sessionOrigin
    $downloadBasePath = $sessionBasePath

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

    $resolvedOutFile = if ([System.IO.Path]::IsPathRooted($OutFile)) {
        $OutFile
    }
    else {
        [System.IO.Path]::GetFullPath((Join-Path (Get-Location).Path $OutFile))
    }

    $outDir = [System.IO.Path]::GetDirectoryName($resolvedOutFile)
    if (-not (Test-Path -LiteralPath $outDir -PathType Container)) {
        throw [System.IO.DirectoryNotFoundException]::new("Target directory '$outDir' does not exist.")
    }

    if ((Test-Path -LiteralPath $resolvedOutFile -PathType Leaf) -and -not $Force) {
        throw [System.IO.IOException]::new("File '$resolvedOutFile' already exists. Use -Force to overwrite.")
    }

    $tempFile = [System.IO.Path]::Combine($outDir, ".tmp_$([System.Guid]::NewGuid().ToString('N'))")

    $headers = @{
        'Authorization' = "Bearer $Token"
        'Accept'        = '*/*'
        'User-Agent'    = "SnipeitPS/$script:SnipeitModuleVersion"
    }

    $webSession = Get-SnipeitWebSession -Origin $downloadOrigin -BasePath $downloadBasePath -Token $Token

    $splat = @{
        Uri                = $trimmedUri
        Method             = 'GET'
        Headers            = $headers
        WebSession         = $webSession
        OutFile            = $tempFile
        UseBasicParsing    = $true
        MaximumRedirection = 0
        ErrorAction        = 'Stop'
    }

    if ($shouldThrottle) {
        Wait-SnipeitSessionThrottle -Session $activeSession
    }

    $response = $null
    try {
        try {
            $response = Invoke-WebRequest @splat
        }
        catch {
            $httpError = $_
            $statusCode = $null
            $contentType = ''
            if ($httpError.Exception -and $httpError.Exception.PSObject.Properties['Response'] -and $httpError.Exception.Response) {
                $errResp = $httpError.Exception.Response
                try { $statusCode = [int]$errResp.StatusCode } catch { Write-Debug "Could not extract HTTP status code: $_" }
                try {
                    if ($errResp.PSObject.Properties['Content'] -and $null -ne $errResp.Content -and $errResp.Content.PSObject.Properties['Headers'] -and $null -ne $errResp.Content.Headers -and $null -ne $errResp.Content.Headers.ContentType) {
                        $contentType = [string]$errResp.Content.Headers.ContentType.MediaType
                    }
                    elseif ($errResp.PSObject.Properties['ContentType'] -and $null -ne $errResp.ContentType) {
                        $contentType = [string]$errResp.ContentType
                    }
                }
                catch { Write-Debug "Could not extract HTTP Content-Type: $_" }
            }
            $responseBody = $null
            if ($script:IsPowerShell7) {
                if ($httpError.ErrorDetails -and $httpError.ErrorDetails.Message) {
                    $responseBody = $httpError.ErrorDetails.Message
                }
            }
            else {
                $stream = $null
                $reader = $null
                try {
                    if ($httpError.Exception -and $httpError.Exception.PSObject.Properties['Response'] -and $null -ne $httpError.Exception.Response) {
                        $stream = $httpError.Exception.Response.GetResponseStream()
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

            $isHtml = $contentType -match '(?i)(?:text/html|application/xhtml\+xml)'
            if ($responseBody -match '(?si)<html.*?>.*?<title>(.*?)</title>') {
                $htmlTitle = $matches[1].Trim()
                $responseBody = "Server returned HTML error ($htmlTitle). Please check reverse proxy / server logs."
                $isHtml = $true
            }
            elseif ($responseBody -match '(?si)<html' -or $isHtml) {
                $responseBody = "Server returned HTML error response instead of file content. Please check server availability."
                $isHtml = $true
            }

            if ($statusCode -in @(401, 403) -or $statusCode -eq 429 -or $isHtml) {
                $codeDisplay = if ($statusCode) { "HTTP $statusCode " } else { "" }
                $detail = if ($responseBody) { $responseBody } else { $httpError.Exception.Message }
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
                $errRecord = [System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new("${codeDisplay}error from Snipe-IT API: $detail"),
                    $errorId,
                    $category,
                    @{ Uri = $Uri; StatusCode = $statusCode; OutFile = $resolvedOutFile }
                )
                $PSCmdlet.ThrowTerminatingError($errRecord)
            }
            throw
        }

        if (-not (Test-Path -LiteralPath $tempFile -PathType Leaf)) {
            throw [System.IO.FileNotFoundException]::new("Downloaded temporary file was not created.", $tempFile)
        }

        $fi = [System.IO.FileInfo]::new($tempFile)
        $isErrorEnvelope = $false
        $errMsg = $null
        if ($fi.Length -gt 0 -and $fi.Length -lt 8192) {
            try {
                $text = [System.IO.File]::ReadAllText($tempFile, [System.Text.Encoding]::UTF8)
                if ($text.TrimStart().StartsWith('{')) {
                    $parsed = $text | ConvertFrom-Json -ErrorAction SilentlyContinue
                    if ($null -ne $parsed -and $parsed.status -eq 'error') {
                        $isErrorEnvelope = $true
                        $errMsg = if ($parsed.messages) {
                            if ($parsed.messages -is [string]) {
                                $parsed.messages
                            }
                            else {
                                ($parsed.messages.PSObject.Properties | ForEach-Object { "$($_.Name): $($_.Value)" }) -join '; '
                            }
                        }
                        else {
                            "Snipe-IT API returned error for file download."
                        }
                    }
                }
            }
            catch {
                Write-Debug "Binary content that cannot parse as JSON is valid attachment data: $_"
            }
        }

        if ($isErrorEnvelope) {
            Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
            $err = [System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new($errMsg),
                'SnipeitApiError',
                [System.Management.Automation.ErrorCategory]::InvalidResult,
                @{ Uri = $Uri; OutFile = $resolvedOutFile }
            )
            $PSCmdlet.ThrowTerminatingError($err)
        }

        if ($Force -and (Test-Path -LiteralPath $resolvedOutFile -PathType Leaf)) {
            [System.IO.File]::Replace($tempFile, $resolvedOutFile, [System.Management.Automation.Language.NullString]::Value)
        }
        else {
            [System.IO.File]::Move($tempFile, $resolvedOutFile)
        }

        $contentType = 'application/octet-stream'
        if ($null -ne $response -and $null -ne $response.Headers) {
            if ($response.Headers -is [System.Collections.IDictionary] -and $response.Headers.Contains('Content-Type')) {
                $contentType = [string]$response.Headers['Content-Type']
            }
            elseif ($null -ne $response.Headers['Content-Type']) {
                $contentType = [string]$response.Headers['Content-Type']
            }
        }

        $downloadLength = (Get-Item -LiteralPath $resolvedOutFile).Length

        return [pscustomobject]@{
            PSTypeName  = 'SnipeitPS.FileDownload'
            EntityType  = $EntityType
            Id          = $Id
            FileId      = $FileId
            Path        = $resolvedOutFile
            Length      = $downloadLength
            ContentType = $contentType
        }
    }
    finally {
        Clear-SnipeitWebSessionState -WebSession $webSession -RequestUri $parsedUri -Origin $downloadOrigin
        if (Test-Path -LiteralPath $tempFile) {
            Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
        }
    }
}
