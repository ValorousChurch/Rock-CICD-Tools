function ConvertTo-WebsitePath {
    param([Parameter(Mandatory)][string] $Path)

    $normalized = $Path.Replace('\', '/')
    foreach ($segment in $normalized.Split('/')) {
        if ($segment -match '^[\s]*$|[. ]$|[<>:"|?*\x00-\x1f]' -or
            $segment -match '^(CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|$)') {
            throw "Invalid Windows-relative path '$Path'."
        }
    }
    return $normalized
}

function Read-SchemaConfiguration {
    param(
        [Parameter(Mandatory)][string] $Path,
        [Parameter(Mandatory)][string] $SchemaName
    )

    $json = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
    $schemaPath = Join-Path $PSScriptRoot '../schemas' "$SchemaName.schema.json"
    try {
        $schema = Get-Content -LiteralPath $schemaPath -Raw -ErrorAction Stop
        if (-not (Test-Json -Json $json -Schema $schema -ErrorAction Stop)) {
            throw 'Schema validation failed.'
        }
        return ConvertFrom-Json -InputObject $json -AsHashtable -Depth 64 -ErrorAction Stop
    } catch {
        throw "Invalid $SchemaName configuration '$Path'. $($_.Exception.Message)"
    }
}

function Assert-UniqueKey {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.HashSet[string]] $Keys,
        [Parameter(Mandatory)][string] $Key,
        [Parameter(Mandatory)][string] $Context
    )

    if (-not $Keys.Add($Key)) {
        throw "Duplicate $Context '$Key'."
    }
}

function Read-PluginInventory {
    param([Parameter(Mandatory)][string] $Path)

    $inventory = Read-SchemaConfiguration -Path $Path -SchemaName 'plugins'
    $pluginIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $shopIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($plugin in $inventory.plugins) {
        Assert-UniqueKey -Keys $pluginIds -Key $plugin.id -Context 'plugin ID'
        if ($plugin.shopPackageId) {
            Assert-UniqueKey -Keys $shopIds -Key $plugin.shopPackageId -Context 'Rock Shop package ID'
        }
        if ($plugin.packages[-1].versionLabel -cne $plugin.desiredVersion) {
            throw "The final package for '$($plugin.id)' must match desiredVersion."
        }

        $sources = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $previousVersionId = 0
        foreach ($package in $plugin.packages) {
            $package.file = ConvertTo-WebsitePath $package.file
            Assert-UniqueKey -Keys $sources -Key $package.file -Context "source package for $($plugin.id)"
            if ($package.shopVersionId) {
                if ($package.shopVersionId -le $previousVersionId) {
                    throw "Rock Shop version IDs for '$($plugin.id)' must increase in package order."
                }
                $previousVersionId = $package.shopVersionId
            }
        }

        $exclusions = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($exclusion in $plugin.exclusions) {
            $exclusion.path = ConvertTo-WebsitePath $exclusion.path
            Assert-UniqueKey -Keys $exclusions -Key $exclusion.path -Context "exclusion for $($plugin.id)"
        }
    }
    return $inventory
}

function Read-ConflictResolutions {
    param([Parameter(Mandatory)][string] $Path)

    $configuration = Read-SchemaConfiguration -Path $Path -SchemaName 'conflict-resolutions'
    $paths = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($resolution in $configuration.resolutions) {
        $resolution.path = ConvertTo-WebsitePath $resolution.path
        Assert-UniqueKey -Keys $paths -Key $resolution.path -Context 'conflict resolution path'

        $owners = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($candidate in $resolution.candidates) {
            Assert-UniqueKey -Keys $owners -Key $candidate.plugin -Context "candidate at $($resolution.path)"
            $candidate.sha256 = $candidate.sha256.ToLowerInvariant()
        }
        if (-not $owners.Contains($resolution.selectedPlugin)) {
            throw "Selected owner '$($resolution.selectedPlugin)' is missing from candidates for '$($resolution.path)'."
        }
    }
    return $configuration
}
