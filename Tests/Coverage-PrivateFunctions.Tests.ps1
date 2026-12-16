BeforeAll {
    Import-Module "$PSScriptRoot\..\SnipeitPS\SnipeitPS.psd1" -Force
}

Describe "ConvertTo-GetParameter" {
    It "Converts hashtable to URL query string" {
        InModuleScope 'SnipeitPS' {
            $result = ConvertTo-GetParameter @{limit=50; search='test' }
            $result | Should -BeLike "?*limit=50*"
            $result | Should -BeLike "*search=test*"
        }
    }

    It "URL-encodes special characters" {
        InModuleScope 'SnipeitPS' {
            $result = ConvertTo-GetParameter @{search='hello world' }
            $result | Should -BeLike "*hello+world*"
        }
    }

    It "Returns string starting with ? and no trailing &" {
        InModuleScope 'SnipeitPS' {
            $result = ConvertTo-GetParameter @{offset=0 }
            $result | Should -BeLike '?offset=0'
            $result | Should -Not -BeLike '*&'
        }
    }
}

Describe "Test-SnipeitPSConnection" {
    It "Returns true when API responds" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return [PSCustomObject]@{ total = 1; rows = @([PSCustomObject]@{ id = 1 }) } }
            $result = Test-SnipeitPSConnection
            $result | Should -Be $true
        }
    }

    It "Returns false when API returns nothing" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-SnipeitMethod { return $null }
            $result = Test-SnipeitPSConnection
            $result | Should -Be $false
        }
    }
}

Describe "Get-ParameterValue" {
    It "Extracts declared non-empty command defaults without dot-sourcing or leaking caller local variables" {
        InModuleScope 'SnipeitPS' {
            function Invoke-SampleParameterCaller {
                [CmdletBinding()]
                param(
                    [int]$limit = 50,
                    [string]$order = 'desc',
                    [bool]$is_warranty = $false,
                    [switch]$all,
                    [string]$leaked_name
                )

                $leaked_name = 'should-not-leak'
                return Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters
            }

            $result = Invoke-SampleParameterCaller
            $result['limit'] | Should -Be 50
            $result['order'] | Should -Be 'desc'
            $result.ContainsKey('is_warranty') | Should -BeFalse
            $result.ContainsKey('all') | Should -BeFalse
            $result.ContainsKey('leaked_name') | Should -BeFalse
        }
    }

    It "Preserves explicit bound values including false, empty strings, and converts switches to booleans" {
        InModuleScope 'SnipeitPS' {
            $cmd = Get-Command Get-SnipeitAsset
            $bound = @{
                limit  = 0
                search = ''
                all    = [System.Management.Automation.SwitchParameter]::new($true)
            }
            $result = Get-ParameterValue -Command $cmd -BoundParameters $bound
            $result['limit'] | Should -Be 0
            $result['search'] | Should -Be ''
            $result['all'] | Should -BeOfType [bool]
            $result['all'] | Should -BeTrue
        }
    }

    It "Supports direct invocation with Parameters and explicit DefaultValues" {
        InModuleScope 'SnipeitPS' {
            $cmd = Get-Command Get-SnipeitAsset
            $result = Get-ParameterValue -Parameters $cmd.Parameters -BoundParameters ([ordered]@{ search = 'Laptop' }) -DefaultValues ([ordered]@{ limit = 25 })
            $result['search'] | Should -Be 'Laptop'
            $result['limit'] | Should -Be 25
            $result.ContainsKey('Session') | Should -BeFalse
        }
    }

    It "Skips non-constant default expressions without throwing" {
        InModuleScope 'SnipeitPS' {
            function Invoke-DynamicDefaultCaller {
                [CmdletBinding()]
                param(
                    [datetime]$created_at = (Get-Date),
                    [string]$order = 'asc'
                )

                return Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters
            }

            $result = Invoke-DynamicDefaultCaller
            $result['order'] | Should -Be 'asc'
            $result.ContainsKey('created_at') | Should -BeFalse
        }
    }

    It "Prefers BoundParameters over explicit DefaultValues for the same key" {
        InModuleScope 'SnipeitPS' {
            $cmd = Get-Command Get-SnipeitAsset
            $result = Get-ParameterValue -Command $cmd -BoundParameters @{ limit = 10 } -DefaultValues @{ limit = 25 }
            $result['limit'] | Should -Be 10
        }
    }

    It "Coerces declared AST defaults to ParameterType before implied-default filtering" {
        InModuleScope 'SnipeitPS' {
            function Invoke-CoercedDefaultCaller {
                [CmdletBinding()]
                param(
                    [int]$zero_limit = '00',
                    [int]$nonzero_limit = '25'
                )

                return Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters
            }

            $result = Invoke-CoercedDefaultCaller
            $result.ContainsKey('zero_limit') | Should -BeFalse
            $result['nonzero_limit'] | Should -BeOfType [int]
            $result['nonzero_limit'] | Should -Be 25
        }
    }

    It "Returns isolated copies of cached mutable hashtable, array, and converted List defaults across calls" {
        InModuleScope 'SnipeitPS' {
            function Invoke-MutableDefaultCaller {
                [CmdletBinding()]
                param(
                    [hashtable]$meta = @{ nested = @{ tag = 'orig' }; items = @('a') },
                    [string[]]$tags = @('first'),
                    [System.Collections.Generic.List[hashtable]]$entries = @(@{ tag = 'orig' })
                )

                return Get-ParameterValue -Command $MyInvocation.MyCommand -BoundParameters $PSBoundParameters
            }

            $first = Invoke-MutableDefaultCaller
            $first['meta']['nested']['tag'] = 'mutated'
            $first['meta']['items'][0] = 'z'
            $first['tags'][0] = 'changed'
            $first['entries'][0]['tag'] = 'mutated'

            $second = Invoke-MutableDefaultCaller
            $second['meta']['nested']['tag'] | Should -Be 'orig'
            $second['meta']['items'][0] | Should -Be 'a'
            $second['tags'][0] | Should -Be 'first'
            $second['entries'][0]['tag'] | Should -Be 'orig'
        }
    }
}

