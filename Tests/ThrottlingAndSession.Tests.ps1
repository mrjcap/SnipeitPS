BeforeAll {
    . "$PSScriptRoot/../SnipeitPS/Classes/SnipeitCache.ps1"
    . "$PSScriptRoot/../SnipeitPS/Classes/SnipeitSession.ps1"
    . "$PSScriptRoot/../SnipeitPS/Classes/SnipeitCompleters.ps1"
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe "Throttling Queue & Multi-Tenant Session Architecture" {
    Context "SnipeitSession Class" {
        It "Instantiates SnipeitSession and encapsulates credentials" {
            $sec = ConvertTo-SecureString "test-token" -AsPlainText -Force
            $session = [SnipeitSession]::new("https://tenant1.snipeit.local", $sec)

            $session.Url | Should -Be "https://tenant1.snipeit.local"
            $session.ApiKey | Should -Be $sec
            ($null -ne $session.ThrottledRequests) | Should -BeTrue
        }
    }

    Context "Queue-Based Rate Limiting" {
        It "Maintains sliding window without memory leaks using Queue[long]" {
            InModuleScope 'SnipeitPS' {
                $sess = [ordered]@{
                    url = "https://mock.snipeit.local"
                    apiKey = "mock-token"
                    legacyUrl = $null
                    legacyApiKey = $null
                    throttleLimit = 100
                    throttleThreshold = 90
                    throttleMode = "Burst"
                    throttlePeriod = 60000
                    throttledRequests = [System.Collections.Generic.Queue[long]]::new()
                }

                Mock Invoke-RestMethod {
                    return [PSCustomObject]@{ id = 1; name = "Asset 1" }
                }

                Invoke-SnipeitMethod -Api "/api/v1/hardware/1" -Session $sess
                $sess.throttledRequests.Count | Should -Be 1
                ($sess.throttledRequests -is [System.Collections.Generic.Queue[long]]) | Should -BeTrue
            }
        }

        It "Never books more than throttleLimit slots inside one throttlePeriod in Constant mode when periodTicks/limit does not divide evenly" {
            InModuleScope 'SnipeitPS' {
                $baseTicks = [datetime]::new(2026, 12, 18, 0, 0, 0, [DateTimeKind]::Utc).ToFileTimeUtc()
                $script:mockNowTicks = $baseTicks
                $script:mockSleeps = [System.Collections.Generic.List[int]]::new()

                Mock Get-Date { [datetime]::FromFileTimeUtc($script:mockNowTicks) }
                Mock Start-Sleep {
                    param($Milliseconds)
                    $script:mockSleeps.Add([int]$Milliseconds)
                }

                $sess = [ordered]@{
                    throttleLimit       = 3
                    throttlePeriod      = 1
                    throttleMode        = 'Constant'
                    throttleThreshold   = 90
                    throttledRequests   = [System.Collections.Generic.Queue[long]]::new()
                    lastRequestFileTime = 0L
                }

                $arrivals = @(0L, 3333L, 6666L, 9999L)
                $booked = [System.Collections.Generic.List[long]]::new()
                foreach ($offset in $arrivals) {
                    $script:mockNowTicks = $baseTicks + $offset
                    Wait-SnipeitSessionThrottle -Session $sess
                    $booked.Add([long]$sess['lastRequestFileTime'])
                }

                ($booked[3] - $booked[0]) | Should -BeGreaterOrEqual 10000L
                $script:mockSleeps.Count | Should -BeGreaterThan 0
            }
        }

        It "Keeps SnipeitSession class path consistent with Constant ceiling spacing" {
            InModuleScope 'SnipeitPS' {
                $baseTicks = [datetime]::new(2026, 12, 18, 0, 0, 0, [DateTimeKind]::Utc).ToFileTimeUtc()
                $script:mockNowTicks = $baseTicks

                Mock Get-Date { [datetime]::FromFileTimeUtc($script:mockNowTicks) }
                Mock Start-Sleep { param($Milliseconds) }

                $sec = [System.Security.SecureString]::new()
                foreach ($ch in 'test-token'.ToCharArray()) { $sec.AppendChar($ch) }
                $sec.MakeReadOnly()
                $session = ('SnipeitSession' -as [type])::new('https://mock.snipeit.local', $sec)
                $session.ThrottleLimit = 3
                $session.ThrottlePeriod = 4
                $session.ThrottleMode = 'Constant'

                $arrivals = @(0L, 13333L, 26666L, 29999L)
                $booked = [System.Collections.Generic.List[long]]::new()
                foreach ($offset in $arrivals) {
                    $script:mockNowTicks = $baseTicks + $offset
                    Wait-SnipeitSessionThrottle -Session $session
                    $booked.Add([long]$session.LastRequestFileTime)
                }

                ($booked[3] - $booked[0]) | Should -BeGreaterOrEqual 40000L
            }
        }
    }
}
