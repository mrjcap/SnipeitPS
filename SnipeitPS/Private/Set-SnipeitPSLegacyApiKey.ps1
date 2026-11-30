<#
.SYNOPSIS
Sets the temporary legacy API key override on the module session.

.DESCRIPTION
Validates that the supplied legacy API key is non-empty, converts it to a SecureString,
and stores it in the module session dictionary after ShouldProcess confirmation.

.PARAMETER apiKey
Plaintext legacy Snipe-IT API key string.
#>
function Set-SnipeitPSLegacyApiKey {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = 'Low'
    )]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$apiKey
    )
    process {
        if ([string]::IsNullOrWhiteSpace($apiKey)) {
            throw [System.ArgumentException]::new('Legacy API key must not be empty or whitespace.', 'apiKey')
        }
        if ($PSCmdlet.ShouldProcess('Legacy API Session', 'Set legacy API key')) {
            Enter-SnipeitLegacyOverride -ApiKey $apiKey
        }
    }
}
