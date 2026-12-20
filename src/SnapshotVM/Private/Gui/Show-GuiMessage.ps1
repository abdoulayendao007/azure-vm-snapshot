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
    $owner = $null
    if ($script:Gui -and $script:Gui.Window -and $script:Gui.Window.IsVisible) { $owner = $script:Gui.Window }
    $answer = if ($owner) { [Windows.MessageBox]::Show($owner, $Text, 'SnapshotVM', $buttons, $image, $default) }
    else { [Windows.MessageBox]::Show($Text, 'SnapshotVM', $buttons, $image, $default) }
    return ($answer -eq [Windows.MessageBoxResult]::Yes -or $answer -eq [Windows.MessageBoxResult]::OK)
}
