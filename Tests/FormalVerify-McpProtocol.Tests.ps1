Describe 'Formal Verification - MCP Stdio Protocol Regression' {
    BeforeAll {
        $script:repoRoot = Split-Path -Parent $PSScriptRoot
        $script:mcpPath = Join-Path $script:repoRoot 'mcp/SnipeitMcpServer.ps1'
        $script:engine = (Get-Process -Id $PID).Path
    }

    It 'Emits -32700 parse error on malformed JSON and silences unknown notifications' {
        $oldUrl = $env:SNIPEIT_MCP_URL
        $oldKey = $env:SNIPEIT_MCP_API_KEY
        $oldWrites = $env:SNIPEIT_MCP_ENABLE_WRITES
        try {
            $env:SNIPEIT_MCP_URL = 'https://mcp-fv.invalid'
            $env:SNIPEIT_MCP_API_KEY = 'fake-fv-key'
            $env:SNIPEIT_MCP_ENABLE_WRITES = 'false'
            $requests = @(
                '{not valid json'
                '{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}'
                '{"jsonrpc":"2.0","id":7,"method":"unknown/method","params":{}}'
            )
            $responses = @($requests | & $script:engine -NoProfile -NonInteractive -File $script:mcpPath | ForEach-Object { $_ | ConvertFrom-Json })

            $responses.Count | Should -Be 2
            $responses[0].error.code | Should -Be -32700
            $responses[0].id | Should -BeNullOrEmpty
            $responses[1].id | Should -Be 7
            $responses[1].error.code | Should -Be -32601
        }
        finally {
            if ($null -eq $oldUrl) { Remove-Item Env:SNIPEIT_MCP_URL -ErrorAction SilentlyContinue } else { $env:SNIPEIT_MCP_URL = $oldUrl }
            if ($null -eq $oldKey) { Remove-Item Env:SNIPEIT_MCP_API_KEY -ErrorAction SilentlyContinue } else { $env:SNIPEIT_MCP_API_KEY = $oldKey }
            if ($null -eq $oldWrites) { Remove-Item Env:SNIPEIT_MCP_ENABLE_WRITES -ErrorAction SilentlyContinue } else { $env:SNIPEIT_MCP_ENABLE_WRITES = $oldWrites }
        }
    }

    It 'Preserves id=0 argument and surfaces non-terminating cmdlet errors as isError=true' {
        $mcpText = Get-Content -LiteralPath $script:mcpPath -Raw
        $mcpText | Should -Match "PSObject\.Properties\['id'\]"
        $mcpText | Should -Match 'Get-SnipeitAsset @p -ErrorAction Stop'
        $mcpText | Should -Match 'Get-SnipeitUser @p -ErrorAction Stop'
        $mcpText | Should -Match 'New-SnipeitAsset @p -Confirm:\$false -ErrorAction Stop'
        $mcpText | Should -Match 'Sync-SnipeitAsset @p -Confirm:\$false -ErrorAction Stop'

        $oldUrl = $env:SNIPEIT_MCP_URL
        $oldKey = $env:SNIPEIT_MCP_API_KEY
        $oldWrites = $env:SNIPEIT_MCP_ENABLE_WRITES
        try {
            $env:SNIPEIT_MCP_URL = 'https://mcp-fv.invalid'
            $env:SNIPEIT_MCP_API_KEY = 'fake-fv-key'
            $env:SNIPEIT_MCP_ENABLE_WRITES = 'false'

            $stubDir = Join-Path $TestDrive 'stub-mcp-mod'
            New-Item -ItemType Directory -Path $stubDir -Force | Out-Null
            $stubPsm1 = Join-Path $stubDir 'SnipeitPS.psm1'
            $stubPsd1 = Join-Path $stubDir 'SnipeitPS.psd1'

            $psm1Body = @'
function Connect-SnipeitPS {
    param([string]$url, [string]$apiKey)
}
function Get-SnipeitAsset {
    [CmdletBinding()]
    param([int]$id = -1)
    if ($id -eq 0) {
        Write-Error 'Invalid asset id 0'
        return
    }
    Write-Output ([pscustomobject]@{ id = $id; unexpected = 'unfiltered' })
}
Export-ModuleMember -Function Connect-SnipeitPS, Get-SnipeitAsset
'@
            Set-Content -LiteralPath $stubPsm1 -Value $psm1Body -Encoding utf8
            New-ModuleManifest -Path $stubPsd1 -RootModule 'SnipeitPS.psm1' -ModuleVersion '2.0.3' -FunctionsToExport @('Connect-SnipeitPS', 'Get-SnipeitAsset')

            $payload = '{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"snipeit_get_asset","arguments":{"id":0}}}'
            $rawOut = @($payload | & $script:engine -NoProfile -NonInteractive -File $script:mcpPath -ModulePath $stubPsd1)
            $rawOut.Count | Should -Be 1
            $resp = $rawOut[0] | ConvertFrom-Json
            $resp.id | Should -Be 9
            $resp.result.isError | Should -BeTrue
            $resp.result.content[0].text | Should -Match 'Invalid asset id 0'
        }
        finally {
            if ($null -eq $oldUrl) { Remove-Item Env:SNIPEIT_MCP_URL -ErrorAction SilentlyContinue } else { $env:SNIPEIT_MCP_URL = $oldUrl }
            if ($null -eq $oldKey) { Remove-Item Env:SNIPEIT_MCP_API_KEY -ErrorAction SilentlyContinue } else { $env:SNIPEIT_MCP_API_KEY = $oldKey }
            if ($null -eq $oldWrites) { Remove-Item Env:SNIPEIT_MCP_ENABLE_WRITES -ErrorAction SilentlyContinue } else { $env:SNIPEIT_MCP_ENABLE_WRITES = $oldWrites }
        }
    }
}
