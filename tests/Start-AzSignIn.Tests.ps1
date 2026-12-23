BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    Import-SnapshotModule

    # Stands for the Az.Accounts module in the background runspace: a real module file, not a mock
    $script:Marker = Join-Path -Path $TestDrive -ChildPath 'marker.txt'
    $script:FakeModule = Join-Path -Path $TestDrive -ChildPath 'FakeAccounts.psm1'
    Set-Content -LiteralPath $script:FakeModule -Value (@"
function Connect-AzAccount {
    [CmdletBinding(SupportsShouldProcess = `$true)]
    param([string]`$Tenant)
    if (`$Tenant -eq 'refused') { throw 'AADSTS90002: Tenant not found.' }
    if (`$Tenant -eq 'endless') { try { Start-Sleep -Seconds 600 } finally { [IO.File]::WriteAllText('$script:Marker', 'stopped') } }
    [IO.File]::WriteAllText('$script:Marker', "signed in to `$Tenant")
}
"@)

    function Invoke-TestSignIn {
        param([string]$Tenant, [int]$TimeoutSeconds = 60, [scriptblock]$OnWait)
        InModuleScope SnapshotVM -Parameters @{ Tenant = $Tenant; TimeoutSeconds = $TimeoutSeconds; OnWait = $OnWait } {
            param($Tenant, $TimeoutSeconds, $OnWait)
            Invoke-AzSignIn -Parameters @{ Tenant = $Tenant } -TimeoutSeconds $TimeoutSeconds -OnWait $OnWait
        }
    }
}

Describe 'Invoke-AzSignIn' {
    BeforeEach {
        Remove-Item -LiteralPath $script:Marker -ErrorAction SilentlyContinue
        Mock -CommandName Get-AzAccountsModulePath -ModuleName SnapshotVM -MockWith { $script:FakeModule }
    }

    It 'signs in, in the background, with the parameters given' {
        $result = Invoke-TestSignIn -Tenant 'lab.example.invalid'
        $result.Outcome | Should -BeExactly 'Completed'
        $result.Failure | Should -BeNullOrEmpty
        Get-Content -LiteralPath $script:Marker | Should -BeExactly 'signed in to lab.example.invalid'
    }

    It 'gives back the message of a refused sign-in' {
        $result = Invoke-TestSignIn -Tenant 'refused'
        $result.Outcome | Should -BeExactly 'Completed'
        $result.Failure | Should -BeExactly 'AADSTS90002: Tenant not found.'
    }

    It 'gives up after the time limit, and really stops the sign-in' {
        $clock = [Diagnostics.Stopwatch]::StartNew()
        (Invoke-TestSignIn -Tenant 'endless' -TimeoutSeconds 2).Outcome | Should -BeExactly 'TimedOut'
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 30
        Get-Content -LiteralPath $script:Marker | Should -BeExactly 'stopped'
    }

    It 'stops as soon as the caller cancels, and tells it the time left' {
        $global:SnapshotTestLeft = New-Object -TypeName System.Collections.Generic.List[int]
        try {
            $result = Invoke-TestSignIn -Tenant 'endless' -OnWait { param($SecondsLeft) $global:SnapshotTestLeft.Add($SecondsLeft); Start-Sleep -Milliseconds 300; $global:SnapshotTestLeft.Count -ge 4 }
            $result.Outcome | Should -BeExactly 'Cancelled'
            $global:SnapshotTestLeft[0] | Should -Be 60
            Get-Content -LiteralPath $script:Marker | Should -BeExactly 'stopped'
        }
        finally { Remove-Variable -Name SnapshotTestLeft -Scope Global }
    }
}