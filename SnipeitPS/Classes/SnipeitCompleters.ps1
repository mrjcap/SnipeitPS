class SnipeitCompleterHelper {
    static [int]$MaxUrlScopeCacheEntries = 64
    hidden static [type]$FastRuntimeCache = $null
    hidden static [System.Collections.Concurrent.ConcurrentDictionary[string, string]]$UrlScopeCache = [System.Collections.Concurrent.ConcurrentDictionary[string, string]]::new([System.StringComparer]::Ordinal)
    hidden static [System.Runtime.CompilerServices.ConditionalWeakTable[System.Security.SecureString, string]]$SecureFingerprintCache = [System.Runtime.CompilerServices.ConditionalWeakTable[System.Security.SecureString, string]]::new()
    hidden static [object]$SecureFingerprintLock = [object]::new()
    hidden static [System.Threading.ThreadLocal[System.Security.Cryptography.SHA256]]$ThreadSha256 = [System.Threading.ThreadLocal[System.Security.Cryptography.SHA256]]::new()
    hidden static [scriptblock]$StatusLabelBuilder = {
        param($i) if ($i.type) { "$($i.name) [$($i.type)]" } else { [string]$i.name }
    }
    hidden static [scriptblock]$CategoryLabelBuilder = {
        param($i) if ($i.category_type) { "$($i.name) [$($i.category_type)]" } else { [string]$i.name }
    }
    hidden static [scriptblock]$UserExtraFilter = {
        param($i, $w) [string]$i.username -like "*$w*"
    }
    hidden static [scriptblock]$UserLabelBuilder = {
        param($i) if ($i.username) { "$($i.name) ($($i.username))" } else { [string]$i.name }
    }

    static [void] ClearCaches() {
        [SnipeitCompleterHelper]::UrlScopeCache.Clear()
        $ft = [SnipeitCompleterHelper]::FastRuntimeCache
        if ($null -eq $ft) { $ft = 'SnipeitPSInternal.FastRuntime' -as [type] }
        if ($null -ne $ft) {
            $ft::ClearScopeCaches()
        }
    }

    hidden static [type] ResolveFastRuntime([System.Management.Automation.PSModuleInfo]$module, [int]$itemCount) {
        if ([System.Environment]::GetEnvironmentVariable('SNIPEITPS_DISABLE_ACCELERATOR') -eq '1') {
            return $null
        }
        $ft = [SnipeitCompleterHelper]::FastRuntimeCache
        if ($null -ne $ft) {
            return $ft
        }
        $ft = 'SnipeitPSInternal.FastRuntime' -as [type]
        if ($null -eq $ft -and $null -ne $module -and $itemCount -gt 0) {
            $ft = & $module { param($c) Get-SnipeitFastRuntime -ItemCount $c } $itemCount
        }
        if ($null -ne $ft) {
            [SnipeitCompleterHelper]::FastRuntimeCache = $ft
        }
        return $ft
    }

    static [object] ResolveBoundSession([System.Collections.IDictionary]$fakeBoundParameters) {
        if ($null -ne $fakeBoundParameters -and $fakeBoundParameters.Contains('Session')) {
            return $fakeBoundParameters['Session']
        }
        return $null
    }

    static [string] ComputeSha256Hex([string]$value) {
        $fastRuntime = [SnipeitCompleterHelper]::ResolveFastRuntime($null, 0)
        if ($null -ne $fastRuntime) {
            return $fastRuntime::Sha256HexLower($value)
        }
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($value)
        $sha = [SnipeitCompleterHelper]::ThreadSha256.Value
        if ($null -eq $sha) {
            $sha = [System.Security.Cryptography.SHA256]::Create()
            [SnipeitCompleterHelper]::ThreadSha256.Value = $sha
        }
        $hex = ''
        try {
            $hashBytes = $sha.ComputeHash($bytes)
            $hex = [System.BitConverter]::ToString($hashBytes).Replace('-', '').ToLowerInvariant()
        }
        finally {
            [System.Array]::Clear($bytes, 0, $bytes.Length)
        }
        return $hex
    }

    static [string] ComputeUrlScope([object]$url) {
        $rawUrl = [string]$url
        if ([string]::IsNullOrWhiteSpace($rawUrl)) {
            return 'default'
        }
        $fastRuntime = [SnipeitCompleterHelper]::ResolveFastRuntime($null, 0)
        if ($null -ne $fastRuntime) {
            return $fastRuntime::ComputeUrlScope($rawUrl, [SnipeitCompleterHelper]::MaxUrlScopeCacheEntries)
        }
        $cachedScope = $null
        if ([SnipeitCompleterHelper]::UrlScopeCache.TryGetValue($rawUrl, [ref]$cachedScope)) {
            return $cachedScope
        }
        $trimmed = $rawUrl.Trim()
        $parsedUri = $null
        $computed = $null
        if ([System.Uri]::TryCreate($trimmed, [System.UriKind]::Absolute, [ref]$parsedUri)) {
            $origin = "$($parsedUri.Scheme.ToLowerInvariant())://$($parsedUri.Authority.ToLowerInvariant())"
            $pathPart = $parsedUri.AbsolutePath.TrimEnd('/')
            $canonical = "$origin$pathPart$($parsedUri.Query)"
            $urlHash = [SnipeitCompleterHelper]::ComputeSha256Hex($canonical)
            $computed = "$origin|$urlHash"
        }
        else {
            $fallback = $trimmed.TrimEnd('/')
            $fallbackHash = [SnipeitCompleterHelper]::ComputeSha256Hex($fallback)
            $computed = "raw|$fallbackHash"
        }
        $cap = [SnipeitCompleterHelper]::MaxUrlScopeCacheEntries
        if ($cap -gt 0) {
            if ([SnipeitCompleterHelper]::UrlScopeCache.Count -ge $cap) {
                [SnipeitCompleterHelper]::UrlScopeCache.Clear()
            }
            [void][SnipeitCompleterHelper]::UrlScopeCache.TryAdd($rawUrl, $computed)
        }
        return $computed
    }

    static [string] ComputeCredentialFingerprint([object]$tokenSource) {
        if ($null -eq $tokenSource) {
            return 'anon'
        }
        $fastRuntime = [SnipeitCompleterHelper]::ResolveFastRuntime($null, 0)
        if ($null -ne $fastRuntime) {
            return $fastRuntime::ComputeCredentialFingerprint($tokenSource)
        }
        if ($tokenSource -is [System.Security.SecureString]) {
            if ($tokenSource.Length -eq 0) {
                return 'anon'
            }
            $isReadOnly = $tokenSource.IsReadOnly()
            if ($isReadOnly) {
                $cachedFp = $null
                if ([SnipeitCompleterHelper]::SecureFingerprintCache.TryGetValue($tokenSource, [ref]$cachedFp)) {
                    return $cachedFp
                }
            }
            $fingerprint = 'anon'
            $bstr = [System.IntPtr]::Zero
            try {
                $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($tokenSource)
                $plain = [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
                if (-not [string]::IsNullOrWhiteSpace($plain)) {
                    $fingerprint = [SnipeitCompleterHelper]::ComputeSha256Hex($plain)
                }
            }
            finally {
                if ($bstr -ne [System.IntPtr]::Zero) {
                    [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
                }
            }
            if ($isReadOnly) {
                [System.Threading.Monitor]::Enter([SnipeitCompleterHelper]::SecureFingerprintLock)
                try {
                    $existing = $null
                    if (-not [SnipeitCompleterHelper]::SecureFingerprintCache.TryGetValue($tokenSource, [ref]$existing)) {
                        [SnipeitCompleterHelper]::SecureFingerprintCache.Add($tokenSource, $fingerprint)
                    }
                }
                finally {
                    [System.Threading.Monitor]::Exit([SnipeitCompleterHelper]::SecureFingerprintLock)
                }
            }
            return $fingerprint
        }
        $plainStr = [string]$tokenSource
        if ([string]::IsNullOrWhiteSpace($plainStr)) {
            return 'anon'
        }
        return [SnipeitCompleterHelper]::ComputeSha256Hex($plainStr)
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
                    $legTrimmed = ([string]$legUrl).Trim()
                    $baseTrimmed = ([string]$baseUrl).Trim()
                    $parsedLeg = $null
                    $parsedBase = $null
                    $legSafe = ($legTrimmed -notmatch '@|\?|#|\\|%(?![0-9A-Fa-f]{2})|(?i)%(2e|2f|5c)') -and ($legTrimmed -notmatch '(^|/)\.\.?(/|$)')
                    $baseSafe = ($baseTrimmed -notmatch '@|\?|#|\\|%(?![0-9A-Fa-f]{2})|(?i)%(2e|2f|5c)') -and ($baseTrimmed -notmatch '(^|/)\.\.?(/|$)')
                    if ($legSafe -and $baseSafe -and
                        [System.Uri]::TryCreate($legTrimmed, [System.UriKind]::Absolute, [ref]$parsedLeg) -and
                        [System.Uri]::TryCreate($baseTrimmed, [System.UriKind]::Absolute, [ref]$parsedBase) -and
                        [string]::Equals($parsedLeg.Scheme, 'https', [System.StringComparison]::OrdinalIgnoreCase) -and
                        [string]::Equals($parsedBase.Scheme, 'https', [System.StringComparison]::OrdinalIgnoreCase)) {
                        $legOrigin = $parsedLeg.GetComponents([System.UriComponents]::SchemeAndServer, [System.UriFormat]::Unescaped)
                        $baseOrigin = $parsedBase.GetComponents([System.UriComponents]::SchemeAndServer, [System.UriFormat]::Unescaped)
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
            if ($boundSession -isnot [System.Collections.IDictionary]) {
                $url = $boundSession.Url
                $tokenSource = $boundSession.ApiKey
            }
            else {
                $sessionInfo = [SnipeitCompleterHelper]::ExtractSessionIdentity($boundSession)
                $url = $sessionInfo['Url']
                $tokenSource = $sessionInfo['Token']
            }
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
        $fastRuntime = [SnipeitCompleterHelper]::ResolveFastRuntime($null, 0)
        if ($null -ne $fastRuntime) {
            return $fastRuntime::ComputeCacheScope([string]$url, $tokenSource, [SnipeitCompleterHelper]::MaxUrlScopeCacheEntries)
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

        $cacheType = [type]'SnipeitCache'
        $items = $cacheType::TryGetValue($scopedCacheKey)
        if ($null -eq $items) {
            $effectiveFetcher = $fetcher
            if ($null -ne $module) {
                $moduleBound = $module.NewBoundScriptBlock($fetcher)
                $effectiveFetcher = { & $moduleBound $pinnedSession }.GetNewClosure()
            }
            elseif ($null -ne $pinnedSession) {
                $localFetcher = $fetcher
                $effectiveFetcher = { & $localFetcher $pinnedSession }.GetNewClosure()
            }
            $items = $cacheType::GetOrAdd($scopedCacheKey, $ttl, $effectiveFetcher)
        }

        if ($null -eq $items) {
            return [System.Collections.Generic.List[System.Management.Automation.CompletionResult]]::new()
        }

        $schemaKey = $null
        $extraProp = ''
        $labelProp = ''
        $labelFormat = ''
        if ($null -eq $extraFilter -and $null -eq $labelBuilder) {
            $schemaKey = 'default'
        }
        elseif ($null -eq $extraFilter -and [object]::ReferenceEquals($labelBuilder, [SnipeitCompleterHelper]::StatusLabelBuilder)) {
            $schemaKey = 'status'
            $labelProp = 'type'
            $labelFormat = '{0} [{1}]'
        }
        elseif ($null -eq $extraFilter -and [object]::ReferenceEquals($labelBuilder, [SnipeitCompleterHelper]::CategoryLabelBuilder)) {
            $schemaKey = 'category'
            $labelProp = 'category_type'
            $labelFormat = '{0} [{1}]'
        }
        elseif ([object]::ReferenceEquals($extraFilter, [SnipeitCompleterHelper]::UserExtraFilter) -and [object]::ReferenceEquals($labelBuilder, [SnipeitCompleterHelper]::UserLabelBuilder)) {
            $schemaKey = 'user'
            $extraProp = 'username'
            $labelProp = 'username'
            $labelFormat = '{0} ({1})'
        }

        if ($null -ne $schemaKey -and $items -is [System.Collections.IList] -and $items.Count -gt 0) {
            $fastRuntime = [SnipeitCompleterHelper]::ResolveFastRuntime($module, $items.Count)
            if ($null -ne $fastRuntime) {
                return $fastRuntime::CompleteFromItems($items, $schemaKey, $extraProp, $labelProp, $labelFormat, $wordToComplete)
            }
        }

        $results = [System.Collections.Generic.List[System.Management.Automation.CompletionResult]]::new()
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
            }, $wordToComplete, $null, [SnipeitCompleterHelper]::StatusLabelBuilder, $fakeBoundParameters)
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
            }, $wordToComplete, $null, [SnipeitCompleterHelper]::CategoryLabelBuilder, $fakeBoundParameters)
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
            }, $wordToComplete, [SnipeitCompleterHelper]::UserExtraFilter, [SnipeitCompleterHelper]::UserLabelBuilder, $fakeBoundParameters)
    }
}
