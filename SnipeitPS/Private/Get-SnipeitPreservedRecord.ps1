<#
.SYNOPSIS
Fetches an existing Snipe-IT record for read-modify-write company preservation and quantity guards.

.DESCRIPTION
Performs a pre-flight GET against an entity endpoint to hydrate an omitted company_id
(preventing upstream Snipe-IT PATCH requests from clearing company_id to null) and to
validate requested stock quantities against currently checked-out units before mutating.

.PARAMETER Api
Relative API path for the target resource (for example /api/v1/accessories/7).

.PARAMETER ResourceLabel
Human-readable resource label used in error messages (for example 'Accessory 7').

.PARAMETER Session
Optional custom SnipeitSession instance.
#>
function Get-SnipeitPreservedRecord {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Api,

        [Parameter(Mandatory = $true)]
        [string]$ResourceLabel,

        [Parameter(Mandatory = $false)]
        [object]$Session
    )

    $current = Invoke-SnipeitMethod -Api $Api -Method GET -Session $Session
    if ($null -eq $current) {
        $err = [System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new("Cannot preserve settings for $ResourceLabel because its pre-flight lookup failed."),
            'SnipeitPreflightLookupFailed',
            [System.Management.Automation.ErrorCategory]::InvalidResult,
            @{ Api = $Api }
        )
        $PSCmdlet.ThrowTerminatingError($err)
    }
    return $current
}
