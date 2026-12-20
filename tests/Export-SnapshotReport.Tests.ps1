BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    Import-SnapshotModule
    Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }

    function Export-TestReport {
        param([string]$Culture = 'en-US', [string]$Delimiter = 'auto', [string]$Path, [string]$ConfigPath, [string]$Message = '')
        $results = @(
            [pscustomobject]@{ VmName = 'vm-app-prod-01'; Role = 'OS'; Lun = '-'; DiskName = 'vm-app-prod-01-osdisk'; SnapshotName = 'Snapshot-vm-app-prod-01-osdisk-2026-03-05'; Status = 'OK'; Message = $Message; Subscription = 'sub-demo'; ResourceGroup = 'rg-demo'; Timestamp = '2026-03-05 14:07:30'; SnapshotId = '/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-demo/providers/Microsoft.Compute/snapshots/Snapshot-vm-app-prod-01-osdisk-2026-03-05' }
            [pscustomobject]@{ VmName = 'vm-app-prod-01'; Role = 'Data'; Lun = 0; DiskName = 'data-a'; SnapshotName = 'Snapshot-data-a-2026-03-05'; Status = 'Failed'; Message = 'Conflict'; Subscription = 'sub-demo'; ResourceGroup = 'rg-demo'; Timestamp = '2026-03-05 14:07:31'; SnapshotId = '' }
        )
        InModuleScope SnapshotVM -Parameters @{ Results = $results; Culture = $Culture; Delimiter = $Delimiter; Path = $Path; ConfigPath = $ConfigPath } {
            param($Results, $Culture, $Delimiter, $Path, $ConfigPath)
            $config = Get-SnapshotConfig
            $config.Report.Delimiter = $Delimiter
            if ($ConfigPath) { $config.Report.Path = $ConfigPath }
            $parameters = @{ Results = $Results; VmName = 'vm-app-prod-01'; Config = $config; Date = [datetime]'2026-03-05T14:07:09'; Culture = [cultureinfo]$Culture }
            if ($Path) { $parameters.Path = $Path }
            Export-SnapshotReport @parameters
        }
    }
}

Describe 'Export-SnapshotReport' {
    BeforeEach {
        $env:SNAPSHOTVM_TEST_SAVED = $env:SNAPSHOTVM_CONFIG
        $env:SNAPSHOTVM_CONFIG = $null
        $documents = Join-Path -Path $TestDrive -ChildPath ('docs-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $documents | Out-Null
        Mock -CommandName Get-DocumentsFolder -ModuleName SnapshotVM -MockWith { $documents }.GetNewClosure()
    }

    AfterEach {
        $env:SNAPSHOTVM_CONFIG = $env:SNAPSHOTVM_TEST_SAVED
        $env:SNAPSHOTVM_TEST_SAVED = $null
    }

    It 'writes to Documents\SnapshotVM\Reports with a dated file name' {
        $file = Export-TestReport
        $file | Should -BeExactly (Join-Path -Path $documents -ChildPath 'SnapshotVM\Reports\snapshots_vm-app-prod-01_2026-03-05_140709.csv')
        $file | Should -Exist
    }

    It 'uses ; with the fr-FR culture' {
        $file = Export-TestReport -Culture 'fr-FR'
        (Get-Content -Path $file -Encoding UTF8)[0] | Should -BeExactly '"Timestamp";"VmName";"Subscription";"ResourceGroup";"Role";"Lun";"DiskName";"SnapshotName";"Status";"Message";"SnapshotId"'
    }

    It 'uses , with the en-US culture' {
        $file = Export-TestReport -Culture 'en-US'
        (Get-Content -Path $file -Encoding UTF8)[0] | Should -BeExactly '"Timestamp","VmName","Subscription","ResourceGroup","Role","Lun","DiskName","SnapshotName","Status","Message","SnapshotId"'
    }

    It 'uses the configured delimiter over the culture' {
        $file = Export-TestReport -Culture 'en-US' -Delimiter ';'
        (Get-Content -Path $file -Encoding UTF8)[0] | Should -Match '^"Timestamp";'
    }

    It 'writes one line per result' {
        $rows = @(Import-Csv -Path (Export-TestReport))
        $rows.Count | Should -Be 2
        $rows[1].Status | Should -BeExactly 'Failed'
        $rows[1].Message | Should -BeExactly 'Conflict'
    }

    It 'writes to -Path over Config.Report.Path and creates the folder' {
        $target = Join-Path -Path $TestDrive -ChildPath 'param\reports'
        $file = Export-TestReport -Path $target -ConfigPath (Join-Path -Path $TestDrive -ChildPath 'config-folder')
        Split-Path -Path $file -Parent | Should -BeExactly $target
        $file | Should -Exist
    }

    It 'writes to Config.Report.Path when set' {
        $target = Join-Path -Path $TestDrive -ChildPath 'config-folder'
        Split-Path -Path (Export-TestReport -ConfigPath $target) -Parent | Should -BeExactly $target
    }

    It 'falls back to the temp folder when Documents is not available' {
        Mock -CommandName Get-DocumentsFolder -ModuleName SnapshotVM -MockWith { $null }
        $file = Export-TestReport
        Split-Path -Path $file -Parent | Should -BeExactly (Join-Path -Path ([IO.Path]::GetTempPath()) -ChildPath 'SnapshotVM\Reports')
        Remove-Item -Path $file -Force
    }

    It 'writes no warning' {
        $output = Export-TestReport 3>&1
        @($output | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }) | Should -BeNullOrEmpty
        (Get-Content -Path @($output)[-1] -Encoding UTF8)[0] | Should -Not -Match '^#TYPE'
    }

    It 'keeps accents and starts with a BOM, so that Excel reads them' {
        # French text with accents, written with character codes so that this file stays ASCII
        $accented = 'Acc' + [char]0xE8 + 's refus' + [char]0xE9
        $file = Export-TestReport -Message $accented
        $bytes = [IO.File]::ReadAllBytes($file)
        @($bytes[0..2]) | Should -Be @(0xEF, 0xBB, 0xBF)
        (Import-Csv -Path $file -Encoding UTF8)[0].Message | Should -BeExactly $accented
    }

    It 'writes the subscription, the snapshot group, the time and the ID of each snapshot' {
        $rows = @(Import-Csv -Path (Export-TestReport))
        $rows[0].Subscription | Should -BeExactly 'sub-demo'
        $rows[0].ResourceGroup | Should -BeExactly 'rg-demo'
        $rows[0].Timestamp | Should -BeExactly '2026-03-05 14:07:30'
        $rows[0].SnapshotId | Should -BeLike '/subscriptions/*/snapshots/Snapshot-vm-app-prod-01-osdisk-2026-03-05'
        $rows[1].SnapshotId | Should -BeExactly ''
    }
}
