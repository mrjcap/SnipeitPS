<#
.SYNOPSIS
PSScriptAnalyzer custom rules enforcing the SnipeitPS code comment ban and ratchet baseline.

.DESCRIPTION
Provides Measure-NoCodeComment, a custom PSScriptAnalyzer rule that bans non-help code comments
across PowerShell source, test, tooling, and manifest files while supporting a per-file ratchet
baseline stored in .comment-ratchet.json. Block comment-based help and #Requires directives are
exempt.
#>

$script:CommentRatchetDirCache = [hashtable]::new([System.StringComparer]::OrdinalIgnoreCase)
$script:CommentRatchetBaselineCache = [hashtable]::new([System.StringComparer]::OrdinalIgnoreCase)
$script:RequiresExemptRegex = [regex]::new(
    '^#Requires\b',
    [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::Compiled
)
$script:CbhExemptRegex = [regex]::new(
    '^\s*\.(SYNOPSIS|DESCRIPTION|PARAMETER|EXAMPLE|INPUTS|OUTPUTS|NOTES|LINK|COMPONENT|ROLE|FUNCTIONALITY|FORWARDHELPTARGETNAME|FORWARDHELPCATEGORY|REMOTEHELPRUNSPACE|EXTERNALHELP)\b',
    [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::Multiline -bor [System.Text.RegularExpressions.RegexOptions]::Compiled
)

function Find-CommentRatchetFile {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [string]$StartDirectory
    )

    if (-not [string]::IsNullOrWhiteSpace($env:SNIPEITPS_COMMENT_RATCHET_PATH)) {
        if ([System.IO.File]::Exists($env:SNIPEITPS_COMMENT_RATCHET_PATH)) {
            return [System.IO.Path]::GetFullPath($env:SNIPEITPS_COMMENT_RATCHET_PATH)
        }
    }

    if ([string]::IsNullOrWhiteSpace($StartDirectory)) {
        return $null
    }

    $cached = $script:CommentRatchetDirCache[$StartDirectory]
    if (-not [string]::IsNullOrWhiteSpace($cached) -and [System.IO.File]::Exists($cached)) {
        return $cached
    }

    $dir = $StartDirectory
    while (-not [string]::IsNullOrWhiteSpace($dir)) {
        $candidate = [System.IO.Path]::Combine($dir, '.comment-ratchet.json')
        if ([System.IO.File]::Exists($candidate)) {
            $script:CommentRatchetDirCache[$StartDirectory] = $candidate
            return $candidate
        }
        $parent = [System.IO.Path]::GetDirectoryName($dir)
        if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $dir) {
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

    $fi = [System.IO.FileInfo]::new($RatchetPath)
    $mtimeTicks = $fi.LastWriteTimeUtc.Ticks
    $fileLen = $fi.Length
    $cached = $script:CommentRatchetBaselineCache[$RatchetPath]
    $isSteady = ([System.DateTime]::UtcNow.Ticks - $mtimeTicks) -gt 10000000L

    if ($null -ne $cached -and $cached.Ticks -eq $mtimeTicks -and $cached.Length -eq $fileLen -and $isSteady) {
        return $cached.Baseline
    }

    $raw = [System.IO.File]::ReadAllText($RatchetPath)
    if ($null -ne $cached -and $cached.Raw -ceq $raw) {
        $cached.Ticks = $mtimeTicks
        $cached.Length = $fileLen
        return $cached.Baseline
    }

    $parsed = $raw | ConvertFrom-Json -ErrorAction Stop
    $map = [hashtable]::new([System.StringComparer]::OrdinalIgnoreCase)

    if ($null -ne $parsed -and $null -ne $parsed.PSObject.Properties['files'] -and $null -ne $parsed.files) {
        foreach ($prop in $parsed.files.PSObject.Properties) {
            $normalizedKey = (($prop.Name -replace '\\', '/') -replace '^(\./)+', '').TrimStart('/')
            $map[$normalizedKey] = [int]$prop.Value
        }
    }

    $baseline = @{
        Root  = [System.IO.Path]::GetDirectoryName($RatchetPath)
        Files = $map
    }
    $script:CommentRatchetBaselineCache[$RatchetPath] = @{
        Ticks    = $mtimeTicks
        Length   = $fileLen
        Raw      = $raw
        Baseline = $baseline
    }
    return $baseline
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

    $text = $Token.Text
    if ($script:RequiresExemptRegex.IsMatch($text)) {
        return $true
    }

    if ($text.StartsWith('<#', [System.StringComparison]::Ordinal) -and $script:CbhExemptRegex.IsMatch($text)) {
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
        [System.Collections.Generic.List[System.Management.Automation.Language.Token]]$Results,

        [int]$MinHashOffset = -1,

        [int]$MaxHashOffset = -1
    )

    if ($null -eq $Tokens) {
        return
    }

    $commentKind = [System.Management.Automation.Language.TokenKind]::Comment
    if ($MinHashOffset -ge 0 -and $Tokens -is [System.Management.Automation.Language.Token[]]) {
        $lo = 0
        $hi = $Tokens.Length - 1
        while ($lo -lt $hi) {
            $mid = ($lo + $hi) -shr 1
            if ($Tokens[$mid].Extent.EndOffset -lt $MinHashOffset) {
                $lo = $mid + 1
            }
            else {
                $hi = $mid
            }
        }
        for ($i = $lo; $i -lt $Tokens.Length; $i++) {
            $token = $Tokens[$i]
            if ($MaxHashOffset -ge 0 -and $token.Extent.StartOffset -gt $MaxHashOffset) {
                break
            }
            if ($token.Kind -eq $commentKind) {
                if (-not (Test-IsExemptCommentToken -Token $token)) {
                    $Results.Add($token)
                }
                continue
            }
            if ($token -is [System.Management.Automation.Language.StringExpandableToken] -and $null -ne $token.NestedTokens) {
                Add-ProhibitedCommentToken -Tokens $token.NestedTokens -Results $Results -MaxHashOffset $MaxHashOffset
            }
        }
        return
    }

    foreach ($token in $Tokens) {
        if ($MaxHashOffset -ge 0 -and $token.Extent.StartOffset -gt $MaxHashOffset) {
            break
        }

        if ($token.Kind -eq $commentKind) {
            if (-not (Test-IsExemptCommentToken -Token $token)) {
                $Results.Add($token)
            }
            continue
        }

        if ($token -is [System.Management.Automation.Language.StringExpandableToken] -and $null -ne $token.NestedTokens) {
            Add-ProhibitedCommentToken -Tokens $token.NestedTokens -Results $Results -MaxHashOffset $MaxHashOffset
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

    .PARAMETER Token
    Lexer token array supplied by PSScriptAnalyzer for the analyzed file.

    .OUTPUTS
    Microsoft.Windows.PowerShell.ScriptAnalyzer.Generic.DiagnosticRecord[]
    #>
    [CmdletBinding()]
    [OutputType([Microsoft.Windows.PowerShell.ScriptAnalyzer.Generic.DiagnosticRecord[]])]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [System.Management.Automation.Language.Token[]]$Token
    )

    if ($null -eq $Token -or $Token.Count -eq 0) {
        return
    }

    $firstExtent = $Token[0].Extent
    $filePath = $firstExtent.File
    if ([string]::IsNullOrWhiteSpace($filePath)) {
        foreach ($tok in $Token) {
            if ($null -ne $tok -and $null -ne $tok.Extent -and -not [string]::IsNullOrWhiteSpace($tok.Extent.File)) {
                $filePath = $tok.Extent.File
                $firstExtent = $tok.Extent
                break
            }
        }
    }

    $prohibited = [System.Collections.Generic.List[System.Management.Automation.Language.Token]]::new()
    $fullScript = if ($null -ne $firstExtent -and $null -ne $firstExtent.StartScriptPosition) {
        $firstExtent.StartScriptPosition.GetFullScript()
    }
    else {
        $null
    }
    if ($null -ne $fullScript) {
        $firstHashOffset = $fullScript.IndexOf([char]'#')
        if ($firstHashOffset -ge 0) {
            $lastHashOffset = $fullScript.LastIndexOf([char]'#')
            Add-ProhibitedCommentToken -Tokens $Token -Results $prohibited -MinHashOffset $firstHashOffset -MaxHashOffset $lastHashOffset
        }
    }
    else {
        Add-ProhibitedCommentToken -Tokens $Token -Results $prohibited
    }

    $allowed = 0
    $displayPath = $filePath

    if (-not [string]::IsNullOrWhiteSpace($filePath)) {
        $startDir = [System.IO.Path]::GetDirectoryName($filePath)
        $ratchetPath = Find-CommentRatchetFile -StartDirectory $startDir
        if (-not [string]::IsNullOrWhiteSpace($ratchetPath)) {
            $baseline = Get-CommentRatchetBaseline -RatchetPath $ratchetPath
            if ($baseline.Files.Count -gt 0) {
                $relPath = Get-NormalizedRelativePath -RootPath $baseline.Root -FilePath $filePath
                $displayPath = $relPath
                if ($baseline.Files.ContainsKey($relPath)) {
                    $allowed = [int]$baseline.Files[$relPath]
                }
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
            $firstExtent,
            'Measure-NoCodeComment',
            [Microsoft.Windows.PowerShell.ScriptAnalyzer.Generic.DiagnosticSeverity]::Warning,
            $filePath,
            $null,
            $null
        )
    }
}

Export-ModuleMember -Function 'Measure-NoCodeComment'
