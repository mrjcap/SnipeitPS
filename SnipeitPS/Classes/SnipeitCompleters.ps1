class SnipeitCompleterHelper {
    static [object] ResolveBoundSession([System.Collections.IDictionary]$fakeBoundParameters) {
        if ($null -ne $fakeBoundParameters -and $fakeBoundParameters.Contains('Session')) {
            return $fakeBoundParameters['Session']
        }
        return $null
    }

    static [string] ResolveCacheScope([object]$boundSession, [System.Management.Automation.PSModuleInfo]$module) {
        $url = $null
        if ($null -ne $boundSession) {
            $url = if ($boundSession -is [System.Collections.IDictionary]) { $boundSession['url'] } else { $boundSession.Url }
        } elseif ($null -ne $module) {
            $url = & $module {
                if ($script:SnipeitPSSession -is [System.Collections.IDictionary]) {
                    $script:SnipeitPSSession['url']
                } elseif ($null -ne $script:SnipeitPSSession) {
                    $script:SnipeitPSSession.Url
                }
            }
        }
        if ([string]::IsNullOrWhiteSpace([string]$url)) {
            return 'default'
        }
        return ([string]$url).TrimEnd('/').ToLowerInvariant()
    }

    static [System.Collections.Generic.List[System.Management.Automation.CompletionResult]] Complete(
        [string]$cacheKey,
        [int]$ttl,
        [scriptblock]$fetcher,
        [string]$wordToComplete) {
        return [SnipeitCompleterHelper]::Complete($cacheKey, $ttl, $fetcher, $wordToComplete, $null, $null, $null)
    }

    static [System.Collections.Generic.List[System.Management.Automation.CompletionResult]] Complete(
        [string]$cacheKey,
        [int]$ttl,
        [scriptblock]$fetcher,
        [string]$wordToComplete,
        [scriptblock]$extraFilter,
        [scriptblock]$labelBuilder) {
        return [SnipeitCompleterHelper]::Complete($cacheKey, $ttl, $fetcher, $wordToComplete, $extraFilter, $labelBuilder, $null)
    }

    static [System.Collections.Generic.List[System.Management.Automation.CompletionResult]] Complete(
        [string]$cacheKey,
        [int]$ttl,
        [scriptblock]$fetcher,
        [string]$wordToComplete,
        [scriptblock]$extraFilter,
        [scriptblock]$labelBuilder,
        [System.Collections.IDictionary]$fakeBoundParameters) {
        $module = Get-Module -Name SnipeitPS
        $boundSession = [SnipeitCompleterHelper]::ResolveBoundSession($fakeBoundParameters)
        $scope = [SnipeitCompleterHelper]::ResolveCacheScope($boundSession, $module)
        $scopedCacheKey = "$scope|$cacheKey"

        $effectiveFetcher = $fetcher
        if ($null -ne $module) {
            $moduleBound = $module.NewBoundScriptBlock($fetcher)
            $effectiveFetcher = { & $moduleBound $boundSession }.GetNewClosure()
        } elseif ($null -ne $boundSession) {
            $localFetcher = $fetcher
            $effectiveFetcher = { & $localFetcher $boundSession }.GetNewClosure()
        }

        $items = [SnipeitCache]::GetOrAdd($scopedCacheKey, $ttl, $effectiveFetcher)
        $results = [System.Collections.Generic.List[System.Management.Automation.CompletionResult]]::new()
        if ($null -ne $items) {
            foreach ($item in $items) {
                $id = [string]$item.id
                $name = [string]$item.name
                $matched = ($name -like "*$wordToComplete*" -or $id -like "$wordToComplete*")
                if (-not $matched -and $null -ne $extraFilter) {
                    $matched = & $extraFilter $item $wordToComplete
                }
                if ($matched) {
                    $label = if ($null -ne $labelBuilder) { & $labelBuilder $item } else { $name }
                    $results.Add([System.Management.Automation.CompletionResult]::new(
                        $id,
                        "$id ($label)",
                        [System.Management.Automation.CompletionResultType]::ParameterValue,
                        "$label (ID: $id)"
                    ))
                }
            }
        }
        return $results
    }
}

