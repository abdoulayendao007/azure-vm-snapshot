function New-VmDiskSnapshot {
    <#
    .SYNOPSIS
        Starts the snapshot of one managed disk as a background job.
    .DESCRIPTION
        The snapshot copies the disk in its own region, with the network settings of the config
        (no network access and no public access by default). It is full unless the config asks for
        incremental or the disk type requires it (Ultra, Premium SSD v2).
        The tags are copied into a plain [hashtable] of [string] values: New-AzSnapshotConfig rejects
        an ordered table and a value wrapped in a PSObject, such as the output of Get-Date -Format.
    .OUTPUTS
        The job returned by New-AzSnapshot -AsJob.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Creates in Azure, but the caller has already asked: ShouldProcess in the console, a Yes/No question in the window.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Disk,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][System.Collections.IDictionary]$Tags,
        [Parameter(Mandatory = $true)][string]$ResourceGroupName,
        [Parameter(Mandatory = $true)][hashtable]$Config
    )

    $tagTable = @{}
    foreach ($key in $Tags.Keys) { $tagTable[[string]$key] = [string]$Tags[$key] }

    $settings = $Config.Snapshot
    $configParameters = @{
        SkuName             = [string]$settings.SkuName
        Location            = [string]$Disk.Location
        CreateOption        = 'Copy'
        SourceUri           = [string]$Disk.Id
        NetworkAccessPolicy = [string]$settings.NetworkAccessPolicy
        PublicNetworkAccess = [string]$settings.PublicNetworkAccess
        Tag                 = $tagTable
    }
    if ($settings.Incremental -or $Disk.ForceIncremental) { $configParameters.Incremental = $true }

    # Invoke-SnapshotVM has already asked (ShouldProcess). Without -Confirm:$false, these cmdlets would inherit
    # -Confirm and prompt again, the second time inside the background job, where the prompt blocks the job.
    $snapshotConfig = New-AzSnapshotConfig @configParameters -WhatIf:$false -Confirm:$false -ErrorAction Stop
    return New-AzSnapshot -ResourceGroupName $ResourceGroupName -SnapshotName $Name -Snapshot $snapshotConfig -AsJob -WhatIf:$false -Confirm:$false -ErrorAction Stop
}
