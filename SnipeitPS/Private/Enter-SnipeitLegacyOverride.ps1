<#
.SYNOPSIS
Stores validated temporary legacy URL and API key overrides in the module session.

.DESCRIPTION
Internal primitive invoked from already-confirmed ShouldProcess scopes or guarded legacy
setter helpers. Validates HTTPS URLs and non-empty API keys before updating module state.

.PARAMETER Url
Optional absolute HTTPS URL string or Uri to store as legacyUrl.

.PARAMETER ApiKey
Optional non-empty plaintext API key string to convert to SecureString and store as legacyApiKey.
#>
function Enter-SnipeitLegacyOverride {
    [CmdletBinding()]
    [System.Diagnostics.CodeAnalysis.SuppressMessage('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'Legacy -apiKey parameter accepts plaintext for backward compatibility and converts it to SecureString immediately.')]
    param(
        [Parameter(Mandatory = $false)]
        [AllowNull()]
        [object]$Url,

        [Parameter(Mandatory = $false)]
        [AllowEmptyString()]
        [string]$ApiKey
    )

    process {
        $hasUrl = $PSBoundParameters.ContainsKey('Url')
        $hasApiKey = $PSBoundParameters.ContainsKey('ApiKey')
        $normalizedUrl = $null
        $secureApiKey = $null

        if ($hasUrl) {
            $rawUrl = if ($null -eq $Url) {
                ''
            } elseif ($Url -is [System.Uri]) {
                if ($Url.IsAbsoluteUri) { $Url.AbsoluteUri } else { $Url.OriginalString }
            } else {
                [string]$Url
            }
            $trimmedUrl = $rawUrl.Trim()
            $parsedUri = $null
            if ([string]::IsNullOrWhiteSpace($trimmedUrl) -or
                -not [System.Uri]::TryCreate($trimmedUrl, [System.UriKind]::Absolute, [ref]$parsedUri) -or
                -not [string]::Equals($parsedUri.Scheme, 'https', [System.StringComparison]::OrdinalIgnoreCase)) {
                throw [System.ArgumentException]::new('Snipe-IT URL must be an absolute HTTPS URL.', 'url')
            }
            if (-not [string]::IsNullOrEmpty($parsedUri.UserInfo)) {
                throw [System.ArgumentException]::new('Snipe-IT URL must not include embedded credentials.', 'url')
            }
            if (-not [string]::IsNullOrEmpty($parsedUri.Query) -or -not [string]::IsNullOrEmpty($parsedUri.Fragment)) {
                throw [System.ArgumentException]::new('Snipe-IT base URL must not include a query string or fragment.', 'url')
            }
            $normalizedUrl = $trimmedUrl.TrimEnd('/')
        }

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

        if ($hasUrl) {
            $script:SnipeitPSSession['legacyUrl'] = $normalizedUrl
        }
        if ($hasApiKey) {
            $script:SnipeitPSSession['legacyApiKey'] = $secureApiKey
        }
    }
}
