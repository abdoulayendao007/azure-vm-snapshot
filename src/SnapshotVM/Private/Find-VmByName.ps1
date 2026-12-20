function Find-VmByName {
    <#
    .SYNOPSIS
        Finds the VMs whose name matches a text, in every subscription of the session, with Azure Resource Graph.
    .DESCRIPTION
        One query per batch of 1000 subscriptions (the Resource Graph limit), following SkipToken.
        Resource Graph applies RBAC: only the VMs the account can read are returned.
        The text is limited to letters, digits, '.', '_' and '-', which also keeps the query safe.
    .PARAMETER SubscriptionId
        Limits the search to these subscriptions of the session.
    .PARAMETER Mode
        Contains (like the portal filter), StartsWith or EndsWith. Case is ignored.
    .OUTPUTS
        VM records sorted by name: Name, Id, ResourceGroup, SubscriptionId, SubscriptionName,
        Location, Tags ([hashtable]), VmSize, OsType, PowerState.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][string]$Pattern,
        [Parameter(Mandatory = $true)][pscustomobject]$Session,
        [ValidateSet('Contains', 'StartsWith', 'EndsWith')][string]$Mode = 'Contains',
        [string[]]$SubscriptionId
    )

    if (-not (Test-VmSearchText -Text $Pattern)) { throw (Get-SnapshotMessage 'SearchInvalid' $Pattern) }

    $operator = @{ Contains = 'contains'; StartsWith = 'startswith'; EndsWith = 'endswith' }[$Mode]
    $query = @"
Resources
| where type =~ 'microsoft.compute/virtualmachines'
| where name $operator '$Pattern'
| project name, id, resourceGroup, subscriptionId, location, tags,
    vmSize = tostring(properties.hardwareProfile.vmSize),
    osType = tostring(properties.storageProfile.osDisk.osType),
    diskCount = 1 + coalesce(array_length(properties.storageProfile.dataDisks), 0),
    powerState = tostring(properties.extended.instanceView.powerState.code)
| order by name asc
"@

    # -SubscriptionId narrows the search to some subscriptions of the session, never beyond it
    $subscriptionIds = @($Session.Subscriptions.Keys | Where-Object { -not $SubscriptionId -or $SubscriptionId -contains $_ })
    if ($subscriptionIds.Count -eq 0) { return @() }
    $rows = New-Object -TypeName System.Collections.Generic.List[object]
    for ($start = 0; $start -lt $subscriptionIds.Count; $start += 1000) {
        $end = [Math]::Min($start + 999, $subscriptionIds.Count - 1)
        $batch = [string[]]$subscriptionIds[$start..$end]
        $skipToken = $null
        do {
            $parameters = @{ Query = $query; Subscription = $batch; First = 1000 }
            if ($skipToken) { $parameters.SkipToken = $skipToken }
            $response = Search-AzGraph @parameters -ErrorAction Stop

            # Recent Az.ResourceGraph versions return an object with Data and SkipToken, older ones the rows
            if ($null -ne $response -and $response.PSObject.Properties.Name -contains 'Data') {
                foreach ($row in @($response.Data)) { $rows.Add($row) }
                $skipToken = $response.SkipToken
            }
            else {
                foreach ($row in @($response)) { if ($null -ne $row) { $rows.Add($row) } }
                $skipToken = $null
            }
        } while ($skipToken)
    }

    $records = foreach ($row in $rows) {
        [pscustomobject]@{
            Name             = [string]$row.name
            Id               = [string]$row.id
            ResourceGroup    = [string]$row.resourceGroup
            SubscriptionId   = [string]$row.subscriptionId
            SubscriptionName = [string]$Session.Subscriptions[[string]$row.subscriptionId]
            Location         = [string]$row.location
            Tags             = ConvertTo-TagTable -Tags $row.tags
            VmSize           = [string]$row.vmSize
            OsType           = [string]$row.osType
            DiskCount        = [int]$row.diskCount
            PowerState       = ([string]$row.powerState) -replace '^PowerState/', ''
        }
    }
    return @($records | Sort-Object -Property Name)
}

function ConvertTo-TagTable {
    # Resource Graph returns tags as an object with one property per tag
    param($Tags)

    $table = @{}
    if ($null -eq $Tags) { return $table }
    if ($Tags -is [System.Collections.IDictionary]) {
        foreach ($key in $Tags.Keys) { $table[[string]$key] = [string]$Tags[$key] }
    }
    else {
        foreach ($property in $Tags.PSObject.Properties) { $table[[string]$property.Name] = [string]$property.Value }
    }
    return $table
}

function Test-VmSearchText {
    # The rule of a search text: at least 2 characters, letters, digits, dot, underscore and hyphen only.
    # Two characters at least keep a single letter from listing hundreds of VMs in a large environment.
    param([string]$Text)
    return [bool]($Text -match '^[A-Za-z0-9._-]{2,}$')
}
