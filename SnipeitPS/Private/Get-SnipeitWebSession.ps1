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

    if ($null -eq $script:SnipeitWebSessionPool) {
        $script:SnipeitWebSessionPool = [System.Threading.ThreadLocal[System.Collections.Generic.Dictionary[string, object]]]::new()
    }

    $fastRuntime = if ($script:SnipeitAcceleratorEnabled) { $script:SnipeitFastRuntimeType } else { $null }
    if ($null -ne $fastRuntime) {
        $webSession = $fastRuntime::TryGetPooledWebSession($Origin, $BasePath, $Token, $script:SnipeitWebSessionPool)
        if ($null -ne $webSession) {
            $webSession.Headers.Clear()
            return $webSession
        }
        $credentialFingerprint = $fastRuntime::Sha256HexUpper($Token)
    }
    else {
        if ($null -eq $script:SnipeitSha256Pool) {
            $script:SnipeitSha256Pool = [System.Threading.ThreadLocal[System.Security.Cryptography.SHA256]]::new($true)
        }
        $sha256 = $script:SnipeitSha256Pool.Value
        if ($null -eq $sha256) {
            $sha256 = [System.Security.Cryptography.SHA256]::Create()
            $script:SnipeitSha256Pool.Value = $sha256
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

    $threadWebSessions = $script:SnipeitWebSessionPool.Value
    if ($null -eq $threadWebSessions) {
        $threadWebSessions = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
        $script:SnipeitWebSessionPool.Value = $threadWebSessions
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
