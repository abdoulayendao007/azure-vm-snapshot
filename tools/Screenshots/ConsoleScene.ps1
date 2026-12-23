# Runs in the console that ConsoleCapture.ps1 captures: the real Invoke-SnapshotVM -WhatIf, on the fake Azure.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Shared with the module and the fake Az cmdlets, in a process started for one capture.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Draws the command line in the captured console.')]
param([string]$Language, [string]$ReadyFile)

$ErrorActionPreference = 'Stop'
try {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'DemoAzure.ps1') -Language $Language
    $Host.UI.RawUI.WindowTitle = 'Windows PowerShell'
    $raw = $Host.UI.RawUI
    $raw.WindowSize = New-Object -TypeName Management.Automation.Host.Size -ArgumentList 60, 10
    $raw.BufferSize = New-Object -TypeName Management.Automation.Host.Size -ArgumentList 160, 60
    $raw.WindowSize = New-Object -TypeName Management.Automation.Host.Size -ArgumentList ([Math]::Min(160, $raw.MaxPhysicalWindowSize.Width)), ([Math]::Min(36, $raw.MaxPhysicalWindowSize.Height))
    Clear-Host
    [Console]::CursorVisible = $false
    Write-Host 'PS C:\> ' -NoNewline
    Write-Host 'Invoke-SnapshotVM' -ForegroundColor Yellow -NoNewline
    Write-Host ' -VmName' -ForegroundColor DarkGray -NoNewline
    Write-Host ' vm-app-prod-01' -NoNewline
    Write-Host ' -WhatIf' -ForegroundColor DarkGray
    Invoke-SnapshotVM -VmName vm-app-prod-01 -WhatIf
    # The window ends just below the text
    $raw.WindowPosition = New-Object -TypeName Management.Automation.Host.Coordinates -ArgumentList 0, 0
    $raw.WindowSize = New-Object -TypeName Management.Automation.Host.Size -ArgumentList $raw.WindowSize.Width, ([Math]::Min($raw.CursorPosition.Y + 1, $raw.MaxPhysicalWindowSize.Height))
    Set-Content -LiteralPath $ReadyFile -Value 'ready'
}
catch { Set-Content -LiteralPath $ReadyFile -Value ('error: {0}' -f $_.Exception.Message) }
finally { if ($global:DemoFolder) { Remove-Item -LiteralPath $global:DemoFolder -Recurse -Force -ErrorAction SilentlyContinue } }
# ConsoleCapture.ps1 deletes the file once the image is taken
for ($i = 0; $i -lt 100 -and (Test-Path -LiteralPath $ReadyFile); $i++) { Start-Sleep -Milliseconds 200 }
