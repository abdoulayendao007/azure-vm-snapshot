<#
.SYNOPSIS
    Checks the module, then publishes it to the PowerShell Gallery. With -Rehearsal, nothing is published.
.DESCRIPTION
    Called by .github/workflows/release.yml. Before anything is sent, it checks that:
    - the manifest is valid (the Az modules must be installed);
    - the tag of the release is v<version of the manifest>, for example v1.0.0;
    - the section of this version in CHANGELOG.md has a date, not "Unreleased";
    - this version is not on the Gallery yet: a published version can never be replaced.
    The API key is read from the PSGALLERY_API_KEY environment variable, never from a parameter.
.PARAMETER Tag
    Tag of the release. Required to publish, optional for a rehearsal.
.PARAMETER Rehearsal
    Same checks, then Publish-Module -WhatIf with a dummy key. An undated changelog section is only a warning.
.PARAMETER RepositoryRoot
    Folder of the repository. Default: the parent folder of this script.
.EXAMPLE
    .\tools\Publish-SnapshotVM.ps1 -Rehearsal
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Progress shown to the person or the CI log.')]
[CmdletBinding()]
param(
    [string]$Tag,
    [switch]$Rehearsal,
    [string]$RepositoryRoot
)

$ErrorActionPreference = 'Stop'
# Not a parameter default: Windows PowerShell 5.1 leaves $PSScriptRoot empty there with powershell.exe -File
if (-not $RepositoryRoot) { $RepositoryRoot = Split-Path -Path $PSScriptRoot -Parent }
$moduleFolder = Join-Path -Path $RepositoryRoot -ChildPath 'src\SnapshotVM'
$manifestPath = Join-Path -Path $moduleFolder -ChildPath 'SnapshotVM.psd1'

$null = Test-ModuleManifest -Path $manifestPath
$manifest = Import-PowerShellDataFile -Path $manifestPath
$version = [string]$manifest.ModuleVersion
$prerelease = [string]$manifest.PrivateData.PSData.Prerelease
if ($prerelease) { $version = '{0}-{1}' -f $version, $prerelease.TrimStart('-') }
Write-Host ('Manifest valid: SnapshotVM {0}' -f $version)

if (-not $Tag -and -not $Rehearsal) { throw 'A tag is required to publish.' }
if ($Tag) {
    if ($Tag -cne "v$version") { throw ('The tag {0} does not match the manifest: v{1} expected.' -f $Tag, $version) }
    Write-Host ('Tag {0} matches the manifest.' -f $Tag)
}

$changelog = Get-Content -LiteralPath (Join-Path -Path $RepositoryRoot -ChildPath 'CHANGELOG.md') -Raw
$heading = [regex]::Match($changelog, '(?m)^## \[' + [regex]::Escape($version) + '\] - (?<date>[^\r\n]+)')
if (-not $heading.Success) { throw ('CHANGELOG.md has no section "## [{0}] - <date>".' -f $version) }
if ($heading.Groups['date'].Value.Trim() -notmatch '^\d{4}-\d{2}-\d{2}$') {
    $message = 'CHANGELOG.md: the section of {0} has no date yet ("{1}").' -f $version, $heading.Groups['date'].Value.Trim()
    if (-not $Rehearsal) { throw $message }
    Write-Warning $message
}
else { Write-Host ('Changelog dated {0}.' -f $heading.Groups['date'].Value.Trim()) }

# Finding nothing is the normal case for a new version, hence SilentlyContinue
$search = @{ Name = 'SnapshotVM'; RequiredVersion = $version; Repository = 'PSGallery'; ErrorAction = 'SilentlyContinue' }
# Only for a preview: the PowerShellGet of Windows PowerShell 5.1 does not have this parameter
if ($prerelease) { $search.AllowPrerelease = $true }
$published = Find-Module @search
if ($published) {
    $message = 'SnapshotVM {0} is already on the PowerShell Gallery: raise ModuleVersion in the manifest.' -f $version
    if (-not $Rehearsal) { throw $message }
    Write-Warning $message
}

Write-Host 'Files of the module:'
Get-ChildItem -LiteralPath $moduleFolder -Recurse -File | ForEach-Object { Write-Host ('  {0}' -f $_.FullName.Substring($moduleFolder.Length + 1)) }

if ($Rehearsal) {
    Publish-Module -Path $moduleFolder -Repository PSGallery -NuGetApiKey 'rehearsal' -WhatIf
    Write-Host 'Rehearsal finished: nothing was published.'
    return
}

if ([string]::IsNullOrWhiteSpace($env:PSGALLERY_API_KEY)) { throw 'The PSGALLERY_API_KEY environment variable is empty.' }
Publish-Module -Path $moduleFolder -Repository PSGallery -NuGetApiKey $env:PSGALLERY_API_KEY
Write-Host ('SnapshotVM {0} published: https://www.powershellgallery.com/packages/SnapshotVM/{0}' -f $version)
