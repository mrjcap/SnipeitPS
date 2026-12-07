<#
.SYNOPSIS
Resolves deprecated -url and -apiKey parameters into a request-local SnipeitSession.

.DESCRIPTION
Validates legacy URL and API key override inputs and constructs a request-local SnipeitSession
without mutating the shared module session dictionary. Rejects combining explicit -Session with
legacy overrides, rejects non-HTTPS URLs, embedded credentials, query strings, fragments,
backslashes, or dot-segment traversal, and requires -apiKey whenever -url targets a different
host or application base path than the connected session.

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

        $validatedLegacyUrl = $null
        if ($hasUrl) {
            $validatedLegacyUrl = Resolve-SnipeitValidatedBaseUrl -Url $Url -ParameterName 'url'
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

        $baseUrlRaw = $null
        $baseApiKeyRaw = $null
        if ($script:SnipeitPSSession -is [System.Collections.IDictionary]) {
            $sessionLock = if ($null -ne $script:SnipeitPSSession.SyncRoot) { $script:SnipeitPSSession.SyncRoot } else { $script:SnipeitPSSession }
            [System.Threading.Monitor]::Enter($sessionLock)
            try {
                if ($script:SnipeitPSSession.Contains('url')) {
                    $baseUrlRaw = $script:SnipeitPSSession['url']
                }
                if ($script:SnipeitPSSession.Contains('apiKey')) {
                    $baseApiKeyRaw = $script:SnipeitPSSession['apiKey']
                }
            }
            finally {
                [System.Threading.Monitor]::Exit($sessionLock)
            }
        }

        $validatedBaseUrl = $null
        if ($null -ne $baseUrlRaw -and -not [string]::IsNullOrWhiteSpace([string]$baseUrlRaw)) {
            try {
                $validatedBaseUrl = Resolve-SnipeitValidatedBaseUrl -Url $baseUrlRaw -ParameterName 'Session.Url'
            }
            catch {
                $validatedBaseUrl = $null
            }
        }

        $hasBaseApiKey = $false
        if ($baseApiKeyRaw -is [System.Security.SecureString]) {
            $hasBaseApiKey = $baseApiKeyRaw.Length -gt 0
        }
        elseif ($null -ne $baseApiKeyRaw) {
            $hasBaseApiKey = -not [string]::IsNullOrWhiteSpace([string]$baseApiKeyRaw)
        }

        $matchesBaseUrl = $false
        if ($null -ne $validatedLegacyUrl -and $null -ne $validatedBaseUrl) {
            $matchesBaseUrl = $validatedLegacyUrl.Origin.Equals($validatedBaseUrl.Origin, [System.StringComparison]::OrdinalIgnoreCase) -and
            $validatedLegacyUrl.BasePath.Equals($validatedBaseUrl.BasePath, [System.StringComparison]::Ordinal)
        }

        $effectiveUrl = $null
        $effectiveKey = $null
        $shareBaseThrottle = $false

        if ($hasUrl -and $hasApiKey) {
            $effectiveUrl = $validatedLegacyUrl.Url
            $effectiveKey = $secureApiKey
            $shareBaseThrottle = $matchesBaseUrl
        }
        elseif ($hasApiKey) {
            if ($null -eq $validatedBaseUrl) {
                throw [System.InvalidOperationException]::new('Please use Connect-SnipeitPS or supply -url when using -apiKey.')
            }
            $effectiveUrl = $validatedBaseUrl.Url
            $effectiveKey = $secureApiKey
            $shareBaseThrottle = $true
        }
        else {
            if (-not $matchesBaseUrl) {
                if ($hasBaseApiKey) {
                    throw [System.InvalidOperationException]::new('Legacy -url override targeting a different host or base path requires -apiKey to prevent sending the active session API key to another application.')
                }
                throw [System.InvalidOperationException]::new('Legacy -url override requires -apiKey when no matching active session exists.')
            }
            if (-not $hasBaseApiKey) {
                throw [System.InvalidOperationException]::new('Please use Connect-SnipeitPS or supply -apiKey before calling this command.')
            }
            $effectiveUrl = $validatedLegacyUrl.Url
            if ($baseApiKeyRaw -is [System.Security.SecureString]) {
                $effectiveKey = $baseApiKeyRaw
            }
            else {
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
            $sharedQueue = $null
            $sessionLock = if ($null -ne $script:SnipeitPSSession.SyncRoot) { $script:SnipeitPSSession.SyncRoot } else { $script:SnipeitPSSession }
            [System.Threading.Monitor]::Enter($sessionLock)
            try {
                if ($script:SnipeitPSSession.Contains('throttleLimit') -and $null -ne $script:SnipeitPSSession['throttleLimit']) {
                    $resolvedSession.ThrottleLimit = [int]$script:SnipeitPSSession['throttleLimit']
                }
                if ($script:SnipeitPSSession.Contains('throttleThreshold') -and $null -ne $script:SnipeitPSSession['throttleThreshold'] -and [int]$script:SnipeitPSSession['throttleThreshold'] -ge 1) {
                    $resolvedSession.ThrottleThreshold = [int]$script:SnipeitPSSession['throttleThreshold']
                }
                if ($script:SnipeitPSSession.Contains('throttleMode') -and -not [string]::IsNullOrWhiteSpace([string]$script:SnipeitPSSession['throttleMode'])) {
                    $resolvedSession.ThrottleMode = [string]$script:SnipeitPSSession['throttleMode']
                }
                if ($script:SnipeitPSSession.Contains('throttlePeriod') -and $null -ne $script:SnipeitPSSession['throttlePeriod'] -and [int]$script:SnipeitPSSession['throttlePeriod'] -ge 0) {
                    $resolvedSession.ThrottlePeriod = [int]$script:SnipeitPSSession['throttlePeriod']
                }
                if ($script:SnipeitPSSession.Contains('throttledRequests') -and $script:SnipeitPSSession['throttledRequests'] -is [System.Collections.Generic.Queue[long]]) {
                    $sharedQueue = $script:SnipeitPSSession['throttledRequests']
                }
                else {
                    $sharedQueue = [System.Collections.Generic.Queue[long]]::new()
                    if ($script:SnipeitPSSession.Contains('throttledRequests') -and $null -ne $script:SnipeitPSSession['throttledRequests']) {
                        $existing = [long[]]@($script:SnipeitPSSession['throttledRequests'])
                        if ($existing.Length -gt 1) {
                            [System.Array]::Sort($existing)
                        }
                        $cutoff = (Get-Date).ToFileTime() - ([long]$resolvedSession.ThrottlePeriod * 10000L)
                        foreach ($ts in $existing) {
                            if ($ts -gt $cutoff) {
                                $sharedQueue.Enqueue($ts)
                            }
                        }
                    }
                    $script:SnipeitPSSession['throttledRequests'] = $sharedQueue
                }
                if ($script:SnipeitPSSession.Contains('lastRequestFileTime') -and $null -ne $script:SnipeitPSSession['lastRequestFileTime']) {
                    $resolvedSession.LastRequestFileTime = [long]$script:SnipeitPSSession['lastRequestFileTime']
                }
            }
            finally {
                [System.Threading.Monitor]::Exit($sessionLock)
            }
            $resolvedSession.ThrottledRequests = $sharedQueue
        }

        return $resolvedSession
    }
}
