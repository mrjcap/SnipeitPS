function Get-ParameterValue {
    <#
    .SYNOPSIS
    Get the actual values of parameters which have manually set (non-null) default values or values passed in the call.

    .DESCRIPTION
    Unlike $PSBoundParameters, the hashtable returned from Get-ParameterValue includes non-empty default parameter values.
    Default values that are the same as the implied values are ignored (empty strings, zero numbers, nulls).

    .EXAMPLE
    $Parameters = . Get-ParameterValue -Parameters $MyInvocation.MyCommand.Parameters -BoundParameters $PSBoundParameters
    #>
    [CmdletBinding()]
    param(
        [parameter(mandatory = $true)]
        $Parameters
        ,
        [parameter(mandatory = $true)]
        $BoundParameters,

        [string[]]$DefaultExcludeParameter = @("id", "url", "apiKey", "Session", 'Debug', 'Verbose','RequestType','customfields')
    )

    if ($MyInvocation.Line[($MyInvocation.OffsetInLine - 1)] -ne '.') {
        throw "Get-ParameterValue must be dot-sourced, like this: . Get-ParameterValue"
    }

    $commonParams = @(
        'Verbose', 'Debug', 'ErrorAction', 'WarningAction', 'InformationAction',
        'ErrorVariable', 'WarningVariable', 'InformationVariable', 'OutVariable',
        'OutBuffer', 'PipelineVariable', 'WhatIf', 'Confirm',
        'PID', 'Host', 'Profile', 'Error', 'ExecutionContext', 'PSBoundParameters',
        'MyInvocation', 'PSScriptRoot', 'PSCommandPath', 'PSVersionTable'
    )

    $excludeLookup = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    [void]$excludeLookup.Add('Session')
    [void]$excludeLookup.Add('NormalizeIdentity')
    foreach ($item in $DefaultExcludeParameter) { [void]$excludeLookup.Add($item) }
    foreach ($item in $commonParams) { [void]$excludeLookup.Add($item) }

    $ParameterValues = @{}
    foreach ($parameter in $Parameters.GetEnumerator()) {
        $key = $parameter.Key
        if (-not $excludeLookup.Contains($key)) {
            if ($null -ne ($value = Get-Variable -Name $key -Scope 0 -ValueOnly -ErrorAction Ignore )) {
                if ($value -ne ($null -as $parameter.Value.ParameterType)) {
                    $ParameterValues[$key] = $value
                }
            }
            if ($BoundParameters.ContainsKey($key)) {
                $ParameterValues[$key] = $BoundParameters[$key]
            }
        }
    }

    foreach ( $key in @($ParameterValues.Keys)) {
      if ($ParameterValues[$key] -is [System.Management.Automation.SwitchParameter]){
        $ParameterValues[$key] = $ParameterValues[$key].IsPresent
      }
    }

    return $ParameterValues
}
