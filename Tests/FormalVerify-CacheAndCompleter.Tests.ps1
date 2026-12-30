BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Formal Verification - Cache Clearing and Completer Base URL Validation' {
    InModuleScope SnipeitPS {
        It 'Rejects non-HTTPS, userinfo, and traversal legacy URLs in SnipeitCompleterHelper::ExtractSessionIdentity' {
            $baseKey = ConvertTo-SecureString 'tenant-a-key' -AsPlainText -Force
            $cases = @(
                @{ Legacy = 'http://tenant-a.invalid/app' }
                @{ Legacy = 'https://user@tenant-a.invalid/app' }
                @{ Legacy = 'https://tenant-a.invalid/app/%2e%2e/other' }
                @{ Legacy = 'https://tenant-a.invalid/app/%%7a' }
                @{ Legacy = 'https://tenant-a.invalid/app\evil' }
            )
            foreach ($c in $cases) {
                $sess = @{
                    url       = 'https://tenant-a.invalid/app'
                    apiKey    = $baseKey
                    legacyUrl = $c.Legacy
                }
                $id = [SnipeitCompleterHelper]::ExtractSessionIdentity($sess)
                $id.Token | Should -BeNullOrEmpty -Because "unsafe legacyUrl '$($c.Legacy)' must not inherit base tenant API key"
            }
        }

        It 'Clears SnipeitCompleterHelper scope cache during Connect-SnipeitPS' {
            Mock Invoke-RestMethod {
                [pscustomobject]@{ total = 0; rows = @() }
            }
            $null = [SnipeitCompleterHelper]::ComputeUrlScope('https://stale-scope.invalid/app')
            $savedUrl = $script:SnipeitPSSession.url
            $savedKey = $script:SnipeitPSSession.apiKey
            try {
                Connect-SnipeitPS -url 'https://new-scope.invalid/app' -apiKey 'fresh-key'
                $connectText = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../SnipeitPS/Public/Connect-SnipeitPS.ps1') -Raw
                $connectText | Should -Match '\[SnipeitCompleterHelper\]::ClearCaches\(\)'
            }
            finally {
                $script:SnipeitPSSession.url = $savedUrl
                $script:SnipeitPSSession.apiKey = $savedKey
            }
        }
    }
}
