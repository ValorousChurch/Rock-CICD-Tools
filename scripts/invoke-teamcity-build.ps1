#requires -Version 7.2
$ErrorActionPreference = 'Stop'

# TeamCity may reuse this job's checkout. Remove the previous handoff before doing any work.
$drop = Join-Path (Get-Location).Path 'artifacts/teamcity-drop'
if (Test-Path -LiteralPath $drop) {
    Remove-Item -LiteralPath $drop -Recurse -Force
}

# Agent build properties become available when the runner starts, and omit the system. prefix.
$buildId = $null
if ($env:TEAMCITY_BUILD_PROPERTIES_FILE -and (Test-Path -LiteralPath $env:TEAMCITY_BUILD_PROPERTIES_FILE -PathType Leaf)) {
    $idProperty = Select-String -LiteralPath $env:TEAMCITY_BUILD_PROPERTIES_FILE -Pattern '^\s*teamcity\.build\.id\s*=\s*([1-9][0-9]*)\s*$' |
        Select-Object -First 1
    if ($idProperty) { $buildId = $idProperty.Matches[0].Groups[1].Value }
}

if (!$buildId -and $env:BUILD_URL) {
    $buildUrl = $null
    if ([uri]::TryCreate($env:BUILD_URL, [UriKind]::Absolute, [ref]$buildUrl)) {
        if ($buildUrl.Query -match '(?:^\?|&)buildId=([1-9][0-9]*)(?:&|$)' -or
            $buildUrl.AbsolutePath -match '/buildConfiguration/[^/]+/([1-9][0-9]*)/?$') {
            $buildId = $Matches[1]
        }
    }
}
if (!$buildId) { throw 'TeamCity did not provide a numeric job build ID in its build properties file or BUILD_URL.' }

$output = Join-Path (Split-Path -Parent $drop) $buildId
& "$PSScriptRoot/invoke-build.ps1" -RockPath rock -OutputPath $output -BuildId $buildId -RockBranch $env:ROCK_CI_SOURCE_BRANCH
[IO.Directory]::Move((Join-Path $output 'drop'), $drop)
