# AtlasCAD Development Setup

**Scope** Phase 1 portable command-line proof. See [progress](PROGRESS.md) for verified runs.

## Verified Windows host

Checked on Windows 11 Pro x64.

- Git 2.40.0.windows.1
- MinGW g++ 12.2 on PATH
- VS 2022 Community 17.5.33530.505, detected by `vswhere`, with C++ tools 14.35.32215
- Windows SDK 10.0.22000.0
- Bundled CMake 3.25.1-msvc1 and Ninja 1.11.0

`cl`, `cmake`, `ninja` and `swift` are not on the normal PATH. OCCT is not verified as installed.

## Tool discovery

Run in PowerShell to enter an [x64 developer environment](https://learn.microsoft.com/en-us/cpp/build/building-on-the-command-line). Set both architectures, because the default may be x86.

```powershell
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$env:PATH = (Split-Path -Parent $vswhere) + ';' + $env:PATH
& "$vs\Common7\Tools\Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
Get-Command cl, cmake, ctest, ninja
$env:VSCMD_ARG_TGT_ARCH
cmake --version
ctest --version
ninja --version
```

The session-only PATH change lets the developer shell find its own copy of `vswhere`. The target should be `x64`. MinGW can remain visible on PATH. Do not mix its libraries with MSVC binaries, since their C++ ABIs differ. Build all C++ dependencies with a compatible toolset, architecture and runtime, and use a fresh build directory after changing compilers.

## Build and test the portable proof

Use C++17, [CMake with MSVC](https://learn.microsoft.com/en-us/cpp/build/cmake-projects-in-visual-studio), [CTest](https://cmake.org/cmake/help/latest/manual/ctest.1.html) and [OCCT V8_0_2](https://github.com/Open-Cascade-SAS/OCCT/releases/tag/V8_0_2). CMake 3.25 or newer is required. Run the following in the developer environment above. Use a short ASCII checkout path. For a path containing non-ASCII characters, the following optional mapping assumes drive A is unused.

```powershell
# Start in the repository root
if (Test-Path A:\) { throw 'Choose an unused drive letter' }
subst.exe A: "$PWD"
if ($LASTEXITCODE -ne 0) { throw 'Drive mapping failed' }
Push-Location A:\
```

Keep the same absolute path on later builds. Generated OCCT headers reference the source directory. Use a fresh cache when changing paths or toolsets. The first dependency build fetches the source archive, verifies its SHA-256 and compiles the required toolkits. Both configurations can reuse the same extracted source. On subsequent runs add `-Offline` to prevent network access. The script trusts an existing extracted directory after checking its version. Use a fresh source directory for provenance checks.

```powershell
.\tools\build-occt.ps1 -Configuration Release
.\tools\test-proof.ps1 -Configuration Release
.\tools\build-occt.ps1 -Configuration Debug -Offline
.\tools\test-proof.ps1 -Configuration Debug
```

The dependency build uses up to seven concurrent jobs. Lower `-Jobs` on memory-constrained hosts. The proof script configures Ninja, builds, runs CTest, in Release also prints the times of the shell, sweep and loft checks, then writes a verified `fixture.step` to `build/atlas-Release` or `build/atlas-Debug`. That name is reserved for generated output and may be replaced. To repeat from a clean application build, supply a new directory, for example `-BuildDir build/review-Release`. The OCCT binaries stay cached. Use `ctest --test-dir build/atlas-Release -V` for detailed test output, including any skipped checks.

The export wrapper runs the proof twice, first to stage the exact B-Rep and then to re-read it in a fresh process. Only successful validation permits renaming the sibling file over the destination. The adapter limits inputs to 8 MiB, one solid and millimetre units. This fixture verifier is for trusted test data. It is not a general file importer.

### Drag benchmark

`atlas_drag_benchmark` is built with the proof. It drags 20 joined rectangles and a chain of 200 linked lines, once with a full solve for every frame and once with one drag session, and prints the median time of both. It fails if their geometry differs by more than 1e-6 mm. Use a Release build and close other heavy programs. The default of 60 frames takes about 20 seconds.

```powershell
$env:PATH = "$(Split-Path (Get-ChildItem build\occt-Release -Recurse -Filter TKernel.dll).FullName);$env:PATH"
.\build\atlas-Release\atlas_drag_benchmark.exe --frames 60
```

CTest runs it with a few frames only, to check that it works.

When finished, release only the mapping created above. Remap the same letter before reusing those builds.

```powershell
Pop-Location
subst.exe A: /D
```

## Windows limits

Windows can host portable geometry, solver, document and file format tests. It cannot run Xcode or the iPad Simulator. The proposed signing and device test workflow uses Xcode on macOS. [Swift for Windows](https://www.swift.org/install/windows/) does not supply the iPadOS SDK. Apple's optional [Metal Developer Tools for Windows](https://developer.apple.com/metal/tools/) can compile shaders but cannot validate iPad rendering.

## Later Apple environment

This work needs a Mac with a compatible Xcode. For example, Apple's [requirements](https://developer.apple.com/xcode/system-requirements/) list macOS Tahoe 26.6 or later for Xcode 27.3. This is not a version choice. Recheck when Phase 2 starts.

| Signing route | Limit | Selection |
| --- | --- | --- |
| [Free account](https://developer.apple.com/help/account/basics/about-your-developer-account) | Profile lasts 7 days, then rebuild and reinstall | Pending |
| [Paid ad hoc](https://developer.apple.com/help/account/devices/devices-overview/) | Registered devices and paid membership | Unselected |
| [Paid TestFlight](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/) | Builds testable for up to 90 days | Unselected |

## Later validation

1. Build simulator arm64 and device arm64 separately, including OCCT. Their binaries are not interchangeable.
2. Configure signing and enable [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) on the iPad.
3. Run [XCTest](https://developer.apple.com/documentation/xctest) suites on both, recording results separately.
4. On a physical iPad with networking off, check Metal rendering and STEP export and reimport.
5. Use disposable documents for interruption and corrupt input tests. Back up valuable data before reinstalling, since removing an app deletes its local data. Confirm that failures preserve the last valid document.

No Apple build, signing, simulator or device result is claimed.
