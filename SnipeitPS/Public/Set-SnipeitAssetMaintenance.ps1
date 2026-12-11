<#
.SYNOPSIS
Set properties of a Snipe-IT Asset Maintenance

.PARAMETER id
An ID of a specific Asset Maintenance

.PARAMETER asset_id
ID of the asset

.PARAMETER supplier_id
Optional positive supplier ID. Pass null to clear the supplier.

.PARAMETER asset_maintenance_type
Existing numeric maintenance type ID or exact unique catalog name. Omit to preserve the current type.
Names are resolved through the server's maintenance-types catalog.

.PARAMETER title
Title of maintenance

.PARAMETER start_date
Start date of maintenance

.PARAMETER expected_completion_date
Nullable expected completion date. completion_date is a legacy alias.

.PARAMETER is_warranty
Whether maintenance is under warranty

.PARAMETER cost
Nullable cost of maintenance. The server normalizes zero to null.

.PARAMETER url
Related URL, up to 255 characters. An empty value clears the URL.

.PARAMETER completed_at
Nullable actual completion timestamp. Must fall between start_date and the server's current time.

.PARAMETER completed_by
Nullable positive ID of the user who completed the maintenance.

.PARAMETER asset_maintenance_time
Nullable recorded maintenance duration in days. Zero is preserved in the request.

.PARAMETER notes
Notes about the maintenance

.PARAMETER RequestType
HTTP request type to send to Snipe-IT system. Defaults to Patch. You could use Put if needed.

.PARAMETER assigned_to
Unsupported legacy input, rejected before HTTP. No automatic relationship mapping is possible.

.PARAMETER responsible_party_id
Nullable ID of the User responsible for maintenance, not the asset checkout snapshot.

.PARAMETER checked_out_to_id
Checkout snapshot ID, not the responsible user. Supply with checked_out_to_type, or both null to clear.

.PARAMETER checked_out_to_type
Checkout snapshot entity type: User, Asset or Location. This does not check out the underlying asset.

.PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS

System.Management.Automation.PSCustomObject


.EXAMPLE
Set-SnipeitAssetMaintenance -id 1 -title "Updated maintenance"

#>

