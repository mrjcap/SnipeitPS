<#
.SYNOPSIS
PSScriptAnalyzer custom rules enforcing the SnipeitPS code comment ban and ratchet baseline.

.DESCRIPTION
Provides Measure-NoCodeComment, a custom PSScriptAnalyzer rule that bans non-help code comments
across PowerShell source, test, tooling, and manifest files while supporting a per-file ratchet
baseline stored in .comment-ratchet.json. Block comment-based help and #Requires directives are
exempt.
#>

function Find-CommentRatchetFile {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [string]$StartDirectory
    )

    if (-not [string]::IsNullOrWhiteSpace($env:SNIPEITPS_COMMENT_RATCHET_PATH)) {
        if (Test-Path -LiteralPath $env:SNIPEITPS_COMMENT_RATCHET_PATH -PathType Leaf) {
            return (Resolve-Path -LiteralPath $env:SNIPEITPS_COMMENT_RATCHET_PATH).Path
        }
    }

    if ([string]::IsNullOrWhiteSpace($StartDirectory)) {
        return $null
    }

    $dir = $StartDirectory
    while (-not [string]::IsNullOrWhiteSpace($dir)) {
        $candidate = Join-Path -Path $dir -ChildPath '.comment-ratchet.json'
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return $candidate
        }
        $parent = Split-Path -Path $dir -Parent
        if ($parent -eq $dir) {
            break
        }
        $dir = $parent
    }

    return $null
}

function Get-CommentRatchetBaseline {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$RatchetPath
    )

    $raw = [System.IO.File]::ReadAllText($RatchetPath)
    $parsed = $raw | ConvertFrom-Json -ErrorAction Stop
    $map = [hashtable]::new([System.StringComparer]::OrdinalIgnoreCase)

    if ($null -ne $parsed -and $null -ne $parsed.PSObject.Properties['files'] -and $null -ne $parsed.files) {
        foreach ($prop in $parsed.files.PSObject.Properties) {
            $normalizedKey = (($prop.Name -replace '\\', '/') -replace '^(\./)+', '').TrimStart('/')
            $map[$normalizedKey] = [int]$prop.Value
        }
    }

    return @{
        Root  = Split-Path -Path $RatchetPath -Parent
        Files = $map
    }
}

function Get-NormalizedRelativePath {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$RootPath,

        [Parameter(Mandatory = $true)]
        [string]$FilePath
    )

    $fullRoot = [System.IO.Path]::GetFullPath($RootPath).TrimEnd('\', '/')
    $fullFile = [System.IO.Path]::GetFullPath($FilePath)

    if ($fullFile.StartsWith($fullRoot + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase) -or
        $fullFile.StartsWith($fullRoot + '/', [System.StringComparison]::OrdinalIgnoreCase)) {
        return ($fullFile.Substring($fullRoot.Length + 1) -replace '\\', '/')
    }

    return ($fullFile -replace '\\', '/')
}

function Test-IsExemptCommentToken {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)]
        [System.Management.Automation.Language.Token]$Token
    )

    if ($Token.Text -imatch '^#Requires\b') {
        return $true
    }

    $cbhPattern = '(?m)^\s*\.(SYNOPSIS|DESCRIPTION|PARAMETER|EXAMPLE|INPUTS|OUTPUTS|NOTES|LINK|COMPONENT|ROLE|FUNCTIONALITY|FORWARDHELPTARGETNAME|FORWARDHELPCATEGORY|REMOTEHELPRUNSPACE|EXTERNALHELP)\b'
    if ($Token.Text -match '^<#' -and $Token.Text -imatch $cbhPattern) {
        return $true
    }

    return $false
}

function Add-ProhibitedCommentToken {
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()]
        [System.Collections.IEnumerable]$Tokens,

        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [ValidateNotNull()]
        [System.Collections.Generic.List[System.Management.Automation.Language.Token]]$Results
    )

    if ($null -eq $Tokens) {
        return
    }

    foreach ($token in $Tokens) {
        if ($token.Kind -eq [System.Management.Automation.Language.TokenKind]::Comment) {
            if (-not (Test-IsExemptCommentToken -Token $token)) {
                $Results.Add($token)
            }
            continue
        }

        if ($token -is [System.Management.Automation.Language.StringExpandableToken] -and $null -ne $token.NestedTokens) {
            Add-ProhibitedCommentToken -Tokens $token.NestedTokens -Results $Results
        }
    }
}

