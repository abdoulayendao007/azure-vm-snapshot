function Get-SnapshotConfig {
    <#
    .SYNOPSIS
        Loads the default settings, merges an optional user file over them and validates the result.
    .DESCRIPTION
        The user file only needs the keys it changes. Tables are merged key by key, except
        Tags.Rules and Environment.Map, which replace the defaults as a whole. An unknown key
        is an error, so that a typo is never silently ignored. All errors are reported at once.
        The message language is set from Ui.Language before validation.
    .PARAMETER ConfigPath
        Path of a .psd1 file in the same format as Config\settings.psd1.
        When omitted, the file is found by Resolve-SnapshotConfigPath
        (SNAPSHOTVM_CONFIG, then Documents\SnapshotVM\settings.psd1).
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [string]$ConfigPath
    )

    $defaultPath = Join-Path -Path $script:ModuleRoot -ChildPath 'Config\settings.psd1'
    $config = Copy-ConfigValue -Value (Import-PowerShellDataFile -LiteralPath $defaultPath)
    $unknownKeys = New-Object -TypeName 'System.Collections.Generic.List[string]'

    # Default language until the user file is read, for the errors raised before that
    Set-SnapshotLanguage -Language $config.Ui.Language
    $ConfigPath = Resolve-SnapshotConfigPath -ConfigPath $ConfigPath

    if ($ConfigPath) {
        if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
            throw (Get-SnapshotMessage 'ConfigNotFound' $ConfigPath)
        }
        try {
            $userConfig = Import-PowerShellDataFile -LiteralPath $ConfigPath -ErrorAction Stop
        }
        catch {
            throw (Get-SnapshotMessage 'ConfigUnreadable' $ConfigPath $_.Exception.Message)
        }
        $config = Merge-SnapshotConfig -Base $config -Override $userConfig -Path '' -UnknownKeys $unknownKeys
    }

    $language = 'auto'
    if ($config.Ui -is [hashtable] -and $config.Ui.Language -in @('fr', 'en')) { $language = $config.Ui.Language }
    Set-SnapshotLanguage -Language $language

    $errors = @(foreach ($key in $unknownKeys) { Get-SnapshotMessage 'ConfigUnknownKey' $key })
    $errors += @(Test-SnapshotConfig -Config $config)

    if ($errors.Count -gt 0) {
        $lines = @(Get-SnapshotMessage 'ConfigInvalid') + @($errors | ForEach-Object { "  - $_" })
        throw ($lines -join [Environment]::NewLine)
    }
    return $config
}

function Copy-ConfigValue {
    # Deep copy of hashtables and arrays, so that callers never change the defaults
    param($Value)

    if ($Value -is [hashtable]) {
        $copy = @{}
        foreach ($key in $Value.Keys) { $copy[$key] = Copy-ConfigValue -Value $Value[$key] }
        return $copy
    }
    if ($Value -is [array]) {
        $items = @(foreach ($item in $Value) { , (Copy-ConfigValue -Value $item) })
        return , $items
    }
    return $Value
}

function Merge-SnapshotConfig {
    param(
        [hashtable]$Base,
        [hashtable]$Override,
        [string]$Path,
        [System.Collections.Generic.List[string]]$UnknownKeys
    )

    $replaceWhole = @('Environment.Map', 'Environment.Colors')
    $result = Copy-ConfigValue -Value $Base
    foreach ($key in $Override.Keys) {
        $fullName = if ($Path) { "$Path.$key" } else { [string]$key }
        if (-not $Base.ContainsKey($key)) {
            $UnknownKeys.Add($fullName)
            continue
        }
        if ($Base[$key] -is [hashtable] -and $Override[$key] -is [hashtable] -and $fullName -notin $replaceWhole) {
            $result[$key] = Merge-SnapshotConfig -Base $Base[$key] -Override $Override[$key] -Path $fullName -UnknownKeys $UnknownKeys
        }
        else {
            $result[$key] = Copy-ConfigValue -Value $Override[$key]
        }
    }
    return $result
}

