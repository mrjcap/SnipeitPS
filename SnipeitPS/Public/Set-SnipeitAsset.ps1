<#
    .SYNOPSIS
    Update a specific Asset in the Snipe-IT asset system

    .DESCRIPTION
    Update a specific Asset in the Snipe-IT asset system

    .PARAMETER id
    ID of the Asset or array of IDs

    .PARAMETER asset_tag
    New tag for asset.

    .PARAMETER Name
    Asset name

    .PARAMETER Status_id
    Status ID of the asset, this can be obtained using Get-SnipeitStatus

    .PARAMETER Model_id
    Model ID of the asset, this can be obtained using Get-SnipeitModel

    .PARAMETER last_checkout
    Date the asset was last checked out

    .PARAMETER assigned_to
    Unsupported by the update endpoint. Use Set-SnipeitAssetOwner or Reset-SnipeitAssetOwner instead.

    .PARAMETER company_id
    The ID of an associated company ID

    .PARAMETER serial
    Serial number of the asset

    .PARAMETER order_number
    Order number for the asset

    .PARAMETER warranty_months
    Number of months for the asset warranty

    .PARAMETER purchase_cost
    Purchase cost of the asset, without a currency symbol

    .PARAMETER purchase_date
    Date of asset purchase

    .PARAMETER supplier_id
    Supplier ID of the Asset

    .PARAMETER requestable
    Whether or not the asset can be requested by users with the permission to request assets

    .PARAMETER archived
    Unsupported by the update endpoint. Use status_id to select an archived or non-archived status label.

    .PARAMETER rtd_location_id
    The ID that corresponds to the location where the asset is usually located when not checked out

    .PARAMETER notes
    Notes about asset

    .PARAMETER image
    Image file name and path for item

    .PARAMETER image_delete
    Remove current image

    .PARAMETER RequestType
    HTTP request type to send to Snipe-IT system. Defaults to Patch. You could use Put if needed.

    .PARAMETER url
    Deprecated parameter, please use Connect-SnipeitPS or -Session instead. Absolute HTTPS base URL for a
    request-local override without mutating the shared module session. Targeting a different host or base path
    than the connected session also requires -apiKey. Cannot be combined with -Session.

    .PARAMETER apiKey
    Deprecated parameter, please use Connect-SnipeitPS or -Session instead. Non-empty API key for a
    request-local override without mutating the shared module session. Cannot be combined with -Session.

    .PARAMETER location_id
    Current location ID of the asset. Pass $null to clear it when server policy permits.

    .PARAMETER byod
    Whether the asset is personally owned.

    .PARAMETER eol_explicit
    Whether asset_eol_date overrides the model's end-of-life calculation.

    .PARAMETER asset_eol_date
    Explicit end-of-life date, sent as yyyy-MM-dd. Pass $null to clear it.

    .PARAMETER expected_checkin
    Expected return date, sent as yyyy-MM-dd. Pass $null to clear it.

    .PARAMETER next_audit_date
    Next scheduled audit date, sent as yyyy-MM-dd. Pass $null to clear it.

    .PARAMETER last_audit_date
    Last audit timestamp. The server normalizes it to midnight on that date. Pass $null to clear it.

    .PARAMETER last_checkin
    Last checkin timestamp, sent as yyyy-MM-dd HH:mm:ss. Pass $null to clear it.

    .PARAMETER assigned_user
    User ID to check out the asset to as part of the update. Specify only one assignment target.

    .PARAMETER assigned_asset
    Asset ID to check out the asset to as part of the update. Specify only one assignment target.

    .PARAMETER assigned_location
    Location ID to check out the asset to as part of the update. Specify only one assignment target.
    Null targets do not check assets in; use Reset-SnipeitAssetOwner for checkin.

    .PARAMETER Session
    Optional custom SnipeitSession instance.

    .PARAMETER customfields
    Hashtable of custom fields and extra fields that need passing through to Snipe-IT

    .EXAMPLE
    Set-SnipeitAsset -id 1 -status_id 1 -model_id 1 -name "Machine1"

    .EXAMPLE
    Set-SnipeitAsset -id 1 -name "Machine1" -customfields @{ "_snipeit_os_5" = "Windows 10 Pro" ; "_snipeit_os_version" = "1909" }

    .EXAMPLE
    Get-SnipeitAsset -serial 12345678 | Set-SnipeitAsset -notes 'Just updated'
#>

