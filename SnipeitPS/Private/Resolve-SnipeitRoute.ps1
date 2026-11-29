<#
.SYNOPSIS
Resolves a parameterized API route template with URI-escaped path values.

.DESCRIPTION
Substitutes {token} placeholders in a Snipe-IT API route template using
[System.Uri]::EscapeDataString() and rejects path traversal sequences.

.PARAMETER Route
Route template containing {token} placeholders.

.PARAMETER PathParameter
Hashtable mapping token names to path values.

.OUTPUTS
System.String
#>
function Resolve-SnipeitRoute {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Route,

        [Parameter(Mandatory = $false)]
        [hashtable]$PathParameter
    )

    $resolvedRoute = $Route
    if ($null -ne $PathParameter) {
        foreach ($key in $PathParameter.Keys) {
            $rawValue = [string]$PathParameter[$key]
            $unescaped = try { [System.Uri]::UnescapeDataString($rawValue) } catch { $rawValue }
            if ($rawValue -match '\.\.' -or $unescaped -match '\.\.') {
                throw [System.ArgumentException]::new("Path parameter '$key' contains invalid traversal sequence: '$rawValue'")
            }
            $escapedValue = [System.Uri]::EscapeDataString($rawValue)
            $escapedKey = [System.Text.RegularExpressions.Regex]::Escape($key)
            $resolvedRoute = $resolvedRoute -replace "\{$escapedKey\}", $escapedValue
        }
    }
    return $resolvedRoute
}
