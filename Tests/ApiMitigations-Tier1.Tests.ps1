BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Tier 1 zero-call API mitigations' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $script:t1Session = [SnipeitSession]::new('https://mitigations.invalid', $key)
            $script:t1Session.ThrottleLimit = 0
            Mock Invoke-RestMethod { throw 'Unexpected unmocked Invoke-RestMethod call' }
            Mock Invoke-WebRequest { throw 'Unexpected unmocked Invoke-WebRequest call' }
        }

        Context 'Component and consumable quantity bounds' {
            It 'Rejects zero and negative qty on New-SnipeitComponent and Set-SnipeitComponent before HTTP' -ForEach @(
                @{ Qty = 0 }
                @{ Qty = -5 }
            ) {
                Mock Invoke-SnipeitMethod { throw 'Should not invoke HTTP' }
                { New-SnipeitComponent -name 'RAM' -category_id 2 -qty $Qty -Session $script:t1Session -Confirm:$false } | Should -Throw
                { Set-SnipeitComponent -id 4 -qty $Qty -Session $script:t1Session -Confirm:$false } | Should -Throw
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
            }

            It 'Accepts qty 1 on New-SnipeitComponent and Set-SnipeitComponent' {
                Mock Invoke-SnipeitMethod { [pscustomobject]@{ id = 4; qty = 1 } }
                New-SnipeitComponent -name 'RAM' -category_id 2 -qty 1 -Session $script:t1Session -Confirm:$false | Out-Null
                Set-SnipeitComponent -id 4 -qty 1 -Session $script:t1Session -Confirm:$false | Out-Null
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly -ParameterFilter { $Method -ne 'GET' }
            }

            It 'Rejects qty above 99999 or below 0 on New-SnipeitConsumable and Set-SnipeitConsumable before HTTP' -ForEach @(
                @{ Qty = -1 }
                @{ Qty = 100000 }
            ) {
                Mock Invoke-SnipeitMethod { throw 'Should not invoke HTTP' }
                { New-SnipeitConsumable -name 'Ink' -category_id 2 -qty $Qty -Session $script:t1Session -Confirm:$false } | Should -Throw
                { Set-SnipeitConsumable -id 4 -qty $Qty -Session $script:t1Session -Confirm:$false } | Should -Throw
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
            }

            It 'Accepts boundary qty 0 and 99999 on New-SnipeitConsumable and Set-SnipeitConsumable' {
                Mock Invoke-SnipeitMethod { [pscustomobject]@{ id = 4 } }
                New-SnipeitConsumable -name 'Ink' -category_id 2 -qty 0 -Session $script:t1Session -Confirm:$false | Out-Null
                New-SnipeitConsumable -name 'Ink' -category_id 2 -qty 99999 -Session $script:t1Session -Confirm:$false | Out-Null
                Set-SnipeitConsumable -id 4 -qty 0 -Session $script:t1Session -Confirm:$false | Out-Null
                Set-SnipeitConsumable -id 4 -qty 99999 -Session $script:t1Session -Confirm:$false | Out-Null
                Should -Invoke Invoke-SnipeitMethod -Times 4 -Exactly -ParameterFilter { $Method -ne 'GET' }
            }
        }

        Context 'Non-whitespace PAT name and quantity adjustment note' {
            It 'Rejects empty or whitespace-only name on New-SnipeitPersonalAccessToken before HTTP' -ForEach @(
                @{ Name = '' }
                @{ Name = '   ' }
                @{ Name = "`t`r`n" }
            ) {
                Mock Invoke-SnipeitMethod { throw 'Should not invoke HTTP' }
                { New-SnipeitPersonalAccessToken -name $Name -Session $script:t1Session -Confirm:$false } | Should -Throw
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
            }

            It 'Rejects whitespace-only note on Invoke-SnipeitQuantityAdjustment before HTTP' -ForEach @(
                @{ Note = '   ' }
                @{ Note = "`t`n" }
            ) {
                Mock Invoke-SnipeitMethod { throw 'Should not invoke HTTP' }
                { Invoke-SnipeitQuantityAdjustment -EntityType Component -resource_id 5 -amount 1 -note $Note -Session $script:t1Session -Confirm:$false } | Should -Throw
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
            }
        }

        Context 'Maintenance date ordering and server quirk warnings' {
            It 'Rejects completed_at earlier than start_date on New-SnipeitAssetMaintenance and Set-SnipeitAssetMaintenance' {
                Mock Invoke-SnipeitMethod { throw 'Should not invoke HTTP' }
                Mock Resolve-SnipeitMaintenanceTypeId { 9 }
                {
                    New-SnipeitAssetMaintenance -asset_id 1 -asset_maintenance_type '9' -title 'Repair' `
                        -start_date ([datetime]'2026-05-10') -completed_at ([datetime]'2026-05-09 23:59:59') `
                        -Session $script:t1Session -Confirm:$false
                } | Should -Throw '*completed_at*start_date*'
                {
                    Set-SnipeitAssetMaintenance -id 7 -start_date ([datetime]'2026-05-10') `
                        -completed_at ([datetime]'2026-05-09 12:00:00') `
                        -Session $script:t1Session -Confirm:$false
                } | Should -Throw '*completed_at*start_date*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
            }

            It 'Allows same-day completed_at on New-SnipeitAssetMaintenance and warns about skipped completion event' {
                Mock Invoke-SnipeitMethod { [pscustomobject]@{ id = 12 } }
                Mock Resolve-SnipeitMaintenanceTypeId { 9 }
                $warnings = @()
                New-SnipeitAssetMaintenance -asset_id 1 -asset_maintenance_type '9' -title 'Repair' `
                    -start_date ([datetime]'2026-05-10') -completed_at ([datetime]'2026-05-10 08:00:00') `
                    -Session $script:t1Session -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue | Out-Null
                $warnings.Count | Should -Be 1
                [string]$warnings[0] | Should -Match 'Complete-SnipeitAssetMaintenance'
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly
            }

            It 'Warns on Set-SnipeitAssetMaintenance when completed_by is set or completed_at is cleared to null' {
                Mock Invoke-SnipeitMethod { [pscustomobject]@{ id = 12 } }
                $warnings = @()
                Set-SnipeitAssetMaintenance -id 12 -completed_by 3 -completed_at $null `
                    -Session $script:t1Session -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue | Out-Null
                $warnings.Count | Should -Be 2
                ($warnings -join ' ') | Should -Match 'completed_by'
                ($warnings -join ' ') | Should -Match 'completed_at'
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -ne 'GET' }
            }
        }

        Context 'Direct asset self-checkout rejection' {
            It 'Rejects self-checkout on Set-SnipeitAssetOwner before HTTP' {
                Mock Invoke-SnipeitMethod { throw 'Should not invoke HTTP' }
                { Set-SnipeitAssetOwner -id 42 -assigned_id 42 -checkout_to_type asset -Session $script:t1Session -Confirm:$false } | Should -Throw '*itself*'
                { Set-SnipeitAssetOwner -id 10, 42 -assigned_id 42 -checkout_to_type asset -Session $script:t1Session -Confirm:$false } | Should -Throw '*itself*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
            }

            It 'Allows matching numeric ID when checkout_to_type is user or location' {
                Mock Invoke-SnipeitMethod { [pscustomobject]@{ status = 'success' } }
                Set-SnipeitAssetOwner -id 42 -assigned_id 42 -checkout_to_type user -Session $script:t1Session -Confirm:$false | Out-Null
                Set-SnipeitAssetOwner -id 42 -assigned_id 42 -checkout_to_type location -Session $script:t1Session -Confirm:$false | Out-Null
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly
            }

            It 'Rejects self-checkout on Set-SnipeitAssetCheckoutBulk before HTTP' {
                Mock Invoke-SnipeitMethod { throw 'Should not invoke HTTP' }
                { Set-SnipeitAssetCheckoutBulk -id @(10, 42, 99) -assigned_id 42 -checkout_to_type asset -Session $script:t1Session -Confirm:$false } | Should -Throw '*itself*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
            }

            It 'Rejects self-assignment on Set-SnipeitAsset for single, bulk, and customfields override before HTTP' {
                Mock Invoke-SnipeitMethod { [pscustomobject]@{ status = 'success' } }
                { Set-SnipeitAsset -id 42 -assigned_asset 42 -Session $script:t1Session -Confirm:$false } | Should -Throw '*itself*'
                { Set-SnipeitAsset -id 10, 42 -assigned_asset 42 -Session $script:t1Session -Confirm:$false } | Should -Throw '*itself*'
                { Set-SnipeitAsset -id 42 -assigned_asset 7 -customfields @{ assigned_asset = 42 } -Session $script:t1Session -Confirm:$false } | Should -Throw '*itself*'
                { Set-SnipeitAsset -id 42 -customfields @{ assigned_asset = '42' } -Session $script:t1Session -Confirm:$false } | Should -Throw '*itself*'
                { Set-SnipeitAsset -id 42 -customfields @{ assigned_asset = [decimal]42.0 } -Session $script:t1Session -Confirm:$false } | Should -Throw '*itself*'
                { Set-SnipeitAsset -id 42 -customfields @{ assigned_asset = '42.0' } -Session $script:t1Session -Confirm:$false } | Should -Throw '*itself*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
                Set-SnipeitAsset -id 42 -customfields @{ assigned_asset = [decimal]42.5 } -Session $script:t1Session -Confirm:$false | Out-Null
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly
            }
        }

        Context 'Upload exists_on_disk verification and audits upload warning' {
            It 'Warns when New-SnipeitFile response reports exists_on_disk false for non-audits entity' {
                $dummyFile = Join-Path $TestDrive 'missing-disk.pdf'
                [System.IO.File]::WriteAllText($dummyFile, 'PDF')
                Mock Send-SnipeitMultipart {
                    [pscustomobject]@{
                        status   = 'success'
                        messages = 'Uploaded'
                        payload  = [pscustomobject]@{
                            total = 1
                            rows  = @(
                                [pscustomobject]@{ id = 88; filename = 'hardware-10-missing.pdf'; exists_on_disk = $false }
                            )
                        }
                    }
                }
                $warnings = @()
                $res = New-SnipeitFile -EntityType hardware -id 10 -File $dummyFile -Session $script:t1Session -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue
                $res.payload.rows[0].id | Should -Be 88
                $warnings.Count | Should -Be 1
                [string]$warnings[0] | Should -Match 'exists_on_disk = false'
                [string]$warnings[0] | Should -Match 'hardware-10-missing\.pdf'
            }

            It 'Warns on audits upload deletion caveat and skips exists_on_disk false positive' {
                $dummyFile = Join-Path $TestDrive 'audit-photo.jpg'
                [System.IO.File]::WriteAllText($dummyFile, 'JPG')
                Mock Send-SnipeitMultipart {
                    [pscustomobject]@{
                        status  = 'success'
                        payload = [pscustomobject]@{
                            total = 1
                            rows  = @(
                                [pscustomobject]@{ id = 91; filename = 'audits-10-photo.jpg'; exists_on_disk = $false }
                            )
                        }
                    }
                }
                $warnings = @()
                $null = New-SnipeitFile -EntityType audits -id 10 -File $dummyFile -Session $script:t1Session -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue
                $warnings.Count | Should -Be 1
                [string]$warnings[0] | Should -Match 'audits'
                [string]$warnings[0] | Should -Not -Match 'exists_on_disk'
            }

            It 'Warns when New-SnipeitAssetFile or New-SnipeitModelFile reports exists_on_disk false' {
                $dummyFile = Join-Path $TestDrive 'legacy-upload.pdf'
                [System.IO.File]::WriteAllText($dummyFile, 'PDF')
                Mock Invoke-SnipeitMethod {
                    [pscustomobject]@{
                        total = 1
                        rows  = @(
                            [pscustomobject]@{ id = 55; filename = 'uploaded-55.pdf'; exists_on_disk = $false }
                        )
                    }
                }
                $assetWarnings = @()
                $null = New-SnipeitAssetFile -id 10 -file $dummyFile -Session $script:t1Session -Confirm:$false -WarningVariable assetWarnings -WarningAction SilentlyContinue
                $assetWarnings.Count | Should -Be 1
                [string]$assetWarnings[0] | Should -Match 'exists_on_disk = false'

                $modelWarnings = @()
                $null = New-SnipeitModelFile -id 20 -file $dummyFile -Session $script:t1Session -Confirm:$false -WarningVariable modelWarnings -WarningAction SilentlyContinue
                $modelWarnings.Count | Should -Be 1
                [string]$modelWarnings[0] | Should -Match 'exists_on_disk = false'
            }
        }

        Context 'Pipeline assigned_to_self rejection on New-SnipeitAccountRequest' {
            It 'Rejects pipeline asset objects with assigned_to_self true before HTTP' {
                Mock Invoke-SnipeitMethod { throw 'Should not invoke HTTP' }
                $selfAsset = [pscustomobject]@{ id = 77; assigned_to_self = $true }
                { $selfAsset | New-SnipeitAccountRequest -Session $script:t1Session -Confirm:$false } | Should -Throw '*already assigned*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
            }

            It 'Allows pipeline asset objects with assigned_to_self false' {
                Mock Invoke-SnipeitMethod { [pscustomobject]@{ status = 'success' } }
                $otherAsset = [pscustomobject]@{ id = 78; assigned_to_self = $false }
                $otherAsset | New-SnipeitAccountRequest -Session $script:t1Session -Confirm:$false | Out-Null
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly
            }
        }

        Context 'Positive ID validation tightening' {
            It 'Rejects non-positive status_id and location_id on Reset-SnipeitAssetOwner before HTTP' {
                Mock Invoke-SnipeitMethod { throw 'Should not invoke HTTP' }
                { Reset-SnipeitAssetOwner -id 5 -status_id 0 -Session $script:t1Session -Confirm:$false } | Should -Throw
                { Reset-SnipeitAssetOwner -id 5 -location_id -2 -Session $script:t1Session -Confirm:$false } | Should -Throw
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
            }

            It 'Rejects non-positive id on Remove-SnipeitUser before HTTP' {
                Mock Invoke-SnipeitMethod { throw 'Should not invoke HTTP' }
                { Remove-SnipeitUser -id 0 -Session $script:t1Session -Confirm:$false } | Should -Throw
                { Remove-SnipeitUser -id -1 -Session $script:t1Session -Confirm:$false } | Should -Throw
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
            }

            It 'Rejects non-positive group IDs on Set-SnipeitUser while allowing empty array' {
                Mock Invoke-SnipeitMethod { [pscustomobject]@{ id = 9 } }
                { Set-SnipeitUser -id 9 -groups @(1, 0) -Session $script:t1Session -Confirm:$false } | Should -Throw '*positive*'
                { Set-SnipeitUser -id 9 -groups @(-3) -Session $script:t1Session -Confirm:$false } | Should -Throw '*positive*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly

                Set-SnipeitUser -id 9 -groups @() -Session $script:t1Session -Confirm:$false | Out-Null
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly
            }
        }
    }
}
