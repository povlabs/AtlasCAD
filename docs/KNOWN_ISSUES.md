# Open risks

Phase 0 findings, 2026-12-30. These are unverified assumptions or design risks. There is no executable yet. Record evidence and update status here when a gate passes or fails.

| ID | Open risk and consequence | Test or retirement condition | Gate |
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