Describe "Invoke-SnipeitMethod - Connect credentials (PS7)" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Uses Connect path with PS7 credential conversion" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'success'; payload = [PSCustomObject]@{ id = 1; name = 'Test' } } }
            $result = Invoke-SnipeitMethod -Api "/api/v1/hardware/1"
            $result.id | Should -Be 1
            $script:IsPowerShell7 | Should -Be ($PSVersionTable.PSVersion.Major -ge 7)
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter { $Headers.Authorization -eq 'Bearer testapikey' }
        }
    }
}

Describe "Invoke-SnipeitMethod - Connect credentials (PS5)" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $false
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Uses Connect path with PS5 credential conversion" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'success'; payload = [PSCustomObject]@{ id = 2; name = 'PS5Test' } } }
            $result = Invoke-SnipeitMethod -Api "/api/v1/hardware/2"
            $result.id | Should -Be 2
        }
    }
}

Describe "Invoke-SnipeitMethod - No credentials" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = $null
            $SnipeitPSSession.apiKey = $null
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Throws when no credentials are configured" {
        InModuleScope 'SnipeitPS' {
            { Invoke-SnipeitMethod -Api "/api/v1/hardware" } | Should -Throw "Please use Connect-SnipeitPS*"
        }
    }
}

Describe "Invoke-SnipeitMethod - POST without Body" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Throws ArgumentException for POST without Body" {
        InModuleScope 'SnipeitPS' {
            { Invoke-SnipeitMethod -Api "/api/v1/hardware" -Method POST } | Should -Throw "*Body*"
        }
    }

    It "Throws ArgumentException for PUT without Body" {
        InModuleScope 'SnipeitPS' {
            { Invoke-SnipeitMethod -Api "/api/v1/hardware" -Method PUT } | Should -Throw "*Body*"
        }
    }

    It "Throws ArgumentException for PATCH without Body" {
        InModuleScope 'SnipeitPS' {
            { Invoke-SnipeitMethod -Api "/api/v1/hardware" -Method PATCH } | Should -Throw "*Body*"
        }
    }
}

