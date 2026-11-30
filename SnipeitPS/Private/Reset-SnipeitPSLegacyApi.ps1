<#
.SYNOPSIS
Clears temporary legacy URL and API key overrides from the module session.

.DESCRIPTION
Unconditionally resets legacyUrl and legacyApiKey on the module session dictionary so
finally-block cleanup always succeeds regardless of caller WhatIf or Confirm preferences.
#>
function Reset-SnipeitPSLegacyApi {
    [CmdletBinding()]
    [System.Diagnostics.CodeAnalysis.SuppressMessage('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Internal cleanup helper must unconditionally clear temporary legacy credentials even under WhatIf or Confirm.')]
    param()
    process {
        Write-Verbose 'Reset-SnipeitPSLegacyApi'
        if ($script:SnipeitPSSession -is [System.Collections.IDictionary]) {
            $script:SnipeitPSSession['legacyUrl'] = $null
            $script:SnipeitPSSession['legacyApiKey'] = $null
        }
    }
}
