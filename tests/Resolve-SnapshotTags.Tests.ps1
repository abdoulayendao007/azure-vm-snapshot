BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    Import-SnapshotModule
    Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }
    $script:SavedConfigVariable = $env:SNAPSHOTVM_CONFIG
    $env:SNAPSHOTVM_CONFIG = $null
    Mock -CommandName Get-DocumentsFolder -ModuleName SnapshotVM -MockWith { $null }

    $script:Date = New-Object -TypeName DateTime -ArgumentList 2026, 3, 5, 14, 7, 9

    function New-TestVm {
        param([hashtable]$Tags = @{ Project = 'Demo'; costcenter = 'CC-42'; Unrelated = 'x' })
        [pscustomobject]@{
            Name             = 'vm-app-prod-01'
            Id               = '/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-demo/providers/Microsoft.Compute/virtualMachines/vm-app-prod-01'
            ResourceGroup    = 'rg-demo'
            SubscriptionId   = '00000000-0000-0000-0000-000000000001'
            SubscriptionName = 'sub-demo'
            Location         = 'canadacentral'
            Tags             = $Tags
            VmSize           = 'Standard_B2s'
            OsType           = 'Linux'
            PowerState       = 'running'
        }
    }

    function New-TestConfig {
        param([object[]]$Rules, [bool]$CopyAll = $false, [string[]]$Exclude = @())
        @{
            Snapshot    = @{ DateFormat = 'yyyy-MM-dd'; RetentionDays = 30 }
            Tags        = @{ CopyAllVmTags = $CopyAll; ExcludeVmTags = $Exclude; Rules = $Rules }
            Environment = @{ Enabled = $true; Pattern = '(?i)-(prod|acc|dev)(-|$)'; Map = @{ prod = 'Production' }; Default = 'Unknown' }
        }
    }

    function Resolve-TestTags {
        param(
            [hashtable]$Config,
            $Vm = (New-TestVm),
            [hashtable]$PromptValues = @{},
            [scriptblock]$PromptCallback,
            [string]$AccountId = 'user@example.invalid',
            [string[]]$ExcludeTag = @()
        )
        InModuleScope SnapshotVM -Parameters @{ Config = $Config; Vm = $Vm; PromptValues = $PromptValues; PromptCallback = $PromptCallback; Date = $script:Date; AccountId = $AccountId; ExcludeTag = $ExcludeTag } {
            param($Config, $Vm, $PromptValues, $PromptCallback, $Date, $AccountId, $ExcludeTag)
            $parameters = @{ Vm = $Vm; Config = $Config; Date = $Date; PromptValues = $PromptValues; AccountId = $AccountId; ExcludeTag = $ExcludeTag }
            if ($PromptCallback) { $parameters.PromptCallback = $PromptCallback }
            Resolve-SnapshotTags @parameters
        }
    }
}

AfterAll {
    $env:SNAPSHOTVM_CONFIG = $script:SavedConfigVariable
}

Describe 'The strict tag check used by the tests' {
    It 'rejects a value from Get-Date -Format, like the Az module' {
        { Assert-StrictTagTable -Tag @{ CreatedOn = (Get-Date -Format 'yyyy') } } | Should -Throw
    }

    It 'rejects an ordered dictionary, like the Az module' {
        { Assert-StrictTagTable -Tag ([ordered]@{ CreatedOn = '2026' }) } | Should -Throw
    }

    It 'accepts a hashtable of real strings' {
        { Assert-StrictTagTable -Tag @{ CreatedOn = (Get-Date).ToString('yyyy') } } | Should -Not -Throw
    }
}

