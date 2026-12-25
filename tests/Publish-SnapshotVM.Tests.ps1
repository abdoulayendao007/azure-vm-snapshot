BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    $script:Root = Get-RepoRoot
    $script:Publisher = Join-Path -Path $script:Root -ChildPath 'tools\Publish-SnapshotVM.ps1'

    # The same commands under 5.1 and 7, whatever version of PowerShellGet is installed.
    # The rehearsal of the release workflow runs the real ones.
    function Find-Module { [CmdletBinding()] param([string]$Name, [string]$RequiredVersion, [string]$Repository, [switch]$AllowPrerelease) }
    function Publish-Module { [CmdletBinding(SupportsShouldProcess = $true)] param([string]$Path, [string]$Repository, [string]$NuGetApiKey) }

    # A small repository: only what the script reads
    function New-ReleaseRepo {
        param([string]$Version = '1.2.3', [string]$Prerelease, [string]$Heading = '## [1.2.3] - 2026-01-15')
        $folder = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        $module = Join-Path -Path $folder -ChildPath 'src\SnapshotVM'
        New-Item -ItemType Directory -Path $module | Out-Null
        $extra = if ($Prerelease) { "Prerelease = '$Prerelease'" } else { '' }
        Set-Content -LiteralPath (Join-Path -Path $module -ChildPath 'SnapshotVM.psd1') -Value "@{ ModuleVersion = '$Version'; PrivateData = @{ PSData = @{ $extra } } }"
        Set-Content -LiteralPath (Join-Path -Path $folder -ChildPath 'CHANGELOG.md') -Value "# Changelog`r`n`r`n$Heading`r`n`r`n- Text"
        $folder
    }
}

