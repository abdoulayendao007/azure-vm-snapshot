function New-SnapshotWindow {
    <#
    .SYNOPSIS
        Creates the main window (not shown) and its state $script:Gui, and wires its events.
    .DESCRIPTION
        The event handlers only call the functions below, inside Invoke-GuiSafe: every error is shown
        and the window stays usable. The state shared between handlers lives in $script:Gui.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Changes only the state of the module or the window in memory, nothing in Azure.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Config,
        [string]$TenantId
    )

    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    $window = [Windows.Markup.XamlReader]::Parse((Get-SnapshotXaml -Name 'MainWindow'))
    $ui = @{}
    foreach ($name in 'TxtAccount', 'BtnCancelSignIn', 'BtnSignIn', 'BtnAccount', 'ListSubscriptions', 'TxtSearch', 'BtnSearch', 'TxtResultCount', 'GridVms',
        'TxtVmTitle', 'TxtVmInfo', 'ListDisks', 'PanelTags', 'PanelTagRows', 'TxtHint', 'BtnCreate', 'TxtCreate', 'GridResults', 'TxtLog', 'TxtStatus') {
        $ui[$name] = $window.FindName($name)
    }

    Set-GuiWindowSize -Window $window -WorkArea ([Windows.SystemParameters]::WorkArea)

    $script:Gui = [pscustomobject]@{
        Window = $window; Ui = $ui; Config = $Config; TenantId = $TenantId; Session = $null
        Row = $null; Plan = $null; Fields = @(); Boxes = @{}; Prompt = @{}; Removed = @(); Date = Get-Date
        Cleared = @(); Launched = @(); Results = @(); Timer = $null; Busy = $false; Depth = 0
        SigningIn = $false; SignInCancelled = $false; Closed = $false
    }

    $ui.BtnSignIn.Add_Click({ Invoke-GuiSafe { Connect-GuiSession } })
    $ui.BtnAccount.Add_Click({ Invoke-GuiSafe { Connect-GuiSession -Reconnect } })
    $ui.BtnCancelSignIn.Add_Click({ $script:Gui.SignInCancelled = $true })
    $ui.BtnSearch.Add_Click({ Invoke-GuiSafe { Invoke-GuiSearch } })
    # Enter searches only from the search box: in a tag field it must not reload the list and lose the VM
    $ui.TxtSearch.Add_KeyDown({ if (Invoke-GuiSearchKey -Key $args[1].Key) { $args[1].Handled = $true } })
    $ui.TxtSearch.Add_TextChanged({ Update-GuiSearchState })
    $ui.BtnSearch.IsEnabled = $false
    $ui.GridVms.Add_SelectionChanged({
            $row = $script:Gui.Ui.GridVms.SelectedItem
            if ($row -and -not $script:Gui.Busy) { Invoke-GuiSafe { Select-GuiVm -Row $script:Gui.Ui.GridVms.SelectedItem } }
        })
    $ui.BtnCreate.Add_Click({ Invoke-GuiSafe { Start-GuiSnapshot } })
    $window.Add_Closing({ if (-not (Test-GuiCanClose)) { $args[1].Cancel = $true } })
    $window.Add_Closed({
            $script:Gui.Closed = $true
            if ($script:Gui.Timer) { $script:Gui.Timer.Stop() }
            Restore-GuiContext
        })
    return $window
}

