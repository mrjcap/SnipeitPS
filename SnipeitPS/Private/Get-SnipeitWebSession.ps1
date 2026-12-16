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

    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        $tokenHashBytes = $sha256.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Token))
        $credentialFingerprint = [System.BitConverter]::ToString($tokenHashBytes).Replace('-', '')
    }
    finally {
        $sha256.Dispose()
    }

    if ($null -eq $script:SnipeitWebSessionPool) {
        $script:SnipeitWebSessionPool = [System.Threading.ThreadLocal[System.Collections.Generic.Dictionary[string, object]]]::new()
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
