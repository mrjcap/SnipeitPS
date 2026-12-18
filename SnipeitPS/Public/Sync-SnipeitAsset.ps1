<#
.SYNOPSIS
Synchronizes an asset with Snipe-IT based on desired state.

.DESCRIPTION
Checks remote state by asset tag.
If Ensure = 'Present' and the asset is missing, creates it.
If the asset exists, compares fields and updates only if properties drifted.
If Ensure = 'Absent' and the asset exists, deletes it.

.PARAMETER asset_tag
Asset tag to match.

.PARAMETER serial
Serial number.

.PARAMETER name
Asset display name.

.PARAMETER model_id
Model ID.

.PARAMETER status_id
Status ID.

.PARAMETER company_id
Company ID.

.PARAMETER location_id
Location ID.

.PARAMETER notes
Notes.

.PARAMETER customfields
Hashtable of custom field values.

.PARAMETER Ensure
Desired state: 'Present' (default) or 'Absent'.

.PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS
System.Management.Automation.PSCustomObject
When Ensure is 'Present', outputs the created, updated, or verified asset object. When Ensure is 'Absent', returns nothing.

.EXAMPLE
Sync-SnipeitAsset -asset_tag "SRV-001" -name "Core Router" -model_id 12 -status_id 1 -Ensure Present
#>
function Sync-SnipeitAsset {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = "High")]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $true, ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true)]
        [string]$asset_tag,

        [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true)]
        [string]$serial,

        [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true)]
        [string]$name,

        [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true)]
        [ArgumentCompleter([SnipeitModelCompleter])]
        [int]$model_id,

        [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true)]
        [ArgumentCompleter([SnipeitStatusCompleter])]
        [int]$status_id,

        [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true)]
        [ArgumentCompleter([SnipeitCompanyCompleter])]
        [int]$company_id,

        [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true)]
        [ArgumentCompleter([SnipeitLocationCompleter])]
        [int]$location_id,

        [Parameter(Mandatory = $false, ValueFromPipelineByPropertyName = $true)]
        [string]$notes,

        [Parameter(Mandatory = $false)]
        [hashtable]$customfields,

        [ValidateSet("Present", "Absent")]
        [string]$Ensure = "Present",

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session
    )

    begin {
        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
        $sessionArgs = if ($null -ne $effectiveSession) { @{ Session = $effectiveSession } } else { @{} }
    }

    process {
        if ($VerbosePreference -ne 'SilentlyContinue') {
            Write-Verbose "[$($MyInvocation.MyCommand.Name)] Reconciling state for AssetTag '$asset_tag' (Ensure: $Ensure)"
        }

        $existing = $null
        try {
            $existing = Get-SnipeitAsset -asset_tag $asset_tag @sessionArgs -ErrorAction Stop
        }
        catch {
            if ($_.FullyQualifiedErrorId -like 'SnipeitApiError*' -and $_.Exception.Message -match '(?i)^\s*asset\s+(?:does not exist|not found)\.?\s*$') {
                $existing = $null
            }
            else {
                throw
            }
        }

        if ($Ensure -eq 'Absent') {
            if ($null -ne $existing -and $existing.id) {
                if ($PSCmdlet.ShouldProcess("Asset '$asset_tag' (ID: $($existing.id))", "Remove Asset (Ensure: Absent)")) {
                    if ($existing.PSObject.Properties['assigned_to'] -and $null -ne $existing.assigned_to) {
                        if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                            $existingHasComponents = $false
                            if ($existing -is [System.Collections.IDictionary]) {
                                $hasExistingKey = if ($null -ne $existing.PSObject.Methods['ContainsKey']) { $existing.ContainsKey('components') } else { $existing.Contains('components') }
                                $existingHasComponents = $hasExistingKey -and $null -ne $existing['components']
                            }
                            elseif ($null -ne $existing.PSObject.Properties['components'] -and $null -ne $existing.components) {
                                $existingHasComponents = $true
                            }
                            $componentCheck = if ($existingHasComponents) {
                                $existing
                            }
                            else {
                                Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/hardware/{id}" -PathParameter @{ id = $existing.id } -Method GET -GetParameters @{ components = 'true' } @sessionArgs -ErrorAction Stop
                            }
                            if ($null -eq $componentCheck) {
                                throw [System.InvalidOperationException]::new("Cannot verify installed components for asset $($existing.id) before check-in and deletion.")
                            }
                            $checkHasComponents = $false
                            $componentsValue = $null
                            if ($componentCheck -is [System.Collections.IDictionary]) {
                                $hasCheckKey = if ($null -ne $componentCheck.PSObject.Methods['ContainsKey']) { $componentCheck.ContainsKey('components') } else { $componentCheck.Contains('components') }
                                if ($hasCheckKey -and $null -ne $componentCheck['components']) {
                                    $checkHasComponents = $true
                                    $componentsValue = $componentCheck['components']
                                }
                            }
                            elseif ($null -ne $componentCheck.PSObject.Properties['components'] -and $null -ne $componentCheck.components) {
                                $checkHasComponents = $true
                                $componentsValue = $componentCheck.components
                            }
                            if (-not $checkHasComponents) {
                                throw [System.InvalidOperationException]::new("Cannot verify installed components for asset $($existing.id) before check-in and deletion because the pre-flight response omitted 'components'. Set SNIPEITPS_SKIP_PREFLIGHT=1 to override.")
                            }
                            if (@($componentsValue).Count -gt 0) {
                                throw [System.InvalidOperationException]::new("Asset $($existing.id) has $(@($componentsValue).Count) installed component assignment(s); aborting check-in and deletion to avoid mutating ownership before a blocked delete.")
                            }
                        }
                        Reset-SnipeitAssetOwner -id $existing.id -Confirm:$false @sessionArgs -ErrorAction Stop | Out-Null
                    }
                    Remove-SnipeitAsset -id $existing.id -Confirm:$false @sessionArgs
                }
            }
            else {
                Write-Verbose "[$($MyInvocation.MyCommand.Name)] Asset '$asset_tag' is already absent."
            }
            return
        }

        if ($null -eq $existing -or -not $existing.id) {
            $createArgs = @{
                asset_tag = $asset_tag
            }
            if ($PSBoundParameters.ContainsKey('name')) { $createArgs['name'] = $name }
            if ($PSBoundParameters.ContainsKey('serial')) { $createArgs['serial'] = $serial }
            if ($PSBoundParameters.ContainsKey('model_id')) { $createArgs['model_id'] = $model_id }
            if ($PSBoundParameters.ContainsKey('status_id')) { $createArgs['status_id'] = $status_id }
            if ($PSBoundParameters.ContainsKey('company_id')) { $createArgs['company_id'] = $company_id }
            if ($PSBoundParameters.ContainsKey('location_id')) { $createArgs['rtd_location_id'] = $location_id }
            if ($PSBoundParameters.ContainsKey('notes')) { $createArgs['notes'] = $notes }
            if ($PSBoundParameters.ContainsKey('customfields')) { $createArgs['customfields'] = $customfields }

            if ($PSCmdlet.ShouldProcess("Asset '$asset_tag'", "Create New Asset (Ensure: Present)")) {
                New-SnipeitAsset @createArgs -Confirm:$false @sessionArgs
            }
        }
        else {
            $driftDetected = $false
            $updatePayload = @{
                id = $existing.id
            }

            if ($PSBoundParameters.ContainsKey('name') -and $existing.name -cne $name) {
                $updatePayload['name'] = $name
                $driftDetected = $true
            }
            if ($PSBoundParameters.ContainsKey('serial') -and $existing.serial -cne $serial) {
                $updatePayload['serial'] = $serial
                $driftDetected = $true
            }
            if ($PSBoundParameters.ContainsKey('model_id') -and ($null -eq $existing.model -or $existing.model.id -ne $model_id)) {
                $updatePayload['model_id'] = $model_id
                $driftDetected = $true
            }
            if ($PSBoundParameters.ContainsKey('status_id') -and ($null -eq $existing.status_label -or $existing.status_label.id -ne $status_id)) {
                $updatePayload['status_id'] = $status_id
                $driftDetected = $true
            }
            if ($PSBoundParameters.ContainsKey('company_id') -and ($null -eq $existing.company -or $existing.company.id -ne $company_id)) {
                $updatePayload['company_id'] = $company_id
                $driftDetected = $true
            }
            $existingLocId = if ($null -ne $existing.rtd_location -and $null -ne $existing.rtd_location.id) {
                $existing.rtd_location.id
            }
            elseif ($null -ne $existing.rtd_location_id) {
                $existing.rtd_location_id
            }
            elseif ($null -ne $existing.location -and $null -ne $existing.location.id) {
                $existing.location.id
            }
            else { $null }

            if ($PSBoundParameters.ContainsKey('location_id') -and $existingLocId -ne $location_id) {
                $updatePayload['rtd_location_id'] = $location_id
                $driftDetected = $true
            }
            if ($PSBoundParameters.ContainsKey('notes') -and $existing.notes -cne $notes) {
                $updatePayload['notes'] = $notes
                $driftDetected = $true
            }
            if ($PSBoundParameters.ContainsKey('customfields') -and $customfields) {
                $cfDrift = $false
                $existingCF = $existing.custom_fields
                $fastRuntimeCf = if ($script:SnipeitAcceleratorEnabled) { $script:SnipeitFastRuntimeType } else { $null }
                if ($null -eq $fastRuntimeCf -and $script:SnipeitAcceleratorEnabled -and -not $script:SnipeitFastRuntimeFailed) {
                    $fastRuntimeCf = Get-SnipeitFastRuntime -ItemCount $customfields.Count
                }
                if ($null -ne $fastRuntimeCf) {
                    $cfDrift = $fastRuntimeCf::HasCustomFieldDrift($existingCF, $customfields)
                }
                else {
                    $existingCfIsDict = $existingCF -is [System.Collections.IDictionary]
                    $existingCfHasContainsKey = $existingCfIsDict -and ($null -ne $existingCF.PSObject.Methods['ContainsKey'])
                    $cfByField = $null
                    foreach ($pair in $customfields.GetEnumerator()) {
                        $key = if ($null -ne $pair.Key) { $pair.Key } else { $pair.Name }
                        $val = $pair.Value

                        $cfProp = if ($existingCfIsDict) {
                            $hasDirectKey = if ($existingCfHasContainsKey) { $existingCF.ContainsKey($key) } else { $existingCF.Contains($key) }
                            if ($hasDirectKey) { $existingCF[$key] } else { $null }
                        }
                        elseif ($null -ne $existingCF -and $null -ne $existingCF.PSObject) {
                            $p = $existingCF.PSObject.Properties[$key]
                            if ($null -ne $p) { $p.Value } else { $null }
                        }
                        else { $null }

                        if ($null -eq $cfProp -and $null -ne $existingCF) {
                            if ($null -eq $cfByField) {
                                $cfByField = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
                                if ($existingCfIsDict) {
                                    foreach ($candidate in $existingCF.Values) {
                                        if ($null -eq $candidate) { continue }
                                        $candidateField = if ($candidate -is [System.Collections.IDictionary]) {
                                            $hasFieldKey = if ($null -ne $candidate.PSObject.Methods['ContainsKey']) { $candidate.ContainsKey('field') } else { $candidate.Contains('field') }
                                            if ($hasFieldKey) { $candidate['field'] } else { $null }
                                        }
                                        elseif ($null -ne $candidate.PSObject -and $null -ne $candidate.PSObject.Properties['field']) {
                                            $candidate.PSObject.Properties['field'].Value
                                        }
                                        else { $null }
                                        if ($null -ne $candidateField) {
                                            $cfFieldKey = [string]$candidateField
                                            if (-not $cfByField.ContainsKey($cfFieldKey)) {
                                                $cfByField[$cfFieldKey] = $candidate
                                            }
                                        }
                                    }
                                }
                                elseif ($null -ne $existingCF.PSObject) {
                                    foreach ($cfMetaProp in $existingCF.PSObject.Properties) {
                                        $candidate = $cfMetaProp.Value
                                        if ($null -eq $candidate) { continue }
                                        $candidateField = if ($candidate -is [System.Collections.IDictionary]) {
                                            $hasFieldKey = if ($null -ne $candidate.PSObject.Methods['ContainsKey']) { $candidate.ContainsKey('field') } else { $candidate.Contains('field') }
                                            if ($hasFieldKey) { $candidate['field'] } else { $null }
                                        }
                                        elseif ($null -ne $candidate.PSObject -and $null -ne $candidate.PSObject.Properties['field']) {
                                            $candidate.PSObject.Properties['field'].Value
                                        }
                                        else { $null }
                                        if ($null -ne $candidateField) {
                                            $cfFieldKey = [string]$candidateField
                                            if (-not $cfByField.ContainsKey($cfFieldKey)) {
                                                $cfByField[$cfFieldKey] = $candidate
                                            }
                                        }
                                    }
                                }
                            }

                            $matchedCandidate = $null
                            if ($cfByField.TryGetValue([string]$key, [ref]$matchedCandidate)) {
                                $cfProp = $matchedCandidate
                            }
                        }

                        $currentVal = if ($null -ne $cfProp) {
                            if ($cfProp -is [System.Collections.IDictionary]) {
                                $hasValueKey = if ($null -ne $cfProp.PSObject.Methods['ContainsKey']) { $cfProp.ContainsKey('value') } else { $cfProp.Contains('value') }
                                if ($hasValueKey) { $cfProp['value'] } else { $cfProp }
                            }
                            elseif ($null -ne $cfProp.PSObject -and $null -ne $cfProp.PSObject.Properties['value']) {
                                $cfProp.PSObject.Properties['value'].Value
                            }
                            else {
                                $cfProp
                            }
                        }
                        else { $null }

                        if ("$currentVal" -cne "$val") {
                            $cfDrift = $true
                            break
                        }
                    }
                }
                if ($cfDrift) {
                    $updatePayload['customfields'] = $customfields
                    $driftDetected = $true
                }
            }

            if ($driftDetected) {
                if ($PSCmdlet.ShouldProcess("Asset '$asset_tag' (ID: $($existing.id))", "Update Drifted Properties")) {
                    Set-SnipeitAsset @updatePayload -Confirm:$false @sessionArgs
                }
            }
            else {
                if ($VerbosePreference -ne 'SilentlyContinue') {
                    Write-Verbose "[$($MyInvocation.MyCommand.Name)] Asset '$asset_tag' matches desired state; no action taken (Idempotent)."
                }
                $existing
            }
        }
    }
}