Describe "Invoke-SnipeitMethod - Response handling" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Returns payload from successful response" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'success'; payload = [PSCustomObject]@{ id = 5; name = 'Laptop' } } }
            $result = Invoke-SnipeitMethod -Api "/api/v1/hardware/5"
            $result.id | Should -Be 5
            $result.name | Should -Be 'Laptop'
        }
    }

    It "Returns rows from search response" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ rows = @([PSCustomObject]@{id=1 }, [PSCustomObject]@{id=2 }); total = 2 } }
            $result = Invoke-SnipeitMethod -Api "/api/v1/hardware"
            $result.Count | Should -Be 2
        }
    }

    It "Returns payload for success status (e.g. delete)" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'success'; payload = $null } }
            $result = Invoke-SnipeitMethod -Api "/api/v1/hardware/1" -Method DELETE -Body @{note='test' }
            $result | Should -BeNullOrEmpty
        }
    }

    It "Returns null for total=0 response" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ total = 0 } }
            $result = Invoke-SnipeitMethod -Api "/api/v1/hardware"
            $result | Should -BeNullOrEmpty
        }
    }

    It "Returns whole response as fallback (direct object)" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ id = 42; name = 'Direct' } }
            $result = Invoke-SnipeitMethod -Api "/api/v1/hardware/42"
            $result.name | Should -Be 'Direct'
            $result.id | Should -Be 42
        }
    }

    It "Writes error for error status response" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'error'; messages = 'Asset not found' } }
            $result = Invoke-SnipeitMethod -Api "/api/v1/hardware/999" -ErrorVariable err -ErrorAction SilentlyContinue
            $err.Count | Should -BeGreaterThan 0
        }
    }

    It "Writes error for Unauthorized response" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ StatusCode = 'Unauthorized' } }
            $result = Invoke-SnipeitMethod -Api "/api/v1/hardware" -ErrorVariable err -ErrorAction SilentlyContinue
            $err.Count | Should -BeGreaterThan 0
        }
    }

    It "Handles Invoke-RestMethod throwing (catch block)" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { throw "Connection refused" }
            $transportErrors = @()
            $result = Invoke-SnipeitMethod -Api "/api/v1/hardware" -ErrorAction SilentlyContinue -ErrorVariable transportErrors
            $result | Should -BeNullOrEmpty
            $transportError = @($transportErrors | Where-Object FullyQualifiedErrorId -Like 'SnipeitTransportError*')
            $transportError.Count | Should -Be 1
            $transportError[0].Exception.Message | Should -Match 'Connection refused'
            $transportError[0].CategoryInfo.Category | Should -Be 'ConnectionError'
        }
    }

    It 'Honors ErrorAction Stop for transport and API business errors' {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { throw 'Connection refused' }
            { Invoke-SnipeitMethod -Api '/api/v1/hardware' -ErrorAction Stop } | Should -Throw '*Connection refused*'
            Mock Invoke-RestMethod { [pscustomobject]@{ status = 'error'; messages = 'Denied'; results = @(@{ id = 1; status = 'error' }) } }
            $caught = $null
            try { Invoke-SnipeitMethod -Api '/api/v1/hardware' -ErrorAction Stop } catch { $caught = $_ }
            $caught.FullyQualifiedErrorId | Should -Match 'SnipeitApiError'
            $caught.TargetObject.results[0].id | Should -Be 1
        }
    }

    It "Handles null response from Invoke-RestMethod" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { return $null }
            $result = Invoke-SnipeitMethod -Api "/api/v1/hardware"
            $result | Should -BeNullOrEmpty
        }
    }
}

Describe "Invoke-SnipeitMethod - GET with GetParameters" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Appends GetParameters to URI (covers ConvertTo-GetParameter integration)" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ total = 0 } }
            Invoke-SnipeitMethod -Api "/api/v1/hardware" -GetParameters @{limit=50; offset=0 }
            Should -Invoke Invoke-RestMethod -Times 1 -ParameterFilter { $Uri -like "*limit=50*" }
        }
    }
}

Describe "Invoke-SnipeitMethod - POST with Body" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Sends JSON-encoded body for POST" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'success'; payload = [PSCustomObject]@{ id = 1 } } }
            Invoke-SnipeitMethod -Api "/api/v1/hardware" -Method POST -Body @{name='test'; status_id=1 }
            Should -Invoke Invoke-RestMethod -Times 1 -ParameterFilter { $null -ne $Body }
        }
    }
}

Describe "Invoke-SnipeitMethod - Image upload (PS7)" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Handles image upload with multipart form on PS7" {
        InModuleScope 'SnipeitPS' {
            $tempFile = [System.IO.Path]::GetTempFileName()
            try {
                Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'success'; payload = [PSCustomObject]@{ id = 1 } } }
                [System.IO.File]::WriteAllBytes($tempFile, [byte[]](0x89, 0x50, 0x4E, 0x47))
                $body = @{ image = $tempFile; name = 'test'; status_id = 1; model_id = 1 }
                Invoke-SnipeitMethod -Api "/api/v1/hardware/1" -Method PUT -Body $body
                if ($PSVersionTable.PSVersion.Major -ge 7) {
                    Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                        $Method -eq 'POST' -and $Form.image -is [System.IO.FileInfo] -and $Form._method -eq 'PUT'
                    }
                }
                else {
                    Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                        $payload = [System.Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json
                        $Method -eq 'PUT' -and $payload.image -match '^data:[^;]+;base64,iVBORw==$'
                    }
                }
            }
            finally {
                Remove-Item $tempFile -ErrorAction SilentlyContinue
            }
        }
    }
}

Describe "Invoke-SnipeitMethod - Image upload (PS5 base64 path)" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $false
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Exercises PS5 base64 image encoding code path" {
        InModuleScope 'SnipeitPS' {
            $tempFile = [System.IO.Path]::GetTempFileName()
            try {
                [System.IO.File]::WriteAllBytes($tempFile, [byte[]](0x89, 0x50, 0x4E, 0x47))
                Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'success'; payload = [PSCustomObject]@{ id = 1 } } }
                $body = @{ image = $tempFile; name = 'test'; status_id = 1; model_id = 1 }
                $result = Invoke-SnipeitMethod -Api "/api/v1/hardware/1" -Method PUT -Body $body
                Should -Invoke Invoke-RestMethod -Times 1
            }
            finally {
                Remove-Item $tempFile -ErrorAction SilentlyContinue
            }
        }
    }
}

