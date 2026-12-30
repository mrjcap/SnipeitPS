<#
.SYNOPSIS
Converts a SecureString or string API key to plaintext safely with guaranteed BSTR cleanup.

.DESCRIPTION
When passed a System.Security.SecureString, marshals it to an unmanaged BSTR, reads the
managed string, and frees the BSTR via ZeroFreeBSTR in a finally block. Non-SecureString
values are converted via [string].

.PARAMETER ApiKey
API key stored as SecureString or string.
#>
function ConvertFrom-SnipeitApiKey {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)]
        [object]$ApiKey
    )

    if ($ApiKey -is [System.Security.SecureString]) {
        $bstr = [System.IntPtr]::Zero
        try {
            $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($ApiKey)
            return [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
        }
        finally {
            if ($bstr -ne [System.IntPtr]::Zero) {
                [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
            }
        }
    }

    return [string]$ApiKey
}
