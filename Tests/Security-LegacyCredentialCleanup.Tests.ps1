BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Legacy credential cleanup and input validation' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $script:savedUrl = $script:SnipeitPSSession['url']
            $script:savedApiKey = $script:SnipeitPSSession['apiKey']
            $script:savedLegacyUrl = $script:SnipeitPSSession['legacyUrl']
            $script:savedLegacyApiKey = $script:SnipeitPSSession['legacyApiKey']
            $script:savedThrottleLimit = $script:SnipeitPSSession['throttleLimit']

            $script:SnipeitPSSession['url'] = 'https://primary.invalid'
            $script:SnipeitPSSession['apiKey'] = ConvertTo-SecureString 'primary-key' -AsPlainText -Force
            $script:SnipeitPSSession['legacyUrl'] = $null
            $script:SnipeitPSSession['legacyApiKey'] = $null
            $script:SnipeitPSSession['throttleLimit'] = 0
        }

        AfterEach {
            $script:SnipeitPSSession['url'] = $script:savedUrl
            $script:SnipeitPSSession['apiKey'] = $script:savedApiKey
            $script:SnipeitPSSession['legacyUrl'] = $script:savedLegacyUrl
            $script:SnipeitPSSession['legacyApiKey'] = $script:savedLegacyApiKey
            $script:SnipeitPSSession['throttleLimit'] = $script:savedThrottleLimit
        }

        It 'Clears legacyUrl and legacyApiKey unconditionally even under WhatIfPreference and ConfirmPreference' {
            Set-SnipeitPSLegacyUrl -url 'https://staging.invalid/'
            Set-SnipeitPSLegacyApiKey -apiKey 'secret-legacy-key'
            $script:SnipeitPSSession['legacyUrl'] | Should -Be 'https://staging.invalid'
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeOfType ([System.Security.SecureString])

            $prevWhatIf = $WhatIfPreference
            $prevConfirm = $ConfirmPreference
            try {
                $WhatIfPreference = $true
                $ConfirmPreference = 'Low'
                Reset-SnipeitPSLegacyApi
            } finally {
                $WhatIfPreference = $prevWhatIf
                $ConfirmPreference = $prevConfirm
            }

            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
        }

        It 'Validates absolute HTTPS URLs and trims whitespace in Set-SnipeitPSLegacyUrl' {
            Set-SnipeitPSLegacyUrl -url '  https://trimmed.invalid/sub/  '
            $script:SnipeitPSSession['legacyUrl'] | Should -Be 'https://trimmed.invalid/sub'

            Set-SnipeitPSLegacyUrl -url ([uri]'https://uri-object.invalid/')
            $script:SnipeitPSSession['legacyUrl'] | Should -Be 'https://uri-object.invalid'

            { Set-SnipeitPSLegacyUrl -url $null } | Should -Throw '*absolute HTTPS URL*'
            { Set-SnipeitPSLegacyUrl -url '   ' } | Should -Throw '*absolute HTTPS URL*'
            { Set-SnipeitPSLegacyUrl -url 'http://insecure.invalid' } | Should -Throw '*absolute HTTPS URL*'
            { Set-SnipeitPSLegacyUrl -url '/relative/path' } | Should -Throw '*absolute HTTPS URL*'
        }

        It 'Rejects empty or whitespace-only API keys in Set-SnipeitPSLegacyApiKey' {
            { Set-SnipeitPSLegacyApiKey -apiKey '' } | Should -Throw '*empty or whitespace*'
            { Set-SnipeitPSLegacyApiKey -apiKey '   ' } | Should -Throw '*empty or whitespace*'
        }

        It 'Cleans up legacyApiKey if Set-SnipeitPSLegacyUrl throws on invalid URL inside New-SnipeitAsset' {
            Mock Invoke-SnipeitMethod { throw 'Must not reach Invoke-SnipeitMethod on invalid legacy URL' }

            { New-SnipeitAsset -url 'http://insecure.invalid' -apiKey 'temp-secret' -status_id 1 -model_id 1 -Confirm:$false -WarningAction SilentlyContinue } |
                Should -Throw '*absolute HTTPS URL*'

            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
        }

        It 'Clears stale legacy overrides on successful Connect-SnipeitPS and restores on failed Connect-SnipeitPS' {
            Set-SnipeitPSLegacyUrl -url 'https://stale-legacy.invalid'
            Set-SnipeitPSLegacyApiKey -apiKey 'stale-key'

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
