<#
.SYNOPSIS
Builds AtlasCAD, runs CTest and exports a verified fixture.step.

.DESCRIPTION
Run from an x64 Visual Studio developer shell, in a short ASCII checkout, after
tools/build-occt.ps1 has built the same configuration into build/occt-<cfg>.
A relative -BuildDir is resolved against the current location; the default is
build/atlas-<cfg> in the repository. The artifact is <BuildDir>/fixture.step.

.EXAMPLE
tools\test-proof.ps1 -Configuration Release
tools\test-proof.ps1 -Configuration Debug -BuildDir build\clean-debug
#>
[CmdletBinding()]
param(
    [ValidateSet('Release', 'Debug')]
    [string]$Configuration = 'Release',
    [string]$BuildDir
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
# Canonical spelling: the value is case-sensitive further down.
$Configuration = @{ release = 'Release'; debug = 'Debug' }[$Configuration]

function Invoke-Native([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed with exit code $LASTEXITCODE" }
}

foreach ($tool in 'cl', 'cmake', 'ctest', 'ninja') {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "$tool is not on PATH. Run from an x64 Visual Studio developer shell."
    }
}
if ($env:VSCMD_ARG_TGT_ARCH -ne 'x64') {
    throw "The developer shell must target x64, not '$env:VSCMD_ARG_TGT_ARCH'."
}

$repo = Split-Path -Parent $PSScriptRoot
$occt = Join-Path $repo "build\occt-$Configuration"
if (-not $BuildDir) { $BuildDir = Join-Path $repo "build\atlas-$Configuration" }
$BuildDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($BuildDir)
if ("$repo$BuildDir" -match '[^\x20-\x7E]') {
    Write-Warning 'Non-ASCII build paths; map the checkout to a short ASCII drive with subst.'
}

$cache = Join-Path $occt 'CMakeCache.txt'
if (-not (Test-Path -LiteralPath $cache)) {
    throw "No OCCT build at $occt. Run tools\build-occt.ps1 -Configuration $Configuration first."
}
$settings = @(Get-Content -LiteralPath $cache)
if (-not ($settings -cmatch "^CMAKE_BUILD_TYPE:\w+=$Configuration$")) {
    throw "$cache is not a $Configuration build."
}
if (-not ($settings -cmatch '^BUILD_RELEASE_DISABLE_EXCEPTIONS:\w+=OFF$')) {
    throw "$cache must have BUILD_RELEASE_DISABLE_EXCEPTIONS=OFF (OCCT checks enabled)."
}

# Found, not assumed: the layout may carry a 'd' suffix (bind, libd).
function Find-OcctDir([string]$Name) {
    $found = @(Get-ChildItem -LiteralPath $occt -Recurse -File -Filter $Name)
    if ($found.Count -ne 1) { throw "Expected one $Name under $occt, found $($found.Count)" }
    $found[0].DirectoryName.Replace('\', '/')
}

$include = Find-OcctDir 'Standard_Version.hxx'
$library = Find-OcctDir 'TKernel.lib'
$bin = Find-OcctDir 'TKernel.dll'

$source = $repo.Replace('\', '/')
$build = $BuildDir.Replace('\', '/').TrimEnd('/')
$artifact = "$build/fixture.step"

$oldPath = $env:PATH
try {
    $env:PATH = "$($bin.Replace('/', '\'));$oldPath"
    Invoke-Native cmake @(
        '-S', $source, '-B', $build, '-G', 'Ninja',
        "-DCMAKE_BUILD_TYPE=$Configuration",
        '-DBUILD_TESTING=ON',
        "-DOCCT_INCLUDE_DIR=$include",
        "-DOCCT_LIBRARY_DIR=$library",
        "-DOCCT_BIN_DIR=$bin"
    )
    Invoke-Native cmake @('--build', $build)
    Invoke-Native ctest @('--test-dir', $build, '--output-on-failure', '--no-tests=error')
    # CTest hides the output of passing tests, and Debug times mean nothing.
    if ($Configuration -eq 'Release') { Invoke-Native "$build/atlas_check_benchmark.exe" @() }
    Invoke-Native cmake @(
        "-DPROGRAM=$build/atlas_proof.exe",
        "-DOUTPUT=$artifact",
        '-P', "$source/tools/export.cmake"
    )
} finally {
    $env:PATH = $oldPath
}
Write-Output "Verified artifact: $artifact"
