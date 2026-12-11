<#
.SYNOPSIS
Removes a file from a model in Snipe-IT

.PARAMETER id
ID of the model

.PARAMETER file_id
ID of the file to be removed

.PARAMETER Session
Optional custom SnipeitSession instance.

.OUTPUTS

System.Management.Automation.PSCustomObject


.EXAMPLE
Remove-SnipeitModelFile -id 1 -file_id 10

#>

function Remove-SnipeitModelFile () {
    [CmdletBinding(
        SupportsShouldProcess = $true,
        ConfirmImpact = "High"
    )]
    [OutputType([PSCustomObject])]

    Param(
        [parameter(mandatory = $true)]
        [int]$id,

        [parameter(mandatory = $true)]
        [int]$file_id,

        [Parameter(Mandatory = $false)]
        [SnipeitSession]$Session
    )

    begin {
        Write-Verbose "[$($MyInvocation.MyCommand.Name)] Starting"
        $Parameters = @{
            Api    = "$script:SnipeitApiPrefix/models/$id/files/$file_id/delete"
            Method = 'Delete'
        }
    }

    process {

        $effectiveSession = Resolve-SnipeitPinnedSession -Session $Session
        $Parameters.Session = $effectiveSession
        if ($PSCmdlet.ShouldProcess("Model ID $id file ID $file_id", $MyInvocation.MyCommand.Name)) {
            if ($env:SNIPEITPS_SKIP_PREFLIGHT -ne '1') {
                $activeFiles = @(Invoke-SnipeitMethod -Route "$script:SnipeitApiPrefix/models/{id}/files" -PathParameter @{ id = $id } -Method GET -Paginate -Session $effectiveSession -ErrorAction Stop)
                $matchedRow = $activeFiles | Where-Object { $null -ne $_ -and $_.PSObject.Properties['id'] -and [int]$_.id -eq $file_id } | Select-Object -First 1
                if ($null -eq $matchedRow) {
                    throw [System.InvalidOperationException]::new("File ID $file_id is not an active attachment on models $id; aborting delete to prevent duplicate upload-deleted logs. Set SNIPEITPS_SKIP_PREFLIGHT=1 to bypass.")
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
