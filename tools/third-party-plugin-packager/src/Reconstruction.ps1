function Test-ProtectedBinPath {
    param([string] $Path, [System.Collections.Generic.HashSet[string]] $Protected)

    return $Path.StartsWith('bin/', [StringComparison]::OrdinalIgnoreCase) -and $Protected.Contains($Path.Split('/')[-1])
}

function Read-ZipEntryText {
    param(
        [IO.Compression.ZipArchiveEntry] $Entry,
        [Text.Encoding] $Encoding = [Text.Encoding]::Latin1,
        [switch] $DetectByteOrderMark
    )

    $stream = $Entry.Open()
    $buffer = [IO.MemoryStream]::new()
    try {
        $stream.CopyTo($buffer)
        $bytes = $buffer.ToArray()
        $offset = 0
        if ($DetectByteOrderMark) {
            $prefix = [Convert]::ToHexString($bytes, 0, [Math]::Min(4, $bytes.Length))
            # Check UTF-32 before UTF-16 because their little-endian markers overlap.
            $markedEncoding = switch -Regex ($prefix) {
                '^FFFE0000' { [Text.UTF32Encoding]::new($false, $true, $true); break }
                '^0000FEFF' { [Text.UTF32Encoding]::new($true, $true, $true); break }
                '^EFBBBF'   { [Text.UTF8Encoding]::new($true, $true); break }
                '^FFFE'     { [Text.UnicodeEncoding]::new($false, $true, $true); break }
                '^FEFF'     { [Text.UnicodeEncoding]::new($true, $true, $true); break }
            }
            if ($markedEncoding) {
                $Encoding = $markedEncoding
                $offset = $Encoding.GetPreamble().Length
            }
        }
        return $Encoding.GetString($bytes, $offset, $bytes.Length - $offset)
    } finally {
        $buffer.Dispose()
        $stream.Dispose()
    }
}

function Invoke-PackageReplay {
    param(
        [System.Collections.IDictionary] $Plugin,
        [object] $Package,
        [string] $Workspace,
        [System.Collections.IDictionary] $State,
        [System.Collections.Generic.HashSet[string]] $History,
        [System.Collections.Generic.HashSet[string]] $Protected,
        [System.Collections.Generic.List[object]] $Deletions,
        [System.Collections.Generic.List[object]] $Diagnostics
    )

    $packagePath = $Package.Metadata.file
    $context = "$($Plugin.id) [$packagePath]"
    $archive = [IO.Compression.ZipFile]::OpenRead($Package.StagedPath)
    $acted = $false
    $deleteList = $null
    try {
        foreach ($record in (Get-ValidatedArchiveEntries $archive)) {
            $path = $record.Path
            $entry = $record.Entry
            if ($path -ceq 'install/deletefile.lst') {
                $encoding = [Text.Encoding]::GetEncoding('us-ascii', [Text.EncoderFallback]::ExceptionFallback, [Text.DecoderFallback]::ExceptionFallback)
                if ($Plugin.options.deleteListCodePage) {
                    [Text.Encoding]::RegisterProvider([Text.CodePagesEncodingProvider]::Instance)
                    $encoding = [Text.Encoding]::GetEncoding(
                        $Plugin.options.deleteListCodePage, [Text.EncoderFallback]::ExceptionFallback, [Text.DecoderFallback]::ExceptionFallback
                    )
                }
                $deleteList = Read-ZipEntryText $entry $encoding -DetectByteOrderMark
                continue
            }
            if ($path -ceq 'install/run.sql' -or $path -ieq 'install/.version' -or
                $path.StartsWith('uninstall/', [StringComparison]::OrdinalIgnoreCase)) {
                $Diagnostics.Add(@{ Kind = 'InstallMetadata'; Plugin = $Plugin.id; Source = $packagePath; Path = $path })
                if ($path -ceq 'install/run.sql' -and -not [string]::IsNullOrWhiteSpace((Read-ZipEntryText $entry))) {
                    $acted = $true
                }
                continue
            }
            if (-not $path.StartsWith('content/', [StringComparison]::OrdinalIgnoreCase)) {
                throw "Unsupported package entry '$path'."
            }
            if ($entry.Length -eq 0) {
                $Diagnostics.Add(@{ Kind = 'SkippedEmptyContent'; Plugin = $Plugin.id; Source = $packagePath; Path = $path })
                continue
            }

            $destination = $path.Substring(8)
            if ($destination.EndsWith('.rock.xdt', [StringComparison]::OrdinalIgnoreCase)) {
                $Diagnostics.Add(@{ Kind = 'UnsupportedTransform'; Plugin = $Plugin.id; Source = $packagePath; Path = $destination })
                throw "XDT transform '$destination' needs review."
            }
            if (Test-ProtectedBinPath $destination $Protected) {
                $Diagnostics.Add(@{ Kind = 'ProtectedBinCopy'; Plugin = $Plugin.id; Source = $packagePath; Path = $destination })
                continue
            }
            foreach ($existingPath in $State.Keys) {
                if ($existingPath.StartsWith("$destination/", [StringComparison]::OrdinalIgnoreCase) -or
                    $destination.StartsWith("$existingPath/", [StringComparison]::OrdinalIgnoreCase)) {
                    throw "File and directory overlap between '$existingPath' and '$destination'."
                }
            }

            $dataFile = Join-Path $Workspace ([Guid]::NewGuid().ToString('N'))
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dataFile, $false)
            if ([IO.FileInfo]::new($dataFile).Length -ne $entry.Length) {
                throw "Extracted byte count disagrees with the archive for '$destination'."
            }
            $digest = (Get-FileHash -LiteralPath $dataFile -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
            $operation = 'Added'
            if ($State.ContainsKey($destination)) {
                [IO.File]::Delete($State[$destination].DataFile)
                $operation = 'Replaced'
            }
            $State[$destination] = @{
                Path = $destination; DataFile = $dataFile; Sha256 = $digest; Size = [long] $entry.Length
                Plugin = $Plugin.id; PluginVersion = $Plugin.desiredVersion; Source = $packagePath
            }
            [void] $History.Add($destination)
            $Diagnostics.Add(@{ Kind = $operation; Plugin = $Plugin.id; Source = $packagePath; Path = $destination })
            $acted = $true
        }

        foreach ($target in $deleteList -split '\r\n|\n|\r') {
            if ([string]::IsNullOrWhiteSpace($target)) {
                continue
            }
            $destination = ConvertTo-WebsitePath $target
            if (Test-ProtectedBinPath $destination $Protected) {
                if (-not $target.StartsWith('bin/', [StringComparison]::OrdinalIgnoreCase)) {
                    throw "Protected bin deletion '$target' needs review because Rock's separator-sensitive check could miss it."
                }
                $Diagnostics.Add(@{ Kind = 'ProtectedBinDelete'; Plugin = $Plugin.id; Source = $packagePath; Path = $destination })
                continue
            }
            if (-not $History.Contains($destination) -or @($State.Keys | Where-Object {
                $_.StartsWith("$destination/", [StringComparison]::OrdinalIgnoreCase)
            }).Count) {
                $Diagnostics.Add(@{ Kind = 'UnprovenDeletion'; Plugin = $Plugin.id; Source = $packagePath; Path = $destination })
                throw "Deletion '$destination' needs review because it is not a known plugin-owned file or may delete a directory."
            }

            $existed = $State.ContainsKey($destination)
            if ($existed) {
                [IO.File]::Delete($State[$destination].DataFile)
                [void] $State.Remove($destination)
            }
            $deletion = @{ Kind = 'Deletion'; Plugin = $Plugin.id; Source = $packagePath; Path = $destination; Removed = $existed }
            $Deletions.Add($deletion)
            $Diagnostics.Add($deletion)
            $acted = $true
        }
        if (-not $acted) {
            throw 'No recognized install actions were found.'
        }
    } catch {
        throw "Replay failed for $context. $($_.Exception.Message)"
    } finally {
        $archive.Dispose()
    }
}

