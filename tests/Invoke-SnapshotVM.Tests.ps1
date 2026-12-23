BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\AzStubs.ps1')
    Import-SnapshotModule

    $script:Sub1 = '00000000-0000-0000-0000-000000000001'
    $script:Sub2 = '00000000-0000-0000-0000-000000000002'

    # A Resource Graph row, as Search-AzGraph returns it
    function New-GraphRow {
        param([string]$Name, [string]$SubscriptionId = $script:Sub1, $Tags = [pscustomobject]@{ Project = 'Demo' })
        [pscustomobject]@{
            name = $Name; resourceGroup = 'rg-demo'; subscriptionId = $SubscriptionId; location = 'canadacentral'
            id = "/subscriptions/$SubscriptionId/resourceGroups/rg-demo/providers/Microsoft.Compute/virtualMachines/$Name"
            tags = $Tags; vmSize = 'Standard_B2s'; osType = 'Linux'; diskCount = 4; powerState = 'PowerState/running'
        }
    }

    function New-ManagedDisk {
        param([int]$Lun, [string]$Name, [string]$ResourceGroup = 'rg-demo')
        [pscustomobject]@{ Lun = $Lun; Name = $Name; DiffDiskSettings = $null; ManagedDisk = [pscustomobject]@{ Id = "/subscriptions/$script:Sub1/resourceGroups/$ResourceGroup/providers/Microsoft.Compute/disks/$Name" } }
    }

    # Shape of Get-AzVM: OS disk, two managed data disks and one unmanaged disk by default
    function New-FakeAzVm {
        param([object[]]$DataDisks = @((New-ManagedDisk -Lun 0 -Name 'data-a'), (New-ManagedDisk -Lun 1 -Name 'data-b'), [pscustomobject]@{ Lun = 2; Name = 'legacy-vhd'; ManagedDisk = $null }))
        [pscustomobject]@{ StorageProfile = [pscustomobject]@{ OsDisk = (New-ManagedDisk -Lun 0 -Name 'vm-app-prod-01-osdisk'); DataDisks = $DataDisks } }
    }

    # A VM with 49 tags: with CreatedBy, CreatedOn and ExpiresOn, the snapshot would have 52
    function New-ManyTagsRow {
        $tags = @{}
        foreach ($i in 1..49) { $tags['T{0:D2}' -f $i] = 'x' }
        [pscustomobject]@{ Data = @(New-GraphRow -Name 'vm-app-prod-01' -Tags $tags); SkipToken = $null }
    }

    function Get-ReportFile { @(Get-ChildItem -Path $documents -Recurse -Filter '*.csv' -File) }
}

