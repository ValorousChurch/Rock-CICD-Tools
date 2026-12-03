# Rock third-party plugin packager

Build an independently versioned ZIP containing the third-party files to overlay onto a clean Rock website. The command uses an explicit inventory and reconstructs the requested plugin set from the original archives on every run.

## Run on Windows or a TeamCity agent

Use PowerShell 7 on Windows via `pwsh`. The protected-file profile is based on Rock v19.8. Keep original packages in a permanent private archive and store the [inventory and approvals](docs/configuration.md) in a private deployment repo.

Run the command from the repository root.

```powershell
pwsh -NoProfile -NonInteractive -File .\tools\third-party-plugin-packager\Build-RockThirdPartyPlugins.ps1 -PackageSource 'D:\RockPluginArchive' -ManifestPath 'D:\PrivateRockDeployment\plugins.json' -ConflictResolutionsPath 'D:\PrivateRockDeployment\conflict-resolutions.json' -OutputDirectory .\artifacts -Version 2026.12.03.1
```

- In TeamCity, pass both config paths from the private checkout. For local development, the command can also load ignored copies named `plugins.json` and `conflict-resolutions.json` at the tooling repo root.
- The default output directory is `artifacts/` alongside the script. The example writes to the root `artifacts/` for TeamCity. Reports default to the `reports/` subdirectory of the selected output directory.
- Add `-ValidateOnly` to verify the inputs, reconstruct files, and report conflicts without building a ZIP. In this mode the version is optional.
- Use `-WorkDirectory` to choose the parent for disposable work. The command creates a fresh subdirectory on each run. Local paths and accessible UNC archive directories are supported.
- Use `-CoreInventoryPath` or `-CustomPluginInventoryPath` to report overlaps against a supplied inventory. See [conflict review](docs/conflict-resolution.md).
- Supply a `YYYY.MM.DD.N` bundle version from TeamCity, with a valid date, zero-padded month and day, and a daily sequence starting at 1. Preserve the version when rebuilding the same ZIP. Releases of the packaging tool use SemVer.

## Retain and publish

Retain `artifacts/reports/*.report.json` on successful and failed builds in the private TeamCity project. Retain the four files in `artifacts/<version>/` on success. The completed version directory contains `RockThirdPartyPlugins.<version>.zip` and its manifest, checksum, and report companions. A rerun with identical ZIP bytes reuses the original version directory and records a new run report. A failed verification or conflict exits nonzero.

Use a separate TeamCity step to publish the ZIP only. Configure the repository to preserve existing package versions. Keep staging and production tied to the same Octopus release. Handle Rock migrations, release assembly checks, and runtime validation through the release process.

Run the automated suite from the repository root with Pester 5 using `Invoke-Pester -Path ./tools/third-party-plugin-packager/tests -CI`.
