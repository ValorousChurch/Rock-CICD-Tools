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
                    $value = $Entries[$nameInArchive]
                    $bytes = $value
                    if ($value -isnot [byte[]]) {
                        $bytes = [Text.Encoding]::UTF8.GetBytes($value)
                    }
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

    It 'replays mixed line endings and an unterminated last line in <Format> delete lists' -ForEach @(
        @{ Format = 'unmarked ASCII'; Encoding = [Text.Encoding]::ASCII }
        @{ Format = 'UTF-8 with BOM'; Encoding = [Text.Encoding]::UTF8 }
        @{ Format = 'UTF-16 LE with BOM'; Encoding = [Text.Encoding]::Unicode }
        @{ Format = 'UTF-16 BE with BOM'; Encoding = [Text.Encoding]::BigEndianUnicode }
        @{ Format = 'UTF-32 LE with BOM'; Encoding = [Text.Encoding]::UTF32 }
        @{ Format = 'UTF-32 BE with BOM'; Encoding = [Text.UTF32Encoding]::new($true, $true) }
    ) {
        $list = "Plugins/one.txt`r`nPlugins/two.txt`nPlugins/three.txt`rPlugins/four.txt"
        $packages.first = @((New-ReplayPackage 'mixed.plugin' @{
            'install/deletefile.lst' = [byte[]] ($Encoding.GetPreamble() + $Encoding.GetBytes($list))
            'content/Plugins/one.txt' = 'one'
            'content/Plugins/two.txt' = 'two'
            'content/Plugins/three.txt' = 'three'
            'content/Plugins/four.txt' = 'four'
            'content/Plugins/keep.txt' = 'keep'
        }))
        $result = (Get-ReconstructedPlugins $inventory $packages $work $diagnostics)[0]
        $result.Files.Keys | Should -BeExactly 'Plugins/keep.txt'
        $result.Deletions.Count | Should -Be 4
    }

    It 'rejects undecodable delete lists with and without a BOM' -ForEach @(
        @{ Bytes = [byte[]] @(0xEF, 0xBB, 0xBF, 0xC3) }
        @{ Bytes = [byte[]] @(0xFF) }
    ) {
        $packages.first += New-ReplayPackage 'invalid.plugin' @{ 'install/deletefile.lst' = $Bytes }
        { Get-ReconstructedPlugins $inventory $packages $work $diagnostics } | Should -Throw '*Unable to translate bytes*'
    }

    It 'reports install SQL while retaining only website payload' {
        $packages.first = @((New-ReplayPackage 'sql.plugin' @{ 'install/run.sql' = 'SELECT 1'; 'uninstall/deletefile.lst' = 'Bin/example.txt'; 'content/Bin/example.txt' = 'example' }))
        $result = (Get-ReconstructedPlugins $inventory $packages $work $diagnostics)[0]
        $result.Files.Count | Should -Be 1
        @($diagnostics | Where-Object Kind -eq InstallMetadata).Count | Should -Be 2
    }

    It 'reports version markers regardless of case and retains the website payload' {
        $packages.first = @((New-ReplayPackage 'markers.plugin' @{
            'Install/.VERSION' = ''
            'Uninstall/.Version' = '3.4'
            'content/Bin/example.txt' = 'example'
        }))
        $result = (Get-ReconstructedPlugins $inventory $packages $work $diagnostics)[0]
        $result.Files.Keys | Should -BeExactly 'Bin/example.txt'
        $markers = @($diagnostics | Where-Object Kind -eq InstallMetadata)
        ($markers.Path | Sort-Object) -join ',' | Should -BeExactly 'Install/.VERSION,Uninstall/.Version'
        $markers.Source | Select-Object -Unique | Should -BeExactly 'markers.plugin'
    }

    It 'requires a recognized install action when a package contains only version markers' {
        $packages.first = @((New-ReplayPackage 'markers.plugin' @{ 'install/.version' = '3.4'; 'uninstall/.version' = '3.4' }))
        { Get-ReconstructedPlugins $inventory $packages $work $diagnostics } | Should -Throw '*No recognized install actions were found*'
        @($diagnostics | Where-Object Kind -eq InstallMetadata).Count | Should -Be 2
    }

    It 'ignores nested uninstall files while retaining website content under the same directory name' {
        $packages.first = @((New-ReplayPackage 'nested.plugin' @{
            'UNINSTALL/nested/remove.ps1' = 'untrusted data'
            'content/uninstall/keep.txt' = 'deployable content'
        }))
        $result = (Get-ReconstructedPlugins $inventory $packages $work $diagnostics)[0]
        $result.Files.Keys | Should -BeExactly 'uninstall/keep.txt'
        ($diagnostics | Where-Object Kind -eq InstallMetadata).Path | Should -BeExactly 'UNINSTALL/nested/remove.ps1'
    }

    It 'rejects an unsafe path under uninstall before replay' {
        $packages.first = @((New-ReplayPackage 'unsafe.plugin' @{
            'uninstall/../outside.txt' = 'untrusted data'
            'content/keep.txt' = 'deployable content'
        }))
        { Get-ReconstructedPlugins $inventory $packages $work $diagnostics } | Should -Throw '*uninstall/../outside.txt*'
        $diagnostics.Count | Should -Be 0
    }

    It 'blocks unsupported install actions <Path>' -ForEach @(
        @{Path = 'install/run.ps1'}
        @{Path = 'content/web.config.rock.xdt'}
    ) {
        $packages.first = @((New-ReplayPackage 'unsupported.plugin' @{ $Path = 'untrusted data' }))
        { Get-ReconstructedPlugins $inventory $packages $work $diagnostics } | Should -Throw '*Replay failed*'
    }
}
