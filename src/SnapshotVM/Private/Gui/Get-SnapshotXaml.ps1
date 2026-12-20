function Get-SnapshotXaml {
    <#
    .SYNOPSIS
        Returns the XAML of a window of the module, translated in the current language.
    .DESCRIPTION
        Each {{Key}} token is replaced by Get-SnapshotMessage 'Key', escaped for XML.
    .PARAMETER Name
        MainWindow or TenantDialog (file Gui\<Name>.xaml of the module).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('MainWindow', 'TenantDialog')][string]$Name
    )

    $path = Join-Path -Path (Join-Path -Path $script:ModuleRoot -ChildPath 'Gui') -ChildPath ('{0}.xaml' -f $Name)
    $text = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
    $evaluator = [Text.RegularExpressions.MatchEvaluator] {
        param($Match)
        [Security.SecurityElement]::Escape([string](Get-SnapshotMessage $Match.Groups[1].Value))
    }
    return [regex]::Replace($text, '\{\{(\w+)\}\}', $evaluator)
}
