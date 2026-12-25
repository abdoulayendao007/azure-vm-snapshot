@{
    RootModule           = 'SnapshotVM.psm1'
    ModuleVersion        = '1.0.1'

    # Never change the GUID: the PowerShell Gallery identifies the module by its name and GUID
    GUID                 = 'cd8ae62f-96a6-4784-b4d5-ccc3a0f2e13a'

    Author               = 'Abdoulaye Ndao'
    Copyright            = 'Copyright (c) 2026 Abdoulaye Ndao. MIT License.'
    Description          = 'Snapshot every disk (OS and data) of an Azure VM in a few steps, from a window or the console. Finds the VM in every visible subscription with Azure Resource Graph, names each snapshot consistently, copies and computes tags from configurable rules, disables network access by default, asks for confirmation and writes a CSV report. Supports -WhatIf. Not a backup solution: for scheduled or multi-disk consistent backups, use Azure Backup or VM restore points.'

    PowerShellVersion    = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')

    # Minimum versions: the modules of Az 12.0.0, released and tested together. Az.Accounts 3.0.0 is the first
    # version with both sign-in settings the module turns off (EnableLoginByWam since 2.11.0, LoginExperienceV2
    # since 3.0.0) and accepts a tenant domain since 2.10.2; Az.Compute has -PublicNetworkAccess since 4.21.0.
    # Every cmdlet, parameter and property used is checked by tests\AzContract.Tests.ps1, also on these versions.
    RequiredModules      = @(
        @{ ModuleName = 'Az.Accounts'; ModuleVersion = '3.0.0' }
        @{ ModuleName = 'Az.Compute'; ModuleVersion = '8.0.0' }
        @{ ModuleName = 'Az.ResourceGraph'; ModuleVersion = '1.0.0' }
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
            ReleaseNotes = 'Fixes the window and the console waiting forever when the sign-in page is closed, and the results lost when the report cannot be written. Full history: https://github.com/abdoulayendao007/azure-vm-snapshot/blob/main/CHANGELOG.md'
        }
    }
}
