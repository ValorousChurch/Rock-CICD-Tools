# plugin-deployment-artifact Specification

## Purpose

Produce a reusable and auditable Octopus deployment input from a validated third-party filesystem snapshot.

## Requirements

### Requirement: Noninteractive build command
The tool SHALL provide a Windows PowerShell 7 command for local and TeamCity use with configurable inventory, approvals, archive source, output, and artifact version. It SHALL support validation-only runs through reconstruction and conflict checks without producing a deployment ZIP.

#### Scenario: Validation-only conflict check
- **WHEN** an operator validates an inventory without publishing
- **THEN** conflict and reconstruction diagnostics are available and no deployment ZIP is written.

### Requirement: Website-root archive
The tool SHALL package only validated website files at their relative root paths in an Octopus-compatible `RockThirdPartyPlugins.<version>.zip`. It SHALL exclude input archives, install-only material, reports, temporary files, and enclosing folders. The output version SHALL be supplied independently of Rock and plugin versions.

#### Scenario: Archive layout
- **WHEN** a validated filesystem includes `Bin/Example.dll`
- **THEN** the ZIP exposes that relative path directly beneath its root.

### Requirement: Calendar-based bundle version
The tool SHALL require a caller-supplied `YYYY.MM.DD.N` version for a bundle. The date SHALL be a valid Gregorian calendar date with a four-digit year and zero-padded month and day. The daily sequence SHALL be a positive integer without leading zeroes. Validation-only runs SHALL allow omission of the version and validate it when supplied.

#### Scenario: Versioned bundle output
- **WHEN** the caller supplies `2026.12.03.1` for an otherwise valid bundle
- **THEN** the bundle uses that version in its ZIP name and manifest, including when the build runs on another date.

#### Scenario: Invalid bundle version
- **WHEN** a packaging run omits the version or the caller supplies an invalid date, a malformed sequence, or a version in another format
- **THEN** the tool exits nonzero with a format diagnostic and produces no new deployment ZIP.

### Requirement: Reproducible filesystem and immutable package
The tool SHALL produce the same paths and bytes from identical inputs and tool revisions. It SHALL normalize ZIP ordering and metadata where practical and SHALL refuse to overwrite different ZIP bytes under an existing version. Published versions SHALL be immutable.

#### Scenario: Repeat build
- **WHEN** the same version and inputs are rebuilt in fresh working directories on the supported runtime
- **THEN** the deployed files and hashes agree and the ZIP uses stable entry order and normalized metadata.

#### Scenario: Existing version with different bytes
- **WHEN** the destination already holds a ZIP with that version and different contents
- **THEN** the build reports the mismatch and preserves the existing ZIP.

### Requirement: Audit and integrity sidecars
The tool SHALL emit a schema-versioned JSON manifest, final ZIP SHA-256, and diagnostic report outside the deployment ZIP. Before exposing the ZIP as successful output, it SHALL verify the archive paths and contents against the manifest.

#### Scenario: Successful build audit
- **WHEN** a validated build completes
- **THEN** its manifest records artifact version, timestamp, tool revision, configuration hashes, plugin versions, source package hashes, deployed paths, file hashes and owners, applied deletions, deduplications, approvals, obsolete approvals, warnings, exclusions, and detected install and database operations.

### Requirement: Failure and cleanup
The tool SHALL log package discovery and replay progress, file operations, conflict decisions, validation outcomes, and the final location and checksum when successful. It SHALL return a nonzero exit code on failure, retain diagnostics outside the temporary workspace, and clean up disposable work without exposing an incomplete deployment artifact.

#### Scenario: Artifact verification failure
- **WHEN** verification of the staged ZIP fails
- **THEN** no new deployment ZIP is exposed, diagnostics remain available, and disposable work is cleaned up.
