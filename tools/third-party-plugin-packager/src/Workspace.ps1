function New-BuildWorkspace {
    param([Parameter(Mandatory)][string] $Parent)

    $directory = Get-Item -LiteralPath $Parent -Force -ErrorAction Stop
    if ($directory -isnot [IO.DirectoryInfo]) {
        throw "Workspace parent '$Parent' must be a filesystem directory."
    }
    return [IO.Directory]::CreateDirectory((Join-Path $directory.FullName "rock-plugins-$([Guid]::NewGuid().ToString('N'))")).FullName
}

function Get-ValidatedArchiveEntries {
    param([Parameter(Mandatory)][IO.Compression.ZipArchive] $Archive)

    $files = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $directories = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $explicitDirectories = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $entries = [System.Collections.Generic.List[object]]::new()

    foreach ($entry in $Archive.Entries) {
        $name = $entry.FullName.Replace('\', '/')
        $isDirectory = $name.EndsWith('/')
        $path = if ($isDirectory) { $name.Substring(0, $name.Length - 1) } else { $name }
        if (-not $path) {
            throw "Invalid empty destination in archive entry '$name'."
        }
        $path = ConvertTo-WebsitePath $path

        $unixType = ($entry.ExternalAttributes -shr 16) -band 0xf000
        if ($unixType -notin 0, 0x4000, 0x8000 -or
            ($entry.ExternalAttributes -band [int][IO.FileAttributes]::ReparsePoint) -or
            ($isDirectory -and $entry.Length -ne 0) -or ($unixType -eq 0x4000 -and -not $isDirectory)) {
            throw "Unsupported link, special file, or directory entry '$name'."
        }

        if ($isDirectory) {
            if ($files.Contains($path) -or -not $explicitDirectories.Add($path)) {
                throw "Ambiguous archive path '$path'."
            }
            [void] $directories.Add($path)
        } elseif ($directories.Contains($path) -or -not $files.Add($path)) {
            throw "Ambiguous archive path '$path'."
        }

        $parent = $path
        while (($separator = $parent.LastIndexOf('/')) -ge 0) {
            $parent = $parent.Substring(0, $separator)
            if ($files.Contains($parent)) {
                throw "File '$parent' is also used as a directory by '$path'."
            }
            [void] $directories.Add($parent)
        }

        if (-not $isDirectory) {
            $entries.Add(@{ Path = $path; Entry = $entry })
        }
    }
    return ,$entries
}
