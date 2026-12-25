# SnapshotVM

[![CI](https://github.com/abdoulayendao007/azure-vm-snapshot/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/abdoulayendao007/azure-vm-snapshot/actions/workflows/ci.yml)
[![PowerShell Gallery](https://img.shields.io/powershellgallery/v/SnapshotVM)](https://www.powershellgallery.com/packages/SnapshotVM)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**English** | [Francais](README.fr.md)

Snapshot every disk (OS and data) of an Azure VM in a few steps, from a window or the console.
Made for the manual snapshot you take before a change: patch, upgrade, migration.

![The SnapshotVM window with a VM selected, its disks, its tags and a required tag in red](docs/images/window-selected.en.png)

*Screenshots use demo data.*

SnapshotVM is a rewrite of a script used in production, made to work in any Azure environment.
This version was tested on real Azure VMs in a personal lab.

## Contents

- [Why](#why)
- [What it is not](#what-it-is-not)
- [Requirements](#requirements)
- [Installation](#installation)
- [Usage](#usage)
- [Configuration](#configuration)
- [Permissions](#permissions)
- [Security](#security)
- [Restore a snapshot](#restore-a-snapshot)
- [Limitations](#limitations)
- [Alternatives](#alternatives)
- [FAQ](#faq)
- [Development](#development)

## Why

In the portal, each disk has its own form, and the name, network settings and tags are typed again every time.

| | Azure portal | SnapshotVM |
|---|---|---|
| Effort | about 75 clicks and 40 entries | 4 entries |
| Time | several minutes, longer with each disk | about a minute |
| Names and tags | typed by hand | computed, always the same format |
| Network access of the snapshot | to be disabled each time | disabled by default |
| Record of what was done | none | CSV report |

What it does:

- finds the VM by a part of its name, in every subscription you can see;
- names each snapshot `Snapshot-<disk>-<date>`, and adds the time if the name already exists that day;
- copies the tags of the VM, which you can remove first, and adds who created the snapshot, when, and its expiry date;
- shows everything that will be created, then asks for confirmation (No by default);
- supports `-WhatIf`, and speaks English and French.

## What it is not

**SnapshotVM is not a backup solution.** For scheduled backups, see [Alternatives](#alternatives).

- The VM is never stopped. The snapshots of a running VM are crash-consistent: the disk is captured as after a power cut.
- Each disk is captured separately, so the disks are not consistent with each other. If your application spreads its
  data over several disks, deallocate the VM first or use VM restore points.
- Nothing is deleted automatically. The `ExpiresOn` tag is only a label, and a snapshot is billed until you delete it.

## Requirements

- Windows PowerShell 5.1 or PowerShell 7. The window needs Windows.
- An Azure account that can create snapshots (see [Permissions](#permissions)).
- Three Az modules, installed automatically from the PowerShell Gallery:

| Module | Minimum version (tested by the CI on 5.1 and 7) | Version used in the lab |
|---|---|---|
| Az.Accounts | 3.0.0 | 5.5 |
| Az.Compute | 8.0.0 | 11.10 |
| Az.ResourceGraph | 1.0.0 | 1.3 |

The CI runs the tests on a simulated Azure, and checks the cmdlets and parameters used against the real modules.

## Installation

From the PowerShell Gallery:

```powershell
Install-Module SnapshotVM -Scope CurrentUser
```

From the source:

```powershell
Install-Module Az.Accounts, Az.Compute, Az.ResourceGraph -Scope CurrentUser
git clone https://github.com/abdoulayendao007/azure-vm-snapshot.git
Import-Module .\azure-vm-snapshot\src\SnapshotVM\SnapshotVM.psd1
```

If you download the .zip instead, unblock it **before** you extract it:

```powershell
Unblock-File .\azure-vm-snapshot-main.zip
```

## Usage

### The window

```powershell
Show-SnapshotVM
```

1. Sign in through the browser.
2. Type a part of the VM name and select **Search**.
3. Select the VM: its disks, the planned names and the tags appear. Fill in the required tags, shown in red.
4. Select **Create the snapshots of ...**, check the names, then **Yes**.

![The confirmation, with the final names of the three snapshots](docs/images/window-confirm.en.png)

The results and the path of the CSV report are shown at the bottom.

![The results, one line per disk](docs/images/window-results.en.png)

To open the window with a double-click, copy the launcher to your desktop:

```powershell
$module = Get-Module SnapshotVM -ListAvailable | Select-Object -First 1
Copy-Item "$($module.ModuleBase)\Examples\Start-SnapshotVM.cmd" ([Environment]::GetFolderPath('Desktop'))
```

### The console, step by step

```powershell
Invoke-SnapshotVM
```

It asks for the subscriptions (Enter for all), a part of the VM name, the full name of the VM, and the tags to remove
(Enter to keep them all). It then shows the summary and asks for confirmation.

### The console, without questions

With `-VmName`, the command asks nothing: **it creates the snapshots at once**. Start with `-WhatIf`, which creates nothing:

```powershell
Invoke-SnapshotVM -VmName vm-app-prod-01 -WhatIf
```

![The console with -WhatIf: the summary, and nothing created](docs/images/console-whatif.en.png)

```powershell
# Create the snapshots, add a tag and leave out some tags of the VM
Invoke-SnapshotVM -VmName vm-app-prod-01 -Tag @{ Ticket = 'CHG-1234' } -ExcludeTag 'AutoShutdown', 'Schedule*'

# Same VM name in several subscriptions
Invoke-SnapshotVM -VmName vm-app-prod-01 -SubscriptionId '00000000-0000-0000-0000-000000000000'
```

| Parameter | Use |
|---|---|
| `-VmName` | Full name of the VM; without it, the command is interactive |
| `-SubscriptionId`, `-ResourceGroupName` | Choose between VMs with the same name |
| `-Tag` | Tags to set, and answers to the tags that are asked |
| `-ExcludeTag` | VM tags not to copy, wildcards allowed |
| `-WhatIf`, `-Confirm` | Simulate, or confirm disk by disk |
| `-Force` | Interactive mode: no confirmation |
| `-TenantId` | Tenant to work in (ID or domain) |
| `-Reconnect` | Sign in again, for example with another account |
| `-UseDeviceCode` | Sign in with a code (read [Security](#security) first) |
| `-ConfigPath` | Settings file to use |
| `-ReportPath`, `-NoReport` | Folder of the CSV report, or no report |

Full help: `Get-Help Invoke-SnapshotVM -Full`.

### The CSV report

One line per disk, in `Documents\SnapshotVM\Reports`, with the columns `Timestamp`, `VmName`, `Subscription`,
`ResourceGroup`, `Role`, `Lun`, `DiskName`, `SnapshotName`, `Status` (`OK`, `Failed` or `Skipped`), `Message` and `SnapshotId`.
The separator follows Windows, so that Excel opens the file in columns.

## Configuration

SnapshotVM works without any settings. By default: full snapshots on `Standard_LRS`, in the resource group of the VM,
network access disabled, an expiry date in 30 days, and the tags `CreatedBy`, `CreatedOn` and `ExpiresOn` added to those of the VM.

To change that, create a settings file. The first one found is used:

1. the file given with `-ConfigPath`;
2. the file named by the `SNAPSHOTVM_CONFIG` environment variable, for example one shared by a team;
3. `Documents\SnapshotVM\settings.psd1`, loaded automatically;
4. otherwise, the defaults.

Write only what you want to change:

```powershell
@{
    Snapshot = @{ RetentionDays = 14 }
    Tags     = @{ ExcludeVmTags = @('AutoShutdown', 'Schedule*') }
}
```

Every setting is explained in [settings.example.psd1](src/SnapshotVM/Examples/settings.example.psd1), also installed in the
`Examples` folder of the module. It is a full example with a required tag: keep only what you need.

### Require a tag

A tag with `Source = 'Prompt'` is asked, and nothing is created until it has a value:

```powershell
@{
    Tags = @{
        Rules = @(
            @{ Name = 'Ticket'; Source = 'Prompt' }
            @{ Name = 'CreatedBy'; Source = 'Computed'; Value = 'Account' }
            @{ Name = 'CreatedOn'; Source = 'Computed'; Value = 'Today' }
            @{ Name = 'ExpiresOn'; Source = 'Computed'; Value = 'Expiry' }
        )
    }
}
```

> **Watch out:** `Tags.Rules` replaces the default rules as a whole. If you write only the `Ticket` rule, the snapshots
> lose `CreatedBy`, `CreatedOn` and `ExpiresOn`. `Environment.Map` and `Environment.Colors` work the same way.

### Other common settings

| I want to | Setting |
|---|---|
| Use incremental snapshots | `Snapshot = @{ Incremental = $true }` |
| Put the snapshots in one resource group | `Snapshot = @{ TargetResourceGroup = 'rg-snapshots' }` |
| Copy no tag of the VM | `Tags = @{ CopyAllVmTags = $false }` |
| Guess the environment from the VM name | `Environment = @{ Enabled = $true }`, with `Pattern` and `Map` |
| Force the language | `Ui = @{ Language = 'en' }` (`auto`, `en` or `fr`) |
| Force the separator of the CSV | `Report = @{ Delimiter = ';' }` |

## Permissions

**No special role is needed: if you can create a snapshot in the portal, SnapshotVM works.** It uses the permissions of your
account, nothing more.

| Role on the subscription or resource group of the VM | Works? |
|---|---|
| Owner | Yes |
| Contributor | Yes |
| Reader + Disk Snapshot Contributor | Yes |
| Virtual Machine Contributor + Disk Snapshot Contributor | Yes |
| Virtual Machine Contributor alone | **No**: no action on snapshots, error 403 |

With Privileged Identity Management (PIM), first activate the role on the subscription or resource group of the VM.

Optional: for organizations that want the strict minimum, a custom role, SnapshotVM Operator, is provided (not yet validated
with a real account). See [docs/rbac](docs/rbac/README.md).

## Security

- **Closed snapshots.** Network access is `DenyAll` and public access is disabled, unless you change the settings.
- **Prefer the browser sign-in**, the default. SnapshotVM never asks for your password and stores no credentials: the Az
  modules handle the sign-in.
- **Be careful with `-UseDeviceCode`.** Attackers send device codes by email or chat: whoever types the code signs the attacker in.
  Only type a code that **your own console** has just shown, never one you received. Use this option only where the browser
  does not work; many organizations block it.
- **The CSV report contains resource names and IDs.** Treat it as an internal document.

## Restore a snapshot

SnapshotVM does not restore. This procedure, with the [Azure CLI](https://learn.microsoft.com/en-us/cli/azure/install-azure-cli),
was tested in a lab on the OS disk of a Linux VM. Try it on a test VM before you need it.

```powershell
# 1. Stop the VM
az vm deallocate --resource-group rg-demo --name vm-app-dev-01

# 2. Create a disk from the snapshot, and keep its ID
$disk = az disk create --resource-group rg-demo --name vm-app-dev-01-osdisk-restored --source Snapshot-vm-app-dev-01-osdisk-2026-01-31 --sku Premium_LRS --query id --output tsv

# 3. Swap the OS disk, then start the VM
az vm update --resource-group rg-demo --name vm-app-dev-01 --os-disk $disk
az vm start --resource-group rg-demo --name vm-app-dev-01
```

If the VM is in an availability zone, create the disk in the same zone (`--zone`). The old disk is kept, and billed, until you delete it.

Two traps seen in the lab:

- **The new disk has no tags.** Neither those of the snapshot nor those of the original disk are copied: set them again.
- **The last Run Command can run again.** If you used Run Command on the VM after the snapshot, the restored disk has never
  seen that command, so the VM agent runs it again at startup. In the lab, it changed again the file that had just been restored.
  Before you restore, run a harmless command (for example `date`), so that this is the one replayed (advice not tested in the lab).

To check a restore reliably, create another disk from the snapshot, attach it to a different VM and mount it read-only
(`mount -o ro,noload` for ext4). Print the time in your checks, to tell a new result from an old one.

## Limitations

- The window runs on Windows only. The console is meant to run on PowerShell 7 elsewhere, but this has not been tested.
- One VM at a time, and always all of its disks.
- Ephemeral OS disks and unmanaged disks cannot be snapshotted: they are skipped with a message.
- Ultra and Premium SSD v2 disks always use incremental snapshots.
- A VM created a moment ago can be missing from the search: Azure Resource Graph needs some time to list it.

## Alternatives

| Need | Tool |
|---|---|
| A quick manual snapshot before a change | SnapshotVM |
| Scheduled backups, with retention and restore | [Azure Backup](https://learn.microsoft.com/en-us/azure/backup/backup-azure-vms-introduction) |
| All the disks captured at the same point in time | [VM restore points](https://learn.microsoft.com/en-us/azure/virtual-machines/virtual-machines-create-restore-points) |

## FAQ

**The browser shows "localhost refused to connect" after the sign-in.**
If PowerShell shows `Connected as ...`, the sign-in worked: close the page.

**My VM is not found.**
Check the tenant and the subscriptions, then your permissions. If the VM is new, wait a few minutes.

**I get a 403 error, `AuthorizationFailed`.**
Your account cannot create snapshots there. See [Permissions](#permissions).

**How do I change the account or the tenant?**
Use `Invoke-SnapshotVM -Reconnect`, or `-TenantId contoso.example.com`. In the window, select **Change account**.

**Windows shows "Unknown Publisher" when I open the launcher.**
The `.cmd` file is not signed. Read it: it only opens `Show-SnapshotVM`.

**PowerShell says that running scripts is disabled.**
Allow them for your account with `Set-ExecutionPolicy RemoteSigned -Scope CurrentUser`. If your organization sets the policy, ask it.

**The window does not respond.**
Version 1.0.0 freezes when the sign-in page is closed without signing in: update with `Update-Module SnapshotVM`. Otherwise,
a message may be hidden behind it: try Alt+Tab. If it happens again, run `Show-SnapshotVM -Verbose` and
open an issue with the last lines, without your account, names or IDs.

## Development

```powershell
.\tools\Invoke-Tests.ps1       # Pester 5 or later, on a simulated Azure
.\tools\Invoke-Analyzer.ps1    # PSScriptAnalyzer
.\tools\New-Screenshots.ps1    # screenshots with demo data
```

The CI runs them, except the screenshots, on Windows PowerShell 5.1 and PowerShell 7. See also the
[changelog](CHANGELOG.md) and the [release procedure](docs/RELEASING.md).

Released under the [MIT License](LICENSE).