function Test-SnapshotConfig {
    # Returns the validation errors of a merged configuration (empty array when valid)
    param([hashtable]$Config)

    $errors = New-Object -TypeName 'System.Collections.Generic.List[string]'
    $typeBool = Get-SnapshotMessage 'TypeBoolean'
    $typeInt = Get-SnapshotMessage 'TypeInteger'
    $typeString = Get-SnapshotMessage 'TypeString'
    $typeTable = Get-SnapshotMessage 'TypeTable'

    # Each check records an error and returns $false when the value is not acceptable
    $checkType = {
        param([string]$Name, $Value, [type]$Type, [string]$Label)
        if ($Value -isnot $Type) { $errors.Add((Get-SnapshotMessage 'ConfigInvalidType' $Name $Label)); return $false }
        return $true
    }
    $checkChoice = {
        param([string]$Name, $Value, [string[]]$Allowed)
        if ($Value -isnot [string] -or $Value -notin $Allowed) {
            $errors.Add((Get-SnapshotMessage 'ConfigInvalidValue' $Name $Value ($Allowed -join ', ')))
            return $false
        }
        return $true
    }

    foreach ($section in 'Search', 'Snapshot', 'Tags', 'Environment', 'Report', 'Ui') {
        if ($Config[$section] -isnot [hashtable]) { $errors.Add((Get-SnapshotMessage 'ConfigInvalidType' $section $typeTable)) }
    }
    if ($errors.Count -gt 0) { return $errors.ToArray() }

    $null = & $checkChoice 'Search.Mode' $Config.Search.Mode @('Contains', 'StartsWith', 'EndsWith')

    $snap = $Config.Snapshot
    $null = & $checkType 'Snapshot.Incremental' $snap.Incremental ([bool]) $typeBool
    $null = & $checkChoice 'Snapshot.SkuName' $snap.SkuName @('Standard_LRS', 'Premium_LRS', 'Standard_ZRS')
    if (& $checkType 'Snapshot.RetentionDays' $snap.RetentionDays ([int]) $typeInt) {
        if ($snap.RetentionDays -lt 1 -or $snap.RetentionDays -gt 3650) { $errors.Add((Get-SnapshotMessage 'ConfigRetention' $snap.RetentionDays)) }
    }
    $null = & $checkChoice 'Snapshot.NetworkAccessPolicy' $snap.NetworkAccessPolicy @('DenyAll', 'AllowPrivate', 'AllowAll')
    $null = & $checkChoice 'Snapshot.PublicNetworkAccess' $snap.PublicNetworkAccess @('Disabled', 'Enabled')
    if ($null -ne $snap.TargetResourceGroup) { $null = & $checkType 'Snapshot.TargetResourceGroup' $snap.TargetResourceGroup ([string]) $typeString }

    # Snapshot names accept letters, digits, '_', '.' and '-' only
    $invalidChars = '[^A-Za-z0-9_.\-]'
    if (& $checkType 'Snapshot.NameFormat' $snap.NameFormat ([string]) $typeString) {
        if ($snap.NameFormat -notmatch '\{DiskName\}') {
            $errors.Add((Get-SnapshotMessage 'ConfigNameFormatToken'))
        }
        elseif (($snap.NameFormat -replace '\{(DiskName|Date|VmName)\}', '') -match $invalidChars) {
            $errors.Add((Get-SnapshotMessage 'ConfigNameChars' 'NameFormat' $snap.NameFormat))
        }
    }
    $sampleDate = New-Object -TypeName DateTime -ArgumentList 2026, 12, 31, 23, 59, 58
    foreach ($formatKey in 'DateFormat', 'DuplicateTimeFormat') {
        if (& $checkType "Snapshot.$formatKey" $snap[$formatKey] ([string]) $typeString) {
            $sample = $null
            try { $sample = $sampleDate.ToString($snap[$formatKey], [Globalization.CultureInfo]::InvariantCulture) } catch { $sample = $null }
            if ([string]::IsNullOrEmpty($sample) -or $sample -match $invalidChars) {
                $errors.Add((Get-SnapshotMessage 'ConfigNameChars' $formatKey $snap[$formatKey]))
            }
        }
    }
    # Azure also wants a name that starts with a letter or digit and ends with a letter, digit or '_'
    if ($errors.Count -eq 0 -and $snap.NameFormat -is [string] -and $snap.DateFormat -is [string] -and $snap.DuplicateTimeFormat -is [string]) {
        $culture = [Globalization.CultureInfo]::InvariantCulture
        $sampleName = $snap.NameFormat.Replace('{DiskName}', 'disk1').Replace('{VmName}', 'vm1').Replace('{Date}', $sampleDate.ToString($snap.DateFormat, $culture))
        foreach ($candidate in @($sampleName, ($sampleName + '-' + $sampleDate.ToString($snap.DuplicateTimeFormat, $culture)))) {
            if ($candidate -notmatch '^[A-Za-z0-9](.*[A-Za-z0-9_])?$') { $errors.Add((Get-SnapshotMessage 'ConfigNameEnds' $candidate)); break }
        }
    }

    $null = & $checkType 'Tags.CopyAllVmTags' $Config.Tags.CopyAllVmTags ([bool]) $typeBool
    # ExcludeVmTags: one name or a list of names, wildcards allowed
    $exclude = $Config.Tags.ExcludeVmTags
    if ($null -ne $exclude) {
        $names = if ($exclude -is [array]) { $exclude } else { @($exclude) }
        if (@($names | Where-Object { $_ -isnot [string] -or [string]::IsNullOrWhiteSpace($_) }).Count -gt 0) {
            $errors.Add((Get-SnapshotMessage 'ConfigInvalidType' 'Tags.ExcludeVmTags' (Get-SnapshotMessage 'TypeNameList')))
        }
    }
    $rules = $Config.Tags.Rules
    if ($null -eq $rules) { $rules = @() }
    if ($rules -is [hashtable]) { $rules = @($rules) }
    if ($rules -isnot [array]) {
        $errors.Add((Get-SnapshotMessage 'ConfigInvalidType' 'Tags.Rules' (Get-SnapshotMessage 'TypeRuleList')))
    }
    else {
        foreach ($ruleError in (Test-SnapshotTagRules -Rules $rules)) { $errors.Add($ruleError) }
    }

    $environment = $Config.Environment
    if ((& $checkType 'Environment.Enabled' $environment.Enabled ([bool]) $typeBool) -and $environment.Enabled) {
        if (& $checkType 'Environment.Pattern' $environment.Pattern ([string]) $typeString) {
            try {
                $regex = New-Object -TypeName System.Text.RegularExpressions.Regex -ArgumentList $environment.Pattern
                if ($regex.GetGroupNumbers().Count -lt 2) { $errors.Add((Get-SnapshotMessage 'ConfigRegexGroup')) }
            }
            catch {
                $reason = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
                $errors.Add((Get-SnapshotMessage 'ConfigRegex' $reason))
            }
        }
        $null = & $checkType 'Environment.Map' $environment.Map ([hashtable]) $typeTable
    }
    $null = & $checkType 'Environment.Default' $environment.Default ([string]) $typeString
    $null = & $checkType 'Environment.VmTag' $environment.VmTag ([string]) $typeString
    if ((& $checkType 'Environment.Colors' $environment.Colors ([hashtable]) $typeTable)) {
        $consoleColors = [enum]::GetNames([ConsoleColor])
        foreach ($color in $environment.Colors.Values) {
            if ($color -isnot [string] -or $consoleColors -notcontains $color) { $errors.Add((Get-SnapshotMessage 'ConfigColor' $color ($consoleColors -join ', '))) }
        }
    }

    $null = & $checkType 'Report.Enabled' $Config.Report.Enabled ([bool]) $typeBool
    $null = & $checkChoice 'Report.Delimiter' $Config.Report.Delimiter @('auto', ',', ';')
    if ($null -ne $Config.Report.Path) { $null = & $checkType 'Report.Path' $Config.Report.Path ([string]) $typeString }

    $null = & $checkChoice 'Ui.Language' $Config.Ui.Language @('auto', 'fr', 'en')

    return $errors.ToArray()
}

