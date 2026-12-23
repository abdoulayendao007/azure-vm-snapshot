function Resolve-SnapshotTags {
    <#
    .SYNOPSIS
        Computes the snapshot tags from Tags.Rules.
    .DESCRIPTION
        Sources: Vm (tag read on the VM, case ignored), Fixed, Prompt, Computed.
        When a VM tag is missing or blank, IfMissing decides: Skip (default), Default, Computed or Prompt.
        -PromptValues (the -Tag of Invoke-SnapshotVM) always win: a key without a prompt rule adds the tag
        or overrides the value of its rule. Prompt values come, in order, from -PromptValues, the session cache (AskOncePerSession),
        -PromptCallback, then the rule default. A required value still missing is listed in Missing.
        With Tags.CopyAllVmTags, the other VM tags are copied too, except those matching
        Tags.ExcludeVmTags or -ExcludeTag (wildcards allowed, case ignored); the rules win.
        Every value is a real [string] and Tags is a plain [hashtable], as New-AzSnapshotConfig requires.
    .PARAMETER Vm
        VM record: Name, ResourceGroup, SubscriptionName, Location, Tags.
    .PARAMETER PromptCallback
        Script block called with (Name, Default) that returns the value typed by the user.
    .PARAMETER AccountId
        The connected Azure account, for the computed value Account.
    .PARAMETER ExcludeTag
        VM tags not to copy for this run, on top of Tags.ExcludeVmTags.
    .OUTPUTS
        [pscustomobject] with Tags ([hashtable]), Missing ([string[]]) and FromVm ([string[]]: the
        names in Tags copied from the VM and not set by a rule, which the user may remove) and Sources ([hashtable]: where
        each tag comes from: Vm, Fixed, Computed, Prompt, Default or Param).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Private function that handles the whole set at once.')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Vm,
        [Parameter(Mandatory = $true)][hashtable]$Config,
        [Parameter(Mandatory = $true)][datetime]$Date,
        [hashtable]$PromptValues = @{},
        [scriptblock]$PromptCallback,
        [string]$AccountId,
        [string[]]$ExcludeTag = @()
    )

    if ($null -eq $script:PromptCache) { $script:PromptCache = @{} }

    # Case-insensitive copy of the VM tags, without blank values
    $vmTags = @{}
    if ($null -ne $Vm.Tags) {
        foreach ($key in @($Vm.Tags.Keys)) {
            $value = [string]$Vm.Tags[$key]
            if (-not [string]::IsNullOrWhiteSpace($value)) { $vmTags[[string]$key] = $value }
        }
    }

    $tags = @{}
    $sources = @{}
    $fromVm = New-Object -TypeName 'System.Collections.Generic.List[string]'
    if ($Config.Tags.CopyAllVmTags) {
        $excluded = @(@($Config.Tags.ExcludeVmTags) + @($ExcludeTag) | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
        foreach ($key in $vmTags.Keys) {
            $isExcluded = $false
            foreach ($pattern in $excluded) { if ($key -like [string]$pattern) { $isExcluded = $true; break } }
            if ($isExcluded) { continue }
            $tags[$key] = $vmTags[$key]
            $sources[$key] = 'Vm'
            $fromVm.Add($key)
        }
    }

    $missing = New-Object -TypeName 'System.Collections.Generic.List[string]'
    foreach ($rule in @($Config.Tags.Rules)) {
        $name = [string]$rule.Name
        $value = $null
        $required = $false
        $source = [string]$rule.Source

        switch ($rule.Source) {
            'Fixed' { $value = $rule.Value }
            'Computed' { $value = Get-ComputedTagValue -Rule $rule -Vm $Vm -Config $Config -Date $Date -AccountId $AccountId }
            'Prompt' {
                $required = ($null -eq $rule.Required) -or $rule.Required
                $value = Get-PromptedTagValue -Rule $rule -PromptValues $PromptValues -PromptCallback $PromptCallback
            }
            'Vm' {
                $vmTagName = if ($rule.VmTag) { [string]$rule.VmTag } else { $name }
                if ($vmTags.ContainsKey($vmTagName)) { $value = $vmTags[$vmTagName] }
                else {
                    switch ($rule.IfMissing) {
                        'Default' { $value = $rule.Default; $source = 'Default' }
                        'Computed' { $value = Get-ComputedTagValue -Rule $rule -Vm $Vm -Config $Config -Date $Date -AccountId $AccountId ; $source = 'Computed' }
                        'Prompt' {
                            $required = $true
                            $value = Get-PromptedTagValue -Rule $rule -PromptValues $PromptValues -PromptCallback $PromptCallback
                            $source = 'Prompt'
                        }
                    }
                }
            }
        }

        if ([string]::IsNullOrWhiteSpace([string]$value)) {
            if ($required) { $missing.Add($name) }
            continue
        }

        # Remove first, so that the rule also sets the spelling of the tag name
        if ($source -eq 'Prompt') { $source = Get-PromptedTagSource -Rule $rule -Value ([string]$value) -PromptValues $PromptValues }
        foreach ($key in @($sources.Keys)) { if ($key -ieq $name) { $sources.Remove($key) } }
        $tags.Remove($name)
        foreach ($copied in @($fromVm)) { if ($copied -ieq $name) { $null = $fromVm.Remove($copied) } }
        $tags[$name] = [string]$value
        $sources[$name] = $source
    }

    # Values given explicitly (-Tag) win: a key without a prompt rule adds the tag or overrides the rule's value
    foreach ($key in @($PromptValues.Keys)) {
        $name = [string]$key
        $value = [string]$PromptValues[$key]
        if ([string]::IsNullOrWhiteSpace($value)) { continue }
        $value = $value.Trim()
        if ($name.Length -lt 1 -or $name.Length -gt 512 -or $name -match '[<>%&\\?/]') { throw (Get-SnapshotMessage 'ConfigTagName' $name) }
        if ($value.Length -gt 256) { throw (Get-SnapshotMessage 'ConfigTagValueLength' $name '-Tag') }
        # Keep the spelling of the rule when one exists
        $ruleName = @($Config.Tags.Rules | Where-Object { [string]$_.Name -ieq $name } | ForEach-Object { [string]$_.Name } | Select-Object -First 1)
        if ($ruleName.Count -gt 0) { $name = $ruleName[0] }
        foreach ($existing in @($sources.Keys)) { if ($existing -ieq $name) { $sources.Remove($existing) } }
        $tags.Remove($name)
        $tags[$name] = $value
        $sources[$name] = 'Param'
        foreach ($copied in @($fromVm)) { if ($copied -ieq $name) { $null = $fromVm.Remove($copied) } }
    }

    return [pscustomobject]@{
        Tags    = $tags
        Missing = [string[]]$missing.ToArray()
        FromVm  = [string[]]@($fromVm.ToArray() | Sort-Object)
        Sources = $sources
    }
}

