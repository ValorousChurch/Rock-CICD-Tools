# plugin-reconstruction Specification

## Purpose

Reproduce the desired third-party filesystem from verified original packages without depending on a previous website or build.

## Requirements

### Requirement: Explicit inventory
The tool SHALL include only enabled plugins in a schema-versioned inventory. Each entry SHALL include the plugin identity, display name, desired installed version, a single nonempty ordered list of source packages with SHA-256 hashes, and chain evidence explaining why the list is complete. The inventory SHALL support validated plugin-specific options and file exclusions with reasons.

#### Scenario: Unreferenced update
- **WHEN** discovery finds a newer version or an unlisted plugin in the archive
- **THEN** the tool reports it and builds the inventory's requested set.

#### Scenario: Complete single-package snapshot
- **WHEN** the inventory provides a single package and evidence that it contains the complete desired filesystem
- **THEN** the tool validates it through the same ordered package workflow used for multiple packages.

### Requirement: Source verification
The tool SHALL read original packages from a configurable local or network location and verify identity, version, and hashes using the supported formats and available metadata. It SHALL diagnose missing, duplicate, ambiguous, modified, malformed, or unsupported packages. Required packages must pass validation before replay.

#### Scenario: Required archive fails verification
- **WHEN** a required archive is missing, ambiguous, or has a different SHA-256
- **THEN** the tool fails with a diagnostic identifying the package and produces no deployment ZIP.

### Requirement: Optional Rock Shop IDs
The inventory SHALL allow a Shop package ID per plugin and a Shop version ID per package. When provided, Shop package IDs SHALL be unique and Shop version IDs SHALL increase in list order. The tool SHALL verify supplied IDs against cache coordinates where available.

#### Scenario: Optional Shop IDs disagree with archive coordinates
- **WHEN** an inventoried Shop ID differs from the corresponding ID in the archive cache path
- **THEN** source validation fails and no deployment ZIP is produced.

### Requirement: Filesystem replay
The tool SHALL start each build in fresh temporary storage and reconstruct each plugin independently using its verified package sequence and Rock's supported file mapping, replacement, and deletion semantics. It SHALL reject sequences whose completeness or order cannot be established.

#### Scenario: Base and incremental updates
- **WHEN** an ordered chain adds, replaces, and removes files belonging to one plugin
- **THEN** the resulting snapshot includes surviving files from all relevant versions and excludes deleted files.

#### Scenario: Plugin removal
- **WHEN** a previously packaged plugin is disabled or removed and the build is rerun
- **THEN** files provided solely by that plugin are absent.

#### Scenario: Deletion ownership is uncertain
- **WHEN** a deletion could affect another plugin or Rock core, or cannot be attributed safely
- **THEN** the tool reports the package, path, and reason for review and fails reconstruction when the overlay cannot faithfully represent the result.

### Requirement: Safe input processing
The tool SHALL validate input paths with Windows filesystem rules and keep writes within isolated work roots. It SHALL reject unsafe or ambiguous archive entries and unsafe link or reparse-point behavior. It SHALL leave source archives and Git-managed configuration unchanged.

#### Scenario: Invalid destination
- **WHEN** an archive entry or operation resolves outside its allowed root or aliases another destination ambiguously
- **THEN** the tool reports the issue and fails before writing affected paths.

### Requirement: Filesystem-only operation
The tool SHALL classify detected installation and database operations for reporting. It SHALL read package content as data, never execute package code or SQL, and fail if unmodeled behavior is required for an accurate file snapshot. It SHALL operate without a Rock database or live website.

#### Scenario: Install-only SQL
- **WHEN** a package contains recognized SQL that is separate from filesystem replay
- **THEN** the tool reports the operation and excludes install-only SQL from the website ZIP.

#### Scenario: Files depend on unsupported logic
- **WHEN** a package needs an unsupported transform or action to establish its deployed files
- **THEN** the tool reports the limitation and withholds the deployment ZIP.

### Requirement: Package version markers
The tool SHALL accept validated `install/.version` and `uninstall/.version` files using case-insensitive matching of the full archive path. It SHALL report each marker as installation metadata, continue replaying the package, and omit the markers from the deployment ZIP.

#### Scenario: Plugin with deployable content and no migrations
- **WHEN** an otherwise valid package contains deployable files under `content/`, has only `.version` under `install/`, and may also contain `uninstall/.version`
- **THEN** packaging succeeds, the diagnostics identify each marker by source package and archive path, and the deployment ZIP contains the deployable content without the markers.

#### Scenario: Version markers are the only entries
- **WHEN** a package contains only version markers
- **THEN** the tool reports the markers as metadata and fails replay because the package has no recognized install action.

### Requirement: Ignore uninstall entries
The tool SHALL validate the full archive and ignore all entries below the top-level `uninstall/` directory at any depth using case-insensitive path matching. It SHALL omit those entries from the deployment ZIP and SHALL exclude them when determining whether the package performed an install action.

#### Scenario: Uninstall tree contains arbitrary files
- **WHEN** an otherwise valid plugin includes deployable content and arbitrary files under `uninstall/`, including nested directories
- **THEN** packaging succeeds and the ZIP contains the deployable website files without the uninstall entries.

#### Scenario: Unsafe uninstall entry
- **WHEN** an uninstall entry fails archive validation
- **THEN** the tool rejects the archive through its normal validation path.

### Requirement: Readable install delete lists
The tool SHALL accept an install delete list with or without a recognized byte-order mark when its text can be decoded. It SHALL accept CRLF, LF, and CR line endings in any combination and accept a final line without a terminator. Existing path and deletion ownership checks SHALL apply to every decoded path.

#### Scenario: Readable delete lists in different text formats
- **WHEN** readable install delete lists contain the same paths with different recognized byte-order marks or line endings
- **THEN** replay applies the same validated deletions for every list.

#### Scenario: Undecodable delete list
- **WHEN** the install delete list cannot be decoded using its byte-order mark or the applicable encoding for an unmarked file
- **THEN** the tool reports a decoding error and fails reconstruction.
