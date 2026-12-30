BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Formal Verification B5 - Multi-Step Public Cmdlet Session Pinning' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $script:SnipeitPSSession['url'] = 'https://tenant-a.invalid'
            $script:SnipeitPSSession['apiKey'] = ConvertTo-SecureString 'key-a' -AsPlainText -Force
            $script:SnipeitPSSession['legacyUrl'] = $null
            $script:SnipeitPSSession['legacyApiKey'] = $null
            $script:SnipeitPSSession['throttleLimit'] = 0
        }

        It 'Pins New-SnipeitAssetLabel across Get-SnipeitAsset loop and POST labels' {
            $script:capturedLabelSessions = [System.Collections.Generic.List[string]]::new()
            Mock Get-SnipeitAsset -ModuleName SnipeitPS {
                param($id, $Session)
                $script:capturedLabelSessions.Add("GET:$($Session.Url)")
                $script:SnipeitPSSession['url'] = 'https://tenant-b.invalid'
                $script:SnipeitPSSession['apiKey'] = ConvertTo-SecureString 'key-b' -AsPlainText -Force
                return [pscustomobject]@{ id = $id; asset_tag = "TAG-$id" }
            }
            Mock Invoke-SnipeitMethod -ModuleName SnipeitPS {
                param($Api, $Method, $Body, $Session)
                $script:capturedLabelSessions.Add("POST:$($Session.Url)")
                return [pscustomobject]@{ status = 'success' }
            }

            $null = New-SnipeitAssetLabel -asset_ids 1, 2 -Confirm:$false
            $script:capturedLabelSessions.Count | Should -Be 3
            ($script:capturedLabelSessions | Where-Object { $_ -notlike '*https://tenant-a.invalid' }).Count | Should -Be 0
        }

        It 'Pins New-SnipeitAssetMaintenance across type lookup and POST maintenances' {
            $script:capturedMaintSessions = [System.Collections.Generic.List[string]]::new()
            Mock Resolve-SnipeitMaintenanceTypeId -ModuleName SnipeitPS {
                param($Name, $Session)
                $script:capturedMaintSessions.Add("LOOKUP:$($Session.Url)")
                $script:SnipeitPSSession['url'] = 'https://tenant-b.invalid'
                $script:SnipeitPSSession['apiKey'] = ConvertTo-SecureString 'key-b' -AsPlainText -Force
                return 7
            }
            Mock Invoke-SnipeitMethod -ModuleName SnipeitPS {
                param($Api, $Method, $Body, $Session)
                $script:capturedMaintSessions.Add("POST:$($Session.Url)")
                return [pscustomobject]@{ id = 9 }
            }

            $null = New-SnipeitAssetMaintenance -asset_id 1 -asset_maintenance_type 'Repair' -title 'Fix' -start_date ([datetime]'2026-05-01') -Confirm:$false
            $script:capturedMaintSessions | Should -Be @('LOOKUP:https://tenant-a.invalid', 'POST:https://tenant-a.invalid')
        }

        It 'Pins Reset-SnipeitAssetOwner across multi-ID checkin loop' {
            $script:capturedResetSessions = [System.Collections.Generic.List[string]]::new()
            Mock Invoke-SnipeitMethod -ModuleName SnipeitPS {
                param($Route, $RouteTokens, $Method, $Body, $Session)
                $script:capturedResetSessions.Add($Session.Url)
                $script:SnipeitPSSession['url'] = 'https://tenant-b.invalid'
                $script:SnipeitPSSession['apiKey'] = ConvertTo-SecureString 'key-b' -AsPlainText -Force
                return [pscustomobject]@{ status = 'success' }
            }

            $null = Reset-SnipeitAssetOwner -id 10, 11 -Confirm:$false
            $script:capturedResetSessions | Should -Be @('https://tenant-a.invalid', 'https://tenant-a.invalid')
        }
    }
}
