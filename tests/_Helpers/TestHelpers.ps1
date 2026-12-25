# Shared helpers for the Pester tests. Dot-source in BeforeAll (and BeforeDiscovery when needed).

function Get-RepoRoot {
    (Resolve-Path -LiteralPath (Join-Path -Path $PSScriptRoot -ChildPath '..\..')).Path
}

function Import-SnapshotModule {
    Remove-Module -Name SnapshotVM -Force -ErrorAction SilentlyContinue
    Import-Module -Name (Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM\SnapshotVM.psm1') -Force
}

function New-Utf8BomFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Content
    )
    $folder = Split-Path -Path $Path -Parent
    if ($folder -and -not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
    [IO.File]::WriteAllText($Path, $Content, (New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $true))
}

function Assert-StrictTagTable {
    # Fails like the Az module when -Tag is not a plain Hashtable of real strings (pitfalls 1 and 2)
    param([Parameter(Mandatory = $true)][AllowNull()]$Tag)

    if (-not ('StrictTagCheck' -as [type])) {
        Add-Type -Path (Join-Path -Path $PSScriptRoot -ChildPath 'StrictTagCheck.cs')
    }
    if ($null -eq $Tag -or $Tag.GetType() -ne [System.Collections.Hashtable]) {
        $typeName = if ($null -eq $Tag) { 'null' } else { $Tag.GetType().FullName }
        throw "Cannot convert the value of type '$typeName' to type 'System.Collections.Hashtable'."
    }
    $null = [StrictTagCheck]::Check($Tag)
}

function Use-DirectSignIn {
    # The real sign-in runs in another runspace, where the mocks do not exist: this one calls the mocked
    # Connect-AzAccount at once, and gives its error back the way the real one does. Call it in BeforeEach.
    Mock -CommandName Start-AzSignIn -ModuleName SnapshotVM -MockWith {
        $module = Get-Module -Name SnapshotVM
        $failure = ''
        try { & $module { param($Values) $null = Connect-AzAccount @Values -WhatIf:$false -Confirm:$false } $Parameters }
        catch { $failure = [string]$_.Exception.Message }
        & $module { param($Text) Start-BackgroundTask -Script { param($Value) $Value } -ArgumentList $Text } $failure
    }
}

function Use-EndlessSignIn {
    # The sign-in page was closed: the browser never answers, and Connect-AzAccount waits forever
    param([int]$TimeoutSeconds = 120)
    Mock -CommandName Start-AzSignIn -ModuleName SnapshotVM -MockWith {
        & (Get-Module -Name SnapshotVM) { Start-BackgroundTask -Script { Start-Sleep -Seconds 600 } }
    }
    & (Get-Module -Name SnapshotVM) { param($Seconds) $script:SignInTimeoutSeconds = $Seconds } $TimeoutSeconds
}

function Get-RepoFile {
    # Tracked files plus untracked files that are not ignored: what a commit could contain
    $root = Get-RepoRoot
    $names = & git -C $root -c core.quotepath=false ls-files -co --exclude-standard
    foreach ($name in $names) {
        $full = Join-Path -Path $root -ChildPath $name
        if (Test-Path -LiteralPath $full -PathType Leaf) {
            [pscustomobject]@{ Name = $name; FullName = (Get-Item -LiteralPath $full).FullName; Extension = [IO.Path]::GetExtension($name).ToLowerInvariant() }
        }
    }
}
