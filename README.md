# AtlasCAD

AtlasCAD is a proposed native iPadOS mechanical CAD application for precise, offline modelling with touch and Apple Pencil. Exact boundary representation (B-Rep) solids are authoritative. Meshes serve display and exchange.

**Phase 0 research is complete. Architecture approval and Phase 1 are pending.** This repository contains planning documents only. No application, geometry build or device test is available.

## First proof

Cut a 10 mm through-hole in a 40 × 30 × 20 mm block. On Windows, check that the hole remains cylindrical and that the volume matches the analytic value after STEP exchange. Extract a display mesh and verify every face. The next milestone would run the same case offline and render it with Metal on a physical iPad.

Start with the [architecture proposal](docs/ARCHITECTURE.md), [pending decisions](docs/DECISIONS.md) and [Phase 1 tasks](docs/TASKS.md).

## Project guide

| Question | Reference |
| --- | --- |
| What should the product do? | [Product specification](docs/PRODUCT_SPEC.md) and [milestones](docs/ROADMAP.md) |
| What has actually been checked? | [Progress](docs/PROGRESS.md) and [open risks](docs/KNOWN_ISSUES.md) |
| What hardware, tools and permissions are needed? | [Development setup](docs/DEVELOPMENT_SETUP.md) and [licensing](docs/LICENSING.md) |
| What counts as passing? | [Test strategy](docs/TEST_STRATEGY.md) |
| How do agents collaborate? | [Project instructions](AGENTS.md) and [Claude instructions](CLAUDE.md) |
