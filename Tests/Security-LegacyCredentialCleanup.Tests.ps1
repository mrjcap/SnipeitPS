BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

BeforeAll {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Legacy credential cleanup and input validation' {
    InModuleScope SnipeitPS {
        BeforeAll {
            function ConvertTo-TestSecureSecret {
                param([string]$Value)
                $sec = [System.Security.SecureString]::new()
                foreach ($ch in $Value.ToCharArray()) { $sec.AppendChar($ch) }
                $sec.MakeReadOnly()
                return $sec
            }
            $script:sessionKeysToTrack = @(
                'url', 'apiKey', 'legacyUrl', 'legacyApiKey',
                'throttleLimit', 'throttleThreshold', 'throttleMode',
                'throttlePeriod', 'throttledRequests', 'lastRequestFileTime'
            )
        }

        BeforeEach {
            $script:prevSkipPreflight = $env:SNIPEITPS_SKIP_PREFLIGHT
            $env:SNIPEITPS_SKIP_PREFLIGHT = $null
            $script:savedPresence = @{}
            $script:savedValues = @{}
            foreach ($k in $script:sessionKeysToTrack) {
                $present = $script:SnipeitPSSession.Contains($k)
                $script:savedPresence[$k] = $present
                if ($present) {
                    $script:savedValues[$k] = $script:SnipeitPSSession[$k]
                }
            }

            $script:SnipeitPSSession['url'] = 'https://primary.invalid'
            $script:SnipeitPSSession['apiKey'] = ConvertTo-TestSecureSecret 'primary-key'
            $script:SnipeitPSSession['legacyUrl'] = $null
            $script:SnipeitPSSession['legacyApiKey'] = $null
            $script:SnipeitPSSession['throttleLimit'] = 0

            Mock Invoke-RestMethod { throw 'Unexpected network call in Security-LegacyCredentialCleanup.Tests.ps1' }
        }

        AfterEach {
            $env:SNIPEITPS_SKIP_PREFLIGHT = $script:prevSkipPreflight
            foreach ($k in $script:sessionKeysToTrack) {
                if ($script:savedPresence[$k]) {
                    $script:SnipeitPSSession[$k] = $script:savedValues[$k]
                }
                elseif ($script:SnipeitPSSession.Contains($k)) {
                    $script:SnipeitPSSession.Remove($k)
                }
            }
        }

        It 'Clears legacyUrl and legacyApiKey unconditionally via Exit-SnipeitLegacyOverride even under WhatIfPreference and ConfirmPreference' {
            Enter-SnipeitLegacyOverride -Url 'https://staging.invalid/' -ApiKey 'secret-legacy-key'
            $script:SnipeitPSSession['legacyUrl'] | Should -Be 'https://staging.invalid'
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeOfType ([System.Security.SecureString])

            $prevWhatIf = $WhatIfPreference
            $prevConfirm = $ConfirmPreference
            try {
                $WhatIfPreference = $true
                $ConfirmPreference = 'Low'
                Exit-SnipeitLegacyOverride
            }
            finally {
                $WhatIfPreference = $prevWhatIf
                $ConfirmPreference = $prevConfirm
            }

            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
        }

        It 'Honors ShouldProcess on guarded Set-SnipeitPSLegacyUrl, Set-SnipeitPSLegacyApiKey, and Reset-SnipeitPSLegacyApi entry points' {
            Set-SnipeitPSLegacyUrl -url 'https://whatif-only.invalid' -WhatIf
            Set-SnipeitPSLegacyApiKey -apiKey 'whatif-only-key' -WhatIf
            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty

            Set-SnipeitPSLegacyUrl -url 'https://confirmed.invalid/' -Confirm:$false
            Set-SnipeitPSLegacyApiKey -apiKey 'confirmed-key' -Confirm:$false
            $script:SnipeitPSSession['legacyUrl'] | Should -Be 'https://confirmed.invalid'
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeOfType ([System.Security.SecureString])

            Reset-SnipeitPSLegacyApi -WhatIf
            $script:SnipeitPSSession['legacyUrl'] | Should -Be 'https://confirmed.invalid'
            $script:SnipeitPSSession['legacyApiKey'] | Should -Not -BeNullOrEmpty

            Reset-SnipeitPSLegacyApi -Confirm:$false
            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
        }

        It 'Validates absolute HTTPS URLs and trims whitespace in Set-SnipeitPSLegacyUrl' {
            Set-SnipeitPSLegacyUrl -url '  https://trimmed.invalid/sub/  ' -Confirm:$false
            $script:SnipeitPSSession['legacyUrl'] | Should -Be 'https://trimmed.invalid/sub'

            Set-SnipeitPSLegacyUrl -url ([uri]'https://uri-object.invalid/') -Confirm:$false
            $script:SnipeitPSSession['legacyUrl'] | Should -Be 'https://uri-object.invalid'

            { Set-SnipeitPSLegacyUrl -url $null -Confirm:$false } | Should -Throw '*absolute HTTPS URL*'
            { Set-SnipeitPSLegacyUrl -url '   ' -Confirm:$false } | Should -Throw '*absolute HTTPS URL*'
            { Set-SnipeitPSLegacyUrl -url 'http://insecure.invalid' -Confirm:$false } | Should -Throw '*absolute HTTPS URL*'
            { Set-SnipeitPSLegacyUrl -url '/relative/path' -Confirm:$false } | Should -Throw '*absolute HTTPS URL*'
            { Set-SnipeitPSLegacyUrl -url 'https://user:pass@creds.invalid' -Confirm:$false } | Should -Throw '*embedded credentials*'
            { Set-SnipeitPSLegacyUrl -url 'https://@emptyuser.invalid' -Confirm:$false } | Should -Throw '*embedded credentials*'
            { Set-SnipeitPSLegacyUrl -url 'https://query.invalid?x=1' -Confirm:$false } | Should -Throw '*query string or fragment*'
            { Set-SnipeitPSLegacyUrl -url 'https://frag.invalid#section' -Confirm:$false } | Should -Throw '*query string or fragment*'
            { Set-SnipeitPSLegacyUrl -url 'https://backslash.invalid/sub\' -Confirm:$false } | Should -Throw '*backslashes*'
            { Set-SnipeitPSLegacyUrl -url 'https://traversal.invalid/a/../b' -Confirm:$false } | Should -Throw '*dot-segment traversal*'
            { Set-SnipeitPSLegacyUrl -url 'https://encoded.invalid/%2e%2e/b' -Confirm:$false } | Should -Throw '*encoded path separators*'
        }

        It 'Rejects empty or whitespace-only API keys in Set-SnipeitPSLegacyApiKey' {
            { Set-SnipeitPSLegacyApiKey -apiKey '' -Confirm:$false } | Should -Throw '*empty or whitespace*'
            { Set-SnipeitPSLegacyApiKey -apiKey '   ' -Confirm:$false } | Should -Throw '*empty or whitespace*'
        }

        It 'Validates both inputs atomically in Enter-SnipeitLegacyOverride before updating session state' {
            Enter-SnipeitLegacyOverride -Url 'https://original.invalid' -ApiKey 'original-key'
            { Enter-SnipeitLegacyOverride -Url 'https://partial-write.invalid' -ApiKey '   ' } |
            Should -Throw '*empty or whitespace*'
            $script:SnipeitPSSession['legacyUrl'] | Should -Be 'https://original.invalid'
        }

        It 'Rejects explicitly empty, embedded-credential, query, fragment, or Session-conflicting legacy inputs before HTTP' {
            Mock Invoke-SnipeitMethod { throw 'Invoke-SnipeitMethod must not execute when legacy inputs are invalid' }
            $explicitSession = [SnipeitSession]::new('https://explicit.invalid', (ConvertTo-TestSecureSecret 'explicit-key'))

            { New-SnipeitAsset -status_id 1 -model_id 1 -apiKey '' -Confirm:$false -WarningAction SilentlyContinue } |
            Should -Throw '*empty or whitespace*'
            { New-SnipeitAsset -status_id 1 -model_id 1 -url '' -Confirm:$false -WarningAction SilentlyContinue } |
            Should -Throw '*absolute HTTPS URL*'
            { New-SnipeitAsset -status_id 1 -model_id 1 -url 'https://user:pass@tenant-b.invalid' -apiKey 'k' -Confirm:$false -WarningAction SilentlyContinue } |
            Should -Throw '*embedded credentials*'
            { New-SnipeitAsset -status_id 1 -model_id 1 -url 'https://tenant-b.invalid?a=1' -apiKey 'k' -Confirm:$false -WarningAction SilentlyContinue } |
            Should -Throw '*query string or fragment*'
            { New-SnipeitAsset -status_id 1 -model_id 1 -Session $explicitSession -url 'https://tenant-b.invalid' -apiKey 'k' -Confirm:$false -WarningAction SilentlyContinue } |
            Should -Throw '*Cannot combine -Session*'
            { Set-SnipeitAsset -id 7 -name 'EmptyLegacy' -apiKey '' -Confirm:$false -WarningAction SilentlyContinue } |
            Should -Throw '*empty or whitespace*'
            { Set-SnipeitAsset -id 7 -name 'EmptyLegacy' -url '' -Confirm:$false -WarningAction SilentlyContinue } |
            Should -Throw '*absolute HTTPS URL*'
            { Set-SnipeitAsset -id 7 -name 'ConflictLegacy' -Session $explicitSession -apiKey 'k' -Confirm:$false -WarningAction SilentlyContinue } |
            Should -Throw '*Cannot combine -Session*'
            Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
        }

        It 'Routes New-SnipeitAsset and Set-SnipeitAsset legacy overrides via a request-local SnipeitSession without mutating module state' {
            $script:captured = [System.Collections.Generic.List[object]]::new()
            Mock Invoke-RestMethod {
                param($Uri, $Method, $Headers)
                $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
                $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
                $script:captured.Add([pscustomobject]@{
                        Uri    = [string]$Uri
                        Method = [string]$Method
                        Auth   = [string]$Headers['Authorization']
                    })
                if ($Method -eq 'GET' -and [string]$Uri -like '*/api/v1/hardware/99') {
                    return [pscustomobject]@{ id = 99; assigned_to = $null }
                }
                return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 7 } }
            }

            $null = New-SnipeitAsset -url 'https://tenant-b.invalid/' -apiKey 'key-tenant-b' -status_id 1 -model_id 1 -name 'LocalNew' -Confirm:$false -WarningAction SilentlyContinue
            $null = Set-SnipeitAsset -id 7 -assigned_asset 99 -url 'https://tenant-b.invalid' -apiKey 'key-tenant-b' -Confirm:$false -WarningAction SilentlyContinue
            $null = Set-SnipeitAsset -id 7, 8 -name 'BulkLocal' -url 'https://tenant-b.invalid' -apiKey 'key-tenant-b' -Confirm:$false -WarningAction SilentlyContinue

            $script:captured.Count | Should -Be 4
            foreach ($call in $script:captured) {
                $call.Uri | Should -BeLike 'https://tenant-b.invalid/*'
                $call.Auth | Should -Be 'Bearer key-tenant-b'
            }
            $script:captured[0].Uri | Should -Be 'https://tenant-b.invalid/api/v1/hardware'
            $script:captured[1].Uri | Should -Be 'https://tenant-b.invalid/api/v1/hardware/99'
            $script:captured[2].Uri | Should -Be 'https://tenant-b.invalid/api/v1/hardware/7'
            $script:captured[3].Uri | Should -Be 'https://tenant-b.invalid/api/v1/hardware/bulk'
            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
        }

        It 'Does not leak legacy override credentials to downstream pipeline commands or after failure' {
            $script:captured = [System.Collections.Generic.List[object]]::new()
            Mock Invoke-RestMethod {
                param($Uri, $Method, $Headers)
                $script:captured.Add([pscustomobject]@{
                        Uri    = [string]$Uri
                        Method = [string]$Method
                        Auth   = [string]$Headers['Authorization']
                    })
                return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 42 } }
            }

            $null = New-SnipeitAsset -url 'https://tenant-b.invalid' -apiKey 'key-tenant-b' -status_id 1 -model_id 1 -name 'PipeTest' -Confirm:$false -WarningAction SilentlyContinue |
            ForEach-Object { Invoke-SnipeitMethod -Api '/api/v1/hardware/42' -Method GET }

            $script:captured.Count | Should -Be 2
            $script:captured[0].Uri | Should -Be 'https://tenant-b.invalid/api/v1/hardware'
            $script:captured[0].Auth | Should -Be 'Bearer key-tenant-b'
            $script:captured[1].Uri | Should -Be 'https://primary.invalid/api/v1/hardware/42'
            $script:captured[1].Auth | Should -Be 'Bearer primary-key'

            Mock Invoke-SnipeitMethod {
                $Session | Should -BeOfType ([SnipeitSession])
                $Session.Url | Should -Be 'https://tenant-b.invalid'
                $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
                $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
                $script:WhatIfPreference = $true
                throw [System.InvalidOperationException]::new('Simulated failure')
            }

            $prevWhatIf = $script:WhatIfPreference
            try {
                { Set-SnipeitAsset -id 7 -name 'FailTest' -url 'https://tenant-b.invalid' -apiKey 'temp-secret' -Confirm:$false -WarningAction SilentlyContinue } |
                Should -Throw '*Simulated failure*'
            }
            finally {
                $script:WhatIfPreference = $prevWhatIf
            }
            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
        }

        It 'Rejects URL-only legacy overrides targeting a different host or base path while allowing exact base URL matches and apiKey-only overrides' {
            $script:captured = [System.Collections.Generic.List[object]]::new()
            Mock Invoke-RestMethod {
                param($Uri, $Headers)
                $script:captured.Add([pscustomobject]@{
                        Uri  = [string]$Uri
                        Auth = [string]$Headers['Authorization']
                    })
                return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 11 } }
            }

            { New-SnipeitAsset -url 'https://tenant-b.invalid' -status_id 1 -model_id 1 -name 'DiffHost' -Confirm:$false -WarningAction SilentlyContinue } |
            Should -Throw '*requires -apiKey*'
            { New-SnipeitAsset -url 'https://primary.invalid/other-app' -status_id 1 -model_id 1 -name 'DiffPath' -Confirm:$false -WarningAction SilentlyContinue } |
            Should -Throw '*requires -apiKey*'
            $script:captured.Count | Should -Be 0

            $null = New-SnipeitAsset -url 'https://PRIMARY.INVALID/' -status_id 1 -model_id 1 -name 'SameBase' -Confirm:$false -WarningAction SilentlyContinue
            $null = New-SnipeitAsset -apiKey 'alt-primary-key' -status_id 1 -model_id 1 -name 'AltKey' -Confirm:$false -WarningAction SilentlyContinue

            $script:captured.Count | Should -Be 2
            $script:captured[0].Uri | Should -Be 'https://PRIMARY.INVALID/api/v1/hardware'
            $script:captured[0].Auth | Should -Be 'Bearer primary-key'
            $script:captured[1].Uri | Should -Be 'https://primary.invalid/api/v1/hardware'
            $script:captured[1].Auth | Should -Be 'Bearer alt-primary-key'
        }

        It 'Supports standalone legacy -url and -apiKey without a prior global session and honors WhatIf without HTTP or state mutation' {
            $script:captured = [System.Collections.Generic.List[object]]::new()
            Mock Invoke-RestMethod {
                param($Uri, $Headers)
                $script:captured.Add([pscustomobject]@{
                        Uri  = [string]$Uri
                        Auth = [string]$Headers['Authorization']
                    })
                return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 12 } }
            }

            $script:SnipeitPSSession['url'] = $null
            $script:SnipeitPSSession['apiKey'] = $null

            $null = New-SnipeitAsset -url 'https://standalone.invalid' -apiKey 'standalone-key' -status_id 1 -model_id 1 -name 'WhatIfStandalone' -WhatIf -WarningAction SilentlyContinue
            $script:captured.Count | Should -Be 0

            $null = New-SnipeitAsset -url 'https://standalone.invalid' -apiKey 'standalone-key' -status_id 1 -model_id 1 -name 'Standalone' -Confirm:$false -WarningAction SilentlyContinue
            $script:captured.Count | Should -Be 1
            $script:captured[0].Uri | Should -Be 'https://standalone.invalid/api/v1/hardware'
            $script:captured[0].Auth | Should -Be 'Bearer standalone-key'
            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
        }

        It 'Preserves base session throttle settings and queue when legacy override targets the same base URL' {
            $queue = [System.Collections.Generic.Queue[long]]::new()
            $script:SnipeitPSSession['throttleLimit'] = 60
            $script:SnipeitPSSession['throttleThreshold'] = 80
            $script:SnipeitPSSession['throttleMode'] = 'Adaptive'
            $script:SnipeitPSSession['throttlePeriod'] = 30000
            $script:SnipeitPSSession['throttledRequests'] = $queue

            $sameSession = Resolve-SnipeitLegacySession -ApiKey 'alt-key'
            $sameSession.ThrottleLimit | Should -Be 60
            $sameSession.ThrottleThreshold | Should -Be 80
            $sameSession.ThrottleMode | Should -Be 'Adaptive'
            $sameSession.ThrottlePeriod | Should -Be 30000
            [object]::ReferenceEquals($sameSession.ThrottledRequests, $queue) | Should -BeTrue

            $script:SnipeitPSSession['throttlePeriod'] = 0
            $zeroPeriodSession = Resolve-SnipeitLegacySession -ApiKey 'alt-key-zero'
            $zeroPeriodSession.ThrottlePeriod | Should -Be 0

            $otherSession = Resolve-SnipeitLegacySession -Url 'https://tenant-b.invalid' -ApiKey 'other-key'
            $otherSession.ThrottleLimit | Should -Be 0
            [object]::ReferenceEquals($otherSession.ThrottledRequests, $queue) | Should -BeFalse
        }

        It 'Preserves Constant-mode throttle spacing across sequential same-URL legacy overrides and primary-session calls' {
            $queue = [System.Collections.Generic.Queue[long]]::new()
            $script:SnipeitPSSession['throttleLimit'] = 2
            $script:SnipeitPSSession['throttleMode'] = 'Constant'
            $script:SnipeitPSSession['throttlePeriod'] = 60000
            $script:SnipeitPSSession['throttledRequests'] = $queue
            $script:SnipeitPSSession['lastRequestFileTime'] = 0L

            $script:recordedSleeps = [System.Collections.Generic.List[int]]::new()
            Mock Start-Sleep {
                param($Milliseconds)
                $script:recordedSleeps.Add([int]$Milliseconds)
            }

            $firstOverride = Resolve-SnipeitLegacySession -ApiKey 'alt-key-1'
            Wait-SnipeitSessionThrottle -Session $firstOverride
            $secondOverride = Resolve-SnipeitLegacySession -ApiKey 'alt-key-2'
            Wait-SnipeitSessionThrottle -Session $secondOverride
            Wait-SnipeitSessionThrottle -Session $script:SnipeitPSSession

            $script:recordedSleeps.Count | Should -Be 2
            $script:recordedSleeps[0] | Should -BeGreaterThan 25000
            $script:recordedSleeps[1] | Should -BeGreaterThan 55000
        }

        It 'Clears stale legacy overrides on successful Connect-SnipeitPS and restores on failed Connect-SnipeitPS' {
            Enter-SnipeitLegacyOverride -Url 'https://stale-legacy.invalid' -ApiKey 'stale-key'

            Mock Test-SnipeitPSConnection { return $false }
            { Connect-SnipeitPS -url 'https://bad-tenant.invalid' -apiKey 'bad-key' } | Should -Throw '*Cannot verify connection*'
            $script:SnipeitPSSession['legacyUrl'] | Should -Be 'https://stale-legacy.invalid'
            $script:SnipeitPSSession['legacyApiKey'] | Should -Not -BeNullOrEmpty

            Mock Test-SnipeitPSConnection { return $true }
            Connect-SnipeitPS -url 'https://good-tenant.invalid' -apiKey 'good-key'
            $script:SnipeitPSSession['url'] | Should -Be 'https://good-tenant.invalid'
            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
        }
    }
}
