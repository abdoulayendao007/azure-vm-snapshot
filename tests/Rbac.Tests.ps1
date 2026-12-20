BeforeAll {
    . (Join-Path -Path $PSScriptRoot -ChildPath '_Helpers\TestHelpers.ps1')
    $script:RolePath = Join-Path -Path (Get-RepoRoot) -ChildPath 'docs\rbac\SnapshotVM-Operator.json'
    $script:Role = Get-Content -LiteralPath $script:RolePath -Raw | ConvertFrom-Json
}

Describe 'The minimal custom role' {
    It 'is a custom role in the format of New-AzRoleDefinition and az role definition create' {
        foreach ($key in 'Name', 'IsCustom', 'Description', 'Actions', 'NotActions', 'DataActions', 'NotDataActions', 'AssignableScopes') {
            $script:Role.PSObject.Properties.Name | Should -Contain $key
        }
        $script:Role.IsCustom | Should -BeTrue
        $script:Role.Name | Should -BeExactly 'SnapshotVM Operator'
    }

    It 'grants exactly the actions documented in docs/rbac/README.md' {
        $expected = @(
            'Microsoft.Resources/subscriptions/read'
            'Microsoft.ResourceGraph/resources/read'
            'Microsoft.Compute/virtualMachines/read'
            'Microsoft.Compute/disks/read'
            'Microsoft.Compute/snapshots/read'
            'Microsoft.Compute/snapshots/write'
            'Microsoft.Compute/locations/operations/read'
            'Microsoft.Compute/locations/diskOperations/read'
        )
        @($script:Role.Actions) | Should -Be $expected
        $readme = Get-Content -LiteralPath (Join-Path -Path (Get-RepoRoot) -ChildPath 'docs\rbac\README.md') -Raw
        foreach ($action in $expected) { $readme | Should -Match ([regex]::Escape("| ``$action`` |")) }
    }

    It 'has no wildcard, no delete, no data action and no write except the snapshots' {
        @($script:Role.Actions | Where-Object { $_ -match '\*' }).Count | Should -Be 0
        @($script:Role.Actions | Where-Object { $_ -match '/delete$' }).Count | Should -Be 0
        @($script:Role.Actions | Where-Object { $_ -match '/(write|action)$' }) | Should -Be @('Microsoft.Compute/snapshots/write')
        @($script:Role.NotActions).Count | Should -Be 0
        @($script:Role.DataActions).Count | Should -Be 0
        @($script:Role.NotDataActions).Count | Should -Be 0
    }

    It 'ships with a placeholder subscription only, never a real one' {
        @($script:Role.AssignableScopes) | Should -Be @('/subscriptions/00000000-0000-0000-0000-000000000000')
    }
}
