# AtlasCAD Product Specification

**Status** Product requirements. Scope below describes the planned application.

**Approval gate** The Product Owner approved the Phase 1 geometry proof. See [decisions](DECISIONS.md) and [progress](PROGRESS.md).

## Product

AtlasCAD is a professional native iPadOS app for mechanical parametric CAD, intended for private use on iPad. It works offline first and offers intuitive precision with Apple Pencil and touch.

## Principles

- Exact B-Rep solid geometry, computed locally, is the authoritative model.
- Meshes serve only visualization and interchange. They never become the source of truth.
- Initial units are millimetres.
- Correctness, data integrity and determinism take priority over visual polish.
- Core modelling, saving and recovery need no network.
- A failed operation never corrupts or silently alters the model.

## Planned scope

### Sketching

| Area | Planned capability |
| --- | --- |
| Setup | Sketch planes, including planar faces and reference planes |
| Input | Pencil and touch drawing and editing |
| Entities | Lines, polylines, circles, arcs, rectangles, ellipses, splines, construction geometry |
| Editing | Trim, extend, offset |
| Precision | Snapping, geometric constraints, dimensional constraints |
| Solver feedback | Visible degrees of freedom (DOF), fully constrained detection, reporting of conflicting or redundant constraints |

### Solid modelling

| Area | Planned capability |
| --- | --- |
| Create | Extrude, pocket, revolve, sweep, loft |
| Modify | Fillet, chamfer, shell, holes |
| Boolean | Union, subtract, intersect |
| Replicate | Linear patterns, circular patterns, mirror |
| Organisation | Multiple bodies, reference planes, reference axes |

### Parametric modelling

- History tree
- Editable parameters
- Dependency graph
- Deterministic recompute, where the same document and software version produce the same result
- Non-destructive edits
- Undo and redo
- Feature suppression
- Stable geometry references that survive upstream edits, or report clearly when they cannot
- Recovery from failed operations that keeps the last valid model and identifies the failing feature

### Viewport

- Hardware-accelerated rendering
- Perspective and orthographic projection
- Orbit, pan and zoom
- Orientation cube
- Face, edge, vertex and body selection
- Shaded and wireframe display
- Section views
- Measurement
- Grid and axes
- Operation previews

### Documents, data safety and interchange

- Native versioned document format
- Full offline operation
- Atomic saves
- Automatic recovery after interruption
- Corruption detection and protection, with the last good version preserved
- STEP import and export for exact geometry
  - **Import today.** An empty part takes one exact solid from a STEP file of up to 32 MiB, in millimetres whatever the unit of the file. It becomes step 1, without editable history. Sketches can be placed on its flat faces.
  - **Limits.** Files with several solids, only a mesh, no length unit, or loose geometry that belongs to the model are refused with a reason. Annotations, colours, names and the history of the other program are not imported. Coplanar faces are not merged in such a part, so a flush addition can show a seam. The original STEP file is not kept.
- STL import and export for mesh interchange. Imported STL stays mesh data unless a separately approved conversion exists.
- FreeCAD interoperability where feasible. The achievable level is unknown until evaluated. STEP exchange is the expected baseline, and native feature history transfer is not promised.

### Future capabilities

These are gated behind separate approval and are not committed.

- Assemblies, mates and interference checking
- Mass properties and center of gravity
- Technical drawings
- Exploded views
- 3D printing tools
- Finite element analysis (FEM)
- Optional AI assistance, never required for core use and never a substitute for exact geometry

## User acceptance journey

This journey describes the intended product and has not been run.

**Goal** Model a mounting bracket on an iPad with networking turned off, then hand it off for manufacture.

1. Create a new document in millimetres.
2. Choose a sketch plane and draw the base profile with Pencil.
3. Add geometric and dimensional constraints until the DOF count reaches zero and the sketch shows as fully constrained.
4. Extrude the profile into a solid.
5. Add holes, pattern them, and add fillets.
6. Orbit, section and measure the part to confirm critical dimensions.
7. Edit an earlier dimension and confirm that dependent features recompute and keep their references.
8. Make an edit that causes a feature to fail. Confirm the failure is explained and the last valid model is preserved. Then undo.
9. Force close the app during editing. Reopen it and confirm recovery without corruption.
10. Export STEP and STL.
11. Reimport the STEP file and confirm that body count and volume match the source within approved tolerances.

**Accepted when** every step succeeds on a physical iPad while offline, without loss of data.
