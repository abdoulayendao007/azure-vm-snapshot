# SnapshotVM

[![CI](https://github.com/abdoulayendao007/azure-vm-snapshot/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/abdoulayendao007/azure-vm-snapshot/actions/workflows/ci.yml)
[![PowerShell Gallery](https://img.shields.io/powershellgallery/v/SnapshotVM)](https://www.powershellgallery.com/packages/SnapshotVM)
[![Licence : MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

[English](README.md) | **Français**

Créez en quelques étapes un snapshot de tous les disques (OS et données) d'une VM Azure, depuis une fenêtre ou la console.
L'outil est fait pour le snapshot manuel que l'on prend avant un changement : correctif, mise à jour, migration.

![La fenêtre SnapshotVM avec une VM sélectionnée, ses disques, ses tags et un tag obligatoire en rouge](docs/images/window-selected.fr.png)

*Les captures utilisent des données fictives.*

SnapshotVM est la réécriture d'un script utilisé en production, pour qu'il fonctionne dans n'importe quel environnement Azure.
Cette version a été testée sur de vraies VM Azure, dans un lab personnel.

## Sommaire

- [Pourquoi](#pourquoi)
- [Ce que l'outil n'est pas](#ce-que-loutil-nest-pas)
- [Prérequis](#prérequis)
- [Installation](#installation)
- [Utilisation](#utilisation)
- [Configuration](#configuration)
- [Permissions](#permissions)
- [Sécurité](#sécurité)
- [Restaurer un snapshot](#restaurer-un-snapshot)
- [Limites](#limites)
- [Alternatives](#alternatives)
- [FAQ](#faq)
- [Développement](#développement)

## Pourquoi

Dans le portail, chaque disque a son propre formulaire, et il faut ressaisir à chaque fois le nom, les réglages réseau et les tags.

| | Portail Azure | SnapshotVM |
|---|---|---|
| Effort | environ 75 clics et 40 saisies | 4 saisies |
| Durée | plusieurs minutes, plus longue à chaque disque | environ une minute |
| Noms et tags | saisis à la main | calculés, toujours au même format |
| Accès réseau du snapshot | à désactiver à chaque fois | désactivé par défaut |
| Trace de ce qui a été fait | aucune | rapport CSV |

Ce que fait l'outil :

- il trouve la VM à partir d'une partie de son nom, dans tous les abonnements que vous pouvez voir ;
- il nomme chaque snapshot `Snapshot-<disque>-<date>`, et ajoute l'heure si le nom existe déjà ce jour-là ;
- il copie les tags de la VM, que vous pouvez retirer avant, et ajoute qui a créé le snapshot, quand, et sa date de fin ;
- il montre tout ce qui va être créé, puis demande une confirmation (Non par défaut) ;
- il accepte `-WhatIf`, et parle français et anglais.

## Ce que l'outil n'est pas

**SnapshotVM n'est pas une solution de sauvegarde.** Pour des sauvegardes planifiées, voir [Alternatives](#alternatives).

- La VM n'est jamais arrêtée. Les snapshots d'une VM allumée sont « crash-consistent » : le disque est capturé comme après une coupure de courant.
- Chaque disque est capturé séparément : les disques ne sont pas cohérents entre eux. Si votre application répartit ses
  données sur plusieurs disques, désallouez d'abord la VM ou utilisez les points de restauration de VM.
- Rien n'est supprimé automatiquement. Le tag `ExpiresOn` est une simple étiquette, et un snapshot est facturé tant que vous ne le supprimez pas.

## Prérequis

- Windows PowerShell 5.1 ou PowerShell 7. La fenêtre demande Windows.
- Un compte Azure qui peut créer des snapshots (voir [Permissions](#permissions)).
- Trois modules Az, installés automatiquement depuis la PowerShell Gallery :

| Module | Version minimale (testée par la CI sous 5.1 et 7) | Version utilisée dans le lab |
|---|---|---|
| Az.Accounts | 3.0.0 | 5.5 |
| Az.Compute | 8.0.0 | 11.10 |
| Az.ResourceGraph | 1.0.0 | 1.3 |

La CI lance les tests sur un Azure simulé, et vérifie sur les vrais modules les cmdlets et les paramètres utilisés.

## Installation

Depuis la PowerShell Gallery :

```powershell
Install-Module SnapshotVM -Scope CurrentUser
```

Depuis les sources :

```powershell
Install-Module Az.Accounts, Az.Compute, Az.ResourceGraph -Scope CurrentUser
git clone https://github.com/abdoulayendao007/azure-vm-snapshot.git
Import-Module .\azure-vm-snapshot\src\SnapshotVM\SnapshotVM.psd1
```

Si vous téléchargez plutôt le .zip, débloquez-le **avant** de l'extraire :

```powershell
Unblock-File .\azure-vm-snapshot-main.zip
```

## Utilisation

### La fenêtre

```powershell
Show-SnapshotVM
```

1. Connectez-vous dans le navigateur.
2. Tapez une partie du nom de la VM, puis cliquez sur **Rechercher**.
3. Sélectionnez la VM : ses disques, les noms prévus et les tags s'affichent. Remplissez les tags obligatoires, en rouge.
4. Cliquez sur **Créer les snapshots de ...**, vérifiez les noms, puis cliquez sur **Oui**.

![La confirmation, avec les noms finaux des trois snapshots](docs/images/window-confirm.fr.png)

Les résultats et le chemin du rapport CSV s'affichent en bas.

![Les résultats, une ligne par disque](docs/images/window-results.fr.png)

Pour ouvrir la fenêtre d'un double-clic, copiez le lanceur sur votre bureau :

```powershell
$module = Get-Module SnapshotVM -ListAvailable | Select-Object -First 1
Copy-Item "$($module.ModuleBase)\Examples\Start-SnapshotVM.cmd" ([Environment]::GetFolderPath('Desktop'))
```

### La console, pas à pas

```powershell
Invoke-SnapshotVM
```

La commande demande les abonnements (Entrée pour tous), une partie du nom de la VM, le nom complet de la VM, puis les tags à
retirer (Entrée pour tous les garder). Elle affiche ensuite le récapitulatif et demande une confirmation.

### La console, sans question

Avec `-VmName`, la commande ne demande rien : **elle crée les snapshots tout de suite**. Commencez par `-WhatIf`, qui ne crée rien :

```powershell
Invoke-SnapshotVM -VmName vm-app-prod-01 -WhatIf
```

![La console avec -WhatIf : le récapitulatif, et rien de créé](docs/images/console-whatif.fr.png)

```powershell
# Créer les snapshots, ajouter un tag et laisser de côté certains tags de la VM
Invoke-SnapshotVM -VmName vm-app-prod-01 -Tag @{ Ticket = 'CHG-1234' } -ExcludeTag 'AutoShutdown', 'Schedule*'

# Même nom de VM dans plusieurs abonnements
Invoke-SnapshotVM -VmName vm-app-prod-01 -SubscriptionId '00000000-0000-0000-0000-000000000000'
```

| Paramètre | Usage |
|---|---|
| `-VmName` | Nom complet de la VM ; sans lui, la commande est interactive |
| `-SubscriptionId`, `-ResourceGroupName` | Choisir entre des VM de même nom |
| `-Tag` | Tags à poser, et réponses aux tags demandés |
| `-ExcludeTag` | Tags de la VM à ne pas copier, jokers acceptés |
| `-WhatIf`, `-Confirm` | Simuler, ou confirmer disque par disque |
| `-Force` | Mode interactif : pas de confirmation |
| `-TenantId` | Tenant dans lequel travailler (ID ou domaine) |
| `-Reconnect` | Se reconnecter, par exemple avec un autre compte |
| `-UseDeviceCode` | Se connecter avec un code (lire d'abord [Sécurité](#sécurité)) |
| `-ConfigPath` | Fichier de réglages à utiliser |
| `-ReportPath`, `-NoReport` | Dossier du rapport CSV, ou pas de rapport |

Aide complète (en anglais) : `Get-Help Invoke-SnapshotVM -Full`.

### Le rapport CSV

Une ligne par disque, dans `Documents\SnapshotVM\Reports`, avec les colonnes `Timestamp`, `VmName`, `Subscription`,
`ResourceGroup`, `Role`, `Lun`, `DiskName`, `SnapshotName`, `Status` (`OK`, `Failed` ou `Skipped`), `Message` et `SnapshotId`.
Le séparateur suit celui de Windows, pour qu'Excel ouvre le fichier en colonnes.

## Configuration

SnapshotVM fonctionne sans aucun réglage. Par défaut : snapshots complets en `Standard_LRS`, dans le groupe de ressources de la VM,
accès réseau désactivé, date de fin dans 30 jours, et tags `CreatedBy`, `CreatedOn` et `ExpiresOn` ajoutés à ceux de la VM.

Pour changer cela, créez un fichier de réglages. Le premier trouvé est utilisé :

1. le fichier donné avec `-ConfigPath` ;
2. le fichier indiqué par la variable d'environnement `SNAPSHOTVM_CONFIG`, par exemple partagé par une équipe ;
3. `Documents\SnapshotVM\settings.psd1`, chargé automatiquement ;
4. sinon, les valeurs par défaut.

N'écrivez que ce que vous voulez changer :

```powershell
@{
    Snapshot = @{ RetentionDays = 14 }
    Tags     = @{ ExcludeVmTags = @('AutoShutdown', 'Schedule*') }
}
```

Chaque réglage est expliqué (en anglais) dans [settings.example.fr.psd1](src/SnapshotVM/Examples/settings.example.fr.psd1), un exemple avec des
noms de tags en français, aussi installé dans le dossier `Examples` du module. Il est complet et contient un tag obligatoire : ne gardez que ce qui vous sert.

### Rendre un tag obligatoire

Un tag avec `Source = 'Prompt'` est demandé, et rien n'est créé tant qu'il n'a pas de valeur :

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

> **Attention :** `Tags.Rules` remplace entièrement les règles par défaut. Si vous n'écrivez que la règle `Ticket`, les snapshots
> perdent `CreatedBy`, `CreatedOn` et `ExpiresOn`. `Environment.Map` et `Environment.Colors` fonctionnent de la même façon.

### Autres réglages courants

| Je veux | Réglage |
|---|---|
| Des snapshots incrémentiels | `Snapshot = @{ Incremental = $true }` |
| Tous les snapshots dans un même groupe de ressources | `Snapshot = @{ TargetResourceGroup = 'rg-snapshots' }` |
| Ne copier aucun tag de la VM | `Tags = @{ CopyAllVmTags = $false }` |
| Déduire l'environnement du nom de la VM | `Environment = @{ Enabled = $true }`, avec `Pattern` et `Map` |
| Forcer la langue | `Ui = @{ Language = 'fr' }` (`auto`, `en` ou `fr`) |
| Forcer le séparateur du CSV | `Report = @{ Delimiter = ';' }` |

## Permissions

**Aucun rôle spécial n'est nécessaire : si vous pouvez créer un snapshot dans le portail, SnapshotVM fonctionne.** L'outil utilise
les droits de votre compte, rien de plus.

| Rôle sur l'abonnement ou le groupe de ressources de la VM | Suffisant ? |
|---|---|
| Owner | Oui |
| Contributor | Oui |
| Reader + Disk Snapshot Contributor | Oui |
| Virtual Machine Contributor + Disk Snapshot Contributor | Oui |
| Virtual Machine Contributor seul | **Non** : aucune action sur les snapshots, erreur 403 |

Avec Privileged Identity Management (PIM), activez d'abord le rôle sur l'abonnement ou le groupe de ressources de la VM.

En option, pour les organisations qui veulent le strict minimum, un rôle personnalisé SnapshotVM Operator est fourni (pas encore
validé avec un vrai compte). Voir [docs/rbac](docs/rbac/README.md) (en anglais).

## Sécurité

- **Snapshots fermés.** L'accès réseau est `DenyAll` et l'accès public est désactivé, sauf si vous changez les réglages.
- **Préférez la connexion par navigateur**, utilisée par défaut. SnapshotVM ne demande jamais votre mot de passe et n'enregistre
  aucun identifiant : les modules Az gèrent la connexion.
- **Attention avec `-UseDeviceCode`.** Des attaquants envoient des codes d'appareil par e-mail ou par messagerie : la personne qui saisit le code
  connecte l'attaquant. Ne saisissez qu'un code que **votre propre console** vient d'afficher, jamais un code reçu. Réservez cette
  option aux machines où le navigateur ne fonctionne pas ; beaucoup d'organisations la bloquent.
- **Le rapport CSV contient des noms et des ID de ressources.** Traitez-le comme un document interne.

## Restaurer un snapshot

SnapshotVM ne restaure pas. Cette procédure, avec [Azure CLI](https://learn.microsoft.com/fr-fr/cli/azure/install-azure-cli),
a été testée en lab sur le disque OS d'une VM Linux. Essayez-la sur une VM de test avant d'en avoir besoin.

```powershell
# 1. Arrêter la VM
az vm deallocate --resource-group rg-demo --name vm-app-dev-01

# 2. Créer un disque à partir du snapshot, et garder son ID
$disk = az disk create --resource-group rg-demo --name vm-app-dev-01-osdisk-restored --source Snapshot-vm-app-dev-01-osdisk-2026-01-31 --sku Premium_LRS --query id --output tsv

# 3. Échanger le disque OS, puis démarrer la VM
az vm update --resource-group rg-demo --name vm-app-dev-01 --os-disk $disk
az vm start --resource-group rg-demo --name vm-app-dev-01
```

Si la VM est dans une zone de disponibilité, créez le disque dans la même zone (`--zone`). L'ancien disque est conservé, et facturé, tant que vous ne le supprimez pas.

Deux pièges constatés en lab :

- **Le nouveau disque n'a aucun tag.** Ni ceux du snapshot, ni ceux du disque d'origine ne sont repris : remettez-les.
- **La dernière Run Command peut être rejouée.** Si vous avez utilisé Run Command sur la VM après le snapshot, le disque restauré n'a jamais
  vu cette commande : l'agent de la VM la relance au démarrage. En lab, elle a modifié de nouveau le fichier qui venait d'être restauré.
  Avant de restaurer, lancez une commande sans effet (par exemple `date`), pour que ce soit elle qui soit rejouée (conseil non testé en lab).

Pour vérifier une restauration de façon fiable, créez un autre disque à partir du snapshot, attachez-le à une autre VM et montez-le en lecture seule
(`mount -o ro,noload` pour ext4). Affichez l'heure dans vos vérifications, pour distinguer un nouveau résultat d'un ancien.

## Limites

- La fenêtre fonctionne seulement sous Windows. La console est prévue pour PowerShell 7 sur les autres systèmes, mais cela n'a pas été testé.
- Une VM à la fois, et toujours tous ses disques.
- Les disques OS éphémères et les disques non managés n'acceptent pas les snapshots : ils sont ignorés avec un message.
- Les disques Ultra et Premium SSD v2 utilisent toujours des snapshots incrémentiels.
- Une VM créée à l'instant peut manquer dans la recherche : Azure Resource Graph met un peu de temps à la lister.

## Alternatives

| Besoin | Outil |
|---|---|
| Un snapshot manuel rapide avant un changement | SnapshotVM |
| Des sauvegardes planifiées, avec rétention et restauration | [Azure Backup](https://learn.microsoft.com/fr-fr/azure/backup/backup-azure-vms-introduction) |
| Tous les disques capturés au même instant | [Points de restauration de VM](https://learn.microsoft.com/fr-fr/azure/virtual-machines/virtual-machines-create-restore-points) |

## FAQ

**Le navigateur affiche « localhost refused to connect » après la connexion.**
Si PowerShell affiche `Connecté en tant que ...`, la connexion a réussi : fermez la page.

**Ma VM n'est pas trouvée.**
Vérifiez le tenant et les abonnements, puis vos droits. Si la VM est récente, attendez quelques minutes.

**J'ai une erreur 403, `AuthorizationFailed`.**
Votre compte ne peut pas créer de snapshot à cet endroit. Voir [Permissions](#permissions).

**Comment changer de compte ou de tenant ?**
Utilisez `Invoke-SnapshotVM -Reconnect`, ou `-TenantId contoso.example.com`. Dans la fenêtre, cliquez sur **Changer de compte**.

**Windows affiche « Unknown Publisher » (éditeur inconnu) quand j'ouvre le lanceur.**
Le fichier `.cmd` n'est pas signé. Lisez-le : il ouvre seulement `Show-SnapshotVM`.

**PowerShell indique que l'exécution de scripts est désactivée.**
Autorisez-la pour votre compte avec `Set-ExecutionPolicy RemoteSigned -Scope CurrentUser`. Si votre organisation impose la stratégie, adressez-vous à elle.

**La fenêtre ne répond plus.**
La version 1.0.0 se fige quand la page de connexion est fermée sans se connecter : mettez à jour avec `Update-Module SnapshotVM`. Sinon,
un message est peut-être caché derrière elle : essayez Alt+Tab. Si cela se reproduit, lancez `Show-SnapshotVM -Verbose` et
ouvrez une issue avec les dernières lignes, sans votre compte, ni noms, ni ID.

## Développement

```powershell
.\tools\Invoke-Tests.ps1       # Pester 5 ou plus récent, sur un Azure simulé
.\tools\Invoke-Analyzer.ps1    # PSScriptAnalyzer
.\tools\New-Screenshots.ps1    # captures avec des données fictives
```

La CI les lance, sauf les captures, sous Windows PowerShell 5.1 et PowerShell 7. Voir aussi le
[journal des versions](CHANGELOG.md) et la [procédure de publication](docs/RELEASING.md) (en anglais).

Publié sous [licence MIT](LICENSE).
