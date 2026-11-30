BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Legacy -url and -apiKey override tenant routing' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $script:savedUrl = $script:SnipeitPSSession['url']
            $script:savedApiKey = $script:SnipeitPSSession['apiKey']
            $script:savedLegacyUrl = $script:SnipeitPSSession['legacyUrl']
            $script:savedLegacyApiKey = $script:SnipeitPSSession['legacyApiKey']
            $script:savedThrottleLimit = $script:SnipeitPSSession['throttleLimit']

            $script:SnipeitPSSession['url'] = 'https://tenant-a.invalid'
            $script:SnipeitPSSession['apiKey'] = ConvertTo-SecureString 'key-tenant-a' -AsPlainText -Force
            $script:SnipeitPSSession['legacyUrl'] = $null
            $script:SnipeitPSSession['legacyApiKey'] = $null
            $script:SnipeitPSSession['throttleLimit'] = 0

            $script:captured = [System.Collections.Generic.List[object]]::new()
            Mock Invoke-RestMethod {
                param($Uri, $Method, $Headers)
                $script:captured.Add([pscustomobject]@{
                    Uri    = [string]$Uri
                    Method = [string]$Method
                    Auth   = [string]$Headers['Authorization']
                })
                return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 99 } }
            }
        }

        AfterEach {
            $script:SnipeitPSSession['url'] = $script:savedUrl
            $script:SnipeitPSSession['apiKey'] = $script:savedApiKey
            $script:SnipeitPSSession['legacyUrl'] = $script:savedLegacyUrl
            $script:SnipeitPSSession['legacyApiKey'] = $script:savedLegacyApiKey
            $script:SnipeitPSSession['throttleLimit'] = $script:savedThrottleLimit
        }

        It 'Routes New-SnipeitAsset legacy -url and -apiKey to Tenant B instead of globally connected Tenant A' {
            $null = New-SnipeitAsset -url 'https://tenant-b.invalid/' -apiKey 'key-tenant-b' -status_id 1 -model_id 1 -name 'CrossTenantNew' -Confirm:$false -WarningAction SilentlyContinue
            $script:captured.Count | Should -Be 1
            $script:captured[0].Uri | Should -Be 'https://tenant-b.invalid/api/v1/hardware'
            $script:captured[0].Auth | Should -Be 'Bearer key-tenant-b'
            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
        }

        It 'Routes Set-SnipeitAsset legacy -url and -apiKey to Tenant B instead of globally connected Tenant A' {
            $null = Set-SnipeitAsset -id 5 -name 'CrossTenantSet' -url 'https://tenant-b.invalid' -apiKey 'key-tenant-b' -Confirm:$false -WarningAction SilentlyContinue
            $script:captured.Count | Should -Be 1
            $script:captured[0].Uri | Should -Be 'https://tenant-b.invalid/api/v1/hardware/5'
            $script:captured[0].Auth | Should -Be 'Bearer key-tenant-b'
            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
        }

        It 'Allows legacy -url and -apiKey without a prior global Connect-SnipeitPS session' {
            $script:SnipeitPSSession['url'] = $null
            $script:SnipeitPSSession['apiKey'] = $null

            $null = New-SnipeitAsset -url 'https://standalone.invalid' -apiKey 'standalone-key' -status_id 1 -model_id 1 -name 'Standalone' -Confirm:$false -WarningAction SilentlyContinue
            $script:captured.Count | Should -Be 1
            $script:captured[0].Uri | Should -Be 'https://standalone.invalid/api/v1/hardware'
            $script:captured[0].Auth | Should -Be 'Bearer standalone-key'
        }

        It 'Allows legacy -apiKey override against the globally connected Tenant A URL' {
            $null = New-SnipeitAsset -apiKey 'alt-key-tenant-a' -status_id 1 -model_id 1 -name 'AltKey' -Confirm:$false -WarningAction SilentlyContinue
            $script:captured.Count | Should -Be 1
            $script:captured[0].Uri | Should -Be 'https://tenant-a.invalid/api/v1/hardware'
            $script:captured[0].Auth | Should -Be 'Bearer alt-key-tenant-a'
        }

        It 'Refuses cross-host legacy -url override without -apiKey to prevent active bearer token exfiltration' {
            { New-SnipeitAsset -url 'https://tenant-b.invalid' -status_id 1 -model_id 1 -name 'NoKey' -Confirm:$false -WarningAction SilentlyContinue } |
                Should -Throw '*requires -apiKey*'
            $script:captured.Count | Should -Be 0
            $script:SnipeitPSSession['legacyUrl'] | Should -BeNullOrEmpty
            $script:SnipeitPSSession['legacyApiKey'] | Should -BeNullOrEmpty
        }

        It 'Allows same-origin legacy -url subpath override without -apiKey' {
            $null = New-SnipeitAsset -url 'https://tenant-a.invalid/snipeit/' -status_id 1 -model_id 1 -name 'Subpath' -Confirm:$false -WarningAction SilentlyContinue
            $script:captured.Count | Should -Be 1
            $script:captured[0].Uri | Should -Be 'https://tenant-a.invalid/snipeit/api/v1/hardware'
            $script:captured[0].Auth | Should -Be 'Bearer key-tenant-a'
        }

        It 'Never overrides an explicit SnipeitSession with global legacy override fields' {
            $script:SnipeitPSSession['legacyUrl'] = 'https://stale-legacy.invalid'
            $script:SnipeitPSSession['legacyApiKey'] = ConvertTo-SecureString 'stale-key' -AsPlainText -Force
            $explicitSession = [SnipeitSession]::new('https://explicit-tenant.invalid', (ConvertTo-SecureString 'explicit-key' -AsPlainText -Force))
            $explicitSession.ThrottleLimit = 0

            $null = Invoke-SnipeitMethod -Api '/api/v1/hardware' -Method GET -Session $explicitSession
            $script:captured.Count | Should -Be 1
            $script:captured[0].Uri | Should -Be 'https://explicit-tenant.invalid/api/v1/hardware'
            $script:captured[0].Auth | Should -Be 'Bearer explicit-key'
        }
    }
}