Describe 'Resolve-SnapshotTags' {
    BeforeEach {
        InModuleScope SnapshotVM { Clear-SnapshotPromptCache }
    }

    It 'applies the defaults: the VM tags, CreatedBy from the account, CreatedOn and ExpiresOn, with nothing to type' {
        $config = InModuleScope SnapshotVM { Get-SnapshotConfig }
        $result = Resolve-TestTags -Config $config -PromptCallback { throw 'should not be called' }
        $result.Tags.Count | Should -Be 6
        $result.Tags.CreatedBy | Should -BeExactly 'user@example.invalid'
        $result.Tags.CreatedOn | Should -BeExactly '2026-03-05'
        $result.Tags.ExpiresOn | Should -BeExactly '2026-04-04'
        $result.Tags.Project | Should -BeExactly 'Demo'
        @($result.FromVm | Sort-Object) | Should -Be @('costcenter', 'Project', 'Unrelated')
        $result.Missing | Should -BeNullOrEmpty
        { Assert-StrictTagTable -Tag $result.Tags } | Should -Not -Throw
    }

    It 'Computed Account is left out when no account is known' {
        $config = New-TestConfig -Rules @( @{ Name = 'CreatedBy'; Source = 'Computed'; Value = 'Account' } )
        $result = Resolve-TestTags -Config $config -AccountId ''
        $result.Tags.ContainsKey('CreatedBy') | Should -BeFalse
    }

    It 'ExcludeVmTags never copies the matching VM tags, with wildcards and case ignored' {
        $config = New-TestConfig -CopyAll $true -Exclude @('UNRELATED', 'cost*') -Rules @()
        $result = Resolve-TestTags -Config $config
        @($result.Tags.Keys) | Should -Be @('Project')
        @($result.FromVm) | Should -Be @('Project')
    }

    It '-ExcludeTag leaves out VM tags for this run only' {
        $config = New-TestConfig -CopyAll $true -Rules @()
        @((Resolve-TestTags -Config $config -ExcludeTag 'Project', 'costcenter').Tags.Keys) | Should -Be @('Unrelated')
        (Resolve-TestTags -Config $config).Tags.Count | Should -Be 3
    }

    It 'a tag set by a rule is not listed as copied from the VM' {
        $config = New-TestConfig -CopyAll $true -Rules @( @{ Name = 'Project'; Source = 'Fixed'; Value = 'Override' } )
        $result = Resolve-TestTags -Config $config
        $result.Tags.Project | Should -BeExactly 'Override'
        @($result.FromVm | Sort-Object) | Should -Be @('costcenter', 'Unrelated')
    }

    It 'returns tags that pass the strict check, even from a wrapped prompt value' {
        $config = New-TestConfig -Rules @( @{ Name = 'CreatedBy'; Source = 'Prompt' } )
        $result = Resolve-TestTags -Config $config -PromptValues @{ CreatedBy = (Get-Date -Format 'yyyy') }
        { Assert-StrictTagTable -Tag $result.Tags } | Should -Not -Throw
    }

    It 'copies a VM tag whatever its case' {
        $config = New-TestConfig -Rules @( @{ Name = 'Project'; Source = 'Vm' } )
        $result = Resolve-TestTags -Config $config -Vm (New-TestVm -Tags @{ PROJECT = 'Demo' })
        $result.Tags.Project | Should -BeExactly 'Demo'
    }

    It 'reads the VM tag named by VmTag' {
        $config = New-TestConfig -Rules @( @{ Name = 'CostCentre'; Source = 'Vm'; VmTag = 'CostCenter' } )
        (Resolve-TestTags -Config $config).Tags.CostCentre | Should -BeExactly 'CC-42'
    }

    It 'IfMissing Skip leaves the tag out' {
        $config = New-TestConfig -Rules @( @{ Name = 'Ticket'; Source = 'Vm'; IfMissing = 'Skip' } )
        (Resolve-TestTags -Config $config).Tags.ContainsKey('Ticket') | Should -BeFalse
    }

    It 'leaves a missing VM tag out when IfMissing is not set' {
        $config = New-TestConfig -Rules @( @{ Name = 'Ticket'; Source = 'Vm' } )
        $result = Resolve-TestTags -Config $config
        $result.Tags.Count | Should -Be 0
        $result.Missing | Should -BeNullOrEmpty
    }

    It 'IfMissing Default uses the default value' {
        $config = New-TestConfig -Rules @( @{ Name = 'Owner'; Source = 'Vm'; IfMissing = 'Default'; Default = 'To define' } )
        (Resolve-TestTags -Config $config).Tags.Owner | Should -BeExactly 'To define'
    }

    It 'IfMissing Computed applies Format' {
        $config = New-TestConfig -Rules @( @{ Name = 'Region'; Source = 'Vm'; IfMissing = 'Computed'; Value = 'Location'; Format = 'Azure {0}' } )
        (Resolve-TestTags -Config $config).Tags.Region | Should -BeExactly 'Azure canadacentral'
    }

    It 'IfMissing Prompt calls the prompt callback with the name and the default' {
        $config = New-TestConfig -Rules @( @{ Name = 'Team'; Source = 'Vm'; IfMissing = 'Prompt'; Default = 'ops' } )
        $seen = @{}
        $callback = { param($Name, $Default) $seen.Name = $Name; $seen.Default = $Default; 'network' }.GetNewClosure()
        (Resolve-TestTags -Config $config -PromptCallback $callback).Tags.Team | Should -BeExactly 'network'
        $seen.Name | Should -BeExactly 'Team'
        $seen.Default | Should -BeExactly 'ops'
    }

    It 'keeps the VM value when it exists, without prompting' {
        $config = New-TestConfig -Rules @( @{ Name = 'Project'; Source = 'Vm'; IfMissing = 'Prompt' } )
        $callback = { throw 'should not be called' }
        (Resolve-TestTags -Config $config -PromptCallback $callback).Tags.Project | Should -BeExactly 'Demo'
    }

    It 'treats a blank VM tag as missing' {
        $config = New-TestConfig -Rules @( @{ Name = 'Project'; Source = 'Vm'; IfMissing = 'Default'; Default = 'None' } )
        (Resolve-TestTags -Config $config -Vm (New-TestVm -Tags @{ Project = '  ' })).Tags.Project | Should -BeExactly 'None'
    }

    It 'handles a VM without tags' {
        $config = New-TestConfig -Rules @( @{ Name = 'Project'; Source = 'Vm'; IfMissing = 'Default'; Default = 'None' } )
        (Resolve-TestTags -Config $config -Vm (New-TestVm -Tags $null)).Tags.Project | Should -BeExactly 'None'
    }

    It 'supports Fixed and every Computed value' {
        $config = New-TestConfig -Rules @(
            @{ Name = 'Tool'; Source = 'Fixed'; Value = 'SnapshotVM' }
            @{ Name = 'Env'; Source = 'Computed'; Value = 'Environment' }
            @{ Name = 'Vm'; Source = 'Computed'; Value = 'VmName' }
            @{ Name = 'Rg'; Source = 'Computed'; Value = 'ResourceGroup' }
            @{ Name = 'Sub'; Source = 'Computed'; Value = 'SubscriptionName' }
            @{ Name = 'Where'; Source = 'Computed'; Value = 'Location' }
        )
        $tags = (Resolve-TestTags -Config $config).Tags
        $tags.Tool | Should -BeExactly 'SnapshotVM'
        $tags.Env | Should -BeExactly 'Production'
        $tags.Vm | Should -BeExactly 'vm-app-prod-01'
        $tags.Rg | Should -BeExactly 'rg-demo'
        $tags.Sub | Should -BeExactly 'sub-demo'
        $tags.Where | Should -BeExactly 'canadacentral'
    }

    It 'Computed Environment uses Environment.Default when detection is disabled' {
        $config = New-TestConfig -Rules @( @{ Name = 'Env'; Source = 'Computed'; Value = 'Environment' } )
        $config.Environment.Enabled = $false
        (Resolve-TestTags -Config $config).Tags.Env | Should -BeExactly 'Unknown'
    }

    It 'does not copy other VM tags by default' {
        $config = New-TestConfig -Rules @( @{ Name = 'Tool'; Source = 'Fixed'; Value = 'SnapshotVM' } )
        @((Resolve-TestTags -Config $config).Tags.Keys) | Should -Be @('Tool')
    }

    It 'returns an empty FromVm list, not a list holding one empty name, when no VM tag is copied' {
        $config = New-TestConfig -Rules @( @{ Name = 'Tool'; Source = 'Fixed'; Value = 'SnapshotVM' } )
        $fromVm = (Resolve-TestTags -Config $config).FromVm
        ($null -eq $fromVm) | Should -BeFalse -Because 'callers wrap it in @() and must get zero items, not one null item'
        @($fromVm).Count | Should -Be 0
    }

    It 'Map gives the label of a computed value, and Format applies to the others' {
        $rule = @{ Name = 'Region'; Source = 'Computed'; Value = 'Location'; Map = @{ canadacentral = 'Azure Canada Central' }; Format = 'Azure {0}' }
        $config = New-TestConfig -Rules @( $rule )
        (Resolve-TestTags -Config $config).Tags.Region | Should -BeExactly 'Azure Canada Central'
        $other = New-TestVm
        $other.Location = 'westeurope'
        (Resolve-TestTags -Config $config -Vm $other).Tags.Region | Should -BeExactly 'Azure westeurope'
    }

    It 'CopyAllVmTags copies them, and the rules win' {
        $config = New-TestConfig -CopyAll $true -Rules @( @{ Name = 'Project'; Source = 'Fixed'; Value = 'Override' } )
        $tags = (Resolve-TestTags -Config $config -Vm (New-TestVm -Tags @{ project = 'Demo'; Unrelated = 'x' })).Tags
        $tags.Count | Should -Be 2
        $tags.Unrelated | Should -BeExactly 'x'
        @($tags.Keys) | Should -Contain 'Project'
        $tags.Project | Should -BeExactly 'Override'
        { Assert-StrictTagTable -Tag $tags } | Should -Not -Throw
    }

    It 'lists a missing required prompt value when there is no callback' {
        $config = New-TestConfig -Rules @( @{ Name = 'CreatedBy'; Source = 'Prompt'; Default = '' } )
        $result = Resolve-TestTags -Config $config
        @($result.Missing) | Should -Be @('CreatedBy')
        $result.Tags.ContainsKey('CreatedBy') | Should -BeFalse
    }

    It 'uses the prompt default when there is no callback' {
        $config = New-TestConfig -Rules @( @{ Name = 'CreatedBy'; Source = 'Prompt'; Default = 'ops' } )
        (Resolve-TestTags -Config $config).Tags.CreatedBy | Should -BeExactly 'ops'
    }

    It 'leaves an optional prompt out silently' {
        $config = New-TestConfig -Rules @( @{ Name = 'Comment'; Source = 'Prompt'; Required = $false } )
        $result = Resolve-TestTags -Config $config
        $result.Tags.Count | Should -Be 0
        $result.Missing | Should -BeNullOrEmpty
    }

    It 'asks once per session when AskOncePerSession is set' {
        $config = New-TestConfig -Rules @( @{ Name = 'CreatedBy'; Source = 'Prompt'; AskOncePerSession = $true } )
        $counter = @{ Calls = 0 }
        $callback = { param($Name, $Default) $counter.Calls++; 'jdoe' }.GetNewClosure()
        (Resolve-TestTags -Config $config -PromptCallback $callback).Tags.CreatedBy | Should -BeExactly 'jdoe'
        (Resolve-TestTags -Config $config -PromptCallback $callback).Tags.CreatedBy | Should -BeExactly 'jdoe'
        $counter.Calls | Should -Be 1

        InModuleScope SnapshotVM { Clear-SnapshotPromptCache }
        $null = Resolve-TestTags -Config $config -PromptCallback $callback
        $counter.Calls | Should -Be 2
    }

    It 'asks every time without AskOncePerSession' {
        $config = New-TestConfig -Rules @( @{ Name = 'Reason'; Source = 'Prompt' } )
        $counter = @{ Calls = 0 }
        $callback = { param($Name, $Default) $counter.Calls++; 'patch' }.GetNewClosure()
        $null = Resolve-TestTags -Config $config -PromptCallback $callback
        $null = Resolve-TestTags -Config $config -PromptCallback $callback
        $counter.Calls | Should -Be 2
    }

    It 'PromptValues without a prompt rule add tags or override the other rules' {
        $config = New-TestConfig -Rules @( @{ Name = 'CreatedBy'; Source = 'Computed'; Value = 'Account' } )
        $tags = (Resolve-TestTags -Config $config -PromptValues @{ Ticket = 'CHG123'; createdby = 'Alex'; Blank = ' ' }).Tags
        $tags.Ticket | Should -BeExactly 'CHG123'
        $tags.CreatedBy | Should -BeExactly 'Alex'
        $tags.ContainsKey('Blank') | Should -BeFalse
        { Assert-StrictTagTable -Tag $tags } | Should -Not -Throw
    }

    It 'rejects a PromptValues tag name or value that Azure would refuse' {
        $config = New-TestConfig -Rules @()
        { Resolve-TestTags -Config $config -PromptValues @{ 'a/b' = 'x' } } | Should -Throw -ExpectedMessage '*a/b*'
        { Resolve-TestTags -Config $config -PromptValues @{ Ticket = ('x' * 257) } } | Should -Throw -ExpectedMessage '*256*'
    }

    It 'prefers PromptValues over the callback' {
        $config = New-TestConfig -Rules @( @{ Name = 'CreatedBy'; Source = 'Prompt' } )
        $callback = { throw 'should not be called' }
        (Resolve-TestTags -Config $config -PromptValues @{ createdby = 'jdoe' } -PromptCallback $callback).Tags.CreatedBy | Should -BeExactly 'jdoe'
    }
}

