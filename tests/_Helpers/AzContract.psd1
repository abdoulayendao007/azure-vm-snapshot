# What the module uses from the real Az modules, checked by tests\AzContract.Tests.ps1.
# Add a line here whenever the module calls a new Az cmdlet, parameter or property.
@{
    Cmdlets    = @(
        @{ Module = 'Az.Accounts'; Cmdlet = 'Connect-AzAccount'; Parameters = @('Tenant', 'UseDeviceAuthentication', 'WhatIf', 'Confirm') }
        @{ Module = 'Az.Accounts'; Cmdlet = 'Get-AzContext'; Parameters = @() }
        @{ Module = 'Az.Accounts'; Cmdlet = 'Set-AzContext'; Parameters = @('Subscription', 'Tenant', 'Context', 'Scope', 'WhatIf', 'Confirm') }
        @{ Module = 'Az.Accounts'; Cmdlet = 'Get-AzSubscription'; Parameters = @('TenantId') }
        @{ Module = 'Az.Accounts'; Cmdlet = 'Get-AzTenant'; Parameters = @('TenantId') }
        @{ Module = 'Az.Accounts'; Cmdlet = 'Update-AzConfig'; Parameters = @('EnableLoginByWam', 'LoginExperienceV2', 'Scope', 'WhatIf', 'Confirm') }
        @{ Module = 'Az.Compute'; Cmdlet = 'Get-AzVM'; Parameters = @('ResourceGroupName', 'Name') }
        @{ Module = 'Az.Compute'; Cmdlet = 'Get-AzDisk'; Parameters = @('ResourceGroupName', 'DiskName') }
        @{ Module = 'Az.Compute'; Cmdlet = 'Get-AzSnapshot'; Parameters = @('ResourceGroupName') }
        @{ Module = 'Az.Compute'; Cmdlet = 'New-AzSnapshotConfig'; Parameters = @('SkuName', 'Location', 'CreateOption', 'SourceUri', 'NetworkAccessPolicy', 'PublicNetworkAccess', 'Incremental', 'Tag', 'WhatIf', 'Confirm') }
        @{ Module = 'Az.Compute'; Cmdlet = 'New-AzSnapshot'; Parameters = @('ResourceGroupName', 'SnapshotName', 'Snapshot', 'AsJob', 'WhatIf', 'Confirm') }
        @{ Module = 'Az.ResourceGraph'; Cmdlet = 'Search-AzGraph'; Parameters = @('Query', 'Subscription', 'First', 'SkipToken') }
    )

    # Properties read on the objects returned by Az, as paths from the output type of each cmdlet
    Properties = @{
        'Get-AzContext'      = @('Account.Id', 'Tenant.Id')
        'Get-AzSubscription' = @('Id', 'Name', 'State')
        'Get-AzTenant'       = @('Id', 'Name', 'DefaultDomain', 'Domains')
        'Get-AzVM'           = @('StorageProfile.OsDisk.Name', 'StorageProfile.OsDisk.DiffDiskSettings', 'StorageProfile.OsDisk.ManagedDisk.Id', 'StorageProfile.DataDisks.Lun', 'StorageProfile.DataDisks.Name', 'StorageProfile.DataDisks.ManagedDisk.Id')
        'Get-AzDisk'         = @('Id', 'Name', 'Location', 'DiskSizeGB', 'Sku.Name')
        'Get-AzSnapshot'     = @('Name')
        'New-AzSnapshot'     = @('Id')
        'Search-AzGraph'     = @('Data', 'SkipToken')
    }
}
