BeforeAll {
    . "$PSScriptRoot/../src/SourcePackages.ps1"

    function New-TestArchive([string] $Path) {
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path)) | Out-Null
        $archive = [IO.Compression.ZipFile]::Open($Path, 'Create')
        try {
            $stream = $archive.CreateEntry('content/Bin/example.txt').Open()
            try { $stream.WriteByte(65) } finally { $stream.Dispose() }
        } finally {
            $archive.Dispose()
        }
    }
}

Describe 'Source package verification' {
    BeforeEach {
        $root = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
        $work = [IO.Directory]::CreateDirectory((Join-Path $root 'work')).FullName
        $source = Join-Path $root 'source'
        $relative = '12 - Shop Example/100 - Base release.plugin'
        $path = Join-Path $source $relative
        New-TestArchive $path
        $digest = (Get-FileHash -LiteralPath $path).Hash
        $sourcePackage = @{ file = $relative; sha256 = $digest; shopVersionId = 100; versionLabel = 'Base release' }
        $inventory = @{ plugins = @(@{ id = 'example'; enabled = $true; shopPackageId = 12; packages = @($sourcePackage) }) }
        $diagnostics = [System.Collections.Generic.List[object]]::new()
    }

    It 'verifies explicit source bytes and reports unreferenced releases' {
        New-TestArchive (Join-Path $source '12 - Shop Example/102 - Future.plugin')
        $result = Save-VerifiedSourcePackages $source $inventory $work $diagnostics
        $result.example.Count | Should -Be 1
        $result.example[0].StagedPath | Should -Not -Be $path
        (Get-FileHash -LiteralPath $result.example[0].StagedPath).Hash | Should -Be $digest
        ($diagnostics | Where-Object Kind -eq UnreferencedArchive).Path | Should -Be '12 - Shop Example/102 - Future.plugin'
        (Get-FileHash -LiteralPath $path).Hash | Should -Be $digest
    }

    It 'reports a missing required archive' {
        $sourcePackage.file = 'missing.plugin'
        { Save-VerifiedSourcePackages $source $inventory $work $diagnostics } | Should -Throw '*Required archive is missing*'
    }

    It 'rejects a duplicate Shop version' {
        New-TestArchive (Join-Path $source 'copy/12 - Prior Shop Name/100 - Old Label.plugin')
        { Save-VerifiedSourcePackages $source $inventory $work $diagnostics } | Should -Throw '*Duplicate or ambiguous*'
        @($diagnostics | Where-Object Kind -eq DuplicateShopVersion).Count | Should -Be 1
    }

    It 'rejects changed contents' {
        $sourcePackage.sha256 = 'a' * 64
        { Save-VerifiedSourcePackages $source $inventory $work $diagnostics } | Should -Throw '*SHA-256 mismatch*'
    }

    It 'rejects malformed ZIPs even with a matching digest' {
        Set-Content -LiteralPath $path -Value 'invalid file'
        $sourcePackage.sha256 = (Get-FileHash -LiteralPath $path).Hash
        { Save-VerifiedSourcePackages $source $inventory $work $diagnostics } | Should -Throw '*Source archive validation failed*'
    }

    It 'rejects unsupported archive formats' {
        $sourcePackage.file = 'example.nupkg'
        New-TestArchive (Join-Path $source $sourcePackage.file)
        { Save-VerifiedSourcePackages $source $inventory $work $diagnostics } | Should -Throw '*Unsupported source extension*'
    }

    It 'rejects mismatched version or order evidence' {
        $inventory.plugins[0].Remove('shopPackageId')
        $sourcePackage.shopVersionId = 102
        { Save-VerifiedSourcePackages $source $inventory $work $diagnostics } | Should -Throw '*coordinates disagree*'
    }

    It 'rejects a mismatched supplied Shop package ID even without a version ID' {
        $inventory.plugins[0].shopPackageId = 13
        $sourcePackage.Remove('shopVersionId')
        { Save-VerifiedSourcePackages $source $inventory $work $diagnostics } | Should -Throw '*coordinates disagree*'
    }

    It 'accepts a package with Shop cache naming when IDs are omitted' {
        $inventory.plugins[0].Remove('shopPackageId')
        $sourcePackage.Remove('shopVersionId')
        (Save-VerifiedSourcePackages $source $inventory $work $diagnostics).example.Count | Should -Be 1
    }

    It 'rejects a package whose recorded minimum Rock version exceeds the target' {
        $inventory.rockVersion = '19.8.1'
        $sourcePackage.requiredRockVersion = '19.9'
        { Save-VerifiedSourcePackages $source $inventory $work $diagnostics } | Should -Throw '*Requires Rock 19.9.0*'
    }
}
