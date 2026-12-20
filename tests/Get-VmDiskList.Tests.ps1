BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\AzStubs.ps1')
    Import-SnapshotModule
    Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }

    $script:Sub = '00000000-0000-0000-0000-000000000001'

    function New-DiskId {
        param([string]$Name, [string]$ResourceGroup = 'rg-demo')
        "/subscriptions/$script:Sub/resourceGroups/$ResourceGroup/providers/Microsoft.Compute/disks/$Name"
    }

    # Shape of the object returned by Get-AzVM: only the properties the module reads
    function New-FakeAzVm {
        param($OsDisk, [object[]]$DataDisks = @())
        [pscustomobject]@{ StorageProfile = [pscustomobject]@{ OsDisk = $OsDisk; DataDisks = $DataDisks } }
    }

    function New-ManagedOsDisk {
        param([string]$Name = 'vm-app-prod-01-osdisk', [string]$ResourceGroup = 'rg-demo')
        [pscustomobject]@{ Name = $Name; DiffDiskSettings = $null; ManagedDisk = [pscustomobject]@{ Id = (New-DiskId -Name $Name -ResourceGroup $ResourceGroup) } }
    }

    function New-ManagedDataDisk {
        param([int]$Lun, [string]$Name)
        [pscustomobject]@{ Lun = $Lun; Name = $Name; ManagedDisk = [pscustomobject]@{ Id = (New-DiskId -Name $Name) } }
    }

    function Get-TestDiskList {
        $vm = [pscustomobject]@{ Name = 'vm-app-prod-01'; ResourceGroup = 'rg-demo'; SubscriptionId = $script:Sub; Location = 'canadacentral' }
        InModuleScope SnapshotVM -Parameters @{ Vm = $vm } { param($Vm) @(Get-VmDiskList -Vm $Vm) }
    }
}

Describe 'Get-VmDiskList' {
    BeforeEach {
        Mock -CommandName Get-AzDisk -ModuleName SnapshotVM -MockWith {
            $sku = switch -Wildcard ($DiskName) { '*ultra*' { 'UltraSSD_LRS' } '*v2*' { 'PremiumV2_LRS' } default { 'Premium_LRS' } }
            [pscustomobject]@{
                Name       = $DiskName
                Id         = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/$ResourceGroupName/providers/Microsoft.Compute/disks/$DiskName"
                Location   = 'canadacentral'
                DiskSizeGB = 128
                Sku        = [pscustomobject]@{ Name = $sku }
            }
        }
    }

    It 'lists the OS disk first, then the data disks in LUN order' {
        Mock -CommandName Get-AzVM -ModuleName SnapshotVM -MockWith {
            New-FakeAzVm -OsDisk (New-ManagedOsDisk) -DataDisks @((New-ManagedDataDisk -Lun 1 -Name 'data-b'), (New-ManagedDataDisk -Lun 0 -Name 'data-a'))
        }
        $disks = Get-TestDiskList
        @($disks | ForEach-Object { $_.Name }) | Should -Be @('vm-app-prod-01-osdisk', 'data-a', 'data-b')
        $disks[0].Role | Should -BeExactly 'OS'
        $disks[0].Lun | Should -BeExactly '-'
        $disks[1].Role | Should -BeExactly 'Data'
        $disks[1].Lun | Should -Be 0
        $disks[1].Location | Should -BeExactly 'canadacentral'
        $disks[1].SizeGB | Should -Be 128
        $disks[1].Sku | Should -BeExactly 'Premium_LRS'
        $disks[1].Skip | Should -BeFalse
        $disks[1].ForceIncremental | Should -BeFalse
        Should -Invoke Get-AzVM -ModuleName SnapshotVM -Times 1 -ParameterFilter { $ResourceGroupName -eq 'rg-demo' -and $Name -eq 'vm-app-prod-01' }
    }

    It 'reads a disk from another resource group by its ID' {
        Mock -CommandName Get-AzVM -ModuleName SnapshotVM -MockWith { New-FakeAzVm -OsDisk (New-ManagedOsDisk -ResourceGroup 'rg-disks') }
        $disk = (Get-TestDiskList)[0]
        $disk.ResourceGroup | Should -BeExactly 'rg-disks'
        Should -Invoke Get-AzDisk -ModuleName SnapshotVM -Times 1 -ParameterFilter { $ResourceGroupName -eq 'rg-disks' -and $DiskName -eq 'vm-app-prod-01-osdisk' }
    }

    It 'skips an ephemeral OS disk' {
        Mock -CommandName Get-AzVM -ModuleName SnapshotVM -MockWith {
            $os = [pscustomobject]@{ Name = 'vm-os'; DiffDiskSettings = [pscustomobject]@{ Option = 'Local' }; ManagedDisk = $null }
            New-FakeAzVm -OsDisk $os -DataDisks @(New-ManagedDataDisk -Lun 0 -Name 'data-a')
        }
        $disks = Get-TestDiskList
        $disks[0].Skip | Should -BeTrue
        $disks[0].SkipReason | Should -BeExactly 'DiskEphemeral'
        $disks[0].Name | Should -BeExactly 'vm-os'
        $disks[1].Skip | Should -BeFalse
    }

    It 'skips an unmanaged disk without reading it' {
        Mock -CommandName Get-AzVM -ModuleName SnapshotVM -MockWith {
            $legacy = [pscustomobject]@{ Lun = 0; Name = 'legacy-vhd'; ManagedDisk = $null }
            New-FakeAzVm -OsDisk (New-ManagedOsDisk) -DataDisks @($legacy)
        }
        $disks = Get-TestDiskList
        $disks[1].Skip | Should -BeTrue
        $disks[1].SkipReason | Should -BeExactly 'DiskUnmanaged'
        $disks[1].Lun | Should -Be 0
        Should -Invoke Get-AzDisk -ModuleName SnapshotVM -Times 0 -ParameterFilter { $DiskName -eq 'legacy-vhd' }
    }

    It 'skips an unmanaged OS disk' {
        Mock -CommandName Get-AzVM -ModuleName SnapshotVM -MockWith {
            New-FakeAzVm -OsDisk ([pscustomobject]@{ Name = 'os-vhd'; DiffDiskSettings = $null; ManagedDisk = $null })
        }
        (Get-TestDiskList)[0].SkipReason | Should -BeExactly 'DiskUnmanaged'
    }

    It 'forces incremental for <Sku>' -ForEach @(
        @{ Sku = 'UltraSSD_LRS'; DiskName = 'data-ultra' }
        @{ Sku = 'PremiumV2_LRS'; DiskName = 'data-v2' }
    ) {
        Mock -CommandName Get-AzVM -ModuleName SnapshotVM -MockWith ([scriptblock]::Create("New-FakeAzVm -OsDisk (New-ManagedOsDisk) -DataDisks @(New-ManagedDataDisk -Lun 0 -Name '$DiskName')"))
        $disks = Get-TestDiskList
        $disks[1].Sku | Should -BeExactly $Sku
        $disks[1].ForceIncremental | Should -BeTrue
        $disks[0].ForceIncremental | Should -BeFalse
    }
}
