BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Register-SnipeitCustomField pipeline binding and Get-SnipeitFieldsetField positional binding' {
    InModuleScope 'SnipeitPS' {
        BeforeEach {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
            $script:testSession = [SnipeitSession]::new('https://contract.invalid', $key)
            $script:testSession.ThrottleLimit = 0
            Mock Invoke-RestMethod { throw 'Unexpected unmocked Invoke-RestMethod call' }
            Mock Invoke-WebRequest { throw 'Unexpected unmocked Invoke-WebRequest call' }
        }

        Context 'Register-SnipeitCustomField pipeline URI evaluation' {
            It 'Posts each piped field object to its own tokenized /api/v1/fields/{id}/associate route instead of /fields/0/associate' {
                $script:capturedCalls = [System.Collections.Generic.List[object]]::new()
                Mock Invoke-SnipeitMethod {
                    param($Route, $RouteTokens, $PathParameter, $Method, $Body, $Session)
                    $tokens = if ($RouteTokens) { $RouteTokens } else { $PathParameter }
                    $script:capturedCalls.Add(@{ Route = $Route; PathParameter = $tokens; Method = $Method; Body = $Body; Session = $Session })
                    return [pscustomobject]@{ status = 'success'; id = $tokens['id'] }
                }

                $items = @(
                    [pscustomobject]@{ id = 11 }
                    [pscustomobject]@{ id = 22 }
                )

                $res = @($items | Register-SnipeitCustomField -fieldset_id 5 -order 2 -Session $script:testSession -Confirm:$false)
                $res.Count | Should -Be 2
                $script:capturedCalls.Count | Should -Be 2
                $script:capturedCalls[0].Route | Should -Be '/api/v1/fields/{id}/associate'
                $script:capturedCalls[0].PathParameter['id'] | Should -Be 11
                $script:capturedCalls[1].Route | Should -Be '/api/v1/fields/{id}/associate'
                $script:capturedCalls[1].PathParameter['id'] | Should -Be 22
                $script:capturedCalls[0].Method | Should -Be 'POST'
                $script:capturedCalls[0].Body['fieldset_id'] | Should -Be 5
                $script:capturedCalls[0].Body['order'] | Should -Be 2
                $script:capturedCalls[1].Body['fieldset_id'] | Should -Be 5
                [object]::ReferenceEquals($script:capturedCalls[0].Body, $script:capturedCalls[1].Body) | Should -BeFalse
            }
        }

        Context 'Get-SnipeitFieldsetField unambiguous positional binding' {
            It 'Resolves Get-SnipeitFieldsetField 3 $session unambiguously without Position collision' {
                $script:capturedCalls = [System.Collections.Generic.List[object]]::new()
                Mock Invoke-SnipeitMethod {
                    param($Route, $RouteTokens, $PathParameter, $Method, $Session)
                    $tokens = if ($RouteTokens) { $RouteTokens } else { $PathParameter }
                    $script:capturedCalls.Add(@{ Route = $Route; RouteTokens = $tokens; Method = $Method; Session = $Session })
                    return @([pscustomobject]@{ id = 99; name = 'MAC' })
                }

                $res = @(Get-SnipeitFieldsetField 3 $script:testSession)
                $res.Count | Should -Be 1
                $script:capturedCalls.Count | Should -Be 1
                $script:capturedCalls[0].Route | Should -Be '/api/v1/fieldsets/{id}/fields'
                $script:capturedCalls[0].RouteTokens['id'] | Should -Be 3
                $script:capturedCalls[0].Session | Should -Be $script:testSession
            }

            It 'Still accepts -model_id as a named parameter alongside -Session' {
                $script:capturedCalls = [System.Collections.Generic.List[object]]::new()
                Mock Invoke-SnipeitMethod {
                    param($Route, $RouteTokens, $PathParameter, $Method, $Session)
                    $tokens = if ($RouteTokens) { $RouteTokens } else { $PathParameter }
                    $script:capturedCalls.Add(@{ Route = $Route; RouteTokens = $tokens; Method = $Method; Session = $Session })
                    return @([pscustomobject]@{ id = 99; defaultValue = 'abc' })
                }

                $res = @(Get-SnipeitFieldsetField -id 3 -model_id 7 -Session $script:testSession)
                $res.Count | Should -Be 1
                $script:capturedCalls[0].Route | Should -Be '/api/v1/fieldsets/{fieldset}/fields/{model}'
                $script:capturedCalls[0].RouteTokens['fieldset'] | Should -Be 3
                $script:capturedCalls[0].RouteTokens['model'] | Should -Be 7
            }

            It 'Declares unique parameter positions on Get-SnipeitFieldsetField' {
                $cmd = Get-Command Get-SnipeitFieldsetField -Module SnipeitPS
                $positions = @($cmd.ParameterSets[0].Parameters | Where-Object { $_.Position -ge 0 } | ForEach-Object { $_.Position })
                $unique = @($positions | Select-Object -Unique)
                $positions.Count | Should -Be $unique.Count
            }
        }
    }
}
