BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Sync-SnipeitAsset missing-tag reconciliation, single multipart warning, and positive ownership quantities' {
    InModuleScope 'SnipeitPS' {
        BeforeEach {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $script:testSession = [SnipeitSession]::new('https://contract.invalid', $key)
            $script:testSession.ThrottleLimit = 0
            Mock Invoke-RestMethod { throw 'Unexpected unmocked Invoke-RestMethod call' }
            Mock Invoke-WebRequest { throw 'Unexpected unmocked Invoke-WebRequest call' }
        }

        Context 'Sync-SnipeitAsset missing-asset handling and confirmation forwarding' {
            It 'Creates missing asset when bytag returns Snipe-IT Asset does not exist envelope' {
                $script:calls = [System.Collections.Generic.List[object]]::new()
                Mock Invoke-RestMethod {
                    param($Uri, $Method, $Body)
                    $script:calls.Add(@{ Uri = $Uri; Method = $Method; Body = $Body })
                    if ($Method -eq 'GET' -and $Uri -like '*/hardware/bytag/NEW-TAG*') {
                        return [pscustomobject]@{ status = 'error'; messages = 'Asset does not exist.'; payload = $null }
                    }
                    return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 501; asset_tag = 'NEW-TAG'; name = 'Fresh Asset' } }
                }

                $created = Sync-SnipeitAsset -asset_tag 'NEW-TAG' -name 'Fresh Asset' -model_id 2 -status_id 1 -Ensure Present -Session $script:testSession -Confirm:$false
                $created | Should -Not -BeNullOrEmpty
                $created.id | Should -Be 501
                $script:calls.Count | Should -Be 2
                $script:calls[0].Method | Should -Be 'GET'
                $script:calls[1].Method | Should -Be 'POST'
                $script:calls[1].Uri | Should -Match '/hardware$'
            }

            It 'Treats Asset does not exist envelope as already absent when Ensure is Absent' {
                $script:calls = [System.Collections.Generic.List[object]]::new()
                Mock Invoke-RestMethod {
                    param($Uri, $Method)
                    $script:calls.Add(@{ Uri = $Uri; Method = $Method })
                    return [pscustomobject]@{ status = 'error'; messages = 'Asset does not exist.'; payload = $null }
                }

                { Sync-SnipeitAsset -asset_tag 'GONE-TAG' -Ensure Absent -Session $script:testSession -Confirm:$false } | Should -Not -Throw
                $script:calls.Count | Should -Be 1
                $script:calls[0].Method | Should -Be 'GET'
            }

            It 'Still fails without mutating when bytag returns a non-not-found SnipeitApiError' {
                Mock Invoke-RestMethod {
                    return [pscustomobject]@{ status = 'error'; messages = 'Insufficient permissions.'; payload = $null }
                }
                Mock New-SnipeitAsset { throw 'Must not create on permission error' }
                Mock Set-SnipeitAsset { throw 'Must not update on permission error' }
                Mock Remove-SnipeitAsset { throw 'Must not delete on permission error' }

                { Sync-SnipeitAsset -asset_tag 'DENIED-TAG' -model_id 1 -status_id 1 -Ensure Present -Session $script:testSession -Confirm:$false } |
                Should -Throw '*Insufficient permissions*'
                Should -Invoke New-SnipeitAsset -Times 0 -Exactly
                Should -Invoke Set-SnipeitAsset -Times 0 -Exactly
                Should -Invoke Remove-SnipeitAsset -Times 0 -Exactly
            }

            It 'Rethrows non-asset not-found SnipeitApiError envelopes without mutating for Ensure <Ensure>' -ForEach @(
                @{ Ensure = 'Absent' }
                @{ Ensure = 'Present' }
            ) {
                Mock Invoke-RestMethod {
                    return [pscustomobject]@{ status = 'error'; messages = 'API endpoint not found.'; payload = $null }
                }
                Mock New-SnipeitAsset { throw 'Must not create on non-asset not-found error' }
                Mock Set-SnipeitAsset { throw 'Must not update on non-asset not-found error' }
                Mock Remove-SnipeitAsset { throw 'Must not delete on non-asset not-found error' }

                { Sync-SnipeitAsset -asset_tag 'ROUTE-ERR' -Ensure $Ensure -Session $script:testSession -Confirm:$false } |
                Should -Throw '*API endpoint not found*'
                Should -Invoke New-SnipeitAsset -Times 0 -Exactly
                Should -Invoke Set-SnipeitAsset -Times 0 -Exactly
                Should -Invoke Remove-SnipeitAsset -Times 0 -Exactly
            }

            It 'Passes -Confirm:$false to New-SnipeitAsset and Set-SnipeitAsset after Sync-SnipeitAsset confirms' {
                $script:createConfirmBound = $false
                $script:createConfirmValue = $null
                $script:updateConfirmBound = $false
                $script:updateConfirmValue = $null
                Mock Get-SnipeitAsset { return $null }
                Mock New-SnipeitAsset {
                    param($Confirm)
                    $script:createConfirmBound = $PSBoundParameters.ContainsKey('Confirm')
                    if ($script:createConfirmBound) {
                        $script:createConfirmValue = [bool]$Confirm
                    }
                    return [pscustomobject]@{ id = 10; asset_tag = 'TAG-C' }
                }

                $null = Sync-SnipeitAsset -asset_tag 'TAG-C' -model_id 1 -status_id 1 -Ensure Present -Session $script:testSession -Confirm:$false
                Should -Invoke New-SnipeitAsset -Times 1 -Exactly
                $script:createConfirmBound | Should -BeTrue
                $script:createConfirmValue | Should -BeFalse

                Mock Get-SnipeitAsset {
                    return [pscustomobject]@{ id = 10; asset_tag = 'TAG-U'; name = 'Old' }
                }
                Mock Set-SnipeitAsset {
                    param($Confirm)
                    $script:updateConfirmBound = $PSBoundParameters.ContainsKey('Confirm')
                    if ($script:updateConfirmBound) {
                        $script:updateConfirmValue = [bool]$Confirm
                    }
                    return [pscustomobject]@{ id = 10; asset_tag = 'TAG-U'; name = 'New' }
                }

                $null = Sync-SnipeitAsset -asset_tag 'TAG-U' -name 'New' -Ensure Present -Session $script:testSession -Confirm:$false
                Should -Invoke Set-SnipeitAsset -Times 1 -Exactly
                $script:updateConfirmBound | Should -BeTrue
                $script:updateConfirmValue | Should -BeFalse
            }
        }

        Context 'Invoke-SnipeitQuantityAdjustment multipart warning deduplication' {
            It 'Emits server warning status exactly once when uploading a receipt file' {
                $receipt = Join-Path $TestDrive 'warning-receipt.txt'
                [System.IO.File]::WriteAllText($receipt, 'receipt-bytes')

                Mock Invoke-RestMethod {
                    return [pscustomobject]@{
                        status   = 'warning'
                        messages = 'Stock adjusted with partial order warning.'
                        payload  = [pscustomobject]@{ id = 7; qty = 15 }
                    }
                }

                $warnings = @()
                $result = Invoke-SnipeitQuantityAdjustment -EntityType Component -resource_id 7 -amount 3 -note 'Received' -File $receipt -Session $script:testSession -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue
                $warnings.Count | Should -Be 1
                [string]$warnings[0] | Should -BeLike '*partial order warning*'
                $result.id | Should -Be 7
                $result.PSObject.TypeNames[0] | Should -Be 'SnipeitPS.Component'
            }
        }

        Context 'Positive quantity validation on component and consumable ownership actions' {
            It 'Rejects zero and negative assigned_qty on Set-SnipeitComponentOwner before transport' -ForEach @(
                @{ Qty = 0 }
                @{ Qty = -3 }
            ) {
                Mock Invoke-RestMethod { throw 'Should not invoke HTTP for invalid quantity' }
                { Set-SnipeitComponentOwner -id 1 -assigned_to 10 -assigned_qty $Qty -Session $script:testSession -Confirm:$false } | Should -Throw
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            }

            It 'Rejects zero and negative checkout_qty on Set-SnipeitConsumableOwner while allowing omitted checkout_qty' -ForEach @(
                @{ Qty = 0 }
                @{ Qty = -2 }
            ) {
                Mock Invoke-RestMethod { throw 'Should not invoke HTTP for invalid quantity' }
                { Set-SnipeitConsumableOwner -id 1 -assigned_to 10 -checkout_qty $Qty -Session $script:testSession -Confirm:$false } | Should -Throw
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            }

            It 'Still allows Set-SnipeitConsumableOwner without optional checkout_qty' {
                Mock Invoke-RestMethod {
                    if ([string]$Method -eq 'GET') { return [pscustomobject]@{ id = 1; archived = $false } }
                    return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 1 } }
                }
                { Set-SnipeitConsumableOwner -id 1 -assigned_to 10 -Session $script:testSession -Confirm:$false } | Should -Not -Throw
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'POST' }
            }

            It 'Rejects zero and negative checkin_qty on Reset-SnipeitComponentOwner before transport' -ForEach @(
                @{ Qty = 0 }
                @{ Qty = -1 }
            ) {
                Mock Invoke-RestMethod { throw 'Should not invoke HTTP for invalid quantity' }
                { Reset-SnipeitComponentOwner -id 15 -checkin_qty $Qty -Session $script:testSession -Confirm:$false } | Should -Throw
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            }
        }
    }
}
