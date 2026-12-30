BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'File download throttling and disconnected byte-fetch guard' {
    InModuleScope 'SnipeitPS' {
        BeforeEach {
            Mock Invoke-RestMethod { throw 'Unexpected unmocked Invoke-RestMethod call' }
            Mock Invoke-WebRequest { throw 'Unexpected unmocked Invoke-WebRequest call' }
        }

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

        It 'Preserves the shared Queue[long] reference on the session across consecutive throttled downloads' {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $sess = [SnipeitSession]::new('https://contract.invalid', $key)
            $sess.ThrottleLimit = 5
            $sess.ThrottlePeriod = 60000
            $sess.ThrottleMode = 'Burst'
            $originalQueue = $sess.ThrottledRequests

            Mock Start-Sleep { throw 'Start-Sleep should not run while under ThrottleLimit' }
            Mock Invoke-WebRequest {
                param($OutFile)
                [System.IO.File]::WriteAllBytes($OutFile, [byte[]](1, 2))
                return [pscustomobject]@{ Headers = @{ 'Content-Type' = 'application/octet-stream' } }
            }

            $dest1 = Join-Path $TestDrive 'shared-q-1.bin'
            $dest2 = Join-Path $TestDrive 'shared-q-2.bin'
            $null = Save-SnipeitFile -EntityType hardware -id 1 -file_id 2 -OutFile $dest1 -Session $sess -Confirm:$false
            $null = Save-SnipeitFile -EntityType hardware -id 1 -file_id 3 -OutFile $dest2 -Session $sess -Confirm:$false

            [object]::ReferenceEquals($originalQueue, $sess.ThrottledRequests) | Should -BeTrue
            $sess.ThrottledRequests.Count | Should -Be 2
        }

        It 'Accounts for pending Burst reservations so overlapping downloads cannot share the same released slot' {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $sess = [SnipeitSession]::new('https://contract.invalid', $key)
            $sess.ThrottleLimit = 2
            $sess.ThrottlePeriod = 60000
            $sess.ThrottleMode = 'Burst'

            $script:sleeps = [System.Collections.Generic.List[int]]::new()
            Mock Start-Sleep {
                param($Milliseconds)
                $script:sleeps.Add([int]$Milliseconds)
            }
            Mock Invoke-WebRequest {
                param($OutFile)
                [System.IO.File]::WriteAllBytes($OutFile, [byte[]](4, 5))
                return [pscustomobject]@{ Headers = @{ 'Content-Type' = 'application/octet-stream' } }
            }

            for ($i = 1; $i -le 5; $i++) {
                $dest = Join-Path $TestDrive "burst-$i.bin"
                $null = Save-SnipeitFile -EntityType hardware -id 1 -file_id $i -OutFile $dest -Session $sess -Confirm:$false
            }

            $script:sleeps.Count | Should -Be 3
            $script:sleeps[0] | Should -BeGreaterThan 50000
            $script:sleeps[0] | Should -BeLessOrEqual 60000
            $script:sleeps[1] | Should -BeGreaterThan 50000
            $script:sleeps[1] | Should -BeLessOrEqual 60000
            $script:sleeps[2] | Should -BeGreaterThan 110000
            $script:sleeps[2] | Should -BeLessOrEqual 120000
            $sess.ThrottledRequests.Count | Should -Be 5
        }

        It 'Preserves shared queue and future reservations across interleaved API requests and file downloads' {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $sess = [SnipeitSession]::new('https://contract.invalid', $key)
            $sess.ThrottleLimit = 2
            $sess.ThrottlePeriod = 60000
            $sess.ThrottleMode = 'Burst'
            $originalQueue = $sess.ThrottledRequests

            $script:sleeps = [System.Collections.Generic.List[int]]::new()
            Mock Start-Sleep {
                param($Milliseconds)
                $script:sleeps.Add([int]$Milliseconds)
            }
            Mock Invoke-WebRequest {
                param($OutFile)
                [System.IO.File]::WriteAllBytes($OutFile, [byte[]](7, 8))
                return [pscustomobject]@{ Headers = @{ 'Content-Type' = 'application/octet-stream' } }
            }
            Mock Invoke-RestMethod {
                return [pscustomobject]@{ id = 1; name = 'Asset1' }
            }

            $null = Save-SnipeitFile -EntityType hardware -id 1 -file_id 1 -OutFile (Join-Path $TestDrive 'mix-1.bin') -Session $sess -Confirm:$false
            $null = Get-SnipeitAsset -id 1 -Session $sess
            $null = Save-SnipeitFile -EntityType hardware -id 1 -file_id 2 -OutFile (Join-Path $TestDrive 'mix-2.bin') -Session $sess -Confirm:$false
            $null = Get-SnipeitAsset -id 1 -Session $sess
            $null = Save-SnipeitFile -EntityType hardware -id 1 -file_id 3 -OutFile (Join-Path $TestDrive 'mix-3.bin') -Session $sess -Confirm:$false

            [object]::ReferenceEquals($originalQueue, $sess.ThrottledRequests) | Should -BeTrue
            $script:sleeps.Count | Should -Be 3
            $script:sleeps[0] | Should -BeGreaterThan 50000
            $script:sleeps[0] | Should -BeLessOrEqual 60000
            $script:sleeps[1] | Should -BeGreaterThan 50000
            $script:sleeps[1] | Should -BeLessOrEqual 60000
            $script:sleeps[2] | Should -BeGreaterThan 110000
            $script:sleeps[2] | Should -BeLessOrEqual 120000
            $sess.ThrottledRequests.Count | Should -Be 5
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
            }
            finally {
                $script:SnipeitPSSession.url = $savedUrl
                $script:SnipeitPSSession.apiKey = $savedKey
            }
        }
    }
}
