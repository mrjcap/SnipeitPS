BeforeAll {
    $script:repositoryRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $script:repositoryRoot 'SnipeitPS/SnipeitPS.psd1') -Force
    $script:mcpServerPath = Join-Path $script:repositoryRoot 'mcp/SnipeitMcpServer.ps1'
}

Describe 'Asset lifecycle, bulk chunking, pipeline routing, and MCP safety' {
    Context 'Sync-SnipeitAsset check-in abort, case drift, and custom_fields idempotency' {
        BeforeEach {
            InModuleScope 'SnipeitPS' {
                $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
                $script:safetySession = [SnipeitSession]::new('https://contract.invalid', $key)
                $script:safetySession.ThrottleLimit = 0
                $script:prevSkipPreflight = $env:SNIPEITPS_SKIP_PREFLIGHT
                $env:SNIPEITPS_SKIP_PREFLIGHT = $null
            }
        }

        AfterEach {
            InModuleScope 'SnipeitPS' {
                $env:SNIPEITPS_SKIP_PREFLIGHT = $script:prevSkipPreflight
            }
        }

        It 'Aborts Sync-SnipeitAsset -Ensure Absent without deleting when check-in fails with a non-terminating error' {
            InModuleScope 'SnipeitPS' {
                $env:SNIPEITPS_SKIP_PREFLIGHT = '1'
                Mock Invoke-RestMethod {
                    param($Uri, $Method)
                    if ($Method -eq 'GET' -and $Uri -like '*/hardware/bytag/TAG-77*') {
                        return [pscustomobject]@{
                            id          = 77
                            asset_tag   = 'TAG-77'
                            assigned_to = [pscustomobject]@{ id = 9; type = 'user' }
                            components  = @()
                        }
                    }
                    if ($Method -eq 'POST' -and $Uri -like '*/hardware/77/checkin*') {
                        return [pscustomobject]@{ status = 'error'; messages = 'Check-in forbidden'; payload = $null }
                    }
                    throw "Unexpected HTTP call after failed check-in: $Method $Uri"
                }

                { Sync-SnipeitAsset -asset_tag 'TAG-77' -Ensure Absent -Session $script:safetySession -Confirm:$false } |
                Should -Throw '*Check-in forbidden*'
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Method -eq 'POST' -and $Uri -like '*/hardware/77/checkin*' }
                Should -Invoke Invoke-RestMethod -Times 0 -Exactly -ParameterFilter { $Method -eq 'DELETE' }
            }
        }

        It 'Detects case-only drift in name, serial, notes, and custom_fields while remaining idempotent on display-name custom_fields' {
            InModuleScope 'SnipeitPS' {
                $script:patchBodies = [System.Collections.Generic.List[object]]::new()
                Mock Invoke-RestMethod {
                    param($Uri, $Method, $Body)
                    if ($Method -eq 'GET' -and $Uri -like '*/hardware/bytag/TAG-CASE*') {
                        return [pscustomobject]@{
                            id            = 10
                            asset_tag     = 'TAG-CASE'
                            name          = 'core router'
                            serial        = 'sn-100'
                            notes         = 'rack a'
                            custom_fields = [pscustomobject]@{
                                'MAC Address' = [pscustomobject]@{
                                    field = '_snipeit_mac_address_1'
                                    value = 'AA:BB:CC:DD:EE:FF'
                                }
                            }
                        }
                    }
                    if ($Method -eq 'Patch' -and $Uri -like '*/hardware/10*') {
                        $script:patchBodies.Add(([System.Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json))
                        return [pscustomobject]@{ status = 'success'; payload = [pscustomobject]@{ id = 10 } }
                    }
                    throw "Unexpected HTTP call: $Method $Uri"
                }

                $idempotent = Sync-SnipeitAsset -asset_tag 'TAG-CASE' -name 'core router' -serial 'sn-100' -notes 'rack a' `
                    -customfields @{ '_snipeit_mac_address_1' = 'AA:BB:CC:DD:EE:FF' } -Session $script:safetySession -Confirm:$false
                $idempotent.id | Should -Be 10
                $script:patchBodies.Count | Should -Be 0

                $null = Sync-SnipeitAsset -asset_tag 'TAG-CASE' -name 'Core Router' -Session $script:safetySession -Confirm:$false
                $null = Sync-SnipeitAsset -asset_tag 'TAG-CASE' -serial 'SN-100' -Session $script:safetySession -Confirm:$false
                $null = Sync-SnipeitAsset -asset_tag 'TAG-CASE' -notes 'Rack A' -Session $script:safetySession -Confirm:$false
                $null = Sync-SnipeitAsset -asset_tag 'TAG-CASE' -customfields @{ '_snipeit_mac_address_1' = 'aa:bb:cc:dd:ee:ff' } -Session $script:safetySession -Confirm:$false

                $script:patchBodies.Count | Should -Be 4
                $script:patchBodies[0].name | Should -BeExactly 'Core Router'
                $script:patchBodies[1].serial | Should -BeExactly 'SN-100'
                $script:patchBodies[2].notes | Should -BeExactly 'Rack A'
                $script:patchBodies[3].'_snipeit_mac_address_1' | Should -BeExactly 'aa:bb:cc:dd:ee:ff'
            }
        }

        It 'Matches Snipe-IT custom_fields stored as generic dictionaries by field column name' {
            InModuleScope 'SnipeitPS' {
                $innerField = [System.Collections.Generic.Dictionary[string, object]]::new()
                $innerField.Add('field', '_snipeit_asset_owner_2')
                $innerField.Add('value', 'Ops')
                $outerFields = [System.Collections.Generic.Dictionary[string, object]]::new()
                $outerFields.Add('Asset Owner', $innerField)

                Mock Get-SnipeitAsset {
                    [pscustomobject]@{ id = 11; asset_tag = 'TAG-DICT'; custom_fields = $outerFields }
                }
                Mock Set-SnipeitAsset { throw 'Must not PATCH matching custom field' }

                $res = Sync-SnipeitAsset -asset_tag 'TAG-DICT' -customfields @{ '_snipeit_asset_owner_2' = 'Ops' } -Session $script:safetySession -Confirm:$false
                $res.id | Should -Be 11
                Should -Invoke Set-SnipeitAsset -Times 0 -Exactly
            }
        }
    }

    Context 'Set-SnipeitAsset bulk chunking' {
        It 'Chunks 250 IDs into 100, 100, and 50 IDs and keeps 101st singleton chunk as an array' {
            InModuleScope 'SnipeitPS' {
                $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
                $session = [SnipeitSession]::new('https://contract.invalid', $key)
                $session.ThrottleLimit = 0
                $script:bulkChunks = [System.Collections.Generic.List[object]]::new()

                Mock Invoke-RestMethod {
                    param($Uri, $Method, $Body)
                    $json = [System.Text.Encoding]::UTF8.GetString($Body)
                    $script:bulkChunks.Add([pscustomobject]@{ Raw = $json; Parsed = ($json | ConvertFrom-Json) })
                    [pscustomobject]@{ status = 'success'; messages = 'Updated'; results = @() }
                }

                $null = Set-SnipeitAsset -id (1..250) -notes 'Chunked bulk' -Session $session -Confirm:$false
                $script:bulkChunks.Count | Should -Be 3
                @($script:bulkChunks | ForEach-Object { @($_.Parsed.ids).Count }) | Should -Be @(100, 100, 50)
                $script:bulkChunks[0].Parsed.ids[0] | Should -Be 1
                $script:bulkChunks[2].Parsed.ids[-1] | Should -Be 250

                $script:bulkChunks.Clear()
                $null = Set-SnipeitAsset -id (1..101) -notes 'Singleton tail' -Session $session -Confirm:$false
                $script:bulkChunks.Count | Should -Be 2
                $script:bulkChunks[1].Raw | Should -Match '"ids":\[101\]'
            }
        }
    }

    Context 'Get-SnipeitAsset pipeline entity routing and streaming' {
        BeforeEach {
            InModuleScope 'SnipeitPS' {
                $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
                $script:pipeSession = [SnipeitSession]::new('https://contract.invalid', $key)
                $script:pipeSession.ThrottleLimit = 0
            }
        }

        It 'Routes piped SnipeitPS.User and SnipeitPS.Component safely and rejects mismatched SnipeitPS entity types' {
            InModuleScope 'SnipeitPS' {
                $script:requestedUris = [System.Collections.Generic.List[string]]::new()
                Mock Invoke-RestMethod {
                    param($Uri)
                    $script:requestedUris.Add([string]$Uri)
                    [pscustomobject]@{ total = 1; rows = @([pscustomobject]@{ id = 900; asset_tag = 'A-900' }) }
                }

                $user = [pscustomobject]@{ PSTypeName = 'SnipeitPS.User'; id = 42; username = 'alice' }
                $null = $user | Get-SnipeitAsset -Session $script:pipeSession
                $script:requestedUris[0] | Should -Match '/api/v1/users/42/assets'
                $script:requestedUris[0] | Should -Not -Match '/api/v1/hardware/42'

                $comp = [pscustomobject]@{ PSTypeName = 'SnipeitPS.Component'; id = 17; name = 'RAM' }
                $null = $comp | Get-SnipeitAsset -Session $script:pipeSession
                $script:requestedUris[1] | Should -Match '/api/v1/components/17/assets'

                $asset = [pscustomobject]@{ PSTypeName = 'SnipeitPS.Asset'; id = 88; asset_tag = 'A-88' }
                $null = $asset | Get-SnipeitAsset -Session $script:pipeSession
                $script:requestedUris[2] | Should -Match '/api/v1/hardware/88'

                $location = [pscustomobject]@{ PSTypeName = 'SnipeitPS.Location'; id = 9; name = 'HQ' }
                { $location | Get-SnipeitAsset -Session $script:pipeSession } | Should -Throw '*SnipeitPS.Location*'
                $script:requestedUris.Count | Should -Be 3
            }
        }

        It 'Streams page 1 before requesting page 2 and defaults -all to limit 500' {
            InModuleScope 'SnipeitPS' {
                $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
                $session = [SnipeitSession]::new('https://contract.invalid', $key)
                $session.ThrottleLimit = 0
                $script:events = [System.Collections.Generic.List[string]]::new()
                $script:seenLimits = [System.Collections.Generic.List[string]]::new()

                Mock Invoke-RestMethod {
                    param($Uri)
                    if ([string]$Uri -match 'limit=(\d+)') {
                        $script:seenLimits.Add($Matches[1])
                    }
                    if ([string]$Uri -match 'offset=1') {
                        $script:events.Add('fetch:page2')
                        return [pscustomobject]@{ total = 2; rows = @([pscustomobject]@{ id = 2 }) }
                    }
                    $script:events.Add('fetch:page1')
                    return [pscustomobject]@{ total = 2; rows = @([pscustomobject]@{ id = 1 }) }
                }

                $received = [System.Collections.Generic.List[int]]::new()
                Get-SnipeitAsset -all -Session $session | ForEach-Object {
                    $script:events.Add("emit:$($_.id)")
                    $received.Add($_.id)
                }

                $received.ToArray() | Should -Be @(1, 2)
                $script:events.ToArray() | Should -Be @('fetch:page1', 'emit:1', 'fetch:page2', 'emit:2')
                $script:seenLimits[0] | Should -Be '500'
            }
        }
    }

    Context 'Headless MCP server confirmation handling' {
        It 'Passes -Confirm:$false on snipeit_sync_asset and snipeit_create_asset in NonInteractive stdio mode' {
            $stubDir = Join-Path $TestDrive 'mcp-stub'
            New-Item -ItemType Directory -Path $stubDir -Force | Out-Null
            $psm1 = Join-Path $stubDir 'SnipeitPS.psm1'
            $psd1 = Join-Path $stubDir 'SnipeitPS.psd1'

            @'
function Connect-SnipeitPS { param($url, $apiKey) }
function New-SnipeitAsset {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    param($status_id, $model_id, $asset_tag, $name, $serial, $notes)
    if ($PSCmdlet.ShouldProcess("Asset $asset_tag", 'Create')) {
        [pscustomobject]@{ id = 101; asset_tag = $asset_tag; confirmBound = $PSBoundParameters.ContainsKey('Confirm'); confirmVal = [bool]$PSBoundParameters['Confirm'] }
    }
}
function Sync-SnipeitAsset {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    param($asset_tag, $name, $model_id, $status_id, $Ensure)
    if ($PSCmdlet.ShouldProcess("Asset $asset_tag", 'Sync')) {
        [pscustomobject]@{ id = 202; asset_tag = $asset_tag; confirmBound = $PSBoundParameters.ContainsKey('Confirm'); confirmVal = [bool]$PSBoundParameters['Confirm'] }
    }
}
Export-ModuleMember -Function Connect-SnipeitPS, New-SnipeitAsset, Sync-SnipeitAsset
'@ | Set-Content -LiteralPath $psm1 -Encoding UTF8

            @'
@{
    RootModule = 'SnipeitPS.psm1'
    ModuleVersion = '2.0.2'
    GUID = '11111111-2222-3333-4444-555555555555'
    FunctionsToExport = @('Connect-SnipeitPS', 'New-SnipeitAsset', 'Sync-SnipeitAsset')
}
'@ | Set-Content -LiteralPath $psd1 -Encoding UTF8

            $engine = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
            $oldUrl = $env:SNIPEIT_MCP_URL
            $oldKey = $env:SNIPEIT_MCP_API_KEY
            $oldWrites = $env:SNIPEIT_MCP_ENABLE_WRITES
            try {
                $env:SNIPEIT_MCP_URL = 'https://contract.invalid'
                $env:SNIPEIT_MCP_API_KEY = 'test-only-key'
                $env:SNIPEIT_MCP_ENABLE_WRITES = 'true'

                $proc = [System.Diagnostics.Process]::new()
                $proc.StartInfo = [System.Diagnostics.ProcessStartInfo]::new()
                $proc.StartInfo.FileName = $engine
                $proc.StartInfo.Arguments = '-NoProfile -NonInteractive -File "' + $script:mcpServerPath + '" -ModulePath "' + $psd1 + '"'
                $proc.StartInfo.UseShellExecute = $false
                $proc.StartInfo.RedirectStandardInput = $true
                $proc.StartInfo.RedirectStandardOutput = $true
                $proc.StartInfo.RedirectStandardError = $true
                try {
                    $null = $proc.Start()
                    $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
                    $stderrTask = $proc.StandardError.ReadToEndAsync()
                    $proc.StandardInput.WriteLine('{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"snipeit_sync_asset","arguments":{"asset_tag":"MCP-1","Ensure":"Present"}}}')
                    $proc.StandardInput.WriteLine('{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"snipeit_create_asset","arguments":{"status_id":1,"model_id":2,"asset_tag":"MCP-2"}}}')
                    $proc.StandardInput.Close()
                    $proc.WaitForExit(30000) | Should -BeTrue
                    $stdout = $stdoutTask.GetAwaiter().GetResult()
                    $stderr = $stderrTask.GetAwaiter().GetResult()
                    $proc.ExitCode | Should -Be 0 -Because "stderr: $stderr"
                }
                finally {
                    $proc.Dispose()
                }

                $lines = @($stdout -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                $lines.Count | Should -Be 2
                $r1 = $lines[0] | ConvertFrom-Json
                $r2 = $lines[1] | ConvertFrom-Json
                $r1.result.isError | Should -BeFalse
                $r2.result.isError | Should -BeFalse
                $p1 = $r1.result.content[0].text | ConvertFrom-Json
                $p2 = $r2.result.content[0].text | ConvertFrom-Json
                $p1.confirmBound | Should -BeTrue
                $p1.confirmVal | Should -BeFalse
                $p2.confirmBound | Should -BeTrue
                $p2.confirmVal | Should -BeFalse
            }
            finally {
                if ($null -eq $oldUrl) { Remove-Item Env:SNIPEIT_MCP_URL -ErrorAction SilentlyContinue } else { $env:SNIPEIT_MCP_URL = $oldUrl }
                if ($null -eq $oldKey) { Remove-Item Env:SNIPEIT_MCP_API_KEY -ErrorAction SilentlyContinue } else { $env:SNIPEIT_MCP_API_KEY = $oldKey }
                if ($null -eq $oldWrites) { Remove-Item Env:SNIPEIT_MCP_ENABLE_WRITES -ErrorAction SilentlyContinue } else { $env:SNIPEIT_MCP_ENABLE_WRITES = $oldWrites }
            }
        }
    }
}
