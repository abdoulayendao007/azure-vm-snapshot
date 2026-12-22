function Set-SnapshotLanguage {
    <#
    .SYNOPSIS
        Selects the message language and loads its string table.
    .PARAMETER Language
        auto (Windows display language: French if French, English otherwise), fr or en.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Changes only the state of the module or the window in memory, nothing in Azure.')]
    [CmdletBinding()]
    param(
        [string]$Language = 'auto'
    )

    $selected = $Language
    if ($selected -notin @('fr', 'en')) {
        $selected = if ((Get-UICulture).TwoLetterISOLanguageName -eq 'fr') { 'fr' } else { 'en' }
    }

    $resources = Join-Path -Path $script:ModuleRoot -ChildPath 'Resources'
    $script:SnapshotLanguage = $selected
    $script:SnapshotStrings = Import-PowerShellDataFile -LiteralPath (Join-Path -Path $resources -ChildPath "strings.$selected.psd1")
    $script:SnapshotFallbackStrings = Import-PowerShellDataFile -LiteralPath (Join-Path -Path $resources -ChildPath 'strings.en.psd1')
}

function Get-SnapshotMessage {
    <#
    .SYNOPSIS
        Returns a localized message formatted with -f.
        Falls back to English, then to the key itself, when a message is missing.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$Key,

        [Parameter(Position = 1, ValueFromRemainingArguments = $true)]
        [object[]]$Arguments = @()
    )

    if (-not $script:SnapshotStrings) { Set-SnapshotLanguage }

    $text = $script:SnapshotStrings[$Key]
    if (-not $text) { $text = $script:SnapshotFallbackStrings[$Key] }
    if (-not $text) { return $Key }

    # Always formatted, so that doubled braces become literal braces
    return [string]($text -f $Arguments)
}
