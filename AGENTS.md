# AtlasCAD Agent Instructions

## What this is

AtlasCAD is a native iPad app for designing mechanical parts offline. A portable C++ core uses Open CASCADE (OCCT) for exact geometry, while the Swift app manages the document and renders the part.

## Current state

Release 0.2 is authorized under D14 in `docs/DECISIONS.md`. Later releases need their own authorization. By default Claude develops and coordinates and Codex reviews. Contributors may choose other models (D11). Record device results only when verified.

## Source of truth

Read these before starting work.

- `docs/PRODUCT_SPEC.md` for scope
- `docs/ROADMAP.md` for phases and exit tests
- `docs/TASKS.md` for tasks and acceptance criteria
- `docs/PROGRESS.md` for verified status
- `docs/DECISIONS.md` for Product Owner decisions

Consult these project references as applicable.

- `docs/PROJECT_BRIEF.md` for the original idea and open research
- `docs/ARCHITECTURE.md` for the architecture proposal
- `docs/KNOWN_ISSUES.md` for known issues
- `docs/TEST_STRATEGY.md` for testing
- `docs/LICENSING.md` for licensing
- `docs/DEVELOPMENT_SETUP.md` for environment setup

## Parts

- `src/` - sketch solving, part rebuild, mesh extraction and STEP in C++, plus the `atlas_proof` command line
- `bridge/` - guarded C interface, the only way apps reach the core
- `apple/` - iPad app (document, editor, sketching, Metal viewport) and its XCTests
- `tests/` - CTest suites for the core and the C interface
- `tools/` and `cmake/` - OCCT, solver, proof and Apple build scripts
- `third_party/` - unmodified PlaneGCS and its compatibility headers. Read its [README](third_party/README.md) before touching it.
- `docs/` - product, planning and evidence documents

## Checks

**Windows, core and C interface.** Needs Visual Studio 2022 C++ tools with CMake 3.25 or newer and Ninja, an x64 developer shell and a short ASCII checkout path. Follow [development setup](docs/DEVELOPMENT_SETUP.md) for the shell and the drive mapping. The first run downloads and compiles pinned dependencies.

```powershell
.\tools\build-occt.ps1 -Configuration Release   # once per configuration and path
.\tools\test-proof.ps1 -Configuration Release   # build, CTest, verified STEP export
```

Repeat with `-Configuration Debug`. For a clean application build, pass a new directory such as `-BuildDir build/review-Release`.

**GitHub.** Every pull request reports two checks, `core` and `proof` (D9). [Core](.github/workflows/core.yml) runs the Windows Release commands above. [Apple](.github/workflows/apple.yml) type-checks Swift and Metal, builds the unsigned app and runs XCTest on the iPad simulator. A pull request into `master` that changes only Markdown, `.kalfa/` or `.cirak.toml` passes both checks without a build. Every other pull request, `master` and manual runs get the full build. Neither replaces a check on the real iPad.

**Çırak.** Run `cirak config` to inspect [the settings](.cirak.toml). A merge needs the GitHub checks required on `master`, a local Gitleaks scan and the owner's yes. Only run checks on trusted changes. For each step, çırak uses the contributor's own model settings, then `.cirak.toml`, then its own defaults (D11). This needs a çırak version that includes [hueypov/cirak#154](https://github.com/hueypov/cirak/pull/154). Older versions put `.cirak.toml` first. Checks, the owner's yes before a merge and the number of fix rounds always come from the repository.

**Apple, on a Mac.** Needs Apple silicon and Xcode. See the [Apple guide](docs/APPLE_SETUP.md).

## Records

- [`docs/DECISIONS.md`](docs/DECISIONS.md) is the authoritative log of Product Owner decisions. If a record below disagrees, the log wins.
- [`.kalfa/decisions/`](.kalfa/decisions/) holds short records of settled technical choices, linked to that log.
- [`.kalfa/glossary/GLOSSARY.md`](.kalfa/glossary/GLOSSARY.md) defines the domain words.
- [`.kalfa/kalfa.toml`](.kalfa/kalfa.toml) names the record folders.

## Product invariants

- Native iPad app that works offline
- Exact local B-Rep geometry is authoritative, with initial units in millimetres
- Meshes are only derived for display or interchange
- Document integrity comes before features and polish
- Never claim a test passed unless it ran and passed
- Never claim Apple build, signing, simulator or device results without evidence from that environment

## Roles

- The human Product Owner decides product direction and approvals.
- The main developer is also PM and architect, and writes the software and fixes. The default is Claude Code with the model in `.cirak.toml`. A contributor may choose another (D11).
- The reviewer hunts for bugs and reviews independently. It reports findings and does not change code unless asked. The default is Codex, via T3 `codex`, or a separate Claude agent if Codex is unavailable. A contributor may choose another (D11).
- The coordinating thread plans, reviews, commits and updates the docs. Implementation agents work on one assigned task.
- No agent accepts its own work unreviewed. See the workflow.

## Workflow

1. Work in small tasks with acceptance criteria. Delegate with self-contained briefs when it helps. Agents talk directly, with no human relays.
2. The coordinator reads finished work, sends corrections and cancels tasks that are no longer needed.
3. Use separate worktrees when tasks could conflict.
4. The implementer verifies its work and reports the diff, tests run and limitations. It makes no unrequested changes.
5. Before acceptance, someone other than the author reviews the diff for correctness, architecture, performance, security and data integrity, and reruns applicable tests from a clean build. The reviewer may use the same model as the author, but must be a separate agent or a person. The default reviewer is Codex.
6. The coordinator updates the docs, commits accepted work and continues within the approved milestone.

**Reuse first (D12).** Before writing a component, look for an existing open-source one. Use it when its license, iPad support and quality fit. Write our own only where none does, and say why in the pull request. GPL code stays out while the project has no license.

## Approval

Routine reversible changes within an approved milestone need no repeated approval. Ask the Product Owner before major product or architecture choices, destructive actions or anything paid.
