<#
.SYNOPSIS
Atomically resolves effective URL, API key, and throttle-sharing flags from a SnipeitPS session.

.DESCRIPTION
Reads url, apiKey, legacyUrl, and legacyApiKey from an IDictionary session under its monitor lock
using ContainsKey or Contains (compatible with Hashtable, OrderedDictionary, and generic
Dictionary[string,object]), or reads Url and ApiKey from a typed SnipeitSession. When
RequireCredentials is set, enforces exact normalized base-URL matching before reusing the primary
API key for a URL-only legacy override, and throws if either the effective URL or API key is missing
or empty.

.PARAMETER Session
Optional SnipeitSession or IDictionary session; defaults to $script:SnipeitPSSession.

.PARAMETER RequireCredentials
When specified, enforces legacy credential pairing rules and requires both a non-empty effective URL
and a non-empty effective API key.
#>
function Resolve-SnipeitSessionEndpoint {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $false)]
        [object]$Session,

        [switch]$RequireCredentials
    )

    $activeSession = if ($null -ne $Session) { $Session } else { $script:SnipeitPSSession }
    if ($null -ne $activeSession -and $activeSession -isnot [System.Collections.IDictionary]) {
        $effectiveUrl = $activeSession.Url
        $effectiveApiKey = $activeSession.ApiKey
        if ($RequireCredentials) {
            $hasEffectiveUrl = -not [string]::IsNullOrWhiteSpace([string]$effectiveUrl)
            $hasEffectiveApiKey = $null -ne $effectiveApiKey -and (
                ($effectiveApiKey -is [System.Security.SecureString] -and $effectiveApiKey.Length -gt 0) -or
                ($effectiveApiKey -isnot [System.Security.SecureString] -and -not [string]::IsNullOrWhiteSpace([string]$effectiveApiKey))
            )
            if (-not $hasEffectiveUrl -or -not $hasEffectiveApiKey) {
                throw 'Please use Connect-SnipeitPS to set up a connection before any other commands.'
            }
        }
        return [pscustomobject]@{
            Session       = $activeSession
            Url           = $effectiveUrl
            BaseUrl       = $effectiveUrl
            ApiKey        = $effectiveApiKey
            UsedLegacyUrl = $false
            ShareThrottle = $true
        }
    }

    $baseUrl = $null
    $baseApiKey = $null
    $legacyUrl = $null
    $legacyApiKey = $null
    $effectiveUrl = $null
    $effectiveApiKey = $null
    $usedLegacyUrl = $false
    $shareThrottle = $true

    if ($activeSession -is [System.Collections.IDictionary]) {
        $hasContainsKey = $null -ne $activeSession.PSObject.Methods['ContainsKey']
        $sessionLock = if ($null -ne $activeSession.PSObject.Properties['SyncRoot'] -and $null -ne $activeSession.SyncRoot) { $activeSession.SyncRoot } else { $activeSession }
        [System.Threading.Monitor]::Enter($sessionLock)
        try {
            if (($hasContainsKey -and $activeSession.ContainsKey('url')) -or (-not $hasContainsKey -and $activeSession.Contains('url'))) {
                $baseUrl = $activeSession['url']
            }
            if (($hasContainsKey -and $activeSession.ContainsKey('apiKey')) -or (-not $hasContainsKey -and $activeSession.Contains('apiKey'))) {
                $baseApiKey = $activeSession['apiKey']
            }
            if (($hasContainsKey -and $activeSession.ContainsKey('legacyUrl')) -or (-not $hasContainsKey -and $activeSession.Contains('legacyUrl'))) {
                $legacyUrl = $activeSession['legacyUrl']
            }
            if (($hasContainsKey -and $activeSession.ContainsKey('legacyApiKey')) -or (-not $hasContainsKey -and $activeSession.Contains('legacyApiKey'))) {
                $legacyApiKey = $activeSession['legacyApiKey']
            }
        }
        finally {
            [System.Threading.Monitor]::Exit($sessionLock)
        }

        $hasLegacyUrl = $null -ne $legacyUrl -and -not [string]::IsNullOrWhiteSpace([string]$legacyUrl)
        $hasLegacyApiKey = $null -ne $legacyApiKey -and (
            ($legacyApiKey -is [System.Security.SecureString] -and $legacyApiKey.Length -gt 0) -or
            ($legacyApiKey -isnot [System.Security.SecureString] -and -not [string]::IsNullOrWhiteSpace([string]$legacyApiKey))
        )

        $usedLegacyUrl = $hasLegacyUrl
        $effectiveUrl = if ($hasLegacyUrl) { $legacyUrl } else { $baseUrl }

        $matchesBaseUrl = $false
        if ($hasLegacyUrl -and $null -ne $baseUrl -and -not [string]::IsNullOrWhiteSpace([string]$baseUrl)) {
            try {
                $validatedLegacy = Resolve-SnipeitValidatedBaseUrl -Url $legacyUrl -ParameterName 'Session.Url'
                $validatedBase = Resolve-SnipeitValidatedBaseUrl -Url $baseUrl -ParameterName 'Session.Url'
                $matchesBaseUrl = $validatedLegacy.Origin.Equals($validatedBase.Origin, [System.StringComparison]::OrdinalIgnoreCase) -and
                $validatedLegacy.BasePath.Equals($validatedBase.BasePath, [System.StringComparison]::Ordinal)
            }
            catch {
                $matchesBaseUrl = $false
            }
        }

        if ($hasLegacyUrl -and -not $matchesBaseUrl) {
            $shareThrottle = $false
        }

        if ($RequireCredentials) {
            if ($hasLegacyApiKey) {
                $effectiveApiKey = $legacyApiKey
            }
            elseif ($hasLegacyUrl) {
                if ($matchesBaseUrl) {
                    $effectiveApiKey = $baseApiKey
                }
                elseif ($null -ne $baseApiKey) {
                    throw [System.InvalidOperationException]::new('Legacy -url override targeting a different host or base path requires -apiKey to prevent sending the active session API key to another application.')
                }
            }
            else {
                $effectiveApiKey = $baseApiKey
            }
        }
        else {
            $effectiveApiKey = if ($hasLegacyApiKey) { $legacyApiKey } else { $baseApiKey }
        }
    }
    elseif ($null -ne $activeSession) {
        $effectiveUrl = $activeSession.Url
        $baseUrl = $activeSession.Url
        $effectiveApiKey = $activeSession.ApiKey
    }

    if ($RequireCredentials) {
        $hasEffectiveUrl = $null -ne $effectiveUrl -and -not [string]::IsNullOrWhiteSpace([string]$effectiveUrl)
        $hasEffectiveApiKey = $null -ne $effectiveApiKey -and (
            ($effectiveApiKey -is [System.Security.SecureString] -and $effectiveApiKey.Length -gt 0) -or
            ($effectiveApiKey -isnot [System.Security.SecureString] -and -not [string]::IsNullOrWhiteSpace([string]$effectiveApiKey))
        )
        if (-not $hasEffectiveUrl -or -not $hasEffectiveApiKey) {
            throw 'Please use Connect-SnipeitPS to set up a connection before any other commands.'
        }
    }

    return [pscustomobject]@{
        Session       = $activeSession
        Url           = $effectiveUrl
        BaseUrl       = $baseUrl
        ApiKey        = $effectiveApiKey
        UsedLegacyUrl = $usedLegacyUrl
        ShareThrottle = $shareThrottle
    }
}
