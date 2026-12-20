function Get-GuiUnsupportedReason {
    <#
    .SYNOPSIS
        Message key that tells why the window cannot run here, or an empty string.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { return 'GuiWindowsOnly' }
    if ([Threading.Thread]::CurrentThread.ApartmentState -ne [Threading.ApartmentState]::STA) { return 'GuiNeedsSta' }
    return ''
}
