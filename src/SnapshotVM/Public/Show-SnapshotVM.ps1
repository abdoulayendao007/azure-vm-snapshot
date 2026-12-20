function Show-SnapshotVM {
    <#
    .SYNOPSIS
        Opens the SnapshotVM window: search a VM, check its disks and tags, and snapshot every disk in a few clicks.
    .DESCRIPTION
        The window does what Invoke-SnapshotVM does in interactive mode, with the same settings file
        and the same code. It signs in through the browser when it opens, lists the subscriptions
        (all ticked), searches the VMs by a part of their name, shows the disks with the planned
        snapshot names and the tags (required values in red), asks before creating anything (No by
        default), then shows the results and writes the CSV report.
        Windows only (WPF), in an STA PowerShell: Windows PowerShell 5.1 and PowerShell 7 are STA by default.
    .PARAMETER TenantId
        Tenant to sign in to (ID or domain), as for Invoke-SnapshotVM.
    .PARAMETER ConfigPath
        Settings file (.psd1). Without it: SNAPSHOTVM_CONFIG, then Documents\SnapshotVM\settings.psd1, then the defaults.
    .EXAMPLE
        Show-SnapshotVM
    .EXAMPLE
        Show-SnapshotVM -TenantId contoso.example.com -ConfigPath "$HOME\Documents\SnapshotVM\team.psd1"
    #>
    [CmdletBinding()]
    param(
        [string]$TenantId,
        [string]$ConfigPath
    )

    $reason = Get-GuiUnsupportedReason
    if ($reason) {
        $record = New-Object -TypeName System.Management.Automation.ErrorRecord -ArgumentList (New-Object -TypeName System.PlatformNotSupportedException -ArgumentList (Get-SnapshotMessage $reason)), 'SnapshotVMWindowUnsupported', ([System.Management.Automation.ErrorCategory]::NotImplemented), $null
        $PSCmdlet.ThrowTerminatingError($record)
    }

    # -Verbose shows each step of the window (handlers run outside this call, they read this flag)
    $script:GuiVerbose = $VerbosePreference.ToString()
    try {
        $config = Get-SnapshotConfig -ConfigPath $ConfigPath
        $window = New-SnapshotWindow -Config $config -TenantId $TenantId
        # Signs in once the window is drawn, so that the user sees what is happening
        $window.Add_ContentRendered({ Invoke-GuiSafe { Connect-GuiSession } })
        $null = $window.ShowDialog()
    }
    finally { $script:GuiVerbose = $null }
}
