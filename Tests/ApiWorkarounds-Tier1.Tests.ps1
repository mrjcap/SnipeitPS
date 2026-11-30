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

        Context 'Resolve-SnipeitMaintenanceTypeId catalog and selectlist fallback' {
            It 'Resolves maintenance type names via /maintenance-types catalog with HTML decode for v8.7.0 compatibility' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{
                        total = 1
                        rows  = @([pscustomobject]@{ id = 17; name = 'R&amp;D Audit' })
                    }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/maintenance-types?*' }

                $resolvedId = Resolve-SnipeitMaintenanceTypeId -Name 'R&D Audit' -Session $script:t1Session
                $resolvedId | Should -Be 17
            }

            It 'Falls back to /maintenance-types/selectlist on HTTP 403 JSON SnipeitApiError while rethrowing HTTP 401' {
                Mock Invoke-RestMethod {
                    $resp = [pscustomobject]@{ StatusCode = 403 }
                    $resp | Add-Member -MemberType ScriptMethod -Name GetResponseStream -Value {
                        [System.IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes('{"status":"error","messages":"Forbidden"}'))
                    }
                    $ex = [System.Exception]::new('Response status code does not indicate success: 403')
                    $ex | Add-Member -NotePropertyName Response -NotePropertyValue $resp
                    $record = [System.Management.Automation.ErrorRecord]::new(
                        $ex, 'Http403', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
                    $record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new('{"status":"error","messages":"Forbidden"}')
                    throw $record
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/maintenance-types?*' }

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

                Mock Invoke-RestMethod {
                    $resp = [pscustomobject]@{ StatusCode = 401 }
                    $ex = [System.Exception]::new('Response status code does not indicate success: 401')
                    $ex | Add-Member -NotePropertyName Response -NotePropertyValue $resp
                    $record = [System.Management.Automation.ErrorRecord]::new(
                        $ex, 'Http401', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
                    $record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new('{"status":"error","messages":"Unauthorized"}')
                    throw $record
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/maintenance-types?*' }

                { Resolve-SnipeitMaintenanceTypeId -Name 'R&D Audit' -Session $script:t1Session } | Should -Throw '*401*'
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

        Context 'Save-SnipeitApiFile HTML error sanitization' {
            It 'Sanitizes HTML 403 responses into SnipeitAuthError without leaking markup' {
                Mock Invoke-WebRequest {
                    $resp = [pscustomobject]@{ StatusCode = 403; ContentType = 'text/html; charset=utf-8' }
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

            It 'Detects HTML 502 via Content-Type when PowerShell 7 strips tags from ErrorDetails' {
                Mock Invoke-WebRequest {
                    $resp = [pscustomobject]@{
                        StatusCode = 502
                        Content    = [pscustomobject]@{
                            Headers = [pscustomobject]@{
                                ContentType = [pscustomobject]@{ MediaType = 'text/html' }
                            }
                        }
                    }
                    $ex = [System.Exception]::new('Response status code does not indicate success: 502 (Bad Gateway)')
                    $ex | Add-Member -NotePropertyName Response -NotePropertyValue $resp
                    $record = [System.Management.Automation.ErrorRecord]::new(
                        $ex, 'Http502', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
                    $record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new('502 Bad Gateway nginx')
                    throw $record
                }

                $dest = Join-Path $TestDrive 'backup502.zip'
                $caught = $null
                try {
                    Save-SnipeitApiFile -Uri 'https://contract.invalid/api/v1/settings/backups/download/latest' -OutFile $dest -Session $script:t1Session
                } catch {
                    $caught = $_
                }
                $caught | Should -Not -BeNullOrEmpty
                $caught.FullyQualifiedErrorId | Should -BeLike 'SnipeitTransportError*'
                $caught.Exception.Message | Should -Match 'HTTP 502'
                $caught.Exception.Message | Should -Match 'HTML error response'
                Test-Path -LiteralPath $dest | Should -BeFalse
            }
        }

        Context 'Upload exists_on_disk failure detection and canonical entity casing' {
            It 'Throws SnipeitUploadStorageError when exists_on_disk is false under payload.rows' {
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

            It 'Throws SnipeitUploadStorageError when exists_on_disk is false directly under payload without rows' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{
                        status   = 'success'
                        messages = 'Uploaded'
                        payload  = [pscustomobject]@{ id = 57; filename = 'direct-1.pdf'; exists_on_disk = $false }
                    }
                }
                $file = Join-Path $TestDrive 'directfail.pdf'
                [System.IO.File]::WriteAllText($file, 'DATA')

                { New-SnipeitFile -EntityType 'hardware' -id 1 -File $file -Session $script:t1Session -Confirm:$false -ErrorAction Stop } |
                    Should -Throw -ErrorId 'SnipeitUploadStorageError*'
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

            It 'Warns when upload returns status success with total 0 rows on New-SnipeitFile, New-SnipeitAssetFile, and New-SnipeitModelFile while preserving payload output' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{
                        status   = 'success'
                        messages = 'Uploaded'
                        payload  = [pscustomobject]@{ total = 0; rows = @() }
                    }
                }
                $file = Join-Path $TestDrive 'trashed-user.pdf'
                [System.IO.File]::WriteAllText($file, 'DATA')

                $warnings1 = $null
                $res1 = New-SnipeitFile -EntityType 'users' -id 9 -File $file -Session $script:t1Session -Confirm:$false -WarningVariable warnings1 -WarningAction SilentlyContinue
                $res1.status | Should -Be 'success'
                @($warnings1).Count | Should -BeGreaterThan 0
                ([string]$warnings1[0]) | Should -Match '0 visible file rows'

                $warnings2 = $null
                $res2 = New-SnipeitAssetFile -id 1 -file $file -Session $script:t1Session -Confirm:$false -WarningVariable warnings2 -WarningAction SilentlyContinue
                $res2.total | Should -Be 0
                @($warnings2).Count | Should -BeGreaterThan 0

                $warnings3 = $null
                $res3 = New-SnipeitModelFile -id 2 -file $file -Session $script:t1Session -Confirm:$false -WarningVariable warnings3 -WarningAction SilentlyContinue
                $res3.total | Should -Be 0
                @($warnings3).Count | Should -BeGreaterThan 0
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
            It 'Allows location_id 0 to clear location while rejecting negative location_id, nonpositive status_id, or overlong name' {
                { Reset-SnipeitAssetOwner -id 1 -status_id 0 -Session $script:t1Session -Confirm:$false } | Should -Throw
                { Reset-SnipeitAssetOwner -id 1 -location_id -3 -Session $script:t1Session -Confirm:$false } | Should -Throw
                { Reset-SnipeitAssetOwner -id 1 -name ('x' * 256) -Session $script:t1Session -Confirm:$false } | Should -Throw
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly

                $script:capturedCheckinBody = $null
                Mock Invoke-RestMethod {
                    param($Body)
                    $script:capturedCheckinBody = [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json
                    [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 1 } }
                } -ParameterFilter { $Method -eq 'POST' -and $Uri -like '*/hardware/1/checkin' }

                Reset-SnipeitAssetOwner -id 1 -location_id 0 -Session $script:t1Session -Confirm:$false | Out-Null
                $script:capturedCheckinBody.location_id | Should -Be 0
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