Describe 'Invoke-SnapshotVM' {
    BeforeEach {
        $env:SNAPSHOTVM_TEST_SAVED = $env:SNAPSHOTVM_CONFIG
        $env:SNAPSHOTVM_CONFIG = $null
        $documents = Join-Path -Path $TestDrive -ChildPath ('docs-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $documents | Out-Null
        InModuleScope SnapshotVM { Clear-SnapshotPromptCache }
        Use-DirectSignIn

        Mock -CommandName Get-DocumentsFolder -ModuleName SnapshotVM -MockWith { $documents }.GetNewClosure()
        Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }
        Mock -CommandName Write-Host -ModuleName SnapshotVM -MockWith { }
        Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith {
            [pscustomobject]@{ Name = 'original'; Account = [pscustomobject]@{ Id = 'user@example.invalid' }; Tenant = [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000009' } }
        }
        Mock -CommandName Get-AzSubscription -ModuleName SnapshotVM -MockWith {
            [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000001'; Name = 'sub-demo'; State = 'Enabled' }
            [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000002'; Name = 'sub-lab'; State = 'Enabled' }
        }
        Mock -CommandName Get-AzTenant -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000009'; Name = 'Lab tenant'; DefaultDomain = 'lab.example.invalid' } }
        Mock -CommandName Set-AzContext -ModuleName SnapshotVM -MockWith { }
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Data = @(New-GraphRow -Name 'vm-app-prod-01'); SkipToken = $null } }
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

    It 'creates one snapshot per eligible disk, in the subscription of the VM' {
        $results = @(Invoke-SnapshotVM -VmName 'vm-app-prod-01' -NoReport)
        @($results | Where-Object { $_.Status -eq 'OK' }).Count | Should -Be 3
        @($results | Where-Object { $_.Status -eq 'Skipped' } | ForEach-Object { $_.DiskName }) | Should -Be @('legacy-vhd')
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 3 -Exactly -ParameterFilter { $ResourceGroupName -eq 'rg-demo' -and $AsJob }
        # Defaults: CreatedBy from the connected account and the VM tags copied, nothing typed
        Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 3 -Exactly -ParameterFilter { $Tag.CreatedBy -eq 'user@example.invalid' -and $Tag.Project -eq 'Demo' -and $Tag.CreatedOn -and $Tag.ExpiresOn }
        Should -Invoke Set-AzContext -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Subscription -eq '00000000-0000-0000-0000-000000000001' -and $Scope -eq 'Process' }
        Get-ReportFile | Should -BeNullOrEmpty
    }

    It 'WhatIf creates nothing, writes no report, and still switches to the subscription of the VM' {
        $script:SwitchCalls = New-Object -TypeName System.Collections.Generic.List[object]
        Mock -CommandName Set-AzContext -ModuleName SnapshotVM -MockWith {
            if ($Subscription) { $script:SwitchCalls.Add([pscustomobject]@{ Subscription = $Subscription }) }
        }
        $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -Tag @{ CreatedBy = 'Alex' } -WhatIf
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 0
        Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 0
        Get-ReportFile | Should -BeNullOrEmpty
        $script:SwitchCalls.Count | Should -Be 1
        $script:SwitchCalls[0].Subscription | Should -BeExactly '00000000-0000-0000-0000-000000000001'
    }

    It 'every <Command> call passes -WhatIf:$false and -Confirm:$false' -ForEach @(
        @{ Command = 'Set-AzContext' }
        @{ Command = 'Connect-AzAccount' }
        @{ Command = 'Update-AzConfig' }
        @{ Command = 'New-AzSnapshotConfig' }
        @{ Command = 'New-AzSnapshot' }
    ) {
        # These Az cmdlets support ShouldProcess with ConfirmImpact Medium, like Invoke-SnapshotVM: they would
        # inherit -WhatIf (and not switch the subscription) or -Confirm (and prompt again, inside a background job).
        # The decision is taken once by Invoke-SnapshotVM. A mock cannot see the preferences, so the code is checked.
        $moduleFolder = Join-Path -Path (Get-RepoRoot) -ChildPath 'src\SnapshotVM'
        $calls = foreach ($file in (Get-ChildItem -Path $moduleFolder -Recurse -Filter '*.ps1' -File)) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
            $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq $Command }, $true)
        }
        @($calls).Count | Should -BeGreaterThan 0
        foreach ($call in $calls) {
            foreach ($parameter in 'WhatIf', 'Confirm') {
                $found = @($call.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq $parameter })
                $found.Count | Should -Be 1 -Because "$parameter in: $($call.Extent.Text)"
                [string]$found[0].Argument | Should -BeExactly '$false' -Because $call.Extent.Text
            }
        }
    }

    It 'fails on an ambiguous VM name without subscription or resource group' {
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -MockWith {
            [pscustomobject]@{ Data = @((New-GraphRow -Name 'vm-app-prod-01'), (New-GraphRow -Name 'vm-app-prod-01' -SubscriptionId $script:Sub2)); SkipToken = $null }
        }
        { Invoke-SnapshotVM -VmName 'vm-app-prod-01' -Tag @{ CreatedBy = 'Alex' } -NoReport } | Should -Throw -ExpectedMessage '*-SubscriptionId*'
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 0
    }

    It '-SubscriptionId resolves an ambiguous name' {
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -MockWith {
            [pscustomobject]@{ Data = @((New-GraphRow -Name 'vm-app-prod-01'), (New-GraphRow -Name 'vm-app-prod-01' -SubscriptionId $script:Sub2)); SkipToken = $null }
        }
        $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -SubscriptionId $script:Sub2 -Tag @{ CreatedBy = 'Alex' } -NoReport
        Should -Invoke Set-AzContext -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Subscription -eq '00000000-0000-0000-0000-000000000002' }
    }

    It 'fails when no VM has exactly this name' {
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Data = @(New-GraphRow -Name 'vm-app-prod-012'); SkipToken = $null } }
        { Invoke-SnapshotVM -VmName 'vm-app-prod-01' -Tag @{ CreatedBy = 'Alex' } -NoReport } | Should -Throw -ExpectedMessage "*No VM named 'vm-app-prod-01'*"
    }

    It 'fails listing the missing prompt values in parameter mode' {
        $configFile = Join-Path -Path $TestDrive -ChildPath 'prompt.psd1'
        [IO.File]::WriteAllText($configFile, "@{ Tags = @{ Rules = @( @{ Name = 'Ticket'; Source = 'Prompt' } ) } }", (New-Object -TypeName Text.UTF8Encoding -ArgumentList $true))
        { Invoke-SnapshotVM -VmName 'vm-app-prod-01' -ConfigPath $configFile -NoReport } | Should -Throw -ExpectedMessage '*Ticket*-Tag*'
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 0
    }

    It 'a failing disk does not stop the others' {
        Mock -CommandName New-AzSnapshot -ModuleName SnapshotVM -ParameterFilter { $SnapshotName -like '*data-a*' } -MockWith { throw 'AuthorizationFailed on Microsoft.Compute/snapshots/write' }
        $results = @(Invoke-SnapshotVM -VmName 'vm-app-prod-01' -Tag @{ CreatedBy = 'Alex' } -NoReport)
        $failed = @($results | Where-Object { $_.Status -eq 'Failed' })
        $failed.Count | Should -Be 1
        $failed[0].DiskName | Should -BeExactly 'data-a'
        $failed[0].Message | Should -BeLike '*AuthorizationFailed*'
        @($results | Where-Object { $_.Status -eq 'OK' }).Count | Should -Be 2
    }

    It 'names two same-named disks differently in one run' {
        Mock -CommandName Get-AzVM -ModuleName SnapshotVM -MockWith { New-FakeAzVm -DataDisks @((New-ManagedDisk -Lun 0 -Name 'data' -ResourceGroup 'rg-a'), (New-ManagedDisk -Lun 1 -Name 'data' -ResourceGroup 'rg-b')) }
        $results = @(Invoke-SnapshotVM -VmName 'vm-app-prod-01' -Tag @{ CreatedBy = 'Alex' } -NoReport)
        $names = @($results | Where-Object { $_.DiskName -eq 'data' } | ForEach-Object { $_.SnapshotName })
        $names.Count | Should -Be 2
        @($names | Sort-Object -Unique).Count | Should -Be 2
        @($results | Where-Object { $_.Status -eq 'OK' }).Count | Should -Be 3
    }

    It 'uses one date for names and tags across midnight' {
        $script:DateCalls = 0
        Mock -CommandName Get-Date -ModuleName SnapshotVM -MockWith {
            $script:DateCalls++
            if ($script:DateCalls -eq 1) { [datetime]'2026-03-05T23:59:59' } else { [datetime]'2026-03-06T00:00:01' }
        }
        $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -Tag @{ CreatedBy = 'Alex' } -NoReport
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 3 -Exactly -ParameterFilter { $SnapshotName -like '*-2026-03-05' }
        Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 3 -Exactly -ParameterFilter { $Tag.CreatedOn -eq '2026-03-05' -and $Tag.ExpiresOn -eq '2026-04-04' }
    }

    It 'restores the original Az context, even after an error' {
        Mock -CommandName Get-AzVM -ModuleName SnapshotVM -MockWith { throw 'ResourceNotFound' }
        { Invoke-SnapshotVM -VmName 'vm-app-prod-01' -Tag @{ CreatedBy = 'Alex' } -NoReport } | Should -Throw -ExpectedMessage '*ResourceNotFound*'
        Should -Invoke Set-AzContext -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Context.Name -eq 'original' -and $Scope -eq 'Process' }
    }

    It 'uses TargetResourceGroup when set' {
        $configFile = Join-Path -Path $TestDrive -ChildPath 'target.psd1'
        [IO.File]::WriteAllText($configFile, "@{ Snapshot = @{ TargetResourceGroup = 'rg-snapshots' } }", (New-Object -TypeName Text.UTF8Encoding -ArgumentList $true))
        $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -ConfigPath $configFile -Tag @{ CreatedBy = 'Alex' } -NoReport
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 3 -Exactly -ParameterFilter { $ResourceGroupName -eq 'rg-snapshots' }
        Should -Invoke Get-AzSnapshot -ModuleName SnapshotVM -ParameterFilter { $ResourceGroupName -eq 'rg-snapshots' }
    }

    It 'adds the time when a snapshot of the same name already exists today' {
        $today = (Get-Date).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
        Mock -CommandName Get-AzSnapshot -ModuleName SnapshotVM -MockWith { foreach ($disk in 'vm-app-prod-01-osdisk', 'data-a', 'data-b') { [pscustomobject]@{ Name = "Snapshot-$disk-$today" } } }.GetNewClosure()
        $results = @(Invoke-SnapshotVM -VmName 'vm-app-prod-01' -Tag @{ CreatedBy = 'Alex' } -NoReport)
        @($results | Where-Object { $_.Status -eq 'OK' } | ForEach-Object { $_.SnapshotName }) | Should -Match '-\d{4}-\d{2}-\d{2}-\d{4}$'
    }

    It 'treats a "not found" answer of Get-AzSnapshot as a free name' {
        Mock -CommandName Get-AzSnapshot -ModuleName SnapshotVM -MockWith { throw "ResourceNotFound: The Resource 'Microsoft.Compute/snapshots/$SnapshotName' under resource group 'rg-demo' was not found." }
        $results = @(Invoke-SnapshotVM -VmName 'vm-app-prod-01' -NoReport)
        @($results | Where-Object { $_.Status -eq 'OK' }).Count | Should -Be 3
    }

    It 'reports the disks Failed when the name check is refused, instead of guessing the name is free' {
        Mock -CommandName Get-AzSnapshot -ModuleName SnapshotVM -MockWith { throw "AuthorizationFailed: no permission to perform action 'Microsoft.Compute/snapshots/read'" }
        $results = @(Invoke-SnapshotVM -VmName 'vm-app-prod-01' -NoReport)
        $failed = @($results | Where-Object { $_.Status -eq 'Failed' })
        $failed.Count | Should -Be 3
        $failed[0].Message | Should -BeLike '*AuthorizationFailed*'
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 0
    }

    It 'writes the CSV report unless -NoReport' {
        $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -Tag @{ CreatedBy = 'Alex' }
        $files = Get-ReportFile
        $files.Count | Should -Be 1
        @(Import-Csv -Path $files[0].FullName).Count | Should -Be 4
    }

    It '-Reconnect without any answer from the browser stops, creates nothing and keeps the previous connection' {
        Mock -CommandName Update-AzConfig -ModuleName SnapshotVM -MockWith { }
        Use-EndlessSignIn -TimeoutSeconds 1
        try { { Invoke-SnapshotVM -VmName 'vm-app-prod-01' -Reconnect -NoReport } | Should -Throw -ExpectedMessage 'No answer*previous connection is kept: user@example.invalid*' }
        finally { InModuleScope SnapshotVM { $script:SignInTimeoutSeconds = 120 } }
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 0
    }

    It 'still returns the results, with a warning, when the report cannot be written' {
        # The folder of the report is a file: the real Export-SnapshotReport fails
        $blocked = Join-Path -Path $TestDrive -ChildPath 'blocked-report'
        [IO.File]::WriteAllText($blocked, 'x')
        $results = @(Invoke-SnapshotVM -VmName 'vm-app-prod-01' -ReportPath $blocked -WarningVariable warnings -WarningAction SilentlyContinue)
        @($results | Where-Object { $_.Status -eq 'OK' }).Count | Should -Be 3
        @($warnings | Where-Object { "$_" -like 'The report could not be written*' }).Count | Should -Be 1
    }

    It 'fails before any creation when the snapshot would have more than 50 tags' {
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -MockWith { New-ManyTagsRow }
        { Invoke-SnapshotVM -VmName 'vm-app-prod-01' -NoReport } | Should -Throw -ExpectedMessage '*52 tags*50*ExcludeVmTags*'
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 0
    }

    It '-ExcludeTag can bring the tags under the Azure limit' {
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -MockWith { New-ManyTagsRow }
        $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -ExcludeTag 'T0*' -NoReport
        Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 3 -Exactly -ParameterFilter { $Tag.Count -eq 43 }
    }

    It 'interactive mode asks again until the tags are under the Azure limit' {
        Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -MockWith { New-ManyTagsRow }
        $script:Answers = New-Object -TypeName System.Collections.Queue
        foreach ($answer in '', 'app', 'vm-app-prod-01', '1', '2 3', 'n') { $script:Answers.Enqueue($answer) }
        Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { $script:Answers.Dequeue() }
        Mock -CommandName Write-Warning -ModuleName SnapshotVM -MockWith { }
        $null = Invoke-SnapshotVM -Force -NoReport
        $script:Answers.Count | Should -Be 0
        Should -Invoke Write-Warning -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Message -like '*51 tags*' }
        Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 3 -Exactly -ParameterFilter { $Tag.Count -eq 49 -and -not $Tag.ContainsKey('T01') }
    }

    It '-Tag adds tags and overrides the computed ones' {
        $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -Tag @{ Ticket = 'CHG123'; CreatedBy = 'Alex' } -NoReport
        Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 3 -Exactly -ParameterFilter { $Tag.Ticket -eq 'CHG123' -and $Tag.CreatedBy -eq 'Alex' -and $Tag.Project -eq 'Demo' }
    }

    It 'keeps the original error when restoring the Az context fails too' {
        Mock -CommandName Get-AzVM -ModuleName SnapshotVM -MockWith { throw 'ResourceNotFound' }
        Mock -CommandName Set-AzContext -ModuleName SnapshotVM -ParameterFilter { $null -ne $Context } -MockWith { throw 'restore failed' }
        { Invoke-SnapshotVM -VmName 'vm-app-prod-01' -NoReport } | Should -Throw -ExpectedMessage '*ResourceNotFound*'
    }

    It 'interactive mode reports an empty required value without the -Tag hint of parameter mode' {
        $configFile = Join-Path -Path $TestDrive -ChildPath 'ticket.psd1'
        [IO.File]::WriteAllText($configFile, "@{ Tags = @{ Rules = @( @{ Name = 'Ticket'; Source = 'Prompt' } ) } }", (New-Object -TypeName Text.UTF8Encoding -ArgumentList $true))
        $script:Answers = New-Object -TypeName System.Collections.Queue
        foreach ($answer in '', 'app', 'vm-app-prod-01', '', 'n') { $script:Answers.Enqueue($answer) }
        Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { $script:Answers.Dequeue() }
        Mock -CommandName Write-Warning -ModuleName SnapshotVM -MockWith { }
        $null = Invoke-SnapshotVM -ConfigPath $configFile -Force -NoReport
        $script:Answers.Count | Should -Be 0
        Should -Invoke Write-Warning -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Message -like '*Ticket*' -and $Message -notlike '*-Tag*' }
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 0
    }

    It '-ExcludeTag leaves VM tags out in parameter mode' {
        $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -ExcludeTag 'Project' -NoReport
        Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 3 -Exactly -ParameterFilter { -not $Tag.ContainsKey('Project') -and $Tag.CreatedBy }
    }

    It 'interactive mode removes the VM tags chosen by number, after an invalid answer' {
        $script:Answers = New-Object -TypeName System.Collections.Queue
        foreach ($answer in '', 'app', 'vm-app-prod-01', 'x', '1', 'n') { $script:Answers.Enqueue($answer) }
        Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { $script:Answers.Dequeue() }
        Mock -CommandName Write-Warning -ModuleName SnapshotVM -MockWith { }
        $null = Invoke-SnapshotVM -Force -NoReport
        $script:Answers.Count | Should -Be 0
        Should -Invoke Write-Warning -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Message -like "*'x'*" }
        Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 3 -Exactly -ParameterFilter { -not $Tag.ContainsKey('Project') -and $Tag.CreatedBy }
    }

    It 'interactive mode asks for the VM by its full name and keeps the VM tags on Enter' {
        $script:Answers = New-Object -TypeName System.Collections.Queue
        foreach ($answer in '', 'app', 'vm-app-prod-01', '', 'n') { $script:Answers.Enqueue($answer) }
        Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { $script:Answers.Dequeue() }
        $null = Invoke-SnapshotVM -Force -NoReport
        $script:Answers.Count | Should -Be 0
        Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Query -match "name contains 'app'" }
        Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 3 -Exactly -ParameterFilter { $Tag.CreatedBy -eq 'user@example.invalid' -and $Tag.Project -eq 'Demo' }
        Should -Invoke Set-AzContext -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Context.Name -eq 'original' }
    }

    It 'interactive mode lists the VMs with their size, OS, disks and tags' {
        $script:Answers = New-Object -TypeName System.Collections.Queue
        # Search, no VM chosen (back to the search), then Enter to quit
        foreach ($answer in '', 'app', '', '') { $script:Answers.Enqueue($answer) }
        Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { $script:Answers.Dequeue() }
        $null = Invoke-SnapshotVM -NoReport
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { "$Object" -eq ' vm-app-prod-01 ' -and $BackgroundColor -eq 'DarkBlue' }
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { "$Object" -like '*Size / OS*: Standard_B2s / Linux' }
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { "$Object" -like '*Disks*: 1 OS + 3 data' }
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { "$Object" -like '*Tags*: Project=Demo' }
    }

    It 'shows the type, the expiry date, one tag per line and the disks with LUN, size and SKU before creating' {
        $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -NoReport -WhatIf
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { "$Object" -like '*Type*: Full' }
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { "$Object" -match 'Expiry date\s*: \d{4}-\d{2}-\d{2}$' }
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { "$Object" -match '^\s+Project\s+: Demo$' }
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { "$Object" -like '*`[Data LUN 0`] data-a (64 GB, Premium_LRS) -> Snapshot-data-a-*' }
    }

    It 'shows the summary in color with the number of failures' {
        Mock -CommandName New-AzSnapshot -ModuleName SnapshotVM -MockWith { if ($SnapshotName -like '*data-b*') { throw 'Conflict' } else { [pscustomobject]@{ Id = 1; Name = $SnapshotName; State = 'Completed' } } }
        $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -NoReport
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 2 -Exactly -ParameterFilter { "$Object" -like '`[OK*' -and $ForegroundColor -eq 'Green' }
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { "$Object" -like '`[Failed*data-b*' -and $ForegroundColor -eq 'Red' }
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { "$Object" -eq '1 snapshot(s) failed.' -and $ForegroundColor -eq 'Red' }
    }

    It 'says that every snapshot was created when nothing failed' {
        $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -NoReport
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { "$Object" -eq 'All snapshots were created.' -and $ForegroundColor -eq 'Green' }
    }

    Context 'choice of the subscriptions' {
        BeforeEach {
            $script:Sub2 = '00000000-0000-0000-0000-000000000002'
            Mock -CommandName Write-Warning -ModuleName SnapshotVM -MockWith { }
        }

        It 'searches only in the subscriptions chosen by number' {
            $script:Answers = New-Object -TypeName System.Collections.Queue
            foreach ($answer in '2', 'app', '', '') { $script:Answers.Enqueue($answer) }
            Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { $script:Answers.Dequeue() }
            $null = Invoke-SnapshotVM -NoReport
            $script:Answers.Count | Should -Be 0
            Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { "$Object" -like '*2. sub-lab*' }
            Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { @($Subscription).Count -eq 1 -and $Subscription[0] -eq $script:Sub2 }
        }

        It 'searches in every subscription on Enter' {
            $script:Answers = New-Object -TypeName System.Collections.Queue
            foreach ($answer in '', 'app', '', '') { $script:Answers.Enqueue($answer) }
            Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { $script:Answers.Dequeue() }
            $null = Invoke-SnapshotVM -NoReport
            Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { @($Subscription).Count -eq 2 }
        }

        It 'asks again after an invalid number' {
            $script:Answers = New-Object -TypeName System.Collections.Queue
            foreach ($answer in 'x', '3', '1 2', 'app', '', '') { $script:Answers.Enqueue($answer) }
            Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { $script:Answers.Dequeue() }
            $null = Invoke-SnapshotVM -NoReport
            $script:Answers.Count | Should -Be 0
            Should -Invoke Write-Warning -ModuleName SnapshotVM -Times 2 -Exactly
            Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { @($Subscription).Count -eq 2 }
        }

        It 'does not ask when only one subscription is accessible' {
            Mock -CommandName Get-AzSubscription -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000001'; Name = 'sub-demo'; State = 'Enabled' } }
            $script:Answers = New-Object -TypeName System.Collections.Queue
            foreach ($answer in 'app', '', '') { $script:Answers.Enqueue($answer) }
            Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { $script:Answers.Dequeue() }
            $null = Invoke-SnapshotVM -NoReport
            $script:Answers.Count | Should -Be 0
            Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 1 -Exactly
        }

        It 'keeps the chosen subscriptions for the next VM on Enter' {
            $script:Answers = New-Object -TypeName System.Collections.Queue
            foreach ($answer in '2', 'app', 'vm-app-prod-01', '', 'o', '', 'app', '', '') { $script:Answers.Enqueue($answer) }
            Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { $script:Answers.Dequeue() }
            $null = Invoke-SnapshotVM -Force -NoReport
            $script:Answers.Count | Should -Be 0
            Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 2 -Exactly -ParameterFilter { @($Subscription).Count -eq 1 -and $Subscription[0] -eq $script:Sub2 }
        }
    }

    It '-TenantId on another tenant asks to sign in to it in parameter mode' {
        { Invoke-SnapshotVM -VmName 'vm-app-prod-01' -TenantId 'other.example.invalid' -NoReport } | Should -Throw -ExpectedMessage '*other.example.invalid*not among*-Reconnect*'
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 0
    }

    Context 'with CopyAllVmTags set to $false' {
        BeforeEach {
            $script:NoCopyConfig = Join-Path -Path $TestDrive -ChildPath 'nocopy.psd1'
            [IO.File]::WriteAllText($script:NoCopyConfig, '@{ Tags = @{ CopyAllVmTags = $false } }', (New-Object -TypeName Text.UTF8Encoding -ArgumentList $true))
        }

        It 'parameter mode puts only the tags of the rules on the snapshots' {
            $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -ConfigPath $script:NoCopyConfig -NoReport
            Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 3 -Exactly -ParameterFilter {
                -not $Tag.ContainsKey('Project') -and (@($Tag.Keys | Sort-Object) -join ',') -eq 'CreatedBy,CreatedOn,ExpiresOn'
            }
        }

        It '-WhatIf shows only the tags of the rules in the plan and creates nothing' {
            $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -ConfigPath $script:NoCopyConfig -NoReport -WhatIf
            Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { "$Object" -like '*CreatedBy*: user@example.invalid' }
            Should -Invoke Write-Host -ModuleName SnapshotVM -Times 0 -ParameterFilter { "$Object" -like '*Project*' }
            Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 0
        }

        It 'interactive mode does not offer to remove VM tags, since none is copied' {
            $script:Answers = New-Object -TypeName System.Collections.Queue
            foreach ($answer in '', 'app', 'vm-app-prod-01', 'n') { $script:Answers.Enqueue($answer) }
            Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { $script:Answers.Dequeue() }
            $null = Invoke-SnapshotVM -ConfigPath $script:NoCopyConfig -Force -NoReport
            $script:Answers.Count | Should -Be 0
            Should -Invoke New-AzSnapshotConfig -ModuleName SnapshotVM -Times 3 -Exactly -ParameterFilter { -not $Tag.ContainsKey('Project') }
        }
    }

    It 'interactive mode does not create anything for a name that is not in the list' {
        $script:Answers = New-Object -TypeName System.Collections.Queue
        foreach ($answer in '', 'app', 'vm-other', '') { $script:Answers.Enqueue($answer) }
        Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { $script:Answers.Dequeue() }
        Mock -CommandName Write-Warning -ModuleName SnapshotVM -MockWith { }
        $null = Invoke-SnapshotVM -Force -NoReport
        $script:Answers.Count | Should -Be 0
        Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 0
        Should -Invoke Write-Warning -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Message -like "*'vm-other'*" }
    }

    Context 'connection and errors' {
        BeforeEach {
            Mock -CommandName Write-Warning -ModuleName SnapshotVM -MockWith { }
            Mock -CommandName Update-AzConfig -ModuleName SnapshotVM -MockWith { }
            $script:Answers = New-Object -TypeName System.Collections.Generic.Queue[string]
            Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { $script:Answers.Dequeue() }
        }

        It 'shows the account and the tenant it works with, without asking' {
            foreach ($answer in @('', '')) { $script:Answers.Enqueue($answer) }
            $null = Invoke-SnapshotVM -Force -NoReport
            Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -ParameterFilter { "$Object" -like '*user@example.invalid*Lab tenant (lab.example.invalid)*2*' }
            Should -Invoke Read-Host -ModuleName SnapshotVM -Times 2 -Exactly
        }

        Context 'when the tenant has no enabled subscription' {
            BeforeEach {
                Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith {
                    $tenant = if ($global:SnapshotTestTenant) { $global:SnapshotTestTenant } else { '00000000-0000-0000-0000-000000000009' }
                    [pscustomobject]@{ Name = 'original'; Account = [pscustomobject]@{ Id = 'user@example.invalid' }; Tenant = [pscustomobject]@{ Id = $tenant } }
                }
                Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { $global:SnapshotTestTenant = $Tenant }
                Mock -CommandName Get-AzTenant -ModuleName SnapshotVM -MockWith {
                    $all = @(
                        [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000009'; Name = 'Empty tenant'; DefaultDomain = 'empty.example.invalid' }
                        [pscustomobject]@{ Id = '00000000-0000-0000-0000-0000000000aa'; Name = 'Lab tenant'; DefaultDomain = 'lab.example.invalid' }
                    )
                    if ($TenantId) { $all | Where-Object { $_.Id -eq $TenantId } } else { $all }
                }
                Mock -CommandName Get-AzSubscription -ModuleName SnapshotVM -MockWith {
                    if ($TenantId -eq '00000000-0000-0000-0000-0000000000aa') { [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000001'; Name = 'sub-demo'; State = 'Enabled' } }
                }
            }

            AfterEach {
                Remove-Variable -Name SnapshotTestTenant -Scope Global -ErrorAction SilentlyContinue
            }

            It 'lists the other tenants and signs in to the chosen one' {
                # Tenant 1 (the lab tenant), then a single subscription: no subscription question, then quit
                foreach ($answer in @('1', '')) { $script:Answers.Enqueue($answer) }
                $null = Invoke-SnapshotVM -Force -NoReport
                Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Tenant -eq '00000000-0000-0000-0000-0000000000aa' }
                Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -ParameterFilter { "$Object" -like '*1. Lab tenant (lab.example.invalid)*' }
                Should -Invoke Write-Host -ModuleName SnapshotVM -Times 0 -ParameterFilter { "$Object" -like '*. Empty tenant*' }
            }

            It 'asks again after an invalid answer' {
                foreach ($answer in @('7', '1', '')) { $script:Answers.Enqueue($answer) }
                $null = Invoke-SnapshotVM -Force -NoReport
                Should -Invoke Write-Warning -ModuleName SnapshotVM -Times 1 -ParameterFilter { $Message -like "*'7'*" }
                Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 1 -Exactly
            }

            It 'stops cleanly when the user presses Enter' {
                $script:Answers.Enqueue('')
                { Invoke-SnapshotVM -Force -NoReport } | Should -Not -Throw
                Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0
                Should -Invoke Search-AzGraph -ModuleName SnapshotVM -Times 0
            }
        }

        It 'shows an error in red, without an error record, in interactive mode' {
            Mock -CommandName Get-AzSubscription -ModuleName SnapshotVM -MockWith { throw 'Subscription service unavailable' }
            { Invoke-SnapshotVM -Force -NoReport } | Should -Not -Throw
            Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -ParameterFilter { "$Object" -like '*Subscription service unavailable*' -and $ForegroundColor -eq 'Red' }
        }

        It 'still fails in parameter mode, with an error that points at Invoke-SnapshotVM' {
            Mock -CommandName Search-AzGraph -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Data = @(); SkipToken = $null } }
            $failure = $null
            try { $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -NoReport } catch { $failure = $_ }
            $failure | Should -Not -BeNullOrEmpty
            $failure.Exception.Message | Should -BeLike "*No VM named 'vm-app-prod-01'*"
            $failure.InvocationInfo.MyCommand.Name | Should -BeExactly 'Invoke-SnapshotVM'
            $failure.FullyQualifiedErrorId | Should -BeLike 'SnapshotVM*,Invoke-SnapshotVM'
        }
    }

    Context 'confirmation before creation' {
        BeforeEach {
            Mock -CommandName Write-Warning -ModuleName SnapshotVM -MockWith { }
            $script:Answers = New-Object -TypeName System.Collections.Queue
            Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { $script:Answers.Dequeue() }
        }

        It 'creates the snapshots on <Answer>' -ForEach @(@{ Answer = 'y' }, @{ Answer = 'YES' }, @{ Answer = 'o' }, @{ Answer = 'oui' }) {
            foreach ($item in '', 'app', 'vm-app-prod-01', '', $Answer, 'n') { $script:Answers.Enqueue($item) }
            $null = Invoke-SnapshotVM -NoReport
            $script:Answers.Count | Should -Be 0
            Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 3 -Exactly
        }

        It 'creates nothing on <Label>' -ForEach @(@{ Answer = ''; Label = 'Enter' }, @{ Answer = 'n'; Label = 'n' }, @{ Answer = 'non'; Label = 'non' }) {
            foreach ($item in '', 'app', 'vm-app-prod-01', '', $Answer, 'n') { $script:Answers.Enqueue($item) }
            $null = Invoke-SnapshotVM -NoReport
            $script:Answers.Count | Should -Be 0
            Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 0
            Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -ParameterFilter { "$Object" -like '*Cancelled, nothing was created*' }
        }

        It 'asks again after an unknown answer, with a simple yes or no question' {
            foreach ($item in '', 'app', 'vm-app-prod-01', '', 'maybe', 'y', 'n') { $script:Answers.Enqueue($item) }
            $null = Invoke-SnapshotVM -NoReport
            $script:Answers.Count | Should -Be 0
            Should -Invoke Write-Warning -ModuleName SnapshotVM -Times 1 -ParameterFilter { $Message -like "*'maybe'*" }
            Should -Invoke Read-Host -ModuleName SnapshotVM -Times 2 -ParameterFilter { $Prompt -like 'Create 3 snapshot(s)? (y/N)*' }
            Should -Invoke New-AzSnapshot -ModuleName SnapshotVM -Times 3 -Exactly
        }
    }

    It 'gives the subscription, the snapshot group, the time and the ID of each snapshot, also in the report' {
        Mock -CommandName Receive-Job -ModuleName SnapshotVM -RemoveParameterType Job -MockWith { [pscustomobject]@{ Id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-demo/providers/Microsoft.Compute/snapshots/$($Job.Name)" } }
        $results = @(Invoke-SnapshotVM -VmName 'vm-app-prod-01')
        foreach ($result in $results) {
            $result.Subscription | Should -BeExactly 'sub-demo'
            $result.ResourceGroup | Should -BeExactly 'rg-demo'
            $result.Timestamp | Should -Match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$'
        }
        $ok = @($results | Where-Object { $_.Status -eq 'OK' })
        $ok.Count | Should -Be 3
        foreach ($result in $ok) { $result.SnapshotId | Should -BeExactly "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-demo/providers/Microsoft.Compute/snapshots/$($result.SnapshotName)" }
        @($results | Where-Object { $_.Status -eq 'Skipped' })[0].SnapshotId | Should -BeExactly ''
        $rows = @(Import-Csv -Path (Get-ReportFile)[0].FullName -Encoding UTF8)
        @($rows | Where-Object { $_.SnapshotId -like '/subscriptions/*' }).Count | Should -Be 3
    }

    Context 'sign-in options' {
        BeforeEach {
            Mock -CommandName Update-AzConfig -ModuleName SnapshotVM -MockWith { }
            Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { }
        }

        It 'passes -Reconnect and -UseDeviceCode to the sign-in, and shows the device code warning' {
            $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -Reconnect -UseDeviceCode -NoReport
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $UseDeviceAuthentication }
            Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -ParameterFilter { "$Object" -like '*ONLY*this console*' -and $ForegroundColor -eq 'Yellow' }
        }

        It 'shows a refused sign-in in red, without an error record, in interactive mode' {
            Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { throw "AADSTS90002: Tenant '11111111-2222-3333-4444-555555555555' not found." }
            { Invoke-SnapshotVM -Reconnect -TenantId '11111111-2222-3333-4444-555555555555' -NoReport } | Should -Not -Throw
            Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -ParameterFilter { "$Object" -like '*Sign-in failed or was cancelled*AADSTS90002*' -and $ForegroundColor -eq 'Red' }
        }

        It 'refuses the empty GUID in parameter mode, with a short error and no sign-in' {
            { Invoke-SnapshotVM -VmName 'vm-app-prod-01' -TenantId '00000000-0000-0000-0000-000000000000' -NoReport } | Should -Throw -ExpectedMessage '*only zeros*'
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0
        }
    }

    It 'says at the end of a -WhatIf run that nothing was created' {
        $null = Invoke-SnapshotVM -VmName 'vm-app-prod-01' -WhatIf
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { "$Object" -like '*Simulation finished: 3 snapshot(s) would be created. None was created (-WhatIf).*' }
    }

    It 'offers the current tenant, marked, when -TenantId is not one of the account, and goes on with it' {
        Mock -CommandName Write-Warning -ModuleName SnapshotVM -MockWith { }
        Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { }
        $script:Answers = New-Object -TypeName System.Collections.Queue
        # Tenant 1 (the current one), Enter for all subscriptions, Enter to quit
        foreach ($answer in '1', '', '') { $script:Answers.Enqueue($answer) }
        Mock -CommandName Read-Host -ModuleName SnapshotVM -MockWith { $script:Answers.Dequeue() }
        $null = Invoke-SnapshotVM -TenantId '11111111-2222-3333-4444-555555555555' -NoReport
        $script:Answers.Count | Should -Be 0
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -ParameterFilter { "$Object" -like '  1. Lab tenant (lab.example.invalid) (current)' }
        Should -Invoke Write-Host -ModuleName SnapshotVM -Times 1 -ParameterFilter { "$Object" -like 'Connected as user@example.invalid (tenant Lab tenant*' }
        Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0
    }
}
