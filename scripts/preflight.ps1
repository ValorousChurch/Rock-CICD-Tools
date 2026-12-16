function Get-WindowsBuildTools {
    if (!$IsWindows) { throw 'Rock compilation requires Windows and a Visual Studio installation with Web Site support.' }

    $locator = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (!(Test-Path -LiteralPath $locator -PathType Leaf)) { throw 'Install Visual Studio with the ASP.NET and web development workload.' }
    $installation = Invoke-Native $locator @(
        '-latest', '-products', '*', '-version', "[$($BuildDefaults.MinimumVisualStudio),)",
        '-requires', 'Microsoft.VisualStudio.Component.NuGet', 'Microsoft.VisualStudio.Component.Web',
        'Microsoft.Net.Component.4.7.2.TargetingPack', '-property', 'installationPath'
    )
    if (!$installation) { throw 'Visual Studio with ASP.NET and web development and the .NET Framework 4.7.2 targeting pack is required.' }

    $msbuild = Join-Path $installation 'MSBuild/Current/Bin/MSBuild.exe'
    $devenv = Join-Path $installation 'Common7/IDE/devenv.com'
    foreach ($path in @($msbuild, $devenv)) {
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Required Visual Studio tool missing at $path." }
    }

    $dotnet = Get-Executable 'dotnet.exe'
    $sdks = Invoke-Native $dotnet @('--list-sdks')
    if (!($sdks -match "^$($BuildDefaults.DotNetSdkMajor)\.")) {
        throw "Install .NET SDK $($BuildDefaults.DotNetSdkMajor).x for the Rock solution."
    }
    $node = Get-Executable 'node.exe'
    $nodeVersion = Invoke-Native $node @('--version')
    if ($nodeVersion -notmatch "^v$($BuildDefaults.NodeMajor)\.") {
        throw "Expected Node.js $($BuildDefaults.NodeMajor).x; found $nodeVersion."
    }
    $npm = Get-Executable 'npm.cmd'
    $npmVersion = Invoke-Native $npm @('--version')
    if ($npmVersion -notmatch "^$($BuildDefaults.NpmMajor)\.") {
        throw "Expected npm $($BuildDefaults.NpmMajor).x for the checked-in Rock lockfiles; found $npmVersion."
    }
    Write-Host "Visual Studio at $installation. Node $nodeVersion. npm $npmVersion."
    @{
        MSBuild = $msbuild
        Devenv = $devenv
        NuGet = Get-Executable 'nuget.exe'
        Npm = $npm
    }
}
