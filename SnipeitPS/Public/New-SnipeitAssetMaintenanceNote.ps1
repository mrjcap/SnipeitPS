<#
.SYNOPSIS
Add a maintenance journal note.

.DESCRIPTION
POST /api/v1/maintenances/{id}/notes adds the same journal note to each supplied record without completing maintenance.
On unpatched Snipe-IT servers, maintenance notes are stored as Actionlog records with company_id set to NULL, which can expose note text across companies when Full Multiple Companies Support (FMCS) is enabled. Avoid placing tenant-sensitive information in maintenance journal notes until the server is patched.

.PARAMETER id
One or more maintenance record IDs, each from 1 to 2147483647.

.PARAMETER note
Journal note text. Cannot be null, empty, or whitespace.

.PARAMETER Session
Optional SnipeitSession instance. If omitted or null, uses the current module connection.

.OUTPUTS
System.Management.Automation.PSCustomObject

.EXAMPLE
New-SnipeitAssetMaintenanceNote -id 44 -note 'Replacement ordered' -WhatIf

.NOTES
Requires a connection to a Snipe-IT server that supports this endpoint. Supports -WhatIf and -Confirm. Confirmation impact is Medium.
Warning: On unpatched Snipe-IT servers with Full Multiple Companies Support (FMCS) enabled, created maintenance journal notes have company_id = NULL and may be visible across company boundaries.
#>
function New-SnipeitAssetMaintenanceNote {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
        [ValidateRange(1, [int]::MaxValue)]
        [int[]]$id,

        [Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
        [ValidateNotNullOrEmpty()]
        [ValidateScript({ -not [string]::IsNullOrWhiteSpace($_) })]
        [string]$note,

        [SnipeitSession]$Session
    )
    process {
        $body = @{ note = $note }
        foreach ($itemId in $id) {
            if ($PSCmdlet.ShouldProcess("maintenances/$itemId/notes", $MyInvocation.MyCommand.Name)) {
                Invoke-SnipeitMethod -Api "$script:SnipeitApiPrefix/maintenances/$itemId/notes" -Method POST -Body $body -Session $Session
            }
        }
    }
}
