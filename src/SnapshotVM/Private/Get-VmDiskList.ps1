function Get-VmDiskList {
    <#
    .SYNOPSIS
        Lists the disks of a VM, OS disk first, then the data disks in LUN order.
    .DESCRIPTION
        Each managed disk is read by its ID, so a disk in another resource group than the VM works.
        Disks that cannot be snapshotted are returned with Skip = $true and a SkipReason message key:
        an ephemeral OS disk (DiskEphemeral) or an unmanaged disk (DiskUnmanaged).
        Ultra and Premium SSD v2 disks only accept incremental snapshots: ForceIncremental = $true.
        The Az context must already target the subscription of the VM.
    .OUTPUTS
        [pscustomobject] Role ('OS' or 'Data'), Lun ('-' for the OS disk), Name, Id, ResourceGroup,
        Location, SizeGB, Sku, Skip, SkipReason, ForceIncremental.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Vm
    )

    $azVm = Get-AzVM -ResourceGroupName $Vm.ResourceGroup -Name $Vm.Name -ErrorAction Stop
    $osDisk = $azVm.StorageProfile.OsDisk

    if ($osDisk.DiffDiskSettings) {
        New-SkippedDiskRecord -Role 'OS' -Lun '-' -Name $osDisk.Name -Reason 'DiskEphemeral'
    }
    elseif (-not $osDisk.ManagedDisk) {
        New-SkippedDiskRecord -Role 'OS' -Lun '-' -Name $osDisk.Name -Reason 'DiskUnmanaged'
    }
    else {
        Get-ManagedDiskRecord -Role 'OS' -Lun '-' -DiskId $osDisk.ManagedDisk.Id
    }

    foreach ($dataDisk in @($azVm.StorageProfile.DataDisks | Where-Object { $null -ne $_ } | Sort-Object -Property Lun)) {
        if ($dataDisk.ManagedDisk) {
            Get-ManagedDiskRecord -Role 'Data' -Lun $dataDisk.Lun -DiskId $dataDisk.ManagedDisk.Id
        }
        else {
            New-SkippedDiskRecord -Role 'Data' -Lun $dataDisk.Lun -Name $dataDisk.Name -Reason 'DiskUnmanaged'
        }
    }
}

function Get-ManagedDiskRecord {
    param([string]$Role, $Lun, [string]$DiskId)

    $resourceGroup = Get-ResourceIdPart -ResourceId $DiskId -Key 'resourceGroups'
    $diskName = Get-ResourceIdPart -ResourceId $DiskId -Key 'disks'
    $disk = Get-AzDisk -ResourceGroupName $resourceGroup -DiskName $diskName -ErrorAction Stop
    $sku = [string]$disk.Sku.Name

    [pscustomobject]@{
        Role             = $Role
        Lun              = $Lun
        Name             = [string]$disk.Name
        Id               = [string]$disk.Id
        ResourceGroup    = $resourceGroup
        Location         = [string]$disk.Location
        SizeGB           = $disk.DiskSizeGB
        Sku              = $sku
        Skip             = $false
        SkipReason       = $null
        ForceIncremental = $sku -in @('UltraSSD_LRS', 'PremiumV2_LRS')
    }
}

function New-SkippedDiskRecord {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Only builds an object in memory.')]
    param([string]$Role, $Lun, [string]$Name, [string]$Reason)

    [pscustomobject]@{
        Role             = $Role
        Lun              = $Lun
        Name             = $Name
        Id               = $null
        ResourceGroup    = $null
        Location         = $null
        SizeGB           = $null
        Sku              = $null
        Skip             = $true
        SkipReason       = $Reason
        ForceIncremental = $false
    }
}

function Get-ResourceIdPart {
    # Value that follows a segment of an Azure resource ID, for example 'resourceGroups' or 'disks'
    param([string]$ResourceId, [string]$Key)

    $parts = $ResourceId -split '/'
    for ($i = 0; $i -lt $parts.Count - 1; $i++) {
        if ($parts[$i] -ieq $Key) { return $parts[$i + 1] }
    }
    return $null
}
