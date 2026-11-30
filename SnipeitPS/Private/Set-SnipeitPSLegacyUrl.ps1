<#
.SYNOPSIS
Sets the temporary legacy URL override on the module session.

.DESCRIPTION
Validates that the supplied URL is a non-empty absolute HTTPS URL, trims whitespace and
trailing slashes, and stores it in the module session dictionary after ShouldProcess confirmation.

.PARAMETER url
Absolute HTTPS URL string or Uri for the temporary legacy override.
#>
function Set-SnipeitPSLegacyUrl {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = 'Low'
    )]
    param(
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        [object]$url
    )
    process {
        $rawUrl = if ($null -eq $url) {
            ''
        } elseif ($url -is [System.Uri]) {
            if ($url.IsAbsoluteUri) { $url.AbsoluteUri } else { $url.OriginalString }
        } else {
            [string]$url
        }
        $trimmedUrl = $rawUrl.Trim()
        $parsedUri = $null
        if ([string]::IsNullOrWhiteSpace($trimmedUrl) -or
            -not [System.Uri]::TryCreate($trimmedUrl, [System.UriKind]::Absolute, [ref]$parsedUri) -or
            $parsedUri.Scheme -ne 'https') {
            throw [System.ArgumentException]::new('Snipe-IT URL must be an absolute HTTPS URL.', 'url')
        }
        if ($PSCmdlet.ShouldProcess($trimmedUrl.TrimEnd('/'), 'Set legacy API session URL')) {
            Enter-SnipeitLegacyOverride -Url $trimmedUrl
        }
    }
}
