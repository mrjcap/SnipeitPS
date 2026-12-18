BeforeAll {
    $script:repositoryRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $script:repositoryRoot 'SnipeitPS/SnipeitPS.psd1') -Force
}

Describe 'Hot-path acceleration parity and edge cases' {
    Context 'Accelerator ON vs pure PowerShell fallback parity' {
        It 'Produces identical ConvertTo-GetParameter output with accelerator ON and OFF' {
            InModuleScope 'SnipeitPS' {
                $savedEnabled = $script:SnipeitAcceleratorEnabled
                try {
                    $null = Get-SnipeitFastRuntime -Force
                    $sample = [ordered]@{
                        limit     = 500
                        offset    = 0
                        active    = $true
                        archived  = $false
                        search    = 'laptop 14" & dock'
                        ratio     = 1.5
                        model_id  = @(1, 2, $null, 3)
                        ignored   = $null
                    }

                    $script:SnipeitAcceleratorEnabled = $true
                    $fastResult = ConvertTo-GetParameter $sample

                    $script:SnipeitAcceleratorEnabled = $false
                    $fallbackResult = ConvertTo-GetParameter $sample

                    $fastResult | Should -Be $fallbackResult
                    $fastResult | Should -Match 'limit=500'
                    $fastResult | Should -Match 'active=true'
                    $fastResult | Should -Match 'archived=false'
                    $fastResult | Should -Match 'ratio=1\.5'
                    $fastResult | Should -Match 'model_id%5B%5D=1'
                    $fastResult | Should -Match 'model_id%5B%5D=3'
                    $fastResult | Should -Not -Match 'ignored='
                }
                finally {
                    $script:SnipeitAcceleratorEnabled = $savedEnabled
                }
            }
        }

        It 'Matches completion results across wildcards, schemas, and tenant credentials with accelerator ON and OFF' {
            InModuleScope 'SnipeitPS' {
                $prevDisable = [System.Environment]::GetEnvironmentVariable('SNIPEITPS_DISABLE_ACCELERATOR')
                try {
                    $null = Get-SnipeitFastRuntime -Force
                    $secA = [System.Security.SecureString]::new()
                    foreach ($ch in 'accel-tenant-a'.ToCharArray()) { $secA.AppendChar($ch) }
                    $secA.MakeReadOnly()
                    $secB = [System.Security.SecureString]::new()
                    foreach ($ch in 'accel-tenant-b'.ToCharArray()) { $secB.AppendChar($ch) }
                    $secB.MakeReadOnly()
                    $sessA = [SnipeitSession]::new('https://accel-a.invalid', $secA)
                    $sessB = [SnipeitSession]::new('https://accel-a.invalid', $secB)

                    $usersA = @(
                        [pscustomobject]@{ id = 10; name = 'Alice Admin'; username = 'aadmin' },
                        [pscustomobject]@{ id = 20; name = 'Bob Builder'; username = 'bbuild' },
                        @{ id = 30; name = 'Charlie [Ops]'; username = 'cops' }
                    )
                    $usersB = @(
                        [pscustomobject]@{ id = 99; name = 'TenantB Secret'; username = 'tsecret' }
                    )

                    [SnipeitCache]::Clear()
                    [SnipeitCompleterHelper]::ClearCaches()
                    [System.Environment]::SetEnvironmentVariable('SNIPEITPS_DISABLE_ACCELERATOR', $null)

                    $resAOn = @([SnipeitCompleterHelper]::Complete('TestUsers', 300, { param($s) $usersA }, 'bbuild', [SnipeitCompleterHelper]::UserExtraFilter, [SnipeitCompleterHelper]::UserLabelBuilder, @{ Session = $sessA }))
                    $resBOn = @([SnipeitCompleterHelper]::Complete('TestUsers', 300, { param($s) $usersB }, '', [SnipeitCompleterHelper]::UserExtraFilter, [SnipeitCompleterHelper]::UserLabelBuilder, @{ Session = $sessB }))
                    $wildOn = @([SnipeitCompleterHelper]::Complete('TestUsers', 300, { param($s) $usersA }, 'a*min', [SnipeitCompleterHelper]::UserExtraFilter, [SnipeitCompleterHelper]::UserLabelBuilder, @{ Session = $sessA }))

                    [System.Environment]::SetEnvironmentVariable('SNIPEITPS_DISABLE_ACCELERATOR', '1')
                    $resAOff = @([SnipeitCompleterHelper]::Complete('TestUsers', 300, { param($s) $usersA }, 'bbuild', [SnipeitCompleterHelper]::UserExtraFilter, [SnipeitCompleterHelper]::UserLabelBuilder, @{ Session = $sessA }))
                    $wildOff = @([SnipeitCompleterHelper]::Complete('TestUsers', 300, { param($s) $usersA }, 'a*min', [SnipeitCompleterHelper]::UserExtraFilter, [SnipeitCompleterHelper]::UserLabelBuilder, @{ Session = $sessA }))

                    $resAOn.Count | Should -Be 1
                    $resAOn[0].CompletionText | Should -Be '20'
                    $resAOn[0].ListItemText | Should -Be '20 (Bob Builder (bbuild))'
                    $resAOff.Count | Should -Be 1
                    $resAOff[0].ListItemText | Should -Be $resAOn[0].ListItemText

                    $wildOn.Count | Should -Be 1
                    $wildOn[0].CompletionText | Should -Be '10'
                    $wildOff.Count | Should -Be 1
                    $wildOff[0].CompletionText | Should -Be '10'

                    $resBOn.Count | Should -Be 1
                    $resBOn[0].CompletionText | Should -Be '99'
                    $resBOn[0].ListItemText | Should -BeLike '*TenantB Secret*'
                }
                finally {
                    [System.Environment]::SetEnvironmentVariable('SNIPEITPS_DISABLE_ACCELERATOR', $prevDisable)
                    [SnipeitCache]::Clear()
                    [SnipeitCompleterHelper]::ClearCaches()
                }
            }
        }

        It 'Preserves exact case-sensitive custom field drift detection across accelerator ON and OFF' {
            InModuleScope 'SnipeitPS' {
                $savedEnabled = $script:SnipeitAcceleratorEnabled
                try {
                    $null = Get-SnipeitFastRuntime -Force
                    $sec = [System.Security.SecureString]::new()
                    foreach ($ch in 'sync-accel-key'.ToCharArray()) { $sec.AppendChar($ch) }
                    $sec.MakeReadOnly()
                    $sess = [SnipeitSession]::new('https://sync-accel.invalid', $sec)
                    $sess.ThrottleLimit = 0

                    $script:existingCfAsset = [pscustomobject]@{
                        id            = 7
                        asset_tag     = 'TAG-7'
                        name          = 'Node-7'
                        custom_fields = [pscustomobject]@{
                            'Rack Slot' = [pscustomobject]@{ field = '_snipeit_rack_1'; value = 'R1-U4' }
                            'Owner Tag' = [pscustomobject]@{ field = '_snipeit_owner_2'; value = 'TeamA' }
                        }
                    }

                    $script:patchCount = 0
                    Mock Invoke-RestMethod {
                        param($Method)
                        if ($Method -eq 'GET') { return $script:existingCfAsset }
                        $script:patchCount++
                        return [pscustomobject]@{ status = 'success'; payload = $script:existingCfAsset }
                    }

                    foreach ($accelState in @($true, $false)) {
                        $script:SnipeitAcceleratorEnabled = $accelState
                        $script:patchCount = 0

                        $null = Sync-SnipeitAsset -asset_tag 'TAG-7' -customfields @{ '_snipeit_rack_1' = 'R1-U4'; '_snipeit_owner_2' = 'TeamA' } -Session $sess -Confirm:$false
                        $script:patchCount | Should -Be 0

                        $null = Sync-SnipeitAsset -asset_tag 'TAG-7' -customfields @{ '_snipeit_rack_1' = 'r1-u4'; '_snipeit_owner_2' = 'TeamA' } -Session $sess -Confirm:$false
                        $script:patchCount | Should -Be 1
                    }
                }
                finally {
                    $script:SnipeitAcceleratorEnabled = $savedEnabled
                }
            }
        }

        It 'Caches valid base URLs while rejecting invalid URLs with the requested ParameterName' {
            InModuleScope 'SnipeitPS' {
                $first = Resolve-SnipeitValidatedBaseUrl -Url 'https://cache-url.invalid/sub/' -ParameterName 'UrlA'
                $second = Resolve-SnipeitValidatedBaseUrl -Url 'https://cache-url.invalid/sub/' -ParameterName 'UrlB'
                $first.Url | Should -Be 'https://cache-url.invalid/sub'
                $second.Url | Should -Be 'https://cache-url.invalid/sub'
                [object]::ReferenceEquals($first, $second) | Should -BeTrue

                $thrown = $null
                try {
                    $null = Resolve-SnipeitValidatedBaseUrl -Url 'http://insecure.invalid' -ParameterName 'CustomParam'
                }
                catch [System.ArgumentException] {
                    $thrown = $_
                }
                $thrown | Should -Not -BeNullOrEmpty
                $thrown.Exception.ParamName | Should -Be 'CustomParam'
            }
        }

        It 'Rejects non-object continuation rows in Invoke-SnipeitMethod with accelerator ON and OFF' {
            InModuleScope 'SnipeitPS' {
                $savedEnabled = $script:SnipeitAcceleratorEnabled
                try {
                    $null = Get-SnipeitFastRuntime -Force
                    $sec = [System.Security.SecureString]::new()
                    foreach ($ch in 'cont-accel-key'.ToCharArray()) { $sec.AppendChar($ch) }
                    $sec.MakeReadOnly()
                    $sess = [SnipeitSession]::new('https://cont-accel.invalid', $sec)
                    $sess.ThrottleLimit = 0

                    Mock Invoke-RestMethod {
                        param($Uri)
                        if ([string]$Uri -match 'offset=1') {
                            return [pscustomobject]@{ total = 2; rows = @('not-an-object') }
                        }
                        return [pscustomobject]@{ total = 2; rows = @([pscustomobject]@{ id = 1 }) }
                    }

                    foreach ($accelState in @($true, $false)) {
                        $script:SnipeitAcceleratorEnabled = $accelState
                        { Invoke-SnipeitMethod -Route '/api/v1/hardware' -Method GET -GetParameters @{ limit = 1 } -Paginate -Session $sess } |
                            Should -Throw '*not an object*'
                    }
                }
                finally {
                    $script:SnipeitAcceleratorEnabled = $savedEnabled
                }
            }
        }
    }
}
