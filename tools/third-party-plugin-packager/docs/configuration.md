# Packaging configuration

Copy the public [inventory example](../../../plugins.json.example) and [conflict approval example](../../../conflict-resolutions.json.example) into your private deployment repo as `plugins.json` and `conflict-resolutions.json`. Both use `schemaVersion` 1. Replace the fictional package IDs, paths, hashes, and approvals with verified values. Start with `"resolutions": []` until a conflict is approved.

Keep the archive in permanent private storage. TeamCity can check out the public tooling and private deployment configuration separately and pass both JSON paths and the archive path to the command. Keep generated ZIPs, manifests, and diagnostic reports in private build or deployment storage.

## Plugin inventory

Each entry has a stable `id`, display `name`, `enabled` flag, `desiredVersion` label, `chainEvidence`, and one ordered `packages` list. Paths are relative to the configured archive root. Package entries contain `file`, `sha256`, and `versionLabel`. The last entry must match `desiredVersion`. Optional `exclusions` specify exact website-relative paths and a reason for each removal.

Set the top-level `rockVersion` to the target Rock release for minimum-version checks. It defaults to `19.8.1`. If a plugin's Windows-format delete list uses non-ASCII paths, set its `options.deleteListCodePage` from the installer host's verified encoding.

- List packages in the order they must be applied. Use a one-item list for a complete snapshot. Record the origin and why the list is complete in `chainEvidence`, such as verified Shop history or a development build checked against its expected output paths.
- Record `shopPackageId` on the plugin and `shopVersionId` on each package when known. Supplied version IDs must increase in list order. When the cache path exposes Shop coordinates, the tool checks supplied IDs and the configured release label. Record `requiredRockVersion` for each package when authoritative metadata is available.

If you copied an earlier example, remove the old `source` field.

See the [sample investigation](rock-package-format.md) for how to validate a chain without running the packages.

## Conflict approvals

Each resolution specifies a website-relative `path`, `selectedPlugin`, a `reason`, and all `candidates` as plugin IDs and expected SHA-256 hashes. The selected owner's expected hash is in its candidate record. Optional `approvedOn`, `approvedBy`, and `notes` record the review.

Redirects to an already approved path through case or separator variations count as duplicate entries.
