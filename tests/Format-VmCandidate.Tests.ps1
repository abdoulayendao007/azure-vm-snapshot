BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    Import-SnapshotModule

    function Format-TestVm {
        param([hashtable]$Tags = @{ Project = 'Demo' }, [bool]$Environment = $false)
        $vm = [pscustomobject]@{
            Name = 'vm-app-prod-01'; ResourceGroup = 'rg-demo'; SubscriptionName = 'sub-demo'; PowerState = 'running'
            VmSize = 'Standard_B2s'; OsType = 'Linux'; DiskCount = 3; Tags = $Tags
        }
        InModuleScope SnapshotVM -Parameters @{ Vm = $vm; Environment = $Environment } {
            param($Vm, $Environment)
            Set-SnapshotLanguage -Language 'en'
            $config = @{ Environment = @{ Enabled = $Environment; Pattern = '(?i)-(prod|dev)(-|$)'; Map = @{ prod = 'Production'; dev = 'Development' }; Default = 'Unknown' } }
            @(Format-VmCandidate -Vm $Vm -Config $config)
        }
    }
}

Describe 'Format-VmCandidate' {
    It 'shows the size, the OS and the number of disks on the first line' {
        $lines = Format-TestVm
        $lines.Count | Should -Be 2
        $lines[0] | Should -BeExactly '  vm-app-prod-01  rg-demo  sub-demo  running  Standard_B2s  Linux  3 disk(s)'
    }

    It 'adds the environment when detection is enabled' {
        (Format-TestVm -Environment $true)[0] | Should -BeLike '*3 disk(s)  Production'
    }

    It 'shows the tags sorted by name on the second line' {
        (Format-TestVm -Tags @{ Project = 'Demo'; Owner = 'Team-A' })[1] | Should -BeExactly '      Tags: Owner=Team-A; Project=Demo'
    }

    It 'shows the first 3 tags then the number of the others' {
        $tags = @{ A = '1'; B = '2'; C = '3'; D = '4'; E = '5' }
        (Format-TestVm -Tags $tags)[1] | Should -BeExactly '      Tags: A=1; B=2; C=3 (+2)'
    }

    It 'says when the VM has no tag' {
        (Format-TestVm -Tags @{})[1] | Should -BeExactly '      Tags: (none)'
    }
}