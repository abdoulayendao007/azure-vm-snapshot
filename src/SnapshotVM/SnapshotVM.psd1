@{
    RootModule           = 'SnapshotVM.psm1'
    ModuleVersion        = '1.0.0'

    # Never change the GUID: the PowerShell Gallery identifies the module by its name and GUID
    GUID                 = 'cd8ae62f-96a6-4784-b4d5-ccc3a0f2e13a'

    Author               = 'Abdoulaye Ndao'
    Copyright            = 'Copyright (c) 2026 Abdoulaye Ndao. MIT License.'
    Description          = 'Snapshot every disk (OS and data) of an Azure VM in a few steps, from a window or the console. Finds the VM in every visible subscription with Azure Resource Graph, names each snapshot consistently, copies and computes tags from configurable rules, disables network access by default, asks for confirmation and writes a CSV report. Supports -WhatIf. Not a backup solution: for scheduled or multi-disk consistent backups, use Azure Backup or VM restore points.'

    PowerShellVersion    = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')

    # Minimum versions: Az.Compute 4.21.0 added -PublicNetworkAccess to New-AzSnapshotConfig,
    # Az.Compute 4.21.0 itself needs Az.Accounts 2.7.0, and Az.ResourceGraph 0.11.0 has the current output type of Search-AzGraph
    RequiredModules      = @(
        @{ ModuleName = 'Az.Accounts'; ModuleVersion = '2.7.0' }
        @{ ModuleName = 'Az.Compute'; ModuleVersion = '4.21.0' }
        @{ ModuleName = 'Az.ResourceGraph'; ModuleVersion = '0.11.0' }
    )

    FunctionsToExport    = @('Invoke-SnapshotVM', 'Show-SnapshotVM')
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()

    PrivateData          = @{
        PSData = @{
            Tags         = @('Azure', 'AzureVM', 'Snapshot', 'ManagedDisk', 'Disk', 'Compute', 'VM', 'ResourceGraph', 'WPF', 'GUI', 'Windows', 'PSEdition_Desktop', 'PSEdition_Core')
            ProjectUri   = 'https://github.com/abdoulayendao007/azure-vm-snapshot'
            LicenseUri   = 'https://github.com/abdoulayendao007/azure-vm-snapshot/blob/main/LICENSE'
            ReleaseNotes = 'First public release: console (Invoke-SnapshotVM) and window (Show-SnapshotVM), English and French. Full history: https://github.com/abdoulayendao007/azure-vm-snapshot/blob/main/CHANGELOG.md'
        }
    }
}
