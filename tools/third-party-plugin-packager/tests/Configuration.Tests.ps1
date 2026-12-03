BeforeAll {
    . "$PSScriptRoot/../src/Configuration.ps1"

    function New-InventoryExample {
        @{
            schemaVersion = 1
            plugins = @(
                @{
                    id = 'example-shop'
                    name = 'Example Shop'
                    enabled = $true
                    desiredVersion = 'Latest release'
                    shopPackageId = 10
                    chainEvidence = 'Synthetic Shop response without contiguous version IDs'
                    packages = @(
                        @{ file = '10 - Example Shop\11 - Base.plugin'; sha256 = ('a' * 64); versionLabel = 'Base'; shopVersionId = 11 }
                        @{ file = '10 - Example Shop\17 - Latest release.plugin'; sha256 = ('b' * 64); versionLabel = 'Latest release'; shopVersionId = 17 }
                    )
                    exclusions = @(@{ path = 'Bin\Example.Diagnostics.dll'; reason = 'Optional diagnostics' })
                }
            )
        }
    }

    function New-ResolutionExample {
        @{
            schemaVersion = 1
            resolutions = @(
                @{
                    path = 'Bin\Library.dll'
                    reason = 'Compatibility verified'
                    selectedPlugin = 'a'
                    candidates = @(@{ plugin = 'a'; sha256 = ('A' * 64) }, @{ plugin = 'b'; sha256 = ('b' * 64) })
                }
            )
        }
    }

    function Write-TestConfiguration($Value) {
        $Value | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $testPath
    }
}

Describe 'Plugin inventory' {
    BeforeEach {
        $testPath = Join-Path $TestDrive 'plugins.json'
        $inventory = New-InventoryExample
    }

    It 'reads the public examples through the same package list' {
        $example = Read-PluginInventory "$PSScriptRoot/../../../plugins.json.example"
        $example.plugins.Count | Should -Be 2
        $example.plugins[0].packages.Count | Should -Be 2
        $example.plugins[0].shopPackageId | Should -Be 101
        $example.plugins[1].packages.Count | Should -Be 1
        $example.plugins[1].shopPackageId | Should -BeNullOrEmpty
    }

    It 'retains order and normalizes archive and exclusion paths' {
        Write-TestConfiguration $inventory
        $plugin = (Read-PluginInventory $testPath).plugins[0]
        $plugin.packages.shopVersionId -join ',' | Should -Be '11,17'
        $plugin.packages[0].file | Should -Be '10 - Example Shop/11 - Base.plugin'
        $plugin.exclusions[0].path | Should -Be 'Bin/Example.Diagnostics.dll'
    }

    It 'allows an explicitly evidenced standalone package' {
        $plugin = $inventory.plugins[0]
        $plugin.Remove('shopPackageId')
        $plugin.packages = @(@{ file = 'example.plugin'; versionLabel = 'Latest release'; sha256 = ('a' * 64) })
        Write-TestConfiguration $inventory
        (Read-PluginInventory $testPath).plugins[0].packages.Count | Should -Be 1
    }

    It 'keeps package order when Shop IDs are absent' {
        $plugin = $inventory.plugins[0]
        $plugin.Remove('shopPackageId')
        foreach ($package in $plugin.packages) {
            $package.Remove('shopVersionId')
        }
        Write-TestConfiguration $inventory
        (Read-PluginInventory $testPath).plugins[0].packages.versionLabel -join ',' | Should -Be 'Base,Latest release'
    }

    It 'requires evidence even for a one-package inventory' {
        $plugin = $inventory.plugins[0]
        $plugin.packages = @($plugin.packages[-1])
        $plugin.Remove('chainEvidence')
        Write-TestConfiguration $inventory
        { Read-PluginInventory $testPath } | Should -Throw '*Invalid plugins configuration*'
    }

    It 'rejects the removed source field' {
        $inventory.plugins[0].source = 'rock-shop-chain'
        Write-TestConfiguration $inventory
        { Read-PluginInventory $testPath } | Should -Throw '*Invalid plugins configuration*'
    }

    It 'rejects an unsupported schema version' {
        $inventory.schemaVersion = 2
        Write-TestConfiguration $inventory
        { Read-PluginInventory $testPath } | Should -Throw '*Invalid plugins configuration*'
    }

    It 'rejects a malformed source digest' {
        $inventory.plugins[0].packages[0].sha256 = 'deadbeef'
        Write-TestConfiguration $inventory
        { Read-PluginInventory $testPath } | Should -Throw '*Invalid plugins configuration*'
    }

    It 'rejects duplicate IDs case-insensitively' {
        $second = (New-InventoryExample).plugins[0]
        $second.id = 'EXAMPLE-SHOP'
        $inventory.plugins += $second
        Write-TestConfiguration $inventory
        { Read-PluginInventory $testPath } | Should -Throw '*Duplicate plugin ID*'
    }

    It 'rejects out-of-order supplied IDs even with a step without an ID' {
        $inventory.plugins[0].packages[0].shopVersionId = 19
        $plugin = $inventory.plugins[0]
        $plugin.packages = @(
            $plugin.packages[0],
            @{ file = 'intermediate.plugin'; sha256 = ('c' * 64); versionLabel = 'Intermediate' },
            $plugin.packages[1]
        )
        Write-TestConfiguration $inventory
        { Read-PluginInventory $testPath } | Should -Throw '*must increase*'
    }

    It 'rejects duplicate supplied Shop package IDs' {
        $second = (New-InventoryExample).plugins[0]
        $second.id = 'another-plugin'
        $inventory.plugins += $second
        Write-TestConfiguration $inventory
        { Read-PluginInventory $testPath } | Should -Throw '*Duplicate Rock Shop package ID*'
    }

    It 'requires an exclusion reason' {
        $inventory.plugins[0].exclusions[0].reason = ' '
        Write-TestConfiguration $inventory
        { Read-PluginInventory $testPath } | Should -Throw '*Invalid plugins configuration*'
    }
}

Describe 'Conflict resolutions' {
    BeforeEach {
        $testPath = Join-Path $TestDrive 'resolutions.json'
        $configuration = New-ResolutionExample
    }

    It 'reads the public approval example with owners from the example inventory' {
        $exampleInventory = Read-PluginInventory "$PSScriptRoot/../../../plugins.json.example"
        $example = Read-ConflictResolutions "$PSScriptRoot/../../../conflict-resolutions.json.example"
        $example.resolutions.Count | Should -Be 1
        $example.resolutions[0].candidates.Count | Should -Be 2
        foreach ($candidate in $example.resolutions[0].candidates) {
            $exampleInventory.plugins.id | Should -Contain $candidate.plugin
        }
    }

    It 'normalizes paths and digest casing' {
        Write-TestConfiguration $configuration
        $resolution = (Read-ConflictResolutions $testPath).resolutions[0]
        $resolution.path | Should -Be 'Bin/Library.dll'
        $resolution.candidates[0].sha256 | Should -BeExactly ('a' * 64)
    }

    It 'rejects approvals for the same Windows path' {
        $second = (New-ResolutionExample).resolutions[0]
        $second.path = 'bin/library.dll'
        $configuration.resolutions += $second
        Write-TestConfiguration $configuration
        { Read-ConflictResolutions $testPath } | Should -Throw '*Duplicate conflict resolution path*'
    }

    It 'requires the selected owner in the candidate set' {
        $configuration.resolutions[0].selectedPlugin = 'c'
        Write-TestConfiguration $configuration
        { Read-ConflictResolutions $testPath } | Should -Throw '*missing from candidates*'
    }
}
