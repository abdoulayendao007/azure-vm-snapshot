BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    $script:Root = Get-RepoRoot
    $script:ManifestPath = Join-Path -Path $script:Root -ChildPath 'src\SnapshotVM\SnapshotVM.psd1'
    $script:Manifest = Import-PowerShellDataFile -Path $script:ManifestPath
    $script:PSData = $script:Manifest.PrivateData.PSData
}

Describe 'The module manifest' {
    It 'keeps the GUID of the module forever' {
        $script:Manifest.GUID | Should -BeExactly 'cd8ae62f-96a6-4784-b4d5-ccc3a0f2e13a'
    }

    It 'has a three-part version' {
        $script:Manifest.ModuleVersion | Should -Match '^\d+\.\d+\.\d+$'
    }

    It 'names the author and the license' {
        $script:Manifest.Author | Should -BeExactly 'Abdoulaye Ndao'
        $script:Manifest.Copyright | Should -BeExactly 'Copyright (c) 2026 Abdoulaye Ndao. MIT License.'
    }

    It 'runs on Windows PowerShell 5.1 and PowerShell 7' {
        $script:Manifest.PowerShellVersion | Should -BeExactly '5.1'
        @($script:Manifest.CompatiblePSEditions) | Should -Be @('Desktop', 'Core')
    }

    It 'has a description for the Gallery' {
        $script:Manifest.Description.Length | Should -BeGreaterThan 100
        $script:Manifest.Description | Should -Match 'Not a backup'
    }

    It 'requires the Az modules with a minimum version' {
        $required = @{}
        foreach ($module in $script:Manifest.RequiredModules) { $required[$module.ModuleName] = $module.ModuleVersion }
        # The modules of Az 12.0.0: change them only together with the minimum-version job of the CI
        $required['Az.Accounts'] | Should -BeExactly '3.0.0'
        $required['Az.Compute'] | Should -BeExactly '8.0.0'
        $required['Az.ResourceGraph'] | Should -BeExactly '1.0.0'
        $required.Count | Should -Be 3
    }

    It 'exports exactly the functions of the Public folder, and nothing else' {
        $public = @(Get-ChildItem -LiteralPath (Join-Path -Path $script:Root -ChildPath 'src\SnapshotVM\Public') -Filter '*.ps1' -File | ForEach-Object { $_.BaseName } | Sort-Object)
        @($script:Manifest.FunctionsToExport | Sort-Object) | Should -Be $public
        @($script:Manifest.CmdletsToExport).Count | Should -Be 0
        @($script:Manifest.VariablesToExport).Count | Should -Be 0
        @($script:Manifest.AliasesToExport).Count | Should -Be 0
    }

    It 'has the search tags of the Gallery, without spaces' {
        foreach ($tag in 'Azure', 'AzureVM', 'Snapshot', 'ManagedDisk', 'PSEdition_Desktop', 'PSEdition_Core') { $script:PSData.Tags | Should -Contain $tag }
        @($script:PSData.Tags | Where-Object { $_ -match '\s' }).Count | Should -Be 0
    }

    It 'links the repository, the license and the changelog' {
        $script:PSData.ProjectUri | Should -BeExactly 'https://github.com/abdoulayendao007/azure-vm-snapshot'
        $script:PSData.LicenseUri | Should -BeExactly 'https://github.com/abdoulayendao007/azure-vm-snapshot/blob/main/LICENSE'
        $script:PSData.ReleaseNotes | Should -Match 'CHANGELOG\.md'
    }

    It 'passes Test-ModuleManifest' {
        if (-not (Get-Module -ListAvailable -Name Az.Accounts)) { Set-ItResult -Skipped -Because 'the Az modules are not installed' }
        { Test-ModuleManifest -Path $script:ManifestPath -ErrorAction Stop } | Should -Not -Throw
    }
}

Describe 'The license and the changelog' {
    It 'LICENSE is the MIT license with the copyright line' {
        $license = Get-Content -LiteralPath (Join-Path -Path $script:Root -ChildPath 'LICENSE') -Raw
        $license | Should -Match '^MIT License'
        $license | Should -Match 'Copyright \(c\) 2026 Abdoulaye Ndao'
        $license | Should -Match 'THE SOFTWARE IS PROVIDED "AS IS"'
    }

    It 'CHANGELOG.md has a section for the version of the manifest' {
        $changelog = Get-Content -LiteralPath (Join-Path -Path $script:Root -ChildPath 'CHANGELOG.md') -Raw
        $changelog | Should -Match ('(?m)^## \[' + [regex]::Escape($script:Manifest.ModuleVersion) + '\]')
    }
}
