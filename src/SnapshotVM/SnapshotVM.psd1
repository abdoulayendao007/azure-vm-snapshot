@{
    RootModule           = 'SnapshotVM.psm1'
    ModuleVersion        = '0.1.0'
    GUID                 = 'cd8ae62f-96a6-4784-b4d5-ccc3a0f2e13a'
    Author               = 'Abdoulaye Ndao'
    Copyright            = '(c) Abdoulaye Ndao. MIT License.'
    Description          = 'Snapshot every disk (OS and data) of an Azure VM in a few steps, with consistent names, tags and secure network settings.'
    PowerShellVersion    = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    RequiredModules      = @('Az.Accounts', 'Az.Compute', 'Az.ResourceGraph')
    FunctionsToExport    = @('Invoke-SnapshotVM', 'Show-SnapshotVM')
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        PSData = @{
            Tags       = @('Azure', 'Snapshot', 'VM', 'Disk', 'Compute')
            ProjectUri = 'https://github.com/abdoulayendao007/azure-vm-snapshot'
            LicenseUri = 'https://github.com/abdoulayendao007/azure-vm-snapshot/blob/main/LICENSE'
        }
    }
}
