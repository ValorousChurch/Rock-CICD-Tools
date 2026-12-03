function Write-JsonFile {
    param([string] $Path, [object] $Value)

    $json = ConvertTo-Json -InputObject $Value -Depth 32
    [IO.File]::WriteAllText($Path, ($json + [char]10), [Text.UTF8Encoding]::new($false))
}

function Assert-ArtifactVersion {
    param([string] $Version)

    $date = [datetime]::MinValue
    if ($Version -cnotmatch '\A[0-9]{4}\.[0-9]{2}\.[0-9]{2}\.[1-9][0-9]*\z' -or
        -not [datetime]::TryParseExact(
            $Version.Substring(0, 10), 'yyyy.MM.dd', [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None, [ref] $date
        )) {
        throw "Bundle version '$Version' must use YYYY.MM.DD.N with a valid calendar date and a positive sequence without leading zeroes."
    }
}

function New-WebsiteZip {
    param([string] $Path, [System.Collections.Generic.List[object]] $Files)

    $byPath = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    foreach ($file in $Files) {
        $byPath.Add($file.Path, $file)
    }
    $paths = [string[]] $byPath.Keys
    [Array]::Sort($paths, [StringComparer]::Ordinal)
    $zipTime = [DateTimeOffset]::new(2000, 1, 1, 0, 0, 0, [TimeSpan]::Zero)
    $archive = [IO.Compression.ZipFile]::Open($Path, 'Create')
    try {
        foreach ($relativePath in $paths) {
            $file = $byPath[$relativePath]
            $entry = $archive.CreateEntry($relativePath, [IO.Compression.CompressionLevel]::Optimal)
            $entry.LastWriteTime = $zipTime
            $entry.ExternalAttributes = 0
            $source = [IO.File]::OpenRead($file.DataFile)
            try {
                $target = $entry.Open()
                try { $source.CopyTo($target) } finally { $target.Dispose() }
            } finally {
                $source.Dispose()
            }
        }
    } finally {
        $archive.Dispose()
    }
}

function Assert-WebsiteZip {
    param([string] $Path, [System.Collections.Generic.List[object]] $Files)

    $expected = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    foreach ($file in $Files) {
        $expected.Add($file.Path, $file)
    }
    $archive = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        foreach ($entry in $archive.Entries) {
            $file = $null
            if (-not $expected.Remove($entry.FullName, [ref] $file) -or $entry.Length -ne $file.Size) {
                throw "Unexpected ZIP entry '$($entry.FullName)'."
            }
            $stream = $entry.Open()
            try {
                $digest = (Get-FileHash -InputStream $stream -Algorithm SHA256 -ErrorAction Stop).Hash
            } finally {
                $stream.Dispose()
            }
            if ($digest -ne $file.Sha256) {
                throw "ZIP entry '$($entry.FullName)' failed SHA-256 verification."
            }
        }
        if ($expected.Count) {
            throw "ZIP is missing $($expected.Count) expected entries."
        }
    } finally {
        $archive.Dispose()
    }
}

function Publish-ArtifactBundle {
    param([string] $Staging, [string] $Destination, [string] $ZipName, [string] $Sha256)

    try {
        [IO.Directory]::Move($Staging, $Destination)
        return $false
    } catch [IO.IOException] {
        if (-not [IO.Directory]::Exists($Destination)) {
            throw
        }
    }

    $existingZip = Join-Path $Destination $ZipName
    if (-not [IO.File]::Exists($existingZip)) {
        throw "The existing version directory '$Destination' has no deployment ZIP."
    }
    if ((Get-FileHash -LiteralPath $existingZip -Algorithm SHA256 -ErrorAction Stop).Hash -ne $Sha256) {
        throw "The existing version at '$Destination' has different ZIP bytes. Choose a new version."
    }
    $prefix = [IO.Path]::GetFileNameWithoutExtension($ZipName)
    foreach ($suffix in '.manifest.json', '.sha256', '.report.json') {
        if (-not [IO.File]::Exists((Join-Path $Destination "$prefix$suffix"))) {
            throw "The existing version at '$Destination' is missing the $suffix companion."
        }
    }
    return $true
}

function New-PluginArtifact {
    param(
        [string] $OutputDirectory,
        [string] $Version,
        [hashtable] $Manifest,
        [hashtable] $Report,
        [System.Collections.Generic.List[object]] $Files
    )

    $root = [IO.Directory]::CreateDirectory($OutputDirectory).FullName
    $stageRoot = [IO.Directory]::CreateDirectory((Join-Path $root '.staging')).FullName
    $stage = New-BuildWorkspace $stageRoot
    $prefix = "RockThirdPartyPlugins.$Version"
    $zipName = "$prefix.zip"
    $zip = Join-Path $stage $zipName
    try {
        New-WebsiteZip $zip $Files
        Assert-WebsiteZip $zip $Files
        $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
        $Report.ArtifactSha256 = $hash
        $destination = Join-Path $root $Version
        $bundleReport = $Report.Clone()
        $bundleReport.Status = 'Packaged'
        $manifestPath = Join-Path $stage "$prefix.manifest.json"
        Write-JsonFile $manifestPath $Manifest
        $null = Read-SchemaConfiguration -Path $manifestPath -SchemaName 'artifact-manifest'
        Write-JsonFile (Join-Path $stage "$prefix.report.json") $bundleReport
        [IO.File]::WriteAllText((Join-Path $stage "$prefix.sha256"), ("$hash  $zipName" + [char]10), [Text.UTF8Encoding]::new($false))
        $reused = Publish-ArtifactBundle $stage $destination $zipName $hash
        return @{ Path = (Join-Path $destination $zipName); Sha256 = $hash; Reused = $reused }
    } finally {
        if ([IO.Directory]::Exists($stage)) {
            [IO.Directory]::Delete($stage, $true)
        }
    }
}
