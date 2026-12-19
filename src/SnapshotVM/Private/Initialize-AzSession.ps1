function Initialize-AzSession {
    <#
    .SYNOPSIS
        Checks the Azure connection and lists the enabled subscriptions of the current tenant.
    .DESCRIPTION
        Without an Azure context, or on another tenant than -TenantId, connects only with -Interactive; otherwise asks the user to
        run Connect-AzAccount, so that a script never opens a sign-in window by surprise.
        When the tenant of the connection has no enabled subscription (a saved connection can point to any tenant of the
        account), -ChooseTenant is called with the message and the other tenants of the account; it returns a tenant ID,
        'Account' for another account, or nothing to quit. Without it, the error names those tenants and -TenantId.
        First checks that the Az commands exist (Get-Command is instant), so that a module
        loaded without its manifest gives a clear message instead of "command not recognized".
    .PARAMETER ChooseTenant
        Asks the user what to do when the tenant has no enabled subscription. No console read here: the console and the
        window each give their own.
    .OUTPUTS
        [pscustomobject] AccountId, TenantId, TenantName, Context, Subscriptions ([hashtable] id to name);
        nothing when the user quits in -ChooseTenant.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [switch]$Interactive,
        [string]$TenantId,
        [scriptblock]$ChooseTenant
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
        $context = Connect-AzSession -TenantId $TenantId
    }

    while ($true) {
        $accountId = [string]$context.Account.Id
        $currentTenant = [string]$context.Tenant.Id

        $subscriptions = @{}
        foreach ($subscription in @(Get-AzSubscription -TenantId $currentTenant -ErrorAction Stop -WarningAction SilentlyContinue)) {
            if ([string]$subscription.State -eq 'Enabled') { $subscriptions[[string]$subscription.Id] = [string]$subscription.Name }
        }
        if ($subscriptions.Count -gt 0) { break }

        # A saved connection can point to a tenant without subscription: offer the other tenants of the account
        $tenants = @()
        try { $tenants = @(Get-AzTenant -ErrorAction Stop -WarningAction SilentlyContinue) }
        catch { Write-Verbose $_.Exception.Message }
        $current = @($tenants | Where-Object { [string]$_.Id -eq $currentTenant }) | Select-Object -First 1
        $currentLabel = if ($current) { Get-TenantLabel -Tenant $current } else { $currentTenant }
        $others = @($tenants | Where-Object { [string]$_.Id -and [string]$_.Id -ne $currentTenant })
        $message = Get-SnapshotMessage 'NoSubscription' $accountId $currentLabel

        if (-not $Interactive -or -not $ChooseTenant) {
            if ($others.Count -gt 0) {
                $list = (@($others | ForEach-Object { '{0} ({1})' -f (Get-TenantLabel -Tenant $_), $_.Id })) -join '; '
                throw ('{0} {1}' -f $message, (Get-SnapshotMessage 'NoSubscriptionTenants' $list))
            }
            throw ('{0} {1}' -f $message, (Get-SnapshotMessage 'NoSubscriptionOtherAccount'))
        }

        $choice = & $ChooseTenant $message $others
        if (-not $choice) { return }
        if ([string]$choice -eq 'Account') { $context = Connect-AzSession }
        else { $context = Connect-AzSession -TenantId ([string]$choice) }
    }

    $tenantName = $currentTenant
    try {
        $tenant = @(Get-AzTenant -TenantId $currentTenant -ErrorAction Stop -WarningAction SilentlyContinue) | Select-Object -First 1
        if ($tenant) { $tenantName = Get-TenantLabel -Tenant $tenant }
    }
    catch { Write-Verbose $_.Exception.Message }

    return [pscustomobject]@{
        AccountId     = $accountId
        TenantId      = $currentTenant
        TenantName    = $tenantName
        Context       = $context
        Subscriptions = $subscriptions
    }
}

function Connect-AzSession {
    # Signs in (in the browser, see Disable-AzLoginPrompt) and returns the new context
    param([string]$TenantId)
    Disable-AzLoginPrompt
    # Connect-AzAccount supports ShouldProcess: under -WhatIf it would not sign in
    if ($TenantId) { Connect-AzAccount -Tenant $TenantId -WhatIf:$false -Confirm:$false -ErrorAction Stop -WarningAction SilentlyContinue | Out-Null }
    else { Connect-AzAccount -WhatIf:$false -Confirm:$false -ErrorAction Stop -WarningAction SilentlyContinue | Out-Null }
    $context = Get-AzContext
    if (-not $context -or -not $context.Account) { throw (Get-SnapshotMessage 'NotConnected') }
    $context
}

function Get-TenantLabel {
    # "Name (domain)", or what is known of it
    param($Tenant)
    $name = [string]$Tenant.Name
    $domain = [string]$Tenant.DefaultDomain
    if ($name -and $domain) { return '{0} ({1})' -f $name, $domain }
    if ($name) { return $name }
    if ($domain) { return $domain }
    [string]$Tenant.Id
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
