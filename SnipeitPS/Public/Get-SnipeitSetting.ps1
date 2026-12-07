<#
.SYNOPSIS
Gets Snipe-IT general settings

.DESCRIPTION
Queries GET /api/v1/settings. Note: current Snipe-IT excludes GET /api/v1/settings from
routes/api.php and returns HTTP 405 Method Not Allowed.

.PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS

System.Management.Automation.PSCustomObject


.EXAMPLE
Get-SnipeitSetting

#>

function Get-SnipeitSetting() {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    Param(
        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        $Parameters = @{
            Api           = "$script:SnipeitApiPrefix/settings"
            Method        = 'Get'
            Session = $Session
        }
    }

    process {
        $result = Invoke-SnipeitMethod @Parameters
        $result
    }

    end {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Complete"
    }
}
