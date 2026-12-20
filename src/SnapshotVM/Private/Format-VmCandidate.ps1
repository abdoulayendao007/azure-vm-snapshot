function Format-VmCandidate {
    <#
    .SYNOPSIS
        Builds the block of lines that describes a VM in the search results.
    .DESCRIPTION
        The name highlighted, then the environment (when detection is enabled, in the color of
        Environment.Colors), the subscription with its ID, the resource group, the region, the size
        and OS, the disks, the power state and every tag, so that two VMs with close names are easy
        to tell apart.
    .OUTPUTS
        [pscustomobject] lines with Text, ForegroundColor and BackgroundColor ($null = console default).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)]$Vm,
        [Parameter(Mandatory = $true)][hashtable]$Config
    )

    $labels = [ordered]@{}
    foreach ($key in 'BlockEnvironment', 'BlockSubscription', 'BlockResourceGroup', 'BlockRegion', 'BlockSizeOs', 'BlockDisks', 'BlockState', 'BlockTags') {
        $labels[$key] = Get-SnapshotMessage $key
    }
    $width = 1 + ((@($labels.Values) | Measure-Object -Property Length -Maximum).Maximum)
    $line = {
        param([string]$Key, [string]$Value, [string]$Color)
        [pscustomobject]@{ Text = ('   {0} : {1}' -f $labels[$Key].PadRight($width - 1), $Value); ForegroundColor = $Color; BackgroundColor = $null }
    }

    [pscustomobject]@{ Text = " $($Vm.Name) "; ForegroundColor = 'White'; BackgroundColor = 'DarkBlue' }

    $environment = Get-VmEnvironment -VmName $Vm.Name -Config $Config
    if ($environment) {
        $color = 'Gray'
        if ($Config.Environment.Colors -is [hashtable] -and $Config.Environment.Colors.ContainsKey($environment)) { $color = [string]$Config.Environment.Colors[$environment] }
        & $line 'BlockEnvironment' $environment $color
    }

    $state = if ($Vm.PowerState) { [string]$Vm.PowerState } else { '-' }
    $dataDisks = [Math]::Max(0, [int]$Vm.DiskCount - 1)
    & $line 'BlockSubscription' ('{0} ({1})' -f $Vm.SubscriptionName, $Vm.SubscriptionId) $null
    & $line 'BlockResourceGroup' $Vm.ResourceGroup $null
    & $line 'BlockRegion' $Vm.Location $null
    & $line 'BlockSizeOs' ('{0} / {1}' -f $Vm.VmSize, $Vm.OsType) $null
    & $line 'BlockDisks' (Get-SnapshotMessage 'DisksValue' $dataDisks) $null
    & $line 'BlockState' $state $null

    $tags = $Vm.Tags
    $names = @(if ($tags) { $tags.Keys | Sort-Object })
    $tagText = if ($names.Count -eq 0) { Get-SnapshotMessage 'VmListNoTag' } else { (@($names | ForEach-Object { '{0}={1}' -f $_, $tags[$_] }) -join '; ') }
    & $line 'BlockTags' $tagText $null
}