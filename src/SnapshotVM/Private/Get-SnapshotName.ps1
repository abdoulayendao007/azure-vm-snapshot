function Get-SnapshotName {
    <#
    .SYNOPSIS
        Builds a free snapshot name from Snapshot.NameFormat, within the Azure limit of 80 characters.
    .DESCRIPTION
        Replaces {Date} and {VmName}, then shortens the disk part only, so that the name and
        its suffix fit in 80 characters; separators left at the end of a shortened disk part
        are removed. Candidates, in order: no suffix, -<DuplicateTimeFormat>, -HHmmss.
        The first candidate that -Exists reports as free is returned.
        Dates use the invariant culture: a culture with another calendar never changes the name.
    .PARAMETER Exists
        Script block that receives a name and returns $true when it is already taken.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][string]$DiskName,
        [Parameter(Mandatory = $true)][string]$VmName,
        [Parameter(Mandatory = $true)][hashtable]$Config,
        [Parameter(Mandatory = $true)][datetime]$Date,
        [scriptblock]$Exists = { $false }
    )

    $maxLength = 80
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $snapshot = $Config.Snapshot

    $template = $snapshot.NameFormat.Replace('{Date}', $Date.ToString($snapshot.DateFormat, $culture)).Replace('{VmName}', $VmName)
    $suffixes = @('', ('-' + $Date.ToString($snapshot.DuplicateTimeFormat, $culture)), ('-' + $Date.ToString('HHmmss', $culture)))

    $tried = New-Object -TypeName 'System.Collections.Generic.List[string]'
    foreach ($suffix in $suffixes) {
        $room = $maxLength - $template.Replace('{DiskName}', '').Length - $suffix.Length
        $diskPart = $DiskName
        if ($diskPart.Length -gt $room) {
            $diskPart = if ($room -gt 0) { $diskPart.Substring(0, $room).TrimEnd('-', '_', '.') } else { '' }
        }
        if ($diskPart.Length -eq 0) { throw (Get-SnapshotMessage 'NameNoRoom' $snapshot.NameFormat $VmName) }

        $name = [string]($template.Replace('{DiskName}', $diskPart) + $suffix)
        if ($tried.Contains($name)) { continue }
        $tried.Add($name)
        if (-not (& $Exists $name)) { return $name }
    }

    throw (Get-SnapshotMessage 'NameAllTaken' ($tried -join ', '))
}
