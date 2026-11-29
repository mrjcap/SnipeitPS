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
    ID number of company. When omitted on Patch, the current company_id is read via GET before PATCH unless -SkipPreFlight is set.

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

.PARAMETER SkipPreFlight
Skips the pre-flight GET used to preserve company_id on Patch. Use for least-privilege accounts lacking view permission or against patched servers.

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

        [ValidateScript({Test-Path $_})]
        [string]$image,

        [switch]$image_delete=$false,

        [ValidateSet("Put","Patch")]
        [string]$RequestType = "Patch",

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [string]$phone,

        [string]$fax,

        [string]$tag_color,

        [switch]$SkipPreFlight
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
$Values = Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters
    }

    process {
        foreach ($department_id in $id) {
            $Parameters = @{
                Api    = "$script:SnipeitApiPrefix/departments/$department_id"
                Method = $RequestType
                Session = $Session
                Body   = $Values.Clone()
            }

            if ($PSCmdlet.ShouldProcess("Department ID $department_id", $MyInvocation.MyCommand.Name)) {
                $preFlightOk = $false
                $preFlightOk = Resolve-SnipeitPatchPreservation -Route "$script:SnipeitApiPrefix/departments/{id}" -PathParameter @{ id = $department_id } -EntityName 'Department' -EntityId $department_id -Body $Parameters.Body -RequestType $RequestType -CompanyIdBound $PSBoundParameters.ContainsKey('company_id') -SkipPreFlight:$SkipPreFlight -Session $Session
                if ($preFlightOk -ne $true) {
                    continue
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

