function Invoke-SnapshotVM {
    <#
    .SYNOPSIS
        Creates a snapshot of every disk (OS and data) of an Azure VM.
    .DESCRIPTION
        Without -VmName, runs interactively: choice of the subscriptions (Enter for all), search by part of the name, choice by full name,
        tags copied from the VM that can be removed by number, confirmation, then another VM if wanted.
        With -VmName, runs without any question: the name must match exactly (case ignored),
        and the tag values to type are given with -Tag.
        The VM is never stopped: the snapshots are crash-consistent. Disks that cannot be
        snapshotted (ephemeral OS disk, unmanaged disk) are skipped and reported.
        The Az context is switched to the subscription of the VM for this process only, and
        restored at the end, even after an error.
    .PARAMETER VmName
        Full name of the VM. Without it, the command runs interactively.
    .PARAMETER SubscriptionId
        Subscription of the VM, when the same name exists in several subscriptions.
    .PARAMETER ResourceGroupName
        Resource group of the VM, when the same name exists in several resource groups.
    .PARAMETER TenantId
        Tenant to work in (ID or domain), checked before any sign-in. A tenant of the signed-in account is reached without
        any browser; another one is explained with the tenants the account has.
    .PARAMETER Reconnect
        Opens a new sign-in even when connected, for example to use another account (with -TenantId: of that tenant).
    .PARAMETER UseDeviceCode
        Signs in with a device code instead of the browser, for a machine where the browser sign-in does not work.
        Never the default: type the code only if this console showed it. Your organization may block this method.
    .PARAMETER ConfigPath
        Settings file. Without it: SNAPSHOTVM_CONFIG, then Documents\SnapshotVM\settings.psd1, then the defaults.
    .PARAMETER Tag
        Tags to set on the snapshots, for example @{ Ticket = 'CHG123' }. They answer the rules with
        Source = Prompt, and they add a tag or override the value of any other rule.
    .PARAMETER ExcludeTag
        VM tags not to copy on the snapshots for this run, wildcards allowed, for example 'AutoShutdown'.
    .PARAMETER ReportPath
        Folder of the CSV report, instead of Report.Path or Documents\SnapshotVM\Reports.
    .PARAMETER NoReport
        Writes no CSV report.
    .PARAMETER Force
        Interactive mode: creates the snapshots without asking for confirmation.
    .EXAMPLE
        Invoke-SnapshotVM
    .EXAMPLE
        Invoke-SnapshotVM -VmName vm-app-prod-01 -Tag @{ Ticket = 'CHG123' } -WhatIf
    .OUTPUTS
        Parameter mode: one result per disk (VmName, Subscription, ResourceGroup, Role, Lun, DiskName, SnapshotName, Status,
        Message, Timestamp, SnapshotId).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Console display; the results go to the pipeline.')]
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Position = 0)][string]$VmName,
        [string]$SubscriptionId,
        [string]$ResourceGroupName,
        [string]$TenantId,
        [switch]$Reconnect,
        [switch]$UseDeviceCode,
        [string]$ConfigPath,
        [hashtable]$Tag = @{},
        [string[]]$ExcludeTag = @(),
        [string]$ReportPath,
        [switch]$NoReport,
        [switch]$Force
    )

    $interactive = [string]::IsNullOrWhiteSpace($VmName)

    # Writes the lines of Format-VmCandidate, or any text in a color
    $writeLine = {
        param($Text, [string]$ForegroundColor, [string]$BackgroundColor)
        $hostParameters = @{ Object = [string]$Text }
        if ($ForegroundColor) { $hostParameters.ForegroundColor = $ForegroundColor }
        if ($BackgroundColor) { $hostParameters.BackgroundColor = $BackgroundColor }
        Write-Host @hostParameters
    }

    try {
        $config = Get-SnapshotConfig -ConfigPath $ConfigPath
        $usedConfig = Resolve-SnapshotConfigPath -ConfigPath $ConfigPath
        if ($usedConfig) { Write-Host (Get-SnapshotMessage 'ConfigUsed' $usedConfig) } else { Write-Host (Get-SnapshotMessage 'ConfigDefaults') }

        # Interactive mode: when the tenant of the saved connection has no subscription, choose another tenant or account
        $chooseTenant = $null
        if ($interactive) {
            $chooseTenant = {
                param([string]$Message, [object[]]$Tenants, [string]$CurrentTenantId)
                & $writeLine $Message 'Yellow'
                if ($Tenants.Count -gt 0) { Write-Host (Get-SnapshotMessage 'TenantListHeader') }
                for ($i = 0; $i -lt $Tenants.Count; $i++) {
                    $label = Get-TenantLabel -Tenant $Tenants[$i]
                    if ($CurrentTenantId -and [string]$Tenants[$i].Id -eq $CurrentTenantId) { $label = '{0} {1}' -f $label, (Get-SnapshotMessage 'TenantCurrent') }
                    Write-Host ('  {0}. {1}' -f ($i + 1), $label)
                }
                Write-Host ('  A. {0}' -f (Get-SnapshotMessage 'TenantOtherAccount'))
                while ($true) {
                    $answer = ([string](Read-Host -Prompt (Get-SnapshotMessage 'PromptTenant'))).Trim()
                    if (-not $answer) { return $null }
                    if ($answer -ieq 'A') { return 'Account' }
                    $number = 0
                    if ([int]::TryParse($answer, [ref]$number) -and $number -ge 1 -and $number -le $Tenants.Count) { return [string]$Tenants[$number - 1].Id }
                    Write-Warning (Get-SnapshotMessage 'InvalidNumber' $answer)
                }
            }
        }
        $notify = { param([string]$Message) & $writeLine $Message 'Yellow' }
        $sessionParameters = @{ Interactive = $interactive; TenantId = $TenantId; Reconnect = $Reconnect; UseDeviceCode = $UseDeviceCode; ChooseTenant = $chooseTenant; Notify = $notify }
        $session = Initialize-AzSession @sessionParameters
        if (-not $session) { Write-Host (Get-SnapshotMessage 'Cancelled'); return }
        Write-Host (Get-SnapshotMessage 'Connected' $session.AccountId $session.TenantName $session.Subscriptions.Count)

        $promptCallback = $null
        if ($interactive) {
            $promptCallback = {
                param($Name, $Default)
                $label = if ($Default) { '{0} [{1}]' -f $Name, $Default } else { $Name }
                Read-Host -Prompt $label
            }
        }

        # Snapshots of one VM. Runs in a child scope, so it sees $PSCmdlet, $config and the parameters.
        $snapshotOneVm = {
            param($Vm)

            # One date for the whole run: the names and the date tags stay the same across midnight
            $now = Get-Date

            # The real Set-AzContext supports -WhatIf: without -WhatIf:$false, a -WhatIf run would read the wrong subscription
            $null = Set-AzContext -Subscription $Vm.SubscriptionId -Scope Process -WhatIf:$false -Confirm:$false -ErrorAction Stop

            $disks = @(Get-VmDiskList -Vm $Vm)
            $tagParameters = @{ Vm = $Vm; Config = $config; Date = $now; PromptValues = $Tag; PromptCallback = $promptCallback; AccountId = $session.AccountId; ExcludeTag = $ExcludeTag }
            $tagResult = Resolve-SnapshotTags @tagParameters
            if ($tagResult.Missing.Count -gt 0) {
                if ($interactive) { throw (Get-SnapshotMessage 'TagsMissingPrompt' ($tagResult.Missing -join ', ')) }
                throw (Get-SnapshotMessage 'TagsMissing' ($tagResult.Missing -join ', ') $tagResult.Missing[0])
            }
            $tags = $tagResult.Tags

            # Interactive mode: the tags copied from the VM can be removed before anything is created
            $azureTagLimit = 50
            $fromVm = @($tagResult.FromVm)
            if ($interactive -and $fromVm.Count -gt 0) {
                Write-Host (Get-SnapshotMessage 'VmTagsHeader')
                for ($i = 0; $i -lt $fromVm.Count; $i++) { Write-Host ('  {0}. {1} = {2}' -f ($i + 1), $fromVm[$i], $tags[$fromVm[$i]]) }
                while ($true) {
                    $answer = [string](Read-Host -Prompt (Get-SnapshotMessage 'PromptRemoveTags'))
                    $numbers = New-Object -TypeName 'System.Collections.Generic.List[int]'
                    $valid = $true
                    foreach ($token in @($answer -split '[\s,;]+' | Where-Object { $_ })) {
                        $number = 0
                        if ([int]::TryParse($token, [ref]$number) -and $number -ge 1 -and $number -le $fromVm.Count) { $numbers.Add($number) }
                        else { Write-Warning (Get-SnapshotMessage 'InvalidNumber' $token); $valid = $false; break }
                    }
                    if ($valid) {
                        foreach ($number in $numbers) { $null = $tags.Remove($fromVm[$number - 1]) }
                        if ($tags.Count -le $azureTagLimit) { break }
                        Write-Warning (Get-SnapshotMessage 'TagLimitPrompt' $tags.Count $azureTagLimit ($tags.Count - $azureTagLimit))
                    }
                }
            }
            # Azure rejects a resource with more than 50 tags: stop before creating anything
            if ($tags.Count -gt $azureTagLimit) { throw (Get-SnapshotMessage 'TagLimit' $tags.Count $azureTagLimit ($tags.Count - $azureTagLimit)) }

            $snapshotTargetGroup = if ($config.Snapshot.TargetResourceGroup) { [string]$config.Snapshot.TargetResourceGroup } else { [string]$Vm.ResourceGroup }

            # Names planned in this run count as taken: two disks of the same name get two names
            $snapshotPlannedNames = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
            $isTaken = { param($Candidate) $snapshotPlannedNames.Contains($Candidate) -or (Test-SnapshotExists -ResourceGroupName $snapshotTargetGroup -Name $Candidate) }

            $plan = foreach ($disk in $disks) {
                $item = [pscustomobject]@{ Disk = $disk; Name = $null; Error = $null }
                if (-not $disk.Skip) {
                    try {
                        $item.Name = Get-SnapshotName -DiskName $disk.Name -VmName $Vm.Name -Config $config -Date $now -Exists $isTaken
                        $null = $snapshotPlannedNames.Add($item.Name)
                    }
                    catch { $item.Error = [string]$_.Exception.Message }
                }
                $item
            }
            $plan = @($plan)

            # Everything that will be created, checked before the confirmation
            $culture = [Globalization.CultureInfo]::InvariantCulture
            $planLabels = @{}
            foreach ($key in 'BlockSubscription', 'PlanGroup', 'PlanType', 'PlanExpiry', 'BlockTags', 'BlockDisks') { $planLabels[$key] = Get-SnapshotMessage $key }
            $planWidth = (@($planLabels.Values) | Measure-Object -Property Length -Maximum).Maximum
            $planLine = { param([string]$Key, [string]$Value) Write-Host ('  {0} : {1}' -f $planLabels[$Key].PadRight($planWidth), $Value).TrimEnd() }
            $forced = @($plan | Where-Object { $_.Name -and $_.Disk.ForceIncremental }).Count -gt 0
            $type = if ($config.Snapshot.Incremental) { 'TypeIncremental' } elseif ($forced) { 'TypeMixed' } else { 'TypeFull' }

            Write-Host ''
            & $writeLine (Get-SnapshotMessage 'PlanTitle' $Vm.Name) 'Cyan'
            & $planLine 'BlockSubscription' $Vm.SubscriptionName
            & $planLine 'PlanGroup' $snapshotTargetGroup
            & $planLine 'PlanType' (Get-SnapshotMessage $type)
            & $planLine 'PlanExpiry' $now.AddDays($config.Snapshot.RetentionDays).ToString($config.Snapshot.DateFormat, $culture)
            & $planLine 'BlockTags' ''
            $tagWidth = (@($tags.Keys) | Measure-Object -Property Length -Maximum).Maximum
            foreach ($tagName in @($tags.Keys | Sort-Object)) { Write-Host ('     {0} : {1}' -f ([string]$tagName).PadRight($tagWidth), $tags[$tagName]) }
            & $planLine 'BlockDisks' ''
            foreach ($item in $plan) {
                $disk = $item.Disk
                $where = '     [{0,-4} LUN {1}] {2}' -f $disk.Role, $disk.Lun, $disk.Name
                if ($disk.Skip) { & $writeLine ('{0} : {1}' -f $where, (Get-SnapshotMessage $disk.SkipReason)) 'Yellow' }
                elseif ($item.Error) { & $writeLine ('{0} : {1}' -f $where, $item.Error) 'Red' }
                else { Write-Host ('{0} ({1}, {2}) -> {3}' -f $where, (Get-SnapshotMessage 'DiskSize' $disk.SizeGB), $disk.Sku, $item.Name) }
            }

            $toCreate = @($plan | Where-Object { $_.Name })
            if ($interactive -and -not $Force -and -not $WhatIfPreference -and $toCreate.Count -gt 0) {
                # A simple yes or no, where Enter means no: ShouldContinue answers yes on Enter and offers Suspend
                $confirmed = $null
                while ($null -eq $confirmed) {
                    $answer = ([string](Read-Host -Prompt (Get-SnapshotMessage 'ConfirmQuestion' $toCreate.Count))).Trim()
                    if ($answer -match '^(y|yes|o|oui)$') { $confirmed = $true }
                    elseif ($answer -match '^(|n|no|non)$') { $confirmed = $false }
                    else { Write-Warning (Get-SnapshotMessage 'InvalidAnswer' $answer) }
                }
                if (-not $confirmed) {
                    Write-Host (Get-SnapshotMessage 'Cancelled')
                    return
                }
            }

            $results = New-Object -TypeName 'System.Collections.Generic.List[object]'
            $launched = New-Object -TypeName 'System.Collections.Generic.List[object]'
            foreach ($item in $plan) {
                $disk = $item.Disk
                $line = [pscustomobject]@{
                    VmName = $Vm.Name; Subscription = [string]$Vm.SubscriptionName; ResourceGroup = $snapshotTargetGroup; Role = $disk.Role; Lun = $disk.Lun
                    DiskName = [string]$disk.Name; SnapshotName = [string]$item.Name; Status = 'Skipped'; Message = ''
                    Timestamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss', $culture); SnapshotId = ''
                }
                if ($disk.Skip) { $line.Message = Get-SnapshotMessage $disk.SkipReason; $results.Add($line); continue }
                if ($item.Error) { $line.Status = 'Failed'; $line.Message = $item.Error; $results.Add($line); continue }
                if (-not $PSCmdlet.ShouldProcess(('{0} ({1})' -f $item.Name, $snapshotTargetGroup), (Get-SnapshotMessage 'ActionCreate' $disk.Name))) { continue }
                try {
                    $job = New-VmDiskSnapshot -Disk $disk -Name $item.Name -Tags $tags -ResourceGroupName $snapshotTargetGroup -Config $config
                    $launched.Add([pscustomobject]@{ Job = $job; Disk = $disk; SnapshotName = $item.Name })
                }
                catch {
                    $line.Status = 'Failed'
                    $line.Message = [string]$_.Exception.Message
                    $results.Add($line)
                }
            }

            if ($launched.Count -gt 0) {
                Write-Host (Get-SnapshotMessage 'Waiting' $launched.Count)
                foreach ($result in @(Receive-SnapshotJob -Launched $launched.ToArray() -VmName $Vm.Name -Subscription $Vm.SubscriptionName -ResourceGroupName $snapshotTargetGroup)) { $results.Add($result) }
            }
            if ($WhatIfPreference) { Write-Host (Get-SnapshotMessage 'WhatIfDone' $toCreate.Count); return }

            # One line per result: Format-Table would cut long names and hide the status
            Write-Host ''
            & $writeLine (Get-SnapshotMessage 'SummaryTitle') 'Cyan'
            $statusColors = @{ OK = 'Green'; Failed = 'Red'; Skipped = 'Yellow' }
            foreach ($result in $results) {
                $shown = if ($result.SnapshotName) { $result.SnapshotName } else { $result.DiskName }
                & $writeLine ('[{0}] {1,-4} LUN {2} : {3}' -f $result.Status, $result.Role, $result.Lun, $shown) $statusColors[[string]$result.Status]
                if ($result.Message) { & $writeLine ('         {0}' -f $result.Message) $statusColors[[string]$result.Status] }
            }
            $failedCount = @($results | Where-Object { $_.Status -eq 'Failed' }).Count
            if ($failedCount -gt 0) { & $writeLine (Get-SnapshotMessage 'SummaryFailed' $failedCount) 'Red' }
            elseif (@($results | Where-Object { $_.Status -eq 'OK' }).Count -gt 0) { & $writeLine (Get-SnapshotMessage 'SummaryAllOk') 'Green' }

            if ($config.Report.Enabled -and -not $NoReport -and $results.Count -gt 0) {
                $reportParameters = @{ Results = $results.ToArray(); VmName = $Vm.Name; Config = $config; Date = $now }
                if ($ReportPath) { $reportParameters.Path = $ReportPath }
                Write-Host (Get-SnapshotMessage 'ReportWritten' (Export-SnapshotReport @reportParameters))
            }

            if (-not $interactive) { $results.ToArray() }
        }

        try {
            if (-not $interactive) {
                $candidates = @(Find-VmByName -Pattern $VmName -Session $session -Mode 'Contains')
                $vm = Select-SnapshotVm -Candidates $candidates -Name $VmName -SubscriptionId $SubscriptionId -ResourceGroupName $ResourceGroupName
                & $snapshotOneVm $vm
                return
            }

            # Subscriptions to search in, chosen by number among those the account can access (Enter for all)
            $subscriptionList = @($session.Subscriptions.GetEnumerator() | Sort-Object -Property Value, Key)
            $chooseSubscriptions = {
                param([string[]]$Current)
                if ($subscriptionList.Count -le 1) { return @($subscriptionList | ForEach-Object { [string]$_.Key }) }
                Write-Host ''
                Write-Host (Get-SnapshotMessage 'SubscriptionListHeader')
                for ($i = 0; $i -lt $subscriptionList.Count; $i++) { Write-Host ('  {0}. {1}' -f ($i + 1), $subscriptionList[$i].Value) }
                $prompt = if ($Current) { Get-SnapshotMessage 'PromptSubscriptionsKeep' ((@($Current | ForEach-Object { $session.Subscriptions[$_] })) -join ', ') } else { Get-SnapshotMessage 'PromptSubscriptions' }
                while ($true) {
                    $tokens = @(([string](Read-Host -Prompt $prompt)) -split '[\s,;]+' | Where-Object { $_ })
                    if ($tokens.Count -eq 0) {
                        if ($Current) { return $Current }
                        return @($subscriptionList | ForEach-Object { [string]$_.Key })
                    }
                    $chosenIds = New-Object -TypeName 'System.Collections.Generic.List[string]'
                    $valid = $true
                    foreach ($token in $tokens) {
                        $number = 0
                        if ([int]::TryParse($token, [ref]$number) -and $number -ge 1 -and $number -le $subscriptionList.Count) {
                            $id = [string]$subscriptionList[$number - 1].Key
                            if (-not $chosenIds.Contains($id)) { $chosenIds.Add($id) }
                        }
                        else { Write-Warning (Get-SnapshotMessage 'InvalidNumber' $token); $valid = $false; break }
                    }
                    if ($valid) { return $chosenIds.ToArray() }
                }
            }
            $showScope = {
                param([string[]]$Ids)
                if ($Ids.Count -eq $subscriptionList.Count) { Write-Host (Get-SnapshotMessage 'SearchScopeAll' $Ids.Count) }
                else { Write-Host (Get-SnapshotMessage 'SearchScope' ((@($Ids | ForEach-Object { $session.Subscriptions[$_] })) -join ', ')) }
            }
            $selectedIds = @(& $chooseSubscriptions $null)
            & $showScope $selectedIds

            while ($true) {
                $search = [string](Read-Host -Prompt (Get-SnapshotMessage 'PromptSearch'))
                if ([string]::IsNullOrWhiteSpace($search)) { break }
                try { $found = @(Find-VmByName -Pattern $search.Trim() -Session $session -Mode $config.Search.Mode -SubscriptionId $selectedIds) }
                catch { Write-Warning $_.Exception.Message; continue }
                if ($found.Count -eq 0) { Write-Host (Get-SnapshotMessage 'NoVmFound' $search.Trim()); continue }

                Write-Host (Get-SnapshotMessage 'VmListHeader' $found.Count)
                foreach ($candidate in $found) {
                    Write-Host ''
                    foreach ($line in (Format-VmCandidate -Vm $candidate -Config $config)) { & $writeLine $line.Text $line.ForegroundColor $line.BackgroundColor }
                }
                Write-Host ''

                $chosen = ([string](Read-Host -Prompt (Get-SnapshotMessage 'PromptVmName'))).Trim()
                if (-not $chosen) { continue }
                $matching = @($found | Where-Object { $_.Name -ieq $chosen })
                if ($matching.Count -eq 0) { Write-Warning (Get-SnapshotMessage 'VmNotInList' $chosen); continue }

                $vm = $matching[0]
                if ($matching.Count -gt 1) {
                    for ($i = 0; $i -lt $matching.Count; $i++) {
                        Write-Host ('  {0}. {1}  {2}  {3}' -f ($i + 1), $matching[$i].Name, $matching[$i].ResourceGroup, $matching[$i].SubscriptionName)
                    }
                    $answer = [string](Read-Host -Prompt (Get-SnapshotMessage 'PromptVmNumber' $chosen))
                    $number = 0
                    if (-not [int]::TryParse($answer.Trim(), [ref]$number) -or $number -lt 1 -or $number -gt $matching.Count) {
                        Write-Warning (Get-SnapshotMessage 'InvalidNumber' $answer)
                        continue
                    }
                    $vm = $matching[$number - 1]
                }

                try { & $snapshotOneVm $vm }
                catch { Write-Warning $_.Exception.Message }

                $again = [string](Read-Host -Prompt (Get-SnapshotMessage 'AnotherVm'))
                if ($again.Trim() -notmatch '^(y|yes|o|oui)$') { break }
                $selectedIds = @(& $chooseSubscriptions $selectedIds)
                & $showScope $selectedIds
            }
        }
        finally {
            # A failing restore must never hide the original error
            if ($session.Context) {
                try { $null = Set-AzContext -Context $session.Context -Scope Process -WhatIf:$false -Confirm:$false -ErrorAction Stop }
                catch { Write-Warning $_.Exception.Message }
            }
        }
    }
    catch {
        if ($_.Exception -is [System.Management.Automation.PipelineStoppedException]) { throw }
        # Interactive mode: a clear message in red instead of an error record and its trace
        if ($interactive) {
            & $writeLine $_.Exception.Message 'Red'
            Write-Verbose $_.ScriptStackTrace
            return
        }
        # Parameter mode still fails for the calling script, with an error that points at this command
        $record = New-Object -TypeName System.Management.Automation.ErrorRecord -ArgumentList $_.Exception, 'SnapshotVMFailed', ([System.Management.Automation.ErrorCategory]::InvalidOperation), $null
        $PSCmdlet.ThrowTerminatingError($record)
    }
}
