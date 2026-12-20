BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\AzStubs.ps1')
    Import-SnapshotModule
    Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }
    $script:SavedConfigVariable = $env:SNAPSHOTVM_CONFIG
    $env:SNAPSHOTVM_CONFIG = $null

    $script:Date = New-Object -TypeName DateTime -ArgumentList 2026, 3, 5, 14, 7, 9

    function New-TestVm {
        [pscustomobject]@{
            Name = 'vm-app-prod-01'; ResourceGroup = 'rg-demo'; SubscriptionId = '00000000-0000-0000-0000-000000000001'
            SubscriptionName = 'sub-demo'; Location = 'canadacentral'; Tags = @{ Project = 'Demo'; Owner = 'Team-A' }
        }
    }

    function New-TestDisk {
        param([string]$Name, [string]$Role = 'Data', $Lun = 0, [bool]$Skip = $false, [bool]$Force = $false)
        [pscustomobject]@{
            Role = $Role; Lun = $Lun; Name = $Name; ResourceGroup = 'rg-demo'; Location = 'canadacentral'
            Id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-demo/providers/Microsoft.Compute/disks/$Name"
            SizeGB = 32; Sku = 'Premium_LRS'; Skip = $Skip; SkipReason = $(if ($Skip) { 'DiskUnmanaged' } else { $null }); ForceIncremental = $Force
        }
    }

    function Invoke-TestPlan {
        param([object[]]$Disks, [hashtable]$PromptValues = @{}, [string[]]$RemoveTag = @(), [scriptblock]$Configure, [string]$Culture)
        InModuleScope SnapshotVM -Parameters @{ Disks = $Disks; PromptValues = $PromptValues; RemoveTag = $RemoveTag; Configure = $Configure; Date = $script:Date; Vm = (New-TestVm); Culture = $Culture } {
            param($Disks, $PromptValues, $RemoveTag, $Configure, $Date, $Vm, $Culture)
            $script:TestDisks = $Disks
            Mock -CommandName Get-VmDiskList -MockWith { $script:TestDisks }
            $config = Get-SnapshotConfig
            if ($Configure) { & $Configure $config }
            $session = [pscustomobject]@{ AccountId = 'user@example.invalid' }
            $saved = [Threading.Thread]::CurrentThread.CurrentCulture
            try {
                if ($Culture) { [Threading.Thread]::CurrentThread.CurrentCulture = [cultureinfo]$Culture }
                New-SnapshotPlan -Vm $Vm -Config $config -Session $session -Date $Date -PromptValues $PromptValues -RemoveTag $RemoveTag
            }
            finally { [Threading.Thread]::CurrentThread.CurrentCulture = $saved }
        }
    }
}

AfterAll {
    $env:SNAPSHOTVM_CONFIG = $script:SavedConfigVariable
}

