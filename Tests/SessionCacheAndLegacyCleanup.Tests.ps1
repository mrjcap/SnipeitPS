BeforeAll {
    . "$PSScriptRoot/../SnipeitPS/Classes/SnipeitCache.ps1"
    . "$PSScriptRoot/../SnipeitPS/Classes/SnipeitSession.ps1"
    . "$PSScriptRoot/../SnipeitPS/Classes/SnipeitCompleters.ps1"
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Session rollback, cache isolation, legacy cleanup, and alias consistency' {
    BeforeEach {
        Mock Invoke-RestMethod -ModuleName SnipeitPS { throw 'Unexpected unmocked Invoke-RestMethod call' }
        Mock Invoke-WebRequest -ModuleName SnipeitPS { throw 'Unexpected unmocked Invoke-WebRequest call' }
    }

    Context 'Connect-SnipeitPS rollback on failed verification' {
        It 'Restores disconnected session when Test-SnipeitPSConnection fails' {
            InModuleScope 'SnipeitPS' {
                $script:SnipeitPSSession.url = $null
                $script:SnipeitPSSession.apiKey = $null
                $script:SnipeitPSSession.throttleLimit = 0
                Mock Invoke-RestMethod { return [pscustomobject]@{ total = 0; rows = @() } }

                { Connect-SnipeitPS -url 'https://bad-tenant.example.test' -apiKey 'bad-key' -throttleLimit 5 } |
                    Should -Throw '*Cannot verify connection*'

                $script:SnipeitPSSession.url | Should -BeNullOrEmpty
                $script:SnipeitPSSession.apiKey | Should -BeNullOrEmpty
                $script:SnipeitPSSession.throttleLimit | Should -Be 0
            }
        }

        It 'Preserves previous verified session when reconnecting to a failing tenant' {
            InModuleScope 'SnipeitPS' {
                $origKey = ConvertTo-SecureString 'good-key' -AsPlainText -Force
                $script:SnipeitPSSession.url = 'https://good-tenant.example.test'
                $script:SnipeitPSSession.apiKey = $origKey
                $script:SnipeitPSSession.throttleLimit = 10
                Mock Invoke-RestMethod { throw [System.InvalidOperationException]::new('HTTP 401') }

                { Connect-SnipeitPS -url 'https://broken-tenant.example.test' -apiKey 'broken-key' -ErrorAction Stop } |
                    Should -Throw

                $script:SnipeitPSSession.url | Should -Be 'https://good-tenant.example.test'
                [object]::ReferenceEquals($script:SnipeitPSSession.apiKey, $origKey) | Should -BeTrue
                $script:SnipeitPSSession.throttleLimit | Should -Be 10
            }
        }
    }

    Context 'Tenant-scoped completion cache' {
        It 'Clears cached completer items on Connect-SnipeitPS tenant switch' {
            InModuleScope 'SnipeitPS' {
                [SnipeitCache]::Clear()
                Mock Invoke-RestMethod {
                    if ($Uri -like '*statuslabels*') {
                        return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 1; name = 'RTD' }) }
                    }
                    if ($Uri -like 'https://tenant-a.example.test*') {
                        return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 10; name = 'TenantA-Model' }) }
                    }
                    return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 20; name = 'TenantB-Model' }) }
                }

                Connect-SnipeitPS -url 'https://tenant-a.example.test' -apiKey 'key-a'
                $completer = [SnipeitModelCompleter]::new()
                $resA = @($completer.CompleteArgument('Get-SnipeitAsset', 'model_id', '', $null, @{}))
                $resA.Count | Should -Be 1
                $resA[0].ListItemText | Should -BeLike '*TenantA-Model*'

                Connect-SnipeitPS -url 'https://tenant-b.example.test' -apiKey 'key-b'
                $resB = @($completer.CompleteArgument('Get-SnipeitAsset', 'model_id', '', $null, @{}))
                $resB.Count | Should -Be 1
                $resB[0].ListItemText | Should -BeLike '*TenantB-Model*'
            }
        }

        It 'Isolates completion cache entries across explicit -Session parameters' {
            InModuleScope 'SnipeitPS' {
                [SnipeitCache]::Clear()
                $sessA = [SnipeitSession]::new('https://scope-a.example.test', (ConvertTo-SecureString 'kA' -AsPlainText -Force))
                $sessB = [SnipeitSession]::new('https://scope-b.example.test', (ConvertTo-SecureString 'kB' -AsPlainText -Force))
                Mock Invoke-RestMethod {
                    if ($Uri -like 'https://scope-a.example.test*') {
                        return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 1; name = 'AlphaModel' }) }
                    }
                    return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 2; name = 'BetaModel' }) }
                }

                $completer = [SnipeitModelCompleter]::new()
                $resA = @($completer.CompleteArgument('Get-SnipeitAsset', 'model_id', '', $null, @{ Session = $sessA }))
                $resB = @($completer.CompleteArgument('Get-SnipeitAsset', 'model_id', '', $null, @{ Session = $sessB }))
                $resA[0].ListItemText | Should -BeLike '*AlphaModel*'
                $resB[0].ListItemText | Should -BeLike '*BetaModel*'
            }
        }

        It 'Isolates completion cache entries for sessions sharing a URL with different API keys without storing raw secrets' {
            InModuleScope 'SnipeitPS' {
                [SnipeitCache]::Clear()
                $adminToken = 'admin-priv-secret-token'
                $limitedToken = 'limited-user-secret-token'
                $sessAdmin = [SnipeitSession]::new('https://shared-tenant.example.test', (ConvertTo-SecureString $adminToken -AsPlainText -Force))
                $sessLimited = [SnipeitSession]::new('https://shared-tenant.example.test', (ConvertTo-SecureString $limitedToken -AsPlainText -Force))

                Mock Invoke-RestMethod {
                    param($Headers)
                    if ($Headers['Authorization'] -eq "Bearer $adminToken") {
                        return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 101; name = 'AdminModel' }) }
                    }
                    return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 202; name = 'LimitedModel' }) }
                }

                $completer = [SnipeitModelCompleter]::new()
                $resAdmin = @($completer.CompleteArgument('Get-SnipeitAsset', 'model_id', '', $null, @{ Session = $sessAdmin }))
                $resLimited = @($completer.CompleteArgument('Get-SnipeitAsset', 'model_id', '', $null, @{ Session = $sessLimited }))

                $resAdmin.Count | Should -Be 1
                $resAdmin[0].ListItemText | Should -BeLike '*AdminModel*'
                $resLimited.Count | Should -Be 1
                $resLimited[0].ListItemText | Should -BeLike '*LimitedModel*'

                $cacheKeys = @([SnipeitCache]::Store.Keys)
                $cacheKeys.Count | Should -Be 2
                foreach ($k in $cacheKeys) {
                    $k | Should -Not -BeLike "*$adminToken*"
                    $k | Should -Not -BeLike "*$limitedToken*"
                    $k | Should -BeLike 'https://shared-tenant.example.test|*|Models'
                }
            }
        }

        It 'Preserves URL path casing while normalizing scheme and host in completion cache keys' {
            InModuleScope 'SnipeitPS' {
                [SnipeitCache]::Clear()
                $sharedKey = ConvertTo-SecureString 'same-secret-key' -AsPlainText -Force
                $sessUpper = [SnipeitSession]::new('https://inventory.example.test/Production', $sharedKey)
                $sessLower = [SnipeitSession]::new('https://inventory.example.test/production', $sharedKey)
                $sessSameHostUpper = [SnipeitSession]::new('HTTPS://INVENTORY.EXAMPLE.TEST:443/Production/', $sharedKey)

                $script:fetchCount = 0
                Mock Invoke-RestMethod {
                    param($Uri)
                    $script:fetchCount++
                    if ($Uri -cmatch '/Production/') {
                        return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 1; name = 'ProdUpperModel' }) }
                    }
                    return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 2; name = 'ProdLowerModel' }) }
                }

                $completer = [SnipeitModelCompleter]::new()
                $resUpper = @($completer.CompleteArgument('Get-SnipeitAsset', 'model_id', '', $null, @{ Session = $sessUpper }))
                $resLower = @($completer.CompleteArgument('Get-SnipeitAsset', 'model_id', '', $null, @{ Session = $sessLower }))
                $resReuse = @($completer.CompleteArgument('Get-SnipeitAsset', 'model_id', '', $null, @{ Session = $sessSameHostUpper }))

                $resUpper[0].ListItemText | Should -BeLike '*ProdUpperModel*'
                $resLower[0].ListItemText | Should -BeLike '*ProdLowerModel*'
                $resReuse[0].ListItemText | Should -BeLike '*ProdUpperModel*'
                $script:fetchCount | Should -Be 2
                [SnipeitCache]::Store.Count | Should -Be 2
            }
        }
    }

    Context 'Legacy credential cleanup on exceptions' {
        It 'Does not leak legacyUrl or legacyApiKey when Set-SnipeitAsset throws in process' {
            InModuleScope 'SnipeitPS' {
                $script:SnipeitPSSession.url = 'https://primary.example.test'
                $script:SnipeitPSSession.apiKey = ConvertTo-SecureString 'primary-key' -AsPlainText -Force
                $script:SnipeitPSSession.legacyUrl = $null
                $script:SnipeitPSSession.legacyApiKey = $null

                $tmpImg = [System.IO.Path]::GetTempFileName()
                try {
                    { Set-SnipeitAsset -id 1, 2 -image $tmpImg -url 'https://leaked.example.test' -apiKey 'leaked-key' -Confirm:$false -WarningAction SilentlyContinue } |
                        Should -Throw '*Bulk asset update with -image is not supported*'

                    $script:SnipeitPSSession.legacyUrl | Should -BeNullOrEmpty
                    $script:SnipeitPSSession.legacyApiKey | Should -BeNullOrEmpty
                    Should -Invoke Invoke-RestMethod -Times 0 -Exactly
                } finally {
                    Remove-Item -LiteralPath $tmpImg -Force -ErrorAction SilentlyContinue
                }
            }
        }

        It 'Cleans legacy credentials when Invoke-SnipeitMethod throws inside New-SnipeitAsset' {
            InModuleScope 'SnipeitPS' {
                $script:SnipeitPSSession.legacyUrl = $null
                $script:SnipeitPSSession.legacyApiKey = $null
                Mock Invoke-SnipeitMethod { throw [System.InvalidOperationException]::new('Transport failed') }

                { New-SnipeitAsset -status_id 1 -model_id 1 -url 'https://leaked.example.test' -apiKey 'leaked-key' -Confirm:$false -WarningAction SilentlyContinue } |
                    Should -Throw '*Transport failed*'

                $script:SnipeitPSSession.legacyUrl | Should -BeNullOrEmpty
                $script:SnipeitPSSession.legacyApiKey | Should -BeNullOrEmpty
            }
        }
    }

    Context 'Alias registry consistency and ShouldProcess' {
        It 'Matches Get-SnipeitAlias keys exactly with manifest AliasesToExport (no Get-Location shadow)' {
            InModuleScope 'SnipeitPS' {
                $defined = @((Get-SnipeitAlias).Keys | Sort-Object)
                $manifest = Import-PowerShellDataFile "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
                $exported = @($manifest.AliasesToExport | Sort-Object)
                $defined | Should -Be $exported
                $defined | Should -Not -Contain 'Get-Location'
            }
        }

        It 'Honors -WhatIf in Set-SnipeitAlias without calling New-Alias' {
            InModuleScope 'SnipeitPS' {
                Mock New-Alias { throw 'New-Alias should not run under WhatIf' }
                { Set-SnipeitAlias -WhatIf } | Should -Not -Throw
                Should -Invoke New-Alias -Times 0 -Exactly
            }
        }
    }
}
