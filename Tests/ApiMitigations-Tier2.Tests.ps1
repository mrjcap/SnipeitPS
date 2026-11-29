BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Tier 2 GET-before-PATCH company_id preservation and qty floor guard' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $script:t2Session = [SnipeitSession]::new('https://tier2.invalid', $key)
            $script:t2Session.ThrottleLimit = 0
            $script:t2Calls = [System.Collections.Generic.List[object]]::new()
            Mock Invoke-RestMethod {
                param($Uri, $Method, $Body)
                $json = if ($Body) { [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json } else { $null }
                $script:t2Calls.Add([pscustomobject]@{
                    Uri    = [string]$Uri
                    Method = [string]$Method
                    Json   = $json
                })
                if ($Method -eq 'GET') {
                    if ($Uri -match '/(accessories|components|consumables|licenses|departments)/(\d+)$') {
                        $idVal = [int]$Matches[2]
                        return [pscustomobject]@{
                            id        = $idVal
                            company   = [pscustomobject]@{ id = ($idVal * 10); name = "Company $idVal" }
                            qty       = 10
                            remaining = 4
                        }
                    }
                }
                [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 1 } }
            }
        }

        Context 'Preserves existing company_id when omitted on PATCH for <Command>' -ForEach @(
            @{ Command = 'Set-SnipeitAccessory'; Leaf = 'accessories' }
            @{ Command = 'Set-SnipeitComponent'; Leaf = 'components' }
            @{ Command = 'Set-SnipeitConsumable'; Leaf = 'consumables' }
            @{ Command = 'Set-SnipeitLicense'; Leaf = 'licenses' }
            @{ Command = 'Set-SnipeitDepartment'; Leaf = 'departments' }
        ) {
            It 'Performs GET then sends preserved company_id per record without cross-ID leakage' {
                & $Command -id 2, 3 -name 'Renamed Item' -Session $script:t2Session -Confirm:$false | Out-Null
                $script:t2Calls.Count | Should -Be 4
                $script:t2Calls[0].Method | Should -Be 'GET'
                $script:t2Calls[0].Uri | Should -Be "https://tier2.invalid/api/v1/$Leaf/2"
                $script:t2Calls[1].Method | Should -Be 'Patch'
                $script:t2Calls[1].Json.company_id | Should -Be 20
                $script:t2Calls[2].Method | Should -Be 'GET'
                $script:t2Calls[2].Uri | Should -Be "https://tier2.invalid/api/v1/$Leaf/3"
                $script:t2Calls[3].Method | Should -Be 'Patch'
                $script:t2Calls[3].Json.company_id | Should -Be 30
            }

            It 'Skips pre-flight GET when -company_id is explicitly provided or -SkipPreFlight is set or RequestType is Put' {
                & $Command -id 2 -name 'Explicit' -company_id 99 -Session $script:t2Session -Confirm:$false | Out-Null
                & $Command -id 2 -name 'Skipped' -SkipPreFlight -Session $script:t2Session -Confirm:$false | Out-Null
                & $Command -id 2 -name 'FullPut' -RequestType Put -Session $script:t2Session -Confirm:$false | Out-Null

                $script:t2Calls.Count | Should -Be 3
                $script:t2Calls[0].Method | Should -Be 'Patch'
                $script:t2Calls[0].Json.company_id | Should -Be 99
                $script:t2Calls[1].Method | Should -Be 'Patch'
                $script:t2Calls[1].Json.PSObject.Properties.Name | Should -Not -Contain 'company_id'
                $script:t2Calls[1].Json.PSObject.Properties.Name | Should -Not -Contain 'SkipPreFlight'
                $script:t2Calls[2].Method | Should -Be 'Put'
            }

            It 'Omits company_id when current record has null company' {
                Mock Invoke-RestMethod {
                    param($Uri, $Method, $Body)
                    $json = if ($Body) { [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json } else { $null }
                    $script:t2Calls.Add([pscustomobject]@{ Uri = [string]$Uri; Method = [string]$Method; Json = $json })
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 5; company = $null }
                    }
                    [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 5 } }
                }

                & $Command -id 5 -name 'Floater' -Session $script:t2Session -Confirm:$false | Out-Null
                $script:t2Calls.Count | Should -Be 2
                $script:t2Calls[1].Json.PSObject.Properties.Name | Should -Not -Contain 'company_id'
            }

            It 'Fails closed without PATCH when pre-flight lookup returns wrong ID or fails' {
                Mock Invoke-RestMethod {
                    param($Uri, $Method)
                    $script:t2Calls.Add([pscustomobject]@{ Uri = [string]$Uri; Method = [string]$Method })
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 999 }
                    }
                    throw 'PATCH must not execute'
                }

                { & $Command -id 5 -name 'Mismatch' -Session $script:t2Session -Confirm:$false -ErrorAction Stop } | Should -Throw '*pre-flight lookup*'
                $script:t2Calls.Count | Should -Be 1
                $script:t2Calls[0].Method | Should -Be 'GET'
            }

            It 'Still skips PATCH under -ErrorAction SilentlyContinue when pre-flight fails and continues multi-ID batches' {
                Mock Invoke-RestMethod {
                    param($Uri, $Method, $Body)
                    $parsed = if ($Body) { [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json } else { $null }
                    $script:t2Calls.Add([pscustomobject]@{ Uri = [string]$Uri; Method = [string]$Method; Json = $parsed })
                    if ($Method -eq 'GET') {
                        if ([string]$Uri -match '/999$') {
                            return [pscustomobject]@{ id = 0 }
                        }
                        if ([string]$Uri -match '/(\d+)$') {
                            $itemId = [int]$Matches[1]
                            return [pscustomobject]@{ id = $itemId; company = [pscustomobject]@{ id = ($itemId * 10) }; qty = 10; remaining = 4 }
                        }
                    }
                    return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 1 } }
                }

                $errs = $null
                & $Command -id 1, 999, 2 -name 'Batch' -Session $script:t2Session -Confirm:$false -ErrorVariable errs -ErrorAction SilentlyContinue | Out-Null
                $errs.Count | Should -BeGreaterThan 0
                $patchCalls = @($script:t2Calls | Where-Object { $_.Method -eq 'Patch' })
                $patchCalls.Count | Should -Be 2
                $patchCalls[0].Uri | Should -Match '/1$'
                $patchCalls[1].Uri | Should -Match '/2$'
            }

            It 'Performs zero HTTP calls under -WhatIf' {
                & $Command -id 5 -name 'DryRun' -Session $script:t2Session -WhatIf
                $script:t2Calls.Count | Should -Be 0
            }
        }

        Context 'Piggybacks checked-out quantity floor validation on <Command>' -ForEach @(
            @{ Command = 'Set-SnipeitAccessory' }
            @{ Command = 'Set-SnipeitComponent' }
            @{ Command = 'Set-SnipeitConsumable' }
        ) {
            It 'Blocks PATCH before sending metadata when qty is below checked-out count' {
                { & $Command -id 2 -name 'Updated Name' -qty 5 -Session $script:t2Session -Confirm:$false -ErrorAction Stop } | Should -Throw '*checked out*'
                $script:t2Calls.Count | Should -Be 1
                $script:t2Calls[0].Method | Should -Be 'GET'

                $script:t2Calls.Clear()
                $errs = $null
                & $Command -id 2 -name 'Updated Name' -qty 5 -Session $script:t2Session -Confirm:$false -ErrorVariable errs -ErrorAction SilentlyContinue | Out-Null
                $errs.Count | Should -BeGreaterThan 0
                $script:t2Calls.Count | Should -Be 1
                $script:t2Calls[0].Method | Should -Be 'GET'
            }

            It 'Allows PATCH when qty equals checked-out count and preserves company_id' {
                & $Command -id 2 -name 'Updated Name' -qty 6 -Session $script:t2Session -Confirm:$false | Out-Null
                $script:t2Calls.Count | Should -Be 2
                $script:t2Calls[1].Method | Should -Be 'Patch'
                $script:t2Calls[1].Json.qty | Should -Be 6
                $script:t2Calls[1].Json.company_id | Should -Be 20
            }

            It 'Enforces checked-out floor even when explicit -company_id is supplied without overwriting company_id' {
                { & $Command -id 2 -company_id 99 -qty 5 -Session $script:t2Session -Confirm:$false -ErrorAction Stop } | Should -Throw '*checked out*'
                $script:t2Calls.Count | Should -Be 1
                $script:t2Calls[0].Method | Should -Be 'GET'

                $script:t2Calls.Clear()
                & $Command -id 2 -company_id 99 -qty 6 -Session $script:t2Session -Confirm:$false | Out-Null
                $script:t2Calls.Count | Should -Be 2
                $script:t2Calls[1].Method | Should -Be 'Patch'
                $script:t2Calls[1].Json.qty | Should -Be 6
                $script:t2Calls[1].Json.company_id | Should -Be 99
            }

            It 'Falls back to remaining_qty when remaining is absent and preserves remaining = 0' {
                Mock Invoke-RestMethod {
                    param($Uri, $Method, $Body)
                    $parsed = if ($Body) { [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json } else { $null }
                    $script:t2Calls.Add([pscustomobject]@{ Uri = [string]$Uri; Method = [string]$Method; Json = $parsed })
                    if ($Method -eq 'GET') {
                        if ([string]$Uri -match '/3$') {
                            return [pscustomobject]@{ id = 3; company = [pscustomobject]@{ id = 30 }; qty = 10; remaining_qty = 4 }
                        }
                        return [pscustomobject]@{ id = 4; company = [pscustomobject]@{ id = 40 }; qty = 5; remaining = 0; remaining_qty = 5 }
                    }
                    return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 3 } }
                }

                { & $Command -id 3 -qty 5 -Session $script:t2Session -Confirm:$false -ErrorAction Stop } | Should -Throw '*6 unit*'
                { & $Command -id 4 -qty 4 -Session $script:t2Session -Confirm:$false -ErrorAction Stop } | Should -Throw '*5 unit*'
                @($script:t2Calls | Where-Object { $_.Method -eq 'Patch' }).Count | Should -Be 0
            }
        }
    }
}
