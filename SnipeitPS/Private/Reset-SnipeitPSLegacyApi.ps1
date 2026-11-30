<#
.SYNOPSIS
Clears temporary legacy URL and API key overrides from the module session.

.DESCRIPTION
Guarded Reset entry point that clears legacyUrl and legacyApiKey on the module session
dictionary after ShouldProcess confirmation.
#>
function Reset-SnipeitPSLegacyApi {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = 'Low'
    )]
    param()
    process {
        if ($PSCmdlet.ShouldProcess('Legacy API Session', 'Reset')) {
            Write-Verbose 'Reset-SnipeitPSLegacyApi'
            Exit-SnipeitLegacyOverride
        }
    }
}
