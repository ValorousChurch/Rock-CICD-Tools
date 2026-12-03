# Tasks

## 1. Verify Rock's package and installer behavior

- [x] 1.1 Identify the deployed Rock version and pin its installer source revision. Document the download location and naming, package and version IDs versus labels, install eligibility and order, path mapping, XDT, protected files, deletion semantics, and side effects in `tools/third-party-plugin-packager/docs/rock-package-format.md`, with source references for each finding.
- [x] 1.2 Inspect representative archived packages as data, covering a base plus updates and samples from legacy and newer tooling where available. Record how to prove chain completeness and compare expected paths and hashes with a trusted non-production reference where available. Keep vendor bytes outside Git and document any missing evidence.
- [x] 1.3 Record the supported cases and unsupported cases before finalizing the parser or schema. Check whether isolated replay matches Rock and whether deletions or transforms need external state. If the archive cannot reproduce a needed plugin, document the gap and revise the plan for review before accepting it.

## 2. Inventory and verification

- [x] 2.1 Add versioned inventory and approval schemas, fictional example files, and ignore rules for local deployment configuration and generated output. Verify one ordered package list with required chain evidence, optional Shop IDs, malformed entries, duplicate IDs or normalized approvals, exclusions, and unsupported schema versions with Pester.
- [x] 2.2 Implement read-only local and network archive discovery and validation. Verify order and supplied Shop IDs when supported metadata is available, report unreferenced packages, and test missing, duplicate, ambiguous, modified, malformed, unsupported, and out-of-order inputs.

## 3. Filesystem replay

- [x] 3.1 Implement safe Windows destination validation and isolated workspaces. Use synthetic fixtures to verify rejection of unsafe destinations, aliases, ambiguous file and directory layouts, and links or reparse points.
- [x] 3.2 Implement the verified filesystem operations and retain per-file and per-deletion provenance. Verify base and incremental installs, intermediate updates, replacements, same-plugin deletions, cross-owner deletion diagnostics, exclusions, and plugin removal using synthetic fixtures derived from the verified format.
- [x] 3.3 Classify installation metadata, SQL, transforms, and unsupported actions. Test that no package code runs, recognized install-only material is excluded from the overlay, and unknown filesystem-affecting behavior prevents success.

## 4. Ownership and conflict review

- [x] 4.1 Implement Windows case-insensitive ownership indexing, SHA-256 comparison, deduplication, and exact approval matching. Test replay of saved approvals, version-only changes, every candidate hash change, participant changes, missing selected owners, and obsolete approvals.
- [x] 4.2 Implement console and JSON conflict diagnostics with provenance, version information where available, and suggested approval entries. Verify multiple unresolved conflicts are reported together. Document the review and rerun workflow in `tools/third-party-plugin-packager/docs/conflict-resolution.md`.
- [x] 4.3 Add optional comparisons against core and custom-plugin inventories. Test same-hash and different-hash overlaps and verify external files do not enter the third-party snapshot.

## 5. Package and command

- [x] 5.1 Implement the build and validation-only CLI, per-run diagnostics, progress logging, exit codes, and cleanup. Document Windows and TeamCity invocation with archive, configuration, output, and report paths. Test validation-only and failed runs for retained reports and no new deployable ZIP.
- [x] 5.2 Implement the manifest schema, SHA-256 sidecar, and website-root ZIP. Verify `YYYY.MM.DD.N` names and manifest versions, valid and invalid calendar dates and sequences, stable ZIP entry order and metadata, actual archive content against the manifest, and exclusion of build material.
- [x] 5.3 Add failure-safe output finalization and immutable version checks. Verify repeated builds from clean state, a different ZIP at an existing version, concurrent builds, and a simulated verification or finalization failure. Document separate TeamCity artifact retention and Octopus publication expectations.

## 6. End-to-end acceptance

- [x] 6.1 Run the complete Pester suite on Windows PowerShell 7 and record the runtime and results. Build the synthetic plugin set twice from empty workspaces and compare deployed paths, file hashes, and ZIP hashes on that runtime.
- [x] 6.2 When representative internal archives and a safe reference are available, run validation and compare the generated overlay to expected plugin-owned paths and hashes. Record covered formats and packages, discrepancies, and any remaining evidence gaps before the first staging release.
