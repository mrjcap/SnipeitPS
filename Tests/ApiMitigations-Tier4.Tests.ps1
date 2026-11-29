BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    $env:SNIPEITPS_DISABLE_LEGACY_ALIASES = '1'
    Import-Module (Join-Path $repoRoot 'SnipeitPS/SnipeitPS.psd1') -Force
    $script:t4Session = InModuleScope SnipeitPS {
        $sess = [SnipeitSession]::new('https://snipe.example.test', (ConvertTo-SecureString 'test-api-key' -AsPlainText -Force))
        $sess.ThrottleLimit = 0
        $sess
    }
    $script:t4RepoRoot = $repoRoot
}

Describe 'API Mitigations - Tier 4 partial guards, workarounds, and help' {
    Context '1. Set-SnipeitLocation clearing company_id on populated locations' {
        It 'blocks clearing -company_id $null when location has a company and linked counts' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Invoke-SnipeitMethod {
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{
                            id           = 12
                            company      = [pscustomobject]@{ id = 3; name = 'Acme' }
                            assets_count = 2
                            users_count  = 1
                        }
                    }
                    return [pscustomobject]@{ id = 12 }
                }

                { Set-SnipeitLocation -id 12 -company_id $null -Session $Sess -Confirm:$false } | Should -Throw '*assets_count=2*users_count=1*'
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'GET' -and $Route -like '*/locations/{id}' -and $PathParameter['id'] -eq 12 }
                Should -Invoke Invoke-SnipeitMethod -Times 0 -ParameterFilter { $Method -eq 'Patch' }
            }
        }

        It 'blocks clearing -company_id $null when location has child locations in children array' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Invoke-SnipeitMethod {
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{
                            id       = 14
                            company  = [pscustomobject]@{ id = 3; name = 'Acme' }
                            children = @([pscustomobject]@{ id = 15; name = 'Sub' })
                        }
                    }
                    return [pscustomobject]@{ id = 14 }
                }

                { Set-SnipeitLocation -id 14 -company_id $null -Session $Sess -Confirm:$false } | Should -Throw '*children=1*'
                Should -Invoke Invoke-SnipeitMethod -Times 0 -ParameterFilter { $Method -eq 'Patch' }
            }
        }

        It 'warns and proceeds with -Force when clearing -company_id $null on populated location' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Invoke-SnipeitMethod {
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{
                            id           = 12
                            company      = [pscustomobject]@{ id = 3 }
                            assets_count = 4
                        }
                    }
                    return [pscustomobject]@{ id = 12 }
                }

                $warnings = $null
                $null = Set-SnipeitLocation -id 12 -company_id $null -Force -Session $Sess -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue
                $warnings.Count | Should -BeGreaterThan 0
                ($warnings -join ' ') | Should -Match 'assets_count=4'
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter {
                    $Method -eq 'Patch' -and -not $Body.ContainsKey('Force') -and -not $Body.ContainsKey('SkipPreFlight')
                }
            }
        }

        It 'allows clearing -company_id $null on unpopulated location or when company is already null' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Invoke-SnipeitMethod {
                    if ($Method -eq 'GET' -and $Route -like '*/locations/{id}' -and $PathParameter['id'] -eq 16) {
                        return [pscustomobject]@{ id = 16; company = [pscustomobject]@{ id = 3 }; assets_count = 0; children = @() }
                    }
                    if ($Method -eq 'GET' -and $Route -like '*/locations/{id}' -and $PathParameter['id'] -eq 17) {
                        return [pscustomobject]@{ id = 17; company = $null; assets_count = 5 }
                    }
                    return [pscustomobject]@{ id = 16 }
                }

                $null = Set-SnipeitLocation -id 16 -company_id $null -Session $Sess -Confirm:$false
                $null = Set-SnipeitLocation -id 17 -company_id $null -Session $Sess -Confirm:$false
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly -ParameterFilter { $Method -eq 'Patch' }
            }
        }

        It 'skips pre-flight GET when -company_id is non-null, omitted, -SkipPreFlight, or -WhatIf' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Invoke-SnipeitMethod { return [pscustomobject]@{ id = 18 } }

                $null = Set-SnipeitLocation -id 18 -name 'North Wing' -Session $Sess -Confirm:$false
                $null = Set-SnipeitLocation -id 18 -company_id 2 -Session $Sess -Confirm:$false
                $null = Set-SnipeitLocation -id 18 -company_id $null -SkipPreFlight -Session $Sess -Confirm:$false
                $null = Set-SnipeitLocation -id 18 -company_id $null -Session $Sess -WhatIf

                Should -Invoke Invoke-SnipeitMethod -Times 0 -ParameterFilter { $Method -eq 'GET' }
                Should -Invoke Invoke-SnipeitMethod -Times 3 -Exactly -ParameterFilter { $Method -eq 'Patch' }
            }
        }
    }

    Context '2. Set-SnipeitUser pre-flight group ID existence validation' {
        It 'blocks update before PATCH when any requested group ID does not exist' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Get-SnipeitGroup {
                    return @(
                        [pscustomobject]@{ id = 1; name = 'Admins' }
                        [pscustomobject]@{ id = 2; name = 'Staff' }
                    )
                }
                Mock Invoke-SnipeitMethod { return [pscustomobject]@{ id = 5 } }

                { Set-SnipeitUser -id 5 -groups @(1, 99, 100) -Session $Sess -Confirm:$false } | Should -Throw '*99, 100*'
                Should -Invoke Get-SnipeitGroup -Times 1 -Exactly
                Should -Invoke Invoke-SnipeitMethod -Times 0
            }
        }

        It 'validates groups once across multiple user IDs and proceeds when all exist' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Get-SnipeitGroup {
                    return @(
                        [pscustomobject]@{ id = 1; name = 'Admins' }
                        [pscustomobject]@{ id = 3; name = 'Auditors' }
                    )
                }
                Mock Invoke-SnipeitMethod { return [pscustomobject]@{ id = 5 } }

                $null = Set-SnipeitUser -id 5, 6 -groups @(1, 3) -Session $Sess -Confirm:$false
                Should -Invoke Get-SnipeitGroup -Times 1 -Exactly
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly -ParameterFilter { $Method -eq 'Patch' }
            }
        }

        It 'skips Get-SnipeitGroup for empty -groups, -SkipPreFlight, and -WhatIf' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Get-SnipeitGroup { return @() }
                Mock Invoke-SnipeitMethod { return [pscustomobject]@{ id = 5 } }

                $null = Set-SnipeitUser -id 5 -groups @() -Session $Sess -Confirm:$false
                $null = Set-SnipeitUser -id 5 -groups @(99) -SkipPreFlight -Session $Sess -Confirm:$false
                $null = Set-SnipeitUser -id 5 -groups @(99) -Session $Sess -WhatIf

                Should -Invoke Get-SnipeitGroup -Times 0
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly -ParameterFilter { $Method -eq 'Patch' }
            }
        }
    }

    Context '3. New-SnipeitFile soft-deleted user upload guard' {
        BeforeAll {
            $script:t4TempFile = Join-Path ([System.IO.Path]::GetTempPath()) ("snipeitps-t4-" + [guid]::NewGuid().ToString('N') + '.txt')
            [System.IO.File]::WriteAllText($script:t4TempFile, 'hello')
        }

        AfterAll {
            if (Test-Path -LiteralPath $script:t4TempFile) {
                Remove-Item -LiteralPath $script:t4TempFile -Force
            }
        }

        It 'blocks uploading to a user whose GET record has deleted_at set' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session; FilePath = $script:t4TempFile } {
                Mock Invoke-SnipeitMethod {
                    return [pscustomobject]@{ id = 7; deleted_at = [pscustomobject]@{ datetime = '2026-01-01 00:00:00' } }
                }
                Mock Send-SnipeitMultipart { return [pscustomobject]@{ status = 'success'; payload = @(@{ id = 1 }) } }

                { New-SnipeitFile -EntityType 'users' -id 7 -File $FilePath -Session $Sess -Confirm:$false } | Should -Throw '*soft-deleted*'
                Should -Invoke Send-SnipeitMultipart -Times 0
            }
        }

        It 'blocks uploading when GET /users/{id} returns does-not-exist error' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session; FilePath = $script:t4TempFile } {
                Mock Invoke-SnipeitMethod {
                    Write-Error -Message 'User [8] does not exist' -ErrorId 'SnipeitApiError'
                }
                Mock Send-SnipeitMultipart { return [pscustomobject]@{ status = 'success'; payload = @(@{ id = 1 }) } }

                { New-SnipeitFile -EntityType 'users' -id 8 -File $FilePath -Session $Sess -Confirm:$false } | Should -Throw '*soft-deleted*'
                Should -Invoke Send-SnipeitMultipart -Times 0
            }
        }

        It 'rethrows HTTP 403 instead of misclassifying as trashed even with -Force' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session; FilePath = $script:t4TempFile } {
                Mock Invoke-SnipeitMethod {
                    $err = [System.Management.Automation.ErrorRecord]::new(
                        [System.Exception]::new('HTTP 403 error from Snipe-IT API: Forbidden'),
                        'SnipeitAuthError',
                        [System.Management.Automation.ErrorCategory]::AuthenticationError,
                        [pscustomobject]@{ StatusCode = 403 }
                    )
                    Write-Error -ErrorRecord $err
                }
                Mock Send-SnipeitMultipart { return [pscustomobject]@{ status = 'success'; payload = @(@{ id = 1 }) } }

                { New-SnipeitFile -EntityType 'users' -id 9 -File $FilePath -Force -Session $Sess -Confirm:$false } | Should -Throw '*403*'
                Should -Invoke Send-SnipeitMultipart -Times 0
            }
        }

        It 'warns and uploads when -Force is passed for a trashed user' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session; FilePath = $script:t4TempFile } {
                Mock Invoke-SnipeitMethod {
                    return [pscustomobject]@{ id = 7; deleted_at = '2026-01-01 00:00:00' }
                }
                Mock Send-SnipeitMultipart {
                    return [pscustomobject]@{ status = 'success'; payload = @([pscustomobject]@{ id = 42 }) }
                }

                $warnings = $null
                $res = New-SnipeitFile -EntityType 'users' -id 7 -File $FilePath -Force -Session $Sess -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue
                $res.status | Should -Be 'success'
                $warnings.Count | Should -BeGreaterThan 0
                ($warnings -join ' ') | Should -Match 'FMCS'
                Should -Invoke Send-SnipeitMultipart -Times 1 -Exactly
            }
        }

        It 'uploads normally for active user and skips pre-flight on -SkipPreFlight or -WhatIf' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session; FilePath = $script:t4TempFile } {
                Mock Invoke-SnipeitMethod {
                    return [pscustomobject]@{ id = 10; deleted_at = $null }
                }
                Mock Send-SnipeitMultipart {
                    return [pscustomobject]@{ status = 'success'; payload = @([pscustomobject]@{ id = 43 }) }
                }

                $null = New-SnipeitFile -EntityType 'users' -id 10 -File $FilePath -Session $Sess -Confirm:$false
                $null = New-SnipeitFile -EntityType 'users' -id 10 -File $FilePath -SkipPreFlight -Session $Sess -Confirm:$false
                $null = New-SnipeitFile -EntityType 'users' -id 10 -File $FilePath -Session $Sess -WhatIf

                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly
                Should -Invoke Send-SnipeitMultipart -Times 2 -Exactly
            }
        }
    }

    Context '4. New-SnipeitAccountRequest best-effort inactive license pre-flight' {
        It 'blocks requesting a disabled license when GET /licenses/{id} succeeds' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Invoke-SnipeitMethod {
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 50; disabled = $true }
                    }
                    return [pscustomobject]@{ status = 'success' }
                }

                { New-SnipeitAccountRequest -license_id 50 -Session $Sess -Confirm:$false } | Should -Throw '*inactive*'
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'GET' -and $Route -like '*/licenses/{id}' -and $PathParameter['id'] -eq 50 }
                Should -Invoke Invoke-SnipeitMethod -Times 0 -ParameterFilter { $Method -eq 'Post' }
            }
        }

        It 'proceeds cleanly when GET /licenses/{id} returns HTTP 403 for non-admin users' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Invoke-SnipeitMethod {
                    if ($Method -eq 'GET') {
                        $err = [System.Management.Automation.ErrorRecord]::new(
                            [System.Exception]::new('HTTP 403 error from Snipe-IT API: Forbidden'),
                            'SnipeitAuthError',
                            [System.Management.Automation.ErrorCategory]::AuthenticationError,
                            [pscustomobject]@{ StatusCode = 403 }
                        )
                        Write-Error -ErrorRecord $err
                        return
                    }
                    return [pscustomobject]@{ status = 'success' }
                }

                $res = New-SnipeitAccountRequest -license_id 51 -Session $Sess -Confirm:$false
                $res.status | Should -Be 'success'
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Post' }

                Mock Invoke-SnipeitMethod {
                    if ($Method -eq 'GET') {
                        throw 'HTTP 401 error from Snipe-IT API: Access denied'
                    }
                    return [pscustomobject]@{ status = 'success' }
                }
                $resLegacy = New-SnipeitAccountRequest -license_id 51 -Session $Sess -Confirm:$false
                $resLegacy.status | Should -Be 'success'
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly -ParameterFilter { $Method -eq 'Post' }
            }
        }

        It 'allows active license, skips GET on -SkipPreFlight, and makes zero calls on -WhatIf' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Invoke-SnipeitMethod {
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 52; disabled = $false }
                    }
                    return [pscustomobject]@{ status = 'success' }
                }

                $null = New-SnipeitAccountRequest -license_id 52 -Session $Sess -Confirm:$false
                $null = New-SnipeitAccountRequest -license_id 52 -SkipPreFlight -Session $Sess -Confirm:$false
                $null = New-SnipeitAccountRequest -license_id 52 -Session $Sess -WhatIf

                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'GET' }
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly -ParameterFilter { $Method -eq 'Post' }
            }
        }
    }

    Context '5. Set-SnipeitLicense retired seat warnings' {
        It 'warns when enabling -reassignable $true on a license with retired seats' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Get-SnipeitLicenseSeat {
                    return @(
                        [pscustomobject]@{ id = 1; disabled = $true; assigned_user = $null; assigned_asset = $null }
                        [pscustomobject]@{ id = 2; disabled = $false; assigned_user = $null; assigned_asset = $null }
                    )
                }
                Mock Invoke-SnipeitMethod { return [pscustomobject]@{ id = 20 } }

                $warnings = $null
                $null = Set-SnipeitLicense -id 20 -company_id 1 -reassignable $true -Session $Sess -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue
                $warnings.Count | Should -BeGreaterThan 0
                ($warnings -join ' ') | Should -Match 'unreassignable_seat'
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Patch' }
            }
        }

        It 'warns when shrinking -seats on a license with retired seats' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Get-SnipeitLicenseSeat {
                    return @(
                        [pscustomobject]@{ id = 1; disabled = $true; assigned_user = $null; assigned_asset = $null }
                        [pscustomobject]@{ id = 2; disabled = $true; assigned_user = $null; assigned_asset = $null }
                        [pscustomobject]@{ id = 3; disabled = $false; assigned_user = $null; assigned_asset = $null }
                    )
                }
                Mock Invoke-SnipeitMethod { return [pscustomobject]@{ id = 21 } }

                $warnings = $null
                $null = Set-SnipeitLicense -id 21 -company_id 1 -seats 2 -Session $Sess -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue
                $warnings.Count | Should -BeGreaterThan 0
                ($warnings -join ' ') | Should -Match 'laundering'
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Patch' }
            }
        }

        It 'does not warn when increasing -seats or when -SkipPreFlight or -WhatIf is used' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Get-SnipeitLicenseSeat {
                    return @(
                        [pscustomobject]@{ id = 1; disabled = $true; assigned_user = $null; assigned_asset = $null }
                        [pscustomobject]@{ id = 2; disabled = $false; assigned_user = $null; assigned_asset = $null }
                    )
                }
                Mock Invoke-SnipeitMethod { return [pscustomobject]@{ id = 22 } }

                $warnings = $null
                $null = Set-SnipeitLicense -id 22 -company_id 1 -seats 5 -Session $Sess -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue
                $warnings.Count | Should -Be 0

                $null = Set-SnipeitLicense -id 22 -company_id 1 -reassignable $true -SkipPreFlight -Session $Sess -Confirm:$false
                $null = Set-SnipeitLicense -id 22 -company_id 1 -reassignable $true -Session $Sess -WhatIf

                Should -Invoke Get-SnipeitLicenseSeat -Times 1 -Exactly
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly -ParameterFilter { $Method -eq 'Patch' }
            }
        }

        It 'does not claim retired seats when all seats are disabled due to an inactive parent license' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Get-SnipeitLicenseSeat {
                    return @(
                        [pscustomobject]@{ id = 1; disabled = $true; assigned_user = $null; assigned_asset = $null }
                        [pscustomobject]@{ id = 2; disabled = $true; assigned_user = $null; assigned_asset = $null }
                    )
                }
                Mock Invoke-SnipeitMethod {
                    if ($Method -eq 'GET') {
                        return [pscustomobject]@{ id = 23; disabled = $true }
                    }
                    return [pscustomobject]@{ id = 23 }
                }

                $warnings = $null
                $null = Set-SnipeitLicense -id 23 -company_id 1 -reassignable $true -Session $Sess -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue
                $warnings.Count | Should -Be 0
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'GET' -and $Route -like '*/licenses/{id}' }
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'Patch' }
            }
        }

        It 'warns and continues updating all IDs when advisory retired-seat lookup fails' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Get-SnipeitLicenseSeat { throw 'HTTP 403 Forbidden' }
                Mock Invoke-SnipeitMethod { return [pscustomobject]@{ id = 24 } }

                $warnings = $null
                $null = Set-SnipeitLicense -id 24, 25 -company_id 1 -reassignable $true -Session $Sess -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue
                $warnings.Count | Should -Be 2
                ($warnings -join ' ') | Should -Match 'Could not verify retired seat status'
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly -ParameterFilter { $Method -eq 'Patch' }
            }
        }
    }

    Context '6. Get-SnipeitCheckoutRequest HTTP 500 fallback for requestable.remaining' {
        It 'falls back to requested_at and sorts ascending client-side with null requestables last' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Invoke-SnipeitMethod {
                    if ($GetParameters['sort'] -eq 'requestable.remaining') {
                        $err = [System.Management.Automation.ErrorRecord]::new(
                            [System.Exception]::new('HTTP 500 error from Snipe-IT API: Server Error'),
                            'SnipeitTransportError',
                            [System.Management.Automation.ErrorCategory]::ConnectionError,
                            [pscustomobject]@{ StatusCode = 500 }
                        )
                        Write-Error -ErrorRecord $err
                        return
                    }
                    return @(
                        [pscustomobject]@{ request_id = 1; requestable = [pscustomobject]@{ remaining = 10 } }
                        [pscustomobject]@{ request_id = 2; requestable = $null }
                        [pscustomobject]@{ request_id = 3; requestable = [pscustomobject]@{ remaining = 2 } }
                        [pscustomobject]@{ request_id = 4; requestable = [pscustomobject]@{ remaining = 5 } }
                    )
                }

                $warnings = $null
                $rows = @(Get-SnipeitCheckoutRequest -sort 'requestable.remaining' -order asc -Session $Sess -WarningVariable warnings -WarningAction SilentlyContinue)
                $warnings.Count | Should -BeGreaterThan 0
                ($warnings -join ' ') | Should -Match 'HTTP 500'
                @($rows | ForEach-Object { $_.request_id }) | Should -Be @(3, 4, 1, 2)
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $GetParameters['sort'] -eq 'requested_at' -and $Paginate }
            }
        }

        It 'sorts descending client-side and applies offset and limit slicing' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Invoke-SnipeitMethod {
                    if ($GetParameters['sort'] -eq 'requestable.remaining') {
                        throw 'HTTP 500 Internal Server Error'
                    }
                    return @(
                        [pscustomobject]@{ request_id = 1; requestable = [pscustomobject]@{ remaining = 10 } }
                        [pscustomobject]@{ request_id = 2; requestable = $null }
                        [pscustomobject]@{ request_id = 3; requestable = [pscustomobject]@{ remaining = 2 } }
                        [pscustomobject]@{ request_id = 4; requestable = [pscustomobject]@{ remaining = 5 } }
                    )
                }

                $rows = @(Get-SnipeitCheckoutRequest -sort 'requestable.remaining' -order desc -offset 1 -limit 2 -Session $Sess -WarningAction SilentlyContinue)
                @($rows | ForEach-Object { $_.request_id }) | Should -Be @(4, 3)
            }
        }

        It 'does not fall back on non-500 errors or when -PreserveResponse is set' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Invoke-SnipeitMethod {
                    $err = [System.Management.Automation.ErrorRecord]::new(
                        [System.Exception]::new('HTTP 403 error from Snipe-IT API: Forbidden (not a Server error)'),
                        'SnipeitAuthError',
                        [System.Management.Automation.ErrorCategory]::AuthenticationError,
                        [pscustomobject]@{ StatusCode = 403 }
                    )
                    Write-Error -ErrorRecord $err
                }

                $errs = $null
                $null = Get-SnipeitCheckoutRequest -sort 'requestable.remaining' -Session $Sess -ErrorVariable errs -ErrorAction SilentlyContinue
                $errs.Count | Should -BeGreaterThan 0
                ($errs[-1].Exception.Message) | Should -Match '403'
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly

                { Get-SnipeitCheckoutRequest -sort 'requestable.remaining' -Session $Sess -ErrorAction Stop } | Should -Throw '*403*'
                Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly

                Mock Invoke-SnipeitMethod {
                    $err = [System.Management.Automation.ErrorRecord]::new(
                        [System.Exception]::new('HTTP 500 error from Snipe-IT API: Server Error'),
                        'SnipeitTransportError',
                        [System.Management.Automation.ErrorCategory]::ConnectionError,
                        [pscustomobject]@{ StatusCode = 500 }
                    )
                    Write-Error -ErrorRecord $err
                }
                $preserveErrs = $null
                $null = Get-SnipeitCheckoutRequest -sort 'requestable.remaining' -PreserveResponse -Session $Sess -ErrorVariable preserveErrs -ErrorAction SilentlyContinue
                $preserveErrs.Count | Should -BeGreaterThan 0
                Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $PreserveResponse }
            }
        }

        It 'streams successful -all requests without buffering subsequent pages' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                $script:streamedCount = 0
                Mock Invoke-SnipeitMethod {
                    $script:streamedCount++
                    [pscustomobject]@{ request_id = 101; requestable = [pscustomobject]@{ remaining = 1 } }
                    $script:streamedCount++
                    [pscustomobject]@{ request_id = 102; requestable = [pscustomobject]@{ remaining = 2 } }
                }

                $first = Get-SnipeitCheckoutRequest -sort 'requestable.remaining' -all -Session $Sess | Select-Object -First 1
                $first.request_id | Should -Be 101
                $script:streamedCount | Should -Be 1
            }
        }
    }

    Context '7. Remove-SnipeitKitItem HTTP 404 soft-deleted guidance' {
        It 'emits temporary-restore warning for Model on 404 while preserving the error' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Invoke-SnipeitMethod {
                    $err = [System.Management.Automation.ErrorRecord]::new(
                        [System.Exception]::new('Model does not exist.'),
                        'SnipeitApiError',
                        [System.Management.Automation.ErrorCategory]::InvalidData,
                        [pscustomobject]@{ status = 'error'; StatusCode = 404 }
                    )
                    Write-Error -ErrorRecord $err
                }

                $warnings = $null
                $errs = $null
                $null = Remove-SnipeitKitItem -kit_id 4 -ItemType Model -child_id 9 -Session $Sess -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue -ErrorVariable errs -ErrorAction SilentlyContinue
                $warnings.Count | Should -Be 1
                ($warnings -join ' ') | Should -Match 'restore it temporarily'
                $errs.Count | Should -Be 1
            }
        }

        It 'emits no-REST-restore-route warning for License on 404 while preserving the error' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Invoke-SnipeitMethod {
                    $err = [System.Management.Automation.ErrorRecord]::new(
                        [System.Exception]::new('License does not exist.'),
                        'SnipeitApiError',
                        [System.Management.Automation.ErrorCategory]::InvalidData,
                        [pscustomobject]@{ status = 'error'; StatusCode = 404 }
                    )
                    Write-Error -ErrorRecord $err
                }

                $warnings = $null
                $errs = $null
                $null = Remove-SnipeitKitItem -kit_id 5 -ItemType License -child_id 15 -Session $Sess -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue -ErrorVariable errs -ErrorAction SilentlyContinue
                $warnings.Count | Should -Be 1
                ($warnings -join ' ') | Should -Match 'no REST restore route'
                $errs.Count | Should -Be 1
            }
        }

        It 'does not emit 404 soft-deleted warning on HTTP 403 errors' {
            InModuleScope SnipeitPS -Parameters @{ Sess = $script:t4Session } {
                Mock Invoke-SnipeitMethod {
                    $err = [System.Management.Automation.ErrorRecord]::new(
                        [System.Exception]::new('HTTP 403 error from Snipe-IT API: Forbidden'),
                        'SnipeitAuthError',
                        [System.Management.Automation.ErrorCategory]::AuthenticationError,
                        [pscustomobject]@{ StatusCode = 403 }
                    )
                    Write-Error -ErrorRecord $err
                }

                $warnings = $null
                $errs = $null
                $null = Remove-SnipeitKitItem -kit_id 5 -ItemType Model -child_id 15 -Session $Sess -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue -ErrorVariable errs -ErrorAction SilentlyContinue
                $warnings.Count | Should -Be 0
                $errs.Count | Should -Be 1
            }
        }
    }

    Context '8. Operational help and compiled MAML documentation' {
        BeforeAll {
            $mamlXml = [xml]([System.IO.File]::ReadAllText((Join-Path $script:t4RepoRoot 'SnipeitPS/en-US/SnipeitPS-help.xml')))
            $script:t4Commands = @{}
            foreach ($node in $mamlXml.SelectNodes('//*[local-name()="command"]')) {
                $cmdName = $node.SelectSingleNode('./*[local-name()="details"]/*[local-name()="name"]').InnerText
                $script:t4Commands[$cmdName] = $node.OuterXml
            }
        }

        It 'documents license checkoutable seat calculation, checkout request 500 fallback, and kit 404 behavior' {
            $script:t4Commands['Get-SnipeitLicense'] | Should -Match 'user_can_checkout'
            $script:t4Commands['Get-SnipeitCheckoutRequest'] | Should -Match 'HTTP 500'
            $script:t4Commands['Remove-SnipeitKitItem'] | Should -Match 'HTTP 404'
        }

        It 'documents import slicing/retry behavior, maintenance note FMCS leak, low-stock and asset-note bugs' {
            $script:t4Commands['Invoke-SnipeitImport'] | Should -Match 'zero automatic HTTP retries'
            $script:t4Commands['Invoke-SnipeitImport'] | Should -Match '5-minute'
            $script:t4Commands['New-SnipeitAssetMaintenanceNote'] | Should -Match 'FMCS'
            $script:t4Commands['New-SnipeitAssetMaintenanceNote'] | Should -Match 'company_id'
            $script:t4Commands['Get-SnipeitLowStockItem'] | Should -Match 'percent reports 100'
            $script:t4Commands['Get-SnipeitAssetNote'] | Should -Match 'target_id'
        }

        It 'documents server RBAC bugs for Set-SnipeitModel, Set-SnipeitConsumable, and Restore-Snipeit*' {
            $script:t4Commands['Set-SnipeitModel'] | Should -Match 'models\.create'
            $script:t4Commands['Set-SnipeitConsumable'] | Should -Match 'consumables\.create'
            foreach ($restoreCmd in @(
                'Restore-SnipeitAsset',
                'Restore-SnipeitAccessory',
                'Restore-SnipeitComponent',
                'Restore-SnipeitConsumable',
                'Restore-SnipeitManufacturer',
                'Restore-SnipeitModel',
                'Restore-SnipeitUser'
            )) {
                $script:t4Commands[$restoreCmd] | Should -Match 'SnipePermissionsPolicy'
            }
        }
    }
}
