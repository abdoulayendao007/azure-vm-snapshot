BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    Import-SnapshotModule
    Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }

    function New-TestVm {
        param([string]$Name = 'vm-app-prod-01', [hashtable]$Tags = @{ Project = 'Demo'; Owner = 'Team-A' })
        [pscustomobject]@{
            Name = $Name; ResourceGroup = 'rg-demo'; SubscriptionId = '00000000-0000-0000-0000-000000000001'; SubscriptionName = 'sub-demo'
            Location = 'canadacentral'; VmSize = 'Standard_B2s'; OsType = 'Linux'; PowerState = 'running'; DiskCount = 3; Tags = $Tags
        }
    }

    function New-TestConfig {
        param([object[]]$Rules = @(), [bool]$Environment = $true)
        @{
            Snapshot    = @{ DateFormat = 'yyyy-MM-dd'; RetentionDays = 30 }
            Tags        = @{ CopyAllVmTags = $true; ExcludeVmTags = @(); Rules = $Rules }
            Environment = @{ Enabled = $Environment; Pattern = '(?i)-(prod|acc|dev)(-|$)'; Map = @{ prod = 'Production'; dev = 'Development' }; Default = 'Unknown'; Colors = @{ Production = 'Red'; Development = 'DarkYellow' } }
        }
    }

    function New-TestPlan {
        param([hashtable]$Tags, [hashtable]$Sources, [string[]]$FromVm = @(), [string[]]$Missing = @(), [int]$ToCreate = 2, $Vm = (New-TestVm))
        [pscustomobject]@{ Vm = $Vm; Tags = $Tags; Sources = $Sources; FromVm = $FromVm; Missing = $Missing; ToCreate = $ToCreate }
    }

    function Invoke-InModule {
        param([scriptblock]$Script, [hashtable]$Parameters)
        InModuleScope SnapshotVM -Parameters @{ Script = $Script; Parameters = $Parameters } {
            param($Script, $Parameters)
            Set-SnapshotLanguage -Language 'en'
            # Rebuilt here, so that the script block runs in the module and sees its private functions
            & ([scriptblock]::Create($Script.ToString())) @Parameters
        }
    }
}

Describe 'ConvertTo-GuiVmRow' {
    It 'gives the columns of the grid, the environment and its color' {
        $row = Invoke-InModule { param($Vm, $Config) ConvertTo-GuiVmRow -Vm $Vm -Config $Config } @{ Vm = (New-TestVm); Config = (New-TestConfig) }
        $row.Name | Should -BeExactly 'vm-app-prod-01'
        $row.Environment | Should -BeExactly 'Production'
        $row.EnvironmentColor | Should -Match '^#[0-9A-F]{6}$'
        $row.EnvironmentColor | Should -Not -Be '#333333'
        $row.Subscription | Should -BeExactly 'sub-demo'
        $row.ResourceGroup | Should -BeExactly 'rg-demo'
        $row.Region | Should -BeExactly 'canadacentral'
        $row.SizeOs | Should -BeExactly 'Standard_B2s / Linux'
        $row.Disks | Should -BeExactly '1 OS + 2 data'
        $row.State | Should -BeExactly 'running'
        $row.Source.Name | Should -BeExactly 'vm-app-prod-01'
    }

    It 'gives a readable color on white to a console color that has no WPF name' {
        $row = Invoke-InModule { param($Vm, $Config) ConvertTo-GuiVmRow -Vm $Vm -Config $Config } @{ Vm = (New-TestVm -Name 'vm-app-dev-01'); Config = (New-TestConfig) }
        $row.Environment | Should -BeExactly 'Development'
        $row.EnvironmentColor | Should -Match '^#[0-9A-F]{6}$'
    }

    It 'shows the Environment tag of the VM when detection by name is off' {
        $row = Invoke-InModule -Parameters @{ Vm = (New-TestVm -Name 'vm-x' -Tags @{ environment = 'Production'; Project = 'Demo' }); Config = (New-TestConfig -Environment $false) } {
            ConvertTo-GuiVmRow -Vm $Parameters.Vm -Config $Parameters.Config
        }
        $row.Environment | Should -Be 'Production'
        $row.EnvironmentColor | Should -Be '#C62828'
    }

    It 'keeps the detection by name first, and reads the tag named by Environment.VmTag' {
        $rows = Invoke-InModule -Parameters @{ Detected = (New-TestVm -Name 'vm-app-dev-01' -Tags @{ Environment = 'Production' }); Custom = (New-TestVm -Name 'vm-x' -Tags @{ Env = 'Test' }) ; On = (New-TestConfig); Off = (New-TestConfig -Environment $false) } {
            $off = $Parameters.Off
            $off.Environment.VmTag = 'Env'
            @((ConvertTo-GuiVmRow -Vm $Parameters.Detected -Config $Parameters.On), (ConvertTo-GuiVmRow -Vm $Parameters.Custom -Config $off))
        }
        $rows[0].Environment | Should -Be 'Development'
        $rows[1].Environment | Should -Be 'Test'
    }

    It 'leaves the environment empty when detection is off' {
        $row = Invoke-InModule { param($Vm, $Config) ConvertTo-GuiVmRow -Vm $Vm -Config $Config } @{ Vm = (New-TestVm); Config = (New-TestConfig -Environment $false) }
        $row.Environment | Should -BeExactly ''
        $row.EnvironmentColor | Should -BeExactly '#333333'
    }
}

