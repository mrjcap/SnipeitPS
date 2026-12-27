<#
.SYNOPSIS
Add a new Asset to Snipe-IT asset system

.DESCRIPTION
Add a new Asset to Snipe-IT asset system


.PARAMETER status_id
Required Status ID of the asset, this can be obtained using Get-SnipeitStatus

.PARAMETER model_id
Required Model ID of the asset, this can be obtained using Get-SnipeitModel

.PARAMETER name
Optional Name of the Asset

.PARAMETER asset_tag
Asset Tag for the Asset, not required when Snipe-IT asset_tag autogeneration is on.

.PARAMETER serial
Optional Serial number of the Asset

.PARAMETER company_id
Optional Company ID

.PARAMETER order_number
Optional Order number

.PARAMETER notes
Optional Notes

.PARAMETER warranty_months
Optional Warranty length of the Asset in months

.PARAMETER purchase_cost
Optional Purchase cost of the Asset

.PARAMETER purchase_date
Optional Purchase date of the Asset

.PARAMETER supplier_id
Optional Supplier ID of the Asset


.PARAMETER rtd_location_id
Optional Default location ID for the asset

.PARAMETER image
Asset image filename and path

.PARAMETER assigned_id
ID of target user, location, or asset

.PARAMETER checkout_to_type
Checkout asset when creating to one of the following types: location, asset, or user

.PARAMETER url
Deprecated parameter, please use Connect-SnipeitPS or -Session instead. Absolute HTTPS base URL for a
request-local override without mutating the shared module session. Targeting a different host or base path
than the connected session also requires -apiKey. Cannot be combined with -Session.

.PARAMETER apiKey
Deprecated parameter, please use Connect-SnipeitPS or -Session instead. Non-empty API key for a
request-local override without mutating the shared module session. Cannot be combined with -Session.

.PARAMETER location_id
Current location ID of the asset.

.PARAMETER byod
Whether the asset is personally owned.

.PARAMETER eol_explicit
Whether asset_eol_date overrides the model's end-of-life calculation.

.PARAMETER asset_eol_date
Explicit end-of-life date, sent as yyyy-MM-dd.

.PARAMETER expected_checkin
Expected return date, sent as yyyy-MM-dd.

.PARAMETER next_audit_date
Next scheduled audit date, sent as yyyy-MM-dd.

.PARAMETER last_audit_date
Last audit timestamp. The server normalizes it to midnight on that date.

.PARAMETER last_checkin
Last checkin timestamp, sent as yyyy-MM-dd HH:mm:ss.

.PARAMETER last_checkout
Last checkout timestamp, sent as yyyy-MM-dd HH:mm:ss.

.PARAMETER requestable
Whether the asset can be requested by users.

.PARAMETER PreserveResponse
Returns the complete server envelope, including the asset-create message. This exposes
messages such as creation succeeding without the requested checkout. The default still
returns the typed asset. Business errors remain on the error stream.

.PARAMETER customfields
Hashtable of custom fields and extra fields that need passing through to Snipe-IT.
Use internal field names from Snipe-IT. You can use Get-SnipeitCustomField to get internal field names.

.EXAMPLE
New-SnipeitAsset -status_id 1 -model_id 1 -name "Machine1"
Create asset with automatic tag if tag generation is enabled on Snipe-IT, otherwise without tag

.EXAMPLE
New-SnipeitAsset -status_id 1 -model_id 1 -name "Machine1" -asset_tag "DEV123"
Specifying asset tag when creating asset

.EXAMPLE
New-SnipeitAsset -status_id 1 -model_id 1 -name "Machine1" -customfields @{ "_snipeit_os_5" = "Windows 10 Pro" }
Using customfields when creating asset.
.NOTES
company_id, supplier_id, rtd_location_id, warranty_months, and purchase_date accept explicit null.
Unbound optional fields are omitted from the request.
#>

