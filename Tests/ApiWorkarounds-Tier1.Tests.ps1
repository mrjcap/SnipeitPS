BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Snipe-IT API Tier 1 zero-extra-call mitigations' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $script:t1Session = [SnipeitSession]::new('https://contract.invalid', $key)
            $script:t1Session.ThrottleLimit = 0
            Mock Invoke-RestMethod { throw "Unexpected Invoke-RestMethod call: $Method $Uri" }
            Mock Invoke-WebRequest { throw "Unexpected Invoke-WebRequest call: $Method $Uri" }
        }

        Context 'Resolve-SnipeitMaintenanceTypeId via selectlist' {
            It 'Resolves maintenance type names via /maintenance-types/selectlist with pagination and HTML decode' {
                Mock Invoke-RestMethod {
                    param($Uri)
                    if ([string]$Uri -match 'page=1') {
                        return [pscustomobject]@{
                            results    = @([pscustomobject]@{ id = 11; text = 'Hardware &amp; Power' })
                            pagination = [pscustomobject]@{ more = $true }
                        }
                    }
                    return [pscustomobject]@{
                        results    = @([pscustomobject]@{ id = 22; text = 'R&amp;D Audit' })
                        pagination = [pscustomobject]@{ more = $false }
                    }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/maintenance-types/selectlist*' }

                $resolvedId = Resolve-SnipeitMaintenanceTypeId -Name 'R&D Audit' -Session $script:t1Session
                $resolvedId | Should -Be 22
            }
        }

        Context 'New-SnipeitPersonalAccessToken hardening' {
            It 'Rejects empty or whitespace-only token names before HTTP' -ForEach @(
                @{ BadName = '' }
                @{ BadName = '   ' }
            ) {
                { New-SnipeitPersonalAccessToken -name $BadName -Session $script:t1Session -Confirm:$false } | Should -Throw
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            }

            It 'Extracts JWT jti claim to avoid duplicate-name server wrong-ID race' {
                $headerB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"alg":"RS256","typ":"JWT"}')).TrimEnd('=').Replace('+', '-').Replace('/', '_')
                $payloadB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"jti":"true-jwt-token-id-999","sub":"5"}')).TrimEnd('=').Replace('+', '-').Replace('/', '_')
                $jwt = "$headerB64.$payloadB64.sig"

                Mock Invoke-RestMethod {
                    [pscustomobject]@{
                        id    = 'stale-duplicate-name-id-111'
                        name  = 'Auth Token'
                        token = $jwt
                    }
                } -ParameterFilter { $Method -eq 'POST' -and $Uri -like '*/account/personal-access-tokens' }

                $tokenObj = New-SnipeitPersonalAccessToken -name 'Auth Token' -Session $script:t1Session -Confirm:$false
                $tokenObj.id | Should -Be 'true-jwt-token-id-999'
            }
        }

        Context 'Save-SnipeitApiFile HTML 403 sanitization' {
            It 'Sanitizes HTML 403 responses into SnipeitAuthError without leaking markup' {
                Mock Invoke-WebRequest {
                    $resp = [pscustomobject]@{ StatusCode = 403 }
                    $resp | Add-Member -MemberType ScriptMethod -Name GetResponseStream -Value {
                        [System.IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes('<html><head><title>403 Forbidden</title></head><body>Unauthorized</body></html>'))
                    }
                    $ex = [System.Exception]::new('Response status code does not indicate success: 403')
                    $ex | Add-Member -NotePropertyName Response -NotePropertyValue $resp
                    $record = [System.Management.Automation.ErrorRecord]::new(
                        $ex, 'Http403', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
                    $record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new('<html><head><title>403 Forbidden</title></head><body>Unauthorized</body></html>')
                    throw $record
                }

                $dest = Join-Path $TestDrive 'backup.zip'
                $caught = $null
                try {
                    Save-SnipeitApiFile -Uri 'https://contract.invalid/api/v1/settings/backups/download/latest' -OutFile $dest -Session $script:t1Session
                } catch {
                    $caught = $_
                }
                $caught | Should -Not -BeNullOrEmpty
                $caught.FullyQualifiedErrorId | Should -BeLike 'SnipeitAuthError*'
                $caught.Exception.Message | Should -Match 'HTTP 403'
                $caught.Exception.Message | Should -Match '403 Forbidden'
                $caught.Exception.Message | Should -Not -Match '<body>'
                Test-Path -LiteralPath $dest | Should -BeFalse
            }
        }

        Context 'Upload exists_on_disk failure detection and canonical entity casing' {
            It 'Throws SnipeitUploadStorageError when exists_on_disk is false on non-audit uploads' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{
                        status   = 'success'
                        messages = 'Uploaded'
                        payload  = [pscustomobject]@{
                            total = 1
                            rows  = @([pscustomobject]@{ id = 55; filename = 'asset-1-abc.pdf'; exists_on_disk = $false })
                        }
                    }
                }
                $file = Join-Path $TestDrive 's3fail.pdf'
                [System.IO.File]::WriteAllText($file, 'DATA')

                { New-SnipeitFile -EntityType 'Hardware' -id 1 -File $file -Session $script:t1Session -Confirm:$false -ErrorAction Stop } |
                    Should -Throw -ErrorId 'SnipeitUploadStorageError*'
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                    ([string]$Uri) -cmatch '/api/v1/hardware/1/files$'
                }
            }

            It 'Does not fail on exists_on_disk false for EntityType audits' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{
                        status   = 'success'
                        messages = 'Uploaded'
                        payload  = [pscustomobject]@{
                            total = 1
                            rows  = @([pscustomobject]@{ id = 56; filename = 'audits-1-abc.pdf'; exists_on_disk = $false })
                        }
                    }
                }
                $file = Join-Path $TestDrive 'audit.pdf'
                [System.IO.File]::WriteAllText($file, 'DATA')

                $res = New-SnipeitFile -EntityType 'audits' -id 1 -File $file -Session $script:t1Session -Confirm:$false
                $res.status | Should -Be 'success'
            }

            It 'Warns when upload returns status success with total 0 rows' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{
                        status   = 'success'
                        messages = 'Uploaded'
                        payload  = [pscustomobject]@{ total = 0; rows = @() }
                    }
                }
                $file = Join-Path $TestDrive 'trashed-user.pdf'
                [System.IO.File]::WriteAllText($file, 'DATA')

                $warnings = $null
                $res = New-SnipeitFile -EntityType 'users' -id 9 -File $file -Session $script:t1Session -Confirm:$false -WarningVariable warnings -WarningAction SilentlyContinue
                $res.status | Should -Be 'success'
                @($warnings).Count | Should -BeGreaterThan 0
                ([string]$warnings[0]) | Should -Match '0 visible file rows'
            }
        }

        Context 'SnipeitPS.AssetNote format fallback for null username' {
            It 'Displays created_by when username is null in default table formatting' {
                $note = [pscustomobject]@{
                    PSTypeName = 'SnipeitPS.AssetNote'
                    id         = 7
                    created_at = '2026-11-29 12:00:00'
                    username   = $null
                    created_by = 42
                    note       = 'Checked power supply'
                }
                $formatted = ($note | Format-Table | Out-String)
                $formatted | Should -Match '\b42\b'
                $formatted | Should -Match 'Checked power supply'
            }
        }

        Context 'Reset-SnipeitAssetOwner and Set-SnipeitUser local validation' {
            It 'Rejects nonpositive status_id, location_id, or overlong name in Reset-SnipeitAssetOwner before HTTP' {
                { Reset-SnipeitAssetOwner -id 1 -status_id 0 -Session $script:t1Session -Confirm:$false } | Should -Throw
                { Reset-SnipeitAssetOwner -id 1 -location_id -3 -Session $script:t1Session -Confirm:$false } | Should -Throw
                { Reset-SnipeitAssetOwner -id 1 -name ('x' * 256) -Session $script:t1Session -Confirm:$false } | Should -Throw
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            }

            It 'Rejects nonpositive group/FK IDs and self-manager assignment in Set-SnipeitUser before HTTP' {
                { Set-SnipeitUser -id 5 -groups @(1, 0) -Session $script:t1Session -Confirm:$false } | Should -Throw
                { Set-SnipeitUser -id 5 -location_id 0 -Session $script:t1Session -Confirm:$false } | Should -Throw
                { Set-SnipeitUser -id 5 -manager_id 5 -Session $script:t1Session -Confirm:$false } | Should -Throw
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            }
        }
    }
}