class SnipeitModelCompleter : System.Management.Automation.IArgumentCompleter {
    [System.Collections.Generic.IEnumerable[System.Management.Automation.CompletionResult]] CompleteArgument(
        [string]$commandName, [string]$parameterName, [string]$wordToComplete,
        [System.Management.Automation.Language.CommandAst]$commandAst, [System.Collections.IDictionary]$fakeBoundParameters) {
        return [SnipeitCompleterHelper]::Complete('Models', 300, {
            param($s)
            try {
                $p = @{ all = $true; ErrorAction = 'SilentlyContinue' }
                if ($null -ne $s) { $p['Session'] = $s }
                Get-SnipeitModel @p
            } catch { @() }
        }, $wordToComplete, $null, $null, $fakeBoundParameters)
    }
}

class SnipeitStatusCompleter : System.Management.Automation.IArgumentCompleter {
    [System.Collections.Generic.IEnumerable[System.Management.Automation.CompletionResult]] CompleteArgument(
        [string]$commandName, [string]$parameterName, [string]$wordToComplete,
        [System.Management.Automation.Language.CommandAst]$commandAst, [System.Collections.IDictionary]$fakeBoundParameters) {
        return [SnipeitCompleterHelper]::Complete('Statuses', 300, {
            param($s)
            try {
                $p = @{ all = $true; ErrorAction = 'SilentlyContinue' }
                if ($null -ne $s) { $p['Session'] = $s }
                Get-SnipeitStatus @p
            } catch { @() }
        }, $wordToComplete, $null, {
            param($i) if ($i.type) { "$($i.name) [$($i.type)]" } else { [string]$i.name }
        }, $fakeBoundParameters)
    }
}

class SnipeitCategoryCompleter : System.Management.Automation.IArgumentCompleter {
    [System.Collections.Generic.IEnumerable[System.Management.Automation.CompletionResult]] CompleteArgument(
        [string]$commandName, [string]$parameterName, [string]$wordToComplete,
        [System.Management.Automation.Language.CommandAst]$commandAst, [System.Collections.IDictionary]$fakeBoundParameters) {
        return [SnipeitCompleterHelper]::Complete('Categories', 300, {
            param($s)
            try {
                $p = @{ all = $true; ErrorAction = 'SilentlyContinue' }
                if ($null -ne $s) { $p['Session'] = $s }
                Get-SnipeitCategory @p
            } catch { @() }
        }, $wordToComplete, $null, {
            param($i) if ($i.category_type) { "$($i.name) [$($i.category_type)]" } else { [string]$i.name }
        }, $fakeBoundParameters)
    }
}

class SnipeitLocationCompleter : System.Management.Automation.IArgumentCompleter {
    [System.Collections.Generic.IEnumerable[System.Management.Automation.CompletionResult]] CompleteArgument(
        [string]$commandName, [string]$parameterName, [string]$wordToComplete,
        [System.Management.Automation.Language.CommandAst]$commandAst, [System.Collections.IDictionary]$fakeBoundParameters) {
        return [SnipeitCompleterHelper]::Complete('Locations', 300, {
            param($s)
            try {
                $p = @{ all = $true; ErrorAction = 'SilentlyContinue' }
                if ($null -ne $s) { $p['Session'] = $s }
                Get-SnipeitLocation @p
            } catch { @() }
        }, $wordToComplete, $null, $null, $fakeBoundParameters)
    }
}

