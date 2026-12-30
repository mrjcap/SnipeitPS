BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'HTTP error classification, StatusCount PSTypeName, and pagination fixes' {
    InModuleScope 'SnipeitPS' {
        BeforeAll {
            function Get-TestJsonHttpError {
                param([int]$Code, [string]$Json)
                $response = [pscustomobject]@{ StatusCode = $Code; Json = $Json }
                $response | Add-Member -MemberType ScriptMethod -Name GetResponseStream -Value {
                    [System.IO.MemoryStream]::new([System.Text.Encoding]::UTF8.GetBytes($this.Json))
                }
                $exception = [System.Exception]::new("HTTP $Code")
                $exception | Add-Member -MemberType NoteProperty -Name Response -Value $response
                $record = [System.Management.Automation.ErrorRecord]::new(
                    $exception, 'TestJsonHttpError', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
                $record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new($Json)
                $record
            }
        }

        BeforeEach {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $script:testSession = [SnipeitSession]::new('https://contract.invalid', $key)
            $script:testSession.ThrottleLimit = 0
        }

        It 'Preserves <ExpectedErrorId> for HTTP <Code> even when JSON body uses status=error' -ForEach @(
            @{ Code = 401; ExpectedErrorId = 'SnipeitAuthError'; ExpectedCategory = 'AuthenticationError'; Json = '{"status":"error","messages":"Unauthenticated."}' }
            @{ Code = 429; ExpectedErrorId = 'SnipeitRateLimitError'; ExpectedCategory = 'ResourceUnavailable'; Json = '{"status":"error","messages":"Too Many Requests."}' }
        ) {
            $script:errObj = Get-TestJsonHttpError -Code $Code -Json $Json
            Mock Invoke-RestMethod { throw $script:errObj }

            $failures = @()
            $null = Get-SnipeitAsset -id 1 -Session $script:testSession -ErrorVariable failures -ErrorAction SilentlyContinue
            $typed = @($failures | Where-Object { $_.FullyQualifiedErrorId -like "$ExpectedErrorId*" })
            $typed.Count | Should -Be 1
            $typed[0].CategoryInfo.Category | Should -Be $ExpectedCategory

            $directFailure = $null
            try {
                Invoke-SnipeitHttpRequest -Request @{ Uri = 'https://contract.invalid/api/v1/hardware/1'; Method = 'GET' } -Session $script:testSession
            }
            catch {
                $directFailure = $_
            }
            $directFailure.FullyQualifiedErrorId | Should -BeLike "$ExpectedErrorId*"
            $directFailure.CategoryInfo.Category | Should -Be $ExpectedCategory
        }

        It 'Retains SnipeitApiError for HTTP 403 and 422 JSON status=error domain envelopes' -ForEach @(
            @{ Code = 403; Json = '{"status":"error","messages":"State change rejected","payload":null}'; ExpectedMsg = 'State change rejected' }
            @{ Code = 422; Json = '{"status":"error","messages":{"name":["Required"]}}'; ExpectedMsg = 'Required' }
        ) {
            $script:errObj = Get-TestJsonHttpError -Code $Code -Json $Json
            Mock Invoke-RestMethod { throw $script:errObj }

            $failure = $null
            try { Get-SnipeitAsset -id 1 -Session $script:testSession -ErrorAction Stop } catch { $failure = $_ }
            $failure.FullyQualifiedErrorId | Should -BeLike 'SnipeitApiError*'
            ($failure.Exception.Message) | Should -BeLike "*$ExpectedMsg*"
        }

        It 'Tags /statuslabels/assets/* responses as SnipeitPS.StatusCount instead of SnipeitPS.Status' {
            Mock Invoke-RestMethod { return [pscustomobject]@{ unexpected = 'shape' } }

            $direct = Invoke-SnipeitMethod -Route '/api/v1/statuslabels/assets/name' -Method Get -Session $script:testSession
            $direct.PSObject.TypeNames[0] | Should -Be 'SnipeitPS.StatusCount'

            $fallback = Get-SnipeitStatusCount -By Type -Session $script:testSession
            $fallback.PSObject.TypeNames[0] | Should -Be 'SnipeitPS.StatusCount'
        }

        It 'Appends and updates offset/limit when paginating a URI that already contains a query string' {
            $script:capturedUris = [System.Collections.Generic.List[string]]::new()
            Mock Invoke-RestMethod {
                $script:capturedUris.Add($Uri)
                $offset = if ($Uri -match 'offset=(\d+)') { [int]$Matches[1] } else { 0 }
                if ($offset -eq 0) {
                    return [pscustomobject]@{
                        total = 4
                        rows  = @([pscustomobject]@{ id = 1 }, [pscustomobject]@{ id = 2 })
                    }
                }
                return [pscustomobject]@{
                    total = 4
                    rows  = @([pscustomobject]@{ id = 3 }, [pscustomobject]@{ id = 4 })
                }
            }

            $rows = @(Invoke-SnipeitMethod -Api '/api/v1/hardware?status=RTD&offset=0' -Method Get -Paginate -Session $script:testSession)
            $script:capturedUris.Count | Should -Be 2
            $script:capturedUris[1] | Should -Match 'status=RTD'
            $script:capturedUris[1] | Should -Match 'offset=2'
            $script:capturedUris[1] | Should -Not -Match 'offset=0'
            ($rows | ForEach-Object { $_.id }) | Should -Be @(1, 2, 3, 4)
        }

        It 'Rejects conflicting -all and -preserveResponse on Get-SnipeitSelectList' {
            Mock Invoke-RestMethod { throw 'Should not reach HTTP when flags conflict' }
            { Get-SnipeitSelectList -EntityType Asset -all -preserveResponse -Session $script:testSession } |
            Should -Throw '*not both*'
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly
        }

        It 'Reports the actual invalid status flag name on Get-SnipeitSelectList' {
            { Get-SnipeitSelectList -EntityType Asset -pending -Session $script:testSession } |
            Should -Throw "*Parameter 'pending' is not supported*"
            { Get-SnipeitSelectList -EntityType Asset -archived -Session $script:testSession } |
            Should -Throw "*Parameter 'archived' is not supported*"
        }
    }
}
