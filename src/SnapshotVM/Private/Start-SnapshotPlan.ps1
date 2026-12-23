function Start-SnapshotPlan {
    <#
    .SYNOPSIS
        Launches the snapshots of a plan from New-SnapshotPlan, one background job per disk.
    .DESCRIPTION
        Shared by Invoke-SnapshotVM and Show-SnapshotVM. Skipped disks and naming errors become result
        lines at once; the jobs are collected later with Receive-SnapshotJob.
    .PARAMETER ShouldProcess
        Script block called with (Target, Action) that returns $true to create the snapshot. Without it, every disk is created.
    .OUTPUTS
        [pscustomobject] Launched (Job, Disk, SnapshotName) and Results (Skipped and Failed lines, same columns as Receive-SnapshotJob).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Creates in Azure, but the caller has already asked: ShouldProcess in the console, a Yes/No question in the window.')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Plan,
        [Parameter(Mandatory = $true)][hashtable]$Config,
        [scriptblock]$ShouldProcess
    )

    $culture = [Globalization.CultureInfo]::InvariantCulture
    $results = New-Object -TypeName 'System.Collections.Generic.List[object]'
    $launched = New-Object -TypeName 'System.Collections.Generic.List[object]'
    foreach ($item in @($Plan.Items)) {
        $disk = $item.Disk
        $line = [pscustomobject]@{
            VmName = [string]$Plan.Vm.Name; Subscription = [string]$Plan.Vm.SubscriptionName; ResourceGroup = [string]$Plan.TargetGroup
            Role = $disk.Role; Lun = $disk.Lun; DiskName = [string]$disk.Name; SnapshotName = [string]$item.Name; Status = 'Skipped'; Message = ''
            Timestamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss', $culture); SnapshotId = ''
        }
        if ($disk.Skip) { $line.Message = Get-SnapshotMessage $disk.SkipReason; $results.Add($line); continue }
        if ($item.Error) { $line.Status = 'Failed'; $line.Message = [string]$item.Error; $results.Add($line); continue }
        if ($ShouldProcess) {
            $target = '{0} ({1})' -f $item.Name, $Plan.TargetGroup
            if (-not (& $ShouldProcess $target (Get-SnapshotMessage 'ActionCreate' $disk.Name))) {
                $line.Message = Get-SnapshotMessage 'DiskRefused'
                $results.Add($line)
                continue
            }
        }
        try {
            $job = New-VmDiskSnapshot -Disk $disk -Name $item.Name -Tags $Plan.Tags -ResourceGroupName $Plan.TargetGroup -Config $Config
            $launched.Add([pscustomobject]@{ Job = $job; Disk = $disk; SnapshotName = [string]$item.Name })
        }
        catch {
            $line.Status = 'Failed'
            $line.Message = [string]$_.Exception.Message
            $results.Add($line)
        }
    }

    [pscustomobject]@{
        Launched = $launched.ToArray()
        Results  = $results.ToArray()
    }
}
