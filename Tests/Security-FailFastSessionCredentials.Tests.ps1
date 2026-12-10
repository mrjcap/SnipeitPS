BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

BeforeAll {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Fail-fast session credential enforcement before private helpers' {
    InModuleScope SnipeitPS {
        BeforeAll {
            function ConvertTo-TestSecureSecret {
                param([string]$Value)
                $sec = [System.Security.SecureString]::new()
                foreach ($ch in $Value.ToCharArray()) { $sec.AppendChar($ch) }
                $sec.MakeReadOnly()
                return $sec
            }

            $script:sessionKeys = @(
                'url', 'apiKey', 'legacyUrl', 'legacyApiKey',
                'throttleLimit', 'throttlePeriod', 'throttleMode',
                'throttleThreshold', 'throttledRequests', 'lastRequestFileTime'
            )
        }

        BeforeEach {
            $script:savedPresence = @{}
            $script:savedValues = @{}
            foreach ($k in $script:sessionKeys) {
                $present = $script:SnipeitPSSession.Contains($k)
                $script:savedPresence[$k] = $present
                if ($present) {
                    $script:savedValues[$k] = $script:SnipeitPSSession[$k]
                }
            }

            $script:SnipeitPSSession['url'] = $null
            $script:SnipeitPSSession['apiKey'] = $null
            $script:SnipeitPSSession['legacyUrl'] = $null
            $script:SnipeitPSSession['legacyApiKey'] = $null
            $script:SnipeitPSSession['throttleLimit'] = 0

            $script:prevSkipPreflight = $env:SNIPEITPS_SKIP_PREFLIGHT
            $env:SNIPEITPS_SKIP_PREFLIGHT = $null

            $script:urlOnlySession = [SnipeitSession]::new()
            $script:urlOnlySession.Url = 'https://contract.invalid'

            $script:emptyKeySession = [SnipeitSession]::new()
            $script:emptyKeySession.Url = 'https://contract.invalid'
            $script:emptyKeySession.ApiKey = [System.Security.SecureString]::new()

            $script:uploadFixture = Join-Path -Path $TestDrive -ChildPath 'failfast-upload.csv'
            [System.IO.File]::WriteAllText($script:uploadFixture, 'asset_tag,name')

            Mock Invoke-RestMethod { throw 'Unexpected live Invoke-RestMethod call' }
            Mock Invoke-WebRequest { throw 'Unexpected live Invoke-WebRequest call' }
        }

        AfterEach {
            $env:SNIPEITPS_SKIP_PREFLIGHT = $script:prevSkipPreflight
            foreach ($k in $script:sessionKeys) {
                if ($script:savedPresence[$k]) {
                    $script:SnipeitPSSession[$k] = $script:savedValues[$k]
                } elseif ($script:SnipeitPSSession.Contains($k)) {
                    $script:SnipeitPSSession.Remove($k)
                }
            }
        }

        Context 'SnipeitSession constructor' {
            It 'Rejects null or empty SecureString in parameterized constructor' {
                { [SnipeitSession]::new('https://contract.invalid', $null) } |
                    Should -Throw '*API key must not be null or empty*'

                $emptySecure = [System.Security.SecureString]::new()
                { [SnipeitSession]::new('https://contract.invalid', $emptySecure) } |
                    Should -Throw '*API key must not be null or empty*'
            }

            It 'Retains parameterless constructor for explicit initialization' {
                $blank = [SnipeitSession]::new()
                $blank.Url | Should -BeNullOrEmpty
                $blank.ApiKey | Should -BeNullOrEmpty
            }
        }

        Context 'Resolve-SnipeitSessionEndpoint with -RequireCredentials' {
            It 'Rejects disconnected, URL-only, empty-SecureString, and whitespace-key sessions' {
                { Resolve-SnipeitSessionEndpoint -RequireCredentials } |
                    Should -Throw '*Connect-SnipeitPS*'

                { Resolve-SnipeitSessionEndpoint -Session $script:urlOnlySession -RequireCredentials } |
                    Should -Throw '*Connect-SnipeitPS*'

                { Resolve-SnipeitSessionEndpoint -Session $script:emptyKeySession -RequireCredentials } |
                    Should -Throw '*Connect-SnipeitPS*'

                $wsSession = @{ url = 'https://contract.invalid'; apiKey = '   ' }
                { Resolve-SnipeitSessionEndpoint -Session $wsSession -RequireCredentials } |
                    Should -Throw '*Connect-SnipeitPS*'
            }
        }

        Context 'Private dispatcher and transfer helpers fail fast before side effects' {
            It 'Invoke-SnipeitMethod rejects disconnected and URL-only sessions in BEGIN before file reads or Invoke-SnipeitHttpRequest' {
                Mock Invoke-SnipeitHttpRequest { throw 'Should not invoke Invoke-SnipeitHttpRequest' }
                Mock ConvertTo-GetParameter { throw 'Should not invoke ConvertTo-GetParameter' }

                { Invoke-SnipeitMethod -Api '/api/v1/hardware' -Method GET -GetParameters @{ limit = 1 } } |
                    Should -Throw '*Connect-SnipeitPS*'

                { Invoke-SnipeitMethod -Api '/api/v1/hardware/1/files' -Method POST -Body @{ file = $script:uploadFixture } -Session $script:urlOnlySession } |
                    Should -Throw '*Connect-SnipeitPS*'

                $WhatIfPreference = $true
                try {
                    { Invoke-SnipeitMethod -Api '/api/v1/hardware' -Method POST -Body @{ name = 'test' } } |
                        Should -Throw '*Connect-SnipeitPS*'
                } finally {
                    $WhatIfPreference = $false
                }

                Should -Invoke Invoke-SnipeitHttpRequest -Times 0 -Exactly
                Should -Invoke ConvertTo-GetParameter -Times 0 -Exactly
            }

            It 'Send-SnipeitMultipart rejects missing or incomplete credentials before Invoke-SnipeitHttpRequest' {
                Mock Invoke-SnipeitHttpRequest { throw 'Should not invoke Invoke-SnipeitHttpRequest' }

                $caught = $null
                try {
                    Send-SnipeitMultipart -Uri 'https://contract.invalid/api/v1/imports' -Files @($script:uploadFixture) -Session $script:urlOnlySession
                } catch {
                    $caught = $_
                }

                $caught | Should -Not -BeNullOrEmpty
                $caught.Exception.Message | Should -BeLike '*Connect-SnipeitPS*'
                $caught.ScriptStackTrace | Should -Match 'Resolve-SnipeitSessionEndpoint'
                Should -Invoke Invoke-SnipeitHttpRequest -Times 0 -Exactly
            }

            It 'Save-SnipeitApiFile rejects missing or incomplete credentials before directory check or throttling' {
                Mock Wait-SnipeitSessionThrottle { throw 'Should not invoke Wait-SnipeitSessionThrottle' }

                $missingDirFile = Join-Path -Path (Join-Path -Path $TestDrive -ChildPath 'nonexistent-subdir') -ChildPath 'out.bin'
                { Save-SnipeitApiFile -Uri 'https://contract.invalid/api/v1/hardware/1/files/1' -OutFile $missingDirFile -Session $script:urlOnlySession } |
                    Should -Throw '*Connect-SnipeitPS*'

                { Save-SnipeitApiFile -Uri 'https://contract.invalid/api/v1/hardware/1/files/1' -OutFile $missingDirFile } |
                    Should -Throw '*Connect-SnipeitPS*'

                Should -Invoke Wait-SnipeitSessionThrottle -Times 0 -Exactly
                Should -Invoke Invoke-WebRequest -Times 0 -Exactly
            }
        }

        Context 'Direct-dispatch public cmdlets fail fast before calling private helpers' {
            It 'New-SnipeitImport fails before Send-SnipeitMultipart for disconnected and URL-only sessions' {
                Mock Send-SnipeitMultipart { throw 'Should not enter Send-SnipeitMultipart' }

                { New-SnipeitImport -File $script:uploadFixture -Confirm:$false } |
                    Should -Throw '*Connect-SnipeitPS*'

                { New-SnipeitImport -File $script:uploadFixture -Session $script:urlOnlySession -Confirm:$false } |
                    Should -Throw '*Connect-SnipeitPS*'

                Should -Invoke Send-SnipeitMultipart -Times 0 -Exactly
            }

            It 'New-SnipeitFile fails before pre-flight or Send-SnipeitMultipart for disconnected and URL-only sessions' {
                Mock Invoke-SnipeitMethod { throw 'Should not enter Invoke-SnipeitMethod' }
                Mock Send-SnipeitMultipart { throw 'Should not enter Send-SnipeitMultipart' }

                { New-SnipeitFile -EntityType hardware -id 1 -File $script:uploadFixture -Confirm:$false } |
                    Should -Throw '*Connect-SnipeitPS*'

                { New-SnipeitFile -EntityType users -id 1 -File $script:uploadFixture -Session $script:urlOnlySession -Confirm:$false } |
                    Should -Throw '*Connect-SnipeitPS*'

                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
                Should -Invoke Send-SnipeitMultipart -Times 0 -Exactly
            }

            It 'Invoke-SnipeitImport fails before -RunBackup pre-flight or Invoke-SnipeitHttpRequest for disconnected and URL-only sessions' {
                Mock Invoke-SnipeitMethod { throw 'Should not enter Invoke-SnipeitMethod' }
                Mock Invoke-SnipeitHttpRequest { throw 'Should not enter Invoke-SnipeitHttpRequest' }

                { Invoke-SnipeitImport -import_id 5 -ImportType asset -RunBackup -Confirm:$false } |
                    Should -Throw '*Connect-SnipeitPS*'

                { Invoke-SnipeitImport -import_id 5 -ImportType asset -RunBackup -Session $script:urlOnlySession -Confirm:$false } |
                    Should -Throw '*Connect-SnipeitPS*'

                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
                Should -Invoke Invoke-SnipeitHttpRequest -Times 0 -Exactly
            }

            It 'Remove-SnipeitImport fails before Invoke-SnipeitHttpRequest for disconnected and URL-only sessions' {
                Mock Invoke-SnipeitHttpRequest { throw 'Should not enter Invoke-SnipeitHttpRequest' }

                { Remove-SnipeitImport -id 5 -Confirm:$false } |
                    Should -Throw '*Connect-SnipeitPS*'

                { Remove-SnipeitImport -id 5 -Session $script:urlOnlySession -Confirm:$false } |
                    Should -Throw '*Connect-SnipeitPS*'

                Should -Invoke Invoke-SnipeitHttpRequest -Times 0 -Exactly
            }

            It 'Invoke-SnipeitQuantityAdjustment fails before pre-flight, Send-SnipeitMultipart, or Invoke-SnipeitMethod' {
                Mock Get-SnipeitPreservedRecord { throw 'Should not enter Get-SnipeitPreservedRecord' }
                Mock Send-SnipeitMultipart { throw 'Should not enter Send-SnipeitMultipart' }
                Mock Invoke-SnipeitMethod { throw 'Should not enter Invoke-SnipeitMethod' }

                { Invoke-SnipeitQuantityAdjustment -EntityType Component -resource_id 7 -amount -1 -note 'Count' -Confirm:$false } |
                    Should -Throw '*Connect-SnipeitPS*'

                { Invoke-SnipeitQuantityAdjustment -EntityType Component -resource_id 7 -amount -1 -note 'Count' -File $script:uploadFixture -Session $script:urlOnlySession -Confirm:$false } |
                    Should -Throw '*Connect-SnipeitPS*'

                Should -Invoke Get-SnipeitPreservedRecord -Times 0 -Exactly
                Should -Invoke Send-SnipeitMultipart -Times 0 -Exactly
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
            }

            It 'Save-SnipeitFile and Get-SnipeitFile -AsByteArray fail before Save-SnipeitApiFile for disconnected and URL-only sessions' {
                Mock Save-SnipeitApiFile { throw 'Should not enter Save-SnipeitApiFile' }
                $dest = Join-Path -Path $TestDrive -ChildPath 'download.bin'

                { Save-SnipeitFile -EntityType hardware -id 1 -file_id 2 -OutFile $dest -Confirm:$false } |
                    Should -Throw '*Connect-SnipeitPS*'

                { Save-SnipeitFile -EntityType hardware -id 1 -file_id 2 -OutFile $dest -Session $script:urlOnlySession -Confirm:$false } |
                    Should -Throw '*Connect-SnipeitPS*'

                { Get-SnipeitFile -EntityType hardware -id 1 -file_id 2 -AsByteArray } |
                    Should -Throw '*Connect-SnipeitPS*'

                { Get-SnipeitFile -EntityType hardware -id 1 -file_id 2 -AsByteArray -Session $script:urlOnlySession } |
                    Should -Throw '*Connect-SnipeitPS*'

                Should -Invoke Save-SnipeitApiFile -Times 0 -Exactly
            }

            It 'Save-SnipeitBackup fails before pre-flight or Save-SnipeitApiFile for disconnected, URL-only, and empty-SecureString sessions' {
                Mock Invoke-SnipeitMethod { throw 'Should not enter Invoke-SnipeitMethod' }
                Mock Save-SnipeitApiFile { throw 'Should not enter Save-SnipeitApiFile' }

                { Save-SnipeitBackup -Latest -path $TestDrive -Confirm:$false } |
                    Should -Throw '*Connect-SnipeitPS*'

                { Save-SnipeitBackup -Latest -path $TestDrive -Session $script:urlOnlySession -Confirm:$false } |
                    Should -Throw '*Connect-SnipeitPS*'

                { Save-SnipeitBackup -filename 'a.zip' -path $TestDrive -Session $script:emptyKeySession -Confirm:$false } |
                    Should -Throw '*Connect-SnipeitPS*'

                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
                Should -Invoke Save-SnipeitApiFile -Times 0 -Exactly
            }
        }
    }
}
