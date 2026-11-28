@{
    Severity            = @('Error', 'Warning')
    IncludeDefaultRules = $true
    CustomRulePath      = @(
        './Tools/PSScriptAnalyzerRules/SnipeitPS.CommentRules.psm1'
    )
    ExcludeRules        = @(
        'PSAvoidUsingUserNameAndPassWordParams',
        'PSAvoidUsingPlainTextForPassword'
    )
}