Describe "Invoke-SnipeitMethod - Image upload error (bad path)" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Writes error when image file path is invalid" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'success'; payload = [PSCustomObject]@{ id = 1 } } }
            $body = @{ image = 'C:\nonexistent\fake.jpg'; name = 'test'; status_id = 1 }
            Invoke-SnipeitMethod -Api "/api/v1/hardware/1" -Method PUT -Body $body -ErrorVariable err -ErrorAction SilentlyContinue
            $err.Count | Should -BeGreaterThan 0
        }
    }
}

Describe "Invoke-SnipeitMethod - File upload (PS7)" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Handles file upload with multipart streaming on PS5 and PS7" {
        InModuleScope 'SnipeitPS' {
            $tempFile = [System.IO.Path]::GetTempFileName()
            try {
                [System.IO.File]::WriteAllText($tempFile, 'upload-content')
                $script:capturedUploadRequest = $null
                Mock Invoke-RestMethod {
                    $script:capturedUploadRequest = @{
                        Method      = $Method
                        ContentType = $Headers['Content-Type']
                        BodyType    = if ($null -ne $Body) { $Body.GetType().FullName } else { $null }
                    }
                    [PSCustomObject]@{ status = 'success'; payload = [PSCustomObject]@{ id = 1 } }
                }
                $body = @{ file = $tempFile; notes = 'spec' }
                Invoke-SnipeitMethod -Api "/api/v1/hardware/1/files" -Method POST -Body $body | Out-Null
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly
                $script:capturedUploadRequest.Method | Should -Be 'POST'
                $script:capturedUploadRequest.ContentType | Should -Match '^multipart/form-data; boundary='
                $script:capturedUploadRequest.BodyType | Should -Be 'System.IO.FileStream'
            }
            finally {
                Remove-Item $tempFile -ErrorAction SilentlyContinue
            }
        }
    }
}

Describe "Invoke-SnipeitMethod - File upload (PS5 parity)" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $false
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Uploads existing files via Send-SnipeitMultipart when IsPowerShell7 is false" {
        InModuleScope 'SnipeitPS' {
            $tempFile = [System.IO.Path]::GetTempFileName()
            try {
                [System.IO.File]::WriteAllText($tempFile, 'ps5-content')
                Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'success'; payload = [PSCustomObject]@{ id = 1 } } }
                $body = @{ file = $tempFile }
                $res = Invoke-SnipeitMethod -Api "/api/v1/hardware/1/files" -Method POST -Body $body -ErrorVariable err -ErrorAction Stop
                $err.Count | Should -Be 0
                $res.id | Should -Be 1
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                    $Method -eq 'POST' -and $Headers['Content-Type'] -match '^multipart/form-data; boundary='
                }
            }
            finally {
                Remove-Item $tempFile -ErrorAction SilentlyContinue
            }
        }
    }
}

Describe "Invoke-SnipeitMethod - File upload error (bad path)" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Writes error when file path is invalid on PS7" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'success'; payload = [PSCustomObject]@{ id = 1 } } }
            $body = @{ file = 'C:\nonexistent\fake.txt' }
            Invoke-SnipeitMethod -Api "/api/v1/hardware/1/files" -Method POST -Body $body -ErrorVariable err -ErrorAction SilentlyContinue
            $err.Count | Should -BeGreaterThan 0
        }
    }
}

Describe "Invoke-SnipeitMethod - Throttle Burst mode" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedThrottlePeriod = $SnipeitPSSession.throttlePeriod
            $script:savedThrottleMode = $SnipeitPSSession.throttleMode
            $script:savedThrottleThreshold = $SnipeitPSSession.throttleThreshold
            $script:savedThrottledRequests = $SnipeitPSSession.throttledRequests
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $SnipeitPSSession.throttlePeriod = $script:savedThrottlePeriod
            $SnipeitPSSession.throttleMode = $script:savedThrottleMode
            $SnipeitPSSession.throttleThreshold = $script:savedThrottleThreshold
            $SnipeitPSSession.throttledRequests = $script:savedThrottledRequests
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Processes request under Burst throttle limit without sleeping" {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.throttleLimit = 10
            $SnipeitPSSession.throttlePeriod = 60000
            $SnipeitPSSession.throttleMode = 'Burst'
            $SnipeitPSSession.throttleThreshold = 90
            $SnipeitPSSession.throttledRequests = [System.Collections.Generic.Queue[long]]::new()
            Mock Invoke-RestMethod { [PSCustomObject]@{ total = 0 } }
            Mock Start-Sleep {}
            Invoke-SnipeitMethod -Api "/api/v1/hardware"
            Should -Invoke Start-Sleep -Times 0
            $SnipeitPSSession.throttledRequests.Count | Should -Be 1
        }
    }

    It "Sleeps when Burst throttle limit is reached" {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.throttleLimit = 2
            $SnipeitPSSession.throttlePeriod = 60000
            $SnipeitPSSession.throttleMode = 'Burst'
            $SnipeitPSSession.throttleThreshold = 90
            $queue = [System.Collections.Generic.Queue[long]]::new()
            $now = (Get-Date).ToFileTime()
            $queue.Enqueue($now)
            $queue.Enqueue($now)
            $SnipeitPSSession.throttledRequests = $queue
            Mock Invoke-RestMethod { [PSCustomObject]@{ total = 0 } }
            Mock Start-Sleep {}
            Invoke-SnipeitMethod -Api "/api/v1/hardware"
            Should -Invoke Start-Sleep -Times 1
        }
    }
}

