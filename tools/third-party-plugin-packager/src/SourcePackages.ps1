function Get-SourcePackageCoordinates {
    param([Parameter(Mandatory)][string] $Path)

    $segments = $Path.Split('/')
    $name = $segments[-1]
    if ($name -match '^(?<version>[1-9][0-9]*) - (?<label>.+)\.plugin$') {
        $versionId = $Matches.version
        $versionLabel = $Matches.label
        $packageId = $null
        if ($segments.Count -gt 1 -and $segments[-2] -match '^(?<id>[1-9][0-9]*) - .+$') {
            $packageId = $Matches.id
        }
        return @{ PackageId = $packageId; VersionId = $versionId; VersionLabel = $versionLabel }
    }
    return $null
}

function Save-VerifiedSourcePackages {
    param(
        [Parameter(Mandatory)][string] $PackageSource,
        [Parameter(Mandatory)][System.Collections.IDictionary] $Inventory,
        [Parameter(Mandatory)][string] $WorkDirectory,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[object]] $Diagnostics
    )

    $root = Get-Item -LiteralPath $PackageSource -Force -ErrorAction Stop
    if ($root -isnot [System.IO.DirectoryInfo]) {
        throw "Package source '$PackageSource' must be a filesystem directory."
    }

    $byPath = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    $byCoordinates = @{}
    foreach ($file in Get-ChildItem -LiteralPath $root.FullName -File -Recurse -Force -ErrorAction Stop) {
        if ($file.Extension -notin '.plugin', '.zip', '.nupkg') {
            continue
        }

        $relative = [IO.Path]::GetRelativePath($root.FullName, $file.FullName).Replace('\', '/')
        $coordinates = Get-SourcePackageCoordinates $relative
        $record = @{ File = $file; Path = $relative; Coordinates = $coordinates; Referenced = $false; Ambiguous = $false }
        if (-not $byPath.TryAdd($relative, $record)) {
            $record.Ambiguous = $true
            $byPath[$relative].Ambiguous = $true
            $Diagnostics.Add(@{ Kind = 'AmbiguousArchivePath'; Path = $relative })
        }
        if ($null -ne $coordinates -and $coordinates.PackageId) {
            $key = "$($coordinates.PackageId)/$($coordinates.VersionId)"
            if ($byCoordinates.ContainsKey($key)) {
                $record.Ambiguous = $true
                $byCoordinates[$key].Ambiguous = $true
                $Diagnostics.Add(@{ Kind = 'DuplicateShopVersion'; Path = $relative; OtherPath = $byCoordinates[$key].Path })
            } else {
                $byCoordinates[$key] = $record
            }
        }
        $Diagnostics.Add(@{ Kind = 'DiscoveredArchive'; Path = $relative; Coordinates = $coordinates })
    }

    $verified = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    $claimed = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $errors = [System.Collections.Generic.List[string]]::new()
    foreach ($plugin in $Inventory.plugins | Where-Object enabled) {
        $packages = [System.Collections.Generic.List[object]]::new()
        $verified.Add($plugin.id, $packages)
        foreach ($package in $plugin.packages) {
            try {
                $source = $null
                if (-not $byPath.TryGetValue($package.file, [ref] $source)) {
                    throw 'Required archive is missing.'
                }
                $source.Referenced = $true
                if (-not $claimed.Add($package.file) -or $source.Ambiguous) {
                    throw 'Duplicate or ambiguous source archive.'
                }
                if ($source.File.Extension -ine '.plugin') {
                    throw "Unsupported source extension '$($source.File.Extension)'."
                }
                if ($package.requiredRockVersion) {
                    $minimum = [System.Management.Automation.SemanticVersion] $package.requiredRockVersion
                    $targetVersion = if ($Inventory.rockVersion) { $Inventory.rockVersion } else { '19.8.1' }
                    if ($minimum -gt [System.Management.Automation.SemanticVersion] $targetVersion) {
                        throw "Requires Rock $minimum but the target is Rock $targetVersion."
                    }
                }
                if ($source.File.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                    throw 'Source archive is a link or reparse point.'
                }
                $coordinates = $source.Coordinates
                if ($null -ne $coordinates -and ($plugin.shopPackageId -or $package.shopVersionId)) {
                    if (($coordinates.PackageId -and $plugin.shopPackageId -and $coordinates.PackageId -ne [string] $plugin.shopPackageId) -or
                        ($package.shopVersionId -and $coordinates.VersionId -ne [string] $package.shopVersionId) -or
                        $coordinates.VersionLabel -cne $package.versionLabel) {
                        throw 'Rock Shop cache coordinates disagree with the inventory.'
                    }
                }

                $stagedPath = Join-Path $WorkDirectory "$([Guid]::NewGuid().ToString('N')).plugin"
                [IO.File]::Copy($source.File.FullName, $stagedPath, $false)
                $digest = (Get-FileHash -LiteralPath $stagedPath -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
                if ($digest -ne $package.sha256) {
                    throw "SHA-256 mismatch. Expected $($package.sha256), got $digest."
                }
                $archive = [IO.Compression.ZipFile]::OpenRead($stagedPath)
                try {
                    if ($archive.Entries.Count -eq 0) {
                        throw 'The archive has no entries.'
                    }
                } finally {
                    $archive.Dispose()
                }
                $packages.Add(@{ Metadata = $package; StagedPath = $stagedPath; Sha256 = $digest })
                $Diagnostics.Add(@{ Kind = 'VerifiedArchive'; Path = $package.file; Plugin = $plugin.id; Sha256 = $digest })
            } catch {
                $errors.Add("$($package.file) [$($plugin.id)] $($_.Exception.Message)")
            }
        }
    }
    foreach ($source in $byPath.Values) {
        if (-not $source.Referenced) {
            $Diagnostics.Add(@{ Kind = 'UnreferencedArchive'; Path = $source.Path; Coordinates = $source.Coordinates })
        }
    }
    if ($errors.Count) {
        throw "Source archive validation failed.$([Environment]::NewLine)$($errors -join [Environment]::NewLine)"
    }
    return ,$verified
}
