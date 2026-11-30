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
        }

        AfterEach {
            foreach ($k in $script:sessionKeysToTrack) {
                if ($script:savedPresence[$k]) {
                    $script:SnipeitPSSession[$k] = $script:savedValues[$k]
                } elseif ($script:SnipeitPSSession.Contains($k)) {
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
            } finally {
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

        It 'Rejects explicitly empty legacy url or apiKey inputs in New-SnipeitAsset and Set-SnipeitAsset instead of falling back to the primary session' {
            Mock Invoke-SnipeitMethod { throw 'Invoke-SnipeitMethod must not execute when legacy inputs are empty' }

            { New-SnipeitAsset -status_id 1 -model_id 1 -apiKey '' -Confirm:$false -WarningAction SilentlyContinue } |
                Should -Throw '*empty or whitespace*'
            { New-SnipeitAsset -status_id 1 -model_id 1 -url '' -Confirm:$false -WarningAction SilentlyContinue } |
                Should -Throw '*absolute HTTPS URL*'
            { Set-SnipeitAsset -id 7 -name 'EmptyLegacy' -apiKey '' -Confirm:$false -WarningAction SilentlyContinue } |
                Should -Throw '*empty or whitespace*'
            { Set-SnipeitAsset -id 7 -name 'EmptyLegacy' -url '' -Confirm:$false -WarningAction SilentlyContinue } |
                Should -Throw '*absolute HTTPS URL*'
            Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
        }

        It 'Cleans up legacyApiKey in finally when Set-SnipeitAsset or New-SnipeitAsset throws even if WhatIfPreference is mutated' {
            Mock Invoke-SnipeitMethod {
                $script:SnipeitPSSession['legacyUrl'] | Should -Be 'https://tenant-b.invalid'
                $script:WhatIfPreference = $true
                throw [System.InvalidOperationException]::new('Simulated failure')
            }

            { New-SnipeitAsset -url 'http://insecure.invalid' -apiKey 'temp-secret' -status_id 1 -model_id 1 -Confirm:$false -WarningAction SilentlyContinue } |
                Should -Throw '*absolute HTTPS URL*'
            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty

            $prevWhatIf = $script:WhatIfPreference
            try {
                { Set-SnipeitAsset -id 7 -name 'FailTest' -url 'https://tenant-b.invalid' -apiKey 'temp-secret' -Confirm:$false -WarningAction SilentlyContinue } |
                    Should -Throw '*Simulated failure*'
            } finally {
                $script:WhatIfPreference = $prevWhatIf
            }
            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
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
