# Design

## Context

`Invoke-PackageReplay` validates archive entries before dispatching them by path. It handles known installation metadata before the fallback that rejects unsupported entries outside `content/`.

## Goals / Non-Goals

Keep path validation ahead of replay and keep marker handling limited to `install/.version` within `install/`. Package identity and version still come from the inventory and source verification.

## Decisions

Reuse the `InstallMetadata` diagnostic and compare the two full paths case-insensitively after separator normalization. Full-path matching keeps other files under `install/` subject to their existing handling.

Record the marker path without opening the file or setting the replay action flag. Copying a deployable file from `content/` sets the replay action flag and satisfies the action check without any migration. Marker contents have no filesystem effect, so a marker alone supplies no recognized install action.

## Uninstall entries

After archive validation and separator normalization, match the top-level `uninstall/` prefix case-insensitively and skip files at every depth. Record their source and path using `InstallMetadata` without reading their contents or counting them as install actions. The prefix includes the slash so `content/uninstall/` still maps to website payload.

## Install delete-list decoding

Decode BOM-marked files using the encoding identified by the marker. For files without a marker, use the configured delete-list code page or the existing default. Use strict decoding so invalid bytes cannot silently change a destination path. Split decoded text on CRLF, LF, or CR, including mixed separators, and accept a final line without a terminator. Pass each path through the existing deletion validation and ownership checks.

## Risks / Trade-offs

Exercise empty and nonempty markers in the same replay fixture. This covers recognition based on path and verifies that the metadata never enters the filesystem snapshot.
