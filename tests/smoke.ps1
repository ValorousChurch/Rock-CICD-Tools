#requires -Version 7.2
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. "$root/scripts/common.ps1"

function Assert-Throws {
    param([scriptblock]$Action, [string]$Message)
    try { & $Action } catch {
        if ($_.Exception.Message -notlike "*$Message*") { throw }
        return
    }
    throw "Expected failure containing: $Message"
}

$originalEnvironment = @{}
foreach ($name in @('PATH', 'OCTOPUS_URL', 'OCTOPUS_API_KEY', 'OCTOPUS_SPACE', 'OCTOPUS_PROJECT',
    'OCTOPUS_CHANNEL', 'ROCK_TEST_OCTOPUS_LOG', 'ROCK_TEST_OCTOPUS_FAIL',
    'TEAMCITY_BUILD_PROPERTIES_FILE', 'BUILD_URL', 'ROCK_CI_SOURCE_BRANCH', 'ROCK_CI_RUN_TESTS')) {
    $originalEnvironment[$name] = [Environment]::GetEnvironmentVariable($name)
}
$temp = Join-Path ([IO.Path]::GetTempPath()) "rock-test-$([guid]::NewGuid().ToString('N'))"
try {
    $run = New-RunDirectory $temp
    Assert-Throws { New-RunDirectory $temp } 'already exists'
    $source = Join-Path $run 'source'
    $web = Join-Path $source 'RockWeb'
    $files = @(
        'Default.aspx', 'Global.asax', 'App_Code/Global.asax.cs',
        'web.ConnectionStrings.config.example', 'web.ConnectionStrings.config', 'Bin/Rock.dll',
        'Bin/Rock.Blocks.dll', 'Bin/Rock.Migrations.dll', 'Bin/Rock.WebStartup.dll',
        'Bin/Rock.Version.dll', 'Bin/Newtonsoft.Json.dll', 'Bin/EntityFramework.dll',
        'Bin/roslyn/csc.exe', 'Bin/Rock.pdb', 'Bin/Rock.dll.refresh',
        'Obsidian/obsidian-core.js', 'Obsidian/obsidian-vendor.js', 'Obsidian/obsidian-vendor.min.css',
        'Obsidian/Utility.js', 'Obsidian/Blocks/block.js', 'Obsidian/Reporting/report.js',
        'Scripts/Rock/realtime.js', 'Scripts/Rock/Monaco/monaco.js',
        'Scripts/Rock/UI/structuredcontenteditor/editor.js', 'Styles/styles-v2/core.css',
        'Themes/Rock/Assets/logo.svg', 'App_Data/Avatar/default.svg'
    )
    foreach ($file in $files) {
        $path = Join-Path $web $file
        [IO.Directory]::CreateDirectory((Split-Path -Parent $path)) | Out-Null
        Set-Content -LiteralPath $path -Value 'fixture'
    }
    '<Project xmlns="http://schemas.microsoft.com/developer/msbuild/2003"><PropertyGroup><Version>19.8.1</Version></PropertyGroup></Project>' |
        Set-Content -LiteralPath (Join-Path $source 'Directory.Build.props')
    if ((Get-RockVersion $source) -cne '19.8.1') { throw 'Application version was not read from MSBuild metadata.' }
    if ((Get-RockPackageVersion -ApplicationVersion '19.9.0' -BuildId '42') -cne '19.9.0.42' -or
        (Get-RockPackageVersion -ApplicationVersion '19.8.1-beta.2' -RockCommit ('a' * 40)) -cne '19.8.1-local.aaaaaaaaaaaa') {
        throw 'Package version did not preserve the Rock patch version.'
    }
    @'
<configuration>
  <connectionStrings configSource="web.ConnectionStrings.config" />
  <appSettings>
    <add key="PasswordKey" value="fixture-secret" />
    <add key="DataEncryptionKey" value="fixture-secret" />
    <add key="AzureSignalRAccessKey" value="fixture-secret" />
  </appSettings>
  <system.web>
    <compilation debug="true" />
    <machineKey validationKey="fixture-secret" decryptionKey="fixture-secret" />
  </system.web>
</configuration>
'@ | Set-Content -LiteralPath (Join-Path $web 'web.config')
    @{
        RockRepository = $BuildDefaults.RockRepository
        RockBranch = $BuildDefaults.RockBranch
        RockCommit = 'a' * 40
        RockCommitSubject = 'Test Rock change'
        CicdCommit = 'b' * 40
        ApplicationVersion = '19.8.1'
        PackageId = 'RockWeb'
        PackageVersion = '19.8.1.123'
        BuildId = '123'
        BuildNumber = '42'
        BuildUrl = 'https://teamcity.example.com/viewLog.html?buildId=123'
        BuiltAtUtc = '2026-12-16T12:00:00Z'
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'build.json')

    $packageScript = Join-Path $root 'scripts/package.ps1'
    $migration = Join-Path $web 'Bin/Rock.Migrations.dll'
    Remove-Item -LiteralPath $migration
    Assert-Throws { & $packageScript -BuildDirectory $run } 'Bin/Rock.Migrations.dll'
    if (Test-Path (Join-Path $run 'drop')) { throw 'Failed packaging left a publishable drop.' }
    Set-Content -LiteralPath $migration -Value 'fixture'
    & $packageScript -BuildDirectory $run
    Assert-Throws { & $packageScript -BuildDirectory $run } 'already has a packaged output'

    $drop = Join-Path $run 'drop'
    $zipPath = Join-Path $drop 'RockWeb.19.8.1.123.zip'
    $zip = [IO.Compression.ZipFile]::OpenRead($zipPath)
    try {
        foreach ($entry in @('Default.aspx', 'Bin/Rock.Migrations.dll', 'Obsidian/Blocks/block.js',
            'Themes/Rock/Assets/logo.svg', 'App_Data/Avatar/default.svg', 'web.ConnectionStrings.config.example')) {
            if (!$zip.GetEntry($entry)) { throw "Expected ZIP entry $entry." }
        }
        foreach ($entry in @('web.ConnectionStrings.config', 'Bin/Rock.pdb', 'Bin/Rock.dll.refresh')) {
            if ($zip.GetEntry($entry)) { throw "Unexpected ZIP entry $entry." }
        }
        $reader = [IO.StreamReader]::new($zip.GetEntry('web.config').Open())
        try { $webConfig = $reader.ReadToEnd() } finally { $reader.Dispose() }
        if ($webConfig -match 'fixture-secret|#\{' -or $webConfig -notmatch 'debug="false"') {
            throw 'The web.config deployment template is incorrect.'
        }
        [xml]$packagedConfig = $webConfig
        $placeholderPaths = @(
            "/configuration/appSettings/add[@key='PasswordKey']/@value"
            "/configuration/appSettings/add[@key='DataEncryptionKey']/@value"
            "/configuration/appSettings/add[@key='AzureSignalRAccessKey']/@value"
            '/configuration/system.web/machineKey/@validationKey'
            '/configuration/system.web/machineKey/@decryptionKey'
        )
        foreach ($path in $placeholderPaths) {
            $attribute = $packagedConfig.SelectSingleNode($path)
            if (!$attribute -or $attribute.Value -cne '') { throw "Expected an empty web.config attribute at $path." }
        }
        if ((Get-Content -LiteralPath (Join-Path $web 'web.config') -Raw) -notmatch 'value="fixture-secret"') {
            throw 'Packaging modified the source web.config.'
        }
    }
    finally {
        $zip.Dispose()
    }

    $publishScript = Join-Path $root 'scripts/publish-release.ps1'
    & $publishScript -DropDirectory $drop

    $fakeBin = New-RunDirectory (Join-Path $run 'bin')
    if ($IsWindows) {
        @'
@echo off
echo %*>>"%ROCK_TEST_OCTOPUS_LOG%"
if "%1"=="%ROCK_TEST_OCTOPUS_FAIL%" exit /b 23
exit /b 0
'@ | Set-Content -LiteralPath (Join-Path $fakeBin 'octopus.cmd')
    }
    else {
        $fake = Join-Path $fakeBin 'octopus'
        @'
#!/bin/sh
printf '%s\n' "$*" >> "$ROCK_TEST_OCTOPUS_LOG"
if [ "$1" = "$ROCK_TEST_OCTOPUS_FAIL" ]; then exit 23; fi
'@ | Set-Content -LiteralPath $fake
        Invoke-Native (Get-Executable 'chmod') @('+x', $fake)
    }
    $env:PATH = $fakeBin + [IO.Path]::PathSeparator + $env:PATH
    $env:ROCK_TEST_OCTOPUS_LOG = Join-Path $run 'commands.log'
    $env:OCTOPUS_URL = 'https://octopus.example.com'
    $env:OCTOPUS_API_KEY = 'fixture-api-key'
    $env:OCTOPUS_SPACE = 'Fixture'
    $env:OCTOPUS_PROJECT = 'Fixture'
    $env:OCTOPUS_CHANNEL = 'Fixture'

    $manifestPath = Join-Path $drop 'manifest.json'
    $originalManifest = Get-Content -LiteralPath $manifestPath -Raw
    $otherBranch = $originalManifest | ConvertFrom-Json
    $otherBranch.RockBranch = 'beta'
    $otherBranch | ConvertTo-Json | Set-Content -LiteralPath $manifestPath
    Assert-Throws { & $publishScript -DropDirectory $drop -Publish } 'does not match the configured deployment source'
    if (Test-Path -LiteralPath $env:ROCK_TEST_OCTOPUS_LOG) { throw 'The CLI ran for a beta build.' }

    $wrongPatch = $originalManifest | ConvertFrom-Json
    $wrongPatch.PackageVersion = '19.8.0.123'
    $wrongPatch | ConvertTo-Json | Set-Content -LiteralPath $manifestPath
    Assert-Throws { & $publishScript -DropDirectory $drop -Publish } 'stable package version'
    if (Test-Path -LiteralPath $env:ROCK_TEST_OCTOPUS_LOG) { throw 'The CLI ran for a package with the wrong patch version.' }
    Set-Content -LiteralPath $manifestPath -Value $originalManifest -NoNewline

    $env:ROCK_TEST_OCTOPUS_FAIL = 'package'
    Assert-Throws { & $publishScript -DropDirectory $drop -Publish } 'exited with code 23'
    if (@(Get-Content $env:ROCK_TEST_OCTOPUS_LOG).Count -ne 1) { throw 'Publication continued after the upload failed.' }

    $env:ROCK_TEST_OCTOPUS_FAIL = 'build-information'
    Clear-Content -LiteralPath $env:ROCK_TEST_OCTOPUS_LOG
    Assert-Throws { & $publishScript -DropDirectory $drop -Publish } 'exited with code 23'
    if (@(Get-Content $env:ROCK_TEST_OCTOPUS_LOG).Count -ne 2) { throw 'Release creation ran after build information failed.' }

    $env:ROCK_TEST_OCTOPUS_FAIL = ''
    Clear-Content -LiteralPath $env:ROCK_TEST_OCTOPUS_LOG
    $retainedPublisher = Join-Path $root 'scripts/publish-teamcity-build.ps1'
    & $retainedPublisher -DropDirectory $run
    $commands = @(Get-Content $env:ROCK_TEST_OCTOPUS_LOG)
    if ($commands.Count -ne 3 -or $commands[0] -notmatch '^package upload .*--overwrite-mode fail' -or
        $commands[1] -notmatch '^build-information upload .*--version 19\.8\.1\.123 ' -or
        $commands[2] -notmatch '^release create .*--version 19\.8\.1\.123 --package RockWeb:19\.8\.1\.123 ' -or
        ($commands -join ' ') -match 'fixture-api-key|release deploy') { throw 'Unexpected Octopus command sequence.' }

    Clear-Content -LiteralPath $env:ROCK_TEST_OCTOPUS_LOG
    $legacyDrop = New-RunDirectory (Join-Path $run 'legacy-drop')
    $legacyManifest = $originalManifest | ConvertFrom-Json
    $legacyManifest.PackageVersion = '19.8.123'
    $legacyManifest.PackageFile = 'RockWeb.19.8.123.zip'
    $legacyZip = Join-Path $legacyDrop $legacyManifest.PackageFile
    Copy-Item -LiteralPath $zipPath -Destination $legacyZip
    $legacyManifest | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $legacyDrop 'manifest.json')
    & $retainedPublisher -DropDirectory $legacyDrop
    $commands = @(Get-Content $env:ROCK_TEST_OCTOPUS_LOG)
    if ($commands.Count -ne 3 -or $commands[2] -notmatch '^release create .*--version 19\.8\.123 --package RockWeb:19\.8\.123 ') {
        throw 'The retained package did not publish under its original version.'
    }

    Clear-Content -LiteralPath $env:ROCK_TEST_OCTOPUS_LOG
    Add-Content -LiteralPath $zipPath -Value 'tamper'
    Assert-Throws { & $retainedPublisher -DropDirectory $drop } 'SHA-256'
    if (Get-Content $env:ROCK_TEST_OCTOPUS_LOG) { throw 'The CLI ran with a corrupt package.' }

    $checkout = New-RunDirectory (Join-Path $run 'teamcity-checkout')
    $fixtureScripts = New-RunDirectory (Join-Path $checkout 'cicd/scripts')
    Copy-Item -LiteralPath (Join-Path $root 'scripts/invoke-teamcity-build.ps1') -Destination $fixtureScripts
    @'
