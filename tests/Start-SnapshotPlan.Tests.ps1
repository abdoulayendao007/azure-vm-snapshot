BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\AzStubs.ps1')
    Import-SnapshotModule
    Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }

    function New-TestItem {
        param([string]$Name, [string]$SnapshotName, [bool]$Skip = $false, [string]$ErrorText)
        [pscustomobject]@{
            Disk  = [pscustomobject]@{
                Role = 'Data'; Lun = 0; Name = $Name; ResourceGroup = 'rg-demo'; Location = 'canadacentral'
                Id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-demo/providers/Microsoft.Compute/disks/$Name"
                SizeGB = 32; Sku = 'Premium_LRS'; Skip = $Skip; SkipReason = $(if ($Skip) { 'DiskUnmanaged' } else { $null }); ForceIncremental = $false
            }
            Name  = $SnapshotName
            Error = $ErrorText
        }
    }

    function Invoke-TestStart {
        param([object[]]$Items, [scriptblock]$ShouldProcess, [hashtable]$Tags = @{ CreatedBy = 'user@example.invalid' })
        InModuleScope SnapshotVM -Parameters @{ Items = $Items; ShouldProcess = $ShouldProcess; Tags = $Tags } {
            param($Items, $ShouldProcess, $Tags)
            $config = Get-SnapshotConfig
            $plan = [pscustomobject]@{
                Vm = [pscustomobject]@{ Name = 'vm-app-prod-01'; SubscriptionName = 'sub-demo' }
                Items = $Items; Tags = $Tags; TargetGroup = 'rg-demo'
            }
            $parameters = @{ Plan = $plan; Config = $config }
            if ($ShouldProcess) { $parameters.ShouldProcess = $ShouldProcess }
            Start-SnapshotPlan @parameters
        }
    }
}

Describe 'Start-SnapshotPlan' {
    BeforeEach {
        Mock -CommandName Get-DocumentsFolder -ModuleName SnapshotVM -MockWith { $null }
        Mock -CommandName New-AzSnapshotConfig -ModuleName SnapshotVM -MockWith {
            if ($PSBoundParameters.ContainsKey('Tag')) { Assert-StrictTagTable -Tag $Tag }
            [pscustomobject]@{ Kind = 'SnapshotConfig' }
        }
        Mock -CommandName New-AzSnapshot -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Id = 7; Name = $SnapshotName; State = 'Running' } }
    }

    It 'launches one job per planned disk' {
        $start = Invoke-TestStart -Items @((New-TestItem -Name 'data0' -SnapshotName 'Snapshot-data0'), (New-TestItem -Name 'data1' -SnapshotName 'Snapshot-data1'))
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 2 -Exactly -ParameterFilter { $AsJob -and $ResourceGroupName -eq 'rg-demo' }
        $start.Launched.Count | Should -Be 2
        $start.Launched[0].SnapshotName | Should -BeExactly 'Snapshot-data0'
        $start.Results.Count | Should -Be 0
    }

    It 'reports a skipped disk and a naming error without launching them' {
        $start = Invoke-TestStart -Items @(
            (New-TestItem -Name 'old' -Skip $true), (New-TestItem -Name 'long' -ErrorText 'No room for the disk name'),
            (New-TestItem -Name 'data0' -SnapshotName 'Snapshot-data0')
        )
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 1 -Exactly
        $start.Results.Count | Should -Be 2
        $start.Results[0].Status | Should -BeExactly 'Skipped'
        $start.Results[1].Status | Should -BeExactly 'Failed'
        $start.Results[1].Message | Should -BeExactly 'No room for the disk name'
        $start.Results[1].ResourceGroup | Should -BeExactly 'rg-demo'
        $start.Results[1].SnapshotId | Should -BeExactly ''
    }

    It 'launches nothing when ShouldProcess says no' {
        $start = Invoke-TestStart -Items @(New-TestItem -Name 'data0' -SnapshotName 'Snapshot-data0') -ShouldProcess { param($Target, $Action) $false }
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 0
        $start.Launched.Count | Should -Be 0
    }

    It 'reports a disk refused by ShouldProcess as Skipped, and still creates the others' {
        $start = Invoke-TestStart -Items @((New-TestItem -Name 'data0' -SnapshotName 'Snapshot-data0'), (New-TestItem -Name 'data1' -SnapshotName 'Snapshot-data1')) -ShouldProcess { param($Target, $Action) $Target -notlike 'Snapshot-data0*' }
        $start.Launched.Count | Should -Be 1
        $start.Launched[0].SnapshotName | Should -BeExactly 'Snapshot-data1'
        $start.Results.Count | Should -Be 1
        $start.Results[0].Status | Should -BeExactly 'Skipped'
        $start.Results[0].DiskName | Should -BeExactly 'data0'
        $start.Results[0].Message | Should -BeExactly 'Refused at the confirmation: not created.'
    }

    It 'reports a launch failure as Failed' {
        Mock -CommandName New-AzSnapshot -ModuleName SnapshotVM -MockWith { throw 'Quota reached' }
        $start = Invoke-TestStart -Items @(New-TestItem -Name 'data0' -SnapshotName 'Snapshot-data0')
        $start.Results[0].Status | Should -BeExactly 'Failed'
        $start.Results[0].Message | Should -BeLike '*Quota reached*'
    }
}
