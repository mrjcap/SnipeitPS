BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Copy-DefaultValue mutable collection cloning' {
    InModuleScope SnipeitPS {
        It 'Clones OrderedDictionary defaults so mutations do not leak back' {
            $ord = [ordered]@{ nested = [System.Collections.Generic.List[object]]@('alpha', 'beta') }
            $clone = Copy-DefaultValue -Value $ord
            $clone.nested.Add('mutated')
            $clone['extra'] = 'value'

            $ord.nested.Count | Should -Be 2
            $ord.Contains('extra') | Should -BeFalse
            $clone.nested.Count | Should -Be 3
            $clone | Should -BeOfType ([System.Collections.Specialized.OrderedDictionary])
        }

        It 'Clones non-array IList defaults including nested elements' {
            $inner = @{ key = 'initial' }
            $list = [System.Collections.Generic.List[object]]::new()
            $list.Add('one')
            $list.Add($inner)

            $clone = Copy-DefaultValue -Value $list
            $clone.Add('two')
            $clone[1]['key'] = 'changed'

            $list.Count | Should -Be 2
            $inner['key'] | Should -BeExactly 'initial'
            $clone.Count | Should -Be 3
            $clone[1]['key'] | Should -BeExactly 'changed'
        }
    }
}