Describe 'Publish-SnapshotVM.ps1' {
    BeforeEach {
        $script:SavedKey = $env:PSGALLERY_API_KEY
        $env:PSGALLERY_API_KEY = 'test-key'
        Mock -CommandName Test-ModuleManifest -MockWith { $true }
        Mock -CommandName Find-Module -MockWith { }
        Mock -CommandName Publish-Module -MockWith { }
        Mock -CommandName Write-Host -MockWith { }
    }

    AfterEach { $env:PSGALLERY_API_KEY = $script:SavedKey }

    It 'publishes when the tag, the changelog and the key are right' {
        $repo = New-ReleaseRepo
        & $script:Publisher -Tag 'v1.2.3' -RepositoryRoot $repo
        Should -Invoke Test-ModuleManifest -Times 1 -Exactly
        Should -Invoke Publish-Module -Times 1 -Exactly -ParameterFilter {
            $Path -eq (Join-Path -Path $repo -ChildPath 'src\SnapshotVM') -and $NuGetApiKey -eq 'test-key' -and $Repository -eq 'PSGallery' -and -not $PesterBoundParameters.ContainsKey('WhatIf')
        }
    }

    It 'refuses the tag <Tag>' -ForEach @(@{ Tag = 'v1.2.4' }, @{ Tag = '1.2.3' }, @{ Tag = 'V1.2.3' }, @{ Tag = 'v1.2.3-beta1' }) {
        { & $script:Publisher -Tag $Tag -RepositoryRoot (New-ReleaseRepo) } | Should -Throw -ExpectedMessage '*v1.2.3 expected*'
        Should -Invoke Publish-Module -Times 0
    }

    It 'finds its repository when Windows PowerShell starts it with -File' {
        # Windows PowerShell 5.1 leaves $PSScriptRoot empty in the default values of the parameters
        $repo = New-ReleaseRepo
        $copy = Join-Path -Path $repo -ChildPath 'tools\Publish-SnapshotVM.ps1'
        New-Item -ItemType Directory -Path (Split-Path -Path $copy -Parent) | Out-Null
        Copy-Item -LiteralPath $script:Publisher -Destination $copy
        $savedPath = $env:PSModulePath
        try {
            # Started from PowerShell 7, Windows PowerShell must not inherit its modules
            if ($PSVersionTable.PSVersion.Major -ge 6) { $env:PSModulePath = [Environment]::GetEnvironmentVariable('PSModulePath', 'Machine') }
            $process = New-Object -TypeName System.Diagnostics.ProcessStartInfo -ArgumentList 'powershell.exe', ('-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $copy)
            $process.UseShellExecute = $false; $process.RedirectStandardError = $true; $process.RedirectStandardOutput = $true
            $running = [Diagnostics.Process]::Start($process)
            $output = $running.StandardOutput.ReadToEnd() + $running.StandardError.ReadToEnd()
            $running.WaitForExit()
        }
        finally { $env:PSModulePath = $savedPath }
        # It read the manifest of its own repository, then stopped before anything is sent
        $output | Should -BeLike '*Manifest valid: SnapshotVM 1.2.3*tag is required*'
    }

    It 'refuses to publish without a tag' {
        { & $script:Publisher -RepositoryRoot (New-ReleaseRepo) } | Should -Throw -ExpectedMessage '*tag is required*'
        Should -Invoke Publish-Module -Times 0
    }

    It 'expects the prerelease label in the tag and the changelog' {
        $repo = New-ReleaseRepo -Prerelease 'beta1' -Heading '## [1.2.3-beta1] - 2026-01-15'
        { & $script:Publisher -Tag 'v1.2.3' -RepositoryRoot $repo } | Should -Throw -ExpectedMessage '*v1.2.3-beta1 expected*'
        & $script:Publisher -Tag 'v1.2.3-beta1' -RepositoryRoot $repo
        Should -Invoke Publish-Module -Times 1 -Exactly
    }

    It 'refuses the changelog heading "<Heading>"' -ForEach @(@{ Heading = '## [1.2.3] - Unreleased' }, @{ Heading = '## [1.2.2] - 2026-01-15' }) {
        { & $script:Publisher -Tag 'v1.2.3' -RepositoryRoot (New-ReleaseRepo -Heading $Heading) } | Should -Throw -ExpectedMessage 'CHANGELOG.md*'
        Should -Invoke Publish-Module -Times 0
    }

    It 'refuses a version that is already on the Gallery' {
        Mock -CommandName Find-Module -MockWith { [pscustomobject]@{ Version = '1.2.3' } }
        { & $script:Publisher -Tag 'v1.2.3' -RepositoryRoot (New-ReleaseRepo) } | Should -Throw -ExpectedMessage '*already on the PowerShell Gallery*'
        Should -Invoke Publish-Module -Times 0
    }

    It 'refuses an invalid manifest' {
        Mock -CommandName Test-ModuleManifest -MockWith { throw 'invalid manifest' }
        { & $script:Publisher -Tag 'v1.2.3' -RepositoryRoot (New-ReleaseRepo) } | Should -Throw -ExpectedMessage '*invalid manifest*'
        Should -Invoke Publish-Module -Times 0
    }

    It 'refuses to publish without the API key' {
        $env:PSGALLERY_API_KEY = $null
        { & $script:Publisher -Tag 'v1.2.3' -RepositoryRoot (New-ReleaseRepo) } | Should -Throw -ExpectedMessage '*PSGALLERY_API_KEY*'
        Should -Invoke Publish-Module -Times 0
    }

    It 'rehearses with -WhatIf and a dummy key, even with an undated changelog' {
        & $script:Publisher -Rehearsal -RepositoryRoot (New-ReleaseRepo -Heading '## [1.2.3] - Unreleased') -WarningVariable warnings -WarningAction SilentlyContinue
        "$warnings" | Should -Match 'no date yet'
        Should -Invoke Publish-Module -Times 1 -Exactly
        Should -Invoke Publish-Module -Times 1 -Exactly -ParameterFilter { $PesterBoundParameters['WhatIf'] -and $NuGetApiKey -eq 'rehearsal' }
    }

    It 'never prints the API key' {
        & $script:Publisher -Tag 'v1.2.3' -RepositoryRoot (New-ReleaseRepo)
        Should -Invoke Write-Host -Times 0 -ParameterFilter { "$Object" -match 'test-key' }
    }
}

Describe 'The release workflow' {
    BeforeAll {
        $text = Get-Content -LiteralPath (Join-Path -Path $script:Root -ChildPath '.github\workflows\release.yml') -Raw
        $script:Jobs = @{}
        foreach ($part in [regex]::Split($text.Substring($text.IndexOf('jobs:')), '(?m)^(?=  [a-z]+:\s*$)')) {
            if ($part -match '^  ([a-z]+):') { $script:Jobs[$Matches[1]] = $part }
        }
    }

    It 'publishes only for a release, in the psgallery environment, after the whole CI' {
        $script:Jobs['publish'] | Should -Match "if: github\.event_name == 'release'"
        $script:Jobs['publish'] | Should -Match 'environment: psgallery'
        $script:Jobs['publish'] | Should -Match 'needs: ci'
        $script:Jobs['ci'] | Should -Match 'uses: \./\.github/workflows/ci\.yml'
    }

    It 'rehearses by hand, without the environment and without any secret' {
        $script:Jobs['rehearsal'] | Should -Match "if: github\.event_name == 'workflow_dispatch'"
        $script:Jobs['rehearsal'] | Should -Match '-Rehearsal'
        $script:Jobs['rehearsal'] | Should -Not -Match 'secrets\.|environment:'
    }
}
