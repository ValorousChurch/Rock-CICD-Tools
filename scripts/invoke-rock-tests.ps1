#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BuildDirectory,
    [Parameter(Mandatory)][string]$ResultsDirectory
)
. "$PSScriptRoot/common.ps1"

$build = (Resolve-Path -LiteralPath $BuildDirectory).Path
$source = Join-Path $build 'source'
$results = New-RunDirectory $ResultsDirectory
$env:NUGET_PACKAGES = Join-Path $build 'nuget'
$env:npm_config_cache = Join-Path $build 'npm-cache'
$failures = @()

try {
    Write-Host 'Running Rock.Tests against the Release build.'
    Invoke-Native (Get-Executable 'dotnet.exe') @(
        'test', (Join-Path $source 'Rock.Tests/Rock.Tests.csproj'), '--configuration', 'Release',
        '--no-build', '--no-restore', '--results-directory', $results, '--logger', 'trx;LogFileName=Rock.Tests.trx'
    )
    [xml]$trx = Get-Content -LiteralPath (Join-Path $results 'Rock.Tests.trx') -Raw
    $counters = $trx.SelectSingleNode("/*[local-name()='TestRun']/*[local-name()='ResultSummary']/*[local-name()='Counters']")
    if (!$counters -or [int]$counters.GetAttribute('passed') -lt 1 -or [int]$counters.GetAttribute('failed') -gt 0) {
        throw 'Expected passing tests and zero failures in Rock.Tests.trx.'
    }
}
catch {
    $failures += "Rock.Tests failed: $($_.Exception.Message)"
}

try {
    Write-Host 'Running the Obsidian Jest suite.'
    $jestReport = Join-Path $results 'Obsidian.json'
    Invoke-Native (Get-Executable 'npm.cmd') @(
        '--prefix', (Join-Path $source 'Rock.JavaScript.Obsidian'), 'run', 'test', '--',
        '--ci', '--json', '--outputFile', $jestReport
    )
    $jest = Get-Content -LiteralPath $jestReport -Raw | ConvertFrom-Json
    if (!$jest.success -or $jest.numPassedTests -lt 1) {
        throw 'Expected a successful Jest run with passing tests in Obsidian.json.'
    }
}
catch {
    $failures += "Obsidian failed: $($_.Exception.Message)"
}

if ($failures.Count) { throw ($failures -join "`n") }
