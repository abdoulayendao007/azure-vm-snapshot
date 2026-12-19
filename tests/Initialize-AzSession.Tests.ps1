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
        Mock -CommandName Get-AzTenant -ModuleName SnapshotVM -MockWith { }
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

    Context 'tenant' {
        BeforeEach {
            Mock -CommandName Update-AzConfig -ModuleName SnapshotVM -MockWith { }
            Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith {
                $context = New-FakeContext
                if ($global:SnapshotTestTenant) { $context.Tenant.Id = $global:SnapshotTestTenant }
                $context
            }
            Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { $global:SnapshotTestTenant = if ($Tenant) { $Tenant } else { '00000000-0000-0000-0000-0000000000bb' } }
            Mock -CommandName Get-AzTenant -ModuleName SnapshotVM -MockWith {
                $all = @(
                    [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000009'; Name = 'Empty tenant'; DefaultDomain = 'empty.example.invalid' }
                    [pscustomobject]@{ Id = '00000000-0000-0000-0000-0000000000aa'; Name = 'Lab tenant'; DefaultDomain = 'lab.example.invalid' }
                )
                if ($TenantId) { $all | Where-Object { $_.Id -eq $TenantId } } else { $all }
            }
            # The current tenant has no enabled subscription; the lab tenant and the other account have one
            Mock -CommandName Get-AzSubscription -ModuleName SnapshotVM -MockWith {
                if ($TenantId -ne '00000000-0000-0000-0000-000000000009') { [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000005'; Name = 'sub-lab'; State = 'Enabled' } }
            }
        }

        AfterEach {
            Remove-Variable -Name SnapshotTestTenant -Scope Global -ErrorAction SilentlyContinue
        }

        It 'gives the name and the domain of the tenant' {
            $global:SnapshotTestTenant = '00000000-0000-0000-0000-0000000000aa'
            $session = InModuleScope SnapshotVM { Initialize-AzSession }
            $session.TenantName | Should -BeExactly 'Lab tenant (lab.example.invalid)'
        }

        It 'falls back to the tenant ID when Get-AzTenant fails' {
            $global:SnapshotTestTenant = '00000000-0000-0000-0000-0000000000aa'
            Mock -CommandName Get-AzTenant -ModuleName SnapshotVM -MockWith { throw 'Forbidden' }
            $session = InModuleScope SnapshotVM { Initialize-AzSession }
            $session.TenantName | Should -BeExactly '00000000-0000-0000-0000-0000000000aa'
        }

        It 'names the other tenants and -TenantId when no subscription is enabled, in non-interactive mode' {
            { InModuleScope SnapshotVM { Initialize-AzSession } } |
                Should -Throw -ExpectedMessage '*no enabled subscription*Lab tenant*00000000-0000-0000-0000-0000000000aa*-TenantId*'
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0
        }

        It 'suggests another account when no other tenant is reachable' {
            Mock -CommandName Get-AzTenant -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000009'; Name = 'Empty tenant'; DefaultDomain = 'empty.example.invalid' } }
            { InModuleScope SnapshotVM { Initialize-AzSession } } | Should -Throw -ExpectedMessage '*no enabled subscription*another account*Connect-AzAccount*'
        }

        It 'lets the user choose another tenant, then signs in to it' {
            $session = InModuleScope SnapshotVM {
                Initialize-AzSession -Interactive -ChooseTenant {
                    param($Message, $Tenants)
                    $global:SnapshotTestOffered = @($Tenants | ForEach-Object { $_.Id })
                    $global:SnapshotTestMessage = $Message
                    '00000000-0000-0000-0000-0000000000aa'
                }
            }
            $session.TenantId | Should -BeExactly '00000000-0000-0000-0000-0000000000aa'
            $session.Subscriptions.Count | Should -Be 1
            # The current tenant is not offered again
            $global:SnapshotTestOffered | Should -Be @('00000000-0000-0000-0000-0000000000aa')
            $global:SnapshotTestMessage | Should -BeLike '*no enabled subscription*Empty tenant*'
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Tenant -eq '00000000-0000-0000-0000-0000000000aa' }
            Should -Invoke Update-AzConfig -ModuleName SnapshotVM -Times 1 -ParameterFilter { $EnableLoginByWam -eq $false -and $Scope -eq 'Process' }
            Remove-Variable -Name SnapshotTestOffered, SnapshotTestMessage -Scope Global -ErrorAction SilentlyContinue
        }

        It 'signs in with another account when asked' {
            $session = InModuleScope SnapshotVM { Initialize-AzSession -Interactive -ChooseTenant { 'Account' } }
            $session.TenantId | Should -BeExactly '00000000-0000-0000-0000-0000000000bb'
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { -not $Tenant }
        }

        It 'returns nothing and signs in to nothing when the user quits' {
            $session = InModuleScope SnapshotVM { Initialize-AzSession -Interactive -ChooseTenant { $null } }
            $session | Should -BeNullOrEmpty
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0
        }
    }
}
