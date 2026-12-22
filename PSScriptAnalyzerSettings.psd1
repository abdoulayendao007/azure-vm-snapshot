# PSScriptAnalyzer settings of the repository, used by tools/Invoke-Analyzer.ps1 and the CI.
# The PowerShell Gallery shows the errors and warnings of a published module: the goal is none.
# A rule is never turned off here for the whole repository: an exception is written next to the
# code, with [Diagnostics.CodeAnalysis.SuppressMessageAttribute] and a justification.
@{
    Severity     = @('Error', 'Warning')
    IncludeDefaultRules = $true
    Rules        = @{
        # The module runs on Windows PowerShell 5.1 and PowerShell 7
        PSUseCompatibleSyntax = @{
            Enable         = $true
            TargetVersions = @('5.1', '7.2')
        }
    }
}
