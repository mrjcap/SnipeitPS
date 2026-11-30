<#
.SYNOPSIS
Resolves deprecated -url and -apiKey parameters into a request-local SnipeitSession.

.DESCRIPTION
Validates legacy URL and API key override inputs and constructs a request-local SnipeitSession
without mutating the shared module session dictionary. Rejects combining explicit -Session with
legacy overrides, rejects non-HTTPS URLs, embedded credentials, query strings, or fragments, and
requires -apiKey whenever -url targets a different host or application base path than the connected
session.

.PARAMETER Url
Optional legacy Snipe-IT base URL string or Uri.

.PARAMETER ApiKey
Optional legacy plaintext API key string.

.PARAMETER Session
Optional explicit SnipeitSession supplied by the caller.
#>
function Resolve-SnipeitLegacySession {
    [CmdletBinding()]
    [OutputType([SnipeitSession])]
    [System.Diagnostics.CodeAnalysis.SuppressMessage('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'Legacy -apiKey parameter accepts plaintext for backward compatibility and converts it to SecureString immediately.')]
    param(
        [Parameter(Mandatory = $false)]
        [AllowNull()]
        [object]$Url,

        [Parameter(Mandatory = $false)]
        [AllowEmptyString()]
        [string]$ApiKey,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session
    )

    process {
        $hasUrl = $PSBoundParameters.ContainsKey('Url')
        $hasApiKey = $PSBoundParameters.ContainsKey('ApiKey')
        if ($null -ne $Session -and ($hasUrl -or $hasApiKey)) {
            throw [System.ArgumentException]::new('Cannot combine -Session with deprecated -url or -apiKey parameters. Pass credentials via -Session instead.', 'Session')
        }
        if (-not $hasUrl -and -not $hasApiKey) {
            return $Session
        }

        $parsedUrl = $null
        $normalizedUrl = $null
        if ($hasUrl) {
            $rawUrl = if ($null -eq $Url) {
                ''
            } elseif ($Url -is [System.Uri]) {
                if ($Url.IsAbsoluteUri) { $Url.AbsoluteUri } else { $Url.OriginalString }
            } else {
                [string]$Url
            }
            $trimmedUrl = $rawUrl.Trim()
            if ([string]::IsNullOrWhiteSpace($trimmedUrl) -or
                -not [System.Uri]::TryCreate($trimmedUrl, [System.UriKind]::Absolute, [ref]$parsedUrl) -or
                -not [string]::Equals($parsedUrl.Scheme, 'https', [System.StringComparison]::OrdinalIgnoreCase)) {
                throw [System.ArgumentException]::new('Snipe-IT URL must be an absolute HTTPS URL.', 'url')
            }
            if (-not [string]::IsNullOrEmpty($parsedUrl.UserInfo)) {
                throw [System.ArgumentException]::new('Snipe-IT URL must not include embedded credentials.', 'url')
            }
            if (-not [string]::IsNullOrEmpty($parsedUrl.Query) -or -not [string]::IsNullOrEmpty($parsedUrl.Fragment)) {
                throw [System.ArgumentException]::new('Snipe-IT base URL must not include a query string or fragment.', 'url')
            }
            $normalizedUrl = $trimmedUrl.TrimEnd('/')
        }

        $secureApiKey = $null
        if ($hasApiKey) {
            if ([string]::IsNullOrWhiteSpace($ApiKey)) {
                throw [System.ArgumentException]::new('Legacy API key must not be empty or whitespace.', 'apiKey')
            }
            $convertParams = @{
                Force       = $true
                AsPlainText = $true
                String      = $ApiKey
            }
            $secureApiKey = ConvertTo-SecureString @convertParams
        }

        $baseUrlText = ''
        $baseApiKeyRaw = $null
        if ($script:SnipeitPSSession -is [System.Collections.IDictionary]) {
            if ($script:SnipeitPSSession.Contains('url') -and $null -ne $script:SnipeitPSSession['url']) {
                $baseUrlText = ([string]$script:SnipeitPSSession['url']).Trim()
            }
            if ($script:SnipeitPSSession.Contains('apiKey')) {
                $baseApiKeyRaw = $script:SnipeitPSSession['apiKey']
            }
        }

        $parsedBaseUri = $null
        $hasValidBaseUrl = (-not [string]::IsNullOrWhiteSpace($baseUrlText)) -and
            [System.Uri]::TryCreate($baseUrlText, [System.UriKind]::Absolute, [ref]$parsedBaseUri) -and
            [string]::Equals($parsedBaseUri.Scheme, 'https', [System.StringComparison]::OrdinalIgnoreCase) -and
            [string]::IsNullOrEmpty($parsedBaseUri.UserInfo) -and
            [string]::IsNullOrEmpty($parsedBaseUri.Query) -and
            [string]::IsNullOrEmpty($parsedBaseUri.Fragment)

        $hasBaseApiKey = $false
        if ($baseApiKeyRaw -is [System.Security.SecureString]) {
            $hasBaseApiKey = $baseApiKeyRaw.Length -gt 0
        } elseif ($null -ne $baseApiKeyRaw) {
            $hasBaseApiKey = -not [string]::IsNullOrWhiteSpace([string]$baseApiKeyRaw)
        }

        $matchesBaseUrl = $false
        if ($hasUrl -and $hasValidBaseUrl) {
            $legacyOrigin = $parsedUrl.GetComponents([System.UriComponents]::SchemeAndServer, [System.UriFormat]::Unescaped)
            $baseOrigin = $parsedBaseUri.GetComponents([System.UriComponents]::SchemeAndServer, [System.UriFormat]::Unescaped)
            $legacyPath = $parsedUrl.AbsolutePath.TrimEnd('/')
            $basePath = $parsedBaseUri.AbsolutePath.TrimEnd('/')
            $matchesBaseUrl = $legacyOrigin.Equals($baseOrigin, [System.StringComparison]::OrdinalIgnoreCase) -and
                $legacyPath.Equals($basePath, [System.StringComparison]::Ordinal)
        }

        $effectiveUrl = $null
        $effectiveKey = $null
        $shareBaseThrottle = $false

        if ($hasUrl -and $hasApiKey) {
            $effectiveUrl = $normalizedUrl
            $effectiveKey = $secureApiKey
            $shareBaseThrottle = $matchesBaseUrl
        } elseif ($hasApiKey) {
            if (-not $hasValidBaseUrl) {
                throw [System.InvalidOperationException]::new('Please use Connect-SnipeitPS or supply -url when using -apiKey.')
            }
            $effectiveUrl = $baseUrlText.TrimEnd('/')
            $effectiveKey = $secureApiKey
            $shareBaseThrottle = $true
        } else {
            if (-not $matchesBaseUrl) {
                if ($hasBaseApiKey) {
                    throw [System.InvalidOperationException]::new('Legacy -url override targeting a different host or base path requires -apiKey to prevent sending the active session API key to another application.')
                }
                throw [System.InvalidOperationException]::new('Legacy -url override requires -apiKey when no matching active session exists.')
            }
            if (-not $hasBaseApiKey) {
                throw [System.InvalidOperationException]::new('Please use Connect-SnipeitPS or supply -apiKey before calling this command.')
            }
            $effectiveUrl = $normalizedUrl
            if ($baseApiKeyRaw -is [System.Security.SecureString]) {
                $effectiveKey = $baseApiKeyRaw
            } else {
                $baseConvertParams = @{
                    Force       = $true
                    AsPlainText = $true
                    String      = [string]$baseApiKeyRaw
                }
                $effectiveKey = ConvertTo-SecureString @baseConvertParams
            }
            $shareBaseThrottle = $true
        }

        $resolvedSession = [SnipeitSession]::new($effectiveUrl, $effectiveKey)
        if ($shareBaseThrottle -and $script:SnipeitPSSession -is [System.Collections.IDictionary]) {
            if ($script:SnipeitPSSession.Contains('throttleLimit') -and $null -ne $script:SnipeitPSSession['throttleLimit']) {
                $resolvedSession.ThrottleLimit = [int]$script:SnipeitPSSession['throttleLimit']
            }
            if ($script:SnipeitPSSession.Contains('throttleThreshold') -and $null -ne $script:SnipeitPSSession['throttleThreshold'] -and [int]$script:SnipeitPSSession['throttleThreshold'] -ge 1) {
                $resolvedSession.ThrottleThreshold = [int]$script:SnipeitPSSession['throttleThreshold']
            }
            if ($script:SnipeitPSSession.Contains('throttleMode') -and -not [string]::IsNullOrWhiteSpace([string]$script:SnipeitPSSession['throttleMode'])) {
                $resolvedSession.ThrottleMode = [string]$script:SnipeitPSSession['throttleMode']
            }
            if ($script:SnipeitPSSession.Contains('throttlePeriod') -and $null -ne $script:SnipeitPSSession['throttlePeriod'] -and [int]$script:SnipeitPSSession['throttlePeriod'] -ge 1) {
                $resolvedSession.ThrottlePeriod = [int]$script:SnipeitPSSession['throttlePeriod']
            }
            $sharedQueue = $null
            $sessionLock = if ($null -ne $script:SnipeitPSSession.SyncRoot) { $script:SnipeitPSSession.SyncRoot } else { $script:SnipeitPSSession }
            [System.Threading.Monitor]::Enter($sessionLock)
            try {
                if ($script:SnipeitPSSession.Contains('throttledRequests') -and $script:SnipeitPSSession['throttledRequests'] -is [System.Collections.Generic.Queue[long]]) {
                    $sharedQueue = $script:SnipeitPSSession['throttledRequests']
                } else {
                    $sharedQueue = [System.Collections.Generic.Queue[long]]::new()
                    if ($script:SnipeitPSSession.Contains('throttledRequests') -and $null -ne $script:SnipeitPSSession['throttledRequests']) {
                        foreach ($ts in @($script:SnipeitPSSession['throttledRequests'])) {
                            $sharedQueue.Enqueue([long]$ts)
                        }
                    }
                    $script:SnipeitPSSession['throttledRequests'] = $sharedQueue
                }
                if ($script:SnipeitPSSession.Contains('lastRequestFileTime') -and $null -ne $script:SnipeitPSSession['lastRequestFileTime']) {
                    $resolvedSession.LastRequestFileTime = [long]$script:SnipeitPSSession['lastRequestFileTime']
                }
            } finally {
                [System.Threading.Monitor]::Exit($sessionLock)
            }
            $resolvedSession.ThrottledRequests = $sharedQueue
        }

        return $resolvedSession
    }
}
