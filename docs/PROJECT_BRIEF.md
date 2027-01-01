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

| Project | Potential use | Issue |
| --- | --- | --- |
| [FreeCAD](https://github.com/FreeCAD/FreeCAD) | Stable references and solid tools. Its solver is already used. | [#3](https://github.com/povlabs/AtlasCAD/issues/3) |
| [OCCT](https://github.com/Open-Cascade-SAS/OCCT) | Features for releases 0.3 to 0.6. Already the kernel. | [#4](https://github.com/povlabs/AtlasCAD/issues/4) |
| [SolveSpace](https://github.com/solvespace/solvespace) | Solver comparison, 3D constraints | [#5](https://github.com/povlabs/AtlasCAD/issues/5) |
| [Dune 3D](https://github.com/dune3d/dune3d) | Architecture of a small OCCT app. See the [research](research/dune3d.md). | [#6](https://github.com/povlabs/AtlasCAD/issues/6) |
| [Replicad](https://github.com/sgenoud/replicad) | Modelling API and 2D tools, as a reference | [#7](https://github.com/povlabs/AtlasCAD/issues/7) |
| [OpenCascade.js](https://github.com/donalffons/opencascade.js) | Browser build of OCCT, probably not needed | [#8](https://github.com/povlabs/AtlasCAD/issues/8) |
