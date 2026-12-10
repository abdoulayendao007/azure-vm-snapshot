BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    Import-SnapshotModule
    Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }

    $script:Date = New-Object -TypeName DateTime -ArgumentList 2026, 3, 5, 14, 7, 9

    function Get-TestName {
        param(
            [string]$DiskName,
            [string]$VmName = 'vm-app-prod-01',
            [hashtable]$Snapshot = @{},
            [scriptblock]$Exists
        )
        InModuleScope SnapshotVM -Parameters @{ DiskName = $DiskName; VmName = $VmName; Snapshot = $Snapshot; Exists = $Exists; Date = $script:Date } {
            param($DiskName, $VmName, $Snapshot, $Exists, $Date)
            $config = @{ Snapshot = @{ NameFormat = 'Snapshot-{DiskName}-{Date}'; DateFormat = 'yyyy-MM-dd'; DuplicateTimeFormat = 'HHmm' } }
            foreach ($key in $Snapshot.Keys) { $config.Snapshot[$key] = $Snapshot[$key] }
            $parameters = @{ DiskName = $DiskName; VmName = $VmName; Config = $config; Date = $Date }
            if ($Exists) { $parameters.Exists = $Exists }
            Get-SnapshotName @parameters
        }
    }
}

Describe 'Get-SnapshotName' {
    It 'builds Snapshot-<disk>-<date>' {
        Get-TestName -DiskName 'vm-app-prod-01-osdisk' | Should -BeExactly 'Snapshot-vm-app-prod-01-osdisk-2026-03-05'
    }

    It 'returns a real string' {
        (Get-TestName -DiskName 'disk1').GetType().FullName | Should -Be 'System.String'
    }

    It 'truncates an automatic OS disk name to 80 characters' {
        $disk = 'vm-application-production-01_OsDisk_1_' + '0123456789abcdef0123456789abcdef'
        $name = Get-TestName -DiskName $disk
        $name.Length | Should -BeLessOrEqual 80
        $name | Should -BeLike 'Snapshot-vm-application-production-01_OsDisk_1_*'
        $name | Should -Match '-2026-03-05$'
    }

    It 'removes separators left at the end of a truncated disk name' {
        $disk = ('a' * 59) + '_' + ('b' * 10)
        $name = Get-TestName -DiskName $disk
        $name | Should -BeExactly ('Snapshot-' + ('a' * 59) + '-2026-03-05')
    }

    It 'adds the time when the name exists today' {
        $name = Get-TestName -DiskName 'disk1' -Exists { param($Name) $Name -eq 'Snapshot-disk1-2026-03-05' }
        $name | Should -BeExactly 'Snapshot-disk1-2026-03-05-1407'
    }

    It 'adds seconds when the time suffix is also taken' {
        $name = Get-TestName -DiskName 'disk1' -Exists { param($Name) $Name -in @('Snapshot-disk1-2026-03-05', 'Snapshot-disk1-2026-03-05-1407') }
        $name | Should -BeExactly 'Snapshot-disk1-2026-03-05-140709'
    }

    It 'throws when every candidate is taken' {
        { Get-TestName -DiskName 'disk1' -Exists { $true } } | Should -Throw -ExpectedMessage '*Snapshot-disk1-2026-03-05*'
    }

    It 'keeps the 80 character limit with the time suffix' {
        $disk = 'vm-application-production-01_OsDisk_1_' + '0123456789abcdef0123456789abcdef'
        $name = Get-TestName -DiskName $disk -Exists { param($Name) $Name -notmatch '-1407$' }
        $name.Length | Should -BeLessOrEqual 80
        $name | Should -Match '-2026-03-05-1407$'
    }

    It 'supports {VmName} and a custom DateFormat' {
        $name = Get-TestName -DiskName 'datadisk-01' -Snapshot @{ NameFormat = '{VmName}-{DiskName}-{Date}'; DateFormat = 'yyyyMMdd' }
        $name | Should -BeExactly 'vm-app-prod-01-datadisk-01-20260305'
    }

    It 'throws a clear error when no room is left for the disk name' {
        $longVm = 'vm-' + ('x' * 72)
        { Get-TestName -DiskName 'disk1' -VmName $longVm -Snapshot @{ NameFormat = '{VmName}-{DiskName}-{Date}' } } |
            Should -Throw -ExpectedMessage '*NameFormat*'
    }

    It 'formats the date with the invariant culture' {
        $name = InModuleScope SnapshotVM -Parameters @{ Date = $script:Date } {
            param($Date)
            $saved = [Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [Threading.Thread]::CurrentThread.CurrentCulture = [cultureinfo]'ar-SA'
                $config = @{ Snapshot = @{ NameFormat = 'Snapshot-{DiskName}-{Date}'; DateFormat = 'yyyy-MM-dd'; DuplicateTimeFormat = 'HHmm' } }
                Get-SnapshotName -DiskName 'disk1' -VmName 'vm1' -Config $config -Date $Date
            }
            finally { [Threading.Thread]::CurrentThread.CurrentCulture = $saved }
        }
        $name | Should -BeExactly 'Snapshot-disk1-2026-03-05'
    }
}