function Set-SnipeitAsset() {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = "Medium"
    )]

    Param(
        [parameter(mandatory = $true,ValueFromPipelineByPropertyName)]
        [ValidateNotNullOrEmpty()]
        [int[]]$id,

        [parameter(Mandatory=$false)]
        [string]
        $asset_tag,

        [string]$name,

        [ValidateRange(1, [int]::MaxValue)]
        [int]$status_id,

        [ValidateRange(1, [int]::MaxValue)]
        [int]$model_id,

        [Nullable[datetime]]$last_checkout,

        [Nullable[System.Int32]]$assigned_to,

        [Nullable[System.Int32]]$company_id,

        [string]$serial,

        [string]$order_number,

        [Nullable[System.Int32]]$warranty_months,

        [string]$purchase_cost,

        [Nullable[datetime]]$purchase_date,

        [parameter(mandatory = $false)]
        [Nullable[int]]$supplier_id,

        [Nullable[bool]]$requestable,

        [Nullable[bool]]$archived,

        [Nullable[System.Int32]]$rtd_location_id,

        [string]$notes,

        [ValidateSet("Put","Patch")]
        [string]$RequestType = "Patch",

        [ValidateScript({Test-Path $_})]
        [string]$image,

        [switch]$image_delete=$false,

        [parameter(mandatory = $false)]
        [string]$url,

        [parameter(mandatory = $false)]
        [string]$apiKey,

        [Alias('CustomValues')]
        [hashtable] $customfields,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [Nullable[int]]$location_id,

        [Nullable[bool]]$byod,

        [Nullable[bool]]$eol_explicit,

        [Nullable[datetime]]$asset_eol_date,

        [Nullable[datetime]]$expected_checkin,

        [Nullable[datetime]]$next_audit_date,

        [Nullable[datetime]]$last_audit_date,

        [Nullable[datetime]]$last_checkin,

        [Nullable[int]]$assigned_user,

        [Nullable[int]]$assigned_asset,

        [Nullable[int]]$assigned_location
    )
    begin{
        $assignmentTargets = @('assigned_user', 'assigned_asset', 'assigned_location')
        $suppliedTargets = @($assignmentTargets | Where-Object { $null -ne $PSBoundParameters[$_] })
        if ($suppliedTargets.Count -gt 1) {
            throw [System.ArgumentException]::new('Specify only one asset assignment target.')
        }
        foreach ($field in $suppliedTargets) {
            if ($PSBoundParameters[$field] -lt 1) {
                throw [System.ArgumentOutOfRangeException]::new($field, 'Use a positive ID or null.')
            }
        }
        if ($PSBoundParameters.ContainsKey('assigned_to')) {
            throw [System.NotSupportedException]::new('The update endpoint ignores assigned_to. Use Set-SnipeitAssetOwner or Reset-SnipeitAssetOwner to change assignment.')
        }
        if ($PSBoundParameters.ContainsKey('archived')) {
            throw [System.NotSupportedException]::new('The update endpoint ignores archived. Use status_id to select an archived or non-archived status label.')
        }
        if ($null -ne $supplier_id -and $supplier_id -lt 1) {
            throw [System.ArgumentOutOfRangeException]::new('supplier_id', 'Use a positive ID or null to clear the supplier.')
        }
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        Test-SnipeitAlias -invocationName $MyInvocation.InvocationName -commandName $MyInvocation.MyCommand.Name

        $hasLegacyApiKey = $PSBoundParameters.ContainsKey('apiKey')
        $hasLegacyUrl = $PSBoundParameters.ContainsKey('url')
        if ($hasLegacyApiKey) {
            Write-Warning "-apiKey parameter is deprecated, please use Connect-SnipeitPS instead."
        }
        if ($hasLegacyUrl) {
            Write-Warning "-url parameter is deprecated, please use Connect-SnipeitPS instead."
        }

        $effectiveSession = $Session
        if ($hasLegacyApiKey -or $hasLegacyUrl) {
            $resolveParams = @{}
            if ($hasLegacyUrl) { $resolveParams['Url'] = $url }
            if ($hasLegacyApiKey) { $resolveParams['ApiKey'] = $apiKey }
            if ($null -ne $Session) { $resolveParams['Session'] = $Session }
            $effectiveSession = Resolve-SnipeitLegacySession @resolveParams
        }

    }

    process {
        $Values = Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters

        if ($Values['purchase_date']) {
            $Values['purchase_date'] = $Values['purchase_date'].ToString("yyyy-MM-dd")
        }

        if ($Values['last_checkout']) {
            $Values['last_checkout'] = $Values['last_checkout'].ToString('yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture)
        }

        foreach ($field in @('asset_eol_date', 'expected_checkin', 'next_audit_date')) {
            if ($Values[$field]) {
                $Values[$field] = $Values[$field].ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
            }
        }
        foreach ($field in @('last_audit_date', 'last_checkin')) {
            if ($Values[$field]) {
                $Values[$field] = $Values[$field].ToString('yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture)
            }
        }

        if ($customfields) {
            foreach ($entry in $customfields.GetEnumerator()) {
                $Values[$entry.Key] = $entry.Value
            }
        }

        $parsedAssignedAssetId = 0
        if ($Values.ContainsKey('assigned_asset') -and $null -ne $Values['assigned_asset']) {
            $rawAssignedAsset = $Values['assigned_asset']
            $assignedAssetValid = $false
            if ($rawAssignedAsset -isnot [bool]) {
                $assignedText = [System.Convert]::ToString($rawAssignedAsset, [System.Globalization.CultureInfo]::InvariantCulture)
                $parsedAssignedDecimal = [decimal]0
                $assignedNumStyles = [System.Globalization.NumberStyles]::Integer -bor [System.Globalization.NumberStyles]::AllowDecimalPoint
                if ([decimal]::TryParse($assignedText, $assignedNumStyles, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsedAssignedDecimal) -and
                    [decimal]::Truncate($parsedAssignedDecimal) -eq $parsedAssignedDecimal -and
                    $parsedAssignedDecimal -ge 1 -and $parsedAssignedDecimal -le [int]::MaxValue) {
                    $parsedAssignedAssetId = [int]$parsedAssignedDecimal
                    $assignedAssetValid = $true
                }
            }
            if (-not $assignedAssetValid) {
                throw [System.ArgumentException]::new("assigned_asset must be a positive whole integer ID; received '$rawAssignedAsset'.", 'assigned_asset')
            }
            $Values['assigned_asset'] = $parsedAssignedAssetId
        }

        $effectiveStatusId = $Values['status_id']
        $parsedStatusId = 0
        if ($null -ne $effectiveStatusId -and $effectiveStatusId -isnot [bool]) {
            $statusText = [System.Convert]::ToString($effectiveStatusId, [System.Globalization.CultureInfo]::InvariantCulture)
            $parsedStatusDecimal = [decimal]0
            $numStyles = [System.Globalization.NumberStyles]::Integer -bor [System.Globalization.NumberStyles]::AllowDecimalPoint
            if ([decimal]::TryParse($statusText, $numStyles, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsedStatusDecimal) -and
                [decimal]::Truncate($parsedStatusDecimal) -eq $parsedStatusDecimal -and
                $parsedStatusDecimal -ge 1 -and $parsedStatusDecimal -le [int]::MaxValue) {
                $parsedStatusId = [int]$parsedStatusDecimal
            }
        }

        if ($id.Count -gt 1) {
            if ($RequestType -eq 'Put') {
                Write-Warning "Set-SnipeitAsset bulk endpoint only supports PATCH. Overriding -RequestType Put to PATCH for bulk update."
            }
            if ($image) {
                throw "Bulk asset update with -image is not supported. Update assets individually when attaching images."
            }
            $bulkValues = $Values.Clone()
            $bulkValues['ids'] = $id
            $Parameters = @{
                Api     = "$script:SnipeitApiPrefix/hardware/bulk"
                Method  = 'Patch'
                Body    = $bulkValues
                Session = $effectiveSession
            }

            if ($PSCmdlet.ShouldProcess("Asset IDs $($id -join ', ')", $MyInvocation.MyCommand.Name)) {
                if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                    if ($parsedAssignedAssetId -gt 0) {
                        Assert-SnipeitAssetNoCycle -SourceAssetIds $id -TargetAssetId $parsedAssignedAssetId -Session $effectiveSession
                    }
                    if ($parsedStatusId -gt 0) {
                        Assert-SnipeitAssetUnassignedForStatus -StatusId $parsedStatusId -AssetIds $id -Session $effectiveSession
                    }
                }
                Invoke-SnipeitMethod @Parameters
            }
        } else {
            foreach($asset_id in $id) {
                $Parameters = @{
                    Api     = "$script:SnipeitApiPrefix/hardware/$asset_id"
                    Method  = $RequestType
                    Body    = $Values.Clone()
                    Session = $effectiveSession
                }

                if ($PSCmdlet.ShouldProcess("Asset ID $asset_id", $MyInvocation.MyCommand.Name)) {
                    if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                        if ($parsedAssignedAssetId -gt 0) {
                            Assert-SnipeitAssetNoCycle -SourceAssetIds @($asset_id) -TargetAssetId $parsedAssignedAssetId -Session $effectiveSession
                        }
                        if ($parsedStatusId -gt 0) {
                            Assert-SnipeitAssetUnassignedForStatus -StatusId $parsedStatusId -AssetIds @($asset_id) -Session $effectiveSession
                        }
                    }
                    Invoke-SnipeitMethod @Parameters
                }
            }
        }
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
