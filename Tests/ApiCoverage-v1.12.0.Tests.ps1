BeforeAll {
    Import-Module "$PSScriptRoot\..\SnipeitPS\SnipeitPS.psd1" -Force
}

Describe "Get-SnipeitAssetLicense" {
    BeforeAll {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return $null }
        }
    }

    It "Calls /api/v1/hardware/{id}/licenses endpoint with ID interpolated" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitAssetLicense -id 5
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/hardware/{id}/licenses" -and
                $PathParameter.id -eq 5 -and
                $Method -eq "Get"
            }
        }
    }

    It "Passes GetParameters for pagination" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitAssetLicense -id 5 -limit 10 -offset 20
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/hardware/{id}/licenses" -and
                $PathParameter.id -eq 5 -and
                $Method -eq "Get" -and
                $GetParameters.limit -eq 10 -and
                $GetParameters.offset -eq 20
            }
        }
    }

    It "Handles -all pagination parameter" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return @(
                    [PSCustomObject]@{ id = 1; name = "License1" }
                ) }
            $result = Get-SnipeitAssetLicense -id 1 -all
            $result | Should -Not -BeNullOrEmpty
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Paginate -eq $true
            }
        }
    }
}

Describe "Get-SnipeitComponentAsset" {
    BeforeAll {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return $null }
        }
    }

    It "Calls /api/v1/components/{id}/assets endpoint with ID interpolated" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitComponentAsset -id 3
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/components/{id}/assets" -and
                $PathParameter.id -eq 3 -and
                $Method -eq "Get"
            }
        }
    }

    It "Passes GetParameters for pagination" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitComponentAsset -id 3 -limit 10 -offset 20
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/components/{id}/assets" -and
                $PathParameter.id -eq 3 -and
                $Method -eq "Get" -and
                $GetParameters.limit -eq 10 -and
                $GetParameters.offset -eq 20
            }
        }
    }

    It "Handles -all pagination parameter" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return @(
                    [PSCustomObject]@{ id = 1; name = "Asset1" }
                ) }
            $result = Get-SnipeitComponentAsset -id 1 -all
            $result | Should -Not -BeNullOrEmpty
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Paginate -eq $true
            }
        }
    }
}

Describe "Get-SnipeitUserAsset" {
    BeforeAll {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return $null }
        }
    }

    It "Calls /api/v1/users/{id}/assets endpoint with ID interpolated" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitUserAsset -id 7
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/users/{id}/assets" -and
                $PathParameter.id -eq 7 -and
                $Method -eq "Get"
            }
        }
    }

    It "Passes GetParameters for pagination" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitUserAsset -id 7 -limit 10 -offset 20
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/users/{id}/assets" -and
                $PathParameter.id -eq 7 -and
                $Method -eq "Get" -and
                $GetParameters.limit -eq 10 -and
                $GetParameters.offset -eq 20
            }
        }
    }

    It "Handles -all pagination parameter" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return @(
                    [PSCustomObject]@{ id = 1; name = "Asset1" }
                ) }
            $result = Get-SnipeitUserAsset -id 1 -all
            $result | Should -Not -BeNullOrEmpty
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Paginate -eq $true
            }
        }
    }
}

Describe "Get-SnipeitUserAccessory" {
    BeforeAll {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return $null }
        }
    }

    It "Calls /api/v1/users/{id}/accessories endpoint with ID interpolated" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitUserAccessory -id 7
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/users/{id}/accessories" -and
                $PathParameter.id -eq 7 -and
                $Method -eq "Get"
            }
        }
    }

    It "Passes GetParameters for pagination" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitUserAccessory -id 7 -limit 10 -offset 20
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/users/{id}/accessories" -and
                $PathParameter.id -eq 7 -and
                $Method -eq "Get" -and
                $GetParameters.limit -eq 10 -and
                $GetParameters.offset -eq 20
            }
        }
    }

    It "Handles -all pagination parameter" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return @(
                    [PSCustomObject]@{ id = 1; name = "Accessory1" }
                ) }
            $result = Get-SnipeitUserAccessory -id 1 -all
            $result | Should -Not -BeNullOrEmpty
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Paginate -eq $true
            }
        }
    }
}

Describe "Get-SnipeitUserLicense" {
    BeforeAll {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return $null }
        }
    }

    It "Calls /api/v1/users/{id}/licenses endpoint with ID interpolated" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitUserLicense -id 7
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/users/{id}/licenses" -and
                $PathParameter.id -eq 7 -and
                $Method -eq "Get"
            }
        }
    }

    It "Passes GetParameters for pagination" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitUserLicense -id 7 -limit 10 -offset 20
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/users/{id}/licenses" -and
                $PathParameter.id -eq 7 -and
                $Method -eq "Get" -and
                $GetParameters.limit -eq 10 -and
                $GetParameters.offset -eq 20
            }
        }
    }

    It "Handles -all pagination parameter" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return @(
                    [PSCustomObject]@{ id = 1; name = "License1" }
                ) }
            $result = Get-SnipeitUserLicense -id 1 -all
            $result | Should -Not -BeNullOrEmpty
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Paginate -eq $true
            }
        }
    }
}

