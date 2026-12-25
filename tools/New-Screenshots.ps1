<#
.SYNOPSIS
    Generates the screenshots of the README: the real window and the real console, on a fake Azure.
.DESCRIPTION
    Nothing reaches Azure: tools\Screenshots\DemoAzure.ps1 replaces every Az cmdlet with invented data
    (admin@example.com, tenant Demo, subscription sub-demo). The windows appear on the screen for about
    20 seconds per language, one language at a time: do not use the mouse or the keyboard meanwhile.
    The buttons of the message boxes and the "What if:" prefix follow the language of Windows, not -Language.
.PARAMETER Language
    en, fr or both (default).
.PARAMETER OutputPath
    Folder of the PNG files. Default: docs\images.
.EXAMPLE
    .\tools\New-Screenshots.ps1 -Language en
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Progress shown to the person.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes image files only.')]
[CmdletBinding()]
param(
    [ValidateSet('en', 'fr')][string[]]$Language = @('en', 'fr'),
    [string]$OutputPath
)

$ErrorActionPreference = 'Stop'
# Not a parameter default: Windows PowerShell 5.1 leaves $PSScriptRoot empty there with powershell.exe -File
if (-not $OutputPath) { $OutputPath = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath 'docs\images' }
$scenes = Join-Path -Path $PSScriptRoot -ChildPath 'Screenshots'
$null = New-Item -ItemType Directory -Path $OutputPath -Force
$OutputPath = (Resolve-Path -LiteralPath $OutputPath).Path

foreach ($code in $Language) {
    Write-Host ('Window, {0}' -f $code)
    & powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path -Path $scenes -ChildPath 'WindowScene.ps1') -Language $code -OutputPath $OutputPath
    if ($LASTEXITCODE -ne 0) { throw ('The window scene failed ({0}).' -f $code) }

    Write-Host ('Console, {0}' -f $code)
    & powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path -Path $scenes -ChildPath 'ConsoleCapture.ps1') -Language $code -OutputPath $OutputPath
    if ($LASTEXITCODE -ne 0) { throw ('The console scene failed ({0}).' -f $code) }
}
Get-ChildItem -LiteralPath $OutputPath -Filter '*.png' | ForEach-Object { Write-Host ('  {0}  {1:N0} KB' -f $_.Name, ($_.Length / 1KB)) }
