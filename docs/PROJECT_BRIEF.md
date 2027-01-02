# Project brief

The owner's summary of the idea, received on 2026-12-31, and how it compares with what is already decided. It is background. The [product specification](PRODUCT_SPEC.md) and [decision log](DECISIONS.md) stay authoritative.

## Idea

Build a parametric CAD app for iPadOS and macOS that combines the mechanical engineering tools of SOLIDWORKS with the touch experience of Shapr3D. Use open-source CAD technology instead of writing geometry algorithms from scratch. Licensing, native iPadOS support, performance and possible Windows support later all matter. The stack is open to alternatives.

## Brief compared with the project

| Topic | Brief | Project today |
| --- | --- | --- |
| Interface | SwiftUI, with UIKit or PencilKit for Pencil | SwiftUI and UIKit |
| Geometry kernel | OCCT | OCCT 8.0.2 ([D1](DECISIONS.md)) |
| Rendering | Metal | Metal through MetalKit ([D1](DECISIONS.md)) |
| Sketch solver | SolveSpace or an alternative | PlaneGCS from FreeCAD 26.3 ([D7](DECISIONS.md)) |
| Languages | Swift and C++ | Swift and C++ |
| Storage | Local and iCloud | Local only. iCloud is not decided. |
| Platforms | iPadOS and macOS, perhaps Windows later | iPadOS only. The C++ core is also tested on Windows. A macOS app is not in the MVP ([D10](DECISIONS.md)). A Windows app is not decided. |
| Starting point | Fork an existing app, or build around OCCT | Own app around OCCT. The full comparison is open in [#9](https://github.com/povlabs/AtlasCAD/issues/9). |

## Research

The [component list](research/components.md) says, for each need of the coming releases, what we can use instead of writing our own ([#21](https://github.com/povlabs/AtlasCAD/issues/21)).

| Project | Potential use | Issue |
| --- | --- | --- |
| [FreeCAD](https://github.com/FreeCAD/FreeCAD) | Stable references and solid tools. Its solver is already used. | [#3](https://github.com/povlabs/AtlasCAD/issues/3) |
| [OCCT](https://github.com/Open-Cascade-SAS/OCCT) | Features for releases 0.3 to 0.6. Already the kernel. | [#4](https://github.com/povlabs/AtlasCAD/issues/4) |
| [SolveSpace](https://github.com/solvespace/solvespace) | Solver comparison, 3D constraints | [#5](https://github.com/povlabs/AtlasCAD/issues/5) |
| [Dune 3D](https://github.com/dune3d/dune3d) | Architecture of a small OCCT app. See the [research](research/dune3d.md). | [#6](https://github.com/povlabs/AtlasCAD/issues/6) |
| [Replicad](https://github.com/sgenoud/replicad) | Modelling API and 2D tools, as a reference | [#7](https://github.com/povlabs/AtlasCAD/issues/7) |
| [OpenCascade.js](https://github.com/donalffons/opencascade.js) | Browser build of OCCT. [Skip](#opencascadejs). | [#8](https://github.com/povlabs/AtlasCAD/issues/8) |

### OpenCascade.js

Research finding: skip. AtlasCAD already runs OCCT 8.0.2 natively in the iPad app and in the Windows tests. OpenCascade.js compiles OCCT to WebAssembly for browsers, and web modelling does not meet the product constraints ([D0](DECISIONS.md)). It names [OCCT 7.6.2](https://github.com/donalffons/opencascade.js/blob/5ff2b750ba4b9a9fdfbff8842712cbb562e78ce7/README.md), its default branch was last changed on [2023-03-27](https://github.com/donalffons/opencascade.js/commit/5ff2b750ba4b9a9fdfbff8842712cbb562e78ce7), and its licence is [LGPL-2.1](https://github.com/donalffons/opencascade.js/blob/5ff2b750ba4b9a9fdfbff8842712cbb562e78ce7/LICENSE). The one companion use considered was a browser viewer for exported STEP files. AtlasCAD does not need it: the [product specification](PRODUCT_SPEC.md) asks for STEP import and export, not a web viewer. Replicad's own build, [`replicad-opencascadejs`](https://www.npmjs.com/package/replicad-opencascadejs), is better maintained, with version 1.2.1 released on [2026-11-06](https://github.com/sgenoud/replicad/commit/5e4ad9bb5a35bb9ae0571e91c25fa1897ba0570c). That does not change the verdict. Sources checked on 2027-01-01.
