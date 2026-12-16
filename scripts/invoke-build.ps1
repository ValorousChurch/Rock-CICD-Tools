#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$RockPath,
    [Parameter(Mandatory)][string]$OutputPath,
    [ValidatePattern('^[1-9][0-9]*$')][string]$BuildId,
    [string]$BuildNumber = $env:BUILD_NUMBER,
    [string]$BuildUrl = $env:BUILD_URL,
    [string]$RockBranch,
    [string]$PackageId = $env:OCTOPUS_PACKAGE_ID,
    [switch]$BuildOnly
)
. "$PSScriptRoot/common.ps1"
. "$PSScriptRoot/preflight.ps1"

# A package-only build must run without any publication credentials.
Remove-Item Env:OCTOPUS_API_KEY -ErrorAction SilentlyContinue
if (!$PackageId) { $PackageId = $BuildDefaults.PackageId }
Assert-PackageId $PackageId
$rock = (Resolve-Path -LiteralPath $RockPath).Path
$output = [IO.Path]::GetFullPath($OutputPath)
$git = Get-Executable 'git'
$rockHead = Invoke-Native $git @('-C', $rock, 'rev-parse', '--verify', 'HEAD')
$cicdHead = Invoke-Native $git @('-C', $ToolsRoot, 'rev-parse', '--verify', 'HEAD')
$rockTop = Invoke-Native $git @('-C', $rock, 'rev-parse', '--show-toplevel')
if ($rock -ne [IO.Path]::GetFullPath($rockTop)) { throw 'RockPath must point to the root of a Rock Git checkout.' }
if ($output -eq $rock -or $output.StartsWith($rock + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Choose an output path outside the Rock checkout.'
}
if (!$RockBranch) { $RockBranch = Invoke-Native $git @('-C', $rock, 'rev-parse', '--abbrev-ref', 'HEAD') }
if (!$BuildNumber) { $BuildNumber = 'local' }
if (!(Test-Path -LiteralPath (Join-Path $rock 'Rock.sln') -PathType Leaf)) { throw 'Rock.sln is missing from the checkout.' }
$tree = Invoke-Native $git @('-C', $rock, 'ls-tree', '-r', $rockHead)
if ($tree -match '^160000 ') { throw 'This Rock revision uses Git submodules. Review how to include their pinned sources before building it.' }

$tools = Get-WindowsBuildTools
$run = New-RunDirectory $output
$archive = Join-Path $run 'source.zip'
$source = Join-Path $run 'source'
Write-Host "Building Rock $rockHead with CI/CD $cicdHead in $run."
Invoke-Native $git @('-C', $rock, 'archive', '--format=zip', "--output=$archive", $rockHead)
[IO.Compression.ZipFile]::ExtractToDirectory($archive, $source)
Remove-Item -LiteralPath $archive
$applicationVersion = Get-RockVersion $source
$versionParts = $applicationVersion.Split('.')
$prefix = "$($versionParts[0]).$($versionParts[1])"
$version = if ($BuildId) { "$prefix.$BuildId" } else { "$prefix.0-local.$($rockHead.Substring(0, 12))" }

$solution = Join-Path $source 'Rock.sln'
$frontend = @(Select-String -LiteralPath $solution -Pattern '^Project\(.*?", "([^"]+\.esproj)",' |
    ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_.Matches[0].Groups[1].Value) })
if (Compare-Object ($BuildDefaults.FrontendProjects | Sort-Object) ($frontend | Sort-Object)) {
    throw 'The frontend projects in Rock.sln changed. Review config/build.defaults.psd1 and the package validation.'
}

# Keep the restore independent of packages installed by other accounts or builds.
$env:NUGET_PACKAGES = Join-Path $run 'nuget'
$env:NUGET_HTTP_CACHE_PATH = Join-Path $run 'nuget-http'
$env:npm_config_cache = Join-Path $run 'npm-cache'
$env:RestoreLockedMode = 'true'
$env:CI = 'true'
$env:NODE_OPTIONS = '--max-old-space-size=8192'
Push-Location -LiteralPath $source
try {
    Write-Host 'Restoring NuGet dependencies for Rock.sln.'
    Invoke-Native $tools.NuGet @(
        'restore', 'Rock.sln', '-MSBuildPath', (Split-Path -Parent $tools.MSBuild),
        '-ConfigFile', 'NuGet.config', '-NonInteractive', '-Verbosity', 'quiet'
    )
    # RockWeb's Bin/*.refresh files resolve assemblies from the solution's packages directory.
    Write-Host 'Restoring RockWeb packages.config dependencies into the solution packages directory.'
    Invoke-Native $tools.NuGet @(
        'restore', 'RockWeb/packages.config', '-PackagesDirectory', (Join-Path $source 'packages'),
        '-ConfigFile', 'NuGet.config', '-NonInteractive', '-Verbosity', 'quiet'
    )
    foreach ($project in $BuildDefaults.FrontendProjects) {
        Write-Host "Restoring locked npm dependencies for $project."
        Invoke-Native $tools.Npm @('--prefix', $project, 'ci', '--include=dev', '--no-audit', '--no-fund')
        # The Rock .esproj files point NpmInstallCheck to this stamp.
        New-Item -ItemType File -Path (Join-Path $project 'node_modules/.install.stamp') -Force | Out-Null
    }
    Write-Host 'Building the Release solution with MSBuild and validating the ASP.NET Web Site.'
    # The Release solution maps RockWeb to Debug. Command-line MSBuild selects the Web Site configuration separately.
    Invoke-Native $tools.MSBuild @(
        'Rock.sln', '/t:Build', '/p:Configuration=Release', '/p:Platform=Any CPU',
        '/p:AspNetConfiguration=Debug', '/nr:false'
    )
}
finally {
    Pop-Location
}

[ordered]@{
    RockRepository = $BuildDefaults.RockRepository
    RockBranch = $RockBranch
    RockCommit = $rockHead
    RockCommitSubject = (Invoke-Native $git @('-C', $rock, 'log', '-1', '--format=%s', $rockHead))
    CicdCommit = $cicdHead
    ApplicationVersion = $applicationVersion
    PackageId = $PackageId
    PackageVersion = $version
    BuildId = $BuildId
    BuildNumber = $BuildNumber
    BuildUrl = $BuildUrl
    BuiltAtUtc = [DateTimeOffset]::UtcNow.ToString('o')
} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $run 'build.json') -Encoding utf8

if (!$BuildOnly) { & "$PSScriptRoot/package.ps1" -BuildDirectory $run }
