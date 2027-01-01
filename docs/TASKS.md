# Task register

The [D4 decision](DECISIONS.md) authorizes Phase 2. By default Claude develops and coordinates and Codex reviews. Contributors may choose other models (D11). Someone other than the author reruns the checks before acceptance. See [progress](PROGRESS.md) for results.

## Phase 0 · Research complete

| Task | Evidence reviewed | Outcome |
| --- | --- | --- |
| A · OCCT | Tagged CMake, iOS script, toolkit links, headers and license | Source-level route identified. No build. |
| B · OCCTSwift | Manifest, bridge, build script, CI and release activity | Viable comparison candidate. Binary and parity unverified. |
| C · FreeCAD and alternatives | Tagged solver source, module links, document writer and libslvs API | PlaneGCS isolation experiment deferred. |
| D · Host and deployment | Windows tool discovery and Apple documentation | x64 tools resolve. Apple gates remain open. |
| E · Architecture | Ownership, Swift boundary, MetalKit, selection and failure paths | Proposal ready for review. |

## Phase 1 · Accepted on Windows

P1.1 through P1.6 passed. See the [verification record](PROGRESS.md). The following criteria remain regression requirements.

**Deliverable** A local command-line proof with reproducible tests and a STEP artifact. No app, UI, Swift package, solver, document format or GPU implementation. Use the same [fixture, measurements and tolerances](TEST_STRATEGY.md) throughout.

| ID | Small objective | Accept only when |
| --- | --- | --- |
| P1.1 | Build pinned upstream OCCT and link a minimal portable C++ target | Record source and toolchain versions, flags, resolved toolkit graph, third-party notices and runtime files. Clean Debug and Release builds link modelling, meshing and STEP. A CTest smoke test runs offline from cached inputs. |
| P1.2 | Construct a 40 × 30 × 20 mm box and cut a centred 10 mm diameter through-hole | Validate inputs, bound errors, preserve the original box and verify one closed solid, the analytic bore, extents, inside/outside points and volume within 1e-6 relative error. |
| P1.3 | Extract renderer-ready mesh data | All faces contribute. Transform, orientation, chord, seam, range, normal and revision-ID checks pass, including transformed fixtures. Exact properties are unchanged after meshing. |
| P1.4 | Export STEP from the cut solid and read it independently | Write to a temporary sibling, verify transfer, units and fresh-process reimport before replacing a target. Repeat every exact check. Pre-existing destination survives a blocked write. |
| P1.5 | Establish failure handling and reproducibility | Test invalid dimensions, injected operation failure, unreadable and truncated STEP and blocked export. Keep the prior valid state and files. Ten fresh runs per build agree by the stated semantic criteria. |
| P1.6 | Reproduce and review | Someone other than the author repeats the clean build and tests, reviews diffs and confirms the portable core has no platform UI dependencies. Record commands, pass/fail counts, timings, peak memory, artifact size, licensing inventory and remaining risks. |

**Exit** All six rows pass, including negative tests, with evidence in [progress](PROGRESS.md). A Windows pass establishes only portable-core behaviour. Stop for review if the pin or architecture proves unsuitable. Do not silently substitute a different kernel.

## Release 0.1 · First part

By default Claude develops and Codex reviews (D11). The [exit tests](ROADMAP.md) decide acceptance.

| Task | Required evidence |
| --- | --- |
| R1.1 · Sketch solver | PlaneGCS linked unmodified on Windows and Apple. Dimensions, relations, conflicts, drags and invalid input tested against hand-derived geometry. |
| R1.2 · Part engine | Extrude, cut and through-all on planes and named faces, with volumes, face names and failures checked. Edits to early features propagate. |
| R1.3 · Documents | Exact save and load, refusal of damaged and newer files, undo and redo in step with the file. |
| R1.4 · iPad interface | Part list, sketch tools, sizes, feature editing, export. XCTest covers the editor from an empty part to a changed one. |
| R1.5 · Device check | The owner draws, drills, changes and exports a part on the iPad, offline. |

## Phase 2 · Native iPad proof

| Task | Required evidence |
| --- | --- |
| P2.1 · Portable bridge | A C consumer exercises the guarded ABI in Release and Debug, including failure handling, storage lifetime, mesh and STEP round trip. Phase 1 tests remain green. |
| P2.2 · Apple packaging | Produce separate device and simulator arm64 archives and a usable XCFramework from the same pinned source. Build the app in Xcode and run the simulator XCTest suite. |
| P2.3 · Native viewport | Render the real fixture, exercise camera gestures, verify export and reload, fail safely and run the frame measurement on Apple hardware. |
| P2.4 · Device acceptance | Record signed installation on a named iPad, offline cold launch, physical-device tests, exact checks, Metal capture and validation, memory, median and p95 frame time over 30 seconds. |

Build the same core for Apple simulator and device, connect the proposed guarded interface and show the cut body in a signed MTKView app on the owner's iPad. Run the exact checks, display the through-hole with correct depth and winding, orbit, pan, zoom and export and reopen STEP without network access. Capture a device frame, record frame times and memory, check Metal validation output and compare geometry with Phase 1. This completes the end-to-end rendering proof.
