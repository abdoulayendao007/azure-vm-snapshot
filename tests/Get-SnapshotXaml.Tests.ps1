BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    Import-SnapshotModule
    Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }

    $script:GuiFolder = Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM\Gui'
    $script:Resources = Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM\Resources'
    $script:CanCreateWindow = ($env:OS -eq 'Windows_NT') -and ([Threading.Thread]::CurrentThread.ApartmentState -eq 'STA')

    function Get-TestXaml {
        param([string]$Name, [string]$Language)
        InModuleScope SnapshotVM -Parameters @{ Name = $Name; Language = $Language } {
            param($Name, $Language)
            Set-SnapshotLanguage -Language $Language
            Get-SnapshotXaml -Name $Name
        }
    }
}

AfterAll {
    InModuleScope SnapshotVM { Set-SnapshotLanguage -Language 'en' }
}

Describe 'Get-SnapshotXaml' {
    It 'gives well-formed XML without any token left, for <Name> in <Language>' -TestCases @(
        @{ Name = 'MainWindow'; Language = 'en' }, @{ Name = 'MainWindow'; Language = 'fr' }
        @{ Name = 'TenantDialog'; Language = 'en' }, @{ Name = 'TenantDialog'; Language = 'fr' }
    ) {
        param($Name, $Language)
        $xaml = Get-TestXaml -Name $Name -Language $Language
        $xaml | Should -Not -Match '\{\{'
        { [xml]$xaml } | Should -Not -Throw
    }

    It 'translates the texts' {
        (Get-TestXaml -Name 'MainWindow' -Language 'fr') | Should -Match 'Title="SnapshotVM : snapshots de VM Azure"'
        (Get-TestXaml -Name 'MainWindow' -Language 'en') | Should -Match 'Content="Create the snapshots"'
    }

    It 'has every token of <File> in both message files' -TestCases @(@{ File = 'MainWindow.xaml' }, @{ File = 'TenantDialog.xaml' }) {
        param($File)
        $text = [IO.File]::ReadAllText((Join-Path -Path $script:GuiFolder -ChildPath $File))
        $tokens = @([regex]::Matches($text, '\{\{(\w+)\}\}') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $tokens.Count | Should -BeGreaterThan 0
        foreach ($language in 'en', 'fr') {
            $strings = Import-PowerShellDataFile -LiteralPath (Join-Path -Path $script:Resources -ChildPath "strings.$language.psd1")
            $absent = @($tokens | Where-Object { -not $strings.ContainsKey($_) })
            $absent | Should -BeNullOrEmpty -Because "strings.$language.psd1 needs every token"
        }
    }

    It 'escapes a message for XML' {
        $xaml = InModuleScope SnapshotVM {
            Set-SnapshotLanguage -Language 'en'
            $script:SnapshotStrings = @{} + $script:SnapshotStrings
            $script:SnapshotStrings['GuiTitle'] = 'Snapshots & "copies" <test>'
            Get-SnapshotXaml -Name 'MainWindow'
        }
        ([xml]$xaml).Window.Title | Should -BeExactly 'Snapshots & "copies" <test>'
    }

    It 'names each control of <Name> once' -TestCases @(
        @{ Name = 'MainWindow'; Controls = @('TxtAccount', 'BtnSignIn', 'BtnAccount', 'ListSubscriptions', 'TxtSearch', 'BtnSearch', 'TxtResultCount', 'GridVms', 'TxtVmTitle', 'TxtVmInfo', 'ListDisks', 'PanelTags', 'PanelTagRows', 'TxtHint', 'BtnCreate', 'GridResults', 'TxtLog', 'TxtStatus') }
        @{ Name = 'TenantDialog'; Controls = @('TxtMessage', 'ListTenants', 'BtnOk', 'BtnOtherAccount', 'BtnCancel') }
    ) {
        param($Name, $Controls)
        $xaml = Get-TestXaml -Name $Name -Language 'en'
        foreach ($control in $Controls) {
            ([regex]::Matches($xaml, ('x:Name="{0}"' -f $control))).Count | Should -Be 1 -Because "$control is used by the code"
        }
    }

    It 'creates a real window from <Name>' -TestCases @(@{ Name = 'MainWindow' }, @{ Name = 'TenantDialog' }) {
        param($Name)
        if (-not $script:CanCreateWindow) { Set-ItResult -Skipped -Because 'WPF needs Windows and an STA thread'; return }
        Add-Type -AssemblyName PresentationFramework
        $window = [Windows.Markup.XamlReader]::Parse((Get-TestXaml -Name $Name -Language 'fr'))
        $window | Should -BeOfType ([Windows.Window])
        $window.Close()
    }
}
