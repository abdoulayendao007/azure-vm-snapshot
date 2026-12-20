function Select-SnapshotVm {
    <#
    .SYNOPSIS
        Picks the VM whose name is exactly -Name (case ignored) among the search results.
    .DESCRIPTION
        The full name acts as a confirmation. When the same name exists in several subscriptions
        or resource groups, -SubscriptionId and -ResourceGroupName narrow the choice; otherwise
        the error lists the candidates.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Candidates,
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$SubscriptionId,
        [string]$ResourceGroupName
    )

    $matching = @($Candidates | Where-Object { $_.Name -ieq $Name })
    if ($SubscriptionId) { $matching = @($matching | Where-Object { $_.SubscriptionId -ieq $SubscriptionId }) }
    if ($ResourceGroupName) { $matching = @($matching | Where-Object { $_.ResourceGroup -ieq $ResourceGroupName }) }

    if ($matching.Count -eq 0) { throw (Get-SnapshotMessage 'VmNotFound' $Name) }
    if ($matching.Count -gt 1) {
        $list = ($matching | ForEach-Object { '{0} / {1} ({2})' -f $_.SubscriptionName, $_.ResourceGroup, $_.SubscriptionId }) -join '; '
        throw (Get-SnapshotMessage 'VmAmbiguous' $Name $list)
    }
    return $matching[0]
}

function Test-SnapshotExists {
    # $true when a snapshot of this name already exists in the resource group. Only a "not found" answer
    # means the name is free: any other error (no read permission, throttling, network) is raised, so the
    # disk is reported Failed with the real cause instead of guessing a name.
    param([string]$ResourceGroupName, [string]$Name)

    try { return [bool](Get-AzSnapshot -ResourceGroupName $ResourceGroupName -SnapshotName $Name -ErrorAction Stop) }
    catch {
        if (Test-NotFoundError -ErrorRecord $_) { return $false }
        throw
    }
}

function Test-NotFoundError {
    # Az errors differ between module versions: an HTTP status 404 or a "not found" code or message
    param([System.Management.Automation.ErrorRecord]$ErrorRecord)

    $exception = $ErrorRecord.Exception
    while ($null -ne $exception) {
        foreach ($status in @($exception.Status, $exception.Response.StatusCode, $exception.StatusCode)) {
            if ($null -ne $status -and [string]$status -in @('404', 'NotFound')) { return $true }
        }
        if ([string]$exception.ErrorCode -match 'NotFound' -or [string]$exception.Body.Code -match 'NotFound') { return $true }
        if ($exception.Message -match 'ResourceNotFound|NotFound|was not found|could not be found') { return $true }
        $exception = $exception.InnerException
    }
    return $false
}
