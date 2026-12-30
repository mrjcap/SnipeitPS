<#
.SYNOPSIS
Validates and canonicalizes a Snipe-IT HTTPS base URL.

.DESCRIPTION
Enforces that a base URL is an absolute HTTPS URL without embedded credentials (including an
empty '@' userinfo delimiter), query strings, fragments, backslashes, encoded path separators,
or dot-segment traversal, and returns canonicalized URI components.

.PARAMETER Url
URL string or Uri to validate.

.PARAMETER ParameterName
Parameter name to report in ArgumentException errors.
#>
function Resolve-SnipeitValidatedBaseUrl {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        [object]$Url,

        [Parameter(Mandatory = $false)]
        [string]$ParameterName = 'url'
    )

    $rawUrl = if ($null -eq $Url) {
        ''
    }
    elseif ($Url -is [string]) {
        $Url
    }
    elseif ($Url -is [System.Uri]) {
        $Url.OriginalString
    }
    else {
        [string]$Url
    }

    if ($rawUrl.Length -gt 0 -and $null -ne $script:SnipeitValidatedBaseUrlCache) {
        $cachedResult = $null
        if ($script:SnipeitValidatedBaseUrlCache.TryGetValue($rawUrl, [ref]$cachedResult)) {
            return $cachedResult
        }
    }

    $trimmedUrl = $rawUrl.Trim()
    $parsedUri = $null
    if ([string]::IsNullOrWhiteSpace($trimmedUrl) -or
        -not [System.Uri]::TryCreate($trimmedUrl, [System.UriKind]::Absolute, [ref]$parsedUri) -or
        -not [string]::Equals($parsedUri.Scheme, 'https', [System.StringComparison]::OrdinalIgnoreCase)) {
        throw [System.ArgumentException]::new('Snipe-IT URL must be an absolute HTTPS URL.', $ParameterName)
    }

    $schemeSepIndex = $trimmedUrl.IndexOf('://', [System.StringComparison]::Ordinal)
    if ($schemeSepIndex -lt 0) {
        throw [System.ArgumentException]::new('Snipe-IT URL must be an absolute HTTPS URL.', $ParameterName)
    }

    $afterScheme = $trimmedUrl.Substring($schemeSepIndex + 3)
    $delimIndex = $afterScheme.IndexOfAny([char[]]@('/', '\', '?', '#'))
    $rawAuthority = if ($delimIndex -ge 0) { $afterScheme.Substring(0, $delimIndex) } else { $afterScheme }
    $rawRemainder = if ($delimIndex -ge 0) { $afterScheme.Substring($delimIndex) } else { '' }

    if (-not [string]::IsNullOrEmpty($parsedUri.UserInfo) -or $rawAuthority.Contains('@')) {
        throw [System.ArgumentException]::new('Snipe-IT URL must not include embedded credentials.', $ParameterName)
    }

    if (-not [string]::IsNullOrEmpty($parsedUri.Query) -or -not [string]::IsNullOrEmpty($parsedUri.Fragment) -or
        $rawRemainder.Contains('?') -or $rawRemainder.Contains('#')) {
        throw [System.ArgumentException]::new('Snipe-IT base URL must not include a query string or fragment.', $ParameterName)
    }

    if ($rawRemainder.Contains('\')) {
        throw [System.ArgumentException]::new('Snipe-IT base URL must not contain backslashes.', $ParameterName)
    }

    if ($rawRemainder -match '%(?![0-9A-Fa-f]{2})') {
        throw [System.ArgumentException]::new('Snipe-IT base URL must not contain malformed percent-encoding.', $ParameterName)
    }

    if ($rawRemainder -match '(?i)%(2e|2f|5c)') {
        throw [System.ArgumentException]::new('Snipe-IT base URL must not contain encoded path separators or dot segments.', $ParameterName)
    }

    if (-not [string]::IsNullOrEmpty($rawRemainder)) {
        foreach ($segment in ($rawRemainder -split '/')) {
            if ($segment -eq '.' -or $segment -eq '..') {
                throw [System.ArgumentException]::new('Snipe-IT base URL must not contain dot-segment traversal.', $ParameterName)
            }
        }
    }

    $origin = $parsedUri.GetComponents([System.UriComponents]::SchemeAndServer, [System.UriFormat]::Unescaped)
    $basePath = $parsedUri.AbsolutePath.TrimEnd('/')
    $canonicalUrl = "$origin$basePath"
    $canonicalUri = [System.Uri]::new($canonicalUrl)
    $reOrigin = $canonicalUri.GetComponents([System.UriComponents]::SchemeAndServer, [System.UriFormat]::Unescaped)
    $reBasePath = $canonicalUri.AbsolutePath.TrimEnd('/')
    if ($reOrigin -cne $origin -or $reBasePath -cne $basePath) {
        $origin = $reOrigin
        $basePath = $reBasePath
        $canonicalUrl = "$origin$basePath"
        $canonicalUri = [System.Uri]::new($canonicalUrl)
    }

    $validated = [pscustomobject]@{
        Url      = $canonicalUrl
        Uri      = $canonicalUri
        Origin   = $origin
        BasePath = $basePath
    }

    if ($null -ne $script:SnipeitValidatedBaseUrlCache) {
        $maxEntries = if ($script:SnipeitValidatedBaseUrlCacheMax -gt 0) { $script:SnipeitValidatedBaseUrlCacheMax } else { 128 }
        if ($script:SnipeitValidatedBaseUrlCache.Count -ge $maxEntries) {
            $script:SnipeitValidatedBaseUrlCache.Clear()
        }
        [void]$script:SnipeitValidatedBaseUrlCache.TryAdd($rawUrl, $validated)
    }

    return $validated
}
