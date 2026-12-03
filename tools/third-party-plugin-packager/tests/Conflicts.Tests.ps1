BeforeAll {
    . "$PSScriptRoot/../src/Configuration.ps1"
    . "$PSScriptRoot/../src/Conflicts.ps1"

    function Add-TestSnapshot {
        param([string] $Id, [string] $Version, [System.Collections.IDictionary] $Paths)

        $files = @{}
        foreach ($path in $Paths.Keys) {
            $files[$path] = @{
                Plugin = $Id; PluginVersion = $Version; Path = $path; Sha256 = $Paths[$path]
                DataFile = 'dummy'; Size = 1; Source = "$Id-$Version.plugin"
            }
        }
        $snapshots.Add(@{ Files = $files; Deletions = @() })
    }
}

Describe 'Filesystem ownership and approvals' {
    BeforeEach {
        $snapshots = [System.Collections.Generic.List[object]]::new()
        $diagnostics = [System.Collections.Generic.List[object]]::new()
        $version = '1'
        $shaA = 'a' * 64
        $shaB = 'b' * 64
        $approval = @{
            path = 'Bin/example.dll'; selectedPlugin = 'a'; reason = 'approved'
            candidates = @(@{plugin = 'a'; sha256 = $shaA}, @{plugin = 'b'; sha256 = $shaB})
        }
        $approvals = @{ resolutions = @($approval) }
    }

    It 'deduplicates identical files case-insensitively with both owners' {
        Add-TestSnapshot a 1 @{'Bin/example.dll' = $shaA}
        Add-TestSnapshot b 1 @{'bin/EXAMPLE.dll' = $shaA}
        $merged = Merge-PluginSnapshots $snapshots $approvals $diagnostics
        $merged.Files.Count | Should -Be 1
        $merged.Files[0].Owners.Count | Should -Be 2
        $merged.Unresolved | Should -Be 0
        @($diagnostics | Where-Object Kind -eq ObsoleteResolution).Count | Should -Be 1
    }

    It 'reuses saved approvals across version-only changes' {
        Add-TestSnapshot b 10 @{'bin/EXAMPLE.dll' = $shaB}
        Add-TestSnapshot a 20 @{'Bin/example.dll' = $shaA}
        $merged = Merge-PluginSnapshots $snapshots $approvals $diagnostics
        $merged.Files[0].SelectedPlugin | Should -Be 'a'
        $merged.Unresolved | Should -Be 0
    }

    It 'requires review for changed <Owner> hash' -ForEach @(@{Owner='a'}, @{Owner='b'}) {
        $hashA = $shaA
        $hashB = $shaB
        if ($Owner -eq 'a') { $hashA = 'c' * 64 } else { $hashB = 'c' * 64 }
        Add-TestSnapshot a 1 @{'Bin/example.dll' = $hashA}
        Add-TestSnapshot b 1 @{'Bin/example.dll' = $hashB}
        $merged = Merge-PluginSnapshots $snapshots $approvals $diagnostics
        $merged.Unresolved | Should -Be 1
        ($diagnostics | Where-Object Kind -eq UnresolvedConflict).Reason | Should -BeLike "*changed for '$Owner'*"
    }

    It 'requires review after an additional owner joins' {
        Add-TestSnapshot a 1 @{'Bin/example.dll' = $shaA}
        Add-TestSnapshot b 1 @{'Bin/example.dll' = $shaB}
        Add-TestSnapshot c 1 @{'Bin/example.dll' = $shaB}
        (Merge-PluginSnapshots $snapshots $approvals $diagnostics).Unresolved | Should -Be 1
        ($diagnostics | Where-Object Kind -eq UnresolvedConflict).Reason | Should -BeLike '*set of participating owners changed*'
    }

    It 'does not pick a replacement when a conflict remains without the winner' {
        Add-TestSnapshot b 1 @{'Bin/example.dll' = $shaB}
        Add-TestSnapshot c 1 @{'Bin/example.dll' = $shaA}
        $merged = Merge-PluginSnapshots $snapshots $approvals $diagnostics
        $merged.Files.Count | Should -Be 0
        ($diagnostics | Where-Object Kind -eq UnresolvedConflict).Reason | Should -BeLike '*selected owner is no longer present*'
    }

    It 'suggests review entries for every unresolved path' {
        Add-TestSnapshot a 1 @{'Bin/example.dll' = $shaA; 'Plugins/other' = $shaA}
        Add-TestSnapshot b 1 @{'Bin/example.dll' = $shaB; 'Plugins/other' = $shaB}
        $merged = Merge-PluginSnapshots $snapshots @{ resolutions = @() } $diagnostics
        $merged.Unresolved | Should -Be 2
        foreach ($diagnostic in $diagnostics) {
            $diagnostic.Candidates.Count | Should -Be 2
            $diagnostic.SuggestedResolution.selectedPlugin | Should -Be ''
        }
    }

    It 'reports both equivalent and different optional external overlaps' {
        Add-TestSnapshot a 1 @{'Bin/example.dll' = $shaA; 'Plugins/other' = $shaA}
        $merged = Merge-PluginSnapshots $snapshots @{ resolutions = @() } $diagnostics
        $path = Join-Path $TestDrive 'external.json'
        @{
            schemaVersion = 1
            files = @(
                @{path='bin\example.dll'; sha256=$shaA; owner='Core'}
                @{path='Plugins/other'; sha256=$shaB; owner='Core'}
                @{path='Plugins/external'; sha256=$shaA; owner='Core'}
            )
        } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $path
        Compare-ExternalInventory $path 'Rock core' $merged.Files $snapshots $diagnostics
        @($diagnostics | Where-Object Kind -eq ExternalOverlap).Count | Should -Be 2
        ($diagnostics | Where-Object Path -eq 'Bin/example.dll').Identical | Should -BeTrue
        ($diagnostics | Where-Object Path -eq 'Plugins/other').Identical | Should -BeFalse
        $merged.Files.Count | Should -Be 2
    }
}
