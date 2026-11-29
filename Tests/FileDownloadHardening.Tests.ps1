BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'File download throttling and disconnected byte-fetch guard' {
    InModuleScope 'SnipeitPS' {
        It 'Honors session Burst throttleLimit in Save-SnipeitApiFile' {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $sess = [SnipeitSession]::new('https://contract.invalid', $key)
            $sess.ThrottleLimit = 1
            $sess.ThrottlePeriod = 60000
            $sess.ThrottleMode = 'Burst'
            $sess.ThrottledRequests.Enqueue((Get-Date).ToFileTime())

            $script:sleepCalled = $false
            Mock Start-Sleep { $script:sleepCalled = $true }
            Mock Invoke-WebRequest {
                param($OutFile)
                [System.IO.File]::WriteAllBytes($OutFile, [byte[]](1, 2, 3))
                return [pscustomobject]@{ Headers = @{ 'Content-Type' = 'application/octet-stream' } }
            }

            $dest = Join-Path $TestDrive 'throttled.bin'
            $dl = Save-SnipeitFile -EntityType hardware -id 1 -file_id 2 -OutFile $dest -Session $sess -Confirm:$false
            $dl.Length | Should -Be 3
            $script:sleepCalled | Should -BeTrue
            $sess.ThrottledRequests.Count | Should -Be 2
            $sess.LastRequestFileTime | Should -BeGreaterThan 0
        }

        It 'Does not sleep when throttleLimit is 0' {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $sess = [SnipeitSession]::new('https://contract.invalid', $key)
            $sess.ThrottleLimit = 0

            Mock Start-Sleep { throw 'Start-Sleep should not run when throttling is disabled' }
            Mock Invoke-WebRequest {
                param($OutFile)
                [System.IO.File]::WriteAllBytes($OutFile, [byte[]](9, 8))
                return [pscustomobject]@{ Headers = @{ 'Content-Type' = 'application/octet-stream' } }
            }

            $dest = Join-Path $TestDrive 'unthrottled.bin'
            $dl = Save-SnipeitFile -EntityType hardware -id 1 -file_id 2 -OutFile $dest -Session $sess -Confirm:$false
            $dl.Length | Should -Be 2
        }

        It 'Reports missing connection instead of invalid URI when disconnected Get-SnipeitFile -AsByteArray is called' {
            $savedUrl = $script:SnipeitPSSession.url
            $savedKey = $script:SnipeitPSSession.apiKey
            try {
                $script:SnipeitPSSession.url = $null
                $script:SnipeitPSSession.apiKey = $null
                { Get-SnipeitFile -EntityType hardware -id 1 -file_id 2 -AsByteArray } |
                    Should -Throw '*Please use Connect-SnipeitPS*'
            } finally {
                $script:SnipeitPSSession.url = $savedUrl
                $script:SnipeitPSSession.apiKey = $savedKey
            }
        }
    }
}