param($RockPath, $OutputPath, $BuildId, $RockBranch)
if ($BuildId -eq '103') { throw 'Fixture compilation failed.' }
$drop = Join-Path $OutputPath 'drop'
[IO.Directory]::CreateDirectory($drop) | Out-Null
@{ BuildId = $BuildId; RockPath = $RockPath; RockBranch = $RockBranch } | ConvertTo-Json |
    Set-Content -LiteralPath (Join-Path $drop 'manifest.json')
Set-Content -LiteralPath (Join-Path $drop "RockWeb.19.8.1.$BuildId.zip") -Value "fixture package $BuildId"
'@ | Set-Content -LiteralPath (Join-Path $fixtureScripts 'invoke-build.ps1')
    @'
param($BuildDirectory, $ResultsDirectory)
if (!(Test-Path -LiteralPath (Join-Path (Split-Path -Parent $ResultsDirectory) 'manifest.json'))) {
    throw 'Fixture tests started before the package was staged.'
}
[IO.Directory]::CreateDirectory($ResultsDirectory) | Out-Null
Set-Content -LiteralPath (Join-Path $ResultsDirectory 'Rock.Tests.trx') -Value 'fixture report'
Set-Content -LiteralPath (Join-Path $ResultsDirectory 'Obsidian.xml') -Value '<testsuites />'
if ((Split-Path -Leaf $BuildDirectory) -eq '104') { throw 'Fixture test failure.' }
'@ | Set-Content -LiteralPath (Join-Path $fixtureScripts 'invoke-rock-tests.ps1')
    $teamcityScript = Join-Path $fixtureScripts 'invoke-teamcity-build.ps1'
    $env:TEAMCITY_BUILD_PROPERTIES_FILE = Join-Path $checkout 'build.properties'
    $env:ROCK_CI_SOURCE_BRANCH = 'master'
    $env:ROCK_CI_RUN_TESTS = $null
    Push-Location -LiteralPath $checkout
    try {
        Set-Content -LiteralPath $env:TEAMCITY_BUILD_PROPERTIES_FILE -Value 'teamcity.build.id=101'
        $env:BUILD_URL = 'https://teamcity.example.com/viewLog.html?buildId=102&tab=buildLog'
        $messages = @(& $teamcityScript 6>&1 | ForEach-Object { $_.ToString() })
        if ($messages -notcontains "##teamcity[importData type='vstest' path='artifacts/teamcity-drop/test-results/Rock.Tests.trx']" -or
            $messages -notcontains "##teamcity[importData type='junit' path='artifacts/teamcity-drop/test-results/Obsidian.xml']") {
            throw 'The TeamCity job did not request import of both test reports.'
        }
        $sharedManifest = 'artifacts/teamcity-drop/manifest.json'
        $job = Get-Content -LiteralPath $sharedManifest -Raw | ConvertFrom-Json
        if ($job.BuildId -cne '101' -or $job.RockPath -cne 'rock' -or $job.RockBranch -cne 'master') {
            throw 'The TeamCity job did not stage the expected build from the properties file.'
        }
        if (!(Test-Path -LiteralPath 'artifacts/teamcity-drop/test-results/Rock.Tests.trx')) {
            throw 'The default TeamCity build did not run tests.'
        }
        Remove-Item -LiteralPath $env:TEAMCITY_BUILD_PROPERTIES_FILE
        & $teamcityScript
        if ((Get-Content -LiteralPath $sharedManifest -Raw | ConvertFrom-Json).BuildId -cne '102') {
            throw 'The TeamCity job did not replace the handoff using BUILD_URL.'
        }
        $env:BUILD_URL = 'https://teamcity.example.com/buildConfiguration/Rock_BuildRock/103?buildTab=log'
        Assert-Throws { & $teamcityScript } 'Fixture compilation failed'
        if (Test-Path -LiteralPath 'artifacts/teamcity-drop') { throw 'A failed TeamCity build left a stale handoff.' }
        $env:BUILD_URL = 'https://teamcity.example.com/viewLog.html?buildId=104'
        $failedBuildMessages = [Collections.Generic.List[string]]::new()
        Assert-Throws {
            & $teamcityScript 6>&1 | ForEach-Object { $failedBuildMessages.Add($_.ToString()) }
        } 'Fixture test failure'
        if (@($failedBuildMessages -like '##teamcity`[importData*').Count -ne 2) {
            throw 'The failed TeamCity job did not request import of both test reports.'
        }
        foreach ($artifact in @($sharedManifest, 'artifacts/teamcity-drop/RockWeb.19.8.1.104.zip', 'artifacts/teamcity-drop/test-results/Rock.Tests.trx')) {
            if (!(Test-Path -LiteralPath $artifact -PathType Leaf)) { throw "The failed test gate lost $artifact." }
        }
        $env:ROCK_CI_RUN_TESTS = 'false'
        $env:BUILD_URL = 'https://teamcity.example.com/viewLog.html?buildId=105'
        & $teamcityScript
        if (!(Test-Path -LiteralPath 'artifacts/teamcity-drop/RockWeb.19.8.1.105.zip') -or
            !(Test-Path -LiteralPath $sharedManifest) -or (Test-Path -LiteralPath 'artifacts/teamcity-drop/test-results')) {
            throw 'The package-only run did not retain its package and manifest or left test results.'
        }
        $env:ROCK_CI_RUN_TESTS = 'tru'
        Assert-Throws { & $teamcityScript } 'Set ROCK_CI_RUN_TESTS to true or false.'
        $env:ROCK_CI_RUN_TESTS = 'true'
        $env:BUILD_URL = ''
        Assert-Throws { & $teamcityScript } 'did not provide a numeric job build ID'
    }
    finally {
        Pop-Location
    }

    Write-Host 'Rock CI/CD smoke checks passed.'
}
finally {
    foreach ($name in $originalEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $originalEnvironment[$name])
    }
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
