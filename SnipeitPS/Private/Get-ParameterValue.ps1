$script:SnipeitParameterDefaultCache = [System.Runtime.CompilerServices.ConditionalWeakTable[scriptblock, hashtable]]::new()
$script:SnipeitParameterDefaultCacheSyncRoot = [object]::new()
$script:SnipeitParameterCommonParams = @(
    'Verbose', 'Debug', 'ErrorAction', 'WarningAction', 'InformationAction',
    'ErrorVariable', 'WarningVariable', 'InformationVariable', 'OutVariable',
    'OutBuffer', 'PipelineVariable', 'WhatIf', 'Confirm', 'ProgressAction',
    'PID', 'Host', 'Profile', 'Error', 'ExecutionContext', 'PSBoundParameters',
    'MyInvocation', 'PSScriptRoot', 'PSCommandPath', 'PSVersionTable'
)
$script:SnipeitParameterDefaultExcludeSet = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]@(
        'id', 'url', 'apiKey', 'Session', 'Debug', 'Verbose', 'RequestType', 'customfields', 'NormalizeIdentity',
        'ErrorAction', 'WarningAction', 'InformationAction', 'ErrorVariable', 'WarningVariable', 'InformationVariable',
        'OutVariable', 'OutBuffer', 'PipelineVariable', 'WhatIf', 'Confirm', 'ProgressAction',
        'PID', 'Host', 'Profile', 'Error', 'ExecutionContext', 'PSBoundParameters',
        'MyInvocation', 'PSScriptRoot', 'PSCommandPath', 'PSVersionTable'
    ),
    [System.StringComparer]::OrdinalIgnoreCase
)

function Copy-DefaultValue {
    param($Value)

    if ($Value -is [hashtable]) {
        $copy = @{}
        foreach ($entry in $Value.GetEnumerator()) {
            $copy[$entry.Key] = Copy-DefaultValue -Value $entry.Value
        }
        return $copy
    }

    if ($Value -is [System.Collections.IDictionary]) {
        $copy = if ($Value -is [System.Collections.Specialized.OrderedDictionary]) {
            [ordered]@{}
        }
        else {
            @{}
        }
        foreach ($entry in $Value.GetEnumerator()) {
            $copy[$entry.Key] = Copy-DefaultValue -Value $entry.Value
        }
        return $copy
    }

    if ($Value -is [array] -and $Value.Rank -eq 1) {
        $elementType = $Value.GetType().GetElementType()
        $copy = [array]::CreateInstance($elementType, $Value.Length)
        for ($i = 0; $i -lt $Value.Length; $i++) {
            $copy.SetValue((Copy-DefaultValue -Value $Value.GetValue($i)), $i)
        }
        return ,$copy
    }

    if ($Value -is [System.Collections.IList]) {
        $copy = [System.Collections.Generic.List[object]]::new($Value.Count)
        for ($i = 0; $i -lt $Value.Count; $i++) {
            $copy.Add((Copy-DefaultValue -Value $Value[$i]))
        }
        return ,$copy
    }

    return $Value
}

