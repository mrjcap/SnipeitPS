BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Snipe-IT API Tier 2 asset, file, import, backup, and admin pre-flight guards' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $key = [System.Security.SecureString]::new()
            foreach ($ch in 'test-only-key'.ToCharArray()) { $key.AppendChar($ch) }
            $key.MakeReadOnly()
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
            It 'Blocks transitive circular checkout A -> B -> C -> A in Set-SnipeitAssetOwner, Set-SnipeitAssetCheckoutBulk, and Set-SnipeitAsset' {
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

            It 'Validates effective assigned_asset after customfields merge in single and bulk Set-SnipeitAsset' {
                Mock Invoke-RestMethod {
                    param($Uri, $Method)
                    if ($Method -eq 'GET' -and $Uri -like '*/hardware/2') {
                        return [pscustomobject]@{ id = 2; assigned_to = $null }
                    }
                    throw 'PATCH must not execute when customfields overrides assigned_asset into a self-cycle'
                }

                { Set-SnipeitAsset -id 1 -assigned_asset 2 -customfields @{ assigned_asset = 1 } -Session $script:t4Session -Confirm:$false } | Should -Throw '*to itself*'
                { Set-SnipeitAsset -id @(1, 4) -customfields @{ assigned_asset = 1 } -Session $script:t4Session -Confirm:$false } | Should -Throw '*to itself*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'PATCH' }
            }

            It 'Fails closed in Assert-SnipeitAssetNoCycle when ancestry lookup fails or exceeds depth limit' {
                Mock Invoke-SnipeitMethod { return $null }
                { Assert-SnipeitAssetNoCycle -SourceAssetIds @(1) -TargetAssetId 2 -Session $script:t4Session } | Should -Throw '*Could not read asset 2*'

                Mock Invoke-SnipeitMethod {
                    param($PathParameter)
                    $nextId = [int]$PathParameter.id + 1
                    [pscustomobject]@{ id = [int]$PathParameter.id; assigned_to = [pscustomobject]@{ id = $nextId; type = 'asset' } }
                }
                { Assert-SnipeitAssetNoCycle -SourceAssetIds @(1) -TargetAssetId 2 -Session $script:t4Session } | Should -Throw '*maximum traversal depth*'
            }
        }

        Context 'Asset deletion restore-bricking and installed-component guards' {
            It 'Blocks Remove-SnipeitAsset when asset is checked out, has installed components, or pre-flight fails' {
                Mock Invoke-RestMethod {
                    param($Uri, $Method)
                    if ($Method -eq 'GET' -and $Uri -like '*/hardware/10*') {
                        return [pscustomobject]@{ id = 10; assigned_to = [pscustomobject]@{ id = 4; type = 'user' }; components = @() }
                    }
                    if ($Method -eq 'GET' -and $Uri -like '*/hardware/11*') {
                        return [pscustomobject]@{ id = 11; assigned_to = $null; components = @([pscustomobject]@{ id = 5; pivot_id = 99; qty = 1 }) }
                    }
                    if ($Method -eq 'GET' -and $Uri -like '*/hardware/12*') {
                        return [pscustomobject]@{ status = 'error'; messages = 'Forbidden'; payload = $null }
                    }
                    throw 'DELETE must not execute'
                }

                { Remove-SnipeitAsset -id 10 -Session $script:t4Session -Confirm:$false } | Should -Throw '*Reset-SnipeitAssetOwner*'
                { Remove-SnipeitAsset -id 11 -Session $script:t4Session -Confirm:$false } | Should -Throw '*installed component*'
                { Remove-SnipeitAsset -id 12 -Session $script:t4Session -Confirm:$false } | Should -Throw '*Forbidden*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'DELETE' }
            }

            It 'Emits tagged error outcomes and continues in Remove-SnipeitAssetBulk when pre-flight fails' {
                Mock Invoke-RestMethod {
                    param($Uri, $Method)
                    if ($Method -eq 'GET' -and $Uri -like '*/hardware/21*') {
                        return [pscustomobject]@{ status = 'error'; messages = 'Lookup denied'; payload = $null }
                    }
                    if ($Method -eq 'GET' -and $Uri -like '*/hardware/22*') {
                        return [pscustomobject]@{ id = 22; assigned_to = $null; components = @() }
                    }
                    return [pscustomobject]@{ status = 'success'; messages = 'Deleted'; payload = $null }
                }

                $outcomes = @(Remove-SnipeitAssetBulk -id @(21, 22) -Session $script:t4Session -Confirm:$false -ErrorAction SilentlyContinue)
                $outcomes.Count | Should -Be 2
                $outcomes[0].status | Should -Be 'error'
                $outcomes[0].PSObject.TypeNames | Should -Contain 'SnipeitPS.AssetBulkDeleteResult'
                $outcomes[1].status | Should -Be 'success'
                $outcomes[1].PSObject.TypeNames | Should -Contain 'SnipeitPS.AssetBulkDeleteResult'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'DELETE' -and $Uri -like '*/hardware/21*' }
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'DELETE' -and $Uri -like '*/hardware/22*' }
            }

            It 'Checks in assigned asset before deleting in Sync-SnipeitAsset -Ensure Absent when no components are installed' {
                Mock Get-SnipeitAsset {
                    [pscustomobject]@{ id = 55; asset_tag = 'SYNC-DEL'; assigned_to = [pscustomobject]@{ id = 4; type = 'user' }; components = @() }
                }
                Mock Reset-SnipeitAssetOwner { [pscustomobject]@{ status = 'success' } }
                Mock Remove-SnipeitAsset { [pscustomobject]@{ status = 'success' } }

                Sync-SnipeitAsset -asset_tag 'SYNC-DEL' -Ensure Absent -Session $script:t4Session -Confirm:$false
                Should -Invoke Reset-SnipeitAssetOwner -Times 1 -Exactly -ParameterFilter { $id -contains 55 }
                Should -Invoke Remove-SnipeitAsset -Times 1 -Exactly -ParameterFilter { $id -contains 55 }
            }

            It 'Aborts Sync-SnipeitAsset -Ensure Absent before check-in when assigned asset has installed components' {
                Mock Get-SnipeitAsset {
                    [pscustomobject]@{ id = 56; asset_tag = 'SYNC-COMP'; assigned_to = [pscustomobject]@{ id = 4; type = 'user' } }
                }
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ id = 56; assigned_to = [pscustomobject]@{ id = 4; type = 'user' }; components = @([pscustomobject]@{ id = 9 }) }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/hardware/56*components=true*' }
                Mock Reset-SnipeitAssetOwner { throw 'Reset-SnipeitAssetOwner must not run when components block deletion' }
                Mock Remove-SnipeitAsset { throw 'Remove-SnipeitAsset must not run when components block deletion' }

                { Sync-SnipeitAsset -asset_tag 'SYNC-COMP' -Ensure Absent -Session $script:t4Session -Confirm:$false } | Should -Throw '*installed component*'
                Should -Invoke Reset-SnipeitAssetOwner -Times 0 -Exactly
                Should -Invoke Remove-SnipeitAsset -Times 0 -Exactly
            }

            It 'Fails closed in Sync-SnipeitAsset -Ensure Absent before check-in when component pre-flight omits components property' {
                Mock Get-SnipeitAsset {
                    [pscustomobject]@{ id = 57; asset_tag = 'SYNC-NO-COMP'; assigned_to = [pscustomobject]@{ id = 4; type = 'user' } }
                }
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ id = 57; assigned_to = [pscustomobject]@{ id = 4; type = 'user' } }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/hardware/57*components=true*' }
                Mock Reset-SnipeitAssetOwner { throw 'Reset-SnipeitAssetOwner must not run when components property is missing' }
                Mock Remove-SnipeitAsset { throw 'Remove-SnipeitAsset must not run when components property is missing' }

                { Sync-SnipeitAsset -asset_tag 'SYNC-NO-COMP' -Ensure Absent -Session $script:t4Session -Confirm:$false } | Should -Throw "*omitted 'components'*"
                Should -Invoke Reset-SnipeitAssetOwner -Times 0 -Exactly
                Should -Invoke Remove-SnipeitAsset -Times 0 -Exactly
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

            It 'Blocks Remove-SnipeitGroup when soft-deleted members remain or lookup fails' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ total = 2; rows = @([pscustomobject]@{ id = 3 }) }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/users*' -and $Uri -like '*group_id=4*' -and $Uri -like '*deleted=true*' }

                { Remove-SnipeitGroup -id 4 -Session $script:t4Session -Confirm:$false } | Should -Throw '*soft-deleted member*'

                Mock Invoke-RestMethod {
                    [pscustomobject]@{ status = 'error'; messages = 'Users lookup denied' }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/users*' -and $Uri -like '*group_id=5*' }

                { Remove-SnipeitGroup -id 5 -Session $script:t4Session -Confirm:$false } | Should -Throw '*Users lookup denied*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'DELETE' }
            }

            It 'Blocks Remove-SnipeitDepreciation when licenses_count is positive, falls back to licenses query when omitted, and fails closed on lookup error' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ id = 6; models_count = 0; licenses_count = 3 }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/depreciations/6*' }

                { Remove-SnipeitDepreciation -id 6 -Session $script:t4Session -Confirm:$false } | Should -Throw '*3 license*'

                Mock Invoke-RestMethod {
                    [pscustomobject]@{ id = 7; models_count = 0 }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/depreciations/7*' }
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ total = 2; rows = @([pscustomobject]@{ id = 91 }) }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/licenses*' -and $Uri -like '*depreciation_id=7*' }

                { Remove-SnipeitDepreciation -id 7 -Session $script:t4Session -Confirm:$false } | Should -Throw '*2 license*'

                Mock Invoke-RestMethod {
                    [pscustomobject]@{ status = 'error'; messages = 'Lookup failed' }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/depreciations/8*' }

                { Remove-SnipeitDepreciation -id 8 -Session $script:t4Session -Confirm:$false } | Should -Throw '*Lookup failed*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'DELETE' }
            }

            It 'Rejects invalid licenses_count or fallback total (<Case>) before DELETE in Remove-SnipeitDepreciation' -ForEach @(
                @{ Case = 'empty string licenses_count'; Source = 'direct'; RawValue = '' }
                @{ Case = 'boolean false licenses_count'; Source = 'direct'; RawValue = $false }
                @{ Case = 'negative licenses_count'; Source = 'direct'; RawValue = -1 }
                @{ Case = 'non-numeric licenses_count'; Source = 'direct'; RawValue = 'abc' }
                @{ Case = 'empty string fallback total'; Source = 'fallback'; RawValue = '' }
                @{ Case = 'boolean false fallback total'; Source = 'fallback'; RawValue = $false }
                @{ Case = 'negative fallback total'; Source = 'fallback'; RawValue = -2 }
                @{ Case = 'missing fallback total'; Source = 'missing'; RawValue = $null }
            ) {
                $null = $Case
                $script:depSource = $Source
                $script:depBadValue = $RawValue
                Mock Invoke-RestMethod {
                    if ($script:depSource -eq 'direct') {
                        return [pscustomobject]@{ id = 9; models_count = 0; licenses_count = $script:depBadValue }
                    }
                    return [pscustomobject]@{ id = 9; models_count = 0 }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/depreciations/9*' }
                Mock Invoke-RestMethod {
                    if ($script:depSource -eq 'missing') {
                        return [pscustomobject]@{ rows = @() }
                    }
                    return [pscustomobject]@{ total = $script:depBadValue; rows = @() }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/licenses*' -and $Uri -like '*depreciation_id=9*' }

                { Remove-SnipeitDepreciation -id 9 -Session $script:t4Session -Confirm:$false } | Should -Throw '*valid non-negative integer*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'DELETE' }
            }

            It 'Permits Remove-SnipeitDepreciation DELETE when omitted licenses_count falls back to total equal to zero' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ id = 10; models_count = 0 }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/depreciations/10*' }
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ total = 0; rows = @() }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/licenses*' -and $Uri -like '*depreciation_id=10*' }
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ status = 'success'; messages = 'Deleted' }
                } -ParameterFilter { $Method -eq 'DELETE' -and $Uri -like '*/depreciations/10*' }

                $null = Remove-SnipeitDepreciation -id 10 -Session $script:t4Session -Confirm:$false
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'DELETE' -and $Uri -like '*/depreciations/10*' }
            }

            It 'Blocks New-SnipeitFieldset when any custom field has auto_add_to_fieldsets enabled or lookup fails' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 8; name = 'IMEI'; auto_add_to_fieldsets = $true }) }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/fields*' }

                { New-SnipeitFieldset -name 'Phones' -Session $script:t4Session -Confirm:$false } | Should -Throw '*auto_add_to_fieldsets*'

                Mock Invoke-RestMethod {
                    [pscustomobject]@{ status = 'error'; messages = 'Fields denied' }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/fields*' }

                { New-SnipeitFieldset -name 'Phones' -Session $script:t4Session -Confirm:$false } | Should -Throw '*Fields denied*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' }
            }

            It 'Blocks New-SnipeitAccountRequest for self-assigned assets, fails closed on non-404 errors, and warns on v8.7.0 404' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 101; asset_tag = 'LT-101' }) }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/account/assets*' }

                { New-SnipeitAccountRequest -asset_id 101 -Session $script:t4Session -Confirm:$false } | Should -Throw '*already assigned*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' }

                Mock Invoke-RestMethod {
                    [pscustomobject]@{ status = 'error'; messages = 'Account 404 lookup failed' }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/account/assets*' }

                { New-SnipeitAccountRequest -asset_id 102 -Session $script:t4Session -Confirm:$false } | Should -Throw '*Account 404 lookup failed*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' }

                Mock Invoke-RestMethod {
                    [pscustomobject]@{ status = 'error'; messages = 'HTTP 404 lookup failed' }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/account/assets*' }

                { New-SnipeitAccountRequest -asset_id 104 -Session $script:t4Session -Confirm:$false } | Should -Throw '*HTTP 404 lookup failed*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' }

                Mock Invoke-SnipeitMethod {
                    $err = [System.Management.Automation.ErrorRecord]::new(
                        [System.InvalidOperationException]::new('HTTP 404 error from Snipe-IT API: Not Found'),
                        'SnipeitTransportError',
                        [System.Management.Automation.ErrorCategory]::ConnectionError,
                        @{ StatusCode = 404 }
                    )
                    $PSCmdlet.ThrowTerminatingError($err)
                } -ParameterFilter { $Route -eq '/api/v1/account/assets' }
                Mock Invoke-SnipeitMethod {
                    [pscustomobject]@{ status = 'success'; messages = 'Requested' }
                } -ParameterFilter { $Route -eq '/api/v1/account/request/{asset}' }

                $warns = $null
                $res = New-SnipeitAccountRequest -asset_id 103 -Session $script:t4Session -Confirm:$false -WarningVariable warns -WarningAction SilentlyContinue
                $res.status | Should -Be 'success'
                @($warns).Count | Should -BeGreaterThan 0
            }
        }
    }
}