Describe "Invoke-SnipeitMethod - Throttle Constant mode" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedThrottlePeriod = $SnipeitPSSession.throttlePeriod
            $script:savedThrottleMode = $SnipeitPSSession.throttleMode
            $script:savedThrottleThreshold = $SnipeitPSSession.throttleThreshold
            $script:savedThrottledRequests = $SnipeitPSSession.throttledRequests
            $script:savedLastRequestFileTime = $SnipeitPSSession.lastRequestFileTime
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $SnipeitPSSession.throttlePeriod = $script:savedThrottlePeriod
            $SnipeitPSSession.throttleMode = $script:savedThrottleMode
            $SnipeitPSSession.throttleThreshold = $script:savedThrottleThreshold
            $SnipeitPSSession.throttledRequests = $script:savedThrottledRequests
            $SnipeitPSSession.lastRequestFileTime = $script:savedLastRequestFileTime
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Calculates constant delay between requests" {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.throttleLimit = 10
            $SnipeitPSSession.throttlePeriod = 60000
            $SnipeitPSSession.throttleMode = 'Constant'
            $SnipeitPSSession.throttleThreshold = 90
            $now = (Get-Date).ToFileTime()
            $queue = [System.Collections.Generic.Queue[long]]::new()
            $queue.Enqueue($now)
            $SnipeitPSSession.throttledRequests = $queue
            $SnipeitPSSession.lastRequestFileTime = $now
            Mock Invoke-RestMethod { [PSCustomObject]@{ total = 0 } }
            Mock Start-Sleep {}
            Invoke-SnipeitMethod -Api "/api/v1/hardware"
            Should -Invoke Start-Sleep -Times 1
        }
    }
}

Describe "Invoke-SnipeitMethod - Throttle Adaptive mode" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedThrottlePeriod = $SnipeitPSSession.throttlePeriod
            $script:savedThrottleMode = $SnipeitPSSession.throttleMode
            $script:savedThrottleThreshold = $SnipeitPSSession.throttleThreshold
            $script:savedThrottledRequests = $SnipeitPSSession.throttledRequests
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $SnipeitPSSession.throttlePeriod = $script:savedThrottlePeriod
            $SnipeitPSSession.throttleMode = $script:savedThrottleMode
            $SnipeitPSSession.throttleThreshold = $script:savedThrottleThreshold
            $SnipeitPSSession.throttledRequests = $script:savedThrottledRequests
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Does not throttle when under threshold" {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.throttleLimit = 100
            $SnipeitPSSession.throttlePeriod = 60000
            $SnipeitPSSession.throttleMode = 'Adaptive'
            $SnipeitPSSession.throttleThreshold = 90
            $SnipeitPSSession.throttledRequests = [System.Collections.Generic.Queue[long]]::new()
            Mock Invoke-RestMethod { [PSCustomObject]@{ total = 0 } }
            Mock Start-Sleep {}
            Invoke-SnipeitMethod -Api "/api/v1/hardware"
            Should -Invoke Start-Sleep -Times 0
        }
    }

    It "Throttles when over threshold" {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.throttleLimit = 10
            $SnipeitPSSession.throttlePeriod = 60000
            $SnipeitPSSession.throttleMode = 'Adaptive'
            $SnipeitPSSession.throttleThreshold = 50
            $reqs = [System.Collections.Generic.Queue[long]]::new()
            for ($i = 0; $i -lt 6; $i++) { $reqs.Enqueue((Get-Date).ToFileTime()) }
            $SnipeitPSSession.throttledRequests = $reqs
            Mock Invoke-RestMethod { [PSCustomObject]@{ total = 0 } }
            Mock Start-Sleep {}
            Invoke-SnipeitMethod -Api "/api/v1/hardware"
            Should -Invoke Start-Sleep -Times 1
        }
    }

    It "Handles remaining < 1 edge case (fill to limit)" {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.throttleLimit = 5
            $SnipeitPSSession.throttlePeriod = 60000
            $SnipeitPSSession.throttleMode = 'Adaptive'
            $SnipeitPSSession.throttleThreshold = 50
            $reqs = [System.Collections.Generic.Queue[long]]::new()
            for ($i = 0; $i -lt 5; $i++) { $reqs.Enqueue((Get-Date).ToFileTime()) }
            $SnipeitPSSession.throttledRequests = $reqs
            Mock Invoke-RestMethod { [PSCustomObject]@{ total = 0 } }
            Mock Start-Sleep {}
            Invoke-SnipeitMethod -Api "/api/v1/hardware"
            Should -Invoke Start-Sleep -Times 1
        }
    }
}

