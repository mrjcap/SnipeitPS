#Requires -Modules PSScriptAnalyzer

BeforeDiscovery {
    $projectRootForDiscovery = Split-Path -Parent $PSScriptRoot
    $customRulePathForDiscovery = Join-Path $projectRootForDiscovery 'Tools/PSScriptAnalyzerRules/SnipeitPS.CommentRules.psm1'
    $allRules = @(
        Get-ScriptAnalyzerRule
        Get-ScriptAnalyzerRule -CustomRulePath $customRulePathForDiscovery
    )
    $ruleData = @(
        $allRules |
            Select-Object -ExpandProperty RuleName -Unique |
            ForEach-Object { @{ Rule = $_ } }
    )
}

Describe "SnipeitPS" {
    BeforeAll {
        $testDir = $PSScriptRoot
        $projectRoot = Split-Path -Parent $testDir
        $moduleRoot = (Resolve-Path "$projectRoot/SnipeitPS").Path
        $settingsPath = (Resolve-Path "$projectRoot/PSScriptAnalyzerSettings.psd1").Path
        $customRulePath = (Resolve-Path "$projectRoot/Tools/PSScriptAnalyzerRules/SnipeitPS.CommentRules.psm1").Path
        $ratchetPath = (Resolve-Path "$projectRoot/.comment-ratchet.json").Path

        $files = @(
            Get-ChildItem -Path $testDir -Include *.ps1, *.psm1
            Get-ChildItem -Path (Join-Path $moduleRoot "Public") -Include *.ps1, *.psm1 -Recurse
        )
        Push-Location -LiteralPath $projectRoot
        try {
            $analysis = @(Get-ChildItem -Path $moduleRoot -Recurse -Include *.ps1, *.psm1, *.psd1 | Invoke-ScriptAnalyzer -Settings $settingsPath)
        } finally {
            Pop-Location
        }

        $commentScanRoots = @(
            $moduleRoot
            $testDir
            (Join-Path $projectRoot 'mcp')
            (Join-Path $projectRoot 'Tools')
        ) | Where-Object { Test-Path -LiteralPath $_ }

        $commentScanFiles = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
        foreach ($scanRoot in $commentScanRoots) {
            foreach ($item in (Get-ChildItem -Path $scanRoot -Recurse -File -Include *.ps1, *.psm1, *.psd1)) {
                $commentScanFiles.Add($item)
            }
        }
        foreach ($rootItem in (Get-ChildItem -Path $projectRoot -File | Where-Object { $_.Extension -in @('.ps1', '.psm1', '.psd1') })) {
            $commentScanFiles.Add($rootItem)
        }
    }

    Context "Style checking" {
        It 'Source files contain no trailing whitespace' {
            $files | Should -Not -BeNullOrEmpty
            $badLines = @(
                foreach ($file in $files)
                {
                    $lines = [System.IO.File]::ReadAllLines($file.FullName)
                    $lineCount = $lines.Count

                    for ($i = 0; $i -lt $lineCount; $i++)
                    {
                        if ($lines[$i] -match '\s+$')
                        {
                            'File: {0}, Line: {1}' -f $file.FullName, ($i + 1)
                        }
                    }
                }
            )

            if ($badLines.Count -gt 0)
            {
                throw "The following $($badLines.Count) lines contain trailing whitespace: `r`n`r`n$($badLines -join "`r`n")"
            }
        }

        It 'Source files all end with a newline' {
            $files | Should -Not -BeNullOrEmpty
            $badFiles = @(
                foreach ($file in $files)
                {
                    $string = [System.IO.File]::ReadAllText($file.FullName)
                    if ($string.Length -gt 0 -and $string[-1] -ne "`n")
                    {
                        $file.FullName
                    }
                }
            )

            if ($badFiles.Count -gt 0)
            {
                throw "The following files do not end with a newline: `r`n`r`n$($badFiles -join "`r`n")"
            }
        }
    }

    Context 'PSScriptAnalyzer Rules' {
        It "Should pass <Rule>" -ForEach $ruleData {
            param($Rule)

            $failures = @($analysis | Where-Object RuleName -EQ $Rule)
            if ($failures.Count -gt 0)
            {
                $details = $failures | ForEach-Object {
                    "[{0}] {1}:{2} - {3}" -f $_.Severity, $_.ScriptName, $_.Line, $_.Message
                }
                $failureSummary = $details -join "`r`n"
                $failures.Count | Should -Be 0 -Because "Rule '$Rule' failed with:`r`n$failureSummary"
            }
            else
            {
                $failures.Count | Should -Be 0
            }
        }
    }

    Context 'Code Comment Ban and Ratchet' {
        It 'Passes Measure-NoCodeComment across SnipeitPS, Tests, mcp, Tools, and root PowerShell files' {
            $commentScanFiles.Count | Should -BeGreaterThan 0
            Push-Location -LiteralPath $projectRoot
            try {
                $violations = @(
                    foreach ($scanRoot in $commentScanRoots) {
                        Invoke-ScriptAnalyzer -Path $scanRoot -Recurse -CustomRulePath $customRulePath -IncludeRule 'Measure-NoCodeComment' -Severity @('Error', 'Warning')
                    }
                    foreach ($rootItem in (Get-ChildItem -Path $projectRoot -File | Where-Object { $_.Extension -in @('.ps1', '.psm1', '.psd1') })) {
                        Invoke-ScriptAnalyzer -Path $rootItem.FullName -CustomRulePath $customRulePath -IncludeRule 'Measure-NoCodeComment' -Severity @('Error', 'Warning')
                    }
                ) | Where-Object RuleName -EQ 'Measure-NoCodeComment'
            } finally {
                Pop-Location
            }

            if ($violations.Count -gt 0) {
                $details = $violations | ForEach-Object {
                    "[{0}] {1}:{2} - {3}" -f $_.Severity, $_.ScriptPath, $_.Line, $_.Message
                }
                $violations.Count | Should -Be 0 -Because ("Measure-NoCodeComment failed with:`r`n" + ($details -join "`r`n"))
            } else {
                $violations.Count | Should -Be 0
            }
        }

        It 'Passes PSScriptAnalyzer on custom comment rule module' {
            Push-Location -LiteralPath $projectRoot
            try {
                $ruleModuleViolations = @(Invoke-ScriptAnalyzer -Path $customRulePath -Settings $settingsPath)
            } finally {
                Pop-Location
            }
            $ruleModuleViolations.Count | Should -Be 0
        }

        It 'Has a valid .comment-ratchet.json baseline with no orphaned or non-positive entries' {
            $baseline = Get-Content -LiteralPath $ratchetPath -Raw | ConvertFrom-Json
            $baseline.schemaVersion | Should -Be 1
            ($null -ne $baseline.PSObject.Properties['files']) | Should -BeTrue
            ($null -ne $baseline.files) | Should -BeTrue

            foreach ($prop in $baseline.files.PSObject.Properties) {
                [int]$prop.Value | Should -BeGreaterThan 0 -Because "Entry '$($prop.Name)' should be removed once its ceiling reaches 0"
                $fullTarget = Join-Path $projectRoot ($prop.Name -replace '/', [System.IO.Path]::DirectorySeparatorChar)
                Test-Path -LiteralPath $fullTarget -PathType Leaf | Should -BeTrue -Because "Ratchet entry '$($prop.Name)' must point to an existing file"
            }
        }

        It 'Allows #Requires directives and comment-based help blocks while banning code comments' {
            $sandbox = Join-Path $TestDrive 'ratchet-exempt'
            New-Item -ItemType Directory -Path $sandbox -Force | Out-Null
            $sandboxRatchet = Join-Path $sandbox '.comment-ratchet.json'
            Set-Content -LiteralPath $sandboxRatchet -Value '{"schemaVersion":1,"files":{}}' -Encoding utf8

            $cleanFile = Join-Path $sandbox 'Clean.ps1'
            @'
#Requires -Version 5.1
<#
.SYNOPSIS
Sample clean function.
#>
function Get-SampleClean {
    [CmdletBinding()]
    param()
    return 1
}
'@ | Set-Content -LiteralPath $cleanFile -Encoding utf8

            $commentFile = Join-Path $sandbox 'HasComment.ps1'
            @'
function Get-SampleDirty {
    # disallowed comment
    return 1
}
'@ | Set-Content -LiteralPath $commentFile -Encoding utf8

            $blockCommentFile = Join-Path $sandbox 'HasBlockComment.ps1'
            @'
function Get-SampleBlockDirty {
    <# plain block comment without help directives #>
    return 1
}
'@ | Set-Content -LiteralPath $blockCommentFile -Encoding utf8

            $prevRatchet = $env:SNIPEITPS_COMMENT_RATCHET_PATH
            try {
                $env:SNIPEITPS_COMMENT_RATCHET_PATH = $sandboxRatchet
                $cleanFindings = @(Invoke-ScriptAnalyzer -Path $cleanFile -CustomRulePath $customRulePath -IncludeRule 'Measure-NoCodeComment')
                $cleanFindings.Count | Should -Be 0

                $dirtyFindings = @(Invoke-ScriptAnalyzer -Path $commentFile -CustomRulePath $customRulePath -IncludeRule 'Measure-NoCodeComment')
                $dirtyFindings.Count | Should -Be 1
                $dirtyFindings[0].Severity | Should -Be 'Error'

                $blockFindings = @(Invoke-ScriptAnalyzer -Path $blockCommentFile -CustomRulePath $customRulePath -IncludeRule 'Measure-NoCodeComment')
                $blockFindings.Count | Should -Be 1
                $blockFindings[0].Severity | Should -Be 'Error'
            } finally {
                $env:SNIPEITPS_COMMENT_RATCHET_PATH = $prevRatchet
            }
        }

        It 'Enforces per-file ratchet ceilings and warns when a ceiling can tighten' {
            $sandbox = Join-Path $TestDrive 'ratchet-ceiling'
            New-Item -ItemType Directory -Path $sandbox -Force | Out-Null
            $sandboxRatchet = Join-Path $sandbox '.comment-ratchet.json'
            Set-Content -LiteralPath $sandboxRatchet -Value '{"schemaVersion":1,"files":{"Ratcheted.ps1":2}}' -Encoding utf8

            $targetFile = Join-Path $sandbox 'Ratcheted.ps1'
            $prevRatchet = $env:SNIPEITPS_COMMENT_RATCHET_PATH
            try {
                $env:SNIPEITPS_COMMENT_RATCHET_PATH = $sandboxRatchet

                @'
# one
# two
$x = 1
'@ | Set-Content -LiteralPath $targetFile -Encoding utf8
                $atCeiling = @(Invoke-ScriptAnalyzer -Path $targetFile -CustomRulePath $customRulePath -IncludeRule 'Measure-NoCodeComment')
                $atCeiling.Count | Should -Be 0

                @'
# one
# two
# three
$x = 1
'@ | Set-Content -LiteralPath $targetFile -Encoding utf8
                $overCeiling = @(Invoke-ScriptAnalyzer -Path $targetFile -CustomRulePath $customRulePath -IncludeRule 'Measure-NoCodeComment')
                $overCeiling.Count | Should -Be 1
                $overCeiling[0].Severity | Should -Be 'Error'

                @'
# one
$x = 1
'@ | Set-Content -LiteralPath $targetFile -Encoding utf8
                $underCeiling = @(Invoke-ScriptAnalyzer -Path $targetFile -CustomRulePath $customRulePath -IncludeRule 'Measure-NoCodeComment')
                $underCeiling.Count | Should -Be 1
                $underCeiling[0].Severity | Should -Be 'Warning'
            } finally {
                $env:SNIPEITPS_COMMENT_RATCHET_PATH = $prevRatchet
            }
        }

        It 'Preserves leading dots in baseline keys and detects comments inside expandable-string subexpressions' {
            $sandbox = Join-Path $TestDrive 'ratchet-edge-cases'
            New-Item -ItemType Directory -Path $sandbox -Force | Out-Null
            $sandboxRatchet = Join-Path $sandbox '.comment-ratchet.json'
            Set-Content -LiteralPath $sandboxRatchet -Value '{"schemaVersion":1,"files":{".hidden.ps1":1,"./.prefixed.ps1":1}}' -Encoding utf8

            $hiddenFile = Join-Path $sandbox '.hidden.ps1'
            @'
# allowed under dotfile baseline
$value = 1
'@ | Set-Content -LiteralPath $hiddenFile -Encoding utf8

            $prefixedFile = Join-Path $sandbox '.prefixed.ps1'
            @'
# allowed under ./dotfile baseline
$value = 2
'@ | Set-Content -LiteralPath $prefixedFile -Encoding utf8

            $subexprFile = Join-Path $sandbox 'SubExprComment.ps1'
            @'
$text = "$(
    # nested subexpression comment
    1
)"
'@ | Set-Content -LiteralPath $subexprFile -Encoding utf8

            $literalHashFile = Join-Path $sandbox 'LiteralHash.ps1'
            @'
$a = "literal # inside double quotes"
$b = 'literal # inside single quotes'
$c = "$("nested # literal")"
'@ | Set-Content -LiteralPath $literalHashFile -Encoding utf8

            $prevRatchet = $env:SNIPEITPS_COMMENT_RATCHET_PATH
            try {
                $env:SNIPEITPS_COMMENT_RATCHET_PATH = $sandboxRatchet

                $hiddenFindings = @(Invoke-ScriptAnalyzer -Path $hiddenFile -CustomRulePath $customRulePath -IncludeRule 'Measure-NoCodeComment')
                $hiddenFindings.Count | Should -Be 0

                $prefixedFindings = @(Invoke-ScriptAnalyzer -Path $prefixedFile -CustomRulePath $customRulePath -IncludeRule 'Measure-NoCodeComment')
                $prefixedFindings.Count | Should -Be 0

                $subexprFindings = @(Invoke-ScriptAnalyzer -Path $subexprFile -CustomRulePath $customRulePath -IncludeRule 'Measure-NoCodeComment')
                $subexprFindings.Count | Should -Be 1
                $subexprFindings[0].Severity | Should -Be 'Error'

                $literalFindings = @(Invoke-ScriptAnalyzer -Path $literalHashFile -CustomRulePath $customRulePath -IncludeRule 'Measure-NoCodeComment')
                $literalFindings.Count | Should -Be 0
            } finally {
                $env:SNIPEITPS_COMMENT_RATCHET_PATH = $prevRatchet
            }
        }
    }
}
