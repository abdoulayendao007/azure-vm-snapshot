function Show-GuiMessage {
    <#
    .SYNOPSIS
        Shows a message box over the window. The only place that calls MessageBox, so that tests can replace it.
    .PARAMETER YesNo
        Asks a question; the default answer is No.
    .OUTPUTS
        [bool] $true for OK or Yes.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [ValidateSet('Information', 'Warning', 'Error', 'Question')][string]$Icon = 'Information',
        [switch]$YesNo
    )

    $buttons = if ($YesNo) { [Windows.MessageBoxButton]::YesNo } else { [Windows.MessageBoxButton]::OK }
    $default = if ($YesNo) { [Windows.MessageBoxResult]::No } else { [Windows.MessageBoxResult]::OK }
    $image = [Windows.MessageBoxImage]$Icon
    $owner = Get-GuiMessageOwner
    if ($owner) { $null = $owner.Activate() }
    $answer = if ($owner) { [Windows.MessageBox]::Show($owner, $Text, 'SnapshotVM', $buttons, $image, $default) }
    else { [Windows.MessageBox]::Show($Text, 'SnapshotVM', $buttons, $image, $default) }
    return ($answer -eq [Windows.MessageBoxResult]::Yes -or $answer -eq [Windows.MessageBoxResult]::OK)
}

function Get-GuiMessageOwner {
    # The window owns every message box as soon as it exists on screen (it has a handle), shown or not
    # yet active: an owned box always stays in front of it and never hides behind it
    if (-not ($script:Gui -and $script:Gui.Window)) { return $null }
    $handle = (New-Object -TypeName Windows.Interop.WindowInteropHelper -ArgumentList $script:Gui.Window).Handle
    if ($handle -ne [IntPtr]::Zero) { return $script:Gui.Window }
    return $null
}
