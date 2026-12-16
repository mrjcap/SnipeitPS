BeforeAll {
    $script:repositoryRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $script:repositoryRoot 'SnipeitPS/SnipeitPS.psd1') -Force
}

Describe 'HTTP keep-alive WebSession isolation' {
    Context 'HTTP keep-alive WebSession isolation and in-place cookie expiry' {
        It 'Reuses WebSession per tenant/credential, isolates tenants and path casing, clears headers, and expires cookies in place' {
            InModuleScope 'SnipeitPS' {
                $keyA1 = ConvertTo-SecureString 'tenant-a-key-1' -AsPlainText -Force
                $keyA2 = ConvertTo-SecureString 'tenant-a-key-2' -AsPlainText -Force
                $sessA1 = [SnipeitSession]::new('https://tenant-a.invalid/AppA', $keyA1)
                $sessA1Lower = [SnipeitSession]::new('https://tenant-a.invalid/appa', $keyA1)
                $sessA2 = [SnipeitSession]::new('https://tenant-a.invalid/AppA', $keyA2)
                $sessB = [SnipeitSession]::new('https://tenant-b.invalid', $keyA1)
                foreach ($s in @($sessA1, $sessA1Lower, $sessA2, $sessB)) { $s.ThrottleLimit = 0 }

                $script:capturedSessions = [System.Collections.Generic.List[object]]::new()
                Mock Invoke-RestMethod {
                    param($Uri, $Headers, $WebSession)
                    $script:capturedSessions.Add($WebSession)
                    if ($null -ne $WebSession) {
                        $WebSession.Headers['Authorization'] = $Headers['Authorization']
                        $cookie = [System.Net.Cookie]::new('snipeit_session', 'secret-cookie', '/', ([System.Uri]$Uri).Host)
                        $WebSession.Cookies.Add([System.Uri]$Uri, $cookie)
                    }
                    [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 1 } }
                }

                $null = Invoke-SnipeitHttpRequest -Request @{ Uri = 'https://tenant-a.invalid/AppA/api/v1/hardware'; Method = 'GET' } -Session $sessA1
                $cookieContainerBefore = $script:capturedSessions[0].Cookies
                $null = Invoke-SnipeitHttpRequest -Request @{ Uri = 'https://tenant-a.invalid/AppA/api/v1/hardware'; Method = 'GET' } -Session $sessA1
                $null = Invoke-SnipeitHttpRequest -Request @{ Uri = 'https://tenant-a.invalid/appa/api/v1/hardware'; Method = 'GET' } -Session $sessA1Lower
                $null = Invoke-SnipeitHttpRequest -Request @{ Uri = 'https://tenant-a.invalid/AppA/api/v1/hardware'; Method = 'GET' } -Session $sessA2
                $null = Invoke-SnipeitHttpRequest -Request @{ Uri = 'https://tenant-b.invalid/api/v1/hardware'; Method = 'GET' } -Session $sessB

                $script:capturedSessions.Count | Should -Be 5
                [object]::ReferenceEquals($script:capturedSessions[0], $script:capturedSessions[1]) | Should -BeTrue
                [object]::ReferenceEquals($script:capturedSessions[0].Cookies, $cookieContainerBefore) | Should -BeTrue
                [object]::ReferenceEquals($script:capturedSessions[0], $script:capturedSessions[2]) | Should -BeFalse
                [object]::ReferenceEquals($script:capturedSessions[0], $script:capturedSessions[3]) | Should -BeFalse
                [object]::ReferenceEquals($script:capturedSessions[0], $script:capturedSessions[4]) | Should -BeFalse

                $wsA1 = $script:capturedSessions[0]
                $wsA1.Headers.Count | Should -Be 0
                $remainingCookies = @($wsA1.Cookies.GetCookies([System.Uri]'https://tenant-a.invalid/AppA/api/v1/hardware') | Where-Object { -not $_.Expired })
                $remainingCookies.Count | Should -Be 0
            }
        }

        It 'Reuses tenant-scoped WebSession in Save-SnipeitApiFile, clears headers, and expires cookies in place' {
            InModuleScope 'SnipeitPS' {
                $keyA1 = ConvertTo-SecureString 'dl-key-a1' -AsPlainText -Force
                $keyA2 = ConvertTo-SecureString 'dl-key-a2' -AsPlainText -Force
                $sessA1 = [SnipeitSession]::new('https://dl-a.invalid/app', $keyA1)
                $sessA2 = [SnipeitSession]::new('https://dl-a.invalid/app', $keyA2)
                foreach ($s in @($sessA1, $sessA2)) { $s.ThrottleLimit = 0 }

                $script:capturedDlSessions = [System.Collections.Generic.List[object]]::new()
                Mock Invoke-WebRequest {
                    param($Uri, $Headers, $WebSession, $OutFile)
                    $script:capturedDlSessions.Add($WebSession)
                    if ($null -ne $WebSession) {
                        $WebSession.Headers['Authorization'] = $Headers['Authorization']
                        $cookie = [System.Net.Cookie]::new('snipeit_dl', 'secret-dl', '/', ([System.Uri]$Uri).Host)
                        $WebSession.Cookies.Add([System.Uri]$Uri, $cookie)
                    }
                    [System.IO.File]::WriteAllText($OutFile, 'FILECONTENT')
                    [pscustomobject]@{ Headers = @{ 'Content-Type' = 'application/octet-stream' } }
                }

                $out1 = Join-Path $TestDrive 'dl1.bin'
                $out2 = Join-Path $TestDrive 'dl2.bin'
                $out3 = Join-Path $TestDrive 'dl3.bin'
                $null = Save-SnipeitApiFile -Uri 'https://dl-a.invalid/app/api/v1/hardware/1/files/1' -OutFile $out1 -Session $sessA1
                $cookieContainerBefore = $script:capturedDlSessions[0].Cookies
                $null = Save-SnipeitApiFile -Uri 'https://dl-a.invalid/app/api/v1/hardware/1/files/2' -OutFile $out2 -Session $sessA1
                $null = Save-SnipeitApiFile -Uri 'https://dl-a.invalid/app/api/v1/hardware/1/files/3' -OutFile $out3 -Session $sessA2

                $script:capturedDlSessions.Count | Should -Be 3
                [object]::ReferenceEquals($script:capturedDlSessions[0], $script:capturedDlSessions[1]) | Should -BeTrue
                [object]::ReferenceEquals($script:capturedDlSessions[0].Cookies, $cookieContainerBefore) | Should -BeTrue
                [object]::ReferenceEquals($script:capturedDlSessions[0], $script:capturedDlSessions[2]) | Should -BeFalse
                $script:capturedDlSessions[0].Headers.Count | Should -Be 0
                $remaining = @($script:capturedDlSessions[0].Cookies.GetCookies([System.Uri]'https://dl-a.invalid/app/api/v1/hardware/1/files/1') | Where-Object { -not $_.Expired })
                $remaining.Count | Should -Be 0
            }
        }
    }
}
