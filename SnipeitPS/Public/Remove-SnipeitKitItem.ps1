<#
.SYNOPSIS
Detaches an item from a predefined kit in Snipe-IT.

.DESCRIPTION
Detaches an associated item (license, model, accessory, or consumable) from a predefined kit
in Snipe-IT. This only detaches the association; it does not delete the underlying item itself.

.PARAMETER kit_id
The ID of the parent predefined kit.

.PARAMETER ItemType
The type of item to detach. Allowed values: License, Model, Accessory, Consumable.

.PARAMETER child_id
The ID of the attached item to detach from the kit.

.PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS
System.Management.Automation.PSCustomObject

.EXAMPLE
Remove-SnipeitKitItem -kit_id 5 -ItemType Model -child_id 12

.NOTES
On unpatched Snipe-IT servers, soft-deleted kit items return HTTP 404 when detaching.
Models, accessories, and consumables require restoring temporarily before detaching and deleting again;
soft-deleted licenses have no REST restore route.
#>
function Remove-SnipeitKitItem {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $true, Position = 0, ValueFromPipelineByPropertyName = $true)]
        [int]$kit_id,

        [Parameter(Mandatory = $true, Position = 1)]
        [ValidateSet('License', 'Model', 'Accessory', 'Consumable')]
        [string]$ItemType,

        [Parameter(Mandatory = $true, Position = 2)]
        [Alias('item_id', 'id')]
        [int]$child_id,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
    }

    process {
        if ($PSCmdlet.ShouldProcess("Detach $ItemType ID $child_id from kit ID $kit_id", "Detach kit item")) {
            $segmentMap = @{
                'License'    = 'licenses'
                'Model'      = 'models'
                'Accessory'  = 'accessories'
                'Consumable' = 'consumables'
            }
            $segment = $segmentMap[$ItemType]

            $params = @{
                Route   = "/api/v1/kits/$kit_id/$segment/$child_id"
                Method  = 'DELETE'
                Session = $Session
            }

            $removeErrors = @()
            $caughtError = $null
            $result = $null
            try {
                $result = Invoke-SnipeitMethod @params -ErrorVariable removeErrors
            }
            catch {
                $caughtError = $_
            }
            $inspectList = [System.Collections.Generic.List[object]]::new()
            if ($null -ne $caughtError) { $inspectList.Add($caughtError) }
            foreach ($errItem in $removeErrors) {
                if ($null -ne $errItem) { $inspectList.Add($errItem) }
            }
            $warned404 = $false
            foreach ($errObj in $inspectList) {
                $errRecord = if ($errObj.Exception -is [System.Management.Automation.ActionPreferenceStopException]) {
                    $errObj.Exception.ErrorRecord
                }
                else {
                    $errObj
                }
                $errMsg = [string]$errRecord.Exception.Message
                $targetObj = $errRecord.TargetObject
                $targetStatusCode = $null
                if ($targetObj -is [System.Collections.IDictionary] -and $targetObj.Contains('StatusCode')) {
                    $targetStatusCode = $targetObj['StatusCode']
                }
                elseif ($null -ne $targetObj -and $null -ne $targetObj.PSObject.Properties['StatusCode']) {
                    $targetStatusCode = $targetObj.StatusCode
                }
                $is404 = ($targetStatusCode -eq 404) -or ($errMsg -match '(?i)\b404\b|does not exist|not found')
                if ($is404 -and -not $warned404) {
                    $restoreHint = if ($ItemType -eq 'License') {
                        'Soft-deleted licenses have no REST restore route on unpatched servers; restore or detach via the web UI or database maintenance.'
                    }
                    else {
                        "If $ItemType ID $child_id is soft-deleted, unpatched servers return HTTP 404 on detach; restore it temporarily, detach it from kit ID $kit_id, then delete it again."
                    }
                    Write-Warning "Failed to detach $ItemType ID $child_id from kit ID $kit_id (404/not found). $restoreHint"
                    $warned404 = $true
                }
            }
            if ($null -ne $caughtError) {
                throw $caughtError
            }
            if ($null -ne $result) {
                $result
            }
        }
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
