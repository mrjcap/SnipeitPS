BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Custom field collection pagination' {
    InModuleScope SnipeitPS {
        Context '<Getter>' -ForEach @(
            @{ Getter = 'Get-SnipeitCustomField'; Leaf = 'fields' }
            @{ Getter = 'Get-SnipeitFieldset'; Leaf = 'fieldsets' }
        ) {
            BeforeEach {
                $key = [securestring]::new()
                $key.AppendChar([char]'x')
                $key.MakeReadOnly()
                $session = [SnipeitSession]::new('https://pagination.invalid', $key)
                $session.ThrottleLimit = 0
            }

            It 'returns every row in order, even when the server caps the page size' {
                Mock Invoke-RestMethod {
                    $offset = if ($Uri -match '[?&]offset=(\d+)') { [int]$Matches[1] } else { 0 }
                    $rows = switch ($offset) {
                        0 { [pscustomobject]@{ id = 1; name = 'One' }; [pscustomobject]@{ id = 2; name = 'Two' } }
                        2 { [pscustomobject]@{ id = 3; name = 'Three' } }
                        3 { [pscustomobject]@{ id = 4; name = 'Four' } }
                        default { throw "Unexpected offset $offset" }
                    }
                    [pscustomobject]@{ total = 4; rows = @($rows) }
                }
                $rows = @(& $Getter -Session $session -ErrorAction Stop)
                ($rows.id -join ',') | Should -Be '1,2,3,4'
                ($rows.name -join ',') | Should -Be 'One,Two,Three,Four'
                $rows[-1].PSObject.TypeNames[0] | Should -Be $rows[0].PSObject.TypeNames[0]
                Should -Invoke Invoke-RestMethod -Times 3 -Exactly -ParameterFilter {
                    $Method -eq 'GET' -and ([uri]$Uri).AbsolutePath -eq "/api/v1/$Leaf"
                }
            }

            It 'keeps the positional ID and single-object output without a collection request' {
                Mock Invoke-RestMethod { [pscustomobject]@{ id = 42; name = 'Original' } }
                $rows = @(& $Getter 42 -Session $session -ErrorAction Stop)
                $rows.Count | Should -Be 1
                $rows[0].id | Should -Be 42
                $rows[0].name | Should -Be 'Original'
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                    $Method -eq 'GET' -and [string]$Uri -eq "https://pagination.invalid/api/v1/$Leaf/42"
                }
            }

            It 'returns no objects for an empty collection in one request' {
                Mock Invoke-RestMethod { [pscustomobject]@{ total = 0; rows = @() } }
                @(& $Getter -Session $session -ErrorAction Stop).Count | Should -Be 0
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly
            }

            It 'accepts a singleton row then stops at an explicitly empty continuation' {
                Mock Invoke-RestMethod {
                    if ($Uri -match '[?&]offset=2(?:&|$)') { return @{ rows = @() } }
                    if ($Uri -match '[?&]offset=1(?:&|$)') { return @{ rows = @{ id = 2 } } }
                    [pscustomobject]@{ total = 3; rows = @([pscustomobject]@{ id = 1 }) }
                }
                $rows = @(& $Getter -Session $session -ErrorAction Stop)
                ($rows.id -join ',') | Should -Be '1,2'
                Should -Invoke Invoke-RestMethod -Times 3 -Exactly
            }

            It 'reports a malformed continuation without a null pipeline record under the default error action' {
                Mock Invoke-RestMethod {
                    if ($Uri -match '[?&]offset=1(?:&|$)') { return '<html>Login</html>' }
                    [pscustomobject]@{ total = 2; rows = @([pscustomobject]@{ id = 1 }) }
                }
                $caller = [powershell]::Create([System.Management.Automation.RunspaceMode]::CurrentRunspace)
                try {
                    $null = $caller.AddScript({
                            param($command, $testSession)
                            $ErrorActionPreference = 'Continue'
                            $received = [System.Collections.Generic.List[object]]::new()
                            & $command -Session $testSession | ForEach-Object { $received.Add($_) }
                            $received.Count
                        }, $true).AddArgument($Getter).AddArgument($session)
                    $observed = $caller.Invoke()
                    $observed.Count | Should -Be 1
                    $observed[0] | Should -Be 0
                    Should -Invoke Invoke-RestMethod -Times 2 -Exactly
                    $caller.Streams.Error.Count | Should -Be 1
                    $caller.Streams.Error[0].FullyQualifiedErrorId | Should -BeLike 'SnipeitPaginationError,*'
                    $caller.Streams.Error[0].TargetObject.Offset | Should -Be 1
                }
                finally {
                    $caller.Dispose()
                }
            }

            It 'surfaces <FailureCase> on page two without returning a partial list' -ForEach @(
                @{ FailureCase = 'a business error'; Response = [pscustomobject]@{ status = 'error'; messages = 'Second page unavailable' } }
                @{ FailureCase = 'an HTML response'; Response = '<html>Login</html>' }
                @{ FailureCase = 'a singleton array instead of a page object'; Response = @([pscustomobject]@{ rows = @() }) }
                @{ FailureCase = 'missing rows'; Response = [pscustomobject]@{ total = 2 } }
                @{ FailureCase = 'null rows'; Response = @{ total = 2; rows = $null } }
                @{ FailureCase = 'non-collection rows'; Response = @{ total = 2; rows = 'Login' } }
                @{ FailureCase = 'invalid row in collection'; Response = [pscustomobject]@{ total = 2; rows = @('Login') } }
            ) {
                Mock Invoke-RestMethod {
                    if ($Uri -match '[?&]offset=1(?:&|$)') {
                        return ,$Response
                    }
                    [pscustomobject]@{ total = 2; rows = @([pscustomobject]@{ id = 1; name = 'One' }) }
                }
                $received = [System.Collections.Generic.List[object]]::new()
                $failure = $null
                try { & $Getter -Session $session -ErrorAction Stop | ForEach-Object { $received.Add($_) } }
                catch { $failure = $_ }
                $failure.FullyQualifiedErrorId | Should -BeLike 'SnipeitPaginationError,*'
                $failure.TargetObject.Offset | Should -Be 1
                $received.Count | Should -Be 0
                Should -Invoke Invoke-RestMethod -Times 2 -Exactly
            }
        }
    }
}