function Test-SnapshotTagRules {
    # Validates Tags.Rules against the rule model and the Azure tag limits
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Private function that handles the whole set at once.')]
    param([object[]]$Rules)

    $errors = New-Object -TypeName 'System.Collections.Generic.List[string]'
    $allowedKeys = @('Name', 'Source', 'VmTag', 'Value', 'Format', 'Map', 'IfMissing', 'Default', 'Required', 'AskOncePerSession')
    $sources = @('Vm', 'Fixed', 'Prompt', 'Computed')
    $ifMissingValues = @('Prompt', 'Default', 'Computed', 'Skip')
    $computedValues = @('Today', 'Expiry', 'Account', 'Environment', 'Location', 'VmName', 'ResourceGroup', 'SubscriptionName')
    $typeString = Get-SnapshotMessage 'TypeString'
    $seen = @{}

    if ($Rules.Count -gt 50) { $errors.Add((Get-SnapshotMessage 'ConfigTooManyTags' $Rules.Count)) }

    for ($i = 0; $i -lt $Rules.Count; $i++) {
        $rule = $Rules[$i]
        if ($rule -isnot [hashtable]) { $errors.Add((Get-SnapshotMessage 'ConfigRuleNotTable' $i)); continue }

        $name = $rule.Name
        if ([string]::IsNullOrWhiteSpace([string]$name)) { $errors.Add((Get-SnapshotMessage 'ConfigRuleNoName' $i)); continue }
        if ($name -isnot [string] -or $name.Length -gt 512 -or $name -match '[<>%&\\?/]') { $errors.Add((Get-SnapshotMessage 'ConfigTagName' $name)) }

        # A plain hashtable compares keys without case, like Azure tag names
        if ($seen.ContainsKey($name)) { $errors.Add((Get-SnapshotMessage 'ConfigRuleDuplicate' $name)) } else { $seen[$name] = $true }

        foreach ($key in $rule.Keys) {
            if ($key -notin $allowedKeys) { $errors.Add((Get-SnapshotMessage 'ConfigRuleUnknownKey' $name $key ($allowedKeys -join ', '))) }
        }

        $source = $rule.Source
        if ($source -isnot [string] -or $source -notin $sources) {
            $errors.Add((Get-SnapshotMessage 'ConfigInvalidValue' "$name.Source" $source ($sources -join ', ')))
            continue
        }

        $ifMissing = $rule.IfMissing
        if ($null -ne $ifMissing) {
            if ($source -ne 'Vm') { $errors.Add((Get-SnapshotMessage 'ConfigRuleNotApplicable' $name 'IfMissing' 'Source = Vm')) }
            elseif ($ifMissing -isnot [string] -or $ifMissing -notin $ifMissingValues) {
                $errors.Add((Get-SnapshotMessage 'ConfigInvalidValue' "$name.IfMissing" $ifMissing ($ifMissingValues -join ', ')))
            }
        }
        if ($null -ne $rule.VmTag -and $source -ne 'Vm') { $errors.Add((Get-SnapshotMessage 'ConfigRuleNotApplicable' $name 'VmTag' 'Source = Vm')) }
        foreach ($flag in 'Required', 'AskOncePerSession') {
            if ($null -ne $rule[$flag] -and $source -ne 'Prompt') { $errors.Add((Get-SnapshotMessage 'ConfigRuleNotApplicable' $name $flag 'Source = Prompt')) }
            elseif ($null -ne $rule[$flag] -and $rule[$flag] -isnot [bool]) { $errors.Add((Get-SnapshotMessage 'ConfigInvalidType' "$name.$flag" (Get-SnapshotMessage 'TypeBoolean'))) }
        }

        # Value: the name of a computed value (Computed, or Vm with IfMissing = Computed) or fixed text (Fixed)
        $needsComputed = ($source -eq 'Computed') -or ($source -eq 'Vm' -and $ifMissing -eq 'Computed')
        if ($needsComputed) {
            $label = if ($source -eq 'Computed') { 'Source = Computed' } else { 'IfMissing = Computed' }
            if ($null -eq $rule.Value) { $errors.Add((Get-SnapshotMessage 'ConfigRuleNeedsValue' $name $label)) }
            elseif ($rule.Value -isnot [string] -or $rule.Value -notin $computedValues) {
                $errors.Add((Get-SnapshotMessage 'ConfigInvalidValue' "$name.Value" $rule.Value ($computedValues -join ', ')))
            }
        }
        elseif ($source -eq 'Fixed') {
            if ([string]::IsNullOrEmpty([string]$rule.Value)) { $errors.Add((Get-SnapshotMessage 'ConfigRuleNeedsValue' $name 'Source = Fixed')) }
            elseif ($rule.Value -isnot [string]) { $errors.Add((Get-SnapshotMessage 'ConfigInvalidType' "$name.Value" $typeString)) }
            elseif ($rule.Value.Length -gt 256) { $errors.Add((Get-SnapshotMessage 'ConfigTagValueLength' $name 'Value')) }
        }
        elseif ($null -ne $rule.Value) {
            $errors.Add((Get-SnapshotMessage 'ConfigRuleNotApplicable' $name 'Value' 'Source = Fixed, Source = Computed, IfMissing = Computed'))
        }

        if ($null -ne $rule.Map) {
            if (-not $needsComputed) { $errors.Add((Get-SnapshotMessage 'ConfigRuleNotApplicable' $name 'Map' 'Source = Computed, IfMissing = Computed')) }
            elseif ($rule.Map -isnot [hashtable]) { $errors.Add((Get-SnapshotMessage 'ConfigInvalidType' "$name.Map" (Get-SnapshotMessage 'TypeTable'))) }
            else {
                foreach ($label in $rule.Map.Values) {
                    if ($label -isnot [string] -or $label.Length -gt 256) { $errors.Add((Get-SnapshotMessage 'ConfigTagValueLength' $name 'Map')); break }
                }
            }
        }
        if ($null -ne $rule.Format -and ($rule.Format -isnot [string] -or $rule.Format -notmatch '\{0\}')) {
            $errors.Add((Get-SnapshotMessage 'ConfigRuleFormat' $name $rule.Format))
        }
        if ($null -ne $rule.Default) {
            if ($rule.Default -isnot [string]) { $errors.Add((Get-SnapshotMessage 'ConfigInvalidType' "$name.Default" $typeString)) }
            elseif ($rule.Default.Length -gt 256) { $errors.Add((Get-SnapshotMessage 'ConfigTagValueLength' $name 'Default')) }
        }
        if ($source -eq 'Vm' -and $ifMissing -eq 'Default' -and [string]::IsNullOrEmpty([string]$rule.Default)) {
            $errors.Add((Get-SnapshotMessage 'ConfigRuleNeedsDefault' $name))
        }
    }
    return $errors.ToArray()
}
