BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

BeforeAll {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Forbidden status guards on simultaneous asset checkout and assignment' {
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
            $script:stSession = [SnipeitSession]::new('https://contract.invalid', $key)
            $script:stSession.ThrottleLimit = 0
            $script:prevSkip = $env:SNIPEITPS_SKIP_PREFLIGHT
            $env:SNIPEITPS_SKIP_PREFLIGHT = $null
            Mock Invoke-RestMethod { throw "Unexpected Invoke-RestMethod: $Method $Uri" }
        }

        AfterEach {
            $env:SNIPEITPS_SKIP_PREFLIGHT = $script:prevSkip
        }

        It 'Blocks simultaneous assignment and archived/undeployable status on unassigned assets in Set-SnipeitAsset and Update-SnipeitAssetBulk' -ForEach @(
            @{ StatusType = 'archived' }
            @{ StatusType = 'undeployable' }
        ) {
            Mock Invoke-SnipeitMethod {
                param($Route, $Method)
                if ($Method -eq 'GET' -and $Route -like '*/statuslabels/{id}') {
                    return [pscustomobject]@{ id = 3; type = $StatusType }
                }
                if ($Method -eq 'GET' -and $Route -like '*/hardware/{id}') {
                    return [pscustomobject]@{ id = 1; assigned_to = $null }
                }
                throw 'Mutation must not execute for simultaneous assignment + forbidden status'
            }

            { Set-SnipeitAsset -id 1 -status_id 3 -assigned_user 42 -Session $script:stSession -Confirm:$false } |
                Should -Throw "*Cannot check out or assign*$StatusType*"
            { Set-SnipeitAsset -id @(1, 2) -status_id 3 -customfields @{ assigned_location = 5 } -Session $script:stSession -Confirm:$false } |
                Should -Throw "*Cannot check out or assign*$StatusType*"
            { Update-SnipeitAssetBulk -id @(1, 2) -status_id 3 -customfields @{ assigned_user = 42 } -Session $script:stSession -Confirm:$false } |
                Should -Throw "*Cannot check out or assign*$StatusType*"
            Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly -ParameterFilter { $Method -in @('Patch', 'PATCH', 'Put', 'PUT') }
        }

        It 'Blocks archived or undeployable status_id during Set-SnipeitAssetOwner (ById and ByTag) and Set-SnipeitAssetCheckoutBulk' -ForEach @(
            @{ StatusType = 'archived' }
            @{ StatusType = 'undeployable' }
        ) {
            Mock Invoke-SnipeitMethod {
                param($Route, $Method)
                if ($Method -eq 'GET' -and $Route -like '*/statuslabels/{id}') {
                    return [pscustomobject]@{ id = 4; type = $StatusType }
                }
                throw 'Checkout POST must not execute with forbidden status label'
            }

            { Set-SnipeitAssetOwner -id 10 -assigned_id 7 -status_id 4 -Session $script:stSession -Confirm:$false } |
                Should -Throw "*Cannot check out or assign*$StatusType*"
            { Set-SnipeitAssetOwner -tag 'AST-10' -assigned_id 7 -status_id 4 -Session $script:stSession -Confirm:$false } |
                Should -Throw "*Cannot check out or assign*$StatusType*"
            { Set-SnipeitAssetCheckoutBulk -id @(10, 11) -assigned_id 7 -status_id 4 -Session $script:stSession -Confirm:$false } |
                Should -Throw "*Cannot check out or assign*$StatusType*"
            Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly -ParameterFilter { $Method -in @('Post', 'POST') }
        }

        It 'Allows deployable status_id on checkout, validates once across multi-ID Set-SnipeitAssetOwner, and skips under WhatIf or SNIPEITPS_SKIP_PREFLIGHT' {
            Mock Invoke-SnipeitMethod {
                param($Route, $Method)
                if ($Method -eq 'GET' -and $Route -like '*/statuslabels/{id}') {
                    return [pscustomobject]@{ id = 2; type = 'deployable' }
                }
                return [pscustomobject]@{ status = 'success' }
            }

            $null = Set-SnipeitAssetOwner -id @(10, 11) -assigned_id 7 -status_id 2 -Session $script:stSession -Confirm:$false
            Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'GET' -and $Route -like '*/statuslabels/{id}' }
            Should -Invoke Invoke-SnipeitMethod -Times 2 -Exactly -ParameterFilter { $Method -eq 'Post' }

            $null = Set-SnipeitAssetOwner -id 10 -assigned_id 7 -status_id 2 -Session $script:stSession -WhatIf
            $null = Set-SnipeitAssetCheckoutBulk -id @(10, 11) -assigned_id 7 -status_id 2 -Session $script:stSession -WhatIf
            Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'GET' }

            $env:SNIPEITPS_SKIP_PREFLIGHT = '1'
            $null = Set-SnipeitAssetCheckoutBulk -id @(10, 11) -assigned_id 7 -status_id 2 -Session $script:stSession -Confirm:$false
            Should -Invoke Invoke-SnipeitMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'GET' }
        }

        It 'Rejects malformed or non-positive status_id via both named -status_id and -customfields in Set-SnipeitAsset and Update-SnipeitAssetBulk' -ForEach @(
            @{ BadStatus = 4.5 }
            @{ BadStatus = '4.5' }
            @{ BadStatus = '4e0' }
            @{ BadStatus = 0 }
            @{ BadStatus = -3 }
            @{ BadStatus = $true }
            @{ BadStatus = 'abc' }
        ) {
            { Set-SnipeitAsset -id 1 -status_id $BadStatus -Session $script:stSession -Confirm:$false } |
                Should -Throw '*positive whole integer*'
            { Update-SnipeitAssetBulk -id @(1, 2) -status_id $BadStatus -Session $script:stSession -Confirm:$false } |
                Should -Throw '*positive whole integer*'
            { Set-SnipeitAsset -id 1 -customfields @{ status_id = $BadStatus } -Session $script:stSession -Confirm:$false } |
                Should -Throw '*positive whole integer*'
            { Update-SnipeitAssetBulk -id @(1, 2) -customfields @{ status_id = $BadStatus } -Session $script:stSession -Confirm:$false } |
                Should -Throw '*positive whole integer*'
        }

        It 'Rejects explicit null status_id via named parameter or customfields and non-positive status_id on checkout helpers' {
            { Set-SnipeitAsset -id 1 -status_id $null -Session $script:stSession -Confirm:$false } | Should -Throw '*positive whole integer*'
            { Update-SnipeitAssetBulk -id @(1, 2) -status_id $null -Session $script:stSession -Confirm:$false } | Should -Throw '*positive whole integer*'
            { Set-SnipeitAsset -id 1 -customfields @{ status_id = $null } -Session $script:stSession -Confirm:$false } | Should -Throw '*positive whole integer*'
            { Update-SnipeitAssetBulk -id @(1, 2) -customfields @{ status_id = $null } -Session $script:stSession -Confirm:$false } | Should -Throw '*positive whole integer*'
            { Set-SnipeitAsset -id 1 -status_id 2 -customfields @{ status_id = $null } -Session $script:stSession -Confirm:$false } | Should -Throw '*positive whole integer*'
            { Set-SnipeitAssetCheckoutBulk -id @(1, 2) -assigned_id 7 -status_id 0 -Session $script:stSession -Confirm:$false } | Should -Throw
            { Assert-SnipeitAssetUnassignedForStatus -StatusId 0 -AssetIds @(1) -Session $script:stSession } | Should -Throw '*positive integer*'
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly
        }
    }
}
