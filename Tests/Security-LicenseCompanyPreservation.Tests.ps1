BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Set-SnipeitLicense retired-seat detection accuracy and company_id preservation on override' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $script:licSession = [SnipeitSession]::new('https://contract.invalid', $key)
            $script:licSession.ThrottleLimit = 0
            $script:prevSkip = $env:SNIPEITPS_SKIP_PREFLIGHT
            $script:prevSeatGuard = $env:SNIPEITPS_SKIP_LICENSE_SEAT_GUARD
            $env:SNIPEITPS_SKIP_PREFLIGHT = $null
            $env:SNIPEITPS_SKIP_LICENSE_SEAT_GUARD = $null
            $script:patchBodies = [System.Collections.Generic.List[object]]::new()
        }

        AfterEach {
            $env:SNIPEITPS_SKIP_PREFLIGHT = $script:prevSkip
            $env:SNIPEITPS_SKIP_LICENSE_SEAT_GUARD = $script:prevSeatGuard
        }

        It 'Does not falsely block expired or terminated non-reassignable licenses with free_seats_count=0 and preserves company_id' -ForEach @(
            @{ CaseName = 'expired object date'; Extra = @{ expiration_date = [pscustomobject]@{ date = '2020-01-01'; formatted = '2020-01-01' } } }
            @{ CaseName = 'terminated string date'; Extra = @{ termination_date = '2020-06-01' } }
        ) {
            Mock Invoke-SnipeitMethod {
                param($Method, $Body)
                if ($Method -eq 'GET') {
                    $obj = @{
                        id               = 10
                        company          = [pscustomobject]@{ id = 3; name = 'Acme' }
                        reassignable     = $false
                        seats            = 5
                        remaining        = 3
                        free_seats_count = 0
                    }
                    foreach ($k in $Extra.Keys) { $obj[$k] = $Extra[$k] }
                    return [pscustomobject]$obj
                }
                $script:patchBodies.Add($Body)
                return [pscustomobject]@{ id = 10 }
            }

            $null = Set-SnipeitLicense -id 10 -seats 4 -Session $script:licSession -Confirm:$false
            $script:patchBodies.Count | Should -Be 1
            $script:patchBodies[0]['company_id'] | Should -Be 3
            $script:patchBodies[0]['seats'] | Should -Be 4
        }

        It 'Steers retired-seat override to SNIPEITPS_SKIP_LICENSE_SEAT_GUARD=1 and preserves company_id when overridden' {
            Mock Invoke-SnipeitMethod {
                param($Method, $Body)
                if ($Method -eq 'GET') {
                    return [pscustomobject]@{
                        id               = 11
                        company          = [pscustomobject]@{ id = 7; name = 'Globex' }
                        reassignable     = $false
                        seats            = 5
                        remaining        = 3
                        free_seats_count = 1
                        expiration_date  = [pscustomobject]@{ date = '2099-12-31' }
                    }
                }
                $script:patchBodies.Add($Body)
                return [pscustomobject]@{ id = 11 }
            }

            { Set-SnipeitLicense -id 11 -seats 4 -Session $script:licSession -Confirm:$false } |
            Should -Throw '*SNIPEITPS_SKIP_LICENSE_SEAT_GUARD=1*'
            $script:patchBodies.Count | Should -Be 0

            $env:SNIPEITPS_SKIP_LICENSE_SEAT_GUARD = '1'
            $null = Set-SnipeitLicense -id 11 -seats 4 -Session $script:licSession -Confirm:$false
            $script:patchBodies.Count | Should -Be 1
            $script:patchBodies[0]['company_id'] | Should -Be 7
            $script:patchBodies[0]['seats'] | Should -Be 4
        }

        It 'Blocks shrinking seats when reassignable is already true and retired seats exist via counters or seat listing' {
            Mock Invoke-SnipeitMethod {
                param($Method)
                if ($Method -eq 'GET') {
                    return [pscustomobject]@{
                        id               = 12
                        company          = [pscustomobject]@{ id = 2 }
                        reassignable     = $true
                        seats            = 5
                        remaining        = 3
                        free_seats_count = 3
                    }
                }
                throw 'PATCH must not execute when retired seats exist on reassignable license'
            }
            Mock Get-SnipeitLicenseSeat {
                return @(
                    [pscustomobject]@{ id = 1; assigned_user = $null; assigned_asset = $null; disabled = $true; user_can_checkout = $false }
                    [pscustomobject]@{ id = 2; assigned_user = $null; assigned_asset = $null; disabled = $false; user_can_checkout = $true }
                )
            }

            { Set-SnipeitLicense -id 12 -seats 4 -Session $script:licSession -Confirm:$false } |
            Should -Throw '*retired seat*SNIPEITPS_SKIP_LICENSE_SEAT_GUARD=1*'
            Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'Patch' }
        }

        It 'Fails closed when pre-flight company object lacks a valid numeric id instead of clearing company_id' {
            Mock Invoke-SnipeitMethod {
                param($Method)
                if ($Method -eq 'GET') {
                    return [pscustomobject]@{ id = 13; company = [pscustomobject]@{ name = 'PartialWithoutId' } }
                }
                throw 'PATCH must not execute when company.id is missing'
            }

            $errs = @()
            $null = Set-SnipeitLicense -id 13 -name 'Rename' -Session $script:licSession -Confirm:$false -ErrorVariable errs -ErrorAction SilentlyContinue
            $errs.Count | Should -Be 1
            $errs[0].Exception.Message | Should -Match "without a valid numeric 'id'"
            Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'Patch' }
        }

        It 'Warns when SNIPEITPS_SKIP_PREFLIGHT=1 is used without explicit -company_id' {
            $env:SNIPEITPS_SKIP_PREFLIGHT = '1'
            Mock Invoke-SnipeitMethod {
                param($Method, $Body)
                $script:patchBodies.Add($Body)
                return [pscustomobject]@{ id = 14 }
            }

            $warnings = $null
            $null = Set-SnipeitLicense -id 14 -name 'SkipPreflight' -Session $script:licSession -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue
            @($warnings).Count | Should -Be 1
            ($warnings -join ' ') | Should -Match 'SNIPEITPS_SKIP_LICENSE_SEAT_GUARD=1'
            $script:patchBodies.Count | Should -Be 1
        }
    }
}
