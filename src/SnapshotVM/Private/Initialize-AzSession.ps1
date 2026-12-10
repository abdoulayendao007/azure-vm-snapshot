function Initialize-AzSession {
    <#
    .SYNOPSIS
        Checks the Azure connection and lists the enabled subscriptions of the current tenant.
    .DESCRIPTION
        Without an Azure context, connects only with -Interactive; otherwise asks the user to
        run Connect-AzAccount, so that a script never opens a sign-in window by surprise.
        The Az modules are not checked here: the module manifest requires them.
    .OUTPUTS
        [pscustomobject] AccountId, TenantId, Context, Subscriptions ([hashtable] id to name).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [switch]$Interactive
    )

    $context = Get-AzContext
    if (-not $context -or -not $context.Account) {
        if (-not $Interactive) { throw (Get-SnapshotMessage 'NotConnected') }
        Connect-AzAccount -ErrorAction Stop -WarningAction SilentlyContinue | Out-Null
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
