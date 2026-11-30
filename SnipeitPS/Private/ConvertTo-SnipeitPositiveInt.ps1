<#
.SYNOPSIS
Parses and validates a positive whole integer Snipe-IT resource ID.

.DESCRIPTION
Accepts numeric or string inputs and validates them as culture-invariant whole integers
in the range [1, [int]::MaxValue] without banker's rounding, rejecting booleans,
fractional values, non-positive numbers, and non-numeric strings.

.PARAMETER Value
Raw value to parse as a positive integer ID.

.PARAMETER ParameterName
Parameter or field name included in the ArgumentException when validation fails.

.PARAMETER ReturnZeroOnInvalid
When set, returns 0 instead of throwing ArgumentException when Value is not a valid positive integer.
#>
function ConvertTo-SnipeitPositiveInt {
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        [object]$Value,

        [Parameter(Mandatory = $true)]
        [string]$ParameterName,

        [Parameter(Mandatory = $false)]
        [switch]$ReturnZeroOnInvalid
    )

    if ($null -ne $Value -and $Value -isnot [bool]) {
        $text = [System.Convert]::ToString($Value, [System.Globalization.CultureInfo]::InvariantCulture)
        $parsedDecimal = [decimal]0
        $numStyles = [System.Globalization.NumberStyles]::Integer -bor [System.Globalization.NumberStyles]::AllowDecimalPoint
        if ([decimal]::TryParse($text, $numStyles, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsedDecimal) -and
            [decimal]::Truncate($parsedDecimal) -eq $parsedDecimal -and
            $parsedDecimal -ge 1 -and $parsedDecimal -le [int]::MaxValue) {
            return [int]$parsedDecimal
        }
    }

    if ($ReturnZeroOnInvalid) {
        return 0
    }

    throw [System.ArgumentException]::new("$ParameterName must be a positive whole integer ID; received '$Value'.", $ParameterName)
}
