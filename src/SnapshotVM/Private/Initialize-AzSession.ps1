function Initialize-AzSession {
    <#
    .SYNOPSIS
        Checks the Azure connection and lists the enabled subscriptions of the current tenant.
    .DESCRIPTION
        -TenantId is checked before any sign-in: a GUID (not the empty one) or a domain. When connected, a tenant of the
        account is reached with Set-AzContext, without any browser; a tenant that is not one of the account is explained,
        with the tenants it has, instead of opening a sign-in that Microsoft would refuse.
        Without an Azure context, a sign-in opens only with -Interactive or -Reconnect; otherwise the user is asked to run
        Connect-AzAccount, so that a script never opens a sign-in window by surprise.
        When the tenant of the connection has no enabled subscription (a saved connection can point to any tenant of the
        account), -ChooseTenant is called with the message and the other tenants of the account; it returns a tenant ID,
        'Account' for another account, or nothing to quit. Without it, the error names those tenants and -TenantId.
        A refused, cancelled or unfinished sign-in ends with a clear message.
        First checks that the Az commands exist (Get-Command is instant), so that a module
        loaded without its manifest gives a clear message instead of "command not recognized".
    .PARAMETER Reconnect
        Opens a new sign-in even when connected, for example to use another account. -TenantId is then not checked
        against the tenants of the current account.
    .PARAMETER UseDeviceCode
        Signs in with a device code instead of the browser. Never the default: see Connect-AzSession.
    .PARAMETER ChooseTenant
        Asks the user which tenant to use. Receives the message, the tenants to offer and the ID of the current tenant
        when it is among them. No console read here: the console and the window each give their own.
    .PARAMETER Notify
        Shows a message to the user before a sign-in, for example how to stop it.
    .PARAMETER OnWait
        Called during a browser sign-in with the seconds left; returns $true to cancel. See Invoke-AzSignIn.
    .OUTPUTS
        [pscustomobject] AccountId, TenantId, TenantName, Context, Subscriptions ([hashtable] id to name);
        nothing when the user quits in -ChooseTenant.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [switch]$Interactive,
        [string]$TenantId,
        [switch]$Reconnect,
        [switch]$UseDeviceCode,
        [scriptblock]$ChooseTenant,
        [scriptblock]$Notify,
        [scriptblock]$OnWait
    )

    $requiredCommands = [ordered]@{ 'Az.Accounts' = 'Get-AzContext'; 'Az.Compute' = 'New-AzSnapshot'; 'Az.ResourceGraph' = 'Search-AzGraph' }
    $missingModules = @(foreach ($module in $requiredCommands.Keys) {
            if (-not (Get-Command -Name $requiredCommands[$module] -ErrorAction SilentlyContinue)) { $module }
        })
    if ($missingModules.Count -gt 0) { throw (Get-SnapshotMessage 'AzModuleMissing' ($missingModules -join ', ')) }

    # Before any sign-in: Microsoft would refuse a wrong tenant, and the browser page would be left open
    if ($TenantId) { Test-TenantIdFormat -TenantId $TenantId }
    $signIn = @{ UseDeviceCode = $UseDeviceCode; Notify = $Notify; OnWait = $OnWait }

    $context = Get-AzContext
    $connected = $context -and $context.Account
    if ($Reconnect) {
        $context = Connect-AzSession -TenantId $TenantId @signIn
    }
    elseif (-not $connected) {
        if (-not $Interactive) {
            if ($TenantId) { throw (Get-SnapshotMessage 'NotConnectedTenant' $TenantId) }
            throw (Get-SnapshotMessage 'NotConnected')
        }
        $context = Connect-AzSession -TenantId $TenantId @signIn
    }
    elseif ($TenantId -and [string]$context.Tenant.Id -ne $TenantId) {
        # Is the tenant one of the account? Checked with the current connection, without any browser
        $tenants = @(Get-AccountTenant)
        $wanted = @($tenants | Where-Object { Test-TenantMatch -Tenant $_ -TenantId $TenantId }) | Select-Object -First 1
        if ($wanted) {
            if ([string]$wanted.Id -ne [string]$context.Tenant.Id) { $context = Switch-AzTenant -TenantId ([string]$wanted.Id) -Interactive:$Interactive -SignIn $signIn }
        }
        else {
            $message = Get-SnapshotMessage 'TenantNotFound' $TenantId ([string]$context.Account.Id)
            if (-not $Interactive -or -not $ChooseTenant) {
                $hint = Get-SnapshotMessage 'TenantReconnectHint' $TenantId
                if ($tenants.Count -gt 0) {
                    $list = (@($tenants | ForEach-Object { '{0} ({1})' -f (Get-TenantLabel -Tenant $_), $_.Id })) -join '; '
                    throw ('{0} {1} {2}' -f $message, (Get-SnapshotMessage 'NoSubscriptionTenants' $list), $hint)
                }
                throw ('{0} {1}' -f $message, $hint)
            }
            # All the tenants of the account, the current one included: it may be the only one, and choosing it goes on with it
            $choice = & $ChooseTenant $message $tenants ([string]$context.Tenant.Id)
            if (-not $choice) { return }
            if ([string]$choice -eq 'Account') { $context = Connect-AzSession @signIn }
            elseif ([string]$choice -ne [string]$context.Tenant.Id) { $context = Switch-AzTenant -TenantId ([string]$choice) -Interactive -SignIn $signIn }
        }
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
        $tenants = @(Get-AccountTenant)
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
        if ([string]$choice -eq 'Account') { $context = Connect-AzSession @signIn }
        else { $context = Switch-AzTenant -TenantId ([string]$choice) -Interactive -SignIn $signIn }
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

function Test-TenantIdFormat {
    # A tenant is a GUID (never the empty one) or a domain such as tenant.example.com
    param([string]$TenantId)
    $guid = [guid]::Empty
    if ($TenantId -match '^\{?[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}\}?$' -and [guid]::TryParse($TenantId, [ref]$guid)) {
        if ($guid -eq [guid]::Empty) { throw (Get-SnapshotMessage 'TenantIdEmpty' $TenantId) }
        return
    }
    if ($TenantId -match '^(?=.{4,253}$)([a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}$') { return }
    throw (Get-SnapshotMessage 'TenantIdInvalid' $TenantId)
}

function Test-TenantMatch {
    # The tenant by its ID, its default domain or one of its domains (case ignored)
    param($Tenant, [string]$TenantId)
    if ([string]$Tenant.Id -eq $TenantId -or [string]$Tenant.DefaultDomain -eq $TenantId) { return $true }
    return @(@($Tenant.Domains) | Where-Object { [string]$_ -eq $TenantId }).Count -gt 0
}

function Get-AccountTenant {
    # Tenants of the signed-in account; none when Az cannot list them
    try { @(Get-AzTenant -ErrorAction Stop -WarningAction SilentlyContinue) }
    catch { Write-Verbose $_.Exception.Message; @() }
}

function Switch-AzTenant {
    # A tenant of the same account is often reached without any browser; Azure may still ask for a sign-in (MFA)
    param([string]$TenantId, [switch]$Interactive, [hashtable]$SignIn)
    try {
        $null = Set-AzContext -Tenant $TenantId -Scope Process -WhatIf:$false -Confirm:$false -ErrorAction Stop -WarningAction SilentlyContinue
        $context = Get-AzContext
        if ($context -and $context.Account -and [string]$context.Tenant.Id -eq $TenantId) { return $context }
    }
    catch { Write-Verbose $_.Exception.Message }
    if (-not $Interactive) { throw (Get-SnapshotMessage 'NotConnectedTenant' $TenantId) }
    Connect-AzSession -TenantId $TenantId @SignIn
}

function Connect-AzSession {
    # Signs in and returns the new context. The browser by default; a device code only when asked, because a code
    # typed on a page someone else sent is the way device code phishing takes over an account.
    # A sign-in that fails, is cancelled or gets no answer leaves the previous connection in place.
    param([string]$TenantId, [switch]$UseDeviceCode, [scriptblock]$Notify, [scriptblock]$OnWait)
    $previous = Get-AzContext
    try { Invoke-AzSessionSignIn @PSBoundParameters }
    catch {
        $message = [string]$_.Exception.Message
        if ($previous -and $previous.Account -and (Restore-AzPreviousContext -Context $previous)) {
            $message = '{0} {1}' -f $message, (Get-SnapshotMessage 'SignInKept' ([string]$previous.Account.Id))
        }
        throw $message
    }
}

function Restore-AzPreviousContext {
    # Returns $true when the connection in use is the previous one, changed back if needed
    param([Parameter(Mandatory = $true)]$Context)
    try {
        $current = Get-AzContext
        $same = $current -and [string]$current.Account.Id -eq [string]$Context.Account.Id -and
            [string]$current.Tenant.Id -eq [string]$Context.Tenant.Id -and [string]$current.Subscription.Id -eq [string]$Context.Subscription.Id
        if (-not $same) { $null = Set-AzContext -Context $Context -Scope Process -WhatIf:$false -Confirm:$false -ErrorAction Stop }
        $true
    }
    catch { Write-Verbose $_.Exception.Message; $false }
}

function Invoke-AzSessionSignIn {
    param([string]$TenantId, [switch]$UseDeviceCode, [scriptblock]$Notify, [scriptblock]$OnWait)
    Disable-AzLoginPrompt
    $note = if ($UseDeviceCode) { Get-SnapshotMessage 'SignInDeviceCode' } else { Get-SnapshotMessage 'SignInBrowser' }
    if ($Notify) { & $Notify $note } else { Write-Verbose $note }

    # Connect-AzAccount supports ShouldProcess: under -WhatIf it would not sign in
    $parameters = @{ ErrorAction = 'Stop'; WarningAction = 'SilentlyContinue' }
    if ($TenantId) { $parameters.Tenant = $TenantId }
    if ($UseDeviceCode) {
        $parameters.UseDeviceAuthentication = $true
        # The code must stay visible: Az.Accounts shows it as a warning, and as information since 2.16.0
        $parameters.WarningAction = 'Continue'
        $parameters.InformationAction = 'Continue'
    }
    $reason = ''
    if ($UseDeviceCode) {
        # In the console, where Ctrl+C works: the code must be shown here, and Microsoft makes it expire by itself
        try { $null = Connect-AzAccount @parameters -WhatIf:$false -Confirm:$false }
        catch { $reason = [string]$_.Exception.Message }
    }
    else {
        $result = Invoke-AzSignIn -Parameters $parameters -OnWait $OnWait
        if ($result.Outcome -eq 'TimedOut') { throw (Get-SnapshotMessage 'SignInTimedOut' $script:SignInTimeoutSeconds) }
        if ($result.Outcome -eq 'Cancelled') { throw (Get-SnapshotMessage 'SignInCancelled') }
        $reason = $result.Failure
    }
    if ($reason) {        if ($UseDeviceCode -and $reason -match 'AADSTS53003|AADSTS530\d+|Conditional Access') { throw (Get-SnapshotMessage 'SignInBlockedPolicy' $reason) }
        throw (Get-SnapshotMessage 'SignInFailed' $reason)
    }

    $context = Get-AzContext
    if (-not $context -or -not $context.Account) { throw (Get-SnapshotMessage 'SignInFailed' (Get-SnapshotMessage 'NotConnected')) }
    # A sign-in can come back without error on another tenant: say so instead of working in the wrong one
    $guid = [guid]::Empty
    if ($TenantId -and [guid]::TryParse($TenantId, [ref]$guid) -and [string]$context.Tenant.Id -ne $guid.ToString()) {
        throw (Get-SnapshotMessage 'SignInNotDone' $TenantId ([string]$context.Tenant.Id))
    }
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
    # spin forever, and no subscription menu in the console after sign-in. Both settings exist since
    # Az.Accounts 3.0.0 (the minimum version); each one is still tried on its own, and a refusal never blocks the sign-in.
    try { $null = Update-AzConfig -EnableLoginByWam $false -Scope Process -WhatIf:$false -Confirm:$false -ErrorAction Stop -WarningAction SilentlyContinue }
    catch { Write-Verbose $_.Exception.Message }
    try { $null = Update-AzConfig -LoginExperienceV2 Off -Scope Process -WhatIf:$false -Confirm:$false -ErrorAction Stop -WarningAction SilentlyContinue }
    catch { Write-Verbose $_.Exception.Message }
}
