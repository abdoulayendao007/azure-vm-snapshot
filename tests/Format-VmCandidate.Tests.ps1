BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    Import-SnapshotModule

    function Format-TestVm {
        param([hashtable]$Tags = @{ Project = 'Demo' }, [bool]$Environment = $false, [string]$Name = 'vm-app-prod-01', [hashtable]$Colors = @{ Production = 'Red' })
        $vm = [pscustomobject]@{
            Name = $Name; ResourceGroup = 'rg-demo'; SubscriptionName = 'sub-demo'; SubscriptionId = '00000000-0000-0000-0000-000000000001'
            Location = 'canadacentral'; PowerState = 'running'; VmSize = 'Standard_B2s'; OsType = 'Linux'; DiskCount = 3; Tags = $Tags
        }
        InModuleScope SnapshotVM -Parameters @{ Vm = $vm; Environment = $Environment; Colors = $Colors } {
            param($Vm, $Environment, $Colors)
            Set-SnapshotLanguage -Language 'en'
            $config = @{ Environment = @{ Enabled = $Environment; Pattern = '(?i)-(prod|dev)(-|$)'; Map = @{ prod = 'Production'; dev = 'Development' }; Default = 'Unknown'; Colors = $Colors } }
            @(Format-VmCandidate -Vm $Vm -Config $config)
        }
    }

    function Get-Text { param([object[]]$Lines) @($Lines | ForEach-Object { $_.Text }) }
}

Describe 'Format-VmCandidate' {
    It 'starts with the name highlighted' {
        $lines = Format-TestVm
        $lines[0].Text | Should -BeExactly ' vm-app-prod-01 '
        $lines[0].BackgroundColor | Should -BeExactly 'DarkBlue'
    }

    It 'shows the subscription with its ID, the group, the region, size and OS, disks and state' {
        $text = Get-Text (Format-TestVm)
        $text | Should -Contain '   Subscription   : sub-demo (00000000-0000-0000-0000-000000000001)'
        $text | Should -Contain '   Resource group : rg-demo'
        $text | Should -Contain '   Region         : canadacentral'
        $text | Should -Contain '   Size / OS      : Standard_B2s / Linux'
        $text | Should -Contain '   Disks          : 1 OS + 2 data'
        $text | Should -Contain '   State          : running'
    }

    It 'shows every tag, sorted by name' {
        $tags = @{ E = '5'; A = '1'; C = '3'; B = '2'; D = '4' }
        (Get-Text (Format-TestVm -Tags $tags))[-1] | Should -BeExactly '   Tags           : A=1; B=2; C=3; D=4; E=5'
    }

    It 'says when the VM has no tag' {
        (Get-Text (Format-TestVm -Tags @{}))[-1] | Should -BeExactly '   Tags           : (none)'
    }

    It 'shows no environment line when detection is disabled' {
        Get-Text (Format-TestVm) | Where-Object { $_ -like '*Environment*' } | Should -BeNullOrEmpty
    }

    It 'shows the environment in the color of Environment.Colors' {
        $line = Format-TestVm -Environment $true | Where-Object { $_.Text -like '*Environment*' }
        $line.Text | Should -BeExactly '   Environment    : Production'
        $line.ForegroundColor | Should -BeExactly 'Red'
    }

    It 'uses gray for an environment without a color' {
        $line = Format-TestVm -Environment $true -Name 'vm-app-dev-01' | Where-Object { $_.Text -like '*Environment*' }
        $line.ForegroundColor | Should -BeExactly 'Gray'
    }
}