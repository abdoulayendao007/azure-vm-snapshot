# Contract with the real Az modules: every cmdlet, parameter and property the module relies on,
# listed in _Helpers\AzContract.psd1. The other tests use strict stubs; this file checks that the
# real Az cmdlets match them, in whatever versions are installed. The CI runs it with the newest
# versions and with the exact minimum versions of the manifest, which proves the minimums.
# The real modules are loaded in a background job (a separate process), so that they never shadow
# the stubs of the other test files.

BeforeDiscovery {
    $contract = Import-PowerShellDataFile -Path (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\AzContract.psd1')
    $cmdletCases = @($contract.Cmdlets | ForEach-Object { @{ Cmdlet = $_.Cmdlet } })
}

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    $script:AzInstalled = @('Az.Accounts', 'Az.Compute', 'Az.ResourceGraph' | Where-Object { -not (Get-Module -ListAvailable -Name $_) }).Count -eq 0
    $script:Report = $null
    if (-not $script:AzInstalled) { return }

    $contract = Import-PowerShellDataFile -Path (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\AzContract.psd1')
    $job = Start-Job -ArgumentList @($contract.Cmdlets, $contract.Properties) -ScriptBlock {
        param($Cmdlets, $Properties)
        $ErrorActionPreference = 'Stop'
        $versions = @{}
        foreach ($module in 'Az.Accounts', 'Az.Compute', 'Az.ResourceGraph') {
            Import-Module -Name $module -WarningAction SilentlyContinue
            $versions[$module] = (Get-Module -Name $module).Version.ToString()
        }

        function Get-ElementType([type]$Type) {
            # The element type of an array or a generic list, otherwise the type itself
            if ($Type.IsArray) { return $Type.GetElementType() }
            if ($Type.IsGenericType -and $Type.GetGenericArguments().Count -eq 1 -and [Collections.IEnumerable].IsAssignableFrom($Type)) { return $Type.GetGenericArguments()[0] }
            $Type
        }

        $missing = New-Object -TypeName System.Collections.Generic.List[string]
        $firstRange = 'no range'
        foreach ($entry in $Cmdlets) {
            $name = $entry.Cmdlet
            $command = Get-Command -Name $name -Module $entry.Module -CommandType Cmdlet -ErrorAction SilentlyContinue
            if (-not $command) { $missing.Add("$name (cmdlet)"); continue }
            $parameterNames = @($command.Parameters.Keys)
            foreach ($parameter in $entry.Parameters) {
                if ($parameterNames -notcontains $parameter) { $missing.Add("$name -$parameter") }
            }
            if ($name -eq 'Connect-AzAccount') {
                # An abandoned sign-in is stopped: the cmdlet must handle it itself, or it would go on in the background
                $stop = $command.ImplementingType.GetMethod('StopProcessing', [Reflection.BindingFlags]'Instance, NonPublic')
                if (-not $stop -or $stop.DeclaringType -eq [System.Management.Automation.Cmdlet]) { $missing.Add("$name (cannot be stopped)") }
            }
            if ($name -eq 'Search-AzGraph' -and $command.Parameters['First']) {
                $range = @($command.Parameters['First'].Attributes | Where-Object { $_ -is [System.Management.Automation.ValidateRangeAttribute] }) | Select-Object -First 1
                if ($range) { $firstRange = '{0}..{1}' -f $range.MinRange, $range.MaxRange }
            }
            if ($Properties.ContainsKey($name)) {
                $types = @($command.OutputType | ForEach-Object { $_.Type } | Where-Object { $_ -and $_ -ne [object] -and $_ -ne [psobject] })
                if ($types.Count -eq 0) { $missing.Add("$name (no output type)"); continue }
                foreach ($path in $Properties[$name]) {
                    $found = $false
                    foreach ($type in $types) {
                        $current = $type
                        $ok = $true
                        foreach ($part in $path.Split('.')) {
                            # On the type itself (a response object), otherwise on its elements (a list of disks)
                            $property = $current.GetProperty($part)
                            if (-not $property) { $property = (Get-ElementType $current).GetProperty($part) }
                            if (-not $property) { $ok = $false; break }
                            $current = $property.PropertyType
                        }
                        if ($ok) { $found = $true; break }
                    }
                    if (-not $found) { $missing.Add("$name output .$path (types: $(($types | ForEach-Object { $_.FullName }) -join ', '))") }
                }
            }
        }
        [pscustomobject]@{ Versions = $versions; Missing = @($missing); FirstRange = $firstRange }
    }
    $null = Wait-Job -Job $job -Timeout 600
    $script:Report = Receive-Job -Job $job -ErrorAction Stop
    Remove-Job -Job $job -Force
    Write-Host ('    Az versions checked: Az.Accounts {0}, Az.Compute {1}, Az.ResourceGraph {2}' -f $script:Report.Versions['Az.Accounts'], $script:Report.Versions['Az.Compute'], $script:Report.Versions['Az.ResourceGraph'])
    foreach ($line in $script:Report.Missing) { Write-Host "    missing: $line" }
}

Describe 'Contract with the real Az modules' {
    BeforeEach {
        if (-not $script:AzInstalled) { Set-ItResult -Skipped -Because 'the Az modules are not installed' }
    }

    It 'loads versions at least as recent as the minimums of the manifest' {
        $manifest = Import-PowerShellDataFile -Path (Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM\SnapshotVM.psd1')
        foreach ($module in $manifest.RequiredModules) {
            [version]$script:Report.Versions[$module.ModuleName] | Should -BeGreaterOrEqual ([version]$module.ModuleVersion) -Because $module.ModuleName
            # Set by tools\Invoke-Tests.ps1 -RequireMinimumAz: a newer version would prove nothing about the minimums
            if ($env:SNAPSHOTVM_TEST_MINIMUM_AZ) { $script:Report.Versions[$module.ModuleName] | Should -BeExactly $module.ModuleVersion }
        }
    }

    It '<Cmdlet> exists with every parameter and output property the module uses' -ForEach $cmdletCases {
        @($script:Report.Missing | Where-Object { $_ -like "$Cmdlet *" }) | Should -BeNullOrEmpty
    }

    It 'Search-AzGraph accepts -First 1000' {
        if ($script:Report.FirstRange -ne 'no range') {
            [int]($script:Report.FirstRange -split '\.\.')[1] | Should -BeGreaterOrEqual 1000
        }
    }

    It 'covers every Az cmdlet called by the module' {
        $contract = Import-PowerShellDataFile -Path (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\AzContract.psd1')
        $listed = @($contract.Cmdlets | ForEach-Object { $_.Cmdlet })
        $source = Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM'
        $code = Get-ChildItem -LiteralPath $source -Filter '*.ps1' -File -Recurse | ForEach-Object {
            # Code only: comments and help text name cmdlets without calling them
            [regex]::Replace((Get-Content -LiteralPath $_.FullName -Raw), '(?s)<#.*?#>|#[^\r\n]*', '')
        }
        $called = @([regex]::Matches(($code -join "`n"), '\b[A-Z][a-z]+-Az[A-Z][A-Za-z]+\b') | ForEach-Object { $_.Value } | Sort-Object -Unique)
        # Functions of the module itself whose names look like Az cmdlets
        $own = @('Initialize-AzSession', 'Connect-AzSession', 'Switch-AzTenant', 'Disable-AzLoginPrompt',
            'Invoke-AzSessionSignIn', 'Restore-AzPreviousContext', 'Invoke-AzSignIn', 'Start-AzSignIn', 'Get-AzAccountsModulePath')
        @($called | Where-Object { $_ -notin $listed -and $_ -notin $own }) | Should -BeNullOrEmpty
    }
}
