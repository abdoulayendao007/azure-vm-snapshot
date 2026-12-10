function Receive-SnapshotJob {
    <#
    .SYNOPSIS
        Waits for the snapshot jobs and turns each one into a result line.
    .DESCRIPTION
        A failed job never stops the others. Every job is removed, whatever its outcome.
    .PARAMETER Launched
        Items { Job; Disk; SnapshotName }, one per snapshot started.
    .OUTPUTS
        [pscustomobject] VmName, Role, Lun, DiskName, SnapshotName, Status ('OK' or 'Failed'), Message.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Launched,
        [Parameter(Mandatory = $true)][string]$VmName
    )

    foreach ($item in $Launched) {
        $status = 'OK'
        $message = ''
        try {
            $null = Wait-Job -Job $item.Job
            $null = Receive-Job -Job $item.Job -ErrorAction Stop
            $state = [string]$item.Job.State
            if ($state -ne 'Completed') {
                $status = 'Failed'
                $reason = $item.Job.JobStateInfo.Reason
                $message = if ($reason) { [string]$reason.Message } else { Get-SnapshotMessage 'JobState' $state }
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
            VmName       = $VmName
            Role         = $item.Disk.Role
            Lun          = $item.Disk.Lun
            DiskName     = [string]$item.Disk.Name
            SnapshotName = [string]$item.SnapshotName
            Status       = $status
            Message      = $message
        }
    }
}
