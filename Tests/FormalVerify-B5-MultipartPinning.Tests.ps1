BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Formal Verification B5 - Send-SnipeitMultipart Session Pinning' {
    InModuleScope SnipeitPS {
        It 'Pins the validated session snapshot across file spooling and HTTP dispatch' {
            $script:SnipeitPSSession['url'] = 'https://tenant-a.invalid'
            $script:SnipeitPSSession['apiKey'] = ConvertTo-SecureString 'key-a' -AsPlainText -Force
            $script:SnipeitPSSession['legacyUrl'] = $null
            $script:SnipeitPSSession['legacyApiKey'] = $null
            $script:SnipeitPSSession['throttleLimit'] = 0

            $origPin = (Get-Command Resolve-SnipeitPinnedSession -CommandType Function).ScriptBlock
            $script:pinCalls = 0
            function script:Resolve-SnipeitPinnedSession {
                param($Session, [switch]$RequireCredentials)
                $script:pinCalls++
                $snap = & $origPin -Session $Session -RequireCredentials:$RequireCredentials
                $script:SnipeitPSSession['url'] = 'https://tenant-b.invalid'
                $script:SnipeitPSSession['apiKey'] = ConvertTo-SecureString 'key-b' -AsPlainText -Force
                return $snap
            }

            $script:sentSessionUrl = $null
            Mock Invoke-SnipeitHttpRequest -ModuleName SnipeitPS {
                param($Request, $Session)
                $script:sentSessionUrl = $Session.Url
                return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 1 } }
            }

            $tmpFile = Join-Path $TestDrive 'upload.bin'
            [System.IO.File]::WriteAllBytes($tmpFile, [byte[]]@(1, 2, 3, 4))

            try {
                $res = Send-SnipeitMultipart -Uri 'https://tenant-a.invalid/api/v1/hardware/1/files' -Files @($tmpFile)
                $res.status | Should -Be 'success'
                $script:pinCalls | Should -Be 1
                $script:sentSessionUrl | Should -BeExactly 'https://tenant-a.invalid'
            }
            finally {
                Set-Item -Path Function:script:Resolve-SnipeitPinnedSession -Value $origPin
            }
        }
    }
}
