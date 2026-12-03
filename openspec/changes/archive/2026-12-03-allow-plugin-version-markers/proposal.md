# Proposal

## Why

A Rock plugin archive that otherwise replays successfully can fail packaging when it contains `install/.version` or `uninstall/.version`. These entries can be recorded as package metadata and omitted from the website payload.

## What Changes

- Accept validated files named `.version` directly under the archive's `install/` or `uninstall/` directory.
- Report each marker as install metadata and continue replaying the remaining entries. Exclude the markers from the deployment ZIP. A package with deployable files under `content/` can build when `install/.version` is the only file under `install/`.

- Ignore the entire validated `uninstall/` tree during install replay and omit it from the deployment ZIP.

- Accept readable `install/deletefile.lst` files with or without a byte-order mark and with Windows, Unix, or legacy Mac line endings, including mixed separators.

## Capabilities

### New Capabilities

### Modified Capabilities

- `plugin-reconstruction` covers version markers and the handling of uninstall entries during filesystem replay.

## Impact

The change affects the third-party plugin packager's replay logic, diagnostics, and regression coverage.
