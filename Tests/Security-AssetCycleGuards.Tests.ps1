BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

BeforeAll {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Asset assignment cycle guard completeness' {
    InModuleScope SnipeitPS {
        BeforeAll {
            function ConvertTo-TestSecureSecret {
                param([string]$Value)
                $sec = [System.Security.SecureString]::new()
                foreach ($ch in $Value.ToCharArray()) { $sec.AppendChar($ch) }
                $sec.MakeReadOnly()
                return $sec
            }
        }

        BeforeEach {
            $key = ConvertTo-TestSecureSecret 'test-only-key'
            $script:cycSession = [SnipeitSession]::new('https://contract.invalid', $key)
            $script:cycSession.ThrottleLimit = 0
            $script:prevSkip = $env:SNIPEITPS_SKIP_PREFLIGHT
            $env:SNIPEITPS_SKIP_PREFLIGHT = $null
            Mock Invoke-RestMethod { throw "Unexpected Invoke-RestMethod: $Method $Uri" }
        }

        AfterEach {
            $env:SNIPEITPS_SKIP_PREFLIGHT = $script:prevSkip
        }

        It 'Blocks self and transitive asset cycles passed via customfields in Update-SnipeitAssetBulk' {
            Mock Invoke-RestMethod {
                param($Uri, $Method)
                if ($Method -eq 'GET' -and $Uri -like '*/hardware/3') {
                    return [pscustomobject]@{ id = 3; assigned_to = [pscustomobject]@{ id = 1; type = 'asset' } }
                }
                throw 'PATCH must not execute when Update-SnipeitAssetBulk would create a cycle'
            }

            { Update-SnipeitAssetBulk -id @(1, 2) -customfields @{ assigned_asset = 1 } -Session $script:cycSession -Confirm:$false } |
                Should -Throw '*to itself*'
            { Update-SnipeitAssetBulk -id @(1, 2) -customfields @{ assigned_asset = 3 } -Session $script:cycSession -Confirm:$false } |
                Should -Throw '*circular*'
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'PATCH' }
        }

        It 'Fails closed in Set-SnipeitAssetOwner -tag when pre-flight tag lookup errors or returns no valid id' {
            Mock Invoke-RestMethod {
                param($Method)
                if ([string]$Method -eq 'GET') { throw [System.InvalidOperationException]::new('HTTP 500 Transient') }
                throw 'Checkout POST must not execute when tag lookup fails'
            }

            { Set-SnipeitAssetOwner -tag 'AST-1' -assigned_id 2 -checkout_to_type asset -Session $script:cycSession -Confirm:$false -ErrorAction SilentlyContinue } |
                Should -Throw '*500*'

            Mock Invoke-SnipeitMethod {
                param($Method)
                if ($Method -eq 'GET') { return [pscustomobject]@{ asset_tag = 'AST-1' } }
                throw 'Checkout POST must not execute when id is missing'
            }
            { Set-SnipeitAssetOwner -tag 'AST-1' -assigned_id 2 -checkout_to_type asset -Session $script:cycSession -Confirm:$false } |
                Should -Throw '*Could not resolve asset tag*'

            Mock Invoke-SnipeitMethod {
                param($Route, $Method)
                if ($Method -eq 'GET' -and $Route -like '*/bytag/*') { return @{ id = 1 } }
                throw 'Checkout POST must not execute on self cycle via dictionary response'
            }
            { Set-SnipeitAssetOwner -tag 'AST-1' -assigned_id 1 -checkout_to_type asset -Session $script:cycSession -Confirm:$false } |
                Should -Throw '*to itself*'
        }

        It 'Rejects fractional, high-precision fractional, non-positive, boolean, and non-numeric assigned_asset values in Set-SnipeitAsset and Update-SnipeitAssetBulk' -ForEach @(
            @{ BadValue = 1.6 }
            @{ BadValue = '1.6' }
            @{ BadValue = '1.00000000000000000000000000001' }
            @{ BadValue = '2147483648' }
            @{ BadValue = 0 }
            @{ BadValue = -2 }
            @{ BadValue = $true }
            @{ BadValue = 'abc' }
        ) {
            { Set-SnipeitAsset -id 1 -customfields @{ assigned_asset = $BadValue } -Session $script:cycSession -Confirm:$false } |
                Should -Throw '*positive whole integer*'
            { Update-SnipeitAssetBulk -id @(1, 2) -customfields @{ assigned_asset = $BadValue } -Session $script:cycSession -Confirm:$false } |
                Should -Throw '*positive whole integer*'
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly
        }

        It 'Accepts exact whole-number decimal strings in ConvertTo-SnipeitPositiveInt while rejecting high-precision fractions' {
            ConvertTo-SnipeitPositiveInt -Value '2.000' -ParameterName 'assigned_asset' | Should -Be 2
            ConvertTo-SnipeitPositiveInt -Value ([decimal]3.0) -ParameterName 'assigned_asset' | Should -Be 3
            ConvertTo-SnipeitPositiveInt -Value '1.00000000000000000000000000001' -ParameterName 'assigned_asset' -ReturnZeroOnInvalid | Should -Be 0
        }

        It 'Rejects non-positive TargetAssetId in Assert-SnipeitAssetNoCycle with ArgumentOutOfRangeException rather than max-depth' {
            { Assert-SnipeitAssetNoCycle -SourceAssetIds @(1) -TargetAssetId 0 -Session $script:cycSession } |
                Should -Throw '*positive integer*'
            { Assert-SnipeitAssetNoCycle -SourceAssetIds @(1) -TargetAssetId -5 -Session $script:cycSession } |
                Should -Throw '*positive integer*'
        }

        It 'Supports dictionary responses in Assert-SnipeitAssetNoCycle and rejects non-positive assigned_id on checkout cmdlets' {
            Mock Invoke-SnipeitMethod {
                param($PathParameter)
                if ($PathParameter.id -eq 3) { return @{ id = 3; assigned_to = @{ id = 1; type = 'asset' } } }
                return @{ id = $PathParameter.id; assigned_to = $null }
            }
            { Assert-SnipeitAssetNoCycle -SourceAssetIds @(1) -TargetAssetId 3 -Session $script:cycSession } |
                Should -Throw '*circular*'

            { Set-SnipeitAssetOwner -id 1 -assigned_id 0 -checkout_to_type asset -Session $script:cycSession -Confirm:$false } | Should -Throw
            { Set-SnipeitAssetCheckoutBulk -id @(1, 2) -assigned_id 0 -checkout_to_type asset -Session $script:cycSession -Confirm:$false } | Should -Throw
        }
    }
}
