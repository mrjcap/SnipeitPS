BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

BeforeAll {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Test-SnipeitLdapCredential secret lifecycle and validation' {
    InModuleScope SnipeitPS {
        BeforeAll {
            function ConvertTo-TestSecureSecret {
                param([string]$Value)
                $sec = [System.Security.SecureString]::new()
                foreach ($ch in $Value.ToCharArray()) { $sec.AppendChar($ch) }
                $sec.MakeReadOnly()
                return $sec
            }
        }

        BeforeEach {
            $key = ConvertTo-TestSecureSecret 'test-only-key'
            $script:ldapSession = [SnipeitSession]::new('https://contract.invalid', $key)
            $script:ldapSession.ThrottleLimit = 0
        }

        It 'Decrypts plaintext password strictly inside ShouldProcess try/finally rather than before ShouldProcess' {
            $ast = (Get-Command Test-SnipeitLdapCredential).ScriptBlock.Ast
            $text = $ast.Extent.Text
            $idxShould = $text.IndexOf('$PSCmdlet.ShouldProcess')
            $idxFirstDecrypt = $text.IndexOf('GetNetworkCredential().Password')
            $idxLastDecrypt = $text.LastIndexOf('GetNetworkCredential().Password')
            $idxFinally = $text.IndexOf('finally')
            $idxFinalClear = $text.LastIndexOf('$pass = $null')

            $idxShould | Should -BeGreaterThan 0
            $idxFirstDecrypt | Should -BeGreaterThan $idxShould
            $idxFinally | Should -BeGreaterThan $idxLastDecrypt
            $idxFinalClear | Should -BeGreaterThan $idxFinally
        }

        It 'Rejects empty credentials, whitespace usernames, and zero-length passwords before ShouldProcess or HTTP' {
            Mock Invoke-SnipeitMethod { throw 'Invoke-SnipeitMethod must not run on invalid credentials' }

            $emptySec = [System.Security.SecureString]::new()
            $nonEmptySec = ConvertTo-TestSecureSecret 'ValidPass1!'
            $credEmptyPass = [System.Management.Automation.PSCredential]::new('jdoe', $emptySec)
            $credWhitespaceUser = [System.Management.Automation.PSCredential]::new('   ', $nonEmptySec)

            { Test-SnipeitLdapCredential -Credential ([System.Management.Automation.PSCredential]::Empty) -Session $script:ldapSession -WhatIf } | Should -Throw '*non-empty*'
            { Test-SnipeitLdapCredential -Credential $credEmptyPass -Session $script:ldapSession -WhatIf } | Should -Throw '*non-empty password*'
            { Test-SnipeitLdapCredential -Credential $credWhitespaceUser -Session $script:ldapSession -WhatIf } | Should -Throw '*non-empty username*'
            { Test-SnipeitLdapCredential -Username '   ' -Password $nonEmptySec -Session $script:ldapSession -WhatIf } | Should -Throw '*empty or whitespace*'
            { Test-SnipeitLdapCredential -Username 'jdoe' -Password $emptySec -Session $script:ldapSession -WhatIf } | Should -Throw '*must not be empty*'

            Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
        }

        It 'Submits expected credential fields and clears ldaptest_password on exception for both Explicit and Credential sets' -ForEach @(
            @{ ParamSet = 'Explicit' }
            @{ ParamSet = 'Credential' }
        ) {
            $script:capturedBodyRef = $null
            $script:seenUser = $null
            $script:seenPassword = $null
            Mock Invoke-SnipeitMethod {
                param($Body)
                $script:capturedBodyRef = $Body
                $script:seenUser = $Body['ldaptest_user']
                $script:seenPassword = $Body['ldaptest_password']
                throw [System.InvalidOperationException]::new('Simulated transport failure')
            }

            $secPass = ConvertTo-TestSecureSecret 'SensitiveSecret!'
            if ($ParamSet -eq 'Credential') {
                $cred = [System.Management.Automation.PSCredential]::new('jdoe', $secPass)
                { Test-SnipeitLdapCredential -Credential $cred -Session $script:ldapSession -Confirm:$false } |
                Should -Throw '*Simulated transport failure*'
            }
            else {
                { Test-SnipeitLdapCredential -Username 'jdoe' -Password $secPass -Session $script:ldapSession -Confirm:$false } |
                Should -Throw '*Simulated transport failure*'
            }

            $script:seenUser | Should -Be 'jdoe'
            $script:seenPassword | Should -Be 'SensitiveSecret!'
            $script:capturedBodyRef | Should -Not -BeNullOrEmpty
            $script:capturedBodyRef['ldaptest_password'] | Should -BeNullOrEmpty
        }

        It 'Performs zero HTTP calls under -WhatIf for both Credential and Explicit parameter sets' {
            Mock Invoke-SnipeitMethod { throw 'Should not invoke HTTP under WhatIf' }

            $secPass = ConvertTo-TestSecureSecret 'TopSecret!'
            $cred = [System.Management.Automation.PSCredential]::new('jdoe', $secPass)

            { Test-SnipeitLdapCredential -Credential $cred -Session $script:ldapSession -WhatIf } | Should -Not -Throw
            { Test-SnipeitLdapCredential -Username 'jdoe' -Password $secPass -Session $script:ldapSession -WhatIf } | Should -Not -Throw

            Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
        }
    }
}