function Get-ComputedTagValue {
    param($Rule, [pscustomobject]$Vm, [hashtable]$Config, [datetime]$Date, [string]$AccountId)

    $culture = [Globalization.CultureInfo]::InvariantCulture
    $value = switch ($Rule.Value) {
        'Today' { $Date.ToString($Config.Snapshot.DateFormat, $culture) }
        'Expiry' { $Date.AddDays($Config.Snapshot.RetentionDays).ToString($Config.Snapshot.DateFormat, $culture) }
        'Environment' {
            $environment = Get-VmEnvironment -VmName $Vm.Name -Config $Config
            if ($null -eq $environment) { [string]$Config.Environment.Default } else { $environment }
        }
        'Account' { [string]$AccountId }
        'Location' { [string]$Vm.Location }
        'VmName' { [string]$Vm.Name }
        'ResourceGroup' { [string]$Vm.ResourceGroup }
        'SubscriptionName' { [string]$Vm.SubscriptionName }
    }
    # Map gives a label to some values (for example a region name); Format applies to the others
    if ($Rule.Map -is [hashtable] -and -not [string]::IsNullOrEmpty($value) -and $Rule.Map.ContainsKey($value)) { return [string]$Rule.Map[$value] }
    if ($Rule.Format -and -not [string]::IsNullOrEmpty($value)) { $value = $Rule.Format -f $value }
    return [string]$value
}

function Get-PromptedTagValue {
    param($Rule, [hashtable]$PromptValues, [scriptblock]$PromptCallback)

    $name = [string]$Rule.Name
    $value = $null

    if ($PromptValues.ContainsKey($name) -and -not [string]::IsNullOrWhiteSpace([string]$PromptValues[$name])) {
        $value = [string]$PromptValues[$name]
    }
    elseif ($Rule.AskOncePerSession -and $script:PromptCache.ContainsKey($name)) {
        return $script:PromptCache[$name]
    }
    elseif ($PromptCallback) {
        $value = [string](& $PromptCallback $name ([string]$Rule.Default))
    }

    if ([string]::IsNullOrWhiteSpace($value)) {
        if ([string]::IsNullOrWhiteSpace([string]$Rule.Default)) { return $null }
        return [string]$Rule.Default
    }

    $value = $value.Trim()
    if ($Rule.AskOncePerSession) { $script:PromptCache[$name] = $value }
    return $value
}

function Clear-SnapshotPromptCache {
    <#
    .SYNOPSIS
        Forgets the values remembered for AskOncePerSession rules.
        With -Name, forgets only the value of that tag.
    #>
    [CmdletBinding()]
    param([string]$Name)
    if ($Name) { if ($script:PromptCache) { $script:PromptCache.Remove($Name) }; return }
    $script:PromptCache = @{}
}

function Get-PromptedTagSource {
    # Param: given by the caller (-Tag, or a field of the window); Default: the rule default; Prompt: typed when asked
    param($Rule, [string]$Value, [hashtable]$PromptValues)

    $name = [string]$Rule.Name
    if ($PromptValues.ContainsKey($name) -and -not [string]::IsNullOrWhiteSpace([string]$PromptValues[$name])) { return 'Param' }
    if (-not [string]::IsNullOrWhiteSpace([string]$Rule.Default) -and $Value -ceq ([string]$Rule.Default).Trim()) { return 'Default' }
    return 'Prompt'
}
