# AtlasCAD

AtlasCAD is a proposed native iPadOS mechanical CAD application for precise, offline modelling with touch and Apple Pencil. Exact boundary representation (B-Rep) solids are authoritative. Meshes serve display and exchange.

**Phase 1 complete · Windows geometry proof.** Clean Release and Debug builds passed all five CTest groups. This repository builds a command-line experiment for one reference solid. The iPadOS application, Swift bridge and Metal viewport remain future work.

## First proof

The proof cuts a 10 mm through-hole in a 40 × 30 × 20 mm block using upstream OCCT 8.0.2. It validates the exact body, derives a display mesh and exports the solid as STEP. A fresh process checks the exported geometry before publication.

Follow [Windows setup](docs/DEVELOPMENT_SETUP.md) for the x64 Visual Studio developer shell and short ASCII checkout path. From the repository root run the following in PowerShell.

```powershell
.\tools\build-occt.ps1 -Configuration Release
.\tools\test-proof.ps1 -Configuration Release
```

The second command builds the proof, runs CTest and publishes `build/atlas-Release/fixture.step`. The output is regenerated on each successful run. Use `-Offline` on the first command once the archive is cached. Generated dependencies and outputs are excluded from Git.

See the [architecture](docs/ARCHITECTURE.md), [decisions](docs/DECISIONS.md) and [task register](docs/TASKS.md).

## Project guide

| Question | Reference |
| --- | --- |
| What should the product do? | [Product specification](docs/PRODUCT_SPEC.md) and [milestones](docs/ROADMAP.md) |
| What has actually been checked? | [Progress](docs/PROGRESS.md) and [open risks](docs/KNOWN_ISSUES.md) |
| Which libraries does the proof use? | [Licensing and dependency inventory](docs/LICENSING.md) |
| What counts as passing? | [Test strategy](docs/TEST_STRATEGY.md) |
| How do agents collaborate? | [Project instructions](AGENTS.md) and [Claude instructions](CLAUDE.md) |

AtlasCAD uses Open CASCADE Technology (OCCT) under the GNU LGPL version 2.1 with the Open CASCADE exception. The private proof has no distribution approval.
