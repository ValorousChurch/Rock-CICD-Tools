# plugin-file-conflicts Specification

## Purpose

Make overlapping file ownership auditable and require review when a previously approved choice no longer matches the inputs.

## Requirements

### Requirement: Path ownership and deduplication
The tool SHALL compare normalized website-relative paths case-insensitively under Windows rules, track every contributing plugin, and compare content by SHA-256. A file supplied once or supplied identically by several plugins SHALL appear once in the artifact, with all owners recorded.

#### Scenario: Identical case-insensitive overlap
- **WHEN** enabled plugins supply equal bytes for paths that differ only by case
- **THEN** the artifact includes a single file at a stable path and records both owners.

#### Scenario: Conflicting bytes
- **WHEN** two or more plugins supply different bytes for the same path
- **THEN** package processing order does not decide the winner.

### Requirement: Exact approval matching
Approvals SHALL be recorded separately from the inventory in schema-versioned configuration. Each approval SHALL identify the normalized path, selected owner, full set of owners and their expected SHA-256 hashes, and a reason. The selected owner's hash SHALL be verifiable in the candidate set. The tool SHALL apply only exact matches and SHALL reject malformed or ambiguous approval entries.

#### Scenario: Plugin version changes without a file change
- **WHEN** only a participating plugin's version changes and the same owners supply the same bytes at the same path
- **THEN** the saved resolution is reused.

#### Scenario: Material change
- **WHEN** a new conflict appears or an ongoing conflict gains or loses an owner or any candidate hash changes
- **THEN** the build fails pending review and never selects a replacement for a missing selected owner.

#### Scenario: Obsolete approval
- **WHEN** an approved path no longer has differing variants
- **THEN** the tool reports the obsolete approval and applies the ordinary single-file or deduplication behavior where applicable.

### Requirement: Actionable conflict reporting
The tool SHALL report all discovered conflicts where practical in console output and a retained machine-readable report. Reports SHALL identify paths, owners and versions, source packages, sizes, hashes, available assembly and file versions, any previous approval and mismatch reason, and a proposed configuration shape for operator review.

#### Scenario: Multiple unresolved conflicts
- **WHEN** several conflicts remain unresolved
- **THEN** one failed build reports the conflicts together without modifying configuration or approving any winner.

### Requirement: External overlap check
The tool SHALL accept optional Rock core and custom-plugin file inventories and report shared paths and hash equivalence or differences using the ownership rules. External owners SHALL remain external to the generated artifact. The comparison SHALL work from supplied metadata without building or accessing the other artifacts.

#### Scenario: Different external content
- **WHEN** an optional external inventory supplies a different hash for a third-party path
- **THEN** the diagnostic identifies the owners, their hashes, and the need for explicit review by the release assembly process.
