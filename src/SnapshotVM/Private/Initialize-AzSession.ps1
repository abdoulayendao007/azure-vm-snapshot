function Initialize-AzSession {
    <#
    .SYNOPSIS
        Checks the Azure connection and lists the enabled subscriptions of the current tenant.
    .DESCRIPTION
        Without an Azure context, or on another tenant than -TenantId, connects only with -Interactive; otherwise asks the user to
        run Connect-AzAccount, so that a script never opens a sign-in window by surprise.
        First checks that the Az commands exist (Get-Command is instant), so that a module
        loaded without its manifest gives a clear message instead of "command not recognized".
    .OUTPUTS
        [pscustomobject] AccountId, TenantId, Context, Subscriptions ([hashtable] id to name).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [switch]$Interactive,
        [string]$TenantId
    )

    $requiredCommands = [ordered]@{ 'Az.Accounts' = 'Get-AzContext'; 'Az.Compute' = 'New-AzSnapshot'; 'Az.ResourceGraph' = 'Search-AzGraph' }
    $missingModules = @(foreach ($module in $requiredCommands.Keys) {
            if (-not (Get-Command -Name $requiredCommands[$module] -ErrorAction SilentlyContinue)) { $module }
        })
    if ($missingModules.Count -gt 0) { throw (Get-SnapshotMessage 'AzModuleMissing' ($missingModules -join ', ')) }

    $context = Get-AzContext
    $connected = $context -and $context.Account
    $otherTenant = $connected -and $TenantId -and ([string]$context.Tenant.Id -ne $TenantId)
    if (-not $connected -or $otherTenant) {
        if (-not $Interactive) {
            if ($TenantId) { throw (Get-SnapshotMessage 'NotConnectedTenant' $TenantId) }
            throw (Get-SnapshotMessage 'NotConnected')
        }
        Disable-AzLoginPrompt
        # Connect-AzAccount supports ShouldProcess: under -WhatIf it would not sign in
        if ($TenantId) { Connect-AzAccount -Tenant $TenantId -WhatIf:$false -Confirm:$false -ErrorAction Stop -WarningAction SilentlyContinue | Out-Null }
        else { Connect-AzAccount -WhatIf:$false -Confirm:$false -ErrorAction Stop -WarningAction SilentlyContinue | Out-Null }
        $context = Get-AzContext
        if (-not $context -or -not $context.Account) { throw (Get-SnapshotMessage 'NotConnected') }
    }

    $accountId = [string]$context.Account.Id
    $tenantId = [string]$context.Tenant.Id

    $subscriptions = @{}
    foreach ($subscription in @(Get-AzSubscription -TenantId $tenantId -ErrorAction Stop -WarningAction SilentlyContinue)) {
        if ([string]$subscription.State -eq 'Enabled') { $subscriptions[[string]$subscription.Id] = [string]$subscription.Name }
    }
    if ($subscriptions.Count -eq 0) { throw (Get-SnapshotMessage 'NoSubscription' $accountId $tenantId) }

    return [pscustomobject]@{
        AccountId     = $accountId
        TenantId      = $tenantId
        Context       = $context
        Subscriptions = $subscriptions
    }
}

function Disable-AzLoginPrompt {
    # For this PowerShell process only: sign-in in the browser instead of the WAM window, which can
    # spin forever, and no subscription menu in the console after sign-in. Older Az.Accounts versions
    # may not know a setting: each one is tried on its own and a refusal never blocks the sign-in.
    try { $null = Update-AzConfig -EnableLoginByWam $false -Scope Process -WhatIf:$false -Confirm:$false -ErrorAction Stop -WarningAction SilentlyContinue }
    catch { Write-Verbose $_.Exception.Message }
    try { $null = Update-AzConfig -LoginExperienceV2 Off -Scope Process -WhatIf:$false -Confirm:$false -ErrorAction Stop -WarningAction SilentlyContinue }
    catch { Write-Verbose $_.Exception.Message }
}