function Write-GuiLog {
    param([string]$Message)
    $box = $script:Gui.Ui.TxtLog
    $box.AppendText(('[{0}] {1}{2}' -f (Get-Date).ToString('HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture), $Message, [Environment]::NewLine))
    $box.ScrollToEnd()
}

function Update-GuiView {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Changes only the state of the module or the window in memory, nothing in Azure.')]
    param()
    # Lets the window draw itself before a blocking Azure call
    $script:Gui.Window.Dispatcher.Invoke([Action] {}, [Windows.Threading.DispatcherPriority]::Background)
}

function Set-GuiBusy {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Changes only the state of the module or the window in memory, nothing in Azure.')]
    param([bool]$On, [string]$Text)

    $ui = $script:Gui.Ui
    $controls = 'BtnSignIn', 'BtnAccount', 'TxtSearch', 'GridVms', 'ListSubscriptions'
    if (-not $On) {
        # Clicks made while an Azure call blocked the window are still queued: they reach the controls
        # while they are still disabled, and do nothing (one of them started a second sign-in that froze the window)
        $script:Gui.Busy = $true
        try {
            foreach ($name in $controls + 'BtnSearch', 'BtnCreate', 'PanelTags') { $ui[$name].IsEnabled = $false }
            Update-GuiView
        }
        catch { Write-GuiVerbose ('queued input not drained: {0}' -f $_.Exception.Message) }
    }
    $script:Gui.Busy = $On
    try {
        $ui.TxtStatus.Text = $(if ($Text) { $Text } else { Get-SnapshotMessage 'GuiReady' })
        $script:Gui.Window.Cursor = $(if ($On) { [Windows.Input.Cursors]::Wait } else { $null })
    }
    finally {
        # Whatever fails above, the controls follow the busy state: the window is never left greyed
        foreach ($name in $controls) { $ui[$name].IsEnabled = -not $On }
        $ui.BtnSearch.IsEnabled = (-not $On) -and (Test-VmSearchText -Text ([string]$ui.TxtSearch.Text).Trim())
        $ui.PanelTags.IsEnabled = (-not $On) -and ($null -ne $script:Gui.Plan)
    }
    try { Update-GuiReadiness }
    catch {
        # A failed readiness check keeps Create disabled; the action that failed shows its own error
        $ui.BtnCreate.IsEnabled = $false
        Write-GuiVerbose ('readiness check failed: {0}' -f $_.Exception.Message)
    }
    if ($On) { Write-GuiVerbose ('busy: {0}' -f $ui.TxtStatus.Text) } else { Write-GuiVerbose 'window given back' }
    # Draws the window before the blocking call; once given back, nothing queued is processed here any more
    if ($On) { Update-GuiView }
}

function Write-GuiVerbose {
    # Steps of the window, shown with Show-SnapshotVM -Verbose: the last one tells where a problem happened
    param([string]$Message)
    if ($script:GuiVerbose -eq 'Continue') { Write-Verbose -Message ('GUI: {0}' -f $Message) -Verbose }
    else { Write-Verbose -Message ('GUI: {0}' -f $Message) }
}

function Invoke-GuiSafe {
    <#
    .SYNOPSIS
        Runs an action of the window: an error is logged and shown, and the window is always given back.
    #>
    param([Parameter(Mandatory = $true)][scriptblock]$Action)
    $script:Gui.Depth++
    try { & $Action }
    catch {
        $message = $_.Exception.Message
        Write-GuiVerbose ('error: {0}' -f $message)
        try {
            Write-GuiLog ('{0} {1}' -f (Get-SnapshotMessage 'GuiError'), $message)
            Set-GuiBusy -On $false
        }
        catch { Write-GuiVerbose ('error while giving the window back: {0}' -f $_.Exception.Message) }
        $null = Show-GuiMessage -Text ('{0}{1}{1}{2}' -f (Get-SnapshotMessage 'GuiError'), [Environment]::NewLine, $message) -Icon 'Error'
    }
    finally {
        $script:Gui.Depth--
        # The outermost action gives the window back in every case, unless snapshots are running (their timer does)
        if ($script:Gui.Depth -le 0 -and $script:Gui.Busy -and -not $script:Gui.Timer) {
            try { Set-GuiBusy -On $false } catch { Write-GuiVerbose ('window not given back: {0}' -f $_.Exception.Message) }
        }
    }
}

function Update-GuiSearchState {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Changes only the state of the module or the window in memory, nothing in Azure.')]
    param()
    # Search is enabled only for a text that follows the rule; a discreet hint replaces an error box,
    # and the result of the previous search goes as soon as the text changes
    $ui = $script:Gui.Ui
    $text = ([string]$ui.TxtSearch.Text).Trim()
    $valid = Test-VmSearchText -Text $text
    $ui.BtnSearch.IsEnabled = $valid -and -not $script:Gui.Busy
    $ui.TxtResultCount.Text = $(if ($text -and -not $valid) { Get-SnapshotMessage 'GuiSearchRule' } else { '' })
}

function Wait-GuiEvent {
    # Lets the window live for a moment (drawing, clicks, closing) while something runs in the background
    $frame = New-Object -TypeName Windows.Threading.DispatcherFrame
    $timer = New-Object -TypeName Windows.Threading.DispatcherTimer
    $timer.Interval = [timespan]::FromMilliseconds(100)
    $timer.Tag = $frame
    $timer.Add_Tick({ $this.Stop(); $this.Tag.Continue = $false })
    $timer.Start()
    [Windows.Threading.Dispatcher]::PushFrame($frame)
}

function Wait-GuiSignIn {
    <#
    .SYNOPSIS
        The -OnWait of a sign-in in the window: shows Cancel with the time left. Returns $true once cancelled.
    #>
    param([int]$SecondsLeft)
    $button = $script:Gui.Ui.BtnCancelSignIn
    $script:Gui.SigningIn = $true
    $button.Content = Get-SnapshotMessage 'GuiCancelSignIn' $SecondsLeft
    $button.Visibility = [Windows.Visibility]::Visible
    # Not the hourglass: there is something to click
    $script:Gui.Window.Cursor = $null
    Wait-GuiEvent
    [bool]$script:Gui.SignInCancelled
}

function Restore-GuiSession {
    <#
    .SYNOPSIS
        After a sign-in that did not succeed: goes back to the Az context used before, if there was an account.
        Returns $true when the window can go on with the previous account.
    #>
    param($Context)
    # The window was closed meanwhile: the context of the session comes back, as for any closing
    if ($script:Gui.Closed) { Restore-GuiContext; return $true }
    if (-not $script:Gui.Session -or -not $Context) { return $false }
    try { $null = Set-AzContext -Context $Context -Scope Process -WhatIf:$false -Confirm:$false -ErrorAction Stop }
    catch { Write-GuiVerbose ('previous context not restored: {0}' -f $_.Exception.Message); return $false }
    $true
}

function Connect-GuiSession {
    <#
    .SYNOPSIS
        Signs in (browser, never device code: Az shows that code in a console the window hides) and lists the subscriptions.
        The window stays alive meanwhile; a sign-in that does not succeed keeps the previous account.
    #>
    param([switch]$Reconnect)

    # Never two Azure actions at once: an action asked while another runs is ignored
    if ($script:Gui.Busy) { return }
    $ui = $script:Gui.Ui
    Set-GuiBusy -On $true -Text (Get-SnapshotMessage 'GuiConnecting')
    $notify = {
        param([string]$Message)
        # The console advice (Ctrl+C) means nothing in a window without console: say what to do here instead
        if ($Message -eq (Get-SnapshotMessage 'SignInBrowser')) { $Message = Get-SnapshotMessage 'GuiSignInBrowser' }
        Write-GuiLog $Message
        $script:Gui.Ui.TxtStatus.Text = $Message
        Update-GuiView
    }
    $choose = { param($Message, $Tenants, $CurrentTenantId) Select-GuiTenant -Message $Message -Tenants $Tenants -CurrentTenantId $CurrentTenantId }
    $onWait = { param($SecondsLeft) Wait-GuiSignIn -SecondsLeft $SecondsLeft }
    $session = $null
    $failure = $null
    $script:Gui.SignInCancelled = $false
    $context = if ($script:Gui.Session) { Get-AzContext } else { $null }
    try { $session = Initialize-AzSession -Interactive -TenantId $script:Gui.TenantId -Reconnect:$Reconnect -ChooseTenant $choose -Notify $notify -OnWait $onWait }
    catch { $failure = [string]$_.Exception.Message }
    finally {
        $script:Gui.SigningIn = $false
        $ui.BtnCancelSignIn.Visibility = [Windows.Visibility]::Collapsed
    }

    if (-not $session -and (Restore-GuiSession -Context $context)) {
        # The account, its subscriptions, the VMs and the selected VM stay as they were
        $message = $(if ($failure) { $failure } else { Get-SnapshotMessage 'SignInCancelled' })
        Write-GuiLog $message
        Set-GuiBusy -On $false -Text $message
        return
    }

    if (-not $session) {
        # A refused or cancelled sign-in is not an error of the window: say it and offer to try again
        $script:Gui.Session = $null
        $message = $(if ($failure) { $failure } else { Get-SnapshotMessage 'GuiSignInCancelled' })
        Write-GuiLog $message
        $ui.TxtAccount.Text = Get-SnapshotMessage 'GuiNotConnected'
        $ui.BtnSignIn.Visibility = [Windows.Visibility]::Visible
        $ui.ListSubscriptions.Items.Clear()
        # The VMs of the previous account must not stay clickable
        Clear-GuiVm
        $ui.GridVms.ItemsSource = $null
        $ui.TxtResultCount.Text = ''
        Set-GuiBusy -On $false -Text $message
        return
    }

    $script:Gui.Session = $session
    $ui.TxtAccount.Text = Get-SnapshotMessage 'GuiAccountValue' $session.AccountId $session.TenantName
    $ui.BtnSignIn.Visibility = [Windows.Visibility]::Collapsed
    $ui.ListSubscriptions.Items.Clear()
    foreach ($entry in @($session.Subscriptions.GetEnumerator() | Sort-Object -Property Value, Key)) {
        $box = New-Object -TypeName Windows.Controls.CheckBox
        $box.Content = [string]$entry.Value
        $box.Tag = [string]$entry.Key
        $box.IsChecked = $true
        $null = $ui.ListSubscriptions.Items.Add($box)
    }
    Clear-GuiVm
    $ui.GridVms.ItemsSource = $null
    $ui.TxtResultCount.Text = ''
    Write-GuiLog (Get-SnapshotMessage 'Connected' $session.AccountId $session.TenantName $session.Subscriptions.Count)
    Set-GuiBusy -On $false
}

function Invoke-GuiSearch {
    if ($script:Gui.Busy) { return }
    $ui = $script:Gui.Ui
    if (-not $script:Gui.Session) { $ui.TxtStatus.Text = Get-SnapshotMessage 'GuiSignInFirst'; return }
    $pattern = ([string]$ui.TxtSearch.Text).Trim()
    if (-not $pattern) { $ui.TxtStatus.Text = Get-SnapshotMessage 'GuiTypeName'; return }
    # A text that breaks the rule is not an error: Search is greyed with a hint, nothing is searched or logged
    if (-not (Test-VmSearchText -Text $pattern)) { Update-GuiSearchState; return }
    $ids = @($ui.ListSubscriptions.Items | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag })
    if ($ids.Count -eq 0) { $ui.TxtStatus.Text = Get-SnapshotMessage 'GuiNoSubscription'; return }

    Set-GuiBusy -On $true -Text (Get-SnapshotMessage 'GuiSearching')
    Clear-GuiVm
    $ui.GridVms.ItemsSource = $null
    $vms = @(Find-VmByName -Pattern $pattern -Session $script:Gui.Session -Mode $script:Gui.Config.Search.Mode -SubscriptionId $ids)
    $rows = @($vms | ForEach-Object { ConvertTo-GuiVmRow -Vm $_ -Config $script:Gui.Config })
    $ui.GridVms.ItemsSource = $rows
    # The Environment column is shown only when at least one VM found has an environment
    $hasEnvironment = @($rows | Where-Object { $_.Environment }).Count -gt 0
    (Get-GuiEnvironmentColumn).Visibility = $(if ($hasEnvironment) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed })
    $ui.TxtResultCount.Text = $(if ($rows.Count -gt 0) { Get-SnapshotMessage 'GuiVmCount' $rows.Count } else { Get-SnapshotMessage 'NoVmFound' $pattern })
    Set-GuiBusy -On $false
}

function Get-GuiEnvironmentColumn {
    # The Environment column of the VM grid, found by its binding
    @($script:Gui.Ui.GridVms.Columns | Where-Object { $_.Binding -and $_.Binding.Path.Path -eq 'Environment' })[0]
}

function Invoke-GuiSearchKey {
    # Key pressed in the search box: Enter searches. Returns $true when the key was used.
    param([Windows.Input.Key]$Key)
    if ($Key -ne [Windows.Input.Key]::Enter) { return $false }
    Invoke-GuiSafe { Invoke-GuiSearch }
    return $true
}

function Clear-GuiVm {
    $ui = $script:Gui.Ui
    $script:Gui.Row = $null
    $script:Gui.Plan = $null
    $script:Gui.Fields = @()
    $script:Gui.Boxes = @{}
    $script:Gui.Removed = @()
    $script:Gui.Cleared = @()
    $ui.TxtVmTitle.Text = Get-SnapshotMessage 'GuiNoVm'
    $ui.TxtCreate.Text = Get-SnapshotMessage 'GuiCreate'
    $ui.BtnCreate.ToolTip = $null
    $ui.TxtVmInfo.Text = ''
    $ui.ListDisks.Items.Clear()
    $ui.PanelTagRows.Children.Clear()
    $ui.PanelTags.IsEnabled = $false
    Update-GuiReadiness
}

function Select-GuiVm {
    <#
    .SYNOPSIS
        Loads the selected VM: disks with the planned snapshot names, and the tag fields.
    #>
    param([Parameter(Mandatory = $true)]$Row)

    if (-not $script:Gui.Session) { $script:Gui.Ui.TxtStatus.Text = Get-SnapshotMessage 'GuiSignInFirst'; return }
    $vm = $Row.Source
    Write-GuiVerbose ('loading VM {0} ({1} / {2})' -f $vm.Name, $vm.SubscriptionName, $vm.ResourceGroup)
    Set-GuiBusy -On $true -Text (Get-SnapshotMessage 'GuiLoadingVm' $vm.Name)
    Clear-GuiVm
    # The real Set-AzContext supports -WhatIf: the window never runs under -WhatIf, but the call stays explicit
    $null = Set-AzContext -Subscription $vm.SubscriptionId -Scope Process -WhatIf:$false -Confirm:$false -ErrorAction Stop

    # Typed values are kept for the next VM only for the rules asked once per session
    foreach ($name in @($script:Gui.Prompt.Keys)) {
        $rule = @($script:Gui.Config.Tags.Rules | Where-Object { [string]$_.Name -ieq $name } | Select-Object -First 1)
        if (-not ($rule.Count -gt 0 -and $rule[0].AskOncePerSession)) { $script:Gui.Prompt.Remove($name) }
    }
    $script:Gui.Row = $Row
    $script:Gui.Date = Get-Date
    Write-GuiVerbose 'planning the snapshots (disks, free names, tags)'
    $plan = New-GuiPlan
    $script:Gui.Plan = $plan
    $script:Gui.Fields = @(Get-SnapshotTagField -Plan $plan -Config $script:Gui.Config -RemovedTag $script:Gui.Removed)

    Write-GuiVerbose ('plan ready: {0} disk(s), {1} to create' -f @($plan.Items).Count, $plan.ToCreate)
    Show-GuiVm -Row $Row -Plan $plan
    Show-GuiTagRows
    Write-GuiLog (Get-SnapshotMessage 'GuiLoadingVm' $vm.Name)
    Set-GuiBusy -On $false
}

function New-GuiPlan {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Only builds an object in memory.')]
    param()
    $parameters = @{
        Vm = $script:Gui.Row.Source; Config = $script:Gui.Config; Session = $script:Gui.Session; Date = $script:Gui.Date
        PromptValues = @{} + $script:Gui.Prompt; RemoveTag = @($script:Gui.Removed)
    }
    $plan = New-SnapshotPlan @parameters
    # An input the user emptied writes no tag: neither its default nor a value kept for the session
    foreach ($name in @($script:Gui.Cleared)) {
        foreach ($key in @($plan.Tags.Keys | Where-Object { [string]$_ -ieq $name })) { $plan.Tags.Remove($key); $plan.Sources.Remove($key) }
    }
    $plan
}

function Show-GuiVm {
    param($Row, $Plan)

    $ui = $script:Gui.Ui
    $vm = $Row.Source
    # Title: the name, and the environment in its colour; the button names the VM it acts on
    $ui.TxtVmTitle.Inlines.Clear()
    $ui.TxtVmTitle.Inlines.Add((New-Object -TypeName Windows.Documents.Run -ArgumentList $vm.Name))
    if ($Row.Environment) {
        $environment = New-Object -TypeName Windows.Documents.Run -ArgumentList (' {0} {1}' -f [char]0x00B7, $Row.Environment)
        if ($Row.EnvironmentColor) { $environment.Foreground = (New-Object -TypeName Windows.Media.BrushConverter).ConvertFromString([string]$Row.EnvironmentColor) }
        $ui.TxtVmTitle.Inlines.Add($environment)
    }
    $create = Get-SnapshotMessage 'GuiCreateFor' $vm.Name
    $ui.TxtCreate.Text = $create
    $ui.BtnCreate.ToolTip = $create
    $lines = New-Object -TypeName 'System.Collections.Generic.List[string]'
    if ($Row.Environment) { $lines.Add(('{0} : {1}' -f (Get-SnapshotMessage 'BlockEnvironment'), $Row.Environment)) }
    $lines.Add(('{0} : {1} ({2})' -f (Get-SnapshotMessage 'BlockSubscription'), $vm.SubscriptionName, $vm.SubscriptionId))
    $lines.Add(('{0} : {1}' -f (Get-SnapshotMessage 'BlockResourceGroup'), $vm.ResourceGroup))
    $lines.Add(('{0} : {1}' -f (Get-SnapshotMessage 'BlockRegion'), $vm.Location))
    $lines.Add(('{0} : {1}' -f (Get-SnapshotMessage 'BlockSizeOs'), $Row.SizeOs))
    $lines.Add(('{0} : {1}' -f (Get-SnapshotMessage 'BlockState'), $Row.State))
    $lines.Add(('{0} : {1}    {2} : {3}' -f (Get-SnapshotMessage 'PlanType'), (Get-SnapshotMessage $Plan.Type), (Get-SnapshotMessage 'PlanExpiry'), $Plan.Expiry))
    $ui.TxtVmInfo.Text = $lines -join [Environment]::NewLine

    $ui.ListDisks.Items.Clear()
    foreach ($item in @($Plan.Items)) {
        $disk = $item.Disk
        $where = '[{0,-4} LUN {1}] {2}' -f $disk.Role, $disk.Lun, $disk.Name
        $text = if ($disk.Skip) { '{0} : {1}' -f $where, (Get-SnapshotMessage $disk.SkipReason) }
        elseif ($item.Error) { '{0} : {1}' -f $where, $item.Error }
        else { '{0} ({1}, {2}) -> {3}' -f $where, (Get-SnapshotMessage 'DiskSize' $disk.SizeGB), $disk.Sku, $item.Name }
        $null = $ui.ListDisks.Items.Add($text)
    }
}

function Show-GuiTagRows {
    <#
    .SYNOPSIS
        One row per tag field: Keep box, name, value, origin. Built once per VM, so that typing keeps the focus.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Private function that handles the whole set at once.')]
    param()
    $panel = $script:Gui.Ui.PanelTagRows
    $panel.Children.Clear()
    $script:Gui.Boxes = @{}
    foreach ($field in @($script:Gui.Fields)) {
        $grid = New-Object -TypeName Windows.Controls.Grid
        $grid.Margin = New-Object -TypeName Windows.Thickness -ArgumentList 0, 1, 0, 1
        foreach ($width in 60, 150, -1, 110) {
            $column = New-Object -TypeName Windows.Controls.ColumnDefinition
            $column.Width = $(if ($width -lt 0) { New-Object -TypeName Windows.GridLength -ArgumentList 1, ([Windows.GridUnitType]::Star) } else { New-Object -TypeName Windows.GridLength -ArgumentList $width })
            $grid.ColumnDefinitions.Add($column)
        }

        $keep = New-Object -TypeName Windows.Controls.CheckBox
        $keep.IsChecked = [bool]$field.Keep
        $keep.IsEnabled = ($field.Kind -eq 'VmCopied')
        $keep.Tag = $field
        $keep.VerticalAlignment = 'Center'
        $keep.Add_Click({ Invoke-GuiSafe { Set-GuiTagKept -Field $this.Tag -Keep ([bool]$this.IsChecked) } })

        $name = New-Object -TypeName Windows.Controls.TextBlock
        $name.Text = $field.Name
        $name.VerticalAlignment = 'Center'
        $name.TextTrimming = 'CharacterEllipsis'
        [Windows.Controls.Grid]::SetColumn($name, 1)

        $value = New-Object -TypeName Windows.Controls.TextBox
        $value.Text = $field.Value
        $value.Tag = $field
        $value.IsReadOnly = ($field.Kind -ne 'Input')
        if ($value.IsReadOnly) { $value.Foreground = [Windows.Media.Brushes]::DimGray; $value.Background = [Windows.Media.Brushes]::WhiteSmoke }
        $value.Add_TextChanged({ Invoke-GuiSafe { Set-GuiTagValue -Field $this.Tag -Value ([string]$this.Text) } })
        [Windows.Controls.Grid]::SetColumn($value, 2)
        $script:Gui.Boxes[$field.Name] = $value

        $origin = New-Object -TypeName Windows.Controls.TextBlock
        $origin.Text = $field.Origin
        $origin.Foreground = [Windows.Media.Brushes]::Gray
        $origin.VerticalAlignment = 'Center'
        $origin.Margin = New-Object -TypeName Windows.Thickness -ArgumentList 8, 0, 0, 0
        [Windows.Controls.Grid]::SetColumn($origin, 3)

        foreach ($child in $keep, $name, $value, $origin) { $null = $grid.Children.Add($child) }
        $null = $panel.Children.Add($grid)
    }
    Update-GuiReadiness
}

function Set-GuiTagKept {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Changes only the state of the module or the window in memory, nothing in Azure.')]
    param($Field, [bool]$Keep)
    $Field.Keep = $Keep
    $others = @($script:Gui.Removed | Where-Object { $_ -ine $Field.Name })
    $script:Gui.Removed = $(if ($Keep) { $others } else { @($others) + @($Field.Name) })
    Update-GuiReadiness
}

function Set-GuiTagValue {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Changes only the state of the module or the window in memory, nothing in Azure.')]
    param($Field, [string]$Value)
    if ($Field.Kind -ne 'Input') { return }
    $Field.Value = $Value
    $others = @($script:Gui.Cleared | Where-Object { $_ -ine $Field.Name })
    if ([string]::IsNullOrWhiteSpace($Value)) {
        # Emptied: neither a default nor a value kept for the session may come back at creation
        $script:Gui.Prompt.Remove($Field.Name)
        Clear-SnapshotPromptCache -Name $Field.Name
        $script:Gui.Cleared = @($others) + @($Field.Name)
    }
    else {
        $script:Gui.Prompt[$Field.Name] = $Value.Trim()
        $script:Gui.Cleared = $others
    }
    Update-GuiReadiness
}

function Update-GuiReadiness {
    <#
    .SYNOPSIS
        Required inputs left empty in red, the reason shown, and Create enabled only when everything is ready.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Changes only the state of the module or the window in memory, nothing in Azure.')]
    param()
    $ui = $script:Gui.Ui
    if (-not $script:Gui.Plan) {
        $ui.TxtHint.Text = ''
        $ui.BtnCreate.IsEnabled = $false
        return
    }
    $ready = Test-SnapshotReady -Plan $script:Gui.Plan -Fields @($script:Gui.Fields)
    $missingBrush = New-Object -TypeName Windows.Media.SolidColorBrush -ArgumentList ([Windows.Media.Color]::FromRgb(0xFD, 0xE7, 0xE9))
    foreach ($field in @($script:Gui.Fields | Where-Object { $_.Kind -eq 'Input' })) {
        $box = $script:Gui.Boxes[$field.Name]
        if (-not $box) { continue }
        $box.Background = $(if ($ready.Missing -contains $field.Name) { $missingBrush } else { [Windows.Media.Brushes]::White })
    }
    $ui.TxtHint.Text = $ready.Reason
    $ui.BtnCreate.IsEnabled = $ready.CanCreate -and -not $script:Gui.Busy
}

function Start-GuiSnapshot {
    <#
    .SYNOPSIS
        Confirms (No by default), then launches one job per disk; a timer collects them without freezing the window.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Asks a Yes/No question before it creates anything.')]
    param()
    if ($script:Gui.Busy -or -not $script:Gui.Row) { return }

    # Planned again with the final values and a fresh date: the names stay free and the dates right.
    # The disks on screen show these final names, and the question lists them: what is shown is what is created.
    Set-GuiBusy -On $true -Text (Get-SnapshotMessage 'GuiLoadingVm' $script:Gui.Row.Name)
    $script:Gui.Date = Get-Date
    $plan = New-GuiPlan
    $script:Gui.Plan = $plan
    Show-GuiVm -Row $script:Gui.Row -Plan $plan
    Set-GuiBusy -On $false
    # Readiness follows the fields on screen: a required field left empty stays missing, even with a default
    $ready = Test-SnapshotReady -Plan $plan -Fields @($script:Gui.Fields)
    if (-not $ready.CanCreate) { $null = Show-GuiMessage -Text $ready.Reason -Icon 'Warning'; return }

    $names = @($plan.Items | Where-Object { -not $_.Disk.Skip -and -not $_.Error } | ForEach-Object { '  {0}' -f $_.Name })
    $question = @(Get-SnapshotMessage 'GuiConfirmCreate' $plan.ToCreate $plan.Vm.Name) + @('') + $names -join [Environment]::NewLine
    Write-GuiVerbose ('confirmation asked for {0} snapshot(s)' -f $plan.ToCreate)
    if (-not (Show-GuiMessage -Text $question -Icon 'Question' -YesNo)) { Write-GuiVerbose 'confirmation: No'; Write-GuiLog (Get-SnapshotMessage 'Cancelled'); return }

    $script:Gui.Ui.GridResults.ItemsSource = $null
    Set-GuiBusy -On $true -Text (Get-SnapshotMessage 'GuiCreating' $plan.ToCreate)
    $start = Start-SnapshotPlan -Plan $plan -Config $script:Gui.Config
    $script:Gui.Results = @($start.Results)
    $script:Gui.Launched = @($start.Launched)
    Write-GuiVerbose ('jobs launched: {0}, results already known: {1}' -f $script:Gui.Launched.Count, $script:Gui.Results.Count)

    $timer = New-Object -TypeName Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromSeconds(2)
    $timer.Add_Tick({
            $running = @($script:Gui.Launched | Where-Object { [string]$_.Job.State -in @('NotStarted', 'Running') })
            if ($running.Count -eq 0) { Invoke-GuiSafe { Complete-GuiSnapshot } }
        })
    $script:Gui.Timer = $timer
    $timer.Start()
}

function Complete-GuiSnapshot {
    <#
    .SYNOPSIS
        Collects the jobs, shows the results, writes the report and gives the window back.
    #>
    if ($script:Gui.Timer) { $script:Gui.Timer.Stop(); $script:Gui.Timer = $null }
    $plan = $script:Gui.Plan
    $results = New-Object -TypeName 'System.Collections.Generic.List[object]'
    foreach ($result in @($script:Gui.Results)) { $results.Add($result) }
    try {
        if (@($script:Gui.Launched).Count -gt 0) {
            $received = @(Receive-SnapshotJob -Launched @($script:Gui.Launched) -VmName $plan.Vm.Name -Subscription $plan.Vm.SubscriptionName -ResourceGroupName $plan.TargetGroup)
            foreach ($result in $received) { $results.Add($result) }
        }
    }
    finally { $script:Gui.Launched = @() }

    $script:Gui.Results = $results.ToArray()
    Write-GuiVerbose ('jobs collected: {0} result(s)' -f $results.Count)
    $script:Gui.Ui.GridResults.ItemsSource = $script:Gui.Results
    foreach ($result in $script:Gui.Results) {
        $shown = if ($result.SnapshotName) { $result.SnapshotName } else { $result.DiskName }
        $line = '[{0}] {1}' -f $result.Status, $shown
        if ($result.Message) { $line = '{0} : {1}' -f $line, $result.Message }
        Write-GuiLog $line
    }

    $report = $null
    $reportError = $null
    if ($script:Gui.Config.Report.Enabled -and $results.Count -gt 0) {
        # The snapshots exist by now: a report that cannot be written must not hide the results
        try {
            $report = Export-SnapshotReport -Results $script:Gui.Results -VmName $plan.Vm.Name -Config $script:Gui.Config -Date $script:Gui.Date
            Write-GuiLog (Get-SnapshotMessage 'ReportWritten' $report)
        }
        catch {
            $reportError = Get-SnapshotMessage 'ReportFailed' $_.Exception.Message
            Write-GuiLog $reportError
        }
    }
    # The names of this run are now taken: the disks on screen show those of the next run
    try {
        $script:Gui.Date = Get-Date
        $next = New-GuiPlan
        $script:Gui.Plan = $next
        Show-GuiVm -Row $script:Gui.Row -Plan $next
    }
    catch { Write-GuiLog ('{0} {1}' -f (Get-SnapshotMessage 'GuiError'), $_.Exception.Message) }
    Set-GuiBusy -On $false

    $ok = @($script:Gui.Results | Where-Object { $_.Status -eq 'OK' }).Count
    $failed = @($script:Gui.Results | Where-Object { $_.Status -eq 'Failed' }).Count
    $text = if ($failed -gt 0) { Get-SnapshotMessage 'GuiDoneFailed' $ok $failed } else { Get-SnapshotMessage 'GuiDoneOk' $ok $plan.Vm.Name }
    if ($report) { $text = '{0}{1}{1}{2}' -f $text, [Environment]::NewLine, (Get-SnapshotMessage 'ReportWritten' $report) }
    if ($reportError) { $text = '{0}{1}{1}{2}' -f $text, [Environment]::NewLine, $reportError }
    $null = Show-GuiMessage -Text $text -Icon $(if ($failed -gt 0 -or $reportError) { 'Warning' } else { 'Information' })
}

function Test-GuiCanClose {
    <#
    .SYNOPSIS
        While snapshots are being created, asks before closing (No by default). They go on in Azure anyway.
        A sign-in in progress is cancelled, without any question.
    #>
    if ($script:Gui.SigningIn) { $script:Gui.SignInCancelled = $true }
    if (@($script:Gui.Launched).Count -eq 0) { return $true }
    return [bool](Show-GuiMessage -Text (Get-SnapshotMessage 'GuiCloseWhileRunning') -Icon 'Warning' -YesNo)
}

function Restore-GuiContext {
    # The window switches the Az context to the subscription of each VM: the context of the session comes back at the end
    if (-not ($script:Gui -and $script:Gui.Session -and $script:Gui.Session.Context)) { return }
    try { $null = Set-AzContext -Context $script:Gui.Session.Context -Scope Process -WhatIf:$false -Confirm:$false -ErrorAction Stop }
    catch { Write-Verbose $_.Exception.Message }
}

function Set-GuiWindowSize {
    <#
    .SYNOPSIS
        Opens the window centred and never larger than the work area of the screen (taskbar excluded).
    .DESCRIPTION
        At 150 % scaling, a 1080p screen leaves about 1280 x 690 units: a fixed 1100 x 900 window went
        off the screen. Only the opening size is limited: the window can still be resized and maximized.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Changes only the state of the module or the window in memory, nothing in Azure.')]
    param(
        [Parameter(Mandatory = $true)][Windows.Window]$Window,
        [Parameter(Mandatory = $true)][Windows.Rect]$WorkArea
    )

    $Window.MinWidth = [Math]::Min(900, $WorkArea.Width)
    $Window.MinHeight = [Math]::Min(600, $WorkArea.Height)
    $Window.Width = [Math]::Min(1100, $WorkArea.Width)
    $Window.Height = [Math]::Min(900, $WorkArea.Height)
    $Window.WindowStartupLocation = [Windows.WindowStartupLocation]::Manual
    $Window.Left = $WorkArea.Left + ($WorkArea.Width - $Window.Width) / 2
    $Window.Top = $WorkArea.Top + ($WorkArea.Height - $Window.Height) / 2
}
