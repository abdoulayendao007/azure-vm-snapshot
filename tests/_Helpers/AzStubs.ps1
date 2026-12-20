# Fake Az cmdlets for the tests. Dot-source in BeforeAll, after TestHelpers.ps1.
# - They are global functions: the module finds them before the real cmdlets.
# - Their parameters keep the names of the real ones (checked by AzStubs.Tests.ps1).
# - A stub that a test did not replace with Mock fails, so that nothing reaches Azure.
# - New-AzSnapshotConfig is as strict as the real cmdlet: -Tag must be a Hashtable
#   of real strings (pitfalls 1 and 2 of the project).

function global:Get-AzContext {
    [CmdletBinding()]
    param()
    throw 'Get-AzContext is not mocked in this test.'
}

function global:Get-AzSubscription {
    [CmdletBinding()]
    param([string]$TenantId, [string]$SubscriptionId)
    throw 'Get-AzSubscription is not mocked in this test.'
}

function global:Get-AzTenant {
    [CmdletBinding()]
    param([string]$TenantId)
    throw 'Get-AzTenant is not mocked in this test.'
}

function global:Connect-AzAccount {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$Tenant, [switch]$UseDeviceAuthentication)
    throw 'Connect-AzAccount is not mocked in this test.'
}

function global:Update-AzConfig {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([bool]$EnableLoginByWam, [string]$LoginExperienceV2, [string]$Scope)
    throw 'Update-AzConfig is not mocked in this test.'
}

function global:Set-AzContext {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param($Context, [string]$Subscription, [string]$Tenant, [string]$Scope)
    throw 'Set-AzContext is not mocked in this test.'
}

function global:Search-AzGraph {
    [CmdletBinding()]
    param([string]$Query, [string[]]$Subscription, [int]$First, [string]$SkipToken)
    throw 'Search-AzGraph is not mocked in this test.'
}

function global:Get-AzVM {
    [CmdletBinding()]
    param([string]$ResourceGroupName, [string]$Name)
    throw 'Get-AzVM is not mocked in this test.'
}

function global:Get-AzDisk {
    [CmdletBinding()]
    param([string]$ResourceGroupName, [string]$DiskName)
    throw 'Get-AzDisk is not mocked in this test.'
}

function global:Get-AzSnapshot {
    [CmdletBinding()]
    param([string]$ResourceGroupName, [string]$SnapshotName)
    throw 'Get-AzSnapshot is not mocked in this test.'
}

function global:New-AzSnapshotConfig {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [string]$SkuName,
        [string]$Location,
        [switch]$Incremental,
        $Tag,
        [string]$CreateOption,
        [string]$SourceUri,
        [string]$NetworkAccessPolicy,
        [string]$PublicNetworkAccess
    )

    if ($PSBoundParameters.ContainsKey('Tag')) {
        Assert-StrictTagTable -Tag $Tag
    }
    $received = @{}
    foreach ($key in $PSBoundParameters.Keys) { $received[$key] = $PSBoundParameters[$key] }
    $received.Incremental = [bool]$Incremental
    return [pscustomobject]$received
}

function global:New-AzSnapshot {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$ResourceGroupName, [string]$SnapshotName, $Snapshot, [switch]$AsJob)

    $script:FakeJobId = 1 + [int]$script:FakeJobId
    return [pscustomobject]@{ Id = $script:FakeJobId; Name = $SnapshotName; State = 'Completed' }
}
