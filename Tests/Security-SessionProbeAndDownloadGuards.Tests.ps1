BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Isolated Connect-SnipeitPS probing and file-download origin guards' {
    InModuleScope 'SnipeitPS' {
        BeforeAll {
            function ConvertTo-TestSecureSecret {
                param([string]$Value)
                $sec = [System.Security.SecureString]::new()
                foreach ($ch in $Value.ToCharArray()) { $sec.AppendChar($ch) }
                $sec.MakeReadOnly()
                return $sec
            }
        }

        BeforeEach {
            $script:savedUrl = $script:SnipeitPSSession['url']
            $script:savedApiKey = $script:SnipeitPSSession['apiKey']
            $script:savedHadLegacyUrl = $script:SnipeitPSSession.Contains('legacyUrl')
            $script:savedLegacyUrl = if ($script:savedHadLegacyUrl) { $script:SnipeitPSSession['legacyUrl'] } else { $null }
            $script:savedHadLegacyApiKey = $script:SnipeitPSSession.Contains('legacyApiKey')
            $script:savedLegacyApiKey = if ($script:savedHadLegacyApiKey) { $script:SnipeitPSSession['legacyApiKey'] } else { $null }
            $script:savedThrottleLimit = $script:SnipeitPSSession['throttleLimit']
            $script:savedThrottlePeriod = $script:SnipeitPSSession['throttlePeriod']
            $script:savedThrottleMode = $script:SnipeitPSSession['throttleMode']
            $script:savedThrottleThreshold = $script:SnipeitPSSession['throttleThreshold']
            $script:savedThrottledRequests = $script:SnipeitPSSession['throttledRequests']
            $script:savedHadLastRequestFileTime = $script:SnipeitPSSession.Contains('lastRequestFileTime')
            $script:savedLastRequestFileTime = $script:SnipeitPSSession['lastRequestFileTime']

            $script:SnipeitPSSession['url'] = 'https://tenant-a.invalid'
            $script:SnipeitPSSession['apiKey'] = ConvertTo-TestSecureSecret 'secret-key-a'
            $script:SnipeitPSSession['legacyUrl'] = $null
            $script:SnipeitPSSession['legacyApiKey'] = $null
            $script:SnipeitPSSession['throttleLimit'] = 0
            $script:SnipeitPSSession['throttledRequests'] = [System.Collections.Generic.Queue[long]]::new()

            Mock Invoke-RestMethod { throw 'Unexpected unmocked Invoke-RestMethod call' }
            Mock Invoke-WebRequest { throw 'Unexpected unmocked Invoke-WebRequest call' }
        }

        AfterEach {
            $script:SnipeitPSSession['url'] = $script:savedUrl
            $script:SnipeitPSSession['apiKey'] = $script:savedApiKey
            if ($script:savedHadLegacyUrl) {
                $script:SnipeitPSSession['legacyUrl'] = $script:savedLegacyUrl
            }
            elseif ($script:SnipeitPSSession.Contains('legacyUrl')) {
                $script:SnipeitPSSession.Remove('legacyUrl')
            }
            if ($script:savedHadLegacyApiKey) {
                $script:SnipeitPSSession['legacyApiKey'] = $script:savedLegacyApiKey
            }
            elseif ($script:SnipeitPSSession.Contains('legacyApiKey')) {
                $script:SnipeitPSSession.Remove('legacyApiKey')
            }
            $script:SnipeitPSSession['throttleLimit'] = $script:savedThrottleLimit
            $script:SnipeitPSSession['throttlePeriod'] = $script:savedThrottlePeriod
            $script:SnipeitPSSession['throttleMode'] = $script:savedThrottleMode
            $script:SnipeitPSSession['throttleThreshold'] = $script:savedThrottleThreshold
            $script:SnipeitPSSession['throttledRequests'] = $script:savedThrottledRequests
            if ($script:savedHadLastRequestFileTime) {
                $script:SnipeitPSSession['lastRequestFileTime'] = $script:savedLastRequestFileTime
            }
            elseif ($script:SnipeitPSSession.Contains('lastRequestFileTime')) {
                $script:SnipeitPSSession.Remove('lastRequestFileTime')
            }
        }

        Context 'Connect-SnipeitPS isolated candidate probing' {
            It 'Counts the verified probe toward the next request throttle limit' {
                $script:probeTime = [datetime]::new(2026, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)
                Mock Get-Date { $script:probeTime }
                Mock Start-Sleep {}
                Mock Invoke-RestMethod { [pscustomobject]@{ total = 0; rows = @() } }

                Connect-SnipeitPS -url 'https://tenant-b.invalid' -apiKey 'verified-key-b' -throttleLimit 1 -throttlePeriod 5000 -throttleMode Constant

                $queue = $script:SnipeitPSSession['throttledRequests']
                $queue.Count | Should -Be 1
                $queue.Peek() | Should -Be ($script:probeTime.ToFileTime())
                $script:SnipeitPSSession['lastRequestFileTime'] | Should -Be ($queue.Peek())
                Should -Invoke Start-Sleep -Times 0 -Exactly

                $null = Invoke-SnipeitMethod -Api '/api/v1/hardware' -Method GET
                Should -Invoke Start-Sleep -Times 1 -Exactly -ParameterFilter { $Milliseconds -eq 5000 }
            }

            It 'Leaves the active throttle history intact after a failed throttled probe' {
                $queue = $script:SnipeitPSSession['throttledRequests']
                $lastRequest = (Get-Date).ToFileTime()
                $queue.Enqueue($lastRequest)
                $script:SnipeitPSSession['lastRequestFileTime'] = $lastRequest
                $script:SnipeitPSSession['throttleLimit'] = 5
                Mock Invoke-RestMethod { [pscustomobject]@{ status = 'error'; messages = 'Unauthorized' } }

                { Connect-SnipeitPS -url 'https://tenant-b-bad.invalid' -apiKey 'bad-key-b' -throttleLimit 1 } |
                    Should -Throw '*Cannot verify connection*'

                $script:SnipeitPSSession['throttleLimit'] | Should -Be 5
                $script:SnipeitPSSession['lastRequestFileTime'] | Should -Be $lastRequest
                [object]::ReferenceEquals($script:SnipeitPSSession['throttledRequests'], $queue) | Should -BeTrue
                $queue.Count | Should -Be 1
                $queue.Peek() | Should -Be $lastRequest
            }

            It 'Never exposes unverified candidate credentials to concurrent callers during Test-SnipeitPSConnection' {
                $script:concurrentSeen = $null
                Mock Invoke-RestMethod {
                    param($Uri, $Headers)
                    if ([string]$Uri -like 'https://tenant-b-bad.invalid/api/v1/statuslabels*') {
                        $null = Invoke-SnipeitMethod -Api '/api/v1/hardware' -Method GET
                        return [pscustomobject]@{ status = 'error'; messages = 'Unauthorized' }
                    }
                    if ([string]$Uri -like 'https://tenant-a.invalid/api/v1/hardware*') {
                        $script:concurrentSeen = [pscustomobject]@{
                            Uri           = [string]$Uri
                            Authorization = [string]$Headers['Authorization']
                        }
                        return [pscustomobject]@{ total = 0; rows = @() }
                    }
                    throw "Unexpected URI during probe: $Uri"
                }

                { Connect-SnipeitPS -url 'https://tenant-b-bad.invalid' -apiKey 'unverified-key-b' } |
                Should -Throw '*Cannot verify connection*'

                $script:concurrentSeen | Should -Not -BeNullOrEmpty
                $script:concurrentSeen.Uri | Should -Be 'https://tenant-a.invalid/api/v1/hardware'
                $script:concurrentSeen.Authorization | Should -Be 'Bearer secret-key-a'
                $script:SnipeitPSSession['url'] | Should -Be 'https://tenant-a.invalid'
            }

            It 'Does not falsely succeed when a legacy override targeting a valid tenant is active before probing' {
                $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-c.invalid'; $script:SnipeitPSSession['legacyApiKey'] = ConvertTo-TestSecureSecret 'valid-key-c'
                $script:probedUris = [System.Collections.Generic.List[string]]::new()

                Mock Invoke-RestMethod {
                    param($Uri)
                    $script:probedUris.Add([string]$Uri)
                    if ([string]$Uri -like 'https://tenant-c.invalid/api/v1/statuslabels*') {
                        return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 1 }) }
                    }
                    return [pscustomobject]@{ status = 'error'; messages = 'Bad tenant B' }
                }

                { Connect-SnipeitPS -url 'https://tenant-b-bad.invalid' -apiKey 'bad-key-b' } |
                Should -Throw '*Cannot verify connection*'

                $script:probedUris.Count | Should -Be 1
                $script:probedUris[0] | Should -BeLike 'https://tenant-b-bad.invalid/api/v1/statuslabels*'
                $script:SnipeitPSSession['url'] | Should -Be 'https://tenant-a.invalid'
                $script:SnipeitPSSession['legacyUrl'] | Should -Be 'https://tenant-c.invalid'
            }

            It 'Does not overwrite a newer verified Connect-SnipeitPS session when an earlier probe fails' {
                $script:c2Succeeded = $false
                Mock Invoke-RestMethod {
                    param($Uri)
                    if ([string]$Uri -like 'https://tenant-b-bad.invalid/api/v1/statuslabels*') {
                        Connect-SnipeitPS -url 'https://tenant-c.invalid' -apiKey 'valid-key-c'
                        $script:c2Succeeded = $true
                        return [pscustomobject]@{ status = 'error'; messages = 'Unauthorized on B' }
                    }
                    if ([string]$Uri -like 'https://tenant-c.invalid/api/v1/statuslabels*') {
                        return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 1 }) }
                    }
                    throw "Unexpected URI: $Uri"
                }

                { Connect-SnipeitPS -url 'https://tenant-b-bad.invalid' -apiKey 'bad-key-b' } |
                Should -Throw '*Cannot verify connection*'

                $script:c2Succeeded | Should -BeTrue
                $script:SnipeitPSSession['url'] | Should -Be 'https://tenant-c.invalid'
            }

            It 'Supports explicit -Session on Test-SnipeitPSConnection without touching global state' {
                $customKey = ConvertTo-TestSecureSecret 'custom-key-c'
                $customSession = [SnipeitSession]::new('https://tenant-c.invalid', $customKey)
                $script:capturedReq = $null

                Mock Invoke-RestMethod {
                    param($Uri, $Headers)
                    $script:capturedReq = [pscustomobject]@{
                        Uri           = [string]$Uri
                        Authorization = [string]$Headers['Authorization']
                    }
                    return [pscustomobject]@{ total = 0; rows = @() }
                }

                Test-SnipeitPSConnection -Session $customSession | Should -BeTrue
                $script:capturedReq.Uri | Should -BeLike 'https://tenant-c.invalid/api/v1/statuslabels*'
                $script:capturedReq.Authorization | Should -Be 'Bearer custom-key-c'
                $script:SnipeitPSSession['url'] | Should -Be 'https://tenant-a.invalid'
            }
        }

        Context 'File download credential pairing and Save-SnipeitApiFile origin validation' {
            It 'Pins the URI-paired API key in Save-SnipeitFile even if legacy override switches tenant before transfer' {
                $script:capturedDownload = $null
                $script:injected = $false
                $origConvert = (Get-Command ConvertTo-GetParameter -CommandType Function).ScriptBlock

                function script:ConvertTo-GetParameter {
                    param([hashtable]$InputObject)
                    if (-not $script:injected) {
                        $script:injected = $true
                        $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-c.invalid'; $script:SnipeitPSSession['legacyApiKey'] = ConvertTo-TestSecureSecret 'secret-key-c'
                    }
                    & $origConvert -InputObject $InputObject
                }

                Mock Invoke-WebRequest {
                    param($Uri, $Headers, $OutFile)
                    $script:capturedDownload = [pscustomobject]@{
                        Uri           = [string]$Uri
                        Authorization = [string]$Headers['Authorization']
                    }
                    [System.IO.File]::WriteAllBytes($OutFile, [byte[]]@(1, 2, 3))
                    return [pscustomobject]@{ Headers = @{ 'Content-Type' = 'application/octet-stream' } }
                }

                $dest = Join-Path $TestDrive 'paired-save.bin'
                try {
                    $res = Save-SnipeitFile -EntityType 'hardware' -id 10 -file_id 5 -OutFile $dest -inline:$false -Confirm:$false
                    $res.Length | Should -Be 3
                }
                finally {
                    Set-Item -Path Function:script:ConvertTo-GetParameter -Value $origConvert
                }

                $script:capturedDownload.Uri | Should -Be 'https://tenant-a.invalid/api/v1/hardware/10/files/5?inline=false'
                $script:capturedDownload.Authorization | Should -Be 'Bearer secret-key-a'
            }

            It 'Pins the URI-paired API key in Get-SnipeitFile -AsByteArray even if legacy override switches tenant before transfer' {
                $script:capturedDownload = $null
                $script:injected = $false
                $origConvert = (Get-Command ConvertTo-GetParameter -CommandType Function).ScriptBlock

                function script:ConvertTo-GetParameter {
                    param([hashtable]$InputObject)
                    if (-not $script:injected) {
                        $script:injected = $true
                        $script:SnipeitPSSession['legacyUrl'] = 'https://tenant-c.invalid'; $script:SnipeitPSSession['legacyApiKey'] = ConvertTo-TestSecureSecret 'secret-key-c'
                    }
                    & $origConvert -InputObject $InputObject
                }

                Mock Invoke-WebRequest {
                    param($Uri, $Headers, $OutFile)
                    $script:capturedDownload = [pscustomobject]@{
                        Uri           = [string]$Uri
                        Authorization = [string]$Headers['Authorization']
                    }
                    [System.IO.File]::WriteAllBytes($OutFile, [byte[]]@(9, 8, 7))
                    return [pscustomobject]@{ Headers = @{ 'Content-Type' = 'application/octet-stream' } }
                }

                try {
                    $res = Get-SnipeitFile -EntityType 'hardware' -id 10 -file_id 5 -AsByteArray -inline:$false
                    $res.Length | Should -Be 3
                }
                finally {
                    Set-Item -Path Function:script:ConvertTo-GetParameter -Value $origConvert
                }

                $script:capturedDownload.Uri | Should -Be 'https://tenant-a.invalid/api/v1/hardware/10/files/5?inline=false'
                $script:capturedDownload.Authorization | Should -Be 'Bearer secret-key-a'
            }

            It 'Rejects mismatched origin, base-path escape, embedded credentials, and path traversal in Save-SnipeitApiFile: <Label>' -ForEach @(
                @{ Label = 'mismatched host origin'; SessionUrl = 'https://tenant-a.invalid'; Uri = 'https://tenant-b.invalid/api/v1/hardware/1/files/1'; Pattern = '*origin*' }
                @{ Label = 'outside session base path'; SessionUrl = 'https://tenant-a.invalid/snipeit'; Uri = 'https://tenant-a.invalid/other/api/v1/hardware/1/files/1'; Pattern = '*base path*' }
                @{ Label = 'base-path prefix collision'; SessionUrl = 'https://tenant-a.invalid/snipeit'; Uri = 'https://tenant-a.invalid/snipeit-admin/api/v1/hardware/1/files/1'; Pattern = '*base path*' }
                @{ Label = 'embedded credentials'; SessionUrl = 'https://tenant-a.invalid'; Uri = 'https://user:pass@tenant-a.invalid/api/v1/hardware/1/files/1'; Pattern = '*embedded credentials*' }
                @{ Label = 'empty userinfo delimiter'; SessionUrl = 'https://tenant-a.invalid'; Uri = 'https://@tenant-a.invalid/api/v1/hardware/1/files/1'; Pattern = '*embedded credentials*' }
                @{ Label = 'encoded dot-segment traversal'; SessionUrl = 'https://tenant-a.invalid/snipeit'; Uri = 'https://tenant-a.invalid/snipeit/%2e%2e/other/files/1'; Pattern = '*dot-segment*' }
                @{ Label = 'double-encoded dot-segment traversal'; SessionUrl = 'https://tenant-a.invalid/snipeit'; Uri = 'https://tenant-a.invalid/snipeit/%252e%252e/other/files/1'; Pattern = '*dot-segment*' }
                @{ Label = 'backslash path traversal'; SessionUrl = 'https://tenant-a.invalid/snipeit'; Uri = 'https://tenant-a.invalid/snipeit/%5cother/files/1'; Pattern = '*backslashes*' }
            ) {
                $sess = [SnipeitSession]::new($SessionUrl, (ConvertTo-TestSecureSecret 'secret-key'))
                $dest = Join-Path $TestDrive 'blocked.bin'

                { Save-SnipeitApiFile -Uri $Uri -OutFile $dest -Session $sess } |
                Should -Throw -ExpectedMessage $Pattern

                Should -Invoke Invoke-WebRequest -Times 0 -Exactly
                Test-Path -LiteralPath $dest | Should -BeFalse
            }

            It 'Allows matching origin and base path in Save-SnipeitApiFile' {
                $sess = [SnipeitSession]::new('https://tenant-a.invalid/snipeit', (ConvertTo-TestSecureSecret 'secret-key-subpath'))
                $script:allowedUri = $null
                $script:allowedAuth = $null
                Mock Invoke-WebRequest {
                    param($Uri, $Headers, $OutFile)
                    $script:allowedUri = [string]$Uri
                    $script:allowedAuth = [string]$Headers['Authorization']
                    [System.IO.File]::WriteAllBytes($OutFile, [byte[]]@(4, 5, 6))
                    return [pscustomobject]@{ Headers = @{ 'Content-Type' = 'application/octet-stream' } }
                }

                $dest = Join-Path $TestDrive 'allowed-subpath.bin'
                $res = Save-SnipeitApiFile -Uri 'https://tenant-a.invalid/snipeit/api/v1/hardware/1/files/1' -OutFile $dest -Session $sess
                $res.Length | Should -Be 3
                $script:allowedUri | Should -Be 'https://tenant-a.invalid/snipeit/api/v1/hardware/1/files/1'
                $script:allowedAuth | Should -Be 'Bearer secret-key-subpath'
            }

            It 'Rejects mismatched origin and base-path escape in Save-SnipeitApiFile even when explicit -ApiKey is provided' {
                $sess = [SnipeitSession]::new('https://tenant-a.invalid/snipeit', (ConvertTo-TestSecureSecret 'secret-key-explicit'))
                $dest = Join-Path $TestDrive 'blocked-explicit-key.bin'

                { Save-SnipeitApiFile -Uri 'https://tenant-b.invalid/snipeit/api/v1/hardware/1/files/1' -OutFile $dest -Session $sess -ApiKey $sess.ApiKey } |
                Should -Throw -ExpectedMessage '*origin*'

                { Save-SnipeitApiFile -Uri 'https://tenant-a.invalid/other/api/v1/hardware/1/files/1' -OutFile $dest -Session $sess -ApiKey $sess.ApiKey } |
                Should -Throw -ExpectedMessage '*base path*'

                Should -Invoke Invoke-WebRequest -Times 0 -Exactly
                Test-Path -LiteralPath $dest | Should -BeFalse
            }

            It 'Preserves session base-path WebSession scoping in Save-SnipeitApiFile when explicit -ApiKey is provided' {
                $sess = [SnipeitSession]::new('https://tenant-a.invalid/snipeit', (ConvertTo-TestSecureSecret 'secret-key-subpath-explicit'))
                $script:capturedBasePath = $null
                Mock Get-SnipeitWebSession {
                    param($Origin, $BasePath, $Token)
                    $script:capturedBasePath = $BasePath
                    return [Microsoft.PowerShell.Commands.WebRequestSession]::new()
                }
                Mock Invoke-WebRequest {
                    param($Uri, $Headers, $OutFile)
                    [System.IO.File]::WriteAllBytes($OutFile, [byte[]]@(7, 8, 9))
                    return [pscustomobject]@{ Headers = @{ 'Content-Type' = 'application/octet-stream' } }
                }

                $dest = Join-Path $TestDrive 'subpath-explicit-key.bin'
                $res = Save-SnipeitApiFile -Uri 'https://tenant-a.invalid/snipeit/api/v1/hardware/1/files/1' -OutFile $dest -Session $sess -ApiKey $sess.ApiKey
                $res.Length | Should -Be 3
                $script:capturedBasePath | Should -Be '/snipeit'
            }
        }
    }
}
