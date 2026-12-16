#requires -Version 7.2
[CmdletBinding()]
param([Parameter(Mandatory)][string]$BuildDirectory)
. "$PSScriptRoot/common.ps1"

$run = (Resolve-Path -LiteralPath $BuildDirectory).Path
$build = Get-Content -LiteralPath (Join-Path $run 'build.json') -Raw | ConvertFrom-Json
Assert-PackageId $build.PackageId
if ($build.PackageVersion -notmatch '^[0-9]+\.[0-9]+\.(?:[1-9][0-9]*|0-local\.[a-f0-9]{12})$') {
    throw 'The build record contains an invalid package version.'
}
$web = Join-Path $run 'source/RockWeb'

$required = @(
    'Default.aspx', 'Global.asax', 'App_Code/Global.asax.cs', 'web.config',
    'web.ConnectionStrings.config.example', 'Bin/Rock.dll', 'Bin/Rock.Blocks.dll',
    'Bin/Rock.Migrations.dll', 'Bin/Rock.WebStartup.dll', 'Bin/Rock.Version.dll',
    'Bin/Newtonsoft.Json.dll', 'Bin/EntityFramework.dll', 'Bin/roslyn/csc.exe',
    'Obsidian/obsidian-core.js', 'Obsidian/obsidian-vendor.js',
    'Obsidian/obsidian-vendor.min.css', 'Obsidian/Utility.js',
    'Scripts/Rock/realtime.js', 'Scripts/Rock/Monaco/monaco.js',
    'Scripts/Rock/UI/structuredcontenteditor/editor.js'
)
foreach ($file in $required) {
    $item = Get-Item -LiteralPath (Join-Path $web $file) -ErrorAction SilentlyContinue
    if (!$item -or $item.PSIsContainer -or $item.Length -eq 0) { throw "Required deployment file missing or empty: $file." }
}
foreach ($directory in @('Obsidian/Blocks', 'Obsidian/Reporting')) {
    if (!(Test-Path (Join-Path $web $directory) -PathType Container) -or
        !(Get-ChildItem (Join-Path $web $directory) -File -Filter '*.js' -Recurse | Where-Object Length -gt 0 | Select-Object -First 1)) {
        throw "No generated JavaScript found under $directory."
    }
}

# The styles compiler writes over parts of the Web Site tree. Check its generated v2 stylesheet.
$styles = Get-ChildItem -LiteralPath (Join-Path $web 'Styles') -File -Filter '*.css' -Recurse |
    Where-Object { $_.Length -gt 0 -and $_.DirectoryName -match '[/\\]styles-v2($|[/\\])' } | Select-Object -First 1
if (!$styles) { throw 'No generated v2 CSS found under RockWeb/Styles/styles-v2.' }

$drop = Join-Path $run 'drop'
if (Test-Path -LiteralPath $drop) { throw "Build already has a packaged output at $drop." }
$staging = New-RunDirectory (Join-Path $run "package-$([guid]::NewGuid().ToString('N'))")
try {
    $publish = New-Item -ItemType Directory -Path (Join-Path $staging 'publish')
    $files = Get-ChildItem -LiteralPath $web -File -Force -Recurse
    foreach ($file in $files) {
        $relative = [IO.Path]::GetRelativePath($web, $file.FullName)
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Unexpected linked file in RockWeb: $relative." }
        if ($relative -match '(?i)(^|[/\\])(\.git|\.vs|node_modules)([/\\]|$)' -or
            $file.Name -in @('.gitignore', '.gitattributes', 'Settings.StyleCop', 'tsconfig.json',
                'packages.config', 'vwd.webinfo', 'app_offline.htm', 'web.ConnectionStrings.config') -or
            $file.Extension -in @('.refresh', '.pdb', '.suo', '.user')) {
            continue
        }
        $destination = Join-Path $publish.FullName $relative
        [IO.Directory]::CreateDirectory((Split-Path -Parent $destination)) | Out-Null
        [IO.File]::Copy($file.FullName, $destination)
    }

    $webConfig = Join-Path $publish.FullName 'web.config'
    $xml = [xml]::new()
    $xml.PreserveWhitespace = $true
    $xml.Load($webConfig)
    $connection = $xml.SelectSingleNode('/configuration/connectionStrings')
    if (!$connection -or $connection.GetAttribute('configSource') -ine 'web.ConnectionStrings.config' -or
        $connection.SelectSingleNode('*') -or $xml.SelectSingleNode('/configuration/location/connectionStrings')) {
        throw 'Rock connection configuration changed. Review the package before distributing it.'
    }

    $xml.SelectSingleNode('/configuration/system.web/compilation').SetAttribute('debug', 'false')
    foreach ($key in @('PasswordKey', 'DataEncryptionKey', 'AzureSignalRAccessKey')) {
        $setting = $xml.SelectSingleNode("/configuration/appSettings/add[@key='$key']")
        if (!$setting) { throw "Rock app setting $key is missing. Review the deployment configuration template." }
        $setting.SetAttribute('value', "#{Rock.$key}")
    }
    $machineKey = $xml.SelectSingleNode('/configuration/system.web/machineKey')
    $machineKey.SetAttribute('validationKey', '#{Rock.MachineValidationKey}')
    $machineKey.SetAttribute('decryptionKey', '#{Rock.MachineDecryptionKey}')
    $xml.Save($webConfig)

    $handoff = New-Item -ItemType Directory -Path (Join-Path $staging 'drop')
    $packageFile = "$($build.PackageId).$($build.PackageVersion).zip"
    $zip = Join-Path $handoff.FullName $packageFile
    [IO.Compression.ZipFile]::CreateFromDirectory($publish.FullName, $zip, [IO.Compression.CompressionLevel]::Optimal, $false)
    $build | Add-Member -NotePropertyName PackageFile -NotePropertyValue $packageFile
    $build | Add-Member -NotePropertyName PackageSha256 -NotePropertyValue (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
    $build | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $handoff.FullName 'manifest.json') -Encoding utf8
    [IO.Directory]::Move($handoff.FullName, $drop)
    Write-Host "Packaged $drop/$packageFile."
}
finally {
    Remove-Item -LiteralPath $staging -Recurse -Force
}
