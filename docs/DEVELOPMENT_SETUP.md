# AtlasCAD Development Setup

**Status** Phase 0 proposal, pending Product Owner approval. No project build commands exist. No dependencies were installed and no product builds were run.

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

## Proposed portable proof

Subject to approval, use C++17, [CMake with MSVC](https://learn.microsoft.com/en-us/cpp/build/cmake-projects-in-visual-studio), [CTest](https://cmake.org/cmake/help/latest/manual/ctest.1.html) and [OCCT V8_0_2](https://github.com/Open-Cascade-SAS/OCCT/releases/tag/V8_0_2). See the [OCCT build guide](https://dev.opencascade.org/doc/overview/html/build_upgrade__building_occt.html).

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
