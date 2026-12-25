BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\AzStubs.ps1')
    Import-SnapshotModule

    $script:Sub1 = '00000000-0000-0000-0000-000000000001'
    $script:Sub2 = '00000000-0000-0000-0000-000000000002'
    $script:CanCreateWindow = ($env:OS -eq 'Windows_NT') -and ([Threading.Thread]::CurrentThread.ApartmentState -eq 'STA')
    if ($script:CanCreateWindow) { Add-Type -AssemblyName PresentationFramework }

    function New-GraphRow {
        param([string]$Name = 'vm-app-prod-01', [string]$SubscriptionId = $script:Sub1)
        [pscustomobject]@{
            name = $Name; resourceGroup = 'rg-demo'; subscriptionId = $SubscriptionId; location = 'canadacentral'
            id = "/subscriptions/$SubscriptionId/resourceGroups/rg-demo/providers/Microsoft.Compute/virtualMachines/$Name"
            tags = [pscustomobject]@{ Project = 'Demo' }; vmSize = 'Standard_B2s'; osType = 'Linux'; diskCount = 4; powerState = 'PowerState/running'
        }
    }

    function New-ManagedDisk {
        param([int]$Lun, [string]$Name)
        [pscustomobject]@{ Lun = $Lun; Name = $Name; DiffDiskSettings = $null; ManagedDisk = [pscustomobject]@{ Id = "/subscriptions/$script:Sub1/resourceGroups/rg-demo/providers/Microsoft.Compute/disks/$Name" } }
    }

    # OS disk, two managed data disks and one unmanaged disk
    function New-FakeAzVm {
        [pscustomobject]@{ StorageProfile = [pscustomobject]@{
                OsDisk    = (New-ManagedDisk -Lun 0 -Name 'vm-app-prod-01-osdisk')
                DataDisks = @((New-ManagedDisk -Lun 0 -Name 'data-a'), (New-ManagedDisk -Lun 1 -Name 'data-b'), [pscustomobject]@{ Lun = 2; Name = 'legacy-vhd'; ManagedDisk = $null })
            }
        }
    }

    # Runs a script block in the module, on a fresh window that is never shown
    function Invoke-Gui {
        param([scriptblock]$Script, [object[]]$Rules)
        InModuleScope SnapshotVM -Parameters @{ Script = $Script; Rules = $Rules } {
            param($Script, $Rules)
            $config = Get-SnapshotConfig
            if ($Rules) { $config.Tags.Rules = @($config.Tags.Rules) + $Rules }
            $null = New-SnapshotWindow -Config $config
            try { & ([scriptblock]::Create($Script.ToString())) }
            finally {
                if ($script:Gui.Timer) { $script:Gui.Timer.Stop() }
                $script:Gui.Window.Close()
            }
        }
    }
}

