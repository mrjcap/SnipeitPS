BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Test-SnipeitPSConnection and Connect-SnipeitPS probe soundness' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $script:savedUrl = $script:SnipeitPSSession['url']
            $script:savedApiKey = $script:SnipeitPSSession['apiKey']
            $script:savedThrottleLimit = $script:SnipeitPSSession['throttleLimit']

            $script:SnipeitPSSession['url'] = $null
            $script:SnipeitPSSession['apiKey'] = $null
            $script:SnipeitPSSession['throttleLimit'] = 0
        }

        AfterEach {
            $script:SnipeitPSSession['url'] = $script:savedUrl
            $script:SnipeitPSSession['apiKey'] = $script:savedApiKey
            $script:SnipeitPSSession['throttleLimit'] = $script:savedThrottleLimit
        }

        It 'Accepts a valid Snipe-IT instance with zero status labels (total=0, rows=[])' {
            Mock Invoke-RestMethod { return [pscustomobject]@{ total = 0; rows = @() } }

            { Connect-SnipeitPS -url 'https://empty-valid.invalid' -apiKey 'valid-key' -ErrorAction Stop } | Should -Not -Throw
            $script:SnipeitPSSession['url'] | Should -Be 'https://empty-valid.invalid'
        }

        It 'Accepts a valid Snipe-IT instance with status labels returned as a dictionary or PSObject' {
            Mock Invoke-RestMethod { return @{ total = 1; rows = @(@{ id = 1; name = 'Ready' }) } }

            { Connect-SnipeitPS -url 'https://dict-valid.invalid' -apiKey 'valid-key' -ErrorAction Stop } | Should -Not -Throw
            $script:SnipeitPSSession['url'] | Should -Be 'https://dict-valid.invalid'
        }

        It 'Rejects HTTP 200 HTML login pages and rolls back the session' {
            Mock Invoke-RestMethod { return '<html><head><title>SSO Login</title></head><body>Sign in</body></html>' }

            { Connect-SnipeitPS -url 'https://html-proxy.invalid' -apiKey 'bogus-key' -ErrorAction Stop } |
            Should -Throw '*Cannot verify connection*'
            $script:SnipeitPSSession['url'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['apiKey'] | Should -BeNullOrEmpty
        }

        It 'Rejects non-Snipe-IT JSON objects, malformed totals, string rows, and error envelopes' -ForEach @(
            @{ CaseName = 'unrelated JSON object'; Payload = [pscustomobject]@{ ok = $true } }
            @{ CaseName = 'negative total'; Payload = [pscustomobject]@{ total = -1; rows = @() } }
            @{ CaseName = 'boolean total'; Payload = [pscustomobject]@{ total = $true; rows = @() } }
            @{ CaseName = 'string rows'; Payload = [pscustomobject]@{ total = 0; rows = 'none' } }
            @{ CaseName = 'dictionary rows'; Payload = [pscustomobject]@{ total = 0; rows = @{ a = 1 } } }
            @{ CaseName = 'error status envelope'; Payload = [pscustomobject]@{ status = 'error'; total = 0; rows = @() } }
            @{ CaseName = 'scalar integer'; Payload = 200 }
        ) {
            Mock Invoke-SnipeitMethod { return $Payload }
            Test-SnipeitPSConnection | Should -BeFalse -Because "probe must reject $CaseName"
        }
    }
}
