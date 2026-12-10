function Get-DocumentsFolder {
    <#
    .SYNOPSIS
        Returns the Documents folder of the current user, or $null when the system has none.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $folder = [Environment]::GetFolderPath('MyDocuments')
    if ([string]::IsNullOrWhiteSpace($folder)) { return $null }
    return $folder
}