Describe 'Show-SnapshotVM' {
    BeforeEach {
        if (-not $script:CanCreateWindow) { Set-ItResult -Skipped -Because 'WPF needs Windows and an STA thread'; return }
        $env:SNAPSHOTVM_TEST_SAVED = $env:SNAPSHOTVM_CONFIG
        $env:SNAPSHOTVM_CONFIG = $null
        $documents = Join-Path -Path $TestDrive -ChildPath ('docs-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $documents | Out-Null
        InModuleScope SnapshotVM { Clear-SnapshotPromptCache }
        Use-DirectSignIn

        Mock -CommandName Get-DocumentsFolder -ModuleName SnapshotVM -MockWith { $documents }.GetNewClosure()
        Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }
        Mock -CommandName Show-GuiMessage -ModuleName SnapshotVM -MockWith { $true }
        Mock -CommandName Update-AzConfig -ModuleName SnapshotVM -MockWith { }
        Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith {
            [pscustomobject]@{ Name = 'original'; Account = [pscustomobject]@{ Id = 'user@example.invalid' }; Tenant = [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000009' } }
        }
        Mock -CommandName Get-AzSubscription -ModuleName SnapshotVM -MockWith {
            [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000001'; Name = 'sub-demo'; State = 'Enabled' }
            [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000002'; Name = 'sub-lab'; State = 'Enabled' }
        }
        Mock -CommandName Get-AzTenant -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000009'; Name = 'Lab tenant'; DefaultDomain = 'lab.example.invalid' } }
        Mock -CommandName Set-AzContext -ModuleName SnapshotVM -MockWith { }
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Data = @(New-GraphRow); SkipToken = $null } }
        Mock -CommandName Get-AzVM -ModuleName SnapshotVM -MockWith { New-FakeAzVm }
        Mock -CommandName Get-AzDisk -ModuleName SnapshotVM -MockWith {
            [pscustomobject]@{
                Name = $DiskName; Location = 'canadacentral'; DiskSizeGB = 64; Sku = [pscustomobject]@{ Name = 'Premium_LRS' }
                Id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/$ResourceGroupName/providers/Microsoft.Compute/disks/$DiskName"
            }
        }
        Mock -CommandName Get-AzSnapshot -ModuleName SnapshotVM -MockWith { $null }
        Mock -CommandName New-AzSnapshotConfig -ModuleName SnapshotVM -MockWith {
            # As strict as the real cmdlet: a [hashtable] of real strings only
            if ($PSBoundParameters.ContainsKey('Tag')) { Assert-StrictTagTable -Tag $Tag }
            [pscustomobject]@{ Tag = $Tag }
        }
        Mock -CommandName New-AzSnapshot -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Id = 1; Name = $SnapshotName; State = 'Completed' } }
        Mock -CommandName Wait-Job -ModuleName SnapshotVM -RemoveParameterType Job -MockWith { $Job }
        Mock -CommandName Receive-Job -ModuleName SnapshotVM -RemoveParameterType Job -MockWith { }
        Mock -CommandName Remove-Job -ModuleName SnapshotVM -RemoveParameterType Job -MockWith { }
    }

    AfterEach {
        $env:SNAPSHOTVM_CONFIG = $env:SNAPSHOTVM_TEST_SAVED
        $env:SNAPSHOTVM_TEST_SAVED = $null
    }

    Context 'connection' {
        It 'shows the account and the tenant, and ticks every subscription' {
            $state = Invoke-Gui {
                Connect-GuiSession
                [pscustomobject]@{
                    Account = $script:Gui.Ui.TxtAccount.Text; SignIn = $script:Gui.Ui.BtnSignIn.Visibility
                    Subscriptions = @($script:Gui.Ui.ListSubscriptions.Items | ForEach-Object { '{0}={1}' -f $_.Content, $_.IsChecked })
                }
            }
            $state.Account | Should -BeLike '*user@example.invalid*Lab tenant*'
            [string]$state.SignIn | Should -BeExactly 'Collapsed'
            $state.Subscriptions | Should -Be @('sub-demo=True', 'sub-lab=True')
            Should -Invoke Update-AzConfig -ModuleName SnapshotVM -Times 0
        }

        It 'keeps the window usable with a sign-in button when the sign-in is refused' {
            Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith { $null }
            Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { throw 'AADSTS90002: Tenant not found.' }
            $state = Invoke-Gui {
                Connect-GuiSession
                [pscustomobject]@{ Session = $script:Gui.Session; SignIn = $script:Gui.Ui.BtnSignIn.Visibility; Log = $script:Gui.Ui.TxtLog.Text; Busy = $script:Gui.Busy }
            }
            $state.Session | Should -BeNullOrEmpty
            [string]$state.SignIn | Should -BeExactly 'Visible'
            $state.Log | Should -BeLike '*AADSTS90002*'
            $state.Busy | Should -BeFalse
        }
    }

    Context 'sign-in page closed without signing in' {
        BeforeEach {
            Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith {
                if (-not $global:SnapshotTestNoAccount) { [pscustomobject]@{ Name = 'original'; Account = [pscustomobject]@{ Id = 'user@example.invalid' }; Tenant = [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000009' } } }
            }
        }
        AfterEach {
            Remove-Variable -Name SnapshotTestNoAccount -Scope Global -ErrorAction SilentlyContinue
            InModuleScope SnapshotVM { $script:SignInTimeoutSeconds = 120 }
        }

        It 'Change account stays alive, and Cancel keeps the account, the subscriptions and the selected VM' {
            Use-EndlessSignIn
            $state = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                Select-GuiVm -Row $script:Gui.Ui.GridVms.Items[0]
                # The timer runs on the thread of the window: it ticks, and clicks Cancel, only if the window is alive
                $script:Ticks = 0
                $timer = New-Object -TypeName Windows.Threading.DispatcherTimer
                $timer.Interval = [timespan]::FromMilliseconds(100)
                $timer.Add_Tick({
                        $script:Ticks++
                        if ($script:Ticks -lt 10) { return }
                        $this.Stop()
                        $script:During = [pscustomobject]@{ Cancel = [string]$script:Gui.Ui.BtnCancelSignIn.Visibility; Text = [string]$script:Gui.Ui.BtnCancelSignIn.Content; Account = $script:Gui.Ui.BtnAccount.IsEnabled; Create = $script:Gui.Ui.BtnCreate.IsEnabled }
                        $script:Gui.Ui.BtnCancelSignIn.RaiseEvent((New-Object -TypeName Windows.RoutedEventArgs -ArgumentList ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
                    })
                $timer.Start()
                $clock = [Diagnostics.Stopwatch]::StartNew()
                Connect-GuiSession -Reconnect
                [pscustomobject]@{
                    Seconds = $clock.Elapsed.TotalSeconds; During = $script:During; After = [string]$script:Gui.Ui.BtnCancelSignIn.Visibility; Busy = $script:Gui.Busy
                    Account = $script:Gui.Ui.TxtAccount.Text; SignIn = [string]$script:Gui.Ui.BtnSignIn.Visibility; Session = $script:Gui.Session.AccountId
                    Subscriptions = $script:Gui.Ui.ListSubscriptions.Items.Count; Vms = $script:Gui.Ui.GridVms.Items.Count; Plan = $script:Gui.Plan.ToCreate
                    Create = $script:Gui.Ui.BtnCreate.IsEnabled; Log = $script:Gui.Ui.TxtLog.Text
                }
            }
            $state.Seconds | Should -BeLessThan 30
            $state.During.Cancel | Should -BeExactly 'Visible'
            $state.During.Text | Should -Match '1[12]\d s'
            $state.During.Account | Should -BeFalse
            $state.During.Create | Should -BeFalse
            $state.After | Should -BeExactly 'Collapsed'
            $state.Busy | Should -BeFalse
            $state.Account | Should -BeLike '*user@example.invalid*'
            $state.SignIn | Should -BeExactly 'Collapsed'
            $state.Session | Should -BeExactly 'user@example.invalid'
            $state.Subscriptions | Should -Be 2
            $state.Vms | Should -Be 1
            $state.Plan | Should -Be 3
            $state.Create | Should -BeTrue
            $state.Log | Should -BeLike '*Sign-in cancelled.*previous connection is kept: user@example.invalid*'
            # The context goes back to the one in use before, not only the text on screen
            Should -Invoke Set-AzContext -ModuleName SnapshotVM -ParameterFilter { $Context.Name -eq 'original' }
        }

        It 'gives up by itself after the time limit, and keeps the account' {
            Use-EndlessSignIn -TimeoutSeconds 1
            $state = Invoke-Gui {
                Connect-GuiSession
                Connect-GuiSession -Reconnect
                [pscustomobject]@{ Busy = $script:Gui.Busy; Session = $script:Gui.Session.AccountId; Subscriptions = $script:Gui.Ui.ListSubscriptions.Items.Count; Log = $script:Gui.Ui.TxtLog.Text }
            }
            $state.Busy | Should -BeFalse
            $state.Session | Should -BeExactly 'user@example.invalid'
            $state.Subscriptions | Should -Be 2
            $state.Log | Should -BeLike '*No answer*previous connection is kept*'
        }

        It 'keeps the account when the sign-in is refused' {
            Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { throw 'AADSTS50058: sign-in failed.' }
            $state = Invoke-Gui {
                Connect-GuiSession
                Connect-GuiSession -Reconnect
                [pscustomobject]@{ Session = $script:Gui.Session.AccountId; Subscriptions = $script:Gui.Ui.ListSubscriptions.Items.Count; Log = $script:Gui.Ui.TxtLog.Text }
            }
            $state.Session | Should -BeExactly 'user@example.invalid'
            $state.Subscriptions | Should -Be 2
            $state.Log | Should -BeLike '*AADSTS50058*previous connection is kept*'
        }

        It 'shows no account when the previous connection cannot be restored' {
            Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { throw 'AADSTS50058: sign-in failed.' }
            Mock -CommandName Set-AzContext -ModuleName SnapshotVM -MockWith { throw 'No token' }
            $state = Invoke-Gui {
                Connect-GuiSession
                Connect-GuiSession -Reconnect
                [pscustomobject]@{ Session = $script:Gui.Session; Subscriptions = $script:Gui.Ui.ListSubscriptions.Items.Count; SignIn = [string]$script:Gui.Ui.BtnSignIn.Visibility }
            }
            $state.Session | Should -BeNullOrEmpty
            $state.Subscriptions | Should -Be 0
            $state.SignIn | Should -BeExactly 'Visible'
        }

        It 'at the first start, without any account, gives the window back with the Sign in button' {
            $global:SnapshotTestNoAccount = $true
            Use-EndlessSignIn -TimeoutSeconds 1
            $state = Invoke-Gui {
                Connect-GuiSession
                [pscustomobject]@{ Busy = $script:Gui.Busy; SignIn = [string]$script:Gui.Ui.BtnSignIn.Visibility; Enabled = $script:Gui.Ui.BtnSignIn.IsEnabled; Cancel = [string]$script:Gui.Ui.BtnCancelSignIn.Visibility; Log = $script:Gui.Ui.TxtLog.Text }
            }
            $state.Busy | Should -BeFalse
            $state.SignIn | Should -BeExactly 'Visible'
            $state.Enabled | Should -BeTrue
            $state.Cancel | Should -BeExactly 'Collapsed'
            $state.Log | Should -BeLike '*No answer*'
            $state.Log | Should -Not -BeLike '*previous connection*'
        }

        It 'closing the window stops the sign-in, without any question' {
            Use-EndlessSignIn
            $state = Invoke-Gui {
                Connect-GuiSession
                $timer = New-Object -TypeName Windows.Threading.DispatcherTimer
                $timer.Interval = [timespan]::FromMilliseconds(500)
                $timer.Add_Tick({ $this.Stop(); $script:Gui.Window.Close() })
                $timer.Start()
                $clock = [Diagnostics.Stopwatch]::StartNew()
                Connect-GuiSession -Reconnect
                [pscustomobject]@{ Seconds = $clock.Elapsed.TotalSeconds; Closed = $script:Gui.Closed }
            }
            $state.Seconds | Should -BeLessThan 30
            $state.Closed | Should -BeTrue
            Should -Invoke Show-GuiMessage -ModuleName SnapshotVM -Times 0
        }
    }

    Context 'search' {
        It 'fills the grid and counts the VMs' {
            $state = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                [pscustomobject]@{ Count = $script:Gui.Ui.GridVms.Items.Count; Text = $script:Gui.Ui.TxtResultCount.Text; First = $script:Gui.Ui.GridVms.Items[0].Name }
            }
            $state.Count | Should -Be 1
            $state.First | Should -BeExactly 'vm-app-prod-01'
            $state.Text | Should -BeLike '1 VM*'
        }

        It 'searches only in the ticked subscriptions' {
            $null = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.ListSubscriptions.Items[1].IsChecked = $false
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
            }
            Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { @($Subscription) -contains $script:Sub1 -and @($Subscription) -notcontains $script:Sub2 }
        }

        It 'shows an Azure error and stays usable' {
            Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -MockWith { throw 'Throttled by Resource Graph' }
            $state = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSafe { Invoke-GuiSearch }
                [pscustomobject]@{ Busy = $script:Gui.Busy; SearchEnabled = $script:Gui.Ui.BtnSearch.IsEnabled; Log = $script:Gui.Ui.TxtLog.Text }
            }
            $state.Busy | Should -BeFalse
            $state.SearchEnabled | Should -BeTrue
            $state.Log | Should -BeLike '*Throttled by Resource Graph*'
            Should -Invoke Show-GuiMessage -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Icon -eq 'Error' -and $Text -like '*Throttled*' }
        }
    }

    Context 'selection and tags' {
        It 'lists the disks with the planned names and blocks Create while a required tag is empty' {
            $state = Invoke-Gui -Rules @(@{ Name = 'Ticket'; Source = 'Prompt' }) {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                Select-GuiVm -Row $script:Gui.Ui.GridVms.Items[0]
                $before = [pscustomobject]@{
                    Disks = @($script:Gui.Ui.ListDisks.Items); Create = $script:Gui.Ui.BtnCreate.IsEnabled; Hint = $script:Gui.Ui.TxtHint.Text
                    Color = $script:Gui.Boxes['Ticket'].Background.ToString()
                }
                $script:Gui.Boxes['Ticket'].Text = 'CHG-1'
                [pscustomobject]@{ Before = $before; Create = $script:Gui.Ui.BtnCreate.IsEnabled; Hint = $script:Gui.Ui.TxtHint.Text; Prompt = $script:Gui.Prompt['Ticket'] }
            }
            $state.Before.Disks.Count | Should -Be 4
            ($state.Before.Disks -join "`n") | Should -BeLike '*Snapshot-vm-app-prod-01-osdisk-*'
            ($state.Before.Disks -join "`n") | Should -BeLike '*legacy-vhd*'
            $state.Before.Create | Should -BeFalse
            $state.Before.Hint | Should -BeLike '*Ticket*'
            $state.Before.Color | Should -Not -BeExactly '#FFFFFFFF'
            $state.Create | Should -BeTrue
            $state.Hint | Should -BeExactly ''
            $state.Prompt | Should -BeExactly 'CHG-1'
        }

        It 'a real click on Keep removes the tag of the VM from the snapshots, a second one brings it back' {
            $state = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                Select-GuiVm -Row $script:Gui.Ui.GridVms.Items[0]
                $box = @($script:Gui.Ui.PanelTagRows.Children | ForEach-Object { $_.Children[0] } | Where-Object { $_.Tag.Name -eq 'Project' })[0]
                # OnClick is what the mouse calls: it changes the box, then raises Click
                $click = [Windows.Controls.Primitives.ButtonBase].GetMethod('OnClick', [Reflection.BindingFlags]'Instance, NonPublic')
                $null = $click.Invoke($box, $null)
                $removed = @($script:Gui.Removed)
                $null = $click.Invoke($box, $null)
                $back = $script:Gui.Removed -notcontains 'Project'
                $null = $click.Invoke($box, $null)
                Start-GuiSnapshot
                [pscustomobject]@{ Enabled = $box.IsEnabled; Removed = $removed; Back = $back }
            }
            $state.Enabled | Should -BeTrue
            $state.Removed | Should -Be @('Project')
            $state.Back | Should -BeTrue
            Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 3 -Exactly -ParameterFilter { -not $Tag.ContainsKey('Project') -and $Tag.ContainsKey('CreatedBy') }
        }

        It 'blocks Create for a VM without any disk to snapshot' {
            Mock -CommandName Get-AzVM -ModuleName SnapshotVM -MockWith {
                [pscustomobject]@{ StorageProfile = [pscustomobject]@{
                        OsDisk    = [pscustomobject]@{ Name = 'eph'; DiffDiskSettings = [pscustomobject]@{ Option = 'Local' }; ManagedDisk = $null }
                        DataDisks = @()
                    }
                }
            }
            $state = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                Select-GuiVm -Row $script:Gui.Ui.GridVms.Items[0]
                [pscustomobject]@{ Create = $script:Gui.Ui.BtnCreate.IsEnabled; Hint = $script:Gui.Ui.TxtHint.Text }
            }
            $state.Create | Should -BeFalse
            $state.Hint | Should -Not -BeNullOrEmpty
        }
    }

    Context 'creation' {
        It 'creates nothing when the user answers no' {
            Mock -CommandName Show-GuiMessage -ModuleName SnapshotVM -MockWith { $false }
            $null = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                Select-GuiVm -Row $script:Gui.Ui.GridVms.Items[0]
                Start-GuiSnapshot
            }
            Should -Invoke Show-GuiMessage -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $YesNo }
            Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 0
        }

        It 'launches one job per disk, locks the search meanwhile, then shows the results and writes the report' {
            $state = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                Select-GuiVm -Row $script:Gui.Ui.GridVms.Items[0]
                Start-GuiSnapshot
                $during = [pscustomobject]@{ Grid = $script:Gui.Ui.GridVms.IsEnabled; Search = $script:Gui.Ui.BtnSearch.IsEnabled; Account = $script:Gui.Ui.BtnAccount.IsEnabled; Create = $script:Gui.Ui.BtnCreate.IsEnabled }
                Complete-GuiSnapshot
                [pscustomobject]@{
                    During = $during; Results = @($script:Gui.Ui.GridResults.Items | ForEach-Object { $_.Status })
                    Busy = $script:Gui.Busy; Search = $script:Gui.Ui.BtnSearch.IsEnabled; Launched = @($script:Gui.Launched).Count
                }
            }
            Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 3 -Exactly -ParameterFilter { $AsJob }
            $state.During.Grid | Should -BeFalse
            $state.During.Search | Should -BeFalse
            $state.During.Account | Should -BeFalse
            $state.During.Create | Should -BeFalse
            ($state.Results | Sort-Object) | Should -Be @('OK', 'OK', 'OK', 'Skipped')
            $state.Busy | Should -BeFalse
            $state.Search | Should -BeTrue
            $state.Launched | Should -Be 0
            @(Get-ChildItem -Path $documents -Recurse -Filter '*.csv' -File).Count | Should -Be 1
            Should -Invoke Show-GuiMessage -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Icon -eq 'Information' -and $Text -like '*3*' }
        }

        It 'still tells how many snapshots were created when the report cannot be written' {
            $blocked = Join-Path -Path $TestDrive -ChildPath 'blocked-report'
            [IO.File]::WriteAllText($blocked, 'x')
            Mock -CommandName Get-DocumentsFolder -ModuleName SnapshotVM -MockWith { $blocked }.GetNewClosure()
            $state = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                Select-GuiVm -Row $script:Gui.Ui.GridVms.Items[0]
                Start-GuiSnapshot
                Invoke-GuiSafe { Complete-GuiSnapshot }
                [pscustomobject]@{ Log = $script:Gui.Ui.TxtLog.Text; Busy = $script:Gui.Busy }
            }
            $state.Busy | Should -BeFalse
            $state.Log | Should -BeLike '*The report could not be written*'
            Should -Invoke Show-GuiMessage -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Icon -eq 'Warning' -and $Text -like 'The 3 snapshot(s)*were created*The report could not be written*' }
        }

        It 'warns that the results and the report are lost when closing during a creation, in <Language>' -TestCases @(
            @{ Language = 'en'; Expected = '*no result*no report*' }
            @{ Language = 'fr'; Expected = '*aucun r?sultat*aucun rapport*' }
        ) {
            InModuleScope SnapshotVM -Parameters @{ Language = $Language } {
                param($Language)
                Set-SnapshotLanguage -Language $Language
                Get-SnapshotMessage 'GuiCloseWhileRunning'
            } | Should -BeLike $Expected
        }

        It 'asks before closing while snapshots are being created, No keeping the window' {
            Mock -CommandName Show-GuiMessage -ModuleName SnapshotVM -MockWith { $false }
            $state = Invoke-Gui {
                $idle = Test-GuiCanClose
                $script:Gui.Launched = @([pscustomobject]@{ Job = [pscustomobject]@{ State = 'Running' } })
                $busy = Test-GuiCanClose
                $script:Gui.Launched = @()
                [pscustomobject]@{ Idle = $idle; Busy = $busy }
            }
            $state.Idle | Should -BeTrue
            $state.Busy | Should -BeFalse
            Should -Invoke Show-GuiMessage -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $YesNo }
        }

        It 'wires the real Enter key and the real closing of the window' {
            Mock -CommandName Show-GuiMessage -ModuleName SnapshotVM -MockWith { $false }
            $state = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                # A key event needs a source: a small window handle, never shown
                $source = New-Object -TypeName Windows.Interop.HwndSource -ArgumentList (New-Object -TypeName Windows.Interop.HwndSourceParameters -ArgumentList 'test')
                try {
                    # Not a letter: WPF reads the real keyboard, and Ctrl held down elsewhere would make it Ctrl+A
                    $handled = foreach ($key in [Windows.Input.Key]::F12, [Windows.Input.Key]::Enter) {
                        $press = New-Object -TypeName Windows.Input.KeyEventArgs -ArgumentList ([Windows.Input.Keyboard]::PrimaryDevice), $source, 0, $key
                        $press.RoutedEvent = [Windows.Input.Keyboard]::KeyDownEvent
                        $script:Gui.Ui.TxtSearch.RaiseEvent($press)
                        $press.Handled
                    }
                }
                finally { $source.Dispose() }

                $script:TestClosed = 0
                $script:Gui.Window.Add_Closed({ $script:TestClosed++ })
                $script:Gui.Launched = @([pscustomobject]@{ Job = [pscustomobject]@{ State = 'Running' } })
                $script:Gui.Window.Close()
                $closedWhileRunning = $script:TestClosed
                $script:Gui.Launched = @()
                $script:Gui.Window.Close()
                [pscustomobject]@{ Other = $handled[0]; Enter = $handled[1]; Count = $script:Gui.Ui.GridVms.Items.Count; ClosedWhileRunning = $closedWhileRunning; ClosedAfter = $script:TestClosed }
            }
            $state.Other | Should -BeFalse
            $state.Enter | Should -BeTrue
            $state.Count | Should -Be 1
            $state.ClosedWhileRunning | Should -Be 0
            $state.ClosedAfter | Should -Be 1
        }

        It 'restores the original Az context when the window closes' {
            # Invoke-Gui closes the window at the end: the Closed event restores the context
            $null = Invoke-Gui {
                Connect-GuiSession
            }
            Should -Invoke Set-AzContext -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Context.Name -eq 'original' }
        }
    }

    Context 'tenant dialog' {
        It 'labels every tenant and marks the current one' {
            $labels = InModuleScope SnapshotVM {
                Set-SnapshotLanguage -Language 'en'
                $tenants = @(
                    [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000009'; Name = 'Lab tenant'; DefaultDomain = 'lab.example.invalid' }
                    [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000008'; Name = 'Other'; DefaultDomain = 'other.example.invalid' }
                )
                Get-GuiTenantItem -Tenants $tenants -CurrentTenantId '00000000-0000-0000-0000-000000000009'
            }
            $labels | Should -Be @('Lab tenant (lab.example.invalid) (current)', 'Other (other.example.invalid)')
        }
    }
    Context 'review fixes' {
        It 'does not search again when Enter is pressed in a tag field: only the search box searches on Enter' {
            $state = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                $searched = Invoke-GuiSearchKey -Key ([Windows.Input.Key]::Enter)
                $other = Invoke-GuiSearchKey -Key ([Windows.Input.Key]::A)
                [pscustomobject]@{ Default = $script:Gui.Ui.BtnSearch.IsDefault; Searched = $searched; Other = $other; Count = $script:Gui.Ui.GridVms.Items.Count }
            }
            $state.Default | Should -BeFalse
            $state.Searched | Should -BeTrue
            $state.Other | Should -BeFalse
            $state.Count | Should -Be 1
        }

        It 'never tells the user of the window to press Ctrl+C while signing in' {
            Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith { $null }
            Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { throw 'User canceled authentication.' }
            $log = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtLog.Text
            }
            $log | Should -Not -BeLike '*Ctrl+C*'
            $expected = InModuleScope SnapshotVM { Set-SnapshotLanguage -Language 'en'; Get-SnapshotMessage 'GuiSignInBrowser' }
            $log | Should -BeLike ('*{0}*' -f $expected)
        }

        It 'writes no tag for an input the user emptied, even with a default or a value kept for the session' {
            $rules = @(
                @{ Name = 'Ticket'; Source = 'Prompt'; Required = $false; AskOncePerSession = $true }
                @{ Name = 'Team'; Source = 'Prompt'; Required = $false; Default = 'Team-A' }
            )
            $null = Invoke-Gui -Rules $rules {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                Select-GuiVm -Row $script:Gui.Ui.GridVms.Items[0]
                $script:Gui.Boxes['Ticket'].Text = 'CHG-1'
                $script:Gui.Boxes['Ticket'].Text = ''
                $script:Gui.Boxes['Team'].Text = ''
                Start-GuiSnapshot
                Complete-GuiSnapshot
            }
            Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 3 -Exactly
            Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 0 -ParameterFilter { $Tag.ContainsKey('Ticket') -or $Tag.ContainsKey('Team') }
        }

        It 'loads no VM without a session' {
            $state = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                $row = $script:Gui.Ui.GridVms.Items[0]
                $script:Gui.Session = $null
                Select-GuiVm -Row $row
                $script:Gui.Plan
            }
            $state | Should -BeNullOrEmpty
            Should -Invoke Get-AzVM -ModuleName SnapshotVM -Times 0
        }
    }
    Context 'lab fixes' {
        It 'drops a click made while the window was blocked by the sign-in, and signs in only once' {
            Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith {
                # A click made while the window is blocked is delivered later, as the input system would: only to an enabled button
                $gui = & (Get-Module -Name SnapshotVM) { $script:Gui }
                $button = $gui.Ui.BtnAccount
                $null = $gui.Window.Dispatcher.BeginInvoke([Action] {
                        if ($button.IsEnabled) { $button.RaiseEvent((New-Object -TypeName Windows.RoutedEventArgs -ArgumentList ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
                    }.GetNewClosure(), [Windows.Threading.DispatcherPriority]::Input)
            }
            $state = Invoke-Gui {
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Connect-GuiSession -Reconnect
                Update-GuiView
                $names = 'BtnAccount', 'BtnSearch', 'TxtSearch', 'GridVms', 'ListSubscriptions'
                [pscustomobject]@{ Busy = $script:Gui.Busy; Disabled = @($names | Where-Object { -not $script:Gui.Ui[$_].IsEnabled }); Session = $script:Gui.Session }
            }
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 1 -Exactly
            $state.Busy | Should -BeFalse
            $state.Disabled | Should -BeNullOrEmpty
            $state.Session | Should -Not -BeNullOrEmpty
        }

        It 'gives the window back after a change of account that <Case>' -TestCases @(
            @{ Case = 'succeeds'; Outcome = 'ok' }
            @{ Case = 'fails'; Outcome = 'throw' }
            @{ Case = 'is cancelled'; Outcome = 'cancel' }
        ) {
            param($Case, $Outcome)
            if ($Outcome -eq 'throw') { Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { throw 'AADSTS50058: sign-in failed.' } }
            if ($Outcome -eq 'cancel') { Mock -CommandName Initialize-AzSession -ModuleName SnapshotVM -MockWith { $null } }
            $state = Invoke-Gui {
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Connect-GuiSession -Reconnect
                $names = 'BtnAccount', 'BtnSearch', 'TxtSearch', 'GridVms', 'ListSubscriptions'
                [pscustomobject]@{ Busy = $script:Gui.Busy; Disabled = @($names | Where-Object { -not $script:Gui.Ui[$_].IsEnabled }) }
            }
            $state.Busy | Should -BeFalse
            $state.Disabled | Should -BeNullOrEmpty
        }

        It 'shows and confirms the final names, with the time when the name of the day is taken' {
            $global:SnapshotVMTestCreated = New-Object -TypeName 'System.Collections.Generic.List[string]'
            Mock -CommandName New-AzSnapshot -ModuleName SnapshotVM -MockWith { $global:SnapshotVMTestCreated.Add($SnapshotName); [pscustomobject]@{ Id = 1; Name = $SnapshotName; State = 'Completed' } }
            Mock -CommandName Get-AzSnapshot -ModuleName SnapshotVM -MockWith { foreach ($name in $global:SnapshotVMTestCreated) { [pscustomobject]@{ Name = $name } } }
            Mock -CommandName Show-GuiMessage -ModuleName SnapshotVM -MockWith { $global:SnapshotVMTestQuestions += , $Text; $true }
            $global:SnapshotVMTestQuestions = @()
            try {
                $state = Invoke-Gui {
                    Connect-GuiSession
                    $script:Gui.Ui.TxtSearch.Text = 'app'
                    Invoke-GuiSearch
                    Select-GuiVm -Row $script:Gui.Ui.GridVms.Items[0]
                    Start-GuiSnapshot
                    Complete-GuiSnapshot
                    $shown = @($script:Gui.Ui.ListDisks.Items)
                    Start-GuiSnapshot
                    Complete-GuiSnapshot
                    [pscustomobject]@{ Shown = $shown }
                }
                $second = @($global:SnapshotVMTestCreated | Select-Object -Skip 3)
                $second.Count | Should -Be 3
                foreach ($name in $second) {
                    $name | Should -Match '-\d{4}-\d{2}-\d{2}-\d{4}$'
                    ($state.Shown -join "`n") | Should -BeLike "*$name*"
                    $global:SnapshotVMTestQuestions[2] | Should -BeLike "*$name*"
                }
            }
            finally { Remove-Variable -Name SnapshotVMTestCreated, SnapshotVMTestQuestions -Scope Global -ErrorAction SilentlyContinue }
        }

        It 'hides the Environment column when no VM found has an environment, and shows it otherwise' {
            $hidden = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                [string](Get-GuiEnvironmentColumn).Visibility
            }
            Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -MockWith {
                $row = New-GraphRow
                $row.tags = [pscustomobject]@{ Environment = 'Production' }
                [pscustomobject]@{ Data = @($row); SkipToken = $null }
            }
            $shown = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                [pscustomobject]@{ Visibility = [string](Get-GuiEnvironmentColumn).Visibility; Value = $script:Gui.Ui.GridVms.Items[0].Environment }
            }
            $hidden | Should -Be 'Collapsed'
            $shown.Visibility | Should -Be 'Visible'
            $shown.Value | Should -Be 'Production'
        }

        It 'names the selected VM on the Create button, and goes back to the plain text without a VM' {
            $state = Invoke-Gui {
                $empty = [string]$script:Gui.Ui.TxtCreate.Text
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                Select-GuiVm -Row $script:Gui.Ui.GridVms.Items[0]
                $named = [pscustomobject]@{ Text = [string]$script:Gui.Ui.TxtCreate.Text; Tip = [string]$script:Gui.Ui.BtnCreate.ToolTip }
                Invoke-GuiSearch
                [pscustomobject]@{ Empty = $empty; Named = $named; Cleared = [string]$script:Gui.Ui.TxtCreate.Text; ClearedTip = $script:Gui.Ui.BtnCreate.ToolTip }
            }
            $state.Empty | Should -BeExactly 'Create the snapshots'
            $state.Named.Text | Should -BeExactly 'Create the snapshots of vm-app-prod-01'
            $state.Named.Tip | Should -BeExactly 'Create the snapshots of vm-app-prod-01'
            $state.Cleared | Should -BeExactly 'Create the snapshots'
            $state.ClearedTip | Should -BeNullOrEmpty
        }

        It 'never widens the window for a long VM name: the button wraps at a fixed width and never cuts the name' {
            $button = Invoke-Gui {
                $text = $script:Gui.Ui.TxtCreate
                $text.Text = 'Create the snapshots of vm-application-commerce-production-canadacentral-frontend-web-01'
                $text.Measure((New-Object -TypeName Windows.Size -ArgumentList ([double]::PositiveInfinity), ([double]::PositiveInfinity)))
                [pscustomobject]@{ MaxWidth = $text.MaxWidth; Width = $text.DesiredSize.Width; Wrapping = [string]$text.TextWrapping; Trimming = [string]$text.TextTrimming }
            }
            $button.MaxWidth | Should -Be 460
            $button.Width | Should -BeLessOrEqual 460
            $button.Wrapping | Should -Be 'Wrap'
            $button.Trimming | Should -Be 'None'
        }

        It 'keeps the selected row marked in light blue, bold, with a bar on the left, even when the grid loses the focus' {
            $style = Invoke-Gui {
                $grid = $script:Gui.Ui.GridVms
                $row = @(@($grid.RowStyle.Triggers) | Where-Object { $_.Property.Name -eq 'IsSelected' -and [string]$_.Value -eq 'True' })[0]
                $cell = @(@($grid.CellStyle.Triggers) | Where-Object { $_.Property.Name -eq 'IsSelected' -and [string]$_.Value -eq 'True' })[0]
                $value = { param($trigger, $name) @($trigger.Setters | Where-Object { $_.Property.Name -eq $name })[0].Value }
                [pscustomobject]@{
                    RowBackground = [string](& $value $row 'Background'); RowWeight = [string](& $value $row 'FontWeight')
                    RowBar = [string](& $value $row 'BorderBrush'); RowThickness = [string](& $value $row 'BorderThickness')
                    CellBackground = [string](& $value $cell 'Background'); CellForeground = [string](& $value $cell 'Foreground')
                    CellBorder = [string](& $value $cell 'BorderBrush')
                }
            }
            # The cell no longer paints the system selection (blue when focused, pale grey otherwise): the row colour always shows
            $style.RowBackground | Should -Be '#FFCCE4F7'
            $style.RowWeight | Should -Be 'SemiBold'
            $style.RowBar | Should -Be '#FF0078D4'
            $style.RowThickness | Should -Be '4,0,0,0'
            $style.CellBackground | Should -Be '#00FFFFFF'
            $style.CellBorder | Should -Be '#00FFFFFF'
            $style.CellForeground | Should -Be '#FF000000'
        }

        It 'shows the environment in its colour next to the VM name in the title of the details' {
            $title = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                Select-GuiVm -Row $script:Gui.Ui.GridVms.Items[0]
                $row = $script:Gui.Row
                $row.Environment = 'Production'
                $row.EnvironmentColor = '#C00000'
                Show-GuiVm -Row $row -Plan $script:Gui.Plan
                $runs = @($script:Gui.Ui.TxtVmTitle.Inlines)
                [pscustomobject]@{ Text = ($runs | ForEach-Object { $_.Text }) -join ''; Color = [string]$runs[-1].Foreground }
            }
            $title.Text | Should -BeExactly ('vm-app-prod-01 {0} Production' -f [char]0x00B7)
            $title.Color | Should -Be '#FFC00000'
        }

        It 'keeps the environment readable on the selected row' {
            $setter = Invoke-Gui {
                $style = (Get-GuiEnvironmentColumn).ElementStyle
                $trigger = @($style.Triggers | Where-Object { $_.Binding.Path.Path -eq 'IsSelected' -and [string]$_.Value -eq 'True' })[0]
                $foreground = @($trigger.Setters | Where-Object { $_.Property.Name -eq 'Foreground' })[0]
                $binding = $foreground.Value
                [pscustomobject]@{ Path = $binding.Path.Path; Ancestor = [string]$binding.RelativeSource.AncestorType }
            }
            # The same colour as the other cells of the row: readable on the active (blue) and inactive (grey) selection
            $setter.Path | Should -Be 'Foreground'
            $setter.Ancestor | Should -Be 'System.Windows.Controls.DataGridCell'
        }

        It 'gives every column of both grids an ellipsis and the full text in a tooltip' {
            $columns = Invoke-Gui {
                foreach ($grid in $script:Gui.Ui.GridVms, $script:Gui.Ui.GridResults) {
                    foreach ($column in $grid.Columns) {
                        $setters = @($column.ElementStyle.Setters) + @($column.ElementStyle.BasedOn.Setters)
                        [pscustomobject]@{
                            Header   = [string]$column.Header
                            Tooltip  = @($setters | Where-Object { $_.Property.Name -eq 'ToolTip' }).Count
                            Ellipsis = @($setters | Where-Object { $_.Property.Name -eq 'TextTrimming' }).Count
                        }
                    }
                }
            }
            @($columns).Count | Should -Be 12
            @($columns | Where-Object { $_.Tooltip -lt 1 -or $_.Ellipsis -lt 1 }).Header | Should -BeNullOrEmpty
        }

        It 'opens within the work area of a 1080p screen at <Scale> %, centred, and stays resizable without any maximum' -TestCases @(
            @{ Scale = 100; Width = 1920; Height = 1040 }
            @{ Scale = 125; Width = 1536; Height = 832 }
            @{ Scale = 150; Width = 1280; Height = 693.33 }
        ) {
            param($Scale, $Width, $Height)
            $size = Invoke-Gui -Rules @() ([scriptblock]::Create(@"
                `$area = New-Object -TypeName Windows.Rect -ArgumentList 0, 0, $Width, $Height
                Set-GuiWindowSize -Window `$script:Gui.Window -WorkArea `$area
                `$w = `$script:Gui.Window
                [pscustomobject]@{ Left = `$w.Left; Top = `$w.Top; Width = `$w.Width; Height = `$w.Height; MinWidth = `$w.MinWidth; MinHeight = `$w.MinHeight
                    MaxWidth = `$w.MaxWidth; MaxHeight = `$w.MaxHeight; Resize = [string]`$w.ResizeMode }
"@))
            $size.Width | Should -BeLessOrEqual $Width
            $size.Height | Should -BeLessOrEqual $Height
            $size.MinWidth | Should -BeLessOrEqual $size.Width
            $size.MinHeight | Should -BeLessOrEqual $size.Height
            $size.Left | Should -BeGreaterOrEqual 0
            $size.Top | Should -BeGreaterOrEqual 0
            ($size.Left + $size.Width) | Should -BeLessOrEqual $Width
            ($size.Top + $size.Height) | Should -BeLessOrEqual $Height
            [Math]::Abs(($Width - $size.Width) / 2 - $size.Left) | Should -BeLessThan 1
            [double]::IsPositiveInfinity($size.MaxWidth) | Should -BeTrue
            [double]::IsPositiveInfinity($size.MaxHeight) | Should -BeTrue
            $size.Resize | Should -Be 'CanResize'
        }
    }
    Context 'search rule and release' {
        It 'greys Search with a discreet hint for a text that breaks the rule, without any error box or error line' {
            $state = Invoke-Gui {
                Connect-GuiSession
                $ui = $script:Gui.Ui
                $ui.TxtSearch.Text = 'f'
                $short = [pscustomobject]@{ Enabled = $ui.BtnSearch.IsEnabled; Hint = $ui.TxtResultCount.Text }
                $null = Invoke-GuiSearchKey -Key ([Windows.Input.Key]::Enter)
                Invoke-GuiSafe { Invoke-GuiSearch }
                $ui.TxtSearch.Text = 'f*'
                $bad = $ui.BtnSearch.IsEnabled
                $ui.TxtSearch.Text = 'fv'
                [pscustomobject]@{ Short = $short; Bad = $bad; Valid = $ui.BtnSearch.IsEnabled; ValidHint = $ui.TxtResultCount.Text; Log = $ui.TxtLog.Text }
            }
            $state.Short.Enabled | Should -BeFalse
            $state.Short.Hint | Should -Not -BeNullOrEmpty
            $state.Bad | Should -BeFalse
            $state.Valid | Should -BeTrue
            $state.ValidHint | Should -BeNullOrEmpty
            $state.Log | Should -Not -BeLike '*error*'
            Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 0
            Should -Invoke Show-GuiMessage -ModuleName SnapshotVM -Times 0
        }

        It 'clears the result of the previous search as soon as the text changes' {
            $state = Invoke-Gui {
                Connect-GuiSession
                $ui = $script:Gui.Ui
                $ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                $before = $ui.TxtResultCount.Text
                $ui.TxtSearch.Text = 'apps'
                [pscustomobject]@{ Before = $before; After = $ui.TxtResultCount.Text }
            }
            $state.Before | Should -BeLike '1 VM*'
            $state.After | Should -BeNullOrEmpty
        }

        It 'always gives the window back when loading a VM fails, even if the readiness check fails too' {
            Mock -CommandName Test-SnapshotReady -ModuleName SnapshotVM -MockWith { throw 'readiness failed' }
            $state = Invoke-Gui {
                Connect-GuiSession
                $script:Gui.Ui.TxtSearch.Text = 'app'
                Invoke-GuiSearch
                Invoke-GuiSafe { Select-GuiVm -Row $script:Gui.Ui.GridVms.Items[0] }
                $names = 'BtnAccount', 'BtnSearch', 'TxtSearch', 'GridVms', 'ListSubscriptions'
                [pscustomobject]@{ Busy = $script:Gui.Busy; Disabled = @($names | Where-Object { -not $script:Gui.Ui[$_].IsEnabled }) }
            }
            $state.Busy | Should -BeFalse
            $state.Disabled | Should -BeNullOrEmpty
            Should -Invoke Show-GuiMessage -ModuleName SnapshotVM -ParameterFilter { $Icon -eq 'Error' -and $Text -like '*readiness failed*' }
        }

        It 'makes the window the owner of every message box as soon as it has a handle' {
            $state = Invoke-Gui {
                $before = Get-GuiMessageOwner
                $null = (New-Object -TypeName Windows.Interop.WindowInteropHelper -ArgumentList $script:Gui.Window).EnsureHandle()
                [pscustomobject]@{ Before = $before; Owned = [object]::ReferenceEquals((Get-GuiMessageOwner), $script:Gui.Window) }
            }
            $state.Before | Should -BeNullOrEmpty
            $state.Owned | Should -BeTrue
        }

        It 'writes a Verbose message at each step of loading a VM and creating its snapshots' {
            $verbose = Invoke-Gui {
                $script:GuiVerbose = 'Continue'
                try {
                    & {
                        Connect-GuiSession
                        $script:Gui.Ui.TxtSearch.Text = 'app'
                        Invoke-GuiSearch
                        Select-GuiVm -Row $script:Gui.Ui.GridVms.Items[0]
                        Start-GuiSnapshot
                        Complete-GuiSnapshot
                    } 4>&1 | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] } | ForEach-Object { $_.Message }
                }
                finally { $script:GuiVerbose = $null }
            }
            $text = $verbose -join "`n"
            foreach ($step in 'GUI: loading VM', 'GUI: plan ready', 'GUI: window given back', 'GUI: confirmation', 'GUI: jobs launched', 'GUI: jobs collected') {
                $text | Should -BeLike "*$step*"
            }
        }
    }
}

