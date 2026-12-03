BeforeAll {
    . "$PSScriptRoot/../src/Configuration.ps1"
    . "$PSScriptRoot/../src/Workspace.ps1"
    . "$PSScriptRoot/../src/Artifacts.ps1"
    $buildScript = (Get-Item -LiteralPath "$PSScriptRoot/../Build-RockThirdPartyPlugins.ps1").FullName
    $pwsh = (Get-Process -Id $PID).Path

    function Write-FixtureArchive {
        param([string] $Name, [string] $Text)

        $package = Join-Path $source $Name
        $archive = [IO.Compression.ZipFile]::Open($package, 'Create')
        try {
            foreach ($entryName in 'content/Plugins/example.txt', 'content/Bin/example.dll',
                'install/.version', 'uninstall/.version', 'uninstall/deletefile.lst', 'uninstall/nested/cleanup.txt') {
                $entry = $archive.CreateEntry($entryName)
                $writer = [IO.StreamWriter]::new($entry.Open())
                try { $writer.Write($Text) } finally { $writer.Dispose() }
            }
        } finally {
            $archive.Dispose()
        }
        return @{
            id = [IO.Path]::GetFileNameWithoutExtension($Name); name = $Name; enabled = $true
            desiredVersion = '1'; chainEvidence = 'Synthetic test fixture'
            packages = @(@{ file = $Name; versionLabel = '1'; sha256 = (Get-FileHash -LiteralPath $package).Hash })
        }
    }

    function Write-FixtureInventory($Plugins) {
        @{ schemaVersion = 1; plugins = @($Plugins) } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $inventory
    }

    function Start-FixtureBuild([string] $Destination, [string[]] $Extra = @()) {
        $start = [Diagnostics.ProcessStartInfo]::new($pwsh)
        $start.UseShellExecute = $false
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        foreach ($arg in @('-NoProfile', '-NonInteractive', '-File', $buildScript,
            '-ManifestPath', $inventory, '-ConflictResolutionsPath', $approvals,
            '-PackageSource', $source, '-WorkDirectory', $work,
            '-OutputDirectory', $Destination) + $Extra) {
            $start.ArgumentList.Add($arg)
        }
        return [Diagnostics.Process]::Start($start)
    }

    function Complete-FixtureBuild($Process) {
        try {
            $stdout = $Process.StandardOutput.ReadToEndAsync()
            $stderr = $Process.StandardError.ReadToEndAsync()
            if (-not $Process.WaitForExit(30000)) {
                $Process.Kill($true)
                throw 'Synthetic build exceeded its test timeout.'
            }
            return @{ Code = $Process.ExitCode; Output = $stdout.Result; Error = $stderr.Result }
        } finally {
            $Process.Dispose()
        }
    }
}

Describe 'Calendar-based bundle versions' {
    It 'accepts <Version>' -ForEach @(
        @{ Version = '2026.12.03.1' }
        @{ Version = '2024.02.29.12' }
    ) {
        { Assert-ArtifactVersion $Version } | Should -Not -Throw
    }

    It 'rejects <Version>' -ForEach @(
        @{ Version = '1.0.1' }
        @{ Version = '2026.12.03.1-rc.1' }
        @{ Version = '2026.12.03.1+build' }
        @{ Version = '2026.12.3.1' }
        @{ Version = '2026.2.03.1' }
        @{ Version = '2026.12.03.01' }
        @{ Version = '2026.12.03.0' }
        @{ Version = '2026.12.03.-1' }
        @{ Version = '2025.02.29.1' }
        @{ Version = '2026.04.31.1' }
        @{ Version = '2026.13.01.1' }
        @{ Version = '0000.12.03.1' }
    ) {
        { Assert-ArtifactVersion $Version } | Should -Throw '*YYYY.MM.DD.N*'
    }
}

