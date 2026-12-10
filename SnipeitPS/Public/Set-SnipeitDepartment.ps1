<#
    .SYNOPSIS
    Updates a department

    .DESCRIPTION
    Updates the department on Snipe-IT system

    .PARAMETER id
    ID number of Department

    .PARAMETER name
    Department Name

    .PARAMETER company_id
    ID number of company

    .PARAMETER location_id
    ID number of location

    .PARAMETER manager_id
    ID number of manager

    .PARAMETER notes
    Notes about the department

    .PARAMETER image
    Image file name and path for item

    .PARAMETER image_delete
    Remove current image

    .PARAMETER RequestType
    HTTP request type to send to Snipe-IT system. Defaults to Patch. You could use Put if needed.

    .PARAMETER phone
Department contact phone number.

.PARAMETER fax
Department contact fax number.

.PARAMETER tag_color
Hexadecimal color used for the department tag.

.PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS

    System.Management.Automation.PSCustomObject


    .EXAMPLE
    Set-SnipeitDepartment -id 4 -manager_id 3

#>

function Set-SnipeitDepartment() {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = "Medium"
    )]
    [OutputType([PSCustomObject])]

    Param(
        [parameter(mandatory = $true,ValueFromPipelineByPropertyName)]
        [int[]]$id,

        [string]$name,

        [ArgumentCompleter([SnipeitCompanyCompleter])]
        [Nullable[System.Int32]]$company_id,

        [ArgumentCompleter([SnipeitLocationCompleter])]
        [Nullable[System.Int32]]$location_id,

        [ArgumentCompleter([SnipeitUserCompleter])]
        [Nullable[System.Int32]]$manager_id,

        [string]$notes,

        [ValidateScript({ Test-Path $_ })]
        [string]$image,

        [switch]$image_delete=$false,

        [ValidateSet("Put","Patch")]
        [string]$RequestType = "Patch",

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [string]$phone,

        [string]$fax,

        [string]$tag_color
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        $Values = Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters
    }

    process {

        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
        foreach ($department_id in $id) {
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/departments/$department_id"
                Method = $RequestType
                Session = $effectiveSession
                Body   = $Values.Clone()
            }

            if ($PSCmdlet.ShouldProcess("Department ID $department_id", $MyInvocation.MyCommand.Name)) {
                $skipPreflight = ($env:SNIPEITPS_SKIP_PREFLIGHT -eq '1')
                if (-not $skipPreflight -and -not $PSBoundParameters.ContainsKey('company_id')) {
                    $current = Get-SnipeitPreservedRecord -Api $Parameters.Api -ResourceLabel "Department $department_id" -Session $effectiveSession
                    if (-not $current.PSObject.Properties['company']) {
                        Write-Error "Department $department_id response is missing 'company'; update cancelled to avoid clearing company_id."
                        continue
                    }
                    $Parameters.Body['company_id'] = if ($null -ne $current.company -and $null -ne $current.company.id) { [int]$current.company.id } else { $null }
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

