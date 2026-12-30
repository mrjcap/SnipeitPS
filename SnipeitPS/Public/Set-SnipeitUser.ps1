<#
    .SYNOPSIS
    Updates a user on Snipe-IT system

    .PARAMETER id
    ID number of Snipe-IT user or array of IDs

    .DESCRIPTION
    Updates a user on Snipe-IT system

    .PARAMETER first_name
    User's first name

    .PARAMETER last_name
    User's last name

    .PARAMETER username
    Username for user

    .PARAMETER activated
    Can user log in to Snipe-IT?

    .PARAMETER password
    Password for user

    .PARAMETER notes
    User Notes

    .PARAMETER jobtitle
    User's job title

    .PARAMETER email
    Email address

    .PARAMETER phone
    Phone number

    .PARAMETER companies
    Replaces the user's complete company membership list (company_ids on the API).
    The legacy company_id alias also replaces memberships. Omit to preserve existing memberships.

    .PARAMETER location_id
    ID number of location

    .PARAMETER department_id
    ID number of department

    .PARAMETER manager_id
    ID number of manager

    .PARAMETER groups
    ID numbers of groups

    .PARAMETER employee_num
    Employee number

    .PARAMETER ldap_import
    Mark user as imported from LDAP

    .PARAMETER image
    Image file name and path for item

    .PARAMETER image_delete
    Remove current image

    .PARAMETER RequestType
    HTTP request type to send to Snipe-IT system. Defaults to Patch. You could use Put if needed.

    .PARAMETER display_name
Display name shown instead of the first and last name.

.PARAMETER address
Street address for the user.

.PARAMETER city
City in the user's address.

.PARAMETER state
State or region in the user's address.

.PARAMETER country
Country code in the user's address.

.PARAMETER zip
Postal code in the user's address.

.PARAMETER locale
Preferred Snipe-IT interface locale.

.PARAMETER mobile
Mobile phone number.

.PARAMETER remote
Whether the user works remotely.

.PARAMETER vip
Whether the user is marked as a VIP.

.PARAMETER autoassign_licenses
Allow licenses to be assigned automatically to this user.

.PARAMETER website
User's website URL.

.PARAMETER gravatar
Email address used for the user's Gravatar image.

.PARAMETER scim_externalid
External identity provider identifier.

.PARAMETER start_date
Employment start date, sent as yyyy-MM-dd. Pass $null to clear it.

.PARAMETER end_date
Employment end date, sent as yyyy-MM-dd. Pass $null to clear it.

.PARAMETER permissions
Replacement direct permission map. An empty hashtable clears direct permissions subject to server privilege restrictions.

.PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS

    System.Management.Automation.PSCustomObject


    .EXAMPLE
    Set-SnipeitUser -id 3 -first_name It -last_name Snipe -username snipeit -activated $false -company_id 1 -location_id 1 -department_id 1
    Updates user with ID 3

