# Opens a classic console on ConsoleScene.ps1, captures it once the command has finished, then closes it.
param(
    [Parameter(Mandatory = $true)][ValidateSet('en', 'fr')][string]$Language,
    [Parameter(Mandatory = $true)][string]$OutputPath
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -Path (Join-Path -Path $PSScriptRoot -ChildPath 'WindowCapture.cs') -ReferencedAssemblies System.Drawing
$null = [WindowCapture]::SetProcessDPIAware()

$ready = Join-Path -Path ([IO.Path]::GetTempPath()) -ChildPath ('SnapshotVM-ready-{0}.txt' -f $PID)
$scene = Join-Path -Path $PSScriptRoot -ChildPath 'ConsoleScene.ps1'
# conhost.exe: the classic console, whatever the default terminal is
$console = Start-Process -FilePath conhost.exe -PassThru -ArgumentList ('powershell.exe -NoProfile -ExecutionPolicy Bypass -File "{0}" -Language {1} -ReadyFile "{2}"' -f $scene, $Language, $ready)
try {
    for ($i = 0; $i -lt 150 -and -not (Test-Path -LiteralPath $ready); $i++) { Start-Sleep -Milliseconds 200 }
    if (-not (Test-Path -LiteralPath $ready)) { throw 'The console did not finish.' }
    Start-Sleep -Milliseconds 600
    $state = [string](Get-Content -LiteralPath $ready)
    if ($state -ne 'ready') { throw $state }
    # The window of a console belongs to the program it runs, for Windows: found by its class and title
    $window = [WindowCapture]::Find(0, 'ConsoleWindowClass', 'Windows PowerShell')
    if ($window -eq [IntPtr]::Zero) { throw 'Console window not found.' }
    [WindowCapture]::SquareCorners($window)
    Start-Sleep -Milliseconds 300
    [WindowCapture]::Save([WindowCapture]::Capture($window), (Join-Path -Path $OutputPath -ChildPath "console-whatif.$Language.png"))
}
finally {
    Remove-Item -LiteralPath $ready -Force -ErrorAction SilentlyContinue
    if (-not $console.WaitForExit(15000)) { $console.Kill() }
}
