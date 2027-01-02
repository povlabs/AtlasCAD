# Decision log

**2026-12-30 · Phase 2 authorized.** D4 extends the earlier portable proof approval. D5 changes who does the work, not its scope.

## D15 · STEP import is part of release 0.2 · approved

On 2027-01-02 the owner approved the plan for STEP import on [issue #23](https://github.com/povlabs/AtlasCAD/issues/23). It moves from release 0.5 to 0.2 in the [release plan](ROADMAP.md) and needs no separate authorization.

- **Scope.** One exact solid, up to 32 MiB, as the first step of an empty part. A file with several solids is refused. So is one with loose geometry that belongs to the model, because nothing is left out without a word. Geometry that only draws annotations is ignored.
- **Storage.** The part file keeps the translated solid, not the STEP file. See the [decision record](../.kalfa/decisions/0052-imported-solids-stored-as-brep.md).
- **Numbers.** Part files become version 3 and the C interface becomes version 4. The [architecture](ARCHITECTURE.md#version-numbers) explains them.

## D11 · Contributors choose their models · approved

On 2026-12-31 hueypov approved this on [issue #13](https://github.com/povlabs/AtlasCAD/issues/13). HozaktasGG, the other owner, agreed outside GitHub, and hueypov confirmed that agreement on the issue the same day.

- **Order.** For each step, çırak uses the contributor's own model settings, then `.cirak.toml`, then çırak's defaults.
- **Project default.** Claude develops and coordinates, and Codex reviews. If Codex is unavailable, a separate Claude agent reviews. The values in `.cirak.toml` do not change.
- **Replaced in D5.** Claude Code Opus 5.6 is no longer the required model for coordinating, reviewing, verifying, committing and updating documents. It becomes a default.
- **Replaced in D8.** Claude is no longer the fixed main developer, nor Codex the fixed preferred reviewer. Both become defaults.
- **Replaced in D4.** D5 took over only the Codex role in D4. The required implementation model in D4, and its rule to stop if that model is unavailable, no longer apply either. The scope and evidence requirements in D4 and D5 stay.
- **What stays.** No agent accepts its own work. Someone other than the author reviews every change and reruns the applicable tests. Checks, the owner's yes before a merge and the number of fix rounds come from the repository. A contributor's model settings do not change them.
- **Cost accepted.** The same model may build and review, as long as a separate agent that is not the author reviews. This can give up the second vendor's view that D8 restored.
- **Version.** The order needs a çırak version that includes [hueypov/cirak#154](https://github.com/hueypov/cirak/pull/154). Older versions put `.cirak.toml` first.

## D10 · No Mac app in the MVP · approved

On 2026-12-31 the owner said the Mac app is not in the MVP. The MVP stays iPad only, as in the [product specification](PRODUCT_SPEC.md). A Mac app needs a new decision.

## D9 · Public repository and checks on GitHub · approved

On 2026-12-31 the owner confirmed that the repository is public on purpose, so that hosted runners cost nothing. This replaces the private repository and the start by hand in D6. The Apple workflow and a Windows workflow for the core now report the checks `proof` and `core` on every pull request. The unsigned app is uploaded only when the Apple workflow is started by hand, because anyone signed in to GitHub can download it. Delete each copy after installing it. If the repository becomes private again, macOS minutes are limited again and this needs a new decision. Installing through Sideloadly and the device gates are unchanged.

Later that day the owner approved [when the full checks run](https://github.com/povlabs/AtlasCAD/issues/11):

- **Skipped.** A pull request into `master` that changes only Markdown files, `.kalfa/` or `.cirak.toml` passes both checks without a Windows or Mac build.
- **Full.** Every other pull request, every run on `master` and every run started by hand builds and tests everything. This includes documentation pull requests into another branch. If the changed files cannot be determined for certain, the full build runs.
- **Cancelled.** A new push to a pull request cancels its older runs. Runs on `master` and runs started by hand are never cancelled this way. A failed or cancelled build never passes a check.

## D8 · Codex reviews, Claude develops · approved

On 2026-12-30 the owner said the Codex quota is back, and that Claude stays the main developer while Codex looks for bugs or does other supporting work. Claude keeps planning, writing, committing and coordination from D5. Codex becomes the preferred independent reviewer, which restores review by a second vendor's model. If Codex is unavailable, a separate Claude agent reviews instead, so work never waits for a quota.

## D7 · Usable releases, starting with 0.1 · approved

On 2026-12-30 the owner installed the Phase 2 app, found only the reference block, and asked first to "take FreeCAD's geometry engine and make an app", then to "draw the roadmap for an app that fully works on the iPad and start building it". This authorizes release 0.1 and the [release plan](ROADMAP.md). It replaces the rule to stop before Phase 3. The remaining Phase 2 device checks stay open and run alongside.

- **Geometry engine.** FreeCAD models solids with OCCT, which already runs in the app. No change.
- **Sketch solver.** Resolves D2: use PlaneGCS from FreeCAD 26.3 unmodified, behind small compatibility headers. FreeCAD's application, Qt and Python stay out.
- **Document in Swift, geometry in C++.** The document is a plain value: features, sketches and dimensions. Undo keeps earlier values and saving encodes one. The C++ core solves sketches and rebuilds the whole part from that description through the C interface, so it stays portable and testable on Windows. The cost is that document code is tested only on Apple systems.
- **References.** A sketch on a face stores which feature and which sketch edge produced that face, never a face number. If the face is gone, the feature fails visibly.

## D6 · Hosted Mac builds and Sideloadly · approved

On 2026-12-30 the Product Owner chose to build on GitHub's hosted Macs and to install with Sideloadly from Windows. The code goes to a private repository. [The workflow](../.github/workflows/apple.yml) starts by hand, because a free account includes only about 193 macOS minutes a month ($12 at $0.062 per minute, checked 2026-12-30). It produces simulator results and an unsigned app. Sideloadly signs that app with the owner's Apple ID, which expires after 7 days on a free account.

This route cannot run XCTest or capture a Metal frame on the iPad. Those parts of P2.4 still need a Mac or an owner decision to change the gate. Simulator results do not count as device evidence.

## D5 · Claude takes over all agent roles · approved

On 2026-12-30 Codex reached its usage limit during P2 review. The Product Owner replied “direkt her şeyi claude üstünden devam ettir o zaman” (continue everything directly through Claude). Claude Code Opus 5.6 now also coordinates, reviews, verifies, commits and updates these documents. This replaces the Codex role in D4 and leaves the Phase 2 scope and evidence requirements unchanged.

The cost is review by a second vendor's model. Compensate by having someone other than the author review each change and rerun its tests from a clean build. The owner can restore Codex review at any time.

## D4 · Native iPad proof and implementation ownership · approved

On 2026-12-30 the Product Owner replied “go” to the Phase 2 request and specified Claude Code Opus 5.6 for implementation. Delegate all software changes and fixes to T3 `claudeAgent` with `claude-opus-5-6`. Codex coordinates, reviews, verifies and records results. Stop if that model is unavailable.

Phase 2 covers the guarded C interface, Apple build and packaging, Swift and Metal viewport, and offline testing on a signed physical iPad. Acceptance requires device evidence under the roadmap. Phase 3, paid services and distribution remain outside scope.

## D0 · Product constraints · given

The Product Owner requires native, offline iPadOS operation, local exact B-Rep solids, millimetres initially and data integrity before polish. Web, remote desktop and mesh-only modelling fail those requirements. The owner approves major decisions, destructive work and paid services.

## D1 · Portable proof and Apple direction · approved

Use a Windows-first C++17 experiment against pinned upstream OCCT using MSVC, CMake and CTest. Keep the proposed Apple path open through a small C interface, Swift, SwiftUI, UIKit and a MetalKit viewport. [Architecture and primary evidence](ARCHITECTURE.md) compare options. [Tasks](TASKS.md) limit the requested implementation to Phase 1. Phase 2 would test device viability before investing in sketching.

- **Defer OCCTSwift** despite active releases and broad coverage. Its patched binary could differ from the Windows kernel. Reconsider if building upstream for Apple proves expensive and source, patch, license and device tests pass.
- **Defer direct Swift exposure of OCCT** because the application would have to manage C++ lifetimes, exception containment and imported API changes. Objective-C++ remains an Apple-side fallback.
- **Prefer MetalKit over embedding a desktop viewer** to control touch latency, GPU memory and mapping picks back to the model. This incurs engineering work for selection, shading and precision. No comparative performance test has run.
- **Avoid a new geometry kernel** because the project would have to reproduce robust Booleans, topology validation and STEP exchange before testing the product.

On 2026-12-30 the Product Owner replied “go” to the Phase 0 approval request. Proceed with upstream OCCT 8.0.2, C++17 and a guarded C interface as the architecture direction, with Swift, SwiftUI, UIKit and Metal planned on Apple. Claude implements the Windows proof under Codex review. Authorization covers P1.1–P1.6 only. Solver, Apple implementation, distribution and paid choices remain deferred.

## D2 · Sketch solver · deferred to Phase 3

[FreeCAD 26.3](https://github.com/FreeCAD/FreeCAD/releases/tag/26.3) is a source of reusable ideas and a candidate solver. [PlaneGCS](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/Sketcher/App/planegcs/GCS.h) has distance, angle, parallel and radius constraints, degrees of freedom, conflict and redundancy diagnostics. Test isolation first. [Its implementation](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/Sketcher/App/planegcs/GCS.cpp) uses Boost Graph, FreeCAD Base and configuration headers, and C++20 library features such as `std::numbers`. The header includes Eigen and SketcherGlobal. A C++17 experiment in Phase 1 does not establish solver compatibility.

[Sketcher builds the files into its own module](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/Sketcher/App/CMakeLists.txt), linking Part and FreeCADApp. [Sketch.h](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/Sketcher/App/Sketch.h) includes PyCXX and Part shapes. [App](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/App/CMakeLists.txt) carries Qt and Python integration. Avoid a full port. Compare a minimal native extraction with FreeCAD on well-, under-, over-constrained and degenerate cases. Measure residuals, drag latency, solution continuity and failure recovery. Zero DOF alone cannot certify a consistent sketch.

[SolveSpace v3.3 libslvs](https://github.com/solvespace/solvespace/blob/v3.3/include/slvs.h) offers a C interface, DOF and failed constraint IDs. Keep this alternative deferred pending a GPL-compatible distribution decision. A general nonlinear optimizer would still need geometric equations, singularity handling and diagnostics. See [licensing](LICENSING.md).

## D3 · Persistence and exchange · deferred to Phase 6

Prefer a native versioned model with a separate STEP interchange path. [FreeCAD's document writer](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/App/Document.cpp) stores object data in a ZIP including `Document.xml`. Reading the container would not reproduce object behaviour. Test STEP both ways with FreeCAD first and report lost metadata. Do not promise editable history exchange. Treat [STL as unitless](https://help.autodesk.com/view/fusion360/ENU/?caas=caas%2Fsfdcarticles%2Fsfdcarticles%2FSTL-files-exported-from-Fusion-360-are-scaled-down-in-3d-printing-software.html), with explicit scale on import.
