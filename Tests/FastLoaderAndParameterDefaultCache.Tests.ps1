BeforeAll {
    $script:repositoryRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $script:repositoryRoot 'SnipeitPS/SnipeitPS.psd1') -Force
}

Describe 'Fast module loader parity' {
    Context 'Single-parse loader' {
        It 'Preserves manifest module version parity under the fast single-parse loader' {
            $mod = Get-Module -Name 'SnipeitPS'
            $internalVersion = & $mod { $script:SnipeitModuleVersion }
            $internalVersion | Should -Be $mod.Version.ToString()
            $internalVersion | Should -Not -Be '0.0'
        }
    }
}
