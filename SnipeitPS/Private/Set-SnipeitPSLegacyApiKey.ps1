<#
.SYNOPSIS
Sets the temporary legacy API key override on the module session.

.DESCRIPTION
Validates that the supplied legacy API key is non-empty, converts it to a SecureString,
and stores it in the module session dictionary.

.PARAMETER apiKey
Plaintext legacy Snipe-IT API key string.
#>
function Set-SnipeitPSLegacyApiKey {
    [CmdletBinding()]
    [System.Diagnostics.CodeAnalysis.SuppressMessage('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Internal helper invoked inside caller ShouldProcess guard to store a temporary legacy API key override.')]
    [System.Diagnostics.CodeAnalysis.SuppressMessage('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'Legacy -apiKey parameter accepts plaintext for backward compatibility and converts it to SecureString immediately.')]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$apiKey
    )
    process {
        if ([string]::IsNullOrWhiteSpace($apiKey)) {
            throw [System.ArgumentException]::new('Legacy API key must not be empty or whitespace.', 'apiKey')
        }
        $convertParams = @{
            Force       = $true
            AsPlainText = $true
            String      = $apiKey
        }
        $script:SnipeitPSSession['legacyApiKey'] = ConvertTo-SecureString @convertParams
    }
}
