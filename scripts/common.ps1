Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$ToolsRoot = Split-Path -Parent $PSScriptRoot
$BuildDefaults = Import-PowerShellDataFile (Join-Path $ToolsRoot 'config/build.defaults.psd1')

function Get-Executable {
    param([string]$Name)
    $command = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (!$command) { throw "Install $Name and make it available on PATH for the build account." }
    $command.Source
}

function Invoke-Native {
    param([string]$Executable, [string[]]$Arguments)
    & $Executable @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$(Split-Path -Leaf $Executable) exited with code $LASTEXITCODE."
    }
}

function New-RunDirectory {
    param([string]$Path)
    $fullPath = [IO.Path]::GetFullPath($Path)
    New-Item -ItemType Directory -Path (Split-Path -Parent $fullPath) -Force | Out-Null
    # New-Item without -Force fails if a build already owns this path.
    (New-Item -ItemType Directory -Path $fullPath).FullName
}

function Get-RockVersion {
    param([string]$SourcePath)
    [xml]$props = Get-Content -LiteralPath (Join-Path $SourcePath 'Directory.Build.props') -Raw
    $versions = @($props.SelectNodes("/*[local-name()='Project']/*[local-name()='PropertyGroup']/*[local-name()='Version']"))
    if ($versions.Count -ne 1 -or $versions[0].InnerText -notmatch '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-[0-9A-Za-z.-]+)?$') {
        throw 'Expected one literal Rock application version in Directory.Build.props.'
    }
    $versions[0].InnerText
}

function Get-RockPackageVersion {
    param([string]$ApplicationVersion, [string]$BuildId, [string]$RockCommit)
    $versionCore = ($ApplicationVersion -split '-', 2)[0]
    if ($BuildId) { return "$versionCore.$BuildId" }
    "$versionCore-local.$($RockCommit.Substring(0, 12))"
}

function Assert-PackageId {
    param([string]$PackageId)
    if ($PackageId -notmatch '^[a-zA-Z0-9]+(?:[._-][a-zA-Z0-9]+)*$' -or $PackageId.Length -gt 100) {
        throw 'Use an Octopus package ID of up to 100 characters with letters, digits and single dot, dash or underscore separators.'
    }
}
