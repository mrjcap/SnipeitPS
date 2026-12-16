class SnipeitCompleterHelper {
    static [object] ResolveBoundSession([System.Collections.IDictionary]$fakeBoundParameters) {
        if ($null -ne $fakeBoundParameters -and $fakeBoundParameters.Contains('Session')) {
            return $fakeBoundParameters['Session']
        }
        return $null
    }

    static [string] ComputeSha256Hex([string]$value) {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($value)
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $hex = ''
        try {
            $hashBytes = $sha.ComputeHash($bytes)
            $hex = [System.BitConverter]::ToString($hashBytes).Replace('-', '').ToLowerInvariant()
        }
        finally {
            [System.Array]::Clear($bytes, 0, $bytes.Length)
            $sha.Dispose()
        }
        return $hex
    }

    static [string] ComputeUrlScope([object]$url) {
        $rawUrl = [string]$url
        if ([string]::IsNullOrWhiteSpace($rawUrl)) {
            return 'default'
        }
        $trimmed = $rawUrl.Trim()
        $parsedUri = $null
        if ([System.Uri]::TryCreate($trimmed, [System.UriKind]::Absolute, [ref]$parsedUri)) {
            $origin = "$($parsedUri.Scheme.ToLowerInvariant())://$($parsedUri.Authority.ToLowerInvariant())"
            $pathPart = $parsedUri.AbsolutePath.TrimEnd('/')
            $canonical = "$origin$pathPart$($parsedUri.Query)"
            $urlHash = [SnipeitCompleterHelper]::ComputeSha256Hex($canonical)
            return "$origin|$urlHash"
        }
        $fallback = $trimmed.TrimEnd('/')
        $fallbackHash = [SnipeitCompleterHelper]::ComputeSha256Hex($fallback)
        return "raw|$fallbackHash"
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
            }
            else {
                $plain = [string]$tokenSource
            }
            if (-not [string]::IsNullOrWhiteSpace($plain)) {
                $fingerprint = [SnipeitCompleterHelper]::ComputeSha256Hex($plain)
            }
        }
        finally {
            if ($bstr -ne [System.IntPtr]::Zero) {
                [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
            }
        }
        return $fingerprint
    }

    static [hashtable] ExtractSessionIdentity([object]$sessionObj) {
        $resolvedUrl = $null
        $resolvedToken = $null
        if ($sessionObj -is [System.Collections.IDictionary]) {
            $hasContainsKey = $null -ne $sessionObj.PSObject.Methods['ContainsKey']
            $sessionLock = if ($null -ne $sessionObj.PSObject.Properties['SyncRoot'] -and $null -ne $sessionObj.SyncRoot) { $sessionObj.SyncRoot } else { $sessionObj }
            $baseUrl = $null
            $baseKey = $null
            $legUrl = $null
            $legKey = $null
            [System.Threading.Monitor]::Enter($sessionLock)
            try {
                if (($hasContainsKey -and $sessionObj.ContainsKey('url')) -or (-not $hasContainsKey -and $sessionObj.Contains('url'))) { $baseUrl = $sessionObj['url'] }
                if (($hasContainsKey -and $sessionObj.ContainsKey('apiKey')) -or (-not $hasContainsKey -and $sessionObj.Contains('apiKey'))) { $baseKey = $sessionObj['apiKey'] }
                if (($hasContainsKey -and $sessionObj.ContainsKey('legacyUrl')) -or (-not $hasContainsKey -and $sessionObj.Contains('legacyUrl'))) { $legUrl = $sessionObj['legacyUrl'] }
                if (($hasContainsKey -and $sessionObj.ContainsKey('legacyApiKey')) -or (-not $hasContainsKey -and $sessionObj.Contains('legacyApiKey'))) { $legKey = $sessionObj['legacyApiKey'] }
            }
            finally {
                [System.Threading.Monitor]::Exit($sessionLock)
            }
            $hasLegUrl = $null -ne $legUrl -and -not [string]::IsNullOrWhiteSpace([string]$legUrl)
            $hasLegKey = $null -ne $legKey -and (
                ($legKey -is [System.Security.SecureString] -and $legKey.Length -gt 0) -or
                ($legKey -isnot [System.Security.SecureString] -and -not [string]::IsNullOrWhiteSpace([string]$legKey))
            )
            $resolvedUrl = if ($hasLegUrl) { $legUrl } else { $baseUrl }
            if ($hasLegKey) {
                $resolvedToken = $legKey
            }
            elseif ($hasLegUrl) {
                $matchesBase = $false
                if ($null -ne $baseUrl -and -not [string]::IsNullOrWhiteSpace([string]$baseUrl)) {
                    $parsedLeg = $null
                    $parsedBase = $null
                    if ([System.Uri]::TryCreate(([string]$legUrl).Trim(), [System.UriKind]::Absolute, [ref]$parsedLeg) -and
                        [System.Uri]::TryCreate(([string]$baseUrl).Trim(), [System.UriKind]::Absolute, [ref]$parsedBase)) {
                        $legOrigin = "$($parsedLeg.Scheme.ToLowerInvariant())://$($parsedLeg.Authority.ToLowerInvariant())"
                        $baseOrigin = "$($parsedBase.Scheme.ToLowerInvariant())://$($parsedBase.Authority.ToLowerInvariant())"
                        $legPath = $parsedLeg.AbsolutePath.TrimEnd('/')
                        $basePath = $parsedBase.AbsolutePath.TrimEnd('/')
                        $matchesBase = $legOrigin.Equals($baseOrigin, [System.StringComparison]::OrdinalIgnoreCase) -and
                            $legPath.Equals($basePath, [System.StringComparison]::Ordinal)
                    }
                }
                $resolvedToken = if ($matchesBase) { $baseKey } else { $null }
            }
            else {
                $resolvedToken = $baseKey
            }
        }
        elseif ($null -ne $sessionObj) {
            $resolvedUrl = $sessionObj.Url
            $resolvedToken = $sessionObj.ApiKey
        }
        return @{ Url = $resolvedUrl; Token = $resolvedToken }
    }

    static [string] ResolveCacheScope([object]$boundSession, [System.Management.Automation.PSModuleInfo]$module) {
        $url = $null
        $tokenSource = $null
        if ($null -ne $boundSession) {
            $sessionInfo = [SnipeitCompleterHelper]::ExtractSessionIdentity($boundSession)
            $url = $sessionInfo['Url']
            $tokenSource = $sessionInfo['Token']
        }
        elseif ($null -ne $module) {
            $sessionInfo = & $module {
                [SnipeitCompleterHelper]::ExtractSessionIdentity($script:SnipeitPSSession)
            }
            if ($null -ne $sessionInfo) {
                $url = $sessionInfo['Url']
                $tokenSource = $sessionInfo['Token']
            }
        }
        $urlScope = [SnipeitCompleterHelper]::ComputeUrlScope($url)
        $credFingerprint = [SnipeitCompleterHelper]::ComputeCredentialFingerprint($tokenSource)
        return "$urlScope|$credFingerprint"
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
        $pinnedSession = $boundSession
        if ($null -ne $module) {
            try {
                if ($null -ne $boundSession) {
                    $pinnedSession = & $module { param($s) Resolve-SnipeitPinnedSession -Session $s -RequireCredentials } $boundSession
                }
                else {
                    $pinnedSession = & $module { Resolve-SnipeitPinnedSession -RequireCredentials }
                }
            }
            catch {
                return [System.Collections.Generic.List[System.Management.Automation.CompletionResult]]::new()
            }
        }
        if ($null -eq $pinnedSession) {
            return [System.Collections.Generic.List[System.Management.Automation.CompletionResult]]::new()
        }
        $scope = [SnipeitCompleterHelper]::ResolveCacheScope($pinnedSession, $module)
        $scopedCacheKey = "$scope|$cacheKey"

        $effectiveFetcher = $fetcher
        if ($null -ne $module) {
            $moduleBound = $module.NewBoundScriptBlock($fetcher)
            $effectiveFetcher = { & $moduleBound $pinnedSession }.GetNewClosure()
        }
        elseif ($null -ne $pinnedSession) {
            $localFetcher = $fetcher
            $effectiveFetcher = { & $localFetcher $pinnedSession }.GetNewClosure()
        }

        $cacheType = [type]'SnipeitCache'
        $items = $cacheType::GetOrAdd($scopedCacheKey, $ttl, $effectiveFetcher)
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
                }
                catch { @() }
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
                }
                catch { @() }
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
                }
                catch { @() }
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
                }
                catch { @() }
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
                }
                catch { @() }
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
                }
                catch { @() }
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
                }
                catch { @() }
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
                }
                catch { @() }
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
                }
                catch { @() }
            }, $wordToComplete, {
                param($i, $w) [string]$i.username -like "*$w*"
            }, {
                param($i) if ($i.username) { "$($i.name) ($($i.username))" } else { [string]$i.name }
            }, $fakeBoundParameters)
    }
}