Describe "Invoke-SnipeitMethod - Throttle requests list cleanup" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedThrottlePeriod = $SnipeitPSSession.throttlePeriod
            $script:savedThrottleMode = $SnipeitPSSession.throttleMode
            $script:savedThrottleThreshold = $SnipeitPSSession.throttleThreshold
            $script:savedThrottledRequests = $SnipeitPSSession.throttledRequests
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $SnipeitPSSession.throttlePeriod = $script:savedThrottlePeriod
            $SnipeitPSSession.throttleMode = $script:savedThrottleMode
            $SnipeitPSSession.throttleThreshold = $script:savedThrottleThreshold
            $SnipeitPSSession.throttledRequests = $script:savedThrottledRequests
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Coerces legacy ArrayList throttledRequests into Queue[long] and drops expired entries" {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.throttleLimit = 10
            $SnipeitPSSession.throttlePeriod = 1
            $SnipeitPSSession.throttleMode = 'Burst'
            $SnipeitPSSession.throttleThreshold = 90
            $oldTime = (Get-Date).AddMinutes(-2).ToFileTime()
            $SnipeitPSSession.throttledRequests = [System.Collections.ArrayList]@($oldTime, $oldTime)
            Mock Invoke-RestMethod { [PSCustomObject]@{ total = 0 } }
            Mock Start-Sleep {}
            Invoke-SnipeitMethod -Api "/api/v1/hardware"
            Should -Invoke Start-Sleep -Times 0
            ($SnipeitPSSession.throttledRequests -is [System.Collections.Generic.Queue[long]]) | Should -BeTrue
            $SnipeitPSSession.throttledRequests.Count | Should -Be 1
        }
    }
}

Describe "Invoke-SnipeitMethod - Debug preference active" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Exercises debug output code path" {
        InModuleScope 'SnipeitPS' {
            $DebugPreference = 'Continue'
            try {
                Mock Invoke-RestMethod { [PSCustomObject]@{ total = 0 } }
                $debugMessages = [System.Collections.Generic.List[string]]::new()
                Mock Write-Debug { param($Message) $debugMessages.Add([string]$Message) }
                Invoke-SnipeitMethod -Api "/api/v1/hardware" 5>&1 | Out-Null
                Should -Invoke Invoke-RestMethod -Times 1
                $debugMessages.Count | Should -BeGreaterThan 0
            }
            finally {
                $DebugPreference = 'SilentlyContinue'
            }
        }
    }
}

Describe "Invoke-SnipeitMethod - Response parse error" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Writes SnipeitParseError when response parsing throws" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'error'; messages = 'test' } }
            Mock Write-Error { throw "forced error in Write-Error" }
            $allErrors = @()
            Invoke-SnipeitMethod -Api "/api/v1/hardware" -ErrorVariable allErrors -ErrorAction SilentlyContinue
            $parseErrors = @($allErrors | Where-Object { $_.FullyQualifiedErrorId -like 'SnipeitParseError*' })
            $parseErrors.Count | Should -Be 1
            $parseErrors[0].Exception.Message | Should -Match 'Cannot parse server response'
        }
    }
}

Describe "Invoke-SnipeitMethod - DELETE does not require Body" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "DELETE without Body does not throw" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'success'; payload = $null } }
            { Invoke-SnipeitMethod -Api "/api/v1/hardware/1" -Method DELETE } | Should -Not -Throw
        }
    }
}

Describe "Invoke-SnipeitMethod - JSON body encoding for PUT" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Encodes body as UTF-8 JSON bytes for PUT" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'success'; payload = [PSCustomObject]@{ id = 10 } } }
            $result = Invoke-SnipeitMethod -Api "/api/v1/hardware/10" -Method PUT -Body @{name='Updated'; status_id=2 }
            $result.id | Should -Be 10
            Should -Invoke Invoke-RestMethod -Times 1
        }
    }

    It "Encodes body as UTF-8 JSON bytes for PATCH" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'success'; payload = [PSCustomObject]@{ id = 11 } } }
            $result = Invoke-SnipeitMethod -Api "/api/v1/hardware/11" -Method PATCH -Body @{name='Patched' }
            $result.id | Should -Be 11
        }
    }
}

Describe "Invoke-SnipeitMethod - Debug with body" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Outputs body as JSON in debug stream when DebugPreference is Continue" {
        InModuleScope 'SnipeitPS' {
            $DebugPreference = 'Continue'
            try {
                Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'success'; payload = [PSCustomObject]@{ id = 1 } } }
                $debugMessages = [System.Collections.Generic.List[string]]::new()
                Mock Write-Debug { param($Message) $debugMessages.Add([string]$Message) }
                Invoke-SnipeitMethod -Api "/api/v1/hardware" -Method POST -Body @{name='test'; status_id=1 } 5>&1 | Out-Null
                Should -Invoke Invoke-RestMethod -Times 1
                ($debugMessages -join "`n") | Should -Match 'status_id'
            }
            finally {
                $DebugPreference = 'SilentlyContinue'
            }
        }
    }
}

