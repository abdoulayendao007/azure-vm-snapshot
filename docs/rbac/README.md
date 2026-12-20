# Minimal custom role for SnapshotVM

[SnapshotVM-Operator.json](SnapshotVM-Operator.json) is an Azure custom role with only what
SnapshotVM needs: find VMs, read their disks, and create snapshots. It cannot delete a snapshot,
change a disk or touch a VM.

## Actions

| Action | Why SnapshotVM needs it | Microsoft description |
|---|---|---|
| `Microsoft.Resources/subscriptions/read` | List the subscriptions of the account and switch to the subscription of the VM (`Get-AzSubscription`, `Set-AzContext`) | Gets the list of subscriptions. |
| `Microsoft.ResourceGraph/resources/read` | Search the VMs by name in every subscription (`Search-AzGraph`) | Submits a query on resources within specified subscriptions, management groups or tenant scope |
| `Microsoft.Compute/virtualMachines/read` | See the VMs in Resource Graph, and read the disks of the selected VM (`Get-AzVM`) | Get the properties of a virtual machine |
| `Microsoft.Compute/disks/read` | Read each disk: name, size, type, region (`Get-AzDisk`) | Get the properties of a Disk |
| `Microsoft.Compute/snapshots/read` | List the snapshots of the target resource group, to add the time to a name already used that day (`Get-AzSnapshot`) | Get the properties of a Snapshot |
| `Microsoft.Compute/snapshots/write` | Create the snapshots, with their tags and network settings (`New-AzSnapshot`) | Create a new Snapshot or update an existing one |
| `Microsoft.Compute/locations/operations/read` | Follow the creation, which runs as an asynchronous operation (`-AsJob`) | Gets the status of an asynchronous operation |
| `Microsoft.Compute/locations/diskOperations/read` | Same, for operations on disks and snapshots | Gets the status of an asynchronous Disk operation |

Sources (Microsoft Learn):

- [Azure permissions for Compute](https://learn.microsoft.com/en-us/azure/role-based-access-control/permissions/compute)
- [Azure permissions for Management and governance](https://learn.microsoft.com/en-us/azure/role-based-access-control/permissions/management-and-governance)
  (`Microsoft.ResourceGraph` and `Microsoft.Resources`)
- [Azure Resource Graph overview](https://learn.microsoft.com/en-us/azure/governance/resource-graph/overview):
  a query only returns the resources the account can at least read.
- [Azure custom roles](https://learn.microsoft.com/en-us/azure/role-based-access-control/custom-roles)

Microsoft documents what each action allows, not which actions each cmdlet calls. The table maps
the two by name and description. The two `locations/.../operations/read` actions are read-only and
only follow the progress of a creation: they are included so that `-AsJob` never fails halfway.

Not included, because SnapshotVM does not need them:

- `Microsoft.Resources/subscriptions/resourceGroups/read`: only useful to browse resource groups in
  the portal. Add it if the operators also check their snapshots there.
- `Microsoft.Compute/disks/beginGetAccess/action` and `Microsoft.Compute/snapshots/beginGetAccess/action`:
  they give a SAS URI to download a disk or a snapshot. SnapshotVM never exports anything.
- Any `delete` action: cleaning up old snapshots is another tool.

## Why not a built-in role?

- **Virtual Machine Contributor** has no `Microsoft.Compute/snapshots/*` action: creating a snapshot
  fails with `AuthorizationFailed` on `Microsoft.Compute/snapshots/write`. It also has no
  `Microsoft.Resources/subscriptions/read` and no Resource Graph action, and it can change and
  delete VMs and disks.
- **Disk Snapshot Contributor** is meant for a backup vault ("Provides permission to backup vault
  to manage disk snapshots."). It can delete snapshots and storage accounts and list storage account
  keys, but cannot read a VM or a disk, so SnapshotVM cannot find the disks with it.
- **Contributor** works, but gives far more than needed.

## Create the role

1. Copy `SnapshotVM-Operator.json` and replace `00000000-0000-0000-0000-000000000000` with the ID of
   your subscription. List several subscriptions in `AssignableScopes` if needed, or a management
   group (`/providers/Microsoft.Management/managementGroups/<name>`). A scope cannot be `/` and
   cannot use wildcards.
2. Create it with PowerShell:

   ```powershell
   New-AzRoleDefinition -InputFile .\SnapshotVM-Operator.json
   ```

   or with the Azure CLI:

   ```powershell
   az role definition create --role-definition SnapshotVM-Operator.json
   ```

   To change it later, add the `Id` returned at creation to the file and use `Set-AzRoleDefinition`
   (or `az role definition update`).
3. Assign it to the operators, at the subscription or resource group of the VMs:

   ```powershell
   New-AzRoleAssignment -SignInName user@example.com -RoleDefinitionName 'SnapshotVM Operator' -Scope '/subscriptions/<subscription-id>'
   ```

## Good to know

- Permissions are checked per subscription and resource group: a VM is only found in the
  subscriptions where the role is assigned, and the snapshots can only be created where
  `snapshots/write` is granted (the resource group of the VM, or `Snapshot.TargetResourceGroup`).
- With Privileged Identity Management (PIM), an activation on one subscription does not cover the
  others. A role given through a group activated by PIM needs a new sign-in (`-Reconnect`).
- Creating the role and assigning it need `Microsoft.Authorization/roleDefinitions/write` and
  `Microsoft.Authorization/roleAssignments/write` (for example Owner or User Access Administrator).
