BeforeAll {
    $script:repositoryRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $script:repositoryRoot 'SnipeitPS/SnipeitPS.psd1') -Force
}

Describe 'Paginated getter throughput and streaming fail-fast pre-flight' {
    Context 'Paginated getter throughput and streaming fail-fast pre-flight' {
        It 'Defaults -all to limit 500 while honoring explicit -limit and streams page 1 before page 2 on updated getters' {
            InModuleScope 'SnipeitPS' {
                $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
                $session = [SnipeitSession]::new('https://contract.invalid', $key)
                $session.ThrottleLimit = 0

                $script:seenUris = [System.Collections.Generic.List[string]]::new()
                $script:events = [System.Collections.Generic.List[string]]::new()
                Mock Invoke-RestMethod {
                    param($Uri)
                    $script:seenUris.Add([string]$Uri)
                    if ($Uri -match 'offset=1') {
                        $script:events.Add('http:page2')
                        return [pscustomobject]@{ total = 2; rows = @([pscustomobject]@{ id = 2 }) }
                    }
                    $script:events.Add('http:page1')
                    return [pscustomobject]@{ total = 2; rows = @([pscustomobject]@{ id = 1 }) }
                }

                Get-SnipeitUser -all -Session $session | ForEach-Object { $script:events.Add("emit:$($_.id)") }
                $script:events[0] | Should -Be 'http:page1'
                $script:events[1] | Should -Be 'emit:1'
                $script:events[2] | Should -Be 'http:page2'
                $script:events[3] | Should -Be 'emit:2'
                $script:seenUris[0] | Should -Match 'limit=500'
                $script:seenUris[1] | Should -Match 'limit=500'

                $script:seenUris.Clear()
                $null = Get-SnipeitModel -all -limit 25 -Session $session
                $script:seenUris[0] | Should -Match 'limit=25'

                $script:seenUris.Clear()
                $null = Get-SnipeitDashboardActivity -all -Session $session
                $script:seenUris[0] | Should -Match 'limit=500'

                $script:seenUris.Clear()
                $null = Get-SnipeitDashboardSummary -By Category -all -Session $session
                $script:seenUris[0] | Should -Match 'limit=25'
                $script:seenUris[0] | Should -Not -Match 'limit=500'
            }
        }

        It 'Fails fast on Set-SnipeitStatus pre-flight without fetching page 2 when page 1 has a checked-out asset' {
            InModuleScope 'SnipeitPS' {
                $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
                $session = [SnipeitSession]::new('https://contract.invalid', $key)
                $session.ThrottleLimit = 0
                $script:pageCalls = 0

                Mock Invoke-RestMethod {
                    param($Uri, $Method)
                    if ($Method -eq 'GET' -and $Uri -match '/statuslabels/7$') {
                        return [pscustomobject]@{ id = 7; type = 'deployable'; color = '#000'; show_in_nav = $true; default_label = $false }
                    }
                    if ($Method -eq 'GET' -and $Uri -match '/statuslabels/7/assetlist') {
                        $script:pageCalls++
                        if ($Uri -match 'offset=1') {
                            throw 'Page 2 should never be requested after a checked-out asset is seen on page 1'
                        }
                        return [pscustomobject]@{
                            total = 1000
                            rows  = @([pscustomobject]@{ id = 101; assigned_to = [pscustomobject]@{ id = 5 } })
                        }
                    }
                    throw "Unexpected HTTP call: $Method $Uri"
                }

                $prevSkip = $env:SNIPEITPS_SKIP_PREFLIGHT
                try {
                    Remove-Item Env:SNIPEITPS_SKIP_PREFLIGHT -ErrorAction SilentlyContinue
                    { Set-SnipeitStatus -id 7 -type archived -Session $session -Confirm:$false } |
                        Should -Throw '*checked-out assets*'
                    $script:pageCalls | Should -Be 1
                }
                finally {
                    if ($null -eq $prevSkip) { Remove-Item Env:SNIPEITPS_SKIP_PREFLIGHT -ErrorAction SilentlyContinue } else { $env:SNIPEITPS_SKIP_PREFLIGHT = $prevSkip }
                }
            }
        }
    }
}
