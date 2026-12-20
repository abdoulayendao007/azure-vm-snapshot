function Export-SnapshotReport {
    <#
    .SYNOPSIS
        Writes the results of a run to a CSV file and returns its path.
    .DESCRIPTION
        Folder: -Path, else Config.Report.Path, else Documents\SnapshotVM\Reports, else the temp folder
        (Documents can be missing, for example under a service account).
        Delimiter: Config.Report.Delimiter, or with 'auto' the list separator of the culture, so that
        Excel opens the file in columns (';' in French, ',' in English).
        The file is UTF-8 with a BOM under Windows PowerShell and PowerShell 7: without the BOM,
        Excel shows the accents wrongly.
    .OUTPUTS
        [string] The full path of the CSV file.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Results,
        [Parameter(Mandatory = $true)][string]$VmName,
        [Parameter(Mandatory = $true)][hashtable]$Config,
        [Parameter(Mandatory = $true)][datetime]$Date,
        [string]$Path,
        [cultureinfo]$Culture = (Get-Culture)
    )

    $folder = $Path
    if (-not $folder) { $folder = [string]$Config.Report.Path }
    if (-not $folder) {
        $documents = Get-DocumentsFolder
        $folder = if ($documents) { Join-Path -Path $documents -ChildPath 'SnapshotVM\Reports' } else { Join-Path -Path ([IO.Path]::GetTempPath()) -ChildPath 'SnapshotVM\Reports' }
    }
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { $null = New-Item -ItemType Directory -Path $folder -Force -ErrorAction Stop }

    $delimiter = [string]$Config.Report.Delimiter
    if ($delimiter -eq 'auto') {
        $separator = [string]$Culture.TextInfo.ListSeparator
        $delimiter = if ($separator) { $separator.Substring(0, 1) } else { ',' }
    }

    $fileName = 'snapshots_{0}_{1}.csv' -f $VmName, $Date.ToString('yyyy-MM-dd_HHmmss', [cultureinfo]::InvariantCulture)
    $file = Join-Path -Path $folder -ChildPath $fileName
    # PowerShell 7 writes no type line by default and warns that -NoTypeInformation is obsolete
    $csvParameters = @{ LiteralPath = $file; Delimiter = $delimiter; ErrorAction = 'Stop' }
    if ($PSVersionTable.PSVersion.Major -ge 6) { $csvParameters.Encoding = 'utf8BOM' }
    else { $csvParameters.Encoding = 'UTF8'; $csvParameters.NoTypeInformation = $true }

    $Results |
        Select-Object -Property Timestamp, VmName, Subscription, ResourceGroup, Role, Lun, DiskName, SnapshotName, Status, Message, SnapshotId |
        Export-Csv @csvParameters

    return $file
}
