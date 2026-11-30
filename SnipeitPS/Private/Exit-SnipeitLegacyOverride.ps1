<#
.SYNOPSIS
Unconditionally clears temporary legacy URL and API key overrides from the module session.

.DESCRIPTION
Internal teardown primitive invoked from finally blocks so temporary legacy credentials
are always cleared regardless of caller WhatIf or Confirm preferences.
#>
function Exit-SnipeitLegacyOverride {
    [CmdletBinding()]
    param()

    process {
        Write-Verbose 'Exit-SnipeitLegacyOverride'
        if ($script:SnipeitPSSession -is [System.Collections.IDictionary]) {
            $script:SnipeitPSSession['legacyUrl'] = $null
            $script:SnipeitPSSession['legacyApiKey'] = $null
        }
    }
}
