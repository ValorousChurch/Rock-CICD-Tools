function Get-FileCandidateSummary {
    param([object] $File)

    $summary = @{
        Plugin = $File.Plugin; Version = $File.PluginVersion; Source = $File.Source
        Size = $File.Size; Sha256 = $File.Sha256
    }
    if ($File.Path.EndsWith('.dll', [StringComparison]::OrdinalIgnoreCase)) {
        try {
            $summary.AssemblyVersion = [Reflection.AssemblyName]::GetAssemblyName($File.DataFile).Version.ToString()
        } catch {
            # Native libraries and malformed assemblies have no managed assembly version.
        }
        try {
            $version = [Diagnostics.FileVersionInfo]::GetVersionInfo($File.DataFile).FileVersion
            if ($version) {
                $summary.FileVersion = $version
            }
        } catch {
            # File version metadata is optional.
        }
    }
    return $summary
}

function Merge-PluginSnapshots {
    param(
        [System.Collections.Generic.List[object]] $Snapshots,
        [System.Collections.IDictionary] $Approvals,
        [System.Collections.Generic.List[object]] $Diagnostics
    )

    $byPath = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    $byApproval = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($approval in $Approvals.resolutions) {
        $byApproval.Add($approval.path, $approval)
    }
    foreach ($snapshot in $Snapshots) {
        foreach ($file in $snapshot.Files.Values) {
            if (-not $byPath.ContainsKey($file.Path)) {
                $byPath.Add($file.Path, [System.Collections.Generic.List[object]]::new())
            }
            $byPath[$file.Path].Add($file)
        }
    }

    $files = [System.Collections.Generic.List[object]]::new()
    $used = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $unresolved = 0
    $paths = [string[]] $byPath.Keys
    [Array]::Sort($paths, [StringComparer]::OrdinalIgnoreCase)
    foreach ($path in $paths) {
        $parent = $path
        while (($separator = $parent.LastIndexOf('/')) -ge 0) {
            $parent = $parent.Substring(0, $separator)
            if ($byPath.ContainsKey($parent)) {
                $Diagnostics.Add(@{
                    Kind = 'FileDirectoryConflict'; Path = $path; ParentPath = $parent
                    Candidates = @($byPath[$path] | ForEach-Object { Get-FileCandidateSummary $_ })
                    ParentCandidates = @($byPath[$parent] | ForEach-Object { Get-FileCandidateSummary $_ })
                })
                $unresolved++
            }
        }

        $candidates = @($byPath[$path] | Sort-Object -Property Plugin)
        $hashes = @($candidates.Sha256 | Sort-Object -Unique)
        $winner = $candidates[0]
        if ($hashes.Count -gt 1) {
            $approval = $null
            $mismatch = 'No approved resolution.'
            if ($byApproval.TryGetValue($path, [ref] $approval)) {
                [void] $used.Add($path)
                $winner = $candidates | Where-Object Plugin -eq $approval.selectedPlugin | Select-Object -First 1
                $mismatch = $null
                if (-not $winner) {
                    $mismatch = 'The selected owner is no longer present.'
                } elseif (@($approval.candidates | Where-Object { $_.plugin -notin $candidates.Plugin }).Count -or
                    @($candidates | Where-Object { $_.Plugin -notin $approval.candidates.plugin }).Count) {
                    $mismatch = 'The set of participating owners changed.'
                } else {
                    foreach ($candidate in $candidates) {
                        $expected = $approval.candidates | Where-Object plugin -eq $candidate.Plugin
                        if ($candidate.Sha256 -ne $expected.sha256) {
                            $mismatch = "Content hash changed for '$($candidate.Plugin)'."
                            break
                        }
                    }
                }
            }

            $summaries = @($candidates | ForEach-Object { Get-FileCandidateSummary $_ })
            if ($mismatch) {
                $Diagnostics.Add(@{
                    Kind = 'UnresolvedConflict'; Path = $path; Reason = $mismatch
                    Candidates = $summaries; PreviousApproval = $approval
                    SuggestedResolution = @{
                        path = $path; selectedPlugin = ''; reason = ''
                        candidates = @($candidates | ForEach-Object { @{ plugin = $_.Plugin; sha256 = $_.Sha256 } })
                    }
                })
                $unresolved++
                continue
            }
            $Diagnostics.Add(@{ Kind = 'AppliedResolution'; Path = $path; SelectedPlugin = $winner.Plugin; Candidates = $summaries; Approval = $approval })
        } elseif ($candidates.Count -gt 1) {
            $Diagnostics.Add(@{ Kind = 'Deduplicated'; Path = $winner.Path; Owners = @($candidates.Plugin); Sha256 = $winner.Sha256 })
        }
        $files.Add(@{
            Path = $winner.Path; DataFile = $winner.DataFile; Sha256 = $winner.Sha256; Size = $winner.Size
            SelectedPlugin = $winner.Plugin
            Owners = @($candidates | ForEach-Object {
                @{ Plugin = $_.Plugin; Version = $_.PluginVersion; Source = $_.Source; Sha256 = $_.Sha256 }
            })
        })
    }
    foreach ($approval in $Approvals.resolutions) {
        if (-not $used.Contains($approval.path)) {
            $Diagnostics.Add(@{ Kind = 'ObsoleteResolution'; Path = $approval.path; Approval = $approval })
        }
    }
    return @{ Files = $files; Unresolved = $unresolved }
}

function Compare-ExternalInventory {
    param(
        [string] $Path,
        [string] $Kind,
        [System.Collections.Generic.List[object]] $Files,
        [System.Collections.Generic.List[object]] $Snapshots,
        [System.Collections.Generic.List[object]] $Diagnostics
    )

    $external = Read-SchemaConfiguration -Path $Path -SchemaName 'external-inventory'
    $byPath = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($file in $external.files) {
        $pathKey = ConvertTo-WebsitePath $file.path
        if (-not $byPath.TryAdd($pathKey, $file)) {
            throw "Duplicate $Kind file path '$pathKey'."
        }
    }
    foreach ($file in $Files) {
        $other = $null
        if ($byPath.TryGetValue($file.Path, [ref] $other)) {
            $Diagnostics.Add(@{
                Kind = 'ExternalOverlap'; Path = $file.Path; ExternalKind = $Kind
                Owners = $file.Owners; SelectedPlugin = $file.SelectedPlugin; Sha256 = $file.Sha256
                ExternalFile = $other; Identical = ($file.Sha256 -eq $other.sha256)
            })
        }
    }
    $unsafe = $false
    foreach ($snapshot in $Snapshots) {
        foreach ($deletion in $snapshot.Deletions) {
            if ($byPath.ContainsKey($deletion.Path)) {
                $Diagnostics.Add(@{
                    Kind = 'ExternalDeletion'; Path = $deletion.Path; Plugin = $deletion.Plugin
                    Source = $deletion.Source; ExternalKind = $Kind; ExternalFile = $byPath[$deletion.Path]
                })
                $unsafe = $true
            }
        }
    }
    if ($unsafe) {
        throw "Deletions targeting $Kind files require explicit review."
    }
}
