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

    $types = @(Invoke-SnipeitMethod -Api "$script:SnipeitApiPrefix/maintenance-types" -Method GET -GetParameters @{ search = $Name; limit = 500 } -Session $Session -Paginate -ErrorAction Stop)

    $matchingTypes = @($types | Where-Object {
            $rawLabel = if ($_ -is [System.Collections.IDictionary]) {
                $hasContainsKey = $null -ne $_.PSObject.Methods['ContainsKey']
                if (($hasContainsKey -and $_.ContainsKey('name')) -or (-not $hasContainsKey -and $_.Contains('name'))) {
                    $_['name']
                }
                else {
                    ''
                }
            }
            elseif ($_.PSObject.Properties['name']) {
                $_.name
            }
            else {
                ''
            }
            [System.Net.WebUtility]::HtmlDecode([string]$rawLabel) -ceq $Name
        })
    if ($matchingTypes.Count -ne 1) {
        throw "Expected exactly one maintenance type named '$Name'; found $($matchingTypes.Count). Supply an existing numeric type ID instead."
    }
    return [int]$matchingTypes[0].id
}
