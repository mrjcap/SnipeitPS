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
            $sessionLock = if ($null -ne $script:SnipeitPSSession.SyncRoot) { $script:SnipeitPSSession.SyncRoot } else { $script:SnipeitPSSession }
            [System.Threading.Monitor]::Enter($sessionLock)
            try {
                $script:SnipeitPSSession['legacyUrl'] = $null
                $script:SnipeitPSSession['legacyApiKey'] = $null
            }
            finally {
                [System.Threading.Monitor]::Exit($sessionLock)
            }
        }
    }
}
