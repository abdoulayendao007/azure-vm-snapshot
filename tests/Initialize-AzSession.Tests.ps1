BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\AzStubs.ps1')
    Import-SnapshotModule
    Mock -CommandName Get-UICulture -ModuleName SnapshotVM -MockWith { [cultureinfo]'en-US' }

    function New-FakeContext {
        [pscustomobject]@{
            Account = [pscustomobject]@{ Id = 'user@example.invalid' }
            Tenant  = [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000009' }
        }
    }
}

Describe 'Initialize-AzSession' {
    BeforeEach {
        $global:SnapshotTestConnected = $false
        Mock -CommandName Get-AzSubscription -ModuleName SnapshotVM -MockWith {
            [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000001'; Name = 'sub-demo'; State = 'Enabled' }
            [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000002'; Name = 'sub-lab'; State = 'Enabled' }
            [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000003'; Name = 'sub-old'; State = 'Disabled' }
        }
        Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { $global:SnapshotTestConnected = $true }
    }

    AfterEach {
        Remove-Variable -Name SnapshotTestConnected -Scope Global -ErrorAction SilentlyContinue
    }

    It 'returns the account, the tenant and the enabled subscriptions only' {
        Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith { New-FakeContext }
        $session = InModuleScope SnapshotVM { Initialize-AzSession }
        $session.AccountId | Should -BeExactly 'user@example.invalid'
        $session.TenantId | Should -BeExactly '00000000-0000-0000-0000-000000000009'
        $session.Subscriptions.Count | Should -Be 2
        $session.Subscriptions['00000000-0000-0000-0000-000000000002'] | Should -BeExactly 'sub-lab'
        Should -Invoke Get-AzSubscription -ModuleName SnapshotVM -Times 1 -ParameterFilter { $TenantId -eq '00000000-0000-0000-0000-000000000009' }
    }

    It 'throws NotConnected without context in non-interactive mode' {
        Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith { $null }
        { InModuleScope SnapshotVM { Initialize-AzSession } } | Should -Throw -ExpectedMessage '*Connect-AzAccount*'
        Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0
    }

    It 'connects when interactive' {
        Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith { if ($global:SnapshotTestConnected) { New-FakeContext } }
        $session = InModuleScope SnapshotVM { Initialize-AzSession -Interactive }
        $session.AccountId | Should -BeExactly 'user@example.invalid'
        Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 1
    }

    Context 'sign-in' {
        BeforeEach {
            Mock -CommandName Update-AzConfig -ModuleName SnapshotVM -MockWith { }
            Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith {
                $context = New-FakeContext
                if ($global:SnapshotTestConnected) { $context.Tenant.Id = '00000000-0000-0000-0000-0000000000aa' }
                $context
            }
        }

        It 'keeps the current context when it is already on the requested tenant' {
            $session = InModuleScope SnapshotVM { Initialize-AzSession -Interactive -TenantId '00000000-0000-0000-0000-000000000009' }
            $session.TenantId | Should -BeExactly '00000000-0000-0000-0000-000000000009'
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0
            Should -Invoke Update-AzConfig -ModuleName SnapshotVM -Times 0
        }

        It 'signs in to the requested tenant when the current context is on another one' {
            $session = InModuleScope SnapshotVM { Initialize-AzSession -Interactive -TenantId '00000000-0000-0000-0000-0000000000aa' }
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Tenant -eq '00000000-0000-0000-0000-0000000000aa' }
            $session.TenantId | Should -BeExactly '00000000-0000-0000-0000-0000000000aa'
        }

        It 'asks to sign in to the requested tenant in non-interactive mode, without opening a window' {
            { InModuleScope SnapshotVM { Initialize-AzSession -TenantId 'lab.example.invalid' } } | Should -Throw -ExpectedMessage '*Connect-AzAccount -Tenant lab.example.invalid*'
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0
        }

        It 'turns off WAM and the subscription menu for this process only before signing in' {
            $null = InModuleScope SnapshotVM { Initialize-AzSession -Interactive -TenantId '00000000-0000-0000-0000-0000000000aa' }
            Should -Invoke Update-AzConfig -ModuleName SnapshotVM -Times 1 -ParameterFilter { $EnableLoginByWam -eq $false -and $Scope -eq 'Process' }
            Should -Invoke Update-AzConfig -ModuleName SnapshotVM -Times 1 -ParameterFilter { $LoginExperienceV2 -eq 'Off' -and $Scope -eq 'Process' }
        }

        It 'still signs in when an older Az.Accounts rejects these settings' {
            Mock -CommandName Update-AzConfig -ModuleName SnapshotVM -MockWith { throw 'A parameter cannot be found' }
            $null = InModuleScope SnapshotVM { Initialize-AzSession -Interactive -TenantId '00000000-0000-0000-0000-0000000000aa' }
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 1 -Exactly
        }
    }

    It 'checks that the Az commands exist' {
        Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith { New-FakeContext }
        Mock -CommandName Get-Command -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Name = $Name } }
        $null = InModuleScope SnapshotVM { Initialize-AzSession }
        foreach ($command in 'Get-AzContext', 'New-AzSnapshot', 'Search-AzGraph') {
            Should -Invoke Get-Command -ModuleName SnapshotVM -Times 1 -ParameterFilter ([scriptblock]::Create("`$Name -eq '$command'"))
        }
    }

    It 'throws a clear message naming the missing Az modules, before any Azure call' {
        Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith { New-FakeContext }
        Mock -CommandName Get-Command -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Name = $Name } }
        Mock -CommandName Get-Command -ModuleName SnapshotVM -ParameterFilter { $Name -in @('Search-AzGraph', 'New-AzSnapshot') } -MockWith { $null }
        { InModuleScope SnapshotVM { Initialize-AzSession } } | Should -Throw -ExpectedMessage '*Az.Compute, Az.ResourceGraph*Install-Module*'
        Should -Invoke Get-AzContext -ModuleName SnapshotVM -Times 0
    }

    It 'throws a clear message when no subscription is enabled' {
        Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith { New-FakeContext }
        Mock -CommandName Get-AzSubscription -ModuleName SnapshotVM -MockWith {
            [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000003'; Name = 'sub-old'; State = 'Disabled' }
        }
        { InModuleScope SnapshotVM { Initialize-AzSession } } | Should -Throw -ExpectedMessage '*user@example.invalid*no enabled subscription*'
    }
}
