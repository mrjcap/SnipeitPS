BeforeAll {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Multi-step session pinning and SnipeitCache lock isolation' {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            [SnipeitCache]::Clear()
            $script:savedUrl = $script:SnipeitPSSession['url']
            $script:savedApiKey = $script:SnipeitPSSession['apiKey']
            $script:savedHadLegacyUrl = $script:SnipeitPSSession.Contains('legacyUrl')
            $script:savedLegacyUrl = if ($script:savedHadLegacyUrl) { $script:SnipeitPSSession['legacyUrl'] } else { $null }
            $script:savedHadLegacyApiKey = $script:SnipeitPSSession.Contains('legacyApiKey')
            $script:savedLegacyApiKey = if ($script:savedHadLegacyApiKey) { $script:SnipeitPSSession['legacyApiKey'] } else { $null }
            $script:savedThrottleLimit = $script:SnipeitPSSession['throttleLimit']
            $script:savedThrottlePeriod = $script:SnipeitPSSession['throttlePeriod']
            $script:savedThrottleMode = $script:SnipeitPSSession['throttleMode']
            $script:savedThrottleThreshold = $script:SnipeitPSSession['throttleThreshold']
            $script:savedThrottledRequests = $script:SnipeitPSSession['throttledRequests']

            $secA = [System.Security.SecureString]::new()
            foreach ($ch in 'secret-key-a'.ToCharArray()) { $secA.AppendChar($ch) }
            $secA.MakeReadOnly()

            $script:SnipeitPSSession['url'] = 'https://tenant-a.invalid'
            $script:SnipeitPSSession['apiKey'] = $secA
            $script:SnipeitPSSession['legacyUrl'] = $null
            $script:SnipeitPSSession['legacyApiKey'] = $null
            $script:SnipeitPSSession['throttleLimit'] = 0
            $script:SnipeitPSSession['throttledRequests'] = [System.Collections.Generic.Queue[long]]::new()
        }
        Mock Invoke-RestMethod -ModuleName SnipeitPS { throw 'Unexpected unmocked Invoke-RestMethod call' }
        Mock Invoke-WebRequest -ModuleName SnipeitPS { throw 'Unexpected unmocked Invoke-WebRequest call' }
    }

    AfterEach {
        InModuleScope 'SnipeitPS' {
            [SnipeitCache]::Clear()
            $script:SnipeitPSSession['url'] = $script:savedUrl
            $script:SnipeitPSSession['apiKey'] = $script:savedApiKey
            if ($script:savedHadLegacyUrl) {
                $script:SnipeitPSSession['legacyUrl'] = $script:savedLegacyUrl
            }
            elseif ($script:SnipeitPSSession.Contains('legacyUrl')) {
                $script:SnipeitPSSession.Remove('legacyUrl')
            }
            if ($script:savedHadLegacyApiKey) {
                $script:SnipeitPSSession['legacyApiKey'] = $script:savedLegacyApiKey
            }
            elseif ($script:SnipeitPSSession.Contains('legacyApiKey')) {
                $script:SnipeitPSSession.Remove('legacyApiKey')
            }
            $script:SnipeitPSSession['throttleLimit'] = $script:savedThrottleLimit
            $script:SnipeitPSSession['throttlePeriod'] = $script:savedThrottlePeriod
            $script:SnipeitPSSession['throttleMode'] = $script:savedThrottleMode
            $script:SnipeitPSSession['throttleThreshold'] = $script:savedThrottleThreshold
            $script:SnipeitPSSession['throttledRequests'] = $script:savedThrottledRequests
        }
    }

    Context 'Resolve-SnipeitPinnedSession' {
        It 'Pins mutable module session into an immutable SnipeitSession preserving shared throttle queue' {
            InModuleScope 'SnipeitPS' {
                $sharedQueue = $script:SnipeitPSSession['throttledRequests']
                $script:SnipeitPSSession['throttleLimit'] = 5
                $script:SnipeitPSSession['throttlePeriod'] = 30000
                $script:SnipeitPSSession['throttleMode'] = 'Constant'

                $pinned = Resolve-SnipeitPinnedSession
                $pinned.GetType().Name | Should -Be 'SnipeitSession'
                $pinned.Url | Should -Be 'https://tenant-a.invalid'
                $pinned.ThrottleLimit | Should -Be 5
                $pinned.ThrottlePeriod | Should -Be 30000
                $pinned.ThrottleMode | Should -Be 'Constant'
                [object]::ReferenceEquals($pinned.ThrottledRequests, $sharedQueue) | Should -BeTrue

                $script:SnipeitPSSession['url'] = 'https://tenant-c.invalid'
                $pinned.Url | Should -Be 'https://tenant-a.invalid'
            }
        }

        It 'Holds the throttle monitor while resolving the endpoint and releases it after capture' {
            InModuleScope 'SnipeitPS' {
                Mock Resolve-SnipeitSessionEndpoint {
                    [System.Threading.Monitor]::IsEntered($Session.SyncRoot) | Should -BeTrue
                    [pscustomobject]@{
                        Session = $Session
                        Url = $Session['url']
                        ApiKey = $Session['apiKey']
                        ShareThrottle = $true
                    }
                }

                $pinned = Resolve-SnipeitPinnedSession -RequireCredentials
                $pinned.Url | Should -Be 'https://tenant-a.invalid'
                [object]::ReferenceEquals($pinned.ThrottledRequests, $script:SnipeitPSSession['throttledRequests']) | Should -BeTrue
                [System.Threading.Monitor]::IsEntered($script:SnipeitPSSession.SyncRoot) | Should -BeFalse
            }
        }

        It 'Rejects cross-host URL-only legacy overrides and fails closed when RequireCredentials is set on disconnected state' {
            InModuleScope 'SnipeitPS' {
                $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-b.invalid'
                $script:SnipeitPSSession['legacyApiKey'] = $null
                { Resolve-SnipeitPinnedSession } | Should -Throw '*different host or base path*'

                $script:SnipeitPSSession['legacyUrl'] = $null
                $script:SnipeitPSSession['url'] = $null
                $script:SnipeitPSSession['apiKey'] = $null
                (Resolve-SnipeitPinnedSession) | Should -BeNullOrEmpty
                { Resolve-SnipeitPinnedSession -RequireCredentials } | Should -Throw '*Connect-SnipeitPS*'
            }
        }
    }

    Context 'Single-tenant pagination pinning' {
        It 'Keeps Invoke-SnipeitMethod -Paginate continuation pages on Tenant A even if shared session switches to Tenant C' {
            InModuleScope 'SnipeitPS' {
                $script:pageRequests = [System.Collections.Generic.List[string]]::new()
                Mock Invoke-RestMethod {
                    param($Uri, $Headers)
                    $script:pageRequests.Add("$Uri [$($Headers['Authorization'])]")
                    if ([string]$Uri -notmatch 'offset=1') {
                        $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-c.invalid'; $script:SnipeitPSSession['legacyApiKey'] = (ConvertTo-SecureString 'secret-key-c' -AsPlainText -Force)
                        return [pscustomobject]@{
                            total = 2
                            rows  = @([pscustomobject]@{ id = 1; name = 'TenantA-Page1' })
                        }
                    }
                    return [pscustomobject]@{
                        total = 2
                        rows  = @([pscustomobject]@{ id = 2; name = 'TenantA-Page2' })
                    }
                }

                $items = @(Get-SnipeitAsset -all -limit 1)
                $items.Count | Should -Be 2
                $script:pageRequests.Count | Should -Be 2
                $script:pageRequests[0] | Should -BeLike 'https://tenant-a.invalid/api/v1/hardware*Bearer secret-key-a*'
                $script:pageRequests[1] | Should -BeLike 'https://tenant-a.invalid/api/v1/hardware*offset=1*Bearer secret-key-a*'
            }
        }

        It 'Keeps Invoke-SnipeitSelectListPage -All pages on Tenant A even if shared session switches to Tenant C' {
            InModuleScope 'SnipeitPS' {
                $script:selectRequests = [System.Collections.Generic.List[string]]::new()
                Mock Invoke-RestMethod {
                    param($Uri, $Headers)
                    $script:selectRequests.Add("$Uri [$($Headers['Authorization'])]")
                    if ([string]$Uri -match 'page=1') {
                        $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-c.invalid'; $script:SnipeitPSSession['legacyApiKey'] = (ConvertTo-SecureString 'secret-key-c' -AsPlainText -Force)
                        return [pscustomobject]@{
                            results    = @([pscustomobject]@{ id = 10; text = 'A-1' })
                            pagination = [pscustomobject]@{ more = $true }
                        }
                    }
                    return [pscustomobject]@{
                        results    = @([pscustomobject]@{ id = 20; text = 'A-2' })
                        pagination = [pscustomobject]@{ more = $false }
                    }
                }

                $items = @(Get-SnipeitSelectList -EntityType 'Model' -All)
                $items.Count | Should -Be 2
                $script:selectRequests.Count | Should -Be 2
                $script:selectRequests[0] | Should -BeLike 'https://tenant-a.invalid/*Bearer secret-key-a*'
                $script:selectRequests[1] | Should -BeLike 'https://tenant-a.invalid/*Bearer secret-key-a*'
            }
        }

        It 'Derives Invoke-SnipeitMethod -Paginate URI and pinned session in a single lock across concurrent cross-origin switches' {
            InModuleScope 'SnipeitPS' {
                $script:pageRequests = [System.Collections.Generic.List[string]]::new()
                $script:globalEndpointCalls = 0
                $origResolveEndpoint = (Get-Command Resolve-SnipeitSessionEndpoint -CommandType Function).ScriptBlock
                Mock Invoke-RestMethod {
                    param($Uri, $Headers)
                    $script:pageRequests.Add("$Uri [$($Headers['Authorization'])]")
                    if ([string]$Uri -notmatch 'offset=1') {
                        return [pscustomobject]@{
                            total = 2
                            rows  = @([pscustomobject]@{ id = 1; name = 'TenantA-Page1' })
                        }
                    }
                    return [pscustomobject]@{
                        total = 2
                        rows  = @([pscustomobject]@{ id = 2; name = 'TenantA-Page2' })
                    }
                }

                try {
                    function script:Resolve-SnipeitSessionEndpoint {
                        param(
                            [object]$Session,
                            [switch]$RequireCredentials
                        )
                        $result = & $origResolveEndpoint -Session $Session -RequireCredentials:$RequireCredentials
                        if ($null -eq $Session -or [object]::ReferenceEquals($Session, $script:SnipeitPSSession)) {
                            $script:globalEndpointCalls++
                            if ($script:globalEndpointCalls -eq 1) {
                                $secB = [System.Security.SecureString]::new()
                                foreach ($ch in 'secret-key-b'.ToCharArray()) { $secB.AppendChar($ch) }
                                $secB.MakeReadOnly()
                                $script:SnipeitPSSession['url'] = 'https://tenant-b.invalid'
                                $script:SnipeitPSSession['apiKey'] = $secB
                                $script:SnipeitPSSession['legacyUrl'] = $null
                                $script:SnipeitPSSession['legacyApiKey'] = $null
                            }
                        }
                        return $result
                    }

                    $items = @(Invoke-SnipeitMethod -Api '/api/v1/hardware' -Method GET -GetParameters @{ limit = 1 } -Paginate)
                    $items.Count | Should -Be 2
                    $script:globalEndpointCalls | Should -Be 1
                    $script:pageRequests.Count | Should -Be 2
                    $script:pageRequests[0] | Should -BeLike 'https://tenant-a.invalid/api/v1/hardware*Bearer secret-key-a*'
                    $script:pageRequests[1] | Should -BeLike 'https://tenant-a.invalid/api/v1/hardware*offset=1*Bearer secret-key-a*'
                }
                finally {
                    Set-Item Function:script:Resolve-SnipeitSessionEndpoint -Value $origResolveEndpoint
                }
            }
        }

        It 'Keeps Invoke-SnipeitMethod -Paginate on the pre-switch token across concurrent same-origin credential rotation' {
            InModuleScope 'SnipeitPS' {
                $script:pageRequests = [System.Collections.Generic.List[string]]::new()
                $script:globalEndpointCalls = 0
                $origResolveEndpoint = (Get-Command Resolve-SnipeitSessionEndpoint -CommandType Function).ScriptBlock
                Mock Invoke-RestMethod {
                    param($Uri, $Headers)
                    $script:pageRequests.Add("$Uri [$($Headers['Authorization'])]")
                    if ([string]$Uri -notmatch 'offset=1') {
                        return [pscustomobject]@{
                            total = 2
                            rows  = @([pscustomobject]@{ id = 1; name = 'Rotated-Page1' })
                        }
                    }
                    return [pscustomobject]@{
                        total = 2
                        rows  = @([pscustomobject]@{ id = 2; name = 'Rotated-Page2' })
                    }
                }

                try {
                    function script:Resolve-SnipeitSessionEndpoint {
                        param(
                            [object]$Session,
                            [switch]$RequireCredentials
                        )
                        $result = & $origResolveEndpoint -Session $Session -RequireCredentials:$RequireCredentials
                        if ($null -eq $Session -or [object]::ReferenceEquals($Session, $script:SnipeitPSSession)) {
                            $script:globalEndpointCalls++
                            if ($script:globalEndpointCalls -eq 1) {
                                $secRotated = [System.Security.SecureString]::new()
                                foreach ($ch in 'secret-key-rotated'.ToCharArray()) { $secRotated.AppendChar($ch) }
                                $secRotated.MakeReadOnly()
                                $script:SnipeitPSSession['apiKey'] = $secRotated
                            }
                        }
                        return $result
                    }

                    $items = @(Invoke-SnipeitMethod -Api '/api/v1/hardware' -Method GET -GetParameters @{ limit = 1 } -Paginate)
                    $items.Count | Should -Be 2
                    $script:globalEndpointCalls | Should -Be 1
                    $script:pageRequests.Count | Should -Be 2
                    $script:pageRequests[0] | Should -BeLike 'https://tenant-a.invalid/api/v1/hardware*Bearer secret-key-a*'
                    $script:pageRequests[1] | Should -BeLike 'https://tenant-a.invalid/api/v1/hardware*offset=1*Bearer secret-key-a*'
                }
                finally {
                    Set-Item Function:script:Resolve-SnipeitSessionEndpoint -Value $origResolveEndpoint
                }
            }
        }

        It 'Keeps non-paginated Invoke-SnipeitMethod on the start-time token across concurrent same-origin credential rotation' {
            InModuleScope 'SnipeitPS' {
                $script:singleRequests = [System.Collections.Generic.List[string]]::new()
                $script:globalEndpointCalls = 0
                $origResolveEndpoint = (Get-Command Resolve-SnipeitSessionEndpoint -CommandType Function).ScriptBlock
                Mock Invoke-RestMethod {
                    param($Uri, $Headers)
                    $script:singleRequests.Add("$Uri [$($Headers['Authorization'])]")
                    return [pscustomobject]@{ id = 1; name = 'Single-Pinned' }
                }

                try {
                    function script:Resolve-SnipeitSessionEndpoint {
                        param(
                            [object]$Session,
                            [switch]$RequireCredentials
                        )
                        $result = & $origResolveEndpoint -Session $Session -RequireCredentials:$RequireCredentials
                        if ($null -eq $Session -or [object]::ReferenceEquals($Session, $script:SnipeitPSSession)) {
                            $script:globalEndpointCalls++
                            if ($script:globalEndpointCalls -eq 1) {
                                $secRotated = [System.Security.SecureString]::new()
                                foreach ($ch in 'secret-key-same-origin-rotated'.ToCharArray()) { $secRotated.AppendChar($ch) }
                                $secRotated.MakeReadOnly()
                                $script:SnipeitPSSession['apiKey'] = $secRotated
                            }
                        }
                        return $result
                    }

                    $item = Invoke-SnipeitMethod -Api '/api/v1/hardware/1' -Method GET
                    $item.id | Should -Be 1
                    $script:globalEndpointCalls | Should -Be 1
                    $script:singleRequests.Count | Should -Be 1
                    $script:singleRequests[0] | Should -Be 'https://tenant-a.invalid/api/v1/hardware/1 [Bearer secret-key-a]'
                }
                finally {
                    Set-Item Function:script:Resolve-SnipeitSessionEndpoint -Value $origResolveEndpoint
                }
            }
        }

        It 'Supports Invoke-SnipeitMethod -Paginate with an explicit custom IDictionary session' {
            InModuleScope 'SnipeitPS' {
                $script:dictRequests = [System.Collections.Generic.List[string]]::new()
                Mock Invoke-RestMethod {
                    param($Uri, $Headers)
                    $script:dictRequests.Add("$Uri [$($Headers['Authorization'])]")
                    if ([string]$Uri -notmatch 'offset=1') {
                        return [pscustomobject]@{
                            total = 2
                            rows  = @([pscustomobject]@{ id = 11 })
                        }
                    }
                    return [pscustomobject]@{
                        total = 2
                        rows  = @([pscustomobject]@{ id = 12 })
                    }
                }

                $secDict = [System.Security.SecureString]::new()
                foreach ($ch in 'secret-key-dict'.ToCharArray()) { $secDict.AppendChar($ch) }
                $secDict.MakeReadOnly()
                $dictSession = [System.Collections.Generic.Dictionary[string, object]]::new()
                $dictSession['url'] = 'https://tenant-dict.invalid/'
                $dictSession['apiKey'] = $secDict
                $dictSession['throttleLimit'] = 0

                $items = @(Invoke-SnipeitMethod -Api '/api/v1/hardware' -Method GET -GetParameters @{ limit = 1 } -Paginate -Session $dictSession)
                $items.Count | Should -Be 2
                $script:dictRequests.Count | Should -Be 2
                $script:dictRequests[0] | Should -BeLike 'https://tenant-dict.invalid/api/v1/hardware*Bearer secret-key-dict*'
                $script:dictRequests[1] | Should -BeLike 'https://tenant-dict.invalid/api/v1/hardware*offset=1*Bearer secret-key-dict*'
            }
        }
    }

    Context 'Pre-flight and mutation tenant consistency' {
        It 'Uses the preflight tenant for <Command> after the global connection changes' -ForEach @(
            @{ Command = 'New-SnipeitFieldset'; Arguments = @{ name = 'Example' }; Mutation = 'POST'; Route = 'fieldsets' }
            @{ Command = 'Remove-SnipeitAssetFile'; Arguments = @{ id = 7; file_id = 8 }; Mutation = 'DELETE'; Route = 'hardware/7/files/8/delete' }
            @{ Command = 'Remove-SnipeitModelFile'; Arguments = @{ id = 7; file_id = 8 }; Mutation = 'DELETE'; Route = 'models/7/files/8/delete' }
        ) {
            InModuleScope 'SnipeitPS' -Parameters @{ Command = $Command; Arguments = $Arguments; Mutation = $Mutation; Route = $Route } {
                param($Command, $Arguments, $Mutation, $Route)
                Mock Invoke-RestMethod {
                    $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-c.invalid'; $script:SnipeitPSSession['legacyApiKey'] = (ConvertTo-SecureString 'secret-key-c' -AsPlainText -Force)
                    [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 8; filename = 'example.pdf' }) }
                } -ParameterFilter { $Method -eq 'GET' }
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ status = 'success'; payload = $null }
                } -ParameterFilter { $Method -in @('POST', 'DELETE') }

                $null = & $Command @Arguments -Confirm:$false
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                    $Method -eq 'GET' -and $Uri.Host -eq 'tenant-a.invalid'
                }
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                    $Method -eq $Mutation -and [string]$Uri -eq "https://tenant-a.invalid/api/v1/$Route" -and $Headers['Authorization'] -eq 'Bearer secret-key-a'
                }
            }
        }

        It 'Keeps quantity adjustments on the first approved tenant across pipeline input' {
            InModuleScope 'SnipeitPS' {
                Mock Invoke-RestMethod {
                    if ([string]$Uri -like '*/components/7/adjust-quantity') {
                        $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-c.invalid'; $script:SnipeitPSSession['legacyApiKey'] = (ConvertTo-SecureString 'secret-key-c' -AsPlainText -Force)
                    }
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 7; qty = 5 } }
                    [pscustomobject]@{ status = 'success'; payload = $null }
                }

                $null = @([pscustomobject]@{ resource_id = @(7, 8) }, [pscustomobject]@{ resource_id = 9 }) |
                    Invoke-SnipeitQuantityAdjustment -EntityType Component -amount -1 -note 'Count' -Confirm:$false
                Should -Invoke Invoke-RestMethod -Times 3 -Exactly -ParameterFilter {
                    $Method -eq 'GET' -and $Uri.Host -eq 'tenant-a.invalid'
                }
                Should -Invoke Invoke-RestMethod -Times 3 -Exactly -ParameterFilter {
                    $Method -eq 'POST' -and $Uri.Host -eq 'tenant-a.invalid' -and $Headers['Authorization'] -eq 'Bearer secret-key-a'
                }
            }
        }

        It 'Accepts quantity adjustment WhatIf without a connection' {
            InModuleScope 'SnipeitPS' {
                $script:SnipeitPSSession['url'] = $null
                $script:SnipeitPSSession['apiKey'] = $null
                { Invoke-SnipeitQuantityAdjustment -EntityType Component -resource_id 7, 8 -amount -1 -note 'Count' -WhatIf } | Should -Not -Throw
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            }
        }

        It 'Keeps Sync-SnipeitAsset -Ensure Absent lookup and delete on Tenant A when shared session switches mid-operation' {
            InModuleScope 'SnipeitPS' {
                $script:syncCalls = [System.Collections.Generic.List[string]]::new()
                Mock Invoke-RestMethod {
                    param($Uri, $Method, $Headers)
                    $script:syncCalls.Add("$Method $Uri [$($Headers['Authorization'])]")
                    if ($Method -eq 'GET' -and [string]$Uri -like '*/hardware/bytag/TAG-001*') {
                        $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-c.invalid'; $script:SnipeitPSSession['legacyApiKey'] = (ConvertTo-SecureString 'secret-key-c' -AsPlainText -Force)
                        return [pscustomobject]@{ id = 42; asset_tag = 'TAG-001'; assigned_to = $null; components = @() }
                    }
                    if ($Method -eq 'GET' -and [string]$Uri -like '*/hardware/42*') {
                        return [pscustomobject]@{ id = 42; asset_tag = 'TAG-001'; assigned_to = $null; components = @() }
                    }
                    if ($Method -eq 'DELETE') {
                        return [pscustomobject]@{ status = 'success'; messages = 'Deleted'; payload = $null }
                    }
                    throw "Unexpected call: $Method $Uri"
                }

                $null = Sync-SnipeitAsset -asset_tag 'TAG-001' -Ensure Absent -Confirm:$false
                $script:syncCalls.Count | Should -BeGreaterOrEqual 2
                foreach ($call in $script:syncCalls) {
                    $call | Should -BeLike '*https://tenant-a.invalid/*Bearer secret-key-a*'
                }
            }
        }

        It 'Keeps Save-SnipeitBackup -Latest pre-flight GET and download on Tenant A when shared session switches after begin' {
            $outDir = Join-Path $TestDrive 'bk-pin'
            New-Item -ItemType Directory -Path $outDir -Force | Out-Null
            InModuleScope 'SnipeitPS' -Parameters @{ OutDir = $outDir } {
                param($OutDir)
                $origPin = (Get-Command Resolve-SnipeitPinnedSession -CommandType Function).ScriptBlock
                $script:bkSwitched = $false
                $script:bkPreflight = $null
                $script:bkDownload = $null

                function script:Resolve-SnipeitPinnedSession {
                    param([object]$Session, [switch]$RequireCredentials)
                    $res = & $origPin @PSBoundParameters
                    if (-not $script:bkSwitched) {
                        $script:bkSwitched = $true
                        $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-c.invalid'; $script:SnipeitPSSession['legacyApiKey'] = (ConvertTo-SecureString 'secret-key-c' -AsPlainText -Force)
                    }
                    return $res
                }

                Mock Invoke-RestMethod {
                    param($Uri, $Headers)
                    $script:bkPreflight = "$Uri [$($Headers['Authorization'])]"
                    return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ filename = 'tenant-a-backup.zip' }) }
                }
                Mock Invoke-WebRequest {
                    param($Uri, $Headers, $OutFile)
                    $script:bkDownload = "$Uri [$($Headers['Authorization'])]"
                    [System.IO.File]::WriteAllBytes($OutFile, [byte[]]@(1, 2, 3))
                    return [pscustomobject]@{ Headers = @{ 'Content-Type' = 'application/zip' } }
                }

                try {
                    $null = Save-SnipeitBackup -Latest -path $OutDir -Confirm:$false
                }
                finally {
                    Set-Item Function:script:Resolve-SnipeitPinnedSession -Value $origPin
                }

                $script:bkPreflight | Should -BeLike 'https://tenant-a.invalid/api/v1/settings/backups*Bearer secret-key-a*'
                $script:bkDownload | Should -BeLike 'https://tenant-a.invalid/api/v1/settings/backups/download/latest*Bearer secret-key-a*'
            }
        }

        It 'Keeps Assert-SnipeitAssetNoCycle multi-hop traversal on Tenant A and still catches Tenant A cycles after session switch' {
            InModuleScope 'SnipeitPS' {
                $script:hopCalls = [System.Collections.Generic.List[string]]::new()
                Mock Invoke-RestMethod {
                    param($Uri, $Headers)
                    $script:hopCalls.Add("$Uri [$($Headers['Authorization'])]")
                    if ([string]$Uri -like 'https://tenant-a.invalid/api/v1/hardware/2*') {
                        $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-c.invalid'; $script:SnipeitPSSession['legacyApiKey'] = (ConvertTo-SecureString 'secret-key-c' -AsPlainText -Force)
                        return [pscustomobject]@{ id = 2; assigned_to = [pscustomobject]@{ type = 'asset'; id = 3 } }
                    }
                    if ([string]$Uri -like 'https://tenant-a.invalid/api/v1/hardware/3*') {
                        return [pscustomobject]@{ id = 3; assigned_to = [pscustomobject]@{ type = 'asset'; id = 1 } }
                    }
                    return [pscustomobject]@{ id = 3; assigned_to = $null }
                }

                { Assert-SnipeitAssetNoCycle -SourceAssetIds @(1) -TargetAssetId 2 } |
                Should -Throw '*circular asset assignment*'

                $script:hopCalls.Count | Should -Be 2
                $script:hopCalls[0] | Should -BeLike 'https://tenant-a.invalid/api/v1/hardware/2*Bearer secret-key-a*'
                $script:hopCalls[1] | Should -BeLike 'https://tenant-a.invalid/api/v1/hardware/3*Bearer secret-key-a*'
            }
        }
    }

    Context 'SnipeitCache lock isolation and completer tenant pinning' {
        It 'Does not hold Store.SyncRoot while executing GetOrAdd factory and skips stale write-back after Clear' {
            InModuleScope 'SnipeitPS' {
                $script:lockHeldInFactory = $true
                $val1 = [SnipeitCache]::GetOrAdd('NoLockKey', 300, {
                    $script:lockHeldInFactory = [System.Threading.Monitor]::IsEntered([SnipeitCache]::Store.SyncRoot)
                    return 'computed-ok'
                })
                $val1 | Should -Be 'computed-ok'
                $script:lockHeldInFactory | Should -BeFalse
                [SnipeitCache]::Store.ContainsKey('NoLockKey') | Should -BeTrue

                $val2 = [SnipeitCache]::GetOrAdd('ClearedMidFlightKey', 300, {
                    [SnipeitCache]::Clear()
                    return 'stale-before-clear'
                })
                $val2 | Should -Be 'stale-before-clear'
                [SnipeitCache]::Store.ContainsKey('ClearedMidFlightKey') | Should -BeFalse
            }
        }

        It 'Pins completer fetch to the same tenant used for the cache key even if global session switches before fetch' {
            InModuleScope 'SnipeitPS' {
                $script:fetchUris = [System.Collections.Generic.List[string]]::new()
                Mock Invoke-RestMethod {
                    param($Uri, $Headers)
                    $script:fetchUris.Add("$Uri [$($Headers['Authorization'])]")
                    if ([string]$Uri -like 'https://tenant-a.invalid/*') {
                        return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 101; name = 'TenantA-Model' }) }
                    }
                    return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 999; name = 'TenantC-SecretModel' }) }
                }

                $origPin = (Get-Command Resolve-SnipeitPinnedSession -CommandType Function).ScriptBlock
                $script:compSwitched = $false
                function script:Resolve-SnipeitPinnedSession {
                    param([object]$Session, [switch]$RequireCredentials)
                    $res = & $origPin @PSBoundParameters
                    if (-not $script:compSwitched) {
                        $script:compSwitched = $true
                        $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-c.invalid'; $script:SnipeitPSSession['legacyApiKey'] = (ConvertTo-SecureString 'secret-key-c' -AsPlainText -Force)
                    }
                    return $res
                }

                try {
                    $completer = ('SnipeitModelCompleter' -as [type])::new()
                    $first = @($completer.CompleteArgument('Get-SnipeitAsset', 'model_id', '', $null, @{}))
                    $script:SnipeitPSSession['legacyUrl'] = $null; $script:SnipeitPSSession['legacyApiKey'] = $null
                    $second = @($completer.CompleteArgument('Get-SnipeitAsset', 'model_id', '', $null, @{}))
                }
                finally {
                    Set-Item Function:script:Resolve-SnipeitPinnedSession -Value $origPin
                }

                $script:fetchUris.Count | Should -Be 1
                $script:fetchUris[0] | Should -BeLike 'https://tenant-a.invalid/api/v1/models*Bearer secret-key-a*'
                $first[0].ListItemText | Should -BeLike '*TenantA-Model*'
                $second[0].ListItemText | Should -BeLike '*TenantA-Model*'
            }
        }

        It 'Does not pair a cross-host URL-only legacy override with the base API key in ExtractSessionIdentity or Complete' {
            InModuleScope 'SnipeitPS' {
                $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-b.invalid'
                $script:SnipeitPSSession['legacyApiKey'] = $null

                $helperType = 'SnipeitCompleterHelper' -as [type]
                $identity = $helperType::ExtractSessionIdentity($script:SnipeitPSSession)
                $identity['Url'] | Should -Be 'https://tenant-b.invalid'
                $identity['Token'] | Should -BeNullOrEmpty

                $completer = ('SnipeitModelCompleter' -as [type])::new()
                $res = @($completer.CompleteArgument('Get-SnipeitAsset', 'model_id', '', $null, @{}))
                $res.Count | Should -Be 0
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            }
        }

        It 'Does not resurrect stale GetOrAdd values after Remove or MaxCapacity <= 0 flush mid-flight' {
            InModuleScope 'SnipeitPS' {
                $savedCap = [SnipeitCache]::MaxCapacity
                try {
                    [SnipeitCache]::Clear()
                    $vRemoved = [SnipeitCache]::GetOrAdd('RemovedMidFlight', 300, {
                        [SnipeitCache]::Remove('RemovedMidFlight')
                        return 'stale-after-remove'
                    })
                    $vRemoved | Should -Be 'stale-after-remove'
                    [SnipeitCache]::Store.ContainsKey('RemovedMidFlight') | Should -BeFalse

                    [SnipeitCache]::MaxCapacity = 2
                    $vCapFlushed = [SnipeitCache]::GetOrAdd('CapFlushedMidFlight', 300, {
                        [SnipeitCache]::MaxCapacity = 0
                        [SnipeitCache]::PruneExpired()
                        [SnipeitCache]::MaxCapacity = 2
                        return 'stale-after-cap-zero'
                    })
                    $vCapFlushed | Should -Be 'stale-after-cap-zero'
                    [SnipeitCache]::Store.ContainsKey('CapFlushedMidFlight') | Should -BeFalse
                }
                finally {
                    [SnipeitCache]::MaxCapacity = $savedCap
                    [SnipeitCache]::Clear()
                }
            }
        }

        It 'Preserves a newer live entry when a slower concurrent GetOrAdd returns null or a stale value' {
            InModuleScope 'SnipeitPS' {
                [SnipeitCache]::Clear()
                $nullRet = [SnipeitCache]::GetOrAdd('RaceNullKey', 300, {
                    $null = [SnipeitCache]::GetOrAdd('RaceNullKey', 300, { 'fresh-winner' })
                    return $null
                })
                $nullRet | Should -BeNullOrEmpty
                [SnipeitCache]::Store.ContainsKey('RaceNullKey') | Should -BeTrue
                [SnipeitCache]::Store['RaceNullKey'].Value | Should -Be 'fresh-winner'

                $staleRet = [SnipeitCache]::GetOrAdd('RaceStaleKey', 300, {
                    $null = [SnipeitCache]::GetOrAdd('RaceStaleKey', 300, { 'fresh-v2' })
                    return 'stale-v1'
                })
                $staleRet | Should -Be 'fresh-v2'
                [SnipeitCache]::Store['RaceStaleKey'].Value | Should -Be 'fresh-v2'
            }
        }

        It 'Keeps unexpired entries intact when standalone PruneExpired runs at full MaxCapacity' {
            InModuleScope 'SnipeitPS' {
                $savedCap = [SnipeitCache]::MaxCapacity
                try {
                    [SnipeitCache]::Clear()
                    [SnipeitCache]::MaxCapacity = 2
                    $null = [SnipeitCache]::GetOrAdd('LiveA', 300, { 'a' })
                    $null = [SnipeitCache]::GetOrAdd('LiveB', 300, { 'b' })
                    [SnipeitCache]::PruneExpired()
                    [SnipeitCache]::Store.Count | Should -Be 2
                    [SnipeitCache]::Store.ContainsKey('LiveA') | Should -BeTrue
                    [SnipeitCache]::Store.ContainsKey('LiveB') | Should -BeTrue
                }
                finally {
                    [SnipeitCache]::MaxCapacity = $savedCap
                    [SnipeitCache]::Clear()
                }
            }
        }

        It 'Fails closed without writing to default|anon when disconnected at completer pin time' {
            InModuleScope 'SnipeitPS' {
                [SnipeitCache]::Clear()
                $script:SnipeitPSSession['url'] = $null
                $script:SnipeitPSSession['apiKey'] = $null
                $script:SnipeitPSSession['legacyUrl'] = $null
                $script:SnipeitPSSession['legacyApiKey'] = $null

                Mock Invoke-RestMethod { throw 'Should not fetch when disconnected' }
                $completer = ('SnipeitModelCompleter' -as [type])::new()
                $res = @($completer.CompleteArgument('Get-SnipeitAsset', 'model_id', '', $null, @{}))
                $res.Count | Should -Be 0
                [SnipeitCache]::Store.Count | Should -Be 0
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            }
        }

        It 'Pins a bound mutable global session dictionary passed via -Session in SnipeitCompleterHelper::Complete' {
            InModuleScope 'SnipeitPS' {
                [SnipeitCache]::Clear()
                $script:boundFetchUris = [System.Collections.Generic.List[string]]::new()
                Mock Invoke-RestMethod {
                    param($Uri, $Headers)
                    $script:boundFetchUris.Add("$Uri [$($Headers['Authorization'])]")
                    if ([string]$Uri -like 'https://tenant-a.invalid/*') {
                        return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 111; name = 'TenantA-BoundModel' }) }
                    }
                    return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 999; name = 'TenantC-LeakedModel' }) }
                }

                $origPin = (Get-Command Resolve-SnipeitPinnedSession -CommandType Function).ScriptBlock
                $script:boundSwitched = $false
                function script:Resolve-SnipeitPinnedSession {
                    param([object]$Session, [switch]$RequireCredentials)
                    $res = & $origPin @PSBoundParameters
                    if (-not $script:boundSwitched) {
                        $script:boundSwitched = $true
                        $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-c.invalid'; $script:SnipeitPSSession['legacyApiKey'] = (ConvertTo-SecureString 'secret-key-c' -AsPlainText -Force)
                    }
                    return $res
                }

                try {
                    $completer = ('SnipeitModelCompleter' -as [type])::new()
                    $res = @($completer.CompleteArgument('Get-SnipeitAsset', 'model_id', '', $null, @{ Session = $script:SnipeitPSSession }))
                    $script:SnipeitPSSession['legacyUrl'] = $null; $script:SnipeitPSSession['legacyApiKey'] = $null
                }
                finally {
                    Set-Item Function:script:Resolve-SnipeitPinnedSession -Value $origPin
                }

                $script:boundFetchUris.Count | Should -Be 1
                $script:boundFetchUris[0] | Should -BeLike 'https://tenant-a.invalid/api/v1/models*Bearer secret-key-a*'
                $res.Count | Should -Be 1
                $res[0].ListItemText | Should -BeLike '*TenantA-BoundModel*'
            }
        }
    }
}
