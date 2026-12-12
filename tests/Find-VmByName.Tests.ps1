BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\AzStubs.ps1')
    Import-SnapshotModule
    Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }

    function New-TestSession {
        param([int]$Count = 2)
        $subscriptions = @{}
        for ($i = 1; $i -le $Count; $i++) { $subscriptions[('00000000-0000-0000-0000-{0:D12}' -f $i)] = "sub-$i" }
        [pscustomobject]@{ AccountId = 'user@example.invalid'; TenantId = '00000000-0000-0000-0000-000000000009'; Context = $null; Subscriptions = $subscriptions }
    }

    function Find-TestVm {
        param([string]$Pattern, [string]$Mode = 'Contains', $Session = (New-TestSession))
        InModuleScope SnapshotVM -Parameters @{ Pattern = $Pattern; Mode = $Mode; Session = $Session } {
            param($Pattern, $Mode, $Session)
            @(Find-VmByName -Pattern $Pattern -Session $Session -Mode $Mode)
        }
    }
}

Describe 'Find-VmByName' {
    BeforeAll {
        # A Resource Graph row, as Search-AzGraph returns it
        function New-GraphRow {
            param([string]$Name, [string]$SubscriptionId = '00000000-0000-0000-0000-000000000001')
            [pscustomobject]@{
                name           = $Name
                id             = "/subscriptions/$SubscriptionId/resourceGroups/rg-demo/providers/Microsoft.Compute/virtualMachines/$Name"
                resourceGroup  = 'rg-demo'
                subscriptionId = $SubscriptionId
                location       = 'canadacentral'
                tags           = [pscustomobject]@{ Project = 'Demo' }
                vmSize         = 'Standard_B2s'
                osType         = 'Linux'
                diskCount      = 3
                powerState     = 'PowerState/running'
            }
        }
    }

    BeforeEach {
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -MockWith {
            [pscustomobject]@{ Data = @(New-GraphRow -Name 'vm-app-prod-01'); SkipToken = $null }
        }
    }

    It 'searches with contains by default' {
        $null = Find-TestVm -Pattern 'app'
        Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 1 -ParameterFilter { $Query -match "name contains 'app'" -and $Query -match "type =~ 'microsoft.compute/virtualmachines'" }
    }

    It 'searches with <Operator> for mode <Mode>' -ForEach @(
        @{ Mode = 'StartsWith'; Operator = 'startswith' }
        @{ Mode = 'EndsWith'; Operator = 'endswith' }
    ) {
        $null = Find-TestVm -Pattern 'app' -Mode $Mode
        $expected = "name $Operator 'app'"
        Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 1 -ParameterFilter { $Query -match [regex]::Escape($expected) }
    }

    It 'rejects the pattern <Pattern>' -ForEach @(
        @{ Pattern = "app'x" }
        @{ Pattern = 'a' }
        @{ Pattern = 'app x' }
    ) {
        { Find-TestVm -Pattern $Pattern } | Should -Throw -ExpectedMessage '*2 characters*'
        Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 0
    }

    It 'builds VM records with the subscription name, the tags as a hashtable and the power state' {
        $vm = (Find-TestVm -Pattern 'app')[0]
        $vm.Name | Should -BeExactly 'vm-app-prod-01'
        $vm.ResourceGroup | Should -BeExactly 'rg-demo'
        $vm.SubscriptionId | Should -BeExactly '00000000-0000-0000-0000-000000000001'
        $vm.SubscriptionName | Should -BeExactly 'sub-1'
        $vm.Location | Should -BeExactly 'canadacentral'
        $vm.Tags | Should -BeOfType [hashtable]
        $vm.Tags.Project | Should -BeExactly 'Demo'
        $vm.VmSize | Should -BeExactly 'Standard_B2s'
        $vm.OsType | Should -BeExactly 'Linux'
        $vm.DiskCount | Should -Be 3
        $vm.PowerState | Should -BeExactly 'running'
    }

    It 'counts the OS disk and the data disks in the same query' {
        $null = Find-TestVm -Pattern 'app'
        Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 1 -ParameterFilter { $Query -match [regex]::Escape('diskCount = 1 + coalesce(array_length(properties.storageProfile.dataDisks), 0)') }
    }

    It 'searches only in the given subscriptions of the session' {
        $null = InModuleScope SnapshotVM -Parameters @{ Session = (New-TestSession -Count 3) } {
            param($Session)
            Find-VmByName -Pattern 'app' -Session $Session -SubscriptionId @('00000000-0000-0000-0000-000000000002', '99999999-0000-0000-0000-000000000000')
        }
        Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { @($Subscription).Count -eq 1 -and $Subscription[0] -eq '00000000-0000-0000-0000-000000000002' }
    }

    It 'reads responses that have no Data property' {
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -MockWith { New-GraphRow -Name 'vm-b'; New-GraphRow -Name 'vm-a' }
        @((Find-TestVm -Pattern 'vm') | ForEach-Object { $_.Name }) | Should -Be @('vm-a', 'vm-b')
    }

    It 'follows SkipToken until the last page' {
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -ParameterFilter { -not $SkipToken } -MockWith { [pscustomobject]@{ Data = @(New-GraphRow -Name 'vm-1'); SkipToken = 't1' } }
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -ParameterFilter { $SkipToken -eq 't1' } -MockWith { [pscustomobject]@{ Data = @(New-GraphRow -Name 'vm-2'); SkipToken = 't2' } }
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -ParameterFilter { $SkipToken -eq 't2' } -MockWith { [pscustomobject]@{ Data = @(New-GraphRow -Name 'vm-3'); SkipToken = $null } }
        @(Find-TestVm -Pattern 'vm').Count | Should -Be 3
        Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 3 -Exactly
    }

    It 'splits more than 1000 subscriptions into batches of 1000' {
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Data = @(); SkipToken = $null } }
        $null = Find-TestVm -Pattern 'vm' -Session (New-TestSession -Count 1500)
        Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Subscription.Count -eq 1000 }
        Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Subscription.Count -eq 500 }
    }

    It 'returns an empty list when nothing matches' {
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Data = @(); SkipToken = $null } }
        @(Find-TestVm -Pattern 'none').Count | Should -Be 0
    }

    It 'sorts the VMs by name across pages' {
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -ParameterFilter { -not $SkipToken } -MockWith { [pscustomobject]@{ Data = @(New-GraphRow -Name 'vm-c'); SkipToken = 't1' } }
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -ParameterFilter { $SkipToken -eq 't1' } -MockWith { [pscustomobject]@{ Data = @(New-GraphRow -Name 'vm-a'); SkipToken = $null } }
        @((Find-TestVm -Pattern 'vm') | ForEach-Object { $_.Name }) | Should -Be @('vm-a', 'vm-c')
    }
}