Describe 'Show-SnapshotVM checks' {



    It 'stops with a clear message, without any window, where WPF cannot run' {
        Mock -CommandName Get-GuiUnsupportedReason -ModuleName SnapshotVM -MockWith { 'GuiWindowsOnly' }
        Mock -CommandName New-SnapshotWindow -ModuleName SnapshotVM -MockWith { throw 'must not be called' }
        Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }
        { Show-SnapshotVM } | Should -Throw -ExpectedMessage '*Windows*Invoke-SnapshotVM*'
        Should -Invoke New-SnapshotWindow -ModuleName SnapshotVM -Times 0
    }

    It 'lets the user share the height between the VM list and the details' {
        $xaml = [IO.File]::ReadAllText((Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM\Gui\MainWindow.xaml'))
        $xaml | Should -Match '<GridSplitter[^>]*ResizeDirection="Rows"'
    }

    It 'uses only controls that exist in the XAML' {
        $root = Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM'
        $xaml = [IO.File]::ReadAllText((Join-Path -Path $root -ChildPath 'Gui\MainWindow.xaml'))
        $code = (Get-ChildItem -Path (Join-Path -Path $root -ChildPath 'Private\Gui') -Filter '*.ps1' -File | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
        $used = @([regex]::Matches($code, '(?:\.Ui\.|\$ui\.)(\w+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $used.Count | Should -BeGreaterThan 10
        foreach ($name in $used) { $xaml | Should -Match ('x:Name="{0}"' -f $name) -Because "the code uses Ui.$name" }
    }
}
