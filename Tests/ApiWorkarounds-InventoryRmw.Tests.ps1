BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Snipe-IT API Tier 2 inventory and department RMW mitigations' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $script:rmwSession = [SnipeitSession]::new('https://contract.invalid', $key)
            $script:rmwSession.ThrottleLimit = 0
            $script:prevSkip = $env:SNIPEITPS_SKIP_PREFLIGHT
            $env:SNIPEITPS_SKIP_PREFLIGHT = $null
            $script:calls = [System.Collections.Generic.List[object]]::new()
            Mock Invoke-RestMethod { throw "Unexpected Invoke-RestMethod call: $Method $Uri" }
            Mock Invoke-WebRequest { throw "Unexpected Invoke-WebRequest call: $Method $Uri" }
        }

        AfterEach {
            $env:SNIPEITPS_SKIP_PREFLIGHT = $script:prevSkip
        }

        Context 'Company preservation on partial PATCH' {
            It '<Command> hydrates omitted company_id from GET and preserves explicit company_id without GET' -ForEach @(
                @{ Command = 'Set-SnipeitAccessory'; Leaf = 'accessories'; Name = 'USB Hub' }
                @{ Command = 'Set-SnipeitComponent'; Leaf = 'components'; Name = 'DIMM 32GB' }
                @{ Command = 'Set-SnipeitConsumable'; Leaf = 'consumables'; Name = 'Toner' }
                @{ Command = 'Set-SnipeitDepartment'; Leaf = 'departments'; Name = 'Platform' }
            ) {
                Mock Invoke-RestMethod {
                    param($Uri, $Method, $Body)
                    $parsed = if ($Body) { [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json } else { $null }
                    $script:calls.Add([pscustomobject]@{ Uri = [string]$Uri; Method = [string]$Method; Body = $parsed })
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 7; company = [pscustomobject]@{ id = 12; name = 'Acme' } }
                    }
                    return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 7 } }
                }

                & $Command -id 7 -name $Name -Session $script:rmwSession -Confirm:$false | Out-Null
                $script:calls.Count | Should -Be 2
                $script:calls[0].Method | Should -Be 'GET'
                $script:calls[0].Uri | Should -Be "https://contract.invalid/api/v1/$Leaf/7"
                $script:calls[1].Method | Should -Be 'PATCH'
                $script:calls[1].Body.company_id | Should -Be 12

                $script:calls.Clear()
                & $Command -id 7 -name $Name -company_id $null -Session $script:rmwSession -Confirm:$false | Out-Null
                $script:calls.Count | Should -Be 1
                $script:calls[0].Method | Should -Be 'PATCH'
                $script:calls[0].Body.PSObject.Properties.Name | Should -Contain 'company_id'
                ($null -eq $script:calls[0].Body.company_id) | Should -BeTrue
            }

            It 'Fails closed without mutating when GET response omits company property' {
                Mock Invoke-RestMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 7 } }
                    throw 'PATCH must not run when company property is absent'
                }

                Set-SnipeitDepartment -id 7 -name 'Ops' -Session $script:rmwSession -Confirm:$false -ErrorAction SilentlyContinue
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'PATCH' }
            }

            It 'Honors SNIPEITPS_SKIP_PREFLIGHT=1 escape hatch for zero-GET updates' {
                $env:SNIPEITPS_SKIP_PREFLIGHT = '1'
                Mock Invoke-RestMethod {
                    param($Method)
                    if ($Method -eq 'GET') { throw 'GET must be skipped' }
                    return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 7 } }
                }

                $res = Set-SnipeitAccessory -id 7 -name 'Mouse' -Session $script:rmwSession -Confirm:$false
                $res.id | Should -Be 7
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'PATCH' }
            }
        }

        Context 'Non-atomic qty < inUse pre-check on inventory PATCH' {
            It 'Blocks Accessory PATCH when requested qty is below checkouts_count' {
                Mock Invoke-RestMethod {
                    param($Method)
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 5; company = $null; checkouts_count = 4 }
                    }
                    throw 'PATCH must not run when qty < checkouts_count'
                }

                { Set-SnipeitAccessory -id 5 -name 'Dock' -qty 2 -Session $script:rmwSession -Confirm:$false } | Should -Throw '*checked-out*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'PATCH' }
            }

            It 'Blocks Component PATCH when requested qty is below qty minus remaining' {
                Mock Invoke-RestMethod {
                    param($Method)
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 5; company = $null; qty = 10; remaining = 3 }
                    }
                    throw 'PATCH must not run when qty < inUse'
                }

                { Set-SnipeitComponent -id 5 -name 'SSD' -qty 5 -Session $script:rmwSession -Confirm:$false } | Should -Throw '*checked-out*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'PATCH' }
            }

            It 'Blocks Consumable PATCH when requested qty is below in-use count derived from qty minus remaining or checked_out' {
                Mock Invoke-RestMethod {
                    param($Method)
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 5; company = $null; qty = 10; remaining = 4 }
                    }
                    return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 5 } }
                }

                { Set-SnipeitConsumable -id 5 -name 'Paper' -qty 4 -Session $script:rmwSession -Confirm:$false } | Should -Throw '*checked-out*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'PATCH' }

                $ok = Set-SnipeitConsumable -id 5 -name 'Paper' -qty 6 -Session $script:rmwSession -Confirm:$false
                $ok.id | Should -Be 5
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'PATCH' }
            }
        }

        Context 'Component zero-stock and Consumable >99999 bricking prevention' {
            It 'Rejects Component qty 0 and Consumable qty 100000 before HTTP' {
                { New-SnipeitComponent -name 'RAM' -category_id 1 -qty 0 -Session $script:rmwSession -Confirm:$false } | Should -Throw
                { Set-SnipeitComponent -id 1 -qty 0 -Session $script:rmwSession -Confirm:$false } | Should -Throw
                { New-SnipeitConsumable -name 'Ink' -category_id 1 -qty 100000 -Session $script:rmwSession -Confirm:$false } | Should -Throw
                { Set-SnipeitConsumable -id 1 -qty 100000 -Session $script:rmwSession -Confirm:$false } | Should -Throw
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            }

            It 'Rejects whitespace-only note and Consumable amount > 99999 in Invoke-SnipeitQuantityAdjustment before HTTP' {
                { Invoke-SnipeitQuantityAdjustment -EntityType Accessory -resource_id 1 -amount 1 -note '   ' -Session $script:rmwSession -Confirm:$false } | Should -Throw
                { Invoke-SnipeitQuantityAdjustment -EntityType Consumable -resource_id 1 -amount 100000 -note 'Bulk' -Session $script:rmwSession -Confirm:$false } | Should -Throw
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            }

            It 'Blocks negative Component adjustment that would drop stock to 0' {
                Mock Invoke-RestMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 3; qty = 2; remaining = 2 } }
                    throw 'POST adjust-quantity must not execute'
                }

                { Invoke-SnipeitQuantityAdjustment -EntityType Component -resource_id 3 -amount -2 -note 'Recount' -Session $script:rmwSession -Confirm:$false } | Should -Throw '*minimum 1*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' }
            }

            It 'Blocks positive Consumable adjustment that would exceed 99999' {
                Mock Invoke-RestMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 4; qty = 99995 } }
                    throw 'POST adjust-quantity must not execute'
                }

                { Invoke-SnipeitQuantityAdjustment -EntityType Consumable -resource_id 4 -amount 5 -note 'Restock' -Session $script:rmwSession -Confirm:$false } | Should -Throw '*99999*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' }
            }

            It 'Blocks Remove-SnipeitComponent when stock is already 0' {
                Mock Invoke-RestMethod {
                    param($Method)
                    if ($Method -eq 'GET') { return [pscustomobject]@{ id = 8; qty = 0 } }
                    throw 'DELETE must not execute on qty 0 component'
                }

                { Remove-SnipeitComponent -id 8 -Session $script:rmwSession -Confirm:$false } | Should -Throw '*stock 0*'
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'DELETE' }
            }
        }
    }
}