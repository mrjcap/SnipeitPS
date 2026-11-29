BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Tier 3 pre-flight state guards and compound flows' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $script:t3Session = [SnipeitSession]::new('https://tier3.invalid', $key)
            $script:t3Session.ThrottleLimit = 0
            Mock Invoke-RestMethod { throw 'Unexpected unmocked Invoke-RestMethod call' }
            Mock Invoke-WebRequest { throw 'Unexpected unmocked Invoke-WebRequest call' }
        }

        Context '1. DeletedAssetRestorable on Remove-SnipeitAsset and Remove-SnipeitAssetBulk' {
            It 'Blocks Remove-SnipeitAsset on checked-out asset unless -CheckinFirst, -Force, or -SkipPreFlight' {
                Mock Invoke-SnipeitMethod {
                    param($Api, $Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 10; assigned_to = [pscustomobject]@{ id = 5; type = 'user' } } }
                    return [pscustomobject]@{ status = 'success' }
                }
                { Remove-SnipeitAsset -id 10 -Session $script:t3Session -Confirm:$false } | Should -Throw '*checked out*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'Delete' }

                Mock Reset-SnipeitAssetOwner { [pscustomobject]@{ status = 'success' } }
                Remove-SnipeitAsset -id 10 -CheckinFirst -Session $script:t3Session -Confirm:$false | Out-Null
                Should -Invoke Reset-SnipeitAssetOwner -Times 1 -Exactly
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Delete' }

                Remove-SnipeitAsset -id 10 -SkipPreFlight -Session $script:t3Session -Confirm:$false | Out-Null
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly -ParameterFilter { $Method -eq 'Delete' }
            }

            It 'Blocks checked-out asset in Remove-SnipeitAssetBulk and checks in with -CheckinFirst' {
                Mock Invoke-SnipeitMethod {
                    param($Api, $Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 11; assigned_to = [pscustomobject]@{ id = 5 } } }
                    return [pscustomobject]@{ status = 'success'; messages = 'Deleted'; payload = $null }
                }
                $res = Remove-SnipeitAssetBulk -id @(11) -Session $script:t3Session -Confirm:$false -ErrorAction SilentlyContinue
                $res.status | Should -Be 'error'
                $res.messages | Should -Match 'checked out'
                $res.PSObject.TypeNames | Should -Contain 'SnipeitPS.AssetBulkDeleteResult'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'DELETE' }

                Mock Reset-SnipeitAssetOwner { [pscustomobject]@{ status = 'success' } }
                $ok = Remove-SnipeitAssetBulk -id @(11) -CheckinFirst -Session $script:t3Session -Confirm:$false
                $ok.status | Should -Be 'success'
                $ok.PSObject.TypeNames | Should -Contain 'SnipeitPS.AssetBulkDeleteResult'
                Should -Invoke Reset-SnipeitAssetOwner -Times 1 -Exactly
            }

            It 'Makes zero HTTP calls under -WhatIf' {
                Mock Invoke-SnipeitMethod { throw 'No HTTP under WhatIf' }
                Remove-SnipeitAsset -id 10 -Session $script:t3Session -WhatIf
                Remove-SnipeitAssetBulk -id @(10) -Session $script:t3Session -WhatIf
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
            }
        }

        Context '2. Set-SnipeitLicenseSeat guards (disabled, non-reassignable, cross-kind)' {
            It 'Blocks disabled seats, occupied non-reassignable seats, and cross-kind switches' {
                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 1; disabled = $true; reassignable = $true; assigned_user = $null; assigned_asset = $null } }
                    throw 'Must not PATCH'
                }
                { Set-SnipeitLicenseSeat -id 2 -seat_id 1 -assigned_to 5 -Session $script:t3Session -Confirm:$false } | Should -Throw '*disabled*'

                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 1; disabled = $false; reassignable = $false; assigned_user = [pscustomobject]@{ id = 3 }; assigned_asset = $null } }
                    return [pscustomobject]@{ status = 'success' }
                }
                { Set-SnipeitLicenseSeat -id 2 -seat_id 1 -assigned_to 5 -Session $script:t3Session -Confirm:$false } | Should -Throw '*not reassignable*'
                Set-SnipeitLicenseSeat -id 2 -seat_id 1 -assigned_to 3 -note 'Same user note update' -Session $script:t3Session -Confirm:$false | Out-Null
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Patch' }

                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 1; disabled = $false; reassignable = $true; assigned_user = [pscustomobject]@{ id = 3 }; assigned_asset = $null } }
                    throw 'Must not PATCH'
                }
                { Set-SnipeitLicenseSeat -id 2 -seat_id 1 -asset_id 9 -Session $script:t3Session -Confirm:$false } | Should -Throw '*Cross-kind*Set-SnipeitLicenseOwner*'
            }

            It 'Allows -SkipPreFlight and checkin null assignments without GET' {
                Mock Invoke-SnipeitMethod { [pscustomobject]@{ status = 'success' } }
                Set-SnipeitLicenseSeat -id 2 -seat_id 1 -assigned_to $null -asset_id $null -Session $script:t3Session -Confirm:$false | Out-Null
                Set-SnipeitLicenseSeat -id 2 -seat_id 1 -assigned_to 5 -SkipPreFlight -Session $script:t3Session -Confirm:$false | Out-Null
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'GET' }
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly -ParameterFilter { $Method -eq 'Patch' }
            }
        }

        Context '3. Circular asset-to-asset assignment detection' {
            It 'Blocks multi-hop cycle in Set-SnipeitAssetOwner, Set-SnipeitAssetCheckoutBulk, and Set-SnipeitAsset' {
                Mock Invoke-SnipeitMethod {
                    param($Route, $PathParameter, $Method)
                    if ($Method -eq 'GET' -and $Route -like '*/hardware/{id}') {
                        $hid = $PathParameter['id']
                        if ($hid -eq 20) { return [pscustomobject]@{ id = 20; asset_tag = 'TAG-20'; assigned_to = [pscustomobject]@{ id = 30; type = 'asset' } } }
                        if ($hid -eq 30) { return [pscustomobject]@{ id = 30; asset_tag = 'TAG-30'; assigned_to = [pscustomobject]@{ id = 10; type = 'asset' } } }
                        if ($hid -eq 10) { return [pscustomobject]@{ id = 10; asset_tag = 'TAG-10'; assigned_to = $null } }
                    }
                    throw 'Must not mutate on cycle'
                }
                { Set-SnipeitAssetOwner -id 10 -assigned_id 20 -checkout_to_type asset -Session $script:t3Session -Confirm:$false } | Should -Throw '*circular*'
                { Set-SnipeitAssetOwner -tag 'TAG-10' -assigned_id 20 -checkout_to_type asset -Session $script:t3Session -Confirm:$false } | Should -Throw '*circular*'
                { Set-SnipeitAssetCheckoutBulk -id @(10) -assigned_id 20 -checkout_to_type asset -Session $script:t3Session -Confirm:$false } | Should -Throw '*circular*'
                { Set-SnipeitAsset -id 10 -assigned_asset 20 -Session $script:t3Session -Confirm:$false } | Should -Throw '*circular*'
            }

            It 'Decodes HTML-encoded asset tags and fails closed when MaxDepth is exhausted' {
                Mock Invoke-SnipeitMethod {
                    param($Route, $PathParameter, $Method)
                    if ($Method -eq 'GET' -and $Route -like '*/hardware/{id}') {
                        $hid = $PathParameter['id']
                        if ($hid -eq 20) { return [pscustomobject]@{ id = 20; asset_tag = 'TAG &amp; 20'; assigned_to = [pscustomobject]@{ id = 30; type = 'asset' } } }
                        if ($hid -eq 30) { return [pscustomobject]@{ id = 30; asset_tag = 'TAG &amp; 30'; assigned_to = [pscustomobject]@{ id = 40; type = 'asset' } } }
                        if ($hid -eq 40) { return [pscustomobject]@{ id = 40; asset_tag = 'TAG &amp; 40'; assigned_to = $null } }
                    }
                    throw 'Must not mutate'
                }

                { Set-SnipeitAssetOwner -tag 'TAG & 20' -assigned_id 20 -checkout_to_type asset -Session $script:t3Session -Confirm:$false } | Should -Throw '*circular*'
                { Test-SnipeitAssetAssignmentCycle -TargetAssetId 20 -SourceAssetIds @(99) -MaxDepth 2 -Session $script:t3Session } | Should -Throw '*MaxDepth*'
                { Test-SnipeitAssetAssignmentCycle -TargetAssetId 20 -SourceAssetIds @(99) -MaxDepth 3 -Session $script:t3Session } | Should -Not -Throw
            }
        }

        Context '4. ArchivedAssetNotAssigned on Set-SnipeitAsset, Update-SnipeitAssetBulk, and Set-SnipeitStatus' {
            It 'Blocks moving a checked-out asset to an archived or undeployable status' {
                Mock Invoke-SnipeitMethod {
                    param($Route, $PathParameter, $Method)
                    if ($Method -eq 'GET' -and $Route -like '*/statuslabels/{id}' -and $PathParameter['id'] -eq 5) { return [pscustomobject]@{ id = 5; type = 'archived' } }
                    if ($Method -eq 'GET' -and $Route -like '*/hardware/{id}' -and $PathParameter['id'] -eq 10) { return [pscustomobject]@{ id = 10; assigned_to = [pscustomobject]@{ id = 2; type = 'user' } } }
                    throw 'Must not PATCH'
                }
                { Set-SnipeitAsset -id 10 -status_id 5 -Session $script:t3Session -Confirm:$false } | Should -Throw '*checked out*'
                { Update-SnipeitAssetBulk -id @(10) -status_id 5 -Session $script:t3Session -Confirm:$false } | Should -Throw '*checked out*'
                { Update-SnipeitAssetBulk -id @(10) -customfields @{ status_id = 5 } -Session $script:t3Session -Confirm:$false } | Should -Throw '*checked out*'
            }

            It 'Blocks Set-SnipeitStatus changing label type to archived when checked-out assets use it' {
                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 5; type = 'deployable'; color = '#000'; show_in_nav = $true; default_label = $false } }
                    throw 'Must not PATCH'
                }
                Mock Get-SnipeitStatusAsset { @([pscustomobject]@{ id = 99; assigned_to = [pscustomobject]@{ id = 2 } }) }
                { Set-SnipeitStatus -id 5 -type archived -Session $script:t3Session -Confirm:$false } | Should -Throw '*checked-out*'
            }
        }

        Context '5. Invoke-SnipeitQuantityAdjustment Component min-1 and Consumable max-99999 guards' {
            It 'Blocks negative adjustment dropping component qty below 1 and positive adjustment pushing consumable above 99999' {
                Mock Invoke-SnipeitMethod {
                    param($Route, $PathParameter, $Method)
                    if ($Method -eq 'GET' -and $Route -like '*/{resource}/{id}' -and $PathParameter['resource'] -eq 'components' -and $PathParameter['id'] -eq 7) { return [pscustomobject]@{ id = 7; qty = 2 } }
                    if ($Method -eq 'GET' -and $Route -like '*/{resource}/{id}' -and $PathParameter['resource'] -eq 'consumables' -and $PathParameter['id'] -eq 8) { return [pscustomobject]@{ id = 8; qty = 99995 } }
                    throw 'Must not POST'
                }
                { Invoke-SnipeitQuantityAdjustment -EntityType Component -resource_id 7 -amount -2 -note 'Count' -Session $script:t3Session -Confirm:$false } | Should -Throw '*minimum 1*'
                { Invoke-SnipeitQuantityAdjustment -EntityType Consumable -resource_id 8 -amount 5 -note 'Restock' -Session $script:t3Session -Confirm:$false } | Should -Throw '*maximum 99999*'
            }
        }

        Context '6. ArchivedNeverCheckedOut on inventory checkout cmdlets' {
            It 'Blocks checkout of archived accessory, component, and consumable unless -SkipPreFlight' {
                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 1; archived = $true } }
                    return [pscustomobject]@{ status = 'success' }
                }
                { Set-SnipeitAccessoryOwner -id 1 -assigned_to 2 -Session $script:t3Session -Confirm:$false } | Should -Throw '*archived*'
                { Set-SnipeitComponentOwner -id 1 -assigned_to 2 -assigned_qty 1 -Session $script:t3Session -Confirm:$false } | Should -Throw '*archived*'
                { Set-SnipeitConsumableOwner -id 1 -assigned_to 2 -Session $script:t3Session -Confirm:$false } | Should -Throw '*archived*'

                Set-SnipeitAccessoryOwner -id 1 -assigned_to 2 -SkipPreFlight -Session $script:t3Session -Confirm:$false | Out-Null
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'POST' }
            }
        }

        Context '7. CannotRequestSelfAssigned via /account/assets' {
            It 'Blocks requesting an asset already listed under /api/v1/account/assets' {
                Mock Invoke-SnipeitMethod {
                    param($Route, $Method)
                    if ($Route -eq '/api/v1/account/assets') { return @([pscustomobject]@{ id = 42 }) }
                    throw 'Must not POST'
                }
                { New-SnipeitAccountRequest -asset_id 42 -Session $script:t3Session -Confirm:$false } | Should -Throw '*already assigned*'
            }

            It 'Falls through cleanly to POST when GET /api/v1/account/assets returns HTTP 404 on older servers' {
                Mock Invoke-SnipeitMethod {
                    param($Route, $Method)
                    if ($Route -eq '/api/v1/account/assets') {
                        $err = [System.Management.Automation.ErrorRecord]::new(
                            [System.Exception]::new('HTTP 404 error from Snipe-IT API: Not Found'),
                            'SnipeitTransportError',
                            [System.Management.Automation.ErrorCategory]::ConnectionError,
                            [pscustomobject]@{ StatusCode = 404 }
                        )
                        Write-Error -ErrorRecord $err
                        return
                    }
                    return [pscustomobject]@{ status = 'success' }
                }
                $res = New-SnipeitAccountRequest -asset_id 42 -Session $script:t3Session -Confirm:$false
                $res.status | Should -Be 'success'
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Post' }
            }
        }

        Context '8. Maintenance pre-flight guards on Complete-SnipeitAssetMaintenance and Set-SnipeitAssetMaintenance' {
            It 'Blocks completing deleted-asset, already-completed, or future-start maintenances' {
                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 2; asset = [pscustomobject]@{ id = 1; deleted_at = '2026-01-01' }; completed_at = $null; start_date = [pscustomobject]@{ date = '2026-01-01' } } }
                    throw 'Must not POST'
                }
                { Complete-SnipeitAssetMaintenance -id 2 -Session $script:t3Session -Confirm:$false } | Should -Throw '*soft-deleted*'

                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 2; asset = [pscustomobject]@{ id = 1; deleted_at = $null }; completed_at = '2026-02-01'; start_date = [pscustomobject]@{ date = '2026-01-01' } } }
                    throw 'Must not POST'
                }
                { Complete-SnipeitAssetMaintenance -id 2 -Session $script:t3Session -Confirm:$false } | Should -Throw '*already completed*'

                $futureDate = (Get-Date).AddDays(5).ToString('yyyy-MM-dd')
                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 2; asset = [pscustomobject]@{ id = 1; deleted_at = $null }; completed_at = $null; start_date = [pscustomobject]@{ date = $futureDate } } }
                    throw 'Must not POST'
                }
                { Complete-SnipeitAssetMaintenance -id 2 -Session $script:t3Session -Confirm:$false } | Should -Throw '*future start_date*'
            }

            It 'Blocks Set-SnipeitAssetMaintenance on deleted asset, un-completing without -Force, and cross-company reparent without -Force' {
                Mock Invoke-SnipeitMethod {
                    param($Route, $PathParameter, $Method)
                    if ($Method -eq 'GET' -and $Route -like '*/maintenances/{id}' -and $PathParameter['id'] -eq 2) {
                        return [pscustomobject]@{
                            id           = 2
                            asset        = [pscustomobject]@{ id = 10; deleted_at = $null }
                            company      = [pscustomobject]@{ id = 1 }
                            completed_at = '2026-02-01'
                            start_date   = [pscustomobject]@{ date = '2026-01-15' }
                        }
                    }
                    if ($Method -eq 'GET' -and $Route -like '*/hardware/{id}' -and $PathParameter['id'] -eq 20) {
                        return [pscustomobject]@{ id = 20; company = [pscustomobject]@{ id = 2 } }
                    }
                    return [pscustomobject]@{ id = 2 }
                }

                { Set-SnipeitAssetMaintenance -id 2 -completed_at $null -Session $script:t3Session -Confirm:$false } | Should -Throw '*already completed*'
                { Set-SnipeitAssetMaintenance -id 2 -asset_id 20 -Session $script:t3Session -Confirm:$false } | Should -Throw '*calendar_events*'
                Set-SnipeitAssetMaintenance -id 2 -asset_id 20 -Force -Session $script:t3Session -Confirm:$false -WarningAction SilentlyContinue | Out-Null
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Patch' }
            }
        }

        Context '9. User and PAT guards' {
            It 'Blocks Remove-SnipeitUser when consumables_count > 0' {
                Mock Invoke-SnipeitMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 4; consumables_count = 2 } }
                    throw 'Must not DELETE'
                }
                { Remove-SnipeitUser -id 4 -Session $script:t3Session -Confirm:$false } | Should -Throw '*consumable*'
            }

            It 'Blocks Set-SnipeitUser removing a company with assigned assets unless -Force' {
                Mock Get-SnipeitAsset { @([pscustomobject]@{ id = 50; company = [pscustomobject]@{ id = 7 } }) }
                Mock Invoke-SnipeitMethod { [pscustomobject]@{ id = 4 } }
                { Set-SnipeitUser -id 4 -companies @(8) -Session $script:t3Session -Confirm:$false } | Should -Throw '*company ID*'
                Set-SnipeitUser -id 4 -companies @(8) -Force -Session $script:t3Session -Confirm:$false -WarningAction SilentlyContinue | Out-Null
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly
            }

            It 'Blocks Remove-SnipeitPersonalAccessToken for token IDs absent from Get-SnipeitPersonalAccessToken' {
                Mock Get-SnipeitPersonalAccessToken { @([pscustomobject]@{ id = 'pat-real-1' }) }
                Mock Invoke-SnipeitMethod { throw 'Must not DELETE' }
                { Remove-SnipeitPersonalAccessToken -tokenId 'oauth-session-token' -Session $script:t3Session -Confirm:$false } | Should -Throw '*Revoke-SnipeitCurrentToken*'
            }
        }

        Context '10. File delete guards on Remove-SnipeitFile, Remove-SnipeitAssetFile, Remove-SnipeitModelFile' {
            It 'Blocks inactive file IDs and audits-{id}-* files on hardware/assets routes' {
                Mock Get-SnipeitFile { @([pscustomobject]@{ id = 99; filename = 'audits-5-photo.jpg' }) }
                Mock Invoke-SnipeitMethod { throw 'Must not DELETE' }
                { Remove-SnipeitFile -EntityType hardware -id 5 -file_id 77 -Session $script:t3Session -Confirm:$false } | Should -Throw '*not an active upload*'
                { Remove-SnipeitFile -EntityType hardware -id 5 -file_id 99 -Session $script:t3Session -Confirm:$false } | Should -Throw '*audit upload*'
                { Remove-SnipeitAssetFile -id 5 -file_id 99 -Session $script:t3Session -Confirm:$false } | Should -Throw '*audit upload*'
                { Remove-SnipeitModelFile -id 5 -file_id 77 -Session $script:t3Session -Confirm:$false } | Should -Throw '*not an active upload*'
            }

            It 'Invalidates cached file list after deletion so duplicate file_id entries are rejected' {
                Mock Get-SnipeitFile { @([pscustomobject]@{ id = 10; filename = 'hardware-5-doc.pdf' }) }
                Mock Invoke-SnipeitMethod { [pscustomobject]@{ status = 'success' } }
                { Remove-SnipeitFile -EntityType hardware -id 5 -file_id 10, 10 -Session $script:t3Session -Confirm:$false } | Should -Throw '*not an active upload*'
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'DELETE' }
            }
        }

        Context '11. Invoke-SnipeitImport -RunBackup ownership guard' {
            It 'Blocks -RunBackup when import_id is not returned by Get-SnipeitImport' {
                Mock Get-SnipeitImport { @([pscustomobject]@{ id = 10 }) }
                Mock Invoke-SnipeitHttpRequest { throw 'Must not POST' }
                { Invoke-SnipeitImport -import_id 99 -ImportType asset -RunBackup -Session $script:t3Session -Confirm:$false } | Should -Throw '*not accessible*'
            }
        }

        Context '12. New-SnipeitFieldset auto_add_to_fieldsets guard and custom field warning' {
            It 'Blocks New-SnipeitFieldset when any custom field has auto_add_to_fieldsets enabled' {
                Mock Get-SnipeitCustomField { @([pscustomobject]@{ id = 12; name = 'Warranty'; auto_add_to_fieldsets = $true }) }
                Mock Invoke-SnipeitMethod { throw 'Must not POST' }
                { New-SnipeitFieldset -name 'Laptops' -Session $script:t3Session -Confirm:$false } | Should -Throw '*auto_add_to_fieldsets*12:Warranty*'
            }

            It 'Warns when enabling auto_add_to_fieldsets on New-SnipeitCustomField or Set-SnipeitCustomField' {
                Mock Invoke-SnipeitMethod { [pscustomobject]@{ id = 12 } }
                $w1 = @()
                New-SnipeitCustomField -name 'Tag' -element text -format ANY -auto_add_to_fieldsets $true -Session $script:t3Session -Confirm:$false -WarningVariable w1 -WarningAction SilentlyContinue | Out-Null
                $w1.Count | Should -Be 1
                [string]$w1[0] | Should -Match 'New-SnipeitFieldset'

                $w2 = @()
                Set-SnipeitCustomField -id 12 -auto_add_to_fieldsets $true -Session $script:t3Session -Confirm:$false -WarningVariable w2 -WarningAction SilentlyContinue | Out-Null
                $w2.Count | Should -Be 1
                [string]$w2[0] | Should -Match 'New-SnipeitFieldset'
            }
        }

        Context '13. Depreciation, group, backup, and kit-item guards' {
            It 'Blocks Remove-SnipeitDepreciation when an inactive license references it' {
                Mock Invoke-SnipeitMethod {
                    param($Method, $GetParameters)
                    if ($Method -eq 'GET' -and $GetParameters.status -eq 'inactive') { return @([pscustomobject]@{ id = 44 }) }
                    if ($Method -eq 'GET') { return @() }
                    throw 'Must not DELETE'
                }
                { Remove-SnipeitDepreciation -id 3 -Session $script:t3Session -Confirm:$false } | Should -Throw '*referenced by one or more licenses*'
            }

            It 'Blocks Remove-SnipeitGroup when a trashed user belongs to it' {
                Mock Get-SnipeitUser { @([pscustomobject]@{ id = 15; deleted_at = '2026-01-01' }) }
                Mock Invoke-SnipeitMethod { throw 'Must not DELETE' }
                { Remove-SnipeitGroup -id 6 -Session $script:t3Session -Confirm:$false } | Should -Throw '*soft-deleted member*'
            }

            It 'Blocks Save-SnipeitBackup -Latest when no .zip backup exists' {
                Mock Get-SnipeitBackup { @() }
                Mock Save-SnipeitApiFile { throw 'Must not download' }
                { Save-SnipeitBackup -Latest -path $TestDrive -Session $script:t3Session -Confirm:$false } | Should -Throw '*No .zip backup*'
            }

            It 'Blocks Set-SnipeitKitItem when child_id is not already attached to kit_id' {
                Mock Get-SnipeitKitItem { @([pscustomobject]@{ id = 100 }) }
                Mock Invoke-SnipeitMethod { throw 'Must not PUT' }
                { Set-SnipeitKitItem -kit_id 5 -ItemType Model -child_id 200 -quantity 2 -Session $script:t3Session -Confirm:$false } | Should -Throw '*not currently attached*'
            }
        }
    }
}
