<#
    .SYNOPSIS
    Create a new fieldset in Snipe-IT

    .DESCRIPTION
    Create a new fieldset in Snipe-IT

    .PARAMETER name
    Name of the fieldset

    .PARAMETER Session
Optional custom SnipeitSession instance.

    .PARAMETER SkipPreFlight
Skips the pre-flight Get-SnipeitCustomField check guarding against the server HTTP 500 bug when any custom field has auto_add_to_fieldsets enabled.

.OUTPUTS

    System.Management.Automation.PSCustomObject


    .EXAMPLE
    New-SnipeitFieldset -name "Laptop Fields"
#>

function New-SnipeitFieldset() {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = "Low"
    )]
    [OutputType([PSCustomObject])]

    Param(
        [parameter(mandatory = $true)]
        [string]$name,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session,

        [switch]$SkipPreFlight
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
$Values = Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters

        $Parameters = @{
            Api    = "$script:SnipeitApiPrefix/fieldsets"
            Method = 'Post'
            Session = $Session
            Body   = $Values
        }
    }

    process {
        if ($PSCmdlet.ShouldProcess("Fieldset '$name'", $MyInvocation.MyCommand.Name)) {
            if (-not $SkipPreFlight) {
                $fields = @(Get-SnipeitCustomField -Session $Session -ErrorAction Stop)
                $autoAddFields = [System.Collections.Generic.List[string]]::new()
                foreach ($field in $fields) {
                    if ($null -eq $field) { continue }
                    $autoAdd = if ($field -is [System.Collections.IDictionary] -and $field.Contains('auto_add_to_fieldsets')) {
                        $field['auto_add_to_fieldsets']
                    } elseif ($null -ne $field.PSObject.Properties['auto_add_to_fieldsets']) {
                        $field.auto_add_to_fieldsets
                    } else {
                        $null
                    }
                    if ($autoAdd -eq $true -or $autoAdd -eq 1) {
                        $fid = if ($field -is [System.Collections.IDictionary] -and $field.Contains('id')) { $field['id'] }
                        elseif ($null -ne $field.PSObject.Properties['id']) { $field.id } else { '?' }
                        $fname = if ($field -is [System.Collections.IDictionary] -and $field.Contains('name')) { $field['name'] }
                        elseif ($null -ne $field.PSObject.Properties['name']) { $field.name } else { '' }
                        $autoAddFields.Add("${fid}:$fname")
                    }
                }
                if ($autoAddFields.Count -gt 0) {
                    throw [System.InvalidOperationException]::new("Cannot safely create fieldset via API while custom field(s) have auto_add_to_fieldsets enabled ($($autoAddFields -join ', ')): unpatched Snipe-IT servers commit a partial fieldset and crash with HTTP 500. Disable auto_add_to_fieldsets temporarily, create the fieldset in the web UI, or pass -SkipPreFlight.")
                }
            }
            $result = Invoke-SnipeitMethod @Parameters
            $result
        }
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
