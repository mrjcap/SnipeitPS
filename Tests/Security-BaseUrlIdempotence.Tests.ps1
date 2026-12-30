BeforeDiscovery {
    if (-not (Get-Module -Name SnipeitPS)) {
        Import-Module "$PSScriptRoot/../SnipeitPS/SnipeitPS.psd1"
    }
}

Describe 'Resolve-SnipeitValidatedBaseUrl R1 idempotence' {
    InModuleScope SnipeitPS {
        It 'Rejects malformed percent-encoding sequences' {
            { Resolve-SnipeitValidatedBaseUrl -Url 'https://a/%%7a' -ParameterName 'url' } |
            Should -Throw -ExceptionType ([System.ArgumentException])

            { Resolve-SnipeitValidatedBaseUrl -Url 'https://a/%2' -ParameterName 'url' } |
            Should -Throw -ExceptionType ([System.ArgumentException])

            { Resolve-SnipeitValidatedBaseUrl -Url 'https://a/%2%65' -ParameterName 'url' } |
            Should -Throw -ExceptionType ([System.ArgumentException])
        }

        It 'Returns idempotent Url and consistent Uri for valid percent-encoded base paths' {
            $r1 = Resolve-SnipeitValidatedBaseUrl -Url 'https://Example.INVALID:443/snipe%20it/' -ParameterName 'url'
            $r2 = Resolve-SnipeitValidatedBaseUrl -Url $r1.Url -ParameterName 'url'
            $r3 = Resolve-SnipeitValidatedBaseUrl -Url $r1.Uri -ParameterName 'url'

            $r2.Url | Should -BeExactly $r1.Url
            $r3.Url | Should -BeExactly $r1.Url
            $r1.Uri.AbsoluteUri.TrimEnd('/') | Should -BeExactly $r1.Url

            $z1 = Resolve-SnipeitValidatedBaseUrl -Url 'https://Example.INVALID:443/app/%7a/' -ParameterName 'url'
            $z2 = Resolve-SnipeitValidatedBaseUrl -Url $z1.Url -ParameterName 'url'
            $z2.Url | Should -BeExactly $z1.Url
            $z1.Uri.AbsoluteUri.TrimEnd('/') | Should -BeExactly $z1.Url
        }
    }
}
