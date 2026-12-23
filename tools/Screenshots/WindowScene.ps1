# Opens the real window on the fake Azure, plays a snapshot from the search to the results, and captures each step.
# Started by tools\New-Screenshots.ps1, in an STA Windows PowerShell.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Shared with the module and the fake Az cmdlets, in a process started for one capture.')]
param(
    [Parameter(Mandatory = $true)][ValidateSet('en', 'fr')][string]$Language,
    [Parameter(Mandatory = $true)][string]$OutputPath
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Drawing
Add-Type -Path (Join-Path -Path $PSScriptRoot -ChildPath 'WindowCapture.cs') -ReferencedAssemblies System.Drawing
. (Join-Path -Path $PSScriptRoot -ChildPath 'DemoAzure.ps1') -Language $Language

# One required tag asked to the user, on top of the default rules
$settings = Join-Path -Path $global:DemoFolder -ChildPath 'demo.psd1'
Set-Content -LiteralPath $settings -Value @"
@{ Tags = @{ Rules = @(
    @{ Name = 'Ticket'; Source = 'Prompt'; Required = `$true }
    @{ Name = 'CreatedBy'; Source = 'Computed'; Value = 'Account' }
    @{ Name = 'CreatedOn'; Source = 'Computed'; Value = 'Today' }
    @{ Name = 'ExpiresOn'; Source = 'Computed'; Value = 'Expiry' }
) } }
"@

$global:DemoScene = @{ Step = 'search'; Wait = 0; Ticks = 0; Error = $null; Output = $OutputPath; Suffix = $Language }

& (Get-Module -Name SnapshotVM) {
    function script:Save-DemoImage([string]$Name, [Drawing.Bitmap]$Image) {
        [WindowCapture]::Save($Image, (Join-Path -Path $global:DemoScene.Output -ChildPath ('{0}.{1}.png' -f $Name, $global:DemoScene.Suffix)))
    }
    function script:Get-DemoHandle { (New-Object -TypeName Windows.Interop.WindowInteropHelper -ArgumentList $script:Gui.Window).Handle }
    function script:Start-DemoAction([scriptblock]$Action) {
        # Later, not inside the tick: a message box blocks the action that opens it, never the timer
        $null = $script:Gui.Window.Dispatcher.BeginInvoke([Action]$Action, [Windows.Threading.DispatcherPriority]::Background)
    }
    function script:Set-DemoStep([string]$Step, [int]$Wait = 3) { $global:DemoScene.Step = $Step; $global:DemoScene.Wait = $Wait }

    function script:Invoke-DemoStep {
        $scene = $global:DemoScene
        if (++$scene.Ticks -gt 200) { throw ('Nothing more happens at the step "{0}".' -f $scene.Step) }
        if (-not ($script:Gui -and $script:Gui.Session)) { return }
        if ($scene.Wait -gt 0) { $scene.Wait--; return }
        $ui = $script:Gui.Ui
        $dialog = [WindowCapture]::Find($PID, '#32770', 'SnapshotVM')
        switch ($scene.Step) {
            'search' {
                $handle = Get-DemoHandle
                [WindowCapture]::SquareCorners($handle)
                [Windows.Interop.HwndSource]::FromHwnd($handle).AddHook([Delegate]::CreateDelegate([Windows.Interop.HwndSourceHook], [WindowCapture].GetMethod('AllowAnySize')))
                $script:Gui.Window.Top = 0; $script:Gui.Window.Width = 1100; $script:Gui.Window.Height = 940
                # WPF also limits its content to the height of the screen, in private fields without any setting
                foreach ($field in '_trackMaxWidthDeviceUnits', '_trackMaxHeightDeviceUnits') {
                    [Windows.Window].GetField($field, [Reflection.BindingFlags]'Instance, NonPublic').SetValue($script:Gui.Window, [double]8000)
                }
                $script:Gui.Window.InvalidateMeasure()
                $ui.TxtSearch.Text = 'vm-app'
                Start-DemoAction { Invoke-GuiSafe { Invoke-GuiSearch } }
                Set-DemoStep 'list'
            }
            'list' {
                if ($ui.GridVms.Items.Count -eq 0) { return }
                Save-DemoImage 'window-list' ([WindowCapture]::Capture((Get-DemoHandle)))
                Start-DemoAction { $script:Gui.Ui.GridVms.SelectedItem = @($script:Gui.Ui.GridVms.Items | Where-Object { $_.Name -eq 'vm-app-prod-01' })[0] }
                Set-DemoStep 'selected'
            }
            'selected' {
                if (-not $script:Gui.Plan -or $script:Gui.Busy) { return }
                Save-DemoImage 'window-selected' ([WindowCapture]::Capture((Get-DemoHandle)))
                $script:Gui.Boxes['Ticket'].Text = 'CHG-1234'
                Set-DemoStep 'create'
            }
            'create' {
                Start-DemoAction { $script:Gui.Ui.BtnCreate.RaiseEvent((New-Object -TypeName Windows.RoutedEventArgs -ArgumentList ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
                Set-DemoStep 'confirm'
            }
            'confirm' {
                if ($dialog -eq [IntPtr]::Zero) { return }
                [WindowCapture]::SquareCorners($dialog)
                Set-DemoStep 'question'
            }
            'question' {
                # A few ticks after the box opened: the window behind it is drawn again by now
                $script:Gui.Window.Dispatcher.Invoke([Action] {}, [Windows.Threading.DispatcherPriority]::ContextIdle)
                Save-DemoImage 'window-confirm' ([WindowCapture]::Overlay([WindowCapture]::Capture((Get-DemoHandle)), [WindowCapture]::Capture($dialog)))
                [WindowCapture]::Answer($dialog, 6)
                Set-DemoStep 'done'
            }
            'done' {
                # The box that announces the end
                if ($dialog -eq [IntPtr]::Zero) { return }
                [WindowCapture]::Answer($dialog, 2)
                Set-DemoStep 'results'
            }
            'results' {
                if ($dialog -ne [IntPtr]::Zero -or $script:Gui.Busy) { return }
                Save-DemoImage 'window-results' ([WindowCapture]::Capture((Get-DemoHandle)))
                Set-DemoStep 'end'
                $script:Gui.Window.Close()
            }
        }
    }

    $script:DemoTimer = New-Object -TypeName Windows.Threading.DispatcherTimer
    $script:DemoTimer.Interval = [TimeSpan]::FromMilliseconds(250)
    $script:DemoTimer.Add_Tick({
            try { Invoke-DemoStep }
            catch {
                $global:DemoScene.Error = '{0} {1}' -f $_.Exception.Message, $_.ScriptStackTrace
                $script:DemoTimer.Stop()
                [Environment]::ExitCode = 1
                [Console]::Error.WriteLine($global:DemoScene.Error)
                Remove-Item -LiteralPath $global:DemoFolder -Recurse -Force -ErrorAction SilentlyContinue
                [Environment]::Exit(1)
            }
        })
    $script:DemoTimer.Start()
}

try { Show-SnapshotVM -ConfigPath $settings }
finally { Remove-Item -LiteralPath $global:DemoFolder -Recurse -Force -ErrorAction SilentlyContinue }
if ($global:DemoScene.Step -ne 'end') { exit 1 }
