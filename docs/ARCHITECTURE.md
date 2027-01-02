# Architecture proposal and feasibility evidence

**Direction approved · 2026-12-30.** [D1](DECISIONS.md) authorizes the portable proof. The immediate question is whether a small portable core can preserve the same analytic solid through cutting, display preparation and STEP exchange. The signed iPad rendering test is a separate gate.

## Proposed boundaries

These are responsibilities. Phase 1 only needs the kernel adapter, mesh extraction, STEP adapter and a test driver. Keep them in one portable build until there is a measured reason to split them.

| Responsibility | Owns | Contract |
| --- | --- | --- |
| Document model | Units, persistent entity IDs, parameters, constraints, feature definitions and imported exact bodies | One committed revision, no UI or GPU objects |
| Sketch solver | Local 2D equations in a defined sketch plane | Solved coordinates, degrees of freedom, residuals and conflict IDs or a failure |
| Feature engine | Dependency graph, evaluation order, suppression and history | Evaluate a proposed edit against a base revision, return candidate bodies and provenance |
| Geometry kernel | Analytic geometry, topology, tolerances, validity and exact queries | Own the evaluated B-Rep in C++, keep OCCT types private |
| Tessellation | Per-face positions, normals, indices and revision-local selection IDs | Disposable, immutable display snapshots |
| Rendering | Metal resources, camera, depth and picking passes | Consume snapshots, publish hit candidates tagged with revision |
| Interaction | Pencil samples, gesture arbitration, snaps and tool state | Issue value-based commands, confirm precise hits with the kernel |
| UI | SwiftUI controls, inspectors and user feedback | Display state and errors on the main thread |
| Import and export | STEP exact bodies and STL mesh data | Validate in isolation, report units and any losses |
| Persistence and recovery | Versioned native storage, migrations, autosave and rollback | Publish verified revisions atomically, preserve the last good copy |

Exact B-Rep means curves, surfaces and trimmed topology with numerical tolerances. It does not imply infinite precision. Use double precision in millimetres for modelling. The feature definitions capture design intent. The current valid B-Rep answers solid queries, measurements and STEP export. Mesh edits never feed those paths.

## Kernel evidence

