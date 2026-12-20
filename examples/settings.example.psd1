# Exemple de configuration SnapshotVM, avec des noms de tags en français.
# Copiez ce fichier, gardez seulement ce que vous voulez changer, puis :
#   Invoke-SnapshotVM -ConfigPath .\settings.psd1
# Les clés absentes reprennent les valeurs par défaut du module.
# Tags.Rules et Environment.Map remplacent entièrement ceux par défaut.
@{
    Search = @{
        Mode = 'Contains'                    # Contains (comme le filtre du portail) | StartsWith | EndsWith
    }

    Snapshot = @{
        Incremental         = $false         # $false = complet ; Ultra et Premium SSD v2 sont toujours incrémentaux
        SkuName             = 'Standard_LRS' # Standard_LRS | Premium_LRS | Standard_ZRS
        RetentionDays       = 30             # date de fin = aujourd'hui + 30 jours (simple tag, rien n'est supprimé)
        NameFormat          = 'Snapshot-{DiskName}-{Date}'  # jetons : {DiskName} (obligatoire), {Date}, {VmName}
        DateFormat          = 'yyyy-MM-dd'
        DuplicateTimeFormat = 'HHmm'         # ajouté si le nom existe déjà ce jour-là
        TargetResourceGroup = $null          # $null = groupe de ressources de la VM
        NetworkAccessPolicy = 'DenyAll'      # DenyAll | AllowPrivate | AllowAll
        PublicNetworkAccess = 'Disabled'     # Disabled | Enabled
    }

    Tags = @{
        # Tous les tags de la VM sont copiés ; en console, on peut en retirer par numéro avant la création
        CopyAllVmTags = $true

        # Tags de la VM jamais copiés sur un snapshot (jokers acceptés, majuscules ignorées)
        ExcludeVmTags = @('AutoShutdown', 'Schedule*')

        # Source    : Vm (tag lu sur la VM) | Fixed (valeur fixe) | Prompt (demandé) | Computed (calculé)
        # IfMissing : si le tag manque sur la VM (Source = Vm) : Prompt | Default | Computed | Skip (par défaut)
        # Computed  : Today | Expiry | Account (compte Azure connecté) | Environment | Location | VmName | ResourceGroup | SubscriptionName
        # Format    : mise en forme d'une valeur calculée, {0} = la valeur
        # VmTag     : nom du tag sur la VM, s'il diffère de Name
        # Required  : (Prompt) $false = le tag est simplement omis si rien n'est saisi
        Rules = @(
            # Compte Azure connecté : rien à taper, aucune faute de saisie
            @{ Name = 'Createur';         Source = 'Computed'; Value = 'Account' }

            # Demandé à chaque snapshot, facultatif (omis si rien n'est saisi)
            @{ Name = 'Motif';            Source = 'Prompt';   Required = $false }

            # Dates calculées (format DateFormat)
            @{ Name = 'Date_de_creation'; Source = 'Computed'; Value = 'Today' }
            @{ Name = 'Date_de_fin';      Source = 'Computed'; Value = 'Expiry' }

            # Copié de la VM ; demandé s'il manque
            @{ Name = 'Projet';           Source = 'Vm';       IfMissing = 'Prompt' }

            # Copié de la VM ; sinon déduit du nom de la VM (voir Environment)
            @{ Name = 'Environnement';    Source = 'Vm';       IfMissing = 'Computed'; Value = 'Environment' }

            # Calculé depuis la région de la VM : libellé de Map s'il existe, sinon Format (par exemple 'Azure westeurope')
            @{ Name = 'Localisation';     Source = 'Computed'; Value = 'Location'; Map = @{ canadacentral = 'Azure Canada Central'; westeurope = 'Azure West Europe' }; Format = 'Azure {0}' }

            # Copié de la VM (tag 'CostCenter') ; valeur par défaut s'il manque
            @{ Name = 'CentreDeCout';     Source = 'Vm';       VmTag = 'CostCenter'; IfMissing = 'Default'; Default = 'A definir' }

            # Copié seulement si la VM l'a
            @{ Name = 'Ticket';           Source = 'Vm';       IfMissing = 'Skip' }

            # Valeur fixe
            @{ Name = 'Outil';            Source = 'Fixed';    Value = 'SnapshotVM' }
        )
    }

    Environment = @{
        Enabled = $true                      # détection depuis le nom de la VM (vm-app-prod-01 -> Production)
        Pattern = '(?i)-(prod|acc|dev)(-|$)' # le premier groupe de capture est cherché dans Map
        Map     = @{ prod = 'Production'; acc = 'Acceptation'; dev = 'Developpement' }
        Default = 'Inconnu'                  # valeur si le motif ne correspond pas
        Colors  = @{ Production = 'Red'; Acceptation = 'Yellow'; Developpement = 'Cyan' }  # couleur de chaque environnement dans la liste des VM (les autres : Gray)
        VmTag   = 'Environment'              # tag de la VM affiché dans la fenêtre quand la détection est désactivée ('' = aucun)
    }

    Report = @{
        Enabled   = $true                    # rapport CSV après chaque exécution
        Path      = $null                    # $null = Documents\SnapshotVM\Reports, sinon dossier temporaire
        Delimiter = 'auto'                   # auto (séparateur de liste de Windows) | ',' | ';'
    }

    Ui = @{
        Language = 'fr'                      # auto (langue de Windows) | fr | en
    }
}