function Get-ReconstructedPlugins {
    param(
        [System.Collections.IDictionary] $Inventory,
        [System.Collections.IDictionary] $Verified,
        [string] $WorkDirectory,
        [System.Collections.Generic.List[object]] $Diagnostics
    )

    $protected = [System.Collections.Generic.HashSet[string]]::new(
        [string[]](Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Rock19.8-ProtectedBin.txt') -ErrorAction Stop),
        [StringComparer]::OrdinalIgnoreCase
    )
    $results = [System.Collections.Generic.List[object]]::new()
    foreach ($plugin in $Inventory.plugins | Where-Object enabled) {
        $pluginRoot = New-BuildWorkspace $WorkDirectory
        $files = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
        $history = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $deletions = [System.Collections.Generic.List[object]]::new()
        foreach ($package in $Verified[$plugin.id]) {
            Invoke-PackageReplay $plugin $package $pluginRoot $files $history $protected $deletions $Diagnostics
        }
        foreach ($exclusion in $plugin.exclusions) {
            $file = $null
            if ($files.TryGetValue($exclusion.path, [ref] $file)) {
                [IO.File]::Delete($file.DataFile)
                [void] $files.Remove($exclusion.path)
            }
            $Diagnostics.Add(@{ Kind = 'Exclusion'; Plugin = $plugin.id; Path = $exclusion.path; Reason = $exclusion.reason; Removed = ($null -ne $file) })
        }
        $results.Add(@{ Plugin = $plugin; Files = $files; History = $history; Deletions = $deletions })
    }

    $crossOwnerDeletion = $false
    foreach ($snapshot in $results) {
        foreach ($delete in $snapshot.Deletions) {
            foreach ($other in $results) {
                if ($other.Plugin.id -ne $delete.Plugin -and $other.History.Contains($delete.Path)) {
                    $Diagnostics.Add(@{ Kind = 'CrossOwnerDeletion'; Plugin = $delete.Plugin; Source = $delete.Source; Path = $delete.Path; OtherOwner = $other.Plugin.id })
                    $crossOwnerDeletion = $true
                }
            }
        }
    }
    if ($crossOwnerDeletion) {
        throw 'Cross-owner deletions require explicit review.'
    }
    return ,$results
}