[OCCT 8.0.2](https://github.com/Open-Cascade-SAS/OCCT/releases/tag/V8_0_2) was the latest stable release returned during review. Proposed source pin `83f9abe9477af36e4ca218e1468068aed052779f`. The [root CMake project](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/CMakeLists.txt) specifies CMake 3.10 minimum, C++17 by default and shared or static libraries. Start with MSVC x64 and explicit `BUILD_RELEASE_DISABLE_EXCEPTIONS=OFF` so Release retains OCCT checks that depend on exceptions. Verify effective flags for each configuration.

Start from the [module map](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/adm/MODULES). Try FoundationClasses, ModelingData, ModelingAlgorithms and `BUILD_ADDITIONAL_TOOLKITS=TKDESTEP`. Exclude DRAW, examples and optional dependencies where possible. Measure what actually links. [TKDESTEP](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/DataExchange/TKDESTEP/EXTERNLIB.cmake) depends on [TKXCAF](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/DataExchange/TKXCAF/EXTERNLIB.cmake), which names TKService, TKV3d and TKVCAF. A headless caller can still incur visualization dependencies. Test disabling FreeType and optional parallel backends before depending on that configuration.

The [upstream iOS script](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/adm/scripts/ios_build.sh) defaults to static arm64 device output and an old 8.0 deployment target. It is evidence of a porting route. Test with current Apple SDKs, separate device and simulator builds, required resource files and a signed app before accepting portability.

### Operation sequence verified in headers

1. Build a [box](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKPrim/BRepPrimAPI/BRepPrimAPI_MakeBox.hxx) and an [axial cylinder](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKPrim/BRepPrimAPI/BRepPrimAPI_MakeCylinder.hxx). Extend the cutter beyond both ends so the reference case avoids coincident caps.
2. Configure [BRepAlgoAPI_Cut](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKBO/BRepAlgoAPI/BRepAlgoAPI_Cut.hxx) before building. Use non-destructive mode. Check completion, errors, warnings, nulls, [validity](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKTopAlgo/BRepCheck/BRepCheck_Analyzer.hxx), closure, classification and [volume from surfaces](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKTopAlgo/BRepGProp/BRepGProp.hxx). A valid shape can still be the wrong part.
3. [Mesh](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKMesh/BRepMesh/BRepMesh_IncrementalMesh.hxx) with fixed deflections, inspect status flags and require [triangulation](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingData/TKBRep/BRep/BRep_Tool.hxx) on every fixture face. Apply location transforms once. Transform normals consistently and flip winding for reversed orientation XOR mirrored placement, as in [RWMesh](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/DataExchange/TKRWMesh/RWMesh/RWMesh_FaceIterator.hxx). Convert one-based indices with bounds checks. Preserve hard edges and intentional duplicates.
4. Send the B-Rep directly to the [STEP writer](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/DataExchange/TKDESTEP/STEPControl/STEPControl_Writer.hxx) with [millimetres](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/DataExchange/TKDESTEP/DESTEP/DESTEP_Parameters.hxx). Require successful transfer and write, then verify both file units and transferred roots with a fresh [reader](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/DataExchange/TKDESTEP/STEPControl/STEPControl_Reader.hxx). Revalidate before publishing the export.

## Apple integration options

| Route | What it buys | What must be proved |
| --- | --- | --- |
| Upstream OCCT plus a narrow C interface over C++ | Same kernel source and STEP adapter on Windows and Apple. Explicit ownership, diagnostics and data copies. Recommended for the experiment. | Build and maintain adapters, package both Apple targets, test lifetime and errors, review LGPL obligations |
| OCCTSwift v4.1.1 | Swift API and an existing Apple packaging path, including STEP | Reconcile patched kernel with Windows fixtures, verify artifact and maintenance risk, audit both licenses |
| Direct Swift/C++ or Objective-C++ facade | Less explicit marshalling or convenient Apple types | Imported type and lifetime rules or an Apple-only adapter. [Swift cannot catch C++ exceptions](https://www.swift.org/documentation/cxx-interop/status/). Retain a guarded C++ boundary in either case. |

[OCCTSwift v4.1.1](https://github.com/SecondMouseAU/OCCTSwift/releases/tag/v4.1.1) was published December 24. [Main](https://github.com/SecondMouseAU/OCCTSwift/commit/c6d8a1181e9308641e0624605543acbc055aaa2d) had subsequent activity. The [manifest](https://github.com/SecondMouseAU/OCCTSwift/blob/v4.1.1/Package.swift) declares Swift tools 6.1, Swift 6 mode, C++17, iOS 15 and macOS 12. Its checksummed Apple kernel is `kernel-8.0.2-c3`. Comments disagree on 51 versus 79 included patches. The detailed c3 notes say 79. No binary was inspected. The [build script](https://github.com/SecondMouseAU/OCCTSwift/blob/v4.1.1/Scripts/build-occt.sh) targets arm64 device, simulator and Mac. [CI](https://github.com/SecondMouseAU/OCCTSwift/blob/v4.1.1/.github/workflows/ci.yml) includes macOS tests and a simulator smoke build.

The Objective-C++ sources expose [cut, common and fuse](https://github.com/SecondMouseAU/OCCTSwift/blob/v4.1.1/Sources/OCCTBridge/src/OCCTBridge_Modeling_Boolean.mm), [meshing](https://github.com/SecondMouseAU/OCCTSwift/blob/v4.1.1/Sources/OCCTBridge/src/OCCTBridge_Mesh.mm) and [STEP transfer](https://github.com/SecondMouseAU/OCCTSwift/blob/v4.1.1/Sources/OCCTBridge/src/OCCTBridge_IO_StepFormat.mm). Validate face coverage and geometry independently of wrapper return values. Avoid linking two kernel builds into one app.

## Model ownership and display

A serial worker owns kernel objects and exchange sessions. Meshing can attach data to shared topology, so even display preparation belongs there. Use opaque session handles, scoped release functions and checked fixed-width buffer sizes. Catch OCCT, standard and unknown C++ exceptions inside C++. Convert failures to typed results. Validate inputs before invoking the kernel. A native crash cannot be recovered by exception handling.

The proposed SwiftUI shell hosts [MTKView](https://developer.apple.com/documentation/metalkit/mtkview) via [UIViewRepresentable](https://developer.apple.com/documentation/swiftui/uiviewrepresentable). Use [UIKit Pencil events](https://developer.apple.com/documentation/uikit/handling-input-from-apple-pencil) for precise drawing and distinguish finger navigation. Render from bounded immutable buffers, use camera-relative float positions for GPU precision, keep resources alive through GPU completion and redraw on demand. Pick visible faces using an ID target and [buffer readback](https://developer.apple.com/documentation/metal/reading-pixel-data-from-a-drawable-texture). Reject stale hits. Test edges and vertices separately in screen space and refine against exact geometry.

## Edits, identity and recovery

Order the acyclic feature graph by dependencies with a persistent ID tie-break. Pin tolerances, versions, solver starting state and execution order. Evaluate edits into isolated candidates. Commit a complete validated revision only when the base revision still matches. Drop stale results. Keep the prior valid revision on cancellation or failure, with the offending feature and diagnostics available for repair.

Assign IDs to features and semantic outputs. Combine [Modified, Generated and IsDeleted history](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/src/ModelingAlgorithms/TKBO/BRepAlgoAPI/BRepAlgoAPI_BuilderAlgo.hxx) with role, adjacency and geometry checks. A split, deletion or ambiguous match must prompt repair instead of silent retargeting. Face enumeration and GPU IDs expire with their revision.

For future native saves, retain the versioned feature definitions, units and exact data needed to reconstruct imported bodies. Write a sibling candidate, check integrity, then replace atomically using platform-supported primitives. Keep a recoverable checkpoint and journal. Validate migrations on a copy. Bound import sizes and complexity before allocation. Test interruption, storage exhaustion and recovery before entrusting real work to the app.

## Version numbers

A number belongs to one change, and two formats never share one. A change that needs a new format takes the next free number, even if an earlier number is not on the default branch yet. When #24 arrives, it takes in versions 3 and 4, and the app then opens 1 to 4.

| Part file version | Owner | What the app does |
| --- | --- | --- |
| 1 | Release 0.1 | Opens it. The file is rewritten as version 4 only when the person changes the part. |
| 2 | [#24](https://github.com/povlabs/AtlasCAD/issues/24) | Refuses it as unsupported and leaves it unchanged, until #24 is on the default branch |
| 3 | STEP import, [#23](https://github.com/povlabs/AtlasCAD/issues/23) | Opens it and rewrites it like version 1. The first feature can hold an imported solid. |
| 4 | Unused sketches, [#44](https://github.com/povlabs/AtlasCAD/issues/44) | Opens and writes it. The `sketches` list holds the sketches that no feature uses yet. |
| 5 and later | Free | Refuses it as newer and leaves it unchanged |

`ATLAS_ABI_VERSION` in [AtlasCAD.h](../bridge/include/AtlasCAD.h) counts separately. STEP import owns version 4 of the C interface. The app refuses to run with a core of another version.

## Imported solids

The app copies the picked STEP file to a private folder, and the core reads the copy on the kernel thread. The core returns the exact solid in millimetres as OCCT binary B-Rep. The [document](../apple/AtlasCAD/Document/ImportedSolid.swift) stores those bytes with the file name and a SHA-256, and every rebuild starts from the same bytes. Opening a part checks the SHA-256 before the core sees the data. A face of the import is named by its number in the stored solid, which never changes.
