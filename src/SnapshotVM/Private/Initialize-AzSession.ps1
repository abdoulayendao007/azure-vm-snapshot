function Initialize-AzSession {
    <#
    .SYNOPSIS
        Checks the Azure connection and lists the enabled subscriptions of the current tenant.
    .DESCRIPTION
        Without an Azure context, connects only with -Interactive; otherwise asks the user to
        run Connect-AzAccount, so that a script never opens a sign-in window by surprise.
        First checks that the Az commands exist (Get-Command is instant), so that a module
        loaded without its manifest gives a clear message instead of "command not recognized".
    .OUTPUTS
        [pscustomobject] AccountId, TenantId, Context, Subscriptions ([hashtable] id to name).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [switch]$Interactive
    )

    $requiredCommands = [ordered]@{ 'Az.Accounts' = 'Get-AzContext'; 'Az.Compute' = 'New-AzSnapshot'; 'Az.ResourceGraph' = 'Search-AzGraph' }
    $missingModules = @(foreach ($module in $requiredCommands.Keys) {
            if (-not (Get-Command -Name $requiredCommands[$module] -ErrorAction SilentlyContinue)) { $module }
        })
    if ($missingModules.Count -gt 0) { throw (Get-SnapshotMessage 'AzModuleMissing' ($missingModules -join ', ')) }

    $context = Get-AzContext
    if (-not $context -or -not $context.Account) {
        if (-not $Interactive) { throw (Get-SnapshotMessage 'NotConnected') }
        # Connect-AzAccount supports ShouldProcess: under -WhatIf it would not sign in
        Connect-AzAccount -WhatIf:$false -Confirm:$false -ErrorAction Stop -WarningAction SilentlyContinue | Out-Null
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
