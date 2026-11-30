BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

BeforeAll {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Legacy -url and -apiKey override tenant routing' {
    InModuleScope SnipeitPS {
        BeforeAll {
            function ConvertTo-TestSecureSecret {
                param([string]$Value)
                $sec = [System.Security.SecureString]::new()
                foreach ($ch in $Value.ToCharArray()) { $sec.AppendChar($ch) }
                $sec.MakeReadOnly()
                return $sec
            }
        }

        BeforeEach {
            $script:prevSkipPreflight = $env:SNIPEITPS_SKIP_PREFLIGHT
            $env:SNIPEITPS_SKIP_PREFLIGHT = $null
            $script:savedUrl = $script:SnipeitPSSession['url']
            $script:savedApiKey = $script:SnipeitPSSession['apiKey']
            $script:savedLegacyUrl = $script:SnipeitPSSession['legacyUrl']
            $script:savedLegacyApiKey = $script:SnipeitPSSession['legacyApiKey']
            $script:savedThrottleLimit = $script:SnipeitPSSession['throttleLimit']

            $script:SnipeitPSSession['url'] = 'https://tenant-a.invalid'
            $script:SnipeitPSSession['apiKey'] = ConvertTo-TestSecureSecret 'key-tenant-a'
            $script:SnipeitPSSession['legacyUrl'] = $null
            $script:SnipeitPSSession['legacyApiKey'] = $null
            $script:SnipeitPSSession['throttleLimit'] = 0

            $script:captured = [System.Collections.Generic.List[object]]::new()
            Mock Invoke-RestMethod {
                param($Uri, $Method, $Headers)
                $script:captured.Add([pscustomobject]@{
                    Uri    = if ($Uri -is [System.Uri]) { $Uri.OriginalString } else { [string]$Uri }
                    Method = [string]$Method
                    Auth   = [string]$Headers['Authorization']
                })
                return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 99 } }
            }
        }

        AfterEach {
            $env:SNIPEITPS_SKIP_PREFLIGHT = $script:prevSkipPreflight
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

        It 'Refuses same-origin different-base-path legacy -url override without -apiKey while allowing exact base URL matches' {
            { New-SnipeitAsset -url 'https://tenant-a.invalid/snipeit/' -status_id 1 -model_id 1 -name 'Subpath' -Confirm:$false -WarningAction SilentlyContinue } |
                Should -Throw '*requires -apiKey*'

            $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-a.invalid/snipeit/'
            { Invoke-SnipeitMethod -Api '/api/v1/hardware' -Method GET } |
                Should -Throw '*requires -apiKey*'
            $script:captured.Count | Should -Be 0

            $script:SnipeitPSSession['legacyUrl'] = 'https://TENANT-A.INVALID/'
            $null = Invoke-SnipeitMethod -Api '/api/v1/hardware' -Method GET
            $script:captured.Count | Should -Be 1
            $script:captured[0].Uri | Should -Be 'https://TENANT-A.INVALID/api/v1/hardware'
            $script:captured[0].Auth | Should -Be 'Bearer key-tenant-a'
        }

        It 'Rejects invalid URL condition: <Name>' -ForEach @(
            @{ Name = 'HTTP session base URL'; SessionUrl = 'http://tenant-b.invalid'; RequestUri = 'https://tenant-b.invalid/api/v1/hardware'; ExpectedError = '*absolute HTTPS URL*' }
            @{ Name = 'HTTP request URI'; SessionUrl = 'https://tenant-b.invalid'; RequestUri = 'http://tenant-b.invalid/api/v1/hardware'; ExpectedError = '*absolute HTTPS URL*' }
            @{ Name = 'Session base URL with query string'; SessionUrl = 'https://tenant-b.invalid?x=1'; RequestUri = 'https://tenant-b.invalid/api/v1/hardware'; ExpectedError = '*query string or fragment*' }
            @{ Name = 'Session base URL with fragment'; SessionUrl = 'https://tenant-b.invalid#frag'; RequestUri = 'https://tenant-b.invalid/api/v1/hardware'; ExpectedError = '*query string or fragment*' }
            @{ Name = 'Session base URL with embedded credentials'; SessionUrl = 'https://user:pass@tenant-b.invalid'; RequestUri = 'https://tenant-b.invalid/api/v1/hardware'; ExpectedError = '*embedded credentials*' }
            @{ Name = 'Session base URL with empty @ userinfo delimiter'; SessionUrl = 'https://@tenant-b.invalid'; RequestUri = 'https://tenant-b.invalid/api/v1/hardware'; ExpectedError = '*embedded credentials*' }
            @{ Name = 'Request URI with embedded credentials'; SessionUrl = 'https://tenant-b.invalid/snipeit'; RequestUri = 'https://user:pass@tenant-b.invalid/snipeit/api/v1/hardware'; ExpectedError = '*embedded credentials*' }
            @{ Name = 'Request URI with empty @ userinfo delimiter'; SessionUrl = 'https://tenant-b.invalid/snipeit'; RequestUri = 'https://@tenant-b.invalid/snipeit/api/v1/hardware'; ExpectedError = '*embedded credentials*' }
            @{ Name = 'Request URI outside active session base path'; SessionUrl = 'https://tenant-b.invalid/snipeit'; RequestUri = 'https://tenant-b.invalid/other-app/api/v1/hardware'; ExpectedError = '*does not fall under active session base path*' }
            @{ Name = 'Request URI prefix collision outside base path'; SessionUrl = 'https://tenant-b.invalid/snipeit'; RequestUri = 'https://tenant-b.invalid/snipeit-admin/api/v1/hardware'; ExpectedError = '*does not fall under active session base path*' }
            @{ Name = 'Request URI percent-encoded dot-dot traversal'; SessionUrl = 'https://tenant-b.invalid/snipeit'; RequestUri = 'https://tenant-b.invalid/snipeit/%2e%2e/other-app/api/v1/hardware'; ExpectedError = '*dot-segment traversal*' }
            @{ Name = 'Request URI dot-dot percent-encoded slash traversal'; SessionUrl = 'https://tenant-b.invalid/snipeit'; RequestUri = 'https://tenant-b.invalid/snipeit/..%2fother-app/api/v1/hardware'; ExpectedError = '*dot-segment traversal*' }
            @{ Name = 'Request URI fully encoded traversal'; SessionUrl = 'https://tenant-b.invalid/snipeit'; RequestUri = 'https://tenant-b.invalid/snipeit/%2e%2e%2fother-app/api/v1/hardware'; ExpectedError = '*dot-segment traversal*' }
            @{ Name = 'Request URI double-encoded traversal'; SessionUrl = 'https://tenant-b.invalid/snipeit'; RequestUri = 'https://tenant-b.invalid/snipeit/%252e%252e/other-app/api/v1/hardware'; ExpectedError = '*dot-segment traversal*' }
            @{ Name = 'Request URI backslash traversal'; SessionUrl = 'https://tenant-b.invalid/snipeit'; RequestUri = 'https://tenant-b.invalid/snipeit\..\other-app/api/v1/hardware'; ExpectedError = '*backslashes*' }
            @{ Name = 'Request URI raw dot-segment traversal'; SessionUrl = 'https://tenant-b.invalid/snipeit'; RequestUri = 'https://tenant-b.invalid/snipeit/a/../../other-app/api/v1/hardware'; ExpectedError = '*dot-segment traversal*' }
        ) {
            $script:SnipeitPSSession['legacyUrl'] = $SessionUrl
            $script:SnipeitPSSession['legacyApiKey'] = ConvertTo-TestSecureSecret 'key-tenant-b'

            { Invoke-SnipeitHttpRequest -Request @{ Uri = $RequestUri; Method = 'GET' } } |
                Should -Throw $ExpectedError
            $script:captured.Count | Should -Be 0
        }

        It 'Normalizes missing leading slash on Invoke-SnipeitMethod, trims Request.Uri whitespace, allows encoded query values, and supports generic Dictionary sessions' {
            $null = Invoke-SnipeitMethod -Api 'relative-no-slash' -Method GET
            $script:captured.Count | Should -Be 1
            $script:captured[0].Uri | Should -Be 'https://tenant-a.invalid/relative-no-slash'

            $subpathSession = [SnipeitSession]::new('https://tenant-b.invalid/snipeit', (ConvertTo-TestSecureSecret 'key-tenant-b'))
            $null = Invoke-SnipeitHttpRequest -Request @{ Uri = '  https://tenant-b.invalid/snipeit/api/v1/hardware?search=a%2fb..c  '; Method = 'GET' } -Session $subpathSession
            $script:captured.Count | Should -Be 2
            $script:captured[1].Uri | Should -Be 'https://tenant-b.invalid/snipeit/api/v1/hardware?search=a%2fb..c'

            $genericDict = [System.Collections.Generic.Dictionary[string, object]]::new()
            $genericDict['url'] = 'https://tenant-b.invalid'
            $genericDict['apiKey'] = ConvertTo-TestSecureSecret 'dict-key'
            $genericDict['throttleLimit'] = 0
            $null = Invoke-SnipeitMethod -Api '/api/v1/hardware' -Method GET -Session $genericDict
            $script:captured.Count | Should -Be 3
            $script:captured[2].Uri | Should -Be 'https://tenant-b.invalid/api/v1/hardware'
            $script:captured[2].Auth | Should -Be 'Bearer dict-key'
        }

        It 'Isolates completer cache scope when legacyUrl or legacyApiKey overrides are active' {
            $module = $ExecutionContext.SessionState.Module
            $primaryScope = [SnipeitCompleterHelper]::ResolveCacheScope($null, $module)
            $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-b.invalid'
            $script:SnipeitPSSession['legacyApiKey'] = ConvertTo-TestSecureSecret 'key-tenant-b'
            $overrideScope = [SnipeitCompleterHelper]::ResolveCacheScope($null, $module)

            $primaryScope | Should -BeLike 'https://tenant-a.invalid|*'
            $overrideScope | Should -Not -Be $primaryScope
            $overrideScope | Should -BeLike 'https://tenant-b.invalid|*'
        }

        It 'Never overrides an explicit SnipeitSession with global legacy override fields' {
            $script:SnipeitPSSession['legacyUrl'] = 'https://stale-legacy.invalid'
            $script:SnipeitPSSession['legacyApiKey'] = ConvertTo-TestSecureSecret 'stale-key'
            $explicitSession = [SnipeitSession]::new('https://explicit-tenant.invalid', (ConvertTo-TestSecureSecret 'explicit-key'))
            $explicitSession.ThrottleLimit = 0

            $null = Invoke-SnipeitMethod -Api '/api/v1/hardware' -Method GET -Session $explicitSession
            $script:captured.Count | Should -Be 1
            $script:captured[0].Uri | Should -Be 'https://explicit-tenant.invalid/api/v1/hardware'
            $script:captured[0].Auth | Should -Be 'Bearer explicit-key'
        }

        It 'Rejects a request URI whose origin differs from the selected session origin before attaching bearer credentials' {
            $script:SnipeitPSSession['legacyUrl'] = '  https://tenant-b.invalid/  '
            $script:SnipeitPSSession['legacyApiKey'] = ConvertTo-TestSecureSecret 'key-tenant-b'

            { Invoke-SnipeitHttpRequest -Request @{ Uri = 'https://tenant-a.invalid/api/v1/imports'; Method = 'POST' } } |
                Should -Throw '*does not match active session origin*'
            $script:captured.Count | Should -Be 0
        }

        It 'Routes multipart uploads and import lifecycle operations to legacyUrl with legacyApiKey' {
            $script:SnipeitPSSession['legacyUrl'] = '  https://tenant-b.invalid/snipeit/  '
            $script:SnipeitPSSession['legacyApiKey'] = ConvertTo-TestSecureSecret 'key-tenant-b'

            $uploadFile = Join-Path $TestDrive 'upload.csv'
            [System.IO.File]::WriteAllText($uploadFile, 'name,asset_tag')

            $null = New-SnipeitImport -File $uploadFile -Confirm:$false
            $null = Invoke-SnipeitImport -id 99 -ImportType asset -Confirm:$false
            $null = Remove-SnipeitImport -id 99 -Confirm:$false
            $null = New-SnipeitFile -EntityType hardware -id 7 -File $uploadFile -Confirm:$false
            $null = Invoke-SnipeitQuantityAdjustment -EntityType Accessory -resource_id 5 -amount 1 -note 'Restock' -File $uploadFile -Confirm:$false

            $script:captured.Count | Should -Be 5
            foreach ($call in $script:captured) {
                $call.Uri | Should -BeLike 'https://tenant-b.invalid/snipeit/*'
                $call.Auth | Should -Be 'Bearer key-tenant-b'
            }
        }

        It 'Preserves an explicit Session with a distinct API key on Invoke-SnipeitQuantityAdjustment multipart uploads sharing the default URL' {
            $uploadFile = Join-Path $TestDrive 'receipt.csv'
            [System.IO.File]::WriteAllText($uploadFile, 'receipt')
            $explicitSameUrl = [SnipeitSession]::new('https://tenant-a.invalid', (ConvertTo-TestSecureSecret 'explicit-same-url-key'))
            $explicitSameUrl.ThrottleLimit = 0

            $null = Invoke-SnipeitQuantityAdjustment -EntityType Accessory -resource_id 5 -amount 1 -note 'Receipt' -File $uploadFile -Session $explicitSameUrl -Confirm:$false

            $script:captured.Count | Should -Be 1
            $script:captured[0].Uri | Should -Be 'https://tenant-a.invalid/api/v1/accessories/5/adjust-quantity'
            $script:captured[0].Auth | Should -Be 'Bearer explicit-same-url-key'
        }
    }
}
