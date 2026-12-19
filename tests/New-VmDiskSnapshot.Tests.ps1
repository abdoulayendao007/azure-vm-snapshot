BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\AzStubs.ps1')
    Import-SnapshotModule
    Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }

    function New-TestDisk {
        param([bool]$ForceIncremental = $false)
        [pscustomobject]@{
            Role = 'Data'; Lun = 0; Name = 'vm-app-prod-01-data0'; ResourceGroup = 'rg-demo'; Location = 'canadacentral'
            Id = '/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-demo/providers/Microsoft.Compute/disks/vm-app-prod-01-data0'
            SizeGB = 128; Sku = 'Premium_LRS'; Skip = $false; SkipReason = $null; ForceIncremental = $ForceIncremental
        }
    }

    function Invoke-TestNewSnapshot {
        param($Disk = (New-TestDisk), $Tags = @{ CreatedBy = 'Alex' }, [bool]$Incremental = $false)
        InModuleScope SnapshotVM -Parameters @{ Disk = $Disk; Tags = $Tags; Incremental = $Incremental } {
            param($Disk, $Tags, $Incremental)
            $config = Get-SnapshotConfig
            $config.Snapshot.Incremental = $Incremental
            New-VmDiskSnapshot -Disk $Disk -Name 'Snapshot-vm-app-prod-01-data0-2026-03-05' -Tags $Tags -ResourceGroupName 'rg-target' -Config $config
        }
    }
}

Describe 'New-VmDiskSnapshot' {
    BeforeEach {
        Mock -CommandName Get-DocumentsFolder -ModuleName SnapshotVM -MockWith { $null }
        Mock -CommandName New-AzSnapshotConfig -ModuleName SnapshotVM -MockWith {
            # As strict as the real cmdlet: a [hashtable] of real strings only
            if ($PSBoundParameters.ContainsKey('Tag')) { Assert-StrictTagTable -Tag $Tag }
            [pscustomobject]@{ Kind = 'SnapshotConfig' }
        }
        Mock -CommandName New-AzSnapshot -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Id = 7; Name = $SnapshotName; State = 'Running' } }
    }

    It 'copies the disk with its location and the secure network settings' {
        $null = Invoke-TestNewSnapshot
        Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter {
            $SourceUri -like '*/disks/vm-app-prod-01-data0' -and $Location -eq 'canadacentral' -and $CreateOption -eq 'Copy' -and
            $SkuName -eq 'Standard_LRS' -and $NetworkAccessPolicy -eq 'DenyAll' -and $PublicNetworkAccess -eq 'Disabled'
        }
    }

    It 'creates a full snapshot by default' {
        $null = Invoke-TestNewSnapshot
        Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { -not $Incremental }
    }

    It 'creates an incremental snapshot when the config asks for it' {
        $null = Invoke-TestNewSnapshot -Incremental $true
        Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Incremental }
    }

    It 'creates an incremental snapshot when forced by the disk' {
        $null = Invoke-TestNewSnapshot -Disk (New-TestDisk -ForceIncremental $true)
        Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Incremental }
    }

    It 'passes a strict tag table even from wrapped values and an ordered table' {
        $tags = [ordered]@{ CreatedOn = (Get-Date -Format 'yyyy-MM-dd'); CreatedBy = 'Alex' }
        $null = Invoke-TestNewSnapshot -Tags $tags
        Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Tag -is [hashtable] -and $Tag.CreatedBy -eq 'Alex' }
    }

    It 'starts the snapshot as a job in the target resource group and returns the job' {
        $job = Invoke-TestNewSnapshot
        $job.Id | Should -Be 7
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter {
            $AsJob -and $ResourceGroupName -eq 'rg-target' -and $SnapshotName -eq 'Snapshot-vm-app-prod-01-data0-2026-03-05' -and $Snapshot.Kind -eq 'SnapshotConfig'
        }
    }
}

