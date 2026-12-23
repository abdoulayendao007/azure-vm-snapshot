<#
.SYNOPSIS
    Runs the whole Pester suite and fails unless every test passed: a skipped test is a failure too.
.DESCRIPTION
    Used by the CI and before each delivery, under Windows PowerShell 5.1 and PowerShell 7.
    The run fails when a test fails, is skipped, inconclusive or not run, or when a file
    cannot be loaded: a skipped test (Az missing, no STA thread for WPF) would hide a gap.
    With -RequireMinimumAz, the newest installed version of each Az module must also be
    exactly the minimum version of the manifest, so that the contract test proves the minimums.
.PARAMETER RequireMinimumAz
    Checks that the installed Az modules are exactly the minimum versions of the manifest.
.PARAMETER ResultPath
    Optional path of an NUnit XML result file.
.EXAMPLE
    .\tools\Invoke-Tests.ps1
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Progress shown to the person or the CI log.')]
[CmdletBinding()]
param(
    [switch]$RequireMinimumAz,
    [string]$ResultPath
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Path $PSScriptRoot -Parent

$pester = Get-Module -ListAvailable -Name Pester | Where-Object { $_.Version -ge [version]'5.0.0' } | Sort-Object -Property Version -Descending | Select-Object -First 1
if (-not $pester) { throw 'Pester 5 or later is required: Install-Module Pester -Scope CurrentUser -SkipPublisherCheck' }
Import-Module -Name $pester.Path -Force

$manifest = Import-PowerShellDataFile -Path (Join-Path -Path $root -ChildPath 'src\SnapshotVM\SnapshotVM.psd1')
$env:SNAPSHOTVM_TEST_MINIMUM_AZ = $null
if ($RequireMinimumAz) {
    # The GitHub runners come with a recent Az in a folder of its own (C:\Modules\az_<version>), listed in
    # PSModulePath. Every folder that holds an Az module without its minimum version is left out, for this
    # process and the jobs of the tests only: nothing is uninstalled.
    $kept = foreach ($folder in @($env:PSModulePath -split ';' | Where-Object { $_ })) {
        $other = foreach ($required in $manifest.RequiredModules) {
            $moduleFolder = Join-Path -Path $folder -ChildPath $required.ModuleName
            if ((Test-Path -LiteralPath $moduleFolder) -and -not (Test-Path -LiteralPath (Join-Path -Path $moduleFolder -ChildPath $required.ModuleVersion))) { $required.ModuleName }
        }
        if ($other) { Write-Host ('Left out of PSModulePath: {0} (another version of {1})' -f $folder, ($other -join ', ')) } else { $folder }
    }
    $env:PSModulePath = $kept -join ';'
    # The contract test then requires these exact versions in its job
    $env:SNAPSHOTVM_TEST_MINIMUM_AZ = '1'
}

$azVersions = foreach ($module in 'Az.Accounts', 'Az.Compute', 'Az.ResourceGraph') {
    $newest = Get-Module -ListAvailable -Name $module | Sort-Object -Property Version -Descending | Select-Object -First 1
    [pscustomobject]@{ Name = $module; Version = if ($newest) { $newest.Version.ToString() } else { 'not installed' } }
}
Write-Host ('PowerShell {0} {1}, Pester {2}, thread {3}' -f $PSVersionTable.PSVersion, $PSVersionTable.PSEdition, $pester.Version, [Threading.Thread]::CurrentThread.ApartmentState)
Write-Host ('Az: ' + (($azVersions | ForEach-Object { '{0} {1}' -f $_.Name, $_.Version }) -join ', '))

if ($RequireMinimumAz) {
    $wrong = foreach ($required in $manifest.RequiredModules) {
        $installed = ($azVersions | Where-Object { $_.Name -eq $required.ModuleName }).Version
        if ($installed -ne $required.ModuleVersion) { '{0}: {1} installed, {2} expected' -f $required.ModuleName, $installed, $required.ModuleVersion }
    }
    if ($wrong) { throw ('The minimum versions of the manifest are not the ones installed: ' + ($wrong -join '; ')) }
    Write-Host 'Az modules are exactly the minimum versions of the manifest.'
}

$configuration = New-PesterConfiguration
$configuration.Run.Path = Join-Path -Path $root -ChildPath 'tests'
$configuration.Run.PassThru = $true
$configuration.Output.Verbosity = 'Normal'
if ($ResultPath) {
    $configuration.TestResult.Enabled = $true
    $configuration.TestResult.OutputFormat = 'NUnitXml'
    $configuration.TestResult.OutputPath = $ResultPath
}
$result = Invoke-Pester -Configuration $configuration

$problems = @()
if ($result.FailedCount -gt 0) { $problems += '{0} failed' -f $result.FailedCount }
if ($result.SkippedCount -gt 0) { $problems += '{0} skipped' -f $result.SkippedCount }
if ($result.InconclusiveCount -gt 0) { $problems += '{0} inconclusive' -f $result.InconclusiveCount }
if ($result.NotRunCount -gt 0) { $problems += '{0} not run' -f $result.NotRunCount }
if ($result.FailedContainersCount -gt 0) { $problems += '{0} test file(s) could not run' -f $result.FailedContainersCount }
if ($result.PassedCount -eq 0) { $problems += 'no test passed' }

foreach ($test in @($result.Skipped)) { Write-Host ('Skipped: {0}' -f $test.ExpandedPath) }
if ($problems) { throw ('Test run not clean: ' + ($problems -join ', ')) }
Write-Host ('All {0} tests passed, none skipped.' -f $result.PassedCount)