function Measure-NoCodeComment {
    <#
    .SYNOPSIS
    Disallows non-help code comments in PowerShell files subject to the .comment-ratchet.json ceiling.

    .DESCRIPTION
    Inspects PowerShell lexer tokens for Comment tokens, exempting #Requires directives and
    block comment-based help. Compares the remaining code comment count against the per-file
    ceiling in .comment-ratchet.json (default 0 for unlisted files). Emits Error diagnostics when
    the count exceeds the ceiling and a Warning diagnostic when the count drops below a non-zero
    ceiling so the ratchet is tightened.

    .PARAMETER ScriptBlockAst
    Root ScriptBlockAst supplied by PSScriptAnalyzer for the analyzed file.

    .OUTPUTS
    Microsoft.Windows.PowerShell.ScriptAnalyzer.Generic.DiagnosticRecord[]
    #>
    [CmdletBinding()]
    [OutputType([Microsoft.Windows.PowerShell.ScriptAnalyzer.Generic.DiagnosticRecord[]])]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [System.Management.Automation.Language.ScriptBlockAst]$ScriptBlockAst
    )

    if ($null -ne $ScriptBlockAst.Parent) {
        return
    }

    $filePath = $ScriptBlockAst.Extent.File
    $tokens = $null
    $parseErrors = $null
    if (-not [string]::IsNullOrWhiteSpace($filePath) -and (Test-Path -LiteralPath $filePath -PathType Leaf)) {
        $null = [System.Management.Automation.Language.Parser]::ParseFile($filePath, [ref]$tokens, [ref]$parseErrors)
    }
    else {
        $null = [System.Management.Automation.Language.Parser]::ParseInput($ScriptBlockAst.Extent.Text, [ref]$tokens, [ref]$parseErrors)
    }

    if ($null -eq $tokens -or $tokens.Count -eq 0) {
        return
    }

    $prohibited = [System.Collections.Generic.List[System.Management.Automation.Language.Token]]::new()
    Add-ProhibitedCommentToken -Tokens $tokens -Results $prohibited

    $allowed = 0
    $displayPath = $filePath

    if (-not [string]::IsNullOrWhiteSpace($filePath)) {
        $startDir = Split-Path -Path $filePath -Parent
        $ratchetPath = Find-CommentRatchetFile -StartDirectory $startDir
        if (-not [string]::IsNullOrWhiteSpace($ratchetPath)) {
            $baseline = Get-CommentRatchetBaseline -RatchetPath $ratchetPath
            $relPath = Get-NormalizedRelativePath -RootPath $baseline.Root -FilePath $filePath
            $displayPath = $relPath
            if ($baseline.Files.ContainsKey($relPath)) {
                $allowed = [int]$baseline.Files[$relPath]
            }
        }
    }

    $actual = $prohibited.Count

    if ($actual -gt $allowed) {
        $excessCount = $actual - $allowed
        for ($i = $allowed; $i -lt $actual; $i++) {
            $offendingToken = $prohibited[$i]
            $message = if ($allowed -eq 0) {
                "Code comments are banned ($actual found, ratchet ceiling 0). Delete tautologies/stale comments, move decision records to docs/adr/, or file an issue for excuses."
            }
            else {
                "Code comment count ($actual) exceeds ratchet ceiling ($allowed) for '$displayPath' by $excessCount. Remove excess comments or run /delete-comment."
            }

            [Microsoft.Windows.PowerShell.ScriptAnalyzer.Generic.DiagnosticRecord]::new(
                $message,
                $offendingToken.Extent,
                'Measure-NoCodeComment',
                [Microsoft.Windows.PowerShell.ScriptAnalyzer.Generic.DiagnosticSeverity]::Error,
                $filePath,
                $null,
                $null
            )
        }
        return
    }

    if ($actual -lt $allowed) {
        $guidance = if ($actual -eq 0) {
            "remove '$displayPath' from .comment-ratchet.json"
        }
        else {
            "lower '$displayPath' in .comment-ratchet.json to $actual"
        }
        $message = "Comment ratchet ceiling for '$displayPath' is stale ($allowed allowed, $actual found). Tighten the ratchet: $guidance."

        [Microsoft.Windows.PowerShell.ScriptAnalyzer.Generic.DiagnosticRecord]::new(
            $message,
            $ScriptBlockAst.Extent,
            'Measure-NoCodeComment',
            [Microsoft.Windows.PowerShell.ScriptAnalyzer.Generic.DiagnosticSeverity]::Warning,
            $filePath,
            $null,
            $null
        )
    }
}

Export-ModuleMember -Function 'Measure-NoCodeComment'
