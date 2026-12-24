# Builds the Windows app and packages it into dist/: an installer and a portable zip.
#   .\scripts\build-windows.ps1            build and package
#   .\scripts\build-windows.ps1 -Install   also install it for the current user
# Needs the .NET 10 SDK and the Visual Studio C++ build tools.
param([switch]$Install)
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot
$project = Join-Path $root 'windows\Zhiyue.csproj'
$publish = Join-Path $root 'windows\bin\publish'
$dist = Join-Path $root 'dist'

# A .NET 10 SDK, from the per-user folder or PATH.
$dotnet = @("$env:LOCALAPPDATA\Microsoft\dotnet\dotnet.exe", (Get-Command dotnet -ErrorAction Ignore).Source) |
    Where-Object { $_ -and (Test-Path $_) -and ((& $_ --list-sdks) -match '^10\.') } | Select-Object -First 1
if (-not $dotnet) { throw 'The .NET 10 SDK is required: https://dotnet.microsoft.com/download' }

# The native compiler finds the Visual C++ linker through vswhere.
$env:PATH = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer;$env:PATH"
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
if (Test-Path $publish) { Remove-Item $publish -Recurse -Force }
& $dotnet publish $project -c Release -nologo -v minimal -o $publish
if ($LASTEXITCODE -ne 0) { throw 'Build failed.' }

$properties = (& $dotnet msbuild $project -getProperty:Version -getProperty:NuGetPackageRoot | ConvertFrom-Json).Properties
$version = $properties.Version
New-Item -ItemType Directory -Force $dist | Out-Null

$zip = Join-Path $dist "Zhiyue_${version}_x64-portable.zip"
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive (Join-Path $publish '*') $zip

$setup = Join-Path $dist "Zhiyue_${version}_x64-setup.exe"
$compiler = Get-ChildItem (Join-Path $properties.NuGetPackageRoot 'tools.innosetup\*\tools\ISCC.exe') | Select-Object -Last 1
& $compiler /Qp "/DAppVersion=$version" "/DSourceDir=$publish" "/DOutputDir=$dist" (Join-Path $root 'windows\installer.iss')
if ($LASTEXITCODE -ne 0) { throw 'Packaging failed.' }
Get-Item $setup, $zip | ForEach-Object { '{0}  {1:N1} MB' -f $_.FullName, ($_.Length / 1MB) }

if ($Install) {
    $process = Start-Process $setup '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw 'Not installed. If Zhiyue is running, close it and try again.' }
    Write-Host 'Installed.'
}
