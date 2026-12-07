<#
.SYNOPSIS
Unwraps a preserved Snipe-IT response envelope using Invoke-SnipeitMethod output rules.

.DESCRIPTION
Replicates Invoke-SnipeitMethod's standard response unwrapping for cmdlets that pass
-PreserveResponse to inspect envelope status fields before returning output. Supports
PSCustomObject, Hashtable, OrderedDictionary, and generic IDictionary responses,
unwrapping payload, top-level rows, and empty total=0 envelopes while leaving Select2
results envelopes intact and optionally tagging returned objects with a PSTypeName.

.PARAMETER Response
Raw response envelope returned by Invoke-SnipeitMethod -PreserveResponse.

.PARAMETER TypeName
Optional PSTypeName to insert on returned PSObject results when not already present.
#>
function Expand-SnipeitMethodResponse {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [AllowNull()]
        [object]$Response,

        [Parameter(Mandatory = $false)]
        [string]$TypeName
    )

    if ($null -eq $Response) {
        return $null
    }

    $isDict = $Response -is [System.Collections.IDictionary]
    $hasContainsKey = $isDict -and ($null -ne $Response.PSObject.Methods['ContainsKey'])

    $hasKey = {
        param([string]$Key)
        if ($isDict) {
            if ($hasContainsKey) { return [bool]$Response.ContainsKey($Key) }
            return [bool]$Response.Contains($Key)
        }
        return ($null -ne $Response.PSObject.Properties[$Key])
    }

    $getVal = {
        param([string]$Key)
        if ($isDict) { return $Response[$Key] }
        return $Response.$Key
    }

    if (& $hasKey 'results') {
        return $Response
    }

    $hasPayload = & $hasKey 'payload'
    $hasRows = & $hasKey 'rows'
    $hasTotal = & $hasKey 'total'
    $statusVal = if (& $hasKey 'status') { & $getVal 'status' } else { $null }
    $messagesVal = if (& $hasKey 'messages') { & $getVal 'messages' } else { $null }

    if ($hasPayload) {
        $result = & $getVal 'payload'
    }
    elseif ($hasRows) {
        $rows = & $getVal 'rows'
        if ($null -eq $rows -or ($rows -is [System.Collections.ICollection] -and $rows.Count -eq 0)) {
            $result = @()
        }
        else {
            $result = $rows
        }
    }
    elseif ($statusVal -eq 'success' -and $messagesVal) {
        $result = $null
    }
    elseif ($hasTotal -and ((& $getVal 'total') -eq 0)) {
        $result = @()
    }
    else {
        $result = $Response
    }

    if ($TypeName -and $null -ne $result) {
        if ($result -is [System.Collections.IEnumerable] -and $result -isnot [string] -and $result -isnot [System.Collections.IDictionary]) {
            foreach ($item in $result) {
                if ($null -ne $item -and $item -is [System.Management.Automation.PSObject] -and -not $item.PSObject.TypeNames.Contains($TypeName)) {
                    $item.PSObject.TypeNames.Insert(0, $TypeName)
                }
            }
        }
        elseif ($result -is [System.Management.Automation.PSObject] -and -not $result.PSObject.TypeNames.Contains($TypeName)) {
            $result.PSObject.TypeNames.Insert(0, $TypeName)
        }
    }

    return $result
}
