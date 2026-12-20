BeforeDiscovery {
    $stubCases = @(
        @{ Stub = 'Get-AzContext'; Module = 'Az.Accounts' }
        @{ Stub = 'Get-AzSubscription'; Module = 'Az.Accounts' }
        @{ Stub = 'Get-AzTenant'; Module = 'Az.Accounts' }
        @{ Stub = 'Connect-AzAccount'; Module = 'Az.Accounts' }
        @{ Stub = 'Set-AzContext'; Module = 'Az.Accounts' }
        @{ Stub = 'Update-AzConfig'; Module = 'Az.Accounts' }
        @{ Stub = 'Search-AzGraph'; Module = 'Az.ResourceGraph' }
        @{ Stub = 'Get-AzVM'; Module = 'Az.Compute' }
        @{ Stub = 'Get-AzDisk'; Module = 'Az.Compute' }
        @{ Stub = 'Get-AzSnapshot'; Module = 'Az.Compute' }
        @{ Stub = 'New-AzSnapshotConfig'; Module = 'Az.Compute' }
        @{ Stub = 'New-AzSnapshot'; Module = 'Az.Compute' }
    )
}

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\AzStubs.ps1')
}

Describe 'Az stubs' {
    It '<Stub> only uses parameters that exist on the real cmdlet' -ForEach $stubCases {
        if (-not (Get-Module -ListAvailable -Name $Module)) { Set-ItResult -Skipped -Because "$Module is not installed" }
        $real = Get-Command -Name $Stub -Module $Module -CommandType Cmdlet -ErrorAction Stop
        $stubCommand = Get-Command -Name $Stub -CommandType Function
        $common = [System.Management.Automation.PSCmdlet]::CommonParameters + [System.Management.Automation.PSCmdlet]::OptionalCommonParameters
        $unknown = @($stubCommand.Parameters.Keys | Where-Object { $_ -notin $common -and -not $real.Parameters.ContainsKey($_) })
        $unknown | Should -BeNullOrEmpty
    }

    It '<Stub> supports -WhatIf exactly when the real cmdlet does' -ForEach $stubCases {
        if (-not (Get-Module -ListAvailable -Name $Module)) { Set-ItResult -Skipped -Because "$Module is not installed" }
        $real = Get-Command -Name $Stub -Module $Module -CommandType Cmdlet -ErrorAction Stop
        $stubCommand = Get-Command -Name $Stub -CommandType Function
        $stubCommand.Parameters.ContainsKey('WhatIf') | Should -Be $real.Parameters.ContainsKey('WhatIf')
    }

    It 'New-AzSnapshotConfig -Tag has the type of the real cmdlet' {
        if (-not (Get-Module -ListAvailable -Name Az.Compute)) { Set-ItResult -Skipped -Because 'Az.Compute is not installed' }
        $real = Get-Command -Name New-AzSnapshotConfig -Module Az.Compute -CommandType Cmdlet
        $real.Parameters['Tag'].ParameterType | Should -Be ([System.Collections.Hashtable])
        $real.Parameters['Incremental'].ParameterType | Should -Be ([switch])
    }

    It 'New-AzSnapshotConfig rejects a tag value wrapped in a PSObject' {
        { New-AzSnapshotConfig -Location 'canadacentral' -CreateOption 'Copy' -Tag @{ CreatedOn = (Get-Date -Format 'yyyy') } } |
            Should -Throw -ExpectedMessage '*PSObject*'
    }

    It 'New-AzSnapshotConfig rejects an ordered dictionary' {
        { New-AzSnapshotConfig -Location 'canadacentral' -CreateOption 'Copy' -Tag ([ordered]@{ CreatedOn = '2026' }) } |
            Should -Throw -ExpectedMessage '*Hashtable*'
    }

    It 'New-AzSnapshotConfig accepts a plain hashtable of strings and returns what it received' {
        $config = New-AzSnapshotConfig -Location 'canadacentral' -CreateOption 'Copy' -SourceUri '/disks/d1' -Incremental -Tag @{ CreatedOn = '2026-03-05' }
        $config.Location | Should -BeExactly 'canadacentral'
        $config.SourceUri | Should -BeExactly '/disks/d1'
        $config.Incremental | Should -BeTrue
        $config.Tag.CreatedOn | Should -BeExactly '2026-03-05'
    }

    It 'New-AzSnapshot -AsJob returns a completed fake job' {
        $job = New-AzSnapshot -ResourceGroupName 'rg-demo' -SnapshotName 'snap1' -Snapshot ([pscustomobject]@{}) -AsJob
        $job.State | Should -BeExactly 'Completed'
        $job.Name | Should -BeExactly 'snap1'
    }

    It 'a stub that the test did not mock fails loudly' {
        { Get-AzVM -ResourceGroupName 'rg-demo' -Name 'vm1' } | Should -Throw -ExpectedMessage '*not mocked*'
    }
}
