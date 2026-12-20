# SnapshotVM module loader: dot-sources Private then Public functions,
# and exports only the public ones.

$script:ModuleRoot = $PSScriptRoot

foreach ($folder in 'Private', 'Private/Gui', 'Public') {
    $path = Join-Path -Path $PSScriptRoot -ChildPath $folder
    if (Test-Path -LiteralPath $path) {
        foreach ($file in (Get-ChildItem -LiteralPath $path -Filter '*.ps1' -File | Sort-Object -Property Name)) {
            . $file.FullName
        }
    }
}

$publicPath = Join-Path -Path $PSScriptRoot -ChildPath 'Public'
$publicFunctions = @()
if (Test-Path -LiteralPath $publicPath) {
    $publicFunctions = @(Get-ChildItem -LiteralPath $publicPath -Filter '*.ps1' -File | ForEach-Object { $_.BaseName })
}
Export-ModuleMember -Function $publicFunctions