Describe 'Receive-SnapshotJob' {
    BeforeAll {
        function New-Launched {
            param([string]$State = 'Completed', [int]$Id = 1, [string]$Reason)
            $info = [pscustomobject]@{ State = $State; Reason = $(if ($Reason) { [Exception]::new($Reason) }) }
            [pscustomobject]@{
                Job          = [pscustomobject]@{ Id = $Id; State = $State; JobStateInfo = $info }
                Disk         = [pscustomobject]@{ Role = 'Data'; Lun = 0; Name = "disk-$Id" }
                SnapshotName = "Snapshot-disk-$Id-2026-03-05"
            }
        }

        function Receive-TestJob {
            param([object[]]$Launched)
            InModuleScope SnapshotVM -Parameters @{ Launched = $Launched } {
                param($Launched)
                @(Receive-SnapshotJob -Launched $Launched -VmName 'vm-app-prod-01' -Subscription 'sub-demo' -ResourceGroupName 'rg-snap')
            }
        }
    }

    BeforeEach {
        # The fake jobs are not real Job objects: the Job type is removed from the mocked parameters
        Mock -CommandName Wait-Job -ModuleName SnapshotVM -RemoveParameterType Job -MockWith { $Job }
        Mock -CommandName Receive-Job -ModuleName SnapshotVM -RemoveParameterType Job -MockWith { [pscustomobject]@{ ProvisioningState = 'Succeeded' } }
        Mock -CommandName Remove-Job -ModuleName SnapshotVM -RemoveParameterType Job -MockWith { }
    }

    It 'reports OK for a completed job' {
        $result = (Receive-TestJob -Launched @(New-Launched))[0]
        $result.VmName | Should -BeExactly 'vm-app-prod-01'
        $result.Role | Should -BeExactly 'Data'
        $result.Lun | Should -Be 0
        $result.DiskName | Should -BeExactly 'disk-1'
        $result.SnapshotName | Should -BeExactly 'Snapshot-disk-1-2026-03-05'
        $result.Status | Should -BeExactly 'OK'
    }

    It 'reports Failed with the job error' {
        Mock -CommandName Receive-Job -ModuleName SnapshotVM -RemoveParameterType Job -MockWith { throw 'AuthorizationFailed on Microsoft.Compute/snapshots/write' }
        $result = (Receive-TestJob -Launched @(New-Launched -State 'Failed'))[0]
        $result.Status | Should -BeExactly 'Failed'
        $result.Message | Should -BeLike '*AuthorizationFailed*'
    }

    It 'reports Failed when the job state is not Completed' {
        $result = (Receive-TestJob -Launched @(New-Launched -State 'Stopped'))[0]
        $result.Status | Should -BeExactly 'Failed'
        $result.Message | Should -BeLike '*Stopped*'
    }

    It 'keeps going after a failed job and always removes the jobs' {
        Mock -CommandName Receive-Job -ModuleName SnapshotVM -RemoveParameterType Job -ParameterFilter { $Job.Id -eq 1 } -MockWith { throw 'Conflict' }
        $results = Receive-TestJob -Launched @((New-Launched -Id 1 -State 'Failed'), (New-Launched -Id 2))
        @($results | ForEach-Object { $_.Status }) | Should -Be @('Failed', 'OK')
        Should -Invoke Remove-Job -ModuleName SnapshotVM -Times 2 -Exactly
    }
    It 'reports the subscription, the snapshot group, the ID of the snapshot and when it was received' {
        Mock -CommandName Receive-Job -ModuleName SnapshotVM -RemoveParameterType Job -MockWith {
            [pscustomobject]@{ Id = '/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-snap/providers/Microsoft.Compute/snapshots/Snapshot-disk-1-2026-03-05'; ProvisioningState = 'Succeeded' }
        }
        Mock -CommandName Get-Date -ModuleName SnapshotVM -MockWith { [datetime]'2026-03-05T14:07:09' }
        $result = (Receive-TestJob -Launched @(New-Launched))[0]
        $result.Subscription | Should -BeExactly 'sub-demo'
        $result.ResourceGroup | Should -BeExactly 'rg-snap'
        $result.SnapshotId | Should -BeExactly '/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-snap/providers/Microsoft.Compute/snapshots/Snapshot-disk-1-2026-03-05'
        $result.Timestamp | Should -BeExactly '2026-03-05 14:07:09'
    }

    It 'writes the time with Gregorian digits, whatever the culture' {
        Mock -CommandName Get-Date -ModuleName SnapshotVM -MockWith { [datetime]'2026-03-05T14:07:09' }
        $saved = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = [cultureinfo]'ar-SA'
            $result = (Receive-TestJob -Launched @(New-Launched))[0]
        }
        finally { [Threading.Thread]::CurrentThread.CurrentCulture = $saved }
        $result.Timestamp | Should -BeExactly '2026-03-05 14:07:09'
    }

    It 'leaves the ID empty for a failed snapshot' {
        Mock -CommandName Receive-Job -ModuleName SnapshotVM -RemoveParameterType Job -MockWith { throw 'Conflict' }
        $result = (Receive-TestJob -Launched @(New-Launched -State 'Failed'))[0]
        $result.SnapshotId | Should -BeExactly ''
        $result.Timestamp | Should -Not -BeNullOrEmpty
    }
}

Describe 'Receive-SnapshotJob with real background jobs' {

    It 'reports OK for a job that succeeds and Failed with the message for a job that throws' {
        $ok = Start-Job -ScriptBlock { 'done' }
        $ko = Start-Job -ScriptBlock { throw 'Conflict: the snapshot already exists' }
        $launched = @(
            [pscustomobject]@{ Job = $ok; Disk = [pscustomobject]@{ Role = 'OS'; Lun = '-'; Name = 'disk-ok' }; SnapshotName = 'Snapshot-disk-ok' }
            [pscustomobject]@{ Job = $ko; Disk = [pscustomobject]@{ Role = 'Data'; Lun = 0; Name = 'disk-ko' }; SnapshotName = 'Snapshot-disk-ko' }
        )
        $results = InModuleScope SnapshotVM -Parameters @{ Launched = $launched } { param($Launched) @(Receive-SnapshotJob -Launched $Launched -VmName 'vm-app-prod-01') }
        $results[0].Status | Should -BeExactly 'OK'
        $results[1].Status | Should -BeExactly 'Failed'
        $results[1].Message | Should -BeLike '*Conflict*'
        Get-Job -Id $ok.Id, $ko.Id -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
}