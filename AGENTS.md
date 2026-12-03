# Repository conventions

## Commit messages

Use [Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/) for new commits. Write subjects as `type(scope): summary`, with an optional scope.

- Use `feat` for new features and `fix` for bug fixes. Use a type that describes other work, such as `docs`, `test`, `ci`, `refactor`, or `chore`.
- Mark breaking changes with `!` after the type or scope, or use a `BREAKING CHANGE: <description>` footer. Describe the compatibility impact and any migration steps in the commit message.

## Packaging tool releases

Use [Semantic Versioning 2.0.0](https://semver.org/) for releases of the packaging tool. Document the public interface and evaluate compatibility against the previous tool release.

- Use `0.y.z` for initial development and `1.0.0` for the first stable public interface.
- Increment `MAJOR` for incompatible changes to the stable public interface, `MINOR` for backward-compatible additions or public deprecations, and `PATCH` for backward-compatible bug fixes. Apply the highest required increment. Reset minor and patch to zero after a major increment, and patch to zero after a minor increment.
- Use a prerelease suffix such as `1.2.0-rc.1` when needed. Publish corrections under a new version and treat published versions as immutable.

## Plugin bundle versions

Use `YYYY.MM.DD.N` for deployment bundles, for example `2026.12.03.1`. Use a valid calendar date with a four-digit year, zero-padded month and day, and a positive daily sequence without leading zeroes. Start the sequence at 1 for each publication date.

TeamCity supplies the version for a new bundle. Preserve the version on rebuilds and promotion. Identical ZIP bytes can reuse a published version, and different ZIP bytes require a new version. The bundle manifest records the versions of the individual plugins.

## Plugin deployment inputs

Keep real plugin inventories and conflict approvals in the private deployment repository. Keep original packages in approved private storage. Commit only fictional inventory and approval examples to this repository.
