<#
.SYNOPSIS
Captures a request-scoped immutable SnipeitSession snapshot for multi-step operations.

.DESCRIPTION
When an explicit session other than the module session is supplied, returns it directly
(validating credentials if RequireCredentials is set). When Session is omitted or is the
module session, captures the active endpoint and throttle state under the same lock and
constructs a request-scoped SnipeitSession so subsequent pre-flight, pagination, cycle-walk,
or mutation steps stay bound to the same tenant even if the global session changes mid-operation.
Preserves shared throttle settings and Queue[long] when ShareThrottle is true.

.PARAMETER Session
Optional SnipeitSession or session dictionary; defaults to $script:SnipeitPSSession.

.PARAMETER RequireCredentials
When specified, throws if the resolved session is missing a valid URL or API key.
#>
function Resolve-SnipeitPinnedSession {
    [CmdletBinding()]
    [OutputType([object])]
    param(
        [Parameter(Mandatory = $false)]
        [object]$Session,

        [switch]$RequireCredentials
    )

    if ($null -ne $Session -and -not [object]::ReferenceEquals($Session, $script:SnipeitPSSession)) {
        if ($RequireCredentials) {
            $null = Resolve-SnipeitSessionEndpoint -Session $Session -RequireCredentials
        }
        return $Session
    }

    $activeSession = $script:SnipeitPSSession
    $sessionLock = $null
    if ($activeSession -is [System.Collections.IDictionary]) {
        $sessionLock = if ($null -ne $activeSession.PSObject.Properties['SyncRoot'] -and $null -ne $activeSession.SyncRoot) {
            $activeSession.SyncRoot
        }
        else {
            $activeSession
        }
        [System.Threading.Monitor]::Enter($sessionLock)
    }

    try {
        $endpoint = $null
        if ($RequireCredentials) {
            $endpoint = Resolve-SnipeitSessionEndpoint -Session $activeSession -RequireCredentials
        }
        else {
            $probe = Resolve-SnipeitSessionEndpoint -Session $activeSession
            $hasProbeUrl = $null -ne $probe.Url -and -not [string]::IsNullOrWhiteSpace([string]$probe.Url)
            $hasProbeKey = $null -ne $probe.ApiKey -and (
                ($probe.ApiKey -is [System.Security.SecureString] -and $probe.ApiKey.Length -gt 0) -or
                ($probe.ApiKey -isnot [System.Security.SecureString] -and -not [string]::IsNullOrWhiteSpace([string]$probe.ApiKey))
            )
            if (-not $hasProbeUrl -or -not $hasProbeKey) {
                return $Session
            }
            $endpoint = if ($probe.UsedLegacyUrl -and -not $probe.ShareThrottle) {
                Resolve-SnipeitSessionEndpoint -Session $activeSession -RequireCredentials
            }
            else {
                $probe
            }
        }

        $trimmedUrl = ([string]$endpoint.Url).Trim().TrimEnd('/')
        $parsedUrl = $null
        if (-not [System.Uri]::TryCreate($trimmedUrl, [System.UriKind]::Absolute, [ref]$parsedUrl) -or
            -not [string]::Equals($parsedUrl.Scheme, 'https', [System.StringComparison]::OrdinalIgnoreCase)) {
            if ($RequireCredentials) {
                throw [System.ArgumentException]::new('Snipe-IT URL must be an absolute HTTPS URL.', 'url')
            }
            return $Session
        }

        $rawKey = $endpoint.ApiKey
        $secureKey = if ($rawKey -is [System.Security.SecureString]) {
            $rawKey
        }
        else {
            $sec = [System.Security.SecureString]::new()
            foreach ($ch in ([string]$rawKey).ToCharArray()) {
                $sec.AppendChar($ch)
            }
            $sec.MakeReadOnly()
            $sec
        }

        $pinned = [SnipeitSession]::new($trimmedUrl, $secureKey)
        $sourceSession = $endpoint.Session
        if ($endpoint.ShareThrottle -and $sourceSession -is [System.Collections.IDictionary]) {
            $hasContainsKey = $null -ne $sourceSession.PSObject.Methods['ContainsKey']
            $hasKey = {
                param([string]$k)
                if ($hasContainsKey) { $sourceSession.ContainsKey($k) } else { $sourceSession.Contains($k) }
            }
            if ((& $hasKey 'throttleLimit') -and $null -ne $sourceSession['throttleLimit']) {
                $pinned.ThrottleLimit = [int]$sourceSession['throttleLimit']
            }
            if ((& $hasKey 'throttleThreshold') -and $null -ne $sourceSession['throttleThreshold'] -and [int]$sourceSession['throttleThreshold'] -ge 1) {
                $pinned.ThrottleThreshold = [int]$sourceSession['throttleThreshold']
            }
            if ((& $hasKey 'throttleMode') -and -not [string]::IsNullOrWhiteSpace([string]$sourceSession['throttleMode'])) {
                $pinned.ThrottleMode = [string]$sourceSession['throttleMode']
            }
            if ((& $hasKey 'throttlePeriod') -and $null -ne $sourceSession['throttlePeriod'] -and [int]$sourceSession['throttlePeriod'] -ge 0) {
                $pinned.ThrottlePeriod = [int]$sourceSession['throttlePeriod']
            }
            if ((& $hasKey 'throttledRequests') -and $sourceSession['throttledRequests'] -is [System.Collections.Generic.Queue[long]]) {
                $sharedQueue = $sourceSession['throttledRequests']
            }
            else {
                $sharedQueue = [System.Collections.Generic.Queue[long]]::new()
                if ((& $hasKey 'throttledRequests') -and $null -ne $sourceSession['throttledRequests']) {
                    $existing = [long[]]@($sourceSession['throttledRequests'])
                    if ($existing.Length -gt 1) {
                        [System.Array]::Sort($existing)
                    }
                    $cutoff = (Get-Date).ToFileTime() - ([long]$pinned.ThrottlePeriod * 10000L)
                    foreach ($ts in $existing) {
                        if ($ts -gt $cutoff) {
                            $sharedQueue.Enqueue($ts)
                        }
                    }
                }
                $sourceSession['throttledRequests'] = $sharedQueue
            }
            if ((& $hasKey 'lastRequestFileTime') -and $null -ne $sourceSession['lastRequestFileTime']) {
                $pinned.LastRequestFileTime = [long]$sourceSession['lastRequestFileTime']
            }
            $pinned.ThrottledRequests = $sharedQueue
        }

        return $pinned
    }
    finally {
        if ($null -ne $sessionLock) {
            [System.Threading.Monitor]::Exit($sessionLock)
        }
    }
}
