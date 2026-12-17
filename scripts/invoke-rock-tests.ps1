#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BuildDirectory,
    [Parameter(Mandatory)][string]$ResultsDirectory
)
. "$PSScriptRoot/common.ps1"

function Write-ObsidianJUnitReport {
    param($Jest, [string]$Project, [string]$Path)

    $writer = [Xml.XmlWriter]::Create($Path)
    try {
        $writer.WriteStartElement('testsuites')
        foreach ($suite in $Jest.testResults) {
            $suiteName = 'Obsidian/' + [IO.Path]::GetRelativePath($Project, $suite.name).Replace('\', '/')
            $writer.WriteStartElement('testsuite')
            $writer.WriteAttributeString('name', $suiteName)
            foreach ($test in $suite.assertionResults) {
                $writer.WriteStartElement('testcase')
                $writer.WriteAttributeString('classname', $suiteName)
                $writer.WriteAttributeString('name', $test.fullName)
                $writer.WriteAttributeString('time', [Xml.XmlConvert]::ToString([double]$test.duration / 1000))
                if ($test.status -eq 'failed') {
                    $details = ($test.failureMessages -join "`n") -replace '\x1B\[[0-?]*[ -/]*[@-~]', ''
                    $writer.WriteElementString('failure', $details)
                }
                elseif ($test.status -ne 'passed') {
                    $writer.WriteElementString('skipped', '')
                }
                $writer.WriteEndElement()
            }
            if ($suite.status -eq 'failed' -and $suite.assertionResults.Count -eq 0) {
                $writer.WriteStartElement('testcase')
                $writer.WriteAttributeString('classname', $suiteName)
                $writer.WriteAttributeString('name', 'Test suite failed to run')
                $writer.WriteElementString('error', ($suite.message -replace '\x1B\[[0-?]*[ -/]*[@-~]', ''))
                $writer.WriteEndElement()
            }
            $writer.WriteEndElement()
        }
        $writer.WriteEndElement()
    }
    finally {
        $writer.Dispose()
    }
}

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
    $obsidian = Join-Path $source 'Rock.JavaScript.Obsidian'
    $jestReport = Join-Path $results 'Obsidian.json'
    $jest = $null
    try {
        Invoke-Native (Get-Executable 'npm.cmd') @(
            '--prefix', $obsidian, 'run', 'test', '--', '--ci', '--json', '--outputFile', $jestReport
        )
    }
    finally {
        if (Test-Path -LiteralPath $jestReport -PathType Leaf) {
            $jest = Get-Content -LiteralPath $jestReport -Raw | ConvertFrom-Json
            Write-ObsidianJUnitReport -Jest $jest -Project $obsidian -Path (Join-Path $results 'Obsidian.xml')
        }
    }
    if (!$jest -or !$jest.success -or $jest.numPassedTests -lt 1) {
        throw 'Expected a successful Jest run with passing tests in Obsidian.json.'
    }
}
catch {
    $failures += "Obsidian failed: $($_.Exception.Message)"
}

if ($failures.Count) { throw ($failures -join "`n") }
