# Design

## Context

The official Rock Shop documentation describes linear install steps that can be incremental. A release label is descriptive. Rock's public `develop` installer uses separate package and version IDs, filters the supplied steps by installed version ID and required Rock version, and processes them in the supplied order. That source currently writes downloads as `<VersionId> - <VersionLabel>.plugin` inside a package ID and name directory under `App_Data/RockShop`. It strips the content prefix, handles XDT and protected bin files, then processes SQL and application-root-relative deletions. Deletions can include directories. These findings describe the referenced source. The deployed Rock revision, effective persistent Content location, and behavior of the actual archived packages still need verification. [Rock Shop package anatomy](https://community.rockrms.com/developer/packaging-plugins-themes/anatomy-of-a-package) · [Rock install pipeline](https://github.com/SparkDevNetwork/Rock/blob/develop/Rock.Blocks/Store/PackageInstall.cs)

Rock's Obsidian development tooling can also emit a `.plugin` file and uses package history when preparing deletions. File extension alone cannot establish whether two packages require different handling or whether a package contains a full snapshot. [Rock Obsidian plugin development](https://community.rockrms.com/developer/obsidian/plugin-development)

## Goals / Non-Goals

- Keep semantic replay independently testable from merging and archive generation.
- Make accepted package chains and conflict decisions traceable to immutable inputs.
- Keep the tool a filesystem builder. Release-specific configuration changes, database changes, and cross-artifact assembly belong to the release process.

## Decisions

### Verify the installer contract first

Pin the source revision for the deployed Rock release. Compare it with the observed package archive and, when available, representative legacy and tooling-generated packages. Record the cache naming and storage, identity sources, upgrade-chain evidence, compatibility selection, path mapping, protected paths, transforms, copy and delete ordering, and installation-only actions. Confirm behavior against an approved non-production reference or fixture when source or documentation is inconclusive. Decide which cases the initial parser supports from that evidence.

Use one nonempty, ordered package list per plugin. A complete snapshot uses a one-item list. Require chain evidence explaining why the listed packages reconstruct the desired filesystem. Preserve optional Shop package and version IDs separately from display labels, validate supplied IDs against available cache coordinates, and check that supplied version IDs increase in list order. A gap in numeric IDs alone cannot prove that a step is missing.

If representative packages cannot be replayed faithfully, record the gap and revise this design before treating those plugins as supported. A possible fallback is an immutable, provenance-tracked filesystem baseline from a clean non-production reference, with package replay above that baseline only where verified. Any such fallback needs review because it changes the input contract.

### Replay to isolated work directories

Use a PowerShell 7 entry point with testable PowerShell functions and built-in .NET archive and hash APIs. Accept the inventory and approvals from a private deployment checkout and publish fictional examples with the tooling. Read and verify the configuration, then consume the exact package bytes verified by SHA-256. Before writing, classify archive entries as filesystem content, known install-only operations, or unsupported behavior. Normalize paths and reject unsafe entries, Windows aliases, and ambiguous file and directory layouts. Format-specific rules translate supported inputs into ordered copy and delete operations.

Retain operation provenance, including deletion targets and affected paths. Check those targets against the plugin's own history and other available ownership evidence. Any deletion that could reach another owner's files requires review. A ZIP overlay cannot encode removal of files from the destination website. Treat base-dependent transforms as unsupported unless evidence establishes safe, faithful replay from the declared inputs. Read optional assembly metadata without loading assemblies for execution.

### Bind approvals to the conflict contents

Index candidates by canonical Windows path. Resolve equal hashes to one entry and keep all owners. Match differing candidates against the full set of owner IDs and SHA-256 hashes, then record the selected owner's provenance. Validate any optional external inventories at the same path boundary and surface them as release-review diagnostics. Decisions among third-party owners do not grant permission to overwrite core or custom-plugin files during deployment.

### Stage and verify artifacts before exposing them

Accept a caller-supplied `YYYY.MM.DD.N` version that identifies a bundle snapshot. TeamCity supplies the publication date and a positive sequence starting at 1 each day. Validate the Gregorian calendar date, require zero-padded month and day, and reject a leading zero on the sequence so each version has one spelling locally. Validate without checking the current date so a rebuild can reuse its original version. Packaging tool releases use SemVer, and the manifest records the individual plugin versions. [Octopus versioning rules](https://octopus.com/docs/packaging-applications/create-packages/versioning)

Write a candidate ZIP in output-local staging with stable path order and fixed ZIP metadata, then reopen it and compare entry paths and hashes to the manifest. Keep timestamps in sidecars. Publish the ZIP and its companion files together by moving the complete staged directory to the final version directory. When another build already published that version, compare the ZIP hashes before reusing the existing bundle. Store each run's diagnostics separately. [Octopus packaging requirements](https://octopus.com/docs/packaging-applications)

## Risks / Trade-offs

- Missing history or only human-readable labels can make replay unverifiable. Require a verified baseline and upgrade chain, and report the exact evidence missing for each unsupported plugin.
- An archive may be complete for filesystem purposes yet still need database or manual setup. Record those steps and validate runtime behavior in staging.
- Compression can vary across .NET versions. Validate normalized metadata and repeated ZIP bytes on the target Windows runtime, and compare file paths and hashes across runtimes where supported.

## Migration Plan

Populate the Git inventory from the backed-up archive and validate it on Windows. Review and commit any conflict approvals, then compare the first result with an authorized staging reference using normalized paths and hashes. Retain build sidecars and failure reports in TeamCity. Publish a validated ZIP through the separate release process and promote the same Octopus release after staging verification. A filesystem rollback can select the prior immutable package, with database rollback coordinated separately.
