BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Formal Verification - Adaptive Throttle Ordering and WebSession Pool Safety' {
    InModuleScope SnipeitPS {
        It 'Computes Adaptive delay from the minimum timestamp in an unsorted queue without inflating past throttlePeriod' {
            $script:recordedSleep = 0
            Mock Start-Sleep {
                param([int]$Milliseconds)
                $script:recordedSleep = $Milliseconds
            }

            $now = (Get-Date).ToFileTime()
            $session = [ordered]@{
                throttleLimit       = 3
                throttlePeriod      = 1000
                throttleMode        = 'Adaptive'
                throttleThreshold   = 50
                throttledRequests   = [System.Collections.Generic.Queue[long]]::new()
                lastRequestFileTime = 0L
            }
            $session.throttledRequests.Enqueue($now + 5000000L)
            $session.throttledRequests.Enqueue($now - 2000000L)

            Wait-SnipeitSessionThrottle -Session $session
            $script:recordedSleep | Should -BeGreaterOrEqual 0
            $script:recordedSleep | Should -BeLessOrEqual 1000
        }

        It 'Falls back to a fresh WebRequestSession if pooled ThreadLocal is disposed during unload' {
            $savedPool = $script:SnipeitWebSessionPool
            $savedSha = $script:SnipeitSha256Pool
            try {
                $disposedPool = [System.Threading.ThreadLocal[System.Collections.Generic.Dictionary[string, object]]]::new()
                $disposedPool.Dispose()
                $script:SnipeitWebSessionPool = $disposedPool

                $ws = Get-SnipeitWebSession -Origin 'https://unload.invalid' -BasePath '/app' -Token 'tok-123'
                $ws | Should -Not -BeNullOrEmpty
                $ws | Should -BeOfType ([Microsoft.PowerShell.Commands.WebRequestSession])
            }
            finally {
                $script:SnipeitWebSessionPool = $savedPool
                $script:SnipeitSha256Pool = $savedSha
            }
        }
    }
}
