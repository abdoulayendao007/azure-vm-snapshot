function Receive-SnapshotJob {
    <#
    .SYNOPSIS
        Waits for the snapshot jobs and turns each one into a result line.
    .DESCRIPTION
        A failed job never stops the others. Every job is removed, whatever its outcome.
    .PARAMETER Launched
        Items { Job; Disk; SnapshotName }, one per snapshot started.
    .OUTPUTS
        [pscustomobject] VmName, Subscription, ResourceGroup, Role, Lun, DiskName, SnapshotName, Status ('OK' or 'Failed'),
        Message, Timestamp (when the job was received, yyyy-MM-dd HH:mm:ss) and SnapshotId (empty on failure).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Launched,
        [Parameter(Mandatory = $true)][string]$VmName,
        [string]$Subscription,
        [string]$ResourceGroupName
    )

    foreach ($item in $Launched) {
        $status = 'OK'
        $message = ''
        $snapshotId = ''
        try {
            $null = Wait-Job -Job $item.Job
            $output = @(Receive-Job -Job $item.Job -ErrorAction Stop)
            $state = [string]$item.Job.State
            if ($state -ne 'Completed') {
                $status = 'Failed'
                $reason = $item.Job.JobStateInfo.Reason
                $message = if ($reason) { [string]$reason.Message } else { Get-SnapshotMessage 'JobState' $state }
            }
            else {
                # New-AzSnapshot returns the snapshot: its ID finds it again for sure
                $created = @($output | Where-Object { $_ -and $_.PSObject.Properties['Id'] -and $_.Id }) | Select-Object -First 1
                if ($created) { $snapshotId = [string]$created.Id }
            }
        }
        catch {
            $status = 'Failed'
            $message = [string]$_.Exception.Message
        }
        finally {
            Remove-Job -Job $item.Job -Force -ErrorAction SilentlyContinue
        }

        [pscustomobject]@{
            VmName        = $VmName
            Subscription  = $Subscription
            ResourceGroup = $ResourceGroupName
            Role          = $item.Disk.Role
            Lun           = $item.Disk.Lun
            DiskName      = [string]$item.Disk.Name
            SnapshotName  = [string]$item.SnapshotName
            Status        = $status
            Message       = $message
            # Fixed format and Gregorian digits, whatever the culture of Windows
            Timestamp     = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss', [cultureinfo]::InvariantCulture)
            SnapshotId    = $snapshotId
        }
    }
}
