@echo off
rem Opens the SnapshotVM window (Show-SnapshotVM) without a console window.
rem Uses the installed SnapshotVM module, otherwise the module of this repository.
rem Arguments are passed to Show-SnapshotVM, for example: Start-SnapshotVM.cmd -TenantId contoso.example.com
rem A file downloaded from the Internet may need Unblock-File first (see the README).
start "" powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -Command "try { if (Get-Module -ListAvailable -Name SnapshotVM) { Import-Module SnapshotVM -ErrorAction Stop } else { Import-Module (Join-Path '%~dp0' '..\src\SnapshotVM\SnapshotVM.psd1') -ErrorAction Stop }; Show-SnapshotVM %* } catch { Add-Type -AssemblyName PresentationFramework; [void][Windows.MessageBox]::Show($_.Exception.Message, 'SnapshotVM', 'OK', 'Error') }"