Describe "Invoke-SnipeitMethod - Throttle null requests list reinitialization" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedThrottlePeriod = $SnipeitPSSession.throttlePeriod
            $script:savedThrottleMode = $SnipeitPSSession.throttleMode
            $script:savedThrottleThreshold = $SnipeitPSSession.throttleThreshold
            $script:savedThrottledRequests = $SnipeitPSSession.throttledRequests
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $SnipeitPSSession.throttlePeriod = $script:savedThrottlePeriod
            $SnipeitPSSession.throttleMode = $script:savedThrottleMode
            $SnipeitPSSession.throttleThreshold = $script:savedThrottleThreshold
            $SnipeitPSSession.throttledRequests = $script:savedThrottledRequests
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Handles empty throttledRequests queue after filtering expired timestamps" {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.throttleLimit = 10
            $SnipeitPSSession.throttlePeriod = 1
            $SnipeitPSSession.throttleMode = 'Burst'
            $SnipeitPSSession.throttleThreshold = 90
            $queue = [System.Collections.Generic.Queue[long]]::new()
            $queue.Enqueue((Get-Date).AddMinutes(-10).ToFileTime())
            $SnipeitPSSession.throttledRequests = $queue
            Mock Invoke-RestMethod { [PSCustomObject]@{ total = 0 } }
            Mock Start-Sleep {}
            Invoke-SnipeitMethod -Api "/api/v1/hardware"
            Should -Invoke Start-Sleep -Times 0
            ($SnipeitPSSession.throttledRequests -is [System.Collections.Generic.Queue[long]]) | Should -BeTrue
            $SnipeitPSSession.throttledRequests.Count | Should -Be 1
        }
    }
}

Describe "Invoke-SnipeitMethod - Throttle with debug output" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedThrottlePeriod = $SnipeitPSSession.throttlePeriod
            $script:savedThrottleMode = $SnipeitPSSession.throttleMode
            $script:savedThrottleThreshold = $SnipeitPSSession.throttleThreshold
            $script:savedThrottledRequests = $SnipeitPSSession.throttledRequests
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $SnipeitPSSession.throttlePeriod = $script:savedThrottlePeriod
            $SnipeitPSSession.throttleMode = $script:savedThrottleMode
            $SnipeitPSSession.throttleThreshold = $script:savedThrottleThreshold
            $SnipeitPSSession.throttledRequests = $script:savedThrottledRequests
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Produces throttle debug messages" {
        InModuleScope 'SnipeitPS' {
            $DebugPreference = 'Continue'
            try {
                $SnipeitPSSession.throttleLimit = 100
                $SnipeitPSSession.throttlePeriod = 60000
                $SnipeitPSSession.throttleMode = 'Burst'
                $SnipeitPSSession.throttleThreshold = 90
                $SnipeitPSSession.throttledRequests = [System.Collections.Generic.Queue[long]]::new()
                Mock Invoke-RestMethod { [PSCustomObject]@{ total = 0 } }
                Mock Start-Sleep {}
                $debugMessages = [System.Collections.Generic.List[string]]::new()
                Mock Write-Debug { param($Message) $debugMessages.Add([string]$Message) }
                Invoke-SnipeitMethod -Api "/api/v1/hardware" 5>&1 | Out-Null
                Should -Invoke Invoke-RestMethod -Times 1
                Should -Invoke Start-Sleep -Times 0
                $debugMessages.Count | Should -BeGreaterThan 0
            }
            finally {
                $DebugPreference = 'SilentlyContinue'
            }
        }
    }
}

Describe "Invoke-SnipeitMethod - Verbose output" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Produces verbose output for successful response" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'success'; payload = [PSCustomObject]@{ id = 1 } } }
            $VerbosePreference = 'Continue'
            try {
                $stream = Invoke-SnipeitMethod -Api "/api/v1/hardware/1" -Verbose 4>&1
                $verboseRecords = @($stream | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] })
                $verboseRecords.Count | Should -BeGreaterThan 0
            }
            finally {
                $VerbosePreference = 'SilentlyContinue'
            }
        }
    }

    It "Produces verbose output for error response" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ status = 'error'; messages = 'Not found' } }
            $VerbosePreference = 'Continue'
            try {
                $stream = Invoke-SnipeitMethod -Api "/api/v1/hardware/999" -ErrorAction SilentlyContinue -Verbose 4>&1
                $verboseRecords = @($stream | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] })
                $verboseRecords.Count | Should -BeGreaterThan 0
            }
            finally {
                $VerbosePreference = 'SilentlyContinue'
            }
        }
    }

    It "Produces verbose output when no web result" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { return $null }
            $VerbosePreference = 'Continue'
            try {
                $stream = Invoke-SnipeitMethod -Api "/api/v1/hardware" -Verbose 4>&1
                $verboseRecords = @($stream | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] })
                $verboseRecords.Count | Should -BeGreaterThan 0
            }
            finally {
                $VerbosePreference = 'SilentlyContinue'
            }
        }
    }

    It "Produces verbose output for Unauthorized" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ StatusCode = 'Unauthorized' } }
            $VerbosePreference = 'Continue'
            try {
                $stream = Invoke-SnipeitMethod -Api "/api/v1/hardware" -ErrorAction SilentlyContinue -Verbose 4>&1
                $verboseRecords = @($stream | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] })
                $verboseRecords.Count | Should -BeGreaterThan 0
            }
            finally {
                $VerbosePreference = 'SilentlyContinue'
            }
        }
    }
}

