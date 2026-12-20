function ConvertTo-GuiVmRow {
    <#
    .SYNOPSIS
        Turns a VM found by Find-VmByName into a row of the grid of the window.
    .OUTPUTS
        [pscustomobject] Name, Environment, EnvironmentColor (#RRGGBB), Subscription, ResourceGroup, Region,
        SizeOs, Disks, State and Source (the VM record).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)]$Vm,
        [Parameter(Mandatory = $true)][hashtable]$Config
    )

    # Environment.Colors holds console colors: some have no WPF name (DarkYellow) or are unreadable on white (Yellow, White)
    $palette = @{
        Black = '#000000'; DarkBlue = '#00008B'; DarkGreen = '#006400'; DarkCyan = '#008B8B'; DarkRed = '#8B0000'; DarkMagenta = '#8B008B'
        DarkYellow = '#B8860B'; Gray = '#6B6B6B'; DarkGray = '#555555'; Blue = '#1F5FBF'; Green = '#1B7F3B'; Cyan = '#007C91'
        Red = '#C62828'; Magenta = '#AD1457'; Yellow = '#B58900'; White = '#333333'
    }
    $environment = if ($Config.Environment.Enabled) { Get-VmEnvironment -VmName $Vm.Name -Config $Config } else { '' }
    # Without detection by name, the window shows the environment tag of the VM (display only: no tag depends on it)
    $tagName = if ($Config.Environment.ContainsKey('VmTag')) { [string]$Config.Environment.VmTag } else { 'Environment' }
    if (-not $environment -and $tagName -and $Vm.Tags -is [System.Collections.IDictionary]) {
        $key = @($Vm.Tags.Keys | Where-Object { [string]$_ -ieq $tagName } | Select-Object -First 1)
        if ($key.Count -gt 0) { $environment = [string]$Vm.Tags[$key[0]] }
    }
    $color = '#333333'
    if ($environment -and $Config.Environment.Colors -is [hashtable] -and $Config.Environment.Colors.ContainsKey($environment)) {
        $name = [string]$Config.Environment.Colors[$environment]
        if ($palette.ContainsKey($name)) { $color = $palette[$name] }
    }

    [pscustomobject]@{
        Name             = [string]$Vm.Name
        Environment      = [string]$environment
        EnvironmentColor = $color
        Subscription     = [string]$Vm.SubscriptionName
        ResourceGroup    = [string]$Vm.ResourceGroup
        Region           = [string]$Vm.Location
        SizeOs           = '{0} / {1}' -f $Vm.VmSize, $Vm.OsType
        Disks            = Get-SnapshotMessage 'DisksValue' ([Math]::Max(0, [int]$Vm.DiskCount - 1))
        State            = $(if ($Vm.PowerState) { [string]$Vm.PowerState } else { '-' })
        Source           = $Vm
    }
}