Describe 'Resolve-SnapshotTags sources' {
    BeforeEach {
        InModuleScope SnapshotVM { Clear-SnapshotPromptCache }
    }

    It 'tells where each tag comes from' {
        $config = New-TestConfig -CopyAll $true -Rules @(
            @{ Name = 'CreatedBy'; Source = 'Computed'; Value = 'Account' }
            @{ Name = 'Team'; Source = 'Fixed'; Value = 'Ops' }
            @{ Name = 'Owner'; Source = 'Prompt'; Default = 'Team-A' }
            @{ Name = 'Ticket'; Source = 'Prompt'; Required = $false }
        )
        $result = Resolve-TestTags -Config $config -PromptValues @{ Ticket = 'CHG-1'; Extra = 'x' }
        $result.Sources['CreatedBy'] | Should -BeExactly 'Computed'
        $result.Sources['Team'] | Should -BeExactly 'Fixed'
        $result.Sources['Owner'] | Should -BeExactly 'Default'
        $result.Sources['Ticket'] | Should -BeExactly 'Param'
        $result.Sources['Extra'] | Should -BeExactly 'Param'
        $result.Sources['Project'] | Should -BeExactly 'Vm'
    }

    It 'gives Prompt to a value typed by the user and Vm or Default to a Vm rule' {
        $config = New-TestConfig -Rules @(
            @{ Name = 'Owner'; Source = 'Prompt' }
            @{ Name = 'Project'; Source = 'Vm' }
            @{ Name = 'Region'; Source = 'Vm'; IfMissing = 'Default'; Default = 'Canada' }
        )
        $result = Resolve-TestTags -Config $config -PromptCallback { 'Alex' }
        $result.Sources['Owner'] | Should -BeExactly 'Prompt'
        $result.Sources['Project'] | Should -BeExactly 'Vm'
        $result.Sources['Region'] | Should -BeExactly 'Default'
        $result.Sources.Keys.Count | Should -Be $result.Tags.Keys.Count
    }
}
