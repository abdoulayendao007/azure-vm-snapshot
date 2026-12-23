function Get-SnapshotTagField {
    <#
    .SYNOPSIS
        Builds the tag fields of the window from a plan of New-SnapshotPlan.
    .DESCRIPTION
        One field per tag, sorted by name. Kind: VmCopied (tag copied from the VM, with a Keep box),
        Input (value to type: prompt rule, or VM tag missing with IfMissing = Prompt) or ReadOnly
        (computed, fixed, default or set by a rule from the VM). Required inputs without value and
        prompt rules without value are listed too, with an empty value.
    .PARAMETER RemovedTag
        VM tags the user unticked: they stay in the list, with Keep = $false.
    .OUTPUTS
        [pscustomobject] Name, Value, Origin, Kind, Required, Keep.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Plan,
        [Parameter(Mandatory = $true)][hashtable]$Config,
        [string[]]$RemovedTag = @()
    )

    $inputRules = @{}
    foreach ($rule in @($Config.Tags.Rules)) {
        $isInput = ($rule.Source -eq 'Prompt') -or ($rule.Source -eq 'Vm' -and $rule.IfMissing -eq 'Prompt')
        if (-not $isInput) { continue }
        $required = if ($rule.Source -eq 'Prompt') { ($null -eq $rule.Required) -or [bool]$rule.Required } else { $true }
        $inputRules[[string]$rule.Name] = $required
    }

    $fromVm = @($Plan.FromVm)
    $fields = @{}
    foreach ($name in @($Plan.Tags.Keys)) {
        $source = [string]$Plan.Sources[$name]
        $isCopied = @($fromVm | Where-Object { $_ -ieq $name }).Count -gt 0
        $kind = if ($source -eq 'Vm' -and $isCopied) { 'VmCopied' } elseif ($source -ne 'Vm' -and $inputRules.ContainsKey([string]$name)) { 'Input' } else { 'ReadOnly' }
        $required = ($kind -eq 'Input') -and [bool]$inputRules[[string]$name]
        $fields[[string]$name] = New-SnapshotTagField -Name $name -Value $Plan.Tags[$name] -Source $source -Kind $kind -Required $required -Keep $true
    }
    foreach ($name in @($inputRules.Keys)) {
        if ($fields.ContainsKey($name)) { continue }
        $fields[$name] = New-SnapshotTagField -Name $name -Value '' -Source 'Prompt' -Kind 'Input' -Required ([bool]$inputRules[$name]) -Keep $true
    }
    foreach ($removed in @($RemovedTag)) {
        $vmName = @($Plan.Vm.Tags.Keys | Where-Object { [string]$_ -ieq $removed } | Select-Object -First 1)
        if ($vmName.Count -eq 0 -or $fields.ContainsKey([string]$vmName[0])) { continue }
        $fields[[string]$vmName[0]] = New-SnapshotTagField -Name $vmName[0] -Value $Plan.Vm.Tags[$vmName[0]] -Source 'Vm' -Kind 'VmCopied' -Required $false -Keep $false
    }

    foreach ($name in @($fields.Keys | Sort-Object)) { $fields[$name] }
}

function New-SnapshotTagField {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Only builds an object in memory.')]
    param($Name, $Value, [string]$Source, [string]$Kind, [bool]$Required, [bool]$Keep)

    $originKey = switch ($Source) {
        'Vm' { 'GuiOriginVm' }
        'Fixed' { 'GuiOriginFixed' }
        'Computed' { 'GuiOriginComputed' }
        'Default' { 'GuiOriginDefault' }
        default { 'GuiOriginTyped' }
    }
    [pscustomobject]@{
        Name     = [string]$Name
        Value    = [string]$Value
        Origin   = [string](Get-SnapshotMessage $originKey)
        Kind     = $Kind
        Required = $Required
        Keep     = $Keep
    }
}
