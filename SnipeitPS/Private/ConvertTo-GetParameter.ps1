function ConvertTo-GetParameter {
    <#
    .SYNOPSIS
    Generate the GET parameter string for an URL from a hashtable
    #>
    [CmdletBinding()]
    param (
        [Parameter(Position = 0, Mandatory = $true, ValueFromPipeline = $true)]
        [hashtable]$InputObject
    )

    process {
        if (-not $InputObject -or $InputObject.Count -eq 0) { return "" }

        $fastRuntime = if ($script:SnipeitAcceleratorEnabled) { $script:SnipeitFastRuntimeType } else { $null }
        if ($null -ne $fastRuntime) {
            return $fastRuntime::BuildQueryString($InputObject)
        }

        $sb = [System.Text.StringBuilder]::new(128)
        $first = $true

        foreach ($entry in $InputObject.GetEnumerator()) {
            $val = $entry.Value
            if ($null -eq $val) { continue }

            $encodedKey = [System.Net.WebUtility]::UrlEncode([string]$entry.Key)

            if ($val -is [System.Collections.IEnumerable] -and $val -isnot [string]) {
                foreach ($item in $val) {
                    if ($null -ne $item) {
                        if ($first) { $null = $sb.Append('?'); $first = $false } else { $null = $sb.Append('&') }
                        $null = $sb.Append($encodedKey).Append('%5B%5D=').Append([System.Net.WebUtility]::UrlEncode([string]$item))
                    }
                }
            }
            elseif ($val -is [bool]) {
                if ($first) { $null = $sb.Append('?'); $first = $false } else { $null = $sb.Append('&') }
                $null = $sb.Append($encodedKey).Append('=').Append($(if ($val) { 'true' } else { 'false' }))
            }
            else {
                if ($first) { $null = $sb.Append('?'); $first = $false } else { $null = $sb.Append('&') }
                $null = $sb.Append($encodedKey).Append('=').Append([System.Net.WebUtility]::UrlEncode([string]$val))
            }
        }

        return $sb.ToString()
    }
}
