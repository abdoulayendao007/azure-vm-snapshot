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
        Use-DirectSignIn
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
            Mock -CommandName Set-AzContext -ModuleName SnapshotVM -MockWith { }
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
            Mock -CommandName Get-AzTenant -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Id = '00000000-0000-0000-0000-0000000000aa'; Name = 'Lab tenant'; DefaultDomain = 'lab.example.invalid' } }
            $session = InModuleScope SnapshotVM { Initialize-AzSession -Interactive -TenantId '00000000-0000-0000-0000-0000000000aa' }
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Tenant -eq '00000000-0000-0000-0000-0000000000aa' }
            $session.TenantId | Should -BeExactly '00000000-0000-0000-0000-0000000000aa'
        }

        It 'explains, in non-interactive mode, that the tenant is not one of the account, without opening a window' {
            { InModuleScope SnapshotVM { Initialize-AzSession -TenantId 'lab.example.invalid' } } | Should -Throw -ExpectedMessage '*lab.example.invalid*not among*-Reconnect*'
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0
        }

        It 'turns off WAM and the subscription menu for this process only before signing in' {
            Mock -CommandName Get-AzTenant -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Id = '00000000-0000-0000-0000-0000000000aa'; Name = 'Lab tenant'; DefaultDomain = 'lab.example.invalid' } }
            $null = InModuleScope SnapshotVM { Initialize-AzSession -Interactive -TenantId '00000000-0000-0000-0000-0000000000aa' }
            Should -Invoke Update-AzConfig -ModuleName SnapshotVM -Times 1 -ParameterFilter { $EnableLoginByWam -eq $false -and $Scope -eq 'Process' }
            Should -Invoke Update-AzConfig -ModuleName SnapshotVM -Times 1 -ParameterFilter { $LoginExperienceV2 -eq 'Off' -and $Scope -eq 'Process' }
        }

        It 'still signs in when an older Az.Accounts rejects these settings' {
            Mock -CommandName Get-AzTenant -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Id = '00000000-0000-0000-0000-0000000000aa'; Name = 'Lab tenant'; DefaultDomain = 'lab.example.invalid' } }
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

    Context 'tenant check and sign-in failures' {
        BeforeEach {
            $global:SnapshotTestTenant = '00000000-0000-0000-0000-000000000009'
            $global:SnapshotTestNotes = New-Object -TypeName System.Collections.Generic.List[string]
            Mock -CommandName Update-AzConfig -ModuleName SnapshotVM -MockWith { }
            Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith {
                $context = New-FakeContext
                $context.Tenant.Id = $global:SnapshotTestTenant
                $context
            }
            Mock -CommandName Get-AzTenant -ModuleName SnapshotVM -MockWith {
                $all = @(
                    [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000009'; Name = 'Home tenant'; DefaultDomain = 'home.example.invalid'; Domains = @('home.example.invalid') }
                    [pscustomobject]@{ Id = '11111111-2222-3333-4444-555555555555'; Name = 'Lab tenant'; DefaultDomain = 'lab.example.invalid'; Domains = @('lab.example.invalid', 'lab2.example.invalid') }
                )
                if ($TenantId) { $all | Where-Object { $_.Id -eq $TenantId } } else { $all }
            }
            Mock -CommandName Set-AzContext -ModuleName SnapshotVM -MockWith { $global:SnapshotTestTenant = $Tenant }
            Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { $global:SnapshotTestNotes.Add('connect'); if ($Tenant) { $global:SnapshotTestTenant = $Tenant } }
            $script:Notify = { param($Message) $global:SnapshotTestNotes.Add("note: $Message") }
        }

        AfterEach {
            Remove-Variable -Name SnapshotTestTenant, SnapshotTestNotes -Scope Global -ErrorAction SilentlyContinue
        }

        It 'refuses the empty GUID before any sign-in' {
            { InModuleScope SnapshotVM { Initialize-AzSession -Interactive -TenantId '00000000-0000-0000-0000-000000000000' } } | Should -Throw -ExpectedMessage '*00000000-0000-0000-0000-000000000000*only zeros*'
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0
            Should -Invoke Set-AzContext -ModuleName SnapshotVM -Times 0
        }

        It 'refuses a tenant that is neither a GUID nor a domain: <Value>' -ForEach @(@{ Value = 'not a tenant' }, @{ Value = '1234-5678' }, @{ Value = 'contoso' }) {
            { InModuleScope SnapshotVM -Parameters @{ Value = $Value } { param($Value) Initialize-AzSession -Interactive -TenantId $Value } } | Should -Throw -ExpectedMessage '*not a valid tenant*'
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0
        }

        It 'switches to a tenant of the account without opening the browser, by ID or by domain: <Value>' -ForEach @(@{ Value = '11111111-2222-3333-4444-555555555555' }, @{ Value = 'LAB2.example.invalid' }) {
            $session = InModuleScope SnapshotVM -Parameters @{ Value = $Value } { param($Value) Initialize-AzSession -Interactive -TenantId $Value }
            $session.TenantId | Should -BeExactly '11111111-2222-3333-4444-555555555555'
            Should -Invoke Set-AzContext -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Tenant -eq '11111111-2222-3333-4444-555555555555' -and $Scope -eq 'Process' }
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0
        }

        It 'opens the browser, after a warning, only when Azure refuses the switch' {
            Mock -CommandName Set-AzContext -ModuleName SnapshotVM -MockWith { throw 'Interaction required' }
            $session = InModuleScope SnapshotVM -Parameters @{ Notify = $script:Notify } { param($Notify) Initialize-AzSession -Interactive -TenantId '11111111-2222-3333-4444-555555555555' -Notify $Notify }
            $session.TenantId | Should -BeExactly '11111111-2222-3333-4444-555555555555'
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Tenant -eq '11111111-2222-3333-4444-555555555555' -and -not $UseDeviceAuthentication }
            $global:SnapshotTestNotes.Count | Should -Be 2
            $global:SnapshotTestNotes[0] | Should -BeLike 'note: *sign-in page will open*Ctrl+C*'
            $global:SnapshotTestNotes[1] | Should -BeExactly 'connect'
        }

        It 'explains that the tenant is not one of the account and offers all its tenants, the current one included, without opening the browser' {
            $choice = InModuleScope SnapshotVM {
                $null = Initialize-AzSession -Interactive -TenantId '99999999-2222-3333-4444-555555555555' -ChooseTenant {
                    param($Message, $Tenants, $CurrentTenantId)
                    $global:SnapshotTestOffered = @($Tenants | ForEach-Object { $_.Id })
                    $global:SnapshotTestCurrent = $CurrentTenantId
                    $global:SnapshotTestMessage = $Message
                    $null
                }
            }
            $global:SnapshotTestMessage | Should -BeLike '*99999999-2222-3333-4444-555555555555*not among*user@example.invalid*'
            $global:SnapshotTestOffered | Should -Be @('00000000-0000-0000-0000-000000000009', '11111111-2222-3333-4444-555555555555')
            $global:SnapshotTestCurrent | Should -BeExactly '00000000-0000-0000-0000-000000000009'
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0
            Remove-Variable -Name SnapshotTestOffered, SnapshotTestMessage, SnapshotTestCurrent -Scope Global -ErrorAction SilentlyContinue
        }

        It 'stays on the current tenant, without any sign-in, when the user chooses it' {
            Mock -CommandName Get-AzTenant -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000009'; TenantId = '00000000-0000-0000-0000-000000000009'; Name = 'Home tenant'; DefaultDomain = 'home.example.invalid'; Domains = @('home.example.invalid') } }
            Mock -CommandName Get-AzSubscription -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000001'; Name = 'sub-demo'; State = 'Enabled' } }
            $session = InModuleScope SnapshotVM {
                Initialize-AzSession -Interactive -TenantId '99999999-2222-3333-4444-555555555555' -ChooseTenant {
                    param($Message, $Tenants, $CurrentTenantId)
                    $global:SnapshotTestOffered = @($Tenants | ForEach-Object { $_.Id })
                    @($Tenants)[0].Id
                }
            }
            $global:SnapshotTestOffered | Should -Be @('00000000-0000-0000-0000-000000000009')
            $session.TenantId | Should -BeExactly '00000000-0000-0000-0000-000000000009'
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0
            Should -Invoke Set-AzContext -ModuleName SnapshotVM -Times 0
            Remove-Variable -Name SnapshotTestOffered -Scope Global -ErrorAction SilentlyContinue
        }

        It 'lists the tenants of the account in non-interactive mode' {
            { InModuleScope SnapshotVM { Initialize-AzSession -TenantId '99999999-2222-3333-4444-555555555555' } } |
                Should -Throw -ExpectedMessage '*not among*Lab tenant (lab.example.invalid) (11111111-2222-3333-4444-555555555555)*-Reconnect*'
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0
        }

        It 'lists the tenant of the account even when it has a single one' {
            Mock -CommandName Get-AzTenant -ModuleName SnapshotVM -MockWith { [pscustomobject]@{ Id = '00000000-0000-0000-0000-000000000009'; Name = 'Home tenant'; DefaultDomain = 'home.example.invalid' } }
            { InModuleScope SnapshotVM { Initialize-AzSession -TenantId '99999999-2222-3333-4444-555555555555' } } |
                Should -Throw -ExpectedMessage '*not among*Home tenant (home.example.invalid) (00000000-0000-0000-0000-000000000009)*-Reconnect*'
        }

        It '-Reconnect signs in again even when connected, to the requested tenant without checking it' {
            $session = InModuleScope SnapshotVM { Initialize-AzSession -Reconnect -TenantId '99999999-2222-3333-4444-555555555555' }
            $session.TenantId | Should -BeExactly '99999999-2222-3333-4444-555555555555'
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Tenant -eq '99999999-2222-3333-4444-555555555555' }
            Should -Invoke Set-AzContext -ModuleName SnapshotVM -Times 0
        }

        It '-Reconnect alone opens a new sign-in' {
            $null = InModuleScope SnapshotVM { Initialize-AzSession -Reconnect }
            Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { -not $Tenant }
        }

        It 'gives a clear message when the sign-in is refused: <Reason>' -ForEach @(
            @{ Reason = 'AADSTS90002: Tenant ''99999999-2222-3333-4444-555555555555'' not found.' }
            @{ Reason = 'User canceled authentication.' }
        ) {
            Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { throw $Reason }
            $expected = '*Sign-in failed or was cancelled*' + [WildcardPattern]::Escape(($Reason -split ':')[0]) + '*'
            { InModuleScope SnapshotVM { Initialize-AzSession -Reconnect -TenantId '99999999-2222-3333-4444-555555555555' } } | Should -Throw -ExpectedMessage $expected
        }

        It 'does not fail silently when the sign-in comes back on another tenant' {
            Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { }
            { InModuleScope SnapshotVM { Initialize-AzSession -Reconnect -TenantId '99999999-2222-3333-4444-555555555555' } } |
                Should -Throw -ExpectedMessage '*99999999-2222-3333-4444-555555555555*did not succeed*00000000-0000-0000-0000-000000000009*'
        }

        Context 'without any answer from the browser' {
            BeforeEach { Use-EndlessSignIn -TimeoutSeconds 1 }
            AfterEach { InModuleScope SnapshotVM { $script:SignInTimeoutSeconds = 120 } }

            It '-Reconnect gives up with a clear message and keeps the previous connection' {
                { InModuleScope SnapshotVM { Initialize-AzSession -Reconnect } } | Should -Throw -ExpectedMessage 'No answer*1 second*previous connection is kept: user@example.invalid*'
                Should -Invoke Set-AzContext -ModuleName SnapshotVM -Times 0
            }

            It 'gives up too when another account is chosen in the list of tenants' {
                Mock -CommandName Get-AzSubscription -ModuleName SnapshotVM -MockWith { }
                { InModuleScope SnapshotVM { Initialize-AzSession -Interactive -ChooseTenant { 'Account' } } } | Should -Throw -ExpectedMessage 'No answer*previous connection is kept*'
            }

            It 'says nothing about a previous connection when there was none' {
                Mock -CommandName Get-AzContext -ModuleName SnapshotVM -MockWith { $null }
                $failure = $null
                try { InModuleScope SnapshotVM { Initialize-AzSession -Interactive } } catch { $failure = $_.Exception.Message }
                $failure | Should -BeLike 'No answer*'
                $failure | Should -Not -BeLike '*previous connection*'
            }

            It 'tells a cancelled sign-in from a refused one' {
                InModuleScope SnapshotVM { $script:SignInTimeoutSeconds = 60 }
                { InModuleScope SnapshotVM { Initialize-AzSession -Reconnect -OnWait { $true } } } | Should -Throw -ExpectedMessage 'Sign-in cancelled.*previous connection is kept*'
            }
        }

        It 'comes back to the previous connection when the sign-in ended on another account and tenant' {
            Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { $global:SnapshotTestTenant = '22222222-2222-3333-4444-555555555555' }
            Mock -CommandName Set-AzContext -ModuleName SnapshotVM -MockWith { $global:SnapshotTestTenant = $Context.Tenant.Id }
            { InModuleScope SnapshotVM { Initialize-AzSession -Reconnect -TenantId '99999999-2222-3333-4444-555555555555' } } |
                Should -Throw -ExpectedMessage '*did not succeed*22222222-2222-3333-4444-555555555555*previous connection is kept*'
            Should -Invoke Set-AzContext -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $Context.Tenant.Id -eq '00000000-0000-0000-0000-000000000009' -and $Scope -eq 'Process' }
        }

        Context 'with a device code' {
            It 'uses it only when asked, after a warning against code phishing, and lets Az show the code' {
                $null = InModuleScope SnapshotVM -Parameters @{ Notify = $script:Notify } { param($Notify) Initialize-AzSession -Reconnect -UseDeviceCode -Notify $Notify }
                Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 1 -Exactly -ParameterFilter { $UseDeviceAuthentication -and $PesterBoundParameters['WarningAction'] -eq 'Continue' -and $PesterBoundParameters['InformationAction'] -eq 'Continue' }
                $global:SnapshotTestNotes[0] | Should -BeLike 'note: *ONLY*this console*blocked*'
                $global:SnapshotTestNotes[0] | Should -Not -BeLike '*sign-in page will open*'
            }

            It 'is never used by default' {
                $null = InModuleScope SnapshotVM { Initialize-AzSession -Reconnect }
                Should -Invoke Connect-AzAccount -ModuleName SnapshotVM -Times 0 -ParameterFilter { $UseDeviceAuthentication }
            }

            It 'explains a refusal by Conditional Access and suggests the browser sign-in' {
                Mock -CommandName Connect-AzAccount -ModuleName SnapshotVM -MockWith { throw 'AADSTS53003: Access has been blocked by Conditional Access policies.' }
                { InModuleScope SnapshotVM { Initialize-AzSession -Reconnect -UseDeviceCode } } | Should -Throw -ExpectedMessage '*Conditional Access*AADSTS53003*without -UseDeviceCode*'
            }
        }
    }
}
