BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    Import-SnapshotModule
    $script:ResourcePath = Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM\Resources'
}

Describe 'Get-SnapshotMessage' {
    It 'writes the disk size unit of each language' {
        InModuleScope SnapshotVM { Set-SnapshotLanguage -Language 'fr'; Get-SnapshotMessage 'DiskSize' 64 } | Should -BeExactly '64 Go'
        InModuleScope SnapshotVM { Set-SnapshotLanguage -Language 'en'; Get-SnapshotMessage 'DiskSize' 64 } | Should -BeExactly '64 GB'
    }

    It 'returns the French text when the language is fr' {
        $text = InModuleScope SnapshotVM {
            Set-SnapshotLanguage -Language fr
            Get-SnapshotMessage ConfigNotFound 'x.psd1'
        }
        $text | Should -BeExactly "Fichier de configuration introuvable : 'x.psd1'."
    }

    It 'returns the English text when the language is en' {
        $text = InModuleScope SnapshotVM {
            Set-SnapshotLanguage -Language en
            Get-SnapshotMessage ConfigNotFound 'x.psd1'
        }
        $text | Should -BeExactly "Configuration file not found: 'x.psd1'."
    }

    It 'auto selects French when the UI culture is French' {
        Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'fr-CA' }
        InModuleScope SnapshotVM {
            Set-SnapshotLanguage -Language auto
            $script:SnapshotLanguage
        } | Should -BeExactly 'fr'
    }

    It 'auto selects English for any other UI culture' {
        Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'de-DE' }
        InModuleScope SnapshotVM {
            Set-SnapshotLanguage -Language auto
            $script:SnapshotLanguage
        } | Should -BeExactly 'en'
    }

    It 'falls back to English when a French message is missing' {
        $text = InModuleScope SnapshotVM {
            Set-SnapshotLanguage -Language fr
            $script:SnapshotStrings.Remove('ConfigInvalid')
            Get-SnapshotMessage ConfigInvalid
        }
        $text | Should -BeExactly 'Invalid configuration:'
    }

    It 'returns the key when no table has it' {
        InModuleScope SnapshotVM { Get-SnapshotMessage 'NoSuchKey' } | Should -BeExactly 'NoSuchKey'
    }

    It 'turns doubled braces into literal braces even without arguments' {
        $text = InModuleScope SnapshotVM {
            Set-SnapshotLanguage -Language en
            Get-SnapshotMessage ConfigNameFormatToken
        }
        $text | Should -BeExactly 'Snapshot.NameFormat must contain {DiskName}.'
    }

    It 'returns a real string, not a wrapped object' {
        $text = InModuleScope SnapshotVM { Get-SnapshotMessage ConfigNotFound 'x' }
        $text.GetType().FullName | Should -Be 'System.String'
    }
}

Describe 'String tables' {
    BeforeAll {
        $script:En = Import-PowerShellDataFile -LiteralPath (Join-Path $script:ResourcePath 'strings.en.psd1')
        $script:Fr = Import-PowerShellDataFile -LiteralPath (Join-Path $script:ResourcePath 'strings.fr.psd1')
    }

    It 'every English key exists in French' {
        @($script:En.Keys | Where-Object { -not $script:Fr.ContainsKey($_) }) | Should -BeNullOrEmpty
    }

    It 'every French key exists in English' {
        @($script:Fr.Keys | Where-Object { -not $script:En.ContainsKey($_) }) | Should -BeNullOrEmpty
    }

    It 'every message is a valid format string' {
        $broken = foreach ($table in $script:En, $script:Fr) {
            foreach ($key in $table.Keys) {
                try { $null = $table[$key] -f 'a', 'b', 'c', 'd', 'e' } catch { $key }
            }
        }
        @($broken) | Should -BeNullOrEmpty
    }
}
