function Get-VmEnvironment {
    <#
    .SYNOPSIS
        Deduces the environment of a VM from its name with Environment.Pattern and Environment.Map.
    .OUTPUTS
        $null when detection is disabled; the mapped label when the first capture group
        is found in Map; Environment.Default otherwise.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][string]$VmName,
        [Parameter(Mandatory = $true)][hashtable]$Config
    )

    $environment = $Config.Environment
    if (-not $environment.Enabled) { return $null }

    $match = [regex]::Match($VmName, $environment.Pattern)
    if ($match.Success -and $match.Groups[1].Success) {
        $code = $match.Groups[1].Value
        # Map comes from a .psd1 file: its keys ignore case
        if ($environment.Map.ContainsKey($code)) { return [string]$environment.Map[$code] }
    }
    return [string]$environment.Default
}
