BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    $script:Checker = Join-Path -Path (Get-RepoRoot) -ChildPath 'tools\Test-NoForbiddenTerms.ps1'

    function Invoke-TestGit {
        param([string]$Root)
        $gitArgs = @('-C', $Root, '-c', 'user.name=test', '-c', 'user.email=test@example.invalid', '-c', 'commit.gpgsign=false') + $args
        & git @gitArgs 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "git $($args -join ' ') failed" }
    }

    function New-TestRepo {
        param([string]$Words = "# forbidden terms`r`n`r`nsecretcorp`r`n")
        $root = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root | Out-Null
        Invoke-TestGit $root init -q
        Invoke-TestGit $root checkout -q -b main
        New-Utf8BomFile -Path (Join-Path $root '.gitignore') -Content ".scrub-words.local.txt`r`n_reference/`r`n"
        if ($null -ne $Words) { New-Utf8BomFile -Path (Join-Path $root '.scrub-words.local.txt') -Content $Words }
        New-Utf8BomFile -Path (Join-Path $root 'README.md') -Content "clean text`r`n"
        Invoke-TestGit $root add -A
        Invoke-TestGit $root commit -q -m init
        return $root
    }

    function Invoke-Checker {
        param([string]$Root, [switch]$AllCommits, [switch]$AllHistory)
        $hits = & $script:Checker -RepositoryPath $Root -AllCommits:$AllCommits -AllHistory:$AllHistory -PassThru 6>$null
        [pscustomobject]@{ ExitCode = $LASTEXITCODE; Hits = @($hits) }
    }
}

