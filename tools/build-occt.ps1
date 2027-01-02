<#
.SYNOPSIS
Optional, reproducible build of the pinned OCCT 8.0.2 dependency (shared, MSVC x64, Ninja).

.DESCRIPTION
Run from an x64 Visual Studio developer shell (see docs/DEVELOPMENT_SETUP.md).
Downloads the codeload archive of the exact pinned commit unless it is already
cached, verifies its SHA-256, extracts it when no source directory exists, then
configures and builds one configuration. With -Offline nothing is downloaded.
An existing source directory is reused as is: only its version is checked, so
delete it to force a fresh extraction from the verified archive.

Use a short ASCII path. If the checkout path is long or has non-ASCII
characters, map it first and run from the mapped drive, for example
  subst A: <checkout>; A:; tools\build-occt.ps1

.EXAMPLE
tools\build-occt.ps1 -Configuration Release
tools\build-occt.ps1 -Configuration Debug -Offline
#>
[CmdletBinding()]
param(
    [ValidateSet('Release', 'Debug')]
    [string]$Configuration = 'Release',
    [switch]$Offline,
    [string]$ArchivePath,
    [string]$SourceDir,
    [string]$BuildDir,
    [ValidateRange(1, 7)]
    [int]$Jobs = 7
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$Commit = '83f9abe9477af36e4ca218e1468068aed052779f'  # tag V8_0_2
$ArchiveSha256 = 'bfa7135a86b3c88db174637e5aa5eda72a32a21951b14ae82c79df6d7ffd4d8b'
$Url = "https://codeload.github.com/Open-Cascade-SAS/OCCT/tar.gz/$Commit"

$cache = Join-Path (Split-Path -Parent $PSScriptRoot) 'build'
if (-not $ArchivePath) { $ArchivePath = Join-Path $cache 'occt.tar.gz' }
if (-not $SourceDir) { $SourceDir = Join-Path $cache 'occt-src' }
if (-not $BuildDir) { $BuildDir = Join-Path $cache "occt-$Configuration" }
$ArchivePath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ArchivePath)
$SourceDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($SourceDir)
$BuildDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($BuildDir)
if ("$SourceDir$BuildDir" -match '[^\x20-\x7E]') {
    Write-Warning 'Non-ASCII build paths; map the checkout to a short ASCII drive (see Get-Help).'
}

function Invoke-Native([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed with exit code $LASTEXITCODE" }
}

foreach ($tool in 'cl', 'cmake', 'ninja') {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "$tool is not on PATH. Run from an x64 Visual Studio developer shell."
    }
}
if ($env:VSCMD_ARG_TGT_ARCH -ne 'x64') {
    throw "The developer shell must target x64, not '$env:VSCMD_ARG_TGT_ARCH'."
}

if (-not (Test-Path -LiteralPath $SourceDir)) {
    if (-not (Test-Path -LiteralPath $ArchivePath)) {
        if ($Offline) { throw "Offline: no cached archive at $ArchivePath" }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $ArchivePath) | Out-Null
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'
        $partial = "$ArchivePath.partial"
        Invoke-WebRequest -Uri $Url -OutFile $partial -UseBasicParsing
        Move-Item -LiteralPath $partial -Destination $ArchivePath
    }
    $actual = (Get-FileHash -LiteralPath $ArchivePath -Algorithm SHA256).Hash
    if ($actual -ne $ArchiveSha256) {
        throw "SHA-256 mismatch for $ArchivePath`n expected $ArchiveSha256`n actual   $actual"
    }
    # Extract beside the target, so an interrupted run never looks complete.
    $staging = "$SourceDir.partial-$([Guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Path $staging | Out-Null
    # Windows tar, not a GNU tar from PATH, which misreads drive letters.
    Invoke-Native "$env:SystemRoot\System32\tar.exe" @('-xzf', $ArchivePath, '-C', $staging, '--strip-components=1')
    Move-Item -LiteralPath $staging -Destination $SourceDir
}

$version = Get-Content -LiteralPath (Join-Path $SourceDir 'adm\cmake\version.cmake') -Raw
if ($version -notmatch 'OCC_VERSION_MAJOR 8\s*\)' -or
    $version -notmatch 'OCC_VERSION_MINOR 0\s*\)' -or
    $version -notmatch 'OCC_VERSION_MAINTENANCE 2\s*\)') {
    throw "$SourceDir is not OCCT 8.0.2"
}

# Only the listed toolkits and what OCCT's own dependency resolution adds.
Invoke-Native cmake @(
    '-S', $SourceDir, '-B', $BuildDir, '-G', 'Ninja',
    "-DCMAKE_BUILD_TYPE=$Configuration",
    '-DBUILD_LIBRARY_TYPE=Shared',
    '-DBUILD_USE_PCH=ON',
    '-DBUILD_RELEASE_DISABLE_EXCEPTIONS=OFF',
    '-DBUILD_MODULE_FoundationClasses=OFF',
    '-DBUILD_MODULE_ModelingData=OFF',
    '-DBUILD_MODULE_ModelingAlgorithms=OFF',
    '-DBUILD_MODULE_Visualization=OFF',
    '-DBUILD_MODULE_ApplicationFramework=OFF',
    '-DBUILD_MODULE_DataExchange=OFF',
    '-DBUILD_MODULE_Draw=OFF',
    '-DBUILD_ADDITIONAL_TOOLKITS=TKPrim TKBO TKBool TKFillet TKOffset TKMesh TKDESTEP',
    '-DUSE_FREETYPE=OFF',
    '-DUSE_TK=OFF',
    '-DUSE_OPENGL=OFF',
    '-DUSE_TBB=OFF',
    '-DCMAKE_EXPORT_COMPILE_COMMANDS=ON',
    '-DCMAKE_EXPORT_NO_PACKAGE_REGISTRY=ON'  # no writes to the user registry
)
Invoke-Native cmake @('--build', $BuildDir, '--parallel', "$Jobs",
    '--target', 'TKDESTEP', 'TKBO', 'TKBool', 'TKFillet', 'TKOffset', 'TKMesh', 'TKPrim')

# Report the consumer paths from what was produced rather than assuming a layout.
function Find-OutputDir([string]$Name) {
    $found = @(Get-ChildItem -LiteralPath $BuildDir -Recurse -File -Filter $Name)
    if ($found.Count -ne 1) { throw "Expected one $Name under $BuildDir, found $($found.Count)" }
    $found[0].DirectoryName
}

Write-Output 'Configure AtlasCAD with:'
Write-Output "  -DCMAKE_BUILD_TYPE=$Configuration"
Write-Output "  -DOCCT_INCLUDE_DIR=`"$(Find-OutputDir 'Standard_Version.hxx')`""
Write-Output "  -DOCCT_LIBRARY_DIR=`"$(Find-OutputDir 'TKernel.lib')`""
Write-Output "  -DOCCT_BIN_DIR=`"$(Find-OutputDir 'TKernel.dll')`""
