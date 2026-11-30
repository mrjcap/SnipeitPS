BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Save-SnipeitBackup session throttling enforcement' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $script:savedUrl = $script:SnipeitPSSession['url']
            $script:savedApiKey = $script:SnipeitPSSession['apiKey']
            $script:savedLegacyUrl = $script:SnipeitPSSession['legacyUrl']
            $script:savedLegacyApiKey = $script:SnipeitPSSession['legacyApiKey']
            $script:savedThrottleLimit = $script:SnipeitPSSession['throttleLimit']
            $script:savedThrottlePeriod = $script:SnipeitPSSession['throttlePeriod']
            $script:savedThrottleMode = $script:SnipeitPSSession['throttleMode']
            $script:savedThrottleThreshold = $script:SnipeitPSSession['throttleThreshold']
            $script:savedThrottledRequests = $script:SnipeitPSSession['throttledRequests']

            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $script:throttledSession = [SnipeitSession]::new('https://contract.invalid', $key)
            $script:throttledSession.ThrottleLimit = 1
            $script:throttledSession.ThrottlePeriod = 60000
            $script:throttledSession.ThrottleMode = 'Burst'
            $script:throttledSession.ThrottledRequests = [System.Collections.Generic.Queue[long]]::new()
        }

        AfterEach {
            $script:SnipeitPSSession['url'] = $script:savedUrl
            $script:SnipeitPSSession['apiKey'] = $script:savedApiKey
            $script:SnipeitPSSession['legacyUrl'] = $script:savedLegacyUrl
            $script:SnipeitPSSession['legacyApiKey'] = $script:savedLegacyApiKey
            $script:SnipeitPSSession['throttleLimit'] = $script:savedThrottleLimit
            $script:SnipeitPSSession['throttlePeriod'] = $script:savedThrottlePeriod
            $script:SnipeitPSSession['throttleMode'] = $script:savedThrottleMode
            $script:SnipeitPSSession['throttleThreshold'] = $script:savedThrottleThreshold
            $script:SnipeitPSSession['throttledRequests'] = $script:savedThrottledRequests
        }

        It 'Passes the full custom SnipeitSession instance to Save-SnipeitApiFile and enforces Burst throttling' {
            $script:sleptMs = [System.Collections.Generic.List[int]]::new()
            Mock Start-Sleep {
                param($Milliseconds)
                $script:sleptMs.Add([int]$Milliseconds)
            }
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
            $script:sleptMs = [System.Collections.Generic.List[int]]::new()
            Mock Start-Sleep {
                param($Milliseconds)
                $script:sleptMs.Add([int]$Milliseconds)
            }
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
            $script:SnipeitPSSession['apiKey'] = ConvertTo-SecureString 'global-key' -AsPlainText -Force
            $script:SnipeitPSSession['legacyUrl'] = $null
            $script:SnipeitPSSession['legacyApiKey'] = $null
            $script:SnipeitPSSession['throttleLimit'] = 1
            $script:SnipeitPSSession['throttlePeriod'] = 60000
            $script:SnipeitPSSession['throttleMode'] = 'Burst'
            $script:SnipeitPSSession['throttleThreshold'] = 90
            $script:SnipeitPSSession['throttledRequests'] = [System.Collections.Generic.Queue[long]]::new()

            $script:sleptMs = [System.Collections.Generic.List[int]]::new()
            Mock Start-Sleep {
                param($Milliseconds)
                $script:sleptMs.Add([int]$Milliseconds)
            }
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

        It 'Rejects an uninitialized SnipeitSession with an empty Url before HTTP' {
            $emptySession = [SnipeitSession]::new()
            $emptySession.ApiKey = ConvertTo-SecureString 'key' -AsPlainText -Force
            $outDir = Join-Path $TestDrive 'empty-sess'
            New-Item -ItemType Directory -Path $outDir -Force | Out-Null

            { Save-SnipeitBackup -filename 'x.zip' -path $outDir -Session $emptySession -Confirm:$false } |
                Should -Throw '*Connect-SnipeitPS*'
        }
    }
}
