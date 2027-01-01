# Dune 3D: architecture of a small OCCT app

Research for [issue #6](https://github.com/povlabs/AtlasCAD/issues/6), read on 2027-01-01. It proposes ideas only. It starts no release and changes no decision, and release 0.2 still needs the owner's approval.

## Summary

- **Learn from its document, not its code.** Sketches, extrusions and fillets are all steps in one ordered list, and each step says what it needs. Dune 3D is GPL-3.0, so nothing is copied.
- **Its fillets can move to the wrong edge.** A fillet stores edge numbers, which change when earlier geometry changes. Users have reported this. Release 0.3 must not repeat it.
- **It avoids sketches on faces.** A sketch lies on a plane tied to points and lines, which survive edits better than face numbers. AtlasCAD should keep its named faces.
- **PlaneGCS has a speed problem too, with a different cause.** In our timing, a drag step on 100 connected lines took about 60 ms on a desktop. Most of that was a rank check, timed separately, which is repeated at every step. A 60 Hz screen allows 16.7 ms.
- **Best ideas for touch:** draw lines and arcs in one stroke chain, offer only the constraints that fit the selection, and start a sketch without entering a separate mode.

**How claims are marked.** A linked claim was read in the source. *(inferred)* means concluded from reading, without running it. *(timed)* means run on AtlasCAD's own solver, as described under [Solver speed](#solver-speed). Dune 3D was never built or run.

## Source and licence

| Source | Version read |
| --- | --- |
| Dune 3D | v1.4.0, commit `a4b2503be9679fb843f19f2c08394268dde623c8` |
| Dune 3D manual | commit `ea8ba84b1f5e505535cc2673e74ec42932e6b1df` |
| SolveSpace, for comparison | commit `3c91bf7ca4e38f0ed1c1e219dd93d35991a8fcda` |
| PlaneGCS | the unmodified copy in [third_party](../../third_party/README.md), FreeCAD 26.3, commit `bdfd04f951df2520c80ef7229a83e37b1d89d4a2` |
| AtlasCAD | commit `f895433e0dd8fc7095dbd492b6ae02496c3512c7`, the parent of this page |

Issues and pull requests have no version. They are quoted as they stood on the reading date.

Dune 3D is under [GPL-3.0](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/LICENSE#L1-L2), and so is [the SolveSpace code inside it](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/3rd_party/solvespace/COPYING.txt). Its interface needs [GTK 4](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/meson.build#L12-L15), which does not carry over to the iPad. AtlasCAD [has no licence yet](../LICENSING.md), so the rule is **ideas only**: no code, and no rewording of a function line by line.

**Why the author started a new app.** In [the README](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/README.md#L10-L14), FreeCAD's sketcher is a separate 2D-only mode, its extrusions cannot be constrained in 3D, and referring to existing geometry is risky. SolveSpace has the better workflow but lacks STEP import, fillets and chamfers. Changing either project that deeply [looked too big for an outside contributor](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/README.md#L62-L64).

## Structure

| Concern | In Dune 3D | In [our architecture](../ARCHITECTURE.md#proposed-boundaries) | What differs |
| --- | --- | --- | --- |
| **Document** | `src/document`. [One object](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/document.hpp#L32-L230) holds entities, constraints and groups, each with a permanent ID. Every step is a [group](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/group/group.hpp#L36-L54): sketch, extrude, fillet, pattern and so on. | Document model, feature engine and geometry kernel | Dune 3D puts rebuilding and OCCT inside the document folder. We propose separate parts, with OCCT hidden in the kernel. |
| **Tools** | `src/core`. A [tool](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/core/tool.hpp#L41-L64) receives events and answers: continue, end, commit or revert. Tools reach the window mainly through [an interface](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/editor/editor_interface.hpp#L20-L55) that `src/editor` implements with GTK. | Interaction and UI | Dune 3D's tools change the live document and roll back if needed. We propose commands that are tried on a separate copy. |
| **Solving** | `src/system`. It [translates one group](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/system/system.cpp#L52-L135) for SolveSpace's solver, in 2D or 3D, and writes the answer back. | Sketch solver | Theirs also solves extrusions and patterns in 3D. Ours solves one 2D sketch and never sees solids. |
| **Undo** | `src/core`. Each step is [a full copy of the document](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/core/core.cpp#L167-L215). `src/editor` [triggers it](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/editor/editor.cpp#L162). | Feature engine (history), persistence and recovery | Same principle. Their copies share the finished solids, so undo needs no rebuild *(inferred)*. Ours hold no solids and rebuild. |

### The four folders

- **`src/document`** rebuilds in three stages: create derived geometry, solve, then build solids. It remembers [the first group that needs each stage](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/document.hpp#L218-L220) and [runs every later group](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/document.cpp#L198-L264), even unrelated ones. A user [reports slow sketching](https://github.com/dune3d/dune3d/issues/241) because of this.
- **`src/core`** owns open documents, the active tool, history and saving. If a tool fails while handling an event, the core [restores the last document](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/core/core.cpp#L603-L615). If it fails while starting, the core [rebuilds without restoring](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/core/core.cpp#L462-L474), so a partial edit could stay *(inferred)*.
- **`src/system`** holds [one process-wide lock](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/system/system.cpp#L50-L53) while solving, because the solver keeps [global data](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/system/system.cpp#L34). AtlasCAD's [C interface](../../bridge/AtlasCAD.cpp) also solves one sketch at a time, because PlaneGCS changes process-wide settings.
- **`src/editor`** holds windows, menus, selection and input. The separation is not complete. The document includes [a GTK-family library](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/document.cpp#L289-L292), and solid building [reads colour preferences](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/solid_model/solid_model_occ.cpp#L433-L445).

### What AtlasCAD does today

The architecture document is a proposal from before release 0.1. The code is simpler:

- The [document](../../apple/AtlasCAD/Document/PartDocument.swift) is a plain Swift value: an ordered list of features, each holding its own sketch. There is no dependency graph yet.
- [`buildPart`](../../src/part.cpp) rebuilds every feature from the start and checks each solid. Dune 3D [does not check its combined solids](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/solid_model/solid_model_occ.cpp#L387-L431) for validity.
- [`EditorModel`](../../apple/AtlasCAD/Editor/EditorModel.swift) publishes an edit only after it has been rebuilt and saved. Undo keeps whole earlier documents, without a limit. Dune 3D [keeps about 50](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/util/history_manager.hpp#L41-L42).

## References after an earlier change

### Fillet

| Question | Dune 3D |
| --- | --- |
| What is stored | [A set of edge numbers and one radius](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/group/group_local_operation.hpp#L20-L21) for the whole group |
| How the edge is found again | By [counting edges](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/solid_model/solid_model_local_operation.cpp#L38-L53) of the new solid in OCCT's order |
| The number now means another edge | That edge is rounded, with no message |
| Some numbers no longer exist | They are skipped, with no message |
| No number exists any more | OCCT refuses an empty fillet, so the group shows an error *(inferred from our OCCT version)* |
| OCCT cannot build the fillet | The [whole group fails](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/solid_model/solid_model_local_operation.cpp#L56-L79) with an error. Later groups [continue from the last good solid](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/solid_model/solid_model.cpp#L11-L35), and STEP export [uses the last solid it finds](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/editor/editor_export.cpp#L99-L118). The file can therefore lack the fillet *(inferred)*. |

The evidence from users agrees with the source:

- The manual [warns about this](https://github.com/dune3d/dune3d-docs/blob/ea8ba84b1f5e505535cc2673e74ec42932e6b1df/groups.rst?plain=1#L201-L209) and recommends fillets as the last step. It adds that fillets from version 1.1 or earlier may appear on another edge since 1.2.
- In [issue #322](https://github.com/dune3d/dune3d/issues/322), removing a round hole moved its fillet to a bottom edge. In [issue #98](https://github.com/dune3d/dune3d/issues/98), a user had to pick almost all fillets again after changing dimensions. Both were open.
- [Pull request #225](https://github.com/dune3d/dune3d/pull/225) matched edges to sketch entities by position. The maintainer first preferred history from OCCT, then found the approach useful on a real part but worried about converting old files. It was closed without merging.

**AtlasCAD** has no fillet yet. Its [architecture](../ARCHITECTURE.md#edits-identity-and-recovery) already requires a repair prompt for a split, deleted or ambiguous reference. An edge could be named by the two named faces beside it. That is not enough when two faces share several edges, so such cases need a further rule or a repair prompt.

### Sketch on a face

Dune 3D has no such reference. A user can select [entities, constraints, solid edges and documents](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/canvas/selectable_ref.hpp#L8), but not faces. A sketch lies on a workplane instead.

| Question | Dune 3D |
| --- | --- |
| What is stored | The plane's [position, orientation and size](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/entity/entity_workplane.hpp#L33-L35) as numbers. Separate constraints tie it to points and lines. |
| How it is found again | An extrusion creates real lines at its far end, with [IDs calculated from the source line](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/group/group_extrude.cpp#L70-L84). They stay the same after a rebuild, so the plane follows a new length *(inferred)*. |
| The point or line is deleted | Its [constraints are deleted too](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/document.cpp#L471-L485). The plane stays where it was and is free to move *(inferred)*. The delete command [lists what else was removed](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/core/tools/tool_delete.cpp#L72-L83). |
| It disappears during a rebuild | The constraints are [removed without a message](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/document.cpp#L137-L140) |
| It points at something else | Unlikely, because the ID comes from the source line *(inferred)*. But it names a line, not a face: if a later cut removes that face, the plane does not notice *(inferred)*. |

**AtlasCAD** names a face by [the feature, role and sketch line that made it](../../src/part.hpp). After an edit, [`findPlane`](../../src/part.cpp) looks for that name. Pieces of a split face are accepted while they share one plane. If the face is missing or ambiguous, the feature fails by name and the last valid part stays. This suits tapping a face better, and it never moves silently to a face with another name. Keep it.

## Solver speed

### What was slow in SolveSpace's solver

**Cause.** Dune 3D gives the solver every point of a group, including the copies an extrusion or pattern makes. Each copy adds [equations that say "new point = old point + offset"](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/system/system.cpp#L840-L883). One extruded line adds six of them, and twelve plain equalities.

SolveSpace already removes [two easy kinds](https://github.com/solvespace/solvespace/blob/3c91bf7ca4e38f0ed1c1e219dd93d35991a8fcda/src/system.cpp#L440-L475): two equal unknowns, and an equation with a single unknown. The copies fit neither, so they stayed in the large system *(inferred)*.

**Change.** Dune 3D [sets these copies aside](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/3rd_party/solvespace/src/system.cpp#L663-L753), solves the rest, and then calculates the copies directly. Later changes:

- [Limited this to simple copy equations](https://github.com/dune3d/dune3d/commit/c0e7a4cd9e79ac2cc9b85088df839e05ef4d9182), after it had hidden redundant constraints.
- [Returned to the numeric solver](https://github.com/dune3d/dune3d/commit/74eea3740049c2329160f1419e343ea29e10d01e) for equations the shortcut could not handle.
- [Passed in only the entities that are needed](https://github.com/dune3d/dune3d/commit/7e3d323746ecccb821eb3f786eb6fe456116797b).

**Evidence.** The [README](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/README.md#L26) and the first of these commits say these equations hurt performance. No published timings were found, and none were made here.

**Limits that remain.** The solver refuses [2,048 or more equations](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/3rd_party/solvespace/src/solvespace.h#L218) in the remaining system. To find redundant constraints, Dune 3D [solves again without each one in turn](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/group/group.cpp#L250-L266), but only when the user asks.

### Could PlaneGCS hit the same problem?

**Not today for the same reason.** AtlasCAD makes 3D copies in the geometry core, so they never reach the solver. It could return with sketch patterns. PlaneGCS [removes only plain equalities](../../third_party/freecad/Sketcher/App/planegcs/GCS.cpp) (`initSolution`), so "copy = original + offset" would stay.

**But it is slow for another reason.** The function names below are in [GCS.cpp](../../third_party/freecad/Sketcher/App/planegcs/GCS.cpp) and [sketch.cpp](../../src/sketch.cpp).

| Topic | What the source shows | Risk |
| --- | --- | --- |
| Matrix type | The solve steps use dense matrices. SolveSpace's are [sparse](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/3rd_party/solvespace/src/system.cpp#L233-L263). | Work grows with about the cube of the size *(inferred)* |
| Rank check | `initSolution` calls `diagnose` whenever a system is new. Below 1,000 unknowns this uses a dense method, and above that a sparse one. It also runs a second decomposition for results AtlasCAD never reads. | **High.** The largest part of a drag step below 1,000 unknowns *(timed)* |
| Drag | `solveGroup` builds a new system at every step, so the rank check runs again each time. The rest of the setup is small *(timed)*. "Skips the diagnosis" in [sketch.hpp](../../src/sketch.hpp) covers only AtlasCAD's own `diagnose`. | **High** |
| Fallbacks | A difficult drag step can build up to 13 systems before it reports failure, and 2 more to look for conflicts | High for difficult sketches *(inferred)* |
| Repeated solves | For each suspect constraint, `isImplied` can solve up to 9 times, and `diagnose` starts again after each one it removes | High with many redundant constraints *(inferred)* |
| Separate groups | `connectedGroups` splits the sketch first. During a drag, untouched groups that already fit are not solved. | Low. This already works well. |
| Limits | 1,000 lines mean 4,000 unknowns. One dense matrix of that size takes 128 MB, and a step needs several. | High if one group gets near the limit *(inferred)* |

### Timing

An earlier research run reported slow drags, but its test code was gone. The timing was therefore repeated with a new throwaway program, which is not in the repository. It compiled `sketch.cpp` and PlaneGCS unchanged with MSVC in an optimised build, on a Ryzen 7 5800HS under Windows.

The sketch is one staircase of connected lines. Each line is horizontal or vertical, and two in three have a length. The last end point is dragged. Figures are averages of 4 to 8 drag steps and 2 to 5 full solves.

| Lines | Unknowns | Full solve | Drag step | Rank check alone | Rest of setup | Solve |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 20 | 80 | 1.4 ms | 1.8 ms | 0.8 ms | 0.2 ms | 0.5 ms |
| 50 | 200 | 9.1 ms | 11.1 ms | 7.7 ms | 0.6 ms | 2.7 ms |
| 100 | 400 | 50.6 ms | 59.6 ms | 50.5 ms | 1.2 ms | 6.2 ms |
| 200 | 800 | 437.0 ms | 490.7 ms | 369.3 ms | 2.2 ms | 81.5 ms |
| 240 | 960 | 603.1 ms | 803.7 ms | 717.5 ms | 3.1 ms | 61.1 ms |
| 260 | 1,040 | 30.9 ms | 187.8 ms | 28.1 ms | 3.0 ms | 174.9 ms |
| 300 | 1,200 | 39.7 ms | 165.6 ms | 39.5 ms | 4.5 ms | 132.5 ms |

- **Rank check alone** is one call to `diagnose`, which builds its matrix and decomposes it.
- **Rest of setup** is `initSolution` with the diagnosis already done: saving values, finding groups, removing equalities and building subsystems.
- The last three columns are separate calls on the same step, so they do not add up exactly to the drag step.
- **The times vary with the load on the PC.** Over three runs, a drag step on 100 lines took 47 to 80 ms, and one on 200 lines took 343 to 1,152 ms. The rank check was timed alone in two of them, and was far larger than the rest of setup in both.

What the timing shows:

- **The limit is between 50 and 100 connected lines** for this shape *(timed)*. Many small separate groups should not suffer *(inferred)*.
- **The rank check is the main cost** from 50 to 240 lines, at about 65 to 90% of a drag step *(timed)*. Above 1,000 unknowns, where the source switches to the sparse method, it is much faster and the solve costs more *(timed)*.
- **The sparse method is not a free fix.** A comment in `diagnose` says it can misjudge some shapes, such as aligned slots, which release 0.2 adds.

This is one artificial shape on one desktop. For the iPad and for real sketches, it is only a risk assessment.

**What would settle it.** Time a full solve and a drag on the owner's iPad for chains, a grid and many small groups, with arcs and slots once they exist. Record the median, the 95th percentile and the time of the rank check. Then try one system kept for the whole drag, so that the rank check runs once.

## Ideas to adopt

Releases are those in the [roadmap](../ROADMAP.md#release-plan). Each idea is a proposal.

| Idea | Why it helps | Release | Check first |
| --- | --- | --- | --- |
| **Lines and arcs in one tool.** Dune 3D's [contour tool](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/core/tools/tool_draw_contour.hpp#L15-L28) continues from the last point and switches between line, arc and curve. | **Strong for Pencil.** A profile becomes one chain of strokes with no return to a toolbar. | 0.2 | Whether a curved stroke is told from a straight one reliably, and how a finger user switches |
| **Only constraints that fit.** The menu [asks each tool whether it applies](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/editor/editor.cpp#L615-L625) and [previews it on hover](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/editor/editor.cpp#L548-L583). | **Strong for touch.** A short bar near the selection replaces a long list. | 0.2 | A touch replacement for hover, such as holding a button. Cost of a preview solve |
| **Sketching without a separate mode.** Drawing tools use the group's [active workplane](https://github.com/dune3d/dune3d-docs/blob/ea8ba84b1f5e505535cc2673e74ec42932e6b1df/groups.rst?plain=1#L10-L13), and the 3D view stays. | **Good for touch and Pencil.** Tap a face and draw. AtlasCAD now opens a sketch session. | 0.2 | One finger must not both draw and orbit. The active sketch must be obvious. Undo must stay clear. |
| **Reference dimensions.** [Any distance or angle can only measure](https://github.com/dune3d/dune3d-docs/blob/ea8ba84b1f5e505535cc2673e74ec42932e6b1df/feature-overview.rst?plain=1#L55-L58). | Shows a size without adding a conflict | 0.2 | File format, and how it looks different from a driving dimension |
| **One solver system per drag**, with a time budget | Smooth dragging with Pencil | 0.2 | The measurement above, and equal results to today's solver |
| **Constraints in 3D, as end conditions only.** Dune 3D [constrains an extrusion's length](https://github.com/dune3d/dune3d-docs/blob/ea8ba84b1f5e505535cc2673e74ec42932e6b1df/feature-overview.rst?plain=1#L47-L50) to other geometry. | **Good for touch.** Drag the arrow onto a vertex or face to get "up to here". | 0.3 | Needs stable vertex and face references. The roadmap does not list it. |
| **Steps declare what they need.** Dune 3D [refuses an impossible reorder](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/document.cpp#L387-L394) and [finds everything a deletion affects](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/document.cpp#L449-L517). | Safe reordering. The user can see the effects before confirming. | 0.4 | Agreement with the dependency graph in the architecture |
| **Sketches as separate steps.** An extrusion [names its source sketch](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/group/group_sweep.hpp#L18-L24), so several can use it. | Draw once, use many times | 0.4 | It changes the file format. Decide before 0.3 adds more features that hold sketches. |
| **Open newer files read-only.** Dune 3D [does this](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/core/core.hpp#L190-L194). AtlasCAD refuses them. | The user can still look at the part | 0.5 | Unknown features must be reported, never hidden. The Phase 6 exit test expects a refusal. |
| **A body starts at a chosen step.** In Dune 3D it is [a mark on a group](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/group/group.hpp#L87), and a separate step [combines two bodies](https://github.com/dune3d/dune3d-docs/blob/ea8ba84b1f5e505535cc2673e74ec42932e6b1df/groups.rst?plain=1#L243-L255). | Several bodies without a second structure | 0.6 | Whether an explicit body ID is safer when steps are reordered |
| **Rebuild from the first changed step** | Faster edits on long parts | 1.0 | Same result as a full rebuild. Skip unrelated bodies, which Dune 3D does not. |

**Rejected**

- **A general 3D constraint solver.** It brings back the copied unknowns that slowed Dune 3D, and would reopen the solver choice in [D7](../DECISIONS.md). Free 3D lines are also hard to place with a Pencil on a flat screen.
- **Workplanes in place of face references.** They are robust, but need more steps than tapping a face.
- **An undo limit of 50.** The roadmap requires 100 operations to be undone.

**Possible changes to other documents.** If the owner agrees, the roadmap could name "up to face" in 0.3, and the file format for separate sketches could be decided before 0.3. This page changes neither.

## Mistakes to avoid

1. **Storing an edge by its number.** See [the fillet](#fillet) and [issue #322](https://github.com/dune3d/dune3d/issues/322).
2. **Skipping a lost reference silently.** The [fillet code](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/solid_model/solid_model_local_operation.cpp#L40-L53) never reports a number it did not find.
3. **Working around it with "fillets last".** The [manual](https://github.com/dune3d/dune3d-docs/blob/ea8ba84b1f5e505535cc2673e74ec42932e6b1df/groups.rst?plain=1#L201-L204) recommends this, but [users who adjust earlier sketches](https://github.com/dune3d/dune3d/issues/98) still lose fillets.
4. **Deleting constraints during a rebuild.** [Invalid ones are erased](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/document.cpp#L137-L140). Show them as broken and let the user repair them.
5. **Continuing past a failed step.** [Later steps use an older solid](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/document/solid_model/solid_model.cpp#L11-L35), and an export can lack the failed one *(inferred)*.
6. **Failing a whole fillet without naming the edge.** In [issue #82](https://github.com/dune3d/dune3d/issues/82), one difficult edge stops all others, and the message is only "not done".
7. **Giving the solver unknowns for copies.** See [Solver speed](#solver-speed). Calculate copies from the original.
8. **Rebuilding unrelated bodies.** See [issue #287](https://github.com/dune3d/dune3d/issues/287) and [issue #241](https://github.com/dune3d/dune3d/issues/241).
9. **Restoring the document on some errors only.** [Starting a tool](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/core/core.cpp#L462-L474) is treated differently from [updating it](https://github.com/dune3d/dune3d/blob/a4b2503be9679fb843f19f2c08394268dde623c8/src/core/core.cpp#L603-L615).
10. **Saving only on request.** A user [lost work in a crash](https://github.com/dune3d/dune3d/issues/310). AtlasCAD already saves each accepted edit.

## Not verified

- **Dune 3D in use.** It was not built or run. Behaviour comes from its source, manual and issue reports.
- **Fillet edge cases.** What happens when no edge is left, and whether an export lacks a failed fillet.
- **Workplane cases.** That a plane follows a changed length, stays in place and becomes free after its reference is deleted, and does not notice a removed face.
- **Partial edits** after a tool fails while starting, and undo without a rebuild.
- **SolveSpace's speed.** The author's statements were not measured. That the copies passed through both of SolveSpace's shortcuts is inferred.
- **PlaneGCS beyond the timed shape.** This covers the iPad, real sketches, redundant or difficult sketches, memory near the limits, and sizes above 300 lines.
- **The proposed solver fix.** Keeping one system for a whole drag was not tried.
- **The ideas for touch and Pencil.** None was tried on an iPad.
- **Licensing.** The ideas-only rule is a project precaution, not legal advice.
