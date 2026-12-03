# Tasks

## 1. Package replay

- [x] 1.1 Recognize the two validated marker paths as installation metadata. Extend `Reconstruction.Tests.ps1` to verify diagnostics, case-insensitive matching, and the existing no-install-action failure for a marker-only package.
- [x] 1.2 Exercise the normal build entry point in `Build.Tests.ps1` with deployable files under `content/`, `install/.version` as the only file under `install/`, and a marker under `uninstall/`. Verify that deployable content appears in the ZIP, the markers are absent, and the package still builds. Run the packager's Pester suite.

## 2. Uninstall tree

- [x] 2.1 Skip every validated file under the top-level `uninstall/` directory during replay. Verify case-insensitive matching, nested paths, preservation of `content/uninstall/`, and rejection of unsafe archive entries.
- [x] 2.2 Build a fixture containing arbitrary nested uninstall files and verify that the ZIP contains only the expected website payload. Run the full packager Pester suite.

## 3. Install delete-list formats

- [x] 3.1 Decode readable delete lists with or without a recognized BOM and split on CRLF, LF, or CR. Verify replay with BOM-marked and unmarked fixtures, mixed separators, an unterminated final line, and undecodable input. Run the full packager Pester suite.
