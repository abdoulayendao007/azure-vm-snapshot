# Example SnapshotVM settings, with French tag names and values.
# Same keys as settings.example.psd1: only the tags and labels differ.
#
# Where to put your copy (the first match wins):
#   1. any path, given with -ConfigPath
#   2. the path in the SNAPSHOTVM_CONFIG environment variable (for example a file shared by a team)
#   3. Documents\SnapshotVM\settings.psd1, loaded automatically: no parameter needed
#   4. nothing: the module defaults apply
#
# Keep only the keys you want to change: missing keys keep the module defaults.
# Tags.Rules, Environment.Map and Environment.Colors replace the defaults as a whole:
# if you write Tags.Rules, every tag you want must be in it.
@{
    Search = @{
        Mode = 'Contains'                    # Contains (like the portal filter) | StartsWith | EndsWith
    }

    Snapshot = @{
        Incremental         = $false         # $false = full snapshot. Ultra and Premium SSD v2 disks always use incremental
        SkuName             = 'Standard_LRS' # Standard_LRS | Premium_LRS | Standard_ZRS
        RetentionDays       = 30             # expiry date = today + 30 days (a tag only: nothing is deleted)
        NameFormat          = 'Snapshot-{DiskName}-{Date}'  # tokens: {DiskName} (required), {Date}, {VmName}
        DateFormat          = 'yyyy-MM-dd'
        DuplicateTimeFormat = 'HHmm'         # appended when the name already exists that day
        TargetResourceGroup = $null          # $null = resource group of the VM
        NetworkAccessPolicy = 'DenyAll'      # DenyAll | AllowPrivate | AllowAll
        PublicNetworkAccess = 'Disabled'     # Disabled | Enabled
    }

    Tags = @{
        # Every VM tag is copied first; they can still be removed before creation
        # (by number in the console, -ExcludeTag, or check boxes in the window)
        CopyAllVmTags = $true

        # VM tags never copied to a snapshot (wildcards allowed, case ignored)
        ExcludeVmTags = @('AutoShutdown', 'Schedule*')

        # Source            : Vm (tag read on the VM) | Fixed (fixed value) | Prompt (asked) | Computed
        # IfMissing         : when the tag is missing on the VM (Source = Vm): Prompt | Default | Computed | Skip (default)
        # Computed values   : Today | Expiry | Account (connected Azure account) | Environment | Location | VmName | ResourceGroup | SubscriptionName
        # Format            : formatting of a computed value, {0} = the value
        # Map               : labels of computed values, for example a region label
        # VmTag             : name of the tag on the VM, when it differs from Name
        # Required          : (Prompt) $true by default: creation is blocked until a value is given;
        #                     $false = the tag is simply left out when nothing is typed
        # AskOncePerSession : (Prompt) the value is asked once and offered again for the next VM
        Rules = @(
            # Connected Azure account: nothing to type, no typo
            @{ Name = 'Createur'; Source = 'Computed'; Value = 'Account' }

            # Required tag, asked for each snapshot (shown in red in the window until it is filled)
            @{ Name = 'Motif'; Source = 'Prompt' }

            # Optional tag, asked once per session and left out when nothing is typed
            @{ Name = 'Ticket_de_changement'; Source = 'Prompt'; Required = $false; AskOncePerSession = $true }

            # Computed dates (DateFormat)
            @{ Name = 'Date_de_creation'; Source = 'Computed'; Value = 'Today' }
            @{ Name = 'Date_de_fin'; Source = 'Computed'; Value = 'Expiry' }

            # Copied from the VM; asked when missing
            @{ Name = 'Projet'; Source = 'Vm'; IfMissing = 'Prompt' }

            # Copied from the VM; otherwise computed from the VM name (see Environment)
            @{ Name = 'Environnement'; Source = 'Vm'; IfMissing = 'Computed'; Value = 'Environment' }

            # Computed from the region of the VM: the Map label when there is one, otherwise Format (for example 'Azure westeurope')
            @{ Name = 'Localisation'; Source = 'Computed'; Value = 'Location'; Map = @{ canadacentral = 'Azure Canada Centre'; westeurope = 'Azure Europe Ouest' }; Format = 'Azure {0}' }

            # Copied from the VM tag 'cost-center'; default value when it is missing
            @{ Name = 'Centre_de_cout'; Source = 'Vm'; VmTag = 'cost-center'; IfMissing = 'Default'; Default = 'À définir' }

            # Copied only when the VM has it
            @{ Name = 'Responsable'; Source = 'Vm'; IfMissing = 'Skip' }

            # Fixed value
            @{ Name = 'Outil'; Source = 'Fixed'; Value = 'SnapshotVM' }
        )
    }

    Environment = @{
        Enabled = $true                      # detection from the VM name (vm-app-prod-01 -> Production)
        Pattern = '(?i)-(prod|acc|dev)(-|$)' # the first capture group is looked up in Map
        Map     = @{ prod = 'Production'; acc = 'Recette'; dev = 'Développement' }
        Default = 'Inconnu'                  # value when the pattern does not match
        Colors  = @{ Production = 'Red'; Recette = 'Yellow'; 'Développement' = 'Cyan' }  # color of each environment in the VM list (others: Gray)
        VmTag   = 'Environnement'            # VM tag shown in the window when detection is off ('' = none)
    }

    Report = @{
        Enabled   = $true                    # CSV report after each run
        Path      = $null                    # $null = Documents\SnapshotVM\Reports, then the temp folder
        Delimiter = 'auto'                   # auto (list separator of the Windows culture) | ',' | ';'
    }

    Ui = @{
        Language = 'auto'                    # auto (Windows display language) | fr | en
    }
}
