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
        $validated = Resolve-SnipeitValidatedBaseUrl -Url $url -ParameterName 'url'
        if ($PSCmdlet.ShouldProcess('Legacy API Session', 'Set legacy API session URL')) {
            Enter-SnipeitLegacyOverride -Url $validated.Url
        }
    }
}
