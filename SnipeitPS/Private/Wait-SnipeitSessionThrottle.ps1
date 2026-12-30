<#
.SYNOPSIS
Enforces per-session rate limiting and reserves the next request slot.

.DESCRIPTION
Reads throttle settings from a SnipeitSession or module session dictionary, preserves
the shared Queue[long] instance under a session-level lock, accounts for pending future
reservations across overlapping REST and file-download callers, and sleeps if required.

.PARAMETER Session
Active SnipeitSession instance or module session dictionary.
#>
function Wait-SnipeitSessionThrottle {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object]$Session
    )

    $tLimit = if ($Session -is [System.Collections.IDictionary]) { [int]$Session['throttleLimit'] } else { [int]$Session.ThrottleLimit }
    if ($tLimit -le 0) {
        return
    }

    $tPeriod = if ($Session -is [System.Collections.IDictionary]) { [int]$Session['throttlePeriod'] } else { [int]$Session.ThrottlePeriod }
    $tMode = if ($Session -is [System.Collections.IDictionary]) { [string]$Session['throttleMode'] } else { [string]$Session.ThrottleMode }
    $tThreshold = if ($Session -is [System.Collections.IDictionary]) { [int]$Session['throttleThreshold'] } else { [int]$Session.ThrottleThreshold }

    $periodTicks = [long]$tPeriod * 10000L

    $sessionLock = if ($Session -is [System.Collections.IDictionary] -and $null -ne $Session.SyncRoot) {
        $Session.SyncRoot
    }
    else {
        $Session
    }

    $naptime = 0L
    [System.Threading.Monitor]::Enter($sessionLock)
    try {
        $nowFileTime = (Get-Date).ToFileTime()
        $cutoff = $nowFileTime - $periodTicks
        if ($Session -is [System.Collections.IDictionary]) {
            $queue = $Session['throttledRequests']
        }
        else {
            $queue = $Session.ThrottledRequests
        }

        if ($null -eq $queue -or $queue -isnot [System.Collections.Generic.Queue[long]]) {
            $existing = if ($null -ne $queue) { [long[]]$queue } else { [long[]]@() }
            if ($existing.Length -gt 1) {
                [System.Array]::Sort($existing)
            }
            $queue = [System.Collections.Generic.Queue[long]]::new()
            foreach ($t in $existing) {
                if ($t -gt $cutoff) {
                    $queue.Enqueue($t)
                }
            }
            if ($Session -is [System.Collections.IDictionary]) {
                $Session['throttledRequests'] = $queue
            }
            else {
                $Session.ThrottledRequests = $queue
            }
        }

        [System.Threading.Monitor]::Enter($queue)
        try {
            while ($queue.Count -gt 0 -and $queue.Peek() -le $cutoff) {
                [void]$queue.Dequeue()
            }

            $reqCount = $queue.Count
            switch ($tMode) {
                "Burst" {
                    if ($reqCount -ge $tLimit -and $reqCount -gt 0) {
                        $items = $queue.ToArray()
                        if ($items.Length -gt 1) {
                            [System.Array]::Sort($items)
                        }
                        $anchor = $items[$reqCount - $tLimit]
                        $targetTime = $anchor + $periodTicks
                        if ($targetTime -gt $nowFileTime) {
                            $naptime = [Math]::Max(1L, [long][Math]::Ceiling(($targetTime - $nowFileTime) / 10000.0))
                        }
                    }
                }
                "Constant" {
                    $lastTime = if ($Session -is [System.Collections.IDictionary]) { [long]$Session['lastRequestFileTime'] } else { [long]$Session.LastRequestFileTime }
                    if ($queue.Count -gt 0) {
                        foreach ($ts in $queue) {
                            if ($ts -gt $lastTime) {
                                $lastTime = $ts
                            }
                        }
                    }
                    if ($lastTime -gt 0 -and $tLimit -gt 0) {
                        $intervalTicks = [long][Math]::Ceiling($periodTicks / [double]$tLimit)
                        $targetTime = $lastTime + $intervalTicks
                        if ($targetTime -gt $nowFileTime) {
                            $naptime = [Math]::Max(1L, [long][Math]::Ceiling(($targetTime - $nowFileTime) / 10000.0))
                        }
                    }
                }
                "Adaptive" {
                    $unThrottledRequests = $tLimit * ($tThreshold / 100)
                    if ($reqCount -ge $tLimit -and $reqCount -gt 0) {
                        $items = $queue.ToArray()
                        if ($items.Length -gt 1) {
                            [System.Array]::Sort($items)
                        }
                        $anchor = $items[$reqCount - $tLimit]
                        $targetTime = $anchor + $periodTicks
                        if ($targetTime -gt $nowFileTime) {
                            $naptime = [Math]::Max(1L, [long][Math]::Ceiling(($targetTime - $nowFileTime) / 10000.0))
                        }
                    }
                    elseif ($reqCount -ge $unThrottledRequests -and $reqCount -gt 0) {
                        $oldest = [long]::MaxValue
                        foreach ($ts in $queue) {
                            if ($ts -lt $oldest) {
                                $oldest = $ts
                            }
                        }
                        $elapsedMs = [Math]::Max(0.0, [Math]::Round(($nowFileTime - $oldest) / 10000.0))
                        $remainingPeriodMs = [Math]::Max(0.0, ($tPeriod - $elapsedMs))
                        $remaining = $tLimit - $reqCount
                        if ($remaining -lt 1) { $remaining = 1 }
                        $naptime = [long][Math]::Round($remainingPeriodMs / $remaining)
                    }
                }
            }
            $scheduledTime = $nowFileTime + ($naptime * 10000L)
            $queue.Enqueue($scheduledTime)
            if ($Session -is [System.Collections.IDictionary]) {
                $Session['lastRequestFileTime'] = $scheduledTime
            }
            else {
                $Session.LastRequestFileTime = $scheduledTime
            }
        }
        finally {
            [System.Threading.Monitor]::Exit($queue)
        }
    }
    finally {
        [System.Threading.Monitor]::Exit($sessionLock)
    }

    if ($naptime -gt 0) {
        $safeNap = [int][Math]::Min([int]::MaxValue, [Math]::Max(0L, $naptime))
        Start-Sleep -Milliseconds $safeNap
    }
}
