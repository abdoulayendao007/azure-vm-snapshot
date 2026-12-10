BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    Import-SnapshotModule

    function Get-TestEnvironment {
        param([string]$VmName, [bool]$Enabled = $true)
        InModuleScope SnapshotVM -Parameters @{ VmName = $VmName; Enabled = $Enabled } {
            param($VmName, $Enabled)
            $config = @{
                Environment = @{
                    Enabled = $Enabled
                    Pattern = '(?i)-(prod|acc|dev|qa)(-|$)'
                    Map     = @{ prod = 'Production'; acc = 'Acceptance'; dev = 'Development' }
                    Default = 'Unknown'
                }
            }
            Get-VmEnvironment -VmName $VmName -Config $config
        }
    }
}

Describe 'Get-VmEnvironment' {
    It 'returns nothing when detection is disabled' {
        Get-TestEnvironment -VmName 'vm-app-prod-01' -Enabled $false | Should -BeNullOrEmpty
    }

    It 'maps the captured code' {
        Get-TestEnvironment -VmName 'vm-app-prod-01' | Should -BeExactly 'Production'
    }

    It 'matches at the end of the name, whatever the case' {
        Get-TestEnvironment -VmName 'vm-app-PROD' | Should -BeExactly 'Production'
    }

    It 'returns the default when the pattern does not match' {
        Get-TestEnvironment -VmName 'vm-app-01' | Should -BeExactly 'Unknown'
    }

    It 'returns the default when the captured code is not in the map' {
        Get-TestEnvironment -VmName 'vm-app-qa-01' | Should -BeExactly 'Unknown'
    }
}
