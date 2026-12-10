function Format-VmCandidate {
    <#
    .SYNOPSIS
        Builds the two lines that describe a VM in the search results.
    .DESCRIPTION
        Line 1: name, resource group, subscription, power state, size, OS, number of disks,
        and the environment when detection is enabled. Line 2: the VM tags sorted by name,
        the first 3 only, so that two VMs with close names are easy to tell apart.
    .OUTPUTS
        [string[]] with two lines.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory = $true)]$Vm,
        [Parameter(Mandatory = $true)][hashtable]$Config
    )

    $maxTags = 3
    $parts = @($Vm.Name, $Vm.ResourceGroup, $Vm.SubscriptionName, $Vm.PowerState, $Vm.VmSize, $Vm.OsType, (Get-SnapshotMessage 'VmListDisks' $Vm.DiskCount))
    $environment = Get-VmEnvironment -VmName $Vm.Name -Config $Config
    if ($environment) { $parts += $environment }
    $first = '  ' + (@($parts | Where-Object { -not [string]::IsNullOrEmpty([string]$_) }) -join '  ')

    $tags = $Vm.Tags
    $names = @(if ($tags) { $tags.Keys | Sort-Object })
    if ($names.Count -eq 0) {
        $tagText = Get-SnapshotMessage 'VmListNoTag'
    }
    else {
        $tagText = (@($names | Select-Object -First $maxTags | ForEach-Object { '{0}={1}' -f $_, $tags[$_] }) -join '; ')
        if ($names.Count -gt $maxTags) { $tagText += ' (+{0})' -f ($names.Count - $maxTags) }
    }
    $second = '      ' + (Get-SnapshotMessage 'VmListTags' $tagText)
    return @($first, $second)
}