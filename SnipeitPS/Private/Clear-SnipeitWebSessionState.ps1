function Clear-SnipeitWebSessionState {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [object]$WebSession,

        [Parameter(Mandatory = $true)]
        [System.Uri]$RequestUri,

        [Parameter(Mandatory = $true)]
        [string]$Origin
    )

    if ($null -ne $WebSession) {
        $WebSession.Headers.Clear()
        $cookieContainer = $WebSession.Cookies
        if ($null -ne $cookieContainer -and $cookieContainer.Count -gt 0) {
            $cookiesToExpire = if ($null -ne $cookieContainer.PSObject.Methods['GetAllCookies']) {
                @($cookieContainer.GetAllCookies())
            }
            else {
                @($cookieContainer.GetCookies($RequestUri)) + @($cookieContainer.GetCookies([System.Uri]$Origin))
            }
            foreach ($cookie in $cookiesToExpire) {
                if ($null -ne $cookie) {
                    $cookie.Expired = $true
                }
            }
        }
    }
}
