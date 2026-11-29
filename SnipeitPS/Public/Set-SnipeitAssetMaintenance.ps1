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

.PARAMETER Force
Allows clearing completed_at on an already-completed maintenance or reparenting a maintenance across companies.

.PARAMETER SkipPreFlight
Skips pre-flight GET /api/v1/maintenances/{id} checks guarding deleted parent assets, completion date ordering, un-completion, and cross-company reparenting.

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

        [Nullable[int]]$asset_maintenance_time,

        [switch]$Force,

        [switch]$SkipPreFlight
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
        if ($PSBoundParameters.ContainsKey('start_date') -and $null -ne $completed_at -and $completed_at.Date -lt $start_date.Date) {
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
    }

    process {
        foreach($maintenance_id in $id) {
            $Parameters = @{
                Api           = "$script:SnipeitApiPrefix/maintenances/$maintenance_id"
                Method        = $RequestType
                Session       = $Session
                Body          = $Values.Clone()
            }

            if ($PSCmdlet.ShouldProcess("Maintenance ID $maintenance_id", $MyInvocation.MyCommand.Name)) {
                if (-not $SkipPreFlight) {
                    $current = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/maintenances/{id}" -PathParameter @{ id = $maintenance_id } -Method GET -Session $Session -ErrorAction Stop
                    if ($null -ne $current) {
                        $assetObj = if ($current -is [System.Collections.IDictionary]) {
                            if ($current.Contains('asset')) { $current['asset'] } else { $null }
                        } elseif ($null -ne $current.PSObject.Properties['asset']) {
                            $current.asset
                        } else {
                            $null
                        }
                        $deletedAt = if ($null -ne $assetObj) {
                            if ($assetObj -is [System.Collections.IDictionary]) {
                                if ($assetObj.Contains('deleted_at')) { $assetObj['deleted_at'] } else { $null }
                            } elseif ($null -ne $assetObj.PSObject.Properties['deleted_at']) {
                                $assetObj.deleted_at
                            } else {
                                $null
                            }
                        } else {
                            $null
                        }
                        if ($null -ne $deletedAt) {
                            throw [System.InvalidOperationException]::new("Maintenance ID $maintenance_id belongs to a soft-deleted asset and cannot be updated. Use -SkipPreFlight to bypass.")
                        }

                        $existingCompleted = if ($current -is [System.Collections.IDictionary]) {
                            if ($current.Contains('completed_at')) { $current['completed_at'] } else { $null }
                        } elseif ($null -ne $current.PSObject.Properties['completed_at']) {
                            $current.completed_at
                        } else {
                            $null
                        }
                        if ($PSBoundParameters.ContainsKey('completed_at') -and $null -eq $completed_at -and $null -ne $existingCompleted -and -not $Force) {
                            throw [System.InvalidOperationException]::new("Maintenance ID $maintenance_id is already completed. Clearing completed_at reopens it without reversing completion history; pass -Force to override or -SkipPreFlight to bypass.")
                        }

                        if ($null -ne $completed_at -and -not $PSBoundParameters.ContainsKey('start_date')) {
                            $rawStart = if ($current -is [System.Collections.IDictionary]) {
                                if ($current.Contains('start_date')) { $current['start_date'] } else { $null }
                            } elseif ($null -ne $current.PSObject.Properties['start_date']) {
                                $current.start_date
                            } else {
                                $null
                            }
                            if ($null -ne $rawStart) {
                                $dateText = if ($rawStart -is [System.Collections.IDictionary] -and $rawStart.Contains('date')) {
                                    [string]$rawStart['date']
                                } elseif ($null -ne $rawStart.PSObject.Properties['date']) {
                                    [string]$rawStart.date
                                } else {
                                    [string]$rawStart
                                }
                                $parsedStart = [datetime]::MinValue
                                if (-not [string]::IsNullOrWhiteSpace($dateText) -and [datetime]::TryParse($dateText, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$parsedStart)) {
                                    if ($completed_at.Date -lt $parsedStart.Date) {
                                        throw [System.ArgumentOutOfRangeException]::new('completed_at', "completed_at cannot be earlier than existing start_date ($($parsedStart.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture))).")
                                    }
                                }
                            }
                        }

                        if ($PSBoundParameters.ContainsKey('asset_id')) {
                            $existingAssetId = if ($null -ne $assetObj) {
                                if ($assetObj -is [System.Collections.IDictionary] -and $assetObj.Contains('id')) { $assetObj['id'] }
                                elseif ($null -ne $assetObj.PSObject.Properties['id']) { $assetObj.id }
                                else { $null }
                            } else {
                                $null
                            }
                            $parsedExistingAssetId = 0
                            if ($null -ne $existingAssetId -and [int]::TryParse([string]$existingAssetId, [ref]$parsedExistingAssetId) -and $parsedExistingAssetId -ne $asset_id) {
                                $currentCompanyObj = if ($current -is [System.Collections.IDictionary] -and $current.Contains('company')) { $current['company'] }
                                elseif ($null -ne $current.PSObject.Properties['company']) { $current.company }
                                else { $null }
                                $currentCompanyId = if ($null -ne $currentCompanyObj) {
                                    if ($currentCompanyObj -is [System.Collections.IDictionary] -and $currentCompanyObj.Contains('id')) { $currentCompanyObj['id'] }
                                    elseif ($null -ne $currentCompanyObj.PSObject.Properties['id']) { $currentCompanyObj.id }
                                    else { $null }
                                } else {
                                    $null
                                }
                                $targetAsset = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/hardware/{id}" -PathParameter @{ id = $asset_id } -Method GET -Session $Session -ErrorAction Stop
                                $targetCompanyObj = if ($null -ne $targetAsset) {
                                    if ($targetAsset -is [System.Collections.IDictionary] -and $targetAsset.Contains('company')) { $targetAsset['company'] }
                                    elseif ($null -ne $targetAsset.PSObject.Properties['company']) { $targetAsset.company }
                                    else { $null }
                                } else {
                                    $null
                                }
                                $targetCompanyId = if ($null -ne $targetCompanyObj) {
                                    if ($targetCompanyObj -is [System.Collections.IDictionary] -and $targetCompanyObj.Contains('id')) { $targetCompanyObj['id'] }
                                    elseif ($null -ne $targetCompanyObj.PSObject.Properties['id']) { $targetCompanyObj.id }
                                    else { $null }
                                } else {
                                    $null
                                }
                                if ([string]$currentCompanyId -ne [string]$targetCompanyId) {
                                    if ($Force) {
                                        Write-Warning "Reparenting maintenance ID $maintenance_id across companies leaves calendar_events on the old company on unpatched servers."
                                    } else {
                                        throw [System.InvalidOperationException]::new("Reparenting maintenance ID $maintenance_id from company '$currentCompanyId' to asset ID $asset_id in company '$targetCompanyId' leaves calendar_events on the old company on unpatched servers. Pass -Force to override or -SkipPreFlight to bypass.")
                                    }
                                }
                            }
                        }
                    }
                }
                if ($PSBoundParameters.ContainsKey('completed_by') -and $null -ne $completed_by) {
                    Write-Warning 'Unpatched Snipe-IT servers ignore completed_by on PATCH /maintenances/{id}.'
                }
                if ($PSBoundParameters.ContainsKey('completed_at') -and $null -eq $completed_at) {
                    Write-Warning 'Clearing completed_at to null may reopen a completed maintenance without reversing completion history on unpatched servers.'
                }
                if ($PSBoundParameters.ContainsKey('asset_maintenance_type')) {
                    $Parameters.Body['maintenance_type_id'] = Resolve-SnipeitMaintenanceTypeId -Name $asset_maintenance_type -Session $Session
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