Describe "Invoke-SnipeitMethod - Throttle verbose naptime message" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedThrottlePeriod = $SnipeitPSSession.throttlePeriod
            $script:savedThrottleMode = $SnipeitPSSession.throttleMode
            $script:savedThrottleThreshold = $SnipeitPSSession.throttleThreshold
            $script:savedThrottledRequests = $SnipeitPSSession.throttledRequests
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $SnipeitPSSession.throttlePeriod = $script:savedThrottlePeriod
            $SnipeitPSSession.throttleMode = $script:savedThrottleMode
            $SnipeitPSSession.throttleThreshold = $script:savedThrottleThreshold
            $SnipeitPSSession.throttledRequests = $script:savedThrottledRequests
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Outputs verbose throttle message when naptime > 0" {
        InModuleScope 'SnipeitPS' {
            $VerbosePreference = 'Continue'
            try {
                $SnipeitPSSession.throttleLimit = 2
                $SnipeitPSSession.throttlePeriod = 60000
                $SnipeitPSSession.throttleMode = 'Burst'
                $SnipeitPSSession.throttleThreshold = 90
                $queue = [System.Collections.Generic.Queue[long]]::new()
                $now = (Get-Date).ToFileTime()
                $queue.Enqueue($now)
                $queue.Enqueue($now)
                $SnipeitPSSession.throttledRequests = $queue
                Mock Invoke-RestMethod { [PSCustomObject]@{ total = 0 } }
                Mock Start-Sleep {}
                Invoke-SnipeitMethod -Api "/api/v1/hardware" -Verbose 4>&1 | Out-Null
                Should -Invoke Start-Sleep -Times 1
            }
            finally {
                $VerbosePreference = 'SilentlyContinue'
            }
        }
    }
}

Describe "Invoke-SnipeitMethod - Error response with messages object" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Writes error with complex messages object" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod {
                [PSCustomObject]@{
                    status = 'error'
                    messages = [PSCustomObject]@{ name = @('Name is required'); status_id = @('Status is required') }
                }
            }
            Invoke-SnipeitMethod -Api "/api/v1/hardware" -Method POST -Body @{bad='data' } -ErrorVariable err -ErrorAction SilentlyContinue
            $err.Count | Should -BeGreaterThan 0
        }
    }
}

Describe "Invoke-SnipeitMethod - GetParameters skip when ? already in URI" {
    BeforeEach {
        InModuleScope 'SnipeitPS' {
            $script:savedUrl = $SnipeitPSSession.url
            $script:savedApiKey = $SnipeitPSSession.apiKey
            $script:savedLegacyUrl = $SnipeitPSSession.legacyUrl
            $script:savedLegacyApiKey = $SnipeitPSSession.legacyApiKey
            $script:savedThrottleLimit = $SnipeitPSSession.throttleLimit
            $script:savedIsPowerShell7 = $script:IsPowerShell7

            $SnipeitPSSession.url = "https://snipeit.example.com"
            $SnipeitPSSession.apiKey = ConvertTo-SecureString "testapikey" -AsPlainText -Force
            $SnipeitPSSession.legacyUrl = $null
            $SnipeitPSSession.legacyApiKey = $null
            $SnipeitPSSession.throttleLimit = 0
            $script:IsPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7
        }
    }
    AfterEach {
        InModuleScope 'SnipeitPS' {
            $SnipeitPSSession.url = $script:savedUrl
            $SnipeitPSSession.apiKey = $script:savedApiKey
            $SnipeitPSSession.legacyUrl = $script:savedLegacyUrl
            $SnipeitPSSession.legacyApiKey = $script:savedLegacyApiKey
            $SnipeitPSSession.throttleLimit = $script:savedThrottleLimit
            $script:IsPowerShell7 = $script:savedIsPowerShell7
        }
    }

    It "Does not append GetParameters when URI already contains ?" {
        InModuleScope 'SnipeitPS' {
            Mock Invoke-RestMethod { [PSCustomObject]@{ total = 0 } }
            Invoke-SnipeitMethod -Api "/api/v1/hardware?existing=param" -GetParameters @{limit=50 }
            Should -Invoke Invoke-RestMethod -Times 1 -ParameterFilter { $Uri -like "*existing=param*" }
        }
    }
}
