# Progress

## 2027-01-02 · What the shell, sweep and loft checks cost

The core can now make a shell, a sweep and a loft, and refuses a wrong result with a plain reason ([#34](https://github.com/povlabs/AtlasCAD/issues/34)). The app has no command for them yet.

**Extra time per rebuild today: none, by design.** Extrude, cut and the other steps of a part do not call the new checks, so neither does a rebuild of the bearing flange. The table shows what one step of each kind would add once the app has it.

| Part | OCCT | Checks |
| --- | --- | --- |
| Shell, box 40 x 30 x 20 mm with 2 mm walls | 4.579 ms | 6.246 ms |
| Sweep, round profile of radius 5 mm around a 15 mm bend | 0.658 ms | 2.642 ms |
| Sweep, spring of 10 turns | 41.505 ms | 47.316 ms |
| Loft, 20 mm square to 10 mm square | 2.055 ms | 60.263 ms |
| Whole flange rebuild, for scale | 29.364 ms | Not called |

The loft checks take longest compared with OCCT's own work. They always include OCCT's self-intersection test.

Measured with `atlas_check_benchmark`, which prints the median of nine runs: Release, MSVC 19.44.35230, OCCT 8.0.2, on a shared GitHub-hosted Windows machine. The program ran once, in run [53254986532](https://github.com/povlabs/AtlasCAD/actions/runs/53254986532) at commit `be6c962`. All 12 CTest suites passed in the same run. The coordinating thread read the values from GitHub.

**iPad device build size.** These are two different things. The app calls none of the new tools, so its own size does not show what they will cost. The estimate compares two stripped test libraries for the device, one with today's functions and one that also holds the three tools. It is not the size of an app.

| App executable | Size | Run and commit |
| --- | --- | --- |
| Before the new libraries | 24,973,872 bytes | [53257273186](https://github.com/povlabs/AtlasCAD/actions/runs/53257273186), `032cb02`: `master` at `42af8e3` plus one line that prints the size |
| After | 24,973,872 bytes | [53280743373](https://github.com/povlabs/AtlasCAD/actions/runs/53280743373), `6cdc2ec`: `42af8e3` plus this work |

The app did not grow, because the linker leaves the unused tools out.

| Linked test library, an estimate of the later cost | Size | Run and commit |
| --- | --- | --- |
| With today's functions | 16,872,664 bytes | [53254989358](https://github.com/povlabs/AtlasCAD/actions/runs/53254989358), `be6c962` |
| With shell, sweep and loft too | 21,813,416 bytes | The same run |
| Difference | 4,940,752 bytes, about 4.9 MB | |

All four are unsigned arm64 device builds in Release with OCCT 8.0.2, made with Xcode 26.6 (17F113) on GitHub-hosted `macos-26` Macs. The coordinating thread read the values from GitHub. [package-ipa.sh](../tools/apple/package-ipa.sh) prints the app size and both library sizes. Older entries give the size of the zipped app, which is a different number.

Not measured: any of these times on a real iPad.

## 2027-01-02 · STEP import

An empty part can take the exact solid of a STEP file as its first step ([#23](https://github.com/povlabs/AtlasCAD/issues/23), [D15](DECISIONS.md)). The coordinating thread reported these runs on the issue for the core part, at commit `2082c55`:

| Check at `2082c55` | Result |
| --- | --- |
| Windows, Release, run [53230905710](https://github.com/povlabs/AtlasCAD/actions/runs/53230905710) | All 10 CTest suites passed, including `import` with the NX and SolidWorks files |
| Hosted Mac, run [53230909033](https://github.com/povlabs/AtlasCAD/actions/runs/53230909033) | Passed |

The app part was then tested at `131e7ea`, in run [53237844602](https://github.com/povlabs/AtlasCAD/actions/runs/53237844602) on a hosted Mac with the real core. All 55 simulator tests passed, including the 10 import tests. The run is red, because its screenshot step timed out. This is the state before the new workspace ([#43](https://github.com/povlabs/AtlasCAD/pull/43)) was merged in.

Not verified: import in the new workspace with the real core, the system file picker, and anything on the iPad itself.

## 2027-01-02 · Which points and sizes can still move

A full solve now also reports, for each entity, whether its start, end, centre or radius can still move ([#25](https://github.com/povlabs/AtlasCAD/issues/25)). The C call is `atlas_sketch_analyze`, and the app's solved sketch carries the result. No colours changed.

| Sketches from the #5 report | Reported as free |
| --- | --- |
| Nine fully defined ones, five of them with repeated constraints | Nothing |
| Four under-defined ones | Exactly the expected points and sizes |
| Level line on the origin with length 100 and horizontal distance 100 | Nothing |
| Slot built from lines and circles, one diameter given | The second circle's radius and both ends of both lines. One freedom is left. |

Each was solved as drawn and again drawn slightly off. The level line was also checked from 0.05 mm to 10 m, and the slot at three sizes. The two slots that need an angle constraint are left out, because AtlasCAD has none yet. [Known issues](KNOWN_ISSUES.md) lists the limits.

All 9 CTest suites passed on the Windows machine named below, in Release from a clean application build and in Debug. The Swift wrapper and its test were written on Windows, so they were not compiled or run there.

## 2027-01-02 · One solver for a whole sketch drag

A drag now prepares PlaneGCS once and then only moves the target ([#25](https://github.com/povlabs/AtlasCAD/issues/25)). "Before" solves the sketch from scratch for every frame, as the app did. "After" uses one drag session.

| Sketch | Values | Constraints | Setup, once | Median frame before | Median frame after | Largest difference |
| --- | --- | --- | --- | --- | --- | --- |
| 20 rectangles, each joined to the one before at a corner | 320 | 179 | 22.9 ms | 22.6 ms | 0.49 ms | 0 mm |
| Chain of 200 linked lines | 800 | 532 | 273.5 ms | 299.6 ms | 30.1 ms | 0 mm |

Measured with `atlas_drag_benchmark`, 60 frames, one run with no other build or test started by the author: AMD Ryzen 7 5800HS, Windows 11 Pro 10.0.26300, MSVC 19.35.32217.1, Release (`/O2`). [Development setup](DEVELOPMENT_SETUP.md#drag-benchmark) says how to repeat it. The long chain is still slower than the 16.7 ms that 60 frames a second allow, see [known issues](KNOWN_ISSUES.md).

All 9 CTest suites passed on that machine in Release, from a clean application build, and in Debug.

**iPad drag times: not yet measured.** The Swift changes and their tests were written on Windows, so they were not compiled or run there.

## 2026-12-31 · Hosted Apple check moved to Xcode 26.6 and iOS 26

The hosted check now builds with Xcode 26.6 and tests on an iOS 26 iPad simulator ([#10](https://github.com/povlabs/AtlasCAD/issues/10)). The app code and the minimum version did not change.

The values come from the full build of the workflow pull request [#14](https://github.com/povlabs/AtlasCAD/pull/14), run [52889233803](https://github.com/povlabs/AtlasCAD/actions/runs/52889233803) at commit `cfb277d`, as the coordinating thread read them from GitHub. The merged commit `073aa98` differs from it only in two documentation files. The result of the later run on `master` is not recorded here.

| Check at `cfb277d` | Result |
| --- | --- |
| Hosted Mac | macOS 26.7.3, Xcode 26.6 (17F113) |
| Type check of Swift and Metal, XCFramework, unsigned app, screenshots | Passed |
| XCTest, Debug, iPad Pro 13-inch (M5) simulator, iOS 26.5 | 41 passed, 0 failed, 0 skipped |
| Minimum version | Still iOS 17.0. The XCFramework step stops if either built library has another minimum, and it passed. |

The coordinating thread compared the `part`, `sketch` and `home` screenshots with those of the last Xcode 16.4 run, [52889556008](https://github.com/povlabs/AtlasCAD/actions/runs/52889556008):

- Standard buttons are now pill-shaped. On the home screen, "Yeni parça" and the part cards have fully rounded ends. The plane buttons and "Çizimi bitir" changed the same way.
- The system blue is slightly lighter.
- The simulator is a larger iPad than before, so spacing differs.
- No text is cut off or overlapping, and the drawn part looks the same.

The owner [accepted this look](https://github.com/povlabs/AtlasCAD/issues/10) as it is on 2026-12-31. No follow-up design work is planned.

Not verified: anything on the iPad itself, and iPadOS 17, which no check covers.

## 2026-12-31 · Release 0.1 ready for the owner's device test

Authorized by [D7](DECISIONS.md). Claude wrote the code and Codex (`gpt-6.3-astra`) reviewed it in four rounds. Codex ran its own builds and probes for the core and read the Swift code. It accepted commit `094c257` for the device test.

| Check at `094c257` | Result |
| --- | --- |
| Hosted run [52858771404](https://github.com/povlabs/AtlasCAD/actions/runs/52858771404), Xcode 16.4 | Passed: type check, XCFramework, unsigned app, tests, screenshots |
| XCTest, Debug, iPad simulator, iOS 18.5, Metal validation on | 41 passed, 0 failed |
| Windows Release, 7 suites (all but pipeline) | Passed |
| Windows Debug, sketch, part and bridge | Passed. All 8 suites passed at `8c238fb` plus the group solver. |
| Unsigned app | 7,938,502 bytes, SHA-256 `4c5ee93279564157d7ad7803597a71d1bfe6620e70ace139b48372fc1105139a` |

Defects that review or the simulator found before release, all fixed with regression tests unless noted:

- A face name could outlive its face after two features merged, so a sketch could move to another face.
- Solvable dimensions were called contradictory at a level start, and freedom depended on size.
- Solving one shape nudged unrelated ones, and dragging was slow in large sketches. On Windows Release a drag with 340 lines now takes under 3 ms.
- Small cuts on large parts were refused.
- An unreadable file could be edited and overwritten, a failed save still counted as done, and a file changed elsewhere was replaced.
- A cancelled preview could return to the screen. The simulator test reproduced this one.
- Two quick deletions could cancel each other. Guarded after `094c257`, without a test of its own.

Not verified: anything on the iPad itself, Apple Pencil, frame times, parts with hundreds of steps, and STEP exchange with another CAD program. Only one body, and sketches of lines and circles, are supported.

## 2026-12-30 · Phase 2 in progress

The Product Owner authorized [D4](DECISIONS.md). Codex assigned the C bridge, Apple packaging and Metal viewport to Claude Code Opus 5.6 through T3. Separate agents own disjoint file sets. No linked Mac was listed. T3 reported agent device access disabled. Windows validation cannot close the [device gates](TASKS.md). Codex then reached its usage limit, and Claude took over coordination and review under D5.

### P2.1 · Portable bridge

Accepted on Windows. A guarded C99 interface in `bridge/` wraps the unchanged Phase 1 core. The coordinating thread, which did not write it, reviewed the code and ran `tools/test-proof.ps1` into fresh `build/accept-Release` and `build/accept-Debug` directories.

| Configuration | Clean CTest | Time | Bridge result |
| --- | --- | --- | --- |
| Release | 6/6 | 7.92 s | 22,429.203673 mm³, 7 faces, 170 vertices, 160 triangles |
| Debug | 6/6 | 15.55 s | the same |

The C consumer covers normals, winding, index bounds, buffer capacities, a STEP round trip through a non-ASCII filename, model lifetime, and null, malformed UTF-8, truncated and altered inputs. Pre-existing files survived refused exports. Limits: the interface accepts only the reference part, a crash inside OCCT is not contained, and an export needs a staging path no other process writes to.

### P2.2 · Apple packaging

Built and tested on a hosted Mac, see below. **Acceptance waits for a hosted build from scratch.** Before that run, on Windows, both scripts parsed, their pin and SHA-256 matched `build-occt.ps1`, their toolkit list matched the 23 DLLs of the Windows build, and OCCT's CMake selected UIKit and disabled desktop OpenGL for iOS. The author also ran the scripts against stubbed Apple tools, including failure paths. See the [Apple guide](APPLE_SETUP.md).

### P2.3 · Native viewport

Compiled, and all 24 XCTests passed on a simulator, see below. **Not accepted** until touch, frame times and offline use are checked on the iPad. The app reopens the saved STEP file or builds the block, draws it with Metal, supports orbit, pan, zoom and reset, replaces the saved file only after the staged copy passes every exact check, and records a 30 second orbit.

The coordinating thread read all sources and made three corrections: the Info.plist keys that expose the STEP file in the Files app, static references in the renderer's initializer that might not have compiled, and a GPU buffer copy that the Swift compiler had warned about. A separate Claude agent reviewed and accepted all three. As a separate check it ported the camera, outline and shader formulas to a throwaway C++ rasteriser fed by the real bridge. The default view showed the three expected faces and the bore wall. From straight above, the bore showed the background. Outlines measured 422.752 mm against 360 + 20π = 422.832 mm, the difference being the chords of the rims. This checks the formulas and winding, not the Swift or Metal code.

### Hosted Mac results

Run [52797910787](https://github.com/povlabs/AtlasCAD/actions/runs/52797910787) at commit `9d36d39`, on a GitHub-hosted virtual Mac (Apple M2 Pro) with macOS 15 and Xcode 16.4 (16F6).

| Check | Result |
| --- | --- |
| Type check of 11 Swift app files, 3 test files and the shaders | Passed on the first attempt |
| OCCT 8.0.2, 23 static toolkits, iOS 17 arm64 device and simulator | Built. About 8 minutes per platform on the first runs, cached since. |
| XCFramework | Architecture, platform, C module import and linking of every declared function passed |
| XCTest, Debug, iPad Pro 11-inch (M4) simulator, iOS 18.5 | 24 passed, 0 failed, 0 skipped, 4.8 s |
| Release app for iPad, unsigned | 7,357,635 bytes zipped, SHA-256 `1c8145c0b7fb48a40ce7d15b5487fc08460003bbf4398fb95e4ad99c17fe183b` |
| Screenshot of the running app in the simulator | Drilled block with correct faces, bore wall and outlines, 40 × 30 × 20 mm, 22,429.204 mm³ |

Two earlier runs failed and led to fixes. The first looked for OCCT headers in `inc`, which only Windows uses. The second passed all 24 tests, but the script misread the count, and the app check found that Xcode had not written the Files app keys, which now come from a real plist. The XCFramework and app use the same OCCT pin as Windows. The Metal validation layer was not enabled in these tests.

A separate Claude agent reviewed the coordinator's workflow, scripts and fixes and accepted them. It corrected two statements in this section and found three latent weaknesses, since fixed as it proposed: a cache fallback that could keep removed build options, a check that could fail on a good app, and a screenshot step that could not notice a crash. It also noted that no run had compiled everything from scratch, because the device and simulator objects came from two runs.

### Build from scratch

Run [52799766856](https://github.com/povlabs/AtlasCAD/actions/runs/52799766856) at commit `e501d6d` compiled OCCT for both platforms without a cache in about 16 minutes, then passed the XCFramework checks, all simulator tests with the Metal validation layer on, the unsigned app and the screenshot. P2.2 is accepted.

### Open gate

The owner reports that the Phase 2 app installed through Sideloadly and opened on the iPad Air (5th generation, M1), iPadOS 26.6.2, showing the reference block. Offline relaunch, export on the device, gestures and frame times are not reported yet. XCTest and a Metal capture on the device need a Mac. P2.3 and P2.4 stay open.

## 2026-12-30 · Phase 1 portable proof

D1 authorized P1.1–P1.6. Claude wrote the build helper, initial CMake target, smoke test, geometry and mesh code, STEP adapter, proof executable, export driver, tests and verification helper via T3. Codex integrated the targets, reviewed the implementation and reran validation. Work on disjoint source files overlapped kernel compilation.

### P1.1 · Dependency

- Downloaded upstream OCCT 8.0.2 by commit. The [inventory](LICENSING.md) records the source digest and 23 resolved toolkits. The dependency is built from source and linked dynamically.
- Windows 11 Pro x64, MSVC 19.35.32217.1, Ninja 1.11.0, CMake and CTest 3.25.1-msvc1. Used a temporary drive mapping to avoid a non-ASCII path. Separate Ninja build trees, C++17 and precompiled headers. Checked that Release has no `No_Exception` define. Debug uses the debug runtime.
- The [setup commands](DEVELOPMENT_SETUP.md) reproduce this configuration. Codex drove the initial dependency builds directly with the same four Ninja targets and seven workers. The offline Release helper reused that build. Separate negative checks rejected a missing offline archive and an incorrect SHA-256.
- Passed. Both kernel builds completed 4,262 Ninja steps from separate clean directories. Codex built the staged standalone smoke target and ran CTest independently in each configuration. Release and Debug each passed 1/1, exercising a cut, tessellation and in-memory STEP round trip.

### P1.2 · Exact geometry

Passed in both configurations. One solid, one shell, 7 faces, 9 wires, 15 edges and 10 vertices. Six planes and one radius 5 mm cylindrical wall. Volume 22,429.203673 mm³. Extents, point classifications, original box integrity and invalid radii passed.

The first standalone link lacked TKGeomBase for GProp. The first run failed when a test tried to attach a loose face to a solid, which OCCT refuses. Claude replaced that setup with a free edge and an extra shell face, retained the external free-face test and checked Boolean warnings. Codex reran the corrected suite.

### P1.3 · Mesh extraction

Passed in both configurations. Seven face buffers contain 170 vertices and 160 triangles. The off-origin point reflection initially failed in the test's inverse transform. Codex reproduced the [kernel defect](KNOWN_ISSUES.md) separately, Claude corrected the test oracle and Codex reran all six placements. Winding, normals, chord error, seam closure, revision IDs and post-mesh B-Rep checks passed.

### P1.4 · STEP exchange

Passed in both configurations. The STEP artifact is 18,977 bytes. Codex inspected the AP214 exchange structure, millimetre unit, solid entity and cylindrical surface. The exporter writes to a sibling file, starts a fresh reader for all exact checks and then replaces the destination. The adapter rejects malformed, truncated, oversized, multiple-root and non-mm inputs. After review Claude reduced the read buffer to file size plus one byte, retaining the 8 MiB limit. Codex rebuilt and retested.

### P1.5 · Failure and repeatability checks

Passed in both configurations. Each pipeline run compared ten independent processes for counts, surface types and volume rounded to six decimal places. Injected invalid geometry, missing or broken input, timeout, invalid paths, symlink, locked and read-only targets all exercised failure paths. The original model and pre-existing output survived the tested failures. Killing the wrapper itself can leave a temporary sibling. Concurrent writers and hostile input are outside this proof.

### P1.6 · Independent acceptance

Accepted on Windows at implementation commit `30e962d`. Codex checked the staged changes, rebuilt from fresh application directories against cached OCCT and inspected the CTest logs. No UI, Apple SDK or platform file API is used by the geometry core. The executable uses a Windows wide-character entry point for Unicode arguments. The lock test uses Windows PowerShell.

From the [documented x64 shell](DEVELOPMENT_SETUP.md) with the temporary A drive active, run `.\tools\test-proof.ps1 -Configuration Release -BuildDir build/review-Release` and the equivalent Debug command with `build/review-Debug`. Logs are local under each build's `Testing/Temporary/LastTest.log`. Both runs passed smoke, fixture, mesh, STEP and pipeline with no skipped subchecks. Each reader then verified the opposite build's STEP artifact through the original Unicode path after the drive mapping was removed.

| Configuration | Clean CTest | Time | Executable | 23 OCCT DLLs | Make time and peak working set | Verify time and peak working set |
| --- | --- | --- | --- | --- | --- | --- |
| Release | 5/5 | 10.14 s | 125,440 B | 38,341,120 B | 178 ms, 21,073,920 B | 156 ms, 19,480,576 B |
| Debug | 5/5 | 14.58 s | 408,576 B | 84,868,096 B | 430 ms, 33,689,600 B | 272 ms, 29,523,968 B |

Timing and peak working set are single observations of separate CLI processes with startup, sampled via Windows Process.PeakWorkingSet64. Build activity overlapped measurement. These figures are not performance targets. The first profiling harness failed to capture an exit code, so Codex repeated measurements retaining the process handle. Generated STEP files and caches stay outside Git.

At the Phase 1 checkpoint no Swift bridge, Apple compilation, device deployment or rendering had been attempted. Both readers use the same OCCT release. Interoperability with another CAD engine remains unverified.

## 2026-12-30 · Phase 0 feasibility review

**Historical status** Research completed before the [owner decision](DECISIONS.md). These observations predate the Phase 1 builds.

- Initial inspection found an empty Git repository on `master` with no commits or configured remote.
- Codex assigned five independent read-only research tasks through T3 Code to Claude (`claudeAgent`, `claude-sonnet-5-6`). All five completed. [Task register](TASKS.md) maps each brief to its outcome.
- Codex checked tagged OCCT, OCCTSwift, FreeCAD and SolveSpace sources, license files and Apple and Swift documentation. Initial broad GitHub queries timed out and Python HTTPS certificate verification failed. Targeted upstream reads through GitHub and curl succeeded. No dependency was installed.
- Claude drafted the product scope, roadmap, agent instructions, setup, licensing and test plan. Codex reviewed the files and requested corrections directly. The revised checks distinguish mesh seams from holes, treat STL as unitless and measure iPad performance before setting targets.
- Codex documented the proposed architecture, technical trade-offs, open risks and acceptance gates. No paid service, signing route, solver or application license was selected.

### Verification record

| Check | Result |
| --- | --- |
| Documentation checks | Passed. Git whitespace check, 13 UTF-8 files, 29 internal links, table structure, nine phase gates, five research items and six proposed Phase 1 tasks. External links were inventoried without a full link availability test. |
| Reference arithmetic | Passed. Independent calculation gives 22,429.2036732051 mm³. All seven planned sample point classifications agree with the analytic fixture. This checks the test design only. |
| Windows environment discovery | Passed. x64 developer shell resolved MSVC, CMake and CTest 3.25.1-msvc1 and Ninja 1.11.0. Adding the Visual Studio Installer directory to the session PATH avoided a helper lookup warning. See [setup](DEVELOPMENT_SETUP.md). |
| Kernel and wrapper feasibility | Source inspection only. No compiled OCCT, linked wrapper, binary slice inspection or STEP file. |
| Geometry, mesh, STEP and failure cases | Unrun. [Test strategy](TEST_STRATEGY.md) defines future checks. |
| Apple SDK, signing, Metal, Pencil and XCTest | Unrun. Mac, iPad and account access have not been established. |