Describe 'Test-NoForbiddenTerms' {
    It 'passes on a clean repository' {
        $root = New-TestRepo
        (Invoke-Checker $root).ExitCode | Should -Be 0
    }

    It 'fails when a tracked file contains a term' {
        $root = New-TestRepo
        New-Utf8BomFile -Path (Join-Path $root 'src\a.ps1') -Content "first line`r`nhas secretcorp here`r`n"
        Invoke-TestGit $root add -A
        $result = Invoke-Checker $root
        $result.ExitCode | Should -Be 1
        $result.Hits.Count | Should -Be 1
        $result.Hits[0].Commit | Should -BeExactly 'INDEX'
        $result.Hits[0].Path | Should -BeExactly 'src/a.ps1'
        $result.Hits[0].Line | Should -Be 2
        $result.Hits[0].Rule | Should -Be 1
    }

    It 'ignores untracked and ignored files' {
        $root = New-TestRepo
        New-Utf8BomFile -Path (Join-Path $root '_reference\old.ps1') -Content 'secretcorp'
        New-Utf8BomFile -Path (Join-Path $root 'notes.txt') -Content 'secretcorp'
        (Invoke-Checker $root).ExitCode | Should -Be 0
    }

    It 'checks the staged content, not the working tree' {
        $root = New-TestRepo
        New-Utf8BomFile -Path (Join-Path $root 'README.md') -Content "now with secretcorp`r`n"
        (Invoke-Checker $root).ExitCode | Should -Be 0
        Invoke-TestGit $root add README.md
        (Invoke-Checker $root).ExitCode | Should -Be 1
    }

    It 'matches regardless of case' {
        $root = New-TestRepo
        New-Utf8BomFile -Path (Join-Path $root 'b.md') -Content 'SecretCorp'
        Invoke-TestGit $root add -A
        (Invoke-Checker $root).ExitCode | Should -Be 1
    }

    It 'matches accented terms in UTF-8 files' {
        # An accented term in the words file, found in upper case in the text; written with character codes so that this file stays ASCII
        $term = 'na' + [char]0xEF + 've-caf' + [char]0xE9
        $upper = 'NA' + [char]0xCF + 'VE-CAF' + [char]0xC9
        $root = New-TestRepo -Words "$term`r`n"
        New-Utf8BomFile -Path (Join-Path $root 'c.md') -Content "line`r`nthe $upper here`r`n"
        Invoke-TestGit $root add -A
        $result = Invoke-Checker $root
        $result.ExitCode | Should -Be 1
        $result.Hits[0].Line | Should -Be 2
    }

    It 'flags a term in a file name' {
        $root = New-TestRepo
        New-Utf8BomFile -Path (Join-Path $root 'docs\secretcorp-notes.md') -Content 'clean'
        Invoke-TestGit $root add -A
        $result = Invoke-Checker $root
        $result.ExitCode | Should -Be 1
        $result.Hits[0].Path | Should -BeExactly 'docs/secretcorp-notes.md'
        $result.Hits[0].Line | Should -Be 0
    }

    It 'fails when the words file is missing' {
        $root = New-TestRepo -Words $null
        (Invoke-Checker $root).ExitCode | Should -Be 1
    }

    It 'fails when the words file has no term' {
        $root = New-TestRepo -Words "# only a comment`r`n`r`n"
        (Invoke-Checker $root).ExitCode | Should -Be 1
    }

    It 'fails when the words file is tracked by git' {
        $root = New-TestRepo
        Invoke-TestGit $root add -f .scrub-words.local.txt
        (Invoke-Checker $root).ExitCode | Should -Be 1
    }

    It 'fails on an invalid regular expression' {
        $root = New-TestRepo -Words "(`r`n"
        (Invoke-Checker $root).ExitCode | Should -Be 1
    }

    It 'skips binary files' {
        $root = New-TestRepo
        $bytes = [Text.Encoding]::ASCII.GetBytes('secretcorp') + [byte[]](0, 1, 2)
        [IO.File]::WriteAllBytes((Join-Path $root 'image.png'), $bytes)
        Invoke-TestGit $root add -A
        (Invoke-Checker $root).ExitCode | Should -Be 0
    }

    It 'AllCommits finds a term removed in a later commit' {
        $root = New-TestRepo
        Invoke-TestGit $root checkout -q -b dev
        New-Utf8BomFile -Path (Join-Path $root 'd.md') -Content 'secretcorp'
        Invoke-TestGit $root add -A
        Invoke-TestGit $root commit -q -m add
        New-Utf8BomFile -Path (Join-Path $root 'd.md') -Content 'clean'
        Invoke-TestGit $root add -A
        Invoke-TestGit $root commit -q -m remove

        (Invoke-Checker $root).ExitCode | Should -Be 0
        $result = Invoke-Checker $root -AllCommits
        $result.ExitCode | Should -Be 1
        $result.Hits[0].Path | Should -BeExactly 'd.md'
        $result.Hits[0].Commit | Should -Not -Be 'INDEX'
    }

    It 'AllHistory finds a term removed on main, in a tag or in a remote branch, and leaves out a local branch' {
        $root = New-TestRepo
        New-Utf8BomFile -Path (Join-Path $root 'old.md') -Content 'secretcorp'
        Invoke-TestGit $root add -A
        Invoke-TestGit $root commit -q -m add
        Invoke-TestGit $root rm -q old.md
        Invoke-TestGit $root commit -q -m remove
        foreach ($name in 'tagged', 'remote', 'local') {
            Invoke-TestGit $root checkout -q -b $name main
            New-Utf8BomFile -Path (Join-Path $root "$name.md") -Content "secretcorp $name"
            Invoke-TestGit $root add -A
            Invoke-TestGit $root commit -q -m $name
        }
        Invoke-TestGit $root tag v1 tagged
        Invoke-TestGit $root update-ref refs/remotes/origin/remote remote
        Invoke-TestGit $root checkout -q -b dev main

        (Invoke-Checker $root -AllCommits).ExitCode | Should -Be 0
        $result = Invoke-Checker $root -AllHistory
        $result.ExitCode | Should -Be 1
        @($result.Hits.Path | Sort-Object) | Should -Be @('old.md', 'remote.md', 'tagged.md')
    }

    It 'AllCommits checks the commit messages and the author and committer fields' {
        $root = New-TestRepo
        Invoke-TestGit $root checkout -q -b dev
        New-Utf8BomFile -Path (Join-Path $root 'e.md') -Content 'clean'
        Invoke-TestGit $root add -A
        Invoke-TestGit $root commit -q -m 'Fix the SecretCorp naming'
        New-Utf8BomFile -Path (Join-Path $root 'f.md') -Content 'clean'
        Invoke-TestGit $root add -A
        Invoke-TestGit $root -c 'user.name=secretcorp admin' commit -q -m 'clean message'

        $result = Invoke-Checker $root -AllCommits
        $result.ExitCode | Should -Be 1
        @($result.Hits | Where-Object { $_.Path -eq '(commit message)' }).Count | Should -Be 1
        @($result.Hits | Where-Object { $_.Path -eq '(author or committer)' }).Count | Should -Be 2
    }

    It 'finds its repository by default when started with -File by <Exe>' -ForEach @(
        @{ Exe = 'powershell.exe' }
        @{ Exe = 'pwsh.exe' }
    ) {
        if (-not (Get-Command -Name $Exe -ErrorAction SilentlyContinue)) { Set-ItResult -Skipped -Because "$Exe is not installed" }
        $root = New-TestRepo
        New-Item -ItemType Directory -Path (Join-Path $root 'tools') | Out-Null
        Copy-Item -LiteralPath $script:Checker -Destination (Join-Path $root 'tools\Test-NoForbiddenTerms.ps1')
        Push-Location -LiteralPath $TestDrive
        try { & $Exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\Test-NoForbiddenTerms.ps1') *> $null }
        finally { Pop-Location }
        $LASTEXITCODE | Should -Be 0
    }

    It 'never prints the matched text' {
        $root = New-TestRepo
        New-Utf8BomFile -Path (Join-Path $root 'src\a.ps1') -Content "first line`r`nhas secretcorp here`r`n"
        Invoke-TestGit $root add -A
        $output = & $script:Checker -RepositoryPath $root *>&1 | Out-String
        $output | Should -Match ([regex]::Escape('src/a.ps1:2'))
        $output | Should -Not -Match 'secretcorp'
    }
}
