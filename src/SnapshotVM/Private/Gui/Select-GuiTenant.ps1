function Get-GuiTenantItem {
    <#
    .SYNOPSIS
        Labels of the tenants offered in the tenant dialog, the current one marked.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Tenants,
        [string]$CurrentTenantId
    )

    foreach ($tenant in $Tenants) {
        $label = Get-TenantLabel -Tenant $tenant
        if ($CurrentTenantId -and [string]$tenant.Id -eq $CurrentTenantId) { $label = '{0} {1}' -f $label, (Get-SnapshotMessage 'TenantCurrent') }
        $label
    }
}

function Select-GuiTenant {
    <#
    .SYNOPSIS
        Asks which tenant to use, in a dialog. Used as the -ChooseTenant of Initialize-AzSession.
    .OUTPUTS
        The ID of the chosen tenant, 'Account' for another account, or $null when cancelled.
    #>
    [CmdletBinding()]
    param(
        [string]$Message,
        [AllowEmptyCollection()][object[]]$Tenants = @(),
        [string]$CurrentTenantId
    )

    $dialog = [Windows.Markup.XamlReader]::Parse((Get-SnapshotXaml -Name 'TenantDialog'))
    if ($script:Gui -and $script:Gui.Window -and $script:Gui.Window.IsVisible) { $dialog.Owner = $script:Gui.Window }
    $list = $dialog.FindName('ListTenants')
    $dialog.FindName('TxtMessage').Text = $Message
    foreach ($label in @(Get-GuiTenantItem -Tenants $Tenants -CurrentTenantId $CurrentTenantId)) { $null = $list.Items.Add($label) }
    if ($list.Items.Count -gt 0) { $list.SelectedIndex = 0 }

    # A closure runs in its own module: the choice goes through a table it shares with this function
    $state = @{ Choice = $null }
    $dialog.FindName('BtnOk').Add_Click({
            if ($list.SelectedIndex -ge 0) { $state.Choice = [string]$Tenants[$list.SelectedIndex].Id }
            $dialog.DialogResult = $true
        }.GetNewClosure())
    $dialog.FindName('BtnOtherAccount').Add_Click({
            $state.Choice = 'Account'
            $dialog.DialogResult = $true
        }.GetNewClosure())
    $null = $dialog.ShowDialog()
    return $state.Choice
}
