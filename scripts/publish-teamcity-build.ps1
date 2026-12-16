#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$DropDirectory
)

. "$PSScriptRoot/common.ps1"

$drop = (Resolve-Path -LiteralPath $DropDirectory).Path
$manifests = @(Get-ChildItem -LiteralPath $drop -Recurse -File -Filter 'manifest.json')
if ($manifests.Count -ne 1) {
    throw 'Expected exactly one manifest.json from the selected TeamCity artifact dependency.'
}
$manifest = Get-Content -LiteralPath $manifests[0].FullName -Raw | ConvertFrom-Json
$buildId = [string]$manifest.BuildId
if ($buildId -notmatch '\A[1-9][0-9]*\z') {
    throw 'The retained manifest must identify the original TeamCity BuildRock job.'
}
if ([string]::IsNullOrWhiteSpace($env:ROCK_CI_BUILD_TYPE_ID)) {
    throw 'Set ROCK_CI_BUILD_TYPE_ID to the TeamCity configuration ID of the BuildRock job.'
}

$server = $null
if (![uri]::TryCreate($env:ROCK_CI_TEAMCITY_URL, [UriKind]::Absolute, [ref]$server) -or
    $server.Scheme -ne 'https' -or $server.UserInfo -or $server.Query -or $server.Fragment) {
    throw 'The TeamCity server URL must use HTTPS and contain no credentials, query or fragment.'
}
if (!$env:ROCK_CI_TEAMCITY_USER -or !$env:ROCK_CI_TEAMCITY_PASSWORD) {
    throw 'Configure the TeamCity build-level credentials for this job.'
}

$auth = @{
    Authentication = 'Basic'
    Credential = [pscredential]::new($env:ROCK_CI_TEAMCITY_USER,
        (ConvertTo-SecureString $env:ROCK_CI_TEAMCITY_PASSWORD -AsPlainText -Force))
}
$buildEndpoint = "$($server.AbsoluteUri.TrimEnd('/'))/httpAuth/app/rest/builds/id:${buildId}"
$build = Invoke-RestMethod @auth -Uri "${buildEndpoint}?fields=id,buildTypeId,state,status" -Headers @{ Accept = 'application/json' }
if ([string]$build.id -cne $buildId -or $build.buildTypeId -cne $env:ROCK_CI_BUILD_TYPE_ID) {
    throw "TeamCity build $buildId does not identify a job from the configured BuildRock build type."
}
if ($build.state -ne 'finished' -or $build.status -ne 'SUCCESS') {
    throw "TeamCity build $buildId must be finished and successful."
}

Write-Host "Publishing the retained artifacts from TeamCity build $buildId."
& "$PSScriptRoot/publish-release.ps1" -DropDirectory $manifests[0].DirectoryName -Publish
