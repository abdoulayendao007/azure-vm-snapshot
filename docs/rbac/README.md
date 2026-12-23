# Permissions

## 1. No special role is needed

SnapshotVM signs in as you and uses your own Azure permissions, nothing more. **If you can create a
snapshot of the disks of a VM in the Azure portal, SnapshotVM works.** It only finds the VMs you can
read, and only creates snapshots where you are allowed to.

## 2. Built-in roles

| Role assigned on the subscription or resource group of the VM | Works? | Why |
|---|---|---|
| Owner | Yes | Every action |
| Contributor | Yes | Every action except access management |
| Reader + Disk Snapshot Contributor | Yes | Reader reads the VMs, disks and subscriptions; Disk Snapshot Contributor creates the snapshots |
| Virtual Machine Contributor + Disk Snapshot Contributor | Yes | Virtual Machine Contributor reads the VMs and disks; Disk Snapshot Contributor creates the snapshots |
| Virtual Machine Contributor alone | **No** | No `Microsoft.Compute/snapshots/*` action: the creation fails with `403 AuthorizationFailed` on `Microsoft.Compute/snapshots/write` |

Disk Snapshot Contributor alone is not enough either: it cannot read a VM or a disk, so SnapshotVM
cannot find the disks to snapshot.

The snapshots are created in the resource group of the VM, or in `Snapshot.TargetResourceGroup` when
it is set: the role that creates them must cover that resource group.

## 3. Privileged Identity Management (PIM)

With PIM, activate the role on the subscription or the resource group of the VM before you start.
An activation on one subscription does not cover the others. When the role comes from a group that
PIM activates, sign in again so that the new membership is seen (`Invoke-SnapshotVM -Reconnect`,
or **Change account** in the window).

## 4. Optional: the minimal custom role SnapshotVM Operator

For organizations that want the strict minimum, [SnapshotVM-Operator.json](SnapshotVM-Operator.json)
is a custom role that can only find VMs, read their disks and create snapshots. It cannot delete a
snapshot, change a disk or touch a VM.

> **Not yet validated with a real account.** The actions below come from the Microsoft documentation,
> which describes what each action allows but not which actions each cmdlet calls. Test the role with
> an account that has nothing else before you rely on it.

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

Not included, because SnapshotVM does not need them: `Microsoft.Resources/subscriptions/resourceGroups/read`
(only to browse resource groups in the portal: add it if the operators check their snapshots there),
the `beginGetAccess` actions (they give a SAS URI to download a disk or a snapshot), and any `delete`
action (cleaning up old snapshots is another tool).

Sources (Microsoft Learn):
[Compute permissions](https://learn.microsoft.com/en-us/azure/role-based-access-control/permissions/compute),
[Management and governance permissions](https://learn.microsoft.com/en-us/azure/role-based-access-control/permissions/management-and-governance),
[Compute built-in roles](https://learn.microsoft.com/en-us/azure/role-based-access-control/built-in-roles/compute),
[Azure Resource Graph overview](https://learn.microsoft.com/en-us/azure/governance/resource-graph/overview),
[Azure custom roles](https://learn.microsoft.com/en-us/azure/role-based-access-control/custom-roles).

### Create and assign the role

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
3. Assign it on the subscription or the resource group of the VMs:

   ```powershell
   New-AzRoleAssignment -SignInName user@example.com -RoleDefinitionName 'SnapshotVM Operator' -Scope '/subscriptions/<subscription-id>'
   ```

Creating and assigning a role need `Microsoft.Authorization/roleDefinitions/write` and
`Microsoft.Authorization/roleAssignments/write` (for example Owner or User Access Administrator).