#>
function Set-SnipeitUser() {

    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = "Medium"
    )]
    [OutputType([PSCustomObject])]

    Param(
        [parameter(mandatory = $true,ValueFromPipelineByPropertyName)]
        [int[]]$id,

        [ValidateLength(1,256)]
        [string]$first_name,

        [string]$last_name,

        [ValidateLength(1,256)]
        [string]$username,

        [string]$jobtitle,

        [string]$email,

        [string]$phone,

        [object]$password,

        [Alias("company_id")]
        [ArgumentCompleter([SnipeitCompanyCompleter])]
        [int[]]$companies,

        [ArgumentCompleter([SnipeitLocationCompleter])]
        [Nullable[System.Int32]]$location_id,

        [ArgumentCompleter([SnipeitDepartmentCompleter])]
        [Nullable[System.Int32]]$department_id,

        [ArgumentCompleter([SnipeitUserCompleter])]
        [Nullable[System.Int32]]$manager_id,

        [int[]]$groups,

        [string]$employee_num,

        [Nullable[bool]]$activated,

        [string]$notes,

        [Nullable[bool]]$ldap_import,

        [ValidateScript({ Test-Path $_ })]
        [string]$image,

        [switch]$image_delete=$false,

        [ValidateSet("Put","Patch")]
        [string]$RequestType = "Patch",

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [string]$display_name,

        [string]$address,

        [string]$city,

        [string]$state,

        [string]$country,

        [string]$zip,

        [string]$locale,

        [string]$mobile,

        [Nullable[bool]]$remote,

        [Nullable[bool]]$vip,

        [Nullable[bool]]$autoassign_licenses,

        [string]$website,

        [string]$gravatar,

        [string]$scim_externalid,

        [Nullable[datetime]]$start_date,

        [Nullable[datetime]]$end_date,

        [hashtable]$permissions
    )
    begin {
        Test-SnipeitAlias -invocationName $MyInvocation.InvocationName -commandName $MyInvocation.MyCommand.Name
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        foreach ($field in @('location_id', 'department_id', 'manager_id')) {
            if ($PSBoundParameters.ContainsKey($field) -and $null -ne $PSBoundParameters[$field] -and [int]$PSBoundParameters[$field] -lt 1) {
                throw [System.ArgumentOutOfRangeException]::new($field, "$field must be a positive integer or null.")
            }
        }
        if ($PSBoundParameters.ContainsKey('groups') -and $null -ne $groups) {
            foreach ($groupId in $groups) {
                if ([int]$groupId -lt 1) {
                    throw [System.ArgumentOutOfRangeException]::new('groups', 'All group IDs must be positive integers.')
                }
            }
        }
        $Values = Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters

        foreach ($field in @('start_date', 'end_date')) {
            if ($Values[$field]) {
                $Values[$field] = $Values[$field].ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
            }
        }

        if ($PSBoundParameters.ContainsKey('companies')) {
            $Values['company_ids'] = $companies
            $Values.Remove('companies')
        }

        if ($PSBoundParameters.ContainsKey('password')) {
            if ($password -is [System.Security.SecureString]) {
                $passwordPlain = (New-Object PSCredential "user", $password).GetNetworkCredential().Password
            }
            elseif ($password -is [string]) {
                $passwordPlain = $password
            }
            else {
                throw "Password must be a [string] or [SecureString]"
            }
            $Values['password'] = $passwordPlain
            $Values['password_confirmation'] = $passwordPlain
        }

        $groupsValidated = $false
        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
    }

    process {
        foreach ($user_id in $id) {
            if ($PSBoundParameters.ContainsKey('manager_id') -and $null -ne $manager_id -and [int]$manager_id -eq [int]$user_id) {
                throw [System.ArgumentException]::new("User ID $user_id cannot be set as its own manager.", 'manager_id')
            }
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/users/$user_id"
                Method = $RequestType
                Session = $effectiveSession
                Body   = $Values.Clone()
                ImageFieldName = 'avatar'
            }

            if ($PSCmdlet.ShouldProcess("User ID $user_id", $MyInvocation.MyCommand.Name)) {
                if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1' -and -not $groupsValidated -and $PSBoundParameters.ContainsKey('groups') -and $null -ne $groups -and $groups.Count -gt 0) {
                    $existingGroups = @(Get-SnipeitGroup -all -Session $effectiveSession -ErrorAction Stop)
                    $validGroupIds = [System.Collections.Generic.HashSet[int]]::new()
                    foreach ($grp in $existingGroups) {
                        if ($null -eq $grp) { continue }
                        $rawGid = if ($grp -is [System.Collections.IDictionary] -and $grp.Contains('id')) { $grp['id'] }
                        elseif ($null -ne $grp.PSObject.Properties['id']) { $grp.id }
                        else { $null }
                        $parsedGid = 0
                        if ($null -ne $rawGid -and [int]::TryParse([string]$rawGid, [ref]$parsedGid) -and $parsedGid -gt 0) {
                            [void]$validGroupIds.Add($parsedGid)
                        }
                    }
                    $missingGroupIds = [System.Collections.Generic.HashSet[int]]::new()
                    foreach ($requestedGid in $groups) {
                        if (-not $validGroupIds.Contains($requestedGid)) {
                            [void]$missingGroupIds.Add($requestedGid)
                        }
                    }
                    if ($missingGroupIds.Count -gt 0) {
                        $missingList = (@($missingGroupIds) | Sort-Object) -join ', '
                        throw [System.InvalidOperationException]::new("Group ID(s) [$missingList] do not exist. Aborting user update to prevent partial commit before group sync fails. Set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
                    }
                    $groupsValidated = $true
                }
                if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1' -and $PSBoundParameters.ContainsKey('companies')) {
                    $allowedCompanies = [System.Collections.Generic.HashSet[int]]::new()
                    if ($null -ne $companies) {
                        foreach ($cid in $companies) { [void]$allowedCompanies.Add($cid) }
                    }
                    $assignedAssets = @(Get-SnipeitAsset -user_id $user_id -all -Session $effectiveSession -ErrorAction Stop)
                    $conflictingCompanies = [System.Collections.Generic.HashSet[int]]::new()
                    foreach ($asset in $assignedAssets) {
                        if ($null -eq $asset) { continue }
                        $compObj = if ($asset -is [System.Collections.IDictionary] -and $asset.Contains('company')) { $asset['company'] }
                        elseif ($null -ne $asset.PSObject.Properties['company']) { $asset.company }
                        else { $null }
                        if ($null -eq $compObj) { continue }
                        $rawCid = if ($compObj -is [System.Collections.IDictionary] -and $compObj.Contains('id')) { $compObj['id'] }
                        elseif ($null -ne $compObj.PSObject.Properties['id']) { $compObj.id }
                        else { $null }
                        $parsedCid = 0
                        if ($null -ne $rawCid -and [int]::TryParse([string]$rawCid, [ref]$parsedCid) -and $parsedCid -gt 0 -and -not $allowedCompanies.Contains($parsedCid)) {
                            [void]$conflictingCompanies.Add($parsedCid)
                        }
                    }
                    if ($conflictingCompanies.Count -gt 0) {
                        $companyList = (@($conflictingCompanies) | Sort-Object) -join ', '
                        throw [System.InvalidOperationException]::new("User ID $user_id has assigned asset(s) in company ID(s) [$companyList] not included in -companies. Reassign assets first or set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
                    }
                }
                Invoke-SnipeitMethod @Parameters
            }
        }
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
