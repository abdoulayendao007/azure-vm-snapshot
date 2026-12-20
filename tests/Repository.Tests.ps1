BeforeDiscovery {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    $repoFiles = @(Get-RepoFile)
    $binary = @('.png', '.jpg', '.jpeg', '.gif', '.ico', '.zip')
    $powerShellFiles = @($repoFiles | Where-Object { $_.Extension -in @('.ps1', '.psm1', '.psd1', '.xaml') } | ForEach-Object { @{ Name = $_.Name; FullName = $_.FullName } })
    $crlfFiles = @($repoFiles | Where-Object { $_.Extension -in @('.ps1', '.psm1', '.psd1', '.xaml', '.cmd') } | ForEach-Object { @{ Name = $_.Name; FullName = $_.FullName } })
    $textFiles = @($repoFiles | Where-Object { $_.Extension -notin $binary } | ForEach-Object { @{ Name = $_.Name; FullName = $_.FullName } })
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

    It 'Private functions and the window never call Read-Host' {
        $module = Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM'
        $files = @(Get-ChildItem -LiteralPath (Join-Path -Path $module -ChildPath 'Private') -Filter '*.ps1' -File -Recurse) + @(Get-Item -LiteralPath (Join-Path -Path $module -ChildPath 'Public\Show-SnapshotVM.ps1'))
        @($files | Select-String -Pattern '\bRead-Host\b') | Should -BeNullOrEmpty
    }

    It 'the module manifest is valid' {
        if (-not (Get-Module -ListAvailable -Name Az.Accounts)) { Set-ItResult -Skipped -Because 'the Az modules are not installed' }
        $manifest = Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM\SnapshotVM.psd1'
        { Test-ModuleManifest -Path $manifest -ErrorAction Stop } | Should -Not -Throw
    }
}