Describe 'Noninteractive packaging command' {
    BeforeEach {
        $fixture = New-BuildWorkspace $TestDrive
        $source = [IO.Directory]::CreateDirectory((Join-Path $fixture 'source')).FullName
        $work = [IO.Directory]::CreateDirectory((Join-Path $fixture 'work')).FullName
        $output = Join-Path $fixture 'output'
        $inventory = Join-Path $fixture 'plugins.json'
        $approvals = Join-Path $fixture 'conflict-resolutions.json'
        '{"schemaVersion":1,"resolutions":[]}' | Set-Content -LiteralPath $approvals
        $version = '2026.12.03.1'
        $bundle = Join-Path $output $version
        $prefix = Join-Path $bundle "RockThirdPartyPlugins.$version"
        $plugin = Write-FixtureArchive 'first.plugin' 'first'
        Write-FixtureInventory @($plugin)
    }

    It 'supports validation-only with a retained report and no ZIP' {
        $result = Complete-FixtureBuild (Start-FixtureBuild $output @('-ValidateOnly'))
        $result.Code | Should -Be 0 -Because $result.Error
        @(Get-ChildItem -LiteralPath $output -Recurse -Filter '*.zip').Count | Should -Be 0
        @(Get-ChildItem -LiteralPath $work -Force).Count | Should -Be 0
        $report = Get-ChildItem -LiteralPath (Join-Path $output 'reports') | Get-Content -Raw | ConvertFrom-Json
        $report.Status | Should -Be 'Validated'
    }

    It 'finds root configuration and uses tool-local output from another working directory' {
        $repository = Join-Path $fixture 'checkout'
        $packager = [IO.Directory]::CreateDirectory((Join-Path $repository 'tools/third-party-plugin-packager')).FullName
        $originalPackager = Split-Path -Parent $buildScript
        Copy-Item -LiteralPath $buildScript, "$originalPackager/src", "$originalPackager/schemas" -Destination $packager -Recurse
        Copy-Item -LiteralPath $inventory -Destination (Join-Path $repository 'plugins.json')
        Copy-Item -LiteralPath $approvals -Destination (Join-Path $repository 'conflict-resolutions.json')

        $entryPoint = Join-Path $packager 'Build-RockThirdPartyPlugins.ps1'
        Push-Location -LiteralPath $fixture
        try {
            $log = & $pwsh -NoProfile -NonInteractive -File $entryPoint -PackageSource $source -WorkDirectory $work -Version $version 2>&1
            $LASTEXITCODE | Should -Be 0 -Because ($log -join [Environment]::NewLine)
        } finally {
            Pop-Location
        }
        $builtManifest = Join-Path $packager "artifacts/$version/RockThirdPartyPlugins.$version.manifest.json"
        (Read-SchemaConfiguration $builtManifest 'artifact-manifest').Plugins[0].Id | Should -Be 'first'
    }

    It 'retains conflict reports and exits nonzero without publishing a ZIP' {
        $other = Write-FixtureArchive 'second.plugin' 'different'
        Write-FixtureInventory @($plugin, $other)
        $result = Complete-FixtureBuild (Start-FixtureBuild $output @('-Version', $version))
        $result.Code | Should -Be 1
        $result.Output | Should -Match 'Unresolved conflict at'
        $result.Error | Should -Match '2 unresolved'
        Test-Path -LiteralPath $bundle | Should -BeFalse
        $report = Get-ChildItem -LiteralPath (Join-Path $output 'reports') | Get-Content -Raw | ConvertFrom-Json
        @($report.Diagnostics | Where-Object Kind -eq UnresolvedConflict).Count | Should -Be 2
    }

    It 'emits a deterministic website-root ZIP with only deployable content and with a valid manifest and checksum' {
        $result = Complete-FixtureBuild (Start-FixtureBuild $output @('-Version', $version))
        $result.Code | Should -Be 0 -Because $result.Error
        $rebuildOutput = Join-Path $fixture 'rebuild'
        $rebuild = Complete-FixtureBuild (Start-FixtureBuild $rebuildOutput @('-Version', $version))
        $rebuild.Code | Should -Be 0 -Because $rebuild.Error
        $digest = (Get-FileHash -LiteralPath "$prefix.zip").Hash
        $digest | Should -Be (Get-FileHash -LiteralPath (Join-Path $rebuildOutput "$version/RockThirdPartyPlugins.$version.zip")).Hash
        Get-Content -LiteralPath "$prefix.sha256" | Should -Be "$digest  RockThirdPartyPlugins.$version.zip"

        $manifest = Read-SchemaConfiguration "$prefix.manifest.json" 'artifact-manifest'
        $manifest.ArtifactVersion | Should -BeExactly $version
        $manifest.Tool.Inputs.Path | Should -Contain 'tools/third-party-plugin-packager/Build-RockThirdPartyPlugins.ps1'
        $manifest.Files.Count | Should -Be 2
        $manifest.Plugins[0].Packages[0].Sha256 | Should -Be $plugin.packages[0].sha256
        $archive = [IO.Compression.ZipFile]::OpenRead("$prefix.zip")
        try {
            $archive.Entries.FullName -join ',' | Should -Be 'Bin/example.dll,Plugins/example.txt'
            foreach ($entry in $archive.Entries) {
                $entry.LastWriteTime.Year | Should -Be 2000
                $stream = $entry.Open()
                try {
                    $expected = ($manifest.Files | Where-Object Path -eq $entry.FullName).Sha256
                    (Get-FileHash -InputStream $stream).Hash | Should -Be $expected
                } finally {
                    $stream.Dispose()
                }
            }
        } finally {
            $archive.Dispose()
        }
    }

    It 'rejects an invalid bundle version and leaves no deployment ZIP' {
        $result = Complete-FixtureBuild (Start-FixtureBuild $output @('-Version', '2025.02.29.1'))
        $result.Code | Should -Be 1
        $result.Error | Should -Match 'YYYY\.MM\.DD\.N'
        @(Get-ChildItem -LiteralPath $output -Recurse -Filter '*.zip').Count | Should -Be 0
    }

    It 'requires a version when building a deployment ZIP' {
        $result = Complete-FixtureBuild (Start-FixtureBuild $output)
        $result.Code | Should -Be 1
        $result.Error | Should -Match 'YYYY\.MM\.DD\.N'
    }

    It 'validates an explicitly supplied version in validation-only mode' {
        $result = Complete-FixtureBuild (Start-FixtureBuild $output @('-ValidateOnly', '-Version', '1.0.1'))
        $result.Code | Should -Be 1
        $result.Error | Should -Match 'YYYY\.MM\.DD\.N'
    }

    It 'preserves an exposed version after a different build' {
        $result = Complete-FixtureBuild (Start-FixtureBuild $output @('-Version', $version))
        $result.Code | Should -Be 0 -Because $result.Error
        $digest = (Get-FileHash -LiteralPath "$prefix.zip").Hash
        Write-FixtureInventory @((Write-FixtureArchive 'changed.plugin' 'change'))
        $changed = Complete-FixtureBuild (Start-FixtureBuild $output @('-Version', $version))
        $changed.Code | Should -Be 1
        $changed.Error | Should -Match 'different ZIP bytes'
        (Get-FileHash -LiteralPath "$prefix.zip").Hash | Should -Be $digest
        @(Get-ChildItem -LiteralPath (Join-Path $output '.staging') -Force).Count | Should -Be 0
    }

    It 'publishes only one bundle when identical builds run concurrently' {
        $first = Start-FixtureBuild $output @('-Version', $version)
        $second = Start-FixtureBuild $output @('-Version', $version)
        $firstResult = Complete-FixtureBuild $first
        $secondResult = Complete-FixtureBuild $second
        $firstResult.Code | Should -Be 0 -Because $firstResult.Error
        $secondResult.Code | Should -Be 0 -Because $secondResult.Error
        @(Get-ChildItem -LiteralPath $bundle).Count | Should -Be 4
        $reports = @(Get-ChildItem -LiteralPath (Join-Path $output 'reports') | ForEach-Object {
            Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json
        })
        @($reports | Where-Object { $_.Artifact.Reused }).Count | Should -Be 1
    }

    It 'cleans staging after archive verification fails' {
        $file = Join-Path $fixture 'data.txt'
        Set-Content -LiteralPath $file -Value 'content'
        $files = [System.Collections.Generic.List[object]]::new()
        $files.Add(@{ Path = 'Bin/file.txt'; DataFile = $file; Sha256 = ('a' * 64); Size = (Get-Item -LiteralPath $file).Length })
        { New-PluginArtifact $output $version @{} @{} $files } | Should -Throw '*SHA-256 verification*'
        Test-Path -LiteralPath $bundle | Should -BeFalse
        @(Get-ChildItem -LiteralPath (Join-Path $output '.staging') -Force).Count | Should -Be 0
    }
}
