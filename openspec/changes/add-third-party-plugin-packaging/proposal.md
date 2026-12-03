# Proposal

## Why

Clean, versioned IIS deployments will no longer inherit files installed by Rock's plugin manager. An independently versioned third-party plugin overlay lets Octopus assemble a complete website and promote the same release from staging to production.

## What Changes

- Add a noninteractive Windows PowerShell 7 command that validates and replays one ordered package list per plugin from an immutable archive on each run.
- Verify Rock's installer behavior before selecting package formats or finalizing the inventory schema.
- Track file ownership and use Git-managed approvals to resolve content conflicts. Optionally compare against supplied Rock core and custom-plugin inventories.
- Produce a website-root ZIP with an independent `YYYY.MM.DD.N` bundle version, integrity and ownership metadata, and durable diagnostics. Support validation without creating a deployment ZIP. Packaging tool releases use SemVer.
- Document local and TeamCity operation, archive maintenance, and staging validation.

## Capabilities

### New Capabilities

- `plugin-reconstruction` covers inventory, source verification, and replay of Rock filesystem operations.
- `plugin-file-conflicts` covers ownership, deduplication, approvals, and optional external overlap checks.
- `plugin-deployment-artifact` covers the build command, the deployment ZIP, and audit and integrity outputs.

### Modified Capabilities

## Impact

The command, source, schemas, tests, and packager documentation live in `tools/third-party-plugin-packager/`. The public repository includes fictional inventory and approval examples. The real inventory and conflict approvals live in a private deployment repository, and original packages live in a backed-up private archive. TeamCity can invoke the command with those private inputs and retain outputs privately. Octopus publication, deployment assembly, IIS activation, and Rock database operations remain with the release process. Rock core and custom plugin builds are independent inputs to that process.
