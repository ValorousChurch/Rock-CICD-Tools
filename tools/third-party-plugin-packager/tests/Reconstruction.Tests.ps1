BeforeAll {
    . "$PSScriptRoot/../src/Configuration.ps1"
    . "$PSScriptRoot/../src/Workspace.ps1"
    . "$PSScriptRoot/../src/Reconstruction.ps1"

    function New-ReplayPackage([string] $Name, [System.Collections.IDictionary] $Entries) {
        $path = Join-Path $TestDrive "$([Guid]::NewGuid()).plugin"
        $archive = [IO.Compression.ZipFile]::Open($path, 'Create')
        try {
            foreach ($nameInArchive in $Entries.Keys) {
                $stream = $archive.CreateEntry($nameInArchive).Open()
                try {
                    $bytes = [Text.Encoding]::UTF8.GetBytes($Entries[$nameInArchive])
                    $stream.Write($bytes, 0, $bytes.Length)
                } finally {
                    $stream.Dispose()
                }
            }
        } finally {
            $archive.Dispose()
        }
        return @{ Metadata = @{ file = $Name }; StagedPath = $path }
    }
}

Describe 'Package replay' {
    BeforeEach {
        $work = New-BuildWorkspace $TestDrive
        $diagnostics = [System.Collections.Generic.List[object]]::new()
        $plugin = @{ id = 'first'; desiredVersion = '3.4'; enabled = $true }
        $inventory = @{ plugins = @($plugin) }
        $packages = @{
            first = @(
                (New-ReplayPackage 'base.plugin' @{ 'content/Bin/common.dll' = 'base'; 'content/Plugins/legacy.ascx' = 'legacy'; 'content/Plugins/persist.txt' = 'keep' }),
                (New-ReplayPackage 'update.plugin' @{ 'content/bin/Common.dll' = 'updated'; 'content/Plugins/obsidian.js' = 'new'; 'install/deletefile.lst' = 'Plugins\legacy.ascx' }),
                (New-ReplayPackage 'final.plugin' @{ 'content/Plugins/obsidian.js' = 'final'; 'install/deletefile.lst' = 'Plugins\legacy.ascx' })
            )
        }
    }

    It 'retains untouched files, replacements, and repeated deletion provenance' {
        $result = (Get-ReconstructedPlugins $inventory $packages $work $diagnostics)[0]
        $result.Files.Count | Should -Be 3
        $result.Files.ContainsKey('plugins/legacy.ascx') | Should -BeFalse
        $result.Files['BIN/COMMON.DLL'].Source | Should -Be 'update.plugin'
        $result.Files['Plugins/persist.txt'].Source | Should -Be 'base.plugin'
        $result.Files['Plugins/obsidian.js'].Source | Should -Be 'final.plugin'
        $result.Deletions[0].Removed | Should -BeTrue
        $result.Deletions[1].Removed | Should -BeFalse
    }

    It 'applies exclusions and ignores disabled plugins' {
        $plugin.exclusions = @(@{ path = 'Plugins/persist.txt'; reason = 'reviewed' })
        $inventory.plugins += @{ id = 'second'; enabled = $false }
        $result = Get-ReconstructedPlugins $inventory $packages $work $diagnostics
        $result.Count | Should -Be 1
        $result[0].Files.Count | Should -Be 2
        $result[0].Files.ContainsKey('Plugins/persist.txt') | Should -BeFalse
    }

    It 'blocks a deletion of a path also owned by another plugin' {
        $inventory.plugins += @{ id = 'second'; desiredVersion = '1'; enabled = $true }
        $packages.second = @((New-ReplayPackage 'second.plugin' @{ 'content/Plugins/Legacy.ascx' = 'second' }))
        { Get-ReconstructedPlugins $inventory $packages $work $diagnostics } | Should -Throw '*Cross-owner deletions*'
        @($diagnostics | Where-Object Kind -eq CrossOwnerDeletion).Count | Should -Be 2
    }

    It 'blocks an unknown deletion' {
        $packages.first += New-ReplayPackage 'unknown.plugin' @{ 'install/deletefile.lst' = 'Plugins\other' }
        { Get-ReconstructedPlugins $inventory $packages $work $diagnostics } | Should -Throw '*known plugin-owned file*'
    }

    It 'reports install SQL while retaining only website payload' {
        $packages.first = @((New-ReplayPackage 'sql.plugin' @{ 'install/run.sql' = 'SELECT 1'; 'uninstall/deletefile.lst' = 'Bin/example.txt'; 'content/Bin/example.txt' = 'example' }))
        $result = (Get-ReconstructedPlugins $inventory $packages $work $diagnostics)[0]
        $result.Files.Count | Should -Be 1
        @($diagnostics | Where-Object Kind -eq InstallMetadata).Count | Should -Be 2
    }

    It 'blocks unsupported install actions <Path>' -ForEach @(
        @{Path = 'install/run.ps1'}
        @{Path = 'content/web.config.rock.xdt'}
    ) {
        $packages.first = @((New-ReplayPackage 'unsupported.plugin' @{ $Path = 'untrusted data' }))
        { Get-ReconstructedPlugins $inventory $packages $work $diagnostics } | Should -Throw '*Replay failed*'
    }
}
