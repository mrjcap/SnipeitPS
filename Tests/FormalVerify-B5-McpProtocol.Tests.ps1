Describe 'Formal Verification B5 - MCP Stdio JSON-RPC Validation and Fail-Stop' {
    BeforeAll {
        $script:repoRoot = Split-Path -Parent $PSScriptRoot
        $script:mcpPath = Join-Path $script:repoRoot 'mcp/SnipeitMcpServer.ps1'
        $script:engine = (Get-Process -Id $PID).Path
    }

    It 'Emits -32600 for non-object JSON and silences notification frames without id' {
        $oldUrl = $env:SNIPEIT_MCP_URL
        $oldKey = $env:SNIPEIT_MCP_API_KEY
        $oldWrites = $env:SNIPEIT_MCP_ENABLE_WRITES
        try {
            $env:SNIPEIT_MCP_URL = 'https://mcp-b5.invalid'
            $env:SNIPEIT_MCP_API_KEY = 'fake-b5-key'
            $env:SNIPEIT_MCP_ENABLE_WRITES = 'false'
            $requests = @(
                '123'
                '"hello"'
                '[1,2]'
                'null'
                '{"jsonrpc":"2.0","method":"initialize","params":{}}'
                '{"jsonrpc":"2.0","method":"tools/list","params":{}}'
                '{"jsonrpc":"2.0","method":"tools/call","params":{"name":"snipeit_get_asset","arguments":{}}}'
                '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}'
            )
            $responses = @($requests | & $script:engine -NoProfile -NonInteractive -File $script:mcpPath | ForEach-Object { $_ | ConvertFrom-Json })

            $responses.Count | Should -Be 5
            $responses[0].error.code | Should -Be -32600
            $responses[1].error.code | Should -Be -32600
            $responses[2].error.code | Should -Be -32600
            $responses[3].error.code | Should -Be -32600
            $responses[4].id | Should -Be 1
            @($responses[4].result.tools).Count | Should -Be 2
        }
        finally {
            if ($null -eq $oldUrl) { Remove-Item Env:SNIPEIT_MCP_URL -ErrorAction SilentlyContinue } else { $env:SNIPEIT_MCP_URL = $oldUrl }
            if ($null -eq $oldKey) { Remove-Item Env:SNIPEIT_MCP_API_KEY -ErrorAction SilentlyContinue } else { $env:SNIPEIT_MCP_API_KEY = $oldKey }
            if ($null -eq $oldWrites) { Remove-Item Env:SNIPEIT_MCP_ENABLE_WRITES -ErrorAction SilentlyContinue } else { $env:SNIPEIT_MCP_ENABLE_WRITES = $oldWrites }
        }
    }

    It 'Rejects unknown tool before calling Initialize-McpConnection and validates required write tool arguments' {
        $oldUrl = $env:SNIPEIT_MCP_URL
        $oldKey = $env:SNIPEIT_MCP_API_KEY
        $oldWrites = $env:SNIPEIT_MCP_ENABLE_WRITES
        try {
            $env:SNIPEIT_MCP_URL = 'https://mcp-b5.invalid'
            $env:SNIPEIT_MCP_API_KEY = 'fake-b5-key'
            $env:SNIPEIT_MCP_ENABLE_WRITES = 'true'

            $stubDir = Join-Path $TestDrive 'stub-mcp-b5'
            New-Item -ItemType Directory -Path $stubDir -Force | Out-Null
            $stubPsm1 = Join-Path $stubDir 'SnipeitPS.psm1'
            $stubPsd1 = Join-Path $stubDir 'SnipeitPS.psd1'

            $psm1Body = @'
$script:connectCount = 0
function Connect-SnipeitPS {
    param([string]$url, [string]$apiKey)
    $script:connectCount++
    throw 'Connect-SnipeitPS should not have been called'
}
function New-SnipeitAsset {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([int]$status_id, [int]$model_id, [string]$asset_tag)
    throw 'New-SnipeitAsset should not be called with missing required args'
}
function Sync-SnipeitAsset {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$asset_tag, [int]$model_id, [int]$status_id, [string]$Ensure)
    throw 'Sync-SnipeitAsset should not be called with missing asset_tag'
}
Export-ModuleMember -Function Connect-SnipeitPS, New-SnipeitAsset, Sync-SnipeitAsset
'@
            Set-Content -LiteralPath $stubPsm1 -Value $psm1Body -Encoding utf8
            New-ModuleManifest -Path $stubPsd1 -RootModule 'SnipeitPS.psm1' -ModuleVersion '2.0.3' -FunctionsToExport @('Connect-SnipeitPS', 'New-SnipeitAsset', 'Sync-SnipeitAsset')

            $requests = @(
                '{"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"does_not_exist","arguments":{}}}'
                '{"jsonrpc":"2.0","id":11,"method":"tools/call","params":{"name":"snipeit_create_asset","arguments":{"asset_tag":"T1"}}}'
                '{"jsonrpc":"2.0","id":12,"method":"tools/call","params":{"name":"snipeit_sync_asset","arguments":{"name":"MissingTag"}}}'
            )
            $responses = @($requests | & $script:engine -NoProfile -NonInteractive -File $script:mcpPath -ModulePath $stubPsd1 | ForEach-Object { $_ | ConvertFrom-Json })

            $responses.Count | Should -Be 3
            $responses[0].result.isError | Should -BeTrue
            $responses[0].result.content[0].text | Should -Match "Unknown tool 'does_not_exist'"
            $responses[1].result.isError | Should -BeTrue
            $responses[1].result.content[0].text | Should -Match 'status_id.*model_id'
            $responses[2].result.isError | Should -BeTrue
            $responses[2].result.content[0].text | Should -Match 'asset_tag'
        }
        finally {
            if ($null -eq $oldUrl) { Remove-Item Env:SNIPEIT_MCP_URL -ErrorAction SilentlyContinue } else { $env:SNIPEIT_MCP_URL = $oldUrl }
            if ($null -eq $oldKey) { Remove-Item Env:SNIPEIT_MCP_API_KEY -ErrorAction SilentlyContinue } else { $env:SNIPEIT_MCP_API_KEY = $oldKey }
            if ($null -eq $oldWrites) { Remove-Item Env:SNIPEIT_MCP_ENABLE_WRITES -ErrorAction SilentlyContinue } else { $env:SNIPEIT_MCP_ENABLE_WRITES = $oldWrites }
        }
    }
}
