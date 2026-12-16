#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$DropDirectory,
    [switch]$Publish
)
. "$PSScriptRoot/common.ps1"

if (!$Publish) {
    Write-Host 'Octopus publication is disabled. Use -Publish to upload and create a release.'
    return
}

foreach ($name in @('OCTOPUS_URL', 'OCTOPUS_API_KEY', 'OCTOPUS_SPACE', 'OCTOPUS_PROJECT', 'OCTOPUS_CHANNEL')) {
    if ([string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($name))) {
        throw "Set $name before requesting publication."
    }
}
$octopusUrl = $null
if (![uri]::TryCreate($env:OCTOPUS_URL, [UriKind]::Absolute, [ref]$octopusUrl) -or
    $octopusUrl.Scheme -ne 'https' -or $octopusUrl.UserInfo -or $octopusUrl.Query -or $octopusUrl.Fragment) {
    throw 'OCTOPUS_URL must be an HTTPS server URL without credentials, a query or a fragment.'
}
$octopus = Get-Executable 'octopus'
$drop = (Resolve-Path -LiteralPath $DropDirectory).Path
$manifest = Get-Content -LiteralPath (Join-Path $drop 'manifest.json') -Raw | ConvertFrom-Json
Assert-PackageId $manifest.PackageId
$application = $manifest.ApplicationVersion -split '\.'
if ($manifest.BuildId -notmatch '^[1-9][0-9]*$' -or $application.Count -lt 3 -or
    $manifest.PackageVersion -notmatch '^[0-9]+\.[0-9]+\.(?:[0-9]+\.)?[1-9][0-9]*$') {
    throw 'Publication requires a numeric CI build ID and a stable package version.'
}
$expectedVersion = Get-RockPackageVersion -ApplicationVersion $manifest.ApplicationVersion -BuildId $manifest.BuildId
# Retained packages must be published with the version embedded in their original filename.
$legacyVersion = "$($application[0]).$($application[1]).$($manifest.BuildId)"
if ($manifest.PackageVersion -cne $expectedVersion -and $manifest.PackageVersion -cne $legacyVersion) {
    throw 'Publication requires a numeric CI build ID and a stable package version.'
}
if ($manifest.RockBranch -cne $BuildDefaults.RockBranch -or $manifest.RockRepository -cne $BuildDefaults.RockRepository) {
    throw 'The build manifest does not match the configured deployment source.'
}
foreach ($revision in @($manifest.RockCommit, $manifest.CicdCommit)) {
    if ($revision -notmatch '^[a-f0-9]{40}$') { throw 'The build manifest must record both Git revisions.' }
}
$id = $manifest.PackageId
$version = $manifest.PackageVersion
$filename = "$id.$version.zip"
if ($manifest.PackageFile -cne $filename) { throw 'The build manifest names an unexpected package file.' }
$package = Join-Path $drop $filename
if ((Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash -cne $manifest.PackageSha256) {
    throw 'The package SHA-256 does not match the build manifest.'
}

$buildInfo = [ordered]@{
    BuildEnvironment = 'TeamCity'
    BuildNumber = $manifest.BuildNumber
    BuildUrl = $manifest.BuildUrl
    Branch = $manifest.RockBranch
    VcsType = 'Git'
    VcsRoot = $manifest.RockRepository
    VcsCommitNumber = $manifest.RockCommit
    Commits = @(@{ Id = $manifest.RockCommit; Comment = $manifest.RockCommitSubject })
}
$temp = New-RunDirectory (Join-Path ([IO.Path]::GetTempPath()) "rock-octopus-$([guid]::NewGuid().ToString('N'))")
try {
    $infoPath = Join-Path $temp 'build-information.json'
    $notesPath = Join-Path $temp 'release-notes.md'
    $buildInfo | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $infoPath -Encoding utf8
    @"
Rock application version $($manifest.ApplicationVersion)
Package $filename
TeamCity build $($manifest.BuildNumber) $($manifest.BuildUrl)
Built at $($manifest.BuiltAtUtc)

Rock $($manifest.RockBranch) revision $($manifest.RockCommit)
CI/CD revision $($manifest.CicdCommit)

$($manifest.RockCommitSubject)
"@ | Set-Content -LiteralPath $notesPath -Encoding utf8
    $options = @('--no-prompt', '--space', $env:OCTOPUS_SPACE)
    Write-Host "Uploading immutable package $filename."
    Invoke-Native $octopus (@('package', 'upload', '--package', $package, '--overwrite-mode', 'fail') + $options)
    Write-Host "Uploading build information for $id $version."
    Invoke-Native $octopus (@('build-information', 'upload', '--package-id', $id, '--version', $version,
        '--file', $infoPath, '--overwrite-mode', 'fail') + $options)
    Write-Host "Creating Octopus release $version."
    Invoke-Native $octopus (@('release', 'create', '--project', $env:OCTOPUS_PROJECT, '--channel', $env:OCTOPUS_CHANNEL,
        '--version', $version, '--package', "${id}:$version", '--release-notes-file', $notesPath) + $options)
}
finally {
    Remove-Item -LiteralPath $temp -Recurse -Force
}
