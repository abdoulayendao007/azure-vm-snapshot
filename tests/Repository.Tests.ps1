BeforeDiscovery {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    $repoFiles = @(Get-RepoFile)
    $binary = @('.png', '.jpg', '.jpeg', '.gif', '.ico', '.zip')
    $powerShellFiles = @($repoFiles | Where-Object { $_.Extension -in @('.ps1', '.psm1', '.psd1', '.xaml') } | ForEach-Object { @{ Name = $_.Name; FullName = $_.FullName } })
    $crlfFiles = @($repoFiles | Where-Object { $_.Extension -in @('.ps1', '.psm1', '.psd1', '.xaml', '.cmd') } | ForEach-Object { @{ Name = $_.Name; FullName = $_.FullName } })
    $textFiles = @($repoFiles | Where-Object { $_.Extension -notin $binary } | ForEach-Object { @{ Name = $_.Name; FullName = $_.FullName } })
    # Everything published is in English: only the French translation, the French example and the French README hold accents
    $frenchFiles = @('strings.fr.psd1', 'settings.example.fr.psd1', 'README.fr.md')
    $asciiFiles = @($textFiles | Where-Object { (Split-Path -Path $_.FullName -Leaf) -notin $frenchFiles })
}

BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
}

Describe 'Repository conventions' {
    It '<Name> starts with a UTF-8 BOM' -ForEach $powerShellFiles {
        $bytes = [IO.File]::ReadAllBytes($FullName)
        ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeTrue
    }

    It '<Name> uses CRLF line endings only' -ForEach $crlfFiles {
        $text = [IO.File]::ReadAllText($FullName)
        [regex]::IsMatch($text, '(?<!\r)\n') | Should -BeFalse
    }

    It '<Name> contains no em dash or en dash' -ForEach $textFiles {
        $text = [IO.File]::ReadAllText($FullName, [Text.Encoding]::UTF8)
        ($text.Contains([string][char]0x2014) -or $text.Contains([string][char]0x2013)) | Should -BeFalse
    }

    It '<Name> is pure ASCII, as it is not one of the French files' -ForEach $asciiFiles {
        $text = [IO.File]::ReadAllText($FullName, [Text.Encoding]::UTF8).TrimStart([char]0xFEFF)
        $found = @([regex]::Matches($text, '[^\x00-\x7F]') | ForEach-Object { $_.Value } | Select-Object -Unique)
        ($found -join ' ') | Should -BeNullOrEmpty
    }

    It 'Private functions and the window never call Read-Host' {
        $module = Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM'
        $files = @(Get-ChildItem -LiteralPath (Join-Path -Path $module -ChildPath 'Private') -Filter '*.ps1' -File -Recurse) + @(Get-Item -LiteralPath (Join-Path -Path $module -ChildPath 'Public\Show-SnapshotVM.ps1'))
        @($files | Select-String -Pattern '\bRead-Host\b') | Should -BeNullOrEmpty
    }
}

Describe 'The example launcher of the window' {
    BeforeAll {
        . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
        $script:Launcher = Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM\Examples\Start-SnapshotVM.cmd'
    }

    It 'exists, in pure ASCII with CRLF line endings' {
        Test-Path -LiteralPath $script:Launcher | Should -BeTrue
        $bytes = [IO.File]::ReadAllBytes($script:Launcher)
        @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
        [regex]::IsMatch([Text.Encoding]::ASCII.GetString($bytes), '(?<!\r)\n') | Should -BeFalse
    }

    It 'opens Show-SnapshotVM in an STA PowerShell, from the module of its own folder, otherwise the installed one' {
        $text = [IO.File]::ReadAllText($script:Launcher)
        $text | Should -Match 'powershell\.exe[^\r\n]*-STA'
        $text | Should -Match 'Show-SnapshotVM'
        $text | Should -Match "'\.\.\\SnapshotVM\.psd1'"
        $text | Should -Match 'Import-Module SnapshotVM'
        $text | Should -Match 'MessageBox'
    }

    It 'finds the module manifest one folder above it' {
        $manifest = Join-Path -Path (Split-Path -Path $script:Launcher -Parent) -ChildPath '..\SnapshotVM.psd1'
        Test-Path -LiteralPath $manifest -PathType Leaf | Should -BeTrue
    }

    It 'passes its folder through an environment variable, never inside quotes' {
        $text = [IO.File]::ReadAllText($script:Launcher)
        $text | Should -Match 'set "SNAPSHOTVM_LAUNCHER_DIR=%~dp0"'
        $text | Should -Match '\$env:SNAPSHOTVM_LAUNCHER_DIR'
        $text | Should -Not -Match "'%~dp0'"
        $text | Should -Match '(?m)^setlocal\r?$'
    }

    It 'no script reads PSScriptRoot in the default value of a parameter: it is empty there with powershell.exe -File' {
        $found = foreach ($file in (Get-ChildItem -LiteralPath (Join-Path -Path (Get-RepoRoot) -ChildPath 'tools') -Filter '*.ps1' -File -Recurse)) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
            if ($ast.ParamBlock -and $ast.ParamBlock.Extent.Text -match '\$PSScriptRoot') { $file.Name }
        }
        @($found) | Should -BeNullOrEmpty
    }
}