function Get-ParameterValue {
    <#
    .SYNOPSIS
    Get effective parameter values from explicit bound parameters and declared non-empty parameter defaults.

    .DESCRIPTION
    Unlike $PSBoundParameters, the hashtable returned from Get-ParameterValue includes non-empty constant
    parameter default values declared on the calling command AST without relying on dot-sourcing or caller
    scope variable inspection. Default values matching the parameter type's implied default (empty string,
    zero, false, or null) are omitted unless explicitly bound.

    .PARAMETER Command
    Calling command metadata ($MyInvocation.MyCommand) used to inspect declared parameters and constant defaults.

    .PARAMETER Parameters
    Explicit parameter metadata dictionary used when invoking without CommandInfo metadata.

    .PARAMETER BoundParameters
    Caller $PSBoundParameters dictionary containing explicitly supplied arguments.

    .PARAMETER DefaultValues
    Optional explicit dictionary of parameter defaults for callers not using AST default extraction.

    .PARAMETER DefaultExcludeParameter
    Parameter names to omit from the returned hashtable.

    .OUTPUTS
    System.Collections.Hashtable

    .EXAMPLE
    $Parameters = Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters
    #>
    [CmdletBinding(DefaultParameterSetName = 'ByCommand')]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory = $true, ParameterSetName = 'ByCommand')]
        [System.Management.Automation.CommandInfo]$Command,

        [Parameter(Mandatory = $true, ParameterSetName = 'ByParameters')]
        [AllowEmptyCollection()]
        [System.Collections.IDictionary]$Parameters,

        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [System.Collections.IDictionary]$BoundParameters,

        [System.Collections.IDictionary]$DefaultValues,

        [string[]]$DefaultExcludeParameter = @('id', 'url', 'apiKey', 'Session', 'Debug', 'Verbose', 'RequestType', 'customfields')
    )

    if (-not $PSBoundParameters.ContainsKey('DefaultExcludeParameter')) {
        $excludeLookup = $script:SnipeitParameterDefaultExcludeSet
    }
    else {
        $excludeLookup = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        [void]$excludeLookup.Add('Session')
        [void]$excludeLookup.Add('NormalizeIdentity')
        foreach ($item in $DefaultExcludeParameter) { [void]$excludeLookup.Add($item) }
        foreach ($item in $script:SnipeitParameterCommonParams) { [void]$excludeLookup.Add($item) }
    }

    $targetParameters = $Parameters
    $cachedEntry = $null
    $declaredDefaults = @{}

    if ($PSCmdlet.ParameterSetName -eq 'ByCommand') {
        $resolvedCommand = $Command
        while ($resolvedCommand -is [System.Management.Automation.AliasInfo] -and $null -ne $resolvedCommand.ResolvedCommand) {
            $resolvedCommand = $resolvedCommand.ResolvedCommand
        }

        $targetParameters = $resolvedCommand.Parameters
        $commandScriptBlock = if ($resolvedCommand.PSObject.Properties['ScriptBlock']) { $resolvedCommand.ScriptBlock } else { $null }
        if ($null -ne $commandScriptBlock) {
            [hashtable]$cached = $null
            if (-not $script:SnipeitParameterDefaultCache.TryGetValue($commandScriptBlock, [ref]$cached)) {
                $rawComputed = @{}
                $coercedDefaults = @{}
                $validKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                if ($null -ne $targetParameters) {
                    foreach ($paramKey in $targetParameters.Keys) {
                        [void]$validKeys.Add($paramKey)
                    }
                }

                $ast = $commandScriptBlock.Ast
                $paramAsts = if ($ast -is [System.Management.Automation.Language.FunctionDefinitionAst]) {
                    if ($null -ne $ast.Body -and $null -ne $ast.Body.ParamBlock) {
                        $ast.Body.ParamBlock.Parameters
                    }
                    elseif ($null -ne $ast.Parameters) {
                        $ast.Parameters
                    }
                    else {
                        @()
                    }
                }
                elseif ($ast -is [System.Management.Automation.Language.ScriptBlockAst] -and $null -ne $ast.ParamBlock) {
                    $ast.ParamBlock.Parameters
                }
                else {
                    @()
                }

                foreach ($paramAst in $paramAsts) {
                    if ($null -eq $paramAst.DefaultValue) {
                        continue
                    }
                    $paramName = $paramAst.Name.VariablePath.UserPath
                    try {
                        $defaultVal = $paramAst.DefaultValue.SafeGetValue()
                        if ($null -ne $defaultVal) {
                            $rawComputed[$paramName] = $defaultVal
                            $paramMeta = if ($null -ne $targetParameters -and $targetParameters.ContainsKey($paramName)) { $targetParameters[$paramName] } else { $null }
                            $paramType = if ($null -ne $paramMeta -and $paramMeta.PSObject.Properties['ParameterType']) { $paramMeta.ParameterType } else { $null }
                            $isMutable = ($defaultVal -is [hashtable]) -or ($defaultVal -is [array]) -or ($defaultVal -is [System.Collections.IDictionary]) -or ($defaultVal -is [System.Collections.IList])
                            if ($isMutable) {
                                $probeVal = Copy-DefaultValue -Value $defaultVal
                            }
                            else {
                                $probeVal = $defaultVal
                            }
                            if ($null -ne $paramType -and -not ($probeVal -is $paramType)) {
                                try {
                                    $probeVal = [System.Management.Automation.LanguagePrimitives]::ConvertTo($probeVal, $paramType)
                                }
                                catch {
                                    Write-Debug "Could not coerce default for parameter '$paramName' to $($paramType.FullName): $_"
                                }
                            }
                            $isImplied = if ($null -eq $probeVal) {
                                $true
                            }
                            elseif ($probeVal -is [array]) {
                                $probeVal.Count -eq 0
                            }
                            elseif ($null -ne $paramType) {
                                $probeVal -eq ($null -as $paramType)
                            }
                            else {
                                $false
                            }
                            if (-not $isImplied) {
                                if ($probeVal -is [System.Management.Automation.SwitchParameter]) {
                                    $probeVal = $probeVal.IsPresent
                                }
                                $needsCopy = $isMutable -or ($probeVal -is [System.Collections.IDictionary]) -or ($probeVal -is [System.Collections.IList])
                                if ($needsCopy) {
                                    $storedValue = $defaultVal
                                }
                                else {
                                    $storedValue = $probeVal
                                }
                                $coercedDefaults[$paramName] = @{
                                    Value     = $storedValue
                                    ParamType = $paramType
                                    IsMutable = $needsCopy
                                }
                            }
                        }
                    }
                    catch {
                        Write-Debug "Skipping non-constant default for parameter '$paramName': $_"
                    }
                }

                $entryToCache = @{
                    ValidKeys       = $validKeys
                    RawDefaults     = $rawComputed
                    CoercedDefaults = $coercedDefaults
                }

                [System.Threading.Monitor]::Enter($script:SnipeitParameterDefaultCacheSyncRoot)
                try {
                    if (-not $script:SnipeitParameterDefaultCache.TryGetValue($commandScriptBlock, [ref]$cached)) {
                        $script:SnipeitParameterDefaultCache.Add($commandScriptBlock, $entryToCache)
                        $cached = $entryToCache
                    }
                }
                finally {
                    [System.Threading.Monitor]::Exit($script:SnipeitParameterDefaultCacheSyncRoot)
                }
            }
            $cachedEntry = $cached
            $declaredDefaults = $cached.RawDefaults
        }
    }

    if ($PSCmdlet.ParameterSetName -eq 'ByCommand' -and -not $PSBoundParameters.ContainsKey('DefaultValues') -and $null -ne $cachedEntry) {
        $ParameterValues = @{}
        if ($null -ne $BoundParameters -and $BoundParameters.Count -gt 0) {
            foreach ($entry in $BoundParameters.GetEnumerator()) {
                $key = $entry.Key
                if (-not $excludeLookup.Contains($key) -and $cachedEntry.ValidKeys.Contains($key)) {
                    $val = $entry.Value
                    if ($val -is [System.Management.Automation.SwitchParameter]) {
                        $val = $val.IsPresent
                    }
                    $ParameterValues[$key] = $val
                }
            }
        }
        if ($cachedEntry.CoercedDefaults.Count -gt 0) {
            foreach ($defEntry in $cachedEntry.CoercedDefaults.GetEnumerator()) {
                $key = $defEntry.Key
                if (-not $excludeLookup.Contains($key) -and -not $ParameterValues.ContainsKey($key)) {
                    $meta = $defEntry.Value
                    if ($meta.IsMutable) {
                        $val = Copy-DefaultValue -Value $meta.Value
                        if ($null -ne $meta.ParamType -and -not ($val -is $meta.ParamType)) {
                            try {
                                $val = [System.Management.Automation.LanguagePrimitives]::ConvertTo($val, $meta.ParamType)
                            }
                            catch {
                                Write-Debug "Could not coerce default for parameter '$key' to $($meta.ParamType.FullName): $_"
                            }
                        }
                        if ($val -is [System.Management.Automation.SwitchParameter]) {
                            $val = $val.IsPresent
                        }
                        $ParameterValues[$key] = $val
                    }
                    else {
                        $ParameterValues[$key] = $meta.Value
                    }
                }
            }
        }
        return $ParameterValues
    }

    $ParameterValues = @{}
    if ($null -ne $targetParameters) {
        $defaultHasContainsKey = $null -ne $DefaultValues -and $null -ne $DefaultValues.PSObject.Methods['ContainsKey']
        $boundHasContainsKey = $null -ne $BoundParameters -and $null -ne $BoundParameters.PSObject.Methods['ContainsKey']

        foreach ($parameter in $targetParameters.GetEnumerator()) {
            $key = $parameter.Key
            if (-not $excludeLookup.Contains($key)) {
                $inBoundParameters = if ($null -ne $BoundParameters) {
                    if ($boundHasContainsKey) { $BoundParameters.ContainsKey($key) } else { $BoundParameters.Contains($key) }
                }
                else {
                    $false
                }
                if ($inBoundParameters) {
                    $ParameterValues[$key] = $BoundParameters[$key]
                    continue
                }

                $hasDefault = $false
                $fromCache = $false
                $defaultCandidate = $null
                $inDefaultValues = if ($null -ne $DefaultValues) {
                    if ($defaultHasContainsKey) { $DefaultValues.ContainsKey($key) } else { $DefaultValues.Contains($key) }
                }
                else {
                    $false
                }

                if ($inDefaultValues) {
                    $hasDefault = $true
                    $defaultCandidate = $DefaultValues[$key]
                }
                elseif ($declaredDefaults.ContainsKey($key)) {
                    $hasDefault = $true
                    $fromCache = $true
                    $defaultCandidate = $declaredDefaults[$key]
                }

                if ($hasDefault -and $null -ne $defaultCandidate) {
                    if ($fromCache -and ($defaultCandidate -is [hashtable] -or $defaultCandidate -is [array])) {
                        $defaultCandidate = Copy-DefaultValue -Value $defaultCandidate
                    }

                    $paramType = if ($null -ne $parameter.Value -and $parameter.Value.PSObject.Properties['ParameterType']) {
                        $parameter.Value.ParameterType
                    }
                    else {
                        $null
                    }
                    if ($null -ne $paramType -and -not ($defaultCandidate -is $paramType)) {
                        try {
                            $defaultCandidate = [System.Management.Automation.LanguagePrimitives]::ConvertTo($defaultCandidate, $paramType)
                        }
                        catch {
                            Write-Debug "Could not coerce default for parameter '$key' to $($paramType.FullName): $_"
                        }
                    }

                    $isImpliedDefault = if ($null -eq $defaultCandidate) {
                        $true
                    }
                    elseif ($defaultCandidate -is [array]) {
                        $defaultCandidate.Count -eq 0
                    }
                    elseif ($null -ne $paramType) {
                        $defaultCandidate -eq ($null -as $paramType)
                    }
                    else {
                        $false
                    }
                    if (-not $isImpliedDefault) {
                        $ParameterValues[$key] = $defaultCandidate
                    }
                }
            }
        }
    }

    foreach ($key in @($ParameterValues.Keys)) {
        if ($ParameterValues[$key] -is [System.Management.Automation.SwitchParameter]) {
            $ParameterValues[$key] = $ParameterValues[$key].IsPresent
        }
    }

    return $ParameterValues
}
