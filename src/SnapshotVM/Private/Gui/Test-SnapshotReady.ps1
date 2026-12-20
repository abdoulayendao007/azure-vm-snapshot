function Test-SnapshotReady {
    <#
    .SYNOPSIS
        Tells whether the snapshots of the selected VM can be created, and why not.
    .OUTPUTS
        [pscustomobject] CanCreate, Missing (required inputs left empty), TagCount (kept tags with a value)
        and Reason (translated, empty when ready).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Plan,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Fields
    )

    $azureTagLimit = 50
    $missing = [string[]]@($Fields | Where-Object { $_.Kind -eq 'Input' -and $_.Required -and [string]::IsNullOrWhiteSpace([string]$_.Value) } | ForEach-Object { [string]$_.Name })
    $tagCount = @($Fields | Where-Object { $_.Keep -and -not [string]::IsNullOrWhiteSpace([string]$_.Value) }).Count

    $reason = ''
    if ([int]$Plan.ToCreate -lt 1) { $reason = Get-SnapshotMessage 'GuiReasonNoDisk' }
    elseif ($missing.Count -gt 0) { $reason = Get-SnapshotMessage 'GuiReasonMissing' ($missing -join ', ') }
    elseif ($tagCount -gt $azureTagLimit) { $reason = Get-SnapshotMessage 'GuiReasonTagLimit' $tagCount $azureTagLimit ($tagCount - $azureTagLimit) }

    [pscustomobject]@{
        CanCreate = ($reason -eq '')
        Missing   = $missing
        TagCount  = $tagCount
        Reason    = [string]$reason
    }
}
