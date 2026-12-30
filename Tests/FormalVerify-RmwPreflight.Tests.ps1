BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Formal Verification - RMW Pre-Flight Session Pinning' {
    InModuleScope SnipeitPS {
        It 'Pins Set-SnipeitFieldsetOrder pre-flight lookup and reorder POST to the same tenant even if global session switches' {
            $script:SnipeitPSSession.url = 'https://tenant-a.invalid'
            $script:SnipeitPSSession.apiKey = ConvertTo-SecureString 'key-a' -AsPlainText -Force
            $script:SnipeitPSSession.throttleLimit = 0

            $script:capturedPostUrl = $null
            Mock Get-SnipeitFieldsetField -ModuleName SnipeitPS {
                param($id, $Session)
                $script:SnipeitPSSession.url = 'https://tenant-b.invalid'
                $script:SnipeitPSSession.apiKey = ConvertTo-SecureString 'key-b' -AsPlainText -Force
                return @(
                    [pscustomobject]@{ id = 10 }
                    [pscustomobject]@{ id = 20 }
                )
            }
            Mock Invoke-SnipeitMethod -ModuleName SnipeitPS {
                param($Route, $Method, $Session)
                $script:capturedPostUrl = if ($Session -is [SnipeitSession]) { $Session.Url } else { $script:SnipeitPSSession.url }
                return [pscustomobject]@{ status = 'success' }
            }

            $res = Set-SnipeitFieldsetOrder -id 3 -item 20, 10 -Confirm:$false
            $res.status | Should -Be 'success'
            $script:capturedPostUrl | Should -Be 'https://tenant-a.invalid'
        }
    }
}
