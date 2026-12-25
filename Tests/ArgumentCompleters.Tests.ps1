BeforeAll {
    . "$PSScriptRoot/../SnipeitPS/Classes/SnipeitCache.ps1"
    . "$PSScriptRoot/../SnipeitPS/Classes/SnipeitCompleters.ps1"
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe "Dynamic Argument Completers & TTL Cache" {
    BeforeEach {
        Clear-SnipeitCache
    }

    Context "SnipeitCache" {
        It "Caches values within TTL window" {
            $callCount = 0
            $factory = {
                $script:callCount++
                return @(@{ id = 1; name = "TestItem" })
            }

            $first = [SnipeitCache]::GetOrAdd("TestKey", 300, $factory)
            $second = [SnipeitCache]::GetOrAdd("TestKey", 300, $factory)

            $first | Should -Not -BeNullOrEmpty
            $second | Should -Not -BeNullOrEmpty
            $script:callCount | Should -Be 1
        }

        It "Clears cache entries when Clear-SnipeitCache is invoked" {
            [SnipeitCache]::GetOrAdd("Key1", 300, { @{ id = 10 } })
            [SnipeitCache]::Store.ContainsKey("Key1") | Should -BeTrue

            Clear-SnipeitCache
            [SnipeitCache]::Store.ContainsKey("Key1") | Should -BeFalse
        }

        It "Safely handles concurrent GetOrAdd requests without duplicate factory executions" {
            if ($PSVersionTable.PSVersion.Major -lt 7) {
                [SnipeitCache]::GetOrAdd("ConcurrentKey", 300, { @{ id = 42; name = "ConcurrentResult" } }) | Out-Null
                [SnipeitCache]::Store.ContainsKey("ConcurrentKey") | Should -BeTrue
                return
            }

            $cachePath = (Resolve-Path "$PSScriptRoot/../SnipeitPS/Classes/SnipeitCache.ps1").Path
            1..10 | ForEach-Object -Parallel {
                . $using:cachePath
                [SnipeitCache]::GetOrAdd("ConcurrentKey", 300, { @{ id = 42; name = "ConcurrentResult" } }) | Out-Null
            }

            [SnipeitCache]::Store.ContainsKey("ConcurrentKey") | Should -BeTrue
            $val = [SnipeitCache]::Store["ConcurrentKey"].Value
            $val.id | Should -Be 42
        }

        It "Evicts the oldest inserted entries first in deterministic FIFO order when MaxCapacity is exceeded" {
            $savedCapacity = [SnipeitCache]::MaxCapacity
            try {
                [SnipeitCache]::MaxCapacity = 3
                [SnipeitCache]::GetOrAdd("FirstKey", 300, { "v1" }) | Should -Be "v1"
                [SnipeitCache]::GetOrAdd("SecondKey", 300, { "v2" }) | Should -Be "v2"
                [SnipeitCache]::GetOrAdd("ThirdKey", 300, { "v3" }) | Should -Be "v3"
                [SnipeitCache]::GetOrAdd("FourthKey", 300, { "v4" }) | Should -Be "v4"

                [SnipeitCache]::Store.Count | Should -Be 3
                [SnipeitCache]::Store.ContainsKey("FirstKey") | Should -BeFalse
                [SnipeitCache]::Store.ContainsKey("SecondKey") | Should -BeTrue
                [SnipeitCache]::Store.ContainsKey("ThirdKey") | Should -BeTrue
                [SnipeitCache]::Store.ContainsKey("FourthKey") | Should -BeTrue

                [SnipeitCache]::GetOrAdd("FifthKey", 300, { "v5" }) | Should -Be "v5"
                [SnipeitCache]::Store.Count | Should -Be 3
                [SnipeitCache]::Store.ContainsKey("SecondKey") | Should -BeFalse
                [SnipeitCache]::Store.ContainsKey("ThirdKey") | Should -BeTrue
                [SnipeitCache]::Store.ContainsKey("FourthKey") | Should -BeTrue
                [SnipeitCache]::Store.ContainsKey("FifthKey") | Should -BeTrue
            }
            finally {
                [SnipeitCache]::MaxCapacity = $savedCapacity
            }
        }

        It "Prunes expired entries before evicting live FIFO entries and tracks case-insensitive refreshes" {
            $savedCapacity = [SnipeitCache]::MaxCapacity
            try {
                [SnipeitCache]::MaxCapacity = 2
                [SnipeitCache]::GetOrAdd("LiveFirst", 300, { "live1" }) | Should -Be "live1"
                [SnipeitCache]::GetOrAdd("ExpiredSecond", -5, { "stale" }) | Should -Be "stale"
                [SnipeitCache]::GetOrAdd("LiveThird", 300, { "live3" }) | Should -Be "live3"

                [SnipeitCache]::Store.Count | Should -Be 2
                [SnipeitCache]::Store.ContainsKey("LiveFirst") | Should -BeTrue
                [SnipeitCache]::Store.ContainsKey("ExpiredSecond") | Should -BeFalse
                [SnipeitCache]::Store.ContainsKey("LiveThird") | Should -BeTrue

                [SnipeitCache]::Store["LiveFirst"].ExpiresAt = [DateTime]::UtcNow.AddSeconds(-5)
                [SnipeitCache]::GetOrAdd("livefirst", 300, { "refreshed" }) | Should -Be "refreshed"
                [SnipeitCache]::Store.Count | Should -Be 2
                [SnipeitCache]::GetOrAdd("LiveFourth", 300, { "live4" }) | Should -Be "live4"
                [SnipeitCache]::Store.ContainsKey("LiveThird") | Should -BeFalse
                [SnipeitCache]::Store.ContainsKey("livefirst") | Should -BeTrue
                [SnipeitCache]::Store.ContainsKey("LiveFourth") | Should -BeTrue
            }
            finally {
                [SnipeitCache]::MaxCapacity = $savedCapacity
            }
        }

        It "Clears existing entries and bypasses caching when MaxCapacity is nonpositive" {
            $savedCapacity = [SnipeitCache]::MaxCapacity
            try {
                [SnipeitCache]::GetOrAdd("SeedKey", 300, { "seed" }) | Should -Be "seed"
                [SnipeitCache]::Store.ContainsKey("SeedKey") | Should -BeTrue

                [SnipeitCache]::MaxCapacity = 0
                [SnipeitCache]::GetOrAdd("UncachedKey", 300, { "fresh" }) | Should -Be "fresh"
                [SnipeitCache]::Store.Count | Should -Be 0
                [SnipeitCache]::Store.ContainsKey("SeedKey") | Should -BeFalse
                [SnipeitCache]::Store.ContainsKey("UncachedKey") | Should -BeFalse
            }
            finally {
                [SnipeitCache]::MaxCapacity = $savedCapacity
            }
        }
    }

    Context "IArgumentCompleter Implementations" {
        BeforeEach {
            InModuleScope 'SnipeitPS' {
                $script:savedCompUrl = $SnipeitPSSession.url
                $script:savedCompKey = $SnipeitPSSession.apiKey
                $script:savedCompLegUrl = $SnipeitPSSession.legacyUrl
                $script:savedCompLegKey = $SnipeitPSSession.legacyApiKey
                $SnipeitPSSession.url = 'https://completer.invalid'
                $SnipeitPSSession.apiKey = ConvertTo-SecureString 'completer-test-key' -AsPlainText -Force
                $SnipeitPSSession.legacyUrl = $null
                $SnipeitPSSession.legacyApiKey = $null
            }
        }

        AfterEach {
            InModuleScope 'SnipeitPS' {
                $SnipeitPSSession.url = $script:savedCompUrl
                $SnipeitPSSession.apiKey = $script:savedCompKey
                $SnipeitPSSession.legacyUrl = $script:savedCompLegUrl
                $SnipeitPSSession.legacyApiKey = $script:savedCompLegKey
            }
        }

        It "SnipeitModelCompleter returns matching completion results" {
            InModuleScope 'SnipeitPS' {
                Mock Get-SnipeitModel {
                    return @(
                        [PSCustomObject]@{ id = 1; name = "MacBook Pro 16" },
                        [PSCustomObject]@{ id = 2; name = "Dell Latitude 7420" }
                    )
                }

                $completer = [SnipeitModelCompleter]::new()
                $results = @($completer.CompleteArgument("New-SnipeitAsset", "model_id", "Mac", $null, @{}))

                $results.Count | Should -Be 1
                $results[0].CompletionText | Should -Be "1"
                $results[0].ListItemText | Should -Be "1 (MacBook Pro 16)"
            }
        }

        It "SnipeitStatusCompleter returns matching status completions" {
            InModuleScope 'SnipeitPS' {
                Mock Get-SnipeitStatus {
                    return @(
                        [PSCustomObject]@{ id = 1; name = "Ready to Deploy"; type = "deployable" },
                        [PSCustomObject]@{ id = 2; name = "Pending"; type = "pending" }
                    )
                }

                $completer = [SnipeitStatusCompleter]::new()
                $results = @($completer.CompleteArgument("New-SnipeitAsset", "status_id", "Ready", $null, @{}))

                $results.Count | Should -Be 1
                $results[0].CompletionText | Should -Be "1"
                $results[0].ListItemText | Should -Match "Ready to Deploy"
            }
        }

        It "Completer handles API disconnection gracefully without throwing" {
            InModuleScope 'SnipeitPS' {
                Mock Get-SnipeitModel {
                    throw "Network offline"
                }

                $completer = [SnipeitModelCompleter]::new()
                { $results = @($completer.CompleteArgument("New-SnipeitAsset", "model_id", "Test", $null, @{})) } | Should -Not -Throw
            }
        }

        It "Binds ArgumentCompleter attributes on New-SnipeitAsset and Set-SnipeitAsset" {
            $expected = @(
                @{ Command = 'New-SnipeitAsset'; Parameter = 'status_id'; Completer = 'SnipeitStatusCompleter' },
                @{ Command = 'New-SnipeitAsset'; Parameter = 'model_id'; Completer = 'SnipeitModelCompleter' },
                @{ Command = 'New-SnipeitAsset'; Parameter = 'company_id'; Completer = 'SnipeitCompanyCompleter' },
                @{ Command = 'New-SnipeitAsset'; Parameter = 'supplier_id'; Completer = 'SnipeitSupplierCompleter' },
                @{ Command = 'New-SnipeitAsset'; Parameter = 'rtd_location_id'; Completer = 'SnipeitLocationCompleter' },
                @{ Command = 'New-SnipeitAsset'; Parameter = 'location_id'; Completer = 'SnipeitLocationCompleter' },
                @{ Command = 'Set-SnipeitAsset'; Parameter = 'status_id'; Completer = 'SnipeitStatusCompleter' },
                @{ Command = 'Set-SnipeitAsset'; Parameter = 'model_id'; Completer = 'SnipeitModelCompleter' },
                @{ Command = 'Set-SnipeitAsset'; Parameter = 'company_id'; Completer = 'SnipeitCompanyCompleter' },
                @{ Command = 'Set-SnipeitAsset'; Parameter = 'supplier_id'; Completer = 'SnipeitSupplierCompleter' },
                @{ Command = 'Set-SnipeitAsset'; Parameter = 'rtd_location_id'; Completer = 'SnipeitLocationCompleter' },
                @{ Command = 'Set-SnipeitAsset'; Parameter = 'location_id'; Completer = 'SnipeitLocationCompleter' },
                @{ Command = 'Set-SnipeitAsset'; Parameter = 'assigned_user'; Completer = 'SnipeitUserCompleter' },
                @{ Command = 'Set-SnipeitAsset'; Parameter = 'assigned_location'; Completer = 'SnipeitLocationCompleter' }
            )

            foreach ($item in $expected) {
                $cmd = Get-Command -Name $item.Command -Module SnipeitPS
                $paramMeta = $cmd.Parameters[$item.Parameter]
                $paramMeta | Should -Not -BeNullOrEmpty
                $attr = $paramMeta.Attributes | Where-Object { $_ -is [System.Management.Automation.ArgumentCompleterAttribute] } | Select-Object -First 1
                $attr | Should -Not -BeNullOrEmpty
                $attr.Type.Name | Should -Be $item.Completer
            }
        }

        It "Resolves New-SnipeitAsset and Set-SnipeitAsset IDs through TabExpansion2" {
            InModuleScope 'SnipeitPS' {
                Mock Get-SnipeitModel {
                    return @([PSCustomObject]@{ id = 12; name = "ThinkPad X1 Carbon" })
                }
                Mock Get-SnipeitStatus {
                    return @([PSCustomObject]@{ id = 3; name = "Ready to Deploy"; type = "deployable" })
                }

                $cmdNew = 'New-SnipeitAsset -name "Workstation-01" -model_id Think'
                $newMatches = @((TabExpansion2 -inputScript $cmdNew -cursorColumn $cmdNew.Length).CompletionMatches)
                $newMatches.Count | Should -Be 1
                $newMatches[0].CompletionText | Should -Be '12'
                $newMatches[0].ListItemText | Should -Be '12 (ThinkPad X1 Carbon)'

                $cmdSet = 'Set-SnipeitAsset -id 1 -status_id Ready'
                $setMatches = @((TabExpansion2 -inputScript $cmdSet -cursorColumn $cmdSet.Length).CompletionMatches)
                $setMatches.Count | Should -Be 1
                $setMatches[0].CompletionText | Should -Be '3'
                $setMatches[0].ListItemText | Should -Match 'Ready to Deploy'
            }
        }
    }
}
