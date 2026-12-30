BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Snipe-IT API remaining mitigation guards, workarounds, and help' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $script:remSession = [SnipeitSession]::new('https://remaining.invalid', $key)
            $script:remSession.ThrottleLimit = 0
            $script:prevSkip = $env:SNIPEITPS_SKIP_PREFLIGHT
            $env:SNIPEITPS_SKIP_PREFLIGHT = $null
            Mock Invoke-RestMethod { throw "Unexpected Invoke-RestMethod call: $Method $Uri" }
            Mock Invoke-WebRequest { throw "Unexpected Invoke-WebRequest call: $Method $Uri" }
        }

        AfterEach {
            $env:SNIPEITPS_SKIP_PREFLIGHT = $script:prevSkip
        }

        Context '1. Assigned-asset status transition guards (Set-SnipeitAsset and Update-SnipeitAssetBulk)' {
            It 'blocks archived or undeployable status on checked-out assets in single, bulk, and customfields override' {
                Mock Invoke-SnipeitMethod {
                    param($Route, $PathParameter, $Method)
                    if ($Method -eq 'GET' -and $Route -like '*/statuslabels/{id}') {
                        return [pscustomobject]@{ id = $PathParameter.id; type = 'archived' }
                    }
                    if ($Method -eq 'GET' -and $Route -like '*/hardware/{id}') {
                        return [pscustomobject]@{ id = $PathParameter.id; assigned_to = [pscustomobject]@{ id = 9; type = 'user' } }
                    }
                    throw 'Mutation must not execute for checked-out asset'
                }

                { Set-SnipeitAsset -id 10 -status_id 4 -Session $script:remSession -Confirm:$false } | Should -Throw '*checked out*'
                { Set-SnipeitAsset -id 10, 11 -customfields @{ status_id = '4' } -Session $script:remSession -Confirm:$false } | Should -Throw '*checked out*'
                { Update-SnipeitAssetBulk -id 10, 11 -status_id 4 -Session $script:remSession -Confirm:$false } | Should -Throw '*checked out*'
                { Update-SnipeitAssetBulk -id 10 -customfields @{ status_id = 4 } -Session $script:remSession -Confirm:$false } | Should -Throw '*checked out*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly -ParameterFilter { $Method -in @('Patch', 'PATCH', 'Put', 'PUT') }
            }

            It 'fails closed on null status or asset pre-flight lookups and allows bypass via SNIPEITPS_SKIP_PREFLIGHT' {
                Mock Invoke-SnipeitMethod {
                    param($Route, $Method)
                    if ($Method -eq 'GET' -and $Route -like '*/statuslabels/{id}') { return $null }
                    [pscustomobject]@{ status = 'success' }
                }
                { Set-SnipeitAsset -id 10 -status_id 4 -Session $script:remSession -Confirm:$false } | Should -Throw '*Could not read status label 4*'

                Mock Invoke-SnipeitMethod {
                    param($Route, $Method)
                    if ($Method -eq 'GET' -and $Route -like '*/statuslabels/{id}') { return [pscustomobject]@{ id = 4; type = 'undeployable' } }
                    if ($Method -eq 'GET' -and $Route -like '*/hardware/{id}') { return $null }
                    [pscustomobject]@{ status = 'success' }
                }
                { Update-SnipeitAssetBulk -id 10 -status_id 4 -Session $script:remSession -Confirm:$false } | Should -Throw '*Could not read asset 10*'

                $env:SNIPEITPS_SKIP_PREFLIGHT = '1'
                $null = Set-SnipeitAsset -id 10 -status_id 4 -Session $script:remSession -Confirm:$false
                $null = Update-SnipeitAssetBulk -id 10 -status_id 4 -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly -ParameterFilter { $Method -in @('Patch', 'PATCH') }
            }

            It 'allows deployable status or unassigned assets and makes zero calls on WhatIf' {
                $script:statusGetCalls = 0
                $script:statusMutationCalls = 0
                Mock Invoke-SnipeitMethod {
                    param($Route, $PathParameter, $Method)
                    if ($Method -eq 'GET') {
                        $script:statusGetCalls++
                        if ($Route -like '*/statuslabels/{id}') {
                            if ($PathParameter.id -eq 2) { return [pscustomobject]@{ id = 2; type = 'deployable' } }
                            return [pscustomobject]@{ id = 4; type = 'archived' }
                        }
                        if ($Route -like '*/hardware/{id}') {
                            return [pscustomobject]@{ id = $PathParameter.id; assigned_to = $null }
                        }
                    }
                    $script:statusMutationCalls++
                    return [pscustomobject]@{ status = 'success' }
                }

                $null = Set-SnipeitAsset -id 10 -status_id 2 -Session $script:remSession -Confirm:$false
                $null = Update-SnipeitAssetBulk -id 10 -status_id 4 -Session $script:remSession -Confirm:$false
                $script:statusGetCalls | Should -Be 3
                $script:statusMutationCalls | Should -Be 2

                $preWhatIfGets = $script:statusGetCalls
                $preWhatIfMutations = $script:statusMutationCalls
                $null = Set-SnipeitAsset -id 10 -status_id 4 -Session $script:remSession -WhatIf
                $null = Update-SnipeitAssetBulk -id 10 -status_id 4 -Session $script:remSession -WhatIf
                $script:statusGetCalls | Should -Be $preWhatIfGets
                $script:statusMutationCalls | Should -Be $preWhatIfMutations
            }
        }

        Context '2. Set-SnipeitStatus checked-out asset guard' {
            It 'blocks changing type to archived or undeployable when assets are checked out' {
                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 3; type = 'deployable'; color = '#fff'; show_in_nav = $false; default_label = $false }
                    }
                    throw 'PATCH must not run when checked-out assets use this status'
                }
                Mock Get-SnipeitStatusAsset {
                    return @([pscustomobject]@{ id = 100; assigned_to = [pscustomobject]@{ id = 5; type = 'user' } })
                }

                { Set-SnipeitStatus -id 3 -type archived -Session $script:remSession -Confirm:$false } | Should -Throw '*checked-out assets*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'Patch' }
            }

            It 'allows change when all assets are unassigned or SNIPEITPS_SKIP_PREFLIGHT is 1 and skips on WhatIf' {
                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 3; type = 'deployable'; color = '#fff'; show_in_nav = $false; default_label = $false }
                    }
                    return [pscustomobject]@{ id = 3; type = 'undeployable' }
                }
                Mock Get-SnipeitStatusAsset {
                    return @([pscustomobject]@{ id = 100; assigned_to = $null })
                }

                $null = Set-SnipeitStatus -id 3 -type undeployable -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Patch' }

                $env:SNIPEITPS_SKIP_PREFLIGHT = '1'
                $null = Set-SnipeitStatus -id 3 -type archived -Session $script:remSession -Confirm:$false
                Should -Invoke Get-SnipeitStatusAsset -Times 1 -Exactly

                $env:SNIPEITPS_SKIP_PREFLIGHT = $null
                $null = Set-SnipeitStatus -id 3 -type archived -Session $script:remSession -WhatIf
                Should -Invoke Get-SnipeitStatusAsset -Times 1 -Exactly
            }
        }

        Context '3. Maintenance date ordering and creation completion warning' {
            It 'rejects completed_at earlier than start_date before HTTP on New and Set' {
                { New-SnipeitAssetMaintenance -asset_id 5 -supplier_id 1 -asset_maintenance_type 'Repair' -title 'Fix' -start_date ([datetime]'2026-05-10') -completed_at ([datetime]'2026-05-09') -Session $script:remSession -Confirm:$false } | Should -Throw '*completed_at cannot be earlier than start_date*'
                { Set-SnipeitAssetMaintenance -id 7 -start_date ([datetime]'2026-05-10') -completed_at ([datetime]'2026-05-09') -Session $script:remSession -Confirm:$false } | Should -Throw '*completed_at cannot be earlier than start_date*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            }

            It 'allows same-day completed_at on New-SnipeitAssetMaintenance and warns about skipped completion event' {
                Mock Resolve-SnipeitMaintenanceTypeId { return 2 }
                Mock Invoke-SnipeitMethod { return [pscustomobject]@{ id = 12 } }

                $warnings = $null
                $null = New-SnipeitAssetMaintenance -asset_id 5 -supplier_id 1 -asset_maintenance_type 'Repair' -title 'Fix' -start_date ([datetime]'2026-05-10') -completed_at ([datetime]'2026-05-10') -Session $script:remSession -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue
                ($warnings -join ' ') | Should -Match 'MaintenanceComplete'
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Post' }

                $whatIfWarnings = $null
                $null = New-SnipeitAssetMaintenance -asset_id 5 -supplier_id 1 -asset_maintenance_type 'Repair' -title 'Fix' -start_date ([datetime]'2026-05-10') -completed_at ([datetime]'2026-05-10') -Session $script:remSession -WhatIf -WarningVariable whatIfWarnings -WarningAction SilentlyContinue
                $whatIfWarnings.Count | Should -Be 0
            }
        }

        Context '4. Archived inventory checkout guards' {
            It 'blocks archived items and fails closed on null GET for Accessory, Component, and Consumable checkouts' {
                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 1; archived = $true } }
                    throw 'POST must not run on archived item'
                }

                { Set-SnipeitAccessoryOwner -id 1 -assigned_to 5 -checkout_to_type user -Session $script:remSession -Confirm:$false } | Should -Throw '*archived*'
                { Set-SnipeitComponentOwner -id 1 -assigned_to 5 -assigned_qty 1 -Session $script:remSession -Confirm:$false } | Should -Throw '*archived*'
                { Set-SnipeitConsumableOwner -id 1 -assigned_to 5 -Session $script:remSession -Confirm:$false } | Should -Throw '*archived*'

                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return $null }
                    throw 'POST must not run on null lookup'
                }

                { Set-SnipeitAccessoryOwner -id 1 -assigned_to 5 -checkout_to_type user -Session $script:remSession -Confirm:$false } | Should -Throw '*Could not read accessory 1*'
                { Set-SnipeitComponentOwner -id 1 -assigned_to 5 -assigned_qty 1 -Session $script:remSession -Confirm:$false } | Should -Throw '*Could not read component 1*'
                { Set-SnipeitConsumableOwner -id 1 -assigned_to 5 -Session $script:remSession -Confirm:$false } | Should -Throw '*Could not read consumable 1*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' }
            }

            It 'allows unarchived items, bypasses with SNIPEITPS_SKIP_PREFLIGHT, and skips on WhatIf' {
                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 1; archived = $false } }
                    return [pscustomobject]@{ status = 'success' }
                }

                $null = Set-SnipeitAccessoryOwner -id 1 -assigned_to 5 -checkout_to_type user -Session $script:remSession -Confirm:$false
                $null = Set-SnipeitComponentOwner -id 1 -assigned_to 5 -assigned_qty 1 -Session $script:remSession -Confirm:$false
                $null = Set-SnipeitConsumableOwner -id 1 -assigned_to 5 -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 3 -Exactly -ParameterFilter { $Method -eq 'POST' }

                $env:SNIPEITPS_SKIP_PREFLIGHT = '1'
                $null = Set-SnipeitAccessoryOwner -id 1 -assigned_to 5 -checkout_to_type user -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 3 -Exactly -ParameterFilter { $Method -eq 'GET' }

                $env:SNIPEITPS_SKIP_PREFLIGHT = $null
                $null = Set-SnipeitAccessoryOwner -id 1 -assigned_to 5 -checkout_to_type user -Session $script:remSession -WhatIf
                $null = Set-SnipeitComponentOwner -id 1 -assigned_to 5 -assigned_qty 1 -Session $script:remSession -WhatIf
                $null = Set-SnipeitConsumableOwner -id 1 -assigned_to 5 -Session $script:remSession -WhatIf
                Should -Invoke Invoke-SnipeitMethod -Times 3 -Exactly -ParameterFilter { $Method -eq 'GET' }
            }
        }

        Context '5. Custom field auto_add_to_fieldsets warnings' {
            It 'warns on New-SnipeitCustomField and Set-SnipeitCustomField when auto_add_to_fieldsets is true' {
                Mock Invoke-SnipeitMethod { return [pscustomobject]@{ id = 1 } }

                $w1 = $null
                $null = New-SnipeitCustomField -name 'Tag' -element 'text' -format 'ANY' -auto_add_to_fieldsets $true -Session $script:remSession -Confirm:$false -WarningVariable w1 -WarningAction SilentlyContinue
                ($w1 -join ' ') | Should -Match 'auto_add_to_fieldsets'

                $w2 = $null
                $null = Set-SnipeitCustomField -id 1 -auto_add_to_fieldsets $true -Session $script:remSession -Confirm:$false -WarningVariable w2 -WarningAction SilentlyContinue
                ($w2 -join ' ') | Should -Match 'auto_add_to_fieldsets'

                $w3 = $null
                $null = New-SnipeitCustomField -name 'Tag' -element 'text' -format 'ANY' -auto_add_to_fieldsets $true -Session $script:remSession -WhatIf -WarningVariable w3 -WarningAction SilentlyContinue
                $w3.Count | Should -Be 0
            }
        }

        Context '6. Remove-SnipeitModelFile, Remove-SnipeitPersonalAccessToken, and Remove-SnipeitUser guards' {
            It 'blocks inactive model file delete and allows active attachment or skip' {
                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return @([pscustomobject]@{ id = 20 }) }
                    return [pscustomobject]@{ status = 'success' }
                }

                { Remove-SnipeitModelFile -id 2 -file_id 99 -Session $script:remSession -Confirm:$false } | Should -Throw '*not an active attachment*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'Delete' }

                $null = Remove-SnipeitModelFile -id 2 -file_id 20 -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Delete' }

                $env:SNIPEITPS_SKIP_PREFLIGHT = '1'
                $null = Remove-SnipeitModelFile -id 2 -file_id 99 -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly -ParameterFilter { $Method -eq 'Delete' }
            }

            It 'blocks non-PAT token revocation in Remove-SnipeitPersonalAccessToken and allows active PAT or skip' {
                Mock Get-SnipeitPersonalAccessToken { return @([pscustomobject]@{ id = 'pat-valid-1' }) }
                Mock Invoke-SnipeitMethod { return $null }

                { Remove-SnipeitPersonalAccessToken -tokenId 'oauth-session-99' -Session $script:remSession -Confirm:$false } | Should -Throw '*not found among active personal access tokens*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly

                Remove-SnipeitPersonalAccessToken -tokenId 'pat-valid-1' -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly

                $env:SNIPEITPS_SKIP_PREFLIGHT = '1'
                Remove-SnipeitPersonalAccessToken -tokenId 'oauth-session-99' -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly
            }

            It 'rejects non-positive IDs and blocks deleting users with assigned consumables or null lookup' {
                { Remove-SnipeitUser -id 0 -Session $script:remSession -Confirm:$false } | Should -Throw

                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 8; consumables_count = 3 } }
                    throw 'DELETE must not run'
                }
                { Remove-SnipeitUser -id 8 -Session $script:remSession -Confirm:$false } | Should -Throw '*assigned consumable*'

                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 8 } }
                    throw 'DELETE must not run when consumables_count is missing'
                }
                { Remove-SnipeitUser -id 8 -Session $script:remSession -Confirm:$false } | Should -Throw '*readable consumables_count*'

                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return $null }
                    return [pscustomobject]@{ status = 'success' }
                }
                { Remove-SnipeitUser -id 8 -Session $script:remSession -Confirm:$false } | Should -Throw '*Could not read user 8*'

                $env:SNIPEITPS_SKIP_PREFLIGHT = '1'
                $null = Remove-SnipeitUser -id 8 -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Delete' }
            }
        }

        Context '7. Kit item guards and HTTP 404 soft-deleted guidance' {
            It 'blocks Set-SnipeitKitItem when child_id is not attached and allows when attached or skipped' {
                Mock Get-SnipeitKitItem { return @([pscustomobject]@{ id = 12 }) }
                Mock Invoke-SnipeitMethod { return [pscustomobject]@{ status = 'success' } }

                { Set-SnipeitKitItem -kit_id 5 -ItemType Model -child_id 99 -quantity 2 -Session $script:remSession -Confirm:$false } | Should -Throw '*not currently attached*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly

                $null = Set-SnipeitKitItem -kit_id 5 -ItemType Model -child_id 12 -quantity 2 -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly

                $env:SNIPEITPS_SKIP_PREFLIGHT = '1'
                $null = Set-SnipeitKitItem -kit_id 5 -ItemType Model -child_id 99 -quantity 2 -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly
            }

            It 'emits soft-deleted 404 guidance for Model and License in Remove-SnipeitKitItem without warning on 403' {
                Mock Invoke-SnipeitMethod {
                    $err = [System.Management.Automation.ErrorRecord]::new(
                        [System.InvalidOperationException]::new('HTTP 404 Not Found'),
                        'SnipeitNotFound',
                        [System.Management.Automation.ErrorCategory]::ObjectNotFound,
                        @{ StatusCode = 404 }
                    )
                    throw $err
                }

                $wModel = $null
                $caughtModel = $null
                try {
                    Remove-SnipeitKitItem -kit_id 5 -ItemType Model -child_id 12 -Session $script:remSession -Confirm:$false -WarningVariable wModel -WarningAction SilentlyContinue
                }
                catch {
                    $caughtModel = $_
                }
                $caughtModel | Should -Not -BeNullOrEmpty
                $caughtModel.Exception.Message | Should -Match '404'
                ($wModel -join ' ') | Should -Match 'restore it temporarily'

                $wLic = $null
                $caughtLic = $null
                try {
                    Remove-SnipeitKitItem -kit_id 5 -ItemType License -child_id 12 -Session $script:remSession -Confirm:$false -WarningVariable wLic -WarningAction SilentlyContinue
                }
                catch {
                    $caughtLic = $_
                }
                $caughtLic | Should -Not -BeNullOrEmpty
                $caughtLic.Exception.Message | Should -Match '404'
                ($wLic -join ' ') | Should -Match 'no REST restore route'

                Mock Invoke-SnipeitMethod {
                    $err = [System.Management.Automation.ErrorRecord]::new(
                        [System.InvalidOperationException]::new('HTTP 403 Forbidden'),
                        'SnipeitAuthError',
                        [System.Management.Automation.ErrorCategory]::PermissionDenied,
                        @{ StatusCode = 403 }
                    )
                    throw $err
                }
                $w403 = $null
                $caught403 = $null
                try {
                    Remove-SnipeitKitItem -kit_id 5 -ItemType Model -child_id 12 -Session $script:remSession -Confirm:$false -WarningVariable w403 -WarningAction SilentlyContinue
                }
                catch {
                    $caught403 = $_
                }
                $caught403 | Should -Not -BeNullOrEmpty
                $caught403.Exception.Message | Should -Match '403'
                $w403.Count | Should -Be 0
            }
        }

        Context '8. Set-SnipeitLocation clearing company_id on populated locations' {
            It 'blocks clearing company_id on populated locations and fails closed on null GET' {
                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 18; company = [pscustomobject]@{ id = 2 }; assets_count = 3; children = @() }
                    }
                    throw 'PATCH must not execute'
                }
                { Set-SnipeitLocation -id 18 -company_id $null -Session $script:remSession -Confirm:$false } | Should -Throw '*assets_count=3*'

                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 18; company = [pscustomobject]@{ id = 2 }; children = @([pscustomobject]@{ id = 19 }) }
                    }
                    throw 'PATCH must not execute'
                }
                { Set-SnipeitLocation -id 18 -company_id $null -Session $script:remSession -Confirm:$false } | Should -Throw '*children=1*'

                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return $null }
                    throw 'PATCH must not execute'
                }
                { Set-SnipeitLocation -id 18 -company_id $null -Session $script:remSession -Confirm:$false } | Should -Throw '*Could not read location 18*'
            }

            It 'allows clearing company_id when unpopulated, already null, or SNIPEITPS_SKIP_PREFLIGHT is 1' {
                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 18; company = [pscustomobject]@{ id = 2 }; assets_count = 0; children = @() }
                    }
                    return [pscustomobject]@{ id = 18 }
                }
                $null = Set-SnipeitLocation -id 18 -company_id $null -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Patch' }

                $env:SNIPEITPS_SKIP_PREFLIGHT = '1'
                $null = Set-SnipeitLocation -id 18 -company_id $null -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'GET' }
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly -ParameterFilter { $Method -eq 'Patch' }
            }
        }

        Context '9. Get-SnipeitCheckoutRequest HTTP 500 fallback for requestable.remaining' {
            It 'falls back to requested_at on HTTP 500 and sorts asc and desc with null requestables last' {
                $script:fallbackFetchLimit = $null
                Mock Invoke-SnipeitMethod {
                    param($GetParameters)
                    if ($GetParameters.sort -eq 'requestable.remaining') {
                        $err = [System.Management.Automation.ErrorRecord]::new(
                            [System.InvalidOperationException]::new('HTTP 500 Internal Server Error'),
                            'SnipeitServerError',
                            [System.Management.Automation.ErrorCategory]::InvalidOperation,
                            @{ StatusCode = 500 }
                        )
                        throw $err
                    }
                    $script:fallbackFetchLimit = $GetParameters.limit
                    return @(
                        [pscustomobject]@{ request_id = 1; requestable = [pscustomobject]@{ remaining = 10 } },
                        [pscustomobject]@{ request_id = 2; requestable = $null },
                        [pscustomobject]@{ request_id = 3; requestable = [pscustomobject]@{ remaining = 2 } }
                    )
                }

                $wAsc = $null
                $asc = @(Get-SnipeitCheckoutRequest -sort 'requestable.remaining' -order asc -Session $script:remSession -WarningVariable wAsc -WarningAction SilentlyContinue)
                $asc.request_id | Should -Be @(3, 1, 2)
                ($wAsc -join ' ') | Should -Match 'HTTP 500'

                $desc = @(Get-SnipeitCheckoutRequest -sort 'requestable.remaining' -order desc -offset 1 -limit 2 -Session $script:remSession -WarningAction SilentlyContinue)
                $desc.request_id | Should -Be @(3, 2)
                $script:fallbackFetchLimit | Should -Be 500
            }

            It 'does not fall back on non-500 errors or PreserveResponse and streams successful -all calls' {
                Mock Invoke-SnipeitMethod {
                    $err = [System.Management.Automation.ErrorRecord]::new(
                        [System.InvalidOperationException]::new('HTTP 403 Forbidden'),
                        'SnipeitAuthError',
                        [System.Management.Automation.ErrorCategory]::PermissionDenied,
                        @{ StatusCode = 403 }
                    )
                    throw $err
                }
                { Get-SnipeitCheckoutRequest -sort 'requestable.remaining' -Session $script:remSession } | Should -Throw '*403*'
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly

                $script:emitted = 0
                Mock Invoke-SnipeitMethod {
                    foreach ($item in 1..3) {
                        $script:emitted++
                        [pscustomobject]@{ request_id = $item; requestable = [pscustomobject]@{ remaining = $item } }
                    }
                }
                $first = Get-SnipeitCheckoutRequest -sort 'requestable.remaining' -all -Session $script:remSession | Select-Object -First 1
                $first.request_id | Should -Be 1
                $script:emitted | Should -Be 1
            }
        }

        Context '10. New-SnipeitAccountRequest pipeline assigned_to_self and inactive license guard' {
            It 'rejects pipeline assigned_to_self true before HTTP and skips account/assets GET when false' {
                Mock Invoke-SnipeitMethod { return [pscustomobject]@{ status = 'success' } }

                { [pscustomobject]@{ id = 10; assigned_to_self = $true } | New-SnipeitAccountRequest -Session $script:remSession -Confirm:$false } | Should -Throw '*already assigned*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly

                $null = [pscustomobject]@{ id = 11; assigned_to_self = $false } | New-SnipeitAccountRequest -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'GET' }
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Post' }
            }

            It 'rethrows HTTP 500 errors whose body contains not found instead of skipping account/assets preflight' {
                Mock Invoke-SnipeitMethod {
                    param($Route, $Method)
                    if ($Method -eq 'GET' -and $Route -like '*/account/assets') {
                        throw 'HTTP 500 Internal Server Error: Class AccountAssetTransformer not found'
                    }
                    throw 'POST must not execute after HTTP 500 pre-flight error'
                }

                { New-SnipeitAccountRequest -asset_id 12 -Session $script:remSession -Confirm:$false } | Should -Throw '*HTTP 500*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'Post' }
            }

            It 'blocks inactive license requests and skips cleanly on HTTP 403 for non-admin users' {
                Mock Invoke-SnipeitMethod {
                    param($Route, $Method)
                    if ($Method -eq 'GET' -and $Route -like '*/licenses/{id}') {
                        return [pscustomobject]@{ id = 50; disabled = $true }
                    }
                    throw 'POST must not execute for disabled license'
                }
                { New-SnipeitAccountRequest -license_id 50 -Session $script:remSession -Confirm:$false } | Should -Throw '*inactive (disabled)*'

                Mock Invoke-SnipeitMethod {
                    param($Route, $Method)
                    if ($Method -eq 'GET' -and $Route -like '*/licenses/{id}') {
                        $err = [System.Management.Automation.ErrorRecord]::new(
                            [System.InvalidOperationException]::new('HTTP 403 Forbidden'),
                            'SnipeitAuthError',
                            [System.Management.Automation.ErrorCategory]::PermissionDenied,
                            @{ StatusCode = 403 }
                        )
                        throw $err
                    }
                    return [pscustomobject]@{ status = 'success' }
                }
                $null = New-SnipeitAccountRequest -license_id 51 -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Post' }
            }
        }

        Context '11. New-SnipeitFile soft-deleted user upload guard' {
            It 'blocks soft-deleted or missing users, rethrows HTTP 403, and allows active user or skip' {
                $tmpFile = Join-Path -Path $TestDrive -ChildPath 'upload.txt'
                Set-Content -Path $tmpFile -Value 'data'

                Mock Send-SnipeitMultipart { return [pscustomobject]@{ status = 'success'; payload = @([pscustomobject]@{ id = 1; exists_on_disk = $true }) } }
                Mock Invoke-SnipeitMethod {
                    return [pscustomobject]@{ id = 10; deleted_at = [pscustomobject]@{ datetime = '2026-01-01' } }
                }
                { New-SnipeitFile -EntityType users -id 10 -File $tmpFile -Session $script:remSession -Confirm:$false } | Should -Throw '*soft-deleted*'

                Mock Invoke-SnipeitMethod {
                    $err = [System.Management.Automation.ErrorRecord]::new(
                        [System.InvalidOperationException]::new('HTTP 403 Forbidden'),
                        'SnipeitAuthError',
                        [System.Management.Automation.ErrorCategory]::PermissionDenied,
                        @{ StatusCode = 403 }
                    )
                    throw $err
                }
                { New-SnipeitFile -EntityType users -id 10 -File $tmpFile -Session $script:remSession -Confirm:$false } | Should -Throw '*403*'
                Should -Invoke Send-SnipeitMultipart -Times 0 -Exactly

                Mock Invoke-SnipeitMethod { return [pscustomobject]@{ id = 10; deleted_at = $null } }
                $null = New-SnipeitFile -EntityType users -id 10 -File $tmpFile -Session $script:remSession -Confirm:$false
                Should -Invoke Send-SnipeitMultipart -Times 1 -Exactly
            }
        }

        Context '12. Set-SnipeitUser group existence and companies scope narrowing guards' {
            It 'blocks non-existent group IDs and validates once across multiple user IDs' {
                Mock Get-SnipeitGroup { return @([pscustomobject]@{ id = 1 }, [pscustomobject]@{ id = 2 }) }
                Mock Invoke-SnipeitMethod { return [pscustomobject]@{ status = 'success' } }

                { Set-SnipeitUser -id 5 -groups @(1, 99) -Session $script:remSession -Confirm:$false } | Should -Throw '*99*do not exist*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly

                $null = Set-SnipeitUser -id 5, 6 -groups @(1, 2) -Session $script:remSession -Confirm:$false
                Should -Invoke Get-SnipeitGroup -Times 2 -Exactly
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly
            }

            It 'blocks narrowing -companies when user holds assigned assets in an excluded company' {
                Mock Get-SnipeitAsset {
                    return @([pscustomobject]@{ id = 42; company = [pscustomobject]@{ id = 7 } })
                }
                Mock Invoke-SnipeitMethod { return [pscustomobject]@{ status = 'success' } }

                { Set-SnipeitUser -id 5 -companies @(1, 2) -Session $script:remSession -Confirm:$false } | Should -Throw '*company ID(s) *7*not included*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly

                $env:SNIPEITPS_SKIP_PREFLIGHT = '1'
                $null = Set-SnipeitUser -id 5 -companies @(1, 2) -Session $script:remSession -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly
            }
        }

        Context '13. Operational help notes' {
            It 'documents license seat calculation, asset note username bug, kit 404 guidance, and server RBAC quirks' {
                (Get-Help Get-SnipeitLicense -Full | Out-String) | Should -Match '\$PSItem\.user_can_checkout'
                (Get-Help Get-SnipeitAssetNote -Full | Out-String) | Should -Match 'NotesController::index'
                (Get-Help Remove-SnipeitKitItem -Full | Out-String) | Should -Match 'soft-deleted'
                (Get-Help Get-SnipeitCheckoutRequest -Full | Out-String) | Should -Match 'HTTP 500'
                (Get-Help Set-SnipeitModel -Full | Out-String) | Should -Match 'models\.create'
                (Get-Help Restore-SnipeitAsset -Full | Out-String) | Should -Match 'assets\.delete'
                (Get-Help Restore-SnipeitManufacturer -Full | Out-String) | Should -Match 'manufacturers\.delete'
                (Get-Help Restore-SnipeitModel -Full | Out-String) | Should -Match 'models\.delete'
                (Get-Help Restore-SnipeitUser -Full | Out-String) | Should -Match 'users\.delete'
            }
        }
    }
}
