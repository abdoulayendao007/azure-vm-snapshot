BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    Import-SnapshotModule
    Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }
    $script:SavedConfigVariable = $env:SNAPSHOTVM_CONFIG

    function Resolve-Path-InModule {
        param([string]$ConfigPath)
        InModuleScope SnapshotVM -Parameters @{ ConfigPath = $ConfigPath } {
            param($ConfigPath)
            if ($ConfigPath) { Resolve-SnapshotConfigPath -ConfigPath $ConfigPath } else { Resolve-SnapshotConfigPath }
        }
    }
}

AfterAll {
    $env:SNAPSHOTVM_CONFIG = $script:SavedConfigVariable
}

Describe 'Resolve-SnapshotConfigPath' {
    BeforeEach {
        $env:SNAPSHOTVM_CONFIG = $null
        $documents = Join-Path -Path $TestDrive -ChildPath ('docs-{0}' -f [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $documents | Out-Null
        Mock -CommandName Get-DocumentsFolder -ModuleName SnapshotVM -MockWith ([scriptblock]::Create("'$documents'"))
        $documentsConfig = Join-Path -Path $documents -ChildPath 'SnapshotVM\settings.psd1'
        $teamConfig = Join-Path -Path $TestDrive -ChildPath 'team.psd1'
        $explicitConfig = Join-Path -Path $TestDrive -ChildPath 'explicit.psd1'
        New-Utf8BomFile -Path $teamConfig -Content '@{ Snapshot = @{ RetentionDays = 14 } }'
        New-Utf8BomFile -Path $explicitConfig -Content '@{ Snapshot = @{ RetentionDays = 3 } }'
    }

    It '-ConfigPath comes before everything else' {
        $env:SNAPSHOTVM_CONFIG = $teamConfig
        New-Utf8BomFile -Path $documentsConfig -Content '@{}'
        Resolve-Path-InModule -ConfigPath $explicitConfig | Should -BeExactly $explicitConfig
    }

    It 'uses SNAPSHOTVM_CONFIG when -ConfigPath is not given' {
        $env:SNAPSHOTVM_CONFIG = $teamConfig
        New-Utf8BomFile -Path $documentsConfig -Content '@{}'
        Resolve-Path-InModule | Should -BeExactly $teamConfig
    }

    It 'throws when SNAPSHOTVM_CONFIG names a missing file' {
        $env:SNAPSHOTVM_CONFIG = Join-Path -Path $TestDrive -ChildPath 'missing.psd1'
        New-Utf8BomFile -Path $documentsConfig -Content '@{}'
        { Resolve-Path-InModule } | Should -Throw -ExpectedMessage '*SNAPSHOTVM_CONFIG*'
    }

    It 'ignores a blank SNAPSHOTVM_CONFIG' {
        $env:SNAPSHOTVM_CONFIG = '   '
        New-Utf8BomFile -Path $documentsConfig -Content '@{}'
        Resolve-Path-InModule | Should -BeExactly $documentsConfig
    }

    It 'uses Documents\SnapshotVM\settings.psd1 when present' {
        New-Utf8BomFile -Path $documentsConfig -Content '@{}'
        Resolve-Path-InModule | Should -BeExactly $documentsConfig
    }

    It 'returns nothing when no file is found' {
        Resolve-Path-InModule | Should -BeNullOrEmpty
    }

    It 'returns nothing when there is no Documents folder' {
        Mock -CommandName Get-DocumentsFolder -ModuleName SnapshotVM -MockWith { $null }
        Resolve-Path-InModule | Should -BeNullOrEmpty
    }

    It 'Get-SnapshotConfig reads the Documents file by default' {
        New-Utf8BomFile -Path $documentsConfig -Content '@{ Snapshot = @{ RetentionDays = 7 } }'
        (InModuleScope SnapshotVM { Get-SnapshotConfig }).Snapshot.RetentionDays | Should -Be 7
    }

    It 'Get-SnapshotConfig reads SNAPSHOTVM_CONFIG by default' {
        $env:SNAPSHOTVM_CONFIG = $teamConfig
        (InModuleScope SnapshotVM { Get-SnapshotConfig }).Snapshot.RetentionDays | Should -Be 14
    }

    It 'Get-SnapshotConfig uses the defaults when no file is found' {
        (InModuleScope SnapshotVM { Get-SnapshotConfig }).Snapshot.RetentionDays | Should -Be 30
    }
}

Describe 'Get-DocumentsFolder' {
    It 'returns the Documents folder of the current user' {
        $expected = [Environment]::GetFolderPath('MyDocuments')
        if (-not $expected) { Set-ItResult -Skipped -Because 'this system has no Documents folder' }
        InModuleScope SnapshotVM { Get-DocumentsFolder } | Should -BeExactly $expected
    }
}
