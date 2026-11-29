class SnipeitCompleterHelper {
    static [object] ResolveBoundSession([System.Collections.IDictionary]$fakeBoundParameters) {
        if ($null -ne $fakeBoundParameters -and $fakeBoundParameters.Contains('Session')) {
            return $fakeBoundParameters['Session']
        }
        return $null
    }

    static [string] ComputeCredentialFingerprint([object]$tokenSource) {
        if ($null -eq $tokenSource) {
            return 'anon'
        }
        $fingerprint = 'anon'
        $bstr = [System.IntPtr]::Zero
        try {
            $plain = $null
            if ($tokenSource -is [System.Security.SecureString]) {
                $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($tokenSource)
                $plain = [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
            } else {
                $plain = [string]$tokenSource
            }
            if (-not [string]::IsNullOrWhiteSpace($plain)) {
                $bytes = [System.Text.Encoding]::UTF8.GetBytes($plain)
                $sha = [System.Security.Cryptography.SHA256]::Create()
                try {
                    $hashBytes = $sha.ComputeHash($bytes)
                    $fingerprint = [System.BitConverter]::ToString($hashBytes).Replace('-', '').ToLowerInvariant()
                } finally {
                    [System.Array]::Clear($bytes, 0, $bytes.Length)
                    $sha.Dispose()
                }
            }
        } finally {
            if ($bstr -ne [System.IntPtr]::Zero) {
                [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
            }
        }
        return $fingerprint
    }

    static [string] ResolveCacheScope([object]$boundSession, [System.Management.Automation.PSModuleInfo]$module) {
        $url = $null
        $tokenSource = $null
        if ($null -ne $boundSession) {
            if ($boundSession -is [System.Collections.IDictionary]) {
                $url = $boundSession['url']
                $tokenSource = $boundSession['apiKey']
            } else {
                $url = $boundSession.Url
                $tokenSource = $boundSession.ApiKey
            }
        } elseif ($null -ne $module) {
            $sessionInfo = & $module {
                if ($script:SnipeitPSSession -is [System.Collections.IDictionary]) {
                    @{ Url = $script:SnipeitPSSession['url']; Token = $script:SnipeitPSSession['apiKey'] }
                } elseif ($null -ne $script:SnipeitPSSession) {
                    @{ Url = $script:SnipeitPSSession.Url; Token = $script:SnipeitPSSession.ApiKey }
                }
            }
            if ($null -ne $sessionInfo) {
                $url = $sessionInfo['Url']
                $tokenSource = $sessionInfo['Token']
            }
        }
        $normalizedUrl = if ([string]::IsNullOrWhiteSpace([string]$url)) {
            'default'
        } else {
            ([string]$url).TrimEnd('/').ToLowerInvariant()
        }
        $credFingerprint = [SnipeitCompleterHelper]::ComputeCredentialFingerprint($tokenSource)
        return "$normalizedUrl|$credFingerprint"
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
