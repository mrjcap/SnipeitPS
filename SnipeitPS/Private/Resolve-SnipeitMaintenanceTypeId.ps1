function Resolve-SnipeitMaintenanceTypeId {
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,

        [SnipeitSession]$Session
    )

    if ($Name -match '^\d+$') {
        return [int]$Name
    }

    $types = @(Invoke-SnipeitSelectListPage -Route "$script:SnipeitApiPrefix/maintenance-types/selectlist" `
        -GetParameters @{ search = $Name } -Session $Session -All)
    $matchingTypes = @($types | Where-Object {
            $rawLabel = if ($_ -is [System.Collections.IDictionary]) {
                $hasContainsKey = $null -ne $_.PSObject.Methods['ContainsKey']
                if (($hasContainsKey -and $_.ContainsKey('text')) -or (-not $hasContainsKey -and $_.Contains('text'))) {
                    $_['text']
                } elseif (($hasContainsKey -and $_.ContainsKey('name')) -or (-not $hasContainsKey -and $_.Contains('name'))) {
                    $_['name']
                } else {
                    ''
                }
            } elseif ($_.PSObject.Properties['text']) {
                $_.text
            } elseif ($_.PSObject.Properties['name']) {
                $_.name
            } else {
                ''
            }
            [System.Net.WebUtility]::HtmlDecode([string]$rawLabel) -ceq $Name
        })
    if ($matchingTypes.Count -ne 1) {
        throw "Expected exactly one maintenance type named '$Name'; found $($matchingTypes.Count). Supply an existing numeric type ID instead."
    }
    return [int]$matchingTypes[0].id
}
