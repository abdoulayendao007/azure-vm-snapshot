function Resolve-SnapshotConfigPath {
    <#
    .SYNOPSIS
        Finds the configuration file to use, or returns $null to keep the defaults.
    .DESCRIPTION
        The first match wins:
        1. -ConfigPath, when given;
        2. the SNAPSHOTVM_CONFIG environment variable, for example a file shared by a team.
           A missing file is an error rather than a silent fallback, so that snapshots
           never get the wrong tags without anyone noticing;
        3. <Documents>\SnapshotVM\settings.psd1, the personal configuration;
        4. nothing: the module defaults apply.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [string]$ConfigPath
    )

    if ($ConfigPath) { return $ConfigPath }

    $fromVariable = $env:SNAPSHOTVM_CONFIG
    if (-not [string]::IsNullOrWhiteSpace($fromVariable)) {
        if (-not (Test-Path -LiteralPath $fromVariable -PathType Leaf)) {
            throw (Get-SnapshotMessage 'ConfigEnvNotFound' $fromVariable)
        }
        return $fromVariable
    }

    $documents = Get-DocumentsFolder
    if ($documents) {
        $personal = Join-Path -Path $documents -ChildPath 'SnapshotVM\settings.psd1'
        if (Test-Path -LiteralPath $personal -PathType Leaf) { return $personal }
    }

    return $null
}
