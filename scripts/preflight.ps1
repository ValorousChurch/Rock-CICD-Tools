function Get-WindowsBuildTools {
    if (!$IsWindows) { throw 'Rock compilation requires Windows MSBuild and the .NET Framework ASP.NET compiler.' }

    $locator = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (!(Test-Path -LiteralPath $locator -PathType Leaf)) { throw 'Install Visual Studio Build Tools with the Web development build tools workload.' }
    $installation = Invoke-Native $locator @(
        '-latest', '-products', '*', '-version', "[$($BuildDefaults.MinimumVisualStudio),)",
        '-requires', 'Microsoft.Component.MSBuild', 'Microsoft.Net.Component.4.7.2.TargetingPack',
        '-property', 'installationPath'
    )
    if (!$installation) { throw "Install Visual Studio or Visual Studio Build Tools $($BuildDefaults.MinimumVisualStudio) or later with MSBuild and the .NET Framework 4.7.2 targeting pack." }

    # Prefer the 64-bit tool on x64, matching the Visual Studio 2022 IDE build.
    $msbuild = Join-Path $installation 'MSBuild/Current/Bin/amd64/MSBuild.exe'
    if (!(Test-Path -LiteralPath $msbuild -PathType Leaf)) {
        $msbuild = Join-Path $installation 'MSBuild/Current/Bin/MSBuild.exe'
    }
    if (!(Test-Path -LiteralPath $msbuild -PathType Leaf)) { throw "MSBuild is missing at '$msbuild'." }

    $dotnet = Get-Executable 'dotnet.exe'
    $sdks = Invoke-Native $dotnet @('--list-sdks')
    if (!($sdks -match "^$($BuildDefaults.DotNetSdkMajor)\.")) {
        throw "Install .NET SDK $($BuildDefaults.DotNetSdkMajor).x for the Rock solution."
    }
    $node = Get-Executable 'node.exe'
    $nodeVersion = Invoke-Native $node @('--version')
    if ($nodeVersion -notmatch "^v$($BuildDefaults.NodeMajor)\.") {
        throw "Expected Node.js $($BuildDefaults.NodeMajor).x. '$node' reported $nodeVersion."
    }
    $npm = Get-Executable 'npm.cmd'
    $npmVersion = Invoke-Native $npm @('--version')
    if ($npmVersion -notmatch "^$($BuildDefaults.NpmMajor)\.") {
        throw "Expected npm $($BuildDefaults.NpmMajor).x for the checked-in Rock lockfiles. '$npm' reported $npmVersion. Node.js $nodeVersion resolved to '$node'."
    }
    Write-Host "Using MSBuild at '$msbuild'."
    Write-Host "Node.js $nodeVersion at '$node'. npm $npmVersion via '$npm'."
    @{
        MSBuild = $msbuild
        NuGet = Get-Executable 'nuget.exe'
        Npm = $npm
    }
}
