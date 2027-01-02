# Open-source components AtlasCAD can use

Research for [issue #21](https://github.com/povlabs/AtlasCAD/issues/21), read on 2027-01-02. For each part of the coming releases it answers one question: is there something we can use instead of writing our own?

This page adds no dependency and authorizes no release. A "use" verdict is a recommendation. The [adoption checklist](../LICENSING.md#checklist-before-adoption) still applies to every component. Assemblies and technical drawings also still need their [own approval](../ROADMAP.md#phase-8-advanced-gated-features).

## How to read this page

**How claims are marked.** A linked claim was read at its source. *(inferred)* means concluded from reading. *(not checked)* means nobody checked it. Nothing was built or run for this page.

**Verdicts.**

- **Use:** take the component unchanged. Our own code may still be needed around it, and the section names that part.
- **Adapt:** take a part, such as a data table, and change or complete it.
- **Write our own:** nothing found fits. The section says why.

GPL components, and components with an unclear license, get neither "use" nor "adapt", because AtlasCAD [has no license yet](../LICENSING.md).

**iPad support** has three levels:

- **In AtlasCAD:** the code is in the iPad build today. The evidence is in [progress](../PROGRESS.md) and is mostly from the simulator.
- **States iOS:** the project names a minimum iOS version. The app needs 17.0 or lower. Nobody tried it in AtlasCAD *(not checked)*.
- **Portable:** the code looks portable *(inferred)*, but nobody tried it on iOS *(not checked)*.

**Releases** follow the [roadmap](../ROADMAP.md#release-plan) and the owner decision in the issue.

## Summary

| Need | Release | Best candidate | License | Last release | iPad support | Verdict |
| --- | --- | --- | --- | --- | --- | --- |
| [Solids, fillet, sweep, loft, STEP](#solids-fillet-sweep-loft-and-step) | 0.1 to 0.5. Sweep and loft are in no release yet. | OCCT | [LGPL-2.1](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/LICENSE_LGPL_21.txt) with an [exception](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/OCCT_LGPL_EXCEPTION.txt) | [8.0.2, 2026-11-22](https://github.com/Open-Cascade-SAS/OCCT/releases/tag/V8_0_2) | In AtlasCAD. The libraries for fillet, shell, sweep and loft are built. The app has no command for them yet. | **Use** |
| [Sketch solver](#sketch-solver) | 0.1 and 0.2 | PlaneGCS, from FreeCAD | [LGPL-2.1-or-later](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/Sketcher/App/planegcs/GCS.h) | [26.3, 2026-12-03](https://github.com/FreeCAD/FreeCAD/releases/tag/26.3) | In AtlasCAD | **Use** |
| [Hole and thread sizes](#hole-and-thread-sizes) | 0.3 | FreeCAD's data tables | [LGPL-2.1-or-later](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/PartDesign/App/FeatureHole.cpp) | [26.3, 2026-12-03](https://github.com/FreeCAD/FreeCAD/releases/tag/26.3) | Portable, plain data *(not checked)* | **Adapt** |
| [Trim and intersection](#trim-and-intersection) | 0.2 | OCCT `Geom2dAPI_InterCurveCurve` | LGPL-2.1 with the same exception | [8.0.2, 2026-11-22](https://github.com/Open-Cascade-SAS/OCCT/releases/tag/V8_0_2) | In AtlasCAD's build, but not called yet | **Use** |
| [Assembly solver](#assembly-solver) | None. Phase 8, needs approval. | OndselSolver | [LGPL-2.1](https://github.com/FreeCAD/OndselSolver/blob/4be80eef02a3486cda0d78f3ccbb308d207a9639/LICENSE) | None. Last commit [2026-09-19](https://github.com/FreeCAD/OndselSolver/commit/4be80eef02a3486cda0d78f3ccbb308d207a9639) | Portable *(not checked)* | **Use** |
| [Sketch offset](#sketch-offset-linked-to-its-source) | 0.2 | OCCT `BRepOffsetAPI_MakeOffset` | LGPL-2.1 with the same exception | [8.0.2, 2026-11-22](https://github.com/Open-Cascade-SAS/OCCT/releases/tag/V8_0_2) | Portable, its library is built. The class is not used yet *(not checked)* | **Use** |
| [Equations and global variables](#equations-and-global-variables) | 0.4, as "named values" | muParser | [BSD text with two conditions](https://github.com/beltoforion/muparser/blob/v2.4.0/LICENSE) | [2.4.0, 2027-01-01](https://github.com/beltoforion/muparser/releases/tag/v2.4.0) | Portable *(not checked)* | **Use** |
| [3MF export](#3mf-export) | 0.5 | lib3mf | [BSD text with two conditions](https://github.com/3MFConsortium/lib3mf/blob/v2.5.0/LICENSE) | [2.5.0, 2026-02-24](https://github.com/3MFConsortium/lib3mf/releases/tag/v2.5.0) | Portable *(not checked)* | **Use** |
| [Standard parts](#standard-parts) | None named | BOLTS data files | LGPL-2.1+ in [each file used](https://github.com/boltsparts/boltsparts/blob/5c83300a57761f70db87f50c9a1f647c7278a4c2/data/hex.blt). The code is GPL. | None in the current repository. Last commit [2022-11-17](https://github.com/boltsparts/boltsparts/commit/5c83300a57761f70db87f50c9a1f647c7278a4c2) | Portable, plain data *(not checked)* | **Adapt** |
| [Technical drawings and hidden lines](#technical-drawings-and-hidden-lines) | None. Phase 8, needs approval. | OCCT `HLRBRep`, for the lines only | LGPL-2.1 with the same exception | [8.0.2, 2026-11-22](https://github.com/Open-Cascade-SAS/OCCT/releases/tag/V8_0_2) | In AtlasCAD's build, but not called yet | **Use** |
| [Icons](#icons) | 0.2 | Lucide, beside Apple's SF Symbols | [ISC, some icons MIT](https://github.com/lucide-icons/lucide/blob/1.98.0/LICENSE) | [1.98.0, 2026-12-31](https://github.com/lucide-icons/lucide/releases/tag/1.98.0) | Portable, SVG files *(not checked)* | **Adapt** |
| [Swift interface packages](#swift-interface-packages) | 0.2 | None fits. Closest: CircularContextMenu | [MIT](https://github.com/songmoro/CircularContextMenu/blob/5bae49ca8eeb38b22bf5a4f161e9d35f8806ab38/README.md) | [v0.1.1 tag, 2025-10-15](https://github.com/songmoro/CircularContextMenu/commit/5bae49ca8eeb38b22bf5a4f161e9d35f8806ab38) | States iOS 16 *(not checked in AtlasCAD)* | **Write our own** |

## Known before this page

### Solids, fillet, sweep, loft and STEP

**Use OCCT.** It is already the kernel. The [tests in #4](https://github.com/povlabs/AtlasCAD/issues/4#issuecomment-8290950750) ran 1,662 cases on Windows and recommend keeping it, with extra checks on every result. Shell was the weakest tool.

AtlasCAD builds only part of OCCT. The [iPad script](../../tools/apple/build-core.sh) and the [Windows script](../../tools/build-occt.ps1) ask for `TKPrim`, `TKBO`, `TKBool`, `TKFillet`, `TKOffset`, `TKMesh`, `TKDESTEP` and what these need.

| Feature | OCCT library | Built today |
| --- | --- | --- |
| Extrude, revolve, Boolean, STEP | `TKPrim`, `TKBO`, `TKDESTEP` | Yes |
| Fillet, chamfer | `TKFillet`, which [needs `TKBool`](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKFillet/EXTERNLIB.cmake) | Yes, not used yet |
| Shell, sweep, loft | `TKOffset`, which [needs `TKFillet` and `TKBool`](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKOffset/EXTERNLIB.cmake) | Yes, in the core with [result checks](../../src/checked.hpp). No command in the app yet |

**Other candidates.** None was searched for here, because #4 already settled the kernel.

**Check before the app uses these libraries:** build time and speed on the iPad. Both are *(not checked)*. Shell, sweep and loft should add [about 4.9 MB](../PROGRESS.md) to the app, estimated from test libraries.

### Sketch solver

**Use PlaneGCS.** It is already in the app, [unmodified](../../third_party/README.md). The [comparison in #5](https://github.com/povlabs/AtlasCAD/issues/5#issuecomment-8290951208) found that it reports which values are still free, and that it supports ellipses and B-splines.

**Other candidates.** SolveSpace's `libslvs` is [GPL version 3 or later](https://github.com/solvespace/solvespace/blob/v3.3/README.md), so it is rejected. #5 also found no ellipses and no line-to-circle tangency in it.

**Check next:** drag speed on the iPad, which is [not yet measured](../PROGRESS.md).

### Hole and thread sizes

**Adapt FreeCAD's tables.** They are plain data: [one file per screw standard](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/PartDesign/Resources/Hole/iso4762.json) for head sizes, and [thread and clearance tables in `FeatureHole.cpp`](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/PartDesign/App/FeatureHole.cpp). The C++ around the tables depends on FreeCAD's document, so [#3](https://github.com/povlabs/AtlasCAD/issues/3#issuecomment-8290950265) advises reading it only.

- **Sources of the values.** `FeatureHole.cpp` names standards such as ISO 273 for clearance holes, but also two web shops and Wikipedia. `iso4762.json` names no source.
- **License.** `FeatureHole.cpp` states LGPL-2.1-or-later. `iso4762.json` has no license field, so the [repository license, LGPL-2.1](https://github.com/FreeCAD/FreeCAD/blob/26.3/LICENSE), is taken to cover it *(inferred)*.

**Other candidates.** BOLTS and the Fasteners workbench hold screw sizes, not hole sizes *(inferred)*. Both are judged under [standard parts](#standard-parts).

**Check before adopting:** every value we ship against the standard. None was compared *(not checked)*.

### Trim and intersection

**Use OCCT.** [`Geom2dAPI_InterCurveCurve`](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKGeomAlgo/Geom2dAPI/Geom2dAPI_InterCurveCurve.hxx) finds the points where two 2D curves cross, and the segments where they touch along a length. Its library, `TKGeomAlgo`, is built for [both](../../tools/apple/build-core.sh) [platforms](../LICENSING.md#proof-inventory) as a dependency. It is not yet in the [link list](../../CMakeLists.txt).

**Our part:** moving constraints to the remaining pieces after a trim. [#7](https://github.com/povlabs/AtlasCAD/issues/7#issuecomment-8290952040) found nothing to copy for this.

**Other candidates.** Replicad is [MIT](https://github.com/sgenoud/replicad/blob/7904f46d3f08f16198c8a218ae5df37cbb23d20d/LICENSE), but #7 shows that it [calls the same OCCT class](https://github.com/sgenoud/replicad/blob/7904f46d3f08f16198c8a218ae5df37cbb23d20d/packages/replicad/src/lib2d/intersections.ts#L37-L80).

**Check before adopting:** results for tangent and overlapping curves *(not checked)*.

### Assembly solver

**Use OndselSolver**, if assemblies are approved. Evaluate it first. It is the only candidate found that solves 3D joints, is not GPL and is already used by a CAD app.

- **Home.** It lives at [FreeCAD/OndselSolver](https://github.com/FreeCAD/OndselSolver). The original [Ondsel repository](https://github.com/Ondsel-Development/OndselSolver) was archived on 2025-03-01.
- **Use in practice.** FreeCAD's [assembly module includes it](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/Assembly/App/AssemblyObject.cpp).
- **Dependencies.** It is C++17, and its [build files](https://github.com/FreeCAD/OndselSolver/blob/4be80eef02a3486cda0d78f3ccbb308d207a9639/OndselSolver/CMakeLists.txt) link no other library. They [build a shared library on Apple systems](https://github.com/FreeCAD/OndselSolver/blob/4be80eef02a3486cda0d78f3ccbb308d207a9639/CMakeLists.txt), and our iPad build is static.
- **Platforms.** Its [checks](https://github.com/FreeCAD/OndselSolver/blob/4be80eef02a3486cda0d78f3ccbb308d207a9639/.github/workflows/build.yml) run on Ubuntu, Windows and macOS. iOS is not among them.
- **Maturity.** It has no releases, and its [README](https://github.com/FreeCAD/OndselSolver/blob/4be80eef02a3486cda0d78f3ccbb308d207a9639/README.md) is a few lines long.

**Our part:** choosing faces and edges for mates, and keeping them linked when parts change *(inferred)*.

**Other candidates.** SolveSpace is GPL, see above. PlaneGCS is 2D only.

**Check before adopting:** solver quality, speed, contradictory mates and an iOS build. All are *(not checked)*.

## Searched for this page

### Sketch offset, linked to its source

This is two jobs: the offset shape, and a link that keeps it following its source.

**Shape: use OCCT.** [`BRepOffsetAPI_MakeOffset`](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKOffset/BRepOffsetAPI/BRepOffsetAPI_MakeOffset.hxx) offsets wires in a plane. It offers rounded or sharp corners and an open result, and it reports which new shapes came from which source shape. FreeCAD's [sketch offset](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/Sketcher/Gui/DrawSketchHandlerOffset.h) uses this class and turns the result back into lines, arcs, circles and ellipses. It is in `TKOffset`, which both build scripts build. Shell needs the same library in 0.3.

**Link: our part, on top of PlaneGCS.** FreeCAD's tool shows a method: after the offset it can add parallel, shared-centre and distance constraints between source and copy. That code is tied to FreeCAD's interface, so take the idea and not the code. PlaneGCS already has the [parallel, point-to-line, circle-to-circle and circle-to-line distance constraints](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/Sketcher/App/planegcs/GCS.h). Whether one shared distance value can drive a whole offset chain is *(not checked)*. FreeCAD's tool has no B-spline support.

| Other candidate | License | Last release | Why not |
| --- | --- | --- | --- |
| [cavalier_contours](https://github.com/jbuckmccready/cavalier_contours/blob/0.9.0/README.md), Rust | MIT or Apache-2.0 | [0.9.0, 2026-08-20](https://github.com/jbuckmccready/cavalier_contours/releases/tag/0.9.0) | Keeps arcs and handles open chains, but has only rounded corners. It adds Rust to our build. Best fallback if OCCT disappoints. |
| [CavalierContours](https://github.com/jbuckmccready/CavalierContours/blob/31a012947aa2e7e9474e2ec90502825afe8b99a4/README.md), C++ | [MIT](https://github.com/jbuckmccready/CavalierContours/blob/31a012947aa2e7e9474e2ec90502825afe8b99a4/LICENSE) | None. Last commit [2024-08-28](https://github.com/jbuckmccready/CavalierContours/commit/31a012947aa2e7e9474e2ec90502825afe8b99a4) | Its author no longer develops it and points to the Rust version. |
| [Clipper2](https://github.com/AngusJohnson/Clipper2/blob/Clipper2_2.0.1/README.md) | [BSL-1.0](https://github.com/AngusJohnson/Clipper2/blob/Clipper2_2.0.1/LICENSE) | [2.0.1, 2025-12-19](https://github.com/AngusJohnson/Clipper2/releases/tag/Clipper2_2.0.1) | [Takes paths made of points](https://github.com/AngusJohnson/Clipper2/blob/Clipper2_2.0.1/CPP/Clipper2Lib/include/clipper2/clipper.offset.h), so arcs become short lines *(inferred)*. |

**Check before adopting:** inward offsets that make pieces vanish, single lines, open chains, and the added app size. All are *(not checked)*.

### Equations and global variables

**Parsing and calculating: use muParser.**

- It can [list the variables that an expression uses](https://github.com/beltoforion/muparser/blob/v2.4.0/include/muParserBase.h), through `GetUsedVar`. We need that to sort equations.
- It allows [unit endings](https://beltoforion.de/en/muparser/features.php) such as `3m`. They only multiply the number. Nothing stops a user from adding a length to an angle *(inferred)*.
- It has no external library. OpenMP is [on by default](https://github.com/beltoforion/muparser/blob/v2.4.0/CMakeLists.txt) and can be switched off.

**Our part:**

- **Units:** checking that lengths and angles are not mixed.
- **Order:** calculating each equation after the ones it uses.
- **Cycles:** refusing equations that depend on each other.

| Other candidate | License | Last release | Why not |
| --- | --- | --- | --- |
| [TinyExpr](https://github.com/codeplea/tinyexpr/blob/v1.2/README.md) | [zlib](https://github.com/codeplea/tinyexpr/blob/v1.2/LICENSE) | [1.2, 2026-12-30](https://github.com/codeplea/tinyexpr/releases/tag/v1.2) | Two files and very simple, but its [interface](https://github.com/codeplea/tinyexpr/blob/v1.2/tinyexpr.h) cannot list the variables used. |
| [ExprTk](https://github.com/ArashPartow/exprtk/blob/1e4a80b5ec9b4832ed59c6faa65f625a01b18ef0/readme.txt) | MIT | None. Last commit [2025-01-01](https://github.com/ArashPartow/exprtk/commit/1e4a80b5ec9b4832ed59c6faa65f625a01b18ef0) | Can list variables too. It is a whole small language, more than we need. Good fallback. |
| [Expression](https://github.com/nicklockwood/Expression/blob/1.13.11/Sources/Expression.swift), Swift | [MIT](https://github.com/nicklockwood/Expression/blob/1.13.11/LICENSE.md) | No releases. Tag 1.13.11, [commit of 2026-12-28](https://github.com/nicklockwood/Expression/commit/1101a8e726994b88314a34828181d6e6f1bfa300). Its [package file](https://github.com/nicklockwood/Expression/blob/1.13.11/Expression.podspec.json) calls the same version 0.13.11. | [States iOS 11](https://github.com/nicklockwood/Expression/blob/1.13.11/Expression.podspec.json) and lists its symbols. It is Swift, so the C++ core and its Windows tests could not use it. |
| OCCT's [expression classes](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKExpress/ExprIntrp/ExprIntrp_GenExp.hxx) | LGPL-2.1 with exception | 8.0.2, 2026-11-22 | They [refuse a variable that refers to itself](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKExpress/Expr/Expr_NamedUnknown.cxx). The parser header offers only "done" or "not done", so users would get poor error messages *(inferred)*. `TKExpress` is not built today. |
| FreeCAD's [expressions](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/App/Expression.h) | LGPL-2.1-or-later | 26.3, 2026-12-03 | Understand units, but depend on FreeCAD's document and Python. Good to read. |

**Check before adopting:** version 2.4.0 is one day old on the reading date, and nobody built it for iOS. Its build asks for C++20, and our core uses two other versions:

- The [OCCT part](../../CMakeLists.txt) asks for C++17. Whether muParser's headers work there is *(not checked)*.
- The [sketch solver part](../../cmake/solver.cmake), which is PlaneGCS and `src/sketch.cpp`, is compiled as C++23. Whether muParser's headers work there is also *(not checked)*.

### 3MF export

**Use lib3mf.** It comes from the 3MF Consortium, [reads, writes and validates 3MF](https://github.com/3MFConsortium/lib3mf/blob/v2.5.0/README.md), and is C++. It therefore fits the core and could be tested on Windows *(inferred)*.

- **Platforms.** The README names Windows, Linux and macOS. It does not name iOS. A [search of its issues](https://github.com/3MFConsortium/lib3mf/issues?q=ios) showed none about iOS in the titles.
- **Bundled code.** Its [credits](https://github.com/3MFConsortium/lib3mf/blob/v2.5.0/SDK/Credits.txt) list libzip, zlib, cpp-base64 and fast_float, each with its own permissive license and notice.
- **Build.** It is a shared library by default. Its [build file](https://github.com/3MFConsortium/lib3mf/blob/v2.5.0/CMakeLists.txt) has an option for a static one.

**Our part:** the mesh. The [3MF core specification](https://github.com/3MFConsortium/spec_core/blob/master/3MF%20Core%20Specification.md) asks for a closed mesh for a solid part, in which every edge is shared by exactly two triangles. AtlasCAD's mesh [repeats points between faces on purpose](../ROADMAP.md#phase-1-portable-exact-geometry-proof-on-windows), so they must be merged first.

| Other candidate | License | Last release | Why not first |
| --- | --- | --- | --- |
| [ThreeMF](https://github.com/tomasf/ThreeMF/blob/0.3.3/README.md), Swift | [MIT](https://github.com/tomasf/ThreeMF/blob/0.3.3/LICENSE) | [0.3.3, 2026-10-11](https://github.com/tomasf/ThreeMF/releases/tag/0.3.3) | [States iOS 13](https://github.com/tomasf/ThreeMF/blob/0.3.3/Package.swift), so it is the best fallback. It turns on C++ interoperability, which [spreads to packages that use it](https://www.swift.org/documentation/cxx-interop/project-build-setup/), and Windows tests could not cover it *(inferred)*. |
| Our own writer on [miniz](https://github.com/richgel999/miniz/blob/3.1.2/readme.md) | [MIT](https://github.com/richgel999/miniz/blob/3.1.2/LICENSE) | [3.1.2, 2026-07-01](https://github.com/richgel999/miniz/releases/tag/3.1.2) | Small, because a 3MF file is a ZIP with XML inside. D12 prefers an existing writer. |
| Our own writer on [ZIPFoundation](https://github.com/weichsel/ZIPFoundation/blob/0.9.21/README.md), Swift | [MIT](https://github.com/weichsel/ZIPFoundation/blob/0.9.21/LICENSE) | [0.9.21, 2026-11-21](https://github.com/weichsel/ZIPFoundation/releases/tag/0.9.21) | States iOS support, at most 15.0 depending on the Swift version. Same reason as miniz. |
| OCCT | LGPL-2.1 with exception | 8.0.2, 2026-11-22 | Its [file format folders](https://github.com/Open-Cascade-SAS/OCCT/tree/V8_0_2/src/DataExchange) include STL, OBJ and glTF, but none for 3MF. |

**Check before adopting:** an iOS build, app size, and whether slicer apps open the result. All are *(not checked)*.

### Standard parts

**Adapt the BOLTS data files** for screws, nuts, washers and bearings. Only the data files named here are meant, not the BOLTS program.

- **License of the data.** In BOLTS the [creator of each part chooses its license](https://boltsparts.github.io/en/docs/0.4/document/general/licensing.html), and each file states it. The files for [hexagon screws](https://github.com/boltsparts/boltsparts/blob/5c83300a57761f70db87f50c9a1f647c7278a4c2/data/hex.blt), [socket screws](https://github.com/boltsparts/boltsparts/blob/5c83300a57761f70db87f50c9a1f647c7278a4c2/data/hex_socket.blt), [nuts](https://github.com/boltsparts/boltsparts/blob/5c83300a57761f70db87f50c9a1f647c7278a4c2/data/nut.blt), [washers](https://github.com/boltsparts/boltsparts/blob/5c83300a57761f70db87f50c9a1f647c7278a4c2/data/washer.blt) and [bearings](https://github.com/boltsparts/boltsparts/blob/5c83300a57761f70db87f50c9a1f647c7278a4c2/data/bearings.blt) each say LGPL 2.1+. Other files were not read *(not checked)*.
- **License of the code.** BOLTS as a whole is [GPL version 3](https://github.com/boltsparts/boltsparts/blob/5c83300a57761f70db87f50c9a1f647c7278a4c2/LICENSE). Its code is rejected. Do not copy its shape scripts.
- **Sources.** The files say where the sizes come from. These are mostly supplier web pages, and for some bearings an old paper catalogue. They are not the standards themselves. Some listed standards, such as DIN 933, are marked as withdrawn.
- **Age.** The last commit is from 2022. An [archived repository](https://github.com/boltsparts/BOLTS_archive/releases/tag/v0.4.1) holds the last release, v0.4.1 of 2021-09-13.

**Our part:** building the shapes with OCCT from the sizes, and the screen to choose a part.

| Other candidate | License | Last release | Why not |
| --- | --- | --- | --- |
| [Fasteners workbench](https://github.com/shaise/FreeCAD_FastenersWB/tree/V0.6.10-beta) | Unclear. The [license file](https://github.com/shaise/FreeCAD_FastenersWB/blob/V0.6.10-beta/LICENSE) is LGPL-2.1, but the [README](https://github.com/shaise/FreeCAD_FastenersWB/blob/V0.6.10-beta/README.md) says GPLv2. | No releases. Tag V0.6.10-beta, [commit of 2026-12-28](https://github.com/shaise/FreeCAD_FastenersWB/commit/7e48c4e33ca441f99793f22a074e32de0906a168) | It moved to LGPL in November 2026 although [two contributors had not answered](https://github.com/shaise/FreeCAD_FastenersWB/issues/307). Rejected until that is clear. It is newer than BOLTS, so look again later. Its README names no source for the sizes. |
| [FreeCAD parts library](https://github.com/FreeCAD/FreeCAD-library/tree/398e28462638aa1ce4d234d187b169a271d557bf/Mechanical%20Parts) | [CC-BY-3.0](https://github.com/FreeCAD/FreeCAD-library/blob/398e28462638aa1ce4d234d187b169a271d557bf/LICENSE-Assets) for the parts | None. Last commit [2026-12-25](https://github.com/FreeCAD/FreeCAD-library/commit/398e28462638aa1ce4d234d187b169a271d557bf) | Finished models in FreeCAD and STEP format, each with its own author to credit. Fixed models do not give a size table. Useful for single special parts. |

**Check before adopting:** every size against the standard or a maker's catalogue *(not checked)*.

### Technical drawings and hidden lines

**Hidden lines: use OCCT.** [`HLRBRep_Algo`](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKHLR/HLRBRep/HLRBRep_Algo.hxx) splits a part, seen from one direction, into visible and hidden lines. [`HLRBRep_HLRToShape`](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKHLR/HLRBRep/HLRBRep_HLRToShape.hxx) returns sharp edges, smooth edges and outlines separately. Its library, `TKHLR`, is already built for [both](../../tools/apple/build-core.sh) [platforms](../LICENSING.md#proof-inventory). OCCT also has a [faster version](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKHLR/HLRBRep/HLRBRep_PolyAlgo.hxx) that works on the mesh.

**Sheets, views and dimensions: our part.** Nothing found fits:

- FreeCAD's TechDraw is [LGPL-2.1-or-later](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/TechDraw/App/GeometryObject.cpp) and uses the same OCCT classes. But it [links Qt and four other FreeCAD modules](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/TechDraw/App/CMakeLists.txt), and its [page](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/TechDraw/App/DrawPage.h) is a FreeCAD document object. It is good to read.
- One web search found no permissively licensed library for drawing sheets and dimensions. The search was short, so repeat it if drawings are approved.

**PDF output: Apple's system.** [`UIGraphicsPDFRenderer`](https://developer.apple.com/documentation/uikit/uigraphicspdfrenderer) creates PDFs and exists since iOS 10. It is not open source and needs no dependency.

**DXF output** is not in the issue. For later: [libdxfrw](https://github.com/LibreCAD/libdxfrw) is GPL-2.0-or-later, so it is rejected.

**Check before adopting:** speed and line quality on real parts. OCCT's header warns that lines lying on top of each other are not removed. On the iPad this is *(not checked)*.

### Icons

**Keep SF Symbols for general actions. Adapt Lucide for CAD tools.**

**SF Symbols** are already in [the app](../../apple/AtlasCAD/App/EditorView.swift). They are **not open source**. Apple's [Xcode agreement](https://www.apple.com/legal/sla/docs/xcode.pdf), section 2.10, allows them only in apps for Apple products, and not in app icons or logos. Apple's [design guide](https://developer.apple.com/design/human-interface-guidelines/sf-symbols) lets us create our own symbols. Whether they cover CAD tools was *(not checked)*.

**No general icon set covers CAD.** These names were looked up as files:

| Set | License | Last release | Found | Not found under that name |
| --- | --- | --- | --- | --- |
| [Lucide](https://github.com/lucide-icons/lucide/tree/1.98.0/icons) | ISC, some icons MIT | 1.98.0, 2026-12-31 | `tangent`, `radius`, `diameter`, `spline`, `ellipse`, `equal`, `cylinder`, `axis-3d`, `ruler-dimension-line` | `fillet`, `chamfer`, `extrude`, `revolve`, `offset`, `mirror`, `perpendicular`, `parallel`, `coincident`, `concentric` |
| [Tabler](https://github.com/tabler/tabler-icons/tree/v3.65.0/icons/outline) | [MIT](https://github.com/tabler/tabler-icons/blob/v3.65.0/LICENSE) | [3.65.0, 2026-12-30](https://github.com/tabler/tabler-icons/releases/tag/v3.65.0) | `line`, `polygon`, `vector-spline`, `dimensions`, `border-radius`, `cylinder`, `equal` | `fillet`, `chamfer`, `extrude`, `revolve`, `offset`, `tangent`, `perpendicular`, `parallel`, `coincident`, `radius` |

Lucide wins because it has more sketch icons. Icons with other names may exist in both sets *(not checked)*.

**Our part:** drawing the missing CAD icons, in Lucide's style.

**Other candidates:**

- **FreeCAD's icons** cover the most: [constraints](https://github.com/FreeCAD/FreeCAD/tree/26.3/src/Mod/Sketcher/Gui/Resources/icons/constraints) and [solid tools](https://github.com/FreeCAD/FreeCAD/tree/26.3/src/Mod/PartDesign/Gui/Resources/icons). The [four](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/PartDesign/Gui/Resources/icons/PartDesign_Fillet.svg) [files](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/PartDesign/Gui/Resources/icons/PartDesign_Pad.svg) [that were](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/Sketcher/Gui/Resources/icons/constraints/Constraint_Tangent.svg) [opened](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/Sketcher/Gui/Resources/icons/constraints/Constraint_Perpendicular.svg) say "FreeCAD LGPL2+". They were drawn for a desktop app and would not match SF Symbols *(inferred)*. They are the fallback if drawing our own takes too long.
- **nen-icons** is a [new set for 3D and CAD apps](https://github.com/wrong-nebula/nen-icons/tree/f21fda9619606864f629b4695723e4518b444c2d), [MIT](https://github.com/wrong-nebula/nen-icons/blob/f21fda9619606864f629b4695723e4518b444c2d/LICENSE), with extrude, revolve, loft, sweep and shell, but no fillet, chamfer or sketch constraints. It has no releases, and its last commit is from [2026-12-10](https://github.com/wrong-nebula/nen-icons/commit/f21fda9619606864f629b4695723e4518b444c2d). It is worth a look for the solid tools.
- **Material Symbols** are [Apache-2.0](https://github.com/google/material-design-icons/blob/master/LICENSE). The last release is [4.0.0 of 2020-08-31](https://github.com/google/material-design-icons/releases/tag/4.0.0), and files were [updated on 2026-10-23](https://github.com/google/material-design-icons/commit/10ecc14790612ca8fd164e3f4ffe9c16fc50d5b7). Their CAD coverage was *(not checked)*.

**Check before adopting:** how Lucide looks beside SF Symbols, and which notices the app must show.

### Swift interface packages

**Write our own radial menu, and build the rest from SwiftUI and UIKit.** No package is needed for toolbars and panels.

| Need | Already in the system | Since iOS |
| --- | --- | --- |
| Toolbars | SwiftUI [`toolbar`](https://developer.apple.com/documentation/swiftui/view/toolbar(content:)) | 14.0 |
| Grouped tool buttons | SwiftUI [`ControlGroup`](https://developer.apple.com/documentation/swiftui/controlgroup) | 15.0 |
| Side panel for properties | SwiftUI [`inspector`](https://developer.apple.com/documentation/swiftui/view/inspector(ispresented:content:)) | 17.0 |
| Custom arrangement, such as a ring of buttons | SwiftUI [`Layout`](https://developer.apple.com/documentation/swiftui/layout) | 16.0 |
| Pencil double tap | UIKit [`UIPencilInteraction`](https://developer.apple.com/documentation/uikit/uipencilinteraction) | 12.1 |
| Pencil squeeze | UIKit [`UIPencilInteraction.Squeeze`](https://developer.apple.com/documentation/uikit/uipencilinteraction/squeeze) | 17.5 |

The app targets iPadOS 17.0, so all of these are available except Pencil squeeze. iPadOS 17.0 to 17.4 does not have it, so squeeze can only be an extra way to reach a tool.

**Why no radial menu package fits:**

| Package | License | Last release | Why not |
| --- | --- | --- | --- |
| [CircularContextMenu](https://github.com/songmoro/CircularContextMenu/blob/5bae49ca8eeb38b22bf5a4f161e9d35f8806ab38/README.md) | MIT | v0.1.1 tag, 2025-10-15 | The closest one: iOS 16, no dependencies. But it is a context menu that opens an arc of buttons after a long press or a tap. We would want a full ring with fixed directions, as in the SOLIDWORKS mouse gestures *(inferred)*. Its README does not mention Apple Pencil. It is a very small project at version 0.1. |
| [GlassFan](https://github.com/ny000815/GlassFan) | MIT | No releases. Last commit [2026-09-13](https://github.com/ny000815/GlassFan/commit/d0717aa2a7ce42b5fc559ab809f4546d0fa5e465) | Needs iOS 26. The app supports 17.0. |
| [RadialMenu](https://github.com/bradjasper/RadialMenu) | MIT | No releases. Last commit [2022-08-15](https://github.com/bradjasper/RadialMenu/commit/81994f69ff9c9be236cef4bbb846926b49b2c713) | Calls itself experimental. Needs Facebook's POP library and is not a Swift package. |
| [DiffuseMenu_Swift](https://github.com/mythkiven/DiffuseMenu_Swift) | MIT | [1.2.1, 2017-01-22](https://github.com/mythkiven/DiffuseMenu_Swift/releases/tag/1.2.1). Last commit [2026-06-14](https://github.com/mythkiven/DiffuseMenu_Swift/commit/9292c186ef22758018c6a89fc157392c7034ecb7) | An animated button menu. Offered through CocoaPods, not as a Swift package. |

**Docking and split panels:**

- A [Swift Package Index search](https://swiftpackageindex.com/search?query=docking) for "docking" found no packages. Its [toolbar results](https://swiftpackageindex.com/search?query=toolbar) were mostly for keyboards and text editors.
- [FloatingPanel](https://github.com/scenee/FloatingPanel/blob/3.2.4/README.md) is MIT, states iOS 12 and had its [last release, 3.2.4, on 2026-09-06](https://github.com/scenee/FloatingPanel/releases/tag/3.2.4). It makes sliding sheets like the one in Apple Maps. Keep it in mind if we want that.
- [SplitView](https://github.com/stevengharris/SplitView) is MIT and states iOS 15.6. Its last commit is from [2024-06-25](https://github.com/stevengharris/SplitView/commit/7737a80740919c2fa94a6e64f870d37ef77b9b5f). It adds a draggable divider, which we do not need with `inspector` *(inferred)*.

**Check before building:** whether the owner wants a radial menu in 0.2 at all. The roadmap does not name one.

## Not checked

- **iPad.** No new component was built for iOS or run on an iPad. This covers muParser, lib3mf, OndselSolver and every Swift package. The OCCT libraries for fillet, shell, sweep and loft are in the iPad build, but have not run on an iPad. Added app size is unknown for the new components, and [only estimated](../PROGRESS.md) for shell, sweep and loft.
- **OCCT calls.** Offset, 2D intersection and hidden lines were read in the headers only.
- **One offset value for a whole chain** in PlaneGCS.
- **Sizes.** No hole, thread, screw, nut, washer or bearing value was compared with a standard.
- **License details.** Only the named BOLTS files and four FreeCAD icons were opened. The license of `iso4762.json` is taken from the repository. The notices needed in the app were not worked out. This is an engineering review, not legal advice.
- **muParser's headers** in the C++17 and C++23 parts of our core.
- **3MF files in slicer apps.**
- **Icons under other names,** the CAD coverage of SF Symbols and Material Symbols, and how the sets look together.
- **Radial menu packages.** Their README files were read, not their code.
- **Drawing libraries.** One short search was made.
- **App Store rules for LGPL code,** which [LICENSING.md](../LICENSING.md#checklist-before-distribution) already lists as open.