Describe "Get-SnipeitConsumableUser" {
    BeforeAll {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return $null }
        }
    }

    It "Calls /api/v1/consumables/{id}/users endpoint with ID interpolated" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitConsumableUser -id 4
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/consumables/{id}/users" -and
                $PathParameter.id -eq 4 -and
                $Method -eq "Get"
            }
        }
    }

    It "Passes GetParameters for pagination" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitConsumableUser -id 4 -limit 10 -offset 20
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/consumables/{id}/users" -and
                $PathParameter.id -eq 4 -and
                $Method -eq "Get" -and
                $GetParameters.limit -eq 10 -and
                $GetParameters.offset -eq 20
            }
        }
    }

    It "Handles -all pagination parameter" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return @(
                    [PSCustomObject]@{ id = 1; name = "User1" }
                ) }
            $result = Get-SnipeitConsumableUser -id 1 -all
            $result | Should -Not -BeNullOrEmpty
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Paginate -eq $true
            }
        }
    }
}

Describe "Get-SnipeitAuditDue" {
    BeforeAll {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return $null }
        }
    }

    It "Calls /api/v1/hardware/audit/due endpoint with GET method" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitAuditDue
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/hardware/audit/due" -and
                $Method -eq "Get"
            }
        }
    }

    It "Passes GetParameters for pagination" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitAuditDue -limit 10 -offset 20
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/hardware/audit/due" -and
                $Method -eq "Get" -and
                $GetParameters.limit -eq 10 -and
                $GetParameters.offset -eq 20
            }
        }
    }

    It "Handles -all pagination parameter" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return @(
                    [PSCustomObject]@{ id = 1; name = "Asset1" }
                ) }
            $result = Get-SnipeitAuditDue -all
            $result | Should -Not -BeNullOrEmpty
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Paginate -eq $true
            }
        }
    }
}

Describe "Get-SnipeitAuditOverdue" {
    BeforeAll {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return $null }
        }
    }

    It "Calls /api/v1/hardware/audit/overdue endpoint with GET method" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitAuditOverdue
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/hardware/audit/overdue" -and
                $Method -eq "Get"
            }
        }
    }

    It "Passes GetParameters for pagination" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitAuditOverdue -limit 10 -offset 20
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Route -eq "/api/v1/hardware/audit/overdue" -and
                $Method -eq "Get" -and
                $GetParameters.limit -eq 10 -and
                $GetParameters.offset -eq 20
            }
        }
    }

    It "Handles -all pagination parameter" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return @(
                    [PSCustomObject]@{ id = 1; name = "Asset1" }
                ) }
            $result = Get-SnipeitAuditOverdue -all
            $result | Should -Not -BeNullOrEmpty
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Paginate -eq $true
            }
        }
    }
}

Describe "Get-SnipeitBackup" {
    BeforeAll {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return $null }
        }
    }

    It "Calls /api/v1/settings/backups endpoint with GET method" {
        InModuleScope 'SnipeitPS' {
            Get-SnipeitBackup
            Should -Invoke Invoke-SnipeitMethod -Times 1 -ParameterFilter {
                $Api -eq "/api/v1/settings/backups" -and
                $Method -eq "Get"
            }
        }
    }
}

Describe "Save-SnipeitBackup" {
    It "Has SupportsShouldProcess attribute" {
        (Get-Command Save-SnipeitBackup).Parameters.Keys | Should -Contain 'WhatIf'
        (Get-Command Save-SnipeitBackup).Parameters.Keys | Should -Contain 'Confirm'
    }

    It "Has mandatory filename parameter" {
        $param = (Get-Command Save-SnipeitBackup).Parameters['filename']
        $param | Should -Not -BeNullOrEmpty
        $param.Attributes.Where({ $_ -is [System.Management.Automation.ParameterAttribute] }).Mandatory | Should -Be $true
    }

    It "Has mandatory path parameter" {
        $param = (Get-Command Save-SnipeitBackup).Parameters['path']
        $param | Should -Not -BeNullOrEmpty
        $param.Attributes.Where({ $_ -is [System.Management.Automation.ParameterAttribute] }).Mandatory | Should -Be $true
    }

    It "Uses Save-SnipeitApiFile for binary backup downloads instead of Invoke-SnipeitMethod" {
        InModuleScope 'SnipeitPS' {
            $prevSkip = $env:SNIPEITPS_SKIP_PREFLIGHT
            $env:SNIPEITPS_SKIP_PREFLIGHT = $null
            try {
                $key = ConvertTo-SecureString 'test-key' -AsPlainText -Force
                $sess = [SnipeitSession]::new('https://contract.invalid', $key)
                Mock Invoke-SnipeitMethod { throw "Unexpected Invoke-SnipeitMethod call: $Method $Api $Route" }
                Mock Invoke-SnipeitMethod {
                    [pscustomobject]@{ filename = 'latest.zip' }
                } -ParameterFilter { $Method -eq 'GET' -and $Api -eq '/api/v1/settings/backups' }
                Mock Save-SnipeitApiFile { [pscustomobject]@{ Length = 10; ContentType = 'application/zip' } }

                Save-SnipeitBackup -filename 'named.zip' -path $TestDrive -Session $sess -Confirm:$false | Out-Null
                Save-SnipeitBackup -Latest -path $TestDrive -Session $sess -Confirm:$false | Out-Null

                Should -Invoke Save-SnipeitApiFile -Times 1 -Exactly -ParameterFilter { $Uri -like '*/settings/backups/download/named.zip' }
                Should -Invoke Save-SnipeitApiFile -Times 1 -Exactly -ParameterFilter { $Uri -like '*/settings/backups/download/latest' }
                Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly -ParameterFilter { $Api -like '*download*' -or $Route -like '*download*' }
            }
            finally {
                $env:SNIPEITPS_SKIP_PREFLIGHT = $prevSkip
            }
        }
    }
}
