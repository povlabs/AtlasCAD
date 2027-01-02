# AtlasCAD Roadmap

**Status** Phases 0 and 1 complete. Phase 2 runs on the owner's iPad and has open device checks. Release 0.1 is authorized under [D7](DECISIONS.md). See [progress](PROGRESS.md) for execution evidence.

## Release plan

D7 replaces "finish every tool of one phase before the next" with releases that are each usable on the iPad. The phases below still define full scope and exit tests. A release takes a slice of them.

| Release | Usable result on the iPad | Slices of phase |
| --- | --- | --- |
| 0.1 · First part | Lines, rectangles and circles with dimensions, extrude, cut and through-holes, sketches on planar faces, undo, automatic save, STEP export | 3, 4, 5, 6 |
| 0.2 · Complete sketching | Arcs, slots, polygons, trim, offset, more constraints, Pencil, visible degrees of freedom, STEP import ([D15](DECISIONS.md)) | 3, 6 |
| 0.3 · Solid tools | Fillet, chamfer, shell, revolve, mirror, patterns, hole tool | 4 |
| 0.4 · Parametric history | Suppress and reorder features, repair lost references, named values | 5 |
| 0.5 · Files | STL and 3MF export, recovery, FreeCAD exchange report | 6 |
| 0.6 · Inspection | Measure, section, mass properties, view cube, several bodies | 7, 8 |
| 1.0 | Speed on large parts, interface polish, the full acceptance journey | 7 |

Every release needs passing portable tests, a passing hosted Apple run and an owner check on the iPad.

### Release 0.1 exit tests

- A sketched rectangle and circle hold typed dimensions within 1e-6 mm, and contradictory dimensions are refused without changing the sketch.
- A 40 × 30 × 20 mm block with a 10 mm through-hole, drawn by hand, matches the Phase 1 volume within 1e-6 relative error.
- Changing an early dimension rebuilds later features, including a sketch placed on a face. A feature that fails names itself and keeps the last valid part.
- Undo and redo restore equal documents. Forced closing loses at most the edit in progress. A damaged file is never overwritten.
- STEP export of a drawn part passes the read-back check.

**Gates** Under D7 work is gated by release. Start a release only after the owner authorizes it.

Numeric thresholds beyond Phase 1 are proposed targets. See [PRODUCT_SPEC.md](PRODUCT_SPEC.md) for scope.

## Complexity scale

Estimates are relative and carry no calendar meaning.

| Size | Meaning |
| --- | --- |
| S | Narrow work with few unknowns |
| M | Several components with bounded unknowns |
| L | Cross-cutting integration with significant unknowns |
| XL | Deep algorithmic risk, broad surface, or both |

## Summary

| Phase | Focus | Depends on | Size |
| --- | --- | --- | --- |
| 0 | Feasibility and architecture proposal | None | S |
| 1 | Portable exact geometry proof on Windows | 0 approved | M |
| 2 | Native iPad proof on physical hardware | 1 | L |
| 3 | Sketch and solver | 2 | XL |
| 4 | Solid modelling | 3 | XL |
| 5 | Parametric history | 4 | XL |
| 6 | Persistence, recovery and interoperability | 5 | L |
| 7 | Professional touch-first interface | 6 | L |
| 8 | Advanced gated features | 7 and per-feature approval | XL |

## Phase 0 Feasibility and architecture proposal

**Depends on** Product requirements.

**Complexity** S. The output is documentation, with no implementation.

**Research deliverable exit tests**

- Every requirement group in the product specification maps to at least one roadmap phase.
- The proposal compares two exact B-Rep integration routes, direct OCCT and OCCTSwift, on STEP support, iPad portability and licensing.
- Every identified major risk has a stated way to test or retire it.

**Approval to proceed** The Product Owner approved the architecture direction and Phase 1 in [D1](DECISIONS.md).

## Phase 1 Portable exact geometry proof on Windows

**Depends on** Recorded Product Owner approval to proceed, including the integration route. Task details live in `docs/TASKS.md`.

**Complexity** M. The geometry is simple, but kernel build setup, portability and error handling are unproven.

**Exit tests**

- A box minus a through cylinder is built as an exact B-Rep solid in millimetres.
- Kernel validity checks pass and the result is exactly one closed solid.
- Volume matches the analytic value of box volume minus cylinder volume, with relative error at most 1e-6.
- The hole wall remains an exact cylindrical surface.
- Tessellation at a recorded tolerance produces a non-empty mesh with separate buffers for each face and deliberately duplicated seam vertices.
- The mesh is geometrically closed after seam vertices are matched within a recorded tolerance. Shared vertex indices between faces are not required.
- STEP export followed by reimport yields one valid solid with volume within 1e-6 relative error.
- Invalid dimensions and an unreadable STEP file each return a defined error with no crash and no partial output.
- Ten repeated runs give identical topology counts and volumes within the same tolerance.
- The geometry layer has no dependency on Windows-only interfaces.

## Phase 2 Native iPad proof

**Depends on** Phase 1, access to macOS with Xcode, Apple signing credentials and a physical iPad.

**Complexity** L. It combines cross-compiling the kernel, native bridging, Metal rendering and device signing.

**Exit tests**

