function Test-SnipeitAlias()
{
    [CmdletBinding()]
    param(
        [parameter(mandatory = $true)]
        [AllowEmptyString()]
        [string]$invocationName,
        [parameter(mandatory = $true)]
        [string]$commandName
    )
    if ([string]::IsNullOrWhiteSpace($invocationName) -or $invocationName -in @('&', '.')) {
        return
    }
    if ($invocationName -ieq $commandName -or $invocationName.EndsWith("\$commandName", [System.StringComparison]::OrdinalIgnoreCase)) {
        return
    }
    Write-Warning "$invocationName is still working, but it has been superseded by $commandName, please use it instead."
    Write-Warning 'To update your scripts you can use Update-SnipeitAlias helper function: '
    Write-Warning '"Get-Content [your-script.ps1] | Update-SnipeitAlias | Out-File [new-script-name.ps1]"'
}
