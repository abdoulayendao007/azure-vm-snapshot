BeforeDiscovery {
    $manyRules = (1..51 | ForEach-Object { "@{ Name = 'Tag$_'; Source = 'Fixed'; Value = 'x' }" }) -join "`r`n"
    $invalidCases = @(
        @{ Case = 'unknown search mode';          Expect = 'Search.Mode';            Content = "@{ Search = @{ Mode = 'Like' } }" }
        @{ Case = 'retention of zero days';       Expect = 'RetentionDays';          Content = '@{ Snapshot = @{ RetentionDays = 0 } }' }
        @{ Case = 'retention as text';            Expect = 'Snapshot.RetentionDays'; Content = "@{ Snapshot = @{ RetentionDays = '30' } }" }
        @{ Case = 'name format without disk';     Expect = '{DiskName}';             Content = "@{ Snapshot = @{ NameFormat = 'Snap-{Date}' } }" }
        @{ Case = 'name format with a space';     Expect = 'NameFormat';             Content = "@{ Snapshot = @{ NameFormat = 'Snap {DiskName}' } }" }
        @{ Case = 'date format with slashes';     Expect = 'DateFormat';             Content = "@{ Snapshot = @{ DateFormat = 'dd/MM/yyyy' } }" }
        @{ Case = 'unknown snapshot SKU';         Expect = 'Snapshot.SkuName';       Content = "@{ Snapshot = @{ SkuName = 'Premium_ZRS' } }" }
        @{ Case = 'unknown rule source';          Expect = 'Source';                 Content = "@{ Tags = @{ Rules = @( @{ Name = 'Owner'; Source = 'Vault' } ) } }" }
        @{ Case = 'unknown rule key';             Expect = 'Sources';                Content = "@{ Tags = @{ Rules = @( @{ Name = 'Owner'; Source = 'Prompt'; Sources = 'x' } ) } }" }
        @{ Case = 'IfMissing on a Fixed rule';    Expect = 'IfMissing';              Content = "@{ Tags = @{ Rules = @( @{ Name = 'Owner'; Source = 'Fixed'; Value = 'ops'; IfMissing = 'Skip' } ) } }" }
        @{ Case = 'Computed rule without Value';  Expect = "'Value'";                Content = "@{ Tags = @{ Rules = @( @{ Name = 'Day'; Source = 'Computed' } ) } }" }
        @{ Case = 'unknown computed value';       Expect = 'Tomorrow';               Content = "@{ Tags = @{ Rules = @( @{ Name = 'Day'; Source = 'Computed'; Value = 'Tomorrow' } ) } }" }
        @{ Case = 'duplicate tag names';          Expect = 'more than once';         Content = "@{ Tags = @{ Rules = @( @{ Name = 'CreatedBy'; Source = 'Prompt' }, @{ Name = 'createdby'; Source = 'Prompt' } ) } }" }
        @{ Case = 'tag name with a slash';        Expect = 'a/b';                    Content = "@{ Tags = @{ Rules = @( @{ Name = 'a/b'; Source = 'Prompt' } ) } }" }
        @{ Case = 'format without placeholder';   Expect = 'Format';                 Content = "@{ Tags = @{ Rules = @( @{ Name = 'Where'; Source = 'Computed'; Value = 'Location'; Format = 'Azure' } ) } }" }
        @{ Case = 'IfMissing Default, no Default'; Expect = 'IfMissing = Default';   Content = "@{ Tags = @{ Rules = @( @{ Name = 'Owner'; Source = 'Vm'; IfMissing = 'Default' } ) } }" }
        @{ Case = 'more than 50 rules';           Expect = '50';                     Content = "@{ Tags = @{ Rules = @(`r`n$manyRules`r`n) } }" }
        @{ Case = 'invalid environment regex';    Expect = 'Environment.Pattern';    Content = "@{ Environment = @{ Enabled = `$true; Pattern = '(' } }" }
        @{ Case = 'regex without capture group';  Expect = 'capture group';          Content = "@{ Environment = @{ Enabled = `$true; Pattern = '-prod' } }" }
        @{ Case = 'unknown UI language';          Expect = 'Ui.Language';            Content = "@{ Ui = @{ Language = 'de' } }" }
        @{ Case = 'unknown CSV delimiter';        Expect = 'Report.Delimiter';       Content = "@{ Report = @{ Delimiter = '|' } }" }
        @{ Case = 'name ending with a dash';      Expect = 'start with a letter or digit'; Content = "@{ Snapshot = @{ DateFormat = 'yyyy-MM-dd-' } }" }
        @{ Case = 'name starting with a dot';     Expect = 'start with a letter or digit'; Content = "@{ Snapshot = @{ NameFormat = '.{DiskName}' } }" }
        @{ Case = 'Map on a fixed tag';           Expect = "'Map' only applies";    Content = "@{ Tags = @{ Rules = @( @{ Name = 'Tool'; Source = 'Fixed'; Value = 'x'; Map = @{ a = 'b' } } ) } }" }
        @{ Case = 'Map that is not a table';      Expect = 'Region.Map';           Content = "@{ Tags = @{ Rules = @( @{ Name = 'Region'; Source = 'Computed'; Value = 'Location'; Map = 'x' } ) } }" }
        @{ Case = 'unknown environment color';    Expect = 'Environment.Colors';   Content = "@{ Environment = @{ Colors = @{ Production = 'Rouge' } } }" }
        @{ Case = 'environment tag as a number';  Expect = 'Environment.VmTag';      Content = '@{ Environment = @{ VmTag = 5 } }' }
        @{ Case = 'ExcludeVmTags as a number';    Expect = 'Tags.ExcludeVmTags';     Content = '@{ Tags = @{ ExcludeVmTags = 5 } }' }
        @{ Case = 'ExcludeVmTags with a blank';   Expect = 'Tags.ExcludeVmTags';     Content = "@{ Tags = @{ ExcludeVmTags = @('Auto*', ' ') } }" }
    )
}

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    Import-SnapshotModule
    Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }

    # Hermetic: never read a configuration from the real environment of the machine
    $script:SavedConfigVariable = $env:SNAPSHOTVM_CONFIG
    $env:SNAPSHOTVM_CONFIG = $null
    Mock -CommandName Get-DocumentsFolder -ModuleName SnapshotVM -MockWith { $null }

    function Get-TestConfig {
        param([string]$Content)
        $path = Join-Path -Path $TestDrive -ChildPath ('settings-{0}.psd1' -f [guid]::NewGuid())
        New-Utf8BomFile -Path $path -Content $Content
        InModuleScope SnapshotVM -Parameters @{ ConfigPath = $path } {
            param($ConfigPath)
            Get-SnapshotConfig -ConfigPath $ConfigPath
        }
    }
}

