# Changelog

All notable changes to SnapshotVM are listed here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and the version numbers follow [Semantic Versioning](https://semver.org/).

## [1.0.1] - 2026-12-25

### Fixed

- Closing the sign-in page of the browser without signing in no longer freezes the window
  or blocks the console: the sign-in runs in the background and stops after 2 minutes
  without an answer. The window has a button to cancel it, the console stops with Ctrl+C.
- A sign-in that is cancelled, refused or left without an answer keeps the previous
  account, its subscriptions and the selected VM, and says why.
- A report that cannot be written (folder not allowed, disk full) no longer hides the
  results: a warning says why, and the results are still shown and returned.
- A disk refused at the `-Confirm` prompt is listed as `Skipped` in the results and in
  the report, instead of disappearing.
- Closing the window during a creation now warns that the results and the report are lost.

## [1.0.0] - 2026-12-23

First public release.

### Added

- `Invoke-SnapshotVM`: console command, interactive or driven by parameters
  (`-VmName`, `-SubscriptionId`, `-Tag`, `-ExcludeTag`, `-ConfigPath`, `-TenantId`,
  `-Reconnect`, `-UseDeviceCode`), with `-WhatIf` and `-Confirm`.
- `Show-SnapshotVM`: WPF window for Windows, with the `Start-SnapshotVM.cmd` launcher
  in the `Examples` folder of the module.
- Snapshot of every managed disk of a VM (OS and data) in one step; ephemeral OS disks
  and unmanaged disks are skipped with a message.
- VM search in every visible subscription with Azure Resource Graph: name contains,
  starts with or ends with the text, case ignored.
- Consistent names (`Snapshot-{DiskName}-{Date}` by default), with the time added when
  the name already exists that day, and the 80-character limit of Azure kept.
- Tags: VM tags copied by default and removable before creation, permanent exclusions,
  and rules to copy, ask, compute (account, dates, environment, region...) or fix a value.
- Secure by default: network access of the snapshots disabled (`DenyAll`, public access
  disabled), expiry date tag set (30 days).
- Full snapshots by default, incremental on request; Ultra and Premium SSD v2 disks
  always use incremental snapshots.
- Optional environment detection from the VM name, with colors.
- Confirmation before creation, with the final names; CSV report of every run.
- Configuration in a `.psd1` file, found automatically (`-ConfigPath`,
  `SNAPSHOTVM_CONFIG`, `Documents\SnapshotVM\settings.psd1`), with English and French
  examples in the `Examples` folder of the module.
- Browser sign-in, tenant selection and checks of `-TenantId`; device code sign-in
  only on request.
- English and French messages, following the Windows display language by default.

[1.0.0]: https://github.com/abdoulayendao007/azure-vm-snapshot/releases/tag/v1.0.0
