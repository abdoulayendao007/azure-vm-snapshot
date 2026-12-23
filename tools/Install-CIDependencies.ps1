<#
.SYNOPSIS
    Installs the modules the CI needs, for the current PowerShell edition and user.
.DESCRIPTION
    -Pester and -PSScriptAnalyzer install the pinned versions below.
    -Az Latest installs the newest Az.Accounts, Az.Compute and Az.ResourceGraph.
    -Az Minimum installs exactly the minimum versions of the module manifest, and removes any
    newer version pulled in as a dependency, so that the tests run on the minimums only.
    Meant for a CI runner: on a workstation, it changes the modules of the current user.
.EXAMPLE
    .\tools\Install-CIDependencies.ps1 -Pester -Az Minimum
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Progress shown to the person or the CI log.')]
[CmdletBinding()]
param(
    [switch]$Pester,
    [switch]$PSScriptAnalyzer,
    [ValidateSet('None', 'Latest', 'Minimum')][string]$Az = 'None'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$pesterVersion = '6.3.0'
$analyzerVersion = '1.25.0'
$root = Split-Path -Path $PSScriptRoot -Parent

if ($PSVersionTable.PSEdition -eq 'Desktop') {
    # Windows PowerShell 5.1: TLS 1.2 for the Gallery, and the NuGet provider used by Install-Module
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $null = Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Scope CurrentUser -Force
}
Set-PSRepository -Name PSGallery -InstallationPolicy Trusted

function Install-Exact([string]$Name, [string]$Version) {
    Write-Host ('Installing {0} {1}' -f $Name, $Version)
    # -SkipPublisherCheck: Windows ships an old Pester signed by another publisher
    Install-Module -Name $Name -RequiredVersion $Version -Scope CurrentUser -Force -AllowClobber -SkipPublisherCheck -Repository PSGallery
}

if ($Pester) { Install-Exact -Name Pester -Version $pesterVersion }
if ($PSScriptAnalyzer) { Install-Exact -Name PSScriptAnalyzer -Version $analyzerVersion }

$azModules = @('Az.Accounts', 'Az.Compute', 'Az.ResourceGraph')
if ($Az -eq 'Latest') {
    foreach ($name in $azModules) {
        Write-Host ('Installing the latest {0}' -f $name)
        Install-Module -Name $name -Scope CurrentUser -Force -AllowClobber -Repository PSGallery
    }
}
elseif ($Az -eq 'Minimum') {
    $manifest = Import-PowerShellDataFile -Path (Join-Path -Path $root -ChildPath 'src\SnapshotVM\SnapshotVM.psd1')
    $minimums = @{}
    foreach ($required in $manifest.RequiredModules) { $minimums[$required.ModuleName] = $required.ModuleVersion }
    # Az.Accounts first, so that the other modules find their dependency already there
    foreach ($name in $azModules) { Install-Exact -Name $name -Version $minimums[$name] }
    foreach ($name in $azModules) {
        foreach ($extra in @(Get-InstalledModule -Name $name -AllVersions | Where-Object { $_.Version.ToString() -ne $minimums[$name] })) {
            Write-Host ('Removing {0} {1}, newer than the minimum' -f $name, $extra.Version)
            Uninstall-Module -Name $name -RequiredVersion $extra.Version -Force
        }
    }
}

Get-Module -ListAvailable -Name (@('Pester', 'PSScriptAnalyzer') + $azModules) |
    Sort-Object -Property Name, Version |
    ForEach-Object { Write-Host ('  {0} {1}  {2}' -f $_.Name, $_.Version, $_.ModuleBase) }
