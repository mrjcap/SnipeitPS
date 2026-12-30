<#
.SYNOPSIS
Copies throttle settings and shares or migrates the throttle queue from a source dictionary session.

.DESCRIPTION
Assumes the caller already holds the monitor lock for SourceSession. Copies throttleLimit,
throttleThreshold, throttleMode, throttlePeriod, and lastRequestFileTime onto TargetSession
and shares the existing Queue[long] (or migrates legacy timestamp arrays into a Queue[long]
assigned back onto SourceSession).

.PARAMETER SourceSession
Locked IDictionary session providing throttle settings and queue state.

.PARAMETER TargetSession
SnipeitSession instance receiving copied throttle settings and shared Queue[long].
#>
function Copy-SnipeitSessionThrottle {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object]$SourceSession,

        [Parameter(Mandatory = $true)]
        [SnipeitSession]$TargetSession
    )

    if ($SourceSession -isnot [System.Collections.IDictionary]) {
        return
    }

    $hasContainsKey = $null -ne $SourceSession.PSObject.Methods['ContainsKey']
    $hasKey = {
        param([string]$k)
        if ($hasContainsKey) { $SourceSession.ContainsKey($k) } else { $SourceSession.Contains($k) }
    }

    if ((& $hasKey 'throttleLimit') -and $null -ne $SourceSession['throttleLimit']) {
        $TargetSession.ThrottleLimit = [int]$SourceSession['throttleLimit']
    }
    if ((& $hasKey 'throttleThreshold') -and $null -ne $SourceSession['throttleThreshold'] -and [int]$SourceSession['throttleThreshold'] -ge 1) {
        $TargetSession.ThrottleThreshold = [int]$SourceSession['throttleThreshold']
    }
    if ((& $hasKey 'throttleMode') -and -not [string]::IsNullOrWhiteSpace([string]$SourceSession['throttleMode'])) {
        $TargetSession.ThrottleMode = [string]$SourceSession['throttleMode']
    }
    if ((& $hasKey 'throttlePeriod') -and $null -ne $SourceSession['throttlePeriod'] -and [int]$SourceSession['throttlePeriod'] -ge 0) {
        $TargetSession.ThrottlePeriod = [int]$SourceSession['throttlePeriod']
    }
    if ((& $hasKey 'throttledRequests') -and $SourceSession['throttledRequests'] -is [System.Collections.Generic.Queue[long]]) {
        $sharedQueue = $SourceSession['throttledRequests']
    }
    else {
        $sharedQueue = [System.Collections.Generic.Queue[long]]::new()
        if ((& $hasKey 'throttledRequests') -and $null -ne $SourceSession['throttledRequests']) {
            $existing = [long[]]@($SourceSession['throttledRequests'])
            if ($existing.Length -gt 1) {
                [System.Array]::Sort($existing)
            }
            $cutoff = (Get-Date).ToFileTime() - ([long]$TargetSession.ThrottlePeriod * 10000L)
            foreach ($ts in $existing) {
                if ($ts -gt $cutoff) {
                    $sharedQueue.Enqueue($ts)
                }
            }
        }
        $SourceSession['throttledRequests'] = $sharedQueue
    }
    if ((& $hasKey 'lastRequestFileTime') -and $null -ne $SourceSession['lastRequestFileTime']) {
        $TargetSession.LastRequestFileTime = [long]$SourceSession['lastRequestFileTime']
    }
    $TargetSession.ThrottledRequests = $sharedQueue
}
