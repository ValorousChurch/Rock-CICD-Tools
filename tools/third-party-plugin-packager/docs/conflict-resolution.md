# Reviewing file conflicts

When a build reports different SHA-256 hashes for one destination, review the owner, source package, hash, file size, and assembly or file version where available. The JSON report contains all discovered conflicting candidates and a suggested configuration entry with the owner and reason left open.

1. Identify the file that should ship and verify compatibility in a non-production environment.
2. Copy the suggested entry into the resolutions list in the private deployment repo's `conflict-resolutions.json`. Supply the chosen plugin ID and a reason, and keep the candidate list and hashes. See the [fictional approval example](../../../conflict-resolutions.json.example) for the format.
3. Commit the decision to the private deployment repo and rerun the build. A changed participant or hash requires a new review. A resolution that no longer has different content variants is reported as obsolete.

Optional core and custom-plugin inventories use [the external inventory schema](../schemas/external-inventory.schema.json). Supply website-relative paths and SHA-256 hashes, with optional ownership and version information. Different external hashes identify a release assembly issue for review. External inventory files never become inputs to the ZIP.
