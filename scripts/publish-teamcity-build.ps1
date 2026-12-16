#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$DropDirectory
)

. "$PSScriptRoot/common.ps1"

$drop = (Resolve-Path -LiteralPath $DropDirectory).Path
$manifests = @(Get-ChildItem -LiteralPath $drop -Recurse -File -Filter 'manifest.json')
if ($manifests.Count -ne 1) {
    throw 'Expected exactly one manifest.json from the selected TeamCity artifact dependency.'
}

& "$PSScriptRoot/publish-release.ps1" -DropDirectory $manifests[0].DirectoryName -Publish
