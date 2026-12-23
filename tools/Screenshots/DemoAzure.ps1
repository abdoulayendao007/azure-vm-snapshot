# Fake Azure for the screenshots: invented data only, and nothing reaches Azure.
# Dot-source with the language. Loads the module of the repository, then replaces every Az cmdlet it uses.
# The strict stubs of the tests come first: an Az cmdlet forgotten here fails instead of reaching Azure.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Shared with the module and the fake Az cmdlets, in a process started for one capture.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '', Justification = 'Fake cmdlets that accept -WhatIf like the real ones and change nothing.')]
param([ValidateSet('en', 'fr')][string]$Language = 'en')

$repository = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
. (Join-Path -Path $repository -ChildPath 'tests\_Helpers\TestHelpers.ps1')
. (Join-Path -Path $repository -ChildPath 'tests\_Helpers\AzStubs.ps1')
Import-Module -Name (Join-Path -Path $repository -ChildPath 'src\SnapshotVM\SnapshotVM.psm1') -Force

$global:DemoLanguage = $Language
$global:DemoSubscription = '00000000-0000-0000-0000-000000000000'
$global:DemoSnapshots = @()
$global:DemoFolder = Join-Path -Path ([IO.Path]::GetTempPath()) -ChildPath ('SnapshotVM-demo-{0}' -f $PID)
$null = New-Item -ItemType Directory -Path $global:DemoFolder -Force
$env:SNAPSHOTVM_CONFIG = $null

function global:Get-DemoId([string]$Group, [string]$Type, [string]$Name) {
    '/subscriptions/{0}/resourceGroups/{1}/providers/Microsoft.Compute/{2}/{3}' -f $global:DemoSubscription, $Group, $Type, $Name
}
function global:Get-DemoVm([string]$Name, [string]$Group, [string]$Environment, [string]$Size, [int]$DataDisks, [string]$State) {
    [pscustomobject]@{
        name = $Name; resourceGroup = $Group; subscriptionId = $global:DemoSubscription; location = 'eastus'
        id = Get-DemoId $Group 'virtualMachines' $Name; vmSize = $Size; osType = 'Linux'; diskCount = 1 + $DataDisks; powerState = "PowerState/$State"
        tags = [pscustomobject]@{ Application = 'Demo shop'; Environment = $Environment; Owner = 'Team Demo' }
    }
}
$global:DemoVms = @(
    Get-DemoVm 'vm-app-acc-01' 'rg-demo-acc' 'Acceptance' 'Standard_D2s_v5' 1 'running'
    Get-DemoVm 'vm-app-dev-01' 'rg-demo-dev' 'Development' 'Standard_B2s' 0 'deallocated'
    Get-DemoVm 'vm-app-dev-02' 'rg-demo-dev' 'Development' 'Standard_B2s' 1 'running'
    Get-DemoVm 'vm-app-prod-01' 'rg-demo-prod' 'Production' 'Standard_D4s_v5' 2 'running'
)

function global:Get-UICulture { [cultureinfo]$(if ($global:DemoLanguage -eq 'fr') { 'fr-FR' } else { 'en-US' }) }
function global:Get-AzContext { [CmdletBinding()] param() [pscustomobject]@{ Name = 'demo'; Account = [pscustomobject]@{ Id = 'admin@example.com' }; Tenant = [pscustomobject]@{ Id = $global:DemoSubscription } } }
function global:Get-AzSubscription { [CmdletBinding()] param([string]$TenantId) $null = $TenantId; [pscustomobject]@{ Id = $global:DemoSubscription; Name = 'sub-demo'; State = 'Enabled' } }
function global:Get-AzTenant { [CmdletBinding()] param([string]$TenantId) $null = $TenantId; [pscustomobject]@{ Id = $global:DemoSubscription; Name = 'Demo'; DefaultDomain = '' } }
function global:Set-AzContext { [CmdletBinding(SupportsShouldProcess = $true)] param($Context, [string]$Subscription, [string]$Tenant, [string]$Scope) $null = $Context, $Subscription, $Tenant, $Scope }
function global:Search-AzGraph {
    [CmdletBinding()] param([string]$Query, [string[]]$Subscription, [int]$First, [string]$SkipToken)
    $null = $Subscription, $First, $SkipToken
    $text = [regex]::Match($Query, "contains '([^']*)'").Groups[1].Value
    [pscustomobject]@{ Data = @($global:DemoVms | Where-Object { $_.name -like "*$text*" }); SkipToken = $null }
}
function global:Get-AzVM {
    [CmdletBinding()] param([string]$ResourceGroupName, [string]$Name)
    $count = @($global:DemoVms | Where-Object { $_.name -eq $Name })[0].diskCount - 1
    $data = @(for ($lun = 0; $lun -lt $count; $lun++) { [pscustomobject]@{ Lun = $lun; Name = "$Name-data-$lun"; ManagedDisk = [pscustomobject]@{ Id = Get-DemoId $ResourceGroupName 'disks' "$Name-data-$lun" } } })
    $os = [pscustomobject]@{ Name = "$Name-osdisk"; DiffDiskSettings = $null; ManagedDisk = [pscustomobject]@{ Id = Get-DemoId $ResourceGroupName 'disks' "$Name-osdisk" } }
    [pscustomobject]@{ StorageProfile = [pscustomobject]@{ OsDisk = $os; DataDisks = $data } }
}
function global:Get-AzDisk {
    [CmdletBinding()] param([string]$ResourceGroupName, [string]$DiskName)
    $size = if ($DiskName -like '*-osdisk') { 64 } else { 256 }
    [pscustomobject]@{ Name = $DiskName; Location = 'eastus'; DiskSizeGB = $size; Sku = [pscustomobject]@{ Name = 'Premium_LRS' }; Id = Get-DemoId $ResourceGroupName 'disks' $DiskName }
}
function global:Get-AzSnapshot { [CmdletBinding()] param([string]$ResourceGroupName, [string]$SnapshotName) $null = $ResourceGroupName, $SnapshotName; $global:DemoSnapshots }
function global:New-AzSnapshot {
    [CmdletBinding(SupportsShouldProcess = $true)] param([string]$ResourceGroupName, [string]$SnapshotName, $Snapshot, [switch]$AsJob)
    $null = $Snapshot, $AsJob
    $global:DemoSnapshots += [pscustomobject]@{ Name = $SnapshotName; ResourceGroupName = $ResourceGroupName }
    Start-Job -ArgumentList (Get-DemoId $ResourceGroupName 'snapshots' $SnapshotName) -ScriptBlock { [pscustomobject]@{ Id = $args[0] } }
}

# No personal settings and no personal path: a neutral Documents folder, and the report is written in a temporary folder
& (Get-Module -Name SnapshotVM) {
    $script:DemoReport = ${function:Export-SnapshotReport}
    function script:Get-DocumentsFolder { $global:DemoFolder }
    function script:Export-SnapshotReport {
        param([object[]]$Results, [string]$VmName, [hashtable]$Config, [datetime]$Date)
        $file = & $script:DemoReport -Results $Results -VmName $VmName -Config $Config -Date $Date -Path $global:DemoFolder
        'C:\Users\admin\Documents\SnapshotVM\Reports\{0}' -f (Split-Path -Path $file -Leaf)
    }
}
