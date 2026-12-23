#Requires -Version 5.1
<#
.SYNOPSIS
    Fails when a file tracked by git contains a forbidden term.

.DESCRIPTION
    Reads one .NET regular expression per line from a local words file that git ignores
    (lines starting with # and blank lines are skipped; matching ignores case).
    Checks the paths and the content of the files tracked by git:
    - by default, the staged content (what the next commit will contain);
    - with -AllCommits, the content of every commit in BaseRef..HEAD as well, with the commit messages
      and the author and committer fields, so that a term added then removed never reaches a public history;
    - with -AllHistory, the same for every commit of HEAD, of the remote branches and of the tags, before the
      repository becomes public. Local branches that are not pushed are left out.
    Untracked and ignored files are never read. Binary files are skipped.
    Matches are reported as <commit>:<path>:<line> (rule #N), never with the matched text.

.PARAMETER RepositoryPath
    Root of the git repository. Default: the parent folder of the tools folder.

.PARAMETER WordsFile
    Words file. Default: <RepositoryPath>\.scrub-words.local.txt. It must exist,
    contain at least one term, and not be tracked by git.

.PARAMETER AllCommits
    Also checks every commit in BaseRef..HEAD.

.PARAMETER AllHistory
    Also checks every commit of HEAD, of the remote branches and of the tags, since the first one.

.PARAMETER BaseRef
    Start of the commit range for -AllCommits. Default: main.

.PARAMETER PassThru
    Returns one object per match: Commit ('INDEX' or short SHA), Path, Line (0 = file name), Rule.

.EXAMPLE
    .\tools\Test-NoForbiddenTerms.ps1
    Checks the staged files before a commit.

.EXAMPLE
    .\tools\Test-NoForbiddenTerms.ps1 -AllCommits
    Checks the staged files and every commit of the branch before a push.

.EXAMPLE
    .\tools\Test-NoForbiddenTerms.ps1 -AllHistory
    Checks the whole history before the repository becomes public.

.NOTES
    Exit code: 0 when clean, 1 on a match or a configuration error.
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Progress shown to the person or the CI log.')]
[CmdletBinding()]
param(
    [string]$RepositoryPath,
    [string]$WordsFile,
    [switch]$AllCommits,
    [switch]$AllHistory,
    [string]$BaseRef = 'main',
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'

function Invoke-GitBytes {
    # Runs git and returns its raw standard output, so that UTF-8 content is never decoded with the console code page
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Returns bytes.')]
    param([string[]]$Arguments)

    $quoted = foreach ($argument in (@('-C', $RepositoryPath, '-c', 'core.quotepath=false') + $Arguments)) {
        if ($argument -match '[\s"]') { '"' + ($argument -replace '"', '\"') + '"' } else { $argument }
    }
    $startInfo = New-Object -TypeName System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = 'git'
    $startInfo.Arguments = $quoted -join ' '
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.CreateNoWindow = $true

    $process = [System.Diagnostics.Process]::Start($startInfo)
    $errorTask = $process.StandardError.ReadToEndAsync()
    $buffer = New-Object -TypeName System.IO.MemoryStream
    $process.StandardOutput.BaseStream.CopyTo($buffer)
    $process.WaitForExit()
    if ($process.ExitCode -ne 0) { throw "git $($Arguments -join ' ') failed: $($errorTask.Result.Trim())" }
    return , $buffer.ToArray()
}

function ConvertFrom-Utf8 {
    param([byte[]]$Bytes)
    $text = [System.Text.Encoding]::UTF8.GetString($Bytes)
    return $text.TrimStart([char]0xFEFF)
}

function Get-NulSeparated {
    param([byte[]]$Bytes)
    return @((ConvertFrom-Utf8 -Bytes $Bytes) -split "`0" | Where-Object { $_ })
}

function Find-Term {
    # Returns one match object per (line, rule) for a path and its blob
    param([string]$Commit, [string]$Path, [string]$Blob)

    for ($rule = 0; $rule -lt $patterns.Count; $rule++) {
        if ($patterns[$rule].IsMatch($Path)) {
            [pscustomobject]@{ Commit = $Commit; Path = $Path; Line = 0; Rule = $rule + 1 }
        }
    }

    $bytes = Invoke-GitBytes -Arguments @('cat-file', '-p', $Blob)
    if ([Array]::IndexOf($bytes, [byte]0) -ge 0) { return }   # binary file

    $lines = (ConvertFrom-Utf8 -Bytes $bytes) -split "`n"
    for ($index = 0; $index -lt $lines.Count; $index++) {
        for ($rule = 0; $rule -lt $patterns.Count; $rule++) {
            if ($patterns[$rule].IsMatch($lines[$index])) {
                [pscustomobject]@{ Commit = $Commit; Path = $Path; Line = $index + 1; Rule = $rule + 1 }
            }
        }
    }
}

try {
    # Resolved here and not as a parameter default: Windows PowerShell 5.1 leaves $PSScriptRoot
    # empty in the param block when the script is started with powershell.exe -File
    if (-not $RepositoryPath) {
        $scriptFolder = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Path $MyInvocation.MyCommand.Path -Parent }
        $RepositoryPath = Split-Path -Path $scriptFolder -Parent
    }
    $RepositoryPath = (Resolve-Path -LiteralPath $RepositoryPath).Path
    if (-not $WordsFile) { $WordsFile = Join-Path -Path $RepositoryPath -ChildPath '.scrub-words.local.txt' }

    # The words file itself holds sensitive terms: it must exist, be filled and stay out of git
    if (-not (Test-Path -LiteralPath $WordsFile -PathType Leaf)) { throw "Words file not found: $WordsFile" }
    $WordsFile = (Resolve-Path -LiteralPath $WordsFile).Path
    if ($WordsFile.StartsWith($RepositoryPath + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
        $relative = $WordsFile.Substring($RepositoryPath.Length + 1) -replace '\\', '/'
        $tracked = Get-NulSeparated -Bytes (Invoke-GitBytes -Arguments @('ls-files', '-z', '--', $relative))
        if ($tracked.Count -gt 0) { throw "The words file is tracked by git. Remove it from the index: git rm --cached `"$relative`"" }
    }

    $patterns = New-Object -TypeName 'System.Collections.Generic.List[System.Text.RegularExpressions.Regex]'
    $options = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
    $lineNumber = 0
    foreach ($line in [IO.File]::ReadAllLines($WordsFile, [System.Text.Encoding]::UTF8)) {
        $lineNumber++
        $term = $line.TrimStart([char]0xFEFF).Trim()
        if (-not $term -or $term.StartsWith('#')) { continue }
        try { $patterns.Add((New-Object -TypeName System.Text.RegularExpressions.Regex -ArgumentList $term, $options)) }
        catch { throw "Invalid regular expression on line $lineNumber of the words file." }
    }
    if ($patterns.Count -eq 0) { throw "The words file contains no term: $WordsFile" }

    # Staged content: "<mode> <blob> <stage>`t<path>"
    $targets = New-Object -TypeName System.Collections.Generic.List[object]
    foreach ($entry in (Get-NulSeparated -Bytes (Invoke-GitBytes -Arguments @('ls-files', '-s', '-z')))) {
        $meta, $path = $entry -split "`t", 2
        $targets.Add([pscustomobject]@{ Commit = 'INDEX'; Path = $path; Blob = ($meta -split ' ')[1] })
    }

    $commits = @()
    if ($AllHistory -or $AllCommits) {
        $range = if ($AllHistory) { @('rev-list', 'HEAD', '--remotes', '--tags') } else { @('rev-list', "$BaseRef..HEAD") }
        $commits = @((ConvertFrom-Utf8 -Bytes (Invoke-GitBytes -Arguments $range)) -split "`n" | Where-Object { $_ })
        foreach ($commit in $commits) {
            # Tree entries: "<mode> <type> <blob>`t<path>"
            foreach ($entry in (Get-NulSeparated -Bytes (Invoke-GitBytes -Arguments @('ls-tree', '-r', '-z', $commit)))) {
                $meta, $path = $entry -split "`t", 2
                $parts = $meta -split ' '
                if ($parts[1] -eq 'blob') { $targets.Add([pscustomobject]@{ Commit = $commit.Substring(0, 7); Path = $path; Blob = $parts[2] }) }
            }
        }
    }

    # Commit messages and author / committer fields are as public as the files
    $metadataHits = @(if ($commits.Count -gt 0) {
            foreach ($commit in $commits) {
                $lines = @((ConvertFrom-Utf8 -Bytes (Invoke-GitBytes -Arguments @('show', '-s', '--format=%an%n%ae%n%cn%n%ce%n%B', $commit))) -split "`n")
                for ($index = 0; $index -lt $lines.Count; $index++) {
                    $location = if ($index -lt 4) { '(author or committer)' } else { '(commit message)' }
                    $lineNumber = if ($index -lt 4) { $index + 1 } else { $index - 3 }
                    for ($rule = 0; $rule -lt $patterns.Count; $rule++) {
                        if ($patterns[$rule].IsMatch($lines[$index])) {
                            [pscustomobject]@{ Commit = $commit.Substring(0, 7); Path = $location; Line = $lineNumber; Rule = $rule + 1 }
                        }
                    }
                }
            }
        })

    # Each (path, blob) pair is read once, even when it appears in many commits
    $seen = @{}
    $hits = @($metadataHits) + @(foreach ($target in $targets) {
            $key = "$($target.Path)`0$($target.Blob)"
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            Find-Term -Commit $target.Commit -Path $target.Path -Blob $target.Blob
        })

    foreach ($hit in $hits) { Write-Host ("{0}:{1}:{2} (rule #{3})" -f $hit.Commit, $hit.Path, $hit.Line, $hit.Rule) -ForegroundColor Red }
    $scope = if ($AllHistory) { "staged files and the whole history, $($commits.Count) commit(s)" } elseif ($AllCommits) { "staged files and commits $BaseRef..HEAD" } else { 'staged files' }
    if ($hits.Count -gt 0) {
        Write-Host "Forbidden terms found: $($hits.Count) match(es) in $scope." -ForegroundColor Red
    }
    else {
        Write-Host "No forbidden term in $scope ($($seen.Count) file version(s) checked)." -ForegroundColor Green
    }

    if ($PassThru) { $hits }
    if ($hits.Count -gt 0) { exit 1 }
    exit 0
}
catch {
    Write-Host "Forbidden terms check failed: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
