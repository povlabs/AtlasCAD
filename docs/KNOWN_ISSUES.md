# Open risks

## Reproduced OCCT limitation · 2026-12-30

OCCT 8.0.2 [gp_Trsf::Invert](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/FoundationClasses/TKMath/gp/gp_Trsf.cxx#L406-L408) negates the offset of a point reflection. With a mirror centre of (1, 2, 3), the origin maps to (2, 4, 6). Applying `Inverted()` then gave (-4, -8, -12) in an independent MSVC probe. Applying the same reflection twice restores the origin. The [mesh test](../tests/mesh.cpp) keeps the off-origin case, checks the forward transform analytically and uses the reflection itself as its inverse. The extractor only applies forward transforms. Retest on kernel upgrades and guard future inverse mapping for picking and mirror features. No upstream source patch was made.

## Long chains are still slow to drag · 2027-01-02

A drag keeps its solver, but PlaneGCS still solves dense matrices for every frame. The chain of 200 linked lines takes about 30 ms a frame on the desktop, more than the 16.7 ms that 60 frames a second allow, and its first frame also waits about 270 ms for the setup. Times are in [progress](PROGRESS.md). A faster way to solve long chains needs its own ticket.

## Free points and sizes are judged from small movements · 2027-01-02

The solver reports what can still move by looking at very small movements from the present pose ([#25](https://github.com/povlabs/AtlasCAD/issues/25)).

- **Turning points.** A point at the end of its travel, such as a slider whose crank is fully stretched, can be reported as fixed although a larger movement is possible.
- **Poses where equations look alike**, such as a line that touches a circle at its own end. Here the sketch is shifted, solved again and compared. A part that moves less than the solver can tell apart there, about 0.01 mm on a 100 mm sketch, can be reported as fixed.

## A hostile file can crash OCCT · 2027-01-02

STEP files and stored solids are read by OCCT inside the app. C++ exceptions are caught, but a crash inside OCCT is not contained and closes the app.

- **STEP import.** Size, structure and references are checked before OCCT translates the file. A file made to attack OCCT could still pass those checks. The open part is safe, because it is saved only after an import has succeeded.
- **Stored solid.** The SHA-256 in a part file finds damage. It does not stop someone who changes the data and the checksum together.

## Seams on imported parts · 2027-01-02

Coplanar faces are not merged in a part that starts from an import, because merging would change the imported solid. Material added flush with one of its faces can show a line between the two.

## Risk register

See [progress](PROGRESS.md) for completed checks. R1 is resolved for the pinned Windows configuration. The Phase 1 checks for R2, R3, R9 and R10 passed for the reference fixture. General modelling, import isolation and device behaviour remain open.

| ID | Risk and consequence | Test or retirement condition | Gate |
| --- | --- | --- | --- |
| R1 | MSVC is present but this OCCT version may need newer tooling or extra packages. STEP transitively links visualization toolkits. | Build from a clean directory, inspect cache and linker output, inventory runtime resources, dependencies and size. Rebuild offline from cached inputs. | P1.1 |
| R2 | A successful Boolean can give an invalid or unintended body. Release flags may disable checks. | Inspect flags, validate against independent analytic properties and run negative cases in Debug and Release. | P1.2–5 |
| R3 | Missing faces, reversed normals, transform or unit errors can look plausible. | Check closure, bore chord error, mirrored placements and explicit STEP units. Add an independent inch fixture and FreeCAD exchange in Phase 6. | P1.3–4, P2, P6 |
| R4 | iPad SDK compatibility, packaging, resource paths, signing and memory are unknown. Target iPad model, OS, Pencil and available Mac are unconfirmed. | Record hardware and SDK, install a signed build, run offline after cold launch, capture peak memory and frame times. Repeat after profile renewal using disposable data. | P2 |
| R5 | OCCTSwift patch provenance and artifact equivalence are unresolved. | If reconsidered, match source patches to binary, validate checksum and slices, reproduce the build and compare the same golden fixtures on device. | Before wrapper adoption |
| R6 | Signing and distribution terms can impede LGPL compliance. Solver licenses may constrain distribution. | Complete the [license checklist](LICENSING.md) for the actual linked artifacts and distribution channel. | Before adopting or shipping affected code |
| R7 | PlaneGCS isolation, solver stability and diagnostics are uncertain. | Compile a small native target outside FreeCAD, audit shims and dependencies, compare a sketch corpus and profile on iPad. | P3 |
| R8 | Stable references can silently select a different face after an edit. | Test split, merge, delete, symmetric faces, suppression and undo. Require correct mapping or explicit repair. | P4–5 |
| R9 | Large or malformed inputs, cancellation and memory pressure risk hangs, crashes or lost work. | Reject unreasonable sizes, exercise bounded queues and stale results, test interrupted saves and recovery, use disposable fuzz fixtures and preserve originals. | P1 negative tests, P2 and P6 |
| R10 | A single shared kernel in the app can crash outside exception handling. | Run failure cases in separate desktop test processes, record timeouts, validate recovery after forced termination on device. Reassess isolation before accepting risky imports. | P1, P6 |

The [setup](DEVELOPMENT_SETUP.md) addresses tool discovery. The [test strategy](TEST_STRATEGY.md) defines the first fixture. No device performance target or general modelling tolerance has been approved.
