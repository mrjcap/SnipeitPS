BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'File ID validation, alias warnings, and begin-block session pinning' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $script:pinSession = [SnipeitSession]::new('https://tenant-a.invalid', $key)
            $script:pinSession.ThrottleLimit = 0
            Mock Invoke-RestMethod -ModuleName SnipeitPS { throw 'Unexpected network call' }
        }

        It 'Rejects non-positive id and file_id on Get-SnipeitFile and Save-SnipeitFile before HTTP' {
            { Get-SnipeitFile -EntityType hardware -id 0 -Session $script:pinSession } | Should -Throw
            { Get-SnipeitFile -EntityType hardware -id -1 -Session $script:pinSession } | Should -Throw
            { Get-SnipeitFile -EntityType hardware -id 1 -file_id 0 -Session $script:pinSession } | Should -Throw
            { Get-SnipeitFile -EntityType hardware -id 1 -file_id -5 -Session $script:pinSession } | Should -Throw

            $dest = Join-Path $TestDrive 'never-written.bin'
            { Save-SnipeitFile -EntityType hardware -id 0 -file_id 1 -OutFile $dest -Session $script:pinSession -Confirm:$false } | Should -Throw
            { Save-SnipeitFile -EntityType hardware -id -2 -file_id 1 -OutFile $dest -Session $script:pinSession -Confirm:$false } | Should -Throw
            { Save-SnipeitFile -EntityType hardware -id 1 -file_id 0 -OutFile $dest -Session $script:pinSession -Confirm:$false } | Should -Throw
            { Save-SnipeitFile -EntityType hardware -id 1 -file_id -3 -OutFile $dest -Session $script:pinSession -Confirm:$false } | Should -Throw

            Should -Invoke Invoke-RestMethod -Times 0 -ModuleName SnipeitPS
        }

        It 'Emits deprecation warnings only for actual legacy aliases and not canonical, qualified, &, or . calls' {
            $aliasWarnings = @()
            Test-SnipeitAlias -invocationName 'Get-Asset' -commandName 'Get-SnipeitAsset' -WarningVariable aliasWarnings -WarningAction SilentlyContinue
            $aliasWarnings.Count | Should -BeGreaterThan 0
            ($aliasWarnings -join ' ') | Should -Match 'Get-Asset.*superseded by Get-SnipeitAsset'

            foreach ($ignored in @('Get-SnipeitAsset', 'SnipeitPS\Get-SnipeitAsset', '&', '.', '')) {
                $noneWarnings = @()
                Test-SnipeitAlias -invocationName $ignored -commandName 'Get-SnipeitAsset' -WarningVariable noneWarnings -WarningAction SilentlyContinue
                $noneWarnings.Count | Should -Be 0
            }
        }

        It 'Pins the session in begin across multi-item pipeline calls for Remove-SnipeitDepreciation' {
            $script:savedUrl = $script:SnipeitPSSession['url']
            $script:savedKey = $script:SnipeitPSSession['apiKey']
            $script:savedThrottle = $script:SnipeitPSSession['throttleLimit']
            $script:calls = [System.Collections.Generic.List[string]]::new()
            try {
                $keyA = ConvertTo-SecureString 'key-a' -AsPlainText -Force
                $keyB = ConvertTo-SecureString 'key-b' -AsPlainText -Force
                $script:SnipeitPSSession['url'] = 'https://tenant-a.invalid'
                $script:SnipeitPSSession['apiKey'] = $keyA
                $script:SnipeitPSSession['throttleLimit'] = 0

                Mock Invoke-RestMethod -ModuleName SnipeitPS {
                    param($Uri, $Method, $Headers)
                    $script:calls.Add("$Method $Uri|$($Headers['Authorization'])")
                    $script:SnipeitPSSession['url'] = 'https://tenant-b.invalid'
                    $script:SnipeitPSSession['apiKey'] = $keyB
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 10; licenses_count = 0; models_count = 0; assets_count = 0 }
                    }
                    return [pscustomobject]@{ status = 'success' }
                }

                @(
                    [pscustomobject]@{ id = 10 },
                    [pscustomobject]@{ id = 11 }
                ) | Remove-SnipeitDepreciation -Confirm:$false | Out-Null

                $script:calls.Count | Should -Be 4
                foreach ($call in $script:calls) {
                    $call | Should -BeLike '*https://tenant-a.invalid/api/v1/depreciations/*|Bearer key-a'
                }
            }
            finally {
                $script:SnipeitPSSession['url'] = $script:savedUrl
                $script:SnipeitPSSession['apiKey'] = $script:savedKey
                $script:SnipeitPSSession['throttleLimit'] = $script:savedThrottle
            }
        }
    }
}
