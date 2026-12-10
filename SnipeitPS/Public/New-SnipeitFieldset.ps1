<#
    .SYNOPSIS
    Create a new fieldset in Snipe-IT

    .DESCRIPTION
    Create a new fieldset in Snipe-IT

    .PARAMETER name
    Name of the fieldset

    .PARAMETER Session
Optional custom SnipeitSession instance.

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
        [SnipeitSession]$Session
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        $Values = Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters

        $Parameters = @{
            Api    = "$script:SnipeitApiPrefix/fieldsets"
            Method = 'Post'
            Body   = $Values
        }
    }

    process {

        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
        $Parameters.Session = $effectiveSession
        if ($PSCmdlet.ShouldProcess("Fieldset '$name'", $MyInvocation.MyCommand.Name)) {
            if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                $fields = @(Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/fields" -Method GET -GetParameters @{ limit = 500 } -Paginate -Session $effectiveSession -ErrorAction Stop)
                $autoAddFields = @($fields | Where-Object { $null -ne $_ -and $_.PSObject.Properties['auto_add_to_fieldsets'] -and $_.auto_add_to_fieldsets -eq $true })
                if ($autoAddFields.Count -gt 0) {
                    $labels = ($autoAddFields | ForEach-Object { "id=$($_.id) ($($_.name))" }) -join ', '
                    throw [System.InvalidOperationException]::new("Cannot create fieldset '$name' while custom field(s) have auto_add_to_fieldsets enabled ($labels); upstream Snipe-IT commits the fieldset and crashes HTTP 500 on NOT NULL pivot columns. Disable auto_add_to_fieldsets first or set SNIPEITPS_SKIP_PREFLIGHT=1.")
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
