BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Snipe-IT API Tier 2 license and maintenance lifecycle guards' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $script:lmSession = [SnipeitSession]::new('https://contract.invalid', $key)
            $script:lmSession.ThrottleLimit = 0
            $script:prevSkip = $env:SNIPEITPS_SKIP_PREFLIGHT
            $env:SNIPEITPS_SKIP_PREFLIGHT = $null
            $script:calls = [System.Collections.Generic.List[object]]::new()
            Mock Invoke-RestMethod { throw "Unexpected Invoke-RestMethod call: $Method $Uri" }
            Mock Invoke-WebRequest { throw "Unexpected Invoke-WebRequest call: $Method $Uri" }
        }

        AfterEach {
            $env:SNIPEITPS_SKIP_PREFLIGHT = $script:prevSkip
        }

        Context 'Set-SnipeitLicense company RMW and retired-seat guards' {
            It 'Hydrates omitted company_id independently per license ID' {
                Mock Invoke-RestMethod {
                    param($Uri, $Method, $Body)
                    $parsed = if ($Body) { [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json } else { $null }
                    $script:calls.Add([pscustomobject]@{ Uri = [string]$Uri; Method = [string]$Method; Body = $parsed })
                    if ($Method -eq 'GET' -and $Uri -like '*/licenses/1') {
                        return [pscustomobject]@{ id = 1; company = [pscustomobject]@{ id = 10 }; seats = 5; reassignable = $true; remaining = 3; free_seats_count = 3 }
                    }
                    if ($Method -eq 'GET' -and $Uri -like '*/licenses/2') {
                        return [pscustomobject]@{ id = 2; company = $null; seats = 5; reassignable = $true; remaining = 3; free_seats_count = 3 }
                    }
                    return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 1 } }
                }

                Set-SnipeitLicense -id @(1, 2) -name 'Office Pro' -Session $script:lmSession -Confirm:$false | Out-Null
                $patches = @($script:calls | Where-Object Method -EQ 'PATCH')
                $patches.Count | Should -Be 2
                $patches[0].Body.company_id | Should -Be 10
                $patches[1].Body.PSObject.Properties.Name | Should -Contain 'company_id'
                ($null -eq $patches[1].Body.company_id) | Should -BeTrue
            }

            It 'Blocks flipping reassignable to true when retired seats exist' {
                Mock Invoke-RestMethod {
                    param($Method)
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 1; company = $null; seats = 5; reassignable = $false; remaining = 3; free_seats_count = 1 }
                    }
                    throw 'PATCH must not execute'
                }

                { Set-SnipeitLicense -id 1 -reassignable $true -Session $script:lmSession -Confirm:$false } | Should -Throw '*retired*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'PATCH' }
            }

            It 'Blocks shrinking seats on a non-reassignable license with retired seats' {
                Mock Invoke-RestMethod {
                    param($Method)
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 1; company = $null; seats = 3; reassignable = $false; remaining = 2; free_seats_count = 1 }
                    }
                    throw 'PATCH must not execute'
                }

                { Set-SnipeitLicense -id 1 -seats 2 -Session $script:lmSession -Confirm:$false } | Should -Throw '*retired*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'PATCH' }
            }
        }

        Context 'Set-SnipeitLicenseSeat pre-flight guards' {
            It 'Blocks checkout on disabled (expired, terminated, or retired) seat' {
                Mock Invoke-RestMethod {
                    param($Method)
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 9; disabled = $true; reassignable = $true; assigned_user = $null; assigned_asset = $null }
                    }
                    throw 'PATCH must not execute'
                }

                { Set-SnipeitLicenseSeat -id 2 -seat_id 9 -assigned_to 5 -Session $script:lmSession -Confirm:$false } | Should -Throw '*disabled*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'PATCH' }
            }

            It 'Blocks overwriting an occupied non-reassignable seat' {
                Mock Invoke-RestMethod {
                    param($Method)
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 9; disabled = $false; reassignable = $false; assigned_user = [pscustomobject]@{ id = 3 }; assigned_asset = $null }
                    }
                    throw 'PATCH must not execute'
                }

                { Set-SnipeitLicenseSeat -id 2 -seat_id 9 -assigned_to 8 -Session $script:lmSession -Confirm:$false } | Should -Throw '*not reassignable*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'PATCH' }
            }

            It 'Clears assigned_to explicitly when switching User to Asset on a reassignable seat' {
                Mock Invoke-RestMethod {
                    param($Uri, $Method, $Body)
                    $parsed = if ($Body) { [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json } else { $null }
                    $script:calls.Add([pscustomobject]@{ Uri = [string]$Uri; Method = [string]$Method; Body = $parsed })
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 9; disabled = $false; reassignable = $true; assigned_user = [pscustomobject]@{ id = 3 }; assigned_asset = $null }
                    }
                    return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 9 } }
                }

                Set-SnipeitLicenseSeat -id 2 -seat_id 9 -asset_id 44 -Session $script:lmSession -Confirm:$false | Out-Null
                $patch = @($script:calls | Where-Object Method -EQ 'PATCH')[0]
                $patch.Body.asset_id | Should -Be 44
                $patch.Body.PSObject.Properties.Name | Should -Contain 'assigned_to'
                ($null -eq $patch.Body.assigned_to) | Should -BeTrue
            }

            It 'Blocks direct Asset to User switch via PATCH and steers caller to Set-SnipeitLicenseOwner' {
                Mock Invoke-RestMethod {
                    param($Method)
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 9; disabled = $false; reassignable = $true; assigned_user = $null; assigned_asset = [pscustomobject]@{ id = 44 } }
                    }
                    throw 'PATCH must not execute'
                }

                { Set-SnipeitLicenseSeat -id 2 -seat_id 9 -assigned_to 5 -Session $script:lmSession -Confirm:$false } | Should -Throw '*Set-SnipeitLicenseOwner*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'PATCH' }
            }
        }

        Context 'Maintenance completion, deleted-asset, and warning guards' {
            It 'Deduplicates duplicate IDs and blocks future start_date or deleted parent asset in Complete-SnipeitAssetMaintenance' {
                $futureDate = ([datetime]::UtcNow.AddDays(5)).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
                Mock Invoke-RestMethod {
                    param($Uri, $Method)
                    $script:calls.Add([pscustomobject]@{ Uri = [string]$Uri; Method = [string]$Method })
                    if ($Method -eq 'GET' -and $Uri -like '*/maintenances/1') {
                        return [pscustomobject]@{ id = 1; start_date = [pscustomobject]@{ date = '2026-01-01' }; asset = [pscustomobject]@{ deleted_at = $null }; available_actions = [pscustomobject]@{ update = $true } }
                    }
                    if ($Method -eq 'GET' -and $Uri -like '*/maintenances/2') {
                        return [pscustomobject]@{ id = 2; start_date = [pscustomobject]@{ date = $futureDate }; asset = [pscustomobject]@{ deleted_at = $null }; available_actions = [pscustomobject]@{ update = $true } }
                    }
                    if ($Method -eq 'GET' -and $Uri -like '*/maintenances/3') {
                        return [pscustomobject]@{ id = 3; start_date = [pscustomobject]@{ date = '2026-01-01' }; asset = [pscustomobject]@{ deleted_at = [pscustomobject]@{ datetime = '2026-02-01' } }; available_actions = [pscustomobject]@{ update = $false } }
                    }
                    return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 1 } }
                }

                Complete-SnipeitAssetMaintenance -id @(1, 1) -Session $script:lmSession -Confirm:$false | Out-Null
                @($script:calls | Where-Object Method -EQ 'POST').Count | Should -Be 1

                { Complete-SnipeitAssetMaintenance -id 2 -Session $script:lmSession -Confirm:$false } | Should -Throw '*future start_date*'
                { Complete-SnipeitAssetMaintenance -id 3 -Session $script:lmSession -Confirm:$false } | Should -Throw '*soft-deleted asset*'
                @($script:calls | Where-Object Method -EQ 'POST').Count | Should -Be 1
            }

            It 'Blocks Set-SnipeitAssetMaintenance and New-SnipeitAssetMaintenanceNote on soft-deleted parent asset and warns on completed_by / null completed_at' {
                Mock Invoke-RestMethod {
                    param($Uri, $Method)
                    if ($Method -eq 'GET' -and $Uri -like '*/maintenances/9') {
                        return [pscustomobject]@{ id = 9; asset = [pscustomobject]@{ deleted_at = [pscustomobject]@{ datetime = '2026-02-01' } }; available_actions = [pscustomobject]@{ update = $false } }
                    }
                    if ($Method -eq 'GET' -and $Uri -like '*/maintenances/10') {
                        return [pscustomobject]@{ id = 10; asset = [pscustomobject]@{ deleted_at = $null }; available_actions = [pscustomobject]@{ update = $true } }
                    }
                    return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 10 } }
                }

                { Set-SnipeitAssetMaintenance -id 9 -title 'Edit' -Session $script:lmSession -Confirm:$false } | Should -Throw '*soft-deleted asset*'
                { New-SnipeitAssetMaintenanceNote -id 9 -note 'Update' -Session $script:lmSession -Confirm:$false } | Should -Throw '*soft-deleted asset*'

                $warnings = $null
                Set-SnipeitAssetMaintenance -id 10 -completed_by 3 -completed_at $null -Session $script:lmSession -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue | Out-Null
                @($warnings).Count | Should -Be 2
            }
        }
    }
}