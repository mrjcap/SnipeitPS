BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Snipe-IT API Tier 1 zero-extra-call mitigations' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $key = [System.Security.SecureString]::new()
            foreach ($ch in 'test-only-key'.ToCharArray()) { $key.AppendChar($ch) }
            $key.MakeReadOnly()
            $script:t1Session = [SnipeitSession]::new('https://contract.invalid', $key)
            $script:t1Session.ThrottleLimit = 0
            Mock Invoke-RestMethod { throw "Unexpected Invoke-RestMethod call: $Method $Uri" }
            Mock Invoke-WebRequest { throw "Unexpected Invoke-WebRequest call: $Method $Uri" }
        }

        Context 'Resolve-SnipeitMaintenanceTypeId catalog lookup' {
            It 'Resolves maintenance type names via /maintenance-types catalog with HTML decode and bypasses HTTP for numeric IDs' {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{
                        total = 1
                        rows  = @([pscustomobject]@{ id = 17; name = 'R&amp;D Audit' })
                    }
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/maintenance-types?*' }

                $numericId = Resolve-SnipeitMaintenanceTypeId -Name '42' -Session $script:t1Session
                $numericId | Should -Be 42
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly

                $resolvedId = Resolve-SnipeitMaintenanceTypeId -Name 'R&D Audit' -Session $script:t1Session
                $resolvedId | Should -Be 17
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly
            }

            It 'Fails closed on HTTP <StatusCode> from /maintenance-types without calling unsupported /selectlist route' -ForEach @(
                @{ StatusCode = 403; Body = '{"status":"error","messages":"Forbidden"}' }
                @{ StatusCode = 401; Body = '{"status":"error","messages":"Unauthorized"}' }
            ) {
                $script:targetStatus = $StatusCode
                $script:targetBody = $Body
                Mock Invoke-RestMethod {
                    $resp = [pscustomobject]@{ StatusCode = $script:targetStatus }
                    $resp | Add-Member -MemberType ScriptMethod -Name GetResponseStream -Value {
                        [System.IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes($script:targetBody))
                    }
                    $ex = [System.Exception]::new("Response status code does not indicate success: $script:targetStatus")
                    $ex | Add-Member -NotePropertyName Response -NotePropertyValue $resp
                    $record = [System.Management.Automation.ErrorRecord]::new(
                        $ex, "Http$script:targetStatus", [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
                    $record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new($script:targetBody)
                    throw $record
                } -ParameterFilter { $Method -eq 'GET' -and $Uri -like '*/maintenance-types?*' }

                { Resolve-SnipeitMaintenanceTypeId -Name 'R&D Audit' -Session $script:t1Session } | Should -Throw
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Uri -like '*/maintenance-types/selectlist*' }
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
                }
                catch {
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
                }
                catch {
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

            It 'Preserves dictionary payload and top-level rows output contracts for <Command> across PowerShell 5.1 and 7+' -ForEach @(
                @{ Command = 'New-SnipeitAssetFile'; ExpectedType = 'SnipeitPS.Asset' }
                @{ Command = 'New-SnipeitModelFile'; ExpectedType = 'SnipeitPS.Model' }
            ) {
                $cmdName = $Command
                $expectedTypeName = $ExpectedType
                $file = Join-Path -Path $TestDrive -ChildPath 'contract-shape.pdf'
                [System.IO.File]::WriteAllText($file, 'DATA')

                $dictResponse = @{
                    status   = 'success'
                    messages = 'Uploaded'
                    payload  = @{ total = 0; rows = @() }
                }
                Mock Invoke-SnipeitMethod { return $dictResponse }
                $dictWarnings = $null
                $dictOut = & $cmdName -id 1 -file $file -Session $script:t1Session -Confirm:$false -WarningVariable dictWarnings -WarningAction SilentlyContinue
                ($dictOut -is [System.Collections.IDictionary]) | Should -BeTrue
                $dictOut.Contains('status') | Should -BeFalse
                $dictOut['total'] | Should -Be 0
                @($dictWarnings).Count | Should -BeGreaterThan 0

                $genericDict = [System.Collections.Generic.Dictionary[string, object]]::new()
                $genericDict.Add('status', 'success')
                $genericDict.Add('payload', [pscustomobject]@{ id = 77; filename = 'ok.pdf'; exists_on_disk = $true })
                Mock Invoke-SnipeitMethod { return $genericDict }
                $genOut = & $cmdName -id 1 -file $file -Session $script:t1Session -Confirm:$false
                $genOut.id | Should -Be 77
                $genOut.PSObject.TypeNames | Should -Contain $expectedTypeName

                Mock Invoke-SnipeitMethod {
                    return [pscustomobject]@{
                        total = 2
                        rows  = @(
                            [pscustomobject]@{ id = 11; filename = 'a.pdf'; exists_on_disk = $true }
                            [pscustomobject]@{ id = 12; filename = 'b.pdf'; exists_on_disk = $true }
                        )
                    }
                }
                $rowsOut = @(& $cmdName -id 1 -file $file -Session $script:t1Session -Confirm:$false)
                $rowsOut.Count | Should -Be 2
                $rowsOut[0].id | Should -Be 11
                $rowsOut[1].id | Should -Be 12
                $rowsOut[0].PSObject.TypeNames | Should -Contain $expectedTypeName

                Mock Invoke-SnipeitMethod {
                    return @{
                        total = 1
                        rows  = @([pscustomobject]@{ id = 19; filename = 'c.pdf'; exists_on_disk = $true })
                    }
                }
                $dictRowsOut = @(& $cmdName -id 1 -file $file -Session $script:t1Session -Confirm:$false)
                $dictRowsOut.Count | Should -Be 1
                $dictRowsOut[0].id | Should -Be 19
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
