# Releasing SnapshotVM

Publishing a GitHub release publishes the module to the PowerShell Gallery
(`.github/workflows/release.yml`). A published version can never be replaced or
fully deleted, only hidden: rehearse first.

## One-time setup

- GitHub environment `psgallery`, limited to the `v*` tags, with the
  `PSGALLERY_API_KEY` secret.
- A Gallery API key limited to pushing `SnapshotVM`. It expires: renew it on
  [powershellgallery.com](https://www.powershellgallery.com/account/apikeys), then
  update the secret.

## 1. Prepare the version, on `dev`

1. In `src/SnapshotVM/SnapshotVM.psd1`, set `ModuleVersion` and `ReleaseNotes`.
   Never change the `GUID`. For a preview, add `Prerelease = 'beta1'` to `PSData`.
2. In `CHANGELOG.md`, replace `Unreleased` with the date of the release:
   `## [1.0.0] - 2026-01-31`. For a preview, the heading is `## [1.0.0-beta1] - ...`.
3. Run the checks:

   ```powershell
   .\tools\Invoke-Tests.ps1
   .\tools\Invoke-Analyzer.ps1
   ```

4. Push `dev`, open the pull request, wait for the green CI, then merge into `main`.

## 2. Rehearse

On GitHub: **Actions**, **Release**, **Run workflow**, branch `main`.

It runs the whole CI, the checks below, then `Publish-Module -WhatIf`. It has no
access to the API key, and publishes nothing. GitHub shows the **Run workflow**
button only once `release.yml` is on `main`.

## 3. Publish

On GitHub: **Releases**, **Draft a new release**.

1. Create the tag `v` + version (`v1.0.0`) on `main`.
2. Copy the section of `CHANGELOG.md` into the description.
3. Select **Publish release**.

The workflow stops before publishing if:

- a test fails or is skipped, or the analyzer reports anything;
- the manifest is not valid;
- the tag is not `v` + the version of the manifest;
- the section of the changelog has no date;
- the version is already on the Gallery.

## 4. Check

The Gallery can take several minutes to list a new version.

```powershell
Find-Module SnapshotVM
Install-Module SnapshotVM -Scope CurrentUser
Get-Command -Module SnapshotVM
```

## If something goes wrong

- **The workflow failed before the publishing step**: nothing is on the Gallery.
  Delete the release and its tag, fix, then start again.
- **A bad version is published**: hide it (*Unlist*) on its Gallery page, then release a
  new patch version. The same version number can never be used again.
