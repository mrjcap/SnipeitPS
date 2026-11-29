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

    $types = @()
    try {
        $types = @(Invoke-SnipeitMethod -Api "$script:SnipeitApiPrefix/maintenance-types" -Method GET -GetParameters @{ search = $Name; limit = 500 } -Session $Session -Paginate -ErrorAction Stop)
    } catch {
        $targetStatus = $null
        if ($null -ne $_.TargetObject) {
            if ($_.TargetObject -is [System.Collections.IDictionary]) {
                if ($null -ne $_.TargetObject.PSObject.Methods['ContainsKey'] -and $_.TargetObject.ContainsKey('StatusCode')) {
                    $targetStatus = $_.TargetObject['StatusCode']
                } elseif ($_.TargetObject.Contains('StatusCode')) {
                    $targetStatus = $_.TargetObject['StatusCode']
                }
            } elseif ($_.TargetObject.PSObject.Properties['StatusCode']) {
                $targetStatus = $_.TargetObject.StatusCode
            }
        }
        $isForbidden = ($targetStatus -eq 403) -or
            ($_.FullyQualifiedErrorId -like 'SnipeitAuthError*' -and $_.Exception.Message -match '\b403\b') -or
            ($_.Exception.Message -match '^HTTP 403\b')
        if (-not $isForbidden) {
            throw
        }
        $types = @(Invoke-SnipeitSelectListPage -Route "$script:SnipeitApiPrefix/maintenance-types/selectlist" `
            -GetParameters @{ search = $Name } -Session $Session -All)
    }

    $matchingTypes = @($types | Where-Object {
            $rawLabel = if ($_ -is [System.Collections.IDictionary]) {
                $hasContainsKey = $null -ne $_.PSObject.Methods['ContainsKey']
                if (($hasContainsKey -and $_.ContainsKey('name')) -or (-not $hasContainsKey -and $_.Contains('name'))) {
                    $_['name']
                } elseif (($hasContainsKey -and $_.ContainsKey('text')) -or (-not $hasContainsKey -and $_.Contains('text'))) {
                    $_['text']
                } else {
                    ''
                }
            } elseif ($_.PSObject.Properties['name']) {
                $_.name
            } elseif ($_.PSObject.Properties['text']) {
                $_.text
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
