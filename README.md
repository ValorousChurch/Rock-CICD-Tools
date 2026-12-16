# Rock RMS CI/CD

TeamCity builds the core Rock application on DevPC from its own checkouts. The pipeline packages the built `RockWeb` ASP.NET Web Site, retains the ZIP and provenance manifest, and runs the Rock and Obsidian test suites. An optional downstream job publishes the package and creates an Octopus release after both suites pass. Octopus deploys that release automatically to staging and promotes the same package to production manually.

The Rock source is [ValorousChurch/Rock](https://github.com/ValorousChurch/Rock/tree/master) on `master`. Keep the tooling repo on `main`. The build uses the exact revisions TeamCity checks out. It exports the Rock Git tree into a new output directory before restore and compile, so uncommitted local changes and stale build outputs cannot enter the package. Rock needs no CI configuration changes.

## DevPC prerequisites

- TeamCity On-Premises with YAML Pipelines and an authorized self-hosted Windows agent. The checked-in YAML was validated against the published 2026.3 schema.
- Visual Studio 2022 17.14 or later with **ASP.NET and web development**, or Visual Studio Build Tools with **Web development build tools**. Preflight uses `vswhere` to find MSBuild and the .NET Framework 4.7.2 targeting pack. Windows `MSBuild.exe` runs the build and validates the Web Site through the .NET Framework ASP.NET compiler. The agent can run it without signing in to Visual Studio. Install the .NET 9 SDK for the solution’s SDK-style projects. [Visual Studio Build Tools workloads](https://learn.microsoft.com/en-us/visualstudio/install/workload-component-id-vs-build-tools?view=vs-2022#web-development-build-tools)
- Git for Windows, PowerShell 7.2 or later, NuGet CLI 6.14 or later, and Node.js 24 with npm 10, all accessible from the agent account’s PATH. The publishing job also requires the modern `octopus` CLI. The integration was checked against the 2.31.2 command references.
- Run the Windows agent as a dedicated account with read/execute access to the tools and read/write access to its own checkout, temp, and artifact directories. Allow access to the TeamCity server, configured Git and package feeds, and Octopus for publishing. The agent needs no access to staging or production servers. Keep the agent work directory separate from the interactive Visual Studio checkout.
- Use a short agent work path and allow disk space for a Rock source export, per-run dependencies, Visual Studio outputs, and the package. Configure TeamCity artifact retention and reclaim old per-run scratch directories after completed builds. Allow at least 90 minutes for the first clean build before tuning the execution timeout.

## Configure TeamCity

1. Push the tooling repository to its Git host. In TeamCity, create a **Pipeline** from that repository and import the root `.teamcity.yml`. Keep its configuration in the repository and set the default branch to `refs/heads/main`.
2. Create or reuse a TeamCity-managed Git VCS root with external ID `RockSource`. Set its fetch URL to `https://github.com/ValorousChurch/Rock.git`, its default branch to `refs/heads/master`, and its checkout mode to agent-side Git. Add it under **Pipeline Settings → Repository** using that existing root. Keep the main repo on agent-side Git as well so the scripts can read both Git HEADs. Confirm the build job shows `main → cicd` and `RockSource → rock`. If the server assigns a different VCS root ID, use the server’s job YAML to confirm the repository key and update both references in `.teamcity.yml`.
3. Limit each repository’s tracked branches to its own default branch. Remove any broad branch specification and disable pull-request tracking. Under **Auto-Run Pipeline → On New Changes**, enable the VCS trigger for the default branch of each repository. Use the TeamCity Git connection to register webhooks or use polling. If TeamCity exposes a single default-branch filter, scope it to the default branch and verify that a push to Rock `master` queues the pipeline even when tooling `main` is unchanged. Confirm both repos are represented in the run’s Changes view. Use **Run** for an on-demand package.
4. Apply [the parameter example](config/teamcity.parameters.example). Parameters inherited from the TeamCity project are sufficient. Keep `env.ROCK_CI_PUBLISH` absent or `false` until the acceptance run passes. Add `env.OCTOPUS_API_KEY` as a TeamCity **Password** parameter only when publication is ready. If using a pipeline secret, keep only its TeamCity-generated token in YAML. Limit access to parameter overrides and edits to the two trusted branches.
5. Run a clean build and confirm the artifact tab contains the ZIP, `manifest.json`, `Rock.Tests.trx`, and `Obsidian.json`. Compare both SHA values with TeamCity’s checked-out revisions. In a validation pipeline, confirm a test failure blocks `PublishRock` and leaves the ZIP and manifest available for download. Test an independent change in each repository on its configured branch before relying on automatic builds. Secondary-repository trigger behavior and artifact transfer need verification on this TeamCity instance.

The compile and publish jobs are linked by a success dependency. The build step reads TeamCity’s numeric build ID at runtime from `TEAMCITY_BUILD_PROPERTIES_FILE` or `BUILD_URL` and uses it for the per-run scratch directory and package version. The build step clears the previous handoff and stages a new ZIP and manifest in `artifacts/teamcity-drop` after packaging. It then runs `Rock.Tests` against the compiled Release binaries and runs Obsidian Jest with the restored npm dependencies from the same source export. A failed suite or a missing or empty report fails `BuildRock` and blocks `PublishRock`. The failed job publishes the staged package, manifest, and any test reports for review. The publishing job checks the manifest and ZIP hash before contacting Octopus. [TeamCity build parameters](https://www.jetbrains.com/help/teamcity/predefined-build-parameters.html) · [Job settings](https://www.jetbrains.com/help/teamcity/job-settings.html) · [Artifact service messages](https://www.jetbrains.com/help/teamcity/service-messages.html#Publishing+Artifacts+While+Build+is+in+Progress)

The pipeline parameter `env.ROCK_CI_RUN_TESTS` defaults to `true` and runs both suites. Set it to `false` for a package-only TeamCity run. That run retains the ZIP and manifest and skips both the tests and automatic Octopus publishing.

## Build and package locally

Run these commands from the tooling repo on Windows with a separate Rock checkout at the desired commit. Use a fresh output path for every build.

```powershell
.\scripts\invoke-build.ps1 -RockPath ..\RockCI -OutputPath .\artifacts\local-1
```

For separate compile and package steps, retain the output directory from the build.

```powershell
.\scripts\invoke-build.ps1 -RockPath ..\RockCI -OutputPath .\artifacts\local-2 -BuildOnly
.\scripts\package.ps1 -BuildDirectory .\artifacts\local-2
```

The ZIP and manifest appear in the run’s `drop` directory. These commands require no Octopus installation or credentials. Package-only consumes the completed build record and its built Web Site. A completed package directory is immutable. Preserve the artifact or use a fresh build directory to produce a new one.

The package is rooted at the Web Site and retains runtime Web Forms source, migrations, required assemblies, Roslyn, themes, and Obsidian assets. Packaging drops known development metadata and clears the key values in the packaged `web.config`. Only the example connection strings file ships. Octopus supplies the environment’s keys and provisions the runtime connection strings file before IIS starts.

## Version and provenance

`Directory.Build.props` supplies the Rock application version. Package and release versions use `<RockMajor>.<RockMinor>.<TeamCityBuildId>`, for example `19.8.123`. TeamCity’s display build number is recorded independently and the Rock assembly version is left as built by Rock. Local builds use a prerelease version such as `19.8.0-local.e6196064f05b`. Use a package ID dedicated to this TeamCity server in the selected Octopus space so a second server cannot reuse the same number sequence.

The manifest records both Git SHAs, source branch and URL, CI build number and URL, Rock application version, package version, build timestamp, and ZIP SHA-256. Octopus build information uses the Rock commit as the primary VCS revision and attaches its subject. Release notes include both revisions and the build provenance.

## Configure Octopus and enable publication

1. Configure the Octopus project deployment process to use the exact `OCTOPUS_PACKAGE_ID` from the built-in feed. Select an explicit `OCTOPUS_CHANNEL` tied to a lifecycle with **Staging** first and automatic, and **Production** next and manual. Staging must succeed before the release can progress. Disable any built-in package repository release trigger for this package. The CLI creates the release after package and metadata upload. [Octopus lifecycles](https://octopus.com/docs/releases/lifecycles) · [Package repository triggers](https://octopus.com/docs/deployment-process/releases/automatic-release-creation)
2. Give a dedicated service account space access, `BuiltInFeedPush`, `BuildInformationPush`, and scoped `ReleaseCreate` with the project, channel, and feed view permissions needed by the CLI. Keep deployment permissions with the operators and Octopus lifecycle. Store the API key in TeamCity and never pass it as a command-line argument. [Octopus permissions](https://octopus.com/docs/security/users-and-teams/default-permissions)
3. Have Octopus populate the blank attributes in `web.config` using the deployment process. For a project using Structured Configuration Variables, target `web.config` and use the XPath expressions below as the names of sensitive environment-scoped variables. Preserve existing environment keys used to decrypt persisted Rock data. Validate that the required attributes have values before bringing IIS online. The Azure SignalR access key is needed only where Azure SignalR is configured. Provision `web.ConnectionStrings.config` from environment variables or restore it from protected persistent storage. Configure required environment settings, IIS, preservation of user files and plugins, database backups, migration precautions, health checks, and deployment notifications in Octopus. [Octopus XML attribute replacement](https://octopus.com/docs/projects/steps/configuration-features/structured-configuration-variables-feature/#replacing-attributes)
4. After the clean package passes validation and the lifecycle is confirmed, set `env.ROCK_CI_PUBLISH=true`. Use a separately authorized sandbox Octopus project for the first publishing test. Confirm the release selects the exact uploaded version, staging begins through the lifecycle, and production awaits manual promotion.

| Setting | XPath variable name |
| --- | --- |
| Rock password key | `/configuration/appSettings/add[@key='PasswordKey']/@value` |
| Rock data encryption key | `/configuration/appSettings/add[@key='DataEncryptionKey']/@value` |
| Azure SignalR access key | `/configuration/appSettings/add[@key='AzureSignalRAccessKey']/@value` |
| ASP.NET machine validation key | `/configuration/system.web/machineKey/@validationKey` |
| ASP.NET machine decryption key | `/configuration/system.web/machineKey/@decryptionKey` |

### Publish a successful retained build from TeamCity

Create a classic **Deployment** build configuration named **Publish retained Rock build** in the same TeamCity project as the Rock pipeline. For a project that uses Kotlin DSL, add [the build type](config/PublishRetainedRock.kt) to the project's DSL sources, replace the three placeholder IDs, and register it with `buildType(PublishRetainedRock)`. To configure it in the TeamCity UI, use the settings below. Keep the configuration manual and attach the CI/CD repository on the trusted branch containing the publishing scripts. [TeamCity deployment configurations](https://www.jetbrains.com/help/teamcity/deploy-build.html)

1. Under **Dependencies**, add an **artifact dependency** on the Rock pipeline. Set **Get artifacts from** to **Build with specified build number** and use `select-a-build` as the default. This makes an uncustomized run fail to resolve artifacts. Enable **Clean destination paths before downloading artifacts**. Leave snapshot dependencies empty so TeamCity only downloads existing artifacts. Use these artifact rules for the `RockWeb` package. [TeamCity artifact dependencies](https://www.jetbrains.com/help/teamcity/artifact-dependencies.html)

   ```text
   +:**/manifest.json => retained-rock
   +:**/RockWeb.*.zip => retained-rock
   ```

2. Set `env.ROCK_CI_BUILD_TYPE_ID` to the configuration ID of the **BuildRock** job, which is the `buildTypeId` returned by `/app/rest/builds/id:<job-build-id>`. Set `env.ROCK_CI_TEAMCITY_URL` to `%teamcity.serverUrl%`, `env.ROCK_CI_TEAMCITY_USER` to `%system.teamcity.auth.userId%`, and `env.ROCK_CI_TEAMCITY_PASSWORD` to `%system.teamcity.auth.password%`. The script uses those temporary credentials over HTTPS to verify that **BuildRock** finished successfully. [TeamCity build authentication](https://www.jetbrains.com/help/teamcity/rest/teamcity-rest-api-documentation.html#Authentication)
3. Supply `env.OCTOPUS_URL`, `env.OCTOPUS_SPACE`, `env.OCTOPUS_PROJECT`, and `env.OCTOPUS_CHANNEL` as TeamCity parameters, and `env.OCTOPUS_API_KEY` as a Password parameter. These can be inherited from the project. Add a **Command Line** step with the following command and require a Windows agent.

   ```bat
   pwsh.exe -NoLogo -NoProfile -NonInteractive -File scripts/publish-teamcity-build.ps1 -DropDirectory retained-rock
   ```

To publish, open the menu next to **Deploy**, choose **Run Custom Build → Dependencies**, and pick the successful Rock pipeline run from the artifact dependency dropdown. TeamCity downloads the selected run's ZIP and manifest. The publisher verifies the package hash and creates a release at the original version without recompiling or rerunning tests. The release follows the Octopus lifecycle, including automatic staging when enabled. [Selecting an artifact version in TeamCity](https://teamcity-support.jetbrains.com/hc/en-us/community/posts/9766309204242-Manual-operation-action-on-artifacts-of-a-build)

### Publish a retained build after a test exception

An authorized operator can publish a single retained package when a test failure is confirmed to be a false negative. Open the failed `BuildRock` job, review its test reports, and record the failing test and the reason for the exception in a comment on that TeamCity build. Download its ZIP and `manifest.json` into the same directory. Use the tooling revision recorded in `CicdCommit`, set the Octopus environment variables in the publishing shell, and run the publisher against that directory.

```powershell
.\scripts\publish-release.ps1 -DropDirectory .\downloaded-build-artifacts -Publish
```

The publisher verifies the ZIP hash and creates an Octopus release for that exact package version. This uses the original build and leaves its failed test result in TeamCity. Octopus still applies the channel’s staging and production lifecycle.

A local prerelease cannot be uploaded by this script. Package and build information uploads reject existing versions. If a network error interrupts publication, check which records Octopus accepted before taking action. An authorized operator can complete the missing steps using the existing package after verifying its hash and provenance, or queue a new build with a new ID. [Package upload](https://octopus.com/docs/cli/octopus-package-upload) · [Build information upload](https://octopus.com/docs/cli/octopus-build-information-upload) · [Release creation](https://octopus.com/docs/cli/octopus-release-create)

## Build evidence and upgrading

- [AppVeyor build 62](https://ci.appveyor.com/project/MichaelAllen/rock/builds/55007437) used Node 22, NuGet restore, and Visual Studio’s Release solution build. It collected the populated `RockWeb` tree. Its separate plugin solution, deployment scripts, and legacy staging logic are outside the initial core build.
- [Rock upstream CI](https://raw.githubusercontent.com/SparkDevNetwork/Rock/refs/heads/develop/.github/workflows/ci.yml) uses split C# and frontend jobs, Node 24, and `npm ci`. Rock `master` uses its solution’s Web Site project and six frontend projects. The tooling restores frontend lockfiles then builds the solution once in Release, using Rock’s own copying targets and frontend pre/post-processing. The Web Site project maps to Debug within the Release solution. Packaging sets `compilation debug="false"` in the deployment copy. The inspected `master` revision has no NuGet `packages.lock.json` files.
- For upgrades, check `Rock.sln`, `Directory.Build.props`, `Directory.Build.targets`, package lockfiles, the Web Site configuration, and the frontend project outputs on the new deployment revision. Update [build defaults](config/build.defaults.psd1) and the package assertions with observed changes. Build from a fresh checkout before enabling publication.
- If restore fails, validate the feeds in Rock’s `NuGet.config` and the agent account’s access. Check both `node --version` and `npm --version` under the agent account. npm 11 rejected the styles lockfile over its optional `fsevents` dependency in the macOS check, while npm 10 restored it and built `RockWeb/Styles/styles-v2/core.css`. If critical ZIP files are absent, compare the clean built Web Site against the expected output before changing a package assertion. If a job cannot find its sources, check the repository ID and checkout paths in the generated pipeline YAML.

Run the fixture checks with `pwsh -NoProfile -File tests/smoke.ps1`. They cover package contents, ZIP integrity, key removal from packaged configuration, the opt-in gate, and failure propagation with a fake CLI. A clean Windows build and a TeamCity-to-Octopus acceptance run remain required before rollout.
