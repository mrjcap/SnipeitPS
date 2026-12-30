<#
.SYNOPSIS
Validates an absolute HTTPS request or download URI against traversal and optional session boundaries.

.DESCRIPTION
Trims and validates that the supplied URI is an absolute HTTPS URL without embedded credentials,
backslashes, or raw/percent-encoded dot-segment traversal (up to 4 decoding passes). When a
validated session object is supplied, also enforces case-insensitive origin equality and exact
case-sensitive base-path boundary containment.

.PARAMETER Uri
Raw URI string to validate.

.PARAMETER ValidatedSession
Optional result from Resolve-SnipeitValidatedBaseUrl to enforce origin and base-path boundaries.

.PARAMETER ParsedUri
Optional pre-parsed System.Uri instance to skip syntactic validation when checking session bounds.

.PARAMETER UriLabel
Human-readable label included in exception messages (e.g., 'Request URI' or 'Download URI').

.PARAMETER ParameterName
Parameter name attached to ArgumentException instances.
#>
function Resolve-SnipeitValidatedRequestUri {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Uri,

        [Parameter(Mandatory = $false)]
        [object]$ValidatedSession,

        [Parameter(Mandatory = $false)]
        [System.Uri]$ParsedUri,

        [Parameter(Mandatory = $false)]
        [string]$UriLabel = 'Request URI',

        [Parameter(Mandatory = $false)]
        [string]$ParameterName = 'Request.Uri'
    )

    $trimmedUri = ([string]$Uri).Trim()
    $resolvedUri = $ParsedUri

    if ($null -eq $resolvedUri) {
        if ([string]::IsNullOrWhiteSpace($trimmedUri) -or
            -not [System.Uri]::TryCreate($trimmedUri, [System.UriKind]::Absolute, [ref]$resolvedUri) -or
            -not [string]::Equals($resolvedUri.Scheme, 'https', [System.StringComparison]::OrdinalIgnoreCase)) {
            throw [System.ArgumentException]::new("$UriLabel must be an absolute HTTPS URL.", $ParameterName)
        }
        $reqSchemeSep = $trimmedUri.IndexOf('://', [System.StringComparison]::Ordinal)
        if ($reqSchemeSep -lt 0) {
            throw [System.ArgumentException]::new("$UriLabel must be an absolute HTTPS URL.", $ParameterName)
        }
        $reqAfterScheme = $trimmedUri.Substring($reqSchemeSep + 3)
        $reqDelim = $reqAfterScheme.IndexOfAny([char[]]@('/', '\', '?', '#'))
        $reqAuthority = if ($reqDelim -ge 0) { $reqAfterScheme.Substring(0, $reqDelim) } else { $reqAfterScheme }
        $reqRest = if ($reqDelim -ge 0) { $reqAfterScheme.Substring($reqDelim) } else { '' }
        $reqQueryOrFrag = $reqRest.IndexOfAny([char[]]@('?', '#'))
        $rawReqPath = if ($reqQueryOrFrag -ge 0) { $reqRest.Substring(0, $reqQueryOrFrag) } else { $reqRest }

        if (-not [string]::IsNullOrEmpty($resolvedUri.UserInfo) -or $reqAuthority.Contains('@')) {
            throw [System.ArgumentException]::new("$UriLabel must not include embedded credentials.", $ParameterName)
        }
        if (-not [string]::IsNullOrEmpty($rawReqPath) -and $rawReqPath.IndexOfAny($script:SnipeitSuspiciousPathChars) -ge 0) {
            $decodedReqPath = $rawReqPath
            for ($decodePass = 0; $decodePass -lt 4; $decodePass++) {
                if ($decodedReqPath.Contains('\')) {
                    throw [System.ArgumentException]::new("$UriLabel path must not contain backslashes.", $ParameterName)
                }
                if (-not [string]::IsNullOrEmpty($decodedReqPath)) {
                    foreach ($segment in ($decodedReqPath -split '/')) {
                        if ($segment -eq '.' -or $segment -eq '..') {
                            throw [System.ArgumentException]::new("$UriLabel path must not contain dot-segment traversal.", $ParameterName)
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
                throw [System.ArgumentException]::new("$UriLabel path must not contain backslashes.", $ParameterName)
            }
            if (-not [string]::IsNullOrEmpty($decodedReqPath)) {
                foreach ($segment in ($decodedReqPath -split '/')) {
                    if ($segment -eq '.' -or $segment -eq '..') {
                        throw [System.ArgumentException]::new("$UriLabel path must not contain dot-segment traversal.", $ParameterName)
                    }
                }
            }
        }
    }

    $requestOrigin = $resolvedUri.GetComponents([System.UriComponents]::SchemeAndServer, [System.UriFormat]::Unescaped)
    $sessionOrigin = $requestOrigin
    $sessionBasePath = ''

    if ($null -ne $ValidatedSession) {
        $sessionOrigin = $ValidatedSession.Origin
        if (-not $requestOrigin.Equals($sessionOrigin, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw [System.InvalidOperationException]::new("$UriLabel origin '$requestOrigin' does not match active session origin '$sessionOrigin'; aborting to avoid sending bearer credentials to a mismatched host.")
        }
        $sessionBasePath = $ValidatedSession.BasePath
        $requestPath = $resolvedUri.AbsolutePath
        if (-not [string]::IsNullOrEmpty($sessionBasePath) -and
            -not $requestPath.Equals($sessionBasePath, [System.StringComparison]::Ordinal) -and
            -not $requestPath.StartsWith("$sessionBasePath/", [System.StringComparison]::Ordinal)) {
            throw [System.InvalidOperationException]::new("$UriLabel path '$requestPath' does not fall under active session base path '$sessionBasePath'; aborting to avoid sending bearer credentials to another application on the same host.")
        }
    }

    return [pscustomobject]@{
        Uri       = $trimmedUri
        ParsedUri = $resolvedUri
        Origin    = $sessionOrigin
        BasePath  = $sessionBasePath
    }
}
