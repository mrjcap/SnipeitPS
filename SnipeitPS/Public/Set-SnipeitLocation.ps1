<#
    .SYNOPSIS
    Updates Location in Snipe-IT asset system

    .DESCRIPTION
    Updates Location in Snipe-IT asset system

    .PARAMETER id
    ID number of location or array of IDs

    .PARAMETER name
    Name of Location

    .PARAMETER address
    Address line 1

    .PARAMETER address2
    Address line 2

    .PARAMETER state
    Address State

    .PARAMETER country
    Address Country

    .PARAMETER zip
    Address zipcode

    .PARAMETER manager_id
    Location manager as id

    .PARAMETER city
    City of the location

    .PARAMETER currency
    Currency used at the location

    .PARAMETER ldap_ou
    LDAP OU of Location

    .PARAMETER parent_id
    Parent location as id

    .PARAMETER image
    Image file name and path for item

    .PARAMETER image_delete
    Remove current image

    .PARAMETER RequestType
    HTTP request type to send to Snipe-IT system. Defaults to Patch. You could use Put if needed.

    .PARAMETER phone
Location contact phone number.

.PARAMETER fax
Location contact fax number.

.PARAMETER company_id
ID of the company that owns the location. Pass $null to clear it when server policy permits.

.PARAMETER tag_color
Hexadecimal color used for the location tag.

.PARAMETER notes
Notes stored with the location.

.PARAMETER Session
Optional custom SnipeitSession instance.

.PARAMETER Force
Allows clearing -company_id to $null even when the location currently belongs to a company and has linked records.

.PARAMETER SkipPreFlight
Skips the pre-flight GET check verifying linked records before clearing -company_id to $null.

.OUTPUTS

    System.Management.Automation.PSCustomObject


    .EXAMPLE
    Set-SnipeitLocation -id 123 -name "Some storage" -parent_id 100


#>
function Set-SnipeitLocation() {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = "Medium"
    )]
    [OutputType([PSCustomObject])]

    Param(
        [parameter(mandatory = $true,ValueFromPipelineByPropertyName)]
        [int[]]$id,

        [ValidateLength(3, 255)]
        [string]$name,

        [string]$address,

        [string]$address2,

        [string]$state,

        [string]$country,

        [string]$zip,

        [string]$city,

        [string]$currency,

        [ArgumentCompleter([SnipeitUserCompleter])]
        [Nullable[System.Int32]]$manager_id,

        [string]$ldap_ou,

        [ArgumentCompleter([SnipeitLocationCompleter])]
        [Nullable[System.Int32]]$parent_id,

        [ValidateScript({Test-Path $_})]
        [string]$image,

        [switch]$image_delete=$false,

        [ValidateSet("Put","Patch")]
        [string]$RequestType = "Patch",

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [string]$phone,

        [string]$fax,

        [ArgumentCompleter([SnipeitCompanyCompleter])]
        [Nullable[int]]$company_id,

        [string]$tag_color,

        [string]$notes,

        [switch]$Force,

        [switch]$SkipPreFlight
    )

    begin{
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
$Values = Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters
    }

    process{
        foreach ($location_id in $id) {
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/locations/$location_id"
                Method = $RequestType
                Session = $Session
                Body   = $Values.Clone()
            }

            if ($PSCmdlet.ShouldProcess("Location ID $location_id", $MyInvocation.MyCommand.Name)) {
                if (-not $SkipPreFlight -and $PSBoundParameters.ContainsKey('company_id') -and $null -eq $company_id) {
                    $currentLocation = Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/locations/{id}" -PathParameter @{ id = $location_id } -Method GET -Session $Session -ErrorAction Stop
                    if ($null -ne $currentLocation) {
                        $currentCompany = if ($currentLocation -is [System.Collections.IDictionary] -and $currentLocation.Contains('company')) { $currentLocation['company'] }
                        elseif ($null -ne $currentLocation.PSObject.Properties['company']) { $currentLocation.company }
                        else { $null }
                        $hasCompany = $false
                        if ($null -ne $currentCompany) {
                            if ($currentCompany -is [System.Collections.IDictionary]) {
                                $hasCompany = $currentCompany.Contains('id') -and $null -ne $currentCompany['id']
                            } elseif ($null -ne $currentCompany.PSObject.Properties['id']) {
                                $hasCompany = $null -ne $currentCompany.id
                            } else {
                                $hasCompany = $true
                            }
                        }
                        if ($hasCompany) {
                            $linkedDetails = [System.Collections.Generic.List[string]]::new()
                            $countProps = @('assets_count', 'assigned_assets_count', 'rtd_assets_count', 'users_count', 'accessories_count', 'assigned_accessories_count', 'consumables_count', 'components_count', 'children_count')
                            $hasChildrenCount = $false
                            foreach ($propName in $countProps) {
                                $rawCount = if ($currentLocation -is [System.Collections.IDictionary] -and $currentLocation.Contains($propName)) { $currentLocation[$propName] }
                                elseif ($null -ne $currentLocation.PSObject.Properties[$propName]) { $currentLocation.$propName }
                                else { $null }
                                $parsedCount = 0
                                if ($null -ne $rawCount -and [int]::TryParse([string]$rawCount, [ref]$parsedCount) -and $parsedCount -gt 0) {
                                    $linkedDetails.Add("$propName=$parsedCount")
                                    if ($propName -eq 'children_count') { $hasChildrenCount = $true }
                                }
                            }
                            if (-not $hasChildrenCount) {
                                $childrenProp = if ($currentLocation -is [System.Collections.IDictionary] -and $currentLocation.Contains('children')) { $currentLocation['children'] }
                                elseif ($null -ne $currentLocation.PSObject.Properties['children']) { $currentLocation.children }
                                else { $null }
                                $childItems = @($childrenProp | Where-Object { $null -ne $_ })
                                if ($childItems.Count -gt 0) {
                                    $linkedDetails.Add("children=$($childItems.Count)")
                                }
                            }
                            if ($linkedDetails.Count -gt 0) {
                                $detailText = $linkedDetails -join ', '
                                if ($Force) {
                                    Write-Warning "Clearing company_id on populated Location ID $location_id ($detailText) with -Force."
                                } else {
                                    throw [System.InvalidOperationException]::new("Location ID $location_id belongs to a company and has linked records ($detailText). Clearing company_id can violate tenant constraints on unpatched servers. Reassign linked records first, pass -Force to override, or use -SkipPreFlight.")
                                }
                            }
                        }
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

