@echo off
rem Opens the SnapshotVM window (Show-SnapshotVM) without a console window.
rem Uses the SnapshotVM module of the folder above this file (installed or cloned),
rem otherwise the installed SnapshotVM module (for example for a copy of this file on the desktop).
rem Arguments are passed to Show-SnapshotVM, for example: Start-SnapshotVM.cmd -TenantId contoso.example.com
rem A file downloaded from the Internet may need Unblock-File first (see the README).
setlocal
rem The folder goes through a variable, so that an apostrophe in the path cannot break the command
set "SNAPSHOTVM_LAUNCHER_DIR=%~dp0"
start "" powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -Command "try { $manifest = [IO.Path]::GetFullPath((Join-Path $env:SNAPSHOTVM_LAUNCHER_DIR '..\SnapshotVM.psd1')); if (Test-Path -LiteralPath $manifest -PathType Leaf) { Import-Module $manifest -ErrorAction Stop } else { Import-Module SnapshotVM -ErrorAction Stop }; Show-SnapshotVM %* } catch { Add-Type -AssemblyName PresentationFramework; [void][Windows.MessageBox]::Show($_.Exception.Message, 'SnapshotVM', 'OK', 'Error') }"
endlocal
