function New-SnapshotPlan {
    <#
    .SYNOPSIS
        Prepares the snapshots of one VM: disks, names, tags, type and expiry date, without creating anything.
    .DESCRIPTION
        Shared by Invoke-SnapshotVM and Show-SnapshotVM. Writes nothing on screen and asks nothing:
        the prompt values come from -PromptValues or -PromptCallback. The caller has already switched
        the Az context to the subscription of the VM.
    .PARAMETER RemoveTag
        Tags copied from the VM to leave out (the tags the user unticked or removed by number).
    .OUTPUTS
        [pscustomobject] Vm, Disks, Items (Disk, Name, Error), Tags, Sources, FromVm, Missing, TargetGroup,
        Type (TypeFull, TypeIncremental or TypeMixed), Expiry and ToCreate.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Only builds an object in memory.')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Vm,
        [Parameter(Mandatory = $true)][hashtable]$Config,
        [Parameter(Mandatory = $true)][pscustomobject]$Session,
        [Parameter(Mandatory = $true)][datetime]$Date,
        [hashtable]$PromptValues = @{},
        [scriptblock]$PromptCallback,
        [string[]]$ExcludeTag = @(),
        [string[]]$RemoveTag = @()
    )

    $disks = @(Get-VmDiskList -Vm $Vm)

    $tagParameters = @{ Vm = $Vm; Config = $Config; Date = $Date; PromptValues = $PromptValues; AccountId = [string]$Session.AccountId; ExcludeTag = $ExcludeTag }
    if ($PromptCallback) { $tagParameters.PromptCallback = $PromptCallback }
    $tagResult = Resolve-SnapshotTags @tagParameters
    $tags = $tagResult.Tags
    $sources = $tagResult.Sources
    $fromVm = New-Object -TypeName 'System.Collections.Generic.List[string]'
    foreach ($name in @($tagResult.FromVm)) {
        $removed = @($RemoveTag | Where-Object { [string]$_ -ieq $name }).Count -gt 0
        if ($removed) { $tags.Remove($name); $sources.Remove($name) }
        else { $fromVm.Add($name) }
    }

    $targetGroup = if ($Config.Snapshot.TargetResourceGroup) { [string]$Config.Snapshot.TargetResourceGroup } else { [string]$Vm.ResourceGroup }

    # Names planned in this run count as taken: two disks of the same name get two names
    $planned = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
    # The snapshots of the target group are read once, the first time a name is checked
    $existing = @{ Names = $null }
    $isTaken = {
        param($Candidate)
        if ($planned.Contains($Candidate)) { return $true }
        if ($null -eq $existing.Names) { $existing.Names = Get-ExistingSnapshotName -ResourceGroupName $targetGroup }
        $existing.Names.Contains($Candidate)
    }
    $items = foreach ($disk in $disks) {
        $item = [pscustomobject]@{ Disk = $disk; Name = $null; Error = $null }
        if (-not $disk.Skip) {
            try {
                $item.Name = Get-SnapshotName -DiskName $disk.Name -VmName $Vm.Name -Config $Config -Date $Date -Exists $isTaken
                $null = $planned.Add($item.Name)
            }
            catch { $item.Error = [string]$_.Exception.Message }
        }
        $item
    }
    $items = @($items)

    $forced = @($items | Where-Object { $_.Name -and $_.Disk.ForceIncremental }).Count -gt 0
    $type = if ($Config.Snapshot.Incremental) { 'TypeIncremental' } elseif ($forced) { 'TypeMixed' } else { 'TypeFull' }

    [pscustomobject]@{
        Vm          = $Vm
        Disks       = $disks
        Items       = $items
        Tags        = $tags
        Sources     = $sources
        FromVm      = [string[]]$fromVm.ToArray()
        Missing     = [string[]]@($tagResult.Missing)
        TargetGroup = $targetGroup
        Type        = $type
        Expiry      = $Date.AddDays($Config.Snapshot.RetentionDays).ToString($Config.Snapshot.DateFormat, [Globalization.CultureInfo]::InvariantCulture)
        ToCreate    = @($items | Where-Object { $_.Name }).Count
    }
}
