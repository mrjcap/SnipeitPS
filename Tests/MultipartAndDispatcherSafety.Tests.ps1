BeforeAll {
    $script:repositoryRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $script:repositoryRoot 'SnipeitPS/SnipeitPS.psd1') -Force
}

Describe 'Multipart upload framing and dispatcher safety' {
    Context 'Invoke-SnipeitMethod parse errors, identity gating, and debug guard' {
        It 'Reports SnipeitParseError and terminates under -ErrorAction Stop on malformed pagination total' {
            InModuleScope 'SnipeitPS' {
                $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
                $session = [SnipeitSession]::new('https://contract.invalid', $key)
                $session.ThrottleLimit = 0
                Mock Invoke-RestMethod { [pscustomobject]@{ total = 'not-a-number'; rows = @([pscustomobject]@{ id = 1 }) } }

                $warnings = @()
                $errors = @()
                $null = Invoke-SnipeitMethod -Route '/api/v1/hardware' -Paginate -Session $session -WarningVariable warnings -ErrorVariable errors -ErrorAction SilentlyContinue
                $warnings.Count | Should -Be 0
                $parseErrors = @($errors | Where-Object { $_.FullyQualifiedErrorId -like 'SnipeitParseError*' })
                $parseErrors.Count | Should -Be 1

                { Invoke-SnipeitMethod -Route '/api/v1/hardware' -Paginate -Session $session -ErrorAction Stop } |
                Should -Throw '*Cannot parse server response*'
            }
        }

        It 'Handles total=0 responses without rows or payload cleanly with zero parse errors' {
            InModuleScope 'SnipeitPS' {
                $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
                $session = [SnipeitSession]::new('https://contract.invalid', $key)
                $session.ThrottleLimit = 0
                Mock Invoke-RestMethod { [pscustomobject]@{ total = 0 } }

                $errors = @()
                $res = @(Invoke-SnipeitMethod -Route '/api/v1/hardware' -Session $session -ErrorVariable errors -ErrorAction Stop)
                $res.Count | Should -Be 0
                $errors.Count | Should -Be 0
            }
        }

        It 'Skips ConvertTo-SnipeitResourceIdentity on non-matching routes and runs it on matching routes' {
            InModuleScope 'SnipeitPS' {
                $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
                $session = [SnipeitSession]::new('https://contract.invalid', $key)
                $session.ThrottleLimit = 0
                Mock Invoke-RestMethod { [pscustomobject]@{ total = 2; rows = @([pscustomobject]@{ id = 1 }, [pscustomobject]@{ id = 2 }) } }
                Mock ConvertTo-SnipeitResourceIdentity { param($InputObject) $InputObject }

                $assets = @(Invoke-SnipeitMethod -Route '/api/v1/hardware' -Session $session)
                $assets.Count | Should -Be 2
                Should -Invoke ConvertTo-SnipeitResourceIdentity -Times 0 -Exactly

                $null = @(Invoke-SnipeitMethod -Route '/api/v1/users/{id}/accessories' -PathParameter @{ id = 7 } -Session $session)
                Should -Invoke ConvertTo-SnipeitResourceIdentity -Times 2 -Exactly
            }
        }
    }

    Context 'Multipart Content-Disposition sanitization and PS 5.1 upload parity' {
        It 'Escapes quotes, CR, and LF in multipart field names and file field names' {
            InModuleScope 'SnipeitPS' {
                $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
                $session = [SnipeitSession]::new('https://contract.invalid', $key)
                $session.ThrottleLimit = 0
                $script:capturedMultipartText = $null

                Mock Invoke-SnipeitHttpRequest {
                    param($Request)
                    $ms = [System.IO.MemoryStream]::new()
                    try {
                        $Request.Body.CopyTo($ms)
                        $script:capturedMultipartText = [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
                    }
                    finally {
                        $ms.Dispose()
                    }
                    [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 1 } }
                }

                $testFile = Join-Path $TestDrive 'safe.txt'
                [System.IO.File]::WriteAllText($testFile, 'body')
                $maliciousField = "notes`"; filename=`"evil.exe`r`nX-Injected: yes"
                $maliciousFileField = "file[]`"`r`nX-Bad: 1"

                $null = Send-SnipeitMultipart -Uri 'https://contract.invalid/api/v1/hardware/1/files' `
                    -Files @($testFile) `
                    -Fields @{ $maliciousField = 'value' } `
                    -FileFieldName $maliciousFileField `
                    -Session $session

                $script:capturedMultipartText | Should -Match 'name="notes%22; filename=%22evil\.exe%0D%0AX-Injected: yes"'
                $script:capturedMultipartText | Should -Match 'name="file\[\]%22%0D%0AX-Bad: 1"; filename="safe\.txt"'
                $script:capturedMultipartText | Should -Not -Match '(?m)^X-Injected:'
                $script:capturedMultipartText | Should -Not -Match '(?m)^X-Bad:'
            }
        }

        It 'Uploads via Send-SnipeitMultipart for New-SnipeitAssetFile and New-SnipeitModelFile when IsPowerShell7 is false' {
            InModuleScope 'SnipeitPS' {
                $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
                $session = [SnipeitSession]::new('https://contract.invalid', $key)
                $session.ThrottleLimit = 0
                $prevPs7 = $script:IsPowerShell7
                $script:IsPowerShell7 = $false
                try {
                    $file = Join-Path $TestDrive 'ps51-upload.pdf'
                    [System.IO.File]::WriteAllText($file, 'PDFBYTES')
                    Mock Invoke-RestMethod {
                        [pscustomobject]@{
                            status  = 'success'
                            payload = [pscustomobject]@{ id = 50; filename = 'ps51-upload.pdf'; exists_on_disk = $true }
                        }
                    }

                    $rAsset = New-SnipeitAssetFile -id 1 -file $file -notes 'asset-note' -Session $session -Confirm:$false
                    $rModel = New-SnipeitModelFile -id 2 -file $file -notes 'model-note' -Session $session -Confirm:$false
                    $rAsset.id | Should -Be 50
                    $rModel.id | Should -Be 50
                    Should -Invoke Invoke-RestMethod -Times 2 -Exactly -ParameterFilter {
                        $Method -eq 'POST' -and $Headers['Content-Type'] -match '^multipart/form-data; boundary='
                    }
                }
                finally {
                    $script:IsPowerShell7 = $prevPs7
                }
            }
        }
    }
}
