# AtlasCAD Test Strategy

**Status** Approved Phase 1 test design. See [progress](PROGRESS.md) for actual runs. Device and later tests remain planned.

The target is a native offline iPadOS mechanical CAD app where exact B-Rep geometry is authoritative and meshes are derived.

## Phase 1 setup and fixture

Use MSVC C++17, CMake, CTest and OCCT V8_0_2 on Windows.

Build a box from the origin with dimensions (40, 30, 20) mm. Subtract a +Z cylinder with base (20, 15, -1) mm, radius 5 mm and height 22 mm.

## Exact geometry

- Exactly one closed, valid B-Rep solid, rejecting any additional free shells or faces
- A cylindrical through-wall of radius 5 mm on a Z axis at (20, 15), with radius and axis position within 1e-4 mm
- Extents of 40 x 30 x 20 mm within 1e-4 mm
- Volume of 24000 - 500π mm³ within 1e-6 relative error
- Point classification uses a 1e-5 mm tolerance
- Points (5, 5, 10) and (26, 15, 10) classify inside
- Points (20, 15, 10), (22, 15, 10) and (45, 15, 10) classify outside
- Points (25, 15, 10) and (0, 15, 10) classify on the boundary

## Display mesh

Tessellate with 0.05 mm absolute deflection and 0.35 rad angular deflection.

- Positions are finite and normals are finite unit vectors.
- Indices are in range, triangles have non-zero area and triangle bounds stay within the fixture extents.
- Face transforms are correct, including on translated, rotated and mirrored fixtures.
- Winding and normals point out of the material, including on reversed faces. Triangle winding correction follows face reversed XOR mirrored transform.
- Bore triangle edge midpoints lie within 0.051 mm of the analytic radius. This is a test bound only.
- **Test-only** geometric seam pairing at 1e-5 mm on this fixture shows closure, with exactly two opposite uses of each matched undirected edge. Production buffers stay unchanged.
- Each triangle has a face ID valid for the current revision.
- No test assumes vertex index identity or triangle order.

## STEP round trip

Export with explicit millimetre units. On Windows, re-read in a fresh process set to millimetres. On iPad, re-read in a fresh reader and session after app relaunch. Repeat every exact geometry check, including rejection of additional free shells or faces. Do not assume a fixed face count after STEP.

## Determinism

Run ten fresh processes on one pinned build. Compare topology counts, surface types and geometric measures within tolerance. Byte equality is not required.

## Failure behaviour

Each case returns a defined error without crashing and keeps the previous output and state.

- Bad input, such as non-positive or non-finite dimensions
- Unreadable, truncated or missing STEP files
- Blocked export, such as a locked destination
- Failed geometry operation or invalid result

## Phase 2 iPad proof

Run the same pipeline, including STEP, through XCTest in a signed app on a named physical iPad with networking off. Verify actual Metal rendering through MTKView using a device capture and visual check. The simulator is only a preflight.

Record median and p95 frame time over a 30 second orbit, plus baseline and peak memory.

## STEP export

- **Core, CTest.** [tests/part.cpp](../tests/part.cpp) writes parts of different shapes, reads them back and compares them with volumes worked out by hand where there is a formula.
- **App, XCTest.** [ExportTests.swift](../apple/AtlasCADTests/ExportTests.swift) covers the editor's export command, the file in the share sheet, a blocked export and the reasons why export is unavailable.
- **By hand, on the iPad.** The look of the Export menu, the share sheet, and opening the file in another program.

## STEP import

- **Core, CTest.** [tests/import.cpp](../tests/import.cpp) and [tests/bridge.c](../tests/bridge.c) cover units, refusals, annotations, exact storage, face names, and adding and cutting on an imported face. They use one Siemens NX 8.5 file and one SolidWorks 2025 file. Their origins, licenses and expected sizes are in [tests/step-files](../tests/step-files/README.md).
- **App, XCTest.** [ImportTests.swift](../apple/AtlasCADTests/ImportTests.swift) covers import into an empty part, refused files, undo and redo, saving and reopening, damaged stored data and file versions.
- **By hand, on the iPad.** The system file picker with `.step` and `.stp` files, from this iPad and from a cloud folder, with networking off.

## Later phases

- **Solver** Constraint states, DOF counts, conflicts and degeneracies
- **Modelling and naming** Nominal and failure cases, and references that never silently retarget
- **Persistence and recovery** Forced termination, full storage and interrupted saves, keeping a loadable old or new version
- **Malformed inputs** Truncated, bit-flipped, oversized and fuzzed native, STEP and STL files

## Evidence recording

Record the date, commit, environment, device and OS, toolchain and OCCT revision, commands, tolerances, raw output, measurements and result. Keep logs and captures with the record. A test counts as passed only when it ran and passed in the stated environment. Apple results require Apple evidence.
