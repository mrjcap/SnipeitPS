BeforeDiscovery {
    Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1" -Force
}

Describe 'Test-SnipeitLdapCredential secret lifecycle and validation' {
    InModuleScope SnipeitPS {
        BeforeEach {
            $key = ConvertTo-SecureString 'test-only-key' -AsPlainText -Force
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
            $nonEmptySec = ConvertTo-SecureString 'ValidPass1!' -AsPlainText -Force
            $credEmptyPass = [System.Management.Automation.PSCredential]::new('jdoe', $emptySec)
            $credWhitespaceUser = [System.Management.Automation.PSCredential]::new('   ', $nonEmptySec)

            { Test-SnipeitLdapCredential -Credential ([System.Management.Automation.PSCredential]::Empty) -Session $script:ldapSession -WhatIf } | Should -Throw '*non-empty*'
            { Test-SnipeitLdapCredential -Credential $credEmptyPass -Session $script:ldapSession -WhatIf } | Should -Throw '*non-empty password*'
            { Test-SnipeitLdapCredential -Credential $credWhitespaceUser -Session $script:ldapSession -WhatIf } | Should -Throw '*non-empty username*'
            { Test-SnipeitLdapCredential -Username '   ' -Password $nonEmptySec -Session $script:ldapSession -WhatIf } | Should -Throw '*empty or whitespace*'
            { Test-SnipeitLdapCredential -Username 'jdoe' -Password $emptySec -Session $script:ldapSession -WhatIf } | Should -Throw '*must not be empty*'

            Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
        }

        It 'Clears ldaptest_password in request body hashtable even when Invoke-SnipeitMethod throws' {
            $script:capturedBodyRef = $null
            Mock Invoke-SnipeitMethod {
                param($Body)
                $script:capturedBodyRef = $Body
                throw [System.InvalidOperationException]::new('Simulated transport failure')
            }

            $secPass = ConvertTo-SecureString 'SensitiveSecret!' -AsPlainText -Force
            { Test-SnipeitLdapCredential -Username 'jdoe' -Password $secPass -Session $script:ldapSession -Confirm:$false } |
                Should -Throw '*Simulated transport failure*'

            $script:capturedBodyRef | Should -Not -BeNullOrEmpty
            $script:capturedBodyRef['ldaptest_password'] | Should -BeNullOrEmpty
        }

        It 'Performs zero HTTP calls under -WhatIf for both Credential and Explicit parameter sets' {
            Mock Invoke-SnipeitMethod { throw 'Should not invoke HTTP under WhatIf' }

            $secPass = ConvertTo-SecureString 'TopSecret!' -AsPlainText -Force
            $cred = [System.Management.Automation.PSCredential]::new('jdoe', $secPass)

            { Test-SnipeitLdapCredential -Credential $cred -Session $script:ldapSession -WhatIf } | Should -Not -Throw
            { Test-SnipeitLdapCredential -Username 'jdoe' -Password $secPass -Session $script:ldapSession -WhatIf } | Should -Not -Throw

            Should -Invoke Invoke-SnipeitMethod -Times 0 -Exactly
        }
    }
}