- A signed native app installs and launches on a named physical iPad. Simulator results do not count.
- The Phase 1 pipeline runs on the device, including validation, tessellation, STEP export, STEP reimport and error handling.
- Device results match the Phase 1 reference values within the same tolerances.
- A Metal viewport displays the solid and supports orbit, pan and zoom.
- The full pipeline passes with networking turned off.
- Median and 95th percentile (p95) frame times are recorded over a 30 second orbit of the proof model on the named device.
- A performance target is proposed only after this baseline and needs Product Owner approval.

## Phase 3 Sketch and solver

**Depends on** Phase 2 and an approved constraint solver choice.

**Complexity** XL. Solver robustness, degeneracies and precise Pencil input carry deep algorithmic and usability risk.

**Scope** Sketch planes, Pencil and touch input, lines, polylines, circles, arcs, rectangles, ellipses, splines, construction geometry, trim, extend, offset, snapping, geometric and dimensional constraints, visible DOF and fully constrained detection.

**Exit tests**

- Every listed entity and editing tool passes a documented test on a physical iPad.
- A reference set of under, fully and over constrained sketches reports the correct DOF and state in every case.
- Conflicting constraints are identified and leave the last valid geometry intact.
- Solved constraints hold within an approved tolerance.
- Ten runs from the same starting state on a pinned build give solver results that agree within a recorded tolerance.
- Each snap type selects its intended target in scripted cases.

## Phase 4 Solid modelling

**Depends on** Phase 3.

**Complexity** XL. The operation set is broad, and fillet, shell, sweep and loft are prone to kernel failures.

**Scope** Extrude, pocket, revolve, sweep, loft, fillet, chamfer, shell, holes, union, subtract, intersect, linear and circular patterns, mirror, multiple bodies, reference planes and axes. Includes viewport selection of faces, edges, vertices and bodies, plus operation previews.

**Exit tests**

- Each operation has at least one nominal case and one failure case.
- Every successful result passes solid validity checks and matches reference volume or topology.
- Every failure case returns an explanation and leaves prior bodies unchanged.
- A committed operation matches its preview parameters.
- A scripted selection test picks the intended face, edge, vertex and body.

## Phase 5 Parametric history

**Depends on** Phase 4. Reserve persistent feature and entity IDs in Phases 3 and 4 as proposed in [the architecture](ARCHITECTURE.md).

**Complexity** XL. Stable geometry references across topology changes are a major technical risk.

**Scope** History tree, editable parameters, dependency graph, deterministic recompute, non-destructive edits, undo and redo, suppression, stable geometry references and failed-operation recovery.

**Exit tests**

- Editing a parameter recomputes exactly the affected dependents in a reference model.
- Recomputing the same document ten times gives identical topology mapping and equal volumes within tolerance.
- A sequence of 100 operations can be fully undone and redone to matching states.
- Suppressing and unsuppressing a feature restores the prior result.
- A stable reference suite of upstream edits either keeps the intended face or edge or reports it as lost. Silent retargeting counts are zero.
- A failed recompute keeps the last valid model, marks the failing feature and permits repair.
- Dependency cycles are rejected.

## Phase 6 Persistence, recovery and interoperability

**Depends on** Phase 5.

**Complexity** L. Data safety needs fault injection, and external formats vary in behaviour.

**Scope** Native versioned documents, offline operation, atomic saves, automatic recovery, corruption protection, STEP and STL import and export, and feasible FreeCAD interoperability.

**Exit tests**

- Save and reopen preserves parameters, history and geometry for every reference document.
- Forced termination at 100 varied points during save always leaves a loadable old or new version.
- Recovery restores edits within an approved maximum loss window.
- Truncated and bit-flipped files are detected and never overwrite the last good copy.
- Documents from each earlier format version open or migrate, and unknown newer versions are refused without modification.
- STEP round trips preserve body count and volume within approved tolerances.
- STL export of reference solids is geometrically closed after seam matching at a recorded tolerance.
- STL files are unitless. Import under an explicit input unit assumption, millimetres by default, produces the correct scale and triangle geometry.
- A written FreeCAD evaluation records the tested version, what transfers and what does not.
- All tests pass with networking turned off.

## Phase 7 Professional touch-first interface

**Depends on** Phase 6. Basic usable controls are expected in earlier phases.

**Complexity** L. It spans every workflow and needs repeated validation on hardware.

**Scope** Coherent Pencil and touch interaction, perspective and orthographic views, orientation cube, shaded and wireframe display, sections, measurement, grid, axes and previews.

**Exit tests**

- The full user acceptance journey in the product specification passes on a physical iPad, offline, using only touch and Pencil.
- Each listed viewport feature passes a documented test.
- Measurements match reference values within approved tolerances.
- No critical or data-loss defect remains open.
- The Product Owner signs off on usability.

## Phase 8 Advanced gated features

**Depends on** Phase 7. Each feature also needs its own proposal and Product Owner approval.

**Complexity** XL. Several features are major systems in their own right. Each proposal carries its own estimate.

**Candidates** Assemblies, mates, interference, mass properties, center of gravity, technical drawings, exploded views, 3D printing tools, FEM and optional AI assistance.

**Exit tests**

- No work starts without a recorded approval and measurable tests for that feature.
- Numerical features are compared against analytic or trusted reference cases within approved tolerances.
- Core Phase 7 acceptance still passes, including offline use with AI disabled or absent.
