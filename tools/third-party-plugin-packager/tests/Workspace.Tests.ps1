BeforeAll {
    . "$PSScriptRoot/../src/Configuration.ps1"
    . "$PSScriptRoot/../src/Workspace.ps1"

    function Test-ArchivePaths([string[]] $Names, [int] $Attributes = 0) {
        $buffer = [IO.MemoryStream]::new()
        $writer = [IO.Compression.ZipArchive]::new($buffer, 'Create', $true)
        try {
            foreach ($name in $Names) {
                $writer.CreateEntry($name).ExternalAttributes = $Attributes
            }
        } finally {
            $writer.Dispose()
        }
        $buffer.Position = 0
        $reader = [IO.Compression.ZipArchive]::new($buffer, 'Read', $false)
        try {
            return ,(Get-ValidatedArchiveEntries $reader)
        } finally {
            $reader.Dispose()
        }
    }
}

Describe 'Safe workspace and archive entries' {
    It 'never reuses a build directory' {
        $first = New-BuildWorkspace $TestDrive
        $second = New-BuildWorkspace $TestDrive
        $first | Should -Not -Be $second
        @(Get-ChildItem -LiteralPath $second -Force).Count | Should -Be 0
    }

    It 'normalizes separators in legitimate archive entries' {
        (Test-ArchivePaths @('content/', 'content\Bin\one.dll'))[0].Path | Should -Be 'content/Bin/one.dll'
    }

    It 'rejects an unsafe Windows destination <Name>' -ForEach @(
        @{Name = '/content/example'}
        @{Name = 'content/../example'}
        @{Name = 'C:\content\example'}
        @{Name = 'content/Bin/file.txt:stream'}
        @{Name = 'content/Bin/CON.txt'}
        @{Name = 'content/Bin/trailing.'}
        @{Name = 'content//file'}
    ) {
        { Test-ArchivePaths @($Name) } | Should -Throw '*Invalid Windows-relative path*'
    }

    It 'rejects aliased entries' {
        { Test-ArchivePaths @('content/Bin/one.dll', 'content\bin\ONE.dll') } | Should -Throw '*Ambiguous archive path*'
    }

    It 'rejects paths used as both a file and a directory' {
        { Test-ArchivePaths @('content/Bin', 'content/bin/one.dll') } | Should -Throw '*also used as a directory*'
    }

    It 'rejects link and reparse metadata without writing the entry' {
        { Test-ArchivePaths @('content/link') -Attributes (-1610612736) } | Should -Throw '*Unsupported link*'
        { Test-ArchivePaths @('content/link') -Attributes 1024 } | Should -Throw '*Unsupported link*'
    }
}