function New-SnipeitAsset() {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = "Low",
        DefaultParameterSetName = 'Create asset'
    )]

    Param(

        [parameter(ParameterSetName='Create asset',mandatory = $true)]
        [parameter(ParameterSetName='Checkout asset when creating',mandatory = $true)]
        [ArgumentCompleter([SnipeitStatusCompleter])]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$status_id,

        [parameter(mandatory = $true)]
        [ArgumentCompleter([SnipeitModelCompleter])]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$model_id,

        [parameter(mandatory = $false)]
        [string]$name,

        [parameter(mandatory = $false)]
        [Alias('tag')]
        [string]$asset_tag,

        [parameter(mandatory = $false)]
        [string]$serial,

        [parameter(mandatory = $false)]
        [ArgumentCompleter([SnipeitCompanyCompleter])]
        [Nullable[int]]$company_id,

        [parameter(mandatory = $false)]
        [string]$order_number,

        [parameter(mandatory = $false)]
        [string]$notes,

        [parameter(mandatory = $false)]
        [Nullable[int]]$warranty_months,

        [parameter(mandatory = $false)]
        [string]$purchase_cost,

        [parameter(mandatory = $false)]
        [Nullable[datetime]]$purchase_date,

        [parameter(mandatory = $false)]
        [ArgumentCompleter([SnipeitSupplierCompleter])]
        [Nullable[int]]$supplier_id,

        [parameter(mandatory = $false)]
        [ArgumentCompleter([SnipeitLocationCompleter])]
        [Nullable[int]]$rtd_location_id,

        [ValidateScript({ Test-Path $_ })]
        [string]$image,

        [parameter(ParameterSetName='Checkout asset when creating',mandatory = $true)]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$assigned_id,

        [parameter(ParameterSetName='Checkout asset when creating',mandatory = $true)]
        [ValidateSet("location","asset","user")]
        [string] $checkout_to_type,

        [parameter(mandatory = $false)]
        [string]$url,

        [parameter(mandatory = $false)]
        [string]$apiKey,

        [Alias('CustomValues')]
        [hashtable] $customfields,

        [ArgumentCompleter([SnipeitLocationCompleter])]
        [Nullable[int]]$location_id,

        [Nullable[bool]]$byod,

        [Nullable[bool]]$eol_explicit,

        [Nullable[datetime]]$asset_eol_date,

        [Nullable[datetime]]$expected_checkin,

        [Nullable[datetime]]$next_audit_date,

        [Nullable[datetime]]$last_audit_date,

        [Nullable[datetime]]$last_checkin,

        [Nullable[datetime]]$last_checkout,

        [Nullable[bool]]$requestable,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [switch]$PreserveResponse
    )

    begin {
        foreach ($field in @('company_id', 'supplier_id', 'rtd_location_id')) {
            if ($null -ne $PSBoundParameters[$field] -and $PSBoundParameters[$field] -lt 1) {
                throw [System.ArgumentOutOfRangeException]::new($field, 'Use a positive ID or null.')
            }
        }
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        Test-SnipeitAlias -invocationName $MyInvocation.InvocationName -commandName $MyInvocation.MyCommand.Name

        $Values = Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters -DefaultExcludeParameter @('id', 'url', 'apiKey', 'Session', 'Debug', 'Verbose', 'RequestType', 'customfields', 'PreserveResponse', 'checkout_to_type', 'assigned_id')

        if ($values['purchase_date']) {
            $values['purchase_date'] = $values['purchase_date'].ToString("yyyy-MM-dd")
        }

        foreach ($field in @('asset_eol_date', 'expected_checkin', 'next_audit_date')) {
            if ($Values[$field]) {
                $Values[$field] = $Values[$field].ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
            }
        }
        foreach ($field in @('last_audit_date', 'last_checkin', 'last_checkout')) {
            if ($Values[$field]) {
                $Values[$field] = $Values[$field].ToString('yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture)
            }
        }

        if ($customfields) {
            foreach ($entry in $customfields.GetEnumerator()) {
                $Values[$entry.Key] = $entry.Value
            }
        }

        if ($PsCmdlet.ParameterSetName -eq 'Checkout asset when creating') {
            $resolvedCheckoutType = if ($PSBoundParameters.ContainsKey('checkout_to_type')) { $checkout_to_type } else { 'user' }
            switch ($resolvedCheckoutType) {
                'location' { $Values['assigned_location'] = $assigned_id }
                'user' { $Values['assigned_user'] = $assigned_id }
                'asset' { $Values['assigned_asset'] = $assigned_id }
            }
        }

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

        $Parameters = @{
            Api              = "$script:SnipeitApiPrefix/hardware"
            Method           = 'Post'
            Body             = $Values
            Session          = $effectiveSession
            PreserveResponse = [bool]$PreserveResponse
        }
    }

    process {
        if ($PSCmdlet.ShouldProcess("Asset '$name'", $MyInvocation.MyCommand.Name)) {
            Invoke-SnipeitMethod @Parameters
        }
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