class SnipeitCompanyCompleter : System.Management.Automation.IArgumentCompleter {
    [System.Collections.Generic.IEnumerable[System.Management.Automation.CompletionResult]] CompleteArgument(
        [string]$commandName, [string]$parameterName, [string]$wordToComplete,
        [System.Management.Automation.Language.CommandAst]$commandAst, [System.Collections.IDictionary]$fakeBoundParameters) {
        return [SnipeitCompleterHelper]::Complete('Companies', 300, {
            param($s)
            try {
                $p = @{ all = $true; ErrorAction = 'SilentlyContinue' }
                if ($null -ne $s) { $p['Session'] = $s }
                Get-SnipeitCompany @p
            } catch { @() }
        }, $wordToComplete, $null, $null, $fakeBoundParameters)
    }
}

class SnipeitSupplierCompleter : System.Management.Automation.IArgumentCompleter {
    [System.Collections.Generic.IEnumerable[System.Management.Automation.CompletionResult]] CompleteArgument(
        [string]$commandName, [string]$parameterName, [string]$wordToComplete,
        [System.Management.Automation.Language.CommandAst]$commandAst, [System.Collections.IDictionary]$fakeBoundParameters) {
        return [SnipeitCompleterHelper]::Complete('Suppliers', 300, {
            param($s)
            try {
                $p = @{ all = $true; ErrorAction = 'SilentlyContinue' }
                if ($null -ne $s) { $p['Session'] = $s }
                Get-SnipeitSupplier @p
            } catch { @() }
        }, $wordToComplete, $null, $null, $fakeBoundParameters)
    }
}

class SnipeitDepartmentCompleter : System.Management.Automation.IArgumentCompleter {
    [System.Collections.Generic.IEnumerable[System.Management.Automation.CompletionResult]] CompleteArgument(
        [string]$commandName, [string]$parameterName, [string]$wordToComplete,
        [System.Management.Automation.Language.CommandAst]$commandAst, [System.Collections.IDictionary]$fakeBoundParameters) {
        return [SnipeitCompleterHelper]::Complete('Departments', 300, {
            param($s)
            try {
                $p = @{ all = $true; ErrorAction = 'SilentlyContinue' }
                if ($null -ne $s) { $p['Session'] = $s }
                Get-SnipeitDepartment @p
            } catch { @() }
        }, $wordToComplete, $null, $null, $fakeBoundParameters)
    }
}

class SnipeitManufacturerCompleter : System.Management.Automation.IArgumentCompleter {
    [System.Collections.Generic.IEnumerable[System.Management.Automation.CompletionResult]] CompleteArgument(
        [string]$commandName, [string]$parameterName, [string]$wordToComplete,
        [System.Management.Automation.Language.CommandAst]$commandAst, [System.Collections.IDictionary]$fakeBoundParameters) {
        return [SnipeitCompleterHelper]::Complete('Manufacturers', 300, {
            param($s)
            try {
                $p = @{ all = $true; ErrorAction = 'SilentlyContinue' }
                if ($null -ne $s) { $p['Session'] = $s }
                Get-SnipeitManufacturer @p
            } catch { @() }
        }, $wordToComplete, $null, $null, $fakeBoundParameters)
    }
}

class SnipeitUserCompleter : System.Management.Automation.IArgumentCompleter {
    [System.Collections.Generic.IEnumerable[System.Management.Automation.CompletionResult]] CompleteArgument(
        [string]$commandName, [string]$parameterName, [string]$wordToComplete,
        [System.Management.Automation.Language.CommandAst]$commandAst, [System.Collections.IDictionary]$fakeBoundParameters) {
        return [SnipeitCompleterHelper]::Complete('Users', 300, {
            param($s)
            try {
                $p = @{ all = $true; ErrorAction = 'SilentlyContinue' }
                if ($null -ne $s) { $p['Session'] = $s }
                Get-SnipeitUser @p
            } catch { @() }
        }, $wordToComplete, {
            param($i, $w) [string]$i.username -like "*$w*"
        }, {
            param($i) if ($i.username) { "$($i.name) ($($i.username))" } else { [string]$i.name }
        }, $fakeBoundParameters)
    }
}
