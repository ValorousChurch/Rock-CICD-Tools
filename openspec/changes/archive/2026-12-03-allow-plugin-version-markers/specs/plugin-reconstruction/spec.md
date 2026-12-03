# Spec Delta

## ADDED Requirements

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