Describe 'Get-SnapshotTagField' {
    It 'gives a kept box to a copied VM tag, an input to a prompt rule and read only to the others' {
        $config = New-TestConfig -Rules @(
            @{ Name = 'CreatedOn'; Source = 'Computed'; Value = 'Today' }
            @{ Name = 'Ticket'; Source = 'Prompt' }
        )
        $plan = New-TestPlan -Tags @{ Project = 'Demo'; CreatedOn = '2026-03-05' } -Sources @{ Project = 'Vm'; CreatedOn = 'Computed' } -FromVm @('Project') -Missing @('Ticket')
        $fields = @(Invoke-InModule { param($Plan, $Config) Get-SnapshotTagField -Plan $Plan -Config $Config } @{ Plan = $plan; Config = $config })
        @($fields.Name) | Should -Be @('CreatedOn', 'Project', 'Ticket')
        $byName = @{}; foreach ($field in $fields) { $byName[$field.Name] = $field }
        $byName.Project.Kind | Should -BeExactly 'VmCopied'
        $byName.Project.Keep | Should -BeTrue
        $byName.Project.Origin | Should -BeExactly 'VM'
        $byName.CreatedOn.Kind | Should -BeExactly 'ReadOnly'
        $byName.CreatedOn.Origin | Should -BeExactly 'Computed'
        $byName.Ticket.Kind | Should -BeExactly 'Input'
        $byName.Ticket.Required | Should -BeTrue
        $byName.Ticket.Value | Should -BeExactly ''
    }

    It 'keeps a typed prompt value editable and shows an optional prompt rule without value' {
        $config = New-TestConfig -Rules @(
            @{ Name = 'Ticket'; Source = 'Prompt' }
            @{ Name = 'Note'; Source = 'Prompt'; Required = $false }
        )
        $plan = New-TestPlan -Tags @{ Ticket = 'CHG-1' } -Sources @{ Ticket = 'Param' }
        $fields = @(Invoke-InModule { param($Plan, $Config) Get-SnapshotTagField -Plan $Plan -Config $Config } @{ Plan = $plan; Config = $config })
        $ticket = $fields | Where-Object { $_.Name -eq 'Ticket' }
        $ticket.Kind | Should -BeExactly 'Input'
        $ticket.Value | Should -BeExactly 'CHG-1'
        $note = $fields | Where-Object { $_.Name -eq 'Note' }
        $note.Kind | Should -BeExactly 'Input'
        $note.Required | Should -BeFalse
    }

    It 'keeps an unticked VM tag in the list, not kept' {
        $plan = New-TestPlan -Tags @{ Owner = 'Team-A' } -Sources @{ Owner = 'Vm' } -FromVm @('Owner')
        $fields = @(Invoke-InModule { param($Plan, $Config) Get-SnapshotTagField -Plan $Plan -Config $Config -RemovedTag 'project' } @{ Plan = $plan; Config = (New-TestConfig) })
        $project = $fields | Where-Object { $_.Name -eq 'Project' }
        $project.Kind | Should -BeExactly 'VmCopied'
        $project.Keep | Should -BeFalse
        $project.Value | Should -BeExactly 'Demo'
    }

    It 'gives only real strings' {
        $plan = New-TestPlan -Tags @{ Project = 'Demo' } -Sources @{ Project = 'Vm' } -FromVm @('Project')
        $fields = @(Invoke-InModule { param($Plan, $Config) Get-SnapshotTagField -Plan $Plan -Config $Config } @{ Plan = $plan; Config = (New-TestConfig) })
        foreach ($field in $fields) { $field.Value | Should -BeOfType ([string]); $field.Name | Should -BeOfType ([string]) }
    }
}

