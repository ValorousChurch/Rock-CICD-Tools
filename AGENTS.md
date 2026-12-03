# Repository conventions

## Commit messages

Use [Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/) for new commits. Write subjects as `type(scope): summary`, with an optional scope.

- Use `feat` for new features and `fix` for bug fixes. Use a type that describes other work, such as `docs`, `test`, `ci`, `refactor`, or `chore`.
- Mark breaking changes with `!` after the type or scope, or use a `BREAKING CHANGE: <description>` footer. Describe the compatibility impact and any migration steps in the commit message.

## Release versions

Use [Semantic Versioning 2.0.0](https://semver.org/) for releases. Document the public interface and evaluate compatibility against the previous release.

- Use `0.y.z` for initial development and `1.0.0` for the first stable public interface.
- Increment `MAJOR` for incompatible changes to the stable public interface, `MINOR` for backward-compatible additions or public deprecations, and `PATCH` for backward-compatible bug fixes. Apply the highest required increment. Reset minor and patch to zero after a major increment, and patch to zero after a minor increment.
- Use a prerelease suffix such as `1.2.0-rc.1` when needed. Publish corrections under a new version and treat published versions as immutable.
