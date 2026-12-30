function Get-SnipeitWebSession {
    [CmdletBinding()]
    [OutputType([Microsoft.PowerShell.Commands.WebRequestSession])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Origin,

        [Parameter(Mandatory = $false)]
        [AllowEmptyString()]
        [string]$BasePath = '',

        [Parameter(Mandatory = $true)]
        [string]$Token
    )

    $pool = $script:SnipeitWebSessionPool
    if ($null -eq $pool) {
        $pool = [System.Threading.ThreadLocal[System.Collections.Generic.Dictionary[string, object]]]::new()
        $script:SnipeitWebSessionPool = $pool
    }

    $fastRuntime = if ($script:SnipeitAcceleratorEnabled) { $script:SnipeitFastRuntimeType } else { $null }
    $threadWebSessions = $null
    try {
        if ($null -ne $fastRuntime) {
            $webSession = $fastRuntime::TryGetPooledWebSession($Origin, $BasePath, $Token, $pool)
            if ($null -ne $webSession) {
                $webSession.Headers.Clear()
                return $webSession
            }
            $credentialFingerprint = $fastRuntime::Sha256HexUpper($Token)
        }
        else {
            $shaPool = $script:SnipeitSha256Pool
            if ($null -eq $shaPool) {
                $shaPool = [System.Threading.ThreadLocal[System.Security.Cryptography.SHA256]]::new($true)
                $script:SnipeitSha256Pool = $shaPool
            }
            $sha256 = $shaPool.Value
            if ($null -eq $sha256) {
                $sha256 = [System.Security.Cryptography.SHA256]::Create()
                $shaPool.Value = $sha256
            }
            $tokenBytes = [System.Text.Encoding]::UTF8.GetBytes($Token)
            try {
                $tokenHashBytes = $sha256.ComputeHash($tokenBytes)
                $credentialFingerprint = if ($script:IsPowerShell7) {
                    [System.Convert]::ToHexString($tokenHashBytes)
                }
                else {
                    [System.BitConverter]::ToString($tokenHashBytes).Replace('-', '')
                }
            }
            finally {
                [System.Array]::Clear($tokenBytes, 0, $tokenBytes.Length)
            }
        }
        $threadWebSessions = $pool.Value
        if ($null -eq $threadWebSessions) {
            $threadWebSessions = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
            $pool.Value = $threadWebSessions
        }
    }
    catch [System.ObjectDisposedException] {
        $freshSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
        $freshSession.Headers.Clear()
        return $freshSession
    }

    $normalizedBasePath = if ($null -ne $BasePath) { $BasePath } else { '' }
    $webSessionScopeKey = "$($Origin.ToLowerInvariant())|$normalizedBasePath|$credentialFingerprint"
    $webSession = $null
    if (-not $threadWebSessions.TryGetValue($webSessionScopeKey, [ref]$webSession)) {
        if ($threadWebSessions.Count -ge 16) {
            $threadWebSessions.Clear()
        }
        $webSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
        $threadWebSessions[$webSessionScopeKey] = $webSession
    }
    $webSession.Headers.Clear()
    return $webSession
}