Describe 'Test-SnapshotReady' {
    BeforeAll {
        function New-TestField {
            param([string]$Name, [string]$Value = 'x', [string]$Kind = 'ReadOnly', [bool]$Required = $false, [bool]$Keep = $true)
            [pscustomobject]@{ Name = $Name; Value = $Value; Origin = ''; Kind = $Kind; Required = $Required; Keep = $Keep }
        }
    }

    It 'is ready when nothing is missing' {
        $ready = Invoke-InModule { param($Plan, $Fields) Test-SnapshotReady -Plan $Plan -Fields $Fields } @{ Plan = (New-TestPlan -Tags @{}); Fields = @(New-TestField -Name 'CreatedOn') }
        $ready.CanCreate | Should -BeTrue
        $ready.Reason | Should -BeExactly ''
        $ready.TagCount | Should -Be 1
    }

    It 'names the required input that is empty' {
        $fields = @((New-TestField -Name 'Ticket' -Value ' ' -Kind 'Input' -Required $true), (New-TestField -Name 'Note' -Value '' -Kind 'Input'))
        $ready = Invoke-InModule { param($Plan, $Fields) Test-SnapshotReady -Plan $Plan -Fields $Fields } @{ Plan = (New-TestPlan -Tags @{}); Fields = $fields }
        $ready.CanCreate | Should -BeFalse
        $ready.Missing | Should -Be @('Ticket')
        $ready.Reason | Should -BeLike '*Ticket*'
    }

    It 'refuses more than 50 tags and accepts again once enough are unticked' {
        $fields = @(1..51 | ForEach-Object { New-TestField -Name ('T{0:00}' -f $_) -Kind 'VmCopied' })
        $ready = Invoke-InModule { param($Plan, $Fields) Test-SnapshotReady -Plan $Plan -Fields $Fields } @{ Plan = (New-TestPlan -Tags @{}); Fields = $fields }
        $ready.CanCreate | Should -BeFalse
        $ready.TagCount | Should -Be 51
        $ready.Reason | Should -BeLike '*50*'
        $fields[0].Keep = $false
        $again = Invoke-InModule { param($Plan, $Fields) Test-SnapshotReady -Plan $Plan -Fields $Fields } @{ Plan = (New-TestPlan -Tags @{}); Fields = $fields }
        $again.CanCreate | Should -BeTrue
    }

    It 'refuses a VM without any disk to snapshot' {
        $ready = Invoke-InModule { param($Plan, $Fields) Test-SnapshotReady -Plan $Plan -Fields $Fields } @{ Plan = (New-TestPlan -Tags @{} -ToCreate 0); Fields = @() }
        $ready.CanCreate | Should -BeFalse
        $ready.Reason | Should -Not -BeNullOrEmpty
    }
}