AfterAll {
    $env:SNAPSHOTVM_CONFIG = $script:SavedConfigVariable
}

Describe 'Get-SnapshotConfig' {
    It 'loads the defaults' {
        $config = InModuleScope SnapshotVM { Get-SnapshotConfig }
        $config.Search.Mode | Should -BeExactly 'Contains'
        $config.Snapshot.RetentionDays | Should -Be 30
        $config.Snapshot.Incremental | Should -BeFalse
        $config.Snapshot.NetworkAccessPolicy | Should -BeExactly 'DenyAll'
        $config.Snapshot.PublicNetworkAccess | Should -BeExactly 'Disabled'
        $config.Tags.CopyAllVmTags | Should -BeTrue
        @($config.Tags.ExcludeVmTags).Count | Should -Be 0
        @($config.Tags.Rules | ForEach-Object { $_.Name }) | Should -Be @('CreatedBy', 'CreatedOn', 'ExpiresOn')
        # CreatedBy comes from the connected account: nothing to type, no typing error
        $config.Tags.Rules[0].Source | Should -BeExactly 'Computed'
        $config.Tags.Rules[0].Value | Should -BeExactly 'Account'
        $config.Report.Delimiter | Should -BeExactly 'auto'
    }

    It 'merges a partial user file over the defaults' {
        $config = Get-TestConfig '@{ Snapshot = @{ RetentionDays = 7 } }'
        $config.Snapshot.RetentionDays | Should -Be 7
        $config.Snapshot.SkuName | Should -BeExactly 'Standard_LRS'
        $config.Tags.Rules.Count | Should -Be 3
    }

    It 'replaces Tags.Rules and Environment.Map as a whole' {
        $config = Get-TestConfig "@{ Tags = @{ Rules = @( @{ Name = 'Owner'; Source = 'Fixed'; Value = 'ops' } ) }; Environment = @{ Map = @{ test = 'Test' } } }"
        @($config.Tags.Rules).Count | Should -Be 1
        $config.Tags.Rules[0].Name | Should -BeExactly 'Owner'
        @($config.Environment.Map.Keys) | Should -Be @('test')
    }

    It 'returns an independent copy on each call' {
        InModuleScope SnapshotVM {
            $first = Get-SnapshotConfig
            $first.Snapshot.RetentionDays = 99
            $first.Tags.Rules[0].Name = 'Changed'
            $second = Get-SnapshotConfig
            $second.Snapshot.RetentionDays | Should -Be 30
            $second.Tags.Rules[0].Name | Should -BeExactly 'CreatedBy'
        }
    }

    It 'accepts ExcludeVmTags as one name or a list, and the computed value Account' {
        $single = Get-TestConfig "@{ Tags = @{ ExcludeVmTags = 'AutoShutdown' } }"
        @($single.Tags.ExcludeVmTags) | Should -Be @('AutoShutdown')
        $list = Get-TestConfig "@{ Tags = @{ ExcludeVmTags = @('Auto*', 'Schedule'); Rules = @( @{ Name = 'Owner'; Source = 'Computed'; Value = 'Account' } ) } }"
        @($list.Tags.ExcludeVmTags) | Should -Be @('Auto*', 'Schedule')
    }

    It 'rejects an unknown key' {
        { Get-TestConfig '@{ Snapshot = @{ RetentionDay = 7 } }' } | Should -Throw -ExpectedMessage '*Snapshot.RetentionDay*'
    }

    It 'rejects a missing file' {
        { InModuleScope SnapshotVM { Get-SnapshotConfig -ConfigPath 'C:\does\not\exist.psd1' } } | Should -Throw -ExpectedMessage '*not found*'
    }

    It 'rejects a file that is not valid PowerShell data' {
        { Get-TestConfig '@{ Snapshot = ' } | Should -Throw -ExpectedMessage '*cannot be read*'
    }

    It 'rejects <Case>' -ForEach $invalidCases {
        { Get-TestConfig $Content } | Should -Throw -ExpectedMessage "*$Expect*"
    }

    It 'reports all errors at once' {
        $message = $null
        try { Get-TestConfig "@{ Search = @{ Mode = 'Like' }; Snapshot = @{ RetentionDays = 0 } }" } catch { $message = $_.Exception.Message }
        @($message -split "`r?`n" | Where-Object { $_ -match '^\s+- ' }).Count | Should -Be 2
    }

    It 'writes errors in French when Ui.Language is fr' {
        { Get-TestConfig "@{ Ui = @{ Language = 'fr' }; Search = @{ Mode = 'Like' } }" } | Should -Throw -ExpectedMessage '*Configuration invalide*'
    }

    It 'keeps accented values from a UTF-8 BOM file' {
        # French text with accents, written with character codes so that this file stays ASCII
        $accented = [string][char]0xC9 + 'quipe r' + [char]0xE9 + 'seau'
        $config = Get-TestConfig "@{ Tags = @{ Rules = @( @{ Name = 'Team'; Source = 'Prompt'; Default = '$accented' } ) } }"
        $config.Tags.Rules[0].Default | Should -BeExactly $accented
    }

    It 'accepts the English example, with English tags and the Windows language' {
        $example = Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM\Examples\settings.example.psd1'
        $config = InModuleScope SnapshotVM -Parameters @{ ConfigPath = $example } { param($ConfigPath) Get-SnapshotConfig -ConfigPath $ConfigPath }
        $names = @($config.Tags.Rules | ForEach-Object { $_.Name })
        foreach ($name in 'CreatedBy', 'Reason', 'CreatedOn', 'ExpiresOn', 'Environment', 'Location') { $names | Should -Contain $name }
        $config.Ui.Language | Should -BeExactly 'auto'
        $config.Environment.Map.acc | Should -BeExactly 'Acceptance'
    }

    It 'accepts the French example, with French tags and the Windows language' {
        $example = Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM\Examples\settings.example.fr.psd1'
        $config = InModuleScope SnapshotVM -Parameters @{ ConfigPath = $example } { param($ConfigPath) Get-SnapshotConfig -ConfigPath $ConfigPath }
        $names = @($config.Tags.Rules | ForEach-Object { $_.Name })
        foreach ($name in 'Createur', 'Motif', 'Date_de_creation', 'Date_de_fin', 'Environnement', 'Localisation') { $names | Should -Contain $name }
        $config.Ui.Language | Should -BeExactly 'auto'
        $config.Environment.Map.dev | Should -BeExactly ('D' + [char]0xE9 + 'veloppement')
        ($config.Tags.Rules | Where-Object { $_.Name -eq 'Centre_de_cout' }).Default | Should -BeExactly ([string][char]0xC0 + ' d' + [char]0xE9 + 'finir')
    }

    It 'gives both examples every key of the defaults' {
        $defaults = Import-PowerShellDataFile -Path (Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM\Config\settings.psd1')
        foreach ($file in 'settings.example.psd1', 'settings.example.fr.psd1') {
            $example = Import-PowerShellDataFile -Path (Join-Path -Path (Get-RepoRoot) -ChildPath "src\SnapshotVM\Examples\$file")
            foreach ($section in $defaults.Keys) {
                $example.ContainsKey($section) | Should -BeTrue -Because "$file needs the section $section"
                foreach ($key in $defaults[$section].Keys) {
                    $example[$section].ContainsKey($key) | Should -BeTrue -Because "$file needs $section.$key"
                }
            }
        }
    }
}
