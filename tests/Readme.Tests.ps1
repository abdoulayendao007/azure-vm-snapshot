BeforeDiscovery {
    $readmes = @(@{ File = 'README.md' }, @{ File = 'README.fr.md' })
}

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    Import-SnapshotModule

    function Get-ReadmeText([string]$File) { [IO.File]::ReadAllText((Join-Path -Path (Get-RepoRoot) -ChildPath $File), [Text.Encoding]::UTF8) -replace "`r", '' }
    function Get-ReadmeCode([string]$File) { @([regex]::Matches((Get-ReadmeText $File), '(?ms)^```powershell\n(.*?)^```') | ForEach-Object { $_.Groups[1].Value }) }
    # Without the comments, which are translated
    function Get-ReadmeCommand([string]$File) { @(Get-ReadmeCode $File | ForEach-Object { $_ -replace '(?m)\s*#.*$', '' }) }
}

Describe '<File>' -ForEach $readmes {
    It 'links only to files that exist' {
        $links = @([regex]::Matches((Get-ReadmeText $File), '\]\((?!https?://|#)([^)#]+)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
        $links.Count | Should -BeGreaterThan 5
        @($links | Where-Object { -not (Test-Path -LiteralPath (Join-Path -Path (Get-RepoRoot) -ChildPath $_)) }) | Should -BeNullOrEmpty
    }

    It 'links only to headings that exist' {
        $text = Get-ReadmeText $File
        $prose = [regex]::Replace($text, '(?ms)^```.*?^```', '')
        $anchors = @([regex]::Matches($prose, '(?m)^#{1,6} (.+)$') | ForEach-Object { ($_.Groups[1].Value.ToLowerInvariant() -replace '[^\p{L}\p{N}\- ]', '') -replace ' ', '-' })
        $links = @([regex]::Matches($text, '\]\(#([^)]+)\)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
        $links.Count | Should -BeGreaterThan 5
        @($links | Where-Object { $_ -notin $anchors }) | Should -BeNullOrEmpty
    }

    It 'shows only PowerShell without syntax errors, and parameters that exist' {
        foreach ($code in Get-ReadmeCode $File) {
            $errors = $null
            $ast = [Management.Automation.Language.Parser]::ParseInput($code, [ref]$null, [ref]$errors)
            $errors | Should -BeNullOrEmpty
            foreach ($call in $ast.FindAll({ param($Node) $Node -is [Management.Automation.Language.CommandAst] }, $true)) {
                if ($call.GetCommandName() -notin 'Invoke-SnapshotVM', 'Show-SnapshotVM') { continue }
                $known = (Get-Command -Name $call.GetCommandName()).Parameters.Keys
                foreach ($parameter in @($call.CommandElements | Where-Object { $_ -is [Management.Automation.Language.CommandParameterAst] })) { $parameter.ParameterName | Should -BeIn $known }
            }
        }
    }

    It 'lists every parameter of Invoke-SnapshotVM' {
        $text = Get-ReadmeText $File
        $common = [Management.Automation.PSCmdlet]::CommonParameters
        foreach ($name in @((Get-Command -Name Invoke-SnapshotVM).Parameters.Keys | Where-Object { $_ -notin $common })) { $text | Should -Match ('(?m)^\|.*`-{0}`' -f $name) }
    }

    It 'shows only settings that the module accepts' {
        $blocks = @(Get-ReadmeCode $File | Where-Object { $_ -match '^@\{' })
        $blocks.Count | Should -Be 2
        $inline = @([regex]::Matches((Get-ReadmeText $File), '`((?:Snapshot|Tags|Environment|Ui|Report) = @\{[^`]+\})`') | ForEach-Object { '@{{ {0} }}' -f $_.Groups[1].Value })
        $inline.Count | Should -Be 6
        $index = 0
        foreach ($settings in $blocks + $inline) {
            $path = Join-Path -Path $TestDrive -ChildPath ('readme{0}.psd1' -f $index++)
            New-Utf8BomFile -Path $path -Content $settings
            { InModuleScope SnapshotVM -Parameters @{ ConfigPath = $path } { param($ConfigPath) Get-SnapshotConfig -ConfigPath $ConfigPath } } | Should -Not -Throw
        }
    }

    It 'gives the minimum Az versions of the manifest' {
        $manifest = Import-PowerShellDataFile -Path (Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM\SnapshotVM.psd1')
        $text = Get-ReadmeText $File
        foreach ($module in $manifest.RequiredModules) { $text | Should -Match ('(?m)^\| {0} \| {1} \|' -f [regex]::Escape($module.ModuleName), [regex]::Escape($module.ModuleVersion)) }
    }
}

Describe 'The two README files' {
    It 'have the same sections and the same commands' {
        $english = Get-ReadmeText 'README.md'
        $french = Get-ReadmeText 'README.fr.md'
        [regex]::Matches($french, '(?m)^#{2,3} ').Count | Should -Be ([regex]::Matches($english, '(?m)^#{2,3} ').Count)
        (Get-ReadmeCommand 'README.fr.md') -join '' | Should -BeExactly ((Get-ReadmeCommand 'README.md') -join '')
    }
}
