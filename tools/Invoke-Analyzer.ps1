<#
.SYNOPSIS
    Runs PSScriptAnalyzer on the module and the tools, and fails on any error or warning.
.DESCRIPTION
    Uses PSScriptAnalyzerSettings.psd1 at the root of the repository. The PowerShell Gallery
    shows these results for a published module, so the goal is none at all.
.EXAMPLE
    .\tools\Invoke-Analyzer.ps1
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Progress shown to the person or the CI log.')]
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Path $PSScriptRoot -Parent

if (-not (Get-Module -ListAvailable -Name PSScriptAnalyzer)) { throw 'PSScriptAnalyzer is required: Install-Module PSScriptAnalyzer -Scope CurrentUser' }
Import-Module -Name PSScriptAnalyzer
Write-Host ('PowerShell {0}, PSScriptAnalyzer {1}' -f $PSVersionTable.PSVersion, (Get-Module -Name PSScriptAnalyzer).Version)

$settings = Join-Path -Path $root -ChildPath 'PSScriptAnalyzerSettings.psd1'
$results = foreach ($folder in 'src', 'tools') {
    Invoke-ScriptAnalyzer -Path (Join-Path -Path $root -ChildPath $folder) -Recurse -Settings $settings
}
$results = @($results)

foreach ($item in $results) {
    $file = if ($item.ScriptPath) { $item.ScriptPath.Substring($root.Length + 1) } else { $item.ScriptName }
    Write-Host ('{0}:{1} [{2}] {3}: {4}' -f $file, $item.Line, $item.Severity, $item.RuleName, $item.Message)
}
if ($results.Count -gt 0) { throw ('PSScriptAnalyzer: {0} problem(s)' -f $results.Count) }
Write-Host 'PSScriptAnalyzer: no error, no warning.'
