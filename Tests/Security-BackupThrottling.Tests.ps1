BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

BeforeAll {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Save-SnipeitBackup session throttling enforcement' {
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
                'throttleLimit', 'throttlePeriod', 'throttleMode',
                'throttleThreshold', 'throttledRequests', 'lastRequestFileTime'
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

            $key = ConvertTo-TestSecureSecret 'test-only-key'
            $script:throttledSession = [SnipeitSession]::new('https://contract.invalid', $key)
            $script:throttledSession.ThrottleLimit = 1
            $script:throttledSession.ThrottlePeriod = 60000
            $script:throttledSession.ThrottleMode = 'Burst'
            $script:throttledSession.ThrottledRequests = [System.Collections.Generic.Queue[long]]::new()

            $script:sleptMs = [System.Collections.Generic.List[int]]::new()
            Mock Start-Sleep {
                param($Milliseconds)
                $script:sleptMs.Add([int]$Milliseconds)
            }
            Mock Invoke-RestMethod { throw "Unexpected Invoke-RestMethod call: $Method $Uri" }
            Mock Invoke-WebRequest { throw "Unexpected Invoke-WebRequest call: $Method $Uri" }
        }

        AfterEach {
            foreach ($k in $script:sessionKeysToTrack) {
                if ($script:savedPresence[$k]) {
                    $script:SnipeitPSSession[$k] = $script:savedValues[$k]
                }
                elseif ($script:SnipeitPSSession.Contains($k)) {
                    $script:SnipeitPSSession.Remove($k)
                }
            }
        }

        It 'Passes the full custom SnipeitSession instance to Save-SnipeitApiFile and enforces Burst throttling' {
            Mock Invoke-WebRequest {
                param($OutFile)
                [System.IO.File]::WriteAllBytes($OutFile, [byte[]]@(1, 2, 3, 4))
            }

            $outDir = Join-Path $TestDrive 'custom-sess'
            New-Item -ItemType Directory -Path $outDir -Force | Out-Null

            $null = Save-SnipeitBackup -filename 'a.zip' -path $outDir -Session $script:throttledSession -Confirm:$false
            $script:throttledSession.ThrottledRequests.Count | Should -Be 1
            $script:throttledSession.LastRequestFileTime | Should -BeGreaterThan 0
            $script:sleptMs.Count | Should -Be 0

            $null = Save-SnipeitBackup -filename 'b.zip' -path $outDir -Session $script:throttledSession -Confirm:$false
            $script:throttledSession.ThrottledRequests.Count | Should -Be 2
            $script:sleptMs.Count | Should -Be 1
            $script:sleptMs[0] | Should -BeGreaterThan 0
        }

        It 'Shares throttle quota between -Latest pre-flight GET and backup download on the same session' {
            Mock Invoke-RestMethod {
                return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ filename = 'latest.zip' }) }
            }
            Mock Invoke-WebRequest {
                param($OutFile)
                [System.IO.File]::WriteAllBytes($OutFile, [byte[]]@(5, 6, 7, 8))
            }

            $outDir = Join-Path $TestDrive 'latest-sess'
            New-Item -ItemType Directory -Path $outDir -Force | Out-Null

            $null = Save-SnipeitBackup -Latest -path $outDir -Session $script:throttledSession -Confirm:$false
            $script:throttledSession.ThrottledRequests.Count | Should -Be 2
            $script:sleptMs.Count | Should -Be 1
            $script:sleptMs[0] | Should -BeGreaterThan 0
        }

        It 'Enforces global module session throttling when -Session is omitted' {
            $script:SnipeitPSSession['url'] = 'https://global-throttle.invalid'
            $script:SnipeitPSSession['apiKey'] = ConvertTo-TestSecureSecret 'global-key'
            $script:SnipeitPSSession['legacyUrl'] = $null
            $script:SnipeitPSSession['legacyApiKey'] = $null
            $script:SnipeitPSSession['throttleLimit'] = 1
            $script:SnipeitPSSession['throttlePeriod'] = 60000
            $script:SnipeitPSSession['throttleMode'] = 'Burst'
            $script:SnipeitPSSession['throttleThreshold'] = 90
            $script:SnipeitPSSession['throttledRequests'] = [System.Collections.Generic.Queue[long]]::new()

            Mock Invoke-WebRequest {
                param($OutFile)
                [System.IO.File]::WriteAllBytes($OutFile, [byte[]]@(9, 10, 11))
            }

            $outDir = Join-Path $TestDrive 'global-sess'
            New-Item -ItemType Directory -Path $outDir -Force | Out-Null

            $null = Save-SnipeitBackup -filename 'g1.zip' -path $outDir -Confirm:$false
            $null = Save-SnipeitBackup -filename 'g2.zip' -path $outDir -Confirm:$false
            $script:SnipeitPSSession['throttledRequests'].Count | Should -Be 2
            $script:sleptMs.Count | Should -Be 1
            $script:sleptMs[0] | Should -BeGreaterThan 0
        }

        It 'Sends the API key paired with the begin-captured URL even if the session is reconfigured before download' {
            $script:SnipeitPSSession['url'] = 'https://tenant-a.invalid'
            $script:SnipeitPSSession['apiKey'] = ConvertTo-TestSecureSecret 'tenant-a-secret'
            $script:SnipeitPSSession['legacyUrl'] = $null
            $script:SnipeitPSSession['legacyApiKey'] = $null
            $script:SnipeitPSSession['throttleLimit'] = 1
            $script:SnipeitPSSession['throttlePeriod'] = 60000
            $script:SnipeitPSSession['throttleMode'] = 'Burst'
            $script:SnipeitPSSession['throttleThreshold'] = 90
            $script:SnipeitPSSession['throttledRequests'] = [System.Collections.Generic.Queue[long]]::new()

            $script:capturedUri = $null
            $script:capturedAuth = $null
            Mock Invoke-RestMethod {
                $script:SnipeitPSSession['url'] = 'https://tenant-b.invalid'
                $script:SnipeitPSSession['apiKey'] = ConvertTo-TestSecureSecret 'tenant-b-secret'
                return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ filename = 'latest.zip' }) }
            }
            Mock Invoke-WebRequest {
                param($Uri, $Headers, $OutFile)
                $script:capturedUri = $Uri
                $script:capturedAuth = $Headers['Authorization']
                [System.IO.File]::WriteAllBytes($OutFile, [byte[]]@(1, 2, 3))
            }

            $outDir = Join-Path $TestDrive 'paired-key'
            New-Item -ItemType Directory -Path $outDir -Force | Out-Null

            $null = Save-SnipeitBackup -Latest -path $outDir -Confirm:$false
            $script:capturedUri | Should -Be 'https://tenant-a.invalid/api/v1/settings/backups/download/latest'
            $script:capturedAuth | Should -Be 'Bearer tenant-a-secret'
            $script:SnipeitPSSession['throttledRequests'].Count | Should -Be 2
            $script:sleptMs.Count | Should -Be 1
        }

        It 'Rejects an explicit null ApiKey in Save-SnipeitApiFile instead of falling back to the session ApiKey' {
            $outDir = Join-Path $TestDrive 'null-apikey'
            New-Item -ItemType Directory -Path $outDir -Force | Out-Null
            $dest = Join-Path $outDir 'out.zip'

            { Save-SnipeitApiFile -Uri 'https://contract.invalid/api/v1/settings/backups/download/a.zip' -OutFile $dest -Session $script:throttledSession -ApiKey $null } |
            Should -Throw '*Connect-SnipeitPS*'
            Should -Invoke Invoke-WebRequest -Times 0 -Exactly
        }

        It 'Rejects an uninitialized SnipeitSession with an empty Url before HTTP' {
            $emptySession = [SnipeitSession]::new()
            $emptySession.ApiKey = ConvertTo-TestSecureSecret 'key'
            $outDir = Join-Path $TestDrive 'empty-sess'
            New-Item -ItemType Directory -Path $outDir -Force | Out-Null

            { Save-SnipeitBackup -filename 'x.zip' -path $outDir -Session $emptySession -Confirm:$false } |
            Should -Throw '*Connect-SnipeitPS*'
            Should -Invoke Invoke-WebRequest -Times 0 -Exactly
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly
        }
    }
}
