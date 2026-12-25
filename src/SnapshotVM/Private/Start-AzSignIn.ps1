# Without an answer from the browser, the sign-in is abandoned after this time
$script:SignInTimeoutSeconds = 120

function Invoke-AzSignIn {
    <#
    .SYNOPSIS
        Signs in through the browser without blocking the caller, and gives up on a cancel or after a time limit.
    .DESCRIPTION
        When the user closes the sign-in page, the browser tells nobody: Connect-AzAccount then waits forever.
        It therefore runs in another runspace of the same process (the Az context is shared by the whole process),
        and is stopped when nothing comes back.
    .PARAMETER OnWait
        Called again and again during the wait with the seconds left; returns $true to cancel. It sets the pace:
        the window processes its events there. Without it, the wait sleeps, and Ctrl+C stops the sign-in.
    .OUTPUTS
        [pscustomobject] Outcome ('Completed', 'Cancelled' or 'TimedOut') and Failure (the message of a refused sign-in).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Parameters,
        [int]$TimeoutSeconds = $script:SignInTimeoutSeconds,
        [scriptblock]$OnWait
    )

    $task = Start-AzSignIn -Parameters $Parameters
    $outcome = 'Cancelled'
    $failure = ''
    try {
        $outcome = Wait-BackgroundTask -Task $task -TimeoutSeconds $TimeoutSeconds -OnWait $OnWait
        if ($outcome -eq 'Completed') { $failure = [string](@($task.PowerShell.EndInvoke($task.Async)) | Select-Object -Last 1) }
    }
    finally {
        # Also reached with Ctrl+C. The stop is waited for, so that a late sign-in cannot change the account;
        # Az stops at once, and the limit is only there to never freeze the caller again
        if ($outcome -eq 'Completed') { $task.PowerShell.Dispose() }
        elseif ($task.PowerShell.BeginStop($null, $null).AsyncWaitHandle.WaitOne(5000)) { $task.PowerShell.Dispose() }
        else { Write-Verbose 'The abandoned sign-in did not stop in time.' }
    }
    [pscustomobject]@{ Outcome = $outcome; Failure = $failure }
}

function Start-AzSignIn {
    # Starts Connect-AzAccount in another runspace. The task returns the message of a refused sign-in, or nothing.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'A sign-in that the user asked for; nothing is changed in Azure.')]
    param([Parameter(Mandatory = $true)][hashtable]$Parameters)

    Start-BackgroundTask -ArgumentList (Get-AzAccountsModulePath), $Parameters -Script {
        param($ModulePath, $Values)
        try {
            Import-Module -Name $ModulePath -ErrorAction Stop
            $null = Connect-AzAccount @Values -WhatIf:$false -Confirm:$false
        }
        catch { [string]$_.Exception.Message }
    }
}

function Get-AzAccountsModulePath {
    # The very version loaded here: two versions of Az.Accounts cannot live in the same process
    $module = Get-Module -Name Az.Accounts | Select-Object -First 1
    if (-not $module) { return 'Az.Accounts' }
    $manifest = Join-Path -Path $module.ModuleBase -ChildPath 'Az.Accounts.psd1'
    if (Test-Path -LiteralPath $manifest) { $manifest } else { $module.Path }
}

function Start-BackgroundTask {
    # Runs a script in a new runspace of this process and returns at once
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Only starts a runspace in this process.')]
    param([Parameter(Mandatory = $true)][scriptblock]$Script, [object[]]$ArgumentList = @())
    $powershell = [PowerShell]::Create()
    $null = $powershell.AddScript($Script.ToString())
    foreach ($argument in $ArgumentList) { $null = $powershell.AddArgument($argument) }
    [pscustomobject]@{ PowerShell = $powershell; Async = $powershell.BeginInvoke() }
}

function Wait-BackgroundTask {
    # Returns 'Completed', 'Cancelled' or 'TimedOut'
    param([Parameter(Mandatory = $true)]$Task, [int]$TimeoutSeconds, [scriptblock]$OnWait)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while (-not $Task.Async.IsCompleted) {
        $left = $TimeoutSeconds - $clock.Elapsed.TotalSeconds
        if ($left -le 0) { return 'TimedOut' }
        if (-not $OnWait) { Start-Sleep -Milliseconds 100; continue }
        if ([bool](@(& $OnWait ([int][Math]::Ceiling($left))) | Select-Object -Last 1)) { return 'Cancelled' }
    }
    'Completed'
}