BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Snipe-IT API Tier 2 asset, file, import, backup, and admin pre-flight guards' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $script:t4Session = [SnipeitSession]::new('https://contract.invalid', $key)
            $script:t4Session.ThrottleLimit = 0
            $script:prevSkip = $env:SNIPEITPS_SKIP_PREFLIGHT
            $env:SNIPEITPS_SKIP_PREFLIGHT = $null
            $script:calls = [System.Collections.Generic.List[object]]::new()
            Mock Invoke-RestMethod { throw "Unexpected Invoke-RestMethod call: $Method $Uri" }
            Mock Invoke-WebRequest { throw "Unexpected Invoke-WebRequest call: $Method $Uri" }
        }

        AfterEach {
            $env:SNIPEITPS_SKIP_PREFLIGHT = $script:prevSkip
        }

        Context 'Asset-to-asset circular assignment prevention' {
            It 'Blocks transitive circular checkout A -> B -> C -> A in Set-SnipeitAssetOwner and Set-SnipeitAssetCheckoutBulk' {
                Mock Invoke-RestMethod {
                    param($Uri, $Method)
                    if ($Method -eq 'GET' -and $Uri -like '*/hardware/3') {
                        return [pscustomobject]@{ id = 3; assigned_to = [pscustomobject]@{ id = 2; type = 'asset' } }
                    }
                    if ($Method -eq 'GET' -and $Uri -like '*/hardware/2') {
                        return [pscustomobject]@{ id = 2; assigned_to = [pscustomobject]@{ id = 1; type = 'asset' } }
                    }
                    throw 'Checkout POST must not execute on circular assignment'
                }

                { Set-SnipeitAssetOwner -id 1 -assigned_id 3 -checkout_to_type asset -Session $script:t4Session -Confirm:$false } | Should -Throw '*circular*'
                { Set-SnipeitAssetCheckoutBulk -id @(1, 9) -assigned_id 3 -checkout_to_type asset -Session $script:t4Session -Confirm:$false } | Should -Throw '*circular*'
                { Set-SnipeitAsset -id 1 -assigned_asset 3 -Session $script:t4Session -Confirm:$false } | Should -Throw '*circular*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -in @('POST', 'PATCH') }
            }
        }

        Context 'Asset deletion restore-bricking and installed-component guards' {
            It 'Blocks Remove-SnipeitAsset when asset is checked out or has installed components' {
                Mock Invoke-RestMethod {
                    param($Uri, $Method)
                    if ($Method -eq 'GET' -and $Uri -like '*/hardware/10*') {
                        return [pscustomobject]@{ id = 10; assigned_to = [pscustomobject]@{ id = 4; type = 'user' }; components = @() }
                    }
                    if ($Method -eq 'GET' -and $Uri -like '*/hardware/11*') {
                        return [pscustomobject]@{ id = 11; assigned_to = $null; components = @([pscustomobject]@{ id = 5; pivot_id = 99; qty = 1 }) }
                    }
                    throw 'DELETE must not execute'
                }

                { Remove-SnipeitAsset -id 10 -Session $script:t4Session -Confirm:$false } | Should -Throw '*Reset-SnipeitAssetOwner*'
                { Remove-SnipeitAsset -id 11 -Session $script:t4Session -Confirm:$false } | Should -Throw '*installed component*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'DELETE' }
            }

            It 'Checks in assigned asset before deleting in Sync-SnipeitAsset -Ensure Absent' {
                Mock Get-SnipeitAsset {
                    [pscustomobject]@{ id = 55; asset_tag = 'SYNC-DEL'; assigned_to = [pscustomobject]@{ id = 4; type = 'user' } }
                }
                Mock Reset-SnipeitAssetOwner { [pscustomobject]@{ status = 'success' } }
                Mock Remove-SnipeitAsset { [pscustomobject]@{ status = 'success' } }

                Sync-SnipeitAsset -asset_tag 'SYNC-DEL' -Ensure Absent -Session $script:t4Session -Confirm:$false
                Should -Invoke Reset-SnipeitAssetOwner -Times 1 -Exactly -ParameterFilter { $id -contains 55 }
                Should -Invoke Remove-SnipeitAsset -Times 1 -Exactly -ParameterFilter { $id -contains 55 }
            }
        }

        Context 'Uploaded file deletion guards' {
            It 'Blocks deleting audit uploads via hardware and blocks deleting inactive file IDs' {
                Mock Invoke-RestMethod {
                    param($Uri, $Method)
                    if ($Method -eq 'GET' -and $Uri -like '*/hardware/1/files*') {
                        return [pscustomobject]@{
                            total = 2
                            rows  = @(
                                [pscustomobject]@{ id = 10; filename = 'audits-1-abc12345-report.pdf' }
                                [pscustomobject]@{ id = 11; filename = 'asset-1-def67890-invoice.pdf' }
                            )
                        }
                    }
                    return [pscustomobject]@{ status = 'success'; payload = $null }
                }

                { Remove-SnipeitFile -EntityType 'Hardware' -id 1 -file_id 10 -Session $script:t4Session -Confirm:$false } | Should -Throw '*audit upload*'
                { Remove-SnipeitAssetFile -id 1 -file_id 10 -Session $script:t4Session -Confirm:$false } | Should -Throw '*audit upload*'
                { Remove-SnipeitFile -EntityType 'hardware' -id 1 -file_id 99 -Session $script:t4Session -Confirm:$false } | Should -Throw '*not an active attachment*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'DELETE' }

                Remove-SnipeitFile -EntityType 'Hardware' -id 1 -file_id @(11, 11) -Session $script:t4Session -Confirm:$false | Out-Null
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'DELETE' -and ([string]$Uri) -cmatch '/api/v1/hardware/1/files/11/delete$' }
            }
        }

        Context 'Import, backup, group, depreciation, fieldset, and account-request guards' {
            It 'Canonicalizes ImportType casing and verifies owned import before RunBackup' {
                Mock Invoke-RestMethod {
                    param($Uri, $Method, $Body)
                    $parsed = if ($Body) { [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json } else { $null }
                    $script:calls.Add([pscustomobject]@{ Uri = [string]$Uri; Method = [string]$Method; Body = $parsed })
                    if ($Method -eq 'GET' -and $Uri -like '*/imports*') {
                        return [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 7; name = 'owned.csv' }) }
                    }
                    return [pscustomobject]@{ status = 'success'; messages = 'Imported' }
                }

                { Invoke-SnipeitImport -import_id 999 -ImportType 'assetmodel' -RunBackup -Session $script:t4Session -Confirm:$false } | Should -Throw '*not found among imports*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' }

                Invoke-SnipeitImport -import_id 7 -ImportType 'assetmodel' -RunBackup -Session $script:t4Session -Confirm:$false | Out-Null
                $post = @($script:calls | Where-Object Method -EQ 'POST')[0]
                $post.Body.'import-type' | Should -BeExactly 'assetModel'
            }

            It 'Fails cleanly in Save-SnipeitBackup -Latest when no zip archives exist on server' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ total = 0; rows = @() }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/settings/backups*' }

                $errors = @()
                Save-SnipeitBackup -Latest -path $TestDrive -Session $script:t4Session -Confirm:$false -ErrorVariable errors -ErrorAction SilentlyContinue
                $errors.Count | Should -BeGreaterThan 0
                ([string]$errors[0]) | Should -Match 'No backup archives exist'
                Should -Invoke Invoke-WebRequest -Times 0 -Exactly
            }

            It 'Blocks Remove-SnipeitGroup when soft-deleted members remain' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ total = 2; rows = @([pscustomobject]@{ id = 3 }) }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/users*' -and $Uri -like '*group_id=4*' -and $Uri -like '*deleted=true*' }

                { Remove-SnipeitGroup -id 4 -Session $script:t4Session -Confirm:$false } | Should -Throw '*soft-deleted member*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'DELETE' }
            }

            It 'Blocks Remove-SnipeitDepreciation when licenses_count is positive' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ id = 6; models_count = 0; licenses_count = 3 }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/depreciations/6*' }

                { Remove-SnipeitDepreciation -id 6 -Session $script:t4Session -Confirm:$false } | Should -Throw '*3 license*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'DELETE' }
            }

            It 'Blocks New-SnipeitFieldset when any custom field has auto_add_to_fieldsets enabled' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 8; name = 'IMEI'; auto_add_to_fieldsets = $true }) }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/fields*' }

                { New-SnipeitFieldset -name 'Phones' -Session $script:t4Session -Confirm:$false } | Should -Throw '*auto_add_to_fieldsets*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' }
            }

            It 'Blocks New-SnipeitAccountRequest for an asset already assigned to the current user' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 101; asset_tag = 'LT-101' }) }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/account/assets*' }

                { New-SnipeitAccountRequest -asset_id 101 -Session $script:t4Session -Confirm:$false } | Should -Throw '*already assigned*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' }
            }
        }
    }
}