Describe 'New-SnapshotPlan' {
    BeforeEach {
        Mock -CommandName Get-DocumentsFolder -ModuleName SnapshotVM -MockWith { $null }
        Mock -CommandName Get-AzSnapshot -ModuleName SnapshotVM -MockWith { $null }
        Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { throw 'Read-Host must not be called' }
        Mock -CommandName Write-Host -ModuleName SnapshotVM -MockWith { }
        Mock -CommandName Set-AzContext -ModuleName SnapshotVM -MockWith { }
        InModuleScope SnapshotVM { Clear-SnapshotPromptCache }
    }

    It 'plans one snapshot per eligible disk and keeps the skipped disk without a name' {
        $plan = Invoke-TestPlan -Disks @(
            (New-TestDisk -Name 'os' -Role 'OS' -Lun '-'), (New-TestDisk -Name 'data0'), (New-TestDisk -Name 'data1' -Lun 1),
            (New-TestDisk -Name 'old' -Lun 2 -Skip $true)
        )
        $plan.ToCreate | Should -Be 3
        $plan.Items.Count | Should -Be 4
        @($plan.Items | Where-Object { -not $_.Name }).Disk.Name | Should -BeExactly 'old'
        @($plan.Items | Where-Object { $_.Name }).Name | Should -Be @('Snapshot-os-2026-03-05', 'Snapshot-data0-2026-03-05', 'Snapshot-data1-2026-03-05')
        $plan.TargetGroup | Should -BeExactly 'rg-demo'
        $plan.Type | Should -BeExactly 'TypeFull'
        Should -Invoke Read-Host -ModuleName SnapshotVM -Times 0
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 0
        Should -Invoke Set-AzContext -ModuleName SnapshotVM -Times 0
    }

    It 'lists the snapshots of the group once for every disk, and adds the time to a name taken today' {
        Mock -CommandName Get-AzSnapshot -ModuleName SnapshotVM -MockWith {
            [pscustomobject]@{ Name = 'Snapshot-os-2026-03-05' }
            [pscustomobject]@{ Name = 'Snapshot-data0-2026-03-05' }
        }
        $plan = Invoke-TestPlan -Disks @((New-TestDisk -Name 'os' -Role 'OS' -Lun '-'), (New-TestDisk -Name 'data0'), (New-TestDisk -Name 'data1' -Lun 1))
        @($plan.Items | ForEach-Object { $_.Name }) | Should -Be @('Snapshot-os-2026-03-05-1407', 'Snapshot-data0-2026-03-05-1407', 'Snapshot-data1-2026-03-05')
        Should -Invoke Get-AzSnapshot -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $ResourceGroupName -eq 'rg-demo' -and -not $SnapshotName }
    }

    It 'treats a group that does not exist yet as a group without snapshots' {
        Mock -CommandName Get-AzSnapshot -ModuleName SnapshotVM -MockWith { throw "ResourceGroupNotFound: Resource group 'rg-demo' could not be found." }
        $plan = Invoke-TestPlan -Disks @((New-TestDisk -Name 'os' -Role 'OS' -Lun '-'))
        $plan.Items[0].Name | Should -BeExactly 'Snapshot-os-2026-03-05'
        $plan.Items[0].Error | Should -BeNullOrEmpty
    }

    It 'gives two different names to two disks of the same name' {
        $plan = Invoke-TestPlan -Disks @((New-TestDisk -Name 'data'), (New-TestDisk -Name 'data' -Lun 1))
        $names = @($plan.Items.Name)
        $names[0] | Should -Not -Be $names[1]
    }

    It 'removes a copied VM tag asked by -RemoveTag' {
        $plan = Invoke-TestPlan -Disks @(New-TestDisk -Name 'data0') -RemoveTag 'project'
        $plan.Tags.ContainsKey('Project') | Should -BeFalse
        $plan.Tags.ContainsKey('Owner') | Should -BeTrue
        $plan.FromVm | Should -Be @('Owner')
        $plan.Sources.ContainsKey('Project') | Should -BeFalse
    }

    It 'gives the expiry date in the date format whatever the culture' {
        $plan = Invoke-TestPlan -Disks @(New-TestDisk -Name 'data0') -Culture 'ar-SA'
        $plan.Expiry | Should -BeExactly '2026-04-04'
        $plan.Tags['CreatedOn'] | Should -BeExactly '2026-03-05'
    }

    It 'says the type is mixed when a disk forces an incremental snapshot' {
        $plan = Invoke-TestPlan -Disks @((New-TestDisk -Name 'data0'), (New-TestDisk -Name 'ultra' -Lun 1 -Force $true))
        $plan.Type | Should -BeExactly 'TypeMixed'
    }

    It 'lists a required prompt value that is missing, without asking' {
        $configure = { param($c) $c.Tags.Rules = @($c.Tags.Rules) + @(@{ Name = 'Ticket'; Source = 'Prompt' }) }
        $plan = Invoke-TestPlan -Disks @(New-TestDisk -Name 'data0') -Configure $configure
        $plan.Missing | Should -Be @('Ticket')
        $withValue = Invoke-TestPlan -Disks @(New-TestDisk -Name 'data0') -Configure $configure -PromptValues @{ Ticket = 'CHG-1' }
        $withValue.Missing.Count | Should -Be 0
        $withValue.Tags['Ticket'] | Should -BeExactly 'CHG-1'
    }

    It 'keeps every tag value a real string in a plain hashtable' {
        $plan = Invoke-TestPlan -Disks @(New-TestDisk -Name 'data0')
        { Assert-StrictTagTable -Tag $plan.Tags } | Should -Not -Throw
    }
}
