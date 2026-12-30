<#
.SYNOPSIS
Gets a list of Snipe-IT Companies

.PARAMETER search
A text string to search the Companies data

.PARAMETER id
An ID of a specific Company

.PARAMETER name
Optionally restrict company results to this company name.

.PARAMETER sort
Column to sort on

.PARAMETER order
Sort order for results, one of 'asc' or 'desc'. Defaults to 'desc'

.PARAMETER limit
Specify the number of results you wish to return. Defaults to 50. Defines batch size for -all

.PARAMETER offset
Offset to use

.PARAMETER all
Return all results, works with -offset and other parameters
.PARAMETER parent_id
Restrict results to children of this company ID.

.PARAMETER created_by
Restrict results to the creating user's ID.

.PARAMETER email
Match a company email address.

.PARAMETER tag_color
Match a hexadecimal tag color.

.PARAMETER filter
Server text-search filter, taking precedence over search.

.PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS

System.Management.Automation.PSCustomObject


.EXAMPLE
Get-SnipeitCompany
Gets all companies

.EXAMPLE
Get-SnipeitCompany -id 1
Gets specific company

#>

function Get-SnipeitCompany() {
    [CmdletBinding(DefaultParameterSetName = 'Search')]
    [OutputType([PSCustomObject])]
    Param(
        [parameter(ParameterSetName='Search')]
        [string]$search,

        [parameter(ParameterSetName='Get with ID', ValueFromPipelineByPropertyName = $true)]
        [int]$id,

        [parameter(ParameterSetName='Search')]
        [string]$name,

        [parameter(ParameterSetName='Search')]
        [string]$sort = "created_at",

        [parameter(ParameterSetName='Search')]
        [ValidateSet("asc", "desc")]
        [string]$order = "desc",

        [parameter(ParameterSetName='Search')]
        [ValidateRange(1,500)]
        [int]$limit = 50,

        [parameter(ParameterSetName='Search')]
        [int]$offset,

        [parameter(ParameterSetName='Search')]
        [switch]$all = $false,

        [parameter(ParameterSetName='Search')]
        [int]$parent_id,

        [parameter(ParameterSetName='Search')]
        [int]$created_by,

        [parameter(ParameterSetName='Search')]
        [string]$email,

        [parameter(ParameterSetName='Search')]
        [string]$tag_color,

        [parameter(ParameterSetName='Search')]
        [string]$filter,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session
    )

    begin {
        Test-SnipeitAlias -invocationName $MyInvocation.InvocationName -commandName $MyInvocation.MyCommand.Name
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        $SearchParameter = Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters
    }
    process {
        $pathParams = @{}
        if ($PSBoundParameters.ContainsKey('id')) {
            $route = "$script:SnipeitApiPrefix/companies/{id}"
            $pathParams['id'] = $id
        }
        else {
            $route = "$script:SnipeitApiPrefix/companies"
        }

        if ($all -and -not $PSBoundParameters.ContainsKey('limit')) {
            $SearchParameter['limit'] = 500
        }
        if ($SearchParameter.ContainsKey('all')) {
            $SearchParameter.Remove('all')
        }

        $Parameters = @{
            Route         = $route
            PathParameter = $pathParams
            Method        = 'Get'
            Session = $Session
            GetParameters = $SearchParameter
            Paginate      = [bool]$all
        }

        Invoke-SnipeitMethod @Parameters
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