function Set-SnipeitAssetMaintenance() {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = "Medium"
    )]
    [OutputType([PSCustomObject])]
    Param(
        [parameter(Mandatory=$true,ValueFromPipelineByPropertyName)]
        [int[]]$id,

        [ValidateRange(1, [int]::MaxValue)]
        [int]$asset_id,

        [Nullable[int]]$supplier_id,

        [string]$asset_maintenance_type,

        [string]$title,

        [datetime]$start_date,

        [Alias('completion_date')]
        [Nullable[datetime]]$expected_completion_date,

        [Nullable[bool]]$is_warranty,

        [Nullable[decimal]]$cost,

        [string]$notes,

        [Nullable[System.Int32]]$assigned_to,

        [Nullable[int]]$checked_out_to_id,

        [AllowNull()]
        [string]$checked_out_to_type,

        [Alias('responsible_party')]
        [Nullable[System.Int32]]$responsible_party_id,

        [ValidateSet("Put","Patch")]
        [string]$RequestType = "Patch",

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [ValidateLength(0, 255)]
        [string]$url,

        [Nullable[datetime]]$completed_at,

        [Nullable[int]]$completed_by,

        [Nullable[int]]$asset_maintenance_time
    )

    begin {
        foreach ($field in @('supplier_id', 'completed_by')) {
            if ($null -ne $PSBoundParameters[$field] -and $PSBoundParameters[$field] -lt 1) {
                throw "$field must be positive or null."
            }
        }
        if ($null -ne $responsible_party_id -and $responsible_party_id -lt 1) { throw 'responsible_party_id must be positive or null.' }
        if ($PSBoundParameters.ContainsKey('assigned_to')) {
            throw 'assigned_to is unsupported and was ignored by the server. Use responsible_party_id only for the responsible User; use Set-SnipeitAssetMaintenance checked_out_to_id/type only to edit the separate checkout snapshot. These relationships are not equivalent.'
        }
        if ($null -ne $start_date -and $null -ne $completed_at -and $completed_at.Date -lt $start_date.Date) {
            throw [System.ArgumentOutOfRangeException]::new('completed_at', 'completed_at cannot be earlier than start_date.')
        }
        $hasSnapshotId = $PSBoundParameters.ContainsKey('checked_out_to_id')
        $hasSnapshotType = $PSBoundParameters.ContainsKey('checked_out_to_type')
        if ($hasSnapshotId -ne $hasSnapshotType) {
            throw 'Supply checked_out_to_id and checked_out_to_type together, or both null to clear.'
        }
        if ($hasSnapshotId) {
            $snapshotType = $PSBoundParameters['checked_out_to_type']
            if ([string]::IsNullOrEmpty($snapshotType)) { $snapshotType = $null }
            if (($null -eq $checked_out_to_id) -ne ($null -eq $snapshotType)) {
                throw 'Supply both checked_out_to_id and checked_out_to_type as values or both null.'
            }
            if ($null -ne $checked_out_to_id -and ($checked_out_to_id -lt 1 -or $snapshotType -notin @('User', 'Asset', 'Location'))) {
                throw 'checked_out_to_id must be positive and checked_out_to_type must be User, Asset or Location.'
            }
        }
        if ($PSBoundParameters.ContainsKey('completed_by')) {
            Write-Warning 'Snipe-IT PATCH /api/v1/maintenances/{id} ignores completed_by server-side.'
        }
        if ($PSBoundParameters.ContainsKey('completed_at') -and $null -eq $completed_at) {
            Write-Warning 'Clearing completed_at on a completed maintenance allows duplicate completion logs on upstream Snipe-IT.'
        }
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        $Values = Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters

        if ($Values['start_date']) {
            $Values['start_date'] = $Values['start_date'].ToString("yyyy-MM-dd")
        }

        if ($null -ne $expected_completion_date) {
            $Values['expected_completion_date'] = $expected_completion_date.ToString('yyyy-MM-dd')
        }
        if ($null -ne $completed_at) {
            $Values['completed_at'] = $completed_at.ToString('yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
        }
        if ($PSBoundParameters.ContainsKey('url')) { $Values['url'] = $url }

        if ($PSBoundParameters.ContainsKey('title')) {
            $Values['name'] = $title
        }
        [void]$Values.Remove('title')
        $Values.Remove('asset_maintenance_type')
        if ($hasSnapshotId -and $null -eq $checked_out_to_id) { $Values['checked_out_to_type'] = $null }
        if ($hasSnapshotId -and $null -ne $checked_out_to_id) {
            $canonicalType = @{ user = 'User'; asset = 'Asset'; location = 'Location' }[$snapshotType]
            $Values['checked_out_to_type'] = "App\Models\$canonicalType"
        }
        $resolvedMaintenanceTypeId = $null
    }

    process {

        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
        foreach($maintenance_id in $id) {
            $Parameters = @{
                Api           = "$script:SnipeitApiPrefix/maintenances/$maintenance_id"
                Method        = $RequestType
                Session = $effectiveSession
                Body          = $Values.Clone()
            }

            if ($PSCmdlet.ShouldProcess("Maintenance ID $maintenance_id", $MyInvocation.MyCommand.Name)) {
                if ($PSBoundParameters.ContainsKey('asset_maintenance_type')) {
                    if ($null -eq $resolvedMaintenanceTypeId) {
                        $resolvedMaintenanceTypeId = Resolve-SnipeitMaintenanceTypeId -Name $asset_maintenance_type -Session $effectiveSession
                    }
                    $Parameters.Body['maintenance_type_id'] = $resolvedMaintenanceTypeId
                }
                $skipPreflight = ($env:SNIPEITPS_SKIP_PREFLIGHT -eq '1')
                if (-not $skipPreflight) {
                    $current = Invoke-SnipeitMethod -Api $Parameters.Api -Method GET -Session $effectiveSession
                    if ($null -eq $current) {
                        Write-Error "Cannot verify maintenance $maintenance_id before update because its pre-flight lookup failed."
                        continue
                    }
                    $assetDeleted = ($current.PSObject.Properties['asset'] -and $null -ne $current.asset -and $current.asset.PSObject.Properties['deleted_at'] -and $null -ne $current.asset.deleted_at)
                    $updateBlocked = ($current.PSObject.Properties['available_actions'] -and $null -ne $current.available_actions -and $current.available_actions.PSObject.Properties['update'] -and $current.available_actions.update -eq $false)
                    if ($assetDeleted -or $updateBlocked) {
                        throw [System.InvalidOperationException]::new("Maintenance $maintenance_id belongs to a soft-deleted asset and cannot be updated.")
                    }
                }
                $result = Invoke-SnipeitMethod @Parameters
                $result
            }
        }
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
