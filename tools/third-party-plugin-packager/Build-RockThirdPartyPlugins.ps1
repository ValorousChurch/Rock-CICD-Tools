[CmdletBinding()]
param(
    [string] $ManifestPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../plugins.json')),
    [string] $ConflictResolutionsPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../conflict-resolutions.json')),
    [Parameter(Mandatory)][string] $PackageSource,
    [string] $OutputDirectory = (Join-Path $PSScriptRoot 'artifacts'),
    [string] $Version,
    [switch] $ValidateOnly,
    [string] $WorkDirectory = [IO.Path]::GetTempPath(),
    [string] $ReportDirectory,
    [string] $CoreInventoryPath,
    [string] $CustomPluginInventoryPath
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/src/Configuration.ps1"
. "$PSScriptRoot/src/Workspace.ps1"
. "$PSScriptRoot/src/SourcePackages.ps1"
. "$PSScriptRoot/src/Reconstruction.ps1"
. "$PSScriptRoot/src/Conflicts.ps1"
. "$PSScriptRoot/src/Artifacts.ps1"

$diagnostics = [System.Collections.Generic.List[object]]::new()
$report = @{
    SchemaVersion = 1
    StartedAt = [DateTimeOffset]::UtcNow.ToString('o')
    Version = $Version
    ValidateOnly = [bool] $ValidateOnly
    Status = 'Failed'
    Configuration = @{ Inventory = $ManifestPath; ConflictResolutions = $ConflictResolutionsPath; PackageSource = $PackageSource }
    Diagnostics = $diagnostics
}
$exitCode = 1
$workspace = $null
try {
    $OutputDirectory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
    if (-not $ReportDirectory) {
        $ReportDirectory = Join-Path $OutputDirectory 'reports'
    }
    $ReportDirectory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ReportDirectory)
    $reportRoot = [IO.Directory]::CreateDirectory($ReportDirectory).FullName
    $reportPath = Join-Path $reportRoot "build-$([Guid]::NewGuid().ToString('N')).report.json"
    if (-not $ValidateOnly -or $PSBoundParameters.ContainsKey('Version')) {
        Assert-ArtifactVersion $Version
    }
    $workspace = New-BuildWorkspace $WorkDirectory
    $inventoryFile = Join-Path $workspace 'plugins.json'
    $approvalFile = Join-Path $workspace 'conflict-resolutions.json'
    Copy-Item -LiteralPath $ManifestPath -Destination $inventoryFile
    Copy-Item -LiteralPath $ConflictResolutionsPath -Destination $approvalFile
    $inventory = Read-PluginInventory $inventoryFile
    $approvals = Read-ConflictResolutions $approvalFile
    $report.Configuration.RockVersion = if ($inventory.rockVersion) { $inventory.rockVersion } else { '19.8.1' }

    Write-Host "Verifying packages from $PackageSource"
    $verified = Save-VerifiedSourcePackages $PackageSource $inventory $workspace $diagnostics
    Write-Host "Reconstructing $($verified.Count) enabled plugins"
    $snapshots = Get-ReconstructedPlugins $inventory $verified $workspace $diagnostics
    $merged = Merge-PluginSnapshots $snapshots $approvals $diagnostics
    if ($CoreInventoryPath) {
        Compare-ExternalInventory $CoreInventoryPath 'Rock core' $merged.Files $snapshots $diagnostics
    }
    if ($CustomPluginInventoryPath) {
        Compare-ExternalInventory $CustomPluginInventoryPath 'custom plugins' $merged.Files $snapshots $diagnostics
    }
    if ($merged.Unresolved) {
        throw "$($merged.Unresolved) unresolved filesystem conflicts require review."
    }
    $report.FileCount = $merged.Files.Count
    if ($ValidateOnly) {
        $report.Status = 'Validated'
        Write-Host "Validated $($merged.Files.Count) website files."
    } else {
        $repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
        $revision = $null
        if (Get-Command git -CommandType Application -ErrorAction SilentlyContinue) {
            $revision = git -C $repositoryRoot rev-parse --verify HEAD 2>$null
        }
        $sourceFiles = @($PSCommandPath) + @(Get-ChildItem -LiteralPath "$PSScriptRoot/src", "$PSScriptRoot/schemas" -File | Sort-Object FullName | ForEach-Object FullName)
        $implementation = @($sourceFiles | ForEach-Object {
            @{ Path = [IO.Path]::GetRelativePath($repositoryRoot, $_).Replace('\', '/'); Sha256 = (Get-FileHash -LiteralPath $_).Hash.ToLowerInvariant() }
        })
        $manifest = @{
            SchemaVersion = 1; ArtifactVersion = $Version; BuildTimestamp = $report.StartedAt
            RockVersion = $report.Configuration.RockVersion
            Tool = @{ Commit = $revision; Inputs = $implementation }
            InventorySha256 = (Get-FileHash -LiteralPath $inventoryFile).Hash.ToLowerInvariant()
            ConflictResolutionsSha256 = (Get-FileHash -LiteralPath $approvalFile).Hash.ToLowerInvariant()
            Plugins = @($snapshots | ForEach-Object {
                $plugin = $_.Plugin
                @{
                    Id = $plugin.id; Name = $plugin.name; Version = $plugin.desiredVersion
                    Packages = @($verified[$plugin.id] | ForEach-Object {
                        @{ File = $_.Metadata.file; Version = $_.Metadata.versionLabel; Sha256 = $_.Sha256 }
                    })
                }
            })
            Files = @($merged.Files | ForEach-Object {
                @{ Path = $_.Path; Size = $_.Size; Sha256 = $_.Sha256; SelectedPlugin = $_.SelectedPlugin; Owners = $_.Owners }
            })
            Diagnostics = @($diagnostics | Where-Object Kind -NotIn @('DiscoveredArchive', 'VerifiedArchive', 'Added', 'Replaced'))
        }
        $artifact = New-PluginArtifact $OutputDirectory $Version $manifest $report $merged.Files
        $report.Artifact = $artifact
        $report.Status = 'Packaged'
        Write-Host "ZIP: $($artifact.Path)"
        Write-Host "SHA-256: $($artifact.Sha256)"
    }
    $exitCode = 0
} catch {
    $report.Error = $_.Exception.Message
    [Console]::Error.WriteLine($report.Error)
} finally {
    if ($workspace -and [IO.Directory]::Exists($workspace)) {
        try {
            [IO.Directory]::Delete($workspace, $true)
        } catch {
            $diagnostics.Add(@{ Kind = 'CleanupWarning'; Message = $_.Exception.Message })
            Write-Warning "Temporary cleanup failed for '$workspace'."
        }
    }
    foreach ($event in $diagnostics) {
        if ($event.Kind -eq 'UnresolvedConflict') {
            Write-Host "Unresolved conflict at $($event.Path). $($event.Reason)"
            foreach ($candidate in $event.Candidates) {
                Write-Host "  $($candidate.Plugin) $($candidate.Version) [$($candidate.Source)] size=$($candidate.Size) sha256=$($candidate.Sha256) assembly=$($candidate.AssemblyVersion) fileVersion=$($candidate.FileVersion)"
            }
        } else {
            Write-Host "$($event.Kind) $($event.Plugin) $($event.Path) $($event.Source)".TrimEnd()
        }
    }
    if ($reportPath) {
        try {
            Write-JsonFile $reportPath $report
            Write-Host "Build report: $reportPath"
        } catch {
            [Console]::Error.WriteLine("Could not write the run report. $($_.Exception.Message)")
            if ($report.Status -ne 'Packaged') {
                $exitCode = 1
            }
        }
    }
}
exit $exitCode
